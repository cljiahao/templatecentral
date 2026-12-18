<!-- templateCentral: vite-react@6.0.3 -->

# AGENTS.md — demo

## Stack

Vite 8 · React 19 · TypeScript strict · shadcn/ui · Tailwind CSS 4 · React Router 8
TanStack React Query 5 · React Hook Form + Zod · Vitest · pnpm · Node ≥24
Client-side SPA — no SSR, no API route handlers.

## Commands

```bash
pnpm dev          # dev server
pnpm build        # production build (tsc -b && vite build)
pnpm test         # run tests
pnpm check        # format + lint + typecheck
```

## File Layout

src/features/<name>/ — feature modules (api/, components/, hooks/, types.ts)
src/components/ui/ — shadcn primitives (CLI-managed, do not edit directly)
src/components/widgets/ — reusable composed components (project-owned)
src/router.tsx — route definitions (not filesystem convention)
src/lib/constants/env.ts — centralized VITE_* env access

## Skills

### Project skills — check here first

Skills in `.claude/skills/` are scoped to this project. Invoke with `/skill-name`.

| Skill          | What it does                        |
| -------------- | ----------------------------------- |
| `/vite-verify` | typecheck + lint + test in one pass |

Add new project skills here whenever you repeat a workflow more than once.

### templateCentral plugin skills — framework-level operations

| Skill                           | When to use                                                        |
| ------------------------------- | ------------------------------------------------------------------ |
| `templatecentral:add (feature)` | full feature: page + query hook + components (includes components) |
| `templatecentral:add (page)`    | new route + page component                                         |
| `templatecentral:add (form)`    | React Hook Form + Zod form                                         |
| `templatecentral:add (auth)`    | auth flow integration                                              |
| `templatecentral:standards`     | drift check, validation patterns                                   |

## Rules (always)

- `VITE_*` env vars are shipped to the browser — never API keys, tokens, or secrets
- All user input / API responses validated with Zod at every boundary
- Named exports only (except tooling configs); `function` declarations for components
- No secrets in code or `VITE_*` vars — use server-side proxy for sensitive calls
- Comments explain _why_, not _what_ — no commented-out code, no change-narration (`// was X, now Y`); own-line over trailing. See `templatecentral:standards (code-standards)`

## AI Harness

PreToolUse (Edit/Write/NotebookEdit): blocks secrets only (exit 2): `.env*` (except `.env.example`), `secrets/`, cert files (`.pem`/`.key`/`.secret`), `credentials.json`/`.netrc`; asks for human approval before editing CI/CD definitions (`.github/workflows/`, `.github/actions/`, `.azuredevops/`, `azure-pipelines/`, `azure-pipelines*.y[a]ml`, `.gitlab-ci.yml`, `Jenkinsfile`) and governance files (AGENTS.md, CLAUDE.md, `.claude/settings.json`, `.claude/hooks/`); project-specific guards live in `.claude/hooks/local/`, which re-sync never overwrites; a second Bash guard blocks `--no-verify`, hook-layer bypasses (`git -c core.hooksPath=…`, `git config core.hooksPath`), commits to protected branches, and force-pushes to them (incl. `--force-with-lease`, `HEAD:main`). Skills, specs, and all app code are unrestricted. SessionStart (startup/resume/clear/compact): re-injects AGENTS.md routing context + universal invariants so they survive compaction (PostCompact stdout is also injected as context and fires after compaction, but SessionStart additionally covers resume/startup, so it's the seeded mechanism here).
UserPromptSubmit: pattern-checks incoming prompts for injection phrases; exit 2 blocks the prompt.
PostToolUse: incremental type-check (`pnpm exec tsc --noEmit --incremental`) and a comment-hygiene scan (change-narration comments, oversized comment blocks — patterns from `.claude/comment-hygiene-patterns.txt`) after every Edit/Write. Both feedback-only — findings reach Claude as `additionalContext`, never a block.
Stop hook: runs the full test suite when there are uncommitted changes; exit 2 feeds failures to Claude via stderr; exit 0 on pass (Claude Code caps consecutive Stop continuations — 8 by default). SubagentStop: type-gates a subagent's uncommitted changes (read-only Explore/Plan agents skipped).
Hook wiring: every `settings.json` hook is `"command": "<bin>", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/<script>"]` — an array-valued `command` is silently ignored by Claude Code.
Git hooks: none — lefthook was removed from this repo (a pull request: Demo does not support it), so commit-time format/lint/typecheck/secret-scan run only via the Claude Code hooks above and CI.
CI (the CI host — the project's own pipelines, which already cover the harness gates, so no templateCentral gates template is seeded): the shared SHARED_TEMPLATES `pr_hygiene_pipeline` runs the gitleaks secret scan (`gitleaks_scan_job`) and the harness integrity check (`verify_harness_job`, which runs `.claude/verify-harness.sh`); the project pipeline also owns lint, typecheck, tests, changed-line coverage and lockfile-in-sync. No build pipeline or build-validation policy is defined for this repo yet — until one is, the git hooks above are the only gate.
Project skills: `.claude/skills/` | Manifest: `.claude/harness.json`
Context load order (context only — not enforcement, broad → specific): managed policy → `~/.claude/CLAUDE.md` → `CLAUDE.md` `@AGENTS.md` (optional, Claude Code) → this file → `.claude/rules/*.md` (lazy per-directory). Hard enforcement: PreToolUse hooks in `settings.json` only.

## Skills Security

- Review `SKILL.md` content before installing any third-party skill — treat skills like packages.
- Scope `allowed-tools:` in skill frontmatter to the minimum needed (e.g. `Bash(git *)` not `Bash`).
- Never install skills that hardcode secrets or make outbound network calls without an explicit allow-list.

## Git Workflow

**Branch source:** Always fork from an up-to-date `main`.
Before branching: `git fetch -p` then update `main` (`git checkout main && git pull --ff-only`). Fork the feature FROM the freshly-pulled `main`.

(The seeded hooks separately protect the common branch names `main`/`uat`/`develop` from direct commits and force-push regardless of which PR route you use — see "AI Harness" above. That protection is a fixed baseline safety net independent of the route table below; it is not "the route" this repo follows, just names the hooks always guard.)

<!-- Per-repo: below this line, document the protected-branch route table for THIS deployment (e.g. develop/uat, develop/staging/live, or trunk). The fetch-first step above is universal; the route clause is not. -->

## Skill capture

- A workflow done twice → author a `.claude/skills/<name>/` project skill and commit it, so the repo (and teammates) carry it, not just session memory. `/skill-audit` surfaces repeats from `.claude/skill-usage.log`.
- Don't vendor third-party plugin skills — re-author the workflow as a project skill tuned to this repo.

## Project-Specific Notes

<!-- [[post-harness]] — reserved for trace capture and meta-harness integration (v5.0+) -->
