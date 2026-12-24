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
    };
}
