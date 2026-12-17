- `harness-refresh --apply` now prints the steps the first commit needs in the order a user can follow without a refusal.
  The `--gate-baseline` run comes before the commit, because the pre-commit docs-check refuses it until the baseline exists.
  Stale `.env.example` names that the refresh lists but never deletes come first, because the seeded env-example check has no baseline and refuses the commit while they stay; a new stale name is still refused.
