"""Characterisation corpus for the four seeded Python helpers.

Usage: characterise.py [--subprocess] [--only <case key>]... record|check <helper-dir> <expected.json>

record runs every case against the helpers in <helper-dir> and writes the
outputs (stdout, stderr, exit code) to <expected.json>. check runs the same
cases and fails on any difference. The stored file was recorded from the
helpers as they stood before the cognitive-complexity refactor (commit
42f26944), so check proves the restructured helpers behave the same.

Outputs are normalised so they do not depend on the machine: the script path,
UUIDs and timestamps, the Python version, the text of a SyntaxError, the
frames of a traceback on stderr (the header and the final exception line are
kept; stdout is compared whole) and, for the exclusion scanner, the order of
lines (a set is iterated there). The one deliberate
wording change, the hint on the duplicate-test parse error, is mapped to the
old text. The TOML reader is forced absent or replaced by a stub so results do
not depend on the interpreter.

By default every case runs in this process: the helper is executed with
runpy.run_path in a fresh namespace, with argv, stdin, stdout, stderr, the
environment, the working directory and the import state set per case and
restored after it. That keeps the run to a few seconds of CPU. --subprocess
runs every case in its own python3 -I process instead, the way the gates run
the helpers; both modes must report the same result against the stored file.
SUBPROCESS_CASES names the cases that always take the subprocess path, with
the reason; it is empty because every case is faithful in this process.

Each case is bounded by CHAR_CASE_SECONDS (default 30); a case that overruns
it is recorded as TIMEOUT, so it differs and is named. Under root the cases
named "unread" cannot run (root reads any file): check prints how many cases
ran and which were skipped, and the caller asserts the total. A case that
swallows the timeout stops the whole run with a TIMEOUT line and exit 3. The
scratch folder is removed on every exit path and any running child is killed.
--only restricts check to the named case keys, for tests of the driver itself.
"""
import atexit
import contextlib
import glob
import importlib.metadata
import inspect
import io
import json
import os
import re
import runpy
import shutil
import signal
import subprocess
import sys
import tempfile
import traceback
import types
from concurrent.futures import ThreadPoolExecutor

SUBPROCESS = "--subprocess" in sys.argv
ONLY, ARGS = [], []
_args = iter(sys.argv[1:])
for _a in _args:
    if _a == "--only":
        _key = next(_args, None)
        if _key is None:
            sys.exit("--only needs a case key")
        ONLY.append(_key)
    else:
        ARGS.append(_a)
if len(ARGS) != 3 + SUBPROCESS:
    sys.exit("usage: characterise.py [--subprocess] [--only <case key>]... record|check <helper-dir> <expected.json>")
ARGS = [a for a in ARGS if a != "--subprocess"]
MODE, HELPERS, EXPECTED = ARGS[0], os.path.abspath(ARGS[1]), os.path.abspath(ARGS[2])
# Case keys that always run as a subprocess, each with the reason. None needs it today.
SUBPROCESS_CASES = {}
CASE_SECONDS = float(os.environ.get("CHAR_CASE_SECONDS", "30"))
W = tempfile.mkdtemp(prefix="py-helpers-char-")
ROOT = os.geteuid() == 0
RESULTS = {}
JOBS = []
SKIPPED = []
COUNTER = [0]
CHILDREN = set()
CURRENT = [""]
ARMED = [False]
FIRED = [0]
STOP_AFTER = 5


def cleanup():
    """Restores the modes inside the scratch folder and removes it."""
    for here, dirs, files in os.walk(W):
        for name in dirs + files:
            with contextlib.suppress(OSError):
                os.chmod(os.path.join(here, name), 0o700)
    shutil.rmtree(W, ignore_errors=True)


def terminate(*_):
    """Kills any running child, removes the scratch folder and ends at once, which a helper cannot catch."""
    for p in list(CHILDREN):
        with contextlib.suppress(OSError):
            p.kill()
    cleanup()
    os._exit(143)


atexit.register(cleanup)
signal.signal(signal.SIGTERM, terminate)


def collapse_frames(text):
    """Drops the frame lines between each Traceback header and its exception line."""
    keep, inside = [], False
    for line in text.splitlines(True):
        if inside and line[:1] in (" ", "\t"):
            continue
        inside = line.startswith("Traceback (most recent call last)")
        keep.append(line)
    return "".join(keep)


def clean(raw, script, sort, stderr=False):
    text = raw.decode("utf-8", "backslashreplace").replace(script, "SCRIPT").replace(os.path.realpath(W), "WORK").replace(W, "WORK")
    text = re.sub(r"[0-9a-f]{8}-[0-9a-f-]{27}", "UUID", text)
    text = re.sub(r"\d{4}-\d\d-\d\dT[\d:]+Z", "TS", text)
    text = re.sub(r"Python \d+\.\d+(\.\d+)?", "Python X", text)
    text = re.sub(r"this Python is \d+\.\d+", "this Python is X.Y", text)
    text = re.sub(r"\(([^()]*)\); (use the project interpreter \(\.venv/bin/python3\) or install a newer Python|repair the syntax error, or put a newer python3 first on the path)", "(MSG); HINT", text)
    if stderr:
        text = collapse_frames(text)
    if sort:
        text = "".join(sorted(text.splitlines(True)))
    return text


class Boom(Exception):
    pass


def fake_dists():
    class Meta(dict):
        def get_all(self, key):
            return self.get(key)

    class Dist:
        def __init__(self, version, requires=None, **meta):
            self.version = version
            self.requires = requires
            self.metadata = Meta(meta)

    return [
        Dist("1.0", ["beta-pkg>=2", "gamma ; extra == 'x'", "zzz-absent", "delta"], Name="alpha", **{"License-Expression": "MIT"}),
        Dist("2.1", ["gamma"], Name="Beta_Pkg", License="BSD-3-Clause"),
        Dist("0.5", Name="gamma", Classifier=["License :: OSI Approved", "License :: OSI Approved :: Apache Software License"]),
        Dist("3", Name="delta", License="UNKNOWN"),
    ]


def toml_module(mode):
    if mode == "block":
        return None
    stub = types.ModuleType("tomllib")
    stub.TOMLDecodeError = Boom

    def loads(text):
        if mode == "stuberr":
            raise Boom("boom at line 1")
        if mode == "stubcov":
            return {"tool": {"coverage": {"run": {"omit": ["gen/*"]}}, "mutmut": {"do_not_mutate": ["gen/*"]}}}
        return {}

    stub.loads = loads
    return stub


# Runs a helper under the same isolated interpreter the gates use, with the stubs above rebuilt from their own source.
LAUNCH = "import importlib.metadata as md, runpy, sys, types\n" + "".join(inspect.getsource(f) + "\n\n" for f in (Boom, fake_dists, toml_module)) + """
mode, script = sys.argv[1], sys.argv[2]
sys.argv = [script] + sys.argv[3:]
sys.modules["tomllib"] = toml_module(mode)
if mode == "block":
    sys.modules["tomli"] = None
dists = fake_dists()
md.distributions = lambda: iter(dists)
runpy.run_path(script, run_name="__main__")
"""


class CaseTimeout(BaseException):
    pass


def overrun(*_):
    """Ends the running case; a case that keeps swallowing it stops the whole run."""
    if not ARMED[0]:
        return
    FIRED[0] += 1
    if FIRED[0] > STOP_AFTER:
        ARMED[0] = False
        signal.setitimer(signal.ITIMER_REAL, 0)
        os.write(2, ("TIMEOUT %s\n" % CURRENT[0]).encode())
        cleanup()
        os._exit(3)
    raise CaseTimeout()


