#!/usr/bin/env bash
# scripts/day-one.test.sh — scaffold each stack and CI host with tc-copy.sh into a temp repo and run every seeded gate that needs no network or install; each must pass on day one.
# Regression test for gates that contradict the files the scaffold itself writes.
# Usage: bash scripts/day-one.test.sh
set -uo pipefail
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }

T=$(mktemp -d "${TMPDIR:-/tmp}/dayone.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

clean() { env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u GITHUB_EVENT_PATH -u BUILD_BUILDID "$@"; }

# gate <label> <command...>: run in $P; a pass needs exit 0.
gate() {
  local label=$1 out rc
  shift
  out=$(cd "$P" && clean "$@" 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then ok; else bad "$ST/$HOST $label exited $rc"; printf '%s\n' "$out" | tail -8 | sed 's/^/    /'; fi
}

# obtain_ruff: sets RUFF_CMD to ruff from PATH, else uvx, else a pip install of the spec the seeded project pins in
# requirements-dev.txt into the temp dir (no sudo, no account, no key). Returns 1 when none works. Tried once per run.
RUFF_STATE=""
RUFF_CMD=()
obtain_ruff() {
  if [ -n "$RUFF_STATE" ]; then [ "$RUFF_STATE" = ok ]; return; fi
  RUFF_STATE=no
  local spec
  spec=$(sed -n 's/^\(ruff[<>=!~][^[:space:]#]*\).*$/\1/p' "$REPO_ROOT/skills/scaffold/fastapi/template/requirements-dev.txt" | head -1)
  if command -v ruff > /dev/null 2>&1; then
    RUFF_CMD=(ruff); RUFF_STATE=ok
  elif [ -n "$spec" ] && command -v uvx > /dev/null 2>&1; then
    RUFF_CMD=(uvx --from "$spec" ruff); RUFF_STATE=ok
  elif [ -n "$spec" ] && command -v python3 > /dev/null 2>&1; then
    if python3 -m pip install -q --disable-pip-version-check --target "$T/ruffpkg" "$spec" > /dev/null 2>&1 && [ -x "$T/ruffpkg/bin/ruff" ]; then
      RUFF_CMD=("$T/ruffpkg/bin/ruff"); RUFF_STATE=ok
    fi
  fi
  [ "$RUFF_STATE" = ok ]
}

# ruff_gate: ruff format --check and ruff check on the seeded FastAPI src and test; with no ruff the case is skipped locally and fails closed in CI.
ruff_gate() {
  if ! obtain_ruff; then
    if [ -n "${CI:-}${GITHUB_ACTIONS:-}${TF_BUILD:-}" ]; then bad "$ST/$HOST ruff is not available in CI, so the seeded tests were not format-checked"
    else echo "SKIPPED: ruff could not be found or installed, so the seeded FastAPI src and test were NOT format-checked."; fi
    return 0
  fi
  local -a r=("${RUFF_CMD[@]}")
  gate ruff-format "${r[@]}" format --check src/ test/
  gate ruff-check "${r[@]}" check src/ test/
  local f
  for f in "$P"/scripts/*.py; do
    gate "ruff check skips ${f##*/}" "${r[@]}" check "scripts/${f##*/}"
    gate "ruff format skips ${f##*/}" "${r[@]}" format --check "scripts/${f##*/}"
  done
}

# gate_default FILE KEY: the first default value written as KEY...} in FILE.
gate_default() {
  awk -v key="$2" 'index($0, key) { v = substr($0, index($0, key) + length(key)); sub(/\}.*/, "", v); print v; exit }' "$1"
}

# gate_outputs_ignored: every path a seeded gate writes is ignored and the tree stays clean; rows are <path> <writer>.
# SBOM needs a lockfile (network) and a review record needs a verdict, so those files are made by hand.
gate_outputs_ignored() {
  local sbom dc rows row p dirty
  sbom=$(gate_default "$P/scripts/generate-sbom.sh" 'SBOM_OUT:-')
  dc=$(gate_default "$P/.claude/ci-gates.sh" 'DIFF_COVER_OUTPUT:-')
  if [ -z "$sbom" ] || [ -z "$dc" ]; then bad "$ST/$HOST cannot read the SBOM or diff-cover output path from the gates"; return; fi
  rows="$sbom sbom-gate
$dc diffcover-gate
dist/x bundle-gate-build-and-sbom
.claude/skill-usage.log skill-usage-log-hook"
  case $ST in
    fastapi) rows="$rows
coverage.xml verify-gate-pytest-cov
.coverage verify-gate-pytest-cov
htmlcov/x verify-gate-pytest-cov
.pytest_cache/x verify-gate-pytest
.ruff_cache/x verify-gate-ruff" ;;
    *) rows="$rows
coverage/x verify-gate-vitest-coverage
tsconfig.tsbuildinfo verify-gate-tsc" ;;
  esac
  if [ "$ST" = nextjs ]; then rows="$rows
.next/x bundle-gate-build"; fi
  while IFS= read -r row; do
    p=${row%% *}
    if ! git -C "$P" check-ignore -q "$p"; then bad "$ST/$HOST ${row#* } writes $p but .gitignore does not ignore it"; fi
  done <<< "$rows"
  # dist/ is the root build and SBOM output only; developer source under src/ must stay visible to the git gates.
  if git -C "$P" check-ignore -q src/dist/x; then bad "$ST/$HOST ignores src/dist/x, which hides developer source from the git gates"; fi
  mkdir -p "$P/$(dirname "$sbom")" && : > "$P/$sbom" && : > "$P/$dc"
  dirty=$(git -C "$P" status --porcelain)
  if [ -z "$dirty" ]; then ok; else bad "$ST/$HOST tree is dirty after the gates: $dirty"; fi
}

