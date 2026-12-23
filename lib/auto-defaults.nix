# lib/auto-defaults.nix — default `--model auto` configuration (Phase 17).
# ONE source for the flake table (lib/provider-table.nix) and the Home Manager
# option defaults (lib/hm-module.nix), so they cannot drift. dispatch/resolve.jq
# carries an equal built-in fallback for tables that predate the `auto` block.
#
#   chain       provider ids in preference order; the first one with headroom wins.
#   thresholds  window name -> percent; a provider is OVER when a window's pct >= its
#               threshold (so "5h" = 90 means OK only below 90%).
{
  chain = [ "anthropic" "zai" "deepseek" ];
  thresholds = {
    "5h" = 90;
    "7d" = 95;
  };
}
