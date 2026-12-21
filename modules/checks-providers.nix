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
              instances = {
                zcode = {
                  enable = true;
                  keyFile = "/tmp/shmulcode-check-zkey";
                  settings.availableModels = [ "sonnet" ];
                  package = stub;
                };
                deepcode = {
                  enable = true;
                  keyFile = "/tmp/shmulcode-check-dkey";
                  package = stub;
                };
                mimocode = {
                  enable = true;
                  keyFile = "/tmp/shmulcode-check-mkey";
                  package = stub;
                };
              };
            };
          }
        ];
      };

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
          grep -qx 'OPUS=glm-5.1' <<<"$res"
          grep -qx 'HAIKU=glm-4.5-air' <<<"$res"
          grep -qx 'SUB=common-sub' <<<"$res"
          grep -qx 'KEYLEN=11' <<<"$res"
          s="$(sed -n 's/^ARGV: --settings \([^ ]*\) hello$/\1/p' <<<"$res")"
          test -n "$s"
          jq -e '.outputStyle == "Explanatory" and .availableModels == ["sonnet"] and (has("model") | not)' "$s"

          res="$(${lib.getExe (pkgNamed "deepcode")})"
          grep -qx 'BASE=https://api.deepseek.com/anthropic' <<<"$res"
          grep -qx 'KEYLEN=11' <<<"$res"
          s="$(sed -n 's/^ARGV: --settings \([^ ]*\)$/\1/p' <<<"$res")"
          jq -e '.model == "deepseek-flash[1m]"' "$s"

          # Public values only in the store: the key never appears in any launcher.
          ! grep -rl 'sk-zzzzzzzz\|rawkey-dddd' ${pkgNamed "zcode"} ${pkgNamed "deepcode"} >/dev/null

          # Usage manifest: providers with a usage block and a key path only.
          jq -e '.providers.zcode.usage.kind == "glm-quota"
                 and .providers.deepcode.usage.kind == "deepseek-balance"
                 and .providers.zcode.keyFile == "/tmp/shmulcode-check-zkey"
                 and (.providers | has("mimocode") | not)' ${um.manifest}
          ! grep -q 'sk-zzzzzzzz' ${um.manifest}
          touch $out
        '';

      checks.usage-scripts = pkgs.runCommand "usage-scripts"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.gnugrep ]; }
        ''
          mkdir -p bin
          cat > bin/curl <<'STUB'
          #!${pkgs.runtimeShell}
          for a in "$@"; do u="$a"; done
          case "$u" in
            *deepseek*) echo '{"balance_infos":[{"currency":"CNY","total_balance":"8.93"},{"currency":"USD","total_balance":"0.00"}]}';;
            *glm-ok*)   echo '{"success":true,"data":{"limits":[{"type":"TOKENS_LIMIT","percentage":100,"nextResetTime":1779792169974},{"type":"TOKENS_LIMIT","percentage":67,"nextResetTime":1779964969979}]}}';;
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
            "noplan":{"keyFile":"$PWD/glm.key","usage":{"kind":"glm-quota","url":"https://glm-none.test/q","label":"GN","color":"7;8;9"}},
            "nokey":{"keyFile":"$PWD/missing","usage":{"kind":"glm-quota","url":"https://glm-ok.test/q","label":"NK","color":"7;8;9"}}}}
          JSON
          export SHMULCODE_USAGE_MANIFEST=$PWD/m.json SHMULCODE_USAGE_CACHE=$PWD/cache.json
          export SHMULCODE_CURL=$PWD/bin/curl

          ${um.refresh}/bin/shmulcode-usage-refresh
          jq -e '(keys | sort) == ["deepcode","zcode"]
                 and .deepcode.cny == "8.93"
                 and .zcode.windows[0].pct == 100 and .zcode.windows[1].pct == 67' cache.json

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
