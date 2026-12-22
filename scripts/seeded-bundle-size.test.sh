#!/usr/bin/env bash
# scripts/seeded-bundle-size.test.sh — the seeded check-bundle-size gate: it fails over the gzip budget, fails closed without build output, and skips stacks with no browser bundle.
# Fixtures use incompressible files so the gzip size is known. A real run scaffolds nextjs and vite-react, installs, builds and measures the real output
# (public registry only, no key). shadcn components are not part of the template, so the real build uses tiny stand-ins for them.
# A missing tool for the real run fails the test; ALLOW_SKIP_REAL=1 skips it with a SKIPPED: line.
# Usage: bash scripts/seeded-bundle-size.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/pnpm-install-retry.sh
source "$REPO_ROOT/scripts/pnpm-install-retry.sh" || { echo "seeded-bundle-size.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }
SH="$REPO_ROOT/skills/scaffold/shared"
GATE="$SH/template/scripts/check-bundle-size.sh"
BUDGET="$SH/template/.claude/bundle-budget.txt"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-bundle-size.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-bundle-size.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-bs.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

BASH_BIN=$(command -v bash)

# run <dir> [env]: sets OUT and EC from running the gate inside a fixture directory.
run() {
  local d=$1
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BUNDLE_DIR -u BUNDLE_BUDGET_FILE "$@" "$BASH_BIN" "$GATE" 2>&1)
  EC=$?
}
# blob <kb> <file>: an incompressible file of about <kb> KB, so its gzip size is about the same.
blob() {
  mkdir -p "$(dirname "$2")"
  head -c "$(($1 * 1024))" /dev/urandom > "$2"
}
# fixture <name> <stack> <budget-kb>: a project with the stack's config file and a budget file; sets D.
fixture() {
  D="$T/$1"
  mkdir -p "$D/.claude"
  case "$2" in
    nextjs) : > "$D/next.config.ts" ;;
    vite-react) : > "$D/vite.config.ts" ;;
  esac
  case "$2" in
    nextjs | vite-react) printf '{\n  "stack": "%s"\n}\n' "$2" > "$D/.claude/harness.json" ;;
    *) printf '{\n  "stack": "fastapi"\n}\n' > "$D/.claude/harness.json" ;;
  esac
  printf 'max_gzip_kb %s\n' "$3" > "$D/.claude/bundle-budget.txt"
}

fixture next-ok nextjs 100
blob 30 "$D/.next/static/chunks/main.js"
blob 20 "$D/.next/static/css/app.css"
run "$D"
check 0 "$EC" "control: nextjs output under the budget passes ($OUT)"
has "ok (nextjs" "$OUT" "control names the stack"

fixture next-big nextjs 100
blob 90 "$D/.next/static/chunks/big-chunk.js"
blob 30 "$D/.next/static/chunks/small.js"
blob 5 "$D/.next/static/css/app.css"
run "$D"
check 1 "$EC" "nextjs output over the budget fails"
has "budget 100 KB" "$OUT" "message gives the budget"
has "bytes gzip of JS and CSS" "$OUT" "message reports bytes, not a truncated KB"
has "KB rounded up" "$OUT" "message says the KB figure is rounded up"
has "big-chunk.js" "$OUT" "message lists the biggest file"
has "dynamic import" "$OUT" "message says how to fix it"
case "$OUT" in
  *big-chunk.js*small.js*app.css*) check ordered ordered "biggest files are listed largest first" ;;
  *) check ordered "$OUT" "biggest files are listed largest first" ;;
esac

# Adoption baseline: record the over-budget total, then pass while it does not grow, fail past it.
fixture bl nextjs 40
echo '{}' > "$D/package.json"
mkdir -p "$D/scripts"; cp "$SH/template/scripts/"* "$D/scripts/"
blob 90 "$D/.next/static/chunks/main.js"
run "$D"
check 1 "$EC" "baseline: an app over budget with no baseline fails"
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run record bundle-size 2>&1)
has "bundle-size recorded" "$BLOUT" "baseline: run record writes the bundle-size entry ($BLOUT)"
has "bundle-size" "$(cat "$D/.claude/gate-baseline.txt")" "baseline: the entry is in .claude/gate-baseline.txt"
run "$D"
check 0 "$EC" "baseline: the recorded bundle passes ($OUT)"
has "adoption baseline" "$OUT" "baseline: the pass says it used the baseline"
run "$D" TC_BASELINE_OFF=1
check 1 "$EC" "baseline: TC_BASELINE_OFF=1 ignores the baseline"
blob 30 "$D/.next/static/chunks/more.js"
run "$D"
check 1 "$EC" "baseline: a bundle that grew past the recorded size fails"
blob 5 "$D/.next/static/chunks/more.js"
rm -f "$D/.next/static/chunks/more.js"
rm -rf "$D/.next"
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run record bundle-size 2>&1)
has "build the app" "$BLOUT" "baseline: no build output records nothing and says to build"
has "bundle-size" "$(cat "$D/.claude/gate-baseline.txt")" "baseline: a failed measurement leaves the recorded entry"

