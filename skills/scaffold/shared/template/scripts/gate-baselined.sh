#!/usr/bin/env bash
# Run a gate; when .claude/gate-baseline.txt exists, forgive only the findings it records. Usage: gate-baselined.sh <lint|types|workflows|dockerfile> -- <command...>
# No baseline file: the command runs unchanged. A baseline that is unreadable, or a missing, linked or empty scripts/gate-baseline.sh, is exit 2, never a skip.
set -u

die() { echo "gate-baselined: $1" >&2; exit 2; }

[ $# -ge 3 ] && [ "$2" = "--" ] || die "usage: gate-baselined.sh <gate> -- <command...>"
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

bash "$READER" -C "$ROOT" validate >/dev/null || die ".claude/gate-baseline.txt is malformed (run: bash scripts/gate-baseline.sh validate)"
bash "$READER" -C "$ROOT" run check "$GATE"
rc=$?
if [ "$rc" -ge 2 ]; then exit 2; fi
exit "$rc"
