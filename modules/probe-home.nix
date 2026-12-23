# packages.<system>.pack-probe-home-{on,off}: a ready-to-use fake home built
# from the composed Home Manager output WITHOUT activation, consumed by
# tests/pack-probe.sh. `home-files` is the exact symlink tree activation would
# link; settings.json is rendered here from the composed fragments (stub
# composer) plus a probe-only SessionStart hook.
{ inputs, ... }:
{
  perSystem = { pkgs, lib, ... }:
    let
      hmBase = {
        home.username = "probe";
        home.homeDirectory = "/home/probe";
        home.stateVersion = "26.11";
        home.enableNixpkgsReleaseCheck = false;
        programs.man.enable = false;
        xdg.mime.enable = false;
        manual.manpages.enable = false;
      };

      probeHook = {
        hooks = [{ type = "command"; command = "echo started >> \"$PROBE_MARKER\""; }];
      };

      mkProbe = name: packsOn:
        let
          cfg = inputs.home-manager.lib.homeManagerConfiguration {
            inherit pkgs;
            modules = [
              ../tests/composer-stub.nix
              inputs.self.homeManagerModules.default
              hmBase
              {
                programs.shmulcode = {
                  enable = true;
                  providers.probe = { enable = true; envFile = null; extraEnv.ANTHROPIC_BASE_URL = "https://probe.test/anthropic"; };
                  gsd.enable = packsOn;
                  rea.enable = packsOn;
                };
              }
            ];
          };
          merged = lib.foldl' lib.recursiveUpdate { }
            (lib.attrValues cfg.config.programs.agentConfig.settings);
          # lists are replaced by recursiveUpdate: concatenate SessionStart explicitly
          settings = merged // {
            hooks = (merged.hooks or { }) // {
              SessionStart = (merged.hooks.SessionStart or [ ]) ++ [ probeHook ];
            };
          };
          launcher = lib.findFirst (p: lib.getName p == "probe")
            (throw "pack-probe: launcher 'probe' not in home.packages")
            cfg.config.home.packages;
          settingsFile = pkgs.writeText "probe-settings.json" (builtins.toJSON settings);
          manifest = inputs.gsd + "/pack-manifest.json";
        in
        pkgs.runCommand name { } ''
          mkdir -p $out/claude-config $out/bin
          ln -s ${cfg.config.home-files} $out/home-files
          cp ${settingsFile} $out/claude-config/settings.json
          ln -s ${launcher}/bin/probe $out/bin/probe
          cp ${manifest} $out/manifest.json
        '';
    in
    {
      packages.pack-probe-home-on = mkProbe "pack-probe-home-on" true;
      packages.pack-probe-home-off = mkProbe "pack-probe-home-off" false;
    };
}
