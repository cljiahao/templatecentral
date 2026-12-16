## AI Harness
Hooks tripwire secrets, `--no-verify` and bypasses, and type-check (`see delta table for stack command`) after each edit; Stop-gate exit 2: fix the failures. Before a push, run the read-only `code-reviewer` agent on the diff. Wiring, skill vetting, review and git workflow: `docs/harness.md`. Binding invariants: `docs/CONSTITUTION.md`.

## Security
Authenticate every route that reads or changes user data before its logic; keep one unauthenticated-rejected test. Keep secrets out of code, logs, builds. Checks, guards, hooks: allow-list, fail closed, test every fix. See `docs/CONSTITUTION.md` §7.
