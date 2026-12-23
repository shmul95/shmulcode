# Exit codes (frozen, v2.0)

| Code | Meaning | Emitted by |
| ---- | ------- | ---------- |
| 0 | OK; for launchers, claude's own exit code passes through `exec` | launcher, admin |
| 64 | Usage error (EX_USAGE) | admin |
| 65 | Unknown model (EX_DATAERR) | v2.0 resolver (Phase 16) |
| 66 | Ambiguous model: a glob matched 2+ providers (EX_NOINPUT) | v2.0 resolver (Phase 16) |
| 73 | Cannot create file (EX_CANTCREAT) | admin init |
| 78 | Config/credentials error (EX_CONFIG) | launcher, admin doctor |

Codes 65 and 66 are reserved in Phase 15: no code emits them yet. The table
is frozen; do not renumber.
