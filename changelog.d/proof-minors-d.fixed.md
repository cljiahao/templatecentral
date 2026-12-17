- `harness-refresh` no longer lists the stack-written `scripts/export-openapi.*` as GONE, and keeps a CONSTITUTION whose `[Fill in:]` lines you filled in (no `--keep` needed).
  A fresh scaffold is now a refresh no-op: the vite-react eslint config already covers `.js`/`.mjs` complexity, and the fastapi `pyrightconfig.json` already carries the seeded exclude list.
  The seeded `post-edit-comment-check` flags `TODO(JIRA-123)`, `user-prompt-guard` blocks a `password: <8+ characters with a digit>` assignment, and the FastAPI scaffold guide sets the project name and version in `.env.example`.
  `docs/harness.md` documents that pre-commit does not typecheck and how to clear stale `.next/types` or `dist/`.
