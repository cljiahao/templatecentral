#!/usr/bin/env bash
# scripts/hook-speed.real.test.sh — times the seeded git hooks on a real scaffold of one stack and fails over budget.
# The seeded harness promises pre-commit under 10 s and pre-push under 2 minutes (skills/scaffold/shared/template-late/docs/harness.md); nothing else measures it.
# Per stack: scaffold with the real tc-copy.sh part sequence, install the real dependencies, make one small source change with a changelog fragment, then
#   time `lefthook run pre-commit` (one unmeasured warm-up run first, so the numbers are warm-cache) and `lefthook run pre-push` (one measurement, cold caches
#   of the tools themselves included). Both timings are printed always. The budgets are fixed here and not raised for a slow runner.
# Without network or tools a stack prints SKIPPED:; under CI (CI set or --require) a skip is a failure.
# Usage: bash scripts/hook-speed.real.test.sh --stack nextjs|fastapi [--require]
set -uo pipefail

ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SHARED="$ROOT/skills/scaffold/shared"
# shellcheck source=scripts/pnpm-install-retry.sh
source "$ROOT/scripts/pnpm-install-retry.sh" || { echo "hook-speed.real.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }

PRE_COMMIT_BUDGET=10
PRE_PUSH_BUDGET=120

ST=""
REQUIRE=0
[ -n "${CI:-}" ] && REQUIRE=1
while [ $# -gt 0 ]; do
  case $1 in
    --stack) ST=${2:-}; shift 2 || true ;;
    --require) REQUIRE=1; shift ;;
    *) echo "usage: bash scripts/hook-speed.real.test.sh --stack nextjs|fastapi [--require]" >&2; exit 2 ;;
  esac
done
case $ST in nextjs | fastapi) ;; *) echo "usage: bash scripts/hook-speed.real.test.sh --stack nextjs|fastapi [--require]" >&2; exit 2 ;; esac

T=$(mktemp -d "${TMPDIR:-/tmp}/hookspeed.XXXXXX") || exit 2
trap '[ -d "$T" ] && rm -rf "${T:?}"' EXIT
P="$T/$ST"
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
skip() { # skip <why>: a failure when a skip is not allowed
  if [ "$REQUIRE" = 1 ]; then bad "$ST: $1 (a skip is a failure under CI)"; exit 1; fi
  echo "SKIPPED: $ST: $1"
  exit 0
}
gitc() { git -C "$P" -c core.hooksPath=/dev/null -c user.email=t@example.invalid -c user.name=t -c commit.gpgsign=false "$@"; }
clean() { env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u GITHUB_EVENT_PATH -u BUILD_BUILDID "$@"; }
now() { python3 -c 'import time; print(time.time())'; }

# timed <hook>: runs the hook once, sets SECS (one decimal) and RC, keeps the output in $T/<hook>.log.
timed() {
  local hook=$1 t0 t1
  t0=$(now)
  (cd "$P" && clean "${LEFTHOOK[@]}" run "$hook" < /dev/null > "$T/$hook.log" 2>&1)
  RC=$?
  t1=$(now)
  SECS=$(python3 -c "print(round($t1 - $t0, 1))")
}

# judge <hook> <budget>: prints the timing and fails on a non-zero exit or on a time over the budget.
judge() {
  local hook=$1 budget=$2
  if [ "$RC" -ne 0 ]; then
    bad "$ST $hook exited $RC after ${SECS}s"
    sed 's/\x1b\[[0-9;]*m//g' "$T/$hook.log" | tail -60 | sed 's/^/    /'
    return
  fi
  echo "hook-speed: $ST $hook ${SECS}s (budget ${budget}s)"
  if [ -n "${HOOK_SPEED_VERBOSE:-}" ]; then sed 's/\x1b\[[0-9;]*m//g' "$T/$hook.log" | sed 's/^/    /'; fi
  sed 's/\x1b\[[0-9;]*m//g' "$T/$hook.log" | grep -E '^ +(✓|✗|○) ' | sed 's/^/    /'
  if python3 -c "import sys; sys.exit(0 if $SECS <= $budget else 1)"; then
    ok "$ST $hook within ${budget}s"
  else
    bad "$ST $hook took ${SECS}s, over the ${budget}s budget; the step times are above"
  fi
}

