#!/usr/bin/env bash
# scripts/seeded-gates.test.sh — behaviour tests for the seeded check-workarounds.sh, scan-secrets.sh and the ci-gates.sh diffcover, comments and deps gates.
# Each gate gets a clean control case and a failing case whose message text is asserted.
# Usage: bash scripts/seeded-gates.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared/template"

PASS=0
FAIL=0
SKIPPED=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
check() { if [[ "$1" == "$2" ]]; then ok; else bad "$3: expected [$1], got [$2]"; fi; }
has() { if [[ "$2" == *"$1"* ]]; then ok; else bad "$3: [$1] not in [$2]"; fi; }
hasnt() { if [[ "$2" != *"$1"* ]]; then ok; else bad "$3: [$1] found in output"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/sg.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

clean() { env -u CI -u GITHUB_ACTIONS -u GITHUB_EVENT_PATH -u TF_BUILD -u BUILD_BUILDID -u TC_LOCAL_RUN "$@"; }
g() { git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# A stub diff-cover on PATH: it prints the fixture's fake-dc.txt (default: full coverage) and exits with fake-dc.rc, so each case states what diff-cover says.
mkdir -p "$T/dc-stub"
cat > "$T/dc-stub/diff-cover" << 'EOS'
#!/bin/bash
if [ "${1:-}" = --version ]; then echo "diff-cover ${FAKE_DC_VERSION:-11.0.3}"; exit 0; fi
[ -z "${FAKE_DC_LOG:-}" ] || echo "diff-cover $*" >> "$FAKE_DC_LOG"
if [ -f fake-dc.txt ]; then cat fake-dc.txt; else echo "Coverage: 100%"; fi
if [ -f fake-dc.rc ]; then exit "$(cat fake-dc.rc)"; fi
EOS
chmod +x "$T/dc-stub/diff-cover"
export PATH="$T/dc-stub:$PATH"
# cov_report: the report a test run leaves (coverage.xml for a Python repo), newer than every source file, unless the case made its own.
cov_report() { # an empty report, unless the test wrote its own
  local f=coverage/cobertura-coverage.xml
  [ ! -f "$R/pyproject.toml" ] || f=coverage.xml
  [ -f "$R/$f" ] || { mkdir -p "$R/coverage"; echo '<coverage/>' > "$R/$f"; touch -t 203001010000 "$R/$f"; }
}
# listed_report: a report that lists every code file of the repo with line 1 run.
listed_report() {
  local f=coverage/cobertura-coverage.xml p
  [ ! -f "$R/pyproject.toml" ] || f=coverage.xml
  mkdir -p "$R/coverage"
  {
    printf '<coverage><packages><package><classes>'
    (cd "$R" && git ls-files) | grep -E '[.](py|ts|tsx|js|jsx)$' | while IFS= read -r p; do printf '<class filename="%s"><lines><line number="1" hits="1"/></lines></class>' "$p"; done
    printf '</classes></package></packages></coverage>\n'
  } > "$R/$f"
  touch -t 203001010000 "$R/$f"
}

# newrepo <name>: a repo on main holding the seeded scripts and one source file with its test.
newrepo() {
  R="$T/$1"
  mkdir -p "$R/scripts" "$R/.claude" "$R/src" "$R/test"
  git -C "$R" init -q -b main
  cp "$SH/scripts/check-workarounds.sh" "$SH/scripts/scan-secrets.sh" "$R/scripts/"
  cp "$SH/scripts/lib.sh" "$R/scripts/"
  cp "$SH/scripts/gate-baselined.sh" "$SH/scripts/gate-baseline.sh" "$R/scripts/"
  cp "$SH/.claude/ci-gates.sh" "$SH/.claude/gates.txt" "$R/.claude/"
  printf 'export const add = (a: number, b: number): number => a + b;\n' > "$R/src/add.ts"
  printf 'import { add } from "../src/add";\nit("adds", () => add(1, 2));\n' > "$R/test/add.test.ts"
  printf 'def add(a, b):\n    return a + b\n' > "$R/src/calc.py"
  printf 'from src.calc import add\n\n\ndef test_add():\n    assert add(1, 2) == 3\n' > "$R/test/test_calc.py"
  g add -A
  g commit -q -m base
  g checkout -q -b work
}

# runwa <repo>: run the workaround detector against origin/main (a remote-tracking ref set at local main), output in $OUT, status in $RC.
runwa() {
  g update-ref refs/remotes/origin/main main
  OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh origin/main 2>&1)
  RC=$?
}

# ---- markers: each is added on its own line of a new file; the message names file, line and marker.
check_marker() { # check_marker <file> <content> <label>
  newrepo "m$((++N))"
  printf '%s\n' "$2" > "$R/$1"
  g add -A
  g commit -q -m work
  runwa
  check 1 "$RC" "marker $3 is flagged"
  has "$1:1: $3" "$OUT" "marker $3 names file, line and marker"
  has "Fix the cause." "$OUT" "marker $3 message says how to fix"
}
N=0
check_marker src/a.py 'x = 1  # noqa: E501' '# noqa'
check_marker src/a.py 'x = 1  # type: ignore[assignment]' '# type: ignore'
check_marker src/a.py 'if x:  # pragma: no cover' '# pragma: no cover'
check_marker src/a.py '@pytest.mark.skip(reason="later")' '@pytest.mark.skip / skipif / xfail'
check_marker src/a.ts '// eslint-disable-next-line no-console' 'eslint-disable'
check_marker src/a.ts '/* eslint-disable */' 'eslint-disable'
check_marker src/a.ts '// @ts-ignore' '@ts-ignore'
check_marker src/a.ts '// @ts-expect-error legacy' '@ts-expect-error'
check_marker src/a.ts '/* istanbul ignore next */' 'istanbul ignore'
check_marker src/a.ts '/* v8 ignore next */' 'v8 ignore'
check_marker test/a.test.ts 'it.skip("later", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'it.only("only", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'xit("later", () => {});' 'xit( / xdescribe( / xtest( / fit( / fdescribe('
check_marker src/a.ts 'const v = JSON.parse(s) as any;' 'as any'
check_marker src/a.py 'x = 1  # NOQA' '# noqa'
check_marker src/a.py 'x = 1  # Noqa: E501' '# noqa'
check_marker src/a.py 'x = 1  #noqa' '# noqa'
check_marker src/a.py 'if x:  # pragma:no cover' '# pragma: no cover'
check_marker src/a.py 'if x:  # pragma:  no cover' '# pragma: no cover'
check_marker src/a.py 'if x:  # PRAGMA: NO COVER' '# pragma: no cover'
check_marker src/a.py 'import os  # pylint: disable=unused-import' '# pylint: disable'
check_marker src/a.py 'x = 1  # nosec' '# nosec'
check_marker src/a.py 'pytest.skip("later")' 'pytest.skip( / pytest.xfail('
check_marker src/a.py '@pytest.mark.xfail(reason="later")' '@pytest.mark.skip / skipif / xfail'
check_marker src/a.py '@pytest.mark.skipif(True, reason="later")' '@pytest.mark.skip / skipif / xfail'
check_marker src/a.pyi 'x: int  # type: ignore' '# type: ignore'
check_marker src/a.pyi 'x: int  # pyright: ignore' '# pyright: ignore'
check_marker src/a.ts 'const v = JSON.parse(s) as  any;' 'as any'
check_marker src/a.ts 'const v = <any>JSON.parse(s);' '<any> cast'
check_marker test/a.test.ts 'it.skipIf(cond)("later", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'it.skip.each([1])("later", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'test.skip.each([1])("later", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'it.todo("later");' '.todo('
check_marker test/a.test.ts 'fit("focused", () => {});' 'xit( / xdescribe( / xtest( / fit( / fdescribe('
check_marker test/a.test.ts 'fdescribe("focused", () => {});' 'xit( / xdescribe( / xtest( / fit( / fdescribe('
check_marker src/a.ts '/* istanbul  ignore next */' 'istanbul ignore'
check_marker src/a.ts '/* v8  ignore next */' 'v8 ignore'
check_marker src/a.ts '/* ISTANBUL IGNORE NEXT */' 'istanbul ignore'
check_marker src/a.mts '// @ts-ignore' '@ts-ignore'
check_marker src/a.cts '// @ts-ignore' '@ts-ignore'

check_marker src/a.py '# ruff: noqa' '# noqa'
check_marker src/a.py '# ruff: noqa: F401' '# noqa'
check_marker src/a.py '# flake8: noqa' '# noqa'
check_marker src/a.py 'pytestmark = pytest.mark.skip' '@pytest.mark.skip / skipif / xfail'
check_marker src/a.py 'cases = [pytest.param(1, marks=pytest.mark.skip)]' '@pytest.mark.skip / skipif / xfail'
check_marker src/a.py '@mark.skip' '@pytest.mark.skip / skipif / xfail'
check_marker src/a.py '@unittest.skip("later")' 'unittest.skip / skipIf / skipUnless / skipTest'
check_marker src/a.py '@unittest.skipIf(True, "later")' 'unittest.skip / skipIf / skipUnless / skipTest'
check_marker src/a.py '@skipUnless(False, "later")' 'unittest.skip / skipIf / skipUnless / skipTest'
check_marker src/a.py 'np = pytest.importorskip("numpy")' 'pytest.importorskip('
check_marker src/a.py 'pytest.skip("later", allow_module_level=True)' 'pytest.skip( / pytest.xfail('
check_marker src/a.py '# mypy: ignore-errors' '# mypy: ignore-errors'
check_marker src/a.py '# pyright: ignore' '# pyright: ignore'
check_marker src/a.py 'x = 1  # type:ignore' '# type: ignore'
check_marker src/a.py 'x = 1  # type: ignore[attr-defined]  # noqa' '# noqa'
check_marker test/a.test.ts 'it.runIf(false)("later", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'test.fails("later", () => {});' '.skip( / .skipIf( / .only('
check_marker test/a.test.ts 'xtest("later", () => {});' 'xit( / xdescribe( / xtest( / fit( / fdescribe('
check_marker test/a.test.ts 'xdescribe("later", () => {});' 'xit( / xdescribe( / xtest( / fit( / fdescribe('
check_marker src/eslint.config.helper.ts '// eslint-disable-next-line no-console' 'eslint-disable'

# ---- clean control: ordinary changes, and the old suppression text, pass.
newrepo clean
printf 'export const sub = (a: number, b: number): number => a - b;\n' > "$R/src/sub.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "clean change passes"
has "no suppression markers added" "$OUT" "clean change prints one success line"

# Similar-looking text that is not a marker passes.
newrepo lookalikes
printf 'const hint = "skip the intro";\nconst gain = benefit(3);\nconst a = x as anything;\nconst b = model.fit(data);\nconst c: Promise<any> = load();\nconst d = Array<any>();\n' > "$R/src/look.ts"
printf 'note = "skip the noqa talk"\nskipped = 1\nunskip_all = 2\n' > "$R/src/look.py"
printf 'from typing import Any\nvalue: Any = 1\n' > "$R/src/look.pyi"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "lookalike text (skip in a string, benefit(, as anything, model.fit(, Promise<any>) is not flagged"
has "no suppression markers added" "$OUT" "lookalike control prints the success line"

# A marker already on main is not this change's problem.
newrepo preexisting
printf '// @ts-ignore\nexport const old = 1;\n' > "$R/src/old.ts"
g add -A
g commit -q -m old
g checkout -q main
g merge -q --ff-only work
g checkout -q -b more
printf 'export const fresh = 2;\n' > "$R/src/fresh.ts"
g add -A
g commit -q -m fresh
runwa
check 0 "$RC" "a marker that is not in this diff is not flagged"

# ---- removed tests
newrepo removed
g rm -q test/add.test.ts
g commit -q -m work
runwa
check 1 "$RC" "deleting a covering test file is flagged"
has "removed test: test/add.test.ts (covers src/add.ts)" "$OUT" "removed test names the test and the source it covers"
has "Restore the test file" "$OUT" "removed test message says how to fix"

newrepo removed-py
g rm -q test/test_calc.py
g commit -q -m work
runwa
check 1 "$RC" "deleting a covering python test is flagged"
has "removed test: test/test_calc.py (covers src/calc.py)" "$OUT" "python removed test names the source"

newrepo removed-both
g rm -q test/add.test.ts src/add.ts
g commit -q -m work
runwa
check 0 "$RC" "deleting a test together with the source it covers passes"

newrepo renamed
g mv test/add.test.ts test/add-more.test.ts
g commit -q -m work
runwa
check 0 "$RC" "renaming a test file is not a removal"

# Ordinary code that only looks like a marker is not flagged: calls on other receivers, strings, and prose in comments.
newrepo lookalikes2
printf "const a = qb.skip(10).take(5);\nconst b = opts.skip.length;\nconst y = fit(model);\nconst z = x.only(1);\n// never cast as any here\n" > "$R/src/look2.ts"
printf "x = 1\nskipped_total = 2\n" > "$R/src/look2.py"
printf 'export const eslintOff = 1;\n// eslint-disable no-console\n' > "$R/eslint.config.mjs"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "other receivers, prose in comments and the root eslint config are not flagged"
has "no suppression markers added" "$OUT" "second lookalike control prints the success line"

# An added line that starts with two plus signs is content, not a file header.
newrepo plusplus
printf 'let i = 0;\n++ i;\n// @ts-ignore\n' > "$R/src/inc.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a marker after an added line that starts with ++ is still flagged"
has "src/inc.ts:3: @ts-ignore" "$OUT" "the marker is reported under its own file"

# A marker on a continuation line of a block comment is read.
newrepo multiline
printf '/*\n * see below\n * eslint-disable no-console\n */\nexport const q = 1;\n' > "$R/src/blk.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a marker on the continuation line of a block comment is flagged"
has "src/blk.ts:3: eslint-disable" "$OUT" "block comment continuation names its line"

# ---- removed tests: renamed away, emptied, or kept with a test call
newrepo emptied
printf 'import { add } from "../src/add";\n' > "$R/test/add.test.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "emptying a test file is flagged"
has "removed test: test/add.test.ts (no test call left in the file)" "$OUT" "emptied test file is named"

newrepo emptied-py
printf 'from src.calc import add\n' > "$R/test/test_calc.py"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "emptying a python test file is flagged"
has "removed test: test/test_calc.py (no test call left in the file)" "$OUT" "emptied python test file is named"

newrepo renamed-away
git -C "$R" mv test/add.test.ts test/add.test.ts.bak
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a test renamed to a name no runner picks up is flagged"
has "removed test: test/add.test.ts (covers src/add.ts)" "$OUT" "renamed-away test is named with its source"

newrepo renamed-test-name
git -C "$R" mv test/add.test.ts test/add2.test.ts
g add -A
g commit -q -m work
runwa
check 0 "$RC" "a test renamed to another test name passes"

newrepo edited-test
printf 'import { add } from "../src/add";\nit("adds", () => add(1, 2));\nit("adds zero", () => add(0, 0));\n' > "$R/test/add.test.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "editing a test file that keeps its test calls passes"

# ---- fails closed when the explicit base cannot be found
newrepo nobase
OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh origin/no-such-branch 2>&1)
RC=$?
check 2 "$RC" "an unknown base fails closed"
has "fetch-depth 0" "$OUT" "unknown base message says how to fix"

# ---- ci-gates.sh diffcover: an empty coverage report fails closed when source changed.
dc_repo() { # dc_repo <name> <changed-file>
  newrepo "$1"
  printf 'export const more = 1;\n' > "$R/$2"
  g add -A
  g commit -q -m work
  git -C "$R" update-ref refs/remotes/origin/main main
}
dc() { cov_report; OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?; }

dc_repo dc-empty src/more.ts
printf 'No lines with coverage information in this diff.\n' > "$R/fake-dc.txt"
dc
check 1 "$RC" "diffcover fails closed on an empty coverage report"
has "src/more.ts" "$OUT" "diffcover message names the changed source file"
hasnt "syntax error" "$OUT" "diffcover runs under /bin/bash 3.2 without a syntax error"
has "Do not exclude the files." "$OUT" "diffcover message says how to fix"

dc_repo dc-good src/more.ts
listed_report
printf -- '-------------\nDiff Coverage\nTotal:   3 lines\nCoverage: 100%%\n' > "$R/fake-dc.txt"
dc
check 0 "$RC" "diffcover passes when the report has lines"
has "covers the changed source lines" "$OUT" "diffcover prints one success line"

dcci() { cov_report; OUT=$(cd "$R" && env -u GITHUB_ACTIONS -u TF_BUILD -u TC_LOCAL_RUN CI=true /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?; }

# Under the floor: the local run and the CI run fail with the same message.
dc_repo dc-low src/more.ts
printf 'Coverage: 66%%\n' > "$R/fake-dc.txt"
echo 1 > "$R/fake-dc.rc"
dc
check 1 "$RC" "diffcover fails locally when diff-cover reports coverage under the floor ($OUT)"
has "changed lines are under 80% coverage" "$OUT" "the under-floor message names the floor"
LOCAL=$OUT
dcci
check 1 "$RC" "diffcover fails in CI when diff-cover reports coverage under the floor"
check "$LOCAL" "$OUT" "local and CI print the same message under the floor"

# No fetchable base fails closed, locally and in CI.
dc_repo dc-nobase src/more.ts
git -C "$R" update-ref -d refs/remotes/origin/main
dc
check 1 "$RC" "diffcover fails closed locally when the base ref is missing ($OUT)"
has "origin/main not found" "$OUT" "the missing base ref is named"
LOCAL=$OUT
dcci
check 1 "$RC" "diffcover fails in CI when the base is missing"
check "$LOCAL" "$OUT" "local and CI print the same message for a missing base"
# base forms: main, origin/main, refs/heads/main and refs/remotes/origin/main all name origin/main; none doubles the prefix
dc_repo dc-forms src/more.ts
listed_report
for form in main origin/main refs/heads/main refs/remotes/origin/main; do
  : > "$T/dc.log"
  OUT=$(cd "$R" && clean env FAKE_DC_LOG="$T/dc.log" /bin/bash .claude/ci-gates.sh diffcover "$form" 2>&1); RC=$?
  check 0 "$RC" "diffcover base form [$form] passes a covered change ($OUT)"
  has "--compare-branch=origin/main --fail-under=80" "$(cat "$T/dc.log")" "base form [$form] resolves to origin/main with the floor"
done
OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh diffcover origin/nosuch 2>&1); RC=$?
check 1 "$RC" "diffcover with an unknown base ref fails closed"
has "origin/nosuch not found" "$OUT" "an unknown base ref is named once, as origin/nosuch"
hasnt "origin/origin" "$OUT" "an unknown base ref is not doubled"

# No coverage report fails closed, locally and in CI, with the same message; no marker variable skips it.
for py in no yes; do
  dc_repo "dc-noreport-$py" src/more.ts
  want=coverage/cobertura-coverage.xml
  if [ "$py" = yes ]; then printf '[project]\nname = "x"\n' > "$R/pyproject.toml"; want=coverage.xml; fi
  OUT=$(cd "$R" && clean env TC_LOCAL_RUN=1 /bin/bash .claude/ci-gates.sh diffcover main 2>&1); RC=$?
  check 1 "$RC" "diffcover fails closed with no coverage report (python: $py), TC_LOCAL_RUN or not ($OUT)"
  has "$want is missing" "$OUT" "the missing report is named (python: $py)"
  LOCAL=$OUT
  OUT=$(cd "$R" && env -u GITHUB_ACTIONS -u TF_BUILD -u TC_LOCAL_RUN CI=true /bin/bash .claude/ci-gates.sh diffcover main 2>&1); RC=$?
  check 1 "$RC" "diffcover fails in CI with no coverage report (python: $py)"
  check "$LOCAL" "$OUT" "local and CI print the same message for a missing report (python: $py)"
done

# The report must be newer than the changed source.
dc_repo dc-stale src/more.ts
cov_report
touch -t 203501010000 "$R/src/more.ts"
dc
check 1 "$RC" "diffcover fails a report older than the changed source"
has "is older than src/more.ts" "$OUT" "the stale report message names the file"

# A CI file with its own diff-cover line may raise the floor, never lower it.
for row in "90 90" "50 80"; do
  read -r line want <<< "$row"
  dc_repo "dc-floor-$line" src/more.ts
  listed_report
  mkdir -p "$R/.github/workflows"
  printf '          pipx run "diff-cover==11.0.3" x.xml --fail-under=%s | tee x.txt\n' "$line" > "$R/.github/workflows/ci.yml"
  : > "$T/dc.log"
  OUT=$(cd "$R" && clean env FAKE_DC_LOG="$T/dc.log" /bin/bash .claude/ci-gates.sh diffcover main 2>&1); RC=$?
  check 0 "$RC" "diffcover floor line $line passes a covered change ($OUT)"
  has "--fail-under=$want" "$(cat "$T/dc.log")" "a CI line with --fail-under=$line gives floor $want"
done

# The runner: the installed diff-cover only when it is the pinned version; only CI downloads one.
dc_repo dc-runner src/more.ts
listed_report
mkdir -p "$T/pipx-stub"
printf '#!/bin/bash\necho "pipx $*" >> "%s"\necho "Coverage: 100%%"\n' "$T/pipx.log" > "$T/pipx-stub/pipx"
chmod +x "$T/pipx-stub/pipx"
: > "$T/pipx.log"
OUT=$(cd "$R" && clean env PATH="$T/pipx-stub:$PATH" FAKE_DC_VERSION=10.0.0 /bin/bash .claude/ci-gates.sh diffcover main 2>&1); RC=$?
check 1 "$RC" "diffcover fails a local run with another diff-cover version"
has "pipx install --force diff-cover==11.0.3" "$OUT" "the message gives the reinstall line"
check "" "$(cat "$T/pipx.log")" "a local run never downloads diff-cover"
OUT=$(cd "$R" && env -u GITHUB_ACTIONS -u TF_BUILD CI=true PATH="$T/pipx-stub:$PATH" FAKE_DC_VERSION=10.0.0 /bin/bash .claude/ci-gates.sh diffcover main 2>&1); RC=$?
check 0 "$RC" "diffcover in CI runs the pinned diff-cover through pipx ($OUT)"
has "pipx run diff-cover==11.0.3 coverage/cobertura-coverage.xml --compare-branch=origin/main --fail-under=80" "$(cat "$T/pipx.log")" "pipx gets the pin, report, base and floor"

# One definition of app code (app_code_re): root app/, lib/, pages/ and a root entry file count for the changelog and diffcover gates, not only src/.
EMPTY='No lines with coverage information in this diff.'
for f in app/page.tsx lib/legacy.ts pages/index.tsx components/a.tsx middleware.ts; do
  dc_repo "app-code-${f//\//-}" README.md
  mkdir -p "$R/$(dirname "$f")"; printf 'export function f(): number {\n  return 1;\n}\n' > "$R/$f"; g add -A; g commit -q -m code
  printf '%s\n' "$EMPTY" > "$R/fake-dc.txt"; echo '<coverage/>' > "$R/coverage.tmp"; mkdir -p "$R/coverage"; mv "$R/coverage.tmp" "$R/coverage/cobertura-coverage.xml"; touch -t 203001010000 "$R/coverage/cobertura-coverage.xml"
  dc
  check 1 "$RC" "diffcover judges $f ($OUT)"
  has "the coverage report has no lines for it ($f)" "$OUT" "diffcover names $f"
  OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh changelog refs/heads/main 2>&1); RC=$?
  check 1 "$RC" "changelog asks for an entry when $f changed ($OUT)"
  has "app code changed but no changelog entry was added" "$OUT" "changelog message for $f"
done
for f in api/users.py routes.py; do
  dc_repo "app-code-py-${f//\//-}" README.md
  mkdir -p "$R/$(dirname "$f")"; printf '[project]\nname = "x"\n' > "$R/pyproject.toml"; printf 'x = 1\n' > "$R/$f"; g add -A; g commit -q -m code
  OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh changelog refs/heads/main 2>&1); RC=$?
  check 1 "$RC" "changelog asks for an entry when the Python app file $f changed ($OUT)"
done
dc_repo app-code-outside README.md
mkdir -p "$R/tools"; echo 'export const t = 1;' > "$R/tools/t.ts"; g add -A; g commit -q -m tool
OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh changelog refs/heads/main 2>&1); RC=$?
check 0 "$RC" "changelog does not ask for an entry for a folder that is not app code ($OUT)"

# A change with no executable line (docstring, multi-line string, type) passes; a listed changed line or an unlisted file does not.
nl_repo() { # nl_repo <name> <line numbers the report lists for src/doc.py>
  newrepo "$1"
  printf '[project]\nname = "x"\n' > "$R/pyproject.toml"
  printf 'def f():\n    """Old.\n\n    Old text.\n    """\n    return 1\n' > "$R/src/doc.py"
  g add -A; g commit -q -m doc; g checkout -q main; g merge -q work; g checkout -q work
  git -C "$R" update-ref refs/remotes/origin/main main
  printf 'def f():\n    """New.\n\n    New text.\n    """\n    return 1\n' > "$R/src/doc.py"
  g add -A; g commit -q -m words
  { printf '<coverage><packages><package><classes><class filename="src/doc.py"><lines>'; for n in $2; do printf '<line number="%s" hits="1"/>' "$n"; done; printf '</lines></class></classes></package></packages></coverage>\n'; } > "$R/coverage.xml"
  printf '%s\n' "$EMPTY" > "$R/fake-dc.txt"
}
nl_repo nl-docstring "1 6"
dc
check 0 "$RC" "diffcover passes a docstring-only change ($OUT)"
has "the changed lines hold nothing to run" "$OUT" "the docstring-only pass says why"
# A real edit on a continuation line of a statement that ran passes and is not called docstring-only.
nl_cont() { # nl_cont <name> <base source> <new source>: the report lists lines 1, 2 and 4 of src/doc.py
  nl_repo "$1" "1 2 4"
  printf '%b' "$2" > "$R/src/doc.py"; g add -A; g commit -q -m base2; g checkout -q main; g merge -q work; g checkout -q work
  git -C "$R" update-ref refs/remotes/origin/main main
  printf '%b' "$3" > "$R/src/doc.py"; g add -A; g commit -q -m edit
  # The report must not be older than the edited source, or the gate calls it stale.
  touch "$R/coverage.xml"
}
nl_cont nl-continuation 'def f():\n    x = max(1,\n            2)\n    return x\n' 'def f():\n    x = max(1,\n            3)\n    return x\n'
dc
check 0 "$RC" "diffcover passes a continuation-line edit under a statement that ran ($OUT)"
has "continues a statement that the tests ran" "$OUT" "the continuation-line pass says why"
hasnt "hold nothing to run" "$OUT" "a continuation-line edit is not reported as nothing to run"
# The pass message must never change the verdict: a locale that cannot encode it, and a parser that raises.
loc=$(locale -a 2>/dev/null | grep -m1 -iE '^en_US\.(ISO-?8859-?1|US-ASCII)$')
if [ -n "$loc" ]; then
  LC_ALL=$loc dc
  check 0 "$RC" "diffcover passes a continuation-line edit under $loc ($OUT)"
  nl_repo nl-docstring-locale "1 6"
  LC_ALL=$loc dc
  check 0 "$RC" "diffcover passes a docstring-only edit under $loc ($OUT)"
else
  SKIPPED=$((SKIPPED + 2))
  echo "SKIPPED: no en_US ISO-8859-1 or US-ASCII locale, the non-UTF-8 diffcover cases are not run"
fi
# A python3 stand-in makes ast.parse raise, as very long expressions do on some Python versions.
mkdir -p "$T/py-raise"
# shellcheck disable=SC2016 # the stand-in expands these, not this script
{ printf '#!/bin/bash\nif [ "$1" = -I ] && [ "$2" = -c ]; then code=$3; shift 3; exec %q -I -c "import ast\ndef _boom(*a, **k): raise RecursionError\nast.parse = _boom\n$code" "$@"; fi\nexec %q "$@"\n' "$(command -v python3)" "$(command -v python3)"; } > "$T/py-raise/python3"
chmod +x "$T/py-raise/python3"
nl_cont nl-parse-raises 'def f():\n    x = max(1,\n            2)\n    return x\n' 'def f():\n    x = max(1,\n            3)\n    return x\n'
PATH="$T/py-raise:$PATH" dc
check 0 "$RC" "diffcover keeps the pass when the parser raises ($OUT)"
# A string with an unknown escape adds no parser warning to the gate output.
nl_cont nl-warning 'def f():\n    x = max("\\d",\n            2)\n    return x\n' 'def f():\n    x = max("\\d",\n            3)\n    return x\n'
dc
check 0 "$RC" "diffcover passes beside an unknown string escape ($OUT)"
hasnt "SyntaxWarning" "$OUT" "the parser warning stays out of the gate output"
check 1 "$(grep -c -F 'max("\d",' "$R/src/doc.py")" "the fixture really holds an unknown escape"
nl_repo nl-listed "1 4 6"
dc
check 1 "$RC" "diffcover fails when the report lists a changed line that diff-cover did not see ($OUT)"
has "the coverage report has no lines for it (src/doc.py)" "$OUT" "the disagreement is named"
nl_repo nl-unlisted "1 6"
sed -i.bak 's|src/doc.py|src/other.py|' "$R/coverage.xml"; rm "$R/coverage.xml.bak"
dc
check 1 "$RC" "diffcover fails a changed file that the report does not list ($OUT)"
has "the coverage report has no lines for it (src/doc.py)" "$OUT" "the unlisted file is named"

# A report written by hand: xml_report <file> <name> <"line:hits ..."> [<name> <"...">]
xml_report() {
  local out=$1 p; shift
  mkdir -p "$(dirname "$out")"
  { printf '<coverage><packages><package><classes>'
    while [ $# -gt 0 ]; do printf '<class filename="%s"><lines>' "$1"; for p in $2; do printf '<line number="%s" hits="%s"/>' "${p%:*}" "${p#*:}"; done; printf '</lines></class>'; shift 2; done
    printf '</classes></package></packages></coverage>\n'; } > "$out"
  touch -t 203001010000 "$out"
}
COVERED='Coverage: 100%'
# An app file the report does not list fails even when diff-cover printed lines for another file.
for f in lib/legacy.ts app/page.tsx; do
  dc_repo "mixed-${f//\//-}" src/more.ts
  mkdir -p "$R/$(dirname "$f")"; echo 'export const l = 1;' > "$R/$f"; g add -A; g commit -q -m untested
  xml_report "$R/coverage/cobertura-coverage.xml" src/more.ts "1:1"
  printf '%s\n' "$COVERED" > "$R/fake-dc.txt"
  dc
  check 1 "$RC" "diffcover fails $f missing from the report next to a covered file ($OUT)"
  has "the coverage report has no lines for it ($f)" "$OUT" "the unlisted $f is named"
done
# A path with a space is read as one file.
dc_repo spaced src/more.ts
echo 'export const s = 1;' > "$R/src/my page.ts"; g add -A; g commit -q -m spaced
xml_report "$R/coverage/cobertura-coverage.xml" src/more.ts "1:1"
printf '%s\n' "$COVERED" > "$R/fake-dc.txt"
dc
check 1 "$RC" "diffcover fails an unlisted file with a space in its path ($OUT)"
has "the coverage report has no lines for it (src/my page.ts)" "$OUT" "the spaced path is named whole"
# An edit further down an unchanged statement: the statement must have run.
cont_repo() { # cont_repo <name> <hits of the statement that starts at line 2>
  newrepo "$1"
  printf 'export function f(a: number): number {\n  return (\n    a + 1\n  );\n}\n' > "$R/src/multi.ts"
  g add -A; g commit -q -m multi; g checkout -q main; g merge -q work; g checkout -q work
  git -C "$R" update-ref refs/remotes/origin/main main
  printf 'export function f(a: number): number {\n  return (\n    a + 2\n  );\n}\n' > "$R/src/multi.ts"
  g add -A; g commit -q -m edit
  xml_report "$R/coverage/cobertura-coverage.xml" src/multi.ts "1:1 2:$2"
  printf '%s\n' "$EMPTY" > "$R/fake-dc.txt"
}
cont_repo cont-untested 0
dc
check 1 "$RC" "diffcover fails an edited continuation line of a statement no test runs ($OUT)"
has "src/multi.ts line 3 changes the statement that starts at line 2, which no test runs" "$OUT" "the continuation message"
printf '%s\n' "$COVERED" > "$R/fake-dc.txt"
dc
check 1 "$RC" "the continuation check runs when diff-cover printed lines too ($OUT)"
cont_repo cont-tested 3
dc
check 0 "$RC" "diffcover passes an edited continuation line of a statement that ran ($OUT)"

# A report name that two coverage roots hold (main.py and src/main.py) says nothing about which file ran.
two_roots() { # two_roots <name> <changed file>
  newrepo "$1"
  printf '[project]\nname = "x"\n' > "$R/pyproject.toml"; printf 'x = 1\n' > "$R/main.py"; printf 'x = 1\n' > "$R/src/main.py"
  g add -A; g commit -q -m base2; g checkout -q main; g merge -q work; g checkout -q work
  git -C "$R" update-ref refs/remotes/origin/main main
  printf 'y = 2\n' >> "$R/$2"; g add -A; g commit -q -m edit
  printf '<coverage><sources><source>%s</source><source>%s/src</source></sources><packages><package><classes><class filename="main.py"><lines><line number="1" hits="1"/><line number="2" hits="1"/></lines></class><class filename="src/main.py"><lines><line number="1" hits="1"/><line number="2" hits="1"/></lines></class></classes></package></packages></coverage>\n' "$R" "$R" > "$R/coverage.xml"
  touch -t 203001010000 "$R/coverage.xml"
  printf '%s\n' "$COVERED" > "$R/fake-dc.txt"
}
two_roots roots-unclear main.py
dc
check 1 "$RC" "diffcover fails a file that two coverage roots could name ($OUT)"
has "main.py cannot be told apart in coverage.xml" "$OUT" "the unclear file is named"
two_roots roots-clear src/main.py
dc
check 0 "$RC" "diffcover passes the file another entry names alone ($OUT)"

# A TypeScript project with no tests yet passes a direct run, as CI and pre-push do.
dc_repo dc-testless src/more.ts
git -C "$R" rm -q -r test; echo '{"name":"x"}' > "$R/package.json"; g add -A; g commit -q -m "no tests"
rm -rf "$R/coverage"
OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?
check 0 "$RC" "diffcover skips a project with no tests yet ($OUT)"
has "skipped: no tests yet" "$OUT" "the testless skip says why"

dc_repo dc-docs README.md
printf 'No lines with coverage information in this diff.\n' > "$R/fake-dc.txt"
dc
check 0 "$RC" "diffcover is skipped when no source file changed"
has "no source file changed" "$OUT" "diffcover skip says why"

dc_repo dc-tests test/more.test.ts
printf 'No lines with coverage information in this diff.\n' > "$R/fake-dc.txt"
dc
check 0 "$RC" "diffcover ignores a change that only touches tests"

# A read error in any grep stage fails the gate instead of reading as no match.
mkdir -p "$T/grep-stub"
cat > "$T/grep-stub/grep" << 'EOS'
#!/bin/bash
for a in "$@"; do
  case "$a" in
    *"$GREP_FAIL_ON"*) echo "grep: simulated read error" >&2; exit 2 ;;
  esac
done
exec "$REAL_GREP" "$@"
EOS
chmod +x "$T/grep-stub/grep"
dcgrep() { # dcgrep <pattern-fragment>
  cov_report
  OUT=$(cd "$R" && clean env PATH="$T/grep-stub:$PATH" REAL_GREP="$(command -v grep)" GREP_FAIL_ON="$1" /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1)
  RC=$?
}
dc_repo dc-grep src/more.ts
printf 'No lines with coverage information in this diff.\n' > "$R/fake-dc.txt"
dcgrep 'zzz-never'
check 1 "$RC" "grep stub control: a clean grep still reaches the empty-report failure"
has "Do not exclude the files." "$OUT" "grep stub control fails for the empty report"
dcgrep '[.](py|ts'
check 1 "$RC" "a read error listing the changed source files fails the gate"
has "grep failed while listing the changed source files" "$OUT" "list-stage message"
dcgrep '(^|/)(test|tests|__tests__)/'
check 1 "$RC" "a read error dropping the test files fails the gate"
has "grep failed while dropping the test files" "$OUT" "drop-stage message"
dcgrep 'No lines with coverage information'
check 1 "$RC" "a read error on the coverage output fails the gate"
has "cannot read diff-cover.txt (grep exit 2)" "$OUT" "output-read message"
# A git failure while reading a file's diff fails the gate instead of reading as no code lines.
mkdir -p "$T/git-stub"
cat > "$T/git-stub/git" << 'EOS'
#!/bin/bash
for a in "$@"; do
  case "$a" in
    *"$GIT_FAIL_ON"*) echo "fatal: simulated git failure" >&2; exit 128 ;;
  esac
done
exec "$REAL_GIT" "$@"
EOS
chmod +x "$T/git-stub/git"
dcgit() { # dcgit <arg-fragment>
  cov_report
  OUT=$(cd "$R" && clean env PATH="$T/git-stub:$PATH" REAL_GIT="$(command -v git)" GIT_FAIL_ON="$1" /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1)
  RC=$?
}
dc_repo dc-git src/more.ts
listed_report
printf -- '-------------\nDiff Coverage\nTotal:   3 lines\nCoverage: 100%%\n' > "$R/fake-dc.txt"
dcgit 'zzz-never'
check 0 "$RC" "git stub control: a working git reaches the passing report ($OUT)"
has "covers the changed source lines" "$OUT" "git stub control passes for the report"
dcgit '-U0'
check 1 "$RC" "a git failure reading a file diff fails the gate"
has "cannot read the diff of src/more.ts" "$OUT" "git-failure message names the file"
hasnt "no source file changed" "$OUT" "a git failure is not read as no code lines"

# ---- ci-gates.sh dockerfile: hadolint is fetched per platform, checked against a pinned SHA-256 and never run on a mismatch.
HLB="$T/hl-bin"
mkdir -p "$HLB"
for tool in bash git grep sed awk mktemp rm chmod dirname cat tr cut sort head tail env mkdir sleep find cp mv ls basename date wc xargs uniq shasum sha256sum; do
  tp=$(command -v "$tool" 2> /dev/null) || continue
  case "$tp" in /*) ln -sf "$tp" "$HLB/$tool" ;; esac
done
STUBS="$T/hl-stubs"
mkdir -p "$STUBS"
cat > "$STUBS/uname" << 'EOS'
#!/bin/bash
case "$1" in -s) echo "$STUB_OS" ;; -m) echo "$STUB_ARCH" ;; esac
EOS
cat > "$STUBS/curl" << 'EOS'
#!/bin/bash
out=""
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in -o) out=$2; shift ;; -*) ;; *) url=$1 ;; esac
  shift
done
echo "$url" >> "$STUB_LOG"
[ -z "${STUB_CURL_FAIL:-}" ] || exit 22
printf '#!/bin/sh\necho ran > "%s"\n' "$STUB_RAN" > "$out"
EOS
chmod +x "$STUBS/uname" "$STUBS/curl"
HL_BODY="$T/hl-body"
printf '#!/bin/sh\necho ran > "%s"\n' "$T/hl-ran" > "$HL_BODY"
HL_SHA=$(shasum -a 256 "$HL_BODY" | awk '{ print $1 }')

# hl_repo <name>: a repo whose Dockerfile check calls hadolint, so a fetched binary shows up as a run marker.
hl_repo() {
  newrepo "$1"
  printf '#!/usr/bin/env bash\nhadolint\n' > "$R/scripts/check-dockerfile.sh"
  : > "$T/hl-log"
  rm -f "$T/hl-ran"
}
# hl_run <os> <arch> <gate-file>: runs the dockerfile gate with the stubbed uname and curl and no hadolint on PATH.
hl_run() {
  OUT=$(cd "$R" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="${HL_EXTRA:-}$STUBS:${HL_BIN:-$HLB}" STUB_OS="$1" STUB_ARCH="$2" STUB_LOG="$T/hl-log" STUB_RAN="$T/hl-ran" TMPDIR="$T" ${HL_CACHE:+TC_TOOL_CACHE=$HL_CACHE} /bin/bash "$3" dockerfile 2>&1)
  RC=$?
}
hl_ran() { if [ -e "$T/hl-ran" ]; then echo yes; else echo no; fi; }
for row in "Linux x86_64 hadolint-linux-x86_64" "Linux aarch64 hadolint-linux-arm64" "Linux arm64 hadolint-linux-arm64" "Darwin x86_64 hadolint-macos-x86_64" "Darwin arm64 hadolint-macos-arm64"; do
  hl_os=${row%% *}
  hl_rest=${row#* }
  hl_arch=${hl_rest%% *}
  hl_asset=${hl_rest#* }
  hl_repo "hl-$hl_os-$hl_arch"
  hl_want=$(awk -v a="$hl_asset" 'index($0, "hl_asset=" a ";") { match($0, /hl_sha=[0-9a-f]+/); print substr($0, RSTART + 7, RLENGTH - 7); exit }' "$R/scripts/lib.sh")
  check 64 "${#hl_want}" "$hl_os $hl_arch: the pinned SHA-256 for $hl_asset is 64 hex digits"
  hl_run "$hl_os" "$hl_arch" .claude/ci-gates.sh
  check 1 "$RC" "$hl_os $hl_arch: a download that does not match the pinned SHA-256 fails"
  has "hadolint checksum mismatch for $hl_asset" "$OUT" "$hl_os $hl_arch: the mismatch message names the asset"
  check no "$(hl_ran)" "$hl_os $hl_arch: a mismatching download is never run"
  check "https://github.com/hadolint/hadolint/releases/download/v2.15.1/$hl_asset" "$(cat "$T/hl-log")" "$hl_os $hl_arch: the pinned asset is fetched from the pinned version"
  # Control: the same gate with that platform's pinned value set to the stub's SHA-256 downloads, verifies and runs it.
  cp "$R/scripts/lib.sh" "$R/scripts/lib.sh.orig"
  sed "s#$hl_want#$HL_SHA#" "$R/scripts/lib.sh.orig" > "$R/scripts/lib.sh"
  cp "$R/.claude/ci-gates.sh" "$R/.claude/ci-gates-patched.sh"
  : > "$T/hl-log"
  hl_run "$hl_os" "$hl_arch" .claude/ci-gates-patched.sh
  check 0 "$RC" "$hl_os $hl_arch: a download that matches the pinned SHA-256 passes ($OUT)"
  check yes "$(hl_ran)" "$hl_os $hl_arch: a verified download is run by the Dockerfile check"
  check "https://github.com/hadolint/hadolint/releases/download/v2.15.1/$hl_asset" "$(cat "$T/hl-log")" "$hl_os $hl_arch: the verified run fetched the same asset"
done

for row in "FreeBSD amd64" "Linux riscv64" "Darwin i386"; do
  hl_os=${row%% *}
  hl_arch=${row#* }
  hl_repo "hl-unknown-$hl_os-$hl_arch"
  hl_run "$hl_os" "$hl_arch" .claude/ci-gates.sh
  check 1 "$RC" "$hl_os $hl_arch: an unknown platform fails closed"
  has "no pinned download exists for $hl_os $hl_arch" "$OUT" "$hl_os $hl_arch: the message names the platform"
  check "" "$(cat "$T/hl-log")" "$hl_os $hl_arch: nothing is downloaded for an unknown platform"
  check no "$(hl_ran)" "$hl_os $hl_arch: nothing is run for an unknown platform"
done

# TC_TOOL_CACHE: a cached download skips the fetch, but its SHA-256 is checked on every run; a file that fails is deleted and fetched again, and nothing unverified runs.
hl_repo hl-cache
hl_want=$(awk 'index($0, "hl_asset=hadolint-linux-x86_64;") { match($0, /hl_sha=[0-9a-f]+/); print substr($0, RSTART + 7, RLENGTH - 7); exit }' "$R/scripts/lib.sh")
cp "$R/scripts/lib.sh" "$R/scripts/lib.sh.real"
sed "s#$hl_want#$HL_SHA#" "$R/scripts/lib.sh" > "$R/scripts/lib.sh.new" && mv "$R/scripts/lib.sh.new" "$R/scripts/lib.sh"
cp "$R/.claude/ci-gates.sh" "$R/.claude/ci-gates-patched.sh"
HL_CACHE="$T/hl-cache-dir"
rm -rf "$HL_CACHE"
hl_run Linux x86_64 .claude/ci-gates-patched.sh
check 0 "$RC" "cache: a cold cache downloads, verifies and runs ($OUT)"
check 1 "$(wc -l < "$T/hl-log" | tr -d ' ')" "cache: a cold cache downloads once"
check 1 "$(find "$HL_CACHE" -type f | wc -l | tr -d ' ')" "cache: the verified download is kept in the cache"
: > "$T/hl-log"
rm -f "$T/hl-ran"
hl_run Linux x86_64 .claude/ci-gates-patched.sh
check 0 "$RC" "cache: a warm cache passes ($OUT)"
check "" "$(cat "$T/hl-log")" "cache: a verified cached file is not downloaded again"
check yes "$(hl_ran)" "cache: the cached file is the one that runs"
cached=$(find "$HL_CACHE" -type f | head -n 1)
printf '#!/bin/sh\necho tampered > "%s"\n' "$T/hl-tampered" > "$cached"
: > "$T/hl-log"
rm -f "$T/hl-ran" "$T/hl-tampered"
hl_run Linux x86_64 .claude/ci-gates-patched.sh
check 0 "$RC" "cache: a tampered cached file is replaced and the gate passes ($OUT)"
check 1 "$(wc -l < "$T/hl-log" | tr -d ' ')" "cache: a tampered cached file is downloaded again"
check no "$([ -e "$T/hl-tampered" ] && echo yes || echo no)" "cache: a tampered cached file never runs"
check yes "$(hl_ran)" "cache: the re-downloaded file runs"
printf 'poisoned\n' > "$cached"
: > "$T/hl-log"
rm -f "$T/hl-ran"
cp "$R/scripts/lib.sh.real" "$R/scripts/lib.sh"
hl_run Linux x86_64 .claude/ci-gates.sh
check 1 "$RC" "cache: a poisoned cache and a download that fails the pinned SHA-256 still fails"
has "hadolint checksum mismatch" "$OUT" "cache: the mismatch is named"
check no "$(hl_ran)" "cache: nothing unverified runs from the cache"
HL_CACHE=

# Recorded without hadolint, then CI finds more: the advised command must work in that state, and record must still not raise a count.
mkdir -p "$T/hl-found"
printf '#!/bin/sh\necho "Dockerfile:1 DL3006 warning: tag the image"\necho "Dockerfile:2 DL3009 info: delete the apt lists"\nexit 1\n' > "$T/hl-found/hadolint"
chmod +x "$T/hl-found/hadolint"
df_repo() { # df_repo <name> <baseline rows, printf format>
  newrepo "$1"
  cp "$SH/scripts/check-dockerfile.sh" "$R/scripts/"
  printf 'FROM node:24@sha256:%s\nUSER 1000\n' "$(printf '%064d' 0)" > "$R/Dockerfile"
  printf '# templatecentral gate baseline v3\n%b' "$2" > "$R/.claude/gate-baseline.txt"
}
df_gate() { OUT=$(cd "$R" && clean PATH="$T/hl-found:$PATH" /bin/bash .claude/ci-gates.sh dockerfile 2>&1); RC=$?; }
df_base() { OUT=$(cd "$R" && clean PATH="$T/hl-found:$PATH" /bin/bash scripts/gate-baseline.sh run "$1" dockerfile 2>&1); RC=$?; }
df_repo df-recorded 'dockerfile\tDockerfile\t1\n'
df_gate
check 1 "$RC" "dockerfile: more findings than recorded fail ($OUT)"
has "bash scripts/gate-baseline.sh run rebaseline dockerfile" "$OUT" "dockerfile: a recorded gate advises the command that works"
has "the repository owner reviews the raised counts, as branch protection requires" "$OUT" "dockerfile: the advice names the owner review"
has "the allow-gate-change label cannot waive" "$OUT" "dockerfile: a raised count is not offered the label"
hasnt "adds the allow-gate-change label" "$OUT" "dockerfile: no advice to add the label for a raised count"
hasnt "run record dockerfile" "$OUT" "dockerfile: record is not advised when it would refuse"
df_base record
check 1 "$RC" "dockerfile: record still refuses to raise a recorded count ($OUT)"
check 1 "$(grep -c 'Dockerfile	1$' "$R/.claude/gate-baseline.txt")" "dockerfile: the recorded count is unchanged"
df_base rebaseline
check 0 "$RC" "dockerfile: the advised command works ($OUT)"
df_gate
check 0 "$RC" "dockerfile: after it the gate passes ($OUT)"
df_repo df-unrecorded ''
df_gate
check 1 "$RC" "dockerfile: findings with no entry fail ($OUT)"
has "bash scripts/gate-baseline.sh run record dockerfile" "$OUT" "dockerfile: with no entry record is advised"
has "the repository owner reviews the added counts" "$OUT" "dockerfile: added counts also need the owner review"
has "the allow-gate-change label works only if the base branch has no .claude/gate-baseline.txt" "$OUT" "dockerfile: the label is offered only for a new baseline file"
df_base record
check 0 "$RC" "dockerfile: record works with no entry ($OUT)"

hl_repo hl-curl-fails
STUB_CURL_FAIL=1 hl_run Linux x86_64 .claude/ci-gates.sh
check 1 "$RC" "a failed download fails the gate"
has "hadolint download failed" "$OUT" "the failed-download message"
check no "$(hl_ran)" "a failed download is never run"

# Control: a hadolint already on PATH is used and nothing is downloaded.
hl_repo hl-installed
mkdir -p "$T/hl-installed-bin"
printf '#!/bin/sh\necho ran > "%s"\n' "$T/hl-ran" > "$T/hl-installed-bin/hadolint"
chmod +x "$T/hl-installed-bin/hadolint"
OUT=$(cd "$R" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$STUBS:$T/hl-installed-bin:$HLB" STUB_OS=Linux STUB_ARCH=x86_64 STUB_LOG="$T/hl-log" STUB_RAN="$T/hl-ran" /bin/bash .claude/ci-gates.sh dockerfile 2>&1)
check 0 "$?" "an installed hadolint passes without a download ($OUT)"
check "" "$(cat "$T/hl-log")" "an installed hadolint is not downloaded again"
check yes "$(hl_ran)" "the installed hadolint is the one that runs"

# A temp dir that cannot be made fails the gate; an empty path would put the current directory on PATH.
mkdir -p "$T/mk-fail" "$T/mk-empty"
cat > "$T/mk-fail/mktemp" << 'EOS'
#!/bin/bash
case "$*" in *hadolint*) echo "mktemp: simulated failure" >&2; exit 1 ;; esac
exec "$REAL_MKTEMP" "$@"
EOS
cat > "$T/mk-empty/mktemp" << 'EOS'
#!/bin/bash
case "$*" in *hadolint*) exit 0 ;; esac
exec "$REAL_MKTEMP" "$@"
EOS
chmod +x "$T/mk-fail/mktemp" "$T/mk-empty/mktemp"
export REAL_MKTEMP
REAL_MKTEMP=$(command -v mktemp)
for mk in mk-fail mk-empty; do
  hl_repo "hl-$mk"
  HL_EXTRA="$T/$mk:" hl_run Linux x86_64 .claude/ci-gates.sh
  check 1 "$RC" "$mk: a temp dir that cannot be made fails the gate"
  has "cannot create a temp dir for hadolint" "$OUT" "$mk: the temp-dir message"
  check "" "$(cat "$T/hl-log")" "$mk: nothing is downloaded without a temp dir"
  check no "$(hl_ran)" "$mk: nothing is run without a temp dir"
done
hl_repo hl-mk-control
HL_EXTRA="$T/mk-fail:" hl_run Linux x86_64 .claude/ci-gates.sh
check 1 "$RC" "mktemp stub control: the failing stub is what stops the gate, not the platform"
HL_EXTRA="" hl_run Linux x86_64 .claude/ci-gates.sh
has "hadolint checksum mismatch" "$OUT" "mktemp stub control: without the stub the gate reaches the checksum"

# Without sha256sum and shasum the download cannot be verified: the gate fails and never runs it.
HLB_NOSHA="$T/hl-bin-nosha"
mkdir -p "$HLB_NOSHA"
for f in "$HLB"/*; do
  case "$(basename "$f")" in shasum | sha256sum) ;; *) ln -sf "$(readlink "$f")" "$HLB_NOSHA/$(basename "$f")" ;; esac
done
hl_repo hl-nosha
HL_BIN="$HLB_NOSHA" hl_run Linux x86_64 .claude/ci-gates.sh
check 1 "$RC" "no sha256sum or shasum: the gate fails"
has "neither sha256sum nor shasum" "$OUT" "no sha tool: the message says what is missing"
check no "$(hl_ran)" "no sha tool: the unverified download is never run"
has "hadolint-linux-x86_64" "$(cat "$T/hl-log")" "no sha tool: the download was reached, so the failure is the verification step"
hl_repo hl-nosha-control
HL_BIN="" hl_run Linux x86_64 .claude/ci-gates.sh
has "hadolint checksum mismatch" "$OUT" "no sha tool control: with the tools on PATH the gate reaches the checksum"

# A change with no measured line is skipped; the same report for measured code still fails.
VCFG="export default defineConfig({ test: { coverage: { provider: 'v8', exclude: ['**/*.{test,spec}.{ts,tsx}', '**/*.d.ts', 'src/components/ui/**'], thresholds: { lines: 80 } } } });"
EMPTYREP='No lines with coverage information in this diff.'

newrepo dc-ui
mkdir -p "$R/src/components/ui"
printf 'export const Button = 1;\n' > "$R/src/components/ui/button.tsx"
printf '%s\n' "$VCFG" > "$R/vitest.config.ts"
g add -A
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/fake-dc.txt"
dc
check 0 "$RC" "diffcover skips a change to a file the coverage config excludes"
has "no source file changed that needs coverage" "$OUT" "diffcover ui skip says why"

newrepo dc-ui-lib
mkdir -p "$R/src/lib"
printf 'export const lib = 1;\n' > "$R/src/lib/x.ts"
printf '%s\n' "$VCFG" > "$R/vitest.config.ts"
g add -A
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/fake-dc.txt"
dc
check 1 "$RC" "diffcover still fails for a measured file next to the same config"
has "src/lib/x.ts" "$OUT" "diffcover names the measured file"

newrepo dc-comment
printf '// explains add\n\n' >> "$R/src/add.ts"
g add -A
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/fake-dc.txt"
dc
check 0 "$RC" "diffcover skips a change whose added lines are only comments and blank lines"

newrepo dc-comment-code
printf '// explains add\nexport const sub = 1;\n' >> "$R/src/add.ts"
g add -A
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/fake-dc.txt"
dc
check 1 "$RC" "diffcover fails when a comment comes with a code line"

newrepo dc-deleted
g rm -q src/add.ts
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/fake-dc.txt"
dc
check 0 "$RC" "diffcover skips a deleted source file"

# obtain_gitleaks: gitleaks from PATH, else the pinned Linux x86_64 release from ci-gates.sh (version and sha256 read
# from there, checked with sha256sum -c, unpacked into the temp dir). Returns 1 when it cannot be had.
obtain_gitleaks() {
  command -v gitleaks > /dev/null 2>&1 && return 0
  [ "$(uname -s)" = Linux ] || return 1
  [ "$(uname -m)" = x86_64 ] || return 1
  command -v sha256sum > /dev/null 2>&1 || return 1
  local ver sha
  ver=$(sed -n 's/^ *GITLEAKS_VERSION="\(.*\)"$/\1/p' "$SH/.claude/ci-gates.sh" | head -1)
  sha=$(sed -n 's/^ *GITLEAKS_SHA256="\(.*\)"$/\1/p' "$SH/.claude/ci-gates.sh" | head -1)
  [ -n "$ver" ] || return 1
  [ -n "$sha" ] || return 1
  mkdir -p "$T/gitleaks-bin" || return 1
  curl -fsSL -m 120 -o "$T/gitleaks.tar.gz" "https://github.com/gitleaks/gitleaks/releases/download/v${ver}/gitleaks_${ver}_linux_x64.tar.gz" || return 1
  echo "${sha}  $T/gitleaks.tar.gz" | sha256sum -c - > /dev/null 2>&1 || { echo "seeded-gates.test: gitleaks checksum mismatch" >&2; return 1; }
  tar -xzf "$T/gitleaks.tar.gz" -C "$T/gitleaks-bin" gitleaks || return 1
  PATH="$T/gitleaks-bin:$PATH"
}

# ---- scan-secrets.sh setup errors exit 2, never 1: gitleaks missing, and gitleaks failing without a report.
newrepo secret-setup
OUT=$(cd "$R" && clean env PATH="$T/no-such-bin" /bin/bash scripts/scan-secrets.sh git 2>&1)
check 2 "$?" "scan-secrets without gitleaks is a setup error"
has "gitleaks is not installed" "$OUT" "scan-secrets without gitleaks says what is missing"
mkdir -p "$T/gl-fail-bin"
printf '#!/bin/sh\necho "gitleaks stub: boom"\nexit 3\n' > "$T/gl-fail-bin/gitleaks"
chmod +x "$T/gl-fail-bin/gitleaks"
OUT=$(cd "$R" && clean env PATH="$T/gl-fail-bin:$PATH" /bin/bash scripts/scan-secrets.sh git 2>&1)
check 2 "$?" "scan-secrets with gitleaks failing and no report is a setup error"
has "without a report" "$OUT" "scan-secrets without a report says the scan did not run"

# ---- ci-gates.sh: a gate script's exit 2 reads as "could not run", exit 1 keeps the finding text; both fail.
newrepo gate-rc
g update-ref refs/remotes/origin/main main
for rc_gate in "workarounds check-workarounds.sh" "envexample check-env-example.sh"; do
  # shellcheck disable=SC2086 # two words, split on purpose
  set -- $rc_gate
  for rc in 1 2; do
    printf '#!/bin/bash\necho "stub output"\nexit %s\n' "$rc" > "$R/scripts/$2"
    OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh "$1" refs/heads/main 2>&1)
    check 1 "$?" "ci-gates $1: script exit $rc fails the gate"
    if [ "$rc" -eq 2 ]; then
      has "could not run" "$OUT" "ci-gates $1: script exit 2 says the check could not run"
      hasnt "silences a tool" "$OUT" "ci-gates $1: script exit 2 is not reported as a finding"
      hasnt "drifted" "$OUT" "ci-gates $1: script exit 2 is not reported as drift"
    else
      hasnt "could not run" "$OUT" "ci-gates $1: script exit 1 is a finding, not a setup error"
    fi
  done
done

# ---- scan-secrets.sh needs gitleaks; on a laptop without it the test says so and moves on, in CI it fails.
if obtain_gitleaks; then
  newrepo secret-clean
  OUT=$(cd "$R" && clean bash scripts/scan-secrets.sh git 2>&1)
  check 0 "$?" "scan-secrets passes on a clean repo"
  has "no secrets found" "$OUT" "scan-secrets prints one success line"

  newrepo secret-bad
  key="AKIA""QYLPMN5HHHFPZAM7"
  printf 'const awsKey = "%s";\n' "$key" > "$R/src/config.ts"
  g add -A
  g commit -q -m work
  OUT=$(cd "$R" && clean bash scripts/scan-secrets.sh git 2>&1)
  check 1 "$?" "scan-secrets fails on a committed key"
  has "src/config.ts:1" "$OUT" "scan-secrets names file and line"
  has "aws-access-token" "$OUT" "scan-secrets names the rule id"
  has "Fix: remove the value" "$OUT" "scan-secrets message says how to fix"
  hasnt "$key" "$OUT" "scan-secrets never prints the secret"
else
  if [ -n "${CI:-}${GITHUB_ACTIONS:-}${TF_BUILD:-}" ]; then
    bad "gitleaks not installed in CI and not obtainable (pinned download failed): scan-secrets cases must run"
  else
    echo "SKIPPED: gitleaks not installed, scan-secrets cases not run"
  fi
fi

# ---- hook messages (D2): each block says what is wrong and the next step.
HK="$REPO_ROOT/skills/scaffold/shared"
# The hooks source lib-stdin.sh / lib-json.sh from their own directory, so run them from a merged copy as tc-copy lays them out.
# The five shared hooks carry tc-only blocks: write them resolved for the stack, as the scaffold does.
for st in ts py; do
  mkdir -p "$T/hk-$st"; cp "$HK/template/.claude/hooks/"* "$HK/template-$st/.claude/hooks/"* "$T/hk-$st/"
  stk=nextjs; [ "$st" = py ] && stk=fastapi
  for hk in protect-files block-no-verify post-edit-comment-check lib-json stop-checks; do bash "$HK/strip-stack-blocks.sh" "$stk" "$HK/template/.claude/hooks/$hk.sh" > "$T/hk-$st/$hk.sh" || exit 2; done
done
hookrepo="$T/hooks"
mkdir -p "$hookrepo"
git -C "$hookrepo" init -q -b main
ENVF=".""env"
printf "x=1\n" > "$hookrepo/$ENVF"
git -C "$hookrepo" -c user.email=t@t.t -c user.name=t -c commit.gpgsign=false commit -q --allow-empty -m init
hook() { # hook <script> <json>: stderr and stdout together in $OUT, status in $RC
  OUT=$(cd "$hookrepo" && printf '%s' "$2" | clean env CLAUDE_PROJECT_DIR="$hookrepo" bash "$1" 2>&1)
  RC=$?
}
bash_msg() { # bash_msg <stack> <command> <expected text> <label>
  local j
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"command": sys.argv[1]}}))' "$2")
  hook "$T/hk-$1/block-no-verify.sh" "$j"
  check 2 "$RC" "[$1] $4 is blocked"
  has "$3" "$OUT" "[$1] $4 message"
}
for st in ts py; do
  bash_msg $st 'git commit --no-verify -m x' 'Fix the failure instead' 'no-verify'
  bash_msg $st 'git commit -n -m x' 'Fix the failure instead' 'commit -n'
  bash_msg $st 'LEFTHOOK=0 git commit -m x' 'Fix the failure instead' 'LEFTHOOK=0'
  bash_msg $st 'git -c core.hooksPath=/dev/null commit -m x' 'Fix the failure instead' 'core.hooksPath override'
  j=$(python3 -c 'import json; print(json.dumps({"tool_input": {"command": "git status"}}))')
  hook "$T/hk-$st/block-no-verify.sh" "$j"
  check 0 "$RC" "[$st] a plain git command passes"
done

prot_msg() { # prot_msg <stack> <path> <expected text> <label>
  local j
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$hookrepo/$2")
  hook "$T/hk-$1/protect-files.sh" "$j"
  has "$3" "$OUT" "[$1] $4 message"
}
mkdir -p "$hookrepo/scripts" "$hookrepo/.claude"
cp "$HK/template/scripts/gate-ratchet.sh" "$hookrepo/scripts/gate-ratchet.sh"
cp "$HK/template/scripts/lib.sh" "$hookrepo/scripts/lib.sh"
printf '#!/usr/bin/env bash\n' > "$hookrepo/scripts/check-workarounds.sh"
printf 'workarounds|-|scripts/check-workarounds.sh\n' > "$hookrepo/.claude/gates.txt"
git -C "$hookrepo" add scripts .claude
git -C "$hookrepo" -c user.email=t@t.t -c user.name=t -c commit.gpgsign=false commit -q -m gates
for st in ts py; do
  prot_msg $st AGENTS.md 'Human approval needed' 'instruction file'
  prot_msg $st vitest.config.ts 'a lower threshold or a wider exclude hides untested' 'coverage config'
  prot_msg $st sonar-project.properties 'a lower threshold or a wider exclude hides untested' 'sonar config'
  prot_msg $st vitest.workspace.ts 'a lower threshold or a wider exclude hides untested' 'vitest workspace'
  prot_msg $st scripts/check-workarounds.sh 'gate script or runner the ratchet guards' 'workaround gate script'
  prot_msg $st "$ENVF" 'Add placeholders to .env.example' 'env file write'
  prot_msg $st secrets/x.txt 'secrets directory' 'secrets directory write'
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$hookrepo/src/ok.ts")
  hook "$T/hk-$st/protect-files.sh" "$j"
  check 0 "$RC" "[$st] an ordinary source file passes protect-files"
done

# ---- casts split over a line break, the harness folders and ESLint config are scanned, the guarded set is complete.
newrepo split-lookalike
printf 'const v = JSON.parse(s) as\n  anything;\nconst w = x as\n  unknown;\n' > "$R/src/a.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "as on one line and a longer word on the next is not flagged ($OUT)"

newrepo string-markers
printf 'R = "# noqa"\nS = (r"^noqa", "# type: ignore")\n' > "$R/src/b.py"
printf 'const u = "http://x";\nconst v = "// @ts-ignore";\n' > "$R/src/a.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "a marker inside a string literal is not flagged ($OUT)"

newrepo quote-lexer
printf 'const s = "it'"'"'s"; // @ts-ignore\n' > "$R/src/a.ts"
printf 'y = "don'"'"'t"  # noqa: E501\n' > "$R/src/b.py"
printf 'const t = '"'"'say "hi"'"'"'; // eslint-disable-line\n' > "$R/src/c.ts"
printf 'const u = "a\\"b"; // @ts-nocheck\n' > "$R/src/d.ts"
# shellcheck disable=SC2016 # the backticks are the template literal under test
printf 'const w = `a"b` as any;\n' > "$R/src/e.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a comment after an apostrophe in a double-quoted string, a double quote in a single-quoted one, an escaped quote and a template literal are all read right ($OUT)"
for m in 'a.ts:1: @ts-ignore' 'b.py:1: # noqa' 'c.ts:1: eslint-disable' 'd.ts:1: @ts-nocheck' 'e.ts:1: as any'; do
  has "$m" "$OUT" "quote-lexer flags $m"
done

newrepo harness-ignore
mkdir -p "$R/.claude/hooks"
printf '// @ts-ignore\nmodule.exports = {};\n' > "$R/.claude/hooks/h.cjs"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "@ts-ignore under .claude is flagged"
has ".claude/hooks/h.cjs:1: @ts-ignore" "$OUT" "harness folder marker names file, line and marker"
newrepo eslint-nocheck
printf '// @ts-nocheck\nexport default [];\n' > "$R/eslint.config.js"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "@ts-nocheck in the root ESLint config is flagged"
has "eslint.config.js:1: @ts-nocheck" "$OUT" "ESLint config marker names file, line and marker"
newrepo harness-clean
mkdir -p "$R/.claude/hooks"
printf 'module.exports = {};\n' > "$R/.claude/hooks/h.cjs"
printf 'export default [];\n' > "$R/eslint.config.js"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "clean harness and ESLint files pass ($OUT)"

# every file a gate reads must be in the guarded set, and protect-files must cover it.
for st in ts py; do
  newrepo "guard-$st"
  cp -R "$HK/template/." "$R/"
  cp -R "$HK/template-$st/." "$R/"
  if [ "$st" = ts ]; then
    cp -R "$HK/template-ci/github-ts/." "$R/"
    cp -R "$HK/template-ci/azure/." "$R/"
    cp -R "$HK/template-ci/azure-ts/." "$R/"
    cp "$HK/../nestjs/template/tsconfig.json" "$R/tsconfig.json"
  else
    cp -R "$HK/template-ci/github-py/." "$R/"
    cp -R "$HK/template-ci/azure/." "$R/"
    cp -R "$HK/template-ci/azure-py/." "$R/"
    cp "$HK/../fastapi/template/pyrightconfig.json" "$R/pyrightconfig.json"
  fi
  printf '# advisory allow-list\n' > "$R/.claude/dep-audit-allow.txt"
  printf '{}\n' > "$R/.claude/settings.json"
  g add -A
  g commit -q -m seeded
  LISTED=$(cd "$R" && clean bash scripts/gate-ratchet.sh --list-guarded HEAD 2>&1)
  check 0 "$?" "[$st] --list-guarded exits 0"
  LISTED_PATHS=$(printf '%s\n' "$LISTED" | awk -F'\t' '{print $2}')
  NAMED=$(cd "$R" && { grep -ho 'scripts/[A-Za-z0-9_-]*[.]sh' .claude/gates.txt lefthook.yml; find .claude/hooks -type f; printf '%s\n' .claude/settings.json .claude/dep-audit-allow.txt .claude/comment-hygiene-patterns.txt .claude/registry-hosts.txt .claude/release-age-exclude.txt .claude/allowed-licences.txt .claude/licence-exceptions.txt .claude/change-size-exclude.txt .claude/bundle-budget.txt scripts/py-env.py .claude/gates.txt .claude/ci-gates.sh .claude/verify-harness.sh scripts/gate-ratchet.sh tsconfig.json pyrightconfig.json; } | sort -u)
  seen=0
  for f in $NAMED; do
    [ -f "$R/$f" ] || continue
    seen=$((seen + 1))
    if grep -qx -- "$f" <<< "$LISTED_PATHS"; then ok; else bad "[$st] gate-read file $f is missing from the guarded set"; fi
    j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/$f")
    OUT=$(cd "$R" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R" bash "$T/hk-$st/protect-files.sh" 2>&1)
    if [ -n "$OUT" ]; then ok; else bad "[$st] protect-files does not cover guarded file $f"; fi
  done
  if [ "$seen" -ge 12 ]; then ok; else bad "[$st] guarded-set test saw only $seen gate-read files"; fi
done

# one derived set: a gate script registered only through gates.txt is guarded by the ratchet and the hook alike.
for st in ts py; do
  R="$T/guard-$st"
  printf '#!/usr/bin/env bash\necho gate\n' > "$R/scripts/check-extra.sh"
  printf '# runs scripts/check-extra.sh\n' >> "$R/.claude/gates.txt"
  g add -A
  g commit -q -m "extra gate"
  LISTED=$(cd "$R" && clean bash scripts/gate-ratchet.sh --list-guarded HEAD 2>&1)
  has "scripts/check-extra.sh" "$LISTED" "[$st] ratchet lists the new gate script"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/scripts/check-extra.sh")
  OUT=$(cd "$R" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R" bash "$T/hk-$st/protect-files.sh" 2>&1)
  has "gate script or runner the ratchet guards" "$OUT" "[$st] protect-files guards the new gate script"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/scripts/not-a-gate.sh")
  OUT=$(cd "$R" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R" bash "$T/hk-$st/protect-files.sh" 2>&1)
  check "" "$OUT" "[$st] protect-files lets an unrelated script through"
done

# protect-files run from a subdirectory still reads the guarded set of the repository top level.
for st in ts py; do
  R="$T/guard-$st"
  mkdir -p "$R/pkg"
  # The hook takes the project root with pwd -P after it changes into CLAUDE_PROJECT_DIR; a file path outside the project folder is matched as written. macOS puts $TMPDIR under the /var symlink, so hand the hook the physical path.
  RP=$(cd "$R" && pwd -P)
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$RP/scripts/check-extra.sh")
  OUT=$(cd "$R/pkg" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R/pkg" bash "$T/hk-$st/protect-files.sh" 2>&1)
  has "gate script or runner the ratchet guards" "$OUT" "[$st] protect-files from a subdirectory guards the gate script"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$RP/scripts/not-a-gate.sh")
  OUT=$(cd "$R/pkg" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R/pkg" bash "$T/hk-$st/protect-files.sh" 2>&1)
  check "" "$OUT" "[$st] protect-files from a subdirectory lets an unrelated script through"
done

# a Node hook-manager file is guarded: protect-files asks before an edit.
for st in ts py; do
  R="$T/guard-$st"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/.husky/pre-commit")
  OUT=$(cd "$R" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R" bash "$T/hk-$st/protect-files.sh" 2>&1)
  has "git-hook script" "$OUT" "[$st] protect-files asks before editing a hook-manager file"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/src/app.ts")
  OUT=$(cd "$R" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R" bash "$T/hk-$st/protect-files.sh" 2>&1)
  check "" "$OUT" "[$st] protect-files lets a source file through next to a hook-manager folder"
done

# no second list: the three consumers name no gate script of their own.
RAT="$HK/template/scripts/gate-ratchet.sh"
KOF=$(awk '/^kind_of\(\)/,/^}/' "$RAT")
for n in check-docs check-supply-chain check-workflows check-env-example check-dockerfile check-workarounds; do
  case "$KOF" in *"$n"*) bad "kind_of lists $n by hand" ;; *) ok ;; esac
done
if grep -q 'enforcers=' "$HK/template/.claude/ci-gates.sh"; then bad "ci-gates.sh keeps an enforcers list"; else ok; fi
if grep -Eq '[(](guard|budget|ci|gates|hosts)[|]' "$HK/template/.claude/ci-gates.sh"; then bad "ci-gates.sh keeps a list of enforced kinds"; else ok; fi
if grep -Eq '[(](guard|budget|ci|gates|hosts)[|]|[.]claude/hooks/|check-[a-z-]+[.]sh' "$HK/template/.claude/verify-harness.sh"; then bad "verify-harness.sh keeps a list of guarded paths"; else ok; fi
if grep -q -- '--list-guarded' "$HK/template/.claude/ci-gates.sh" && grep -q -- '--list-guarded' "$HK/template/.claude/verify-harness.sh"; then ok; else bad "ci-gates.sh and verify-harness.sh do not both read --list-guarded"; fi
for st in ts py; do
  if grep -Eq 'scripts/(check-[a-z-]+|test-budget)[.|]' "$T/hk-$st/protect-files.sh"; then bad "[$st] protect-files keeps a list of gate scripts"; else ok; fi
done

# ---- pipefail readers: every match test that used to read a pipe is fed input far past one pipe buffer, with the match first and with no match.
big=$(printf 'padding %.0s' {1..30000})
check 1 "$([ "${#big}" -gt 200000 ] && echo 1 || echo 0)" "padding string is over 200 KB"

# check-workarounds covered_source is lint-only: its reader ends the pipe but nothing reads the pipeline status, so the old code answers the same. This case is a named clean control that the awk rewrite keeps the answer.
newrepo wa-bigtree
g checkout -q main
mkdir -p "$R/zzz"
for ((i = 0; i < 3000; i++)); do printf 'x\n' > "$R/zzz/file-$i-padding-padding-padding-padding.txt"; done
g add -A
g commit -q -m bulk
g checkout -q -B work main
g rm -q test/add.test.ts
g commit -q -m "drop covering test"
runwa
check 1 "$RC" "control: check-workarounds flags a deleted test with the source first in a big tree ($OUT)"
has "removed test: test/add.test.ts (covers src/add.ts)" "$OUT" "big tree: names the covered source"

# Test files in the diff: one has no test call left, one keeps its test.
newrepo wa-count
printf '// nothing left here\n' > "$R/test/add.test.ts"
printf 'from src.calc import add\n\n\ndef test_add():\n    assert add(1, 3) == 4\n' > "$R/test/test_calc.py"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "wa-count: a test file without a test call is flagged ($OUT)"
has "removed test: test/add.test.ts (no test call left in the file)" "$OUT" "wa-count: names the emptied test file"
hasnt "test_calc.py" "$OUT" "wa-count: the test file that keeps a test is not flagged"


newrepo cm-hooks
{ printf 'Merge '; printf '%s' "$big"; printf '\n'; } > "$T/cm-merge.txt"
OUT=$(clean bash "$SH/.lefthook/commit-msg.sh" "$T/cm-merge.txt" 2>&1)
check 0 "$?" "commit-msg accepts a 200 KB merge subject"
{ printf 'feat: '; printf '%s' "$big"; printf '\n'; } > "$T/cm-long.txt"
OUT=$(clean bash "$SH/.lefthook/commit-msg.sh" "$T/cm-long.txt" 2>&1)
check 1 "$?" "commit-msg rejects a 200 KB conventional subject"
{ printf 'feat(a): '; printf 'y%.0s' {1..100}; printf '\n'; } > "$T/cm-ok.txt"
OUT=$(clean bash "$SH/.lefthook/commit-msg.sh" "$T/cm-ok.txt" 2>&1)
check 0 "$?" "commit-msg accepts a 100 character description"
{ printf 'Merge'; printf '\n'; } > "$T/cm-bare.txt"
OUT=$(clean bash "$SH/.lefthook/commit-msg.sh" "$T/cm-bare.txt" 2>&1)
check 1 "$?" "commit-msg rejects a subject that only starts like a merge"

# seed_comments_gate: the files the merged comments gate needs in the repo at $R: the narration patterns, check-comments.sh, both readers and lib.sh (newrepo copies lib.sh).
seed_comments_gate() {
  cp "$SH/.claude/comment-hygiene-patterns.txt" "$R/.claude/"
  cp "$SH/scripts/check-comments.sh" "$SH/scripts/check-comments.py" "$SH/scripts/check-comments.mjs" "$R/scripts/"
}
newrepo cg-comment
g checkout -q main
seed_comments_gate
g add -A
g commit -q -m patterns
g checkout -q -B work main
printf '// %s\n' "Added $big" > "$R/src/a.ts"
g add -A
g commit -q -m work
g update-ref refs/remotes/origin/main main
OUT=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh comments main 2>&1)
check 1 "$?" "comments gate flags a marker comment of 200 KB ($(printf '%s' "$OUT" | tail -c 300))"
has "src/a.ts:" "$OUT" "comments gate names the file with the 200 KB marker comment"
newrepo cg-comment-none
g checkout -q main
seed_comments_gate
g add -A
g commit -q -m patterns
g checkout -q -B work main
printf '// %s\n' "plain words $big" > "$R/src/a.ts"
g add -A
g commit -q -m work
g update-ref refs/remotes/origin/main main
OUT2=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh comments main 2>&1)
RC2=$?
# The 200 KB line breaks the 120-character shape rule, so the gate fails; the narration scan must still read it and name no marker.
check 1 "$RC2" "comments gate fails a 200 KB comment on the length rule alone ($(printf '%s' "$OUT2" | tail -c 300))"
has "comments/length" "$OUT2" "comments gate names the length rule for the 200 KB comment"
hasnt "Change-narration" "$OUT2" "comments gate reads a 200 KB comment with no marker and flags no narration"

# The comments gate carries the change-narration check the pre-commit comment-hygiene block used to warn about.
newrepo cg-narration
g checkout -q main
seed_comments_gate
g add -A
g commit -q -m patterns
g checkout -q -B work main
mkdir -p "$R/src"
printf '// Added a helper for the old flow\n// fine and plain\n' > "$R/src/a.ts"
printf '# removed the retry\n' > "$R/src/b.py"
printf '// Moved the thing\n' > "$R/src/sp ace.mjs"
g add -A
g commit -q -m work
g update-ref refs/remotes/origin/main main
OUT=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh comments main 2>&1)
check 1 "$?" "comments gate fails on change-narration comments"
has "  - src/a.ts: Added a helper for the old flow" "$OUT" "comments gate flags a marker comment"
has "  - src/b.py: removed the retry" "$OUT" "comments gate flags a python marker"
has "  - src/sp ace.mjs: Moved the thing" "$OUT" "comments gate flags a file with a space in its name"
hasnt "fine and plain" "$OUT" "comments gate leaves a plain comment alone"

# A checker error in check-comments.sh gives exit 2 and says so; a clean run still gives 0.
newrepo cg-comment-err
g checkout -q main
seed_comments_gate
g add -A
g commit -q -m patterns
g checkout -q -B work main
printf '%s\n' '#!/usr/bin/env bash' 'echo "check-comments: boom" >&2' 'exit 2' > "$R/scripts/check-comments.sh"
printf '// plain words\n' > "$R/src/a.ts"
g add -A
g commit -q -m work
g update-ref refs/remotes/origin/main main
OUT=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh comments main 2>&1)
check 2 "$?" "comments gate exits 2 when check-comments.sh hits a checker error ($(printf '%s' "$OUT" | tail -c 200))"
has "checker error" "$OUT" "comments gate says it was a checker error"

# ---- ci-gates.sh: a renamed file is judged by the lines it changes (diffcover and comments).
# rn_repo <name>: a repo whose base holds src/big.ts, src/big.py (ten code lines each) and src/noted.ts (a narration comment).
rn_repo() {
  newrepo "$1"
  g checkout -q main
  seed_comments_gate
  for n in 1 2 3 4 5 6 7 8 9 10; do
    echo "export const v$n = $n;" >> "$R/src/big.ts"
    echo "v$n = $n" >> "$R/src/big.py"
  done
  { echo '// Added a helper for the old flow'; cat "$R/src/big.ts"; } > "$R/src/noted.ts"
  g add -A
  g commit -q -m big
  g checkout -q -B work main
}
rn_run() { # rn_run <gate>: commit the work tree, then run the gate against main with an empty coverage report
  g add -A
  g commit -q -m work
  g update-ref refs/remotes/origin/main main
  printf '%s\n' "$EMPTYREP" > "$R/fake-dc.txt"
  [ "${NO_REPORT:-}" = 1 ] || cov_report
  OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh "$1" refs/heads/main 2>&1); RC=$?
}

rn_repo rn-pure
g mv src/big.ts src/app.ts
g mv src/big.py "src/sp ace.py"
rn_run diffcover
check 0 "$RC" "diffcover passes a pure rename ($OUT)"
has "no source file changed that needs coverage" "$OUT" "diffcover pure rename says why it skips"

rn_repo rn-config
g config diff.renames false
g mv src/big.ts src/app.ts
rn_run diffcover
check 0 "$RC" "diffcover passes a pure rename with diff.renames=false ($OUT)"

rn_repo rn-add
g mv src/big.ts src/app.ts
echo 'export const extra = 11;' >> "$R/src/app.ts"
rn_run diffcover
check 1 "$RC" "diffcover fails a rename with a new uncovered line"
has "src/app.ts" "$OUT" "diffcover names the renamed file with a new line"

rn_repo rn-edit
g mv src/big.py src/app.py
sed 's/^v5 = 5$/v5 = 50/' "$R/src/app.py" > "$R/x" && mv "$R/x" "$R/src/app.py"
rn_run diffcover
check 1 "$RC" "diffcover fails a rename with an edited line"
has "src/app.py" "$OUT" "diffcover names the renamed file with an edited line"

rn_repo rn-comment
g mv src/big.py src/app.py
echo '# explains the values' >> "$R/src/app.py"
rn_run diffcover
check 0 "$RC" "diffcover judges only the edited lines of a renamed file: a comment-only edit passes ($OUT)"

rn_repo rn-new
g mv src/big.ts src/app.ts
echo 'export const fresh = 1;' > "$R/src/fresh.ts"
rn_run diffcover
check 1 "$RC" "diffcover still fails a new uncovered file next to a rename"
has "src/fresh.ts" "$OUT" "diffcover names the new file"
hasnt "src/app.ts" "$OUT" "diffcover does not name the pure rename"

rn_repo rn-cg-pure
g mv src/noted.ts src/kept.ts
rn_run comments
hasnt "Change-narration" "$OUT" "comments gate does not read a pure rename as new comments"
check 0 "$RC" "comments gate passes a pure rename ($OUT)"

rn_repo rn-cg-edit
g mv src/noted.ts src/kept.ts
echo '// Moved the thing' >> "$R/src/kept.ts"
rn_run comments
check 1 "$RC" "comments gate flags a narration comment added to a renamed file"
has "src/kept.ts: Moved the thing" "$OUT" "comments gate names the added comment"
hasnt "Added a helper" "$OUT" "comments gate leaves the unchanged comment of a renamed file alone"

# A move into a judged path from an unjudged one counts every line as changed.
rn_repo rn-into-src
g checkout -q main
mkdir -p "$R/lib"; g mv src/big.ts lib/x.ts; g commit -q -m lib
g checkout -q -B work main
g mv lib/x.ts src/x.ts
rn_run diffcover
check 1 "$RC" "diffcover fails a move from lib/ into src/ with no tests ($OUT)"
has "src/x.ts" "$OUT" "diffcover names the file moved into src/"

rn_repo rn-test-into-src
g mv src/big.ts src/big.test.ts; g commit -q -m as-test; g update-ref refs/heads/main HEAD
g mv src/big.test.ts src/big.ts
rn_run diffcover
check 1 "$RC" "diffcover fails a test file renamed to a source file ($OUT)"

rn_repo rn-excluded
printf 'export default { test: { coverage: { exclude: ["src/gen/**"] } } };\n' > "$R/vitest.config.ts"
mkdir -p "$R/src/gen"; g mv src/big.ts src/gen/x.ts; g add -A; g commit -q -m gen; g update-ref refs/heads/main HEAD
g mv src/gen/x.ts src/x.ts
rn_run diffcover
check 1 "$RC" "diffcover fails a move out of a coverage-excluded folder ($OUT)"

rn_repo rn-cg-into
g mv src/noted.ts noted.txt; g commit -q -m txt; g update-ref refs/heads/main HEAD
g mv noted.txt src/noted.ts
rn_run comments
check 1 "$RC" "comments gate judges a file moved in from an unjudged path ($OUT)"
has "src/noted.ts: Added a helper" "$OUT" "comments gate names the moved-in comment"

# A non-ASCII path is judged.
rn_repo rn-utf8
echo 'export const e = 1;' > "$R/src/é.ts"
rn_run diffcover
check 1 "$RC" "diffcover fails a new uncovered non-ASCII file ($OUT)"
has "src/é.ts" "$OUT" "diffcover names the non-ASCII file"

# A moved-in file is judged against the coverage report itself: diff-cover reads it as a rename and reports no line.
cov_run() { # cov_run <report path> <source root> [<file> <hits>]...: commit the work tree, write a cobertura report, then run diffcover as CI leaves it
  local report=$1 src=$2
  shift 2
  g add -A
  g commit -q -m work
  g update-ref refs/remotes/origin/main main
  mkdir -p "$R/coverage"
  { printf '<coverage><sources><source>%s</source></sources><packages><package><classes>\n' "$src"
    while [ $# -gt 0 ]; do printf '<class filename="%s"><lines><line number="1" hits="%s"/></lines></class>\n' "$1" "$2"; shift 2; done
    echo '</classes></package></packages></coverage>'; } > "$R/$report"
  OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?
}
TSREP=coverage/cobertura-coverage.xml
NOLINES="No lines with coverage information in this diff."
into_src() { # into_src <name> <diff-cover output>: lib/x.ts on the base, moved to src/x.ts on the branch
  rn_repo "$1"
  g checkout -q main
  mkdir -p "$R/lib"; g mv src/big.ts lib/x.ts; g commit -q -m lib
  g checkout -q -B work main
  g mv lib/x.ts src/x.ts
  echo "$2" > "$R/fake-dc.txt"
}

into_src rn-into-tested "$NOLINES"
cov_run "$TSREP" "$R" src/x.ts 3
check 0 "$RC" "diffcover passes a moved-in file that the tests cover ($OUT)"

into_src rn-into-untested "$NOLINES"
cov_run "$TSREP" "$R" src/x.ts 0
check 1 "$RC" "diffcover fails a moved-in file with no covered line ($OUT)"
has "src/x.ts has 0 of 1 lines covered" "$OUT" "diffcover names the uncovered moved-in file"

into_src rn-into-mixed "Total: 1 line, Coverage: 100%"
echo 'export const more = 2;' >> "$R/src/add.ts"
cov_run "$TSREP" "$R" src/x.ts 0 src/add.ts 1
check 1 "$RC" "diffcover fails an untested moved-in file next to a covered edit ($OUT)"
has "src/x.ts has 0 of 1 lines covered" "$OUT" "diffcover names the untested moved-in file next to a covered edit"

into_src rn-into-absent "Total: 1 line, Coverage: 100%"
cov_run "$TSREP" "$R" other/src/x.ts 1
check 1 "$RC" "diffcover fails a moved-in file that the report does not hold ($OUT)"
has "src/x.ts is not in" "$OUT" "diffcover says the moved-in file is not in the report"

rn_repo rn-into-noreport
g checkout -q main
mkdir -p "$R/lib"; g mv src/big.ts lib/x.ts; g commit -q -m lib
g checkout -q -B work main
g mv lib/x.ts src/x.ts
NO_REPORT=1 rn_run diffcover
check 1 "$RC" "diffcover fails a moved-in file when there is no coverage report ($OUT)"
has "$TSREP is missing" "$OUT" "diffcover says the coverage report of a moved-in file is missing"

rn_repo rn-into-py
g checkout -q main
mkdir -p "$R/lib"; g mv src/big.py lib/m.py; g commit -q -m lib
g checkout -q -B work main
g mv lib/m.py src/m.py
touch "$R/pyproject.toml"
echo "$NOLINES" > "$R/fake-dc.txt"
cov_run coverage.xml "$R/src" m.py 1
check 0 "$RC" "diffcover reads a report whose file names are relative to a source root ($OUT)"

# The comment shape rules judge a file moved in from an unjudged path as new.
for from in noted.txt dist/t.ts src/components/ui/t.ts migrations/t.ts; do
  rn_repo "rn-shape-${from//\//-}"
  g checkout -q main
  mkdir -p "$R/$(dirname "$from")"
  echo 'export const t = 1; // trailing note' > "$R/$from"
  g add -A -f; g commit -q -m from
  g checkout -q -B work main
  g mv "$from" src/t.ts
  rn_run comments
  check 1 "$RC" "comments gate applies the shape rules to a file moved in from $from ($OUT)"
  has "src/t.ts" "$OUT" "comments gate names the file moved in from $from"
done
rn_repo rn-shape-inside
g checkout -q main
echo 'export const t = 1; // trailing note' > "$R/src/t.ts"
g add -A; g commit -q -m from
g checkout -q -B work main
g mv src/t.ts src/u.ts
rn_run comments
check 0 "$RC" "comments gate leaves the shape of a pure rename between judged paths alone ($OUT)"

# The changelog gate sees a non-ASCII source file.
rn_repo cl-utf8
echo 'export const e = 1;' > "$R/src/é.ts"
rn_run changelog
check 1 "$RC" "changelog gate asks for an entry when only a non-ASCII file changed ($OUT)"

# A git failure while listing the renames fails the gate.
for gate in diffcover comments; do
  rn_repo "rn-gitfail-$gate"
  g mv src/big.ts src/app.ts
  rn_run "$gate"
  check 0 "$RC" "$gate control passes before the rename listing fails ($OUT)"
  OUT=$(cd "$R" && clean env PATH="$T/git-stub:$PATH" REAL_GIT="$(command -v git)" GIT_FAIL_ON=--diff-filter=R /bin/bash .claude/ci-gates.sh "$gate" refs/heads/main 2>&1); RC=$?
  check "$([ "$gate" = comments ] && echo 2 || echo 1)" "$RC" "$gate fails when the renames cannot be listed ($OUT)"
  has "simulated git failure" "$OUT" "$gate shows the git error"
done

# ---- ci-gates.sh deps: a uv.lock that lists no dependency does not stand in for requirements*.txt.
mkdir -p "$T/pa-bin"
cat > "$T/pa-bin/uv" <<'STUB'
#!/usr/bin/env bash
echo "uv $*" >> "$PA_LOG"
grep -q '^version = ' uv.lock || { echo "error: Failed to parse uv.lock" >&2; exit 2; }
while [ $# -gt 0 ]; do [ "$1" != -o ] || echo "a==1" > "$2"; shift; done
STUB
cat > "$T/pa-bin/pipx" <<'STUB'
#!/usr/bin/env bash
echo "pipx $*" >> "$PA_LOG"
echo '{"dependencies":[{"name":"a","version":"1","vulns":[]}]}'
STUB
chmod +x "$T/pa-bin/uv" "$T/pa-bin/pipx"
pa_repo() { newrepo "$1"; : > "$R/.pa.log"; }
pa_run() { OUT=$(cd "$R" && clean env PATH="$T/pa-bin:$PATH" PA_LOG="$R/.pa.log" /bin/bash .claude/ci-gates.sh deps 2>&1); RC=$?; LOG=$(cat "$R/.pa.log"); }
HEADLOCK='version = 1
revision = 3
requires-python = ">=3.12"'
ROOTLOCK="$HEADLOCK

[[package]]
name = \"x\"
version = \"0\"
source = { virtual = \".\" }"
DEPLOCK="$ROOTLOCK

[[package]]
name = \"a\"
version = \"1\"
source = { registry = \"https://pypi.org/simple\" }"

for kind in empty rootonly noproject; do
  pa_repo "pa-$kind"
  case "$kind" in
    empty) : > "$R/uv.lock" ;;
    rootonly) printf '[project]\nname = "x"\n' > "$R/pyproject.toml"; printf '%s\n' "$ROOTLOCK" > "$R/uv.lock" ;;
    noproject) printf '[tool.ruff]\n' > "$R/pyproject.toml"; printf '%s\n' "$HEADLOCK" > "$R/uv.lock" ;;
  esac
  echo 'a==1' > "$R/requirements.txt"
  pa_run
  check 0 "$RC" "deps with a $kind uv.lock audits requirements.txt ($OUT)"
  has "-r requirements.txt" "$LOG" "deps with a $kind uv.lock runs pip-audit on requirements.txt"
  hasnt "uv export" "$LOG" "deps with a $kind uv.lock does not export it"
  has "uv.lock lists no dependency" "$OUT" "deps with a $kind uv.lock says it was passed over"
done

# A lock that is neither empty nor a whole lock with a version header goes to uv export, never past it.
n=0
for lock in 'not a lock' 'version = 1

[[pack' 'version = 1

[[package]]
name = "a"' '<<<<<<< ours'; do
  pa_repo "pa-corrupt$((++n))"
  printf '%s\n' "$lock" > "$R/uv.lock"
  echo 'a==1' > "$R/requirements.txt"
  pa_run
  has "uv export" "$LOG" "deps sends corrupt uv.lock $n to uv export"
  hasnt "uv.lock lists no dependency" "$OUT" "deps never passes over corrupt uv.lock $n"
done

# A lock cut off at a line boundary or inside a line is judged.
pa_cut() { # pa_cut <name> <label> <lock bytes>
  pa_repo "pa-cut-$1"
  printf '[project]\nname = "x"\n' > "$R/pyproject.toml"
  printf '%s' "$3" > "$R/uv.lock"
  echo 'a==1' > "$R/requirements.txt"
  pa_run
  has "uv export" "$LOG" "deps judges $2"
  hasnt "uv.lock lists no dependency" "$OUT" "deps never passes over $2"
}
nl='
'
pa_cut version "a lock with only the version line" "version = 1$nl"
pa_cut head "a lock cut before the project package" "$HEADLOCK$nl"
pa_cut midline "a lock cut inside its last line" "$ROOTLOCK"
pa_cut deps "a lock whose project lists dependencies but holds no other package" "$ROOTLOCK${nl}dependencies = [$nl    { name = \"a\" },$nl]$nl"

pa_repo pa-devonly
: > "$R/uv.lock"
echo 'a==1' > "$R/requirements-dev.txt"
pa_run
check 1 "$RC" "deps with an empty uv.lock and only requirements-dev.txt fails"
has "uv export" "$LOG" "deps does not pass over uv.lock for a dev-only requirements file"

pa_repo pa-real
printf '%s\n' "$DEPLOCK" > "$R/uv.lock"
echo 'a==1' > "$R/requirements.txt"
pa_run
check 0 "$RC" "deps with a real uv.lock passes ($OUT)"
has "uv export" "$LOG" "deps still exports a real uv.lock"
has "-r requirements.txt" "$LOG" "deps still audits requirements.txt next to a real uv.lock"

pa_repo pa-none
pa_run
check 1 "$RC" "deps with neither file fails"
has "no lockfile found" "$OUT" "deps with neither file says so"

pa_repo pa-emptyonly
: > "$R/uv.lock"
pa_run
check 1 "$RC" "deps with only an empty uv.lock still fails"
has "uv export" "$LOG" "deps with only an empty uv.lock still tries to export it"

# ---- ci-gates ratchet: an unreadable-config finding past one pipe buffer cannot be waived by the label.
# stub_ratchet <first line>: a repo whose merge-base ratchet prints that line, then 12,000 detail lines, and exits 1.
stub_ratchet() {
  newrepo "$1"
  printf '%s\n' '#!/usr/bin/env bash' "if [ \"\${1:-}\" = \"--list-guarded\" ]; then printf \"gate\\tsome-file\\t0\\n\"; exit 0; fi" "echo \"$2\"" "for ((i = 0; i < 12000; i++)); do echo \"detail line \$i padding padding padding\"; done" 'exit 1' > "$R/scripts/gate-ratchet.sh"
  g add -A
  g commit -q -m "stub ratchet"
  g update-ref refs/remotes/origin/main HEAD
  g checkout -q -b pr
  printf 'x\n' >> "$R/src/add.ts"
  g commit -q -am change
  OUT=$(cd "$R" && clean env LABELS="allow-gate-change" bash .claude/ci-gates.sh ratchet main 2>&1)
  RC=$?
}
stub_ratchet cg-ratchet-unreadable "UNREADABLE some.cfg: cannot parse"
check 1 "$RC" "ratchet gate: label does not waive a 200 KB unreadable finding ($(printf '%s' "$OUT" | tail -c 300))"
has "cannot waive an unreadable config" "$OUT" "ratchet gate: says the unreadable finding is not waivable"
stub_ratchet cg-ratchet-weakened "WEAKENED some.cfg: was 1, now 2"
check 0 "$RC" "ratchet gate: label still waives a big weakened-only finding ($(printf '%s' "$OUT" | tail -c 300))"

# ---- every seeded shell script is syntactically valid for /bin/bash (bash -n proves syntax only, not the 3.2 rule below).
parsed=0
seeded_shell() {
  find "$REPO_ROOT/skills/scaffold" -type f -not -name '*.md' -not -path '*/node_modules/*' | while IFS= read -r f; do
    case "$f" in *.sh | *.envsh) printf '%s\n' "$f" ;; *) if grep -qE '^#!.*(bash|/sh)' <<< "$(head -n 1 "$f")"; then printf '%s\n' "$f"; fi ;; esac
  done
}
while IFS= read -r f; do
  parsed=$((parsed + 1))
  if err=$(/bin/bash -n "$f" 2>&1); then ok; else bad "/bin/bash cannot parse ${f#"$REPO_ROOT"/}: $err"; fi
done < <(seeded_shell)
if [ "$parsed" -ge 40 ]; then ok; else bad "bash parse check found only $parsed seeded shell scripts"; fi

# ---- bash 3.2 (macOS /bin/bash) cannot parse a case statement opened inside $( ... ) unless its patterns start with "(";
# bash -n on a newer bash accepts it, so this static guard is what fails on Linux. Line numbers of offenders are printed.
cat > "$T/case-in-subst.awk" <<'AWKEOF'
# Substitution depth is kept across lines until the matching ")"; a ")" that closes a case pattern, quoted text included, is not a closer.
# Prints the line of every `case ... in` opened inside $( ... ) whose first pattern has no leading "(": bash 3.2 cannot parse that.
function judge(rest) {
  if (rest ~ /^[ \t]*\(/) return
  if (rest ~ /^[ \t]*$/) { pending = NR; return }
  print NR
}
{
  if (heredoc != "") { t = $0; sub(/^\t+/, "", t); if (t == heredoc) heredoc = ""; next }
  if (pending && $0 !~ /^[ \t]*$/) { if ($0 !~ /^[ \t]*\(/) print pending; pending = 0 }
  line = $0
  if (!sq && !dq && line ~ /^[ \t]*#/) next
  if (!sq && !dq && match(line, /<<-?[ \t]*["']?[A-Za-z_][A-Za-z0-9_]*["']?/)) {
    heredoc = substr(line, RSTART, RLENGTH); sub(/^<<-?[ \t]*["']?/, "", heredoc); sub(/["']$/, "", heredoc)
  }
  n = length(line)
  for (i = 1; i <= n; i++) {
    c = substr(line, i, 1)
    if (c == "\\" && !sq) { i++; continue }
    if (sq) { if (c == "'") sq = 0; continue }
    if (c == "'" && !dq) { sq = 1; continue }
    if (c == "\"") { dq = !dq; continue }
    if (c == "$" && substr(line, i + 1, 1) == "(" && substr(line, i + 2, 1) != "(") { depth++; saved[depth] = dq; dq = 0; kind[depth] = 1; i++; continue }
    if (dq) continue
    if (depth > 0 && c == "(") {
      if (incase > 0 && substr(line, 1, i - 1) ~ /(^|;;|;&|[ \t]in)[ \t]*$/) continue
      depth++; kind[depth] = 0; saved[depth] = 0; continue
    }
    if (depth > 0 && c == ")") {
      pre = substr(line, 1, i - 1)
      if (incase > 0 && pre ~ /(^|;;|;&|[ \t]in)[ \t]*\(?([^ \t();"'"'"']|"[^"]*"|'"'"'[^'"'"']*'"'"')+$/) continue
      dq = saved[depth]; depth--; continue
    }
    if (depth > 0 && incase > 0 && c == "e" && substr(line, i, 4) == "esac" && (i == 1 || substr(line, i - 1, 1) !~ /[A-Za-z0-9_-]/) && substr(line, i + 4, 1) !~ /[A-Za-z0-9_]/) { incase--; i += 3; continue }
    if (depth > 0 && c == "c" && (i == 1 || substr(line, i - 1, 1) !~ /[A-Za-z0-9_-]/)) {
      rest = substr(line, i)
      if (match(rest, /^case +[^ ]+ +in( |$)/)) { incase++; judge(substr(rest, RLENGTH + 1)); i += RLENGTH - 1; continue }
    }
  }
}
AWKEOF
case_in_subst() { awk -f "$T/case-in-subst.awk" "$1"; }
cat > "$T/plant-bad.sh" <<'PLANT'
v=$(case "$f" in *.py) echo 1 ;; *) echo 0 ;; esac)
PLANT
cat > "$T/plant-ok.sh" <<'PLANT'
v=$(case "$f" in (*.py) echo 1 ;; (*) echo 0 ;; esac)
case "$f" in *.py) echo 1 ;; esac
w=$(
  case "$f" in
    (*.py) echo 1 ;;
  esac
)
PLANT
cat > "$T/plant-bad-multiline.sh" <<'PLANT'
v=$(
  case "$f" in
    *.py) echo 1 ;;
  esac
)
PLANT
cat > "$T/plant-bad-later.sh" <<'PLANT'
v=$(
  cd x
  case "$f" in
    *.py) echo a ;;
  esac
)
PLANT
cat > "$T/plant-quoted-space.sh" <<'PLANT'
v=$(
  case "$f" in
    ("a b") echo 1 ;;
  esac
  case "$g" in
    *.py) echo 2 ;;
  esac
)
PLANT
cat > "$T/plant-quoted-plain.sh" <<'PLANT'
v=$(
  case "$f" in
    ("ab") echo 1 ;;
  esac
  case "$g" in
    *.py) echo 2 ;;
  esac
)
PLANT
cat > "$T/plant-main.sh" <<'PLANT'
if git diff -U0 "$base"...HEAD -- "$f" | awk -v py="$(case "$f" in *.py) echo 1 ;; *) echo 0 ;; esac)" '{ print }'; then :; fi
PLANT
check "1" "$(case_in_subst "$T/plant-bad.sh")" "case-in-substitution guard flags a case opened inside \$( ... )"
check "2" "$(case_in_subst "$T/plant-bad-multiline.sh")" "case-in-substitution guard flags a case with unparenthesised patterns on the next line"
check "3" "$(case_in_subst "$T/plant-bad-later.sh")" "case-in-substitution guard flags a case on a later line of a multi-line substitution"
check "5" "$(case_in_subst "$T/plant-quoted-space.sh")" "case-in-substitution guard keeps its depth past a quoted pattern holding a space and flags the later case"
check "5" "$(case_in_subst "$T/plant-quoted-plain.sh")" "case-in-substitution guard control: the same shape with a quoted pattern without a space flags the later case"
check "" "$(case_in_subst "$T/plant-ok.sh")" "case-in-substitution guard passes parenthesised patterns and a top-level case"
offenders=
while IFS= read -r f; do
  lines=$(case_in_subst "$f" | tr '\n' ' ')
  if [ -n "$lines" ]; then offenders="$offenders ${f#"$REPO_ROOT"/}:${lines% }"; fi
done < <(seeded_shell)
check "" "$offenders" "no seeded shell script opens a case inside \$( ... ) (bash 3.2 cannot parse it)"
check "1" "$(case_in_subst "$T/plant-main.sh")" "case-in-substitution guard flags the construct the broken origin/main ci-gates.sh held (a case inside a command substitution in an awk -v argument)"

# ---- the baseline: ci-gates.sh workflows and dockerfile read .claude/gate-baseline.txt through scripts/gate-baselined.sh.
# bl_repo <name> <gate>: a repo whose check script prints two findings; sets R.
bl_repo() {
  newrepo "$1"
  mkdir -p "$R/.github/workflows"
  : > "$R/.github/workflows/ci.yml"
  printf 'FROM scratch\n' > "$R/Dockerfile"
  printf '#!/usr/bin/env bash\necho "%s:3: Pin the base image" >&2\necho "%s:9: Add a USER" >&2\nexit 1\n' "$2" "$2" > "$R/scripts/check-$3.sh"
}
# A hadolint stub on PATH: these probes test the baseline, not the download, and the stub keeps ci-gates.sh dockerfile off the network.
mkdir -p "$T/bl-hl"; printf '#!/bin/sh\nexit 0\n' > "$T/bl-hl/hadolint"; chmod +x "$T/bl-hl/hadolint"
bl_gate() { OUT=$(cd "$R" && PATH="$T/bl-hl:$PATH" clean bash .claude/ci-gates.sh "$1" 2>&1); RC=$?; }
for bg in workflows dockerfile; do
  bl_repo "bl-$bg" "x/$bg.yml" "$bg"
  bl_gate "$bg"
  check 1 "$RC" "$bg: no baseline file, the findings fail as before ($OUT)"
  PATH="$T/bl-hl:$PATH" bash "$R/scripts/gate-baseline.sh" -C "$R" run record "$bg" > /dev/null 2>&1
  check 2 "$(awk -F"\t" '!/^#/ { n += $3 } END { print n + 0 }' "$R/.claude/gate-baseline.txt")" "$bg: the baseline holds the two findings"
  bl_gate "$bg"
  check 0 "$RC" "$bg: recorded findings pass through ci-gates.sh ($OUT)"
  printf '#!/usr/bin/env bash\necho "x/%s.yml:3: Pin the base image" >&2\necho "x/%s.yml:9: Add a USER" >&2\necho "x/%s.yml:12: A new problem" >&2\nexit 1\n' "$bg" "$bg" "$bg" > "$R/scripts/check-$bg.sh"
  bl_gate "$bg"
  check 1 "$RC" "$bg: a new finding still fails with a baseline ($OUT)"
  has "A new problem" "$OUT" "$bg: the new finding is named"
  printf 'garbage\n' > "$R/.claude/gate-baseline.txt"
  bl_gate "$bg"
  check 1 "$RC" "$bg: an unreadable baseline fails the gate ($OUT)"
  rm -f "${R:?}/scripts/gate-baseline.sh"
  bl_gate "$bg"
  check 1 "$RC" "$bg: a baseline without its reader fails the gate ($OUT)"
done

# ---- base resolution: the explicit base, else origin/HEAD, origin/main or origin/master; no base fails closed.
echo "progress: base resolution"
BAD_PY=$'try:\n    pass\nexcept Exception:\n    pass  # noqa\n'
# baserepo <name>: commit 1 holds a violation, commit 2 is clean; the repo has no remote.
baserepo() {
  newrepo "$1"
  g checkout -q main
  g branch -q -D work
  printf '%s' "$BAD_PY" > "$R/src/old.py"
  g add -A
  g commit -q -m violation
  printf 'x = 1\n' > "$R/src/clean.py"
  g add -A
  g commit -q -m clean
}
runwa_arg() { OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh "$@" 2>&1); RC=$?; }
baserepo bs-none
runwa_arg
check 2 "$RC" "no argument and no remote-tracking base fails closed ($OUT)"
has "no base found" "$OUT" "no base: the gate says how to fix"
g update-ref refs/remotes/origin/main HEAD~2
runwa_arg
check 1 "$RC" "no argument: origin/main is the default base and the old violation is found ($OUT)"
has "src/old.py" "$OUT" "default base: the violation names its file"
g update-ref refs/remotes/origin/main HEAD~1
runwa_arg
check 0 "$RC" "control: the default base after the violation judges only the new commit ($OUT)"
runwa_arg origin/main
check 0 "$RC" "control: the explicit base origin/main judges only the new commit ($OUT)"
g update-ref -d refs/remotes/origin/main
g update-ref refs/remotes/origin/master HEAD~2
runwa_arg
check 1 "$RC" "no argument: origin/master is a default base ($OUT)"
g update-ref refs/remotes/origin/develop HEAD~1
runwa_arg origin/develop
check 0 "$RC" "an explicit base on another branch is used as given ($OUT)"
runwa_arg 'x;rm -rf'
check 2 "$RC" "a base that is not a ref name is refused ($OUT)"
runwa_arg --root
check 2 "$RC" "an option is not a base ($OUT)"


# ---- ci-gates.sh mutation (D1): dormant until the project lists the gate row and seeds its script.
newrepo mutation-dormant
printf 'export const mul = 1;\n' > "$R/src/mul.ts"
g add -A
g commit -q -m work
g update-ref refs/remotes/origin/main main
OUT=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh mutation main 2>&1)
check 1 "$?" "mutation gate refuses to run while gates.txt does not list it ($OUT)"
has "not listed" "$OUT" "mutation gate says it is not listed"
printf 'mutation|scripts/check-mutation-diff.sh|ci-gates.sh mutation\n' >> "$R/.claude/gates.txt"
g add -A
g commit -q -m "list the gate"
OUT=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh mutation main 2>&1)
check 1 "$?" "mutation gate fails when the listed gate has no script ($OUT)"
has "scripts/check-mutation-diff.sh is missing" "$OUT" "mutation gate names the missing script"

# ---- Next.js: the baselined type check runs `next typegen` first (a clean checkout has no .next/types), only for a Next project.
tg_repo() {
  newrepo "$1"
  mkdir -p "$R/node_modules/.bin" "$R/fakebin"
  # shellcheck disable=SC2016 # the fake next script body is literal text
  printf '#!/usr/bin/env bash\n[ "$1" = typegen ] && : > "$PWD/typegen.ran"\n' > "$R/node_modules/.bin/next"
  printf '#!/usr/bin/env bash\n[ -e typegen.ran ] || { echo "src/app/layout.tsx(1,1): error TS2304: Cannot find name LayoutProps." >&2; exit 2; }\nexit 0\n' > "$R/fakebin/tsc"
  chmod +x "$R/node_modules/.bin/next" "$R/fakebin/tsc"
}
tg_repo tg-next
echo 'export default {}' > "$R/next.config.ts"
OUT=$(cd "$R" && clean env PATH="$R/fakebin:$PATH" bash scripts/gate-baselined.sh types -- tsc --noEmit 2>&1)
check 0 "$?" "next project: typegen runs before tsc, so a clean checkout passes ($OUT)"
tg_repo tg-plain
OUT=$(cd "$R" && clean env PATH="$R/fakebin:$PATH" bash scripts/gate-baselined.sh types -- tsc --noEmit 2>&1)
check 2 "$?" "no next.config: typegen is not run ($OUT)"
echo "seeded-gates: $PASS passed, $FAIL failed, $SKIPPED skipped"
[[ "$FAIL" -eq 0 ]]
