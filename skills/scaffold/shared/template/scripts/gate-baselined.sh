#!/usr/bin/env bash
# Usage: gate-baselined.sh <gate> -- <command...>; with a baseline, only recorded findings are forgiven.
# Closed command list. Anything else exits 2 and runs nothing, with or without a baseline file.
# The wrapper pins the output format itself: eslint gets --format json, tsc gets --pretty false, ruff gets RUFF_OUTPUT_FORMAT=concise.
# lint eslint: eslint, pnpm exec eslint or npx eslint; flags --fix --max-warnings=0 --no-warn-ignored; then paths.
# lint ruff: ruff or uv run ruff; first word check; flag --fix; then paths.
# lint seeded files: bash scripts/seeded-files.sh run <eslint or ruff form above> -- <paths>; no paths before the double dash.
# types tsc: tsc, pnpm exec tsc or npx tsc; flags --noEmit --incremental; no paths.
# types pyright: pyright, uv run pyright, python -m pyright or python -I -m pyright; no flags; then paths.
# workflows: bash scripts/check-workflows.sh with no arguments.
# route-logging: node scripts/check-route-logging.mjs with no arguments (the Next.js route-logging check).
# dockerfile: bash scripts/check-dockerfile.sh with no arguments.
# duplicate-tests: bash scripts/check-duplicate-tests.sh with no arguments.
# exclude-reasons: bash scripts/check-exclude-reasons.sh with no arguments.
# deadcode: bash scripts/check-dead-code.sh with no arguments.
# docs: bash scripts/check-docs.sh --raw, then plain paths only (check-docs.sh calls this itself when a baseline file exists).
# test-budget: bash scripts/test-budget.sh with no arguments (no -v, no TEST_BUDGET_MAX_RATIO prefix; the limit comes from the environment the gate runs in).
# A path is any word that does not start with a dash and holds none of ; | & < > $, a backtick or a control character (newline, tab, carriage return).
# Refused for every tool: exit code, quiet, output file, output format, config, rule, cache and select flags, shells, env prefixes and chained commands.
set -u

die() { echo "gate-baselined: $1" >&2; exit 2; }
refuse() { die "refused '$1': $2; see the closed command list at the top of scripts/gate-baselined.sh"; }

if [ $# -lt 3 ] || [ "$2" != "--" ]; then die "usage: gate-baselined.sh <gate> -- <command...>"; fi
GATE=$1
shift 2
case "$GATE" in lint|types|workflows|dockerfile|duplicate-tests|exclude-reasons|deadcode|docs|test-budget|route-logging) ;; *) die "unknown gate '$GATE'" ;; esac

# safe_path <word>: a path word, never a flag and never a shell operator.
safe_path() {
  case "$1" in
    ''|-*) return 1 ;;
    *';'*|*'|'*|*'&'*|*'<'*|*'>'*|*'$'*|*'`'*|*[[:cntrl:]]*) return 1 ;;
  esac
  return 0
}

