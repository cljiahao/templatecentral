<!-- ref: migrate/general/phase-4-upgrade.md
     loaded-by: migrate/general/implementation.md → migrate/SKILL.md
     prereq: Phase 0 of migrate/general/implementation.md routed here (user chose A); stack known from the AGENTS.md line-1 marker. Do not invoke this file directly — it is loaded at runtime by the protostar:migrate skill. -->

# Migrate — Phase 4 (harness seed / upgrade)

Phase 5 (health check + safe re-sync) is `phase-5-health-check.md`.

---

## Phase 4 — Upgrade to the current harness (agent, autonomous after Phase 0 gate)

Run when the user chose A in Phase 0, or full adoption in the Phase 2 gate (the marker is already written).

**Step 4a: Read AGENTS.md and detect stack**

Read `AGENTS.md`; take `<stack>` from the line-1 marker.

**Step 4b: Back up and replace AGENTS.md**

Save the original first:
```bash
cp AGENTS.md AGENTS.md.bak
```

If the upgrade fails at any point, restore with `cp AGENTS.md.bak AGENTS.md`. For `nextjs`, replace `AGENTS.md` with the scaffold's template, then set the title:

```bash
cp "<skill-dir>/../scaffold/nextjs/template-agents/AGENTS.md" AGENTS.md
```

With the Edit tool, replace `__TC_PROJECT_TITLE__` with the project title (one line). Then move any project-specific notes from `AGENTS.md.bak` under `## Project-Specific Notes`.

For fastapi, nestjs and vite-react: keep the existing content and set line 1 to the first line of `<skill-dir>/../scaffold/<stack>/template-agents/AGENTS.md` (`head -n 1`; never type the version). The marker must be final here: Step 4f hashes `AGENTS.md`, so a later edit leaves a stale `origin_hash`. Step G writes the `## AI Harness` tail between its `protostar-tail` markers; write nothing of it by hand.

Every stack's rules section carries this one line; add it if absent and restate no policy: *"Comments: see `protostar:standards (code-standards)`, file `comments.md`."* Do **not** overwrite an existing lint config; recommend the scaffold's comment rules from `<skill-dir>/../scaffold/<stack>/template/eslint.config.mjs` or `<skill-dir>/../scaffold/fastapi/template/pyproject.toml` (TS: `no-inline-comments: 'error'`, `sonarjs/no-commented-code: 'error'`, `linterOptions.reportUnusedDisableDirectives` and `reportUnusedInlineConfigs` at `'error'`, `sonarjs/todo-tag`/`fixme-tag` as `warn`; FastAPI: Ruff `ERA`, `PGH003`, `PGH004`, `RUF100`, `TD005`).

**Step 4c: Create `CLAUDE.md`**

If `CLAUDE.md` does not exist, create it at the project root with exactly one line:

```
@AGENTS.md
```

If it exists, change nothing except: when the import is missing, append `@AGENTS.md` at the end (after a newline if the file lacks a final one) and tell the user. Claude Code reads `AGENTS.md` only through this import. Never rewrite any other line.

**Import-present rule (Phase 5 uses it too):** some line outside a code fence, trimmed of `\r` and spaces, equals `@AGENTS.md` or `@./AGENTS.md`.

This append runs before Step 4f hashes and Step 4f-3's finish call snapshots `CLAUDE.md`, so both include the line.

**Step 4d: Seed the agent harness (shared kit)**

Execute the shared harness kit (loaded by the phase table in `implementation.md`) **in full**: a migrated project gets the **same** enforcement layer as a scaffolded one.

**Template files.** Every seeded harness file is a real file under `<skill-dir>/../scaffold/shared/`: `template/` (every stack), `template-ts/` (nestjs / nextjs / vite-react) or `template-py/` (fastapi), and `template-ci/github-ts/`, `template-ci/github-py/` or `template-ci/azure/` for the CI file. So are `settings.json` (`<skill-dir>/../scaffold/shared/template-settings-ts/` or `template-settings-py/`), `FUTURE.md`, `docs/CONSTITUTION.md`, `/skill-audit` (`<skill-dir>/../scaffold/shared/template-late/`) and the AGENTS.md tail (`template-tail/`); `<skill-dir>/../scaffold/shared/template.manifest` lists them all. Kit Step 0 (the scaffold's copy guard) does **not** run in a migration: for each file, absent from the project → `mkdir -p` its parent folder and write that one file with `bash <skill-dir>/../scaffold/shared/strip-stack-blocks.sh <stack> <src> > <dest>` (it drops other stacks' blocks), then `chmod` it to the mode `template.manifest` lists (`644` or `755`); a source named `<name>.tmpl` is copied to `<name>`, so `SKILL.md.tmpl` becomes `SKILL.md`. Present → diff and merge per the adoption rules below. This is the only copy method for files under `scaffold/shared/` in a migration: the `TC_PART=base`, `settings`, `ci` and `late` runs of the copy script are scaffold-only, whatever a kit step says. A customized enforcement file (hook, gate script, verifier, pattern list) is never overwritten silently: show the diff, ask, overwrite only on approval, and move any project-specific rule to `.claude/hooks/local/` (kit Step A, "Project-local guards"). Never copy a whole tree over an existing project. The host's CI file comes from `template-ci/` the same way (GitHub: also `.github/dependabot.yml`).

