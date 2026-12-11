#!/usr/bin/env bash
# scripts/seeded-src-tests-lint.test.sh — the seeded fastapi pyproject.toml knows the src/tests and tests/ layouts: S101/S105 are ignored there only, and coverage leaves src/tests out of the --cov=src denominator.
# Real ruff and coverage run when they are on PATH (a missing tool is a failure when CI is set) (or in SRC_TESTS_LINT_BIN); the entry checks read the file with tomllib and always run when python3 has it.
# Will not catch: src/tests used to hide production code (an accepted limit).
# Usage: bash scripts/seeded-src-tests-lint.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PYPROJECT="$REPO_ROOT/skills/scaffold/fastapi/template/pyproject.toml"
[ -n "${SRC_TESTS_LINT_BIN:-}" ] && PATH="$SRC_TESTS_LINT_BIN:$PATH"
PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
skip() { if [ -n "${CI-}" ]; then bad "$1 (a skip fails under CI)"; else echo "skip: $1"; fi; }
T=$(mktemp -d "${TMPDIR:-/tmp}/src-tests-lint.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# Entries: (d) omit is exactly src/tests/*, (e) fail_under is 80, ignores are exactly S101+S105 on the three test globs.
PY=python3
if [ -x "${SRC_TESTS_LINT_BIN:-/nonexistent}/python3" ]; then PY="$SRC_TESTS_LINT_BIN/python3"; fi
if "$PY" -c 'import tomllib' 2>/dev/null || "$PY" -c 'import tomli' 2>/dev/null; then
  out=$("$PY" - "$PYPROJECT" <<'PY'
import sys
try:
    import tomllib
except ImportError:
    import tomli as tomllib
c = tomllib.load(open(sys.argv[1], "rb"))["tool"]
print("omit", c["coverage"]["run"]["omit"] == ["src/tests/*"])
print("floor", c["coverage"]["report"]["fail_under"] == 80)
print("ignores", c["ruff"]["lint"]["per-file-ignores"] == {g: ["S101", "S105"] for g in ("test/**/*.py", "tests/**/*.py", "src/tests/**/*.py")})
PY
  )
  for k in omit floor ignores; do
    if [[ "$out" == *"$k True"* ]]; then ok; else bad "pyproject entry $k: $out"; fi
  done
else
  skip "python3 has no tomllib or tomli, entry checks not run"
fi

# Fixture: the seeded pyproject with a production file and test files in the three layouts, each holding an assert.
F=$T/proj
mkdir -p "$F/src/pkg" "$F/src/tests" "$F/tests" "$F/test"
cp "$PYPROJECT" "$F/pyproject.toml"
printf 'def add(a: int, b: int) -> int:\n    assert a >= 0\n    return a + b\n' > "$F/src/pkg/mod.py"
: > "$F/src/pkg/__init__.py"
for d in src/tests tests test; do
  printf 'from pkg.mod import add\n\n\ndef test_add() -> None:\n    assert add(1, 2) == 3\n' > "$F/$d/test_a.py"
done

if command -v ruff >/dev/null 2>&1; then
  r() { (cd "$F" && ruff check --no-cache --output-format=concise "$1" 2>&1); }
  for d in src/tests tests test; do # (a) (c)
    o=$(r "$d/test_a.py")
    if [[ "$o" == *"All checks passed"* ]]; then ok; else bad "ruff on $d/test_a.py should pass: $o"; fi
  done
  o=$(r src/pkg/mod.py) # (b)
  if [[ "$o" == *"S101"* ]]; then ok; else bad "ruff on src/pkg/mod.py must report S101: $o"; fi
  o=$(r src/tests/test_a.py)
  if [[ "$o" != *"S105"* && "$o" != *"S101"* ]]; then ok; else bad "src/tests reports S10x: $o"; fi
else
  skip "ruff not found, lint probes not run"
fi

if command -v coverage >/dev/null 2>&1; then
  printf 'import sys\n\nsys.path.insert(0, "src")\nfrom pkg.mod import add\nfrom tests import test_a\n\nadd(1, 2)\ntest_a.test_add()\n' > "$F/run.py"
  o=$(cd "$F" && coverage run --rcfile=pyproject.toml --source=src run.py 2>&1 && coverage report --rcfile=pyproject.toml --fail-under=0 2>&1)
  if [[ "$o" == *"src/pkg/mod.py"* ]]; then ok; else bad "production file missing from coverage report: $o"; fi
  if [[ "$o" != *"src/tests/"* ]]; then ok; else bad "src/tests counted in coverage report: $o"; fi
else
  skip "coverage not found, coverage probes not run"
fi

echo "seeded-src-tests-lint: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
