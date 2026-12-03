## AI Harness
Hooks in `.claude/settings.json` block secret files, `--no-verify` and other hook bypasses; they ask a human before edits to CI, AGENTS.md, CLAUDE.md and `.claude/{settings.json,hooks/}`. After each edit an incremental type-check (`see delta table for stack command`) and a comment scan report findings; Stop-gate exit 2 means fix the failures. The dependency vulnerability audit runs in CI only (`ci-gates.sh deps`), not locally, because it needs network access and checks advisories, not code quality. Hook wiring and own guards: `docs/harness.md`.

## Skills Security
Vet a third-party `SKILL.md` like a package: never install one that hardcodes secrets or makes outbound calls; scope `allowed-tools:` minimally; never vendor. A workflow done twice becomes a committed project skill.

## Security
No hook enforces these. Authenticate every route that reads or changes user data before its logic, and keep one unauthenticated-rejected test for it. Keep secrets out of code, logs and build output. Checks, guards, hooks: allow-list, fail closed, test every fix. See `docs/CONSTITUTION.md` §7.

## Git Workflow
Branch from a fresh `main` (`git fetch -p`, `git pull --ff-only`).
Fix a stale README or doc in the same change; `scripts/check-docs.sh` checks them.
Before a push: `scripts/record-review.sh`.
