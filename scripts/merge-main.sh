#!/usr/bin/env bash
# scripts/merge-main.sh — merge origin/main into the current branch and regenerate the generated files.
# Usage: bash scripts/merge-main.sh
#
# Why: every merge to main invalidates the generated files of each open PR: the 8 tests/golden/*.sha256 files and the
# seeded-facts table inside skills/scaffold/shared/template/scripts/gate-ratchet.sh. The merge queue runs this on the head
# PR just before it merges, in place of a manual merge and regen.
# Steps: refuse a dirty tree; git fetch origin; git merge --no-commit origin/main; take main's side of a conflicted golden
# file; resolve a gate-ratchet.sh conflict only when every hunk lies between the seeded-facts BEGIN and END markers (main's
# side); stop with exit 1 and list any other conflicted file, leaving the merge for a human; then run
# seeded-facts.sh --write and regen-golden.sh --write (in that order: the goldens hash gate-ratchet.sh), git add the
# results and commit. Prints the new HEAD. Exit 0 ok, 1 dirty tree, real conflict or a failed step, 2 usage error.
# No other file is generated: tests/golden/fences/ is a deliberate snapshot and stays a human decision.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RATCHET=skills/scaffold/shared/template/scripts/gate-ratchet.sh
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

# resolve_ratchet: keeps main's side of every conflict hunk of the ratchet; fails when a hunk is outside the seeded-facts table.
resolve_ratchet() {
  awk '
    /^<<<<<<< / { if (!inreg || conf) bad = 1; conf = 1; side = 1; next }
    /^=======$/ && conf { side = 2; next }
    /^>>>>>>> / && conf { conf = 0; side = 0; next }
    conf && /^# (BEGIN|END) seeded-facts/ { bad = 1 }
    !conf && /^# BEGIN seeded-facts/ { inreg = 1 }
    !conf && /^# END seeded-facts/ { inreg = 0 }
    conf && side == 1 { next }
    { print }
    END { exit bad || conf ? 1 : 0 }
  ' "$1" > "$1.merge-main" || { rm -f "$1.merge-main"; return 1; }
  mv "$1.merge-main" "$1"
}

real=""
for f in $conflicted; do
  case "$f" in
    tests/golden/*.sha256)
      if git checkout --theirs -- "$f" 2> /dev/null && git add -- "$f"; then :; else real="$real $f"; fi ;;
    "$RATCHET")
      if grep -q '^<<<<<<< ' "$f" && resolve_ratchet "$f" && git add -- "$f"; then echo "merge-main: $f conflicted inside the seeded-facts table; took main's side (edits of this branch there are regenerated)";  else real="$real $f"; git checkout -m -- "$f" 2> /dev/null; fi ;;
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
git add -- tests/golden "$RATCHET" || exit 1

if git rev-parse -q --verify MERGE_HEAD > /dev/null || ! git diff --cached --quiet; then
  git commit -q -m "$MSG" || { echo "merge-main: git commit failed" >&2; exit 1; }
else
  echo "merge-main: already up to date with origin/main; nothing to commit"
fi
git rev-parse HEAD
