# Phase 16: pure resolver + argv core, proven without any claude binary.
# Runs the fixture case table (tests/resolver-cases.nix) against
# dispatch/args.sh (sourced) and dispatch/resolve.jq (jq -f), on the real
# flake-registry table AND a synthetic two-provider overlap table, and proves
# the decision-record -> process-exit mapping (64/65/66) at process level.
# Purity and public-data-only are asserted, not assumed (CR-03: negative
# assertions are fatal).
{ ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      reg = import ../lib/providers.nix { inherit lib; };
      cases = import ../tests/resolver-cases.nix;
      mc = import ../tests/message-contains.nix;

      tableData = import ../lib/provider-table.nix { inherit lib; registry = reg; };
      tableFile = pkgs.writeText "shmulcode-provider-table.json" (builtins.toJSON tableData);

      synthData = import ../lib/provider-table.nix { inherit lib; registry = cases.syntheticRegistry; };
      synthTableFile = pkgs.writeText "shmulcode-synthetic-table.json" (builtins.toJSON synthData);

      casesFile = pkgs.writeText "shmulcode-resolver-cases.json" (builtins.toJSON {
        argv = cases.argv;
        resolve = cases.resolve;
        synthetic = cases.synthetic;
      });
    in
    {
      checks.resolver-core = pkgs.runCommand "shmulcode-resolver-core"
        { nativeBuildInputs = [ pkgs.jq pkgs.coreutils pkgs.bash pkgs.gnugrep pkgs.shellcheck ]; }
        ''
          set -euo pipefail
          OUT=$out
          fail() { echo "FAIL: $*" >&2; exit 1; }
          ${mc.selfTest}
          pass() { echo "ok - $*"; }
          TABLE=${tableFile}
          SYNTH=${synthTableFile}
          CASES=${casesFile}
          ARGS=${../dispatch/args.sh}
          RESOLVE=${../dispatch/resolve.jq}

          # ---- purity: static (no exec/env/filesystem in the pure core) ----
          if grep -v '^[[:space:]]*#' "$ARGS" | grep -nqE 'exec|command -v|source|read |curl|jq|mktemp|HOME|XDG|\$\(|\b(eval|bash|sh)\b|(^|[;&|[:space:]])\.[[:space:]]'; then
            fail "args.sh must not exec/read/touch env (purity)"
          fi
          if grep -v '^[[:space:]]*#' "$RESOLVE" | grep -nqE '\b(input|inputs|input_filename|input_line_number|\$ENV|debug|system|env|exec)\b'; then
            fail "resolve.jq must stay pure (no input/inputs/input_filename/input_line_number/env/\$ENV/debug/system/exec)"
          fi
          shellcheck "$ARGS" || fail "shellcheck args.sh"

          # ---- public data only: no credential material in either table ----
          # Raw bytes, not just string values: a leaked KEY NAME ("keyVar": ...)
          # must fail too (IN-03a; same form as checks-providers.nix).
          if grep -qE 'keyVar|authVar|API_KEY|keyFile|agenix|sops|/run/' "$TABLE"; then
            fail "real provider table leaks credential material"
          fi
          if grep -qE 'keyVar|authVar|keyFile|ALPHA_KEY|BETA_KEY|SYN-CANARY' "$SYNTH"; then
            fail "synthetic provider table leaks input credential fields"
          fi
          jq -e '.version == 2 and .native.provider == "anthropic"
                 and .providers.zai.tiers.opus == { id: "glm-5.4", oneM: false }
                 and .providers.deepseek.tiers.opus.oneM == true
                 and .providers.anthropic.baseUrl == false' "$TABLE" \
            || fail "table v2 shape"
          jq -e '.version == 2 and .providers.alpha.tiers.default == { id: "shared-model", oneM: false }' "$SYNTH" \
            || fail "synthetic table v2 shape"

          # ---- argv cases (CORE-02): source once, scan per case ----
          # shellcheck source=/dev/null
          . "$ARGS"
          n_argv=$(jq '.argv | length' "$CASES")
          [ "''${n_argv}" -ge 30 ] || fail "argv case table must hold 30+ cases (has ''${n_argv})"
          i=0
          while [ "$i" -lt "''${n_argv}" ]; do
            c=$(jq -c ".argv[''${i}]" "$CASES")
            name=$(jq -r '.name' <<<"''${c}")
            argv=()
            while IFS= read -r -d ''' el; do argv+=("''${el}"); done < <(jq -j '(.argv // [])[] | tostring + "\u0000"' <<<"''${c}")
            rc=0
            shmulcode_args_scan "''${argv[@]}" || rc=$?
            if [ "''${#SHMULCODE_ARGS_PASSTHROUGH[@]}" -eq 0 ]; then pt='[]'; else
              pt=$(printf '%s\0' "''${SHMULCODE_ARGS_PASSTHROUGH[@]}" | jq -sR 'split("\u0000") | .[:-1]')
            fi
            got=$(jq -cn \
              --arg m "''${SHMULCODE_ARGS_MODEL}" \
              --arg p "''${SHMULCODE_ARGS_PROVIDER}" \
              --arg msg "''${SHMULCODE_ARGS_ERROR}" \
              --arg sc "''${SHMULCODE_ARGS_SUBCOMMAND}" \
              --argjson pt "''${pt}" --argjson rc "''${rc}" \
              '{ model: (if $m == "" then null else $m end),
                 provider: (if $p == "" then null else $p end),
                 message: (if $msg == "" then null else $msg end),
                 subcommand: $sc,
                 passthrough: $pt, code: $rc }')
            want=$(jq -c '.expect' <<<"''${c}")
            jq -en --argjson got "''${got}" --argjson want "''${want}" '${mc.jqDef}
              ($want.error.code // 0) == $got.code
              and ($want.model // null) == $got.model
              and ($want.provider // null) == $got.provider
              and ($want.passthrough // []) == $got.passthrough
              and (($want | has("subcommand") | not) or $want.subcommand == $got.subcommand)
              and (($want.error // null) == null
                   or msg_has_all($got.message; $want.error.message_contains))
            ' >/dev/null || fail "argv case ''${name}: got ''${got}"
            i=$((i + 1))
          done
          pass "argv: ''${n_argv} cases"

          # ---- resolver cases (MODEL-01..07) on the real table ----
          run_resolve() { # $1 = case JSON, $2 = table file
            local c="''${1}" tab="''${2}" req rec
            req=$(jq -c '{model: (.request.model // null), provider: (.request.provider // null)}' <<<"''${c}")
            rec=$(jq -n -c -f "''${RESOLVE}" --slurpfile table "''${tab}" --argjson request "''${req}") \
              || fail "$(jq -r '.name' <<<"''${c}"): jq crashed"
            # WR-03: every message/warning is exactly one line, whatever the input
            jq -en --argjson rec "''${rec}" '
              [$rec.message, $rec.warning] | map(select(. != null) | test("[\r\n]")) | any | not
            ' >/dev/null || fail "$(jq -r '.name' <<<"''${c}"): message/warning spans lines: ''${rec}"
            jq -en --argjson rec "''${rec}" --argjson want "$(jq -c '.expect' <<<"''${c}")" '${mc.jqDef}
              if $want.ok == true
              then $rec == $want.record
              else ($rec.ok == false) and ($rec.code == $want.code)
                   and msg_has_all($rec.message; $want.message_contains)
              end
            ' >/dev/null || fail "$(jq -r '.name' <<<"''${c}"): got ''${rec}"
          }
          n_res=$(jq '.resolve | length' "$CASES"); i=0
          [ "''${n_res}" -ge 30 ] || fail "resolve case table must hold 30+ cases (has ''${n_res})"
          while [ "$i" -lt "''${n_res}" ]; do
            run_resolve "$(jq -c ".resolve[''${i}]" "$CASES")" "$TABLE"
            i=$((i + 1))
          done
          pass "resolve: ''${n_res} cases (real table)"

          # ---- synthetic ambiguity (MODEL-04 -> 66; --provider resolves) ----
          n_syn=$(jq '.synthetic | length' "$CASES"); i=0
          [ "''${n_syn}" -ge 5 ] || fail "synthetic case table must hold 5+ cases (has ''${n_syn})"
          while [ "$i" -lt "''${n_syn}" ]; do
            run_resolve "$(jq -c ".synthetic[''${i}]" "$CASES")" "$SYNTH"
            i=$((i + 1))
          done
          pass "synthetic: ''${n_syn} cases"

          # ---- process-level exit mapping (the Phase 19 dispatcher preview) ----
          resolve_exit() { # $1 = request JSON, $2 = table; record -> process exit
            local rec
            rec=$(jq -n -c -f "''${RESOLVE}" --slurpfile table "''${2}" --argjson request "''${1}") || return 2
            if [ "$(jq -r '.ok' <<<"''${rec}")" = "true" ]; then printf '%s\n' "''${rec}"; return 0; fi
            jq -r '.message' <<<"''${rec}" >&2
            return "$(jq -r '.code' <<<"''${rec}")"
          }
          args_exit() { # scan -> process exit (the usage-error shim)
            shmulcode_args_scan "$@" && return 0
            printf '%s\n' "''${SHMULCODE_ARGS_ERROR}" >&2
            return 64
          }
          set +e
          out=$(resolve_exit '{"model":"totally-unknown","provider":null}' "$TABLE" 2>err65); rc=$?
          set -e
          [ "''${rc}" -eq 65 ] || fail "process exit 65: got ''${rc}"
          [ -z "''${out}" ] || fail "65 must print nothing on stdout"
          [ "$(wc -l <err65)" -eq 1 ] || fail "65 must be exactly one stderr line"
          grep -q 'totally-unknown' err65 || fail "65 message must name the model"
          set +e
          out=$(resolve_exit '{"model":"shared-model","provider":null}' "$SYNTH" 2>err66); rc=$?
          set -e
          [ "''${rc}" -eq 66 ] || fail "process exit 66: got ''${rc}"
          [ "$(wc -l <err66)" -eq 1 ] || fail "66 must be exactly one stderr line"
          grep -q 'alpha' err66 && grep -q 'beta' err66 || fail "66 must list the candidates"
          set +e
          out=$(resolve_exit '{"model":null,"provider":"bogus"}' "$TABLE" 2>err64); rc=$?
          set -e
          [ "''${rc}" -eq 64 ] || fail "process exit 64 (unknown provider): got ''${rc}"
          grep -q 'bogus' err64 || fail "64 message must name the provider"
          set +e
          out=$(args_exit --model 2>errargs); rc=$?
          set -e
          [ "''${rc}" -eq 64 ] || fail "process exit 64 (missing value): got ''${rc}"
          [ "$(wc -l <errargs)" -eq 1 ] || fail "args 64 must be exactly one stderr line"
          grep -q 'needs a value' errargs || fail "args 64 message must be actionable"
          set +e
          out=$(resolve_exit '{"model":"glm-5.4","provider":null}' "$TABLE" 2>errok); rc=$?
          set -e
          [ "''${rc}" -eq 0 ] || fail "ok path exit: got ''${rc}"
          [ ! -s errok ] || fail "ok path must write nothing to stderr"
          jq -e '.ok and .provider == "zai"' <<<"''${out}" >/dev/null || fail "ok path prints the record on stdout"

          # ---- purity: dynamic (output must not depend on the environment) ----
          a=$(jq -n -c -f "$RESOLVE" --slurpfile table "$TABLE" --argjson request '{"model":"glm-5.4","provider":null}')
          b=$(env ANTHROPIC_API_KEY=canary-value SHMULCODE_MODEL=canary SHMULCODE_PROVIDER=canary HOME=/nonexistent \
                jq -n -c -f "$RESOLVE" --slurpfile table "$TABLE" --argjson request '{"model":"glm-5.4","provider":null}')
          [ "''${a}" = "''${b}" ] || fail "resolver output depends on the environment"
          env SHMULCODE_ARGS_MODEL=canary SHMULCODE_ARGS_PROVIDER=canary \
            bash -c '. "$1"; shmulcode_args_scan --model glm-5.4; [ "$SHMULCODE_ARGS_MODEL" = glm-5.4 ]' \
            _ "$ARGS" || fail "args scan depends on the environment"

          echo "ok - resolver-core: ''${n_argv} argv + ''${n_res} resolve + ''${n_syn} synthetic cases, 5 process-level exits, purity + leak asserts"
          touch "''${OUT}"
        '';
    };
}
