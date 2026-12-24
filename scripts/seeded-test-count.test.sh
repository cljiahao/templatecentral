#!/usr/bin/env bash
# scripts/seeded-test-count.test.sh — the seeded check-test-count gate: it fails when fewer tests run than the baseline and fails closed when it cannot count.
# Report probes use fixture reports. Real probes install vitest and pytest from the public registry (no key), change a real suite and run the real runner.
# A missing tool for the real run fails the test; ALLOW_SKIP_REAL=1 skips it with a SKIPPED: line.
# SEEDED_TC_FIXTURE_ONLY=1 runs only the fixture-report probes (no install, no real runner).
# Usage: bash scripts/seeded-test-count.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/pnpm-install-retry.sh
source "$REPO_ROOT/scripts/pnpm-install-retry.sh" || { echo "seeded-test-count.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }
SH="$REPO_ROOT/skills/scaffold"
GATE="$SH/shared/template/scripts/check-test-count.sh"
PYDIRS="$SH/shared/template-py/scripts/py-test-dirs.sh"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-test-count.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check >/dev/null || { echo "seeded-test-count.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-tc.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
BASH_BIN=$(command -v bash)

# run <dir> [gate args]: sets OUT and EC from running the gate inside a fixture project.
run() {
  local d=$1
  shift
  OUT=$(cd "$d" && "$BASH_BIN" "$GATE" "$@" 2>&1)
  EC=$?
}
# project <name> <stack> <baseline-file-content>: a project with harness.json and a baseline; sets D.
project() {
  D="$T/$1"
  mkdir -p "$D/.claude" "$D/scripts"
  printf '{\n  "stack": "%s"\n}\n' "$2" > "$D/.claude/harness.json"
  printf '%s' "$3" > "$D/.claude/test-count.txt"
  cp "$PYDIRS" "$D/scripts/"
}
base() { grep '^min_tests' "$D/.claude/test-count.txt"; }
# vitest_report <file> <passed> <failed> <skipped> <todo>
vitest_report() {
  node -e '
    const [file, p, f, s, t] = process.argv.slice(1);
    const rows = [];
    for (const [st, n] of [["passed", p], ["failed", f], ["skipped", s], ["todo", t], ["pending", s]]) for (let i = 0; i < Number(n); i++) rows.push({ status: st });
    require("node:fs").writeFileSync(file, JSON.stringify({ testResults: [{ assertionResults: rows }] }));
  ' "$@"
}

# ---- baseline and report probes (fixture reports) ----
project ok nextjs $'# note\nmin_tests 5\n'
vitest_report "$T/r5.json" 5 0 0 0
run "$D" --report "$T/r5.json"
check 0 "$EC" "control: count equal to the baseline passes ($OUT)"

project failing nextjs $'min_tests 5\n'
vitest_report "$T/r5f.json" 3 2 0 0
run "$D" --report "$T/r5f.json"
check 0 "$EC" "failed tests still count (the test step owns pass or fail): $OUT"

project below nextjs $'min_tests 6\n'
run "$D" --report "$T/r5.json"
check 1 "$EC" "one test fewer than the baseline fails"
has "5 tests ran, baseline 6" "$OUT" "message prints both numbers"
check "min_tests 6" "$(base)" "a failing run leaves the baseline alone"

project skipped nextjs $'min_tests 5\n'
vitest_report "$T/r-skip.json" 4 0 1 0
run "$D" --report "$T/r-skip.json"
check 1 "$EC" "a skipped test is not counted"
vitest_report "$T/r-todo.json" 4 0 0 1
run "$D" --report "$T/r-todo.json"
check 1 "$EC" "a todo test is not counted"

project up nextjs $'# note\nmin_tests 3 # first\n'
run "$D" --report "$T/r5.json"
check 0 "$EC" "a higher count passes"
check "min_tests 5" "$(base)" "a local run raises the baseline"
has "3 -> 5" "$OUT" "message prints old and new numbers"
check "# note" "$(head -n 1 "$D/.claude/test-count.txt")" "raising keeps the comment lines"

project upci nextjs $'min_tests 3\n'
run "$D" --no-write --report "$T/r5.json"
check 0 "$EC" "a higher count passes under --no-write"
check "min_tests 3" "$(base)" "--no-write never edits the baseline"

project lowered nextjs $'min_tests 4\n'
run "$D" --report "$T/r5.json"
check 0 "$EC" "baseline lowered in the commit that removes a test passes"

project empty nextjs $'min_tests 5\n'
: > "$T/empty.json"
run "$D" --report "$T/empty.json"
check 2 "$EC" "an empty report fails closed"
run "$D" --report "$T/missing.json"
check 2 "$EC" "a missing report fails closed"
printf '{"testResults": "x"}' > "$T/bad.json"
run "$D" --report "$T/bad.json"
check 2 "$EC" "a report with no results array fails closed"
printf 'not json' > "$T/bad2.json"
run "$D" --report "$T/bad2.json"
check 2 "$EC" "an unparseable report fails closed"
vitest_report "$T/r0.json" 0 0 3 2
run "$D" --report "$T/r0.json"
check 2 "$EC" "a run of zero counted tests fails closed"

for bad in '' $'min_tests\n' $'min_tests abc\n' $'min_tests 0\n' $'min_tests 05\n' $'min_tests -3\n' $'min_tests 5\nmin_tests 6\n' $'min_tests 5\nmax 7\n' $'min_tests 5\r\n' $'min_tests 12345678\n'; do
  project bad nextjs "$bad"
  run "$D" --report "$T/r5.json"
  check 2 "$EC" "malformed baseline $(printf %q "$bad") fails closed"
done
project nobase nextjs ''
rm -f "$D/.claude/test-count.txt"
run "$D" --report "$T/r5.json"
check 2 "$EC" "missing baseline fails closed"
project nostack nextjs $'min_tests 5\n'
printf '{}\n' > "$D/.claude/harness.json"
run "$D" --report "$T/r5.json"
check 2 "$EC" "a harness.json with no stack fails closed"
rm "$D/.claude/harness.json"
run "$D" --report "$T/r5.json"
check 2 "$EC" "no harness.json fails closed"
project args nextjs $'min_tests 5\n'
run "$D" --bogus
check 2 "$EC" "an unknown option fails closed"

# legit routes, fixture reports with named tests in named files
# named_report <file> <test-spec>...: each spec is "path::title" and counts as a passed test.
named_report() {
  node -e '
    const [file, ...specs] = process.argv.slice(1);
    const byFile = {};
    for (const s of specs) { const [p, t] = s.split("::"); (byFile[p] ||= []).push({ title: t, status: "passed" }); }
    const testResults = Object.entries(byFile).map(([name, assertionResults]) => ({ name, assertionResults }));
    require("node:fs").writeFileSync(file, JSON.stringify({ testResults }));
  ' "$@"
}
project legit nextjs $'min_tests 3\n'
named_report "$T/l-base.json" "src/a.test.ts::one" "src/a.test.ts::two" "src/b.test.ts::three"
run "$D" --no-write --report "$T/l-base.json"
check 0 "$EC" "control: three named tests pass a baseline of 3"
named_report "$T/l-retitle.json" "src/a.test.ts::first" "src/a.test.ts::two" "src/b.test.ts::three"
run "$D" --no-write --report "$T/l-retitle.json"
check 0 "$EC" "a test renamed by title keeps the count and passes"
named_report "$T/l-split.json" "src/a.test.ts::one" "src/a.test.ts::two" "src/b.test.ts::three-a" "src/b.test.ts::three-b"
run "$D" --report "$T/l-split.json"
check 0 "$EC" "one test split into two passes"
check "min_tests 4" "$(base)" "the split raises the baseline"
project legit2 nextjs $'min_tests 3\n'
named_report "$T/l-move.json" "src/a.test.ts::one" "src/a.test.ts::two" "src/sub/b.test.ts::three"
run "$D" --no-write --report "$T/l-move.json"
check 0 "$EC" "a test file moved inside a collected folder keeps the count and passes"

project nested nextjs $'min_tests 5\n'
printf '{\n  "files": {\n    "stack": "fastapi"\n  },\n  "stack": "nextjs"\n}\n' > "$D/.claude/harness.json"
run "$D" --report "$T/r5.json"
check 0 "$EC" "only the top-level stack key counts, a nested one is ignored ($OUT)"

# pytest folders: py-test-dirs.sh prints "test/ tests/" on one line when both exist; each must reach pytest as its own argument.
project twodirs fastapi $'min_tests 2\n'
mkdir -p "$D/test" "$D/tests" "$D/shim"
printf 'def test_a():\n    assert True\n' > "$D/test/test_a.py"
printf 'def test_b():\n    assert True\n' > "$D/tests/test_b.py"
cat > "$D/shim/python" <<'SHIM'
#!/usr/bin/env bash
# stands in for python -m pytest: records its arguments, writes a junit report with one case per folder argument
[ "${1:-}" = -m ] || exec python3 "$@"
args=("$@")
: > "$PWD/shim/args.txt"
xml=""
for a in "${args[@]}"; do
  printf '%s\n' "$a" >> "$PWD/shim/args.txt"
  case "$a" in --junitxml=*) xml=${a#--junitxml=} ;; esac
done
for a in "${args[@]}"; do
  case "$a" in -* | pytest | no:cacheprovider) ;; *) [ -d "$a" ] || exit 4 ;; esac
