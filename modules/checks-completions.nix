# checks.completions: bash and zsh completion proven at function level (D-20).
# The expected word sets are recomputed by jq from the listing JSON, so a
# drifting generator or template fails here. Real TAB is human UAT.
{ ... }:
{
  perSystem = { pkgs, lib, config, ... }:
    let
      table = import ../lib/provider-table.nix {
        inherit lib;
        registry = import ../lib/providers.nix { inherit lib; };
      };
      listing = import ../lib/models-listing.nix { inherit lib; } table;
      listingFile = pkgs.writeText "completions-listing.json" (builtins.toJSON listing);

      # WR-05: every real provider's subagent tier is null, so "subagent is never
      # offered" cannot fail against the real table. Render completions from an
      # override table with a non-null zai subagent tier (same spec as
      # checks.machine-interface's override listing).
      mi = import ../tests/machine-interface-cases.nix;
      reg = import ../lib/providers.nix { inherit lib; };
      overrideReg = reg // {
        zai = reg.zai // {
          models = reg.zai.models // { subagent = mi.overrideSpec.zaiSubagent; };
        };
      };
      overrideListing = import ../lib/models-listing.nix { inherit lib; }
        (import ../lib/provider-table.nix { inherit lib; registry = overrideReg; });
      overrideListingFile = pkgs.writeText "completions-override-listing.json" (builtins.toJSON overrideListing);
      overrideCompletions = import ../lib/completions.nix { inherit pkgs; listing = overrideListing; };
    in
    {
      checks.completions = pkgs.runCommand "shmulcode-completions-check"
        {
          nativeBuildInputs = [ pkgs.bash pkgs.zsh pkgs.shellcheck pkgs.jq pkgs.coreutils pkgs.gnugrep pkgs.gnused ];
          PKG = config.packages.shmulcode;
          LISTING = listingFile;
          ARGS_SH = ../dispatch/args.sh;
          OVR_PKG = overrideCompletions;
          OVR_LISTING = overrideListingFile;
        }
        ''
          set -euo pipefail
          # the built admin must print the very listing the completions use
          env -i PATH="$PATH" HOME="$TMPDIR" "$PKG/bin/shmulcode" models --json \
            | jq -S . > "$TMPDIR/admin-listing.json"
          jq -S . "$LISTING" > "$TMPDIR/expected-listing.json"
          diff "$TMPDIR/admin-listing.json" "$TMPDIR/expected-listing.json" \
            || { echo "FAIL: models --json differs from the completion listing" >&2; exit 1; }
          bash ${../tests/completions-check.sh}
          touch $out
        '';
    };
}
