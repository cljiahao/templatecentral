#!/usr/bin/env bash
# scripts/seeded-assertless-tests.test.sh — tests for the assertion rule of the seeded scripts/check-duplicate-tests.sh and its helper assertless_tests_py.py.
# Every refusal case also runs through check-duplicate-tests.sh, so a helper that is reverted or unwired fails here.
# The TypeScript stacks are checked from their ESLint config text: the sonarjs recommended set holds sonarjs/assertions-in-tests and nothing turns it off.
# Usage: bash scripts/seeded-assertless-tests.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPTS="$REPO_ROOT/skills/scaffold/shared/template/scripts"
CHECK="$SCRIPTS/check-duplicate-tests.sh"
HELPER="$REPO_ROOT/skills/scaffold/shared/template-py/scripts/assertless_tests_py.py"
SCAFFOLD="$REPO_ROOT/skills/scaffold"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-assertless-tests.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-assertless-tests.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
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
  cp "$CHECK" "$SCRIPTS/lib.sh" "$REPO_ROOT/skills/scaffold/shared/template-ts/scripts/duplicate-tests-ts.mjs" "$HELPER" "$d/scripts/"
  printf 'def probe(a: int) -> int:\n    return a + 1\n' > "$d/src/utils/probe.py"
  printf 'from utils.probe import probe\n\n\ndef test_control():\n    assert probe(1) == 2\n' > "$d/test/test_control.py"
  printf '%b' "$2" > "$d/test/test_case.py"
  printf 'def must_equal(v):\n    assert v == 2\n' > "$d/test/conftest.py"
  mkdir -p "$d/app"
  : > "$d/app/test_utils.py"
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
    has "Fix: assert on the result (assert, with pytest.raises" "$out" "$1: carries the fix line"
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

