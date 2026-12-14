# OpenCode harness adapter

Ports templateCentral's Claude Code in-agent guards (`.claude/hooks/`) to an OpenCode plugin, a thin shim over the tool-neutral guard core in `adapters/shared/core.mjs` (rules live there, once), so an
OpenCode / OpenChamber user gets the same live protection. The git-hook + CI half of the harness
(lefthook, gitleaks, the CI workflow) is already tool-agnostic and needs no adapter — this covers
only the in-agent guards.

## Guard parity

| Claude Code hook | OpenCode hook | Behavior |
|---|---|---|
| bash guard, an analogue of the seeded `block-no-verify.sh` (PreToolUse Bash) but broader and not a port of it | `tool.execute.before` (bash) | Hard-block (throws), evaluated per chained command (`&&`, `;`, `\|`, `bash -c "…"`, heredoc bodies ignored): `--no-verify` on commit/push/merge/rebase/etc., `-n` as a `git commit` flag only, `LEFTHOOK=0`/`LEFTHOOK_EXCLUDE`, `core.hooksPath` overrides (`-c`, `git config`, `GIT_CONFIG_*`), `--no-verify` aliases, commit on `main`/`uat`/`develop` (any directory the command may commit in counts — the tool's `workdir`/`cwd` arg plus each literal `cd`/`pushd`/`env -C`/`sudo -D` target anywhere before `git`, with `git -C` applied; anything not resolvable exactly — a variable, `$(…)`, `~`, `cd -`, `popd`, `eval`, `CDPATH`, `GIT_DIR`/`--git-dir` — also judges the project root), force-push/delete of a protected branch (`--force`, `--force-with-lease`, `-f`, `+ref`, `:ref`, `HEAD:main`), `git checkout/restore` of a guard file, `rm -rf` of a source dir. |
| `protect-files.sh` (PreToolUse Edit\|Write) | `tool.execute.before` (edit/write) | Hard-block (throws), case-insensitive on a normalised project-relative path: `.env*` (except `.env.example`/`.env.default`), `secrets/`/`.secrets/`, CI/CD pipeline files, cert/credential files, and governance files (`AGENTS.md`, `CLAUDE.md`, `docs/CONSTITUTION.md`, `.claude/settings*.json`, `.claude/hooks/`, `.claude/agents/`, `.mcp.json`, harness baseline/verifier, `Dockerfile`, `lefthook.yml`, `.lefthook/`, `.gitleaks.toml`). Unlike the CC hook, symlinked parents are not resolved. |
| `user-prompt-guard.<ext>` (UserPromptSubmit) | **Not ported** | **Claude-Code-only — no OpenCode equivalent shipped.** The inline-credential guard (OWASP LLM02: AWS/GitHub/Anthropic keys, PEM blocks, DB URLs) that Claude Code runs on every incoming prompt is **not** available in this adapter. OpenCode users get none of that prompt-level protection today — don't assume parity here. |

**Not ported** (no clean OpenCode equivalent yet): the `user-prompt-guard` credential guard
(see table above), the Stop test-gate (`stop-checks.sh`), and SessionStart
context re-injection. OpenCode has no blocking `UserPromptSubmit`-equivalent or end-of-turn plugin
hook; the test-gate stays enforced at commit/CI time via lefthook + the CI workflow. If OpenCode adds
a blocking prompt-submit or session-idle/turn-end hook, port `user-prompt-guard` and wire the test
command in the `event` handler.

> **Difference from Claude Code:** the CC `protect-files` hook raises a soft *"ask the human"* prompt
> for governance files. OpenCode plugins can't raise that prompt mid-tool, so this adapter
> **hard-blocks** governance-file edits with a "confirm and re-run intentionally" message. Adjust to
> your team's preference if you want a softer gate (e.g. an allowlist env var).

## Install

Add to `opencode.json` (project `./opencode.json` or global `~/.config/opencode/opencode.json`):

```json
{
  "$schema": "https://opencode.ai/config.json",
  "plugin": ["/abs/path/to/templateCentral/adapters/opencode/templatecentral.plugin.js"]
}
```

The plugin is a thin shim over the shared guard core (`adapters/shared/core.mjs`) and imports it by relative path,
so it must load from a clone of templateCentral. Copying `templatecentral.plugin.js` alone into `.opencode/plugins/`
no longer works: copy the whole `adapters/` folder instead and point `plugin` at the copied file. OpenCode loads config
once at startup — **restart OpenCode after installing.**
