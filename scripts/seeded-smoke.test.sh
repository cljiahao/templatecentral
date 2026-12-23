#!/usr/bin/env bash
# scripts/seeded-smoke.test.sh — the seeded smoke check: it passes on a 2xx answer, and it fails on a port that never opens, on a 500, on an app that exits, on a failed build, on a busy port and on a bad setting.
# Fixtures use a stub server (python3 http.server) and stand-in pnpm, node and python commands that start the stub, so no install, no network and no key is needed. The per-stack start command and route are proven with the stand-ins: a wrong route answers 404 and fails.
# Usage: bash scripts/seeded-smoke.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/skills/scaffold/shared/template/scripts/smoke.sh"
# A free port per run, so two runs on one machine never share a listener; SMOKE_TEST_PORT pins one.
# Small race: the probe socket is closed before the app binds, so another process could take the port in between; SMOKE_TEST_PORT pins one when that matters.
PORT=${SMOKE_TEST_PORT:-$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])' 2> /dev/null)}
[ -n "$PORT" ] || { echo "seeded-smoke.test.sh: no free port" >&2; exit 2; }

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-smoke.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-smoke.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
command -v python3 > /dev/null 2>&1 || { echo "seeded-smoke.test.sh: python3 is required for the stub server" >&2; exit 2; }
command -v curl > /dev/null 2>&1 || { echo "seeded-smoke.test.sh: curl is required" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-smoke.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
BASH_BIN=$(command -v bash)

# The stub answers STUB_CODE on STUB_PATH and 404 elsewhere, on the port in PORT.
cat > "$T/stub.py" << 'PY'
import os
from http.server import BaseHTTPRequestHandler, HTTPServer


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        code = int(os.environ.get("STUB_CODE", "200")) if self.path == os.environ.get("STUB_PATH", "/") else 404
        self.send_response(code)
        self.end_headers()

    def log_message(self, *args):
        pass


HTTPServer(("127.0.0.1", int(os.environ["PORT"])), H).serve_forever()
PY
STUB="python3 $T/stub.py"

# Stand-ins: pnpm succeeds on "run build" and starts the stub on "exec"; node and python start the stub.
mkdir -p "$T/bin"
cat > "$T/bin/pnpm" << SH
#!/bin/sh
if [ "\$1" = run ] && [ "\$2" = build ]; then
  [ -z "\${FAKE_BUILD_FAIL:-}" ] || { echo "build broke" >&2; exit 1; }
  [ -z "\${FAKE_BUILD_NOISY:-}" ] || { echo "Error [SecurityFatalError]: affected by a vulnerability."; seq 1 60; exit 1; }
  [ -z "\${FAKE_BUILD_ANSI:-}" ] || { printf '\\033[96msrc/main.ts\\033[0m:\\033[93m3\\033[0m - \\033[91merror\\033[0m\\033[90m TS2322: \\033[0mbad type\\n'; seq 1 60; exit 1; }
  [ -z "\${FAKE_BUILD_LOG:-}" ] || echo built >> "\$FAKE_BUILD_LOG"
  [ -z "\${FAKE_BUILD_OUT:-}" ] || { mkdir -p "\$FAKE_BUILD_OUT"; echo out > "\$FAKE_BUILD_OUT/index.html"; }
  exit 0
fi
exec python3 $T/stub.py
SH
for n in node python; do printf '#!/bin/sh\nexec python3 %s/stub.py\n' "$T" > "$T/bin/$n"; done
chmod +x "$T/bin/pnpm" "$T/bin/node" "$T/bin/python"

# settle: wait up to 10 s until nothing answers on the test port, so one case never starts on a listener the last one left.
settle() {
  for _ in $(seq 1 50); do
    answers || return 0
    sleep 0.2
  done
  echo "FAIL: a listener is still on port $PORT after a run"
  FAIL=$((FAIL + 1))
}
# run <dir> [VAR=value ...]: sets OUT and EC from one run of the script inside a folder.
run() {
  local d=$1
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u SMOKE_START -u SMOKE_PATH -u SMOKE_TIMEOUT -u SMOKE_PORT PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" "$@" "$BASH_BIN" "$SCRIPT" 2>&1)
  EC=$?
  settle
}
# stack <name> <stack>: a project folder whose harness.json records the stack; sets D.
stack() {
  D="$T/$1"
  mkdir -p "$D/.claude"
  printf '{\n  "stack": "%s"\n}\n' "$2" > "$D/.claude/harness.json"
  : > "$D/nest-cli.json"
}
# answers: 0 when something still answers on the test port.
answers() { [ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 1 "http://127.0.0.1:$PORT/" 2> /dev/null || true)" != 000 ]; }

mkdir -p "$T/plain"

run "$T/plain" SMOKE_START="$STUB" SMOKE_PATH=/ STUB_PATH=/ STUB_CODE=200 SMOKE_TIMEOUT=10
check 0 "$EC" "control: an app that answers 200 passes ($OUT)"
has "smoke: ok" "$OUT" "pass says ok"
if answers; then check stopped running "the app is stopped after a pass"; else check stopped stopped "the app is stopped after a pass"; fi

run "$T/plain" SMOKE_START="$STUB" STUB_PATH=/ STUB_CODE=204 SMOKE_TIMEOUT=10
check 0 "$EC" "a 2xx other than 200 passes ($OUT)"

run "$T/plain" SMOKE_START="$STUB" STUB_PATH=/ STUB_CODE=500 SMOKE_TIMEOUT=2
check 1 "$EC" "an app that answers 500 fails ($OUT)"
has "answered 500, not 2xx" "$OUT" "500 failure names the status"
if answers; then check stopped running "the app is stopped after a 500"; else check stopped stopped "the app is stopped after a 500"; fi

run "$T/plain" SMOKE_START="$STUB" STUB_PATH=/other STUB_CODE=200 SMOKE_TIMEOUT=2
check 1 "$EC" "a 404 on the checked route fails ($OUT)"

run "$T/plain" SMOKE_START="sleep 3017" SMOKE_TIMEOUT=2
check 1 "$EC" "a port that never opens fails ($OUT)"
has "nothing answered" "$OUT" "never-up failure says nothing answered"

run "$T/plain" SMOKE_START="echo boom; exit 3" SMOKE_TIMEOUT=10
check 1 "$EC" "an app that exits at once fails ($OUT)"
has "exited before it answered" "$OUT" "early exit is named"
has "boom" "$OUT" "the end of the app log is printed"

run "$T/plain" SMOKE_START="exec sleep 3017" SMOKE_TIMEOUT=1
check 1 "$EC" "a one second timeout is honoured ($OUT)"
if pgrep -f "sleep 3017" > /dev/null 2>&1; then check gone alive "the app process is killed after a timeout"; else check gone gone "the app process is killed after a timeout"; fi

# A busy port: the stub of an earlier run stands in for a stale server.
PORT=$PORT STUB_PATH=/ python3 "$T/stub.py" &
busy=$!
for _ in $(seq 1 50); do
  answers && break
  sleep 0.2
done
OUT=$(cd "$T/plain" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u SMOKE_PATH -u SMOKE_TIMEOUT PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" SMOKE_START="$STUB" SMOKE_TIMEOUT=2 "$BASH_BIN" "$SCRIPT" 2>&1)
EC=$?
check 2 "$EC" "a port that already answers is refused ($OUT)"
has "already answers" "$OUT" "busy port is named"
kill "$busy" 2> /dev/null
wait "$busy" 2> /dev/null
settle

run "$T/plain" SMOKE_START="$STUB" SMOKE_TIMEOUT=abc
check 2 "$EC" "a non-numeric timeout is refused"
run "$T/plain" SMOKE_START="$STUB" SMOKE_TIMEOUT=0
check 2 "$EC" "a zero timeout is refused"
run "$T/plain" SMOKE_START="$STUB" SMOKE_TIMEOUT=9999
check 2 "$EC" "a timeout over 300 is refused"
run "$T/plain" SMOKE_START="$STUB" SMOKE_PORT=99999
check 2 "$EC" "a port over 65535 is refused"
run "$T/plain" SMOKE_PATH=/health
check 2 "$EC" "SMOKE_PATH without SMOKE_START is refused"
run "$T/plain" GITHUB_ACTIONS=true SMOKE_START="$STUB"
check 2 "$EC" "SMOKE_START is refused in GitHub Actions ($OUT)"
run "$T/plain" TF_BUILD=True SMOKE_START="$STUB"
check 2 "$EC" "SMOKE_START is refused in Azure Pipelines ($OUT)"
run "$T/plain"
check 2 "$EC" "no harness.json and no start command is refused ($OUT)"
has "harness.json is missing" "$OUT" "missing harness.json is named"

stack bad-stack rails
run "$D" STUB_PATH=/
check 2 "$EC" "an unknown stack is refused ($OUT)"

# Each stack starts its own command and checks its own route; the stub answers only that route.
for pair in nextjs:/api/health vite-react:/ nestjs:/health fastapi:/health; do
  s=${pair%%:*}
  r=${pair#*:}
  stack "stack-$s" "$s"
  run "$D" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 0 "$EC" "$s passes when $r answers 2xx ($OUT)"
  has "http://127.0.0.1:$PORT$r" "$OUT" "$s checks $r"
  run "$D" STUB_PATH=/wrong SMOKE_TIMEOUT=2
  check 1 "$EC" "$s fails when $r does not answer ($OUT)"
done

stack build-fail nextjs
run "$D" FAKE_BUILD_FAIL=1 STUB_PATH=/api/health SMOKE_TIMEOUT=5
check 2 "$EC" "a failed build stops the check ($OUT)"
has "build failed" "$OUT" "build failure is named"
has "build broke" "$OUT" "build output is printed"
run "$D" FAKE_BUILD_NOISY=1 STUB_PATH=/api/health SMOKE_TIMEOUT=5
check 2 "$EC" "a build whose error precedes a long tail stops the check ($OUT)"
has "error lines of the build output:
Error [SecurityFatalError]" "$OUT" "the error line survives a long tail"
run "$D" FAKE_BUILD_ANSI=1 STUB_PATH=/api/health SMOKE_TIMEOUT=5
check 2 "$EC" "a failed build with a coloured error stops the check ($OUT)"
has "error lines of the build output:
src/main.ts:3 - error TS2322: bad type" "$OUT" "a coloured error line is repeated without its colour codes"

stack no-pnpm nextjs
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="/usr/bin:/bin" SMOKE_PORT="$PORT" "$BASH_BIN" "$SCRIPT" 2>&1)
EC=$?
if command -v pnpm > /dev/null 2>&1 && [ "$(command -v pnpm)" = /usr/bin/pnpm ]; then
  :
else
  check 2 "$EC" "a missing pnpm is refused ($OUT)"
fi

# fastapi: .venv/bin/python is preferred; with neither it nor python, the check cannot run.
mkdir -p "$T/min"
for n in curl sed mktemp rm tail sleep seq bash python3 dirname grep wc tr; do ln -sf "$(command -v "$n")" "$T/min/$n"; done
stack no-python fastapi
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/min" SMOKE_PORT="$PORT" "$BASH_BIN" "$SCRIPT" 2>&1)
EC=$?
check 2 "$EC" "fastapi without python is refused ($OUT)"
has "python is not installed" "$OUT" "missing python is named"
stack venv-python fastapi
mkdir -p "$D/.venv/bin"
printf '#!/bin/sh\nexec python3 %s/stub.py\n' "$T" > "$D/.venv/bin/python"
chmod +x "$D/.venv/bin/python"
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/min" SMOKE_PORT="$PORT" STUB_PATH=/health PORT="$PORT" "$BASH_BIN" "$SCRIPT" 2>&1)
EC=$?
check 0 "$EC" "fastapi starts with .venv/bin/python when python is not on PATH ($OUT)"
settle

stack no-nestcli nestjs
rm "$D/nest-cli.json"
run "$D" STUB_PATH=/health
check 2 "$EC" "nestjs without nest-cli.json is refused ($OUT)"

# Build reuse: a build made from these exact sources is reused; any edit, a missing stamp or an empty output folder builds again; --build-only builds and does not start the app.
# The stand-in pnpm logs each build to FAKE_BUILD_LOG and fills the output folder, so the number of builds is counted.
stampproj() { # stampproj <name> <stack> <outdir>: a git project that ignores its build output; sets D.
  stack "$1" "$2"
  printf '%s/\n' "$3" > "$D/.gitignore"
  : > "$D/src.txt"
  (cd "$D" && git init -q . 2> /dev/null)
  BL="$D/builds.log"
}
builds() { if [ -f "$BL" ]; then wc -l < "$BL" | tr -d ' '; else echo 0; fi; }
for pair in nextjs:.next vite-react:dist nestjs:dist; do
  s=${pair%%:*}
  o=${pair#*:}
  case $s in nextjs) r=/api/health ;; nestjs) r=/health ;; *) r=/ ;; esac
  stampproj "stamp-$s" "$s" "$o"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 0 "$EC" "$s: first run builds and passes ($OUT)"
  check 1 "$(builds)" "$s: the first run builds once"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 0 "$EC" "$s: second run passes ($OUT)"
  check 1 "$(builds)" "$s: unchanged sources reuse the build"
  has "reusing the $s build" "$OUT" "$s: reuse is announced"
  echo changed > "$D/src.txt"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 2 "$(builds)" "$s: an edited file builds again"
  : > "$D/new-file.txt"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 3 "$(builds)" "$s: an added file builds again"
  rm "$D/new-file.txt"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 4 "$(builds)" "$s: a removed file builds again"
  rm -f "$D/.git/tc-build-stamp"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 5 "$(builds)" "$s: a missing stamp builds again"
  rm -rf "${D:?}/$o"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 6 "$(builds)" "$s: a missing output folder builds again"
  rm -rf "${D:?}/$o"
  mkdir -p "$D/$o"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 7 "$(builds)" "$s: an empty output folder builds again"
  mv "$D/.git/tc-build-stamp" "$D/stamp.real"
  ln -s "$D/stamp.real" "$D/.git/tc-build-stamp"
  run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT="$o" STUB_PATH="$r" SMOKE_TIMEOUT=10
  check 8 "$(builds)" "$s: a symlinked stamp is not trusted"
done
stampproj stamp-only vite-react dist
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT=dist "$BASH_BIN" "$SCRIPT" --build-only 2>&1)
EC=$?
check 0 "$EC" "--build-only exits 0 ($OUT)"
check 1 "$(builds)" "--build-only builds"
if answers; then check stopped running "--build-only does not start the app"; else check stopped stopped "--build-only does not start the app"; fi
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT=dist "$BASH_BIN" "$SCRIPT" --build-only 2>&1)
check 1 "$(builds)" "a second --build-only on unchanged sources reuses the build ($OUT)"
run "$D" FAKE_BUILD_LOG="$BL" STUB_PATH=/ SMOKE_TIMEOUT=10
check 0 "$EC" "a smoke run after --build-only passes ($OUT)"
check 1 "$(builds)" "a smoke run after --build-only reuses its build"
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" "$BASH_BIN" "$SCRIPT" --bogus 2>&1)
check 2 "$?" "an unknown argument is refused ($OUT)"
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" SMOKE_START="$STUB" "$BASH_BIN" "$SCRIPT" --build-only 2>&1)
check 2 "$?" "--build-only with SMOKE_START is refused ($OUT)"
# Outside a git folder the stamp cannot be made, so every run builds.
stack nogit vite-react
BL="$D/builds.log"
run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT=dist STUB_PATH=/ SMOKE_TIMEOUT=10
run "$D" FAKE_BUILD_LOG="$BL" FAKE_BUILD_OUT=dist STUB_PATH=/ SMOKE_TIMEOUT=10
check 2 "$(builds)" "without git every run builds ($OUT)"

