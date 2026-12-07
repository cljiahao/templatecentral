#!/usr/bin/env bash
# scripts/seeded-gates.test.sh — behaviour tests for the seeded check-workarounds.sh, scan-secrets.sh and the ci-gates.sh nosonar and diffcover gates.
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
M_NOSONAR="NOSO""NAR"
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
check_marker src/a.py "x = 1  # $M_NOSONAR" 'NOSONAR'
check_marker src/a.ts '// eslint-disable-next-line no-console' 'eslint-disable'
check_marker src/a.ts '/* eslint-disable */' 'eslint-disable'
check_marker src/a.ts '// @ts-ignore' '@ts-ignore'
check_marker src/a.ts '// @ts-expect-error legacy' '@ts-expect-error'
check_marker src/a.ts '/* istanbul ignore next */' 'istanbul ignore'
check_marker src/a.ts '/* v8 ignore next */' 'v8 ignore'
check_marker src/a.ts "// $M_NOSONAR" 'NOSONAR'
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
check_marker test/a.test.ts "describe['skip']('later', () => {});" '.skip( / .skipIf( / .only('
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

# The ESLint rule that bans the word is not itself a marker.
newrepo eslintword
printf "const terms = ['%s'];\n" "$(printf '%s' "$M_NOSONAR" | tr '[:upper:]' '[:lower:]')" > "$R/src/terms.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "the word in a string, not a comment, passes the workaround scan"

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
printf "const a = qb.skip(10).take(5);\nconst b = opts.skip.length;\nconst y = fit(model);\nconst z = x.only(1);\n// never cast as any here\nconst s = 'see # noqa docs';\nconst t = \`as any \${a} @ts-ignore\`;\nconst r = /eslint-disable/.test(s);\n" > "$R/src/look2.ts"
printf "s = 'see # noqa docs'\n\"\"\"\n# noqa\npytest.mark.skip\n\"\"\"\nx = 1\n" > "$R/src/look2.py"
printf 'export const eslintOff = 1;\n// eslint-disable no-console\n' > "$R/eslint.config.mjs"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "other receivers, strings, template and regex text, docstrings and the root eslint config are not flagged"
has "no suppression markers added" "$OUT" "second lookalike control prints the success line"

# An added line that starts with two plus signs is content, not a file header.
newrepo plusplus
printf 'let i = 0;\n++ i;\n// @ts-ignore\n' > "$R/src/inc.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a marker after an added line that starts with ++ is still flagged"
has "src/inc.ts:3: @ts-ignore" "$OUT" "the marker is reported under its own file"

# A block comment carries state across lines, and a skip split from its receiver is still read.
newrepo multiline
printf '/*\n * see below\n * eslint-disable no-console\n */\nexport const q = 1;\n' > "$R/src/blk.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a marker on the continuation line of a block comment is flagged"
has "src/blk.ts:3: eslint-disable" "$OUT" "block comment continuation names its line"

newrepo chain
printf 'describe("a", () => {\n  it\n    .skip("later", () => {});\n});\n' > "$R/test/chain.test.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "a skip split from its receiver by a line break is flagged"
has "test/chain.test.ts:3: .skip( / .skipIf( / .only(" "$OUT" "split chain names the .skip line"

# ---- removed tests: renamed away, emptied, or kept with a test call
newrepo rename-out
g mv test/add.test.ts test/add.test.ts.disabled
g commit -q -m work
runwa
check 1 "$RC" "renaming a test file to a name no runner picks up is flagged"
has "removed test: test/add.test.ts (renamed to test/add.test.ts.disabled, a name no test runner picks up; covers src/add.ts)" "$OUT" "rename-out names old and new path and the source"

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

newrepo edited-test
printf 'import { add } from "../src/add";\nit("adds", () => add(1, 2));\nit("adds zero", () => add(0, 0));\n' > "$R/test/add.test.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "editing a test file that keeps its test calls passes"

# ---- fails closed when the base cannot be found
newrepo nobase
OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh origin/no-such-branch 2>&1)
RC=$?
check 1 "$RC" "an unknown base fails closed"
has "fetch-depth 0" "$OUT" "unknown base message says how to fix"

