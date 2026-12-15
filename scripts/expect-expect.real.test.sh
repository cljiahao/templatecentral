#!/usr/bin/env bash
# Real-tool test for the seeded vitest/expect-expect and vitest/valid-expect rules: a test that asserts nothing, and a test whose expect() has no matcher, fail lint on every TypeScript stack.
# Per TS stack: scaffold, install the real eslint and plugin, copy tests/fixtures/expect-expect-probe into the stack's test folder, then check that
#   - eslint reports vitest/expect-expect on assertless.test.ts (the probe) and vitest/valid-expect on matcherless.test.ts (a bare expect(x)), and neither on asserting.test.ts (the control: expect(x).toBe(1));
#   - the report is an error, not a warning;
#   - the report is gone once the rule line is removed from the seeded config (revert proof: the check can fail).
# Without network or tools a stack prints SKIPPED:; under CI (CI set or --require) a skip is a failure.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/pnpm-install-retry.sh
source "$ROOT/scripts/pnpm-install-retry.sh" || { echo "expect-expect.real.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }
SHARED="$ROOT/skills/scaffold/shared"
FIX="$ROOT/tests/fixtures/expect-expect-probe"
REQUIRE=0
[ "${1-}" = "--require" ] && REQUIRE=1
[ -n "${CI-}" ] && REQUIRE=1
STACKS="nextjs nestjs vite-react"
[ -n "${EXPECT_STACKS-}" ] && STACKS=$EXPECT_STACKS
T=$(mktemp -d "${TMPDIR:-/tmp}/expectexpect.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "${T:?}"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
skip() { # skip <stack> <why>: a failure when a skip is not allowed
  if [ "$REQUIRE" = 1 ]; then bad "$1: $2 (a skip is a failure under CI)"; else echo "SKIPPED: $1: $2"; fi
}
if [ ! -f "$FIX/assertless.test.ts" ] || [ ! -f "$FIX/asserting.test.ts" ] || [ ! -f "$FIX/matcherless.test.ts" ]; then
  echo "FAIL probe fixtures missing in $FIX"
  exit 1
fi
scaffold() { # scaffold <stack> <dir>
  local st=$1 p=$2 part
  mkdir -p "$p"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" >/dev/null 2>&1 || return 1; done
}
test_dir() { # test_dir <stack>: a folder the stack's seeded config lints as tests
  case "$1" in vite-react) echo src ;; *) echo test ;; esac
}
# report <dir> <file> [rule]: prints "<severity> <ruleId>" per message of the rule (default vitest/expect-expect) on the file (severity 2 is an error)
report() {
  (cd "$1" && pnpm exec eslint -f json "$2" 2>/dev/null) | python3 -c 'import json,sys
for f in json.load(sys.stdin):
    for m in f["messages"]:
        if m.get("ruleId") == sys.argv[1]:
            print(m["severity"], m["ruleId"])' "${3:-vitest/expect-expect}"
}
for st in $STACKS; do
  echo "# $st"
  d="$T/$st"
  if ! scaffold "$st" "$d"; then bad "$st: scaffold failed"; continue; fi
  command -v pnpm >/dev/null 2>&1 || { skip "$st" "pnpm missing"; continue; }
  if ! (cd "$d" && pnpm_install_retry --ignore-scripts --store-dir "$T/pnpm-store" >"$T/$st.log" 2>&1); then skip "$st" "pnpm install failed ($(grep -v "^\s*$" "$T/$st.log" | tail -3 | tr "\n" " "))"; continue; fi
  td=$(test_dir "$st")
  pristine="$(report "$d" .)$(report "$d" . vitest/valid-expect)"
  if [ -z "$pristine" ]; then ok "$st: the seeded tests all assert"; else bad "$st: a seeded test is reported: $pristine"; fi
  # nestjs lints src specs as *.spec.ts and test specs as *.{spec,test}.ts: the probe name matches every stack's test glob in its test folder
  mkdir -p "$d/$td"
  cp "$FIX/assertless.test.ts" "$FIX/asserting.test.ts" "$FIX/matcherless.test.ts" "$d/$td/"
  probe=$(report "$d" "$td/assertless.test.ts")
  control="$(report "$d" "$td/asserting.test.ts")$(report "$d" "$td/asserting.test.ts" vitest/valid-expect)"
  bare=$(report "$d" "$td/matcherless.test.ts" vitest/valid-expect)
  if [ "$bare" = "2 vitest/valid-expect" ]; then ok "$st: expect(x) with no matcher is an error"; else bad "$st: bare expect not reported as an error (got: ${bare:-nothing})"; fi
  if [ "$probe" = "2 vitest/expect-expect" ]; then ok "$st: an assertion-less test is an error"; else bad "$st: probe not reported as an error (got: ${probe:-nothing})"; fi
  if [ -z "$control" ]; then ok "$st: a test with expect() is clean"; else bad "$st: control reported: $control"; fi
  cp "$d/eslint.config.mjs" "$T/eslint.config.bak"
  grep -v "'vitest/expect-expect': 'error'," "$T/eslint.config.bak" > "$d/eslint.config.mjs"
  if cmp -s "$d/eslint.config.mjs" "$T/eslint.config.bak"; then bad "$st: rule line not found in eslint.config.mjs"; continue; fi
  if [ -z "$(report "$d" "$td/assertless.test.ts")" ]; then ok "$st: removing the rule silences the probe (revert proof)"; else bad "$st: probe still reported with the rule removed"; fi
  cp "$T/eslint.config.bak" "$d/eslint.config.mjs"
  grep -v "'vitest/valid-expect': 'error'," "$T/eslint.config.bak" > "$d/eslint.config.mjs"
  if cmp -s "$d/eslint.config.mjs" "$T/eslint.config.bak"; then bad "$st: valid-expect line not found in eslint.config.mjs"; continue; fi
  if [ -z "$(report "$d" "$td/matcherless.test.ts" vitest/valid-expect)" ]; then ok "$st: removing valid-expect silences the bare-expect probe (revert proof)"; else bad "$st: bare-expect probe still reported with the rule removed"; fi
  cp "$T/eslint.config.bak" "$d/eslint.config.mjs"
done
if [ "$fail" = 0 ]; then echo "ALL OK"; else echo "FAILED"; fi
exit "$fail"
