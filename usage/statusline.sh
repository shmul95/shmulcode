# shmulcode-statusline — usage bars under any Claude Code status line.
#
#   statusLine.command = shmulcode-statusline <existing statusline command...>
#
# 1. Reads the statusline stdin JSON, caches Claude's documented
#    `.rate_limits` (five_hour / seven_day) as the `anthropic` provider entry.
# 2. Feeds the SAME bytes to the wrapped command and returns its output and
#    exit status.
# 3. Appends a second line with one segment per cached provider: GSD-style
#    10-block bars for quota windows, a plain amount for balances. Cache-only,
#    never touches the network. SHMULCODE_STATUSLINE_USAGE=0 disables line 2.
#
# No `set -e`: a status line wrapper must never break the status line.
set -uo pipefail

# shellcheck source=/dev/null
source "@COMMON@"

input_file="$(mktemp)" || exit 0
trap 'rm -f "$input_file" "${out_file:-}"' EXIT
cat >"$input_file" || true

cache_claude() {
	local cache now cl old merged
	cache="$(usage_cache_file)"
	mkdir -p "$(dirname "$cache")" 2>/dev/null || return 0
	exec 8>"$cache.lock" 2>/dev/null || return 0
	flock -w 1 8 2>/dev/null || return 0

	# A valid but non-object cache is treated as empty (WR-04).
	old="$([[ -s "$cache" ]] && jq -c "if type == \"object\" then $USAGE_NORM_JQ else {} end" "$cache" 2>/dev/null)" || old=""
	[[ -n "$old" ]] || old="{}"

	# No rate_limits = no NEW reading, not "not a subscriber" (Phase 17 CR-01):
	# gateway sessions (ANTHROPIC_BASE_URL) and the first renders of a native
	# session omit it, and every launcher shares this cache. Deleting the
	# entry here would erase an "over" reading and send `--model auto` back to
	# an over-limit subscription. Keep the last good reading; its resets_at
	# (or the fetched_at age bound in dispatch/resolve.jq) ages it out.
	if ! jq -e '.rate_limits' "$input_file" >/dev/null 2>&1; then
		return 0
	fi

	now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	cl="$(jq -c --arg now "$now" '
		{kind: "windows", label: "anthropic", color: "217;119;87", source: "statusline",
		 windows: [
		   {name: "5h", pct: (.rate_limits.five_hour.used_percentage // null), resets_at: (.rate_limits.five_hour.resets_at // null)},
		   {name: "7d", pct: (.rate_limits.seven_day.used_percentage // null), resets_at: (.rate_limits.seven_day.resets_at // null)}
		 ] | map(select(.pct != null)),
		 fetched_at: $now, error: null}' "$input_file" 2>/dev/null)" || return 0
	[[ -n "$cl" ]] || return 0

	# A reading with no windows (e.g. `"rate_limits": {}`) carries no
	# information: write nothing (Phase 17 review iteration 2, WR-01).
	jq -e '.windows | length > 0' <<<"$cl" >/dev/null 2>&1 || return 0

	# Merge per window, never replace the entry (WR-01): each window may be
	# absent on its own, so a stored window the new reading does not report is
	# carried over. A carried window with no resets_at gets one synthesized
	# from the OLD fetched_at plus the window length (the resolver's age
	# bound, made explicit, because the entry's fetched_at is about to move).
	# A carried window whose resets_at has passed is dropped.
	merged="$(jq -c --argjson c "$cl" --argjson nowe "$(date -u +%s)" '
		def secs: {"5h": 18000, "7d": 604800};
		def ts: if type == "number" then . elif type == "string" then (try fromdateiso8601 catch null) else null end;
		(.anthropic // null) as $oe
		| (if ($oe | type) == "object" and ($oe.windows | type) == "array" then $oe.windows else [] end) as $ow
		| (if ($oe | type) == "object" then ($oe.fetched_at | ts) else null end) as $of
		| ($c.windows | map(.name)) as $seen
		| [ $ow[]
		    | select(type == "object" and (.name | type) == "string")
		    | select(.name as $n | $seen | index($n) | not)
		    | if .resets_at == null and $of != null and (secs[.name] // null) != null
		      then .resets_at = $of + secs[.name] else . end
		    | select((.resets_at | ts) as $r | $r == null or $r > $nowe) ] as $carry
		| .anthropic = ($c | .windows = ((.windows + $carry) | sort_by(.name as $n | ["5h", "7d"] | index($n) // 99)))
		| del(.claude)' <<<"$old")" || return 0
	[[ -n "$merged" ]] || return 0

	# Throttle: an unchanged merged entry (fetched_at excluded) writes nothing.
	[[ "$(jq -c '.anthropic | del(.fetched_at)' <<<"$merged")" == "$(jq -c '.anthropic // null | if type == "object" then del(.fetched_at) else . end' <<<"$old")" ]] && return 0
	usage_atomic_write "$cache" "$merged"
}

# Same look and thresholds as the GSD context meter.
# shellcheck disable=SC2016
render_jq='
	def mark($p): if ($p.error // "") != "" then "!"
		elif (($p.fetched_at // "") != "" and ($now - ($p.fetched_at | fromdateiso8601)) > 2700) then "~" else "" end;
	def col($rgb; $t): "\u001b[38;2;\($rgb)m\($t)\u001b[0m";
	def bar($p):
		([($p | floor), 0] | max | [., 100] | min) as $u
		| ($u / 10 | floor) as $f
		| (if $u < 50 then "32" elif $u < 65 then "33" elif $u < 80 then "38;5;208" else "31" end) as $c
		| "\u001b[\($c)m" + ([range($f)] | map("█") | join("")) + ([range(10 - $f)] | map("░") | join("")) + " \($u)%\u001b[0m";
	def seg($p):
		if $p.kind == "windows" and (($p.windows // []) | length) > 0
		then col($p.color; $p.label + mark($p)) + ([$p.windows[] | " " + .name + " " + bar(.pct)] | join(""))
		elif $p.kind == "balance" and (($p.cny // "") != "")
		then col($p.color; $p.label + " " + mark($p) + "\($p.cny)元")
		elif $p.kind == "balance" and (($p.usd // "") != "") and (($p.usd | tonumber? // 0) > 0)
		then col($p.color; $p.label + " " + mark($p) + "≈\((($p.usd | tonumber) * ($rate | tonumber) * 100 | round) / 100)元")
		elif ($p.error // "") != "" then col($p.color // "150;150;150"; ($p.label // "?") + " !")
		else empty end;
	[ to_entries | sort_by(.key)[] | seg(.value + {label: .key}) ] | join("  ")'

usage_line() {
	local cache
	cache="$(usage_cache_file)"
	[[ -s "$cache" ]] || return 0
	jq -c "$USAGE_NORM_JQ" "$cache" 2>/dev/null \
		| jq -r --argjson now "$(date +%s)" --arg rate "${SHMULCODE_CNY_PER_USD:-7.1}" "$render_jq" 2>/dev/null || true
}

# SHMULCODE_STATUSLINE_NOCACHE=1 (test seam): render only, never write the cache.
[[ "${SHMULCODE_STATUSLINE_NOCACHE:-0}" == "1" ]] || cache_claude

if (($#)); then
	out_file="$(mktemp)" || { "$@" <"$input_file"; exit $?; }
	"$@" <"$input_file" >"$out_file"
	rc=$?
	cat "$out_file"
	seg=""
	[[ "${SHMULCODE_STATUSLINE_USAGE:-1}" == "0" ]] || seg="$(usage_line)"
	if [[ -n "$seg" ]]; then
		# Avoid a blank row when the wrapped command already ended in a newline.
		if [[ -s "$out_file" && "$(tail -c1 "$out_file" | od -An -c | tr -d ' ')" == '\n' ]]; then :; else printf '\n'; fi
		printf '%s' "$seg"
	fi
	exit "$rc"
fi
exit 0
