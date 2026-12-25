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
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-coverage-floor.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-coverage-floor.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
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
for tool in git bash sh sed awk grep head tail tr wc cat rm mkdir date dirname basename mktemp ls touch env expr sort uniq cut cp mv find node; do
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
for a in "$@"; do case "$a" in --coverage.reportsDirectory=*) dir=${a#--coverage.reportsDirectory=} ;; --coverageDirectory=*) dir=${a#--coverageDirectory=} ;; esac; done
case "${FAKE_MODE:-ok}" in
  fail) echo "1 test failed"; exit 1 ;;
  none) exit 0 ;;
  garbage) mkdir -p "$dir"; echo '{"total":{"lines":{"pct":"Unknown"}}}' > "$dir/coverage-summary.json"; exit 0 ;;
  nopct) mkdir -p "$dir"; echo '{"total":{"statements":{"total":1,"covered":1,"skipped":0,"pct":100}}}' > "$dir/coverage-summary.json"; exit 0 ;;
  notjson) mkdir -p "$dir"; echo 'not json at all' > "$dir/coverage-summary.json"; exit 0 ;;
  pretty) mkdir -p "$dir"; printf '{\n  "total": {\n    "lines": {\n      "total": 100,\n      "covered": 50,\n      "skipped": 0,\n      "pct": %s\n    },\n    "statements": {\n      "total": 100,\n      "covered": 50,\n      "skipped": 0,\n      "pct": 12\n    }\n  },\n  "/src/a.ts": {\n    "lines": {\n      "total": 1,\n      "covered": 1,\n      "skipped": 0,\n      "pct": 100\n    }\n  }\n}\n' "${FAKE_PCT:-70}" > "$dir/coverage-summary.json"; exit 0 ;;
esac
mkdir -p "$dir"
printf '{"total":{"lines":{"total":100,"covered":50,"skipped":0,"pct":%s},"statements":{"total":100,"covered":50,"skipped":0,"pct":%s}}}\n' "${FAKE_PCT:-70}" "${FAKE_PCT:-70}" > "$dir/coverage-summary.json"
STUB
cat > "$STUBS/python" << 'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = -I ]; then exec python3 "$@"; fi
echo "python $*" >> "${FAKE_LOG:-/dev/null}"
echo "pythonpath ${PYTHONPATH:-}" >> "${FAKE_LOG:-/dev/null}"
# FAKE_NEEDS_APP: imports resolve only from a folder holding app/, as a project run as "cd src && pytest" does.
if [ -n "${FAKE_NEEDS_APP:-}" ]; then
  ok=0
  IFS=: read -r -a pp <<< "${PYTHONPATH:-}"
  for e in ${pp[@]+"${pp[@]}"}; do [ -d "$e/app" ] && ok=1; done
  [ -d app ] && ok=1
  if [ "$ok" = 0 ]; then echo "ModuleNotFoundError: No module named 'app'"; exit 1; fi
fi
out=""
for a in "$@"; do case "$a" in --cov-report=json:*) out=${a#--cov-report=json:} ;; esac; done
case "${FAKE_MODE:-ok}" in
  fail) echo "1 failed"; exit 1 ;;
  none) exit 0 ;;
  garbage) echo '{"totals": {"percent_covered": "Unknown"}}' > "$out"; exit 0 ;;
  nopct) echo '{"totals": {"covered_lines": 5}}' > "$out"; exit 0 ;;
  pretty) printf '{\n  "meta": {\n    "version": "7"\n  },\n  "files": {},\n  "totals": {\n    "covered_lines": 5,\n    "percent_covered": %s,\n    "missing_lines": 4\n  }\n}\n' "${FAKE_PCT:-70}" > "$out"; exit 0 ;;
