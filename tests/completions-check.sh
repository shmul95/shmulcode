#!/usr/bin/env bash
# Function-level proof of the bash and zsh completions (no PTY, D-20).
# Inputs (env): PKG (built shmulcode), LISTING (listing json), ARGS_SH.
set -euo pipefail
fail() { echo "FAIL: $*" >&2; exit 1; }
pass() { echo "ok - completions: $*"; }

BASHF="$PKG/share/bash-completion/completions/claude"
ZDIR="$PKG/share/zsh/site-functions"
export BASHF ZDIR
work="$(mktemp -d)"
export LOG="$work/compopt.log"

# ---- expected sets, computed independently from the listing JSON ----
exp_all() {
  jq -r '[.native.aliases[], "auto",
          (.models[] | .id, (if .oneM then .id + "[1m]" else empty end)),
          (.providers[].tiers[] | select(. != null))] | unique[]' "$LISTING"
}
exp_providers() { jq -r '.providers[].id' "$LISTING"; }
exp_for() { # provider id
  jq -r --arg p "$1" '
    (.providers[] | select(.id == $p)) as $pr
    | if $pr.native then [.native.aliases[], "auto"]
      else ["auto"]
        + (["default","opus","sonnet","haiku"] | map(select($pr.tiers[.] != null)))
        + [.models[] | select(.provider == $p) | .id, (if .oneM then .id + "[1m]" else empty end)]
        + [$pr.tiers[] | select(. != null)]
      end | unique[]' "$LISTING"
}
sorted() { LC_ALL=C sort -u; }
same() { # name actual expected
  if [[ "$2" != "$3" ]]; then
    printf 'actual:\n%s\nexpected:\n%s\n' "$2" "$3" >&2
    fail "$1"
  fi
}

