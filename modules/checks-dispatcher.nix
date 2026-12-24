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
      common = import ../tests/dispatch-common.nix { inherit pkgs lib; };
      inherit (common) recorder surface dispatcher ovrSurface prelude esc arr kv;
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

      # ---- Phase 19 plan 05: routed / surface / parity ----------------------
      routedCase = c:
        let
          e = c.expect;
          cache =
            if c ? cache
            then toString (pkgs.writeText "cache-${c.name}.json" (builtins.toJSON c.cache))
            else "";
        in
        ''
          case_name=${esc c.name}; case_target=${esc (c.target or "disp")}
          case_rc=${toString (c.stubRc or 0)}; case_remove=${esc (c.remove or "")}
          case_cache=${esc cache}
          case_args=${arr c.args}; case_amb=${arr (c.ambient or [ ])}
          want_argv=${arr (e.argv or [ ])}; want_env=${arr (kv (e.env or { }))}
          want_unset=${arr (e.unset or [ ])}; want_present=${arr (e.present or [ ])}
          want_lines=${toString (c.stderr_lines or (-1))}; want_has=${arr (c.stderr_has or [ ])}
          want_first=${esc (c.stderr_first or "")}; want_rc=${toString (e.rc or 0)}
          want_ran=${if e.ran or true then "1" else "0"}
          want_ambcanary=${if e.no_ambient_canary or false then "1" else "0"}
          have_argv=${if e ? argv then "1" else "0"}
          run_routed
        '';
      routedCases = lib.concatMapStrings routedCase cases.routed;

      parityCases = lib.concatMapStrings
        (a: ''
          parity_case ${esc a.alias} ${esc a.provider} ${esc a.alias}-conflict -- --provider deepseek
          parity_case ${esc a.alias} ${esc a.provider} ${esc a.alias}-foreign -- --model ${esc a.foreign}
        '' + lib.concatMapStrings
          (f: ''
            parity_case ${esc a.alias} ${esc a.provider} ${esc "${a.alias}-${f.name}"} -- ${lib.escapeShellArgs f.argv}
          '')
          cases.parityFixtures)
        cases.parityAliases;

      # ---- CORE-03 evaluation-time facts about the REAL dispatcher (never built) ----
      realSurface = import ../lib/mk-surface.nix { inherit lib; } {
        inherit pkgs;
        instances = import ./_instances.nix;
        claudePackage = pkgs.claude-code;
      };
      realExe = builtins.unsafeDiscardStringContext (lib.getExe pkgs.claude-code);
      realRoot = builtins.unsafeDiscardStringContext (toString pkgs.claude-code);
      realText = builtins.unsafeDiscardStringContext realSurface.dispatcher.text;
      countOcc = needle: hay: builtins.length (lib.splitString needle hay) - 1;
      realLines = lib.splitString "\n" realText;
      realEvalOk =
        assert lib.assertMsg (countOcc realExe realText == 1)
          "dispatcher text must contain the real claude exe path exactly once";
        assert lib.assertMsg (!(lib.hasInfix "command -v" realText))
          "dispatcher text must not use command -v";
        assert lib.assertMsg
          (builtins.all (l: !(lib.hasPrefix "export PATH=" l && lib.hasInfix realRoot l)) realLines)
          "dispatcher PATH line must not carry claude-code";
        assert lib.assertMsg
          (builtins.all (p: lib.getName p != "claude-code") realSurface.bundleLaunchers)
          "bundle launchers must not include claude-code";
        assert lib.assertMsg
          (builtins.length (builtins.filter (p: (p.meta.mainProgram or "") == "claude") realSurface.bundleLaunchers) == 1)
          "bundle must carry exactly one bin/claude";
        true;
      stubText = pkgs.writeText "stub-dispatcher.sh" dispatcher.text;
    in
    {
      checks.dispatcher-routed = pkgs.runCommand "shmulcode-dispatcher-routed"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused ]; }
        ''
          ${prelude}

          # SHMULCODE_PROVIDER/SHMULCODE_MODEL survive engine hygiene (Pattern 5):
          # the engine only unsets ANTHROPIC_*, the explicit USE list and
          # SUBAGENT, so the dispatcher's overlay reaches the recorder intact.
          run_routed() {
            setup_cfg
            [ -z "$case_remove" ] || rm -f "$work/cfg/$case_remove/env"
            if [ -n "$case_cache" ]; then
              sed "s/@NOW@/$(date -u +%FT%TZ)/g" "$case_cache" > "$work/cache.json"
              CACHE_PATH="$work/cache.json"
            else
              CACHE_PATH="$work/none.json"
            fi
            AMB=("''${case_amb[@]}"); STUB_RC=$case_rc
            local target l
            case "$case_target" in disp) target=$DISP ;; ovr) target=$OVR ;; *) fail "target $case_target" ;; esac
            run_t "$target" "$case_name" -- "''${case_args[@]}"
            local r="$work/$case_name.rec" err="$work/$case_name.err"
            [ "$(cat "$work/$case_name.rc")" = "$want_rc" ] \
              || fail "$case_name: exit $(cat "$work/$case_name.rc"), want $want_rc"
            if [ "$want_ran" = 0 ]; then
              [ ! -e "$r/argv" ] || fail "$case_name: the recorder ran"
            else
              [ -e "$r/argv" ] || fail "$case_name: the recorder did not run"
              if [ "$have_argv" = 1 ]; then
                local got=()
                mapfile -d "" -t got < "$r/argv" || true
                local sidprev=""
                for i in "''${!got[@]}"; do
                  if [ "$sidprev" = "--session-id" ]; then
                    [[ "''${got[i]}" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] || fail "$case_name: --session-id is not a uuid"
                    sidprev=""; got[i]="<SID>"
                  else sidprev=''${got[i]}; fi
                done
                [ "''${#got[@]}" -eq "''${#want_argv[@]}" ] \
                  || fail "$case_name: argv length ''${#got[@]}, want ''${#want_argv[@]}"
                local i
                for i in "''${!want_argv[@]}"; do
                  [ "''${got[i]}" = "''${want_argv[i]}" ] \
                    || fail "$case_name: argv[$i] is '$(printf %q "''${got[i]}")', want '$(printf %q "''${want_argv[i]}")'"
                done
              fi
              local pair name want have
              for pair in "''${want_env[@]}"; do
                name=''${pair%%=*}; want=''${pair#*=}
                have=$(envval "$r" "$name")
                [ "$have" = "$want" ] || fail "$case_name: $name is '$have', want '$want'"
              done
              for name in "''${want_unset[@]}"; do
                ! envhas "$r" "$name" || fail "$case_name: $name must be unset"
              done
              for name in "''${want_present[@]}"; do
                [ -n "$(envval "$r" "$name")" ] || fail "$case_name: $name must be set"
              done
              if [ "$want_ambcanary" = 1 ]; then
                ! grep -aq 'AMBIENT-CANARY' "$r/env" || fail "$case_name: ambient canary reached the engine"
              fi
            fi
            if [ "$want_lines" -ge 0 ]; then
              [ "$(wc -l < "$err")" -eq "$want_lines" ] \
                || fail "$case_name: stderr has $(wc -l < "$err") lines, want $want_lines"
            fi
            if [ -n "$want_first" ]; then
              l=$(head -n1 "$err")
              case "$l" in "$want_first"*) ;; *) fail "$case_name: first stderr line does not start with '$want_first'" ;; esac
            fi
            for l in "''${want_has[@]}"; do
              grep -qF -- "$l" "$err" || fail "$case_name: stderr lacks '$l'"
            done
            # Canary rule: no key text may be on dispatcher stdout/stderr (the
            # recorder env legitimately holds the engine-loaded key).
            if grep -aq -- '-CANARY-' "$work/$case_name.out" "$err"; then
              fail "$case_name: a canary reached stdout/stderr"
            fi
            echo "ok - routed: $case_name"
          }

          ${routedCases}

          # Non-vacuity: the harness can fail. A wrong expectation must be caught.
          case_name=neg; case_target=disp; case_rc=0; case_remove=""; case_cache=""
          case_args=(--provider zai); case_amb=(); want_argv=(--model WRONG); want_env=()
          want_unset=(); want_present=(); want_lines=-1; want_has=(); want_first=""
          want_rc=0; want_ran=1; want_ambcanary=0; have_argv=1
          if (run_routed) >/dev/null 2>&1; then fail "negative control: wrong argv expectation passed"; fi
          echo "ok - harness detects a wrong expectation"

          touch $out
        '';

      checks.dispatcher-surface = pkgs.runCommand "shmulcode-dispatcher-surface"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }
          # Evaluation-time facts about the real dispatcher: ${lib.boolToString realEvalOk}
          t=${stubText}
          exe=${lib.getExe recorder}
          [ "$(grep -cF "$exe" "$t")" = 1 ] || fail "stub exe path must appear exactly once"
          [ "$(grep -c '^claude_exe=' "$t")" = 1 ] || fail "claude_exe= must be bound exactly once"
          grep -q "^claude_exe=.*$exe" "$t" || fail "claude_exe is not the absolute store path"
          grep -E '^export PATH=' "$t" > path.lines || true
          [ -s path.lines ] || fail "no export PATH line found"
          if grep -qF "$exe" path.lines || grep -qE 'claude' path.lines; then fail "PATH line names claude"; fi
          if grep -q 'command -v' "$t"; then fail "command -v found"; fi
          if grep -qE 'exec claude|exec -a' "$t"; then fail "bare exec claude / exec -a found"; fi
          # Positive controls: the detectors do match.
          printf 'export PATH="/x/claude/bin:$PATH"\n' | grep -qE 'claude' || fail "detector broken"
          touch $out
        '';

      checks.dispatcher-parity = pkgs.runCommand "shmulcode-dispatcher-parity"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.diffutils ]; }
        ''
          ${prelude}
          printf 'parity-stdin\n' > "$work/stdin.in"
          setup_cfg
          AMBIENT=(ANTHROPIC_API_KEY=PAR-AMBIENT-CANARY-0 ANTHROPIC_BASE_URL=http://ambient.test
            CLAUDE_CODE_USE_BEDROCK=1 CLAUDE_CODE_SUBAGENT_MODEL=x)

          # same_runs <label-a> <label-b>: 0 when argv/env/stdin/rc/stderr agree.
          same_runs() {
            local a=$1 b=$2 ok=0
            normalise_sid "$work/$a.rec/argv" > "$work/$a.argv"
            normalise_sid "$work/$b.rec/argv" > "$work/$b.argv"
            cmp -s "$work/$a.argv" "$work/$b.argv" || { echo "  argv differs"; ok=1; }
            cmp -s "$work/$a.rec/env" "$work/$b.rec/env" || { echo "  env differs"; ok=1; }
            cmp -s "$work/$a.rec/stdin" "$work/$b.rec/stdin" || { echo "  stdin differs"; ok=1; }
            cmp -s "$work/$a.rc" "$work/$b.rc" || { echo "  exit differs"; ok=1; }
            cmp -s "$work/$a.err" "$work/$b.err" || { echo "  stderr differs"; ok=1; }
            return "$ok"
          }

          # parity_case <alias> <provider> <name> -- argv...
          parity_case() {
            local alias=$1 provider=$2 name=$3 variant
            shift 4
            for variant in clean ambient; do
              AMB=(); [ "$variant" != ambient ] || AMB=("''${AMBIENT[@]}")
              STDIN="$work/stdin.in"
              run_t "$ALIASDIR/$alias" "a-$name-$variant" -- "$@"
              # a conflicting --provider: last one wins, so the dispatcher gets both
              run_t "$DISP" "d-$name-$variant" -- --provider "$provider" "$@"
              same_runs "a-$name-$variant" "d-$name-$variant" > "$work/diff.log" \
                || { cat "$work/diff.log"; fail "alias differs from dispatcher: $name / $variant"; }
            done
            echo "ok - parity: $name"
          }

          ALIASDIR=$TMPDIR/aliases; mkdir -p "$ALIASDIR"
          ${lib.concatMapStrings (a: ''
            ln -s ${surface.aliases.${a.alias}}/bin/${a.alias} "$ALIASDIR/${a.alias}"
          '') cases.parityAliases}

          ${parityCases}

          # The conflicting --provider ends as the last provider.
          AMB=(); STDIN="$work/stdin.in"
          run_t "$ALIASDIR/zcode" conflict-check -- --provider deepseek
          [ "$(envval "$work/conflict-check.rec" SHMULCODE_PROVIDER)" = deepseek ] \
            || fail "conflicting --provider: last must win"

          # WR-01 (iteration 2): SHMULCODE_ENV_FILE=x zcode --model auto names
          # the provider through the alias, so the override is honoured exactly
          # as for claude --provider zai --model auto: the engine exits 78
          # naming the override path, never the exit-64 refusal.
          AMB=(SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env); STDIN="$work/stdin.in"
          run_t "$ALIASDIR/zcode" envfile-auto-a -- --model auto
          run_t "$DISP" envfile-auto-d -- --provider zai --model auto
          for l in envfile-auto-a envfile-auto-d; do
            [ "$(cat "$work/$l.rc")" = 78 ] || fail "$l: SHMULCODE_ENV_FILE + --model auto with a named provider: rc $(cat "$work/$l.rc"), want 78"
            grep -qF /nonexistent/shmulcode-override-env "$work/$l.err" \
              || fail "$l: stderr does not name the override path"
            [ ! -e "$work/$l.rec/argv" ] || fail "$l: claude was exec'd"
          done
          cmp -s "$work/envfile-auto-a.err" "$work/envfile-auto-d.err" \
            || fail "alias differs from dispatcher: envfile-auto stderr"
          echo "ok - parity: zcode --model auto honours SHMULCODE_ENV_FILE"

          # Routed new sessions: exactly one injected --session-id <uuid> in BOTH
          # the alias run and the dispatcher run; after normalise_sid they agree.
          sid_parity() { # <alias> <provider> <name> -- argv...
            local alias=$1 provider=$2 name=$3 l n v
            shift 4
            AMB=(); STDIN="$work/stdin.in"
            run_t "$ALIASDIR/$alias" "sa-$name" -- "$@"
            run_t "$DISP" "sd-$name" -- --provider "$provider" "$@"
            for l in "sa-$name" "sd-$name"; do
              n=$(tr '\0' '\n' < "$work/$l.rec/argv" | grep -cx -- '--session-id' || true)
              [ "$n" = 1 ] || fail "$l: $n --session-id tokens, want 1"
              v=$(tr '\0' '\n' < "$work/$l.rec/argv" | grep -x -A1 -- '--session-id' | tail -n1)
              [[ "$v" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
                || fail "$l: --session-id value is not a uuid"
            done
            same_runs "sa-$name" "sd-$name" > "$work/diff.log" || { cat "$work/diff.log"; fail "sid parity: $name"; }
            # Non-vacuity: the two raw argv files differ (two random uuids), so
            # normalise_sid is what makes the parity hold.
            if cmp -s "$work/sa-$name.rec/argv" "$work/sd-$name.rec/argv"; then
              fail "sid parity $name: raw argv equal, the normaliser would be vacuous"
            fi
            echo "ok - parity (session id): $name"
          }
          sid_parity zcode zai sid-bare --
          sid_parity zcode zai sid-print -- -p hi

          # Non-vacuity: zcode vs claude --provider deepseek must be DETECTED.
          run_t "$ALIASDIR/zcode" neg-a -- hello
          run_t "$DISP" neg-b -- --provider deepseek hello
          if same_runs neg-a neg-b >/dev/null; then fail "negative control: different providers compared equal"; fi
          echo "ok - parity harness detects a different provider"

          touch $out
        '';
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
