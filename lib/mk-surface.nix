# Composition of the launcher surface for the flake and the checks: instance
# launchers, provider engines, the native engine, the `claude` dispatcher, the
# provider aliases and the bundle list. One function so the flake and every
# check build the same thing.
{ lib }:
{ pkgs
, instances
, claudePackage
, registry ? import ./providers.nix { inherit lib; }
, credentials ? null
}:
let
  mkLauncher = import ./mk-launcher.nix;
  il = import ./mk-instance-launchers.nix { inherit lib mkLauncher; };
  providerTable = import ./provider-table.nix { inherit lib registry; };
  nonNative = lib.filterAttrs (id: _: id != providerTable.native.provider) providerTable.providers;
  creds = if credentials == null then lib.mapAttrs (_: _: null) nonNative else credentials;
  engines = il.mkEngines registry instances pkgs claudePackage;
  nativeEngine = il.mkNativeEngine pkgs claudePackage;
  launchers = il.mkInstanceLaunchersWith registry instances pkgs claudePackage;
  dispatcher = import ./mk-dispatcher.nix {
    inherit pkgs providerTable engines nativeEngine claudePackage;
    credentials = creds;
  };
  # Phase 19 D-24: instances with a provider become aliases onto the dispatcher;
  # instances without one (grokcode) stay legacy standalone launchers (D-23).
  aliases = lib.mapAttrs
    (n: d: import ./mk-alias.nix {
      inherit pkgs dispatcher;
      name = n;
      provider = d.provider;
      description = d.description;
    })
    (lib.filterAttrs (_: d: d ? provider) instances);
  legacy = lib.filterAttrs (n: _: !(instances.${n} ? provider)) launchers;
  launcherSet = aliases // legacy;
in
{
  inherit launchers engines nativeEngine providerTable dispatcher aliases legacy launcherSet;
  credentials = creds;
  bundleLaunchers = [ dispatcher ] ++ builtins.attrValues launcherSet;
}
