#!/usr/bin/env bash
# Real-claude probe of the composed pack home (COMP-05).
#
# Usage: tests/pack-probe.sh [on|off]      (default: on)
#        PROBE_CONTROL=1 tests/pack-probe.sh   run the ON assertions against the
#                                          OFF home; they must fail (CONTROL-OK)
#
# Builds packages.<system>.pack-probe-home-{on,off} (composed Home Manager
# home-files, a rendered settings.json and the real `probe` launcher), lays them
# into a temp HOME / CLAUDE_CONFIG_DIR and runs one `claude -p` through the real
# launcher. The system/init event precedes any API call, so no credential or
# network is needed. ~/.claude is never touched (hash-checked before/after).
set -euo pipefail

mode=${1:-on}
control=${PROBE_CONTROL:-0}
timeout_s=${PROBE_TIMEOUT:-90}
claude_bin=${CLAUDE_BIN:-claude}
root=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)

settings_sha_const=a502159f44c65d724d8a0adc7640b9d736751a75bf80c99d521f629df462d060
skills_sha_const=cd094f09c84e03c5779a475a0a7daadb863ea769edd0bf84f9d39e67e9ef71fe

if ! command -v "$claude_bin" >/dev/null 2>&1; then
  echo "SKIP: claude not found"
  exit 0
fi
case "$mode" in on | off) ;; *) echo "usage: $0 [on|off]" >&2; exit 64 ;; esac

real_settings_sha() { sha256sum "$HOME/.claude/settings.json" 2>/dev/null | cut -d' ' -f1 || true; }
# shellcheck disable=SC2012
real_skills_sha() { ls "$HOME/.claude/skills" 2>/dev/null | sha256sum | cut -d' ' -f1; }
pre_settings=$(real_settings_sha)
pre_skills=$(real_skills_sha)

