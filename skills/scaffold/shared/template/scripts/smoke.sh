#!/usr/bin/env bash
# Smoke check for every stack: build the app, start it on a local port, and require a 2xx answer from its health route (nestjs /health, fastapi /health, nextjs /api/health) or its root page (vite-react /) within a timeout.
# A project whose health route needs a database or service records one of two top-level keys in .claude/harness.json, each on its own two-space-indent line: "smoke_path": "/api/live" probes that route instead, and "smoke_skip": "<why>" still builds but does not start the app, printing the reason. No setting means the default route and a 2xx; a setting that cannot be read as written, or both keys, stops the check. CI's gate ratchet reports a key that is added or changed.
# The stack comes from .claude/harness.json, which the gate ratchet freezes: a missing file, or one with no parsable "stack", is refused, so the stack is never guessed.
# The app runs on 127.0.0.1 only and needs no database, key or service. The app process group is stopped on every exit path, a failure prints the end of the app log, and a port that already answers before the start is refused so a stale server cannot pass for the app.
# The fastapi app runs with .venv/bin/python when that exists (uv and the CI install put the dependencies there), else with python on PATH.
# Will not catch: a route that answers 2xx and is wrong, a vite-react root page that any SPA shell answers with 2xx, a failure that only shows under load or with a database, a health route that returns 2xx without checking anything, or a changed ignored file, installed dependency or tool version, since the build stamp hashes only tracked and unignored files.
# Exit: 0 the app answered 2xx, 1 it did not come up or did not answer 2xx in time, 2 it could not run the check (no stack, no curl, no pnpm or python, a bad setting, a failed build, a busy port).
# A build another gate already made from these exact sources (check-bundle-size.sh --build, or --build-only here) is reused: scripts/lib.sh build_stamp_fresh compares the content of every tracked and unignored file with the stamp that build wrote, so any later edit, a missing stamp or an empty output folder builds again.
# --build-only builds the app (writing that stamp) and exits 0 without starting it; it is refused with SMOKE_START, which has no build.
# Usage: bash scripts/smoke.sh [--build-only]        Env: SMOKE_TIMEOUT seconds to wait (default 60, 1 to 300), SMOKE_PORT local port (default 18080).
# SMOKE_START (the start command) and SMOKE_PATH (the route) replace the stack defaults and skip the build; both are refused in GitHub Actions and Azure Pipelines, where they could point the gate at a stub.
set -uo pipefail
export LC_ALL=C

die() {
  printf 'smoke: %s\n' "$1" >&2
  exit 2
}

. "$(dirname "$0")/lib.sh" 2> /dev/null || die "scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate"
declare -F tc_lib_loaded > /dev/null || die "scripts/lib.sh is empty or incomplete"

build_only=0
case "${1:-}" in
  '') ;;
  --build-only) build_only=1 ;;
  *) die "unknown argument '$1'. Usage: smoke.sh [--build-only]" ;;
esac

if [ -n "${SMOKE_START:-}${SMOKE_PATH:-}" ]; then
  case "${GITHUB_ACTIONS:-}${TF_BUILD:-}" in
    *[Tt][Rr][Uu][Ee]*) die "SMOKE_START and SMOKE_PATH are not allowed in CI: they could point the check at a stub instead of the app." ;;
  esac
fi

timeout_s=${SMOKE_TIMEOUT:-60}
port=${SMOKE_PORT:-18080}
case "$timeout_s" in '' | *[!0-9]* | 0?*) die "SMOKE_TIMEOUT must be a whole number of seconds from 1 to 300 (got '$timeout_s')." ;; esac
[ "$timeout_s" -ge 1 ] && [ "$timeout_s" -le 300 ] || die "SMOKE_TIMEOUT must be a whole number of seconds from 1 to 300 (got '$timeout_s')."
case "$port" in '' | *[!0-9]* | 0?*) die "SMOKE_PORT must be a port from 1 to 65535 (got '$port')." ;; esac
[ "$port" -ge 1 ] && [ "$port" -le 65535 ] || die "SMOKE_PORT must be a port from 1 to 65535 (got '$port')."
command -v curl > /dev/null 2>&1 || die "curl is not installed, so the app cannot be asked for an answer."

