# mkLauncher: the single parameterized launcher builder.
#
# Frozen exit-code table (D-20, see docs/EXIT-CODES.md):
#   0  passthrough (claude's own code via exec)   64 usage (admin, resolver)
#   65 unknown model, 66 ambiguous model (resolver, Phase 16 — live)
#   73 init cannot create (admin command)         78 config/credentials
#
# Shape of `requiredVars` (CORE-01 / ENV-05):
#   - A plain string means "this variable must be non-empty".
#   - A list of strings means "at least one of these must be non-empty".
#   Example default:
#     [ "ANTHROPIC_BASE_URL" [ "ANTHROPIC_AUTH_TOKEN" "ANTHROPIC_API_KEY" ] ]
#
# SECURITY: `envFile` is a path STRING, never a Nix path and never its contents.
# It is interpolated inside double quotes so runtime variables such as
# ${XDG_RUNTIME_DIR} expand at exec time. It is trusted consumer configuration:
# do not pass a path containing shell command substitution.
{ pkgs
, name
, envName ? name      # Resolution label; defaults to name so bare packages are unchanged.
, description ? "${name} — Claude Code against a provider env file"
, envFile ? null                     # path STRING or null; never a Nix path
, requiredVars ? [ "ANTHROPIC_BASE_URL" [ "ANTHROPIC_AUTH_TOKEN" "ANTHROPIC_API_KEY" ] ]
, extraEnv ? { }                     # non-secret defaults; env file wins
, gsdGateExempt ? false              # export GSD_API_GATE=off (host's gsd-api-token-gate skips its prompt)
, extraArgs ? [ ]                    # fixed args; user args come after
, claudePackage ? pkgs.claude-code   # injectable so checks can use a stub
# keyFile: path STRING to a file holding ONLY the provider key (a raw key, or a
# `[export ]VAR=key` line). Read at runtime and exported as `keyVar`. With
# keyFile set and envFile null there is no env-file stage at all: every
# non-secret value comes from extraEnv / settings, the secret from keyFile.
, keyFile ? null
, keyVar ? "ANTHROPIC_API_KEY"
# keyLookupVar: when non-null, a `keyLookupVar=` line is looked up FIRST (a key
# file shared by several providers). Without it, `keyVar=` is accepted only when
# it is the file's sole credential assignment, and a raw key only when it is the
# file's sole line: another provider's key is never used (CR-01). The value is
# always exported as `keyVar` (D-04).
, keyLookupVar ? null
# native: the anthropic engine. No env/key stage, no required vars; only the
# shared hygiene (plus AUTO_MODE_SERVER cleared and not re-exported) runs.
, native ? false
}:
let
  lib = pkgs.lib;
  # keyFile without an envFile: provider values are all declarative.
  skipEnvFile = native || (keyFile != null && envFile == null);
  hygiene = import ./hygiene.nix { inherit lib; };
  effectiveRequired = if native then [ ] else requiredVars;
  # Key-file lookup (CR-01): the primary var, plus an unambiguous fallback var.
  keyPrimaryVar = if keyLookupVar != null then keyLookupVar else keyVar;
  keyFallbackVar = if keyLookupVar != null && keyLookupVar != keyVar then keyVar else null;
  resolver = import ./resolve-env-file.nix { inherit lib; };
  requiredLabels = resolver.requiredLabels effectiveRequired;
  commandExe = lib.getExe claudePackage;          # absolute store path (CORE-02)

  extraEnvLines = lib.concatStringsSep "\n"
    (lib.mapAttrsToList
      (k: v: "export ${lib.escapeShellArg k}=${lib.escapeShellArg v}")
      extraEnv);

  # D-09/D-32: an unset or empty XDG_RUNTIME_DIR must not collapse baked
  # runtime paths; fall back to /run/user/<uid>. Not exported.
  needXrd = resolver.usesXdgRuntime envFile || resolver.usesXdgRuntime keyFile;
  xrdSetup = lib.optionalString needXrd ''
    __xrd="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
  '';

  resolution = resolver.mkResolution {
    # Bare tokens: the template supplies the surrounding double quotes.
    # Passing "\"${name}\"" here renders `echo ""name": …` → SC2140 build failure.
    nameExpr = envName;
    errorLabel = envName;
    baked = if envFile == null then null else envFile;
  };
in
assert lib.assertMsg (!native || (envFile == null && keyFile == null))
  "mkLauncher: native mode takes no envFile/keyFile";
assert lib.assertMsg (envFile == null || (builtins.isString envFile && envFile != ""))
  "mkLauncher: envFile must be null or a non-empty path string (an empty string would silently fall back to the XDG/HOME path)";