def run_here(script, args, stdin, toml):
    """Runs one helper in this process and returns its stdout bytes, stderr bytes and exit code."""
    saved = (sys.argv, sys.stdin, list(sys.path), dict(os.environ), os.getcwd(), importlib.metadata.distributions)
    modules = {k: sys.modules.get(k, 0) for k in ("tomllib", "tomli")}
    out = io.TextIOWrapper(io.BytesIO(), encoding="utf-8", errors="surrogateescape", write_through=True)
    err = io.TextIOWrapper(io.BytesIO(), encoding="utf-8", errors="backslashreplace", write_through=True)
    code = 0
    alarm_before = signal.getsignal(signal.SIGALRM)
    try:
        os.chdir(W)
        sys.argv = [script] + args
        sys.stdin = io.TextIOWrapper(io.BytesIO(stdin if stdin is not None else b""), encoding="utf-8", errors="surrogateescape")
        sys.modules["tomllib"] = toml_module(toml)
        if toml == "block":
            sys.modules["tomli"] = None
        dists = fake_dists()
        importlib.metadata.distributions = lambda: iter(dists)
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            signal.signal(signal.SIGALRM, overrun)
            FIRED[0] = 0
            ARMED[0] = True
            signal.setitimer(signal.ITIMER_REAL, CASE_SECONDS, 0.05)
            try:
                try:
                    runpy.run_path(script, run_name="__main__")
                except CaseTimeout:
                    raise
                except SystemExit as e:
                    if e.code is None:
                        code = 0
                    elif isinstance(e.code, int):
                        code = e.code
                    else:
                        err.write(str(e.code) + "\n")
                        code = 1
                except BaseException:
                    traceback.print_exc(file=err)
                    code = 1
            except CaseTimeout:
                ARMED[0] = False
                return b"", b"TIMEOUT", -1
    finally:
        ARMED[0] = False
        signal.setitimer(signal.ITIMER_REAL, 0)
        signal.signal(signal.SIGALRM, alarm_before)
        argv, stdin_before, path, environ, cwd, distributions = saved
        sys.argv, sys.stdin, importlib.metadata.distributions = argv, stdin_before, distributions
        sys.path[:] = path
        os.environ.clear()
        os.environ.update(environ)
        os.chdir(cwd)
        for k, v in modules.items():
            if v == 0:
                sys.modules.pop(k, None)
            else:
                sys.modules[k] = v
    return out.buffer.getvalue(), err.buffer.getvalue(), code


def run(helper, args, stdin, toml, key=""):
    script = os.path.join(HELPERS, helper)
    sort = helper == "check-exclude-reasons.py"
    if not SUBPROCESS and key not in SUBPROCESS_CASES:
        o, e, c = run_here(script, args, stdin, toml)
        return {"out": clean(o, script, sort), "err": clean(e, script, sort, True), "code": c}
    p = subprocess.Popen([sys.executable, "-I", "-c", LAUNCH, toml, script] + args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, cwd=W)
    CHILDREN.add(p)
    try:
        so, se = p.communicate(stdin if stdin is not None else b"", timeout=CASE_SECONDS)
    except subprocess.TimeoutExpired:
        p.kill()
        p.communicate()
        return {"out": "", "err": "TIMEOUT", "code": -1}
    finally:
        CHILDREN.discard(p)
    return {"out": clean(so, script, sort), "err": clean(se, script, sort, True), "code": p.returncode}


def cmp(helper, label, args, stdin=None, post=None, toml="block"):
    key = "%s|%s|%s" % (helper, toml, label)
    if ONLY and key not in ONLY:
        return
    if ROOT and "unread" in key:
        SKIPPED.append(key)
        return
    JOBS.append((key, helper, args, stdin, post, toml))


def execute(job):
    key, helper, args, stdin, post, toml = job
    CURRENT[0] = key
    got = run(helper, args, stdin, toml, key)
    if post:
        got["file"] = post()
    return key, got


def w(path, data):
    path = os.path.join(W, path)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, "wb").write(data if isinstance(data, bytes) else data.encode())
    return path


# ---------------- check-comments
CC = "check-comments.py"
srcs = {
 "empty": "", "syntax": "def f(:\n  # x\n", "nested": "class A:\n    # explain why\n    class B:\n        def f(self):\n            # TODO fix\n            return 1\n",
 "deco": "@dec\n# comment between\ndef f():\n    '''doc'''\n", "async": "async def f():\n    # why we wait here for it\n    await x()\n",
 "commented_code": "# x = 1\n# def f():\n#     return 2\n# if a:\n#   b()\n", "noqa": "import os  # noqa: F401\nimport sys  # noqa: F401 -- needed for the plugin hook\nx = 1  # type: ignore[attr-defined] # stub lacks it\ny = 2  # type: ignore\n",
 "licence": "# Copyright 2020 Foo\n# SPDX-License-Identifier: MIT\nx=1\n", "shebang": "#!/usr/bin/env python3\n# -*- coding: utf-8 -*-\nx=1\n",
 "docs": 'def f():\n    """One."""\n\n\ndef g():\n    """Returns a thing that is long long long long long long long long long long long long long long long long long long long."""\n\n\nclass C:\n    """Cls."""\n    def m(self):\n        pass\n',
 "nodoc": "def f():\n    pass\n\nclass C:\n    def m(self):\n        pass\n    def _p(self):\n        pass\n",
 "longline": "# " + "word " * 60 + "\nx = 1\n", "manyblock": "# a\n# b\n# c\n# d\n# e\n# f\nx=1\n",
 "inline": "x = 1  # set x\ny = 2  # because the API demands a two here\n", "trailing": "x = 1 # \n# \n#\n",
 "tabs": "def f():\n\t# tab comment here for why\n\treturn 1\n", "crlf": "# why this\r\nx = 1\r\n", "unicode": "# caf\u00e9 r\u00e9sum\u00e9 why\nx = '\u00e9'\n",
 "lambda": "f = lambda: 1\n# trailing note\n", "match": "x = 1\n",
 "fstring": "x = f'{1}'  # fine reason here ok\n", "multiline": "x = '''\n# not a comment\n'''\n# real comment explaining why\n",
 "todo": "# TODO: fix\n# FIXME\n# XXX hack\n# TODO(me): tidy this later when the API lands\n", "adr": "# ADR-0001 chosen because simple\n# adr: 12\nx=1\n",
 "ruff": "x = 1  # ruff: noqa: E501 -- legacy file\n# pylint: disable=foo -- because\n# pylint: disable=foo\n# nosec\n# mypy: ignore-errors\n# fmt: off\n# isort: skip\n",
 "pragma": "x = 1  # pragma: no cover\nif x:  # pragma: no cover -- unreachable on windows\n    pass\n",
 "nonutf8": b"# caf\xe9\nx=1\n", "bom": b"\xef\xbb\xbf# why\nx=1\n", "nul": b"x = 1\x00\n", "onlycomment": "# just a note\n",
 "decorclass": "@a\n@b\nclass C:\n    pass\n", "overload": "from typing import overload\n@overload\ndef f(a: int) -> int: ...\n@overload\ndef f(a: str) -> str: ...\ndef f(a):\n    return a\n",
 "prop": "class C:\n    @property\n    def x(self):\n        return 1\n    @x.setter\n    def x(self, v):\n        pass\n",
 "dunder": "class C:\n    def __init__(self):\n        pass\n    def __repr__(self):\n        return ''\n",
 "exempt": "def test_x():\n    pass\n\nclass TestA:\n    def test_y(self):\n        pass\n", "wrap": "x = (1 +  # why add\n     2)\n",
}
for i, (k, v) in enumerate(srcs.items()): w(f"cc/{k}.py", v)
w("cc/dir/sub/inner.py", "# ok\nx=1\n")
files = [f"cc/{k}.py" for k in srcs] + ["cc/dir/sub/inner.py", "cc/missing.py", "cc"]
rangeset = ["all", "1-3", "1-1", "2-4,6-9", "100-200"]
optsets = [["--max", "3", "--max-line", "100", "--max-reason", "80"], ["--max", "1", "--max-line", "20", "--max-reason", "10", "--adr"], ["--max", "50", "--max-line", "500", "--max-reason", "400", "--adr"]]
os.chmod(w("cc/unreadable.py", "# x\n"), 0)
files.append("cc/unreadable.py")
for f in files:
    for r in rangeset[:3]:
        cmp(CC, (f, r), optsets[0], f"{f}\t{r}\n".encode())
for f in files[::3]:
    for o in optsets[1:]:
        cmp(CC, (f, "opt"), o, f"{f}\tall\n".encode())
for f in files:
    for r in rangeset[3:]:
        cmp(CC, (f, r), optsets[1], f"{f}\t{r}\n".encode())
cmp(CC, "multi", optsets[1], "".join(f"{f}\tall\n" for f in files).encode())
cmp(CC, "empty stdin", optsets[0], b"")
cmp(CC, "badrange", optsets[0], b"cc/empty.py\tx-y\n")
cmp(CC, "badopt", ["--max", "0", "--max-line", "1", "--max-reason", "1"], b"")

