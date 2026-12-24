# checks.<system>.claudium-integration
#
# Owner decision 2026-12-24: claudium reaches the model through the host's
# global CLAUDE.md, never through `--append-system-prompt`. This check proves:
#  - programs.shmulcode.claudium.enable defaults to false and adds nothing;
#  - enabling installs the claudium binary + ~/.claude/skills/claudium;
#  - enabling changes NO launcher and NOT the dispatcher (their derivations are
#    identical on vs off), so `claude` passthrough stays byte-exact;
#  - nothing writes ~/.claude/CLAUDE.md or claudium.md; the fragment is exposed
#    read-only for the host to compose.
{ inputs, ... }:
{
  perSystem = { pkgs, lib, system, ... }:
    let
      hmModule = inputs.self.homeManagerModules.default;

      stubClaude = pkgs.writeShellApplication {
        name = "claude";
        text = ''echo "STUB-ARGV: $*"'';
      };

      hmBase = {
        home.username = "shmulcode-hm-test";
        home.homeDirectory = "/home/shmulcode-hm-test";
        home.stateVersion = "26.11";
        home.enableNixpkgsReleaseCheck = false;
        programs.man.enable = false;
        xdg.mime.enable = false;
        manual.manpages.enable = false;
      };

      mkHome = extra: inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [ ../tests/composer-stub.nix hmModule hmBase ] ++ extra;
      };

      probeInst = {
        programs.shmulcode.providers.probe = {
          enable = true;
          envFile = "/run/agenix/probe-env";
          package = stubClaude;
        };
      };
      clOn = {
        programs.shmulcode.claudium.enable = true;
        programs.shmulcode.claudium.claudePackage = stubClaude;
      };

      nc = builtins.unsafeDiscardStringContext;
      snippet = inputs.claudium.lib.claudeMdSnippet;
      isClaudium = p: lib.hasPrefix "claudium" (p.name or "");
      nonClaudium = c: builtins.filter (p: !isClaudium p) c.config.home.packages;
      drvs = c: map (p: nc p.drvPath) (nonClaudium c);
      dispatcher = c: nc c.config.programs.shmulcode.claude.package.drvPath;
      has = c: k: builtins.hasAttr k c.config.home.file;
      hasClaudium = c: builtins.any isClaudium c.config.home.packages;
      failedMsgs = c: map (a: a.message) (builtins.filter (a: !a.assertion) c.config.assertions);

      off = mkHome [ probeInst ];
      on = mkHome [ clOn probeInst ];
      masterOff = mkHome [ clOn probeInst { programs.shmulcode.enable = false; } ];

      claudiumStub = inputs.claudium.packages.${system}.claudium.override { claudePackage = stubClaude; };

      tests = [
        { name = "CL1 default is false"; ok = off.config.programs.shmulcode.claudium.enable == false; }
        { name = "CL2 off: no skill link"; ok = !(has off ".claude/skills/claudium"); }
        { name = "CL3 off: claudium not in home.packages"; ok = !(hasClaudium off); }
        { name = "CL4 on: claudium binary in home.packages"; ok = hasClaudium on; }
        { name = "CL5 on: skill link"; ok = has on ".claude/skills/claudium"; }
        { name = "CL6 on: no failed assertion"; ok = failedMsgs on == [ ]; }
        { name = "CL7 on/off: launchers identical (no append-system-prompt argv)"; ok = drvs on == drvs off && drvs on != [ ]; }
        { name = "CL8 on/off: dispatcher identical (passthrough byte-exact)"; ok = dispatcher on == dispatcher off; }
        { name = "CL9 on: no ~/.claude/CLAUDE.md or claudium.md written"; ok = !(has on ".claude/CLAUDE.md") && !(has on ".claude/claudium.md"); }
        { name = "CL10 on: skill is the only new .claude entry"; ok =
            lib.subtractLists (builtins.attrNames off.config.home.file) (builtins.attrNames on.config.home.file)
            == [ ".claude/skills/claudium" ]; }
        { name = "CL11 fragment is claudium's snippet"; ok = on.config.programs.shmulcode.claudium.claudeMdFragment == snippet && snippet != ""; }
        { name = "CL12 fragment exposed even when off (host composes)"; ok = off.config.programs.shmulcode.claudium.claudeMdFragment == snippet; }
        { name = "CL13 master off: no skill, no package"; ok = !(has masterOff ".claude/skills/claudium") && !(hasClaudium masterOff); }
        { name = "CL14 claudePackage defaults to the flake-pinned claude-code"; ok =
            lib.hasInfix "claude-code" (mkHome [ { programs.shmulcode.claudium.enable = true; } probeInst ]).config.programs.shmulcode.claudium.claudePackage.name; }
      ];

      failures = map (t: t.name) (builtins.filter (t: !t.ok) tests);
      report = nc (lib.concatStringsSep "\n" (map (n: "FAIL: ${n}") failures));
      okLine = nc "ok: ${toString (builtins.length tests)} claudium-integration assertions passed";
    in
    {
      checks.claudium-integration = pkgs.runCommand "shmulcode-claudium-integration" { } ''
        ${if failures == [ ] then ''
          echo ${lib.escapeShellArg okLine}
        '' else ''
          printf '%s\n' ${lib.escapeShellArg report} >&2
          exit 1
        ''}
        grep -q '${stubClaude}/bin/claude' '${claudiumStub}/bin/claudium' \
          || { echo "FAIL: stub claude path not baked into claudium" >&2; exit 1; }
        echo ok > $out
      '';
    };
}
