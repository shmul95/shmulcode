# Fixtures (data) for checks.dispatcher-passthrough (CORE-01, D-02, D-34).
# Each passthrough case is run directly against the recording stub and through
# the dispatcher under every env variant; argv, environment, stdin and exit code
# must be byte-identical and the dispatcher's stderr empty.
{
  passthrough = [
    { name = "none"; argv = [ ]; stdin = ""; rc = 0; }
    { name = "hello-world"; argv = [ "hello" "world" ]; stdin = ""; rc = 0; }
    { name = "print"; argv = [ "-p" "summarize this" ]; stdin = ""; rc = 0; }
    { name = "model-opus"; argv = [ "--model" "opus" ]; stdin = ""; rc = 0; }
    { name = "model-claude-prefix"; argv = [ "--model" "claude-x-1" ]; stdin = ""; rc = 0; }
    { name = "model-eq-1m"; argv = [ "--model=sonnet[1m]" "-p" "x" ]; stdin = ""; rc = 0; }
    { name = "mcp-list"; argv = [ "mcp" "list" ]; stdin = ""; rc = 0; }
    { name = "mcp-add-model"; argv = [ "--verbose" "mcp" "add" "x" "--" "cmd" "--model" "y" ]; stdin = ""; rc = 0; }
    { name = "dashdash"; argv = [ "--" ]; stdin = ""; rc = 0; }
    { name = "dashdash-model"; argv = [ "--" "--model" "foo" ]; stdin = ""; rc = 0; }
    { name = "odd-tokens"; argv = [ "" " " "--modelx" "$HOME" "*" "a b" ]; stdin = ""; rc = 0; }
    { name = "stdin"; argv = [ "-p" ]; stdin = "payload-line\nsecond"; rc = 0; }
    { name = "rc3"; argv = [ "hello" ]; stdin = ""; rc = 3; }
  ];

  # Resolver/usage errors: exit code, exactly one stderr line, nothing exec'd.
  errors = [
    { name = "model-no-value"; argv = [ "--model" ]; code = 64; }
    { name = "provider-unknown"; argv = [ "--provider" "nope" ]; code = 64; }
    { name = "model-unknown"; argv = [ "--model" "nosuchmodel" ]; code = 65; }
  ];

  # ---- Phase 19 plan 05 ------------------------------------------------------
  # Routed launches (checks.dispatcher-routed). Every run: env -i + HOME/XDG/PATH,
  # mode-600 engine env files holding only a canary key, recorder as claude.
  # Case fields: target "disp" (real registry) or "ovr" (zai models.subagent
  # overridden, haiku/sonnet null); ambient = extra env words; cache = usage
  # cache fixture; remove = engine command whose env file is deleted; stubRc;
  # stderr_lines (exact count, omit = unchecked), stderr_has, stderr_first.
  # expect: argv (as the recorder sees it), env (exact values), unset (must be
  # absent), present (non-empty), rc, ran (false = recorder never runs).
  routed =
    let
      zaiUrl = "https://open.bigmodel.cn/api/anthropic";
      useVars = [
        "CLAUDE_CODE_USE_BEDROCK"
        "CLAUDE_CODE_USE_VERTEX"
        "CLAUDE_CODE_USE_FOUNDRY"
        "CLAUDE_CODE_USE_GATEWAY"
        "CLAUDE_CODE_USE_MANTLE"
        "CLAUDE_CODE_USE_ANTHROPIC_AWS"
        "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD"
      ];
      zaiEnv = {
        ANTHROPIC_BASE_URL = zaiUrl;
        ANTHROPIC_DEFAULT_OPUS_MODEL = "glm-5.4";
        ANTHROPIC_DEFAULT_SONNET_MODEL = "glm-5.3-flash";
        ANTHROPIC_DEFAULT_HAIKU_MODEL = "glm-4.5-air";
        ANTHROPIC_DEFAULT_FABLE_MODEL = "glm-5.4";
        CLAUDE_CODE_SUBAGENT_MODEL = "glm-5.3-flash";
        SHMULCODE_PROVIDER = "zai";
        SHMULCODE_MODEL = "glm-5.4";
        CLAUDE_CODE_AUTO_MODE_SERVER = "0";
      };
      cappedAnthropic = {
        anthropic = { kind = "windows"; windows = [ { name = "7d"; pct = 97; resets_at = null; } ]; fetched_at = "@NOW@"; };
      };
      anthropicAmbient = [
        "ANTHROPIC_API_KEY=ZAI-AMBIENT-CANARY-1"
        "ANTHROPIC_AUTH_TOKEN=ZAI-AMBIENT-CANARY-2"
        "ANTHROPIC_BASE_URL=http://ambient.test"
        "ANTHROPIC_MODEL=x"
        "CLAUDE_CODE_USE_BEDROCK=1"
        "CLAUDE_CODE_USE_VERTEX=1"
        "CLAUDE_CODE_USE_FOUNDRY=1"
        "CLAUDE_CODE_USE_GATEWAY=1"
        "CLAUDE_CODE_USE_MANTLE=1"
        "CLAUDE_CODE_USE_ANTHROPIC_AWS=1"
        "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD=1"
        "CLAUDE_CODE_SUBAGENT_MODEL=x"
        "CLAUDE_CODE_AUTO_MODE_SERVER=1"
        "CLAUDE_CODE_USE_POWERSHELL_TOOL=1"
      ];
    in
    [
      { name = "zai-default"; args = [ "--provider" "zai" ]; stderr_lines = 0;
        expect = { argv = [ "--model" "glm-5.4" "--session-id" "<SID>" ]; env = zaiEnv; }; }
      { name = "zai-ambient-use-vars"; args = [ "--provider" "zai" ];
        ambient = [ "CLAUDE_CODE_USE_BEDROCK=1" "CLAUDE_CODE_USE_VERTEX=1" "ANTHROPIC_MODEL=ambient-x" ];
        expect = { argv = [ "--model" "glm-5.4" "--session-id" "<SID>" ]; env = zaiEnv; unset = [ "CLAUDE_CODE_USE_BEDROCK" "CLAUDE_CODE_USE_VERTEX" "ANTHROPIC_MODEL" ]; }; }
      { name = "zai-tier-opus-print"; args = [ "--provider" "zai" "--model" "opus" "-p" "hi" ];
        expect = { argv = [ "--model" "opus" "--session-id" "<SID>" "-p" "hi" ]; env = zaiEnv; }; }
      { name = "model-glm-infers-zai"; args = [ "--model" "glm-5.4" "hello" ];
        expect = { argv = [ "--model" "glm-5.4" "--session-id" "<SID>" "hello" ]; env = zaiEnv; }; }
      { name = "deepseek-sonnet"; args = [ "--provider" "deepseek" "--model" "sonnet" ];
        expect = {
          argv = [ "--model" "sonnet" "--session-id" "<SID>" ];
          env = {
            SHMULCODE_PROVIDER = "deepseek";
            SHMULCODE_MODEL = "deepseek-flash[1m]";
            CLAUDE_CODE_SUBAGENT_MODEL = "deepseek-flash[1m]";
            ANTHROPIC_DEFAULT_FABLE_MODEL = "deepseek-v4-pro[1m]";
          };
        }; }
      { name = "xiaomi-default"; args = [ "--provider" "xiaomi" ];
        expect = {
          argv = [ "--model" "mimo-v2.6-pro" "--session-id" "<SID>" ];
          env = {
            SHMULCODE_PROVIDER = "xiaomi";
            ANTHROPIC_DEFAULT_HAIKU_MODEL = "mimo-v2.6-flash";
            CLAUDE_CODE_SUBAGENT_MODEL = "mimo-v2.6-pro";
          };
        }; }
      { name = "dashdash-keeps-tail"; args = [ "--provider" "zai" "--" "--model" "x" ];
        expect = { argv = [ "--model" "glm-5.4" "--session-id" "<SID>" "--" "--model" "x" ]; env = zaiEnv; }; }
      { name = "print-before-flags"; args = [ "-p" "hi" "--provider" "zai" "--model" "opus" ];
        expect = { argv = [ "--model" "opus" "--session-id" "<SID>" "-p" "hi" ]; env = zaiEnv; }; }
      { name = "model-eq-form"; args = [ "--model=glm-5.4" "--verbose" ];
        expect = { argv = [ "--model" "glm-5.4" "--session-id" "<SID>" "--verbose" ]; env = zaiEnv; }; }
      # WR-01: a bundled continue (-cp) must not get an injected --session-id.
      { name = "bundled-continue-no-session-id"; args = [ "--provider" "zai" "-cp" "hi" ]; stderr_lines = 0;
        expect = { argv = [ "--model" "glm-5.4" "-cp" "hi" ]; env = zaiEnv; }; }
      { name = "attached-resume-no-session-id"; args = [ "--provider" "zai" "-r11111111-1111-4111-8111-111111111111" ];
        expect = { argv = [ "--model" "glm-5.4" "-r11111111-1111-4111-8111-111111111111" ]; env = zaiEnv; }; }
      { name = "subcommand-no-model"; args = [ "--provider" "zai" "mcp" "list" ];
        expect = { argv = [ "mcp" "list" ]; env = zaiEnv; }; }
      {
        name = "anthropic-clears-everything";
        args = [ "--provider" "anthropic" ];
        ambient = anthropicAmbient;
        stderr_lines = 0;
        expect = {
          argv = [ "--session-id" "<SID>" ];
          env = { CLAUDE_CODE_USE_POWERSHELL_TOOL = "1"; SHMULCODE_PROVIDER = "anthropic"; SHMULCODE_MODEL = "default"; };
          unset = [ "ANTHROPIC_API_KEY" "ANTHROPIC_AUTH_TOKEN" "ANTHROPIC_BASE_URL" "ANTHROPIC_MODEL"
            "CLAUDE_CODE_SUBAGENT_MODEL" "CLAUDE_CODE_AUTO_MODE_SERVER" ] ++ useVars;
          present = [ "PATH" "HOME" ];
          no_ambient_canary = true;
        };
      }
      { name = "anthropic-tier-opus"; args = [ "--provider" "anthropic" "--model" "opus" ];
        expect = { argv = [ "--model" "opus" "--session-id" "<SID>" ]; env = { SHMULCODE_PROVIDER = "anthropic"; SHMULCODE_MODEL = "opus"; }; }; }
      { name = "anthropic-unverified"; args = [ "--provider" "anthropic" "--model" "nonsense-x" ];
        stderr_lines = 1; stderr_has = [ "unverified" ];
        expect = { argv = [ "--model" "nonsense-x" "--session-id" "<SID>" ]; env = { SHMULCODE_PROVIDER = "anthropic"; }; }; }
      { name = "passthrough-print-sets-nothing"; args = [ "-p" "hi" ]; stderr_lines = 0;
        expect = { argv = [ "-p" "hi" ]; unset = [ "SHMULCODE_PROVIDER" "SHMULCODE_MODEL" ]; }; }
      { name = "passthrough-model-opus-sets-nothing"; args = [ "--model" "opus" ]; stderr_lines = 0;
        expect = { argv = [ "--model" "opus" ]; unset = [ "SHMULCODE_PROVIDER" "SHMULCODE_MODEL" ]; }; }
      { name = "auto-nocache-native"; args = [ "--model" "auto" ];
        stderr_lines = 1; stderr_first = "shmulcode: auto: ";
        expect = { argv = [ "--session-id" "<SID>" ]; env = { SHMULCODE_PROVIDER = "anthropic"; }; }; }
      { name = "auto-anthropic-capped-routes-zai"; args = [ "--model" "auto" ]; cache = cappedAnthropic;
        stderr_lines = 1; stderr_first = "shmulcode: auto: "; stderr_has = [ "anthropic" "zai" ];
        expect = { argv = [ "--model" "glm-5.4" "--session-id" "<SID>" ]; env = zaiEnv; }; }
      { name = "engine-env-missing-78"; args = [ "--provider" "deepseek" ]; remove = "deepcode";
        stderr_first = "deepcode: environment file not found";
        expect = { rc = 78; ran = false; }; }
      { name = "engine-rc-propagates"; args = [ "--provider" "zai" ]; stubRc = 3;
        expect = { rc = 3; argv = [ "--model" "glm-5.4" "--session-id" "<SID>" ]; }; }
      { name = "err-provider-unknown"; args = [ "--provider" "nope" ]; stderr_lines = 1;
        expect = { rc = 64; ran = false; }; }
      { name = "err-model-unknown"; args = [ "--model" "nosuchmodel" ]; stderr_lines = 1;
        expect = { rc = 65; ran = false; }; }
      # CR-03: SHMULCODE_ENV_FILE is honoured only for a provider named with
      # --provider and not inside a session of another provider. A nonexistent
      # override path proves "honoured": the engine exits 78 naming that path.
      { name = "envfile-auto-refused"; args = [ "--model" "auto" ]; cache = cappedAnthropic;
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" ];
        stderr_lines = 1; stderr_has = [ "SHMULCODE_ENV_FILE" "zai" ];
        expect = { rc = 64; ran = false; }; }
      { name = "envfile-foreign-model-refused"; args = [ "--model" "glm-5.4" ];
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" ];
        stderr_lines = 1; stderr_has = [ "SHMULCODE_ENV_FILE" ];
        expect = { rc = 64; ran = false; }; }
      { name = "envfile-explicit-provider-honoured"; args = [ "--provider" "zai" ];
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" ];
        stderr_has = [ "/nonexistent/shmulcode-override-env" ];
        expect = { rc = 78; ran = false; }; }
      # WR-01 (iteration 2): --model auto with a named provider keeps that
      # provider (autoChoose chain = [P]), so the override is honoured.
      { name = "envfile-explicit-provider-auto-honoured"; args = [ "--provider" "zai" "--model" "auto" ];
        cache = cappedAnthropic;
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" ];
        stderr_has = [ "/nonexistent/shmulcode-override-env" ];
        expect = { rc = 78; ran = false; }; }
      { name = "envfile-inherited-other-session-refused"; args = [ "--provider" "deepseek" ];
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" "SHMULCODE_PROVIDER=zai" ];
        stderr_lines = 1; stderr_has = [ "SHMULCODE_ENV_FILE" "zai" "deepseek" ];
        expect = { rc = 64; ran = false; }; }
      # IN-06: the inherited SHMULCODE_PROVIDER is allowlist-sanitised in the
      # refusal line (ESC and '[' become '?'), like shmulcode_session_warn.
      { name = "envfile-inherited-provider-sanitised"; args = [ "--provider" "deepseek" ];
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env"
          "SHMULCODE_PROVIDER=z${builtins.fromJSON ''"\u001b"''}[31mai" ];
        stderr_lines = 1; stderr_has = [ "inside a z??31mai session" ];
        expect = { rc = 64; ran = false; }; }
      { name = "envfile-inherited-same-provider-honoured"; args = [ "--provider" "zai" ];
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" "SHMULCODE_PROVIDER=zai" ];
        stderr_has = [ "/nonexistent/shmulcode-override-env" ];
        expect = { rc = 78; ran = false; }; }
      { name = "envfile-native-never-refused"; args = [ "--provider" "anthropic" ];
        ambient = [ "SHMULCODE_ENV_FILE=/nonexistent/shmulcode-override-env" "SHMULCODE_PROVIDER=zai" ];
        stderr_lines = 0;
        expect = { argv = [ "--session-id" "<SID>" ]; env = { SHMULCODE_PROVIDER = "anthropic"; }; }; }
      # Synthetic registry: zai models.subagent = ovr-sub, haiku/sonnet null (D-08, D-21, D-22).
      { name = "override-subagent-and-fallback"; target = "ovr"; args = [ "--provider" "zai" ];
        expect = {
          argv = [ "--model" "glm-5.4" "--session-id" "<SID>" ];
          env = zaiEnv // {
            CLAUDE_CODE_SUBAGENT_MODEL = "ovr-sub";
            ANTHROPIC_DEFAULT_SONNET_MODEL = "glm-5.4";
            ANTHROPIC_DEFAULT_HAIKU_MODEL = "glm-5.4";
          };
        }; }
    ];

  # Alias parity (checks.dispatcher-parity): alias -> provider and a foreign model id.
  parityAliases = [
    { alias = "zcode"; provider = "zai"; foreign = "glm-5.4"; }
    { alias = "deepcode"; provider = "deepseek"; foreign = "deepseek-v4-pro[1m]"; }
    { alias = "mimocode"; provider = "xiaomi"; foreign = "mimo-v2.6-pro"; }
  ];
  parityFixtures = [
    { name = "none"; argv = [ ]; }
    { name = "hello"; argv = [ "hello" ]; }
    { name = "print"; argv = [ "-p" "hi" ]; }
    { name = "model-opus"; argv = [ "--model" "opus" ]; }
    { name = "mcp-list"; argv = [ "mcp" "list" ]; }
    { name = "dashdash"; argv = [ "--" ]; }
    { name = "dashdash-model"; argv = [ "--" "--model" "x" ]; }
  ];
}
