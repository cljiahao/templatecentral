# Contributing to templatecentral

Thanks for helping improve templatecentral. Contributions of all kinds are welcome — new skills, bug fixes, documentation improvements, and new stacks.

## What to Work On

Check [Issues](https://github.com/cljiahao/templatecentral/issues) for open tasks. Good first contributions:

- **Skill improvements** — accuracy fixes, version bumps, missing edge cases
- **New capability reference files** — coverage gaps within an existing stack (added under `templatecentral:add`, not as standalone skills)
- **New stacks** — if you know a stack well and can write a complete scaffold skill

## Adding or Modifying a Skill

### Skill file structure

Registered skills live at `skills/<category>/SKILL.md` (e.g., `skills/scaffold/SKILL.md`, `skills/add/SKILL.md`). Reference files live under the category (e.g., `skills/add/auth/fastapi.md`). Read `skills/CONVENTIONS.md` for the full nesting rules, description limits, and ref-header format before creating any file.

Required YAML frontmatter in every `SKILL.md`:

```markdown
---
name: templatecentral:<category>
description: Use when... (one sentence, ≤150 chars)
---
```

Both `name` and `description` are required — CI will reject a skill missing either field.

### Registering a skill

Skills are auto-discovered. `plugin.json` already points to `"skills": "./skills/"`, so any directory under `skills/` whose `SKILL.md` carries `name:` frontmatter is registered automatically — no `plugin.json` edits needed. A `SKILL.md` that has a `<!-- ref: -->` header instead of `name:` frontmatter is an **agent utility** (e.g. `test`, `review`, `cleanup`): it is catted on demand, not registered. See `skills/CONVENTIONS.md`.

### Adding a new stack

1. Add `skills/scaffold/<stack>/source-files.md`, the files it copies in `template/` (plus `template-agents/`, `template-tail/` and a `template.manifest` listing them; copy an existing stack's layout) and route to it from `skills/scaffold/SKILL.md`
2. Add `skills/add/<capability>/<stack>.md` for each supported capability and its detection row in `skills/add/SKILL.md` (procedure: `skills/CONVENTIONS.md` §6)
3. Add `.claude/rules/<stack>.md` with stack-specific agent rules
4. Add the detection signal to the Stack Detection table in `AGENTS.md`
5. Add the stack to `README.md` → **What You Get**

## Running the gates locally

`bash scripts/run-gates.sh --changed [<base-ref>]` runs only the gates of the `pull_request` workflows whose inputs your diff touches (committed, staged, unstaged and untracked files since the merge base; default base `origin/main`), prints PASS or FAIL with CPU seconds per gate and exits non-zero when one fails. `--all` runs every gate, `--list [--changed]` prints the gates and runs nothing.

The path-to-gate map is `scripts/run-gates.map`. A path the map does not list, a change to the runner or the map and any change under `.github/` run every gate, and the test fails when a workflow command is missing from the map, so a new CI gate must get a row. This is a local convenience: CI always runs the full set, and a pass here is not a pass in CI. It does not run inline workflow steps (shellcheck, `bash -n`); the header of the script lists what it cannot catch.

Each gate gets a time limit (`RUN_GATES_TIMEOUT` seconds, default 3600); a gate over it, or killed by a signal, is reported FAIL and its process group is stopped. A gate that passes but prints `SKIP:` or `SKIPPED:` lines (a tool this machine lacks, or `CI` unset) is reported `PASS-WITH-SKIPS`, with the lines shown: it passed here and CI runs what it skipped. `--check` also audits the map: a gate script that names a path the map lists, but is not selected by that path's row, fails the check; add the gate to the row, or record a name that is only a fixture or a comment as a reviewed non-read with an `@noread` row. A workflow `run:` line that uses `scripts/` or `adapters/` in a form the runner does not read (`python3 scripts/x.py`, `bash ./scripts/x.sh`, a `cd scripts`) stops the run with exit 2 until the command is mapped or given an `@skip` row.

## Pull Request Checklist

- [ ] `SKILL.md` has valid `name` and `description` frontmatter
- [ ] Version floors and their reasons live in `.claude/rules/*.md`; skill prose points there, and only install lines in a fence or inline code carry a floor (`skills/CONVENTIONS.md` §1)
- [ ] A fence that creates a new file with fixed content lives as a file in the leaf's template tree, copied with `TC_PART=leaf`, with a row in `tests/golden/fences/moved.d/<slice>.tsv`; `python3 scripts/check-fences.py --root .` passes
- [ ] `bash scripts/lint-skills.sh skills/` passes locally
- [ ] `bash scripts/validate-manifest.sh` passes locally (validates `plugin.json` and `marketplace.json`)
- [ ] `bash scripts/validate-scaffold-configs.sh` passes locally if anything under `skills/scaffold/*/template/` was touched (validates the template JSON/JS files)
- [ ] `bash scripts/test-harness-kit.sh` passes locally if any `skills/scaffold/shared/harness-kit*.md` file or anything under `skills/scaffold/shared/template*/` was touched
- [ ] `bash scripts/test-template-copy.sh` and `bash scripts/lint-skills.test.sh` pass locally if the template trees (`skills/scaffold/shared/template*`, `skills/scaffold/<stack>/template*`, or an add/migrate leaf's `template*`), a `template.manifest`, the Step 0 / Step B3 copy fences (including the `PART=stack` and `PART=agents` runs in a stack's `source-files.md`) or `scripts/lint-skills.sh` were touched
- [ ] `bash scripts/pre-guard.test.sh` passes locally if a repo guard script was touched
- [ ] `bash scripts/run-gates.sh --changed` passes locally (a new CI gate also gets a row in `scripts/run-gates.map`)
- [ ] README updated if the skill count, capability list, or stack list changed
- [ ] A changelog fragment `changelog.d/<slug>.<added|changed|removed|fixed|security>.md` is added; `CHANGELOG.md` is not edited (`bash scripts/changelog-check.sh origin/main` passes; format in `changelog.d/README.md`)
- [ ] CI passes (frontmatter validation + `quick-checks` job run automatically)

## Process rules

Rules for work on this repo. Each has one line of reason. The "Candidates for enforcement" section below says which a script already checks.

### Splitting work

- One concern per PR, decided when the work is planned. Reason: a reviewer can judge one concern in one pass, and a revert takes one concern out.
- A gate rule change goes alone. The PR carries its own tests, its changelog fragment, its `scripts/run-gates.map` row and the docs of that gate. Test infrastructure, speed work, unrelated docs and each further gate rule are separate PRs. Reason: mixed PRs hide a gate defect behind unrelated diff.
- A fix round that uncovers a second concern opens a new PR. The exception is a defect in code the PR itself adds. Reason: a round must not grow the PR.
- Two concerns that cannot be separated are separate commits, and each commit range is reviewed alone. Reason: each concern still gets its own read.
- Keep a PR to about 400 changed lines outside tests and goldens. This is a guideline, not a limit. Reason: that is what a reviewer reads in one pass.

### Gate work

A gate is anything that decides pass or refuse: a hook, guard, validator, lint rule or CI check.

- Before code, write the threat model, the closed allow-list design and the probe list in the PR description. The baseline threat is an agent weakening gates in its own change. Reason: a gate written without them guards only what its author thought of.
- Use allow-lists, never deny-lists. A fix that names bypasses one by one is rejected: the rule must say what is allowed and refuse the rest. Reason: a deny-list cannot be shown complete.
- Fail closed. Unreadable input or an internal error is a refusal with its own exit code. Reason: a gate that passes when it cannot run is no gate.
- Ship both halves with every gate change: each bypass probe is refused, and each legitimate route still passes. A legitimate route that stays blocked is a major defect, the same as a bypass. Reason: an over-blocking gate gets switched off.
- Never move a threshold, canary, budget or timeout to make a check pass. A raise needs the repository maintainer's explicit approval and is its own PR. Reason: a moved limit hides the defect it measured.
- Before the first review, prove the gate on a real scaffold made by the real `tc-copy.sh` part sequence. Cover one TypeScript stack and fastapi, and both CI hosts where the gate differs by host. Reason: hand-built fixtures miss what a real project has.

### Tests

- Give each test a clean control, and make it fail when the fix is reverted. State the revert proof in the PR. Reason: a test that passes either way proves nothing.
- Build fixtures for seeded-harness tests with the real copy sequence, so they hold everything a real project has, the `.claude/.harness-base/` mirror included. Reason: a fixture that differs from a scaffold hides first-push defects.
- Goal, not yet required: give each test file a name filter for targeted runs. No test file has one today. Split a test file that cannot finish inside the CI job limit into shards, run as parallel jobs with the same limit. Never raise the limit. Reason: one slow file must not break the job.
- While developing, run the targeted tests and the full test file of every script you changed. CI runs the full suite. Nothing merges red. Reason: it keeps the loop short and the main branch green.
- A PR that changes only `README.md`, `CHANGELOG.md`, `FUTURE.md`, `CONTRIBUTING.md`, `docs/**/*.md` or `changelog.d/*.md` skips the heavy CI test jobs (`scripts/ci-docs-only.sh`, the `changes` job); any other path, a rename out of that list, a push to main or any doubt runs everything, and lint, changelog and process-rule jobs always run. Reason: a docs edit needs no test run.

### Review

- Run one review sweep per fix round, scoped to the diff of that round. The reviewer is read-only and ends with a merge or fix-round verdict. Reason: a full re-review each round repeats work and moves the target.
- Allow three rounds per branch. A major finding at the cap goes to the repository maintainer, and the default answer is to split the PR. Reason: a branch that needs a fourth round holds more than one concern.
- Majors block the merge. Minors and nits go on a running list, kept as one pinned GitHub issue titled "Minors and nits", and are fixed in a periodic batch PR. The list is empty before a release. Reason: small findings must not hold up a merge or pile up.
- Merge a PR only when `bash scripts/merge-ready.sh <PR> <full head sha>` prints `READY`. It proves the latest green CI runs of every `pull_request` workflow tested that head merged onto the current `origin/main` tip (a `pull_request` run checks out the merge ref and records its base sha). The orchestrator merges one PR at a time and passes `sha=<head>` to the merge API. On `STALE-BASE`, close and reopen the PR to rerun CI against the new main, then run the script again. Run `bash scripts/merge-main.sh` on the PR only when the rerun fails or git reports a conflict: it merges `origin/main`, takes main's side of the generated golden hashes, regenerates them and commits; it stops and lists any other conflicted file. Any other output (`HEAD-MOVED`, `NOT-GREEN`, `PENDING`, `NO-RUN`, `UNKNOWN`) is not ready; fix the cause, never merge past it. The script cannot see a push to main between `READY` and the merge call, a flaky test that passed, or events other than `pull_request`. `ai-review.yml` has no `reopened` type, so its run keeps the old base after a reopen. Reason: a merge round per queued PR was the release bottleneck, and the tree that lands on main must still be a tree CI has tested.

### CI and timing

- Every job in `.github/workflows/` sets `timeout-minutes`. Current limits: 10 for most jobs (27 of the 41 jobs besides `all-checks` in `validate-skills.yml`, the `ecosystem-refresh.yml` publish job, and the jobs of `changelog-fragment.yml`, `dist-build.yml`, `scaffold-parse.yml` and `tag-release.yml`); 20 for `seeded-boundaries-nextjs`, `seeded-boundaries-vite-react`, `seeded-boundaries-nestjs`, `seeded-gate-helper-tests` and the five `refresh-adopt-route-tests-1` to `-5` shards; 25 for `complexity-real-tests`; 30 for the three `keyless-gate-tests-1` to `-3` shards and the `ecosystem-refresh.yml` research job; 15 for the `ai-review.yml` job; 45 for the `scaffold-verify.yml` verify job; 5 for the `all-checks` and `changes` jobs and the `scaffold-verify.yml` setup job. Re-read the workflow files for the current values. Reason: a limit on every job is what makes a slow job visible.
- A job over its limit is a defect. Fix it by sharding or caching. Never raise the limit and never drop a check. Reason: the limit is how a slow test is noticed.
- Every local check also runs in CI. Reason: a check that only runs locally is skipped by the next contributor.
- Record the wall time of the slowest jobs in the PR when it changes test volume. Reason: growth shows up before a job hits its limit.
- Budgets for seeded projects stay as documented: the test budget in `skills/scaffold/shared/template-late/docs/harness.md`, and the seeded threshold files `.claude/bundle-budget.txt`, `.claude/test-count.txt` and `.jscpd.json`. Reason: this repo measures against them and does not change them here.

### Release and proofs

- Before a version bump, scaffold all four stacks on both CI hosts and run the migration proof. Measure the seeded load with `bash scripts/measure-seeded-load.sh` (always-loaded bytes and hook output caps only). Reason: the release is what users install.
- Write proof reports outside any folder that is cleaned up afterwards, and read them before cleanup. Reason: a cleaned report cannot back a release decision.
- Add a changelog fragment under `changelog.d/`. A PR does not edit `CHANGELOG.md`. Format and release steps: `changelog.d/README.md`. Reason: fragments avoid merge conflicts and `scripts/changelog-check.sh` replays them at release.

## Candidates for enforcement

State today. "Enforced" names the script. "Cheap" says how one could enforce it. "Written" stays a rule for review. `scripts/process-rule-checks.sh` (subcommands `size`, `sections`, `timeouts`; test `scripts/process-rule-checks.test.sh`) builds three rows; CI runs it in the `line-budget-frozen` job.

| Rule | State | Script or how |
|:---|:---|:---|
| One concern per PR; gate rule alone; new PR for a second concern; separate commits | Written | A judgment of what a concern is |
| About 400 changed lines | Enforced (warning only) | `scripts/process-rule-checks.sh size`: sums `git diff --numstat` outside `tests/` and `*.test.sh`, prints a warning above 400, exits 0 |
| Threat model, allow-list design, probe list in the PR description | Enforced | `scripts/process-rule-checks.sh sections`: when the diff touches `scripts/*.sh`, `scripts/*.py` (not `*.test.sh`), `scripts/run-gates.map` or `.github/workflows/`, the description needs the headings `## Threat model`, `## Allow-list design` and `## Probe list`, each with text; `.github/pull_request_template.md` carries them. Fenced headings, a repeated heading and text with under 20 letters or digits are refused. The check runs on `opened`, `synchronize`, `reopened`, `labeled` and `unlabeled`, not on `edited` (an edit would restart the whole workflow and, through `cancel-in-progress`, replace a finished run by one whose jobs may skip): after editing the description, push a commit or toggle a label to re-run it; an edit that removes the sections after a green run is caught only by that re-run. Whether the text is any good stays review |
| Allow-lists, never deny-lists; fail closed | Written | Review judgment |
| Both halves: probes refused and legitimate routes pass | Written | Review judgment |
| No threshold, canary, budget or timeout moved | Partly enforced | `scripts/check-line-budget-frozen.sh` (line-budget rows), `scripts/check-fences-frozen.sh` (fence snapshot) and `scripts/process-rule-checks.sh timeouts` (`timeout-minutes`). Canary values stay written |
| Real-scaffold proof before first review | Partly enforced | `scripts/day-one.test.sh` runs every stack and CI host offline; `.github/workflows/scaffold-verify.yml` scaffolds monthly. Whether a given gate PR ran it stays written |
| Clean control and revert proof | Written | A revert proof needs a human or a mutation run |
| Fixtures built by the real copy sequence | Cheap | One shared fixture helper that runs the real copy sequence (as `scripts/harness-refresh.test.sh` and `scripts/day-one.test.sh` do), and a lint that rejects other fixture builders in `scripts/*.test.sh` |
| Test file takes a name filter (goal, not yet required) | Cheap | Lint that each `scripts/*.test.sh` reads one filter variable. No test file implements a filter today |
| Shard a test file that cannot fit its job limit | Written | The `timeout-minutes` limit itself fails the job |
| Targeted and full test of every changed script | Partly enforced | `scripts/run-gates.sh --changed` runs the gates whose inputs changed; CI runs the full suite. Running them before the PR is written |
| Nothing merges red | Partly enforced | The `all-checks` job in `.github/workflows/validate-skills.yml` fails when any job fails; making it a required check is a repository setting, not a file here |
| One review sweep per round; three-round cap; majors block | Written | Review process |
| Minors list empty before a release | Cheap | The release PR check reads the running list file, once one exists |
| Every job has a limit; no limit raised | Enforced | `scripts/process-rule-checks.sh timeouts`: every job needs one plain job-level `timeout-minutes`; an existing job may not exceed its base value; a new job may not exceed the highest base value; a job that calls a local reusable workflow (`uses: ./.github/workflows/...`) is exempt (GitHub allows no job-level limit there) and the called file's own jobs are checked; a limit is 1 to 6 digits; any other workflow shape (odd indent, a CR byte, an odd column-0 line inside `jobs:`, remote or self `uses:`, a `jobs:` with no job) is refused |
| Every local check also runs in CI | Partly enforced | `scripts/check-tests-wired.sh` covers only `scripts/*.test.sh`, `scripts/test-*.sh` and `adapters/*/*.test.mjs`; `scripts/run-gates.test.sh` checks that every workflow command has a row in `scripts/run-gates.map`. Other local checks stay written |
| Wall time of the slowest jobs recorded | Written | Read from the Actions run page |
| Release proofs before a bump | Partly enforced | `scripts/day-one.test.sh` and `scripts/harness-refresh.test.sh` cover scaffold and migration; `scripts/measure-seeded-load.sh` covers always-loaded bytes and hook output caps only. Not scripted: that all of it ran for this release |
| Proof reports outside cleaned folders, read before cleanup | Written | Review judgment |
| Changelog fragments; `CHANGELOG.md` untouched | Enforced | `scripts/changelog-check.sh`, `.github/workflows/changelog-fragment.yml` |

## Release PR

Normal PRs never edit `CHANGELOG.md`, and `## [Unreleased]` in it stays empty: an entry goes into a `changelog.d/` fragment, never under that heading. `scripts/changelog-check.sh` fails any PR that leaves an entry there, and `changelog-assemble.sh` refuses to run while one is there.

Before the bump, the release proofs under "Release and proofs" above apply. The release PR runs `bash scripts/changelog-assemble.sh <N.N.N> <YYYY-MM-DD>` and bumps `version` in `.claude-plugin/plugin.json` and `templatecentral_version` in `.claude/harness.json`. It changes nothing else: those two files may differ from the merge base only in the version value, which must be higher. `scripts/changelog-check.sh` replays the assemble and requires a byte-for-byte match (rules in `changelog.d/README.md`). Only for a version that is not published as an immutable GitHub release (GitHub locks the tag of such a release; after that, ship a new version with a release PR), a fold PR runs `bash scripts/changelog-assemble.sh --fold` instead: it folds every fragment into the existing top section (same version and date, no bump, no other file) and the check replays that too.

## Commit Style

Follow [Conventional Commits](https://www.conventionalcommits.org/):

```
feat(add): add websocket capability reference for nextjs
fix(fastapi): correct pytest async config in scaffold
docs(readme): update skills table
```

## Scheduled loops

Two loop workflows exist. `scaffold-verify.yml` runs on the 1st of each month; `ecosystem-refresh.yml` keeps its schedule in the file but is disabled in the repository's Actions settings, so it runs only when a maintainer enables it or triggers it by hand. Both require Anthropic credentials: either the `ANTHROPIC_API_KEY` repository secret (API) or `CLAUDE_CODE_OAUTH_TOKEN` (Claude subscription — generate with `claude setup-token`). If neither secret is configured, scheduled runs **skip gracefully** with a notice instead of failing. Either workflow can also be triggered manually via **Actions → Run workflow**.

| Workflow | Schedule | What it does |
|---|---|---|
| `ecosystem-refresh.yml` | 02:00 UTC on the 1st | A read-only agent job runs a full web scan (Step 0b of `.claude/skills/tc-audit/implementation.md`) and writes `.claude/audit-ecosystem-research.md` plus a PR summary. A separate publish job with no LLM checks the output (two files, size limits, one changed path) and opens the PR. |
| `scaffold-verify.yml` | 03:00 UTC on the 1st | Scaffolds each stack (`fastapi`, `nestjs`, `nextjs`, `vite-react`) into a clean directory, runs all quality gates exactly as documented, and fails if any template file is missing or any gate does not pass. |

**Handling scaffold-verify failures:** when any matrix leg fails the workflow automatically opens a GitHub issue titled `scaffold-verify: <stack> failed <date>`. Triage: find the broken template section named in the agent output, then open a fix PR.

## Questions

Open a [Discussion](https://github.com/cljiahao/templatecentral/discussions) for anything that doesn't fit an issue.
