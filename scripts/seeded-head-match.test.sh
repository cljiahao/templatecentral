#!/usr/bin/env bash
# scripts/seeded-head-match.test.sh — the seeded head-match check passes only when local HEAD, the verified sha and the remote branch head are one commit; it fails on each mismatch, a short sha, an unreachable remote, a missing branch.
# Fixtures: a local bare repository stands in for the remote. No network, no key.
# Usage: bash scripts/seeded-head-match.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/skills/scaffold/shared/template/scripts/check-head-match.sh"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-head-match.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check > /dev/null || { echo "seeded-head-match.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-head-match.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
G=(git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false)

git init -q --bare -b main "$T/remote.git"
git init -q -b main "$T/work"
cd "$T/work" || exit 2
git remote add origin "$T/remote.git"
"${G[@]}" commit -q --allow-empty -m one
A=$(git rev-parse HEAD)
git push -q origin main
"${G[@]}" commit -q --allow-empty -m two
B=$(git rev-parse HEAD)

run() { OUT=$(bash "$SCRIPT" "$@" 2>&1); RC=$?; }

# Remote has A, local HEAD is B.
run "$A"
check 1 "$RC" "local ahead of remote, verified = remote: fails"
has "local HEAD $B != verified $A" "$OUT" "names local vs verified"
has "local HEAD $B != remote origin/main $A" "$OUT" "names local vs remote"
if [[ "$OUT" == *"remote origin/main $A != verified"* ]]; then NOREP=1; else NOREP=0; fi
check 0 "$NOREP" "remote equals verified: not reported"

run "$B"
check 1 "$RC" "verified = local, remote behind: fails"
has "remote origin/main $A != verified $B" "$OUT" "names remote vs verified"

git push -q origin main
run "$B"
check 0 "$RC" "all three match: passes"
has "OK:" "$OUT" "pass line"
run "$B" origin main
check 0 "$RC" "explicit remote and branch: passes"

run "$A"
check 1 "$RC" "verified is an older commit: fails"
has "local HEAD $B != verified $A" "$OUT" "local vs verified"
has "remote origin/main $B != verified $A" "$OUT" "remote vs verified"

# Short and malformed sha.
run "${B:0:7}"
check 2 "$RC" "short sha refused"
has "40" "$OUT" "short sha message"
run "$(printf '%s' "$B" | tr a-f A-F)"
check 2 "$RC" "upper-case sha refused"
run
check 2 "$RC" "no argument refused"
run "$B" origin main extra
check 2 "$RC" "too many arguments refused"

# Unreachable remote fails closed.
run "$B" "$T/nonexistent.git" main
check 2 "$RC" "unreachable remote is a setup error"
has "unreachable" "$OUT" "unreachable reason"

# A remote that refuses the connection fails at once (no credential prompt, no hang).
run "$B" "http://127.0.0.1:1/none.git" main
check 2 "$RC" "refused http remote is a setup error"
has "unreachable" "$OUT" "refused remote reason"

# A remote that answers with more than one line for the branch is a setup error (exit 2), not a mismatch.
mkdir -p "$T/gitstub"
cat > "$T/gitstub/git" <<STUB
#!/bin/bash
if [ "\$1" = ls-remote ]; then printf '%s\trefs/heads/main\n%s\trefs/heads/main\n' "$B" "$B"; exit 0; fi
exec "$(command -v git)" "\$@"
STUB
chmod +x "$T/gitstub/git"
OUT=$(PATH="$T/gitstub:$PATH" bash "$SCRIPT" "$B" origin main 2>&1); RC=$?
check 2 "$RC" "remote answering with two heads is a setup error"
has "answered with no single head" "$OUT" "odd remote answer reason"

# Branch missing on the remote.
run "$B" origin nope
check 1 "$RC" "branch missing on remote fails"
has "missing on remote" "$OUT" "missing branch reason"

# Detached HEAD: branch must be named; with it, passes.
git checkout -q --detach
run "$B"
check 2 "$RC" "detached HEAD, no branch named: usage error"
run "$B" origin main
check 0 "$RC" "detached HEAD with branch named: passes"

# A remote branch name that is a prefix of another must not match the wrong ref.
git checkout -q main
"${G[@]}" commit -q --allow-empty -m three
C=$(git rev-parse HEAD)
git push -q origin main:main-extra
run "$C" origin main
check 1 "$RC" "main is not main-extra"

echo "seeded-head-match.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
