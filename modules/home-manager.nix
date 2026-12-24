# Flake outputs: the flake-pinned Home Manager module.
#
# `nix flake check` warns "unknown flake output 'homeManagerModules'" on
# Nix 2.34.7. The warning is cosmetic (the output evaluates and is usable);
# `flake.homeModules` is a recognized output and is exported as an alias for
# consumers using Home Manager's own flake-parts module. Do not delete either
# output to silence the warning.
{ inputs, config, ... }:
let
  # Factory wrapped with the FLAKE's nixpkgs so consumers need no allowUnfree.
  # supportedSystems is DERIVED from the flake's own `systems` list — do not
  # hardcode it here or in checks.nix or the two drift when flake.nix changes.
  hmModule = import ../lib/hm-module.nix {
    inherit (inputs) nixpkgs;
    supportedSystems = config.systems;
    # Retained for call-site compatibility only: the module now builds its own
    # admin command with lib/mk-admin.nix from the HM-merged table.
    shmulcodePackages = inputs.self.packages;
    # Pack HM modules from the flake's gsd, rea and shmulsidian-pack inputs;
    # enabled through programs.shmulcode.{gsd,rea,shmulsidian}.enable.
    packModules = [
      inputs.gsd.homeManagerModules.default
      inputs.rea.homeManagerModules.default
      inputs.shmulsidian-pack.homeManagerModules.default
      # programs.shmulcode.claudium (binary + skill + CLAUDE.md fragment).
      (import ../lib/hm-claudium.nix { claudium = inputs.claudium; })
    ];
  };
in
{
  flake.homeManagerModules.default = hmModule;
  flake.homeModules.default = hmModule;
}
