#!/usr/bin/env bash
# scripts/gate-baselined-paths.test.sh — gate-baselined.sh refuses a path word that holds a control character (tab, carriage return, newline), as well as the shell operators, and still runs a plain path.
# The probe is paired with a guard: with the control-character test removed from the real script, the probe fails.
# Usage: bash scripts/gate-baselined-paths.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$REPO_ROOT/skills/scaffold/shared/template/scripts/gate-baselined.sh"

PASS=0
FAIL=0
check() { if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/gbp.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/scripts" "$T/.claude"
printf '#!/usr/bin/env bash\necho ran\n' > "$T/scripts/check-docs.sh"

# gate <script> <path word>: runs the docs gate with one path word in a project with no baseline; sets OUT and RC.
gate() {
  OUT=$(cd "$T" && bash "$1" docs -- bash scripts/check-docs.sh --raw "$2" 2>&1)
  RC=$?
}

cp "$SRC" "$T/scripts/gate-baselined.sh"
gate "$T/scripts/gate-baselined.sh" "docs/plain.md"
check 0 "$RC" "plain path: runs ($OUT)"
for name in tab cr lf; do
  case "$name" in
    tab) w=$(printf 'a\tb') ;;
    cr) w=$(printf 'a\rb') ;;
    lf) w=$(printf 'a\nb') ;;
  esac
  gate "$T/scripts/gate-baselined.sh" "$w"
  check 2 "$RC" "control char [$name]: refused with exit 2 ($OUT)"
  check 1 "$(printf '%s' "$OUT" | grep -c 'not a plain path')" "control char [$name]: names the cause"
done

# guard: without the control-character test, tab and carriage return get through
sed 's/|\*\[\[:cntrl:\]\]\*) return 1/) return 1/' "$SRC" > "$T/scripts/gate-baselined.sh"
if cmp -s "$SRC" "$T/scripts/gate-baselined.sh"; then same=0; else same=1; fi
check 1 "$same" "guard: the mutation changed the script"
gate "$T/scripts/gate-baselined.sh" "$(printf 'a\tb')"
check 0 "$RC" "guard: tab path runs when the test is removed ($OUT)"

echo "gate-baselined-paths: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
