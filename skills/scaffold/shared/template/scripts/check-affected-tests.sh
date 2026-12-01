#!/usr/bin/env bash
# Pre-push test run: check-affected-tests.sh <ts|py>
# Runs the tests a push can have changed, and the full suite in every other case. CI always runs the full suite, so nothing is dropped, only done later.
# The related run is chosen only when every changed file is on a fixed allow-list: a source file under src/ or a test file (ts), or a test file under test/ (py), and the file still exists as a plain file. Any other change makes the full suite run: a config, a lockfile, package.json, a setup or mock or fixture file, a type declaration, a deleted or renamed file, a path with an unusual character, a file the vitest setupFiles or globalSetup lines name, a base branch that cannot be found, a diff that cannot be read, or no changed file at all.
# ts runs `pnpm run test:ci --changed <merge-base>`: the project's own CI test script with its coverage floor, limited by vitest to the tests that import a changed file. py runs the changed test files with the same --cov options as the full run.
# When the related run fails the full suite runs too and its result is the result: a coverage floor measured on a few files can fail where the whole project passes, and a related run that finds no test must not pass for the push.
# Nothing here changes a threshold, a floor or a CI step. A test that the related run skips still runs in CI.
set -uo pipefail

stack=${1:-}
case "$stack" in
  ts | py) ;;
  *)
    echo "check-affected-tests: usage: check-affected-tests.sh <ts|py>" >&2
    exit 1
    ;;
esac

run_full() {
  case "$stack" in
    ts) pnpm run test:ci ;;
    py) python -m pytest test/ --cov=src -q ;;
  esac
}

# Prints why the full suite runs, runs it and ends with its exit code.
full_because() {
  echo "check-affected-tests: running the full suite: $1"
  run_full
  exit $?
}

git rev-parse --git-dir >/dev/null 2>&1 || full_because "not a git repository"

base=""
for cand in '@{upstream}' origin/HEAD origin/main origin/master; do
  if git rev-parse --verify -q "$cand^{commit}" >/dev/null 2>&1; then
    base=$cand
    break
  fi
done
[ -n "$base" ] || full_because "no base branch found (a first push, or origin is not fetched)"
mb=$(git merge-base "$base" HEAD 2>/dev/null) || full_because "no common ancestor with $base"
[ -n "$mb" ] || full_because "no common ancestor with $base"

tracked=$(git diff --no-renames --name-only "$mb" -- 2>/dev/null) || full_because "cannot list the files changed since $base"
untracked=$(git ls-files --others --exclude-standard 2>/dev/null) || full_because "cannot list the untracked files"
changed=$tracked
if [ -n "$untracked" ]; then
  changed=$changed$'\n'$untracked
fi

# The files the vitest config names as setup files run before every test, so the import graph does not reach them.
setup_text=""
if [ "$stack" = ts ]; then
  for cfg in vitest.config.* vite.config.* vitest.workspace.*; do
    [ -f "$cfg" ] || continue
    setup_text=$setup_text$'\n'$(grep -h -A4 -E 'setupFiles|globalSetup' "$cfg" 2>/dev/null || true)
  done
fi

# allowed <path>: succeeds only for a file the related run covers.
allowed() {
  local p=$1 base_name
  case "$p" in
    '' | *[!A-Za-z0-9_./@+-]*) return 1 ;;
    /* | ../* | */../* | -*) return 1 ;;
  esac
  [ -f "$p" ] || return 1
  [ ! -L "$p" ] || return 1
  case "$stack" in
    ts)
      case "$p" in
        src/test/* | */__mocks__/* | */__fixtures__/* | *.d.ts | *setup* | *.config.*) return 1 ;;
        src/*.ts | src/*.tsx | test/*.test.ts | test/*.test.tsx | test/*.spec.ts | test/*.spec.tsx) ;;
        *) return 1 ;;
      esac
      base_name=${p##*/}
      case "$setup_text" in
        *"$p"* | *"/$base_name"*) return 1 ;;
      esac
      return 0
      ;;
    py)
      case "$p" in
        test/*test_*.py | test/*_test.py) return 0 ;;
        *) return 1 ;;
      esac
      ;;
  esac
  return 1
}

n=0
files=()
while IFS= read -r f; do
  [ -n "$f" ] || continue
  allowed "$f" || full_because "$f is not a source or test file the related run covers"
  n=$((n + 1))
  files+=("$f")
done <<EOF
$changed
EOF
[ "$n" -gt 0 ] || full_because "no changed file against $base"

echo "check-affected-tests: $n changed file(s) since $base, running the related tests; CI runs the full suite"
related_rc=0
case "$stack" in
  ts) pnpm run test:ci --changed "$mb" || related_rc=$? ;;
  py)
    tests=()
    for f in "${files[@]}"; do
      case "$f" in
        test/*) tests+=("$f") ;;
      esac
    done
    python -m pytest "${tests[@]}" --cov=src -q || related_rc=$?
    ;;
esac
[ "$related_rc" -eq 0 ] && exit 0
full_because "the related run failed (exit $related_rc); the full suite decides"
