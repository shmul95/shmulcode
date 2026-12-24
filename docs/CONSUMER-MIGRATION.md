# Consumer migration — `cabanashmul` on shmulcode v2

Status: **branch pushed, not activated.** The owner creates the secrets and runs
the activation.

## What was changed

Branch `migrate/shmulcode-v2` in `cabanashmul` (pushed; `main` untouched):

| File | Change |
|------|--------|
| `flake.nix` | `shmulcode.url = "github:shmul95/shmulcode"` with `inputs.nixpkgs.follows = "nixpkgs"` |
| `flake.lock` | input locked |
| `public/shmulcode.nix` | new: imports `inputs.shmulcode.homeManagerModules.default` and enables `mimocode`, `deepcode`, `grokcode`, each wired to `config.age.secrets."<name>-env".path` |
| `public/agenix.nix` | declares `mimocode-env`, `deepcode-env`, `grokcode-env` (mode 600) |
| `secrets/secrets.nix` | recipients for the three new `.age` files |

Notes:

- `private/{mimocode,deepcode}.nix` no longer exist in the repo (only stale
  comments referencing them remain), so nothing needed deleting — shmulcode
  replaces the launchers that used to live there.
- The three `.age` files do **not** exist yet. The branch will not *build* until
  they do; evaluation of the flake input itself is unaffected.

## Owner steps

### 1. Create the secrets

```bash
cd ~/Repositories/cabanashmul
nix run github:ryantm/agenix -- -e secrets/mimocode-env.age
nix run github:ryantm/agenix -- -e secrets/deepcode-env.age
nix run github:ryantm/agenix -- -e secrets/grokcode-env.age
```

Each file is shell, e.g. for DeepSeek:

```bash
export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
export ANTHROPIC_AUTH_TOKEN="…"
export ANTHROPIC_MODEL="deepseek-flash"
export ANTHROPIC_DEFAULT_SONNET_MODEL="deepseek-flash"
export ANTHROPIC_DEFAULT_OPUS_MODEL="deepseek-flash"
export ANTHROPIC_DEFAULT_HAIKU_MODEL="deepseek-flash"
```

Commit the `.age` files (they are encrypted), never a plaintext env file.

### 2. Build, then switch

```bash
cd ~/Repositories/cabanashmul
git switch migrate/shmulcode-v2
home-manager build --impure     # verifies evaluation + builds the activation
home-manager switch --impure
```

> Known pre-existing issue: `nix flake check --no-build` on this repo already
> fails on `main` (a `tshmux` path error), unrelated to shmulcode. `home-manager
> build` is the meaningful gate.

### 3. Remove the `~/.local/bin/claude` shim (MIGR-03)

Once `command -v claude` resolves through a launcher (or you are happy that the
launchers exec the flake-pinned binary directly):

```bash
grep -rn 'local/bin/claude' ~/.config ~/.zshrc ~/.zshenv 2>/dev/null   # expect nothing
rm -f ~/.local/bin/claude
```

Nothing in shmulcode depends on a `claude` on `PATH` — the wrappers `exec` an
absolute store path.

### 4. Verify (MIGR-04)

```bash
# The module installs the admin command alongside the launchers.
shmulcode list                  # three instances, resolved env paths, present

# To see a BAKED instance's resolution, use the launcher's own debug trace:
SHMULCODE_DEBUG=1 mimocode --version
#   → "mimocode: debug: resolved (baked path): /run/agenix/mimocode-env (mode 600)"

mimocode --version              # reaches the real claude binary
mimocode                        # TUI opens; Ctrl-C returns cleanly to the prompt
```

> **Why not `shmulcode doctor`?** The `shmulcode` command is built by the flake
> from static instance data; it cannot see a consumer's build-time baked paths.
> It reports `default path (XDG_CONFIG_HOME)` for built-ins regardless of what
> the Home Manager module baked. `SHMULCODE_DEBUG=1 <launcher>` is the truthful
> view for baked instances, because it runs the actual wrapper.

Expected: the debug line names `/run/agenix/<name>-env` with `(baked path)` — that
proves the module's build-time path is in effect and XDG is not being used.

## Home Manager now owns `claude`

