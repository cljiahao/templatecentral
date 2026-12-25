#!/usr/bin/env bash
# scripts/adopt-parity.test.sh — checks the adopt doc text against the stack templates, and runs the baseline gate on scratch fixtures.
# Usage: bash scripts/adopt-parity.test.sh
# Part 1 (doc text vs templates): every rule, flag and file that skills/migrate/general/adopt-install.md names exists in the stack templates it points to, and a11y is named for the React stacks only. It does not run the steps the doc describes.
# Part 2 (probes, scratch fixtures only): the baseline is the only allow-list. Findings recorded at adoption pass; a new finding, also in a touched file that already has recorded ones, fails.
# Part 3 (simulated): doc text for the lint and noImplicitOverride steps, plus one run of the seeded gate scripts against fake eslint and tsc stubs. The run is simulated: it does not prove real eslint or tsc behave the same, and CI installs neither.
# Part 4 (doc text): step 7a is written before step 11 and says to run plain lint only after it; the order is prose, not enforced.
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
# probe <gate> <adapter> <rc> <legacy-file> <new-file>: records the legacy output, then checks it, a touched file with a new finding, and a clean file with one.
probe() {
  local gate=$1 ad=$2 rc=$3 legacy=$4 plus=$5 label=$6 d="$T/$6"
  mkdir -p "$d/.claude"
  bash "$GB" -C "$d" record "$gate" "$ad" --rc "$rc" < "$legacy" > /dev/null 2>&1
  check 0 $? "$label: recording the legacy findings succeeds"
  bash "$GB" -C "$d" check "$gate" "$ad" --rc "$rc" < "$legacy" > /dev/null 2>&1
  check 0 $? "$label: adopted legacy code with recorded debt passes"
  bash "$GB" -C "$d" check "$gate" "$ad" --rc "$rc" < "$plus" > /dev/null 2>&1
  check 1 $? "$label: a new violation in a touched file fails"
}

# TypeScript: eslint (converted to the colon form) and tsc
cat > "$T/eslint-legacy.txt" <<'LEG'
src/legacy.ts:3:7: Use camelCase or PascalCase or UPPER_CASE for variable names (@typescript-eslint/naming-convention)
src/legacy.ts:9:1: Unexpected inline comment (no-inline-comments)
src/Form.tsx:12:5: A form label must be associated with a control (jsx-a11y/label-has-associated-control)
LEG
{ cat "$T/eslint-legacy.txt"; echo "src/legacy.ts:40:1: Unexpected inline comment (no-inline-comments)"; } > "$T/eslint-new.txt"
probe lint colon 1 "$T/eslint-legacy.txt" "$T/eslint-new.txt" ts-eslint

cat > "$T/tsc-legacy.txt" <<'LEG'
src/legacy.ts(4,9): error TS2532: Object is possibly 'undefined'.
LEG
{ cat "$T/tsc-legacy.txt"; echo "src/legacy.ts(30,3): error TS4114: This member must have an 'override' modifier because it overrides a member in the base class 'Base'."; } > "$T/tsc-new.txt"
probe types tsc 2 "$T/tsc-legacy.txt" "$T/tsc-new.txt" ts-strict-tsc

# a new a11y finding in a React file passes only when it is the recorded one; a second copy is new
{ cat "$T/eslint-legacy.txt"; echo "src/Form.tsx:12:5: A form label must be associated with a control (jsx-a11y/label-has-associated-control)"; } > "$T/eslint-dup.txt"
bash "$GB" -C "$T/ts-eslint" check lint colon --rc 1 < "$T/eslint-dup.txt" > /dev/null 2>&1
check 1 $? "a second copy of a recorded a11y finding is new and fails"

# fastapi: the full ruff set and strict pyright
cat > "$T/ruff-legacy.txt" <<'LEG'
src/legacy.py:5:1: TID252 Prefer absolute imports over relative imports from parent modules
src/legacy.py:20:5: S101 Use of `assert` detected
LEG
{ cat "$T/ruff-legacy.txt"; echo "src/legacy.py:44:9: PLR0913 Too many arguments in function definition (9 > 7)"; } > "$T/ruff-new.txt"
probe lint colon 1 "$T/ruff-legacy.txt" "$T/ruff-new.txt" fastapi-ruff

cat > "$T/pyright-legacy.txt" <<'LEG'
  src/legacy.py:7:5 - error: Type of "x" is unknown (reportUnknownVariableType)
LEG
{ cat "$T/pyright-legacy.txt"; echo '  src/legacy.py:30:9 - error: Return type is unknown (reportUnknownParameterType)'; } > "$T/pyright-new.txt"
probe types pyright 1 "$T/pyright-legacy.txt" "$T/pyright-new.txt" fastapi-pyright

