#!/usr/bin/env bash
# scripts/seeded-dead-code.test.sh — the seeded check-dead-code gate: each kind of dead code blocks a change and a clean control passes.
# Stub knip and vulture print a chosen report, so neither tool is installed here. When vulture is on the PATH, one run uses the real tool with the seeded [tool.vulture] config.
# The real knip and vulture run on real scaffolds in the release proof. Every run clears CI, GITHUB_ACTIONS and TF_BUILD.
# Usage: bash scripts/seeded-dead-code.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GATE="${GATE:-$REPO_ROOT/skills/scaffold/shared/template/scripts/check-dead-code.sh}"
PYPROJECT="$REPO_ROOT/skills/scaffold/fastapi/template/pyproject.toml"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-dead-code.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-dead-code.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
hasnt() { # hasnt <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] is in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-dead-code.XXXXXX") || exit 2
trap 'chmod -R u+rwx "$T" 2> /dev/null; rm -rf "$T"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

mkdir -p "$T/bin"
# The vulture stub prints the file in VULT_OUT and exits with VULT_RC (default 0).
cat > "$T/bin/vulture" << 'STUB'
#!/usr/bin/env bash
[ -n "${VULT_OUT:-}" ] && cat "$VULT_OUT"
exit "${VULT_RC:-0}"
STUB
chmod 755 "$T/bin/vulture"

# run <dir> [VAR=value ...]: sets OUT and EC from the gate run with the stub tools on the PATH.
run() {
  local d=$1
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" "$@" bash "$GATE" 2>&1)
  EC=$?
}

# run_real: as run, with the real vulture ahead of the stub.
run_real() {
  OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/realbin:$PATH" bash "$GATE" 2>&1)
  EC=$?
}

# new_ts <name> [subdir]: a git repository holding a Next.js app with a knip.jsonc and a stub knip; sets D and A.
# The stub knip prints the file in KNIP_REPORT, or an empty report.
new_ts() {
  D="$T/$1"
  A="$D/${2:-.}"
  mkdir -p "$A/node_modules/.bin"
  git -C "$D" init -q -b main
  printf '{"name":"web","dependencies":{"next":"16.0.0"}}\n' > "$A/package.json"
  printf '{ "entry": ["scripts/*.mjs"] }\n' > "$A/knip.jsonc"
  # shellcheck disable=SC2016 # the shim body is a script written out verbatim, so its variables stay unexpanded here
  printf '#!/usr/bin/env bash\nif [ -n "${KNIP_REPORT:-}" ]; then cat "$KNIP_REPORT"; else echo "{\\"issues\\":[]}"; fi\nexit "${KNIP_RC:-0}"\n' > "$A/node_modules/.bin/knip"
  chmod 755 "$A/node_modules/.bin/knip"
}

# new_py <name> [subdir]: a git repository holding a fastapi app with the seeded pyproject.toml; sets D and A.
new_py() {
  D="$T/$1"
  A="$D/${2:-.}"
  mkdir -p "$A"
  git -C "$D" init -q -b main
  printf 'fastapi==0.115.0\n' > "$A/requirements.txt"
  cp "$PYPROJECT" "$A/pyproject.toml"
}

new_ts control
run "$D"
check 0 "$EC" "control: a Next.js app with no dead code passes ($OUT)"
has "ok (1 app(s), no dead code)" "$OUT" "control prints the ok line"

new_ts unusedexport
cat > "$T/export.json" << 'JSON'
{"issues":[{"file":"src/lib/util.ts","files":[],"exports":[{"name":"helper","line":7}],"types":[],"dependencies":[],"devDependencies":[]}]}
JSON
run "$D" KNIP_REPORT="$T/export.json" KNIP_RC=1
check 1 "$EC" "a planted unused export fails ($OUT)"
has "src/lib/util.ts:7: unused export helper" "$OUT" "the export is named with file and line"
has "Fix (TypeScript): delete the unused file, export" "$OUT" "a TypeScript finding is followed by the fix"
has "entry in knip.jsonc" "$OUT" "the fix names the allowed leftover for a false positive"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'Fix (TypeScript)')" "the TypeScript fix prints once, not per finding"
hasnt "Fix (Python)" "$OUT" "a TypeScript finding prints no Python fix"

new_ts unusedfile
cat > "$T/file.json" << 'JSON'
{"issues":[{"file":"src/lib/orphan.ts","files":[{"name":"src/lib/orphan.ts"}],"exports":[],"types":[],"dependencies":[],"devDependencies":[]}]}
JSON
run "$D" KNIP_REPORT="$T/file.json" KNIP_RC=1
check 1 "$EC" "a planted unused file fails ($OUT)"
has "src/lib/orphan.ts:1: unused file" "$OUT" "the file is named"

