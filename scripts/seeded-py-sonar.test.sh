#!/usr/bin/env bash
# scripts/seeded-py-sonar.test.sh — the seeded Python Sonar parity checks: each rule blocks a planted violation and a legitimate control passes.
# Covers scripts/check-py-sonar.sh (cognitive complexity 15, python:S3776), scripts/check-dup-literals.py (duplicated literals, python:S1192), the ruff rules FIX001, FIX002, BLE001, ASYNC and A, and the jscpd calibration.
# A stub complexipy prints a chosen report, so the tool is not needed for the stub runs; the real complexipy and ruff runs use the tools when installed.
# check-py-sonar.sh runs check-dup-literals.py, which needs python 3.11 or newer (tomllib) (the seeded projects target 3.14), so every run of the gate is skipped with a note on an older python3. A skip of any part (python older than 3.11, no ruff, no complexipy) is a failure when CI is set, so CI proves the rules.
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
if python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' 2> /dev/null; then PYOK=1; fi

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
    check 2 "$EC" "ruff config: dropping $code from select fails ($OUT)"
    has "ruff rule $code is not in the lint select" "$OUT" "ruff config: the finding names $code"
  done
  new_proj sel_pfi
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\"src/**/*.py\" = [\"BLE001\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a per-file-ignore for BLE001 fails ($OUT)"
  has "a ruff ignore names a rule this gate needs" "$OUT" "ruff config: the ignore is named"
  new_proj sel_harness
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\".claude/hooks/*.py\" = [\"BLE001\"]"; print "\".claude/.harness-base/**/*.py\" = [\"BLE001\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: a BLE001 per-file-ignore for the harness folder .claude/ passes ($OUT)"
  new_proj sel_harness_src
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\".claude/hooks/*.py\" = [\"BLE001\"]"; print "\"src/**/*.py\" = [\"BLE001\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a harness ignore beside a src ignore still fails ($OUT)"
  new_proj sel_ign
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\"ASYNC251\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a global ignore for ASYNC251 fails ($OUT)"
  new_proj sel_single
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\"src/**/*.py\" = [\047BLE001\047]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a single-quoted per-file-ignore for BLE001 fails ($OUT)"
  new_proj sel_all
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\"ALL\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: ignore ALL fails ($OUT)"
  new_proj sel_all_single
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\047ALL\047]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: single-quoted ignore ALL fails ($OUT)"
  new_proj sel_other
  awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print "\"src/**/*.py\" = [\"S101\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: an ignore for an unrelated rule passes ($OUT)"
  # The .claude/ exemption judges each quoted token on its own (round 2 probes).
  pfi_probe() { # pfi_probe <name> <expected ec> <description> <lines appended under per-file-ignores>
    new_proj "$1"
    ADD="$4" awk '{ print } /^\[tool[.]ruff[.]lint[.]per-file-ignores\]/ { print ENVIRON["ADD"] }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
    run env CX_REPORT="$T/cx-ok.txt"
    check "$2" "$EC" "ruff config: $3 ($OUT)"
  }
  pfi_probe sel_dotdot 2 'a .claude/../src key hiding a C901 ignore fails' '".claude/../src/x.py" = ["C901"]'
  pfi_probe sel_dotdot_ok 2 'a .claude/ key with a .. segment fails even with an unrelated value' '".claude/../src/x.py" = ["S101"]'
  pfi_probe sel_inline 2 'a harness key then a src key with C901 fails' '".claude/a/*.py" = ["E501"]
"src/a.py" = ["C901"]'
  pfi_probe sel_inline_ok 0 'a harness key then an unrelated src key passes' '".claude/a/*.py" = ["BLE001"]
"src/a.py" = ["S101"]'
  pfi_probe sel_multi_val 2 'a harness key then a multi-line src array naming BLE001 fails' '".claude/h/*.py" = ["BLE001"]
