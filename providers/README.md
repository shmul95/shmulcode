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

Usage kinds understood by `shmulcode-usage-refresh`: `deepseek-balance`,
`glm-quota`. Models and settings are DEFAULTS: a host overrides them per
instance or via `programs.shmulcode.common`.