mkdir -p "$P"
for part in stack base agents settings late; do
  TC_STACK=$ST TC_PART=$part bash "$SHARED/tc-copy.sh" "$P" > /dev/null 2>&1 || { bad "$ST: tc-copy part $part failed"; exit 1; }
done
TC_STACK=$ST TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$P" > /dev/null 2>&1 || { bad "$ST: tc-copy part ci failed"; exit 1; }
TC_STACK=$ST TC_PART=manifest bash "$SHARED/tc-copy.sh" "$P" > /dev/null 2>&1 || { bad "$ST: tc-copy part manifest failed"; exit 1; }
printf '# %s\n\nA scaffolded project.\n' "$ST" > "$P/README.md"
git -C "$P" init -q -b main
for tool in git python3; do command -v "$tool" > /dev/null 2>&1 || skip "$tool missing"; done

# The steps the scaffold SKILL runs after the copy (Step 4 install, and shadcn or the OpenAPI export); a gate run on a project without them fails for the wrong reason.
if [ "$ST" = nextjs ]; then
  command -v pnpm > /dev/null 2>&1 || skip "pnpm missing"
  command -v npx > /dev/null 2>&1 || skip "npx missing"
  LEFTHOOK=(pnpm exec lefthook)
  (cd "$P" && pnpm_install_retry > "$T/install.log" 2>&1) || skip "pnpm install failed ($(grep -v '^\s*$' "$T/install.log" | tail -2 | tr '\n' ' '))"
  (cd "$P" && npx --yes shadcn@latest add --yes button card dialog field form input label select separator sonner tabs textarea > "$T/shadcn.log" 2>&1) || skip "shadcn add failed ($(grep -v "^\s*$" "$T/shadcn.log" | tail -3 | tr "\n" " "))"
  (cd "$P" && pnpm_install_retry > "$T/install2.log" 2>&1) || skip "second pnpm install failed ($(grep -v "^\s*$" "$T/install2.log" | tail -2 | tr "\n" " "))"
  # Generated files are not prettier-clean; the first real commit formats them.
  (cd "$P" && pnpm exec eslint --fix --no-warn-ignored src/components/ui > /dev/null 2>&1; pnpm exec prettier --write . > /dev/null 2>&1)
  CHANGE_FILE=src/lib/utils/request-origin.ts
  CHANGE_FROM='\btrustProxy\b'
  CHANGE_TO=proxied
else
  V="$P/.venv"
  PIPLOG="$T/pip.log"
  # uv from PATH when there is one; else the copy the scaffold SKILL installs with pip inside the venv (Step 4).
  if command -v uv > /dev/null 2>&1; then
    uv venv -q --python ">=3.11" "$V" > "$PIPLOG" 2>&1 || skip "venv creation failed ($(tail -1 "$PIPLOG"))"
    UV=(uv)
  else
    { python3 -m venv "$V" && "$V/bin/python" -m pip install -q --disable-pip-version-check uv; } > "$PIPLOG" 2>&1 || skip "venv or uv install failed ($(tail -1 "$PIPLOG"))"
    UV=("$V/bin/uv")
  fi
  {
    cat > "$P/requirements.in" <<'REQ'
fastapi>=0.162.5
uvicorn[standard]
pydantic>=2.14.3
pydantic-settings
python-dotenv
python-multipart>=0.0.33
structlog>=26.1.0
starlette>=1.10.0
certifi>=2026.10.23
REQ
    (cd "$P" && "${UV[@]}" pip compile -q --python "$V/bin/python" requirements.in --universal --generate-hashes -o requirements.txt) \
    && "${UV[@]}" pip install -q --python "$V/bin/python" --require-hashes -r "$P/requirements.txt" \
    && "${UV[@]}" pip install -q --python "$V/bin/python" -r "$P/requirements-dev.txt"; } > "$PIPLOG" 2>&1 || skip "dependency install failed ($(tail -1 "$PIPLOG"))"
  LEFTHOOK=("$V/bin/lefthook")
  export PATH="$V/bin:$PATH"
  (cd "$P" && python3 -I scripts/export-openapi.py > openapi.json 2> "$T/openapi.log") || { bad "$ST: export-openapi failed: $(tail -2 "$T/openapi.log")"; exit 1; }
  (cd "$P" && "$V/bin/ruff" format . > /dev/null 2>&1; "$V/bin/ruff" check --fix . > /dev/null 2>&1)
  CHANGE_FILE=src/utils/date.py
  CHANGE_FROM='year, month = year_month.split\("-"\)'
  CHANGE_TO='year, month = year_month.split("-", 1)'
