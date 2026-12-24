# HOST-03: `nix run github:shmul95/shmulcode#claude` works with no Home
# Manager. apps.claude is the dispatcher's bin/claude; with a recording stub as
# the claude package, `claude --provider zai` resolves the env file from
# $HOME/.config/zcode/env (XDG_CONFIG_HOME unset), from $XDG_CONFIG_HOME, or
# from SHMULCODE_ENV_FILE (explicit --provider only, CR-03). Offline; a canary
# stands in for the key and is never printed.
{ ... }:
{
  perSystem = { config, pkgs, lib, ... }:
    let
      common = import ../tests/dispatch-common.nix { inherit pkgs lib; };
      inherit (common) recorder dispatcher reg;
      zai = reg.zai;
      realExe = lib.getExe config.packages.claude;
      appProgram = config.apps.claude.program;
    in
    {
      checks.claude-xdg-fallback = pkgs.runCommand "shmulcode-claude-xdg-fallback"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }
          ok() { echo "ok - $*"; }
          work="$TMPDIR/work"; mkdir -p "$work"
          DISP=${dispatcher}/bin/claude
          CANARY=XDGFB-CANARY-zai-key
          BASEURL=${lib.escapeShellArg zai.baseUrl}
          KEYVAR=${lib.escapeShellArg zai.authVar}
          CMD=${lib.escapeShellArg zai.command}

          # Test 1: the app program is the dispatcher's bin/claude.
          # Compared as strings inside the build (an eval-time assert here would
          # force perSystem config during structure evaluation).
          [ ${lib.escapeShellArg appProgram} = ${lib.escapeShellArg realExe} ] || fail "apps.claude.program != getExe packages.claude"
          case ${lib.escapeShellArg appProgram} in */bin/claude) ;; *) fail "apps.claude.program is not bin/claude" ;; esac
          [ -x ${lib.escapeShellArg appProgram} ] || fail "apps.claude.program not executable"
          ok "apps.claude.program == getExe packages.claude (bin/claude)"

          envval() { tr '\0' '\n' < "$1/env" | sed -n "s/^$2=//p"; }
          envhas() { tr '\0' '\n' < "$1/env" | grep -q "^$2="; }

          # run <label> <env words...> -- argv...  (env -i, PATH only)
          run() {
            local label=$1 got=0; shift
            local words=()
            while [ "$1" != "--" ]; do words+=("$1"); shift; done
            shift
            local rec="$work/$label.rec"
            rm -rf "$rec"; mkdir -p "$rec"
            env -i PATH=${pkgs.coreutils}/bin STUB_OUT="$rec" "''${words[@]}" \
              "$DISP" "$@" < /dev/null > "$work/$label.out" 2> "$work/$label.err" || got=$?
            echo "$got" > "$work/$label.rc"
          }
          mkenv() { printf 'export %s=%s\n' "$KEYVAR" "$CANARY" > "$1"; chmod 600 "$1"; }
          check_reach() {
            local l=$1
            [ "$(cat "$work/$l.rc")" = 0 ] || fail "$l: rc $(cat "$work/$l.rc"): $(cat "$work/$l.err")"
            [ "$(envval "$work/$l.rec" ANTHROPIC_BASE_URL)" = "$BASEURL" ] || fail "$l: base URL mismatch"
            envhas "$work/$l.rec" "$KEYVAR" || fail "$l: key var not set"
            [ "$(envval "$work/$l.rec" "$KEYVAR")" = "$CANARY" ] || fail "$l: key var value mismatch"
            ! envhas "$work/$l.rec" XDG_CONFIG_HOME || [ "$2" = xdg ] || fail "$l: XDG_CONFIG_HOME unexpectedly set"
          }

          # Test 2: HOME leg, XDG_CONFIG_HOME unset.
          mkdir -p "$work/h/.config/$CMD"; mkenv "$work/h/.config/$CMD/env"
          run home HOME="$work/h" -- --provider zai hi
          check_reach home home
          ok "HOME leg: \$HOME/.config/$CMD/env with XDG_CONFIG_HOME unset"

          # Test 3: XDG leg.
          mkdir -p "$work/h2" "$work/cfg/$CMD"; mkenv "$work/cfg/$CMD/env"
          run xdg HOME="$work/h2" XDG_CONFIG_HOME="$work/cfg" -- --provider zai hi
          check_reach xdg xdg
          ok "XDG leg: \$XDG_CONFIG_HOME/$CMD/env"

          # Test 4: SHMULCODE_ENV_FILE override, explicit --provider only.
          mkdir -p "$work/h3"; mkenv "$work/alt.env"
          run alt HOME="$work/h3" SHMULCODE_ENV_FILE="$work/alt.env" -- --provider zai hi
          check_reach alt alt
          ok "SHMULCODE_ENV_FILE with explicit --provider"
          run altno HOME="$work/h3" SHMULCODE_ENV_FILE="$work/alt.env" -- --model glm-5.4 hi
          [ "$(cat "$work/altno.rc")" = 64 ] || fail "altno: expected 64, got $(cat "$work/altno.rc")"
          [ ! -e "$work/altno.rec/argv" ] || fail "altno: stub ran despite CR-03 refusal"
          ok "SHMULCODE_ENV_FILE on a routed launch without --provider refused (exit 64), stub not run"

          # Test 5: passthrough unchanged; missing env file exits 78.
          run pt HOME="$work/h3" -- -p hi
          [ "$(cat "$work/pt.rc")" = 0 ] || fail "pt: rc $(cat "$work/pt.rc")"
          [ "$(tr '\0' ' ' < "$work/pt.rec/argv")" = "-p hi " ] || fail "pt: argv altered"
          ok "passthrough argv unchanged"
          mkdir -p "$work/h4"
          run miss HOME="$work/h4" -- --provider zai hi
          [ "$(cat "$work/miss.rc")" = 78 ] || fail "miss: expected 78, got $(cat "$work/miss.rc")"
          [ ! -e "$work/miss.rec/argv" ] || fail "miss: stub ran without env file"
          ok "missing env file with --provider zai exits 78"

          # T-20-04: the canary never reaches stdout/stderr.
          if cat "$work"/*.out "$work"/*.err | grep -F "$CANARY" >/dev/null; then fail "canary leaked to output"; fi
          ok "canary absent from captured output"
          mkdir -p $out
        '';
    };
}
