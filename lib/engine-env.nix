# Shared public engine env (D-20, D-21, D-22, D-42). Used by the flake engines
# (lib/mk-instance-launchers.nix) AND the Home Manager launchers' modelEnv, so
# base URL, tier vars, FABLE and the subagent default are identical in both.
# Only lib.filterAttrs/optionalAttrs: the HM consumer's nixpkgs may be older.
{ lib }:
rec {
  # t: { opus sonnet haiku subagent } raw strings or null.
  # Fallback: haiku -> sonnet -> opus, sonnet -> opus; FABLE = opus tier;
  # subagent = explicit else the (resolved) sonnet tier.
  tierEnv = t:
    let
      opus = t.opus or null;
      sonnet = if (t.sonnet or null) != null then t.sonnet else opus;
      haiku = if (t.haiku or null) != null then t.haiku else sonnet;
      subagent = if (t.subagent or null) != null then t.subagent else sonnet;
    in
    lib.filterAttrs (_: v: v != null) {
      ANTHROPIC_DEFAULT_OPUS_MODEL = opus;
      ANTHROPIC_DEFAULT_SONNET_MODEL = sonnet;
      ANTHROPIC_DEFAULT_HAIKU_MODEL = haiku;
      ANTHROPIC_DEFAULT_FABLE_MODEL = opus;
      CLAUDE_CODE_SUBAGENT_MODEL = subagent;
    };

  ofRegistryEntry = p:
    lib.optionalAttrs ((p.baseUrl or null) != null) { ANTHROPIC_BASE_URL = p.baseUrl; }
    // tierEnv p.models;
}
