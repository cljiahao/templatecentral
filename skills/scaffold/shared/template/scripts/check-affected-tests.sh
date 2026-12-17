#!/usr/bin/env bash
# Pre-push test run: check-affected-tests.sh <ts|py> [pushed-remote]
# Runs the tests a push can have changed, and the full suite in every other case. CI always runs the full suite, so nothing is dropped, only done later.
# The base is the remote's own default-branch commit, read with git ls-remote and fetched when it is not local. No local branch, upstream setting or remote-tracking ref is trusted, because an agent can forge each of them. When the base cannot be read or fetched, or has no common ancestor with HEAD, the full suite runs.
# The related run is chosen only when every changed file is on a fixed allow-list: a source file under src/ or a test file (ts), or a test file under test/, tests/ or src/tests/ that no other test file mentions (py), and the file still exists as a plain file. When the test config names setupFiles, globalSetup or setupFilesAfterEnv at all, only test files are on the list, because a setup file can import any source file. Any other change makes the full suite run: a config, a lockfile, package.json, a setup or mock or fixture file, a type declaration, a deleted or renamed file, a path with an unusual character, a base that cannot be proven, a diff that cannot be read, or no changed file at all.
# ts runs `pnpm run test:ci --changed <merge-base>`: the project's own CI test script with its coverage floor, limited by vitest to the tests that import a changed file, and it writes the coverage report the verify-coverage step reads. py runs the changed test files with the same --cov options as the full run.
# When the related run fails the full suite runs too and its result is the result: a coverage floor measured on a few files can fail where the whole project passes, and a related run that finds no test must not pass for the push. The full run rewrites the coverage report, so verify-coverage never reads a report from the failed run.
# The optional second argument is the name of the remote being pushed to (the hook passes its own first argument). Any name other than origin runs the full suite, because the base is read from origin only. The two git calls that reach the remote read no stdin, never prompt for a password or a host key (GIT_TERMINAL_PROMPT=0, ssh BatchMode added to the ssh command already set) and put -- before the remote name, so a remote that needs a login falls back to the full suite instead of hanging. A remote that answers with more than one default-branch line runs the full suite.
# Origin URL: the related run needs one plain https://, ssh:// or user@host:path URL with no push URL and no insteadOf or pushInsteadOf rewrite reaching it. A local path, file://, http://, git:// or a loopback host runs the full suite. Residual: an origin URL rewritten by editing it to another network host the attacker controls is not detected, because the URL is local git config.
# Limit: the script judges HEAD against the remote default branch, not the tips named on the pre-push stdin. A push of another local branch is judged by the checked-out branch. CI runs the full suite on every pushed branch.
# The full py run uses pytest-xdist (-n auto) when it is installed and the suite has at least 200 test functions: measured on an adopted 913-test project, 305 s serial and 121 s on 8 workers, because a few slow tests overlap. A failed parallel run is repeated serially, and that result decides.
# Why a red parallel run is repeated serially: a suite whose tests share state (one database file, one port) can fail only under parallel workers, and that must not block a push. The cost is paid on a red push only: the parallel run plus the full serial run (121 s plus 305 s in the measured project, against 305 s before); a green push pays the parallel run alone.
# TC_FORCE_FULL=1 in the environment (run-verify.sh sets it for a first push to a remote that lists no branch) runs the full suite whatever else is true.
# Nothing here changes a threshold, a floor or a CI step. A test that the related run skips still runs in CI.
set -uo pipefail

stack=${1:-}
case "$stack" in
  ts | py) ;;
  *)
    echo "check-affected-tests: usage: check-affected-tests.sh <ts|py> [pushed-remote]" >&2
    exit 1
    ;;
esac

# Splits the folder list printed by py-test-dirs.sh (test/, tests/ and src/tests/, separated by spaces) into the array pdirs_a, with no here-string and with globbing off.
split_dirs() {
  local w
  pdirs_a=()
  set -f
  for w in $1; do pdirs_a+=("$w"); done
  set +f
}

# A suite this size or larger runs on all cores when pytest-xdist is importable. Below it the worker start-up costs more than it saves, which is why the seeded suite stays serial. The same tests run, coverage is combined by pytest-cov, and a failed parallel run is repeated serially so a test that only fails under parallel load cannot block a push or hide a failure.
XDIST_MIN_TESTS=200
xdist_wanted() {
  local n
  python -c 'import xdist' > /dev/null 2>&1 || return 1
  n=$(grep -r -h -E '^[[:space:]]*(async[[:space:]]+)?def[[:space:]]+test_' --include='*.py' "${pdirs_a[@]%/}" 2> /dev/null | wc -l | tr -d ' ')
  [ "${n:-0}" -ge "$XDIST_MIN_TESTS" ]
}