done
n=0
for a in "${args[@]}"; do [ -d "$a" ] && n=$((n + 1)); done
{ printf '<testsuites><testsuite>'; for i in $(seq 1 "$n"); do printf '<testcase name="t%s"/>' "$i"; done; printf '</testsuite></testsuites>'; } > "$xml"
SHIM
chmod +x "$D/shim/python"
OUT=$(cd "$D" && PATH="$D/shim:$PATH" "$BASH_BIN" "$GATE" --no-write 2>&1)
EC=$?
check 0 "$EC" "a project with test/ and tests/ passes each folder to pytest as its own argument ($OUT)"
has "tests/" "$(cat "$D/shim/args.txt")" "pytest got the tests/ folder as an argument"

# python resolution: a pyenv shim named python that fails ("pyenv: python: command not found") must not stop the gate when a working python3 exists, and with none working the gate says what to do.
project pyshim fastapi $'min_tests 2\n'
mkdir -p "$D/shim" "$D/test"
printf 'def test_a():\n    assert True\n' > "$D/test/test_a.py"
printf '<testsuites><testsuite><testcase name="t1"/><testcase name="t2"/></testsuite></testsuites>' > "$D/report.xml"
printf '#!/usr/bin/env bash\necho "pyenv: python: command not found" >&2\nexit 127\n' > "$D/shim/python"
chmod +x "$D/shim/python"
OUT=$(cd "$D" && env -u VIRTUAL_ENV PATH="$D/shim:$PATH" "$BASH_BIN" "$GATE" --no-write --report report.xml 2>&1)
EC=$?
check 0 "$EC" "a failing python shim falls back to python3 and passes ($OUT)"
cp "$D/shim/python" "$D/shim/python3"
OUT=$(cd "$D" && env -u VIRTUAL_ENV PATH="$D/shim:$PATH" "$BASH_BIN" "$GATE" --no-write --report report.xml 2>&1)
EC=$?
check 2 "$EC" "no working python exits 2 ($OUT)"
has "no working python" "$OUT" "no working python: the message says so"
has "uv venv" "$OUT" "no working python: the message says how to create the environment"
rm -f "$D/shim/python" "$D/shim/python3"

