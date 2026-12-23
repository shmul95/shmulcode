# providers/

One file per provider (dendritic): adding a provider is adding a file here,
nothing else. `lib/providers.nix` collects every `*.nix` in this directory.

Everything in these files is PUBLIC and non-secret: endpoints, model ids,
which variable carries the key, and where the usage/quota lives. The key
itself is never here; a host passes only `keyFile` (a runtime path string).

Fields:

| field         | meaning                                                              |
|---------------|----------------------------------------------------------------------|
| `description` | one line for `shmulcode list`                                        |
| `baseUrl`     | exported as `ANTHROPIC_BASE_URL` (null = host must supply it)         |
| `authVar`     | variable that carries the key (`ANTHROPIC_API_KEY` / `…_AUTH_TOKEN`) |
| `models`      | selector defaults: `default`, `opus`, `sonnet`, `haiku`, `subagent`   |
| `settings`    | extra Claude Code settings.json keys for this provider (see docs)    |
| `usage`       | `{ kind; url; label; color; }` or null — feeds the usage status line |

Additional fields (Phase 15):

| field     | meaning                                                                |
|-----------|------------------------------------------------------------------------|
| `command` | launcher binary name (defaults to the id; zai -> zcode, ...)            |
| `keyVar`  | variable looked up first in a shared key file (defaults to `authVar`); the value is still EXPORTED as `authVar` |
| `catalog` | curated model ids (strings; optional `[1m]` suffix sets oneM)           |
| `globs`   | patterns for model names this provider owns (e.g. `glm-*`)              |
| `native`  | non-null only for `anthropic` (subscription allowlist; never launched)  |

File name = provider id (no `id` field). Tiers (`models`) follow D-13/D-14:
verified-target ids first, the official Claude Code mapping as fallback.
`xiaomi` has no `usage` block: no public balance endpoint was found (D-18).

Usage kinds understood by `shmulcode-usage-refresh`: `deepseek-balance`,
`glm-quota`. Models and settings are DEFAULTS: a host overrides them per
instance or via `programs.shmulcode.common`.
