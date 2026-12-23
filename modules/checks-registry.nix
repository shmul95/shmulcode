# REG-05: build-time guard that no foreign provider id/glob can shadow a
# native Claude alias or claude-* id. Positive on the real registry, negative
# on synthetic colliders.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      reg = import ../lib/providers.nix { inherit lib; };
      col = (import ../lib/collisions.nix { inherit lib; }).mk reg.anthropic.native;

      realOk = col.assertNoCollisions reg;

      bad = c: { x = { native = null; catalog = c.catalog or [ ]; globs = c.globs or [ ]; }; };
      tryOk = c: (builtins.tryEval (builtins.deepSeq (col.assertNoCollisions (bad c)) true)).success;
      fails = c: !(tryOk c);

      mustFail = [
        { catalog = [ { id = "sonnet"; oneM = false; } ]; }
        { catalog = [ { id = "claude-opus-9"; oneM = false; } ]; }
        { globs = [ "claude-*" ]; }
        { globs = [ "*" ]; }
        { globs = [ "son*" ]; }
      ];
      mustPass = [
        { globs = [ "glm-*" ]; catalog = [ { id = "glm-5.4"; oneM = true; } ]; }
      ];

      negOk = lib.all fails mustFail;
      posOk = lib.all tryOk mustPass;

      # IN-02: dispatch/resolve.jq computes catalog/glob hits over EVERY table
      # row, and the native provider is routed by aliases/prefix only. A native
      # row with catalog or glob data would emit `native: false` records and
      # join 66 candidate lists, so the registry must keep them empty.
      nativeRowsBare = r: lib.all
        (p: p.native == null || ((p.catalog or [ ]) == [ ] && (p.globs or [ ]) == [ ]))
        (lib.attrValues r);
      nativeOk = nativeRowsBare reg;
      nativeNegOk = !(nativeRowsBare {
        anthropic = { native = reg.anthropic.native; catalog = [ ]; globs = [ "glm-*" ]; };
      }) && !(nativeRowsBare {
        anthropic = { native = reg.anthropic.native; catalog = [ { id = "x"; oneM = false; } ]; globs = [ ]; };
      });
    in
    {
      checks.registry-collisions = pkgs.runCommand "shmulcode-registry-collisions" { } ''
        [ ${lib.boolToString realOk} = true ] || { echo "real registry collides"; exit 1; }
        [ ${lib.boolToString negOk} = true ] || { echo "synthetic collider (claude-*, *, son*, sonnet, claude-opus-9) was NOT rejected"; exit 1; }
        [ ${lib.boolToString posOk} = true ] || { echo "legitimate glm-* provider was rejected"; exit 1; }
        [ ${lib.boolToString nativeOk} = true ] || { echo "native provider row must have an empty catalog and no globs (resolve.jq routes it by aliases/prefix)"; exit 1; }
        [ ${lib.boolToString nativeNegOk} = true ] || { echo "native-row guard did not reject a native provider with catalog/glob data"; exit 1; }
        touch $out
      '';
    };
}
