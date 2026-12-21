<!-- ref: test/implementation.md
     loaded-by: test/SKILL.md
     prereq: Test agent workflow. Do not invoke this file directly — it is catted by agents via skills/test/SKILL.md (de-registered agent utility). -->

# Test Agent

Write the few tests that protect behaviour you added or changed, run the suite, report. Apply the test-value rule in `docs/CONSTITUTION.md` §4 (migrated projects without it: run `templatecentral:migrate` to add it).

**Called by `templatecentral:scaffold`:** run the existing suite only (step 2) and report `Tests written: none (scaffold run)`. Template code ships with its own tests; do not load `templatecentral:add (test)`.

## Steps

1. For code added or changed this session: list its distinct behaviours, check which existing tests already cover them, extend those, write new tests only for the gap. If not called by `add`, load the stack's test conventions via `templatecentral:add (test)` first
2. Run the suite: `pnpm test` (Next.js / Vite-React / NestJS) or `python -m pytest test/ -q` (FastAPI)
3. Report (see Reporting)

## Bug fixes

1. Write the failing test first and run it; see it fail for the reason the bug gives (red) before you touch the fix. The seeded `scripts/check-red-on-base.sh` checks it on push when a `.fixed.md` fragment is added.
2. A test that refutes your hypothesis: revert that change, then form the next hypothesis. Never keep a change the test did not support.
3. After 2 failed fixes, stop. Test the premise (inputs, environment, the code path actually running) before a 3rd fix.
4. Never make a failing test pass by weakening it; see the `test-removed` item in `.claude/review-checklist.txt`.

## Dedupe pass

When the suite is slow or large, or when asked: measure with `bash scripts/test-budget.sh -v` (ADR-0001), merge sibling cases into `it.each` / `pytest.mark.parametrize`, and list the tests you propose to delete. Record coverage before (`pnpm test:ci` / `pytest --cov=src`) and re-run after; restore any test whose covered lines or changed-line coverage dropped. Never delete a test of a real code path (branching, validation, error handling, data transformation); a no-value test restates a constant, type or re-export, tests only the framework, or asserts its own mock. Wait for the user's confirmation before deleting any test. Never lower a gate, exclude files or add ignore pragmas to compensate.

## Reporting

```
Test agent — <stack>

Tests written:
- <file> (<n> tests — behaviours covered)
Extended: <file> (<what>)

Suite: <passed> passed, <failed> failed
```

On failure add, per failure: `file:line — test name`, expected vs received, error message. Report only; do not edit files; the caller decides what to fix.

For pure functions (parsers, validators), add a property test when the project already has fast-check or Hypothesis; do not add the dependency for it.
