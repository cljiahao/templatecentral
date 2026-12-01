#!/usr/bin/env bash
# scripts/seeded-assertless-tests.test.sh — tests for the assertion rule of the seeded scripts/check-duplicate-tests.sh and its helper assertless_tests_py.py.
# Every refusal case also runs through check-duplicate-tests.sh, so a helper that is reverted or unwired fails here.
# The TypeScript stacks are checked from their ESLint config text: the sonarjs recommended set holds sonarjs/assertions-in-tests and nothing turns it off.
# Usage: bash scripts/seeded-assertless-tests.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPTS="$REPO_ROOT/skills/scaffold/shared/template/scripts"
CHECK="$SCRIPTS/check-duplicate-tests.sh"
HELPER="$SCRIPTS/assertless_tests_py.py"
SCAFFOLD="$REPO_ROOT/skills/scaffold"

PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/assertless.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
N=0

# project <name> <body>: a project with one control test that asserts, one probe module and one test file holding <body>.
project() {
  local d="$T/$1"
  mkdir -p "$d/scripts" "$d/src/utils" "$d/test"
  cp "$CHECK" "$SCRIPTS/duplicate-tests-ts.mjs" "$SCRIPTS/duplicate_tests_py.py" "$HELPER" "$d/scripts/"
  printf 'def probe(a: int) -> int:\n    return a + 1\n' > "$d/src/utils/probe.py"
  printf 'from utils.probe import probe\n\n\ndef test_control():\n    assert probe(1) == 2\n' > "$d/test/test_control.py"
  printf '%b' "$2" > "$d/test/test_case.py"
  printf 'def must_equal(v):\n    assert v == 2\n' > "$d/test/conftest.py"
  printf '%s\n' "$d"
}

# run_case <name> <want exit> <body> [needle]: runs the whole check; needle must be in the output of a refusal.
run_case() {
  local d out rc
  N=$((N + 1))
  d=$(project "c$N" "$3")
  out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
  rc=$?
  check "$2" "$rc" "$1: exit code"
  if [ "$2" -eq 1 ]; then
    has "test/test_case.py:" "$out" "$1: names the file and line"
    has "${4:-has no assertion}" "$out" "$1: names the finding"
    has "Fix: add an assertion on the result." "$out" "$1: carries the fix line"
  else
    lacks "has no assertion" "$out" "$1: no finding"
  fi
}

IMP='import pytest\nfrom unittest import TestCase\nfrom utils.probe import probe\n\n\n'

# Clean control and every accepted evidence form.
run_case "evidence assert" 0 "${IMP}def test_a():\n    assert probe(5) == 6\n"
run_case "evidence raises" 0 "${IMP}def test_a():\n    with pytest.raises(TypeError):\n        probe(None)\n"
run_case "evidence warns" 0 "${IMP}def test_a():\n    with pytest.warns(UserWarning):\n        probe(1)\n"
run_case "evidence deprecated_call" 0 "${IMP}def test_a():\n    with pytest.deprecated_call():\n        probe(1)\n"
run_case "evidence pytest.fail" 0 "${IMP}def test_a():\n    if probe(1) != 2:\n        pytest.fail('wrong')\n"
run_case "evidence mock assert_" 0 "${IMP}def test_a(mocker):\n    m = mocker.Mock()\n    m(1)\n    m.assert_called_once_with(1)\n"
run_case "evidence unittest assert" 0 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertEqual(probe(1), 2)\n"
run_case "evidence unittest fail" 0 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.fail('no')\n"
run_case "evidence async test" 0 "${IMP}async def test_a():\n    assert probe(7) == 8\n"
run_case "evidence Test class" 0 "${IMP}class TestFoo:\n    def test_a(self):\n        assert probe(9) == 10\n"
run_case "evidence helper in file" 0 "${IMP}def check(v):\n    assert v == 2\n\n\ndef test_a():\n    check(probe(1))\n"
run_case "evidence helper in conftest" 0 "${IMP}def test_a():\n    must_equal(probe(1))\n"
run_case "evidence method helper" 0 "${IMP}class TestFoo:\n    def _ok(self, v):\n        assert v == 2\n\n    def test_a(self):\n        self._ok(probe(1))\n"
run_case "evidence import alias" 0 "import pytest as pt\nfrom pytest import raises as rz\nfrom utils.probe import probe\n\n\ndef test_a():\n    with pt.raises(TypeError):\n        probe(None)\n\n\ndef test_b():\n    with rz(TypeError):\n        probe(None)\n"

