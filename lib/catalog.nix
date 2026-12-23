# lib/catalog.nix — public catalog data (JSON-serialisable), shape version 1.
# Consumed by lib/hm-module.nix (programs.shmulcode.catalog), flake `lib.catalog`
# and scripts/probe-models.sh. PUBLIC data only: never key paths or values.
{ lib, registry }:
{
  version = 1;
  native = registry.anthropic.native;
  providers = lib.mapAttrs
    (_: p: {
      inherit (p) command baseUrl authVar keyVar globs;
      tiers = p.models;
      models = p.catalog;
    })
    registry;
}