esac
printf '{"meta": {"version": "7"}, "files": {}, "totals": {"covered_lines": 5, "num_statements": 9, "percent_covered": %s, "missing_lines": 4}}\n' "${FAKE_PCT:-70}" > "$out"
STUB
sed -i.bak "s|exec python3|exec $(command -v python3)|" "$STUBS/python" && rm -f "$STUBS/python.bak"
chmod +x "$STUBS/pnpm" "$STUBS/python"

n=0
D=""
fx() { # fx <ts|py> [config text]: a fresh project folder in $D
  n=$((n + 1))
  D="$T/p$n"
  mkdir -p "$D/scripts"
  cp "$SCRIPT" "$D/scripts/set-coverage-floor.sh"
  cp "$(dirname "$SCRIPT")/lib.sh" "$D/scripts/lib.sh"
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
has "no single" "$OUT" "the message says why"
hasnot "lines" "$(cfg)" "nothing written when it refuses"

fx ts 'export default {
  test: { include: ["test/**/*.test.ts"] },
}
'
before=$(cfg)
run FAKE_PCT=71
check 2 "$RC" "a one-line test block refuses"
has "put the test block, and any coverage block in it, on several lines" "$OUT" "one-line test block: the message says how to fix it"
hasnot "by hand" "$OUT" "one-line test block: no floor is typed by hand"
check "$before" "$(cfg)" "one-line test block: the config is untouched"
fx ts 'export default {
  test: {
    include: ["test/**/*.test.ts"],
  },
}
'
run FAKE_PCT=71
check 0 "$RC" "the same block on several lines is written"

section "vitest: ambiguity and unsupported layouts exit 2 and write nothing"
fx ts "$VT_COV"
cp "$D/vitest.config.ts" "$D/vite.config.ts"
before=$(cfg)
run FAKE_PCT=62
check 2 "$RC" "two candidate configs"
has "more than one vitest, vite or jest config" "$OUT" "the message names the cause"
check "$before" "$(cfg)" "two candidates: the config is untouched"
check "" "$(cat "$T/log$n")" "two candidates: no test run was started"
fx ts "$VT_COV"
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
check 2 "$RC" "a bare jest devDependency, no config"
run --check
check 1 "$RC" "a bare jest devDependency: --check fails closed"
printf '{ "jest": { "testEnvironment": "node" } }\n' > "$D/package.json"
run FAKE_PCT=62
check 2 "$RC" "a jest section in package.json"
run --check
check 1 "$RC" "a jest section in package.json: --check fails closed"
fx ts "$VT_COV"
printf 'export default {}\n' > "$D/jest.config.js"
rm "$D/vitest.config.ts"
run FAKE_PCT=62
check 2 "$RC" "a jest config file only"

section "vitest: the json-summary is read by structure, not by one byte layout"
fx ts "$VT_COV"
run FAKE_PCT=62.7
check 0 "$RC" "P1: a minified summary is read"
has "measured 62.7" "$OUT" "P1: the minified pct is read"
fx ts "$VT_COV"
run FAKE_PCT=62.7 FAKE_MODE=pretty
check 0 "$RC" "P2: a pretty-printed multi-line summary is read"
has "measured 62.7" "$OUT" "P2: the same pct from the pretty summary, not another section's"
has "thresholds: { lines: 62 }" "$(cfg)" "P2: the floor is written"

