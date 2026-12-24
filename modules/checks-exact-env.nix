# Stand-alone proof of lib/exact-env.nix: the exec fragment reproduces the
# caller's environment exactly (no PWD/SHLVL/_ additions), applies overlay
# words, and fails open when /proc/$$/environ is unreadable. A leaky plain-exec
# wrapper must be DETECTED as different (non-vacuity).
{ ... }:
{
  perSystem = { pkgs, ... }:
    let
      exact = import ../lib/exact-env.nix { coreutils = toString pkgs.coreutils; };
      cat = "${pkgs.coreutils}/bin/cat";

      mk = name: capture: pkgs.writeShellApplication {
        inherit name;
        text = ''
          ${capture}
          ${exact.execFn}
          shmulcode_exec "$@" ${cat} /proc/self/environ
        '';
      };

      exactApp = mk "exact-app" exact.capture;
      # test-only variant: capture source points at a nonexistent path
      brokenApp = mk "broken-app" (exact.mkCapture "/nonexistent/environ");
      leaky = pkgs.writeShellApplication {
        name = "leaky-app";
        text = ''
          exec ${cat} /proc/self/environ
        '';
      };
    in
    {
      checks.exact-env = pkgs.runCommand "shmulcode-exact-env"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.diffutils pkgs.gnugrep ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }

          # NUL-separated, sorted, one entry per line for diffing.
          norm() { sort -z | tr '\0' '\n'; }

          printf '%s\0' 'A=1' 'B=two words' 'E=' | norm > want

          env -i 'A=1' 'B=two words' 'E=' ${exactApp}/bin/exact-app | norm > got
          diff -u want got || fail "exact env differs from input"

          # overlay words appear in the result
          printf '%s\0' 'A=1' 'B=two words' 'C=3' 'E=' | norm > want_overlay
          env -i 'A=1' 'B=two words' 'E=' ${exactApp}/bin/exact-app C=3 | norm > got_overlay
          diff -u want_overlay got_overlay || fail "overlay not applied exactly"

          # a later overlay duplicate wins
          printf '%s\0' 'A=9' 'B=two words' 'E=' | norm > want_dup
          env -i 'A=1' 'B=two words' 'E=' ${exactApp}/bin/exact-app A=9 | norm > got_dup
          diff -u want_dup got_dup || fail "overlay duplicate did not win"

          # negative control: plain exec leaks bash additions and MUST differ
          env -i 'A=1' 'B=two words' 'E=' ${leaky}/bin/leaky-app | norm > got_leaky
          if diff -q want got_leaky >/dev/null; then
            fail "negative control: leaky wrapper not detected (harness cannot fail)"
          fi
          echo "ok - leaky wrapper detected as different"

          # fail-open: unreadable source -> plain exec, command still runs
          env -i 'A=1' ${brokenApp}/bin/broken-app | norm > got_broken
          grep -qx 'A=1' got_broken || fail "fallback did not run the command with the env"

          # fail-open with overlay words (the routed shape, CR-02): the overlay
          # words must be applied, not exec'd as the command (exit 127)
          env -i 'A=1' ${brokenApp}/bin/broken-app C=3 D='x y' | norm > got_broken_overlay \
            || fail "fallback with overlay words did not run the command"
          grep -qx 'A=1' got_broken_overlay || fail "fallback overlay lost the inherited env"
          grep -qx 'C=3' got_broken_overlay || fail "fallback overlay C=3 not applied"
          grep -qx 'D=x y' got_broken_overlay || fail "fallback overlay D not applied"

          touch $out
        '';
    };
}
