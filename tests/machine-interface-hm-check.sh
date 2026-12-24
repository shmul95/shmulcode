#!/usr/bin/env bash
# Process-level proof that the Home Manager-built admin embeds the HM table and
# the baked credential paths. Inputs (env): HM_ADMIN (zai keyFile, overridden
# opus tier), HM_RT (zai without keyFile), FLAKE_ADMIN, CAT (coreutils bin dir).
set -euo pipefail
fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok - machine-interface-hm: $*"; }

work="$(mktemp -d)"
mkdir -p "$work/xdg" "$work/run"
LEAKVAL="SHMULCODE-HM-LEAK-VALUE-91c4"

run_with() { # $1 binary, rest = args; stdout -> $work/o, stderr -> $work/e
  local bin="$1"
  shift
  rc=0
  env -i HOME="$work" XDG_CONFIG_HOME="$work/xdg" XDG_RUNTIME_DIR="$work/run" \
    SHMULCODE_USAGE_CACHE="$work/cache.json" PATH="$CAT" ${XENV[@]+"${XENV[@]}"} \
    "$bin" "$@" >"$work/o" 2>"$work/e" </dev/null || rc=$?
}
XENV=()
one_line() { [ "$(wc -l <"$1")" -eq 1 ] && [ "$(wc -c <"$1")" -gt 1 ]; }

# ---- the HM table, not the flake table, is embedded ----
run_with "$HM_ADMIN/bin/shmulcode" models --json
[ "$rc" -eq 0 ] || fail "HM models --json exit $rc"
jq -e '.providers[] | select(.id == "zai") | .tiers.opus == "glm-5.1"' "$work/o" >/dev/null \
  || fail "HM-overridden opus tier missing from models: $(cat "$work/o")"
jq -e '.models[] | select(.id == "glm-5.1" and .provider == "zai") | .tiers | index("opus") != null' "$work/o" >/dev/null \
  || fail "models[] lacks glm-5.1 with the opus tier"
run_with "$FLAKE_ADMIN/bin/shmulcode" models --json
jq -e '.providers[] | select(.id == "zai") | .tiers.opus != "glm-5.1"' "$work/o" >/dev/null \
  || fail "flake admin must not carry the HM override"
[ "$HM_ADMIN" != "$FLAKE_ADMIN" ] || fail "HM admin is the flake admin"
pass "HM-overridden tier in models, differs from the flake build"

# ---- baked credential path (D-16) ----
key="$work/run/shmulcode-check/z"
run_with "$HM_ADMIN/bin/shmulcode" resolve --provider zai --json
[ "$rc" -eq 78 ] || fail "baked path absent: expected 78 (got $rc)"
one_line "$work/e" || fail "78 must print exactly one stderr line"
mkdir -p "$work/run/shmulcode-check"
printf 'export CANARY_VALUE=%s\n' "$LEAKVAL" > "$key"
chmod 600 "$key"
run_with "$HM_ADMIN/bin/shmulcode" resolve --provider zai --json
[ "$rc" -eq 0 ] || fail "baked path present: expected 0 (got $rc)"
jq -e '.ok == true and .provider == "zai" and .model == "glm-5.1" and .tier == "opus"' "$work/o" >/dev/null \
  || fail "default tier under HM table: $(cat "$work/o")"
run_with "$HM_ADMIN/bin/shmulcode" resolve --model opus --provider zai --json
[ "$rc" -eq 0 ] || fail "resolve --model opus --provider zai exit $rc"
jq -e '.ok == true and .provider == "zai" and .model == "opus" and .tier == "opus"' "$work/o" >/dev/null \
  || fail "tier under provider: $(cat "$work/o")"
run_with "$HM_ADMIN/bin/shmulcode" resolve --model glm-5.1 --json
[ "$rc" -eq 0 ] || fail "resolve --model glm-5.1 exit $rc"
jq -e '.provider == "zai" and .model == "glm-5.1"' "$work/o" >/dev/null || fail "glm-5.1 record: $(cat "$work/o")"
pass "baked \${XDG_RUNTIME_DIR} key path honoured; HM tier resolved"

# ---- a provider not enabled in HM is unavailable (D-16) ----
run_with "$HM_ADMIN/bin/shmulcode" resolve --model deepseek-flash --json
[ "$rc" -eq 78 ] || fail "non-enabled provider: expected 78 (got $rc): $(cat "$work/o")"
one_line "$work/e" || fail "non-enabled provider: one stderr line expected"
jq -e '.ok == false and .code == 78 and (has("provider") | not)' "$work/o" >/dev/null \
  || fail "non-enabled provider record: $(cat "$work/o")"
pass "non-enabled provider resolves to 78"

# ---- runtime-default home: only the XDG env file satisfies it ----
run_with "$HM_RT/bin/shmulcode" resolve --provider zai --json
[ "$rc" -eq 78 ] || fail "runtime default absent: expected 78 (got $rc)"
mkdir -p "$work/xdg/zcode"
printf 'export CANARY_VALUE=%s\n' "$LEAKVAL" > "$work/xdg/zcode/env"
chmod 600 "$work/xdg/zcode/env"
run_with "$HM_RT/bin/shmulcode" resolve --provider zai --json
[ "$rc" -eq 0 ] || fail "runtime default present: expected 0 (got $rc)"
pass "runtime-default credential path"

