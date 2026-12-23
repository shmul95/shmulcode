# DeepSeek. Registry id: deepseek.
{
  description = "deepseek — Claude Code via DeepSeek's Anthropic-compatible endpoint";
  baseUrl = "https://api.deepseek.com/anthropic";
  authVar = "ANTHROPIC_API_KEY";
  keyVar = "DEEPSEEK_API_KEY";
  command = "deepcode";
  models = {
    default = "deepseek-flash[1m]";
    opus = "deepseek-v4-pro[1m]";
    sonnet = "deepseek-flash[1m]";
    haiku = "deepseek-flash";
  };
  # The loader strips `[1m]` into oneM = true.
  catalog = [ "deepseek-v4-pro[1m]" "deepseek-flash[1m]" "deepseek-v4-flash" ];
  globs = [ "deepseek-*" ];
  usage = {
    kind = "deepseek-balance";
    url = "https://api.deepseek.com/user/balance";
    label = "DS";
    color = "77;107;254";
  };
}
