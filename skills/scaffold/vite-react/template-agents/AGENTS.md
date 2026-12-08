<!-- templateCentral: vite-react@6.0.0 -->
# AGENTS.md — __TC_PROJECT_TITLE__

## Stack
Vite 8 · React 19 · TypeScript strict · shadcn/ui · Tailwind CSS 4 · React Router 8 · TanStack Query 5 · React Hook Form + Zod · Vitest · pnpm · Node ≥26.12.1 client-side SPA, no SSR.

## Commands
`pnpm dev` · `pnpm build` (tsc -b && vite build) · `pnpm preview` (no `start` script) · `pnpm test` · `pnpm check` (format + lint + typecheck)

## Layout
- `src/features/<name>/` (api/, components/, hooks/, types.ts); `src/router.tsx`
- `src/components/widgets/` shared components; shadcn primitives in src/components/ui (see `.claude/rules/vite-react.md`)
- `src/lib/constants/env.ts` centralizes `VITE_*` access
- Binding invariants: `docs/CONSTITUTION.md`

## Rules
- `VITE_*` ships to the browser: no keys, tokens or secrets; sensitive calls use a server proxy
- Zod-validate all user input and API responses
- Named exports (except tooling configs); `function` components
- Comments: default none; at most one short why-line
- Tests: one per behaviour, parametrize siblings, none for constants, types or framework behaviour
- Local gates: lint (includes complexity ≤15), types, coverage floor, duplication ≤3%; CI only: dependency audit (needs network). No gate checks Sonar security hotspots
- Gate fails: fix the code, never exclude or suppress; baselines move only via `scripts/gate-baseline.sh`, `scripts/set-coverage-floor.sh` or `scripts/record-review.sh`; never weaken or skip a gate. See `docs/harness.md`

## Skills
Plugin: `templatecentral:add` (feature, page, form, auth), `templatecentral:standards`. Project: `/vite-verify`.

## Project-Specific Notes
<!-- [[post-harness]] — reserved for meta-harness integration (see FUTURE.md) -->
