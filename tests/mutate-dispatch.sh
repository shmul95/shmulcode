#!/usr/bin/env bash
# Mutation harness for the Phase 19 dispatcher checks. Each mutant is applied
# to a copy of the tree and the named check must FAIL. Exits 1 naming survivors.
# Usage: bash tests/mutate-dispatch.sh [m1 m2 ...]   (no args = every mutant)
# Later plans append mutants as single run_mutant lines.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

selected=("$@")

is_selected() {
  [ "${#selected[@]}" -eq 0 ] && return 0
  local s
  for s in "${selected[@]}"; do [ "$s" = "$1" ] && return 0; done
  return 1
}

fresh() {
  rm -rf "$work/tree"
  mkdir "$work/tree"
  (cd "$root" && git ls-files -z --cached --others --exclude-standard) |
    (cd "$root" && xargs -0 cp --parents -t "$work/tree")
  cd "$work/tree"
  git init -q . && git add -A >/dev/null 2>&1
}

# mutant table: id|name|attr|file|perl expr  (kept as run_mutant lines below;
# the first pass only collects attrs for the control build)
attrs=()
collect_mutant() {
  is_selected "$1" || return 0
  local a
  for a in "${attrs[@]:-}"; do [ "$a" = "$3" ] && return 0; done
  attrs+=("$3")
}

# WR-04: the check attribute follows the host system instead of a hardcoded
# x86_64-linux (on another system every mutant would "die" of a missing attr).
sys=$(nix eval --impure --raw --expr builtins.currentSystem)

survivors=()
inconclusive=()
phase=collect
# A mutant counts as killed only when the check's own assertion fired: the
# build log (-L, full) must carry the check's `FAIL:` marker. Any other build
# failure (eval error, shellcheck, missing attribute, sandbox) proves nothing
# about the assertion and makes the mutant INCONCLUSIVE, which fails the run.
run_mutant() {
  local id=$1 name=$2 attr=$3 file=$4 perl_expr=$5
  if [ "$phase" = collect ]; then collect_mutant "$id" "$name" "$attr"; return 0; fi
  is_selected "$id" || return 0
  fresh
  perl -0pi -e "$perl_expr" "$file"
  if cmp -s "$file" "$root/$file"; then
    echo "FATAL: mutant $id ($name) did not change $file" >&2
    exit 1
  fi
  git add -A >/dev/null 2>&1
  local log="$work/build-$id.log"
  if nix build -L "$attr" --no-link >"$log" 2>&1; then
    echo "SURVIVED: $id $name"
    survivors+=("$id")
  elif grep -q 'FAIL:' "$log"; then
    echo "killed: $id $name"
  else
    echo "INCONCLUSIVE: $id $name (build failed without a FAIL: assertion)"
    tail -n 15 "$log" >&2
    inconclusive+=("$id")
  fi
}