# The project setting in smoke.conf: smoke_path (probe another route) or smoke_skip (a written reason; the app is not started).
HINT_A='smoke_path=/api/live'
HINT_B='smoke_skip=<why'
hinted() { # hinted <label>: the failure names the file and both settings.
  has "smoke.conf" "$OUT" "$1 names smoke.conf"
  has "$HINT_A" "$OUT" "$1 names smoke_path"
  has "$HINT_B" "$OUT" "$1 names smoke_skip"
}
setting() { # setting <name> <stack> <line>...: a project with these smoke.conf lines; sets D.
  local n=$1 s=$2
  shift 2
  stack "$n" "$s"
  printf '%s\n' "$@" > "$D/smoke.conf"
}
# track: commits smoke.conf, as a CI checkout holds it.
track() { git -C "$D" init -q && git -C "$D" add smoke.conf && git -C "$D" -c user.name=t -c user.email=t@t commit -q -m conf; }
stack db-health nextjs
run "$D" STUB_PATH=/api/health STUB_CODE=503 SMOKE_TIMEOUT=2
check 1 "$EC" "a 503 health route with no setting fails ($OUT)"
has "answered 503, not 2xx" "$OUT" "503 failure names the status"
hinted "503 failure"
mkdir -p "$T/dies"
# shellcheck disable=SC2016 # the stand-in expands $1 when it runs
printf '#!/bin/sh\n[ "$1" = run ] && exit 0\nexit 1\n' > "$T/dies/pnpm"
chmod +x "$T/dies/pnpm"
run "$D" PATH="$T/dies:$PATH" SMOKE_TIMEOUT=5
check 1 "$EC" "an app that exits at startup fails ($OUT)"
has "exited before it answered" "$OUT" "startup exit is named"
hinted "startup exit"
# shellcheck disable=SC2016 # the stand-in expands $1 when it runs
printf '#!/bin/sh\n[ "$1" = run ] && exit 0\nexec sleep 30\n' > "$T/dies/pnpm"
run "$D" PATH="$T/dies:$PATH" SMOKE_TIMEOUT=1
check 1 "$EC" "an app that never listens fails ($OUT)"
has "nothing answered" "$OUT" "timeout is named"
hinted "timeout"