# tests under module-level or class-level compound blocks are scanned.
run_case "nested if refuse" 1 "import sys\nif sys.platform:\n    def test_a():\n        pass\n"
run_case "nested if control" 0 "import sys\nif sys.platform:\n    def test_a():\n        assert sys.platform\n"
run_case "nested try refuse" 1 "try:\n    import x\n    def test_a():\n        pass\nexcept ImportError:\n    def test_b():\n        pass\n"
run_case "nested try handler refuse" 1 "try:\n    import x\nexcept ImportError:\n    def test_b():\n        pass\n"
run_case "nested try else finally refuse" 1 "try:\n    import x\nexcept ImportError:\n    pass\nelse:\n    def test_b():\n        pass\nfinally:\n    def test_c():\n        pass\n"
run_case "nested with refuse" 1 "import contextlib\nwith contextlib.nullcontext():\n    def test_a():\n        pass\n"
run_case "nested for refuse" 1 "for i in range(2):\n    def test_a():\n        pass\n"
run_case "nested while refuse" 1 "while False:\n    def test_a():\n        pass\n"
run_case "nested in class if refuse" 1 "import sys\nclass TestFoo:\n    if sys.platform:\n        def test_a(self):\n            pass\n"
run_case "nested in class if control" 0 "import sys\nclass TestFoo:\n    if sys.platform:\n        def test_a(self):\n            assert sys.platform\n"
run_case "nested class in if refuse" 1 "import sys\nif sys.platform:\n    class TestFoo:\n        def test_a(self):\n            pass\n" "TestFoo.test_a"
# tests that are not a def.
run_case "lambda test refuse" 1 "test_a = lambda: None\n" "lambda"
run_case "alias to empty helper refuse" 1 "def helper():\n    pass\n\n\ntest_a = helper\n"
run_case "alias to asserting helper control" 0 "from utils.probe import probe\n\n\ndef helper():\n    assert probe(3) == 4\n\n\ntest_a = helper\n"
run_case "imported test refuse" 1 "from helpers import test_imported\n" "imported"
run_case "assigned call refuse" 1 "def make():\n    return None\n\n\ntest_a = make()\n" "cannot verify"
run_case "assigned data control" 0 "test_cases = [1, 2]\ntest_name = 'x'\nfrom numpy import testing\n"
run_case "class level lambda refuse" 1 "class TestFoo:\n    test_a = lambda self: None\n" "lambda"
# test classes found by base name.
run_case "APITestCase refuse" 1 "class T(APITestCase):\n    def test_a(self):\n        pass\n"
run_case "IsolatedAsyncioTestCase refuse" 1 "import unittest\n\n\nclass T(unittest.IsolatedAsyncioTestCase):\n    async def test_a(self):\n        pass\n"
run_case "derived same-file TestCase refuse" 1 "import unittest\n\n\nclass Foo(unittest.TestCase):\n    pass\n\n\nclass Bar(Foo):\n    def test_a(self):\n        pass\n" "Bar.test_a"
run_case "derived same-file TestCase control" 0 "import unittest\n\n\nclass Foo(unittest.TestCase):\n    pass\n\n\nclass Bar(Foo):\n    def test_a(self):\n        self.assertEqual(1, len('a'))\n"
run_case "non test class ignored" 0 "class Helper:\n    def test_a(self):\n        pass\n"
# a swallowed assertion is not evidence.
run_case "bare except refuse" 1 "def test_a(x):\n    try:\n        assert x == 1\n    except:\n        pass\n"
run_case "except Exception refuse" 1 "def test_a(x):\n    try:\n        assert x == 1\n    except Exception:\n        pass\n"
run_case "except BaseException refuse" 1 "def test_a(x):\n    try:\n        assert x == 1\n    except BaseException:\n        pass\n"
run_case "except AssertionError refuse" 1 "def test_a(x):\n    try:\n        assert x == 1\n    except AssertionError:\n        pass\n"
run_case "except tuple refuse" 1 "def test_a(x):\n    try:\n        assert x == 1\n    except (ValueError, AssertionError):\n        pass\n"
run_case "except attribute refuse" 1 "import builtins\n\n\ndef test_a(x):\n    try:\n        assert x == 1\n    except builtins.Exception:\n        pass\n"
run_case "suppress refuse" 1 "import contextlib\n\n\ndef test_a(f):\n    with contextlib.suppress(AssertionError):\n        assert f() == 1\n"
run_case "suppress from import refuse" 1 "from contextlib import suppress as sp\n\n\ndef test_a(f):\n    with sp(AssertionError):\n        assert f() == 1\n"
run_case "suppress plain name refuse" 1 "from contextlib import suppress\n\n\ndef test_a(f):\n    with suppress(Exception):\n        assert f() == 1\n"
run_case "except re-raise control" 0 "def test_a(x):\n    try:\n        assert x == 1\n    except Exception:\n        raise\n"
run_case "except other type control" 0 "def test_a(x):\n    try:\n        assert x == 1\n    except ValueError:\n        pass\n"
run_case "swallow plus evidence elsewhere control" 0 "def test_a(x):\n    try:\n        assert x == 1\n    except Exception:\n        pass\n    assert x\n"
run_case "try finally control" 0 "def test_a(x):\n    try:\n        x = 1\n    finally:\n        assert x\n"
# assert_* names.
run_case "self.assert_ok empty refuse" 1 "class TestFoo:\n    def assert_ok(self):\n        pass\n\n    def test_a(self):\n        self.assert_ok()\n"
run_case "self.assert_ok with evidence control" 0 "class TestFoo:\n    def assert_ok(self):\n        assert probe_value() == 1\n\n    def test_a(self):\n        self.assert_ok()\n"
run_case "self.assert_ok in same-file base refuse" 1 "class Base:\n    def assert_ok(self):\n        pass\n\n\nclass TestFoo(Base):\n    def test_a(self):\n        self.assert_ok()\n"
run_case "self.assert_ok in same-file base control" 0 "class Base:\n    def assert_ok(self):\n        assert probe_value() == 1\n\n\nclass TestFoo(Base):\n    def test_a(self):\n        self.assert_ok()\n"
run_case "self.assert_ok two levels refuse" 1 "class TestFoo:\n    def assert_inner(self):\n        pass\n\n    def assert_ok(self):\n        self.assert_inner()\n\n    def test_a(self):\n        self.assert_ok()\n"
run_case "other receiver assert_ok refuse" 1 "class O:\n    def assert_ok(self):\n        pass\n\n\ndef test_a():\n    O().assert_ok()\n"
run_case "foreign assert_anything refuse" 1 "def test_a(foo):\n    foo.assert_anything()\n"
run_case "mock assert_called control" 0 "def test_a(m):\n    m(1)\n    m.assert_called_once_with(1)\n"
run_case "mock assert_awaited control" 0 "async def test_a(m):\n    await m()\n    m.assert_awaited_once()\n"
run_case "numpy testing control" 0 "import numpy as np\n\n\ndef test_a(f):\n    np.testing.assert_allclose(f(), 1)\n"
run_case "pandas testing control" 0 "import pandas as pd\n\n\ndef test_a(f):\n    pd.testing.assert_frame_equal(f(), f())\n"
run_case "numpy full name control" 0 "import numpy\n\n\ndef test_a(f):\n    numpy.testing.assert_equal(f(), 1)\n"
run_case "numpy testing alias control" 0 "import numpy.testing as npt\n\n\ndef test_a(f):\n    npt.assert_equal(f(), 1)\n"
run_case "numpy testing from import control" 0 "from numpy import testing\n\n\ndef test_a(f):\n    testing.assert_equal(f(), 1)\n"
run_case "unrelated testing module refuse" 1 "import mylib as np\n\n\ndef test_a(f):\n    np.testing.assert_allclose(f(), 1)\n"
# bare imported assert functions.
run_case "bare numpy assert control" 0 "from numpy.testing import assert_allclose\n\n\ndef test_a(f):\n    assert_allclose(f(), 1)\n"
run_case "bare pandas assert control" 0 "from pandas.testing import assert_frame_equal\n\n\ndef test_a(f):\n    assert_frame_equal(f(), f())\n"
run_case "bare numpy assert alias control" 0 "from numpy.testing import assert_equal as same\n\n\ndef test_a(f):\n    same(f(), 1)\n"
run_case "bare assert from elsewhere refuse" 1 "from mylib import assert_allclose\n\n\ndef test_a(f):\n    assert_allclose(f(), 1)\n"
run_case "bare assert undefined refuse" 1 "def test_a(f):\n    assert_allclose(f(), 1)\n"
# playwright expect.
run_case "playwright sync control" 0 "from playwright.sync_api import expect\n\n\ndef test_a(page):\n    expect(page.locator('a')).to_have_text('x')\n"
run_case "playwright async control" 0 "from playwright.async_api import expect\n\n\nasync def test_a(page):\n    await expect(page.locator('a')).not_to_be_visible()\n"
run_case "playwright alias control" 0 "from playwright.sync_api import expect as ex\n\n\ndef test_a(page):\n    ex(page).to_have_title('x')\n"
run_case "playwright bare expect refuse" 1 "from playwright.sync_api import expect\n\n\ndef test_a(page):\n    expect(page.locator('a'))\n"
run_case "expect from elsewhere refuse" 1 "from mylib import expect\n\n\ndef test_a(page):\n    expect(page).to_have_title('x')\n"
# dead code after a terminator.
run_case "after pytest.skip refuse" 1 "${IMP}def test_a():\n    pytest.skip('x')\n    assert probe(1) == 2\n"
run_case "after pytest.xfail refuse" 1 "${IMP}def test_a():\n    pytest.xfail('x')\n    assert probe(1) == 2\n"
run_case "after pytest.exit refuse" 1 "${IMP}def test_a():\n    pytest.exit('x')\n    assert probe(1) == 2\n"
run_case "after imported skip refuse" 1 "from pytest import skip\nfrom utils.probe import probe\n\n\ndef test_a():\n    skip('x')\n    assert probe(1) == 2\n"
run_case "after sys.exit refuse" 1 "import sys\nfrom utils.probe import probe\n\n\ndef test_a():\n    sys.exit(0)\n    assert probe(1) == 2\n"
run_case "after exit refuse" 1 "${IMP}def test_a():\n    exit()\n    assert probe(1) == 2\n"
run_case "after quit refuse" 1 "${IMP}def test_a():\n    quit()\n    assert probe(1) == 2\n"
run_case "conditional skip control" 0 "${IMP}def test_a():\n    if probe(1) == 3:\n        pytest.skip('x')\n    assert probe(1) == 2\n"
run_case "assert before skip control" 0 "${IMP}def test_a():\n    assert probe(11) == 12\n    pytest.skip('x')\n"
# tautologies.
run_case "assert compare or call refuse" 1 "${IMP}def test_a():\n    assert 1 == 1 or probe(1)\n"
run_case "assert ifexp refuse" 1 "${IMP}def test_a():\n    assert probe(1) if True else True\n"
run_case "assert tuple subscript refuse" 1 "${IMP}def test_a():\n    assert (True, probe(1))[0]\n"
run_case "assert fstring refuse" 1 "${IMP}def test_a():\n    assert f'{probe(1)}'\n"
run_case "assert not constant refuse" 1 "${IMP}def test_a():\n    assert not (probe(1) and False)\n"
run_case "assertTrue or True refuse" 1 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertTrue(probe(1) or True)\n"
run_case "assertFalse and False refuse" 1 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertFalse(probe(1) and False)\n"
run_case "assertTrue constant arg message refuse" 1 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertTrue(1, probe(1))\n"
run_case "assertTrue control" 0 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertTrue(probe(21) == 22)\n"
run_case "assertFalse control" 0 "${IMP}class FooTests(TestCase):\n    def test_a(self):\n        self.assertFalse(probe(21) == 5)\n"
run_case "assert and call control" 0 "${IMP}def test_a():\n    assert probe(31) == 32 and probe(1) == 2\n"
run_case "assert or call control" 0 "${IMP}def test_a():\n    assert probe(41) == 5 or probe(1) == 2\n"
run_case "assert not call control" 0 "${IMP}def test_a():\n    assert not probe(1) == 5\n"
# a rebound helper name has no credit.
run_case "rebound helper lambda refuse" 1 "def check():\n    assert probe_value() == 1\n\n\ndef test_a():\n    check = lambda: None\n    check()\n"
run_case "rebound helper parameter refuse" 1 "def check(v):\n    assert v == 1\n\n\ndef test_a(check):\n    check(1)\n"
run_case "rebound helper loop refuse" 1 "def check(v):\n    assert v == 1\n\n\ndef test_a(fns):\n    for check in fns:\n        check(1)\n"
run_case "rebound helper nested def refuse" 1 "def check(v):\n    assert v == 1\n\n\ndef test_a():\n    def check(v):\n        pass\n    check(1)\n"
run_case "unrebound helper control" 0 "def check(v):\n    assert v == 1\n\n\ndef test_a():\n    other = 1\n    check(other)\n"
# TYPE_CHECKING is dead code.
run_case "TYPE_CHECKING refuse" 1 "from typing import TYPE_CHECKING\n\n\ndef test_a(x):\n    if TYPE_CHECKING:\n        assert x == 1\n"
run_case "typing.TYPE_CHECKING refuse" 1 "import typing\n\n\ndef test_a(x):\n    if typing.TYPE_CHECKING:\n        assert x == 1\n"
run_case "TYPE_CHECKING else control" 0 "from typing import TYPE_CHECKING\n\n\ndef test_a(x):\n    if TYPE_CHECKING:\n        pass\n    else:\n        assert x == 1\n"
# only a test_* function name is refused; a module name is never collected.
run_case "import django test control" 0 "${IMP}from django import test\n\n\ndef test_a():\n    assert probe(3) == 4\n"
run_case "import relative module control" 0 "${IMP}from . import tests\n\n\ndef test_a():\n    assert probe(4) == 5\n"
run_case "import tests module control" 0 "${IMP}from tests import testdata\n\n\ndef test_a():\n    assert probe(5) == 6\n"
run_case "import project test_ module control" 0 "${IMP}from app import test_utils\n\n\ndef test_a():\n    assert probe(6) == 7\n"
run_case "import test_ function refuse" 1 "${IMP}from helpers import test_utils\n\n\ndef test_a():\n    assert probe(1) == 2\n" "imported"
run_case "import relative test_ function refuse" 1 "${IMP}from .helpers import test_one\n\n\ndef test_a():\n    assert probe(1) == 2\n" "imported"
# a local def or rebind of an imported evidence name gets no credit.
run_case "shadowed numpy assert by def refuse" 1 "from numpy.testing import assert_allclose\n\n\ndef assert_allclose(a, b):\n    pass\n\n\ndef test_a():\n    assert_allclose(1, 2)\n"
run_case "shadowed playwright expect by def refuse" 1 "from playwright.sync_api import expect\n\n\ndef expect(x):\n    return Fake()\n\n\ndef test_a(page):\n    expect(page).to_have_title('x')\n"
run_case "shadowed numpy assert by lambda refuse" 1 "from numpy.testing import assert_allclose\n\n\ndef test_a(f):\n    assert_allclose = lambda *a: None\n    assert_allclose(f(), 1)\n"
run_case "shadowed numpy assert by parameter refuse" 1 "from numpy.testing import assert_allclose\n\n\ndef test_a(assert_allclose):\n    assert_allclose(1, 2)\n"
run_case "shadowed numpy assert by nested def refuse" 1 "from numpy.testing import assert_allclose\n\n\ndef test_a(f):\n    def assert_allclose(*a):\n        pass\n    assert_allclose(f(), 1)\n"
run_case "shadowed pytest at module level refuse" 1 "import pytest\n\npytest = Fake()\n\n\ndef test_a():\n    pytest.fail('x')\n"
run_case "shadowed pytest in the test refuse" 1 "import pytest\n\n\ndef test_a():\n    pytest = Fake()\n    pytest.fail('x')\n"
run_case "shadowed pytest by parameter refuse" 1 "import pytest\n\n\ndef test_a(pytest):\n    pytest.fail('x')\n"
run_case "shadowed pytest by foreign import refuse" 1 "import pytest\n\n\ndef test_a():\n    from fake import pytest\n    pytest.fail('x')\n"
run_case "local pytest import control" 0 "def test_a():\n    import pytest\n    pytest.fail('x')\n"
run_case "local numpy import control" 0 "def test_a(f):\n    import numpy as np\n    np.testing.assert_allclose(f(), 1)\n"
run_case "local numpy from import control" 0 "def test_a(f):\n    from numpy.testing import assert_allclose\n    assert_allclose(f(), 1)\n"
run_case "unshadowed numpy assert control" 0 "from numpy.testing import assert_allclose\n\n\ndef test_a(f):\n    other = 1\n    assert_allclose(f(), other)\n"
# an aliased TestCase base is a test class.
run_case "aliased TestCase refuse" 1 "from unittest import TestCase as TC\n\n\nclass A(TC):\n    def test_a(self):\n        pass\n"
run_case "aliased TestCase chain refuse" 1 "from unittest import TestCase as TC\n\n\nclass Early(TC):\n    pass\n\n\nclass Late(Early):\n    def test_a(self):\n        pass\n"
run_case "assigned TestCase alias refuse" 1 "from unittest import TestCase\n\nTC = TestCase\n\n\nclass A(TC):\n    def test_a(self):\n        pass\n"
run_case "aliased TestCase control" 0 "${IMP}from unittest import TestCase as TC\n\n\nclass A(TC):\n    def test_a(self):\n        self.assertEqual(probe(1), 2)\n"
# the tests of a mixin run under the test class that uses it.
run_case "mixin test refuse" 1 "from unittest import TestCase\n\n\nclass Mixin:\n    def test_m(self):\n        pass\n\n\nclass Cls(Mixin, TestCase):\n    pass\n" "Cls.test_m"
run_case "mixin test control" 0 "${IMP}class Mixin:\n    def test_m(self):\n        assert probe(1) == 2\n\n\nclass Cls(Mixin, TestCase):\n    pass\n"
run_case "mixin self helper control" 0 "${IMP}class Mixin:\n    def test_m(self):\n        self.check()\n\n\nclass Cls(Mixin, TestCase):\n    def check(self):\n        assert probe(1) == 2\n"
run_case "unused mixin control" 0 "${IMP}class Mixin:\n    def test_m(self):\n        pass\n\n\ndef test_a():\n    assert probe(7) == 8\n"
# a walrus at module level binds a test name.
run_case "module walrus lambda refuse" 1 "${IMP}(test_g := lambda: None)\n\n\ndef test_a():\n    assert probe(1) == 2\n" "lambda"
run_case "module walrus function refuse" 1 "${IMP}def check():\n    pass\n\n\n(test_g := check)\n"
run_case "module walrus function control" 0 "${IMP}def check():\n    assert probe(1) == 2\n\n\n(test_g := check)\n"
run_case "module walrus helper name control" 0 "${IMP}(helper_g := lambda: None)\n\n\ndef test_a():\n    assert probe(1) == 2\n"
# a return, break or continue in finally swallows the assertion error.
run_case "finally return refuse" 1 "def test_a(f):\n    try:\n        assert f()\n    finally:\n        return\n"
run_case "finally break refuse" 1 "def test_a(f):\n    for x in f():\n        try:\n            assert x\n        finally:\n            break\n"
run_case "finally cleanup control" 0 "def test_a(f):\n    try:\n        assert f()\n    finally:\n        f.close()\n"
# suppress and the swallowed exception through a variable.
run_case "suppress alias refuse" 1 "import contextlib\n\nsup = contextlib.suppress\n\n\ndef test_a(f):\n    with sup(Exception):\n        assert f()\n"
run_case "exception alias refuse" 1 "E = Exception\n\n\ndef test_a(f):\n    try:\n        assert f()\n    except E:\n        pass\n"
run_case "exception tuple alias refuse" 1 "E = (ValueError, Exception)\n\n\ndef test_a(f):\n    try:\n        assert f()\n    except E:\n        pass\n"
run_case "nullcontext control" 0 "import contextlib\n\n\ndef test_a(f):\n    with contextlib.nullcontext():\n        assert f()\n"
run_case "narrow except control" 0 "E = ValueError\n\n\ndef test_a(f):\n    try:\n        assert f()\n    except E:\n        pass\n"
# a unittest assert context manager is evidence.
run_case "assertNumQueries control" 0 "${IMP}class T(TestCase):\n    def test_a(self):\n        with self.assertNumQueries(3):\n            probe(1)\n"
run_case "assertLogs control" 0 "${IMP}class T(TestCase):\n    def test_a(self):\n        with self.assertLogs('x'):\n            probe(1)\n"
run_case "assertTemplateUsed control" 0 "${IMP}class T(TestCase):\n    def test_a(self):\n        with self.assertTemplateUsed('a.html'):\n            probe(1)\n"
run_case "assertNoLogs control" 0 "${IMP}class T(TestCase):\n    def test_a(self):\n        with self.assertNoLogs('x'):\n            probe(1)\n"
run_case "bare custom assert call refuse" 1 "${IMP}class T(TestCase):\n    def test_a(self):\n        self.assertCustomThing()\n"
run_case "custom assert method with no evidence refuse" 1 "${IMP}class T(TestCase):\n    def assertCustom(self):\n        pass\n\n    def test_a(self):\n        with self.assertCustom():\n            probe(1)\n"
run_case "numpy assert with no argument refuse" 1 "from numpy.testing import assert_allclose as aac\n\n\ndef test_a():\n    aac()\n"
run_case "numpy assert with arguments control" 0 "from numpy.testing import assert_allclose as aac\n\n\ndef test_a(f):\n    aac(f(), 1)\n"
run_case "skipTest ends the test refuse" 1 "${IMP}class T(TestCase):\n    def test_a(self):\n        self.skipTest('no')\n        self.assertEqual(probe(1), 2)\n"
run_case "skipTest in a branch control" 0 "${IMP}class T(TestCase):\n    def test_a(self):\n        if probe(1) != 2:\n            self.skipTest('no')\n        self.assertEqual(probe(1), 2)\n"
run_case "playwright module alias control" 0 "import playwright.sync_api as pw\n\n\ndef test_a(page):\n    pw.expect(page).to_have_title('x')\n"
run_case "playwright from module alias control" 0 "from playwright import sync_api as pw\n\n\ndef test_a(page):\n    pw.expect(page).not_to_have_title('x')\n"
run_case "playwright module alias bare expect refuse" 1 "import playwright.sync_api as pw\n\n\ndef test_a(page):\n    pw.expect(page)\n"
run_case "foreign module expect refuse" 1 "import fake as pw\n\n\ndef test_a(page):\n    pw.expect(page).to_have_title('x')\n"
# the message names the forms and the rewrites.
N=$((N + 1))
d=$(project "c$N" "def test_a():\n    pass\n")
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
for word in 'r.raise_for_status()' 'pytest.raises(E, f)' 'nested helper' 'raise AssertionError' 'pytest.fail' 'self.assert*' 'mock assert_*' 'djtest'; do
  has "$word" "$out" "message names $word"