# Refusals: the reproduction and every item that is not evidence.
run_case "refuse bare call" 1 "${IMP}def test_a():\n    probe(1)\n" "test test_a"
run_case "refuse assert True" 1 "${IMP}def test_a():\n    probe(1)\n    assert True\n"
run_case "refuse assert 1" 1 "${IMP}def test_a():\n    probe(1)\n    assert 1\n"
run_case "refuse assert literal" 1 "${IMP}def test_a():\n    probe(1)\n    assert 'ok'\n"
run_case "refuse assert tuple" 1 "${IMP}def test_a():\n    probe(1)\n    assert (probe(1), 'message')\n"
run_case "refuse assert constant compare" 1 "${IMP}def test_a():\n    probe(1)\n    assert 1 == 1\n"
run_case "refuse assert or True" 1 "${IMP}def test_a():\n    x = probe(1)\n    assert x or True\n"
run_case "refuse print" 1 "${IMP}def test_a():\n    print(probe(1))\n"
run_case "refuse pass" 1 "${IMP}def test_a():\n    pass\n"
run_case "refuse docstring only" 1 "${IMP}def test_a():\n    '''Later.'''\n"
run_case "refuse nested function never called" 1 "${IMP}def test_a():\n    def inner():\n        assert probe(1) == 2\n"
run_case "refuse lambda" 1 "${IMP}def test_a():\n    f = lambda m: m.assert_called()\n"
run_case "refuse if False" 1 "${IMP}def test_a():\n    if False:\n        assert probe(1) == 2\n"
run_case "refuse after return" 1 "${IMP}def test_a():\n    probe(1)\n    return\n    assert probe(1) == 2\n"
run_case "refuse after raise" 1 "${IMP}def test_a():\n    raise RuntimeError('x')\n    assert probe(1) == 2\n"
run_case "refuse raises without with" 1 "${IMP}def test_a():\n    pytest.raises(TypeError)\n    probe(1)\n"
run_case "refuse mock attribute not called" 1 "${IMP}def test_a(m):\n    m.assert_called_once\n"
run_case "refuse unittest assertTrue constant" 1 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertTrue(True)\n"
run_case "refuse async test" 1 "${IMP}async def test_a():\n    probe(1)\n"
run_case "refuse Test class method" 1 "${IMP}class TestFoo:\n    def test_a(self):\n        probe(1)\n" "TestFoo.test_a"
run_case "refuse skipped test" 1 "${IMP}@pytest.mark.skip(reason='later')\ndef test_a():\n    probe(1)\n"
run_case "refuse skipif test" 1 "${IMP}@pytest.mark.skipif(True, reason='later')\ndef test_a():\n    probe(1)\n"
run_case "refuse xfail test" 1 "${IMP}@pytest.mark.xfail\ndef test_a():\n    probe(1)\n"
run_case "refuse helper two levels deep" 1 "${IMP}def inner(v):\n    assert v == 2\n\n\ndef outer(v):\n    inner(v)\n\n\ndef test_a():\n    outer(probe(1))\n"
run_case "refuse helper without evidence" 1 "${IMP}def check(v):\n    print(v)\n\n\ndef test_a():\n    check(probe(1))\n"
run_case "refuse imported helper" 1 "from utils.probe import probe\nfrom elsewhere import check\n\n\ndef test_a():\n    check(probe(1))\n"
run_case "refuse inline skip comment" 1 "${IMP}def test_a():  # noqa: tc-assertless\n    probe(1)\n"

# Findings of several tests are all listed, with the right line.
N=$((N + 1))
d=$(project "c$N" "${IMP}def test_a():\n    probe(1)\n\n\ndef test_b():\n    assert probe(1) == 2\n\n\ndef test_c():\n    pass\n")
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
has "test/test_case.py:6: test test_a" "$out" "several: first finding with its line"
has "test/test_case.py:14: test test_c" "$out" "several: second finding with its line"
lacks "test test_b" "$out" "several: the test that asserts is not named"