# ts_helpers_skipped: every hash-guarded seeded scripts/*.mjs is named in the eslint ignores and in .prettierignore, so the first commit's format-lint cannot parse-fail or rewrite it.
ts_helpers_skipped() {
  local list f stem
  list=$(grep -o '"scripts/[^"]*\.mjs"' "$P/.claude/harness.json" | tr -d '"')
  if [ -z "$list" ]; then bad "$ST/$HOST harness.json lists no seeded scripts/*.mjs"; return 0; fi
  for f in $list; do
    stem=${f#scripts/}
    stem=${stem%.mjs}
    gate "eslint ignores $f" grep -Eq "'scripts/(\{([a-z-]+,)*$stem(,[a-z-]+)*\}|$stem)\.mjs'" eslint.config.mjs
    gate "prettier ignores $f" grep -qx "$f" .prettierignore
  done
}

# step2_budget: the pristine scaffold, after the scaffold SKILL's Step 2 short-description edit (prettier / ruff format collapse the
# multi-line default to one line, so source shrinks), must sit at least 2 points under the test-budget limit of 35. --no-base skips the
# day-two allowance, which would otherwise mask a pristine breach.
step2_budget() {
  local c="$T/$ST-$HOST-step2"
  cp -R "$P" "$c"
  case $ST in
    nestjs) python3 - "$c/src/config/env.config.ts" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = re.sub(r"PROJECT_DESCRIPTION: z\n\s+\.string\(\)\n\s+\.min\(1\)\n\s+\.default\('[^']*'\),", "PROJECT_DESCRIPTION: z.string().min(1).default('Todo API'),", s)
open(p, "w").write(s)
PY
      ;;
    fastapi) python3 - "$c/src/core/config.py" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s = re.sub(r'PROJECT_DESCRIPTION: str = Field\(\n\s+default="""\n.*?\n\s+"""\n\s+\)', 'PROJECT_DESCRIPTION: str = Field(default="Todo API")', s, flags=re.S)
