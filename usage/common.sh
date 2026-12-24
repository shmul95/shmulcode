# usage/common.sh — shared by shmulcode-usage-refresh and shmulcode-statusline.
# Sourced (not executed); deliberately has no `set -e`.
#
# SECURITY: key files are read at runtime and only ever placed in a curl
# header; nothing here prints a key or writes one to the cache.

usage_cache_file() {
	if [[ -n "${SHMULCODE_USAGE_CACHE:-}" ]]; then
		printf '%s' "$SHMULCODE_USAGE_CACHE"
	else
		printf '%s/shmulcode-usage-%s.json' "${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" "$(id -u)"
	fi
}

# Expand the only runtime variable a baked path may carry.
usage_expand_path() {
	local p="$1" rd="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
	p="${p//\$\{XDG_RUNTIME_DIR\}/$rd}"
	p="${p//\$XDG_RUNTIME_DIR/$rd}"
	printf '%s' "$p"
}

# usage_read_key <file> <var> [<var2>] — the key from a key file (D-04).
# Lookup, never guessing across providers (CR-01):
#   1. a `[export ]<var>=value` line wins (empty value = error, no fallback);
#   2. else a `<var2>=` line, ONLY when it is the file's sole credential
#      assignment (a single-provider legacy env file);
#   3. else the sole non-comment line, ONLY when it is not a `NAME=` line
#      (a raw-key file).
# A shared file without <var> therefore yields nothing: another provider's
# key is never returned. Surrounding quotes are stripped. Never prints
# anything but the key itself.
usage_read_key() {
	local file="$1" var="$2" var2="${3:-}" line="" t="" n="" first="" found="" found2=""
	local hit=0 hit2=0 lines=0 creds=0
	[[ -r "$file" ]] || return 1
	while IFS= read -r line || [[ -n "$line" ]]; do
		[[ -z "${line//[[:space:]]/}" || "$line" == \#* ]] && continue
		lines=$((lines + 1))
		[[ -z "$first" ]] && first="$line"
		t="${line#export }"
		if [[ "$t" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
			n="${t%%=*}"
			case "$n" in *_KEY | *_TOKEN | *_SECRET) creds=$((creds + 1)) ;; esac
			if [[ "$n" == "$var" ]]; then
				found="${t#"$var"=}"
				hit=1
				break
			fi
			if [[ -n "$var2" && "$n" == "$var2" && $hit2 -eq 0 ]]; then
				found2="${t#"$var2"=}"
				hit2=1
			fi
		fi
	done <"$file"
	if [[ $hit -eq 0 ]]; then
		if [[ $hit2 -eq 1 && $creds -eq 1 ]]; then
			found="$found2"
		elif [[ $lines -eq 1 && ! "${first#export }" =~ ^[A-Za-z_][A-Za-z0-9_]*= ]]; then
			found="$first"
		else
			return 1
		fi
	fi
	found="${found%\"}"
	found="${found#\"}"
	found="${found%\'}"
	found="${found#\'}"
	[[ -n "$found" ]] || return 1
	printf '%s' "$found"
}

# cfg_esc: escape for a curl config (-K) double-quoted value. Keys are passed
# to curl through a config on stdin so they never appear on argv (CR-02).
cfg_esc() {
	local s="$1"
	s="${s//\\/\\\\}"
	s="${s//\"/\\\"}"
	printf '%s' "$s"
}

# D-15: the cache is keyed by provider id. Legacy keys are aliased on read:
# renamed only when the new key is absent, dropped when both exist.
# shellcheck disable=SC2016
USAGE_NORM_JQ='def legacy: {claude:"anthropic", zcode:"zai", deepcode:"deepseek", mimocode:"xiaomi"}; . as $o | reduce (keys[]) as $k ({}; if (legacy[$k] // null) == null then .[$k] = $o[$k] elif ($o | has(legacy[$k])) then . else .[legacy[$k]] = $o[$k] end)'

# id -> legacy twin (empty when none), for writers deleting the old key.
usage_legacy_of() {
	case "$1" in
	anthropic) printf 'claude' ;;
	zai) printf 'zcode' ;;
	deepseek) printf 'deepcode' ;;
	xiaomi) printf 'mimocode' ;;
	*) printf '' ;;
	esac
}

usage_atomic_write() {
	local cache="$1" payload="$2" tmp
	[[ -n "$payload" ]] || return 1 # never replace the cache with nothing (WR-04)
	tmp="$cache.tmp.$$"
	printf '%s\n' "$payload" >"$tmp" 2>/dev/null || return 1
	mv -f "$tmp" "$cache" 2>/dev/null || {
		rm -f "$tmp" 2>/dev/null
		return 1
	}
}