Using the **detected stack's row** in the kit's delta table (TS stacks: `node`; FastAPI: `python3`), execute kit Steps **A through D**:
- **Step A** — `settings.json` from the template-settings tree (`permissions.deny` secret-*Read* block, `skillListingBudgetFraction`, 6 hook events).
- **Step B** — all **10** `.claude/hooks/` scripts (`protect-files`, `block-no-verify`, `block-env-access`, `user-prompt-guard`, `post-edit-comment-check`, `stop-checks`, `session-context`, `skill-usage-log`, `lib-stdin`, `lib-json`) and `.claude/comment-hygiene-patterns.txt` (read by the hook, lefthook and CI), then `chmod +x .claude/hooks/*.sh`.
- **Step B2** — git-hook layer (`lefthook.yml`, `.lefthook/commit-msg.sh`, `.gitleaks.toml`).
- **Step B3** — CI quality gates (by hand, per the scaffold-only note above): `.claude/ci-gates.sh` plus the host's CI file (written as under "Template files" above, or the `# tc-only:` block stays and the next refresh reports it MODIFIED) (`.github/workflows/ci.yml` on GitHub, `azure-pipelines/protostar-gates.yml` on Azure DevOps — never both). A project that keeps its own pipeline includes `azure-pipelines/protostar-code-gates.yml` (in the job that installs the dev tools; FastAPI: `requirements-dev.txt`) and `azure-pipelines/protostar-test-gates.yml` (after the step that writes the coverage report) only when `verify-harness.sh` prints `GATE MISSING` and names the file; they carry the gates the gates file does not: `- template: azure-pipelines/protostar-code-gates.yml` and `- template: azure-pipelines/protostar-test-gates.yml`. The kit's Step B3 rules for existing Azure pipelines apply (skip, or add only the `deps` step). Copy `scripts/gate-baselined.sh`, `scripts/gate-baseline.sh` and `scripts/lib.sh` too (the helpers both source): `ci-gates.sh` and the seeded `lefthook.yml` call the first, which runs the wrapped command and, when `.claude/gate-baseline.txt` exists (record it with `harness-refresh.sh <project-dir> --apply --route adopt --allow-dirty --gate-baseline`), forgives only recorded findings in that command's own output, failing closed on anything unreadable; with no file it just runs the command; wrap the project's own pipeline lint and type steps with it. And run the copy script with `TC_PART=adopt` (same `TC_STACK` and `<target>` as kit Step 0): it appends to the project's `.gitignore` every gate-output line the project lacks (coverage output, `*.tsbuildinfo`, `.claude/skill-usage.log`, `diff-cover.txt`, `sbom.json`, and for fastapi `.coverage`, `coverage.xml` and `htmlcov/`) and, for fastapi, the `pyright`, `pytest-cov` and `lefthook` lines the project's `requirements-dev.txt` lacks. For a TypeScript stack it also appends the seeded hash-guarded files and `.claude` to `.prettierignore`, or writes the stack's whole `.prettierignore` when the project has none. It rewrites no existing line, except that when `package.json` lacks `jscpd` it is re-serialised once to add it (sorted `devDependencies`); a second run changes no byte. Install those dev dependencies before the commit: without pyright the typecheck hook can only report that it did not run.
- **Step B4** — harness integrity verifier (`.claude/verify-harness.sh`, `.claude/regen-harness.sh`); seed it, because Phase 5d and pre-push call it.
- **Step B5** — the `/skill-audit` project skill, from `template-late/`.
- **Steps C, D** — `FUTURE.md`, `docs/CONSTITUTION.md`, `docs/harness.md` from `template-late/` (set `__TC_PROJECT_TITLE__` to the project name and fill or delete each `[Fill in: …]` line per kit Step D).

The scripts do not depend on the plugin, so the harness keeps enforcing if the plugin is removed.

