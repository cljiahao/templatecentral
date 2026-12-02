<!-- ref: migrate/general/adopt-install.md
     loaded-by: migrate/general/implementation.md
     prereq: Phase 3 A step 3 on an adopted project, before Phase 4 runs a gate. Do not invoke this file directly — it is loaded at runtime by the templatecentral:migrate skill. -->
# Adopt route: install, ignore files and docs

Run these in order before the first seeded gate. Values come from `<skill-dir>/../scaffold/<stack>/template/`; never loosen one. Keep every key the project already has.

## TypeScript stacks (nestjs, nextjs, vite-react)

1. `pnpm-workspace.yaml`: set `minimumReleaseAge` to the value in the stack's `template/pnpm-workspace.yaml` (at least 1440 minutes); never add a `minimumReleaseAgeExclude` entry yourself. Entries the project already has stay: move any from `package.json` or `.npmrc` into this file first (the gate refuses the key elsewhere), write each as one exact package name (no wildcard, no version range), and the `TC_PART=adopt` run in Phase 4 records them once in `.claude/release-age-exclude.txt` and prints each one for the human to review. Create the file if the project has none. pnpm 12 fails on an unknown key, so copy key names exactly.
2. Same file: under `allowBuilds:` add `lefthook: false`; without a decision `pnpm install` fails with `ERR_PNPM_IGNORED_BUILDS`. Keep the project's other `allowBuilds` entries.
3. `pnpm add -D lefthook@<range> prettier@<range>` for each one the project lacks, with the range the stack's `template/package.json` holds. The format check calls prettier, and the `prepare` script needs lefthook.
4. `.env.example`: list every variable the code reads; write an optional one as `# NAME=`. Check with `bash scripts/check-env-example.sh`. Never read or write a real `.env`.
5. `pnpm add -D` the `jscpd` version `template/package.json` holds, exact. With vitest also add `@vitest/coverage-v8` at the installed vitest version; the two must match. Jest needs no provider.
6. `.prettierignore`: the `TC_PART=adopt` run in Phase 4 appends the seeded hash-guarded files and `.claude`, which holds `.claude/.harness-base`, or writes the stack's whole `.prettierignore` when the project has none. Run it before any `prettier --check`. After it, `pnpm exec prettier --write docs/quality-baseline.md` formats the one file you wrote.
7. `package.json` scripts: the seeded pre-push `verify` runs `pnpm run check && pnpm run test:ci`, and a legacy project has neither, so the first push stops with `Missing script: check`. Copy the `check` and `test:ci` lines of the stack's `template/package.json` into `scripts`, unchanged. A project without one of them gets it added. A project with the same one keeps it. A project whose `check` or `test:ci` differs is never overwritten: show both lines, ask the user, and on a yes move the project's line to `check:project` or `test:ci:project`, then write the seeded line followed by ` && pnpm run check:project` (or ` && pnpm run test:ci:project`), so the project's own gate still runs in `verify`. If `check:project` or `test:ci:project` already exists, stop and report: never overwrite it. A rerun is idempotent: a line that already equals the seeded line with the chained part is left as it is, and nothing is moved twice. `harness-live.sh` accepts only a closed list: the seeded parts token for token, `tsc` with `-p` or `--project` and an existing `tsconfig*.json`, vitest with `--config` and an existing regular file at the project root named `vitest.config.<ext>` or `vite.config.<ext>` (`<ext>` is `js`, `mjs`, `cjs`, `ts`, `mts`, `cts` or `json`; no path, no symlink), a `jest --coverage` line without `--config`, and the chained project script when it exists and is not empty. Those are the only config names whose coverage thresholds `gate-ratchet.sh` reads, so a coverage config under another name (for example `vitest.ci.config.ts` or `jest.config.js`) must be renamed or merged into `vitest.config.*` first, or `test:ci` is refused. A `-p`, `--project` or `--config` target that is a symlink is refused. Exactly one stack's lines apply, chosen as `harness-refresh.sh` does (`next` or `next.config.*` is nextjs, `@nestjs/core` or `nest-cli.json` is nestjs, `vite` or `vite.config.*` is vite-react); with none, or with next and nest together, the script fails closed, and every seeded part of that stack (the Next.js route-logging check included) must appear exactly once. A `tsconfig*.json` with `"files": []` passes the `tsc -p` check, the same as an emptied default `tsconfig.json`; that is not a new hole. It fails on any other token, a `#`, `$`, backslash, backtick, `;`, pipe, redirect or subshell, a repeated part, `true`, `echo`, `exit 0`, a command without `--coverage`, and on `precheck`, `postcheck`, `pretest:ci` or `posttest:ci`. Limit: the coverage gate reads only vitest or jest coverage, so mocha, `node --test` or any other runner cannot be `test:ci` itself; keep the seeded vitest line and chain that runner as `test:ci:project`. The content of `check:project` and `test:ci:project` stays the project's own and is only checked to be non-empty. Then `pnpm add -D @vitest/coverage-v8` at the installed vitest version when step 5 has not (vitest only); `optionalDependencies` also counts. Order for a repository that has never been pushed: `gate-ratchet.sh` has no base to compare with on the first push and accepts only the unchanged seeded scripts (any chained part, `--config` or `tsc -p` is reported as `WEAKENED pkgjson config: script ...`). So commit the seeded `check` and `test:ci` lines unchanged and push, then add the chained project script, `--config` or `tsc -p` in a later commit and take it through the reviewed gate-change step, or run `bash .claude/regen-harness.sh` after the reviewed edit. A repository whose base branch already exists without the harness passes the first adoption as `first adoption: nothing to compare`.
8. `bash "<skill-dir>/general/harness-refresh.sh" <project-dir> --apply --allow-dirty` (see `harness-refresh.md`): the adoption edits above leave the tree dirty, and `--apply` refuses a dirty tree without the flag.