done
check 1 "$(printf '%s\n' "$out" | grep -c '^FAIL ')" "message is one line per finding"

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

# Python files that hold no test case: the check would pass without reading anything, so it stops with exit 2, as for TS/JS.
N=$((N + 1))
d="$T/c$N"
mkdir -p "$d/scripts" "$d/test"
cp "$CHECK" "$SCRIPTS/lib.sh" "$HELPER" "$d/scripts/"
printf 'def helper(v):\n    return v\n' > "$d/test/test_none.py"
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
check 2 "$?" "python files with no test case: exit code"
has "Python test files exist but hold no test case the check recognises" "$out" "python files with no test case: names the cause"
printf 'def test_a():\n    assert helper(1) == 1\n\n\ndef helper(v):\n    return v\n' > "$d/test/test_none.py"
out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
check 0 "$?" "python file with a case: exit code"
has "ok, every test asserts something" "$out" "python file with a case: passes"
(cd "$d" && python3 -I scripts/assertless_tests_py.py "$d" <(printf 'test/test_none.py\0') "$d/count") > /dev/null 2>&1
check 0 "$?" "case count file: exit code"
check 1 "$(tr -d '[:space:]' < "$d/count")" "case count file: one case read"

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

# TypeScript rule 3: the same check, run through the TS helper. Needs typescript: TC_TEST_TYPESCRIPT_DIR, or the pinned version installed once.
VERSIONS="$REPO_ROOT/skills/scaffold/shared/versions.txt"
TSDIR=${TC_TEST_TYPESCRIPT_DIR:-}
if [ -z "$TSDIR" ]; then
  want=$(awk '$1 == "npm" && $2 == "typescript" { v = $3; sub(/^[^0-9]*/, "", v); print v; exit }' "$VERSIONS")
  cache="${TMPDIR:-/tmp}/tc-test-typescript-$want"
  if ! grep -q "\"version\": \"$want\"" "$cache/node_modules/typescript/package.json" 2> /dev/null; then
    mkdir -p "$cache"
    printf '{"name":"tc-test-typescript","private":true}\n' > "$cache/package.json"
    (cd "$cache" && npm install --no-audit --no-fund --silent --cache "$cache/npmcache" "typescript@$want" > /dev/null 2>&1)
  fi
  TSDIR="$cache/node_modules/typescript"
