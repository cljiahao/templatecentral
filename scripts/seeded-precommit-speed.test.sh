#!/usr/bin/env bash
# scripts/seeded-precommit-speed.test.sh — the seeded TypeScript pre-commit hooks that scan every file (comment-hygiene, env-example) must not start a process per comment line or per source file.
# A first commit stages every file, so a per-line or per-file process turns a 10 s budget into minutes on a loaded machine. The test counts processes through PATH shims, so it does not depend on the speed of the machine.
# Each case also proves the check still works: the control passes, and a seeded fault is still reported.
# Usage: bash scripts/seeded-precommit-speed.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"
LEFTHOOK="$SHARED/template-ts/lefthook.yml"
ENVCHECK="$SHARED/template/scripts/check-env-example.sh"
PATTERNS="$SHARED/template/.claude/comment-hygiene-patterns.txt"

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

# hook_block: the run script of the comment-hygiene command in the TypeScript lefthook.yml, de-indented.
hook_block() {
  awk '
    /^    comment-hygiene:/ { cmd = 1; next }
    cmd && /^      run: [|]$/ { run = 1; next }
    run && /^ {8}/ { sub(/^ {8}/, ""); print; next }
    run && /^$/ { print; next }
    run { exit }
  ' "$LEFTHOOK"
}
hook_block > "$T/hygiene.sh"
[[ -s "$T/hygiene.sh" ]] || { echo "FAIL: cannot read the comment-hygiene run block from $LEFTHOOK"; exit 1; }

# newproject <name>: an empty repository with the seeded comment patterns; sets P.
newproject() {
  P="$T/$1"
  mkdir -p "$P/.claude" "$P/src"
  git -C "$P" init -q -b main
  cp "$PATTERNS" "$P/.claude/comment-hygiene-patterns.txt"
}

# run_hook: runs the block in $P through sh with the shims; sets OUT, RC and SPAWNS.
run_hook() {
  SPAWNLOG="$T/spawn.log"
  : > "$SPAWNLOG"
  OUT=$(cd "$P" && SPAWNLOG="$SPAWNLOG" PATH="${EXTRA:+$EXTRA:}$SHIMS:$PATH" sh "$T/hygiene.sh" 2>&1)
  RC=$?
  SPAWNS=$(spawns)
}

# --- comment-hygiene
# Control: 12 files of 60 plain comment lines each stage, nothing is reported, and the work is bounded per file.
newproject hygiene-control
for i in $(seq 1 12); do
  { for n in $(seq 1 60); do printf '// plain explanation %s\nconst v%s = %s;\n' "$n" "$n" "$n"; done; } > "$P/src/f$i.ts"
done
g add -A
run_hook
check 0 "$RC" "hygiene control exits 0"
check "" "$OUT" "hygiene control reports nothing"
atmost 25 "$SPAWNS" "hygiene control: processes for 12 files with 720 comment lines (a process per file is over 60, per comment line over 2000)"

# Probe: a marker comment, a date and an oversized block in staged files are still reported, with the old text.
newproject hygiene-probe
{
  printf '// Added a helper for the old flow\nconst a = 1;\n'
  printf '// 2024-01-01 follow-up\nconst b = 2;\n'
  printf '// one\n// two\n// three\n// four\n// five\n// six\nconst c = 3;\n'
  printf '// fine and plain\nconst d = 4;\n'
} > "$P/src/a.ts"
printf '# removed the retry\n# a\n# b\n# c\n# d\n# e\n# f\n' > "$P/src/b.py"
printf '// Moved the thing\n' > "$P/src/sp ace.mjs"
printf '// Added but never staged\n' > "$P/src/unstaged.ts"
g add src/a.ts src/b.py "src/sp ace.mjs"
run_hook
check 0 "$RC" "hygiene probe still exits 0 (warn-only)"
has "comment hygiene (commit still proceeds):" "$OUT" "hygiene probe prints the warning header"
has "  - src/a.ts: Added a helper for the old flow" "$OUT" "hygiene probe flags a marker comment"
has "  - src/a.ts: 2024-01-01 follow-up" "$OUT" "hygiene probe flags a date comment"
has "  - src/a.ts: oversized comment block (6 lines)" "$OUT" "hygiene probe flags an oversized block"
has "  - src/b.py: removed the retry" "$OUT" "hygiene probe flags a python marker"
has "  - src/b.py: oversized comment block (7 lines, end of file)" "$OUT" "hygiene probe flags a block at the end of a file"
has "  - src/sp ace.mjs: Moved the thing" "$OUT" "hygiene probe flags a file with a space in its name"
lacks "fine and plain" "$OUT" "hygiene probe leaves a plain comment alone"
lacks "unstaged.ts" "$OUT" "hygiene probe reads staged files only"

