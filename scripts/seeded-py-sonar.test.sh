#!/usr/bin/env bash
# scripts/seeded-py-sonar.test.sh — the seeded Python Sonar parity checks: each rule blocks a planted violation and a legitimate control passes.
# Covers scripts/check-py-sonar.sh (cognitive complexity 15, python:S3776), scripts/check-dup-literals.py (duplicated literals, python:S1192), the ruff rules FIX001, FIX002, BLE001, ASYNC and A, and the jscpd calibration.
# A stub complexipy prints a chosen report, so the tool is not needed for the stub runs; the real complexipy and ruff runs use the tools when installed.
# check-py-sonar.sh runs check-dup-literals.py, which needs python 3.10 or newer (the seeded projects target 3.14), so every run of the gate is skipped with a note on an older python3. A skip of any part (python older than 3.10, no ruff, no complexipy) is a failure when CI is set, so CI proves the rules.
# Every run of the gate clears CI, GITHUB_ACTIONS and TF_BUILD.
# Usage: bash scripts/seeded-py-sonar.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
CHECK="$SH/template-py/scripts/check-py-sonar.sh"
DUP="$SH/template-py/scripts/check-dup-literals.py"
TESTDIRS="$SH/template-py/scripts/py-test-dirs.sh"
PYPROJECT="$REPO_ROOT/skills/scaffold/fastapi/template/pyproject.toml"
JSCPD="$SH/template-py/.jscpd.json"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-py-sonar.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check > /dev/null || { echo "seeded-py-sonar.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
hasnt() { # hasnt <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] is in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-py-sonar.XXXXXX") || exit 2
trap 'chmod -R u+rwx "$T" 2> /dev/null; rm -rf "$T"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

PYOK=0
if python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2> /dev/null; then PYOK=1; fi

# skip <what>: a part that could not run is a note locally and a failure under CI.
skip() {
  if [ -n "${CI:-}" ]; then FAIL=$((FAIL + 1)); echo "FAIL: skipped under CI: $1"; else echo "note: skipped: $1"; fi
}

# The stub complexipy logs its arguments to $STUB_ARGS and prints the file in CX_REPORT (plain format: "path:line function score"), exiting with CX_RC (default 0).
mkdir -p "$T/bin"
cat > "$T/bin/complexipy" << 'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${STUB_ARGS:-/dev/null}"
if [ -n "${CX_REPORT:-}" ]; then cat "$CX_REPORT"; fi
exit "${CX_RC:-0}"
STUB
chmod 755 "$T/bin/complexipy"

# new_proj <name>: a project with src/, a test file and the seeded scripts; sets D.
new_proj() {
  D="$T/$1"
  mkdir -p "$D/scripts" "$D/src" "$D/test"
  cp "$CHECK" "$DUP" "$TESTDIRS" "$D/scripts/"
  cp "$PYPROJECT" "$D/pyproject.toml"
  printf 'def test_ok():\n    assert True\n' > "$D/test/test_ok.py"
  printf 'def ok(a):\n    return a\n' > "$D/src/ok.py"
}
# run [env...]: runs the check in $D with the stub complexipy first on the PATH; sets OUT and EC.
run() {
  OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD STUB_ARGS="$D/args.txt" PATH="$T/bin:$PATH" "$@" bash scripts/check-py-sonar.sh 2>&1)
  EC=$?
}
# literal <file> <value> <times>: appends a function that holds the literal that many times.
literal() {
  local f=$1 v=$2 n=$3 body="" i
  for ((i = 0; i < n; i++)); do body="$body    x$i = \"$v\"\n"; done
  printf 'def lit_%s():\n%b    return 0\n' "$RANDOM" "$body" >> "$f"
}

if [ "$PYOK" -eq 1 ]; then
# --- Cognitive complexity (python:S3776) ---
new_proj clean
printf 'src/ok.py:1 ok 3\n' > "$T/cx-ok.txt"
run env CX_REPORT="$T/cx-ok.txt"
check 0 "$EC" "complexity: a function at 3 passes ($OUT)"
has "--max-complexity-allowed 15" "$(cat "$D/args.txt")" "complexity: the limit passed to complexipy is 15"
has "--isolated" "$(cat "$D/args.txt")" "complexity: complexipy reads no project config"
has "--no-ignore" "$(cat "$D/args.txt")" "complexity: an inline ignore comment is not honoured"
has "test/" "$(cat "$D/args.txt")" "complexity: the test folder is scanned"

printf 'src/ok.py:1 ok 15\n' > "$T/cx-15.txt"
run env CX_REPORT="$T/cx-15.txt"
check 0 "$EC" "complexity: a function at exactly 15 passes ($OUT)"

printf 'src/svc.py:7 handle 16\n' > "$T/cx-16.txt"
run env CX_REPORT="$T/cx-16.txt" CX_RC=1
check 1 "$EC" "complexity: a function at 16 fails ($OUT)"
has "src/svc.py:7: function 'handle' has cognitive complexity 16 (limit 15). Fix:" "$OUT" "complexity: finding names file, line, function, score and the fix"

# a stub that exits 0 but still lists a function over the limit cannot pass (the script judges the scores itself)
run env CX_REPORT="$T/cx-16.txt" CX_RC=0
check 1 "$EC" "complexity: a listed score over 15 fails even when the tool exits 0 ($OUT)"

run env CX_RC=3
check 2 "$EC" "complexity: a tool crash fails closed ($OUT)"
has "complexipy failed (exit 3)" "$OUT" "complexity: the crash is named"

new_proj nocx
OUT=$(cd "$D" && env -u CI PATH="/usr/bin:/bin" "$(command -v bash)" scripts/check-py-sonar.sh 2>&1)
EC=$?
check 2 "$EC" "complexity: a missing complexipy fails, never skips ($OUT)"
has "complexipy is not installed" "$OUT" "complexity: the install command is shown"

# a loosened project config or an inline comment cannot move the limit: the limit is a constant of the script
new_proj loosen
printf '[tool.complexipy]\nmax-complexity-allowed = 200\n' >> "$D/pyproject.toml"
printf 'def f():  # complexipy: ignore\n    return 1\n' > "$D/src/ign.py"
printf 'src/ign.py:1 f 40\n' > "$T/cx-40.txt"
run env CX_REPORT="$T/cx-40.txt" CX_RC=1
check 1 "$EC" "complexity: a pyproject limit of 200 and an ignore comment do not loosen the gate ($OUT)"

# a ruff noqa comment (C901 or bare) on an over-limit function does not hide it: the gate judges complexipy's score, and complexipy runs with --no-ignore
new_proj noqa
printf 'def f():  # noqa: C901\n    return 1\n\n\ndef g():  # noqa\n    return 2\n' > "$D/src/nq.py"
printf 'src/nq.py:1 f 40\nsrc/nq.py:5 g 41\n' > "$T/cx-nq.txt"
run env CX_REPORT="$T/cx-nq.txt" CX_RC=1
check 1 "$EC" "complexity: a '# noqa: C901' and a bare '# noqa' do not hide an over-limit function ($OUT)"
has "src/nq.py:1: function 'f' has cognitive complexity 40" "$OUT" "complexity: the '# noqa: C901' function is still reported"
has "src/nq.py:5: function 'g' has cognitive complexity 41" "$OUT" "complexity: the bare '# noqa' function is still reported"

# --- Duplicated literals (python:S1192) ---
if true; then
  new_proj dup3
  literal "$D/src/dup.py" "alpha-one" 3
  run
  check 1 "$EC" "literals: a 9-char literal used 3 times fails ($OUT)"
  has "src/dup.py:" "$OUT" "literals: the finding names the file"
  has "'alpha-one' is repeated 3 times" "$OUT" "literals: the finding names the literal and the count"
  has "Fix: name it once as a module constant" "$OUT" "literals: the finding gives the fix"

  new_proj dup2
  literal "$D/src/two.py" "alpha-one" 2
  run
  check 0 "$EC" "literals: the same literal used 2 times passes ($OUT)"

  new_proj short
  literal "$D/src/short.py" "four" 6
  run
  check 0 "$EC" "literals: a 4-char literal used 6 times passes ($OUT)"

  new_proj five
  literal "$D/src/five.py" "fives" 3
  run
  check 1 "$EC" "literals: a 5-char literal used 3 times fails ($OUT)"

  new_proj perfile
  literal "$D/src/a.py" "alpha-one" 2
  literal "$D/src/b.py" "alpha-one" 2
  run
  check 0 "$EC" "literals: 2 uses in each of two files pass, the count is per file like Sonar ($OUT)"

  new_proj tests
  literal "$D/test/test_ok.py" "alpha-one" 5
  mkdir -p "$D/src/tests"; printf "def test_a():\n    assert True\n" > "$D/src/tests/test_a.py"
  literal "$D/src/tests/helper.py" "alpha-one" 5
  literal "$D/src/conftest.py" "alpha-one" 5
  run
  check 0 "$EC" "literals: repeats in test code (test/, src/tests/, conftest.py) do not count ($OUT)"

  new_proj doc
  printf '"""Module docstring that is long."""\n\n\ndef a():\n    """Same docstring text."""\n\n\ndef b():\n    """Same docstring text."""\n\n\ndef c():\n    """Same docstring text."""\n' > "$D/src/doc.py"
  run
  check 0 "$EC" "literals: a repeated docstring passes ($OUT)"

  new_proj fstr
  printf 'def f(n):\n    return [f"prefix-{n}", f"prefix-{n}", f"prefix-{n}"]\n' > "$D/src/f.py"
  run
  check 0 "$EC" "literals: the constant part of an f-string passes ($OUT)"

  new_proj const
  printf 'KEY = "alpha-one"\n\n\ndef f():\n    return [KEY, KEY, KEY, KEY]\n' > "$D/src/c.py"
  run
  check 0 "$EC" "literals: a named constant used many times passes, the fix works ($OUT)"

  new_proj bad
  printf 'def broken(:\n' > "$D/src/bad.py"
  run
  check 2 "$EC" "literals: a file that does not parse fails closed ($OUT)"

  new_proj crash
  printf 'import sys\nsys.exit(1)\n' > "$D/scripts/check-dup-literals.py"
  run
  check 2 "$EC" "literals: a checker that exits 1 with no finding is a crash, not a pass-through ($OUT)"
fi

  # the ruff rules the gate relies on stay selected and unignored (allow-list: each code must be in select)
  new_proj sel_ok
  printf 'src/ok.py:1 ok 3\n' > "$T/cx-ok.txt"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: the seeded pyproject passes ($OUT)"
  for code in BLE ASYNC A FIX001 FIX002 C901; do
    new_proj "sel_drop_$code"
    sed -i.b "s/\"$code\", *//; s/, *\"$code\"//" "$D/pyproject.toml"
    rm -f "$D/pyproject.toml.b"
    run env CX_REPORT="$T/cx-ok.txt"
    check 1 "$EC" "ruff config: dropping $code from select fails ($OUT)"
    has "ruff rule $code is not in [tool.ruff.lint] select" "$OUT" "ruff config: the finding names $code"
  done
  new_proj sel_pfi
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\"src/**/*.py\" = [\"BLE001\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 1 "$EC" "ruff config: a per-file-ignore for BLE001 fails ($OUT)"
  has "a ruff ignore names a rule this gate needs" "$OUT" "ruff config: the ignore is named"
  new_proj sel_ign
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\"ASYNC251\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 1 "$EC" "ruff config: a global ignore for ASYNC251 fails ($OUT)"
  new_proj sel_single
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\"src/**/*.py\" = [\047BLE001\047]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 1 "$EC" "ruff config: a single-quoted per-file-ignore for BLE001 fails ($OUT)"
  new_proj sel_all
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\"ALL\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 1 "$EC" "ruff config: ignore ALL fails ($OUT)"
  new_proj sel_all_single
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\047ALL\047]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 1 "$EC" "ruff config: single-quoted ignore ALL fails ($OUT)"
  new_proj sel_other
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\"src/**/*.py\" = [\"S101\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: an ignore for an unrelated rule passes ($OUT)"
  new_proj sel_none
  rm "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a missing pyproject.toml fails closed ($OUT)"
