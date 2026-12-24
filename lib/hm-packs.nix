# lib/hm-packs.nix — pack composition options for the shmulcode HM module.
#
# Imported by lib/hm-module.nix. It only adds options and mkDefault wiring.
# The pack modules themselves (programs.gsd / programs.rea / programs.shmulsidian) are supplied by the
# flake through the factory's `packModules` argument; when they are absent
# (modules/checks.nix builds the factory with `packModules = [ ]`) the guarded
# config below is skipped so the standalone module still evaluates.
#
# This file never references the spine settings composer: shmulcode must not
# enable or configure it (the gsd pack asserts clearly if it is missing).
{ config, lib, options, ... }:
let
  cfg = config.programs.shmulcode;
in
{
  options.programs.shmulcode = {
    gsd.enable = lib.mkEnableOption ''
      the GSD pack (`programs.gsd`). Off by default and independent of
      `programs.shmulcode.providers`. Implemented with `lib.mkDefault`, so a
      host can still override `programs.gsd.enable` directly. Gated by the
      master `programs.shmulcode.enable`
    '';

    rea = {
      enable = lib.mkEnableOption ''
        the REA pack (`programs.rea`). Off by default and independent of
        `programs.shmulcode.providers`. Implemented with `lib.mkDefault`, so a
        host can still override `programs.rea.enable` directly. Gated by the
        master `programs.shmulcode.enable`
      '';
      ghidra.enable = lib.mkEnableOption "REA's Ghidra provider (`programs.rea.ghidra.enable`)";
      android.enable = lib.mkEnableOption "REA's Android (JADX) provider (`programs.rea.android.enable`)";
      mcpConfig = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          When `programs.rea.enable` is true, append
          `--mcp-config <programs.rea.mcpConfigFile>` to every enabled
          instance's launcher arguments. `--strict-mcp-config` is never passed,
          so shmulsidian and user-level MCP servers keep working alongside rea.
        '';
      };
    };

    shmulsidian = {
      enable = lib.mkEnableOption ''
        the shmulsidian pack (`programs.shmulsidian`). Off by default and
        independent of `programs.shmulcode.providers`. Implemented with
        `lib.mkDefault`, so a host can still override
        `programs.shmulsidian.enable` directly. Gated by the master
        `programs.shmulcode.enable`
      '';
      mcpConfig = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          When `programs.shmulsidian.enable` is true, append
          `--mcp-config <programs.shmulsidian.mcpConfigFile>` to every enabled
          instance's launcher arguments (after any rea flag). No flag is added
          when `mcpConfigFile` is null (aarch64-linux). `--strict-mcp-config` is
          never passed, so rea and user-level MCP servers keep working.
        '';
      };
    };
  };

  # Guarded: the pack options only exist when the flake passed packModules.
  config = lib.mkMerge [
    (lib.optionalAttrs (options.programs ? gsd) {
      programs.gsd.enable = lib.mkDefault (cfg.enable && cfg.gsd.enable);
    })
    (lib.optionalAttrs (options.programs ? rea) {
      programs.rea.enable = lib.mkDefault (cfg.enable && cfg.rea.enable);
      programs.rea.ghidra.enable = lib.mkDefault cfg.rea.ghidra.enable;
      programs.rea.android.enable = lib.mkDefault cfg.rea.android.enable;
    })
    (lib.optionalAttrs (options.programs ? shmulsidian) {
      # mkIf, not an unconditional value: another bridge (hermes-shmulsidian) may also reach
      # programs.shmulsidian.enable, and two mkDefault values (true vs false) would conflict.
      programs.shmulsidian.enable = lib.mkIf (cfg.enable && cfg.shmulsidian.enable) (lib.mkDefault true);
    })
  ];
}
