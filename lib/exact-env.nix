# Exact-environment exec fragments (CORE-01, D-13, D-38).
#
# A plain bash `exec` is NOT transparent: bash adds PWD, SHLVL and `_`, may drop
# or rewrite others (OLDPWD, SHELLOPTS handling), so the callee would see an
# environment different from the one the caller built. The dispatcher therefore
# rebuilds the environment from the kernel's record of the ORIGINAL exec,
# /proc/$$/environ (never /proc/self: inside `$(...)` or a subshell that would
# be a different process), and execs through `env -i --` so the target sees
# exactly those entries and nothing else.
#
# Contract of shmulcode_exec: leading NAME=VALUE words in "$@" are overlay
# assignments applied after the original entries (GNU env: a later duplicate
# wins); the first non-assignment word is the command, exec'd by the given path.
#
# Documented limits:
#  - Linux-only. When /proc/$$/environ is unreadable the capture sets
#    __have_env=0 and shmulcode_exec FAILS OPEN: it exports the leading overlay
#    NAME=VALUE words and plain-execs the rest, which still runs the command
#    with the overlay applied (the environment is then bash's, not byte-exact).
#  - SHELLOPTS=xtrace inherited from the caller makes bash trace its own startup
#    before any statement here can run; that is outside the guarantee (Pitfall 3).
#    `set +x; set +v` is the first statement so nothing after it is traced.
{ coreutils }:
let
  mkCapture = src: ''
    set +x
    set +v
    __have_env=1
    mapfile -d "" -t __orig_env 2>/dev/null < ${src} || __have_env=0
  '';
in
{
  inherit mkCapture;

  capture = mkCapture ''"/proc/$$/environ"'';

  execFn = ''
    shmulcode_exec() {
      if [ "$__have_env" -eq 1 ]; then
        exec ${coreutils}/bin/env -i -- ''${__orig_env[@]+"''${__orig_env[@]}"} "$@"
      else
        # Fail-open (CR-02): words produced by an expansion are never bash
        # assignments, so a plain `exec "$@"` would try to run the overlay
        # word itself (exit 127). Export the leading NAME=VALUE overlay
        # words, then exec the command.
        while [ "$#" -gt 0 ] && [[ "$1" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; do
          # shellcheck disable=SC2163 # exporting the NAME=VALUE word itself
          export "$1"
          shift
        done
        exec "$@"
      fi
    }
  '';
}
