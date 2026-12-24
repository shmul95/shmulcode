# Xiaomi MiMo. Registry id: xiaomi.
# No public balance/quota REST endpoint found as of 2026-12-23 (official MiMo
# docs show usage only in the console Subscription/Token Plan page); an
# undocumented console endpoint may exist, needs browser inspection — deferred.
# Hence no `usage` block (D-18).
# NOTE: the Token Plan host is `token-plan-cn.xiaomimimo.com/anthropic`, vs this
# pay-go host; Plan 05 records which one the owner's key works on.
{
  description = "xiaomi — Claude Code via MiMo's Anthropic-compatible endpoint";
  baseUrl = "https://api.xiaomimimo.com/anthropic";
  authVar = "ANTHROPIC_API_KEY";
  keyVar = "MIMO_API_KEY";
  command = "mimocode";
  # D-13 (mimo-v2.5 retired 2026-10-21).
  models = {
    default = "mimo-v2.6-pro";
    opus = "mimo-v2.6-pro";
    sonnet = "mimo-v2.6-pro";
    haiku = "mimo-v2.6-flash";
  };
  catalog = [ "mimo-v2.6-pro" "mimo-v2.6-flash" "mimo-v2.6-pro-ultraspeed" ];
  globs = [ "mimo-*" ];
}