"src/a.py" = [
  "S101",
  "BLE001",
]'
  pfi_probe sel_harness_multi 0 'a multi-line harness array passes' '".claude/hooks/*.py" = [
  "BLE001",
  "ASYNC",
]'
  pfi_probe sel_harness_space 0 'a harness key with letters, digits and dashes passes' '".claude/.harness-base/hooks_2/**/*.py" = ["BLE001"]'
  pfi_probe sel_harness_bad 2 'a harness key with a character outside the allow-list fails' '".claude/hooks/{a,b}.py" = ["BLE001"]'
  new_proj sel_multi_ign
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "ignore = [\n  \".claude/x\",\n  \"C901\",\n]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a multi-line ignore list with a .claude/ entry and C901 fails ($OUT)"
  has '"C901"' "$OUT" "ruff config: the dropped-entry finding names C901"
  # A ruff.toml or .ruff.toml replaces pyproject.toml for ruff, so it is the file judged.
  for rt in ruff.toml .ruff.toml; do
    new_proj "rt_ok_$rt"
    printf 'line-length = 100\n\n[lint]\nselect = ["E", "F", "C901", "FIX001", "FIX002", "BLE", "ASYNC", "A"]\n' > "$D/$rt"
    run env CX_REPORT="$T/cx-ok.txt"
    check 0 "$EC" "ruff config: a complete $rt passes ($OUT)"
    new_proj "rt_drop_$rt"
    printf '[lint]\nselect = ["E", "F"]\n' > "$D/$rt"
    run env CX_REPORT="$T/cx-ok.txt"
    check 2 "$EC" "ruff config: a $rt without the gate rules fails even when pyproject.toml has them ($OUT)"
    has "$rt: ruff rule C901 is not in the lint select" "$OUT" "ruff config: the $rt finding names the file"
    new_proj "rt_ign_$rt"
    printf '[lint]\nselect = ["E", "C901", "FIX001", "FIX002", "BLE", "ASYNC", "A"]\nignore = ["BLE001"]\n' > "$D/$rt"
    run env CX_REPORT="$T/cx-ok.txt"
    check 2 "$EC" "ruff config: a $rt ignore for BLE001 fails ($OUT)"
    new_proj "rt_top_$rt"
    printf 'select = ["E", "C901", "FIX001", "FIX002", "BLE", "ASYNC", "A"]\nextend-select = ["I"]\n' > "$D/$rt"
    run env CX_REPORT="$T/cx-ok.txt"
    check 0 "$EC" "ruff config: a top-level select in $rt passes ($OUT)"
  done
  new_proj rt_both
  printf '[lint]\nselect = ["E"]\n' > "$D/ruff.toml"
  printf '[lint]\nselect = ["E", "C901", "FIX001", "FIX002", "BLE", "ASYNC", "A"]\n' > "$D/.ruff.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" ".ruff.toml wins over ruff.toml ($OUT)"
  # Round 3: the config is parsed as TOML, so no spelling hides a switch-off.
  GATED='"E", "F", "C901", "FIX001", "FIX002", "BLE", "ASYNC", "A"'
  toml_probe() { # toml_probe <name> <file> <expected ec> <description> <content (printf %b)> [needle]
    new_proj "$1"
    printf '%b' "$5" > "$D/$2"
    run env CX_REPORT="$T/cx-ok.txt"
    check "$3" "$EC" "ruff config: $4 ($OUT)"
    [ -z "${6:-}" ] || has "$6" "$OUT" "ruff config: $4, message"
  }
  for hdr in '[ tool.ruff.lint ]' '[tool . ruff.lint]' '[tool."ruff".lint]' "[tool.'ruff'.lint]"; do
    toml_probe "hdr_$RANDOM" pyproject.toml 2 "header $hdr with ignore C901 fails" "$hdr\nselect = [$GATED]\nignore = [\"C901\"]\n" 'names a rule this gate needs'
  done
  toml_probe dotted_root pyproject.toml 2 'root dotted keys with ignore C901 fail' "tool.ruff.lint.select = [$GATED]\ntool.ruff.lint.ignore = [\"C901\"]\n" 'names a rule this gate needs'
  toml_probe dotted_tool pyproject.toml 2 '[tool] with ruff.lint.ignore fails' "[tool]\nruff.lint.select = [$GATED]\nruff.lint.ignore = [\"C901\"]\n" 'names a rule this gate needs'
  toml_probe inline_tool pyproject.toml 2 'ruff={lint={...}} with ignore fails' "[tool]\nruff = { lint = { select = [$GATED], ignore = [\"C901\"] } }\n" 'names a rule this gate needs'
  toml_probe esc_u pyproject.toml 2 'a \\u escape for C901 in ignore fails' "[tool.ruff.lint]\nselect = [$GATED]\nignore = [\"\\\\u0043901\"]\n" 'names a rule this gate needs'
  toml_probe esc_x pyproject.toml 2 'a \\x escape does not parse on python 3.13+ (TOML 1.0), so the file fails for the parse error' "[tool.ruff.lint]\nselect = [$GATED]\nignore = [\"\\\\x43901\"]\n" 'does not parse as TOML'
  toml_probe esc_sel pyproject.toml 0 'an escaped spelling of a gated rule in select counts' "[tool.ruff.lint]\nselect = [\"E\", \"\\\\u0043901\", \"FIX001\", \"FIX002\", \"BLE\", \"ASYNC\", \"A\"]\n"
  toml_probe prefix_ign pyproject.toml 2 'ignoring the prefix F (covers FIX001) fails' "[tool.ruff.lint]\nselect = [$GATED]\nignore = [\"F\"]\n" 'names a rule this gate needs'
  toml_probe extra_ign pyproject.toml 2 'extend-ignore with BLE001 fails' "[tool.ruff.lint]\nselect = [$GATED]\nextend-ignore = [\"BLE001\"]\n" 'names a rule this gate needs'
  toml_probe ext_pfi pyproject.toml 2 'extend-per-file-ignores with C901 fails' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.extend-per-file-ignores]\n\"src/*\" = [\"C901\"]\n" 'names a rule this gate needs'
  toml_probe unf pyproject.toml 2 'unfixable with A001 fails' "[tool.ruff.lint]\nselect = [$GATED]\nunfixable = [\"A001\"]\n" 'names a rule this gate needs'
  toml_probe legacy_ign pyproject.toml 2 'a legacy [tool.ruff] ignore of C901 fails' "[tool.ruff]\nignore = [\"C901\"]\n[tool.ruff.lint]\nselect = [$GATED]\n" 'names a rule this gate needs'
  toml_probe unknown_key pyproject.toml 2 'an unknown key in the lint table fails' "[tool.ruff.lint]\nselect = [$GATED]\nswitch-off = [\"C901\"]\n" 'does not know'
  toml_probe ext_pyproject pyproject.toml 2 'extend in [tool.ruff] fails' "[tool.ruff]\nextend = \"other.toml\"\n[tool.ruff.lint]\nselect = [$GATED]\n" '"extend" is set'
  toml_probe ext_ruff ruff.toml 2 'extend in ruff.toml fails' "extend = \"other.toml\"\n[lint]\nselect = [$GATED]\n" '"extend" is set'
  toml_probe ext_dotruff .ruff.toml 2 'extend in .ruff.toml fails' "extend = \"other.toml\"\n[lint]\nselect = [$GATED]\n" '"extend" is set'
  toml_probe bad_toml ruff.toml 2 'an unparseable ruff.toml exits 2 for the parse error' "[lint\nselect = [\n" 'does not parse as TOML'
  toml_probe bad_pyproject pyproject.toml 2 'an unparseable pyproject.toml exits 2 for the parse error' "[tool.ruff.lint\n" 'does not parse as TOML'
  toml_probe ok_tests pyproject.toml 0 'tests/* = S101 passes' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.per-file-ignores]\n\"tests/*\" = [\"S101\"]\n"
  toml_probe ok_ign pyproject.toml 0 'ignore E501 and D100 passes' "[tool.ruff.lint]\nselect = [$GATED]\nignore = [\"E501\", \"D100\", \"ARG001\", \"F401\"]\n"
  toml_probe ok_claude pyproject.toml 0 '.claude/** = S passes' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.per-file-ignores]\n\".claude/**\" = [\"S\"]\n"
  toml_probe ok_spaced pyproject.toml 0 'a spaced header with the gated rules passes' "[ tool.ruff.lint ]\nselect = [$GATED]\n"
  toml_probe ok_fixable pyproject.toml 0 'fixable = ["ALL"] passes' "[tool.ruff.lint]\nselect = [$GATED]\nfixable = [\"ALL\"]\n[tool.ruff.lint.pylint]\nmax-args = 7\n"
  new_proj crlf_seeded
  sed 's/$/\r/' "$PYPROJECT" > "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: the seeded pyproject.toml with CRLF line endings passes ($OUT)"
  # Round 4: effective select, file exclusion, linter settings, nested configs.
  toml_probe legacy2 pyproject.toml 2 'a legacy top-level select with the gated rules plus [lint] select E fails' "[tool.ruff]\nselect = [$GATED]\n[tool.ruff.lint]\nselect = [\"E\"]\n" 'is not in the lint select'
  toml_probe legacy2x pyproject.toml 2 'a legacy top-level extend-select is ignored when lint.extend-select is set' "[tool.ruff]\nextend-select = [\"C901\", \"FIX001\", \"FIX002\", \"BLE\", \"ASYNC\", \"A\"]\n[tool.ruff.lint]\nselect = [\"E\"]\nextend-select = [\"I\"]\n" 'is not in the lint select'
  toml_probe ok_legacy pyproject.toml 0 'a legacy top-level select alone still passes' "[tool.ruff]\nselect = [$GATED]\n"
  for ex in 'exclude = ["src"]' 'extend-exclude = ["src"]' 'exclude = ["src/**"]' 'exclude = ["*.py"]' 'extend-exclude = ["app"]' 'extend-exclude = ["src", ".venv"]'; do
    toml_probe "ex_$RANDOM" pyproject.toml 2 "top-level $ex fails" "[tool.ruff]\n$ex\n[tool.ruff.lint]\nselect = [$GATED]\n" 'takes project code out of the gate'
  done
  toml_probe ex_lint pyproject.toml 2 'lint.exclude = ["src"] fails' "[tool.ruff.lint]\nselect = [$GATED]\nexclude = [\"src\"]\n" 'takes project code out of the gate'
  toml_probe ex_force pyproject.toml 2 'force-exclude = ["src"] fails' "[tool.ruff]\nforce-exclude = [\"src\"]\n[tool.ruff.lint]\nselect = [$GATED]\n" 'takes project code out of the gate'
  toml_probe ex_include pyproject.toml 2 'include narrowing the files fails' "[tool.ruff]\ninclude = [\"scripts/*.py\"]\n[tool.ruff.lint]\nselect = [$GATED]\n" 'include is set'
  toml_probe ok_exclude pyproject.toml 0 'build and vendor folders may be excluded' "[tool.ruff]\nextend-exclude = [\".venv\", \"node_modules/\", \"build\", \".claude/.harness-base\", \"scripts/py-env.py\"]\nforce-exclude = true\n[tool.ruff.lint]\nselect = [$GATED]\n"
  toml_probe mccabe_hi pyproject.toml 2 'mccabe max-complexity 1000 fails' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.mccabe]\nmax-complexity = 1000\n" 'max-complexity'
  toml_probe mccabe_16 pyproject.toml 2 'mccabe max-complexity 16 fails' "[tool.ruff.lint.mccabe]\nmax-complexity = 16\n[tool.ruff.lint]\nselect = [$GATED]\n" 'max-complexity'
  toml_probe ok_mccabe pyproject.toml 0 'mccabe max-complexity 15 and 10 pass' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.mccabe]\nmax-complexity = 10\n"
  toml_probe builtins_ign pyproject.toml 2 'a builtins-ignorelist fails' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.flake8-builtins]\nbuiltins-ignorelist = [\"id\"]\n" 'is not empty'
  toml_probe builtins_mod pyproject.toml 2 'builtins-allowed-modules fails' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.flake8-builtins]\nbuiltins-allowed-modules = [\"types\"]\n" 'is not empty'
  toml_probe builtins_unk pyproject.toml 2 'an unknown key in flake8-builtins fails' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.flake8-builtins]\nnew-switch = true\n" 'does not know'
  toml_probe ok_builtins pyproject.toml 0 'an empty builtins-ignorelist passes' "[tool.ruff.lint]\nselect = [$GATED]\n[tool.ruff.lint.flake8-builtins]\nbuiltins-ignorelist = []\n"
  new_proj nest_ruff
  printf '[lint]\nignore = ["C901"]\n' > "$D/src/ruff.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a nested src/ruff.toml fails ($OUT)"
  has 'nested ruff config' "$OUT" "ruff config: the nested ruff.toml finding names it"
  new_proj nest_dot
  printf '[lint]\nignore = ["C901"]\n' > "$D/src/.ruff.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a nested src/.ruff.toml fails ($OUT)"
  new_proj nest_pyproject
  printf '[tool.ruff.lint]\nignore = ["C901"]\n' > "$D/src/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a nested src/pyproject.toml with [tool.ruff] fails ($OUT)"
  new_proj nest_ok
  printf '[project]\nname = "x"\n' > "$D/src/pyproject.toml"
  mkdir -p "$D/node_modules/p" "$D/.venv/lib"
  printf '[lint]\nignore = ["C901"]\n' > "$D/node_modules/p/ruff.toml"
  printf '[lint]\nignore = ["C901"]\n' > "$D/.venv/lib/ruff.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: a nested pyproject.toml without [tool.ruff] and configs under node_modules and .venv pass ($OUT)"
  # A nested config under a vendor or cache name inside src/ is refused (exclude = [] makes ruff lint those folders); outside src/ the names stay skipped.
  for vd in venv .venv node_modules site-packages __pycache__ .tox .mypy_cache .ruff_cache .pytest_cache; do
    new_proj "nest_src_$vd"
    printf '[tool.ruff]\nexclude = []\n[tool.ruff.lint]\nselect = [%s]\n' "$GATED" > "$D/pyproject.toml"
    mkdir -p "$D/src/$vd/lib"
    printf '[lint]\nignore = ["C901"]\n' > "$D/src/$vd/lib/ruff.toml"
    run env CX_REPORT="$T/cx-ok.txt"
    check 2 "$EC" "ruff config: a nested src/$vd/lib/ruff.toml with exclude = [] fails ($OUT)"
    has 'nested ruff config' "$OUT" "ruff config: src/$vd names the nested config"
  done
  new_proj nest_src_venv_default
  mkdir -p "$D/src/venv"
  printf '[lint]\nignore = ["C901"]\n' > "$D/src/venv/ruff.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a nested src/venv/ruff.toml fails even with the default exclude (fail closed) ($OUT)"
  new_proj nest_out_src
  printf '[tool.ruff]\nexclude = []\n[tool.ruff.lint]\nselect = [%s]\n' "$GATED" > "$D/pyproject.toml"
  mkdir -p "$D/.venv/lib" "$D/venv" "$D/node_modules/p"
  printf '[lint]\nignore = ["C901"]\n' | tee "$D/.venv/lib/ruff.toml" "$D/venv/ruff.toml" "$D/node_modules/p/ruff.toml" > /dev/null
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: a real .venv, venv and node_modules outside src/ stay skipped ($OUT)"
  new_proj ok_realseed_ruff
  printf '[lint]\nselect = [%s]\n' "$GATED" > "$D/ruff.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config: a ruff.toml with all gated rules passes ($OUT)"
  new_proj sel_none
  rm "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config: a missing pyproject.toml fails closed ($OUT)"
