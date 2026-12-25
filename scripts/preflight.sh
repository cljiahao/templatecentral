#!/usr/bin/env bash
# scripts/preflight.sh — the fast static checks a branch head must pass before it is pushed.
# LOCAL CONVENIENCE ONLY. CI is the authority: this script never replaces, weakens or reorders a CI check,
# and a pass here does not make a head mergeable.
#
# Usage: bash scripts/preflight.sh [--changed [<base-ref>]] [--body <file>]
#   Runs the sixteen checks below in order, prints one `ok` or `FAIL` line per check with the seconds it took,
#   and runs every check even after one failed. A failed check also prints the last 15 lines of its output.
#   --changed [<base-ref>]  after the checks, print (never run) the gates scripts/run-gates.sh selects for
#                           the paths changed since the merge base of <base-ref> (default origin/main) and
#                           HEAD. Run those that finish in under 5 minutes; CI runs all of them.
#   --body <file>           a PR description file. Runs `process-rule-checks.sh sections`, which asks for the
#                           threat model, allow-list design and probe list sections when the diff touches a
#                           gate path (that script owns the gate-path rule; this one only calls it). The
#                           base is the one --changed names, else origin/main.
# Exit 0 every check passed, 1 a check failed, 2 the script cannot run (unknown argument, missing option
#   value, unreadable body file, not run from a repository checkout).
#
# Design: the list of checks is the literal list of `run_check` lines below, a closed allow-list. It is not
#   read from the environment or from a file, there is no option or environment variable that skips or
#   reorders a check, and an unknown argument is exit 2. A check whose script file (or program) is missing
#   is a FAIL, never a skip. scripts/preflight.test.sh pins the list to these sixteen commands, in this order.
# Not caught: a change that edits this script itself (CI runs the change's own copy, so review covers it);
#   a check that passes here and fails in CI because CI runs more (the full gate set, other tool versions;
#   the versions of shellcheck and actionlint are the exception: they are pinned in scripts/shellcheck-version.txt
#   and scripts/actionlint-version.txt, the same files CI installs from, and checked first, though findings that
#   differ between the OS builds of one version still slip through; the lint of the seeded CI templates is
#   scripts/test-ci-templates.sh, not this script).
set -uo pipefail
export LC_ALL=C

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." 2> /dev/null && pwd)" || {
  echo "preflight: cannot find the repository root" >&2
  exit 2
}
cd "$ROOT" || exit 2

changed=0
base="origin/main"
body=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --changed)
      changed=1
      shift
      if [ "$#" -gt 0 ]; then
        case "$1" in
          --*) ;;
          *)
            base="$1"
            shift
            ;;
        esac
      fi
      ;;
    --body)
      if [ "$#" -lt 2 ]; then
        echo "preflight: --body needs a file" >&2
        exit 2
      fi
      body="$2"
      shift 2
      ;;
    *)
      echo "preflight: unknown argument: $1" >&2
      echo "usage: bash scripts/preflight.sh [--changed [<base-ref>]] [--body <file>]" >&2
      exit 2
      ;;
  esac
done
if [ -n "$body" ] && [ ! -r "$body" ]; then
  echo "preflight: cannot read the body file: $body" >&2
  exit 2
fi

total=0
failed=0

# emit <label> <exit code> <seconds> <output>: one result line, then the last 15 lines of a failure.
emit() {
  total=$((total + 1))
  if [ "$2" -eq 0 ]; then
    printf 'ok   %4ss  %s\n' "$3" "$1"
  else
    failed=$((failed + 1))
    printf 'FAIL %4ss  %s\n' "$3" "$1"
    printf '%s\n' "$4" | tail -n 15 | sed 's/^/       | /'
  fi
}

