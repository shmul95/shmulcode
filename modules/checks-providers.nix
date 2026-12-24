# Checks for the provider registry, keyFile, the common model selector and the
# usage scripts. Everything is stubbed: no network, no real claude-code, no
# real secrets.
{ inputs, config, ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      hmModule = import ../lib/hm-module.nix {
        inherit (inputs) nixpkgs;
        supportedSystems = config.systems;
        shmulcodePackages = inputs.self.packages;
      };

      stub = pkgs.writeShellApplication {
        name = "claude";
        text = ''
          echo "ARGV: $*"
          echo "BASE=''${ANTHROPIC_BASE_URL:-}"
          echo "OPUS=''${ANTHROPIC_DEFAULT_OPUS_MODEL:-}"
          echo "SONNET=''${ANTHROPIC_DEFAULT_SONNET_MODEL:-}"
          echo "HAIKU=''${ANTHROPIC_DEFAULT_HAIKU_MODEL:-}"
          echo "SUB=''${CLAUDE_CODE_SUBAGENT_MODEL:-}"
          echo "KEYLEN=''${#ANTHROPIC_API_KEY}"
          echo "KEYVAL=''${ANTHROPIC_API_KEY:-}"
        '';
      };

      home = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          {
            home.username = "shmulcode-prov-test";
            home.homeDirectory = "/home/shmulcode-prov-test";
            home.stateVersion = "26.11";
            programs.man.enable = false;
            xdg.mime.enable = false;
            manual.manpages.enable = false;
          }
          hmModule
          {
            programs.shmulcode = {
              claudeCodePackage = stub;
              common.models.subagent = "common-sub";
              common.settings.outputStyle = "Explanatory";
              providers = {
                zai = {
                  enable = true;
                  keyFile = "/tmp/shmulcode-check-zkey";
                  settings.availableModels = [ "sonnet" ];
                  usage.headers = { bigmodel-organization = "org-x"; bigmodel-project = "proj-x"; };
                  package = stub;
                };
                deepseek = {
                  enable = true;
                  keyFile = "/tmp/shmulcode-check-dkey";
                  package = stub;
                };
                xiaomi = {
                  enable = true;
                  keyFile = "/tmp/shmulcode-check-mkey";
                  package = stub;
                };
              };
            };
          }
        ];
      };

      # Second config: REG-06 tier override, extraModels, D-04 shared key file,
      # catalog JSON. Shares one key file between zai and deepseek.
      home2 = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          {
            home.username = "shmulcode-prov-test";
            home.homeDirectory = "/home/shmulcode-prov-test";
            home.stateVersion = "26.11";
            programs.man.enable = false;
            xdg.mime.enable = false;
            manual.manpages.enable = false;
          }
          hmModule
          {
            programs.shmulcode.claudeCodePackage = stub;
            programs.shmulcode.providers = {
              zai = {
                enable = true;
                keyFile = "/tmp/shmulcode-check-shared";
                models.opus = "glm-5.1";
                extraModels = [ "glm-9" ];
                package = stub;
              };
              deepseek = {
                enable = true;
                keyFile = "/tmp/shmulcode-check-shared";
                package = stub;
              };
              xiaomi = {
                enable = true;
                keyFile = "/tmp/shmulcode-check-leak";
                requiredVars = [ "NOPE_NOT_SET" ];
                package = stub;
              };
            };
          }
        ];
      };
      # Phase 20: zcode/deepcode/mimocode in home.packages are now ALIASES onto the
      # dispatcher; the env/argv assertions run against the ENGINES (claude.engines).
      idOf = { zcode = "zai"; deepcode = "deepseek"; mimocode = "xiaomi"; };
      pkgNamed2 = n: home2.config.programs.shmulcode.claude.engines.${idOf.${n}};
      catalogFile = home2.config.programs.shmulcode.catalog;
      providerTableFile = home2.config.programs.shmulcode.providerTable;

      pkgNamed = n: home.config.programs.shmulcode.claude.engines.${idOf.${n}};
      aliasPkgs = lib.filter (p: builtins.elem (p.name or "") [ "zcode" "deepcode" "mimocode" ]) home.config.home.packages;
      allEngines = builtins.attrValues home.config.programs.shmulcode.claude.engines;
      dispatcherPkg = home.config.programs.shmulcode.claude.package;
      um = home.config.programs.shmulcode.usage;
    in
    {
      checks.provider-registry = pkgs.runCommand "provider-registry"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.gnugrep ]; }
        ''
          printf 'ANTHROPIC_API_KEY="sk-zzzzzzzz"\n' > /tmp/shmulcode-check-zkey   # 11 chars
          printf 'rawkey-dddd\n'                     > /tmp/shmulcode-check-dkey   # 11 chars
          printf 'k\n'                               > /tmp/shmulcode-check-mkey
          chmod 600 /tmp/shmulcode-check-*

          res="$(${lib.getExe (pkgNamed "zcode")} hello)"
          echo "$res"
          grep -qx 'BASE=https://open.bigmodel.cn/api/anthropic' <<<"$res"
          grep -qx 'OPUS=glm-5.4' <<<"$res"
          grep -qx 'SONNET=glm-5.3-flash' <<<"$res"
          grep -qx 'HAIKU=glm-4.5-air' <<<"$res"
          grep -qx 'KEYVAL=sk-zzzzzzzz' <<<"$res"
          grep -qx 'SUB=common-sub' <<<"$res"
          grep -qx 'KEYLEN=11' <<<"$res"
          s="$(sed -n 's/^ARGV: --settings \([^ ]*\) hello$/\1/p' <<<"$res")"
          test -n "$s"
          jq -e '.outputStyle == "Explanatory" and .availableModels == ["sonnet"] and (has("model") | not)' "$s"

          res="$(${lib.getExe (pkgNamed "deepcode")})"
          grep -qx 'KEYVAL=rawkey-dddd' <<<"$res"
          grep -qxF 'OPUS=deepseek-v4-pro[1m]' <<<"$res"
          grep -qxF 'SONNET=deepseek-flash[1m]' <<<"$res"
          grep -qxF 'HAIKU=deepseek-flash' <<<"$res"
          grep -qx 'BASE=https://api.deepseek.com/anthropic' <<<"$res"
          grep -qx 'KEYLEN=11' <<<"$res"
          s="$(sed -n 's/^ARGV: --settings \([^ ]*\)$/\1/p' <<<"$res")"
          jq -e '.model == "deepseek-flash[1m]"' "$s"

          res="$(${lib.getExe (pkgNamed "mimocode")})"
          grep -qx 'HAIKU=mimo-v2.6-flash' <<<"$res"
          s="$(sed -n 's/^ARGV: --settings \([^ ]*\)$/\1/p' <<<"$res")"
          jq -e '.model == "mimo-v2.6-pro"' "$s"

          # Public values only in the store: the key never appears in any launcher.
          if grep -rl 'sk-zzzzzzzz\|rawkey-dddd' ${pkgNamed "zcode"} ${pkgNamed "deepcode"} ${dispatcherPkg} ${lib.concatStringsSep " " (map toString aliasPkgs)} ${lib.concatStringsSep " " (map toString allEngines)} >/dev/null; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi

          # Usage manifest: providers with a usage block and a key path only.
          jq -e '.providers.zai.usage.kind == "glm-quota"
                 and .providers.deepseek.usage.kind == "deepseek-balance"
                 and .providers.zai.keyFile == "/tmp/shmulcode-check-zkey"
                 and .providers.zai.usage.headers["bigmodel-project"] == "proj-x"
                 and .providers.zai.keyVar == "ZAI_API_KEY"
                 and .providers.zai.authVar == "ANTHROPIC_API_KEY"
                 and ([.providers[].usage | has("label")] | any | not)
                 and (.providers | has("xiaomi") | not)' ${um.manifest}
          if grep -q 'sk-zzzzzzzz' ${um.manifest}; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi

          # REG-06 + D-04: second config. One shared key file serves two providers.
          printf 'ANTHROPIC_API_KEY=akey\nDEEPSEEK_API_KEY=dkey\nZAI_API_KEY=zkey\n' > /tmp/shmulcode-check-shared
          printf 'sk-leakcanary\n' > /tmp/shmulcode-check-leak
          chmod 600 /tmp/shmulcode-check-*
          res="$(${lib.getExe (pkgNamed2 "zcode")})"
          grep -qx 'OPUS=glm-5.1' <<<"$res"                 # host override wins (REG-06)
          grep -qx 'SONNET=glm-5.3-flash' <<<"$res"         # untouched tiers keep registry values
          grep -qx 'HAIKU=glm-4.5-air' <<<"$res"
          grep -qx 'KEYVAL=zkey' <<<"$res"
          res="$(${lib.getExe (pkgNamed2 "deepcode")})"
          grep -qx 'KEYVAL=dkey' <<<"$res"
          grep -qxF 'OPUS=deepseek-v4-pro[1m]' <<<"$res"
          # a missing-variable failure never echoes the key value
          set +e; err="$(${lib.getExe (pkgNamed2 "mimocode")} 2>&1 >/dev/null)"; rc=$?; set -e
          [ "$rc" -eq 78 ] || { echo "expected exit 78, got $rc"; exit 1; }
          grep -q 'NOPE_NOT_SET' <<<"$err"
          if grep -q 'sk-leakcanary' <<<"$err"; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi
          # CR-01: a shared file without MIMO_API_KEY never yields another
          # provider's key; the launcher exits 78 before exec.
          printf 'ANTHROPIC_API_KEY=ak-canary\nDEEPSEEK_API_KEY=dk-canary\n' > /tmp/shmulcode-check-leak
          set +e; lout="$(${lib.getExe (pkgNamed2 "mimocode")} 2>/dev/null)"; rc=$?
          err="$(${lib.getExe (pkgNamed2 "mimocode")} 2>&1 >/dev/null)"; set -e
          [ "$rc" -eq 78 ] || { echo "CR-01: expected exit 78 for shared file without MIMO_API_KEY, got $rc"; exit 1; }
          grep -q 'MIMO_API_KEY not found' <<<"$err"
          if grep -q 'canary' <<<"$lout$err"; then echo "CR-01: another provider's key was used"; exit 1; fi

          # Catalog JSON: public data only, extraModels merged, no key path.
          jq -e '.version == 1
                 and (.providers.zai.models | map(.id) | index("glm-5.4") != null)
                 and (.providers.zai.models | map(.id) | index("glm-9") != null)
                 and .providers.zai.tiers.opus == "glm-5.1"
                 and (.providers.deepseek.models | map(select(.id == "deepseek-v4-pro")) | .[0].oneM == true)' ${catalogFile}
          if grep -q 'shmulcode-check' ${catalogFile}; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi

          # Provider table (Phase 16 resolver input): same builder as the flake
          # side; REG-06 tier override + extraModels flow into the table; v2
          # shape with normalized tiers; PUBLIC data only.
          jq -e '.version == 2
                 and .native.provider == "anthropic"
                 and .providers.zai.tiers.opus == { id: "glm-5.1", oneM: false }
                 and .providers.zai.tiers.sonnet == { id: "glm-5.3-flash", oneM: false }
                 and (.providers.zai.catalog | map(.id) | index("glm-9") != null)
                 and .providers.deepseek.tiers.opus == { id: "deepseek-v4-pro", oneM: true }
                 and .providers.xiaomi.tiers.haiku == { id: "mimo-v2.6-flash", oneM: false }
                 and .providers.anthropic.baseUrl == false' ${providerTableFile}
          if grep -qE 'keyVar|authVar|API_KEY|keyFile|agenix|sops' ${providerTableFile}; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi
          touch $out
        '';

      checks.usage-scripts = pkgs.runCommand "usage-scripts"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.gnugrep ]; }
        ''
          mkdir -p bin
          cat > bin/curl <<'STUB'
          #!${pkgs.runtimeShell}
          # Keys arrive on stdin (-K -) only; argv is logged separately so the
          # check can assert no Authorization header ever reaches argv (CR-02).
          echo "$*" >> "$CURL_LOG.argv"
          cfg=""
          for a in "$@"; do [ "$a" = "-K" ] && cfg="$(cat)"; done
          echo "$* $(printf '%s' "$cfg" | tr '\n' ' ')" >> "$CURL_LOG"
          for a in "$@"; do u="$a"; done
          case "$u" in
            *deepseek*) echo '{"balance_infos":[{"currency":"CNY","total_balance":"8.93"},{"currency":"USD","total_balance":"0.00"}]}';;
            *glm-ok*)   echo '{"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","percentage":100,"nextResetTime":1779792169974},{"type":"TOKENS_LIMIT","percentage":67,"nextResetTime":1779964969979}]}}';;
            *glm-credit*) echo '{"success":true,"data":{"limits":[{"type":"CREDIT_LIMIT","unit":6,"number":1,"percentage":10,"nextResetTime":1779964969979},{"type":"CREDIT_LIMIT","unit":3,"number":5,"usage":2000,"currentValue":930,"remaining":1069,"percentage":46,"nextResetTime":1779792169974},{"type":"TIME_LIMIT","unit":5,"percentage":0}]}}';;
            *glm-none*) echo '{"code":500,"success":false}';;
            *) exit 22;;
          esac
          STUB
          chmod +x bin/curl
          printf 'ANTHROPIC_API_KEY=sk-ds\n' > ds.key
          printf 'rawglm\n' > glm.key
          cat > m.json <<JSON
          {"providers":{
            "deepseek":{"keyFile":"$PWD/ds.key","usage":{"kind":"deepseek-balance","url":"https://deepseek.test/b","color":"1;2;3"}},
            "zai":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-ok.test/q","color":"4;5;6"}},
            "credit":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-credit.test/q?type=2","color":"2;3;4","headers":{"bigmodel-organization":"org-1","bigmodel-project":"proj-1"}}},
            "noplan":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-none.test/q","color":"7;8;9"}},
            "nokey":{"keyFile":"$PWD/missing","usage":{"kind":"glm-quota","url":"https://glm-ok.test/q","color":"7;8;9"}}}}
          JSON
          export SHMULCODE_USAGE_MANIFEST=$PWD/m.json SHMULCODE_USAGE_CACHE=$PWD/cache.json
          export SHMULCODE_CURL=$PWD/bin/curl
          export CURL_LOG=$PWD/curl.log
          strip() { sed 's/\x1b\[[0-9;]*m//g'; }

          ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e '(keys | sort) == ["credit","deepseek","zai"]
                 and .deepseek.cny == "8.93"
                 and .zai.windows[0].pct == 100 and .zai.windows[1].pct == 67
                 and ([.[] | .source == "refresh" and (.fetched_at | type == "string")] | all)' cache.json
          # credit plan: windows by unit (weekly listed first), pct = currentValue/usage
          jq -e '.credit.windows[0].name == "5h" and .credit.windows[0].pct == 46.5
                 and .credit.windows[1].name == "7d" and .credit.windows[1].pct == 10' cache.json
          # team-plan headers reach curl
          grep -q 'bigmodel-organization: org-1' curl.log
          grep -q 'bigmodel-project: proj-1' curl.log

          # a failing fetch keeps the previous values and records the error
          sed -i 's/glm-ok/glm-broken/' m.json
          ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e '.zai.windows[0].pct == 100 and .zai.error == "fetch failed"' cache.json

          # status line: wrapped output first, usage on its own second line, bars
          export SHMULCODE_USAGE_CACHE=$PWD/cache2.json
          echo '{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1},"seven_day":{"used_percentage":17,"resets_at":2}}}' \
            | ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL > o.txt
          test "$(sed -n 1p o.txt)" = ORIGINAL
          sed -n 2p o.txt | grep -q '████░░░░░░ 42%'
          sed -n 2p o.txt | grep -q '█░░░░░░░░░ 17%'
          sed -n 2p o.txt | strip | grep -q '^anthropic'
          jq -e '.anthropic.windows | length == 2' cache2.json
          jq -e '.anthropic.source == "statusline" and has("claude") == false' cache2.json

          # opt-out restores a byte-identical passthrough
          echo '{}' | SHMULCODE_STATUSLINE_USAGE=0 ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL > o2.txt
          test "$(cat o2.txt)" = ORIGINAL

          # --- D-15 legacy keys -------------------------------------------
          now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
          win() { echo "{\"kind\":\"windows\",\"color\":\"1;2;3\",\"windows\":[{\"name\":\"5h\",\"pct\":$1}],\"fetched_at\":\"$now\",\"error\":null}"; }
          bal="{\"kind\":\"balance\",\"color\":\"1;2;3\",\"cny\":\"8.93\",\"fetched_at\":\"$now\",\"error\":null}"
          export SHMULCODE_STATUSLINE_NOCACHE=1

          # (a) legacy-only keys render one segment per provider, labelled by id
          export SHMULCODE_USAGE_CACHE=$PWD/cache3.json
          echo "{\"claude\":$(win 33),\"deepcode\":$bal}" > cache3.json
          echo '{}' | ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL | sed -n 2p | strip > l3.txt
          test "$(grep -o 'anthropic' l3.txt | wc -l)" -eq 1
          test "$(grep -o 'deepseek' l3.txt | wc -l)" -eq 1
          if grep -qw 'CL\|GL\|DS' l3.txt; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi
          grep -q '33%' l3.txt

          # (b) both keys: the new one wins, the legacy one is not rendered
          export SHMULCODE_USAGE_CACHE=$PWD/cache4.json
          echo "{\"claude\":$(win 11),\"anthropic\":$(win 77)}" > cache4.json
          echo '{}' | ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL | sed -n 2p | strip > l4.txt
          test "$(grep -o 'anthropic' l4.txt | wc -l)" -eq 1
          grep -q '77%' l4.txt
          if grep -q '11%' l4.txt; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi
          unset SHMULCODE_STATUSLINE_NOCACHE

          # (c) refresh over a legacy-only entry leaves the id key alone
          export SHMULCODE_USAGE_CACHE=$PWD/cache5.json
          echo "{\"deepcode\":$bal}" > cache5.json
          cat > m5.json <<JSON
          {"providers":{"deepseek":{"keyFile":"$PWD/ds.key","usage":{"kind":"deepseek-balance","url":"https://deepseek.test/b","color":"1;2;3"}}}}
          JSON
          SHMULCODE_USAGE_MANIFEST=$PWD/m5.json ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e 'keys == ["deepseek"] and .deepseek.source == "refresh"' cache5.json

          # (d) drop_entry removes the id and its legacy twin
          export SHMULCODE_USAGE_CACHE=$PWD/cache6.json
          echo "{\"deepcode\":$bal,\"deepseek\":$bal}" > cache6.json
          cat > m6.json <<JSON
          {"providers":{"deepseek":{"keyFile":"$PWD/missing","usage":{"kind":"deepseek-balance","url":"https://deepseek.test/b","color":"1;2;3"}}}}
          JSON
          SHMULCODE_USAGE_MANIFEST=$PWD/m6.json ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e 'keys == []' cache6.json

          # statusline writer deletes the legacy claude twin in the same write
          export SHMULCODE_USAGE_CACHE=$PWD/cache7.json
          echo "{\"claude\":$(win 5)}" > cache7.json
          echo '{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1}}}' \
            | ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL > /dev/null
          jq -e 'keys == ["anthropic"] and .anthropic.source == "statusline"' cache7.json

          # WR-04: a valid but non-object cache is treated as empty, not wiped to nothing
          export SHMULCODE_USAGE_CACHE=$PWD/cache9.json
          echo '[]' > cache9.json
          SHMULCODE_USAGE_MANIFEST=$PWD/m5.json ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e 'keys == ["deepseek"]' cache9.json

          # (e) D-04: one shared key file, distinct keyVar per provider
          export SHMULCODE_USAGE_CACHE=$PWD/cache8.json CURL_LOG=$PWD/curl8.log
          printf 'ANTHROPIC_API_KEY=ak-secret-3\nZAI_API_KEY=zk-secret-1\nDEEPSEEK_API_KEY=dk-secret-2\n' > shared.key
          printf 'ANTHROPIC_API_KEY=ao-secret-4\n' > only-auth.key
          printf 'ANTHROPIC_API_KEY=mx-secret-6\nDEEPSEEK_API_KEY=mx-secret-7\n' > mixed.key
          cat > m8.json <<JSON
          {"providers":{
            "zai":{"keyFile":"$PWD/shared.key","keyVar":"ZAI_API_KEY","authVar":"ANTHROPIC_API_KEY","usage":{"kind":"glm-quota","url":"https://glm-ok.test/q","color":"4;5;6"}},
            "deepseek":{"keyFile":"$PWD/shared.key","keyVar":"DEEPSEEK_API_KEY","authVar":"ANTHROPIC_API_KEY","usage":{"kind":"deepseek-balance","url":"https://deepseek.test/b","color":"1;2;3"}},
            "credit":{"keyFile":"$PWD/glm.key","keyVar":"ZAI_API_KEY","authVar":"ANTHROPIC_API_KEY","usage":{"kind":"glm-quota","url":"https://glm-credit.test/q","color":"2;3;4"}},
            "noplan":{"keyFile":"$PWD/only-auth.key","keyVar":"ZAI_API_KEY","authVar":"ANTHROPIC_API_KEY","usage":{"kind":"glm-quota","url":"https://glm-none.test/q","color":"2;3;4"}},
            "mixed":{"keyFile":"$PWD/mixed.key","keyVar":"ZAI_API_KEY","authVar":"ANTHROPIC_API_KEY","usage":{"kind":"glm-quota","url":"https://glm-ok.test/mixed","color":"2;3;4"}}}}
          JSON
          SHMULCODE_USAGE_MANIFEST=$PWD/m8.json ${um.refresh}/bin/shmulcode-usage-refresh > r8.out 2>&1
          grep -q 'glm-ok.*' curl8.log
          grep 'glm-ok' curl8.log | grep -q 'Authorization: zk-secret-1'
          grep 'deepseek' curl8.log | grep -q 'Authorization: Bearer dk-secret-2'
          grep 'glm-credit' curl8.log | grep -q 'Authorization: rawglm'
          # single-variable legacy file: unambiguous, so ANTHROPIC_API_KEY= is used
          grep 'glm-none' curl8.log | grep -q 'Authorization: ao-secret-4'
          # CR-01: a shared file without ZAI_API_KEY sends nothing at all
          if grep -q 'mixed\|mx-secret' curl8.log; then echo "CR-01: shared file sent another provider's key"; exit 1; fi
          jq -e '(keys | sort) == ["credit","deepseek","zai"]' cache8.json
          # CR-02: no key ever reaches curl's argv
          if grep -q 'Authorization\|secret\|rawglm' curl.log.argv curl8.log.argv; then echo "CR-02: key on curl argv"; exit 1; fi
          # no key value reaches refresh output or the cache
          if grep -q 'secret' r8.out cache8.json; then echo "negative assertion failed (leak/unexpected match)"; exit 1; fi
          touch $out
        '';
    };
}
