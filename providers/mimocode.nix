# Xiaomi MiMo. No public balance/quota endpoint found, so no `usage` block.
{
  description = "mimocode — Claude Code via MiMo's Anthropic-compatible endpoint";
  baseUrl = "https://api.xiaomimimo.com/anthropic";
  authVar = "ANTHROPIC_API_KEY";
  models.default = "mimo-v2.5-pro";
}
