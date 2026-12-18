<!-- templateCentral: nextjs@6.1.0 -->
# AGENTS.md — Demo

> STOP — Next.js breaking changes: `cookies()`, `headers()`, `params`, `searchParams` are
> ALL async. `middleware.ts` is replaced by `proxy.ts`. Verify before writing route handlers.

## Stack
Next.js · App Router · TypeScript strict · Chakra UI · Vitest · Playwright · pnpm · Node
Stack versions: tracked in the templateCentral plugin's `.claude/rules/nextjs.md` (`<skill-dir>/../../`)

## Commands
```bash
pnpm dev          # dev server
pnpm build        # production build
pnpm test         # run test suite
pnpm check        # format:check + lint + typecheck
```

## File Layout
src/app/                — app router (pages, layouts, route handlers)
src/app/api/            — API route handlers
src/components/         — Chakra UI-based components
src/lib/                — AWS SDK clients, auth, instance registry, audit
scripts/                — local dev + e2e helper scripts

## Skills

### Project skills — check here first
Skills in `.claude/skills/` are scoped to this project. Invoke with `/skill-name`.

| Skill | What it does |
|-------|-------------|
| `/next-verify` | typecheck + lint + test in one pass |
| `/next-migrate` | Drizzle push/migrate with safety gate (n/a — Demo has no ORM/Drizzle layer; kept for templateCentral parity, will no-op) |

### templateCentral plugin skills — framework-level operations
| Skill | When to use |
|-------|-------------|
| `templatecentral:add (auth)` | JWT/OAuth/session auth |
| `templatecentral:add (database)` | connect Drizzle/Kysely/Mongoose |
| `templatecentral:add (feature)` | full feature: page + API route + hooks; also the route for a reusable UI component |
| `templatecentral:add (endpoint)` | API route with auth guard |
| `templatecentral:migrate` | DB migrations or framework upgrades |
| `templatecentral:standards` | drift check, validation patterns |

## Rules (always)
- TypeScript strict — no `any`, no `@ts-ignore`
- All user input validated with Zod at every boundary
- Comments explain *why*, not *what* — no commented-out code, no change-narration (`// was X, now Y`); own-line over trailing. See `templatecentral:standards (code-standards)`
- Portal-specific invariants (no proxying, no auth logic, no DB) — see `docs/CONSTITUTION.md`, which takes precedence over this file on conflict.