section "vitest: a failed or unreadable measurement exits 2 and writes nothing"
for mode in fail none garbage nopct notjson; do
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
has "pnpm is not installed" "$OUT" "pnpm missing: the message names pnpm"
# node missing: pnpm is present (stub), node is not on the PATH, so the refusal names node and writes nothing.
SYS_NONODE="$T/sys-nonode"
mkdir -p "$SYS_NONODE"
for tool in "$SYS"/*; do [ "$(basename "$tool")" = node ] || ln -sf "$(readlink "$tool")" "$SYS_NONODE/$(basename "$tool")"; done
before=$(cfg)
OUT=$(cd "$D" && env -i HOME="$T" TMPDIR="$T" PATH="$STUBS:$SYS_NONODE" FAKE_PCT=70 bash scripts/set-coverage-floor.sh 2>&1)
RC=$?
check 2 "$RC" "node missing"
has "node is not installed" "$OUT" "node missing: the message names node"
check "$before" "$(cfg)" "node missing: the config is untouched"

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
fx py
run FAKE_PCT=66.6 FAKE_MODE=pretty
check 0 "$RC" "a pretty-printed coverage json is read"
has "measured 66.6" "$OUT" "the pretty json pct is read"
fx py
run FAKE_PCT=66.6 FAKE_MODE=nopct
check 2 "$RC" "P3: a coverage json with no totals.percent_covered exits 2"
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

section "python: imports that resolve only from a subfolder (pythonpath in pyproject.toml)"
adopt_fx() { # adopt_fx [pyproject text]: a py fixture whose app/ lives under src/
  fx py "${1:-}"
  mkdir -p "$D/src/app" "$D/src/tests"
  : > "$D/src/app/__init__.py"
  : > "$D/src/tests/test_app.py"
}
adopt_fx '[tool.pytest.ini_options]
pythonpath = ["src"]
'
run FAKE_PCT=66.6 FAKE_NEEDS_APP=1
check 0 "$RC" "declared pythonpath src: the coverage run finds app ($OUT)"
has "fail_under = 66" "$(cfg pyproject.toml)" "declared pythonpath src: the floor is written"
has "/src" "$(grep "^pythonpath" "$T/log$n")" "declared pythonpath src: exported as an absolute folder"
adopt_fx '[tool.pytest.ini_options]
pythonpath = [
  "src",  # the app
]
'
run FAKE_PCT=66.6 FAKE_NEEDS_APP=1
check 0 "$RC" "a multi-line pythonpath array is read ($OUT)"
adopt_fx
run FAKE_PCT=66.6 FAKE_NEEDS_APP=1
check 2 "$RC" "no declaration: exit 2"
has "pythonpath = [\"src\"]" "$OUT" "no declaration: the message names the setting"
has "No module named 'app'" "$OUT" "no declaration: the import error is shown"
check "$(printf '[tool.pytest.ini_options]\naddopts = "-q"')" "$(cat "$D/pyproject.toml")" "no declaration: nothing is written"
adopt_fx '[tool.pytest.ini_options]
pythonpath = ["src"]
'
sed -i.bak 's/^py_pythonpath() {/stale_pp() {/' "$D/scripts/lib.sh"
run FAKE_PCT=66.6 FAKE_NEEDS_APP=1
check 2 "$RC" "a lib.sh without py_pythonpath: exit 2, not a run without PYTHONPATH ($OUT)"
has "py_pythonpath" "$OUT" "a lib.sh without py_pythonpath: the message names the function"
adopt_fx
run FAKE_PCT=66.6
check 0 "$RC" "scaffold layout, no pythonpath: unchanged"
has "pythonpath " "$(cat "$T/log$n")" "scaffold layout: PYTHONPATH stays empty"
check 0 "$(grep -c "pythonpath $D" "$T/log$n")" "scaffold layout: nothing is exported"
adopt_fx "[tool.pytest.ini_options]
pythonpath = {not = \"a list\"}
"
run FAKE_PCT=66.6
check 0 "$RC" "a pythonpath form it cannot read falls back to the default ($OUT)"
check 0 "$(grep -c "pythonpath $D" "$T/log$n")" "an unreadable pythonpath exports nothing"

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
printf '[tool.coverage.report]\nomit = []\n' >> "$D/pyproject.toml"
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

section "a key held twice refuses in both modes and writes nothing"
fx ts 'export default defineConfig({
  test: {
    coverage: {
      thresholds: { lines: 90, lines: 0 },
    },
  },
});
'
before=$(cfg)
run --check
check 2 "$RC" "vitest lines twice: --check refuses"
has "more than once" "$OUT" "vitest lines twice: the message says why"
run FAKE_PCT=70
check 2 "$RC" "vitest lines twice: the run refuses"
check "$before" "$(cfg)" "vitest lines twice: nothing written"
fx py "[tool.coverage.report]
fail_under = 80
fail_under = 0
"
before=$(cfg pyproject.toml)
run --check
check 2 "$RC" "pyproject fail_under twice: --check refuses"
run FAKE_PCT=70
check 2 "$RC" "pyproject fail_under twice: the run refuses"
check "$before" "$(cfg pyproject.toml)" "pyproject fail_under twice: nothing written"
fx py
printf '[report]\nfail_under = 80\nfail_under = 0\n' > "$D/.coveragerc"
run --check
check 2 "$RC" "coveragerc fail_under twice: --check refuses"
has "more than once" "$OUT" "coveragerc fail_under twice: the message says why"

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
  cp "$RATCHET" "$D/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/lib.sh" "$D/scripts/lib.sh"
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
  has "from 62 to 50" "$OUT" "$f: the message names both values"
  ratchet_repo "$f" 'export default { test: { coverage: { thresholds: { lines: 62 } } } }
'
  edit_commit "$f" 's/thresholds: { lines: 62 }/provider: "v8"/'
  ratchet
  check 1 "$RC" "$f: a removed floor fails the ratchet"
  has "UNREADABLE" "$OUT" "$f: removed is UNREADABLE"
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
has "UNREADABLE" "$OUT" "pyproject: removed is UNREADABLE"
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
cp "$RATCHET" "$D/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/lib.sh" "$D/scripts/lib.sh"
cp "$SH/template/.claude/gates.txt" "$D/.claude/gates.txt"
git -C "$D" init -q -b main
git -C "$D" add -A
git -C "$D" -c commit.gpgsign=false commit -q -m base
git -C "$D" branch base
edit_commit vitest.config.ts 's/lines: 62/lines: 61/'
ratchet
check 1 "$RC" "a floor written by the script, then hand-lowered, fails the ratchet"
has "from 62 to 61" "$OUT" "the ratchet read the written value"

section "item 1: a floor in a comment or a string is no floor (--check, run and read-back)"
VT_P1='export default defineConfig({
  test: {
    coverage: {
      // thresholds: { lines: 80 }
      provider: "v8",
    },
  },
});
'
VT_P1B='export default defineConfig({
  test: {
    coverage: {
      /* thresholds: { lines: 80 } */
      provider: "v8",
    },
  },
});
'
for pr in P1 P1B; do
  case "$pr" in
    P1) fx ts "$VT_P1" ;;
    *) fx ts "$VT_P1B" ;;
  esac
  run --check
  check 1 "$RC" "$pr: a floor only in a comment or string fails --check"
  run FAKE_PCT=62
  check 0 "$RC" "$pr: run writes a real floor"
  has "thresholds: { lines: 62 }" "$(cfg)" "$pr: the real floor is written"
  has "thresholds: { lines: 80 }" "$(cfg)" "$pr: the comment or string stays"
  run --check
  check 0 "$RC" "$pr: --check passes once the real floor exists"
