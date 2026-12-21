# DeepSeek.
{
  description = "deepcode — Claude Code via DeepSeek's Anthropic-compatible endpoint";
  baseUrl = "https://api.deepseek.com/anthropic";
  authVar = "ANTHROPIC_API_KEY";
  models = {
    default = "deepseek-flash[1m]";
    opus = "deepseek-flash[1m]";
    sonnet = "deepseek-flash[1m]";
    haiku = "deepseek-flash[1m]";
  };
  usage = {
    kind = "deepseek-balance";
    url = "https://api.deepseek.com/user/balance";
    label = "DS";
    color = "77;107;254";
  };
}
