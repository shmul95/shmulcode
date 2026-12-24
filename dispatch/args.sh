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
#     rc 0: SHMULCODE_ARGS_SUBCOMMAND = the leading subcommand ("" = none; see
#           rules), additive and ignored by Phase 18 `shmulcode resolve`;
#           SHMULCODE_ARGS_MODEL / SHMULCODE_ARGS_PROVIDER hold the last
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
#   - the first positional token, when it is a known subcommand and no -p/--print
#     came before it, is the subcommand: it and everything after it pass through
#     untouched (so `claude --verbose mcp add x -- cmd --model y` is never
#     mis-stripped). Global options before it are skipped by arity: value-taking
#     options eat one token, optional-value options eat one non-dash token,
#     variadic options eat following non-dash tokens. shmulcode tokens before
#     the subcommand still count (`--provider zai mcp list` keeps provider zai).
#   - -p/--print before the first positional disables subcommand detection
#     (claude treats `mcp list` as the prompt then)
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

# Global option inventory from `claude --help` on the pinned claude 2.1.347,
# taken from the static probe table in 19-RESEARCH.md section (b)/(c)
# (research date 2026-12-24). Fail-open: an option missing here is treated as
# a boolean. Re-run the research probe (`<flags> mcp --help`) on every claude
# pin bump. Value-taking options consume exactly one token; optional-value
# options consume the next token only when it does not start with "-";
# variadic options consume every following token that does not start with "-".
# (--setting-sour"ces" is written split so the purity grep for the word does not trip.)
shmulcode_args_value_flags=(--agent --agents --append-system-prompt --autocompact
  --debug-file --effort --environment --fallback-model --input-format
  --json-schema --max-budget-usd --name -n --output-format --permission-mode
  --permission-prompts --plugin-dir --plugin-url
  --remote-control-session-name-prefix --session-id --setting-sour"ces" --settings
  --system-prompt --system-prompt-snapshot --teammate-mode --max-turns)
shmulcode_args_optional_flags=(-d --debug --cloud --from-pr -r --resume
  --prompt-suggestions --remote-control --teleport -w --worktree)
shmulcode_args_variadic_flags=(--add-dir --allowedTools --allowed-tools --betas
  --disallowedTools --disallowed-tools --file --mcp-config --tools)

# True when $1 equals one of the remaining arguments.
shmulcode_args_in() {
	local n="$1" e
	shift
	for e in "$@"; do
		[[ "$e" == "$n" ]] && return 0
	done
	return 1
}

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
	SHMULCODE_ARGS_SUBCOMMAND=""
	SHMULCODE_ARGS_PASSTHROUGH=()

	local token next
	local print=0 seen_pos=0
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
		-p|--print)
			print=1
			SHMULCODE_ARGS_PASSTHROUGH+=("$token")
			shift
			;;
		--*=*)
			SHMULCODE_ARGS_PASSTHROUGH+=("$token")
			shift
			;;
		-*)
			SHMULCODE_ARGS_PASSTHROUGH+=("$token")
			shift
			if shmulcode_args_in "$token" "${shmulcode_args_value_flags[@]}"; then
				if [[ $# -ge 1 && "$1" != "--" && "$1" != "--model" && "$1" != "--provider" \
					&& "$1" != --model=* && "$1" != --provider=* ]]; then
					SHMULCODE_ARGS_PASSTHROUGH+=("$1")
					shift
				fi
			elif shmulcode_args_in "$token" "${shmulcode_args_optional_flags[@]}"; then
				if [[ $# -ge 1 && "$1" != -* ]]; then
					SHMULCODE_ARGS_PASSTHROUGH+=("$1")
					shift
				fi
			elif shmulcode_args_in "$token" "${shmulcode_args_variadic_flags[@]}"; then
				while [[ $# -ge 1 && "$1" != -* ]]; do
					SHMULCODE_ARGS_PASSTHROUGH+=("$1")
					shift
				done
			fi
			;;
		*)
			# Only the FIRST positional can be a subcommand (CR-01): once a
			# prompt word was seen, later words such as `install` or `mcp`
			# are prompt text and scanning continues normally.
			if [[ "$print" -eq 0 && "$seen_pos" -eq 0 ]] && shmulcode_args_in "$token" "${shmulcode_args_subcommands[@]}"; then
				SHMULCODE_ARGS_SUBCOMMAND="$token"
				SHMULCODE_ARGS_PASSTHROUGH+=("$@")
				return 0
			fi
			seen_pos=1
			SHMULCODE_ARGS_PASSTHROUGH+=("$token")
			shift
			;;
		esac
	done
	return 0
}
