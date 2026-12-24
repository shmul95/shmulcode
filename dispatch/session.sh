# shellcheck shell=bash disable=SC2034,SC2154
# dispatch/session.sh — resume guard helpers for the `claude` dispatcher
# (RES-01..03, D-27..D-30, D-40, D-41). Sourced, never executed; deliberately
# has no `set -e` and never reads stdin. Every failure is fail-open: no record,
# no injection, no warning — the launch always proceeds.
#
# A session record is {v:1, provider, model, started}: ids and a timestamp only
# (never a path, prompt or key), written under a restrictive umask (file 600, dir 700).
# The record on disk is untrusted input: version and provider are validated
# before use, and the only consumer is a warning line.
#
# The -c lookup lists NAMES and compares MTIMES in the claude project dir; a
# transcript is never opened.
#
# The option-arity arrays (shmulcode_args_*_flags) come from dispatch/args.sh,
# which the caller sources first (hence SC2154 above); absent = all boolean.
#
# Outputs (globals): SHMULCODE_SESS_MODE (new|continue|resume), _TARGET,
# _EXPLICIT, _FORK, _NOINJECT (analyze); _ID, _PROVIDER, _MODEL, _FOUND (lookup).

shmulcode_session_uuid_re='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

# The record directory; rc 1 when neither XDG_STATE_HOME nor HOME is a usable
# absolute path. A relative XDG_STATE_HOME is ignored, as the XDG Base
# Directory spec requires (WR-03): otherwise records would land under
# whatever cwd the launch ran from and lookups elsewhere would miss them.
shmulcode_session_dir() {
	if [[ "${XDG_STATE_HOME:-}" == /* ]]; then
		printf '%s\n' "${XDG_STATE_HOME}/shmulcode/sessions"
	elif [[ "${HOME:-}" == /* ]]; then
		printf '%s\n' "${HOME}/.local/state/shmulcode/sessions"
	else
		return 1
	fi
}

# A fresh random uuid from the kernel; rc 1 on any failure.
shmulcode_session_new_id() {
	local u=""
	IFS= read -r u < /proc/sys/kernel/random/uuid 2>/dev/null || true
	[[ "$u" =~ $shmulcode_session_uuid_re ]] || return 1
	printf '%s\n' "$u"
}

# shmulcode_session_write <uuid> <provider> <model>   (always rc 0)
# Never replaces an existing record (WR-02): a caller-supplied --session-id
# that is already recorded keeps its original provider. The hard link is an
# atomic no-clobber publish (EEXIST when the record exists).
shmulcode_session_write() {
	local id="${1:-}" provider="${2:-}" model="${3:-}" d ts tmp
	[[ "$id" =~ $shmulcode_session_uuid_re ]] || return 0
	d="$(shmulcode_session_dir)" || return 0
	[[ ! -e "$d/$id.json" ]] || return 0
	ts="$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null)" || return 0
	tmp="$d/.$id.$$.tmp"
	(
		umask 077
		mkdir -p "$d" &&
			jq -n --arg p "$provider" --arg m "$model" --arg s "$ts" \
				'{v:1,provider:$p,model:(if $m=="" then null else $m end),started:$s}' > "$tmp" &&
			ln "$tmp" "$d/$id.json"
	) > /dev/null 2>&1 || true
	rm -f "$tmp" > /dev/null 2>&1 || true
	return 0
}

# shmulcode_session_read <uuid>: FOUND=1 plus PROVIDER/MODEL for a valid record.
shmulcode_session_read() {
	SHMULCODE_SESS_FOUND=0
	SHMULCODE_SESS_PROVIDER=""
	SHMULCODE_SESS_MODEL=""
	local id="${1:-}" d line p m
	[[ "$id" =~ $shmulcode_session_uuid_re ]] || return 0
	d="$(shmulcode_session_dir)" || return 0
	[[ -f "$d/$id.json" ]] || return 0
	line="$(jq -r 'select(.v == 1) | [(.provider // ""), (.model // "")] | @tsv' "$d/$id.json" 2> /dev/null)" || return 0
	p="${line%%$'\t'*}"
	m=""
	[[ "$line" == *$'\t'* ]] && m="${line#*$'\t'}"
	[[ "$p" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || return 0
	[[ "$m" != *[$'\r\n']* ]] || m=""
	SHMULCODE_SESS_FOUND=1
	SHMULCODE_SESS_PROVIDER="$p"
	SHMULCODE_SESS_MODEL="$m"
	return 0
}

# shmulcode_session_analyze "$@": classify the (shmulcode-flag-free) argv.
shmulcode_session_analyze() {
	SHMULCODE_SESS_MODE="new"
	SHMULCODE_SESS_TARGET=""
	SHMULCODE_SESS_EXPLICIT=""
	SHMULCODE_SESS_FORK=0
	SHMULCODE_SESS_NOINJECT=0
	local t v c rest
	while [[ $# -gt 0 ]]; do
		t="$1"
		shift
		# WR-01: commander accepts bundled and attached short flags. `-cp`
		# is `-c -p`; `-r<uuid>`, `-d<f>`, `-w<n>`, `-n<n>` carry the value
		# in the same token. Known shorts (claude --help): boolean c p v h,
		# required n, optional r d w. An unknown letter is a claude usage
		# error; never inject a session id next to it.
		if [[ "$t" == -[!-]* ]]; then
			c="${t:1:1}"
			rest="${t:2}"
			case "$c" in
			r | w | n | d)
				# Value in the same token; a bare flag is handled below.
				if [[ -n "$rest" ]]; then
					if [[ "$c" == r ]]; then
						SHMULCODE_SESS_MODE="resume"
						SHMULCODE_SESS_TARGET=""
						[[ "$rest" =~ $shmulcode_session_uuid_re ]] && SHMULCODE_SESS_TARGET="$rest"
					elif [[ "$c" == w ]]; then
						SHMULCODE_SESS_NOINJECT=1
					fi
					continue
				fi
				;;
			c | p | v | h)
				if [[ -n "$rest" ]]; then
					set -- "-$rest" "$@"
					t="-$c"
				fi
				;;
			*)
				SHMULCODE_SESS_NOINJECT=1
				continue
				;;
			esac
		fi
		case "$t" in
		--) return 0 ;;
		-c | --continue)
			SHMULCODE_SESS_MODE="continue"
			SHMULCODE_SESS_TARGET=""
			;;
		-r | --resume)
			SHMULCODE_SESS_MODE="resume"
			SHMULCODE_SESS_TARGET=""
			if [[ $# -ge 1 && "$1" != -* ]]; then
				v="$1"
				shift
				[[ "$v" =~ $shmulcode_session_uuid_re ]] && SHMULCODE_SESS_TARGET="$v"
			fi
			;;
		--resume=*)
			SHMULCODE_SESS_MODE="resume"
			SHMULCODE_SESS_TARGET=""
			v="${t#*=}"
			[[ "$v" =~ $shmulcode_session_uuid_re ]] && SHMULCODE_SESS_TARGET="$v"
			;;
		--fork-session) SHMULCODE_SESS_FORK=1 ;;
		--session-id | --session-id=*)
			if [[ "$t" == --session-id ]]; then
				v=""
				if [[ $# -ge 1 ]]; then
					v="$1"
					shift
				fi
			else
				v="${t#*=}"
			fi
			if [[ "$v" =~ $shmulcode_session_uuid_re ]]; then
				SHMULCODE_SESS_EXPLICIT="$v"
			else
				SHMULCODE_SESS_NOINJECT=1
			fi
			;;
		--from-pr | --from-pr=* | --teleport | --teleport=* | --cloud | --cloud=* \
			| --bg | --background | -w | --worktree | --worktree=* \
			| --remote-control | --remote-control=*)
			SHMULCODE_SESS_NOINJECT=1
			;;
		*) ;;
		esac
		# WR-01: skip option values by arity, with the inventory args.sh
		# already holds (sourced first by the dispatcher; when absent every
		# option counts as boolean), so `--append-system-prompt -c` is not a
		# continue. -r/--resume/--session-id consumed their value above.
		case "$t" in
		-r | --resume | --session-id) ;;
		*)
			if shmulcode_session_in "$t" ${shmulcode_args_value_flags[@]+"${shmulcode_args_value_flags[@]}"}; then
				if [[ $# -ge 1 && "$1" != "--" ]]; then shift; fi
			elif shmulcode_session_in "$t" ${shmulcode_args_optional_flags[@]+"${shmulcode_args_optional_flags[@]}"}; then
				if [[ $# -ge 1 && "$1" != -* ]]; then shift; fi
			elif shmulcode_session_in "$t" ${shmulcode_args_variadic_flags[@]+"${shmulcode_args_variadic_flags[@]}"}; then
				while [[ $# -ge 1 && "$1" != -* ]]; do shift; done
			fi
			;;
		esac
	done
	return 0
}

# True when $1 equals one of the remaining arguments.
shmulcode_session_in() {
	local n="$1" e
	shift
	for e in "$@"; do
		[[ "$e" == "$n" ]] && return 0
	done
	return 1
}

# The claude project-dir slug of a directory: every non-alphanumeric -> "-".
shmulcode_session_slug() {
	printf '%s\n' "${1//[^A-Za-z0-9]/-}"
}

# The newest uuid-named transcript in the cwd's claude project dir; names and
# mtimes only. rc 1 when unknown.
shmulcode_session_continue_id() {
	local cwd slug root dir f best="" base m n=0 cand
	cwd="$(pwd -P 2> /dev/null)" || return 1
	slug="$(shmulcode_session_slug "$cwd")"
	if [[ -n "${CLAUDE_CONFIG_DIR:-}" ]]; then
		root="$CLAUDE_CONFIG_DIR"
	elif [[ -n "${HOME:-}" ]]; then
		root="$HOME/.claude"
	else
		return 1
	fi
	dir=""
	if [[ ${#slug} -gt 200 ]]; then
		for cand in "$root/projects/${slug:0:200}-"*; do
			if [[ -d "$cand" ]]; then
				dir="$cand"
				n=$((n + 1))
			fi
		done
		[[ "$n" -eq 1 ]] || return 1
	else
		dir="$root/projects/$slug"
		[[ -d "$dir" ]] || return 1
	fi
	for f in "$dir"/*.jsonl; do
		[[ -f "$f" ]] || continue
		base="${f##*/}"
		m="${base%.jsonl}"
		[[ "$m" =~ $shmulcode_session_uuid_re ]] || continue
		if [[ -z "$best" ]] || [[ "$f" -nt "$best" ]]; then
			best="$f"
		fi
	done
	[[ -n "$best" ]] || return 1
	base="${best##*/}"
	printf '%s\n' "${base%.jsonl}"
}

# shmulcode_session_lookup: sets ID ("" = unknown), PROVIDER and MODEL from the
# analyzed MODE/TARGET. A found id without a valid record counts as anthropic.
shmulcode_session_lookup() {
	SHMULCODE_SESS_ID=""
	SHMULCODE_SESS_PROVIDER=""
	SHMULCODE_SESS_MODEL=""
	local id=""
	case "${SHMULCODE_SESS_MODE:-new}" in
	resume) id="${SHMULCODE_SESS_TARGET:-}" ;;
	continue) id="$(shmulcode_session_continue_id 2> /dev/null)" || id="" ;;
	*) ;;
	esac
	[[ -n "$id" ]] || return 0
	shmulcode_session_read "$id"
	SHMULCODE_SESS_ID="$id"
	if [[ "$SHMULCODE_SESS_FOUND" -ne 1 ]]; then
		SHMULCODE_SESS_PROVIDER=anthropic
		SHMULCODE_SESS_MODEL=""
	fi
	return 0
}

# shmulcode_session_warn <id> <session provider> <effective provider>
# One stderr line, never blocks; SHMULCODE_RESUME_GUARD=0 silences it.
shmulcode_session_warn() {
	[[ "${SHMULCODE_RESUME_GUARD:-1}" != 0 ]] || return 0
	[[ "$2" != "$3" ]] || return 0
	printf 'shmulcode: warning: session %s started on %s, resuming on %s — some providers reject foreign sessions (deepseek: HTTP 422)\n' \
		"${1:0:8}" "${2//[^A-Za-z0-9._-]/?}" "${3//[^A-Za-z0-9._-]/?}" >&2
	return 0
}
