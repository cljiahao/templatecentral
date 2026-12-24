#!/usr/bin/env bash
# Pre-push harness base check: check-harness-base.sh
# The enforcement files must equal the merge base with the remote default branch, else on a first push the commit that first added .claude/harness.json.
# The checker is read from that commit with git show, so a commit that replaces .claude/verify-harness.sh cannot judge itself.
# lefthook runs this as a pre-push script job (lefthook.yml, jobs:), not a command: lefthook skips every pre-push command when the push adds or changes no file, so a push that only deletes a hook script would reach no check. A script entry always runs, and a listed script that is missing fails the push.
# Limits: git push --no-verify skips pre-push (the block-no-verify hook refuses it for the agent, and CI still refuses the same change); deleting lefthook.yml itself leaves lefthook nothing to run (CI refuses it).
# A base without the checker (a migrated project) is skipped with one line. Exit 0 clean, 1 drift, 2 the base cannot be read.
set -euo pipefail
# The script's own folder is resolved before the cd, so a relative path to this script still finds lib.sh.
_here=${BASH_SOURCE[0]%/*}
[ "$_here" != "${BASH_SOURCE[0]}" ] || _here=.
_here=$(cd "$_here" && pwd)
cd "$(git rev-parse --show-toplevel)"
# shellcheck source=lib.sh
. "$_here/lib.sh"
# One base for every gate: the git config key, else origin/HEAD, origin/main, origin/master. A key that names no usable base stops the push; no base at all falls to the commit that first added .claude/harness.json.
# An edited, older lib.sh has no base_key: its 127 would read as "no key set" and drop a configured base. A rewritten base_key is not caught.
if ! declare -F base_key > /dev/null && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
  echo "check-harness-base: scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) may be ignored: take the current scripts/lib.sh (templatecentral:migrate)" >&2
  exit 2
fi
ref=
if base_key > /dev/null; then
  ref=$(resolve_base) || { echo "check-harness-base: git config protostar.base names no usable base (see the message above): fix or unset it" >&2; exit 2; }
else
  ref=$(resolve_base refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master 2> /dev/null) || ref=
fi
b=
[ -z "$ref" ] || b=$(git merge-base HEAD "refs/remotes/$ref" 2> /dev/null) || b=
[ -n "$b" ] || b=$(git log --diff-filter=A --format=%H --reverse -- .claude/harness.json | sed -n 1p)
[ -n "$b" ] || b=HEAD
if git cat-file -e "$b:.claude/verify-harness.sh" 2> /dev/null; then
  git show "$b:.claude/verify-harness.sh" | bash -s -- --base auto
else
  echo "harness base check skipped: base has no verify-harness.sh"
fi
