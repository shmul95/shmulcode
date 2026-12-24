# dispatch/auto-inputs.sh — sourced helper: gathers the inputs `--model auto`
# needs (Phase 17). Sourced like usage/common.sh (@COMMON@ is substituted with
# the store path of usage/common.sh at package/test time); deliberately has no
# `set -e`: it must never fail, whatever the cache looks like (AUTO-03).
#
#   shmulcode_auto_inputs [id=path ...]
#     prints ONE line of JSON on stdout:
#       {"usage": <normalized cache object>, "now": <epoch seconds|null>,
#        "configured": ["anthropic", <id with a readable credential path>...]}
#     always returns 0, writes nothing to stderr.
#
# SECURITY: a credential path is only TESTED (`-f`, `-r`, `-s`) after
# usage_expand_path; the file is never opened, parsed or printed here. Keys stay
# exclusively in mk-launcher.nix. The cache is read without a lock (writers use
# atomic rename). anthropic is subscription-only and always configured (D-05).
# shellcheck source=/dev/null
. "@COMMON@"

shmulcode_auto_inputs() {
	local cache="" usage="" now="" pair="" id="" path="" p=""
	local -a conf=(anthropic)
	cache="$(usage_cache_file 2>/dev/null)" || cache=""
	if [[ -n "$cache" ]]; then
		# --slurp + length==1 + object: empty file, torn JSON, concatenated
		# values, `[]`, scalars all collapse to {} (never `|| echo '{}'`: a
		# missing file with --slurp prints {} AND exits non-zero).
		usage="$({ jq -c --slurp "if length == 1 and (.[0] | type) == \"object\" then (.[0] | ${USAGE_NORM_JQ}) else {} end" <"$cache"; } 2>/dev/null)" || usage=""
	fi
	jq -e 'type == "object"' >/dev/null 2>&1 <<<"$usage" || usage='{}'
	now="$(date +%s 2>/dev/null)" || now=""
	case "$now" in '' | *[!0-9]*) now=null ;; esac
	for pair in "$@"; do
		[[ "$pair" == ?*=?* ]] || continue
		id="${pair%%=*}"
		path="${pair#*=}"
		p="$(usage_expand_path "$path" 2>/dev/null)" || continue
		# -s (WR-02): a zero-byte file cannot hold a key; still never opened.
		if [[ -f "$p" && -r "$p" && -s "$p" ]]; then conf+=("$id"); fi
	done
	jq -cn --argjson usage "$usage" --argjson now "$now" \
		'{usage: $usage, now: $now, configured: $ARGS.positional}' --args "${conf[@]}" 2>/dev/null \
		|| printf '%s\n' '{"usage":{},"now":null,"configured":null}'
	return 0
}
