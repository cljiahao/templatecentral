#!/usr/bin/env bash
# scripts/merge-ready.test.sh — tests for scripts/merge-ready.sh with a stub gh and a stub git (TC_TEST=1 seams).
# Usage: bash scripts/merge-ready.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "merge-ready.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "merge-ready.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/merge-ready-test.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
SCRIPT="$REPO_ROOT/scripts/merge-ready.sh"
H=$(printf 'a%.0s' {1..40})
H2=$(printf 'b%.0s' {1..40})
MAIN=$(printf '1%.0s' {1..40})
OLD=$(printf '2%.0s' {1..40})

cat > "$T/gh" << 'STUB'
#!/usr/bin/env bash
# stub gh: serves fixture files from $FIX by endpoint; $FIX/mode can force a failure.
if [ "$1" = pr ]; then [ -f "$FIX/pr-url" ] && { cat "$FIX/pr-url"; exit 0; }; exit 1; fi
if [ "$1" = repo ]; then [ -f "$FIX/no-repo-view" ] && exit 1; echo "acme/widgets"; exit 0; fi
[ "$1" = api ] || exit 9
shift
[ "$1" = --paginate ] && shift
ep="$1"
case "$(cat "$FIX/mode" 2> /dev/null)" in
  fail) exit 1 ;;
  empty) exit 0 ;;
  garbage) echo '{{not json'; exit 0 ;;
esac
case "$ep" in
  */pulls/*/files*) cat "$FIX/files.txt" ;;
  */pulls/*) cat "$FIX/pr.json" ;;
  */actions/runs/*/jobs*) id="${ep#*/actions/runs/}"; id="${id%%/*}"; cat "$FIX/jobs-$id.json" ;;
  */actions/runs\?*) cat "$FIX/runs.json" ;;
  *) exit 8 ;;
