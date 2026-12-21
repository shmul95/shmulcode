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
, shmulcodePackages ? { }   # system -> packages attrset (for the admin command)
, packModules ? [ ]       # pack HM modules the flake composes (gsd, rea, shmulsidian); empty keeps standalone/checks factories working
}:
{ config, lib, options, pkgs, ... }:
let
  mkLauncher = import ./mk-launcher.nix;
  resolver = import ./resolve-env-file.nix { inherit lib; };
  instanceData = import ../modules/_instances.nix;

  cfg = config.programs.shmulcode;
  system = pkgs.stdenv.hostPlatform.system;

  # The flake-built admin command for this system, if the factory supplied the
  # packages. It cannot see consumer-baked paths — see `installAdminCommand`.
  adminPackage = shmulcodePackages.${system}.shmulcode or null;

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
      "shmulcode: no flake-pinned claude-code for system \"${system}\"; supported: ${lib.concatStringsSep ", " supportedSystems}. Override programs.shmulcode.instances.<name>.package with a claude-code derivation for this system."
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

  instanceNames = builtins.attrNames cfg.instances;
  instanceValues = builtins.attrValues cfg.instances;
  enabled = lib.filterAttrs (_: i: i.enable) cfg.instances;
  enabledValues = builtins.attrValues enabled;

  # ---- provider registry + common selector (providers/*.nix) ----
  registry = import ./providers.nix { inherit lib; };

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
  providerOf = instanceName: i:
    registry.${if i.provider != null then i.provider else instanceName} or null;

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
    lib.filterAttrs (_: v: v != null) {
      ANTHROPIC_DEFAULT_OPUS_MODEL = pick "opus" instanceName i;
      ANTHROPIC_DEFAULT_SONNET_MODEL = pick "sonnet" instanceName i;
      ANTHROPIC_DEFAULT_HAIKU_MODEL = pick "haiku" instanceName i;
      CLAUDE_CODE_SUBAGENT_MODEL = pick "subagent" instanceName i;
    };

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
          keyVar = p.authVar;
          usage = usageOf n i;
        })
      usageInstances;
  });
  usagePkgs = import ./usage-package.nix { inherit pkgs; manifest = usageManifest; };

  launchers = lib.mapAttrs
    (instanceName: i:
      mkLauncher {
        inherit pkgs;
        name = i.command;          # binary name + meta.mainProgram
        envName = instanceName;    # XDG/HOME segment, error labels, init hint
        envFile = i.envFile;
        keyFile = i.keyFile;
        keyVar = let p = providerOf instanceName i; in if p != null then p.authVar else "ANTHROPIC_API_KEY";
        requiredVars = i.requiredVars;
        # explicit extraEnv wins over registry-derived values
        extraEnv = providerEnv instanceName i // i.extraEnv;
        gsdGateExempt = i.gsdGateExempt;
        # REA pack contract: pass its MCP config via --mcp-config WITHOUT
        # --strict-mcp-config. `config.programs ? rea` guards the checks factory
        # (packModules = [ ]) where programs.rea does not exist.
        extraArgs = i.extraArgs
          ++ settingsArgs instanceName i
          ++ lib.optionals (cfg.rea.mcpConfig && (options.programs ? rea) && config.programs.rea.enable)
            [ "--mcp-config" "${config.programs.rea.mcpConfigFile}" ]
          # shmulsidian pack: same contract, appended after rea so a host that
          # passed the flag by hand in extraArgs gets an identical launcher.
          ++ lib.optionals (cfg.shmulsidian.mcpConfig && (options.programs ? shmulsidian) && config.programs.shmulsidian.enable && config.programs.shmulsidian.mcpConfigFile != null)
            [ "--mcp-config" "${config.programs.shmulsidian.mcpConfigFile}" ];
        claudePackage = i.package;
        description = "${i.command} — Claude Code via an env file (shmulcode)";
      })
    enabled;
in
{
  imports = packModules ++ [ ./hm-packs.nix ];

  options.programs.shmulcode = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Master switch for the shmulcode Home Manager module. It is inert until
        at least one `programs.shmulcode.instances.<name>.enable` is true.
      '';
    };

    installAdminCommand = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Install the `shmulcode` admin command (`init`/`doctor`/`list`) alongside
        the launchers. It is the flake-built command, so it can see built-in
        instances and runtime-resolved (XDG/HOME) env files — but NOT a
        consumer's build-time baked paths. Use `SHMULCODE_DEBUG=1 <launcher>`
        to inspect a baked instance's resolution.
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

    instances = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule ({ name, ... }: {
        options = {
          enable = lib.mkOption {
            type = lib.types.bool;
            default = false;
            description = ''
              Install this instance's launcher. Enabling is explicit; a
              built-in name existing here never installs anything by itself.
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

          provider = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = ''
              Registry entry (providers/<name>.nix) whose public defaults this
              instance uses: base URL, model selector, settings, usage source.
              `null` means "the entry named like the instance, if there is one".
            '';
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
              Overrides merged over the provider's `usage` block (url, headers, label, ...).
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
            default = name;
            description = ''
              Binary name for this launcher (defaults to the instance name).
              The env-file resolution path, error labels, and init hint keep
              using the instance name, so a rename cannot orphan the env file.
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
            default = defaultPackage;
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
      default = lib.mapAttrs (_: _: { enable = false; }) instanceData;
      description = ''
        Per-instance launchers. Built-in names (mimocode, deepcode, grokcode, zcode)
        are discoverable defaults with `enable = false`; enabling is explicit.
        Defining one instance replaces this default attrset, so the per-instance
        submodule defaults (command, requiredVars, package) fill the rest.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    programs.shmulcode.usage = {
      manifest = usageManifest;
      refresh = usagePkgs.refresh;
      statusline = usagePkgs.statusline;
    };

    home.packages = builtins.attrValues launchers
      ++ lib.optional (cfg.installAdminCommand && adminPackage != null) adminPackage
      ++ lib.optionals cfg.usage.enable [ usagePkgs.refresh usagePkgs.statusline ];

    assertions = [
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
        assertion = builtins.all
          (n: cfg.instances.${n}.provider == null || registry ? ${cfg.instances.${n}.provider})
          instanceNames;
        message = "programs.shmulcode: instances.<n>.provider must name a file in providers/ (${lib.concatStringsSep ", " (builtins.attrNames registry)})";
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
        assertion = builtins.all
          (i: i.envFile == null || i.envFile != "")
          instanceValues;
        message = "programs.shmulcode: envFile must not be the empty string (it would silently fall back to the XDG/HOME path); use null for runtime resolution";
      }
      {
        assertion = builtins.all
          (n: nameSafe n && nameSafe cfg.instances.${n}.command)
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
    ];
  };
}
