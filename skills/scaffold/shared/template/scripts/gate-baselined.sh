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

# detect_tool <command...>: sets TOOL and IDX (1-based) from the first word that names a tool this gate knows; TOOL is unknown when none does.
TOOL=unknown
IDX=0
detect_tool() {
  local a b n=0
  for a in "$@"; do
    n=$((n + 1))
    b=${a##*/}
    case "$GATE:$b" in
      lint:eslint|lint:ruff|types:tsc|types:pyright) TOOL=$b; IDX=$n; return 0 ;;
      workflows:check-workflows.sh|dockerfile:check-dockerfile.sh) TOOL=script; IDX=$n; return 0 ;;
    esac
  done
  return 0
}
detect_tool "$@"

W=$(mktemp -d "${TMPDIR:-/tmp}/gatebl.XXXXXX") || die "cannot create a temp dir"
trap 'rm -rf "$W"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# The command runs with its own scope and flags; only its output format is pinned, by a flag placed right after the tool word so file lists after -- stay last.
CMDV=("$@")
case "$TOOL" in
  eslint) CMDV=("${@:1:IDX}" --format json "${@:IDX+1}") ;;
  tsc) CMDV=("${@:1:IDX}" --pretty false "${@:IDX+1}") ;;
esac
case "$TOOL" in
  ruff) RUFF_OUTPUT_FORMAT=concise NO_COLOR=1 "${CMDV[@]}" >"$W/out" 2>"$W/err"; rc=$? ;;
  script) "${CMDV[@]}" >"$W/out" 2>&1; rc=$?; : >"$W/err" ;;
  *) "${CMDV[@]}" >"$W/out" 2>"$W/err"; rc=$? ;;
esac

bash "$READER" -C "$ROOT" apply "$GATE" --tool "$TOOL" --rc "$rc" --out "$W/out" --err "$W/err"
arc=$?

if [ "$TOOL" != eslint ]; then
  if [ "$arc" -ne 0 ] || [ "$rc" -eq 0 ]; then cat "$W/out"; fi
fi
if [ "$arc" -ne 0 ] || [ "$rc" -eq 0 ]; then cat "$W/err" >&2; fi
exit "$arc"