setting live nextjs '# the health route needs MongoDB' '' 'smoke_path=/api/live'
run "$D" STUB_PATH=/api/live SMOKE_TIMEOUT=10
check 0 "$EC" "smoke_path is probed instead of the health route ($OUT)"
has "http://127.0.0.1:$PORT/api/live" "$OUT" "smoke_path url is named"
run "$D" STUB_PATH=/api/live STUB_CODE=503 SMOKE_TIMEOUT=2
check 1 "$EC" "a 503 on smoke_path still fails ($OUT)"
run "$D" STUB_PATH=/api/health SMOKE_TIMEOUT=2
check 1 "$EC" "with smoke_path set, a 2xx health route alone does not pass ($OUT)"
track
run "$D" GITHUB_ACTIONS=true STUB_PATH=/api/live SMOKE_TIMEOUT=10
check 0 "$EC" "smoke_path applies in CI ($OUT)"
PORT=$PORT STUB_PATH=/ python3 "$T/stub.py" &
busy=$!
for _ in $(seq 1 50); do answers && break; sleep 0.2; done
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" SMOKE_PORT="$PORT" "$BASH_BIN" "$SCRIPT" 2>&1)
EC=$?
check 2 "$EC" "with smoke_path, a port that already answers is refused ($OUT)"
has "already answers" "$OUT" "busy port is named with smoke_path"
kill "$busy" 2> /dev/null
wait "$busy" 2> /dev/null
settle

