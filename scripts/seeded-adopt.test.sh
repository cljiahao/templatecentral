#!/usr/bin/env bash
# scripts/seeded-adopt.test.sh — tests for the adopt-path fixes: scripts/seeded-files.sh, the test budget and lint skipping seeded files, verify-harness before the first commit, TC_PART=adopt, the manifest hook list and the typecheck hooks.
# Usage: bash scripts/seeded-adopt.test.sh
# Every fix has a clean control and a revert probe: the probe puts the old behaviour back in a copy and expects the failure the fix removed.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"
TPL="$SHARED/template/scripts"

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

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-adopt.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
clean() { env -u CI -u GITHUB_ACTIONS -u TF_BUILD "$@"; }
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
git_() { git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "${@:2}"; }

# scaffold <stack> <dir>: a seeded project with its manifest, as the scaffold writes it.
scaffold() {
  local st=$1 p=$2 part
  mkdir -p "$p"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || echo "FAIL: scaffold $st part $part"; done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || echo "FAIL: scaffold $st part ci"
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || echo "FAIL: scaffold $st part manifest"
}

# ---- seeded-files.sh ----
U="$T/unit"
mkdir -p "$U/scripts" "$U/.claude" "$U/.lefthook"
printf 'seeded\n' > "$U/scripts/a.mjs"
printf 'seeded\n' > "$U/scripts/b.py"
printf 'mine\n' > "$U/scripts/user.py"
printf 'hook\n' > "$U/.lefthook/commit-msg.sh"
printf 'src\n' > "$U/app.py"
mkdir -p "$U/scripts/sub" && printf 'x\n' > "$U/scripts/sub/c.py"
ln -s a.mjs "$U/scripts/link.mjs"
{
  printf '{\n  "seeded_files": {\n'
  printf '    "scripts/a.mjs": { "origin_hash": "%s", "path": "scripts/a.mjs" },\n' "$(sha "$U/scripts/a.mjs")"
  printf '    "scripts/b.py": { "origin_hash": "%s", "path": "scripts/b.py" },\n' "$(sha "$U/scripts/b.py")"
  printf '    ".lefthook/commit-msg.sh": { "origin_hash": "%s", "path": ".lefthook/commit-msg.sh" },\n' "$(sha "$U/.lefthook/commit-msg.sh")"
  printf '    "app.py": { "origin_hash": "%s", "path": "app.py" },\n' "$(sha "$U/app.py")"
  printf '    "scripts/sub/c.py": { "origin_hash": "%s", "path": "scripts/sub/c.py" },\n' "$(sha "$U/scripts/sub/c.py")"
  printf '    "scripts/link.mjs": { "origin_hash": "%s", "path": "scripts/link.mjs" },\n' "$(sha "$U/scripts/a.mjs")"
  printf '    "../escape.py": { "origin_hash": "%s", "path": "../escape.py" }\n' "$(sha "$U/app.py")"
  printf '  }\n}\n'
} > "$U/.claude/harness.json"
printf '%s\n' scripts/a.mjs scripts/b.py scripts/link.mjs scripts/sub/c.py .lefthook/commit-msg.sh app.py > "$U/.claude/seeded-paths.txt"
SF="$TPL/seeded-files.sh"
out=$(cd "$U" && bash "$SF" list . | LC_ALL=C sort | tr '\n' ' ')
check ".lefthook/commit-msg.sh scripts/a.mjs scripts/b.py " "$out" "list names only unchanged seeded files under the seeded locations"
out=$(cd "$U" && bash "$SF" filter scripts/a.mjs scripts/user.py app.py ./scripts/b.py | tr '\n' ' ')
check "scripts/user.py app.py " "$out" "filter drops seeded files and keeps a user file, a file outside the locations and ./ spellings"
printf 'changed\n' >> "$U/scripts/a.mjs"
out=$(cd "$U" && bash "$SF" filter scripts/a.mjs | tr '\n' ' ')
check "scripts/a.mjs " "$out" "a seeded file whose bytes changed is no longer exempt"
printf 'seeded\n' > "$U/scripts/a.mjs"
out=$(cd "$U" && bash "$SF" run echo -- scripts/a.mjs scripts/user.py 2>&1)
check "scripts/user.py" "$out" "run starts the command on the files that are left"
out=$(cd "$U" && bash "$SF" run echo -- scripts/a.mjs scripts/b.py 2>&1; echo "rc=$?")
check "rc=0" "$out" "run does nothing when every file is seeded"
mkdir -p "$T/nomf"
out=$(cd "$T/nomf" && bash "$SF" filter scripts/a.mjs 2>&1)
check "scripts/a.mjs" "$out" "no manifest exempts nothing"
mkdir -p "$T/badmf/.claude" && printf 'not json\n' > "$T/badmf/.claude/harness.json"
out=$(cd "$T/badmf" && bash "$SF" filter scripts/a.mjs 2>&1; echo "rc=$?")
has "rc=2" "$out" "an unreadable manifest exits 2"
out=$(cd "$T/badmf" && bash "$SF" run echo -- scripts/a.mjs 2>&1; echo "rc=$?")
has "rc=2" "$out" "run fails closed on an unreadable manifest"