# --- Part 3 (simulated): adoption leaves the project's plain lint, build and typecheck as green as before ---
# Fixture: legacy code with a lint violation and a class member that overrides without `override`. SIMULATED: fake eslint and tsc stand in for the tools (CI's quick-checks job installs neither); the fake tsc raises TS4114 only when tsconfig turns noImplicitOverride on.
WRAP='bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 .'
has "$DOC" "$WRAP" "doc wires the plain lint script through the baseline wrapper (nextjs, vite-react)"
has "$DOC" 'bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 "{src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js}"' "doc wires the plain lint script through the baseline wrapper (nestjs)"
has "$DOC" 'do not turn it on' "doc keeps noImplicitOverride off on adoption"
# shellcheck disable=SC2016 # backticks are literal doc text, not expansions
has "$DOC" 'New scaffolds keep it `true`' "doc keeps it on for new scaffolds"
D="$T/plain"
mkdir -p "$D/bin" "$D/src" "$D/scripts" "$D/.claude"
cp "$SK/scaffold/shared/template/scripts/gate-baselined.sh" "$SK/scaffold/shared/template/scripts/gate-baseline.sh" "$SK/scaffold/shared/template/scripts/lib.sh" "$D/scripts/"
cat > "$D/bin/eslint" <<'FAKE'
#!/usr/bin/env bash
# prints eslint --format json: one no-var message per `var ` line under src/
node -e '
const fs = require("fs");
const out = [];
for (const f of fs.readdirSync("src")) {
  const msgs = [];
  fs.readFileSync("src/" + f, "utf8").split("\n").forEach((l, i) => { if (/^var /.test(l)) msgs.push({ ruleId: "no-var", severity: 2, message: "Unexpected var, use let or const instead.", line: i + 1, column: 1 }); });
  if (msgs.length) out.push({ filePath: "src/" + f, messages: msgs });
}
console.log(JSON.stringify(out));
process.exit(out.length ? 1 : 0);
'
FAKE
cat > "$D/bin/tsc" <<'FAKE'
#!/usr/bin/env bash
if grep -q '"noImplicitOverride": true' tsconfig.json && grep -q 'extends' src/sub.ts && ! grep -q 'override ' src/sub.ts; then
  echo "src/sub.ts(1,40): error TS4114: This member must have an 'override' modifier because it overrides a member in the base class 'Base'."
  exit 2
fi
exit 0
FAKE
chmod +x "$D/bin/eslint" "$D/bin/tsc"
printf 'var legacy = 1;\nexport { legacy };\n' > "$D/src/legacy.ts"
printf 'class Base { run(): void {} }\nexport class Sub extends Base { run(): void {} }\n' > "$D/src/sub.ts"
# adopted tsconfig as the doc says: strict flags on, noImplicitOverride left as the project had it (absent)
printf '{ "compilerOptions": { "strict": true, "noUncheckedIndexedAccess": true } }\n' > "$D/tsconfig.json"
cat > "$D/package.json" <<PKG
{ "scripts": { "lint": "$WRAP", "typecheck": "tsc --noEmit", "build": "tsc --noEmit" } }
PKG
runs() { (cd "$D" && PATH="$D/bin:$PATH" sh -c "$(node -p "require('./package.json').scripts['$1']")" > /dev/null 2>&1); }
# the legacy violation is recorded at adoption
printf 'src/legacy.ts:1:1: Unexpected var, use let or const instead. [Error/no-var]\n' | bash "$GB" -C "$D" record lint colon --rc 1 > /dev/null 2>&1
check 0 $? "plain lint: recording the legacy finding succeeds"
runs lint; check 0 $? "plain lint exits 0 on baselined legacy findings"
runs typecheck; check 0 $? "plain typecheck exits 0 with noImplicitOverride left off"
runs build; check 0 $? "plain build exits 0 with noImplicitOverride left off"
printf 'var added = 2;\nexport { added };\n' > "$D/src/added.ts"
runs lint; check 1 $? "plain lint still fails on a newly added violation"
rm "$D/src/added.ts"
# control: the unwrapped script fails on the legacy finding, and the flag turned on breaks typecheck (the bugs this step prevents)
(cd "$D" && PATH="$D/bin:$PATH" eslint . > /dev/null 2>&1); check 1 $? "control: a bare eslint run fails on the legacy finding"
printf '{ "compilerOptions": { "strict": true, "noImplicitOverride": true } }\n' > "$D/tsconfig.json"
runs typecheck; check 2 $? "control: noImplicitOverride turned on fails typecheck with TS4114"
# greenfield: every stack template keeps noImplicitOverride on
for st in nextjs vite-react nestjs; do has "$SK/scaffold/$st/template/tsconfig.json" '"noImplicitOverride": true' "greenfield $st keeps noImplicitOverride on"; done

