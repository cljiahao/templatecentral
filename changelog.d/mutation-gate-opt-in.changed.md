- Mutation testing is now opt-in. The seeded harness no longer ships `check-mutation-diff.sh`, its lefthook job, its `gates.txt` row or its CI step, and `verify-harness` no longer requires it.
  `templatecentral:add mutation-testing` now seeds all four, because a full mutation run does not fit the pre-push budget (under 2 minutes).
  Accepted gap: a new project runs no mutation check until that add runs.