# an app within budget at adoption gets an entry too, so a CI that measures only recorded apps sees it
fixture blw nextjs 100
echo '{}' > "$D/package.json"
mkdir -p "$D/scripts"; cp "$SH/template/scripts/"* "$D/scripts/"
blob 20 "$D/.next/static/chunks/main.js"
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run record bundle-size 2>&1)
check 0 "$?" "within budget: run record exits 0 ($BLOUT)"
has "bundle-size recorded" "$BLOUT" "within budget: the entry is recorded ($BLOUT)"
has "gzip byte(s) for 1 frontend folder(s)" "$BLOUT" "within budget: the message counts bytes"
ENTRY=$(grep '^bundle-size' "$D/.claude/gate-baseline.txt")
check 1 "$([ -n "$ENTRY" ] && echo 1 || echo 0)" "within budget: the entry is in .claude/gate-baseline.txt"
run "$D"
check 0 "$EC" "within budget: the gate passes ($OUT)"
blob 30 "$D/.next/static/chunks/more.js"
run "$D"
check 0 "$EC" "within budget: growth that stays inside the budget passes ($OUT)"
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run record bundle-size 2>&1)
check 0 "$?" "within budget: recording again after growth inside the budget exits 0 ($BLOUT)"
has "the recorded entry stands" "$BLOUT" "within budget: recording again says the entry stands"
check "$ENTRY" "$(grep '^bundle-size' "$D/.claude/gate-baseline.txt")" "within budget: recording again does not raise the entry"
blob 90 "$D/.next/static/chunks/big.js"
run "$D"
check 1 "$EC" "within budget: growth past the budget fails"
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run record bundle-size 2>&1)
check 1 "$?" "within budget: record refuses a total over the budget and the entry"
has "may only shrink" "$BLOUT" "within budget: the refusal says why"

# an app adopted before in-budget entries existed: a refresh records over its committed baseline, and a new row there is growth the ratchet refuses
fixture blr nextjs 100
echo '{}' > "$D/package.json"
mkdir -p "$D/scripts" "$D/.claude"; cp "$SH/template/scripts/"* "$D/scripts/"
blob 20 "$D/.next/static/chunks/main.js"
printf '# templatecentral gate baseline v3\ndocs\tREADME.md\t1\n' > "$D/.claude/gate-baseline.txt"
git -C "$D" init -q; git -C "$D" add .claude/gate-baseline.txt; git -C "$D" -c user.email=t@t -c user.name=t -c core.hooksPath=/dev/null commit -qm base
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run record bundle-size 2>&1)
check 0 "$?" "committed baseline: run record exits 0 ($BLOUT)"
has "record adds none" "$BLOUT" "committed baseline: run record says why no entry is added"
check "" "$(git -C "$D" diff --name-only)" "committed baseline: run record leaves the file as it was"
BLOUT=$(cd "$D" && bash scripts/gate-baseline.sh run rebaseline bundle-size 2>&1)
check 0 "$?" "committed baseline: rebaseline exits 0 ($BLOUT)"
has "bundle-size" "$(cat "$D/.claude/gate-baseline.txt")" "committed baseline: rebaseline adds the entry"

fixture vite-ok vite-react 100
blob 40 "$D/dist/assets/index-abc.js"
blob 10 "$D/dist/assets/index-abc.css"
run "$D"
check 0 "$EC" "control: vite output under the budget passes ($OUT)"

fixture vite-big vite-react 50
blob 60 "$D/dist/assets/index-abc.js"
run "$D"
check 1 "$EC" "vite output over the budget fails"
has "index-abc.js" "$OUT" "vite message names the file"

fixture vite-types vite-react 10
blob 60 "$D/dist/assets/font.woff2"
blob 60 "$D/dist/assets/index.js.map"
blob 1 "$D/dist/assets/index.js"
run "$D"
check 0 "$EC" "fonts and source maps are not counted ($OUT)"

fixture next-nobuild nextjs 100
run "$D"
check 2 "$EC" "no build output cannot be measured (exit 2)"
has "Build first" "$OUT" "message says to build first"

fixture next-nojs nextjs 100
mkdir -p "$D/.next/static/media"
blob 1 "$D/.next/static/media/logo.png"
run "$D"
check 2 "$EC" "a build folder with no JS or CSS cannot be measured"
has "no .js or .css files" "$OUT" "message says nothing was found"

