#!/usr/bin/env bash
# Every seeded eslint config must name 'sonarjs/cognitive-complexity' exactly once: gate-ratchet.sh reads a repeated key as "multi" and skips the complexity ratchet.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
fail=0
n=0
for f in "$ROOT"/skills/scaffold/*/template/eslint.config.*; do
  [ -f "$f" ] || continue
  n=$((n + 1))
  c=$(grep -oE "['\"]sonarjs/cognitive-complexity['\"]" "$f" | wc -l | tr -d '[:space:]')
  rel=${f#"$ROOT"/}
  if [ "$c" = 1 ]; then echo "ok   $rel"; else echo "FAIL $rel: sonarjs/cognitive-complexity named $c times, want exactly 1"; fail=1; fi
done
[ "$n" -gt 0 ] || { echo "FAIL no seeded eslint config found"; fail=1; }
exit "$fail"
