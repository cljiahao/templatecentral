#!/usr/bin/env bash
# Pre-push verify: run-verify.sh <ts|py> [pushed-remote]
# Runs the static checks and the tests at the same time and fails when either fails. Both parts are the ones the pre-push verify always ran one after the other: ts runs "pnpm run check" and "check-affected-tests.sh ts", py runs ruff and pyright through gate-baselined.sh and "check-affected-tests.sh py". Nothing is dropped, skipped or loosened; the wall time is the slower part, not their sum.
# Each part writes to its own log, and the logs print one after the other when the run ends, the failed part first. When one part fails the other is stopped at once, so a broken push still fails fast.
# The two parts write to different places: the static checks write the type-check cache, the tests write coverage/. A project that does not ignore coverage/ in its lint and format configs can see its own report as a finding; the seeded configs ignore it.
# A python project whose imports resolve only from a subfolder declares it once in pyproject.toml, as pytest itself reads it: [tool.pytest.ini_options] pythonpath = ["src"]. It is exported as PYTHONPATH for both parts; without it the scaffold layout runs as before.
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

# Each part is its own process group (job control), so stopping a part stops the runner it started too.
set -m
static_part > "$tmp/static.log" 2>&1 &
spid=$!
bash scripts/check-affected-tests.sh "$stack" "${2:-origin}" > "$tmp/tests.log" 2>&1 &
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
fi
exit "$status"
