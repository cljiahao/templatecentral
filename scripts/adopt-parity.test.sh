#!/usr/bin/env bash
# scripts/adopt-parity.test.sh — adopt seeds the scaffold's rule set, behind the gate baseline.
# Usage: bash scripts/adopt-parity.test.sh
# Part 1 (drift guard): every rule, flag and file that skills/migrate/general/adopt-install.md names exists in the stack templates it points to, and a11y is named for the React stacks only.
# Part 2 (probes, scratch fixtures only): the baseline is the only allow-list. Findings recorded at adoption pass; a new finding, also in a touched file that already has recorded ones, fails.
# The tools' output is a fixed text in the format each adapter reads, so no linter or compiler is installed.
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SK="$ROOT/skills"
DOC="$SK/migrate/general/adopt-install.md"
GB="$SK/scaffold/shared/template/scripts/gate-baseline.sh"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$ROOT/scripts/assert-lib.sh"
has() { # has <file> <fixed text> <description>
  if grep -qF -- "$2" "$1"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$2] not in $1"; fi
}
lacks() { # lacks <file> <fixed text> <description>
  if grep -qF -- "$2" "$1"; then FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$2] is in $1"; else PASS=$((PASS + 1)); fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/adopt-parity.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# --- Part 1: the doc names what the templates hold ---
for f in strict noUncheckedIndexedAccess noImplicitOverride; do
  for st in nextjs vite-react nestjs; do has "$SK/scaffold/$st/template/tsconfig.json" "\"$f\": true" "$st template sets $f"; done
  has "$DOC" "\`$f\`" "doc names the strict flag $f"
done
has "$SK/scaffold/nestjs/template/tsconfig.json" '"exactOptionalPropertyTypes": true' "nestjs template sets exactOptionalPropertyTypes"
# shellcheck disable=SC2016 # backticks are literal doc text, not expansions
has "$DOC" 'nestjs also `exactOptionalPropertyTypes`' "doc names it for nestjs only"
for st in nextjs vite-react nestjs; do
  has "$SK/scaffold/$st/template/layers.config.mjs" "LAYERS" "$st has layers.config.mjs"
  has "$SK/scaffold/$st/template/eslint.config.mjs" "...layers" "$st eslint config spreads the layers"
  for r in no-inline-comments sonarjs/no-commented-code require-description disable-enable-pair '@typescript-eslint/naming-convention'; do
    has "$SK/scaffold/$st/template/eslint.config.mjs" "$r" "$st eslint config has $r"
  done
done
for r in no-inline-comments sonarjs/no-commented-code require-description disable-enable-pair '@typescript-eslint/naming-convention' layers.config.mjs; do has "$DOC" "$r" "doc names $r"; done
for st in nextjs vite-react; do has "$SK/scaffold/$st/template/eslint.config.mjs" "jsx-a11y" "$st template has a11y"; done
lacks "$SK/scaffold/nestjs/template/eslint.config.mjs" "jsx-a11y" "nestjs template has no a11y"
has "$DOC" '**nextjs and vite-react only**' "doc limits the a11y plugin to the React stacks"
has "$DOC" 'A nestjs project gets no a11y plugin and no a11y rule.' "doc says nestjs gets no a11y"
# every ruff code in the template's select list is named by the doc's rule: the doc points at the list, so the list must still exist
has "$SK/scaffold/fastapi/template/pyproject.toml" '"TID252"' "fastapi template selects TID252"
has "$SK/scaffold/fastapi/template/pyproject.toml" 'max-args = 7' "fastapi template sets max-args"
has "$SK/scaffold/fastapi/template/pyrightconfig.json" '"typeCheckingMode": "strict"' "fastapi template pyright is strict"
# shellcheck disable=SC2016 # backticks are literal doc text, not expansions
has "$DOC" '`select` in `[tool.ruff.lint]`' "doc seeds the ruff select list"
has "$DOC" 'typeCheckingMode: "strict"' "doc seeds strict pyright"
has "$DOC" 'scripts/export-openapi.py' "doc covers the fastapi contract entry"
has "$DOC" 'scripts/export-openapi.mjs' "doc covers the nestjs contract entry"
has "$DOC" 'both together in the adoption commit' "doc commits entry point and contract together"