done
fx ts "$VT_THR"
run --check
check 0 "$RC" "control: a real floor passes --check"

section "item 3: jest reads coverageThreshold.global.lines in --check and run"
JEST_NOFLOOR="module.exports = {
  testEnvironment: 'node',
};
"
JEST_FLOOR="module.exports = {
  coverageThreshold: { global: { lines: 70 } },
};
"
jx() { # jx <text>: a project with only a jest.config.js
  fx ts
  rm -f "$D/vitest.config.ts"
  printf '%s' "$1" > "$D/jest.config.js"
}
jx "$JEST_FLOOR"
run --check
check 0 "$RC" "jest: a config with coverageThreshold.global.lines passes --check"
run FAKE_PCT=90
check 0 "$RC" "jest: run at 90 raises the floor"
has "lines: 80" "$(cfg jest.config.js)" "jest: raised to the cap"
has "exec jest" "$(cat "$T/log$n")" "jest: the jest runner was called"
run FAKE_PCT=50
check 0 "$RC" "jest: run again lower"
has "lines: 80" "$(cfg jest.config.js)" "jest: never lowered"
jx "$JEST_NOFLOOR"
run --check
check 1 "$RC" "jest: no floor fails --check"
has "coverageThreshold.global.lines" "$OUT" "jest: the message names the exact key"
run FAKE_PCT=62
check 0 "$RC" "jest: run adds the floor"
has "coverageThreshold: { global: { lines: 62 } }" "$(cfg jest.config.js)" "jest: written as coverageThreshold.global.lines"
has "testEnvironment: 'node'" "$(cfg jest.config.js)" "jest: the rest of the config is kept"
run --check
check 0 "$RC" "jest: --check passes after"
jx "module.exports = { coverageThreshold: { global: { lines: 0 } } };
"
run --check
check 1 "$RC" "jest: a floor of 0 fails --check"
jx '{ "coverageThreshold": { "global": { "lines": 70 } } }
'
mv "$D/jest.config.js" "$D/jest.config.json"
run FAKE_PCT=62
check 2 "$RC" "jest: a JSON config is not edited"
has "never edited" "$OUT" "jest: the JSON message states the limit"
has "jest.config.json" "$OUT" "jest: the JSON message names the file"
run --check
check 0 "$RC" "jest: a JSON config with a floor is read by --check"
jx "// coverageThreshold: { global: { lines: 80 } }
module.exports = {
};
"
run --check
check 1 "$RC" "jest: a floor only in a comment fails --check"
jx "$JEST_FLOOR"
printf 'export default {}\n' > "$D/vitest.config.ts"
run FAKE_PCT=62
check 2 "$RC" "jest beside a vitest config: more than one config"

