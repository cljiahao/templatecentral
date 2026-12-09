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
      - uses: actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0
        with:
          python-version: "3.14"
          cache: "pip"
      # Runtime deps first — mutmut executes the test suite, which imports
      # fastapi/pydantic/structlog; requirements-dev.txt alone is not enough.
      - run: pip install --require-hashes -r requirements.txt
      - run: pip install -r requirements-dev.txt
      - run: mutmut run
      - run: mutmut results
```

#### Step 4 — Copy the gate script and wiring fragments

Run `TC_PART=leaf TC_LEAF=add/mutation-testing/python bash "<skill-dir>/../scaffold/shared/tc-copy.sh" "<target>"` now. It copies `scripts/check-mutation-diff.sh` and the `mutation-wiring/` folder, both listed in `<skill-dir>/mutation-testing/python/template.manifest`. It writes nothing, ending with a `STOP:` line, when a path is in the way.

#### Step 5 — Wire the gate into lefthook

In `lefthook.yml`, add the job in `mutation-wiring/lefthook-job.yml` under `pre-push:` `commands:`, after the `comment-shape` job.

#### Step 6 — Add the gate row

Append the line in `mutation-wiring/gates-row.txt` to `.claude/gates.txt`. Then delete the `mutation-wiring/` folder from the project.

#### Step 7 — Enable the CI mirror

The `mutation)` case in `.claude/ci-gates.sh` on main calls `scripts/check-mutation-diff.sh` and needs no new case here. Add this step to the CI file. In GitHub Actions `.github/workflows/ci.yml`, run `bash .claude/ci-gates.sh mutation "$BASE_REF"` with `env: BASE_REF: ${{ github.base_ref }}`, after the 'Changed source has covered lines' step. In Azure Pipelines `azure-pipelines.yml`, run `bash .claude/ci-gates.sh mutation "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"`. The CI job installs the runtime dependencies first: mutmut runs the test suite.

### Validate

```bash
mutmut run       # paths come from pyproject.toml; prints the killed/survived/no-tests tally when done
mutmut results   # lists surviving (and untested) mutants — `mutmut show <name>` prints the diff
```
