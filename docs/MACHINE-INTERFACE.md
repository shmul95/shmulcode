# Machine interface

## Overview

The machine interface lives on the `shmulcode` admin command, never on `claude`.
It prints data and decisions; it never execs Claude Code or a launcher, and it
never prints a key value or a key path.

Every JSON document carries `"v": 1`. Additive fields are allowed within v1;
renames and removals are not. Consumers (loom) must ignore unknown fields.

## `shmulcode models [--json]`

Lists providers, tiers and model ids from the provider table. `--json` prints
one line:

```json
{"v":1,"providers":[{"id":"deepseek","command":"deepcode","default":"deepseek-flash[1m]","globs":["deepseek-*"],"native":false,"tiers":{"default":"deepseek-flash[1m]","haiku":"deepseek-flash","opus":"deepseek-v4-pro[1m]","sonnet":"deepseek-flash[1m]","subagent":null}}],"models":[{"id":"deepseek-flash","provider":"deepseek","default":true,"oneM":true,"tiers":["default","haiku","sonnet"]}],"native":{"provider":"anthropic","prefix":"claude-","aliases":["default","best","fable","sonnet","opus","haiku","opusplan"],"oneM":true},"auto":{"chain":["anthropic","zai","deepseek"],"thresholds":{"5h":90,"7d":95}}}
```

- `tiers` in a provider carries the raw tier ids (with a `[1m]` suffix where the
  provider sets one). `models[].id` is the base id without the suffix.
- `oneM` is true when any tier id of that model carries `[1m]`.
- `globs` are match patterns (`*` wildcard), not a list of ids.
- Native aliases are listed once under `native`; they are not expanded per model.
- There is no `configured` field: the listing is table data, not credential state.

## `shmulcode resolve --model X [--provider P] [--json]`

Prints the decision the launcher would make, from the same resolver
(`dispatch/resolve.jq`). Argv is scanned by the launcher's own scanner, so
`--model x`, `--model=x`, last-wins and the missing-value messages are identical.
`--json` may appear anywhere. Any other token, a bare `--`, or neither
`--model` nor `--provider` is a usage error (64).

Success record (stdout with `--json`; exit 0):

```json
{"v":1,"ok":true,"provider":"zai","model":"glm-5.4","tier":null,"native":false,"warning":null,"auto":false,"reason":null}
```

Error record (with `--json` it is also printed on stdout):

```json
{"v":1,"ok":false,"code":65,"message":"shmulcode: unknown model 'nope' — no provider offers it and no --provider was given"}
```

An error prints exactly one line on stderr. A non-null `warning` is printed as
one stderr line in both modes. Without `--json` the success output is one line:
`provider=<p> model=<m|-> tier=<t|-> native=<bool>`, with
` auto reason=<reason>` appended for auto records.

### Exit codes

| Code | Meaning |
| ---- | ------- |
| 0 | decision printed |
| 64 | usage error |
| 65 | unknown model |
| 66 | ambiguous model (matches 2+ providers) |
| 78 | explicit non-native provider has no readable credential |
| 73 | admin `init` only; `resolve` never returns it |
| 70 | internal error (EX_SOFTWARE); not a contract code |

70 is not a contract code. Treat any code outside {0, 64, 65, 66, 78} as
meaning shmulcode itself is broken.

### The 78 rule

For a non-auto result on a non-native provider, `resolve` tests the credential
path with `-f`, `-r` and `-s` (regular, readable, non-empty). The file is never
opened. Passing the test is necessary, not sufficient: the launcher still
validates the env file. Native (anthropic) results never return 78. The message
names the provider and the remedy only, never a path.

### `--model auto`

`auto` uses the real usage cache and the credential state (same readability
test) and returns an auto record (`"auto": true`, with a one-line `reason`).
It never returns 78 or 66. `--provider P --model auto` restricts the chain to
`[P]`. A missing or torn usage cache fails open (everything under threshold).

### Credential path rule

Each non-native provider has one credential path: the Home Manager `keyFile`
when baked, else `envFile`, else the runtime default
`${XDG_CONFIG_HOME:-$HOME/.config}/<command>/env`. The flake package uses the
runtime default for every provider. `SHMULCODE_ENV_FILE` is ignored. The Home
Manager build uses the Home Manager-merged provider table.

## Completions (bash and zsh)

Installed with the `shmulcode` package under `share/`; see the install notes below.
