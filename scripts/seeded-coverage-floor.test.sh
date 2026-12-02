#!/usr/bin/env bash
# scripts/seeded-coverage-floor.test.sh — the seeded scripts/set-coverage-floor.sh, which records the coverage floor of an adopted project in the project's own test config, and the ratchet that then protects it.
# pnpm and python are stubs on a private PATH that write a coverage report with a chosen percentage, so nothing is installed and nothing touches the network. Each probe of the threat model has a clean control next to the attack.
# Usage: bash scripts/seeded-coverage-floor.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
SCRIPT="${SEEDED_COVERAGE_FLOOR_SCRIPT:-$SH/template/scripts/set-coverage-floor.sh}"
RATCHET="$SH/template/scripts/gate-ratchet.sh"
PYDIRS="$SH/template-py/scripts/py-test-dirs.sh"

PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
hasnot() { # hasnot <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] unexpectedly in [$2]"; fi
}
section() { echo "-- $1"; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-cf.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# A private PATH: the system tools the script needs, linked one by one, plus the two stubs.
SYS="$T/sys"
mkdir -p "$SYS"
for tool in git bash sh sed awk grep head tail tr wc cat rm mkdir date dirname basename mktemp ls touch env expr sort uniq cut cp mv find; do
  p=$(command -v "$tool" 2>/dev/null) || continue
  case "$p" in /*) ln -sf "$p" "$SYS/$tool" ;; esac
done

# FAKE_PCT is the line coverage the stub reports. FAKE_MODE: ok, fail (the run exits 1), garbage (a report with no readable number), none (no report is written). FAKE_LOG gets one line per call.
STUBS="$T/stubs"
mkdir -p "$STUBS"
cat > "$STUBS/pnpm" << 'STUB'
#!/usr/bin/env bash
echo "pnpm $*" >> "${FAKE_LOG:-/dev/null}"
dir=""
for a in "$@"; do case "$a" in --coverage.reportsDirectory=*) dir=${a#--coverage.reportsDirectory=} ;; esac; done
case "${FAKE_MODE:-ok}" in
  fail) echo "1 test failed"; exit 1 ;;
  none) exit 0 ;;
  garbage) mkdir -p "$dir"; echo '{"total":{"lines":{"pct":"Unknown"}}}' > "$dir/coverage-summary.json"; exit 0 ;;
esac
mkdir -p "$dir"
printf '{"total":{"lines":{"total":100,"covered":50,"skipped":0,"pct":%s},"statements":{"total":100,"covered":50,"skipped":0,"pct":%s}}}\n' "${FAKE_PCT:-70}" "${FAKE_PCT:-70}" > "$dir/coverage-summary.json"
STUB
cat > "$STUBS/python" << 'STUB'
#!/usr/bin/env bash
echo "python $*" >> "${FAKE_LOG:-/dev/null}"
out=""
for a in "$@"; do case "$a" in --cov-report=json:*) out=${a#--cov-report=json:} ;; esac; done
case "${FAKE_MODE:-ok}" in
  fail) echo "1 failed"; exit 1 ;;
  none) exit 0 ;;
  garbage) echo '{"totals": {"percent_covered": "Unknown"}}' > "$out"; exit 0 ;;
esac
printf '{"meta": {"version": "7"}, "files": {}, "totals": {"covered_lines": 5, "num_statements": 9, "percent_covered": %s, "missing_lines": 4}}\n' "${FAKE_PCT:-70}" > "$out"
STUB
chmod +x "$STUBS/pnpm" "$STUBS/python"

n=0
D=""
fx() { # fx <ts|py> [config text]: a fresh project folder in $D
  n=$((n + 1))
  D="$T/p$n"
  mkdir -p "$D/scripts"
  cp "$SCRIPT" "$D/scripts/set-coverage-floor.sh"
  : > "$T/log$n"
  if [[ "$1" == py ]]; then
    cp "$PYDIRS" "$D/scripts/py-test-dirs.sh"
    mkdir -p "$D/test"
    : > "$D/test/test_a.py"
    printf '%s' "${2:-[tool.pytest.ini_options]
addopts = \"-q\"
}" > "$D/pyproject.toml"
  else
    printf '%s' "${2:-}" > "$D/vitest.config.ts"
  fi
}
run() { # run [--check] [ENV=val ...]: runs the script in $D; sets OUT and RC
  local args=()
  if [[ "${1:-}" == --check ]]; then
    args=(--check)
    shift
  fi
  OUT=$(cd "$D" && env -i HOME="$T" TMPDIR="$T" PATH="$STUBS:$SYS" FAKE_LOG="$T/log$n" "$@" bash scripts/set-coverage-floor.sh ${args[@]+"${args[@]}"} 2>&1)
  RC=$?
}
cfg() { cat "$D/${1:-vitest.config.ts}"; }

VT_NOCOV='export default defineConfig({
  test: {
    globals: true,
  },
});
'
VT_COV='export default defineConfig({
  test: {
    coverage: {
      provider: "v8",
    },
  },
});
'
VT_THR='export default defineConfig({
  test: {
    coverage: {
      provider: "v8",
      thresholds: { lines: 70 },
    },
  },
});
'

section "vitest: an adopted project below 80 records its measured coverage"
fx ts "$VT_COV"
run --check
check 1 "$RC" "control: a config with no floor fails --check"
has "bash scripts/set-coverage-floor.sh" "$OUT" "the missing-floor message names the script"
run FAKE_PCT=62.7
check 0 "$RC" "run on a project at 62.7"
has "Coverage floor set at adoption (review): 62, measured 62.7" "$OUT" "the adoption line"
has "thresholds: { lines: 62 }" "$(cfg)" "the floor 62 is written into the config"
run --check
check 0 "$RC" "after the run --check passes"

section "vitest: placement without a coverage block, and the read-back"
fx ts "$VT_NOCOV"
run FAKE_PCT=55.9
check 0 "$RC" "no coverage block: run"
has "thresholds: { lines: 55 }" "$(cfg)" "a coverage block with the floor is added under test"
run --check
check 0 "$RC" "no coverage block: --check after"

section "vitest: a measurement above 80 is capped at the 80 rule"
fx ts "$VT_COV"
run FAKE_PCT=93.4
check 0 "$RC" "run at 93.4"
has "lines: 80 }" "$(cfg)" "capped at 80"
hasnot "lines: 93" "$(cfg)" "the measured 93 is not written"

section "vitest: idempotent, and never lowers"
fx ts "$VT_COV"
run FAKE_PCT=62.7
first=$(cfg)
run FAKE_PCT=62.7
check 0 "$RC" "second run"
check "$first" "$(cfg)" "the second run leaves the config as it was"
has "unchanged" "$OUT" "the second run says unchanged"
fx ts "$VT_THR"
run FAKE_PCT=62
check 0 "$RC" "existing 70, measured 62"
has "lines: 70" "$(cfg)" "an existing floor of 70 is not lowered to 62"
fx ts "$VT_THR"
run FAKE_PCT=76.5
has "lines: 76" "$(cfg)" "an existing 70 is raised to 76"
fx ts "${VT_THR/70/90}"
run FAKE_PCT=95
has "lines: 90" "$(cfg)" "an existing floor above 80 is kept, not cut to 80"
fx ts "${VT_THR/70/90}"
run FAKE_PCT=50
has "lines: 90" "$(cfg)" "an existing floor above 80 is kept when the measure is lower"

section "vitest: thresholds object in other forms"
fx ts 'export default { test: { coverage: { thresholds: { branches: 60, lines: 40, functions: 50 } } } }
'
run FAKE_PCT=71
check 0 "$RC" "single-line config with lines among other keys"
has "lines: 71" "$(cfg)" "only the lines value is replaced"
has "branches: 60" "$(cfg)" "other thresholds untouched"
fx ts 'export default { test: { coverage: { thresholds: {
  statements: 10,
  "lines": 33,
} } } }
'
run FAKE_PCT=71
has '"lines": 71' "$(cfg)" "quoted key on its own line"
fx ts 'export default { test: { coverage: { thresholds: { branches: 60 } } } }
'
run FAKE_PCT=71
check 2 "$RC" "thresholds object without lines refuses"
has "without a plain lines number" "$OUT" "the message says why"
hasnot "lines" "$(cfg)" "nothing written when it refuses"

section "vitest: ambiguity and unsupported layouts exit 2 and write nothing"
fx ts "$VT_COV"
cp "$D/vitest.config.ts" "$D/vite.config.ts"
before=$(cfg)
run FAKE_PCT=62
check 2 "$RC" "two candidate configs"
has "more than one vitest or vite config" "$OUT" "the message names the cause"
check "$before" "$(cfg)" "two candidates: the config is untouched"
check "" "$(cat "$T/log$n")" "two candidates: no test run was started"
fx ts "$VT_COV"
printf 'export default {}\n' > "$D/vitest.workspace.ts"
run FAKE_PCT=62
check 2 "$RC" "a workspace file"
fx ts '{ "test": { "coverage": {} } }
'
mv "$D/vitest.config.ts" "$D/vitest.config.json"
run FAKE_PCT=62
check 2 "$RC" "a JSON config"
fx ts 'export default { test: { coverage: { provider: "v8" }, coverage: { x: 1 } } }
'
run FAKE_PCT=62
check 2 "$RC" "a coverage key that is not a single block opener"
fx ts "$VT_THR"
printf 'thresholds: {}\n' >> "$D/vitest.config.ts"
run FAKE_PCT=62
check 2 "$RC" "two thresholds keys"
fx ts "$VT_COV"
rm "$D/vitest.config.ts"
run FAKE_PCT=62
check 2 "$RC" "no config at all"
run --check
check 1 "$RC" "no config at all: --check fails closed"
fx ts "$VT_COV"
rm "$D/vitest.config.ts"
printf '{ "devDependencies": { "jest": "x" } }\n' > "$D/package.json"
run FAKE_PCT=62
check 2 "$RC" "jest only"
has "jest" "$OUT" "the jest message"
run --check
check 1 "$RC" "jest only: --check fails closed"
fx ts "$VT_COV"
printf 'export default {}\n' > "$D/jest.config.js"
rm "$D/vitest.config.ts"
run FAKE_PCT=62
check 2 "$RC" "a jest config file only"

section "vitest: a failed or unreadable measurement exits 2 and writes nothing"
for mode in fail none garbage; do
  fx ts "$VT_COV"
  before=$(cfg)
  run FAKE_PCT=62 FAKE_MODE=$mode
  check 2 "$RC" "measurement mode $mode"
  check "$before" "$(cfg)" "mode $mode: the config is untouched"
done
fx ts "$VT_COV"
before=$(cfg)
run FAKE_PCT=0.4
check 2 "$RC" "coverage below 1%"
check "$before" "$(cfg)" "below 1%: the config is untouched"
fx ts "$VT_COV"
PATH_NOPNPM="$SYS"
OUT=$(cd "$D" && env -i HOME="$T" TMPDIR="$T" PATH="$PATH_NOPNPM" bash scripts/set-coverage-floor.sh 2>&1)
RC=$?
check 2 "$RC" "pnpm missing"

section "python: the floor is placed in pyproject.toml"
fx py
run --check
check 1 "$RC" "control: no fail_under fails --check"
run FAKE_PCT=66.6
check 0 "$RC" "run on a project at 66.6"
has "Coverage floor set at adoption (review): 66, measured 66.6" "$OUT" "the adoption line"
has "fail_under = 66" "$(cfg pyproject.toml)" "fail_under is appended"
has "[tool.coverage.report]" "$(cfg pyproject.toml)" "under a new section"
run --check
check 0 "$RC" "after the run --check passes"
first=$(cfg pyproject.toml)
run FAKE_PCT=66.6
check "$first" "$(cfg pyproject.toml)" "second run is idempotent"
has "pytest" "$(cat "$T/log$n")" "pytest was run through python"
has "--cov-fail-under=0" "$(cat "$T/log$n")" "the run does not trip over an existing floor"
fx py '[tool.coverage.report]
omit = ["x"]

[tool.pytest.ini_options]
addopts = "-q"
'
run FAKE_PCT=91
has "fail_under = 80" "$(cfg pyproject.toml)" "inside an existing section, capped at 80"
has "omit" "$(cfg pyproject.toml)" "the rest of the section is kept"
fx py '[tool.coverage.report]
fail_under = 50  # old
'
run FAKE_PCT=72.2
has "fail_under = 72" "$(cfg pyproject.toml)" "an existing lower floor is raised"
fx py '[tool.coverage.report]
fail_under = 75
'
run FAKE_PCT=60
has "fail_under = 75" "$(cfg pyproject.toml)" "an existing floor is not lowered"
fx py '[tool.coverage.report]
fail_under = 90
'
run FAKE_PCT=99
has "fail_under = 90" "$(cfg pyproject.toml)" "a floor above 80 is kept"

section "python: ambiguity and a failed measurement exit 2 and write nothing"
fx py '[tool.coverage.report]
omit = []
[tool.other]
fail_under = 5
'
before=$(cfg pyproject.toml)
run FAKE_PCT=60
check 2 "$RC" "fail_under outside the report section"
check "$before" "$(cfg pyproject.toml)" "untouched"
fx py
printf '[run]\nbranch = true\n' > "$D/.coveragerc"
run FAKE_PCT=60
check 2 "$RC" "a .coveragerc competes"
fx py
rm -r "$D/test"
run FAKE_PCT=60
check 2 "$RC" "no test folder"
fx py
printf 'export default {}\n' > "$D/vitest.config.ts"
run FAKE_PCT=60
check 2 "$RC" "a vitest config and a pyproject in one folder"
for mode in fail none garbage; do
  fx py
  before=$(cfg pyproject.toml)
  run FAKE_PCT=60 FAKE_MODE=$mode
  check 2 "$RC" "python measurement mode $mode"
  check "$before" "$(cfg pyproject.toml)" "python mode $mode: untouched"
done

section "bad usage"
fx ts "$VT_COV"
OUT=$(cd "$D" && bash scripts/set-coverage-floor.sh --bogus 2>&1)
RC=$?
check 2 "$RC" "an unknown flag"

section "scaffold route: the seeded configs already carry 80 and pass --check on all four stacks"
for pair in nextjs:vitest.config.ts vite-react:vite.config.ts nestjs:vitest.config.mts fastapi:pyproject.toml; do
  stack=${pair%%:*}
  file=${pair#*:}
  fx ts
  rm -f "$D/vitest.config.ts"
  cp "$REPO_ROOT/skills/scaffold/$stack/template/$file" "$D/$file"
  run --check
  check 0 "$RC" "scaffolded $stack config passes --check"
  before=$(cfg "$file")
  case "$stack" in
    fastapi)
      cp "$PYDIRS" "$D/scripts/py-test-dirs.sh"
      mkdir -p "$D/test"
      : > "$D/test/test_a.py"
      ;;
  esac
  run FAKE_PCT=95
  check 0 "$RC" "scaffolded $stack config: run at 95"
  check "$before" "$(cfg "$file")" "scaffolded $stack config is unchanged (80 stays)"
done

section "ratchet: lowering or removing the adopted floor is WEAKENED, raising passes"
ratchet_repo() { # ratchet_repo <file> <text>: a repo whose base commit holds the adopted config
  n=$((n + 1))
  D="$T/r$n"
  mkdir -p "$D/scripts" "$D/.claude"
  cp "$RATCHET" "$D/scripts/gate-ratchet.sh"
  cp "$SH/template/.claude/gates.txt" "$D/.claude/gates.txt"
  printf '%s' "$2" > "$D/$1"
  git -C "$D" init -q -b main
  git -C "$D" add -A
  git -C "$D" -c commit.gpgsign=false commit -q -m base
  git -C "$D" branch base
}
ratchet() { # ratchet: runs the ratchet against the base; sets OUT and RC
  OUT=$(cd "$D" && bash scripts/gate-ratchet.sh base 2>&1)
  RC=$?
}
edit_commit() { # edit_commit <file> <sed expression>
  sed -i.bak "$2" "$D/$1"
  rm -f "$D/$1.bak"
  git -C "$D" -c commit.gpgsign=false commit -q -a -m edit
}
for f in vitest.config.ts vite.config.ts vitest.config.mts; do
  ratchet_repo "$f" 'export default { test: { coverage: { thresholds: { lines: 62 } } } }
'
  ratchet
  check 0 "$RC" "$f: control, no change passes"
  edit_commit "$f" 's/lines: 62/lines: 50/'
  ratchet
  check 1 "$RC" "$f: a hand-lowered floor fails the ratchet"
  has "WEAKENED" "$OUT" "$f: lowered is WEAKENED"
  has "was 62, now 50" "$OUT" "$f: the message names both values"
  ratchet_repo "$f" 'export default { test: { coverage: { thresholds: { lines: 62 } } } }
'
  edit_commit "$f" 's/thresholds: { lines: 62 }/provider: "v8"/'
  ratchet
  check 1 "$RC" "$f: a removed floor fails the ratchet"
  has "WEAKENED" "$OUT" "$f: removed is WEAKENED"
  ratchet_repo "$f" 'export default { test: { coverage: { thresholds: { lines: 62 } } } }
'
  edit_commit "$f" 's/lines: 62/lines: 70/'
  ratchet
  check 0 "$RC" "$f: a raised floor passes"
done
ratchet_repo pyproject.toml '[tool.ruff]
line-length = 100

[tool.coverage.report]
fail_under = 66
'
ratchet
check 0 "$RC" "pyproject: control, no change passes"
edit_commit pyproject.toml 's/fail_under = 66/fail_under = 40/'
ratchet
check 1 "$RC" "pyproject: a hand-lowered floor fails the ratchet"
has "WEAKENED" "$OUT" "pyproject: lowered is WEAKENED"
ratchet_repo pyproject.toml '[tool.ruff]
line-length = 100

[tool.coverage.report]
fail_under = 66
'
edit_commit pyproject.toml '/fail_under/d'
ratchet
check 1 "$RC" "pyproject: a removed floor fails the ratchet"
has "WEAKENED" "$OUT" "pyproject: removed is WEAKENED"
ratchet_repo pyproject.toml '[tool.ruff]
line-length = 100

[tool.coverage.report]
fail_under = 66
'
edit_commit pyproject.toml 's/fail_under = 66/fail_under = 80/'
ratchet
check 0 "$RC" "pyproject: a raised floor passes"

section "ratchet: the floor the script writes is the floor the ratchet reads"
fx ts "$VT_COV"
run FAKE_PCT=62.7
mkdir -p "$D/.claude"
cp "$RATCHET" "$D/scripts/gate-ratchet.sh"
cp "$SH/template/.claude/gates.txt" "$D/.claude/gates.txt"
git -C "$D" init -q -b main
git -C "$D" add -A
git -C "$D" -c commit.gpgsign=false commit -q -m base
git -C "$D" branch base
edit_commit vitest.config.ts 's/lines: 62/lines: 61/'
ratchet
check 1 "$RC" "a floor written by the script, then hand-lowered, fails the ratchet"
has "was 62, now 61" "$OUT" "the ratchet read the written value"

echo "seeded-coverage-floor: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
