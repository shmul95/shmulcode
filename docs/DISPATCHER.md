# Dispatcher (`claude`)

## Overview

`claude` from this flake is a dispatcher. It is a strict superset of the real
Claude Code CLI: with no shmulcode flag it is indistinguishable from calling the
real binary. It execs the real binary by absolute store path, never through
`PATH`, and `claude-code` itself is never on the dispatcher's `PATH`.

Two shmulcode flags are interpreted and removed from argv before the real
binary sees it: `--provider <id>` and `--model <id>` (when the model is not a
native one). Everything else is forwarded in its original order.

## Decision table

| Invocation | Branch | argv to claude | env |
|---|---|---|---|
| no `--model`/`--provider` | passthrough | unchanged | unchanged |
| `--model <native alias or claude-*>` without `--provider` | passthrough | unchanged, including `--model` | unchanged |
| `--model <foreign id>` (resolves to p) | routed p | `--model <record.model>` + remaining argv | engine p |
| `--provider p` (non-native) [`--model ...`] | routed p | `--model <record.model>` + remaining argv | engine p |
| `--provider anthropic` [`--model x`] | routed native | `[--model x]` + remaining argv | routing env cleared |
| `--model auto` resolving to native | routed native | remaining argv (no `--model`) | routing env cleared |
| `--model auto` resolving to p | routed p | `--model <record.model>` + remaining argv | engine p |
| resolver error 64/65/66 | none | none | one stderr line, exit code, nothing exec'd |

`--model <m>` is inserted first, before any `--` the user passed. Tier aliases
(`opus`, `sonnet`, `haiku`) are forwarded as typed; the engine's tier env maps
them. The dispatcher has no tier mapping of its own.

## Passthrough guarantee

On the passthrough branch argv, environment, stdin and exit code reach the real
binary identical to a direct call. Mechanism: the environment is rebuilt from
`/proc/$$/environ` and the binary is exec'd through `env -i --`, which undoes
bash's own startup side effects (`SHLVL`, `PWD`). This is Linux only (like the
flake's systems). If the rebuild is impossible the dispatcher fails open to a
plain exec.

The only accepted diff is `_`, which the invoking shell sets for every command.
An ambient `SHELLOPTS=xtrace` is outside the guarantee: bash traces its own
startup before any script line runs, so the trace is emitted regardless.

Passthrough never writes a session record and prints at most one line: the
resume-guard warning (see Resume guard).

## Routed launches

Each non-native provider has an engine: an internal launcher reached only by
store path (not on `PATH`). The engine sets the provider's public env
(`ANTHROPIC_BASE_URL`, `ANTHROPIC_DEFAULT_{OPUS,SONNET,HAIKU}_MODEL`) from the
provider table, then sources the env file, so the env file still wins.

- Tiers: a provider missing a tier gets the next heavier tier of the same
  provider (haiku to sonnet to opus), so `/model` never sends a `claude-*` id to
  a gateway.
- `ANTHROPIC_DEFAULT_FABLE_MODEL` is the opus tier (the binary otherwise sends
  `claude-fable-*`).
- `CLAUDE_CODE_SUBAGENT_MODEL` is the provider's sonnet tier unless
  `models.subagent` overrides it.
- Hygiene: before applying its own env an engine unsets every `ANTHROPIC_*`
  variable, the subagent variable, and an explicit list of
  `CLAUDE_CODE_USE_BEDROCK`, `_VERTEX`, `_FOUNDRY`, `_GATEWAY`, `_MANTLE`,
  `_ANTHROPIC_AWS`, `_ANTHROPIC_GOOGLE_CLOUD`. The anthropic engine also unsets
  `CLAUDE_CODE_AUTO_MODE_SERVER`. The list is explicit and not a
  `CLAUDE_CODE_USE_*` glob, because a glob would wipe unrelated feature flags
  such as `CLAUDE_CODE_USE_POWERSHELL_TOOL`.
