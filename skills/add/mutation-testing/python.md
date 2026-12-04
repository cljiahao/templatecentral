<!-- ref: add/mutation-testing/python.md
     loaded-by: add/SKILL.md
     prereq: Stack identified as FastAPI. Do not invoke this file directly — it is loaded at runtime by the templatecentral:add skill. -->
## FastAPI — Mutation Testing (mutmut)

Opt-in mutation gate: mutmut, run by `scripts/check-mutation-diff.sh` on the whole source files a branch touches. It fails when a mutant on a changed line survives.

> **Opt-in, with an accepted gap.** A seeded project does not run mutation testing by default: a full mutation run does not fit the pre-push budget (under 2 minutes). This guide adds the gate. The gap is accepted: until this guide runs, no mutation check protects the project.

### Dependencies

Add to `requirements-dev.txt` (create the file if absent):

```
mutmut>=3.6.0
```

> The floor and why it is there: the plugin's `<skill-dir>/../../.claude/rules/fastapi.md`.

Install:

```bash
pip install -r requirements-dev.txt
```

### Steps

#### Step 0 — Verify context

Need `<!-- templateCentral: fastapi@` on `AGENTS.md` line 1; if absent, run `templatecentral:migrate`, and if still absent, stop without writing files.

#### Step 1 — Add mutmut configuration

Add to `pyproject.toml`. Create the file at the project root if it does not exist:

```toml
[tool.mutmut]
source_paths = ["src/"]
pytest_add_cli_args_test_selection = ["test/"]
```

#### Step 2 — Update .gitignore

Append to `.gitignore`:

```
# mutmut mutation testing
mutants/
```

#### Step 3 — Add CI job

If `.github/workflows/` exists, add a `mutation` job to the primary workflow. It runs after tests pass and never fails the build:

```yaml
  mutation:
    runs-on: ubuntu-latest
    needs: [test]
    continue-on-error: true
    steps:
      - uses: actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1
      - uses: actions/setup-python@5fda3b95a4ea91299a34e894583c3862153e4b97 # v7.0.0
        with:
          python-version: "3.14"
          cache: "pip"
      # Runtime deps first — mutmut executes the test suite, which imports
      # fastapi/pydantic/structlog; requirements-dev.txt alone is not enough.
      - run: pip install -r requirements.txt
      - run: pip install -r requirements-dev.txt
      - run: mutmut run
      - run: mutmut results
```

#### Step 4 — Copy the gate script

Run `TC_PART=leaf TC_LEAF=add/mutation-testing/python bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies `<skill-dir>/mutation-testing/python/template/` (listed in `<skill-dir>/mutation-testing/python/template.manifest`) into the project: `scripts/check-mutation-diff.sh`. It writes nothing, ending with a `STOP:` line, when a path is in the way.

#### Step 5 — Wire the gate into lefthook

In `lefthook.yml`, add this job under `pre-push:` `commands:`:

```yaml
    mutation:
      # Runs the seeded mutation tool on the whole source files this branch touches and fails on a surviving mutant; prints a not-set-up line when templatecentral:add mutation-testing has not run.
      run: bash scripts/check-mutation-diff.sh
```

#### Step 6 — Add the gate row

Append to `.claude/gates.txt`:

```
mutation|scripts/check-mutation-diff.sh|ci-gates.sh mutation
```

#### Step 7 — Wire the CI mirror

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
mutmut run       # paths come from pyproject.toml; prints the killed/survived/no-tests tally when done
mutmut results   # lists surviving (and untested) mutants — `mutmut show <name>` prints the diff
```

### After Writing Code

Then run the stack check command from AGENTS.md (confirm no errors after config addition), then `cat "<skill-dir>/../review/SKILL.md"` (check config correctness).