# An entry the project author adds is not exempt, even with a correct hash: only the paths in the shipped list are.
printf 'evil\n' > "$U/scripts/evil.ts"
python3 -I - "$U/.claude/harness.json" "$(sha "$U/scripts/evil.ts")" <<'PY'
import sys
p, h = sys.argv[1:3]
s = open(p).read()
s = s.replace('  "seeded_files": {\n', '  "seeded_files": {\n    "scripts/evil.ts": { "origin_hash": "%s", "path": "scripts/evil.ts" },\n' % h, 1)
open(p, "w").write(s)
PY
out=$(cd "$U" && bash "$SF" filter scripts/evil.ts scripts/b.py | tr '\n' ' ')
check "scripts/evil.ts " "$out" "an author-added entry with a correct hash is not exempt"
sed "s/^    case \"\\\$allow\" in .*\$/    :/" "$SF" > "$T/seeded-files-nolist.sh"
cmp -s "$SF" "$T/seeded-files-nolist.sh" && check 0 1 "revert probe for the list check: the mutation applied"
out=$(cd "$U" && bash "$T/seeded-files-nolist.sh" filter scripts/evil.ts scripts/b.py | tr '\n' ' ')
check "" "$out" "revert probe: without the shipped-list check the self-hashed entry is exempt"
mkdir -p "$T/nolist" && cp -R "$U/.claude" "$T/nolist/" && rm "$T/nolist/.claude/seeded-paths.txt" && cp -R "$U/scripts" "$T/nolist/"
out=$(cd "$T/nolist" && bash "$SF" filter scripts/a.mjs 2>&1)
check "scripts/a.mjs" "$out" "a manifest without the shipped list exempts nothing"
mkdir -p "$T/dup" && cp -R "$U/.claude" "$U/scripts" "$T/dup/"
python3 -I - "$T/dup/.claude/harness.json" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
line = [l for l in s.splitlines() if '"scripts/a.mjs": {' in l][0]
open(p, "w").write(s.replace(line, line + "\n" + line, 1))
PY
out=$(cd "$T/dup" && bash "$SF" filter scripts/a.mjs 2>&1; echo "rc=$?")
has "rc=2" "$out" "a duplicate manifest path exits 2"
has "twice" "$out" "a duplicate manifest path is named"
python3 -I - "$U/.claude/harness.json" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write("".join(l + "\n" for l in s.splitlines() if "evil.ts" not in l))
PY