run_full() {
  case "$stack" in
    ts) pnpm run test:ci ;;
    py)
      # The test folders come from py-test-dirs.sh, the same list the lint step and CI use; it fails when a folder holds no tests.
      pdirs=$(bash scripts/py-test-dirs.sh) || exit 1
      split_dirs "$pdirs"
      [ "${#pdirs_a[@]}" -gt 0 ] || exit 1
      if xdist_wanted; then
        echo "check-affected-tests: the suite has at least $XDIST_MIN_TESTS tests and pytest-xdist is installed: running it on all cores"
        python -m pytest "${pdirs_a[@]}" --cov=src -q -n auto && return 0
        echo "check-affected-tests: the parallel run failed; the serial run decides"
      fi
      python -m pytest "${pdirs_a[@]}" --cov=src -q
      ;;
  esac
}

# Prints why the full suite runs, runs it and ends with its exit code.
full_because() {
  echo "check-affected-tests: running the full suite: $1"
  run_full
  exit $?
}

git rev-parse --git-dir >/dev/null 2>&1 || full_because "not a git repository"
[ "${TC_FORCE_FULL:-}" != 1 ] || full_because "a first push has no base to compare with"

remote=origin
if [ "$#" -ge 2 ] && [ "$2" != "$remote" ]; then
  full_because "the push goes to '$2', and the base is read from $remote only"
fi

# The origin URL is local git config, which an agent can edit. The related run is chosen only for one plain network URL that no other setting redirects: a second URL, a push URL, an insteadOf or pushInsteadOf rewrite that reaches the origin URL, a local path, file://, http://, git:// or a loopback host all run the full suite.
urls=$(git config --get-all "remote.$remote.url" 2>/dev/null) || urls=""
case "$urls" in
  '') full_because "the remote default branch could not be read from $remote" ;;
  *$'\n'*) full_because "the remote $remote has more than one URL" ;;
esac
purl=$(git config --get-all "remote.$remote.pushurl" 2>/dev/null) || purl=""
[ -z "$purl" ] || full_because "the remote $remote sets a push URL"
rewrites=$(git config --get-regexp '^url\..*\.(insteadof|pushinsteadof)$' 2>/dev/null) || rewrites=""
while IFS= read -r rline; do
  [ -n "$rline" ] || continue
  rval=${rline#* }
  case "$urls" in
    "$rval"*) full_because "an insteadOf or pushInsteadOf setting rewrites the $remote URL" ;;
  esac
