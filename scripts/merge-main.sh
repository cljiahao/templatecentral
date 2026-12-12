#!/usr/bin/env bash
# scripts/merge-main.sh — merge origin/main into the current branch and regenerate the generated files.
# Usage: bash scripts/merge-main.sh
#
# When: the merge queue runs this only when scripts/merge-ready.sh cannot clear the head PR: a base-fresh rerun
# (close + reopen of the PR) failed, or git reports a conflict. Otherwise the orchestrator merges on READY, with no merge of main.
#
# Why: a merge to main can invalidate the generated golden files of an open PR: the per-path store files under
# tests/golden/files/. Two PRs that change different seeded files touch different store files and merge with no conflict;
# a conflict is only a store file both PRs changed. The merge queue runs this on the head PR just before it merges, in place
# of a manual merge and regen.
# Steps: refuse a dirty tree; git fetch origin; git merge --no-commit origin/main; take main's side of a conflicted store
# file (or drop it when main deleted it; regen recreates what the tree needs); stop with exit 1 and list any other conflicted file, leaving the merge for a human; then run
# regen-golden.sh --write, git add the results and commit. Prints the new HEAD.
# Exit 0 ok, 1 dirty tree, real conflict or a failed step, 2 usage error.
# No other file is generated: tests/golden/fences/ is a deliberate snapshot and stays a human decision.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MSG='chore: merge origin/main, regenerate goldens'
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

real=""
for f in $conflicted; do
  case "$f" in
    tests/golden/files/*.sha256)
      if git checkout --theirs -- "$f" 2> /dev/null && git add -- "$f"; then :
      elif git rm -q -f -- "$f" 2> /dev/null; then :
      else real="$real $f"; fi ;;
    *) real="$real $f" ;;
  esac
done
if [ -n "$real" ]; then
  echo "merge-main: these files conflict and are not generated; resolve them and finish the merge by hand:" >&2
  for f in $real; do echo "  $f" >&2; done
  exit 1
fi

bash scripts/regen-golden.sh --write || { echo "merge-main: regen-golden.sh --write failed; the merge is left open" >&2; exit 1; }
git add -- tests/golden || exit 1

if git rev-parse -q --verify MERGE_HEAD > /dev/null || ! git diff --cached --quiet; then
  git commit -q -m "$MSG" || { echo "merge-main: git commit failed" >&2; exit 1; }
else
  echo "merge-main: already up to date with origin/main; nothing to commit"
fi
git rev-parse HEAD