From Phase 20 the Home Manager module is the single owner of `bin/claude`. With
the module imported, `programs.shmulcode.claude.enable` (default `true`)
installs the dispatcher as `claude`. Routed launches go to a per-provider
engine and receive the pack args (rea/shmulsidian `--mcp-config`) and
`--settings`: `--provider <id>` (including `--provider anthropic`),
`--model <foreign id>` (a non-Claude model id that resolves to a provider) and
`--model auto`. Everything else is passed through to the real binary
unchanged, with no pack args and no `--settings`: plain `claude`, and
`claude --model <native alias or claude-*>` without `--provider` (for example
`claude --model opus`; locked dispatcher decision table, Phase 19 D-15, see
[DISPATCHER.md](DISPATCHER.md)). To get the pack args on the subscription, use
`claude --provider anthropic [--model opus]`.

- `programs.shmulcode.claude.package` is the dispatcher the module built; it is
  read-only in practice. A consumer that must reference it from another module
  (for example a launcher unit that cannot rely on `PATH`) should use that
  option's absolute store path. Reading it validates the provider
  configuration even when `programs.shmulcode.enable = false`: an invalid
  provider config (including an `auto.chain` entry that is not enabled on
  that host) fails evaluation.
- `programs.shmulcode.claudeCodePackage` selects the real claude-code binary
  (default: the flake pin, never `programs.claude-code.package`).
- Aliases: each enabled provider gets its command, and `zcode` is equivalent to
  `claude --provider zai` (likewise `deepcode`, `mimocode`).
- Shell completions ship with the admin package (`installAdminCommand`), not
  with the dispatcher.
- Two assertions guard the single-owner rule. Each names its fix:
  - `programs.claude-code` also installs `bin/claude`: set
    `programs.claude-code.package = null` (keeps its settings/MCP management,
    no binary) or `programs.shmulcode.claude.enable = false`.
  - `home.file` targets `.local/bin/claude` (a hand-written shim): remove the
    shim or set `programs.shmulcode.claude.enable = false`. The target is
    normalised first (`./.local/bin/claude` and `.local//bin/claude` match).
    A `recursive = true` entry targeting `.local/bin` also fails, whatever
    its contents: it can carry `claude`, and the module never reads a source
    at evaluation time. Link the other files individually instead.
- What the assertions cannot see (check these by hand):
  - a non-recursive `home.file.".local/bin"` with a directory `source` (a
    symlink of the whole directory; telling a directory from a file would
    mean reading the source at evaluation time);
  - a `claude` shim in any other `home.sessionPath` directory (for example
    `~/bin/claude`) or written outside Home Manager;
  - a `home.packages` entry that ships `bin/claude` (for example
    `pkgs.claude-code`). This one fails loudly at build time as a `buildEnv`
    collision on `bin/claude`; the fix is to remove that package (the
    dispatcher already passes everything else through to the real binary) or
    to set `programs.shmulcode.claude.enable = false`.
- A provider that is not `enable`d is still routable by `claude --provider <id>`
  through `${XDG_CONFIG_HOME:-$HOME/.config}/<command>/env` (its engine gets
  the registry env, `common.settings` and the pack args only; never
  `common.models.default`, Phase 20 D-25), but `--model auto`
  skips it.
- The native (anthropic) engine receives pack args and `--settings`, but not
  `common.models.default`.
- A duplicate `--mcp-config` is not de-duplicated: remove any hand-wired
  `--mcp-config` entry for a server a pack already supplies (the hosts config
  has one to remove at cutover).

## Rolling back

```bash
git switch main
home-manager switch --impure
```

The flake input causes no changes on `main`; nothing was activated.

## claudium (optional)

`programs.shmulcode.claudium.enable = true` (default `false`) installs the
`claudium` binary and links `~/.claude/skills/claudium` (one directory link; the
rest of `~/.claude` is untouched). The one-line CLAUDE.md pointer is exposed as
the read-only `programs.shmulcode.claudium.claudeMdFragment`; the **host**
composes it into the global `~/.claude/CLAUDE.md`. shmulcode never writes that
file and never uses `--append-system-prompt`, so `claude` passthrough stays
byte-exact (checks.claudium-integration proves launchers/dispatcher are
unchanged by the option).