# Names that were once skipped or mis-read: an = sign (awk takes NAME=value as an assignment), a newline, a \034 byte.
newproject hygiene-names
printf '// Added one\n' > "$P/src/plain.ts"
printf '// Added two\n' > "$P/a=b.ts"
printf '// Added three\n' > "$P/FOO=bar.ts"
printf '// Added four\n' > "$P/src/$(printf 'new\nline').ts"
printf '// Added five\n' > "$P/src/$(printf 'a\034b').ts"
g add -A
run_hook
check 0 "$RC" "hygiene names exits 0"
has "  - src/plain.ts: Added one" "$OUT" "hygiene names control: a plain name is flagged"
has "  - a=b.ts: Added two" "$OUT" "hygiene names: a file named a=b.ts is read"
has "  - FOO=bar.ts: Added three" "$OUT" "hygiene names: a file named FOO=bar.ts is read"
mkdir -p "$P/dir=x"
printf '// Added six\n' > "$P/dir=x/c.ts"
g add -A
run_hook
has "  - dir=x/c.ts: Added six" "$OUT" "hygiene names: a file in a folder named dir=x is read"
has "  - src/new?line.ts: Added four" "$OUT" "hygiene names: a file name with a newline is read and shown with ?"
has "  - src/a?b.ts: Added five" "$OUT" "hygiene names: a file name with a \\034 byte is read and shown with ?"

# Many files: more than one xargs batch holds. A hit in a later batch must carry its own file name, in both scans.
bigdir() { # bigdir <root>: 12000 empty files under a long directory name (paths of about 130 bytes, three or more xargs batches).
  local d i
  d="$1/$(printf 'long-directory-name-%.0s' 1 2 3 4 5)"
  mkdir -p "$d"
  i=0
  while [[ "$i" -lt 12000 ]]; do printf "const v = 1;\n" > "$d/f$i.ts"; i=$((i + 1)); done
  BIGDIR="$d"
}
newproject hygiene-big
bigdir "$P/src"
printf '// Added mid\n' > "$BIGDIR/f6000.ts"
g add -A
run_hook
check 0 "$RC" "hygiene big exits 0"
has "  - ${BIGDIR#"$P"/}/f6000.ts: Added mid" "$OUT" "hygiene big: a hit in a later batch is reported with its own file name"
lacks "f1500.ts" "$OUT" "hygiene big: no hit is credited to a file of another batch"
awkruns=$(runs_of awk)
atmost 40 "$awkruns" "hygiene big: awk runs (a batch per few thousand files, never a run per file)"
atleast 4 "$awkruns" "hygiene big control: the fixture spans more than one xargs batch (awk runs)"

# Fail closed: a file that cannot be read, a batch that fails and a missing temp directory stop the scan with an error; the same input read cleanly reports every file.
newproject hygiene-fail
printf '// Added early\n' > "$P/src/a1.ts"
printf '// Added unreadable\n' > "$P/src/a2.ts"
printf '// Added late\n' > "$P/src/z9.ts"
g add -A
run_hook
check 0 "$RC" "hygiene fail control exits 0"
has "  - src/a1.ts: Added early" "$OUT" "hygiene fail control: first file flagged"
has "  - src/z9.ts: Added late" "$OUT" "hygiene fail control: last file flagged"
mkdir -p "$T/failshims"
printf '#!/bin/sh\nexit 3\n' > "$T/failshims/awk"
chmod +x "$T/failshims/awk"
EXTRA="$T/failshims" run_hook
check 1 "$RC" "hygiene failed batch exits 1"
has "scan incomplete" "$OUT" "hygiene failed batch says the scan is incomplete"
lacks "Added late" "$OUT" "hygiene failed batch reports no partial result"
printf '#!/bin/sh\nexit 1\n' > "$T/failshims/mktemp"
chmod +x "$T/failshims/mktemp"
EXTRA="$T/failshims" run_hook
check 1 "$RC" "hygiene mktemp failure exits 1"
has "mktemp failed" "$OUT" "hygiene mktemp failure is reported"
if [[ "$(id -u)" != 0 ]]; then
  chmod 000 "$P/src/a2.ts"
  run_hook
  chmod 644 "$P/src/a2.ts"
  check 1 "$RC" "hygiene unreadable file exits 1"
  has "scan incomplete: cannot read src/a2.ts" "$OUT" "hygiene unreadable file is named"
  lacks "Added late" "$OUT" "hygiene unreadable file reports no partial result"
fi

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
  check 1 "$RC" "env unreadable files exit 1"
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
check 1 "$RC" "env failed batch exits 1"
has "scan incomplete" "$OUT" "env failed batch says the scan is incomplete"
lacks "the code reads BATCH_VAR" "$OUT" "env failed batch gives no partial result"

echo "seeded-precommit-speed: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
