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

    if ! shmulcode_args_scan ''${__orig_argv[@]+"''${__orig_argv[@]}"}; then
      printf '%s\n' "$SHMULCODE_ARGS_ERROR" >&2
      exit 64
    fi
    want_model="$SHMULCODE_ARGS_MODEL"
    want_provider="$SHMULCODE_ARGS_PROVIDER"

    # Fast path (D-01): pure bash, nothing here may read stdin.
    if [ -z "$want_model" ] && [ -z "$want_provider" ]; then
      # resume-guard hook (plan 06)
      shmulcode_exec "$claude_exe" ''${__orig_argv[@]+"''${__orig_argv[@]}"}
    fi

    req=$(jq -nc --arg m "$want_model" --arg p "$want_provider" \
      '{model:(if $m=="" then null else $m end), provider:(if $p=="" then null else $p end)}') \
      || internal "request build failed"

    if [ "$want_model" = "auto" ]; then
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
    if [ "$native" = "true" ] && [ "$isauto" != "true" ] && [ -z "$want_provider" ]; then
      shmulcode_exec "$claude_exe" ''${__orig_argv[@]+"''${__orig_argv[@]}"}
    fi

    # Routed launch.
    [ -n "$provider" ] || internal "resolver returned no provider"
    case "$provider" in
    ${engineCases}      *) internal "no engine for provider" ;;
    esac

    if [ -n "$warning" ]; then
      printf '%s\n' "''${warning//[$'\r\n']/ }" >&2
    fi
    if [ "$isauto" = "true" ] && [ -n "$reason" ]; then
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
    args+=(''${SHMULCODE_ARGS_PASSTHROUGH[@]+"''${SHMULCODE_ARGS_PASSTHROUGH[@]}"})

    shmulcode_exec SHMULCODE_PROVIDER="$provider" SHMULCODE_MODEL="$shmodel" "$engine" ''${args[@]+"''${args[@]}"}
  '';
}
