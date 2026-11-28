#!/usr/bin/env bash
# scripts/seeded-py-helpers-characterisation.test.sh — the four seeded Python helpers still behave as they did before the
# cognitive-complexity refactor: py-env.py, check-comments.py, check-exclude-reasons.py and duplicate_tests_py.py.
# tests/fixtures/py-helpers-characterisation/expected.json holds stdout, stderr and exit code of every case, recorded from the
# helpers at commit 42f26944. This script runs the current helpers on the same inputs and fails on any difference. The
# driver is tests/fixtures/py-helpers-characterisation/characterise.py; its header says what is normalised.
# To re-record after a change of behaviour on purpose: python3 tests/fixtures/py-helpers-characterisation/characterise.py
#   record skills/scaffold/shared/template/scripts tests/fixtures/py-helpers-characterisation/expected.json
# Usage: bash scripts/seeded-py-helpers-characterisation.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
FIX="$REPO_ROOT/tests/fixtures/py-helpers-characterisation"
SCRIPTS="${CHAR_HELPERS:-$REPO_ROOT/skills/scaffold/shared/template/scripts}"

PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}

[ -f "$FIX/expected.json" ] || { echo "seeded-py-helpers-characterisation: $FIX/expected.json is missing"; exit 2; }
OUT=$(python3 "$FIX/characterise.py" check "$SCRIPTS" "$FIX/expected.json" 2>&1)
RC=$?
LAST=$(printf '%s\n' "$OUT" | tail -1)
[ "$RC" -eq 0 ] || printf '%s\n' "$OUT"
check 0 "$RC" "every stored case matches the current helpers"
case "$LAST" in
  *" cases, 0 differ") PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); echo "FAIL: the driver did not report 0 differences: [$LAST]" ;;
esac
COUNT=${LAST%% cases*}
if [ "$COUNT" -ge 1300 ] 2> /dev/null; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: only [$COUNT] cases ran, at least 1300 expected"; fi

echo "seeded-py-helpers-characterisation: $PASS passed, $FAIL failed ($LAST)"
[ "$FAIL" -eq 0 ]
