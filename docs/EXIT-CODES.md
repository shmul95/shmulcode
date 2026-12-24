# Exit codes (frozen, v2.0)

| Code | Meaning | Emitted by |
| ---- | ------- | ---------- |
| 0 | OK; for launchers, claude's own exit code passes through `exec` | launcher, admin |
| 64 | Usage error (EX_USAGE) | admin, `shmulcode resolve`, resolver (bad invocation) |
| 65 | Unknown model (EX_DATAERR) | resolver (Phase 16, live), `shmulcode resolve` |
| 66 | Ambiguous model: id or glob matched 2+ providers (EX_NOINPUT) | resolver (Phase 16, live), `shmulcode resolve` |
| 73 | Cannot create file (EX_CANTCREAT) | admin init |
| 78 | Config/credentials error (EX_CONFIG) | launcher, admin doctor, `shmulcode resolve` (explicit provider without a readable credential path) |

Codes 65 and 66 first fire in Phase 16 (the pure resolver,
`dispatch/resolve.jq`); 64 also covers resolver usage errors (unknown
--provider, missing --model/--provider value, missing tier). The resolver
never emits 78: the jq resolver stays pure, and only the `shmulcode resolve` CLI
emits 78, after a readability test of the credential path. The table is
frozen; do not renumber.

Exit 70 (EX_SOFTWARE) is an internal shmulcode error (for example an unreadable
baked table). It is not a contract code and never means 78; consumers treat any
code outside {0, 64, 65, 66, 78} as shmulcode being broken.

The dispatcher (`claude`, Phase 19) reuses 64/65/66 (resolver) and 78 (engine,
single source), adds no codes, and uses 70 only internally (not part of the
contract). `claude --model` without a value exits 64 (an args.sh rule since
Phase 16; bare claude would exit 1). A routed launch is also refused with 64
when `SHMULCODE_ENV_FILE` is set and the provider was not named with
`--provider`, or an inherited `SHMULCODE_PROVIDER` names another provider
(see `docs/DISPATCHER.md`).
