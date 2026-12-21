#!/usr/bin/env bash
# Merge-safety check: local HEAD, the commit you verified and reviewed, and the remote branch head must be the same commit.
# Usage: bash scripts/check-head-match.sh <verified-sha> [remote] [branch]    remote defaults to origin, branch to the current branch.
# Git only: no gh, no token, no host API, so it works on GitHub, Azure DevOps or any git host. Run it right before the merge.
# Exit: 0 all three match; 1 a mismatch or a branch missing on the remote (the line says which); 2 a setup or usage error (not a full 40-hex sha, no branch to check, local HEAD unreadable, remote unreachable or answering oddly).
# GIT_TERMINAL_PROMPT=0: a remote that needs a credential fails at once instead of waiting on a prompt.
# Fails closed: a short or upper-case sha is a usage error, never expanded; a remote that cannot be read is a failure, never a pass.
# Not caught: a push to the branch between this check and the merge call. Use the host's head-matched merge option when it has one (GitHub: gh pr merge --match-head-commit <sha>).
set -uo pipefail
export LC_ALL=C

usage() { echo "usage: check-head-match.sh <full 40-hex verified sha> [remote] [branch]" >&2; exit 2; }

[[ $# -ge 1 && $# -le 3 ]] || usage
VERIFIED="$1"
REMOTE="${2:-origin}"
[[ "$VERIFIED" =~ ^[0-9a-f]{40}$ ]] || { echo "verified sha must be 40 lower-case hex characters (a short sha is refused): $VERIFIED" >&2; exit 2; }

BRANCH="${3:-}"
if [[ -z "$BRANCH" ]]; then
  BRANCH=$(git symbolic-ref --quiet --short HEAD 2> /dev/null) || BRANCH=""
  [[ -n "$BRANCH" ]] || { echo "detached HEAD: name the branch as the third argument" >&2; exit 2; }
fi
[[ "$BRANCH" != -* ]] || usage

LOCAL=$(git rev-parse --verify --quiet "HEAD^{commit}" 2> /dev/null) || { echo "FAIL: cannot read local HEAD"; exit 2; }
[[ "$LOCAL" =~ ^[0-9a-f]{40}$ ]] || { echo "FAIL: local HEAD is not a 40-hex sha (sha256 repository?): $LOCAL"; exit 2; }

LS=$(GIT_TERMINAL_PROMPT=0 git ls-remote --exit-code -- "$REMOTE" "refs/heads/$BRANCH" 2> /dev/null)
rc=$?
if [[ $rc -ne 0 ]]; then
  if [[ $rc -eq 2 ]]; then echo "FAIL: branch $BRANCH is missing on remote $REMOTE. Fix: push it first (git push -u $REMOTE $BRANCH), then verify that head."; exit 1; fi
  echo "FAIL: remote $REMOTE is unreachable or unreadable (git ls-remote exit $rc). Fix: check the remote name and your access (git remote -v), then run again."
  exit 2
fi
# Exactly one line: "<sha><TAB>refs/heads/<branch>".
tab=$(printf '\t')
REMOTE_SHA="${LS%%"$tab"*}"
[[ "$LS" != *$'\n'* && "$LS" == "${REMOTE_SHA}${tab}refs/heads/${BRANCH}" && "$REMOTE_SHA" =~ ^[0-9a-f]{40}$ ]] || { echo "FAIL: remote $REMOTE answered with no single head for $BRANCH"; exit 2; }

bad=0
if [[ "$LOCAL" != "$VERIFIED" ]]; then echo "MISMATCH: local HEAD $LOCAL != verified $VERIFIED"; bad=1; fi
if [[ "$REMOTE_SHA" != "$VERIFIED" ]]; then echo "MISMATCH: remote $REMOTE/$BRANCH $REMOTE_SHA != verified $VERIFIED"; bad=1; fi
if [[ "$LOCAL" != "$REMOTE_SHA" ]]; then echo "MISMATCH: local HEAD $LOCAL != remote $REMOTE/$BRANCH $REMOTE_SHA"; bad=1; fi
if [[ $bad -ne 0 ]]; then echo "Fix: make local HEAD, the verified sha and the remote head the same commit: push, or verify again on the current HEAD."; exit 1; fi
echo "OK: local HEAD, verified sha and $REMOTE/$BRANCH are all $VERIFIED"