fi

# The pre-push coverage check runs only a diff-cover that is already installed at the version the CI file pins (it never downloads at push time), so a real
# project has it installed once with pipx. Install that pin into a temp venv and put it first on PATH; a runner or laptop without it would fail on the setup, not the hook.
DC_VER=$(sed -n 's/^[[:space:]]*DIFF_COVER_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' "$P/.github/workflows/ci.yml" | head -1)
[ -n "$DC_VER" ] || { bad "$ST: cannot read the diff-cover pin from the seeded ci.yml"; exit 1; }
if [ "$(diff-cover --version 2> /dev/null | awk '{print $NF}')" != "$DC_VER" ]; then
  { if command -v uv > /dev/null 2>&1; then
      uv venv -q --python ">=3.11" "$T/dc" && uv pip install -q --python "$T/dc/bin/python" "diff-cover==$DC_VER"
    else
      python3 -m venv "$T/dc" && "$T/dc/bin/python" -m pip install -q --disable-pip-version-check "diff-cover==$DC_VER"
    fi; } > "$T/dc.log" 2>&1 || skip "diff-cover $DC_VER install failed ($(tail -1 "$T/dc.log"))"
  export PATH="$T/dc/bin:$PATH"
fi

# Without a package.json the duplication check runs `npx --offline jscpd@<pin>`, which sends no registry request and needs that version already in the npm cache. A real project
# runs the printed warm-up command once; do the same here, outside the timed window, with the pin read from the seeded CI file.
if [ ! -f "$P/package.json" ]; then
  JS_VER=$(sed -n 's/^[[:space:]]*JSCPD_VERSION:[[:space:]]*"\{0,1\}\([0-9][^" ]*\)"\{0,1\}.*/\1/p' "$P/.github/workflows/ci.yml" | head -1)
  [ -n "$JS_VER" ] || { bad "$ST: cannot read the jscpd pin from the seeded ci.yml"; exit 1; }
  command -v npx > /dev/null 2>&1 || skip "npx missing, the duplication check cannot run"
  npx --yes "jscpd@$JS_VER" --version > "$T/js.log" 2>&1 || skip "jscpd $JS_VER warm-up failed ($(tail -1 "$T/js.log"))"
fi

# Base commit on main, then one small source change and a changelog fragment on a work branch.
gitc add -A
gitc commit -q -m "chore: scaffold" || { bad "$ST: base commit failed"; exit 1; }
# A real bare origin, so the gates that read the remote default branch (red-on-base, and check-affected-tests) see a remote as a user's project has one.
git init -q --bare -b main "$T/origin.git"
gitc remote add origin "$T/origin.git"
gitc push -q origin main || { bad "$ST: push of the base commit to the local origin failed"; exit 1; }
gitc symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
gitc checkout -q -b work
perl -pi -e "s/$CHANGE_FROM/$CHANGE_TO/g" "$P/$CHANGE_FILE"
mkdir -p "$P/changelog.d"
printf 'A small change for the hook timing check.\n' > "$P/changelog.d/hook-speed.changed.md"
if [ -z "$(gitc diff --name-only -- "$CHANGE_FILE")" ]; then bad "$ST: the small change did not apply to $CHANGE_FILE (the seeded source moved; update CHANGE_FROM)"; exit 1; fi
gitc add -A

timed pre-commit  # warm-up, not judged
timed pre-commit
judge pre-commit "$PRE_COMMIT_BUDGET"