# --- Part 4: step 7a precedes step 11 in the doc, and tells the reader to lint only after step 11 (prose order only) ---
l7a=$(grep -n '^7a\. ' "$DOC" | head -1 | cut -d: -f1)
l11=$(grep -n '^11\. ' "$DOC" | head -1 | cut -d: -f1)
[ -n "$l7a" ] && [ -n "$l11" ] && [ "$l7a" -lt "$l11" ]; rc=$?; check 0 $rc "doc writes step 7a before step 11"
# shellcheck disable=SC2016 # backticks are literal doc text, not expansions
has "$DOC" 'run `pnpm lint` only after step 11' "step 7a says to run plain lint only after step 11"

# --- Part 5: the order and the files the adopt steps need (doc text only) ---
# shellcheck disable=SC2016 # backticks are literal doc text, not expansions
{
step() { grep "^$1\. " "$DOC" > "$D/step"; }
step 7
for f in scripts/gate-baselined.sh scripts/gate-baseline.sh scripts/lib.sh scripts/check-route-logging.mjs; do has "$D/step" "$f" "step 7 copies $f before the check script names it"; done
step 11; has "$D/step" '`pnpm build`' "step 11 says to build first"
step 8c
for f in src/lib/logger.ts with-logging.ts 'pnpm add pino@' 'pino-pretty@' 'app/api/health/route.ts' 'maps `@/*` to `./*`'; do has "$D/step" "$f" "step 8c installs $f"; done
l8c=$(grep -n '^8c\. ' "$DOC" | cut -d: -f1); l9=$(grep -n '^9\. ' "$DOC" | head -1 | cut -d: -f1)
[ -n "$l8c" ] && [ -n "$l9" ] && [ "$l8c" -lt "$l9" ]; rc=$?; check 0 $rc "the untested logger files land before the coverage floor (step 9)"
for n in 8 8a 8b; do step $n; lacks "$D/step" 'step 10' "step $n records the baseline in step 11"; done
has "$DOC" 'pip install --require-hashes -r requirements.txt' "fastapi step 1 installs a hashed lock"
}
# fastapi formats legacy code the way CI checks it, before the baseline run
# shellcheck disable=SC2016 # literal CI text
for f in "$SK"/scaffold/shared/template-ci/github-py/.github/workflows/ci.yml "$SK"/scaffold/shared/template-ci/azure-py/azure-pipelines.yml; do
  has "$f" 'ruff format --check src/ "${t[@]}"' "py CI checks the format of src and the test folders"