# parse_command <command...>: sets TOOL and IDX, the 1-based place of the tool word, or refuses the whole command.
TOOL=
IDX=0
SEEDED_RUN=0
SPATHS=()
parse_command() {
  local p=0 w1 w2 w3 w4 seeded=0 a mode=flags
  case "$GATE" in
    docs)
      if [ "$#" -lt 3 ] || [ "$1" != bash ] || [ "$2" != scripts/check-docs.sh ] || [ "$3" != --raw ]; then refuse "$*" "docs allows exactly bash scripts/check-docs.sh --raw and then paths"; fi
      shift 3
      for a in "$@"; do safe_path "$a" || refuse "$a" "not a plain path"; done
      TOOL=script; IDX=3; return 0 ;;
    workflows)
      if [ "$#" -ne 2 ] || [ "$1" != bash ] || [ "$2" != scripts/check-workflows.sh ]; then refuse "$*" "workflows allows exactly bash scripts/check-workflows.sh"; fi
      TOOL=script; IDX=2; return 0 ;;
    duplicate-tests)
      if [ "$#" -ne 2 ] || [ "$1" != bash ] || [ "$2" != scripts/check-duplicate-tests.sh ]; then refuse "$*" "duplicate-tests allows exactly bash scripts/check-duplicate-tests.sh"; fi
      TOOL=script; IDX=2; return 0 ;;
    exclude-reasons)
      if [ "$#" -ne 2 ] || [ "$1" != bash ] || [ "$2" != scripts/check-exclude-reasons.sh ]; then refuse "$*" "exclude-reasons allows exactly bash scripts/check-exclude-reasons.sh"; fi
      TOOL=script; IDX=2; return 0 ;;
    deadcode)
      if [ "$#" -ne 2 ] || [ "$1" != bash ] || [ "$2" != scripts/check-dead-code.sh ]; then refuse "$*" "deadcode allows exactly bash scripts/check-dead-code.sh"; fi
      TOOL=script; IDX=2; return 0 ;;
    test-budget)
      if [ "$#" -ne 2 ] || [ "$1" != bash ] || [ "$2" != scripts/test-budget.sh ]; then refuse "$*" "test-budget allows exactly bash scripts/test-budget.sh"; fi
      TOOL=script; IDX=2; return 0 ;;
    route-logging)
      if [ "$#" -ne 2 ] || [ "$1" != node ] || [ "$2" != scripts/check-route-logging.mjs ]; then refuse "$*" "route-logging allows exactly node scripts/check-route-logging.mjs"; fi
      TOOL=script; IDX=2; return 0 ;;
    dockerfile)
      if [ "$#" -ne 2 ] || [ "$1" != bash ] || [ "$2" != scripts/check-dockerfile.sh ]; then refuse "$*" "dockerfile allows exactly bash scripts/check-dockerfile.sh"; fi
      TOOL=script; IDX=2; return 0 ;;
  esac
  if [ "$GATE" = lint ] && [ "$1" = bash ] && [ "${2:-}" = scripts/seeded-files.sh ] && [ "${3:-}" = run ]; then
    seeded=1
    SEEDED_RUN=1
    p=3
    shift 3
  fi
  w1=${1:-}; w2=${2:-}; w3=${3:-}; w4=${4:-}
  case "$GATE:$w1" in
    lint:eslint) TOOL=eslint; IDX=1 ;;
    lint:ruff) TOOL=ruff; IDX=1 ;;
    types:tsc) TOOL=tsc; IDX=1 ;;
    types:pyright) TOOL=pyright; IDX=1 ;;
    lint:pnpm) if [ "$w2" = exec ] && [ "$w3" = eslint ]; then TOOL=eslint; IDX=3; fi ;;
    types:pnpm) if [ "$w2" = exec ] && [ "$w3" = tsc ]; then TOOL=tsc; IDX=3; fi ;;
    lint:npx) if [ "$w2" = eslint ]; then TOOL=eslint; IDX=2; fi ;;
    types:npx) if [ "$w2" = tsc ]; then TOOL=tsc; IDX=2; fi ;;
    lint:uv) if [ "$w2" = run ] && [ "$w3" = ruff ]; then TOOL=ruff; IDX=3; fi ;;
    types:uv) if [ "$w2" = run ] && [ "$w3" = pyright ]; then TOOL=pyright; IDX=3; fi ;;
    types:python)
      if [ "$w2" = -m ] && [ "$w3" = pyright ]; then TOOL=pyright; IDX=3; fi
      if [ "$w2" = -I ] && [ "$w3" = -m ] && [ "$w4" = pyright ]; then TOOL=pyright; IDX=4; fi ;;
  esac
  if [ -z "$TOOL" ]; then refuse "${w1:-<nothing>}" "not a $GATE command in the closed list"; fi
  shift "$IDX"
  IDX=$((IDX + p))
  if [ "$TOOL" = ruff ]; then
    if [ "${1:-}" != check ]; then refuse "${1:-<nothing>}" "ruff must be followed by check"; fi
    shift
  fi
  for a in "$@"; do
    if [ "$a" = -- ]; then
      if [ "$seeded" -eq 1 ] && [ "$mode" = flags ]; then mode=paths; continue; fi
      refuse "$a" "no double dash here"
    fi
    case "$a" in
      -*)
        if [ "$mode" = paths ]; then refuse "$a" "no flag after the double dash"; fi
        case "$TOOL:$a" in
          eslint:--fix|eslint:--max-warnings=0|eslint:--no-warn-ignored|ruff:--fix|tsc:--noEmit|tsc:--incremental) ;;
          *) refuse "$a" "flag not in the closed list for $TOOL" ;;
        esac ;;
      *)
        case "$TOOL" in eslint|ruff|pyright) ;; *) refuse "$a" "$TOOL takes no path" ;; esac
        if [ "$seeded" -eq 1 ] && [ "$mode" = flags ]; then refuse "$a" "paths go after the double dash"; fi
        safe_path "$a" || refuse "$a" "not a plain path"
        if [ "$seeded" -eq 1 ]; then SPATHS+=("$a"); fi ;;
    esac
  done
  if [ "$seeded" -eq 1 ] && [ "$mode" = flags ]; then refuse "$*" "seeded-files run needs a double dash before the paths"; fi
  return 0
}
parse_command "$@"

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd) || die "cannot find the project root"
BASE="$ROOT/.claude/gate-baseline.txt"
READER="$ROOT/scripts/gate-baseline.sh"

# Paths that are all hash-verified seeded files leave the tool nothing to read: a clean pass, said aloud. Any failure of the filter stays exit 2.
if [ "$SEEDED_RUN" -eq 1 ] && [ "${#SPATHS[@]}" -gt 0 ]; then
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

if [ ! -e "$BASE" ] && [ ! -L "$BASE" ]; then
  exec "$@"
fi
if [ -L "$BASE" ] || [ ! -f "$BASE" ] || [ ! -r "$BASE" ]; then die ".claude/gate-baseline.txt is not a readable regular file"; fi
if [ -L "$READER" ] || [ ! -f "$READER" ] || [ ! -s "$READER" ]; then die "scripts/gate-baseline.sh is missing, linked or empty while a baseline exists"; fi

W=$(mktemp -d "${TMPDIR:-/tmp}/gatebl.XXXXXX") || die "cannot create a temp dir"
trap 'rm -rf "$W"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Only the output format is pinned, by a flag placed right after the tool word so file lists after the double dash stay last.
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
cat "$W/err" >&2
exit "$arc"
