#!/usr/bin/env bash
# scripts/assert-lib.test.sh — every repo test that sources assert-lib.sh must fail when the helper is missing or emptied.
# For each such test: copy the scripts dir to a scratch tree, run the test with assert-lib.sh deleted, then with it
# emptied, and expect a non-zero exit each time. A test that passes with no helper would hide every assertion.
# Usage: bash scripts/assert-lib.test.sh
set -uo pipefail

# Re-entry guard: the probe runs copies of other tests, and this file must never run itself again (fork bomb).
if [[ -n "${ASSERT_LIB_PROBE_ACTIVE:-}" ]]; then echo "assert-lib.test: refusing to re-enter" >&2; exit 2; fi
export ASSERT_LIB_PROBE_ACTIVE=1

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/assert-lib.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" # shared check() helper

# probe <test-file> <mode: missing|empty> — copy scripts/ to a scratch tree, break the helper, run the test there.
probe() {
  local name="$1" mode="$2" d="$T/$1.$2"
  mkdir -p "$d/scripts"
  cp "$ROOT/scripts/$name" "$d/scripts/$name"
  cp "$ROOT/scripts/assert-lib.sh" "$d/scripts/assert-lib.sh"
  if [[ "$mode" == missing ]]; then rm -f "$d/scripts/assert-lib.sh"; else : > "$d/scripts/assert-lib.sh"; fi
  (cd "$d" && bash "scripts/$name" >/dev/null 2>&1; echo $?)
}

# Self-exclusion: this probe and the helper are never probed. A probe that picks itself up would recurse.
tests=$(grep -l 'shared check() helper' "$ROOT"/scripts/*.test.sh "$ROOT"/scripts/*.sh 2>/dev/null | xargs -n1 basename | grep -v -e '^assert-lib\.' | sort -u)
count=0
for name in $tests; do
  count=$((count + 1))
  for mode in missing empty; do
    rc=$(probe "$name" "$mode")
    if [[ "$rc" -ne 0 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $name with assert-lib.sh $mode exited 0"; fi
  done
done
check ok "$([[ $count -ge 46 ]] && echo ok || echo few)" "at least 46 tests source assert-lib.sh (found $count)"
echo "assert-lib.test: $PASS passed, $FAIL failed ($count tests)"
[[ $FAIL -eq 0 ]]
