<!-- templateCentral: fastapi@6.0.0 -->
# AGENTS.md — Demo

In-house penetration-testing console (authorization testing, policy-aligned): a FastAPI control plane serving a vanilla-JS SPA, with a framework-free scan engine behind it. Deployed to Demo behind the auth-gateway.

## Stack
FastAPI · Python 3.12 (deploy image and local `.venv`) · Pydantic v2 · SQLModel · Uvicorn · pytest · Ruff · pyright
Dependency versions: pinned in `requirements.txt` (runtime) and `requirements-dev.txt` (test/dev, never shipped in the image)

## Commands
```bash
./start.sh                                   # control plane :8000 + demo scan target :9000
cd src && PYTHONPATH="$PWD" ../.venv/bin/python -m pytest -q    # run tests (111; takes ~3 min, scans run live)
.venv/bin/python -m ruff check src/          # lint (after: pip install -r requirements-dev.txt)
.venv/bin/python -m pyright src/             # type check (same install)
```

## File Layout
This project does NOT use the templateCentral `src/api` / `src/models` layout. Do not move code to match it.

```
src/app/main.py         — entry (`app.main:app`): middleware, security headers, error handling, static mount
src/app/routers/        — HTTP routes: auth, targets, engagements, scans
src/app/security.py     — gateway-header identity, RBAC, governance dependencies
src/app/schemas.py      — Pydantic request/response models
src/app/models.py       — SQLModel tables
src/app/core/           — config.py (sole env reader), db.py, crypto.py, jobs.py, clock.py
src/app/engine/         — framework-free scan engine (never imports FastAPI); checks/ holds the @register checks
src/static/             — vanilla-JS SPA, no build step (index.html, app.js, css/, js/)
src/tests/              — pytest suite; src/conftest.py holds shared fixtures
src/demo_target/        — bundled deliberately-weak scan target used by tests (never deploy)
requirements.txt        — runtime deps (the Demo builder installs this only)
requirements-dev.txt    — test/dev deps, kept out of the image by .dockerignore
docker-entrypoint.sh · Dockerfile · .dockerignore — deploy contract (see ARCHITECTURE.md)
ARCHITECTURE.md · DESIGN.md · docs/ — design and compliance docs
```

## Architecture
- Layers: web (`main.py`, `routers/`, `security.py`, `schemas.py`) → `core/` + `models.py`; `engine/` may use `core/` and `models.py` but never imports `fastapi`, `app.main` or `app.routers` (asserted by `src/tests/test_engine_decoupled.py`).
- `core/config.py` is the only reader of `os.environ`; identity comes from Demo gateway headers (no local login).
- A scan runs only under an approved engagement inside its window; the scan client is SSRF-guarded and never issues DELETE.
- Full detail: `ARCHITECTURE.md`.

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
- All user input validated with Pydantic at every boundary; use `response_model` to strip internal fields
- snake_case files/functions/variables; PascalCase classes; UPPER_SNAKE_CASE constants
- No secrets in code — use env vars. NEVER read or commit `src/.Demo_key` or `src/Demo.db` (gitignored)
- Comments explain *why*, not *what* — no commented-out code (Ruff `ERA`), no change-narration (`# was X, now Y`); own-line over trailing. See `templatecentral:standards (code-standards)`

