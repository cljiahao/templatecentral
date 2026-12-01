<!-- ref: migrate/general/adopt-install.md
     loaded-by: migrate/general/implementation.md
     prereq: Phase 3 A step 3 on an adopted project, before Phase 4 runs a gate. Do not invoke this file directly — it is loaded at runtime by the templatecentral:migrate skill. -->
# Adopt route: install, ignore files and docs

Run these in order before the first seeded gate. Values come from `<skill-dir>/../scaffold/<stack>/template/`; never loosen one. Keep every key the project already has.

## TypeScript stacks (nestjs, nextjs, vite-react)

1. `pnpm-workspace.yaml`: set `minimumReleaseAge` to the value in the stack's `template/pnpm-workspace.yaml` (at least 1440 minutes); never add `minimumReleaseAgeExclude`. Create the file if the project has none. pnpm 12 fails on an unknown key, so copy key names exactly.
2. Same file: under `allowBuilds:` add `lefthook: false`; without a decision `pnpm install` fails with `ERR_PNPM_IGNORED_BUILDS`. Keep the project's other `allowBuilds` entries.
3. `pnpm add -D lefthook@<range> prettier@<range>` for each one the project lacks, with the range the stack's `template/package.json` holds. The format check calls prettier, and the `prepare` script needs lefthook.
4. `.env.example`: list every variable the code reads; write an optional one as `# NAME=`. Check with `bash scripts/check-env-example.sh`. Never read or write a real `.env`.
5. `pnpm add -D` the `jscpd` version `template/package.json` holds, exact. With vitest also add `@vitest/coverage-v8` at the installed vitest version; the two must match. Jest needs no provider.
6. `.prettierignore`: the `TC_PART=adopt` run in Phase 4 appends the seeded hash-guarded files and `.claude`, which holds `.claude/.harness-base`, or writes the stack's whole `.prettierignore` when the project has none. Run it before any `prettier --check`. After it, `pnpm exec prettier --write docs/quality-baseline.md` formats the one file you wrote.
7. Complexity rule: `pnpm add -D eslint-plugin-sonarjs` at the exact version `template/package.json` holds. In the flat `eslint.config.*`, load the plugin and set `'sonarjs/cognitive-complexity': ['error', 15]` as `template/eslint.config.mjs` does (no config: take that file). A rule the project already has stays when it is stricter; a higher limit, `warn` or `off` is set to 15 as an error, and you tell the user the old value in one line, never silently. Remove any override or ignore that exempts project code from it. Run `bash "<skill-dir>/general/check-complexity-rule.sh" <project-dir>`; it must exit 0. Then run `pnpm exec eslint .`: legacy functions over the limit keep lint red until the baseline is recorded and wired, so add `--gate-baseline` to the step 8 command (required here, not an offer); only new or worsened findings then fail. Wiring the baseline needs owner review: report the legacy count and the pending review to the user once, and do not loop on a red lint.
8. `bash "<skill-dir>/general/harness-refresh.sh" <project-dir> --apply --allow-dirty --gate-baseline` (see `harness-refresh.md`; drop `--gate-baseline` only when `pnpm exec eslint .` has no legacy finding): the adoption edits above leave the tree dirty, and `--apply` refuses a dirty tree without the flag.

## fastapi

1. Project has `requirements-dev.txt`: `TC_PART=adopt` adds `pyright`, `pytest-cov` and `lefthook`. Add the `import-linter` line of that same template file by hand.
2. No `requirements-dev.txt`: `TC_PART=adopt` prints a message and writes nothing. Create the file with the `pyright`, `pytest-cov`, `lefthook` and `import-linter` lines of `<skill-dir>/../scaffold/fastapi/template/requirements-dev.txt`, then install it. The project's own test and lint tools stay where they are. A project that keeps dev tools in `pyproject.toml` adds the same four there.
3. `[tool.importlinter]` in `pyproject.toml`: set `root_packages` to the project's top-level packages under `src/`, and add one contract of `type = "layers"` with `layers` listed highest first, read from the imports the code already has. Run `lint-imports` and keep only a contract it reports kept. The template block is `<skill-dir>/../scaffold/fastapi/template/pyproject.toml`. Never add `ignore_imports`; `gate-ratchet.sh` guards it.
4. `.env.example` as in the TypeScript step 4.
5. Complexity rule: select `C901` and set `max-complexity = 15` under `[tool.ruff.lint.mccabe]` in the config ruff reads (`ruff.toml`, `.ruff.toml` or `pyproject.toml`), as the template `pyproject.toml` does. A stricter limit the project has stays; a higher limit is set to 15 and you tell the user the old value in one line, never silently. Remove any `C901` ignore or per-file ignore for project code. Run `bash "<skill-dir>/general/check-complexity-rule.sh" <project-dir>`; it must exit 0. Then run `ruff check .`: legacy functions over the limit fail it, so run `harness-refresh.sh <project-dir> --apply --allow-dirty --gate-baseline` to record them (required here, not an offer); only new or worsened findings then fail.

## Docs check

Run `bash scripts/check-docs.sh` after the files are written, before the adoption commit. It must exit 0, and the check stays as it is: no change to it and no exclusion.

- `docs/harness.md` is seeded and hash-guarded; do not edit it. It names `docs/architecture.md`, so write that file when the project has none (`documentation-kit.md` Step 2).
- A stack `AGENTS.md` that was copied (the project had none) names paths an adopted project may lack: `src/router.tsx`, `src/components/widgets/`, `src/lib/constants/env.ts` and `.claude/rules/*.md`. Edit each flagged line to the project's real path, or drop the path; `.claude/rules` is not seeded on adopt. A project `AGENTS.md` that only gained the marker needs no edit.
