- Seeded `user-prompt-guard` (both runtimes) now blocks when stdin is not a JSON object with a string `prompt`, instead of failing open.
  The Claude Code `block-no-verify.sh` and the shared adapter core now block the same env names: `LEFTHOOK=0`, `LEFTHOOK_SKIP`, `LEFTHOOK_EXCLUDE`, `GIT_CONFIG_COUNT`, `GIT_CONFIG_PARAMETERS`.
  `ci-gates.sh diffcover` skips with a note when no base ref is fetchable locally (still fails in CI), and the nestjs `contract` gate says "Run pnpm build" when `dist/` is missing or stale.
