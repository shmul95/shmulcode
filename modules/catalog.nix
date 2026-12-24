# flake.lib.catalog: public provider catalog (see lib/catalog.nix).
{ inputs, lib, ... }:
{
  flake.lib.catalog = import ../lib/catalog.nix {
    inherit lib;
    registry = import ../lib/providers.nix { inherit lib; };
  };
}
