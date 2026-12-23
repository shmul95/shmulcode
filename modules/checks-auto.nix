# Phase 17: auto-choice proof. Runs the fixture table (tests/auto-cases.nix)
# through the REAL dispatch/resolve.jq with the dispatcher's invocation
# (request.auto forwarded), enforces purity / one-line / no-path invariants,
# proves the fixture loop is not vacuous with nine mutated copies of the
# resolver, and exercises dispatch/auto-inputs.sh at process level.
# Negative assertions are fatal (CR-03). Fixtures, not the live cache, are
# the proof.
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      reg = import ../lib/providers.nix { inherit lib; };
      resolverCases = import ../tests/resolver-cases.nix;
      cases = import ../tests/auto-cases.nix;

      registries = {
        real = reg;
        synth = resolverCases.syntheticRegistry;
        synth-notier = resolverCases.syntheticRegistry // {
          gamma = resolverCases.syntheticRegistry.alpha // {
            command = "gammacode";
            globs = [ ];
            catalog = [ ];
            models = { default = null; opus = null; sonnet = null; haiku = null; subagent = null; };
          };
        };
      };

      mkTable = t:
        let
          data = import ../lib/provider-table.nix ({ inherit lib; registry = registries.${t.registry}; }
            // lib.optionalAttrs ((t.auto or null) != null) { auto = t.auto; });
        in
        if t.dropAuto or false then builtins.removeAttrs data [ "auto" ] else data;

      tableFiles = lib.mapAttrs (n: t: pkgs.writeText "auto-table-${n}.json" (builtins.toJSON (mkTable t))) cases.tables;
      tablesFile = pkgs.writeText "auto-tables.json" (builtins.toJSON (lib.mapAttrs (_: f: toString f) tableFiles));
      casesFile = pkgs.writeText "auto-cases.json" (builtins.toJSON cases.cases);
      usagePkgs = import ../lib/usage-package.nix { inherit pkgs; };
    in
    {
      checks.auto-choice = pkgs.runCommand "shmulcode-auto-choice"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.bash pkgs.gnugrep pkgs.gnused pkgs.shellcheck pkgs.diffutils ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }
          pass() { echo "ok - $*"; }
          RESOLVE=${../dispatch/resolve.jq}
          HELPER=${../dispatch/auto-inputs.sh}
          COMMON=${../usage/common.sh}
          TABLES=${tablesFile}
          CASES=${casesFile}
          REAL=$(jq -r '.real' "$TABLES")

          # ---- static / purity asserts (D-23) ----
          if grep -v '^[[:space:]]*#' "$RESOLVE" | grep -nqE '\b(input|inputs|input_filename|input_line_number|\$ENV|debug|system|env|exec)\b'; then
            fail "resolve.jq must stay pure (no input/env/debug/system/exec)"
          fi
          if grep -v '^[[:space:]]*#' "$RESOLVE" | grep -nqE '(^|[^.$A-Za-z_])now\b'; then
            fail "resolve.jq must not use the jq now builtin"
          fi
          if grep -qE '^#!|^[[:space:]]*set -[eu]' "$HELPER"; then
            fail "auto-inputs.sh must be a sourced fail-open helper (no shebang, no set -e/-u)"
          fi
          sed "s|@COMMON@|$COMMON|" "$HELPER" > helper-sc.sh
          shellcheck -s bash -e SC1091 helper-sc.sh || fail "shellcheck auto-inputs.sh"
          jq -e '.version == 2 and .auto.chain == ["anthropic","zai","deepseek"] and .auto.thresholds == {"5h":90,"7d":95}' "$REAL" \
            || fail "flake default table lacks the default auto block"
          for tf in $(jq -r 'to_entries[].value' "$TABLES"); do
            if grep -qE 'keyVar|authVar|API_KEY|keyFile|agenix|sops|/run/|SYN-CANARY|ALPHA_KEY|BETA_KEY' "$tf"; then
              fail "rendered table leaks credential material: $tf"
            fi
          done
          pass "auto-choice: purity + public-data asserts"

          # ---- fixture loop (request.auto forwarded, Pitfall 3) ----
          NCASES=0
          run_auto_cases() { # $1 = resolver file; returns non-zero on first mismatch
            local rf="$1" c name table tf rq rec n=0
            while IFS= read -r c; do
              name=$(jq -r '.name' <<<"$c")
              table=$(jq -r '.table' <<<"$c")
              tf=$(jq -r --arg t "$table" '.[$t]' "$TABLES")
              rq=$(jq -c '{model: (.request.model // null), provider: (.request.provider // null)} + (if (.request | has("auto")) then {auto: .request.auto} else {} end)' <<<"$c")
              rec=$(jq -n -c -f "$rf" --slurpfile table "$tf" --argjson request "$rq" 2>/dev/null) \
                || { echo "FAIL: $name: jq crashed" >&2; return 1; }
              jq -en --argjson rec "$rec" --argjson c "$c" '
                ([$rec.message, $rec.warning, $rec.reason] | map(select(. != null) | test("[\r\n]")) | any | not)
                and (($rec.reason // "auto: ") | (startswith("auto: ") and (test("/") | not)))
                and (if ($rec.warning // null) != null and $c.request.model == "auto"
                     then $rec.warning | startswith("shmulcode: auto: ") else true end)
              ' >/dev/null || { echo "FAIL: $name: invariant violated: $rec" >&2; return 1; }
              jq -en --argjson rec "$rec" --argjson want "$(jq -c '.expect' <<<"$c")" '
                if $want.ok == true
                then $rec == $want.record
                else ($rec.ok == false) and ($rec.code == $want.code)
                     and ([$want.message_contains[] | select(($rec.message // "") | contains(.))]
                          | length == ($want.message_contains | length))
                end
              ' >/dev/null || { echo "FAIL: $name: got $rec" >&2; return 1; }
              n=$((n + 1))
            done < <(jq -c '.[]' "$CASES")
            NCASES=$n
            return 0
          }
          run_auto_cases "$RESOLVE" || fail "auto fixtures"
          [ "$NCASES" -ge 60 ] || fail "need 60+ auto fixtures (have $NCASES)"
          pass "auto fixtures: $NCASES cases"

          # ---- mutation controls (Pitfall 6): each mutant must be caught ----
          mutate() { # $1 label, $2 from, $3 to
            local content mfile="mut-$1.jq"
            grep -qF -- "$2" "$RESOLVE" || fail "mutant $1: target literal not found in resolve.jq"
            content=$(cat "$RESOLVE")
            printf '%s\n' "''${content//"$2"/"$3"}" > "$mfile"
            ! cmp -s "$RESOLVE" "$mfile" || fail "mutant $1: copy identical to original"
            if run_auto_cases "$mfile" >/dev/null 2>&1; then fail "mutant $1 survived"; fi
          }
          mutate M1 '$eff >= $t' '$eff > $t'
          mutate M2 '$r <= $at' '$r < $at'
          mutate M3 'all(. <= 0)' 'all(. < 0)'
          mutate M4 '$conf != null and ($conf | index($id)) == null' 'false and ($conf | index($id)) == null'
          mutate M5 'index(true)' 'rindex(true)'
          mutate M6 'if $r != null and $at != null and $r <= $at then 0 else $p end' '$p'
          mutate M7 '(isnan | not) and (isinfinite | not)' 'true'
          mutate M8 '($at - $f) > windowSecs' '($at - $f) >= windowSecs'
          mutate M9 'if $r == null and $f != null' 'if false and $f != null'
          pass "auto-choice: pure fixtures (9 mutants killed)"

          # ---- helper process cases (D-23) ----
          H="$PWD/helper.sh"
          sed "s|@COMMON@|$COMMON|" "$HELPER" > "$H"
          W="$PWD/auto-h"; mkdir -p "$W"
          HERR="$W/err"; HLOG="$W/log"; : > "$HLOG"
          h() { # $1 cache path, rest = id=path pairs; sets HJ
            local o
            o=$(SHMULCODE_USAGE_CACHE="$1" bash -c '. "$0"; shmulcode_auto_inputs "$@"; echo "rc=$?"' "$H" "''${@:2}" 2>"$HERR") \
              || fail "helper crashed"
            [ ! -s "$HERR" ] || fail "helper wrote to stderr"
            cat "$HERR" >> "$HLOG"; printf '%s\n' "$o" >> "$HLOG"
            [ "$(tail -n1 <<<"$o")" = "rc=0" ] || fail "helper must return 0"
            [ "$(wc -l <<<"$o")" -eq 2 ] || fail "helper must print exactly one JSON line"
            HJ=$(head -n1 <<<"$o")
          }
          # 1 missing cache
          h "$W/nonexistent"
          jq -e '.usage == {} and .configured == ["anthropic"] and (.now | type == "number")' <<<"$HJ" >/dev/null || fail "missing cache: $HJ"
          # 2-5 garbage caches
          : > "$W/empty"; printf '{"a":1} {' > "$W/torn"; printf '[1,2]' > "$W/arr"; printf '"x"' > "$W/str"; printf '{"a":1}{"b":2}' > "$W/concat"
          for f in empty torn arr str concat; do
            h "$W/$f"
            jq -e '.usage == {}' <<<"$HJ" >/dev/null || fail "garbage cache $f: $HJ"
          done
          # 6 unreadable cache
          if [ "$(id -u)" -eq 0 ]; then echo "skip: root (unreadable cache)"; else
            printf '{"a":1}' > "$W/noperm"; chmod 000 "$W/noperm"
            h "$W/noperm"
            jq -e '.usage == {}' <<<"$HJ" >/dev/null || fail "unreadable cache: $HJ"
          fi
          # 7 legacy keys
          printf '%s' '{"claude":{"kind":"windows","windows":[{"name":"7d","pct":97,"resets_at":null}]},"zcode":{"kind":"balance","usd":"1.00","cny":null}}' > "$W/legacy"
          printf 'SHMULCODE-CANARY-KEY\n' > "$W/k1"
          h "$W/legacy" "zai=$W/k1"
          LEGACY_J="$HJ"
          jq -e '.usage.anthropic.kind == "windows" and .usage.zai.kind == "balance" and (.usage | has("claude") | not)' <<<"$HJ" >/dev/null \
            || fail "legacy aliasing: $HJ"
          # 8 configured set
          printf 'x\n' > "$W/k2"; chmod 000 "$W/k2"
          if [ "$(id -u)" -eq 0 ]; then echo "skip: root (configured set)"; else
            h "$W/nonexistent" "zai=$W/k1" "deepseek=$W/k2" "xiaomi=$W/k3" junk =x y=
            jq -e '.configured == ["anthropic","zai"]' <<<"$HJ" >/dev/null || fail "configured set: $HJ"
          fi
          # 8b WR-02: an empty readable key file is not a credential (-s)
          : > "$W/k4"
          h "$W/nonexistent" "zai=$W/k1" "deepseek=$W/k4"
          jq -e '.configured == ["anthropic","zai"]' <<<"$HJ" >/dev/null || fail "empty key file counted as configured: $HJ"
          h "$W/nonexistent"
          jq -e '.configured[0] == "anthropic"' <<<"$HJ" >/dev/null || fail "anthropic must be first with zero args"
          # 9 expansion
          mkdir -p "$W/run"; printf 'k\n' > "$W/run/zkey"
          XDG_RUNTIME_DIR="$W/run" h "$W/nonexistent" 'zai=$'"{XDG_RUNTIME_DIR}/zkey"
          jq -e '.configured | index("zai") != null' <<<"$HJ" >/dev/null || fail "XDG expansion: $HJ"
          # 10 D-21 path agreement
          lit='$'"{XDG_RUNTIME_DIR}/shmulcode-usage-$(id -u).json"
          p1=$(env -u XDG_RUNTIME_DIR -u SHMULCODE_USAGE_CACHE bash -c '. "$1"; usage_cache_file' _ "$COMMON")
          p2=$(env -u XDG_RUNTIME_DIR bash -c '. "$1"; usage_expand_path "$2"' _ "$COMMON" "$lit")
          [ "$p1" = "$p2" ] || fail "cache path disagrees with usage_expand_path: $p1 vs $p2"
          case "$p1" in /run/user/*) ;; *) fail "fallback must be /run/user/<uid>: $p1" ;; esac
          case "$p1" in /tmp*) fail "fallback must not be /tmp: $p1" ;; esac
          # 11 key canary
          if grep -q SHMULCODE-CANARY-KEY "$HLOG"; then fail "helper printed a key"; fi
          # 12 end-to-end through the resolver
          rq=$(jq -c --argjson a "$LEGACY_J" '{model:"auto",provider:null,auto:$a}' <<<'{}')
          rec=$(jq -n -c -f "$RESOLVE" --slurpfile table "$REAL" --argjson request "$rq")
          jq -e '.ok == true and .auto == true and .provider == "zai" and (.reason | startswith("auto: anthropic over (7d 97% >= 95%); zai ok"))' <<<"$rec" >/dev/null \
            || fail "helper -> resolver end to end: $rec"
          # 13 CR-01: a status line render without rate_limits (gateway session,
          # first native render) must keep the anthropic "over" reading
          printf '%s' '{"anthropic":{"kind":"windows","label":"anthropic","color":"1;2;3","source":"statusline","windows":[{"name":"7d","pct":97,"resets_at":4102444800}],"fetched_at":"2026-12-23T00:00:00Z","error":null}}' > "$W/sl-cache"
          cp "$W/sl-cache" "$W/sl-before"
          echo '{}' | SHMULCODE_USAGE_CACHE="$W/sl-cache" ${usagePkgs.statusline}/bin/shmulcode-statusline > /dev/null
          cmp -s "$W/sl-before" "$W/sl-cache" || fail "statusline without rate_limits rewrote the anthropic entry"
          h "$W/sl-cache" "zai=$W/k1"
          rq=$(jq -c --argjson a "$HJ" '{model:"auto",provider:null,auto:$a}' <<<'{}')
          rec=$(jq -n -c -f "$RESOLVE" --slurpfile table "$REAL" --argjson request "$rq")
          jq -e '.ok == true and .provider == "zai" and (.reason | startswith("auto: anthropic over (7d 97% >= 95%)"))' <<<"$rec" >/dev/null \
            || fail "statusline {} erased the anthropic over reading: $rec"
          # 13b review iteration 2 WR-01: a PARTIAL rate_limits must not erase
          # the window it does not report; an empty one must not write at all
          echo '{"rate_limits":{}}' | SHMULCODE_USAGE_CACHE="$W/sl-cache" ${usagePkgs.statusline}/bin/shmulcode-statusline > /dev/null
          cmp -s "$W/sl-before" "$W/sl-cache" || fail "statusline rate_limits {} rewrote the cache"
          echo '{"rate_limits":{"five_hour":{"used_percentage":10,"resets_at":4102444800}}}' \
            | SHMULCODE_USAGE_CACHE="$W/sl-cache" ${usagePkgs.statusline}/bin/shmulcode-statusline > /dev/null
          jq -e '.anthropic.windows == [{"name":"5h","pct":10,"resets_at":4102444800},{"name":"7d","pct":97,"resets_at":4102444800}]' "$W/sl-cache" >/dev/null \
            || fail "partial rate_limits did not merge per window: $(jq -c '.anthropic.windows' "$W/sl-cache")"
          h "$W/sl-cache" "zai=$W/k1"
          rq=$(jq -c --argjson a "$HJ" '{model:"auto",provider:null,auto:$a}' <<<'{}')
          rec=$(jq -n -c -f "$RESOLVE" --slurpfile table "$REAL" --argjson request "$rq")
          jq -e '.ok == true and .provider == "zai" and (.reason | startswith("auto: anthropic over (7d 97% >= 95%)"))' <<<"$rec" >/dev/null \
            || fail "partial rate_limits erased the anthropic 7d over reading: $rec"
          pass "auto-choice: helper process cases"

          echo "ok - auto-choice: $NCASES fixtures, 9 mutants killed, helper cases"
          touch "$out"
        '';
    };
}