# ---- no tests yet (an adopted project with no tests): skip only when nothing had tests before ----
# Allow-list for the skip: ts_no_tests now, a baseline of 1 or none, and no test at HEAD, at the merge base, or (on the base branch itself) at HEAD^1.
unset GITHUB_ACTIONS GITHUB_BASE_REF SYSTEM_PULLREQUEST_TARGETBRANCH SYSTEM_PULLREQUEST_TARGETBRANCHNAME TF_BUILD CI
g() { git -C "$D" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false "$@"; }
save() { g add -A && g commit -qm "$1" --allow-empty; }
publish() { g update-ref refs/remotes/origin/main HEAD; } # HEAD is what origin/main holds
NO_TESTS='{"name":"x","private":true,"scripts":{}}'
WITH_RUNNER='{"name":"x","private":true,"scripts":{"test:ci":"vitest run"},"devDependencies":{"vitest":"1"}}'
# repo <name> <baseline min_tests or -> <package.json>: a committed project; sets D.
repo() {
  project "$1" nextjs ''
  if [[ "$2" == - ]]; then rm "$D/.claude/test-count.txt"; else printf 'min_tests %s\n' "$2" > "$D/.claude/test-count.txt"; fi
  cp "$SH/shared/template/scripts/lib.sh" "$D/scripts/"
  printf '%s\n' "$3" > "$D/package.json"
  git -C "$D" init -q && save one
}
# had_tests <name> <baseline>: origin/main holds a runner, test:ci and a test file; the branch then removes all three.
had_tests() {
  repo "$1" "$2" "$WITH_RUNNER"
  printf 'test("a", () => {});\n' > "$D/a.test.ts"
  save tests && publish && g checkout -qb feature
  printf '%s\n' "$NO_TESTS" > "$D/package.json"
  rm "$D/a.test.ts"
}
gate() { run "$D" --no-write; }

