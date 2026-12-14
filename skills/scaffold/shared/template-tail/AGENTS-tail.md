## AI Harness
Hooks in `.claude/settings.json` are a best-effort tripwire for secrets, `--no-verify` and hook bypasses; they ask a human before edits to CI, AGENTS.md, CLAUDE.md and `.claude/{settings.json,hooks/}`. After each edit a type-check (`see delta table for stack command`) and a comment scan report findings; Stop-gate exit 2 means fix the failures. Hook wiring: `docs/harness.md`.

## Skills Security
Vet a third-party `SKILL.md` like a package: never install one that hardcodes secrets or makes outbound calls; scope `allowed-tools:` minimally; never vendor. A workflow done twice becomes a committed project skill.

## Security
No hook enforces these. Authenticate every route that reads or changes user data before its logic; keep one unauthenticated-rejected test. Keep secrets out of code, logs, builds. Checks, guards, hooks: allow-list, fail closed, test every fix. See `docs/CONSTITUTION.md` §7.

## Git Workflow
Branch from fresh `main` (`git fetch -p`, `git pull --ff-only`).
Fix stale docs in the same change; `scripts/check-docs.sh` checks them.
Before a push: run the `code-reviewer` agent on the diff.
Merge only the commit you verified and reviewed: right before the merge run `bash scripts/check-head-match.sh <full-sha>` (local HEAD, the verified sha and the remote branch head must match; git only, any host), and use the host's head-matched merge option when it has one (GitHub: `gh pr merge --match-head-commit <full-sha>`).

A failing gate: fix its cause, never suppress it; change a gate or rule only in its own reviewed change.
