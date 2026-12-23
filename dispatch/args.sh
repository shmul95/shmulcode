# shellcheck shell=bash disable=SC2034
# dispatch/args.sh — pure argv scanner for --model/--provider (CORE-02).
# Sourced (not executed); deliberately has no `set -e` — the caller owns the
# shell options. NEVER execs a process, never reads files, env vars or stdin:
# argv in, request + passthrough out. The Phase 19 dispatcher and the Phase 16
# check consume it as:
#     # shellcheck source=/dev/null
#     . /nix/store/...-args.sh
#
# Contract:
#   shmulcode_args_scan "$@"            -> rc 0 | rc 64
#     rc 0: SHMULCODE_ARGS_MODEL / SHMULCODE_ARGS_PROVIDER hold the last
#           occurrence of each flag's value ("" = flag absent);
#           SHMULCODE_ARGS_PASSTHROUGH (array) = every other token, original
#           order, including a leading subcommand argv and everything from a
#           bare "--" onward.
#     rc 64: SHMULCODE_ARGS_ERROR = the one-line usage message; the caller
#           prints it to stderr and exits 64 (nothing was exec'd).
#
# Rules (locked in phase 16 CONTEXT):
#   - exact tokens only: --model / --model=x / --provider / --provider=x
#     (--modelfoo, --modelx and friends are NOT tokens and pass through)
#   - scanning stops at the first bare "--"; it and everything after it is
#     passed through untouched
#   - argv[1] in the known-subcommand list forces FULL passthrough (no scan)
#   - the subcommand list is fail-open: an unknown leading word is a
#     prompt/arg, not a subcommand — scanning proceeds normally
#   - repeated flags: last occurrence wins
#   - missing value (flag is last, `--flag=`, `--flag ""`, or the next token is a
#     shmulcode token or `--`) -> rc 64

# Known claude subcommands, kept as data (fail-open allowlist). Inventory from
# `claude --help` on 2.1.347 (the wrapped family); `config` is kept for older
# CLI builds that still ship it, and alias spellings (plugins/upgrade/kill) are
# listed as separate entries on purpose — a CLI subcommand rename must show up
# as a red fixture case, not a silent mis-scan (WR-01).
shmulcode_args_subcommands=(mcp config update upgrade doctor install setup-token
  plugin plugins agents attach auth auto-mode accept-program gateway import logs
  purge respawn rm stop kill ultrareview)

# A flag value is missing when it is empty, a bare "--", or itself a shmulcode
# token. Shared by the separated and the `=` form so both reject the same
# intent (IN-01: `--model=--provider` was accepted while `--model --provider`
# was a 64).
shmulcode_args_bad_value() {
	[[ -z "$1" || "$1" == "--" || "$1" == "--model" || "$1" == "--provider" \
		|| "$1" == --model=* || "$1" == --provider=* ]]
}

shmulcode_args_scan() {
	# Output contract for the sourcing caller: the SHMULCODE_ARGS_*
	# variables are read by the caller, never inside this file. The
	# file-level disable=SC2034 directive above covers them all.
	SHMULCODE_ARGS_MODEL=""
	SHMULCODE_ARGS_PROVIDER=""
	SHMULCODE_ARGS_ERROR=""
	SHMULCODE_ARGS_PASSTHROUGH=()

	local first="${1:-}"
	local sub
	for sub in "${shmulcode_args_subcommands[@]}"; do
		if [[ "$first" == "$sub" ]]; then
			SHMULCODE_ARGS_PASSTHROUGH=("$@")
			return 0
		fi
	done

	local token next
	while [[ $# -gt 0 ]]; do
		token="$1"
		case "$token" in
		--)
			SHMULCODE_ARGS_PASSTHROUGH+=("$@")
			return 0
			;;
		--model|--provider)
			if [[ $# -lt 2 ]] || shmulcode_args_bad_value "$2"; then
				SHMULCODE_ARGS_ERROR="shmulcode: ${token} needs a value (usage: ${token} <id> or ${token}=<id>)"
				return 64
			fi
			next="$2"
			if [[ "$token" == "--model" ]]; then
				SHMULCODE_ARGS_MODEL="$next"
			else
				SHMULCODE_ARGS_PROVIDER="$next"
			fi
			shift 2
			;;
		--model=*|--provider=*)
			next="${token#*=}"
			if shmulcode_args_bad_value "$next"; then
				SHMULCODE_ARGS_ERROR="shmulcode: ${token%%=*} needs a value (usage: ${token%%=*} <id> or ${token%%=*}=<id>)"
				return 64
			fi
			if [[ "$token" == --model=* ]]; then
				SHMULCODE_ARGS_MODEL="$next"
			else
				SHMULCODE_ARGS_PROVIDER="$next"
			fi
			shift
			;;
		*)
			SHMULCODE_ARGS_PASSTHROUGH+=("$token")
			shift
			;;
		esac
	done
	return 0
}
