# Changelog

All notable changes to templatecentral are documented here.

Format follows [Keep a Changelog](https://keepachangelog.com/en/1.0.0/).

---

## [Unreleased]

---

## [9.0.0] — 2026-12-25

### Changed
- Test labels and one test fixture line use neutral names in place of internal product names.
- The released-hash list of the harness refresh holds the files seeded by 8.1.0.
- CI: the pristine history and renamed project keys tests run in harness refresh shard 1, so shard 3 stays inside its job time limit.
- Seeded files, script messages and skill text now use the name Protostar. A refresh of an older project updates
  the seeded files you have not edited; markers and other names that older projects hold are still read.
- Docs, adapters and repository files use the name Protostar. `adapters/opencode/templatecentral.plugin.js` is now `adapters/opencode/protostar.plugin.js`: update your `opencode.json` path. Adapter block messages start with `[protostar]`.
- Links and clone paths use the new repository name, `cljiahao/protostar`, and the README upgrade steps add an optional move to the `protostar` marketplace name.
- The `AGENTS.md` markers, the hook shim message and the waiting-file suffix move to the `protostar` name (`.protostar-new`); the
  `templateCentral` markers and `.templatecentral-new` files of an older project are still read, and a refresh or trim rewrites the markers.
- The Azure pipeline steps templates are now `azure-pipelines/protostar-gates.yml`, `protostar-code-gates.yml` and
  `protostar-test-gates.yml`. A refresh of an older project moves them in one step, and keeps an old file while a
  pipeline line still names it.
- Breaking: the plugin is now `protostar`, and every skill is `protostar:add`, `protostar:migrate`,
  `protostar:scaffold` or `protostar:standards`. The names with the `templatecentral` prefix no longer resolve. To move an
  existing install, follow the upgrade steps in the README: the marketplace `renames` map alone moves only an
  enabled user-scope install. Then run `protostar:migrate` in each project the plugin scaffolded.
- Three names written into your project move to `protostar`: the manifest key `protostar_version`, the git key
  `protostar.base` and line 1 of `.claude/gate-baseline.txt`. New projects get only the new names and the older
  ones are still read. A refresh of an older project writes both version keys, so the gates that judge it can
  read them, and the next version's refresh drops the old key and moves line 1. Merge each refresh before you
  run the next one.
- The migrate guide and the harness doc state that the harness base check does not cover a project in a subfolder of a repository.
- The README upgrade steps cover a marketplace added with a tag or branch, committing the project settings, and the project scope in the full move.

### Fixed
- Adoption guide: the first push after it passes. It now adds the Cobertura reporter and `coverage.include`, copies the tests for the files it copies, and ignores the build output before the baseline is recorded. `set-coverage-floor.sh` says how to fix a one-line `test` block.
- Adoption guide: the copy steps now run before the manifest is written, so the first push no longer judges `scripts/check-route-logging.mjs` as project code. `harness-refresh.sh` names and, on `--apply`, records a shipped script that is identical to its template but missing from `.claude/harness.json`; an edited file is never recorded. Also clearer: one way to copy seeded files in a migration, what to do when pnpm refuses an old lockfile, and the build-output eslint ignore before a gate baseline. A refresh that keeps an Azure pipeline now names the two new gate files to include and their jobs, and the refresh guide covers the hook shim on other branches, a gate baseline taken after a failed install, and `--require-hashes` with an unhashed dev file.
- `verify-harness.sh` counts an Azure gate file only when a pipeline includes it on a `template:` line: `azure-pipelines.yml`, another tracked pipeline file that includes a gate file, or a file either of them includes. A kept pipeline that includes none of the new gate files now fails with `GATE MISSING` and the line to add.
- On the first push of a harness adoption or refresh, the change-size check no longer counts the `.claude/.harness-base` copy of a `.claude/` harness file that `.claude/seeded-paths.txt` does not list, such as `.claude/hooks/block-no-verify.sh`. The copy must still match the file, and `scripts/` and `.lefthook/` files still need to be listed.
- Git hooks installed by an older version keep working: the Python hook check now leaves them unchanged, so branches that still hold the older script accept them. They are updated only when they are installed again.
- The change-size helper that lists accepted harness manifest rows now rejects a row that names a folder, so its output holds only files, as its comment says. No project sees a different result, because such a row never left anything out of the count.
- `harness-merge.sh` copies the new template over the `.claude/.harness-base` copy after it merges `.claude/settings.json` or `.claude/verify-harness.sh`, so the next refresh does not merge from the older template.
- A project that kept an older `scripts/lib.sh` no longer has its configured base key ignored: every seeded script
  that asks `lib.sh` for the base now stops and asks for the current `scripts/lib.sh` when `protostar.base` or
  `templatecentral.base` is set. `verify-harness.sh --base auto` names the cause when the two keys differ.
- `check-harness-base.sh` judges the project folder that holds it, from any current folder; a relative path to it
  no longer fails with "No such file or directory". A project in a subfolder of a repository is not supported by
  this check: it stops with a message when the base holds the project's checker.
- The live complexity check now says to restore an edited seeded file instead of only removing the ignore the refresh added for it, and the quality compare no longer lists the `.claude/.harness-base` copies as gate configuration files.
- The seeded CI gate ratchet step no longer fails with a `usage:` error when the base branch holds a `ci-gates.sh`
  from 7.x, which has no `ratchet` command: the PR's own copy runs it, with a notice. When the base copy has
  run, the step puts the PR's own `ci-gates.sh` back.
- On Azure the gate ratchet is now the last step of its job, so a red ratchet no longer skips the checks that
  came after it. The TypeScript pipeline runs lint, duplication and dead code before the gates include.
- Refresh and adoption guides: an Azure pipeline you keep includes `protostar-code-gates.yml` or `protostar-test-gates.yml` only when `verify-harness.sh` names it under `GATE MISSING`, so gates it already runs are not run twice or in a job without the dev tools. The format step before a refresh covers only what CI checks and leaves out guarded files. `adopt-install.md` also covers a lockfile rebuilt from `node_modules` and adds the `prepare` script.
- The harness refresh adds the new version key wherever the old one stands, keeps a CRLF line 1 of `AGENTS.md`, leaves a line 1 with extra words and a document with a NUL byte alone, offers the template (not a copy of your own text) when the document changes during the run, names an obsolete waiting file, and no longer mistakes your own `my-...-gates.yml` for a seeded pipeline file.
- Harness refresh: the `.claude/.harness-base/` copies keep the file mode, the state line counts
  kept superseded files apart from modified ones, the live check no longer cuts the
  `verify-harness.sh` output inside a command, a `settings.json` merge that changes nothing prints
  the `--keep` command, an unedited older hook entry is no longer called your variant, and the
  guide covers old skill names and the 8.0.0 upgrade refusal on Azure.
- `harness-refresh.sh` now replaces an unedited `docs/CONSTITUTION.md` from releases 4.5.0 to 5.0.1 instead of reporting it `MODIFIED`. The `[Project Name]` text in that file is carried into the new one. An edited copy is still `MODIFIED`.
- `harness-refresh.sh` now removes an unedited `post-edit-typecheck.sh` or `subagent-stop.sh` of a FastAPI project from release 4.5.0 when `harness.json` holds no matching record of it. An edited copy stays.
- `harness-refresh.sh --apply` retries the test-count raise on every apply while `.claude/test-count.txt` is at `min_tests 1`, not only on the apply that creates the file. A project that was not installed on the first apply gets the suite's count on a later one.
- The gate ratchet refuses a `.claude/gate-baseline.txt` whose first line ends in a carriage return, as
  `gate-baseline.sh validate` already does. A version or route key nested inside another object of
  `.claude/harness.json` is no longer read as the top-level key.
  A baseline already committed with carriage returns can still be repaired to the same rows with LF line ends.

---

## [8.1.0] — 2026-12-24

### Added
- `scripts/changelog-assemble.sh --fold` folds every changelog fragment into the existing top release section (same version and date, no bump), only for a version that is not published as an immutable GitHub release, because GitHub locks the tag of such a release (after that, ship a new version with a release PR); `scripts/changelog-check.sh` accepts that PR only when it deletes every fragment, changes nothing but `CHANGELOG.md`, keeps both version values equal to the top heading, and matches a replay of `--fold` byte for byte.
- `scripts/hook-speed.real.test.sh` times `lefthook run pre-commit` and `lefthook run pre-push` on a real nextjs and a real fastapi scaffold and fails over the documented budgets (10 s and 2 minutes). It prints both timings and each step's time every run. CI runs it in the `complexity-real-tests` job.
- Seeded `AGENTS.md` tells the agent that a correction it has to repeat becomes a check (hook, lint rule, test), and seeded `docs/harness.md` states the exit-code convention (0 ok, 1 gate failed, 2 setup or usage error).
- Seeded `docs/harness.md` adds a three-rule refactor section; the nextjs and vite-react `AGENTS.md` gain a run-the-app line after UI changes (the vite-react Commands line loses two build details to stay in the byte budget); `skills/test/implementation.md` gains a property-test sentence.
- New `docs/practices.md` maps the vstack, AEVF (all 18 principles), Lauren Tan and other vocsong practices to the seeded files that implement them, with a status per row; `scripts/practices-map.test.sh` fails when a named path does not exist.
- Seeded `scripts/check-red-on-base.sh <ts|py>` (gate `redonbase`, pre-push and CI): a push or pull request that adds a `changelog.d/<slug>.fixed.md` fragment must add or change a test file that fails against the merge base, so a fix cannot ship with a test that would pass without it. Nothing runs when no fixed fragment is added.
- Seeded review checklist gains three lenses from pstack: `root-cause` (a guard or default that hides a bug), `blast-radius` (a changed shared symbol with an unchecked consumer) and `boundary-parse` (an external value used without a schema parse). One line each; no new gate.
- Seeded TypeScript stacks (Next.js, Vite + React, NestJS) lint `@typescript-eslint/no-explicit-any`, `switch-exhaustiveness-check` and `consistent-type-assertions` (object-literal assertions refused) as errors; Next.js and Vite + React now lint with type information, and the seeded components wrap their props in `Readonly<>` for the type-aware Sonar rules that turns on.

### Changed
- The seeded change-size gate is now one general rule: on a harness bootstrap, root lockfiles, `.claude/harness.json`, `.claude/gate-baseline.txt` and files equal to their seeded copy are not counted. The lockfile name list, the manifest-row byte credit, the hashed-requirements rule, the scratch git dir and the first-push heuristics are gone (`check-change-size.sh` 395 to 244 lines).
- `validate-skills.yml` finishes sooner on a code PR: the keyless gate tests, AGENTS.md trim tests and refresh adopt-route tests run as parallel jobs, and `run-gates.test.sh` has its own job. Every job is required by `All checks`, and every runner covers the same test set.
- The changelog script headers and `changelog.d/README.md` say that `--fold` is only for a version that is not published as an immutable GitHub release. (repo-internal)
- Seeded gate failures that named only the problem now also name the fix, so an agent corrects the code on the first retry: `check-head-match.sh`, `check-import-layers.sh`, `gate-ratchet.sh`, `smoke.sh`, `run-verify.sh`, `check-py-sonar.sh`, `check-mutation-diff.sh` and the dependency-audit paths of `ci-gates.sh`, `gate-baseline.sh` and `set-coverage-floor.sh`. No exit code or rule changed.
- The seeded `count_in()` (`check-dead-code.sh`, `check-import-layers.sh`) and `need_helper()` (`check-licences.sh`, `generate-sbom.sh`) now live once in `scripts/lib.sh`; each of those four gates exits 2 with the cause and the `templatecentral:migrate` fix when `lib.sh` is missing or lacks the function. No gate result changes.
- The five seeded hooks `protect-files.sh`, `block-no-verify.sh`, `post-edit-comment-check.sh`, `lib-json.sh` and `stop-checks.sh` now live once in `template/.claude/hooks/`, with the node/python3 and per-stack differences in `# tc-only:` blocks. Projects get the same files at the same paths.
- The Stop hook keeps one count file, `<git-dir>/tc-stop-count`, holding the session id and the number, in place of the `tc-stop-budget` directory; the day-old pruning is gone, and a count that is not 1 to 6 digits reads as 0. After 3 blocked stops it still lets the turn end with `UNVERIFIED:`.
- The seeded `scripts/lib.sh` holds `py_pythonpath` once (`run-verify.sh` and `set-coverage-floor.sh` both source it), and its unused lockfile helpers (`TC_SUPPLY_CHAIN_LOCKS`, `TC_OTHER_LOCKS`, `tc_lockfile_path`) are removed.
- The seeded `comments` and `commentshape` merge gates are one gate, `comments` (`bash .claude/ci-gates.sh comments`): it fails change-narration comments, then judges the shape of added comments with `scripts/check-comments.sh`, with the same findings and exit codes as the two gates had. The `skip-comment-check` label still skips only the narration check. `.claude/gates.txt`, `verify-harness.sh`, the three CI templates and `docs/harness.md` list one gate; a harness refresh drops the `commentshape` row. `check-comments.sh` and `check-duplicate-tests.sh` use the one `need_helper` in `scripts/lib.sh`.
- Seeded gate scripts `check-supply-chain.sh`, `set-coverage-floor.sh` and `gate-baseline.sh` drop parsing branches and "Will not catch" text that only guarded input forms no tool or accident produces; each keeps a short limits header.
- Seeded `AGENTS.md` and `docs/CONSTITUTION.md` drop rules stated twice: the tests line points to the test-value rule (CONSTITUTION §4), the `--no-verify` and feature-branch lines in §6 go (the `block-no-verify` hook and §5 hold them), and the stack files no longer repeat the no-secrets rule.
- Test infra: the testless TS CI test now runs the test-count step and covers a baseline of 2, and the seeded verify test no longer builds `//` paths when `TMPDIR` ends in `/`.
- Seeded `AGENTS.md`: the two gate-restating rule lines per stack became one intent line pointing to `docs/harness.md`, and the AI Harness tail is shorter (about 330 bytes less always-loaded per stack; the AGENTS.md cap drops to 2200).
- Seeded `docs/harness.md` trimmed: repeated pointers, the duplicated ratchet bullets and the repeated 913-test measurement are folded into one statement each, and the comment check is named as the single `comments` gate.

### Removed
- The 7.x `guard='<regex>'` compat line is gone from the seeded harness: `verify-harness.sh --guard-line`, the `GUARD BLOCK MALFORMED`, `GUARD LINE SHORT` and `GUARD LINE WIDE` checks, the compat block that `harness-merge.sh` appended, and its rewrite in `regen-harness.sh` and `harness-refresh.sh`. A refresh of a project that still holds the old line replaces `verify-harness.sh` with the template, so the line goes away; a tracked file outside `.claude/` that reads it is named in the existing dropped-line WARN.

### Fixed
- The adopt path's remaining `--gate-baseline` offers in the migrate docs now pass `--route adopt` and `--allow-dirty`.
- Adoption creates `changelog.d/README.md`, so the folder exists after a clone and the first `src/` change has a place for its fragment.
- Adopting a project no longer blocks the first push on comments it already had: `--gate-baseline` now records comment findings per file (gate `comments`), and `check-comments.sh` in whole-content mode fails only on a file over its recorded count. Changed lines are judged as before.
- `migrate` adopt: one `--gate-baseline` run no longer records docs findings for a manifest or codemap that adoption writes afterwards, so no later prune is needed. The printed follow-up `--gate-baseline` command now passes the project's `--route`.
- `migrate` `--gate-baseline`: a run that leaves a gate unrecorded (for example its tool is not
  installed yet) now lists each one under NEXT with the command that records it, and no longer prints
  the plain commit line.
- Gate baseline: a configured but not installed ruff is reported as not recorded instead of
  being skipped, and `bundle-size` is skipped on a project that is not a Next.js or Vite app.
- `migrate` refresh: a test count that stays at `min_tests 1` is no longer reported as raised.
- The adopt part now adds the `coverage/**` ignore and the `sonarjs/cognitive-complexity` rule to a stock create-next-app `eslint.config.mjs` (`const eslintConfig = defineConfig([...]); export default eslintConfig;`); any `export default <identifier>;` is accepted, other shapes keep the manual NOTE.
- `migrate` adopt: legacy source is formatted on the base branch in its own pull request before anything else is written, and the adoption branch is cut after it, so it needs no rebase and the formatting commit never touches a lockfile.
- `migrate` refresh: a project whose `ruff format --check` fails on the base now has the same format-on-base route before `--apply`.
- The FastAPI CI lint job installs the frontend folder's packages from its lockfile before the dead-code gate, which needs knip there.
- A dead-code baseline is no longer recorded or forgiven when one of the apps could not be checked; the gate now prints that app's cause.
- `migrate` adopt docs: the FastAPI section covers the frontend folder's knip setup, the `GET /health` route and its test, `smoke.conf` on a first adoption, an empty `.env.example`, and the baseline row a pre-commit auto-fix leaves; the refresh guide's `smoke.conf` advice now fits a base with no checker.
- Adopting a project with no tests no longer records `unlisted binary vitest` as a dead-code baseline row: the `knip.jsonc` the adopt part writes ignores the `vitest` binary while the project has no tests and no vitest.
- The `knip.jsonc` adoption writes now lists `jscpd` in `ignoreDependencies`, so raw `knip` no longer exits 1 with "Unused devDependencies: jscpd".
- The Azure include-in-your-own-pipeline FastAPI duplication step scans the roots `jscpd_roots` returns, like the GitHub and Azure Python CI steps.
- The migrate docs now cover the adopt and refresh gaps the v8 proof found: pin a young package when `minimumReleaseAge` fails the install and rerun it before `--gate-baseline`, strip stack blocks from a hand-copied CI file, format legacy source in its own commit before the coverage baseline, `-r requirements.txt` in `requirements-dev.txt`, and the `app` export plus `uvicorn` that `scripts/smoke.sh` needs.
- Adopt guide: the health route step installs `pino` and `pino-pretty` and copies the logger before the wrapper that imports it,
  and it runs before the coverage floor is measured and before the gate baseline is recorded; root `app/` paths are stated.
- Adopt guide: the `check` script's helper files are copied before the script names them, and the baseline run says to install and build first.
- Adopt guide: a hashed pip lock installs in two runs, because one run with `requirements-dev.txt` fails in hash mode; only the `-r requirements.txt` line is left out of the second run.
- Next.js health route: no unused `_req` argument, so a project lint config without an underscore exception accepts it.
- FastAPI adopt: a flat app with no package under `src/` gets an empty `src/core` package and a placeholder layer contract, with a note that it checks nothing yet. A name the project root holds or python imports is skipped.
- Adopt baseline run: an absolute `BUNDLE_DIR` no longer gives a false "build the app" refusal.
- The adopt docs now name the health route the `smoke` gate needs on nextjs (`src/app/api/health/route.ts` and `with-logging.ts`, copied from the scaffold) and nestjs (`/health`), say to run prettier on `docs/quality-baseline.md`, give the fastapi order (install dev requirements, then step 11 again), and note that `FAIL coverage floor` in the first live check is expected until step 11.
- `gate-baseline.sh` now gets the same pinned, checksum-verified hadolint as `ci-gates.sh dockerfile` (one shared `ensure_hadolint` in `scripts/lib.sh`), so adopting a project on a machine without hadolint records the findings the CI dockerfile gate checks and the first push no longer fails. Offline, the NOTE path is unchanged.
- Following `gate-baseline.sh run prune` no longer blocks the push and CI: `verify-harness.sh --base` accepts a `.claude/gate-baseline.txt` that only removes entries or lowers numbers, and still refuses a new entry, a raised number or any other change. `prune` no longer raises a `test-budget` source count.
- `bundle-size` on a frontend in a subfolder is listed on a refresh too, and every printed command carries `BUNDLE_DIR`.
- `gate-baseline.sh run record <gate>` and `run rebaseline <gate>` exit 1 when the named gate cannot run and records nothing, and `bundle-size` reports gzip bytes, not findings.
- A frontend within its bundle budget at adoption now gets a `bundle-size` baseline entry too, and recording again does not raise it. A harness refresh adds no in-budget entry to a committed baseline, so the refresh passes the gate ratchet. A `BUNDLE_DIR` with no frontend in it fails a named record. `test-budget` messages count excess test LOC.
- `gate-baseline.sh` reads an absolute `BUNDLE_DIR` the way `check-bundle-size.sh` does, so the bundle-size entry is recorded; an absolute path inside the project is stored and looked up as a relative one. With no manifest and no `BUNDLE_DIR`, a Next.js or Vite frontend in a subfolder is listed as not recorded, not as "not a bundle app".
- CI installs a pinned lefthook, so the live pre-push probes run there, and skipping them under CI fails. The release-age install retry now waits out a 15 minute release train, and the fastapi boundaries test repairs a corrupt uv cache once. (repo-internal)
- The seeded GitHub and Azure TypeScript CI pipelines no longer fail on a project adopted with no tests: when `ts_no_tests` matches and `.claude/test-count.txt` still says `min_tests 1`, the test shards, report merge and coverage steps print a NOTE and pass. A project with a higher recorded count, a test runner, a `test:ci` script or a test file fails as before.
- The seeded dead-code gate now prints one fix line after its findings: delete or wire in what knip or vulture reports, or add a commented `knip.jsonc` or `[tool.vulture]` entry for a real false positive.
- Changed-line coverage is decided by `.claude/ci-gates.sh diffcover` alone: CI, pre-push and a local run call it with the same pin, floor and report, so a local run can no longer pass where CI fails. It now fails closed on a missing base or report, and `TC_LOCAL_RUN` no longer skips it. Code outside `src/` (a root `app/`, a flat package) that the coverage report lists is judged too, locally and on push as well as in CI.
- The changelog and changed-line coverage gates now share one list of app code folders, so a root `app/`, `lib/`, `pages/` or flat Python app is no longer skipped. A docstring-only or type-only change passes instead of failing with no coverage lines, while an edit inside an untested multi-line statement or an app file missing from the report fails, and a direct run on a TypeScript project with no tests yet is skipped as CI and pre-push skip it.
- Seeded `ci-gates.sh`: the `diffcover` and `comments` gates judge a renamed file by the lines it changes, so a pure `git mv` no longer reads as new code. The `deps` gate no longer fails on a `uv.lock` that lists no dependency when `requirements.txt` is present; it audits the requirements files instead.
- README and other docs now match the code: plugin update against harness refresh, 8.x support, adapter guard lists, the git-hook guard's limits and the skill count.
- `SECURITY.md`: 7.x is no longer supported.
- Seeded `scripts/gate-ratchet.sh` now ratchets the eslint `sonarjs/cognitive-complexity` limit: it may not rise, its severity may not drop from error to warn, off, 1 or 0, and the rule may not disappear; a literal form the gate cannot read fails closed.
- The FastAPI scaffold's verification gate now starts the app on a free port instead of 8000, so another
  server can no longer answer its `/health` probe, and it prints `GATE FAILED` when the app does not answer.
- `TC_PART=finish` now succeeds on a rerun when its base-snapshot mirror is read-only (0444), as after `cp -p` of read-only plugin files, and leaves the same mirror; the `.prettierignore` copy tolerates a read-only earlier file the same way.
- Seeded gates: a file moved into a judged path from an unjudged one now counts as wholly new for `diffcover` (checked against the coverage report) and for both `comments` checks; `diffcover` and `changelog` no longer miss files with non-ASCII names; `deps` passes over a non-empty `uv.lock` only when it is whole and lists no dependency, so a cut-off lock is judged.
- The seeded comments gate exits 2 and says "checker error" when `scripts/check-comments.sh` or the narration scan fails, and exits 1 only for a finding; the ratchet gate does the same when `gate-ratchet.sh --list-guarded` hits a checker error. The GitHub `comment-hygiene` job pins Node (TypeScript) or Python (FastAPI) like the other jobs, and a stray blank line is gone from the Azure gates template.
- The seeded Python CI duplication step (GitHub and Azure) scans the same folders as the pre-push gate: `src`, else `app` (`scripts/lib.sh` `jscpd_roots`, which now has a Python list of `app` only, picked when there is no `package.json`). An adopted FastAPI project with a root `app/` no longer passes pre-push and fails CI; a Python package folder outside `src` and `app` is not scanned. A symlinked `app` is skipped, with a probe.
- The seeded duplication gate (`scripts/check-shared-gates.sh duplication` and the `duplication` entry of `scripts/gate-baseline.sh`) now works on an adopted TypeScript project whose source is not under `src/` (create-next-app without `--src-dir`): with no `src/` it scans each of `app`, `pages`, `components` and `lib` that exists, and with none of them it fails with a clear message instead of jscpd's raw path error. A project with `src/` runs jscpd exactly as before. The seeded TypeScript CI duplication steps (GitHub and Azure) now run `bash scripts/check-shared-gates.sh duplication`, so CI scans the same folders as pre-push.
- The live check no longer reports the harness refresh's waiting `lefthook.yml.templatecentral-new` as a second Lefthook config.
- Seeded gates: setup errors in `scan-secrets.sh`, `check-head-match.sh`, `check-env-example.sh`, `check-workarounds.sh` and `check-dockerfile.sh` exit 2 (check failed stays 1) and the Exit codes table in `docs/harness.md` says so.
  `ci-gates.sh` reports exit 2 from the secrets, workarounds and env-example gates as a check that could not run, not as a finding.
  `check-docs.sh` and `ci-gates.sh` failure messages name the cause and the fix.
  `check-red-on-base.sh` uses `resolve_base`, its Python test patterns no longer match fixtures and its probes no longer pin `PATH`.
  The Stop hook treats a directory at `.git/tc-stop-count` as a missing count, `verify-harness.sh` reads the manifest like `remove-harness.sh`, the `duplicate-tests` comment in both `lefthook.yml` files is correct and the Vite + React `AGENTS.md` names `pnpm preview` again within its byte budget.
- `quality-baseline.sh compare` counts a seeded exclusion that a person writes a second time, and the seeded `gate-baseline.sh growth` refuses a baseline path that is absolute or has a `..` segment.
- Minors batch: the change-size bootstrap exempts only a root `requirements.txt`, not `requirements-dev.txt`; `set-coverage-floor.sh` exits 2 when `lib.sh` lacks `py_pythonpath`; a stale comment, a double space and the gate-baseline growth path tests are fixed.
- `migrate` refresh with `--apply --baseline` no longer fails on a project whose `.claude/harness.json` is pretty-printed, such as one seeded by 6.0.3: the manifest readers accept any JSON layout and either key order, and the before/after compare reads commits from the project, not the current directory.
- Harness refresh no longer reports these unedited files as `MODIFIED`: `scripts/check-route-logging.mjs` of an 8.0.0
  Next.js project, and `.claude/settings.json`, `FUTURE.md` and the hooks the refresh still ships, as seeded by releases
  4.0.0 to 5.0.0.
- Docs and messages found by the scaffold and migration proof: the adopt docs say which signal picks adopt or refresh, where the CI file is installed from and how a flat `src/main.py` FastAPI app is laid out; the `tc-copy` parts that migrate runs are listed correctly; the seeded harness doc states the release-age pin, `SMOKE_PORT` and the expected first-push refusal; and the dead-code message covers an app with no knip config.
- The first adopt apply, which runs before the manifest exists, now writes `.claude/test-count.txt` and prints the not-yet-installed git hooks as NOTE; the manifest step no longer marks the manifest partial or records version 0.0.0 for the project's own `vitest.config` or `vite.config`; `gate-baseline` records the built-in Dockerfile findings (digest pin, `:latest`, `USER`, `ADD` URL) when hadolint is not installed.
- `quality-baseline.sh` no longer counts the harness's own seeded exclusion entries (the seeded `.jscpd.json` ignore list and the seeded-ignores.txt entries adopt adds to `eslint.config.*`) as added exclusions, so `--compare` right after a clean adoption reports no WORSE exclusions row; an exclusion a person adds still counts.
- `quality-baseline.sh` now measures cognitive complexity in `.mts` and `.cts` files. With the complexity row measured, their findings were dropped from the lint count and counted in neither row.
- `quality-baseline.sh --full` leaves the project tree as it found it: pnpm 12 no longer installs before `pnpm exec`, so no `pnpm-lock.yaml` or default-store `node_modules` is left behind.
- Quality baseline compare no longer counts the ruff `extend-exclude` and test `per-file-ignores` entries that adopting a fastapi project writes into `pyproject.toml` as new exclusions, so a clean adoption passes compare. The seeded entries are read from the fastapi template at run time; a project's own ruff entry still counts.
- Quality baseline compare no longer reports harness-caused changes as worse right after an adopt or refresh: the seeded hook files recorded in `.claude/seeded-paths.txt` count as harness ignores in `eslint.config.*`, and the `sonarjs/cognitive-complexity` findings are counted only in the complexity row, not again in lint findings.
- The seeded CI ratchet gate no longer fails the first adoption PR of a project whose legacy base has no harness and none of the guarded files: `gate-ratchet.sh --list-guarded` exits 3 for that case and `ci-gates.sh ratchet` passes with a NOTE. An empty list at a base that has the harness, a non-zero checker exit, or an exit 3 from a base that holds the harness still fails.
- A refreshed or adopted project can push again: `gate-ratchet.sh` no longer refuses a baseline holding `comments` rows ("unknown gate comments"). The recorder and the ratchet now read one gate list, and `gate-baseline.sh record` refuses a gate that is not on it. The Python type baseline now records `pyright src/` only, the scope push and CI check.
- The seeded ratchet gate now fails closed on a tool error: a `grep` that exits 2 or more stops `gate-ratchet.sh` with exit 2 instead of reading as "no match", and `ci-gates.sh ratchet` tells a path missing in a valid merge base apart from a git failure (exit 2) before it takes the adoption-base exemption.
- The gate ratchet no longer judges the `.claude/.harness-base/` merge copies, so a harness refresh that changes `scripts/gate-baselined.sh` can be pushed and can pass CI. A base that still holds the older ratchet needs an owner review for its first such refresh.
- The gate ratchet no longer says that the `allow-gate-change` label waives a change to `scripts/gate-baselined.sh`: that file enforces the gates, so it needs the owner review that branch protection requires. The migrate and harness docs no longer ask for the label where it has no effect.
- The Dockerfile gate advice and the harness refresh no longer ask for the `allow-gate-change` label where it has no effect: a raised count in an existing baseline needs the owner review, and a new `seeded-paths.txt` needs no label.
- The red-on-base pre-push gate no longer leaves the project's `node_modules` broken on a TypeScript stack: it ran `pnpm exec vitest` through a symlinked `node_modules`, and pnpm 12 relinked real entries (such as `typescript`) into the deleted temporary worktree. It now runs the project's own `node_modules/.bin/vitest` directly, from a temporary tree whose `node_modules` is a real folder of per-entry links, and writes nothing outside its temp folder.
- A Python quality-baseline compare no longer counts findings of ruff rules that only the after run enables (the seeded rules a refresh or adoption adds) as worse; it lists them with their counts, and a new finding of a rule enabled before still fails. `--full` tables gain `lint findings by rule` and `lint rules enabled` rows.
- `harness-live.sh` names the regen step, not a sidecar merge, when `verify-harness.sh` fails with no merge waiting.
- The eslint ignores the refresh adds are judged per seeded script, so a config that already ignores `check-comments` still gets `scripts/check-route-logging.mjs` and plain `eslint .` stays green after `--take-seeded`.
- migrate: the `harness-refresh.sh` first-apply comment states that `.claude/test-count.txt` is the only signal of an earlier apply (seeded files such as `.claude/gates.txt` exist before adopt-install step 11) and names the limit for a project without `scripts/check-test-count.sh`.
- Upgrading from 8.0.0 to 8.1.0: the harness refresh is refused on all four stacks, before the
  push and in CI, with `WEAKENED .claude/gates.txt: gate row removed:` for
  `comments|-|ci-gates.sh comments` and `commentshape|scripts/check-comments.sh|ci-gates.sh commentshape`.
  This is expected: the new row `comments|scripts/check-comments.sh|ci-gates.sh comments` runs both
  checks. Do not put the old rows back; `allow-gate-change` cannot waive it. Land it by owner review,
  as the harness refresh guide describes.
- The release workflow no longer fails when the changelog section is over GitHub's 125000-character release body limit: a longer section is cut at a line boundary under 120000 bytes, with a link to `CHANGELOG.md` at the tag first and a `…(more in CHANGELOG.md)` line last.
- `remove-example` lowers `min_tests` in `.claude/test-count.txt` by the number of example tests it removes, so the test-count gate no longer fails after the cleanup.
- A FastAPI project with a TypeScript frontend folder can run the comments gate: the TypeScript reader `scripts/check-comments.mjs` is now seeded for every stack, so a change under `frontend/` is judged instead of stopping with exit 2.
- The adopt guide formats legacy FastAPI and TypeScript code in a formatting-only change merged into the base branch before the adoption pull request, so the seeded format check passes and the comments and diff-coverage gates do not judge the reformatted lines.
- The quality compare no longer counts findings of newly enabled ESLint rules as worse on TypeScript stacks, as it already did for ruff.
- The adopt guide states when to run the baseline step: after the manifest is written and before the liveness check.
- An adopted Next.js project no longer records `pino-pretty` or the unused `RouteContext` type as dead-code debt.
- The Python CI pipelines install a recorded frontend folder and set `BUNDLE_DIR`, so its bundle size is enforced.
- The vite-react scaffold guide lists the `brand-text.tsx` wordmark in its branding step.
- A nestjs pre-push builds the app before the contract gate, so a push after a source edit is no longer refused for a stale `dist/`.
- The `smoke` gate repeats the build's error lines when the build fails, and `smoke_skip` needs a reason of at least 3 words and 15 characters.
- Adopting a project with no `AGENTS.md` no longer records the copied template's stack-guide references as docs debt: the adopt guide drops them and runs the docs check before the baseline.
- The adopt guide installs `diff-cover`, and gives a frontend folder a `knip.jsonc` with no entry pattern that matches nothing.
- `harness-merge.sh` prints the script's real path in its `--take-seeded` command.
- A fresh Next.js scaffold has headroom above the branch coverage floor, and `remove-example` no longer leaves an unused import that fails the next commit.
- Gate messages name a command that works: diffcover no longer calls a continuation-line edit docstring-only; the dockerfile gate advises `rebaseline` and owner review when findings are already recorded; smoke repeats coloured error lines; a docs check of staged files no longer offers a false prune; the ratchet says what to do when the merge base has no value; test-budget says when a ratio over the limit passed by the day-two allowance.
- The Next.js route-logging check scans `app/api` when the project has a root `app/` folder, as Next.js does, instead of
  always scanning `src/app/api`. An adopted root-app project now gets findings it missed; record existing ones with `--gate-baseline`.
- The refresh no longer tells a fastapi project to edit a `[tool.ruff]` table that does not exist. With only `[tool.ruff.*]` sub-tables it now adds `[tool.ruff]` with the seeded helpers in `extend-exclude`; where it cannot edit the file, the note says the table is absent.
- `scripts/run-gates.sh --check` runs its audit several times faster, so the runner's own test no longer hits its per-run time limit on a busy machine. Findings and exit codes are unchanged. (repo-internal)
- Scaffolding and `add` no longer refuse when a template folder holds the empty `.claude/.cc-writes` directory that Claude Code leaves behind.
- The skills lint accepts that directory too.
- Scaffold template minors are fixed. The NestJS template moves `@nestjs/schematics` to 12, so `pnpm install` prints no `chokidar` peer warning. Next.js and Vite + React move `tw-animate-css` to `^1.5.0`, since 1.4.0 is deprecated. The `TC_PART=late` text now lists all seven files it copies. The Vite + React guide now says that `pnpm install` prints an `eslint` peer warning from `eslint-plugin-jsx-a11y`, which has no release that accepts ESLint 10. The seeded `docs/harness.md` no longer says the Next.js and Vite + React lint rules read one file at a time; they are type-aware.
- A project whose health route needs a database or service no longer has only red CI from the `smoke` gate: a `smoke.conf` file at the project root takes `smoke_path=/api/live` (probe a liveness route instead) or `smoke_skip=<reason>` (do not start the app, print the reason). With neither, the check still fails and the message names both. The gate ratchet fails a PR that adds or changes the setting until the owner labels it `allow-gate-change`, and the harness refresh prints a step to run smoke and ask the user to choose.
- `scripts/check-test-count.sh` skips with a NOTE on a TypeScript project with no tests yet instead of failing with `Command "vitest" not found`.
- Test infra: test scripts that copy a scratch git repo now turn off git background maintenance and gc, which caused a flaky `cp` failure in CI.
- The seeded test-count gate no longer skips a TypeScript project with no tests when its recorded
  `min_tests` is above 1, or when an earlier commit had a test file, a test runner or a `test:ci`
  script. The seeded supply-chain gate fails a `uv.lock` that lists none of the dependencies
  `pyproject.toml` declares, or that names a package it has no entry for.
- `check-tests-wired.sh` now reads job env, step env and earlier `$GITHUB_ENV` writes, and fails when a lefthook suite runs without `LEFTHOOK_BIN`.
- Seeded dead-code gate: the header says the trailing fix lines are not findings, and the Python fix names the `exclude` key. The migrate first-apply downgrade needs both a missing manifest and a missing `.claude/test-count.txt`, so a manifest deleted on a mature project still shows FAILs. The seeded baseline script documents that check-dockerfile findings are read from stdout and stderr together. Tests cover the single fix line, exempt coverage configs, a drifted harness file, the first-apply guard, the N1c stderr probe and unrecordable dockerfile runs.
- Seeded vite-react `eslint.config.mjs` names `sonarjs/cognitive-complexity` once (same `15` limit, same files), so `gate-ratchet.sh` can read it and catch a raised limit; a test now fails when any seeded eslint config names the rule other than once.

---

## [8.0.0] — 2026-12-19

### Added
- Seeded `docs/CONSTITUTION.md` section 6 gains three agent working rules: honest completion (report only what was done and verified, show the command output for every passed check), acceptance criteria map to named tests (the final report lists criterion -> test name and names the uncovered ones), and stop after 3 failed fixes (list the hypotheses tried, then ask the user). Every stack gets them from the shared template.
- Changelog fragments: a PR now adds `changelog.d/<slug>.<category>.md` instead of editing `CHANGELOG.md`, so merges to main no longer conflict on the changelog. `scripts/changelog-assemble.sh <version> <date>` folds the fragments into a release section; `scripts/changelog-check.sh <base-ref>` and the `changelog-fragment.yml` workflow require one valid fragment per PR, keep `## [Unreleased]` empty and reject edits to `CHANGELOG.md`. The release PR (assemble, plus the version bump in `plugin.json` and `harness.json`) is the only exception, and the check replays the assemble to hold it to that. The entries that were under `## [Unreleased]` are now `changelog.d/legacy-NN-*` fragments.
- `harness-live.sh` prints a NOTE instead of a FAIL for a missing CI workflow file when `.claude/harness.json` records a top-level `"ci": "external"` (exactly that string). Any other value, a repeated key, a malformed file or a nested `"ci"` still fails, and a workflow file that exists is checked as before. Tests cover `.coveragerc` as the only fastapi coverage config.
- A tool-neutral guard core (`adapters/shared/core.mjs`, one probe table, plus a `cli.mjs` exit-code command for any other harness) and in-agent guard adapters for the Codex CLI (`adapters/codex/`) and the Pi coding agent (`adapters/pi/`): the bash guard, the protected-file guard, the inline-credential prompt guard and the Stop test gate. The OpenCode plugin is now a thin shim over the same core and must load from a clone; Codex and Pi are shims too, with no rule logic of their own. Not proven live: tested against mocked tool APIs only.
- Seeded comment gate for project source, built as new files and not registered anywhere yet: `skills/scaffold/shared/template/scripts/check-comments.sh` (readers `check-comments.mjs` for TypeScript and JavaScript, `check-comments.py` for Python). It judges only lines added or changed since the base ref (`--all` treats every line of the listed paths as new) and reports `file:line: comments/<rule>: problem. Fix: ...`. Rules: no trailing comment, no comment inside a function body or anywhere but the top of the file or directly above a declaration, at most 3 lines per block (one constant, `MAX_COMMENT_LINES`), no parenthetical aside, no comment wholly in brackets; over the limit, a project with `docs/adr/` or `docs/decisions/` is told to cite the ADR by number. Shebangs, licence headers and tool directives (`eslint-*`, `@ts-*`, `noqa`, `type: ignore`, `pragma`, `istanbul`/`c8`/`v8`) are never judged. Comments come from the project's own `typescript` package (parser plus compiler scanner) and Python `tokenize`/`ast`, so markers in strings, template literals, regex and JSX text are not comments; a missing `node`, `python3` or `typescript` exits 2 with the fix. The base ref is the argument, else `BASE_REF`, else the merge base with the default branch; in CI an environment `BASE_REF` is accepted only when it names the pipeline target branch variable, and the report states how the base was chosen. Generated and vendored paths are skipped from one list. `scripts/seeded-comments.test.sh` covers each rule with a failing fixture and a clean control in both languages, diff scope, the ADR message, the missing-runtime exits and the CI refusal; it needs a `typescript` package (`TC_TEST_TYPESCRIPT_DIR` or a global install).
- Seeded gate `check-contract.sh` (phase 1, not yet registered): generates the OpenAPI document offline for fastapi and nestjs and fails when it differs from the committed `openapi.json`, ignoring key order and whitespace. Fails on an empty, invalid, symlink or oversize contract, and on a generator and contract changed in one diff. Offline, no key.
- `templatecentral:add` `database`: connection pooling for every DB layer (SQLAlchemy, postgres.js with Drizzle, node-postgres with Kysely, PyMongo, Beanie, Mongoose). Templates read pool size, timeouts and lifetime from environment variables with safe defaults, and each guide has a sizing rule and a note on external poolers and serverless.
- Seeded dead-code gate (`deadcode`, `scripts/check-dead-code.sh`): knip on the Next.js, Vite + React and NestJS stacks and vulture on fastapi fail an unused file, export, dependency or Python function. Each stack ships only its own tool and a config that passes on the fresh scaffold (`knip.jsonc`, `[tool.vulture]`); it runs in lefthook pre-push and in all four CI templates, and an adopted project records its existing dead code in the gate baseline.
- Adopted projects with existing jscpd clones can pass the pre-push duplication gate: `gate-baseline.sh` records the clones per file as the eleventh gate, `duplication`, at adoption. New clones and a count above the recorded one still fail, and the count only goes down.
- Faster test runs with every check kept. `scripts/lint-skills.test.sh` runs its probes in a bounded pool (default the CPU count, `LINT_TEST_JOBS` a whole number from 1 to 256, anything else exits 2 before a temp dir exists; `1` is strictly serial, the parent-side checks included) with no batch barrier; each probe has its own process group, copy and result file, results print in the original probe order, and the output is identical to the serial run. A probe that crashes, is killed, leaves an empty or truncated result, or is missing counts as FAIL (a missing count is reported). The pool stops its probes' process groups itself at exit, interrupt and reap time, without `ps`, and keeps the work dir with a warning when a group cannot be confirmed gone. `scripts/lint-skills-pool.test.sh` proves each of those without reading a clock (FIFOs, not sleeps), the `LINT_TEST_JOBS` values, cleanup with `ps` present, absent and failing, and that each case fails when its guard is removed. The CI job `shell-lint` is split into parallel jobs so none runs near its timeout, with every step kept and run once; each job installs only the tools it needs, and a new `All checks` job requires every job and fails when a job id of the workflow (read by `scripts/workflow-job-ids.sh`, which fails on a job key it cannot read) is missing from its `needs`. Probes read `/dev/null` as stdin, so a probe that reads input cannot stop the pool on a terminal. `scripts/check-tests-wired.sh` fails when a `scripts/*.test.sh`, `scripts/test-*.sh` or `adapters/*/*.test.mjs` is not run by a workflow step that runs on pull requests: it parses the workflow YAML and counts a run block only when every line of it is a blank line or a plain `bash scripts/<name>` or `node adapters/<dir>/<name>` command (so a heredoc, quote, function, branch, loop, continuation, `exit`, `trap`, `set`, comment or list operator wires nothing), and not a step with `if:`, `shell`, `working-directory` or `continue-on-error`, a job or workflow with `defaults.run`, a step, job or workflow `env` holding a name off a closed list (BASH_ENV and the like), or a workflow whose `pull_request` trigger has `branches`, `branches-ignore`, `paths`, `paths-ignore` or a `types` list other than the one in use (so the validate workflow no longer path-filters its pull_request trigger and runs on every pull request); an unparsable workflow fails closed (`scripts/check-tests-wired.test.sh` plants each bypass beside a clean control); `check-sonar-parity.test.sh`, `defect-report.test.sh` and `migrate-baseline.test.sh` now run in CI, and `lint-skills.test.sh` runs with the default pool.
- Seeded `importlinter` gate for fastapi: `scripts/check-import-layers.sh` runs `lint-imports` against the layer contract in `[tool.importlinter]` and fails on a broken contract, a missing contract, a missing tool or a run that kept no contract. It is registered in `gates.txt`, `ci-gates.sh`, lefthook pre-push, both CI hosts and `verify-harness.sh`. The gate ratchet refuses to drop or weaken `tool.importlinter` and refuses a new `.importlinter` or `setup.cfg` that could shadow it.
- Four keyless local gates for the seeded harness, as new files only (wiring to follow): `check-licences.sh` (every installed dependency must carry a licence in `.claude/allowed-licences.txt`, or a per-package exception in `.claude/licence-exceptions.txt`), `generate-sbom.sh` (CycloneDX SBOM from the lockfile, or from the installed Python environment through the shared `scripts/py-env.py`; nothing is downloaded), `check-change-size.sh` (line and file budget against the merge base; lockfiles listed in `.claude/change-size-exclude.txt` and files marked `linguist-generated` are excluded, binaries weigh one line per 4 KB) and `check-bundle-size.sh` (gzip budget from `.claude/bundle-budget.txt` for nextjs and vite-react). No account, key or hosted service. Each has a `scripts/seeded-*.test.sh` with a real scaffold run.
- Keyless gates wired into every scaffold: `licences`, `sbom`, `changesize` and `bundle` are rows in `.claude/gates.txt`, run from lefthook and both CI hosts (`bundle` reports a skip on stacks with no browser bundle; Python CI installs use a `.venv`); the four config files are copied by the manifest, frozen by `gate-ratchet.sh` (new `lines` and `bundle` kinds) and protected by protect-files; `verify-harness.sh` fails on an unregistered gate file (`GATE FILE UNREGISTERED`) or a CI gate with no `gates.txt` row (`GATE UNLISTED`); the five `seeded-*` tests run in the `keyless-gate-tests` CI job.
- The repo now fails when a seeded lefthook command has no `gates.txt` row, when a lefthook job ends in `|| true`, `|| :`, `|| exit 0` or `; true` (which makes it pass whatever the gate says), or when a gates.txt needle matches no lefthook command or CI file. `scripts/check-lefthook-gates.py` is probed by `scripts/check-lefthook-gates.test.sh` in CI, which also runs it on the repo. The `dockerfile` row's needle is proven against the real CI command; the seeded `prepare` script stays `lefthook install || true`.
- Deleted copy-verbatim fences have a supported record: `tests/golden/fences/deleted.d/<slice>.tsv` rows (file, heading, index, sha256) drop their snapshot row in `scripts/check-fences.py` (`BADDELETE` for a row that names no snapshot row, has another hash, repeats or is also in `moved.d`; `UNDELETED` when the fence is still in the markdown; malformed rows, symlinks and unreadable files are errors), `--snapshot` refuses while a row exists, and `scripts/check-fences-frozen.sh` fails a change under `deleted.d/` without the `fence-snapshot-change` label.
- Repository tests: the harness fixtures in `scripts/test-template-copy.sh` and `scripts/test-ci-templates.sh` commit before they verify, as a real scaffold does, and the `passWithNoTests` check tells a use of the option from a bare mention of the key name. `scripts/seeded-gates.test.sh` obtains gitleaks from the pinned, checksum-verified release in `ci-gates.sh` when it is not on `PATH`, and `scripts/day-one.test.sh` installs the ruff spec pinned in the seeded `requirements-dev.txt` when neither ruff nor uvx is present; in CI both still fail when the tool cannot be obtained. `verify-harness.sh` feeds its guarded-file and gate-text matches from here-strings, not pipes, so a large input can no longer make `grep -q` close the pipe early and turn a match into a false "gate missing" or a skipped guarded file under `pipefail`; the kit test uses inputs over 64 KB with the match on line one.
- Baseline mode for adopted projects: `harness-refresh.sh --apply --gate-baseline` (bare `--baseline` as last argument works too) records existing lint, type-check, workflow and Dockerfile findings in one sorted `.claude/gate-baseline.txt` (gate, file, line-independent fingerprint, count) and copies `scripts/gate-baseline.sh`; the file lists every gate that ran with its tool (format v2; switching a gate off or changing its tool fails), a gate then fails only on findings not in the file, moved code passes, a second copy fails, fixed entries are reported removable and `--prune` drops them, a missing or corrupt file fails, and `growth` reports any added entry or raised count in the gate-ratchet format; a dry run writes nothing; wiring into `ci-gates.sh` and the ratchet follows.
- Sonar way parity table for the seeded lint configs: `scripts/sonar-parity.tsv` maps each common Sonar rule (TypeScript and Python) to the local rule that catches it, with a status (`covered`, `partial`, `not-covered`) and a reason for the last two. `scripts/check-sonar-parity.sh` reads the three ESLint flat configs and the FastAPI ruff settings statically (no install, scanner, login, key or network) and fails closed. It proves every mapped rule is enabled at error level for ordinary source files in every stack of its language; a block it cannot prove covers all source files or only tests, a global ignore of a source folder, and any spread, call or reference that is not a known preset or constant all fail. A rule that needs type information cannot be `covered` unless every TS stack lints with types. ESLint blocks follow JavaScript object order (a `rules` key replaces an earlier spread's rules), type awareness is read from `parserOptions` for all source files only, and the last block that covers every source file wins. Ruff selectors resolve by linter prefix (`S` is bandit, never `SIM`), and `extend`, dotted keys, a sibling `ruff.toml` and `explicit-preview-rules` are read or raise; `..` paths are never test or tooling paths, and config-file ignores count only at the project root. `pyproject.toml` is read by one strict TOML-subset scanner (tables, dotted keys and headers, basic and literal strings, multi-line arrays, comments, booleans) that raises on duplicate keys, a table defined twice, multi-line strings, undecoded escapes and inline tables where a table is expected; `lint.preview` overrides the top-level `preview`, a ruff selector must be an exact linter or the `PL` group, only root-anchored `dist`/`build`/`out` ignores count as tooling, duplicate ESLint option keys follow last-wins, and a spread in `languageOptions` is reported once, naming the block. Ruff `select`/`ignore` specificity, per-file-ignores and preview-only rules are followed. Preset snapshots in `scripts/sonar-parity-presets/` each carry a `# pin:` line checked against `skills/scaffold/shared/versions.txt`; `scripts/regen-sonar-parity-presets.py` rebuilds them from installed packages. `sonar-rules.tsv` holds public Sonar metadata (type, title, Sonar way) the table is checked against; rows whose key is not in it say `unverified:`. `scripts/check-sonar-parity.test.sh` has a failing case and a clean control for each fail-open form. Not wired into CI yet; the check currently reports S108 and S905 (Next.js) and S4204 (NestJS), where a seeded config does not enable the mapped rule at error level.
- Known-defect report for projects built by older plugin versions: `skills/migrate/general/defect-report.sh [project-dir]` lists the older template patterns a project's source still carries (`file:line`, id, level, fix, current template path). It is read-only (never writes in the project, no login, key, token or network), has no version filter because a harness refresh rewrites the recorded version, and counts a check whose target file is absent as "not installed", never clean. One script per check in `skills/migrate/general/defects/`: `mongoose-client-promise-retry` (high), `redaction-tool-output` (high), `vite-auth-csrf` (high, cookie-mode backends), `mongoose-init-nextjs`, `mongoose-init-nestjs`, `argon2-dummy-hash-literal` and `sqlalchemy-tls-verify` (check level, verify first). Exit 0 for none or check-only, 1 for a high match, 2 when it cannot run. `skills/migrate/general/UPGRADE-NOTES.md` lists each pattern plus two review-by-hand items (NestJS roles guard, malformed JSON). The migrate skill and the standards drift check run it and change source only after the user confirms each fix. `scripts/defect-report.test.sh` flags each check's old fixture under `tests/fixtures/defects/` and keeps the current template file clean; not wired into CI yet.
- Day-one hardening of the seeded harness. A freshly scaffolded project now passes every offline seeded gate on all four stacks and both CI hosts, proved by the new `scripts/day-one.test.sh` (wired into `validate-skills.yml` with `scripts/seeded-gates.test.sh`). Needs no login, key, token or hosted service.
  - Honest coverage: a global 80% line gate runs locally on every stack with no excludes beyond test files, type declarations, the test setup and `src/components/ui/**`, the folder of vendor-generated shadcn primitives (hand-written code stays held to 80%; the Sonar exclusions match; widening the exclude fails the gate ratchet); the CI `diffcover` gate fails closed when source changed but diff-cover reports no lines; lowering a threshold or widening an exclude is caught by `protect-files` and the gate ratchet.
  - One seeded workaround detector, `scripts/check-workarounds.sh` (pre-push and CI `workarounds` gate): diff-scoped, no waiver, flags suppression markers, `.skip`/`.only`, `as any`, and a commit that removes test files while the source they cover remains.
  - Messages state the fix: `scripts/scan-secrets.sh` prints file, line and rule with the value redacted; the `deps` gate prints one success line; `gate-ratchet`, `verify-harness` and the hook blocks name the next step, each asserted by a test.
  - Fixes: FastAPI `ruff format` on `test_example.py`; ESLint ignores `coverage/`; `.gitignore` covers `coverage.xml` and vitest `blob/`; pre-commit runs eslint before prettier; `git checkout -b X && git commit` is blocked fail-closed; `check-docs.sh` fails on a missing root README; the scaffold steps branch before the first commit and commit the lockfile.
  - Day-one fix, gate ratchet: Sonar scope is ratcheted (`sonar-project.properties`: exclusion and ignore keys may only shrink, `sonar.inclusions` and `sonar.sources` only grow, deleting the file or adding a second copy fails, protect-files covers it); `vitest.workspace.*` is a ratchet kind; coverage `include` and `exclude` must be a bare array of string literals (quoted keys read, anything else is unreadable and fails closed); a repeated or quoted-duplicate threshold key fails closed; `package.json` scripts and the pytest and coverage options are ratcheted for flags that weaken coverage (`--coverage.*` threshold, exclude, include and `all` options, `--no-coverage`, `--passWithNoTests`, `--cov-fail-under`, `--no-cov`, `--cov-config`, `--config`), allowed only when the merge base had the same form; single-quoted TOML keys, spaced section headers and inline-table coverage settings no longer slip past.
  - Day-one fix, `scripts/check-workarounds.sh` is one tokenising detector: it reads comments and strings apart from code, so `qb.skip(10)`, `opts.skip.length`, `fit(model)` and markers inside strings are clean while `.skip`/`.only`/`fit`/`xit` in a test call and every suppression marker form are flagged; the eslint config exemption is root-only; diff headers are read only after a `---` line; removed tests are caught when renamed to `.disabled`, emptied, or moved out of the test globs. The diff-coverage gate leaves `src/components/ui/**` (read from the coverage config) and deleted files out and passes a change of comments and blank lines only. `seeded-gates.test.sh` fails closed in CI when gitleaks is missing.
  - Day-one fix, gate ratchet: gate scripts in `package.json` (test, lint, build, check, audit and similar names) may only change by a short known-safe list of words (`--reporter`, `--coverage.reporter`, `--outputFile`, `--silent`, `--color`, `--no-color`, listed in the `gate-ratchet.sh` header), so `--dir`, `--exclude`, `--changed` and `-t` are findings. In `[tool.pytest.ini_options]` any change to `addopts`, `testpaths`, `python_files`, `python_classes`, `python_functions`, `norecursedirs` or a new unknown key is a finding; only raising `--cov-fail-under` and new `markers` pass. The guarded set is now derived from the tree (every script and file named in `gates.txt`, lefthook, CI and the hooks, `.claude/hooks/`, `.claude/settings.json`, and every `protect-files.sh` pattern) and compared by content; `gate-ratchet.sh --list-guarded` prints it, `ci-gates.sh` and `protect-files.sh` follow the same list, and a test fails when a gate-read file is missing from it. `dep-audit-allow.txt` may only lose lines, `comment-hygiene-patterns.txt` may only gain lines at the end, and `tsconfig*.json` and `pyrightconfig.json` are compared on strictness keys (loosening fails, tightening passes). `check-workarounds.sh` joins `as` and `any` across a line break and scans `.claude/` and the root ESLint config for `@ts-ignore` and `@ts-nocheck`. With no base to compare against, `gate-ratchet.sh auto` prints a "DID NOT RUN" line outside CI and exits 2 in CI; `ci-gates.sh ratchet` and the local script fail when the merge base has `gates.txt` but no `gate-ratchet.sh`.
  - Day-one fix, gate ratchet: the words after `--reporter`, `--coverage.reporter` and `--outputFile` are skipped only when they are plain values, so `--reporter --changed` fails; every key under `test:` in a Vitest config is a finding unless it is on a short neutral list, so `changed`, `dir`, `testNamePattern`, `root`, `bail`, `projects` and `allowOnly` fail; a `conftest.py` at any depth fails on an added or changed `collect_ignore`, `collect_ignore_glob` or `pytest_*` hook or plugin list (fixtures and helpers stay free); the guarded set has one source, `gate-ratchet.sh --list-guarded`, which the ratchet, the `protect-files` hook and the CI waiver all read, with no hand lists left in `kind_of`, `ci-gates.sh` or the hook; `ci-gates.sh` fails when the list fails or is empty and `--list-guarded` fails on a bad ref; a new `pytest.ini`, `tox.ini`, `setup.cfg` or `.coveragerc` at any depth fails when the base `pyproject.toml` has pytest or coverage settings; `prepare`, `postinstall` and `install` scripts are guarded; a new script that passes `--config` (for example `test:integration`) and a new `sub/pyproject.toml` without `[tool.ruff]` no longer fail; the coverage value reader no longer uses a non-POSIX `\x27` escape.
  - Day-one fix, gate ratchet: the guarded set now comes from one scan that reads only gate-bearing sources (hooks, `.claude/*.sh`, `gates.txt`, `settings.json`, `scripts/`, workflows, pipelines, lefthook, husky, the `Makefile` and the gate and install scripts of `package.json`) and never project skill documents or any markdown, so a path named in a skill document no longer becomes a guard while a runner named only by `package.json`, the `Makefile` or `.husky` is guarded. Conftest files fail on any added or changed code that can hide tests (collection hooks, `autouse`, `pytestmark`, skip, xfail, `importorskip`, exit calls, `pytest_plugins` outside a neutral list), read apart from comments and docstrings, while marker-only `pytest_configure`, option-only `pytest_addoption`, neutral plugins, fixtures and helpers pass. `--list-guarded` prints an enforced column that `ci-gates.sh` and `verify-harness.sh` read, so no second list exists, the label waiver takes the whole path before the first colon, a scan that cannot read a tracked file exits 2, classification runs without a subshell per path (3,000 files in about a quarter of a CPU second instead of several), `protect-files.sh` resolves the repository top level when run from a subfolder, and the empty-coverage-value test also runs under mawk. The header of `gate-ratchet.sh` states what the ratchet guards and that test bodies belong to the coverage gate.
  - Day-one fix, gate ratchet: the guard scan writes every stage to a file and checks its status, so a base package.json that cannot be parsed or a grep that fails now exits 2 from the ratchet and from `--list-guarded` instead of shrinking the guarded set. The gitleaks config and the comment-hygiene patterns are enforced kinds, so the allow-gate-change label cannot clear a change to them. `ci-gates.sh` fails closed on a listing row with fewer than three fields and matches each enforced path whole before the colon and space, so a path holding a colon and a space is read correctly. Node hook-manager files are guarded content in the ratchet and in both `protect-files.sh` copies.
  - `user-prompt-guard` (both runtimes) keeps its injection-phrase scan exactly as before; only the two credential block messages changed, to say what was blocked and how to fix it.
- Supply-chain hardening, Dockerfiles and workflow checks: the seeded Dockerfiles now pass the `dockerfile` gate under real hadolint 2.15.1 (no `apt-get upgrade`, `useradd -l`, JSON-form `HEALTHCHECK`, merged `RUN` steps, uv pinned to 0.13.7), and `scripts/seeded-dockerfiles.test.sh` checks that in CI. The gate carries a fixed two-rule ignore list (`DL3008`, `DL3018`) that a project cannot grow; `DL3064` stays on, so a literal secret in `ARG` or `ENV` fails, and the seeded account-name variable is now `APP_USER`. `check-versions.sh` fails when any exact `name==X.Y.Z` pin in `skills/` (extras such as `name[extra]==X.Y.Z` included) differs from the exact (`==`) `pip` record in `versions.txt`; today that is uv. `check-workflows.sh` picks GitHub or Azure rules by content, checks composite actions, scans plain multi-line `run:` values and `github-script` steps whatever the key order; `check-env-example.sh` no longer warns about `test`, `docs` or `scripts`; the Dependabot cooldown accepts quoted values; `uv pip compile` runs with `--universal`.
- Supply-chain hardening, fetch rules and dependency checks: `curl` and `wget` ask instead of deny, with the fetch-and-run forms and secret reads still denied and `verify-harness.sh` checking `deny` and `ask` separately. FastAPI seeds `requirements.in` as the one file to edit, compiled with `uv pip compile --generate-hashes`, and every add, migrate and review skill points at it. `check-workflows.sh` flags `write-all` at any level, widens the injection check (inputs, ref names, actor, step outputs, `actions/github-script` scripts, Azure `inlineScript`), rejects a non-file argument and scopes the Azure `persistCredentials` exemption to a job that later pushes. `check-supply-chain.sh` enforces the cooldown floor, reads `False`, quoted keys and scp-style git hosts, rejects CRLF with a message and judges each install command; the ratchet tracks `.github/dependabot.yml`, `.npmrc` and `.hadolint.yaml`, and protect-files covers them plus `pnpm-workspace.yaml`. `check-dockerfile.sh` runs hadolint with an empty config, no `HADOLINT_*` variables and pragmas off, and handles `USER 00`, JSON-form `ADD`, `${ARG:-default}` and `RUN <<EOF` heredocs. `check-env-example.sh` reads destructuring, optional chaining and spaced `os.environ.get`, and reports what it scanned. `CI=false` is no longer CI, the CI hadolint download fails clearly off Linux x86_64, and the portal origin placeholder is neutral.
- Keyless supply-chain and container hardening in the seeded harness, on all four stacks and both CI hosts: `scripts/check-supply-chain.sh` (pnpm install scripts off behind `allowBuilds`, `minimumReleaseAge` 7 days with no exclude list, frozen installs, hashed `requirements.txt` with `pip --require-hashes`, lockfile registry hosts against the public default plus `.claude/registry-hosts.txt`, Dependabot `cooldown`), `scripts/check-workflows.sh` (SHA-pinned actions, least-privilege `permissions:`, no `pull_request_target`, no event data in `run:`, `persist-credentials: false`), `scripts/check-env-example.sh` (`.env.example` matches the variables the code reads) and `scripts/check-dockerfile.sh` (digest-pinned base images, non-root `USER`, no `ADD` from a URL, pinned hadolint that fails in CI when missing). Each is a `gates.txt` gate run through `ci-gates.sh` on GitHub and Azure, with lefthook entries where fast, origin-hash records, gate-ratchet coverage and protect-files twins. `.claude/settings.json` adds deny rules for fetch-and-run shell patterns (`eval`, bare `sh`/`bash`, `sh -s`/`bash -s`), asks before `curl` and `wget` so localhost smoke tests still work, and `verify-harness.sh` checks the deny list is still present. A missing gitleaks now warns on commit and fails in CI. `eslint-plugin-no-unsanitized` 4.1.5 runs as errors in the Next.js and Vite+React ESLint configs. Seeded Dockerfiles pin their base images by digest, and the fastapi freeze step writes a hashed `requirements.txt`. Tests: `scripts/supply-chain.test.sh` plus new cases in the harness-kit, CI-template and gate-ratchet suites.
- Gate ratchet, base resolution: the CI ratchet step resolves the base ref and the merge base first and fails with a fetch-depth hint when either is missing, instead of reading the head `ci-gates.sh`; it falls back to the head copy only on first adoption, and copies the base script to a `mktemp` file removed by a trap. Only a full-SHA action pin or a numeric Azure task version is exempt from the CI file comparison, so a move to a tag or branch is a finding. The `allow-gate-change` label never waives an unreadable config or a checker failure.
- Gate ratchet, files that enforce the gates: the `allow-gate-change` label no longer waives a change to the files that enforce the gates (CI files, lefthook, `ci-gates.sh`, `gates.txt`, `verify-harness.sh`, `gate-ratchet.sh`, `test-budget.sh`, the protect-files hooks), because a PR could grant itself the label. CI file comparison ignores a bumped action SHA or Azure task version only. The CI ratchet step runs the merge-base copy of `ci-gates.sh`. A first adoption PR (no `.claude/gates.txt` at the merge base) exits 0, and a config family the base lacks is neither compared nor treated as a shadow. Unknown keys in `.jscpd.json`, `.gitleaks.toml`, the ruff and coverage tables and the vitest `coverage` object fail closed, and a removed eslint config-array entry or spread is a finding. `docs/harness.md` names branch protection (required check, owner review) as the binding layer and notes that nested configs need the label.
- Gate ratchet hardening: CI and `gate-ratchet.sh` run the merge-base copy of the checker (the head copy only on first adoption), so a PR cannot replace the script that judges it. Gate scripts and runners (`gate-ratchet.sh`, `ci-gates.sh`, `verify-harness.sh`, `test-budget.sh`, lefthook, the CI files, `gates.txt`) are ratcheted by content. Lint rules compare per config block, and a global `off` that only a test override had is a finding. New config files that compete with a ratcheted one and renames of known configs fail. Added ruff per-file-ignores forms, dotted ruff keys, gitleaks `disabledRules`, jscpd `minTokens`, `minLines`, `path`, `gitignore` and `skipLocal`, vitest `coverage.include` and config-level `eslint-disable`. A threshold that is not a plain decimal literal, or a duplicate JSON key, fails as unreadable. The `allow-gate-change` bypass prints every finding and a waiver line. `ci-gates.sh list` fails on a missing or empty manifest.
- Gate ratchet for scaffolded projects: seeded offline `scripts/gate-ratchet.sh` compares tracked gate config with the merge base and fails a PR that weakens it (lower coverage threshold, higher complexity, duplication or test-ratio limit, a lint rule turned off or downgraded, a new ignore or exclude in lint, coverage, jscpd or gitleaks config, a gate removed from `.claude/gates.txt`). It prints file, old value and new value, and fails closed on a known config file it cannot parse. Runs as `ci-gates.sh ratchet` in the GitHub and Azure templates; a maintainer can bypass with the `allow-gate-change` label. Tested by `scripts/gate-ratchet.test.sh`, wired into `validate-skills.yml`.
- `templatecentral:migrate` harness refresh: `skills/migrate/general/harness-refresh.sh` brings a project that already carries a harness to the current templates. Dry run by default (one line per file: SAME, REPLACE, MODIFIED, ADD, GONE); `--apply` adds missing files, replaces only files whose hash equals the `origin_hash` in `.claude/harness.json` and that match their `.claude/.harness-base/` copy, writes `<path>.templatecentral-new` beside every other changed file, never deletes, refuses a dirty git tree without `--allow-dirty`, refreshes the records of what it wrote, runs `harness-live.sh`, and with `--baseline <dir>` runs the quality baseline before and after and compares. Exits 1 when a file needs the user. A project without both records gets its changed files as MODIFIED. `scripts/harness-refresh.test.sh` covers each class, the dry run, the refusals, paths with spaces and symlinks; it runs in CI. `--apply` checks every path it writes first and refuses with exit 2 on a symlink or an outside path, re-hashes each replaced file just before writing, never overwrites an existing `.templatecentral-new`, writes `harness.json` through a temp file and rename, and ends a partial run with a `PARTIAL:` line.
- Test budget for scaffolded projects: ADR-0001 "Test each behaviour once, at the lowest level that can prove it", seeded offline `scripts/test-budget.sh` (per project source lines, test lines, ratio, test-file count and likely duplicates; fails only on a ratio above `TEST_BUDGET_MAX_RATIO`, default 35 like `measure-outcomes.sh`; duplicates are report-only, file names with a newline and symlinks to files count as in `measure-outcomes.sh`, unreadable files give one stderr warning) and an on-demand `test-consolidate` project skill. `scripts/test-budget.test.sh` checks the script and that its counts match `measure-outcomes.sh` on all four stacks. Not wired into lefthook or CI yet.
- Docs model for scaffolded projects, built once in the shared layer: a root `README.md` (what the project is, how to run, test and build it), one `docs/architecture.md` codemap per stack (layers, dependency direction, a "Reuse" section), and a short `README.md` only at a package, service or feature-module boundary. `docs/adr/` is left alone and the wiki stays opt-in, generated from `docs/`.
- Seeded `scripts/check-docs.sh`: offline bash check that fails on a relative link or backticked repo path that does not exist, a `## Contents` heading, and a README that lists every file of its folder. It prints `file:line: message`, at most 20 lines, exits 1 on findings and exits 2 with one line naming the cause when it cannot run (no temp folder, unreadable file, missing tool, failed git call). It reads each Markdown file once, so 4,000 references take under a second. It treats CRLF files like LF, skips footnote definitions, prose labels, root-absolute site routes, blockquoted fences and indented code, and lets a backticked path without an extension match a file stem or folder. Lefthook runs it on staged Markdown at pre-commit and in full at pre-push; GitHub and Azure CI run it as a plain script step. The harness hashes it.
- `scripts/check-docs.test.sh`: clean scaffold per stack and CI host, one planted fault per rule, ignored content, paths with spaces, the output cap, the internal-failure exit, a 4,000-reference time bound, URL schemes in any case, fence lengths, double-backtick spans, percent-decoding, listings as plain text, bold or table rows, the skipped folders, and the lefthook and CI wiring.
- The AGENTS.md tail carries one line telling the agent to fix a stale README or doc in the same change, without asking.
- `skills/scaffold/shared/versions.txt` as the one place a seeded or named version lives, with `scripts/check-versions.sh` (and a planted-drift test, both run in CI) failing when a template file, CI template, seeded script, skill fence or repo workflow disagrees, or when skill prose states a version for a listed package.
- Security guidance, prose only, no scaffold output change:
  - A "Cryptography and keys" validation rule and an upload malware-scan note.
  - AI security lines on provider data terms, safe model weight formats, upload safeguards, evaluation sets and an "output can be wrong" notice.
  - Review checklist items for cryptography and keys, log retention and upload scanning.
  - FastAPI and Next.js logging notes on shipping logs to a separate system with retention and tamper protection.
  - Harness-kit notes on repository settings (peer review, signed commits, protected default branch) and optional scanners and artefact signing a project may add to its own CI.
- `scripts/measure-seeded-load.sh` scaffolds each stack, prints a bytes and tokens table, and fails when a stack exceeds its budget, a sentence of eight or more words appears in two always-loaded files, or a hook fixture exceeds its output cap. Its own tests and a CI step run in `validate-skills.yml`.
- `scripts/regen-golden.sh`: regenerates `tests/golden/*.sha256` from the hashes `check-golden.sh --emit-hashes` computes (one hashing path for both), keeps each file's header comments, prints what would change by default and writes with `--write`; the fence snapshots are touched only with `--fences`, and `--write` changes nothing unless every step succeeded. Tested by `scripts/regen-golden.test.sh` on a scratch copy of the repo.
- Test speed levers for scaffolded projects, same tests and same gates: vitest `pool: 'threads'` (NestJS, Next.js, Vite + React), `tsc --noEmit --incremental` in `pnpm typecheck` and the lefthook step, `eslint --cache` in `pnpm lint` on Next.js and Vite + React only (NestJS lint, `pnpm check` and lefthook eslint stay uncached because NestJS uses type-aware rules; CI is uncached), CI test shards on GitHub and Azure (a plan job derives the count as `min(4, test files vitest resolves)`, since vitest refuses more shards than files, and fails on no test files) with a merge step that fails unless the merged test count equals a collection-only count of the unsharded suite, no test failed and the merged report says success, `.eslintcache` in the Vite + React `.dockerignore`, and a "Test speed" section in the seeded `docs/harness.md` with the acceptance rule for future speed changes and the rejected levers.
- `scripts/test-harness-kit.sh` runs as four parallel groups of sections (about half the wall time) and fails when the groups' sections do not match the sections in the file; `TKIT_SERIAL=1` runs one process.
- Seeded gate manifest `.claude/gates.txt` (one gate per line: name, lefthook marker, CI marker) is the authority for required gates. `ci-gates.sh` runs only listed gates and has a `list` case; `verify-harness.sh` fails with `GATE MISSING` when lefthook, the GitHub workflow or the Azure files omit a listed gate. The manifest is hash-guarded and protected by `protect-files.sh`; `scripts/test-ci-templates.sh` and `scripts/test-harness-kit.sh` drop each gate from each runner and expect a failure.
- Day-one fix, CI pipefail and workaround markers: the seeded GitHub `diff-cover | tee` steps start with `set -euo pipefail` so a failing gate no longer exits 0, and `scripts/test-ci-templates.sh` fails any seeded GitHub `run:` that pipes without pipefail; `check-workarounds.sh` matches markers case-insensitively with any run of spaces or tabs, covers `.mts`, `.cts` and `.pyi`, and flags `nosec`, `pylint: disable`, `pyright: ignore`, `pytest.skip(`, `pytest.xfail(`, `skipIf`, `.todo(`, `fit(`, `fdescribe(`, `<any>` casts, `@ts-nocheck`, `v8 ignore` and `c8 ignore`, each with a failing case and lookalike controls; `block-no-verify.sh` sees through quotes inside a path (`.e""nv`) and reads of a secret through `git show <rev>:<path>` and `git cat-file`, and states that variable indirection and command substitution stay open. `scripts/day-one.test.sh` now also checks the coverage floor, the coverage and shard-output ignores and, for FastAPI, `ruff format --check` and `ruff check` on the seeded `src` and `test`.
- Seeded rule text for writing checks: `docs/CONSTITUTION.md` section 7 and one line in the `AGENTS.md` tail say to allow-list, fail closed, test every fix and treat an over-blocking check as a defect; `.claude/review-checklist.txt` gains six matching `check-*` review lines. Scaffold and migrate both deliver them.
- Seeded eslint configs enforce PascalCase types and classes and camelCase, PascalCase or UPPER_CASE variables and functions (`@typescript-eslint/naming-convention`), named exports only in Next.js and Vite + React application code (`no-restricted-exports`), plus `no-empty` and `@typescript-eslint/no-unused-expressions`; the FastAPI ruff `select` adds `N` (pep8-naming). The code-standards guides drop the rows lint now enforces.
- `lint-skills.sh` fails a seeded doc (`docs/*.md` of the shared late tree and of each stack) that names a backticked path ending in `/` or a file extension which a stack does not seed, the same rule `scripts/check-docs.sh` applies in a scaffolded project. Documented in `skills/CONVENTIONS.md`; the prettier check in `scripts/agents-trim.test.sh` now prints a SKIP line with its reason when it cannot run.
  The rule now runs the seeded `scripts/check-docs.sh --raw` itself against each stack's assembled tree, so it agrees with it on relative and `../` paths, fences, indented code, comments, multi-backtick spans, ellipsis forms, soft spans and docs at any depth. Known gap: a file a generator creates after the scaffold needs an entry in the rule's `RUNTIME_FILES` list.
- `scripts/merge-main.sh` merges `origin/main` into the current branch, takes main's side of the generated golden hash files and the seeded-facts table, regenerates both and commits. It stops and lists any other conflicted file.
- Merge-queue proof script `scripts/merge-ready.sh`: prints READY only when the latest green CI runs tested the PR head merged onto the current main tip, so a clean PR needs no merge-main round.
- Test for the Mongoose connect retry in the Next.js add-database leaf (`template/test/integrations/database/mongoose-client.test.ts`), and `deleted.d` probes in `scripts/check-fences.test.sh` (duplicate in one file, row for a missing file, wrong index of the right file).
- The `mutation` and `contract` gates are registered in the seeded harness: `gates.txt`, `ci-gates.sh`, lefthook pre-push, both CI hosts, `verify-harness.sh`, the manifests and `docs/harness.md`. The scaffold now writes `openapi.json` for fastapi and nestjs so the contract gate has a committed document to compare. Stryker 10.1.1 and mutmut 3.8.1 are pinned in `versions.txt` and in the mutation-testing skill.
- Seeded gate `check-mutation-diff.sh` (phase 1, not yet registered): runs StrykerJS or mutmut only on the source files a change touches, and fails on a surviving mutant, a lowered threshold, a new exclude, or a run the CPU cap ends. Offline, no key.
- Seeded offline OpenAPI export entry points `scripts/export-openapi.py` (fastapi) and `scripts/export-openapi.mjs` (nestjs), the generators `check-contract.sh` runs: they build the document from the app object, with no server and no network. The nestjs `swagger.setup.ts` now exports `buildOpenApiDocument`, which `setupSwagger` and the script share.
- Process rule checks `scripts/process-rule-checks.sh`: a size warning above 400 changed lines, the threat model, allow-list design and probe list sections in the description of a PR that touches a gate path (headings in code fences, filler without letters or digits and repeated headings are refused), and a job-level `timeout-minutes` on every workflow job that is never raised (a job that calls a local reusable workflow takes no limit; a workflow with an unreadable shape, such as an odd job indent or a carriage return, is refused).
- The seeded fastapi project now enforces the Sonar way for Python: `scripts/check-py-sonar.sh` fails a function over cognitive complexity 15 (complexipy, python:S3776) and a string literal of 5 or more characters used 3 or more times in one file (`scripts/check-dup-literals.py`, python:S1192). Ruff also selects FIX001, FIX002, BLE, ASYNC and A, and jscpd uses 10 lines, 100 tokens and skips test code like Sonar. The check runs pre-push; CI wiring follows.
- `scripts/preflight.sh`: one command that runs the fast static checks a head must pass before it is pushed, one `ok` or `FAIL` line per check, with `--changed` to list affected gates and `--body` to check a PR description. Local convenience only; CI stays the authority.
- Local changed-gates runner: `scripts/run-gates.sh --changed` maps the paths changed since the merge base (committed, staged, unstaged, untracked; NUL-safe) to the `bash scripts/…` and `node adapters/…` gates of every `pull_request` workflow through the data file `scripts/run-gates.map`, runs only those, and prints CPU seconds per gate; `--all`, `--list` and `--check` (the map against the workflows and the gate sources) are the other modes. When unsure it selects every gate: an unmapped path, any `skills/` change, and a change to the runner, the map or `.github/`. A run line it cannot read exactly (`python3 scripts/…`, `bash ./scripts/…`, a `cd scripts`) stops the run with exit 2 until the command is mapped or given an `@skip` row. `--check` audits the map: a gate script that names a mapped path must be selected by that path's row, or carry a reviewed `@noread` row. Each gate has a time limit (`RUN_GATES_TIMEOUT`, default 3600 s) and its process group is stopped on a timeout, a signal or an interrupt; a signal-killed gate is a FAIL; a pass that printed `SKIP:` lines is `PASS-WITH-SKIPS`; `GIT_*` repository variables are dropped; a scratch dir inside the repo is not a change. Tested by `scripts/run-gates.test.sh`, wired in the `shell-lint` job. A workflow is read whole (`jobs:` before `on:`), a multi-line `run:` scalar is read line by line, a local `uses: ./` stops the run unless an `@skip` row names it, and a rename that matches a map row is named in the output.
- `scripts/remove-harness.sh`, seeded: removes only manifest-listed files that sit in a fixed allow list of seeded harness locations and whose content still equals the seeded hash; everything else (source, lockfiles, `.env`, `.gitignore`, `AGENTS.md`, any user file a manifest line names) is kept with a reason, as is any path with a symbolic link in any segment, `.git/`, absolute or `..` paths and entries holding a tab or newline (a manifest with any control character in a path or hash is refused whole). Dry run by default, `--apply` removes, `--force <path>` removes one locally modified allow-listed file. A second run after a full removal exits 0 with "already removed". When every file reads as modified it says the manifest hashes may be provisional. Restores nothing and lists the manual steps left. Tests: `scripts/seeded-remove-harness.test.sh`.
- Seeded projects now ship `.claude/hooks/block-env-access.sh`, a Bash `PreToolUse` guard that refuses a shell command naming a secret env file (`.env`, `.env.<name>`, `.envrc`) as a read argument or write target, even when the file does not exist yet, so `cp .env.example .env` is refused and the user creates `.env` themself; `.env.example`, `.env.sample`, `.env.template` and `.env.default[s]` stay allowed. Seeded `settings.json` also denies `Edit` and `Write` on the secret `.env` variants. The docs now call the secret-file protection a best-effort tripwire (not a sandbox): variable or glob indirection, eval, interpreters, tools that load `.env` themselves and symlinks are not caught. `scripts/block-env-access.test.sh` probes both stacks.
- Seeded `scripts/check-head-match.sh <verified-sha> [remote] [branch]`: passes only when local HEAD, the verified sha and the remote branch head are one commit (git only, any host, fails closed on a short sha, an unreachable remote or a missing branch), plus a seeded AGENTS.md line to merge only the verified and reviewed commit and to use the host's head-matched merge option.
- Seeded keyless local checks: an import-boundary allow-list that enforces `docs/architecture.md` (ESLint `no-restricted-imports` and `no-restricted-syntax` in nextjs, vite-react and nestjs; `import-linter` 2.17 plus ruff `TID251` and `TID252` in fastapi), the `eslint-plugin-jsx-a11y` 6.10.2 recommended set at error level in nextjs and vite-react, and stricter `tsconfig.json` flags (`noUncheckedIndexedAccess` and `noImplicitOverride` in all three TypeScript stacks, plus `noPropertyAccessFromIndexSignature` in nestjs). `scripts/seeded-boundaries.test.sh` scaffolds each stack and proves every probe fails, passes once its rule is reverted, and is refused by the gate ratchet or workaround detector when weakened.
- Seeded smoke check for every stack: `scripts/smoke.sh` (the `smoke` gate in `.claude/ci-gates.sh`, listed in `.claude/gates.txt`) builds the app, starts it on a local port and fails unless its health route (the root page for vite-react) answers 2xx within `SMOKE_TIMEOUT` seconds (default 60). It needs no database, key or service, stops the app on every exit and is a CI step after the build in the GitHub and Azure pipelines of all four stacks. Test: `scripts/seeded-smoke.test.sh`.
- Skill pass S1 (scaffold kit): `TC_PART=finish` in `tc-copy.sh` refuses while a seeded doc holds a placeholder, re-hashes every `harness.json` entry, mirrors the base snapshot and runs `verify-harness.sh` only once the project itself has a commit (a commit in a parent repository does not count; otherwise it prints that the verifier was not run), stops on a manifest it cannot rewrite in full (no listed file present, an entry in another shape, a path that is absolute or holds `..`), replacing the hand-run placeholder grep and the two re-hash fences; the two harness-kit variant files shrink to a pointer at their template trees, the kit docs lose rules the scripts and lint already enforce, the adoWiki read/write functions are gone (`TC_PART=manifest` writes the field), and the plugin install choice now defaults to no (audit change 15: it touches user-scoped configuration). `documentation-kit.md`, `harness-kit-enforcement.md` and `harness-kit-finalize.md` fall under the 120-line cap, so their budget rows are dropped. Tested by the `part_finish` cases in `scripts/test-template-copy.sh`.
- Skill pass S2 (scaffold stack guides): each of the four `skills/scaffold/<stack>/source-files.md` keeps only the stack delta and falls to 111-120 lines, within the 120-line cap, so the four budget rows are dropped. The shared copy, rename and placeholder-grep sequence lives once in the kit and `tc-copy.sh`; Steps 6c and 6d (project skill notes, "seed additional project skills"), the trailing `## Rules` blocks (each bullet restated a step, a seeded rule, a `.gitignore` entry or a `tc-copy.sh` refusal) and the per-stack example-removal lists (held by `skills/cleanup/remove-example/<stack>.manifest`) are removed; the stale "base snapshot (E2)" wording now says kit Steps E through H. The "extra project skills" choice is dropped from `skills/scaffold/shared/user-choices.md` because nothing acts on it; the seeded `/skill-audit` skill authors project skills on demand. No script part was added: every mechanical copy is already a `tc-copy.sh` part. No seeded file changed.
- Two skill procedures are scripts: `skills/review/review/review-scope.sh` prints the review scope (files committed since the baseline commit plus the session files) and records `.claude/review-baseline.md` only with `--record-baseline`, and `skills/cleanup/remove-example/remove-example.sh` removes the scaffold example from a project per stack manifest (dry run by default, `--apply` writes, a modified example file is kept unless named with `--force <path>`); both fail closed before any write and have tests (`scripts/review-scope.test.sh`, `scripts/remove-example.test.sh`, `scripts/remove-example-edge.test.sh`). `remove-example.sh` rolls back on INT, TERM or HUP (exit 130, 143, 129; `ROLLBACK INCOMPLETE` and a kept temp directory if the rollback fails), moves each file aside and compares it with the copy taken during the checks before it deletes or replaces it (forced files too, so a change made after the checks is never lost), rejects duplicate or nested delete rows, reads the stack from line 1 of `AGENTS.md`, and writes BLOCK and NOTE lines to stderr; `review-scope.sh` ignores `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE`, accepts the `<project>/` prefix form only for an absolute project path, `--record-baseline` takes `--at <sha>`, and the committed baseline file is left out of its own scope.
- Per-file line budget for `skills/**/*.md`: `check_file_line_budget` in `scripts/lint-skills.sh` caps each file by class (utility router 12, stack router 40, scaffold kit and standards stack files 120, every add/migrate file 150 with 50 prose lines outside fences, patterns.md and comments.md 60, other 150). A file over its cap passes only through its own exact-path row in `tests/golden/line-budget.txt`; a missing, empty, malformed, duplicate or stale row fails. `scripts/check-line-budget-frozen.sh BASE_REF` fails a PR that raises a row or adds any row (the initial capture is the only way rows are born; no waiver). Any symlink outside a template root (a real `template` or `template-*` directory beside a `template.manifest`), a hidden directory, a name not in lowercase `*.md` or not `SKILL.md`, a carriage-return byte, an unclosed or over-7-line frontmatter and a `SKILL.md` outside the registered set (depth 1 with `name:` in a closed frontmatter, the one predicate the description check, the body check and this check share; capped at 12) also fail. `skills/CONVENTIONS.md` is cut from 354 to 148 lines (checks the lint enforces are named, not restated; section numbers unchanged).
- Every scaffolded stack gets a test-count guard, `scripts/check-test-count.sh`. The `testcount` CI gate fails when the runner reports fewer tests run than `min_tests` in `.claude/test-count.txt`, so deleting, skipping or no longer collecting tests (a pytest function no longer named `test_*`, a test file renamed out of the test pattern) no longer turns a suite green. A local run raises the number; lowering it is an edit of that file in the commit that removes the test. It fails closed on an unknown stack, a missing or malformed baseline, a missing report or a count of 0.
- Seeded `check-duplicate-tests.sh` now also refuses, on the three TypeScript stacks, a Vitest/Jest-style test with a body and no assertion (`expect`, `assert`, `should`, `expect.assertions`, snapshot matchers, a same-file helper that asserts, or an `expect*`/`assert*` named helper); `it.todo` is skipped. Same `duptests` gate, lefthook, CI step and gate baseline as the Python rule.
- Seeded eslint configs of nextjs, nestjs and vite-react set `vitest/expect-expect` to error (`@vitest/eslint-plugin`, pinned exact), so a TypeScript test with no assertion fails lint; `scripts/expect-expect.real.test.sh` proves it per stack.

### Changed
- Adopt doc names the python 3.11 `tomllib` requirement of the fastapi complexity-rule edit and its manual fallback; `adopt-parity.test.sh` states what it checks, marks its eslint/tsc run as simulated and asserts step 7a precedes step 11.
- Adopting a project now seeds the rule set a fresh scaffold gets, behind the gate baseline. TypeScript stacks: the strict compiler flags, `layers.config.mjs`, the naming and comment lint rules, and the a11y rules on nextjs and vite-react only. fastapi: the full ruff rule set and strict pyright. Existing findings are recorded, so only new violations fail. The contract step now says to add `scripts/export-openapi.*` and `openapi.json` together, so `check-contract.sh` no longer fails an adopted project that has one without the other.
- `scripts/seeded-adopt.test.sh` splits into named units: `--list` names them, `--shard K/N` runs one share of them and `--unit NAME` runs one; a bad shard spec, an unknown unit or an empty selection exits 2, and with no argument it runs every unit and checks that each listed unit ran. A new `seq-shards` unit proves the shards partition the units exactly and that a bad spec exits 2, with revert probes for a double-booked and a dropped unit. CI runs the adopt test as ten sharded jobs with the same 10-minute limit, instead of inside the day-one and CI templates job.
- Adopt test shard weights are all CPU seconds (user+sys), so the CI shards balance on one unit.
- Seeded `AGENTS.md` is leaner: the `## Skills` lists are gone, and the managed tail (`## AI Harness`, `## Skills Security`, `## Git Workflow`) is now a two-line pointer to `docs/harness.md` and `docs/CONSTITUTION.md` plus the unchanged `## Security` rules. The skill-vetting and git-workflow detail lives in `docs/harness.md`. New `skills/migrate/general/agents-trim.sh` (step 3b of the harness refresh, and Step 4f-3 of an upgrade) brings an existing project to the same shape: it removes the `## Skills` section only when it is exactly what a past release seeded, refreshes the managed tail, and re-records only the `AGENTS.md` hash in `.claude/harness.json`. A project-edited section stays with a NOTE. The seeded-load budget for `AGENTS.md` drops from 3,100 to 2,500 bytes.
- Azure gate pipeline: the NestJS build step now runs before the comment-shape gate, so the contract step's tc-only markers are no longer a two-line comment run.
- The seeded `block-no-verify.sh` hook runs about 40% less CPU per call: it matches in bash instead of forking `grep` and skips `awk` for text without a heredoc or line join. Probes now cover every wrapper name in its list.
- Seeded projects hold a branch coverage floor of 80 next to the line floor, as SonarQube scores new code on lines and conditions: `coverage.thresholds.branches` in the vitest and vite configs, `branch = true` in the FastAPI `pyproject.toml` (so `fail_under` is the combined line and branch percentage). The gate ratchet refuses to lower or remove the branch floor or turn branch coverage off; the CI shard runs zero the branch threshold like the line one. `diff-cover` stays line-only.
- `scripts/changelog-check.sh`: a normal PR may now also edit or delete existing fragments under `changelog.d/` (each must be a valid regular-file fragment), and a maintenance PR that touches only `changelog.d/` may edit or delete fragments with none added. The output lists every edited and deleted fragment.
- CI: the `AGENTS.md trim tests` step moves out of the `quick-checks` job into its own `agents-trim-tests` job that runs in parallel, so `quick-checks` fits its 10-minute limit again. No test changed, no limit raised.
- CI skips the heavy test jobs on a pull request that changes only plain docs (`README.md`, `CHANGELOG.md`, `FUTURE.md`, `CONTRIBUTING.md`, `docs/**/*.md`, `changelog.d/*.md`), through a new `changes` job and `scripts/ci-docs-only.sh`; every other change, every push to main and any doubt runs the full set.
- `validate-skills.yml` runs 25 jobs per pull request, `all-checks` included, instead of 31. `small-gates` folds five short jobs (`ratchet-gate-tests`, `lint-negative-pool-tests`, `seeded-gate-wiring-tests`, `seeded-src-tests-lint-tests`, `token-count`), `frozen-gates` folds the two pull-request-only allowance jobs and `seeded-gate-ci-tests` folds `seeded-adopt-tests`. Each old job's command and name is kept as a step. The harness refresh shards are rebalanced, the PyYAML and zsh installs skip `apt-get update` when the tool is already present, and three jobs use a shallow checkout. No check is removed and no limit is raised.
- `validate-skills.yml` starts the longest CI jobs first and folds twelve short jobs (`validate`, `lint-patterns`, `plugin-validate`, `workflow-lint`, `opencode-adapter-tests`, `sonar-parity-tests`, `defect-report-tests`, `assert-lib-tests`, `migrate-baseline-tests`, `adopt-docs-baseline-tests`, `adopt-parity-tests`, `seeded-boundaries-fastapi`) into one job, `quick-checks`, with one step per old job. Every command and step name is kept, no limit is raised, and `all-checks` needs the new job.
- Repo tests that run `pnpm install` on a fresh seeded scaffold now wait out a release-age publish race: a shared `scripts/pnpm-install-retry.sh` retries the install up to 3 more times, 75 s apart, only when pnpm reports `ERR_PNPM_NO_MATURE_MATCHING_VERSION` (a parent package mature, its exact-pinned child a few minutes short of the 7-day `minimumReleaseAge`). Any other install failure returns at once. The release-age guard is unchanged.
- The plugin's own CI runs once per pull request head: `Validate Skills` and `Dist Build` limit their `push` trigger to `main`, so a branch with an open pull request is no longer checked a second time by `push`. A new check, `scripts/check-workflow-push-branches.sh`, fails when any workflow has a `push` trigger without a plain `branches` list; its test is run in CI.
- The CI job "Harness refresh tests" now runs as two parallel jobs (`harness-refresh-tests-1` and `harness-refresh-tests-2`), so neither comes near the 10-minute job timeout. `scripts/harness-refresh.test.sh` takes `--shard 1/2` or `--shard 2/2` (no flag runs every case), and `--check-shards` and `--check-shards-selftest` prove that every case group runs in exactly one shard.
- The CI job "Harness refresh tests" now runs as three parallel jobs (`harness-refresh-tests-1`, `harness-refresh-tests-2` and `harness-refresh-tests-3`) with similar run times, because the two-job split still came close to the 10-minute job timeout on a slow runner. `scripts/harness-refresh.test.sh` takes `--shard 1/3`, `--shard 2/3` or `--shard 3/3` in place of `--shard 1/2` and `--shard 2/2`.
- The seeded comment gate is now a plain line scan. `check-comments.mjs` no longer needs the `typescript` package and `check-comments.licences.txt` is removed: a licence header is recognised by its first line. The gate still fails trailing, misplaced, over-long, aside, bracketed and reason-less directive comments; limits it does not cover are listed in the `check-comments.sh` header. The post-edit comment hooks follow the same rules.
- The seeded comment gate now allows a comment only in the top-of-file block or directly above a top-level declaration (function, class, interface, type, enum, namespace, exported const, let or var, export default; in Python a top-level def, async def or class and their decorators), plus the docstrings of those. Comments inside class bodies, objects, arrays, calls, parameter lists and function bodies are refused, and the seeded template sources were cleaned to match.
- `CONTRIBUTING.md` gains "Process rules" (splitting work, gate work, tests, review, CI and timing, release and proofs) and a "Candidates for enforcement" table; `AGENTS.md` points to it.
- Dependency vulnerability audit is documented as a CI-only limit in the seeded `docs/harness.md` and the repo README: it needs network access and checks advisories, not code quality, so it does not run in local hooks or pre-push.
- The seeded `docs/harness.md` pre-push paragraph now says which files get the narrow test run: test files, plus source files in the `src` folder on TypeScript only. Python gets it only when the push changes nothing but test files in the test folders. It had lost the folder qualifier.
- The seeded task-management section and the scaffold kit no longer recommend or install the superpowers and caveman plugins; task management points at the built-in plan-first protocol.
- Breaking for deployed apps that set the old name: the frame-protection variable is now `EMBED_PARENT_ORIGIN` in all four stacks (the earlier name carried another project's name), and the migrate recipe is `skills/migrate/frame-ancestors.md`. An app on 6.2.0 or later that still sets the old variable falls back to `frame-ancestors 'none'`; rename it in deploy config and `.env.example` (see UPGRADE-NOTES). The FastAPI migrate check command now lints `test/` too; one over-long comment in `scripts/check-tests-wired.sh` is wrapped.
- The exclusion-reason gate is one POSIX sh script (`scripts/check-exclude-reasons.sh`, sh and awk only; no node, python or helper files). It checks one standard: every exclude entry and every inline lint, type-check or coverage ignore carries a `reason:` with text, and no reason excuses a whole-source-root or whole-file-type exclude. The word-count, placeholder, path-segment and entry-naming rules, the `.awk`, `.py`, `.mjs` and `check-exclude-rules.sh` helpers, and the migrate exclusion audit's extra checks (release-age exclude, coverage threshold, command-line excludes, missing coverage config) are removed; the audit now lists the gate's findings.
- Gate baseline simplified to one rule: `.claude/gate-baseline.txt` (now format v3) records the finding count per gate and file at adoption, and a gate fails only when a file holds more findings than recorded. Fixing findings lowers the count (`gate-baseline.sh run prune`); raising it takes the documented `gate-baseline.sh run rebaseline <gate>` command. Fingerprints, swap detection, the closed wrapper command list and the forged-output checks are gone; their limits are listed as "Will not catch" lines in the script header.
- Seeded gate scripts share one helper file, `scripts/lib.sh`, instead of each carrying its own copy of `in_ci`, `full_ref`, the base-ref resolver, first-push detection and the Python venv helpers. A gate that cannot read `lib.sh` now fails closed. `in_ci` counts `CI=no` (and any other non-empty `CI` value except `false` or `0`) as CI, which is stricter than the old per-script copies.
- The golden hashes are stored one file per seeded output path under `tests/golden/files/` (one `<combo> <sha256>` line per combo) instead of eight per-combo files, so two PRs that change different seeded files no longer conflict. `check-golden.sh` fails closed on a malformed store file; `regen-golden.sh --write` writes only the files whose content changed and deletes orphaned ones.
- `scripts/export-openapi.py`, `scripts/export-openapi.mjs` and the two audit skills (`skill-audit`, `test-consolidate`) are now on the gate ratchet's guarded list: a change to one is judged by the ratchet like a change to a gate script, so edit them in a reviewed commit.
- The seeded harness docs now state two known limits: deleting `lefthook.yml` disables every local pre-push job (CI refuses it with `DELETED vs base`), and pre-push on a large project test suite can take longer than the 2 minute budget while CI still runs the full suite.
- Hook output-cap check (`scripts/measure-seeded-load.sh`) now covers `user-prompt-guard` (300 chars, .cjs and .py) and a very long `block-no-verify` command (200 chars); `check-contract.sh` prints one line on a pass: the first-push note is gone.
- The seeded lefthook configs no longer run these pre-commit or pre-push commands; each check still runs, now at the stage shown:
  - `typecheck` (pre-commit): the pre-push `verify` command type-checks, and CI runs the same check.
  - `comment-hygiene` (pre-commit, warn-only): the CI `comments` gate fails the same change-narration comments, and the post-edit hook still warns while editing. `.claude/comment-hygiene-patterns.txt` stays.
  - `workflow-lint`, `dockerfile-lint` and `supply-chain` (pre-commit), and `licences`, `sbom` and `bundle-size` (pre-push): CI only, through `ci-gates.sh` on GitHub and Azure. `.claude/gates.txt` gives them no lefthook needle.
  - `scanner-present` (pre-commit) and `scripts/check-secret-scanner.sh` (deleted): `secret-scan` now warns with the install command when gitleaks is missing, and the commit goes through; the CI secret scan is the hard gate.
- Every seeded Claude Code hook now reads its stdin payload in chunks that each wait at most 5 s, so a hook started without a writer (a test, a manual run, a stuck parent) exits instead of hanging and leaking processes. The two PreToolUse guards, `block-no-verify.sh` and `protect-files.sh`, deny when the payload does not arrive in time; the redaction hook warns that there was nothing to redact; the other hooks exit quietly. A payload holding a raw NUL byte is refused by the guards, `protect-files.sh` also refuses a non-empty payload that does not parse, and the redaction hook decodes invalid UTF-8 instead of crashing. Valid payloads, including ones over 1 MiB or sent in slow chunks, behave as before. `scripts/test-template-copy.sh` probes held-open, closed, `/dev/null`, big and slow stdin for every hook on both stacks.
- Trimmed `scripts/check-workarounds.sh` and `scripts/set-coverage-floor.sh` to the standard. The workarounds gate scans only the lines a change adds against `origin/HEAD`, `origin/main` or `origin/master` (or the base CI passes) and fails closed with no base; it no longer lexes comments, reads the reflog or checks for forged remote refs. The coverage floor script measures, writes the floor and refuses to lower it, with a plainer placement search.
- `user-prompt-guard` (seeded `UserPromptSubmit` hook, both copies) no longer scans prompts for injection phrases; it blocks inline credentials only (LLM02), unchanged. The harness docs and tests describe only that check.
- Skill pass, utility skills: prose cut in the build, test, cleanup, review and standards (drift-check, full-stack-pairing) utility files where the model does it by default, a script already checks it or another file says it. Task management is now 13 lines; the test dedupe pass points at `scripts/test-budget.sh -v` and keeps its rule (wait for the user's confirmation before deleting tests, never lower a gate); the review Layer 1 principle list and its contradictory DRY advice are gone in favour of what lint, the comment hook and the secret scan already catch; "do not auto-fix, do not suggest fixes" is now "report findings; the caller decides what to fix"; stale Callers sections, duplicated marker checks and the stale-import grep step are removed. The update operation and the drift check keep "never break a pin or floor", the audit and the allow-list review, and the drift check's dependency and security steps merge into one (quality is now Step 6). No fence was deleted or moved.
- Skill pass, add leaves (auth, logging, error-handling, integration, pagination): the per-file "Copied verbatim … do not re-type it" lines are gone (the copy call and manifest already say it), the Rules blocks keep only non-obvious items, and the Next.js SSO provider table, the Vite dev-bypass restatement and the add router's marker line are shorter. Five copy-verbatim fences were deleted (auth nextjs step 13 x3, nestjs step 12, vite-react Architecture), recorded in `tests/golden/fences/deleted.d/s3.tsv`; none moved.
- Seeded `sonar-project.properties` keeps only the keys the repo checks read (scope and exclusions) and no longer tells users to register a project or run a scanner with a token.
- Guards: the CI-template guard pins the exact GitHub `on:` block and the Azure `trigger` and `pr` blocks (branch lists and extra keys such as `paths-ignore` fail), the dependabot guard rejects `open-pull-requests-limit`, `ignore:` and any other key beyond the weekly minor-and-patch group, and the harness kit drift check now covers the two `protect-files.sh` twins.
- Sonar notes: the code-standards pages no longer tell users to set `sonar.projectKey` or run a scanner (the harness never needs a key, token or server). A short "Sonar way profile notes" section, identical in the four code-standards pages and the seeded `docs/harness.md`, lists the verified default-profile quirks (S1774, S3358, S6480, S7728, backdated rules, manual hotspot review, the 20-line new-code exemption, the two built-in gates).
- Migrate prose: the pre-4.0 upgrade prompt and the Phase 4 summary describe the current harness and docs model, and Phase 4 classifies existing per-folder READMEs as boundary docs or file manifests and proposes removing only manifests, after the user confirms.
- FastAPI CI and the seeded dev requirements no longer use `pytest-xdist` / `-n auto`: it measured slower than serial at this suite size.
- The seeded README-in-every-folder rule and its touch-the-README gate are gone: the `readme-coupling` lefthook step, the `readme-freshness` CI job, the `ci-gates.sh readme` case, the `skip-readme-check` label and the `richReadme` opt-in. `scripts/check-docs.sh` is the only docs gate. The documentation kit no longer writes a README per folder, `## Contents` lists or `## Parent` links.
- Step G (`TC_PART=tail`) is idempotent: it wraps the AGENTS.md tail in `templatecentral-tail` BEGIN/END markers and replaces that block on a re-run instead of appending a second copy. Malformed markers, or an `## AI Harness` heading without markers, stop with an error.
- Step G's refusal message names the `## AI Harness` heading correctly, and Ctrl-C or SIGTERM during a replace now exits (status 130 / 143) after removing its temp files.
- The Step G replace keeps a symlinked `AGENTS.md` (the temp file goes beside the real target), matches BEGIN and END as whole lines outside code fences, and cleans its temp files on failure or interrupt.
- The AGENTS.md tail names both hook-manager bypass envs (`LEFTHOOK=0` / `HUSKY=0`) and points the Stop hook at the repo's own Stop gate; the per-repo cue comment is gone.
- The AGENTS.md tail that kit Step G appends (`## AI Harness`, `## Skills Security`, `## Git Workflow`, `## Skill capture`) shrinks from 5295 to 1996 bytes. It now keeps only the rules an agent obeys on every turn, including the hook-wiring rule. The rest moved in full into a new seeded `docs/harness.md` (`template-late/`, copied at Step C like `FUTURE.md`), which each section points to: hook-event descriptions (SessionStart, UserPromptSubmit, SubagentStop), git hooks, CI gates and bypass labels, the full CI/CD path list, and the protected-branch note moved to the doc in full. **Existing products:** re-sync copies `docs/harness.md` when absent and merges the new tail into `AGENTS.md`. `AGENTS.md` is hashed in `.claude/harness.json`, so after the re-sync the product recomputes its `origin_hash` and refreshes `.claude/.harness-base/AGENTS.md` (Phase 5 "After applying") and runs `bash .claude/verify-harness.sh`. The hashing scheme is unchanged; `docs/harness.md` is not hashed, like `FUTURE.md`.
- A scaffolded project loads at most about 1,000 tokens into every agent session (was about 2,300 to 2,700 for Next.js and Vite, about 1,900 for FastAPI and NestJS): `AGENTS.md` per stack drops from 2.6-3.3 KB to 1.4-1.6 KB, the shared tail from 2.0 KB to 0.7 KB, and `session-context.sh` prints nothing on startup, resume and clear (it printed the full CONSTITUTION, 3.6 KB, every time). On compact it prints three short lines and, on any source, one line when the checkout sits on a protected branch. The skill and file-layout tables and the long comment and Sonar prose are gone; file-scoped guidance moved to path-scoped `.claude/rules/<stack>.md`, which Claude Code loads when matching files are read or edited. The tail no longer points at the nonexistent `## Harness (project)` and branch-routes sections, and `## Skill capture` is folded into `## Skills Security`. **Existing products:** re-sync merges the new tail and copies the new rules file.
- Seeded hook output is capped: type-check, Stop and SubagentStop at 2,000 chars with the dropped line count named; comment-check at 10 findings of 160 chars plus an "N more" line; PreToolUse deny and ask messages at 200 chars. Exit codes and blocking are unchanged.
- Every seeded hook cap cuts bytes on a UTF-8 boundary with one awk `ucut` run under `LC_ALL=C`, so stderr and JSON stay valid UTF-8 in any locale and with any awk (it was `substr`, which cuts bytes in the C locale and under mawk). The Python twins decode argv as UTF-8, so no lone surrogates reach `json.dumps`. `block-no-verify.sh` caps its message at 200 bytes; `protect-files.sh` hard-block messages cap the path at 80 bytes.
- `docs/CONSTITUTION.md` is read on demand and is not injected at session start. Invariants that no hook or CI check enforces moved into the always-loaded AGENTS.md as short lines: authenticate routes that touch user data before their logic (with one unauthenticated-rejected test), keep secrets out of code, logs and build output, never install a skill that hardcodes secrets or makes outbound calls, and review every security hotspot. The seeded `docs/harness.md` states this and describes rule loading correctly (rules without `paths:` load at launch, rules with `paths:` on matching files).
- The NestJS stack is held on major 11 (`@nestjs/*` ^11.2.11, `@nestjs/swagger` ^11.4.8, `@nestjs/cli` ^11.0.24, `@nestjs/schematics` ^11.1.0) so `nestjs-zod` 5.6.0 runs inside its declared peer ranges and `pnpm install` prints no peer warning. Nest 11 still gets security backports. The hold and the condition to lift it are in `versions.txt`; `check-versions.sh` fails on prose that names a later Nest major. The seeded `test/app.e2e-spec.ts` carries the validation, CRUD and OpenAPI proofs, `test:ci` runs it once through the coverage run, and the duplicate e2e step is gone from the GitHub and Azure quality jobs.
- diff-cover stays at 11.0.3, the version already on main; an earlier refresh in this branch had lowered it to 11.0.1 without a reason.
- Migrate skill pass: `implementation.md` routes by file existence and runs `harness-refresh`, then `defect-report.sh`, in place of the per-version branches. The loader prose, the verify-skill table, the README classification, the extraction assessment prints and the framing-guide detection steps are cut. The framing guide is cut to its fix steps. Phase 0 no longer has separate `@5.x`, `@4.x` and older-than-4.0 routes; the array-form hook rule moved into one sentence. Phase 4 seeds the verify skills from the scaffold `SKILL.md.tmpl` files in place of its own table. The `frame-ancestors` defect entry in `defect-report.sh` finds a project that still sends fixed framing headers. `UPGRADE-NOTES.md` keeps the id, the fix and the current path per note.
- Code-standards skill pass (S6b): the four stack files in `skills/standards/code-standards/` replace the "Quality gate (SonarQube)" and "Sonar way profile notes" sections (about 20 lines each) with a two-line `### Quality gate` that names the targets and the local enforcers, and drop the generic Security items, the "Backend Testing" and "Comments" subsections that restated `docs/CONSTITUTION.md` and `comments.md`; `comments.md` loses its per-rule and per-tier enforcement lists. 559 lines become 418 (-141), no fence is deleted.
- Standards skill pass, `validation-patterns`: the generic example fences (basic schemas, form components, controllers, routers, route handlers, form-data login, query DTOs) are deleted, 19 in all, with rows in `tests/golden/fences/deleted.d/s6a.tsv`. The kept fences carry the non-obvious parts: the shared Zod schema library and `flattenError` (`patterns.md`, the source of `src/lib/validation/schemas.ts`), the upload service checks (FastAPI, NestJS), the magic-byte route (Next.js) and the `safeParse` response validation with a lazy `ApiClient` (Vite + React, FastAPI). The Rules lists keep only bullets that state a reason; the generic ones (`dangerouslySetInnerHTML`, "schemas live in `schemas/`") are cut; parameterised queries and cryptography stay. Upload rule stays rule 5.
- The `lint-negative-tests` CI job is now three parallel shard jobs, `lint-negative-tests-1` to `lint-negative-tests-3`, each running `bash scripts/lint-skills.test.sh --shard K/3`, plus `lint-negative-pool-tests` for the probe pool test and a new shard coverage test, `scripts/lint-skills-shard.test.sh`. `lint-skills.test.sh` takes `--list`, `--shard K/N` and `--unit NAME[,NAME...]`; every test name is a unit, a bad argument or an unknown or doubled unit name exits 2, and the coverage test fails when a shard split drops a unit or the workflow misses a shard. Every check still runs and no limit is raised.
- The exact-pin allow-list in the skills lint now anchors the `requirements-dev.txt` path, so a path that only contains that name no longer matches.
- Faster adoption live check and seeded pre-commit: the complexity-rule probe lints one probe per group of files that eslint resolves to the same config (a group whose probe is not refused is probed file by file, as before), and `check-env-example.sh` skips tool-owned build output (`.next`, `.turbo`, `.nyc_output`, `.output`, `storybook-static`, and a `coverage` directory that holds a coverage report) under `src`, `app` and `lib`. Same verdicts, no budget changed.
- Seeded gate scripts, minors batch 3a: the base-at-tip check in `check-workarounds.sh` runs only outside CI; the complexity-rule root config allow-list also covers the jest, playwright, prettier, babel and tsup config names; `gate-ratchet.sh` refuses an escaped eslint rule name set to any value it cannot judge; new tests for each.
- The harness-live check for a jest coverage floor now removes block comments (`/* ... */`) as well as line comments before it looks for `coverageThreshold`, with a scanner that tracks quotes so a `/*` or `//` inside a string stays code. A floor that exists only inside a comment is reported dead, a real floor next to commented-out ones is reported live, and an unterminated block comment hides the rest of the file. `scripts/harness-live.test.sh` also names the `check-affected-tests.sh ts` form of the pre-push line, passing and failing.
- `harness-live.sh` reads a jest floor across a multi-line template literal: a backtick string no longer ends at a newline, so a `/*` or `//` on its later lines stays string and the floor after it is read (a quoted string still ends at a newline). `scripts/harness-live.test.sh` adds the probes.
- `scripts/harness-refresh.test.sh --check-shards` refuses an `exit` between shard groups and an `exit` command inside a group, so each group runs to its end and the only exit is the last line; heredoc bodies, quoted strings and comments that name `exit` are accepted. `--check-shards-selftest` adds the refused and accepted shapes.
- Seeded `protect-files.sh` (both stacks) now blocks on any nonzero status from its `node` or `python3` parser, so a missing or crashing parser can no longer let a write to `.env` through; empty input still exits 0 before the parser runs. `protect-files.sh` and `block-no-verify.sh` name both input limits when they block (each chunk within 5 s, all of it within the 60 s cap), take `TC_HOOK_INPUT_CAP_S` (1 to 59) to lower the cap for tests, and record that bash 3.2 reads a few MiB per second and that its path is tested on macOS only. `scripts/test-template-copy.sh` adds probes for no parser on `PATH`, payloads of exactly 65536 and 65537 bytes, and the cap.
- Documented three gate-ratchet limits (a chmod-only change to `gate-baselined.sh`, a new wrapper plus a lefthook or CI repoint, eslint ignores built through an IIFE) and the space-trimming of `read -r h p` in `adoption_bootstrap`; comments only, no rule change.
- Mutation testing is now opt-in. The seeded harness no longer ships `check-mutation-diff.sh`, its lefthook job, its `gates.txt` row or its CI step, and `verify-harness` no longer requires it.
  `templatecentral:add mutation-testing` now seeds all four, because a full mutation run does not fit the pre-push budget (under 2 minutes).
  Accepted gap: a new project runs no mutation check until that add runs.
- Neutral wording in release history and plugin metadata: review-round labels and a private project name are gone from changelog fragments and `CHANGELOG.md` (fragments carry descriptive file names, the order prefixes stay), and the plugin author and marketplace owner use the public handle `cljiahao`.
- The FastAPI template's `NoResultsFound` exception is renamed `NoResultsFoundError` (ruff `N818`) in the template and every guide that names it.
- The harness-live, template-copy and version-check test scripts now run their independent cases in parallel through a shared `scripts/parallel-cases.sh` helper. Every case still runs, output stays in file order, and any failing case still fails the script. Timing-sensitive pieces (the seeded hook stdin bound) run alone after the parallel pool, so the 5 second bound is unchanged.
- CI finishes sooner with every check kept: the import-boundary gate test runs one job per stack (`seeded-boundaries.test.sh --stack <stack>`, a test fails when a stack has no job or two), and the gate ratchet tests, the version check tests and the CI template tests each run in their own job instead of after other steps. Measured on main (run of 2026-12-01, 13m 18s): the import-boundary step took 739s inside a 767s job, the keyless job 659s (550s of it the ratchet tests), the version job 495s (314s of it the version tests) and the CI template job 327s (190s of it the template tests). Expected: the slowest job drops to the ratchet job at about 570s, so the run ends about 3.5 minutes sooner; no step, assertion or timeout was removed and all four new job groups are in `all-checks`.
- `scripts/preflight.sh` now lints `.github/workflows/*.yml` with actionlint at the version CI uses. Both read `scripts/actionlint-version.txt` (version and sha256) through `scripts/install-actionlint.sh`, so a workflow finding no longer shows up only in CI. The shellcheck pin reader matches its keys literally.
- `scripts/preflight.sh` now runs three more CI steps: shellcheck at warning severity over the scaffold template shell scripts, shellcheck over the migrate, copy, review-scope and remove-example scripts, and `scripts/changelog-check.sh origin/main`. Each failure names its CI job.
- The seeded pre-push hook now runs the changelog check, changed-line coverage (on the report the verify entry writes, no second test run) and duplication through the new `check-shared-gates.sh`, with the same script, tool pins and thresholds as CI; a missing tool, report or base fails closed with a one-line fix, and a first push is skipped by the ratchet's own first-push rule. The Python duplication check runs `npx --offline`, so a push sends no registry request, and the pin and floor readers refuse a second declaration and ignore comment lines.
- Seeded pre-push now runs its jobs one after another in an order set by `priority` (lefthook sorts commands by name; the gate check requires a priority on every job and the highest on verify), so a failing cheap gate stops the push before the full test run starts. `run-verify.sh` also prints the harness time against the 120 s budget and the project test time separately, with a NOTE naming the slowest-tests command when the project's own tests are the slow part, and AGENTS.md says that case is a task to fix, not to bypass. No limit is raised and no gate is skipped. The change-size and contract gates stop at once when no base resolves and it is not a first push, and `templatecentral.base` now wins in `resolve_base` even when a caller passes its own candidates.
  The harness base check is now the first pre-push job (a `script:` job in a `jobs:` list; lefthook runs jobs in file order before commands and a script job also runs on a delete-only push), so a drifted harness stops the push before any command starts. The base check now reads its base through `resolve_base` like every other gate, the default base list no longer includes the branch's own upstream (a feature branch is measured against main, not its last push), and the test budget reports an unresolved base instead of guessing `origin/main`.
- The seeded `harness-integrity` and `workarounds` pre-push hooks start a fixed number of processes instead of one per gate, rule or file; verdicts, messages and exit codes are unchanged. `.claude/verify-harness.sh` reads the gate ids, the settings rules and the blank-file check in one pass each: external commands 182 to 64 (Next.js) and 178 to 58 (FastAPI), CPU about 1.15 s to 0.47 s on a fresh scaffold. `scripts/check-workarounds.sh` reads every changed file with one `git cat-file --batch` and lexes them in one awk run, and falls back to one file at a time on any anomaly: external commands 180 to 27 (Next.js) and 100 to 27 (FastAPI), CPU about 2.3 s to 0.52 s (Next.js) and 1.2 s to 0.48 s (FastAPI).
- The seeded pre-push hook is faster on large projects with every check kept. The pre-push jobs now run in parallel, the `verify` job runs the static checks and the tests at the same time through the new `scripts/run-verify.sh` (a failing part stops the other) and then the diff-cover check on the report the tests wrote, `gate-ratchet.sh` reads only the config files of the merge base instead of starting a process for every tracked file, and `check-exclude-reasons.sh` reads all files in one awk process. The `verify-coverage` job is folded into `verify`; `check-lefthook-gates.py` allows the new `verify` command and refuses any other command for that job.
- The seeded FastAPI pre-push full test run now uses `pytest -n auto` when `pytest-xdist` is installed (added to the seeded `requirements-dev.txt`) and the suite has at least 200 test functions; smaller suites stay serial, and a failed parallel run is repeated serially, whose result decides. Measured on an adopted 913-test project: 305 s serial, 121 s on 8 workers. The deps gate now starts its pip-audit runs (one per requirements file and `uv.lock`) together instead of one after the other, after one warm-up so pipx never builds its cache twice at once; every run must still pass, and no result is cached. No budget, floor or check changed.
- The seeded pre-push `verify` entry now runs the tests a push can have changed instead of the whole suite, through the new `scripts/check-affected-tests.sh`: TypeScript projects run `pnpm run test:ci --changed <merge-base>` and Python projects run the changed test files, only when every changed file is a source file under `src/` or a test file. A changed config, lockfile, `package.json`, setup, mock, fixture or type declaration file, a deleted or renamed file, a remote default branch that cannot be read, a source change in a project whose test config names setup files, or a failed related run runs the full suite, and that result decides. CI still runs the full suite, and no threshold, floor or CI step moved. The base is the remote's own default-branch commit, so a forged local upstream or remote-tracking ref cannot narrow the run. A push to a remote other than origin runs the full suite, and the remote lookup reads no stdin and never prompts. The narrow run also needs `origin` to be one plain https, ssh or user@host:path URL with no push URL and no insteadOf or pushInsteadOf rewrite reaching it; a local path, file://, http://, git:// or loopback URL runs the full suite. An origin URL edited to another network host is a documented residual.
- The seeded `protect-files.sh` hook is simpler, for an agent that edits a protected file by accident rather than one working around the guard. It reads its payload with one bounded read (`read -n 65536`) instead of the chunked, timed loop, drops the symlink and `..` canonicalisation and the UTF-8 path truncation, and matches the path as written after cutting a leading `./` and the project root. The protected set and the ask or block decision per path are unchanged. Not caught, and now stated in the hook header: `src/../.github/workflows/x.yml` and a symlinked parent directory; a block on `.env*`, `*.pem` and the other basenames still holds.
- The seeded Python CI (GitHub and Azure) runs as parallel `gates`, `lint` and `tests` jobs instead of one serial `quality` job, keeping every check. On GitHub a required `quality` join job fails when any of the three did not succeed. Dependencies install with uv from the hash-pinned requirements, with the uv cache keyed on the requirements files, and the pinned jscpd comes from a cached npm directory instead of a fresh download each run.
- The seeded gate ratchet is one short script (`scripts/gate-ratchet.sh`, about 190 lines, was about 4,400 with its readers, facts file and effective-eslint helper). It checks one standard against the merge base: no gate row or gate script removed, no closed-list threshold moved the weaker way, no gate tool config turned off at the top level. `gate-ratchet-readers.sh`, `gate-ratchet.facts` and `eslint-effective.mjs` are removed, along with the seeded-adopt first-push and route units and nine of its ten CI shards.
- `harness-refresh.sh` prints the `--gate-baseline` NEXT step only on the adopt route (or after a toolchain gap), no longer on every route; a clean scaffold refresh is not sent to it. `harness-live.sh` prints a `NOTE` when the `lefthook.yml` pre-push lacks the `harness-base` job (an older adopted shape) and the refresh NEXT list carries the same step; neither rewrites `lefthook.yml`. On a first adopt `--apply`, a closed list of live-check items that the guide orders later (lefthook binary, missing git hook, prettier binary, a hook not registered while the settings sidecar waits, `verify-harness.sh` while a sidecar waits) prints as `NOTE` with the next command instead of exit 1; real drift and every later run keep the FAIL. The seeded `test-count.txt` comment no longer says a local run raises the count (no hook does). A test covers a refresh ADDing a missing `scripts/lib.sh`. The first adopt apply is recognised by an `"applied": true` line in `.claude/harness.json` that every `--apply` writes, so a project without `scripts/check-test-count.sh` is not treated as a first apply again and again. A partial apply writes no marker.
- The harness refresh tests are rebalanced across CI jobs so none comes near its 10-minute limit: the toolchain tests run in their own job, and the convergence tests, the harness merge, compat guard, manifest key, retired rows and pristine history tests, the unsupported stack stop tests and the superseded-file tests move between shards. No test is dropped and no timeout is raised.
- `harness-refresh-toolchain.test.sh` runs its 14 case groups side by side through `parallel-cases.sh` (`pc_chunked`), with the same 183 cases; the CI shard step no longer runs them one after another.
- Seeded `code-reviewer` agent pins `model: sonnet` and reports any change no acceptance criterion asked for as a `scope` major; `review-checklist.txt` gains a `perf` check (N+1 queries, unbounded loops or fetches).
- The migrate exclusion audit now reads the seeded gate's `check-exclude-*` scanners from the scaffold template instead of keeping four byte copies (`scan.mjs`, `scan.py`, `scan.awk`, `rules.sh`, 2,327 lines removed); findings and exit codes are unchanged, and the sync check is replaced by a check that the copies do not exist.
- The seeded hooks read their stdin and pull their `tool_input` fields through two shared sourced libs, `lib-stdin.sh` and `lib-json.sh`, instead of each carrying its own copy. A missing or unsourceable lib still fails the guards closed, and `protect-files.sh` now reads through the same bounded loop as `block-no-verify.sh`.
- Repo test scripts share one `check()` assertion helper, `scripts/assert-lib.sh`, instead of 46 identical copies. Test behaviour, output and exit codes are unchanged.
- CI and `scripts/preflight.sh` use one pinned shellcheck, 0.12.0, set in `scripts/shellcheck-version.txt`. CI installs it with `scripts/install-shellcheck.sh` from the koalaman/shellcheck release, checked against a sha256 in the repo. Preflight fails when the local shellcheck is another version and names both. The release's new SC2337 and SC2016 findings in repo test scripts are fixed.
- Test and review guidance: a bug fix starts with a failing test, a refuted hypothesis is reverted, and two failed fixes mean testing the premise. The review checklist names each kind of weakened test.
- Skill pass, add leaves (endpoint, feature, page, form, test): the generic and gate-enforced `Rules` and `Security Rules` bullets are gone (one-layout-per-concern, `loading.tsx`, barrel and route-registration reminders, and the like), as is prose that restated a copy step or narrated the fence after it. Kept bullets state their reason. Four illustrative test fences are deleted with rows in `tests/golden/fences/deleted.d/s5.tsv`. One fence changed: the `skills/add/test/nestjs.md` layout listing now says `vitest.config.e2e.mts`, matching the scaffold template file (snapshot row in `tests/golden/fences/add.tsv` updated). The files an agent writes are the same.
- Skill pass, add leaves (database, ai-security, redaction, mutation-testing): `ai-security/implementation.md` is a one-page checklist in place of the OWASP LLM cheat sheet with its example code, and states that no seeded hook scans prompts for injection. The per-file "Copied verbatim … do not re-type it" lines and the generic `## Rules` bullets are cut from the database, redaction and mutation-testing leaves. The IAM `session.py` of `sqlalchemy-iam` is now a template file copied with the leaf's other files, with the same content.
- `check-supply-chain.sh` is a CI-only gate for one standard: lockfile packages come from the registry, `minimumReleaseAge` is set, and `minimumReleaseAgeExclude` is an allow-list of plain names. It no longer guards against escaped, complex or merge workspace keys or anchors; each is a documented "Will not catch" line in the script header. The two-document pnpm lockfile still passes. Script 497 to 391 lines; its test lost the anti-gaming probes.
- Repo-only test scripts: comments and check labels now say what each case proves instead of naming a review round, item or severity. Test logic, commands and expected values are unchanged.
- Comments in five of the repo's own test scripts now say what each case proves or which defect it guards against, instead of naming the review step that added it. No test logic, case name or expected output changes.
- The seeded `check-test-count.sh` comments now name the `.venv` python candidate and why its space-split test-folder list is safe.
- The seeded TypeScript CI (GitHub and Azure) does less repeated work and keeps every check. The `plan` job is gone: each test shard plans and runs once. The coverage job merges the shard blob reports in one vitest run instead of three, and the test-count equality gate now compares the merged count with the sum of the shard counts and requires every planned shard report and every test file to be present. The nestjs contract check builds through `scripts/smoke.sh --build-only`, and `smoke.sh` and `check-bundle-size.sh` share one build through a stamp in the git folder (`build_stamp_*` in `scripts/lib.sh`), so a changed source file always builds again. Pinned tool downloads (gitleaks, hadolint, diff-cover) are cached by version through `TC_TOOL_CACHE`, and the SHA-256 is still verified on every run.
- Seeded nestjs `tsconfig.json` turns on `exactOptionalPropertyTypes` and seeded vite-react turns on `noPropertyAccessFromIndexSignature`; each flag that stays off (nextjs both, vite-react `exactOptionalPropertyTypes`) now carries its error count and cause in the `tsconfig.json`.
- Seeded TypeScript stacks get size, complexity and unused-code rules that mirror the FastAPI ones: ESLint `max-params` 7 (ruff PLR0913), `max-statements` 50 (PLR0915, off in test files), `complexity` 15 (C901) and `max-depth` 4 in nextjs, nestjs and vite-react, `noUnusedLocals` and `noUnusedParameters` in the nextjs and nestjs `tsconfig.json`, and NestJS `strictPropertyInitialization` on (it was off). ESLint core has no equivalent of PLR0911 (return count) or PLR0912 (branch count), so those two stay a py-only gap. The gate ratchet holds each new rule, limit and flag, and `scripts/ts-size-rules.real.test.sh` trips each one on a committed probe in real scaffolds.
- TypeScript stacks (nextjs, nestjs, vite-react) now match the Sonar first run: `pnpm run check` lints with `--max-warnings=0`, so a warn-level rule (`sonarjs/todo-tag`, `sonarjs/fixme-tag` and the others) fails CI as it already failed the pre-commit hook; the test lint block adds `vitest/no-focused-tests`, `vitest/no-disabled-tests` and `vitest/no-identical-title` as errors; `.jscpd.json` sets `minTokens` 100 and `minLines` 10 (Sonar CPD) with the threshold unchanged at 3 and Sonar-style exclusions.

### Removed
- Seeded `duplicate-tests` gate now checks only that every test asserts something. The detectors for duplicate and near-duplicate tests (`duplicate_tests_py.py` and the duplicate part of `duplicate-tests-ts.mjs` and `check-duplicate-tests.sh`) are removed. The gate keeps its name, so existing baselines and hook entries still work.
- The seeded gate ratchet no longer judges the sonar scanner config, the conftest collection hooks or the Python runtime-code reader. A PR that only adds or changes those files is no longer flagged by `scripts/gate-ratchet.sh`; the other kinds are still judged as before. Its awk readers moved to `scripts/gate-ratchet-readers.sh`, sourced by the ratchet and failing closed when it is missing.
- The `build` utility skill (`skills/build/`) is gone: it repeated the stack detection table in `AGENTS.md` and the seeded verify skills. Callers (`add`, `migrate`, `review` update, `standards` validation patterns, scaffold finalize) now run the stack's check command (`pnpm build && pnpm check`; FastAPI `ruff check src/ && python -m pyright src/`).
- The seeded `block-no-verify.sh` hook shrinks from about 520 to about 20 lines. It still blocks `--no-verify` on `git commit`/`git push`, `-n` on commit (also in clusters such as `-an`), `git -c core.hooksPath=…`, `git config core.hooksPath` and `LEFTHOOK=0` / `LEFTHOOK_SKIP` / `LEFTHOOK_EXCLUDE` as an env prefix. It no longer blocks commits and force-pushes on `main`/`uat`/`develop`, shell access to secret files, recursive `rm` of source folders, `HUSKY=0`, git aliases, `GIT_CONFIG_*`, or bypasses hidden in wrappers, `eval`, escapes and heredocs; its header lists these limits.
- The seeded review-record gate: `scripts/check-review-record.sh`, `scripts/record-review.sh`, the `review` row in `.claude/gates.txt`, the lefthook `review-record` pre-push step and the gitignored `.claude/review/` folder. The `code-reviewer` agent and the review checklists stay: the agent still runs the review, it is no longer a gate. The seeded-file helper that `check-comments.sh` and `check-change-size.sh` shared with it moves to `scripts/seeded-diff.sh`; `check-comments.sh` and `check-contract.sh` call `first_push` from `scripts/lib.sh` directly.
- The seeded harness no longer has a `nosonar` gate: its `gates.txt` row, `ci-gates.sh` handler, GitHub and Azure CI steps, the ESLint `no-warning-comments` rule on the word, and the NOSONAR acceptance in `check-comments.mjs` and `check-comments.py` are gone. The workaround, exclude-reason and baseline scanners no longer treat NOSONAR as a suppression marker. A NOSONAR comment is now an ordinary comment and the comment gate judges it like one. Adopted projects that already carry NOSONAR comments will see them flagged by the comment gate.
- Scaffolded projects no longer get `sonar-project.properties` (ts and py) and the `check_sonar_scope_alignment` lint check is gone: Sonar-style quality is enforced locally by lint rules (`sonarjs`, `@typescript-eslint/naming-convention`, `no-restricted-exports`, ruff `N`), `.jscpd.json` and `diff-cover`, with no server, login or key. The exclusions gate still reads a user's own Sonar file.
- The seeded `post-edit-typecheck` and `subagent-stop` hooks are removed from the TS and Python templates, with their `settings.json` entries (`PostToolUse` type check, `SubagentStop`), tests, docs, the OpenCode type-check port and the migrate adopt lists. Type checking still runs in the `Stop` hook, at pre-push and in CI. A refresh of an older project reports the two scripts as stale and removes them when they are unedited.

### Fixed
- The shared adapter core (OpenCode, Codex and Pi guards) now blocks an obvious `password=value` / `password: value` literal in a prompt, with the same rule as the seeded `user-prompt-guard` hooks; a parity test runs the same probes through the cjs hook and the core.
- `templatecentral:add` templates compile and lint clean under the strict compiler flags: `override` on the nextjs error boundary and the vite-react snippet, a typed `MONGODB_URL` read in the nextjs mongoose client, an indexed-access guard in the nestjs cookie e2e test, no unused `_id` in the nextjs dynamic-route example, and prettier-formatted nestjs leaf code.
- Adopting a project now leaves the complexity rule at 15 as an error (eslint `sonarjs/cognitive-complexity` on the TypeScript stacks, ruff `C901` on fastapi), so a new function over 15 is refused by the seeded lint gate; existing over-limit functions go into the gate baseline. `migrate/general/check-complexity-rule.sh` probes the project's own config and runs in `harness-live.sh`; it fails on a missing or off rule, a limit above 15, `warn`, or an override that exempts a directory.
- An adopted project now has the coverage floor the seeded hooks claim: the new seeded `scripts/set-coverage-floor.sh` runs the project's coverage once at adoption and records min(80, measured line coverage) in the project's own config (`coverage.thresholds.lines` in the vitest or vite config, `coverageThreshold.global.lines` in `jest.config.*`, or `fail_under` in `.coveragerc` or `pyproject.toml`), where the gate ratchet already refuses to lower or remove it, so the floor may only rise. It never lowers an existing floor, keeps one above 80, and exits 2 without writing when it cannot measure, finds more than one candidate config, or finds jest set up only in the `jest` key of `package.json`, whose thresholds the ratchet does not read. A floor in a comment or a string, or nested deeper than the top key, is never counted. The ratchet now also reads `jest.config.*` and `.coveragerc`. The pre-push coverage check runs `set-coverage-floor.sh --check` first and fails with one line naming the script when no floor is recorded. Scaffolded projects are unchanged (80). The `lefthook.yml` text still says 80; an adopted project may be below it until its coverage catches up, and nothing forces the floor to rise.
- An adopted project's own old doc failures (a broken relative link, a stale path) no longer make the first commit or push red: `--gate-baseline` now records the docs findings that exist at adoption in `.claude/gate-baseline.txt`, `check-docs.sh` fails only on findings not recorded, the baseline can only shrink, and an unreadable baseline is exit 2; a scaffolded project has no baseline and is unchanged. `check-docs.sh --raw` prints every finding without the 20-line cap.
- An adopted project with no recorded debt (its only findings fixed, so `.claude/gate-baseline.txt` holds just the v3 header) is no longer refused by the gate ratchet's first push (`WEAKENED ... a new baseline file`). Inside a granted adoption or refresh bootstrap, with the vouched helpers, a new baseline that is exactly the header line is accepted as zero recorded debt. A header-only file with no bootstrap, a header with a blank line or no final newline, and an empty or altered header are refused as before; any row still has to pass the allow-list.
- The first push of an adopted project to a new empty remote is no longer refused by the gate ratchet or by the change-size gate; before, both exited non-zero on an honest first push. The ratchet compares each config the project had before the adoption commit with HEAD (weaker is refused, a deleted one is refused, also when the adoption commit made it weaker), holds a kind of config the project lacked to the seeded floor, and compares seeded files whole with the manifest. A config that already existed before the adoption commit is accepted at its old value on a first push, and the push output lists each one below the seeded floor for a human to read. The change-size gate treats no base branch as a first push only with no named base, no CI, a full clone on a branch, no remote-tracking ref, no upstream, no fetch record and no clone, pull, fetch or merge of origin in the HEAD reflog (the ratchet reads the same signs; a cloned project that lost its origin passes the base ref as the first argument); a detached HEAD or any git error fails closed. A history that only pushed, with the remote, its refs and the upstream settings deleted afterwards, is not detected locally.
- An adopted project's legacy findings no longer block a push in the duplicate-tests and exclude-reasons gates: `gate-baseline.sh` records them at adoption (new `dup` and `excl` adapters, same v2 file, same growth guard; the fingerprint holds a content hash of each duplicated body or excluded line, so a rewritten body or a changed excluded line counts as new; a body that indentation cannot delimit, or an unreadable source, fails closed) and `gate-baselined.sh` wraps both scanners in `lefthook.yml` and `.claude/ci-gates.sh`. New findings, a second copy in a file that already has one, a crash and an unreadable scanner line still fail.
- On vite-react, `check-bundle-size.sh --build` now runs the type check through the baseline wrapper and then `vite build`, so a type error recorded at adoption does not fail the bundle-size gate. This only happens when the build script is exactly `tsc -b && vite build`, `tsc && vite build` or `tsc --noEmit && vite build`, the baseline is a regular file with a `types` gate line recorded with `tsc`, `tsconfig.json` has no `"references"`, `BUNDLE_DIR` is unset and `package.json` has no `prebuild` or `postbuild` script; otherwise `pnpm run build` runs as before. The size limit is unchanged.
- Adopting a project that is none of nestjs, nextjs, vite-react or fastapi (a Flask or Django app, or an empty folder) now stops `harness-refresh.sh` with one message that says "unsupported stack", names the four supported stacks and says nothing was written; `--stack` with another name gets the same message; the Phase 1 text in `implementation.md` says the same; before the message said only "no stack detected"
- The fastapi adopt step now gives the exact `[tool.importlinter]` section and contract to copy, and says to create a regular `pyproject.toml` when the project has none, so `check-import-layers.sh` no longer fails with "no pyproject.toml" and no instruction
- The `harness-refresh.sh` closing line for GONE files now says plainly that it is not an error, that the refresh left the files as they were, and when to keep or delete one
- New `TC_PART=adopt` in `tc-copy.sh`, run by migrate Phase 4: it appends the gate-output lines an existing `.gitignore` lacks (coverage, `*.tsbuildinfo`, `.claude/skill-usage.log`, `.claude/review/`, `diff-cover.txt`, `sbom.json`, and for fastapi `.coverage`, `coverage.xml`, `htmlcov/`) and, for fastapi, the `pyright`, `pytest-cov` and `lefthook` lines `requirements-dev.txt` lacks, never rewriting a line, comparing lines without a trailing CR and keeping the file's CRLF endings, and changing nothing on a second run; before, the adoption added 4 ignore patterns and no fastapi dev dependency
- `TC_PART=manifest` records only the hooks the plugin ships, so a user's own file in `.claude/hooks/` is not recorded as seeded
- New seeded `scripts/seeded-files.sh` lists the harness files that the project's own lint and the test budget skip: a path in `.claude/harness.json` under `scripts/<name>`, `.lefthook/` or `.claude/` that is also in the new `.claude/seeded-paths.txt` (the exact paths the plugin ships, written by `TC_PART=manifest`) and whose bytes still equal its `origin_hash`; an entry the project author adds for any other path is never skipped, even with a correct hash; an edited seeded file, a user file and a file outside those places are never skipped, and an unreadable manifest fails closed. Both `lefthook.yml` `format-lint` commands run eslint, prettier and ruff through it, so an adopted project's legacy lint config no longer fails on the seeded helpers, and `test-budget.sh` no longer counts them as source (a fastapi project with no `src/` showed 1936 source LOC against 5 test LOC)
- `gate-ratchet.sh` now compares the manifest and the shipped-path list with the merge base: a new entry, a changed `origin_hash` or a path added to the list is a weakening, removing an entry is fine, an unreadable or duplicated manifest exits 2, and an adoption with no merge-base manifest prints one NOTE with the count of exempt files
- The seeded `.claude/regen-harness.sh` and `harness-refresh.sh` now keep the one-line manifest entry shape that `tc-copy.sh` writes, so `seeded-files.sh` and the ratchet still read `.claude/harness.json` after a re-bless or a refresh (before, the multi-line JSON they wrote made both exit 2)
- The ratchet's manifest comparison is waivable by the human-applied `allow-gate-change` label, so a re-bless, a plugin upgrade or a harness refresh (each changes hashes or adds entries) can merge; an unreadable manifest still cannot be waived, and a manifest dropped from a project that had one is reported as weakened
- `TC_PART=manifest` replaces `.claude/seeded-paths.txt` on a rerun (a plugin upgrade) and writes it only after `.claude/harness.json`, so a stop leaves neither file half written; `append_missing` no longer turns a last line ending in a bare CR into CR CR LF
- `verify-harness.sh` reads the enforcement layer from a snapshot of the working tree (a temporary index and object folder, so the project's own index, refs and objects stay untouched) instead of HEAD, so it checks the files about to be committed when it runs before the adoption commit; it fails with `GUARD LIST SHORT` when a seeded hook, `lefthook.yml` or `settings.json` is missing from that list
- Adoption keeps the project's plain `pnpm lint`, `pnpm build` and `pnpm typecheck` green: the adopt route wires the plain `lint` script through the gate baseline and no longer turns on `noImplicitOverride` (TS4114 on legacy classes). New scaffolds keep both as before.
- Adopting a project no longer leaves files that fail `prettier --check`: `refresh-toolchain.sh` now formats `package.json` and `eslint.config.mjs` with the project's own prettier when it changed them (the ignores it appends are single-quoted), only those files and only when `node_modules/.bin/prettier` exists; without it the exact `pnpm exec prettier --write` command is printed. The adopt guide's `layers.config.mjs` copy step now says to format the copied file the same way.
- The nextjs and vite-react scaffold steps now write `README.md`, so the docs check passes on a fresh scaffold.
- The adopt route has a new guide, `skills/migrate/general/adopt-install.md`. It orders the install hardening (`minimumReleaseAge`, the lefthook `allowBuilds` entry, pinned lefthook and prettier, `.env.example`, `jscpd` and the coverage provider, `harness-refresh.sh --apply --allow-dirty`), gives the fastapi steps for a project with no `requirements-dev.txt` and the `[tool.importlinter]` contract, and tells the agent to fix stack `AGENTS.md` paths and write `docs/architecture.md` so the docs check passes unchanged.
- `TC_PART=adopt` now appends the seeded hash-guarded files and `.claude` to a TypeScript project's `.prettierignore`, or writes the stack's whole `.prettierignore` when the project has none, so `prettier --check .` stops flagging them.
- An adopted project over the test-budget limit (35 test lines per 100 source lines) is no longer refused: `--apply --gate-baseline` records each over-limit app's test and source lines in the gate baseline (new `budget` adapter, same v2 file, same growth guard) and `gate-baselined.sh` wraps `bash scripts/test-budget.sh` in `lefthook.yml` and `.claude/ci-gates.sh`. A recorded app passes only while its new test lines stay within the limit per 100 new source lines (or, when source shrinks, its ratio does not rise); a new over-limit app, an unreadable breach line or entry, and any raised or changed entry still fail. The limit and the counting rules are unchanged.
- The change-size and review-record gates leave out committed files that equal their seeded copy, so a first push after adoption is judged on the project's own lines. `record-review.sh --prepare` finds its base in the same order as the other gates, and the git config key `templatecentral.base` names the base for the pre-push hooks (an origin remote-tracking ref only, else fail closed).
- The adoption and refresh guides now match what the code does: a moved project command is chained only for tools the seeded `check` or `test:ci` does not already run, `noUncheckedIndexedAccess` and `exactOptionalPropertyTypes` are switched on only when they add no type error, templates are copied with mode 644, `no-warning-comments` is no longer listed, the first-push text names the merge base with the named base, and the refresh guide covers the second `--apply --allow-dirty`, moving to lefthook, installing the gate tools, the `check` chain, and priming jscpd.
- Adoption tooling fixes found by the 8.0.0 migration proof. The adopt part adds the ruff `C901` rule to a single-line `select = [...]` or `extend-select = [...]`, puts the eslint `sonarjs` import after a leading `// @ts-check` comment block, and writes a `knip.jsonc` (`$schema`, `entry`, `ignore`) when the project has no knip config, so the dead-code gate has one. `harness-refresh.sh --keep` no longer prints `unbound variable` from its exit trap. `harness-merge.sh` drops a project hook entry that runs a file `superseded-seeded.txt` retired (when the file is gone or unchanged). `quality-baseline.sh` lints the scope the gate wrapper lints and never counts `.claude/.harness-base/`. The seeded `docs/harness.md` no longer names `docs/architecture.md`, which an adopted project lacks.
- `agents-trim.sh` keeps project lines that trail an old unmarked tail under their heading, prints a NOTE with the size and the hand steps when kept lines leave `AGENTS.md` over 6 KB, collapses extra blank lines before the BEGIN marker, and brings the line-1 `templateCentral: <stack>@<version>` marker to the schema floor the templates ship.
  The Commands rewrite notes every unrewritten `ruff check`/`pyright` on a line (with its column), leaves plain prose that starts with a tool word alone, reads only an odd trailing backslash as a continuation (not a doubled backslash, a backslash-space or a `#` comment), and wraps a tool that starts a continuation line after `&&`, `;` or `|`.
  `agents-trim.sh` now keeps the CR on a CRLF line-1 marker, checks for prose before it notes an unrewritten form, rewrites bare, indented, `$ ` and bulleted command lines outside a fence, reads `#` as a comment only outside quotes, and words the size NOTE neutrally.
- `agents-trim.sh` and the scaffold's `TC_PART=tail` now write the managed `AGENTS.md` tail already Prettier-formatted (a blank line after the BEGIN marker, before the END marker and around each heading), so the first push of a migrated project no longer fails the seeded `prettier --check .` gate and a second trim changes nothing. The tail also no longer says hooks type-check after each edit: it says the Stop-gate runs the type-check and the tests.
- `agents-trim.sh` now trims real adopted projects without a hand step. A tail with no markers is wrapped on its own when 3 or more of its lines are ones a release seeded (the list now covers every tail variant from 5.7.0, including the 6.x hook lines), project-edited lines move under `## Project notes kept from the old tail`, and a failed match prints the exact wrap command. A Prettier-formatted seeded `## Skills` section is recognised. The line-1 marker is never lowered (the line written is the higher of the existing marker and the schema floor). A seeded heading whose section holds only the project's own lines stays in place above the managed block. A file over 6144 bytes only because of the project's own text is a NOTE naming the project-owned bytes, not a failure; only a seeded part over target fails.
- Azure adoption: a project that keeps its own `azure-pipelines.yml` now gets every gate `verify-harness.sh` requires. Two new seeded steps templates, `azure-pipelines/templatecentral-code-gates.yml` (duplication, dead code, import layers) and `azure-pipelines/templatecentral-test-gates.yml` (test count, changed-line coverage), carry the gates the gates file cannot hold. `verify-harness.sh` and `check-shared-gates.sh` read them too; the coverage and jscpd pins are found there when no root pipeline declares one, and a missing pin still fails closed.
- The `block-no-verify.sh` header and `docs/harness.md` now state exactly what the Bash guard blocks. `rm -rf /`, `rm -rf ~` and `git reset --hard` were never blocked and the text no longer says destructive commands are.
- The `block-no-verify.sh` header names two shapes it still cannot see: an `xargs -I{} sh -c '{}'` placeholder with no bypass token in the command, and `sh -c "$CMD"` with the token held in a variable.
- Seeded `block-no-verify.sh`: `--force-if-includes` alone is no longer read as a force push, a short flag cluster ends at `-o` so `-ofoo` is a push option and not a force, and a force or delete push with no ref blocks when the project directory is not a git repo. `docs/harness.md` states the no-ref rule, and the `verify-harness.sh` base check allows a raise only for `.claude/test-count.txt` at the repo root.
- `block-no-verify.sh` now sees `git commit --no-ver""ify`, `-""n`, a flag on a backslash-newline continuation line, and `dash -c`, `ksh -c`, `ash -c` and `busybox sh` shells. Empty quote pairs are dropped, continuations are joined, and the shells come from one allow-list.
- `block-no-verify.sh` no longer parses shells inside shells. The verdict is the union of two scans and the hook blocks when either blocks: the command as written (always judged, so a shell or `eval` word that is only an argument of a git command, as in `git commit -m eval -n`, cannot hide a bypass) and, only when a shell (`sh`, `bash`, `zsh`, `dash`, `ksh`, `ash`, any path such as `./sh`, `~/bin/sh` or `/usr/bin/env bash`) is followed later by an option holding `c` (`-c`, `-lc`, `-c'...'`, `-c$'...'`) or `eval` is in command position, the flattened text (quotes and backslashes dropped, each wrapper word a command separator), which blocks a forbidden command at any nesting depth. Text inside a real wrapper is blocked even when only quoted (`bash -c 'echo "git commit -n"'`). Only a wrapper command over 4000 bytes is blocked as too long to judge (the worst 3.8 KB wrapper measures about 0.52 CPU seconds); prose that merely names a shell (a commit message, a heredoc, a PR body) has no size gate, and long commands with no wrapper now judge in linear time (about 0.15 CPU seconds at 17 KB and 0.36 at 68 KB, from up to 38 seconds).
- A granted adoption or refresh bootstrap no longer counts harness-owned files toward the change-size budget (root-level `.harness-base` copies, `.claude/harness.json`, an append-only `.claude/gate-baseline.txt`, a hashed pip-compile `requirements.txt`), and gate-ratchet accepts a complexity allow-list entry that only records an ignore the project config already had at the merge base.
- The change-size gate no longer lets a change hide line growth as deleted frame or header lines of `.claude/harness.json` during a bootstrap: a deleted brace, `seeded_files` opener or header key counts unless an added line of the same key in the same diff replaces it (an honest refresh), one credit per added line.
- The change-size gate no longer lets a change hide line growth in `.claude/harness.json` behind the bootstrap-row exemption: only an added row in the exact seeded byte form, inside the first top-level `seeded_files` block, not already on the base manifest and once per path, is free; CRLF, tab, uppercase, `./` and `../` rows, nested rows, re-added base rows and deleted rows count, and a manifest that does not parse counts in full.
- Seeded `check-change-size.sh` works from a subfolder of the repository and ignores `color.diff` and `diff.external` settings, so the weight is the same everywhere.
- Seeded changelog gate: a fragment nested below `changelog.d/` no longer counts, and a git error on the `CHANGELOG.md` compare fails the gate instead of passing it.
- The seeded changelog gate accepts a non-empty `changelog.d/` fragment or an edit to `CHANGELOG.md` as the entry for a `src/` change; before, an adopted project that kept its own `CHANGELOG.md` could only satisfy it by editing that file. A deleted fragment, an empty or whitespace-only fragment and a whitespace-only `CHANGELOG.md` edit do not count; the `skip-changelog` label works as before. Not caught: a meaningless entry or one about a different change.
- A project seeded or refreshed with no CI file no longer fails the seeded docs check with `path does not exist: .claude/ci-gates.sh`: `.claude/ci-gates.sh` is now seeded whatever the CI choice (`TC_CI=none` writes no CI file and keeps it), and the refresh adds it to a project with no CI file.
- `ci-gates.sh diffcover` no longer prints a bash 3.2 syntax error on macOS: the `case` inside a command substitution is moved out of it.
- `ci-gates.sh diffcover` fails with one line that names the exact `diff-cover` command to run when `diff-cover.txt` is missing, the same every run.
- `ci-gates.sh list` prints only the gates the script runs; `harness`, `docs` and `review` (run by their own scripts) no longer appear as usage errors.
- The CI template guard now requires isolated Python (`-I`) for every python and pip spelling: `python3.12`, `pip3.12`, `$(pwd)/.venv/bin/pip` and quoted paths.
- The comment gate accepts a copyright line whose year range ends in `present`, a holder written as `<https://...>`, and an SPDX line that names a `LicenseRef-` licence.
- Seeded docs and CI step names describe the top-level comment rule (comments only in the top-of-file block or directly above a top-level declaration), matching the comment gate.
- Seeded comment gate: the TypeScript reader now refuses a `reason:` line inside a function body, matching the Python gate.
- The seeded comment-shape gate (`check-comments.sh`) now honours the `templatecentral.base` git config key through `resolve_base`, as every other gate does, so a repository with no `origin/HEAD` whose base branch is not `main` or `master` no longer fails its first push; with no key and no readable base it still fails closed with the same hint.
- The comment gate runs on every stack: `check-comments.py` now ships with the shared scripts, so a Python file in a TypeScript project no longer fails with a missing reader. A base diff also leaves out seeded scripts equal to their table row, so adopted projects are no longer judged on the harness files.
- `quality-baseline.sh` no longer counts the plugin's seeded files as project code: the seeded set comes only from the plugin's own `seeded-files.sh` list (hash-verified, never a name or folder), so the before and after tables differ only by real project changes. A file under `scripts/` that is not on the list is still measured.
- `gate-baselined.sh` passes with a clear line when every staged path is a hash-verified seeded file and a baseline exists, instead of exiting 2 on unreadable eslint output. A crash or unreadable output on a project path still exits 2.
- `gate-baseline.sh` drops the findings of seeded files from the lint gate, so a stricter project `ruff.toml` or eslint config no longer fills the baseline with seeded-file entries. The harness integrity check still covers those files.
- `harness-refresh.sh` no longer reports `.claude/seeded-paths.txt` as no longer seeded.
- `check-complexity-rule.sh` now keeps one allow-list of ignores: seeded paths, `.claude/.harness-base/**`, build outputs, and vendored or static asset directories named in the committed `.claude/complexity-ignore-allow.txt`; any other ignore of project code still fails. `refresh-toolchain.sh` adds a `sonarjs/cognitive-complexity` block for the extensions a project's own rule leaves out (`.js .jsx .mjs .cjs .mts .cts`), adds the base-copy and seeded-hook ignores, and edits the seeded-script ignores on a `const config = defineConfig([` or `export default [` config instead of printing only a note.
- The allow-list refuses an entry that is, sits inside or contains a project source root (tsconfig `include`/`rootDir` directories, `src`, `app`, `pages`, `lib`, `test`, `tests`, `e2e`, and Python top-level packages), and `gate-ratchet.sh` check (e) fails any entry added to `.claude/complexity-ignore-allow.txt` after the merge base unless the human `allow-gate-change` label waives it.
- The seeded contract gate no longer treats the `.claude/.harness-base/` mirror of the seeded files as a second app, which made it fail on every finished fastapi and nestjs scaffold.
- Wording only: the CONTRIBUTING.md timeout job counts match the workflows, the gate-ratchet first-push message and `first_push` comment say remote-tracking refs, and the seeded fastapi `pyproject.toml` comments name the gate that guards `omit` entries.
- Adopted projects no longer have day-two work refused by two seeded gates: with a baseline, `scripts/test-budget.sh` passes a change that adds tests while the app's source does not grow (new source still meets 35 test lines per 100), and a new `route-logging` gate records existing unlogged Next.js route handlers per file and handler in `.claude/gate-baseline.txt` while a new unlogged handler still fails. `pnpm run check` and `check:logging` call it through `scripts/gate-baselined.sh`; a project with no baseline runs the plain check as before.
- Pre-push gates that refuse for a missing base (second push to a remote with no `main`) now print one shared fix line from `missing_base_fix` in `scripts/lib.sh`, and the first-push docs and scaffold Step 4 say to push `main` first.
- The seeded pre-push now runs the harness base check on every push, including a push whose commits only delete files. It is a lefthook `scripts:` entry instead of a `commands:` job, because lefthook skipped every command when a push had no added or changed file, so deleting a protected hook script and pushing passed locally (CI refused it). `scripts/check-lefthook-gates.py` allows exactly that one entry. `docs/harness.md` states the behaviour and the two limits (`--no-verify`, a deleted `lefthook.yml`).
- An adopted project's first push no longer fails the seeded `deps` gate on advisories already in its lockfile. `harness-refresh.sh --gate-baseline` runs the gate with `TC_DEPS_ADOPT=1` (never in CI), which records those advisories in `.claude/dep-audit-allow.txt` with a 90-day expiry and an `adopted:` reason, and moves a `pnpm-workspace.yaml` `auditConfig` `ignoreGhsas`/`ignoreCves` list there. Adoption is one-shot: once the allow file holds an `adopted:` line or `.claude/gate-baseline.txt` is tracked, a later `TC_DEPS_ADOPT=1` run refuses and names the new advisories instead of recording them, and a failing run never writes the allow file. An advisory not present at adoption, an expired entry, a malformed line and a suppression anywhere else still fail. A requirements file that includes another audited requirements file with `-r`, `-rFILE` or `--requirement` is audited without the include, so a hashed lock mixed with unhashed pins no longer fails the Python audit.
- Seeded `AGENTS.md` now states only what the local gates enforce (coverage floor, duplication, lint, types), names the CI-only checks (complexity, hotspots, dependency audit), and adds a "when a gate fails" rule pointing at `docs/harness.md`; the fastapi Commands line lists the pre-push gates and the review record. The README CI row now says `allow-gate-change` waives only the gate-change check.
- Docs now match the code: README names the real bypass labels (`skip-changelog`, `skip-comment-check`, `allow-gate-change`) and the 7.2.2 suite counts; the dependency audit is stated as having no label bypass; the `block-no-verify` fragments describe the 40-line hook; the seeded AGENTS tail says how to handle a failing gate.
- Seeded `AGENTS.md`: the gates line now says complexity runs in lint locally and that no gate checks security hotspots; the fastapi Commands line lists the pytest `--cov` run and lints `test/`. `quality-baseline.md` no longer claims "0 new issues" is proven. `docs/harness.md` states the Stop-hook limits once.
- The scheduled ecosystem refresh PR now carries a `changelog.d` fragment, so it can pass the changelog check and merge.
- The seeded `scripts/check-env-example.sh` refused commits on adopted projects for code that was correct. A key that a zod schema outside `env*.ts`, a lowercase pydantic field or `ConfigService.get("NAME")` reads was reported as "no code reads it"; a runtime-set or platform-provided name such as `NODE_ENV` or `PORT` listed in `.env.example` was reported the same way; a name in a whole-line comment, a `__tests__` or `__mocks__` file, a `*_test.py` file, a `.d.ts` file or a pydantic field annotated `ClassVar` or `typing.ClassVar` was reported as an unlisted read; a project with `backend/` and `frontend/` checked nothing. Now a key is stale only when its exact spelling (comments aside) appears nowhere in the source and no pydantic field of that name in any case exists, a key listed in `.env.example` for a platform-provided name (`PORT`, `HOSTNAME`, `TMPDIR`, `PYTHONPATH`, `VIRTUAL_ENV`, `NEXT_PHASE`, `npm_package_version`, `npm_lifecycle_event`, `VERCEL`, `VERCEL_ENV`, `VERCEL_URL`) is never stale, but a read of one still needs its entry, and `backend/` and `frontend/` are checked against their own `.env.example`, or the root one when they have none. A new name read in changed source with no entry is still refused on every stack, and a read beside a comment or after a block comment on the same line is still found. A missing `.env.example` now names the exact command that creates it (`printf '%s=\n' NAME ... > .env.example`).
- The seeded `check-exclude-reasons.py` now has a test for its `tomli` fallback path, so the one-line failure when no TOML reader loads stays covered.
- The exclusions gate reports a `Stryker restore` that closes no open `Stryker disable`, matching the mutator list as a set (a mutator named twice is one mutator, free text is no mutator name); the migrate audit reports the same.
- The seeded fastapi AGENTS.md Commands run lint and types through `scripts/gate-baselined.sh`, the entry point that honours the gate baseline, and `agents-trim.sh` routes a plain `ruff check` or `pyright` in an adopted fastapi project's Commands section through it when the project has the script. The JS stacks already name `pnpm check`, and the adopt part wraps their plain `lint` script.
- Migration now detects a fastapi project whose dependency is in `pyproject.toml` only (uv, poetry, hatch, pdm), not just in a root `requirements.txt`; `AGENTS.md` names both signals.
- Seeded fastapi `pyproject.toml` knows the `tests/` and `src/tests/` layouts: S101 and S105 are ignored there, and `src/tests` is left out of the `--cov=src` coverage denominator.
- `check-fences.py --has-mappings` reads `deleted.d` like the full check, so a malformed slice file or a nested folder there exits 2.
- The seeded `fetch-client.test.ts` (Vite + React) typechecks under `noUncheckedIndexedAccess`: the first mock call is read with `?? []` and `?.[1]`, which the keyless-gate CI tests exposed (not part of the gate wiring).
- The first push of a harness adoption branch now passes the seeded pre-push gates without a raised budget: `.claude/.harness-base/` copies that hash to their seeded file are not counted by change-size, the ratchet accepts the first `.claude/gate-baseline.txt` only in that bootstrap, and `check-workarounds.sh` takes the same first-push decision as the ratchet.
- The seeded gate ratchet no longer passes a first push with no base branch by default: the harness files at HEAD must equal the seeded manifest, and a missing, malformed or mismatched manifest, an unlisted harness file, a shallow clone or an unnamed remote-tracking ref fails closed. A base that has `.claude/gates.txt` but no manifest now reports WEAKENED (human `allow-gate-change` waiver only) for a manifest added in the change.
- `regen-harness.sh` names a CRLF manifest and exits 2; `harness-refresh.sh` refuses a multi-line `harness.json` before it writes anything; `phase-4-upgrade.md` takes the AGENTS.md marker from the scaffold template, names the `allow-gate-change` waiver for the manifest change and adds the `pnpm add -D prettier` step.
- First push with no base is judged by class: project text (`AGENTS.md`, docs, skills) may change, `lefthook.yml` and CI files may gain jobs but must run every gate in `gates.txt`, gate scripts stay hash-pinned, and project test, coverage, lint, type and duplication configs are held to the seeded floors (a lowered floor or a new override config such as `ruff.toml`, `pytest.ini` or `vitest.workspace.*` is WEAKENED). Harness files with all anchor files deleted exit 2; CI with no base exits 2; quoted or non-ASCII `.claude/` paths, `settings.local.json` and `agents/*.md` outside the manifest are judged.
- The seeded manifest records `scripts/gate-baseline.sh` and `scripts/gate-baselined.sh`, and the first-push gate check accepts the baseline wrapper and the CI base-ref argument in the seeded gate lines.
- The `frame-ancestors` migrate check reads `next.config.js` and `next.config.mjs` as well as `next.config.ts`.
- Gate minors: the harness-live check judges only `lefthook.yml` and gives overlay for any other Lefthook config name (`lefthook-local.*`, `.lefthook-local.*`, `lefthook.jsonc`, `.json`, `.toml`, `.yaml`, also under `.config/`, any case); every path compare in `gate-ratchet.sh` ignores case, so a case-variant `gate-baseline.txt` is judged; `changelog-check.sh` lists an edit to `changelog.d/README.md`; the seeded vitest ESLint config sets `vitest/valid-expect` to error, so `expect(x)` with no matcher fails lint.
- Adopted projects can baseline the bundle-size and licences gates: `--gate-baseline` records an over-budget bundle (gzip bytes) and the not-allowed licences found at adoption, and the gates then fail only on growth or a new finding. The gate baseline no longer records a dockerfile entry when hadolint is missing (it prints one NOTE instead). `check-licences` reads `Apache License 2.0` as Apache-2.0. The complexity-rule check accepts an eslint ignore that covers only harness-owned `.claude/**` paths. An adopted Python project's `.gitignore` gets `/dist/`, where `generate-sbom` writes.
- `scripts/gate-baselined.sh` is a closed command list: per tool, the launcher (`eslint`, `pnpm exec eslint`, `npx eslint`, `ruff` or `uv run ruff` with `check`, `tsc`, `pyright` or `python -I -m pyright`, the two check scripts, and `bash scripts/seeded-files.sh run <tool form> -- <paths>`), a short flag list and plain paths. A shell, an `env` prefix, a chained command, an unknown tool, or a flag that changes the exit code, quiet mode, output format or output file (`--exit-zero`, `-q`, `--quiet`, `--format`) is exit 2 and runs nothing, with or without a baseline file. The wrapper pins the output format itself, and a known tool that exits 0 with only unreadable lines fails.
- `gate-baseline.sh` judges a wired command's output with one verdict function for `run`, `run dry` and `apply`, at every exit code: a new finding fails even when the command exited 0. A new finding or an `error TSnnnn` line on stderr now fails too, while other stderr lines are still passed through. A script gate's harmless stderr line next to baselined findings no longer blocks the gate; empty output still fails.
- The seeded gates now read `.claude/gate-baseline.txt`: `lefthook.yml`, `.claude/ci-gates.sh`, the stack `check` scripts and the Python CI files call the new `scripts/gate-baselined.sh`, so lint, types, workflows and Dockerfile fail only on findings the baseline does not record. With no baseline file nothing changes. A baseline that cannot be read, or a missing reader script, is exit 2, never a skip.
- `gate-baseline.sh` moved into the shared template and is seeded by the manifest. `run` takes an optional gate, and an ESLint 8 project (`.eslintrc*`) is linted too. A baseline recorded in one folder matches in another.
- `gate-ratchet.sh` reports a malformed baseline as UNREADABLE (exit 2, no label waives it), and treats `scripts/gate-baselined.sh` as a guard file. The adopt and upgrade docs name the step.
- `scripts/gate-baselined.sh` no longer lets a failing gate pass unread. With a baseline it runs the wrapped command itself, with the command's own scope and flags (`ruff check src/ test/`, the Nest glob, lefthook `--fix {staged_files}`), and `gate-baseline.sh apply` only judges its output: a crash, or a failure with no readable finding, fails, and a recorded gate whose tool cannot be identified is exit 2. `harness-refresh.sh --gate-baseline` also copies the wrapper.
- `gate-baseline.sh apply` fails closed on a run that may be incomplete: only each tool's own finding exit codes (eslint, ruff, pyright and scripts 1; tsc 1 or 2) are judged, and any other code (a signal, 126, 127, 137, 139, 255) fails the gate with a message naming the code. Stdout is judged strictly, so a diagnostic line without a file position such as `error TS5083` fails; other stderr lines are passed through to the caller (a finding or `error TSnnnn` line on stderr is judged), and `gate-baseline.sh run` applies the same rule as `apply`.
- The seeded fastapi `check-test-count.sh` picks a python that starts (the project environment, then `python`, then `python3`) and prints how to create the environment when none does, instead of failing with "pyenv: python: command not found". The `check-licences.sh` and `generate-sbom.sh` message for a missing `py-env.py` now says to remove `pyproject.toml` or `requirements.txt` if it is stray, or restore the helper from the scaffold. `gen-pristine-hashes.sh` leaves out the retired `post-edit-typecheck.sh` and `subagent-stop.sh` rows, which `superseded-seeded.txt` already handles. The baseline tool-switch probes assert the refusal reason, and `test-harness-kit.sh` probes a fresh project before its first commit.
- The seeded ratchet reader now fails closed on a template-string substitution that holds a brace, bracket or backtick, so a computed key or rules object inside it is judged. The seeded comment gate now treats a `declare` const, let or var as a top-level declaration.
- `check-licences.sh` and `generate-sbom.sh` now say why `py-env.py` is needed when it is missing (a `pyproject.toml` or `requirements.txt` was found) and what to do (remove the stray file or add `py-env.py` back); the check still fails closed with exit 2. The long header comment in `check-exclude-reasons.sh` is wrapped.
- Seeded gate runner minors: `ci-gates.sh` accepts a base named `main`, `origin/main`, `refs/heads/main` or `refs/remotes/origin/main` without doubling the `origin/` prefix; a local `diffcover` run with no `diff-cover.txt` says the gate is fed by the CI diff-cover step and names the command that writes the input (CI wording and the fail-closed result are unchanged); the nestjs `contract` gate refuses a `dist/` that is missing or older than `src/`, `tsconfig*.json` or `nest-cli.json` (a stale build after a branch switch) and tells the user to rebuild. A source file deleted after the build is not detected.
- Seeded gate scripts no longer use here-string match tests, so a read-only temp folder cannot turn a failing gate into a pass. `verify-harness.sh` now fails naming any required gate whose `gates.txt` row is missing, and refuses a blank, missing or symlinked gate script; `ci-gates.sh` and the comment, duplicate-test and exclusion gates apply the same preflight, and the comment gate reads diffs that `.gitattributes` marks binary.
- The comment, duplicate-test, exclusion, workaround and review-record gates read every changed file whatever `.gitattributes` says (`-diff`, `binary`, `linguist-generated`) and fail when git reports a changed file as binary. A failing `git ls-files` now stops the gates with exit 2 instead of reading as an empty file list. The duplicate-test helper runs with `-I`, the four gates run only the python on the path and never a project `.venv`, and a tracked test symlink that points outside the project fails the duplicate-test gate. `protect-files.sh` no longer lists gate helper files by hand (the guarded list derives them), the seeded gate tests pin their fixture branch to `main`, and `remove-example` follows the nestjs e2e test comment layout.
- The seeded `.gitignore` of fastapi, nextjs and vite-react now ignores only the root `/dist/`, so a developer folder named `dist` under `src/` is no longer hidden from the git-based gates; day-one checks it on every stack.
- The golden store now refuses two seeded output paths, or two store files, that differ only in case (for example `README.md` and `readme.md`): `scripts/golden-store.py` exits 1 and names both paths when planning or loading, so a case-insensitive file system can no longer let one overwrite or hide the other. No seeded collision exists, so no golden changes
- Migrate: the compat `guard=` line no longer lists a guarded file that only HEAD still lists (a stale hook the adoption commit deletes), so one `regen-harness.sh` is right before and after the adoption commit and the first push is not refused with GUARD LINE WIDE.
- A seeded project no longer passes pre-push or CI when a committed change tampers with the harness (a deleted `lefthook.yml` is refused by CI only: lefthook cannot run without its config): `verify-harness.sh --base` runs the base commit's own copy against the merge base with the remote default branch (or the scaffold-time commit on a first push to an empty remote) and refuses a replaced `verify-harness.sh`, a deleted hook script or `lefthook.yml`, a rewritten CI file or an entry dropped from `.claude/harness.json`, unless `.claude/harness.json` records a newer harness refresh. The pre-push step is the seeded `scripts/check-harness-base.sh`. The pre-push `fail_text` now names both failure cases neutrally, and the documented limits are updated.
- The harness-live check no longer lets a `2>&1` inside the then-part of the seeded gitleaks guard pass the guard pattern and then get refused by the command check with a mismatched message; such a line now reads as not the guard and gets the normal result. The seeded form, which puts `2>&1` only in the `command -v` part, is unchanged.
- `harness-merge.sh` now warns when project code reads a line that replacing `.claude/verify-harness.sh` drops: each tracked file outside `.claude/` that reads a dropped `NAME=` line (for example a test that greps for `guard=`) is named with file and line, and the supported replacement (`gate-ratchet.sh --list-guarded HEAD`) is printed. Nothing is edited. Asking it to merge `.claude/hooks/stop-checks.sh` or `lefthook.yml` now refuses with the one supported step (diff, then take the template whole).
- A migrated project whose own test reads the 7.x `guard='<regex>'` line of `.claude/verify-harness.sh` now reaches a green first push with no hand edit to project code. When a dropped `guard=` line is read by a tracked file outside `.claude/`, `harness-merge.sh` adds one marked compat block to the merged file (`# begin templatecentral compat guard=` ... `# end templatecentral compat guard=`), and the human step `regen-harness.sh` rewrites its line from the new `verify-harness.sh --guard-line`, which escapes each file `gate-ratchet.sh --list-guarded` names, so the list still has one source. `verify-harness.sh` fails closed on a block that is malformed (a second `guard=` line, a missing or doubled marker, an empty value) or whose pattern misses any guarded file (`GUARD LINE SHORT`); a project with no block is not checked. Covered by `scripts/harness-compat-guard.test.sh`.
- Harden `harness-merge.sh` after review: the CHANGELOG.md refusal now wins over other messages, a failed sidecar delete is reported truthfully, CRLF files in `verify-harness.sh` merges are refused with the cause named, and a misplaced or repeated project line is refused.
- Replace the weak control cases in the merge tests with a naive `mv` control and add cases for CRLF, no trailing newline, paths with spaces, symlinks, unknown keys and repeat runs.
- `harness-merge.sh` drops a project hook entry for a retired seeded hook only when that file is the executed script (the command, or the script right after an interpreter); a project tool that merely names the retired path as an argument keeps its wiring.
- `block-no-verify.sh` now refuses the command with one line naming `node` or `python3` when that interpreter is missing, instead of letting it through. It also reads backslash-escaped tokens (`--no-ver\ify`), judges `xargs -I{} sh -c` text that names a hook bypass, and covers `doas`, `ionice` and `setsid` as wrappers.
- Migrate: the old hook manager's folder stays through the adoption change and is removed in its own change after the merge, so the documented removal no longer pushes the adoption past the change-size budget or adds a docs-check finding. While git tracks that folder, the compat `guard=` line of `verify-harness.sh` covers its files, so a project text check that exempts guarded files keeps passing.
- The fastapi importlinter baseline left out only a layer that imports a higher layer directly; it now leaves out every layer that reaches a higher one through any chain of packages under `src/`, so the first push cannot report a broken contract. A namespace package (no `__init__.py`) stays out of the contract and gets a NOTE; the limit is in the script header and `adopt-install.md`. The `test:ci:project` documentation and the `harness-live.sh` hint now say the project's own pipeline runs it and the seeded pre-push and CI do not.
- The gate ratchet now refuses a raised jscpd `minTokens` or `minLines` in any tracked `.jscpd.json` (raising the minimum clone size hides duplication); before, only `threshold` was tracked. The value is read with a strict JSON parse that fails closed (unreadable, never waived) on invalid JSON, a duplicate key, either key under a nested object, or a value that is not an integer of 1-9 digits. A key the merge base lacks counts as the jscpd default (50 and 5), and a deleted key falls back to it. The `allow-gate-change` label waives a raise like any other limit. Section (b) of the script header now names branch coverage floors too. Not caught, and documented: settings on the jscpd command line or in `package.json`, an added `ignore` entry (the exclude-reasons gate covers it), and a new `.jscpd.json` with no merge-base copy.
- The change-size gate weighs a tracked text file by the larger of its git line count and one line per 4 KiB of its changed lines (one huge line, CR-only line ends, a huge added line or a deleted huge file can no longer weigh 2 lines; a one-line edit to a large file still weighs 2), reads paths that start with `-` as files, and the Python CI templates install the unhashed dev requirements only after every gate that does not need them (secret scan, change size, bundle size, duplication) and flag bare `pip`, `pip3`, `pipx` and `uv pip`.
- The change-size gate reads every changed file name literally (`GIT_LITERAL_PATHSPECS=1`), so names such as `:(glob)x` or `:(top)y` no longer hide a large file or make git fail, and it stops with exit 2 when git counts lines for a path whose diff has no hunk; the comment-hygiene and changed-line coverage gates in `ci-gates.sh` read names literally too. The `-I` guard in the CI template test also flags path-prefixed `pip`, `pip3` and `python` (`$PWD/.venv/bin/pip`, `/usr/bin/pip`).
- The keyless gates count every file as the larger of its lines and size/4 KiB (a NUL-led or attribute-marked file cannot hide), the bundle gate fails on a missing or stack-less `harness.json` and builds fresh (`--build`, shared by lefthook and CI), the Python CI and gate scripts run isolated (`python -I`) and install dev requirements only after the licence and SBOM gates and then licence-check them, and the licence exceptions name each `lightningcss` binary.
- Keyless gates wiring: `check-change-size.sh` reads binary-ness from content and attributes at the merge base only, so a `.gitattributes` `-diff` or `binary` line in the change no longer hides lines; `py-env.py` runs with `python -I` from `check-licences.sh` and `generate-sbom.sh`, so no project `json.py`, `PYTHONPATH` or `PYTHONSTARTUP` runs inside the gate; a tracked `.venv` (or `VIRTUAL_ENV` folder) is refused by both gates and by the Python CI templates, which also create the venv with `--clear`; on pnpm projects the licence gate and the SBOM cover every dependency group, with six dev-tooling packages named per package in `licence-exceptions.txt` (SonarJS lint plugin and analyzer data LGPL-3.0-only, `eslint-plugin-no-unsanitized` and `axe-core` MPL-2.0, `lightningcss` and its platform binaries MPL-2.0); `check-bundle-size.sh` refuses a tracked `dist` or `.next`, takes the stack from `harness.json` (a browser stack with no config in the folder exits 2, not 0), refuses a duplicate budget line and names a carriage return (also in the ratchet's UNREADABLE line), and `ci-gates.sh bundle` deletes both folders before it builds; `verify-harness.sh` also requires the lists and `py-env.py` a gate reads as hashed entries, with a negative test for each; bundle budget parser tests cover duplicate keys, `key:`, `key=`, `+900`, `0x384`, `4e3`, CR, leading zero, a huge value, an empty file and no trailing newline for both the gate and the ratchet.
- The seeded dead-code gate no longer flips after a build that emits `.js` files beside the `.ts` sources (for example `tsc` with no `outDir`): knip resolves an extensionless import to the emitted `.js` first and reported the `.ts` as an unused file. `scripts/check-dead-code.sh` now hides gitignored `.js`, `.mjs`, `.cjs` and `.jsx` files that have a same-name TypeScript source while knip runs, and restores them after. A tracked `.js` and a `.js` with no `.ts` beside it are left alone, and a really unused `.ts` file is still reported.
- The seeded `knip.jsonc` of the Next.js, Vite + React and NestJS scaffolds now skips the mirrored `.claude/.harness-base/` copy, so the first `git push` no longer fails the `dead-code` step on it. The Next.js and Vite + React configs also keep the generated shadcn primitives under `src/components/ui/` out of the unused-file and unused-export findings, and Vite + React ignores `next-themes` and `@hookform/resolvers`, which only those primitives import.
- The v8 minors list is closed: every item was re-checked against main and the one still open was documentation only. The adoption note now says what happens to comments around a moved `auditConfig` block.
- The seeded ratchet and protect-files hook guard `layers.config.mjs` like the eslint config, so turning a layer rule off or editing the file is refused.
- The refresh raises any `package.json` range of a seeded package (lefthook, prettier, knip) whose floor is below the floor of the seeded template range, within the same major, and for lefthook also below the `min_version` of the seeded `lefthook.yml` (for example `^2.2.0` against 2.2.2); the version is read from the seeded files. A range that meets the floor stays and an absent one still gets the seeded range. The NEXT list names the `pnpm install` that follows, and `harness-live.sh` now fails (a `NOTE` on a first apply) when the installed lefthook is older than the `min_version` of `lefthook.yml`, with a fix hint, so the first commit after an adopt is no longer refused with `required lefthook version ... is higher than current`. Only a single `^`, `~`, `>=`, `=`, `v` or exact `X.Y.Z` range is judged; every other range and every other major stays as it is and prints a `NOTE` with the manual step. An unreadable `min_version` prints a `NOTE` and is not judged.
- Seeded `block-no-verify.sh` no longer lets a guarded command pass inside an interpreter or a blind shell: inline `python -c`, `node -e`, `perl -e`, `ruby -e`, `deno eval` code is scanned with the same checks as a shell command (`--no-verify`, `-n`, force-push, `core.hooksPath`, `LEFTHOOK`, secret-file names, recursive removal of a source directory); `| sh`, `bash <<<`, `bash <<EOF`, `sh -s`, `bash <(…)` and `source <(…)` are blocked; `sh -c "rm -rf src"` is now caught. Closed list of what stays open is in the hook header and `harness-kit-enforcement.md`.
- Seeded scripts that set `pipefail` no longer pipe into a reader that can quit early (`grep -q`, `head`, `awk` with `exit`): over 64 KB a real match read as no match, so `gate-ratchet.sh` reported "first adoption" and exited 0 in a repo with about 1,500 tracked files, and the supply-chain, workflow, workaround, commit-message and `ci-gates.sh` checks could miss a finding. Matches now read a here-string or a file; `gate-ratchet.sh` also ends with status 2 and a message when `git show`, `git ls-tree` or `awk` fails, instead of treating the failure as no result. `scripts/lint-skills.sh` fails a seeded pipefail script that pipes into an early-exit reader
- Migrate path, twelve defects. `harness-refresh.sh` replaces a file only when its sha256 is on `skills/migrate/general/pristine-hashes.txt` (hashes of files released plugin versions shipped, built at release time by `gen-pristine-hashes.sh`); the project's own `origin_hash` and `.harness-base` copy are rewritable and no longer count as proof. Every other changed file is MODIFIED with a `.templatecentral-new` file; a missing list means all MODIFIED, and projects seeded before 7.0.0 or from an unreleased build get sidecars. A second apply reports an identical sidecar as pending and never overwrites a different one (exit 1 either way), prints "version not bumped: N file(s) wait for merge" and does not touch the `AGENTS.md` marker. When `settings.json` is held back while new hooks or `verify-harness.sh` are written, it says which files wait, that the verifier and live check fail until the merge, and the next step. The plan notes a CI file, `lefthook.yml` or `sonar-project.properties` added next to the project's own CI or another hook manager. `harness-live.sh` ignores `<hook>.sh.templatecentral-new` and every FAIL line states its fix (lefthook: install it, then `lefthook install`). `defect-report.sh` and the checks find candidate files by content instead of a fixed path, say "no matching file found" instead of "not installed", and the `mongoose-init-*` checks report only when a `unique` index is in source. The migrate routing runs the refresh first when `.claude/harness.json` exists; `UPGRADE-NOTES.md` gives the malformed-JSON status per stack (FastAPI 422); `harness-refresh.md` says a refreshed project fails the content gates at first, the fix order, and that a refresh installs no git hooks. Tests: `harness-refresh.test.sh`, `harness-live.test.sh`, `defect-report.test.sh`. Still open outside this change: `regen-harness.sh` and the finalize re-baseline still rewrite `origin_hash` from the current file.
- Migrate path, pristine hashes and defect report scan. `gen-pristine-hashes.sh` now lists real destination paths (it derived them with a second hand-coded mapping, so CI files such as `.github/workflows/ci.yml` were listed under a tree name and always read as MODIFIED); `--check` fails when a listed path still carries a tree name, and a fully pristine project at 7.0.0 or 7.2.2 gets 17 or 18 REPLACE and 1 MODIFIED (`docs/CONSTITUTION.md`, a `__TC_` placeholder file). `defect-report.sh`: `redaction-tool-output` looks only at files under `.claude/hooks/`, so `tool_output` in an app file such as `public/vendor.js` is not reported; candidates are found with one `find` and `grep -l` per check instead of a process per file (4000 small files: 2m15s to 1.6s); a file with a line over 100000 characters is skipped with a stderr notice instead of being scanned in quadratic time; the prune list skips `.tox`, `site-packages` and any folder holding a `pyvenv.cfg`, and prunes `dist` and `build` at the project root only, so `src/build/db.ts` is scanned.
- Migrate path, defect report cost and refresh reasons. `defect-report.sh` computes whether the project declares a unique index once per run instead of rescanning every source file for each candidate (400 candidate files did not finish in 180 s; they now take about 7 s of CPU). A file with a line over 100000 characters is counted in the summary line (", N file(s) not scanned") and on stderr, and a run where it is the only candidate exits 2, like a file over 1 MB. A file name with a newline is counted once. The time-bound tests in `defect-report.test.sh` measure CPU time, not wall time, so a busy machine does not fail them. Every REPLACE reason in `harness-refresh.sh` now reads "identical to the file released in `<version>`". `gen-pristine-hashes.sh --check` also fails when a listed path is not a possible destination in any covered tag's manifest; the list is regenerated after each release tag exists.
- Migrate path, defect report edge cases. `defect-report.sh`: a candidate whose path has a newline and holds the check's text is scanned by its real path, so when it is the only candidate the run exits 2 like a file over 1 MB (it exited 0 before). A source file with a line over 100000 characters that stands in for a unique index is named on stderr. `has_long_line` stops the run when awk fails instead of reading it as "no long line". The 400-candidate CPU bound in `defect-report.test.sh` is 20 s.
- Seeded `scripts/check-docs.sh` false results: subscript and regex text (`arr[0](1)`, `[a-z](\d+)`), escaped brackets and unterminated links are no longer read as links; `name.md:3` is checked as a path (a target is skipped only as `scheme://`, `user@host:path`, `host:port`, or letters plus a colon and a non-digit such as `mailto:`, `slack:`, `vscode:`); `[Status]: Done` is not a reference definition; an indented line after a heading is indented code; a UTF-8 byte-order mark no longer hides the Contents heading; `path/to/...` and a whole `...` or `…`-ending path segment are examples; `[x]( missing.md )` is trimmed and checked; a finding shows at most 120 bytes of a target. Arguments now resolve against the caller's folder, absolute paths inside the project work, and a path outside it exits 2 with `outside the project: <path>`. The path rule is stated in the script header.
- `scripts/check-golden.sh` creates its scratch folder under `$TMPDIR`, as the other scripts do.
- `scaffold-verify.yml` prints the Claude result text when the agent step fails, so an `is_error: true` run names its cause instead of ending with no detail.
- `scaffold-verify.yml` now runs headless without reporting false deviations: the prompt supplies the scaffold Step 1 answers (including no plugin install, so the run leaves `~/.claude` alone) and takes the documented headless skip of the env-file copy.
- The four stack guides give the env-file copy a headless outcome (skip, continue, report) when the repo secret guard blocks it and no user can run the copy. `harness-kit-finalize.md` Step H does the same for the plugin install, and the guides' "not finished until Step H" line now reads "done or skipped". The interactive flow is unchanged.
- `scaffold-verify.yml` installs prettier into the FastAPI scaffold before the golden diff. That tree has no `node_modules`, so `check-golden.sh` could not format `AGENTS.md` and reported a mismatch.
- The first push of a harness refresh is no longer refused on a project seeded before the manifest recorded a `route` key (released versions up to 7.2.2): a base manifest with no `route` key at a version older than 8.0.0 is a legacy harness, and the refresh is granted on HEAD's `scaffold` or `adopt` route with every other refresh condition unchanged. A base route that is doubled, malformed or unknown is still refused. The base-tree lookup no longer misreads a large base tree as holding no harness when a caller runs under `pipefail`.
- The seeded licence exceptions list names import-linter and grimp (which report "BSD 2-Clause License") as per-package rows.
- A missing `tests/golden/line-budget.txt` at the merge base is now an error (exit 2) in `scripts/check-line-budget-frozen.sh`, not an initial capture that passes.
- The here-string lint reads no shell syntax any more: a seeded pipefail script or hook that has `<<<` on any line fails with its file and line, except a full-line comment or a row in the `HERE_STRING_ALLOW` list in `lint-skills.sh` (exact file and line text; a row that matches nothing fails too). It scans the seeded `.sh`, `.envsh`, `.yml` and `.yaml` files, so CI pipeline files that set pipefail are covered. A line is a comment only when it starts with `#` after spaces or tabs and the line before does not end in a backslash; Unicode blanks (U+00A0, U+2028, `\x85`, `\x1c`-`\x1f`) are not blanks to bash and no longer hide a here-string. Heredoc and arithmetic guessing is gone, so no shift, quote or heredoc form can hide a here-string. Files are read with their carriage returns kept and split on newline only, so a lone CR no longer ends a line (`grep -q x<CR># <<< "$v"` is a hit, bash runs it); a CRLF file still hits on a real `<<<` and stays clean on a real comment, and a backslash before CR still joins the next line.
- The seeded pipefail lint reads YAML script keys in every plain, quoted, anchored, tagged and CRLF form, and fails on a form it does not understand (flow mapping, alias, tab indent, multi-line quote, key with no value) instead of skipping the script.
- The live check's hint for a `pretest:ci` or `posttest:ci` script now matches the seeded design: move the project's test:ci work to `test:ci:project`, unchained by default, because only the project's own pipeline runs it. Chain it with `&& pnpm run test:ci:project` only for a tool the seeded test:ci does not run, such as jest or mocha. It no longer tells adopters to chain it as a rule. The hint for `precheck` and `postcheck` is unchanged.
- `check-supply-chain.sh` no longer reads a URL in a `pnpm-lock.yaml` `deprecated:` message as a registry host, so a lockfile pnpm wrote is not refused. Only a plain, quoted or block-scalar `deprecated:` value at 4 spaces inside the `packages:` section is skipped; every other line is scanned. A `deprecated:` value that starts with an anchor, alias, merge key, tag or flow collection, a line left inside an open flow collection or quote, and a backslash escape fail closed.
- The change-size gate no longer counts the standard generated lockfiles of an npm, yarn, bun, poetry, pipenv or pdm project (`package-lock.json`, `npm-shrinkwrap.json`, `yarn.lock`, `bun.lock`, `bun.lockb`, `poetry.lock`, `Pipfile.lock`, `pdm.lock`) in a granted adoption or refresh bootstrap, alongside `pnpm-lock.yaml` and `uv.lock`, and the seeded exclude file lists `npm-shrinkwrap.json`, `Pipfile.lock` and `pdm.lock` too. Matching is by exact name and, in the bootstrap, project root only, so `package-lock.json.bak` and `src/yarn.lock.ts` still count.
- Small test and tooling fixes: `scripts/merge-ready.sh` derives the repository instead of hard-coding it, the harness refresh names an unreadable `stack` value, `scripts/changelog-check.sh` quotes its fragment loops, and `scripts/harness-refresh-keys.test.sh` covers the generator's failure paths.
- `harness-merge.sh` takes a template path that `.claude/harness.json` does not record through one path for every such file (the old refusal said only "no safe merge"): a file equal to the template is recorded, an edited one is refused with the `diff` and take commands, and `--take-seeded` replaces it and adds the manifest row.
- `gate-baseline.sh` shows the tool's stderr for a tool that exits with code 2 or more and drops the pyright version notice from the findings, and the gate ratchet refuses growth of `.claude/gate-baseline.txt` (judged with the merge-base copy of `scripts/gate-baseline.sh`, which is itself content-frozen and protected from agent edits).
- `harness-refresh.sh --apply` now behaves on day two: the coverage floor and the `.env.example` names are set on the scaffold route as well as the adopt route; the run ends with the step to take before the first push (`--apply --allow-dirty --gate-baseline`, then `pnpm install` and `scripts/set-coverage-floor.sh` when the floor note appeared); a project that records `"ci": "external"` gets no CI template, no re-added workflow file and no missing-record failure, and `check-workflows.sh` passes with a note in that state; a project's own `CHANGELOG.md`, `vite.config.ts` and `vitest.config.*` are no longer reported `MODIFIED` or `GONE`; the `.claude/release-age-exclude.txt` record follows what the toolchain part wrote, so a second refresh changes nothing; the `AGENTS.md` line-1 schema marker is set to the value the templates ship on a complete run. The fastapi test `per-file-ignores` globs are added to a project's existing table, `src/components/ui` is recorded in the complexity allow-list instead of being flagged as project code, `knip.jsonc` is written in prettier's shape, and the `knip.jsonc: No such file or directory` line is gone from the first apply.
- Migrate route minors: a refused allow-list entry no longer deletes an untracked `.claude/complexity-ignore-allow.txt` that still holds the project's own comment; the `NEXT` line stops once `.claude/gate-baseline.txt` exists; stale `.env.example` names are listed, never deleted; base copies of retired hooks are removed with the hook; the apply output names the `"ci": "external"` step; the marker-less `AGENTS.md` tail NOTE names the exact line and marker lines; the refused `stop-checks.sh` / `lefthook.yml` merge text keeps the project's own jobs; the seeded changelog gate accepts only `changelog.d/<slug>.<category>.md`; the `REMOVABLE` gate-baseline list prints in full once per set; the manual ignore NOTE for seeded hooks no longer lists a hook the config already ignores in double quotes or one the project no longer has; known limits (coverage floor without `node_modules`, `0.0.0` partial manifest) are documented.
- `quality-baseline.sh` now measures the tests of a vitest project that has no coverage provider installed, records coverage as `n/a`, and lets `--compare` finish under the absent-tool rule. A real test failure still reads as failed.
- `gate-baseline.sh` reads ESLint through `-f json` and converts it to the stable one-line form, so it works on ESLint 8 and 9 and later. Output that cannot be parsed fails closed.
- `gate-baseline.sh` records messages with the project root and the absolute `node_modules/.pnpm` store prefix removed, so a baseline recorded on one machine matches on another and on CI. Entries are still keyed by file, rule, message, package version and count.
- `defect-report.sh` no longer calls a freshly seeded `.jscpd.json` an older template pattern. Framework-default and has-reason exclude lines are listed as allowed, and a real old pattern is still flagged.
- `defect-report.sh` reads `.jscpd.json` in a project without `typescript`, so a Python project no longer gets a "typescript is not installed" line for a JSON file.
- `gate-baseline.sh` strips only an absolute project root from a message, so a relative `-C` path keeps its text and a file name with a newline or a colon before a digit cannot forge a recorded finding.
- `quality-baseline.sh` finds the vitest coverage provider the way node resolves it, including a link, a hoisted package and a provider named in the config, so a doubtful case still asks for coverage.
- `agents-trim.sh` wraps an old templateCentral AGENTS.md tail that has no `templatecentral-tail` markers, so the trim reaches the lean size without a hand wrap. A tail is recognised only when its `## AI Harness` text is made of lines a release seeded (`superseded-agents-tail.txt`); any other tail stays as it is with a NOTE naming the foreign line.
  Any line inside the tail (wrapped or marked) that templateCentral did not write is moved above the block under `## Project notes kept from the old tail` and listed in the output, never overwritten.
- Seeded gates minors batch 4c: `check-workarounds.sh` skips the at-tip check only in a real pipeline (`GITHUB_ACTIONS=true` with a readable `GITHUB_EVENT_PATH`, or `TF_BUILD=True` with a numeric `BUILD_BUILDID`), so a local `CI=1` no longer turns it off; `gate-ratchet.sh` judges an escaped rule name with one rule that also catches a backtick-quoted key and no longer reports a ternary branch holding a backslash string as unreadable.
- The adopt check's jest floor reader fails closed when a stray backtick (as in a regex literal) leaves a template literal open at the end of `jest.config.*`, so floor text in a later comment no longer counts as a floor.
- Fix the jest coverage-floor check in the migrate live harness: backticks inside a regex literal no longer pair up as a template literal that hides a commented-out `coverageThreshold` from the comment scanner, so a floor that exists only in a comment no longer counts. Template literal bodies are now blanked, which fails closed.
- The harness-refresh test's `--check-shards` refuses more ways to end the run inside a group: exit or exec behind `command`, `builtin`, `time`, an assignment, a redirect or an empty expansion; `eval`; `kill` aimed at the shell itself (`$$`, `${$}`, `$BASHPID`, `0`); an ANSI-C or locale-quoted string (`$'...'`, `$"..."`); exit glued to an expansion (`${x}exit`, `$x"exit"`); and a quoted or escaped digit given to exec as a command (`exec "2">/dev/null`).
- Several smaller gaps in the seeded harness and its tests are closed: the gate-time budget hook never waits on a stdin that does not close, and its test now reaps every process it starts and fails if one survives; `scripts/set-coverage-floor.sh` reads a jest section in `package.json` and `jest.config.json` honestly, names the real limit in its messages, and ignores comment text when it looks for the insertion line; `harness-refresh.sh` stops on a repeated or non-plain `stack` key; the docs gate refuses a linked or empty baseline wrapper; the gate wrapper refuses control characters in a path word; the live harness check asks a jest `test:ci` line for a floor in `jest.config.*`; and the CI=none branch lint covers every form of a second early exit.
- Seeded shell gates, minors batch A. `verify-harness.sh` now asserts the four exclusion helper names are in the list it derives from the guarded files, strips the one backslash marker `shasum` puts on a hash for a path that holds a backslash, counts a gate file that holds only whitespace and NUL bytes as blank (a script of NULs does nothing yet exits 0), now names the four exclusion helper files in the gate itself so a shrunk guarded list cannot drop one, and names an unreadable manifest file in its exit 2 message.
- The duplicate-test and exclusion gates (`check-duplicate-tests.sh`, `check-exclude-rules.sh`, `check-exclude-reasons.sh`) exit with an error when `awk` fails while they read the file list, where an unchecked command substitution used to turn a failed `awk` into an empty list and a pass. `check-exclude-rules.sh` and its migrate copy explain why its Python rule differs from the TOML reader the other gates need.
- `check-licences.sh` and `generate-sbom.sh` accept a project Python only when `bin/python` is an executable regular file, a `pyvenv.cfg` sits beside `bin/`, and a probe run of that interpreter reports `sys.prefix` different from `sys.base_prefix`. This rejects an interpreter without a real environment marker or with a failing probe; it is not proof against a planted program that answers the probe.
- The Next.js template tests drop redundant lines, which gives the test-to-source ratio at least 15 lines of headroom under the day-one limit of 33.5, and the component test pins its `aria-describedby` and `rel` assertions to the element that owns them.
- Seeded Python helpers `py-env.py`, `check-comments.py`, `check-exclude-reasons.py` and `duplicate_tests_py.py` are split into small pure functions so every function stays at cognitive complexity 15 or lower (Sonar S3776); output and exit codes are unchanged, proven by the characterisation section of `scripts/seeded-comments.test.sh`, which replays about 1,600 stored cases recorded from the helpers before the split.
- The `check-duplicate-tests` parse-error message names the `python3` the gate resolves from the path, not a project `.venv` it never uses.
- The `block-no-verify.sh` test now also requires both hook copies to list the same wrapper names, and reads the wrapper names (`sudo`, `doas`, `env`, `xargs`, `uv run` and the rest) from each hook file and checks that every one is blocked when it hides a blind shell, so deleting a name from the list fails the suite; an empty or short read fails too.
- The seeded `pipefail` reader check no longer fails open on a carriage return. A lone CR is a word character to bash, not a line break, so it can no longer turn a following `#` into a comment that hides `| grep -q`; a CRLF file is judged exactly like the same file with LF endings.
- The CPU figures in the `block-no-verify.sh` header comment now read "under 1.5 CPU seconds at 17 KB, under 2 at 70 KB" (and under 1.5 for the worst 3.8 KB wrapper), replacing the earlier figures that understated what was measured.
- `scripts/defect-report.test.sh` now tests its CPU meter first: it must return a non-negative integer and read a busy child strictly above a no-op child.
- Two repo test files are tighter. The case-in-substitution guard in `seeded-gates.test.sh` keeps its nesting depth past a quoted case pattern that holds a space, where it used to lose depth and miss a later unparenthesised case in the same substitution. The `has_text` helper in `seeded-exclude-reasons.test.sh` is now an explicit fixed-string match, so a needle that starts with a dash or holds a regex character cannot change the result.
- The exclusion-audit test that runs the report with no node now keeps `git` on its scratch PATH and also fails on a "command not found" line, so it cannot pass for a missing-tool reason. The defect-report test for `tool_output` in app files now also checks the report reached its summary, so an aborted run no longer passes the "not reported" check. The seeded `block-no-verify` hook header no longer quotes CPU figures that no test enforces, and its changelog fragment matches.
- The Python helper characterisation driver now reports how many cases it ran and how many it skipped for root, by name, and the suite asserts ran plus skipped equals 1590, with none skipped for a normal user and exactly the 10 `unread` cases skipped for root
- The characterisation driver bounds each in-process case (`CHAR_CASE_SECONDS`, default 30), reports a timed-out case as `TIMEOUT` and counts it as differing, and removes its scratch folder on every exit path including a crash, a timeout and SIGTERM
- Traceback normalisation in the characterisation driver is narrower: stdout is compared whole and only the frame lines between the Traceback header and the final exception line are collapsed on stderr, so a helper that prints extra output before a crash now differs; the 8 affected stored cases were re-recorded from the helpers at `42f26944`
- The exclusion audit suite derives the expected sync-check count from the same pair list its loop uses, and an emptied list now fails
- The characterisation driver drops a dead `match` source branch, the suite asserts the current hint wording, and the subprocess launcher now takes its fake distribution and `tomllib` stubs from the driver source instead of a copy
- The exclusion audit suite now also fails an empty scanner list: it asserts the list is not empty, and a negative test runs the same check with the list emptied and expects a failure
- The characterisation driver restores the previous SIGALRM handler after each case, ends a case whose timeout fires while the driver handles a helper's exit, and stops the whole run with a `TIMEOUT <case>` line and exit 3 when a case keeps swallowing the timeout
- The characterisation driver takes `--only <case key>`, so its own tests run one named case and no longer depend on how fast the other cases run, and it kills a running subprocess-mode child on SIGTERM
- The fake distributions in the characterisation corpus now carry `requires`, so the `py-env.py` sbom cases exercise the success path and the unwritable-output path; the 7 affected stored cases were re-recorded from the helpers at `42f26944`
- The characterisation driver stops its timer before it cleans up when it ends a run on a swallowed timeout, so the `TIMEOUT` line appears once; `--only` without a key, or with a key that names no case, now exits non-zero with a message; the suite checks both, checks that the alarm handler present before a case is the one present after it, and checks the SIGTERM child by its own process id instead of a process listing
- The plugin's own CI runs actionlint 1.7.12 over `.github/workflows/*.yml`, pinned by a sha256 checksum that is checked before the download runs.
- The ecosystem refresh workflow writes its changelog fragment without a shell lint warning (same text), and `scripts/run-gates.map` lists the new `eslint-effective.test.sh` gate.
- The seeded `block-no-verify` hook header quotes no CPU figures, and the one CPU bound a test enforces is in `scripts/test-harness-kit.sh`, where both hooks answer a 13 KB nested wrapper in at most 2 CPU seconds; this corrects the earlier note that said a test enforces no bound.
- Minors batch: `check-env-example.sh` lists every missing key as a paste-ready `KEY=` block and skips a `coverage` directory in its outside-source scan; `check-mutation-diff.sh` uses the shared missing-base wording; the stack `.prettierignore` files cover the Azure pipeline files; the Next.js render test asserts a distinctive Solid child text; three docs corrections (README structure claim, gitleaks note, no-marker copy caveats).
- `scripts/defect-report.test.sh` records a non-numeric CPU meter read as a failure and still prints its summary and exits 1, and its EXIT trap turns a zero exit without a finished run into 1, because bash 3.2 exits 0 when an arithmetic abort stops the script.
- The seeded `seeded-files.sh run` now exits 2 when no path follows the double dash, so an empty file list can no longer pass the lint hook without running the tool; a list that is all hash-verified seeded files still exits 0.
- The seeded `docs/harness.md` says that a staged file name holding `; | & < > $`, a backtick or a leading `-` fails the lint hook.
- `scripts/run-gates.sh` takes an opt-in `--jobs N` that runs gate rows in parallel with the same verdict as the serial run; a row with no recorded result counts as a failure.
- Seeded harness reference: a line on project own guards in `.claude/hooks/local/` (never overwritten by re-sync); the PostToolUse type-check wording matches the AGENTS.md tail. Test scripts `check-golden.test.sh` and `extract-fences.test.sh` source the shared assertion helper and check it before creating their scratch folder.
- `CONTRIBUTING.md` names the seeded threshold files, and `skills/CONVENTIONS.md` records that `# tc-only` and `# tc-end` are reserved marker lines.
- The mutation-testing Step 7 wording names the GitHub Actions and Azure Pipelines call separately.
- `scripts/measure-outcomes.sh` and the exclusion fixtures README no longer mention the retired `NOSONAR` marker.
- Test probes added for a malformed marker with a tab or trailing space, an empty `lib.sh`, the `sonarjs` preset turned off and a failing `gen-pristine-hashes.sh` run; `seeded-gates.test.sh` no longer calls an undefined helper.
- `gen-pristine-hashes.sh` hashes each pre-7 kit block on its own and writes the row with that block's own label, so a block with no body can no longer shift the rows after it; a test with an empty block covers it
- `check-env-example.sh` computes the missing keys once, and its paste block names an optional key as `# NAME=` like its other messages
- The seeded Stop hook deletes block-budget counters older than a day when it writes a counter, so the shared `nosession` count and counters of finished sessions no longer pile up or carry over; the TS and Python hooks share the same logic
- `seeded-py-sonar.test.sh` proves that a `# noqa: C901` or a bare `# noqa` does not hide a function over the cognitive-complexity limit from `check-py-sonar.sh`
- Review minors: the plan-less vitest shard command is checked for both coverage-threshold flags in the GitHub and Azure templates, the seeded Stop hook header documents the day-old counter prune, the harness refresh keeps the release-age allow-list SAME with no released-hash list (test and comment), and the docs-only classifier is probed on a lone `docs/` file and a lone changelog fragment.
- Review minors batch: `refresh-toolchain.sh` leaves an unparseable `package.json` untouched with a NOTE and exits 0 instead of failing the toolchain part; it keeps the order of the project's devDependencies and appends new keys instead of re-sorting them; it adds `.claude/.harness-base` to the pyright exclude. The docs-only CI test now probes `EXAMPLES.md`, `AGENTS.md` and skills markdown, not only `README.md`.
- The refresh and adopt routes no longer append an env placeholder through a directory symlink that points outside the project, `harness-live.sh` accepts a `tsc -p` typecheck gate written with tabs or several spaces, and a mislabelled case in the change-size deletion test now says D6.
- The adopt test script now scaffolds each stack into an empty folder, and a failed scaffold step in `scaffold()` or `nb_scaffold()` counts as a failure. It rejects an empty `--unit`, a repeated `--unit` name no longer breaks its unit count, and `--shard 01/10` with a leading zero exits 2.
- `seeded-boundaries.test.sh --stack` takes one exact stack name, so a value holding two names exits 2. Its wiring test now also requires each stack's job to be in the `all-checks` needs list and to have no `if` or `continue-on-error`, on the job or the step. It fails with a message naming PyYAML when no python3 has it.
- `check-contract.sh` reads the base from `git config templatecentral.base` like the other seeded gates, so a project whose base is `develop` no longer fails with `base ref 'origin/main' not found`; `harness-merge.sh` ends a dropped-lines list longer than 20 with an "and N more line(s) not shown" line, and documents why a re-baselined `.claude/verify-harness.sh` is replaced.
- Adopt refresh keeps lint-staged when GitLab, Jenkins, CircleCI or Bitbucket pipelines run it and no longer adds an empty `scripts` object to package.json; the seeded python pre-commit ruff autofix prints every fix (`--show-fixes`); harness-merge computes the dropped-line count once; the `templatecentral.base` contract test now fails if the base falls back to origin/main.
- Refresh and adopt review minors: the `tcConfig` eslint anchor now fails closed when the `const tcConfig = [` line sits inside a comment, string or template literal; a `lint` script split by tabs or runs of spaces is rewired like a plain one; a `pnpm-workspace.yaml.tc-bak` left by a run that stopped before the split is kept and the rerun finishes (a different `.tc-bak` still stops the step with a clear message), and stale `.tc-new` temp files are removed; an env placeholder path with a space is written whole and a path with a `..` segment is refused with a message instead of skipped silently.
- `check-complexity-rule.sh` keeps its embedded Node script in a quoted heredoc instead of single quotes, so shellcheck 0.12.0 reports no info finding on it. `scripts/ci-docs-only.test.sh` now asserts the doc-sync failure message for a dropped `add` capability, and its cleanup restores write permission before it removes the temp dir.
- The seeded mutation gate prints its CPU-cap message on Linux too: a tool the kernel kills with exit 137 after it used its whole allowance is reported as the cap, and any other early kill stays a plain failure.
- The mutation gate compares the CPU a killed tool used with its allowance in hundredths of a second (rounded, so float noise such as 0.29 s is not read as 0.28 s), so a tool killed after a fraction of the allowance is no longer reported as the cap.
- The seeded mutation gate no longer fails on mutmut mutants of modules the change did not touch: `mutmut results` lists every module it has mutated, and only the modules the change touched are judged.
- The seeded NestJS lint config no longer ignores `layers.config.mjs`: the file is plain ES-module data and is now linted like the rest of the project, in a closing block that lints plain script files without type information. The ignore list keeps exact paths only and the exclusion count is back within its cap.
- The sonar-parity check accepts `tseslint.configs.disableTypeChecked` only as a spread inside an object block whose literal `files` list does not cover the stack's source extensions. Any other use, such as a bare array element, `extends`, a variable `files` list or a later spread, fails closed.
- The seeded NestJS lint now reports an error for any `.mts`, `.cts`, `.tsx`, `.jsx`, `.mjs`, `.cjs` or `.js` file under `src/` or `test/` (only `.ts` is allowed), and `npm run lint` and `npm run check` visit those files, so a script or alternate-extension file cannot sit outside the layer rules. The sonar-parity check rejects a `disableTypeChecked` block that covers `.mts`, `.cts` or `.tsx` for NestJS.
- The nestjs scaffold boots its e2e test through `createApp()` and drops a redundant `resolveTrustProxy` table (the `TRUST_PROXY` test covers it), taking the bare test ratio from 33.80 to 29.86 per 100 source lines against the unchanged limit of 35.
- A stock create-next-app project adopted through migrate now passes `pnpm run check` on a clean checkout and in CI: the baselined type check (`gate-baselined.sh types` and the baseline recorder) runs `next typegen` first when the project has a `next.config.*` and Next installed, so the generated `LayoutProps` and route types exist without a build (scaffolded Next.js projects get the same). The adopt part adds `coverage/**` to the global ignores of the `eslint.config.mjs` it edits, so `eslint .` no longer lints the coverage report, and appends `!.env.example` to `.gitignore` when the project's patterns (create-next-app's `.env*`) ignore `.env.example`, so the file the env-example gate needs can be committed.
- The nextjs scaffold merges its component render tests into one render per component, taking the bare test ratio from 34.73 to 32.90 per 100 source lines against the unchanged limit of 35.
- Seeded `check-duplicate-tests.sh` now also refuses, on the Python stack, a pytest or unittest test that holds no accepted assertion (new helper `assertless_tests_py.py`, standard library only, no off-switch), so a test that runs code and asserts nothing no longer passes the commit, push and CI gates.
- On the first push of a project to a new empty remote (no `origin/main`), the seeded review gate, `check-comments.sh` and `check-contract.sh` judge the whole pushed content against the empty tree instead of exiting on a missing base or judging nothing. `record-review.sh --prepare` writes the full diff with `base=empty-tree`; `check-comments.sh` judges every tracked source file; `check-contract.sh` skips only the changed-generator rule, which has nothing to compare. A base that may exist but is not here (upstream still set, other remote-tracking refs, shallow clone, CI) still fails, `BASE_REF` is refused on a first push, and `TC_REVIEW_BASE=empty-tree` is reserved.
- Behaviour change: `check-contract.sh` with no argument and no `GATE_BASE`, when `origin/main` is missing or has no merge base with HEAD and this is not a first push, exits 2 with the supported ways to name the base (the argument or `GATE_BASE`); before, the local run skipped the changed-generator rule. An explicit argument or `GATE_BASE` that does not resolve still skips locally.
- The review, comments, contract, mutation-diff, workarounds and ratchet gates resolve the default base through `refs/remotes/origin/...`, so a local branch or tag named `origin/main` is never taken for the remote base. Still not caught: a remote-tracking ref written by hand that points at an earlier commit of the same history (an intermediate commit, or an `origin/HEAD` symref that points at such a ref) cannot be told from a fetched one, so it narrows the diff to the commits after it. A hand-written ref at HEAD itself is caught: the comments gate judges the whole content outside CI, and the workarounds gate does so in CI and outside it, when the base, given by argument, by `BASE_REF` or found by default, stands at the pushed commit.
- `check-change-size.sh`, `gate-ratchet.sh`, `gate-baseline.sh growth` and `check-comments.sh` now also read `origin/main` and `origin/master` as `refs/remotes/...` when they are given as an argument or default, so a tag or local branch of that name cannot stand in for the remote base and empty the measured change.
- `check-workarounds.sh` no longer takes a local branch `main` or `master` as its base: it resolves only `@{upstream}`, `refs/remotes/origin/HEAD`, `origin/main` and `origin/master` as remote-tracking refs, maps an explicit `origin/main` argument to `refs/remotes/...`, and judges the whole content when no base resolves. `check-comments.sh` drops the same local fallback. `check-shared-gates.sh`, `.claude/ci-gates.sh` and the three seeded CI files qualify the base as `refs/remotes/...`, so a tag or local branch cannot stand in for it. `check-review-record.sh --seeded-paths` reads the stack from the committed `.claude/harness.json` at HEAD, the same source the first-push judging uses.
- One closed allow-list of bases in `check-workarounds.sh`, `check-comments.sh`, `check-review-record.sh` and `.claude/ci-gates.sh`: a base counts only when it resolves as a fully qualified `refs/remotes/origin/<branch>` ref. Every `origin/<branch>` input, not only `origin/main` and `origin/master`, is mapped to that ref, so a tag named `origin/develop` cannot stand in for the base of a pull request that targets `develop`. A local branch, a tag, `HEAD`, a `refs/heads/...` name or a bare sha given as an argument is refused (exit 1 or 2), and `ci-gates.sh` passes the full `refs/remotes/...` ref to the gates.
- `check-comments.sh` no longer trusts `BASE_REF` outside CI: it must name an `origin/<branch>` remote-tracking ref, or the run is refused. `BASE_REF=HEAD` no longer gives an empty diff. A remote-tracking candidate that stands at HEAD is skipped as `check-workarounds.sh` does, and when every candidate stands at HEAD the whole content is judged. An explicit base (argument or `BASE_REF`) that stands at HEAD takes the same whole-content path outside CI.
- `check-workarounds.sh` takes `@{upstream}` only when it resolves to a `refs/remotes/origin/...` ref, so an upstream set to a local branch (`branch.<x>.remote` is `.`) is ignored and the whole content is judged.
- `check-workarounds.sh` takes a bare sha base only from its own `--pre-push` route, which marks the child call with its process id; a sha passed by hand, with or without a tip, is refused. An explicit `origin/<branch>` base that stands at the pushed commit judges the whole content instead of an empty diff.
- A project with no CI file (adopted, or scaffolded with no CI host) no longer fails the duplication and changed-line coverage pre-push checks forever: `check-shared-gates.sh` reads the `DIFF_COVER_VERSION`, `JSCPD_VERSION` and diff-cover floor from the seeded `.claude/ci-gates.sh`, after its hash matches `.claude/harness.json`. A CI file that exists is still read alone and strictly, and the seeded CI templates are tested to equal the `ci-gates.sh` values.
- Seeded pipefail scripts and hooks no longer test a match through a here-string, which reads nothing when `TMPDIR` is unwritable or full; `lint-skills.sh` now fails on one.
- `/tc-audit` implementation notes no longer list `NOSONAR` among the suppressions the outcome scan counts; the seeded harness dropped that marker.
- Seeded `user-prompt-guard` (both runtimes) now blocks when stdin is not a JSON object with a string `prompt`, instead of failing open.
  The Claude Code `block-no-verify.sh` and the shared adapter core now block the same env names: `LEFTHOOK=0`, `LEFTHOOK_SKIP`, `LEFTHOOK_EXCLUDE`, `GIT_CONFIG_COUNT`, `GIT_CONFIG_PARAMETERS`.
  `ci-gates.sh diffcover` skips with a note when no base ref is fetchable locally (still fails in CI), and the nestjs `contract` gate says "Run pnpm build" when `dist/` is missing or stale.
- `set-coverage-floor.sh` reads the line coverage from the coverage JSON with node or python (`total.lines.pct`, `totals.percent_covered`) instead of one exact byte layout, so a pretty-printed vitest summary works. `gate-baseline.sh` reads the ruff 0.16 summary lines (hidden unsafe fixes, "No fixes available", "N fixed, M remaining"); an unknown summary line still fails.
- The pnpm install retry helper streams pnpm output live (shown once), returns its exit code under a caller's `set -e`, and removes its temp file on every exit path including an interrupt.
- Preflight and CI now run actionlint over `.github/workflows/*.yaml` as well as `*.yml`, and a preflight test proves that an actionlint finding fails preflight.
- Seeded pre-push and gate scripts: the diff base is `git config templatecentral.base`, then origin/HEAD, origin/main, origin/master, and a push with no readable base stops with one message naming `git config templatecentral.base origin/<branch>`. The seeded `lefthook.yml` pins `min_version: 2.2.2`, because older lefthook ran `git diff HEAD main` and died with `fatal: bad revision 'main'`. The harness-base job is a plain-named wrapper, `.lefthook/pre-push/harness-base`, so its label reads `harness-base` and its line prints once. `_tmp_*` is ignored by prettier (pnpm audit leaves one in the project root), and a guard test fails on any seeded script that makes a temp file in the working folder. `check-env-example.sh` reads the settings files in one pass. A missing hadolint NOTE and the Dockerfile CI failure name the exact `gate-baseline.sh run record dockerfile` command, the docs baseline names `gate-baseline.sh run prune <gate>`, a hand-run `check-comments.sh` says it judges the whole tree, and the test-count text says no hook raises the baseline. CONSTITUTION says the protected-branch commit rule is a team rule the hooks do not enforce.
- The seeded pre-push verify job now reads the pushed ref lines (`use_stdin: true`) and sorts each into update, new branch or delete, failing closed on any other line. A push that only deletes remote refs (`git push origin :branch`) prints one note and skips the verify and coverage steps; a push that mixes a delete with a content ref still runs every check. A new branch pushed to a remote that lists no branch runs the full suite, never the related run (`TC_FORCE_FULL=1` for `check-affected-tests.sh`). A manual run with no stdin lines also runs the full suite. `use_stdin` is allowed by `check-lefthook-gates.py` only as `use_stdin: true` on the pre-push `verify` job. `docs/harness.md` states the forms and the limits, including the diff gates that still skip on a first push (CI is the backstop).
- Pristine list: a released template with `# tc-only` blocks is now listed once per stack it is stripped for, instead of by its raw bytes, so a fresh scaffold's copy of such a file is recognised as unmodified and refreshed.
- A harness refresh now recognises a seeded file whose bytes match any released version, not only 7.0.0 and later. `gen-pristine-hashes.sh` also reads the harness kit documents of the releases before the manifest (5.x and 6.x), so `harness-merge.sh` replaces an unedited older `verify-harness.sh` and the refresh replaces an unedited older `session-context.sh` instead of holding them as edited. Retired hooks (`post-edit-typecheck.sh`, `subagent-stop.sh`, `post-tool-failure.sh`) are removed with their manifest row and base copy whichever release seeded them: the generator writes every released body of a retired path into `superseded-seeded.txt`, and `--check` fails when those rows are out of date.
- `harness-refresh` no longer lists the stack-written `scripts/export-openapi.*` as GONE, and keeps a CONSTITUTION whose `[Fill in:]` lines you filled in (no `--keep` needed).
  A fresh scaffold is now a refresh no-op: the vite-react eslint config already covers `.js`/`.mjs` complexity, and the fastapi `pyrightconfig.json` already carries the seeded exclude list.
  The seeded `post-edit-comment-check` flags `TODO(JIRA-123)`, `user-prompt-guard` blocks a `password: <8+ characters with a digit>` assignment, and the FastAPI scaffold guide sets the project name and version in `.env.example`.
  `docs/harness.md` documents that pre-commit does not typecheck and how to clear stale `.next/types` or `dist/`.
- Python stack: git hooks no longer pass silently after the project folder moves or the virtual environment is recreated. A new seeded `scripts/hook-shim.sh` installs the hooks and makes each one refuse with a repair message when its lefthook runner is gone; pre-commit, pre-push and the session-start hook run its check.
- A migrated FastAPI project with an unhashed `requirements.txt` now gets a complete fix path: the `harness-live.sh` `FAIL requirements.txt hashes` line (still a FAIL) and the `check-licences.sh` refusal print the exact command that creates `requirements.in` from the current requirements when it is missing, the `uv pip compile requirements.in --universal --generate-hashes -o requirements.txt` step, and the Dockerfile `pip install --require-hashes -r requirements.txt` step; `harness-refresh.md` lists the same steps.
- An adopted python project whose imports resolve only from a subfolder (tests run as `cd src && pytest`) declares it once as `[tool.pytest.ini_options] pythonpath = ["src"]` in `pyproject.toml`; the seeded `run-verify.sh` and `set-coverage-floor.sh` export it as `PYTHONPATH`, and when an import fails they name the setting. The scaffold layout is unchanged.
- A fastapi project adopted or refreshed with `--gate-baseline` records its legacy `py-sonar` findings (complexity and duplicate literals, per file) so only new ones fail the pre-push, and `check-py-sonar.sh` accepts the ruff rules in `select` or `extend-select` and exits 2 on a missing rule so no baseline forgives it. The refresh now adds `import-linter`, `vulture` and `complexipy` to `requirements-dev.txt` with the template pins, writes the seeded ruff rule set, tidy-imports and pylint settings, pytest `pythonpath` and `[tool.vulture]` where the project has none, and writes `pyrightconfig.json` from a `[tool.pyright]` table.
- An adopted fastapi project whose tests live in `src/tests/` is no longer blocked by `scripts/py-test-dirs.sh`: `src/tests/` joins `test/` and `tests/` as the third exact test root (printed last). A symlinked `src/tests` or a symlinked `src` still fails, and a deeper folder such as `src/app/tests/` is not a root. Covered by `scripts/seeded-py-test-dirs.test.sh`.
- An adopted fastapi project whose tests live in `tests/` can push: the pre-push `verify` and both Python CI files no longer hard-code `test/` for `ruff check` and `pytest`. A new seeded `scripts/py-test-dirs.sh` resolves the folders from the closed list `test/`, `tests/` (both when both exist) and fails with one line naming the fix when neither exists, a folder holds no `test_*.py` or `*_test.py` regular file, or a folder is a symlink or a file. Lint and test use the same set; no threshold, coverage floor or timeout changes, and a fresh scaffold still uses `test/`. Covered by `scripts/seeded-py-test-dirs.test.sh`.
- Seeded gate wrappers (check-comments, check-duplicate-tests, check-exclude-reasons, check-licences, generate-sbom) require a language helper only when the gate's own scan holds files of that language. A missing, empty or symlinked helper for a language in the scan exits 2 with the helper's name. Neutral helpers stay always required.
- Language-specific seeded helpers ship only with the stacks that use them: Python helpers (`check-comments.py`, `duplicate_tests_py.py`, `assertless_tests_py.py`, `py-env.py`) on fastapi, TypeScript helpers (`check-comments.mjs`, `check-exclude-reasons.mjs`, `duplicate-tests-ts.mjs`) on nestjs, nextjs and vite-react. `check-exclude-reasons.py` stays on every stack because it reads TOML, INI and `.jscpd.json` configs. `verify-harness` checks the need list for the project's stack.
- The seeded `gate-ratchet.sh` fails closed when the merge-base `.jscpd.json` cannot be read exactly (a BOM, invalid JSON, a duplicate key, a nested key or a non-integer `minTokens` or `minLines`). It reports `UNREADABLE BASE` and exits 1 instead of skipping the key, so a raise can no longer pass behind a broken base copy.
- The seeded boundary tests name each case before it runs, run every helper, ratchet, eslint and tsc call with no stdin and a CPU limit, and fail with a named message when a limit is hit.
- The seeded boundary tests run the four stacks at the same time, each in its own scratch folder with its own output and count, and print each stack in a fixed order, so the step stays inside the CI job limit.
- The seeded boundary tests fail the run when a stack fails, dies before it writes its count, is killed by a signal, ends with a non-zero status (a missing function or an early return), passes no case without being skipped, or writes a count that is not two whole numbers; the stacks are stopped when the run is interrupted or terminated.
- The seeded gate ratchet vouches for a gate helper only on a manifest row of exactly hash and path, and the adoption bootstrap refuses a manifest path with a control character, so a tab-named copy can no longer stand in for a tampered helper.
- Seeded `gate-ratchet.sh` now flags any change to `scripts/gate-baselined.sh`, and baselines only a top-level eslint `{ignores}` object as a global ignore (an `ignores` inside a file-scoped object is scoped). `check-py-sonar.sh` walks `src/` for nested ruff configs without skipping `venv`, `node_modules`, `site-packages` and cache folders.
- `verify-harness.sh` now reads the project stack from HEAD's `harness.json` only, and only when it holds exactly one `"stack"` key: a committed deletion of the manifest plus a working-tree `"stack":"nextjs"`, two `"stack"` keys, or a minified manifest now use the strict all-stack need list instead of dropping `export-openapi`
- README proof counts are refreshed from fresh runs on the 8.0.0 tree: harness kit 1376, OpenCode hook matrix 152, repo guard 131, template copy 1643.
- `harness-refresh.sh --apply` now runs the adopt part (`tc-copy.sh TC_PART=adopt`) on an adopted project. `.claude/harness.json` records `"route": "adopt"` (the manifest step takes `TC_ROUTE`, set to `adopt` by migrate Phase 4), so a refresh no longer leaves an adopted project's `.gitignore`, `.prettierignore`, `jscpd` and fastapi dev-tool lines at the old version. A manifest with no readable route fails closed (dry run exit 1, `--apply` exit 2, nothing written) until `--route adopt|scaffold` names it.
- The first push after `templatecentral:migrate` now passes the change-size and gate-ratchet gates on the refresh route too: a harness upgrade (same route, strictly newer version, every seeded file matching its hash) gets the bootstrap, and a granted bootstrap push no longer counts the project-root `pnpm-lock.yaml` and `uv.lock` (the lockfiles the supply-chain gate reads). Every refusal prints `adoption bootstrap: not granted: <reason>`.
- `harness-refresh.sh --apply` on an adopted project now adds the complexity rule: `eslint-plugin-sonarjs` and `sonarjs/cognitive-complexity` at 15 on the TypeScript stacks, ruff `C901` and `max-complexity = 15` on fastapi. It edits only a closed config shape and prints the manual step otherwise.
- `harness-refresh.sh` converges to `state: current` on the documented steps: `--keep <path>` is the named way to keep a project file (docs and the partial message say so), and `.claude/release-age-exclude.txt` is read as a project-owned allow-list, so the entries the refresh records no longer flag it MODIFIED on the next apply.
- `harness-refresh.sh --apply` converges in at most two runs: an unedited older `docs/CONSTITUTION.md` is replaced with your placeholder values kept, a file you settle after its `.templatecentral-new` sidecar is recorded in `.claude/harness-reviewed.txt` and stays settled, and a manifest with no route is inferred from the seeded stack guide or the adoption record (otherwise both exact commands are printed). `harness-merge.sh` replaces an unedited older `.claude/verify-harness.sh`.
- The harness refresh no longer ends in hand steps for four common project shapes. `harness-merge.sh` replaces a `.claude/verify-harness.sh` that equals the copy `.claude/harness.json` records as seeded, and lists the old lines the template does not hold. It drops the settings entry of a retired hook that equals its recorded copy and says why when it keeps one. The toolchain part narrows an eslint ignore of `.claude/hooks/**` to the seeded hooks so project hooks stay linted, and records vendored or static ignores such as `public` in `.claude/complexity-ignore-allow.txt`. When it moves a project off its old hook manager it also removes `lint-staged` if nothing else runs it, and lists the doc lines that still name the old manager.
- The harness refresh route now reports a missing coverage floor on a fastapi project: `harness-live.sh` fails with `FAIL coverage floor` and the exact command (`bash scripts/set-coverage-floor.sh`, run once the tests pass), on every rerun until the floor is set, so a refreshed fastapi project no longer ends without the floor a fresh scaffold has.
- `harness-refresh --apply` now prints the steps the first commit needs in the order a user can follow without a refusal.
  The `--gate-baseline` run comes before the commit, because the pre-commit docs-check refuses it until the baseline exists.
  Stale `.env.example` names that the refresh lists but never deletes come first, because the seeded env-example check has no baseline and refuses the commit while they stay; a new stale name is still refused.
- The refresh and adopt route now leave a project that passes its first push: `eslint-plugin-sonarjs` 4.2.3 (4.2.2 pulled a `minimatch` with known advisories); files the adopt part writes or edits are formatted with the project's own prettier (and the seeded pre-commit formats `*.jsonc`); `.claude/test-count.txt` is created; the coverage floor is measured on `--apply` of the adopt route only, and the dry run says it runs the suite; plain `check`, `test:ci` and `lint` scripts are rewired to the seeded gate lines (the old line is kept as `check:project`, `test:ci:project` or `lint:project`; other forms, including a flag with a separate value, print a precise `NOTE:`); env names the code reads are appended to `.env.example` as empty placeholders; the eslint config export is named so `import/no-anonymous-default-export` stays quiet; `user-prompt-guard.py` keeps its exec bit; and range excludes in `pnpm-workspace.yaml` are split into the one-version-per-line entries the supply-chain allow-list expects, with the old file kept as `pnpm-workspace.yaml.tc-bak` and CRLF line ends preserved. A retired file whose hash equals its recorded origin hash is reported as removable, not SHADOW, and a missing `check-test-count.sh` prints a NOTE. The adopt part adds a missing `test:ci` only to a project that has vitest, jest or a test file, because the duplicate-tests gate exits 2 on a declared test script with no test file.
- Refresh and adopt first-push flow: `--gate-baseline` refuses with nothing written on a project that is not installed and built (a bundle-size or duplication entry recorded later was refused as growth), rewrites the `guard=` line of `verify-harness.sh` itself so the first push no longer fails with `GUARD LINE SHORT`, and the NEXT list says install, build, then baseline. `harness-merge.sh` takes the template for a seeded file whose content equals its manifest hash and records the new hash, so the file stays exempt from comment-shape and test-budget. The refresh sets `templatecentral.base` when the default branch is not `main`, adds no `azure-pipelines.yml` beside an `azure-pipelines/` folder, prints a `sed` command for stale `.env.example` names, drops stale NOTEs, names `"ci": "external"` in the CI FAIL line, and says that the pyright and ruff strictness changes make only the baselined wrappers green. Python projects also ignore `.coverage.*`, and a `pnpm-workspace.yaml.tc-bak` that git already holds is removed.
- `harness-refresh.sh --apply` accepts a pretty-printed or CRLF `.claude/harness.json`, rewrites it one entry per line and refuses a malformed one with nothing written, so `regen-harness.sh` reads the result.
- `harness-refresh.sh --apply` writes `.claude/seeded-paths.txt` and the `.prettierignore` lines a fresh scaffold has, so a formatter no longer rewrites seeded scripts.
- A refresh stamps `templatecentral_version` only when no file waits or failed; otherwise it keeps the old version, records `"refresh": "partial"` and reports `state: PARTIAL` with the open files. `TC_PART=manifest` recovery keeps the old version the same way and `verify-harness.sh` warns while the marker stays.
- A refresh that finds every file at its templates while the manifest records an older version now stamps the current version on `--apply`, and the dry run reports `state: behind` instead of `state: current`. Manifest recovery no longer records a changed file as matching its template (the manifest is marked partial), and a missing `seeded-paths.txt` is rebuilt only from files proven at their templates.
- Manifest recovery trusts an old hash only when it belongs to a plugin template, compares placeholder harness files with the placeholder lines masked, and a refresh records a written file only when the disk still equals its template.
- `TC_PART=manifest` recovery records `AGENTS.md` and `CLAUDE.md` as they are on disk, says so in its output, and never marks the manifest partial for them, because they are the project's own text once the kit has filled them. A hash from an older `.bak` is kept when `pristine-hashes.txt` lists it for that path; any other hash is replaced by the template hash.
- The harness refresh route no longer needs hand fixes after the first apply: it never leaves an `.claude/complexity-ignore-allow.txt` entry the complexity rule refuses (such as `src/components/ui` inside the `src` source root), so `--apply` exits clean and a repeat `--apply` changes nothing; the first apply finishes complete when the toolchain part appends to `.claude/release-age-exclude.txt` that the same run just added; and after `git rm -r .husky` the refresh drops the retired `.husky/` records, so harness-base and the docs baseline pass without editing `.claude/harness.json`.
- The refresh adopt-route test builds its "without the fix" script by cutting the adopt-part call out of the current `harness-refresh.sh`, not by reading `origin/main`, so the revert probe still proves the fix after the fix is on main and works in a `git archive` export.
- The migrate refresh closes its last v8 minors: the complexity NOTEs no longer claim a failure that the check does not report and no longer say "Recorded" for an entry the refresh then drops, a sorted `devDependencies` block stays sorted when `knip`, `lefthook` and `prettier` are added, the printed `requirements.in` command drops inline trailing comments and its message is shorter, and a day-one note says where the first `changelog.d/` fragment goes. The untracked allow file exit 1, the second eslint block and the pyright exclude re-serialisation are documented as by design.
- Harness refresh now removes a stale `.claude/hooks/user-prompt-guard.js` left by an older release, only when it is byte-identical to a shipped version and no settings file names it; any other file is kept and reported with the human step.
- `templatecentral:migrate` harness refresh: taking a `.templatecentral-new` file whole dropped project content. New `skills/migrate/general/harness-merge.sh` merges `.claude/settings.json` (seeded deny, ask rules and hooks always present; project rules and hooks kept; a project allow rule that covers a seeded deny rule, an unsafe `defaultMode` or an unknown top-level key is refused), never replaces a project's `CHANGELOG.md`, and replaces `.claude/verify-harness.sh` only when no project line would be dropped, naming each line otherwise. A refusal writes nothing.
- Harness refresh reaches toolchain parity with adopt and scaffold: `refresh-toolchain.sh` declares knip, lefthook and prettier, sets `minimumReleaseAge` and the lefthook build decision, records existing release-age excludes, ignores the seeded scripts in eslint and adds the seeded helpers to the ruff and pyright excludes; the adopt part runs on any route that lacks the complexity rule or dev tools; Next.js refresh ships `check-route-logging.mjs`.
- The refresh now adds the eslint ignores for the seeded harness files to the adopt wrapper config (`const tcConfig = [ ... ]; export default tcConfig;`) too, so the named export that keeps `import/no-anonymous-default-export` quiet no longer leaves plain `eslint .` linting guarded files. An ambiguous `tcConfig` (declared twice, reassigned, not an array, not the default export) still prints the manual note and writes nothing.
- `regen-harness.sh` drops the manifest row, `.harness-base` copy and `seeded-paths.txt` line of a retired seeded hook whose file is gone, so `verify-harness.sh` no longer reports it MISSING after a refresh; any other missing seeded file is still reported, and a retired name that is present is left as it is.
- An adopted project whose `pnpm-workspace.yaml` already holds `minimumReleaseAgeExclude` entries is no longer refused outright. `check-supply-chain.sh` accepts an entry only when it is one exact package name (a scoped name or `name@1.2.3`) that the new frozen `.claude/release-age-exclude.txt` lists. The file is empty on a scaffold, so a scaffold still refuses every entry. Wildcards, patterns and version ranges are refused, also when listed, and the key in `package.json` or `.npmrc` is refused with a message that says to move it.
- The adopt step (`TC_PART=adopt`) records the entries a project already has in `.claude/release-age-exclude.txt`, once, and prints each one for review. The gate ratchet flags a line added to that file on a later push, and the first push of an adopted project passes.
- The seeded `block-no-verify.sh` (ts and py) refuses a `git push` that force-updates or deletes `main`, `uat` or `develop` again, which 8.0.0 had dropped: `--force`, `-f`, `--force-with-lease`, `--force-if-includes`, `+<ref>`, `--delete`, `:<ref>` and `--mirror`, with or without a remote name, `HEAD:main` or `refs/heads/main`. A force push with no ref targets the checked-out branch. Force-pushing a feature branch, a plain push and direct commits on `main` still pass. The header lists what it does not catch.
- Harness refresh infers the route from an adoption record only, never scaffold from a copied stack guide, and a deleted update sidecar with the file unchanged no longer reads as settled; `harness-refresh.sh <project> --keep <path>` records an explicit keep-mine decision against the current template.
- A fresh FastAPI scaffold now passes bare `ruff check .`, `ruff format --check .` and the seeded gate-baseline lint with no finding from harness files: the committed `.claude/.harness-base` mirror joins the ruff `extend-exclude` (template and `refresh-toolchain.sh`), and the seeded `user-prompt-guard.py` hook is fixed in place (narrow `except ValueError`, formatted) instead of being excluded. The Sonar parity check accepts exactly the three helpers plus `.claude/.harness-base` and still fails on any other `extend-exclude` entry.
- Seeded text fixes from the 8.0.0 scaffold proof: the session-context hook no longer says commits on `main` are blocked (it names CI gates and branch protection as the guard); the nextjs footer render test asserts structure, not the brand text the branding step replaces; shadcn `add` commands carry `--yes` so a non-interactive agent does not stall; scaffold Step 4 names the fastapi lockfile as the hashed `requirements.txt`, not `uv.lock`.
- Every scaffold seeds a minimal `CHANGELOG.md` (Keep a Changelog header, one Unreleased section), so the `changelog` gate has a file to update.
- Seeded template code now passes the comment gate: comments inside function bodies move above the function and each comment block is one line of at most 120 characters, so the scaffold's own sources need no disables.
- scaffold: Step 4 now says exactly what blocks a commit on `main` (the in-agent `block-no-verify.sh` hook, not a git hook), and the harness kit lists hadolint as an optional local tool; the docs check tests now cover the codemap folder and the bare `SKILL.md` term on all four stacks
- The seeded `scripts/check-exclude-reasons.py` loads the TOML reader by `importlib` instead of two `# type: ignore` lines, so the workarounds gate passes on the whole scaffold.
- Seeded files arrive in a state the project's own tools leave alone: the four seeded `.mjs` gate helpers and `FUTURE.md` are prettier-clean under the scaffold's prettier config (formatting only, same syntax tree), and a `harness-refresh.sh` sidecar (`<path>.templatecentral-new`) now keeps the executable bit of the template file it is the new version of, so a merge by rename does not strip it from a hook or script. A new test, `scripts/seeded-format.test.sh`, runs prettier over every seeded `.mjs`, `.cjs`, `.js`, `.json` and `.md` file on a real scaffold of each TypeScript stack.
- A pristine nestjs scaffold now passes its own dead-code and test-budget gates on the first push. The unused `date.utils.ts` and `string.utils.ts` helpers (and their knip ignores and test) are gone, and the seeded nestjs and nextjs tests are consolidated without losing behavior cover, so the test-to-source ratio sits at least 2 points under the limit of 35 after the scaffold's Step 2 description edit (nestjs 32.6, nextjs 32.7, vite-react 31.5, fastapi 32.9). The day-one test now checks each stack's ratio without the day-two allowance, and a nestjs source file that nothing imports.
- Seeded `.gitignore` now ignores `diff-cover.txt` on all four stacks and `dist/` on nextjs, so the SBOM and diffcover gates no longer dirty the tree or get committed by `git add -A`.
- The first commit of a scaffolded NestJS project no longer fails: `eslint.config.mjs` now ignores the seeded gate helper scripts, as the Next.js and Vite + React configs already did.
- The seeded gate helper scripts are no longer rewritten by `prettier` (`.prettierignore`, all TypeScript stacks) or `ruff` (`extend-exclude` and `force-exclude` in the FastAPI `pyproject.toml`), so the harness integrity check reports no drift after a commit. `scripts/day-one.test.sh` covers every seeded helper.
- A staged-only lint run in the seeded pre-commit no longer offers every other baselined file as removable: the REMOVABLE note covers only the files the run was given. A new finding is still judged on every file.
- The seeded pre-push verify failure text names the stale generated types after a branch switch and says to delete them and rebuild; the affected-tests note names a local-path or file URL origin as such. Full suite still runs on those origins.
- Seeded hook and check-script minors: `verify-harness.sh` names the real cause when the guard= line cannot be written (a guarded path with a quote), not "GUARD LINE WIDE"; the comment-check tests pin `TODO(AES-256)` and a nested `Foo(Bar(UTF-8))` as silent and `Word(ABC-1)` as still flagged; `check-comments.mjs` accepts a comment above a top-level `const`, `let` or `var`, as its header says; `check-licences.sh` prints the Dockerfile `--require-hashes` step only when a Dockerfile exists; `check-dead-code.sh` puts back a `<name>.js.tc-hidden` left by a killed run and never overwrites a file re-created under the original name.
- The seeded shell scripts now pass `shellcheck -S info` (0.12.0): the hook helper-library check, the gate-ratchet baseline read, the env-example source scan, the release-age exemption append and the complexity-rule node script use forms shellcheck accepts, with the same behaviour; `run-verify.sh` carries one inline `SC2329` disable, because shellcheck does not see its trap handler.
- Seeded nextjs and vite-react `.ts`, `.tsx` and `.css` files are now already prettier-formatted, so `pnpm format` on a fresh scaffold changes nothing and the footer class assert no longer breaks `pnpm test`. `scripts/seeded-format.test.sh` now checks those extensions too.
- Seeded fastapi tests, `scripts/export-openapi.py` and `check-dup-literals.py` are now pyright-strict clean (`core.logging.redact_sensitive` is public), so a clean fastapi scaffold baselines to zero types findings; the nestjs `branches.spec.ts` silences and asserts the filter logger instead of printing Zod stack traces.
- The seeded nestjs `eslint.config.mjs` ignores `dist/**`, so a build no longer adds lint findings to a gate baseline.
- The seeded nestjs `eslint.config.mjs` is now linted itself instead of ignored, which keeps the lint-exclusion count within the limit.
- The nestjs example-removal manifest pins the shortened e2e example block.
- The seeded Dockerfile gate downloads hadolint 2.15.1 from a pinned asset per platform (Linux and macOS, x86_64 and arm64), checks it against a pinned SHA-256 before it runs, and fails on a mismatch, a failed download or an unknown platform instead of running an unverified binary.
- The seeded `diffcover` gate fails when the `diff-cover.txt` output is missing, whatever runs it, so an unknown CI cannot skip it; a local run sets `TC_LOCAL_RUN=1` to skip that one check, and no CI template sets it (a CI-template test enforces that). A grep read error in any stage, or a git failure reading a file diff, now fails the gate instead of reading as no match or no code lines.
- The seeded hadolint step fails when its temp dir cannot be made, instead of putting the current directory on `PATH`.
- The nextjs `eslint.config.mjs` sets `no-debugger` to `error`.
- The jscpd step in the github-py and azure-py CI templates quotes the version it installs (shellcheck SC2086), and the CI-template test runs actionlint on the GitHub templates and shellcheck on the Azure bash steps when both tools are installed.
- The seeded SBOM generator fails when a Python project keeps `requirements.in` or `requirements-dev.txt` but `requirements.txt` is missing, instead of listing every installed package.
- `record-review.sh --prepare` on a branch with nothing beyond its base prints that no review is needed, removes any old `current.diff` and exits 0; recording on an empty diff and the push gate still fail.
- The `block-no-verify.sh` size-gate comment gives the same 1.5 CPU second bound as the file header in both seeded copies.
- `seeded-dockerfiles.test.sh` gets hadolint by running the seeded `ci-gates.sh dockerfile` fetch (pinned, checksum verified, per platform) instead of a second copy of the pins, so it lints the Dockerfiles in CI; a failed fetch or checksum mismatch still fails the test in CI and skips loudly on a local run.
- The seeded `diffcover` gate fails when `TC_LOCAL_RUN` is set together with `CI`, `GITHUB_ACTIONS` or `TF_BUILD`, so a pipeline edit cannot skip the missing-output check; the seeded `check-workflows.sh` also fails on any workflow or pipeline file that mentions `TC_LOCAL_RUN`, comments included. The seeded-dockerfiles test now compares the kept hadolint byte for byte with the verified one.
- The seeded `check-licences.sh` and `generate-sbom.sh` name the exact `uv pip compile requirements.in --universal --generate-hashes -o requirements.txt` fix when they refuse an unhashed Python lock, and `harness-live.sh` fails with that command, or with `pnpm add -D prettier`, when a project lacks hashed requirements or prettier. The migrate adoption step gives every stack the same AGENTS.md path (the scaffold template, marker taken from its line 1) instead of a hardcoded `@6.0.0`, and the lint fails a stale schema marker literal in the migrate docs. The seeded `check-workarounds.sh` and `check-comments.sh` run awk under `LC_ALL=C`, so a UTF-8 locale no longer fails on a binary file or an invalid byte in a diff. The lint checks that every path a seeded `AGENTS.md` names is seeded. The `full-stack-pairing` code blocks moved into template files.
- The seeded eslint config reads layer rules from a separate `layers.config.mjs`, spreads the jsx-a11y recommended rules, and the Sonar parity check knows both as read presets.
- Sonar parity check accepts the ruff `extend-exclude` that lists only the four seeded Python gate helpers, and still fails on any other exclude.
- The seeded Python stop hook and pre-push affected-tests run now know the `src/tests/` layout (via `scripts/py-test-dirs.sh`): a changed test file there runs alone; an unknown layout still runs the full suite.
- Migrate: the fastapi refresh writes a baseline `[tool.importlinter]` layer contract (seeded layer order cut to the layers present and kept by the code), and a nestjs `test:ci` that chains a second runner such as a database-bound e2e moves whole to `test:ci:project` unchained, so the first push needs no hand step.
- The `verify-harness.sh` refusal for an unreadable `"stack"` key now prints the value it found (or that the key repeats), so the fix is obvious. `scripts/merge-ready.sh` takes the repository from the PR's own url first, so a fork checkout checks the PR's real repository.
- Stale comments in the seeded exclusion scanners and the migrate exclusion audit helpers now describe the current files: the audit reads the scaffold scanners with no byte copy, and its JS helpers name `check-exclude-reasons.mjs`.
- The seeded Stop hook no longer lets the second Stop pass with no checks: a failing gate now blocks up to 3 times per session (count kept per `session_id` under the git dir, never in the worktree), then exits 0 with a stderr line starting `UNVERIFIED:` that names the failing check; a passing run clears the count, and a count that cannot be stored or read falls back to blocking once, then `UNVERIFIED:`; the same holds when the helper libs are missing
- `check-supply-chain.sh` reads the two-document `pnpm-lock.yaml` that the pinned pnpm writes (a leading `---`, the `packageManagerDependencies` document, one more `---`, then the project lockfile), so the first commit of a fresh nextjs, vite-react or nestjs scaffold and seeded CI no longer fail on "a second top-level packages: key". Both documents go through every rule. A second `packages:` key inside one document, a third document, a mid-file `---` with no leading one, and any other column-0 `---` or `...` line stay refused, with a message that says to regenerate the lockfile with `pnpm install`.
- Seeded template comments that broke the comment gate (multi-line blocks and asides) are shortened to one line.
- The golden-copy test in `scripts/test-template-copy.sh` now says at its exception allow-list that lines for combos other than `nextjs-github` are ignored by design
- The seeded `scripts/test-budget.sh` now reads the base branch from `git config templatecentral.base` the way `check-change-size.sh` does (`--base`, then `BASE_REF`, then the key, then `origin/main`), so a project whose base is `develop` no longer fails with "the base ref origin/main cannot be read". An unusable key still fails closed; the 1:1 budget is unchanged.
- The seeded test-budget gate no longer refuses ordinary day-two changes in an adopted project: an app over the limit passes when the test lines it adds are at most the source lines it adds in the same change (strict 1:1, measured against the merge base). Only code under `src` earns that allowance, never tests or fixtures; an unreadable base ref refuses with a message, and tests added with no new source are still refused. `ci-gates.sh testbudget` passes the pull request target as the base.
- The seeded test-budget day-two allowance is now the larger of the source lines a change adds and a fixed floor of 40 test lines per app (`TEST_BUDGET_DAY_TWO_FLOOR`, default 40; set but empty is an error), so a small test for a small change on a legacy app over the limit passes; `TEST_BUDGET_MAX_RATIO` is unchanged. The floor is per change against the merge base, so many small pushes each get it. A base tree with an old pretty-printed `.claude/harness.json` is now measured without the seeded exemption instead of dropping the allowance; any other unreadable base still refuses.
- The seeded `.claude/test-count.txt` baselines now equal the tests a real scaffold runs: nextjs 61 (was 38) and vite-react 23 (was 17). The gate lets a count above the baseline pass, so the stale floors let tests be deleted down to 38 and 17 without the ratchet firing; the template had been counted without the shadcn components that three test files import. New `scripts/seeded-test-baseline.test.sh` scaffolds all four stacks, runs the seeded `check-test-count.sh` and fails when `min_tests` differs from the real count.
- The seeded harness base check (`verify-harness.sh --base`) now accepts a committed raise of `.claude/test-count.txt`, the file `check-test-count.sh` raises and tells you to commit. Before, pre-push refused that commit with `harness-base: CHANGED vs base: .claude/test-count.txt`. Only that file is allowed, and only when both copies parse as a plain `min_tests <number>` file and the value did not fall; a lowered, deleted, garbled, symlinked or mode-changed file, or any other edited guarded file, is still refused. The base branch's own copy of the check judges a push, so the first raise after upgrading from a version without this fix is still refused: land the harness refresh or upgrade commit first, then raise the count in a later commit.
- Test fixes: the protect-files subdirectory probe uses the physical path so it passes on macOS, the harness-refresh fixture copies the hook libs and runs the merged hook, and a comment says what the complexity revert proof relies on.
- Adopting a project with no tests (no `test:ci` script, no vitest or jest dependency, no test file) now finishes. The adopt part already left `test:ci` out with a NOTE, but `harness-live.sh` then failed on the missing script and the first push stopped with `Missing script: test:ci` (and then on the coverage floor). Now `harness-live.sh` prints a NOTE under that same condition, and the pre-push verify skips the tests and the coverage check with a NOTE (one rule, `ts_no_tests` in `scripts/lib.sh`). A project that has a test file or a runner but no `test:ci` still fails with the fix hint.
- `agents-trim.sh` now says why it leaves a Commands line alone when the tool starts an argument line of a backslash-continued command: the wrapper must go before the whole command, on an earlier line. Comment lines (also inside a continuation) stay comments and a `&&` continuation stays valid shell; both are covered by tests. `refresh-toolchain.sh` now removes the `[tool.pyright]` table (and its sub-tables) from `pyproject.toml` once `pyrightconfig.json` exists, changing only the table's own lines (a comment before the next header stays; at most one separating blank line goes) and printing a NOTE that names what was carried into the file and what was not (`typeCheckingMode` is forced strict, an `ignore` list is never written). A table it cannot remove safely (a quoted or dotted key, an inline table, invalid TOML) leaves `pyproject.toml` untouched with a NOTE to remove it by hand. A second refresh changes nothing.
- `comment-hygiene` and `env-example` in the TypeScript pre-commit hooks started a process per comment line and per source file, so the first commit of a fresh scaffold (every file staged) took 71 to 257 s on nextjs, 53 to 192 s on vite-react and 69 to 112 s on nestjs on a loaded machine. `comment-hygiene` now starts a fixed number of processes (about 0.4 s for a whole scaffold, was 51 to 175 s) and `scripts/check-env-example.sh` reads all source files in one pass (about 0.6 s, was 4 to 48 s); first commits now take 15 to 36 s on the same loaded machine, and a one-file commit 5 to 17 s (was 8 to 37 s). The checks, their output and their exit codes are unchanged: `scripts/seeded-precommit-speed.test.sh` counts processes through shims (no timing) and proves a marker comment, an oversized block and an unlisted destructured variable are still reported. The remaining first-commit time is `eslint --fix` and `prettier --write` on every staged file; the 10 s budget is not met on a loaded machine and still needs the format-lint and typecheck hooks to run in parallel (an owner decision, since the lockfile hook rewrites `node_modules`).
- The batched `comment-hygiene` and `env-example` scans fail closed: names stay NUL-separated (a staged file named `a=b.ts` or with a newline is read), an unreadable file or a failed batch prints "scan incomplete" and exits 1, and a failed `mktemp` stops the hook. A hit in a later `xargs` batch is reported under its own file name (the name is in every record, so no state crosses a batch). A file with a NUL byte and a code extension is not reported by the old or the new scan.
- The seeded Next.js and Vite + React lint now reports an error for any `.mts`, `.cts`, `.jsx`, `.mjs`, `.cjs` or `.js` file under `src/` or `test/` (only `.ts` and `.tsx` are allowed), so no such file sits outside the layer rules or goes unlinted. The sonar-parity check rejects a `disableTypeChecked` block that covers `.mts`, `.cts` or `.tsx` on all three TypeScript stacks.
- Adopting a TypeScript project now adds the seeded `check` and `test:ci` scripts to `package.json` (never overwriting a different one), and `harness-live.sh` fails with the fix when either is missing, a no-op or without `--coverage`, or when `@vitest/coverage-v8` is not declared, so the first push no longer stops with `Missing script: check`.
- `verify-harness.sh` reads the stack from the project's own files (`next.config.*`, `vite.config.*` with react, `requirements.txt` with fastapi, `nest-cli.json` or `@nestjs/core`) in `./`, `backend/` and `frontend/` when `.claude/harness.json` has no `stack` key. A recorded stack always wins and reads the same in a minified or pretty manifest; a key that cannot be read fails closed. No match, or two stacks, fails and says what it looked for.
- The seeded pre-push workarounds gate no longer reports every existing suppression as new when the pushed commit is already on the remote: it judges each pushed ref against the remote's own commit from the push list git gives the hook, and fails closed when that cannot be read.

### Security
- The seeded `deps` gate now fails on a known advisory of any severity in production and dev dependencies (pnpm audit without `--prod` and without a severity filter; the uv export includes dev groups). An `.claude/dep-audit-allow.txt` entry is capped at 90 days (was 180) and fails as stale when it matches no current advisory. The gate also runs in the pre-push hook of every stack, with the same script as CI. Fresh scaffolds stay clean: the nextjs, vite-react and nestjs `pnpm-workspace.yaml` pin patched `minimatch` (and `postcss-selector-parser` for the two web stacks) through `overrides`, and nestjs moves to `@nestjs/cli` 12. The gate also fails closed when the audit itself fails: a non-zero exit other than the documented "found advisories" exit 1, an exit 1 whose report names no advisory, or an `error` key in the pnpm report all stop the push and CI, even when the advisory list is empty.

---

## [7.2.2] — 2026-11-03

### Added
- `scripts/deploy-smoke.sh` scaffolds a stack, then installs, builds, lints, typechecks and tests it, builds its Docker image, checks HTTP (`/health`, `/api/health`, `/`) and runs `verify-harness.sh`. It takes an optional `DEPLOY_SMOKE_CA_FILE` for networks that re-sign TLS. All four stacks passed.

### Changed
- README redesign: 371 lines down to about 201, with light and dark banners and a release badge that updates itself. The detail moved to `docs/HARNESS.md` and `docs/REPOSITORY.md`.

### Fixed
- `validate-manifest.sh` no longer fails on a README that has no static version badge.

### Security
- Scaffolded projects no longer run on a Node or certifi that still trusts the compromised eMudhra intermediate CAs (Oct 2026). The Next.js and Vite + React `engines.node` floor is `>=24.22.1`, NestJS is `^24.22.1 || >=26.12.1`, and the FastAPI scaffold installs `certifi>=2026.10.19`. The template Dockerfiles keep their floating tags (a pinned digest goes stale downstream) and now say so, with the `--pull --no-cache` rebuild needed to pick up trust-store fixes.

---

## [7.2.1] — 2026-11-02

### Fixed
- A fresh Azure DevOps scaffold now ships wired: `TC_CI=azure` also copies a starter `azure-pipelines.yml` (from `template-ci/azure-ts/` or `template-ci/azure-py/` by stack) that installs, includes `azure-pipelines/templatecentral-gates.yml`, then lints, typechecks, tests and gates changed-line coverage, mirroring the GitHub `quality` job. Before, the gates template was seeded with no pipeline calling it. `lint-skills.sh` checks that both starters include the template.
- The vite-react template `package.json` drops `@radix-ui/react-slot`, which nothing imports (current shadcn uses the `radix-ui` package).
- A real scaffold of all four stacks, run by an agent that followed the skills as written, passed every project gate (install, lint, typecheck, build, tests, `verify-harness.sh`) but failed `check-golden.sh --tree`. Three causes, all fixed:
  - Edits the kit told the agent to make by hand now ship in the templates: the build-artefact `Read` denies in both `settings.json` variants, `.claude/skill-usage.log` in each stack `.gitignore`, and `lefthook` in the FastAPI `requirements-dev.txt`.
  - `check-golden.sh --tree` now requires, but does not compare, the files the guides tell the agent to customise (branding, project settings, `docs/CONSTITUTION.md`), listed in `tests/golden/user-edited.txt`.
  - The documentation kit and the `readme` CI gate skip `.lefthook/`, so no README lands in the git-hook folder.
- Scaffold flow: `templatecentral:scaffold` settles the target, name, title, description and CI host up front; `CLAUDE.md` and task management run before kit Step E so the manifest hashes them; nextjs 6d runs before Steps E–H like the other stacks; `__TC_PROJECT_TITLE__` takes the project title; the TS final format pass uses `pnpm format`; the nextjs `.prettierignore` skips the governance markdown; FastAPI runs `lefthook install` after Step 0.
- `add` database guides that replace `src/api/routers/auth.py` keep the cookie-mode `/auth/session` and `/auth/logout` routes; the pymongo and Beanie guides name where `security.py` comes from; sqlalchemy-iam reuses only sqlalchemy's auth section; `add/SKILL.md` defines `<target>`.
- `migrate`: the migration branch is cut before any change, a stack with no database leaf stops cleanly, and the phase-4 step after 4f-3 is 4g.
- Docs: SECURITY supported versions (7.x), README scripts tree and test counts, the scheduled-loop wording, the Python 3.14 example heading, and CONVENTIONS enforcement claims.
- Kit Steps E–H (manifest, base snapshot, docs, symlink, AGENTS.md tail, plugins) are their own required step in every stack guide; before, they sat inside the optional task-management step.
- Seeded `docs/CONSTITUTION.md`: every placeholder is a one-line `[Fill in: …]` that kit Step D's check finds; the authentication, audit-log, 401-test and PR-template rules no longer demand what a fresh scaffold lacks.
- Kit Step E keys each hook hash by the hook's file name, not by position.
- FastAPI verification gate: formats first, starts uvicorn without reload, polls `/health`, then stops the server.
- The git-hook `readme-coupling` warning and the documentation kit's working set both skip `.lefthook/`.
- `.claude/rules/vite-react.md` names `ApiClient` as what `add auth` adds and the auth feature as a dev stub; rules name `templatecentral:add (…)` instead of skill names that do not exist.
- `scripts/build-agents-dist.sh` copies `.claude/rules/`, `plugin.json` and `CHANGELOG.md` next to the output, so `<skill-dir>/../../` reads resolve in other tools.
- Smaller fixes: the nestjs `CLAUDE.md` step text, the `nestjs-kysely` B7 ordering note, migrate/database pointers to the copied `kysely.service.ts`, the Next.js cleanup note about an auth folder it does not have, the FastAPI `PROJECT_DESCRIPTION` note, the stale "tail is appended" line and `[[post-harness]]` seam text in each AGENTS.md, and the FastAPI pre-commit hooks now run in sequence.

### Changed
- Kit Step E writes `.claude/harness.json` with `tc-copy.sh TC_PART=manifest` instead of about 22 hand-copied hashes. The script hashes every seeded file present, reads `templatecentral_version` from `plugin.json` (no hardcoded version to bump), and sets `adoWiki` / `richReadme` from `TC_ADO_WIKI` / `TC_RICH_README`. The lint now fails on a version literal instead of checking one.
- `migrate` phase 4 copies the nextjs `AGENTS.md` from the scaffold template instead of embedding a drifted copy; its summary and the phase-5 report print the plugin release instead of "v6.0". The `add auth` (nextjs) file list names the template manifest instead of a hand-kept tree. (Fence snapshot updated.)
- Agent-facing prose drops all-caps emphasis (NEVER, MUST, CRITICAL, "Do NOT"). Current Claude models follow plain instructions and over-apply shouted ones, so each rule is a plain sentence with its reason; security rules stay firm. Seeded template files (CONSTITUTION, `regen-harness.sh`, `.gitignore`, the nextjs AGENTS.md) follow suit; frozen code fences are unchanged.
- `templatecentral:scaffold` Step 1 asks every user choice up front, each with a default: extra project skills, `CLAUDE.md`, task management, removing example code, the Azure DevOps Code Wiki (`adoWiki`), rich READMEs (`richReadme`), the post-scaffold checks and the Claude Code plugins. The stack guides and kit Steps E, G and H use those answers and ask only when Step 1 left one open; kit Step E passes the documentation answers as `TC_ADO_WIKI` / `TC_RICH_README`. The documentation kit keeps its own ask for `migrate` and `add (documentation)`.
- The post-scaffold utilities have a defined scope: the test utility only runs the existing suite (no new tests, no `add (test)`), the review covers only the files edited by hand during the scaffold, and `.claude/review-baseline.md` is written by the first review after the project's first commit. The update utility notes that the scaffold does not install `pip-audit`, so its FastAPI audit step is skipped and CI's `deps` gate does the audit.

---

## [7.2.0] — 2026-11-01

Covers the 7.1 work (add and migrate fences become real template files) and the 7.2 work (prose prune, version floors only in `.claude/rules`); 7.1 had no separate release. Products built on the reference platform re-sync the harness once, at this release.

### Added
- `tc-copy.sh` takes `TC_PART=leaf` with `TC_LEAF=<add|migrate>/<leaf stem>` and optional `TC_TREE`, so an `add` or `migrate` leaf copies its own template trees per its `template.manifest` with every refusal of the scaffold parts (symlinks, unlisted files, clashes, `..` and odd characters in the leaf path). It is the copy mechanism for the 7.1 fence-to-file moves.

### Changed
- `add/auth`: the 36 fences that create a new file now live as real files in template trees beside each leaf (`skills/add/auth/<stack>/template/`, plus `template-cookie/` for the nestjs and fastapi cookie mode), listed in a `template.manifest` and copied with `TC_PART=leaf`: nestjs 13, nextjs 11, fastapi 10, vite-react 2. Fences that edit or replace an existing project file stay inline. `tests/golden/fences/moved.d/add-auth.tsv` maps each moved fence to its file, and `check-fences` proves the bytes are unchanged.
- `add/database`: 38 new-file fences across the 10 install leaves moved the same way into `skills/add/database/<lang>/<leaf>/template/` (plus the empty package `__init__.py` files the sqlalchemy and pymongo-async leaves create). `moved.d/add-database.tsv` maps them. The sqlalchemy-iam `session.py` stays inline: it is the canonical side of the IAM drift check.
- The other `add` leaves: 20 fences that write a fixed-name utility file moved the same way (error-handling/nextjs error boundaries, logging HTTP wrappers and the Vite logging module, the StrykerJS config, the pagination helpers, and the redaction hooks). Fences that show a renamed example (`my_thing`, `projects`, `github`) or edit an existing file stay inline. `moved.d/add-rest.tsv` maps them.
- `migrate/database`: the 4 new files of the Drizzle-to-Kysely flows (nestjs `kysely.service.ts` and `migrate.ts`, nextjs `kysely-client.ts` and `migrate.ts`) moved into `skills/migrate/database/<stack>/template/`; the IAM-block drift check still pairs them with their `add` canonical. The `nextjs-backend-extraction` fences are per-resource templates to adapt and stay inline.
- Prose prune: skill markdown is about 15% shorter with every instruction, gate, warning and fence kept. Per area (`count-load` skill tokens): add 161,962 → about 137,700, migrate 48,568 → about 41,300, standards 41,171 → about 35,000; all 80 entries 251,701 → 214,145 (−14.9%). The scaffold load per stack drops from about 24,000–25,500 to about 19,900–20,600 tokens (−17% to −19%). Single-line `Prerequisites` sections that only pointed at Step 0 are gone, and the code-standards Comments blocks point at `comments.md` instead of repeating it.
- Version-floor rationale lives only in `.claude/rules/<stack>.md`; skill prose points there, and install lines keep their floors. mutmut's floor joins the fastapi rules. A new lint check fails on a `≥X.Y` floor written in skill prose outside fences and inline code.

---

## [7.0.0] — 2026-10-30

### Changed
- The copy script is a real file, `skills/scaffold/shared/tc-copy.sh`, instead of a `bash <<'TC_GUARD'` heredoc in `harness-kit.md` Step 0 (and `TC_TAIL` in Step G). The agent runs it with `TC_STACK=<stack> TC_PART=<part> [TC_CI=<host>] bash "<skill-dir>/shared/tc-copy.sh" "<target>"` and never reads its body. The inputs carry a `TC_` prefix so a caller's `CI=true` cannot reach it. It keeps every refusal, the `.tmpl` suffix stripping, the manifest modes and the `STOP:` line, follows a symlink to itself, refuses a non-bash shell, and refuses `/` and the home directory as a target. The seeded output is byte for byte what it was. `TC_PART=tail` appends the AGENTS.md tail, which migrate also runs from `<skill-dir>/../scaffold/shared/tc-copy.sh`. Scaffold load against v6.1.2 (`count-load.sh --base v6.1.2`): nextjs −55.5%, vite-react −54.4%, fastapi −52.9%, nestjs −52.3% (nestjs was −49.5% with the heredoc). `check_copy_script_single` requires exactly one copy script, bans every shell heredoc in the skills markdown and any other file carrying the copy loop; `test-template-copy.sh` and the CI `shell-lint` job run and shellcheck the real script.

### Added
- The skills lint finds template trees by directory name (`template` or `template-*`, wherever they sit under `skills/`), so a tree under `skills/add/` or `skills/migrate/` needs no lint edit: its `template.manifest`, symlink, empty-directory, `SKILL.md.tmpl` and content-scan checks apply the same as for scaffold trees. The duplicated IAM block check resolves a side that moved into a template file through its row in `tests/golden/fences/moved.d/` (the index picks the fence, so moving one of several sibling fences does not shift the others), and the authz seed check also reads the leaf's template tree. A symlinked tree root fails, and so does a `template.manifest` with no tree beside it, even an empty or comment-only one. `skills/CONVENTIONS.md` §1 defines the layout.
- Eval coverage for `skills/add`, `skills/migrate` and `skills/standards`. `scripts/count-load.sh --entry SKILL:NAME[@STACK]` reports the load of one invocation (SKILL.md, router, leaf and what the leaf `cat`s) and `--summary SKILL|all` lists every leaf with its tokens, both with `--base REF` for a delta; the scaffold report is unchanged. `scripts/check-fences.sh` checks a checked-in sha256 snapshot (`tests/golden/fences/`) of every copy-verbatim fence in those skills, keyed by file, heading and index, and its `--from-templates` mode and the per-slice `moved.d/*.tsv` mappings (with an `indent=N` column for list-indented fences) prove byte identity once a fence moves (`check-fences-frozen.sh` fails a pull request that edits the snapshot unless it carries the `fence-snapshot-change` label) into a `template*/` file. `check-fences.test.sh` breaks it on purpose; `validate-skills.yml` runs both.
- The Vite + React scaffold files are real files, copied instead of read and re-typed. `skills/scaffold/vite-react/template/` holds every config and source file the scaffold writes verbatim (including the `vite-verify` skill, stored as `SKILL.md.tmpl`), `skills/scaffold/vite-react/template-agents/` holds `AGENTS.md`, `skills/scaffold/vite-react/template-tail/` holds the task-management text, and `skills/scaffold/vite-react/template.manifest` lists each file with its mode, placeholders and seams. The copy is the same kit Step 0 script as for Next.js, run with `STACK=vite-react` and `PART=stack`, `PART=base` and `PART=agents`. Only `package.json` (`__TC_PROJECT_NAME__`) and `AGENTS.md` (`__TC_PROJECT_TITLE__`) carry placeholders. The seeded output is byte-identical to the 6.1.2 goldens, and `docker-entrypoint.sh` is now mode 755 in the template (it was 644 in the fence output; the Dockerfile runs `chmod +x` on it anyway). The scaffold steps moved: the package name edit is in Step 1, `vite-verify` is copied in Step 1 (7c is a note), `PART=agents` runs at Step 7, and Step 9 appends `template-tail/task-management.md`.
- `scripts/test-template-copy.sh` covers the Vite + React trees: `vite_react_manifest_matches_tree`, `placeholders_only_in_small_files`, `no_leftover_placeholders`, `copy_keeps_dotfiles`, the refusals, and `validate_configs` on the Vite template files. `lint-skills.test.sh` fails each re-pointed check for Vite + React on an empty match and on a deleted anchor.
- Template skill files ship as `SKILL.md.tmpl` (`next-verify`, `next-migrate`, `skill-audit`), so a skill loader that scans the plugin recursively for `SKILL.md` registers none of them. The manifests list the `.tmpl` source, the copy script and `check-golden.sh` drop the suffix, the project files and goldens are unchanged, and `check_no_template_skill_md` fails when a file named `SKILL.md` sits in a template tree.
- The Next.js scaffold files are real files, copied instead of read and re-typed. `skills/scaffold/nextjs/template/` holds every config and source file the scaffold writes verbatim, `skills/scaffold/nextjs/template-agents/` holds `AGENTS.md`, and `skills/scaffold/nextjs/template.manifest` lists each file with its mode, its `__TC_<NAME>__` placeholders and its `[[post-harness]]` seams. `AGENTS.md` sits in its own tree because the scaffold copies it after the verification gate: prettier would reformat it if it existed at `pnpm format`. Only `package.json` (`__TC_PROJECT_NAME__`) and `AGENTS.md` (`__TC_PROJECT_TITLE__`) carry placeholders; `tests/golden/placeholders.env` holds the values `check-golden.sh --from-templates` substitutes. `docker-entrypoint.sh` is mode 755 in the tree; the 6.x scaffold wrote it as 644 and the Dockerfile `dev` stage still runs `chmod +x` on it.
- Every other copy-verbatim file the Next.js scaffold loads is a real file too, and the copy is one script. `harness-kit.md` Step 0 is the only copy script: Step B3 runs it with `PART=ci`, and `CI=none` removes the CI gate script (refusing on a symlink, a non-regular file, a file that differs from the template, or a failed `rm`). New parts: `PART=settings` (Step A) copies `shared/template-settings-ts` or `template-settings-py` (`.claude/settings.json`), and `PART=late` (Step C) copies `shared/template-late` (`FUTURE.md`, `docs/CONSTITUTION.md`, and the `/skill-audit` skill, which moved from Step B5 to Step C: it is created before Step E hashes it and prettier ignores `.claude/`). Both refuse until `AGENTS.md` exists, which keeps them behind the stack's verification gate and format pass in all four stacks. `next-migrate` and `next-verify` are in `nextjs/template/.claude/skills/`. The AGENTS.md tail (`shared/template-tail/AGENTS-tail.md`) and the task-management text (`nextjs/template-tail/`) are listed in the manifests but never copied as files; a fixed command appends them (the tail's typecheck command is fixed per stack in the script, and the append writes nothing when the read fails). A lint check keeps `template-tail` out of every `SEL`.
- The copy guard takes `PART=stack` and `PART=agents`. Both read `<skill-dir>/<STACK>/template.manifest` and keep every refusal of the kit copy. The Next.js docs hold no copy of the script; `check_copy_script_single` pins that Step 0 holds the only copy script (any spelling of a second shell fence fails, apart from the one `TC_TAIL` AGENTS.md tail command in `harness-kit-finalize.md`), and a test pins that the `PART=ci` run is that script.
- `scripts/test-template-copy.sh` covers the stack copy: `nextjs_manifest_matches_tree`, `placeholders_only_in_small_files`, `no_leftover_placeholders`, `copy_keeps_dotfiles` for the stack, and the refusals (symlink parent, existing file, unwritable and unsearchable directories, empty and missing manifest, unknown `STACK`, hostile target and skill-dir names).
- The NestJS scaffold files are real files too. `skills/scaffold/nestjs/template/` holds every config and source file the scaffold writes verbatim (including the `nest-verify` project skill as `SKILL.md.tmpl`), `template-agents/` holds `AGENTS.md`, and `nestjs/template.manifest` lists each file with its mode, placeholders (`__TC_PROJECT_NAME__` in `package.json`, `__TC_PROJECT_TITLE__` in `AGENTS.md`) and seams. The scaffold copies them with kit Step 0 (`PART=stack`, then `PART=agents`), and `check-golden.sh` passes in both modes: the seeded project is unchanged. `nestjs/config-files.md` is gone; its notes live in `nestjs/source-files.md`, and the NestJS scaffold loads 49.5% fewer tokens than v6.1.2 (`count-load.sh --base v6.1.2`, with documentation-kit; 25360 tokens against 50217; the notes keep every constraint the old config and source files carried).
- The scaffold harness files are real files, copied instead of read and re-typed. `skills/scaffold/shared/template/` holds the two shared hooks (`session-context.sh`, `skill-usage-log.sh`), `ci-gates.sh`, `verify-harness.sh`, `regen-harness.sh`, the comment-hygiene patterns, `.lefthook/commit-msg.sh` and `.gitleaks.toml`; `template-ts/` and `template-py/` hold the per-stack hooks, `user-prompt-guard` and `lefthook.yml`; `template-ci/` holds the GitHub (TS, FastAPI) and Azure CI files; `template.manifest` lists every file with its mode. `harness-kit.md` Step 0 copies them under the guard described in the "copy guard" bullet below. Every file is identical to its entry in `tests/golden/`. The comment-hygiene pattern list moved from `skills/scaffold/shared/comment-hygiene-patterns.txt` to `skills/scaffold/shared/template/.claude/comment-hygiene-patterns.txt`.
- A `lint-negative-tests` CI job runs `lint-skills.test.sh`. The `shell-lint` job runs `bash -n`, `shellcheck --severity=warning`, `py_compile` and `node --check` over the template scripts, and the yaml lint check fails instead of skipping when `CI=true` and PyYAML is missing.
- No gitleaks allowlist is added for the template trees: gitleaks reports no leaks without one, and the only `AKIA` strings are regexes in `user-prompt-guard`.
- `scripts/test-template-copy.sh` runs the copy instructions from the kit markdown (`copy_keeps_dotfiles`, `template_sh_executable`, `copy_refuses_existing_path`, `manifest_matches_tree`, `dist_keeps_templates`). `scripts/lint-skills.test.sh` fails each re-pointed lint check on an empty match and on a deleted anchor. A new lint check, `check_template_trees_complete`, keeps the trees and the manifest in step.
- The copy guard fails closed and writes only what the manifest lists. The one copy script (Step 0, run for Step B3 with `PART=ci`) takes `STACK=` (shipped empty, so a skipped edit refuses; `PART=settings`, `late` and `ci` with `CI=github` or `azure` also refuse unless the project's `lefthook.yml` is the one Step 0 copied for that stack), `PART=` and `CI=` (`PART=ci` only) as inputs and derive the template trees from them, so a wrong stack cannot copy another stack's hooks; each stack's `source-files.md` names its own value and lint checks it. The guard refuses a missing or empty manifest, a manifest that differs from the files in the trees (it names the files), an existing target file, a symlink or a non-directory where a directory is needed, an empty or unsubstituted path, and a symlink or empty directory inside a tree. It then creates only missing parent directories and copies each file with `cp`, setting the manifest mode, so the project root, existing directories and the user's own files keep their modes. Paths are read from quoted heredocs, so no character in a path is expanded or run; a path with a newline needs the agent to stop and ask. Before the first write it checks that every existing directory it needs is writable and every source file is readable, and relative paths are prefixed with `./`. `PART=ci` with `CI=none` deletes `ci-gates.sh` only when it is a regular file, neither it nor `.claude` is a symlink, and it matches the template. Every refusal ends with a `STOP:` line. The TS stacks run Step 0 before `pnpm install`, so the `prepare` script finds `lefthook.yml`; FastAPI runs `PART=stack` at Step 1, `PART=base` at step 6b (before its `lefthook install` note) and `PART=agents` after its verification gate.
- The FastAPI scaffold files are real files too, copied instead of read and re-typed. `skills/scaffold/fastapi/template/` holds every config and source file the scaffold writes verbatim (the `api-verify` skill as `SKILL.md.tmpl`), `template-agents/` holds `AGENTS.md` (the project title is the `__TC_PROJECT_TITLE__` placeholder), `template-tail/` holds the task-management section, and `skills/scaffold/fastapi/template.manifest` lists each file. `fastapi/source-files.md` runs kit Step 0 with `STACK=fastapi` for `PART=stack` (Step 1), `PART=base` (step 6b) and `PART=agents` (step 6, after the verification gate); `fastapi/config-files.md` is gone. The seeded project is byte for byte what the scaffold wrote before, so the golden manifests are unchanged. `check_step0_before_install` anchors the FastAPI `PART=agents` copy after its verification gate in place of the TS `pnpm format` line. The migrate docs that read the FastAPI fences (`portal-frame-ancestors`, `nextjs-backend-extraction/fastapi`) read the template files.
- Deterministic scaffold eval harness. `scripts/extract-fences.py` extracts every copy-verbatim fence
  from the scaffold markdown; `scripts/check-golden.sh` compares that output for all eight
  stack × CI combinations with the sha256 manifests in `tests/golden/`;
  `scripts/count-load.sh` reports the tokens one scaffold run loads, with a delta against any git ref.
  All three run in `validate-skills.yml`; the token count is informational.
- `scaffold-verify.yml` now runs `.claude/verify-harness.sh` and a golden-tree diff on the generated
  project, so its pass signal no longer rests on the agent's own report.

### Changed
- `vite-react/config-files.md` is gone and its notes live in `vite-react/source-files.md`; `scaffold/SKILL.md` Step 2 loads only `source-files.md`. The package name must match `^[a-z0-9][a-z0-9-]*$` and the `AGENTS.md` title must be one line, and the scaffold stops otherwise. `lint-skills.sh` lists `vite-react` in `TEMPLATED_STACKS` (tree and manifest checks, the `PART=base` copy before the first install, the `PART=agents` copy after `pnpm format`) and requires the Vite + React stack fences in the copy-instruction check.
- `migrate`'s portal frame-ancestors guide reads the Vite + React files from `scaffold/vite-react/template/`. `validate-scaffold-configs.sh` already checked every `<stack>/template/` tree, so it now covers Vite + React; `validate-skills.yml` also requires a template script and an `.mjs` file there.
- `lint-skills.sh` reads the Next.js trees: `template_files` includes them, `check_template_trees_complete` checks each templated stack's manifest against its trees, the copy-instruction check requires the Next.js stack fences, and `check_ref_file_headers` skips the shipped template files (and fails when it finds no reference file). The `middleware.ts` rule excludes `scaffold/nextjs/template-agents/AGENTS.md` instead of `nextjs/source-files.md`. Each re-pointed check has an empty-match and an anchor-deleted case in `lint-skills.test.sh`.
- The Next.js config notes now live in `nextjs/source-files.md`; `nextjs/config-files.md` is gone. The package name must match `^[a-z0-9][a-z0-9-]*$` and the `AGENTS.md` title must be one line, and the scaffold stops otherwise. Lint requires the `PART=base` copy before the first install and the `PART=agents` copy after `pnpm format`, and rejects an exact dependency pin in a template `package.json` (`eslint-plugin-sonarjs` is exact by design).
- `validate-scaffold-configs.sh` checks `skills/scaffold/<stack>/template/**/*.json` with `jq` and `*.{js,mjs,cjs}` with `node --check`, fails when it validated nothing, and `scaffold-parse.yml` triggers on the template trees.
- `migrate`'s portal frame-ancestors guide reads the Next.js files from `scaffold/nextjs/template/`.
- `migrate`'s portal frame-ancestors guide reads the NestJS files from `scaffold/nestjs/template/`, and the NestJS backend-extraction guide points at the template tree instead of `config-files.md`. `lint-skills.sh` treats `nestjs` as a templated stack, `test-template-copy.sh` and `lint-skills.test.sh` cover its trees (manifest match, placeholders, copy refusals, empty-match and deleted-anchor cases); with all four stacks templated, `scaffold/SKILL.md` Step 2 loads only `source-files.md`, `validate-scaffold-configs.sh` checks the template files only, and the repo's docs and workflows no longer mention `config-files.md`.
- `session-context.sh` no longer prints `head -30 AGENTS.md`, which the `@AGENTS.md` import already loads. The saving is about 0.3k tokens per session in seeded projects, not in the plugin load. `session_context_no_agents_head` pins it.
- `migrate` appends `@AGENTS.md` to an existing `CLAUDE.md` that lacks the import (a line outside a code fence equal to `@AGENTS.md` or `@./AGENTS.md`). The health check flags a missing import and its re-sync step offers the same append.
- `scripts/test-harness-kit.sh` reads the hooks, gates and lefthook files from the template trees. The lint checks `check_no_comment_narration`, `check_scaffold_seeds_complete_harness`, `check_migrate_hook_inventory_matches_kit`, `check_yaml_fences_parse` and `check_security_seeds_present` read them there too and fail when a tree is missing or empty. `check_hook_command_uses_args_array` and `check_skilldir_refs_resolve` keep their anchors in the markdown that still holds `settings.json` and the copy instructions. Every `scan()` rule scans the template trees; none excludes them.
- The kit markdown points at each template file in a single line that starts with its backticked path; `extract-fences.py` reads that line as the end of the heading before it (a pointer inside a bullet or split over two lines is not one).
- `check-golden.sh --tree` also rejects a symlink in place of a golden file, reports extra files among the hooks and `.lefthook/` (not `hooks/local/`), and fails when no golden path was compared.
- `check-golden.sh` takes moved paths from the template trees and the rest from the fences; a path produced by both fails as `DUPLICATE`. `--from-templates` compares the paths the trees hold.
- `migrate` (Phase 4 Step 4d, Phase 5 Step 5d) names the template files as the canonical source for a re-sync; the merge stays a model step. `tc-audit` audits the template files.
- FUTURE.md roadmap §1 (phase-splitting) is marked superseded.

### Fixed
- AI PR Review fails loudly: it stops with a clear error when `CLAUDE_CODE_OAUTH_TOKEN` is
  empty, and prints Claude's own error text when the review run fails, instead of only
  `is_error: true`.

---

## [6.2.0] — 2026-10-27

### Added
- Scaffolded apps can be framed by their platform portal, and only by it. When the platform
  injects its portal-origin variable (e.g. `https://portal.example.com`) and it matches
  `^https://[a-z0-9-]+(\.[a-z0-9-]+)+$`, the app sends `Content-Security-Policy: frame-ancestors
  <origin>` with its other CSP directives and no `X-Frame-Options`. Unset or invalid keeps
  `X-Frame-Options: DENY` + `frame-ancestors 'none'`. Exactly one origin, never `*`; dev behaviour
  is unchanged. A unit test per backend/Next.js stack covers the origin check.
  - Next.js: `headers()` is build-time, so the CSP and `X-Frame-Options` move to the runtime proxy.
    The scaffold seeds `src/lib/security/frame-protection.ts` (`applyFrameProtection`, the only place
    the CSP is defined) and a minimal `src/proxy.ts`; `templatecentral:add (auth)` keeps the call by
    wrapping its routing in `route()`. `next.config.ts` no longer sends a CSP or `X-Frame-Options`.
    Responses on `/api/external/*` (the full-stack-pairing backend rewrite) are left untouched, so
    they keep the backend's stricter headers. Build output, optimised images and `favicon.ico` get no
    CSP (not documents).
  - Vite + React: `docker/15-frame-protection.envsh` (sourced by the nginx entrypoint before
    envsubst) always exports `TC_FRAME_ANCESTORS` / `TC_X_FRAME_OPTIONS`, so nginx never sees an
    undefined variable; `nginx.conf.template` reads them.
  - FastAPI: the `CommonSettings` portal-origin setting, validated by `frame_ancestors()` in
    `core/security_headers.py` (`re.fullmatch`).
  - NestJS: the `appConfig` portal-origin setting, validated by `portalFrameAncestor()` in
    `security.setup.ts`; `frameguard` is off only when a valid origin is set.
- `templatecentral:migrate` gains a "Portal framing" recipe (`migrate/portal-frame-ancestors.md`)
  for projects scaffolded before this change.

### Changed
- `nextjs-backend-extraction` detects auth from a `better-auth` import in `proxy.ts`, not from the
  file's presence, because every scaffold now ships `src/proxy.ts`.
- `tc-audit`, `standards/code-standards/nestjs.md`, `standards/full-stack-pairing` and
  `.claude/rules/nextjs.md` describe the new default-deny / portal-origin rule.

---

## [6.1.2] — 2026-10-27

### Fixed
- The repo's `scripts/pre-guard.sh` no longer asks before writing protected-name files (for example
  a `Dockerfile`) whose target resolves, with symlinks and `..` followed, outside the repo root and
  under `/tmp` or a `$TMPDIR` inside a system temp tree, so the scaffold-verify workflow can write
  `/tmp/scaffold-e2e/Dockerfile` (#26). A `$TMPDIR` that is or contains `$HOME` or the repo, or sits
  outside a system temp tree, is ignored. Secret and `.env*` hard blocks still apply in those
  directories; paths that cannot be resolved, anything inside the repo and `~/.claude/**` keep
  asking. Case is folded only on case-insensitive filesystems.
- `/tmp` and `$TMPDIR` are scratch bases only when neither is, or contains, `$HOME` or the repo
  root; an unset or unresolvable `$HOME` disables the exemption.
- `scripts/pre-guard.sh` asks for absolute `~/.claude/{rules,skills,commands}/**` and
  `~/.claude/keybindings.json` (session memory under `~/.claude/projects` stays unprompted), and
  matches the protected-path patterns on the resolved absolute path of a target outside the repo, so a
  symlink cannot reach `~/.claude/settings.json`. The secret check uses the repo-relative resolved
  path for in-repo targets, so a repo under a directory named `secrets` is not blocked wholesale.
- `scripts/pre-guard.sh` follows a symlink target through `readlink` (dangling links included) and
  matches both the secret hard blocks and the protected-path patterns on where the write really
  lands; a symlink it cannot resolve asks instead of being judged by its own name.

---

## [6.1.1] — 2026-10-27

### Fixed
- The seeded `deps` gate now rejects pnpm `audit` suppressions written in YAML flow style
  (`audit: { ignore: [...] }`), with a quoted key (`"audit":`, `'audit':`) or inside a flow
  mapping, and treats any `ignore` under an `audit` key as a suppression. Its final failure
  message now says only audited advisories can be allowlisted and that unaudited packages need
  the missing audit tool installed (or the package made auditable or removed).
- The `deps` gate parses `package.json` instead of matching text, so `pnpm.audit`, `pnpm.auditConfig`
  and any `ignoreGhsas` / `ignoreCves` key are rejected however the file is laid out; invalid JSON
  fails the gate, a leading BOM is ignored, and a `package.json5` or `package.yaml` fails closed as an
  unsupported pnpm manifest format. Only the root manifest is checked (workspace packages are not).
  Known limitation: the YAML complex-key form (`? audit`) in `pnpm-workspace.yaml` is not detected.
- NestJS `RolesGuard` denies a user whose `roles` list holds a non-string entry; a unit test covers it.
- Next.js `hasRole` documents that callers check for a null session first, because the false branch
  also covers a missing session. The seeded `AGENTS.md` notes and `.claude/rules/nextjs.md` list
  `src/lib/authz.ts`.
- The auth skills state the ownership-check rule once (in Rules) instead of twice.

### Changed
- The ecosystem-refresh publish job also checks the research file's content (workflow step: UTF-8 and the
  `last-scanned` frontmatter; `scripts/check-research-content.py`, tests in
  `scripts/check-research-content.test.sh` run in CI: everything below). The cache is plain prose and
  bullet lists, so the guard bans whole constructs: any `<` followed by a letter, `/`, `!` or `?`;
  `](` (links and images), `]:` (reference definitions, however nested or split), `![`; fence lines
  (three backticks or `~~~`); lines indented four or more spaces or by a tab; and lines over 1,500
  characters. It also rejects characters that do not render as visible text: categories Cc (so any
  carriage return, CRLF included), Cf, Co, Zl, Zp; every space separator except U+0020; U+FFFC;
  noncharacters; the whole U+E0000–U+E0FFF block (tag characters, variation selectors supplement and the
  unassigned rest); the unassigned invisible U+2065 and U+FFF0–U+FFF8; variation selectors (U+FE0E and U+FE0F only after a symbol or keycap
  base); Hangul fillers, U+034F, U+17B4/17B5, Mongolian free variation selectors, U+2800 and
  interlinear annotation characters; and runs of three or more combining marks. Other unassigned
  code points are allowed. Known over-blocking: ZWJ emoji, `]:` in prose or type hints, 4-space nested
  lists and three or more combining marks fail. The guard does not judge plain-text instructions; human PR review does. A guard crash
  fails the step instead of reading as clean. Research placeholders are written `{name}`, not
  `<name>`. The workflow stays disabled; the maintainer refreshes manually.
- `tc-audit` floors refreshed (Starlette current stable 1.10.0, floor of record stays in
  `.claude/rules/fastapi.md`; `@nestjs/platform-fastify` checks follow the Nest 12 floor, current
  stable 12.2.0), the 200-line reference-file check exempts the per-stack `source-files.md`
  files (FUTURE.md roadmap item 1), and two checklist items cover the deps gate and the authz seeds.
- `scripts/lint-skills.sh` gains `check_security_seeds_present`: the GitHub and Azure `deps` pipeline
  steps and the deny-by-default authz definitions must stay in the shipped skill files.
- `FUTURE.md` marks the NestJS `strict` item done and Automated Ecosystem Refresh as shipped and
  disabled.

---

## [6.1.0] — 2026-10-26

### Added
- `add (auth)` seeds deny-by-default authorization helpers next to authentication. FastAPI gets
  `src/api/dependencies/authz.py` (`require_roles`, `get_current_roles`, `ensure_owner`); NestJS gets
  `@Roles`, `RolesGuard` and `assertOwner`, with `AuthUser.roles`; Next.js gets `src/lib/authz.ts`
  (`hasRole`, `isOwner`) and a server-only `user.role` field (`input: false`, default `user`). FastAPI
  and NestJS never read roles from the token and start every user with none, so role-gated routes deny
  until the project loads roles from its database. Ownership failures return 404, so ids of other users'
  records cannot be probed. Each stack ships unit tests; the Vite rules and the review checklist gain
  matching lines. FastAPI auth steps 5-10 and NestJS steps 6-12 are renumbered by one; the Next.js SSO
  step is now Step 15.
- Seeded CI gains a `deps` gate in `ci-gates.sh`, run by the GitHub `quality` jobs (TS and FastAPI) and
  the Azure Pipelines template. It audits `pnpm-lock.yaml` (high and critical advisories), `uv.lock` or
  `requirements.txt` (pip-audit, pinned) and fails closed on a missing tool, a network failure or
  unparseable output. There is no label bypass: `.claude/dep-audit-allow.txt` holds
  `<id> <YYYY-MM-DD> <reason>` entries that expire, and `protect-files.sh` asks before editing it.
- Re-sync adds the `deps` gate as a blocking check with no label bypass. A project with no
  `pnpm-lock.yaml`, `uv.lock` or `requirements*.txt` fails with "no lockfile found". Azure projects that
  took the "seed neither" path need the `deps` step added by hand, or by migrate's new health check.
- The `deps` gate audits every ecosystem present (`pnpm-lock.yaml`, `uv.lock` and each
  `requirements*.txt`) and fails when an audit covers no packages. Unaudited Python packages fail and
  cannot be allowlisted. Blocked lines read `<package>: <ids> (<severity>)`.
- Native pnpm suppressions (`auditConfig`, `ignoreGhsas`, `ignoreCves`, `audit.ignore`) are rejected in
  favour of `.claude/dep-audit-allow.txt`, and an allowlist expiry more than 180 days out is malformed.
  The NestJS scaffold no longer seeds an inert `audit.ignore`.
- FastAPI CI installs `uv` when `uv.lock` exists, so the `deps` gate can export it.

### Security
- `ecosystem-refresh.yml` no longer gives the research agent write access. The agent reads web pages, so
  a prompt injection there could previously reach `Write`, `git` and `gh` under a `contents: write`
  token. It now runs in a `research` job with `contents: read`, no shell, and file writes limited to
  `.claude/audit-ecosystem-research.md` and `pr-body.md`. A separate `publish` job, with no LLM,
  validates the uploaded artifact (exactly two regular files, size limits, one changed path) and opens
  the PR.
- `ecosystem-refresh.yml` limits the research agent's `Read`, `Glob` and `Grep` to the checkout (`./**`).
  The publish job deletes its branch and fails with a clear message when the PR cannot be opened, and the
  run attempt joins the branch name. It needs the repository's Actions setting "Allow GitHub Actions to
  create and approve pull requests"; CI does not run on a PR opened by `GITHUB_TOKEN`, so close and
  reopen it to trigger checks.

---

## [6.0.5] — 2026-10-13

### Fixed
- `block-no-verify.sh` no longer blocks `cd <repo> && git commit` from a checkout on a protected branch.
  6.0.4 kept the command's starting directory as a candidate after any `cd`, in case the `cd` failed, so
  committing into a feature-branch repo from a session rooted on `main`/`develop` was blocked. In a
  strict `&&` chain git only runs after every `cd` before it succeeded, so the hook now judges exactly
  the directories its git words run in. A strict chain has no `;`, `||`, `|`, lone `&`, `(`, `)`,
  backtick or newline once `N>&M` redirections are set aside, and every directory change in it is a
  plain literal `cd`/`pushd` at the start of a segment. Anything else (a `cd` inside a subshell,
  `command cd`, `env -C`, an assignment before `git`, a second line) keeps the 6.0.4 candidate set.
  Ported to the OpenCode adapter. `test-harness-kit.sh` 615 passed; adapter hook matrix 157 passed.

---

## [6.0.4] — 2026-10-12

### Fixed

- `block-no-verify.sh` judges a bare `git commit` / `git push` by the branch it can actually land on.
  Claude Code may start hooks from the session's original root, so in a git worktree `$PWD` named the
  main checkout's branch: every worktree commit was blocked when that checkout sat on `main`, and the
  check never looked at the worktree's own branch. The hook now reads the hook input's `cwd`.
- Candidates are that `cwd` plus each literal `cd`/`pushd`/`env -C`/`sudo -D` target found anywhere
  before `git` (`if cd x`, `\cd x`, …), resolved against every candidate so far. Any protected
  candidate blocks, so a `cd` the shell undoes (subshell, `&`, `|`) or that fails cannot hide the real
  directory. Anything the hook cannot resolve exactly also judges the project root, the directory it
  judged before: a variable, `$(…)`, a backtick, `~`, `cd -`, a bare `cd`, `popd`, `eval`, `CDPATH`,
  `GIT_DIR`/`GIT_WORK_TREE`, `--git-dir`/`--work-tree`, or an unresolvable `git -C`. A construct the
  parser misses therefore never leaves the check weaker than before. Checked against the previous hook
  over 248 command × directory combinations: no command it blocked is now allowed.
- Directory changes are collected in a first pass, so a `cd` that runs after `git` in a loop or a
  function still counts. Several `git -C` options chain the way git applies them. `source`, `.` in
  command position, and a function defined in the command also judge the project root. Residual gap:
  a shell function or alias the agent's shell already has (from its snapshot) can change directory
  where no check can see it; only Setup A (project root protected, cwd a feature worktree) is exposed.
- Conservative by design: in a worktree session, `cd "$W" && git commit` still blocks when the project
  root is on a protected branch. A bare `git commit`, or `git -C <literal path>`, works. From a
  protected `cwd`, `cd <feature dir> && git commit` still blocks. Both kit variants (TS, FastAPI).
- OpenCode adapter: the bash-command guard ports the same model, taking the cwd from the tool's
  `workdir`/`cwd` arg. It read one branch from the project root before, so it had the same worktree
  mis-resolution and also ignored `git -C`.

---

## [6.0.3] — 2026-10-10

### Fixed

- Azure DevOps: Step B3 no longer seeds `azure-pipelines/templatecentral-gates.yml` and `.claude/ci-gates.sh`
  when the project's pipelines (including shared templates they extend) already run gitleaks and the
  harness check. A template no pipeline runs was dead weight, and reviewers flagged it as blocking.
  When the checks are missing, the template is seeded and wired into the PR pipeline in the same change.
- Migrate: the Phase 5 re-sync removes an unwired gates template and its gate script.

---

## [6.0.2] — 2026-10-10

### Changed

- Harness: `protect-files.sh` now asks for human approval before CI/CD pipeline edits instead of
  hard-blocking them. Secrets, `.env*` (except `.env.example`/`.env.default`) and cert files stay
  hard-blocked. The re-sync drops `Edit`/`Write` denies on CI and governance paths, because a deny
  outranks the hook's ask and blocks the approved edit too.
  The prompt is now the only stop for CI edits: never add a `permissions.allow` rule or run in a
  bypass mode that would auto-approve Edit on CI paths.
- CI: the secret-scan, changelog, readme-freshness and comment-hygiene gates live once in a seeded
  `.claude/ci-gates.sh`, which GitHub Actions and Azure Pipelines both call. Job names are unchanged,
  so branch-protection required checks keep working.

### Added

- Azure DevOps: Step B3 seeds `azure-pipelines/templatecentral-gates.yml` (a steps template) instead of
  a GitHub workflow that never runs on Azure Repos. Gate errors use `##vso[task.logissue]` there.
- Project-local guards: rules a project adds go in `.claude/hooks/local/` with their own
  `settings.json` entries. A re-sync never touches them, so local rules survive harness updates.

### Fixed

- `protect-files.sh` now guards a whole `azure-pipelines/` folder. 6.0.1 matched only root files named
  `azure-pipelines*.yaml`, which left folder-based pipelines unguarded.
- `user-prompt-guard.py` imports pass ruff (I001/E401).
- `verify-harness.sh` hash-checks `.claude/ci-gates.sh` and `azure-pipelines/templatecentral-gates.yml`, so a
  tampered gate fails the harness check.
- The `ci-gates.sh` secrets gate installs gitleaks into a temp dir (no `sudo`), so it runs on self-hosted agents.
- The PR-only gates fail closed when `origin/<target>` is missing (they used to pass), and the changelog
  gate no longer passes a large PR because of a SIGPIPE under `pipefail`.
- `diff-cover` reads the base branch from `env`, not inline `${{ github.base_ref }}`.
- The documentation kit and the readme gates skip `azure-pipelines/` and `.azuredevops/`, like `.github/`.

---

## [6.0.1] — 2026-10-10

### Fixed

- Next.js: `output: 'standalone'` is now set only when `NEXT_OUTPUT=standalone` (the Docker builder
  stage sets it), so local `pnpm start` (`next start`) no longer warns; the image still runs
  `.next/standalone/server.js`.
- Next.js auth: `next build` no longer logs better-auth's missing/weak-secret messages — the build phase
  gets a throwaway random secret; at runtime a missing `BETTER_AUTH_SECRET` still refuses to start auth.
- The two `Known` Next.js items in 6.0.0 are resolved.

---

## [6.0.0] — 2026-10-10

One release for PR #32. **Breaking:** the harness schema floor moves to 6.0.0 — projects seeded
under 5.x carried inert array-form hooks, and `templatecentral:migrate` now re-syncs them. Default
stacks move to NestJS 12, pnpm 12, Python 3.14 and ESLint 10, and FastAPI + MongoDB defaults to
PyMongo async (Beanie is opt-in on a Python 3.13 pin). Every scaffold and `add` skill was built and
run end to end, and the database paths were verified on real PostgreSQL and MongoDB.

### Real-database verification

Closes the items left open by the end-to-end sweep. Database paths were verified against real servers
(PostgreSQL 18.3 via embedded-postgres, MongoDB 8.2 via the official mongod binary) and the nginx
proxy against a real nginx 1.31 binary — all run from scratch directories, no system installs.

#### Fixed

- **Mongo unique indexes raced first writes:** Mongoose builds indexes in the background, so on a
  fresh database 20 concurrent duplicate sign-ups all succeeded. NestJS `DatabaseModule` and Next.js
  `connectDB()` now await model `init()` (verified: 1 of 20 inserted). Beanie's example model gains a
  unique email index (duplicates were stored).
- NestJS Mongoose test config overrode CI's real `MONGODB_URL`; it now falls back to the placeholder
  only when unset.
- FastAPI SQLAlchemy never verified the database certificate in uat/prod (and could fall back to
  plaintext); Postgres now uses `sslmode=verify-full` outside dev, matching NestJS and Next.js.
- Next.js backend extraction Phase 8 called the backend cross-origin; browser calls now use a
  same-origin `rewrites()` path (gated by `proxy.ts`), server code calls `BACKEND_URL` directly, and the
  phase no longer deletes `/api/health`. CORS changes removed from the extraction leaves.
- nginx `/api/` proxy forwarded `Host $host`, dropping the port; now `$http_host`.

#### Verified, no change needed

- FastAPI PyMongo integration tests (previously always skipped), concurrent 409s, operator rejection;
  NestJS Kysely/Drizzle and Next.js Drizzle + better-auth on real Postgres over TLS; Beanie
  `fetch_links` / BackLink. The earlier Drizzle pagination failure was a PGlite artefact.
- `/auth/session` stays a separate browser endpoint so the token never reaches JavaScript.

### End-to-end sweep of every scaffold; SPA cookie auth

Third, targeted sweep: every scaffold was built and every `add` skill applied end to end on the
current stacks (Python 3.14, NestJS 12, Next 16.4, Vite 8, pnpm 12, ESLint 10), and the harness kit
was seeded into real git repos and exercised with real commits.

#### Added

- **Cookie mode for browser SPAs** in FastAPI and NestJS auth (OWASP CSRF / IETF browser-based apps):
  `__Host-session` HttpOnly/Secure/SameSite=Strict cookie, session-bound signed double-submit CSRF
  (`XSRF-TOKEN` → `X-CSRF-Token`) on unsafe methods, `POST /auth/session` + `/auth/logout`, JSON-only
  login (415 otherwise). Bearer stays for API clients. Requires same-origin: the SPA reaches the API
  through the Vite dev proxy / nginx `location /api/` (full-stack-pairing), `VITE_API_BASE_URL=/api`.
- **One Vite HTTP path:** every backend call goes through `ApiClient` (owned by full-stack-pairing);
  `FetchClient` gains `credentials`, a `requestHeaders` hook, abort-signal pass-through, FormData and
  `keepalive` support — auth adds cookies + CSRF in one place.

#### Fixed — found by running the scaffolds

- FastAPI: tests failed in CI without settings (conftest env seeding); Alembic autogenerated empty
  migrations; pagination crashed at import; concurrent sign-ups returned 500 (now 409); `GET /users`
  and the GitHub route were open to anonymous callers; `PATCH` with `null` corrupted records; argon2
  blocked the event loop (`asyncio.to_thread`).
- NestJS: e2e broke once secrets/DB were required (`test.env` + DB overrides); `pnpm install` failed on
  esbuild builds; migration runners and `drizzle.config.ts` never loaded `.env`; Kysely `Migrator`
  import moved to `kysely/migration`; error filter failed ESLint 10 and clobbered `Retry-After`;
  pagination only worked with Drizzle and never registered its module; Drizzle connected without TLS.
- Next.js / Vite: `next build` failed after auth (secret now enforced at runtime); the auth route
  escaped request logging; better-auth's default Drizzle adapter breaks on Drizzle v1 (new step);
  forged session cookies could create data; "public" pages were login-gated; Vite sent no session
  cookie; inconsistent response shapes (Vite parses the bare bodies its backends return, Next keeps
  `{ data }`); one canonical project schema; login page a11y (axe: 0 violations); Next Drizzle TLS.
- Kysely migrations use the next unused number; NestJS logging no longer double-logs after
  error-handling; `eslint-plugin-sonarjs` pinned to 4.2.2 in all three TS stacks.
- Harness: migrate Phase 4 never ran kit Step G (no AGENTS.md tail, stale hashes) and wrote the
  version marker after hashing; the README-freshness CI gate failed every harness-only PR; Phase 5d
  overwrote `ci.yml` (blocked by the seeded guard) and used a `path` variable that breaks zsh.
- Repo guards catch bare `secrets` directories and `cd sub && cat .env`.

### gitleaks CLI, PyMongo-async default, deepmerge audit scope

Implements the recommendations from research into the items left open by the stack upgrades.

#### Changed

- Seeded CI runs the MIT gitleaks CLI (v8.30.1, SHA-256-verified) instead of `gitleaks-action`, so
  organisation-owned repos no longer need a `GITLEAKS_LICENSE` secret (the action also bundled an old
  scanner and a proprietary EULA). PRs scan only their own commits (`origin/<base>..HEAD` —
  `--first-parent` would scan nothing on GitHub's merge HEAD); pushes to `main` scan full history. The
  kit adds an Azure Pipelines equivalent and notes push protection as the third secret layer.
- Seeded lefthook uses `gitleaks git --pre-commit --staged` (`gitleaks protect` is deprecated);
  seeded `.gitleaks.toml` uses `[[allowlists]]`.
- FastAPI + MongoDB defaults to PyMongo `AsyncMongoClient` (new `pymongo-async.md` + auth add-on:
  repository layer, `_id`↔`id` mapping, allow-listed `$set` updates against NoSQL injection, ObjectId
  validation, TLS outside dev). Beanie is opt-in and pins the project to Python 3.13 (every Beanie
  release since 2.0.1 caps `<3.14`); floor `beanie>=2.2,<3` fails loudly instead of resolving 2.0.0.
- NestJS: scoped `audit.ignore` for the deepmerge advisory pulled in by nestjs-zod (only reached during
  OpenAPI generation, never request data; removed when nestjs-zod drops deepmerge) and
  `--disable-proto=delete` in the production image. Audits now review every ignore entry.

#### Fixed

- FastAPI skills pass the scaffold's own ruff/pyright: `Annotated` dependencies (B008/FAST002),
  `datetime.UTC`, a single scoped `pyright: ignore[reportCallIssue]` for settings, py3.13-safe `except`
  tuples; Beanie router returns `UserResponse`, creates its schemas and closes the client on failed
  startup; Beanie models must not use `from __future__ import annotations` (silently breaks links).
- FastAPI backend extraction now completes auth integration for its database layer (Phase 7).

### Stack upgrades: NestJS 12, pnpm 12, Python 3.14

Clears the items deferred by the earlier passes. Every upgrade was verified by installing and
running freshly extracted scaffolds.

#### Changed — stack upgrades

- **NestJS 12** (`@nestjs/*` ^12.1.2, swagger ^12.0.2, nestjs-pino ^5.3.1; Node `^24.15.0 || >=26`).
  Projects stay CommonJS and load Nest's ESM packages via `require(esm)`. Verified: build, unit/e2e,
  auth + throttler + logging smoke, identical error mapping to Nest 11. nestjs-zod kept (works on 12,
  peer warning only). The `overrides: fastify` workaround is gone (Nest 12.1.2 bundles fastify 5.12.5).
- **pnpm 12** (`packageManager: pnpm@12.10.1`). Every `pnpm-workspace.yaml` key verified valid; unknown
  keys now fail installs. Seeded CI: `pnpm/action-setup` v6.1.0 (the floating `v6` tag lacks pnpm 12
  support — pin the SHA) and `gitleaks-action` v3.0.0 (Node 24 runtime; v2 stops working without Node 20).
- **Python 3.14** for FastAPI (Docker `python:3.14.8-slim`, ruff `py314`, pyright, CI). Floors raised for
  security advisories missed by the previous scan: Starlette ≥1.3.1 (High form-limit DoS), python-multipart
  ≥0.0.31; pydantic ≥2.12 for 3.14 support.

#### Fixed

- FastAPI scaffold's `HTTPException` handler sent JSON bodies on 204/304 (uvicorn reset the connection);
  removed in favour of FastAPI's default. `add (error-handling)` keeps its envelope but sends no body for
  no-body statuses.
- FastAPI unhandled 500s were sent without security headers (the handler runs outside user middleware);
  headers now live in `core/security_headers.py` and are attached by both handlers.
- FastAPI scaffold now writes a README like NestJS (the documentation kit only appends to it).
- NestJS e2e template uses the same UUID `genReqId` as `main.ts`; `nest-verify` no longer runs `tsc` twice.
- `nestjs-mongoose` split into base + IAM + auth add-ons (typical run 355 → 173 lines); backend extraction
  loads the Mongoose auth add-on in Phase 7.
- Cross-references from the harness-kit split name the file that holds each step; migrate Phase 4 lists
  the verify commands the scaffolds actually seed.
- `CODE_OF_CONDUCT.md` routes reports to the maintainer privately instead of Security Advisories.
- AI PR Review: `ai-review.yml` restored to match `main` so the review can run on this PR.

### Smaller runtime loads; ESLint 10

Second fresh-eyes pass, focused on agent latency and the items deferred by the first sweep.

#### Changed — smaller runtime loads (Anthropic progressive-disclosure guidance)

- `scaffold/shared/harness-kit.md` is now an index plus `harness-kit-{ts,fastapi,enforcement,finalize}.md`;
  a scaffold run loads only its stack's hooks (TS 1996 → 1443 lines, FastAPI 1996 → 1495). Step
  letters and the index path are unchanged, so existing "harness-kit Step X" references resolve.
- `migrate/general` split into Phases 0–3 plus `phase-4-upgrade.md` and `phase-5-health-check.md`
  (unmarked-project run 557 → 218 lines). The router loads the kits next to the phase file so every
  chain stays within two `cat` hops; an up-to-date project still runs the Phase 5 health check.
- `add/redaction` hook split per runtime (971 → 585 lines per run); `nestjs-kysely` split into a base
  leaf plus IAM and auth add-ons (typical run 581 → 341 lines). RDS CA-bundle steps live in the base
  leaf, so password-auth RDS users get them too.
- `scripts/test-harness-kit.sh` and the harness lint checks read the split kit files.

#### Changed — toolchain

- TS scaffolds on ESLint 10 (`eslint ^10.12.0`, `@eslint/js ^10`), verified by installing and linting
  each full scaffold. NestJS uses `sourceType: 'module'` (works around an ESLint 10 scope bug with
  `commonjs` + `projectService`) and `@fastify/static ^10` (the platform-fastify peer).
- mutmut floor ≥3.6.0 (`source_paths`); Stryker declares `@stryker-mutator/vitest-runner` explicitly
  (pnpm's isolated layout hides it from plugin discovery). Both verified by real runs.

#### Fixed

- NestJS `main.ts` didn't compile: fastify ≥5.12.1 dropped numeric `trustProxy`; `TRUST_PROXY` is now
  `*` or an IP/CIDR list (two-hop lists both proxies) across scaffold, `.env.example` and `add (auth)`.
- NestJS request IDs: `genReqId` moved to `FastifyAdapter` (the pino-http option was ignored on Fastify).
- NestJS logging: `user_id` was null in handler logs and duplicated on completion lines; now set with
  nestjs-pino `assign()`. Tier 1 replaces the scaffold's 5xx log instead of adding a second one.
- NestJS 5xx `HttpException` messages no longer reach clients.
- FastAPI `ForwardedHostMiddleware` had no effect (Starlette reads the Host header); dev Docker stage
  lacked runtime packages; two-hop `TRUST_PROXY` docs made every client look like the ALB;
  `ENVIRONMENT` is a `Literal`; security headers wrap CORS; Server header off; strict CSP
  (`default-src 'none'`) and `Cache-Control: no-store` outside dev.
- Backend extraction to NestJS left auth `501` stubs for every ORM (database phase ran before auth);
  Phase 7 now completes auth integration for Kysely, Drizzle and Mongoose.
- Repo scripts pass shellcheck (CI's first run flagged three findings).
- `SECURITY.md` support policy, `FUTURE.md` status notes, OpenCode plugin path, PR/issue templates.

### Fresh-eyes sweep; this repo's own harness

Fresh-eyes sweep of every skill, script and workflow, with each change re-reviewed by an
independent pass. Focus: correctness of generated code, security, agent token cost, and a
harness that blocks only what must be blocked.

#### Security — this repo's own harness

- `.claude/settings.json` hooks moved to the exec form (`command` + `args` with `${CLAUDE_PROJECT_DIR}`),
  with timeouts and `permissions.deny` Read rules for secret files.
- `scripts/pre-guard.sh` (Edit/Write/NotebookEdit/Read/Grep): hard-blocks secret and `.env` files
  (`.env.example` and other templates stay editable); asks before editing agent-instruction files
  (`AGENTS.md`, `CLAUDE.md`, `CONSTITUTION.md`, `GEMINI.md`, `.claude/rules|skills|commands`),
  harness, plugin-manifest, MCP and CI files. Case-insensitive, `./`/`..`-folded, safe JSON output.
  Reading instruction files needs no approval.
- New `scripts/bash-guard.sh`: blocks shell reads of existing secret files (globs, `$PWD`, `~`,
  Claude's current directory) and writes that would create one; ignores heredoc bodies and plain
  mentions of `.env`, so normal grep/sed work is unaffected.
- New `scripts/post-edit-lint.sh`: lint feedback only for files that affect it, returned as
  `additionalContext` with file:line (the previous plain-stdout hook never reached Claude).

#### Fixed — generated code

- `add (redaction)` hooks read `tool_output`; the PostToolUse field is `tool_response`, so nothing
  was ever masked.
- Auth/database: invalid `drizzle(client, { schema })` call for the pinned RC; NestJS Mongoose
  `expiresIn` type error; Beanie `InvalidId` never caught and missing user service; Mongoose failed
  connections cached forever; commented-out code that failed the scaffold's own lint; Vite login/logout
  missing the CSRF token; argon2 dummy hashes that leaked user existence through timing.
- Endpoints/pagination/integration: business logic moved out of controllers and route handlers;
  malformed JSON and validation errors return 400 instead of 500; unbounded page/sort inputs capped;
  integrations map upstream errors without leaking details and keep tokens as secret types; Vite page
  examples that didn't compile; wrong `/api/` prefix and incomplete query keys in Vite pagination.
- Logging: `require_role` became a client-controlled query parameter; outbound-HTTP logging used an
  inbound-only interceptor; pino import broke the Next.js Edge runtime; request IDs lost on error logs.
- Migrate/standards: auto `git add -A && commit` removed from backend extraction; RDS IAM pools now
  load the CA bundle; FastAPI IAM Alembic uses the shared engine with psycopg 3; Next.js validation no
  longer claims ZodError returns 400 without the error-handling capability.
- Scaffold UI (Next.js, Vite): accessible form errors, landmarks and heading order, focus rings,
  `prefers-reduced-motion`, loading/error/empty states, theme toggle hydration fix, plain sentence-case copy.

#### Added — comment and suppression linting (all four scaffolds)

- TypeScript: `reportUnusedDisableDirectives` / `reportUnusedInlineConfigs` as errors,
  `@eslint-community/eslint-plugin-eslint-comments` (descriptions required on directives, no blanket
  disables); sonarjs `todo-tag`/`fixme-tag` lowered to `warn` so TODOs with context stay allowed.
- FastAPI: Ruff `PGH003`, `PGH004`, `RUF100`, `TD005` alongside `ERA`. Migrate recommends the same set.

#### Changed — speed, tests and CI

- `lint-skills.sh` runs in ~1.5s instead of ~9s with byte-identical results; shared helpers replace
  ~40 duplicated blocks. `validate-manifest.sh` and `validate-scaffold-configs.sh` deduplicated.
- New `scripts/test-harness-kit.sh`: 407 regression cases extracted from `harness-kit.md` (both stack
  variants), wired into CI. `pre-guard.test.sh` covers both repo guards (58 cases). OpenCode adapter
  brought to parity with the Claude Code guards (81 cases).
- Workflows: `actions/checkout` v7.0.1 (SHA-pinned), `ubuntu-24.04` everywhere, explicit least-privilege
  permissions and timeouts on every job.
- Skill runtime token cost cut: changelog sections removed from runtime files, duplicated tables and
  prose consolidated (e.g. cleanup 133 → 71 lines, drift-check 124 → 78).

### Seeded hooks never ran (harness schema 6.0.0)

#### Fixed — seeded Claude Code hooks never ran (harness schema 6.0.0)

Every hook in the seeded `.claude/settings.json` was written with an array-valued `command`
(`"command": ["bash", ".claude/hooks/x.sh"]`). Claude Code silently ignores that shape — verified
by execution on Claude Code 2.1.273, where an array-form hook never fired and the documented
`"command": "bash", "args": [...]` form did. Our own lint check and the `/tc-audit` Step 3H
checklist *required* the inert form, so projects scaffolded or migrated under harness schema 5.x
had no live in-agent guards (`.env` protection, `--no-verify` block, Stop test gate). The git-hook
and CI layers were unaffected.

- **Hook form**: every hook entry is now `"command": "<bin>", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/<x>"]`
  with an explicit `timeout`. Every script `cd`s to `$CLAUDE_PROJECT_DIR` first (guards fail closed,
  feedback hooks fail open), so hooks keep working after Claude changes directory.
- **Lint**: `check_hook_command_uses_args_array` now fails on any array-valued `command` and on any
  `.claude/hooks/` path without the `${CLAUDE_PROJECT_DIR}` prefix.
- **Schema floor 5.0.0 → 6.0.0**: `templatecentral:migrate` Phase 0 now routes `@5.x` projects to a
  harness re-sync that replaces array-form entries instead of keeping them alongside.

#### Fixed — harness behaviour (found by executing every seeded script)

- `post-edit-typecheck.sh` feedback now reaches Claude via `hookSpecificOutput.additionalContext`
  (plain stdout on exit 0 only reaches the debug log). `post-tool-failure.sh` removed — Claude already
  sees tool errors. Seeded hooks: 10 → 9.
- `subagent-stop.sh`: honours `stop_hook_active`, skips read-only `Explore`/`Plan` subagents, skips
  clean trees, uses `--incremental`.
- `protect-files.sh`: case-insensitive matching (`.ENV` on case-insensitive filesystems), `./` prefix
  stripping, symlink-safe root resolution, safe JSON for the governance "ask" prompt, `NotebookEdit` coverage.
  `permissions.deny` lists explicit `.env` variants (a catch-all `Read(**/.env.*)` also blocks editing
  `.env.example`, since Read denies now apply to Edit/Write) plus `*.pem`/`*.key`. Sandbox documented as opt-in.
- `block-no-verify.sh` rewritten as a per-segment git parser: closes `git push --no-verify`,
  `--force-with-lease`, `HEAD:main` refspecs, `git config core.hooksPath`, `git -C`, and apostrophe-in-message
  bypasses; no longer blocks `git log -n` / `grep -n`.
- `user-prompt-guard`: no longer blocks "disregard your last suggestion"-style prompts or loopback DB URLs.
- `skill-usage-log.sh`: matcher `Skill` + `tool_input.skill` (was `Skill__.*`, which never matched).
- `stop-checks.sh`: exits early on a clean tree; documents the 8-continuation cap (`CLAUDE_CODE_STOP_HOOK_BLOCK_CAP`).
- Lefthook: local gitleaks now actually blocks (dropped `|| true`); TS pre-commit runs sequentially
  because the lockfile step runs `pnpm install`; whitespace-safe file loops; commit-msg accepts
  `type(scope)!:`, `Revert`, `fixup!`, `squash!`, `amend!`, `Merge`.
- `verify-harness.sh`: fails on a malformed, empty or placeholder manifest; `sha256sum` fallback.
- AGENTS.md is re-hashed after Step G's final write, so a fresh scaffold no longer reports it as MODIFIED.
  Next.js, NestJS and FastAPI scaffolds now hash `CLAUDE.md` like Vite + React already did.
- CI: removed the `pnpm/action-setup` `version` input that conflicts with `packageManager`; checkout,
  setup-node and setup-python moved to v7 (SHA-pinned, SHAs verified); `cache: pip`; `timeout-minutes`;
  gitleaks-action gets `GITHUB_TOKEN` and `GITLEAKS_LICENSE`.
- `add (redaction)`: hook wiring moved to the exec form; fail-open warnings surface via `systemMessage`.

#### Security — stack version floors

- Next.js floor ≥16.3.8 (critical unauthenticated RCE security advisories; no 16.2.x fix).
- `@nestjs/platform-fastify` ≥11.2.4 (path-scoped middleware bypass advisory); `fastify` ≥5.12.5 via
  direct dependency and `pnpm-workspace.yaml` override (Nest 11 bundles an affected fastify).
- better-auth ≥1.7.7 (critical OAuth advisories); 1.7 breaking changes documented.
- pnpm pin → 11.28.5 (≥11.11.0 for path-traversal and secret-exfiltration advisories).

#### Changed — audit infrastructure

- Ecosystem research cache rescanned (2026-10-09): 33 hook events, Stop-hook cap, `omitClaudeMd` on
  custom subagents, exec-form semantics, permissions/sandbox changes.
- `/tc-audit` Step 3H corrected and extended (exec form, `additionalContext`, timeouts, SubagentStop
  guards, gitleaks blocking, manifest integrity, hash ordering). AGENTS.md subagent blind-spot section updated.

### Known

- Organisation repos that keep `gitleaks-action` need `GITLEAKS_LICENSE`; the seeded CI no longer uses it.
- Beanie 2.0.1–2.2.0 cap `Requires-Python <3.14` — Beanie stays opt-in on Python 3.13 until upstream lifts it.
- nestjs-zod pulls `deepmerge`, which has an unreviewed advisory with no fix (OpenAPI generation only);
  scoped `audit.ignore` until nestjs-zod drops it.
- `ai-review.yml` stays on `actions/checkout` v6.0.2 (the claude-code-action workflow must match `main`);
  bump it and claude-code-action in a follow-up PR.
- `block-no-verify.sh` and `bash-guard.sh` are pattern guards; lefthook and CI are the backstop.
- Next.js: `next start` warns with `output: standalone`; `next build` logs a non-fatal better-auth secret
  message (the secret is enforced at runtime).

---

## [5.15.0] — 2026-08-13

### Added — static-analysis coverage (all four stacks)

`eslint-plugin-sonarjs` was installed in all three JS/TS scaffolds but only one rule
(`no-commented-code`) was ever wired up. FastAPI's Ruff `select` was similarly minimal
(`E4,E7,E9,F,I,ERA`). Both expanded to the plugins' real rule catalogs, verified empirically
(not from memory) against the actual generated scaffold source before enabling anything.

- **NestJS, Next.js, Vite+React**: `eslint.config.mjs` now extends `sonarjs.configs.recommended`
  (~206 of 268 rules at `error` for the `4.1.0`-pinned nestjs/nextjs stacks; ~217 of 280 for
  vite-react's `4.2.0`) instead of one hand-picked rule — bugs, hardcoded-secret/weak-crypto/
  insecure-JWT-and-cookie security rules, code smells, test hygiene, and React/JSX rules. Two
  scoped overrides: `src/components/ui/**` (generated shadcn primitives) turns off
  `prefer-read-only-props`; test files turn off `no-hardcoded-secrets`/`no-clear-text-protocols`
  so fake fixtures don't false-positive. Discovered and fixed the real footgun: mixing
  `sonarjs.configs.recommended` with a separate `plugins: { sonarjs }` block throws `Cannot
  redefine plugin "sonarjs"` — every block touching sonarjs rules now reuses one shared plugin
  reference.
- **FastAPI**: `pyproject.toml` `[tool.ruff.lint] select` gains `S` (bandit security), `B`
  (bugbear), `FAST` (FastAPI-specific — e.g. redundant `response_model`), `SIM`/`C4`/`RET`
  (code smells), `PT` (pytest style), `PIE`, `UP`. A per-file-ignore turns off `S101`/`S105`
  under `test/**` (assert-use and fixture literals aren't real findings). `PL`, `ANN`, `ARG`,
  `TRY`, `EM`, `DTZ` deliberately deferred — each mixes real findings with noise or needs
  per-repo tuning; documented in the `select` comment.
- Verification method: extracted the actual generated source from `source-files.md`/
  `config-files.md` for all four stacks into real project layouts, ran `pnpm install`/`pip`
  installs at the pinned versions, and ran the exact commands each scaffold's completion gate
  runs (`prettier`, `eslint`, `tsc --noEmit`, the Next.js route-logging script, `ruff check`).
  Fixed every real finding surfaced: 3 redundant `response_model=` args, 5 dead `pass`
  statements, a verbose `Generator[X, None, None]` typing, an un-parenthesized-vs-parenthesized
  `@pytest.fixture()` drift (FastAPI); one pre-existing nested ternary in NestJS's `main.ts`
  that the newly-enabled `sonarjs/no-nested-conditional` rule caught — extracted into a
  `resolveTrustProxy()` helper, which also incidentally fixed a `sonarjs/function-return-type`
  finding along the way.

### Fixed — full-repo audit (all four stacks + cross-stack harness)

Five parallel static reviews (every skill file read in full against accuracy/security/quality
checklists, against a fresh 2026-08-01 ecosystem research scan) surfaced 4 HIGH and ~15 MEDIUM
findings across 65 files. One flagged item (AWS Responsible AI Lens "10 dimensions") was
independently re-verified against the live AWS doc and found to be **correct** — the research
cache had conflated it with a different lens's "8 core dimensions" preamble; the cache itself
was corrected so it isn't re-flagged.

**HIGH:**
- `skills/scaffold/shared/harness-kit.md` + `.claude/skills/tc-audit/implementation.md`: 5
  locations claimed "PostCompact is observability-only and cannot inject context" — no longer
  accurate. PostCompact's stdout is injected as context after compaction; `SessionStart` stays
  the seeded mechanism because it additionally covers resume/startup, not because PostCompact
  is incapable. This claim also shipped into every scaffolded project's own `AGENTS.md`
  template — fixed there too.
- `skills/add/auth/nestjs.md`: told users to append a *second* top-level `allowBuilds:` key to
  `pnpm-workspace.yaml` instead of uncommenting the stub the scaffold already left for exactly
  that purpose. Duplicate YAML keys silently drop the earlier `lefthook`/`@scarf/scarf` entries.
  Fixed both the scaffold's stub (moved inside the real block, commented) and the instruction.
- `skills/add/auth/vite-react.md`: Steps 3–4 dropped `export` from `DEV_USER` and dropped its
  import in `login-card.tsx` — applied together, the example doesn't compile.
- `skills/scaffold/vite-react/source-files.md`: the base scaffold's own dev-bypass comment told
  readers to "remove this block before going to production," directly contradicting the
  `add (auth)` skill's explicit rule that the `ENV.IS_DEV` guard must never be removed.

**MEDIUM (highlights — see individual diffs for the full list):**
- NestJS: `TRUST_PROXY`/`LOG_LEVEL` were read via bare `process.env.X` in `main.ts`/
  `app.module.ts`, and `JWT_SECRET`/`DATABASE_URL`(×2)/`MONGODB_URL`/`GITHUB_TOKEN` were added
  via `process.env.X!` + a hand-rolled startup guard across 5 different `add`/`database` skills
  — all contradicting the scaffold's own documented SSOT ("prefer adding the field to
  `envSchema`… over a bare `process.env.X!`"). All 6 env vars now flow through `envSchema`
  (validated at Zod-parse/module-import time, before Nest's DI container even exists); the
  hand-rolled guards are gone since the schema throws first. Verified live: booting with an
  invalid `LOG_LEVEL` now fails loudly with a Zod validation error instead of silently falling
  through, and a normal boot with `TRUST_PROXY=` unset correctly resolves to no proxy trust.
- NestJS: a file-upload handler in `standards/validation-patterns/nestjs.md` didn't catch the
  exception Fastify's `toBuffer()` throws on an oversized file — that's a plain `Error`, not an
  `HttpException`, so it bypassed `HttpExceptionFilter` and fell through as an unformatted 500,
  contradicting the project's own documented error-handling contract. Now converted to
  `PayloadTooLargeException` at the boundary.
- FastAPI: a logging example's auth events referenced a `User` object with `.roles` and an
  undefined `create_token_response()` helper — the real `get_current_user()` returns a bare
  `str`, and neither helper nor a `/logout`/`/token/refresh` route exists in the base `add
  (auth)` skill. Rewritten against the actual contract; a dead `request.state.user_id` read
  (nothing ever sets it) now documents the one-line wiring needed once auth is added.
- FastAPI: `validation-patterns/fastapi.md` suggested plain `BaseModel` for responses to
  "same-stack Python consumers" vs `BaseResponseSchema` for JS frontends — a distinction that
  doesn't exist anywhere else in the skill set (every frontend this repo scaffolds is JS) and
  risked skipping camelCase serialization. Standardized on `BaseResponseSchema`.
- Next.js: `minPasswordLength: 12` cited as "OWASP recommended minimum" — current OWASP
  guidance treats <15 chars as weak without MFA (this config has no MFA). Bumped to 15.
  better-auth's actual default hasher is scrypt, not argon2id, despite the skill implying
  otherwise — documented the real default and the `@node-rs/argon2` override.
  A page-level error boundary used `console.error` instead of `logError()`, bypassing the
  project's redaction-aware log pipeline.
  Version floor bumped `next`/`eslint-config-next` `^16.2.11` → `^16.2.12`;
  `@nestjs/platform-fastify` (and siblings) `^11.1.27` → `^11.1.28` — current per the
  ecosystem research scan, no new advisory beyond what was already addressed.
- Vite+React: a `visibilitychange` listener was attached to `window` instead of `document` —
  per spec the event fires on `document` and doesn't bubble, so the tab-hide log-flush path
  silently never ran. An architecture diagram in `add/integration/vite-react.md` implied
  `clients/` depends on `schemas/`, backwards from the actual code and the file's own text.
  Both Dockerfiles (nestjs, nextjs) were nearly broken by an over-eager first pass at removing
  a "dead" `ARG NODE` — turned out both have a real `FROM ${NODE} AS prod` stage (vite-react's
  prod stage runs NGINX, not Node, so its `ARG NODE` genuinely was dead and stayed removed).
  Caught before landing by re-deriving `FROM` usage with a corrected grep rather than trusting
  the first (buggy) one.
- `skills/add/ai-security/implementation.md`: AWS Responsible AI Lens dimension count
  re-verified as correct (see above) — no change needed, despite being flagged.

### Changed — audit infrastructure

- `scripts/lint-skills.sh`: new `check_hook_command_uses_args_array` — every `.claude/hooks/`
  hook command across `skills/` now uses the `args[]` exec form (`["bash", ".claude/hooks/
  x.sh"]`) instead of a shell string, closing a gap the audit skill itself already required
  (`tc-audit/implementation.md`'s own Step 3H checklist) but the harness kit's own hook
  definitions didn't follow — 20 occurrences in `scaffold/shared/harness-kit.md` plus 2 more in
  `add/redaction/implementation.md`, a file that turned out to be missing from `tc-audit`'s own
  Step 2 file inventory entirely. Added it to the inventory so it's covered going forward.

### Fixed — IDE-preview-breaking security headers + deep empirical resweep (all four stacks)

Investigated a report that scaffolded Next.js projects disable IDE-embedded preview panes.
Root cause: `X-Frame-Options: DENY` and CSP `frame-ancestors 'none'` applied unconditionally
to every route in `next.config.ts`'s `headers()` — which runs during `next dev` too (confirmed
against live Next.js docs), and browsers enforce both even on localhost, blocking any preview
mechanism that renders via `<iframe>` (most IDE preview panes do). The same root cause existed
in NestJS (`@fastify/helmet`, protecting its own `/docs` Swagger UI) and FastAPI
(`SecurityHeadersMiddleware`, protecting its own `/docs`). Fixed identically in all three: both
headers now apply only when the environment is not dev, verified live by booting real dev and
prod servers and curling the actual response headers in each. Vite+React needed no fix — its
equivalent headers live only in the production `nginx.conf.template`, never touching the Vite
dev server.

Fixing NestJS surfaced a second bug in the process: `xFrameOptions: { action: 'DENY' }`
(uppercase) — the installed `@fastify/helmet` type wants lowercase `'deny'`. A first attempt at
disabling the CSP directive in dev (`[]`) was also wrong — Helmet's own default for an unset
`frame-ancestors` is `'self'`, which would still block a cross-origin IDE webview; `null` is
what actually omits the directive. Both caught by reading real compiler/runtime output against
the actually-installed package versions, not by inspection.

That near-miss motivated a deeper pass: four parallel agents, one per stack, each doing a fresh
real extraction of the actual generated scaffold source, a real dependency install, a real
build, and a real dev-server boot with curl checks — then cross-checking every security- or
correctness-relevant library API surface against installed type definitions or current docs
rather than assumption. Findings, all fixed and re-verified live:

- **FastAPI**: Swagger UI, ReDoc, and the raw OpenAPI schema were never actually disabled in
  production (`docs_url`/`redoc_url`/`openapi_url` were never conditioned on `ENVIRONMENT`) —
  confirmed via `curl` returning 200 with `ENVIRONMENT=prod`. Now `None` outside dev, confirmed
  404 in prod.
- **FastAPI**: uvicorn's own startup/access logs silently bypassed the structlog JSON pipeline
  the code claims unifies them — confirmed by booting in both dev and prod and observing
  uvicorn's logs stay in its own plain-text format in prod too. Fixed via `log_config=None` in
  `main.py`'s programmatic path, and a new `src/core/uvicorn_log_config.json` (clears uvicorn's
  own handlers, re-enables propagation to root) passed via `--log-config` in
  `docker-entrypoint.sh`'s CLI path, which bypasses `main.py` entirely. Verified live: uvicorn's
  own log lines now emit as structured JSON through structlog in prod.
- **FastAPI**: `requirements-dev.txt`'s `httpx` triggers a `StarletteDeprecationWarning` on the
  installed Starlette version, which now tries `httpx2` first internally — independently
  confirmed by reading Starlette's own installed `testclient.py` source. Swapped in
  `requirements-dev.txt` only (the several unrelated `httpx.AsyncClient` outbound-request usages
  elsewhere are a different, unaffected use of the library).
- **FastAPI**: `.claude/rules/fastapi.md` listed `asgi-correlation-id` alongside `structlog` as
  if both ship by default — only `structlog` does; correlation IDs are opt-in via
  `templatecentral:add (logging)`. Reworded to match this file's own existing convention for
  other opt-in pieces.
- **Vite+React**: `add/logging/vite-react.md`'s `Omit<LogEntry, 'timestamp'>` silently lost its
  required-property check — a `[k: string]: unknown` index signature collapses `keyof LogEntry`
  to `string`, so `Omit` no longer knows `level`/`label` are required. Reproduced from a clean
  base (0 errors) to a real `tsc`/`pnpm build` failure immediately after adding this file, then
  fixed by splitting the index-signature type out (`LogFields`) from the full entry type.
- **NestJS**: `JWT_EXPIRES_IN: z.string()` was too wide for `@nestjs/jwt`'s actual `expiresIn`
  type, which wants a number of seconds or `ms`'s branded `StringValue` — confirmed via a real
  `tsc` error. The first fix attempt (`import { ms, type StringValue } from 'ms'`) was itself
  wrong: `ms`'s published `latest` tag is still 2.x (the `StringValue`-exporting rewrite is
  unreleased, only on `beta`/`canary`/`nightly` tags) — caught by checking `npm view ms
  dist-tags` directly rather than trusting docs describing the unreleased version. Corrected to
  the real 2.x shape: default import, `@types/ms` (which backports `StringValue` as a namespace
  member) added as an **explicit** devDependency, since pnpm's strict `node_modules` won't
  expose a transitive-only `@types` package to `tsc`.
- **NestJS**: Kysely's `Migrator`/`FileMigrationProvider` moved to a `kysely/migration` subpath
  in the installed version — the root export is now a self-documenting compile-time redirect
  (`KyselyTypeError<"import from 'kysely/migration' instead">`). Fixed the import split; a
  cascading `implicitly has an 'any' type` on the migration-results callback resolved
  automatically once the root cause was fixed.
- **NestJS**: the base `eslint.config.mjs` never configured `argsIgnorePattern: '^_'` (unlike
  Next.js's, which does) even though skill files rely on the `_`-prefix "intentionally unused"
  convention (e.g. the auth skill's stub methods) — a real `eslint` run surfaced two false
  failures. Added the same rule override Next.js already has.
- **NestJS**: the Kysely and Mongoose IAM database variants added their env vars
  (`DATABASE_HOST`/`PORT`/`USER`/`NAME`, `RDS_CA_BUNDLE_PATH`, `MONGODB_HOST`/`DB_NAME`) via raw
  `process.env.X!` instead of `envSchema`, inconsistent with the convention applied everywhere
  else this session. Brought in line (also updated the byte-equality-guarded `migrate/` copy and
  the lint script's anchor text so the drift check keeps working).
- **Next.js**: the auth skill's dev-login bypass was non-functional out of the box —
  `dev@local` fails better-auth's own email validator (rejects single-label domains) on both
  sign-in and sign-up, confirmed via live `POST` requests returns `400 INVALID_EMAIL`. Fixed the
  domain and added a check on the sign-up fallback's own error so a double failure no longer
  redirects to a page the user isn't actually authenticated for.
- **Next.js**: "better-auth uses stateless JWE-encrypted cookie sessions — no database
  required" is misleading — omitting `database` actually falls back to `@better-auth/
  memory-adapter` (volatile, in-process). Confirmed both empirically (signed up, restarted the
  server, login failed — account gone) and against better-auth's own source comment ("memory
  adapter (volatile in-memory storage)"), which contradicts a "Stateless Auth" blog post's own
  framing of the same fallback. Reworded to describe the actual behavior (non-persistent,
  single-instance-only) rather than repeat the misleading "stateless" framing.
- **Next.js**: `sonarjs/no-hardcoded-passwords` (from this session's earlier `sonarjs.configs.
  recommended` adoption) fires on the auth skill's `DEV_PASSWORD` constant, breaking `pnpm
  check` for anyone following the skill exactly — confirmed via a real `eslint` run. Added a
  scoped `eslint-disable-next-line` with a reason, matching this repo's established
  "suppress the instance, not the rule" convention.

---

## [5.14.0] — 2026-08-05

### Fixed — full-repo audit (all four stacks)

A full audit ran in two passes: 5 parallel static reviews (every skill file read in full
against accuracy/security/quality checklists) plus 4 parallel build verifications (actually
scaffolding, installing, and building each stack), followed by empirical re-verification of
every fix and a follow-up maintainability sweep for duplication/dead code/comment quality.

**Harness (affects every scaffolded/migrated project, all stacks):**
- lefthook installed a stub config before the real `lefthook.yml` existed (Step 4's
  `pnpm install` ran the `prepare` script first), so pre-commit/pre-push hooks never
  activated on a fresh scaffold. Fixed with an explicit re-install step after `lefthook.yml`
  is written.
- `pnpm test --run` (NestJS, Vite-React) expanded to `vitest --run --run`, which crashes
  Vitest 4 outright — this permanently blocked the seeded Stop hook on every fresh scaffold.
  Fixed at every call site (`harness-kit.md`, both scaffolds, `migrate/general`, `test`).
- Step H ("Install Claude Code plugins") only registered marketplaces, never installed
  anything — added the missing `claude plugin install` calls.
- Added `check_duplicated_iam_blocks_match` and a byte-equality lint guard for other
  security-sensitive blocks duplicated across `add/`/`migrate/` skill pairs, replacing
  "keep in sync manually" comments with CI enforcement.

**Security:**
- NestJS: pino logged `Authorization`/`Cookie` headers verbatim by default (no `redact`
  config) — fixed and verified live against a running server, both success and error paths,
  dev and prod log transports.
- FastAPI/NestJS: RDS IAM database auth used `sslmode=require`/`rejectUnauthorized: true`
  with no CA bundle — encrypts without verifying server identity, letting an on-path
  attacker intercept the ~15-minute IAM bearer token. Fixed to `verify-full` + the AWS
  global RDS CA bundle across all four affected files (`sqlalchemy-iam.md`,
  `migrate/database/fastapi.md`, `nestjs-kysely.md`, `migrate/database/nestjs.md`).
- Account-enumeration timing oracles closed in every stack's login handler (FastAPI
  SQLAlchemy + Beanie, NestJS Drizzle/Kysely/Mongoose) via a constant-time dummy-hash
  comparison.
- SSRF/path-injection fixes: unencoded path segments in integration API clients across
  FastAPI, NestJS, Next.js, and Vite-React.
- Next.js: a page-authoring skill instructed agents to skip server-side auth checks
  entirely ("No manual auth checks needed in page components"), directly contradicting the
  auth skill's own defense-in-depth requirement.

**Correctness (would break a user's first build):**
- FastAPI scaffold failed its own seeded CI gate on an untouched scaffold (`ruff format`
  line-length) and baked the full dev toolchain into the production Docker image via
  `pip freeze` ordering.
- Vite-React scaffold: `pnpm format:write` (referenced in the verify gate) doesn't exist;
  ~500 lines of hand-maintained shadcn components (`button-group`, `field`, `input-group`)
  now install via the CLI instead, removing permanent drift risk against upstream.
- Next.js scaffold: two image assets referenced by real components were never created,
  which would hard-fail the Docker build's `COPY public/` step; a `withLogging` wrapper
  argument-type mismatch broke every example in three downstream test/logging/endpoint
  skills; an untyped empty-array placeholder (`const rows = []`) triggered `TS7034` under
  `strict`, breaking `pnpm build` the moment the example was used.
- Next.js scaffold shipped zero render-phase error containment (no `error.tsx` anywhere) —
  added a root-level boundary wired to the scaffold's own `logError` utility.
- Drizzle v1 API mismatch in the NestJS scaffold's Drizzle service code (the file predated
  Drizzle's actual v1 API); a floating `@rc` install tag replaced with an exact-RC pin read
  from `.claude/rules/*.md` (the version-pin SSOT — never hardcoded in skill bodies).

**Process correction:** two "AUDIT CANDIDATE" findings from an earlier automated ecosystem-
research pass (AWS Responsible AI Lens dimension count, Claude Code `PostCompact` hook
context-injection capability) were independently re-verified against live official docs and
confirmed **false positives** — the existing skill content was already correct and was left
unchanged.

### Fixed — `/tc-audit` and `/tc-write-skill` didn't resolve

`.claude/skills/audit/` and `.claude/skills/write-skill/` had `name: tc-audit` /
`name: tc-write-skill` in frontmatter, but Claude Code resolves project skills by directory
name, not frontmatter — they actually registered as `/audit` and `/write-skill`. Renamed
the directories to match every doc's documented invocation.

### Fixed — `templatecentral:migrate` light-adoption dead end

The "light adoption" migrate path wrote a version marker and seeded nothing; Phase 0 then
read that marker and reported "no migration needed" forever, with no route back to a full
harness seed. Phase 0's early-exit now also requires `.claude/harness.json` to exist.

---

## [5.13.0] — 2026-08-05

### Added

- **Comment hygiene enforcement** — mechanical, three-tier detection of change-narration comments
  (`// was X, now Y`) and oversized comment blocks, seeded into every scaffolded/migrated project and
  into this repo's own CI. A single canonical pattern list
  (`skills/scaffold/shared/comment-hygiene-patterns.txt`) is the source of truth every surface reads at
  runtime: a live `PostToolUse` hook (feedback via `hookSpecificOutput.additionalContext`, both TS and
  FastAPI variants), a warn-only lefthook pre-commit command, and a hard CI gate scoped to added lines
  only and to the 10 high-precision keyword patterns (excluding the lower-precision date/ticket/issue-ref
  patterns, which stay advisory-only to avoid false-positiving on terms like `UTF-8`/`SHA-256`/`RFC-7231`).
  Bypassable per-PR via a `skip-comment-check` label. `templatecentral:migrate` seeds the same layer into
  adopted projects. `scripts/lint-skills.sh` gained the equivalent check for this repo's own `scripts/*.sh`
  and skill markdown, plus a cross-reference check that keeps `migrate`'s hook/file inventory in sync with
  `harness-kit.md`.

---

## [5.12.0] — 2026-07-30

### Added

- **`templatecentral:add (redaction)`** — opt-in capability that masks real IPs/domains in tool output
  before it reaches the model, via a `PostToolUse` hook (`Bash|Read|Grep|Glob`), against a
  project-declared config of real CIDRs/domain suffixes. Structure-preserving synthetic replacement
  (RFC 1918 `10.0.0.0/8` primary space, RFC 2544 `198.18.0.0/15` fallback when a configured real range
  would collide with the primary space, RFC 2606 `.example` for domains), persisted append-only mapping
  for cross-session consistency, and a warn-only companion check in `user-prompt-guard` for the
  human-paste case. `permissions.deny` and `protect-files.sh` both extended to block the agent from
  reading the config/map files directly — load-bearing, since the config contains the real values the
  capability exists to hide. Registered in `skills/add/SKILL.md`, `AGENTS.md`, `README.md`.

### Fixed

- **FastAPI scaffold's `pyproject.toml` ruff config silently enabled ~400 rules across ~38 categories
  instead of the intended ~4.** `extend-select = ["I", "ERA"]` assumed it layered onto ruff's historical
  minimal default (`E4`/`E7`/`E9`/`F`) — as of ruff 0.15+, merely having a `[tool.ruff]` table present
  changes ruff's default rule selection, so `extend-select` layered onto a far broader set instead.
  Verified by direct reproduction: the exact scaffolded config flags real `PIE790`/`PYI063`/`DTZ005`/
  `UP043` findings on generated scaffold source that were never meant to be enabled. Fixed by pinning
  `select = ["E4", "E7", "E9", "F", "I", "ERA"]` explicitly instead of relying on implicit defaults —
  robust against future ruff default changes regardless of version, since the rule set no longer depends
  on what ruff considers "default" (`skills/scaffold/fastapi/config-files.md`).

---

## [5.11.1] — 2026-07-30

### Fixed

- **Lefthook `prepare` script broke Docker builds on the three TS scaffolds.** `pnpm i --frozen-lockfile` / `npm ci` / `yarn install` in the Dockerfile `deps` stage triggers the root `"prepare": "lefthook install"` script, which hard-errors when `.git` isn't present — and it never is, since `.dockerignore` correctly excludes it and that stage only copies `package.json`/lockfiles anyway. Verified against lefthook's own Go source (`internal/command/install.go`, `git/repo.go`): unlike husky (which checks `existsSync('.git')` in `index.js` and no-ops gracefully, never returning a non-zero exit for any reason), lefthook's `install` command has no env-var or missing-`.git` graceful-skip anywhere in the call path — `LEFTHOOK=0` only gates hook *execution* inside the already-installed hook script, not the `install` subcommand itself. Fixed by changing the `prepare` script to `"lefthook install || true"` — the same fault-tolerance pattern husky documents natively (`skills/scaffold/nextjs/config-files.md`, `nestjs/config-files.md`, `vite-react/config-files.md`; FastAPI unaffected — no npm lifecycle script in that stack). The canonical shared source (`skills/scaffold/shared/harness-kit.md` Step B2 "Install wiring") had the same unfixed instruction — fixed there too, since it's what `migrate` and any future scaffold read as SSOT.
- **Next.js floor raised to `≥16.2.11`** (`.claude/rules/nextjs.md`, scaffold `package.json` pin `^16.2.9`→`^16.2.11`) — the July 2026 coordinated Next.js security release (`nextjs.org/blog/july-2026-security-release`) fixed 4 High-severity CVEs below this version, most notably **CVE-2026-64642**: a Turbopack + single-locale middleware/proxy bypass that skips auth checks entirely — directly relevant to this project's `proxy.ts` auth pattern. Also fixed: SSRF via `rewrites()`/`redirects()` with attacker-controlled hostnames (CVE-2026-64645), SSRF in Server Actions on custom servers (CVE-2026-64649), and a Server Actions DoS (CVE-2026-64641). `skills/add/auth/nextjs.md` previously hardcoded its own stale `≥16.2.6` floor (a *different*, earlier proxy-bypass advisory) — de-duplicated to defer to `.claude/rules/nextjs.md` as SSOT instead of maintaining a second, independently-drifting version number.

---

## [5.11.0] — 2026-07-15

### Added

- **`richReadme` opt-in for per-folder documentation — real per-file content instead of a filename manifest.** Real-world use (a from-scratch rewrite of all 80 per-folder `README.md`s on an adopted project, `qkit`) found the default `Contents` section — one bullet per child, filename only — no more informative than `ls`, and never describing what a file actually does. Investigating whether that shallow default was itself correctly justified surfaced a citation mismatch: 5.10.0's design doc cites an ETH Zurich study (Gloaguen et al., 2026, "Evaluating AGENTS.md: Are Repository-Level Context Files Helpful for Coding Agents?") to justify capping `Connectivity` at 2-4 sentences, but that study evaluates AGENTS.md-style files, which are forced into every agent task's context regardless of relevance — not per-folder `README.md`s, which an agent opens only on demand, much closer to how a human uses documentation. The finding doesn't transfer to this mechanism, so the doc was overstating its own justification.
  - New `richReadme` field (`.claude/harness.json`, top-level sibling of `adoWiki` and `seeded_files`) follows the exact same opt-in pattern as `adoWiki` in `documentation-kit.md`: a `read_rich_readme()`/`write_rich_readme()` bash function pair (jq → node → python3 fallback), asked interactively exactly once when unset, defaulting to `false` when no interactive user is available, persisted immediately.
  - **`richReadme: false` (default, unchanged from 5.10.0):** `Contents` stays a mechanical filename manifest; `Connectivity` stays capped at 2-4 sentences.
  - **`richReadme: true`:** `Contents` bullets carry a real one-line description per file — actual exported functions/components/schemas/route handlers, read from the file rather than guessed from its name; `Connectivity` drops the sentence cap for genuinely useful cross-file relationships. Both require actually reading each file, not just `ls`.
  - **Reworded the `Connectivity` cap's justification** to be honest about what it's actually for: a safe-by-default choice for projects that may not keep `readme-coupling`/`readme-freshness` enforcement airtight, not an agent-performance mitigation the ETH study doesn't cover for this on-demand mechanism. `richReadme` is the documented escape hatch for projects that do keep that enforcement active — the real risk with richer per-folder content is staleness (a rich claim about what a file does goes silently wrong the moment the file changes without its README following), which is exactly what `readme-coupling`/`readme-freshness` already exist to catch.
  - Mirrored the `adoWiki`-opt-in mention into every caller that describes what `documentation-kit.md` does: `harness-kit.md` Step E3, `add/documentation/implementation.md`, `migrate/general/implementation.md` Step 4f-1c.

### Fixed

- **`/tc-audit` sweep (2026-07-15).** Ecosystem-research cache (`.claude/audit-ecosystem-research.md`, scanned 2026-06-29, still within its 30-day window) was re-applied against current file content rather than assumed stale-by-default; every item it flagged as needing action — the NestJS `@nestjs/platform-fastify` floor, the FastAPI/Starlette version note, the `nestjs-drizzle.md` install command, the better-auth OIDC-provider plugin reference, and the React Router major-version pin — was confirmed already corrected by the 5.10.0 audit passes, so no further code change was needed there.
  - **`CONTRIBUTING.md`'s PR checklist was missing `bash scripts/validate-scaffold-configs.sh`** — this validator (added alongside the `scaffold-parse.yml` CI job) checks every fenced JSON/JS config block in `skills/scaffold/*/config-files.md`, but contributors touching those files had no local-run instruction for it. Added as a checklist item, scoped to scaffold config-file changes.
  - No HIGH or MEDIUM findings. `bash scripts/lint-skills.sh skills/` and `bash scripts/validate-manifest.sh` both pass; repo harness health check (Step 6) all `OK`.
- **`richReadme` review sweep** (8-angle diff review over `documentation-kit.md`'s new Step 1b): the literal README template embedded an HTML comment describing the `richReadme=true` Contents format directly inside the fenced block Step 3 says to "regenerate from," risking an agent copying that comment verbatim into every generated `README.md` regardless of the flag — removed, since the Section rules below already specify the format. Step 5's report showed the plain and `(rich mode)` summary lines stacked in one fence with no if/then framing, risking both being printed on the same run — split into two clearly-conditioned examples. Added a lockfile/binary-file exception to the rich-mode `Contents` rule (known lockfiles and binary assets get a generic description instead of a forced full read) and clarified that the `richReadme` file-read and the pre-existing Purpose/Connectivity-ambiguity read are one pass, not two.

---

## [5.10.0] — 2026-07-11

### Added

- **Hierarchical README governance — per-folder documentation for every scaffolded + migrated project.** Every project directory now gets a structural `README.md` (short `Purpose`/`Contents`, plus a `Connectivity` section on folders that contain subfolders, capped at 2-4 sentences to avoid the verbosity that measurably hurts agent task performance — ETH Zurich). An opt-in Azure DevOps Code Wiki mode (`adoWiki`, persisted in `.claude/harness.json`) additionally maintains a `.order` file per folder, since ADO's "publish repo to wiki" renders a parent folder blank if it has only subfolders and no file of its own.
  - **Content generation SSOT** — new `skills/scaffold/shared/documentation-kit.md`: the template, the folder-enumeration `find` (pruning dependency/build/VCS dirs, and additionally filtering through `git check-ignore` for project-specific patterns a hardcoded list can't anticipate), and the ADO opt-in read/write (with a documented non-interactive default of `false` for headless runs). Loaded by `scaffold` (automatically, via a new `harness-kit.md` Step E3), `migrate` (Step 4f-1c, plus a re-run after Step 4g's flat-to-directory skill conversion creates new folders), and a new on-demand `templatecentral:add (documentation)` capability (aliases `docs`, `readme`) for backfilling already-harnessed existing projects.
  - **Two-layer enforcement, generalized from the existing `docs-coupling`/`changelog` precedent** — `harness-kit.md`'s env-var-specific `docs-coupling` lefthook check is now a general `readme-coupling` warn (any folder with staged changes needs its README staged too; never blocks locally); a new `readme-freshness` CI job hard-fails a PR that doesn't (bypassable via a `skip-readme-check` label, mirroring the existing `changelog`-touched gate).
- **Lint:** `check_no_bare_nextjs_route_handlers` (catches skill examples showing a bare `export async function GET/POST/...` App Router handler instead of the required `withLogging()` wrap) and `check_no_bare_pytest_invocation` (catches a bare `pytest` invocation instead of `python -m pytest`, which resolves via PATH and silently breaks or picks the wrong interpreter when `.venv` isn't activated).

### Fixed

Three passes of verification before merge: a full `/tc-audit` sweep of all 67 stack skill files; an end-to-end smoke test that actually scaffolded and ran all 4 stacks from this branch's code (not the installed plugin); and a follow-up audit pass over everything the smoke test touched.

**End-to-end smoke test** — scaffolded all 4 stacks, ran install/typecheck/lint/tests/build, started each app, and exercised `readme-coupling` live via real commits. The README-governance feature itself worked correctly in all 4; these bugs were in the surrounding scaffold/harness pipeline and only manifest when a scaffold is actually run, not on code review alone:

- **Harness-integrity false-positive on the very first commit (all 4 stacks).** `format-lint`'s pre-commit glob had no exclusion for `.claude/hooks/*` (or its `.harness-base` snapshot copy), so prettier/ruff reformatted the seeded hooks and re-staged them with different bytes than `harness.json` had already hashed — `verify-harness.sh` reported `MODIFIED` before a human touched anything. Excluded the enforcement layer from the glob in both the TS and FastAPI `lefthook.yml` blocks.
- **`user-prompt-guard.js` crashed on every invocation (Next.js, Vite+React).** `package.json` sets `"type": "module"`, so the plain `.js` hook loaded as ESM where `require()` is undefined — the OWASP LLM01/LLM02 prompt-injection guard silently never ran. Renamed to `.cjs`, which forces CommonJS regardless of that field.
- **`## Skill capture` never got seeded, for any stack.** Step G's append gated on `## AI Harness` already being present — true for every stack template — so the whole tail fragment (including `## Skill capture`, never pre-embedded anywhere) was always skipped. Now gates each of the three tail sections independently; mirrored the same fix into `migrate/general/implementation.md`.
- **A correct, untouched fresh scaffold failed its own `pnpm run check` / CI quality gate.** `FUTURE.md`, `docs/CONSTITUTION.md`, every per-folder `README.md`, and the AGENTS.md tail are all written after the scaffold's one-time early format pass. Added a final `prettier --write .` at the end of Step G (Next.js/Vite+React only — FastAPI's ruff never touches non-`.py` files).
- **FastAPI's lefthook commands didn't activate `.venv`**, unlike the parallel `.claude/hooks/*.sh` scripts — a shell without the venv pre-sourced hard-failed `git commit`/`git push` with `No module named pyright` on an otherwise-correct project. Added the same activation guard lefthook already uses elsewhere.
- **NestJS — three first-commit blockers plus a build bug**, all reproduced on an untouched, byte-for-byte-correct scaffold: `eslint`'s `ignores` list didn't cover the sibling `vitest.config.ts`/`vitest.config.e2e.ts`, so linting them threw a parsing error; two trailing comments in the verbatim scaffold source (`genReqId`, HSTS) tripped `no-inline-comments`, which `--max-warnings=0` turns into a hard block; and `nest-cli.json`'s `deleteOutDir: true` combined with `tsconfig.build.json`'s inherited `incremental: true` made `nest build` trust a stale `.tsbuildinfo` cache and silently drop `dist/`'s contents on a second build (confirmed 100% reproducible). Also added a `.prettierignore` (NestJS had none) so the format pass above doesn't reformat the enforcement layer.
- **Next.js — a trailing comment in `check-route-logging.mjs` blocked the first commit** the same way as the NestJS case above.

**Audit passes** (the first covered the README-governance feature plus a full fresh-eyes sweep; the second reviewed everything the smoke test's fixes touched):

- **Next.js — 4 files had route-handler examples that would fail the scaffold's own `check-route-logging.mjs` gate** if copied literally: `add/database/typescript/nextjs-drizzle.md`, `nextjs-kysely.md` (×2 handlers), and `nextjs-mongoose.md` had bare `export async function GET/POST`; `add/logging/nextjs.md`'s auth-passthrough `POST` handler needed a `NextResponse` re-wrap (`new NextResponse(response.body, response)`) to preserve better-auth's `Set-Cookie` headers while still satisfying `withLogging`'s return type. A follow-up pass found the same file's `GET` handler was still exported unwrapped — every GET request to the auth handler (session checks, OAuth callbacks) went unlogged; wrapped it too.
- **`add/pagination/nextjs.md`** dropped an unused `z` import and a redundant third argument to `handleApiError()` — its `ZodError` branch already derives `fieldErrors` itself.
- **README-governance follow-through into adjacent flows** that create or delete folders after the main documentation pass already ran, so they'd otherwise leave stale/missing `README.md`s: `cleanup/remove-example/implementation.md` (deleting `example/` leaves the parent's `Contents` listing stale), `migrate/nextjs-backend-extraction/common.md` (new module/router/service folders created in Phases 4–7 have no README before Phase 10 verification), and `migrate/general/implementation.md` Phase 5 re-sync (newly-reseeded directories).
- **`documentation-kit.md`'s folder-enumeration `find`** was missing `build/`, `.stryker-tmp`, `.mutmut-cache` from its dependency/build-output prune list. The `Contents` bullet list also no longer includes prune-list/gitignored entries verbatim (previously a root README could list `node_modules/` as project structure), and the root-README special case now handles "no root README exists at all," not just "exists but lacks a Structure section."
- **`.harness-base` exclude pattern** hardened from `*` to `**` in `harness-kit.md` (both patterns verified working against the real lefthook 2.1.10 binary; `**` makes the "any depth" intent explicit rather than relying on implementation-specific matcher behavior).
- **Bare `pytest` invocation, systemic** — 14 FastAPI skill files (`add/auth`, `add/database/python/*`, `add/endpoint`, `add/error-handling`, `add/integration`, `add/pagination`, `add/test`, `migrate/database`, `migrate/nextjs-backend-extraction/fastapi.md`, `scaffold/fastapi/source-files.md`, `standards/code-standards`, `standards/validation-patterns`, `test/implementation.md`) invoked bare `pytest` in their Validate sections instead of `python -m pytest`, the same failure mode already fixed in the scaffold's own lefthook commands. All now use `python -m pytest`, matching the `python -m pyright` convention used everywhere else in the FastAPI skills.
- **`beanie.md`** now pins explicit `pymongo>=4.13` / `beanie>=2.0` floors in the `requirements.txt` snippet (previously prose-only) — `AsyncMongoClient` doesn't exist before pymongo 4.13, so an unpinned resolve can break the import.
- **Completed SHA-pinning** on the mutation-testing skills' CI job (`add/mutation-testing/python.md`, `typescript.md`) — `actions/checkout`, `actions/setup-python`, `pnpm/action-setup`, and `actions/setup-node` were still on floating tags while every other seeded workflow (`harness-kit.md`) was already pinned.
- **`migrate/general/implementation.md`** — reworded a hardcoded "7-event hook wiring" description to stop implying that's the total count of Claude Code hook events (it's only how many templateCentral seeds; the platform now documents ~30).
- **Audit skill's own checklist had drifted stale** — `audit/implementation.md`'s FastAPI-specific checks still cited Starlette "current stable 1.2.1" (now 1.3.1) and a `@nestjs/platform-fastify` floor of `≥11.1.19` (a later trailing-slash auth-bypass advisory raised the correct floor to `≥11.1.27`); its Step 2 cross-stack file inventory was also missing `documentation-kit.md` and `add/documentation/implementation.md`.
- **`scripts/validate-manifest.sh`** — `check_skill_frontmatter`'s `find ... -not -path '*/.*'` excluded every `SKILL.md` whenever the repo itself is checked out under a dot-directory (e.g. any `.claude/worktrees/<name>/` git worktree — the standard, documented Claude Code worktree layout), because the exclusion matched the ancestor `.claude` path segment, not just hidden subdirectories inside `skills/`. Fixed to filter on the path *relative to* the skills directory.
- 20+ files across `add/`/`standards/` had trailing inline comments moved to their own line, matching this repo's comment doctrine.
- Verified clean (no changes needed): NestJS `@nestjs/platform-fastify` floor, Starlette "current stable" doc text, React Router v8 migration, and the `nestjs-drizzle.md` missing-`@rc` bug all matched current guidance on inspection.

**Final fresh re-scaffold, all 4 stacks, at the fully-fixed state above** — every prior fix so far had been verified either via targeted checks against already-scaffolded projects or via diff/lint review; this pass scaffolded all 4 stacks completely fresh from scratch to confirm the *combined* final state actually works end to end (install, lint, build, run, first commit, `readme-coupling` live in both directions). Next.js and Vite+React came back fully clean. Two more real bugs surfaced:

- **FastAPI's scaffold never ran `git init`** — the only one of the 4 stacks that didn't (nestjs/nextjs/vite-react all do, before dependency install). `documentation-kit.md`'s gitignore-respect filter (added above) intentionally no-ops when no git repo exists yet, so it silently wrote a `README.md` into `src/log/` — a directory the scaffold's own `.gitignore` excludes — reproducing the exact failure the filter exists to prevent, since git would never track that file. Added `git init` to FastAPI's Step 4, matching the other three stacks.
- **The TS-stack CI `quality` job's coverage step wrote no coverage file.** `pnpm test -- --run --coverage` silently produced no `coverage/cobertura-coverage.xml`, because every TS stack's `test` script already resolves to `vitest --run`/`vitest run`, so pnpm's `--` separator appended a redundant second `--run` alongside `--coverage` — Vitest's CLI parser either rejects the duplicate flag outright or (when routed through the npm script) drops `--coverage` as an inert positional filter. The very next CI step (`diff-cover` changed-line coverage) would fail with a missing-file error on every real PR — nothing in this repo had ever actually run this workflow for real before this pass caught it. Fixed to `pnpm exec vitest --run --coverage`, bypassing the `test` script entirely (only NestJS defines a working `test:cov` alternative; nextjs/vite-react don't, and this job is shared across all three). Verified directly against two live scaffolded projects.

### Infrastructure

- Audit skill internal changelog bumped to 2.10.0 (self-update inventory + FastAPI `python -m pytest` checklist item).

### Known

- **Directory-deletion README staleness (systemic, deferred)** — the `readme-coupling`/`readme-freshness` checks catch a folder whose direct children changed but never detect "a subfolder was deleted, so the parent's `Contents` listing is now stale" in general. This pass closed the one concrete instance templateCentral itself triggers (`cleanup/remove-example`), but any other directory deletion (human- or agent-driven) has the same silent-drift exposure. A general fix means teaching the coupling script to diff directory-level deletions in both the TS and FastAPI `harness-kit.md` variants — architectural, left for a future pass.
- **`mutmut` version-pin style** in `add/mutation-testing/python.md` pins an explicit floor (`mutmut>=3.5.0`) while its TypeScript sibling leaves StrykerJS unpinned in prose (versions are SSOT'd in `.claude/rules/*`) — a minor stylistic inconsistency, not a correctness issue. Left as-is.

---

## [5.9.0] — 2026-07-07

### Added

- **Universal Git Workflow / fetch-first branch-source section in scaffold AGENTS.md templates.** The embedded AGENTS.md template block in all four stack `source-files.md` files (Next.js, FastAPI, NestJS, Vite+React) and the shared AGENTS.md tail fragment (`shared/harness-kit.md`) emit a `## Git Workflow` section: always fork feature branches from a freshly-pulled `main` (`git fetch -p`, `git pull --ff-only`). Only the universal fetch-first step is hardcoded; a per-repo placeholder comment marks where each deployment documents its own protected-branch route table. A one-line note clarifies this is a fixed hook baseline, not a route table — `block-no-verify.sh` separately hardcodes `main`/`uat`/`develop` as protected branch names, which could otherwise read as contradictory alongside "no develop/uat/staging route is baked in."
- **Full ESLint comment gate in scaffold eslint templates.** The `eslint.config.mjs` templates for the Next.js, Vite+React, and NestJS stacks (in each stack's `config-files.md`) ship the complete comment gate in place of the old non-blocking `'no-inline-comments': 'warn'`: `no-inline-comments` at `error` with an `ignorePattern` (`eslint-|@ts-|prettier-|c8 |istanbul |webpackChunkName`), `sonarjs/no-commented-code` at `error`, the `sonarjs` plugin registered, and `eslint-plugin-sonarjs` (`4.1.0`) added to each stack's `devDependencies`.
- **Deterministic scaffold-parse CI gate (`.github/workflows/scaffold-parse.yml` + `scripts/validate-scaffold-configs.sh`).** Extracts every ```` ```json ```` fenced block from the scaffold `skills/scaffold/*/config-files.md` templates (package.json, tsconfig.json, .prettierrc, components.json, …) and validates each with `jq` — a string-aware pass strips JSONC comments first so tsconfig-style blocks (e.g. Vite+React's `"types": [] // …`) pass while URLs like `"https://…"` are preserved. Also extracts every JS/MJS/JavaScript fence (covering the ESLint comment-gate templates above) and syntax-checks it with `node --check`, reporting `file:line` on failure exactly like the JSON path. A malformed scaffold config or eslint template now fails a deterministic PR check, not only the optional monthly LLM `scaffold-verify` cron. This CI job lives in templateCentral itself and is **not** seeded downstream.
- **`dist-build.yml` CI regression-catcher.** A new job builds `scripts/build-agents-dist.sh`'s output into a clean temp directory (never the repo's own gitignored `dist/`), asserts the build script exits 0, and sanity-checks that every generated (namespaced) `SKILL.md`'s `name:` frontmatter matches its containing folder — no CI job ran or validated this script until now. Also deduplicated a repeated `dist/` line in `.gitignore` (listed once under the Python section and again under a stray "NestJS" section; kept the first — `dist/` remains ignored).

### Security

Hardened the seeded harness guards in `skills/scaffold/shared/harness-kit.md` (mirrored in the OpenCode adapter `adapters/opencode/templatecentral.plugin.js`); these guards are seeded into every scaffolded/migrated project, so the fixes propagate on next scaffold/re-sync:

- **`block-no-verify.sh` now blocks hook-layer bypasses equivalent to `--no-verify`** — a `git commit` invoked with `LEFTHOOK=0` / `LEFTHOOK_EXCLUDE=…` env-var assignment or a `git -c core.hooksPath=…` override (e.g. `/dev/null`) is blocked (exit 2). Existing `--no-verify`/`-n`, protected-branch, force-push and guard-file checks are unchanged; the adapter's `bashCommandReason` mirrors it.
- **`protect-files.sh` CI hard-block extended beyond GitHub** — the CI/CD pipeline hard-block (exit 2) now also covers Azure DevOps (`.azuredevops/**`, `azure-pipelines*.yml`, `azure-pipelines*.yaml`), GitLab (`.gitlab-ci.yml`), Jenkins (`Jenkinsfile`) and `.github/actions/**`, in addition to `.github/workflows/**`. Mirrored in the adapter and in templateCentral's own `scripts/pre-guard.sh` (Tier 2 ASK, per its own threat model). Secret/cert blocks unchanged.
- **`user-prompt-guard` credential regex broadened** — the embedded-credential URL detector (OWASP LLM02) now also catches `postgres://`, `postgresql://`, `mysql://`, `redis://` and `amqp://` URLs with `user:pass@` credentials, not just `mongodb(+srv)://`. Applied to both the `.js` (TS stacks) and `.py` (FastAPI) seeded variants.
- **`settings.json` `.env` Read-deny is now a catch-all** — the hardcoded enumeration of `.env.*` suffixes is replaced with `Read(**/.env.*)` (plus `Read(.env)`/`Read(**/.env)`). Because Claude Code evaluates `deny` before `allow`, the catch-all also read-blocks the two committed `.env.example`/`.env.default` templates; the now-dead paired `Read(**/.env.example)`/`Read(**/.env.default)` `permissions.allow` entries are removed from both seeded `settings.json` blocks (TS and FastAPI) rather than left inert and misleading — fail-closed by design. Templates remain writable via `protect-files.sh` and non-secret (gitleaks-allowlisted); copy their content via bash (`cat .env.example`) if an agent needs it.
- **Seeded `.gitleaks.toml` allowlist no longer exempts the entire `test/` tree.** The template in `shared/harness-kit.md` carried a blanket `'''(^|/)test/.*'''` allowlist path, letting real secrets committed under `test/` escape both pre-commit and CI gitleaks scanning despite the block's own "FALSE POSITIVES only" comment. Removed; the remaining entries (`.env.example`, `.env.default`, lockfiles) are genuine false-positive patterns and are unaffected. Projects that need a specific known-safe fixture allowlisted should add its exact path, not a directory wildcard.
- **`scripts/pre-guard.sh` (templateCentral's own guard; not seeded downstream) no longer fails open when `jq` is missing or `tool_input` fails to parse** — both cases now hard-block (`exit 2`) before any tiering decision, instead of silently yielding an empty `$FILE` and `exit 0`. Also extended Tier 2 (ask) to cover `.claude/settings.local.json` (higher precedence than `settings.json`), `.claude/agents/*`, and `.mcp.json`, none of which had coverage before this fix; the same coverage gap is closed in the seeded `protect-files.sh` (both TS and FastAPI variants), since that guard *is* templated into every scaffolded/migrated project — it parses JSON with `node`/`python3`, not `jq`, so the fail-open-on-missing-interpreter case doesn't apply there. New `scripts/pre-guard.test.sh` exercises this behavior against real stdin payloads — jq-missing fail-closed, malformed-JSON fail-closed, a Tier-1 blocked path, Tier-2 ask paths (including the three new coverage additions), and a normal Tier-3 allow — 18 assertions, wired into CI as a step in `validate-skills.yml`'s `shell-lint` job.
- **SHA-pinned every third-party action in the seeded and illustrative CI templates.** `shared/harness-kit.md`'s seeded `.github/workflows/ci.yml` examples now pin `pnpm/action-setup@a15d269cd4658e1107c09f1fabf4cbd7bd1f308a` (v4.4.0), `actions/setup-node@49933ea5288caeca8642d1e84afbd3f7d6820020` (v4.4.0), `gitleaks/gitleaks-action@ff98106e4c7b2bc287b24eaf42907196329070c7` (v2.3.9, both occurrences), and `actions/checkout@34e114876b0b11c390a56381ad16ebd13914f8d5` (v4.3.1, all occurrences including the `changelog` job and the FastAPI `quality` job variant) — verified with `grep -n "uses: .*@v[0-9]" skills/scaffold/shared/harness-kit.md` returning zero matches. The illustrative Step B3 CI example is pinned to the same `actions/checkout` SHA, with a comment directing future bumps through the review utility rather than a hand-edit. **Known gap (not fixed in this release):** unrelated unpinned `@v4`/`@v5` action tags remain in `skills/add/mutation-testing/{python,typescript}.md`'s illustrative workflow snippets — surfaced by the repo-wide SHA-pin grep but out of scope for this fix.
- **OpenCode adapter guard clarity + coverage.** `adapters/opencode/README.md`'s "Guard parity" table now has an explicit "Not ported" row and expanded prose noting `user-prompt-guard` (the `UserPromptSubmit` hook running OWASP LLM01/LLM02 checks on every incoming prompt) has no OpenCode port, so an OpenCode user doesn't assume prompt-level protection they don't have — porting the guard itself is a larger, separate effort. Also wired the adapter's existing test suite (`adapters/opencode/hooks.test.mjs`, 37 assertions covering the bash-command and protected-file guard matrix) into CI via a new `opencode-adapter-tests` job in `.github/workflows/validate-skills.yml`, and added `adapters/**` to that workflow's `paths:` filters so adapter-only changes trigger it.

### Changed

- **Single-sourced the AGENTS.md tail — Step G is now authoritative, 6 duplicate copies removed.** The `## AI Harness` / `## Skills Security` / `## Git Workflow` / `## Skill capture` tail was embedded verbatim in all four stack `source-files.md` files and twice in `migrate/general/implementation.md`, alongside the canonical copy in `shared/harness-kit.md`'s Step G, which let the embedded copies silently drift from canonical (they were missing the `Git hooks (lefthook)` / `CI (GitHub Actions)` lines and the entire `## Skill capture` section). Step G now **unconditionally** appends the canonical tail fragment, substituting each stack's `PostToolUse` line from the Per-stack delta table; the 6 embedded copies are deleted and replaced with a one-line pointer to Step G, eliminating ~130+ lines of drift-prone duplication. New scaffolds and migrate re-seeds always emit the current, complete tail from one place.

### Fixed

- **Synced docs and version mirrors to the shipped hard comment gate.** `standards/code-standards/{comments,nextjs,nestjs,vite-react}.md` and `migrate/general/implementation.md` now describe the shipped `no-inline-comments: 'error'` + `sonarjs/no-commented-code: 'error'` gate instead of the old non-blocking `'warn'` wording. The per-stack `## AI Harness` descriptions in `scaffold/{fastapi,nestjs,nextjs,vite-react}/source-files.md` and both embedded AGENTS.md tail copies of `migrate/general/implementation.md` are re-synced to the canonical `shared/harness-kit.md` text (documenting the hook-bypass block and the broader CI hard-block set). Migrated projects now also inherit the universal fetch-first `## Git Workflow` section in both embedded AGENTS.md tail copies of `migrate/general/implementation.md`. Bumped the three release-tracked version mirrors `5.8.0` → `5.9.0`: `.claude/harness.json`, the README version badge, and the `harness.json` literal in `scaffold/shared/harness-kit.md` that stamps every scaffolded project.
- **Removed a dangling "Future Directions" claim in `shared/harness-kit.md`** — "Trace-Driven Evolution" referenced a "disabled trace hook placeholder in `.claude/settings.json`" that the actual seeded settings.json (comment-free JSON) never contained; reworded as an unactivated roadmap item, not an existing seam.
- **Hardened `build-agents-dist.sh` against a bad `OUT` argument.** The script ran `rm -rf "$OUT"` on an unvalidated second CLI arg. Added a sanity check that rejects an empty/`/`/`.`/`..` path and any `OUT` that doesn't contain `dist`, before the destructive `rm`.
- **Fixed `scripts/validate-manifest.sh`'s shell-injection-prone Python invocations.** Several `python3 -c "..."` calls f-string-interpolated file paths and field names directly into the Python source; all are now passed as `sys.argv` values instead (affects `check_json_syntax`, `check_plugin_required_fields`, `check_plugin_extended_fields`, `check_plugin_semver`, `check_skills_path_exists`, `check_marketplace_required_fields`, `check_marketplace_plugin_entries`, `check_marketplace_version_and_source_consistency`, `check_name_consistency`, `check_skill_frontmatter`, `_plugin_version`, `check_repo_harness_version_matches_plugin`).
- **`drift-check` no longer points at a nonexistent skill.** `standards/drift-check/implementation.md` dispatched "the update utility (`skills/review/update/implementation.md`)" on user accept; now dispatches the review utility's update operation (`cat "<skill-dir>/../review/SKILL.md"`).
- **Cross-stack config drift fixes:** `@types/node` `^25.9.1` → `^24` (NestJS, Next.js, Vite+React `config-files.md`, aligning the three TS stacks); `eslint-plugin-react-hooks` `^7.0.0` → `^7.1.1` (Next.js); NestJS's `.prettierrc` gained explicit `semi: true`, `tabWidth: 2`, `printWidth: 100` and `trailingComma` `all` → `es5` to match the other two TS stacks; Vite+React's `package.json` `format`/`format:write` scripts renamed to the cross-stack convention `format` (now `prettier --write .`) / `format:check` (`prettier --check .`).
- **`mutmut` config template fixed to match its current CLI/config surface.** `add/mutation-testing/python.md`'s `pyproject.toml` snippet used `paths_to_mutate`/`tests_dir` keys and a `mutmut run --paths-to-mutate src/ || true` CI step masking failures; now uses `source_paths`/`pytest_add_cli_args_test_selection`, a bare `mutmut run` (no swallowed exit code), and the `.gitignore` entry is `mutants/` (mutmut's actual cache directory) instead of `.mutmut-cache`.
- **Table-render fix in `add/database/{python,typescript}.md`.** The `<skill-dir>` explainer blockquote was inserted between a markdown table's header row and its separator row, breaking table rendering; moved above the table.
- **Form skill TODO stubs now fail loudly instead of silently.** `add/form/{nextjs,vite-react}.md`'s generated `onSubmit` used to `console.log` the payload and show a success toast even though nothing was wired up; it now throws (surfaced via an error toast) with the payload serialized into the message, so an unwired form is visibly broken rather than looking like it works.
- **Fixed a fabricated-password example in `add/database/python/beanie.md`.** The seeded `create_user` example passed a literal `hashed_password="..."` instead of hashing the real submitted password; now excludes `password` from the `model_dump()` payload and sets `hashed_password=hash_password(payload.password)` using the already-referenced `core/security.py` helper.

---

## [5.8.0] — 2026-07-06

### Added

- **Comment Hygiene Harness — comment standards across every scaffolded + migrated project** (research-backed against PEP 8, Google/Airbnb style guides, Ruff `ERA`, SonarQube, and *Clean Code*):
  - **Doctrine SSOT** — new `skills/standards/code-standards/comments.md`: a language-neutral 5-point doctrine (why-not-what; own-line over trailing; no commented-out code; no change-narration; API docs are contracts). Loaded first by `code-standards`, referenced by all four per-stack files. Tenet 2 (inline comments) is deliberately calibrated to *"sparingly, not banned"* — PEP 8 permits inline comments and ESLint's `no-inline-comments` is opt-in/frozen, so a hard ban isn't community consensus.
  - **Seeded rule** — the `## Rules (always)` block in every scaffold AGENTS.md template (and `migrate`) now carries the comment doctrine, so new and adopted projects both inherit it.
  - **Deterministic enforcement** — `no-inline-comments: 'warn'` added to the seeded `eslint.config` for Next.js, NestJS, and Vite+React (a non-blocking nudge); Ruff `ERA` enabled in the FastAPI `pyproject.toml` to flag commented-out code (dependency-free, the one deterministic win Python affords). Seeded starter code is already clean, so a fresh scaffold's lint stays green.

### Changed

- **`migrate` now seeds the FULL harness-kit (scaffold parity).** Phase 4 previously ran only kit Steps A–B ("8 scripts") and hand-maintained a partial `harness.json`, so migrated projects silently lost the git-hook layer (`lefthook`/`gitleaks`), CI, the integrity verifier (`verify/regen-harness.sh`), the `/skill-audit` skill, and the 9th hook (`skill-usage-log.sh`) — while Phase 5d re-sync still called `verify-harness.sh` that was never seeded. Phase 4 now executes kit Steps **A–E** in full and defers the manifest + base-snapshot to kit Steps E/E2 (single source), and both AGENTS.md `## AI Harness` blocks describe the git-hook + CI layer.
- **Mutation-testing version references made version-neutral** — `add/mutation-testing/typescript.md` ("StrykerJS 7.x", now two majors stale — current is 9.x) and the `mutmut` sibling no longer pin a major in prose; the install command resolves the current release (versions are SSOT in `.claude/rules/*`).
- **NestJS `@nestjs/*` floor `^11.1.24` → `^11.1.27`** in the scaffold, aligning with the `.claude/rules/nestjs.md` fix floor for the trailing-slash auth-bypass advisory.
- **Toolchain currency** (web-verified) — seeded `packageManager` `pnpm@11.5.2` → `pnpm@11.10.0` (all three TS stacks); FastAPI Docker base `python:3.13.13-slim` → `python:3.13.14-slim`. The `globals` pin `^17.6.0` was confirmed current (latest, 2026-05-01) and left unchanged.

### Fixed

- **Next.js — 6 route-handler examples wrapped in `withLogging`** (`add/error-handling`, `standards/validation-patterns`, `add/pagination`); as written they were bare `export async function` handlers that fail the scaffold's own `check-route-logging.mjs` gate.
- **Next.js — stale "Edge runtime" rationale for `proxy.ts`** in `add/auth/nextjs.md`. Verified against the Next.js 16.2.10 proxy docs (Proxy defaults to the **Node.js** runtime); reframed the optimistic cookie-check rationale as routing-layer latency avoidance, not an Edge constraint. Also fixed a `session`/`hasSession` variable mismatch in `add/logging/nextjs.md`.
- **FastAPI — structlog `extra={}` misuse** in `add/error-handling/fastapi.md` (4 sites) converted to flat kwargs, matching the scaffold's `error_handler.py` and the "kwargs not `extra=`" rule.
- **Vite+React** — seeded AGENTS.md stack banner "React Router 7" → "8" (matches the `^8.0.1` pin); `add/error-handling/vite-react.md` no longer registers a duplicate `unhandledrejection` listener, routing through the existing `global-handlers.ts` instead.
- **Audit skill self-drift** — doc-sync schema-floor value `4.0.0` → `5.0.0`; added a Step 3H check for migrate/scaffold harness parity and `comments.md` to the Step 2 coverage list.

---

## [5.7.0] — 2026-07-02

### Added

- **README "Other Agent Tools" onboarding** — a clean, numbered OpenCode/OpenChamber quickstart (clone → `build-agents-dist.sh` → register via `skills.paths`, optional guard-plugin step, restart, verify) plus a two-line Codex/Antigravity copy step, all linking to `docs/CROSS-TOOL.md` for depth. `FUTURE.md` §6 gains a per-tool harness-adapter status table + Codex/Antigravity adapter roadmap.
- **Logging hardening across all four stacks** (research-backed — 2025–26 pino/structlog/OpenTelemetry/Sentry community consensus, cross-checked against a reference implementation):
  - **Next.js** — pino `redact` for secrets/PII (`authorization`, `cookie`, `password`, `token`, nested) and an HMR-safe `globalThis` logger singleton (prevents dev `MaxListenersExceededWarning` from duplicate `pino-pretty` transports). `withLogging` is now generic over `RouteContext<P>` so typed dynamic-segment routes wrap cleanly. New `test/api/with-logging.test.ts`.
  - **Next.js route-logging enforcement** — `scripts/check-route-logging.mjs` (dependency-free; comment-stripped, whole-file matching) wired into `pnpm check` fails the build on any unwrapped `src/app/api/**/route.ts` handler. The base scaffold's own routes and the `add (endpoint)` examples now model the pattern. Answers "every API is logged" by construction instead of by convention.
  - **FastAPI** — the `add (logging)` skill's Tier 1 now uses `asgi-correlation-id` + `structlog.contextvars` so a per-request `request_id` is bound once and flows to every log line across `async`/`await`; the request-logging middleware clears context in a `finally` so it never leaks between requests. New `test/test_utils/test_logging.py`.
  - **Vite + React** — `registerGlobalErrorHandlers()` (`window.onerror` + `unhandledrejection`) wired into `main.tsx`, closing the gap that render-phase-only `ErrorBoundary` leaves; Sentry documented as the production upgrade path. New `global-handlers.test.ts`.

### Changed

- **FastAPI logging: `python-json-logger` → `structlog`.** The scaffold now configures structlog (JSON in prod/uat, colored console in dev, retaining daily-rotating files) with a recursive key-based redaction processor, replacing the `logging.json`/`dictConfig` setup. Log calls use structlog kwargs (`logger.info("Event", key=value)`) rather than stdlib `extra={...}`. `.claude/rules/fastapi.md` logging floor updated to `structlog ≥25.1` + `asgi-correlation-id ≥4.3`.

### Fixed

- **FastAPI scaffold shipped no `pyrightconfig.json`.** `python -m pyright src/` fell back to the system Python when the venv wasn't the active shell, reporting every dependency as a missing import (19 `reportMissingImports`). Added the verbatim `pyrightconfig.json` (`venvPath`/`.venv`) that `.dockerignore` already whitelisted. Surfaced by a branch `scaffold-verify` run.

---

## [5.6.0] — 2026-06-30

### Added

- **Cross-tool support (OpenCode / OpenChamber, Codex, Antigravity).** `docs/CROSS-TOOL.md` documents per-tool install; `scripts/build-agents-dist.sh` generates a namespace-stripped Agent-Skills distribution (`dist/agents-skills/`) for tools that require `name == folder`. README "Works With" pointer added. The `<skill-dir>` reference form and `AGENTS.md` are portable across all four tools (both are cross-vendor open standards — see `FUTURE.md` §6).
- **OpenCode harness adapter (`adapters/opencode/`).** Ports the in-agent guards (bash-command, protected-file, typecheck-on-edit) to an OpenCode plugin (default export only; args-shape-based hooks so OpenCode's tool names don't matter), guard logic copied verbatim from the harness kit. Ships with a 25-case `hooks.test.mjs`. **Validated end-to-end in a real OpenCode / OpenChamber container** — the plugin loads and the `git --no-verify` guard blocks live.
- **Three new lint guards** (`lint-skills.sh`): every concrete `<skill-dir>/path` reference resolves to a real file; every ref-header prereq carries the CONVENTIONS §4 "loaded at runtime by" clause; and a husky-ban (lefthook is the git-hook SSOT).

### Fixed

- **NestJS production boot failure.** `nest build` emitted the entrypoint to `dist/src/main.js` (`tsconfig.json` sets `rootDir: "./"`), but `start:prod` and the Dockerfile run `node dist/main.js`. Set `rootDir: "./src"` in `tsconfig.build.json` so the build emits `dist/main.js` while typecheck still covers `test/`. (Found by an end-to-end scaffold+build; the four scaffold gates miss it because they don't run `start:prod`.)
- **Harness-integrity drift on fresh Next.js / Vite scaffolds.** `pnpm format` reformatted `lefthook.yml` and the CI workflow, drifting them from the harness baseline and failing `verify-harness.sh` on the first push and in CI. Added the enforcement-layer files (`lefthook.yml`, `.github/`, `.gitleaks.toml`) to `.prettierignore`.
- **Git-hook system contradiction.** The three TS scaffolds shipped husky (`prepare`/devDep/`.husky/` hooks) while the shared harness kit mandates lefthook. Purged husky; aligned `prepare`/devDep to lefthook and added `lefthook: false` to each `pnpm-workspace.yaml` `allowBuilds` (pnpm 11 otherwise blocks all `pnpm <script>` runs with `ERR_PNPM_IGNORED_BUILDS`).
- **Coverage gate had no input.** Next.js/NestJS Vitest emitted `lcov` but the CI diff-cover gate reads Cobertura; Vite had no coverage block. Switched reporters to `cobertura`, added Vite's coverage block + `@vitest/coverage-v8` + `--coverage` on `test:ci`, and added `pytest-cov` to FastAPI's `requirements-dev.txt` (the CI `pytest --cov` step depended on it).
- **`templatecentral:migrate` logic.** Light-adoption stamped `@1.0.0`, which Phase 0 would re-flag for a phantom v4 upgrade → now `@5.0.0`; removed a false "invoked automatically by add-*" self-description; dropped a stale `tailwind.config.ts` gap check (Tailwind v4 is CSS-first).
- **OpenCode adapter failed to load.** OpenCode invokes every *named* export of a plugin module as a plugin factory, so the adapter's exported test helpers crashed loading ("failed to load plugin") and the guards never ran. Made the helpers internal (default export only), switched the hooks to args-shape detection, and replaced the function-level test with `hooks.test.mjs`. (Found by live OpenCode testing.)

### Changed

- **Docs/accuracy sweep.** CONVENTIONS §8 registered-skill count 6→4, dirs 10→8; normalized `add-*` skill-name references to `templatecentral:add (X)`; added the §4 "loaded at runtime by" clause to 12 ref-headers; fixed CONTRIBUTING naming examples and a broken README list; removed a plugin-loader leak from the Next.js dashboard example UI; corrected the README to reflect lefthook (was "Husky") and React Router 8 (was v7).

---

## [5.5.0] — 2026-06-29

### Added

- **Scaffold stack recommendation (`templatecentral:scaffold` Step 0).** When a user asks to scaffold without naming a stack, the skill now asks up to two use-case questions and recommends one of the four stacks (Next.js / Vite + React / FastAPI / NestJS) before generating — instead of guessing. `AGENTS.md` cross-references the flow so subagents don't guess either.
- **`FUTURE.md` framework + capability admission gate.** Documented that the capability × stack matrix is already complete (apparent gaps are intentional stack boundaries), added a demand-gate for net-new `add` capabilities, and a new "Frameworks under evaluation" section with an admission bar — Django priority 1 (distinct niche), Go priority 2 (minimal idiomatic layout, not `golang-standards/project-layout`); Flask and Streamlit declined with reasons.

### Fixed

- **NestJS Fastify adapter floor raised to `@nestjs/platform-fastify ≥11.1.27`** (`.claude/rules/nestjs.md`) — the prior `≥11.1.19` floor sat below a trailing-slash auth-bypass advisory fixed in 11.1.24. Scaffold `config-files.md` already pinned `^11.1.24`; this corrects the documented floor the audit/migrate logic reads.
- **NestJS Drizzle install now uses `drizzle-orm@rc`** (`add/database/typescript/nestjs-drizzle.md`) — a bare `pnpm add drizzle-orm` resolved the stable v0.x line instead of the v1 RC the skill's code assumes, matching the Next.js sibling.
- **FastAPI dependency install applies the documented security floors** (`scaffold/fastapi/source-files.md`) — runtime deps were installed unpinned before `pip freeze`, so the Starlette / Pydantic / python-json-logger floors in the rules weren't enforced at install.
- **Hardened the seeded enforcement hooks** (`scaffold/shared/harness-kit.md`, node + python): `block-no-verify` scrubs quoted strings before flag-matching (a commit message mentioning `--no-verify`/`-n` no longer false-blocks); the `protect-files` governance "ask" gate also matches absolute paths (worktree/symlink outside the git root); the rm-guard treats quotes as word boundaries; `stop-checks` (python) accepts lowercase `true` for `stop_hook_active`.
- **Password validation aligned to current authenticator guidance** (`standards/validation-patterns/*`): dropped character-composition regexes for length (min 12, max 128) + breach-screening; verifiers should not impose composition rules.
- **NestJS Swagger UI serves under Fastify** — added `@fastify/static` to the scaffold deps; `@nestjs/swagger`'s `SwaggerModule.setup` serves the UI via Fastify `useStaticAssets()`, which requires it (without it the server logged a missing-package error and `/docs` assets 404'd). Found by running the scaffold; validated `/docs` → 200 with the full UI.
- **Seeded templates now pass their own strict gates** — `nextjs/eslint.config.mjs` names its default export and adds `argsIgnorePattern: '^_'` to `no-unused-vars` (so `_req` params and the `_`-prefix convention don't fail the lefthook `eslint --max-warnings=0` gate); `fastapi/src/app.py` wraps an over-long line so the verbatim file passes `ruff format --check`.
- **Next.js** — added `data-scroll-behavior="smooth"` to `<html>` to clear the Next.js 16 smooth-scroll dev warning.

### Changed

- Drizzle RC pin example bumped `1.0.0-rc.3` → `1.0.0-rc.4` in the Next.js / NestJS rules (the `@rc` tag advanced 2026-06-27; v1 still has no GA). Starlette current-stable note corrected `1.2.1` → `1.3.1`.
- Ecosystem research cache refreshed (`/tc-audit` Step 0, scan 2026-06-29).
- **NestJS scaffold `tsconfig` now `strict: true`** (with `strictPropertyInitialization: false`, the NestJS-idiomatic config) — validated against a real scaffold build (compiles clean; unit + e2e tests green).
- **Vite + React upgraded to React Router v8** (`^8.0.1`) — version bump only; imports are unchanged (v8 keeps `BrowserRouter`/`Route`/`Routes` in the `react-router` entry — `react-router/dom` is for SSR hydration, not the declarative SPA router). Validated end-to-end via a real scaffold (`pnpm build` + tests green).
- Aligned `@types/node` (`^25.9.1`) and `pnpm` (`11.5.2`) pins across the TS stacks; corrected the audit's unfounded "Stop-hook 8-block cap" claim and a stale README workflows comment.
- Deferred (need build / verified-SHA confirmation): OWASP Top 10:2025 web-edition references and CI action SHA-pinning. OWASP Agentic Top 10 2026 (ASI) and the AWS Responsible AI Lens were already current in `add/ai-security`.

---

## [5.4.0] — 2026-06-26

### Added

- **Skill-capture — turn repeated workflows into committed project skills (Thread 3-B).** Every scaffold now seeds (1) a silent `PostToolUse` hook on `Skill__.*` that logs skill usage to `.claude/skill-usage.log` (gitignored, per-developer; **never nags** — logger, not nagger), and (2) an on-demand **`/skill-audit`** project skill that aggregates the log, filters out built-ins / namespaced plugin skills / already-captured skills, surfaces anything used **≥2× with no project skill**, and walks authoring one. Plus a `## Skill capture` norm in the seeded `AGENTS.md` (*"a workflow done twice → author a project skill; don't vendor third-party skills — re-author them"*). The repo accumulates the workflows you actually repeat, instead of them living only in session memory. Validated end-to-end (log extraction, aggregation, candidate filtering).
- **Build-artefact `permissions.deny` in seeded `settings.json`.** Every scaffold now denies Claude from *reading* generated/dependency dirs — per stack (`node_modules`, `.next`, `dist`, `coverage`, `.turbo`, `*.tsbuildinfo` for TS; `.venv`, `__pycache__`, `.pytest_cache`, `.ruff_cache`, `.mypy_cache`, `htmlcov` for FastAPI) — so Claude's agentic search doesn't burn context on machine-generated noise. Anthropic's documented best practice (*How Claude Code Works in Large Codebases*); complements the existing secret denies. **Salvaged from PR #1** (the part Anthropic actually recommends); the PR's verbose-`CLAUDE.md` approach was *dropped* — the same blog flags "using CLAUDE.md for reusable expertise that belongs in a skill" as a common mistake, so `CLAUDE.md` stays the lean `@AGENTS.md` one-liner.

---

## [5.3.0] — 2026-06-25

### Added

- **Day-2 harness re-sync (3-way merge).** `templatecentral:migrate` Phase 5 is no longer report-only — it can now safely upgrade an existing project's harness to the current templateCentral version *without clobbering edits*. Scaffolds and migrations seed a committed `.claude/.harness-base/` snapshot of the as-seeded content (the merge base); Phase 5d 3-way-merges user-co-owned files (`AGENTS.md`, `CLAUDE.md`, the verify-skill) via `git merge-file` (upstream changes apply, user edits preserved, conflict markers only where they genuinely overlap), overwrites the enforcement layer to canonical, and reseeds missing files — all behind a dry-run + human gate, refreshing the snapshot + `origin_hash` + `templatecentral_version` afterward. `settings.json` merges structurally (not raw text). The base snapshot is tamper-guarded by `protect-files.sh`. Validated end-to-end. This is what lets existing projects adopt the v5.2.0 lefthook/CI/verifier safely. (Thread 3-A.)
- **Docs-coupling pre-commit warn (lefthook).** A warn-only `docs-coupling` command in the seeded `lefthook.yml` pre-commit: if an env template (`.env.example` / `.env.default`) is staged without `README.md`, it reminds you to update the README's Env Vars section — **commit still proceeds** (never blocks). Ports the `.env`↔README coupling nudge from a matured downstream project. Complements the changed-code⇒`CHANGELOG.md` CI gate already seeded in v5.2.0. Validated: warns on env-only stages, silent when README is also staged; `lefthook validate` accepts it.

---

## [5.2.0] — 2026-06-25

### Added

- **Seeded git-hook layer (lefthook).** Every scaffold now seeds `lefthook.yml`, `.lefthook/commit-msg.sh`, and `.gitleaks.toml` — a commit-time enforcement layer that runs for every committer (agent *or* human), not just inside Claude Code. Pre-commit: prettier+eslint (TS) / ruff (FastAPI) on staged files + `tsc`/`pyright` typecheck + `gitleaks protect --staged` secret scan; commit-msg: Conventional Commits; pre-push: the quality gate. Chose **lefthook over Husky** because it is a single Go binary that runs in both the TS stacks and the Python (FastAPI) stack (Husky needs a Node runtime). Hard-local; coverage / changed-line gates land in the CI workflow (next increment). The new files are drift-tracked in `harness.json` and gated by `protect-files.sh`. Adopted from a matured downstream project's DevSecOps setup, re-expressed in lefthook for polyglot support.
- **Seeded CI quality gates (GitHub Actions).** A seeded `.github/workflows/ci.yml` adds the hard-gate half of the quality story: changed-line coverage via `diff-cover` (≥80% on the diff — one tool across stacks, reading the Cobertura XML both Vitest and pytest-cov emit), a lockfile-in-sync check (`pnpm install --frozen-lockfile`), a full-history gitleaks scan, and a changelog-touched gate (`src/` changed ⇒ `CHANGELOG.md` must change, bypass via a `skip-changelog` label). Version pinning stays **caret-floors + committed lockfile** (not reversed) — the frozen-install check covers reproducibility without an anti-caret ban.
- **Seeded harness integrity verifier (`.claude/verify-harness.sh` + `regen-harness.sh`).** Closes the loop on `harness.json`, which recorded `origin_hash`es that nothing checked. A portable bash sensor (SHA-256; jq/node/python3 fallback so it runs on every stack — unlike a Node-only `.mjs`) recomputes the **enforcement-layer** hashes (hooks, `settings.json`, lefthook, gitleaks, CI) and fails CI / pre-push on drift; living docs (`AGENTS.md`, skills) are excluded so they evolve without false positives. The baseline is re-blessed only by a **human** running `regen-harness.sh` (an agent regenerating it would mask drift — explicit-baseline best practice). `harness.json` and the verifier scripts were added to `protect-files.sh`'s approval list so the baseline can't be silently rewritten. Validated end-to-end (OK / tamper→drift / missing / living-doc-ignored / regen).

### Security

- **Next.js auth: optimistic-proxy + authoritative-layout model.** `add (auth)`'s `proxy.ts` called `auth.api.getSession()` directly in the Edge-runtime proxy (unreliable — it pulls in Node-only DB/crypto code) and the protected `DashboardLayout` did no server-side check, so route protection relied entirely on the proxy. The proxy now does an Edge-safe optimistic `getSessionCookie()` check for routing/redirects, and the layout does the authoritative `auth.api.getSession()` validation (redirect on failure) — matching better-auth's documented Next.js pattern.
- **Harness: `protect-files.sh` now actually gates governance files.** The hook "warned" via `exit 1` on writes to `AGENTS.md`/`CLAUDE.md`/`.claude/settings.json`/`.claude/hooks/*`/`Dockerfile`, but `exit 1` is non-blocking on PreToolUse — the edit went through and the message never reached the model. It now emits a `permissionDecision: "ask"` JSON envelope so Claude Code prompts for human approval before the write. Affects every newly scaffolded/migrated project.
- **`block-no-verify.sh` now blocks `git checkout`/`git restore` on guard-layer files** (`.claude/`, `lefthook.yml`, `.github/`, `AGENTS.md`, `CLAUDE.md`, `docs/CONSTITUTION.md`). Previously an agent could silently wipe enforcement config by discarding working-tree changes to it — a real data-loss class observed in a downstream project.

### Fixed

Repo-wide skill-content cleanup (audit + smell/debt/dedupe pass). 37 reference files touched, net −105 lines.

- **Security drift reconciled across stacks.** The Vite stack shipped a *weaker* `fileUploadSchema` (missing the extension whitelist and `../`/decode path-traversal checks) and a logging redaction list that silently omitted `address` — both restored to the canonical in `standards/validation-patterns/patterns.md`. `passwordSchema` had diverged; all stacks now share the strongest superset (min-12 + lower + upper + number).
- **Correctness fixes.** Next.js pagination truncated snake_case sort fields (`desc_created_at`) — fixed to match the NestJS sibling. FastAPI Pydantic v2 `@field_validator` missing `@classmethod`. FastAPI `list_users` had a return annotation that contradicted its own "never return raw ORM objects" note (two files).
- **Info-disclosure hygiene.** Removed raw `ValidationError` interpolation (its `str()` echoes submitted input) from FastAPI validation examples.
- **Type-safety regressions** removed: `as any` in NestJS logging, untyped `@Req()`, untyped `JSON.parse`, dropped Drizzle schema generic, untyped axios responses.
- **Deduplication.** Collapsed a ~110-line verbatim auth section in `sqlalchemy-iam.md` to a pointer; removed duplicate `## Validate` blocks (6 files), duplicate test helpers (2 files), and a duplicated AGENTS.md routing row; reconciled drifted IAM-token error handling.
- **Hygiene:** `typing.Sequence` → `collections.abc.Sequence` (3 sites), Ruff `B904 from None`, `==`→`===` in TS examples, deprecated unused exports/params removed, 500-message casing aligned, log `pagehide` flush added, mixed camelCase serialization aliases fixed, missing imports added, `mutation-testing` CI Node 22 → 24.
- **Anti-drift:** the seeded `FUTURE.md` credit no longer hardcodes a version string (was "v4.0"), so it cannot re-stale.
- **UI consistency:** raw Tailwind colors in the generated scaffold UI (`text-red-*`, `bg-white`, `bg-green-*`, `bg-black`, etc.) replaced with shadcn theme tokens so generated components adapt to dark mode; reconciled the drifted `error-log-handler.ts` parameter name across the Next.js/Vite scaffolds (kept as separate per-stack files, not merged).

---

## [5.1.0] — 2026-06-15

Marketplace-readiness release. Separates repo-maintenance tooling from the shipped plugin surface so installed projects carry only end-user skills.

### Changed

- **`audit` and `write-skill` are now repo-internal contributor skills, not shipped plugin skills.** Both moved from `skills/` to `.claude/skills/` and were renamed to project skills `/tc-audit` and `/tc-write-skill`. They are available when you clone and open this repo, but are no longer installed into end-user projects (the marketplace ships only the plugin's `skills/` directory). Rationale: their purpose is maintaining templateCentral itself (`lint-skills.sh`, CONVENTIONS.md, the skill tree) — they were never meaningful for a scaffolded app, yet every install carried them and their routing rows.
- **Shipped skill count is now 8** (4 user-invocable: `scaffold`, `add`, `migrate`, `standards` + 4 de-registered cat-path utilities: `build`, `test`, `review`, `cleanup`). README and `marketplace.json` counts updated from 10.

### Fixed

- **Scaffolded `AGENTS.md` no longer advertises `templatecentral:audit`.** The `| full ecosystem + accuracy audit |` routing row was embedded in all four scaffold `source-files.md` templates and the migrate routing table, pointing end-user projects at a skill that only ever audited the templateCentral repo. Removed from all five sites.
- **Lint guard updated**: `templatecentral:audit` / `:write-skill` added to the ghost-name ban so a plugin-namespaced reference to either inside shipped `skills/` now fails the gate (they resolve only as `/tc-audit` / `/tc-write-skill` project skills).

### Repo

- **Release history tagged**: annotated git tags `v1.0.0` … `v5.1.0` created retroactively, each pinned to the commit that introduced that `plugin.json` version.

---

## [5.0.1] — 2026-06-12

### Fixed

- **`.agents` symlink must never be committed** — all four scaffold `.gitignore` templates now list `.agents` (with the why), and the harness kit Step F + migrate Step 4f-2 instruct verifying/adding the entry. A git-tracked symlink breaks Windows CI build agents (e.g. "Unable to load symbolic/hard linked file" on Azure DevOps hosted runners); the symlink is per-machine convenience and should be recreated locally. Lesson adopted from a reference harness, which documented the failure in production CI.

---

## [5.0.0] — 2026-06-12

Major release. Includes the changes previously staged (unpublished) as 4.6.0.

### BREAKING

- **Add-capability consolidation**: `endpoint`/`api-route`/`module` merged into `endpoint` (per-stack files); `component` folded into `feature`; `mutation` renamed `mutation-testing`. Aliases for all old names remain in `add/SKILL.md` routing — existing invocations continue to work.
- **Utility skills (build/test/review/cleanup) are now cat-path only**: `templatecentral:build`, `templatecentral:test`, `templatecentral:review`, `templatecentral:cleanup` no longer resolve as registered skills — the OLD form (registered skill invocation) is banned; use the cat-path contract instead: `cat "$HOME/.claude/plugins/marketplaces/templatecentral/skills/build/implementation.md"`. All references swept across skill files.
- **Harness schema floor bumped 4.0.0 → 5.0.0**: AGENTS.md markers and `templatecentral:migrate` now target 5.0.0. `templatecentral:migrate` upgrades 4.x projects and converts flat seeded skills (`<name>.md`) to `<name>/SKILL.md` directory form.

### Added

- **Loop engineering**: scheduled `ecosystem-refresh` and `scaffold-verify` GitHub Actions loops; loop-engineering research topic added as audit Step 0b to surface harness-engineering practice from community sources.
- **`add (logging)` for Vite+React**: logging capability extended to the fourth stack (was FastAPI/NestJS/Next.js only).
- **Audit conventions checks C1–C6 folded into lint (C1–C4 as new checks; C5 was a duplicate of C3; C6 merged into the existing jurisdiction check)**: ghost-utility-name ban and version-stamp ban (`STRICT_DOC_SYNC`) now enforced by lint; `check_harness_version_matches_plugin` catches straggler version sites.
- **`validate-manifest` extended checks**: plugin extended fields, marketplace consistency, CHANGELOG heading presence — all validated on every CI run.
- **Shellcheck CI job**: `shellcheck scripts/*.sh` + `bash -n` syntax check added to `validate-skills.yml`.
- **Shared migrate cores**: `drizzle-to-kysely.md` shared migration guide; backend-extraction `common.md` shared core for FastAPI + NestJS extraction paths.
- **`FUTURE.md` roadmap**: approved harness-kit extraction (Option A) documented as the v5.x roadmap.
- **Shared harness kit** — the ~560-line harness kit (settings.json, 8 hook scripts, CONSTITUTION/FUTURE templates, harness steps) now lives once in `skills/scaffold/shared/harness-kit.md` with a per-stack delta table; all 4 scaffolds + migrate load it (removes ~1,832 duplicated lines and the copy-drift bug class).
- **`templatecentral:audit` 2.6.0 — community-consensus harness research** (Step 0b): each audit now scans Anthropic official guidance plus community sources (claude-code GitHub discussions, practitioner write-ups) for harness-engineering practice, graded `RECOMMENDED` (official) / `CONSENSUS` (≥3 sources) / `EMERGING` (track only). RECOMMENDED/CONSENSUS gaps become targeted Step 3H checks. Cache template gained a matching section; first scan cached 2026-06-12.
- **Lint: `check_seeded_skill_paths_are_directories`** — fails on any scaffold/migrate instruction seeding a flat `.claude/skills/<name>.md`; `check_scaffold_seeds_complete_harness` now positively requires `-verify/SKILL.md` directory form and the `stop_hook_active` guard in every scaffold.
- `skills/write-skill/implementation.md` — authoring checklist moved out of the registered SKILL.md body (CONVENTIONS §3 compliance); SKILL.md is now detection + cat only.

### Fixed

- **Execution-verified all four scaffolds end-to-end; fixed the template bugs the runs surfaced** (NestJS: missing eslint-config-prettier peer + @scarf/scarf allowBuilds + tsconfig missing test/** include; FastAPI: pyright-clean templates — ConfigDict explicit expansion, `_send(message: Message)` typing, setattr for logging handler, import order — and requirements-dev.txt wired into install; Vite: Slot misuse, CSS @import order; all stacks: format-before-first-check note).
- **Execution-verified the Next.js scaffold end-to-end; fixed 4 template bugs it surfaced** (missing `LinkItem` re-export; FlatCompat ESLint config broken on current eslint-config-next — replaced with native flat imports; hook scripts excluded from app ESLint; Prettier singleQuote aligned with template sources) plus pnpm `allowBuilds` for sharp/unrs-resolver.
- **`pre-guard.sh` stdin key bug**: was reading the wrong JSON keys (silent no-op); `.env.example` exemption also corrected.
- **Drift-check false positive**: drift-check Step 2 was comparing the schema-floor marker against plugin semver, causing a false drift on every fresh project — now reads `harness.json templatecentral_version`.
- **Lint weak checks**: PCRE portability, unscoped version pins, zod message-key, seeded-skills awk (dead on BSD awk) — all hardened.
- **Scaffold dead code removed**: FastAPI Django/Flask branches, unused `DirectoryManager` utils, duplicate `verify.sh`, stale changelog block.
- **Dead "Full migration" migrate branch removed** from `templatecentral:migrate`.
- **CHANGELOG duplicate 4.5.0 headings merged**.
- **LICENSE year** corrected.
- **`FUTURE.md` seam pointers** corrected to current skill paths.
- **Docs made version-stamp-free**: all prose version stamps removed from README, EXAMPLES, CONTRIBUTING, FUTURE, SECURITY; `STRICT_DOC_SYNC=1` now hard-fails in CI.

### Fixed (from 4.6.0 staging — harness, doc-verified against official Claude Code docs)

- **Seeded project skills are now directories** (`.claude/skills/<name>/SKILL.md`) in all 4 scaffolds + migrate Phase 4. Flat `.claude/skills/<name>.md` files are silently ignored by Claude Code — every previously scaffolded project's `*-verify` skill never loaded. harness.json templates and hash commands updated to match.
- **Skill scoping order corrected** (root AGENTS.md + audit Step 3H): per current official docs, user (personal) skills override project skills on name collision — the previous claim was reversed. Plugin namespacing unaffected.
- Secrets defense-in-depth: FastAPI `.dockerignore`/`.gitignore`/`permissions.deny` now cover `src/.env` (was root-anchored — secrets were baked into Docker images and agent-readable); skills now ask the user to edit `.env` files instead of instructing hook-blocked agent edits.
- `skills/scaffold/fastapi/source-files.md`: removed duplicate `strict-transport-security` entry in `_SECURITY_HEADERS` — scaffolded FastAPI apps were emitting the HSTS header twice.
- `.claude/rules/nextjs.md`: pinned Next.js to `≥16.2.6` (16.2.5 is insecure for Turbopack deployments — App Router prefetch auth-bypass and WebSocket SSRF advisories).

### Fixed (from 4.6.0 staging — stacks)

- **FastAPI**: validation errors no longer echo submitted input (422 bodies/logs); `exc.headers` preserved (WWW-Authenticate, Retry-After); Beanie guide rewritten onto PyMongo async (`AsyncMongoClient` — the previously shown Motor class does not exist); pymongo floor ≥4.13; ForwardedHostMiddleware validates the peer against TRUST_PROXY before honoring X-Forwarded-Host; password fields bounded (`max_length=128`).
- **NestJS**: auth throttler fixed — global 3-req/15-min guard would have rate-limited the entire API; now a sane global default with `@Throttle` on login/register only. `ZodValidationException` handled in the exception filter (400 + fieldErrors; serialization failures log-and-genericize as 500). `@/` alias imports converted to relative (scaffold defines no paths mapping). PaginationService registration + `createZodDto` usage corrected. Swagger gate keys off `ENVIRONMENT` consistently.
- **Next.js**: scaffold now defines `src/lib/constants/routes.ts` (`PAGE_ROUTES`/`API_ROUTES`) — previously every fresh scaffold failed its own build gate. Auth rate-limit example rewritten: keyed on the right-most untrusted X-Forwarded-For hop only when TRUST_PROXY is set, fails closed otherwise, placed before the public-route short-circuit (was unreachable dead code), `request.ip` removed (gone in Next 15+). TRUST_PROXY unified to a hop-count convention across scaffold/auth/request-origin. `__dirname`-in-ESM migration runners fixed. `@vitest/coverage-v8` added (pre-push coverage run failed without it).
- **Vite + React**: validation-patterns Pattern 1 rewritten to the real `CustomFormField` API (previous example didn't typecheck); password schema (min 12) added; nested code fences fixed (template extraction corrupted); `.dockerignore` trimmed 236 → ~50 relevant lines; auth/feature services now Zod-validate responses; test command table matches actual scaffold scripts.
- **Cross-stack**: full-stack-pairing proxied to an `/api` prefix neither backend serves (Next rewrite destination + Vite proxy rewrite fixed); drift-check Step 2 rewired from a nonexistent `version` frontmatter to the real SSOT (plugin.json + rules files); backend-extraction guides no longer drop uncommitted work in the snapshot step and gained an auth-rewiring step (better-auth client must be replaced with JWT-endpoint calls); review/update uses `pnpm outdated`/`pip list --outdated` instead of per-package WebFetch; ai-security tier mapping covers all of LLM01–LLM10.

### Corrected (ecosystem cache)

- nginx current stable is 1.30.2 (1.30.x line) — prior cache said 1.28.3; the Vite Dockerfile pin was correct all along.
- better-auth Drizzle adapter is a separate package (`@better-auth/drizzle-adapter`); stateless no-database sessions confirmed real.

### Known

- NestJS scaffold tsconfig has `noImplicitAny: false` while the seeded AGENTS.md promises "no `any`" — enabling `strict: true` is deferred pending a scaffold build test.

---

## [4.5.0] — 2026-06-05/06

### Added (2026-06-06 — reference harness improvements)

- **`stop_hook_active` re-entry guard** (all 4 stacks, `stop-checks.sh`): reads `stop_hook_active` from the Stop hook's stdin JSON and exits 0 immediately if true — prevents the Stop gate from triggering an infinite re-entry loop when Claude re-runs after a blocking exit 2. The reference harness uses this pattern; templateCentral now exceeds it by checking via the guaranteed-present runtime (Node for TS, python3 for FastAPI).
- **Tightened injection patterns** (`user-prompt-guard.js`/`.py`, all 4 stacks): removed `'you are now a '` (false-positive on "you are now a reviewer") and `'pretend you are'` (false-positive on "pretend you are a user logging in"); replaced with specific jailbreak variants: `'you are now a different ai'`, `'you are no longer bound'`, `'pretend you are not bound'`, `'pretend you have no restrictions'`, `'act as if you have no restrictions'`, `'developer mode enabled'`. Lower false-positive rate, same or higher true-positive coverage.
- **`docs/CONSTITUTION.md` scaffold** (all 4 stacks): seeds a generic binding-invariants document template with placeholders for architecture, security, testing, git, and agent-governance rules. `session-context.sh` now re-injects it on every SessionStart if present — project-specific invariants survive compaction. `protect-files.sh` warns on edits. Pattern adopted from a reference project (where it is the single source of truth for what overrides all other guidance).

### Added (2026-06-05)

### Added

- `skills/audit/implementation.md` (v2.5.0): new **Step 7 — Documentation sync**. Every audit now keeps markdown and version markers accurate via two tracks — structural markers auto-update to match `plugin.json`; narrative docs (README, EXAMPLES, FUTURE, CONTRIBUTING, SECURITY) are checked and flagged with drafted fixes for approval.
- `scripts/lint-skills.sh`: `check_harness_version_matches_plugin` — harness.json `templatecentral_version` in scaffold/migrate templates must equal `plugin.json`. Introduced `HARNESS_SCHEMA_VERSION` constant.
- `scripts/lint-skills.sh`: `check_agents_marker_not_drifted_to_semver` — the AGENTS.md `@X.Y.Z` line-1 marker is a migration schema floor; guarded against drifting above `HARNESS_SCHEMA_VERSION` (which would break `migrate` Phase 0).
- `scripts/validate-manifest.sh`: new **DOC SYNC** section — README version badge, repo `.claude/harness.json` `templatecentral_version`, and repo `AGENTS.md` marker all validated against `plugin.json`.

### Added (multi-agent audit — scaffolding completeness)

- **Verbatim `package.json` for all 3 TS stacks** (`config-files.md`) — previously referenced a non-existent "Part A / Generation Conventions" template, so the build/test gate's scripts (`build`, `check`, `test`, `prepare`, etc.) were unresolvable and agents had to invent the manifest. Deps enumerated from each stack's import surface; versions web-verified to current stable (June 2026). The dangling references in `source-files.md` now point to the verbatim files.
- **`eslint.config.mjs` for Next.js** — Next 16 removed `next lint`; the scaffold shipped no flat config, so `pnpm check`'s lint step would fail. Added a `FlatCompat`-based config (+ `@eslint/eslintrc` dep) extending `next/core-web-vitals` + `next/typescript`.

### Changed (audit — versions, guards, docs)

- `.claude/rules/fastapi.md` + cache: **Starlette floor corrected to ≥1.0.1** (BadHost fix actually landed in 1.0.1, not 1.1.0; current stable 1.2.1) — web-verified, supersedes the cache.
- `.claude/rules/nextjs.md` + `vite-react.md`: added **React ≥19.2.7** floor (RSC DoS advisory fix; 19.2.6 had a Server-Actions regression). Scaffold package.json pins bumped to `^19.2.7`.
- **ESLint pinned to `^9` across all 3 TS stacks** (package.json `eslint` + `@eslint/js`). Web-verified rationale: `eslint-config-next 16` (nextjs) and `eslint-plugin-react-hooks 7` (vite) do not support ESLint 10 — its peer range caps at `^9`; ESLint 10 would break `pnpm install` under strict mode. NestJS aligned to `^9` for cross-stack consistency (its plugins do support 10). `globals` left at its current major (it is not tied to the ESLint version).
- `block-no-verify.sh` (all stacks): `rm -rf` guard now catches **split short flags** (`-r -f`), long-form (`--recursive --force`), and more high-value paths (`test`, `.husky`, `.git`); functionally re-tested.
- TS `stop-checks.sh`: added `command -v pnpm` guard so a missing pnpm degrades gracefully instead of hard-blocking the turn.
- `skills/add/ai-security/implementation.md`: ASI04 retitled to the official **"Agentic Supply Chain Vulnerabilities"**; LLM01 now frames denylist pattern-matching as a first layer, with the structural controls (role separation, least-agency, output validation) called out as load-bearing.
- `EXAMPLES.md`: refreshed the stale 5-event harness description to the current 7-event kit; removed the incorrect "better-auth ships in base Next.js" claim (it is added via `add (auth)`).
- `skills/scaffold/fastapi/config-files.md`: added `asyncio_mode = "auto"` to the pytest config (pytest-asyncio was installed but unconfigured).
- Drizzle pin references bumped to `v1.0.0-rc.3`.

### Fixed (multi-agent audit — schema correctness, verified against official Claude Code hooks docs)

- **Removed `continueOnBlock`** from every PostToolUse handler (4 scaffolds + 2 migrate templates) and from the audit checklist that wrongly verified it — the field does not exist in the hooks schema.
- **Removed the invalid piped `if`** (`"Edit(*.ts|*.tsx)|Write(*.ts|*.tsx)"`) — the `if` field holds exactly one permission rule. PostToolUse now filters to source-file edits **in-script** instead.
- **Post-compaction recovery now works:** replaced the inert PreCompact/PostCompact re-injection (PostCompact is observability-only and cannot inject context) with a **SessionStart** hook (`matcher: startup|resume|compact`) that re-injects routing context + universal invariants via stdout. New script `session-context.sh`.
- **FastAPI hooks are now venv-aware:** `post-edit-typecheck.sh`, `stop-checks.sh`, `subagent-stop.sh` activate `.venv` (hooks spawn a fresh shell that doesn't inherit it) and no-op gracefully if pyright/pytest is absent — previously the type gate silently no-opped (fail-open) and the test/subagent gates hard-blocked spuriously.
- **Broadened `permissions.deny`** to cover `.env.development`/`.dev`/`.uat`/`.test` (the write-guard blocked all `.env*` but the read-guard had gaps); `.env.example`/`.env.default` remain readable.
- Event set is now 7 (SessionStart replaces PreCompact+PostCompact); lint `check_scaffold_seeds_complete_harness` updated accordingly.

### Security

- **Full harness parity — seeded `.claude/hooks/` script kit (was inline `args[]`).** All 4 scaffolds + both migrate templates now seed a complete 7-event hook kit as self-contained scripts, matching the reference production harness:
  - **PreToolUse** — `protect-files.sh` (block `.env*`/CI/cert writes, warn on governance files) + `block-no-verify.sh` (block `--no-verify`, **direct commits/force-push to protected branches, `rm -rf` on source dirs**).
  - **UserPromptSubmit** — `user-prompt-guard.{js,py}`: injection patterns (OWASP LLM01) **plus credential-leak detection** (LLM02: AWS/GitHub/Anthropic keys, PEM blocks, DB URLs).
  - **PostToolUse** — filtered to source-file edits in-script (no `if` field, no `continueOnBlock` — neither does what was intended; verified against CC docs).
  - **PostToolUseFailure** (new), **SubagentStop** type-gate (new), **SessionStart** context re-injection (replaces the inert PostCompact re-inject).
  - **Stop** test gate.
  - JSON parsing uses the runtime guaranteed present per stack (Node for TS, python3 for FastAPI) so guards **fail safe**, not open.
  - Every guard functionally tested (block/allow correctness); `check_scaffold_seeds_complete_harness` enforces all 7 events + `permissions.deny` + the 8 hook scripts across every template.
- **`permissions.deny` Read-block for secrets (defense-in-depth).** All 4 scaffolds + both migrate `settings.json` templates now deny `Read(.env)`, `Read(.env.local)`, `Read(.env.*.local)`, `Read(.env.production*)`, `Read(.env.staging*)`, and `Read(./secrets/**)`. Previously the harness blocked *writing* `.env*` (PreToolUse) but an agent could still **read** real secrets — closing the gap matches the universal pattern used by the reference services. `.env.example`/`.env.default` remain readable. Lint (`check_scaffold_seeds_complete_harness`) now requires the deny block.
- **Scoped skills enforcement (least-agency / OWASP Agentic ASI02).** All seeded project skills (`api-verify`, `nest-verify`, `next-verify`, `vite-verify`, `next-migrate` in both scaffold and migrate) now declare a tightly-scoped `allowed-tools:` line (e.g. `Bash(pnpm *)`, `Bash(python *), Bash(ruff *)`). Previously they declared none and inherited unrestricted tool access — templateCentral preached scoping in its Skills Security section but did not model it in the skills it seeds.
- `scripts/lint-skills.sh`: `check_seeded_skills_scope_tools` — every seeded `*-verify`/`*-migrate` skill must declare a scoped `allowed-tools:`; and `check_no_unscoped_bash_grant` — no `allowed-tools:` may grant bare `Bash` (must be `Bash(...)`).
- `scripts/lint-skills.sh`: `check_scaffold_seeds_complete_harness` — every scaffold + migrate `settings.json` template must seed the complete enforcement hook set (PreToolUse secrets guard + `--no-verify` block, `UserPromptSubmit` injection firewall, `PostToolUse` typecheck, `Stop` test gate, `SessionStart` context recovery, `skillListingBudgetFraction`). Previously verified only by the audit's manual Step 3H checklist; now lint-enforced so an edit can't silently ship a harness with a hole.

### Fixed

- `skills/scaffold/fastapi/source-files.md`: removed duplicate `strict-transport-security` entry in `_SECURITY_HEADERS` — scaffolded FastAPI apps were emitting the HSTS header twice.
- `.claude/rules/nextjs.md`: pinned Next.js to `≥16.2.6` (16.2.5 is insecure for Turbopack deployments — App Router prefetch auth-bypass and WebSocket SSRF advisories).
- Version-marker drift: `templatecentral_version` was stale at `4.0.0` in all four scaffold templates, the migrate template, and the repo's own `.claude/harness.json`; README badge and `plugin.json` now aligned. All `templatecentral_version` fields and the README badge synced to `4.5.0`. The AGENTS.md `@4.0.0` schema-floor marker intentionally left pinned.

### Changed

- `skills/scaffold/{fastapi,nestjs,nextjs}/source-files.md`: documented `TRUST_PROXY` one-hop (ALB → App) vs two-hop (ALB → Traefik → App) topologies inline at each proxy-config site.
- `AGENTS.md` + `README.md`: surfaced harness **adoption/retrofit** as a discoverable intent routing to `templatecentral:migrate` — recovering the harness into a project built without templateCentral was already supported by `migrate` (Phases 1–5) but was not discoverable in the routing tables.
- Scaffold seam footers made timeless (`None activated.` instead of `None activated in v4.0.`) so generated projects don't ship version-stamped status text that drifts.

---

## [4.4.0] — 2026-06-04

### Security

- All 4 scaffold `settings.json` templates + `migrate/general`: added `PreToolUse` handler with `matcher: "Bash"` that blocks any bash command containing `--no-verify` (reads `tool_input.command` — not top-level `command`). Without this guard, agents could bypass Stop and all other hooks via `git commit --no-verify`.
- `skills/scaffold/fastapi/source-files.md`: added `strict-transport-security: max-age=31536000; includeSubDomains` to `SecurityHeadersMiddleware` — FastAPI scaffold was the only stack missing HSTS (NestJS/Next.js/Vite-React all had it).

### Fixed

- `.claude/rules/fastapi.md`: Starlette version updated from `1.0` to `≥1.1.0` — Starlette ≤1.0.0 is vulnerable to GHSA-86qp-5c8j-p5mr (malformed Host header auth-bypass; avoid `request.url.path` for auth-critical path matching, prefer `scope["path"]` or endpoint-level `Depends()`/`Security()`).
- `skills/migrate/general/implementation.md`: updated both TS and FastAPI `settings.json` templates to match scaffold — converted PreToolUse hooks from shell-string to args[] exec form, added block-`--no-verify` Bash guard, added `UserPromptSubmit` prompt-injection firewall, added `skillListingBudgetFraction: 0.02`.

### Added

- All 4 scaffold `settings.json` templates: added top-level `"skillListingBudgetFraction": 0.02` — caps skill-listing context overhead for projects that install multiple plugins.
- `scripts/lint-skills.sh`: new `check_no_toplevel_command_in_hooks` check (TIMELESS) — catches hook commands that read bash input from top-level `d.command` instead of `d.tool_input.command`, which silently returns empty string and defeats the hook.
- `skills/audit/implementation.md` (v2.4.0): added block-`--no-verify` harness check item to Step 3H; updated changelog.
- `skills/add/database/python/sqlalchemy-iam.md`: added "Sync vs async" rationale note near `list_users` and auth routes — the file is loaded independently so the reasoning was missing for IAM-auth projects.
- `skills/add/database/python/sqlalchemy.md`: added "Sync vs async" rationale note after auth routes block (`register`/`login`/`get_me`) — note previously only appeared near `list_users`, leaving the auth section without explanation.

### Changed (FastAPI async route handler consistency)

Route handlers that perform or will eventually perform I/O now use `async def` consistently — `def` is reserved for sync SQLAlchemy handlers (where FastAPI thread-pool semantics are the correct choice, and where an explanatory note is present). Affected files:

- `skills/add/endpoint/implementation.md`: `def my_endpoint` → `async def`
- `skills/add/auth/fastapi.md`: `def register`, `def login`, `def get_me` → `async def`; added `response_model=TokenResponse` to rate-limiter snippet
- `skills/add/logging/fastapi.md`: added `response_model` to `/login`, `/logout`, `/token/refresh` examples
- `skills/add/pagination/fastapi.md`: `def list_projects` → `async def`
- `skills/scaffold/fastapi/source-files.md`: `def example_endpoint` → `async def`
- `skills/migrate/nextjs-backend-extraction/fastapi.md`: added `response_model=` to all three user CRUD routes and the `/repos` integration route
- `skills/standards/validation-patterns/fastapi.md`: added `response_model=` to `/upload` and form-data `/login` examples
- `skills/scaffold/fastapi/source-files.md`: `def home`, `def health` → `async def` for consistency with `example_endpoint`

---

## [4.3.0] — 2026-06-04

### Added
- `skills/scaffold/nextjs/config-files.md`: `poweredByHeader: false` added to `next.config.ts` — removes the `X-Powered-By: Next.js` response header, eliminating a fingerprinting vector
- `skills/scaffold/nextjs/config-files.md`: commented `images.remotePatterns` placeholder added to `next.config.ts` — prevents surprise runtime errors for projects using `next/image` with external URLs
- `skills/scaffold/vite-react/config-files.md`: commented `server.proxy` skeleton added to `vite.config.ts` — standard starting point for proxying API calls to a backend (FastAPI/NestJS) during local dev
- `skills/scaffold/vite-react/config-files.md`: `preview: { port: 3000 }` added to `vite.config.ts` — aligns `vite preview` port with the dev server so production-build testing is consistent

### Changed
- `skills/scaffold/vite-react/config-files.md`: nginx image bumped from `nginx:1.28.3-alpine3.23` to `nginx:1.30.2-alpine3.23` — stable branch advanced two minor versions
- `skills/scaffold/fastapi/config-files.md`: Python image bumped from `python:3.13.3-slim` to `python:3.13.13-slim` — latest patch on the 3.13 LTS line

---

## [4.2.0] — 2026-05-30

### Added
- `scripts/pre-guard.sh` — centralised PreToolUse guard for templateCentral's own harness: blocks `.env*` (except `.env.example`), `.github/workflows/`, cert files (`.pem`/`.key`/`.p12`/`.pfx`/`.secret`), and credential files (`credentials.json`/`.netrc`/`.secrets`). All other paths — skills, specs, tests, app code — exit 0 immediately.
- `.claude/settings.json`: added **PreToolUse hook** wired to `scripts/pre-guard.sh` — templateCentral's own repo now enforces the same sensitive-path guard it seeds into scaffolded projects.
- All 4 scaffold stacks + migrate: **`.agents → .claude` symlink** created after harness bootstrap (`ln -s .claude .agents`) — makes `AGENTS.md`, `settings.json`, `rules/`, `skills/`, and `hooks/` discoverable by any agent framework that resolves from `.agents/`. One source of truth, zero duplication.
- All 4 scaffold stacks + migrate: **context load order note** appended to the `## AI Harness` block in the scaffolded `AGENTS.md` template — documents the full instruction chain (`managed policy → ~/.claude/CLAUDE.md → CLAUDE.md @AGENTS.md → AGENTS.md → .claude/rules/*.md`) and explicitly states that `CLAUDE.md` is optional and that hard enforcement lives in `settings.json` hooks only.

### Changed
- All 4 scaffold stacks + migrate: **PreToolUse guard expanded** — previously blocked `.env*` only; now also blocks `.github/workflows/`, cert files (`.pem`/`.key`/`.p12`/`.pfx`/`.secret`), and credential files (`credentials.json`/`.netrc`/`.secrets`). Skills, specs, tests, and all application code remain unrestricted (exit 0).
- All 4 scaffold stacks: **merge instruction corrected** — "merge the `PostToolUse` hook" → "merge all hook entries (PreToolUse, UserPromptSubmit, PostToolUse, Stop, PostCompact)". Previously, running scaffold on a project with an existing `settings.json` silently skipped four of the five hooks.

### Fixed
- All description strings in scaffold and migrate referencing `PreToolUse` updated to accurately reflect expanded protection scope (was `.env*` only).

---

## [4.1.0] — 2026-05-28

### Security
- `skills/scaffold/*/source-files.md` (all 4 stacks): added **`UserPromptSubmit` hook** to scaffolded `.claude/settings.json` — pattern-checks incoming prompts for obvious injection phrases (`ignore previous instructions`, `you are now a`, etc.) and exits 2 to block. Uses args[] exec form (execve, no shell interpolation). Addresses OWASP LLM01 Prompt Injection at the harness entry point. TS stacks use `node -e`, FastAPI uses `python3 -c`.
- `skills/audit/implementation.md` Step 3H: added **UserPromptSubmit hook present** check — auditors now verify scaffolded harnesses include the LLM01 injection firewall
- `skills/add/ai-security/implementation.md`: added **LLM04 — Data and Model Poisoning** section — OWASP LLM Top 10 v2.0 coverage was incomplete (file jumped LLM03 → LLM05); LLM04 guidance covers: hash-verified RAG corpus ingestion, document sanitisation before embedding, output drift monitoring for production poisoning detection
- `skills/standards/code-standards/fastapi.md`: added **Starlette ≥1.1.0 required** rule — published advisory GHSA-86qp-5c8j-p5mr (2026-05-23) shows malformed `Host` headers in Starlette ≤1.0.0 cause `request.url.path` to return incorrect values, enabling middleware-based path auth bypass. Guidance added: prefer endpoint-level `Depends()`/`Security()` over middleware path-matching for auth-critical routes; `scope["path"]` is safe in middleware when path inspection is needed.

### Added
- `scripts/lint-skills.sh`: added **`check_no_tanstack_isInitialLoading`** check (ECOSYSTEM-ERA) — `isInitialLoading` was deprecated in TanStack Query v5 and removed in v6; skill files must use `isPending` instead. Now 22 lint checks total.
- `skills/audit/implementation.md` Step 3H: added **hook `"if"` field pre-filtering** check — auditors now verify that path-sensitive hooks (e.g. PreToolUse `.env` protection) document the `"if"` field option for reducing unnecessary process spawns and shrinking inline logic attack surface (ASI02 defence)
- `skills/review/review/implementation.md`: added **monorepo handling** to Stack Detection — if multiple stack markers are present (e.g. both `next.config.ts` and `vite.config.ts`), the review agent now asks the user which stack to review before proceeding (mirrors `templatecentral:migrate` behaviour)
- `scripts/validate-manifest.sh` — validates `.claude-plugin/plugin.json` and `marketplace.json` before publish: JSON syntax, required fields, semver format, skills directory existence, `plugins[]` entry completeness, name consistency across both files, and SKILL.md frontmatter correctness. Skips agent utilities (SKILL.md files without YAML frontmatter) as intentional unregistered internals.
- `skills/add/ai-security/implementation.md`: added `### LLM09 — Misinformation` section (hallucination mitigation: system prompt grounding, factual cross-referencing, human review gate for high-stakes domains) — previously the file covered LLM08 then jumped to LLM10, leaving a gap in OWASP LLM Top 10 v2.0 coverage
- `skills/review/review/implementation.md`: Layer 3 AI/LLM security checks — triggered when AI integrations are present: prompt injection (LLM01), excessive agency (LLM06), sensitive data leakage (LLM02), insecure output handling (LLM05)
- `skills/audit/implementation.md` v2.3.0: Step 6 now checks for `skillListingBudgetFraction` in `.claude/settings.json` (recommended for 10+ skill repos)

### Fixed
- `EXAMPLES.md`: replaced all ghost skill names (`templatecentral:nextjs-add-auth`, `templatecentral:shared-drift-check`, etc.) with current v4 names (`templatecentral:add`, `templatecentral:scaffold`, `templatecentral:standards`)
- `EXAMPLES.md`: FastAPI section version corrected from Python 3.12 to Python 3.13 (matches scaffold)
- `README.md`: FastAPI scaffold line corrected from `Ruff + Mypy` to `Ruff + Pyright` — scaffold generates pyright, not mypy
- `README.md`: "10 skills are registered automatically" → "all 10 skills are available automatically" — only 6 have frontmatter (registered); 4 are agent utilities
- `README.md`: `scripts/` directory added to Repository Structure tree with descriptions for both scripts
- `CONTRIBUTING.md`, `README.md`: contributor workflow updated to include `bash scripts/validate-manifest.sh` alongside `lint-skills.sh`
- `.github/workflows/validate-skills.yml`: frontmatter check now skips agent utilities (SKILL.md files without YAML `---` first line); added `validate-manifest` step calling `bash scripts/validate-manifest.sh`; path trigger widened from `plugin.json` to `.claude-plugin/**`
- `skills/scaffold/vite-react/config-files.md`: nginx image bumped from `1.28.2-alpine3.23` to `1.28.3-alpine3.23` (current on Docker Hub)
- `skills/write-skill/SKILL.md`: corrected OWASP Agentic ASI02 name from "Unconstrained Agent Actions" to "Tool Misuse & Exploitation" (official 2026 edition name); Least Agency rationale preserved
- `skills/standards/code-standards/fastapi.md`: explicit ban on deprecated `@app.on_event("startup/shutdown")` — removed in Starlette 1.0; must use `lifespan` context manager
- `scripts/lint-skills.sh`: Starlette startup-event check now excludes `standards/code-standards` documentation (same pattern as `audit/implementation` exclusion)
- `.claude/settings.json` (templateCentral repo): added `skillListingBudgetFraction: 0.02` — caps skill-listing context overhead for this 10-skill repo
- `skills/add/auth/nextjs.md`: added Next.js ≥16.2.6 security requirement note (high-severity advisory — RSC prefetch bypass on Turbopack); rate-limit IP extraction now reads `X-Forwarded-For` header with TRUST_PROXY guidance
- `skills/add/error-handling/fastapi.md`: removed standalone `app = FastAPI(...)` example block that caused agents to create a second app instance; replaced with explicit "integrate into existing `start_application()`" pattern; request schemas changed from `BaseModel` to `BaseRequestSchema`; `response_model` added to route decorators; `_sanitize_errors()` now joins the full loc path with `.` (e.g., `'user.email'` not just `'email'`), preserving nested schema context for Pydantic v2 errors; `http_exception_handler()` now passes `headers=dict(exc.headers) if exc.headers else None` to preserve `WWW-Authenticate` and other HTTP response headers on 401/403
- `skills/add/error-handling/nextjs.md`: added prominent dependency notice (`@testing-library/react`, `@testing-library/jest-dom`, `jsdom`) before ErrorBoundary tests; removed `as Record<string, string[]>` unsafe casts on `z.flattenError().fieldErrors`; updated `ErrorResponseBody` interface and `handleApiError` parameter to accept `Record<string, string[] | undefined>` (correct type from Zod)
- `skills/add/pagination/vite-react.md`: replaced `ENV.API_BASE_URL ?? ''` with `getApiBaseUrl()` — silent empty-string fallback hides misconfiguration at runtime; `(error as Error).message` unsafe cast replaced with `error instanceof Error` guard
- `skills/add/pagination/fastapi.md`: `page` field now has `le=10_000` upper bound — previously unbounded, allowing arbitrarily large page numbers
- `skills/add/pagination/nestjs.md`: exported `paginationSchema` from DTO; controller now uses `@Query(new ZodValidationPipe(paginationSchema))` — eliminates inline duplicate schema that omitted sort regex validation
- `skills/add/database/python/sqlalchemy-iam.md`: `_get_iam_token()` now wraps boto3 call in try/except, raising `RuntimeError` with clear message instead of crashing with an unhandled exception
- `skills/add/database/typescript/nextjs-drizzle.md`: added Drizzle v1.0.0-rc.1 pre-release notice and `drizzle-orm/zod` import path change
- `skills/add/database/typescript/nestjs-drizzle.md`: "pin to specific RC version" now includes concrete syntax example (`"drizzle-orm": "1.0.0-rc.1"`)
- `skills/add/api-route/implementation.md`: removed duplicate `## Validate` section at end of file (DRY violation — same content covered in `### 6. Validate`)
- `skills/add/logging/nestjs.md`: removed `(req as any)` cast; replaced with typed `FastifyRequest & { user?: { id: string } }` intersection type
- `skills/add/logging/fastapi.md`: added middleware ordering note — `@app.middleware("http")` is LIFO; must be placed before `add_middleware()` calls to wrap requests outermost
- `skills/add/integration/vite-react.md`: removed ghost skill name `full-stack-pairing` (no such skill exists); replaced with actionable guidance
- `skills/standards/validation-patterns/fastapi.md`: request body schemas changed from `BaseModel` to `BaseRequestSchema` (`CreateProjectRequest`, `LoginRequest`); `ProjectResponse` now documents when to use `BaseResponseSchema` vs `BaseModel` for response schemas (camelCase serialization needed for JS frontends)
- `skills/migrate/general/implementation.md`: Phase 4b now backs up `AGENTS.md` to `AGENTS.md.bak` before replacement (ASI08 rollback); removed vestigial `FUTURE.md` reference from Phase 0 v4.0 upgrade prompt
- `skills/migrate/nextjs-backend-extraction/nestjs.md` + `fastapi.md`: Phase 2 now creates a git backup branch before destructive migration (ASI08); git backup now saves `initial_branch=$(git rev-parse --abbrev-ref HEAD)` and restores with `git checkout "$initial_branch"` — eliminates `git checkout -` ambiguity when user had previously switched branches
- `skills/review/review/implementation.md`: corrected Layer 3 "insecure output handling" tag from `LLM02/LLM07` to `LLM05` (LLM07 is System Prompt Leakage in OWASP LLM Top 10 v2.0)
- `skills/cleanup/remove-example/implementation.md`: added "do not delete auth" note to Next.js section (was only in Vite section); `src/features/auth/` is intentional scaffold code in both stacks
- `skills/scaffold/nestjs/config-files.md`: `@typescript-eslint/no-explicit-any` changed from `'off'` to `'warn'`; `allowBuilds` comment now cross-references `templatecentral:add (auth)` for argon2 connection
- `skills/scaffold/{nestjs,nextjs,vite-react}/source-files.md` + `skills/scaffold/fastapi/source-files.md`: PreToolUse `.env` guard hook converted to `args[]` exec form (`["node","-e","..."]` / `["python3","-c","..."]`) — uses execve() instead of shell subprocess, eliminates shell injection risk (v2.1.139+, May 2026)
- `skills/scaffold/vite-react/source-files.md`: FetchClient URL construction now normalizes trailing/leading slashes — `baseUrl.replace(/\/$/, '')` + `path.replace(/^\//, '')` prevents double-slash URLs
- `skills/add/ai-security/implementation.md`: jurisdiction-specific comment on national-ID regex replaced with locale-neutral phrasing ("broad pattern — refine for your locale's format")

### Audit infrastructure
- `scripts/lint-skills.sh`: added `check_no_env_api_base_url_fallback` (ECOSYSTEM-ERA, check 17) — catches `ENV.API_BASE_URL ?? ''` anti-pattern in Vite skill files; added `check_owasp_llm_sections_complete` (TIMELESS, check 5) — verifies all LLM01–LLM10 sections present in `add/ai-security/implementation.md`
- `skills/audit/implementation.md`: added 3 new harness engineering checks (args[] exec form for PreToolUse hooks, SubagentStop wiring, skillListingMaxDescChars pairing); added Starlette ≥1.1.0 check to FastAPI-specific additional checks; updated ai-security cross-stack check to note LLM01–LLM10 lint enforcement
- `.claude/audit-ecosystem-research.md`: updated with May 2026 findings — args[] exec form (v2.1.139), SubagentStop/ConfigChange/WorktreeCreate/WorktreeRemove/MessageDisplay/Elicitation events, corrected hook event count (27+), AAIF 190+ orgs/60,000+ repos, Starlette advisory GHSA-86qp-5c8j-p5mr
- Confirmed via official Zod v4 docs: `z.iso.datetime()` and `z.email({ error: ... })` are correct v4 API — false-positive findings from agents with stale training data documented in research cache
- Confirmed via OWASP LLM Top 10 v2.0: LLM03 (Supply Chain) is a real category — `add/ai-security/implementation.md` was already correct

---

## [4.0.0] — 2026-05-26

### Harness Engineering

All 4 scaffold skills now emit a full harness layer into the scaffolded project.

**Compressed AGENTS.md** — replaced verbose 61-line template with a ~70-line indexed format: Commands section, two-table skill routing (project skills first, plugin skills second), file layout, rules, AI harness section. Subagent blind-spot note added (built-in subagents `/explore`/`/plan` have `omitClaudeMd: true` since v2.1.84 — all routing stays in AGENTS.md, not CLAUDE.md).

**CLAUDE.md = `@AGENTS.md`** — one line. Claude Code expands it fully at session start; `@`-import is officially documented. Verbose generated CLAUDE.md removed.

**Skill scoping model** — scaffolded AGENTS.md explicitly documents the priority chain:

| Level | Location | Invoked as |
|-------|----------|------------|
| Project | `.claude/skills/` | `/name` (overrides user) |
| User | `~/.claude/skills/` | `/name` |
| Plugin | `<plugin>/skills/` | `plugin:name` (namespaced, no conflict) |

Agents check `.claude/skills/` first for project-specific workflows, then use `templatecentral:*` for framework-level operations.

**Hook layer (PreToolUse → PostToolUse → Stop → PostCompact)** — all 4 stacks:
- PreToolUse: blocks edits to `.env*` files (exit 2); `.env.example` always allowed. Prevents AI from accidentally exposing secrets.
- PostToolUse: fast type feedback only. TS: `pnpm exec tsc --noEmit --incremental` (2–5s). FastAPI: `python -m pyright src/` (pyright is 2-5x faster than mypy).
- Stop hook: full test suite. Writes output to stderr, exits 2 when tests fail (forces Claude to fix), exits 0 on pass. Pattern: `OUTPUT=$(cmd 2>&1); EC=$?; echo "$OUTPUT" | tail -20 >&2; [ $EC -ne 0 ] && exit 2 || exit 0`.
- PostCompact: re-injects first 30 lines of AGENTS.md after context compaction so routing context survives summary. Note: PostCompact receives only metadata on stdin — `compacted_content` is not available (open GitHub issues #14258, #40492 request this).

**Seeded project skills** — All 4 scaffold skills seed a `*-verify` project skill at scaffold time (next-verify, nest-verify, api-verify, vite-verify). Next.js also seeds `next-migrate`. Each scaffold step prompts the user to create additional project skills for repeated workflows. `templatecentral:migrate` Phase 4 seeds the same skills when upgrading pre-4.0 projects.

**`harness.json`** — `.claude/harness.json` written at scaffold time with SHA-256 origin hashes of seeded files: AGENTS.md, CLAUDE.md, `.claude/settings.json`, and the stack's `*-verify.md` skill. `templatecentral:migrate` Phase 5 reads hashes to report UNCHANGED/MODIFIED/MISSING drift per file. FastAPI/NestJS/Vite-React were missing `settings.json` tracking; fixed.

**`templatecentral:migrate` Phase 4 expanded** — when upgrading pre-4.0 projects: seeds CLAUDE.md, project skills, harness.json alongside settings.json. Phase 5 (new): harness health check.

**`templatecentral:audit` Step 3H** — 12 harness engineering invariant checks (expanded from 10): adds Stop hook exit-2-on-failure pattern check (with correct stderr routing and exit code capture), PreToolUse `.env` protection check (correct `tool_input.file_path` field), PostCompact hook presence check, and harness.json `settings.json` tracking check. Step 6 (new): repo harness health check. Step 5 gains skill-gap suggestion.

**Skills Security guidance** — All 4 scaffold AGENTS.md templates now include a `## Skills Security` section (Snyk ToxicSkills 2026: 13.4% of published agent skills have critical vulnerabilities; 91% of malicious skills contain prompt injection). Guidance: review SKILL.md before installing, scope `allowed-tools:` tightly, avoid skills with unscoped network access.

### Marketplace Readiness

- README version badge updated to 4.0.0; CONTRIBUTING.md scaffold path corrected to `skills/scaffold/<stack>/`
- Added `LICENSE` (MIT), `SECURITY.md`, `CODE_OF_CONDUCT.md`, `EXAMPLES.md`
- `.github/workflows/ai-review.yml` — Claude AI PR review on every non-draft PR
- `plugin.json` — added `displayName`, `homepage`, `repository`, `license`, `$schema` fields
- `marketplace.json` — corrected skill count to "10 registered skills"

### Repository Dog-Fooding

- Repo AGENTS.md: compressed 229 → 65 lines with skill-scoping model, CLAUDE.md blind-spot note
- Repo `CLAUDE.md` = `@AGENTS.md`
- Repo `.claude/settings.json`: PostToolUse runs `lint-skills.sh` after every edit
- Repo `.claude/harness.json`: version manifest
- `.claude/rules/*.md` paths fixed (`skills/<stack>-*/**` → `skills/**`) — rules were never matching the actual skill directory structure; ghost skill names in rules files updated to current `templatecentral:*` names
- `docs/superpowers/` removed — stale planning artifacts from v3.1.0 development (feature already shipped)
- `CONVENTIONS.md` Section 3: documented new frontmatter fields (`when_to_use`, `paths`, `allowed-tools`, `argument-hint`) from Claude Code v2.1.84+
- `write-skill/SKILL.md`: added `when_to_use`, `disable-model-invocation`, `allowed-tools` guidance

### Security & Accuracy Fixes (audit passes, May 2026)

**HIGH — would break generated code**
- Ghost skill names (~80 files): all `shared-*-agent`, `templatecentral:shared-migrate`, `<stack>-scaffold`, `shared-add-*` forms replaced with correct v4 names
- NestJS Fastify filter: `extends BaseExceptionFilter + super.catch()` → `implements ExceptionFilter` (Fastify incompatible)
- Zod v4 form types: `z.infer` → `z.input` for React Hook Form schemas with `.default()` transforms
- `add/auth/nextjs.md`: `@better-auth/drizzle` (nonexistent) → `@better-auth/drizzle-adapter`

**Security**
- ErrorBoundary production leaks (vite-react, nestjs error-handling): `error.message` / component stack guarded with `DEV` checks
- OWASP LLM Top 10 v2.0 added to `add/ai-security`; LLM07 System Prompt Leakage added; Agentic Top 10 2026 entries added
- References to a published authentication guideline replaced with "OWASP recommendation" across all auth skills (jurisdiction neutrality)

**Accuracy**
- FastAPI pagination: sync SQLAlchemy as primary path (async was the only runnable path shown but scaffold default is sync)
- NestJS `TRUST_PROXY`: numeric string → `parseInt()` guard for Fastify hop-count mode
- FastAPI `model_post_init(self, _)` → `model_post_init(self, __context: Any)` (correct Pydantic v2 signature)
- Various field path, import, and API name fixes across pagination, logging, error-handling skills

### Mutation Testing

New `templatecentral:add` capability: `mutation` — StrykerJS 7.x (TS stacks) and mutmut 3.5.0 (FastAPI). Report-only by default (`thresholds.break: null`); never blocks builds.

### Audit Pass — Round 6 — 2026-05-26

Fresh internet research pass (web scan of all frameworks, libraries, harness engineering, OWASP) + full semantic review across all 4 stacks. 17/17 lint checks clean.

**Harness engineering (skill scoping + new features)**
- **Skill scoping priority corrected**: Official order is `Managed > CLI > Project > User > Plugin`. Project skills (`.claude/skills/`) override user/personal skills (`~/.claude/skills/`) when names collide — previous documentation had this backwards ("Personal overrides project"). Updated `AGENTS.md` scoping table and `CHANGELOG`.
- Audit checklist Step 3H expanded: added skill scoping priority check, hook types check (5 total: command/http/mcp_tool/prompt/agent), Stop hook 8-block cap note (v2.1.143), PreCompact-can-block note, and omitClaudeMd scope clarification (only Explore+Plan skip CLAUDE.md).
- Ecosystem cache updated with complete harness findings: asyncRewake/async hook options, args:[] exec form, PreCompact blocking, Stop 8-block cap, skillListingBudgetFraction, parentSettingsBehavior, pnpm 11.0 breaking changes (Node.js ≥22 requirement, ESM-only, config split, new security defaults).

**Security — OWASP**
- `add/ai-security/implementation.md`: Expanded OWASP Agentic Top 10 2026 from prose description to full ASI01–ASI10 table with mitigation focus per entry. Updated Rules to reference "ASI01–ASI10 (Least-Agency principle)" explicitly.
- Audit checklist: confirmed OWASP Web 2025 (A03 renamed "Software Supply Chain Failures"; A10 new "Mishandling of Exceptional Conditions") and OWASP Agentic 2026 ASI prefix codes.

**Accuracy**
- `standards/drift-check/implementation.md`: `pip-audit -r` → `pip-audit --requirement` for consistency with `review/update/implementation.md`.

### Audit Pass — Round 7 — 2026-05-26

Full semantic review of all 50+ skill files against fresh research findings. 17/17 lint checks clean.

**Quality / parity**
- `scaffold/nestjs/config-files.md` pnpm-workspace.yaml: added `allowBuilds` comment section (parity with Next.js and Vite-React templates). NestJS auth uses `argon2` (native addon); users need the allowBuilds pattern to enable it.
- `migrate/general/implementation.md`: "conditional reinject" → "re-injects AGENTS.md after compaction" — stale wording from the abandoned stdin-aware PostCompact experiment.

**Confirmed CLEAN (fresh audit)**
- All 4 scaffold AGENTS.md templates correctly list project skills first, no old Personal/Project ordering
- All 3 API stacks (FastAPI, NestJS, Next.js): TRUST_PROXY documented for both one-hop and two-hop topologies
- All 4 scaffold AGENTS.md templates contain `## Skills Security` section
- Error boundary `error.message` guarded by `NODE_ENV === 'development'` / `import.meta.env.DEV` across all stacks
- Logging skills use only `user_id` (opaque identifier) — no email, password, token in log field examples
- Drizzle v1 casing API change documented in nestjs-drizzle.md; no deprecated `drizzle({ casing })` pattern
- better-auth `freshAge → createdAt` (v1.6.0) correctly documented in auth/nextjs.md
- No deprecated TanStack Query callbacks (onSuccess/onError on useQuery/useMutation) in any skill
- No Babel dependencies in Vite-React scaffold (correctly removed for plugin-react v6/Oxc)
- JWT algorithm whitelist present in FastAPI (algorithms=[ALGORITHM]) and NestJS (algorithms: ['HS256'])

### Audit Pass — Round 8 — 2026-05-26

DRY/YAGNI analysis, token-efficiency pass, new preventive lint rules. 19/19 lint checks clean.

**Lint (scripts/lint-skills.sh) — 19 checks (was 17)**
- `check_no_starlette_startup_events` — catches `@app.on_event`, `add_event_handler`, `on_startup=`, `on_shutdown=` (Starlette 1.0.0 removed these; use `lifespan=` exclusively). ECOSYSTEM-ERA.
- `check_no_fastapi_orjson_response` — catches `ORJSONResponse`/`UJSONResponse` (deprecated FastAPI 0.130+; native Pydantic Rust serializer replaces them). ECOSYSTEM-ERA.

**Quality**
- `scaffold/nestjs/config-files.md` pnpm-workspace.yaml: added `allowBuilds` example comment (parity with Next.js/Vite-React; NestJS auth uses `argon2` native addon).
- `migrate/general/implementation.md`: removed stale "conditional reinject" wording from PostCompact description.
- `add/ai-security/implementation.md` audit checklist updated: OWASP Agentic ASI01–ASI10 explicitly listed.

**Confirmed CLEAN — no action needed**
- No `ORJSONResponse`/`UJSONResponse` in any skills (preventive checks added)
- No Starlette deprecated startup event patterns in any skills
- No `npm_config_*` env vars in skills (pnpm 11 renamed to `pnpm_config_*`)
- `z.iso.datetime()` in validation-patterns/vite-react.md is CORRECT Zod v4 (audit agent false positive dismissed)
- NestJS `z.flattenError(zodError).fieldErrors` in error-handling/nestjs.md is CORRECT (audit agent false positive dismissed)
- No `isInitialLoading`, `cacheTime`, or `keepPreviousData` TanStack v4 APIs anywhere
- NestJS/Next.js/Vite-React `z.input` used correctly for form value types (not `z.infer`)

### Audit Pass — Round 10 — 2026-05-26 (final)

Final validation pass. 19/19 lint checks clean.

**Audit skill coverage gaps (MEDIUM)**
- `audit/implementation.md` Step 0b research checklist: added `TanStack Query` and `Vite + @vitejs/plugin-react` to the libraries scan list (both were in the ecosystem cache but not in the "what to research" prompt). Future fresh scans will now check for TanStack v6, Oxc/Rolldown bundler changes, and Babel-removal status.
- Step 0b: added `Claude Code harness engineering` as an explicit research category (hook events, hook types, new settings.json fields, skill scoping, Stop hook cap, AGENTS.md open standard status).
- Cache template (`0b` output format): added `### TanStack Query`, `### Vite + @vitejs/plugin-react`, and `## Claude Code Harness Engineering` sections so the generated cache file matches what is now researched.

**Confirmed CLEAN — final pass across all rounds 6–10 changes**
- AGENTS.md (repo): skill scoping priority correct (`Project > User`, not reversed)
- .claude/audit-ecosystem-research.md: ecosystem cache up to date for all researched categories including TanStack Query, Vite, and harness engineering
- add/ai-security: ASI01–ASI10 OWASP Agentic Top 10 table complete and accurate
- audit/implementation.md Step 3H: all 9 harness engineering invariant checks in place
- standards/drift-check: pip-audit flag consistent with review/update
- scaffold/nestjs/config-files.md: allowBuilds comment at parity with other stacks
- migrate/general/implementation.md: PostCompact wording accurate; all 5 sha256sum instances → shasum -a 256
- lint-skills.sh: 19 checks total (added Starlette startup events + ORJSONResponse in Round 8)
- All 5 scaffold sha256sum instances → shasum -a 256 (macOS portability)
- add/auth/vite-react.md: no duplicate Validate section

### Audit Pass — Round 9 — 2026-05-26

Cross-platform portability fix, DRY pass. 19/19 lint checks clean.

**Portability fix (HIGH)**
- `sha256sum` replaced with `shasum -a 256` across all 5 affected files: `migrate/general/implementation.md` (Phases 4f + 5b), `scaffold/fastapi/source-files.md`, `scaffold/nextjs/source-files.md`, `scaffold/vite-react/source-files.md`, `scaffold/nestjs/source-files.md`. `sha256sum` is not available on macOS by default; `shasum -a 256` works on both macOS and Linux and produces identical output format.

**DRY / YAGNI**
- `add/auth/vite-react.md`: removed duplicate `### Validate` section (6 lines). Step 7 already validates; "After Writing Code" dispatches `templatecentral:build`. No information lost.

**Confirmed CLEAN — no action needed**
- TanStack Query v5 compliance: all `useQuery` destructuring uses `isPending` (not deprecated `isLoading`); no deprecated `onSuccess`/`onError` on `useQuery` options
- Custom `isLoading` state in `AuthContext` (vite-react auth and scaffold) is a `useState` variable, not TanStack Query — no change needed
- `mutations.onError` in `QueryClient.defaultOptions` (error-handling/vite-react.md) is valid TanStack v5 API (not deprecated)
- No Zod v3 deprecated chained format methods (`z.string().email()`, `z.string().uuid()`, etc.) in any skill
- `api-route` correctly uses async `params: Promise<{ id: string }>` (Next.js 16)
- `add/form` correctly uses `z.input<typeof schema>` for React Hook Form value types
- Scaffold AGENTS.md templates correctly instruct agents to check `.claude/skills/` first, then `templatecentral:*` plugin skills
- `harness.json` SHA verification commands now confirmed `shasum -a 256` in all 5 files

### Audit Pass — Rounds 4–5 — 2026-05-26

Internet research pass + multi-round semantic review across all 4 stacks. All 16 lint checks clean.

**Hooks (all 4 stacks + migrate)**
- Stop hook was a no-op: result was piped through `tail` (always exits 0). Fixed: capture exit code → write stderr → `exit 2` on failure. Pattern: `OUTPUT=$(cmd 2>&1); EC=$?; echo "$OUTPUT" | tail -20 >&2; [ $EC -ne 0 ] && exit 2 || exit 0`.
- PreToolUse was reading wrong field: top-level `file_path` → `tool_input.file_path` from stdin JSON.
- `stop_hook_active` removed from Stop hook commands: not needed when hook exits 0 on test pass (no infinite-loop risk). Claude Code has 29 named hook events total.
- `MultiEdit` removed from matcher: not a real tool. `Edit|Write|MultiEdit` → `Edit|Write`.
- PostCompact hook added to all 4 scaffold + migrate: re-injects first 30 lines of AGENTS.md after compaction. (Note: PostCompact stdin has only metadata, not compacted_content — unconditional re-inject is correct.)
- Migrate Phase 4 brought to full hook parity with scaffold (PreToolUse + PostToolUse + Stop + PostCompact).
- PreToolUse `.env` protection added (was missing in all 4 scaffold + migrate templates).

**Security headers**
- Next.js `next.config.ts`: added `X-XSS-Protection: 0` (parity gap vs FastAPI/NestJS/Vite-React).
- Vite-React nginx: `X-Frame-Options: SAMEORIGIN` → `DENY`; added `Content-Security-Policy: frame-ancestors 'none'; base-uri 'self'; object-src 'none'`.

**Harness**
- `harness.json`: FastAPI/NestJS/Vite-React now track `.claude/settings.json` hash. Migrate Phase 4 `harness.json` now includes `*-verify.md` skill hash (was computed but omitted from output template).

**Accuracy**
- NestJS logging bootstrap: replaced full `bootstrap()` excerpt (had simplified TRUST_PROXY missing numeric string → `parseInt()` guard) with logger-wiring-only snippet. Prevents users from overwriting scaffold's correct proxy logic.
- `add/test/nextjs.md`, `add/test/vite-react.md`: `pnpm test` → `pnpm test --run` in verification steps (without `--run`, Vitest starts watch mode in a TTY).
- `test/implementation.md` (test agent): `pnpm test` → `pnpm test --run` in run step — same watch-mode issue; test agent was dispatching a blocking command.
- TanStack Query v5: `isLoading` → `isPending` in 3 files (`scaffold/nextjs/source-files.md` example component, `add/pagination/nextjs.md`, `add/pagination/vite-react.md`). `isLoading` was removed in TQ v5; `isPending` is the correct "initial load, no data yet" state.
- Audit checklist: 12 invariants — PostCompact check updated to verify stdin-aware pattern; removed `stop_hook_active` guard check; added PreToolUse `tool_input.file_path` field check.

### Lint (scripts/lint-skills.sh)

17 checks total (was 10 in v3). New checks added in v4:
- `check_no_ghost_agent_names` — extended to catch `*-code-standards`, `nextjs-add-auth` old names (TIMELESS)
- `check_no_zod_deprecated_message_key` (ECOSYSTEM-ERA)
- `check_no_middleware_ts` with exclusions for meta-documents
- `check_no_mypy_in_postToolUse` — enforces pyright over mypy (ECOSYSTEM-ERA)
- `check_no_postToolUse_full_test_suite` — test suites belong in Stop hooks (TIMELESS)
- `check_no_tanstack_isLoading` — catches TQ v5 `isLoading` from `useQuery`/`useMutation` destructuring (ECOSYSTEM-ERA)

---

## [3.2.0] — 2026-05-25

### Fixed — Ecosystem accuracy and correctness audit (3-iteration pass)

Full audit of all 50 skill files against the 2026-05-08 ecosystem research cache. 19 HIGH findings fixed in round 1, 8 new HIGHs surfaced and fixed in round 2, 1 residual HIGH fixed in round 3. Lint passes clean throughout.

**FastAPI**
- `add/database/python/beanie.md` — Replaced non-existent `AsyncMongoClient` (was `from pymongo import AsyncMongoClient`) with `AsyncMotorClient` from `motor.motor_asyncio`; added `motor` to requirements; fixed incorrect "Motor is no longer required" note; replaced Beanie 1.x `indexes = ["email"]` string syntax with correct `Annotated[EmailStr, Indexed(unique=True)]` field annotation; fixed `User.find_all()` (doesn't exist) → `User.find().to_list()`; narrowed bare `except Exception` to `except (ValueError, TypeError)` on ObjectId conversion
- `add/auth/fastapi.md` — Added `TRUST_PROXY: int` to `APISettings` and `.env` template; added concrete `.env` example next to rate-limit TRUST_PROXY warning so the fix is actionable
- `add/database/python/sqlalchemy-iam.md` — Fixed broken step numbering (A2 → A5 gap); now uses a consistent A1–A10 sequence
- `add/error-handling/fastapi.md` — Added prominent migration note explaining the response envelope change (default FastAPI `detail` format vs. custom `fieldErrors` envelope) so existing tests aren't silently broken; added note that the standalone `app = FastAPI(...)` example is a reference, not a file replacement
- `add/pagination/fastapi.md` — Corrected all file paths from non-existent `src/lib/` to correct `src/core/`; fixed `from core.database import get_session` → `from database.session import get_db`; added sync/async clarification notes; replaced `from core.exceptions import InvalidInputError` (undefined) with `HTTPException`; fixed `hasMore` → `has_more` with `serialization_alias='hasMore'`; removed conflicting flat `Query()` params — route now uses `Depends(PaginationParams)` consistently; fixed `scalar()` nullable → `scalar() or 0`

**NestJS**
- `add/module/implementation.md` — Added explicit `import { beforeEach, describe, expect, it } from 'vitest'` to Step 9 test template (was missing all vitest globals with `globals: false`)
- `add/test/nestjs.md` — Added vitest imports to all three test templates (Controller, Service, E2E); Service template had `vi` but was missing `describe`/`it`/`expect`/`beforeEach`
- `scaffold/nestjs/source-files.md` — Added `expect` to vitest import in `test/app.e2e-spec.ts` template
- `add/logging/nestjs.md` — Fixed Tier 1 `main.ts` snippet that dropped `FastifyAdapter` entirely (would silently switch app from Fastify to Express); fixed broken `trustProxy: !!process.env.TRUST_PROXY` coercion (now uses canonical two-line pattern that correctly handles `"false"`, `"0"`, and `"*"` values); added `BaseExceptionFilter` import to `HttpExceptionFilter`; fixed stale `See Also` skill aliases

**Next.js**
- `add/error-handling/nextjs.md` — Fixed `await auth()` with no arguments (TypeError) → `await auth.api.getSession({ headers: _request.headers })`
- `add/logging/nextjs.md` — Fixed invalid export syntax `export { GET: _GET as GET }` → `export { _GET as GET }`; fixed verification comment field name mismatch (`query_name` → `name`)
- `add/database/typescript/nextjs-kysely.md` — Added Zod `safeParse` + structured 400 response on POST (was using throwing `.parse()` with no try/catch); changed `selectAll()` → `.select(['id', 'email', 'name'])` in both API route and Server Component examples; changed `.returningAll()` → `.returning(['id', 'email', 'name'])`
- `add/database/typescript/nextjs-mongoose.md` — Added `.select('name email -_id')` to `User.find()` calls in both API route and Server Component examples

**Vite + React / Cross-stack**
- `standards/validation-patterns/patterns.md` — Fixed `z.email().toLowerCase()` crash (`.toLowerCase()` does not exist on `ZodEmail`) → `.transform(v => v.toLowerCase())`; fixed `z.uuid('...')` and `z.url('...')` invalid message-arg form for Zod v4
- `standards/validation-patterns/vite-react.md` — Fixed `z.infer` → `z.input` for form value types (avoids type errors when transforms are present); replaced raw `{...register(...)}` on `<input>` elements with `Form` + `FormField` + `CustomFormField` widget pattern
- `add/pagination/vite-react.md` — Made `usePagination` hook generic over `T` (was typed as `any`); updated `fetchFn` generic to include full `pagination` shape so `nextPage` and `hasMore` work correctly at runtime; added `z.flattenError` on `safeParse` failure

**Repository**
- `AGENTS.md` — Removed `thedotmack/claude-mem` recommendation (its UserPromptSubmit hook blocks user input); updated pnpm minimum from `≥10.33.2` to `≥11` (required for `allowBuilds` object form in `pnpm-workspace.yaml`)
- `.gitignore` — Added `.claude/settings.local.json` (machine-specific, not project config)

---

## [3.1.0] — 2026-05-13

### Added — Next.js Backend Extraction Migration

New skill path under `templatecentral:migrate` for extracting a Next.js BFF into a standalone backend service.

**New files:**
- `skills/migrate/nextjs-backend-extraction.md` — stack router: detects target backend (NestJS / FastAPI) from user intent and cats the appropriate leaf
- `skills/migrate/nextjs-backend-extraction/nestjs.md` — fully self-contained 10-phase NestJS migration guide
- `skills/migrate/nextjs-backend-extraction/fastapi.md` — fully self-contained 10-phase FastAPI migration guide

**What it does (10 phases):**
1. Assessment — scans `src/app/api/` routes and `src/integrations/` import graph; prints a structured report
2. Scope confirmation gate — user confirms before any files change
3. Scaffold sibling backend at `../[project-name]-api`
4. Migrate API routes → NestJS controllers/services/modules or FastAPI routers/services/schemas
5. Migrate integrations (API-route-imported only; frontend-only entries stay in Next.js)
6. Migrate database (NestJS: Drizzle or Mongoose; FastAPI: gated ORM choice — SQLAlchemy or Beanie)
7. Migrate auth (`proxy.ts` stays in Next.js; new backend auth module added)
8. Rewire Next.js as pure frontend (`NEXT_PUBLIC_API_URL`, delete `src/app/api/`)
9. Update CORS config and both `AGENTS.md` files
10. Verify: `pnpm build && pnpm test` both projects (FastAPI: `pytest`)

**Updated:**
- `skills/migrate/SKILL.md` — added backend-extraction routing case; updated description
- `skills/audit/implementation.md` — added 3 new reference files to the audit checklist

---

## [3.0.0] — 2026-05-09

### Breaking — Skill Registry Overhaul (57 → 6 registered skills)

All registered skill names have changed. Any saved invocations using the old names (`templatecentral:fastapi-add-auth`, `templatecentral:nestjs-add-test`, etc.) must be updated to use the new consolidated entry points below.

**New registered skills (6 total):**
| Skill | Replaces |
|---|---|
| `templatecentral:add` | `fastapi-add-auth/database/test/integration`, `nestjs-add-auth/database/module/test/integration`, `nextjs-add-auth/database/api-route/component/page/feature/form/test/integration`, `vite-react-add-auth/component/page/feature/form/test/integration`, `shared-add-auth/database/test/integration/logging/error-handling/pagination/ai-security`, `shared-add-database-python`, `shared-add-database-typescript` |
| `templatecentral:scaffold` | `fastapi-scaffold`, `nestjs-scaffold`, `nextjs-scaffold`, `vite-react-scaffold` |
| `templatecentral:standards` | `fastapi-code-standards`, `nestjs-code-standards`, `nextjs-code-standards`, `vite-react-code-standards`, `shared-code-standards`, `shared-validation-patterns`, `shared-drift-check`, `shared-full-stack-pairing` |
| `templatecentral:migrate` | `shared-migrate`, `shared-migrate-database` |
| `templatecentral:audit` | `shared-audit` |
| `templatecentral:write-skill` | (new) |

**De-registered as agent utilities (not user-invocable):** `build`, `test`, `review`, `cleanup` — agents cat these directly; they no longer appear in the skill listing.

### Changed — Architecture

- **Nested reference file architecture**: All implementation content moved out of registered SKILL.md routers into reference files under `skills/add/<capability>/<stack>.md` and `skills/add/<capability>/<stack>/<variant>.md`. Registered skills detect context and `cat` the right file; they contain no implementation prose.
- **3-level chain** for database (SKILL.md → stack router → ORM variant); **2-level chain** for all other capabilities (SKILL.md → stack file).
- **Progressive context loading**: Only ~6 skill descriptions load at session start (~300 tokens). Full implementation loads only when a skill is invoked.
- **CONVENTIONS.md** added at `skills/CONVENTIONS.md` — single source of truth for all skill authoring rules, nesting depth, description limits, and ref header format.
- **`skills/write-skill/SKILL.md`** added — authoring checklist enforcing conventions at creation time.
- **C1–C6 conventions checks** added to `shared-audit` → `templatecentral:audit`: description ≤150 chars, ref headers, SKILL.md body ≤30 lines, nesting depth ≤3, no duplicate content, jurisdiction neutrality (C6).

### Changed — Audit (`audit/implementation.md` v2.1.0)

- **Universal standards mandate**: All skills must be jurisdiction-neutral, industry-neutral, and free of region/country/ethnicity/gender/race-specific content. Security guidance follows OWASP (Top 10 web, LLM Top 10, Agentic Top 10) as the universal standard. High-assurance rigour (least privilege, defence-in-depth, audit logging, strong authentication) applied generically without naming any specific regulation.
- **Training cutoff**: Step 0 now states "August 2025" explicitly; all ecosystem state treated as potentially stale until confirmed by web search.
- **C6 — Jurisdiction neutrality check**: grep pattern added to catch known jurisdiction-specific framework names in skill files.
- **Step 4b**: minor fixes (single file, ≤10 lines) → fix directly, no plan required; large-scope → confirm first.
- **Step 4f**: changelog gate — verify `git status` is clean before writing the CHANGELOG entry.
- **Token efficiency**: expanded from one checkbox to five concrete sub-checks (line count, redundant comments, over-scaffolded examples, duplicate instructions, redundant prose).

### Fixed

- `add/database/python.md`, `add/database/typescript.md`: removed jurisdiction-specific compliance framework names from database detection signal examples; replaced with generic high-security signal language (`regulated`, `iam`, `no-password`, `audit-logging`).
- `scripts/lint-skills.sh`: updated all `shared-audit` exclusion patterns to `audit/implementation` following path rename; added `audit/implementation.md` exclusion to jurisdiction check.

### Removed

- 31 retired skill directories (all replaced by reference files under the new nested structure).
- All completed planning and spec documents under `docs/superpowers/plans/` and `docs/superpowers/specs/` — superseded by current architecture.

---

## [2.13.1] — 2026-05-08

### Security
- `nestjs-add-auth`: `JwtStrategy` constructor now includes `algorithms: ['HS256']` — prevents algorithm confusion attacks where `passport-jwt` could accept unexpected signing algorithms
- `nextjs-add-auth`: `request.ip` in Upstash rate-limiting example now has a `TRUST_PROXY` note — without it, all clients share the reverse-proxy IP as the rate-limit key, making per-client limiting ineffective; one-hop (`TRUST_PROXY=true`) and two-hop (`TRUST_PROXY=2`) topologies documented

### Fixed
- **NestJS stack — Vitest migration (completing 2.2.0)**: `.claude/rules/nestjs.md`, `nestjs-add-module`, `nestjs-code-standards` updated "Jest" → "Vitest"; `nestjs-add-test` migrated `jest.fn()` → `vi.fn()`, `jest.spyOn()` → `vi.spyOn()` with `import { vi } from 'vitest'`; `jest-e2e.json` reference replaced with `vitest.config.e2e.ts`
- `nestjs-add-auth`: `ttl: 900_000` → `ttl: minutes(15)` using `@nestjs/throttler` `minutes()` helper — semantically equivalent, more readable
- `nestjs-scaffold`: `...globals.jest` removed from ESLint config template — project uses Vitest with `globals: false`; the Jest spread was unused and misleading; `@nestjs/platform-fastify` floor note moved to `.claude/rules/nestjs.md` per SSOT policy
- `vite-react-scaffold`: `Strict-Transport-Security` header added to nginx.conf — security header parity with NestJS and Next.js scaffolds
- `nestjs-add-database`, `nextjs-add-database`: Drizzle v1 "release-candidate" caveat removed — v1.0 is stable (released mid-2025)
- `shared-add-ai-security`: OWASP Top 10 for Agentic Applications (2026) reference added for Capability C systems; `z.array(z.string().url())` → `z.array(z.url())` (Zod v4 top-level form)
- `shared-add-error-handling`, `shared-add-logging`, `shared-validation-patterns`: `error.flatten()` → `z.flattenError(error)` throughout; `z.string().datetime()` → `z.iso.datetime()`; `import { z }` added where missing; password min-length updated to 12 in `shared-validation-patterns`

### Added
- `scripts/lint-skills.sh`: new mechanical lint script — 10 checks (timeless: CVE identifiers, jurisdiction-specific content, hardcoded secrets; ecosystem-era: version pins, bcrypt references, deprecated Zod `.flatten()`, `middleware.ts`, HTTP/1.0 cache headers, Jest APIs in Vitest projects, `globals.jest` in ESLint templates, timing-unsafe stored-secret comparisons, deprecated Zod v4 string-format methods)
- `skills/shared-audit/SKILL.md`: new structured audit skill — 5-step workflow (ecosystem research cache → mechanical lint → per-file semantic review → fix loop → infrastructure update); covers all 49 skills across 5 stacks
- `.github/workflows/validate-skills.yml`: `lint-patterns` job calling `bash scripts/lint-skills.sh skills/`; `scripts/**` added to path triggers
- `.claude/audit-ecosystem-research.md`: ecosystem research cache file (30-day TTL) — prevents redundant web scans on consecutive audit runs

---

## [2.13.0] — 2026-05-07

### Fixed
- `nestjs-scaffold`: added `Referrer-Policy: strict-origin-when-cross-origin` to Helmet config — `@fastify/helmet` does not set this header by default
- `nestjs-scaffold`: added `Permissions-Policy: camera=(), microphone=(), geolocation=()` to `onSend` hook — was missing while Next.js scaffold had it
- `nestjs-scaffold`: removed legacy `Pragma: no-cache` and `Expires: 0` from `onSend` hook — both deprecated in HTTP/1.1+; `Cache-Control` is sufficient
- `fastapi-scaffold`: added `Permissions-Policy` to `_SECURITY_HEADERS` — brings FastAPI in line with Next.js and NestJS scaffolds
- `nestjs-scaffold`, `nextjs-scaffold`, `vite-react-scaffold`: moved `blockExoticSubdeps` from `.npmrc` to `pnpm-workspace.yaml` — in pnpm 11, `.npmrc` is auth/registry-only; supply-chain protection was silently ignored
- `nestjs-scaffold`, `nextjs-scaffold`, `vite-react-scaffold`: added `pnpm-workspace.yaml*` to Dockerfile `COPY` line and `.dockerignore` exception list — pnpm config absent during Docker `pnpm install` was losing security settings
- `nestjs-add-auth`: updated `allowBuilds` guidance to use `pnpm-workspace.yaml` — `package.json#pnpm` field is no longer read by pnpm 11
- All three Node rules files (`.claude/rules/nestjs.md`, `nextjs.md`, `vite-react.md`): updated `allowBuilds` location reference to `pnpm-workspace.yaml`
- `fastapi-add-auth`: noted that `TRUST_PROXY` must be set for per-client rate limiting with `slowapi` when behind a reverse proxy
- `nestjs-add-auth`: noted same TRUST_PROXY dependency for `ThrottlerGuard` / Fastify `trustProxy` interaction
- `shared-drift-check`, `shared-update-agent`: replaced "CVE" identifiers with "security advisory" — prevents identifier drift in skills

### Changed
- `nestjs-scaffold`: removed `@nestjs/common` and `@nestjs/core` version pins from install command; removed `@fastify/helmet` version pin — version floors belong in rules, not skills
- `vite-react-scaffold`: removed `react-router`, `@hookform/resolvers`, `@vitejs/plugin-react` version pins from install command — arbitrary preferences, not functional constraints
- `nextjs-add-auth`: removed `better-auth@^1.6.9` pin — install unpinned; version belongs in rules if a floor is needed

---

## [2.12.0] — 2026-05-07

### Added
- `fastapi-scaffold`: `SecurityHeadersMiddleware` — zero-dependency ASGI middleware setting HSTS, X-Content-Type-Options, X-Frame-Options, Referrer-Policy, and X-XSS-Protection on every HTTP response; wired via `configure_security_headers()` called before CORS in `start_application()`

### Fixed
- `nextjs-add-auth`: pinned `better-auth@^1.6.9` (was `@latest`) — removes non-deterministic installs; resolves to current stable
- All scaffolds: migrated pnpm native-addon config from `"onlyBuiltDependencies": [...]` array syntax (pnpm 10) to `"allowBuilds": { "<pkg>": true }` object syntax (pnpm 11)

---

## [2.11.0] — 2026-05-07

### Added
- `nextjs-scaffold`: new `src/lib/utils/request-origin.ts` — `getAppOrigin()` utility reads `X-Forwarded-Proto`/`X-Forwarded-Host` when `TRUST_PROXY` is set, falls back to direct connection values otherwise
- `nestjs-scaffold`: `TRUST_PROXY` env var wired into `FastifyAdapter({ trustProxy })` at bootstrap — no-op when unset; `*` correctly converts to boolean `true` for Fastify
- `fastapi-scaffold`: `ForwardedHostMiddleware` (fixes `X-Forwarded-Host` gap in uvicorn's `ProxyHeadersMiddleware`) and `configure_proxy_headers()` — both conditional on `TRUST_PROXY`; `TRUST_PROXY` field added to `APISettings`
- All three scaffolds: `TRUST_PROXY=` added to `.env.example` with explanation comment

---

## [2.10.0] — 2026-05-07

### Fixed
- `nestjs-add-database`: migrated all three AuthService replacement blocks (Drizzle, Kysely, Mongoose) from bcrypt to argon2id — resolves functional contradiction with nestjs-add-auth argon2 migration
- `fastapi-add-database`: replaced bcrypt placeholder comment with a reference to `hash_password()` from `core/security.py` — removes algorithm coupling from example code
- `nextjs-add-auth`: removed bcrypt hedge from password hashing rule — argon2id is the clear recommendation
- `shared-add-logging`: updated illustrative auth example from bcrypt.compare to argon2.verify
- `fastapi-code-standards`: removed FastAPI version number from Content-Type note — now version-agnostic

### Changed
- `fastapi-scaffold`, `shared-add-logging`: removed python-json-logger version floor from skills — version now in fastapi rules
- `fastapi-add-database`: removed pymongo version floor from skill — version now in fastapi rules
- `.claude/rules/fastapi.md`: added python-json-logger ≥4.0 and pymongo ≥4.0 to stack definition

---

## [2.9.0] — 2026-05-07

### Fixed
- `nextjs-add-database`, `nestjs-add-database`: restored Drizzle ORM v1 release-candidate warning — v1.0.0-rc.2 (May 2026); stable not yet shipped
- `fastapi-code-standards`: removed hardcoded Python 3.12 target from Ruff note — target version is project-configurable in ruff.toml
- `fastapi-add-auth`: removed PyJWT version pin from dependencies list — version belongs in rules, not skills

### Changed
- `fastapi-add-auth`: migrated password hashing from bcrypt to argon2id (`argon2-cffi`) — removes bcrypt 72-byte limit constraint; OWASP-recommended algorithm
- `nestjs-add-auth`: migrated password hashing from bcrypt to argon2id (`argon2` npm) — updated `onlyBuiltDependencies` from `bcrypt` to `argon2`; removed `@types/bcrypt`
- `fastapi-code-standards`: updated password hashing standard from bcrypt to argon2id

---

## [2.8.0] — 2026-05-07

### Fixed
- `fastapi-scaffold`, `nextjs-scaffold`, `nestjs-scaffold`, `vite-react-scaffold`: removed a hardcoded timezone from Dockerfiles — containers now default to UTC; operators can override via `TZ` env var at deploy time
- `shared-add-ai-security`: replaced hardcoded `gpt-4o-2024-11-20` model snapshot in LLM03 and LLM10 examples with a placeholder annotation — the teaching point (pin a dated snapshot) is preserved without encoding a specific version
- `nextjs-add-auth`: removed `better-auth ≥1.6` and `better-auth 1.6` version markers from `freshAge` and OIDC provider notes — behavioral facts retained, drifting version pins removed
- `fastapi-scaffold`, `shared-add-logging`: updated `python-json-logger` floor from `>=3.3.0,<4.0` to `>=4.0` — v4.1.0 is current stable (March 2026)

---

## [2.7.0] — 2026-05-07

### Fixed
- `nextjs-add-database`, `nestjs-add-database`: retired Drizzle ORM v1 RC warning — v1.0 is now stable; retained casing API guidance and migration guide link
- `nestjs-add-auth`, `fastapi-add-auth`: added argon2id guidance note to Rules — argon2id is the current OWASP recommendation for new projects; bcrypt remains acceptable
- `shared-add-ai-security`: replaced country-specific identity-number regex and phone country code with generic jurisdiction-neutral PII patterns
- `nextjs-add-auth`: removed hardcoded `v1.5` version pin from better-auth Drizzle adapter note

---

## [2.6.0] — 2026-05-07

### Fixed
- `shared-validation-patterns`: password `min_length` corrected from 8 to 12 to match all auth skill policies
- `fastapi-add-auth`: added algorithm whitelist comment to `jwt.decode()` — explains why `algorithms=` must never be omitted or broadened
- `nextjs-add-auth`: noted `@better-auth/drizzle` ships as a separate package since better-auth v1.5
- `nextjs-add-database`, `nestjs-add-database`: extended Drizzle v1 RC callout with rc.1 casing API breaking change and migration guide link
- `nestjs-add-auth`: added `pnpm.onlyBuiltDependencies` step for bcrypt — pnpm 10 blocks native builds by default
- `vite-react-scaffold`: added explicit `"types": []` to tsconfig — TypeScript 6 changed default from all visible `@types` to empty array

---

## [2.5.0] — 2026-05-07

### Fixed
- **rules/nextjs.md**: Updated `Node.js ≥20.9.0` → `Node.js ≥24` — Node 24 is Active LTS
- **rules/{nestjs,vite-react}.md**: Added `Node.js ≥24` to Stack lines — was missing entirely
- **{nextjs,nestjs,vite-react}-scaffold**: `engines.node` updated to `>=24`; Dockerfile ARG changed from patch-pinned `node:24.14-alpine3.23` to `node:24-alpine` — patch pins belong in CI/CD, not skill templates
- **{nestjs,vite-react}-scaffold**: Dockerfile `NODE` comment corrected — floating major tag, pin to digest in CI for reproducibility

### Added
- **nextjs-code-standards**: Async-only rule for Next.js 16 Request APIs (`cookies()`, `headers()`, `params`, `searchParams`) — sync access is a TypeScript error and runtime failure
- **nextjs-add-auth**: `@better-auth/oauth-provider` replaces the removed `oidc-provider` plugin (better-auth 1.6); added docs link
- **fastapi-code-standards**: `json=data` test client guidance — FastAPI 0.132+ enforces `Content-Type: application/json` by default (`strict_content_type=True`)
- **{nextjs,nestjs}-add-database**: Drizzle ORM v1 RC status callout — not yet final stable release
- **vite-react-scaffold**: Oxc note for `@vitejs/plugin-react` v6 — no Babel config or `@babel/core` required

---

## [2.4.0] — 2026-05-07

### Fixed
- **AGENTS.md**: Removed drifting patch-level Next.js version pin (`16.2.4+` / `15.5.9+`) — major version pins belong in `.claude/rules/*.md` only
- **rules/fastapi.md**: Tightened `Pydantic v2` to `Pydantic ≥2.9.0`; added `Starlette 1.0` to Stack line
- **rules/nextjs.md**: Added `Node.js ≥20.9.0` to Stack line — Next.js 16 dropped Node 18 support
- **fastapi-add-auth**: Removed `slowapi>=0.1.9` patch-level version pin (CVE policy violation)

### Added
- **AGENTS.md**: OWASP A03:2025 Supply Chain framing in supply chain section — supply chain attacks rose to #3 in 2025 ranking
- **shared-add-error-handling**: OWASP A10:2025 Mishandling Exceptional Conditions merged into Security Checklist (unified with existing unhandled-exceptions item)
- **nextjs-add-auth**: better-auth ≥1.6 `freshAge` behavioral note — `freshAge` now measures from `createdAt` not last activity
- **shared-add-ai-security**: AWS Responsible AI Lens section (re:Invent 2025) with all 10 dimensions — complements OWASP LLM Top 10

---

## [2.3.0] — 2026-05-06

### Fixed
- **All auth skills**: Removed hardcoded CVE notes for `drizzle-orm` and `better-auth` — CVE tracking belongs in `shared-drift-check` Step 6 (dynamic `pnpm audit` / `pip-audit`), not baked into skill files
- **All skills**: Removed policy-framework codes from skill files — templateCentral is general-purpose; the security guidance is retained, the attribution to a specific framework is removed
- **Four scaffold skills**: Vault note in generated AGENTS.md templates is now vendor-neutral ("use a secrets manager appropriate to your cloud platform") — no prescriptive AWS/Azure/GCP lock-in
- **shared-add-logging**: Log isolation section reworded neutrally; guidance preserved
- **AGENTS.md**: File upload malware scanning note reworded neutrally; guidance preserved

---

## [2.2.0] — 2026-05-06

### Security
- **Next.js scaffold**: Added HTTP security headers (`X-Frame-Options`, `X-Content-Type-Options`, `Referrer-Policy`, `Permissions-Policy`, HSTS, CSP baseline) via `next.config.ts` `headers()`
- **NestJS scaffold**: Swagger `/docs` endpoint now disabled in `NODE_ENV=production`; expanded CSP directives (`default-src`, `script-src`, `object-src`, `img-src`)
- **Next.js scaffold**: `https-agent.ts` TLS now defaults to verified in all environments; opt-out via `NODE_TLS_REJECT_UNAUTHORIZED=0` only
- **CI**: `actions/checkout` pinned to SHA (supply chain: OWASP A03:2025); added hardcoded-secret scan job

### Added
- **Next.js scaffold**: `pino` structured logging baked in — `src/lib/logger.ts`, `src/lib/utils/with-logging.ts` (aligns with `shared-add-logging` skill requirements)
- **NestJS scaffold**: Pino `genReqId` for per-request correlation IDs (audit trail)
- **shared-add-ai-security**: New skill — OWASP LLM Top 10 v2.0 controls (prompt injection, PII redaction, output validation, tool allowlists, token budgets) for A/B/C capability tiers
- **shared-drift-check**: Step 6 — interactive security audit (`pnpm audit` / `pip-audit`) with OSV/NVD vulnerability check
- **AGENTS.md**: SBOM generation guidance and vulnerability scanning commands
- **Password hashing**: Argon2id preference note added to `nextjs-add-auth` Security Rules
- **Secrets vault**: Secrets vault note added to all four scaffold generated `AGENTS.md` templates
- **File upload scanning**: File upload malware scanning note added to root `AGENTS.md`
- **Log isolation**: Log isolation requirement added to `shared-add-logging` Production Requirement section

### Changed
- **NestJS scaffold**: Migrated from Jest to Vitest (NestJS 11 default); explicit `vitest.config.ts` + `vitest.config.e2e.ts`; `package.json` scripts now specified verbatim
- **NestJS scaffold**: Health endpoint response standardised to lowercase `{ status: 'ok' }` (matches all other stacks)
- **Both scaffolds**: `.dockerignore` trimmed from ~170 lines to ~60 essential patterns
- **Next.js scaffold**: Duplicate health route verbatim blocks consolidated
- **Vite+React scaffold**: Pinned `@vitejs/plugin-react@^6.0.0` (Oxc-based transforms) and bumped `react-router` floor to `^7.15.0` (stable API release)

---

## [2.1.0] — 2026-05-05

### Fixed
- May 2026 accuracy, security, and compliance pass across all skills
- Next.js minimum version bumped to 16.2.4+ / 15.5.9+ (security patches)
- Security hardening: bcrypt cost factor, secret validation, rate limiting
- better-auth CVE minimum version enforced
- Zod v4 email error format updated
- Engines fields added to all Node scaffolds (Node ≥22)
- Scaffold verification gates aligned with AGENTS.md
- Dead-end `add-*` skills now include Validate + dispatch routing

---

## [2.0.0]

### Added
- 46-skill plugin with full `plugin.json` + `marketplace.json` manifest
- GitHub install path (`claude plugin marketplace add cljiahao/templatecentral`)
- Shared skills: `drift-check`, `full-stack-pairing`, `task-management`, `update-agent`
- Independent test workflow (Tier 0/1/2) documented in AGENTS.md
- Supply chain and reproducibility rules (pnpm lockfile, Python version pins)

### Changed
- Flat `<stack>-<skill>` directory naming convention
- All scaffolds write `AGENTS.md` + `CLAUDE.md` after verification gates pass

---

## [1.0.0]

### Added
- Initial scaffold skills for Next.js, Vite+React, FastAPI, NestJS
- `add-auth`, `add-database`, `add-test` per stack
- `shared-add-logging`, `shared-add-error-handling`, `shared-validation-patterns`
