# Native Claude Code subscription (no gateway, no key file).
# `native` is the allowlist data (D-09) the collision guard uses to keep
# foreign model ids/globs from shadowing native aliases or claude-* ids.
# The usage entry for `anthropic` is written only by usage/statusline.sh (Plan 03).
{
  description = "anthropic — native Claude Code subscription (no gateway, no key file)";
  models = { };
  native = {
    aliases = [ "default" "best" "fable" "sonnet" "opus" "haiku" "opusplan" ];
    prefix = "claude-";
    oneM = true;
  };
}