done <<EOF
$rewrites
EOF
geturl=$(git ls-remote --get-url -- "$remote" 2>/dev/null </dev/null) || geturl=""
[ "$geturl" = "$urls" ] || full_because "the $remote URL is rewritten by git config"
re_https='^https://([A-Za-z0-9._~:-]+@)?[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?/[A-Za-z0-9._/~+@-]+$'
re_ssh='^ssh://([A-Za-z0-9][A-Za-z0-9._-]*@)?[A-Za-z0-9][A-Za-z0-9.-]*(:[0-9]+)?/[A-Za-z0-9._/~+@-]+$'
re_scp='^[A-Za-z0-9][A-Za-z0-9._-]*@[A-Za-z0-9][A-Za-z0-9.-]*:[A-Za-z0-9._/~+@-]+$'
re_loop='(^|[/@])(localhost|127\.[0-9.]+|0\.0\.0\.0)([:/]|$)'
if ! [[ $urls =~ $re_https || $urls =~ $re_ssh || $urls =~ $re_scp ]]; then
  case "$urls" in
    /* | ./* | ../* | file://*) full_because "the $remote is a local path, which has no default branch to compare the changes with (expected on a throwaway or bare local remote)" ;;
  esac
  full_because "the $remote URL is not a plain https, ssh or user@host:path URL"
fi
if [[ $urls =~ $re_loop ]]; then
  full_because "the $remote URL points at this machine"
fi

# The remote's default-branch commit, read from the remote itself, with no prompt and no stdin. A ssh command the user already set is kept and only made non-interactive.
export GIT_TERMINAL_PROMPT=0
sshc=${GIT_SSH_COMMAND:-}
[ -n "$sshc" ] || sshc=$(git config --get core.sshCommand 2>/dev/null) || sshc=""
[ -n "$sshc" ] || sshc=${GIT_SSH:-}
[ -n "$sshc" ] || sshc=ssh
export GIT_SSH_COMMAND="$sshc -o BatchMode=yes"
lsout=$(git ls-remote -- "$remote" HEAD </dev/null 2>/dev/null) || lsout=""
case "$lsout" in
  *$'\n'*) full_because "the remote $remote returned more than one default-branch line" ;;
esac
rsha=$(printf '%s\n' "$lsout" | awk 'NR == 1 && $2 == "HEAD" { print $1 }')
case "$rsha" in
  '' | *[!0-9a-f]*) full_because "the remote default branch could not be read from $remote" ;;
esac
case ${#rsha} in
  40 | 64) ;;
  *) full_because "the remote default branch could not be read from $remote" ;;
esac
if ! git cat-file -e "$rsha^{commit}" 2>/dev/null; then
  git fetch -q --no-tags -- "$remote" "$rsha" </dev/null >/dev/null 2>&1 || full_because "the remote default branch commit cannot be fetched"
  git cat-file -e "$rsha^{commit}" 2>/dev/null || full_because "the remote default branch commit cannot be fetched"
fi
mb=$(git merge-base "$rsha" HEAD 2>/dev/null) || full_because "no common ancestor with the remote default branch"
[ -n "$mb" ] || full_because "no common ancestor with the remote default branch"

tracked=$(git diff --no-renames --name-only "$mb" -- 2>/dev/null) || full_because "cannot list the files changed since the remote default branch"
untracked=$(git ls-files --others --exclude-standard 2>/dev/null) || full_because "cannot list the untracked files"
changed=$tracked
if [ -n "$untracked" ]; then
  changed=$changed$'\n'$untracked
fi

# A test config that names a setup file at all means only test files get the related run: a setup file runs before every test and can import any source file, so the import graph does not reach what it loads.
setup_named=0
if [ "$stack" = ts ]; then
  for cfg in vitest.config.* vite.config.* vitest.workspace.* jest.config.* package.json; do
    [ -f "$cfg" ] || continue
    if grep -q -E 'setupFiles|globalSetup|setupFilesAfterEnv' "$cfg" 2>/dev/null; then
      setup_named=1
    fi
  done
fi

# allowed <path>: succeeds only for a file the related run covers.
allowed() {
  local p=$1 m others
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
        src/*.test.ts | src/*.test.tsx | src/*.spec.ts | src/*.spec.tsx | test/*.test.ts | test/*.test.tsx | test/*.spec.ts | test/*.spec.tsx) return 0 ;;
        src/*.ts | src/*.tsx)
          if [ "$setup_named" -eq 0 ]; then
            return 0
          fi
          ;;
      esac
      return 1
      ;;
    py)
      case "$p" in
        test/*test_*.py | test/*_test.py | tests/*test_*.py | tests/*_test.py | src/tests/*test_*.py | src/tests/*_test.py) ;;
        *) return 1 ;;
      esac
      # Another test file that mentions this module imports from it, so a change can break that file too.
      m=${p##*/}
      m=${m%.py}
      others=$(grep -r -l -w --include='*.py' -e "$m" "${pdirs_a[@]%/}" 2>/dev/null | grep -v -x -F -e "$p") || others=""
      [ -z "$others" ] || return 1
      return 0
      ;;
  esac
  return 1
}

pdirs_a=()
if [ "$stack" = py ]; then
  pdirs=$(bash scripts/py-test-dirs.sh 2>/dev/null) || full_because "the Python test folders cannot be resolved"
  split_dirs "$pdirs"
  [ "${#pdirs_a[@]}" -gt 0 ] || full_because "the Python test folders cannot be resolved"
fi

n=0
files=()
while IFS= read -r f; do
  [ -n "$f" ] || continue
  allowed "$f" || full_because "$f is not a file the related run covers"
  n=$((n + 1))
  files+=("$f")
done <<EOF
$changed
EOF
[ "$n" -gt 0 ] || full_because "no changed file against the remote default branch"

echo "check-affected-tests: $n changed file(s) since the remote default branch, running the related tests; CI runs the full suite"
rlog=$(mktemp "${TMPDIR:-/tmp}/check-affected-tests.XXXXXX") || full_because "cannot make a temporary file"
trap 'rm -f "$rlog"' EXIT
case "$stack" in
  ts) pnpm run test:ci --changed "$mb" 2>&1 | tee "$rlog" ;;
  py)
    tests=()
    for f in "${files[@]}"; do
      case "$f" in
        test/* | tests/* | src/tests/*) tests+=("$f") ;;
      esac
    done
    python -m pytest "${tests[@]}" --cov=src -q 2>&1 | tee "$rlog"
    ;;
esac
related_rc=${PIPESTATUS[0]}
[ "$related_rc" -eq 0 ] && exit 0
echo "check-affected-tests: failing related tests:"
awk '/FAIL|FAILED|✗|×|ERROR/ && n < 20 { print "  " $0; n++ }' "$rlog"
full_because "the related run failed (exit $related_rc); the full suite decides"
