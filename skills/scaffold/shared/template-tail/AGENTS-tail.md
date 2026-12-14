## AI Harness
Hooks in `.claude/settings.json` are a best-effort tripwire for secrets, `--no-verify` and hook bypasses; they ask before editing CI, AGENTS.md, CLAUDE.md or `.claude/{settings.json,hooks/}`. Each edit runs a type-check (`see delta table for stack command`) and a comment scan; Stop-gate exit 2: fix the failures. Wiring: `docs/harness.md`.

## Skills Security
Vet a third-party `SKILL.md` like a package: never install one that hardcodes secrets or makes outbound calls; scope `allowed-tools:` minimally; never vendor. A workflow done twice becomes a project skill.

## Security
Authenticate every route that reads or changes user data before its logic; keep one unauthenticated-rejected test. Keep secrets out of code, logs, builds. Checks, guards, hooks: allow-list, fail closed, test every fix. See `docs/CONSTITUTION.md` §7.

## Git Workflow
Branch from fresh `main` (`git pull --ff-only`). Fix stale docs in the same change (`scripts/check-docs.sh`). Before a push: run `code-reviewer` on the diff. Merge only the verified commit: `scripts/check-head-match.sh <sha>`, then `gh pr merge --match-head-commit <sha>`.

A failing gate: fix its cause, never suppress; change gates only in their own reviewed change.
