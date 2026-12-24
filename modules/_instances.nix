# Built-in instance data. This file is deliberately NOT a flake-parts module:
# the leading underscore makes import-tree skip it, and consumers import it by
# relative path instead. Adding a provider here is the whole change (INST-04).
#
# Built-ins carry no envFile: envFile must stay null so the Phase 2 runtime
# resolution order applies (SHMULCODE_ENV_FILE > XDG/HOME). Phase 19: an
# instance with `provider` gets the registry's public env (base URL, tiers,
# subagent) as engine extraEnv, derived in lib/mk-instance-launchers.nix; the
# env file still wins. grokcode has no `provider` and stays unchanged.
# Provider facts are public and live in providers/<name>.nix, one file each,
# for the Home Manager module (DIST-01 revised: URLs and model ids are not
# secrets). THESE built-ins, used by `nix run` and the admin command, still
# carry no envFile, so runtime env-file resolution stays the contract.
#
# requiredVars is omitted on purpose: mkLauncher's default already requires
# ANTHROPIC_BASE_URL plus exactly one of ANTHROPIC_AUTH_TOKEN / ANTHROPIC_API_KEY,
# which is the shape every supported Anthropic-compatible provider uses.
{
  mimocode = {
    name = "mimocode";
    provider = "xiaomi";
    description = "mimocode — Claude Code via MiMo's Anthropic-compatible endpoint";
  };

  deepcode = {
    name = "deepcode";
    provider = "deepseek";
    description = "deepcode — Claude Code via DeepSeek's Anthropic-compatible endpoint";
  };

  zcode = {
    name = "zcode";
    provider = "zai";
    description = "zcode — Claude Code via Z.ai/Zhipu GLM's Anthropic-compatible endpoint";
  };

  grokcode = {
    name = "grokcode";
    description = "grokcode — Claude Code via Grok/xAI's Anthropic-compatible endpoint";
  };
}