# ---- bash driver ----
bash_complete() { # words...; cursor is the last word
  : > "$LOG"
  bash -c '
    set -u
    compopt() { echo "compopt $*" >> "$LOG"; }
    . "$BASHF"
    COMP_WORDS=("$@"); COMP_CWORD=$(( $# - 1 ))
    cur="${COMP_WORDS[COMP_CWORD]}"; prev=""
    if (( COMP_CWORD > 0 )); then prev="${COMP_WORDS[COMP_CWORD-1]}"; fi
    _shmulcode_claude_complete claude "$cur" "$prev"
    for r in ${COMPREPLY[@]+"${COMPREPLY[@]}"}; do printf "%s\n" "$r"; done
  ' _ "$@" | sed 's/\\//g' | sorted
}
bash_prefix() { exp_all | grep -F -- "^$1" || true; }

ALL="$(exp_all | sorted)"
same "bash --model all" "$(bash_complete claude --model "")" "$ALL"
grep -qF 'deepseek-v4-pro\[1m\]' <(bash -c 'set -u; compopt(){ :; }; . "$BASHF"; COMP_WORDS=(claude --model ""); COMP_CWORD=2; _shmulcode_claude_complete claude "" --model; printf "%s\n" "${COMPREPLY[@]}"') \
  || fail "[1m] candidates are not printf %q escaped"
pass "bash --model lists everything, [1m] escaped"

same "bash --model deep" "$(bash_complete claude --model deep)" "$(exp_all | grep '^deep' | sorted)"
same "bash --model = gl" "$(bash_complete claude --model = gl)" "$(exp_all | grep '^glm' | sorted)"
same "bash --model =" "$(bash_complete claude --model =)" "$ALL"
pass "bash --model prefix and = forms"

same "bash --provider all" "$(bash_complete claude --provider "")" "$(exp_providers | sorted)"
same "bash --provider z" "$(bash_complete claude --provider z)" "zai"
same "bash --provider = z" "$(bash_complete claude --provider = z)" "zai"
pass "bash --provider"

for p in $(exp_providers); do
  want="$(exp_for "$p" | sorted)"
  got="$(bash_complete claude --provider "$p" --model "")"
  same "bash --provider $p --model" "$got" "$want"
  same "bash --provider = $p --model" "$(bash_complete claude --provider = "$p" --model "")" "$want"
  if grep -qx 'subagent' <<<"$got"; then fail "subagent offered for $p"; fi
done
zai_set="$(bash_complete claude --provider zai --model "")"
grep -qx 'opus' <<<"$zai_set" || fail "zai restricted set lacks opus"
if grep -qx 'default' <<<"$zai_set"; then fail "zai offers a null default slot"; fi
if grep -qx 'subagent' <<<"$zai_set"; then fail "subagent offered"; fi
if grep -q '^deepseek' <<<"$zai_set"; then fail "foreign ids offered under zai"; fi
same "bash --provider bogus --model" "$(bash_complete claude --provider bogus --model "")" "$ALL"
pass "bash --provider P restricts --model (listing parity per provider)"

expect_delegate() { # name words...
  local name="$1"; shift
  local out; out="$(bash_complete "$@")"
  [[ -z "$out" ]] || fail "$name: COMPREPLY not empty: $out"
  grep -q -- '-o default' "$LOG" || fail "$name: default completion not requested"
}
expect_delegate "bash -p" claude -p ""
expect_delegate "bash subcommand" claude mcp --model ""
expect_delegate "bash bare --" claude -- --model ""
pass "bash delegates every other position"

# prior registration capture and idempotent re-source
prior() {
  bash -c '
    set -u
    compopt() { echo "compopt $*" >> "$LOG"; }
    _fake_prev() { COMPREPLY=(fake); }
    complete -F _fake_prev claude
    . "$BASHF"; . "$BASHF"
    COMP_WORDS=(claude -p ""); COMP_CWORD=2
    _shmulcode_claude_complete claude "" -p
    printf "%s\n" "${COMPREPLY[@]}"
    complete -p claude
  ' _
}
out="$(prior)"
grep -qx 'fake' <<<"$out" || fail "prior completion not delegated to"
grep -q 'complete -F _shmulcode_claude_complete claude' <<<"$out" || fail "own registration missing"
: > "$LOG"
bash -c 'compopt() { echo "compopt $*" >> "$LOG"; }; . "$BASHF"; . "$BASHF"; COMP_WORDS=(claude -p ""); COMP_CWORD=2; _shmulcode_claude_complete claude "" -p; echo "n=${#COMPREPLY[@]}"' | grep -qx 'n=0' || fail "double source self-delegates"
grep -q -- '-o default' "$LOG" || fail "double source lost default fallback"
pass "prior registration captured; re-source idempotent"

# ---- subcommand parity (D-19) ----
want_subs="$(bash -c '. "$1"; echo "${shmulcode_args_subcommands[*]}"' _ "$ARGS_SH")"
got_bash="$(sed -n 's/^# shmulcode-subcommands: //p' "$BASHF")"
got_zsh="$(sed -n 's/^subs=(\(.*\))$/\1/p' "$ZDIR/_claude")"
same "bash subcommands" "$got_bash" "$want_subs"
same "zsh subcommands" "$got_zsh" "$want_subs"
pass "embedded subcommands equal args.sh"

# ---- lint ----
bash -n "$BASHF"
shellcheck -s bash "$BASHF"
zsh -n "$ZDIR/_claude"
head -1 "$ZDIR/_claude" | grep -qx '#compdef claude' || fail "zsh compdef line"
if grep -E '@(PROVIDERS|SUBCOMMANDS|ALL_MODELS|PROVIDER_CASES)@' "$BASHF" "$ZDIR/_claude"; then fail "unrendered placeholder"; fi
if grep -E 'compadd.* -Q' "$ZDIR/_claude"; then fail "compadd -Q"; fi
if grep -E '\beval\b' "$BASHF" "$ZDIR/_claude"; then fail "eval in completion"; fi
pass "bash -n, shellcheck, zsh -n, no placeholders, no -Q, no eval"

# ---- zsh driver ----
zsh_complete() { # words...; cursor is the last word
  ZOUT=$(zsh -f -c '
    fpath=("$ZDIR" $fpath)
    autoload -Uz _claude
    compadd() {
      print "PREFIX:$PREFIX"
      [[ $1 == -Q ]] && print QFLAG
      if [[ $1 == -a ]]; then print -rl -- ${(P)2}; else print -rl -- "$@"; fi
    }
    compset() { [[ $1 == -P && $words[CURRENT] == $2* ]] && PREFIX=${PREFIX#$2}; return 0 }
    _default() { print DEFAULT }
    words=("$@"); CURRENT=$#; PREFIX=$words[CURRENT]
    _claude
  ' _ "$@")
  if grep -qx QFLAG <<<"$ZOUT"; then fail "zsh compadd -Q used"; fi
  printf '%s\n' "$ZOUT" | sed '/^$/d;/^PREFIX:/d' | sorted
}
zsh_pfx() { zsh_complete "$@" >/dev/null; printf '%s\n' "$ZOUT" | sed -n '1s/^PREFIX://p'; }
same "zsh --model all" "$(zsh_complete claude --model "")" "$ALL"
same "zsh --model deep (compadd filters by PREFIX)" "$(zsh_complete claude --model deep)" "$ALL"
same "zsh --model=gl" "$(zsh_complete claude --model=gl)" "$ALL"
same "zsh --model=gl prefix" "$(zsh_pfx claude --model=gl)" "gl"
same "zsh --model deep prefix" "$(zsh_pfx claude --model deep)" "deep"
same "zsh --provider" "$(zsh_complete claude --provider "")" "$(exp_providers | sorted)"
same "zsh --provider=z" "$(zsh_complete claude --provider=z)" "$(exp_providers | sorted)"
for p in $(exp_providers); do
  same "zsh --provider $p --model" "$(zsh_complete claude --provider "$p" --model "")" "$(exp_for "$p" | sorted)"
  same "zsh --provider=$p --model" "$(zsh_complete claude --provider="$p" --model "")" "$(exp_for "$p" | sorted)"
done
same "zsh bogus provider" "$(zsh_complete claude --provider bogus --model "")" "$ALL"
same "zsh -p" "$(zsh_complete claude -p "")" "DEFAULT"
same "zsh subcommand" "$(zsh_complete claude mcp --model "")" "DEFAULT"
same "zsh bare --" "$(zsh_complete claude -- --model "")" "DEFAULT"
pass "zsh behavior with stubbed compadd/compset/_default"

# ---- WR-05: "subagent is never offered" against a table where it could be ----
# Last section: BASHF/ZDIR/LISTING are switched to the override build for good.
BASHF="$OVR_PKG/share/bash-completion/completions/claude"
ZDIR="$OVR_PKG/share/zsh/site-functions"
LISTING="$OVR_LISTING"
export BASHF ZDIR
sub_raw="$(jq -r '.providers[] | select(.id == "zai") | .tiers.subagent // ""' "$LISTING")"
[[ -n "$sub_raw" ]] || fail "override listing must carry a non-null zai subagent tier"
n_sub=0
for p in $(exp_providers); do
  want="$(exp_for "$p" | sorted)"
  got_b="$(bash_complete claude --provider "$p" --model "")"
  got_z="$(zsh_complete claude --provider "$p" --model "")"
  same "override bash --provider $p --model" "$got_b" "$want"
  same "override zsh --provider $p --model" "$got_z" "$want"
  if grep -qx 'subagent' <<<"$got_b"; then fail "bash offers the subagent slot for $p"; fi
  if grep -qx 'subagent' <<<"$got_z"; then fail "zsh offers the subagent slot for $p"; fi
  raw="$(jq -r --arg p "$p" '.providers[] | select(.id == $p) | .tiers.subagent // ""' "$LISTING")"
  if [[ -n "$raw" ]]; then
    n_sub=$((n_sub + 1))
    # the raw subagent id is still a model id the provider accepts
    grep -qxF -- "$raw" <<<"$got_b" || fail "bash --provider $p --model lacks the raw subagent id $raw"
  fi
done
[[ "$n_sub" -ge 1 ]] || fail "no provider with a subagent tier was exercised"
pass "subagent slot never offered, even with a non-null subagent tier ($n_sub provider)"

echo "ok - completions: all checks passed"
