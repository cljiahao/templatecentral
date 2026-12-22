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
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-adopt.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-adopt.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
}

# ---- unit selection ----
# Every block of tests is a unit guarded by unit_on <name>. Shards split the units, so CI runs each shard as its own job; no argument runs every unit.
# UNITS is name:weight; a shard takes units by longest weight first, so the shards stay even. Every weight is CPU seconds (user+sys, rounded to a whole second, at least 1), measured per unit with `/usr/bin/time -p bash scripts/seeded-adopt.test.sh --unit NAME`. Wall seconds are not used: they count sleeps and waits that do not load the runner.
UNITS="seq-files:1 seq-paths-vite-react:6 seq-paths-fastapi:5 seq-paths-nestjs:5 seq-paths-nextjs:5 seq-budget:5 seq-manifest-hook:11 seq-mf-fail:13 seq-verify:16 seq-adopt:4 seq-typecheck-gate:1 seq-shards:2"
usage() { echo "usage: bash scripts/seeded-adopt.test.sh [--list] [--shard K/N] [--unit NAME[,NAME...]] [--jobs N]" >&2; exit 2; }
JOBS=${ADOPT_JOBS:-4}
LIST=0; SHARD=""; SHARD_SET=0; ONLY=""; ONLY_SET=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --list) LIST=1; shift ;;
    --shard) [ "$#" -ge 2 ] || usage; SHARD=$2; SHARD_SET=1; shift 2 ;;
    --unit) [ "$#" -ge 2 ] || usage; ONLY=$2; ONLY_SET=1; shift 2 ;;
    --jobs) [ "$#" -ge 2 ] || usage; JOBS=$2; shift 2 ;;
    *) usage ;;
  esac
done
case "$JOBS" in '' | *[!0-9]* | 0) echo "seeded-adopt: --jobs needs a positive number" >&2; exit 2 ;; esac
SEL=""
if [ "$SHARD_SET" -eq 1 ] && [ "$ONLY_SET" -eq 1 ]; then echo "seeded-adopt: use --shard or --unit, not both" >&2; exit 2; fi
if [ "$SHARD_SET" -eq 1 ]; then
  case "$SHARD" in [0-9]*/[0-9]*) ;; *) echo "seeded-adopt: bad shard [$SHARD], want K/N" >&2; exit 2 ;; esac
  sk=${SHARD%/*}; sn=${SHARD#*/}
  case "$sk$sn" in *[!0-9]*) echo "seeded-adopt: bad shard [$SHARD], want K/N" >&2; exit 2 ;; esac
  case "$sk" in 0?*) echo "seeded-adopt: bad shard [$SHARD], leading zeros are not accepted (want K/N)" >&2; exit 2 ;; esac
  case "$sn" in 0?*) echo "seeded-adopt: bad shard [$SHARD], leading zeros are not accepted (want K/N)" >&2; exit 2 ;; esac
  if [ "$sk" -lt 1 ] || [ "$sk" -gt "$sn" ]; then echo "seeded-adopt: shard $SHARD is out of range" >&2; exit 2; fi
  SEL=$(printf '%s\n' "$UNITS" | tr ' ' '\n' | awk -F: '{ print $2 "\t" NR "\t" $1 }' | sort -k1,1nr -k2,2n | awk -F'\t' -v K="$sk" -v N="$sn" '
    BEGIN { for (i = 1; i <= N; i++) load[i] = 0 }
    { m = 1; for (i = 2; i <= N; i++) if (load[i] < load[m]) m = i; load[m] += $1; if (m == K) printf "%s ", $3 }')
elif [ "$ONLY_SET" -eq 1 ]; then
  oldifs=$IFS; IFS=,
  for u in $ONLY; do
    case " $(printf '%s ' "$UNITS" | sed 's/:[0-9]*//g') " in *" $u "*) case "$SEL " in *" $u "*) ;; *) SEL="$SEL $u" ;; esac ;; *) echo "seeded-adopt: unknown unit [$u]" >&2; IFS=$oldifs; exit 2 ;; esac
  done
  IFS=$oldifs
else
  SEL=$(printf '%s ' "$UNITS" | sed 's/:[0-9]*//g')
