#!/usr/bin/env bash
# Pre-push verify: run-verify.sh <ts|py> [pushed-remote]
# Runs the static checks and the tests at the same time and fails when either fails. Both parts are the ones the pre-push verify always ran one after the other: ts runs "pnpm run check" and "check-affected-tests.sh ts", py runs ruff and pyright through gate-baselined.sh and "check-affected-tests.sh py". Nothing is dropped, skipped or loosened; the wall time is the slower part, not their sum.
# Each part writes to its own log, and the logs print one after the other when the run ends, the failed part first. When one part fails the other is stopped at once, so a broken push still fails fast.
# The two parts write to different places: the static checks write the type-check cache, the tests write coverage/. A project that does not ignore coverage/ in its lint and format configs can see its own report as a finding; the seeded configs ignore it.
# Exit: 0 both parts passed, 1 a part failed or the usage is wrong, 2 it could not run (no temporary folder).
set -uo pipefail

stack=${1:-}
case "$stack" in
  ts | py) ;;
  *)
    echo "run-verify: usage: run-verify.sh <ts|py> [pushed-remote]" >&2
    exit 1
    ;;
esac

if [ "$stack" = py ]; then
  d=$(bash scripts/py-test-dirs.sh) || exit 1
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

# Each part is its own process group (job control), so stopping a part stops the runner it started too.
set -m
static_part > "$tmp/static.log" 2>&1 &
spid=$!
bash scripts/check-affected-tests.sh "$stack" "${2:-origin}" > "$tmp/tests.log" 2>&1 &
tpid=$!

stop_group() {
  kill -TERM -- "-$1" 2> /dev/null || kill -TERM "$1" 2> /dev/null || true
}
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
  status=1
else
  cat "$tmp/static.log"
  cat "$tmp/tests.log"
fi
exit "$status"
