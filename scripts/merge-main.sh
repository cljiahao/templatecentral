#!/usr/bin/env bash
# scripts/merge-main.sh — merge origin/main into the current branch and regenerate the generated files.
# Usage: bash scripts/merge-main.sh
#
# When: the merge queue runs this only when scripts/merge-ready.sh cannot clear the head PR: a base-fresh rerun
# (close + reopen of the PR) failed, or git reports a conflict. Otherwise the orchestrator merges on READY, with no merge of main.
#
# Why: every merge to main invalidates the generated files of each open PR: the 8 tests/golden/*.sha256 files and the
# seeded facts file skills/scaffold/shared/template/scripts/gate-ratchet.facts. The merge queue runs this on the head
# PR just before it merges, in place of a manual merge and regen.
# Steps: refuse a dirty tree; git fetch origin; git merge --no-commit origin/main; take main's side of a conflicted golden
# file or facts file; take main's gate-ratchet.sh when the branch changed it only inside the old seeded-facts block that
# main no longer has (a branch cut before the facts file existed); stop with exit 1 and list any other conflicted file,
# leaving the merge for a human; then run seeded-facts.sh --write and regen-golden.sh --write (in that order: the facts
# file is a manifest file, so the goldens must see it), git add the results and commit. Prints the new HEAD.
# Exit 0 ok, 1 dirty tree, real conflict or a failed step, 2 usage error.
# No other file is generated: tests/golden/fences/ is a deliberate snapshot and stays a human decision.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RATCHET=skills/scaffold/shared/template/scripts/gate-ratchet.sh
FACTS=skills/scaffold/shared/template/scripts/gate-ratchet.facts
MSG='chore: merge origin/main, regenerate goldens and seeded facts'
[ "$#" -eq 0 ] || { echo "merge-main: takes no arguments" >&2; exit 2; }
cd "$REPO_ROOT" || exit 2

if [ -n "$(git status --porcelain)" ]; then
  echo "merge-main: the working tree is not clean; commit or remove the changes first" >&2
  exit 1
fi
git fetch origin || { echo "merge-main: git fetch origin failed" >&2; exit 1; }
merge_out=$(git merge --no-commit --no-ff origin/main 2>&1)
merge_rc=$?
if [ "$merge_rc" -ne 0 ] && ! git rev-parse -q --verify MERGE_HEAD > /dev/null; then
  printf '%s\n' "$merge_out" >&2
  echo "merge-main: git merge origin/main failed with no merge in progress" >&2
  exit 1
fi
conflicted=$(git diff --name-only --diff-filter=U)

# legacy_only: true when the branch changed the ratchet only inside the old seeded-facts block
# (the block main moved to the facts file) and main's copy has no such block.
legacy_only() {
  local base theirs strip='/^# BEGIN seeded-facts/ { skip = 1 } !skip { print } /^# END seeded-facts$/ { skip = 0 }'
  base=$(git merge-base HEAD MERGE_HEAD) || return 1
  git show "MERGE_HEAD:$RATCHET" | grep -q '^# BEGIN seeded-facts' && return 1
  theirs=$(git show "$base:$RATCHET" | awk "$strip") || return 1
  [ "$theirs" = "$(git show "HEAD:$RATCHET" | awk "$strip")" ]
}

real=""
for f in $conflicted; do
  case "$f" in
    tests/golden/*.sha256)
      if git checkout --theirs -- "$f" 2> /dev/null && git add -- "$f"; then :; else real="$real $f"; fi ;;
    "$FACTS")
      if git checkout --theirs -- "$f" 2> /dev/null && git add -- "$f"; then :; else real="$real $f"; fi ;;
    "$RATCHET")
      if legacy_only && git checkout --theirs -- "$f" 2> /dev/null && git add -- "$f"; then
        echo "merge-main: $f was changed here only inside the old seeded-facts block; took main's copy (the facts are regenerated)"
      else
        real="$real $f"
        git checkout -m -- "$f" 2> /dev/null
      fi ;;
    *) real="$real $f" ;;
  esac
done
if [ -n "$real" ]; then
  echo "merge-main: these files conflict and are not generated; resolve them and finish the merge by hand:" >&2
  for f in $real; do echo "  $f" >&2; done
  exit 1
fi

bash scripts/seeded-facts.sh --write || { echo "merge-main: seeded-facts.sh --write failed; the merge is left open" >&2; exit 1; }
bash scripts/regen-golden.sh --write || { echo "merge-main: regen-golden.sh --write failed; the merge is left open" >&2; exit 1; }
git add -- tests/golden "$FACTS" || exit 1

if git rev-parse -q --verify MERGE_HEAD > /dev/null || ! git diff --cached --quiet; then
  git commit -q -m "$MSG" || { echo "merge-main: git commit failed" >&2; exit 1; }
else
  echo "merge-main: already up to date with origin/main; nothing to commit"
fi
git rev-parse HEAD
