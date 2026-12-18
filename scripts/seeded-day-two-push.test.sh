#!/usr/bin/env bash
# scripts/seeded-day-two-push.test.sh — every seeded gate that refuses for a missing base branch prints the one shared fix (missing_base_fix in lib.sh), and none of them lets a push through for it.
# Fixtures are throwaway git repositories with a bare origin; no tool is installed and no network is used.
#   (a) empty remote, first push: no gate prints the fix, none refuses for a missing base.
#   (b) remote holds a feature branch only, second push: every gate still refuses, with the shared fix.
#   (c) remote has main, day-two push: no gate prints the fix.
#   (d) remote default branch is trunk, not main: every gate takes origin/HEAD as the base and runs. The refusal with the shared fix is case (b), where nothing resolves.
# Usage: bash scripts/seeded-day-two-push.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPTS="$REPO_ROOT/skills/scaffold/shared/template/scripts"
FIX="$REPO_ROOT/tests/fixtures/contract"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-day-two-push.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check > /dev/null || { echo "seeded-day-two-push.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }
hasnt() { if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] is in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-dtp.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test

FIXLINE="Create main on the remote host"
GATES="check-change-size check-comments check-contract check-workarounds gate-ratchet check-shared-gates"

# mk <name>: a fastapi-shaped project on main with the seeded scripts, a work branch one commit ahead, and a bare origin; sets D and O.
mk() {
  D="$T/$1"
  O="$T/$1.git"
  mkdir -p "$D/scripts" "$D/src"
  git init -q --bare -b main "$O"
  git -C "$D" init -q -b main
  cp "$SCRIPTS"/*.sh "$SCRIPTS"/*.py "$D/scripts/" 2> /dev/null
  printf 'fastapi==0.115.0\n' > "$D/requirements.txt"
  sed '/^#/d' "$FIX/export-openapi.stub.py" > "$D/scripts/export-openapi.py"
  cp "$FIX/openapi.json" "$D/openapi.json"
  printf 'x = 1\n' > "$D/src/app.py"
  git -C "$D" add -A
  git -C "$D" commit -q -m base
  git -C "$D" remote add origin "$O"
  git -C "$D" checkout -q -b work
  printf 'y = 2\n' > "$D/src/b.py"
  git -C "$D" add -A
  git -C "$D" commit -q -m work
}

# gate <dir> <gate>: sets OUT and EC from a local, non-CI run with no base named.
gate() {
  local args=""
  [ "$2" = gate-ratchet ] && args=auto
  [ "$2" = check-shared-gates ] && args=changelog
  OUT=$(cd "$1" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u GATE_BASE -u BASE_REF STUB_OUT="$FIX/openapi.json" bash "scripts/$2.sh" $args 2>&1)
  EC=$?
}

# (a) empty remote, first push
mk a
for g in $GATES; do
  gate "$D" "$g"
  hasnt "$FIXLINE" "$OUT" "(a) $g: no missing-base fix on a first push"
  check 0 "$EC" "(a) $g: a first push to an empty remote passes ($OUT)"
done

# (b) remote holds a feature branch only
mk b
git -C "$D" push -q origin work 2> /dev/null
for g in $GATES; do
  gate "$D" "$g"
  if [ "$EC" -ne 0 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: (b) $g: a remote with no main must still refuse ($OUT)"; fi
  has "$FIXLINE" "$OUT" "(b) $g: the shared fix line is printed"
  has "git push -u origin HEAD:main" "$OUT" "(b) $g: the fix names the first-push command"
  hasnt "git fetch origin main" "$OUT" "(b) $g: no impossible fetch advice"
done

# (b2) the CI branch of check-contract refuses a missing base with the shared fix too, never the old hardcoded advice
OUT=$(cd "$D" && env CI=true GITHUB_ACTIONS=true STUB_OUT="$FIX/openapi.json" bash scripts/check-contract.sh 2>&1)
EC=$?
check 2 "$EC" "(b2) check-contract in CI refuses a missing base ($OUT)"
has "$FIXLINE" "$OUT" "(b2) check-contract in CI: the shared fix line is printed"
hasnt "git fetch origin main" "$OUT" "(b2) check-contract in CI: no hardcoded fetch advice"
# Class check: no refusal in the six gates carries hardcoded 'origin main' advice.
for g in $GATES; do
  if grep -q "fetch origin main" "$SCRIPTS/$g.sh"; then FAIL=$((FAIL + 1)); echo "FAIL: $g.sh still holds 'fetch origin main' advice"; else PASS=$((PASS + 1)); fi
done

# (c) remote has main
mk c
git -C "$D" push -q origin main 2> /dev/null
git -C "$D" fetch -q origin
for g in $GATES; do
  gate "$D" "$g"
  hasnt "$FIXLINE" "$OUT" "(c) $g: no missing-base fix when origin/main exists ($OUT)"
done
gate "$D" check-change-size
check 0 "$EC" "(c) check-change-size runs normally against origin/main ($OUT)"

# (d) the remote default branch is trunk, not main
mk d
git -C "$D" branch -q trunk main
git -C "$D" push -q origin trunk 2> /dev/null
git -C "$D" fetch -q origin
git -C "$D" remote set-head origin trunk
for g in check-comments check-workarounds gate-ratchet check-shared-gates; do
  gate "$D" "$g"
  hasnt "$FIXLINE" "$OUT" "(d) $g: origin/HEAD is the base, as before ($OUT)"
done
# change-size and contract read origin/HEAD too, so a trunk default is their base and they pass.
for g in check-change-size check-contract; do
  gate "$D" "$g"
  check 0 "$EC" "(d) $g: origin/HEAD naming trunk is the base and the gate passes ($OUT)"
  hasnt "$FIXLINE" "$OUT" "(d) $g: no missing-base fix when origin/HEAD resolves"
done

echo "seeded-day-two-push: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
