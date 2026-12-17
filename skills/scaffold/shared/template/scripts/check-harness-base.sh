#!/usr/bin/env bash
# Pre-push harness base check: check-harness-base.sh
# The enforcement files must equal the merge base with the remote default branch, else on a first push the commit that first added .claude/harness.json.
# The checker is read from that commit with git show, so a commit that replaces .claude/verify-harness.sh cannot judge itself.
# lefthook runs this as a pre-push script entry (lefthook.yml, scripts:), not a command: lefthook skips every pre-push command when the push adds or changes no file, so a push that only deletes a hook script would reach no check. A script entry always runs, and a listed script that is missing fails the push.
# Limits: git push --no-verify skips pre-push (the block-no-verify hook refuses it for the agent, and CI still refuses the same change); deleting lefthook.yml itself leaves lefthook nothing to run (CI refuses it).
# A base without the checker (a migrated project) is skipped with one line. Exit 0 clean, 1 drift, 2 the base cannot be read.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
b=$(git merge-base HEAD refs/remotes/origin/HEAD 2> /dev/null || git merge-base HEAD refs/remotes/origin/main 2> /dev/null || git merge-base HEAD refs/remotes/origin/master 2> /dev/null || git log --diff-filter=A --format=%H --reverse -- .claude/harness.json | sed -n 1p)
[ -n "$b" ] || b=HEAD
if git cat-file -e "$b:.claude/verify-harness.sh" 2> /dev/null; then
  git show "$b:.claude/verify-harness.sh" | bash -s -- --base auto
else
  echo "harness base check skipped: base has no verify-harness.sh"
fi
