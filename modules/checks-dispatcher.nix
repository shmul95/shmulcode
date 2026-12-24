# CORE-01: process-level proof that the `claude` dispatcher is a strict
# superset of the real binary. The dispatcher is built with a RECORDING STUB as
# claudePackage; every passthrough fixture is run directly and through the
# dispatcher under four env variants and the recorded argv (NUL-separated),
# sorted /proc/$$/environ, stdin and exit code must match byte for byte, with
# an empty dispatcher stderr. Non-vacuity: a leaky plain-exec wrapper must be
# DETECTED as different, or the build fails. Fixtures are data (tests/).
# Stub-diff fixtures run with SHELLOPTS absent (research Pitfall 3).
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      cases = import ../tests/dispatcher-cases.nix;
      recorder = pkgs.writeShellApplication {
        name = "claude";
        runtimeInputs = [ pkgs.coreutils ];
        text = ''
          out="''${STUB_OUT:?}"
          printf '%s\0' "$@" > "$out/argv"
          sort -z < "/proc/$$/environ" > "$out/env"
          cat > "$out/stdin"
          exit "''${STUB_RC:-0}"
        '';
      };
      surface = import ../lib/mk-surface.nix { inherit lib; } {
        inherit pkgs;
        instances = import ./_instances.nix;
        claudePackage = recorder;
      };
      dispatcher = surface.dispatcher;
      leaky = pkgs.writeShellApplication {
        name = "leaky";
        text = ''
          exec ${recorder}/bin/claude "$@"
        '';
      };

      ptCases = lib.concatMapStrings
        (c: ''
          compare_case ${lib.escapeShellArg c.name} ${lib.escapeShellArg c.stdin} ${toString c.rc} -- ${lib.escapeShellArgs c.argv}
        '')
        cases.passthrough;
      errCases = lib.concatMapStrings
        (c: ''
          error_case ${lib.escapeShellArg c.name} ${toString c.code} -- ${lib.escapeShellArgs c.argv}
        '')
        cases.errors;
    in
    {
      checks.dispatcher-passthrough = pkgs.runCommand "shmulcode-dispatcher-passthrough"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.diffutils pkgs.gnugrep ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }

          direct=${recorder}/bin/claude
          disp=${dispatcher}/bin/claude
          rec="$TMPDIR/rec"
          work="$TMPDIR/work"
          mkdir -p "$work"

          # Env words per variant (each starts with env). STUB_OUT is identical
          # for the direct and the dispatcher run, so it cancels in the env diff.
          variant_words() {
            case "$1" in
              normal) W=(env "STUB_OUT=$rec" "STUB_RC=$2") ;;
              clean) W=(env -i "STUB_OUT=$rec" "STUB_RC=$2") ;;
              ambient) W=(env -i "STUB_OUT=$rec" "STUB_RC=$2"
                ANTHROPIC_API_KEY=PASS-CANARY-0000 ANTHROPIC_AUTH_TOKEN=PASS-CANARY-0001
                ANTHROPIC_BASE_URL=http://ambient.test CLAUDE_CODE_USE_BEDROCK=1
                CLAUDE_CODE_USE_VERTEX=1 SHMULCODE_PROVIDER=zai SHMULCODE_MODEL=glm-5.4
                CLAUDE_CODE_SUBAGENT_MODEL=x PATH=/nonexistent LD_LIBRARY_PATH=/x) ;;
              hostile) W=(env -i "STUB_OUT=$rec" "STUB_RC=$2"
                SHLVL=5 PWD=/tmp OLDPWD=/x _=/foo A-B=1 EQ==x EMPTY= $'NL=a\nb') ;;
              *) fail "unknown variant $1" ;;
            esac
          }
          variants="normal clean ambient hostile"

          # run <target> <variant> <label> <stdin-file> <rc> -- argv...
          run_one() {
            local target=$1 variant=$2 label=$3 stdin=$4 rc=$5
            shift 6
            rm -rf "$rec"; mkdir -p "$rec"
            variant_words "$variant" "$rc"
            local got=0
            "''${W[@]}" "$target" "$@" < "$stdin" > "$work/$label.out" 2> "$work/$label.err" || got=$?
            echo "$got" > "$work/$label.rc"
            rm -rf "$work/$label.rec"; cp -r "$rec" "$work/$label.rec"
          }

          # compare <target> <variant> <name> <stdin-file> <rc> -- argv...
          # Returns non-zero (printing why) on any difference; never exits.
          compare_run() {
            local target=$1 variant=$2 name=$3 stdin=$4 rc=$5
            shift 6
            local tag="$name-$variant" diffs=0
            run_one "$direct" "$variant" "d-$tag" "$stdin" "$rc" -- "$@"
            run_one "$target" "$variant" "t-$tag" "$stdin" "$rc" -- "$@"
            cmp -s "$work/d-$tag.rec/argv" "$work/t-$tag.rec/argv" || { echo "  argv differs ($tag)"; diffs=1; }
            cmp -s "$work/d-$tag.rec/env" "$work/t-$tag.rec/env" || { echo "  env differs ($tag)"; diffs=1; }
            cmp -s "$work/d-$tag.rec/stdin" "$work/t-$tag.rec/stdin" || { echo "  stdin differs ($tag)"; diffs=1; }
            cmp -s "$work/d-$tag.rc" "$work/t-$tag.rc" || { echo "  exit code differs ($tag)"; diffs=1; }
            cmp -s "$work/d-$tag.out" "$work/t-$tag.out" || { echo "  stdout differs ($tag)"; diffs=1; }
            [ ! -s "$work/t-$tag.err" ] || { echo "  stderr not empty ($tag)"; diffs=1; }
            return "$diffs"
          }

          # compare_case <name> <stdin> <rc> -- argv...   (every variant)
          compare_case() {
            local name=$1 stdin=$2 rc=$3 variant
            shift 4
            printf '%b' "$stdin" > "$work/stdin.in"
            for variant in $variants; do
              compare_run "$disp" "$variant" "$name" "$work/stdin.in" "$rc" -- "$@" \
                || fail "passthrough differs: $name / $variant"
            done
            echo "ok - passthrough identical: $name"
          }

          # error_case <name> <code> -- argv...: code, one stderr line, nothing exec'd
          error_case() {
            local name=$1 code=$2
            shift 3
            : > "$work/empty.in"
            run_one "$disp" clean "e-$name" "$work/empty.in" 0 -- "$@"
            [ "$(cat "$work/e-$name.rc")" = "$code" ] || fail "error $name: exit $(cat "$work/e-$name.rc"), want $code"
            [ "$(wc -l < "$work/e-$name.err")" = 1 ] || fail "error $name: want exactly one stderr line"
            [ ! -e "$work/e-$name.rec/argv" ] || fail "error $name: the stub ran"
            echo "ok - error $name -> $code, nothing exec'd"
          }

          ${ptCases}
          ${errCases}

          # Negative control: a plain-exec wrapper leaks bash's PWD/SHLVL/_ and
          # MUST be detected, otherwise this harness cannot fail.
          : > "$work/empty.in"
          if compare_run ${leaky}/bin/leaky clean leaky "$work/empty.in" 0 -- hello > "$work/leaky.log"; then
            fail "negative control: leaky wrapper was NOT detected (harness is vacuous)"
          fi
          cat "$work/leaky.log"
          grep -q 'env differs' "$work/leaky.log" || fail "negative control failed for the wrong reason"
          echo "ok - leaky wrapper detected as different"

          # No canary may reach any dispatcher stdout/stderr.
          if grep -rl PASS-CANARY "$work" --include='*.out' --include='*.err' | grep -q .; then
            fail "canary reached dispatcher output"
          fi

          touch $out
        '';
    };
}