jx "// module.exports = {
module.exports = {
  testEnvironment: 'node',
};
"
run FAKE_PCT=62
check 0 "$RC" "jest: a commented-out opener is not counted"
check "// module.exports = {
module.exports = {
  coverageThreshold: { global: { lines: 62 } },
  testEnvironment: 'node',
};" "$(cfg jest.config.js)" "jest: the floor lands under the real opener"
jx "/* module.exports = {
*/
module.exports = {
  testEnvironment: 'node',
};
"
run FAKE_PCT=62
check 0 "$RC" "jest: an opener inside a block comment is not counted"
has "  coverageThreshold: { global: { lines: 62 } }," "$(cfg jest.config.js)" "jest: the floor is written"
fx ts '// test: {
export default defineConfig({
  test: {
    globals: true,
  },
});
'
run FAKE_PCT=62
check 0 "$RC" "vitest: a commented-out test opener is not counted"
check "// test: {
export default defineConfig({
  test: {
    coverage: {
      thresholds: { lines: 62 },
    },
    globals: true,
  },
});" "$(cfg)" "vitest: the block lands under the real test opener"

section "item 4: .coveragerc is read and written (--check and run)"
rx() { # rx <text>: a python project whose coverage config is .coveragerc and which has no pyproject.toml
  fx py
  rm -f "$D/pyproject.toml"
  printf '%s' "$1" > "$D/.coveragerc"
}
rx '[report]
fail_under = 55
'
run --check
check 0 "$RC" ".coveragerc with fail_under and no pyproject.toml passes --check"
rx '[run]
branch = true
'
run --check
check 1 "$RC" ".coveragerc without fail_under fails --check"
has "bash scripts/set-coverage-floor.sh" "$OUT" ".coveragerc: the message names the script"
run FAKE_PCT=60
check 0 "$RC" ".coveragerc: run writes the floor"
has "[report]" "$(cfg .coveragerc)" ".coveragerc: the section was added"
has "fail_under = 60" "$(cfg .coveragerc)" ".coveragerc: the floor is written"
has "branch = true" "$(cfg .coveragerc)" ".coveragerc: the rest is kept"
run --check
check 0 "$RC" ".coveragerc: --check passes after"
run FAKE_PCT=40
has "unchanged" "$OUT" ".coveragerc: never lowered"
rx '[report]
; fail_under = 90
omit = x
'
run --check
check 1 "$RC" ".coveragerc: a floor only in a comment fails --check"
run FAKE_PCT=70
check 0 "$RC" ".coveragerc: run writes beside the comment"
has "fail_under = 70" "$(cfg .coveragerc)" ".coveragerc: floor in the section"
fx py '[tool.coverage.report]
fail_under = 80
'
printf '[report]\nomit = x\n' > "$D/.coveragerc"
run --check
check 1 "$RC" "a .coveragerc beside a pyproject floor: the .coveragerc is the one coverage.py reads"
run FAKE_PCT=62
check 0 "$RC" "a .coveragerc beside pyproject: run writes the .coveragerc"
has "fail_under = 62" "$(cfg .coveragerc)" "written to .coveragerc"
has "fail_under = 80" "$(cfg pyproject.toml)" "pyproject.toml untouched"

