# RES-01..03: resume guard checks.
#   session-core       the sourced helper library in isolation (dispatch/session.sh)
#   dispatcher-resume  process-level proof through the recording stub (task 3)
# Fixtures are data (tests/resume-cases.nix). A canary string is exported into
# the helpers' environment and must never appear in a record file.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      cases = import ../tests/resume-cases.nix;
      esc = lib.escapeShellArg;
      common = import ../tests/dispatch-common.nix { inherit pkgs lib; };
      zaiCapped = pkgs.writeText "zai-capped.json" (builtins.toJSON {
        zai = { kind = "windows"; windows = [ { name = "7d"; pct = 97; resets_at = null; } ]; fetched_at = "@NOW@"; };
      });

      analyzeCases = lib.concatMapStrings
        (c: ''
          check_analyze ${esc c.want} -- ${lib.escapeShellArgs c.argv}
        '')
        cases.analyze;
      slugCases = lib.concatMapStrings
        (c: ''
          [ "$(shmulcode_session_slug ${esc c.cwd})" = ${esc c.slug} ] || fail "slug of ${c.cwd}"
        '')
        cases.slugs;
    in
    {
      checks.session-core = pkgs.runCommand "shmulcode-session-core"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.jq pkgs.gnugrep pkgs.shellcheck ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }

          shellcheck -s bash ${../dispatch/session.sh}
          echo "ok - shellcheck session.sh"

          # args.sh first, as the dispatcher does: the analyzer reads its
          # option-arity inventory (WR-01).
          # shellcheck source=/dev/null
          . ${../dispatch/args.sh}
          # shellcheck source=/dev/null
          . ${../dispatch/session.sh}
          U1=${cases.u1}; U2=${cases.u2}
          export RESUME_CANARY=RESUME-CANARY-0000
          work="$TMPDIR/w"; mkdir -p "$work"
          export HOME="$work/h" XDG_STATE_HOME="$work/state" CLAUDE_CONFIG_DIR="$work/cc"
          mkdir -p "$HOME"

          # ---- analyze ----
          check_analyze() {
            local want=$1
            shift 2
            shmulcode_session_analyze "$@"
            local got="$SHMULCODE_SESS_MODE|$SHMULCODE_SESS_TARGET|$SHMULCODE_SESS_EXPLICIT|$SHMULCODE_SESS_FORK|$SHMULCODE_SESS_NOINJECT"
            [ "$got" = "$want" ] || fail "analyze $*: got '$got', want '$want'"
          }
          ${analyzeCases}
          echo "ok - analyze"

          # Non-vacuity: a wrong expectation is rejected.
          if (check_analyze 'resume|||0|0' -- -c) >/dev/null 2>&1; then fail "analyze harness is vacuous"; fi

          # ---- slug ----
          ${slugCases}
          echo "ok - slug"

          # ---- write ----
          d="$XDG_STATE_HOME/shmulcode/sessions"
          shmulcode_session_write "$U1" zai glm-5.4
          f="$d/$U1.json"
          [ -f "$f" ] || fail "record not written"
          [ "$(stat -c %a "$f")" = 600 ] || fail "record mode is $(stat -c %a "$f"), want 600"
          [ "$(stat -c %a "$d")" = 700 ] || fail "record dir mode is $(stat -c %a "$d"), want 700"
          [ "$(jq -r 'keys | join(" ")' "$f")" = "model provider started v" ] || fail "record keys"
          [ "$(jq -r '.provider' "$f")" = zai ] || fail "record provider"
          [ "$(jq -r '.model' "$f")" = glm-5.4 ] || fail "record model"
          [ "$(jq -r '.v' "$f")" = 1 ] || fail "record version"
          jq -e '.started | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$")' "$f" >/dev/null || fail "record started"
          [ "$(ls -A "$d" | wc -l)" = 1 ] || fail "tmp file left behind"
          shmulcode_session_write "$U2" anthropic ""
          [ "$(jq -r '.model' "$d/$U2.json")" = null ] || fail "empty model must be null"
          # WR-02: an existing record is never replaced (caller-supplied id reuse)
          shmulcode_session_write "$U1" deepseek deepseek-flash
          [ "$(jq -r '.provider' "$f")" = zai ] || fail "existing record was overwritten"
          [ "$(jq -r '.model' "$f")" = glm-5.4 ] || fail "existing record model was overwritten"
          [ "$(ls -A "$d" | wc -l)" = 2 ] || fail "tmp file left behind after a refused write"
          [ "$(stat -c %a "$f")" = 600 ] || fail "record mode changed"
          if grep -rq RESUME-CANARY "$XDG_STATE_HOME"; then fail "canary reached a record"; fi
          echo "ok - write"

          # Fail-open writes: unusable state dirs create nothing and return 0.
          rc=0; XDG_STATE_HOME=/proc/no/such/dir shmulcode_session_write "$U1" zai m || rc=$?
          [ "$rc" = 0 ] || fail "unwritable dir must return 0"
          [ ! -e /proc/no ] || fail "something was created under /proc"
          rc=0; (unset HOME XDG_STATE_HOME; shmulcode_session_write "$U1" zai m) || rc=$?
          [ "$rc" = 0 ] || fail "unset HOME must return 0"
          rc=0; shmulcode_session_write "not-a-uuid" zai m || rc=$?
          [ "$rc" = 0 ] || fail "bad uuid must return 0"
          [ ! -e "$d/not-a-uuid.json" ] || fail "bad uuid was written"
          if (unset HOME XDG_STATE_HOME; shmulcode_session_dir) >/dev/null; then fail "dir must fail without HOME"; fi
          # WR-03: a relative XDG_STATE_HOME is ignored (XDG spec); a relative
          # HOME is not usable either.
          [ "$(XDG_STATE_HOME=state shmulcode_session_dir)" = "$HOME/.local/state/shmulcode/sessions" ] \
            || fail "relative XDG_STATE_HOME must fall back to HOME"
          if (XDG_STATE_HOME=state HOME=h shmulcode_session_dir) >/dev/null; then fail "relative HOME must not be used"; fi
          echo "ok - write is fail-open"

          # ---- new_id ----
          id=$(shmulcode_session_new_id)
          [[ "$id" =~ $shmulcode_session_uuid_re ]] || fail "new_id is not a uuid"
          [ "$(shmulcode_session_new_id)" != "$id" ] || fail "new_id repeated"
          echo "ok - new_id"

          # ---- read ----
          shmulcode_session_read "$U1"
          [ "$SHMULCODE_SESS_FOUND" = 1 ] && [ "$SHMULCODE_SESS_PROVIDER" = zai ] && [ "$SHMULCODE_SESS_MODEL" = glm-5.4 ] \
            || fail "valid record not read"
          shmulcode_session_read "$U2"
          [ "$SHMULCODE_SESS_FOUND" = 1 ] && [ "$SHMULCODE_SESS_MODEL" = "" ] || fail "null model record"
          shmulcode_session_read 33333333-3333-4333-8333-333333333333
          [ "$SHMULCODE_SESS_FOUND" = 0 ] || fail "missing record found"
          tamper() {
            local name=$1 json=$2
            printf '%s\n' "$json" > "$d/$name.json"
            shmulcode_session_read "$name"
            [ "$SHMULCODE_SESS_FOUND" = 0 ] || fail "tampered record accepted: $json"
          }
          t1=44444444-4444-4444-8444-444444444441
          t2=44444444-4444-4444-8444-444444444442
          t3=44444444-4444-4444-8444-444444444443
          t4=44444444-4444-4444-8444-444444444444
          t5=44444444-4444-4444-8444-444444444445
          tamper "$t1" "$(jq -nc --arg p "$(printf 'zai\nfoo')" '{v:1,provider:$p,model:null}')"
          tamper "$t2" '{"v":1,"provider":"../x","model":null}'
          tamper "$t3" '{"v":1,"provider":"","model":null}'
          tamper "$t4" '{"v":2,"provider":"zai","model":null}'
          tamper "$t5" 'not json at all'
          echo "ok - read validates records"

          # ---- continue_id ----
          proj="$work/proj dir.x_y"; mkdir -p "$proj"
          cd "$proj"
          slug=$(shmulcode_session_slug "$(pwd -P)")
          pd="$CLAUDE_CONFIG_DIR/projects/$slug"
          if shmulcode_session_continue_id >/dev/null; then fail "continue_id without a projects dir"; fi
          mkdir -p "$pd/memory"
          if shmulcode_session_continue_id >/dev/null; then fail "continue_id on an empty dir"; fi
          A=aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa; B=bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb
          : > "$pd/$A.jsonl"; : > "$pd/$B.jsonl"; : > "$pd/notes.jsonl"
          touch -d '2020-01-01 00:00:00' "$pd/$A.jsonl"
          touch -d '2021-01-01 00:00:00' "$pd/$B.jsonl"
          touch -d '2030-01-01 00:00:00' "$pd/notes.jsonl" "$pd/memory"
          [ "$(shmulcode_session_continue_id)" = "$B" ] || fail "continue_id must pick the newest uuid transcript"
          touch -d '2022-01-01 00:00:00' "$pd/$A.jsonl"
          [ "$(shmulcode_session_continue_id)" = "$A" ] || fail "continue_id must follow mtime"
          echo "ok - continue_id"

          # >200-char slug: matched by prefix, only a single match counts.
          seg=$(printf 'a%.0s' $(seq 1 60))
          deep="$work/$seg/$seg/$seg/$seg"
          mkdir -p "$deep"; cd "$deep"
          dslug=$(shmulcode_session_slug "$(pwd -P)")
          [ "''${#dslug}" -gt 200 ] || fail "deep slug is not over 200 chars"
          pref="$CLAUDE_CONFIG_DIR/projects/''${dslug:0:200}-abc123"
          mkdir -p "$pref"; : > "$pref/$B.jsonl"
          [ "$(shmulcode_session_continue_id)" = "$B" ] || fail "long slug prefix match"
          mkdir -p "$CLAUDE_CONFIG_DIR/projects/''${dslug:0:200}-def456"; : > "$CLAUDE_CONFIG_DIR/projects/''${dslug:0:200}-def456/$A.jsonl"
          if shmulcode_session_continue_id >/dev/null; then fail "two prefix matches must be unknown"; fi
          cd "$proj"
          echo "ok - long slug"

          # ---- lookup ----
          SHMULCODE_SESS_MODE=resume SHMULCODE_SESS_TARGET=$U1
          shmulcode_session_lookup
          [ "$SHMULCODE_SESS_ID" = "$U1" ] && [ "$SHMULCODE_SESS_PROVIDER" = zai ] && [ "$SHMULCODE_SESS_MODEL" = glm-5.4 ] \
            || fail "lookup of a recorded session"
          SHMULCODE_SESS_TARGET=55555555-5555-4555-8555-555555555555
          shmulcode_session_lookup
          [ "$SHMULCODE_SESS_ID" = "$SHMULCODE_SESS_TARGET" ] && [ "$SHMULCODE_SESS_PROVIDER" = anthropic ] \
            || fail "an unrecorded session is anthropic"
          SHMULCODE_SESS_TARGET=""
          shmulcode_session_lookup
          [ -z "$SHMULCODE_SESS_ID" ] || fail "bare -r must be unknown"
          SHMULCODE_SESS_MODE=continue
          shmulcode_session_lookup
          [ "$SHMULCODE_SESS_ID" = "$A" ] && [ "$SHMULCODE_SESS_PROVIDER" = anthropic ] || fail "lookup -c"
          SHMULCODE_SESS_MODE=new
          shmulcode_session_lookup
          [ -z "$SHMULCODE_SESS_ID" ] || fail "new mode has no session"
          echo "ok - lookup"

          # ---- warn ----
          shmulcode_session_warn "$U1" zai zai 2> "$work/w1.err"
          [ ! -s "$work/w1.err" ] || fail "equal providers must be silent"
          SHMULCODE_RESUME_GUARD=0 shmulcode_session_warn "$U1" zai deepseek 2> "$work/w2.err"
          [ ! -s "$work/w2.err" ] || fail "SHMULCODE_RESUME_GUARD=0 must silence the warning"
          shmulcode_session_warn "$U1" zai deepseek 2> "$work/w3.err"
          [ "$(wc -l < "$work/w3.err")" = 1 ] || fail "exactly one warning line"
          grep -qF "shmulcode: warning: session 11111111 started on zai, resuming on deepseek" "$work/w3.err" || fail "warning text"
          grep -qF "(deepseek: HTTP 422)" "$work/w3.err" || fail "warning tail"
          echo "ok - warn"

          if grep -rq RESUME-CANARY "$work"; then fail "canary leaked into the work tree"; fi
          touch $out
        '';

      checks.dispatcher-resume = pkgs.runCommand "shmulcode-dispatcher-resume"
        { nativeBuildInputs = [ pkgs.coreutils pkgs.gnugrep pkgs.gnused pkgs.jq pkgs.diffutils ]; }
        ''
          ${common.prelude}
          DIRECT=${common.recorder}/bin/claude
          UDS=${cases.uDs}; UZAI=${cases.uZai}; UX=${cases.uX}; UA=${cases.uA}; UB=${cases.uB}; U1=${cases.u1}
          S="$work/state"; SD="$S/shmulcode/sessions"; CC="$work/claudecfg"
          PROJ="$work/proj dir.x_y"; mkdir -p "$PROJ"
          SLUG=$(cd "$PROJ" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')
          UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

          RUN_CWD="$PROJ"; EXTRA=(); DROP=(); STDIN="$work/empty.in"; STUB_RC=0; CACHE_PATH="$work/none.json"
          fresh() {
            setup_cfg; rm -rf "$CC"; mkdir -p "$PROJ"
            RUN_CWD="$PROJ"; EXTRA=(); DROP=(); STDIN="$work/empty.in"; STUB_RC=0; CACHE_PATH="$work/none.json"
          }
          mkrec() {
            mkdir -p "$SD"
            jq -n --arg p "$2" --arg m "$3" \
              '{v:1,provider:$p,model:(if $m=="" then null else $m end),started:"2026-01-01T00:00:00Z"}' > "$SD/$1.json"
          }

          # go <label> <target> -- argv...: env -i run, stdout/stderr/rc/rec saved by label.
          go() {
            local label=$1 target=$2 got=0 w k d skip words=()
            shift 3
            rm -rf "$rec"; mkdir -p "$rec"
            local base=(HOME="$work/h" XDG_STATE_HOME="$S" CLAUDE_CONFIG_DIR="$CC" XDG_CONFIG_HOME="$work/cfg"
              PATH=${pkgs.coreutils}/bin STUB_OUT="$rec" STUB_RC="$STUB_RC"
              SHMULCODE_USAGE_CACHE="$CACHE_PATH" RESUME_CANARY=RESUME-CANARY-0000)
            for w in "''${base[@]}"; do
              k=''${w%%=*}; skip=0
              for d in "''${DROP[@]}"; do [ "$k" != "$d" ] || skip=1; done
              [ "$skip" = 1 ] || words+=("$w")
            done
            (cd "$RUN_CWD" && env -i "''${words[@]}" "''${EXTRA[@]}" "$target" "$@" \
              < "$STDIN" > "$work/$label.out" 2> "$work/$label.err") || got=$?
            echo "$got" > "$work/$label.rc"
            cp -r "$rec" "$work/$label.rec"
          }

          nlines() { wc -l < "$work/$1.err"; }
          want_lines() { [ "$(nlines "$1")" = "$2" ] || { cat "$work/$1.err" >&2; fail "$1: stderr has $(nlines "$1") lines, want $2"; }; }
          want_rc() { [ "$(cat "$work/$1.rc")" = "$2" ] || fail "$1: exit $(cat "$work/$1.rc"), want $2"; }
          want_ran() { [ -e "$work/$1.rec/argv" ] || fail "$1: the recorder did not run"; }
          # want_warn <label> <session id> <from> <to>: exactly one matching line.
          want_warn() {
            want_lines "$1" 1
            grep -qE "^shmulcode: warning: session $(printf %.8s "$2") started on $3, resuming on $4 " "$work/$1.err" \
              || { cat "$work/$1.err" >&2; fail "$1: warning text"; }
          }
          # argv_is <label> tokens...
          argv_is() {
            local l=$1 got=() i t
            shift
            mapfile -d "" -t got < "$work/$l.rec/argv" || true
            [ "''${#got[@]}" -eq "$#" ] || fail "$l: argv length ''${#got[@]}, want $#: $(tr '\0' ' ' < "$work/$l.rec/argv")"
            i=0
            for t in "$@"; do
              [ "''${got[i]}" = "$t" ] || fail "$l: argv[$i] is '$(printf %q "''${got[i]}")', want '$(printf %q "$t")'"
              i=$((i + 1))
            done
          }
          # sid_of <label>: the single injected uuid (fails unless exactly one).
          sid_of() {
            local got=() i n=0 v=""
            mapfile -d "" -t got < "$work/$1.rec/argv" || true
            for i in "''${!got[@]}"; do
              if [ "''${got[i]}" = "--session-id" ]; then n=$((n + 1)); v=''${got[i+1]:-}; fi
            done
            [ "$n" = 1 ] || fail "$1: $n --session-id tokens, want 1"
            [[ "$v" =~ $UUID_RE ]] || fail "$1: --session-id value is not a uuid"
            printf '%s' "$v"
          }
          no_sid() { ! tr '\0' '\n' < "$work/$1.rec/argv" | grep -qx -- '--session-id' || fail "$1: --session-id present"; }
          same_direct() { # <label> <direct label>
            local f
            for f in argv env stdin; do
              cmp -s "$work/$1.rec/$f" "$work/$2.rec/$f" || fail "$1: $f differs from the direct run"
            done
            cmp -s "$work/$1.rc" "$work/$2.rc" || fail "$1: exit differs from the direct run"
          }

          # ---- RES-01: routed new session ----
          fresh
          go new1 "$DISP" -- --provider zai -p hi
          want_rc new1 0; want_lines new1 0
          id=$(sid_of new1)
          argv_is new1 --model glm-5.4 --session-id "$id" -p hi
          f="$SD/$id.json"
          [ -f "$f" ] || fail "no record for the injected id"
          jq -e '.v == 1 and .provider == "zai" and .model == "glm-5.4"
            and (.started | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:]{8}Z$"))' "$f" >/dev/null || fail "record content"
          [ "$(jq -r 'keys | join(" ")' "$f")" = "model provider started v" ] || fail "record keys"
          [ "$(stat -c %a "$f")" = 600 ] || fail "record mode"
          [ "$(stat -c %a "$SD")" = 700 ] || fail "record dir mode"
          ! grep -q / "$f" || fail "record holds a slash"
          ! grep -rq RESUME-CANARY "$S" || fail "canary in the state dir"
          [ "$(ls -A "$SD" | wc -l)" = 1 ] || fail "unexpected files in the state dir"
          echo "ok - routed new session records and injects"

          # caller-passed --session-id: recorded, not injected twice
          fresh
          go sid1 "$DISP" -- --provider zai --session-id "$U1" -p hi
          want_rc sid1 0
          [ "$(sid_of sid1)" = "$U1" ] || fail "caller id replaced"
          [ "$(jq -r .provider "$SD/$U1.json")" = zai ] || fail "caller id not recorded"
          [ "$(ls -A "$SD" | wc -l)" = 1 ] || fail "extra record for a caller id"
          echo "ok - caller session id recorded"

          # subcommand: nothing injected or recorded
          fresh
          go sub1 "$DISP" -- --provider zai mcp list
          argv_is sub1 mcp list
          [ ! -e "$S" ] || fail "subcommand created the state dir"
          echo "ok - subcommand untouched"

          # routed -c without fork: no injection, no record
          fresh
          go c1 "$DISP" -- --provider zai -c
          argv_is c1 --model glm-5.4 -c
          [ ! -e "$S" ] || fail "-c created the state dir"
          echo "ok - -c without fork is not recorded"

          # routed -r + --fork-session: fork gets its own record, original untouched
          fresh
          mkrec "$UDS" deepseek deepseek-v4-pro
          cp "$SD/$UDS.json" "$work/uds.orig"
          go fork1 "$DISP" -- --provider zai -r "$UDS" --fork-session
          want_rc fork1 0
          fid=$(sid_of fork1)
          [ "$fid" != "$UDS" ] || fail "fork reused the original id"
          [ "$(jq -r .provider "$SD/$fid.json")" = zai ] || fail "fork not recorded"
          cmp -s "$SD/$UDS.json" "$work/uds.orig" || fail "original record rewritten"
          want_warn fork1 "$UDS" deepseek zai
          echo "ok - fork records itself, original untouched"

          # ---- passthrough: zero side effects ----
          fresh
          go d1 "$DIRECT" -- -p hi
          go p1 "$DISP" -- -p hi
          same_direct p1 d1; want_lines p1 0
          [ ! -e "$S" ] || fail "passthrough created the state dir"
          echo "ok - passthrough has no side effects"

          # ---- RES-02: warnings ----
          fresh
          mkrec "$UDS" deepseek ""; mkrec "$UZAI" zai glm-5.4
          go w1 "$DISP" -- --provider zai -r "$UDS" -p hi
          want_rc w1 0; want_ran w1; want_warn w1 "$UDS" deepseek zai; no_sid w1
          argv_is w1 --model glm-5.4 -r "$UDS" -p hi
          go w2 "$DISP" -- --provider zai -r "$UZAI"
          want_lines w2 0
          # negative control: the warning is driven by the record
          rm -f "$SD/$UDS.json"
          go w3 "$DISP" -- --provider zai -r "$UDS"
          want_warn w3 "$UDS" anthropic zai
          echo "ok - routed resume warns across providers only"

          # passthrough resume (inherited provider semantics)
          fresh
          mkrec "$UDS" deepseek ""
          go dd1 "$DIRECT" -- -r "$UDS"
          go pw1 "$DISP" -- -r "$UDS"
          same_direct pw1 dd1; want_warn pw1 "$UDS" deepseek anthropic
          EXTRA=(SHMULCODE_PROVIDER=deepseek)
          go dd2 "$DIRECT" -- -r "$UDS"
          go pw2 "$DISP" -- -r "$UDS"
          same_direct pw2 dd2; want_lines pw2 0
          EXTRA=(SHMULCODE_PROVIDER=zai)
          go pw3 "$DISP" -- -r "$UX"
          want_warn pw3 "$UX" anthropic zai
          EXTRA=()
          go pw4 "$DISP" -- -r "$UX"
          want_lines pw4 0
          # negative control: without the record the same run is silent
          rm -f "$SD/$UDS.json"
          go pw5 "$DISP" -- -r "$UDS"
          want_lines pw5 0
          echo "ok - passthrough warning is the only side effect"

          # opt-out
          fresh
          mkrec "$UDS" deepseek ""
          EXTRA=(SHMULCODE_RESUME_GUARD=0)
          go g1 "$DISP" -- --provider zai -r "$UDS"; want_lines g1 0
          go g2 "$DISP" -- -r "$UDS"; want_lines g2 0
          echo "ok - SHMULCODE_RESUME_GUARD=0 silences the warning"

          # ---- -c lookup ----
          fresh
          mkrec "$UA" deepseek ""; mkrec "$UB" zai glm-5.4
          pd="$CC/projects/$SLUG"; mkdir -p "$pd"
          : > "$pd/$UA.jsonl"; : > "$pd/$UB.jsonl"
          touch -d '2020-01-01 00:00:00' "$pd/$UA.jsonl"; touch -d '2021-01-01 00:00:00' "$pd/$UB.jsonl"
          go k1 "$DISP" -- --provider deepseek -c
          want_warn k1 "$UB" zai deepseek
          touch -d '2022-01-01 00:00:00' "$pd/$UA.jsonl"
          go k2 "$DISP" -- --provider deepseek -c
          want_lines k2 0
          # negative control: opt-out keeps the B-newest fixture silent
          touch -d '2023-01-01 00:00:00' "$pd/$UB.jsonl"
          EXTRA=(SHMULCODE_RESUME_GUARD=0)
          go k3 "$DISP" -- --provider deepseek -c
          want_lines k3 0
          EXTRA=()
          go k4 "$DISP" -- --provider deepseek -c
          want_warn k4 "$UB" zai deepseek
          # unknown sessions are silent
          go k5 "$DISP" -- --provider deepseek -r
          want_lines k5 0
          go k6 "$DISP" -- --provider deepseek -r some-name
          want_lines k6 0
          rm -rf "$CC"
          go k7 "$DISP" -- --provider deepseek -c
          want_lines k7 0
          echo "ok - -c lookup by newest transcript"

          # >200-char cwd: single prefix match counts, two do not
          fresh
          mkrec "$UB" zai glm-5.4
          seg=$(printf 'a%.0s' $(seq 1 60))
          deep="$work/$seg/$seg/$seg/$seg"; mkdir -p "$deep"
          DSLUG=$(cd "$deep" && pwd -P | sed 's/[^A-Za-z0-9]/-/g')
          [ "''${#DSLUG}" -gt 200 ] || fail "deep slug is not over 200 chars"
          pref="$CC/projects/''${DSLUG:0:200}-abc123"
          mkdir -p "$pref"; : > "$pref/$UB.jsonl"
          RUN_CWD="$deep"
          go l1 "$DISP" -- --provider deepseek -c
          want_warn l1 "$UB" zai deepseek
          mkdir -p "$CC/projects/''${DSLUG:0:200}-def456"; : > "$CC/projects/''${DSLUG:0:200}-def456/$UA.jsonl"
          go l2 "$DISP" -- --provider deepseek -c
          want_lines l2 0
          echo "ok - long cwd slugs"

          # tampered record: treated as unrecorded (anthropic)
          fresh
          mkdir -p "$SD"
          jq -nc --arg p "$(printf 'zai\nfoo')" '{v:1,provider:$p,model:null}' > "$SD/$UDS.json"
          go t1 "$DISP" -- -r "$UDS"; want_lines t1 0; want_rc t1 0
          EXTRA=(SHMULCODE_PROVIDER=zai)
          go t2 "$DISP" -- -r "$UDS"; want_warn t2 "$UDS" anthropic zai
          EXTRA=()
          echo "ok - tampered record is treated as unrecorded"

          # ---- fail-open ----
          fresh
          EXTRA=(XDG_STATE_HOME=/proc/no/such/dir)
          go o1 "$DISP" -- --provider zai -p hi
          want_rc o1 0; want_ran o1; want_lines o1 0
          EXTRA=(); DROP=(HOME XDG_STATE_HOME)
          go o2 "$DISP" -- --provider zai -p hi
          want_rc o2 0; want_ran o2; want_lines o2 0; no_sid o2
          argv_is o2 --model glm-5.4 -p hi
          [ ! -e "$S" ] || fail "state dir created without HOME/XDG_STATE_HOME"
          DROP=()
          echo "ok - recording is fail-open"

          # ---- RES-03: auto on resume ----
          fresh
          mkrec "$UZAI" zai glm-5.4
          sed "s/@NOW@/$(date -u +%FT%TZ)/g" ${zaiCapped} > "$work/cache.json"
          CACHE_PATH="$work/cache.json"
          go a1 "$DISP" -- --model auto -r "$UZAI"
          want_rc a1 0; want_ran a1
          want_lines a1 1
          [ "$(cat "$work/a1.err")" = "shmulcode: auto: resuming session on zai" ] || fail "auto resume line"
          argv_is a1 --model glm-5.4 -r "$UZAI"
          [ "$(envval "$work/a1.rec" SHMULCODE_PROVIDER)" = zai ] || fail "auto resume provider"
          # negative control: a NEW auto session with the same cache walks the chain
          go a2 "$DISP" -- --model auto
          [ "$(envval "$work/a2.rec" SHMULCODE_PROVIDER)" = anthropic ] || fail "new auto session must walk the chain"
          # unrecorded session: native, never --model auto
          CACHE_PATH="$work/none.json"
          go a3 "$DISP" -- --model auto -r "$UX"
          want_rc a3 0; want_ran a3
          argv_is a3 -r "$UX"
          [ "$(envval "$work/a3.rec" SHMULCODE_PROVIDER)" = anthropic ] || fail "auto on an unrecorded session"
          ! tr '\0' '\n' < "$work/a3.rec/argv" | grep -qx auto || fail "auto leaked into argv"
          # -c with no projects dir: notice, then the normal auto line
          fresh
          go a4 "$DISP" -- --model auto -c
          want_rc a4 0; want_lines a4 2
          [ "$(sed -n 1p "$work/a4.err")" = "shmulcode: auto: cannot tell which provider this session used — choosing by usage" ] \
            || fail "auto notice line"
          case "$(sed -n 2p "$work/a4.err")" in "shmulcode: auto: "*) ;; *) fail "second line is not the auto line" ;; esac
          echo "ok - auto reuses the session provider on resume"

          # ---- canary / secrets ----
          if grep -rIl RESUME-CANARY "$S" "$work"/*.out "$work"/*.err 2>/dev/null | grep -q .; then
            fail "canary leaked into state, stdout or stderr"
          fi
          touch $out
        '';
    };
}
