#!/usr/bin/env bash
# Sonar parity checks that ruff cannot make for Python: cognitive complexity (python:S3776, limit 15, by complexipy) and duplicated string literals (python:S1192, 3 or more uses of a literal of 5 or more characters, by scripts/check-dup-literals.py).
# Usage: bash scripts/check-py-sonar.sh
# Scope: src/ and the test folders from scripts/py-test-dirs.sh for complexity; src/ without test code for literals. Findings print one per line as "path:line: message" with the fix; exit 0 clean, 1 a finding, 2 it could not run.
# The limits are fixed in this file and complexipy reads no config (--isolated) and honours no inline ignore comment (--no-ignore), so a project cannot loosen them from pyproject.toml or a comment; the ratchet gate and the protect-files hook guard this file.
# Fails closed: a missing complexipy or python3 is an error with the install command, never a skip.
# The ruff rules this gate relies on (C901, FIX001, FIX002, BLE, ASYNC, A) must stay in pyproject.toml select, and no ruff ignore or per-file-ignores entry may name them; a missing entry or a listed ignore is a finding, so the rules cannot be dropped quietly.
# Will not catch: a ruff.toml or .ruff.toml that overrides pyproject.toml, a regular expression that backtracks badly (Sonar python:S5852 is a security hotspot reviewed by a person, not a gate), a literal repeated across files, a literal built by concatenation, complexity of code outside src/ and the test folders, git commit --no-verify locally (CI still runs it when wired).
set -uo pipefail
export LC_ALL=C

MAX_COMPLEXITY=15

cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "check-py-sonar: cannot enter the project root" >&2; exit 2; }
[ -f .venv/bin/activate ] && . .venv/bin/activate
command -v python3 > /dev/null 2>&1 || { echo "check-py-sonar: python3 is not installed" >&2; exit 2; }
command -v complexipy > /dev/null 2>&1 || { echo "check-py-sonar: complexipy is not installed. Install it with: pip install -r requirements-dev.txt" >&2; exit 2; }
[ -d src ] || { echo "check-py-sonar: no src/ folder" >&2; exit 2; }

[ -f pyproject.toml ] || { echo "check-py-sonar: no pyproject.toml" >&2; exit 2; }
tests=$(bash scripts/py-test-dirs.sh) || exit 2
tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-py-sonar.XXXXXX") || { echo "check-py-sonar: cannot create a temporary folder" >&2; exit 2; }
trap 'rm -rf "$tmp"' EXIT

fail=0
# ruff_lines: the lines of every [tool.ruff...] table except the select and extend-select arrays.
ruff_lines() {
  awk '/^[[:space:]]*\[/ { on = ($0 ~ /^[[:space:]]*\[tool[.]ruff/); insel = 0; next }
    on { if ($0 ~ /^[[:space:]]*(extend-)?select[[:space:]]*=/) insel = 1; if (insel) { if ($0 ~ /]/) insel = 0; next } print }' pyproject.toml
}
awk '/^[[:space:]]*\[tool[.]ruff[.]lint\]/ { on = 1; next } /^[[:space:]]*\[/ { on = 0 } on && /^[[:space:]]*select[[:space:]]*=/ { s = 1 } s { print } s && /]/ { exit }' pyproject.toml | grep -oE '"[^"]+"' | tr -d '"' > "$tmp/selected.txt"
for code in C901 FIX001 FIX002 BLE ASYNC A; do
  if ! grep -Fxq -- "$code" "$tmp/selected.txt"; then
    echo "pyproject.toml: ruff rule $code is not in [tool.ruff.lint] select. Fix: add \"$code\" back to select, this gate needs it"
    fail=1
  fi
done
ruff_lines | grep -E "[\"'](ALL|C|C9|C90|C901|FIX[0-9]*|BLE[0-9]*|ASYNC[0-9]*|A[0-9]*)[\"']" > "$tmp/ignored.txt" || true
while IFS= read -r l; do
  echo "pyproject.toml: a ruff ignore names a rule this gate needs: $(printf '%s' "$l" | tr -s ' '). Fix: remove the code from the ignore list and fix the finding instead"
  fail=1
done < "$tmp/ignored.txt"

# $tests is a space separated list of folders (never user input), split on purpose.
# shellcheck disable=SC2086
complexipy --isolated --no-ignore --plain --cache-dir "$tmp/cache" --max-complexity-allowed "$MAX_COMPLEXITY" src/ $tests > "$tmp/cx.txt" 2> "$tmp/cx.err"
rc=$?
# complexipy exits 1 for a function over the limit; any other non-zero status is a failure to run.
if [ "$rc" -gt 1 ] || { [ "$rc" -ne 0 ] && [ ! -s "$tmp/cx.txt" ]; }; then
  echo "check-py-sonar: complexipy failed (exit $rc): $(head -n 3 "$tmp/cx.err" | tr '\n' ' ')" >&2
  exit 2
fi

# Each line is "path:line function score".
while read -r loc fn score; do
  [ -n "${score:-}" ] || continue
  if [ "$score" -gt "$MAX_COMPLEXITY" ] 2> /dev/null; then
    echo "${loc}: function '${fn}' has cognitive complexity ${score} (limit ${MAX_COMPLEXITY}). Fix: split it into smaller functions, or return early to remove nesting"
    fail=1
  fi
done < "$tmp/cx.txt"

python3 -I scripts/check-dup-literals.py src/ > "$tmp/dup.txt" 2> "$tmp/dup.err"
lrc=$?
# Exit 1 with no finding on stdout is a crash (a traceback also exits 1), not a clean finding.
if [ "$lrc" -ge 2 ] || { [ "$lrc" -eq 1 ] && [ ! -s "$tmp/dup.txt" ]; }; then
  echo "check-py-sonar: check-dup-literals.py failed (exit $lrc): $(tail -n 3 "$tmp/dup.err" | tr '\n' ' ')" >&2
  exit 2
fi
cat "$tmp/dup.txt"
[ "$lrc" -eq 1 ] && fail=1

exit "$fail"
