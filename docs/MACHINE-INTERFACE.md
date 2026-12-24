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

So 78 means exactly "no readable, non-empty credential file", not "the
credentials are valid". The comment-only template that `shmulcode init <cmd>`
writes is non-empty, so it counts as present: `resolve` returns ok for it, and
`--model auto` treats that provider as configured. The launcher is still the
full validator and exits 78 when required variables are missing. That is why
the 78 remedy says to fill the file in after `init`, and points at
`shmulcode doctor <cmd>`, which checks the contents.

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

Baked paths are expanded the way the launcher expands them: every `$NAME` or
`${NAME}` reference is replaced from the environment, and an unset variable
becomes an empty segment. The one exception is `${XDG_RUNTIME_DIR}`: when it is
unset, `resolve` falls back to `/run/user/<uid>`. Other parameter-expansion
forms, such as `${NAME:-default}`, are not expanded. Keep baked paths to plain
references.

## Dispatcher env and argv contract (Phase 19)

What loom can rely on when it launches or inspects `claude` (the dispatcher; see
`docs/DISPATCHER.md`):

- `SHMULCODE_PROVIDER` and `SHMULCODE_MODEL` are exported only on routed
  launches. The provider is the provider id. The model is the tier's raw id when
  the record has a tier (for example `opus` becomes `glm-5.4`), else the
  record's model, else `default` for native with no model. Passthrough leaves
  both exactly as inherited, so a nested passthrough inside a routed session
  still sees the parent's values.
- On routed new sessions and routed forks the dispatcher injects
  `--session-id <uuid>` into the argv of the real binary. This is visible in
  argv and process listings. A caller-supplied `--session-id` is recorded, not
  duplicated. Passthrough never injects anything.
- `dispatch/args.sh` gains one additive output, `SHMULCODE_ARGS_SUBCOMMAND`
  (the leading subcommand, empty for none). Existing outputs are unchanged.
- Session records live in
  `${XDG_STATE_HOME:-$HOME/.local/state}/shmulcode/sessions/<uuid>.json`
  (`{v,provider,model,started}`, file mode 600, directory mode 700).
- Exit codes are unchanged: 64/65/66 resolver, 78 engine credentials/config,
  70 internal. `claude --model` without a value exits 64 (an args.sh rule since
  Phase 16; bare claude would exit 1).
- 64 is also returned, with one stderr line and nothing exec'd, when
  `SHMULCODE_ENV_FILE` is set on a routed launch whose provider was not named
  (with `--provider` or an alias), or inside a session of another provider
  (an inherited `SHMULCODE_PROVIDER` that differs). `--provider anthropic` and
  passthrough are never refused. See `docs/DISPATCHER.md`.
- `shmulcode models` and `shmulcode resolve` output and exit codes are
  unchanged by this phase.

## Completions (bash and zsh)

What is completed, for `claude`:

- `--provider <TAB>` completes the provider ids.
- `--model <TAB>` completes the native aliases, `auto`, every listed model id
  (with its `[1m]` form where the provider sets one) and the raw tier ids.
- After `--provider P` on the same line, `--model` offers only `auto`, the tier
  slots P defines (`default`, `opus`, `sonnet`, `haiku`; never `subagent`) and
  P's own ids. For the native provider it offers the aliases and `auto`. An
  unknown P falls back to the full list.
- Both the separated form and the `=` form (`--model=gl<TAB>`) work.

The word lists are static. They are rendered at build time from the same data
as `shmulcode models --json`, and the subcommand list is read from the launcher
scanner, so completion cannot drift from the listing. No process runs at TAB
time.

Where the files land, inside the `shmulcode` package (flake build and Home
Manager alike):

- `share/bash-completion/completions/claude`
- `share/zsh/site-functions/_claude`

Home Manager links them through `home.packages`. bash-completion finds the bash
file through the `share/` directory next to a `bin/` directory on `PATH`. zsh
needs the profile's `share/zsh/site-functions` on `fpath` before `compinit`
(Home Manager's zsh module does this). On NixOS with per-user profiles, the
system must link `/share/bash-completion` and `/share/zsh`
(`environment.pathsToLink`).

Everything that is not a `--model` or `--provider` value falls back to default
completion, or to a `claude` completion registered earlier in the same bash
session. That covers a leading subcommand and any position after a bare `--`.
Claude Code 2.1.347 ships no completion of its own.

Human UAT checklist, in a fresh bash and a fresh zsh:

1. `claude --model <TAB>` lists the aliases, `auto` and the model ids.
2. `claude --provider <TAB>` lists the provider ids.
3. `claude --provider zai --model <TAB>` lists only `auto`, zai's slots and
   zai's ids.
