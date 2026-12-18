<!-- templateCentral: nextjs@6.0.0 -->

# AGENTS.md — demo

> STOP — Next.js 16 breaking changes: `cookies()`, `headers()`, `params`, `searchParams` are
> ALL async. `middleware.ts` is replaced by `proxy.ts`. Verify before writing route handlers.

## Stack
Next.js 16 · App Router · TypeScript strict · Tailwind CSS 4 · Vitest · pnpm · Node ≥24

## Commands
```bash
pnpm dev          # dev server
pnpm test         # unit tests
pnpm check        # lint, typecheck, test
```

## File Layout
```
src/app/               — routes, layouts and pages
src/components/       — shared UI components
src/features/         — feature modules (api, hooks, components)
src/lib/              — clients, constants and utilities
```

## Skills

### Project skills — check here first

Skills in `.claude/skills/` are scoped to this project. Invoke with `/skill-name`.

| Skill           | What it does                                                      |
| --------------- | ----------------------------------------------------------------- |
| `/next-verify`  | typecheck + lint + test in one pass                               |
| `/next-migrate` | Drizzle push/migrate with safety gate (once database is wired up) |

Add new project skills here whenever you repeat a workflow more than once.

### templateCentral plugin skills — framework-level operations

| Skill                            | When to use                                                  |
| -------------------------------- | ------------------------------------------------------------ |
| `templatecentral:add (auth)`     | JWT/OAuth/session auth                                       |
| `templatecentral:add (database)` | connect Drizzle/Kysely/Mongoose                              |
| `templatecentral:add (feature)`  | full feature: page + API route + hooks (includes components) |
| `templatecentral:add (endpoint)` | API route with auth guard                                    |
| `templatecentral:migrate`        | DB migrations or framework upgrades                          |
| `templatecentral:standards`      | drift check, validation patterns                             |

## Rules (always)
- Named exports only in application code
- Validate every request body with Zod
- No secrets in `NEXT_PUBLIC_*` variables

## AI Harness

PreToolUse: blocks secrets and CI pipeline files only (exit 2): `.env*` (except `.env.example`), `.github/workflows/`, cert files (`.pem`/`.key`/`.secret`), `credentials.json`/`.netrc`; a second Bash guard blocks `--no-verify` and force-pushes to protected branches. Skills, specs, and all app code are unrestricted. SessionStart (startup/resume/clear/compact): re-injects AGENTS.md routing context + universal invariants so they survive compaction (PostCompact is observability-only and cannot inject).
UserPromptSubmit: pattern-checks incoming prompts for injection phrases; exit 2 blocks the prompt.
PostToolUse: `pnpm exec tsc --noEmit --incremental 2>&1 | tail -5` after every Edit/Write. Feedback-only.
Stop hook: runs full test suite; exit 2 feeds failures to Claude via stderr; exit 0 on pass.
Project skills: `.claude/skills/` | Manifest: `.claude/harness.json`
Context load order (context only — not enforcement, broad → specific): managed policy → `~/.claude/CLAUDE.md` → `CLAUDE.md` `@AGENTS.md` (optional, Claude Code) → this file → `.claude/rules/*.md` (lazy per-directory). Hard enforcement: PreToolUse hooks in `settings.json` only.

## Skills Security

- Review `SKILL.md` content before installing any third-party skill — treat skills like packages.
- Scope `allowed-tools:` in skill frontmatter to the minimum needed (e.g. `Bash(git *)` not `Bash`).
- Never install skills that hardcode secrets or make outbound network calls without an explicit allow-list.

## Project-Specific Notes
<!-- [[post-harness]] — reserved for trace capture and meta-harness integration (v5.0+) -->

- `docs/overview.md` — product background and glossary. Read before starting unrelated work.
- `TODO.md` — backlog of improvements. Check before picking new work.
- Builds run in the team's own pipeline, not in GitHub Actions; the pipeline owns lint, tests and deploy.
- The dev server pins a bundler flag because the default one breaks hydration for the UI kit in use.
