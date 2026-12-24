# Migrating from v1

## What changed

| | v1 | v2 |
|---|---|---|
| Scope | config framework: 22 agents, 5 skills, `qrouter` | launcher layer only: one parameterized wrapper, three providers |
| Entry point | hand-written `private/*.nix` wrappers | `nix run …#<instance>`, `packages.default`, `programs.shmulcode.*` |
| Provider config | scattered per wrapper | entirely in the runtime env file |

v1 is **not lost**: it lives on branch `v1` and tag `v1.0.0`.

```bash
git fetch --tags
git switch v1        # the old tree
# or: git show v1.0.0:<path>
```

The v2 rewrite replaced `main` in place, so no force-push was involved and the v1
history is intact.

## The `mimo` → `mimocode` rename

The old command was `mimo`; the launcher is now `mimocode` (provider id `xiaomi`). Two ways to cope:

- Use `mimocode` (recommended — it matches the instance/env-file name).
- Keep the old binary name via the Home Manager module:

  ```nix
  programs.shmulcode.providers.xiaomi = {
    enable = true;
    command = "mimo";     # binary name only
    envFile = config.age.secrets."mimocode-env".path;
  };
  ```

  A renamed binary still resolves `<launcher>/env` (here `mimocode`), so the env
  file and the `shmulcode init mimocode` hint stay correct.

## Moving an existing setup

1. Point the launcher at your existing env file. Either set
   `programs.shmulcode.providers.<id>.envFile` to it, or run
   `shmulcode init <name>` and paste the values in.
2. Delete any hand-written wrapper (the old `private/mimocode.nix` /
   `private/deepcode.nix` style files). They were the copy-paste drift this
   project exists to remove.
3. Keep provider config in the env file. For example, DeepSeek:

   ```bash
   export ANTHROPIC_BASE_URL="https://api.deepseek.com/anthropic"
   export ANTHROPIC_MODEL="deepseek-flash"
   export ANTHROPIC_DEFAULT_SONNET_MODEL="deepseek-flash"
   export ANTHROPIC_DEFAULT_OPUS_MODEL="deepseek-flash"
   export ANTHROPIC_DEFAULT_HAIKU_MODEL="deepseek-flash"
   export ANTHROPIC_AUTH_TOKEN="…"
   ```

   Mapping all three aliases to one model avoids 404s in the `/model` picker when
   the provider serves only one model.

4. Do **not** put provider variables in `home.sessionVariables` — that leaks one
   provider's routing into every `claude` invocation in the session. Per-process
   env-file sourcing is the contract.

## Verifying the move

```bash
shmulcode list                       # all three providers, env paths, present/missing
shmulcode doctor mimocode            # resolution trace + variable presence
mimocode --version                   # reaches the real claude
mimocode                             # TUI opens; Ctrl-C returns cleanly
```

## v2.0 provider ids

The old `instances` option is gone (breaking, accepted: no third-party
users). Use `programs.shmulcode.providers.<id>`, keyed by registry provider id
(`providers/<id>.nix`).

| Old launcher | Provider id | Key variable (shared key file) |
|--------------|-------------|--------------------------------|
| `mimocode` | `xiaomi` | `MIMO_API_KEY` |
| `deepcode` | `deepseek` | `DEEPSEEK_API_KEY` |
| `zcode` | `zai` | `ZAI_API_KEY` |

`grokcode` has no registry entry: use an ad-hoc id with `command`, `envFile`
or `extraEnv.ANTHROPIC_BASE_URL`. Launcher binaries keep their names
(`mimocode`/`deepcode`/`zcode`) until the Phase 19 shims.

```nix
programs.shmulcode.providers = {
  xiaomi = { enable = true; envFile = config.age.secrets."mimocode-env".path; };
  deepseek = { enable = true; envFile = config.age.secrets."deepcode-env".path; };
  zai = { enable = true; envFile = config.age.secrets."zcode-env".path; gsdGateExempt = true; };
};
```

An old full env file stays an `envFile`. Use `keyFile` only for a dedicated key
secret (a raw key or `<KEYVAR>=` lines), e.g.
`zai = { enable = true; keyFile = config.age.secrets."zai-key".path; };`.

- **Shared key file**: one file may hold several per-provider key variables
  (`ZAI_API_KEY=`, `DEEPSEEK_API_KEY=`, `MIMO_API_KEY=`). The launcher looks up
  the provider's `keyVar` first. Without it, it falls back only when the file is
  unambiguously single-provider: `ANTHROPIC_API_KEY=` when that is the file's
  only credential assignment (`*_KEY`/`*_TOKEN`/`*_SECRET`), or a raw key when it
  is the file's only line. Otherwise it exits 78 and sends nothing: another
  provider's key is never used. Paths shown are placeholders
  (`/run/agenix/<name>`); never put key material in the flake.
- **Models**: `providers.<id>.extraModels = [ "model-id" ]` adds exact ids to the
  catalog; tier overrides use `providers.<id>.models.opus = "..."` (slots
  `default`, `opus`, `sonnet`, `haiku`, `subagent`). The resulting public data
  is exposed as `programs.shmulcode.catalog` (store JSON, no key paths).
- **Native-collision guard (REG-05)**: a provider model id that collides with a
  native Claude id is rejected by the `registry-collisions` flake check.
- **Usage cache aliasing**: cache entries are now keyed by provider id. Legacy
  keys are aliased on read: `claude` -> `anthropic`, `zcode` -> `zai`,
  `deepcode` -> `deepseek`, `mimocode` -> `xiaomi`. Writers migrate entries on
  the next refresh; status-line labels are now provider ids.
- Exit codes are frozen in [EXIT-CODES.md](EXIT-CODES.md).

## v2.0 Home Manager owns `claude`

The module now installs the `claude` dispatcher itself, with two ownership
assertions (`programs.claude-code.package = null`, no `.local/bin/claude`
shim). See "Home Manager now owns `claude`" in `docs/CONSUMER-MIGRATION.md`.