mutants() {
run_mutant m1 "resolver literal" ".#checks.$sys.resolver-core" tests/resolver-cases.nix 's/needs a value/needs a valu3/'
run_mutant m2 "auto literal" ".#checks.$sys.auto-choice" tests/auto-cases.nix 's/\[ "bogus" "anthropic" \]/[ "bogus" "anthropiX" ]/'
run_mutant m3 "predicate regressed to self-comparison" ".#checks.$sys.resolver-core" tests/message-contains.nix 's/contains\(\$n\)/contains(.)/'
run_mutant m5 "subcommand detection disabled" ".#checks.$sys.resolver-core" dispatch/args.sh 's/\[\[ "\$print" -eq 0 && /[[ 1 -eq 0 && /'
run_mutant m4 "keyFile not expanded" ".#checks.$sys.launcher-xdg" lib/mk-launcher.nix 's/resolver\.expandXdgRuntime keyFile/keyFile/'
run_mutant m6 "MANTLE routing var not unset" ".#checks.$sys.engines-hygiene" lib/hygiene.nix 's/"CLAUDE_CODE_USE_MANTLE"/"CLAUDE_CODE_USE_MANTLX"/'
run_mutant m7 "env not rebuilt (bash PWD/SHLVL leak)" ".#checks.$sys.dispatcher-passthrough" lib/exact-env.nix 's/env -i --/env --/g'
run_mutant m8 "SHMULCODE_PROVIDER overlay renamed" ".#checks.$sys.dispatcher-routed" lib/mk-dispatcher.nix 's/SHMULCODE_PROVIDER="\$provider"/SHMULCODE_PROVIDERX="\$provider"/'
# m9: the plan's plain-exec mutant (shmulcode_exec -> exec in lib/mk-alias.nix) is an
# EQUIVALENT mutant: aliases always route through an engine, and the engine's own bash
# exec renormalises PWD/SHLVL/_ identically for both paths, so no recorded byte can differ.
# m9 therefore drops the alias argument forwarding, which parity must detect.
run_mutant m9 "alias drops forwarded args" ".#checks.$sys.dispatcher-parity" lib/mk-alias.nix 's/--provider \$\{lib\.escapeShellArg provider\} "\$@"/--provider \${lib.escapeShellArg provider}/'
run_mutant m10 "record umask relaxed" ".#checks.$sys.session-core" dispatch/session.sh 's/umask 077/umask 022/'
run_mutant m11 "warn comparison inverted" ".#checks.$sys.dispatcher-resume" dispatch/session.sh 's/\[\[ "\$2" != "\$3" \]\]/[[ "\$2" == "\$3" ]]/'
run_mutant m12 "subcommand detected on any positional (CR-01)" ".#checks.$sys.resolver-core" dispatch/args.sh 's/ && "\$seen_pos" -eq 0 \]\]/ ]]/'
run_mutant m13 "fail-open drops overlay exports (CR-02)" ".#checks.$sys.exact-env" lib/exact-env.nix 's/export "\$1"/: "\$1"/'
# m14 reintroduces the iteration-1 over-broad condition (refuse whenever --model
# auto was used, even with a named provider); m19 disables the rule outright.
run_mutant m14 "SHMULCODE_ENV_FILE refused for a named provider with --model auto (CR-03 / WR-01 it2)" ".#checks.$sys.dispatcher-routed" lib/mk-dispatcher.nix 's/if \[ -z "\$want_provider" \]; then/if [ -z "\$want_provider" ] || [ "\$is_auto_req" = 1 ]; then/'
run_mutant m15 "bundled short flags not expanded (WR-01)" ".#checks.$sys.session-core" dispatch/session.sh 's/if \[\[ "\$t" == -\[!-\]\* \]\]; then/if false; then/'
run_mutant m16 "existing record overwritten (WR-02)" ".#checks.$sys.session-core" dispatch/session.sh 's/ln "\$tmp"/mv -f "\$tmp"/; s/\[\[ ! -e "\$d\/\$id\.json" \]\] \|\| return 0/:/'
run_mutant m17 "relative XDG_STATE_HOME accepted (WR-03)" ".#checks.$sys.session-core" dispatch/session.sh 's/\[\[ "\$\{XDG_STATE_HOME:-\}" == \/\* \]\]/[[ -n "\${XDG_STATE_HOME:-}" ]]/'
run_mutant m18 "engine env name drift accepted (WR-05)" ".#checks.$sys.engines-env" lib/mk-instance-launchers.nix 's/assert lib\.assertMsg \(envName == command\)/assert lib.assertMsg true/'
run_mutant m19 "SHMULCODE_ENV_FILE routing rule disabled (CR-03)" ".#checks.$sys.dispatcher-routed" lib/mk-dispatcher.nix 's/if \[ -n "\x27\x27\$\{SHMULCODE_ENV_FILE:-\}" \] && \[ "\$native" != "true" \]; then/if false; then/'
run_mutant m20 "bundle bin/claude shadowed by claude-code (WR-02 it2)" ".#checks.$sys.bundle-layout" modules/checks.nix 's/paths = stubSurface\.bundleLaunchers \+\+/paths = [ stubClaude ] ++ stubSurface.bundleLaunchers ++/'
run_mutant m21 "inherited provider not sanitised in the refusal (IN-06)" ".#checks.$sys.dispatcher-routed" lib/mk-dispatcher.nix 's/SHMULCODE_PROVIDER\/\/\[\^A-Za-z0-9\._-\]\/\?\} session/SHMULCODE_PROVIDER} session/'
}

phase=collect
mutants
echo "control: unmutated tree must pass"
fresh
for a in "${attrs[@]:-}"; do
  [ -n "$a" ] || continue
  nix build "$a" --no-link >/dev/null 2>&1 || { echo "FATAL: unmutated $a is red" >&2; exit 1; }
done

phase=run
mutants

if [ "${#inconclusive[@]}" -ne 0 ]; then
  printf 'mutants inconclusive (no FAIL: marker): %s\n' "${inconclusive[*]}" >&2
  exit 1
fi
if [ "${#survivors[@]}" -ne 0 ]; then
  printf 'mutants survived: %s\n' "${survivors[*]}" >&2
  exit 1
fi
echo "all mutants killed"