## AI Harness
PreToolUse (Edit/Write/NotebookEdit): blocks secrets only (exit 2): `.env*` (except `.env.example`), `secrets/`, cert files (`.pem`/`.key`/`.secret`), `credentials.json`/`.netrc`; asks for human approval before editing CI/CD definitions (`.github/workflows/`, `.github/actions/`, `.azuredevops/`, `azure-pipelines/`, `azure-pipelines*.y[a]ml`, `.gitlab-ci.yml`, `Jenkinsfile`) and governance files (AGENTS.md, CLAUDE.md, `.claude/settings.json`, `.claude/hooks/`); project-specific guards live in `.claude/hooks/local/`, which re-sync never overwrites; a second Bash guard blocks `--no-verify`, hook-layer bypasses (`LEFTHOOK=0`, `git -c core.hooksPath=…`, `git config core.hooksPath`), commits to protected branches, and force-pushes to them (incl. `--force-with-lease`, `HEAD:main`). Skills, specs, and all app code are unrestricted. SessionStart (startup/resume/clear/compact): re-injects the CONSTITUTION + universal invariants so they survive compaction (PostCompact stdout is also injected as context and fires after compaction, but SessionStart additionally covers resume/startup, so it's the seeded mechanism here).
UserPromptSubmit: pattern-checks incoming prompts for injection phrases; exit 2 blocks the prompt.
PostToolUse: incremental type-check (`python -m pyright src/`; skipped when pyright is not installed) and a comment-hygiene scan (change-narration comments, oversized comment blocks — patterns from `.claude/comment-hygiene-patterns.txt`) after every Edit/Write. Both feedback-only — findings reach Claude as `additionalContext`, never a block.
Stop hook: runs the full test suite when there are uncommitted changes; exit 2 feeds failures to Claude via stderr; exit 0 on pass (Claude Code caps consecutive Stop continuations — 8 by default). SubagentStop: type-gates a subagent's uncommitted changes (read-only Explore/Plan agents skipped).
Hook wiring: every `settings.json` hook is `"command": "<bin>", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/<script>"]` — an array-valued `command` is silently ignored by Claude Code.
Git hooks (lefthook): pre-commit runs format/lint/typecheck + gitleaks secret-scan on staged files, plus a readme-coupling staleness warning and a comment-hygiene warning; commit-msg enforces Conventional Commits; pre-push runs the quality gate. Hard-local; coverage/changed-line/comment-hygiene gates run in CI.
CI (GitHub Actions `.github/workflows/ci.yml`, or on the CI host either the project's own pipelines — skipping the seed only when they already run gitleaks, the harness check and a dependency audit — or the `azure-pipelines/templatecentral-gates.yml` steps template included from the PR pipeline, which a fresh scaffold seeds as `azure-pipelines.yml`): the harness integrity check plus `.claude/ci-gates.sh` gates — a gitleaks secret scan (the PR's commits; full history off-PR) via the checksum-verified MIT CLI, a changelog-touched check, a readme-freshness check, and a comment-hygiene check on added lines (bypass labels `skip-changelog` / `skip-readme-check` / `skip-comment-check`; on Azure, queue with variable `LABELS`), and a dependency-audit gate (`deps`: fails on high/critical advisories, no label bypass; the only suppression is the expiring allowlist `.claude/dep-audit-allow.txt`). GitHub also gates changed-line coverage (`diff-cover` ≥80%) and lockfile-in-sync (`--frozen-lockfile`); on Azure the pipeline that includes the template owns those steps (the seeded `azure-pipelines.yml` runs both).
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

Route for this repo: feature branch → pull request to `main` on the CI host (trunk-based; the only long-lived remote branch is `main`).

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
<!-- [[post-harness]] — reserved for meta-harness integration (see FUTURE.md) -->
- **Non-standard layout:** app code is `src/app/`, not `src/api/`. The kit's per-stack commands were adapted: tests run as `cd src && PYTHONPATH="$PWD" ../.venv/bin/python -m pytest -q` (never `pytest test/`).
- **Venv:** `.venv/bin/activate` hard-codes a stale `VIRTUAL_ENV` path, so hooks and git hooks call `.venv/bin/python` directly instead of sourcing it.
- **pyright / ruff:** declared in `requirements-dev.txt` but not installed in the current venv. Hooks and lefthook commands skip with a printed note when they are missing; install them to enforce lint and typecheck locally.
- **CI host is the CI host** (never create `.github/`). The gates template `azure-pipelines/templatecentral-gates.yml` is seeded but NOT yet included from `azure-pipelines/azure-pipelines.yaml`; see `HARNESS_NOTES.md`.
- **Secrets guard (local hook):** the canonical `protect-files.sh` does not match `.Demo_key` or `*.db`, so `.claude/hooks/local/protect-Demo-secrets.sh` hard-blocks writes to them and `settings.json` denies reading them.
- **Comment lint:** Ruff `ERA`, `PGH003`, `PGH004`, `RUF100`, `TD005` are configured in `pyproject.toml`; the file is excluded from the image via `.dockerignore`.
- **Per-folder READMEs** cover `src/**` only (not `.claude/`, `docs/`, `azure-pipelines/`). Adaptation rulings and audit trail: `HARNESS_NOTES.md`.
