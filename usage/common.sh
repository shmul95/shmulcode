# usage/common.sh — shared by shmulcode-usage-refresh and shmulcode-statusline.
# Sourced (not executed); deliberately has no `set -e`.
#
# SECURITY: key files are read at runtime and only ever placed in a curl
# header; nothing here prints a key or writes one to the cache.

usage_cache_file() {
	if [[ -n "${SHMULCODE_USAGE_CACHE:-}" ]]; then
		printf '%s' "$SHMULCODE_USAGE_CACHE"
	else
		printf '%s/shmulcode-usage-%s.json' "${XDG_RUNTIME_DIR:-/tmp}" "$(id -u)"
	fi
}

# Expand the only runtime variable a baked path may carry.
usage_expand_path() {
	local p="$1" rd="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
	p="${p//\$\{XDG_RUNTIME_DIR\}/$rd}"
	p="${p//\$XDG_RUNTIME_DIR/$rd}"
	printf '%s' "$p"
}

# usage_read_key <file> <var> — the key from a key file. If the file has a
# `[export ]VAR=value` line (an env file), that value is used; otherwise the
# first non-blank, non-comment line is the raw key. Surrounding quotes are
# stripped. Never prints anything but the key itself.
usage_read_key() {
	local file="$1" var="$2" line="" first="" found=""
	[[ -r "$file" ]] || return 1
	while IFS= read -r line || [[ -n "$line" ]]; do
		[[ -z "${line//[[:space:]]/}" || "$line" == \#* ]] && continue
		[[ -z "$first" ]] && first="$line"
		if [[ "${line#export }" == "$var="* ]]; then
			found="${line#export }"
			found="${found#"$var"=}"
			break
		fi
	done <"$file"
	[[ -n "$found" ]] || found="$first"
	found="${found%\"}"
	found="${found#\"}"
	found="${found%\'}"
	found="${found#\'}"
	[[ -n "$found" ]] || return 1
	printf '%s' "$found"
}

usage_atomic_write() {
	local cache="$1" payload="$2" tmp
	tmp="$cache.tmp.$$"
	printf '%s\n' "$payload" >"$tmp" 2>/dev/null || return 1
	mv -f "$tmp" "$cache" 2>/dev/null || {
		rm -f "$tmp" 2>/dev/null
		return 1
	}
}