# ---- WR-02: baked paths with runtime variables expand like the launcher ----
# zai envFile = "$HOME/.secrets/zai.env"; deepseek keyFile = "${SHMULCODE_MI_DIR}/ds-key".
run_with "$HM_VARS/bin/shmulcode" resolve --provider zai --json
[ "$rc" -eq 78 ] || fail "\$HOME envFile absent: expected 78 (got $rc)"
mkdir -p "$work/.secrets"
printf 'export CANARY_VALUE=%s\n' "$LEAKVAL" > "$work/.secrets/zai.env"
chmod 600 "$work/.secrets/zai.env"
run_with "$HM_VARS/bin/shmulcode" resolve --provider zai --json
[ "$rc" -eq 0 ] || fail "\$HOME envFile present: expected 0 (got $rc): $(cat "$work/e")"
# auto: anthropic capped -> the next configured provider. zai is configured only
# if its $HOME path is expanded; otherwise auto would skip it for deepseek.
printf '{"anthropic":{"kind":"windows","windows":[{"name":"7d","pct":97,"resets_at":null}],"fetched_at":"%s"}}\n' \
  "$(date -u +%FT%TZ)" > "$work/cache.json"
run_with "$HM_VARS/bin/shmulcode" resolve --model auto --json
[ "$rc" -eq 0 ] || fail "auto with \$HOME envFile: exit $rc"
jq -e '.ok == true and .auto == true and .provider == "zai"' "$work/o" >/dev/null \
  || fail "auto must pick zai via its \$HOME envFile: $(cat "$work/o")"
rm -f "$work/cache.json"
# braced arbitrary variable; unset -> empty segment (/ds-key), exactly like the launcher.
mkdir -p "$work/mi"
printf 'export CANARY_VALUE=%s\n' "$LEAKVAL" > "$work/mi/ds-key"
chmod 600 "$work/mi/ds-key"
run_with "$HM_VARS/bin/shmulcode" resolve --provider deepseek --json
[ "$rc" -eq 78 ] || fail "unset \${SHMULCODE_MI_DIR}: expected 78 (got $rc)"
one_line "$work/e" || fail "unset variable 78: one stderr line"
XENV=(SHMULCODE_MI_DIR="$work/mi")
run_with "$HM_VARS/bin/shmulcode" resolve --provider deepseek --json
[ "$rc" -eq 0 ] || fail "set \${SHMULCODE_MI_DIR}: expected 0 (got $rc): $(cat "$work/e")"
for args in "resolve --provider zai --json" "resolve --provider deepseek --json" "resolve --model auto --json" \
  "resolve --model glm-5.4 --provider deepseek --json"; do
  # shellcheck disable=SC2086
  run_with "$HM_VARS/bin/shmulcode" $args
  if cat "$work/o" "$work/e" | grep -qF -e "$LEAKVAL" -e ".secrets" -e "ds-key" -e "$work"; then
    fail "leak in output of: $args"
  fi
done
XENV=()
pass "baked \$HOME / \${VAR} paths expand like the launcher (unset -> empty segment)"

# ---- leak sweep ----
for args in "models --json" "resolve --provider zai --json" "resolve --model opus --provider zai --json" \
  "resolve --model deepseek-flash --json"; do
  # shellcheck disable=SC2086
  run_with "$HM_ADMIN/bin/shmulcode" $args
  if cat "$work/o" "$work/e" | grep -qF -e "$LEAKVAL" -e "shmulcode-check" -e "$work"; then
    fail "leak in output of: $args"
  fi
done
pass "no key value, key path or temp dir in any output"

# ---- completions ship and carry the HM table ----
bf="$HM_ADMIN/share/bash-completion/completions/claude"
[ -f "$bf" ] || fail "HM package lacks the bash completion"
[ -f "$HM_ADMIN/share/zsh/site-functions/_claude" ] || fail "HM package lacks the zsh completion"
model_words() { # $1 bash completion file, rest = COMP_WORDS (cursor on the last, empty word)
  bash -c 'set -u; compopt() { :; }; f="$1"; shift; . "$f"; COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 )); _shmulcode_claude_complete claude "" "${COMP_WORDS[COMP_CWORD-1]}"; printf "%s\n" ${COMPREPLY[@]+"${COMPREPLY[@]}"}' _ "$@"
}
ff="$FLAKE_ADMIN/share/bash-completion/completions/claude"
[ -f "$ff" ] || fail "flake package lacks the bash completion"
# WR-04: glm-hm-only-9 exists only in the HM table (extraModels); glm-5.1 is in
# the base catalog too, so it cannot tell the two builds apart.
out="$(model_words "$bf" claude --model "")"
grep -qx 'glm-hm-only-9' <<<"$out" || fail "HM completion --model list lacks the HM-only id glm-hm-only-9"
out="$(model_words "$ff" claude --model "")"
[ -n "$out" ] || fail "flake completion --model list is empty"
if grep -qx 'glm-hm-only-9' <<<"$out"; then fail "flake completion carries the HM-only id"; fi
out="$(model_words "$bf" claude --provider zai --model "")"
grep -qx 'glm-hm-only-9' <<<"$out" || fail "HM completion --provider zai --model lacks glm-hm-only-9"
grep -qx 'opus' <<<"$out" || fail "HM completion --provider zai --model lacks the opus slot"
pass "completion files shipped; --model list carries the HM-only id, the flake list does not"
echo "ok - machine-interface-hm: all checks passed"
