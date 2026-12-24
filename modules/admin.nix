# shmulcode admin command (init / doctor / list / info / models / resolve).
#
# Thin flake wiring: the command itself is built by lib/mk-admin.nix, the same
# builder Home Manager calls with its merged table. Flake builds use the
# runtime default credential location for every provider (null).
#
# SECURITY: the admin prints names, paths and stat fields only, never a
# provider variable's value (SEC-03).
{ config, lib, ... }:
let
  table = config.flake.lib.providerTable;
in
{
  perSystem = { pkgs, ... }: {
    packages.shmulcode = import ../lib/mk-admin.nix {
      inherit pkgs;
      providerTable = table;
      credentials = lib.mapAttrs (_: _: null)
        (lib.filterAttrs (id: _: id != table.native.provider) table.providers);
    };
  };
}