fixture no-budget vite-react 100
rm "$D/.claude/bundle-budget.txt"
blob 1 "$D/dist/a.js"
run "$D"
check 2 "$EC" "a missing budget file cannot be measured"
has "bundle-budget.txt is missing" "$OUT" "message names the budget file"

fixture bad-budget vite-react 100
blob 1 "$D/dist/a.js"
for bad in lots 0 -5 "" 007 1.5 "5 0" 12345678901234567890 1234567; do
  printf 'max_gzip_kb %s\n' "$bad" > "$D/.claude/bundle-budget.txt"
  run "$D"
  check 2 "$EC" "budget '$bad' is rejected"
  has "needs a line 'max_gzip_kb <whole number above 0, 6 digits at most, no leading zeros>'" "$OUT" "budget '$bad' message says the fix"
done
printf '# no key here\n' > "$D/.claude/bundle-budget.txt"
run "$D"
check 2 "$EC" "a budget file without the key is rejected"

# Budget-file parser parity with gate-ratchet.sh: every form the ratchet reads differently or refuses is refused here too, so the two never disagree in the unsafe direction (the gate passing a budget the ratchet would flag).
# budget_text <label> <text as printf %b> <want exit>: the budget file holds exactly this text.
budget_text() {
  printf '%b' "$2" > "$D/.claude/bundle-budget.txt"
  run "$D"
  check "$3" "$EC" "budget file '$1' exits $3 ($OUT)"
}
fixture parser vite-react 100
blob 1 "$D/dist/a.js"
budget_text "control: one clean line" 'max_gzip_kb 100\n' 0
budget_text "no trailing newline" 'max_gzip_kb 100' 0
budget_text "duplicate key" 'max_gzip_kb 100\nmax_gzip_kb 900\n' 2
has "more than one max_gzip_kb line" "$OUT" "duplicate key message says why"
budget_text "key with a colon" 'max_gzip_kb: 900\n' 2
budget_text "key with an equals sign" 'max_gzip_kb=900\n' 2
budget_text "plus sign" 'max_gzip_kb +900\n' 2
budget_text "hex" 'max_gzip_kb 0x384\n' 2
budget_text "exponent" 'max_gzip_kb 4e3\n' 2
budget_text "leading zero" 'max_gzip_kb 0900\n' 2
budget_text "huge value" 'max_gzip_kb 99999999999999999999\n' 2
budget_text "empty file" '' 2
budget_text "carriage return" 'max_gzip_kb 100\r\n' 2
has "carriage return in " "$OUT" "CRLF message names the cause"
has "/.claude/bundle-budget.txt: save it with LF" "$OUT" "CRLF message names the file and the fix"
budget_text "carriage return mid-file" '# note\r\nmax_gzip_kb 100\n' 2

# The folder the gate reads is fixed and fresh: tracked build output is refused, and a build that wrote somewhere else leaves nothing to measure.
# git_fixture <name> <stack> <budget-kb>: a fixture that is a git repository.
git_fixture() {
  fixture "$1" "$2" "$3"
  (cd "$D" && git init -q . > /dev/null 2>&1)
}
git_fixture tracked-ok vite-react 100
blob 5 "$D/dist/a.js"
run "$D"
check 0 "$EC" "control: untracked build output in a git project passes ($OUT)"
git_fixture tracked-dist vite-react 100
blob 5 "$D/dist/a.js"
(cd "$D" && git add -f dist/a.js > /dev/null 2>&1)
run "$D"
check 2 "$EC" "a tracked dist is refused"
has "build output is tracked by git (dist/a.js)" "$OUT" "message names the tracked file"
git_fixture tracked-next nextjs 100
blob 5 "$D/.next/static/a.js"
(cd "$D" && git add -f .next/static/a.js > /dev/null 2>&1)
run "$D"
check 2 "$EC" "a tracked .next is refused"
has "build output is tracked by git" "$OUT" "message says it is tracked"
git_fixture tracked-other nextjs 100
blob 5 "$D/dist/a.js"
(cd "$D" && git add -f dist/a.js > /dev/null 2>&1)
run "$D"
check 2 "$EC" "a tracked dist is refused on a Next.js project too, whatever the stack reads"
fixture outdir vite-react 100
blob 5 "$D/build/a.js"
run "$D"
check 2 "$EC" "a build written to another folder (build.outDir) leaves dist missing and exits 2"
has "no build output at dist" "$OUT" "message names the folder the gate reads"
fixture emptydir vite-react 100
mkdir -p "$D/dist"
run "$D"
check 2 "$EC" "an empty dist exits 2"
has "no .js or .css files under dist" "$OUT" "message says the folder holds nothing to measure"
fixture nextdistmissing nextjs 100
blob 5 "$D/dist/a.js"
run "$D"
check 2 "$EC" "a Next.js build with no .next/static exits 2 even when dist holds files"
has "no build output at .next/static" "$OUT" "message names the folder the gate reads"

