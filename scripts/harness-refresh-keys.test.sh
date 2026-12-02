#!/usr/bin/env bash
# scripts/harness-refresh-keys.test.sh — harness-refresh.sh reads the "stack" and "route" keys of .claude/harness.json only when each is a single, plain key: a repeated key or a value that is not a plain name stops the run before anything is planned.
# Each refusal has a clean control next to it, and none of them writes into the project.
# Usage: bash scripts/harness-refresh-keys.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/skills/migrate/general/harness-refresh.sh"

PASS=0
FAIL=0
check() { if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/hrk.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
n=0
# proj <harness.json text>: a project folder P that detects as nestjs and holds the given manifest.
proj() {
  n=$((n + 1))
  P="$T/p$n"
  mkdir -p "$P/.claude"
  echo '{}' > "$P/nest-cli.json"
  printf '%s' "$1" > "$P/.claude/harness.json"
}
# refresh: a dry run in P; sets OUT, RC, and CHANGED (1 when anything beyond the two fixture files exists).
refresh() {
  OUT=$(bash "$SCRIPT" "$P" 2>&1)
  RC=$?
  CHANGED=$(cd "$P" && find . -type f ! -name nest-cli.json ! -name harness.json | wc -l | tr -d ' ')
}

proj '{"stack":"nestjs","route":"adopt"}'
refresh
check 0 "$RC" "control: one plain stack key and one route key"
has "stack nestjs" "$OUT" "control: the plan runs"

proj '{"stack":"nestjs","other":{"stack":"nestjs"}}'
refresh
check 2 "$RC" "a repeated stack key (nested) stops the run"
has '2 "stack" keys' "$OUT" "the repeated stack key is named"
check 0 "$CHANGED" "a repeated stack key writes nothing"

proj '{"stack":null,"x":{"stack":"nestjs"}}'
refresh
check 2 "$RC" "a null first stack key does not hide a second one"
has '2 "stack" keys' "$OUT" "the null-first case counts both keys"

proj '{"stack":5}'
refresh
check 2 "$RC" "a stack that is not a string stops the run"
has "not a plain stack name" "$OUT" "the non-string stack is named"
check 0 "$CHANGED" "a non-string stack writes nothing"

proj '{"route":null,"x":{"route":"adopt"}}'
refresh
check 2 "$RC" "a null first route key does not hide a second one"
has '2 "route" keys' "$OUT" "the null-first route case counts both keys"

echo "harness-refresh-keys.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