done
# shellcheck disable=SC2016 # literal doc text
{
cp "$SK/migrate/general/format-base.md" "$D/step"
has "$D/step" 'ruff format src/ $(bash <skill-dir>/../scaffold/shared/template-py/scripts/py-test-dirs.sh)' "the format section formats the paths CI checks"
has "$D/step" 'merge it into the base branch before the adoption pull request is opened' "the formatting lands on the base first"
has "$D/step" 'cut the adoption branch from it' "the adoption branch is cut after the formatting"
has "$D/step" 'pnpm-lock.yaml' "the format run keeps the lockfile out"
has "$SK/migrate/general/implementation.md" 'do it before anything writes a file' "Phase 3 A formats before anything is written"
has "$D/step" 'no dependency or setting changes' "config files may be reformatted, settings and lockfiles may not change"
has "$SK/migrate/general/implementation.md" 'User A → load `general/format-base.md`' "the Phase 0 seed formats on the base too"
has "$SK/migrate/general/adopt-install.md" 'when `.claude/gate-baseline.txt` exists' "the prune step needs a baseline file"
has "$SK/migrate/general/harness-refresh.md" '[format-base.md](format-base.md)' "the refresh route has the same step, before apply"
lacks "$DOC" 'rebase the adoption branch' "no step asks for a rebase"
grep "^9\. Dead-code gate" "$DOC" > "$D/step"; has "$D/step" '<folder>/knip.jsonc' "fastapi step 9 gives a frontend folder its knip config"
has "$D/step" 'with only the template'"'"'s `"$schema"` line' "the frontend folder's knip config has no entry pattern that matches nothing there"
grep "^5a\. Smoke" "$DOC" > "$D/step"; has "$D/step" 'GET /health' "fastapi smoke names the health route"
has "$DOC" 'create it empty' "an app with no variables still gets .env.example"
step 11; has "$D/step" 'after Phase 4 Step 4f-3 has written `.claude/harness.json`, and before Step 4f-4' "step 11 states its order against Phase 4"
}
# A project with no AGENTS.md gets the stack template: step 10a's command drops the references to the stack guide adoption never seeds, so the docs check does not record them as debt.
STRIP=$(grep -F "[ -d .claude/rules ] || { sed " "$DOC")
rc=1; [ -n "$STRIP" ] && rc=0
check 0 "$rc" "step 10a has the command that drops the stack-guide references"
l10a=$(grep -n '^10a\. ' "$DOC" | cut -d: -f1); l11=$(grep -n '^11\. ' "$DOC" | head -1 | cut -d: -f1)
rc=1; [ -n "$l10a" ] && [ -n "$l11" ] && [ "$l10a" -lt "$l11" ] && rc=0
check 0 "$rc" "the AGENTS.md fix comes before the step 11 baseline run"
for st in nextjs vite-react fastapi nestjs; do
  d="$T/agents-$st"; mkdir -p "$d/scripts" "$d/docs" "$d/src/app" "$d/src/components/widgets" "$d/src/lib/constants"
  cp "$SK/scaffold/shared/template/scripts/check-docs.sh" "$d/scripts/"
  : > "$d/docs/CONSTITUTION.md"; : > "$d/docs/harness.md"; : > "$d/src/router.tsx"; : > "$d/src/lib/constants/env.ts"
  sed 's/__TC_PROJECT_TITLE__/legacy/' "$SK/scaffold/$st/template-agents/AGENTS.md" > "$d/AGENTS.md"
  for sh in bash zsh; do
    command -v "$sh" > /dev/null 2>&1 || continue
    cp "$d/AGENTS.md" "$d/before"
    (cd "$d" && "$sh" -c "$STRIP"); check 0 $? "$st: the command runs under $sh"
    out=$(cd "$d" && bash scripts/check-docs.sh --raw AGENTS.md 2>&1); check 0 $? "$st ($sh): docs check of the copied AGENTS.md is clean: $out"
    lacks "$d/AGENTS.md" '.claude/rules' "$st ($sh): no stack-guide reference is left"
    removed=$(($(wc -l < "$d/before") - $(wc -l < "$d/AGENTS.md")))
    rc=1; [ "$removed" -ge 0 ] && [ "$removed" -le 1 ] && rc=0
    check 0 "$rc" "$st ($sh): at most the one rules-only line is removed"
    cp "$d/before" "$d/AGENTS.md"
  done
  mkdir -p "$d/.claude/rules"; (cd "$d" && bash -c "$STRIP"); cmp -s "$d/before" "$d/AGENTS.md"; check 0 $? "$st: a project with its own .claude/rules keeps its AGENTS.md"
done

# step 5 installs the diff-cover pin the diffcover gate reads
step 5; has "$D/step" 'diff-cover' "step 5 installs diff-cover"
# shellcheck disable=SC2016 # $v is literal guide text
has "$DOC" 'pipx install --force "diff-cover==$v"' "the install command is there"
v=$(sed -n 's/^DIFF_COVER_VERSION="\(.*\)"$/\1/p' "$SK/scaffold/shared/template/.claude/ci-gates.sh")
rc=1; [ -n "$v" ] && rc=0
check 0 "$rc" "the pin step 5a reads is there"

# The first push needs a Cobertura report that holds the files adoption copies.
step 7
for w in cobertura coverage.include coverageReporters collectCoverageFrom; do has "$D/step" "$w" "step 7 names $w"; done
for c in nextjs/template/vitest.config.ts nestjs/template/vitest.config.mts vite-react/template/vite.config.ts; do
  st=${c%%/*}; c="$SK/scaffold/$c"
  has "$D/step" "$(basename "$c")" "step 7 names the $st config"
  has "$c" "'cobertura'" "the $st config writes the report"
done
step 8c
for t in test/api/health.test.ts test/api/with-logging.test.ts; do
  has "$D/step" "$t" "step 8c copies $t"
  rc=1; [ -f "$SK/scaffold/nextjs/template/$t" ] && rc=0
  check 0 "$rc" "the template holds $t"
done
step 8; has "$D/step" 'dist/**' "the build output is ignored before the baseline is recorded"

lacks "$SK/scaffold/nextjs/template/src/app/api/health/route.ts" '_req' "the copied health route has no unused argument"

echo "adopt-parity.test (part 3 is simulated): $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