# The stack comes from harness.json (a frozen file): a browser stack with no config in the folder is never a skip.
# recorded <name> <stack in harness.json> [config file]: a project whose harness.json records <stack>.
recorded() {
  D="$T/$1"
  mkdir -p "$D/.claude"
  printf '{\n  "templatecentral_version": "8.0.0",\n  "stack": "%s",\n  "seeded_at": "2026-01-01"\n}\n' "$2" > "$D/.claude/harness.json"
  printf 'max_gzip_kb 100\n' > "$D/.claude/bundle-budget.txt"
  if [ -n "${3:-}" ]; then : > "$D/$3"; fi
}
recorded rec-vite vite-react vite.config.ts
blob 5 "$D/dist/a.js"
run "$D"
check 0 "$EC" "control: recorded vite-react with its config measures ($OUT)"
recorded rec-next-moved nextjs
mkdir -p "$D/apps/web"
: > "$D/apps/web/next.config.ts"
echo '{"dependencies":{}}' > "$D/package.json"
blob 5 "$D/apps/web/.next/static/a.js"
run "$D"
check 2 "$EC" "recorded nextjs with the app moved into a subfolder and the root package.json emptied is not a skip"
has "records the stack as nextjs" "$OUT" "message names the recorded stack"
has "BUNDLE_DIR" "$OUT" "message says how to point the gate at the subfolder"
run "$D" BUNDLE_DIR=apps/web
check 0 "$EC" "the same project passes once BUNDLE_DIR names the subfolder ($OUT)"
recorded rec-vite-moved vite-react
run "$D"
check 2 "$EC" "recorded vite-react with no vite config is not a skip"
recorded rec-fastapi fastapi
run "$D"
check 0 "$EC" "recorded fastapi still skips ($OUT)"
has "skipped" "$OUT" "fastapi skip names the reason"
recorded rec-nestjs nestjs
run "$D"
check 0 "$EC" "recorded nestjs still skips ($OUT)"

# A harness.json that is missing, has no stack or an unknown one is refused: the gate never guesses the stack.
fixture hj-control vite-react 100
blob 5 "$D/dist/a.js"
run "$D"
check 0 "$EC" "control: harness.json with a stack measures ($OUT)"
rm "$D/.claude/harness.json"
run "$D"
check 2 "$EC" "a missing harness.json is refused, not a skip or a guess"
has "harness.json is missing" "$OUT" "message says the file is missing"
printf '{ "templatecentral_version": "8.0.0" }\n' > "$D/.claude/harness.json"
run "$D"
check 2 "$EC" "a harness.json with no stack key is refused"
has "has no \"stack\"" "$OUT" "message says the stack is missing"
printf '{ "stack": "" }\n' > "$D/.claude/harness.json"
run "$D"
check 2 "$EC" "an empty stack is refused"
printf '{ "stack": "rails" }\n' > "$D/.claude/harness.json"
run "$D"
check 2 "$EC" "an unknown stack is refused"
printf 'not json at all\n' > "$D/.claude/harness.json"
run "$D"
check 2 "$EC" "a garbled harness.json is refused"
rm -rf "$D/dist"
fixture hj-skip nestjs 100
rm "$D/.claude/harness.json"
run "$D"
check 2 "$EC" "a stack with no bundle also needs its harness.json (no config, no file)"
printf '{ "stack": "nestjs" }\n' > "$D/.claude/harness.json"
run "$D"
check 0 "$EC" "control: the same project with a recorded nestjs skips ($OUT)"

