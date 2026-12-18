<!-- templateCentral: nextjs@6.0.0 -->

# AGENTS.md — demo

> STOP — Next.js 16 breaking changes: `cookies()`, `headers()`, `params`, `searchParams` are
> ALL async. `middleware.ts` is replaced by `proxy.ts`. Verify before writing route handlers.

## Stack

Next.js 16 · App Router · TypeScript strict · shadcn/ui · TanStack Query v5
React Hook Form · Zod v4 · Vitest · pnpm 11 · Node ≥24

## Commands

```bash
pnpm dev          # dev server — http://localhost:3000
pnpm build        # production build
pnpm test         # run test suite
pnpm check        # format + lint + typecheck
```

## File Layout

src/app/ — app router (pages, layouts, route handlers)
src/app/api/ — API route handlers
src/features/<name>/ — feature modules: api/, components/, hooks/, types.ts
src/components/ui/ — shadcn primitives (CLI-managed, do not edit directly)
src/components/widgets/ — reusable composed components (project-owned)
proxy.ts + src/lib/auth.ts — auth layer
src/integrations/database/ — database layer (after `templatecentral:add (database)`)
src/lib/constants/env.ts — environment constants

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

- TypeScript strict — no `any`, no `@ts-ignore`
- All user input validated with Zod at every boundary
- DB writes via repository layer only
- `z.input<typeof Schema>` for form types; `z.infer` for post-parse output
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
