#!/usr/bin/env bash
# Pre-push verify: run-verify.sh <ts|py> [pushed-remote]
# Runs the static checks and the tests at the same time and fails when either fails. Both parts are the ones the pre-push verify always ran one after the other: ts runs "pnpm run check" and "check-affected-tests.sh ts", py runs ruff and pyright through gate-baselined.sh and "check-affected-tests.sh py". Nothing is dropped, skipped or loosened; the wall time is the slower part, not their sum.
# Each part writes to its own log, and the logs print one after the other when the run ends, the failed part first. When one part fails the other is stopped at once, so a broken push still fails fast.
# The two parts write to different places: the static checks write the type-check cache, the tests write coverage/. A project that does not ignore coverage/ in its lint and format configs can see its own report as a finding; the seeded configs ignore it.
# A python project whose imports resolve only from a subfolder declares it once in pyproject.toml, as pytest itself reads it: [tool.pytest.ini_options] pythonpath = ["src"]. It is exported as PYTHONPATH for both parts; without it the scaffold layout runs as before.
# Push edges: the verify job reads the pre-push stdin (lefthook use_stdin) and sorts each line "<local ref> <local sha> <remote ref> <remote sha>" into an allow-list of forms before anything runs. update: both shas set. new branch: remote sha all zeros. delete: local sha all zeros. Any other line (not four fields, a sha that is not 40 or 64 hex digits or whose length differs from the other, a remote ref outside refs/, a line with both shas zero, a blank line) fails closed, exit 1, and nothing runs.
# A push whose every line is a delete sends no content: it prints one note and exits 0 without running either part, and leaves a marker in the git directory so the coverage step that follows in the same lefthook command skips too (check-shared-gates.sh coverage reads and removes it). A push with any other line runs as always, whatever deletes come with it. A new branch with no other ref proving a base, pushed to a remote that lists no branch (or whose branches cannot be listed), is a first push with no base: TC_FORCE_FULL=1 makes check-affected-tests.sh run the full suite, never the related run.
# Will not catch: git push --no-verify, LEFTHOOK=0 or hooks removed locally (CI runs the full gates and is the backstop); the diff gates that skip on a first push (changelog, coverage diff-cover, gate-ratchet, workarounds, change-size, contract) still skip there, so CI is the backstop for them. A run with no stdin lines at all (a manual run, a terminal) knows no base, so it runs both parts with the full suite.
# Time: when the tests ran to the end, it prints how long the pre-push took without them (the harness: the gates before verify and the static checks) against the 120 s pre-push budget, and how long the project's own tests took. Tests that make up the time after a harness within budget print a NOTE with the command that shows the slowest tests, not a failure; a harness over budget prints a WARNING. Nothing here fails the push, raises the budget or skips a gate.
# Exit: 0 both parts passed or the push only deletes, 1 a part failed, the usage is wrong or a ref line is malformed, 2 it could not run (no temporary folder).
set -uo pipefail

stack=${1:-}
case "$stack" in
  ts | py) ;;
  *)
    echo "run-verify: usage: run-verify.sh <ts|py> [pushed-remote]" >&2
    exit 1
    ;;
esac