fi
[ -f "$TSDIR/package.json" ] || { echo "FAIL: no typescript package: set TC_TEST_TYPESCRIPT_DIR" ; exit 1; }

# ts_case <name> <want exit> <body> [finding line]: one test file holding <body>, plus a control that asserts.
ts_case() {
  local d out rc
  N=$((N + 1))
  d="$T/ts$N"
  mkdir -p "$d/scripts" "$d/node_modules"
  cp "$CHECK" "$SCRIPTS/lib.sh" "$REPO_ROOT/skills/scaffold/shared/template-ts/scripts/duplicate-tests-ts.mjs" "$d/scripts/"
  ln -s "$TSDIR" "$d/node_modules/typescript"
  git init -q "$d"
  printf "import { expect, it } from 'vitest';\n\nit('control', () => {\n  expect(1 + 1).toBe(2);\n});\n" > "$d/control.test.ts"
  printf '%b' "$3" > "$d/case.test.ts"
  out=$(cd "$d" && bash scripts/check-duplicate-tests.sh 2>&1)
  rc=$?
  check "$2" "$rc" "ts $1: exit code"
  if [ "$2" -eq 1 ]; then
    has "FAIL case.test.ts:${4:-3}: test has no assertion on a result" "$out" "ts $1: names the file and line"
    has "Fix: assert on the result (expect(...), assert.*, expect.assertions)" "$out" "ts $1: carries the fix line"
  else
    lacks "has no assertion" "$out" "ts $1: no finding"
  fi
}

