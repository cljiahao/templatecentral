<!-- templateCentral: vite-react@6.0.0 -->
# AGENTS.md — __TC_PROJECT_TITLE__

## Stack
Vite 8 · React 19 · TypeScript strict · shadcn/ui · Tailwind CSS 4 · React Router 8 · TanStack Query 5 · React Hook Form + Zod · Vitest · pnpm · Node ≥26.12.1 client-side SPA, no SSR.

## Commands
`pnpm dev` · `pnpm build` · `pnpm preview` · `pnpm test` · `pnpm check` (format + lint + typecheck)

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
- After a UI change, run the app, use the flow
- Gates enforce the limits (types, complexity, coverage, duplication, no suppressions): on a failure fix the code, never loosen or skip a gate. See `docs/harness.md`

## Project-Specific Notes
<!-- [[post-harness]] — reserved for meta-harness integration (see FUTURE.md) -->