else
  skip "python3 is older than 3.11, check-py-sonar.sh cannot run (the seeded projects target 3.14)"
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
  skip "complexipy is not on the PATH or python3 is older than 3.11, the real complexipy run"
fi

# --- jscpd calibration (Sonar CPD: 10 lines, 100 tokens, production code only) ---
J=$(cat "$JSCPD")
has '"minLines": 10' "$J" "jscpd: minimum clone length is 10 lines"
has '"minTokens": 100' "$J" "jscpd: minimum clone length is 100 tokens"
has '"threshold": 3' "$J" "jscpd: the threshold stays 3 percent"
for g in '**/tests/**' '**/test/**' '**/test_*.py' '**/*_test.py' '**/conftest.py'; do has "$g" "$J" "jscpd: test code is ignored ($g)"; done
has '.venv/**' "$J" "jscpd: the virtualenv stays ignored"

# --- adoption baseline (gate py-sonar) and the ruff rule forms ---
# A stub complexipy and the real seeded scripts; the baseline is the shared .claude/gate-baseline.txt, written by gate-baseline.sh run record py-sonar.
BSH="$SH/template/scripts"
if [ "$PYOK" -eq 1 ]; then
  new_bproj() { # new_bproj <name>: new_proj plus the baseline helpers
    new_proj "$1"
    cp "$BSH/gate-baseline.sh" "$BSH/gate-baselined.sh" "$BSH/lib.sh" "$D/scripts/"
    mkdir -p "$D/.claude"
  }
  bgate() { # bgate [env...]: the wrapped gate as the pre-push hook runs it; sets OUT and EC
    OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD STUB_ARGS="$D/args.txt" PATH="$T/bin:$PATH" "$@" bash scripts/gate-baselined.sh py-sonar -- bash scripts/check-py-sonar.sh 2>&1)
    EC=$?
  }
  brec() { # brec [env...]: records the findings at adoption; sets OUT and EC
    OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD STUB_ARGS="$D/args.txt" PATH="$T/bin:$PATH" "$@" bash scripts/gate-baseline.sh run record py-sonar 2>&1)
    EC=$?
  }
  printf 'src/a.py:3 f1 20\nsrc/a.py:30 f2 18\nsrc/b.py:5 g 40\n' > "$T/cx-legacy.txt"
  printf 'src/a.py:3 f1 20\nsrc/a.py:30 f2 18\nsrc/a.py:60 f3 17\nsrc/b.py:5 g 40\n' > "$T/cx-legacy-new-fn.txt"
  printf 'src/a.py:3 f1 20\nsrc/a.py:30 f2 18\nsrc/b.py:5 g 40\nsrc/d.py:1 h 16\n' > "$T/cx-legacy-new-file.txt"
  printf 'src/a.py:3 f1 20\nsrc/b.py:5 g 40\n' > "$T/cx-legacy-fixed.txt"

  new_bproj bl
  literal "$D/src/c.py" "alpha-one" 3
  bgate env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  check 1 "$EC" "baseline: legacy findings with no baseline fail, the plain gate is unchanged ($OUT)"
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  check 0 "$EC" "baseline P1: adoption records the legacy complexity and literal findings ($OUT)"
  has "py-sonar recorded 4 finding(s) in 3 file(s)" "$OUT" "baseline P1: the record counts findings per file"
  bgate env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  check 0 "$EC" "baseline P1: the recorded findings pass ($OUT)"
  bgate env CX_REPORT="$T/cx-legacy-new-fn.txt" CX_RC=1
  check 1 "$EC" "baseline P2: a new complexity finding in a recorded file fails ($OUT)"
  has "NEW py-sonar: src/a.py: 3 finding(s), baseline 2" "$OUT" "baseline P2: the file and the counts are named"
  bgate env CX_REPORT="$T/cx-legacy-new-file.txt" CX_RC=1
  check 1 "$EC" "baseline P2: a new finding in a new file fails ($OUT)"
  literal "$D/src/c.py" "beta-two" 3
  bgate env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  check 1 "$EC" "baseline P2: a new duplicated literal in a recorded file fails ($OUT)"
  new_bproj bl2
  literal "$D/src/c.py" "alpha-one" 3
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  bgate env CX_REPORT="$T/cx-legacy-fixed.txt" CX_RC=1
  check 0 "$EC" "baseline: a fixed finding passes ($OUT)"
  has "REMOVABLE" "$OUT" "baseline: the fixed finding is reported as removable"

  # P3/P4: C901 may sit in select or extend-select; in neither the gate fails, with or without a baseline
  new_bproj rules
  printf 'src/ok.py:1 ok 3\n' > "$T/cx-ok.txt"
  sed -i.b 's/"C901", *//' "$D/pyproject.toml" && rm -f "$D/pyproject.toml.b"
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "extend-select = [\"C901\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config P3: C901 only in extend-select is accepted ($OUT)"
  sed -i.b '/^extend-select = /d' "$D/pyproject.toml" && rm -f "$D/pyproject.toml.b"
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "extend-select = [\"I\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config P4: C901 in neither select nor extend-select fails ($OUT)"
  has "ruff rule C901 is not in the lint select or extend-select" "$OUT" "ruff config P4: the finding names both keys"
  new_bproj rules2
  printf '[tool.ruff.lint]\nextend-select = [\n  "FIX001", "FIX002",\n  "BLE", "ASYNC", "A",\n  "C901",\n]\n' > "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "ruff config P3: a multi-line extend-select array holds every needed code ($OUT)"
  new_bproj rules3
  awk '{ print } /^\[tool[.]ruff[.]lint\]/ { print "extend-select = [\"C901\"]"; print "ignore = [\"C901\"]" }' "$D/pyproject.toml" > "$D/p.new" && mv "$D/p.new" "$D/pyproject.toml"
  run env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "ruff config P4: extend-select does not hide a C901 ignore ($OUT)"
  new_bproj rules4
  literal "$D/src/c.py" "alpha-one" 3
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  sed -i.b 's/"C901", *//' "$D/pyproject.toml" && rm -f "$D/pyproject.toml.b"
  bgate env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  check 1 "$EC" "ruff config P4: a recorded baseline does not forgive a dropped C901 ($OUT)"
  new_bproj rules5
  literal "$D/src/c.py" "alpha-one" 3
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  sed -i.b 's/"FIX001", *//' "$D/pyproject.toml" && rm -f "$D/pyproject.toml.b"
  bgate env CX_REPORT="$T/cx-ok.txt" CX_RC=0
  check 1 "$EC" "ruff config P4: a recorded baseline does not forgive a dropped FIX001 on a clean run ($OUT)"

  # P5: a baseline entry raised outside adoption is growth; P6: a malformed baseline fails closed
  new_bproj grow
  literal "$D/src/c.py" "alpha-one" 3
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  g() { git -C "$D" -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t "$@"; }
  g init -q . && g add -A && g commit -q -m base
  awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "py-sonar" && $2 == "src/b.py" { $3 = 2 } { print }' "$D/.claude/gate-baseline.txt" > "$D/b.new" && mv "$D/b.new" "$D/.claude/gate-baseline.txt"
  g commit -q -am loosen
  OUT=$(cd "$D" && bash scripts/gate-baseline.sh growth HEAD~1 HEAD 2>&1)
  EC=$?
  check 1 "$EC" "baseline P5: a raised py-sonar count after adoption is growth ($OUT)"
  has "WEAKENED" "$OUT" "baseline P5: the growth is flagged"
  new_bproj bad1
  literal "$D/src/c.py" "alpha-one" 3
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  printf 'py-sonar\tsrc/zz.py\tmany\n' >> "$D/.claude/gate-baseline.txt"
  bgate env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  check 2 "$EC" "baseline P6: a malformed baseline row fails closed ($OUT)"
  printf 'not a baseline\n' > "$D/.claude/gate-baseline.txt"
  bgate env CX_REPORT="$T/cx-ok.txt"
  check 2 "$EC" "baseline P6: a baseline with no header fails closed even on a clean run ($OUT)"
  new_bproj bad2
  literal "$D/src/c.py" "alpha-one" 3
  brec env CX_REPORT="$T/cx-legacy.txt" CX_RC=1
  OUT=$(cd "$D" && env -u CI PATH="/usr/bin:/bin" "$(command -v bash)" scripts/gate-baselined.sh py-sonar -- bash scripts/check-py-sonar.sh 2>&1)
  EC=$?
  nonzero_ec=$([ "$EC" -ne 0 ] && echo yes || echo no)
  check yes "$nonzero_ec" "baseline: a missing complexipy fails closed under a baseline ($OUT)"
  # P7: the fresh scaffold needs no baseline and is untouched: the seeded pre-push runs the wrapped gate, and a clean tree passes with no baseline file
  new_bproj fresh
  run env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "baseline P7: a fresh scaffold with no baseline file passes the plain gate ($OUT)"
  bgate env CX_REPORT="$T/cx-ok.txt"
  check 0 "$EC" "baseline P7: the wrapped gate with no baseline file runs the plain command ($OUT)"
  LH=$(cat "$SH/template-py/lefthook.yml")
  has "bash scripts/gate-baselined.sh py-sonar -- bash scripts/check-py-sonar.sh" "$LH" "baseline: the seeded pre-push runs py-sonar through the baseline wrapper"
fi

echo "seeded-py-sonar: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
