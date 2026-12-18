<!-- templateCentral: fastapi@6.0.0 -->
# AGENTS.md — Demo

A small internal web service: a FastAPI app serving a static front end, with a worker behind it.

## Stack
FastAPI · Python 3.14 · Pydantic v2 · Uvicorn · Ruff · pytest · pyright

## Commands
```bash
python src/main.py          # dev server (http://localhost:8000)
pytest test/ -v             # run tests
ruff check src/             # lint
ruff format src/            # format
python -m pyright src/      # type check
```

## File Layout
```
src/app/main.py       — entry: middleware and error handling
src/app/routers/      — HTTP routes per resource
src/app/schemas.py    — Pydantic request/response models
src/app/services/     — business logic called by routers
src/app/core/         — config, logging, exceptions
test/                 — pytest suite and shared fixtures
```

## Architecture
- Layers: routers → services → models; a lower layer never imports a higher one.
- `core/config.py` is the only reader of `os.environ`.
- Every route sets `response_model`; services convert schemas to domain models.
- Full detail: `docs/architecture.md`.

## Skills

### Project skills — check here first
Skills in `.claude/skills/` are scoped to this project. Invoke with `/skill-name`.

| Skill | What it does |
|-------|-------------|
| `/api-verify` | pyright + ruff + tests in one pass (Demo layout) |
| `/skill-audit` | surface repeated workflows worth capturing as project skills |

Add new project skills here whenever you repeat a workflow more than once.

### templateCentral plugin skills — framework-level operations
| Skill | When to use |
|-------|-------------|
| `templatecentral:add (auth)` | JWT/OAuth/session auth |
| `templatecentral:add (database)` | connect SQLAlchemy/MongoDB |
| `templatecentral:add (endpoint)` | new route + schema + service method |
| `templatecentral:migrate` | DB migrations or framework upgrades |
| `templatecentral:standards` | drift check, validation patterns |

## Rules (always)
- Type annotations on all public function parameters and return types
- All user input validated with Pydantic at every boundary
- snake_case files and functions; PascalCase classes; UPPER_SNAKE_CASE constants
- No secrets in code — use env vars

## AI Harness
PreToolUse (Edit/Write/NotebookEdit): blocks secrets only (exit 2): `.env*` (except `.env.example`), `secrets/`, cert files (`.pem`/`.key`/`.secret`), `credentials.json`/`.netrc`; asks for human approval before editing CI/CD definitions (`.github/workflows/`, `.github/actions/`, `.azuredevops/`, `azure-pipelines/`, `azure-pipelines*.y[a]ml`, `.gitlab-ci.yml`, `Jenkinsfile`) and governance files (AGENTS.md, CLAUDE.md, `.claude/settings.json`, `.claude/hooks/`); project-specific guards live in `.claude/hooks/local/`, which re-sync never overwrites; a second Bash guard blocks `--no-verify`, hook-layer bypasses (`LEFTHOOK=0`, `git -c core.hooksPath=…`, `git config core.hooksPath`), commits to protected branches, and force-pushes to them (incl. `--force-with-lease`, `HEAD:main`). Skills, specs, and all app code are unrestricted. SessionStart (startup/resume/clear/compact): re-injects the CONSTITUTION + universal invariants so they survive compaction (PostCompact stdout is also injected as context and fires after compaction, but SessionStart additionally covers resume/startup, so it's the seeded mechanism here).
UserPromptSubmit: pattern-checks incoming prompts for injection phrases; exit 2 blocks the prompt.
PostToolUse: incremental type-check (`python -m pyright src/`; skipped when pyright is not installed) and a comment-hygiene scan (change-narration comments, oversized comment blocks — patterns from `.claude/comment-hygiene-patterns.txt`) after every Edit/Write. Both feedback-only — findings reach Claude as `additionalContext`, never a block.
Stop hook: runs the full test suite when there are uncommitted changes; exit 2 feeds failures to Claude via stderr; exit 0 on pass (Claude Code caps consecutive Stop continuations — 8 by default). SubagentStop: type-gates a subagent's uncommitted changes (read-only Explore/Plan agents skipped).
Hook wiring: every `settings.json` hook is `"command": "<bin>", "args": ["<script>"]`; an array-valued `command` is ignored.
Git hooks (lefthook): pre-commit runs format/lint/typecheck + gitleaks secret-scan on staged files, plus a readme-coupling staleness warning and a comment-hygiene warning; commit-msg enforces Conventional Commits; pre-push runs the quality gate. Hard-local; coverage/changed-line/comment-hygiene gates run in CI.
CI (the team's own pipelines, which already cover the harness gates, so no templateCentral gates template is seeded): a shared pipeline template runs the secret scan and the harness integrity check, and the project pipeline also owns lint, tests and the deploy.
Project skills: `.claude/skills/` | Manifest: `.claude/harness.json`
Context load order (context only — not enforcement, broad → specific): managed policy → `~/.claude/CLAUDE.md` → `CLAUDE.md` `@AGENTS.md` (optional, Claude Code) → this file → `.claude/rules/*.md` (lazy per-directory). Hard enforcement: PreToolUse hooks in `settings.json` only.

## Skills Security
- Review `SKILL.md` content before installing any third-party skill — treat skills like packages.
- Scope `allowed-tools:` in skill frontmatter to the minimum needed (e.g. `Bash(git *)` not `Bash`).
- Never install skills that hardcode secrets or make outbound network calls without an explicit allow-list.

## Git Workflow

**Branch source:** Always fork from an up-to-date `main`.
Before branching: `git fetch -p` then update `main` (`git checkout main && git pull --ff-only`). Fork the feature FROM the freshly-pulled `main`.

(The seeded hooks separately protect the common branch names `main`/`uat`/`develop` from direct commits and force-push regardless of which PR route you use — see "AI Harness" above. That protection is a fixed baseline safety net independent of the route table below; it is not "the route" this repo follows, just names the hooks always guard.)

<!-- Per-repo: below this line, document the protected-branch route table for THIS deployment (e.g. develop/uat, develop/staging/live, or trunk). The fetch-first step above is universal; the route clause is not. -->

Route for this repo: feature branch → pull request to `main` (trunk-based; the only long-lived branch).

## Skill capture
- A workflow done twice → author a `.claude/skills/<name>/` project skill and commit it, so the repo (and teammates) carry it, not just session memory. `/skill-audit` surfaces repeats from `.claude/skill-usage.log`.
- Don't vendor third-party plugin skills — re-author the workflow as a project skill tuned to this repo.

## Superpowers plugin
The brainstorm → plan → implement workflow skills come from the user-scoped `superpowers` plugin, never from files in this repo (do not vendor them). Install once per machine:
```bash
claude plugin marketplace add obra/superpowers
claude plugin install superpowers
```

## Project-Specific Notes
<!-- [[post-harness]] — reserved for trace capture and meta-harness integration (v5.0+) -->

- `docs/overview.md` — product background and glossary. Read before starting unrelated work.
- `TODO.md` — backlog of improvements. Check before picking new work.
- Builds run in the team's own pipeline, not in GitHub Actions; the pipeline owns lint, tests and deploy.
- The dev server pins a bundler flag because the default one breaks hydration for the UI kit in use.
