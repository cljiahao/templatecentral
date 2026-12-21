#!/usr/bin/env bash
# scripts/seeded-py-test-dirs.test.sh — the seeded Python test folder resolver and the three places that run it (pre-push verify, GitHub and Azure CI). An adopted project
# with tests/ must lint and test it; a project with no tests, an empty folder, a symlink or a file in the place of a folder must fail closed. Fixtures are throwaway folders with stub tools.
# Usage: bash scripts/seeded-py-test-dirs.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
RESOLVER="$SH/template-py/scripts/py-test-dirs.sh"
LEFTHOOK="$SH/template-py/lefthook.yml"
GH_CI="$SH/template-ci/github-py/.github/workflows/ci.yml"
AZ_CI="$SH/template-ci/azure-py/azure-pipelines.yml"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-py-test-dirs.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-py-test-dirs.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-ptd.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
BASH_BIN=$(command -v bash)

# proj <name> <spec...>: a fixture project; each spec is test|tests (a folder with one test file), empty:<d>, link:<d>, file:<d>.
proj() {
  local n=$1 s
  shift
  D="$T/$n"
  mkdir -p "$D/src" "$D/scripts"
  printf 'x = 1\n' > "$D/src/app.py"
  cp "$RESOLVER" "$SH/template/scripts/gate-baselined.sh" "$SH/template/scripts/check-affected-tests.sh" "$SH/template/scripts/run-verify.sh" "$SH/template/scripts/lib.sh" "$D/scripts/"
  for s in "$@"; do
    case "$s" in
      test | tests | src/tests) mkdir -p "$D/$s/unit"; printf 'def test_a():\n    assert 1\n' > "$D/$s/unit/test_a.py" ;;
      empty:*) mkdir -p "${D}/${s#empty:}" ;;
      link:*) mkdir -p "$D/real"; printf 'def test_a():\n    assert 1\n' > "$D/real/test_a.py"; ln -s "$D/real" "$D/${s#link:}" ;;
      deep:*) mkdir -p "$D/${s#deep:}"; printf 'def test_a():\n    assert 1\n' > "$D/${s#deep:}/test_a.py" ;;
      srclink) mkdir -p "$D/realsrc/tests"; printf 'def test_a():\n    assert 1\n' > "$D/realsrc/tests/test_a.py"; rm -rf "$D/src"; ln -s realsrc "$D/src" ;;
      srcplain) mkdir -p "$D/realsrc"; printf 'x = 1\n' > "$D/realsrc/app.py"; rm -rf "$D/src"; ln -s realsrc "$D/src" ;;
      file:*) printf 'x\n' > "$D/${s#file:}" ;;
    esac
  done
}
# resolve: sets OUT and EC from the resolver run inside $D.
resolve() { OUT=$(cd "$D" && "$BASH_BIN" scripts/py-test-dirs.sh 2>&1); EC=$?; }

proj control test; resolve
check 0 "$EC" "test/ only passes"; check "test/" "$OUT" "test/ only prints test/"
proj tests_only tests; resolve
check 0 "$EC" "tests/ only passes"; check "tests/" "$OUT" "tests/ only prints tests/"
proj both test tests; resolve
check 0 "$EC" "both pass"; check "test/ tests/" "$OUT" "both are printed"
proj neither; resolve
check 1 "$EC" "neither fails"; has "no test/, tests/ or src/tests/ folder" "$OUT" "neither names the fix"
proj empty_tests empty:tests; resolve
check 1 "$EC" "empty tests/ fails"; has "tests/ holds no test_" "$OUT" "empty names the folder"
proj empty_beside_real test empty:tests; resolve
check 1 "$EC" "an empty tests/ beside a real test/ still fails"
proj only_helpers tests; rm -f "$D/tests/unit/test_a.py"; printf 'x = 1\n' > "$D/tests/unit/helper.py"; resolve
check 1 "$EC" "tests/ with no test file fails"
proj symlink link:tests; resolve
check 1 "$EC" "symlinked tests/ fails closed"; has "symlink" "$OUT" "symlink names the cause"
proj filetest file:tests; resolve
check 1 "$EC" "a file named tests fails closed"; has "not a folder" "$OUT" "file names the cause"
proj filetest_beside_real test file:tests; resolve
check 1 "$EC" "a file named tests beside a real test/ fails closed"
proj linked_file tests; rm -f "$D/tests/unit/test_a.py"; ln -s ../../src/app.py "$D/tests/unit/test_a.py"; resolve
check 1 "$EC" "a symlinked test file does not count"

