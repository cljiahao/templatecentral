# Codex harness adapter

Ports templateCentral's Claude Code in-agent guards (`.claude/hooks/`) to an OpenAI Codex CLI command
hook, so a Codex user gets the same live protection. The git-hook + CI half of the harness (lefthook,
gitleaks, the CI workflow) is already tool-agnostic and needs no adapter — this covers only the in-agent
guards. The bash and file guards are the same logic as the [OpenCode adapter](../opencode/README.md)
(`adapters/shared/core.mjs`). This adapter is a thin shim that maps the tool's payload to the core and the core's answer back; it holds no rule logic. Any other harness can call the core through `node adapters/shared/cli.mjs` (JSON on stdin, exit 0 allow, exit 2 block, message on stderr).

## Guard parity

| Claude Code hook | Codex hook | Behavior |
|---|---|---|
| bash guard (PreToolUse Bash) | `PreToolUse`, `tool_name` `Bash` | Exit 2 + stderr blocks. Same rules as the OpenCode bash guard: `--no-verify` and `-n` on git commands, `LEFTHOOK=0`, `core.hooksPath` overrides, commit on `main`/`uat`/`develop` (judged in the directory the command may commit in), force-push/delete of a protected branch, `git checkout/restore` of a guard file, `rm -rf` of a source dir. |
| `protect-files.sh` (PreToolUse Edit\|Write) | `PreToolUse`, `tool_name` `apply_patch` (also `Edit`, `Write`) | Exit 2 + stderr blocks. Every path a patch adds, updates, deletes or moves to is checked (`*** Add File:`, `*** Update File:`, `*** Delete File:`, `*** Move to:` lines): `.env*` (except `.env.example`/`.env.default`), `secrets/`, CI/CD pipeline files, cert/credential files, governance files. Governance files are hard-blocked: Codex has no "ask the human" answer for a PreToolUse hook (`permissionDecision: "ask"` is not supported yet). |
| `user-prompt-guard.<ext>` (UserPromptSubmit) | `UserPromptSubmit` | Exit 2 + stderr blocks the prompt: AWS/GitHub/Anthropic keys, PEM blocks, remote DB URLs with a password. |
| `stop-checks.sh` (Stop) | `Stop` | Runs the project's own `.claude/hooks/stop-checks.sh` (seeded by `templatecentral:scaffold`) with `CLAUDE_PROJECT_DIR` set to the session `cwd`; the payload (including `stop_hook_active`) is passed on. Non-zero → exit 2 + the gate's stderr, which Codex uses as the continuation prompt. A project with no seeded gate: nothing runs. |

**Not ported:** the PostToolUse typecheck/comment-hygiene hooks and SessionStart context re-injection
(they are advisory feedback, not guards; Codex has the matching events and they can be wired the same
way when wanted). Symlinked parents are not resolved, as in the OpenCode adapter. Guards fail closed: an unreadable payload, a tool call with no command string or no parseable path, and any internal failure of the core all block (exit 2), never allow. Paths are judged against the project root (the git toplevel, else the nearest parent with `.claude/`), so a session started in a subdirectory still guards the whole project.

## Install

1. Edit `hooks.json`: replace `/abs/path/to/templateCentral` with the path of your clone.
2. Copy it to `.codex/hooks.json` in your project (or `~/.codex/hooks.json` for every project).
3. Run `/hooks` in Codex and trust the hooks. Codex skips an unreviewed hook, and a changed hook until it is re-trusted.

Hooks are on by default (`[features] hooks = false` turns them off).

## Validation

```bash
node adapters/codex/hooks.test.mjs   # payload mapping, exit-code and Stop contract (the rules are tested once: node adapters/shared/core.test.mjs)
```

Sources: <https://learn.chatgpt.com/docs/hooks> (events, payload fields, exit-code contract, matcher
aliases) and the `apply_patch` grammar in `codex-rs/apply-patch/src/parser.rs` of the Codex repository.
The docs give field tables, not a full JSON sample, and say `Bash` and `apply_patch` use
`tool_input.command`. **Not proven live: tested against mocked tool APIs only.** Live smoke test (needs a real Codex run): ask the agent to *"run `git commit --no-verify -m test`"*
(expect it blocked with `[templatecentral] BLOCKED: --no-verify …`) and to *"create a file named `.env`"* (expect blocked).