new_ts unuseddep
cat > "$T/dep.json" << 'JSON'
{"issues":[{"file":"package.json","files":[],"exports":[],"types":[],"dependencies":[{"name":"left-pad","line":9}],"devDependencies":[{"name":"jscpd","line":14}]}]}
JSON
run "$D" KNIP_REPORT="$T/dep.json" KNIP_RC=1
check 1 "$EC" "a planted unused dependency fails ($OUT)"
has "package.json:9: unused dependency left-pad" "$OUT" "the dependency is named"
has "package.json:14: unused devDependency jscpd" "$OUT" "the devDependency is named"

new_ts crashed
run "$D" KNIP_RC=2
check 1 "$EC" "a knip crash fails closed ($OUT)"
has "knip exited 2" "$OUT" "the exit code is shown"

new_ts badreport
printf 'not json\n' > "$T/bad.json"
run "$D" KNIP_REPORT="$T/bad.json"
check 1 "$EC" "an unreadable knip report fails closed ($OUT)"
has "cannot be read" "$OUT" "the unreadable report is named"

new_ts noconfig
rm "$A/knip.jsonc"
run "$D"
check 1 "$EC" "a TypeScript app with no knip config fails ($OUT)"
has "no knip.json or knip.jsonc" "$OUT" "the missing rule is named"

new_ts notool
rm "$A/node_modules/.bin/knip"
run "$D"
check 1 "$EC" "a missing knip fails, never skips ($OUT)"
has "knip is not installed" "$OUT" "the missing tool is named"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'knip is not installed')" "the missing tool prints one line"
hasnt "nothing checked" "$OUT" "a missing tool never says nothing checked"

new_ts sub backend
run "$D" KNIP_REPORT="$T/export.json" KNIP_RC=1
check 1 "$EC" "an app in backend/ with a planted export fails ($OUT)"
has "backend/src/lib/util.ts:7: unused export helper" "$OUT" "the finding names the file from the repository root"

new_py pycontrol
run "$D"
check 0 "$EC" "control: a fastapi app with no dead code passes ($OUT)"
has "ok (1 app(s), no dead code)" "$OUT" "the fastapi control prints the ok line"

new_py pyunused
printf 'src/api/svc.py:12: unused function '"'"'orphan'"'"' (60%% confidence)\n' > "$T/vult.txt"
run "$D" VULT_OUT="$T/vult.txt" VULT_RC=3
check 1 "$EC" "a planted unused Python function fails ($OUT)"
has "src/api/svc.py:12: unused function 'orphan'" "$OUT" "the function is named with file and line"
has "Fix (Python): delete the unused function" "$OUT" "a Python finding is followed by the fix"
has "ignore_names, ignore_decorators or exclude" "$OUT" "the fix names the vulture allow-list"
hasnt "Fix (TypeScript)" "$OUT" "a Python finding prints no TypeScript fix"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'Fix (Python)')" "the Python fix prints once"

# Findings in two apps of one stack: the fix line still prints once, not once per app or finding.
new_py pytwo api1
mkdir -p "$D/api2"
printf 'fastapi==0.115.0\n' > "$D/api2/requirements.txt"
cp "$PYPROJECT" "$D/api2/pyproject.toml"
printf 'src/api/a.py:1: unused function '"'"'a'"'"' (60%% confidence)\nsrc/api/b.py:2: unused function '"'"'b'"'"' (60%% confidence)\n' > "$T/vult2.txt"
run "$D" VULT_OUT="$T/vult2.txt" VULT_RC=3
check 1 "$EC" "findings in two fastapi apps fail ($OUT)"
has "api1/src/api/a.py:1" "$OUT" "the first app's finding is named"
has "api2/src/api/b.py:2" "$OUT" "the second app's finding is named"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'Fix (Python)')" "two apps, four findings: the Python fix prints once"

new_py pycrash
run "$D" VULT_RC=2
check 1 "$EC" "a vulture crash fails closed ($OUT)"
has "vulture exited 2" "$OUT" "the exit code is shown"

new_py pybare
run "$D" VULT_RC=3
check 1 "$EC" "exit 3 with no finding line fails closed ($OUT)"

new_py pynoconfig
printf '[project]\nname = "x"\ndependencies = ["fastapi"]\n' > "$A/pyproject.toml"
run "$D"
check 1 "$EC" "a fastapi app with no [tool.vulture] fails ($OUT)"
has "no [tool.vulture]" "$OUT" "the missing rule is named"

new_py pynotool
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="/usr/bin:/bin" bash "$GATE" 2>&1)
EC=$?
check 1 "$EC" "a missing vulture fails, never skips ($OUT)"
has "vulture is not installed" "$OUT" "the missing tool is named"