- The dispatcher never reads a key and does not pre-check credentials. The
  engine's exit 78 is the single source of credential errors.

### `SHMULCODE_ENV_FILE` on routed launches

Every provider engine reads `SHMULCODE_ENV_FILE` before its own env file. The
dispatcher passes the environment through unchanged, so without a rule one
override would be sourced by whichever provider the dispatcher chooses. With a
key-only env file, that sends provider A's key to provider B's gateway. The
rule is:

- The override is honoured only when you name the provider with `--provider`
  (directly or through an alias such as `zcode`). `SHMULCODE_ENV_FILE=x zcode`
  works as before, and so do `--provider P --model auto` and
  `SHMULCODE_ENV_FILE=x zcode --model auto`: with a named provider, auto only
  picks among that provider's models and never switches provider.
- A routed launch where the dispatcher chose the provider (`--model auto` or a
  foreign `--model <id>`, without `--provider`) is refused while
  `SHMULCODE_ENV_FILE` is set. The dispatcher prints one stderr line and exits
  64; nothing is exec'd.
- An inherited `SHMULCODE_PROVIDER` that names a different provider (you are
  inside a session of another provider) is refused the same way. Nested launches
  on the same provider are allowed.
- `--provider anthropic` is never refused. The native engine has no env/key
  stage and does not read the override.
- Passthrough ignores the override and leaves it in the environment untouched
  (D-01).

`--provider anthropic` clears `ANTHROPIC_API_KEY` and `ANTHROPIC_AUTH_TOKEN`
too: inside a zai session those hold the zai key and must never be sent to
Anthropic, so the launch uses the subscription only. To use a raw API key
against Anthropic, use passthrough (plain `claude`).

## Aliases

`zcode`, `deepcode` and `mimocode` are `claude --provider zai|deepseek|xiaomi`.
Each execs the dispatcher by store path. A conflicting user `--provider` is
last-wins (`zcode --provider deepseek` routes to deepseek). `grokcode` is a
legacy standalone launcher, not an alias.

## stderr lines

- A record warning, one line, on every routed launch that has one.
- `shmulcode: <reason>` for `--model auto` (which provider was chosen and why).
- The resume warning (below).

Nothing else is printed on passthrough.

## Scanner

The argv scanner (`dispatch/args.sh`) follows commander's rules: it knows which
options take a value, an optional value, or are variadic, so a value is never
mistaken for a flag. `-p` disables subcommand detection. shmulcode flags that
appear before a subcommand still route, and nothing is injected for a
subcommand invocation. `claude --model` with no value exits 64 with the
shmulcode usage message (an args.sh rule since Phase 16; bare claude would exit
1).

## Resume guard

Routed new sessions get an injected `--session-id <uuid>` and a record:

`${XDG_STATE_HOME:-$HOME/.local/state}/shmulcode/sessions/<uuid>.json`

```
{"v":1,"provider":"<id>","model":"<id>","started":"<timestamp>"}
```

A relative `XDG_STATE_HOME` is ignored, as the XDG Base Directory spec
requires, and `$HOME/.local/state` is used. With no absolute base, nothing is
recorded. `CLAUDE_CONFIG_DIR` is used as given for the `-c` lookup, because
Claude Code resolves it the same way from the same working directory.

Only ids and a timestamp: no paths, prompts or secrets. The file is mode 600
in a mode 700 directory and is written atomically. A failure (no `HOME`,
read-only filesystem, no uuid tool) skips recording silently and never blocks
the launch. If the caller passed `--session-id X`, X is recorded and nothing is
injected twice. Forks get their own record. An existing record is never
replaced: a `--session-id X` that is already recorded keeps its original
provider (claude rejects a duplicate id anyway).

Records are written before exec, so a launch that then fails (engine exit 78,
a claude argument error) leaves an orphan record for a session that never
existed. An orphan is harmless: it holds only ids and a timestamp, its uuid is
never reused, and the guard only reads records for ids it is asked about.
Orphans can be deleted at any time.