# --- Part 2: the baseline is the only allow-list ---
# probe <gate> <adapter> <tool> <rc> <legacy-file> <new-file>: records the legacy output, then checks it, a touched file with a new finding, and a clean file with one.
probe() {
  local gate=$1 ad=$2 tool=$3 rc=$4 legacy=$5 plus=$6 label=$7 d="$T/$7"
  mkdir -p "$d/.claude"
  bash "$GB" -C "$d" record "$gate" "$ad" --tool "$tool" --rc "$rc" < "$legacy" > /dev/null 2>&1
  check 0 $? "$label: recording the legacy findings succeeds"
  bash "$GB" -C "$d" check "$gate" "$ad" --tool "$tool" --rc "$rc" < "$legacy" > /dev/null 2>&1
  check 0 $? "$label: adopted legacy code with recorded debt passes"
  bash "$GB" -C "$d" check "$gate" "$ad" --tool "$tool" --rc "$rc" < "$plus" > /dev/null 2>&1
  check 1 $? "$label: a new violation in a touched file fails"
}

# TypeScript: eslint (converted to the colon form) and tsc
cat > "$T/eslint-legacy.txt" <<'LEG'
src/legacy.ts:3:7: Use camelCase or PascalCase or UPPER_CASE for variable names (@typescript-eslint/naming-convention)
src/legacy.ts:9:1: Unexpected inline comment (no-inline-comments)
src/Form.tsx:12:5: A form label must be associated with a control (jsx-a11y/label-has-associated-control)
LEG
{ cat "$T/eslint-legacy.txt"; echo "src/legacy.ts:40:1: Unexpected inline comment (no-inline-comments)"; } > "$T/eslint-new.txt"
probe lint colon eslint 1 "$T/eslint-legacy.txt" "$T/eslint-new.txt" ts-eslint

cat > "$T/tsc-legacy.txt" <<'LEG'
src/legacy.ts(4,9): error TS2532: Object is possibly 'undefined'.
LEG
{ cat "$T/tsc-legacy.txt"; echo "src/legacy.ts(30,3): error TS4114: This member must have an 'override' modifier because it overrides a member in the base class 'Base'."; } > "$T/tsc-new.txt"
probe types tsc tsc 2 "$T/tsc-legacy.txt" "$T/tsc-new.txt" ts-strict-tsc

# a new a11y finding in a React file passes only when it is the recorded one; a second copy is new
{ cat "$T/eslint-legacy.txt"; echo "src/Form.tsx:12:5: A form label must be associated with a control (jsx-a11y/label-has-associated-control)"; } > "$T/eslint-dup.txt"
bash "$GB" -C "$T/ts-eslint" check lint colon --tool eslint --rc 1 < "$T/eslint-dup.txt" > /dev/null 2>&1
check 1 $? "a second copy of a recorded a11y finding is new and fails"

# fastapi: the full ruff set and strict pyright
cat > "$T/ruff-legacy.txt" <<'LEG'
src/legacy.py:5:1: TID252 Prefer absolute imports over relative imports from parent modules
src/legacy.py:20:5: S101 Use of `assert` detected
LEG
{ cat "$T/ruff-legacy.txt"; echo "src/legacy.py:44:9: PLR0913 Too many arguments in function definition (9 > 7)"; } > "$T/ruff-new.txt"
probe lint colon ruff 1 "$T/ruff-legacy.txt" "$T/ruff-new.txt" fastapi-ruff

cat > "$T/pyright-legacy.txt" <<'LEG'
  src/legacy.py:7:5 - error: Type of "x" is unknown (reportUnknownVariableType)
LEG
{ cat "$T/pyright-legacy.txt"; echo '  src/legacy.py:30:9 - error: Return type is unknown (reportUnknownParameterType)'; } > "$T/pyright-new.txt"
probe types pyright pyright 1 "$T/pyright-legacy.txt" "$T/pyright-new.txt" fastapi-pyright

# a clean tool run after adoption fails the recorded-gate rule only when the tool changes: a different tool is refused
out=$(bash "$GB" -C "$T/fastapi-ruff" check lint colon --tool eslint --rc 1 < "$T/ruff-legacy.txt" 2>&1)
check 1 $? "a gate recorded with ruff refuses another tool's output"
case "$out" in *"recorded with the tool 'ruff' but ran with 'eslint'"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: the refusal names the tool change, got: $out" ;; esac

echo "adopt-parity.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
