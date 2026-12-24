# The single instance → launcher mapping.
#
# SECURITY / CORE-01 + INST-04: this is the ONLY place instances are turned
# into launchers. `modules/packages.nix` and the `instance-surface` check both
# call this function, so the data-only proof exercises the real packaging path
# rather than a parallel copy of it. Do not branch on the instance name here —
# provider differences belong in `modules/_instances.nix` as data.
#
# Phase 19: an instance may carry `provider = "<registry id>"`; its engine then
# gets the registry's public env (base URL, tiers, FABLE, subagent) as extraEnv
# via lib/engine-env.nix. Instances without `provider` (grokcode) are unchanged.
{ lib, mkLauncher }:
let
  engineEnv = import ./engine-env.nix { inherit lib; };
  defaultRegistry = import ./providers.nix { inherit lib; };

  build = registry: pkgs: claudePackage: _: data:
    if data ? provider then
      assert lib.assertMsg (registry ? ${data.provider})
        "mk-instance-launchers: unknown provider '${data.provider}'";
      assert lib.assertMsg ((registry.${data.provider}.native or null) == null)
        "mk-instance-launchers: provider '${data.provider}' is native, not a gateway engine";
      mkLauncher ({ inherit pkgs claudePackage; }
        // removeAttrs data [ "provider" ]
        // {
          extraEnv = engineEnv.ofRegistryEntry registry.${data.provider} // (data.extraEnv or { });
        })
    else
      mkLauncher ({ inherit pkgs claudePackage; } // data);

  mkInstanceLaunchersWith = registry: instances: pkgs: claudePackage:
    lib.mapAttrs (build registry pkgs claudePackage) instances;
in
rec {
  # instances: attrset from modules/_instances.nix
  # pkgs:       perSystem package set (supplies writeShellApplication, coreutils)
  # claudePackage: the binary to exec; a stub in checks, pkgs.claude-code otherwise
  inherit mkInstanceLaunchersWith;
  mkInstanceLaunchers = mkInstanceLaunchersWith defaultRegistry;

  # provider id -> engine drv
  #
  # WR-05 / D-31: `--model auto` treats a provider as configured when
  # `<cfgdir>/<registry command>/env` exists (lib/cred-pairs.nix), while the
  # engine reads `<cfgdir>/<envName or name>/env`. They must be the same name,
  # or auto would pick a provider whose engine then exits 78 (or skip one that
  # is configured). Enforced here, on the dispatcher's engine path only: a
  # standalone launcher (mkInstanceLaunchersWith) may use any name.
  mkEngines = registry: instances: pkgs: claudePackage:
    let launchers = mkInstanceLaunchersWith registry instances pkgs claudePackage;
    in lib.mapAttrs'
      (n: d:
        let
          envName = d.envName or d.name;
          command = registry.${d.provider}.command or null;
        in
        assert lib.assertMsg (envName == command)
          "mk-instance-launchers: engine '${n}' resolves env name '${envName}', but provider '${d.provider}' registry command is '${toString command}'; they must match (WR-05)";
        lib.nameValuePair d.provider launchers.${n})
      (lib.filterAttrs (_: d: d ? provider) instances);

  # Native (anthropic) engine. HM passes the shared pack/settings tail through
  # extraArgs (D-11); the flake keeps it arg-free via the curried form below.
  mkNativeEngineWith = { pkgs, claudePackage, extraArgs ? [ ] }: mkLauncher {
    inherit pkgs claudePackage extraArgs;
    name = "shmulcode-anthropic";
    native = true;
    description = "shmulcode-anthropic — native Claude Code with gateway routing env cleared";
  };

  mkNativeEngine = pkgs: claudePackage: mkNativeEngineWith { inherit pkgs claudePackage; };
}
