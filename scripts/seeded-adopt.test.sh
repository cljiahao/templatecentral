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
rm -f "$M/.claude/harness.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$M/.claude/hooks/my-hook.sh"
TC_STACK=vite-react TC_PART=manifest bash "$SHARED/tc-copy.sh" "$M" > /dev/null 2>&1
check "no" "$(grep -q 'my-hook.sh' "$M/.claude/harness.json" && echo yes || echo no)" "a user hook in .claude/hooks is not recorded as seeded"
check "yes" "$(grep -q 'hooks/protect-files.sh' "$M/.claude/harness.json" && echo yes || echo no)" "a hook the plugin ships is still recorded"

# ---- the three legitimate routes keep the manifest readable and reach the ratchet as WEAKENED ----
# a: re-bless after a deliberate local edit (regen-harness.sh); b: a plugin upgrade (the old manifest moved aside, tc-copy.sh manifest rerun with the list present).
# Both change origin_hash values, so the ratchet prints WEAKENED for the manifest (waivable by the allow-gate-change label), never UNREADABLE (exit 2).
route_repo() { # route_repo <stack> <dir>: a committed copy of the scaffolded project on main, then a work branch
  rm -rf "$2"; cp -R "$T/sp-$1" "$2"
  git -C "$2" init -q -b main
  git_ "$2" add -A; git_ "$2" commit -q -m base
  git_ "$2" checkout -q -b work
}
route_victim() { # route_victim <dir>: a seeded .claude file that no gate freezes, so only the manifest differs
  local d=$1 listed p
  listed=$(cd "$d" && bash scripts/gate-ratchet.sh --list-guarded HEAD | cut -f2)
  while IFS= read -r p; do
    case "$p" in .claude/*) ;; *) continue ;; esac
    if printf '%s\n' "$listed" | grep -qxF -- "$p"; then continue; fi
    printf '%s\n' "$p"; return 0
  done < <(cd "$d" && bash scripts/seeded-files.sh list)
  return 1
}
for st in vite-react fastapi nestjs nextjs; do
  RA="$T/ra-$st"
  route_repo "$st" "$RA"
  v=$(route_victim "$RA")
  [[ -n "$v" ]] || { check set empty "$st: found an unfrozen seeded script for the route tests"; continue; }
  lines_before=$(wc -l < "$RA/.claude/harness.json" | tr -d ' ')
  printf '\n# local edit\n' >> "$RA/$v"
  out=$(cd "$RA" && bash scripts/seeded-files.sh list)
  lacks "$v" "$out" "$st route a: an edited seeded script is no longer exempt before the bless"
  out=$(cd "$RA" && bash .claude/regen-harness.sh 2>&1; echo "rc=$?")
  has "rc=0" "$out" "$st route a: regen-harness.sh succeeds on the one-line manifest ($out)"
  check "$lines_before" "$(wc -l < "$RA/.claude/harness.json" | tr -d ' ')" "$st route a: regen keeps the manifest line count"
  out=$(cd "$RA" && bash scripts/seeded-files.sh list; echo "rc=$?")
  has "$v" "$out" "$st route a: seeded-files.sh list reads the regenerated manifest and exempts the edited file"
  has "rc=0" "$out" "$st route a: seeded-files.sh list exits 0 after regen"
  git_ "$RA" add -A; git_ "$RA" commit -q -m "bless"
  out=$(cd "$RA" && bash scripts/gate-ratchet.sh main 2>&1; echo "rc=$?")
  has "WEAKENED .claude/harness.json: origin_hash of $v changed" "$out" "$st route a: the ratchet reads the regenerated manifest and prints WEAKENED"
  has "rc=1" "$out" "$st route a: the ratchet exit is 1 (waivable), not 2 (unreadable)"
  lacks "UNREADABLE" "$out" "$st route a: nothing is unreadable"
  # route b: an upgrade rewrites a shipped file, moves the old manifest aside and reruns the manifest part with the list in place.
  RB="$T/rb-$st"
  route_repo "$st" "$RB"
  printf '\n# new shipped text\n' >> "$RB/$v"
  mv "$RB/.claude/harness.json" "$RB/.claude/harness.json.bak"
  out=$(cd "$RB" && TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$RB" 2>&1; echo "rc=$?")
  has "rc=0" "$out" "$st route b: the manifest part reruns with seeded-paths.txt already present ($out)"
  rm -f "$RB/.claude/harness.json.bak"
  out=$(cd "$RB" && bash scripts/seeded-files.sh list; echo "rc=$?")
  has "$v" "$out" "$st route b: seeded-files.sh list reads the upgraded manifest"
  has "rc=0" "$out" "$st route b: seeded-files.sh list exits 0 after the upgrade"
  git_ "$RB" add -A; git_ "$RB" commit -q -m "upgrade"
  out=$(cd "$RB" && bash scripts/gate-ratchet.sh main 2>&1; echo "rc=$?")
  has "WEAKENED .claude/harness.json: origin_hash of $v changed" "$out" "$st route b: the ratchet prints WEAKENED for the upgraded manifest"
  has "rc=1" "$out" "$st route b: the ratchet exit is 1 (waivable), not 2 (unreadable)"
  lacks "UNREADABLE" "$out" "$st route b: nothing is unreadable"
  check "0" "$(find "$RB/.claude" -maxdepth 1 -name '*.tmp.*' | wc -l | tr -d ' ')" "$st route b: the manifest part leaves no temporary file"
done

# TC_PART=manifest failing mid-run (a taken temp name for harness.json) leaves neither file written and no temp file, and a rerun then succeeds.
MF="$T/mf-fail"
rm -rf "$MF"; cp -R "$T/sp-fastapi" "$MF"
rm -f "$MF/.claude/harness.json" "$MF/.claude/seeded-paths.txt"
printf 'victim\n' > "$MF.victim"
out=$(bash -c 'ln -s "$1" "$2/.claude/harness.json.tmp.$$"; exec env TC_STACK=fastapi TC_PART=manifest bash "$3/tc-copy.sh" "$2"' _ "$MF.victim" "$MF" "$SHARED" 2>&1); ec=$?
check "yes" "$([[ $ec -ne 0 && "$out" == *"the name is taken"* ]] && echo yes || echo no)" "a manifest part that stops exits non-zero ($out)"
check "no" "$([[ -e "$MF/.claude/harness.json" || -e "$MF/.claude/seeded-paths.txt" ]] && echo yes || echo no)" "a manifest part that stops writes neither harness.json nor seeded-paths.txt"
check "0" "$(find "$MF/.claude" -name 'seeded-paths.txt.tmp.*' | wc -l | tr -d ' ')" "a manifest part that stops leaves no temporary list"
TC_STACK=fastapi TC_PART=manifest bash "$SHARED/tc-copy.sh" "$MF" > /dev/null 2>&1
check "yes" "$([[ -f "$MF/.claude/harness.json" && -f "$MF/.claude/seeded-paths.txt" ]] && echo yes || echo no)" "a rerun after the stop writes both files"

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

# ---- first push: no base branch (defect 10) ----
# nb_scaffold <stack> <ci> <dir>: the scaffold with the given CI host, committed once on a repo that has no remote.
nb_scaffold() {
  local st=$1 ci=$2 p=$3 part
  mkdir -p "$p"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || echo "FAIL: nb scaffold $st part $part"; done
  TC_STACK=$st TC_PART=ci TC_CI=$ci bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || echo "FAIL: nb scaffold $st part ci"
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || echo "FAIL: nb scaffold $st part manifest"
}
nb_commit() { # nb_commit <dir> [message]: a first commit in a new repository
  git -C "$1" init -q -b main
  git_ "$1" add -A
  git_ "$1" commit -q -m "${2:-first}"
}
# nb_run <dir>: sets OUT and EC from the auto ratchet in a repository without a base.
nb_run() { OUT=$(cd "$1" && clean bash "$TPL/gate-ratchet.sh" auto 2>&1); EC=$?; }
NB="$T/nb"
mkdir -p "$NB"
for st in fastapi nestjs nextjs vite-react; do
  for ci in github azure; do
    d="$NB/$st-$ci"
    nb_scaffold "$st" "$ci" "$d"
    nb_commit "$d"
    nb_run "$d"
    check 0 "$EC" "first push: untouched $st scaffold on $ci passes ($OUT)"
    has "first push: no base branch" "$OUT" "first push: $st on $ci says it judged the first push"
  done
done
# Fresh scaffold plus only application code.
d="$NB/app"; nb_scaffold fastapi github "$d"; mkdir -p "$d/src"; printf 'x = 1\n' > "$d/src/app.py"; nb_commit "$d"; nb_run "$d"
check 0 "$EC" "first push: scaffold plus application code passes ($OUT)"
# True adoption (no harness anywhere) stays a note.
d="$NB/adopt"; mkdir -p "$d"; printf 'x = 1\n' > "$d/app.py"; nb_commit "$d"; nb_run "$d"
check 0 "$EC" "first push: a project with no harness passes with a note ($OUT)"
has "no harness files at HEAD" "$OUT" "first push: adoption is a note"
# Attack a: a weakened gate file on the first push.
d="$NB/a"; nb_scaffold fastapi github "$d"; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push attack a: a weakened gate file fails ($OUT)"
has "WEAKENED" "$OUT" "first push attack a: reports WEAKENED"
# Attack b: weakened file, then the manifest regenerated to match. Anchored to the root commit when there is history.
d="$NB/b"; nb_scaffold fastapi github "$d"; nb_commit "$d"
printf '# weakened\n' >> "$d/.claude/gates.txt"
(cd "$d" && TC_STACK=fastapi TC_PART=finish bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1); (cd "$d" && bash .claude/regen-harness.sh > /dev/null 2>&1)
git_ "$d" add -A; git_ "$d" commit -q -m "weaken and rehash"; nb_run "$d"
check 1 "$EC" "first push attack b: weakened files with a matching manifest fail against the root commit ($OUT)"
# Attack c: manifest or reader deleted.
d="$NB/c1"; nb_scaffold fastapi github "$d"; rm -f "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push attack c: a deleted manifest fails ($OUT)"
d="$NB/c2"; nb_scaffold fastapi github "$d"; rm -f "$d/scripts/seeded-files.sh"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push attack c: a deleted reader fails ($OUT)"
# Attack d: malformed, CRLF, empty manifest is unreadable and not waivable.
d="$NB/d1"; nb_scaffold fastapi github "$d"; : > "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 2 "$EC" "first push attack d: an empty manifest is unreadable ($OUT)"
d="$NB/d2"; nb_scaffold fastapi github "$d"; printf '{ not json\n' > "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 2 "$EC" "first push attack d: a malformed manifest is unreadable ($OUT)"
d="$NB/d3"; nb_scaffold fastapi github "$d"; sed -i.bak 's/$/\r/' "$d/.claude/harness.json"; rm -f "$d/.claude/harness.json.bak"; nb_commit "$d"; nb_run "$d"
check 0 "$EC" "first push attack d: a CRLF manifest is read with its carriage returns stripped and the untouched harness passes ($OUT)"
# Attack e: fake no-base states.
d="$NB/e1"; nb_scaffold fastapi github "$d"; nb_commit "$d"; git -C "$d" update-ref refs/remotes/origin/main HEAD; nb_run "$d"
check 0 "$EC" "first push attack e: a ref naming HEAD itself is the base and shows no change ($OUT)"
d="$NB/e2"; nb_scaffold fastapi github "$d"; nb_commit "$d"; git -C "$d" update-ref refs/remotes/upstream/main HEAD; nb_run "$d"
check 2 "$EC" "first push attack e: a remote-tracking ref under another name is refused, not skipped ($OUT)"
d="$NB/e3"; nb_scaffold fastapi github "$d"; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"; touch "$d/.git/shallow"; nb_run "$d"
check 2 "$EC" "first push attack e: a shallow clone is refused ($OUT)"
d="$NB/e4"; nb_scaffold fastapi github "$d"; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"; (cd "$d" && TC_BASE=none GITHUB_BASE_REF=none bash "$TPL/gate-ratchet.sh" auto > "$T/e4.out" 2>&1); EC=$?
check 1 "$EC" "first push attack e: an environment variable naming a base changes nothing ($(cat "$T/e4.out"))"
d="$NB/e5"; nb_scaffold fastapi github "$d"; nb_commit "$d"; git -C "$d" checkout -q --orphan orphan; git_ "$d" commit -q -m orphan; printf '# weakened\n' >> "$d/.claude/gates.txt"; git_ "$d" add -A; git_ "$d" commit -q -m weak; nb_run "$d"
check 1 "$EC" "first push attack e: an orphan branch is judged against its root commit ($OUT)"
# Attack f: an extra file that changes gate behaviour.
for f in .lefthook/extra.yml lefthook-local.yml .eslintrc.json; do
  d="$NB/f"; rm -rf "$d"; nb_scaffold nestjs github "$d"; mkdir -p "$d/$(dirname "$f")"; printf 'x: 1\n' > "$d/$f"; nb_commit "$d"; nb_run "$d"
  check 1 "$EC" "first push attack f: the extra file $f fails ($OUT)"
done
# Probes: symlinked manifest, a path with spaces, a manifest entry missing from the tree, a mode-only change.
d="$NB/p1"; nb_scaffold fastapi github "$d"; mv "$d/.claude/harness.json" "$d/harness.real"; ln -s ../harness.real "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 1 "$((EC > 0 ? 1 : 0))" "first push probe: a symlinked manifest fails ($OUT)"
d="$NB/p2"; nb_scaffold fastapi github "$d"; rm -f "$d/scripts/check-docs.sh"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push probe: a file in the manifest but missing from the tree fails ($OUT)"
d="$NB/p3"; nb_scaffold fastapi github "$d"; chmod -x "$d/scripts/seeded-files.sh"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push probe: a mode-only change fails ($OUT)"
d="$NB/p4"; nb_scaffold fastapi github "$d"; mkdir -p "$d/my dir"; printf 'x\n' > "$d/my dir/a b.py"; nb_commit "$d"; nb_run "$d"
check 0 "$EC" "first push probe: a project path with spaces passes ($OUT)"
d="$NB/p5"; nb_scaffold fastapi github "$d"; sed -i.bak 's#"path": "scripts/check-docs.sh"#"path": "../check-docs.sh"#' "$d/.claude/harness.json"; rm -f "$d/.claude/harness.json.bak"; nb_commit "$d"; nb_run "$d"
check 1 "$((EC > 0 ? 1 : 0))" "first push probe: an entry path with .. fails ($OUT)"
d="$NB/p6"; nb_scaffold fastapi github "$d"; l=$(grep -m1 '"path": "scripts/check-docs.sh"' "$d/.claude/harness.json"); printf '%s\n' "$l" >> "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 1 "$((EC > 0 ? 1 : 0))" "first push probe: a duplicated entry fails ($OUT)"
# Round-1 review: legitimate project edits pass, bypasses fail. fpc <name> <stack> <ci>: a committed scaffold; fpe <dir> <want> <description>: run and check the exit code.
fpe() { nb_run "$1"; check "$2" "$EC" "first push round 1: $3 ($OUT)"; }
fps() { # fps <name> <stack> <ci>: scaffold dir $NB/<name>, not yet committed
  d="$NB/$1"; nb_scaffold "$2" "$3" "$d"
}
# Controls: a second app commit, an AGENTS.md note, an extra CI job and an extra lefthook command all pass.
for st in fastapi nextjs; do
  fps "k1$st" "$st" github; nb_commit "$d"; mkdir -p "$d/src"; printf 'x = 1\n' > "$d/src/more.txt"; git_ "$d" add -A; git_ "$d" commit -q -m app2; fpe "$d" 0 "$st: scaffold plus a second app commit passes"
  fps "k2$st" "$st" github; printf '\nProject note: we deploy on Fridays.\n' >> "$d/AGENTS.md"; nb_commit "$d"; fpe "$d" 0 "$st: a note in AGENTS.md passes"
  fps "k2m$st" "$st" github; nb_commit "$d"; printf '\nProject note.\n' >> "$d/AGENTS.md"; git_ "$d" add -A; git_ "$d" commit -q -m note; fpe "$d" 0 "$st: a note in AGENTS.md after the first commit passes"
  fps "k3$st" "$st" github; printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/.github/workflows/ci.yml"; nb_commit "$d"; fpe "$d" 0 "$st: an extra CI job passes"
  fps "k4$st" "$st" github; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"; nb_commit "$d"; fpe "$d" 0 "$st: an extra lefthook command passes"
done
fps k5 fastapi azure; printf '\n  - job: extra\n    steps:\n      - script: echo extra\n' >> "$d/azure-pipelines.yml"; nb_commit "$d"; fpe "$d" 0 "azure: an extra job passes"
# MAJOR 2: project-owned gate configs are held to the seeded floors.
fpw() { # fpw <name> <stack> <file> <sed expr> <description>
  fps "$1" "$2" github; sed -i.bak "$4" "$d/$3"; rm -f "$d/$3.bak"; nb_commit "$d"; fpe "$d" 1 "$5"
}
fpw w1 fastapi pyproject.toml 's/fail_under = [0-9]*/fail_under = 0/' "fail_under = 0 fails"
fpw w2 fastapi pyproject.toml 's/max-args = [0-9]*/max-args = 99/' "a raised ruff max-args limit fails"
fpw w3 fastapi pyproject.toml 's/max-complexity = [0-9]*/max-complexity = 99/' "a raised ruff complexity limit fails"
pyn=0
for pyf in "ruff.toml:line-length = 200" "pytest.ini:[pytest]" ".coveragerc:[run]" "tox.ini:[tox]" "setup.cfg:[tool:pytest]"; do
  pyn=$((pyn + 1)); fps "w4$pyn" fastapi github; printf '%s\n' "${pyf#*:}" > "$d/${pyf%%:*}"; nb_commit "$d"; fpe "$d" 1 "a new ${pyf%%:*} that a Python tool reads instead of pyproject.toml fails"
done
if [ -f "$NB/k1fastapi/pyrightconfig.json" ]; then :; fi
d="$NB/w5"; nb_scaffold fastapi github "$d"; pyr=$(cd "$d" && grep -l 'typeCheckingMode' pyrightconfig.json pyproject.toml 2>/dev/null | head -1)
sed -i.bak 's/typeCheckingMode"\{0,1\} *[:=] *"[a-z]*"/typeCheckingMode = "off"/; s/"typeCheckingMode": *"[a-z]*"/"typeCheckingMode": "off"/' "$d/$pyr"; rm -f "$d/$pyr.bak"; nb_commit "$d"; fpe "$d" 1 "pyright typeCheckingMode off fails"
for st in nestjs nextjs vite-react; do
  fps "w6$st" "$st" github; sed -i.bak 's/"strict": *true/"strict": false/' "$d/tsconfig.json"; rm -f "$d/tsconfig.json.bak"; nb_commit "$d"; fpe "$d" 1 "$st: tsconfig strict false fails"
  fps "w7$st" "$st" github; printf '{ "root": true }\n' > "$d/.eslintrc.json"; nb_commit "$d"; fpe "$d" 1 "$st: a new .eslintrc.json fails"
  fps "w8$st" "$st" github; printf 'export default {};\n' > "$d/vitest.workspace.ts"; nb_commit "$d"; fpe "$d" 1 "$st: a vitest workspace file fails"
  fps "w9$st" "$st" github; printf '{}\n' > "$d/jscpd.json"; nb_commit "$d"; fpe "$d" 1 "$st: a second jscpd config fails"
done
# MAJOR 3: anchors deleted but other harness files left; adoption with only a project lefthook.yml and CI stays a note.
fps m3 fastapi github; (cd "$d" && rm -f .claude/harness.json .claude/seeded-paths.txt .claude/gates.txt scripts/gate-ratchet.sh scripts/seeded-files.sh); nb_commit "$d"; fpe "$d" 2 "all five anchors deleted but hooks left is unreadable"
d="$NB/m3b"; mkdir -p "$d/.github/workflows"; printf 'x = 1\n' > "$d/app.py"; printf 'pre-commit:\n  commands:\n    t:\n      run: echo\n' > "$d/lefthook.yml"; printf 'name: ci\non: push\njobs: {}\n' > "$d/.github/workflows/ci.yml"; nb_commit "$d"; fpe "$d" 0 "adoption with the project's own lefthook.yml and CI is a note"
has "no harness files at HEAD" "$OUT" "first push round 1: that adoption is a note"
# Minor 4: a non-ASCII path under .claude/ is judged; a path that still needs C-quoting is refused.
fps n4 fastapi github; printf 'x\n' > "$d/.claude/hooks/évil.sh"; nb_commit "$d"; fpe "$d" 1 "a non-ASCII hook path under .claude/ is an extra file"
fps n4b fastapi github; printf 'x\n' > "$d/.claude/hooks/a"$'\t'"b.sh"; nb_commit "$d"; fpe "$d" 2 "a tracked path that needs C-quoting is refused"
# Minor 5: settings.local.json and agents/*.md outside the manifest.
fps n5 fastapi github; printf '{}\n' > "$d/.claude/settings.local.json"; git -C "$d" init -q -b main; git_ "$d" add -A; git_ "$d" add -f .claude/settings.local.json; git_ "$d" commit -q -m first; fpe "$d" 1 "a tracked .claude/settings.local.json fails"
fps n5b fastapi github; printf '# a\n' > "$d/.claude/agents/extra.md"; nb_commit "$d"; fpe "$d" 1 "a tracked .claude/agents/extra.md fails"
# Minor 6: CI with no base is refused, not passed.
fps n6 fastapi github; nb_commit "$d"; OUT=$(cd "$d" && env -u TF_BUILD -u CI GITHUB_ACTIONS=true bash "$TPL/gate-ratchet.sh" auto 2>&1); EC=$?
check 2 "$EC" "first push round 1: CI with no base branch is refused ($OUT)"

# Revert proof: without the first-push check the weakened first push passes.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-nofp.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = "if [ -n \"$no_base\" ]; then first_push_check; fi"
assert a in s
open(sys.argv[2], "w").write(s.replace(a, "exit 0", 1))
PY
d="$NB/a"; (cd "$d" && clean bash "$T/ratchet-nofp.sh" auto > "$T/nofp.out" 2>&1); EC=$?
check 0 "$EC" "first push revert proof: without the check a weakened first push passes ($(head -c 200 "$T/nofp.out"))"

echo "seeded-adopt: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