# A conftest helper is credited, a local def of the same name without evidence is not.
N=$((N + 1))
d=$(project "c$N" "${IMP}def must_equal(v):\n    print(v)\n\n\ndef test_a():\n    must_equal(probe(1))\n")
printf 'def must_equal(v):\n    assert v == 2\n' > "$d/test/conftest.py"
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
check 1 "$?" "local shadow: exit code"
has "test test_a" "$out" "local shadow: the local helper has no evidence"

# An unparsable test file is exit 2, never a pass.
N=$((N + 1))
d=$(project "c$N" "def test_a(:\n    pass\n")
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
rc=$?
check 2 "$rc" "unparsable file: exit code"
N=$((N + 1))
d=$(project "c$N" "def test_a():\n    probe(1)\n")
printf 'def helper(:\n' > "$d/test/conftest.py"
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
check 2 "$?" "unparsable conftest: exit code"
N=$((N + 1))
d=$(project "c$N" "def test_a():\n    probe(1)\0\n")
(cd "$d" && python3 -I scripts/assertless_tests_py.py "$d" <(printf 'test/test_case.py\0')) > /dev/null 2>&1
check 2 "$?" "NUL byte in a test file: exit code"
(cd "$d" && python3 -I scripts/assertless_tests_py.py "$d" <(printf 'test/missing.py\0')) > /dev/null 2>&1
check 2 "$?" "missing test file: exit code"
(cd "$d" && python3 -I scripts/assertless_tests_py.py) > /dev/null 2>&1
check 2 "$?" "no arguments: exit code"

# The helper must exist beside the check: a deleted helper stops the run.
N=$((N + 1))
d=$(project "c$N" "${IMP}def test_a():\n    probe(1)\n")
rm "$d/scripts/assertless_tests_py.py"
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
check 2 "$?" "missing helper: exit code"

# No off-switch: no environment variable, config key or exclude file changes the result.
N=$((N + 1))
d=$(project "c$N" "${IMP}def test_a():\n    probe(1)\n")
printf '[tool.pytest.ini_options]\nassertless = false\n' > "$d/pyproject.toml"
printf 'test/test_case.py\n' > "$d/.assertless-ignore"
out=$(cd "$d" && TC_ASSERTLESS=0 ASSERTLESS_SKIP=1 SKIP=duplicate-tests bash scripts/check-duplicate-tests.sh 2>&1)
check 1 "$?" "no off-switch: exit code with an env, a config key and an exclude file"
for word in SKIP IGNORE noqa 'environ' 'getenv' 'argv\[3'; do
  lacks "$word" "$(grep -v 'sys.argv' "$HELPER" | grep -i "$word" | grep -v '^"""' | grep -v 'noqa: tc')" "helper reads no $word switch"
done

# The untouched fastapi template: zero findings.
list="$T/fastapi.list"
(cd "$SCAFFOLD/fastapi/template" && find test -name 'test*.py' -print0 > "$list")
out=$(cd "$SCAFFOLD/fastapi/template" && python3 -I "$HELPER" . "$list" 2>&1)
check 0 "$?" "fastapi template: exit code"
check "" "$out" "fastapi template: zero findings"

# TypeScript stacks: the config spreads the sonarjs recommended rules, which hold sonarjs/assertions-in-tests, and nothing turns it off.
for st in nextjs vite-react nestjs; do
  cfg="$SCAFFOLD/$st/template/eslint.config.mjs"
  has "...sonarjs.configs.recommended.rules," "$(cat "$cfg")" "$st: eslint config spreads the sonarjs recommended rules"
  lacks "assertions-in-tests" "$(cat "$cfg")" "$st: eslint config never names the rule, so it cannot be set off"
  lacks "'sonarjs/assertions-in-tests': 'off'" "$(grep -rh 'assertions-in-tests' "$SCAFFOLD/$st" "$SCAFFOLD/shared" 2> /dev/null || true)" "$st: no template turns the rule off"
  has "eslint --fix --max-warnings=0" "$(cat "$SCAFFOLD/shared/template-ts/lefthook.yml")" "$st: the commit hook runs eslint at max-warnings 0"
done

echo "seeded-assertless-tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
