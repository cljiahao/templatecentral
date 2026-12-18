## AI Harness

Hooks tripwire secrets, `--no-verify` and bypasses, and scan comments after each edit; the Stop-gate runs the type-check (`see delta table for stack command`) and the tests, and exit 2 means fix the failures. A slow pre-push from the project's own tests is a task to fix, never to bypass. Before a push, run the read-only `code-reviewer` agent on the diff. Wiring, skill vetting, review and git workflow: `docs/harness.md`. Binding invariants: `docs/CONSTITUTION.md`.

## Security

Authenticate every route that reads or changes user data before its logic; keep one unauthenticated-rejected test. Keep secrets out of code, logs, builds. Checks, guards, hooks: allow-list, fail closed, test every fix. See `docs/CONSTITUTION.md` §7.
