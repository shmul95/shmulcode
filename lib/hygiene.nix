# Shared launcher hygiene fragment (D-18, D-19, D-37).
#
# Every engine (and the native anthropic engine) drops ambient provider routing
# env from ONE place. The CLAUDE_CODE_USE_* routing vars are an EXPLICIT list:
# the glob `CLAUDE_CODE_USE_<star>` is forbidden because it would also wipe
# unrelated flags (POWERSHELL_TOOL, NATIVE_FILE_SEARCH, COWORK_PLUGINS, CCR_V2).
# SHMULCODE_* is never touched. Re-run the binary var-name probe on every claude
# pin bump (assumption A4): a new routing USE var must be added to this list.
{ lib }:
let
  routingUseVars = [
    "CLAUDE_CODE_USE_BEDROCK"
    "CLAUDE_CODE_USE_VERTEX"
    "CLAUDE_CODE_USE_FOUNDRY"
    "CLAUDE_CODE_USE_GATEWAY"
    "CLAUDE_CODE_USE_MANTLE"
    "CLAUDE_CODE_USE_ANTHROPIC_AWS"
    "CLAUDE_CODE_USE_ANTHROPIC_GOOGLE_CLOUD"
  ];
in
{
  inherit routingUseVars;
  text = { native ? false }: ''
    for __v in "''${!ANTHROPIC_@}"; do unset -- "$__v"; done
    unset __v
    unset -v ${lib.concatStringsSep " " routingUseVars} CLAUDE_CODE_SUBAGENT_MODEL
    ${lib.optionalString native "unset -v CLAUDE_CODE_AUTO_MODE_SERVER"}
  '';
}
