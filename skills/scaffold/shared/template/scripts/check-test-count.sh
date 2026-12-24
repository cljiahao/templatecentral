#!/usr/bin/env bash
# Test-count guard: check-test-count.sh [--no-write] [--report FILE]. Fails when fewer tests run than the committed baseline, so a suite cannot go green by losing tests.
# The count is what the runner itself reports as run: vitest passed plus failed, pytest testcases without a skipped child. Skipped, todo, xfail-as-skip and filtered tests never count; a failing test still does, the test steps own pass or fail. No source is grepped.
# The baseline is .claude/test-count.txt, one line "min_tests <whole number above 0>", an optional trailing '# comment' on that line, and any other line a comment. The file must be a regular file with LF line endings and exactly one min_tests line.
# A count below the baseline fails (exit 1) and prints both numbers. Lowering the baseline is a deliberate edit of that file in the same commit that removes the test; the gate never lowers it.
# A count above the baseline passes. Run by hand the gate raises min_tests to the new count; with --no-write (CI) it only reports, so a CI run never edits a tracked file. No git hook runs it, so pre-commit and pre-push never raise the baseline on any stack.
# Fails closed (exit 2): an unknown stack, a missing or malformed baseline, a runner that wrote no report, an unparseable report, a count of zero, an unknown option.
# --report FILE reads the vitest JSON report (--reporter=json) or the pytest junit XML a CI job already wrote, instead of running the suite. Without it the gate runs the runner once.
# No tests (TypeScript): skipped (exit 0) only when the baseline is 1 or missing and no earlier commit (HEAD, merge base, HEAD^1 on the base branch) had a test file, runner or test:ci; otherwise exit 1. A history it cannot read is exit 2.
# The stack is the top-level "stack" key of .claude/harness.json (a frozen file) at the two-space indent the template writes; any other indent fails closed (exit 2). Never a guess: vitest for nextjs, vite-react and nestjs, pytest for fastapi. Run it from the project root.
# Will not catch: a removal two or more commits behind a push straight to the base branch with a baseline of 1, a test whose body asserts nothing (the assertless gate), a test moved into a folder the default runner config does not collect and the baseline edited to match (the diff shows the edit).
# Exit: 0 at or above the baseline, 1 below it, 2 it could not measure.
set -uo pipefail
export LC_ALL=C

die() {
  printf 'check-test-count: %s\n' "$1" >&2
  exit 2
}

write=1
report=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --no-write) write=0 ;;
    --report)
      [ "$#" -ge 2 ] || die "--report needs a file"
      report=$2
      shift
      ;;
    *) die "unknown argument '$1'. Usage: check-test-count.sh [--no-write] [--report FILE]" ;;
  esac
  shift
done

baseline_file=.claude/test-count.txt
[ -f .claude/harness.json ] || die ".claude/harness.json is missing, so the stack is unknown. Run from the project root, or restore it with the harness refresh (templatecentral:migrate)."
stack=$(sed -n '/^  "stack"[[:space:]]*:/{s/^  "stack"[[:space:]]*:[[:space:]]*"\([^"]*\)".*$/\1/p;q;}' .claude/harness.json) || die "cannot read .claude/harness.json"
case "$stack" in
  nextjs | vite-react | nestjs) runner=vitest ;;
  fastapi) runner=pytest ;;
  *) die ".claude/harness.json has no \"stack\" of nextjs, vite-react, nestjs or fastapi (got '$stack')." ;;
esac

# read_baseline: sets baseline from a well-formed baseline file, else dies.
read_baseline() {
  [ -f "$baseline_file" ] && [ ! -L "$baseline_file" ] || die "$baseline_file is missing or not a regular file. Restore it from git; to start one, create it with the single line 'min_tests <count of tests your suite runs>'."
  if grep -q "$(printf '\r')" "$baseline_file"; then die "carriage return in $baseline_file: save it with LF line endings."; fi
  if [ "$(awk '$1 == "min_tests" { n++ } END { print n + 0 }' "$baseline_file")" -ne 1 ]; then die "$baseline_file needs exactly one 'min_tests <number>' line."; fi
  awk '/^[[:space:]]*$/ || /^[[:space:]]*#/ || $1 == "min_tests" { next } { bad = 1 } END { exit bad ? 1 : 0 }' "$baseline_file" || die "$baseline_file holds a line that is neither a comment nor 'min_tests <number>'."
  baseline=$(awk '$1 == "min_tests" { $1 = ""; sub(/#.*$/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit }' "$baseline_file") || die "cannot read $baseline_file"
  case "$baseline" in
    '' | *[!0-9]* | 0* | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]*) die "$baseline_file needs 'min_tests <whole number above 0, 7 digits at most, no leading zeros>' (got '$baseline')." ;;
  esac
}

