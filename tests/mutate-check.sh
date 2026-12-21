#!/usr/bin/env bash
# Mutation control for checks.<system>.pack-composition (shmulsidian pack).
# Runs the unmutated build first (must pass), then applies each mutant to a
# copy of the tree and requires the check to FAIL. Exits 1 naming survivors.
set -euo pipefail

root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

attr='.#checks.x86_64-linux.pack-composition'

fresh() {
  rm -rf "$work/tree"
  mkdir "$work/tree"
  (cd "$root" && git ls-files -z --cached --others --exclude-standard) |
    (cd "$root" && xargs -0 cp --parents -t "$work/tree")
  cd "$work/tree"
  git init -q . && git add -A >/dev/null 2>&1
}

echo "control: unmutated tree must pass"
fresh
nix build "$attr" --no-link >/dev/null 2>&1 || { echo "FATAL: unmutated check is red" >&2; exit 1; }

survivors=()

run_mutant() {
  local name=$1 file=$2 perl_expr=$3
  fresh
  perl -0pi -e "$perl_expr" "$file"
  if cmp -s "$file" "$root/$file"; then
    echo "FATAL: mutant $name did not change $file" >&2
    exit 1
  fi
  git add -A >/dev/null 2>&1
  if nix build "$attr" --no-link >/dev/null 2>&1; then
    echo "SURVIVED: $name"
    survivors+=("$name")
  else
    echo "killed: $name"
  fi
}

run_mutant "a: bridge ignores master enable" lib/hm-packs.nix \
  's/lib\.mkDefault \(cfg\.enable && cfg\.shmulsidian\.enable\)/lib.mkDefault cfg.shmulsidian.enable/'
run_mutant "b: flag appended without requiring the pack enabled" lib/hm-module.nix \
  's/ && config\.programs\.shmulsidian\.enable && config\.programs\.shmulsidian\.mcpConfigFile != null\)/ \&\& config.programs.shmulsidian.mcpConfigFile != null)/'
run_mutant "c: strict flag introduced" lib/hm-module.nix \
  's/(\[ )"--mcp-config"( "\$\{config\.programs\.shmulsidian\.mcpConfigFile\}" \])/$1"--strict-mcp-config"$2/'
run_mutant "d: mcpConfig opt-out ignored" lib/hm-module.nix \
  's/lib\.optionals \(cfg\.shmulsidian\.mcpConfig && /lib.optionals (/'

if [ "${#survivors[@]}" -ne 0 ]; then
  printf 'mutants survived: %s\n' "${survivors[*]}" >&2
  exit 1
fi
echo "all mutants killed"