fi
SEL=" $SEL "
if [ "$SEL" = "  " ]; then echo "seeded-adopt: the selection holds no unit" >&2; exit 2; fi
if [ "$LIST" -eq 1 ]; then printf '%s\n' "$SEL" | tr ' ' '\n' | grep .; exit 0; fi
SEEN=" "; RAN=0
unit_on() { # unit_on <name>: registers the unit, true when it is selected
  case "$SEEN" in *" $1 "*) echo "seeded-adopt: unit $1 is registered twice" >&2; exit 2 ;; esac
  SEEN="$SEEN$1 "
  case " $UNITS " in *" $1:"*) ;; *) echo "seeded-adopt: unit $1 is not in UNITS" >&2; exit 2 ;; esac
  case "$SEL" in *" $1 "*) RAN=$((RAN + 1)); return 0 ;; esac
  return 1
}
unit_any() { case "$SEL" in *" $1"*) return 0 ;; esac; return 1; } # unit_any <prefix>: some selected unit starts with it
cache_put() { # cache_put <dir> <cache dir>: publishes a scaffold to the cache in one rename, so a parallel unit never reads a half copy
  local tmp
  tmp="$2.tmp.$$.$(basename "$1")"
  cp -R "$1/." "$tmp" > /dev/null 2>&1 || return 0
  if [ -d "$2" ]; then rm -rf "$tmp"; else mv "$tmp" "$2" 2> /dev/null; rm -rf "${2:?}/$(basename "$tmp")"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-adopt.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
PB="$T/pb"
mkdir -p "$PB"
punit_wait() { while [ "$(jobs -rp | wc -l | tr -d ' ')" -ge "$JOBS" ]; do sleep 0.1; done; }
clean() { env -u CI -u GITHUB_ACTIONS -u TF_BUILD "$@"; }
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
git_() { git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "${@:2}"; }

# scaffold <stack> <dir>: a seeded project with its manifest, as the scaffold writes it.
scaffold() {
  local st=$1 p=$2 part
  rm -rf "$p"; mkdir -p "$p" # a second unit may scaffold the same stack into the same directory, so start empty
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: scaffold $st part $part"; }; done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: scaffold $st part ci"; }
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: scaffold $st part manifest"; }
}

if unit_on seq-files; then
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
fi

# ---- the shipped-path list matches the templates ----
# .claude/seeded-paths.txt is the only set seeded-files.sh may exempt, so it must name every in-scope manifest path and nothing the plugin does not ship.
for st in vite-react fastapi nestjs nextjs; do
  unit_on "seq-paths-$st" || continue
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

if unit_on seq-budget; then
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
fi

if unit_on seq-manifest-hook; then
# ---- manifest: a user hook is not recorded ----
M="$T/hooks"
scaffold vite-react "$M"
check "no" "$(grep -q 'my-hook.sh' "$M/.claude/harness.json" && echo yes || echo no)" "control: the manifest has no user hook before one exists"
rm -f "$M/.claude/harness.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$M/.claude/hooks/my-hook.sh"
TC_STACK=vite-react TC_PART=manifest bash "$SHARED/tc-copy.sh" "$M" > /dev/null 2>&1
check "no" "$(grep -q 'my-hook.sh' "$M/.claude/harness.json" && echo yes || echo no)" "a user hook in .claude/hooks is not recorded as seeded"
check "yes" "$(grep -q 'hooks/protect-files.sh' "$M/.claude/harness.json" && echo yes || echo no)" "a hook the plugin ships is still recorded"
fi

if unit_on seq-mf-fail; then
# TC_PART=manifest failing mid-run (a taken temp name for harness.json) leaves neither file written and no temp file, and a rerun then succeeds.
scaffold fastapi "$T/sp-fastapi"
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
fi

if unit_on seq-verify; then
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
fi