## fastapi

1. Project has `requirements-dev.txt`: `TC_PART=adopt` adds `pyright`, `pytest-cov` and `lefthook`. Add the `import-linter` line of that same template file by hand.
2. No `requirements-dev.txt`: `TC_PART=adopt` prints a message and writes nothing. Create the file with the `pyright`, `pytest-cov`, `lefthook` and `import-linter` lines of `<skill-dir>/../scaffold/fastapi/template/requirements-dev.txt`, then install it. The project's own test and lint tools stay where they are. A project that keeps dev tools in `pyproject.toml` adds the same four there.
3. `[tool.importlinter]` in `pyproject.toml`: set `root_packages` to the project's top-level packages under `src/`, and add one contract of `type = "layers"` with `layers` listed highest first, read from the imports the code already has. Run `lint-imports` and keep only a contract it reports kept. The template block is the `[tool.importlinter]` section and its `[[tool.importlinter.contracts]]` table at the end of `<skill-dir>/../scaffold/fastapi/template/pyproject.toml`. A project with no `pyproject.toml` (or one that is a symlink) fails `scripts/check-import-layers.sh` with `fastapi app with no pyproject.toml`: create a regular `pyproject.toml` next to `src/` that holds at least this, with the project's own packages and layers in place of the example ones:

   ```toml
   [tool.importlinter]
   root_packages = ["api", "logic", "models", "core", "utils", "constants"]

   [[tool.importlinter.contracts]]
   name = "Layer rule (docs/architecture.md): a layer imports only the layers below it"
   type = "layers"
   # Highest first; a package may import only layers listed after it.
   layers = ["api", "logic", "models", "core", "utils", "constants"]
   ```

   Never add `ignore_imports`; `gate-ratchet.sh` guards it.
4. `.env.example` as in the TypeScript step 4.
5. Tests live in `test/` or `tests/`: the seeded verify and CI steps lint and run whichever exist (both when both do) through `scripts/py-test-dirs.sh`, and fail when neither holds a `test_*.py` or `*_test.py` file. Keep the tests there; another folder name needs no edit to a seeded file, only a move.

## Docs check

Run `bash scripts/check-docs.sh` after the files are written, before the adoption commit. It must exit 0, and the check stays as it is: no change to it and no exclusion.

- `docs/harness.md` is seeded and hash-guarded; do not edit it. It names `docs/architecture.md`, so write that file when the project has none (`documentation-kit.md` Step 2).
- A stack `AGENTS.md` that was copied (the project had none) names paths an adopted project may lack: `src/router.tsx`, `src/components/widgets/`, `src/lib/constants/env.ts` and `.claude/rules/*.md`. Edit each flagged line to the project's real path, or drop the path; `.claude/rules` is not seeded on adopt. A project `AGENTS.md` that only gained the marker needs no edit.