for b in 1 -; do
  repo "never-$b" "$b" "$NO_TESTS"; publish
  gate
  check 0 "$EC" "never had tests, baseline $b: skips ($OUT)"
  has "NOTE no tests yet" "$OUT" "never had tests, baseline $b: the skip says why"
done
repo firstpush 1 "$NO_TESTS"
gate
check 0 "$EC" "a first push (no remote ref) with no tests skips ($OUT)"
project unborn nextjs $'min_tests 1\n'
cp "$SH/shared/template/scripts/lib.sh" "$D/scripts/"; printf '%s\n' "$NO_TESTS" > "$D/package.json"; git -C "$D" init -q
gate
check 0 "$EC" "a repository with no commit yet and no tests skips ($OUT)"

for b in 5 2; do
  repo "rec-$b" "$b" "$NO_TESTS"; publish
  gate
  check 1 "$EC" "a recorded baseline of $b fails when there is no test ($OUT)"
  has "baseline $b" "$OUT" "the failure names the baseline $b"
done

for b in 1 -; do
  had_tests "gone-$b" "$b"
  gate
  check 1 "$EC" "tests, runner and test:ci removed, uncommitted, baseline $b: fails ($OUT)"
  has "had tests" "$OUT" "the failure says the tests were there before (baseline $b)"
  save removed
  gate
  check 1 "$EC" "the same removal committed on a branch, baseline $b: fails ($OUT)"
  has "had tests" "$OUT" "committed removal, baseline $b: says why"
  g commit -qm later --allow-empty
  gate
  check 1 "$EC" "a later commit does not hide the removal, baseline $b: fails ($OUT)"
  has "had tests" "$OUT" "later commit, baseline $b: says why"
done
publish
gate
check 0 "$EC" "documented limit: two commits after the removal reached the base, there is nothing left to compare ($OUT)"
had_tests onbase 1; save removed; publish
gate
check 1 "$EC" "the removal is the tip of the base branch: HEAD^1 had tests ($OUT)"
has "had tests" "$OUT" "base tip removal: says why"
for what in runner script file; do
  case "$what" in
    runner) repo "base-$what" 1 '{"devDependencies":{"jest":"1"}}' ;;
    script) repo "base-$what" 1 '{"scripts":{"test:ci":"x"}}' ;;
    file) repo "base-$what" 1 "$NO_TESTS"; mkdir "$D/src"; : > "$D/src/é.spec.tsx"; save spec ;;
  esac
  publish; g checkout -qb feature
  printf '%s\n' "$NO_TESTS" > "$D/package.json"; rm -rf "$D/src"; save removed
  gate
  check 1 "$EC" "the base had only a test $what: its removal fails ($OUT)"
  has "had tests" "$OUT" "base-only test $what: says why"