if unit_on seq-adopt; then
# ---- TC_PART=adopt ----
# Release-age exemptions the project already has are recorded once in the allow-list and printed for review; an entry that is not an exact name records nothing.
RA="$T/adopt-ra"
mkdir -p "$RA"
printf 'minimumReleaseAgeExclude:\n  - left-pad\n  - "@a/b@1.2.3"\n' > "$RA/pnpm-workspace.yaml"
OUT=$(TC_STACK=nestjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$RA" 2>&1)
has "Release-age exemption accepted at adoption (review each): left-pad" "$OUT" "adopt prints each accepted release-age entry"
check "1" "$(grep -cxF -- '@a/b@1.2.3' "$RA/.claude/release-age-exclude.txt")" "adopt records a versioned entry once"
TC_STACK=nestjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$RA" > /dev/null 2>&1
check "1" "$(grep -cxF -- 'left-pad' "$RA/.claude/release-age-exclude.txt")" "a second adopt run does not repeat an entry"
RW="$T/adopt-raw"
mkdir -p "$RW"
printf 'minimumReleaseAgeExclude:\n  - "@s/*"\n' > "$RW/pnpm-workspace.yaml"
OUT=$(TC_STACK=nestjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$RW" 2>&1)
has "so no entry was recorded" "$OUT" "adopt records nothing for a wildcard and says so"
check "0" "$({ grep -s '[*]' "$RW/.claude/release-age-exclude.txt" || true; } | wc -l | tr -d ' ')" "adopt writes no wildcard line to the allow-list"
A="$T/adopt-ts"
mkdir -p "$A"
printf 'node_modules\n*.tsbuildinfo\nkeep-me' > "$A/.gitignore"
TC_STACK=vite-react TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A" > /dev/null 2>&1
gi=$(cat "$A/.gitignore")
has "keep-me" "$gi" "adopt keeps the project's own lines"
for pat in .claude/skill-usage.log diff-cover.txt sbom.json /coverage .agents; do
  check "1" "$(grep -cxF -- "$pat" "$A/.gitignore")" "adopt adds $pat once"
done
check "1" "$(grep -cxF -- '*.tsbuildinfo' "$A/.gitignore")" "adopt does not repeat a line the project has"
before=$(cat "$A/.gitignore")
TC_STACK=vite-react TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A" > /dev/null 2>&1
check "$before" "$(cat "$A/.gitignore")" "a second adopt changes nothing"
# The knip.jsonc adopt writes lists jscpd (declared by adopt, run by name, never imported) so raw knip does not report it unused; the file stays valid once comments are stripped.
check "yes" "$(grep -q '"ignoreDependencies": \["jscpd"\]' "$A/knip.jsonc" && echo yes || echo no)" "adopt's knip.jsonc ignores the jscpd devDependency"
check "ok" "$(node -e 'const t=require("fs").readFileSync(process.argv[1],"utf8").replace(/^\s*\/\/.*$/gm,"");const j=JSON.parse(t);console.log(Array.isArray(j.ignoreDependencies)&&j.ignore?"ok":"bad")' "$A/knip.jsonc" 2>&1)" "adopt's knip.jsonc parses as JSON once comments are stripped"
# A Next.js adopt also ignores pino-pretty: the seeded logger names it only as a transport string, so knip would record it as debt.
AN="$T/adopt-next"; mkdir -p "$AN"; cp "$A/package.json" "$AN/" 2>/dev/null || printf '{"name":"an","devDependencies":{"vitest":"1"}}\n' > "$AN/package.json"
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AN" > /dev/null 2>&1
check "yes" "$(grep -q '"ignoreDependencies": \["jscpd", "pino-pretty"\]' "$AN/knip.jsonc" && echo yes || echo no)" "a nextjs adopt's knip.jsonc ignores pino-pretty"
check "no" "$(grep -q 'pino-pretty' "$A/knip.jsonc" && echo yes || echo no)" "a vite-react adopt's knip.jsonc names no pino-pretty"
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
# .prettierignore: a TS adopt lists the seeded files prettier must not reformat, keeps the project's lines and is idempotent.
AP="$T/adopt-prettier"
mkdir -p "$AP"
printf 'dist\nown-line' > "$AP/.prettierignore"
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AP" > /dev/null 2>&1
pi=$(cat "$AP/.prettierignore")
has "own-line" "$pi" "adopt keeps the project's own .prettierignore line"
for pat in .claude lefthook.yml .github/ .gitleaks.toml scripts/check-comments.mjs; do
  check "1" "$(grep -cxF -- "$pat" "$AP/.prettierignore")" "adopt adds $pat to .prettierignore once"
done
check "1" "$(grep -cxF -- dist "$AP/.prettierignore")" "adopt does not repeat dist in .prettierignore"
check "0" "$(grep -cxF -- scripts/export-openapi.mjs "$AP/.prettierignore")" "adopt skips a line the stack's own .prettierignore lacks"
before=$(cat "$AP/.prettierignore")
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AP" > /dev/null 2>&1
check "$before" "$(cat "$AP/.prettierignore")" "a second adopt leaves .prettierignore unchanged"
AF="$T/adopt-py-noprettier"
mkdir -p "$AF"
TC_STACK=fastapi TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AF" > /dev/null 2>&1
check "no" "$([[ -e "$AF/.prettierignore" ]] && echo yes || echo no)" "a fastapi adopt writes no .prettierignore"
# No .prettierignore: adopt writes the whole stack file, not a bare list.
AN="$T/adopt-prettier-none"
mkdir -p "$AN"
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AN" > /dev/null 2>&1
check "0" "$(diff "$AN/.prettierignore" "$REPO_ROOT/skills/scaffold/nextjs/template/.prettierignore" > /dev/null 2>&1; echo $?)" "adopt writes the whole stack .prettierignore when the project has none"
before=$(cat "$AN/.prettierignore")
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AN" > /dev/null 2>&1
check "$before" "$(cat "$AN/.prettierignore")" "a second adopt leaves the written .prettierignore unchanged"
# jscpd: a TS adopt declares it at the version the stack template pins (the seeded CI step runs pnpm exec jscpd), keeps what the project has, and never installs.
AJ="$T/adopt-jscpd"
mkdir -p "$AJ"
printf '{\n  "name": "app",\n  "devDependencies": {\n    "zod": "4.0.0"\n  }\n}\n' > "$AJ/package.json"
for st in nextjs nestjs vite-react; do
  pin=$(sed -n 's/^[[:space:]]*"jscpd":[[:space:]]*"\([^"]*\)".*/\1/p' "$REPO_ROOT/skills/scaffold/$st/template/package.json" | head -n 1)
  mkdir -p "$AJ/$st"
  cp "$AJ/package.json" "$AJ/$st/package.json"
  TC_STACK=$st TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AJ/$st" > /dev/null 2>&1
  check "$pin" "$(node -p 'require(process.argv[1]).devDependencies.jscpd' "$AJ/$st/package.json" 2>&1)" "$st adopt declares jscpd at the template pin"
  check "4.0.0" "$(node -p 'require(process.argv[1]).devDependencies.zod' "$AJ/$st/package.json" 2>&1)" "$st adopt keeps the project's own dependency"
  check "no" "$([[ -e "$AJ/$st/node_modules" ]] && echo yes || echo no)" "$st adopt installs nothing"
  before=$(cat "$AJ/$st/package.json")
  TC_STACK=$st TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AJ/$st" > /dev/null 2>&1
  check "$before" "$(cat "$AJ/$st/package.json")" "$st: a second adopt leaves package.json unchanged"
done
mkdir -p "$AJ/own"
printf '{"dependencies":{"jscpd":"4.0.0"}}\n' > "$AJ/own/package.json"
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AJ/own" > /dev/null 2>&1
check '4.0.0 undefined' "$(node -p 'const p = require(process.argv[1]); p.dependencies.jscpd + " " + (p.devDependencies || {}).jscpd' "$AJ/own/package.json" 2>&1)" "adopt keeps a jscpd version the project already declares"
mkdir -p "$AJ/none"
out=$(TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AJ/none" 2>&1)
has "No package.json" "$out" "adopt without a package.json says to declare jscpd by hand"
A2="$T/adopt-py"
mkdir -p "$A2"
printf 'fastapi\npytest>=8\n' > "$A2/requirements-dev.txt"
TC_STACK=fastapi TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A2" > /dev/null 2>&1
rd=$(cat "$A2/requirements-dev.txt")
has "pyright>=" "$rd" "adopt adds pyright to requirements-dev.txt"
has "pytest-cov>=" "$rd" "adopt adds pytest-cov"
has "lefthook>=" "$rd" "adopt adds lefthook"
check "1" "$(grep -c '^pytest>=8$' "$A2/requirements-dev.txt")" "adopt keeps the project's pytest line"
for pat in /dist/ .coverage coverage.xml htmlcov/; do check "1" "$(grep -cxF -- "$pat" "$A2/.gitignore")" "adopt adds $pat for fastapi"; done
before=$(cat "$A2/requirements-dev.txt")
TC_STACK=fastapi TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A2" > /dev/null 2>&1
check "$before" "$(cat "$A2/requirements-dev.txt")" "a second adopt leaves requirements-dev.txt as it was"
fi

if unit_on seq-typecheck-gate; then
# ---- hook stage placement: the type check gates the push, CI-only checks stay out of lefthook ----
# pre-commit holds no type check (pre-push verify runs it); the checks below run in CI only, so no lefthook stage may list them and gates.txt must give them no lefthook needle.
stage_cmds() { awk -v s="$2" '/^[a-z-]+:$/ { sec = $0; next } sec == s ":" && /^    [a-z-]+:$/ { sub(/^ +/, ""); sub(/:$/, ""); print }' "$1"; }
# run-verify.sh may hold exactly one || true, on the cleanup line that stops a finished part; any other || true would swallow a failure.
# shellcheck disable=SC2016
RV_STOP_LINE='  kill -TERM -- "-$1" 2> /dev/null || kill -TERM "$1" 2> /dev/null || true'
rv_swallows() { grep -qF '|| true' <<< "$(grep -vxF -- "$RV_STOP_LINE" "$1")" && echo yes || echo no; }
RVREAL="$SHARED/template/scripts/run-verify.sh"
check "no" "$(rv_swallows "$RVREAL")" "run-verify.sh holds no || true besides the cleanup line (control)"
# Probes: each mutant adds a || true that must be seen, including one on the same line as a kill -TERM. The sed programs hold a literal $ on purpose.
# shellcheck disable=SC2016
sed 's#^\( *\)wait "\$tpid" 2> /dev/null$#\1wait "$tpid" || true; kill -TERM 0 2> /dev/null || true#' "$RVREAL" > "$T/rv.escape"
check "yes" "$(rv_swallows "$T/rv.escape")" "probe: wait || true and kill -TERM on one line is caught"
# shellcheck disable=SC2016
sed 's#^\( *\)wait "\$tpid"$#\1wait "$tpid" || true#' "$RVREAL" > "$T/rv.wait"
check "yes" "$(rv_swallows "$T/rv.wait")" "probe: wait || true on the tests part is caught"
# shellcheck disable=SC2016
sed 's#^\( *\)stop_group "\$tpid"$#\1stop_group "$tpid" || true#' "$RVREAL" > "$T/rv.stop"
check "yes" "$(rv_swallows "$T/rv.stop")" "probe: stop_group || true is caught"
for st in ts py; do
  lh="$SHARED/template-$st/lefthook.yml"
  check "no" "$(grep -qx typecheck <<< "$(stage_cmds "$lh" pre-commit)" && echo yes || echo no)" "the $st pre-commit stage has no typecheck command"
  vcmd=$(awk '/^pre-push:/ { f = 1 } f && /^    verify:/ { v = 1; next } v && /^      run: / { sub(/^ +run: /, ""); print; exit }' "$lh")
  [[ -n "$vcmd" ]] || { check set empty "the $st pre-push verify command was found"; continue; }
  case "$st" in ts) want='pnpm run check' ;; py) want='pyright src/' ;; esac
  # The verify job hands the static checks to run-verify.sh, so the type check is read from that script and the job must run it.
  rv="$SHARED/template/scripts/run-verify.sh"
  check "yes" "$([[ "$vcmd" == *"run-verify.sh $st "* ]] && echo yes || echo no)" "the $st pre-push verify command runs run-verify.sh $st"
  check "yes" "$(grep -qF "$want" "$rv" && echo yes || echo no)" "the $st pre-push verify command runs the type check ($want)"
  check "no" "$([[ "$vcmd" == *'|| true'* ]] && echo yes || echo no)" "the $st pre-push verify command swallows no failure"
  check "no" "$(rv_swallows "$rv")" "the $st pre-push verify script swallows no failure"
  for moved in typecheck comment-hygiene workflow-lint dockerfile-lint supply-chain licences sbom bundle-size; do
    check "no" "$(grep -qx "$moved" <<< "$({ stage_cmds "$lh" pre-commit; stage_cmds "$lh" pre-push; })" && echo yes || echo no)" "the $st lefthook runs $moved in no stage (CI only; the CI templates test pins it there)"
  done
done
for g in supplychain workflows dockerfile licences sbom bundle; do
  check "-" "$(awk -F'|' -v g="$g" '$1 == g { print $2 }' "$SHARED/template/.claude/gates.txt")" "gates.txt gives $g no lefthook needle"
  check "yes" "$(awk -F'|' -v g="$g" '$1 == g && $3 != "-" { print "yes" }' "$SHARED/template/.claude/gates.txt")" "gates.txt keeps a CI needle for $g"
done
fi

if unit_on seq-shards; then
# ---- the shards split the units exactly, and a bad shard spec exits 2 ----
# partition_ok <script> <N>: the shards 1/N..N/N together list every unit once, and no unit twice.
partition_ok() {
  local sc=$1 n=$2 k all got want
  want=$(bash "$sc" --list | LC_ALL=C sort)
  got=""
  for k in $(seq 1 "$n"); do got="$got$(bash "$sc" --shard "$k/$n" --list 2> /dev/null)"$'\n'; done
  got=$(printf '%s' "$got" | grep . | LC_ALL=C sort)
  all=no; [[ -n "$want" && "$got" == "$want" ]] && all=yes
  printf '%s' "$all"
}
# every weight is a whole number of CPU seconds, at least 1: the partition sorts them as numbers
bad_w=""; for uw in $UNITS; do case "${uw#*:}" in "" | *[!0-9]* | 0*) bad_w="$bad_w $uw" ;; esac; done
check "" "$bad_w" "every UNITS weight is a whole number of CPU seconds, at least 1"
SELF="${BASH_SOURCE[0]}"
for n in 1 2 3 7 10 16; do
  check "yes" "$(partition_ok "$SELF" "$n")" "the $n shards together list every unit exactly once"