else
  skip "python3 is older than 3.10, check-py-sonar.sh cannot run (the seeded projects target 3.14)"
fi

# --- ruff rules, through the seeded pyproject.toml ---
RUFF=$(command -v ruff 2> /dev/null || true)
if [ -n "$RUFF" ]; then
  new_proj rf
  cp "$PYPROJECT" "$D/pyproject.toml"
  rule() { # rule <code> <description> <source>: the planted source must raise the code; sets nothing
    printf '%s\n' "$3" > "$D/src/planted.py"
    local got
    got=$(cd "$D" && "$RUFF" check --no-cache --config pyproject.toml --output-format concise src/planted.py 2>&1)
    has "$1" "$got" "ruff: $2 raises $1 ($got)"
  }
  rule FIX002 "a TODO marker" '# TODO: fix this later
X = 1'
  rule FIX001 "a FIXME marker" '# FIXME: broken
X = 1'
  rule BLE001 "a broad except" 'def f() -> int:
    try:
        return 1
    except Exception:
        return 0'
  rule ASYNC251 "time.sleep in async code" 'import time


async def f() -> None:
    time.sleep(1)'
  rule A001 "shadowing a builtin" 'def f() -> int:
    id = 3
    return id'
  # legitimate controls: a narrow except, a TODO-free comment, a non-shadowing name
  printf 'def f() -> int:\n    try:\n        return int("1")\n    except ValueError:\n        return 0\n\n\ndef g() -> int:\n    ident = 3\n    return ident\n' > "$D/src/planted.py"
  got=$(cd "$D" && "$RUFF" check --no-cache --config pyproject.toml --output-format concise src/planted.py 2>&1)
  hasnt "BLE001" "$got" "ruff: a narrow except is not flagged ($got)"
  hasnt "A001" "$got" "ruff: a non-shadowing name is not flagged ($got)"
