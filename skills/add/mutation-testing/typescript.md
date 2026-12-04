<!-- ref: add/mutation-testing/typescript.md
     loaded-by: add/SKILL.md
     prereq: Stack identified as Next.js, NestJS, or Vite+React. Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
## TypeScript Stacks — Mutation Testing (StrykerJS)

Opt-in mutation gate: StrykerJS with the Vitest runner, run by `scripts/check-mutation-diff.sh` on the whole source files a branch touches. It fails when a mutant on a changed line survives.

> **Opt-in, with an accepted gap.** A seeded project does not run mutation testing by default: a full mutation run does not fit the pre-push budget (under 2 minutes). This guide adds the gate. The gap is accepted: until this guide runs, no mutation check protects the project.

> **Stryker's own threshold stays report-only.** `thresholds.break` in `stryker.config.mjs` is `null`. The gate's pass or fail comes from the script, not from that field.

### Prerequisites

Requires a project scaffolded with `templatecentral:scaffold` for Next.js, NestJS, or Vite+React.

### Dependencies

Add to `package.json` devDependencies:
- `@stryker-mutator/core` — mutation testing framework
- `@stryker-mutator/vitest-runner` — Vitest integration

```bash
pnpm add -D --save-exact @stryker-mutator/core @stryker-mutator/vitest-runner
```

Both packages stay on one version: the one in `<skill-dir>/../scaffold/shared/versions.txt`, which the seeded mutation gate runs.

### Steps

#### Step 1 — Copy the config and the gate script

Run `TC_PART=leaf TC_LEAF=add/mutation-testing/typescript bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies every file in `<skill-dir>/mutation-testing/typescript/template/` (listed in `<skill-dir>/mutation-testing/typescript/template.manifest`) into the project: `stryker.config.mjs` at the project root and `scripts/check-mutation-diff.sh`. It writes nothing, ending with a `STOP:` line, when a path is in the way. A later step that names one of those files only explains it.

Set `mutate` in `stryker.config.mjs` to match what your stack's test policy covers:

| Stack | `mutate` |
|---|---|
| Next.js | `["src/app/api/**/*.ts"]` — the test policy covers API routes under `src/app/api/**`, not React UI |
| NestJS | `["src/**/*.ts", "!src/main.ts"]` — all backend code except the `main.ts` entrypoint (it only calls `runBootstrap()`; `src/bootstrap.ts` is tested and mutated) |
| Vite + React | the default above — tests are co-located, so the `!src/**/*.test.*` exclusions are required (an explicit `mutate` overrides Stryker's built-in test-file exclusion) |

#### Step 2 — Add npm script

Add to `package.json` `"scripts"`:

```json
"mutation": "stryker run"
```

#### Step 3 — Update .gitignore

Append to `.gitignore`:

```
# Stryker mutation testing
.stryker-tmp/
stryker-report.html
stryker-report.json
```

#### Step 4 — Wire the gate into lefthook

In `lefthook.yml`, add this job under `pre-push:` `commands:`, after the `comment-shape` job:

```yaml
    mutation:
      # Runs the seeded mutation tool on the whole source files this branch touches and fails on a surviving mutant; prints a not-set-up line when templatecentral:add mutation-testing has not run.
      run: bash scripts/check-mutation-diff.sh
```

#### Step 5 — Add the gate row

Append to `.claude/gates.txt`:

```
mutation|scripts/check-mutation-diff.sh|ci-gates.sh mutation
```

#### Step 6 — Wire the CI mirror

In `.claude/ci-gates.sh`:
1. Add `mutation` to the gate-name list in the header comment, to the `case` pattern that calls `gate_listed`, and to the usage line.
2. Add this case block next to the other gate cases:

```bash
  mutation)
    pr_only
    gate_script scripts/check-mutation-diff.sh
    bash scripts/check-mutation-diff.sh "$base" || fail "a mutant in a line this change touches survived, a mutation config was weakened, or the gate could not run (output above). Add a test that kills the mutant; never loosen the mutation config."
    ;;
```

Then add a CI step after the import-layers step of the primary workflow: GitHub Actions `.github/workflows/ci.yml` runs `bash .claude/ci-gates.sh mutation "$BASE_REF"` with `env: BASE_REF: ${{ github.base_ref }}`; Azure Pipelines `azure-pipelines.yml` runs `bash .claude/ci-gates.sh mutation "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"`.

### Validate

```bash
bash scripts/check-mutation-diff.sh    # on a branch with a changed source file: prints ok, or the surviving mutant
pnpm mutation                          # StrykerJS on its own; kill-rate score in the terminal, HTML report at stryker-report.html
```