gitc commit -q -m "chore: small change" || { bad "$ST: change commit failed"; exit 1; }
timed pre-push
judge pre-push "$PRE_PUSH_BUDGET"

# A typical fix: a new source file, its test (red at the base, because the file does not exist there) and a fixed fragment. The red-on-base gate runs alone and its time is added to the pre-push time against the same budget.
if [ "$ST" = nextjs ]; then
  RS=ts
  FIX_SRC=src/lib/utils/rob-probe.ts
  FIX_TEST=src/lib/utils/rob-probe.test.ts
  printf 'export function robProbe(): number {\n  return 1;\n}\n' > "$P/$FIX_SRC"
  printf "import { expect, it } from 'vitest';\nimport { robProbe } from './rob-probe';\n\nit('returns one', () => {\n  expect(robProbe()).toBe(1);\n});\n" > "$P/$FIX_TEST"
else
  RS=py
  FIX_SRC=src/utils/rob_probe.py
  FIX_TEST=test/test_rob_probe.py
  printf 'def rob_probe() -> int:\n    return 1\n' > "$P/$FIX_SRC"
  printf 'from utils.rob_probe import rob_probe\n\n\ndef test_rob_probe() -> None:\n    assert rob_probe() == 1\n' > "$P/$FIX_TEST"
fi
# First a test that passes at the base too: the real runner must see it green and the gate must refuse it (exit 1).
if [ "$ST" = nextjs ]; then
  printf "import { expect, it } from 'vitest';\n\nit('is trivially true', () => {\n  expect(1).toBe(1);\n});\n" > "$P/src/lib/utils/rob-green.test.ts"
else
  printf 'def test_rob_green() -> None:\n    assert 1 == 1\n' > "$P/test/test_rob_green.py"
fi
mv "$P/$FIX_SRC" "$T/fix-src.keep"
mv "$P/$FIX_TEST" "$T/fix-test.keep"
printf 'Fixed the probe.\n' > "$P/changelog.d/hook-speed-fix.fixed.md"
gitc add -A
gitc commit -q -m "fix: green only" || { bad "$ST: green commit failed"; exit 1; }
(cd "$P" && clean bash scripts/check-red-on-base.sh "$RS" < /dev/null > "$T/rob-green.log" 2>&1)
if [ "$?" -eq 1 ]; then ok "$ST red-on-base refuses a fix whose only test passes at the base"; else bad "$ST red-on-base did not refuse a green-at-base test"; tail -10 "$T/rob-green.log" | sed 's/^/    /'; fi
mv "$T/fix-src.keep" "$P/$FIX_SRC"
mv "$T/fix-test.keep" "$P/$FIX_TEST"
gitc add -A
gitc commit -q -m "fix: probe" || { bad "$ST: fix commit failed"; exit 1; }
t0=$(now)
(cd "$P" && clean bash scripts/check-red-on-base.sh "$RS" < /dev/null > "$T/rob.log" 2>&1)
ROB_RC=$?
t1=$(now)
ROB_SECS=$(python3 -c "print(round($t1 - $t0, 1))")
if [ "$ROB_RC" -ne 0 ]; then
  bad "$ST red-on-base exited $ROB_RC after ${ROB_SECS}s"
  tail -20 "$T/rob.log" | sed 's/^/    /'
else
  echo "hook-speed: $ST red-on-base ${ROB_SECS}s for a typical fix (added to pre-push ${SECS}s, budget ${PRE_PUSH_BUDGET}s)"
  if python3 -c "import sys; sys.exit(0 if $SECS + $ROB_SECS <= $PRE_PUSH_BUDGET else 1)"; then
    ok "$ST pre-push plus red-on-base within ${PRE_PUSH_BUDGET}s"
  else
    bad "$ST pre-push plus red-on-base took $(python3 -c "print(round($SECS + $ROB_SECS, 1))")s, over the ${PRE_PUSH_BUDGET}s budget"
  fi
fi

if [ "$fail" = 0 ]; then echo "ALL OK"; else echo "FAILED"; fi
exit "$fail"