pkgs.writeShellApplication {
  inherit name;
  # node on PATH so Claude Code hooks and GSD's own installer (bare `node`)
  # resolve inside the session; coreutils provides stat.
  runtimeInputs = [ pkgs.coreutils pkgs.nodejs ];
  meta = { inherit description; mainProgram = name; };
  text = ''
    # ---- 0. never trace (CR-02) ----
    # `SHELLOPTS=xtrace` in the ambient environment, or a `set -x` line inside
    # the env file, would echo every assignment and every value-expanding test
    # to stderr — leaking credentials. Disable unconditionally on entry.
    set +x
    set +v

    ${xrdSetup}
    ${lib.optionalString (!skipEnvFile) ''
    # ---- 1. resolve (override > baked > XDG/HOME) ----
    ${resolution}

    # ---- 2. existence / readability (never fall back from a baked path) ----
    if [ ! -f "$env_file" ]; then
      echo "${name}: environment file not found ($origin): $env_file" >&2
      echo "${name}: expected variables: ${lib.concatStringsSep " " requiredLabels}" >&2
      ${if envFile == null then ''
        echo "${name}: run 'shmulcode init ${envName}' to create it" >&2
      '' else ''
        # A baked path (Home Manager) comes from the consumer's secret tool;
        # `shmulcode init` cannot create it, so do not suggest that.
        echo "${name}: this path is configured by your Home Manager module; check that the secret exists" >&2
      ''}
      exit 78
    fi
    if [ ! -r "$env_file" ]; then
      echo "${name}: environment file not readable: $env_file" >&2
      exit 78
    fi

    # ---- 3. permission warning (non-blocking, follows symlinks) ----
    mode="$(stat -L -c '%a' "$env_file" 2>/dev/null || true)"
    if [ -n "$mode" ] && (( (8#$mode & 8#077) != 0 )); then
      echo "${name}: warning: $env_file is group/world-accessible (mode $mode); chmod 600" >&2
    fi

    # ---- 3b. SHMULCODE_DEBUG trace (paths and modes only, never values) ----
    if [ -n "''${SHMULCODE_DEBUG:-}" ]; then
      echo "${name}: debug: resolved ($origin): $env_file (mode ''${mode:-unknown})" >&2
    fi
    ''}

    # ---- 4. hygiene: drop ambient provider vars (compgen is absent in nixpkgs bash) ----
    ${hygiene.text { inherit native; }}

    # ---- 5. non-secret defaults BEFORE the file so the file wins ----
    # Wrapped launchers only talk to the provider gateway in the env file, so
    # Claude Code's server-assisted auto mode is not usable; disable it. The
    # env file (or extraEnv) can still override this by exporting it again.
    ${lib.optionalString (!native) "export CLAUDE_CODE_AUTO_MODE_SERVER=0"}
    ${extraEnvLines}
    ${lib.optionalString gsdGateExempt "export GSD_API_GATE=off"}

    ${lib.optionalString (!skipEnvFile) ''
    # ---- 6. preflight: BOM, CRLF, syntax ----
    if [[ "$(<"$env_file")" == $'\xef\xbb\xbf'* ]]; then
      echo "${name}: environment file starts with a UTF-8 BOM: $env_file" >&2
      exit 78
    fi
    if [[ "$(<"$env_file")" == *$'\r'* ]]; then
      echo "${name}: environment file contains CRLF line endings: $env_file" >&2
      exit 78
    fi
    # SECURITY (CR-02): a file that enables shell tracing would echo its own
    # assignments — including credential VALUES — to stderr. Reject it rather
    # than trying to outrace it, since `set -x` takes effect mid-file.
    if [[ "$(<"$env_file")" =~ (^|$'\n')[[:space:]]*set[[:space:]]+[-+][a-zA-Z]*[xv] ]]; then
      echo "${name}: environment file enables shell tracing; remove any 'set -x'/'set -v'" >&2
      exit 78
    fi

    # SECURITY (CR-01): discard bash's diagnostic. It echoes the offending
    # source line, which can be a line carrying a credential value.
    if ! "$BASH" -n "$env_file" 2>/dev/null; then
      echo "${name}: environment file has syntax errors: $env_file" >&2
      exit 78
    fi

    # ---- 7. source (set +u is REQUIRED to keep ENV-07 for unset refs) ----
    set +u
    set -a
    # shellcheck source=/dev/null
    if ! . "$env_file"; then
      echo "${name}: failed to load environment file: $env_file" >&2
      exit 78
    fi
    set +a
    # Re-assert strict mode: a sourced file can legitimately toggle these, and
    # the wrapper's later checks must not run under weakened options.
    set -u
    set -o errexit
    # CR-02: the env file may have run `set -x`; stop tracing before any
    # value-expanding test below (e.g. [ -z "$ANTHROPIC_AUTH_TOKEN" ]).
    set +x
    set +v
    ''}


    ${lib.optionalString (keyFile != null) ''
    # ---- 7b. key file: the ONLY secret, read at runtime ----
    # Never traced, never echoed. Accepts a raw key or a `[export ]VAR=key`
    # line (optionally quoted) so an old env file keeps working as a key file.
    set +u
    key_file="${resolver.expandXdgRuntime keyFile}"
    set -u
    if [ ! -r "$key_file" ]; then
      echo "${name}: key file not found or not readable: $key_file" >&2
      exit 78
    fi
    __kmode="$(stat -L -c '%a' "$key_file" 2>/dev/null || true)"
    if [ -n "$__kmode" ] && (( (8#$__kmode & 8#077) != 0 )); then
      echo "${name}: warning: $key_file is group/world-accessible (mode $__kmode); chmod 600" >&2
    fi
    __kline=""
    __kauth=""
    __kfirst=""
    __khit=0
    __khit2=0
    __klines=0
    __kcreds=0
    while IFS= read -r __kl || [ -n "$__kl" ]; do
      case "$__kl" in "#"*) continue ;; esac
      [ -n "''${__kl//[[:space:]]/}" ] || continue
      __klines=$((__klines + 1))
      [ -n "$__kfirst" ] || __kfirst="$__kl"
      __kt="''${__kl#export }"
      if [[ "$__kt" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
        __kn="''${__kt%%=*}"
        case "$__kn" in *_KEY|*_TOKEN|*_SECRET) __kcreds=$((__kcreds + 1)) ;; esac
        if [ "$__kn" = "${keyPrimaryVar}" ]; then
          __kline="''${__kt#*=}"; __khit=1; break
        fi
        ${lib.optionalString (keyFallbackVar != null) ''
        if [ "$__kn" = "${keyFallbackVar}" ] && [ "$__khit2" -eq 0 ]; then
          __kauth="''${__kt#*=}"; __khit2=1
        fi
        ''}
      fi
    done < "$key_file"
    # CR-01: never take another provider's key from a shared file. Fall back
    # only when unambiguous: the fallback var as the file's sole credential
    # assignment, or a raw key as the file's sole non-comment line.
    if [ "$__khit" -eq 0 ]; then
      if [ "$__khit2" -eq 1 ] && [ "$__kcreds" -eq 1 ]; then
        __kline="$__kauth"
      elif [ "$__klines" -eq 1 ] && ! [[ "''${__kfirst#export }" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
        __kline="$__kfirst"
      else
        echo "${name}: ${keyPrimaryVar} not found in $key_file (shared key files need a ${keyPrimaryVar}= line)" >&2
        exit 78
      fi
    fi
    __kline="''${__kline%\"}"; __kline="''${__kline#\"}"
    __kline="''${__kline%\'}"; __kline="''${__kline#\'}"
    if [ -z "$__kline" ]; then
      echo "${name}: key file has an empty key: $key_file" >&2
      exit 78
    fi
    export ${keyVar}="$__kline"
    unset __kl __kline __kfirst __kt __kn __kmode __kauth __khit __khit2 __klines __kcreds
    if [ -n "''${SHMULCODE_DEBUG:-}" ]; then
      echo "${name}: debug: key loaded from $key_file into ${keyVar}" >&2
    fi
    ''}
    # ---- 8. validate required variables (names only, never values) ----
    missing=()
    ${resolver.mkRequiredChecks effectiveRequired}
    if [ ''${#missing[@]} -ne 0 ]; then
      echo "${name}: missing required variables: ''${missing[*]}" >&2
      echo "${name}: define them in ${if skipEnvFile then "the provider config (extraEnv / keyFile)" else "$env_file"}" >&2
      exit 78
    fi

    # ---- 9. documented auth conflict is non-blocking ----
    if [ -n "''${ANTHROPIC_AUTH_TOKEN:-}" ] && [ -n "''${ANTHROPIC_API_KEY:-}" ]; then
      echo "${name}: warning: both ANTHROPIC_AUTH_TOKEN and ANTHROPIC_API_KEY set; auth may not work as expected" >&2
    fi

    # ---- 10. exec must be the final statement ----
    exec ${commandExe} ${lib.escapeShellArgs extraArgs} "$@"
  '';
}