Lookup on `-r <uuid>` / `--resume <uuid>` uses that id. `-c` / `--continue`
uses the newest `<uuid>.jsonl` (by mtime) in Claude Code's project directory
for `$PWD` (honouring `CLAUDE_CONFIG_DIR`). Only names and mtimes are read.
The slug is the cwd with every non-`[A-Za-z0-9]` character replaced by `-`; a
slug longer than 200 characters matches by prefix and counts only when exactly
one directory matches. `-r` with no id (the picker) is unknown.

A found session with no record is treated as `anthropic` (it was started by
passthrough or before Phase 19). So the first `zcode -c` on a pre-Phase-19 zai
session warns once; that is a known false positive. A session that cannot be
determined produces no warning and no reuse.

When the effective provider differs from the session's, exactly one line is
printed to stderr before exec:

`shmulcode: warning: session <first 8 of uuid> started on <A>, resuming on <B> — some providers reject foreign sessions (deepseek: HTTP 422)`

It never prompts or blocks, and the exit status is unaffected. The effective
provider is the record's provider when routed, and `$SHMULCODE_PROVIDER`
(inherited) else `anthropic` on passthrough. A passthrough `claude -c` can
therefore print this one warning; argv, env and stdin are untouched. Set
`SHMULCODE_RESUME_GUARD=0` to opt out.

`--model auto` with `-c`/`-r` and a known session provider reuses that provider
and the recorded model, with reason `auto: resuming session on <provider>`.
With an unknown session it runs the normal auto choice plus an extra notice
line.

## Exit codes

64, 65 and 66 come from the resolver; 78 is engine credentials/config (single
source). 64 also covers a routed launch refused because of `SHMULCODE_ENV_FILE`
(see above). No new codes are added. 70 is an internal error, not a contract code.
73 is admin only. See `docs/EXIT-CODES.md`.

## XDG fallback

When `XDG_RUNTIME_DIR` is unset or empty, launcher key/env paths fall back to
`/run/user/$(id -u)`. The exit-78 message names the expanded path.

## Research findings

- No `--provider` flag exists in claude 2.1.347, so there is no clash with the
  flag the dispatcher consumes.
- A raw model id, including the `[1m]` form, reaches the gateway as typed;
  claude itself strips the suffix into the `context-1m-2025-08-07` beta header.
- `ps` shows the same `.claude-wrapped` process name as a direct call. `exec -a`
  is a no-op because the nixpkgs wrapper is a bash script, and the dispatcher
  process is replaced in place, so process matching is no worse than before.
- Teammate panes: pane env inheritance cannot be verified hermetically. Owner
  UAT item: run `zcode`, start an agent team in tmux, confirm a teammate pane
  sees `SHMULCODE_PROVIDER=zai` and talks to zai. No mechanism is added unless
  UAT fails.

## Maintenance

On every claude pin bump, re-run the global-flag probe table and the binary
var-name grep for `CLAUDE_CODE_USE_*`.

### After a claude-code pin bump

After any claude-code pin bump (a nixpkgs update that changes `claude-code`),
re-probe the SC7 global-flags-before-subcommand fixtures (the recorded
real-binary cases for global flags such as `--model`/`--settings` placed before
a subcommand; the fixtures are `argv-58`..`argv-74` in `tests/resolver-cases.nix`, run by
`checks.resolver-core`, plus the dispatcher subcommand cases in
`tests/dispatcher-cases.nix`; re-run the probe against the new binary with
`--help` and argument-parse errors only, then update the option inventory in
`dispatch/args.sh` and the fixtures), because the dispatcher's subcommand detection depends
on the CLI's argv grammar. This is a required step of every pin bump, not an
optional one.

## What is NOT here

Home Manager installing `claude` and pack args on routed launches shipped in Phase 20; see `docs/CONSUMER-MIGRATION.md`.
