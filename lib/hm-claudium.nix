# lib/hm-claudium.nix — programs.shmulcode.claudium.*
#
# `import ./hm-claudium.nix { claudium = <claudium flake or null>; }` returns a
# Home Manager module. claudium = null is the standalone/checks shape: enabling
# then fails an assertion instead of evaluating a missing package.
#
# Owner decision (2026-12-24): claudium's one-line pointer reaches the model via
# the host's global CLAUDE.md, NEVER via `--append-system-prompt`. This module
# therefore touches no launcher argv, writes no ~/.claude/CLAUDE.md and no
# ~/.claude/claudium.md; it exposes the fragment for the host to compose.
{ claudium }:
{ config, lib, pkgs, ... }:
let
  cfg = config.programs.shmulcode.claudium;
  system = pkgs.stdenv.hostPlatform.system;
  have = claudium != null && claudium.packages ? ${system};
in
{
  options.programs.shmulcode.claudium = {
    enable = lib.mkEnableOption "claudium (dedicated Chromium driven by Claude Code): installs the binary and the claudium skill";

    claudePackage = lib.mkOption {
      type = lib.types.package;
      default = config.programs.shmulcode.claudeCodePackage;
      defaultText = lib.literalMD "`programs.shmulcode.claudeCodePackage` (the flake-pinned claude-code)";
      description = "The claude baked into claudium's native-host shim.";
    };

    package = lib.mkOption {
      type = lib.types.nullOr lib.types.package;
      default =
        if have
        then claudium.packages.${system}.claudium.override { claudePackage = cfg.claudePackage; }
        else null;
      defaultText = lib.literalMD "claudium from the claudium input, built with `claudePackage`";
      description = "The claudium package put on PATH when enabled.";
    };

    claudeMdFragment = lib.mkOption {
      type = lib.types.str;
      readOnly = true;
      default = if claudium != null then claudium.lib.claudeMdSnippet else "";
      description = ''
        claudium's one-line CLAUDE.md pointer (no trailing newline). Read-only:
        the host composes it into the global CLAUDE.md when
        `programs.shmulcode.claudium.enable` is set. shmulcode never writes
        ~/.claude/CLAUDE.md and never passes it with `--append-system-prompt`.
      '';
    };
  };

  config = lib.mkIf (config.programs.shmulcode.enable && cfg.enable) {
    home.packages = lib.optional (cfg.package != null) cfg.package;

    # One directory link per skill, like every other skill: the rest of the
    # Nix-managed ~/.claude tree is untouched.
    home.file = lib.optionalAttrs have {
      ".claude/skills/claudium".source = "${claudium.packages.${system}.claudium-skill}/claudium";
    };

    assertions = [{
      assertion = cfg.package != null;
      message = "programs.shmulcode.claudium: no claudium package for system ${system} (claudium input missing or unsupported system); set programs.shmulcode.claudium.package or disable the option";
    }];
  };
}
