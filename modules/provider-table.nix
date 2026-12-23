# flake.lib.providerTable: public provider table (see lib/provider-table.nix).
# Data-only, exactly like modules/catalog.nix; consumers (the Phase 16 check,
# Phase 18 `shmulcode models|resolve`, the Phase 19 dispatcher) render the
# JSON themselves via pkgs.writeText + builtins.toJSON — the same builder the
# HM module uses.
#
# flake-parts' freeform `flake` type is lazyAttrsOf (unique raw): an output
# attribute with no declared option can only be defined by ONE module. Two
# modules now write into `flake.lib` (catalog.nix + this one), so the option
# is declared here, once, to make the attrset merge per attribute.
{ inputs, lib, ... }:
{
  options.flake.lib = lib.mkOption {
    type = lib.types.lazyAttrsOf lib.types.anything;
    default = { };
    description = "Flake library data, merged across modules (catalog, providerTable, ...).";
  };

  config.flake.lib.providerTable = import ../lib/provider-table.nix {
    inherit lib;
    registry = import ../lib/providers.nix { inherit lib; };
  };
}
