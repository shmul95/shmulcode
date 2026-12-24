# shmulcode

Provider-multiplexed launchers for [Claude Code](https://code.claude.com).

One trustworthy command per provider — **the only difference between providers is
the env file**. `mimocode`, `deepcode`, and `grokcode` are generated from a single
parameterized wrapper; adding a provider is a data entry, not a copy-paste.

```
nix run github:shmul95/shmulcode#mimocode -- --version
nix run github:shmul95/shmulcode#claude -- --provider zai
```

`claude` is a dispatcher: with no shmulcode flag it is the real Claude Code
untouched; `--provider` / `--model` route to a provider and guard resumes across
providers. See [docs/DISPATCHER.md](docs/DISPATCHER.md). The root
`nix run github:shmul95/shmulcode` (no attribute) is unchanged.

## What you get

| Output | Purpose |
|--------|---------|
| `packages.claude` / `apps.claude` | the dispatcher: passthrough by default, `--provider`/`--model` route ([docs/DISPATCHER.md](docs/DISPATCHER.md)) |
| `packages.<name>` / `apps.<name>` | `zcode`, `deepcode`, `mimocode` (aliases for `claude --provider ...`) and the standalone `grokcode` |
| `packages.default` | `symlinkJoin` of `claude`, the aliases, `grokcode` **plus** the `shmulcode` admin command; never `claude-code` itself |
| `homeManagerModules.default` | `programs.shmulcode.*` options (also alias'd as `homeModules.default`) |

The `claude` binary is supplied by the flake (from its pinned nixpkgs), never
looked up on `PATH`.

## Quickstart

```bash
# Create an env file template (0600, comments only — it never contains values)
nix run github:shmul95/shmulcode#shmulcode -- init mimocode
$EDITOR "${XDG_CONFIG_HOME:-$HOME/.config}/mimocode/env"

# Run it. Everything after `--` goes to claude untouched.
nix run github:shmul95/shmulcode#mimocode -- --version
nix run github:shmul95/shmulcode#mimocode
```

Install everything at once:

```bash
nix profile install github:shmul95/shmulcode
# → claude, zcode, deepcode, mimocode, grokcode, shmulcode on PATH
```

## Env file format

The env file is ordinary shell, sourced with `set -a` before `claude` starts:

```bash
export ANTHROPIC_BASE_URL="https://api.example.com/anthropic"
export ANTHROPIC_AUTH_TOKEN="…"        # or ANTHROPIC_API_KEY — exactly one
export ANTHROPIC_MODEL="some-model"    # optional
```

Required: `ANTHROPIC_BASE_URL` **plus exactly one** of `ANTHROPIC_AUTH_TOKEN` or
`ANTHROPIC_API_KEY`. Setting both is allowed but warns — Claude Code documents
that combination as an auth conflict.

Rules the wrapper enforces:

- Keep it out of git; mode `0600`. The wrapper warns (non-blocking) if the file is
  group/world-readable.
- No `set -x` / `set -v` (rejected: tracing would print your credential).
- LF line endings, no UTF-8 BOM.
- Simple `export KEY=value` lines; a failing command inside the file aborts the launch.

Default location: `${XDG_CONFIG_HOME:-$HOME/.config}/<instance>/env`.
Override with `SHMULCODE_ENV_FILE=/path/to/env`.

### Exit codes

| Code | Meaning |
|------|---------|
| `78` | wrapper-layer configuration failure (missing/unreadable env file, bad syntax, missing variables) |
| `64` | `shmulcode` usage error (unknown command/instance) |
| `73` | `shmulcode init` could not create the file (already exists, or the path/mode could not be set) |
| anything else | Claude Code's own exit code, passed through unchanged |

Diagnostics never print values — only variable *names* and which ones are set.

## Home Manager

```nix
{
  inputs.shmulcode.url = "github:shmul95/shmulcode";
  inputs.shmulcode.inputs.nixpkgs.follows = "nixpkgs";
}
```

```nix
{ inputs, config, ... }: {
  imports = [ inputs.shmulcode.homeManagerModules.default ];

  programs.shmulcode.providers.xiaomi = {
    enable = true;
    envFile = config.age.secrets."mimocode-env".path;   # any path string
  };
}
```

- `envFile` is a **string**, never a Nix path — a path would copy your secret into
  the world-readable store. A `/nix/store/...` value is rejected by assertion.
- Any secret mechanism works: agenix, sops-nix, or a plain `/run/...` file. The
  module never reads the file; it bakes the path only.
- Other options per provider: `command` (rename the binary), `extraEnv`
  (non-secret defaults — credential-looking keys are rejected), `extraArgs`,
  `requiredVars`, `package`, `gsdGateExempt` (exports `GSD_API_GATE=off` so the
  host's GSD API token gate does not prompt per subagent).
- `envFile = null` keeps runtime resolution (`SHMULCODE_ENV_FILE` → XDG/HOME).
- Enabling the module installs `claude` (the dispatcher) and the provider
  aliases (`zcode` equals `claude --provider zai`). It asserts that
  `programs.claude-code.package = null` and that no `.local/bin/claude` shim
  exists; see `docs/CONSUMER-MIGRATION.md`.
- Without Home Manager, `nix run github:shmul95/shmulcode#claude -- --provider zai`
  works too: the env file is `${XDG_CONFIG_HOME:-$HOME/.config}/<command>/env`
  (for zai, `zcode/env`), or `SHMULCODE_ENV_FILE` together with an explicit
  `--provider` (without it a routed launch is refused with exit 64).

## Providers, key files and the model selector

Public provider facts live in `providers/<name>.nix`, one file per provider
(see `providers/README.md`): base URL, which variable carries the key, model
selector defaults, extra settings.json keys and an optional usage source.
Adding a provider is adding a file. The Home Manager module reads them, so a
host only supplies the secret path:

```nix
programs.shmulcode = {
  providers.zai.enable = true;
  providers.zai.keyFile = config.age.secrets."zcode-key".path;   # only the key
  providers.deepseek = { enable = true; keyFile = config.age.secrets."deepcode-key".path; };

  # Shared selector/settings for every launcher (Claude Code settings.json keys):
  common.models.subagent = "haiku";
  common.settings = {
    availableModels = [ "sonnet" "haiku" ];
    outputStyle = "Explanatory";
  };
};
```

- `keyFile` holds only the key (a raw key, or one `[export ]VAR=key` line). It is
  read at runtime and exported as the provider's key variable. With no
  `envFile` there is no env-file stage: everything else is declarative.
  `envFile` still works and, if set, wins (migration path).
- **Model selector**, per slot (`default`, `opus`, `sonnet`, `haiku`, `subagent`):
  provider override > registry default > `common.models`. `default` becomes settings.json
  `model`; the aliases become `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL`;
  `subagent` becomes `CLAUDE_CODE_SUBAGENT_MODEL`.
- **settings.json**: `common.settings` < provider < `providers.<id>.settings`,
  merged and passed with `--settings`. It lands in the world-readable store, so
  `settings.env` may not carry credentials (asserted).

### Usage status line

Providers with a `usage` block (`zcode`: coding-plan quota, `deepcode`: balance)
feed `shmulcode-usage-refresh`, which writes a cache every 15 minutes (run it
from a timer). `shmulcode-statusline <your statusline command>` then appends a
second line with GSD-style 10-block bars (Claude's own `rate_limits` are cached
from the status line input). Both come from
`config.programs.shmulcode.usage.{refresh,statusline}`; the manifest they read
holds only public endpoints and key-file paths. `SHMULCODE_STATUSLINE_USAGE=0`
turns line two off. A provider with no key file, or whose account has no plan,
is simply omitted.

Other things the JSON can carry, per the settings docs: `permissions`,
`outputStyle`, `statusLine`, `hooks`, `modelPicker` / `fallbackModel` /
`availableModels`, and `env` for non-secret tuning such as
`CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`.

## Pack composition (GSD and REA)

shmulcode can switch on the GSD and REA Home Manager packs from the same module.
Prerequisite: the host (or spine) provides the `programs.agentConfig` settings
composer and sets `programs.agentConfig.enable = true`. shmulcode never enables
or configures it; the GSD pack asserts clearly when it is missing.

```nix
{
  programs.shmulcode.gsd.enable = true;
  programs.shmulcode.rea.enable = true;
}
```

| Option | Default | Effect |
|---|---|---|
| `programs.shmulcode.gsd.enable` | `false` | `programs.gsd.enable` (skills, hooks, settings fragment) |
| `programs.shmulcode.rea.enable` | `false` | `programs.rea.enable` (REA MCP server, skills) |
| `programs.shmulcode.rea.ghidra.enable` | `false` | `programs.rea.ghidra.enable` |
| `programs.shmulcode.rea.android.enable` | `false` | `programs.rea.android.enable` (JADX) |
| `programs.shmulcode.rea.mcpConfig` | `true` | pass REA's config to every enabled launcher via `--mcp-config` |

- Semantics: the values are set with `lib.mkDefault`, so a host can force
  `programs.gsd.enable` / `programs.rea.enable` directly. They are gated by the
  master `programs.shmulcode.enable` and independent of `providers` (either can
  be on without the other).
- `--mcp-config` plumbing: when `rea.enable` and `rea.mcpConfig` are both true,
  `programs.rea.mcpConfigFile` is appended to each launcher's `extraArgs`.
  `--strict-mcp-config` is never passed, so other MCP servers (for example
  shmulsidian) keep working next to rea.
- Ghidra caveat: REA 7.1.0 really admits Ghidra >= 12.2; a lower version only
  produces a warning.
- Inputs and lock chain: `gsd` (`get-shmul-done`) and `rea` (`rea-pack`) follow
  shmulcode's `nixpkgs`, `home-manager` and `flake-parts`. Their `import-tree`
  input is intentionally not followed (gsd and rea use different, API-incompatible
  import-tree flakes). spine follows these inputs in turn, so `nix flake update gsd` there
  updates both lock levels.
- Tests: `checks.<system>.pack-composition` (pure evaluation: defaults, on/off
  flip, independence from providers, plumbing, missing-composer assertion) and
  `tests/pack-probe.sh [on|off]`, a real `claude` session in a temp HOME built
  from the composed home (`packages.<system>.pack-probe-home-{on,off}`). It checks
  the GSD skills, the connected `rea` server with its `mcp__rea__*` tools and the
  settings file in one init event. `PROBE_CONTROL=1` runs the ON assertions against
  the OFF home and must fail.
- Limits of the probe: the settings file is rendered by a stub composer, not
  spine's real composer/installer (that leg is covered by spine's
  `shmulcode-compose` check), and it exercises the claude launcher only, not
  mimocode/deepcode specifically.

### shmulsidian pack

shmulcode also bridges the shmulsidian pack (`shmulsidian-pack`, input follows
shmulcode's `nixpkgs`; its module is imported through `packModules`):

| Option | Default | Effect |
|---|---|---|
| `programs.shmulcode.shmulsidian.enable` | `false` | `programs.shmulsidian.enable` (vault scripts, CLI, pinned vault MCP) |
| `programs.shmulcode.shmulsidian.mcpConfig` | `true` | append `--mcp-config <programs.shmulsidian.mcpConfigFile>` to every enabled launcher |

- When `programs.shmulsidian.enable` resolves to true (and `mcpConfig` is on),
  the flag goes after the instance's own `extraArgs` and after rea's flag, so a
  host that passed the same flag by hand and deletes it gets an identical
  launcher. `--strict-mcp-config` is never passed.
- The bridge is a `lib.mkDefault` gated by the master `programs.shmulcode.enable`;
  `programs.shmulsidian.enable = lib.mkForce false` wins. `vaultPath` is not
  set here: it stays a host value (`programs.shmulsidian.vaultPath`).
- aarch64-linux: the pack has no pinned MCP server there, `mcpConfigFile` is
  `null` and no flag is added.
- The vault clone versus the flake-pinned MCP distinction (pulling the vault
  does not update the pinned server) is documented in the pack's README.
- Tree position: shmulcode is a root; shmulsidian is nested under it. The pack
  module is keyed, so importing it from several roots at once is safe.
  `tests/mutate-check.sh` proves `pack-composition` goes red for each of four
  mutants of the bridge and the flag.

## No `allowUnfree` needed

`claude-code` is unfree. The flake instantiates its own nixpkgs with a **scoped**
`allowUnfreePredicate` matching only `claude-code`, so consumers do not have to
set `allowUnfree = true` anywhere.

## Machine interface

```bash
shmulcode models --json                       # providers, tiers, model ids (one JSON line)
shmulcode resolve --model <id> --json         # the launch decision, never execs
```

Records are versioned (`"v": 1`). `resolve` exits 0, or the frozen codes 64, 65, 66 and 78.
See [docs/MACHINE-INTERFACE.md](docs/MACHINE-INTERFACE.md).

## Diagnostics

```bash
shmulcode list              # every instance, its env path, present/missing
shmulcode doctor mimocode   # resolution trace, file mode, variable presence
shmulcode init deepcode     # write a commented 0600 template
SHMULCODE_DEBUG=1 mimocode  # print the resolution trace before launching
```

`doctor` points you at `claude doctor` for Claude Code's own diagnostics.

## Caveats

- **`nix run …#default` does not launch a provider.** `packages.default` is a
  `symlinkJoin`, so Nix falls back to the bundle's name and runs the `shmulcode`
  admin command (which exits 64 with usage). Always name an instance
  (`#mimocode`), or use `nix profile install`.
- **First build is slow.** The unfree `claude-code` binary is a large download and
  is often not on the public cache; subsequent runs are cached.
- **Provider settings live in the env file**, not the flake — URL, model ids, and
  model-alias mappings are all per-provider config.
- `ANTHROPIC_BASE_URL` pointing anywhere other than `api.anthropic.com` disables
  Claude Code's Remote Control feature (by design, upstream).
- Platforms: `x86_64-linux`, `aarch64-linux`.

## Migrating from v1

v1 was a config framework (agents, skills, qrouter). It is preserved on branch
`v1` and tag `v1.0.0`. See [docs/MIGRATION.md](docs/MIGRATION.md).

See [docs/MIGRATION.md](docs/MIGRATION.md) for the `instances` -> `providers.<id>` id mapping (mimocode -> xiaomi, deepcode -> deepseek, zcode -> zai).
