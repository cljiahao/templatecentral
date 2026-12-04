<!-- ref: add/mutation-testing/python.md
     loaded-by: add/SKILL.md
     prereq: Stack identified as FastAPI. Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
## FastAPI — Mutation Testing (mutmut)

Opt-in mutation gate: mutmut, run by `scripts/check-mutation-diff.sh` on the whole source files a branch touches. It fails when a mutant on a changed line survives.

> **Opt-in, with an accepted gap.** A seeded project does not run mutation testing by default: a full mutation run does not fit the pre-push budget (under 2 minutes). This guide adds the gate. The gap is accepted: until this guide runs, no mutation check protects the project.

### Dependencies

Add to `requirements-dev.txt` (create the file if absent):

```
mutmut
```

> Pin it to the exact `mutmut` version in `<skill-dir>/../scaffold/shared/versions.txt`, the same one the seeded mutation gate runs.

> The floor and why it is there: the plugin's `<skill-dir>/../../.claude/rules/fastapi.md`.

Install:

```bash
pip install -r requirements-dev.txt
```

### Steps

#### Step 1 — Copy the gate script

Run `TC_PART=leaf TC_LEAF=add/mutation-testing/python bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies `<skill-dir>/mutation-testing/python/template/` (listed in `<skill-dir>/mutation-testing/python/template.manifest`) into the project: `scripts/check-mutation-diff.sh`. It writes nothing, ending with a `STOP:` line, when a path is in the way.

#### Step 2 — Add mutmut configuration

Add to `pyproject.toml`. Create the file at the project root if it does not exist:

```toml
[tool.mutmut]
source_paths = ["src/"]
pytest_add_cli_args_test_selection = ["test/"]
```

#### Step 3 — Update .gitignore

Append to `.gitignore`:

```
# mutmut mutation testing
mutants/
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

Then add a CI step after the diff-coverage step of the primary workflow: GitHub Actions `.github/workflows/ci.yml` runs `bash .claude/ci-gates.sh mutation "$BASE_REF"` with `env: BASE_REF: ${{ github.base_ref }}`; Azure Pipelines `azure-pipelines.yml` runs `bash .claude/ci-gates.sh mutation "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"`. The CI job installs the runtime dependencies first: mutmut runs the test suite.

### Validate

```bash
bash scripts/check-mutation-diff.sh   # on a branch with a changed source file: prints ok, or the surviving mutant
mutmut run                            # paths come from pyproject.toml; prints the killed/survived/no-tests tally when done
mutmut results                        # lists surviving (and untested) mutants — `mutmut show <name>` prints the diff
```
