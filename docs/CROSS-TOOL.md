# Using Protostar with other agent tools

**Claude Code is Protostar's primary, fully-featured target** — marketplace install plus the
complete in-agent hook harness. This document covers using the skill library from other agent tools
(OpenCode / OpenChamber, OpenAI Codex, Google Antigravity, and any tool implementing the open
Agent-Skills standard). Cross-tool support is strictly additive and never regresses the Claude Code
experience.

## What's portable, and why

Protostar is built on two cross-vendor open standards, so most of it travels unchanged:

| Layer | Portable? | Notes |
|---|---|---|
| **Skills** (`skills/`) | ✅ | [Agent Skills](https://agentskills.io) open standard (`SKILL.md`). The `<skill-dir>` reference form resolves in every compliant tool — each surfaces the skill's base directory at invocation (Claude Code & OpenCode print `Base directory for this skill:`, Codex injects the skill's `(file: …)` path, Antigravity resolves relative paths from the skill root). |
| **`AGENTS.md`** | ✅ | A Linux Foundation / Agentic AI Foundation standard. Read natively by Codex and Antigravity; Claude Code reads it via the `CLAUDE.md = @AGENTS.md` import. |
| **Harness — git/CI half** | ✅ | lefthook git-hooks + gitleaks + the seeded CI workflow fire at commit/CI time for any tool or human. |
| **Harness — in-agent half** | per-tool | `.claude/hooks/` + `settings.json` are Claude Code-specific. Adapters live at [`adapters/opencode/`](../adapters/opencode/), [`adapters/codex/`](../adapters/codex/) and [`adapters/pi/`](../adapters/pi/). |

**The one snag: skill naming.** Protostar's registered skills are named with the
`protostar:` namespace (e.g. `name: protostar:scaffold`) — a Claude Code plugin
convention. The Agent-Skills standard requires `name` to be lowercase-hyphen and to match the skill's
directory name. Run the generator below to produce a tool-agnostic copy with the namespace stripped.

```bash
bash scripts/build-agents-dist.sh
# -> dist/agents-skills/   (skill names == folder names: scaffold, add, migrate, standards, …)
# -> dist/.claude/rules/, dist/.claude-plugin/plugin.json, dist/CHANGELOG.md (plugin-root files the skills read)
```

`dist/` is a gitignored build artifact. Re-run the script after pulling updates.

The scaffold copies its template files with one real script, `scaffold/shared/tc-copy.sh`; `add` and `migrate` leaves run the same script with `TC_PART=leaf TC_LEAF=<add|migrate>/<leaf stem>` to copy the template tree beside the leaf. It finds the template trees next to itself, so it runs the same from the plugin directory and from `dist/agents-skills/`, and it needs only `bash`, `awk`, `find`, `cp`, `cmp` and `comm`.

## Per-tool setup

### OpenCode / OpenChamber

OpenChamber wraps OpenCode, so the same runtime applies. Register the generated skills via
`skills.paths` in `opencode.json` (project `./opencode.json` or global
`~/.config/opencode/opencode.json`):

```json
{
  "$schema": "https://opencode.ai/config.json",
  "skills": { "paths": ["/abs/path/to/protostar/dist/agents-skills"] }
}
```

OpenCode scans the path recursively for `**/SKILL.md`. Alternatively, copy `dist/agents-skills/*`
into `~/.config/opencode/skills/` (global) or a project `.opencode/skills/`. OpenCode also
auto-loads `~/.claude/skills/` and `~/.agents/skills/` if you prefer to stage them there. Restart
OpenCode after changing config — it loads config once at start.

The scaffold's template skills (`next-verify`, `next-migrate`, `vite-verify`, `nest-verify`, `api-verify`, `skill-audit`, `test-consolidate`) ship as `SKILL.md.tmpl`, so
no loader, recursive or not, registers them; the scaffold copy drops the suffix in the project.

### OpenAI Codex

Codex auto-discovers skills under `.agents/skills/` (walking from the cwd up to the repo root),
`~/.agents/skills/` (user), and `/etc/codex/skills/` (admin). Copy or symlink the generated skills
into one of those:

```bash
mkdir -p ~/.agents/skills
cp -R dist/agents-skills/* ~/.agents/skills/
```

Codex reads `AGENTS.md` natively (global `~/.codex/` → repo root → nested, closest-wins). Invoke a
skill explicitly with `/skills` or `$<skill-name>`, or let Codex auto-select by description.

### Google Antigravity

Antigravity discovers skills under a project's `.agents/skills/` and global
`~/.gemini/config/skills/`. Copy the generated skills there:

```bash
mkdir -p .agents/skills
cp -R dist/agents-skills/* .agents/skills/
```

Antigravity reads `AGENTS.md` (applied after `GEMINI.md`). Skills auto-activate by description.

### Any other Agent-Skills tool

Cursor, Gemini CLI, GitHub Copilot, Zed, Amp, Windsurf, and others implement the same standard.
Point the tool at `dist/agents-skills/` (or copy it into the tool's skill directory) and ensure
`AGENTS.md` is present at the project root.

## What you get without Claude Code

A non-Claude-Code user gets the full scaffold logic, the `AGENTS.md` routing/conventions, and the
git-hook + CI enforcement. The in-agent live guards (credential firewall,
secret-file and git-bypass guards, comment feedback after edits, the Stop typecheck and tests gate, session
recovery) are Claude Code hooks. The [OpenCode adapter](../adapters/opencode/README.md) ports only the
secret-file and git-bypass guards. The [Codex](../adapters/codex/README.md) and
[Pi](../adapters/pi/README.md) adapters also port the credential firewall and the Stop gate; neither is proven
live. Each README lists what is not ported.

## Publishing to a registry (maintainer step)

To make the skills installable beyond a git clone, publish `dist/agents-skills/` to an
Agent-Skills registry (e.g. an `agents.toml`/skills-supply index or an open marketplace). This is an
outward-facing, credentialed action — perform it deliberately, not as part of routine CI.
