#!/usr/bin/env bash
# scripts/seeded-run-verify.test.sh — the seeded pre-push verify (run-verify.sh) runs the static checks and the tests at the same time, fails when either fails, and stops the other part at once.
# Fixtures are throwaway folders with stub "pnpm" and check-affected-tests.sh scripts that sleep, print and exit with a chosen code.
# Usage: bash scripts/seeded-run-verify.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RV="$REPO_ROOT/skills/scaffold/shared/template/scripts/run-verify.sh"
# The fixtures commit and push: they must not depend on the machine's git identity or config (a CI runner has none).
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-run-verify.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check >/dev/null || { echo "seeded-run-verify.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }
lacks() { if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi; }

# macOS ends $TMPDIR in "/"; strip it so no path holds "//" (the PYTHONPATH asserts compare against the resolved path).
TMPBASE=${TMPDIR:-/tmp}
T=$(mktemp -d "${TMPBASE%/}/seeded-run-verify.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/scripts" "$T/bin"
cp "$RV" "$T/scripts/run-verify.sh"
cp "$(dirname "$RV")/lib.sh" "$T/scripts/lib.sh"
# Stub tests: sleeps TSLEEP seconds, prints "tests-ran <stack> <remote>", exits TRC.
cat > "$T/scripts/check-affected-tests.sh" <<'STUB'
#!/usr/bin/env bash
sleep "${TSLEEP:-1}"
echo "tests-ran $1 $2"
[ -z "${TMARK:-}" ] || echo done > "$TMARK"
exit "${TRC:-0}"
STUB
# Stub pnpm: sleeps SSLEEP seconds, prints "static-ran", exits SRC.
cat > "$T/bin/pnpm" <<'STUB'
#!/usr/bin/env bash
sleep "${SSLEEP:-1}"
echo "static-ran $*"
exit "${SRC:-0}"
STUB
chmod +x "$T/bin/pnpm"
run() { OUT=$(cd "$T" && PATH="$T/bin:$PATH" bash scripts/run-verify.sh "$@" 2>&1 < /dev/null); EC=$?; }
now() { python3 -c 'import time; print(time.time())'; }

# usage
run; check 1 "$EC" "no stack argument exits 1"
run java; check 1 "$EC" "an unknown stack exits 1"

# control: both parts pass, both run, the remote name reaches the tests
run ts origin; check 0 "$EC" "both parts pass: exit 0 ($OUT)"
has "static-ran run check" "$OUT" "control: the static part runs pnpm run check"
has "tests-ran ts origin" "$OUT" "control: the tests part runs with the stack and the remote"

# time split: the tests' time is reported apart from the harness's, against the 120 s budget
has "pre-push so far: harness" "$OUT" "time: a fast run prints the harness and project test split"
has "(budget 120 s ok); project tests" "$OUT" "time: the line names the 120 s budget and the project tests"
lacks "NOTE" "$OUT" "time: a fast run prints no NOTE"
TC_PREPUSH_BUDGET=1 TSLEEP=3 run ts origin; check 0 "$EC" "time: tests over the budget do not fail the push"
has "NOTE pre-push: harness" "$OUT" "time: tests over the budget print the NOTE"
has "which is the project's own suite" "$OUT" "time: the NOTE names the cause"
has "vitest run --reporter=verbose" "$OUT" "time: the ts NOTE names the command for the slowest tests"
has "not to bypass" "$OUT" "time: the NOTE says it is a task to fix"
TC_PREPUSH_BUDGET=999 TSLEEP=1 run ts origin
has "(budget 120 s ok)" "$OUT" "time: the budget cannot be raised by the variable"
# a harness over budget warns and still exits 0; the stub lefthook stands in as the ancestor that has run for ever
TC_PREPUSH_BUDGET=1 TSLEEP=1 SSLEEP=1 run ts origin
lacks "WARNING pre-push harness" "$OUT" "time: harness inside budget prints no warning"

# each part failing fails the run and the failed part's log is shown
SRC=1 run ts origin; check 1 "$EC" "a failing static part exits 1"
has "static checks FAILED" "$OUT" "a failing static part is named"
TRC=1 run ts origin; check 1 "$EC" "a failing tests part exits 1"
has "tests FAILED" "$OUT" "a failing tests part is named"
SRC=1 TRC=1 run ts origin; check 1 "$EC" "both parts failing exits 1"

# the parts overlap: two 3 s parts take about 3 s, not 6 s
s=$(now); SSLEEP=3 TSLEEP=3 run ts origin; e=$(now)
check 0 "$EC" "overlap control passes"
check 1 "$(python3 -c "print(1 if $e - $s < 5.5 else 0)")" "two 3 s parts finish in under 5.5 s, so they ran at the same time"

# fail fast: a failing static part stops a long test part, whose marker is never written
rm -f "$T/mark"; s=$(now); SRC=2 SSLEEP=1 TSLEEP=30 TMARK="$T/mark" run ts origin; e=$(now)
check 1 "$EC" "fail fast: a failing static part exits 1"
check 1 "$(python3 -c "print(1 if $e - $s < 15 else 0)")" "fail fast: the run ends long before the 30 s test part would"
check 0 "$([ -e "$T/mark" ] && echo 1 || echo 0)" "fail fast: the stopped test part never finished"
rm -f "$T/mark"; s=$(now); TRC=2 TSLEEP=1 SSLEEP=30 run ts origin; e=$(now)
check 1 "$EC" "fail fast: failing tests exit 1"
check 1 "$(python3 -c "print(1 if $e - $s < 15 else 0)")" "fail fast: failing tests stop the long static part"

# py: the test folders are resolved first and a folder list that cannot be resolved fails the run
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/scripts/py-test-dirs.sh"
run py origin; check 1 "$EC" "py: an unresolvable test folder list exits 1"
lacks "tests-ran" "$OUT" "py: nothing runs when the folders cannot be resolved"

# py: imports that resolve only from a subfolder are declared once in pyproject.toml (pythonpath), and both parts get it as PYTHONPATH
printf '#!/usr/bin/env bash\necho "test/"\n' > "$T/scripts/py-test-dirs.sh"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\necho "static-ran $PYTHONPATH"\nexit 0\n' > "$T/scripts/gate-baselined.sh"
cat > "$T/scripts/check-affected-tests.sh" <<'STUB'
#!/usr/bin/env bash
sleep "${TSLEEP:-0}"
IFS=: read -r -a pp <<< "${PYTHONPATH:-}"
for e in ${pp[@]+"${pp[@]}"}; do [ -d "$e/app" ] && { echo "tests-ran pythonpath $PYTHONPATH"; exit 0; }; done
[ -d app ] && { echo "tests-ran in the repo root"; exit 0; }
echo "ModuleNotFoundError: No module named 'app'"
exit 1
STUB
mkdir -p "$T/src/app"
run py origin; check 1 "$EC" "py without a declaration and imports only from src exits 1"
has "No module named 'app'" "$OUT" "the import error is shown"
has 'pythonpath = ["src"]' "$OUT" "the message names the setting"
printf '[tool.pytest.ini_options]\npythonpath = ["src"]\n' > "$T/pyproject.toml"
run py origin; check 0 "$EC" "py with pythonpath src declared passes ($OUT)"
has "tests-ran pythonpath $T/src" "$OUT" "the tests part gets the declared folder"
has "static-ran $T/src" "$OUT" "the static part gets the declared folder"
printf '[tool.pytest.ini_options]\npythonpath = ["../x"]\n' > "$T/pyproject.toml"
run py origin; check 1 "$EC" "a pythonpath entry with .. exits 1"
has "pythonpath entry '../x'" "$OUT" "the bad entry is named"
rm -rf "$T/src" "$T/pyproject.toml"
mkdir -p "$T/app"
run py origin; check 0 "$EC" "scaffold layout (no pythonpath, nothing under src) is unchanged"
has "tests-ran in the repo root" "$OUT" "tests run from the repo root as before"
TC_PREPUSH_BUDGET=1 TSLEEP=3 run py origin
has "pytest --durations=20" "$OUT" "time: the py NOTE names pytest --durations=20"


# ---- ref classification on the pre-push stdin (the push edge cases) ----
# Threat model: an agent or developer pushes ungated content through a pre-push edge case that the gate treats as "nothing to check". Each stdin line is "<local ref> <local sha> <remote ref> <remote sha>" and must be one of an allow-listed set of forms: update, new branch with a base, new branch with no base (empty remote), delete. Anything else fails closed.
# Will not catch: git push --no-verify, LEFTHOOK=0 or lefthook uninstalled (CI is the backstop), and a push where lefthook hands the job no stdin (a manual run, which runs the full suite).
# Unit part: stub parts, the real run-verify.sh, a fixture repository whose "remote" is a local bare repository.
A=1111111111111111111111111111111111111111
B=2222222222222222222222222222222222222222
Z=0000000000000000000000000000000000000000
cat > "$T/scripts/check-affected-tests.sh" <<'STUB'
#!/usr/bin/env bash
echo "tests-ran $1 $2 full=${TC_FORCE_FULL:-no}"
exit "${TRC:-0}"
STUB
printf '#!/usr/bin/env bash\necho "static-ran"\n' > "$T/scripts/gate-baselined.sh"
rm -rf "$T/app"
git -C "$T" init -q -b main . 2> /dev/null
git init -q --bare -b main "$T/empty.git"
git init -q --bare -b main "$T/full.git"
git -C "$T" -c user.name=t -c user.email=t@t commit -q --allow-empty -m c
git -C "$T" push -q "$T/full.git" main 2> /dev/null
# runin <remote-url> <stdin text>: run-verify.sh ts with the remote named "origin" pointing at <remote-url>.
runin() {
  git -C "$T" remote remove origin 2> /dev/null
  git -C "$T" remote add origin "$1"
  OUT=$(cd "$T" && PATH="$T/bin:$PATH" bash scripts/run-verify.sh ts origin 2>&1 <<< "$2"); EC=$?
}
# P5 update push: unchanged, both parts run, the related run is allowed
runin "$T/full.git" "refs/heads/work $A refs/heads/work $B"; check 0 "$EC" "P5: an update push runs ($OUT)"
has "static-ran" "$OUT" "P5: the static part runs"
has "tests-ran ts origin full=no" "$OUT" "P5: the tests part runs and may use the related run"
# P6 new branch on a non-empty remote: unchanged
runin "$T/full.git" "refs/heads/new $A refs/heads/new $Z"; check 0 "$EC" "P6: a new branch on a remote with refs runs ($OUT)"
has "tests-ran ts origin full=no" "$OUT" "P6: the related run stays allowed when the remote has a base"
# P1 new branch on an empty remote: the full suite is forced, never the related run
runin "$T/empty.git" "refs/heads/new $A refs/heads/new $Z"; check 0 "$EC" "P1: a first push to an empty remote runs ($OUT)"
has "static-ran" "$OUT" "P1: the static part runs"
has "tests-ran ts origin full=1" "$OUT" "P1: the tests part is told to run the full suite"
has "lists no branch" "$OUT" "P1: the run says the remote has no base"
TRC=1 runin "$T/empty.git" "refs/heads/new $A refs/heads/new $Z"; check 1 "$EC" "P1: a failing test run on an empty remote refuses the push"
# an unreadable remote is treated as having no base
runin "$T/does-not-exist.git" "refs/heads/new $A refs/heads/new $Z"; check 0 "$EC" "P1: an unreadable remote still runs ($OUT)"
has "full=1" "$OUT" "P1: an unreadable remote is treated as no base, the full suite runs"
# P2 pure deletion: nothing runs, one note, rc 0
runin "$T/full.git" "(delete) $Z refs/heads/old $B"; check 0 "$EC" "P2: a pure ref deletion passes ($OUT)"
lacks "static-ran" "$OUT" "P2: no static part on a deletion"
lacks "tests-ran" "$OUT" "P2: no test part on a deletion"
has "only deletes" "$OUT" "P2: the one-line note says the push only deletes"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'only deletes')" "P2: the note is exactly one line"
runin "$T/full.git" "(delete) $Z refs/heads/a $B
(delete) $Z refs/heads/b $A"; check 0 "$EC" "P2: two deletions pass"
lacks "tests-ran" "$OUT" "P2: two deletions run nothing"
# P3 mixed push: the content ref is still gated
runin "$T/full.git" "(delete) $Z refs/heads/old $B
refs/heads/main $A refs/heads/main $B"; check 0 "$EC" "P3: a delete plus an update runs ($OUT)"
has "static-ran" "$OUT" "P3: the static part runs for the content ref"
has "tests-ran ts origin" "$OUT" "P3: the tests part runs for the content ref"
SRC=1 TRC=1 runin "$T/full.git" "(delete) $Z refs/heads/old $B
refs/heads/main $A refs/heads/main $B"; check 1 "$EC" "P3: a failing gate refuses the mixed push"
TRC=1 runin "$T/full.git" "refs/heads/main $A refs/heads/main $B
(delete) $Z refs/heads/old $B"; check 1 "$EC" "P3: the delete line after the content line changes nothing"
TRC=1 runin "$T/empty.git" "(delete) $Z refs/heads/old $B
refs/heads/new $A refs/heads/new $Z"; check 1 "$EC" "P3: a delete plus a new branch on a remote the delete proves non-empty still gates the new branch"
# P4 malformed lines fail closed and run nothing
for bad in "garbage" "refs/heads/x $A refs/heads/x" "refs/heads/x $A refs/heads/x $B extra" "refs/heads/x nothex refs/heads/x $B" "refs/heads/x ${A}0 refs/heads/x $B" "refs/heads/x $A refs/heads/x ${B}0" "refs/heads/x $Z refs/heads/x $Z" "refs/heads/x $A notaref $B" "refs/heads/x $A refs/heads/x ${A}${A}"; do
  runin "$T/full.git" "$bad"; check 1 "$EC" "P4: [$bad] fails closed"
  lacks "tests-ran" "$OUT" "P4: [$bad] runs nothing"
  has "refs" "$OUT" "P4: [$bad] names the cause"
done
runin "$T/full.git" "refs/heads/main $A refs/heads/main $B
garbage"; check 1 "$EC" "P4: one bad line among good ones fails closed"
runin "$T/full.git" "(delete) $Z refs/heads/old $B

"; check 1 "$EC" "P4: a blank line fails closed, so it cannot hide a deletion-only verdict"
# a deletion line can never excuse a malformed content line
runin "$T/full.git" "(delete) $Z refs/heads/old $B
refs/heads/x nothex refs/heads/x $B"; check 1 "$EC" "P4: a delete line does not excuse a malformed one"
# no stdin lines at all (a manual run): no base is known, both parts run and the suite is the full one
run ts origin; check 0 "$EC" "no stdin: a manual run passes"
has "static-ran run check" "$OUT" "no stdin: the static part runs"
has "tests-ran ts origin full=1" "$OUT" "no stdin: the tests part runs the full suite"


# ---- live part: the real lefthook, the real seeded verify job, real run-verify.sh and check-shared-gates.sh ----
# The fixture keeps the seeded pre-push verify job (key use_stdin included) and nothing else, so no pnpm or project tooling is needed: pnpm and the test script are stubs, and a file named bad-lint plants a lint error.
SK="$REPO_ROOT/skills/scaffold/shared"
LHBIN=${LEFTHOOK_BIN:-$(command -v lefthook || true)}
[ -n "$LHBIN" ] || LHBIN=$(ls /tmp/claude-502/gatevenv/bin/lefthook 2> /dev/null || true)
if [ -z "$LHBIN" ] || ! "$LHBIN" version > /dev/null 2>&1; then
  # CI installs a pinned lefthook, so a skip there means the install or the export broke.
  if [ -n "${CI:-}${GITHUB_ACTIONS:-}${TF_BUILD:-}" ]; then check 0 1 "skipped under CI: live pre-push probes (no lefthook binary)"; else
    echo "seeded-run-verify.test.sh: no lefthook binary (set LEFTHOOK_BIN), the live pre-push probes are skipped"
  fi
else
  # live_seed <name> <ts|py> <empty|full>: a repository on main with the stubs, a bare remote (empty, or holding main and old; no remote-tracking ref, so lefthook runs the job on every push, as it does for a clone that never fetched; a fourth argument "tracked" keeps the tracking refs, and lefthook then skips the job itself on a deletion-only push), lefthook installed. Sets D and R.
  live_seed() {
    D="$T/live-$1"
    R="$T/live-$1.git"
    mkdir -p "$D/scripts" "$D/bin" "$D/.claude"
    cp "$SK/template/scripts/run-verify.sh" "$SK/template/scripts/check-shared-gates.sh" "$SK/template/scripts/lib.sh" "$D/scripts/"
    printf '#!/usr/bin/env bash\nexit 0\n' > "$D/scripts/set-coverage-floor.sh"
    # A seeded project with no CI file: check-shared-gates.sh reads the pins from ci-gates.sh only when .claude/harness.json records its hash.
    printf '#!/usr/bin/env bash\nDIFF_COVER_VERSION="11.0.3"\nDIFF_COVER_FAIL_UNDER=80\necho "no source file changed that needs coverage"\n' > "$D/.claude/ci-gates.sh"
    printf '{\n  "seeded_files": {\n    "x": { "origin_hash": "%s", "path": ".claude/ci-gates.sh" }\n  }\n}\n' "$(python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$D/.claude/ci-gates.sh")" > "$D/.claude/harness.json"
    printf '#!/usr/bin/env bash\necho "first push, stub"\n' > "$D/scripts/gate-ratchet.sh"
    # shellcheck disable=SC2016
    printf '#!/usr/bin/env bash\necho "tests-ran $1 $2 full=${TC_FORCE_FULL:-no}"\n' > "$D/scripts/check-affected-tests.sh"
    printf '#!/usr/bin/env bash\n[ -e bad-lint ] && { echo "lint-error planted"; exit 1; }\necho static-ran\n' > "$D/bin/pnpm"
    printf '#!/usr/bin/env bash\n[ -e bad-lint ] && { echo "lint-error planted"; exit 1; }\necho static-ran\n' > "$D/scripts/gate-baselined.sh"
    printf '#!/usr/bin/env bash\necho "test/"\n' > "$D/scripts/py-test-dirs.sh"
    chmod +x "$D/bin/pnpm"
    python3 - "$SK/template-$2/lefthook.yml" "$D/lefthook.yml" <<'PY'
import sys
src = open(sys.argv[1]).read().split("\n")
at = next(i for i, l in enumerate(src) if l == "    verify:")
open(sys.argv[2], "w").write("pre-push:\n  parallel: true\n  commands:\n" + "\n".join(src[at:]).rstrip("\n") + "\n")
PY
    git init -q --bare -b main "$R"
    (cd "$D" && git init -q -b main . && echo 'export const a = 1' > a.ts && git add -A && git commit -q -m base \
      && git remote add origin "$R" && { [ "$3" = empty ] || { git push -q origin main && git push -q origin main:old && { [ "${4:-}" = tracked ] || git for-each-ref --format='%(refname)' refs/remotes | xargs -n1 git update-ref -d; }; }; } \
      && "$LHBIN" install > /dev/null 2>&1)
  }
  live_commit() { (cd "$D" && echo "export const c$RANDOM = 1" >> a.ts && git add -A && git commit -q -m "${1:-c}"); }
  # live_push <git push args...>: sets OUT and EC.
  live_push() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$D/bin:$PATH" git push "$@" 2>&1); EC=$?; }
  for stack in ts py; do
    # P1 empty remote, first push of a branch with content: the gates run and refuse a lint error
    live_seed "p1$stack" "$stack" empty; (cd "$D" && git checkout -q -b feature); live_commit c1; : > "$D/bad-lint"
    live_push origin feature; check 1 "$EC" "P1 ($stack, live): a first push to an empty remote with a planted lint error is refused ($OUT)"
    has "lint-error planted" "$OUT" "P1 ($stack, live): the static check ran"
    rm -f "$D/bad-lint"; live_push origin feature; check 0 "$EC" "P1 ($stack, live): the same first push without the lint error passes ($OUT)"
    has "full=1" "$OUT" "P1 ($stack, live): the tests are told to run the full suite"
    # P2 pure deletion: rc 0, no verify, one note, the coverage step skipped too
    live_seed "p2$stack" "$stack" full; live_push origin :old; check 0 "$EC" "P2 ($stack, live): git push origin :old passes ($OUT)"
    lacks "static-ran" "$OUT" "P2 ($stack, live): no static part"
    lacks "tests-ran" "$OUT" "P2 ($stack, live): no test part"
    has "only deletes" "$OUT" "P2 ($stack, live): the note is printed"
    has "coverage skipped: the push only deletes" "$OUT" "P2 ($stack, live): the coverage step is skipped with its own note"
    live_seed "p2t$stack" "$stack" full tracked; live_push origin :old; check 0 "$EC" "P2 ($stack, live): with tracking refs a pure deletion passes too ($OUT)"
    lacks "static-ran" "$OUT" "P2 ($stack, live): with tracking refs no static part runs on a deletion"
    # the marker never outlives its push: a content push right after still runs everything
    live_commit c2; live_push origin main; check 0 "$EC" "P2 ($stack, live): a content push after a deletion passes ($OUT)"
    has "tests-ran" "$OUT" "P2 ($stack, live): the next content push is gated"
    lacks "coverage skipped: the push only deletes" "$OUT" "P2 ($stack, live): no stale skip on the next push"
    # P2a deletion with the other cheap pre-push jobs present as the real seeded scripts: all of them exit 0 on an empty file set (no false failure), and the push passes
    live_seed "p2a$stack" "$stack" full
    for sc in check-workarounds.sh check-change-size.sh check-contract.sh check-docs.sh gate-ratchet.sh; do cp "$SK/template/scripts/$sc" "$D/scripts/"; done
    docname=README; printf '# demo\n' > "$D/$docname.md"
    printf '    workarounds:\n      run: bash scripts/check-workarounds.sh\n    change-size:\n      run: bash scripts/check-change-size.sh\n    contract:\n      run: bash scripts/check-contract.sh\n    docs-check:\n      run: bash scripts/check-docs.sh\n    gate-ratchet:\n      run: bash scripts/gate-ratchet.sh auto\n    changelog:\n      run: bash scripts/check-shared-gates.sh changelog\n' >> "$D/lefthook.yml"
    (cd "$D" && git add -A && git commit -q -m jobs)
    live_push origin :old; check 0 "$EC" "P2a ($stack, live): a pure deletion with the other pre-push jobs present passes ($OUT)"
    lacks "tests-ran" "$OUT" "P2a ($stack, live): still no test part"
    has "change-size" "$OUT" "P2a ($stack, live): the other jobs ran"
    lacks "FAIL" "$OUT" "P2a ($stack, live): no other job reports a failure"
    # P2b no stdin at all (a manual lefthook run pre-push): both parts run, the suite is the full one, never a skip
    live_seed "p2b$stack" "$stack" full; live_commit c7
    OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$D/bin:$PATH" "$LHBIN" run pre-push < /dev/null 2>&1); EC=$?
    check 0 "$EC" "P2b ($stack, live): a manual run with no stdin passes ($OUT)"
    has "static-ran" "$OUT" "P2b ($stack, live): the static part ran"
    has "full=1" "$OUT" "P2b ($stack, live): the tests ran as the full suite"
    lacks "only deletes" "$OUT" "P2b ($stack, live): not taken for a deletion"
    : > "$D/bad-lint"
    OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS PATH="$D/bin:$PATH" "$LHBIN" run pre-push < /dev/null 2>&1); EC=$?
    check 1 "$EC" "P2b ($stack, live): a manual run with no stdin still refuses a lint error ($OUT)"
    # P3 mixed push: delete old, update main with content; a planted lint error refuses it
    live_seed "p3$stack" "$stack" full; live_commit c3; : > "$D/bad-lint"
    live_push origin :old main; check 1 "$EC" "P3 ($stack, live): a delete plus a content update with a lint error is refused ($OUT)"
    has "lint-error planted" "$OUT" "P3 ($stack, live): the static check ran for the content ref"
    rm -f "$D/bad-lint"; live_push origin :old main; check 0 "$EC" "P3 ($stack, live): the same mixed push without the lint error passes ($OUT)"
    has "tests-ran" "$OUT" "P3 ($stack, live): the tests ran for the content ref"
    # P5 normal update push
    live_seed "p5$stack" "$stack" full; live_commit c5; live_push origin main; check 0 "$EC" "P5 ($stack, live): an update push passes ($OUT)"
    has "full=no" "$OUT" "P5 ($stack, live): the related run stays allowed"
    # P6 new branch on a non-empty remote
    live_seed "p6$stack" "$stack" full; (cd "$D" && git checkout -q -b topic); live_commit c6; live_push origin topic; check 0 "$EC" "P6 ($stack, live): a new branch on a remote with refs passes ($OUT)"
    has "full=no" "$OUT" "P6 ($stack, live): the related run stays allowed"
  done
