<!-- ref: migrate/general/format-base.md
     loaded-by: migrate/general/implementation.md, migrate/general/harness-refresh.md
     prereq: Before anything is written, on an adoption or on a refresh whose format check fails. Do not invoke this file directly — it is loaded at runtime by the templatecentral:migrate skill. -->
# Format on the base first

Do this before any other adoption step, before Phase 3 A step 1 of an adoption, and before the `--apply` of a refresh. The seeded format check (`prettier --check .`, `ruff format --check`) has no baseline, and inside the adoption pull request the comments gate and diff-cover judge every reformatted line as changed. So the formatting lands on the base in a pull request that holds only formatting, and the adoption branch is cut after it. A project that already passes the check, or whose run below changes nothing, skips this section.

1. Cut a formatting branch from the base with a clean tree.
2. TypeScript stacks: install what the project has, without changing its lockfile (`pnpm install --frozen-lockfile`, or the frozen install of the package manager it uses). Then format with an ignore list that keeps lockfiles and build output out: the project's `.prettierignore`, or the stack's when it has none (the one adoption writes). A project without prettier uses `pnpm dlx prettier@<range>` (the range `template/package.json` holds) in place of `pnpm exec prettier`.
   ```bash
   ig=.prettierignore; [ -f "$ig" ] || ig="<skill-dir>/../scaffold/<stack>/template/.prettierignore"; tmp=$(mktemp ./.tc-format-ignore.XXXXXX) && { for f in .gitignore "$ig"; do [ -f "$f" ] && { cat "$f"; echo; }; done; printf '%s\n' pnpm-lock.yaml package-lock.json npm-shrinkwrap.json yarn.lock bun.lock '.tc-format-ignore.*'; } > "$tmp" && pnpm exec prettier --ignore-path "$tmp" --write .; rm -f "$tmp"
   ```
3. fastapi: use the project's `ruff`. A project without it uses `uvx --from '<spec>' ruff` in place of `ruff`, where `<spec>` is the `ruff` line of `<skill-dir>/../scaffold/fastapi/template/requirements-dev.txt`. Format the paths CI checks, from the project root (with no test folder the script prints one line and only `src/` is formatted; app code that adoption will move into `src/` is named here too):
   ```bash
   ruff format src/ $(bash <skill-dir>/../scaffold/shared/template-py/scripts/py-test-dirs.sh)
   ```
   When the project sets neither `target-version` nor `requires-python`, add `--target-version py3<minor>` for the Python it runs (its Dockerfile or CI image): a newer value rewrites code into syntax that Python cannot run, such as `except A, B:` before 3.14. When it sets no `line-length`, ruff's default 88 is the template's. fastapi step 7 of `adopt-install.md` writes the same values. Change no file but the formatted sources.
4. Commit only the formatting: a reformatted `package.json` or config file belongs in it (`prettier --check .` reads those too), but no lockfile changes, and no dependency or setting changes (read `git diff` to confirm), and ask the user to merge it into the base branch before the adoption pull request is opened (for a refresh, before `--apply`). Stop until it is merged. Then update the base and cut the adoption branch from it (for a refresh, the refresh branch), so nothing needs a rebase.
