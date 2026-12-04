<!-- ref: add/mutation-testing/typescript.md
     loaded-by: add/SKILL.md
     prereq: Stack identified as Next.js, NestJS, or Vite+React. Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
## TypeScript Stacks — Mutation Testing (StrykerJS)

Opt-in mutation gate: StrykerJS with the Vitest runner, run by `scripts/check-mutation-diff.sh` on the whole source files a branch touches. It fails when a mutant on a changed line survives.

> **Opt-in, with an accepted gap.** A seeded project does not run mutation testing by default: a full mutation run does not fit the pre-push budget (under 2 minutes). This guide adds the gate. The gap is accepted: until this guide runs, no mutation check protects the project.

### Prerequisites

Requires a project scaffolded with `templatecentral:scaffold` for Next.js, NestJS, or Vite+React. See Step 0.

### Dependencies

Add to `package.json` devDependencies:
- `@stryker-mutator/core` — mutation testing framework
- `@stryker-mutator/vitest-runner` — Vitest integration

```bash
pnpm add -D @stryker-mutator/core @stryker-mutator/vitest-runner
```

### Steps

#### Step 0 — Verify context

Need `<!-- templateCentral:` on `AGENTS.md` line 1; if absent, run `templatecentral:migrate`, and if still absent, stop without writing files.

#### Step 1 — Create StrykerJS config

Run `TC_PART=leaf TC_LEAF=add/mutation-testing/typescript bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies every file in `<skill-dir>/mutation-testing/typescript/template/` (listed in `<skill-dir>/mutation-testing/typescript/template.manifest`) into the project, and writes nothing, ending with a `STOP:` line, when a path is in the way. A later step that names one of those files only explains it.

`stryker.config.mjs` at the project root (copied above):

Copied verbatim from `<skill-dir>/mutation-testing/typescript/template/stryker.config.mjs` by the copy step; do not re-type it.

Set `mutate` to match what your stack's test policy covers:

| Stack | `mutate` |
|---|---|
| Next.js | `["src/app/api/**/*.ts"]` — the test policy covers API routes under `src/app/api/**`, not React UI |
| NestJS | `["src/**/*.ts", "!src/main.ts"]` — all backend code except the bootstrap entrypoint |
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

#### Step 4 — Add CI job

If `.github/workflows/` exists, add a `mutation` job to the primary workflow. It runs after tests pass and never fails the build:

```yaml
  mutation:
    runs-on: ubuntu-latest
    needs: [test]
    continue-on-error: true
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      # No `version:` — reads packageManager from package.json, matching the scaffold's CI.
      - uses: pnpm/action-setup@ea17c68df8912ef543352723c149a84f56e3d413 # v6.1.0
      - uses: actions/setup-node@820762786026740c76f36085b0efc47a31fe5020 # v7.0.0
        with:
          node-version: "24"
          cache: "pnpm"
      - run: pnpm install --frozen-lockfile
      - run: pnpm mutation
```

#### Step 5 — Copy the gate script

The copy in Step 1 also brings `scripts/check-mutation-diff.sh` only when its path is listed in `<skill-dir>/mutation-testing/typescript/template.manifest`. Confirm `scripts/check-mutation-diff.sh` exists in the project; if it is missing, run the Step 1 copy again. It writes nothing when a path is in the way and ends with a `STOP:` line.

#### Step 6 — Wire the gate into lefthook

In `lefthook.yml`, add this job under `pre-push:` `commands:`:

```yaml
    mutation:
      # Runs the seeded mutation tool on the whole source files this branch touches and fails on a surviving mutant; prints a not-set-up line when templatecentral:add mutation-testing has not run.
      run: bash scripts/check-mutation-diff.sh
```

#### Step 7 — Add the gate row

Append to `.claude/gates.txt`:

```
mutation|scripts/check-mutation-diff.sh|ci-gates.sh mutation
```

#### Step 8 — Wire the CI mirror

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

Then add a CI step after the diff-coverage step of the primary workflow: GitHub Actions `.github/workflows/ci.yml` runs `bash .claude/ci-gates.sh mutation "$BASE_REF"` with `env: BASE_REF: ${{ github.base_ref }}`; Azure Pipelines `azure-pipelines.yml` runs `bash .claude/ci-gates.sh mutation "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"`. The CI job installs the runtime dependencies first: StrykerJS runs the test suite.

### Validate

```bash
pnpm mutation    # runs StrykerJS; kill-rate score in terminal; HTML report at stryker-report.html
```

### After Writing Code

Then run the stack check command from AGENTS.md (confirm no compile errors after config addition), then `cat "<skill-dir>/../review/SKILL.md"` (check config correctness).
