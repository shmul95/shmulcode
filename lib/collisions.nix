# lib/collisions.nix — native-collision guard (REG-05, D-10).
# `mk native` returns predicates over the native allowlist from providers/anthropic.nix.
{ lib }:
{
  mk = native: rec {
    stripOneM = s: lib.removeSuffix "[1m]" s;

    # Glob -> anchored-by-match regex; every literal segment is escaped.
    globToRegex = g: lib.concatStringsSep ".*" (map lib.escapeRegex (lib.splitString "*" g));

    idCollides = id:
      let b = stripOneM id;
      in builtins.elem b native.aliases || lib.hasPrefix native.prefix b;

    # Conservative: also rejects globs whose literal prefix could reach claude-*
    # (e.g. `c*`, `*`).
    globCollides = g:
      let
        re = globToRegex g;
        pre = builtins.head (lib.splitString "*" g);
      in
      builtins.any
        (a: builtins.match re a != null || builtins.match re (a + "[1m]") != null)
        native.aliases
      || lib.hasPrefix pre native.prefix
      || lib.hasPrefix native.prefix pre;

    registryCollisions = registry:
      lib.concatLists (lib.mapAttrsToList
        (pid: p:
          lib.optionals (p.native == null) (
            (map (e: "${pid}: id ${e.id}") (lib.filter (e: idCollides e.id) p.catalog))
            ++ (map (g: "${pid}: glob ${g}") (lib.filter globCollides p.globs))))
        registry);

    assertNoCollisions = registry:
      let c = registryCollisions registry;
      in if c == [ ] then true
      else throw "shmulcode registry: foreign model id/glob collides with a native Claude alias or claude-* id: ${lib.concatStringsSep "; " c}";

    # V5 allowlist for host-supplied model ids (Plan 02 extraModels).
    validModelId = id: builtins.match "[A-Za-z0-9._:\\[\\]-]+" id != null;
  };
}
