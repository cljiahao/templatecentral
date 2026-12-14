# Pi harness adapter

Ports templateCentral's Claude Code in-agent guards (`.claude/hooks/`) to a [Pi](https://pi.dev)
coding-agent extension. The git-hook + CI half of the harness is already tool-agnostic and needs no
adapter. The bash and file guards are the same logic as the [OpenCode adapter](../opencode/README.md)
(`adapters/shared/core.mjs`). This adapter is a thin shim that maps the tool's payload to the core and the core's answer back; it holds no rule logic. Any other harness can call the core through `node adapters/shared/cli.mjs` (JSON on stdin, exit 0 allow, exit 2 block, message on stderr).

## Guard parity

| Claude Code hook | Pi event | Behavior |
|---|---|---|
| bash guard (PreToolUse Bash) | `tool_call` (`bash`) | Returns `{ block: true, reason }`. Same rules as the OpenCode bash guard: `--no-verify` and `-n` on git commands, `LEFTHOOK=0`, `core.hooksPath` overrides, commit on `main`/`uat`/`develop`, force-push/delete of a protected branch, `git checkout/restore` of a guard file, `rm -rf` of a source dir. Branch lookups run through `pi.exec`. |
| `protect-files.sh` (PreToolUse Edit\|Write) | `tool_call` (`write`, `edit`) | Returns `{ block: true, reason }` on the tool's `path`: `.env*` (except `.env.example`/`.env.default`), `secrets/`, CI/CD pipeline files, cert/credential files, governance files. Governance files are hard-blocked rather than asked about, as in the OpenCode adapter. |
| `user-prompt-guard.<ext>` (UserPromptSubmit) | `input` | Returns `{ action: "handled" }`, which skips the agent: nothing reaches the model. Covers AWS/GitHub/Anthropic keys, PEM blocks, remote DB URLs with a password. The reason is shown with `ctx.ui.notify` when the UI offers it. |
| `stop-checks.sh` (Stop) | `agent_before_settle` | Runs the project's own `.claude/hooks/stop-checks.sh` (seeded by `templatecentral:scaffold`). On failure it appends a `custom_message` with the gate's output and returns `continue: true`, so the agent fixes the failure. It passes `stop_hook_active` on the next settle, so a gate that keeps failing cannot loop the agent. A project with no seeded gate: nothing runs. |

**Not ported:** the PostToolUse typecheck/comment-hygiene hooks and SessionStart context re-injection
(advisory feedback, not guards). Pi has no per-call "ask the human" answer for a blocked tool in print
and JSON modes (`ctx.hasUI` is false there), so a block is a block. Guards fail closed: a `bash` call with no command string, a `write`/`edit` with no path, and any internal failure all block. Paths are judged against the project root (the git toplevel, else the nearest parent with `.claude/`), so a session in a subdirectory still guards the whole project. Symlinked parents are not resolved.

## Install

Pi loads extensions from `~/.pi/agent/extensions/` (global) and `.pi/extensions/` (project, once the
project is trusted). The extension imports `../shared/core.mjs`, so load it from the clone rather
than copying `index.js` alone:

- try it once: `pi -e /abs/path/to/templateCentral/adapters/pi/index.js`
- keep it: add the path to the `"extensions"` list in Pi's `settings.json`.

Restart Pi after changing the list.

## Validation

```bash
node adapters/pi/hooks.test.mjs   # event mapping, input, stop-gate and loading contract (the rules are tested once: node adapters/shared/core.test.mjs)
```

Sources: the Pi extensions guide (`packages/coding-agent/docs/extensions.md` in
<https://github.com/earendil-works/pi>: `tool_call` block shape, `input` actions, `agent_before_settle`,
`pi.exec`, loading) and the `write`/`edit` tool schemas in `packages/coding-agent/src/core/tools/`
(`path` is the file argument). The guide does not show the `write`/`edit` `event.input` inside a
`tool_call` handler; the adapter relies on the tool schemas and also accepts `file_path`/`filePath`.
**Not proven live: tested against mocked tool APIs only.** Live smoke test (needs a real Pi run): ask the agent to *"run `git commit --no-verify -m test`"* (expect it blocked) and to *"create a file named `.env`"* (expect blocked).
