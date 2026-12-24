# Pure listing builder: provider table v2 -> models listing v1.
#
# Public data only; this file reads nothing from disk. Consumed by mk-admin
# (`shmulcode models --json`) and, later, by the completions builder, so the
# listing and the completion word lists cannot drift.
{ lib }:
table:
let
  raw = t: if t == null then null else t.id + lib.optionalString t.oneM "[1m]";
  dflt = p:
    if p.tiers.default or null != null then "default"
    else if p.tiers.opus or null != null then "opus"
    else null;
  ids = lib.attrNames table.providers; # sorted
  providerRow = id:
    let
      p = table.providers.${id};
      d = dflt p;
    in
    {
      inherit id;
      command = p.command;
      native = id == table.native.provider;
      default = if d == null then null else raw p.tiers.${d};
      tiers = lib.mapAttrs (_: raw) p.tiers;
      inherit (p) globs;
    };
  modelRows = id:
    let
      p = table.providers.${id};
      d = dflt p;
      entries = p.catalog ++ lib.filter (t: t != null) (lib.attrValues p.tiers);
      baseIds = lib.sort builtins.lessThan (lib.unique (map (e: e.id) entries));
    in
    map
      (b: {
        id = b;
        oneM = lib.any (e: e.id == b && e.oneM) entries;
        provider = id;
        tiers = lib.filter (s: p.tiers.${s} != null && p.tiers.${s}.id == b) (lib.attrNames p.tiers);
        default = d != null && p.tiers.${d}.id == b;
      })
      baseIds;
in
{
  v = 1;
  inherit (table) native auto;
  providers = map providerRow ids;
  models = lib.concatMap modelRows ids;
}
