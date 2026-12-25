<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/assets/banner-dark.svg">
  <img src="docs/assets/banner-light.svg" alt="Protostar" width="560">
</picture>

**One prompt. Four stacks. Production-ready every time.**

[![Release](https://img.shields.io/github/v/release/cljiahao/protostar?style=flat-square&sort=semver)](https://github.com/cljiahao/protostar/releases)
[![Validate skills](https://img.shields.io/github/actions/workflow/status/cljiahao/protostar/validate-skills.yml?style=flat-square&label=lint)](https://github.com/cljiahao/protostar/actions/workflows/validate-skills.yml)
[![License](https://img.shields.io/github/license/cljiahao/protostar?style=flat-square)](LICENSE)
[![Claude Code](https://img.shields.io/badge/Claude%20Code-plugin-blueviolet?style=flat-square)](https://github.com/cljiahao/protostar)
[![Stars](https://img.shields.io/github/stars/cljiahao/protostar?style=flat-square&logo=github)](https://github.com/cljiahao/protostar/stargazers)

[Quickstart](#quickstart) · [Stacks](#four-stacks) · [Harness](#every-change-clears-six-checkpoints) · [Skills](#skills) · [Other tools](docs/CROSS-TOOL.md) · [Changelog](CHANGELOG.md)

</div>

<!-- DEMO: Replace this comment block with a GIF once you have a recording.
     Recommended: ~30s clip of Claude responding to "Scaffold a Next.js project at ~/projects/my-app"
     from blank terminal to working app.
     <img src="docs/assets/demo.gif" alt="Protostar demo" width="100%" /> -->

## What it is

Protostar is a Claude Code plugin. Give it one prompt and it generates a working Next.js, Vite + React, FastAPI or NestJS project: install, lint, typecheck, tests, Docker and CI, all wired.

It also seeds a **guard harness** into the project: hooks, git hooks and CI gates that keep the AI agent inside your rules for the life of the project. The guards are plain files in your repo, so they keep running after you uninstall the plugin.

## Quickstart

```bash
claude plugin marketplace add cljiahao/protostar
claude plugin install protostar
```

Then ask Claude:

```
Scaffold a new Next.js project at ~/projects/my-app
```

Claude generates every file, installs dependencies, runs the verification gates and writes `AGENTS.md`. No stack in mind? Say *"scaffold me a new app"*. Claude asks a couple of use-case questions and recommends one of the four.

Update later with `claude plugin update protostar`. This updates the plugin only. In a project it already seeded, ask Claude to run `protostar:migrate` to refresh the harness, then merge any `.protostar-new` files. Refreshing a project that is on 8.0.0 turns its `gate-ratchet` job red: the owner must review the refresh and merge it with the job red ([why](skills/migrate/general/harness-refresh.md)). On Azure the ratchet is the last step of its job, so only that step should be red; in a pipeline you kept, later steps in that job do not run unless the `protostar-gates.yml` include is last.

<!-- BEGIN:rename-upgrade-steps -->
**Installed it as `templatecentral`?** The plugin is now `protostar`, and its skills are `protostar:<skill>`. Run these one at a time, not joined with `&&`:

A marketplace added with a tag or branch (for example `cljiahao/templatecentral#<tag>`) stays on it, so step 3 cannot find `protostar` after step 1 removed the plugin. In that case, skip steps 1 to 3, use the full move below, then do step 4.

1. `claude plugin uninstall templatecentral@templatecentral`. If it says "not found in installed plugins", carry on.
2. `claude plugin marketplace update templatecentral`
3. `claude plugin install protostar@templatecentral`
4. Start a new session. In each project it already scaffolded, run `protostar:migrate` to refresh the harness text.

For a project or local install, add `--scope project` or `--scope local` to steps 1 and 3, and repeat them in each project. For a project install, commit the changed `.claude/settings.json`. If the plugin was disabled, it comes back enabled: run `claude plugin disable protostar@templatecentral`.

Managed settings are not rewritten, so an admin edits them.

**Optional: move fully to the new marketplace name.** Unless your marketplace is on a tag or branch, the steps above are enough. Removing the marketplace also uninstalls its plugins, deletes their saved options and data, and removes the entry from the project's committed `.claude/settings.json`. To move anyway, run these one at a time:

1. `claude plugin marketplace remove templatecentral`
2. `claude plugin marketplace add cljiahao/protostar`
3. `claude plugin install protostar@protostar`

For a project or local install, add `--scope project` or `--scope local` to step 3. When the project itself declares the marketplace, add `--scope project` to step 2 too, or the marketplace is registered in your user settings only. Step 1 cleans only the current project's settings, so other projects keep their old `protostar@templatecentral` entry.
<!-- END:rename-upgrade-steps -->

> **Already have a project?** Ask Claude to run `protostar:migrate`. It adopts the harness, reuses pipelines that already run a check, and keeps your own rules in `.claude/hooks/local/`. A human then reviews and re-blesses the harness hashes; agents never regenerate them.

## Four stacks

| | **Next.js** | **Vite + React** | **FastAPI** | **NestJS** |
|:--|:--|:--|:--|:--|
| Use for | Product UI, SSR, full-stack web | Client-only SPA, dashboards | Python REST / async API | Enterprise TypeScript API |
| Core | App Router, TypeScript | React 19, React Router, TypeScript | FastAPI, Uvicorn, Pydantic v2 | NestJS on Fastify, TypeScript |
| UI / API | shadcn/ui, Tailwind CSS v4 | shadcn/ui, Tailwind CSS v4 | structlog JSON logging | Swagger, nestjs-pino, nestjs-zod |
| Data / forms | TanStack Query, React Hook Form + Zod | TanStack Query, React Hook Form + Zod | Pydantic models | Zod validation |
| Quality | Prettier, ESLint, lefthook, Vitest | Prettier, ESLint, lefthook, Vitest + Testing Library | Ruff, Pyright, pytest + httpx | Prettier, ESLint, lefthook, Vitest + e2e |
| Ships as | Docker | Docker (Nginx) | Docker | Docker |

Every stack also gets the harness, an integrity manifest (`.claude/harness.json`), shared CI gates for GitHub Actions and Azure Pipelines, and `AGENTS.md` + `CLAUDE.md` + `docs/CONSTITUTION.md`. Add more later with `protostar:add`:

`auth` · `database` · `page` · `feature` · `endpoint` · `form` · `integration` · `test` · `logging` · `error-handling` · `pagination` · `mutation-testing` · `ai-security` · `documentation` · `redaction`

Mutation testing is opt-in. A new project does not run it by default: a full mutation run does not fit the pre-push budget (under 2 minutes), so that is an accepted gap until you run `protostar:add mutation-testing`, which seeds the gate script, its lefthook job, its `gates.txt` row and its CI step.

## Why a harness

A `CLAUDE.md` asks the agent to follow rules; nothing makes it comply. Under pressure an agent runs `git commit --no-verify`, sets `HUSKY=0`, or edits the hook that blocked it. After a long session compacts, it forgets the project's invariants. Starter templates ship authentication but no authorization, no dependency audit, and secrets one `Write` away. Protostar replaces the written rules with enforced ones.

## Every change clears six checkpoints

```mermaid
flowchart LR
    P["1 · Prompt<br/>UserPromptSubmit"] --> T["2 · Before tool<br/>PreToolUse"]
    T --> E["3 · After edit<br/>PostToolUse"]
    E --> S["4 · Before stop<br/>Stop"]
    S --> G["5 · Commit and push<br/>git hooks"]
    G --> C["6 · Pull request<br/>CI gates"]
    R(["SessionStart<br/>context recovery"]) -.-> P
```

| # | Checkpoint | What it does |
|:-:|:---|:---|
| 1 | **Prompt** (`UserPromptSubmit`) | Blocks pasted credentials before the model sees them |
| 2 | **Before each tool** (`PreToolUse`) | Secret files refused (best-effort tripwire, shell included) · CI and governance edits ask a human · git hook bypasses blocked |
| 3 | **After each edit** (`PostToolUse`) | Comment-hygiene feedback straight back to the agent (type checking runs at the Stop hook, pre-push and CI) |
| 4 | **Before the agent stops** (`Stop`) | A failing typecheck or test blocks the turn end up to 3 times, then the turn ends marked `UNVERIFIED:` (pre-push and CI stay authoritative) |
| 5 | **Commit and push** (git hooks) | Commit-message format and pre-commit checks; pre-push re-checks the harness hashes |
| 6 | **Pull request** (CI gates) | Secret scan, dependency audit, harness integrity; the dependency audit has no label bypass, and `skip-changelog` and `skip-comment-check` skip only their own gate (`allow-gate-change` likewise waives only the gate-change check) |

**Context recovery** (`SessionStart`) warns when the checkout sits on a protected branch and, after compaction, restates the three universal invariants and points at `docs/CONSTITUTION.md`, so the rules survive long sessions without loading the constitution every time. Checkpoints 5 and 6 run in git and CI, so they still hold when someone works without the agent. The dependency audit is a documented limit: it runs in CI only, not in the local hooks, because it needs network access and checks advisories rather than code quality.

The details, such as how the common bypass spellings are blocked and how upgrades keep your local rules, are in [docs/HARNESS.md](docs/HARNESS.md).

## Proof, not promises

Counts are from the CI run of the 9.0.0 release. The [CHANGELOG](CHANGELOG.md) records the defects they caught.

| Evidence | Result |
|:---|:---|
| Harness kit regression suite (`scripts/test-harness-kit.sh`) | 1635 tests pass |
| OpenCode adapter hook matrix | 157 tests pass |
| Repo guard tests (`scripts/pre-guard.test.sh`) | 131 tests pass |
| Copy script and template trees (`scripts/test-template-copy.sh`) | 1663 tests pass |
| End-to-end sweeps | A real project per stack, built from the skill files: install, format, lint, typecheck, tests with coverage, harness and hook checks all pass |
| Real databases | PostgreSQL 18.3 and MongoDB 8.2 caught that 20 concurrent duplicate sign-ups all succeeded on a fresh Mongo database; now 1 of 20 is stored |

Running the scaffolds, not reading them, has surfaced more than 20 defects, such as anonymous access to `GET /users`, a database connection without TLS and a password hash blocking the event loop. Each is fixed in the skills.

## Skills

Four user-invocable skills:

| Skill | What it does |
|:---|:---|
| `protostar:scaffold` | New Next.js, Vite + React, FastAPI or NestJS project from scratch |
| `protostar:add` | Add a capability (auth, database, tests, pages, endpoints, forms, logging, …) to an existing project |
| `protostar:standards` | Review code quality, naming, validation patterns, drift and full-stack type contracts |
| `protostar:migrate` | Adopt the harness in a project built without Protostar, upgrade to current conventions, switch the DB access layer, or extract a Next.js backend into NestJS / FastAPI |

Three agent utilities, loaded internally and not invoked directly: `test`, `review`, `cleanup`.

## More

<details>
<summary><b>Compared with an ordinary harness</b></summary>

<br>

| Area | Ordinary harness | Protostar |
|:---|:---|:---|
| Rules | `CLAUDE.md` the agent may ignore | Hooks that block, plus invariants restated after compaction |
| Hook bypass | Usually only `--no-verify` | The common bypass spellings |
| Hook tampering | Agent can edit the hook | Edits ask a human; hash drift fails push and CI |
| Secrets | `.gitignore` | Best-effort tripwire: Read/Edit/Write denied in `permissions.deny`, shell access refused by `block-env-access.sh` |
| Done check | The agent's word | Typecheck + the change's tests on `Stop` (pre-push and CI stay authoritative) |
| Dependency audit | Optional, skippable by label | Blocking, every ecosystem, expiring allowlist only |
| Authorization | Left to each developer | Deny-by-default helpers with tests, 404 on ownership |
| Upgrades | Copy and paste, local edits lost | Three-way re-sync; local guards kept |
| CI host | One host per setup | GitHub Actions and Azure Pipelines from one script |

</details>

<details>
<summary><b>Other agent tools (OpenCode, Codex, Antigravity)</b></summary>

<br>

Claude Code is the primary target. The skills follow the open [Agent Skills](https://agentskills.io) and [`AGENTS.md`](https://agents.md) standards, so they also run in other compliant tools. Only the Claude-Code-only in-agent hooks differ, and those stay enforced at commit and CI time.

Other tools need each skill's `name` to match its folder, so generate a copy without the `protostar:` namespace:

```bash
git clone https://github.com/cljiahao/protostar.git
cd protostar
bash scripts/build-agents-dist.sh        # → dist/agents-skills/
```

Then point the tool at `dist/agents-skills`. For OpenCode, add to `opencode.json`:

```json
{
  "$schema": "https://opencode.ai/config.json",
  "skills": { "paths": ["/abs/path/to/protostar/dist/agents-skills"] }
}
```

For Codex or Antigravity, copy the skills into their scan path:

```bash
cp -R dist/agents-skills/* ~/.agents/skills/     # Codex   (or a project ./.agents/skills/)
cp -R dist/agents-skills/* .agents/skills/       # Antigravity (project-local)
```

Restart the tool afterwards. The optional OpenCode guard plugin, OpenChamber / Docker setup and the guard-parity table are in [docs/CROSS-TOOL.md](docs/CROSS-TOOL.md).

</details>

<details>
<summary><b>Repository structure, scheduled loops, adding a skill</b></summary>

<br>

The annotated tree, the two scheduled workflows (`scaffold-verify`, `ecosystem-refresh`) and the steps for adding a skill are in [docs/REPOSITORY.md](docs/REPOSITORY.md). In short: read `skills/CONVENTIONS.md`, use `/tc-write-skill`, then run `bash scripts/lint-skills.sh skills/` and `bash scripts/validate-manifest.sh` before opening a PR. See [CONTRIBUTING.md](CONTRIBUTING.md) for the full guide.

</details>

## Contributing and license

Contributions are welcome, especially new stacks and coverage gaps. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [SECURITY.md](SECURITY.md). Released under the [MIT License](LICENSE). If Protostar saves you setup time, a star helps others find it.

[![Star History Chart](https://api.star-history.com/svg?repos=cljiahao/protostar&type=Date)](https://star-history.com/#cljiahao/protostar&Date)
