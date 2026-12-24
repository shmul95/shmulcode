# Composition of the launcher surface for the flake and the checks: instance
# launchers, provider engines, the native engine and the `claude` dispatcher.
# One function so the flake and every check build the same thing (plan 04
# extends it with aliases and the bundle list).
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
in
{
  launchers = il.mkInstanceLaunchersWith registry instances pkgs claudePackage;
  inherit engines nativeEngine providerTable;
  credentials = creds;
  dispatcher = import ./mk-dispatcher.nix {
    inherit pkgs providerTable engines nativeEngine claudePackage;
    credentials = creds;
  };
}