# py_pythonpath: the folders of [tool.pytest.ini_options] pythonpath in pyproject.toml, as absolute paths joined with ":". Prints nothing when the project declares none. pytest reads the same key itself; the scripts also export it as PYTHONPATH so the tests, the coverage run and the pytest versions below 7 all resolve imports the same way, whatever folder the script runs from. Exit 1 with a message when an entry is not a plain relative folder (absolute path, "..", symlink); an entry that is not a folder yet is skipped, as pytest does.
# Will not catch: a pythonpath key that is not a plain string or array of plain strings on its own lines, a comment inside the array that holds a quote, or a setting kept in pytest.ini, tox.ini or setup.cfg (set it in pyproject.toml).
py_pythonpath() {
  [ -f pyproject.toml ] || return 0
  local entries e out=
  entries=$(awk '
    /^[ \t]*\[/ && !inarr { insec = ($0 ~ /^\[tool\.pytest\.ini_options\][ \t]*(#.*)?$/) ? 1 : 0; next }
    insec && !inarr && /^pythonpath[ \t]*=/ { inarr = 1; sub(/^pythonpath[ \t]*=[ \t]*/, "") }
    inarr {
      line = $0; sub(/[ \t]#.*$/, "", line)
      buf = buf " " line
      if (buf ~ /^[ \t]*\[/) { if (buf ~ /\]/) { inarr = 0; done = 1 } } else { inarr = 0; done = 1 }
    }
    done { exit }
    END {
      while (match(buf, /"[^"]*"|'"'"'[^'"'"']*'"'"'/)) { print substr(buf, RSTART + 1, RLENGTH - 2); buf = substr(buf, RSTART + RLENGTH) }
    }
  ' pyproject.toml) || return 1
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    case "$e" in
      /* | .. | ../* | */.. | */../* | -* | *:*) echo "pythonpath entry '$e' in pyproject.toml must be a relative folder inside the project, without '..' or ':'" >&2; return 1 ;;
    esac
    if [ -L "$e" ]; then echo "pythonpath entry '$e' in pyproject.toml is a symlink; use a real folder of the project" >&2; return 1; fi
    [ -d "$e" ] || continue
    out="$out${out:+:}$PWD/${e#./}"
  done < <(printf '%s\n' "$entries")
  printf '%s\n' "$out"
}

# Pre-push ref lines. Reads stdin unless it is a terminal; a hook push always ends it, and a pipe that stays silent is given up on after 5 s, with no lines, as a manual run.
refs_fail() {
  echo "run-verify: the pre-push ref line is not a form the verify job knows ($1); refusing the push. Expected '<local ref> <local sha> refs/... <remote sha>' with 40 or 64 hex digit shas, one of them all zeros only for a new branch or a delete." >&2
  exit 1
}
is_zero_sha() { case "$1" in *[!0]*) return 1 ;; esac; }
is_sha() { [[ $1 =~ ^([0-9a-f]{40}|[0-9a-f]{64})$ ]]; }
n_ref=0
n_del=0
n_new=0
n_have_base=0
gitdir_marker=$(git rev-parse --git-path tc-delete-only-push 2> /dev/null) || gitdir_marker=""
[ -z "$gitdir_marker" ] || rm -f "$gitdir_marker"
read_ref_lines() {
  local line rc lref lsha rref rsha extra
  [ ! -t 0 ] || return 0
  while :; do
    line=""
    IFS= read -r -t 5 line
    rc=$?
    if [ "$rc" -ne 0 ] && [ -z "$line" ]; then break; fi
    read -r lref lsha rref rsha extra < <(printf '%s\n' "$line")
    [ -n "$lref" ] && [ -n "$lsha" ] && [ -n "$rref" ] && [ -n "$rsha" ] && [ -z "$extra" ] || refs_fail "[$line]"
    is_sha "$lsha" && is_sha "$rsha" && [ "${#lsha}" -eq "${#rsha}" ] || refs_fail "[$line]"
    case "$rref" in refs/?*) ;; *) refs_fail "[$line]" ;; esac
    n_ref=$((n_ref + 1))
    if is_zero_sha "$lsha"; then
      is_zero_sha "$rsha" && refs_fail "[$line]"
      n_del=$((n_del + 1))
      n_have_base=$((n_have_base + 1))
    elif is_zero_sha "$rsha"; then
      n_new=$((n_new + 1))
    else
      n_have_base=$((n_have_base + 1))
    fi
    [ "$rc" -eq 0 ] || break
  done
}
read_ref_lines
if [ "$n_ref" -gt 0 ] && [ "$n_del" -eq "$n_ref" ]; then
  echo "run-verify: the push only deletes $n_del remote ref(s) and sends no content, so there is nothing to check"
  [ -z "$gitdir_marker" ] || printf '%s\n' "$PPID" > "$gitdir_marker"
  exit 0
fi
if [ "$n_ref" -eq 0 ]; then
  echo "run-verify: no pre-push ref lines on stdin (a manual run), so there is no base to compare with: the full suite runs, never the related run"
  export TC_FORCE_FULL=1
elif [ "$n_new" -gt 0 ] && [ "$n_have_base" -eq 0 ]; then
  export GIT_TERMINAL_PROMPT=0
  sshc=${GIT_SSH_COMMAND:-}
  [ -n "$sshc" ] || sshc=$(git config --get core.sshCommand 2> /dev/null) || sshc=""
  [ -n "$sshc" ] || sshc=${GIT_SSH:-}
  [ -n "$sshc" ] || sshc=ssh
  export GIT_SSH_COMMAND="$sshc -o BatchMode=yes"
  heads=$(git ls-remote --heads -- "${2:-origin}" < /dev/null 2> /dev/null) || heads=""
  if [ -z "$heads" ]; then
    echo "run-verify: first push, the remote lists no branch (or cannot be read), so there is no base to compare with: the full suite runs, never the related run"
    export TC_FORCE_FULL=1
  fi
fi

if [ "$stack" = py ]; then
  d=$(bash scripts/py-test-dirs.sh) || exit 1
  # Imports that resolve only from a subfolder (tests run as "cd src && pytest") are declared once: [tool.pytest.ini_options] pythonpath = ["src"] in pyproject.toml.
  pp=$(py_pythonpath) || { echo "run-verify: fix the pythonpath setting in pyproject.toml (message above)" >&2; exit 1; }
  if [ -n "$pp" ]; then export PYTHONPATH="$pp${PYTHONPATH:+:$PYTHONPATH}"; fi
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/run-verify.XXXXXX") || {
  echo "run-verify: cannot create a temporary folder in ${TMPDIR:-/tmp}" >&2
  exit 2
}

static_part() {
  case "$stack" in
    ts) pnpm run check ;;
    py)
      # $d is the test folder list, split on spaces on purpose, as the previous one-line form did.
      # shellcheck disable=SC2086
      bash scripts/gate-baselined.sh lint -- ruff check src/ $d && bash scripts/gate-baselined.sh types -- python -I -m pyright src/
      ;;
  esac
}

PREPUSH_BUDGET=120
# TC_PREPUSH_BUDGET can only lower the budget (a probe uses 1); a larger or non-numeric value leaves 120.
case "${TC_PREPUSH_BUDGET:-}" in '' | *[!0-9]*) ;; *) [ "$TC_PREPUSH_BUDGET" -ge "$PREPUSH_BUDGET" ] || PREPUSH_BUDGET=$TC_PREPUSH_BUDGET ;; esac
# lefthook_age: seconds the lefthook process above this script has run, so the gates that ran before verify count as harness time. Falls back to this script's own run time when no lefthook ancestor is found.
lefthook_age() {
  local pid=$$ i=0 comm et d h m sec
  while [ "$i" -lt 8 ] && [ "$pid" -gt 1 ]; do
    pid=$(ps -o ppid= -p "$pid" 2> /dev/null | tr -d ' ') || break
    [ -n "$pid" ] || break
    comm=$(ps -o comm= -p "$pid" 2> /dev/null) || break
    case "${comm##*/}" in
      lefthook*)
        et=$(ps -o etime= -p "$pid" 2> /dev/null | tr -d ' ')
        d=0
        case "$et" in *-*) d=${et%%-*}; et=${et#*-} ;; esac
        case "$et" in
          *:*:*) h=${et%%:*}; m=${et#*:}; sec=${m#*:}; m=${m%%:*} ;;
          *:*) h=0; m=${et%%:*}; sec=${et#*:} ;;
          *) return 1 ;;
        esac
        case "$d$h$m$sec" in *[!0-9]*) return 1 ;; esac
        echo $((10#$d * 86400 + 10#$h * 3600 + 10#$m * 60 + 10#$sec))
        return 0
        ;;
    esac
    i=$((i + 1))
  done
  return 1
}
# report_time <tests seconds>: the harness and project-test split of this push.
report_time() {
  local tests=$1 total harness slow
  total=$(lefthook_age) || total=$SECONDS
  [ "$total" -ge "$tests" ] || total=$tests
  harness=$((total - tests))
  if [ "$harness" -gt "$PREPUSH_BUDGET" ]; then
    echo "run-verify: WARNING pre-push harness ${harness} s is over the ${PREPUSH_BUDGET} s budget; project tests ${tests} s. Time each job of the pre-push block in lefthook.yml to find the slow gate; do not skip one."
  elif [ "$total" -gt "$PREPUSH_BUDGET" ]; then
    case "$stack" in
      py) slow="pytest --durations=20" ;;
      *) slow="pnpm exec vitest run --reporter=verbose (it prints every test with its time; read the slowest files)" ;;
    esac
    echo "run-verify: NOTE pre-push: harness ${harness} s (budget ${PREPUSH_BUDGET} s ok); project tests ${tests} s, which is the project's own suite. Find the slowest tests with: ${slow}. Speed up or split them and keep the coverage; this is a task to fix, not to bypass (no --no-verify, no skipped gate)."
  else
    echo "run-verify: pre-push so far: harness ${harness} s (budget ${PREPUSH_BUDGET} s ok); project tests ${tests} s"
  fi
}

# Each part is its own process group (job control), so stopping a part stops the runner it started too.
set -m
static_part > "$tmp/static.log" 2>&1 &
spid=$!
tests_start=$SECONDS
tests_secs=0
if [ "$stack" = ts ] && [ -f scripts/lib.sh ] && (. scripts/lib.sh 2> /dev/null && declare -F ts_no_tests > /dev/null && ts_no_tests .); then
  # The project has no test:ci script, no vitest or jest dependency and no test file (the state tc-copy.sh adopt leaves it in with a NOTE): there is nothing to run, so the tests part passes and the coverage check skips the same way. Adding a test, a runner or the test:ci line ends this.
  echo "run-verify: NOTE no tests yet (no test:ci script, no vitest or jest dependency, no test file): the tests are skipped. Add tests and the test:ci line of the stack template package.json (migrate adopt-install.md step 7) and they run." > "$tmp/tests.log"
  true &
else
  bash scripts/check-affected-tests.sh "$stack" "${2:-origin}" > "$tmp/tests.log" 2>&1 &
fi
tpid=$!

stop_group() {
  kill -TERM -- "-$1" 2> /dev/null || kill -TERM "$1" 2> /dev/null || true
}
# shellcheck disable=SC2329 # cleanup runs from the INT/TERM trap below; shellcheck 0.12 does not follow a trap in a script that ends in exit
cleanup() {
  stop_group "$spid"
  stop_group "$tpid"
  rm -rf "$tmp"
}
trap 'cleanup; exit 130' INT TERM
trap 'rm -rf "$tmp"' EXIT

echo "run-verify: running the static checks and the tests at the same time"

sdone=0
tdone=0
src=0
trc=0
while [ "$sdone" = 0 ] || [ "$tdone" = 0 ]; do
  if [ "$sdone" = 0 ] && ! kill -0 "$spid" 2> /dev/null; then
    wait "$spid"
    src=$?
    sdone=1
    if [ "$src" != 0 ] && [ "$tdone" = 0 ]; then
      stop_group "$tpid"
      wait "$tpid" 2> /dev/null
      tdone=2
    fi
  fi
  if [ "$tdone" = 0 ] && ! kill -0 "$tpid" 2> /dev/null; then
    wait "$tpid"
    trc=$?
    tdone=1
    tests_secs=$((SECONDS - tests_start))
    if [ "$trc" != 0 ] && [ "$sdone" = 0 ]; then
      stop_group "$spid"
      wait "$spid" 2> /dev/null
      sdone=2
    fi
  fi
  [ "$sdone" = 0 ] || [ "$tdone" = 0 ] || break
  sleep 0.2
done

status=0
if [ "$src" != 0 ]; then
  echo "run-verify: the static checks FAILED (exit $src):"
  cat "$tmp/static.log"
  status=1
elif [ "$trc" != 0 ]; then
  echo "run-verify: the tests FAILED (exit $trc):"
  cat "$tmp/tests.log"
  if [ "$stack" = py ] && grep -q "No module named" "$tmp/tests.log"; then
    echo "run-verify: a module could not be imported. When the project imports from a subfolder (tests run as 'cd src && pytest'), declare it once in pyproject.toml: [tool.pytest.ini_options] pythonpath = [\"src\"]"
  fi
  status=1
else
  cat "$tmp/static.log"
  cat "$tmp/tests.log"
  report_time "$tests_secs"
fi
exit "$status"
