# HOST-01 / HOST-04: process-level proof of the HM-built `claude` dispatcher.
# A real Home Manager home is evaluated with the recorder stub as
# `claudeCodePackage` and fake `programs.rea` / `programs.shmulsidian` option
# modules; the dispatcher (`programs.shmulcode.claude.package`), the `zcode`
# alias and the engines are then run under `env -i` and the recorded argv/env
# is asserted. No live calls, no real claude-code, key values never printed.
{ inputs, config, ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      common = import ../tests/dispatch-common.nix { inherit pkgs lib; };
      inherit (common) recorder prelude esc reg;

      hmModule = import ../lib/hm-module.nix {
        inherit (inputs) nixpkgs;
        supportedSystems = config.systems;
        shmulcodePackages = inputs.self.packages;
      };

      reaMcp = "/nix/store/rea-fake-mcp.json";
      smMcp = "/nix/store/sm-fake-mcp.json";
      fakePacks = { lib, ... }: {
        options.programs.rea = {
          enable = lib.mkOption { type = lib.types.bool; default = false; };
          ghidra.enable = lib.mkOption { type = lib.types.bool; default = false; };
          android.enable = lib.mkOption { type = lib.types.bool; default = false; };
          mcpConfigFile = lib.mkOption { type = lib.types.str; default = reaMcp; };
        };
        options.programs.shmulsidian = {
          enable = lib.mkOption { type = lib.types.bool; default = false; };
          mcpConfigFile = lib.mkOption { type = lib.types.str; default = smMcp; };
        };
      };

      # WR-05: no sandbox-specific path. The baked keyFile names a variable the
      # engine and the dispatcher expand at runtime (like UNREADABLE_ROOT in
      # checks.nix), so the fixture lives under $work wherever the build runs.
      zaiKeyFile = "\${HMD_FIXTURE_ROOT}/fixture-zai.env";
      canary = "HMD-CANARY-zai-key";

      home = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          hmModule
          fakePacks
          {
            home.username = "shmulcode-hm-test";
            home.homeDirectory = "/home/shmulcode-hm-test";
            home.stateVersion = "26.11";
            programs.man.enable = false;
            xdg.mime.enable = false;
            manual.manpages.enable = false;

            programs.shmulcode.enable = true;
            programs.shmulcode.claudeCodePackage = recorder;
            programs.shmulcode.providers.zai = {
              enable = true;
              keyFile = zaiKeyFile;
            };
            programs.shmulcode.common.settings = { outputStyle = "Explanatory"; };
            programs.rea.enable = true;
            programs.shmulsidian.enable = true;
          }
        ];
      };

      hcfg = home.config.programs.shmulcode;
      dispatcher = hcfg.claude.package;
      alias = lib.findFirst (p: (p.name or "") == "zcode") null home.config.home.packages;
      engines = lib.attrValues hcfg.claude.engines;
      leakPaths = lib.concatMapStringsSep " " toString ([ dispatcher alias ] ++ engines);
      deepseek = reg.deepseek;
    in
    {
      checks.hm-dispatcher = pkgs.runCommand "shmulcode-hm-dispatcher"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.diffutils pkgs.jq ]; }
        ''
          ${prelude}
          DISP=${dispatcher}/bin/claude
          ALIAS=${alias}/bin/zcode
          REC=${recorder}/bin/claude
          REA=${reaMcp}; SM=${smMcp}

          # The fixture key file lives at the baked path ''${HMD_FIXTURE_ROOT}/...,
          # expanded at runtime; run_t passes HMD_FIXTURE_ROOT through env -i via AMB.
          HMD_FIXTURE_ROOT="$work/fixture"
          mkdir -p "$HMD_FIXTURE_ROOT"
          printf 'export ZAI_API_KEY=${canary}\n' > "$HMD_FIXTURE_ROOT/fixture-zai.env"
          chmod 600 "$HMD_FIXTURE_ROOT/fixture-zai.env"

          # nth index (0-based) of the first argv token equal to $2 at or after $3.
          idx() {
            local f=$1 want=$2 from=''${3:-0} a i
            mapfile -d "" -t a < "$f" || true
            for ((i = from; i < ''${#a[@]}; i++)); do
              if [ "''${a[i]}" = "$want" ]; then echo "$i"; return 0; fi
            done
            return 1
          }
          count() { # <argv-file> <token>
            local a n=0 t
            mapfile -d "" -t a < "$1" || true
            for t in "''${a[@]}"; do [ "$t" != "$2" ] || n=$((n + 1)); done
            echo "$n"
          }
          no_strict() { [ "$(count "$1" --strict-mcp-config)" = 0 ] || fail "$2: --strict-mcp-config present"; }

          # pack_order <rec-dir> <label>: --settings, then rea, then shmulsidian.
          pack_order() {
            local f=$1/argv n=$2 s r m
            s=$(idx "$f" --settings) || fail "$n: no --settings"
            r=$(idx "$f" --mcp-config "$s") || fail "$n: no --mcp-config after --settings"
            [ "$(tr '\0' '\n' < "$f" | sed -n "$((r + 2))p")" = "$REA" ] || fail "$n: first --mcp-config is not rea"
            m=$(idx "$f" --mcp-config "$((r + 1))") || fail "$n: no second --mcp-config"
            [ "$(tr '\0' '\n' < "$f" | sed -n "$((m + 2))p")" = "$SM" ] || fail "$n: second --mcp-config is not shmulsidian"
            [ "$(count "$f" --mcp-config)" = 2 ] || fail "$n: --mcp-config must appear exactly twice"
            [ "$(count "$f" --settings)" = 1 ] || fail "$n: --settings must appear exactly once"
            no_strict "$f" "$n"
          }

          setup_cfg
          AMB=( HMD_FIXTURE_ROOT="$HMD_FIXTURE_ROOT" ); STDIN="$work/empty.in"

          # ---- 1. passthrough with packs on: zero diff vs the direct stub (D-04) ----
          run_t "$REC" p-direct -- -p hi
          run_t "$DISP" p-disp -- -p hi
          cmp -s "$work/p-direct.rec/argv" "$work/p-disp.rec/argv" || fail "passthrough: argv differs"
          cmp -s "$work/p-direct.rec/env" "$work/p-disp.rec/env" || fail "passthrough: env differs"
          [ "$(cat "$work/p-direct.rc")" = "$(cat "$work/p-disp.rc")" ] || fail "passthrough: rc differs"
          [ "$(tr '\0' '|' < "$work/p-disp.rec/argv")" = "-p|hi|" ] || fail "passthrough: argv is not exactly -p hi"
          [ ! -s "$work/p-disp.err" ] || fail "passthrough: stderr not empty"
          echo "ok - passthrough zero-diff with packs enabled"

          # ---- 1b. --model <native alias> without --provider is passthrough (Phase 19 D-15) ----
          # Pinned deliberately (WR-04): no native engine, no pack args, no
          # --settings; `--provider anthropic` (test 3) is the way to get them.
          run_t "$REC" mo-direct -- --model opus hi
          run_t "$DISP" mo-disp -- --model opus hi
          [ "$(cat "$work/mo-disp.rc")" = 0 ] || fail "--model opus: rc $(cat "$work/mo-disp.rc")"
          [ "$(tr '\0' '|' < "$work/mo-disp.rec/argv")" = "--model|opus|hi|" ] || fail "--model opus: argv is not exactly --model opus hi"
          cmp -s "$work/mo-direct.rec/argv" "$work/mo-disp.rec/argv" || fail "--model opus: argv differs from direct"
          cmp -s "$work/mo-direct.rec/env" "$work/mo-disp.rec/env" || fail "--model opus: env differs from direct"
          [ "$(count "$work/mo-disp.rec/argv" --mcp-config)" = 0 ] || fail "--model opus: pack --mcp-config on passthrough"
          [ "$(count "$work/mo-disp.rec/argv" --settings)" = 0 ] || fail "--model opus: --settings on passthrough"
          ! envhas "$work/mo-disp.rec" SHMULCODE_PROVIDER || fail "--model opus: went through an engine"
          [ ! -s "$work/mo-disp.err" ] || fail "--model opus: stderr not empty"
          echo "ok - --model opus without --provider is untouched passthrough (no pack args)"

          # ---- 2. --provider zai: pack args in order ----
          run_t "$DISP" zai -- --provider zai hi
          [ "$(cat "$work/zai.rc")" = 0 ] || fail "zai: rc $(cat "$work/zai.rc")"
          pack_order "$work/zai.rec" zai
          [ "$(envval "$work/zai.rec" SHMULCODE_PROVIDER)" = zai ] || fail "zai: provider env"
          [ "$(tr '\0' '\n' < "$work/zai.rec/argv" | tail -n1)" = hi ] || fail "zai: trailing arg hi"
          envhas "$work/zai.rec" ZAI_API_KEY || envhas "$work/zai.rec" ANTHROPIC_API_KEY \
            || envhas "$work/zai.rec" ANTHROPIC_AUTH_TOKEN || fail "zai: no credential reached the engine"
          echo "ok - zai routed carries settings + rea + shmulsidian, never strict"

          # ---- 3. --provider anthropic: same pack args, no base url ----
          run_t "$DISP" nat -- --provider anthropic hi
          [ "$(cat "$work/nat.rc")" = 0 ] || fail "anthropic: rc $(cat "$work/nat.rc")"
          pack_order "$work/nat.rec" anthropic
          [ "$(envval "$work/nat.rec" SHMULCODE_PROVIDER)" = anthropic ] || fail "anthropic: provider env"
          ! envhas "$work/nat.rec" ANTHROPIC_BASE_URL || fail "anthropic: ANTHROPIC_BASE_URL leaked"
          echo "ok - anthropic routed carries pack args"

          # ---- 4. alias parity ----
          run_t "$ALIAS" al -- --x
          run_t "$DISP" dp -- --provider zai --x
          normalise_sid "$work/al.rec/argv" > "$work/al.argv"
          normalise_sid "$work/dp.rec/argv" > "$work/dp.argv"
          cmp -s "$work/al.argv" "$work/dp.argv" || fail "alias parity: argv differs"
          cmp -s "$work/al.rec/env" "$work/dp.rec/env" || fail "alias parity: env differs"
          [ "$(cat "$work/al.rc")" = "$(cat "$work/dp.rc")" ] || fail "alias parity: rc differs"
          pack_order "$work/al.rec" alias
          # Non-vacuity: a different provider is detected.
          run_t "$DISP" dn -- --provider deepseek --x
          normalise_sid "$work/dn.rec/argv" > "$work/dn.argv"
          if cmp -s "$work/al.rec/env" "$work/dn.rec/env"; then fail "alias parity harness is vacuous"; fi
          echo "ok - zcode == claude --provider zai"

          # ---- 5. non-enabled deepseek routes via the XDG env file (D-09/D-25) ----
          [ -s "$work/cfg/deepcode/env" ] || fail "fixture: deepcode env missing"
          [ "$(cat "$work/dn.rc")" = 0 ] || fail "deepseek: rc $(cat "$work/dn.rc")"
          [ "$(envval "$work/dn.rec" ANTHROPIC_BASE_URL)" = ${esc deepseek.baseUrl} ] || fail "deepseek: base url"
          envhas "$work/dn.rec" ${deepseek.authVar} || fail "deepseek: key var ${deepseek.authVar} absent"
          [ "$(envval "$work/dn.rec" SHMULCODE_PROVIDER)" = deepseek ] || fail "deepseek: provider env"
          pack_order "$work/dn.rec" deepseek
          rm -f "$work/cfg/deepcode/env"
          run_t "$DISP" dm -- --provider deepseek hi
          [ "$(cat "$work/dm.rc")" = 78 ] || fail "deepseek missing env: rc $(cat "$work/dm.rc"), want 78"
          [ ! -e "$work/dm.rec/argv" ] || fail "deepseek missing env: stub ran"
          echo "ok - non-enabled deepseek routable via XDG env file; missing -> 78"
          setup_cfg

          # ---- 6. --model auto credential parity (D-10, OQ-2) ----
          # OQ-2 (pinned deliberately): only ENABLED providers have a baked
          # credential pair. A non-enabled registry provider is never
          # "configured" for auto, even when its XDG env file exists. A later
          # change to this must update this assertion on purpose.
          now=$(date -u +%FT%TZ)
          cat > "$work/capA.json" <<EOF
          {"anthropic":{"kind":"windows","windows":[{"name":"7d","pct":97,"resets_at":null}],"fetched_at":"$now"}}
          EOF
          CACHE_PATH="$work/capA.json"
          run_t "$DISP" au1 -- --model auto
          [ "$(cat "$work/au1.rc")" = 0 ] || fail "auto1: rc $(cat "$work/au1.rc")"
          [ "$(envval "$work/au1.rec" SHMULCODE_PROVIDER)" = zai ] || fail "auto1: enabled zai must be eligible"
          pack_order "$work/au1.rec" auto1
          cat > "$work/capAZ.json" <<EOF
          {"anthropic":{"kind":"windows","windows":[{"name":"7d","pct":97,"resets_at":null}],"fetched_at":"$now"},
           "zai":{"kind":"windows","windows":[{"name":"5h","pct":99,"resets_at":null}],"fetched_at":"$now"}}
          EOF
          CACHE_PATH="$work/capAZ.json"
          run_t "$DISP" au2 -- --model auto
          [ "$(cat "$work/au2.rc")" = 0 ] || fail "auto2: rc $(cat "$work/au2.rc") (Phase 17: auto never exits)"
          got=$(envval "$work/au2.rec" SHMULCODE_PROVIDER)
          case "$got" in
            anthropic | zai) ;;
            *) fail "auto2: provider '$got' (non-enabled deepseek must be skipped for no credentials)" ;;
          esac
          [ "$got" != deepseek ] || fail "auto2: deepseek chosen"
          echo "ok - auto: zai eligible, non-enabled deepseek skipped (OQ-2)"
          CACHE_PATH="$work/none.json"

          # ---- 7. leak scan: canary never in outputs or store paths ----
          if grep -aq -- ${esc canary} "$work"/*.out "$work"/*.err; then fail "canary reached stdout/stderr"; fi
          # grep exit 2 (missing/unreadable path) must fail, not read as clean.
          leak_rc=0
          leak_hits=$(grep -rIlF -- ${esc canary} ${leakPaths}) || leak_rc=$?
          [ "$leak_rc" -le 1 ] || fail "leak scan: grep error (exit $leak_rc)"
          [ -z "$leak_hits" ] || fail "canary found in a store path"
          # Positive control: the scanner finds a planted canary.
          printf '%s\n' ${esc canary} > "$work/planted.txt"
          grep -qF -- ${esc canary} "$work/planted.txt" || fail "leak scanner broken"
          echo "ok - no key leak"

          touch $out
        '';
    };
}