open(p, "w").write(s)
PY
      ;;
  esac
  local out rc
  out=$(cd "$c" && clean env TEST_BUDGET_MAX_RATIO=33 bash scripts/test-budget.sh --no-base 2>&1)
  rc=$?
  if [ "$rc" -eq 0 ]; then ok; else bad "$ST/$HOST pristine scaffold is within 2 points of the test-budget limit after Step 2 (limit 33 here): $out"; fi
  rm -rf "$c"
}

# orphan_files (nestjs): every seeded src file is named by another src file; only main.ts is an entry. A helper nothing imports is a dead
# export that knip fails on the first push (scaffold-time knip needs an install, so this is the install-free proxy).
orphan_files() {
  local f b o
  while read -r f; do
    b=$(basename "$f" .ts)
    [ "$b" = main ] && continue
    [ "$b" = index ] && b=$(basename "$(dirname "$f")")
    if ! grep -rqw --include='*.ts' --exclude="$(basename "$f")" -e "$b" "$P/src"; then o="$o $f"; fi
  done < <(cd "$P" && find src -name '*.ts')
  if [ -z "${o:-}" ]; then ok; else bad "$ST/$HOST seeded src file no other src file names (dead on first push):$o"; fi
}

for ST in nestjs nextjs vite-react fastapi; do
  for HOST in github azure; do
    P="$T/$ST-$HOST"
    mkdir -p "$P"
    for part in stack base agents settings late; do
      TC_STACK=$ST TC_PART=$part bash "$SHARED/tc-copy.sh" "$P" > /dev/null 2>&1 || bad "$ST/$HOST tc-copy part $part failed"
    done
    TC_STACK=$ST TC_PART=ci TC_CI=$HOST bash "$SHARED/tc-copy.sh" "$P" > /dev/null 2>&1 || bad "$ST/$HOST tc-copy part ci failed"
    TC_STACK=$ST TC_PART=manifest bash "$SHARED/tc-copy.sh" "$P" > /dev/null 2>&1 || bad "$ST/$HOST tc-copy part manifest failed"
    printf '# %s\n\nA scaffolded project.\n' "$ST" > "$P/README.md"
    git -C "$P" init -q -b main
    git -C "$P" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q --allow-empty -m "chore: root"
    ROOT=$(git -C "$P" rev-parse HEAD)
    git -C "$P" add -A
    git -C "$P" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: scaffold" || bad "$ST/$HOST base commit failed"
    git -C "$P" checkout -q -b work
    git -C "$P" update-ref refs/remotes/origin/main main
    git -C "$P" update-ref refs/remotes/origin/root "$ROOT"

    gate harness bash .claude/verify-harness.sh
    gate docs bash scripts/check-docs.sh
    gate testbudget bash scripts/test-budget.sh
    step2_budget
    gate workarounds bash scripts/check-workarounds.sh origin/main
    gate workarounds-whole-scaffold bash scripts/check-workarounds.sh origin/root
    gate ratchet bash scripts/gate-ratchet.sh auto
    gate ratchet-whole-scaffold bash scripts/gate-ratchet.sh "$ROOT"
    gate envexample bash scripts/check-env-example.sh
    gate workflows bash scripts/check-workflows.sh
    gate supplychain bash scripts/check-supply-chain.sh
    gate dockerfile bash scripts/check-dockerfile.sh
    gate_outputs_ignored
    gate changelog-seeded bash -c 'head -n 1 CHANGELOG.md | grep -qx "# Changelog" && grep -qx "## \[Unreleased\]" CHANGELOG.md'
    case $ST in
      fastapi)
        gate ignores bash -c 'git check-ignore -q coverage.xml && git check-ignore -q .coverage'
        gate coverage-floor grep -q 'fail_under = 80' pyproject.toml
        ruff_gate
        gate exclusions bash scripts/check-exclude-reasons.sh
        ;;
      nestjs)
        gate ignores bash -c 'git check-ignore -q coverage/x && git check-ignore -q blob/x'
        ts_helpers_skipped
        orphan_files
        gate coverage-floor grep -Eq 'thresholds: [{] lines: 80' vitest.config.mts
        ;;
      nextjs)
        gate ignores bash -c 'git check-ignore -q coverage/x'
        ts_helpers_skipped
        gate eslint-no-debugger grep -Fq "'no-debugger': 'error'" eslint.config.mjs
        gate coverage-floor grep -Eq 'thresholds: [{] lines: 80' vitest.config.ts
        ;;
      vite-react)
        gate ignores bash -c 'git check-ignore -q coverage/x'
        ts_helpers_skipped
        gate coverage-floor grep -Eq 'thresholds: [{] lines: 80' vite.config.ts
        ;;
    esac
  done
