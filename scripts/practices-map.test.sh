#!/usr/bin/env bash
# shellcheck disable=SC2016  # fixtures and the grep hold literal backticks on purpose
# scripts/practices-map.test.sh — docs/practices.md keeps to its shape and names only paths that exist.
# Usage: bash scripts/practices-map.test.sh [map-file]   (default docs/practices.md)
# The table has five cells per row: ID, Source, Practice, Seeded files, Status. Checks: every row has a source
# link, a status of covered, partial or not adopted, and every backticked path in the Seeded files cell exists
# in the repo; a covered or partial row names at least one path; a not adopted row names none ("none").
# Not caught: a path that exists but does not implement the practice, and a wrong status.
set -uo pipefail
REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "practices-map.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
PASS=0
FAIL=0

# scan <file> — prints one problem per line; empty output means the map is sound.
scan() {
  local file=$1 rows=0 line id src files status path
  while IFS= read -r line; do
    [[ "$line" == '|'* ]] || continue
    IFS='|' read -r _ id src _ files status _ <<< "$line"
    id=${id//[[:space:]]/}
    [[ -n "$id" && "$id" != ID && "$id" != -* ]] || continue
    rows=$((rows + 1))
    [[ "$src" == *'](https://'* || "$src" == *'<https://'* ]] || echo "$id: no source link"
    status=${status#"${status%%[![:space:]]*}"}
    case "$status" in
      covered* | partial* | "not adopted"*) ;;
      *) echo "$id: status is not covered, partial or not adopted" ;;
    esac
    local n=0
    while IFS= read -r path; do
      [[ -n "$path" ]] || continue
      n=$((n + 1))
      [[ "$path" != /* && "$path" != *..* ]] || { echo "$id: path not relative to the repo: $path"; continue; }
      [[ -e "$REPO/$path" ]] || echo "$id: missing path $path"
    done < <(printf '%s\n' "$files" | grep -o '`[^`]*`' | tr -d '`')
    case "$status" in
      "not adopted"*) [[ $n -eq 0 ]] || echo "$id: not adopted but names a path" ;;
      *) [[ $n -gt 0 ]] || echo "$id: ${status%% *} but names no path" ;;
    esac
  done < "$file"
  [[ $rows -gt 0 ]] || echo "no rows found in $file"
}

MAP=${1:-$REPO/docs/practices.md}
[[ -f "$MAP" ]] || { echo "practices-map.test.sh: $MAP not found" >&2; exit 2; }
check "" "$(scan "$MAP")" "docs/practices.md rows are sound"

# Probes: the scan must fail each planted defect.
T=$(mktemp -d "${TMPDIR:-/tmp}/practices-map.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
H='| ID | Source | Practice | Seeded files | Status |
|----|--------|----------|--------------|--------|'
probe() { # probe <want-substring> <row> <description>
  printf '%s\n%s\n' "$H" "$2" > "$T/m.md"
  local got
  got=$(scan "$T/m.md")
  if [[ "$got" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — got [$got]"; fi
}
probe "X2: missing path" '| X2 | [s](https://example.com) | p | `no/such/file.sh` | covered |' "a missing path fails"
probe "X3: no source link" '| X3 | none | p | `AGENTS.md` | covered |' "a row with no source link fails"
probe "X4: status" '| X4 | [s](https://example.com) | p | `AGENTS.md` | maybe |' "a bad status fails"
probe "X5: covered but names no path" '| X5 | [s](https://example.com) | p | none | covered |' "covered with no path fails"
probe "X6: not adopted but names a path" '| X6 | [s](https://example.com) | p | `AGENTS.md` | not adopted: x |' "not adopted with a path fails"
probe "X7: path not relative" '| X7 | [s](https://example.com) | p | `/etc/hosts` | covered |' "an absolute path fails"
probe "X8: path not relative" '| X8 | [s](https://example.com) | p | `../x` | covered |' "a parent path fails"
printf '%s\n' "$H" > "$T/m.md"
check "no rows found in $T/m.md" "$(scan "$T/m.md")" "an empty table fails"
check "" "$(printf '%s\n%s\n' "$H" '| X1 | [s](https://example.com) | p | `AGENTS.md` | covered |' > "$T/m.md"; scan "$T/m.md")" "a sound probe row passes"

echo "practices-map.test.sh: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