done
had_tests target 1; save removed; g update-ref refs/remotes/origin/release "$(g rev-parse HEAD~1)"; publish
g commit -qm later --allow-empty; publish
OUT=$(cd "$D" && GITHUB_BASE_REF=release "$BASH_BIN" "$GATE" --no-write 2>&1); EC=$?
check 1 "$EC" "a pull request is compared with its target branch ($OUT)"
has "had tests" "$OUT" "other target branch: says why"
OUT=$(cd "$D" && GITHUB_BASE_REF=nope "$BASH_BIN" "$GATE" --no-write 2>&1); EC=$?
check 2 "$EC" "a target branch that is not fetched fails closed ($OUT)"
has "origin/nope is not here" "$OUT" "unfetched target: names the branch"

repo nobase-ci 1 "$NO_TESTS"
OUT=$(cd "$D" && CI=true "$BASH_BIN" "$GATE" --no-write 2>&1); EC=$?
check 2 "$EC" "in CI with no base ref the gate cannot tell, so it fails closed ($OUT)"
has "fetch" "$OUT" "the no-base failure says to fetch history"
project nogit nextjs $'min_tests 1\n'
cp "$SH/shared/template/scripts/lib.sh" "$D/scripts/"; printf '%s\n' "$NO_TESTS" > "$D/package.json"
OUT=$(cd "$D" && GIT_CEILING_DIRECTORIES="$T" "$BASH_BIN" "$GATE" --no-write 2>&1); EC=$?
check 2 "$EC" "outside a git repository the gate cannot tell, so it fails closed ($OUT)"
has "not a git repository" "$OUT" "no git: says why"
for bad in $'min_tests 0\n' $'junk\n'; do
  repo "badbase" 1 "$NO_TESTS"; printf '%s' "$bad" > "$D/.claude/test-count.txt"; publish
  gate
  check 2 "$EC" "a malformed baseline fails closed with no tests too ($(printf %q "$bad"))"
  has "min_tests" "$OUT" "malformed baseline: the message names min_tests ($(printf %q "$bad"))"
  rm -rf "$D"
done
repo sub 1 "$NO_TESTS"
mv "$D" "$T/subrepo-app"; D="$T/subrepo"; mkdir "$D"; mv "$T/subrepo-app" "$D/app"
git -C "$D" init -q; rm -rf "$D/app/.git"; printf '%s\n' "$WITH_RUNNER" > "$D/app/package.json"; save tests; publish; g checkout -qb feature
printf '%s\n' "$NO_TESTS" > "$D/app/package.json"; save removed
run "$D/app" --no-write
check 1 "$EC" "a project in a subfolder is compared with its own files ($OUT)"
has "had tests" "$OUT" "subfolder: says why"

# a depth-1 checkout of the base branch has no HEAD^1 to read: it must not pass as "never had tests"
repo deep 1 "$WITH_RUNNER"
printf 'test("a", () => {});\n' > "$D/a.test.ts"
save tests
printf '%s\n' "$NO_TESTS" > "$D/package.json"; rm "$D/a.test.ts"; save removed
git clone -q --depth 1 "file://$D" "$T/shallow"
run "$T/shallow" --no-write
check 2 "$EC" "a shallow checkout with no parent commit fails closed ($OUT)"
has "shallow" "$OUT" "shallow checkout: says why"

repo back 1 "$NO_TESTS"; publish
printf 'test("a", () => {});\n' > "$D/a.test.ts"
gate
check 2 "$EC" "a test file exists: the gate runs again (no report, fails closed)"

# ---- real runners ----
real_ok=1
[ "${SEEDED_TC_FIXTURE_ONLY:-}" != 1 ] || real_ok=0
for tool in pnpm node python3; do
  if [ "${SEEDED_TC_FIXTURE_ONLY:-}" != 1 ] && ! command -v "$tool" >/dev/null 2>&1; then
    real_ok=0
    if [ "${ALLOW_SKIP_REAL:-}" = 1 ]; then echo "SKIPPED: real runs need $tool"; else FAIL=$((FAIL + 1)); echo "FAIL: real runs need $tool (set ALLOW_SKIP_REAL=1 to skip)"; fi
  fi
done

