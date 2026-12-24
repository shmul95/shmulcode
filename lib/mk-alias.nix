# Alias wrapper (ALIAS-01, D-24, D-38): `<name> ...` == `claude --provider <id> ...`.
# Execs the dispatcher by absolute store path (no PATH lookup) and rebuilds the
# exec environment through the shared exact-env fragment, so an alias is
# byte-for-byte equivalent to calling the dispatcher with --provider.
{ pkgs, name, provider, dispatcher, description }:
let
  inherit (pkgs) lib;
  exact = import ./exact-env.nix { coreutils = toString pkgs.coreutils; };
in
assert lib.assertMsg
  (builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" provider != null)
  "shmulcode: alias provider id must match [A-Za-z0-9][A-Za-z0-9._-]*";
pkgs.writeShellApplication {
  inherit name;
  runtimeInputs = [ ];
  meta = {
    inherit description;
    mainProgram = name;
  };
  text = ''
    ${exact.capture}
    ${exact.execFn}
    shmulcode_exec ${lib.getExe dispatcher} --provider ${lib.escapeShellArg provider} "$@"
  '';
}
