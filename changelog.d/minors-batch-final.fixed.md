- Seeded gates: setup errors in `scan-secrets.sh`, `check-head-match.sh` and `check-env-example.sh` exit 2 (check failed stays 1) and the Exit codes table in `docs/harness.md` says so.
  `check-docs.sh` and `ci-gates.sh` failure messages name the cause and the fix.
  `check-red-on-base.sh` uses `resolve_base`, its Python test patterns no longer match fixtures and its probes no longer pin `PATH`.
  The Stop hook treats a directory at `.git/tc-stop-count` as a missing count, `verify-harness.sh` reads the manifest like `remove-harness.sh`, the `duplicate-tests` comment in both `lefthook.yml` files is correct and the Vite + React `AGENTS.md` names `pnpm preview` again within its byte budget.