# --build: the old output is deleted, then pnpm run build runs in the frontend folder; a build that writes elsewhere leaves nothing to measure.
stubdir="$T/stub"
mkdir -p "$stubdir"
cat > "$stubdir/pnpm" <<'STUB'
#!/usr/bin/env bash
if [ -n "${STUB_FAIL:-}" ]; then echo "stub build failed" >&2; exit 1; fi
mkdir -p "${STUB_OUT:-dist}"
printf 'console.log(1)\n' > "${STUB_OUT:-dist}/a.js"
echo "$PWD" >> "${STUB_LOG:-/dev/null}"
STUB
chmod +x "$stubdir/pnpm"
run_build() { # run_build <dir> [env]: the gate with --build and the stub pnpm first on PATH
  local d=$1
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BUNDLE_DIR -u BUNDLE_BUDGET_FILE PATH="$stubdir:$PATH" "$@" "$BASH_BIN" "$GATE" --build 2>&1)
  EC=$?
}
fixture build-ok vite-react 100
run_build "$D"
check 0 "$EC" "control: --build builds and measures ($OUT)"
fixture build-stale vite-react 100
blob 900 "$D/dist/stale.js"
run "$D"
check 1 "$EC" "control: the stale 900 KB output alone is over budget"
run_build "$D"
check 0 "$EC" "--build deletes the stale output before it measures ($OUT)"
if [ -e "$D/dist/stale.js" ]; then stale_rc=0; else stale_rc=1; fi
check 1 "$stale_rc" "the stale file is gone after --build"
fixture build-moved vite-react 100
blob 900 "$D/dist/stale.js"
run_build "$D" STUB_OUT=build
check 2 "$EC" "a build that writes outside dist leaves nothing to measure, the stale dist is not used"
fixture build-fail vite-react 100
blob 5 "$D/dist/a.js"
run_build "$D" STUB_FAIL=1
check 2 "$EC" "a failing build exits 2 instead of measuring the old output"
has "the build failed" "$OUT" "message says the build failed"
fixture build-sub vite-react 100
mkdir -p "$D/apps/web"
: > "$D/apps/web/vite.config.ts"
rm "$D/vite.config.ts"
blob 900 "$D/apps/web/dist/stale.js"
log="$T/sub.log"
: > "$log"
run_build "$D" BUNDLE_DIR=apps/web STUB_LOG="$log"
check 0 "$EC" "--build with BUNDLE_DIR builds in the frontend folder ($OUT)"
has "/apps/web" "$(cat "$log")" "the build ran inside BUNDLE_DIR"
# The build stamp: a successful --build records the sources it built from, so smoke.sh reuses it; a failed build records none.
fixture build-stamp vite-react 100
printf 'dist/\n' > "$D/.gitignore"
(cd "$D" && git init -q . 2> /dev/null)
run_build "$D"
check 0 "$EC" "stamp: --build passes in a git folder ($OUT)"
if [ -s "$D/.git/tc-build-stamp" ]; then stamp_rc=0; else stamp_rc=1; fi
check 0 "$stamp_rc" "stamp: a successful --build writes the build stamp"
fixture build-stamp-fail vite-react 100
printf 'dist/\n' > "$D/.gitignore"
(cd "$D" && git init -q . 2> /dev/null)
blob 5 "$D/dist/a.js"
run_build "$D" STUB_FAIL=1
check 2 "$EC" "stamp: a failed build exits 2"
if [ -e "$D/.git/tc-build-stamp" ]; then stamp_rc=0; else stamp_rc=1; fi
check 1 "$stamp_rc" "stamp: a failed build writes no stamp"
fixture build-none nestjs 100
run_build "$D" STUB_FAIL=1
check 0 "$EC" "a stack with no bundle never builds ($OUT)"

# --build on an adopted vite-react project: the type check runs through gate-baselined.sh, so an error recorded at adoption does not stop the build and a new one does; vite build still runs and the size limit still holds.
stubts="$T/stubts"
mkdir -p "$stubts"
cat > "$stubts/pnpm" <<'STUB'
#!/usr/bin/env bash
echo "pnpm $*" >> "${STUB_LOG:-/dev/null}"
case "${1:-} ${2:-}" in
  "exec tsc")
    [ -n "${STUB_TSC_ERR:-}" ] && printf '%b' "$STUB_TSC_ERR" && exit 2
    exit 0 ;;
  "exec vite")
    mkdir -p dist
    head -c "${STUB_VITE_BYTES:-100}" /dev/urandom > dist/a.js
    exit 0 ;;
  "run build")
    echo "RUNBUILD" >> "${STUB_LOG:-/dev/null}"
    mkdir -p dist
    printf 'x\n' > dist/a.js
    exit 0 ;;