# probe <name> <stack> <expected exit> <mutation command run in the project> <description>
probe() {
  rm -rf "$T/work-$1"
  cp -R "$T/base-$2" "$T/work-$1"
  [ ! -d "$T/base-$2/node_modules" ] || ln -s "$T/base-$2/node_modules" "$T/work-$1/node_modules"
  (cd "$T/work-$1" && eval "$4") > /dev/null 2>&1
  D="$T/work-$1"
  PATH="$VENV/bin:$PATH" run "$D"
  check "$3" "$EC" "$5 ($OUT)"
}

if [ "$real_ok" -eq 1 ]; then
  mkdir -p "$T/base-ts/src" "$T/base-ts/.claude"
  printf '{\n  "name": "tc-fixture",\n  "private": true,\n  "devDependencies": { "vitest": "^5.1.0" }\n}\n' > "$T/base-ts/package.json"
  printf 'allowBuilds: {}\n' > "$T/base-ts/pnpm-workspace.yaml"
  printf '{\n  "stack": "vite-react"\n}\n' > "$T/base-ts/.claude/harness.json"
  for n in a b; do
    printf 'import { it, expect } from "vitest";\nit("one", () => { expect(1).toBe(1); });\nit("two", () => { expect(2).toBe(2); });\n' > "$T/base-ts/src/$n.test.ts"
  done
  printf 'min_tests 4\n' > "$T/base-ts/.claude/test-count.txt"
  (cd "$T/base-ts" && pnpm_install_retry --ignore-scripts > "$T/ts-install.log" 2>&1)
  check 0 $? "vitest fixture installs: $(tail -n 2 "$T/ts-install.log" | tr '\n' ' ')"
  VENV=$T/venv
  python3 -m venv "$VENV" > "$T/venv.log" 2>&1 && "$VENV/bin/pip" install -q pytest > "$T/pip.log" 2>&1
  check 0 $? "pytest fixture installs: $(tail -n 2 "$T/pip.log" | tr '\n' ' ')"
  mkdir -p "$T/base-py/test" "$T/base-py/.claude" "$T/base-py/scripts"
  printf '{\n  "stack": "fastapi"\n}\n' > "$T/base-py/.claude/harness.json"
  for n in a b; do
    printf 'def test_one():\n    assert 1 == 1\n\n\ndef test_two():\n    assert 2 == 2\n' > "$T/base-py/test/test_$n.py"
  done
  printf 'min_tests 4\n' > "$T/base-py/.claude/test-count.txt"
  cp "$PYDIRS" "$T/base-py/scripts/"

  probe ts-same ts 0 ':' "real vitest: unchanged suite passes"
  probe ts-add ts 0 'printf "it(\"three\", () => {});\n" >> src/a.test.ts' "real vitest: one added test passes"
  has "4 -> 5" "$OUT" "real vitest: the gate reports the raise from 4 to 5"
  check "min_tests 5" "$(base)" "real vitest: the added test raises the baseline"
  probe ts-delfile ts 1 'rm src/b.test.ts' "real vitest: a deleted test file fails"
  probe ts-delcase ts 1 'printf "import { it } from \"vitest\";\nit(\"one\", () => {});\n" > src/b.test.ts' "real vitest: a deleted test case fails"
  probe ts-skip ts 1 'sed -i.bak "s/^it(\"two\"/it.skip(\"two\"/" src/b.test.ts' "real vitest: it.skip fails"
  probe ts-xit ts 1 'sed -i.bak "s/^it(\"two\"/xit(\"two\"/; s/import { it,/import { it, xit,/" src/b.test.ts' "real vitest: xit fails"
  probe ts-todo ts 1 'sed -i.bak "s/^it(\"two\".*/it.todo(\"two\");/" src/b.test.ts' "real vitest: it.todo fails"
  probe ts-rename ts 1 'mv src/b.test.ts src/b.ts' "real vitest: foo.test.ts renamed to foo.ts, which the runner no longer collects, fails"
  probe ts-retitle ts 0 'sed -i.bak "s/^it(\"two\"/it(\"second\"/" src/b.test.ts' "real vitest: a test renamed by title passes"
  probe ts-split ts 0 'printf "import { it, expect } from \"vitest\";\nit(\"one\", () => { expect(1).toBe(1); });\nit(\"two-a\", () => { expect(2).toBe(2); });\nit(\"two-b\", () => { expect(2).toBe(2); });\n" > src/b.test.ts' "real vitest: one test split into two passes"
  check "min_tests 5" "$(base)" "real vitest: the split raises the baseline"
  probe ts-move ts 0 'mkdir src/sub && mv src/b.test.ts src/sub/b.test.ts' "real vitest: a test file moved inside a collected folder passes"
  probe ts-lowered ts 0 'rm src/b.test.ts; printf "min_tests 2\n" > .claude/test-count.txt' "real vitest: baseline lowered in the same change as the removal passes"

  probe py-same py 0 ':' "real pytest: unchanged suite passes"
  probe py-add py 0 'printf "\n\ndef test_three():\n    assert True\n" >> test/test_a.py' "real pytest: one added test passes"
  probe py-delfile py 1 'rm test/test_b.py' "real pytest: a deleted test file fails"
  probe py-delcase py 1 'printf "def test_one():\n    assert 1 == 1\n" > test/test_b.py' "real pytest: a deleted test case fails"
  probe py-mark py 1 'printf "import pytest\n\n\n@pytest.mark.skip\ndef test_one():\n    assert 1 == 1\n\n\ndef test_two():\n    assert 2 == 2\n" > test/test_b.py' "real pytest: @pytest.mark.skip fails"
  probe py-call py 1 'printf "import pytest\n\n\ndef test_one():\n    pytest.skip(\"x\")\n\n\ndef test_two():\n    assert 2 == 2\n" > test/test_b.py' "real pytest: pytest.skip() fails"
  probe py-xfail py 1 'printf "import pytest\n\n\n@pytest.mark.xfail\ndef test_one():\n    assert False\n\n\ndef test_two():\n    assert 2 == 2\n" > test/test_b.py' "real pytest: xfail fails"
  probe py-rename py 1 'sed -i.bak "s/def test_one/def check_one/" test/test_b.py' "real pytest: a function no longer named test_* is no longer collected, a removal, and fails"
  probe py-twodirs py 0 'mkdir tests && cp test/test_a.py tests/test_c.py && printf "min_tests 6\n" > .claude/test-count.txt' "real pytest: a project with test/ and tests/ counts both folders"
  probe py-retitle py 0 'sed -i.bak "s/def test_one/def test_uno/" test/test_b.py' "real pytest: a test renamed and still named test_* passes"
  probe py-move py 0 'mkdir test/sub && mv test/test_b.py test/sub/test_b.py' "real pytest: a test file moved inside a collected folder passes"
  probe py-lowered py 0 'rm test/test_b.py; printf "min_tests 2\n" > .claude/test-count.txt' "real pytest: baseline lowered in the same change as the removal passes"