# ---- pre-push route: the base is the remote's own commit from the push list git hands the hook, never a local ref.
# Routes and the base each one uses: pre-push hook = --pre-push <remote> with stdin "<local ref> <local sha> <remote ref> <remote sha>"; an existing remote ref is judged against its remote sha (equal to the pushed sha: nothing to judge); a new remote ref is judged against the remote's HEAD (from ls-remote), nothing to judge when the remote already has the pushed commit; an empty remote judges the whole tree. CI = argument origin/<target>, freshly fetched. Local refs, reflogs and packed-refs are never proof.
Z=0000000000000000000000000000000000000000
# Progress: each case prints its label before it is judged.
pcheck() { echo "  case: ${3%% (*}"; check "$@"; }
phas() { echo "  case: ${3%% (*}"; has "$@"; }
phasnt() { echo "  case: ${3%% (*}"; hasnt "$@"; }
# wa_remote <name>: main holds many files with existing suppressions and is pushed to a bare remote; the checkout sits on branch work at the same tip.
wa_remote() {
  newrepo "$1"
  g checkout -q main
  local i
  for ((i = 0; i < 40; i++)); do printf '// eslint-disable-next-line\nconst a%s = 1 as any;\n// @ts-ignore\nx%s();\n' "$i" "$i" > "$R/src/legacy$i.ts"; done
  printf 'x = 1  # noqa\n' > "$R/src/legacy.py"
  g add -A
  g commit -q -m legacy
  git init -q --bare -b main "$T/$1.git"
  g remote add origin "$T/$1.git"
  g push -q origin main
  g fetch -q origin
  g checkout -q -B work main
}
# runpp <remote ref> <remote sha>: pre-push list for pushing HEAD, output in $OUT, status in $RC.
runpp() {
  runpp_tip "$(g rev-parse HEAD)" "$1" "$2"
}
# runpp_tip <pushed sha> <remote ref> <remote sha>: like runpp for any pushed commit; the push URL is resolved by the script.
runpp_tip() {
  OUT=$(cd "$R" && printf 'refs/heads/work %s %s %s\n' "$1" "$2" "$3" | clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
  RC=$?
}
add_marker() { printf '// @ts-ignore\nz();\n' > "$R/src/added.ts"; g add -A; g commit -q -m "add suppression"; }
echo "pre-push route: clean controls"
wa_remote pp-same
runpp refs/heads/work "$Z"
pcheck 0 "$RC" "new ref at a commit the remote already has: existing suppressions are not reported ($OUT)"
phasnt "eslint-disable" "$OUT" "new ref at a known commit: no existing marker is named"
runpp refs/heads/main "$(g rev-parse HEAD)"
pcheck 0 "$RC" "remote sha equals pushed sha: nothing to judge ($OUT)"
OUT=$(cd "$R" && printf 'refs/heads/gone %s refs/heads/gone %s\n' "$Z" "$(g rev-parse HEAD)" | clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 0 "$?" "a delete push has nothing to judge ($OUT)"

echo "pre-push route: an added suppression is refused"
wa_remote pp-added
add_marker
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "new ref ahead of the remote HEAD: the added suppression is refused ($OUT)"
phas "src/added.ts:1: @ts-ignore" "$OUT" "new ref: the added marker is named"
phasnt "legacy" "$OUT" "new ref: existing markers stay out"
runpp refs/heads/main "$(g rev-parse HEAD~1)"
pcheck 1 "$RC" "existing remote ref behind the pushed commit: the added suppression is refused ($OUT)"
phas "src/added.ts:1: @ts-ignore" "$OUT" "existing ref: the added marker is named"

echo "pre-push route: local ref forgeries do not open a bypass"
wa_remote pp-forged
add_marker
g update-ref -m "fetch: x" refs/remotes/origin/main HEAD
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "update-ref with a fetch subject: still refused ($OUT)"
phas "src/added.ts:1: @ts-ignore" "$OUT" "fetch-subject forgery: the marker is named"
g fetch -q . HEAD:refs/remotes/origin/main
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "git fetch . HEAD:refs/remotes/origin/main: still refused ($OUT)"
rm -f "$R/.git/logs/refs/remotes/origin/main"
g -c core.logAllRefUpdates=false update-ref refs/remotes/origin/main HEAD
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "deleted reflog and update-ref: still refused ($OUT)"
g update-ref refs/remotes/origin/HEAD HEAD 2> /dev/null
g update-ref "@{upstream}" HEAD 2> /dev/null
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "every local ref moved to HEAD: still refused ($OUT)"

echo "pre-push route: errors fail closed"
wa_remote pp-err
OUT=$(cd "$R" && printf '' | clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 1 "$?" "empty push list fails closed ($OUT)"
phas "use_stdin" "$OUT" "empty push list: the message names the hook setting"
phas "Everything up-to-date" "$OUT" "empty push list: the message says git sends it for a push with nothing to send"
OUT=$(cd "$R" && printf 'refs/heads/work abc refs/heads/work def\n' | clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 1 "$?" "a malformed line fails closed ($OUT)"
runpp refs/heads/main 1111111111111111111111111111111111111111
pcheck 1 "$RC" "a remote commit missing locally fails closed ($OUT)"
phas "git fetch origin" "$OUT" "missing remote commit: the message names git fetch"
g remote set-url origin "$T/pp-err-missing.git"
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "an unreadable remote fails closed ($OUT)"
phas "pass a base" "$OUT" "unreadable remote: the message names the base argument"
OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh --pre-push origin < /dev/null 2>&1)
pcheck 1 "$?" "no remote name fails closed when the push list is empty"

echo "pre-push route: first push to an empty remote judges the whole tree"
wa_remote pp-empty
git init -q --bare -b main "$T/pp-empty-new.git"
g remote set-url origin "$T/pp-empty-new.git"
runpp refs/heads/main "$Z"
pcheck 1 "$RC" "empty remote: the whole tree is judged ($OUT)"

echo "pre-push route: the push URL, not the fetch URL, is asked"
wa_remote pp-url
add_marker
git init -q --bare -b main "$T/pp-url-fake.git"
g push -q "$T/pp-url-fake.git" work
g remote set-url origin "$T/pp-url-fake.git"
g remote set-url --push origin "$T/pp-url.git"
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "fetch URL holds the pushed commit, push URL does not: refused ($OUT)"
phas "src/added.ts:1: @ts-ignore" "$OUT" "split url and pushurl: the marker is named"
OUT=$(cd "$R" && printf 'refs/heads/work %s refs/heads/work %s\n' "$(g rev-parse HEAD)" "$Z" | clean bash scripts/check-workarounds.sh --pre-push origin "$T/pp-url.git" 2>&1)
pcheck 1 "$?" "push URL passed as the hook argument: refused ($OUT)"
g remote set-url origin "$T/pp-url-fake.git"
g config --unset remote.origin.pushurl
g config "url.$T/pp-url.git.pushInsteadOf" "$T/pp-url-fake.git"
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "pushInsteadOf sends the push to the real remote: refused ($OUT)"
g config --unset "url.$T/pp-url.git.pushInsteadOf"
g remote remove origin
runpp refs/heads/work "$Z"
pcheck 1 "$RC" "a push URL that cannot be resolved fails closed ($OUT)"
phas "cannot resolve the push URL" "$OUT" "unresolvable push URL: the message says so"

echo "pre-push route: a pushed tip that is not HEAD is judged by its own tree"
wa_remote pp-tip
g checkout -q -b tipb main
g rm -q test/add.test.ts
g commit -q -m "drop covering test"
TIP=$(g rev-parse HEAD)
g checkout -q -b other main
g rm -q test/add.test.ts src/add.ts
g commit -q -m "drop both"
runpp_tip "$TIP" refs/heads/tipb "$Z"
pcheck 1 "$RC" "tip deletes a test while its source stays, HEAD is another branch without the source: refused ($OUT)"
phas "removed test: test/add.test.ts (covers src/add.ts)" "$OUT" "non-HEAD tip: the covered source is named"
g checkout -q main
runpp_tip "$(g rev-parse main)" refs/heads/main "$(g rev-parse main)"
pcheck 0 "$RC" "control: pushing a commit the remote already has passes ($OUT)"

echo "pre-push route: a push list with several refs"
wa_remote pp-multi
S1=$(g rev-parse HEAD)
add_marker
S2=$(g rev-parse HEAD)
OUT=$(cd "$R" && printf 'refs/heads/a %s refs/heads/a %s\nrefs/heads/b %s refs/heads/b %s\n' "$S1" "$S1" "$S2" "$S1" | clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 1 "$?" "second ref of two adds a suppression: refused ($OUT)"
OUT=$(cd "$R" && printf 'refs/heads/a %s refs/heads/a %s\nrefs/heads/b %s refs/heads/b %s\n' "$S1" "$S1" "$S1" "$S1" | clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 0 "$?" "control: two refs the remote already has pass ($OUT)"

echo "pre-push route: ls-remote must not read the push list"
wa_remote pp-drain
DR_S1=$(g rev-parse HEAD)
add_marker
DR_S2=$(g rev-parse HEAD)
mkdir -p "$T/drainbin"
cat > "$T/drainbin/git" <<EOF
#!/bin/sh
case "\$1" in ls-remote) cat > /dev/null ;; esac
exec "$(command -v git)" "\$@"
EOF
chmod +x "$T/drainbin/git"
OUT=$(cd "$R" && printf 'refs/heads/a %s refs/heads/a %s\nrefs/heads/b %s refs/heads/b %s\n' "$DR_S1" "$Z" "$DR_S2" "$DR_S1" | PATH="$T/drainbin:$PATH" clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 1 "$?" "ls-remote that drains stdin cannot hide the second pushed ref: refused ($OUT)"
phas "src/added.ts:1: @ts-ignore" "$OUT" "draining ls-remote: the second ref's marker is named"
OUT=$(cd "$R" && printf 'refs/heads/a %s refs/heads/a %s\nrefs/heads/b %s refs/heads/b %s\n' "$DR_S1" "$Z" "$DR_S1" "$DR_S1" | PATH="$T/drainbin:$PATH" clean bash scripts/check-workarounds.sh --pre-push origin 2>&1)
pcheck 0 "$?" "control: the same shim with a clean second ref passes ($OUT)"

echo "CI route: explicit base"
wa_remote pp-ci
add_marker
OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh origin/main 2>&1)
pcheck 1 "$?" "CI route (argument origin/main): the added suppression is refused ($OUT)"
g update-ref refs/remotes/origin/main HEAD
OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh origin/main 2>&1)
pcheck 1 "$?" "a remote-tracking argument equal to HEAD cannot empty the diff: the whole content is judged and the suppression is found ($OUT)"
phas "stands at the pushed commit" "$OUT" "argument equal to HEAD: the gate says the whole content is judged"
OUT=$(cd "$R" && clean bash scripts/check-workarounds.sh HEAD 2>&1)
pcheck 1 "$?" "argument HEAD is refused, never read as a base ($OUT)"

# ---- ci-gates.sh nosonar (A1): the eslint rule text passes, a real marker fails.
newrepo nosonar-clean
printf "export default [{ rules: { 'no-restricted-syntax': ['error', { terms: ['%s'] }] } }];\n" "$(printf '%s' "$M_NOSONAR" | tr '[:upper:]' '[:lower:]')" > "$R/lint.config.mjs"
printf "const terms = ['%s'];\n" "$(printf '%s' "$M_NOSONAR" | tr '[:upper:]' '[:lower:]')" > "$R/src/rule.ts"
g add -A
g commit -q -m work
OUT=$(cd "$R" && clean bash .claude/ci-gates.sh nosonar 2>&1)
check 0 "$?" "nosonar gate passes on the rule text and a quoted word"

newrepo nosonar-bad
printf 'export const x = 1; // %s\n' "$M_NOSONAR" > "$R/src/x.ts"
g add -A
g commit -q -m work
OUT=$(cd "$R" && clean bash .claude/ci-gates.sh nosonar 2>&1)
check 1 "$?" "nosonar gate fails on a real marker"
has "src/x.ts:1:" "$OUT" "nosonar message lists file and line"
has "Delete the marker and fix the finding" "$OUT" "nosonar message says how to fix"

# ---- ci-gates.sh diffcover: an empty coverage report fails closed when source changed.
dc_repo() { # dc_repo <name> <changed-file>
  newrepo "$1"
  printf 'export const more = 1;\n' > "$R/$2"
  g add -A
  g commit -q -m work
  git -C "$R" update-ref refs/remotes/origin/main main
}
dc() { OUT=$(cd "$R" && clean /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?; }

dc_repo dc-empty src/more.ts
printf 'No lines with coverage information in this diff.\n' > "$R/diff-cover.txt"
dc
check 1 "$RC" "diffcover fails closed on an empty coverage report"
has "src/more.ts" "$OUT" "diffcover message names the changed source file"
hasnt "syntax error" "$OUT" "diffcover runs under /bin/bash 3.2 without a syntax error"
has "Do not exclude the files." "$OUT" "diffcover message says how to fix"

dc_repo dc-good src/more.ts
printf -- '-------------\nDiff Coverage\nTotal:   3 lines\nCoverage: 100%%\n' > "$R/diff-cover.txt"
dc
check 0 "$RC" "diffcover passes when the report has lines"
has "covers the changed source lines" "$OUT" "diffcover prints one success line"

dc_repo dc-docs README.md
printf 'No lines with coverage information in this diff.\n' > "$R/diff-cover.txt"
dc
check 0 "$RC" "diffcover is skipped when no source file changed"
has "no source file changed" "$OUT" "diffcover skip says why"

dc_repo dc-tests test/more.test.ts
printf 'No lines with coverage information in this diff.\n' > "$R/diff-cover.txt"
dc
check 0 "$RC" "diffcover ignores a change that only touches tests"

dcci() { OUT=$(cd "$R" && env -u GITHUB_ACTIONS -u TF_BUILD -u TC_LOCAL_RUN CI=true /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?; }

dclocal() { OUT=$(cd "$R" && clean env TC_LOCAL_RUN="$1" /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1); RC=$?; }

dc_repo dc-missing src/more.ts
dc
check 1 "$RC" "diffcover fails closed when the diff-cover output is missing and no CI variable is set"
has "must run first" "$OUT" "diffcover unknown-CI failure says how to fix"
has "TC_LOCAL_RUN=1" "$OUT" "diffcover unknown-CI failure names the local marker"
dclocal 1
check 0 "$RC" "diffcover skips when TC_LOCAL_RUN=1 marks a local run and the output is missing ($OUT)"
has "TC_LOCAL_RUN=1 marks a local run" "$OUT" "diffcover local skip says why"
has "pipx run diff-cover coverage/cobertura-coverage.xml --compare-branch=" "$OUT" "diffcover local skip names the command that writes the output"
for marker in 0 true yes ""; do
  dclocal "$marker"
  check 1 "$RC" "diffcover does not skip for TC_LOCAL_RUN=[$marker]; only 1 marks a local run"
done
for ci_var in CI GITHUB_ACTIONS TF_BUILD; do
  OUT=$(cd "$R" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD "$ci_var=true" TC_LOCAL_RUN=1 /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1)
  RC=$?
  check 1 "$RC" "diffcover fails when $ci_var=true and TC_LOCAL_RUN=1 are both set"
  has "marker is ignored in CI" "$OUT" "diffcover says the marker is ignored in CI for $ci_var"
  hasnt "marks a local run" "$OUT" "diffcover does not skip for $ci_var with the marker"
done
dcci
check 1 "$RC" "diffcover fails in CI when the diff-cover output is missing"
has "must run first" "$OUT" "diffcover missing-output message says how to fix"
has "pipx run diff-cover coverage/cobertura-coverage.xml --compare-branch=" "$OUT" "diffcover missing-output message names the command that writes it"
FIRST=$OUT
dcci
check 1 "$RC" "diffcover fails the same way on the second run"
check "$FIRST" "$OUT" "diffcover prints the same single message on every run"
printf '[project]\nname = "x"\n' > "$R/pyproject.toml"
dcci
has "pipx run diff-cover coverage.xml --compare-branch=" "$OUT" "diffcover missing-output message names the Python report"
for ci_var in GITHUB_ACTIONS TF_BUILD; do
  OUT=$(cd "$R" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD "$ci_var=true" /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1)
  check 1 "$?" "diffcover fails when only $ci_var marks the CI run"
done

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
  OUT=$(cd "$R" && clean env PATH="$T/grep-stub:$PATH" REAL_GREP="$(command -v grep)" GREP_FAIL_ON="$1" /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1)
  RC=$?
}
dc_repo dc-grep src/more.ts
printf 'No lines with coverage information in this diff.\n' > "$R/diff-cover.txt"
dcgrep 'zzz-never'
check 1 "$RC" "grep stub control: a clean grep still reaches the empty-report failure"
has "Do not exclude the files." "$OUT" "grep stub control fails for the empty report"
dcgrep '^src/.*[.](py'
check 1 "$RC" "a read error listing the changed source files fails the gate"
has "grep failed while listing the changed source files" "$OUT" "list-stage message"
dcgrep '(^|/)(test|tests|__tests__)/'
check 1 "$RC" "a read error dropping the test files fails the gate"
has "grep failed while dropping the test files" "$OUT" "drop-stage message"
dcgrep 'No lines with coverage information'
check 1 "$RC" "a read error on the coverage output fails the gate"
has "cannot read diff-cover.txt (grep exit 2)" "$OUT" "output-read message"
if [ "$(id -u)" -eq 0 ]; then
  SKIPPED=$((SKIPPED + 1))
  echo "SKIPPED: running as root, so chmod 000 does not make diff-cover.txt unreadable; the read-error path is covered by the grep stub case above"
else
  chmod 000 "$R/diff-cover.txt"
  dc
  chmod 644 "$R/diff-cover.txt"
  check 1 "$RC" "an unreadable coverage output fails the gate"
  has "cannot read diff-cover.txt" "$OUT" "unreadable-output message"
fi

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
  OUT=$(cd "$R" && clean env PATH="$T/git-stub:$PATH" REAL_GIT="$(command -v git)" GIT_FAIL_ON="$1" /bin/bash .claude/ci-gates.sh diffcover refs/heads/main 2>&1)
  RC=$?
}
dc_repo dc-git src/more.ts
printf -- '-------------\nDiff Coverage\nTotal:   3 lines\nCoverage: 100%%\n' > "$R/diff-cover.txt"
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
  OUT=$(cd "$R" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="${HL_EXTRA:-}$STUBS:${HL_BIN:-$HLB}" STUB_OS="$1" STUB_ARCH="$2" STUB_LOG="$T/hl-log" STUB_RAN="$T/hl-ran" TMPDIR="$T" /bin/bash "$3" dockerfile 2>&1)
  RC=$?
}
hl_ran() { if [ -e "$T/hl-ran" ]; then echo yes; else echo no; fi; }
for row in "Linux x86_64 hadolint-linux-x86_64" "Linux aarch64 hadolint-linux-arm64" "Linux arm64 hadolint-linux-arm64" "Darwin x86_64 hadolint-macos-x86_64" "Darwin arm64 hadolint-macos-arm64"; do
  hl_os=${row%% *}
  hl_rest=${row#* }
  hl_arch=${hl_rest%% *}
  hl_asset=${hl_rest#* }
  hl_repo "hl-$hl_os-$hl_arch"
  hl_want=$(awk -v a="$hl_asset" 'index($0, "hl_asset=" a ";") { match($0, /hl_sha=[0-9a-f]+/); print substr($0, RSTART + 7, RLENGTH - 7); exit }' "$R/.claude/ci-gates.sh")
  check 64 "${#hl_want}" "$hl_os $hl_arch: the pinned SHA-256 for $hl_asset is 64 hex digits"
  hl_run "$hl_os" "$hl_arch" .claude/ci-gates.sh
  check 1 "$RC" "$hl_os $hl_arch: a download that does not match the pinned SHA-256 fails"
  has "hadolint checksum mismatch for $hl_asset" "$OUT" "$hl_os $hl_arch: the mismatch message names the asset"
  check no "$(hl_ran)" "$hl_os $hl_arch: a mismatching download is never run"
  check "https://github.com/hadolint/hadolint/releases/download/v2.15.1/$hl_asset" "$(cat "$T/hl-log")" "$hl_os $hl_arch: the pinned asset is fetched from the pinned version"
  # Control: the same gate with that platform's pinned value set to the stub's SHA-256 downloads, verifies and runs it.
  sed "s#$hl_want#$HL_SHA#" "$R/.claude/ci-gates.sh" > "$R/.claude/ci-gates-patched.sh"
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
printf '%s\n' "$EMPTYREP" > "$R/diff-cover.txt"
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
printf '%s\n' "$EMPTYREP" > "$R/diff-cover.txt"
dc
check 1 "$RC" "diffcover still fails for a measured file next to the same config"
has "src/lib/x.ts" "$OUT" "diffcover names the measured file"

newrepo dc-comment
printf '// explains add\n\n' >> "$R/src/add.ts"
g add -A
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/diff-cover.txt"
dc
check 0 "$RC" "diffcover skips a change whose added lines are only comments and blank lines"

newrepo dc-comment-code
printf '// explains add\nexport const sub = 1;\n' >> "$R/src/add.ts"
g add -A
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/diff-cover.txt"
dc
check 1 "$RC" "diffcover fails when a comment comes with a code line"

newrepo dc-deleted
g rm -q src/add.ts
g commit -q -m work
git -C "$R" update-ref refs/remotes/origin/main main
printf '%s\n' "$EMPTYREP" > "$R/diff-cover.txt"
dc
check 0 "$RC" "diffcover skips a deleted source file"

newrepo dc-nosonar-nested
printf 'export const x = 1; // %s\n' "$M_NOSONAR" > "$R/src/eslint.config.helper.ts"
printf '// %s\n' "$M_NOSONAR" > "$R/eslint.config.mjs"
printf 'export const y = 1; // %s\n' "$M_NOSONAR" > "$R/src/y.mts"
printf 'x: int  # %s\n' "$M_NOSONAR" > "$R/src/y.pyi"
g add -A
g commit -q -m work
OUT=$(cd "$R" && clean bash .claude/ci-gates.sh nosonar 2>&1)
check 1 "$?" "nosonar gate scans nested eslint.config helpers, .mts and .pyi"
has "src/eslint.config.helper.ts:1:" "$OUT" "nosonar names the nested eslint.config helper"
has "src/y.mts:1:" "$OUT" "nosonar names the .mts file"
has "src/y.pyi:1:" "$OUT" "nosonar names the .pyi file"
hasnt "
eslint.config.mjs:1:" "$OUT" "nosonar leaves the root eslint config alone"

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
for st in ts py; do mkdir -p "$T/hk-$st"; cp "$HK/template/.claude/hooks/"* "$HK/template-$st/.claude/hooks/"* "$T/hk-$st/"; done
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
cp "$HK/template/scripts/gate-ratchet.sh" "$hookrepo/scripts/gate-ratchet.sh"; cp "$HK/template/scripts/gate-ratchet-readers.sh" "$hookrepo/scripts/gate-ratchet-readers.sh"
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
newrepo split-cast
printf 'const v = JSON.parse(s) as\n  any;\n' > "$R/src/a.ts"
g add -A
g commit -q -m work
runwa
check 1 "$RC" "as and any on two lines is flagged"
has "as any" "$OUT" "split cast message names the marker"
has "src/a.ts" "$OUT" "split cast message names the file"
newrepo split-lookalike
printf 'const v = JSON.parse(s) as\n  anything;\nconst w = x as\n  unknown;\n' > "$R/src/a.ts"
g add -A
g commit -q -m work
runwa
check 0 "$RC" "as on one line and a longer word on the next is not flagged ($OUT)"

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
    if printf '%s\n' "$LISTED_PATHS" | grep -qx -- "$f"; then ok; else bad "[$st] gate-read file $f is missing from the guarded set"; fi
    j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/$f")
    OUT=$(cd "$R" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R" bash "$T/hk-$st/protect-files.sh" 2>&1)
    if [ -n "$OUT" ]; then ok; else bad "[$st] protect-files does not cover guarded file $f"; fi
  done
  if [ "$seen" -ge 12 ]; then ok; else bad "[$st] guarded-set test saw only $seen gate-read files"; fi
done

# one derived set: a gate script registered only through gates.txt is guarded by the ratchet, the hook and the waiver alike.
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
  base=$(g rev-parse HEAD)
  printf 'exit 0\n' >> "$R/scripts/check-extra.sh"
  g commit -q -am sabotage
  g update-ref refs/remotes/origin/main "$base"
  OUT=$(cd "$R" && clean env LABELS="allow-gate-change" bash .claude/ci-gates.sh ratchet main 2>&1)
  check 1 "$?" "[$st] the waiver does not cover the new gate script ($OUT)"
  has "scripts/check-extra.sh" "$OUT" "[$st] the waiver refusal names the new gate script"
done

# protect-files run from a subdirectory still reads the guarded set of the repository top level.
for st in ts py; do
  R="$T/guard-$st"
  mkdir -p "$R/pkg"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/scripts/check-extra.sh")
  OUT=$(cd "$R/pkg" && printf '%s' "$j" | clean env CLAUDE_PROJECT_DIR="$R/pkg" bash "$T/hk-$st/protect-files.sh" 2>&1)
  has "gate script or runner the ratchet guards" "$OUT" "[$st] protect-files from a subdirectory guards the gate script"
  j=$(python3 -c 'import json, sys; print(json.dumps({"tool_input": {"file_path": sys.argv[1]}}))' "$R/scripts/not-a-gate.sh")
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
  if grep -Eq 'scripts/(check-[a-z-]+|test-budget)[.|]' "$HK/template-$st/.claude/hooks/protect-files.sh"; then bad "[$st] protect-files keeps a list of gate scripts"; else ok; fi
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

# ---- check-workarounds reads the changed files in one batch: the verdicts match a run per file, and git show is never called once per file.
GITREAL=$(command -v git)
mkdir -p "$T/shimbin"
cat > "$T/shimbin/git" <<EOF
#!/bin/sh
printf '%s\\n' "\$1" >> "$T/gitlog"
exec "$GITREAL" "\$@"
EOF
chmod +x "$T/shimbin/git"
# runwa_shim: like runwa, with git calls logged to $T/gitlog; GITSHOW and GITCAT count the show and cat-file calls.
runwa_shim() {
  : > "$T/gitlog"
  g update-ref refs/remotes/origin/main main
  OUT=$(cd "$R" && PATH="$T/shimbin:$PATH" clean bash scripts/check-workarounds.sh origin/main 2>&1)
  RC=$?
  GITSHOW=$(grep -c '^show$' "$T/gitlog")
  GITCAT=$(grep -c '^cat-file$' "$T/gitlog")
}
# Files that leave a template, a block comment or a triple-quoted string open come right before a file with a marker on its first line: lexer state must not cross files. One file lacks the final newline, one name holds a space.
newrepo wa-batch
printf 'const s = `open template\n' > "$R/src/1-open-template.ts"
printf '// @ts-ignore\n' > "$R/src/2-marker.ts"
printf '/* open block\n' > "$R/src/3-open-block.ts"
printf '/* eslint-disable */\n' > "$R/src/4-marker.ts"
printf 'x = """\n' > "$R/src/5-open-triple.py"
printf 'x = 1  # noqa\n' > "$R/src/6-marker.py"
printf 'const a = 1;' > "$R/src/7-no-newline.ts"
printf '// @ts-ignore\n' > "$R/src/8 sp ace.ts"
g add -A
g commit -q -m work
runwa_shim
check 1 "$RC" "wa-batch: markers after files that leave lexer state open are flagged ($OUT)"
has "src/2-marker.ts:1: @ts-ignore: // @ts-ignore" "$OUT" "wa-batch: marker after an open template"
has "src/4-marker.ts:1: eslint-disable: /* eslint-disable */" "$OUT" "wa-batch: marker after an open block comment"
has "src/6-marker.py:1: # noqa: x = 1  # noqa" "$OUT" "wa-batch: marker after an open triple-quoted string"
has "src/8 sp ace.ts:1: @ts-ignore: // @ts-ignore" "$OUT" "wa-batch: marker after a file with no final newline, in a name with a space"
check 4 "$(grep -c '^src/' <<< "$OUT")" "wa-batch: exactly the four markers are reported"
check 0 "$GITSHOW" "wa-batch: no git show per changed file"
check 1 "$GITCAT" "wa-batch: one git cat-file call reads every changed file"

# Control: the same shapes without a marker pass.
newrepo wa-batch-clean
printf 'const s = `open template\n' > "$R/src/1-open-template.ts"
printf 'const b = 2;\n' > "$R/src/2-code.ts"
printf '/* open block\n' > "$R/src/3-open-block.ts"
printf 'const c = 3;\n' > "$R/src/4-code.ts"
printf 'x = """\n' > "$R/src/5-open-triple.py"
printf 'x = 1\n' > "$R/src/6-code.py"
printf 'const a = 1;' > "$R/src/7-no-newline.ts"
printf 'const d = "// @ts-ignore";\n' > "$R/src/8 sp ace.ts"
g add -A
g commit -q -m work
runwa_shim
check 0 "$RC" "wa-batch control: no markers passes ($OUT)"
has "no suppression markers added and no covering tests removed" "$OUT" "wa-batch control: says the change is clean"
check 0 "$GITSHOW" "wa-batch control: no git show per changed file"

# A file holding a NUL byte is read on its own, as before; its neighbours keep their verdict.
newrepo wa-batch-nul
printf 'a\0b\n' > "$R/src/1-nul.ts"
printf '// @ts-ignore\n' > "$R/src/2-marker.ts"
g add -A
g commit -q -m work
runwa_shim
check 1 "$RC" "wa-batch nul: the marker next to a NUL file is still flagged ($OUT)"
has "src/2-marker.ts:1: @ts-ignore: // @ts-ignore" "$OUT" "wa-batch nul: names the marker"
if [ "$GITSHOW" -ge 1 ]; then ok; else bad "wa-batch nul: a NUL byte did not send the files to the one-by-one path"; fi

# Test files in the diff are counted in the same batch: one has no test call left, one keeps its test.
newrepo wa-batch-count
printf '// nothing left here\n' > "$R/test/add.test.ts"
printf 'from src.calc import add\n\n\ndef test_add():\n    assert add(1, 3) == 4\n' > "$R/test/test_calc.py"
g add -A
g commit -q -m work
runwa_shim
check 1 "$RC" "wa-batch count: a test file without a test call is flagged ($OUT)"
has "removed test: test/add.test.ts (no test call left in the file)" "$OUT" "wa-batch count: names the emptied test file"
hasnt "test_calc.py" "$OUT" "wa-batch count: the test file that keeps a test is not flagged"
check 0 "$GITSHOW" "wa-batch count: no git show per test file"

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

newrepo cg-comment
g checkout -q main
cp "$SH/.claude/comment-hygiene-patterns.txt" "$R/.claude/"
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
cp "$SH/.claude/comment-hygiene-patterns.txt" "$R/.claude/"
g add -A
g commit -q -m patterns
g checkout -q -B work main
printf '// %s\n' "plain words $big" > "$R/src/a.ts"
g add -A
g commit -q -m work
g update-ref refs/remotes/origin/main main
OUT2=$(cd "$R" && clean env GITHUB_BASE_REF=main bash .claude/ci-gates.sh comments main 2>&1)
RC2=$?
check 0 "$RC2" "comments gate passes a 200 KB comment with no marker ($OUT2)"

# The comments gate carries the change-narration check the pre-commit comment-hygiene block used to warn about.
newrepo cg-narration
g checkout -q main
cp "$SH/.claude/comment-hygiene-patterns.txt" "$R/.claude/"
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
lacks "fine and plain" "$OUT" "comments gate leaves a plain comment alone"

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
    case "$f" in *.sh | *.envsh) printf '%s\n' "$f" ;; *) if head -n 1 "$f" | grep -qE '^#!.*(bash|/sh)'; then printf '%s\n' "$f"; fi ;; esac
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
bl_gate() { OUT=$(cd "$R" && clean bash .claude/ci-gates.sh "$1" 2>&1); RC=$?; }
for bg in workflows dockerfile; do
  bl_repo "bl-$bg" "x/$bg.yml" "$bg"
  bl_gate "$bg"
  check 1 "$RC" "$bg: no baseline file, the findings fail as before ($OUT)"
  bash "$R/scripts/gate-baseline.sh" -C "$R" run record "$bg" > /dev/null 2>&1
  check 2 "$(grep -vc '^#' "$R/.claude/gate-baseline.txt")" "$bg: the baseline holds the two findings"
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

# ---- base resolution: only remote-tracking refs are a base. A forged local branch or tag must not hide an earlier violation.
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
baserepo bs-control
runwa_arg
check 1 "$RC" "no base: the whole content is judged and the old violation is found ($OUT)"
has "src/old.py" "$OUT" "no base: the violation names its file"
baserepo bs-local
g branch -q -f master HEAD~1
g branch -q -f work HEAD~1
runwa_arg
check 1 "$RC" "a forged local master is not a base: the old violation is still found ($OUT)"
g checkout -q -b trunk2
g branch -q -D main
g branch -q -f main HEAD~1
runwa_arg
check 1 "$RC" "a forged local main is not a base: the old violation is still found ($OUT)"
baserepo bs-tag
g tag origin/main HEAD~1
runwa_arg origin/main
check 1 "$RC" "a tag named origin/main is not a base for the argument ($OUT)"
has "not found" "$OUT" "a tag named origin/main: the gate says the base is not found"
baserepo bs-tag-real
g update-ref refs/remotes/origin/main HEAD~1
g tag origin/main HEAD
runwa_arg origin/main
check 0 "$RC" "a real remote-tracking origin/main is the base for the argument, and the tag at HEAD does not hide the diff ($OUT)"
baserepo bs-tag-real2
g update-ref refs/remotes/origin/main HEAD~2
g tag origin/main HEAD
runwa_arg origin/main
check 1 "$RC" "a tag at HEAD does not empty the diff against the real remote-tracking base ($OUT)"
baserepo bs-remote
g update-ref refs/remotes/origin/main HEAD~1
runwa_arg
check 0 "$RC" "control: with a real remote-tracking base only the new commit is judged ($OUT)"

# ---- one closed allow-list. Only refs/remotes/origin/<branch> is a base, for every branch name and for the upstream.
echo "progress: bases (argument, non-main target, upstream on a local branch)"
# an argument that is not a remote-tracking ref is refused; every origin/<branch> maps to refs/remotes/origin/<branch>.
baserepo r4-arg
g branch -q origin/main HEAD
runwa_arg refs/heads/origin/main
check 1 "$RC" "r4 argument refs/heads/origin/main is refused ($OUT)"
has "is refused" "$OUT" "r4 argument refs/heads/origin/main: the gate says it is refused"
runwa_arg main
check 1 "$RC" "r4 argument main (a local branch) is refused ($OUT)"
has "is refused" "$OUT" "r4 argument main: the gate says it is refused"
runwa_arg HEAD
check 1 "$RC" "r4 argument HEAD is refused ($OUT)"
has "is refused" "$OUT" "r4 argument HEAD: the gate says it is refused"
runwa_arg "$(g rev-parse HEAD~1)"
check 1 "$RC" "r4 argument bare sha with no tip is refused ($OUT)"
has "is refused" "$OUT" "r4 argument bare sha: the gate says it is refused"
g update-ref refs/remotes/origin/main HEAD~1
runwa_arg origin/main
check 0 "$RC" "r4 control: a real remote-tracking origin/main wins over a local branch of that name ($OUT)"
g update-ref refs/remotes/origin/main HEAD~2
runwa_arg origin/main
check 1 "$RC" "r4 a violation after a real remote-tracking base still fails ($OUT)"
lacks "is refused" "$OUT" "r4 real base: not refused"
# a non-main target with a tag of the same name at HEAD
baserepo r4-dev
g update-ref refs/remotes/origin/develop HEAD~2
g tag origin/develop HEAD
runwa_arg origin/develop
check 1 "$RC" "r4 target develop: the tag origin/develop at HEAD does not hide the violation ($OUT)"
has "src/old.py" "$OUT" "r4 target develop: the violation is named"
runwa_arg refs/remotes/origin/develop
check 1 "$RC" "r4 target develop, qualified argument: the violation is found ($OUT)"
g update-ref refs/remotes/origin/develop HEAD~1
runwa_arg origin/develop
check 0 "$RC" "r4 target develop control: a real base after the violation passes with the tag at HEAD ($OUT)"
# an upstream that is a local branch is not a base
baserepo r4-up
g branch -q -f base-local HEAD~1
g checkout -q -b feature
g config branch.feature.remote .
g config branch.feature.merge refs/heads/base-local
runwa_arg
check 1 "$RC" "r4 an upstream that is a local branch is not a base: the old violation is found ($OUT)"
has "src/old.py" "$OUT" "r4 upstream on a local branch: the violation is named"
g config --unset branch.feature.remote
g config --unset branch.feature.merge
g update-ref refs/remotes/origin/feature HEAD~1
g config remote.origin.url "$T/no-such-remote.git"
g config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
g config branch.feature.remote origin
g config branch.feature.merge refs/heads/feature
runwa_arg
check 0 "$RC" "r4 control: an upstream that is a remote-tracking ref of origin is the base ($OUT)"

# ---- an explicit base at the tip is judged as the whole content; a bare sha is taken only from the pre-push route.
echo "progress: explicit bases"
baserepo r5-head
g update-ref refs/remotes/origin/main HEAD
runwa_arg origin/main
check 1 "$RC" "r5 argument origin/main at HEAD: the whole content is judged and the old violation is found ($OUT)"
has "stands at the pushed commit" "$OUT" "r5 argument at HEAD: the gate says the whole content is judged"
g update-ref refs/remotes/origin/main HEAD~1
runwa_arg origin/main
check 0 "$RC" "r5 control: the same argument at a real older base judges only the new commit ($OUT)"
runwa_arg "$(g rev-parse HEAD~1)" HEAD
check 1 "$RC" "r5 a bare sha with a tip, called by hand, is refused ($OUT)"
has "is refused" "$OUT" "r5 bare sha with a tip by hand: the gate says it is refused"
TC_WA_CHILD=1 runwa_arg "$(g rev-parse HEAD~1)" HEAD
check 1 "$RC" "r5 a bare sha with a forged TC_WA_CHILD that is not the parent process id is refused ($OUT)"

# ---- the at-tip check is skipped only in a real pipeline. A local CI value, or a pipeline name without its pair, must not turn it off.
echo "progress: pipeline signal"
baserepo r6-env
g update-ref refs/remotes/origin/main HEAD
printf '{}\n' > "$R/.event.json"
# runwa_env <VAR=value>...: the base origin/main stands at HEAD; only the listed variables are set.
runwa_env() { OUT=$(cd "$R" && clean env "$@" bash scripts/check-workarounds.sh origin/main 2>&1); RC=$?; }
for cienv in CI=1 CI=true GITHUB_ACTIONS=true TF_BUILD=True "GITHUB_EVENT_PATH=$R/.event.json" BUILD_BUILDID=123; do
  runwa_env "$cienv"
  check 1 "$RC" "r6 a local $cienv alone: the whole content is still judged ($OUT)"
  has "stands at the pushed commit" "$OUT" "r6 a local $cienv alone: the gate says the whole content is judged"
done
runwa_env GITHUB_ACTIONS=true "GITHUB_EVENT_PATH=$R/missing.json"
check 1 "$RC" "r6 GITHUB_ACTIONS=true with an event path that names no file: the whole content is judged ($OUT)"
runwa_env GITHUB_ACTIONS=1 "GITHUB_EVENT_PATH=$R/.event.json"
check 1 "$RC" "r6 GITHUB_ACTIONS=1, not true, with an event file: the whole content is judged ($OUT)"
runwa_env TF_BUILD=True BUILD_BUILDID=abc
check 1 "$RC" "r6 TF_BUILD=True with a build id that is not a number: the whole content is judged ($OUT)"
runwa_env CI=true TF_BUILD=True BUILD_BUILDID=
check 1 "$RC" "r6 TF_BUILD=True with an empty build id: the whole content is judged ($OUT)"
runwa_env GITHUB_ACTIONS=true "GITHUB_EVENT_PATH=$R/.event.json"
check 0 "$RC" "r6 control: a GitHub Actions run with its event file skips the at-tip check ($OUT)"
runwa_env TF_BUILD=True BUILD_BUILDID=123
check 0 "$RC" "r6 control: an Azure Pipelines run with a numeric build id skips the at-tip check ($OUT)"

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

echo "seeded-gates: $PASS passed, $FAIL failed, $SKIPPED skipped"
[[ "$FAIL" -eq 0 ]]
