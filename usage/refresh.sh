# shmulcode-usage-refresh — fetch per-provider usage into one cache file.
#
# Driven by the manifest the Home Manager module renders
# ($SHMULCODE_USAGE_MANIFEST): one entry per provider that declares a `usage`
# block, with its key file path. Designed for a 15-minute timer. Fail-open:
# a failure keeps the previous values, records the reason, and exits 0.
#
# Providers that are not configured (no key file) or that have no quota to
# report (e.g. a GLM key without a coding plan) are dropped from the cache so
# the status line never shows a permanent error for them.
set -uo pipefail

# shellcheck source=/dev/null
source "@COMMON@"

manifest="${SHMULCODE_USAGE_MANIFEST:-}"
if [[ -z "$manifest" || ! -r "$manifest" ]]; then
	echo "shmulcode-usage-refresh: SHMULCODE_USAGE_MANIFEST not set or unreadable" >&2
	exit 0
fi

curl_bin="${SHMULCODE_CURL:-curl}" # test seam: a stub fetcher
cache="$(usage_cache_file)"
mkdir -p "$(dirname "$cache")" 2>/dev/null || exit 0
exec 9>"$cache.lock" || exit 0
flock 9

old_cache() {
	# A valid but non-object cache ([] / "x" / 1) is treated as empty (WR-04).
	[[ -s "$cache" ]] && jq -c "if type == \"object\" then $USAGE_NORM_JQ else {} end" "$cache" 2>/dev/null || printf '{}'
}

drop_entry() {
	local new
	new="$(jq -c --arg p "$1" --arg l "$(usage_legacy_of "$1")" 'del(.[$p], .[$l])' <<<"$(old_cache)")" && usage_atomic_write "$cache" "$new"
}

record_error() {
	local provider="$1" msg="$2" meta="$3" new
	new="$(jq -c --arg p "$provider" --arg l "$(usage_legacy_of "$provider")" --arg e "$msg" --argjson m "$meta" '
		.[$p] = ((.[$p] // $m) + {error: $e}) | del(.[$l])' <<<"$(old_cache)")" && usage_atomic_write "$cache" "$new"
}

store() {
	local new
	new="$(jq -c --arg p "$1" --arg l "$(usage_legacy_of "$1")" --argjson e "$2" '.[$p] = $e | del(.[$l])' <<<"$(old_cache)")" && usage_atomic_write "$cache" "$new"
}

# --- kind handlers: each prints the normalised entry on success -----------

# DeepSeek: GET /user/balance, Bearer. Currencies selected by name, never by
# array index; amounts stay strings.
fetch_deepseek_balance() {
	local url="$1" key="$2" body
	# The key goes to curl on stdin (-K -), never on argv (CR-02).
	body="$(printf 'header = "Authorization: Bearer %s"\n' "$(cfg_esc "$key")" |
		"$curl_bin" -K - -fsS --max-time 10 "${hdr_args[@]}" "$url")" || return 10
	jq -e '(.balance_infos | type) == "array"' >/dev/null 2>&1 <<<"$body" || return 11
	jq -c '{usd: ([.balance_infos[]? | select(.currency == "USD") | .total_balance][0] // null),
	        cny: ([.balance_infos[]? | select(.currency == "CNY") | .total_balance][0] // null)}' <<<"$body"
}

# Z.ai / bigmodel coding-plan quota. UNDOCUMENTED monitor endpoint: the key is
# sent raw (no "Bearer"). {success:false} means no plan -> return 12 (drop).
# Team plans need `?type=2` plus organisation/project headers (usage.headers).
# Entries: TOKENS_LIMIT, or CREDIT_LIMIT on credit plans where `usage` is the
# TOTAL and `currentValue` the USED amount. Windows are told apart by `unit`
# (3 = 5h, 6 = weekly), falling back to position for entries without one.
fetch_glm_quota() {
	local url="$1" key="$2" body
	# The key goes to curl on stdin (-K -), never on argv (CR-02).
	body="$(printf 'header = "Authorization: %s"\n' "$(cfg_esc "$key")" |
		"$curl_bin" -K - -fsS --max-time 10 \
		-H 'Accept-Language: en-US,en' -H 'Content-Type: application/json' \
		"${hdr_args[@]}" "$url")" || return 10
	if jq -e '.success == false' >/dev/null 2>&1 <<<"$body"; then return 12; fi
	jq -ce '[.data.limits[]? | select(.type == "TOKENS_LIMIT" or .type == "CREDIT_LIMIT")] as $t
		| if ($t | length) == 0 then error("no quota entries") else
		  {windows: ([range(0; ($t | length)) as $i | $t[$i] as $e
		    | {name: (if $e.unit == 3 then "5h" elif $e.unit == 6 then "7d"
		              elif $i == 0 then "5h" elif $i == 1 then "7d" else null end),
		       pct: (if (($e.usage // 0) > 0) and ($e.currentValue != null)
		             then ($e.currentValue / $e.usage * 100) else ($e.percentage // null) end),
		       resets_at: (($e.nextResetTime // null) | if . then ./1000 | floor else null end)}]
		    | map(select(.name != null and .pct != null)) | unique_by(.name))} end' <<<"$body" 2>/dev/null || return 11
}

while IFS=$'\x1f' read -r name kind url color keyfile keyvar authvar headers; do
	[[ -n "$name" ]] || continue
	hdr_args=()
	while IFS= read -r h; do [[ -n "$h" ]] && hdr_args+=(-H "$h"); done < <(jq -r 'to_entries[] | "\(.key): \(.value)"' <<<"${headers:-{\}}")
	meta="$(jq -cn --arg k "$kind" --arg l "$name" --arg c "$color" \
		'{kind: (if $k == "deepseek-balance" then "balance" else "windows" end), label: $l, color: $c}')"
	key="$(usage_read_key "$(usage_expand_path "$keyfile")" "$keyvar" "$authvar")" || {
		drop_entry "$name"
		continue
	}
	now="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
	rc=0
	case "$kind" in
	deepseek-balance) data="$(fetch_deepseek_balance "$url" "$key")" || rc=$? ;;
	glm-quota) data="$(fetch_glm_quota "$url" "$key")" || rc=$? ;;
	*)
		echo "shmulcode-usage-refresh: unknown usage kind '$kind' for $name" >&2
		continue
		;;
	esac
	unset key
	case "$rc" in
	0) store "$name" "$(jq -c --argjson m "$meta" --arg now "$now" '$m + . + {fetched_at: $now, source: "refresh", error: null}' <<<"$data")" ;;
	12) drop_entry "$name" ;;
	11)
		echo "shmulcode-usage-refresh: $name: malformed response" >&2
		record_error "$name" "malformed response" "$meta"
		;;
	*)
		echo "shmulcode-usage-refresh: $name: fetch failed" >&2
		record_error "$name" "fetch failed" "$meta"
		;;
	esac
done < <(jq -r '.providers | to_entries[] | select(.value.usage != null)
	| [.key, .value.usage.kind, .value.usage.url, .value.usage.color,
	   (.value.keyFile // ""), (.value.keyVar // .value.authVar // "ANTHROPIC_API_KEY"), (.value.authVar // .value.keyVar // "ANTHROPIC_API_KEY"), ((.value.usage.headers // {}) | tojson)] | map(tostring) | join("\u001f")' "$manifest")

exit 0
