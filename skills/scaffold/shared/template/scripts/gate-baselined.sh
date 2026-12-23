#!/usr/bin/env bash
# Usage: gate-baselined.sh <gate> -- <command...>; with a baseline file, a gate fails only when a file holds more findings than .claude/gate-baseline.txt records. Without one the command runs unchanged.
# Gates: every gate in BASELINE_GATES (lib.sh) except duplication, bundle-size, licences and comments, which their own scripts compare. The tool is the first word of the command that is eslint, ruff, tsc or pyright (any other command is a script gate).
# The wrapper pins the output format: eslint gets --format json, tsc gets --pretty false, ruff gets RUFF_OUTPUT_FORMAT=concise. A lint command of the form "bash scripts/seeded-files.sh run <tool> ... -- <paths>" passes at once when every path is a hash-verified seeded file.
# Will not catch: a command that is not the gate's real tool (the command is the caller's own, in ci-gates.sh and the hooks), flags that hide findings, a baseline file that is absent (the plain command runs).
set -u

die() { echo "gate-baselined: $1" >&2; exit 2; }

if [ $# -lt 3 ] || [ "$2" != "--" ]; then die "usage: gate-baselined.sh <gate> -- <command...>"; fi
GATE=$1
shift 2
. "$(dirname "${BASH_SOURCE[0]}")/lib.sh" 2> /dev/null || die "scripts/lib.sh is missing or unreadable"
declare -F tc_lib_loaded > /dev/null && [ -n "${BASELINE_GATES:-}" ] || die "scripts/lib.sh is empty or incomplete"
known=0
for g in $BASELINE_GATES; do [ "$g" != "$GATE" ] || known=1; done
case "$GATE" in duplication|bundle-size|licences|comments) known=0 ;; esac
[ "$known" -eq 1 ] || die "unknown gate '$GATE'"

# The tool word and its 1-based place in the command.
TOOL=script
IDX=0
if [ "$GATE" = lint ] || [ "$GATE" = types ]; then
  TOOL=
  i=0
  for w in "$@"; do
    i=$((i + 1))
    [ "$w" = -- ] && break
    case "$w" in eslint|ruff|tsc|pyright) TOOL=$w; IDX=$i; break ;; esac
  done
  [ -n "$TOOL" ] || die "the $GATE command names no eslint, ruff, tsc or pyright"
fi

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || die "cannot find the project root"

# Next.js writes types the app uses (LayoutProps, PageProps, route types) into .next/types only on build or typegen, so a clean checkout fails tsc with TS2304. Generate them first; a Next without typegen, or a failure, leaves tsc to report.
if [ "$GATE" = types ] && [ "$TOOL" = tsc ] && ls "$ROOT"/next.config.* > /dev/null 2>&1 && [ -x "$ROOT/node_modules/.bin/next" ]; then
  (cd "$ROOT" && ./node_modules/.bin/next typegen > /dev/null 2>&1) || true
fi
BASE="$ROOT/.claude/gate-baseline.txt"
READER="$ROOT/scripts/gate-baseline.sh"

# Paths that are all hash-verified seeded files leave the tool nothing to read: a clean pass, said aloud.
if [ "$GATE" = lint ] && [ "${1:-}" = bash ] && [ "${2:-}" = scripts/seeded-files.sh ] && [ "${3:-}" = run ]; then
  SPATHS=()
  after=0
  for a in "$@"; do
    if [ "$after" -eq 1 ]; then SPATHS+=("$a"); elif [ "$a" = -- ]; then after=1; fi
  done
  if [ "${#SPATHS[@]}" -gt 0 ]; then
    CWDP=$(pwd -P) || die "cannot read the current directory"
    PROOT=$(cd "$ROOT" && pwd -P) || die "cannot read the project root"
    RPATHS=()
    for sp in "${SPATHS[@]}"; do
      if rd=$(cd "$(dirname "$sp")" 2>/dev/null && pwd -P); then ap=$rd/$(basename "$sp"); else ap=$CWDP/$sp; fi
      case "$ap" in "$PROOT"/*) ap=${ap#"$PROOT"/} ;; esac
      RPATHS+=("$ap")
    done
    LEFT=$(cd "$ROOT" && bash scripts/seeded-files.sh filter "${RPATHS[@]}") || die "scripts/seeded-files.sh filter failed, so the seeded paths cannot be told apart"
    if [ -z "$LEFT" ]; then
      echo "gate-baselined: every path is a hash-verified seeded file, so there is nothing to $GATE"
      exit 0
    fi
  fi
fi

if [ ! -e "$BASE" ] && [ ! -L "$BASE" ]; then
  exec "$@"
fi
if [ -L "$BASE" ] || [ ! -f "$BASE" ] || [ ! -r "$BASE" ]; then die ".claude/gate-baseline.txt is not a readable regular file"; fi
if [ -L "$READER" ] || [ ! -f "$READER" ] || [ ! -s "$READER" ]; then die "scripts/gate-baseline.sh is missing, linked or empty while a baseline exists"; fi

W=$(mktemp -d "${TMPDIR:-/tmp}/gatebl.XXXXXX") || die "cannot create a temp dir"
trap 'rm -rf "$W"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# A lint run given explicit paths after "--" (the staged files of a commit) sees only those files, so the baseline entries of every other file would read as "found 0". The paths go to the reader as a scope, which narrows only the advisory REMOVABLE note; a new finding is judged on all of them as before.
SCOPE_ARGS=()
if [ "$GATE" = lint ] && [ "$IDX" -gt 0 ]; then
  scoped=0
  unscoped=0
  : >"$W/scope"
  for ((si = IDX + 1; si <= $#; si++)); do
    a=${!si}
    if [ "$scoped" -eq 1 ]; then
      a=${a#./}
      a=${a%/}
      # Anything but a plain relative path (the project root, an absolute path, a parent path) may cover every file, so the run stays unscoped.
      case "$a" in "" | . | /* | .. | ../* | */.. | */../*) unscoped=1 ;; esac
      printf '%s\n' "$a" >>"$W/scope"
    elif [ "$a" = -- ]; then scoped=1; fi
  done
  if [ "$scoped" -eq 1 ] && [ "$unscoped" -eq 0 ] && [ -s "$W/scope" ]; then SCOPE_ARGS=(--scope "$W/scope"); fi
fi

# The staged-files docs check reads only the files named after --raw, so the rows of other files are not stale.
if [ "$GATE" = docs ]; then
  after=0
  : >"$W/scope"
  for a in "$@"; do
    if [ "$after" -eq 1 ]; then printf '%s\n' "$a" >>"$W/scope"; elif [ "$a" = --raw ]; then after=1; fi
  done
  if [ -s "$W/scope" ]; then SCOPE_ARGS=(--scope "$W/scope"); fi
fi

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

bash "$READER" -C "$ROOT" apply "$GATE" ${SCOPE_ARGS[@]+"${SCOPE_ARGS[@]}"} --tool "$TOOL" --rc "$rc" --out "$W/out" --err "$W/err"
arc=$?

if [ "$TOOL" != eslint ]; then
  if [ "$arc" -ne 0 ] || [ "$rc" -eq 0 ]; then cat "$W/out"; fi
fi
cat "$W/err" >&2
exit "$arc"
