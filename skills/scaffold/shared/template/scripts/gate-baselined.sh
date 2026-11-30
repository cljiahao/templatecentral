#!/usr/bin/env bash
# Run a gate command; with .claude/gate-baseline.txt, only recorded findings are forgiven. Usage: gate-baselined.sh <lint|types|workflows|dockerfile> -- <command...>
set -u

die() { echo "gate-baselined: $1" >&2; exit 2; }

if [ $# -lt 3 ] || [ "$2" != "--" ]; then die "usage: gate-baselined.sh <gate> -- <command...>"; fi
GATE=$1
shift 2
case "$GATE" in lint|types|workflows|dockerfile) ;; *) die "unknown gate '$GATE'" ;; esac

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || die "cannot find the project root"
BASE="$ROOT/.claude/gate-baseline.txt"
READER="$ROOT/scripts/gate-baseline.sh"

if [ ! -e "$BASE" ] && [ ! -L "$BASE" ]; then
  exec "$@"
fi
if [ -L "$BASE" ] || [ ! -f "$BASE" ] || [ ! -r "$BASE" ]; then die ".claude/gate-baseline.txt is not a readable regular file"; fi
if [ -L "$READER" ] || [ ! -f "$READER" ] || [ ! -s "$READER" ]; then die "scripts/gate-baseline.sh is missing, linked or empty while a baseline exists"; fi

# detect_tool <command...>: the first word that names a tool this gate knows; the tool is unknown when none does.
detect_tool() {
  local a b
  for a in "$@"; do
    b=${a##*/}
    case "$GATE:$b" in
      lint:eslint|lint:ruff|types:tsc|types:pyright) echo "$b"; return 0 ;;
      workflows:check-workflows.sh|dockerfile:check-dockerfile.sh) echo script; return 0 ;;
    esac
  done
  echo unknown
}
TOOL=$(detect_tool "$@")

W=$(mktemp -d "${TMPDIR:-/tmp}/gatebl.XXXXXX") || die "cannot create a temp dir"
trap 'rm -rf "$W"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# The command given after -- runs with its own scope and flags; only its output format is pinned.
case "$TOOL" in
  eslint) "$@" --format json >"$W/out" 2>"$W/err"; rc=$? ;;
  ruff) RUFF_OUTPUT_FORMAT=concise NO_COLOR=1 "$@" >"$W/out" 2>"$W/err"; rc=$? ;;
  tsc) "$@" --pretty false >"$W/out" 2>"$W/err"; rc=$? ;;
  script) "$@" >"$W/out" 2>&1; rc=$?; : >"$W/err" ;;
  *) "$@" >"$W/out" 2>"$W/err"; rc=$? ;;
esac

bash "$READER" -C "$ROOT" apply "$GATE" --tool "$TOOL" --rc "$rc" --out "$W/out" --err "$W/err"
arc=$?

if [ "$TOOL" != eslint ]; then
  if [ "$arc" -ne 0 ] || [ "$rc" -eq 0 ]; then cat "$W/out"; fi
fi
if [ "$arc" -ne 0 ] || [ "$rc" -eq 0 ]; then cat "$W/err" >&2; fi
exit "$arc"