esac
STUB
cat > "$T/git" << 'STUB'
#!/usr/bin/env bash
# stub git: fetch, rev-parse origin/main, ls-tree and show over $FIX/wf.
case "$1" in
  fetch) [ -f "$FIX/fetch-fail" ] && exit 1; exit 0 ;;
  remote) [ -f "$FIX/remote-url" ] || exit 1; cat "$FIX/remote-url" ;;
  rev-parse) cat "$FIX/main.txt" ;;
  ls-tree) for f in "$FIX"/wf/*; do echo ".github/workflows/$(basename "$f")"; done ;;
  show) cat "$FIX/wf/$(basename "${2#origin/main:}")" ;;
  *) exit 9 ;;
esac
STUB
chmod +x "$T/gh" "$T/git"

# run <id> <file> <number> <status> <conclusion> <base> [pr]: one workflow run object.
run() {
  jq -n -c --argjson id "$1" --arg path ".github/workflows/$2" --argjson num "$3" --arg st "$4" --arg c "$5" --arg b "$6" --arg h "$H" --argjson pr "${7:-7}" \
    '{id:$id, path:$path, run_number:$num, status:$st, conclusion:(if $c == "" then null else $c end), head_sha:$h, pull_requests:[{number:$pr, base:{sha:$b}}]}'
}
# jobs <id> <name:status:conclusion>...: the jobs listing of one run.
jobs() {
  local id="$1" j=() spec
  shift
  for spec in "$@"; do
    IFS=: read -r n s c <<< "$spec"
    j+=("$(jq -n -c --arg n "$n" --arg s "$s" --arg c "$c" '{name:$n, status:$s, conclusion:(if $c == "" then null else $c end)}')")
  done
  printf '%s\n' "${j[@]+"${j[@]}"}" | jq -s -c '{total_count:length, jobs:.}' > "$FIX/jobs-$id.json"
}
# mk <name>: a green fixture: two unfiltered workflows at the main tip, one path-filtered workflow with no run and no match.
mk() {
  FIX="$T/$1"
  export FIX
  mkdir -p "$FIX/wf"
  printf 'name: A\non:\n  pull_request:\n    types: [opened, synchronize, reopened]\njobs: {}\n' > "$FIX/wf/ci.yml"
  printf 'name: B\non:\n  push:\n    branches: [main]\n  pull_request:\njobs: {}\n' > "$FIX/wf/lint.yml"
  printf 'name: C\non:\n  pull_request:\n    paths:\n      - "skills/**"\n      - "scripts/x.sh"\njobs: {}\n' > "$FIX/wf/paths.yml"
  printf 'name: D\non:\n  schedule:\n    - cron: "0 2 1 * *"\njobs: {}\n' > "$FIX/wf/cron.yml"
  printf '%s\n' "$MAIN" > "$FIX/main.txt"
  printf 'other.dat\n' > "$FIX/files.txt"
  jq -n -c --arg h "$H" '{state:"open", base:{ref:"main"}, head:{sha:$h}}' > "$FIX/pr.json"
  setruns "$(run 101 ci.yml 5 completed success "$MAIN")" "$(run 102 lint.yml 5 completed success "$MAIN")"
  jobs 101 "build:completed:success" "test:completed:success"
  jobs 102 "lint:completed:success"
}
setruns() { printf '%s\n' "$@" | jq -s -c '{total_count:length, workflow_runs:.}' > "$FIX/runs.json"; }
# go <arg>...: run the script with the stubs; sets OUT and RC.
go() {
  OUT=$(TC_TEST=1 TC_GH="$T/gh" TC_GIT="$T/git" bash "$SCRIPT" "$@" 2> /dev/null)
  RC=$?
}

mk p1; go 7 "$H"
check "READY 7 $H base=$MAIN|0" "$OUT|$RC" "P1 all green at the main tip"

mk p2; setruns "$(run 101 ci.yml 5 completed success "$OLD")" "$(run 102 lint.yml 5 completed success "$OLD")"; go 7 "$H"
check "STALE-BASE|1" "${OUT%% *}|$RC" "P2 green but tested an older main"

mk p3; go 7 "$H2"
check "HEAD-MOVED|1" "${OUT%% *}|$RC" "P3 head differs"

mk p4; jobs 101 "build:completed:success" "test:completed:failure"; go 7 "$H"
check "NOT-GREEN test failure|1" "$OUT|$RC" "P4 one failed job"

mk p5; jobs 101 "build:completed:success" "test:in_progress:"; go 7 "$H"
check "PENDING test|1" "$OUT|$RC" "P5 one job in progress"
mk p5b; setruns "$(run 101 ci.yml 5 in_progress '' "$MAIN")" "$(run 102 lint.yml 5 completed success "$MAIN")"; go 7 "$H"
check "PENDING .github/workflows/ci.yml|1" "$OUT|$RC" "P5 run in progress"

mk p6; setruns "$(run 90 ci.yml 4 completed cancelled "$OLD")" "$(run 101 ci.yml 5 completed success "$MAIN")" "$(run 102 lint.yml 5 completed success "$MAIN")"
jobs 90 "build:completed:failure"; go 7 "$H"
check "READY 7 $H base=$MAIN|0" "$OUT|$RC" "P6 an older cancelled run does not count"

mk p7; setruns "$(run 90 ci.yml 4 completed success "$MAIN")" "$(run 101 ci.yml 5 completed failure "$MAIN")" "$(run 102 lint.yml 5 completed success "$MAIN")"
jobs 101 "build:completed:failure"; go 7 "$H"
check "NOT-GREEN .github/workflows/ci.yml failure|1" "$OUT|$RC" "P7 newer failure after older success"

mk p8; setruns "$(run 101 ci.yml 5 completed success "$MAIN")"; go 7 "$H"
check "NO-RUN .github/workflows/lint.yml|1" "$OUT|$RC" "P8 workflow with no run"
mk p8b; printf 'skills/x/SKILL.md\n' > "$FIX/files.txt"; go 7 "$H"
check "NO-RUN .github/workflows/paths.yml|1" "$OUT|$RC" "P8 path-filtered workflow with a matching change and no run"

for m in fail empty garbage; do
  mk "p9$m"; echo "$m" > "$FIX/mode"; go 7 "$H"
  check "UNKNOWN|1" "${OUT%% *}|$RC" "P9 gh $m"
done
mk p9j; printf 'x' > "$FIX/jobs-102.json"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "P9 jobs listing unparseable"
mk p9f; touch "$FIX/fetch-fail"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "P9 git fetch fails"
mk p9m; printf 'not-a-sha\n' > "$FIX/main.txt"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "P9 main tip unreadable"
mk p9n; jq -n -c --arg h "$H" '{total_count:0, workflow_runs:[]}' > "$FIX/runs.json"; go 7 "$H"
check "NO-RUN|1" "${OUT%% *}|$RC" "no runs at all"
mk p9o; setruns "$(run 101 ci.yml 5 completed success "$MAIN" 99)" "$(run 102 lint.yml 5 completed success "$MAIN")"; go 7 "$H"
check "NO-RUN|1" "${OUT%% *}|$RC" "a run that belongs to another PR does not count"
mk p9p; printf '{"total_count":0,"jobs":[]}\n' > "$FIX/jobs-101.json"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "a run with no jobs"

mk p10; setruns "$(run 101 ci.yml 5 completed success "$MAIN")" "$(run 102 lint.yml 5 completed success "$OLD")"; go 7 "$H"
check "STALE-BASE|1" "${OUT%% *}|$RC" "P10 one workflow at the new base, one at the old"

mk p11a; jq -n -c --arg h "$H" '{state:"closed", base:{ref:"main"}, head:{sha:$h}}' > "$FIX/pr.json"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "P11 PR closed"
mk p11b; jq -n -c --arg h "$H" '{state:"open", base:{ref:"dev"}, head:{sha:$h}}' > "$FIX/pr.json"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "P11 base is not main"

mk p12; jobs 101 "build:completed:success" "test:completed:skipped"; go 7 "$H"
check "NOT-GREEN test skipped|1" "$OUT|$RC" "P12 skipped job not in the allow-list"
mk p12b; setruns "$(run 101 ci.yml 5 completed skipped "$MAIN")" "$(run 102 lint.yml 5 completed success "$MAIN")"; go 7 "$H"
check "NOT-GREEN|1" "${OUT%% *}|$RC" "P12 skipped run"

mk p13; go 7; check "|2" "$OUT|$RC" "P13 one argument"
go 7 "$H" extra; check "|2" "$OUT|$RC" "P13 three arguments"
go 7 abc123; check "|2" "$OUT|$RC" "P13 short sha"
go x "$H"; check "|2" "$OUT|$RC" "P13 PR not a number"
go 7 "$(printf %s "$H" | tr a-f A-F)"; check "|2" "$OUT|$RC" "P13 upper-case sha"

# a filter the script cannot evaluate, with no run, is UNKNOWN (fail closed)
mk p14; printf 'name: E\non:\n  pull_request:\n    paths-ignore: ["docs/**"]\njobs: {}\n' > "$FIX/wf/ign.yml"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% *}|$RC" "paths-ignore with no run"
# a run from a workflow the repo list does not hold is judged too
mk p15; setruns "$(run 101 ci.yml 5 completed success "$MAIN")" "$(run 102 lint.yml 5 completed success "$MAIN")" "$(run 103 new.yml 1 completed failure "$MAIN")"; jobs 103 "x:completed:failure"; go 7 "$H"
check "NOT-GREEN|1" "${OUT%% *}|$RC" "a run of a workflow only the PR adds"

# the repository is derived, never hard-coded: the PR url first, then gh repo view, the origin remote second, UNKNOWN when neither answers.
cat > "$T/gh-log" << 'STUB'
#!/usr/bin/env bash
# gh stub that records every api endpoint it is asked for, then defers to the main stub.
[ "$1" = api ] && echo "$2" >> "$FIX/endpoints"
exec "$GH_REAL" "$@"
STUB
chmod +x "$T/gh-log"
mk r1; GH_REAL="$T/gh" TC_TEST=1 TC_GH="$T/gh-log" TC_GIT="$T/git" bash "$SCRIPT" 7 "$H" > /dev/null 2>&1
check "repos/acme/widgets/pulls/7" "$(head -n 1 "$FIX/endpoints")" "R1 the repo comes from gh repo view"
mk r2; : > "$FIX/no-repo-view"; echo "https://example.invalid/team/proj.git" > "$FIX/remote-url"
GH_REAL="$T/gh" TC_TEST=1 TC_GH="$T/gh-log" TC_GIT="$T/git" bash "$SCRIPT" 7 "$H" > /dev/null 2>&1
check "repos/team/proj/pulls/7" "$(head -n 1 "$FIX/endpoints")" "R2 gh repo view fails: the origin remote is used"
mk r4; echo "https://github.com/upstream/real/pull/7" > "$FIX/pr-url"
GH_REAL="$T/gh" TC_TEST=1 TC_GH="$T/gh-log" TC_GIT="$T/git" bash "$SCRIPT" 7 "$H" > /dev/null 2>&1
check "repos/upstream/real/pulls/7" "$(head -n 1 "$FIX/endpoints")" "R4 the PR base repo wins over the checkout repo"
mk r3; : > "$FIX/no-repo-view"; go 7 "$H"
check "UNKNOWN|1" "${OUT%% cannot*}|$RC" "R3 no repository known: UNKNOWN"

echo "merge-ready: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