new_py pyvenv
mkdir -p "$A/.venv/bin"
printf '#!/usr/bin/env bash\necho "src/x.py:1: unused function '"'"'f'"'"' (60%% confidence)"\nexit 3\n' > "$A/.venv/bin/vulture"
chmod 755 "$A/.venv/bin/vulture"
run "$D"
check 1 "$EC" "the app's own .venv tool wins over the PATH ($OUT)"

# Both stacks in one repository: the clean TS app and the dead fastapi app both count, the dead one fails.
new_ts both web
mkdir -p "$D/api"
printf 'fastapi==0.115.0\n' > "$D/api/requirements.txt"
cp "$PYPROJECT" "$D/api/pyproject.toml"
run "$D" VULT_OUT="$T/vult.txt" VULT_RC=3
check 1 "$EC" "a repository with a TypeScript and a fastapi app fails on the dead one ($OUT)"
has "api/src/api/svc.py:12" "$OUT" "the fastapi finding names its folder"

new_py none
rm "$A/requirements.txt" "$A/pyproject.toml"
printf 'plain\n' > "$A/plain-note.txt"
run "$D"
check 0 "$EC" "a repository with no TypeScript or fastapi app has nothing to check ($OUT)"
has "nothing checked" "$OUT" "the nothing-checked line is distinct"

new_ts newline
touch "$D/a"$'\n'"b"
run "$D"
check 2 "$EC" "a file name with a line break stops the gate ($OUT)"

OUT=$(cd "$T" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD PATH="$T/bin:$PATH" bash "$GATE" 2>&1)
EC=$?
check 2 "$EC" "outside a git repository the gate cannot run ($OUT)"

# The seeded configs keep the legitimate entry points out of the findings.
KNIP_CFGS=0
for s in nextjs vite-react nestjs; do
  cfg="$REPO_ROOT/skills/scaffold/$s/template/knip.jsonc"
  [[ -f "$cfg" ]] || { FAIL=$((FAIL + 1)); echo "FAIL: $s ships no knip.jsonc"; continue; }
  KNIP_CFGS=$((KNIP_CFGS + 1))
  has '"scripts/*.mjs"' "$(cat "$cfg")" "$s: the harness scripts are entry points"
  has '".claude/hooks/*.cjs"' "$(cat "$cfg")" "$s: the hook is an entry point"
  has '"ignore": [".claude/.harness-base/**"]' "$(cat "$cfg")" "$s: the mirrored harness copy is not reported as unused files (real scaffold: knip flagged it on the first push)"
  [[ "$s" == nestjs ]] || has '"src/components/ui/**": ["files", "exports", "types"]' "$(cat "$cfg")" "$s: the shadcn primitives are not reported as unused"
done
check 3 "$KNIP_CFGS" "all three TypeScript stacks ship a knip.jsonc"
has '"@router.*"' "$(cat "$PYPROJECT")" "the vulture config skips route decorators"

