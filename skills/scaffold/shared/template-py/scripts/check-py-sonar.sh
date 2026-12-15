#!/usr/bin/env bash
# Sonar parity checks that ruff cannot make for Python: cognitive complexity (python:S3776, limit 15, by complexipy) and duplicated string literals (python:S1192, 3 or more uses of a literal of 5 or more characters, by scripts/check-dup-literals.py).
# Usage: bash scripts/check-py-sonar.sh (the pre-push runs it through scripts/gate-baselined.sh py-sonar, so an adopted project's recorded findings are forgiven and only new ones fail)
# Scope: src/ and the test folders from scripts/py-test-dirs.sh for complexity; src/ without test code for literals. Findings print one per line as "path:line: message" with the fix; exit 0 clean, 1 a finding, 2 it could not run or the ruff config below is wrong.
# The limits are fixed in this file and complexipy reads no config (--isolated) and honours no inline ignore comment (--no-ignore), so a project cannot loosen them from pyproject.toml or a comment; the ratchet gate and the protect-files hook guard this file.
# Fails closed: a missing complexipy or python3 is an error with the install command, never a skip.
# The ruff rules this gate relies on (C901, FIX001, FIX002, BLE, ASYNC, A) must stay in the [tool.ruff.lint] select or extend-select array of pyproject.toml (both enforce a rule), and no ruff ignore or per-file-ignores entry may name them (a per-file-ignores KEY that is a plain glob under .claude/, with no "..", is the harness's own files and is allowed, each other quoted token is judged on its own). A ruff.toml or .ruff.toml replaces pyproject.toml for ruff, so it is the file checked when it exists. A missing entry or a listed ignore is a config failure that exits 2, never 1, so a gate baseline (which forgives only exit 1 findings) can never forgive a dropped rule.
# Will not catch: findings recorded in the gate baseline at adoption until they grow (a count is per file, so a fixed finding swapped for a new one in the same file passes), a regular expression that backtracks badly (Sonar python:S5852 is a security hotspot reviewed by a person, not a gate), a literal repeated across files, a literal built by concatenation, complexity of code outside src/ and the test folders, git commit --no-verify locally (CI still runs it when wired).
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
cfg=0
# ruff reads .ruff.toml, then ruff.toml, then pyproject.toml, and the first one found is the whole config, so that is the file judged here.
cfgfile=pyproject.toml
isrt=0
for f in ruff.toml .ruff.toml; do
  [ -f "$f" ] && { cfgfile=$f; isrt=1; }
done
# ruff_tokens: every quoted token of the ruff tables except the select and extend-select arrays, one "TOK<TAB>value" line each. A per-file-ignores KEY that is a plain .claude/ glob (letters, digits, _ . * / - only, no ".." segment) names the harness's own hooks and mirror, so that key and its array are skipped. Every other token, on any line or in any array, is judged on its own. A .claude/ key that fails the allow-list prints "BADKEY".
ruff_tokens() {
  awk -v isrt="$isrt" '
    BEGIN { on = isrt + 0 }
    /^[[:space:]]*\[/ { on = (isrt == 1) || ($0 ~ /^[[:space:]]*\[tool[.]ruff/); insel = 0; next }
    on { if ($0 ~ /^[[:space:]]*(extend-)?select[[:space:]]*=/) insel = 1; if (insel) { if ($0 ~ /]/) insel = 0; next } s = s $0 "\n" }
    END {
      n = length(s); i = 1; pend = 0; ex = 0; depth = 0
      while (i <= n) {
        c = substr(s, i, 1)
        if (c == "#") { while (i <= n && substr(s, i, 1) != "\n") i++; continue }
        if (c == "\"" || c == "\047") {
          q = c; j = i + 1; t = ""
          while (j <= n && substr(s, j, 1) != q) {
            if (q == "\"" && substr(s, j, 1) == "\\") { t = t substr(s, j, 2); j += 2; continue }
            t = t substr(s, j, 1); j++
          }
          i = j + 1
          if (ex) continue
          key = (substr(s, i) ~ /^[[:space:]]*=/)
          if (key && t ~ /^[.]claude\// ) {
            if (t ~ /^[.]claude\/[A-Za-z0-9_.*\/-]*$/ && t !~ /[.][.]/) pend = 1; else print "BADKEY\t" t
            continue
          }
          pend = 0
          print "TOK\t" t
          continue
        }
        if (c == "[" && pend) { ex = 1; depth = 1; pend = 0; i++; continue }
        if (ex) {
          if (c == "[") depth++
          if (c == "]") { depth--; if (depth == 0) ex = 0 }
        }
        i++
      }
    }' "$cfgfile"
}
awk -v isrt="$isrt" 'BEGIN { on = isrt + 0 } /^[[:space:]]*\[/ { on = (isrt == 1) ? ($0 ~ /^[[:space:]]*\[lint\]/) : ($0 ~ /^[[:space:]]*\[tool[.]ruff[.]lint\]/); s = 0; next } on && /^[[:space:]]*(extend-)?select[[:space:]]*=/ { s = 1 } on && s { print } s && /]/ { s = 0 }' "$cfgfile" | grep -oE '"[^"]+"' | tr -d '"' > "$tmp/selected.txt"
for code in C901 FIX001 FIX002 BLE ASYNC A; do
  if ! grep -Fxq -- "$code" "$tmp/selected.txt"; then
    echo "$cfgfile: ruff rule $code is not in the lint select or extend-select array. Fix: add \"$code\" back to select (or extend-select), this gate needs it"
    fail=1
    cfg=1
  fi
done
ruff_tokens > "$tmp/tokens.txt"
while IFS="$(printf '\t')" read -r kind val; do
  case "$kind" in
    BADKEY)
      echo "$cfgfile: the per-file-ignores key \"$val\" is not a plain .claude/ glob. Fix: use a glob of letters, digits, _ . * / - under .claude/ with no \"..\" segment, or remove the entry"
      fail=1
      cfg=1
      ;;
    TOK)
      if printf '%s\n' "$val" | grep -Eq '^(ALL|C|C9|C90|C901|FIX[0-9]*|BLE[0-9]*|ASYNC[0-9]*|A[0-9]*)$'; then
        echo "$cfgfile: a ruff ignore names a rule this gate needs: \"$val\". Fix: remove the code from the ignore list and fix the finding instead"
        fail=1
        cfg=1
      fi
      ;;
  esac
done < "$tmp/tokens.txt"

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

[ "$cfg" -eq 1 ] && exit 2
exit "$fail"
