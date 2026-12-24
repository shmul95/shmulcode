{ lib, ... }:
let
  instances = import ./_instances.nix;
  mkSurface = import ../lib/mk-surface.nix { inherit lib; };
  instanceNames = builtins.attrNames instances;
in
assert lib.assertMsg
  (builtins.all (n: builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" n != null) instanceNames)
  "shmulcode: instance names must start alphanumeric and be safe shell tokens ([A-Za-z0-9][A-Za-z0-9._-]*)";
assert lib.assertMsg
  (builtins.all (n: instances.${n}.name == n) instanceNames)
  "shmulcode: each instance's name field must equal its attrset key";
assert lib.assertMsg
  (builtins.all (n: !(instances.${n} ? envFile)) instanceNames)
  "shmulcode: built-in instances must not bake an envFile; runtime resolution is the contract";
assert lib.assertMsg
  (builtins.all (n: !(builtins.elem n [ "default" "claude" "shmulcode" ])) instanceNames)
  "shmulcode: instance names must not shadow reserved package names (default, claude, shmulcode)";
{
  perSystem = { pkgs, config, ... }:
    let
      # Same composition the checks use (lib/mk-surface.nix); Phase 20's HM
      # module calls the same builder (D-13).
      surface = mkSurface { inherit pkgs instances; claudePackage = pkgs.claude-code; };
      userFacing = surface.launcherSet // { claude = surface.dispatcher; };
    in
    {
      # Phase 19 D-24: packages.default bundles the dispatcher (the one
      # bin/claude), the aliases, grokcode and the admin command; never
      # claude-code (collides with programs.claude-code, DIST-03). Engines are
      # internal and appear in no package or app.
      packages = userFacing // {
        default = pkgs.symlinkJoin {
          name = "shmulcode";
          paths = surface.bundleLaunchers ++ [ config.packages.shmulcode ];
          passthru.launchers = surface.bundleLaunchers;
          passthru.admin = config.packages.shmulcode;
        };
      };

      apps = lib.mapAttrs
        (name: pkg: {
          type = "app";
          program = lib.getExe pkg;
          meta.description =
            if name == "claude"
            then "claude — Claude Code with --model/--provider routing; plain passthrough otherwise"
            else instances.${name}.description;
        })
        userFacing;
    };
}