section "ratchet: a jest or .coveragerc floor, once recorded, is protected"
ratchet_repo jest.config.js "module.exports = {
  coverageThreshold: { global: { lines: 62 } },
};
"
ratchet
check 0 "$RC" "jest: control, no change passes"
edit_commit jest.config.js 's/lines: 62/lines: 50/'
ratchet
check 1 "$RC" "jest: a hand-lowered floor fails the ratchet"
has "WEAKENED" "$OUT" "jest: lowered is WEAKENED"
has "from 62 to 50" "$OUT" "jest: the message names both values"
ratchet_repo jest.config.js "module.exports = {
  coverageThreshold: { global: { lines: 62 } },
};
"
edit_commit jest.config.js 's/coverageThreshold: { global: { lines: 62 } },//'
ratchet
check 1 "$RC" "jest: a removed floor fails the ratchet"
has "UNREADABLE" "$OUT" "jest: removed is UNREADABLE"
ratchet_repo jest.config.js "module.exports = {
  coverageThreshold: { global: { lines: 62 } },
};
"
git -C "$D" rm -q jest.config.js
git -C "$D" -c commit.gpgsign=false commit -q -m rm
ratchet
check 1 "$RC" "jest: a deleted config fails the ratchet"
ratchet_repo jest.config.js "module.exports = {
  coverageThreshold: { global: { lines: 62 } },
};
"
edit_commit jest.config.js 's/lines: 62/lines: 70/'
ratchet
check 0 "$RC" "jest: a raised floor passes"
ratchet_repo .coveragerc '[report]
fail_under = 66
'
ratchet
check 0 "$RC" ".coveragerc: control, no change passes"
edit_commit .coveragerc 's/fail_under = 66/fail_under = 40/'
ratchet
check 1 "$RC" ".coveragerc: a hand-lowered floor fails the ratchet"
has "WEAKENED" "$OUT" ".coveragerc: lowered is WEAKENED"
has "from 66 to 40" "$OUT" ".coveragerc: the message names both values"
ratchet_repo .coveragerc '[report]
fail_under = 66
'
edit_commit .coveragerc '/fail_under/d'
ratchet
check 1 "$RC" ".coveragerc: a removed floor fails the ratchet"
ratchet_repo .coveragerc '[report]
fail_under = 66
'
git -C "$D" rm -q .coveragerc
git -C "$D" -c commit.gpgsign=false commit -q -m rm
ratchet
check 1 "$RC" ".coveragerc: a deleted file fails the ratchet"
ratchet_repo .coveragerc '[report]
fail_under = 66
'
edit_commit .coveragerc 's/fail_under = 66/fail_under = 70/'
ratchet
check 0 "$RC" ".coveragerc: a raised floor passes"

echo "seeded-coverage-floor: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
