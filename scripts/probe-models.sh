#!/usr/bin/env bash
# Live tier/catalog probe (D-12): one 1-token request per distinct (provider, id).
#
# Usage: scripts/probe-models.sh [--catalog FILE] [--keyfile id=path]...
#          [--provider id]... [--bearer] [--latency] [--base id=url]...
#
# Key files: --keyfile id=path, or env PROBE_KEYFILE_<ID> (id uppercased).
# PROBE_CURL overrides the curl binary (offline self-test with a stub).
# Catalog: --catalog FILE, else `nix eval --json .#lib.catalog` in the repo root.
#
# Output: ONLY lines `provider id status [seconds]` on stdout. A provider with
# no readable key prints `provider - nokey`. Never prints keys, bodies, headers.
#
# Status interpretation:
#   200      valid id
#   400/404  model rejected (D-14 tier swap allowed)
#   401/403  auth/platform mismatch (retry with --bearer, record, do NOT swap tiers)
#   429      quota (inconclusive)
#   5xx/000  inconclusive
#
# Standalone manual tool; never part of `nix flake check` (D-12).
set -euo pipefail
set +x
case ":${SHELLOPTS:-}:" in
*:xtrace:*)
	echo "probe-models: refusing to run under xtrace" >&2
	exit 2
	;;
esac

catalog=""
bearer=0
latency=0
providers=()
declare -A keyfiles=() bases=()

while [[ $# -gt 0 ]]; do
	case "$1" in
	--catalog) catalog="${2:?--catalog needs FILE}"; shift 2 ;;
	--keyfile) kv="${2:?--keyfile needs id=path}"; keyfiles["${kv%%=*}"]="${kv#*=}"; shift 2 ;;
	--provider) providers+=("${2:?--provider needs id}"); shift 2 ;;
	--base) kv="${2:?--base needs id=url}"; bases["${kv%%=*}"]="${kv#*=}"; shift 2 ;;
	--bearer) bearer=1; shift ;;
	--latency) latency=1; shift ;;
	-h | --help) sed -n '2,22p' "$0"; exit 0 ;;
	*) echo "probe-models: unknown argument: $1" >&2; exit 2 ;;
	esac
done

curl_bin="${PROBE_CURL:-curl}"
# WR-06: fail loudly instead of probing nothing.
command -v jq >/dev/null || { echo "probe-models: jq not found" >&2; exit 2; }
command -v "$curl_bin" >/dev/null || { echo "probe-models: curl not found: $curl_bin" >&2; exit 2; }

if [[ -z "$catalog" ]]; then
	repo="$(git rev-parse --show-toplevel)"
	tmpd="$(mktemp -d)"
	trap 'rm -rf "$tmpd"' EXIT
	catalog="$tmpd/catalog.json"
	(cd "$repo" && nix eval --json .#lib.catalog) >"$catalog" || {
		echo "probe-models: could not evaluate .#lib.catalog" >&2
		exit 2
	}
fi
[[ -r "$catalog" ]] || { echo "probe-models: catalog not readable: $catalog" >&2; exit 2; }
jq -e '.providers | type == "object"' "$catalog" >/dev/null 2>&1 || { echo "probe-models: malformed catalog: $catalog" >&2; exit 2; }

# read_key <file> <var> <var2>: same rules as usage_read_key in usage/common.sh
# (CR-01: never returns another provider's key from a shared file).
read_key() {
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

# cfg_esc: escape for a curl config double-quoted value.
cfg_esc() {
	local s="$1"
	s="${s//\\/\\\\}"
	s="${s//\"/\\\"}"
	printf '%s' "$s"
}

ids_out="$(jq -r '.providers | to_entries[] | select(.value.baseUrl != null) | .key' "$catalog")" || { echo "probe-models: could not list providers" >&2; exit 2; }
mapfile -t ids <<<"$ids_out"
[[ -n "$ids_out" ]] || { echo "probe-models: no probeable providers in catalog" >&2; exit 2; }
for p in "${providers[@]}"; do
	known=0
	for pid in "${ids[@]}"; do [[ "$p" == "$pid" ]] && known=1; done
	[[ $known -eq 1 ]] || { echo "probe-models: unknown --provider: $p (known: ${ids[*]})" >&2; exit 2; }
done

for pid in "${ids[@]}"; do
	if [[ ${#providers[@]} -gt 0 ]]; then
		match=0
		for p in "${providers[@]}"; do [[ "$p" == "$pid" ]] && match=1; done
		[[ $match -eq 1 ]] || continue
	fi

	base="$(jq -r --arg p "$pid" '.providers[$p].baseUrl' "$catalog")"
	[[ -n "${bases[$pid]:-}" ]] && base="${bases[$pid]}"
	authvar="$(jq -r --arg p "$pid" '.providers[$p].authVar // ""' "$catalog")"
	keyvar="$(jq -r --arg p "$pid" '.providers[$p].keyVar // ""' "$catalog")"

	upper="${pid^^}"
	envname="PROBE_KEYFILE_${upper//[^A-Z0-9]/_}"
	kfile="${keyfiles[$pid]:-${!envname:-}}"

	key=""
	if [[ -n "$kfile" ]]; then
		key="$(read_key "$kfile" "${keyvar:-$authvar}" "$authvar" 2>/dev/null)" || key=""
	fi
	if [[ -z "$key" ]]; then
		printf '%s - nokey\n' "$pid"
		continue
	fi

	if [[ $bearer -eq 1 || "$authvar" == "ANTHROPIC_AUTH_TOKEN" ]]; then
		header="Authorization: Bearer $key"
	else
		header="x-api-key: $key"
	fi

	# Tier ids and catalog ids; "[1m]" is a Claude Code client suffix, not an API id.
	models_out="$(jq -r --arg p "$pid" \
		'.providers[$p] | ([.tiers[]? | select(. != null)] + [.models[]?.id]) | map(sub("\\[1m\\]$"; "")) | unique | .[]' "$catalog")" || {
		echo "probe-models: could not list models for $pid" >&2
		exit 2
	}
	mapfile -t models <<<"$models_out"
	[[ -n "$models_out" ]] || { echo "probe-models: no models for $pid" >&2; exit 2; }

	for model in "${models[@]}"; do
		body="$(jq -nc --arg m "$model" '{model:$m,max_tokens:1,messages:[{role:"user",content:"hi"}]}')"
		wfmt='%{http_code}'
		[[ $latency -eq 1 ]] && wfmt='%{http_code} %{time_total}'
		out="$(
			printf 'url = "%s"\nheader = "content-type: application/json"\nheader = "anthropic-version: 2023-06-01"\nheader = "%s"\ndata = "%s"\n' \
				"$(cfg_esc "${base%/}/v1/messages")" "$(cfg_esc "$header")" "$(cfg_esc "$body")" |
				"$curl_bin" -K - -sS -o /dev/null -w "$wfmt" --max-time 30 2>/dev/null
		)" || out=""
		code="${out%% *}"
		if [[ ! "$code" =~ ^[0-9]{3}$ ]]; then
			code="000"
			out="000"
		fi
		if [[ $latency -eq 1 && "$out" == *" "* ]]; then
			printf '%s %s %s %s\n' "$pid" "$model" "$code" "${out#* }"
		else
			printf '%s %s %s\n' "$pid" "$model" "$code"
		fi
	done
done