build=''
out=''
skip=''

# setting <key> <value pattern> <message>: sets SET to the value of that top-level harness.json key, or to nothing when the file never names it. Any other shape stops the check.
setting() {
  local named lines line
  SET=''
  named=$(grep -o "\"$1\"" .claude/harness.json | wc -l | tr -d ' ')
  [ "$named" != 0 ] || return 0
  [ "$named" = 1 ] || die ".claude/harness.json names $1 more than once."
  lines=$(tr -d '\r' < .claude/harness.json | grep -E "^  \"$1\"[[:space:]]*:[[:space:]]*\"$2\"[[:space:]]*,?[[:space:]]*\$") || die "$3"
  line=${lines#*:}
  line=${line#*\"}
  SET=${line%\"*}
}

if [ -n "${SMOKE_START:-}" ]; then
  [ "$build_only" = 0 ] || die "--build-only needs the stack's own build; SMOKE_START has none."
  start=$SMOKE_START
  route=${SMOKE_PATH:-/}
  stack=custom
else
  [ -z "${SMOKE_PATH:-}" ] || die "SMOKE_PATH needs SMOKE_START: the route belongs to the start command."
  [ -f .claude/harness.json ] || die "$PWD/.claude/harness.json is missing, so the stack is unknown. Restore it with the harness refresh (templatecentral:migrate)."
  stack=$(sed -n '/"stack"[[:space:]]*:/{s/^.*"stack"[[:space:]]*:[[:space:]]*"\([^"]*\)".*$/\1/p;q;}' .claude/harness.json) || die "cannot read .claude/harness.json"
  case "$stack" in
    nextjs)
      build='pnpm run build'
      out=.next
      start="pnpm exec next start -H 127.0.0.1 -p $port"
      route=/api/health
      ;;
    vite-react)
      build='pnpm run build'
      out=dist
      start="pnpm exec vite preview --host 127.0.0.1 --port $port --strictPort"
      route=/
      ;;
    nestjs)
      build='pnpm run build'
      out=dist
      start='node dist/main.js'
      route=/health
      ;;
    fastapi)
      py=python
      [ ! -x .venv/bin/python ] || py=.venv/bin/python
      start="$py -m uvicorn app:app --app-dir src --host 127.0.0.1 --port $port"
      route=/health
      ;;
    *) die ".claude/harness.json has no \"stack\" of nextjs, vite-react, nestjs or fastapi (got '$stack'), so the start command is unknown." ;;
  esac
  setting smoke_path '/[A-Za-z0-9._/-]*' 'smoke_path must be a route such as "/api/live" (letters, digits and . _ / - only), written in .claude/harness.json on its own line: "smoke_path": "/api/live",'
  [ -z "$SET" ] || route=$SET
  path_set=$SET
  setting smoke_skip "[A-Za-z0-9][A-Za-z0-9 ._,+:/()'-]*" "smoke_skip needs a written reason, in .claude/harness.json on its own line: \"smoke_skip\": \"<why CI cannot start the app>\", (letters, digits, spaces and . _ , + : / ( ) ' - only)."
  skip=$SET
  [ -z "$skip" ] || [ -z "$path_set" ] || die ".claude/harness.json records smoke_path and smoke_skip: keep one, not both."
  [ "$stack" != fastapi ] || [ -x .venv/bin/python ] || command -v python > /dev/null 2>&1 || die "python is not installed and there is no .venv/bin/python, so the fastapi app cannot be started."
  case "$stack" in
    nextjs | vite-react | nestjs) command -v pnpm > /dev/null 2>&1 || die "pnpm is not installed, so the $stack app cannot be built or started." ;;
  esac
  [ "$stack" != nestjs ] || [ -f nest-cli.json ] || die "nest-cli.json is missing, so the nestjs app cannot be built."