## Project-Specific Notes
- `docs/CONSTITUTION.md` — binding invariants for this service (portal boundaries, protected files, quality gate, branch discipline). Read before making changes; it wins on conflict with this file.
- `TODO.md` — improvement backlog, source-verified against code. Check before starting unrelated work.
- CI/CD runs on the CI host (`azure-pipelines/*.yaml`, extending `Example-Org/SHARED_TEMPLATES`) — not GitHub Actions. The templateCentral harness's CI quality-gate step (coverage/changelog/readme/comment-hygiene checks) is not yet wired into this pipeline; see `FUTURE.md`.
- `dev`/`build` pin `--webpack`: Turbopack (Next 16's default) breaks Emotion SSR hydration for Chakra UI ([chakra-ui/chakra-ui #10098](https://github.com/chakra-ui/chakra-ui/issues/10098), acknowledged upstream, unresolved). `server.ts` (custom server — used by `pnpm start` and the Playwright e2e `webServer`) doesn't go through the CLI, so it needs the same fix passed as `next({ webpack: true })` instead of a flag. Remove both once fixed upstream.
<!-- [[post-harness]] — reserved for trace capture and meta-harness integration (v5.0+) -->

## AI Harness
PreToolUse (Edit/Write/NotebookEdit): blocks secrets only (exit 2): `.env*` (except `.env.example`/`.env.default`), `secrets/`/`.secrets/`, cert files (`.pem`/`.key`/`.p12`/`.pfx`/`.secret`), `credentials.json`/`.netrc`; asks for human approval before editing CI/CD definitions (`.github/workflows/`, `.github/actions/`, `.azuredevops/`, `azure-pipelines/`, `azure-pipelines*.y[a]ml`, `.gitlab-ci.yml`, `Jenkinsfile`) and governance files (`AGENTS.md`, `CLAUDE.md`, `docs/CONSTITUTION.md`, `.claude/settings*.json`, `.claude/hooks/*`, harness manifest/verifier, the dependency-audit allowlist `.claude/dep-audit-allow.txt`, `lefthook.yml`, `.gitleaks.toml`, `Dockerfile`). Project-specific guards live in `.claude/hooks/local/`, which re-sync never overwrites: `protect-files-local.sh` asks before `package.json` and `CHANGELOG*` edits, and `user-prompt-guard-local.cjs` adds the `gho_`/`ghs_` and inline-credential prompt patterns. A second Bash guard blocks `--no-verify`, hook-layer bypasses (`LEFTHOOK=0`, `git -c core.hooksPath=…`, `git config core.hooksPath`), commits to protected branches, and force-pushes to them (incl. `--force-with-lease`, `HEAD:main`). Skills, specs, and all app code are unrestricted. SessionStart (startup/resume/clear/compact): re-injects AGENTS.md routing context + universal invariants so they survive compaction.
UserPromptSubmit: pattern-checks incoming prompts for injection phrases and inline credentials; exit 2 blocks the prompt.
PostToolUse: incremental type-check (`pnpm exec tsc --noEmit --incremental`) and a comment-hygiene scan (change-narration comments, oversized comment blocks — patterns from `.claude/comment-hygiene-patterns.txt`) after every Edit/Write. Both feedback-only — findings reach Claude as `additionalContext`, never a block.
Stop hook: runs the full test suite when there are uncommitted changes; exit 2 feeds failures to Claude via stderr; exit 0 on pass (`stop_hook_active` guard prevents loops). SubagentStop: type-gates a subagent's uncommitted changes (read-only Explore/Plan agents skipped).
Hook wiring: every `settings.json` hook is `"command": "<bin>", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/<script>"]` — an array-valued `command` is silently ignored by Claude Code.
Git hooks (lefthook): pre-commit runs format/lint/typecheck + gitleaks secret-scan on staged files, plus a readme-coupling staleness warning and a comment-hygiene warning; commit-msg enforces Conventional Commits; pre-push runs the quality gate + harness integrity check.
CI: the project's own pipelines (`azure-pipelines/*.yaml`, extending `Example-Org/SHARED_TEMPLATES`) run the harness integrity check (`verify_harness_job`) and the gitleaks secret scan (`gitleaks_scan_job`) on every PR, plus tests and the dependency audit.
Project skills: `.claude/skills/` | Manifest: `.claude/harness.json`
Context load order (context only — not enforcement, broad → specific): managed policy → `~/.claude/CLAUDE.md` → `CLAUDE.md` `@AGENTS.md` (optional, Claude Code) → this file → `.claude/rules/*.md` (lazy per-directory). Hard enforcement: PreToolUse hooks in `settings.json` only.

## Skills Security
- Review `SKILL.md` content before installing any third-party skill — treat skills like packages.
- Scope `allowed-tools:` in skill frontmatter to the minimum needed (e.g. `Bash(git *)` not `Bash`).
- Never install skills that hardcode secrets or make outbound network calls without an explicit allow-list.

## Git Workflow

**Branch source:** Always fork from an up-to-date `main`.
Before branching: `git fetch -p` then update `main` (`git checkout main && git pull --ff-only`). Fork the feature FROM the freshly-pulled `main`.

(The seeded hooks separately protect `main`/`uat`/`develop` from direct commits and force-push regardless of which PR route you use — see "AI Harness" above.)

PR route: `feat/*` / `fix/*` / `chore/*` branches → `develop` (squash) → `main` (basic merge, no fast-forward) → back-merge `main` → `develop` (basic merge, no fast-forward, opened by the nprd pipeline). `main`'s policy allows no-fast-forward only. `develop`'s allows both, because it receives squashed feature PRs and no-fast-forward back-merges — CI scopes the merge-strategy policy to the target branch, so it cannot distinguish the two. Squash for feature PRs is therefore convention, not enforcement: `gen-pr` passes `--squash true` and the back-merge task passes `noFastForward`. See `docs/CONSTITUTION.md` §8 and `azure-pipelines/PR.AGENT.md`.

## Skill capture
- A workflow done twice → author a `.claude/skills/<name>/` project skill and commit it, so the repo (and teammates) carry it, not just session memory. `/skill-audit` surfaces repeats from `.claude/skill-usage.log`.
- Don't vendor third-party plugin skills — re-author the workflow as a project skill tuned to this repo.

<!-- BEGIN:nextjs-agent-rules -->

# This is NOT the Next.js you know

This version has breaking changes — APIs, conventions, and file structure may all differ from your training data. Read the relevant guide in `node_modules/next/dist/docs/` (resolved from this file's directory; in monorepos the `next` package may not be visible from the repo root) before writing any code. Heed deprecation notices.

This block is written and re-added by `next dev` — verify at `node_modules/next/dist/server/lib/generate-agent-files.js`. Removing it from a diff only re-creates the uncommitted change; committing it with your work keeps the tree clean.

<!-- END:nextjs-agent-rules -->
