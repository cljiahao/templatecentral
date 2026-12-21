#!/usr/bin/env bash
# scripts/seeded-precommit-speed.test.sh — the seeded env-example pre-commit check must not start a process per source file.
# A first commit stages every file, so a per-line or per-file process turns a 10 s budget into minutes on a loaded machine. The test counts processes through PATH shims, so it does not depend on the speed of the machine.
# Each case also proves the check still works: the control passes, and a seeded fault is still reported.
# Usage: bash scripts/seeded-precommit-speed.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"
ENVCHECK="$SHARED/template/scripts/check-env-example.sh"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-precommit-speed.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-precommit-speed.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
}
atleast() { # atleast <limit> <got> <description>
  if [[ "$2" -ge "$1" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — got $2, need at least $1"; fi
}
atmost() { # atmost <limit> <got> <description>
  if [[ "$2" -le "$1" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — $2 processes, limit $1"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/precommit-speed.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# Shims for the text tools: each logs one line to $SPAWNLOG, then runs the real tool.
SHIMS="$T/shims"
mkdir -p "$SHIMS"
for tool in grep sed awk tr cut xargs; do
  real=$(command -v "$tool") || { echo "seeded-precommit-speed: $tool not found"; exit 2; }
  cat > "$SHIMS/$tool" << SHIM
#!/bin/sh
echo $tool >> "\$SPAWNLOG"
exec "$real" "\$@"
SHIM
  chmod +x "$SHIMS/$tool"
done
runs_of() { if [[ -f "$SPAWNLOG" ]]; then grep -c "^$1\$" "$SPAWNLOG"; else echo 0; fi; }
spawns() { if [[ -f "$SPAWNLOG" ]]; then wc -l < "$SPAWNLOG" | tr -d ' '; else echo 0; fi; }

g() { git -C "$P" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# newproject <name>: an empty repository; sets P.
newproject() {
  P="$T/$1"
  mkdir -p "$P/.claude" "$P/src"
  git -C "$P" init -q -b main
}

bigdir() { # bigdir <root>: 12000 empty files under a long directory name (paths of about 130 bytes, three or more xargs batches).
  local d i
  d="$1/$(printf 'long-directory-name-%.0s' 1 2 3 4 5)"
  mkdir -p "$d"
  i=0
  while [[ "$i" -lt 12000 ]]; do printf "const v = 1;\n" > "$d/f$i.ts"; i=$((i + 1)); done
  BIGDIR="$d"
}

# --- env-example
# Control: 25 source files that each destructure one variable, all listed in .env.example; the work is bounded.
newproject env-control
for i in $(seq 1 25); do printf 'const { VAR_%s } = process.env;\nexport const x%s = VAR_%s;\n' "$i" "$i" "$i" > "$P/src/f$i.ts"; done
for i in $(seq 1 25); do printf 'VAR_%s=\n' "$i"; done > "$P/.env.example"
SPAWNLOG="$T/spawn.log"; : > "$SPAWNLOG"
OUT=$(cd "$P" && SPAWNLOG="$SPAWNLOG" PATH="$SHIMS:$PATH" bash "$ENVCHECK" 2>&1)
RC=$?
SPAWNS=$(spawns)
check 0 "$RC" "env-example control exits 0 ($OUT)"
has "ok (25 variables)" "$OUT" "env-example control reads all 25 destructured variables"
atmost 60 "$SPAWNS" "env-example control: processes for 25 source files (a process per file is over 125)"

# Probe: a variable read in a multi-line destructure and in a file with a space in its name is still reported as unlisted.
printf 'const {\n  MULTI_LINE_VAR,\n  OTHER_VAR: renamed,\n} = process.env;\n' > "$P/src/multi.ts"
printf 'const { SPACED_VAR } = process.env;\n' > "$P/src/sp ace.ts"
OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
RC=$?
check 1 "$RC" "env-example probe exits 1"
has "the code reads MULTI_LINE_VAR but .env.example does not list it" "$OUT" "env-example probe finds a multi-line destructure"
has "the code reads OTHER_VAR but .env.example does not list it" "$OUT" "env-example probe finds a renamed destructure"
has "the code reads SPACED_VAR but .env.example does not list it" "$OUT" "env-example probe finds a variable in a file with a space in its name"

# Generated output is skipped, a project module named coverage is not: a coverage directory with no report marker is scanned, one with a report is skipped.
newproject env-coverage
: > "$P/.env.example"
mkdir -p "$P/src/coverage"
printf 'export const c = process.env.COVERAGE_MODULE_VAR;\n' > "$P/src/coverage/x.ts"
OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
RC=$?
check 1 "$RC" "env coverage module without a report marker exits 1"
has "the code reads COVERAGE_MODULE_VAR but .env.example does not list it" "$OUT" "env: a project module named coverage is still scanned"
: > "$P/src/coverage/lcov.info"
OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
RC=$?
check 0 "$RC" "env coverage directory holding a report is skipped ($OUT)"

# Fail closed: an unreadable source file ahead of readable ones stops the check; the same files readable are all reported. A file name with a newline is still read.
newproject env-fail
for i in 1 2 3 4 5 6; do printf 'const { A_%s } = process.env;\nexport const a%s = A_%s;\n' "$i" "$i" "$i" > "$P/src/a$i.ts"; done
for i in 1 2 3 4 5 6; do printf 'const { V_%s } = process.env;\nexport const v%s = V_%s;\n' "$i" "$i" "$i" > "$P/src/b$i.ts"; done
: > "$P/.env.example"
OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
RC=$?
check 1 "$RC" "env fail control exits 1 for unlisted variables"
has "the code reads V_6 but .env.example does not list it" "$OUT" "env fail control: every variable is reported"
if [[ "$(id -u)" != 0 ]]; then
  chmod 000 "$P/src/a1.ts" "$P/src/a2.ts" "$P/src/a3.ts" "$P/src/a4.ts" "$P/src/a5.ts" "$P/src/a6.ts"
  OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
  RC=$?
  chmod 644 "$P"/src/a?.ts
  check 2 "$RC" "env unreadable files exit 2 (setup error)"
  has "scan incomplete" "$OUT" "env unreadable files stop the check with an error"
  lacks "the code reads V_6" "$OUT" "env unreadable files give no partial result"
fi
printf 'const { NL_VAR } = process.env;\n' > "$P/src/$(printf 'x\ny').ts"
OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
has "the code reads NL_VAR but .env.example does not list it" "$OUT" "env: a file name with a newline is read"
lacks "scan incomplete" "$OUT" "env: a file name with a newline is not an error"

newproject env-big
bigdir "$P/src"
printf 'const { LATE_VAR } = process.env;\n' > "$BIGDIR/f6000.ts"
: > "$P/.env.example"
SPAWNLOG="$T/spawn.log"; : > "$SPAWNLOG"
OUT=$(cd "$P" && SPAWNLOG="$SPAWNLOG" PATH="$SHIMS:$PATH" bash "$ENVCHECK" 2>&1)
RC=$?
check 1 "$RC" "env big exits 1 for the unlisted variable"
has "the code reads LATE_VAR but .env.example does not list it" "$OUT" "env big: a variable in a later batch is reported"
awkruns=$(runs_of awk)
atleast 3 "$awkruns" "env big control: the fixture spans more than one xargs batch (awk runs)"

# Fail closed: a failed awk batch stops the env check; the same files read cleanly report their variables.
newproject env-batch
mkdir -p "$P/src/dir=x"
printf 'const { BATCH_VAR } = process.env;\n' > "$P/src/dir=x/c.ts"
: > "$P/.env.example"
OUT=$(cd "$P" && bash "$ENVCHECK" 2>&1)
RC=$?
check 1 "$RC" "env batch control exits 1 for the unlisted variable"
has "the code reads BATCH_VAR but .env.example does not list it" "$OUT" "env batch control: a variable in a folder named dir=x is read"
mkdir -p "$T/awkfail"
printf '#!/bin/sh\nexit 3\n' > "$T/awkfail/awk"
chmod +x "$T/awkfail/awk"
OUT=$(cd "$P" && PATH="$T/awkfail:$PATH" bash "$ENVCHECK" 2>&1)
RC=$?
check 2 "$RC" "env failed batch exits 2 (setup error)"
has "scan incomplete" "$OUT" "env failed batch says the scan is incomplete"
lacks "the code reads BATCH_VAR" "$OUT" "env failed batch gives no partial result"

echo "seeded-precommit-speed: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