done

# Python hook shim: the installed hook files name .venv by absolute path. A real lefthook cannot be built offline here, so a stub
# runner stands in for .venv/bin/lefthook: `install` writes hook files shaped like the stock lefthook shim (same fallback line), `run` refuses a
# message that is not conventional. The seeded scripts/hook-shim.sh is the real file under test.
hs_make_stub() {
  mkdir -p "$1/.venv/bin"
  cat > "$1/.venv/bin/lefthook" <<'STUB'
#!/bin/sh
self="$(cd "$(dirname "$0")" && pwd)/lefthook"
case "$1" in
  -h) exit 0 ;;
  install)
    for h in pre-commit commit-msg pre-push; do
      f="$(git rev-parse --path-format=absolute --git-path hooks)/$h"
      {
        printf '#!/bin/sh\n\ncall_lefthook()\n{\n  if lefthook -h >/dev/null 2>&1\n  then\n    lefthook "$@"\n'
        printf '  elif %s -h >/dev/null 2>&1\n  then\n    %s "$@"\n  else\n    echo "Can'"'"'t find lefthook in PATH"\n  fi\n}\n\n' "$self" "$self"
        printf 'call_lefthook run "%s" "$@"\n' "$h"
      } > "$f"
      chmod +x "$f"
    done ;;
  run)
    if [ "$2" = commit-msg ]; then grep -Eq '^(feat|fix|chore)(\(.+\))?: .+' "$3" || { echo "stub: not a conventional message" >&2; exit 1; }; fi
    exit 0 ;;