# ---- the shipped-path list matches the templates ----
# .claude/seeded-paths.txt is the only set seeded-files.sh may exempt, so it must name every in-scope manifest path and nothing the plugin does not ship.
for st in vite-react fastapi nestjs nextjs; do
  SP="$T/sp-$st"
  scaffold "$st" "$SP"
  want=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$SP/.claude/harness.json" | grep -E '^(scripts/[^/]+|\.lefthook/.*|\.claude/.*)$' | grep -vx '.claude/seeded-paths.txt' | LC_ALL=C sort)
  have=$(cat "$SP/.claude/seeded-paths.txt")
  [[ -n "$have" ]] || check set empty "$st: seeded-paths.txt is not empty"
  check "$want" "$have" "$st: the shipped-path list names every in-scope manifest path and no other"
  check "yes" "$(grep -q '"path": ".claude/seeded-paths.txt"' "$SP/.claude/harness.json" && echo yes || echo no)" "$st: the list is itself in the manifest, so verify-harness and the ratchet hold its bytes"
  missing=""
  while IFS= read -r lp; do
    [[ -n "$lp" ]] || continue
    case "$lp" in .claude/skills/*) continue ;; esac
    found=no
    for tdir in "$SHARED"/template* "$SHARED/../$st"/template*; do
      if [[ -f "$tdir/$lp" ]]; then found=yes; break; fi
    done
    [[ "$found" == yes ]] || missing="$missing $lp"
  done <<< "$have"
  check "" "$missing" "$st: every listed path outside .claude/skills exists in the plugin templates"
done

# ---- test budget: seeded helpers are not source ----
S="$T/legacy"
scaffold fastapi "$S"
rm -rf "$S/src" "$S/test"
mkdir -p "$S/app" "$S/tests"
printf 'def f():\n    return 1\n' > "$S/app/main.py"
printf 'from app.main import f\n\n\ndef test_f():\n    assert f() == 1\n' > "$S/tests/test_main.py"
out=$(cd "$S" && clean bash scripts/test-budget.sh 2>&1)
has "source LOC 2:" "$out" "test budget counts the user's code only, not the seeded scripts"
cp -R "$S" "$T/legacy-old"
rm -f "$T/legacy-old/scripts/seeded-files.sh"
out=$(cd "$T/legacy-old" && clean bash scripts/test-budget.sh 2>&1)
lacks "source LOC 2:" "$out" "revert probe: without the seeded list the seeded scripts count as source again"
# An author-added entry with a correct hash stays source for the budget.
printf 'def g():\n    return 2\n' > "$S/scripts/evil.py"
python3 -I - "$S/.claude/harness.json" "$(sha "$S/scripts/evil.py")" <<'PY'
import sys
p, h = sys.argv[1:3]
s = open(p).read()
s = s.replace('  "seeded_files": {\n', '  "seeded_files": {\n    "scripts/evil.py": { "origin_hash": "%s", "path": "scripts/evil.py" },\n' % h, 1)
open(p, "w").write(s)
PY
out=$(cd "$S" && clean bash scripts/test-budget.sh 2>&1)
lacks "source LOC 2:" "$out" "a self-hashed author entry counts as source for the test budget"
rm -f "$S/scripts/evil.py"
python3 -I - "$S/.claude/harness.json" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write("".join(l + "\n" for l in s.splitlines() if "evil.py" not in l))
PY
printf '\n# edited\n' >> "$S/scripts/py-env.py"
out=$(cd "$S" && clean bash scripts/test-budget.sh 2>&1)
lacks "source LOC 2:" "$out" "an edited seeded script counts as source again"

# ---- manifest: a user hook is not recorded ----
M="$T/hooks"
scaffold vite-react "$M"
check "no" "$(grep -q 'my-hook.sh' "$M/.claude/harness.json" && echo yes || echo no)" "control: the manifest has no user hook before one exists"
rm -f "$M/.claude/harness.json" "$M/.claude/seeded-paths.txt"
printf '#!/usr/bin/env bash\nexit 0\n' > "$M/.claude/hooks/my-hook.sh"
TC_STACK=vite-react TC_PART=manifest bash "$SHARED/tc-copy.sh" "$M" > /dev/null 2>&1
check "no" "$(grep -q 'my-hook.sh' "$M/.claude/harness.json" && echo yes || echo no)" "a user hook in .claude/hooks is not recorded as seeded"
check "yes" "$(grep -q 'hooks/protect-files.sh' "$M/.claude/harness.json" && echo yes || echo no)" "a hook the plugin ships is still recorded"

# ---- verify-harness before the adoption commit ----
V="$T/verify"
scaffold vite-react "$V"
printf '# p\n' > "$V/notes.txt"
git -C "$V" init -q -b main
out=$(cd "$V" && clean bash .claude/verify-harness.sh 2>&1; echo "rc=$?")
has "rc=0" "$out" "verify-harness passes on an uncommitted seeded project"
git_ "$V" commit -q --allow-empty -m "chore: root"
out=$(cd "$V" && clean bash .claude/verify-harness.sh 2>&1; echo "rc=$?")
has "rc=0" "$out" "verify-harness passes with a HEAD that holds no seeded file"
git_ "$V" add -A && git_ "$V" commit -q -m "chore: adopt"
out=$(cd "$V" && clean bash .claude/verify-harness.sh 2>&1; echo "rc=$?")
has "rc=0" "$out" "control: verify-harness passes on a committed project"
printf '\n# tampered\n' >> "$V/.claude/hooks/protect-files.sh"
out=$(cd "$V" && clean bash .claude/verify-harness.sh 2>&1; echo "rc=$?")
has "MODIFIED: .claude/hooks/protect-files.sh" "$out" "a tampered uncommitted hook is still caught through the snapshot"
git_ "$V" checkout -q -- .claude/hooks/protect-files.sh
check "" "$(git -C "$V" status --porcelain)" "verify-harness leaves the index and tree as they were"
rm -f "$V/.claude/hooks/protect-files.sh"
out=$(cd "$V" && clean bash .claude/verify-harness.sh 2>&1; echo "rc=$?")
has "MISSING:  .claude/hooks/protect-files.sh" "$out" "a seeded hook deleted from the working tree is still reported missing"
git_ "$V" checkout -q -- .claude/hooks/protect-files.sh
V2="$T/verify-old"
scaffold vite-react "$V2"
git -C "$V2" init -q -b main
git_ "$V2" commit -q --allow-empty -m "chore: root"
sed -i.bak "s/--list-guarded \"\\\$snap_ref\"/--list-guarded HEAD/" "$V2/.claude/verify-harness.sh"
out=$(cd "$V2" && clean bash .claude/verify-harness.sh 2>&1; echo "rc=$?")
lacks "rc=0" "$out" "revert probe: reading the list from HEAD fails before the adoption commit"

# ---- TC_PART=adopt ----
A="$T/adopt-ts"
mkdir -p "$A"
printf 'node_modules\n*.tsbuildinfo\nkeep-me' > "$A/.gitignore"
TC_STACK=vite-react TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A" > /dev/null 2>&1
gi=$(cat "$A/.gitignore")
has "keep-me" "$gi" "adopt keeps the project's own lines"
for pat in .claude/skill-usage.log .claude/review/ diff-cover.txt sbom.json /coverage .agents; do
  check "1" "$(grep -cxF -- "$pat" "$A/.gitignore")" "adopt adds $pat once"
done
check "1" "$(grep -cxF -- '*.tsbuildinfo' "$A/.gitignore")" "adopt does not repeat a line the project has"
before=$(cat "$A/.gitignore")
TC_STACK=vite-react TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A" > /dev/null 2>&1
check "$before" "$(cat "$A/.gitignore")" "a second adopt changes nothing"
# A CRLF .gitignore: lines it already has are not added again, and the file keeps CRLF.
AC="$T/adopt-crlf"
mkdir -p "$AC"
printf 'node_modules\r\n*.tsbuildinfo\r\n.agents\r\n' > "$AC/.gitignore"
TC_STACK=vite-react TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AC" > /dev/null 2>&1
check "1" "$(tr -d '\r' < "$AC/.gitignore" | grep -cxF -- .agents)" "adopt does not repeat a line a CRLF .gitignore has"
check "1" "$(tr -d '\r' < "$AC/.gitignore" | grep -cxF -- sbom.json)" "adopt adds a missing line to a CRLF .gitignore"
check "0" "$(tr -d '\r' < "$AC/.gitignore" | grep -c . > /dev/null; awk '!/\r$/' "$AC/.gitignore" | wc -l | tr -d ' ')" "every line of the CRLF .gitignore still ends in CRLF"
before=$(cat "$AC/.gitignore")
TC_STACK=vite-react TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AC" > /dev/null 2>&1
check "$before" "$(cat "$AC/.gitignore")" "a second adopt leaves a CRLF .gitignore unchanged"
A2="$T/adopt-py"
mkdir -p "$A2"
printf 'fastapi\npytest>=8\n' > "$A2/requirements-dev.txt"
TC_STACK=fastapi TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A2" > /dev/null 2>&1
rd=$(cat "$A2/requirements-dev.txt")
has "pyright>=" "$rd" "adopt adds pyright to requirements-dev.txt"
has "pytest-cov>=" "$rd" "adopt adds pytest-cov"
has "lefthook>=" "$rd" "adopt adds lefthook"
check "1" "$(grep -c '^pytest>=8$' "$A2/requirements-dev.txt")" "adopt keeps the project's pytest line"
for pat in .coverage coverage.xml htmlcov/; do check "1" "$(grep -cxF -- "$pat" "$A2/.gitignore")" "adopt adds $pat for fastapi"; done
before=$(cat "$A2/requirements-dev.txt")
TC_STACK=fastapi TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A2" > /dev/null 2>&1
check "$before" "$(cat "$A2/requirements-dev.txt")" "a second adopt leaves requirements-dev.txt as it was"

# ---- pre-commit type check fails closed ----
# The post-edit hook only gives feedback; the lefthook typecheck command is the gate, so it must exit non-zero when tsc or pyright cannot run.
for st in ts py; do
  tcmd=$(awk '/^    typecheck:/ { f = 1; next } f && /^ +run: / { sub(/^ +run: /, ""); print; exit }' "$SHARED/template-$st/lefthook.yml")
  tcmd=${tcmd#\'}; tcmd=${tcmd%\'}
  [[ -n "$tcmd" ]] || { check set empty "the $st lefthook typecheck command was found"; continue; }
  mkdir -p "$T/tc-$st/emptybin"
  out=$(cd "$T/tc-$st" && env PATH="$T/tc-$st/emptybin:/usr/bin:/bin" bash -c "$tcmd" > /dev/null 2>&1; echo "rc=$?")
  check "no" "$([[ "$out" == "rc=0" ]] && echo yes || echo no)" "the $st pre-commit type check fails when the checker cannot run"
  out=$(cd "$T/tc-$st" && env PATH="$T/tc-$st/emptybin:/usr/bin:/bin" bash -c "$tcmd || true" > /dev/null 2>&1; echo "rc=$?")
  check "rc=0" "$out" "revert probe: a swallowed failure ($st) would pass, so the check above can tell"
done

# ---- typecheck hooks report what they cannot run ----
HK="$T/hookproj"
mkdir -p "$HK/src" "$HK/bin"
printf 'x = 1\n' > "$HK/src/a.py"
printf 'const a = 1\n' > "$HK/src/a.ts"
run_hook() { # run_hook <script> <file> -> prints "<exit> <output>"
  local out rc
  out=$(cd "$HK" && printf '{"tool_input":{"file_path":"%s"}}' "$2" | CLAUDE_PROJECT_DIR="$HK" PATH="$HK/bin:$PATH" TYPECHECK_LIMIT=10 bash "$1" 2> /dev/null)
  rc=$?
  printf '%s %s' "$rc" "$out"
}
printf '#!/bin/sh\necho "No module named pyright"\nexit 1\n' > "$HK/bin/python" && chmod +x "$HK/bin/python"
out=$(run_hook "$SHARED/template-py/.claude/hooks/post-edit-typecheck.sh" src/a.py)
has "0 {" "$out" "py hook exits 0 and prints JSON when pyright is missing"
has "did not run" "$out" "py hook says the type check did not run when pyright is missing"
printf '#!/bin/sh\nexit 3\n' > "$HK/bin/pnpm" && chmod +x "$HK/bin/pnpm"
out=$(run_hook "$SHARED/template-ts/.claude/hooks/post-edit-typecheck.sh" src/a.ts)
has "did not run" "$out" "ts hook says the type check did not run when tsc fails to start"
printf '#!/bin/sh\ncase "$*" in *--version*) echo 6.0.0; exit 0 ;; esac\nexit 2\n' > "$HK/bin/pnpm"
out=$(run_hook "$SHARED/template-ts/.claude/hooks/post-edit-typecheck.sh" src/a.ts)
has "exited 2 with no output" "$out" "ts hook reports a tsc run that fails with no output"
printf '#!/bin/sh\nexit 0\n' > "$HK/bin/pnpm"
out=$(run_hook "$SHARED/template-ts/.claude/hooks/post-edit-typecheck.sh" src/a.ts)
check "0 " "$out" "control: a clean tsc run stays silent"
out=$(run_hook "$SHARED/template-ts/.claude/hooks/post-edit-typecheck.sh" notes.txt)
check "0 " "$out" "control: a non-TypeScript file is ignored"

echo "seeded-adopt: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
