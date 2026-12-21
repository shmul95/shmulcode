# Z.ai / Zhipu GLM (open.bigmodel.cn, mainland endpoint).
{
  description = "zcode — Claude Code via Z.ai/Zhipu GLM's Anthropic-compatible endpoint";
  baseUrl = "https://open.bigmodel.cn/api/anthropic";
  authVar = "ANTHROPIC_API_KEY";
  models = { opus = "glm-5.1"; sonnet = "glm-5.1"; haiku = "glm-4.5-air"; };
  # Coding-plan quota (5h + weekly windows). Undocumented monitor endpoint;
  # a key without a plan simply shows nothing.
  usage = {
    kind = "glm-quota";
    url = "https://open.bigmodel.cn/api/monitor/usage/quota/limit";
    label = "GL";
    color = "86;182;194";
  };
}