# src/tests (probes T1-T5 and T7; the probes above this block are the earlier, unlabelled set): one more exact root, nothing broader.
proj src_tests src/tests; resolve
check 0 "$EC" "T1 src/tests/ only passes"; check "src/tests/" "$OUT" "T1 prints src/tests/"
proj t2 tests; resolve
check 0 "$EC" "T2 tests/ passes as today"; check "tests/" "$OUT" "T2 prints tests/"
proj t3 deep:src/app/tests; resolve
check 1 "$EC" "T3 src/app/tests/ alone is not a root and fails as today"; has "no test/, tests/ or src/tests/ folder" "$OUT" "T3 names the fix"
proj t3b tests deep:src/app/tests; resolve
check 0 "$EC" "T3 src/app/tests/ beside tests/ passes on tests/ only"; check "tests/" "$OUT" "T3 does not print src/app/tests/"
proj t4 link:src/tests; resolve
check 1 "$EC" "T4 symlinked src/tests fails closed"; has "symlink" "$OUT" "T4 names the cause"
proj t4b srclink; resolve
check 1 "$EC" "T4 a symlinked src with src/tests inside fails closed"; has "src is a symlink" "$OUT" "src symlink names the cause"
proj t5 tests src/tests; resolve
check 0 "$EC" "T5 tests/ and src/tests/ both pass"; check "tests/ src/tests/" "$OUT" "T5 prints both, tests/ first"
proj t7 test srcplain; resolve
check 0 "$EC" "T7 test/ beside a symlinked src with no src/tests passes"; check "test/" "$OUT" "T7 prints test/"
proj t5b src/tests empty:tests; resolve
check 1 "$EC" "an empty tests/ beside src/tests/ still fails"
proj t7c empty:src/tests; resolve
check 1 "$EC" "T7c empty src/tests/ fails"
proj t8 file:src/tests; resolve
check 1 "$EC" "a file named src/tests fails closed"