fi
[ -n "$start" ] || die "the start command is empty."
case "$route" in /*) ;; *) die "the route must start with a slash (got '$route')." ;; esac
url="http://127.0.0.1:$port$route"

# status <url>: the HTTP status, or 000 when nothing answers.
status() { curl -s -o /dev/null -w '%{http_code}' --max-time 2 "$1" 2> /dev/null || true; }

work=$(mktemp -d "${TMPDIR:-/tmp}/smoke.XXXXXX") || die "cannot make a temporary folder."
log=$work/app.log
pid=''
stop_app() {
  if [ -n "$pid" ]; then
    kill -TERM -- "-$pid" 2> /dev/null || kill -TERM "$pid" 2> /dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
      kill -0 "$pid" 2> /dev/null || break
      sleep 0.2
    done
    kill -KILL -- "-$pid" 2> /dev/null || kill -KILL "$pid" 2> /dev/null || true
    wait "$pid" 2> /dev/null || true
    pid=''
  fi
  rm -rf "$work"
}
trap stop_app EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# fail <message>: print the message and the end of the app log, then exit 1 (the trap stops the app).
fail() {
  printf 'smoke: %s\n' "$1" >&2
  if [ -s "$log" ]; then
    printf 'smoke: end of the app log:\n' >&2
    tail -n 30 "$log" >&2
  fi
  exit 1
}

[ "$build_only" = 1 ] || [ -n "$skip" ] || [ "$(status "$url")" = 000 ] || die "something already answers at $url, so the answer could not be the app's. Stop it or set SMOKE_PORT."

if [ -n "$build" ]; then
  if [ -n "$out" ] && build_stamp_fresh "$out"; then
    printf 'smoke: reusing the %s build another gate made from these sources (%s)\n' "$stack" "$out"
  else
    printf 'smoke: building the %s app (%s)\n' "$stack" "$build"
    $build > "$log" 2>&1 || {
      tail -n 30 "$log" >&2
      die "the build failed (end of the output above)."
    }
    build_stamp_write || true
  fi
fi
[ "$build_only" = 0 ] || exit 0
if [ -n "$skip" ]; then
  printf 'smoke: SKIPPED: the %s app was not started, because .claude/harness.json records "smoke_skip": %s\n' "$stack" "$skip"
  exit 0
fi

printf 'smoke: starting the %s app on 127.0.0.1:%s\n' "$stack" "$port"
# Job control puts the app in its own process group, so one signal reaches pnpm and the server it starts.
set -m
PORT=$port bash -c "exec $start" > "$log" 2>&1 &
pid=$!
set +m

deadline=$((SECONDS + timeout_s))
last=000
while :; do
  kill -0 "$pid" 2> /dev/null || fail "the app exited before it answered at $url. Fix: the error in the log below says why; fix it, then run again."
  last=$(status "$url")
  case "$last" in 2??) break ;; esac
  [ "$SECONDS" -lt "$deadline" ] || break
  sleep 0.5
done
# hint: the recorded choices for a route that needs what CI does not run; nothing to offer for a SMOKE_START command.
hint=''
[ "$stack" = custom ] || hint=' If it needs a database or service that CI does not run, the repository owner can record in .claude/harness.json either "smoke_path" (a liveness route that needs none) or "smoke_skip" (the reason the app cannot start in CI).'
case "$last" in
  2??) printf 'smoke: ok (%s answered %s within %ss)\n' "$url" "$last" "$timeout_s" ;;
  000) fail "nothing answered at $url within ${timeout_s}s. Fix: make the app listen on port $port and serve $route; the log below shows how far it got." ;;
  *) fail "$url answered $last, not 2xx, within ${timeout_s}s. Fix: make $route return 2xx; the log below shows the error.$hint" ;;
esac