# base_rev_list: the commits whose files say whether the project had tests before: HEAD, the merge base with the base branch and, when that is HEAD itself (on the base branch), HEAD^1. The base is the pipeline's target branch, else lib.sh resolve_base. A repository with no commit has none; a genuine first push has HEAD only. Anything else it cannot read dies.
base_rev_list() {
  local target base="" mb head fp=0
  git rev-parse --git-dir > /dev/null 2>&1 || die "no tests, and this is not a git repository, so a removed suite cannot be told from a project that never had one."
  if ! head=$(git rev-parse --verify --quiet 'HEAD^{commit}'); then
    [ -z "$(git for-each-ref --count=1)" ] || die "no tests, and HEAD names no commit while the repository has refs, so a removed suite cannot be told from a project that never had one."
    return 0
  fi
  echo "$head"
  target=${GITHUB_BASE_REF:-${SYSTEM_PULLREQUEST_TARGETBRANCHNAME:-${SYSTEM_PULLREQUEST_TARGETBRANCH:-}}}
  target=${target#refs/heads/}
  # An edited, older lib.sh has no base_key: resolve_base may then drop a configured base. A rewritten base_key is not caught.
  if [ -z "$target" ] && ! (. scripts/lib.sh && declare -F base_key) > /dev/null 2>&1 && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
    die "scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) may be ignored: take the current scripts/lib.sh (templatecentral:migrate)"
  fi
  if [ -n "$target" ]; then
    git rev-parse --verify --quiet "refs/remotes/origin/$target^{commit}" > /dev/null || die "no tests, and origin/$target is not here: fetch full history (fetch-depth 0)."
    base=origin/$target
  elif ! base=$(. scripts/lib.sh && resolve_base); then
    (. scripts/lib.sh && first_push) > /dev/null 2>&1 || fp=$?
    [ "$fp" -eq 0 ] || die "no tests, and no base branch to compare with, so a removed suite cannot be told from a project that never had one: fetch it (git fetch origin, CI needs fetch-depth 0), or set git config protostar.base origin/<branch>."
    return 0
  fi
  mb=$(git merge-base "refs/remotes/$base" HEAD 2> /dev/null) || die "no tests, and no merge base with $base: fetch full history (fetch-depth 0)."
  echo "$mb"
  [ "$mb" = "$head" ] || return 0
  git rev-parse --verify --quiet 'HEAD^1^{commit}' && return 0
  [ "$(git rev-parse --is-shallow-repository)" = false ] || die "no tests, and this shallow checkout has no parent of HEAD to compare with: fetch full history (fetch-depth 0)."
}

# rev_testless <rev>: succeeds when that commit's copy of this folder passes ts_no_tests (or has no package.json). The same rule judges it: its package.json and one stand-in file for any test file are put in a scratch folder.
rev_testless() {
  local d="$tmp/rev"
  rm -rf "$d" && mkdir -p "$d" || die "cannot create a temporary folder"
  git ls-tree -r -z --name-only "$1" > "$tmp/names" || die "cannot list the files of $1"
  tr '\0' '\n' < "$tmp/names" | awk '!/(^|\/)node_modules\//' > "$tmp/files" || die "cannot list the files of $1"
  if grep -qE '\.(test|spec)\.[cm]?[jt]sx?$' "$tmp/files"; then return 1; fi
  grep -qx 'package\.json' "$tmp/files" || return 0
  git show "$1:./package.json" > "$d/package.json" || die "cannot read package.json of $1"
  (. scripts/lib.sh && ts_no_tests "$d") > /dev/null 2>&1
}

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-test-count.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$tmp"' EXIT

# A TypeScript project with no tests (ts_no_tests in scripts/lib.sh, which fails closed: the gate then runs as before). It is skipped only in the state adoption leaves a project that never had tests: a baseline of 1 or none, and no test before. A higher recorded baseline, or tests in an earlier commit, fails: the tests were removed.
if [ "$runner" = vitest ] && [ -f scripts/lib.sh ] && (. scripts/lib.sh 2> /dev/null && declare -F ts_no_tests > /dev/null && ts_no_tests .); then
  restore="Restore the tests, the test runner and the test:ci script from git."
  if [ -e "$baseline_file" ] || [ -L "$baseline_file" ]; then
    read_baseline
    if [ "$baseline" != 1 ]; then
      echo "check-test-count: 0 tests, baseline $baseline in $baseline_file: there is no test, runner or test:ci script. $restore" >&2
      exit 1
    fi
  fi
  revs=$(base_rev_list) || exit 2
  for rev in $revs; do
    rev_testless "$rev" && continue
    echo "check-test-count: no tests now, but this project had tests (commit $rev). $restore" >&2
    exit 1
  done
  echo "check-test-count: NOTE no tests yet (no test:ci script, no vitest or jest dependency, no test file): nothing to count, skipped. Add tests and the test:ci line of the stack template package.json (migrate adopt-install.md step 7) and the gate runs."
  exit 0
fi

read_baseline

# pick_py: the project environment's python first ($VIRTUAL_ENV/bin/python when set, then .venv/bin/python), then python, then python3; a candidate counts only if it starts (a pyenv shim with no version set is on PATH but fails with "python: command not found").
pick_py() {
  local c
  for c in "${VIRTUAL_ENV:+$VIRTUAL_ENV/bin/python}" .venv/bin/python python python3; do
    [ -n "$c" ] || continue
    if "$c" -I -c 'pass' > /dev/null 2>&1; then py=$c; return 0; fi
  done
  die "no working python to run pytest or read the report. Activate the project environment (source .venv/bin/activate) or create it: uv venv && uv pip install --require-hashes -r requirements.txt"
}

if [ -z "$report" ]; then
  if [ "$runner" = vitest ]; then
    report=$tmp/report.json
    pnpm exec vitest run --reporter=json --outputFile.json="$report" > "$tmp/run.log" 2>&1 || true
  else
    dirs=$(bash scripts/py-test-dirs.sh) || die "no test folder to run (py-test-dirs.sh above)"
    pick_py
    report=$tmp/report.xml
    # Splitting on spaces is safe only because py-test-dirs.sh prints a closed list (test/, tests/) with no space in any name.
    printf '%s\n' "$dirs" > "$tmp/dirs.txt"
    IFS=' ' read -r -a dir_args < "$tmp/dirs.txt"
    "$py" -m pytest "${dir_args[@]}" -q -p no:cacheprovider --junitxml="$report" > "$tmp/run.log" 2>&1 || true
  fi
fi
if [ ! -s "$report" ]; then
  [ ! -s "$tmp/run.log" ] || tail -n 15 "$tmp/run.log" >&2
  die "the runner wrote no test report ($report), so the tests could not be counted."
fi

if [ "$runner" = vitest ]; then
  count=$(node -e '
    const r = JSON.parse(require("node:fs").readFileSync(process.argv[1], "utf8"));
    if (!r || !Array.isArray(r.testResults)) throw new Error("no testResults array");
    let n = 0;
    for (const f of r.testResults) {
      if (!Array.isArray(f.assertionResults)) throw new Error("a file result has no assertionResults");
      for (const t of f.assertionResults) if (t.status === "passed" || t.status === "failed") n++;
    }
    console.log(n);
  ' "$report" 2> "$tmp/err.txt") || die "cannot read the vitest JSON report $report: $(head -n 1 "$tmp/err.txt")"
else
  pick_py
  count=$("$py" -I -c '
import sys
import xml.etree.ElementTree as ET
root = ET.parse(sys.argv[1]).getroot()
cases = list(root.iter("testcase"))
print(sum(1 for c in cases if c.find("skipped") is None))
' "$report" 2> "$tmp/err.txt") || die "cannot read the pytest junit report $report: $(tail -n 1 "$tmp/err.txt")"
fi
case "$count" in
  '' | *[!0-9]*) die "the report $report gave no test count (got '$count')." ;;
esac
[ "$count" -gt 0 ] || die "the runner ran 0 tests (skipped and todo tests do not count). Baseline is $baseline."

if [ "$count" -lt "$baseline" ]; then
  printf 'check-test-count: %s tests ran, baseline %s in %s: %s fewer.\n' "$count" "$baseline" "$baseline_file" "$((baseline - count))" >&2
  printf 'check-test-count: a deleted, skipped or todo test, a pytest function no longer named test_*, or a file that no longer matches the test pattern of the runner lowers the count. Restore it. If the removal is intended, lower min_tests to %s in %s in the same commit, so review sees it.\n' "$count" "$baseline_file" >&2
  exit 1
fi
if [ "$count" -gt "$baseline" ]; then
  if [ "$write" = 1 ]; then
    awk -v n="$count" '$1 == "min_tests" { print "min_tests " n; next } { print }' "$baseline_file" > "$tmp/baseline.new" || die "cannot prepare the new $baseline_file"
    cat "$tmp/baseline.new" > "$baseline_file" || die "cannot write $baseline_file"
    echo "check-test-count: ok, $count tests ran; baseline raised $baseline -> $count in $baseline_file (commit it)."
  else
    echo "check-test-count: ok, $count tests ran, baseline $baseline in $baseline_file (CI only reports; no hook raises it, run bash scripts/check-test-count.sh by hand after a full test run, then commit the file)."
  fi
  exit 0
fi
echo "check-test-count: ok, $count tests ran, baseline $baseline."
