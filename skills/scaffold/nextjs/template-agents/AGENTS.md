<!-- templateCentral: nextjs@6.0.0 -->
# AGENTS.md — __TC_PROJECT_TITLE__

> Next.js 16: `cookies()`, `headers()`, `params`, `searchParams` are async; `middleware.ts` is now `proxy.ts`.

## Stack
Next.js 16 App Router · TypeScript strict · shadcn/ui · TanStack Query v5 · React Hook Form · Zod v4 · Vitest · pnpm 12 · Node ≥26.12.1

## Commands
`pnpm dev` (localhost:3000) · `pnpm build` · `pnpm test` · `pnpm check` (format + lint + typecheck)

## Layout
- `src/app/` routes and API handlers; `src/features/<name>/` (api/, components/, hooks/, types.ts)
- `src/components/widgets/` shared components; shadcn primitives in src/components/ui (see `.claude/rules/nextjs.md`)
- `src/lib/constants/env.ts` env access.
- Binding invariants (win on conflict): `docs/CONSTITUTION.md`

## Rules
- No `any`, no `@ts-ignore`; Zod-validate all input; DB writes only through the repository layer
- No secrets in `NEXT_PUBLIC_*`
- Comments: default none; at most one short why-line
- Tests: one per behaviour, parametrize siblings, none for constants, types or framework behaviour
- Local gates: lint (includes complexity ≤15), types, coverage floor, duplication ≤3%; CI only: dependency audit (needs network). No gate checks Sonar security hotspots
- Gate fails: fix the code, never exclude or suppress; baselines move only via `scripts/gate-baseline.sh`, `scripts/set-coverage-floor.sh` or `scripts/record-review.sh`; never weaken or skip a gate. See `docs/harness.md`

## Skills
Plugin: `templatecentral:add` (auth, database, feature, endpoint), `templatecentral:migrate`, `templatecentral:standards`. Project: `/next-verify`, `/next-migrate`.

## Project-Specific Notes
<!-- [[post-harness]] — reserved for meta-harness integration (see FUTURE.md) -->