# ---------------- duplicate tests
DT = "duplicate_tests_py.py"
tests = {
 "empty": "", "syntax": "def test_a(:\n", "plain": "def test_a():\n    assert 1\n\ndef test_b():\n    assert 1\n",
 "param": "import pytest\n@pytest.mark.parametrize('x', [1, 2, 2])\ndef test_a(x):\n    assert x\n",
 "param2": "import pytest\nROWS = [(1, 2), (3, 4), (1, 2)]\n@pytest.mark.parametrize('a,b', ROWS)\ndef test_a(a, b):\n    assert a\n",
 "param3": "import pytest\nT = [1, 2]\nT.append(3)\n@pytest.mark.parametrize('a', T)\ndef test_a(a):\n    assert a\n",
 "paramids": "import pytest\n@pytest.mark.parametrize('a', [1, 2], ids=['x', 'x'])\ndef test_a(a):\n    assert a\n",
 "parampytest": "import pytest\n@pytest.mark.parametrize('a', [pytest.param(1, id='p'), pytest.param(1, id='q')])\ndef test_a(a):\n    assert a\n",
 "cls": "class TestA:\n    def test_a(self):\n        assert 1\n    def test_b(self):\n        assert 1\n    class TestInner:\n        def test_c(self):\n            assert 2\n",
 "unittest": "import unittest\nclass T(unittest.TestCase):\n    def test_a(self):\n        self.assertEqual(1, 1)\n    def test_b(self):\n        self.assertEqual(1, 1)\n    async def test_c(self):\n        pass\n",
 "async": "import pytest\n@pytest.mark.asyncio\nasync def test_a():\n    assert 1\nasync def test_b():\n    assert 1\n",
 "deco": "import pytest\n@pytest.fixture\ndef f():\n    return 1\n@pytest.mark.skip\ndef test_a(f):\n    assert f\n",
 "fixture": "import pytest\n@pytest.fixture(params=[1, 1])\ndef f(request):\n    return request.param\ndef test_a(f):\n    assert f\n",
 "nested": "def test_a():\n    def inner():\n        return 1\n    assert inner()\n",
 "lambda": "def test_a():\n    f = lambda x: x\n    assert f(1)\n", "comments": "# c\ndef test_a():\n    # x\n    assert 1  # y\n\ndef test_b():\n    assert 1\n",
 "docstr": 'def test_a():\n    """doc"""\n    assert 1\n\ndef test_b():\n    """other"""\n    assert 1\n',
 "bom": b"\xef\xbb\xbfdef test_a():\n    assert 1\n", "nonutf8": b"# \xe9\ndef test_a():\n    assert 1\n",
 "tabs": "def test_a():\n\tassert 1\n", "crlf": "def test_a():\r\n    assert 1\r\n", "star": "from x import *\ndef test_a():\n    assert y\n",
 "global": "X = 1\ndef test_a():\n    assert X\nX = 2\ndef test_b():\n    assert X\n",
 "conftest_user": "def test_a(tmp_path):\n    assert tmp_path\n", "stack": "import pytest\n@pytest.mark.parametrize('a', [1])\n@pytest.mark.parametrize('b', [2])\ndef test_a(a, b):\n    assert a\n",
 "module_mark": "import pytest\npytestmark = pytest.mark.skip\ndef test_a():\n    assert 1\n", "dict_rows": "import pytest\nD = {'a': 1}\n@pytest.mark.parametrize('k', D)\ndef test_a(k):\n    assert k\n",
 "decorated_cls": "import pytest\n@pytest.mark.usefixtures('x')\nclass TestA:\n    def test_a(self):\n        assert 1\n",
 "ifmain": "def test_a():\n    assert 1\nif __name__ == '__main__':\n    test_a()\n", "try": "try:\n    import x\nexcept ImportError:\n    x = None\ndef test_a():\n    assert x\n",
 "walrus": "def test_a():\n    if (n := 1):\n        assert n\n", "bigtable": "import pytest\nR = [(i, i) for i in range(3)]\n@pytest.mark.parametrize('a,b', R)\ndef test_a(a, b):\n    assert a == b\n",
 "classtable": "import pytest\nclass TestA:\n    R = [1, 1]\n    @pytest.mark.parametrize('a', R)\n    def test_a(self, a):\n        assert a\n",
 "starred": "import pytest\nR = [1]\n@pytest.mark.parametrize('a', [*R, 1])\ndef test_a(a):\n    assert a\n",
 "shadow": "import pytest\nR = [1, 2]\ndef f():\n    R = [3]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "typed": "from typing import List\nR: List[int] = [1, 2]\nimport pytest\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "aug": "import pytest\nR = [1]\nR += [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "tuplebind": "import pytest\nR, S = [1], [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "forbind": "import pytest\nfor R in ([1],):\n    pass\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "withbind": "import pytest\nwith open(__file__) as R:\n    pass\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "importbind": "import pytest\nfrom m import R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "defbind": "import pytest\ndef R():\n    return [1]\n@pytest.mark.parametrize('a', R())\ndef test_a(a):\n    assert a\n",
 "exceptbind": "import pytest\ntry:\n    pass\nexcept Exception as R:\n    pass\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "compbind": "import pytest\nR = [i for i in (1, 2)]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
}
for k, v in tests.items(): w(f"dt/{k}/test_{k}.py", v)
w("dt/conf/conftest.py", "import pytest\n@pytest.fixture\ndef shared():\n    return 1\n")
w("dt/conf/test_c.py", "def test_a(shared):\n    assert shared\ndef test_b(shared):\n    assert shared\n")
w("dt/conf/sub/conftest.py", "def pytest_generate_tests(metafunc):\n    pass\n")
w("dt/conf/sub/test_d.py", "def test_a(x):\n    assert x\n")
w("dt/badconf/conftest.py", "def f(:\n")
w("dt/badconf/test_e.py", "def test_a():\n    assert 1\n")
w("dt/same/test_a.py", "def test_x():\n    assert 1\n")
w("dt/same/test_b.py", "def test_x():\n    assert 1\n")
w("dt/pyproj/pytest.ini", "[pytest]\n")
os.chmod(w("dt/unread/test_u.py", "def test_a():\n    pass\n"), 0)
def dt(label, root, rels):
    COUNTER[0] += 1
    lf = w("dt_list_%d.txt" % COUNTER[0], b"\0".join(r.encode() if isinstance(r, str) else r for r in rels))
    cmp(DT, label, [os.path.join(W, root), lf])
for k in tests: dt(k, f"dt/{k}", [f"test_{k}.py"])
dt("conf", "dt/conf", ["test_c.py", "sub/test_d.py"]); dt("badconf", "dt/badconf", ["test_e.py"])
dt("missing", "dt", ["nope/test_x.py"]); dt("unreadable", "dt/unread", ["test_u.py"])
dt("same", "dt/same", ["test_a.py", "test_b.py"]); dt("empty-list", "dt", [])
dt("all", "dt", [f"{k}/test_{k}.py" for k in tests])
dt("non-utf8-name", "dt", [b"\xff.py"])
cmp(DT, "usage", [])
cmp(DT, "usage2", ["a"])
cmp(DT, "no-list", [W, W + "/absent.txt"])

# ---------------- py-env
PE = "py-env.py"
reqs = {
 "empty": "", "ok": "foo==1.0 \\\n    --hash=sha256:abc123\n", "two": "foo==1.0 \\\n    --hash=sha256:aa \\\n    --hash=sha256:bb\nbar-baz==2.0.1 \\\n    --hash=sha256:cc\n",
 "marker": "foo==1.0 ; python_version < \"3.9\" \\\n    --hash=sha256:aa\n", "extras": "foo[bar,baz]==1.0 \\\n    --hash=sha256:aa\n",
 "comment": "# a comment\nfoo==1.0 \\\n    --hash=sha256:aa\n# another\n", "blank": "\n\nfoo==1.0 \\\n    --hash=sha256:aa\n\n", "crlf": "foo==1.0 \\\r\n    --hash=sha256:aa\r\n",
 "nohash": "foo==1.0\n", "unpinned": "foo>=1.0 \\\n    --hash=sha256:aa\n", "url": "foo @ https://x/y.whl \\\n    --hash=sha256:aa\n", "editable": "-e .\n", "include": "-r other.txt\n",
 "vcs": "git+https://x/y.git#egg=foo\n", "path": "./foo\n", "tilde": "foo~=1.0 \\\n    --hash=sha256:aa\n", "tripleeq": "foo===1.0 \\\n    --hash=sha256:aa\n",
 "index": "--index-url https://x/simple\nfoo==1.0 \\\n    --hash=sha256:aa\n", "index_eq": "--index-url=https://x/simple\n", "idx_bad": "--index-url\n", "idx_extra": "--index-url a b\n", "idx_dash": "--index-url -x\n",
 "requirehashes": "--require-hashes\nfoo==1.0 \\\n    --hash=sha256:aa\n", "prefer": "--prefer-binary\n", "prefer_arg": "--prefer-binary x\n", "unknownopt": "--pre\n", "optbs": "--require-hashes \\\n",
 "shlexbad": "--index-url 'abc\n", "bs_notlast": "foo==1.0 \\ \n    --hash=sha256:aa\n", "bs_nospace": "foo==1.0\\\n    --hash=sha256:aa\n", "hash_nospace": "foo==1.0 \\\n--hash=sha256:aa\n",
 "hash_bad": "foo==1.0 \\\n    notahash\n", "hash_empty": "foo==1.0 \\\n\n", "hash_two": "foo==1.0 \\\n    --hash=sha256:aa --hash=sha256:bb\n", "lastbs": "foo==1.0 \\\n    --hash=sha256:aa \\\n",
 "hash_hash": "foo==1.0 \\\n    --hash=sha256:aa # c\n", "dollar": "foo==1.0 \\\n    --hash=sha256:$X\n", "dollarcomment": "# $X\nfoo==1.0 \\\n    --hash=sha256:aa\n", "tabline": "foo==1.0\t\\\n    --hash=sha256:aa\n",
 "tabcomment": "#\tc\nfoo==1.0 \\\n    --hash=sha256:aa\n", "hashinline": "foo==1.0 # c \\\n    --hash=sha256:aa\n", "loneback": "\\\n", "commentbs": "# c \\\n", "dupe": "foo==1.0 \\\n    --hash=sha256:aa\nFoo==1.0 \\\n    --hash=sha256:bb\n",
 "coding1": "# -*- coding: latin-1 -*-\nfoo==1.0 \\\n    --hash=sha256:aa\n", "coding2": "\n# vim: set fileencoding=utf-8 :\n", "coding3": "\n\n# coding: x\n", "coding_ok": "# not a codin g\nfoo==1.0 \\\n    --hash=sha256:aa\n",
 "bom": b"\xef\xbb\xbffoo==1.0 \\\n    --hash=sha256:aa\n", "nonascii": b"# caf\xc3\xa9\nfoo==1.0 \\\n    --hash=sha256:aa\n", "nul": b"foo==1.0\x00\n", "lonecr": b"foo==1.0\r \\\n", "ff": b"foo==1.0\x0c\n", "del": b"\x7f\n",
 "nonl": "foo==1.0 \\\n    --hash=sha256:aa", "badver": "foo==\n", "gibberish": "!!!\n", "at": "foo@bar\n", "lt": "foo<2\n", "ne": "foo!=2\n", "marker_extra": "foo==1.0 ; extra == 'x' \\\n    --hash=sha256:aa\n",
 "spaces_lead": "  foo==1.0 \\\n    --hash=sha256:aa\n", "indented_comment": "   # c\nfoo==1.0 \\\n    --hash=sha256:aa\n", "hash_leading_tab": "foo==1.0 \\\n\t--hash=sha256:aa\n",
 "hash_alg": "foo==1.0 \\\n    --hash=sha-256:aa\n", "hashhex": "foo==1.0 \\\n    --hash=sha256:xyz\n", "findlinks": "-f https://x\n", "find2": "--find-links a\n", "trusted": "--trusted-host h\n", "nobin": "--no-binary :all:\n",
 "editable_long": "--editable .\n", "constraint": "-c c.txt\n", "svn": "svn+http://x\n", "slash": "/abs/path\n", "dotpath": "../x\n", "multiple_issues": "foo==1.0\nbar==2\n",
}
for k, v in reqs.items(): w(f"pe/{k}.txt", v)
w("pe/unreadable.txt", "foo==1.0\n"); os.chmod(W + "/pe/unreadable.txt", 0)
for k in list(reqs) + ["unreadable", "missing"]:
    cmp(PE, ("lic", k), ["licences", f"pe/{k}.txt", "prod"]); cmp(PE, ("lic-all", k), ["licences", f"pe/{k}.txt", "all"])
inst = "".join("%s==%s \\\n    --hash=sha256:aa\n" % x for x in (("alpha", "1.0"), ("beta-pkg", "2.1"), ("gamma", "0.5"), ("delta", "3")))
w("pe/installed.txt", inst)
w("pe/installed_marker.txt", inst + 'zzz-absent==1 ; python_version < "2" \\\n    --hash=sha256:aa\n')
w("pe/installed_missing.txt", inst + "zzz-absent==1 \\\n    --hash=sha256:aa\n")
w("pe/installed_subset.txt", inst.split("beta")[0])
w("pe/installed_wrongver.txt", "alpha==9.9 \\\n    --hash=sha256:aa\n")
for k in ("installed", "installed_marker", "installed_missing", "installed_subset", "installed_wrongver"):
    for sc in ("prod", "all"):
        cmp(PE, ("lic", k, sc), ["licences", "pe/%s.txt" % k, sc])
def sbomcmp(label, req, out):
    outp = os.path.join(W, out)
    def post():
        try: return re.sub(r'("timestamp": ")[^"]+|("serialNumber": ")[^"]+', r"\1\2X", open(outp).read())
        except OSError: return None
    if os.path.exists(outp): os.remove(outp)
    cmp(PE, label, ["sbom", req, out], post=post)
for k in ["empty", "ok", "nohash", "bom", "installed", "installed_marker", "installed_missing", "installed_subset", "installed_wrongver"]:
    if os.path.exists(f"{W}/pe/{k}.txt"): sbomcmp(("sbom", k), f"pe/{k}.txt", f"pe/out_{k}.json")
sbomcmp(("sbom", "unwritable"), "", "nodir/x/out.json")
sbomcmp(("sbom", "noreq"), "", "pe/out_noreq.json")
cmp(PE, "lic-empty-req", ["licences", "", "prod"]); cmp(PE, "lic-empty-req-all", ["licences", "", "all"])
for k, v in {"valid": '{"bomFormat":"CycloneDX","components":[{}]}', "nocomp": '{"bomFormat":"CycloneDX","components":[]}', "notdict": "[]", "badjson": "{", "wrongfmt": '{"bomFormat":"x","components":[{}]}', "compnotlist": '{"bomFormat":"CycloneDX","components":1}', "empty": ""}.items():
    w(f"pe/sbom_{k}.json", v); cmp(PE, ("check", k), ["check", f"pe/sbom_{k}.json"])
cmp(PE, "check-missing", ["check", "pe/none.json"])
for a in [[], ["x"], ["licences"], ["licences", "a"], ["sbom", "a"], ["check"], ["licences", "a", "b", "c"]]: cmp(PE, ("usage", tuple(a)), a)

# ---------------- exclude-reasons
ER = "check-exclude-reasons.py"
def er(label, name, body, extra=(), modes=("block",)):
    COUNTER[0] += 1
    p = w(f"er/{COUNTER[0]}_{label}/{name}", body)
    for m in modes:
        cmp(ER, (label, name), [os.path.relpath(p, W)] + list(extra), toml=m)
toml = {
 "empty": "", "notool": "[project]\nname='x'\n", "cov_ok": "[tool.coverage.run]\n# reason: generated bindings are not hand written code\nomit = [\"gen/*\"]\n",
 "cov_noreason": "[tool.coverage.run]\nomit = [\"gen/*\"]\n", "cov_default": "[tool.coverage.run]\nomit = [\"tests/*\", \"*/__init__.py\"]\n",
 "cov_shared": "[tool.coverage.run]\nomit = [\"a/*\", \"b/*\"]\n", "cov_multi": "[tool.coverage.run]\nomit = [\n  # reason: vendored third party code is not ours\n  \"vendor/*\",\n  \"gen/*\",\n]\n",
 "cov_keyreason": "[tool.coverage.report]\n# reason: the lines below cannot run in a test\nexclude_lines = [\"pragma: no cover\"]\n",
 "cov_exclude_also": "[tool.coverage.report]\nexclude_also = [\"def __repr__\", \"raise NotImplementedError\"]\n", "cov_include": "[tool.coverage.run]\n# reason: only measure the application package\ninclude = [\"src/*\"]\n",
 "cov_source": "[tool.coverage.run]\nsource = [\"src\"]\nsource_pkgs = [\"pkg\"]\n", "cov_fail": "[tool.coverage.report]\nfail_under = 80\n[tool.coverage.run]\nfail_under = 90.5\n",
 "cov_fail_str": "[tool.coverage.report]\nfail_under = \"80\"\n", "cov_str": "[tool.coverage.run]\nomit = \"gen/*\"\n", "cov_dyn": "[tool.coverage.run]\nomit = [x]\n", "cov_int": "[tool.coverage.run]\nomit = [1, 2]\n",
 "cov_dotted": "[tool.coverage]\nrun.omit = [\"gen/*\"]\n", "cov_inline": "[tool]\ncoverage = { run = { omit = [\"gen/*\"] } }\n", "cov_inline2": "tool = { coverage = { run = { omit = [\"a\"] } } }\n",
 "mut_ok": "[tool.mutmut]\n# reason: generated code is not worth mutating at all\ndo_not_mutate = [\"gen/*\"]\n", "mut_inc": "[tool.mutmut]\npaths_to_mutate = [\"src/\"]\nsource_paths = [\"src/\"]\n", "mut_exc": "[tool.mutmut]\npaths_to_exclude = [\"a\"]\n",
 "dup": "[tool.coverage.run]\nomit = [\"a\"]\nomit = [\"b\"]\n", "dup_table": "[tool.coverage.run]\nomit = [\"a\"]\n[tool.coverage.run]\nomit = [\"b\"]\n", "redefined": "a = 1\n[a]\nb = 2\n", "key_redefined": "a = 1\na.b = 2\n",
 "syntax": "[tool.coverage.run\nomit = []\n", "badkey": "= 1\n", "noequal": "a 1\n", "missingvalue": "a =\n", "unterminated": "a = \"abc\n", "unterminated_ml": "a = \"\"\"abc\n", "unterminated_lit": "a = 'abc\n",
 "ml": "[tool.coverage.run]\nomit = [\"\"\"\ngen/*\"\"\"]\n", "ml_lit": "a = '''\nx\n'''\n", "ml_esc": "a = \"\"\"x\\\"y\"\"\"\n", "esc": "[tool.coverage.run]\nomit = [\"a\\n\\t\\\"\\\\\\r\\q\"]\n", "lit": "[tool.coverage.run]\nomit = ['a\\b']\n",
 "arr_bad": "a = [1 2]\n", "arr_trailing": "a = [1, 2,]\n", "arr_nested": "a = [[1], [2, 3]]\n", "arr_comments": "a = [\n  1, # one\n  # standalone\n  2\n]\n", "arr_unterminated": "a = [1,\n",
 "inl_bad": "a = {b = 1 c = 2}\n", "inl": "a = {b = 1, c = \"x\"}\n", "inl_nested": "a = {b = {c = 1}}\n", "inl_unterminated": "a = {b = 1\n", "inl_dup": "a = {b = 1, b = 2}\n",
 "trail": "a = 1 b\n", "aot": "[[tool.x]]\na = 1\n[[tool.x]]\na = 2\n", "aot_sub": "[[a]]\nb = 1\n[a.c]\nd = 2\n", "aot_bad": "[[a]\n", "hdr_bad": "[a]]\n", "hdr_quoted": "[\"a.b\".'c']\nd=1\n", "hdr_spaces": "[ a . b ]\nc=1\n",
 "key_quoted": "\"a b\" = 1\n'c' = 2\n", "key_dotted_sp": "a . b = 1\n", "date": "a = 1979-05-27T07:32:00Z\n", "float": "a = 3.14\nb = 1e5\nc = +1\n", "bool": "a = true\n",
 "crlf": "[tool.coverage.run]\r\n# reason: generated bindings are not hand written code\r\nomit = [\"gen/*\"]\r\n", "comment_inline": "[tool.coverage.run]\nomit = [\"gen/*\"] # reason: generated bindings are not hand written\n",
 "reason_short": "[tool.coverage.run]\n# reason: no\nomit = [\"gen/*\"]\n", "reason_placeholder": "[tool.coverage.run]\n# reason: todo todo todo\nomit = [\"gen/*\"]\n", "reason_seg": "[tool.coverage.run]\n# reason: gen gen gen\nomit = [\"gen/*\"]\n",
 "reason_repeat": "[tool.coverage.run]\n# reason: aaa bbb ccc ddd\nomit = [\"gen/*\"]\n", "unicode": "[tool.coverage.run]\n# reason: caf\u00e9 r\u00e9sum\u00e9 are generated artefacts here\nomit = [\"g/*\"]\n",
 "unicode_key": "\u00e9 = 1\n", "bomfile": "\ufeff[tool.coverage.run]\nomit = []\n", "cov_empty_arr": "[tool.coverage.run]\nomit = []\n", "include_mixed": "[tool.coverage.run]\ninclude = [\"a\", \"b\"]\n",
 "tool_notab": "tool = 1\n", "tool_arr": "[[tool]]\na = 1\n", "cov_notab": "[tool]\ncoverage = 1\n", "mix": "[tool.coverage.run]\nomit = [\"a\", \"tests/*\", \"b\"]\ninclude = [\"c\"]\n[tool.coverage.report]\nfail_under = 70\nexclude_lines = [\"x\"]\n[tool.mutmut]\ndo_not_mutate=[\"z\"]\n",
 "literal_differs": "[tool.coverage.run]\nomit = [\"\"\"a\"\"\"]\n", "esc_differs": "[tool.coverage.run]\nomit = [\"\\u0041\"]\n", "only_ws": "   \n\n  \n", "only_comments": "# a\n# b\n",
 "tabs": "[tool.coverage.run]\n\tomit = [\"a\"]\n", "bare_cr": "a = 1\r b = 2\n", "deep": "[a.b.c.d]\ne = 1\n[a.b]\nf = 2\n", "reopen_after_sub": "[a.b]\nx=1\n[a]\ny=2\n",
 "reopen_sub_of_value": "[a]\nb = 1\n[a.b.c]\nd = 1\n", "arr_in_path": "[[a]]\n[a.b]\n[[a.c]]\nd = 1\n",
}
for k, v in toml.items(): er("toml_" + k, "pyproject.toml", v, modes=("block", "stubempty", "stuberr"))
for k in ("cov_ok", "cov_multi", "cov_noreason", "mut_ok", "cov_fail", "mix"): er("toml_stubcov_" + k, "pyproject.toml", toml[k], modes=("stubcov",))
er("toml_other_name", "ruff.toml", toml["cov_ok"]); er("toml_other2", "foo.toml", toml["cov_noreason"])
ini = {
 "empty": "", "setupcfg_ok": "[coverage:run]\n# reason: generated bindings are not hand written code\nomit =\n    gen/*\n", "noreason": "[coverage:run]\nomit =\n    gen/*\n    vendor/*\n", "default": "[coverage:run]\nomit =\n    tests/*\n",
 "oneline": "[coverage:run]\nomit = gen/*\n", "oneline_multi": "[coverage:run]\nomit = gen/*\n    vendor/*\n", "report": "[coverage:report]\nexclude_lines =\n    pragma: no cover\n    def __repr__\nfail_under = 85\n",
 "fail_under_run": "[coverage:run]\nfail_under = 90\n", "fail_under_bad": "[coverage:report]\nfail_under = abc\n", "fail_twice": "[coverage:report]\nfail_under = 10\nfail_under = 20\n",
 "include": "[coverage:run]\n# reason: only measure the application package\ninclude =\n    src/*\n", "mutmut": "[mutmut]\n# reason: generated code is not worth mutating\ndo_not_mutate =\n    gen/*\npaths_to_mutate = src/\n",
 "dupkey": "[coverage:run]\nomit =\n    a\nomit =\n    b\n", "dupsection": "[coverage:run]\nomit = a\n[coverage:run]\nomit = b\n", "dupsection_strict": "[coverage:run]\nomit = a\n[coverage:run]\nomit = a\n",
 "colon": "[coverage:run]\nomit: gen/*\n", "colon_sp": "[coverage:run]\nOmit = gen/*\n", "semicolon": "[coverage:run]\n; reason: generated bindings are not hand written code\nomit = gen/*\n", "hashcomment": "[coverage:run]\n# a\n# reason: generated bindings are not hand written code\nomit =\n    gen/*\n",
 "inline_comment": "[coverage:run]\nomit =\n    gen/*  # why\n", "syntax": "[coverage:run\nomit = a\n", "nosection": "omit = a\n", "badline": "[coverage:run]\nnotakey\n", "continuation_blank": "[coverage:run]\nomit =\n    a\n\n    b\n",
 "continuation_comment": "[coverage:run]\nomit =\n    a\n    # c\n    b\n", "tab_cont": "[coverage:run]\nomit =\n\ta\n\tb\n", "crlf": "[coverage:run]\r\n# reason: generated bindings are not hand written code\r\nomit =\r\n    gen/*\r\n",
 "mismatch": "[coverage:run]\nomit = a\n  b\n", "value_with_eq": "[coverage:run]\nomit = a=b\n", "plain_section": "[run]\nomit = a\n", "tox": "[coverage:run]\nomit = a\n[testenv]\ncommands = x\n", "section_space": "[ coverage:run ]\nomit = a\n",
 "sec_trailing": "[coverage:run]  \nomit = a\n", "interp": "[coverage:run]\nomit = %(x)s\n", "unicode": "[coverage:run]\n# reason: caf\u00e9 r\u00e9sum\u00e9 are generated artefacts here\nomit = g/*\n", "empty_value": "[coverage:run]\nomit =\n", "indent_key": "[coverage:run]\n  omit = a\n",
 "dup_fail": "[coverage:run]\nfail_under = 1\n[coverage:report]\nfail_under = 2\n", "nonnum_ws": "[coverage:report]\nfail_under =   80  \n", "mutmut_dup": "[mutmut]\npaths_to_mutate = a\n[mutmut]\npaths_to_mutate = b\n",
 "key_ws": "[coverage:run]\nomit  =  a\n", "comment_between": "[coverage:run]\nomit = a\n# note\n    b\n", "bare_cr": "[coverage:run]\nomit = a\r\n", "bom": "\ufeff[coverage:run]\nomit = a\n",
}
for k, v in ini.items():
    er("setupcfg_" + k, "setup.cfg", v); er("toxini_" + k, "tox.ini", v)
    er("coveragerc_" + k, ".coveragerc", v.replace("coverage:", ""))
er("ini_unknown_name", "pytest.ini", ini["setupcfg_ok"])
jscpd = {"ok": '{"ignore": ["**/node_modules/**"]}', "extra": '{"ignore": ["a/*", "b/*"]}', "noignore": "{}", "bad": "{", "list": "[]", "dup": '{"a": 1, "a": 2}', "notstr": '{"ignore": [1]}', "notlist": '{"ignore": "a"}', "dup_entry": '{"ignore": ["a/*", "a/*", "b"]}',
         "multiline": '{\n  "ignore": [\n    "a/*",\n    "a/*"\n  ]\n}', "default": '{"ignore": ["**/*.min.js", "**/dist/**"]}', "unicode": '{"ignore": ["caf\\u00e9"]}', "unicode_raw": '{"ignore": ["caf\u00e9"]}', "esc": '{"ignore": ["a\\\\b", "a\\"b"]}', "dupafter": '{"ignore": ["x"], "other": ["x"]}', "empty": ""}
for k, v in jscpd.items(): er("jscpd_" + k, ".jscpd.json", v)
w("er/bin/pyproject.toml", b"\xff\xfe\x00"); cmp(ER, "nonutf8", ["er/bin/pyproject.toml"])
w("er/bin2/setup.cfg", b"[a]\n\xe9=1\n"); cmp(ER, "nonutf8-ini", ["er/bin2/setup.cfg"])
os.chmod(w("er/unread/pyproject.toml", "a=1\n"), 0); cmp(ER, "unreadable", ["er/unread/pyproject.toml"])
cmp(ER, "missing", ["er/none/pyproject.toml"]); cmp(ER, "noargs", [])
cmp(ER, "multi", [p for p in sorted(os.path.relpath(x, W) for x in glob.glob(W + "/er/*/*") if os.path.isfile(x) and os.access(x, os.R_OK))])
cmp(ER, "dir", ["er"])

# ---------------- check-comments: docstring entries, top-of-file chains, placement, bracketed and aside rules
def licence_text(name):
    text = open(os.path.join(HELPERS, "check-comments.licences.txt"), encoding="utf-8").read()
    block = text.split("@@ " + name, 1)[1].split("@@", 1)[0]
    return [x for x in block.splitlines() if x.strip()]


mit = licence_text("MIT")
apache = licence_text("Apache-2.0")
extra_cc = {
 "sphinx": 'def f(a, b):\n    """Add things.\n\n    :param a: first\n    :param b: second\n    :param zzz: not real\n    :param a: again\n    :returns: sum\n    :raises ValueError: when bad\n    :raises KeyError: never raised\n    :rtype: int\n    :type a: int\n    :weird x: odd\n    """\n    if a:\n        raise ValueError("x")\n    return a + b\n',
 "sphinx_attr": 'class C:\n    """Holds.\n\n    :ivar count: how many\n    :cvar name: the label\n    :ivar nope: absent\n    :param size: init size\n    """\n    name = "x"\n\n    def __init__(self, size):\n        self.count = size\n',
 "sphinx_noreturn": 'def f(a):\n    """Do.\n\n    :returns: nothing real\n    :rtype: None\n    :yields: never\n    """\n    print(a)\n',
 "sphinx_yield": 'def f(a):\n    """Gen.\n\n    :yields: numbers\n    :ytype: int\n    """\n    yield a\n',
 "bare_returns": 'def g(x):\n    """Do it.\n\n    Returns:\n        the value computed here\n    Raises:\n        ValueError when the thing is bad\n    """\n    if x:\n        raise ValueError\n    return x\n',
 "bare_none": 'def g(x):\n    """Do it.\n\n    Returns:\n        the value computed here\n    Raises:\n        ValueError when the thing is bad\n    """\n    print(x)\n',
 "bare_w11": 'def g(x) -> int:\n    """Do it.\n\n    Returns:\n        w w w w w w w w w w w\n    """\n    return x\n',
 "bare_w12": 'def g(x) -> int:\n    """Do it.\n\n    Returns:\n        w w w w w w w w w w w w\n    """\n    return x\n',
 "bare_w13": 'def g(x) -> int:\n    """Do it.\n\n    Returns:\n        w w w w w w w w w w w w w\n    """\n    return x\n',
 "bare_long": 'def g(x) -> int:\n    """Do it.\n\n    Returns:\n        a long entry that has more than twelve words in it so it counts as prose here\n    Yields:\n        one\n    """\n    return x\n',
 "bare_twice": 'def g(x) -> int:\n    """Do it.\n\n    Returns:\n        first\n        second\n    Raises:\n        A\n        B\n    """\n    raise A\n',
 "entries": 'def f(a, *args, k=1, **kw):\n    """Do.\n\n    Args:\n        a (int): first\n        *args: rest\n        k: keyword\n        **kw: more\n        a: again\n        z: unknown\n    Attributes:\n        q: nothing\n    Examples:\n        a: example\n    Notes:\n        a: note\n    """\n',
 "entries_cont": 'def f(a):\n    """Do.\n\n    Args:\n        a: first line\n            continued one\n            continued two\n            continued three\n        b: unknown\n    """\n',
 "entries_long": 'def f(a):\n    """Do.\n\n    Args:\n        a: ' + "long " * 40 + '\n    """\n',
 "class_body": 'class C:\n    """Holds.\n\n    Attributes:\n        x: field\n        y: annotated\n        z: self attr\n        p: property\n        w: tuple a\n    """\n    x = 1\n    y: int = 2\n    (w, v) = (1, 2)\n\n    @property\n    def p(self):\n        return 1\n\n    def __init__(self, size):\n        self.z = size\n        self.q, self.r = 1, 2\n        self.s += 1\n        self.t: int = 3\n        other.u = 1\n',
 "class_noinit": 'from dataclasses import dataclass\n@dataclass\nclass C:\n    """Holds.\n\n    Args:\n        a: field a\n        b: field b\n    """\n    a: int\n    b: str = ""\n    c = 1\n',
 "module_doc": '"""Module.\n\nAttributes:\n    X: a value\n    Y: a pair\n    Z: not here\n"""\nX = 1\nY, Q = 1, 2\n',
 "module_raise": '"""Module.\n\nRaises:\n    ValueError when imported wrong\n"""\nraise ValueError("x")\n',
 "stub": 'def f(a) -> int:\n    """Do.\n\n    Returns:\n        a number\n    """\n    ...\n\n\ndef g(a):\n    """Do.\n\n    Returns:\n        a number\n    """\n    raise NotImplementedError\n',
 "raise_forms": 'import errors\n\n\ndef f(a):\n    """Do.\n\n    Raises:\n        ValueError: one\n        Other: two\n        Third: three\n    """\n    if a:\n        raise ValueError("x")\n    if a > 1:\n        raise errors.Other\n    raise\n',
 "ret_none": 'def f(a):\n    """Do.\n\n    Returns:\n        nothing\n    """\n    return None\n',
 "ret_annot": 'from typing import Optional\n\n\ndef f(a) -> Optional[int]:\n    """Do.\n\n    :returns: a number\n    """\n    print(a)\n\n\ndef g(a) -> "List[int]":\n    """Do.\n\n    :returns: a list\n    """\n    print(a)\n',
 "async_doc": 'async def f(a):\n    """Do.\n\n    Args:\n        a: value\n    Returns:\n        done\n    """\n    return await a\n',
 "nested_scope": 'def f(a):\n    """Do.\n\n    Raises:\n        ValueError: inner\n    """\n    def inner():\n        raise ValueError\n    return inner\n',
 "single_quote": "def f():\n    '''One line prose.\n\n    Two line prose.\n    Three line prose.\n    '''\n",
 "raw_doc": 'def f():\n    r"""Raw docstring with prose.\n\n    Second prose line.\n    Third prose line.\n    """\n',
 "doc_blank": 'def f():\n    """\n\n    Only a body line.\n\n    Another one.\n    Yet another one.\n    """\n',
 "chain_plain": "# one\n# two\n# three\n\n# four\n# five\n\nx = 1\n",
 "chain_gap": "# one\n\n# two\n\n# three\n\n# four\nx = 1\n",
 "chain_lic_mit": "\n".join("# " + x for x in mit) + "\nx = 1\n",
 "chain_lic_extra": "\n".join("# " + x for x in mit) + "\n# And one more sentence of our own.\nx = 1\n",
 "chain_lic_partial": "\n".join("# " + x for x in mit[:1]) + "\nx = 1\n",
 "chain_lic_apache": "\n".join("# " + x for x in apache) + "\n\nx = 1\n",
 "chain_lic_wrap": "# " + " ".join(mit[0].split()[:8]) + "\n# " + " ".join(mit[0].split()[8:]) + "\nx = 1\n",
 "chain_spdx": "# SPDX-License-Identifier: MIT\nx = 1\n",
 "chain_spdx_or": "# SPDX-License-Identifier: MIT OR Apache-2.0\n# SPDX-License-Identifier: (MIT AND BSD-3-Clause)\nx = 1\n",
 "chain_spdx_with": "# SPDX-License-Identifier: GPL-2.0-only WITH Classpath-exception-2.0\nx = 1\n",
 "chain_spdx_bad": "# SPDX-License-Identifier: NOPE\n# SPDX-License-Identifier: MIT WITH NOPE\n# SPDX-License-Identifier: MIT WITH\n# SPDX-License-Identifier: (MIT\n# SPDX-License-Identifier:\n# SPDX-License-Identifier: MIT Apache-2.0\nx = 1\n",
 "chain_spdx_exc_first": "# SPDX-License-Identifier: Classpath-exception-2.0\nx = 1\n",
 "chain_copyright": "# Copyright (c) 2020 Example Holder\n# Copyright 2021, 2022-2023 Someone Else <a@b.c>\n# (c) 2020 X\n# Copyright\n# Copyright 2020\n# copyright 2020 Lower Holder\nx = 1\n",
 "chain_copyright_long": "# Copyright (c) 2020 " + "Holder " * 20 + "\nx = 1\n",
 "chain_mixed": "# Copyright 2020 Example Holder\n# SPDX-License-Identifier: MIT\n# why this module exists\n# and more why\n# and more\n# and even more\nx = 1\n",
 "chain_shebang_lic": "#!/usr/bin/env python3\n# SPDX-License-Identifier: MIT\n# Copyright 2020 Example Holder\nx = 1\n",
 "chain_after_doc": '"""Doc."""\n# one\n# two\n# three\n# four\n# five\nx = 1\n',
 "chain_only_licence": "# SPDX-License-Identifier: MIT\n",
 "chain_title": "# MIT License\n# Copyright 2020 Example Holder\nx = 1\n",
 "chain_title_long": "# This Is A Very Long Title Line\nx = 1\n",
 "chain_numbered": "# 1. Redistributions of source code\nx = 1\n",
 "placement_if": "if x:\n    # on the branch\n    y = 1\nelse:\n    # on the else\n    y = 2\ntry:\n    pass\nfinally:\n    # on finally\n    pass\n",
 "placement_elif": "if x:\n    y = 1\n# between branches\nelif z:\n    y = 2\n",
 "placement_func": "def f():\n    # inside the function\n    return 1\n\n\ndef g():\n    x = 1\n    # after code\n    return x\n",
 "placement_class": "class C:\n    # inside class before member\n    x = 1\n    # between members\n    y = 2\n\n    # above a method\n    def m(self):\n        pass\n",
 "placement_args": "f(\n    # before first arg\n    1,\n    # before second\n    2,\n    k=3,\n)\n",
 "placement_dict": "D = {\n    # entry note\n    'a': 1,\n    # another note\n    'b': 2,\n    **other,\n}\n",
 "placement_list": "L = [\n    # one\n    1,\n    # two\n    2,\n]\nT = (\n    # x\n    1,\n)\nS = {\n    # s\n    1,\n}\n",
 "placement_lambda": "f = (\n    # note\n    lambda x: x\n)\n",
 "placement_params": "def f(\n    # first param note\n    a,\n    # second param note\n    b,\n):\n    return a\n",
 "placement_end": "x = 1\n# trailing at the end of the file\n",
 "placement_deco": "@dec\n# between decorator and def\ndef f():\n    pass\n\n\n# above decorator\n@dec\ndef g():\n    pass\n",
 "placement_blank": "x = 1\n\n# after a blank line\ny = 2\n\n\n# two blanks then the end\n",
 "placement_with": "with a:\n    # note on with body\n    pass\nfor i in x:\n    # note on for body\n    pass\nwhile x:\n    # note on while\n    pass\n",
 "placement_match": "x = 1\n# note\ndef f():\n    pass\n",
 "placement_comp": "x = [\n    # note\n    i for i in y\n]\n",
 "placement_string": "x = (\n    # note\n    'a'\n    'b'\n)\n",
 "placement_return": "def f():\n    return (\n        # note\n        1\n    )\n",
 "placement_nested_def": "def f():\n    def g():\n        pass\n    # note above statement in a function\n    return g\n",
 "bracketed": "# (all in brackets)\n# [also brackets]\n# {braces}\nx = 1\n# (partly) bracketed text\ny = 2\n# real sentence (and an aside here)\nz = 3\n",
 "bracketed_multi": "# (first\n# second)\nx = 1\n",
 "aside": "# explains why (an aside) here\nx = 1\n# fine\ny = 2  # reason for the step (an aside)\n",
 "aside_nested": "# (a (b) c) d\nx = 1\n# call f() works\ny = 2\n# empty () brackets\nz = 3\n# see (   ) blank\nw = 4\n",
 "aside_directive": "x = 1  # noqa: E501 -- reason words (an aside) here\ny = 2  # noqa: E501 -- the long line is a url\n# noqa\nz = 3  # noqa -- two words\n",
 "directive_forms": "x = 1  # noqa:E501 -- reason of words here\ny = 2  # type: ignore[x] -- reason of words here\nz = 3  # pragma: no cover -- reason of words here\nw = 4  # pylint: disable=x -- reason of words here\n",
 "directive_weak": "x = 1  # noqa: E501 -- todo todo todo\ny = 2  # noqa: E501 -- fixme\nz = 3  # noqa: E501 -- a b\nw = 4  # noqa: E501 -- aaa aaa aaa aaa\n",
 "directive_long": "x = 1  # noqa: E501 -- " + "reason " * 30 + "\n",
 "directive_own_line": "# noqa: E501 -- reason of words here\n# type: ignore\nx = 1\n",
 "directive_multi": "x = 1  # noqa: E501, F401 -- reason of words here\ny = 2  # ruff: noqa: E501 -- reason of words here\n",
 "directive_case": "x = 1  # NOQA: E501 -- reason of words here\ny = 2  # Type: Ignore\nz = 3  # nosec B101 -- reason of words here\n",
 "trailing_forms": "x = 1  # trailing words here\ny = [  # trailing on bracket\n    1,\n]\ndef f():  # trailing on def\n    pass\n",
 "length_block": "# 1\n# 2\n# 3\n# 4\n# 5\nx = 1\n# a\n# b\n# c\n# d\n# e\n# f\ny = 2\n",
 "length_line": "# " + "x" * 120 + "\nx = 1\n",
 "docstring_lines": 'def f():\n    """One.\n\n    Two.\n    Three.\n    Four.\n    Five.\n    Six.\n    """\n\n\nclass C:\n    """One.\n    Two.\n    Three.\n    Four.\n    Five.\n    """\n\n    def m(self):\n        """Only one."""\n',
 "docstring_changed": 'def f():\n    """One.\n    Two.\n    Three.\n    Four.\n    Five.\n    Six.\n    """\n',
 "commented_code_forms": "# x = 1\n# print(x)\n# def f():\n# class C:\n# import os\n# for i in x:\n# return 1\n# not code here\n",
}
for k, v in extra_cc.items():
    w(f"cc2/{k}.py", v)
    for r in ("all", "1-2", "5-9"):
        for oi in (0, 1):
            cmp(CC, ("x", k, r, oi), optsets[oi], f"cc2/{k}.py\t{r}\n".encode())
tight = ["--max", "1", "--max-line", "200", "--max-reason", "200"]
for k in extra_cc:
    for m in ("1", "2"):
        cmp(CC, ("x-tight", k, m), ["--max", m, "--max-line", "200", "--max-reason", "200"], f"cc2/{k}.py\tall\n".encode())
cmp(CC, "x-multi", optsets[1], "".join(f"cc2/{k}.py\tall\n" for k in extra_cc).encode())
cmp(CC, "x-multi-0", optsets[0], "".join(f"cc2/{k}.py\tall\n" for k in extra_cc).encode())

# ---------------- duplicate-test scope rules: rebinding in classes, comprehensions, lambdas, defaults, global and nonlocal
scope = {
 "class_rebind": "import pytest\nR = [1, 1]\nclass A:\n    R = [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "class_rebind_after": "import pytest\nclass A:\n    R = [2]\nR = [1, 1]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "class_inner_param": "import pytest\nclass A:\n    R = [1, 1]\n    class B:\n        R = [3]\n    @pytest.mark.parametrize('a', R)\n    def test_a(self, a):\n        assert a\n",
 "comp_rebind": "import pytest\nR = [1, 1]\nX = [R for R in (1, 2)]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "comp_rebind_set": "import pytest\nR = [1, 1]\nX = {R for R in (1, 2)}\nY = {R: 1 for R in (1, 2)}\nZ = (R for R in (1, 2))\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "comp_walrus": "import pytest\nR = [1, 1]\nX = [(R := i) for i in (1, 2)]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "lambda_param": "import pytest\nR = [1, 1]\nf = lambda R: R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "lambda_default": "import pytest\nR = [1, 1]\nf = lambda x=R: x\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "lambda_kwonly": "import pytest\nR = [1, 1]\nf = lambda *R, **S: R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_param": "import pytest\nR = [1, 1]\ndef f(R):\n    return R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_default": "import pytest\nR = [1, 1]\ndef f(x=R):\n    return x\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_local_assign": "import pytest\nR = [1, 1]\ndef f():\n    R = [2]\n    return R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_global": "import pytest\nR = [1, 1]\ndef f():\n    global R\n    R = [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_global_aug": "import pytest\nR = [1, 1]\ndef f():\n    global R\n    R += [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_nonlocal": "import pytest\nR = [1, 1]\ndef f():\n    R = [2]\n    def g():\n        nonlocal R\n        R = [3]\n    return g\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_nested_scope": "import pytest\nR = [1, 1]\ndef f():\n    def g(R):\n        return R\n    return g\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_attr": "import pytest\nR = [1, 1]\nR.append(3)\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_subscript": "import pytest\nR = [1, 1]\nR[0] = 3\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_del": "import pytest\nR = [1, 1]\ndel R[0]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_method_local": "import pytest\nR = [1, 1]\nclass A:\n    def m(self):\n        R = [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "def_async": "import pytest\nR = [1, 1]\nasync def f(R):\n    return R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "import_alias": "import pytest\nR = [1, 1]\nimport os as R2\nfrom os import path as R3\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "import_in_func": "import pytest\nR = [1, 1]\ndef f():\n    import R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "with_in_func": "import pytest\nR = [1, 1]\ndef f():\n    with x as R:\n        pass\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "for_in_func": "import pytest\nR = [1, 1]\ndef f():\n    for R in x:\n        pass\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "except_in_func": "import pytest\nR = [1, 1]\ndef f():\n    try:\n        pass\n    except E as R:\n        pass\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "nested_ref": "import pytest\nA = [1, 1]\nR = A\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "nested_ref_rebind": "import pytest\nA = [1, 1]\nR = [A, A]\nA = [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "binop": "import pytest\nA = [1]\nR = A + [1]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "call_rows": "import pytest\nR = list(range(2))\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "dict_rows2": "import pytest\nR = {'a': 1, 'b': 1}\n@pytest.mark.parametrize('a', R.values())\ndef test_a(a):\n    assert a\n",
 "in_class_method": "import pytest\nR = [1, 1]\nclass A:\n    @pytest.mark.parametrize('a', R)\n    def test_a(self, a):\n        assert a\n    def helper(self, R):\n        return R\n",
 "class_lambda": "import pytest\nR = [1, 1]\nclass A:\n    f = lambda self, R=R: R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "class_global": "import pytest\nR = [1, 1]\nclass A:\n    global R\n    R = [2]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "class_comp": "import pytest\nR = [1, 1]\nclass A:\n    X = [R for R in (1, 2)]\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "star_args": "import pytest\nR = [1, 1]\ndef f(*R):\n    return R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
 "posonly": "import pytest\nR = [1, 1]\ndef f(R, /, x):\n    return R\n@pytest.mark.parametrize('a', R)\ndef test_a(a):\n    assert a\n",
}
for k, v in scope.items():
    w(f"dt2/{k}/test_{k}.py", v)
    dt("scope-" + k, f"dt2/{k}", [f"test_{k}.py"])
dt("scope-all", "dt2", [f"{k}/test_{k}.py" for k in scope])

_missing = [k for k in ONLY if k not in {job[0] for job in JOBS} | set(SKIPPED)]
if _missing:
    sys.exit("--only names no case: " + ", ".join(_missing))
if MODE == "record" and ROOT:
    sys.exit("record needs a non-root user: the unread cases cannot run as root")
if MODE == "record" and ONLY:
    sys.exit("record needs every case: do not pass --only")
want = json.load(open(EXPECTED, encoding="utf-8")) if MODE == "check" else {}
if ONLY:
    want = {k: v for k, v in want.items() if k in ONLY}
if SUBPROCESS:
    with ThreadPoolExecutor(max_workers=8) as pool:
        RESULTS.update(dict(pool.map(execute, JOBS)))
else:
    RESULTS.update(dict(execute(job) for job in JOBS))
if MODE == "record":
    with open(EXPECTED, "w", encoding="utf-8") as f:
        json.dump(RESULTS, f, indent=1, sort_keys=True, ensure_ascii=True)
        f.write("\n")
    print("recorded %d cases" % len(RESULTS))
    sys.exit(0)
want = {k: v for k, v in want.items() if k not in SKIPPED}
bad = [k for k in sorted(set(want) | set(RESULTS)) if want.get(k) != RESULTS.get(k)]
for k in bad[:20]:
    print("DIFF %s\n  want %r\n  got  %r" % (k, want.get(k), RESULTS.get(k)))
print("ran %d, skipped %d for root" % (len(RESULTS), len(SKIPPED)))
for k in SKIPPED:
    print("skipped %s" % k)
print("%d cases, %d differ" % (len(RESULTS), len(bad)))
sys.exit(1 if bad else 0)