TIMP="import { assert, describe, expect, it, test } from 'vitest';\n\nfunction probe(a: number) {\n  return a + 1;\n}\n\n"
ts_case "empty test" 1 "${TIMP}it('a', () => {});\n" 7
ts_case "only setup" 1 "${TIMP}it('a', () => {\n  const x = probe(1);\n  console.log(x);\n});\n" 7
ts_case "bare call" 1 "${TIMP}test('a', async () => {\n  await probe(1);\n});\n" 7
ts_case "skip with body" 1 "${TIMP}it.skip('a', () => {\n  probe(1);\n});\n" 7
ts_case "assertless inside describe" 1 "${TIMP}describe('d', () => {\n  it('a', () => {\n    probe(1);\n  });\n});\n" 8
ts_case "todo" 0 "${TIMP}it.todo('a');\nit('b', () => {\n  expect(probe(1)).toBe(2);\n});\n"
ts_case "expect" 0 "${TIMP}it('a', () => {\n  expect(probe(1)).toBe(2);\n});\n"
ts_case "expect arrow expression" 0 "${TIMP}it('a', () => expect(probe(1)).toBe(2));\n"
ts_case "expect.assertions" 0 "${TIMP}it('a', () => {\n  expect.assertions(1);\n});\n"
ts_case "snapshot" 0 "${TIMP}it('a', () => {\n  expect(probe(1)).toMatchSnapshot();\n});\n"
ts_case "rejects" 0 "${TIMP}it('a', async () => {\n  await expect(Promise.reject(new Error('x'))).rejects.toThrow();\n});\n"
ts_case "assert" 0 "${TIMP}it('a', () => {\n  assert.equal(probe(1), 2);\n});\n"
ts_case "expect in callback" 0 "${TIMP}it('a', async () => {\n  await Promise.resolve().then(() => {\n    expect(probe(1)).toBe(2);\n  });\n});\n"
ts_case "same-file helper" 0 "${TIMP}function check(v: number) {\n  expect(v).toBe(2);\n}\n\nit('a', () => {\n  check(probe(1));\n});\n"
ts_case "same-file arrow helper" 0 "${TIMP}const check = (v: number) => {\n  expect(v).toBe(2);\n};\n\nit('a', () => {\n  check(probe(1));\n});\n"
ts_case "helper named expect*" 0 "${TIMP}it('a', () => {\n  expectProbe(probe(1));\n});\n"
ts_case "helper of helper not credited" 1 "${TIMP}function inner(v: number) {\n  expect(v).toBe(2);\n}\n\nfunction outer(v: number) {\n  inner(v);\n}\n\nit('a', () => {\n  outer(probe(1));\n});\n" 15
ts_case "helper without evidence" 1 "${TIMP}function check(v: number) {\n  console.log(v);\n}\n\nit('a', () => {\n  check(probe(1));\n});\n" 11
ts_case "it.each with expect" 0 "${TIMP}it.each([1, 2])('a %s', (n) => {\n  expect(probe(n)).toBeGreaterThan(n);\n});\n"
ts_case "it.each without expect" 1 "${TIMP}it.each([1, 2])('a %s', (n) => {\n  probe(n);\n});\n" 7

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
  has "'vitest/expect-expect': 'error'" "$(cat "$cfg")" "$st: eslint config sets vitest/expect-expect to error"
  has "'vitest/valid-expect': 'error'" "$(cat "$cfg")" "$st: eslint config sets vitest/valid-expect to error (a bare expect(x) fails lint)"
  has '"@vitest/eslint-plugin": "1.6.28"' "$(cat "$SCAFFOLD/$st/template/package.json")" "$st: package.json pins the vitest eslint plugin exactly"
  has "eslint --fix --max-warnings=0" "$(cat "$SCAFFOLD/shared/template-ts/lefthook.yml")" "$st: the commit hook runs eslint at max-warnings 0"
done

echo "seeded-assertless-tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