esac
STUB
  chmod +x "$1/.venv/bin/lefthook"
}
hs_commit() { git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q --allow-empty -m "$2" 2>&1; }
hs_expect() { # <label> <want: 0|1> <rc>
  if { [ "$2" = 0 ] && [ "$3" -eq 0 ]; } || { [ "$2" = 1 ] && [ "$3" -ne 0 ]; }; then ok; else bad "hook-shim: $1 (exit $3)"; fi
}
hs_has() { case $2 in *"$3"*) ok ;; *) bad "hook-shim: $1: output lacks '$3': $2" ;; esac; }
hook_shim_probes() {
  local A="$T/hs-a" B="$T/hs-b" out rc
  mkdir -p "$T/nolh"; printf '#!/bin/sh\nexit 127\n' > "$T/nolh/lefthook"; chmod +x "$T/nolh/lefthook"
  local PATH="$T/nolh:$PATH"
  cp -R "$T/fastapi-github" "$A"
  git -C "$A" checkout -q work 2>/dev/null
  hs_make_stub "$A"
  out=$(cd "$A" && bash scripts/hook-shim.sh install 2>&1); hs_expect "install exits 0" 0 $?
  # control: the hooks run and a bad message is refused, a good one passes
  out=$(hs_commit "$A" "bad message"); hs_expect "control: bad commit refused" 1 $?
  out=$(hs_commit "$A" "feat: ok"); hs_expect "control: good commit passes" 0 $?
  git init -q --bare "$T/hs-remote.git"; git -C "$A" remote add origin "$T/hs-remote.git"
  out=$(git -C "$A" push -q origin work 2>&1); hs_expect "control: push passes" 0 $?
  # moved: the stub path baked into the hooks is gone
  mv "$A" "$B"; rm -rf "$B/.venv"
  out=$(hs_commit "$B" "bad message"); rc=$?; hs_expect "moved: bad commit refused" 1 $rc
  hs_has "moved: commit names the repair command" "$out" "run: bash scripts/hook-shim.sh install"
  out=$(hs_commit "$B" "feat: ok"); hs_expect "moved: good commit refused too" 1 $?
  out=$(git -C "$B" push -q origin work 2>&1); rc=$?; hs_expect "moved: push refused" 1 $rc
  hs_has "moved: push names the repair command" "$out" "run: bash scripts/hook-shim.sh install"
  # repair: a new runner, the repair command, and the gates run again
  hs_make_stub "$B"
  out=$(cd "$B" && bash scripts/hook-shim.sh install 2>&1); hs_expect "repair exits 0" 0 $?
  out=$(hs_commit "$B" "bad message"); rc=$?; hs_expect "repaired: bad commit refused by the runner" 1 $rc
  hs_has "repaired: refusal comes from the runner" "$out" "stub: not a conventional message"
  out=$(hs_commit "$B" "feat: ok"); hs_expect "repaired: good commit passes" 0 $?
  # venv removed in place
  rm -rf "$B/.venv"
  out=$(hs_commit "$B" "feat: ok"); rc=$?; hs_expect "venv removed: commit refused" 1 $rc
  hs_has "venv removed: names the repair command" "$out" "run: bash scripts/hook-shim.sh install"
  # a plain install replaces the refusal; check puts it back, and reports a missing hook
  hs_make_stub "$B"; (cd "$B" && .venv/bin/lefthook install)
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1); hs_expect "check after a plain install exits 0" 0 $?
  rm -rf "$B/.venv"
  out=$(hs_commit "$B" "feat: ok"); hs_expect "check re-applied the refusal" 1 $?
  rm -f "$B/.git/hooks/pre-push"
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1); rc=$?; hs_expect "check: missing hook exits 1" 1 $rc
  hs_has "check: missing hook names the repair command" "$out" "run: bash scripts/hook-shim.sh install"
  # an unknown hook shape is refused, never accepted
  printf '#!/bin/sh\nexit 0\n' > "$B/.git/hooks/pre-push"; chmod +x "$B/.git/hooks/pre-push"
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1); hs_expect "check: unknown shape exits 1" 1 $?
  # marker only in a comment, stock fail-open fallback still there: must not count as patched
  hs_make_stub "$B"; (cd "$B" && .venv/bin/lefthook install)
  printf '# templatecentral: lefthook not found, hook refused\n' >> "$B/.git/hooks/pre-push"
  rm -rf "$B/.venv"
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1); hs_expect "comment marker: check repairs the stock fallback" 0 $?
  if grep -qF "Can't find lefthook in PATH" "$B/.git/hooks/pre-push"; then bad "hook-shim: comment marker: stock fallback still present"; else ok; fi
  out=$(git -C "$B" push -q origin work 2>&1); rc=$?; hs_expect "comment marker: push refused" 1 $rc
  # marker only in a comment and no stock fallback (fallback replaced by something else): refused, never accepted
  { printf '#!/bin/sh\n# templatecentral: lefthook not found, hook refused\nif true; then\n  echo hi\nfi\n'; } > "$B/.git/hooks/pre-push"; chmod +x "$B/.git/hooks/pre-push"
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1); hs_expect "comment marker without fallback: check exits 1" 1 $?
  # marker echoed to stdout, not stderr, or without exit 1: not the refusal
  printf '#!/bin/sh\nif true; then\n  :\nelse\n  echo "templatecentral: lefthook not found, hook refused; run: bash scripts/hook-shim.sh install"\n  exit 0\nfi\n' > "$B/.git/hooks/pre-push"
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1); hs_expect "marker without stderr and exit 1: check exits 1" 1 $?
  # atomic rewrite keeps the mode and leaves no temp files
  hs_make_stub "$B"; (cd "$B" && .venv/bin/lefthook install); rm -rf "$B/.venv"
  out=$(cd "$B" && bash scripts/hook-shim.sh check 2>&1)
  if [ -x "$B/.git/hooks/pre-commit" ]; then ok; else bad "hook-shim: rewritten hook lost its execute bit"; fi
  leftover=0
  for f in "$B/.git/hooks"/pre-commit.*; do
    case $f in *.sample) ;; *) [ -e "$f" ] && leftover=1 ;; esac
  done
  if [ "$leftover" -eq 0 ]; then ok; else bad "hook-shim: temp file left in the hooks folder"; fi
  # stock layout: the real lefthook shim has more branches and a deeper fallback
  hs_probe_real_layout
}
# The real lefthook shim: LEFTHOOK_BIN branch, PATH branch, baked path, then a node_modules/bundle/go chain ending in the fail-open echo.
hs_make_stub_real() {
  mkdir -p "$1/.venv/bin"
  cat > "$1/.venv/bin/lefthook" <<'STUB'
#!/bin/sh
self="$(cd "$(dirname "$0")" && pwd)/lefthook"
case "$1" in
  -h) exit 0 ;;
  install)
    for h in pre-commit commit-msg pre-push; do
      f="$(git rev-parse --path-format=absolute --git-path hooks)/$h"
      cat > "$f" <<SHIM