esac
exit 0
STUB
chmod +x "$stubts/pnpm"
OLD_ERR='src/a.ts(1,1): error TS2322: Type string is not assignable to type number.\n'
NEW_ERR='src/b.ts(2,2): error TS2304: Cannot find name x.\n'
# adopted <name> <build-script>: a vite-react fixture with the seeded scripts, a recorded types baseline holding OLD_ERR; sets D.
adopted() {
  fixture "$1" vite-react 100
  mkdir -p "$D/scripts" "$D/src" "$D/node_modules"
  cp "$SH"/template/scripts/gate-baseline.sh "$SH"/template/scripts/gate-baselined.sh "$D/scripts/"; cp "$SH"/template/scripts/lib.sh "$D/scripts/"
  printf '{"scripts": {"build": "%s"}}\n' "$2" > "$D/package.json"
  printf '{"compilerOptions": {}}\n' > "$D/tsconfig.json"
  (cd "$D" && PATH="$stubts:$PATH" STUB_TSC_ERR="$OLD_ERR" "$BASH_BIN" scripts/gate-baseline.sh run record > "$T/rec-$1.log" 2>&1)
}
run_ts() { # run_ts <dir> [env]: gate --build with the type-check stub first on PATH
  local d=$1
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BUNDLE_DIR -u BUNDLE_BUDGET_FILE PATH="$stubts:$PATH" "$@" "$BASH_BIN" "$GATE" --build 2>&1)
  EC=$?
}
adopted bl-legacy 'tsc -b && vite build'
has "types" "$(cat "$D/.claude/gate-baseline.txt" 2> /dev/null)" "setup: the adoption recorded the types gate ($(cat "$T/rec-bl-legacy.log"))"
log="$T/bl1.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
check 0 "$EC" "adopted: a recorded type error does not stop the build ($OUT)"
has "pnpm exec vite build" "$(cat "$log")" "adopted: vite build ran after the type check"
if grep -q RUNBUILD "$log"; then rb=1; else rb=0; fi
check 0 "$rb" "adopted: pnpm run build did not run"
adopted bl-new 'tsc -b && vite build'
log="$T/bl2.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR$NEW_ERR" STUB_LOG="$log"
check 2 "$EC" "adopted: a new type error stops the gate ($OUT)"
if grep -q 'vite build' "$log"; then vb=1; else vb=0; fi
check 0 "$vb" "adopted: a new type error stops before vite build"
adopted bl-crash 'tsc -b && vite build'
run_ts "$D" STUB_TSC_ERR='Segmentation fault\n'
check 2 "$EC" "adopted: a crashing type checker fails closed ($OUT)"
adopted bl-size 'tsc -b && vite build'
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_VITE_BYTES=$((300 * 1024))
check 1 "$EC" "adopted: the size limit still fails over budget ($OUT)"
has "budget 100 KB" "$OUT" "adopted: over-budget message"
adopted bl-custom 'tsc -p tsconfig.app.json && vite build'
log="$T/bl3.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
has "RUNBUILD" "$(cat "$log")" "adopted with a custom build script: pnpm run build runs unchanged"
adopted bl-refs 'tsc -b && vite build'
printf '{"references": [{"path": "./a"}]}\n' > "$D/tsconfig.json"
log="$T/bl4.log"; : > "$log"
run_ts "$D" STUB_LOG="$log"
has "RUNBUILD" "$(cat "$log")" "adopted with tsconfig references: pnpm run build runs unchanged"
# split path: the other two accepted build strings split too (vite ran, pnpm run build did not)
for bs in 'tsc && vite build' 'tsc --noEmit && vite build'; do
  adopted bl-variant "$bs"
  log="$T/blv.log"; : > "$log"
  run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
  check 0 "$EC" "adopted with build '$bs': a recorded type error does not stop the build ($OUT)"
  has "pnpm exec vite build" "$(cat "$log")" "adopted with build '$bs': vite build ran after the type check"
  if grep -q RUNBUILD "$log"; then rb=1; else rb=0; fi
  check 0 "$rb" "adopted with build '$bs': pnpm run build did not run"
done
# the split skips prebuild and postbuild, so a project with either keeps pnpm run build
for hook in prebuild postbuild; do
  adopted bl-hook 'tsc -b && vite build'
  printf '{"scripts": {"build": "tsc -b && vite build", "%s": "echo hook"}}\n' "$hook" > "$D/package.json"
  log="$T/blh.log"; : > "$log"
  run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
  has "RUNBUILD" "$(cat "$log")" "adopted with a $hook script: pnpm run build runs unchanged"
done
# the baseline file must be a regular file that records the types gate, and BUNDLE_DIR must be unset
adopted bl-link 'tsc -b && vite build'
cp "$D/.claude/gate-baseline.txt" "$D/real-baseline.txt"; rm "$D/.claude/gate-baseline.txt"; ln -s ../real-baseline.txt "$D/.claude/gate-baseline.txt"
log="$T/bll.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
has "RUNBUILD" "$(cat "$log")" "a symlinked baseline file does not split"
adopted bl-dir 'tsc -b && vite build'
rm "$D/.claude/gate-baseline.txt"; mkdir "$D/.claude/gate-baseline.txt"
log="$T/bld.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
has "RUNBUILD" "$(cat "$log")" "a baseline path that is not a regular file does not split"
adopted bl-notypes 'tsc -b && vite build'
printf '# templatecentral gate baseline v3\nduplicate-tests\ttest/a.py\t1\n' > "$D/.claude/gate-baseline.txt"
log="$T/blt.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log"
has "RUNBUILD" "$(cat "$log")" "a baseline with no types entry does not split"
adopted bl-bdir 'tsc -b && vite build'
log="$T/blb.log"; : > "$log"
run_ts "$D" STUB_TSC_ERR="$OLD_ERR" STUB_LOG="$log" BUNDLE_DIR=.
has "RUNBUILD" "$(cat "$log")" "BUNDLE_DIR set: pnpm run build runs unchanged ($OUT)"
fixture bl-fresh vite-react 100
printf '{"scripts": {"build": "tsc -b && vite build"}}\n' > "$D/package.json"
printf '{"compilerOptions": {}}\n' > "$D/tsconfig.json"
log="$T/bl5.log"; : > "$log"
run_ts "$D" STUB_LOG="$log"
has "RUNBUILD" "$(cat "$log")" "fresh scaffold, no baseline: pnpm run build runs as before ($OUT)"
run "$D"
OUT=$(cd "$D" && "$BASH_BIN" "$GATE" --nope 2>&1)
check 2 $? "an unknown argument is refused"