**Adoption (merge, never clobber):** if the project runs another git-hook manager, wire the Step B2 commands (secret scan, commit-msg, pre-push verify) into it instead of adding lefthook, and record the choice in AGENTS.md. Existing pipelines include the Step B3 gates template rather than gaining a second pipeline. Merge the kit's entries into any existing `.claude/settings.json`, `lefthook.yml`, `.github/workflows/ci.yml` or `.gitleaks.toml`; warn on conflicts. In `settings.json`, a hook entry for a `.claude/hooks/` script with an array-valued `command` (pre-6.0.0, never ran) or no `${CLAUDE_PROJECT_DIR}` prefix is **replaced** by the kit's exec-form entry, not kept alongside it; a leftover `PostToolUseFailure` → `post-tool-failure.sh` entry is removed **and** `.claude/hooks/post-tool-failure.sh` is deleted (with any `harness.json` entry): it is no longer seeded.

**Step 4d-1: Convert seeded skills to directory form**

For each flat file `.claude/skills/<name>.md` found in the project, convert it to directory form:

```bash
# For each flat .claude/skills/<name>.md:
mkdir -p .claude/skills/<name>
cp .claude/skills/<name>.md .claude/skills/<name>/SKILL.md
rm .claude/skills/<name>.md
```

Run this before Steps 4e and 4f. No documentation refresh is needed (the kit skips `.claude/`).

**Step 4e: Seed project skills**

Create the stack's verify skill if absent: copy each `SKILL.md.tmpl` under `<skill-dir>/../scaffold/<stack>/template/.claude/skills/` (`next-verify` and `next-migrate`, `nest-verify`, `vite-verify` or `api-verify`) to `.claude/skills/<name>/SKILL.md` with `<name>` the template directory name as is (`next-verify` and `next-migrate`, `nest-verify`, `vite-verify` or `api-verify`; for example `.claude/skills/api-verify/SKILL.md`), using `mkdir -p` and `cp -p`. A flat `.claude/skills/<name>.md` is ignored.

**Step 4f: Create `.claude/harness.json`**

First run `adopt-install.md` steps 1 to 10, plus step 12 except on fastapi (10a comes later): a file copied after this step is not recorded and is judged as project code. Execute kit **Step E** with the copy script at `<skill-dir>/../scaffold/shared/tc-copy.sh`: it hashes every seeded file present and writes the manifest, with `protostar_version` from the plugin's `plugin.json`. Run it with `TC_ROUTE=adopt` in front of the kit's call (if you forget, the `.claude/.tc-route` file that `TC_PART=adopt` left makes it record `adopt` anyway, and `TC_ROUTE=scaffold` is refused): the manifest then records `"route": "adopt"`, which a later `harness-refresh.sh --apply` reads to run the `TC_PART=adopt` step again (a scaffold records `scaffold` and runs none). If the project already has a `.claude/harness.json`, the script refuses; move the old file to `.claude/harness.json.bak`, run it, then delete the backup once `verify-harness.sh` passes. When the backup records an older version than the plugin, the new file keeps that version and records `"refresh": "partial"`: the script only re-hashes files on disk, so run `harness-refresh.sh` to bring them to the current templates; that run stamps the current version. A project that already has the harness refuses a change to `harness.json` or `seeded-paths.txt` in its harness base check, unless that check grants it as a harness refresh. The `allow-gate-change` label cannot waive it: it lands by the owner review that branch protection requires.

**Step 4f-1b: Seed the base snapshot**

No command here. The `TC_PART=finish` call of Step 4f-3 writes `.claude/.harness-base/`, the 3-way-merge base for Phase 5d, from the final bytes. A call here would snapshot files Step 4f-3 still changes and would run `verify-harness.sh` against a half-finished harness. Commit the folder with the rest; `protect-files.sh` guards it. Before the commit in Step 4g, `verify-harness.sh` reads the enforcement layer from a snapshot of the working tree, so it checks the files you are about to commit and not the empty HEAD. Seeded helper files under `scripts/`, `.lefthook/` and `.claude/` are skipped by the project's lint and test budget only while their bytes still match their `harness.json` entry (`scripts/seeded-files.sh`); a helper you edit is linted again. A hook of your own in `.claude/hooks/` is never recorded as seeded.

**Step 4f-1c: Generate per-folder documentation**

Execute kit **Step E3** over the full adopted project tree: it follows `documentation-kit.md` (loaded by the phase table in `implementation.md`) and writes the root `README.md`, `docs/architecture.md` and a `README.md` only at a package, service or feature-module boundary. It writes no README per folder.

Existing READMEs stay in place. `scripts/check-docs.sh` fails on one that lists every file of its folder; remove such a file only after the user confirms.

**Step 4f-2: Create `.agents` symlink**

If `.agents` does not exist, create the cross-vendor symlink:

```bash
ln -s .claude .agents
```

**Never commit the symlink**: add `.agents` to `.gitignore` (it is recreated per machine). A tracked symlink breaks Windows CI agents.

**Step 4f-3: Finish the AGENTS.md tail, then re-hash and snapshot**

Execute kit **Step G** up to its post-scaffold utilities list: write the AGENTS.md tail between its markers (an existing generic tail with no markers must be wrapped in them by hand first; the script refuses otherwise; here the script is `<skill-dir>/../scaffold/shared/tc-copy.sh`; use that path in the kit's `TC_PART=tail` call). Run Prettier (TS; where `pnpm exec prettier --version` fails, first `pnpm add -D prettier`) only on files this phase wrote (`pnpm exec prettier --write AGENTS.md FUTURE.md docs/CONSTITUTION.md docs/harness.md <each README.md written by Step E3>`), never `.`. For fastapi, nestjs and vite-react, whose existing `AGENTS.md` was kept, run `bash "<skill-dir>/general/agents-trim.sh" <project-dir>` here first: it removes the seeded `## Skills` section when unchanged (a NOTE for an edited one). Then run the kit's `TC_PART=finish` call once, with the script at `<skill-dir>/../scaffold/shared/tc-copy.sh`: it re-hashes every `origin_hash`, refreshes `.claude/.harness-base/` and runs `verify-harness.sh` once the project has a commit. Then wire the git hooks per kit Step B2's re-sync note (`pnpm exec lefthook install` / `bash scripts/hook-shim.sh install` on the Python stack). Once `verify-harness.sh` passes, delete `AGENTS.md.bak`.

**Step 4f-4: Prove the harness is live**

Run `bash "<skill-dir>/general/harness-live.sh" <project-dir>`. It reports PASS or FAIL per item (lefthook installed and the git hooks wired, gitleaks resolvable, each hook executable and registered, CI running the gates) and exits non-zero on any FAIL. On an adopted project `FAIL coverage floor` stays until `adopt-install.md` step 9 has recorded the floor. Fix each other FAIL at its cause, for example install the missing tool or rerun lefthook install, and rerun until it exits 0; a hash match alone proves nothing. A tool the user must install (gitleaks, lefthook) is named in the summary, not skipped. The gitleaks check accepts only one plain scan command (`git`, `protect`, `detect` or `dir` with `--pre-commit`, `--staged`, `--redact`, `-v`, `--no-banner`, `--no-color`, `--log-level` and a `--config` file that is not under `/dev/` and holds no `$` or backtick), alone in its `run:` value including continuation lines, with no env prefix. It accepts only these keys: in `pre-commit:` `commands`, `jobs`, `scripts`, `parallel`, `piped`, `follow`, `fail_on_changes` and `skip: false`; on the gitleaks command `run`, `name`, `tags`, `stage_fixed`, `fail_text`, `priority`, `root` and `skip: false`; any other key is a FAIL that names it, as is a top-level `exclude_tags`. A form the check cannot read (quoted or explicit keys, a space before the colon, merge keys, aliases, anchors, flow mappings, 4-space indentation) is a FAIL that says to write the command plainly, and so is a repeated gitleaks command or `pre-commit:`. `lefthook-local.yml` or a top-level `extends:` or `remotes:` is reported as an overlay that can change the hook, to check by hand or remove; anything else is a FAIL that names the argument or key.

**Step 4g: Print summary**

`<version>` is the plugin release, read from `.claude-plugin/plugin.json` (`version`) in the plugin directory. Print `✓ Upgraded to Protostar <version>.`, then one line per file or tree written, grouped as: `AGENTS.md` (the template's line 1 marker plus shared tail; nextjs: compressed template), `CLAUDE.md` (`@AGENTS.md` import), `.claude/settings.json` (merged: secret-read deny block, `skillListingBudgetFraction`, 6 hook events in exec form), the 9 `.claude/hooks/*.sh` scripts, `.claude/comment-hygiene-patterns.txt`, the git-hook layer (`lefthook.yml`, `.lefthook/commit-msg.sh`, `.gitleaks.toml`), the CI gates (`.claude/ci-gates.sh` plus the host's CI file), `.claude/verify-harness.sh` and `regen-harness.sh`, the `skill-audit` and `<stack>-verify` skills (nextjs also `next-migrate`), `.claude/harness.json` and `.claude/.harness-base/`, `FUTURE.md`, `docs/CONSTITUTION.md`, the root `README.md`, `docs/architecture.md` and boundary `README.md` files, and any deletion (`post-tool-failure.sh`). End with the live check's last line and: "Commit these files together — the harness only enforces as a complete set."