setting skip nextjs 'smoke_skip=health route needs MongoDB, which CI does not run'
BL="$D/builds.log"
track
run "$D" GITHUB_ACTIONS=true FAKE_BUILD_LOG="$BL"
check 0 "$EC" "smoke_skip with a reason passes ($OUT)"
has "smoke: SKIPPED" "$OUT" "the skip is visible"
has "built but not started" "$OUT" "the skip says what still ran"
has "health route needs MongoDB, which CI does not run" "$OUT" "the recorded reason is printed"
check 1 "$(builds)" "smoke_skip still builds the app"
case "$OUT" in *"starting the"*) check no-start started "smoke_skip does not start the app" ;; *) check no-start no-start "smoke_skip does not start the app" ;; esac
run "$D" FAKE_BUILD_FAIL=1
check 2 "$EC" "smoke_skip does not hide a failed build ($OUT)"
setting skip-py fastapi 'smoke_skip=needs a database'
run "$D"
check 0 "$EC" "fastapi smoke_skip passes ($OUT)"
has "nothing about the app was checked" "$OUT" "fastapi skip says nothing was checked"
setting comments nextjs '# no setting yet'
run "$D" STUB_PATH=/api/health SMOKE_TIMEOUT=10
check 0 "$EC" "a comments-only smoke.conf is no setting ($OUT)"

