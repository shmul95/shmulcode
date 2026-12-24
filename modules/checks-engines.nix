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
      engineEnv = import ../lib/engine-env.nix { inherit lib; };
      inst = import ./_instances.nix;
      reg = import ../lib/providers.nix { inherit lib; };
      ml = import ../lib/mk-instance-launchers.nix { inherit lib mkLauncher; };
      stubEnv = pkgs.writeShellApplication {
        name = "claude";
        text = ''
          for v in ANTHROPIC_BASE_URL ANTHROPIC_DEFAULT_OPUS_MODEL ANTHROPIC_DEFAULT_SONNET_MODEL ANTHROPIC_DEFAULT_HAIKU_MODEL ANTHROPIC_DEFAULT_FABLE_MODEL CLAUDE_CODE_SUBAGENT_MODEL; do
            echo "$v=''${!v:-}"
          done
        '';
      };
      engines = ml.mkEngines reg inst pkgs stubEnv;
      tierCases =
        let t = engineEnv.tierEnv; in
        # missing haiku -> sonnet
        (t { opus = "o"; sonnet = "s"; }).ANTHROPIC_DEFAULT_HAIKU_MODEL == "s"
        # missing sonnet and haiku -> opus
        && (t { opus = "o"; }).ANTHROPIC_DEFAULT_SONNET_MODEL == "o"
        && (t { opus = "o"; }).ANTHROPIC_DEFAULT_HAIKU_MODEL == "o"
        # FABLE = opus tier; absent without opus
        && (t { opus = "o"; sonnet = "s"; }).ANTHROPIC_DEFAULT_FABLE_MODEL == "o"
        && !((t { sonnet = "s"; }) ? ANTHROPIC_DEFAULT_FABLE_MODEL)
        # subagent: explicit wins, else sonnet
        && (t { opus = "o"; sonnet = "s"; subagent = "x"; }).CLAUDE_CODE_SUBAGENT_MODEL == "x"
        && (t { opus = "o"; sonnet = "s"; }).CLAUDE_CODE_SUBAGENT_MODEL == "s"
        && (t { }) == { };
      zaiEnv = engineEnv.ofRegistryEntry reg.zai;
      zaiOvr = engineEnv.ofRegistryEntry (reg // { zai = reg.zai // { models = reg.zai.models // { subagent = "ovr-sub"; }; }; }).zai;
      realCases =
        zaiEnv.ANTHROPIC_BASE_URL == "https://open.bigmodel.cn/api/anthropic"
        && zaiEnv.ANTHROPIC_DEFAULT_OPUS_MODEL == "glm-5.4"
        && zaiEnv.ANTHROPIC_DEFAULT_SONNET_MODEL == "glm-5.3-flash"
        && zaiEnv.ANTHROPIC_DEFAULT_HAIKU_MODEL == "glm-4.5-air"
        && zaiEnv.ANTHROPIC_DEFAULT_FABLE_MODEL == "glm-5.4"
        && zaiEnv.CLAUDE_CODE_SUBAGENT_MODEL == "glm-5.3-flash"
        && zaiOvr.CLAUDE_CODE_SUBAGENT_MODEL == "ovr-sub";
      routing = lib.concatMapStringsSep " " (v: "${v}=1") useVars;
      # WR-05: forcing the engine names forces the name rule (eval-only).
      tryNames = i: builtins.tryEval
        (builtins.deepSeq (builtins.attrNames (ml.mkEngines reg i pkgs stubEnv)) true);
      engineNameDriftRejected =
        !(tryNames { zx = inst.zcode // { name = "zx"; }; }).success
        && !(tryNames { zcode = inst.zcode // { envName = "zx"; }; }).success;
      engineNamesAccepted = (tryNames inst).success;
    in
    assert lib.assertMsg tierCases "engine-env tierEnv fallback cases failed";
    assert lib.assertMsg realCases "engine-env real zai registry cases failed";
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

      checks.engines-env = pkgs.runCommand "shmulcode-engines-env"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }
          pass() { echo "ok - $*"; }
          home="$TMPDIR/h"; mkdir -p "$home"
          envf="$TMPDIR/e.env"
          printf '%s\n' 'export ANTHROPIC_API_KEY=ENGINES-CANARY-0000' > "$envf"; chmod 600 "$envf"
          envf2="$TMPDIR/e2.env"
          printf '%s\n' 'export ANTHROPIC_API_KEY=ENGINES-CANARY-0000' 'export ANTHROPIC_BASE_URL=http://file.test' > "$envf2"; chmod 600 "$envf2"
          run() { # bin envfile
            env -i HOME="$home" PATH="${pkgs.coreutils}/bin" SHMULCODE_ENV_FILE="$2" "$1"
          }
          expect() { # out line
            grep -qxF -- "$2" "$1" || fail "missing $2 in $1"
          }
          run ${engines.zai}/bin/zcode "$envf" > "$TMPDIR/zai.out"
          for l in 'ANTHROPIC_BASE_URL=https://open.bigmodel.cn/api/anthropic' ANTHROPIC_DEFAULT_OPUS_MODEL=glm-5.4 ANTHROPIC_DEFAULT_SONNET_MODEL=glm-5.3-flash ANTHROPIC_DEFAULT_HAIKU_MODEL=glm-4.5-air ANTHROPIC_DEFAULT_FABLE_MODEL=glm-5.4 CLAUDE_CODE_SUBAGENT_MODEL=glm-5.3-flash; do expect "$TMPDIR/zai.out" "$l"; done
          pass "zai engine env"
          run ${engines.deepseek}/bin/deepcode "$envf" > "$TMPDIR/ds.out"
          for l in 'ANTHROPIC_DEFAULT_OPUS_MODEL=deepseek-v4-pro[1m]' 'ANTHROPIC_DEFAULT_SONNET_MODEL=deepseek-flash[1m]' ANTHROPIC_DEFAULT_HAIKU_MODEL=deepseek-flash 'ANTHROPIC_DEFAULT_FABLE_MODEL=deepseek-v4-pro[1m]' 'CLAUDE_CODE_SUBAGENT_MODEL=deepseek-flash[1m]'; do expect "$TMPDIR/ds.out" "$l"; done
          pass "deepseek engine env"
          run ${engines.xiaomi}/bin/mimocode "$envf" > "$TMPDIR/xm.out"
          for l in ANTHROPIC_DEFAULT_OPUS_MODEL=mimo-v2.6-pro ANTHROPIC_DEFAULT_SONNET_MODEL=mimo-v2.6-pro ANTHROPIC_DEFAULT_FABLE_MODEL=mimo-v2.6-pro CLAUDE_CODE_SUBAGENT_MODEL=mimo-v2.6-pro ANTHROPIC_DEFAULT_HAIKU_MODEL=mimo-v2.6-flash; do expect "$TMPDIR/xm.out" "$l"; done
          pass "xiaomi engine env"
          run ${engines.zai}/bin/zcode "$envf2" > "$TMPDIR/win.out"
          expect "$TMPDIR/win.out" ANTHROPIC_BASE_URL=http://file.test
          pass "env file wins over engine base URL"
          if grep -F ENGINES-CANARY "$TMPDIR"/*.out >/dev/null; then fail "canary leaked"; fi
          pass "canary absent"
          # grokcode has no provider: no engine env (D-23)
          g=${(ml.mkInstanceLaunchers inst pkgs stubEnv).grokcode}/bin/grokcode
          if grep -E "^ *export .?(ANTHROPIC_DEFAULT_|CLAUDE_CODE_SUBAGENT_MODEL)" "$g" >/dev/null; then fail "grokcode carries engine env"; fi
          pass "grokcode untouched"
          # WR-05: an engine whose env name drifts from the registry command
          # must be rejected (auto would test a different env file than the
          # engine reads); the real instances must be accepted.
          [ ${if engineNameDriftRejected then "1" else "0"} = 1 ] \
            || fail "engine env name drifting from the registry command was not rejected"
          [ ${if engineNamesAccepted then "1" else "0"} = 1 ] \
            || fail "real instances rejected by the engine name rule"
          pass "engine env name matches registry command"
          touch $out
        '';
    };
}