#!/bin/sh

if [ "\$LEFTHOOK" = "0" ]; then
  exit 0
fi

call_lefthook()
{
  if test -n "\$LEFTHOOK_BIN"
  then
    "\$LEFTHOOK_BIN" "\$@"
  elif lefthook -h >/dev/null 2>&1
  then
    lefthook "\$@"
  elif $self -h >/dev/null 2>&1
  then
    $self "\$@"
  else
    dir="\$(git rev-parse --show-toplevel)"
    if test -f "\$dir/node_modules/lefthook/bin/index.js"
    then
      "\$dir/node_modules/lefthook/bin/index.js" "\$@"
    elif bundle exec lefthook -h >/dev/null 2>&1
    then
      bundle exec lefthook "\$@"
    elif pnpm lefthook -h >/dev/null 2>&1
    then
      pnpm lefthook "\$@"
    else
      echo "Can't find lefthook in PATH"
    fi
  fi
}

call_lefthook run "$h" "\$@"
SHIM
      chmod +x "$f"
    done ;;
  run)
    if [ "$2" = commit-msg ]; then grep -Eq '^(feat|fix|chore)(\(.+\))?: .+' "$3" || { echo "stub: not a conventional message" >&2; exit 1; }; fi
    exit 0 ;;
esac
STUB
  chmod +x "$1/.venv/bin/lefthook"
}
hs_probe_real_layout() {
  local C="$T/hs-c" D="$T/hs-d" out rc
  cp -R "$T/fastapi-github" "$C"
  git -C "$C" checkout -q work 2>/dev/null
  hs_make_stub_real "$C"
  out=$(cd "$C" && bash scripts/hook-shim.sh install 2>&1); hs_expect "real layout: install exits 0" 0 $?
  out=$(hs_commit "$C" "bad message"); hs_expect "real layout control: bad commit refused" 1 $?
  out=$(hs_commit "$C" "feat: ok"); hs_expect "real layout control: good commit passes" 0 $?
  mv "$C" "$D"; rm -rf "$D/.venv"
  out=$(hs_commit "$D" "feat: ok"); rc=$?; hs_expect "real layout moved: commit refused" 1 $rc
  hs_has "real layout moved: names the repair command" "$out" "run: bash scripts/hook-shim.sh install"
  hs_make_stub_real "$D"; (cd "$D" && .venv/bin/lefthook install); rm -rf "$D/.venv"
  out=$(cd "$D" && bash scripts/hook-shim.sh check 2>&1); hs_expect "real layout: check after a plain install exits 0" 0 $?
  out=$(hs_commit "$D" "feat: ok"); rc=$?; hs_expect "real layout plain install: commit refused" 1 $rc
  hs_has "real layout plain install: names the repair command" "$out" "run: bash scripts/hook-shim.sh install"
}
hook_shim_probes

echo "day-one: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
