# checks.<system>.pack-composition (COMP-02, COMP-03).
#
# Pure evaluation: every assertion is computed in Nix from evaluated configs
# (drvPath strings, store-path contexts, option values). No pack derivation is
# ever built by this check; the runCommand only prints precomputed results.
{ inputs, config, ... }:
{
  perSystem = { pkgs, lib, ... }@ps:
    let
      hmModule = inputs.self.homeManagerModules.default;
      manifest = builtins.fromJSON (builtins.readFile (inputs.gsd + "/pack-manifest.json"));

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
      packsOn = {
        programs.shmulcode.gsd.enable = true;
        programs.shmulcode.rea.enable = true;
      };
      packsForcedOff = {
        programs.shmulcode.gsd.enable = lib.mkForce false;
        programs.shmulcode.rea.enable = lib.mkForce false;
      };

      # ---- context detector (explicit names, never a bare infix) ------------
      detRe = ".*-(gsd-claude-config|gsd-cc|rea-agents|rea-mcp|rea-jadx)[^/]*\\.drv";
      surfaceJson = c: builtins.toJSON {
        f = c.config.home.file;
        p = map toString c.config.home.packages;
        s = c.config.programs.agentConfig.settings;
        a = lib.mapAttrs (_: v: if builtins.isAttrs v then (v.data or (toString v)) else toString v)
          c.config.home.activation;
      };
      ctxAll = c: builtins.attrNames (builtins.getContext (surfaceJson c));
      hits = c: builtins.filter (n: builtins.match detRe n != null) (ctxAll c);
      hasHit = c: w: builtins.any (n: lib.hasInfix "-${w}-" n) (hits c);
      pkgNames = c: map (p: p.name or "?") c.config.home.packages;
      relKeys = c: builtins.filter (k: !(lib.hasPrefix "/" k)) (builtins.attrNames c.config.home.file);
      claudeKeys = c: builtins.filter (k: lib.hasPrefix ".claude/" k) (relKeys c);

      # ---- configs ---------------------------------------------------------
      base = mkHome [ ];
      baseInst = mkHome [ probeInst ];
      on = mkHome [ packsOn ];
      onInst = mkHome [ packsOn probeInst ];
      flipped = mkHome [ packsOn packsForcedOff ];
      flippedInst = mkHome [ packsOn packsForcedOff probeInst ];
      masterOff = mkHome [ packsOn { programs.shmulcode.enable = false; } probeInst ];
      reaOnly = mkHome [ { programs.shmulcode.rea.enable = true; } probeInst ];
      reaNoMcp = mkHome [ { programs.shmulcode.rea.enable = true; programs.shmulcode.rea.mcpConfig = false; } probeInst ];
      reaGhidra = mkHome [ { programs.shmulcode.rea.enable = true; programs.shmulcode.rea.ghidra.enable = true; programs.shmulcode.rea.android.enable = true; } ];

      # ---- launcher text: read from the instantiated .drv, no build --------
      launcherOf = c: lib.findFirst (p: (p.name or "") == "probe") null c.config.home.packages;
      drvText = d: d.text or "";
      launcherText = c: let l = launcherOf c; in if l == null then "" else drvText l;
      mcpFile = toString onInst.config.programs.rea.mcpConfigFile;
      mcpFlag = "--mcp-config ${builtins.unsafeDiscardStringContext mcpFile}";
      # drv text stores the script with string escaping; the flag itself has no
      # characters that get escaped, but the args may be quoted, so match on
      # the flag name and the path separately and in order.
      hasFlagWithPath = t:
        lib.hasInfix "--mcp-config" t
        && lib.hasInfix (builtins.unsafeDiscardStringContext mcpFile) t;

      # ---- bare module evaluation (HM throws on failed assertions) ---------
      extLib = import (inputs.home-manager + "/modules/lib/stdlib-extended.nix") lib;
      mkBare = extra: extLib.evalModules {
        specialArgs = { inherit pkgs; };
        modules = [
          {
            options.assertions = lib.mkOption { type = lib.types.listOf lib.types.raw; default = [ ]; };
            options.warnings = lib.mkOption { type = lib.types.listOf lib.types.str; default = [ ]; };
            options.home.file = lib.mkOption { type = lib.types.attrsOf lib.types.raw; default = { }; };
            options.home.packages = lib.mkOption { type = lib.types.listOf lib.types.raw; default = [ ]; };
            options.home.activation = lib.mkOption { type = lib.types.attrsOf lib.types.raw; default = { }; };
            options.home.sessionVariables = lib.mkOption { type = lib.types.attrsOf lib.types.raw; default = { }; };
          }
          inputs.gsd.homeManagerModules.default
          inputs.rea.homeManagerModules.default
          extra
        ];
      };
      failedMsgs = b: map (a: a.message) (builtins.filter (a: !a.assertion) b.config.assertions);
      bareGsd = mkBare { programs.gsd.enable = true; };
      bareRea = mkBare { programs.rea.enable = true; };

      # ---- shmulsidian pack configs (T8) -------------------------------------
      smOn = { programs.shmulcode.shmulsidian.enable = true; };
      smOnHome = mkHome [ smOn probeInst ];
      smNoMcp = mkHome [ smOn { programs.shmulcode.shmulsidian.mcpConfig = false; } probeInst ];
      smForced = mkHome [ smOn { programs.shmulsidian.enable = lib.mkForce false; } probeInst ];
      smMasterOff = mkHome [ smOn { programs.shmulcode.enable = false; } probeInst ];
      smOrder = mkHome [ smOn { programs.shmulcode.providers.probe.extraArgs = [ "--x" ]; } probeInst ];
      smBoth = mkHome [ smOn { programs.shmulcode.rea.enable = true; } probeInst ];
      smNoPackMcp = mkHome [ smOn { programs.shmulsidian.mcpPackage = lib.mkForce null; } probeInst ];
      # standalone factory: the checks.nix shape, packModules = [ ]
      standalone = inputs.home-manager.lib.homeManagerConfiguration {
        inherit pkgs;
        modules = [
          ../tests/composer-stub.nix
          (import ../lib/hm-module.nix { inherit (inputs) nixpkgs; packModules = [ ]; })
          hmBase
          smOn
          probeInst
        ];
      };
      smPath = c: builtins.unsafeDiscardStringContext (toString c.config.programs.shmulsidian.mcpConfigFile);
      reaPath = c: builtins.unsafeDiscardStringContext (toString c.config.programs.rea.mcpConfigFile);
      smFlagWithPath = c: let t = launcherText c; in lib.hasInfix "--mcp-config" t && lib.hasInfix (smPath c) t;

      # ---- shared engine tail (T9, HOST-04, D-11/D-12/D-24) -------------------
      enginesOf = c: c.config.programs.shmulcode.claude.engines;
      engineTexts = c: lib.mapAttrs (_: drvText) (enginesOf c);
      bothEngines = enginesOf smBoth;
      orderedOk = c: t:
        let parts = lib.splitString "--mcp-config" t;
        in builtins.length parts == 3
          && lib.hasInfix (reaPath c) (builtins.elemAt parts 1)
          && lib.hasInfix (smPath c) (builtins.elemAt parts 2);
      reaNoMcpSm = mkHome [ smOn { programs.shmulcode.rea.enable = true; programs.shmulcode.rea.mcpConfig = false; } probeInst ];
      nativeCommon = { programs.shmulcode.common.settings.outputStyle = "X"; };
      nativeWithCommonModel = mkHome [ nativeCommon { programs.shmulcode.common.models.default = "common-model"; } ];
      nativeWithoutModel = mkHome [ nativeCommon ];
      nativeExplicitModel = mkHome [ nativeCommon { programs.shmulcode.common.models.default = "common-model"; programs.shmulcode.providers.anthropic.models.default = "claude-x"; } ];
      engineText = c: id: drvText (enginesOf c).${id};

      sorted = lib.sort (a: b: a < b);
      skillKeys = map (n: ".claude/skills/${n}") manifest.skills;
      has = c: k: builtins.hasAttr k c.config.home.file;
      settingsKeys = c: builtins.attrNames c.config.programs.agentConfig.settings;

      tests = [
        # ---- Test 1: defaults -------------------------------------------
        { name = "T1 defaults: gsd and rea disabled"; ok = !base.config.programs.gsd.enable && !base.config.programs.rea.enable; }
        { name = "T1 defaults: settings empty"; ok = base.config.programs.agentConfig.settings == { }; }
        { name = "T1 defaults: no pack store paths in surface"; ok = hits base == [ ]; }
        { name = "T1 defaults+instances: no pack store paths"; ok = hits baseInst == [ ]; }
        { name = "T1 defaults+instances: settings empty"; ok = baseInst.config.programs.agentConfig.settings == { }; }
        { name = "T1 defaults: no .claude skill links"; ok = claudeKeys base == [ ]; }

        # ---- Test 2: enabled positive control ---------------------------
        { name = "T2 on: detector finds gsd-claude-config"; ok = hasHit on "gsd-claude-config"; }
        { name = "T2 on: detector finds gsd-cc"; ok = hasHit on "gsd-cc"; }
        { name = "T2 on: detector finds rea-agents"; ok = hasHit on "rea-agents"; }
        { name = "T2 on: settings keys == [ gsd ]"; ok = settingsKeys on == [ "gsd" ]; }
        { name = "T2 on: one skill link per manifest skill"; ok = builtins.all (has on) skillKeys; }
        { name = "T2 on: get-shit-done and hooks links"; ok = has on ".claude/get-shit-done" && has on ".claude/hooks"; }
        { name = "T2 on: rea skill link"; ok = has on ".claude/skills/reverse-engineer-anything"; }
        { name = "T2 on: manifest has skills"; ok = manifest.skills != [ ]; }
        { name = "T2 on: rea mcpConfigFile is a store path"; ok = lib.hasPrefix "/nix/store/" (builtins.unsafeDiscardStringContext (toString on.config.programs.rea.mcpConfigFile)); }
        { name = "T2 on: no whole-dir skills entry"; ok = !(has on ".claude/skills"); }

        # ---- Test 3: flip-off leaves nothing ----------------------------
        { name = "T3 flip: home-files drvPath == baseline"; ok = flipped.config.home-files.drvPath == base.config.home-files.drvPath; }
        { name = "T3 flip: activationPackage drvPath == baseline"; ok = flipped.activationPackage.drvPath == base.activationPackage.drvPath; }
        { name = "T3 flip: settings == baseline"; ok = flipped.config.programs.agentConfig.settings == base.config.programs.agentConfig.settings; }
        { name = "T3 flip: surface context names == baseline"; ok = ctxAll flipped == ctxAll base; }
        { name = "T3 flip: no detector hits"; ok = hits flipped == [ ]; }
        { name = "T3 flip+instance: home-files drvPath == instance baseline"; ok = flippedInst.config.home-files.drvPath == baseInst.config.home-files.drvPath; }
        { name = "T3 control: on differs from baseline"; ok = on.config.home-files.drvPath != base.config.home-files.drvPath; }

        # ---- Test 4: independence --------------------------------------
        { name = "T4 instances-only: launcher present"; ok = builtins.elem "probe" (pkgNames baseInst); }
        { name = "T4 instances-only: no pack paths"; ok = hits baseInst == [ ]; }
        { name = "T4 packs-only: pack files present"; ok = has on ".claude/get-shit-done" && hasHit on "rea-agents"; }
        { name = "T4 packs-only: no launcher"; ok = !(builtins.elem "probe" (pkgNames on)); }
        { name = "T4 both: launcher and packs"; ok = builtins.elem "probe" (pkgNames onInst) && hasHit onInst "gsd-claude-config"; }
        { name = "T4 master off: gsd disabled"; ok = !masterOff.config.programs.gsd.enable; }
        { name = "T4 master off: rea disabled"; ok = !masterOff.config.programs.rea.enable; }
        { name = "T4 master off: no launcher"; ok = !(builtins.elem "probe" (pkgNames masterOff)); }
        { name = "T4 master off: no pack paths"; ok = hits masterOff == [ ]; }
        { name = "T4 master off: settings empty"; ok = masterOff.config.programs.agentConfig.settings == { }; }

        # ---- Test 5: launcher plumbing ----------------------------------
        { name = "T5 launcher text found (control)"; ok = launcherText onInst != ""; }
        { name = "T5 rea on: --mcp-config <mcpConfigFile>"; ok = hasFlagWithPath (launcherText onInst); }
        { name = "T5 rea on: no strict-mcp-config"; ok = !(lib.hasInfix "strict-mcp-config" (launcherText onInst)); }
        { name = "T5 rea-only (gsd off): flag present"; ok = hasFlagWithPath (launcherText reaOnly); }
        { name = "T5 rea off: no --mcp-config"; ok = !(lib.hasInfix "--mcp-config" (launcherText baseInst)); }
        { name = "T5 mcpConfig=false: no --mcp-config"; ok = !(lib.hasInfix "--mcp-config" (launcherText reaNoMcp)); }
        { name = "T5 mcpConfig=false: rea still enabled (control)"; ok = reaNoMcp.config.programs.rea.enable; }

        # ---- Test 6: composer-missing negative controls ------------------
        { name = "T6 bare gsd: exactly one failed assertion"; ok = builtins.length (failedMsgs bareGsd) == 1; }
        { name = "T6 bare gsd: message names the composer"; ok = failedMsgs bareGsd != [ ] && lib.hasInfix "programs.gsd requires the spine settings composer" (builtins.head (failedMsgs bareGsd)); }
        { name = "T6 bare rea: zero failed assertions"; ok = failedMsgs bareRea == [ ]; }
        { name = "T6 bare rea: rea enabled (control)"; ok = bareRea.config.programs.rea.enable; }

        # ---- Test 7: ghidra/android passthrough --------------------------
        { name = "T7 ghidra passthrough"; ok = reaGhidra.config.programs.rea.ghidra.enable; }
        { name = "T7 android passthrough"; ok = reaGhidra.config.programs.rea.android.enable; }
        { name = "T7 ghidra package drvPath evaluates (not built)"; ok = lib.hasSuffix ".drv" (toString reaGhidra.config.programs.rea.ghidra.package.drvPath); }
        { name = "T7 default: ghidra off"; ok = !on.config.programs.rea.ghidra.enable; }

        # ---- Test 8: shmulsidian pack ------------------------------------
        { name = "T8 on: programs.shmulsidian.enable"; ok = smOnHome.config.programs.shmulsidian.enable; }
        { name = "T8 on: --mcp-config <mcpConfigFile>"; ok = smFlagWithPath smOnHome; }
        { name = "T8 on: no strict-mcp-config"; ok = !(lib.hasInfix "strict-mcp-config" (launcherText smOnHome)); }
        { name = "T8 off (control): pack disabled"; ok = !baseInst.config.programs.shmulsidian.enable; }
        { name = "T8 off (control): no --mcp-config"; ok = !(lib.hasInfix "--mcp-config" (launcherText baseInst)); }
        { name = "T8 mcpConfig=false: pack still enabled (control)"; ok = smNoMcp.config.programs.shmulsidian.enable; }
        { name = "T8 mcpConfig=false: no --mcp-config"; ok = !(lib.hasInfix "--mcp-config" (launcherText smNoMcp)); }
        { name = "T8 order: instance extraArgs before the flag"; ok =
            let parts = lib.splitString "--mcp-config" (launcherText smOrder);
            in builtins.length parts == 2 && lib.hasInfix "--x" (builtins.head parts); }
        { name = "T8 both packs: rea flag then shmulsidian flag"; ok =
            let t = launcherText smBoth;
                n = lib.length (lib.splitString "--mcp-config" t) - 1;
                beforeSm = builtins.head (lib.splitString (smPath smBoth) t);
            in n == 2 && lib.hasInfix (reaPath smBoth) beforeSm; }
        { name = "T8 mkForce false wins over the bridge"; ok = !smForced.config.programs.shmulsidian.enable; }
        { name = "T8 mkForce false: no flag"; ok = !(lib.hasInfix "--mcp-config" (launcherText smForced)); }
        { name = "T8 master off: pack disabled"; ok = !smMasterOff.config.programs.shmulsidian.enable; }
        { name = "T8 master off: no launcher flag"; ok = !(lib.hasInfix "--mcp-config" (launcherText smMasterOff)); }
        { name = "T8 standalone factory evaluates with the option set"; ok = (builtins.tryEval (standalone.config.home-files.drvPath)).success; }
        { name = "T8 standalone factory: no flag"; ok = !(lib.hasInfix "--mcp-config" (launcherText standalone)); }
        { name = "T8 mcpPackage null (aarch64 shape): evaluates"; ok = (builtins.tryEval smNoPackMcp.config.home-files.drvPath).success; }
        { name = "T8 mcpPackage null: mcpConfigFile null"; ok = smNoPackMcp.config.programs.shmulsidian.mcpConfigFile == null; }
        { name = "T8 mcpPackage null: no flag"; ok = !(lib.hasInfix "--mcp-config" (launcherText smNoPackMcp)); }

        # ---- Test 9: one shared tail on every engine (HOST-04) -------------
        { name = "T9 engines exist incl. native anthropic"; ok = builtins.attrNames bothEngines == [ "anthropic" "deepseek" "xiaomi" "zai" ]; }
        { name = "T9 every engine: rea flag then shmulsidian flag, in order"; ok = builtins.all (orderedOk smBoth) (builtins.attrValues (engineTexts smBoth)); }
        { name = "T9 every engine: no strict-mcp-config"; ok = builtins.all (t: !(lib.hasInfix "strict-mcp-config" t)) (builtins.attrValues (engineTexts smBoth)); }
        { name = "T9 rea mcpConfig=false: rea path absent from every engine"; ok = builtins.all (t: !(lib.hasInfix (reaPath reaNoMcpSm) t)) (builtins.attrValues (engineTexts reaNoMcpSm)); }
        { name = "T9 rea mcpConfig=false: shmulsidian flag still present (control)"; ok = builtins.all (t: lib.hasInfix (smPath reaNoMcpSm) t) (builtins.attrValues (engineTexts reaNoMcpSm)); }
        { name = "T9 master off: claude.package still evaluates"; ok = (builtins.tryEval smMasterOff.config.programs.shmulcode.claude.package.drvPath).success; }
        { name = "T9 master off: nothing from shmulcode installed"; ok = !(builtins.elem "claude" (pkgNames smMasterOff)); }
        { name = "T9 native: common.models.default does not change the engine"; ok = engineText nativeWithCommonModel "anthropic" == engineText nativeWithoutModel "anthropic"; }
        { name = "T9 native: settings file exists (control)"; ok = lib.hasInfix "--settings" (engineText nativeWithoutModel "anthropic"); }
        { name = "T9 native: explicit providers.anthropic.models.default changes it"; ok = engineText nativeExplicitModel "anthropic" != engineText nativeWithoutModel "anthropic"; }
        # D-25 (WR-06): a non-enabled registry engine gets common settings only;
        # common.models.default (possibly another provider's model) never reaches it.
        { name = "T9 non-enabled engine: common.models.default does not change it (D-25)"; ok = engineText nativeWithCommonModel "zai" == engineText nativeWithoutModel "zai"; }
        { name = "T9 non-enabled engine: common settings reach it (control)"; ok = engineText nativeWithoutModel "zai" != engineText (mkHome [ ]) "zai" && lib.hasInfix "--settings" (engineText nativeWithoutModel "zai"); }
        { name = "T9 non-enabled engine: no settings file without common settings"; ok = !(lib.hasInfix "--settings" (engineText (mkHome [ ]) "zai")); }
      ];

      failures = map (t: t.name) (builtins.filter (t: !t.ok) tests);
      nc = builtins.unsafeDiscardStringContext;
      report = nc (lib.concatStringsSep "\n" (map (n: "FAIL: ${n}") failures));
      okLine = nc "ok: ${toString (builtins.length tests)} pack-composition assertions passed";
    in
    {
      checks.pack-composition = pkgs.runCommand "shmulcode-pack-composition" { } ''
        ${if failures == [ ] then ''
          echo ${lib.escapeShellArg okLine} > $out
        '' else ''
          printf '%s\n' ${lib.escapeShellArg report} >&2
          exit 1
        ''}
      '';
    };
}