fi

# no tests yet: no test:ci script, no runner, no test file -> the tests part is skipped with a NOTE and the push passes; any one of the three brings the tests back
cp "$(dirname "$RV")/lib.sh" "$T/scripts/lib.sh"
mkdir -p "$T/nt" && cp -R "$T/scripts" "$T/nt/scripts"
printf '{ "name": "x", "scripts": { "check": "true" } }\n' > "$T/nt/package.json"
ntrun() { OUT=$(cd "$T/nt" && PATH="$T/bin:$PATH" bash scripts/run-verify.sh ts origin 2>&1 < /dev/null); EC=$?; }
ntrun; check 0 "$EC" "no tests yet: the push passes ($OUT)"
has "NOTE no tests yet" "$OUT" "no tests yet: the skip is named"
lacks "tests-ran" "$OUT" "no tests yet: check-affected-tests.sh does not run"
has "static-ran run check" "$OUT" "no tests yet: the static checks still run"
printf '{ "name": "x", "scripts": { "check": "true", "test:ci": "vitest" } }\n' > "$T/nt/package.json"
ntrun; has "tests-ran ts origin" "$OUT" "a test:ci script: the tests run"
printf '{ "name": "x", "devDependencies": { "jest": "30.0.0" } }\n' > "$T/nt/package.json"
ntrun; has "tests-ran ts origin" "$OUT" "a jest dependency: the tests run"
printf '{ "name": "x" }\n' > "$T/nt/package.json"; mkdir -p "$T/nt/src"; : > "$T/nt/src/a.spec.ts"
ntrun; has "tests-ran ts origin" "$OUT" "a test file: the tests run"

echo "seeded-run-verify: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
