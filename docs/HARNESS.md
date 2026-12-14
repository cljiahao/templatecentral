# Harness details

What the guard harness does that an ordinary setup does not. Back to the [README](../README.md).

The value is in the details an ordinary setup gets wrong. Most rows began as a failure found in real use.

| Detail | What templatecentral does | Why it matters |
|:---|:---|:---|
| Branch guard reads the right folder | `block-no-verify.sh` no longer judges branches; commits and pushes to `main`, `uat` and `develop` are left to the PR flow and CI. | A small hook stays readable and fast; a long text parser grows holes and false blocks. |
| The common bypass spellings are blocked | `block-no-verify.sh` blocks `git commit`/`git push` with `--no-verify`, `-n` on commit (also in a cluster such as `-an`), `git -c core.hooksPath=…`, `git config core.hooksPath` and `LEFTHOOK=0` / `LEFTHOOK_SKIP` / `LEFTHOOK_EXCLUDE` as an env prefix. Its header lists what it does not catch (quoted text, aliases, `sh -c`, eval, heredocs). | It stops an agent weakening the gates by accident; it is not a boundary against a determined user, and lefthook plus CI are the backstop. |
| Secrets refused, governance asked | `protect-files.sh` refuses edits to `.env*`, `secrets/` and cert files, and asks a human before edits to `AGENTS.md`, the constitution, hooks, settings, CI and the audit allowlist. Paths are matched as written (a leading `./` and the project root are cut off), so a path that goes around a protected name, such as `src/../.github/…` or a symlinked parent, is not caught. | A hard block on CI files also blocks the approved edit; an ask keeps a human in the loop without stopping the work. |
| Shell access to `.env` refused | `block-env-access.sh` (PreToolUse, Bash) refuses a command that names `.env`, `.env.<name>` or `.envrc` as a read argument or a write target, even when the file does not exist yet, so `cp .env.example .env` is refused and the user creates `.env` themself. `.env.example`, `.env.sample`, `.env.template` and `.env.default[s]` pass. Settings also deny Read, Edit and Write on the secret variants. | Read deny rules never gated the shell. It is a best-effort tripwire, not a sandbox: it does not catch variable or glob indirection, eval, an interpreter that opens the file, a tool that loads `.env` itself (dotenv, docker compose) or a symlink under another name. |
| Tamper detection | `verify-harness.sh` recomputes every enforcement file's hash against `.claude/harness.json` on pre-push and in CI. | If the agent edits a hook to get past it, the next push or PR fails. |
| Upgrades keep local rules | `.claude/.harness-base/` stores the last-seeded bytes, so `migrate` does a three-way re-sync. Project rules in `.claude/hooks/local/` are never touched. | Take upstream security fixes without losing your own guards. |
| Gates fail closed | CI gates fail when a tool is missing, the base branch is missing, output cannot be parsed, or an audit covered nothing. | A gate that passes when it cannot run is no gate. |
| Dependency audit with no bypass | Audits every `pnpm-lock.yaml`, `uv.lock` and `requirements*.txt` for advisories of any severity, production and dev dependencies. Exceptions live only in `.claude/dep-audit-allow.txt` with a reason and an expiry at most 90 days out; an entry that matches no advisory fails as stale; package-manager ignore lists are rejected. | Suppressions cannot pile up silently or hide where the gate cannot see them. |
| Authorization denies by default | `add auth` ships role and ownership helpers per stack (`require_roles` / `ensure_owner`, `@Roles` + `RolesGuard` / `assertOwner`, `hasRole` / `isOwner`) with tests. Roles come from the database, never the token; another user's record returns 404. | Revoking a role takes effect on the next request, and record ids cannot be probed. |
| Done means tests pass | The `Stop` hook typechecks and runs the tests of the change (related tests only when provably sound, else the full suite; pre-push and CI stay authoritative) ; a failure sends the agent back to fix it. | "Done" is checked, not claimed. |
| Same rules on any host | One `ci-gates.sh` serves GitHub Actions and Azure Pipelines; pipelines that already run a check are reused, not duplicated. | No dead pipeline files, one source of truth for reviewers. |
| Keeps enforcing without the plugin | The guards are files in your repo, not part of the plugin. | Uninstalling the plugin does not switch the rules off. |

## Extra evidence

| Evidence | Result |
|:---|:---|
| Branch-guard rewrite | Checked against the previous hook over 248 command × folder combinations; nothing it blocked became allowed |
| Dependency audit with real tools | pnpm, pip-audit and uv: clean scaffolds pass; a known advisory such as `lodash: GHSA-35jh-r3h4-6jhm (high)` fails and is named |

The full list of results is in the [CHANGELOG](../CHANGELOG.md).
