# The `claude` dispatcher (CORE-01, MODEL-09): one builder, one decision source.
#
# With no shmulcode flag it execs the real binary with argv, environment, stdin
# and exit code identical to calling it directly (exact-env fragment, D-38).
# `--model`/`--provider` go through the single resolver (dispatch/resolve.jq,
# consumed add-only) and a routed launch execs the provider ENGINE (the
# mkLauncher-built launcher; passthrough itself never reuses mkLauncher).
#
# SECURITY: the dispatcher never reads a key (D-31). `--model auto` uses the
# credential-pair code shared with the admin command (lib/cred-pairs.nix), which
# only tests credential files. claude-code is never in runtimeInputs; the real
# binary is bound once, by absolute store path, in `claude_exe`.
#
# Exit codes: 64/65/66 resolver (frozen), 78 engine (frozen). 70 is internal
# only (one stderr line). No new code is added (D-06).
{ pkgs
, providerTable
, engines # attrsOf drv: non-native provider id -> engine launcher
, nativeEngine # drv: the anthropic (native) engine
, credentials # attrsOf (nullOr str): non-native id -> baked key path, null = runtime default
, claudePackage
, name ? "claude"
}:
let
  lib = pkgs.lib;
  cp = import ./cred-pairs.nix { inherit pkgs providerTable credentials; };
  exact = import ./exact-env.nix { coreutils = toString pkgs.coreutils; };

  nativeId = providerTable.native.provider;
  nonNativeIds = lib.sort builtins.lessThan
    (builtins.filter (id: id != nativeId) (builtins.attrNames providerTable.providers));
  idsSafe = builtins.all (id: builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" id != null)
    (nonNativeIds ++ [ nativeId ]);

  claudeExe = lib.getExe claudePackage;

  engineCases =
    "      ${nativeId}) engine=${lib.escapeShellArg (lib.getExe nativeEngine)} ;;\n"
    + lib.concatMapStrings
      (id: "      ${id}) engine=${lib.escapeShellArg (lib.getExe engines.${id})} ;;\n")
      nonNativeIds;
in
assert cp.ok;
assert lib.assertMsg (lib.sort builtins.lessThan (builtins.attrNames engines) == nonNativeIds)
  "shmulcode dispatcher: engines must have exactly one launcher per non-native table provider";
assert lib.assertMsg idsSafe
  "shmulcode dispatcher: provider ids must be safe shell tokens";
pkgs.writeShellApplication {
  inherit name;
  runtimeInputs = [ pkgs.jq pkgs.coreutils ];
  meta = {
    description = "${name} — dispatcher: exact passthrough to Claude Code, provider routing via --model/--provider";
    mainProgram = name;
  };
  text = ''
    ${exact.capture}
    ${exact.execFn}
    __orig_argv=("$@")

    claude_exe=${lib.escapeShellArg claudeExe}

    internal() {
      printf 'shmulcode: internal error: %s\n' "$1" >&2
      exit 70
    }

    ${cp.expandBakedFn}
    ${cp.buildCredPairsFn}
    # shellcheck source=/dev/null
    . ${../dispatch/args.sh}
    # shellcheck source=/dev/null
    . ${../dispatch/session.sh}

    if ! shmulcode_args_scan ''${__orig_argv[@]+"''${__orig_argv[@]}"}; then
      printf '%s\n' "$SHMULCODE_ARGS_ERROR" >&2
      exit 64
    fi
    want_model="$SHMULCODE_ARGS_MODEL"
    want_provider="$SHMULCODE_ARGS_PROVIDER"

    # Resume guard inputs (RES-01..03): pure bash analysis of the argv, then a
    # names-and-mtimes lookup. Fail-open; nothing here reads stdin.
    SHMULCODE_SESS_MODE="new"
    SHMULCODE_SESS_ID=""
    SHMULCODE_SESS_PROVIDER=""
    SHMULCODE_SESS_MODEL=""
    SHMULCODE_SESS_EXPLICIT=""
    SHMULCODE_SESS_FORK=0
    SHMULCODE_SESS_NOINJECT=0
    if [ -z "$SHMULCODE_ARGS_SUBCOMMAND" ]; then
      shmulcode_session_analyze ''${SHMULCODE_ARGS_PASSTHROUGH[@]+"''${SHMULCODE_ARGS_PASSTHROUGH[@]}"}
      if [ "$SHMULCODE_SESS_MODE" != new ] \
        && { [ "''${SHMULCODE_RESUME_GUARD:-1}" != 0 ] || [ "$want_model" = auto ]; }; then
        shmulcode_session_lookup
      fi
    fi

    # D-29: the ONLY side effect on passthrough is this single warning line; the
    # effective provider is the inherited one, else anthropic.
    shmulcode_guard_passthrough() {
      if [ -n "$SHMULCODE_SESS_ID" ]; then
        shmulcode_session_warn "$SHMULCODE_SESS_ID" "$SHMULCODE_SESS_PROVIDER" "''${SHMULCODE_PROVIDER:-anthropic}"
      fi
    }

    # Fast path (D-01): pure bash, nothing here may read stdin.
    if [ -z "$want_model" ] && [ -z "$want_provider" ]; then
      shmulcode_guard_passthrough
      shmulcode_exec "$claude_exe" ''${__orig_argv[@]+"''${__orig_argv[@]}"}
    fi

    req=$(jq -nc --arg m "$want_model" --arg p "$want_provider" \
      '{model:(if $m=="" then null else $m end), provider:(if $p=="" then null else $p end)}') \
      || internal "request build failed"

    is_auto_req=0
    [ "$want_model" != "auto" ] || is_auto_req=1
    resume_auto=0
    # D-30: --model auto on a resume with a known session provider reuses that
    # provider (no chain walk, no credential-pair code).
    if [ "$is_auto_req" = 1 ] && [ -z "$want_provider" ] && [ "$SHMULCODE_SESS_MODE" != new ] \
      && [ -n "$SHMULCODE_SESS_ID" ] \
      && jq -e --arg p "$SHMULCODE_SESS_PROVIDER" '.providers | has($p)' ${cp.tableFile} >/dev/null 2>&1; then
      resume_auto=1
      req=$(jq -nc --arg p "$SHMULCODE_SESS_PROVIDER" --arg m "$SHMULCODE_SESS_MODEL" \
        '{model:(if $m=="" then null else $m end), provider:$p}') \
        || internal "request build failed"
    elif [ "$is_auto_req" = 1 ]; then
      if [ "$SHMULCODE_SESS_MODE" != new ] && [ -z "$want_provider" ]; then
        printf '%s\n' 'shmulcode: auto: cannot tell which provider this session used — choosing by usage' >&2
      fi
      # shellcheck source=/dev/null
      . ${cp.autoInputs}
      shmulcode_build_cred_pairs
      a=$(shmulcode_auto_inputs ''${cred_pairs[@]+"''${cred_pairs[@]}"}) || internal "auto inputs failed"
      req=$(jq -c --argjson a "$a" '. + {auto:$a}' <<<"$req") || internal "request build failed"
    fi

    if ! rec=$(jq -n -c -f ${../dispatch/resolve.jq} --slurpfile table ${cp.tableFile} --argjson request "$req") \
      || [ -z "$rec" ]; then
      internal "resolver failed"
    fi

    ok=$(jq -j '.ok' <<<"$rec") || internal "resolver failed"
    if [ "$ok" != "true" ]; then
      code=$(jq -j '.code' <<<"$rec") || internal "resolver failed"
      msg=$(jq -j '.message' <<<"$rec") || internal "resolver failed"
      printf '%s\n' "''${msg//[$'\r\n']/ }" >&2
      case "$code" in
        64 | 65 | 66) exit "$code" ;;
        *) internal "resolver returned an unexpected code" ;;
      esac
    fi

    provider=$(jq -j '.provider // ""' <<<"$rec") || internal "resolver failed"
    model=$(jq -j '.model // ""' <<<"$rec") || internal "resolver failed"
    native=$(jq -j '.native' <<<"$rec") || internal "resolver failed"
    isauto=$(jq -j '.auto' <<<"$rec") || internal "resolver failed"
    warning=$(jq -j '.warning // ""' <<<"$rec") || internal "resolver failed"
    reason=$(jq -j '.reason // ""' <<<"$rec") || internal "resolver failed"

    # Native passthrough (D-15): a native model without --provider is the
    # untouched original argv, --model kept, nothing printed.
    if [ "$native" = "true" ] && [ "$is_auto_req" = 0 ] && [ -z "$want_provider" ]; then
      shmulcode_guard_passthrough
      shmulcode_exec "$claude_exe" ''${__orig_argv[@]+"''${__orig_argv[@]}"}
    fi

    # Routed launch.
    [ -n "$provider" ] || internal "resolver returned no provider"
    case "$provider" in
    ${engineCases}      *) internal "no engine for provider" ;;
    esac

    # CR-03: every provider engine honours SHMULCODE_ENV_FILE first, so the
    # override must only reach the provider it was meant for. It is honoured
    # on a routed launch only when the provider was named with --provider
    # (directly or through an alias) and no inherited SHMULCODE_PROVIDER (a
    # parent routed session) names a different provider. --model auto with a
    # named provider is honoured: autoChoose's chain is then [P], so the
    # routed provider is always the named one. Otherwise: one line, exit 64,
    # nothing exec'd.
    # The native engine has no env/key stage, so it is never refused.
    if [ -n "''${SHMULCODE_ENV_FILE:-}" ] && [ "$native" != "true" ]; then
      if [ -z "$want_provider" ]; then
        printf '%s\n' "shmulcode: SHMULCODE_ENV_FILE is set but the provider was chosen for you ($provider); name it with --provider or unset SHMULCODE_ENV_FILE" >&2
        exit 64
      fi
      if [ -n "''${SHMULCODE_PROVIDER:-}" ] && [ "$SHMULCODE_PROVIDER" != "$provider" ]; then
        printf '%s\n' "shmulcode: SHMULCODE_ENV_FILE is set inside a ''${SHMULCODE_PROVIDER//[^A-Za-z0-9._-]/?} session; refusing to apply it to $provider (unset SHMULCODE_ENV_FILE)" >&2
        exit 64
      fi
    fi

    if [ -n "$warning" ]; then
      printf '%s\n' "''${warning//[$'\r\n']/ }" >&2
    fi
    if [ "$resume_auto" = 1 ]; then
      printf 'shmulcode: auto: resuming session on %s\n' "$provider" >&2
    elif [ "$isauto" = "true" ] && [ -n "$reason" ]; then
      reason="''${reason//[$'\r\n']/ }"
      printf 'shmulcode: %s\n' "$reason" >&2
    fi

    # D-16: SHMULCODE_MODEL is the tier's raw id, else the record model, else "default".
    shmodel=$(jq -j --argjson r "$rec" '
      . as $t | ($r.tier) as $tier | ($r.provider) as $p
      | (if $tier != null and $p != null then ($t.providers[$p].tiers[$tier] // null) else null end) as $x
      | if $x != null then $x.id + (if $x.oneM then "[1m]" else "" end)
        elif $r.model != null then $r.model
        else "default" end' ${cp.tableFile}) || internal "resolver failed"

    args=()
    if [ -n "$model" ] && [ -z "$SHMULCODE_ARGS_SUBCOMMAND" ]; then
      args+=(--model "$model")
    fi
    # RES-01 / D-27 / D-40: record the session and inject --session-id.
    # Argv order: --model, --session-id, the remaining tokens. Fail-open.
    rec_id=""
    if [ -z "$SHMULCODE_ARGS_SUBCOMMAND" ] && shmulcode_session_dir >/dev/null 2>&1; then
      if [ "$SHMULCODE_SESS_MODE" = new ] || [ "$SHMULCODE_SESS_FORK" = 1 ]; then
        if [ -n "$SHMULCODE_SESS_EXPLICIT" ]; then
          rec_id="$SHMULCODE_SESS_EXPLICIT"
        elif [ "$SHMULCODE_SESS_NOINJECT" = 0 ]; then
          sid=$(shmulcode_session_new_id) || sid=""
          if [ -n "$sid" ]; then
            args+=(--session-id "$sid")
            rec_id="$sid"
          fi
        fi
      fi
    fi
    args+=(''${SHMULCODE_ARGS_PASSTHROUGH[@]+"''${SHMULCODE_ARGS_PASSTHROUGH[@]}"})

    # D-29: a cross-provider resume warns (never blocks); the original record
    # is never rewritten.
    if [ "$SHMULCODE_SESS_MODE" != new ] && [ -n "$SHMULCODE_SESS_ID" ]; then
      shmulcode_session_warn "$SHMULCODE_SESS_ID" "$SHMULCODE_SESS_PROVIDER" "$provider"
    fi
    if [ -n "$rec_id" ]; then
      shmulcode_session_write "$rec_id" "$provider" "$model"
    fi

    shmulcode_exec SHMULCODE_PROVIDER="$provider" SHMULCODE_MODEL="$shmodel" "$engine" ''${args[@]+"''${args[@]}"}
  '';
}
