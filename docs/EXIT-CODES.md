# Exit codes (frozen, v2.0)

| Code | Meaning | Emitted by |
| ---- | ------- | ---------- |
| 0 | OK; for launchers, claude's own exit code passes through `exec` | launcher, admin |
| 64 | Usage error (EX_USAGE) | admin, resolver (bad invocation) |
| 65 | Unknown model (EX_DATAERR) | resolver (Phase 16, live) |
| 66 | Ambiguous model: id or glob matched 2+ providers (EX_NOINPUT) | resolver (Phase 16, live) |
| 73 | Cannot create file (EX_CANTCREAT) | admin init |
| 78 | Config/credentials error (EX_CONFIG) | launcher, admin doctor |

Codes 65 and 66 first fire in Phase 16 (the pure resolver,
`dispatch/resolve.jq`); 64 also covers resolver usage errors (unknown
--provider, missing --model/--provider value, missing tier). The resolver
never emits 78 — credential errors stay in the launcher engine. The table is
frozen; do not renumber.
