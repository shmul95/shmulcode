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

survivors=()
phase=collect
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
  if nix build "$attr" --no-link >/dev/null 2>&1; then
    echo "SURVIVED: $id $name"
    survivors+=("$id")
  else
    echo "killed: $id $name"
  fi
}

mutants() {
run_mutant m1 "resolver literal" '.#checks.x86_64-linux.resolver-core' tests/resolver-cases.nix 's/needs a value/needs a valu3/'
run_mutant m2 "auto literal" '.#checks.x86_64-linux.auto-choice' tests/auto-cases.nix 's/\[ "bogus" "anthropic" \]/[ "bogus" "anthropiX" ]/'
run_mutant m3 "predicate regressed to self-comparison" '.#checks.x86_64-linux.resolver-core' tests/message-contains.nix 's/contains\(\$n\)/contains(.)/'
run_mutant m5 "subcommand detection disabled" '.#checks.x86_64-linux.resolver-core' dispatch/args.sh 's/\[\[ "\$print" -eq 0 \]\]/[[ 1 -eq 0 ]]/'
run_mutant m4 "keyFile not expanded" '.#checks.x86_64-linux.launcher-xdg' lib/mk-launcher.nix 's/resolver\.expandXdgRuntime keyFile/keyFile/'
run_mutant m6 "MANTLE routing var not unset" '.#checks.x86_64-linux.engines-hygiene' lib/hygiene.nix 's/"CLAUDE_CODE_USE_MANTLE"/"CLAUDE_CODE_USE_MANTLX"/'
run_mutant m7 "env not rebuilt (bash PWD/SHLVL leak)" '.#checks.x86_64-linux.dispatcher-passthrough' lib/exact-env.nix 's/env -i --/env --/g'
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

if [ "${#survivors[@]}" -ne 0 ]; then
  printf 'mutants survived: %s\n' "${survivors[*]}" >&2
  exit 1
fi
echo "all mutants killed"
