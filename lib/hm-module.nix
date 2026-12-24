# lib/hm-module.nix — Home Manager module factory.
#
# Shape: `import ./hm-module.nix { inherit nixpkgs; supportedSystems = [...]; }`
# returns a normal Home Manager module. The closure holds the FLAKE's nixpkgs,
# so consumers never need `allowUnfree` for claude-code; writeShellApplication
# and coreutils still come from the consumer's `pkgs`.
#
# This is the HM path (it runs inside the consumer's evaluation, not inside
# flake-parts' perSystem), so it instantiates the flake's nixpkgs itself with
# the SAME narrowly scoped predicate as modules/pkgs.nix. Never widen it.
#
# SECURITY: `envFile` is a path STRING only. The module never reads it, and
# no value ever crosses into the store or a derivation.
{ nixpkgs
, supportedSystems ? [ "x86_64-linux" "aarch64-linux" ]
, shmulcodePackages ? { }   # retained for call-site compatibility; the admin is no longer taken from it
, packModules ? [ ]       # pack HM modules the flake composes (gsd, rea, shmulsidian); empty keeps standalone/checks factories working
}:
{ config, lib, options, pkgs, ... }:
let
  mkLauncher = import ./mk-launcher.nix;
  resolver = import ./resolve-env-file.nix { inherit lib; };

  cfg = config.programs.shmulcode;
  system = pkgs.stdenv.hostPlatform.system;

  # The admin command is built by the same builder as the flake package, with
  # the HM-merged provider table and the baked credential paths of enabled
  # providers (keyFile, else envFile, else null = runtime default), so `models`
  # and `resolve` agree with the launch. A provider that is not enabled has no entry.
  adminCredentials = lib.mapAttrs (_: i: if i.keyFile != null then i.keyFile else i.envFile)
    (lib.filterAttrs (id: _: registry ? ${id}) enabled);
  adminPackage = import ./mk-admin.nix {
    inherit pkgs;
    providerTable = providerTableData;
    credentials = adminCredentials;
  };

  # Flake-pinned claude: the only unfree allowance, exactly as in modules/pkgs.nix.
  flakePkgs =
    if builtins.elem system supportedSystems
    then import nixpkgs {
      inherit system;
      config.allowUnfreePredicate = p: builtins.elem (lib.getName p) [ "claude-code" ];
    }
    else null;

  defaultPackage =
    if flakePkgs == null
    then throw
      "shmulcode: no flake-pinned claude-code for system \"${system}\"; supported: ${lib.concatStringsSep ", " supportedSystems}. Override programs.shmulcode.claudeCodePackage with a claude-code derivation for this system."
    else flakePkgs.claude-code;

  # Input-validation gates. Every value below is interpolated into generated
  # shell or a derivation name, so reject anything outside a strict allowlist
  # BEFORE it reaches mkLauncher (Pitfall 9).
  nameSafe = n: builtins.match "[A-Za-z0-9][A-Za-z0-9._-]*" n != null;
  varSafe = v: builtins.match "[A-Za-z_][A-Za-z0-9_]*" v != null;
  # WR-03: no `~` — the baked value is double-quoted, so tilde never expands
  # and the wrapper would exit 78 with a confusing path.
  pathSafe = p: builtins.match "[A-Za-z0-9_./+{}$:@-]+" p != null;
  flatVars = vs: lib.concatMap (v: if builtins.isList v then v else [ v ]) vs;

  instanceNames = builtins.attrNames cfg.providers;
  instanceValues = builtins.attrValues cfg.providers;
  # anthropic (native subscription) is never a launcher (D-05).
  enabled = lib.filterAttrs (n: i: i.enable && nativeOf n == null) cfg.providers;
  enabledValues = builtins.attrValues enabled;

  # ---- provider registry + common selector (providers/*.nix) ----
  registry = import ./providers.nix { inherit lib; };
  autoDefaults = import ./auto-defaults.nix;
  # Window names the usage writers emit (usage/statusline.sh, usage/refresh.sh);
  # a threshold under any other key would never match (review WR-03).
  autoWindows = [ "5h" "7d" ];

  # One option per model-selector slot; null = "not set at this level".
  modelsOptions = lib.genAttrs [ "default" "opus" "sonnet" "haiku" "subagent" ] (slot:
    lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description =
        {
          default = "Selected model: settings.json `model` (what a session starts on).";
          opus = "Model id the `opus` alias resolves to (ANTHROPIC_DEFAULT_OPUS_MODEL).";
          sonnet = "Model id the `sonnet` alias resolves to (ANTHROPIC_DEFAULT_SONNET_MODEL).";
          haiku = "Model id the `haiku` alias resolves to, also used for background work (ANTHROPIC_DEFAULT_HAIKU_MODEL).";
          subagent = "Default model for subagents (CLAUDE_CODE_SUBAGENT_MODEL).";
        }.${slot};
    });
  jsonType = (pkgs.formats.json { }).type;
  providerOf = id: _i: registry.${id} or null;
  nativeOf = id: (registry.${id} or { native = null; }).native;
  defaultCommandOf = id: registry.${id}.command or id;

  # Model selector. Precedence per slot: instance > provider > common.
  modelSlots = [ "default" "opus" "sonnet" "haiku" "subagent" ];
  pick = slot: instanceName: i:
    let
      p = providerOf instanceName i;
      candidates = [ i.models.${slot} ]
        ++ lib.optional (p != null) p.models.${slot}
        ++ [ cfg.common.models.${slot} ];
    in lib.findFirst (v: v != null) null candidates;

  # Slots that are environment variables (aliases + subagent default). The
  # `default` slot is the settings.json `model` key instead.
  modelEnv = instanceName: i:
    (import ./engine-env.nix { inherit lib; }).tierEnv {
      opus = pick "opus" instanceName i;
      sonnet = pick "sonnet" instanceName i;
      haiku = pick "haiku" instanceName i;
      subagent = pick "subagent" instanceName i;
    }; # Phase 19 D-22: shared tier fallback + subagent default

  # Everything public a provider contributes to the launcher environment.
  providerEnv = instanceName: i:
    let p = providerOf instanceName i;
    in (lib.optionalAttrs (p != null && p.baseUrl != null) { ANTHROPIC_BASE_URL = p.baseUrl; })
      // modelEnv instanceName i;

  # settings.json content (docs: `model`, `availableModels`, `env`, ...).
  # Merge order: common < provider < instance, then the typed `model` slot.
  settingsOf = instanceName: i:
    let
      p = providerOf instanceName i;
      def = pick "default" instanceName i;
    in lib.foldl' lib.recursiveUpdate { } [
      cfg.common.settings
      (if p != null then p.settings else { })
      i.settings
      (lib.optionalAttrs (def != null) { model = def; })
    ];

  settingsArgs = instanceName: i:
    let s = settingsOf instanceName i;
    in lib.optionals (s != { }) [
      "--settings"
      "${pkgs.writeText "shmulcode-${instanceName}-settings.json" (builtins.toJSON s)}"
    ];

  # ---- usage manifest (public data + key-file PATHS only) ----
  # provider usage block with the instance override merged over it
  usageOf = n: i:
    let p = providerOf n i;
        base = if p != null then p.usage else null;
    in if base == null && i.usage == { } then null
       else lib.recursiveUpdate (if base == null then { } else base) i.usage;
  usageInstances = lib.filterAttrs
    (n: i: usageOf n i != null && (i.keyFile != null || i.envFile != null))
    enabled;
  usageManifest = pkgs.writeText "shmulcode-usage-manifest.json" (builtins.toJSON {
    providers = lib.mapAttrs
      (n: i:
        let p = providerOf n i;
        in {
          keyFile = if i.keyFile != null then i.keyFile else i.envFile;
          keyVar = if p != null then p.keyVar else "ANTHROPIC_API_KEY";
          authVar = if p != null then p.authVar else "ANTHROPIC_API_KEY";
          usage = usageOf n i;
        })
      usageInstances;
  });
  usagePkgs = import ./usage-package.nix { inherit pkgs; manifest = usageManifest; };

  # ---- catalog JSON (public data only; Phase 16 + scripts/probe-models.sh input) ----
  collisions = (import ./collisions.nix { inherit lib; }).mk registry.anthropic.native;
  baseCatalog = import ./catalog.nix { inherit lib registry; };
  toEntry = e: { id = lib.removeSuffix "[1m]" e; oneM = lib.hasSuffix "[1m]" e; };
  catalogData = baseCatalog // {
    providers = lib.mapAttrs
      (id: cp:
        let i = cfg.providers.${id} or null;
        in if i == null || !i.enable then cp
        else cp // {
          tiers = lib.genAttrs modelSlots (slot: pick slot id i);
          models = cp.models ++ map toEntry i.extraModels;
        })
      baseCatalog.providers;
  };
  catalogFile = pkgs.writeText "shmulcode-catalog.json" (builtins.toJSON catalogData);

  # ---- provider table JSON (resolver input, public data only; Phase 16) ----
  # Same builder as the flake side (modules/provider-table.nix) applied to the
  # MERGED registry: per-instance tier overrides (pick) + extraModels, exactly
  # like catalogData above, so launch/resolve/completions can never drift
  # (one builder, two renderers). Ad-hoc instance ids are not registry rows —
  # same rule as the catalog.
  mergedRegistry = lib.mapAttrs
    (pid: p:
      let i = cfg.providers.${pid} or null;
      in if i == null || !i.enable then p
      else p // {
        models = lib.genAttrs modelSlots (slot: pick slot pid i);
        catalog = p.catalog ++ map toEntry i.extraModels;
      })
    registry;
  providerTableData = import ./provider-table.nix {
    inherit lib;
    registry = mergedRegistry;
    auto = { chain = cfg.auto.chain; thresholds = cfg.auto.thresholds; };
  };
  providerTableFile = pkgs.writeText "shmulcode-provider-table.json" (builtins.toJSON providerTableData);

  # ---- shared launcher tail (D-11/D-12) ----
  # REA pack contract: pass its MCP config via --mcp-config WITHOUT
  # --strict-mcp-config. `options.programs ? rea` guards the checks factory
  # (packModules = [ ]) where programs.rea does not exist. shmulsidian follows
  # rea, same contract.
  packArgs =
    lib.optionals (cfg.rea.mcpConfig && (options.programs ? rea) && config.programs.rea.enable)
      [ "--mcp-config" "${config.programs.rea.mcpConfigFile}" ]
    ++ lib.optionals (cfg.shmulsidian.mcpConfig && (options.programs ? shmulsidian) && config.programs.shmulsidian.enable && config.programs.shmulsidian.mcpConfigFile != null)
      [ "--mcp-config" "${config.programs.shmulsidian.mcpConfigFile}" ];
  engineArgs = id: i: i.extraArgs ++ settingsArgs id i ++ packArgs;
  commonSettingsArgs = id: lib.optionals (cfg.common.settings != { }) [
    "--settings"
    "${pkgs.writeText "shmulcode-${id}-settings.json" (builtins.toJSON cfg.common.settings)}"
  ];
  blankInstance = { extraArgs = [ ]; settings = { }; models = lib.genAttrs modelSlots (_: null); };

  # D-24: the native engine only carries a `model` when the user pinned one for
  # anthropic itself; common.models.default must never leak onto --provider anthropic.
  nativeInstance = cfg.providers.anthropic or blankInstance;
  nativeExplicitModel = nativeInstance.models.default;
  nativeSettings = lib.foldl' lib.recursiveUpdate { } [
    cfg.common.settings
    (registry.anthropic.settings or { })
    nativeInstance.settings
    (lib.optionalAttrs (nativeExplicitModel != null) { model = nativeExplicitModel; })
  ];
  nativeSettingsArgs = lib.optionals (nativeSettings != { }) [
    "--settings"
    "${pkgs.writeText "shmulcode-anthropic-settings.json" (builtins.toJSON nativeSettings)}"
  ];
  il = import ./mk-instance-launchers.nix { inherit lib mkLauncher; };
  engineEnv = import ./engine-env.nix { inherit lib; };

  launchers = lib.mapAttrs
    (instanceName: i:
      mkLauncher {
        inherit pkgs;
        name = i.command;          # binary name + meta.mainProgram
        envName = defaultCommandOf instanceName;    # XDG/HOME segment, error labels, init hint (registry command, so ~/.config/zcode/env is not orphaned)
        envFile = i.envFile;
        keyFile = i.keyFile;
        keyVar = let p = providerOf instanceName i; in if p != null then p.authVar else "ANTHROPIC_API_KEY";
        # D-04: look up `<keyVar>=` first (shared key file), export as authVar
        keyLookupVar = let p = providerOf instanceName i; in if p != null then p.keyVar else null;
        requiredVars = i.requiredVars;
        # explicit extraEnv wins over registry-derived values
        extraEnv = providerEnv instanceName i // i.extraEnv;
        gsdGateExempt = i.gsdGateExempt;
        extraArgs = engineArgs instanceName i;
        claudePackage = i.package;
        description = "${i.command} — Claude Code via an env file (shmulcode)";
      })
    enabled;

  # ---- engines, dispatcher, aliases (Phase 20: the module owns `claude`) ----
  nonNativeRegistry = lib.filterAttrs (_: p: p.native == null) registry;
  # Keyed by registry id (never i.command / ad-hoc id): mk-dispatcher asserts the
  # key set equals the non-native table ids. Non-enabled providers get a
  # runtime-XDG engine from public registry data only (no envFile/keyFile).
  registryEngines = lib.mapAttrs
    (id: p:
      if enabled ? ${id} then launchers.${id}
      else mkLauncher {
        inherit pkgs;
        name = p.command;
        extraEnv = engineEnv.ofRegistryEntry p;
        # D-25 (WR-06): common settings only (no registry/provider settings,
        # no `model` from common.models.default, which may name another
        # provider's model), plus pack args.
        extraArgs = commonSettingsArgs id ++ packArgs;
        claudePackage = cfg.claudeCodePackage;
        description = "${p.command} — engine for ${id} (shmulcode)";
      })
    nonNativeRegistry;
  nativeEngine = il.mkNativeEngineWith {
    inherit pkgs;
    claudePackage = cfg.claudeCodePackage;
    extraArgs = nativeInstance.extraArgs ++ nativeSettingsArgs ++ packArgs;
  };
  dispatcher = import ./mk-dispatcher.nix {
    inherit pkgs nativeEngine;
    providerTable = providerTableData;
    engines = registryEngines;
    credentials = adminCredentials;
    claudePackage = cfg.claudeCodePackage;
  };
  aliases = lib.mapAttrs'
    (id: i: lib.nameValuePair i.command (import ./mk-alias.nix {
      inherit pkgs dispatcher;
      name = i.command;
      provider = id;
      description = "${i.command} — claude --provider ${id}";
    }))
    (lib.filterAttrs (id: _: registry ? ${id}) enabled);
  adHoc = lib.filterAttrs (id: _: !(registry ? ${id})) launchers;

  # ---- D-14 home.file claimant (WR-03) ----
  normTarget = t:
    let
      squash = s: let s' = builtins.replaceStrings [ "//" ] [ "/" ] s; in if s' == s then s else squash s';
      dropDot = s: if lib.hasPrefix "./" s then dropDot (lib.removePrefix "./" s) else s;
    in lib.removeSuffix "/" (dropDot (squash t));
  # The module never reads a file at evaluation time (SEC-01), so a source's
  # contents are not inspected: a `recursive = true` link onto `.local/bin` is
  # a directory that can carry `claude` and is rejected as such.
  homeFileClaimsClaude = e:
    let t = normTarget e.target;
    in e.enable && (t == ".local/bin/claude" || (t == ".local/bin" && e.recursive));

  # ---- input validation (WR-02) ----
  # Every gate below guards a value that reaches the dispatcher, an engine or
  # the provider table. They are emitted as HM assertions under `mkIf cfg.enable`
  # AND they guard `claude.package`/`claude.engines`, which are defined outside
  # the mkIf (D-23): a host with `programs.shmulcode.enable = false` that reads
  # `claude.package` (e.g. a Vigil unit) must not get an unvalidated build.
  # None of them reads `claude.*` or `home.*`, so there is no eval recursion.
  validationAssertions = [
    {
      # WR-02: check for a store path ANYWHERE in the string, not just as a
      # prefix (`//nix/store/...` and mid-string paths previously slipped by).
      # Belt-and-braces: a Nix path literal is already copied into the store
      # before this runs — this only catches store-path strings, so always
      # pass a string path, never a path literal.
      assertion = builtins.all
        (i: i.envFile == null || !(lib.hasInfix "/nix/store/" i.envFile))
        instanceValues;
      message = "programs.shmulcode: envFile must not reference /nix/store — that is a copy of a secret in the world-readable store; pass the runtime path (e.g. config.age.secrets.<n>.path) instead";
    }
    {
      # WR-01: extraEnv is baked into the world-readable store, so it must
      # never carry a credential. Reject obviously secret-bearing keys.
      assertion = builtins.all
        (i: builtins.all
          (k: builtins.match ".*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL).*" (lib.toUpper k) == null)
          (builtins.attrNames i.extraEnv))
        instanceValues;
      message = "programs.shmulcode: extraEnv is baked into the Nix store and must not hold credentials — remove any *KEY*/*TOKEN*/*SECRET*/*PASSWORD* entry and put it in the env file instead";
    }
    {
      assertion = builtins.all
        (i: i.keyFile == null || (i.keyFile != "" && !(lib.hasInfix "/nix/store/" i.keyFile) && pathSafe i.keyFile))
        instanceValues;
      message = "programs.shmulcode: keyFile must be a non-empty runtime path string (never a /nix/store path) containing only [A-Za-z0-9_./+{}$:@-]";
    }
    {
      # settings land in the world-readable store: same credential rule as extraEnv.
      assertion =
        let
          secretish = k: builtins.match ".*(KEY|TOKEN|SECRET|PASSWORD|CREDENTIAL).*" (lib.toUpper k) != null;
          envNames = s: builtins.attrNames (s.env or { });
          all = [ cfg.common.settings ] ++ map (i: i.settings) instanceValues;
        in builtins.all (s: !(builtins.any secretish (envNames s))) all;
      message = "programs.shmulcode: settings.env is baked into the Nix store and must not hold credentials — use keyFile";
    }
    {
      # WR-04: an empty any-of group renders invalid bash (`if ; then`).
      assertion = builtins.all
        (i: builtins.all
          (g: !(builtins.isList g) || builtins.length g > 0)
          i.requiredVars)
        instanceValues;
      message = "programs.shmulcode: requiredVars any-of groups must not be empty lists";
    }
    {
      assertion = builtins.all (n: !(enabled ? ${n}) || varSafe (registry.${n}.keyVar or "ANTHROPIC_API_KEY")) instanceNames;
      message = "programs.shmulcode: registry keyVar must be a shell variable name";
    }
    {
      assertion = builtins.all
        (n: builtins.all (e: collisions.validModelId e && !(collisions.idCollides e)) cfg.providers.${n}.extraModels)
        instanceNames;
      message = "programs.shmulcode: providers.<id>.extraModels entries must be valid model ids that do not collide with native Claude aliases or claude-* ids (offenders: ${lib.concatStringsSep ", " (lib.concatMap (n: map (e: "${n}:${e}") (builtins.filter (e: !(collisions.validModelId e) || collisions.idCollides e) cfg.providers.${n}.extraModels)) instanceNames)})";
    }
    {
      assertion = !(builtins.any (n: builtins.elem n [ "mimocode" "deepcode" "zcode" ]) instanceNames);
      message = "programs.shmulcode.providers: legacy id (${lib.concatStringsSep ", " (builtins.filter (n: builtins.elem n [ "mimocode" "deepcode" "zcode" ]) instanceNames)}); use xiaomi/deepseek/zai (see docs/MIGRATION.md)";
    }
    {
      assertion = builtins.all (n: !(cfg.providers.${n}.usage ? label)) instanceNames;
      message = "programs.shmulcode: providers.<id>.usage.label is not supported; usage segments are labelled by provider id";
    }
    {
      assertion = let a = cfg.providers.anthropic or null; in a == null || (a.keyFile == null && a.envFile == null);
      message = "programs.shmulcode: anthropic is subscription-only: no keyFile/envFile";
    }
    {
      assertion = builtins.all
        (n: registry ? ${n} || enabled.${n}.envFile != null || enabled.${n}.keyFile != null || (enabled.${n}.extraEnv ? ANTHROPIC_BASE_URL))
        (builtins.attrNames enabled);
      message = "programs.shmulcode: provider \"${lib.concatStringsSep ", " (builtins.filter (n: !(registry ? ${n}) && enabled.${n}.envFile == null && enabled.${n}.keyFile == null && !(enabled.${n}.extraEnv ? ANTHROPIC_BASE_URL)) (builtins.attrNames enabled))}\" is not in the registry (${lib.concatStringsSep ", " (builtins.attrNames registry)}); set envFile, keyFile, or extraEnv.ANTHROPIC_BASE_URL";
    }
    {
      assertion = builtins.all
        (i: i.envFile == null || i.envFile != "")
        instanceValues;
      message = "programs.shmulcode: envFile must not be the empty string (it would silently fall back to the XDG/HOME path); use null for runtime resolution";
    }
    {
      assertion = builtins.all
        (n: nameSafe n && nameSafe cfg.providers.${n}.command)
        instanceNames;
      message = "programs.shmulcode: instance names and command must match [A-Za-z0-9][A-Za-z0-9._-]*";
    }
    {
      assertion = builtins.all
        (i: builtins.all varSafe (flatVars i.requiredVars))
        instanceValues;
      message = "programs.shmulcode: requiredVars entries must be shell variable names ([A-Za-z_][A-Za-z0-9_]*)";
    }
    {
      assertion = builtins.all
        (i: i.envFile == null || pathSafe i.envFile)
        instanceValues;
      message = "programs.shmulcode: envFile may contain only [A-Za-z0-9_./+{}$:@-]; no spaces, quotes, command substitution, or ~ (a tilde is never expanded in the baked path)";
    }
    {
      assertion =
        let cmds = map (i: i.command) enabledValues;
        in builtins.length cmds == builtins.length (lib.unique cmds);
      message = "programs.shmulcode: enabled instance commands must be unique (bin/<command> collisions break home.packages)";
    }
    {
      assertion = builtins.all
        (i: !(builtins.elem i.command [ "claude" "shmulcode" "default" ]))
        instanceValues;
      message = "programs.shmulcode: command must not be a reserved name (claude, shmulcode, default)";
    }
    {
      assertion = cfg.auto.chain != [ ];
      message = "programs.shmulcode.auto.chain must not be empty";
    }
    {
      assertion = builtins.length cfg.auto.chain == builtins.length (lib.unique cfg.auto.chain);
      message = "programs.shmulcode.auto.chain must not contain duplicates";
    }
    {
      assertion = builtins.all (id: registry ? ${id}) cfg.auto.chain;
      message = "programs.shmulcode.auto.chain: unknown provider id(s) \"${lib.concatStringsSep ", " (builtins.filter (id: !(registry ? ${id})) cfg.auto.chain)}\"; known ids: ${lib.concatStringsSep ", " (builtins.attrNames registry)}";
    }
    {
      assertion = cfg.auto.thresholds != { };
      message = "programs.shmulcode.auto.thresholds must not be empty (no window could ever be over); known windows: ${lib.concatStringsSep ", " autoWindows}";
    }
    {
      assertion = builtins.all (k: builtins.elem k autoWindows) (builtins.attrNames cfg.auto.thresholds);
      message = "programs.shmulcode.auto.thresholds: unknown window name(s) \"${lib.concatStringsSep ", " (builtins.filter (k: !(builtins.elem k autoWindows)) (builtins.attrNames cfg.auto.thresholds))}\"; known windows: ${lib.concatStringsSep ", " autoWindows}";
    }
    {
      # D-19 "enabled" rule, enforced for an EXPLICITLY set chain only (D-30):
      # the default chain names zai and deepseek, which most hosts do not enable,
      # so enforcing it there would break every existing home. The runtime stays
      # safe either way: a non-enabled provider has no credential pair, so the
      # resolver reports it "no credentials" and skips it. anthropic is native
      # (never in `enabled`), hence the nativeOf special case.
      assertion = options.programs.shmulcode.auto.chain.highestPrio >= 1500  # mkOptionDefault: nothing set explicitly
        || builtins.all (id: nativeOf id != null || enabled ? ${id}) cfg.auto.chain;
      message = "programs.shmulcode.auto.chain names provider(s) that are not enabled: \"${lib.concatStringsSep ", " (builtins.filter (id: nativeOf id == null && !(enabled ? ${id})) cfg.auto.chain)}\"; enable them under programs.shmulcode.providers.<id>.enable or remove them from the chain";
    }
  ];
  validationErrors = map (a: a.message) (builtins.filter (a: !a.assertion) validationAssertions);
  guardValid = v:
    if validationErrors == [ ] then v
    else throw "programs.shmulcode: invalid configuration (validated even when programs.shmulcode.enable = false, because claude.package/claude.engines were read):\n- ${lib.concatStringsSep "\n- " validationErrors}";
