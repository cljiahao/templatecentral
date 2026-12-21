## AI Harness

Hooks guard secrets, `--no-verify` and comments; the Stop-gate runs the type-check (`see delta table for stack command`) and the tests: exit 2 means fix the failures. Before a push, run the read-only `code-reviewer` agent on the diff. A correction you repeat becomes a check (hook, lint rule, test), not a note. Details: `docs/harness.md`.

## Security

Authenticate every route that reads or changes user data before its logic; keep one unauthenticated-rejected test. Keep secrets out of code, logs, builds. Checks, guards, hooks: allow-list, fail closed, test every fix. See `docs/CONSTITUTION.md` §7.
