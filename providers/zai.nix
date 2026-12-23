# Z.ai / Zhipu GLM (open.bigmodel.cn, mainland endpoint). Registry id: zai.
# The key is platform-specific (bigmodel.cn); do not change the base URL.
{
  description = "zai — Claude Code via Z.ai/Zhipu GLM's Anthropic-compatible endpoint";
  baseUrl = "https://open.bigmodel.cn/api/anthropic";
  authVar = "ANTHROPIC_API_KEY";
  keyVar = "ZAI_API_KEY";
  command = "zcode";
  # D-13 tiers. glm-5.3-flash is the heavier of the two small models per Z.ai
  # docs (320B/18B-active, 1M ctx) vs glm-4.5-air (~106B); if Plan 05's live
  # latency contradicts this, sonnet/haiku swap here (evidence goes in this file).
  # D-14 fallback (official Claude Code mapping): opus glm-5.4, sonnet/haiku glm-5.3-flash.
  models = { opus = "glm-5.4"; sonnet = "glm-5.3-flash"; haiku = "glm-4.5-air"; };
  # Candidates (D-06); Plan 05 prunes ids that fail the live probe.
  catalog = [ "glm-5.4" "glm-5.3-flash" "glm-4.5-air" "glm-5.1" "glm-5.3" ];
  globs = [ "glm-*" ];
  # Coding-plan quota (5h + weekly windows). Undocumented monitor endpoint;
  # a key without a plan simply shows nothing.
  usage = {
    kind = "glm-quota";
    url = "https://open.bigmodel.cn/api/monitor/usage/quota/limit";
    label = "GL";
    color = "86;182;194";
  };
}
