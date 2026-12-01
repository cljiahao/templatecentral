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
7. `bash "<skill-dir>/general/harness-refresh.sh" <project-dir> --apply --allow-dirty` (see `harness-refresh.md`): the adoption edits above leave the tree dirty, and `--apply` refuses a dirty tree without the flag.

## fastapi

1. Project has `requirements-dev.txt`: `TC_PART=adopt` adds `pyright`, `pytest-cov` and `lefthook`. Add the `import-linter` line of that same template file by hand.
2. No `requirements-dev.txt`: `TC_PART=adopt` prints a message and writes nothing. Create the file with the `pyright`, `pytest-cov`, `lefthook` and `import-linter` lines of `<skill-dir>/../scaffold/fastapi/template/requirements-dev.txt`, then install it. The project's own test and lint tools stay where they are. A project that keeps dev tools in `pyproject.toml` adds the same four there.
3. `[tool.importlinter]` in `pyproject.toml`: set `root_packages` to the project's top-level packages under `src/`, and add one contract of `type = "layers"` with `layers` listed highest first, read from the imports the code already has. Run `lint-imports` and keep only a contract it reports kept. The template block is `<skill-dir>/../scaffold/fastapi/template/pyproject.toml`. Never add `ignore_imports`; `gate-ratchet.sh` guards it.
4. `.env.example` as in the TypeScript step 4.

## First push

Commit the adoption as its own commit, after the project's existing history. The first push to a new empty remote then passes the ratchet and the change-size gate. The ratchet compares each config the project had in the commit before the adoption commit with HEAD (stricter is fine, weaker is refused, even when the adoption commit itself made it weaker, and a config deleted since that commit is refused whatever source files HEAD has), holds a kind of config that commit lacked to the seeded floor, and holds the seeded files to the manifest. A config that already existed before the adoption commit is accepted at its old value on a first push, and the push output lists each one below the seeded floor under a heading that says a human must read it; the ratchet cannot tell a real legacy history from a forged first commit, because nothing outside the repository anchors it. Do not squash the adoption into the old history, and do not push the harness files in the same commit as a weakened config.

The change-size gate takes the first-push path only with no named base, no CI, a full clone on a branch, no remote-tracking ref, no upstream on any branch, an empty or missing fetch record, and no clone, pull, fetch or merge of origin in the HEAD reflog; the ratchet reads the same fetch record and reflog, and a git error is never a first push. A project that was cloned and then lost its origin has a clone line in its reflog, so both gates fail closed on the first push: pass the base ref as the first argument (for example the commit before the adoption commit) to `check-change-size.sh` and `gate-ratchet.sh`. A history that only ever pushed leaves no such sign once an agent deletes the remote, its refs and the upstream settings, and that case is not detected locally; CI never takes this path.

## Docs check

Run `bash scripts/check-docs.sh` after the files are written, before the adoption commit. It must exit 0, and the check stays as it is: no change to it and no exclusion.

- `docs/harness.md` is seeded and hash-guarded; do not edit it. It names `docs/architecture.md`, so write that file when the project has none (`documentation-kit.md` Step 2).
- A stack `AGENTS.md` that was copied (the project had none) names paths an adopted project may lack: `src/router.tsx`, `src/components/widgets/`, `src/lib/constants/env.ts` and `.claude/rules/*.md`. Edit each flagged line to the project's real path, or drop the path; `.claude/rules` is not seeded on adopt. A project `AGENTS.md` that only gained the marker needs no edit.
