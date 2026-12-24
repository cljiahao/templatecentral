#!/usr/bin/env bash
# Pre-push harness base check: check-harness-base.sh
# The enforcement files must equal the merge base with the remote default branch, else on a first push the commit that first added .claude/harness.json.
# The checker is read from that commit with git show, so a commit that replaces .claude/verify-harness.sh cannot judge itself.
# lefthook runs this as a pre-push script job (lefthook.yml, jobs:), not a command: lefthook skips every pre-push command when the push adds or changes no file, so a push that only deletes a hook script would reach no check. A script entry always runs, and a listed script that is missing fails the push.
# Limits: git push --no-verify skips pre-push (the block-no-verify hook refuses it for the agent, and CI still refuses the same change); deleting lefthook.yml itself leaves lefthook nothing to run (CI refuses it).
# The project is the folder above this script's own: the base files are read from it, whatever folder the caller stands in.
# A base without the checker in that folder (a migrated project) is skipped with one line. Exit 0 clean, 1 drift, 2 the base cannot be read or the project is a subfolder.
# Limits: verify-harness.sh --base reads repository-root paths and passes any change to a project in a subfolder, so such a project stops with exit 2 instead of running it.
set -euo pipefail
# The script's own folder is resolved before the cd, so a relative path to this script still finds lib.sh.
_here=${BASH_SOURCE[0]%/*}
[ "$_here" != "${BASH_SOURCE[0]}" ] || _here=.
_here=$(cd "$_here" && pwd)
cd "$_here/.."
# A git hook can export GIT_DIR, which makes git take the current folder for the repository root.
prefix=$(env -u GIT_DIR -u GIT_WORK_TREE git rev-parse --show-prefix 2> /dev/null) || prefix=
[ -z "$prefix" ] || unset GIT_DIR GIT_WORK_TREE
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
if ! git cat-file -e "$b:./.claude/verify-harness.sh" 2> /dev/null; then
  echo "harness base check skipped: base has no verify-harness.sh"
elif [ -n "$prefix" ]; then
  echo "check-harness-base: a project in a subfolder of a repository (${prefix%/}) is not supported by this check: verify-harness.sh --base reads repository-root paths" >&2
  exit 2
else
  git show "$b:./.claude/verify-harness.sh" | bash -s -- --base auto
fi
