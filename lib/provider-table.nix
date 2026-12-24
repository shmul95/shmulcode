# lib/provider-table.nix — public provider table (JSON-serialisable), shape version 2.
# The ONE builder behind every renderer: the flake (modules/provider-table.nix),
# the HM module (lib/hm-module.nix, merged registry + instance overrides) and
# the Phase 16 check all call this function, so launch/resolve/completions can
# never drift. Each consumer renders the JSON itself via pkgs.writeText +
# builtins.toJSON. dispatch/resolve.jq reads ONLY this table besides the request.
#
# PUBLIC data only: ids, tiers, globs, base-URL presence, command names, the
# native allowlist. Never credential variable names, key paths or key values
# (the catalog v1 shape carries them for the admin plane; this v2 shape drops
# them — the resolver never touches credentials).
#
# Shape (version 2):
#   native  = { provider, aliases, prefix, oneM } — the allowlist plus its
#             OWNING provider id, so resolve.jq routes by data, not a
#             hardcoded provider string.
#   providers.<id> = { id, command, baseUrl (presence only, bool),
#                      tiers (<slot> -> {id, oneM} | null),
#                      catalog ([{id, oneM}]), globs ([...]) }
#   auto    = { chain = [<provider id>...], thresholds = { <window name> = <percent>; } }
#             read by dispatch/resolve.jq's auto branch (absent in older tables;
#             the resolver then falls back to its built-in defaults).
#   Tier ids are normalized like catalog entries: a trailing "[1m]" is split
#   into oneM = true (D-08), so jq never re-parses suffixes. Reconstruct a raw
#   tier id with: id + (if oneM then "[1m]" else "").
{ lib, registry, auto ? import ./auto-defaults.nix }:
{
  version = 2;
  # `--model auto` configuration (Phase 17): ids and integers only, never credentials.
  auto = {
    chain = auto.chain;
    thresholds = auto.thresholds;
  };
  native = {
    provider = "anthropic";
    aliases = registry.anthropic.native.aliases;
    prefix = registry.anthropic.native.prefix;
    oneM = registry.anthropic.native.oneM;
  };
  providers = lib.mapAttrs
    (id: p: {
      inherit id;
      inherit (p) command globs;
      baseUrl = p.baseUrl != null;
      tiers = lib.mapAttrs
        (_: t: if t == null then null else {
          id = lib.removeSuffix "[1m]" t;
          oneM = lib.hasSuffix "[1m]" t;
        })
        p.models;
      # catalog is already [{id, oneM}] via lib/providers.nix normCat.
      inherit (p) catalog;
    })
    registry;
}
