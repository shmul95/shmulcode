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
      pkgNamed2 = n: lib.findFirst (p: (p.name or "") == n) (throw "no package ${n}") home2.config.home.packages;
      catalogFile = home2.config.programs.shmulcode.catalog;

      pkgNamed = n: lib.findFirst (p: (p.name or "") == n) (throw "no package ${n}") home.config.home.packages;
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
          ! grep -rl 'sk-zzzzzzzz\|rawkey-dddd' ${pkgNamed "zcode"} ${pkgNamed "deepcode"} >/dev/null

          # Usage manifest: providers with a usage block and a key path only.
          jq -e '.providers.zai.usage.kind == "glm-quota"
                 and .providers.deepseek.usage.kind == "deepseek-balance"
                 and .providers.zai.keyFile == "/tmp/shmulcode-check-zkey"
                 and .providers.zai.usage.headers["bigmodel-project"] == "proj-x"
                 and .providers.zai.usage.label == "GL"
                 and (.providers | has("xiaomi") | not)' ${um.manifest}
          ! grep -q 'sk-zzzzzzzz' ${um.manifest}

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
          ! grep -q 'sk-leakcanary' <<<"$err"

          # Catalog JSON: public data only, extraModels merged, no key path.
          jq -e '.version == 1
                 and (.providers.zai.models | map(.id) | index("glm-5.4") != null)
                 and (.providers.zai.models | map(.id) | index("glm-9") != null)
                 and .providers.zai.tiers.opus == "glm-5.1"
                 and (.providers.deepseek.models | map(select(.id == "deepseek-v4-pro")) | .[0].oneM == true)' ${catalogFile}
          ! grep -q 'shmulcode-check' ${catalogFile}
          touch $out
        '';

      checks.usage-scripts = pkgs.runCommand "usage-scripts"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.gnugrep ]; }
        ''
          mkdir -p bin
          cat > bin/curl <<'STUB'
          #!${pkgs.runtimeShell}
          echo "$*" >> "$CURL_LOG"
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
            "deepcode":{"keyFile":"$PWD/ds.key","usage":{"kind":"deepseek-balance","url":"https://deepseek.test/b","label":"DS","color":"1;2;3"}},
            "zcode":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-ok.test/q","label":"GL","color":"4;5;6"}},
            "credit":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-credit.test/q?type=2","label":"GC","color":"2;3;4","headers":{"bigmodel-organization":"org-1","bigmodel-project":"proj-1"}}},
            "noplan":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-none.test/q","label":"GN","color":"7;8;9"}},
            "nokey":{"keyFile":"$PWD/missing","usage":{"kind":"glm-quota","url":"https://glm-ok.test/q","label":"NK","color":"7;8;9"}}}}
          JSON
          export SHMULCODE_USAGE_MANIFEST=$PWD/m.json SHMULCODE_USAGE_CACHE=$PWD/cache.json
          export SHMULCODE_CURL=$PWD/bin/curl
          export CURL_LOG=$PWD/curl.log

          ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e '(keys | sort) == ["credit","deepcode","zcode"]
                 and .deepcode.cny == "8.93"
                 and .zcode.windows[0].pct == 100 and .zcode.windows[1].pct == 67' cache.json
          # credit plan: windows by unit (weekly listed first), pct = currentValue/usage
          jq -e '.credit.windows[0].name == "5h" and .credit.windows[0].pct == 46.5
                 and .credit.windows[1].name == "7d" and .credit.windows[1].pct == 10' cache.json
          # team-plan headers reach curl
          grep -q 'bigmodel-organization: org-1' curl.log
          grep -q 'bigmodel-project: proj-1' curl.log

          # a failing fetch keeps the previous values and records the error
          sed -i 's/glm-ok/glm-broken/' m.json
          ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e '.zcode.windows[0].pct == 100 and .zcode.error == "fetch failed"' cache.json

          # status line: wrapped output first, usage on its own second line, bars
          export SHMULCODE_USAGE_CACHE=$PWD/cache2.json
          echo '{"rate_limits":{"five_hour":{"used_percentage":42,"resets_at":1},"seven_day":{"used_percentage":17,"resets_at":2}}}' \
            | ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL > o.txt
          test "$(sed -n 1p o.txt)" = ORIGINAL
          sed -n 2p o.txt | grep -q '████░░░░░░ 42%'
          sed -n 2p o.txt | grep -q '█░░░░░░░░░ 17%'
          jq -e '.claude.windows | length == 2' cache2.json

          # opt-out restores a byte-identical passthrough
          echo '{}' | SHMULCODE_STATUSLINE_USAGE=0 ${um.statusline}/bin/shmulcode-statusline echo ORIGINAL > o2.txt
          test "$(cat o2.txt)" = ORIGINAL
          touch $out
        '';
    };
}