# The verify command of the pre-push hook, run with stub tools that log their arguments.
verify_cmd=$(awk '/^    verify:/ { f = 1; next } f && /^      run:/ { sub(/^      run: /, ""); print; exit }' "$LEFTHOOK")
verify_cmd=${verify_cmd#\'}; verify_cmd=${verify_cmd%\'}
# The job runs run-verify.sh, which holds the resolver call, the ruff and pyright scope and the test run; the coverage check after it needs a report, so the fixtures run the part before it.
has "bash scripts/run-verify.sh py " "$verify_cmd" "verify runs the verify script"
has "bash scripts/check-shared-gates.sh coverage" "$verify_cmd" "verify ends with the coverage check"
has "py-test-dirs.sh" "$(cat "$SH/template/scripts/run-verify.sh")" "verify calls the resolver"
verify_cmd=${verify_cmd%% && bash scripts/check-shared-gates.sh coverage}
verify() { # verify: sets OUT and EC; the stubs log to $D/calls
  mkdir -p "$D/bin"
  printf '#!/bin/sh\necho "ruff $*" >> "%s/calls"\n' "$D" > "$D/bin/ruff"
  printf '#!/bin/sh\necho "python $*" >> "%s/calls"\n' "$D" > "$D/bin/python"
  chmod +x "$D/bin/ruff" "$D/bin/python"
  OUT=$(cd "$D" && PATH="$D/bin:$PATH" "$BASH_BIN" -c "$verify_cmd" 2>&1); EC=$?
}
proj v_control test; verify
check 0 "$EC" "verify passes with test/"; has "ruff check src/ test/" "$(cat "$D/calls")" "verify lints test/"; has "pytest test/ --cov=src" "$(cat "$D/calls")" "verify tests test/"
proj v_tests tests; verify
check 0 "$EC" "verify passes with tests/"; has "ruff check src/ tests/" "$(cat "$D/calls")" "verify lints tests/"; has "pytest tests/ --cov=src" "$(cat "$D/calls")" "verify tests tests/"
proj v_both test tests; verify
has "ruff check src/ test/ tests/" "$(cat "$D/calls")" "verify lints both"; has "pytest test/ tests/ --cov=src" "$(cat "$D/calls")" "verify tests both"
for bad in neither empty:tests link:tests file:tests; do
  if [ "$bad" = neither ]; then proj "v_$bad"; else proj "v_$bad" "$bad"; fi
  verify
  check 1 "$EC" "verify fails for $bad"
  if grep -q pytest "$D/calls" 2>/dev/null; then FAIL=$((FAIL + 1)); echo "FAIL: verify ran pytest for $bad"; else PASS=$((PASS + 1)); fi
  if grep -q 'ruff' "$D/calls" 2>/dev/null; then FAIL=$((FAIL + 1)); echo "FAIL: verify ran ruff for $bad"; else PASS=$((PASS + 1)); fi
done

# CI: both hosts resolve the folders and none hard-codes test/.
for f in "$GH_CI" "$AZ_CI"; do
  has "scripts/py-test-dirs.sh" "$(cat "$f")" "$f resolves the folders"
  if grep -nE '(ruff check|ruff format --check|pytest) [^|]*[ ]test/' "$f" >/dev/null; then FAIL=$((FAIL + 1)); echo "FAIL: $f hard-codes test/"; else PASS=$((PASS + 1)); fi
done
# CI steps: run each shipped step text against a stub resolver. An empty answer or a failing resolver must stop the step before any tool runs.
for f in "$GH_CI" "$AZ_CI"; do
  check 2 "$(grep -cE '(run|bash): set -e; d=\$\(bash scripts/py-test-dirs.sh\)' "$f")" "$f holds exactly two resolver steps (lint and tests)"
  while IFS= read -r line; do
    step=$(printf '%s\n' "$line" | sed -E 's/^[[:space:]]*(- )?(run|bash): //')
    for mode in empty fail good; do
      D="$T/ci_$mode"; rm -rf "$D"; mkdir -p "$D/scripts" "$D/bin"
      case $mode in
        empty) printf 'echo\nexit 0\n' > "$D/scripts/py-test-dirs.sh" ;;
        fail) printf 'exit 1\n' > "$D/scripts/py-test-dirs.sh" ;;
        good) printf 'echo "test/ tests/"\n' > "$D/scripts/py-test-dirs.sh" ;;
      esac
      for tool in ruff python; do printf 'echo "%s $*" >> "%s/calls"\n' "$tool" "$D" > "$D/bin/$tool"; chmod +x "$D/bin/$tool"; done
      printf 'shift 2; "$@"\n' > "$D/scripts/gate-baselined.sh"
      (cd "$D" && PATH="$D/bin:$PATH" "$BASH_BIN" -e -c "$step" >/dev/null 2>&1); EC=$?
      if [[ $mode == good ]]; then
        check 0 "$EC" "$f step runs with two folders"
        has "test/ tests/" "$(tr '\n' ' ' < "$D/calls")" "$f step passes both folders to the tools"
      else
        if [[ $EC -ne 0 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $f step passed with a $mode resolver"; fi
        if [[ -e "$D/calls" ]]; then FAIL=$((FAIL + 1)); echo "FAIL: $f step ran a tool with a $mode resolver"; else PASS=$((PASS + 1)); fi
      fi
    done
  done < <(grep -E '(run|bash): set -e; d=\$\(bash scripts/py-test-dirs.sh\)' "$f")
done
# A fresh fastapi scaffold keeps test/ and the resolver ships with it.
has "template-py/scripts/py-test-dirs.sh 755" "$(cat "$SH/template.manifest")" "manifest ships the resolver"
check 1 "$(ls "$REPO_ROOT"/skills/scaffold/fastapi/template/test/test_main.py >/dev/null 2>&1 && echo 1)" "scaffold keeps its test/ layout"

echo "seeded-py-test-dirs.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
