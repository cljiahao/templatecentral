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
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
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
echo x >> "\$SPAWNLOG"
exec "$real" "\$@"
SHIM
  chmod +x "$SHIMS/$tool"
done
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
  OUT=$(cd "$P" && SPAWNLOG="$SPAWNLOG" PATH="$SHIMS:$PATH" sh "$T/hygiene.sh" 2>&1)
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

echo "seeded-precommit-speed: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
