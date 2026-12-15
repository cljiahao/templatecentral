#!/usr/bin/env bash
# Real-tool test for the seeded TypeScript size, complexity and unused-code rules.
# Per TS stack: scaffold, install the real eslint and tsc, copy tests/fixtures/ts-size-probe/probe.ts into src/, then check that
#   - eslint reports max-params, max-statements, complexity and max-depth on the probe;
#   - tsc reports TS6133 (noUnusedLocals, noUnusedParameters) and TS2564 (strictPropertyInitialization) on the probe;
#   - each eslint rule stops reporting once its limit is raised in the seeded config (revert proof: the check can fail).
# Without network or tools a stack prints SKIPPED:; under CI (CI set or --require) a skip is a failure.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/pnpm-install-retry.sh
source "$ROOT/scripts/pnpm-install-retry.sh" || { echo "ts-size-rules.real.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }
SHARED="$ROOT/skills/scaffold/shared"
PROBE="$ROOT/tests/fixtures/ts-size-probe/probe.ts"
REQUIRE=0
[ "${1-}" = "--require" ] && REQUIRE=1
[ -n "${CI-}" ] && REQUIRE=1
STACKS="nextjs nestjs vite-react"
[ -n "${TS_SIZE_STACKS-}" ] && STACKS=$TS_SIZE_STACKS
RULES="max-params max-statements complexity max-depth"
T=$(mktemp -d "${TMPDIR:-/tmp}/tssize.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "${T:?}"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
skip() { # skip <stack> <why>: a failure when a skip is not allowed
  if [ "$REQUIRE" = 1 ]; then bad "$1: $2 (a skip is a failure under CI)"; else echo "SKIPPED: $1: $2"; fi
}
[ -f "$PROBE" ] || { echo "FAIL probe fixture missing: $PROBE"; exit 1; }
scaffold() { # scaffold <stack> <dir>
  local st=$1 p=$2 part
  mkdir -p "$p"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" >/dev/null 2>&1 || return 1; done
}
rule_ids() { # rule_ids <dir>: the eslint rule ids reported on src/probe.ts, one per line
  (cd "$1" && pnpm exec eslint -f json src/probe.ts 2>/dev/null) | python3 -c 'import json,sys
for f in json.load(sys.stdin):
    for m in f["messages"]:
        print(m.get("ruleId"))'
}
for st in $STACKS; do
  echo "# $st"
  d="$T/$st"
  if ! scaffold "$st" "$d"; then bad "$st: scaffold failed"; continue; fi
  command -v pnpm >/dev/null 2>&1 || { skip "$st" "pnpm missing"; continue; }
  if ! (cd "$d" && pnpm_install_retry --ignore-scripts --store-dir "$T/pnpm-store" >"$T/$st.log" 2>&1); then skip "$st" "pnpm install failed ($(grep -v "^\s*$" "$T/$st.log" | tail -3 | tr "\n" " "))"; continue; fi
  cp "$PROBE" "$d/src/probe.ts"
  ids=$(rule_ids "$d")
  for r in $RULES; do
    if printf '%s\n' "$ids" | grep -qx "$r"; then ok "$st: eslint reports $r on the probe"; else bad "$st: eslint does not report $r on the probe (got: $(printf '%s' "$ids" | sort -u | tr '\n' ' '))"; fi
  done
  tsout=$(cd "$d" && pnpm exec tsc --noEmit 2>&1)
  for code in TS6133 TS2564; do
    if printf '%s\n' "$tsout" | grep -q "src/probe.ts.*$code"; then ok "$st: tsc reports $code on the probe"; else bad "$st: tsc does not report $code on the probe"; fi
  done
  if [ "$(printf '%s\n' "$tsout" | grep -c 'src/probe.ts.*TS6133')" -ge 2 ]; then ok "$st: tsc reports both the unused local and the unused parameter"; else bad "$st: tsc reports fewer than two TS6133 on the probe"; fi
  # revert proof: raising one limit in the seeded config must silence that rule, so a rule that regresses fails the checks above
  # The sed below relies on the exact "'error', N]" formatting of each rule line in eslint.config.mjs; a reformatted line fails the cmp check below, not silently.
  for r in $RULES; do
    cp "$d/eslint.config.mjs" "$T/eslint.config.bak"
    sed -i.bak -E "s/('?$r'?: \['error', )[0-9]+\]/\19999]/" "$d/eslint.config.mjs" && rm -f "$d/eslint.config.mjs.bak"
    if cmp -s "$d/eslint.config.mjs" "$T/eslint.config.bak"; then bad "$st: the $r limit was not found in eslint.config.mjs"; continue; fi
    if rule_ids "$d" | grep -qx "$r"; then bad "$st: $r still reports with its limit raised"; else ok "$st: $r stops reporting once its limit is raised"; fi
    cp "$T/eslint.config.bak" "$d/eslint.config.mjs"
  done
done
if [ "$fail" = 0 ]; then echo "ALL OK"; else echo "FAILED"; fi
exit "$fail"