in
{
  imports = packModules ++ [ ./hm-packs.nix ];

  options.programs.shmulcode = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Master switch for the shmulcode Home Manager module. It is not inert
        with zero providers: when true it installs the `claude` dispatcher
        (unless `claude.enable = false`), the `shmulcode` admin command with
        its shell completions (`installAdminCommand`) and the usage tools
        (`usage.enable`), all on by default. It also asserts that nothing else
        claims bin/claude (`programs.claude-code` with a package, a
        `.local/bin/claude` home.file). See docs/CONSUMER-MIGRATION.md.
      '';
    };

    claudeCodePackage = lib.mkOption {
      type = lib.types.package;
      default = defaultPackage;
      defaultText = lib.literalExpression "flake-pinned claude-code";
      description = ''
        The real Claude Code binary used by the dispatcher's passthrough, the
        native engine and as the default of `providers.<id>.package`. Defaults
        to the flake-pinned claude-code; never to `programs.claude-code.package`.
        This is also the seam for injecting a stub in checks.
      '';
    };

    claude = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Install the `claude` dispatcher (the single owner of bin/claude).
          Effective only under the master `enable`. Aliases for enabled
          registry providers are installed either way.
        '';
      };
      package = lib.mkOption {
        type = lib.types.package;
        readOnly = true;
        description = ''
          The `claude` dispatcher built from the merged provider table and
          engines. Reading it validates the provider configuration even when
          `programs.shmulcode.enable = false`: an invalid provider config
          (including an `auto.chain` entry that is not enabled) fails
          evaluation.
        '';
      };
      engines = lib.mkOption {
        type = lib.types.attrsOf lib.types.package;
        readOnly = true;
        internal = true;
        description = "Provider engines keyed by registry id, including the native `anthropic` engine. Internal; never installed.";
      };
    };

    installAdminCommand = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Install the `shmulcode` admin command (`init`/`doctor`/`list`/`models`/`resolve`)
        alongside the launchers. It is built from the same provider table and
        baked credential paths as the launchers, so `models` and `resolve`
        agree with the launch. `init`/`doctor` still cannot explain a baked
        instance's env resolution; use `SHMULCODE_DEBUG=1 <launcher>` for that.
      '';
    };

    common = {
      models = modelsOptions;
      settings = lib.mkOption {
        type = jsonType;
        default = { };
        example = lib.literalExpression ''{ availableModels = [ "sonnet" "haiku" ]; outputStyle = "Explanatory"; }'';
        description = ''
          settings.json keys applied to EVERY instance (see the Claude Code
          settings docs), passed with `--settings`. Precedence, lowest to
          highest: common, provider, instance. Model slots resolve
          instance > provider > common, so `common.models` is the fallback for
          providers that do not pin a model.
        '';
      };
    };

    usage = {
      enable = lib.mkOption {
        type = lib.types.bool;
        default = true;
        description = ''
          Render the usage manifest and build `shmulcode-usage-refresh` /
          `shmulcode-statusline` from the enabled instances' providers.
        '';
      };
      manifest = lib.mkOption {
        type = lib.types.package;
        readOnly = true;
        description = "Store file listing providers with a usage source and their key-file PATHS (no secrets).";
      };
      refresh = lib.mkOption {
        type = lib.types.package;
        readOnly = true;
        description = "`shmulcode-usage-refresh`, with the manifest baked in. Run it from a timer.";
      };
      statusline = lib.mkOption {
        type = lib.types.package;
        readOnly = true;
        description = "`shmulcode-statusline`: `statusLine.command = \"<pkg>/bin/shmulcode-statusline <existing command>\"`.";
      };
    };

    auto = {
      chain = lib.mkOption {
        type = lib.types.listOf lib.types.str;
        default = autoDefaults.chain;
        description = ''
          `--model auto` provider chain, in preference order: the first provider
          that has credentials and is under its thresholds wins. Ids are registry
          ids (anthropic, zai, deepseek, xiaomi). `anthropic` is the subscription
          and is always usable; the others need a keyFile/envFile. A subscriber
          without Claude usage data is treated as OK; drop `anthropic` from the
          chain if you have no subscription. When every provider is over its
          threshold the last credentialed one is used with a stderr notice.
          Setting this REPLACES the default list. An explicitly set chain may
          only name providers that are enabled here (or anthropic).
        '';
      };
      thresholds = lib.mkOption {
        type = lib.types.attrsOf (lib.types.ints.between 1 100);
        default = autoDefaults.thresholds;
        description = ''
          Usage window name -> percent. A provider is over when any window it
          reports with that name has pct >= the threshold (OK iff pct < threshold).
          Windows without a threshold are ignored. Keys must be known window
          names ("5h", "7d") and the set must not be empty. Defining this option REPLACES
          the default attrset (it does not merge): set both "5h" and "7d" if you
          want both.
        '';
      };
    };

    catalog = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "Store JSON (shmulcode-catalog.json): per-provider tiers, curated models (+ extraModels) and globs. PUBLIC data only, no key paths. Phase 16 and scripts/probe-models.sh consume it.";
    };

    providerTable = lib.mkOption {
      type = lib.types.package;
      readOnly = true;
      description = "Store JSON (shmulcode-provider-table.json): resolver input (Phase 16+, dispatch/resolve.jq) — per-provider id, normalized tiers, catalog, globs, baseUrl presence. PUBLIC data only, no credential fields. Same builder as flake.lib.providerTable, applied to the merged registry.";
    };

    providers = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule ({ name, ... }: {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Enable this provider. A registry id installs its command as an
              alias for `claude --provider <id>` (its launcher becomes the
              dispatcher's engine and is never installed itself); an ad-hoc id
              installs a standalone launcher. Enabling is explicit; a built-in
              name existing here never installs anything by itself.
            '';
          };

          envFile = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = ''
              Path STRING to the shell env file, for example
              `config.age.secrets."mimocode-env".path` or
              `config.sops.secrets."mimocode-env".path`. Never a Nix path:
              a path copies the file into the world-readable store. `null`
              keeps runtime resolution (SHMULCODE_ENV_FILE > XDG/HOME).
            '';
          };

          extraModels = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "glm-9" ];
            description = "Exact model ids added to this provider's catalog for names the globs miss. Collision-checked against native Claude ids (REG-05). A trailing `[1m]` marks a 1M-context variant.";
          };

          keyFile = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = ''config.age.secrets."zcode-key".path'';
            description = ''
              Path STRING to a file holding ONLY the provider key. Read at
              runtime and exported as the provider's key variable; with no
              `envFile` there is no env-file stage at all. The same path feeds
              the usage status line, so one secret serves both. Never a Nix
              path (that would copy the secret into the store).
            '';
          };

          models = modelsOptions;

          usage = lib.mkOption {
            type = jsonType;
            default = { };
            example = lib.literalExpression ''{ url = "https://bigmodel.cn/api/monitor/usage/quota/limit?type=2"; headers = { bigmodel-organization = "org-..."; bigmodel-project = "proj-..."; }; }'';
            description = ''
              Overrides merged over the provider's `usage` block (url, headers, color, ...).
              No `label`: the status line labels each segment by provider id.
              Use it for account-specific values that do not belong in the public
              registry, e.g. the organisation/project headers of a GLM team plan.
              Rendered into the (non-secret) usage manifest: no credentials.
            '';
          };

          settings = lib.mkOption {
            type = jsonType;
            default = { };
            description = ''
              Extra Claude Code settings.json keys for this instance, passed
              with `--settings` (e.g. `availableModels`, `outputStyle`,
              `permissions`). Merged over provider and common settings. It is
              rendered into the world-readable store: no secrets.
            '';
          };

          command = lib.mkOption {
            type = lib.types.str;
            default = defaultCommandOf name;
            description = ''
              Binary name for this launcher (defaults to the registry command,
              e.g. zai -> zcode, else the provider id). The env-file resolution
              path, error labels, and init hint keep using the registry command,
              so a rename cannot orphan the env file.
            '';
          };

          extraEnv = lib.mkOption {
            type = lib.types.attrsOf lib.types.str;
            default = { };
            description = "Non-secret defaults exported before the env file (the file wins).";
          };

          gsdGateExempt = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Export `GSD_API_GATE=off` so the host's GSD API token gate hook
              (PreToolUse on Task|Agent) does not ask before each GSD subagent
              spawned from this launcher.
            '';
          };

          extraArgs = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            description = "Fixed arguments placed before user arguments.";
          };

          requiredVars = lib.mkOption {
            type = lib.types.listOf (lib.types.either lib.types.str (lib.types.listOf lib.types.str));
            default = resolver.defaultRequiredVars;
            description = ''
              Required variables. A string must be non-empty; a list means at
              least one member must be non-empty.
            '';
          };

          package = lib.mkOption {
            type = lib.types.package;
            default = cfg.claudeCodePackage;
            description = ''
              The claude-code derivation to exec. Defaults to the
              flake-pinned claude-code for this system; override on an
              unsupported system or to pin a different build.
            '';
          };
        };
      }));
      # Discoverability only. An attrsOf default is discarded as soon as the
      # user defines ANY instance (Pitfall 1: module-system priority filtering),
      # so the built-in ergonomics come from the submodule defaults above, not
      # from this attrset. Never rely on this merging with user definitions.
      default = lib.mapAttrs (_: _: { enable = false; })
        (lib.filterAttrs (_: p: p.native == null) registry);
      description = ''
        Per-provider launchers, keyed by registry id (zai, deepseek, xiaomi) or an
        ad-hoc id. Registry ids are discoverable defaults with `enable = false`; enabling is explicit.
        Defining one instance replaces this default attrset, so the per-instance
        submodule defaults (command, requiredVars, package) fill the rest.
        Ad-hoc ids get a launcher but no provider-table row, so `--provider <id>`
        only addresses registry ids; run an ad-hoc instance by its launcher name.
      '';
    };
  };

  config = lib.mkMerge [
    {
      # D-23: defined outside mkIf so hosts reading these keep evaluating when
      # shmulcode is off. Values are lazy. WR-02: guarded by the input-validation
      # gates, which would otherwise be skipped when the master switch is off.
      programs.shmulcode.claude.package = guardValid dispatcher;
      programs.shmulcode.claude.engines = guardValid (registryEngines // { anthropic = nativeEngine; });
    }
    (lib.mkIf cfg.enable {
    programs.shmulcode.catalog = catalogFile;
    programs.shmulcode.providerTable = providerTableFile;

    programs.shmulcode.usage = {
      manifest = usageManifest;
      refresh = usagePkgs.refresh;
      statusline = usagePkgs.statusline;
    };

    home.packages = builtins.attrValues adHoc
      ++ builtins.attrValues aliases
      ++ lib.optional cfg.claude.enable dispatcher
      ++ lib.optional cfg.installAdminCommand adminPackage
      ++ lib.optionals cfg.usage.enable [ usagePkgs.refresh usagePkgs.statusline ];

    assertions = [
      {
        # D-14: one owner of bin/claude. programs.claude-code with a non-null
        # package also installs it.
        assertion = !(cfg.claude.enable && options.programs ? claude-code
          && config.programs.claude-code.enable && config.programs.claude-code.package != null);
        message = "programs.shmulcode: programs.claude-code also installs bin/claude; set programs.claude-code.package = null (keeps its settings/MCP management, no binary) or programs.shmulcode.claude.enable = false";
      }
      {
        # WR-03: match the NORMALISED target (HM only strips "$HOME/", so
        # "./.local/bin/claude" and ".local//bin/claude" reach us verbatim),
        # and a `recursive = true` `.local/bin` link, which can carry `claude`.
        # A non-recursive `.local/bin` directory source (its contents would have
        # to be read at evaluation time) and shims in other sessionPath
        # directories are NOT decidable here (docs/CONSUMER-MIGRATION.md).
        assertion = !(cfg.claude.enable && builtins.any homeFileClaimsClaude (builtins.attrValues config.home.file));
        message = "programs.shmulcode: home.file installs .local/bin/claude (a hand-written claude shim, or a .local/bin directory link that can carry one: ${lib.concatStringsSep ", " (map (e: e.target) (builtins.filter homeFileClaimsClaude (builtins.attrValues config.home.file)))}); remove it, link the other files individually, or set programs.shmulcode.claude.enable = false";
      }
    ] ++ validationAssertions;
    })
  ];
}
