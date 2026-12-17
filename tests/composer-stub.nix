# Local stand-in for spine's settings composer: same option types for the parts
# the gsd pack touches. The REAL composer is verified in spine (Phase 10 plan 04).
# shmulcode must not depend on spine (that would be a flake cycle), so this stub
# is the only composer shmulcode's own checks ever see.
{ lib, ... }: {
  options.programs.agentConfig = {
    enable = lib.mkEnableOption "composed agent settings file";
    settings = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf lib.types.anything);
      default = { };
    };
    configDir = lib.mkOption { type = lib.types.str; default = ".claude"; };
  };
}