tmp=$(mktemp -d)
cleanup() {
  chmod -R u+w "$tmp" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT

# expand a leading ~ or $HOME / ${HOME} (eval-free) after stripping quotes
expand_path() {
  local p=$1
  p=${p#\"}; p=${p%\"}; p=${p#\'}; p=${p%\'}
  p=${p/#\~/$tmp/home}
  p=${p/\$\{HOME\}/$tmp/home}
  p=${p/\$HOME/$tmp/home}
  printf '%s' "$p"
}

# every path-like token (starts with /, ~ or $HOME) of a command string must exist
cmd_paths_exist() {
  local cmd=$1 tok p ok=0
  while IFS= read -r tok; do
    p=$(expand_path "$tok")
    case "$p" in
      /*) if [ -e "$p" ]; then ok=1; else echo "missing path in command: $p" >&2; return 1; fi ;;
    esac
  done < <(printf '%s\n' "$cmd" | grep -oE '"[^"]*"|[^ ]+' || true)
  [ "$ok" = 1 ] || return 2
  return 0
}

run_probe() { # $1 = out path of the home package, $2 = work dir
  local out=$1 work=$2 pid i
  mkdir -p "$work"
  cp -rs "$out/home-files/." "$work/"
  chmod -R u+w "$work"
  mkdir -p "$work/.claude"
  rm -f "$work/.claude/settings.json"
  cp "$out/claude-config/settings.json" "$work/.claude/settings.json"
  printf 'ANTHROPIC_BASE_URL=http://127.0.0.1:9\nANTHROPIC_AUTH_TOKEN=probe\n' > "$work/probe.env"
  chmod 600 "$work/probe.env"
  : > "$work/stream.jsonl"
  (
    cd "$work"
    exec env HOME="$work" CLAUDE_CONFIG_DIR="$work/.claude" SHMULCODE_ENV_FILE="$work/probe.env" PROBE_MARKER="$work/marker" \
      "$out/bin/probe" -p hi --output-format stream-json --verbose --max-turns 1 > stream.jsonl 2>stderr.txt
  ) &
  pid=$!
  # init precedes any API call: wait for it, then stop the session
  for ((i = 0; i < timeout_s * 2; i++)); do
    if grep -q '"subtype":"init"' "$work/stream.jsonl" 2>/dev/null; then break; fi
    kill -0 "$pid" 2>/dev/null || break
    sleep 0.5
  done
  sleep 1 # let SessionStart hooks finish
  kill "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
  jq -c 'select(.type=="system" and .subtype=="init")' "$work/stream.jsonl" 2>/dev/null | head -n1 > "$work/init.json" || true
}

run_direct() { # fallback ONLY when the launcher produced no init event
  local out=$1 work=$2 mcp
  echo "NOTE: direct mode (launcher produced no init event within ${timeout_s}s)"
  mcp=$(grep -o -- '--mcp-config [^ ]*' "$out/bin/probe" 2>/dev/null | head -n1 | cut -d' ' -f2 || true)
  (
    cd "$work"
    envs=(HOME="$work" CLAUDE_CONFIG_DIR="$work/.claude" PROBE_MARKER="$work/marker" ANTHROPIC_BASE_URL=http://127.0.0.1:9 ANTHROPIC_AUTH_TOKEN=probe)
    args=()
    if [ -n "$mcp" ]; then args=(--mcp-config "$mcp"); fi
    env "${envs[@]}" timeout "$timeout_s" "$claude_bin" -p hi "${args[@]}" --output-format stream-json --verbose --max-turns 1 > stream.jsonl 2>/dev/null || true
  )
  jq -c 'select(.type=="system" and .subtype=="init")' "$work/stream.jsonl" 2>/dev/null | head -n1 > "$work/init.json" || true
}

fails=()
fail() { fails+=("$1"); }

assert_on() { # $1 = work dir, $2 = out path
  local work=$1 out=$2 init=$1/init.json settings=$1/.claude/settings.json
  local want have n
  want=$(jq -r '.skills[]' "$out/manifest.json")
  local missing=0
  while IFS= read -r s; do
    jq -e --arg s "$s" '[.skills[], .slash_commands[]] | index($s) != null' "$init" >/dev/null || { missing=$((missing + 1)); echo "  skill missing: $s" >&2; }
  done <<< "$want"
  [ "$missing" = 0 ] || fail "$missing manifest skills missing from init"
  n=$(jq '[.skills[] | select(startswith("gsd-"))] | length' "$init")
  have=$(jq '.skills | length' "$out/manifest.json")
  [ "$n" -eq "$have" ] || fail "gsd-* skill count $n != manifest $have"
  jq -e '[.mcp_servers[] | select(.name=="rea" and .status=="connected")] | length == 1' "$init" >/dev/null || fail "rea not connected"
  n=$(jq '[.tools[] | select(startswith("mcp__rea__"))] | length' "$init")
  [ "$n" -ge 200 ] || fail "only $n mcp__rea__ tools"
  jq -e '.statusLine.command' "$settings" >/dev/null 2>&1 || fail "no statusLine.command in settings.json"
  local c
  c=$(jq -r '.statusLine.command // empty' "$settings")
  if [ -n "$c" ]; then cmd_paths_exist "$c" || fail "statusLine command path"; fi
  while IFS= read -r c; do
    [ -n "$c" ] || continue
    case "$c" in *PROBE_MARKER*) continue ;; esac
    cmd_paths_exist "$c" || fail "hook command path: $c"
  done < <(jq -r '[.hooks[]?[]?.hooks[]?.command] | .[]' "$settings")
  [ -s "$work/marker" ] || fail "SessionStart probe hook did not run (marker empty)"
}

assert_off() {
  local work=$1 init=$1/init.json settings=$1/.claude/settings.json n
  n=$(jq '[.skills[] | select(startswith("gsd-"))] | length' "$init")
  [ "$n" -eq 0 ] || fail "off: $n gsd-* skills present"
  jq -e '[.mcp_servers[]? | select(.name=="rea")] | length == 0' "$init" >/dev/null || fail "off: rea server present"
  n=$(jq '[.tools[] | select(startswith("mcp__rea__"))] | length' "$init")
  [ "$n" -eq 0 ] || fail "off: $n mcp__rea__ tools"
  jq -e 'has("statusLine") | not' "$settings" >/dev/null || fail "off: statusLine present"
  jq -e '[.hooks // {} | to_entries[] | select(.key != "SessionStart")] | length == 0' "$settings" >/dev/null || fail "off: non-probe hooks present"
  [ -s "$work/marker" ] || fail "off: SessionStart probe hook did not run (marker empty)"
}

variant=$mode
if [ "$control" = 1 ]; then variant=off; fi
out=$(cd "$root" && nix build --no-link --print-out-paths ".#pack-probe-home-$variant")
work=$tmp/home
run_probe "$out" "$work"
if [ ! -s "$work/init.json" ]; then
  run_direct "$out" "$work"
fi
if [ ! -s "$work/init.json" ]; then
  echo "FAIL: no system/init event captured" >&2
  exit 1
fi

fields=$(jq -r '[ "init keys used: skills, slash_commands, tools, mcp_servers",
  "servers: \([.mcp_servers[] | "\(.name)=\(.status)"] | join(" "))",
  "skills: \(.skills|length) (gsd-*: \([.skills[]|select(startswith("gsd-"))]|length))",
  "tools: \(.tools|length) (mcp__rea__: \([.tools[]|select(startswith("mcp__rea__"))]|length))"
 ] | join("; ")' "$work/init.json")
echo "$fields; marker: $(tr '\n' ' ' < "$work/marker" 2>/dev/null || true)"

if [ "$control" = 1 ]; then
  assert_on "$work" "$out" 2>/dev/null || true
  if [ "${#fails[@]}" -gt 0 ]; then
    echo "control: ON assertions failed on the OFF home as required (${#fails[@]} failures)"
    verdict=CONTROL-OK
  else
    echo "FAIL: control: ON assertions passed on the OFF home (probe is vacuous)" >&2
    exit 1
  fi
elif [ "$mode" = on ]; then
  assert_on "$work" "$out"
  verdict=OK
else
  assert_off "$work"
  verdict=OK
fi

if [ "$verdict" = OK ] && [ "${#fails[@]}" -gt 0 ]; then
  printf 'FAIL: %s\n' "${fails[@]}" >&2
  exit 1
fi

# ~/.claude must be untouched
post_settings=$(real_settings_sha)
post_skills=$(real_skills_sha)
if [ "$pre_settings" != "$post_settings" ] || [ "$pre_skills" != "$post_skills" ]; then
  echo "FAIL: real ~/.claude drifted during the probe" >&2
  exit 1
fi
if [ -n "$pre_settings" ]; then
  if [ "$pre_settings" != "$settings_sha_const" ] || [ "$pre_skills" != "$skills_sha_const" ]; then
    echo "NOTE: ~/.claude differs from the phase-10 reference hashes (but did not change during the run)"
  fi
fi

if [ "$verdict" = CONTROL-OK ]; then
  echo CONTROL-OK
else
  echo "OK (limits: settings rendered by the stub composer, not spine's real composer/installer; launcher/claude only, not mimocode/deepcode)"
fi
