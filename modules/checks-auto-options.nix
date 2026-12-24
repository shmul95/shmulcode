{ inputs, config, ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      hmModule = import ../lib/hm-module.nix {
        inherit (inputs) nixpkgs;
        supportedSystems = config.systems;
        shmulcodePackages = inputs.self.packages;
      };
      stub = pkgs.writeShellApplication { name = "claude"; text = "true"; };
      hmBase = {
        home.username = "shmulcode-auto-test";
        home.homeDirectory = "/home/shmulcode-auto-test";
        home.stateVersion = "26.11";
        programs.man.enable = false;
        xdg.mime.enable = false;
        manual.manpages.enable = false;
      };
      mkHome = extra: inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [ hmBase hmModule ] ++ extra;
      };
      enableBoth = {
        programs.shmulcode.providers = {
          zai = { enable = true; keyFile = "/run/shmulcode-check/z"; package = stub; };
          deepseek = { enable = true; keyFile = "/run/shmulcode-check/d"; package = stub; };
        };
      };
      hmDefault = mkHome [ enableBoth ];
      hmOverride = mkHome [
        enableBoth
        { programs.shmulcode.auto = { chain = [ "deepseek" "zai" ]; thresholds = { "5h" = 70; }; }; }
      ];
      hmAnthropicOk = mkHome [ enableBoth { programs.shmulcode.auto.chain = [ "anthropic" "deepseek" ]; } ];
      bad = chain: mkHome [ enableBoth { programs.shmulcode.auto.chain = chain; } ];
      hmTry = x: (builtins.tryEval (builtins.deepSeq x x)).success;
      ok = h: hmTry [ h.activationPackage.drvPath h.config.programs.shmulcode.auto.thresholds h.config.programs.shmulcode.auto.chain ];
      results = {
        defaultOk = ok hmDefault;
        overrideOk = ok hmOverride;
        anthropicOk = ok hmAnthropicOk;
        bogusFails = !(ok (bad [ "bogus" ]));
        dupFails = !(ok (bad [ "zai" "zai" ]));
        emptyFails = !(ok (bad [ ]));
        notEnabledFails = !(ok (mkHome [ enableBoth { programs.shmulcode.auto.chain = [ "anthropic" "xiaomi" ]; } ]));
        thresholdZeroFails = !(ok (mkHome [ enableBoth { programs.shmulcode.auto.thresholds = { "5h" = 0; }; } ]));
        thresholdOver100Fails = !(ok (mkHome [ enableBoth { programs.shmulcode.auto.thresholds = { "5h" = 101; }; } ]));
        # WR-03: an empty set or an unknown window name silently disabled over detection
        thresholdsEmptyFails = !(ok (mkHome [ enableBoth { programs.shmulcode.auto.thresholds = { }; } ]));
        thresholdCaseTypoFails = !(ok (mkHome [ enableBoth { programs.shmulcode.auto.thresholds = { "5H" = 90; }; } ]));
        thresholdUnknownKeyFails = !(ok (mkHome [ enableBoth { programs.shmulcode.auto.thresholds = { "5h" = 90; "weekly" = 95; }; } ]));
        thresholdOnly7dOk = ok (mkHome [ enableBoth { programs.shmulcode.auto.thresholds = { "7d" = 80; }; } ]);
      };
      failed = builtins.attrNames (lib.filterAttrs (_: v: v != true) results);
      flakeTable = pkgs.writeText "auto-flake-table.json" (builtins.toJSON
        (import ../lib/provider-table.nix { inherit lib; registry = import ../lib/providers.nix { inherit lib; }; }));
      defaultTable = hmDefault.config.programs.shmulcode.providerTable;
      overrideTable = hmOverride.config.programs.shmulcode.providerTable;
    in
    {
      checks.auto-options = pkgs.runCommand "auto-options"
        { nativeBuildInputs = [ pkgs.jq pkgs.gnugrep pkgs.coreutils ]; }
        ''
          set -euo pipefail
          ${lib.optionalString (failed != [ ]) ''echo "FAIL: eval probes: ${lib.concatStringsSep ", " failed}" >&2; exit 1''}
          dflt='{chain: ["anthropic","zai","deepseek"], thresholds: {"5h": 90, "7d": 95}}'
          jq -e ".version == 2 and .auto == $dflt" ${flakeTable}
          jq -e ".version == 2 and .auto == $dflt" ${defaultTable}
          jq -e '.version == 2 and .auto == {chain: ["deepseek","zai"], thresholds: {"5h": 70}} and (.auto.thresholds | has("7d") | not)' ${overrideTable}
          for f in ${flakeTable} ${defaultTable} ${overrideTable}; do
            if grep -qE 'keyVar|authVar|API_KEY|keyFile|agenix|sops|/run/' "$f"; then
              echo "FAIL: credential material in $f" >&2
              exit 1
            fi
          done
          touch $out
        '';
    };
}
