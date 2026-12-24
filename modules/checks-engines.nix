# Phase 19 plan 02 (D-18, D-19, D-37): engine hygiene. A stub claude prints
# non-secret variable values and key PRESENCE only; a canary stands in for the
# key and must never appear in any output. Every engine is run through `env -i`
# with explicit assignments so the sandbox environment cannot colour results.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      mkLauncher = import ../lib/mk-launcher.nix;

      stub = pkgs.writeShellApplication {
        name = "claude";
        text = ''
          for v in ${lib.concatStringsSep " " (useVars ++ [
            "CLAUDE_CODE_USE_POWERSHELL_TOOL" "CLAUDE_CODE_SUBAGENT_MODEL"
            "CLAUDE_CODE_AUTO_MODE_SERVER" "SHMULCODE_PROVIDER" "SHMULCODE_MODEL"
            "ANTHROPIC_BASE_URL" "HOME" "PATH"
          ])}; do
            if [ -n "''${!v+x}" ]; then
              case "$v" in
                PATH|HOME) echo "$v=SET" ;;
                *) echo "$v=''${!v}" ;;
              esac
            else
              echo "$v=UNSET"
            fi
          done
          if [ -n "''${ANTHROPIC_API_KEY+x}" ]; then echo "API_KEY=SET"; else echo "API_KEY=UNSET"; fi
        '';
      };

      gateway = mkLauncher {
        inherit pkgs;
        claudePackage = stub;
        name = "zcode";
      };
      native = mkLauncher {
        inherit pkgs;
        claudePackage = stub;
        name = "shmulcode-anthropic";
        native = true;
      };

      # Literal list, deliberately NOT derived from lib/hygiene.nix (else a
      # mutation of the fragment would mutate the oracle too).
      useVars = [ "CLAUDE_CODE_USE_BEDROCK" "CLAUDE_CODE_USE_VERTEX" "CLAUDE_CODE_USE_FOUNDRY" "CLAUDE_CODE_USE_GATEWAY" "CLAUDE_CODE_USE_MANTLE" "CLAUDE_CODE_USE_ANTHROPIC_AWS" "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD" ];
      routing = lib.concatMapStringsSep " " (v: "${v}=1") useVars;
    in
    {
      checks.engines-hygiene = pkgs.runCommand "shmulcode-engines-hygiene"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.bash ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }
          pass() { echo "ok - $*"; }
          GW=${gateway}/bin/zcode
          NV=${native}/bin/shmulcode-anthropic
          home="$TMPDIR/h"; mkdir -p "$home"
          envf="$TMPDIR/zcode.env"
          printf '%s\n' 'export ANTHROPIC_API_KEY=ENGINES-CANARY-0000' \
            'export ANTHROPIC_BASE_URL=https://example.test' > "$envf"
          chmod 600 "$envf"

          ambient="ANTHROPIC_API_KEY=ENGINES-CANARY-AMBIENT ANTHROPIC_BASE_URL=http://ambient ${routing} CLAUDE_CODE_USE_POWERSHELL_TOOL=1 CLAUDE_CODE_SUBAGENT_MODEL=ambient-sub SHMULCODE_PROVIDER=zai SHMULCODE_MODEL=glm-5.4 CLAUDE_CODE_AUTO_MODE_SERVER=1"

          # shellcheck disable=SC2086
          env -i HOME="$home" PATH="${pkgs.coreutils}/bin" $ambient SHMULCODE_ENV_FILE="$envf" "$GW" > "$TMPDIR/gw.out" 2> "$TMPDIR/gw.err" || fail "gateway engine exited non-zero"
          # shellcheck disable=SC2086
          env -i HOME="$home" PATH="${pkgs.coreutils}/bin" $ambient "$NV" > "$TMPDIR/nv.out" 2> "$TMPDIR/nv.err" || fail "native engine exited non-zero (no env file present)"

          for v in ${lib.concatStringsSep " " useVars}; do
            grep -qx "$v=UNSET" "$TMPDIR/gw.out" || fail "gateway: $v survived"
            grep -qx "$v=UNSET" "$TMPDIR/nv.out" || fail "native: $v survived"
          done
          grep -qx 'CLAUDE_CODE_SUBAGENT_MODEL=UNSET' "$TMPDIR/gw.out" || fail "gateway: ambient SUBAGENT_MODEL survived"
          grep -qx 'CLAUDE_CODE_SUBAGENT_MODEL=UNSET' "$TMPDIR/nv.out" || fail "native: SUBAGENT_MODEL survived"
          grep -qx 'ANTHROPIC_BASE_URL=http://ambient' "$TMPDIR/gw.out" && fail "gateway: ambient base URL survived"
          grep -qx 'ANTHROPIC_BASE_URL=https://example.test' "$TMPDIR/gw.out" || fail "gateway: env file base URL missing"
          grep -qx 'API_KEY=SET' "$TMPDIR/gw.out" || fail "gateway: key from env file missing"
          pass "gateway engine scrubs routing env"

          for f in gw nv; do
            grep -qx 'CLAUDE_CODE_USE_POWERSHELL_TOOL=1' "$TMPDIR/$f.out" || fail "$f: POWERSHELL_TOOL was touched"
            grep -qx 'SHMULCODE_PROVIDER=zai' "$TMPDIR/$f.out" || fail "$f: SHMULCODE_PROVIDER was touched"
            grep -qx 'SHMULCODE_MODEL=glm-5.4' "$TMPDIR/$f.out" || fail "$f: SHMULCODE_MODEL was touched"
          done
          grep -qx 'CLAUDE_CODE_AUTO_MODE_SERVER=0' "$TMPDIR/gw.out" || fail "gateway: AUTO_MODE_SERVER not 0"
          pass "POWERSHELL_TOOL and SHMULCODE_* untouched"

          grep -qx 'CLAUDE_CODE_AUTO_MODE_SERVER=UNSET' "$TMPDIR/nv.out" || fail "native: AUTO_MODE_SERVER set"
          grep -qx 'ANTHROPIC_BASE_URL=UNSET' "$TMPDIR/nv.out" || fail "native: base URL survived"
          grep -qx 'API_KEY=UNSET' "$TMPDIR/nv.out" || fail "native: API key survived"
          grep -qx 'HOME=SET' "$TMPDIR/nv.out" || fail "native: HOME lost"
          grep -qx 'PATH=SET' "$TMPDIR/nv.out" || fail "native: PATH lost"
          pass "native engine clears all routing env, keeps HOME and PATH"

          if grep -R 'ENGINES-CANARY' "$TMPDIR"/*.out "$TMPDIR"/*.err >/dev/null; then fail "canary leaked"; fi
          pass "canary absent from all output"

          # static
          for s in $GW $NV; do
            if grep -E 'unset.*SHMULCODE' "$s" >/dev/null; then fail "hygiene unsets SHMULCODE_*: $s"; fi
            if grep -F 'CLAUDE_CODE_USE_*' "$s" >/dev/null; then fail "glob unset in $s"; fi
          done
          if grep -q env_file "$NV"; then fail "native script contains env_file"; fi
          pass "static script checks"
          touch $out
        '';
    };
}
