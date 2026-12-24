# tests/machine-interface-cases.nix — Phase 18 argv-level fixtures (tests as data).
# Imported by modules/checks-machine-interface.nix only (import-tree does not
# scan tests/). Hand-written literals: fixtures, not live reads. A registry or
# resolver change must update them deliberately so a vacuous pass cannot hide.
# These CLI-level cases are the proof that `shmulcode resolve` relays the
# resolver and nothing else. The placeholder @NOW@ in a cache template is
# replaced by the check with `date -u +%FT%TZ` at run time (no time bomb).
let
  cappedCache = {
    anthropic = { kind = "windows"; windows = [ { name = "7d"; pct = 97; resets_at = null; } ]; fetched_at = "@NOW@"; };
    zai = { kind = "windows"; windows = [ { name = "7d"; pct = 97; resets_at = null; } ]; fetched_at = "@NOW@"; };
  };
  anthropicOnlyCapped = {
    anthropic = { kind = "windows"; windows = [ { name = "7d"; pct = 97; resets_at = null; } ]; fetched_at = "@NOW@"; };
  };
in
{
  # Each runs `shmulcode resolve --json <argv>`: exit 64, one stderr line.
  cliErrors = [
    { name = "no-args"; argv = [ ]; code = 64; message_contains = [ "resolve needs --model or --provider" ]; }
    { name = "extra-token"; argv = [ "--model" "glm-5.4" "extra" ]; code = 64; message_contains = [ "unexpected argument 'extra'" ]; }
    { name = "bare-dashdash"; argv = [ "--model" "glm-5.4" "--" ]; code = 64; message_contains = [ "unexpected argument '--'" ]; }
    { name = "subcommand"; argv = [ "mcp" "--model" "x" ]; code = 64; message_contains = [ "unexpected argument 'mcp'" ]; }
    { name = "model-missing-value"; argv = [ "--model" ]; code = 64; message_contains = [ "--model" "needs a value" ]; }
    { name = "provider-missing-value"; argv = [ "--provider" ]; code = 64; message_contains = [ "--provider" "needs a value" ]; }
    { name = "model-empty-eq"; argv = [ "--model=" ]; code = 64; message_contains = [ "--model" ]; }
    { name = "model-is-token"; argv = [ "--model" "--provider" "zai" ]; code = 64; message_contains = [ "--model" ]; }
    { name = "unknown-provider"; argv = [ "--model" "glm-5.4" "--provider" "bogus" ]; code = 64; message_contains = [ "bogus" ]; }
    # --json is stripped first, so this is a missing value.
    { name = "json-swallowed"; argv = [ "--model" "--json" ]; code = 64; message_contains = [ "needs a value" ]; }
  ];

  # ok records: --json anywhere, = form, tier under provider, last wins.
  argvOk = [
    { name = "json-first"; argv = [ "--json" "--model" "glm-5.4" ]; provider = "zai"; model = "glm-5.4"; }
    { name = "eq-form-json-last"; argv = [ "--model=glm-5.4" "--json" ]; provider = "zai"; model = "glm-5.4"; }
    { name = "tier-under-provider"; argv = [ "--provider" "zai" "--model" "opus" ]; provider = "zai"; model = "opus"; }
    { name = "last-wins"; argv = [ "--model" "glm-5.4" "--model" "glm-5.1" ]; provider = "zai"; model = "glm-5.1"; }
  ];

  # `creds`: providers that get a canary key file. cache = null: no file.
  auto = [
    {
      name = "a-capped";
      argv = [ "--model" "auto" ];
      cache = cappedCache;
      creds = [ "zai" "deepseek" ];
      expect = {
        provider = "deepseek"; native = false;
        reason = "auto: anthropic over (7d 97% >= 95%); zai over (7d 97% >= 95%); deepseek ok";
        reason_starts_with = "auto: ";
        reason_contains = [ "zai" ];
      };
    }
    {
      name = "a-nocache";
      argv = [ "--model" "auto" ];
      cache = null;
      creds = [ "zai" "deepseek" ];
      expect = {
        provider = "anthropic"; native = true;
        reason = "auto: anthropic ok";
        reason_starts_with = "auto: anthropic";
        reason_contains = [ ];
      };
    }
    {
      name = "a-provider";
      argv = [ "--model" "auto" "--provider" "deepseek" ];
      cache = null;
      creds = [ "zai" "deepseek" ];
      expect = { provider = "deepseek"; native = false; reason_starts_with = "auto: deepseek"; reason_contains = [ ]; };
    }
    { name = "a-bogus"; argv = [ "--model" "auto" "--provider" "bogus" ]; cache = null; creds = [ "zai" "deepseek" ]; expect = { code = 64; }; }
    # Phase 17 D-11: no credentialed provider, explicit provider kept. Never 78/66.
    {
      name = "a-nocreds";
      argv = [ "--model" "auto" "--provider" "zai" ];
      cache = null;
      creds = [ ];
      expect = {
        provider = "zai"; native = false;
        reason = "auto: zai no credentials; no credentialed provider, using zai";
        reason_starts_with = "auto: zai";
        reason_contains = [ ];
      };
    }
    # Everything over/skipped: anthropic is never marked skip, so it is the
    # last-resort pick with a non-null warning.
    {
      name = "a-allover";
      argv = [ "--model" "auto" ];
      cache = anthropicOnlyCapped;
      creds = [ ];
      expect = {
        provider = "anthropic"; native = true; model_null = true; warning = true;
        reason_starts_with = "auto: ";
        reason_contains = [ "none under threshold, using anthropic" ];
      };
    }
  ];

  # Leak sweep argv (each also run under DEBUG/xtrace variants).
  leakArgv = [
    [ "models" "--json" ]
    [ "models" ]
    [ "resolve" "--model" "glm-5.4" "--json" ]
    [ "resolve" "--model" "deepseek-flash" ]
    [ "resolve" "--model" "opus" "--provider" "zai" "--json" ]
    [ "resolve" "--model" "auto" "--json" ]
    [ "resolve" "--model" "nonexistent-model" "--json" ]
    [ "resolve" "--json" ]
    [ "resolve" "--model" "mimo-v2.6-pro" "--json" ]
  ];

  # Listing edge-case table: applied by the check to a copy of the real registry.
  overrideSpec = { zaiOpus = "glm-9.9"; zaiSubagent = "glm-5.1"; };
}