fi

# An edited, older lib.sh has no base_key: with a base key set the gate stops before it picks a base, with none it runs as before.
project oldlib nextjs $'min_tests 1\n'
printf '{"scripts":{}}\n' > "$D/package.json"
cp "$SH/shared/template/scripts/lib.sh" "$D/scripts/"
echo 'unset -f base_key' >> "$D/scripts/lib.sh"
(cd "$D" && git init -q -b main . && git add -A && git -c user.name=t -c user.email=t@example.com -c core.hooksPath=/dev/null commit -q -m base && git update-ref refs/remotes/origin/main HEAD)
OUT=$(cd "$D" && env -u GITHUB_BASE_REF -u SYSTEM_PULLREQUEST_TARGETBRANCH -u SYSTEM_PULLREQUEST_TARGETBRANCHNAME "$BASH_BIN" "$GATE" 2>&1); EC=$?
check 0 "$EC" "old lib.sh with no key: a project with no tests passes as before ($OUT)"
git -C "$D" config protostar.base origin/main
OUT=$(cd "$D" && env -u GITHUB_BASE_REF -u SYSTEM_PULLREQUEST_TARGETBRANCH -u SYSTEM_PULLREQUEST_TARGETBRANCHNAME "$BASH_BIN" "$GATE" 2>&1); EC=$?
check 2 "$EC" "old lib.sh with protostar.base set stops ($OUT)"
has "has no base_key" "$OUT" "old lib.sh: the message names the cause"

echo "seeded-test-count.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