# Under CI only the committed smoke.conf counts: a file written during the job has no ratchet finding.
setting ci-untracked nextjs 'smoke_skip=written during the job'
for var in CI=true GITHUB_ACTIONS=true TF_BUILD=True; do
  run "$D" "$var"
  check 2 "$EC" "an untracked smoke.conf is refused with $var ($OUT)"
  has "not the committed file" "$OUT" "$var message"
done
git -C "$D" init -q && git -C "$D" add smoke.conf
run "$D" CI=true
check 2 "$EC" "a staged but uncommitted smoke.conf is refused in CI ($OUT)"
track
run "$D" CI=true
check 0 "$EC" "a committed smoke.conf applies in CI ($OUT)"
printf 'smoke_skip=rewritten during the job\n' > "$D/smoke.conf"
run "$D" CI=true
check 2 "$EC" "a smoke.conf rewritten during the job is refused in CI ($OUT)"
run "$D"
check 0 "$EC" "outside CI an uncommitted smoke.conf applies ($OUT)"

# refused <name> <text> <line>...: a smoke.conf the gate cannot read as written stops it with that text.
refused() {
  local n=$1 want=$2
  shift 2
  setting "$n" nextjs "$@"
  run "$D" STUB_PATH=/api/health SMOKE_TIMEOUT=5
  check 2 "$EC" "$n is refused ($OUT)"
  has "$want" "$OUT" "$n message"
}
refused skip-empty 'smoke_skip needs a written reason' 'smoke_skip='
refused skip-blank 'smoke_skip needs a written reason' 'smoke_skip=   '
refused skip-quote 'smoke_skip needs a written reason' 'smoke_skip="quoted"'
refused skip-one-char 'at least 3 words' 'smoke_skip=x'
refused skip-one-word 'at least 3 words' 'smoke_skip=unavailable-database-service'
refused skip-two-words 'at least 3 words' 'smoke_skip=database unavailable-here'
refused skip-short 'at least 3 words' 'smoke_skip=no db in ci'
refused path-relative 'smoke_path must be a route' 'smoke_path=api/live'
refused path-query 'smoke_path must be a route' 'smoke_path=/live?x=1'
refused path-empty 'smoke_path must be a route' 'smoke_path='
refused both 'one setting line' 'smoke_path=/api/live' 'smoke_skip=needs a database'
refused twice 'one setting line' 'smoke_path=/api/live' 'smoke_path=/other'
refused unknown-key 'smoke_path=/api/live or smoke_skip=' 'smoke_skp=typo'
refused json 'smoke_path=/api/live or smoke_skip=' '{ "smoke_skip": "x"'
refused spaced 'smoke_path=/api/live or smoke_skip=' 'smoke_path = /api/live'
stack linked nextjs
printf 'smoke_skip=needs a database\n' > "$D/other"
ln -s other "$D/smoke.conf"
run "$D"
check 2 "$EC" "a symlinked smoke.conf is refused ($OUT)"
has 'regular file' "$OUT" "symlink message"

echo "seeded-smoke.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