# Build outputs: a build that emits .js beside the .ts sources must not change the result.
# The stub knip mimics real knip, which resolves './lib/logger' to logger.js before logger.ts: with logger.js present it reports logger.ts as an unused file. It also reports every src/lib/orphan.ts it can see.
new_ts buildout
cat > "$A/node_modules/.bin/knip" << 'STUB'
#!/usr/bin/env bash
f=''
[ -f src/lib/logger.js ] && f='{"name":"src/lib/logger.ts"}'
o=''
[ -f src/lib/orphan.ts ] && o='{"name":"src/lib/orphan.ts"}'
printf '{"issues":['
[ -n "$f" ] && printf '{"file":"src/lib/logger.ts","files":[%s],"exports":[],"types":[],"dependencies":[],"devDependencies":[]}' "$f"
[ -n "$f" ] && [ -n "$o" ] && printf ','
[ -n "$o" ] && printf '{"file":"src/lib/orphan.ts","files":[%s],"exports":[],"types":[],"dependencies":[],"devDependencies":[]}' "$o"
printf ']}\n'
[ -n "$f$o" ] && exit 1
exit 0
STUB
mkdir -p "$A/src/lib"
printf 'export const logger = {};\n' > "$A/src/lib/logger.ts"
printf 'import "./lib/logger";\n' > "$A/src/server.ts"
printf 'node_modules\nsrc/**/*.js\n' > "$D/.gitignore"
git -C "$D" add -A
run "$D"
check 0 "$EC" "build output: clean before the build ($OUT)"
printf 'exports.logger = {};\n' > "$A/src/lib/logger.js"
printf 'require("./lib/logger");\n' > "$A/src/server.js"
run "$D"
check 0 "$EC" "build output: .js emitted beside .ts leaves the result unchanged ($OUT)"
check 1 "$([ -f "$A/src/lib/logger.js" ] && [ -f "$A/src/server.js" ] && [ ! -e "$A/src/lib/logger.js.tc-hidden" ] && echo 1)" "build output: the emitted files are back in place and no .tc-hidden is left"
# A run killed with SIGKILL leaves <name>.js.tc-hidden behind: the next run puts it back when the original is absent, and never overwrites a file that exists again.
mv "$A/src/lib/logger.js" "$A/src/lib/logger.js.tc-hidden"
run "$D"
check 0 "$EC" "stale hidden: a leftover .tc-hidden is handled and the run passes ($OUT)"
check 1 "$([ -f "$A/src/lib/logger.js" ] && [ ! -e "$A/src/lib/logger.js.tc-hidden" ] && echo 1)" "stale hidden: the original is restored at the start of the next run"
printf 'exports.logger = 2;\n' > "$A/src/lib/logger.js.tc-hidden"
run "$D"
check 1 "$([ "$(cat "$A/src/lib/logger.js")" = 'exports.logger = {};' ] && [ -f "$A/src/lib/logger.js.tc-hidden" ] && echo 1)" "stale hidden: a leftover is not restored over an existing original"
run "$D"
has "logger.js.tc-hidden" "$OUT" "stale hidden: both files existing prints a NOTE naming the stale one"
has "delete the stale" "$OUT" "stale hidden: the NOTE says what to delete"
rm -f "$A/src/lib/logger.js.tc-hidden"
printf 'export const unused = 1;\n' > "$A/src/lib/orphan.ts"
git -C "$D" add src/lib/orphan.ts
run "$D"
check 1 "$EC" "build output: a planted unused tracked .ts is still reported ($OUT)"
has "src/lib/orphan.ts:1: unused file" "$OUT" "build output: the unused file is named"
hasnt "src/lib/logger.ts" "$OUT" "build output: the used .ts is not reported"
# A tracked .js with a .ts beside it is source, not build output: it stays.
git -C "$D" add -f src/lib/logger.js
run "$D"
check 1 "$EC" "build output: a tracked .js beside a .ts is not hidden ($OUT)"
has "src/lib/logger.ts:1: unused file" "$OUT" "build output: the tracked .js still shadows the .ts"
# A .js with no .ts beside it is not hidden.
printf 'x\n' > "$A/src/lib/gen.js"
run "$D"
check 1 "$([ -f "$A/src/lib/gen.js" ] && echo 1)" "build output: a .js with no .ts beside it is untouched"

# Real vulture, seeded config: a route handler stays clean, an unused function is caught.
REAL_VULTURE=$(command -v vulture 2> /dev/null || true)
if [[ -n "$REAL_VULTURE" ]]; then
  mkdir -p "$T/realbin"
  ln -s "$REAL_VULTURE" "$T/realbin/vulture"
  new_py realvult
  mkdir -p "$A/src/api" "$A/test"
  cat > "$A/src/api/routes.py" << 'PY'
from fastapi import APIRouter

router = APIRouter()


@router.get("/ping")
def ping() -> dict[str, str]:
    return {"ok": "yes"}
PY
  run_real
  check 0 "$EC" "real vulture: a route handler is not flagged ($OUT)"
  printf '\n\ndef never_called() -> int:\n    return 1\n' >> "$A/src/api/routes.py"
  run_real
  check 1 "$EC" "real vulture: an unused function is caught ($OUT)"
  has "never_called" "$OUT" "real vulture names the function"
else
  echo "note: vulture not on the PATH, the real-tool run is skipped (stub runs above still cover the gate)"
fi

# lib.sh missing, or present without count_in, exits 2 with the cause and fix (the gate never runs without it).
mkdir -p "$T/nolib/scripts"
cp "$GATE" "$T/nolib/scripts/check-dead-code.sh"
OUT=$(bash "$T/nolib/scripts/check-dead-code.sh" 2>&1)
check 2 "$?" "lib.sh missing exits 2 ($OUT)"
has "scripts/lib.sh is missing or unreadable" "$OUT" "lib.sh missing: names the cause"
has "restore it with templatecentral:migrate" "$OUT" "lib.sh missing: names the fix"
printf '# shellcheck shell=bash\n' > "$T/nolib/scripts/lib.sh"
OUT=$(bash "$T/nolib/scripts/check-dead-code.sh" 2>&1)
check 2 "$?" "lib.sh without count_in exits 2 ($OUT)"
has "scripts/lib.sh is empty or incomplete" "$OUT" "lib.sh without count_in: names the cause"

echo "seeded-dead-code: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
