# Phase 18: process-level proof of the machine interface (`shmulcode models`
# and `shmulcode resolve`). Runs the BUILT binary under a scrubbed environment
# with a temp HOME/XDG, so the CLI is proven to relay the one resolver
# (dispatch/resolve.jq) with the frozen exit codes, and to never leak, never
# exec. Fixtures are data (tests/); nothing reads the live cache or secrets.
# Negative assertions are fatal; non-vacuity is proven with mutant wrappers.
{ ... }:
{
  perSystem = { pkgs, lib, config, ... }:
    let
      reg = import ../lib/providers.nix { inherit lib; };
      cases = import ../tests/resolver-cases.nix;
      mi = import ../tests/machine-interface-cases.nix;

      tableData = import ../lib/provider-table.nix { inherit lib; registry = reg; };
      tableFile = pkgs.writeText "mi-provider-table.json" (builtins.toJSON tableData);

      synthData = import ../lib/provider-table.nix { inherit lib; registry = cases.syntheticRegistry; };
      synthAdmin = import ../lib/mk-admin.nix {
        inherit pkgs;
        providerTable = synthData;
        credentials = { alpha = null; beta = null; };
      };

      # Listing-builder edge cases on an override table (D-09, D-26): a tier id
      # outside the catalog and a subagent slot. Registry model values are strings.
      overrideReg = reg // {
        zai = reg.zai // {
          models = reg.zai.models // {
            opus = mi.overrideSpec.zaiOpus;
            subagent = mi.overrideSpec.zaiSubagent;
          };
        };
      };
      overrideListing = import ../lib/models-listing.nix { inherit lib; }
        (import ../lib/provider-table.nix { inherit lib; registry = overrideReg; });
      overrideFile = pkgs.writeText "mi-override-listing.json" (builtins.toJSON overrideListing);

      casesFile = pkgs.writeText "mi-resolver-cases.json" (builtins.toJSON cases.resolve);
      miFile = pkgs.writeText "mi-cases.json" (builtins.toJSON mi);
    in
    {
      checks.machine-interface = pkgs.runCommand "shmulcode-machine-interface"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.bash pkgs.gnugrep pkgs.gnused pkgs.diffutils ]; }
        ''
          set -euo pipefail
          fail() { echo "FAIL: $*" >&2; exit 1; }
          pass() { echo "ok - $*"; }

          S=${config.packages.shmulcode}/bin/shmulcode
          SS=${synthAdmin}/bin/shmulcode
          TABLE=${tableFile}
          CASES=${casesFile}
          MI=${miFile}
          OVERRIDE=${overrideFile}
          RESOLVE=${../dispatch/resolve.jq}

          work="$TMPDIR/mi"
          STUB="$TMPDIR/stubbin"
          mkdir -p "$work/xdg" "$work/run" "$STUB" "$work/mut"
          LEAKVAL="SHMULCODE-MI-LEAK-VALUE-7f3a"

          # Never-exec stubs: first on PATH for EVERY run in this check.
          for n in claude zcode deepcode mimocode grokcode alphacode betacode; do
            printf '#!%s\ntouch "%s/EXEC-%s"\n' "${pkgs.bash}/bin/bash" "$work" "$n" > "$STUB/$n"
            chmod +x "$STUB/$n"
          done

          XENV=()
          run_with() { # $1 binary, $2 stdout file, $3 stderr file, rest = args
            local bin="$1" o="$2" e="$3"
            shift 3
            env -i HOME="$work" XDG_CONFIG_HOME="$work/xdg" XDG_RUNTIME_DIR="$work/run" \
              SHMULCODE_USAGE_CACHE="$work/cache.json" PATH="$STUB:${pkgs.coreutils}/bin" \
              ''${XENV[@]+"''${XENV[@]}"} "$bin" "$@" >"$o" 2>"$e" </dev/null
          }
          run() { # sets rc; stdout -> $work/o, stderr -> $work/e
            rc=0
            run_with "$S" "$work/o" "$work/e" "$@" || rc=$?
          }
          cred() { # create a canary key file per command name
            local c
            for c in "$@"; do
              mkdir -p "$work/xdg/$c"
              printf 'export CANARY_VALUE=%s-%s\n' "$LEAKVAL" "$c" > "$work/xdg/$c/env"
              chmod 600 "$work/xdg/$c/env"
            done
          }
          uncred() { local c; for c in "$@"; do rm -f "$work/xdg/$c/env"; done; }
          one_line() { # $1 file: exactly one stderr line
            [ "$(wc -l <"$1")" -eq 1 ] && [ "$(wc -c <"$1")" -gt 1 ]
          }

          # ---- 1. models (IFACE-01) ----
          run models --json
          [ "$rc" -eq 0 ] || fail "models --json with no credentials must exit 0 (got $rc)"
          [ ! -s "$work/e" ] || fail "models --json wrote to stderr"
          cp "$work/o" "$work/models1.json"
          run models --json
          cmp -s "$work/o" "$work/models1.json" || fail "models --json not deterministic"
          [ "$(wc -l <"$work/models1.json")" -eq 1 ] || fail "models --json must be one line"
          jq -e --slurpfile t "$TABLE" '
            .v == 1
            and ([.providers[].id] == ($t[0].providers | keys))
            and (.providers[] | select(.id == "zai")
                 | .default == "glm-5.4"
                   and .tiers.opus == "glm-5.4" and .tiers.sonnet == "glm-5.3-flash" and .tiers.haiku == "glm-4.5-air"
                   and .globs == ["glm-*"])
            and (.providers[] | select(.id == "deepseek")
                 | .default == "deepseek-flash[1m]" and .tiers.opus == "deepseek-v4-pro[1m]")
            and (.providers[] | select(.id == "xiaomi") | .default == "mimo-v2.6-pro")
            and (.providers[] | select(.id == "anthropic") | .native == true and .default == null and .globs == [])
            and (.native.aliases | index("opus") != null)
          ' "$work/models1.json" >/dev/null || fail "models --json shape/values: $(cat "$work/models1.json")"
          cred zcode deepcode mimocode
          for id in $(jq -r '.providers[] | select(.native | not) | .id' "$work/models1.json"); do
            want=$(jq -r --arg id "$id" '.providers[] | select(.id == $id) | .default' "$work/models1.json")
            run resolve --provider "$id" --json
            [ "$rc" -eq 0 ] || fail "resolve --provider $id exit $rc"
            got=$(jq -r '.model' "$work/o")
            [ "$got" = "$want" ] || fail "default tier of $id: listing '$want' vs resolve '$got'"
            for slot in default opus sonnet haiku; do
              tier=$(jq -r --arg id "$id" --arg s "$slot" '.providers[] | select(.id == $id) | .tiers[$s] // ""' "$work/models1.json")
              [ -n "$tier" ] || continue
              run resolve --provider "$id" --model "$slot" --json
              [ "$rc" -eq 0 ] || fail "resolve --provider $id --model $slot exit $rc"
              jq -e --arg s "$slot" '.tier == $s and .model == $s' "$work/o" >/dev/null \
                || fail "tier $slot under $id: $(cat "$work/o")"
            done
          done
          uncred zcode deepcode mimocode
          # human mode
          run models
          [ "$rc" -eq 0 ] || fail "models (human) exit $rc"
          head -n1 "$work/o" | grep -q '^provider' || fail "models header must start with 'provider'"
          for id in $(jq -r '.providers[].id' "$work/models1.json"); do
            grep -q "^$id" "$work/o" || fail "models (human) missing $id"
          done
          run models --bogus
          [ "$rc" -eq 64 ] || fail "models --bogus must exit 64 (got $rc)"
          one_line "$work/e" || fail "models --bogus: one stderr line"
          # listing-builder edge cases (override table)
          jq -e '
            (.models[] | select(.id == "glm-9.9" and .provider == "zai") | .tiers == ["opus"] and .default == true)
            and (.providers[] | select(.id == "zai") | .tiers.subagent == "glm-5.1")
            and (.models[] | select(.id == "glm-5.1" and .provider == "zai") | .tiers | index("subagent") != null)
            and (.models[] | select(.id == "deepseek-flash" and .provider == "deepseek") | .oneM == true)
          ' "$OVERRIDE" >/dev/null || fail "listing edge cases: $(cat "$OVERRIDE")"
          pass "machine-interface: models"

          # ---- fixture machinery ----
          build_argv() { # $1 case JSON -> ARGV (CR/LF survive via NUL framing)
            ARGV=()
            local el
            while IFS= read -r -d "" el; do ARGV+=("$el"); done < <(jq -j '
              ((if .request.model != null then ["--model", .request.model] else [] end)
               + (if .request.provider != null then ["--provider", .request.provider] else [] end))
              | .[] | . + "\u0000"' <<<"$1")
          }
          case_iter() {
            jq -c '.[] | select((.name | startswith("res-38") | not) and (.request.model != "auto"))' "$CASES"
          }
          run_fixtures() { # $1 binary; non-zero on first mismatch
            local bin="$1" c name rc rec want w msg code n=0
            while IFS= read -r c; do
              name=$(jq -r '.name' <<<"$c")
              build_argv "$c"
              rc=0
              run_with "$bin" "$work/fo" "$work/fe" resolve --json "''${ARGV[@]}" || rc=$?
              want=$(jq -c '.expect' <<<"$c")
              [ "$(wc -l <"$work/fo")" -eq 1 ] || { echo "FAIL: $name: stdout must be one record" >&2; return 1; }
              rec=$(cat "$work/fo")
              if [ "$(jq -r '.ok' <<<"$want")" = true ]; then
                [ "$rc" -eq 0 ] || { echo "FAIL: $name: exit $rc" >&2; return 1; }
                jq -en --argjson rec "$rec" --argjson want "$want" '$rec == $want.record' >/dev/null \
                  || { echo "FAIL: $name: got $rec" >&2; return 1; }
                w=$(jq -r '.warning // ""' <<<"$rec")
                if [ -n "$w" ]; then
                  [ "$(wc -l <"$work/fe")" -eq 1 ] && [ "$(cat "$work/fe")" = "$w" ] \
                    || { echo "FAIL: $name: stderr must be exactly the warning" >&2; return 1; }
                else
                  [ ! -s "$work/fe" ] || { echo "FAIL: $name: unexpected stderr" >&2; return 1; }
                fi
              else
                code=$(jq -r '.code' <<<"$want")
                [ "$rc" -eq "$code" ] || { echo "FAIL: $name: exit $rc want $code" >&2; return 1; }
                jq -en --argjson rec "$rec" --argjson want "$want" '
                  $rec.ok == false and $rec.code == $want.code
                  and ([$want.message_contains[] | . as $s | select($rec.message | contains($s))]
                       | length == ($want.message_contains | length))' >/dev/null \
                  || { echo "FAIL: $name: error record $rec" >&2; return 1; }
                [ "$(wc -l <"$work/fe")" -eq 1 ] || { echo "FAIL: $name: stderr must be exactly one line" >&2; return 1; }
                msg=$(jq -r '.message' <<<"$rec")
                [ "$(cat "$work/fe")" = "$msg" ] || { echo "FAIL: $name: stderr differs from record message" >&2; return 1; }
              fi
              n=$((n + 1))
            done < <(case_iter)
            NFIX=$n
            return 0
          }
          run_parity() { # $1 binary; CLI stdout == raw resolver record, byte for byte
            local bin="$1" c name rc req want got
            while IFS= read -r c; do
              name=$(jq -r '.name' <<<"$c")
              build_argv "$c"
              rc=0
              run_with "$bin" "$work/po" "$work/pe" resolve --json "''${ARGV[@]}" || rc=$?
              req=$(jq -c '{model: (.request.model // null), provider: (.request.provider // null)}' <<<"$c")
              want=$(jq -n -c -f "$RESOLVE" --slurpfile table "$TABLE" --argjson request "$req") \
                || { echo "FAIL: $name: raw jq crashed" >&2; return 1; }
              got=$(cat "$work/po")
              [ "$got" = "$want" ] || { echo "FAIL: parity $name: cli '$got' raw '$want'" >&2; return 1; }
            done < <(case_iter)
            return 0
          }

          # ---- 2/3. fixture loop + parity (IFACE-02) ----
          cred zcode deepcode mimocode
          NFIX=0
          run_fixtures "$S" || fail "fixture loop"
          [ "$NFIX" -ge 30 ] || fail "need 30+ resolve fixtures through the CLI (have $NFIX)"
          run_parity "$S" || fail "parity loop"
          pass "machine-interface: $NFIX fixtures, parity with raw resolver"

          # ---- 4. mutation controls: the loops must not be vacuous ----
          printf '#!%s\nset -u\nrc=0\no=$("%s" "$@") || rc=$?\n[ -z "$o" ] || printf "%%s\\n" "$o" | %s -c %s\nexit "$rc"\n' \
            "${pkgs.bash}/bin/bash" "$S" "${pkgs.jq}/bin/jq" "'if .ok then .tier = \"mut\" else . end'" > "$work/mut/shmulcode"
          chmod +x "$work/mut/shmulcode"
          if run_parity "$work/mut/shmulcode" >/dev/null 2>&1; then fail "parity mutant survived (record post-edit)"; fi
          printf '#!%s\nset -u\nrc=0\no=$("%s" "$@") || rc=$?\n[ -z "$o" ] || printf "%%s\\n" "$o" | %s -c %s\nexit "$rc"\n' \
            "${pkgs.bash}/bin/bash" "$S" "${pkgs.jq}/bin/jq" "'if .ok then . else .message += \" X\" end'" > "$work/mut/shmulcode"
          if run_fixtures "$work/mut/shmulcode" >/dev/null 2>&1; then fail "fixture mutant survived (error message edit)"; fi
          if run_parity "$work/mut/shmulcode" >/dev/null 2>&1; then fail "parity mutant survived (error message edit)"; fi
          pass "machine-interface: parity and fixture mutants killed"

          # ---- 5. CLI errors (IFACE-02, D-02, D-12) ----
          ncli=$(jq '.cliErrors | length' "$MI")
          i=0
          while [ "$i" -lt "$ncli" ]; do
            c=$(jq -c ".cliErrors[$i]" "$MI")
            name=$(jq -r '.name' <<<"$c")
            ARGV=()
            while IFS= read -r -d "" el; do ARGV+=("$el"); done < <(jq -j '.argv[] | . + "\u0000"' <<<"$c")
            run resolve --json ''${ARGV[@]+"''${ARGV[@]}"}
            [ "$rc" -eq 64 ] || fail "cli error $name: exit $rc"
            [ "$(wc -l <"$work/o")" -eq 1 ] || fail "cli error $name: stdout must be one record"
            jq -e '.v == 1 and .ok == false and .code == 64 and (keys_unsorted == ["v","ok","code","message"])' "$work/o" >/dev/null \
              || fail "cli error $name: record $(cat "$work/o")"
            one_line "$work/e" || fail "cli error $name: stderr must be exactly one line"
            [ "$(cat "$work/e")" = "$(jq -r '.message' "$work/o")" ] || fail "cli error $name: stderr != record message"
            for m in $(jq -r '.message_contains | keys[]' <<<"$c"); do
              s=$(jq -r ".message_contains[$m]" <<<"$c")
              grep -qF -- "$s" "$work/e" || fail "cli error $name: stderr lacks '$s': $(cat "$work/e")"
            done
            # The human variant is meaningless when the argv itself carries --json.
            if ! jq -e '.argv | index("--json")' <<<"$c" >/dev/null; then
              run resolve ''${ARGV[@]+"''${ARGV[@]}"}
              [ "$rc" -eq 64 ] || fail "cli error (human) $name: exit $rc"
              [ ! -s "$work/o" ] || fail "cli error (human) $name: stdout must be empty"
              one_line "$work/e" || fail "cli error (human) $name: stderr must be exactly one line"
            fi
            i=$((i + 1))
          done
          pass "machine-interface: $ncli CLI usage errors (64)"

          # ---- 6. argvOk ----
          nok=$(jq '.argvOk | length' "$MI")
          i=0
          while [ "$i" -lt "$nok" ]; do
            c=$(jq -c ".argvOk[$i]" "$MI")
            name=$(jq -r '.name' <<<"$c")
            ARGV=()
            while IFS= read -r -d "" el; do ARGV+=("$el"); done < <(jq -j '.argv[] | . + "\u0000"' <<<"$c")
            run resolve --json "''${ARGV[@]}"
            [ "$rc" -eq 0 ] || fail "argvOk $name: exit $rc"
            jq -e --argjson want "$c" '.ok == true and .provider == $want.provider and .model == $want.model' "$work/o" >/dev/null \
              || fail "argvOk $name: $(cat "$work/o")"
            i=$((i + 1))
          done
          pass "machine-interface: $nok argv forms"

          # ---- 7. 78 (D-13) ----
          rm -f "$work/xdg/deepcode/env"
          run resolve --model deepseek-flash --json
          [ "$rc" -eq 78 ] || fail "uncredentialed provider must exit 78 (got $rc)"
          jq -e '.ok == false and .code == 78' "$work/o" >/dev/null || fail "78 record: $(cat "$work/o")"
          one_line "$work/e" || fail "78: exactly one stderr line"
          grep -qF "provider 'deepseek'" "$work/e" || fail "78 must name the provider"
          grep -qF "has no readable credentials" "$work/e" || fail "78 wording"
          cat "$work/o" "$work/e" > "$work/both"
          for needle in "$work" "/xdg" "deepcode/env" "CANARY"; do
            if grep -qF -- "$needle" "$work/both"; then fail "78 output leaks '$needle'"; fi
          done
          mkdir -p "$work/xdg/deepcode"; : > "$work/xdg/deepcode/env"
          run resolve --model deepseek-flash --json
          [ "$rc" -eq 78 ] || fail "zero-byte key file must exit 78 (got $rc)"
          uncred zcode deepcode mimocode
          run resolve --model opus --provider anthropic --json
          [ "$rc" -eq 0 ] || fail "native provider must never need credentials (got $rc)"
          cred deepcode
          run resolve --model deepseek-flash --json
          [ "$rc" -eq 0 ] || fail "ok once a canary key file exists (got $rc)"
          uncred deepcode
          pass "machine-interface: 78 on uncredentialed provider"

          # ---- 8. 66 on a synthetic-table build ----
          cred alphacode betacode
          rc=0; run_with "$SS" "$work/o" "$work/e" resolve --model shared-model --json || rc=$?
          [ "$rc" -eq 66 ] || fail "ambiguous model must exit 66 (got $rc)"
          one_line "$work/e" || fail "66: exactly one stderr line"
          grep -q alpha "$work/e" && grep -q beta "$work/e" || fail "66 must list alpha and beta"
          rc=0; run_with "$SS" "$work/o" "$work/e" resolve --model shared-model --provider alpha --json || rc=$?
          [ "$rc" -eq 0 ] || fail "--provider alpha must resolve the ambiguity (got $rc)"
          jq -e '.provider == "alpha"' "$work/o" >/dev/null || fail "alpha record: $(cat "$work/o")"
          SSCRIPT=$(readlink -f "$SS")
          for f in $(grep -oE '/nix/store/[a-z0-9]+-(shmulcode-provider-table|shmulcode-models)\.json' "$SSCRIPT" | sort -u); do
            if grep -qE 'keyVar|authVar|keyFile|SYN-CANARY|ALPHA_KEY|BETA_KEY' "$f"; then
              fail "synthetic admin bakes credential material: $f"
            fi
          done
          if grep -qE 'SYN-CANARY|ALPHA_KEY|BETA_KEY' "$SSCRIPT"; then fail "synthetic admin script bakes credential names"; fi
          uncred alphacode betacode
          pass "machine-interface: 66 on synthetic table, no baked credential material"

          echo "ok - machine-interface: models, fixtures, parity, errors"
          touch "$out"
        '';
    };
}
