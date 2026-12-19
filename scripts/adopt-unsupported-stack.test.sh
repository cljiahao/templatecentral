#!/usr/bin/env bash
# Behavioural test for the unsupported-stack stop of skills/migrate/general/harness-refresh.sh.
# A project that is none of nestjs, nextjs, vite-react or fastapi (a Flask app, a Django app, an empty folder) must stop with one
# message that names the four supported stacks, and must leave the project exactly as it was. A supported project is the control.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/skills/migrate/general/harness-refresh.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/unsupstack.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output: $3"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output: $3" ; fail=1 ;; *) echo "ok   $1" ;; esac; }

sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
# treehash <dir>: one hash over every file path and content, so any written file changes it
treehash() { (cd "$1" && find . \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$f" "$(sha "$f")"; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }

FOUR="nestjs, nextjs, vite-react and fastapi"

# a Flask app: requirements.txt without fastapi, no node signal
mkdir -p "$T/flask/app"
printf 'flask==3.0.0\n' >"$T/flask/requirements.txt"
printf 'from flask import Flask\napp = Flask(__name__)\n' >"$T/flask/app/main.py"
before=$(treehash "$T/flask")
out=$(bash "$SCRIPT" "$T/flask" 2>&1); rc=$?
check "flask app: exits 2" 2 "$rc"
contains "flask app: says unsupported stack" "unsupported stack" "$out"
contains "flask app: names the four stacks" "$FOUR" "$out"
contains "flask app: says nothing was written" "nothing was written" "$out"
check "flask app: tree unchanged" "$before" "$(treehash "$T/flask")"
out=$(bash "$SCRIPT" "$T/flask" --apply --allow-dirty 2>&1); rc=$?
check "flask app --apply: exits 2" 2 "$rc"
check "flask app --apply: tree unchanged" "$before" "$(treehash "$T/flask")"

# an empty folder
mkdir -p "$T/empty"
out=$(bash "$SCRIPT" "$T/empty" 2>&1); rc=$?
check "empty folder: exits 2" 2 "$rc"
contains "empty folder: names the four stacks" "$FOUR" "$out"
check "empty folder: nothing written" "" "$(ls -A "$T/empty")"

# a stack named by hand that is not one of the four
out=$(bash "$SCRIPT" "$T/flask" --stack flask 2>&1); rc=$?
check "--stack flask: exits 2" 2 "$rc"
contains "--stack flask: says unsupported stack" "unsupported stack 'flask'" "$out"
contains "--stack flask: names the four stacks" "$FOUR" "$out"
check "--stack flask: tree unchanged" "$before" "$(treehash "$T/flask")"

# control: a supported project does not hit the message and a dry run writes nothing
mkdir -p "$T/nest"
printf '{ "name": "x", "dependencies": { "@nestjs/core": "11.0.0" } }\n' >"$T/nest/package.json"
nbefore=$(treehash "$T/nest")
out=$(bash "$SCRIPT" "$T/nest" 2>&1); rc=$?
check "control, nestjs project: exits 0" 0 "$rc"
absent "control, nestjs project: no unsupported stack message" "unsupported stack" "$out"
contains "control, nestjs project: detects nestjs" "stack nestjs" "$out"
check "control, nestjs project: dry run writes nothing" "$nbefore" "$(treehash "$T/nest")"

# fastapi named only in pyproject.toml (uv, then poetry), and in requirements.txt: all detected as fastapi
mkdir -p "$T/uv" "$T/poetry" "$T/req"
printf '[project]\nname = "x"\ndependencies = ["fastapi>=0.115"]\n' >"$T/uv/pyproject.toml"
printf '[tool.poetry.dependencies]\npython = "^3.12"\nFastAPI = "^0.115"\n' >"$T/poetry/pyproject.toml"
printf 'fastapi==0.115.0\n' >"$T/req/requirements.txt"
for d in uv poetry req; do
  out=$(bash "$SCRIPT" "$T/$d" 2>&1); rc=$?
  check "fastapi $d: exits 0" 0 "$rc"
  absent "fastapi $d: no unsupported stack message" "unsupported stack" "$out"
  contains "fastapi $d: detects fastapi" "stack fastapi" "$out"
done
# a pyproject.toml without fastapi stays unsupported
mkdir -p "$T/pynofa"
printf '[project]\nname = "x"\ndependencies = ["flask>=3"]\n' >"$T/pynofa/pyproject.toml"
out=$(bash "$SCRIPT" "$T/pynofa" 2>&1); rc=$?
check "pyproject without fastapi: exits 2" 2 "$rc"
contains "pyproject without fastapi: unsupported stack" "unsupported stack" "$out"

if [ "$fail" -ne 0 ]; then echo "adopt-unsupported-stack.test.sh: FAILED"; exit 1; fi
echo "adopt-unsupported-stack.test.sh: all passed"
