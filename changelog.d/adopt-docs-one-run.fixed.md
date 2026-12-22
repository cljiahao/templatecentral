- `migrate` adopt: one `--gate-baseline` run no longer records docs findings for a manifest or codemap that adoption writes afterwards, so no later prune is needed. The printed follow-up `--gate-baseline` command now passes the project's `--route`.
- `migrate` `--gate-baseline`: a run that leaves a gate unrecorded (for example its tool is not
  installed yet) now lists each one under NEXT with the command that records it, and no longer prints
  the plain commit line.
- Gate baseline: a configured but not installed ruff is reported as not recorded instead of
  being skipped, and `bundle-size` is skipped on a project that is not a Next.js or Vite app.
- `migrate` refresh: a test count that stays at `min_tests 1` is no longer reported as raised.
