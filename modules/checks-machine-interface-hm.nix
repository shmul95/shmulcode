# checks.machine-interface-hm: the Home Manager-built `shmulcode` admin embeds
# the HM-merged provider table and the baked credential paths (D-07, D-16), and
# ships the completion files. Three HM homes are built: one with an overridden (glm-5.1)
# opus tier and a baked ${XDG_RUNTIME_DIR} key path, one on the runtime default,
# one with $HOME / ${SHMULCODE_MI_DIR} baked paths (WR-02).
{ inputs, config, ... }:
let topConfig = config; in
{
  perSystem = { pkgs, lib, config, ... }:
    let
      hmModule = import ../lib/hm-module.nix {
        inherit (inputs) nixpkgs;
        supportedSystems = topConfig.systems;
        shmulcodePackages = inputs.self.packages;
      };
      stub = pkgs.writeShellApplication { name = "claude"; text = "true"; };
      hmBase = {
        home.username = "shmulcode-mi-test";
        home.homeDirectory = "/home/shmulcode-mi-test";
        home.stateVersion = "26.11";
        programs.man.enable = false;
        xdg.mime.enable = false;
        manual.manpages.enable = false;
      };
      mkHome = extra: inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [ hmBase hmModule ] ++ extra;
      };
      adminOf = what: home:
        let found = lib.findFirst (p: (p.name or "") == "shmulcode") null home.config.home.packages;
        in if found == null
        then throw "machine-interface-hm: no shmulcode admin in home.packages (${what})"
        else found;

      hmKey = mkHome [{
        programs.shmulcode.providers.zai = {
          enable = true;
          keyFile = "\${XDG_RUNTIME_DIR}/shmulcode-check/z";
          models.opus = "glm-5.1";
          # WR-04: an id only the HM table has, so the completion assertion can fail.
          extraModels = [ "glm-hm-only-9" ];
          package = stub;
        };
      }];
      hmRuntime = mkHome [{
        programs.shmulcode.providers.zai = { enable = true; package = stub; };
      }];
      # WR-02: baked paths referencing arbitrary runtime variables, expanded
      # like the launcher (bare $NAME, braced ''${NAME}, unset -> empty segment).
      hmVars = mkHome [{
        programs.shmulcode.providers.zai = {
          enable = true;
          envFile = "$HOME/.secrets/zai.env";
          package = stub;
        };
        programs.shmulcode.providers.deepseek = {
          enable = true;
          keyFile = "\${SHMULCODE_MI_DIR}/ds-key";
          package = stub;
        };
      }];
    in
    {
      checks.machine-interface-hm = pkgs.runCommand "shmulcode-machine-interface-hm"
        {
          nativeBuildInputs = [ pkgs.bash pkgs.jq pkgs.coreutils pkgs.gnugrep ];
          HM_ADMIN = adminOf "keyFile home" hmKey;
          HM_RT = adminOf "runtime-default home" hmRuntime;
          HM_VARS = adminOf "variable-path home" hmVars;
          FLAKE_ADMIN = config.packages.shmulcode;
          CAT = "${pkgs.coreutils}/bin";
        }
        ''
          bash ${../tests/machine-interface-hm-check.sh}
          touch $out
        '';
    };
}