else
  skip "ruff is not on the PATH, the ruff rule runs"
fi
PP=$(cat "$PYPROJECT")
for code in '"FIX001"' '"FIX002"' '"BLE"' '"ASYNC"' '"A"' '"C901"'; do has "$code" "$PP" "pyproject: $code is selected"; done

# --- the real tools, when installed ---
if command -v complexipy > /dev/null 2>&1 && [ "$PYOK" -eq 1 ]; then
  new_proj real
  {
    printf 'def tangled(a, b, c):\n'
    printf '    for x in a:\n        if x:\n            for y in b:\n                if y:\n                    for z in c:\n'
    printf '                        if z and x or y:\n                            while z:\n                                if z > 1:\n                                    return 1\n    return 0\n'
  } > "$D/src/tangled.py"
  OUT=$(cd "$D" && env -u CI PATH="$PATH" bash scripts/check-py-sonar.sh 2>&1)
  EC=$?
  check 1 "$EC" "real complexipy: a tangled function fails ($OUT)"
  has "function 'tangled' has cognitive complexity" "$OUT" "real complexipy: the function is named"
  {
    printf 'def tangled(a, b, c):  # noqa: C901\n'
    printf '    for x in a:\n        if x:\n            for y in b:\n                if y:\n                    for z in c:\n'
    printf '                        if z and x or y:\n                            while z:\n                                if z > 1:\n                                    return 1\n    return 0\n'
  } > "$D/src/tangled.py"
  OUT=$(cd "$D" && env -u CI PATH="$PATH" bash scripts/check-py-sonar.sh 2>&1)
  EC=$?
  check 1 "$EC" "real complexipy: a '# noqa: C901' does not hide a tangled function ($OUT)"
  has "function 'tangled' has cognitive complexity" "$OUT" "real complexipy: the '# noqa: C901' function is still named"
  printf 'def tangled(a):  # complexipy: ignore\n    return a\n' > "$D/src/tangled.py"
  OUT=$(cd "$D" && env -u CI PATH="$PATH" bash scripts/check-py-sonar.sh 2>&1)
  EC=$?
  check 0 "$EC" "real complexipy: a simple function passes ($OUT)"
else
  skip "complexipy is not on the PATH or python3 is older than 3.10, the real complexipy run"
fi

# --- jscpd calibration (Sonar CPD: 10 lines, 100 tokens, production code only) ---
J=$(cat "$JSCPD")
has '"minLines": 10' "$J" "jscpd: minimum clone length is 10 lines"
has '"minTokens": 100' "$J" "jscpd: minimum clone length is 100 tokens"
has '"threshold": 3' "$J" "jscpd: the threshold stays 3 percent"
for g in '**/tests/**' '**/test/**' '**/test_*.py' '**/*_test.py' '**/conftest.py'; do has "$g" "$J" "jscpd: test code is ignored ($g)"; done
has '.venv/**' "$J" "jscpd: the virtualenv stays ignored"

echo "seeded-py-sonar: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
