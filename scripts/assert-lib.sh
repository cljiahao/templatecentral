#!/usr/bin/env bash
# scripts/assert-lib.sh — shared assertion helper for the repo's test scripts. Sourced, never run.
# Usage: source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh"
# The caller sets PASS=0 and FAIL=0 before the first check, and prints its own summary line.
# Named assert-lib.sh, not test-lib.sh: check-tests-wired.sh treats every scripts/test-*.sh as a test.
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
