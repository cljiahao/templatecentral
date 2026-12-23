- Upgrading from 8.0.0 to 8.1.0: the harness refresh is refused on all four stacks, before the
  push and in CI, with `WEAKENED .claude/gates.txt: gate row removed:` for
  `comments|-|ci-gates.sh comments` and `commentshape|scripts/check-comments.sh|ci-gates.sh commentshape`.
  This is expected: the new row `comments|scripts/check-comments.sh|ci-gates.sh comments` runs both
  checks. Do not put the old rows back; `allow-gate-change` cannot waive it. Land it by owner review,
  as the harness refresh guide describes.
