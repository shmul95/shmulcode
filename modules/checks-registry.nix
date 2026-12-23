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
    in
    {
      checks.registry-collisions = pkgs.runCommand "shmulcode-registry-collisions" { } ''
        [ ${lib.boolToString realOk} = true ] || { echo "real registry collides"; exit 1; }
        [ ${lib.boolToString negOk} = true ] || { echo "synthetic collider (claude-*, *, son*, sonnet, claude-opus-9) was NOT rejected"; exit 1; }
        [ ${lib.boolToString posOk} = true ] || { echo "legitimate glm-* provider was rejected"; exit 1; }
        touch $out
      '';
    };
}