fixture override vite-react 1
blob 5 "$D/dist/a.js"
run "$D"
check 1 "$EC" "control for the override: over a 1 KB budget"
printf 'max_gzip_kb 100\n' > "$D/other-budget.txt"
run "$D" BUNDLE_BUDGET_FILE=other-budget.txt
check 0 "$EC" "BUNDLE_BUDGET_FILE points the gate at another budget ($OUT)"

# Six digits is the cap; a trailing comment is allowed.
printf 'max_gzip_kb 999999\n' > "$D/.claude/bundle-budget.txt"
run "$D"
check 0 "$EC" "a 6-digit budget is accepted ($OUT)"
printf 'max_gzip_kb 100 # raised for the charts page\n' > "$D/.claude/bundle-budget.txt"
run "$D"
check 0 "$EC" "a trailing comment on the budget line is accepted ($OUT)"
printf 'max_gzip_kb 1 # tight\n' > "$D/.claude/bundle-budget.txt"
run "$D"
check 1 "$EC" "the number before the comment is the budget"

# A budget-file override widens the gate, so CI refuses it.
printf 'max_gzip_kb 100\n' > "$D/other-budget.txt"
for ci in GITHUB_ACTIONS=true TF_BUILD=True; do
  run "$D" "$ci" BUNDLE_BUDGET_FILE=other-budget.txt
  check 2 "$EC" "BUNDLE_BUDGET_FILE is refused with $ci"
  has "not allowed in CI" "$OUT" "refusal under $ci says why"
done
run "$D" BUNDLE_BUDGET_FILE=other-budget.txt
check 0 "$EC" "BUNDLE_BUDGET_FILE is allowed outside CI ($OUT)"
run "$D" GITHUB_ACTIONS=true
check 1 "$EC" "without the override, CI still measures against the seeded budget file"

# A sub-KB overshoot must not round down to a pass.
fixture round vite-react 1
mkdir -p "$D/dist"
head -c 1500 /dev/urandom > "$D/dist/a.js"
run "$D"
check 1 "$EC" "about 1.5 KB gzip fails a 1 KB budget (rounded up, not truncated)"

# BUNDLE_DIR: the frontend lives in a subfolder.
D="$T/mono"
mkdir -p "$D/.claude" "$D/backend" "$D/frontend"
printf '{ "stack": "nextjs" }\n' > "$D/.claude/harness.json"
echo '{"dependencies":{"next":"16"}}' > "$D/frontend/package.json"
: > "$D/frontend/next.config.ts"
printf 'max_gzip_kb 100\n' > "$D/.claude/bundle-budget.txt"
blob 20 "$D/frontend/.next/static/a.js"
run "$D" BUNDLE_DIR=frontend
check 0 "$EC" "BUNDLE_DIR points the gate at the frontend folder ($OUT)"
run "$D" BUNDLE_DIR=nowhere
check 2 "$EC" "BUNDLE_DIR that is not a folder cannot measure"
has "BUNDLE_DIR 'nowhere' is not a folder" "$OUT" "message names the folder"
printf 'max_gzip_kb 1\n' > "$D/.claude/bundle-budget.txt"
run "$D" BUNDLE_DIR=frontend
check 1 "$EC" "BUNDLE_DIR with a tight budget fails over budget"

# package.json depends on next or vite but no config is found: never a silent skip.
D="$T/noconfig-next"
mkdir -p "$D/.claude"
printf '{ "stack": "nextjs" }\n' > "$D/.claude/harness.json"
echo '{"dependencies":{"next":"16"}}' > "$D/package.json"
run "$D"
check 2 "$EC" "package.json with next and no next.config.* cannot be measured, not skipped"
has "depends on next or vite, but there is no next.config.* or vite.config.*" "$OUT" "message names the problem"
has "BUNDLE_DIR" "$OUT" "message says how to fix it"
D="$T/noconfig-vite"
mkdir -p "$D/.claude"
printf '{ "stack": "vite-react" }\n' > "$D/.claude/harness.json"
echo '{"devDependencies":{"vite":"8"}}' > "$D/package.json"
run "$D"
check 2 "$EC" "package.json with vite and no vite.config.* cannot be measured, not skipped"
D="$T/node-only"
mkdir -p "$D/.claude"
printf '{ "stack": "nestjs" }\n' > "$D/.claude/harness.json"
echo '{"dependencies":{"@nestjs/core":"11"}}' > "$D/package.json"
run "$D"
check 0 "$EC" "package.json with neither next nor vite is skipped ($OUT)"