done
for bad in 0/10 11/10 a/b 3/0 3/ /3 -1/3 1/2/3 01/10 1/010 ""; do
  out=$(bash "$SELF" --shard "$bad" --list 2>&1; echo "rc=$?")
  has "rc=2" "$out" "shard spec [$bad] exits 2"
  has "seeded-adopt:" "$out" "shard spec [$bad] says why"
done
out=$(bash "$SELF" --shard 2>&1; echo "rc=$?")
has "rc=2" "$out" "--shard with no value exits 2"
out=$(bash "$SELF" --shard 1/3 --unit seq-files --list 2>&1; echo "rc=$?")
has "rc=2" "$out" "--shard with --unit exits 2"
out=$(bash "$SELF" --unit no-such-unit --list 2>&1; echo "rc=$?")
has "rc=2" "$out" "an unknown unit exits 2"
out=$(bash "$SELF" --unit "" --list 2>&1; echo "rc=$?")
has "rc=2" "$out" "an empty --unit exits 2, it does not select every unit"
out=$(bash "$SELF" --unit seq-files,seq-files --list 2>&1; echo "rc=$?")
has "rc=0" "$out" "control: a repeated --unit name lists fine"
check "1" "$(printf '%s\n' "$out" | grep -c '^seq-files$')" "a repeated --unit name selects the unit once, so the unit count matches"
# Revert probes: a copy whose selector double-books or drops a unit must fail the partition check above.
sed 's/if (m == K) printf/if (m == K || m == 1) printf/' "$SELF" > "$T/shard-dup.sh"
cmp -s "$SELF" "$T/shard-dup.sh" && check 0 1 "revert probe for a double-booked unit: the mutation applied"
check "no" "$(partition_ok "$T/shard-dup.sh" 3)" "revert probe: a unit in two shards fails the partition check"
sed 's/if (m == K) printf/if (m == K \&\& NR > 1) printf/' "$SELF" > "$T/shard-drop.sh"
cmp -s "$SELF" "$T/shard-drop.sh" && check 0 1 "revert probe for a dropped unit: the mutation applied"
check "no" "$(partition_ok "$T/shard-drop.sh" 3)" "revert probe: a unit in no shard fails the partition check"
fi

# Self-check: the run met every unit it was asked for, and each one in UNITS has a block.
want=$(printf '%s\n' "$SEL" | tr ' ' '\n' | grep -c .)
if [ "$want" != "$RAN" ]; then FAIL=$((FAIL + 1)); echo "FAIL: $RAN units ran but $want were selected"; fi
for u in $(printf '%s ' "$UNITS" | sed 's/:[0-9]*//g'); do
  case "$SEEN" in *" $u "*) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: unit $u is listed in UNITS but has no block" ;; esac
done
echo "seeded-adopt: $PASS passed, $FAIL failed ($RAN units)"
[ "$FAIL" -eq 0 ]