# run_check <script file or program the command needs> '<command>': a missing need is a FAIL, never a skip.
run_check() {
  local need="$1" cmd="$2" start out rc
  start=$SECONDS
  case "$need" in
    */*)
      if [ ! -f "$need" ]; then
        emit "$cmd" 1 0 "missing: $need"
        return
      fi
      ;;
    *)
      if ! command -v "$need" > /dev/null 2>&1; then
        emit "$cmd" 1 0 "missing program: $need"
        return
      fi
      ;;
  esac
  out=$(bash -c "$cmd" 2>&1)
  rc=$?
  emit "$cmd" "$rc" $((SECONDS - start)) "$out"
}

run_check scripts/lint-skills.sh 'bash scripts/lint-skills.sh skills/'
run_check scripts/check-versions.sh 'bash scripts/check-versions.sh'
run_check scripts/validate-manifest.sh 'STRICT_DOC_SYNC=1 bash scripts/validate-manifest.sh .claude-plugin'
# The pinned shellcheck first: a local version that is not the one CI installs makes the checks below meaningless.
run_check scripts/install-shellcheck.sh 'bash scripts/install-shellcheck.sh --check'
run_check shellcheck 'shellcheck scripts/*.sh'
run_check shellcheck 'find skills/scaffold -path "skills/scaffold/*/template*" \( -name "*.sh" -o -name "*.envsh" \) -print0 | xargs -0 -r shellcheck --severity=warning || { echo "CI job validate-skills.yml: Scaffold template scripts parse and pass shellcheck"; exit 1; }'
# shellcheck disable=SC2016 # the commands run in bash -c, so $f must stay literal here
run_check shellcheck 'for f in skills/scaffold/shared/tc-copy.sh skills/migrate/general/quality-baseline.sh skills/migrate/general/harness-live.sh skills/migrate/general/harness-refresh.sh skills/migrate/general/harness-merge.sh skills/review/review/review-scope.sh skills/cleanup/remove-example/remove-example.sh; do [ -x "$f" ] || { echo "CI job validate-skills.yml, migrate/copy/review-scope/remove-example shellcheck steps: $f is missing or not executable"; exit 1; }; bash -n "$f" && shellcheck "$f" || { echo "CI job validate-skills.yml, migrate/copy/review-scope/remove-example shellcheck steps: $f"; exit 1; }; done'
run_check scripts/install-actionlint.sh 'bash scripts/install-shellcheck.sh --check && bash scripts/install-actionlint.sh --check && (shopt -s nullglob; actionlint -color .github/workflows/*.yml .github/workflows/*.yaml)'
run_check scripts/check-fences.py 'python3 scripts/check-fences.py --root .'
run_check scripts/check-fences.test.sh 'bash scripts/check-fences.test.sh'
run_check scripts/workflow-job-ids.test.sh 'bash scripts/workflow-job-ids.test.sh'
run_check scripts/run-gates.sh 'bash scripts/run-gates.sh --check'
run_check scripts/check-tests-wired.sh 'bash scripts/check-tests-wired.sh'
run_check scripts/check-template-comments.sh 'bash scripts/check-template-comments.sh'
run_check scripts/check-golden.sh 'bash scripts/check-golden.sh'
run_check scripts/changelog-check.sh 'bash scripts/changelog-check.sh origin/main || { echo "CI job changelog-fragment.yml: Require a changelog fragment"; exit 1; }'

if [ -n "$body" ]; then
  if [ ! -f scripts/process-rule-checks.sh ]; then
    emit "PR body sections ($body)" 1 0 "missing: scripts/process-rule-checks.sh"
  else
    start=$SECONDS
    out=$(env -u PR_BODY PR_BODY_FILE="$body" bash scripts/process-rule-checks.sh sections "$base" 2>&1)
    rc=$?
    emit "PR body sections ($body) against $base" "$rc" $((SECONDS - start)) "$out"
  fi
fi

if [ "$changed" -eq 1 ]; then
  echo
  echo "Affected gates (run those that finish in under 5 minutes; CI runs all)"
  if [ ! -f scripts/run-gates.sh ]; then
    emit "affected gates against $base" 1 0 "missing: scripts/run-gates.sh"
  else
    start=$SECONDS
    out=$(bash scripts/run-gates.sh --list --changed "$base" 2>&1)
    rc=$?
    if [ "$rc" -eq 0 ]; then
      printf '%s\n' "$out" | sed 's/^/  /'
    else
      emit "affected gates against $base" "$rc" $((SECONDS - start)) "$out"
    fi
  fi
fi

echo
if [ "$failed" -gt 0 ]; then
  echo "preflight: $failed of $total checks FAILED"
  exit 1
fi
echo "preflight: all $total checks ok"
exit 0