D="$T/nest"
mkdir -p "$D/.claude"
printf '{ "stack": "nestjs" }\n' > "$D/.claude/harness.json"
echo '{}' > "$D/nest-cli.json"
run "$D"
check 0 "$EC" "a nestjs project is skipped ($OUT)"
has "skipped" "$OUT" "skip says why in one line"
check 1 "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "skip is one line"
D="$T/py"
mkdir -p "$D/.claude"
printf '{ "stack": "fastapi" }\n' > "$D/.claude/harness.json"
echo fastapi > "$D/requirements.txt"
run "$D"
check 0 "$EC" "a fastapi project is skipped ($OUT)"

real_ok=1
for tool in pnpm python3; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    real_ok=0
    if [ "${ALLOW_SKIP_REAL:-}" = 1 ]; then
      echo "SKIPPED: $tool is not installed, so the real scaffold builds did NOT happen and the gate was NOT proven on a real build (ALLOW_SKIP_REAL=1)."
    else
      FAIL=$((FAIL + 1))
      echo "FAIL: $tool is not installed, so the real scaffold builds cannot happen. Install it, or set ALLOW_SKIP_REAL=1 to skip them on purpose."
    fi
  fi
done

# stub_ui <dir>: the template leaves shadcn components to `shadcn add`; write minimal stand-ins for the ones the source imports.
stub_ui() {
  python3 -I - "$1" << 'PYEOF'
import glob, os, re, sys
root = sys.argv[1]
names = {}
for f in glob.glob(os.path.join(root, "src", "**", "*.ts*"), recursive=True):
    text = open(f, encoding="utf-8").read()
    for m in re.finditer(r"import\s+(?:type\s+)?\{([^}]*)\}\s+from\s+'@/components/ui/([a-z-]+)'", text):
        for n in m.group(1).split(","):
            n = n.replace("type ", "").split(" as ")[0].strip()
            if n:
                names.setdefault(m.group(2), set()).add(n)
out = os.path.join(root, "src", "components", "ui")
os.makedirs(out, exist_ok=True)
for mod, ns in names.items():
    body = "/* eslint-disable */\nconst C = (p: Record<string, any>) => <div {...(p as object)} />;\n"
    for n in sorted(ns):
        body += "export const %s = C;\n" % n
    open(os.path.join(out, mod + ".tsx"), "w", encoding="utf-8").write(body)
PYEOF
}

# real_build <stack> <name>: scaffold, install and build one stack; sets D, returns the build status.
real_build() {
  D="$T/$2"
  mkdir -p "$D"
  TC_STACK=$1 TC_PART=stack bash "$SH/tc-copy.sh" "$D" > /dev/null || return 1
  mkdir -p "$D/.claude"
  printf '{ "stack": "%s" }\n' "$1" > "$D/.claude/harness.json"
  cp "$BUDGET" "$D/.claude/bundle-budget.txt"
  cd "$D" || return 1
  # shellcheck disable=SC2119 # no arguments on purpose
  pnpm_install_retry > "$T/$2-install.log" 2>&1 || return 1
  cd "$OLDPWD" || return 1
  stub_ui "$D" || return 1
  (cd "$D" && env NEXT_TELEMETRY_DISABLED=1 pnpm build > "$T/$2-build.log" 2>&1)
}

if [ "$real_ok" -eq 1 ]; then
  for pair in nextjs:real-next vite-react:real-vite; do
    stack=${pair%%:*}
    name=${pair##*:}
    real_build "$stack" "$name"
    check 0 $? "$stack scaffold installs and builds: $(tail -n 4 "$T/$name-build.log" 2> /dev/null | tr '\n' ' ')"
    run "$D"
    check 0 "$EC" "real $stack build is within the seeded budget ($OUT)"
    echo "real run $stack: $OUT"
    printf 'max_gzip_kb 20\n' > "$D/tight.txt"
    run "$D" BUNDLE_BUDGET_FILE=tight.txt
    check 1 "$EC" "real $stack build fails a 20 KB budget"
    has "check-bundle-size: biggest files:" "$OUT" "real failure lists the biggest files"
    echo "real run $stack over a 20 KB budget:"
    printf '%s\n' "$OUT"
    rm -rf "$D/.next" "$D/dist"
    run "$D"
    check 2 "$EC" "real $stack project without a build cannot be measured"
    has "Build first" "$OUT" "real failure says to build first"
  done
fi

echo "seeded-bundle-size.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
