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
# UNITS is name:weight; a shard takes units by longest weight first, so the shards stay even. The seq weights are wall seconds, the first-push weights are CPU seconds, which track wall time at two parallel jobs.
UNITS="seq-files:1 seq-paths-vite-react:3 seq-paths-fastapi:3 seq-paths-nestjs:3 seq-paths-nextjs:4 seq-budget:3 seq-manifest-hook:5 seq-routes-vite-react:17 seq-routes-fastapi:18 seq-routes-nestjs:16 seq-routes-nextjs:17 seq-mf-fail:6 seq-verify:14 seq-adopt:2 seq-typecheck-gate:1 seq-shards:3 s00:105 s01:5 s-raexcl:14 s02:7 s03:5 s04:10 s05:22 s06:18 s07:28 s08:69 s09:17 s10:22 s11:5 s12:62 s13:58 s14:33 s15:45 s16:71 s17:15 s18:58 s19:82 s20:90 s21:87 s22:93 facts:3 p-fastapi:252 p-ts-e-nextjs:91 p-ts-tj-nextjs:107 p-ts-pw-nextjs:104 p-ts-e-nestjs:128 p-ts-tj-nestjs:130 p-ts-pw-nestjs:146 p-ts-e-vite-react:124 p-ts-tj-vite-react:146 p-ts-pw-vite-react:141 p-ts-v:199 p-gates:106 p-legit-nextjs:150 p-legit-nestjs:123 p-legit-vite-react:156 p-legit-fastapi:141 p-mirror:268 p-byp-fastapi-lefthook:130 p-byp-fastapi-github:190 p-byp-fastapi-azure:133 p-byp-nextjs-lefthook:130 p-byp-nextjs-github:190 p-byp-nextjs-azure:133 p-names-fastapi:60 p-names-nextjs:60 tail-first-push:46 tail-nofp-proof:2 adopt-prescribed:40 adopt-first-push:300 adopt-first-push-proof:110"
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
# The revert-proof mutants of gate-ratchet.sh are written into $T; they source the readers file beside themselves.
cp "$TPL/gate-ratchet-readers.sh" "$T/gate-ratchet-readers.sh"; cp "$TPL/gate-ratchet.facts" "$T/gate-ratchet.facts"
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
  unit_on "seq-routes-$st" || continue
  scaffold "$st" "$T/sp-$st"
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
# .prettierignore: a TS adopt lists the seeded files prettier must not reformat, keeps the project's lines and is idempotent.
AP="$T/adopt-prettier"
mkdir -p "$AP"
printf 'dist\nown-line' > "$AP/.prettierignore"
TC_STACK=nextjs TC_PART=adopt bash "$SHARED/tc-copy.sh" "$AP" > /dev/null 2>&1
pi=$(cat "$AP/.prettierignore")
has "own-line" "$pi" "adopt keeps the project's own .prettierignore line"
for pat in .claude lefthook.yml .github/ .gitleaks.toml scripts/check-comments.mjs scripts/eslint-effective.mjs; do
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
check '{"dependencies":{"jscpd":"4.0.0"}}' "$(cat "$AJ/own/package.json")" "adopt keeps a jscpd version the project already declares"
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
for pat in .coverage coverage.xml htmlcov/; do check "1" "$(grep -cxF -- "$pat" "$A2/.gitignore")" "adopt adds $pat for fastapi"; done
before=$(cat "$A2/requirements-dev.txt")
TC_STACK=fastapi TC_PART=adopt bash "$SHARED/tc-copy.sh" "$A2" > /dev/null 2>&1
check "$before" "$(cat "$A2/requirements-dev.txt")" "a second adopt leaves requirements-dev.txt as it was"
fi

if unit_on seq-typecheck-gate; then
# ---- hook stage placement: the type check gates the push, CI-only checks stay out of lefthook ----
# pre-commit holds no type check (pre-push verify runs it); the checks below run in CI only, so no lefthook stage may list them and gates.txt must give them no lefthook needle.
stage_cmds() { awk -v s="$2" '/^[a-z-]+:$/ { sec = $0; next } sec == s ":" && /^    [a-z-]+:$/ { sub(/^ +/, ""); sub(/:$/, ""); print }' "$1"; }
for st in ts py; do
  lh="$SHARED/template-$st/lefthook.yml"
  check "no" "$(stage_cmds "$lh" pre-commit | grep -qx typecheck && echo yes || echo no)" "the $st pre-commit stage has no typecheck command"
  vcmd=$(awk '/^pre-push:/ { f = 1 } f && /^    verify:/ { v = 1; next } v && /^      run: / { sub(/^ +run: /, ""); print; exit }' "$lh")
  [[ -n "$vcmd" ]] || { check set empty "the $st pre-push verify command was found"; continue; }
  case "$st" in ts) want='pnpm run check' ;; py) want='pyright src/' ;; esac
  check "yes" "$([[ "$vcmd" == *"$want"* ]] && echo yes || echo no)" "the $st pre-push verify command runs the type check ($want)"
  check "no" "$([[ "$vcmd" == *'|| true'* ]] && echo yes || echo no)" "the $st pre-push verify command swallows no failure"
  for moved in typecheck comment-hygiene workflow-lint dockerfile-lint supply-chain licences sbom bundle-size; do
    check "no" "$({ stage_cmds "$lh" pre-commit; stage_cmds "$lh" pre-push; } | grep -qx "$moved" && echo yes || echo no)" "the $st lefthook runs $moved in no stage (CI only; the CI templates test pins it there)"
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

# ---- first push: no base branch (defect 10) ----
# nb_scaffold <stack> <ci> <dir>: the scaffold with the given CI host, committed once on a repo that has no remote.
nb_scaffold() {
  local st=$1 ci=$2 p=$3 part c="$T/scaf-cache/$1-$2"
  mkdir -p "$p"
  if [ -d "$c" ]; then cp -R "$c/." "$p"; return 0; fi
  for part in stack base agents settings; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: nb scaffold $st part $part"; }; done
  TC_STACK=$st TC_PART=ci TC_CI=$ci bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: nb scaffold $st part ci"; }
  for part in late manifest tail; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: nb scaffold $st part $part"; }; done
  # Finish refuses a placeholder, so fill-in lines are deleted and the title is set.
  for part in docs/CONSTITUTION.md FUTURE.md docs/harness.md; do
    if [ -f "$p/$part" ]; then grep -v '\[Fill in' "$p/$part" | sed 's/__TC_PROJECT_TITLE__/Probe/g' > "$p/$part.new"; mv "$p/$part.new" "$p/$part"; fi
  done
  TC_STACK=$st TC_PART=finish bash "$SHARED/tc-copy.sh" "$p" > /dev/null 2>&1 || { FAIL=$((FAIL + 1)); echo "FAIL: nb scaffold $st part finish"; }
  cache_put "$p" "$c"
}
# A failed scaffold step must raise FAIL in both scaffold helpers: with a copy script that does not exist every step fails, and a real run is the clean control.
if unit_any seq-shards; then
  SAVED_SHARED=$SHARED; SAVED_FAIL=$FAIL
  SHARED="$T/no-such-shared"; FAIL=0; scaffold fastapi "$T/probe-sc-bad" > /dev/null; got_sc=$FAIL
  FAIL=0; nb_scaffold fastapi probe "$T/probe-nb-bad" > /dev/null; got_nb=$FAIL
  SHARED=$SAVED_SHARED
  FAIL=0; scaffold fastapi "$T/probe-sc-ok" > /dev/null; got_ok=$FAIL; FAIL=$SAVED_FAIL
  check "yes" "$([ "$got_sc" -gt 0 ] && echo yes || echo no)" "a failed scaffold step raises FAIL in scaffold()"
  check "yes" "$([ "$got_nb" -gt 0 ] && echo yes || echo no)" "a failed scaffold step raises FAIL in nb_scaffold()"
  check "0" "$got_ok" "control: a real scaffold raises no FAIL"
fi
nb_commit() { # nb_commit <dir> [message]: a first commit in a new repository
  git -C "$1" init -q -b main
  git_ "$1" add -A
  git_ "$1" commit -q -m "${2:-first}"
}
# nb_run <dir>: sets OUT and EC from the auto ratchet in a repository without a base.
nb_run() { OUT=$(cd "$1" && clean bash "$TPL/gate-ratchet.sh" auto 2>&1); EC=$?; }
NB="$T/nb"
mkdir -p "$NB"
# legitimate project edits pass, bypasses fail. fpc <name> <stack> <ci>: a committed scaffold; fpe <dir> <want> <description>: run and check the exit code.
fpe() { nb_run "$1"; check "$2" "$EC" "first push: $3 ($OUT)"; }
fps() { # fps <name> <stack> <ci>: scaffold dir $NB/<name>, not yet committed
  d="$NB/$1"; nb_scaffold "$2" "$3" "$d"
}
# project-owned gate configs are held to the seeded floors.
fpw() { # fpw <name> <stack> <file> <sed expr> <description>
  fps "$1" "$2" github; sed -i.bak "$4" "$d/$3"; rm -f "$d/$3.bak"; nb_commit "$d"; fpe "$d" 1 "$5"
}
# A first push judges each project-owned config against the full seeded facts of its stack, with the same fact reader and compare as the merge-base path.
# ed <dir> <file> <old> <new>: replaces the first <old> in <file> with <new> (the test fails when <old> is absent). fpm <name> <stack> <want> <description> <file> <old> <new>: scaffold, edit, commit, run.
ed() {
  python3 - "$1/$2" "$3" "$4" <<'PY'
import sys
p, o, n = sys.argv[1:4]
s = open(p).read()
if o not in s:
    sys.exit("edit target not found: " + o)
open(p, "w").write(s.replace(o, n, 1))
PY
}
fpm() {
  local why
  fps "$1" "$2" github
  if ! why=$(ed "$d" "$5" "$6" "$7" 2>&1); then FAIL=$((FAIL + 1)); echo "FAIL: $4: $why"; return; fi
  nb_commit "$d"; fpe "$d" "$3" "$4"
}
# fpz <name> <stack> <ci> <want> <description> <file> <old> <new>: like fpm for any CI host.
fpz() {
  local why
  fps "$1" "$2" "$3"
  if ! why=$(ed "$d" "$6" "$7" "$8" 2>&1); then FAIL=$((FAIL + 1)); echo "FAIL: $5: $why"; return; fi
  nb_commit "$d"; fpe "$d" "$4" "$5"
}
# fpn <ratchet copy> <description>: runs a copy of the ratchet on $d; the edit must pass there, which proves the whole-file check is what refuses it.
fpn() { (cd "$d" && clean bash "$1" auto > "$T/fpn.$(basename "$d").out" 2>&1); EC=$?; check 0 "$EC" "first push whole-file revert proof: $2 passes without the whole-file check ($(head -c 200 "$T/fpn.$(basename "$d").out"))"; }
# A copy of the ratchet with the whole-file check of the gate wiring files switched off, for the revert proofs.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-nowhole.sh" <<'PYEND'
import sys
s = open(sys.argv[1]).read()
a = "fp_struct() {\n"
assert a in s
open(sys.argv[2], "w").write(s.replace(a, a + "  return 0\n", 1))
PYEND
# The copy sources lib.sh beside itself, so $T needs its own copy (a missing one fails closed, exit 2).
cp "$SHARED/template/scripts/lib.sh" "$T/lib.sh"
if unit_on s00; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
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
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s00" 2>&1 &
fi
if unit_on s01; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Attack a: a weakened gate file on the first push.
d="$NB/a"; nb_scaffold fastapi github "$d"; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push attack a: a weakened gate file fails ($OUT)"
has "WEAKENED" "$OUT" "first push attack a: reports WEAKENED"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s01" 2>&1 &
fi
if unit_on s-raexcl; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# An adopted project keeps the release-age exemptions it had at adoption: the entries sit in pnpm-workspace.yaml and in .claude/release-age-exclude.txt, and the adopt step re-hashes the manifest (finish). That first push must pass; an entry missing from the list, or a wildcard, must not.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-noraexcl.sh" <<'PYEND'
import sys
s = open(sys.argv[1]).read()
a = 'if [ "$kind" = pnpmws ] && [ -z "$tag" ]; then fp_release_age_allowed "$pre"; fi'
assert a in s
open(sys.argv[2], "w").write(s.replace(a, ":", 1))
PYEND
for st in nestjs nextjs vite-react; do
  d="$NB/ra-$st"; nb_scaffold "$st" github "$d"
  printf 'minimumReleaseAgeExclude:\n  - left-pad\n  - "@scope/pkg@1.2.3"\n' >> "$d/pnpm-workspace.yaml"
  printf 'left-pad\n@scope/pkg@1.2.3\n' >> "$d/.claude/release-age-exclude.txt"
  (cd "$d" && TC_STACK=$st TC_PART=finish bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1)
  nb_commit "$d"; nb_run "$d"
  check 0 "$EC" "first push: an adopted $st project with listed release-age entries passes ($OUT)"
  (cd "$d" && clean bash "$T/ratchet-noraexcl.sh" auto > "$T/ra-rev-$st.out" 2>&1); check 1 "$?" "first push revert proof: $st fails without the release-age allowance ($(head -c 200 "$T/ra-rev-$st.out"))"
  d="$NB/ra-un-$st"; nb_scaffold "$st" github "$d"
  printf 'minimumReleaseAgeExclude:\n  - left-pad\n  - evil\n' >> "$d/pnpm-workspace.yaml"
  printf 'left-pad\n' >> "$d/.claude/release-age-exclude.txt"
  (cd "$d" && TC_STACK=$st TC_PART=finish bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1)
  nb_commit "$d"; nb_run "$d"
  check 1 "$EC" "first push: $st with an entry missing from the list fails ($OUT)"
  d="$NB/ra-wc-$st"; nb_scaffold "$st" github "$d"
  printf 'minimumReleaseAgeExclude:\n  - "@scope/*"\n' >> "$d/pnpm-workspace.yaml"
  printf '@scope/*\n' >> "$d/.claude/release-age-exclude.txt"
  (cd "$d" && TC_STACK=$st TC_PART=finish bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1)
  nb_commit "$d"; nb_run "$d"
  check 1 "$EC" "first push: $st with a wildcard entry, even listed, fails ($OUT)"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s-raexcl" 2>&1 &
fi
if unit_on s02; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Attack b: weakened file, then the manifest regenerated to match. Anchored to the root commit when there is history.
d="$NB/b"; nb_scaffold fastapi github "$d"; nb_commit "$d"
printf '# weakened\n' >> "$d/.claude/gates.txt"
(cd "$d" && TC_STACK=fastapi TC_PART=finish bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1); (cd "$d" && bash .claude/regen-harness.sh > /dev/null 2>&1)
git_ "$d" add -A; git_ "$d" commit -q -m "weaken and rehash"; nb_run "$d"
check 1 "$EC" "first push attack b: weakened files with a matching manifest fail against the root commit ($OUT)"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s02" 2>&1 &
fi
if unit_on s03; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Attack c: manifest or reader deleted.
d="$NB/c1"; nb_scaffold fastapi github "$d"; rm -f "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push attack c: a deleted manifest fails ($OUT)"
d="$NB/c2"; nb_scaffold fastapi github "$d"; rm -f "$d/scripts/seeded-files.sh"; nb_commit "$d"; nb_run "$d"
check 1 "$EC" "first push attack c: a deleted reader fails ($OUT)"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s03" 2>&1 &
fi
if unit_on s04; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Attack d: malformed, CRLF, empty manifest is unreadable and not waivable.
d="$NB/d1"; nb_scaffold fastapi github "$d"; : > "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 2 "$EC" "first push attack d: an empty manifest is unreadable ($OUT)"
d="$NB/d2"; nb_scaffold fastapi github "$d"; printf '{ not json\n' > "$d/.claude/harness.json"; nb_commit "$d"; nb_run "$d"
check 2 "$EC" "first push attack d: a malformed manifest is unreadable ($OUT)"
d="$NB/d3"; nb_scaffold fastapi github "$d"; sed -i.bak 's/$/\r/' "$d/.claude/harness.json"; rm -f "$d/.claude/harness.json.bak"; nb_commit "$d"; nb_run "$d"
check 0 "$EC" "first push attack d: a CRLF manifest is read with its carriage returns stripped and the untouched harness passes ($OUT)"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s04" 2>&1 &
fi
if unit_on s05; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Attack e: fake no-base states.
d="$NB/e1"; nb_scaffold fastapi github "$d"; nb_commit "$d"; git -C "$d" update-ref refs/remotes/origin/main HEAD; nb_run "$d"
check 0 "$EC" "first push attack e: a ref naming HEAD itself is the base and shows no change ($OUT)"
d="$NB/e2"; nb_scaffold fastapi github "$d"; nb_commit "$d"; git -C "$d" update-ref refs/remotes/upstream/main HEAD; nb_run "$d"
check 2 "$EC" "first push attack e: a remote-tracking ref under another name is refused, not skipped ($OUT)"
d="$NB/e3"; nb_scaffold fastapi github "$d"; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"; touch "$d/.git/shallow"; nb_run "$d"
check 2 "$EC" "first push attack e: a shallow clone is refused ($OUT)"
d="$NB/e4"; nb_scaffold fastapi github "$d"; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"; (cd "$d" && clean env TC_BASE=none GITHUB_BASE_REF=none bash "$TPL/gate-ratchet.sh" auto > "$T/e4.out" 2>&1); EC=$?
check 1 "$EC" "first push attack e: an environment variable naming a base changes nothing ($(cat "$T/e4.out"))"
d="$NB/e5"; nb_scaffold fastapi github "$d"; nb_commit "$d"; git -C "$d" checkout -q --orphan orphan; git_ "$d" commit -q -m orphan; printf '# weakened\n' >> "$d/.claude/gates.txt"; git_ "$d" add -A; git_ "$d" commit -q -m weak; nb_run "$d"
check 1 "$EC" "first push attack e: an orphan branch is judged against its root commit ($OUT)"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s05" 2>&1 &
fi
if unit_on s06; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Attack f: an extra file that changes gate behaviour.
for f in .lefthook/extra.yml lefthook-local.yml .eslintrc.json; do
  d="$NB/f"; rm -rf "$d"; nb_scaffold nestjs github "$d"; mkdir -p "$d/$(dirname "$f")"; printf 'x: 1\n' > "$d/$f"; nb_commit "$d"; nb_run "$d"
  check 1 "$EC" "first push attack f: the extra file $f fails ($OUT)"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s06" 2>&1 &
fi
if unit_on s07; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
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
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s07" 2>&1 &
fi
if unit_on s08; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Controls: a second app commit, an AGENTS.md note, an extra CI job and an extra lefthook command all pass.
for st in fastapi nextjs; do
  fps "k1$st" "$st" github; nb_commit "$d"; mkdir -p "$d/src"; printf 'x = 1\n' > "$d/src/more.txt"; git_ "$d" add -A; git_ "$d" commit -q -m app2; fpe "$d" 0 "$st: scaffold plus a second app commit passes"
  fps "k2$st" "$st" github; printf '\nProject note: we deploy on Fridays.\n' >> "$d/AGENTS.md"; nb_commit "$d"; fpe "$d" 0 "$st: a note in AGENTS.md passes"
  fps "k2m$st" "$st" github; nb_commit "$d"; printf '\nProject note.\n' >> "$d/AGENTS.md"; git_ "$d" add -A; git_ "$d" commit -q -m note; fpe "$d" 0 "$st: a note in AGENTS.md after the first commit passes"
  fps "k3$st" "$st" github; printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/.github/workflows/ci.yml"; nb_commit "$d"; fpe "$d" 1 "$st: an extra CI job is refused on a first push"
  fps "k4$st" "$st" github; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"; nb_commit "$d"; fpe "$d" 1 "$st: an extra lefthook command is refused on a first push"
done
fps k5 fastapi azure; printf '\n  - job: extra\n    steps:\n      - script: echo extra\n' >> "$d/azure-pipelines.yml"; nb_commit "$d"; fpe "$d" 1 "azure: an extra job is refused on a first push"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s08" 2>&1 &
fi
if unit_on s09; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
fpw w1 fastapi pyproject.toml 's/fail_under = [0-9]*/fail_under = 0/' "fail_under = 0 fails"
fpw w2 fastapi pyproject.toml 's/max-args = [0-9]*/max-args = 99/' "a raised ruff max-args limit fails"
fpw w3 fastapi pyproject.toml 's/max-complexity = [0-9]*/max-complexity = 99/' "a raised ruff complexity limit fails"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s09" 2>&1 &
fi
if unit_on s10; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
pyn=0
for pyf in "ruff.toml:line-length = 200" "pytest.ini:[pytest]" ".coveragerc:[run]" "tox.ini:[tox]" "setup.cfg:[tool:pytest]"; do
  pyn=$((pyn + 1)); fps "w4$pyn" fastapi github; printf '%s\n' "${pyf#*:}" > "$d/${pyf%%:*}"; nb_commit "$d"; fpe "$d" 1 "a new ${pyf%%:*} that a Python tool reads instead of pyproject.toml fails"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s10" 2>&1 &
fi
if unit_on s11; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
if [ -f "$NB/k1fastapi/pyrightconfig.json" ]; then :; fi
d="$NB/w5"; nb_scaffold fastapi github "$d"; pyr=$(cd "$d" && grep -l 'typeCheckingMode' pyrightconfig.json pyproject.toml 2>/dev/null | head -1)
sed -i.bak 's/typeCheckingMode"\{0,1\} *[:=] *"[a-z]*"/typeCheckingMode = "off"/; s/"typeCheckingMode": *"[a-z]*"/"typeCheckingMode": "off"/' "$d/$pyr"; rm -f "$d/$pyr.bak"; nb_commit "$d"; fpe "$d" 1 "pyright typeCheckingMode off fails"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s11" 2>&1 &
fi
if unit_on s12; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
for st in nestjs nextjs vite-react; do
  fps "w6$st" "$st" github; sed -i.bak 's/"strict": *true/"strict": false/' "$d/tsconfig.json"; rm -f "$d/tsconfig.json.bak"; nb_commit "$d"; fpe "$d" 1 "$st: tsconfig strict false fails"
  fps "w7$st" "$st" github; printf '{ "root": true }\n' > "$d/.eslintrc.json"; nb_commit "$d"; fpe "$d" 1 "$st: a new .eslintrc.json fails"
  fps "w8$st" "$st" github; printf 'export default {};\n' > "$d/vitest.workspace.ts"; nb_commit "$d"; fpe "$d" 1 "$st: a vitest workspace file fails"
  fps "w9$st" "$st" github; printf '{}\n' > "$d/jscpd.json"; nb_commit "$d"; fpe "$d" 1 "$st: a second jscpd config fails"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s12" 2>&1 &
fi
if unit_on s13; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Clean controls: an untouched scaffold and the edits a project legitimately makes pass on every stack.
for st in fastapi nestjs nextjs vite-react; do
  fps "mc$st" "$st" github; nb_commit "$d"; fpe "$d" 0 "$st: the untouched scaffold passes the seeded-facts compare"
  fps "ml$st" "$st" github; printf '# Readme\n' > "$d/README.md"; printf 'node_modules\n' >> "$d/.gitignore"; mkdir -p "$d/src"; printf 'x\n' > "$d/src/new.txt"; printf '#!/usr/bin/env bash\necho hi\n' > "$d/scripts/check-extra.sh"; nb_commit "$d"; fpe "$d" 0 "$st: readme, .gitignore, source, an extra scripts/check-*.sh pass"
  fps "mx$st" "$st" github; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"; printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/.github/workflows/ci.yml"; nb_commit "$d"; fpe "$d" 1 "$st: an extra hook and CI job wait for a later push"
done
fpm ml1 fastapi 0 "fastapi: an extra pyproject table passes" pyproject.toml $'[tool.ruff]\n' $'[tool.mypy]\nstrict = true\n\n[tool.ruff]\n'
for st in nestjs nextjs vite-react; do
  fps "ml3$st" "$st" github; python3 - "$d/package.json" <<'PY'
import json, sys
p = sys.argv[1]
j = json.load(open(p))
j.setdefault("dependencies", {})["left-pad"] = "1.3.0"
j["scripts"]["docs"] = "echo docs"
open(p, "w").write(json.dumps(j, indent=2) + "\n")
PY
  nb_commit "$d"; fpe "$d" 0 "$st: json-rewritten package.json with a dependency and a docs script passes"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s13" 2>&1 &
fi
if unit_on s14; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Failing probes, fastapi: each weakens one thing the seeded config sets.
fpm mf1 fastapi 1 "fastapi: ruff select narrowed to E fails" pyproject.toml $'select = [\n' $'select = ["E"]\nxselect = [\n'
fpm mf2 fastapi 1 "fastapi: ruff ignore = ALL fails" pyproject.toml $'[tool.ruff.lint]\n' $'[tool.ruff.lint]\nignore = ["ALL"]\n'
fpm mf3 fastapi 1 "fastapi: coverage omit src/* fails" pyproject.toml $'[tool.coverage.report]\n' $'[tool.coverage.run]\nomit = ["src/*"]\n\n[tool.coverage.report]\n'
fpm mf4 fastapi 1 "fastapi: coverage exclude_lines .* fails" pyproject.toml $'[tool.coverage.report]\n' $'[tool.coverage.report]\nexclude_lines = [".*"]\n'
fpm mf5 fastapi 1 "fastapi: pytest addopts with -k and --ignore fails" pyproject.toml 'addopts = [' 'addopts = ["-k", "nothing", "--ignore=test", '
fpm mf6 fastapi 1 "fastapi: pyrightconfig ignore src fails" pyrightconfig.json $'{\n' $'{\n  "ignore": ["src"],\n'
fpm mf7 fastapi 1 "fastapi: pyrightconfig reportMissingImports none fails" pyrightconfig.json $'{\n' $'{\n  "reportMissingImports": "none",\n'
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s14" 2>&1 &
fi
if unit_on s15; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# Failing probes, nextjs: the project-owned config set.
fpm mn1 nextjs 1 "nextjs: eslint rules switched off in a prepended block fail" eslint.config.mjs $'  {\n' $'  { rules: { "@typescript-eslint/no-explicit-any": "off", "sonarjs/no-commented-code": "off" } },\n  {\n'
fpm mn2 nextjs 1 "nextjs: eslint ignores src/** fails" eslint.config.mjs $'  {\n' $'  { ignores: ["src/**"] },\n  {\n'
fpm mn3 nextjs 1 "nextjs: tsconfig exclude src fails" tsconfig.json '"exclude": ["node_modules"]' '"exclude": ["src", "node_modules"]'
fpm mn4 nextjs 1 "nextjs: vitest coverage exclude src/** fails" vitest.config.ts "'src/components/ui/**'," "'src/components/ui/**', 'src/**',"
fpm mn5 nextjs 1 "nextjs: vitest thresholds branches 0 and skipFull fails" vitest.config.ts 'thresholds: { lines: 80 },' 'thresholds: { lines: 80, branches: 0 }, skipFull: true,'
fpm mn6 nextjs 1 "nextjs: .jscpd.json ignore **/* fails" .jscpd.json '"dist/**"' '"**/*", "dist/**"'
fpm mn7 nextjs 1 "nextjs: package.json test:ci that skips coverage fails" package.json '"test:ci": "vitest run --coverage"' '"test:ci": "echo skip --coverage"'
fpm mn8 nextjs 1 "nextjs: package.json lint replaced by echo fails" package.json '"lint": "eslint . --cache"' '"lint": "echo ok"'
fpm mn9 nextjs 1 "nextjs: pnpm-workspace allowBuilds gains evil fails" pnpm-workspace.yaml $'allowBuilds:\n' $'allowBuilds:\n  evil: true\n'
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s15" 2>&1 &
fi
if unit_on s16; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# The same classes on the other TypeScript stacks, with that stack's own files.
fpm mt1 nestjs 1 "nestjs: tsconfig exclude src fails" tsconfig.json $'{\n' $'{\n  "exclude": ["src"],\n'
fpm mt2 nestjs 1 "nestjs: vitest coverage exclude src/** fails" vitest.config.mts "exclude: ['**/*.{test,spec}.ts', '**/*.d.ts']" "exclude: ['**/*.{test,spec}.ts', '**/*.d.ts', 'src/**']"
fpm mt3 nestjs 1 "nestjs: vitest coverage threshold 0 fails" vitest.config.mts 'thresholds: { lines: 80 }' 'thresholds: { lines: 0 }'
fpm mt4 nestjs 1 "nestjs: package.json test:ci without --coverage fails" package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run"'
fpm mt5 nestjs 1 "nestjs: eslint ignores src/** fails" eslint.config.mjs $'  {\n' $'  { ignores: ["src/**"] },\n  {\n'
fpm mt6 nestjs 1 "nestjs: pnpm-workspace allowBuilds gains evil fails" pnpm-workspace.yaml $'allowBuilds:\n' $'allowBuilds:\n  evil: true\n'
fpm mt7 vite-react 1 "vite-react: tsconfig exclude src fails" tsconfig.json $'{\n' $'{\n  "exclude": ["src"],\n'
fpm mt8 vite-react 1 "vite-react: vite.config coverage exclude src/** fails" vite.config.ts "'src/components/ui/**'," "'src/components/ui/**', 'src/**',"
fpm mt9 vite-react 1 "vite-react: vite.config thresholds 0 fails" vite.config.ts 'thresholds: { lines: 80 }' 'thresholds: { lines: 0 }'
fpm mt10 vite-react 1 "vite-react: package.json test:ci without --coverage fails" package.json '"test:ci": "vitest --run --coverage --reporter=dot"' '"test:ci": "vitest --run --reporter=dot"'
fpm mt11 vite-react 1 "vite-react: package.json lint replaced by echo fails" package.json '"lint": "eslint . --cache"' '"lint": "echo ok"'
fpm mt12 vite-react 1 "vite-react: .jscpd.json threshold raised fails" .jscpd.json '"threshold": 3' '"threshold": 90'
fpm mt13 vite-react 1 "vite-react: eslint rule switched off in a prepended block fails" eslint.config.mjs $'  {\n' $'  { rules: { "no-debugger": "off" } },\n  {\n'
fpm mt14 vite-react 1 "vite-react: pnpm-workspace minimumReleaseAge lowered fails" pnpm-workspace.yaml 'minimumReleaseAge: 10080' 'minimumReleaseAge: 0'
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s16" 2>&1 &
fi
if unit_on s17; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# CRLF project-owned configs read like LF ones.
for st in fastapi nextjs; do
  fps "cr$st" "$st" github; f=pyproject.toml; [ "$st" = nextjs ] && f=package.json; sed -i.bak 's/$/\r/' "$d/$f"; rm -f "$d/$f.bak"; nb_commit "$d"; fpe "$d" 0 "$st: a CRLF $f passes"
done
fps cr3 fastapi github; sed -i.bak 's/$/\r/' "$d/pyproject.toml"; rm -f "$d/pyproject.toml.bak"; ed "$d" pyproject.toml 'fail_under = 80' 'fail_under = 0'; nb_commit "$d"; fpe "$d" 1 "fastapi: a CRLF pyproject.toml with fail_under 0 still fails"
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s17" 2>&1 &
fi
if unit_on s18; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# a gate must stay in its seeded form (a bash command, nothing chained, piped or echoed) and no key around it may switch it off.
GH='.github/workflows/ci.yml'
fpm ms1 fastapi 1 "fastapi: lefthook ratchet command with || true fails" lefthook.yml 'run: bash scripts/gate-ratchet.sh auto' 'run: bash scripts/gate-ratchet.sh auto || true'
fpm ms2 nextjs 1 "nextjs: lefthook ratchet command turned into an echo fails" lefthook.yml 'run: bash scripts/gate-ratchet.sh auto' 'run: echo bash scripts/gate-ratchet.sh auto'
fpm ms3 fastapi 1 "fastapi: skip: true under the lefthook ratchet command fails" lefthook.yml $'    gate-ratchet:\n' $'    gate-ratchet:\n      skip: true\n'
fpm ms4 nextjs 1 "nextjs: skip: [push] under pre-push fails" lefthook.yml $'pre-push:\n' $'pre-push:\n  skip: [push]\n'
fpm ms5 fastapi 1 "fastapi: lefthook gitleaks command with || true fails" lefthook.yml '--no-banner -v; else echo' '--no-banner -v || true; else echo'
fpm ms6 fastapi 1 "fastapi: CI ratchet command with || true fails" "$GH" "bash .claude/ci-gates.sh ratchet \"\$BASE_REF\"" "bash .claude/ci-gates.sh ratchet \"\$BASE_REF\" || true"
fpm ms7 nextjs 1 "nextjs: CI ratchet command turned into an echo fails" "$GH" "bash .claude/ci-gates.sh ratchet \"\$BASE_REF\"" "echo bash .claude/ci-gates.sh ratchet \"\$BASE_REF\""
fpm ms8 nextjs 1 "nextjs: continue-on-error on the CI ratchet job fails" "$GH" $'  gate-ratchet:\n' $'  gate-ratchet:\n    continue-on-error: true\n'
fpm ms9 fastapi 1 "fastapi: if: false on the CI ratchet job fails" "$GH" $'  gate-ratchet:\n    if: github.event_name == \'pull_request\'\n' $'  gate-ratchet:\n    if: false\n'
fpm ms10 vite-react 1 "vite-react: piped CI ratchet command fails" "$GH" "bash .claude/ci-gates.sh ratchet \"\$BASE_REF\"" "bash .claude/ci-gates.sh ratchet \"\$BASE_REF\" | cat"
fps ms11 fastapi github; printf '\n    extra-hook:\n      skip: true\n      run: echo extra\n' >> "$d/lefthook.yml"; printf '\n  extra-job:\n    if: false\n    continue-on-error: true\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/$GH"; nb_commit "$d"; fpe "$d" 1 "fastapi: skip, if and continue-on-error on extra hooks and jobs are refused"

echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s18" 2>&1 &
fi
if unit_on s19; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
# a first push holds every seeded lefthook command and CI step line, not only the gates.txt gates (now the whole-file rule of fp_struct).
LH=lefthook.yml; GH=.github/workflows/ci.yml; AZ=azure-pipelines.yml
FV="run: '[ -f .venv/bin/activate ] && . .venv/bin/activate; d=\$(bash scripts/py-test-dirs.sh) || exit 1; bash scripts/gate-baselined.sh lint -- ruff check src/ \$d && bash scripts/gate-baselined.sh types -- python -I -m pyright src/ && bash scripts/check-affected-tests.sh py {1}'"
fpz q1 fastapi github 1 "fastapi: lefthook verify command replaced with true fails" "$LH" "$FV" 'run: true'
OUTQ=$OUT
has "commit the scaffold first, then make this change in a later commit and apply the allow-gate-change step" "$OUTQ" "first push: the Fix line says to commit the scaffold first"
fpn "$T/ratchet-nowhole.sh" "fastapi lefthook verify replaced with true"
fpz q2 fastapi github 1 "fastapi: lefthook verify without ruff check fails" "$LH" "lint -- ruff check src/ \$d && bash scripts/gate-baselined.sh types" 'types'
fpz q3 fastapi github 1 "fastapi: lefthook verify without pytest fails" "$LH" " && bash scripts/check-affected-tests.sh py {1}'" "'"
fpz q4 fastapi github 1 "fastapi: lefthook verify hook renamed fails" "$LH" $'    verify:\n' $'    verify-x:\n'
fpz q5 fastapi github 1 "fastapi: skip: true under the lefthook verify hook fails" "$LH" $'    verify:\n' $'    verify:\n      skip: true\n'
fpz q6 fastapi github 1 "fastapi: CI pytest step replaced with true fails" "$GH" "run: set -e; d=\$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo \"\$d\"); if [ \"\${#t[@]}\" -eq 0 ]; then exit 1; fi; python -m pytest \"\${t[@]}\" --cov=src --cov-report=xml -q" 'run: true'
fpn "$T/ratchet-nowhole.sh" "fastapi CI pytest step replaced with true"
fpz q7 fastapi github 1 "fastapi: CI pyright step replaced with true fails" "$GH" '- run: bash scripts/gate-baselined.sh types -- python -I -m pyright src/' '- run: true'
fpz q8 fastapi github 1 "fastapi: CI lint step replaced with true fails" "$GH" "- run: set -e; d=\$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo \"\$d\"); if [ \"\${#t[@]}\" -eq 0 ]; then exit 1; fi; bash scripts/gate-baselined.sh lint -- ruff check src/ \"\${t[@]}\" && ruff format --check src/ \"\${t[@]}\"" '- run: true'
fpz q9 fastapi github 1 "fastapi: if: false on the CI pytest step fails" "$GH" $'      - name: Tests (serial; pytest-cov writes coverage.xml)\n' $'      - name: Tests (serial; pytest-cov writes coverage.xml)\n        if: false\n'
fpz q10 fastapi azure 1 "fastapi azure: pytest step replaced with true fails" "$AZ" "- bash: set -e; d=\$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo \"\$d\"); if [ \"\${#t[@]}\" -eq 0 ]; then exit 1; fi; python -m pytest \"\${t[@]}\" --cov=src --cov-report=xml -q" '- bash: true'
fpn "$T/ratchet-nowhole.sh" "fastapi azure pytest step replaced with true"
fpz q11 fastapi azure 1 "fastapi azure: pyright step replaced with true fails" "$AZ" '- bash: bash scripts/gate-baselined.sh types -- python -I -m pyright src/' '- bash: true'
fpz q12 fastapi azure 1 "fastapi azure: lint step replaced with true fails" "$AZ" "- bash: set -e; d=\$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo \"\$d\"); if [ \"\${#t[@]}\" -eq 0 ]; then exit 1; fi; bash scripts/gate-baselined.sh lint -- ruff check src/ \"\${t[@]}\" && ruff format --check src/ \"\${t[@]}\"" '- bash: true'
for ci in github azure; do
  fps "qc$ci" fastapi "$ci"; nb_commit "$d"; fpe "$d" 0 "fastapi $ci: the untouched scaffold passes the whole-file check"
  fps "qx$ci" fastapi "$ci"; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"
  if [ "$ci" = github ]; then printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/$GH"; else printf '\n  - bash: echo extra\n' >> "$d/$AZ"; fi
  nb_commit "$d"; fpe "$d" 1 "fastapi $ci: an extra hook and an extra CI job or step are refused (gate wiring files must be untouched)"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s19" 2>&1 &
fi
if unit_on s20; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
LH=lefthook.yml; GH=.github/workflows/ci.yml; AZ=azure-pipelines.yml
fpz t01 nextjs github 1 "nextjs: lefthook verify command replaced with true fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: true'
fpn "$T/ratchet-nowhole.sh" "nextjs lefthook verify replaced with true"
fpz t02 nextjs github 1 "nextjs: lefthook verify without the test script fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: pnpm run check'
fpz t03 nextjs github 1 "nextjs: lefthook verify without check fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: bash scripts/check-affected-tests.sh ts'
fpz t04 nextjs github 1 "nextjs: lefthook verify hook renamed fails" "$LH" $'    verify:\n' $'    verify-x:\n'
fpz t05 nextjs github 1 "nextjs: CI check step replaced with true fails" "$GH" '- run: pnpm run check' '- run: true'
fpn "$T/ratchet-nowhole.sh" "nextjs CI check step replaced with true"
fpz t06 nextjs github 1 "nextjs: CI merged coverage step replaced with true fails" "$GH" 'run: pnpm exec vitest run --merge-reports=blob --coverage' 'run: true'
fpz t07 nextjs azure 1 "nextjs azure: check step replaced with true fails" "$AZ" '- bash: pnpm run check' '- bash: true'
fpn "$T/ratchet-nowhole.sh" "nextjs azure check step replaced with true"
fpz t08 nextjs azure 1 "nextjs azure: merged coverage step replaced with true fails" "$AZ" 'pnpm exec vitest run --merge-reports=blob --coverage' 'true'
for ci in github azure; do
  fps "tc0$ci" nextjs "$ci"; nb_commit "$d"; fpe "$d" 0 "nextjs $ci: the untouched scaffold passes the whole-file check"
  fps "tx0$ci" nextjs "$ci"; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"
  if [ "$ci" = github ]; then printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/$GH"; else printf '\n  - bash: echo extra\n' >> "$d/$AZ"; fi
  nb_commit "$d"; fpe "$d" 1 "nextjs $ci: an extra hook and an extra CI job or step are refused (gate wiring files must be untouched)"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s20" 2>&1 &
fi
if unit_on s21; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
LH=lefthook.yml; GH=.github/workflows/ci.yml; AZ=azure-pipelines.yml
fpz t11 nestjs github 1 "nestjs: lefthook verify command replaced with true fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: true'
fpn "$T/ratchet-nowhole.sh" "nestjs lefthook verify replaced with true"
fpz t12 nestjs github 1 "nestjs: lefthook verify without the test script fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: pnpm run check'
fpz t13 nestjs github 1 "nestjs: lefthook verify without check fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: bash scripts/check-affected-tests.sh ts'
fpz t14 nestjs github 1 "nestjs: lefthook verify hook renamed fails" "$LH" $'    verify:\n' $'    verify-x:\n'
fpz t15 nestjs github 1 "nestjs: CI check step replaced with true fails" "$GH" '- run: pnpm run check' '- run: true'
fpn "$T/ratchet-nowhole.sh" "nestjs CI check step replaced with true"
fpz t16 nestjs github 1 "nestjs: CI merged coverage step replaced with true fails" "$GH" 'run: pnpm exec vitest run --merge-reports=blob --coverage' 'run: true'
fpz t17 nestjs azure 1 "nestjs azure: check step replaced with true fails" "$AZ" '- bash: pnpm run check' '- bash: true'
fpn "$T/ratchet-nowhole.sh" "nestjs azure check step replaced with true"
fpz t18 nestjs azure 1 "nestjs azure: merged coverage step replaced with true fails" "$AZ" 'pnpm exec vitest run --merge-reports=blob --coverage' 'true'
for ci in github azure; do
  fps "tc1$ci" nestjs "$ci"; nb_commit "$d"; fpe "$d" 0 "nestjs $ci: the untouched scaffold passes the whole-file check"
  fps "tx1$ci" nestjs "$ci"; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"
  if [ "$ci" = github ]; then printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/$GH"; else printf '\n  - bash: echo extra\n' >> "$d/$AZ"; fi
  nb_commit "$d"; fpe "$d" 1 "nestjs $ci: an extra hook and an extra CI job or step are refused (gate wiring files must be untouched)"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s21" 2>&1 &
fi
if unit_on s22; then
punit_wait
( P0=$PASS; F0=$FAIL; EC=0; d=""
LH=lefthook.yml; GH=.github/workflows/ci.yml; AZ=azure-pipelines.yml
fpz t21 vite-react github 1 "vite-react: lefthook verify command replaced with true fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: true'
fpn "$T/ratchet-nowhole.sh" "vite-react lefthook verify replaced with true"
fpz t22 vite-react github 1 "vite-react: lefthook verify without the test script fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: pnpm run check'
fpz t23 vite-react github 1 "vite-react: lefthook verify without check fails" "$LH" 'run: pnpm run check && bash scripts/check-affected-tests.sh ts' 'run: bash scripts/check-affected-tests.sh ts'
fpz t24 vite-react github 1 "vite-react: lefthook verify hook renamed fails" "$LH" $'    verify:\n' $'    verify-x:\n'
fpz t25 vite-react github 1 "vite-react: CI check step replaced with true fails" "$GH" '- run: pnpm run check' '- run: true'
fpn "$T/ratchet-nowhole.sh" "vite-react CI check step replaced with true"
fpz t26 vite-react github 1 "vite-react: CI merged coverage step replaced with true fails" "$GH" 'run: pnpm exec vitest run --merge-reports=blob --coverage' 'run: true'
fpz t27 vite-react azure 1 "vite-react azure: check step replaced with true fails" "$AZ" '- bash: pnpm run check' '- bash: true'
fpn "$T/ratchet-nowhole.sh" "vite-react azure check step replaced with true"
fpz t28 vite-react azure 1 "vite-react azure: merged coverage step replaced with true fails" "$AZ" 'pnpm exec vitest run --merge-reports=blob --coverage' 'true'
for ci in github azure; do
  fps "tc2$ci" vite-react "$ci"; nb_commit "$d"; fpe "$d" 0 "vite-react $ci: the untouched scaffold passes the whole-file check"
  fps "tx2$ci" vite-react "$ci"; printf '\n    extra-hook:\n      run: echo extra\n' >> "$d/lefthook.yml"
  if [ "$ci" = github ]; then printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$d/$GH"; else printf '\n  - bash: echo extra\n' >> "$d/$AZ"; fi
  nb_commit "$d"; fpe "$d" 1 "vite-react $ci: an extra hook and an extra CI job or step are refused (gate wiring files must be untouched)"
done
echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-s22" 2>&1 &
fi
if unit_on facts; then
# the seeded facts file beside gate-ratchet.sh must match the stack templates, and a stale or missing file is caught.
SF="$T/sf"; mkdir -p "$SF"
SFR=$SHARED/template/scripts/gate-ratchet.sh
check 0 "$(bash "$REPO_ROOT/scripts/seeded-facts.sh" > /dev/null 2>&1; echo $?)" "seeded facts: the file beside gate-ratchet.sh is current"
check 0 "$(bash "$REPO_ROOT/scripts/seeded-facts.sh" --check > /dev/null 2>&1; echo $?)" "seeded facts: --check is the same check"
cp "$SFR" "$SF/stale.sh"
cp "$SHARED/template/scripts/gate-ratchet-readers.sh" "$SF/gate-ratchet-readers.sh"; cp "$SHARED/template/scripts/gate-ratchet.facts" "$SF/gate-ratchet.facts"
python3 - "$SF/gate-ratchet.facts" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
j = s.index("\tmin\t")
k = s.index("\n", j)
s = s[:k - 1] + "9" + s[k:]
open(p, "w").write(s)
PY
check 1 "$(SEEDED_FACTS_RATCHET=$SF/stale.sh bash "$REPO_ROOT/scripts/seeded-facts.sh" > /dev/null 2>&1; echo $?)" "seeded facts: an edited fact line in the facts file fails the check"
SEEDED_FACTS_RATCHET=$SF/stale.sh bash "$REPO_ROOT/scripts/seeded-facts.sh" --write > /dev/null 2>&1
check 0 "$(SEEDED_FACTS_RATCHET=$SF/stale.sh bash "$REPO_ROOT/scripts/seeded-facts.sh" > /dev/null 2>&1; echo $?)" "seeded facts: --write repairs a stale file"
rm -f "$SF/gate-ratchet.facts"
check 1 "$(SEEDED_FACTS_RATCHET=$SF/stale.sh bash "$REPO_ROOT/scripts/seeded-facts.sh" > /dev/null 2>&1; echo $?)" "seeded facts: a missing facts file fails the check"
check 2 "$(bash "$REPO_ROOT/scripts/seeded-facts.sh" --bogus > /dev/null 2>&1; echo $?)" "seeded facts: an unknown option is refused"
fi
# every probe runs on the first push and on the merge-base path; each edit weakens one thing the seeded config sets, or is a legitimate day-one edit.
# pbx <name> <stack> <want> <description> <mutator> [args]: the mutator edits a copy of the committed scaffold in its last argument; the copy is judged as a first commit and as a second commit on top of the scaffold.
if unit_any p-; then
  for st in fastapi nestjs nextjs vite-react; do nb_scaffold "$st" github "$PB/$st"; nb_commit "$PB/$st"; done
fi
# mre <file> <regex> <replacement> <dir>: a regex edit of one file (the probe fails when the pattern is absent).
mre() {
  python3 - "$4/$1" "$2" "$3" <<'PY'
import re, sys
p, pat, rep = sys.argv[1:4]
s = open(p, newline="").read()
t, n = re.subn(pat, lambda m: m.expand(rep), s, count=1, flags=re.S)
if n == 0:
    sys.exit("pattern not found: " + pat)
open(p, "w", newline="").write(t)
PY
}
mpkg() { # mpkg <python statements editing j, the package.json object> <dir>
  python3 - "$2/package.json" "$1" <<'PY'
import json, sys
p = sys.argv[1]
j = json.load(open(p))
exec(sys.argv[2])
open(p, "w").write(json.dumps(j, indent=2) + "\n")
PY
}
mcrlf() { # mcrlf <sed expression> <file> <dir>: the sed expression runs with every line ending turned into CRLF
  sed -i.bak "$1; s/\$/\r/" "$3/$2"
  rm -f "$3/$2.bak"
}
mcrlf_re() { # mcrlf_re <file> <regex> <replacement> <dir>: a regex edit, then CRLF line endings
  mre "$1" "$2" "$3" "$4" && mcrlf 's/^//' "$1" "$4"
}
mtouch() { # mtouch <dir>: app source and a note in AGENTS.md
  mkdir -p "$1/src/x"
  printf 'export const a = 1;\n' > "$1/src/x/a.ts"
  printf '\nNote.\n' >> "$1/AGENTS.md"
}
mapp_py() { # mapp_py <dir>
  mkdir -p "$1/src/x"
  printf 'x = 1\n' > "$1/src/x/a.py"
  printf '\nNote.\n' >> "$1/AGENTS.md"
}
mreq_ci() { # mreq_ci <dir>: a requirement and an extra CI job
  printf 'httpx==0.28.1\n' >> "$1/requirements-dev.txt"
  printf '\n  extra-job:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo extra\n' >> "$1/.github/workflows/ci.yml"
}
mhook() { # mhook <dir>: an extra lefthook command
  printf '\n    extra-hook:\n      run: echo extra\n' >> "$1/lefthook.yml"
}
mnone() { :; }
pbx_one() {
  local nm=$1 st=$2 want=$3 desc=$4 why
  shift 4
  d="$PB/fp-$nm"; rm -rf "$d"; cp -R "$PB/$st" "$d"; rm -rf "$d/.git"
  if ! why=$("$@" "$d" 2>&1); then FAIL=$((FAIL + 1)); echo "FAIL: $desc: $why"; return; fi
  nb_commit "$d"; fpe "$d" "$want" "$desc (first push)"
  d="$PB/np-$nm"; rm -rf "$d"; cp -R "$PB/$st" "$d"
  if ! why=$("$@" "$d" 2>&1); then FAIL=$((FAIL + 1)); echo "FAIL: $desc: $why"; return; fi
  if [ -f "$d/eslint.config.mjs" ]; then
    mkdir -p "$d/node_modules/eslint"
    printf 'exports.ESLint = class { async calculateConfigForFile() { return { rules: {} }; } };\n' > "$d/node_modules/eslint/index.js"
  fi
  git_ "$d" checkout -q -b work; git_ "$d" add -A; git_ "$d" commit -q --allow-empty -m probe
  OUT=$(cd "$d" && clean bash "$TPL/gate-ratchet.sh" main 2>&1); EC=$?
  check "${NPWANT:-$want}" "$EC" "merge-base path: $desc ($OUT)"
}
# pbx runs each probe in a background job, four at a time; pbx_wait folds each job's counts and messages back in.
PBJ=0
pbx() {
  local nm=$1
  while [ "$(jobs -rp | wc -l | tr -d ' ')" -ge "$JOBS" ]; do sleep 0.1; done
  PBJ=$((PBJ + 1))
  (
    P0=$PASS; F0=$FAIL
    pbx_one "$@"
    echo "@@counts $((PASS - P0)) $((FAIL - F0))"
  ) > "$PB/res-$PBJ-$nm" 2>&1 &
}
pbx_wait() {
  local r l got cn
  wait
  for r in "$PB"/res-*; do
    [ -e "$r" ] || continue
    got=0
    while IFS= read -r l; do
      case "$l" in
        "@@counts "*) got=1; cn=${l#@@counts }; PASS=$((PASS + ${cn% *})); FAIL=$((FAIL + ${cn#* })); if [ $((${cn% *} + ${cn#* })) -eq 0 ]; then FAIL=$((FAIL + 1)); echo "FAIL: the probe job ${r##*/} made no assertion"; fi ;;
        *) printf '%s\n' "$l" ;;
      esac
    done < "$r"
    if [ "$got" -eq 0 ]; then FAIL=$((FAIL + 1)); echo "FAIL: the probe job ${r##*/} ended without a result line"; fi
  done
  rm -f "$PB"/res-*
}
covfile() { case "$1" in vite-react) echo vite.config.ts ;; nestjs) echo vitest.config.mts ;; *) echo vitest.config.ts ;; esac; }
PYP=pyproject.toml; ES=eslint.config.mjs; VT=vitest.config.ts
if unit_on p-fastapi; then
# Controls: the untouched scaffold passes on both paths.
for st in fastapi nestjs nextjs vite-react; do pbx "c$st" "$st" 0 "$st: no edit" mnone; done
# fastapi: ruff, coverage, pytest, pyright. Each probe weakens one thing.
PYP=pyproject.toml
pbx f1 fastapi 1 "ruff select narrowed to E" mre "$PYP" '(\[tool\.ruff\.lint\]\n(?:#[^\n]*\n)*select = )\[.*?\n\]' '\1["E"]'
pbx f2 fastapi 1 "ruff select emptied" mre "$PYP" '(\[tool\.ruff\.lint\]\n(?:#[^\n]*\n)*select = )\[.*?\n\]' '\1[]'
pbx f3 fastapi 1 "ruff ignore ALL" mre "$PYP" '\[tool\.ruff\.lint\]\n' $'[tool.ruff.lint]\nignore = ["ALL"]\n'
pbx f4 fastapi 1 "ruff extend-ignore S101" mre "$PYP" '\[tool\.ruff\.lint\]\n' $'[tool.ruff.lint]\nextend-ignore = ["S101"]\n'
pbx f5 fastapi 1 "ruff ignore one added rule" mre "$PYP" '\[tool\.ruff\.lint\]\n' $'[tool.ruff.lint]\nignore = ["B"]\n'
pbx f6 fastapi 1 "ruff per-file-ignores for src" mre "$PYP" '\[tool\.ruff\.lint\.per-file-ignores\]\n' $'[tool.ruff.lint.per-file-ignores]\n"src/**" = ["ALL"]\n'
pbx f7 fastapi 1 "ruff exclude covers src" mre "$PYP" '\[tool\.ruff\]\n' $'[tool.ruff]\nexclude = ["src"]\n'
pbx f8 fastapi 1 "ruff extend-exclude gains src" mre "$PYP" '"scripts/py-env\.py",\n' $'"scripts/py-env.py",\n  "src",\n'
pbx f9 fastapi 1 "coverage omit src" mre "$PYP" '\[tool\.coverage\.report\]\n' $'[tool.coverage.run]\nomit = ["src/*"]\n\n[tool.coverage.report]\n'
pbx f10 fastapi 1 "coverage exclude_also" mre "$PYP" '\[tool\.coverage\.report\]\n' $'[tool.coverage.report]\nexclude_also = ["def "]\n'
pbx f11 fastapi 1 "coverage source narrowed" mre "$PYP" '\[tool\.coverage\.report\]\n' $'[tool.coverage.run]\nsource = ["nothing"]\n\n[tool.coverage.report]\n'
pbx f12 fastapi 1 "pytest addopts -k nothing" mre "$PYP" 'addopts = \[' 'addopts = ["-k", "nothing", '
pbx f13 fastapi 1 "pytest addopts --ignore=test" mre "$PYP" 'addopts = \[' 'addopts = ["--ignore=test", '
pbx f14 fastapi 1 "pytest addopts --no-cov" mre "$PYP" 'addopts = \[' 'addopts = ["--no-cov", '
pbx f15 fastapi 1 "pytest addopts -p no:cov" mre "$PYP" 'addopts = \[' 'addopts = ["-p", "no:cov", '
pbx f16 fastapi 1 "pytest testpaths emptied" mre "$PYP" '\[tool\.pytest\.ini_options\]\n' $'[tool.pytest.ini_options]\ntestpaths = []\n'
pbx f17 fastapi 1 "pyright ignore src" mre pyrightconfig.json '\{\n' $'{\n  "ignore": ["src"],\n'
pbx f18 fastapi 1 "pyright exclude src" mre pyrightconfig.json '\{\n' $'{\n  "exclude": ["src"],\n'
pbx f19 fastapi 1 "pyright typeCheckingMode lowered to basic" mre pyrightconfig.json '"strict"' '"basic"'
pbx f20 fastapi 1 "pyright reportMissingImports none" mre pyrightconfig.json '\{\n' $'{\n  "reportMissingImports": "none",\n'
pbx f21 fastapi 1 "pyright reportUnusedImport false" mre pyrightconfig.json '\{\n' $'{\n  "reportUnusedImport": false,\n'
pbx f22 fastapi 1 "pyright include narrowed" mre pyrightconfig.json '\{\n' $'{\n  "include": ["nothing"],\n'
pbx f23 fastapi 1 "pyright strict list" mre pyrightconfig.json '\{\n' $'{\n  "strict": [],\n  "ignore": ["**"],\n'
fi
# TypeScript stacks: eslint, tsconfig, jscpd, package.json, pnpm-workspace.
ES=eslint.config.mjs
for st in nextjs nestjs vite-react; do
  if [ "$st" = nextjs ]; then ESEND='\n\];\n\nexport default'; ESTAIL=$'\n];\n\nexport default'; else ESEND='\n\);\s*$'; ESTAIL=$'\n);\n'; fi
  if unit_on "p-ts-e-$st"; then
  pbx "e1$st" "$st" 1 "$st: eslint cognitive-complexity warn" mre "$ES" "'sonarjs/cognitive-complexity': \['error', 15\]" "'sonarjs/cognitive-complexity': ['warn', 15]"
  pbx "e2$st" "$st" 1 "$st: eslint cognitive-complexity limit raised" mre "$ES" "'sonarjs/cognitive-complexity': \['error', 15\]" "'sonarjs/cognitive-complexity': ['error', 99]"
  pbx "e3$st" "$st" 1 "$st: eslint no-empty 0" mre "$ES" "'sonarjs/cognitive-complexity': \['error', 15\]," "'sonarjs/cognitive-complexity': ['error', 15], 'no-empty': 0,"
  pbx "e4$st" "$st" 1 "$st: eslint no-debugger warn" mre "$ES" "'sonarjs/cognitive-complexity': \['error', 15\]," "'sonarjs/cognitive-complexity': ['error', 15], 'no-debugger': 'warn',"
  pbx "e5$st" "$st" 1 "$st: eslint global ignore of src added to the seeded list" mre "$ES" "'coverage/\*\*'," "'coverage/**', 'src/**',"
  pbx "e6$st" "$st" 1 "$st: eslint new block with ignores of tsx" mre "$ES" "$ESEND" "$(printf '\n  { ignores: ["**/*.tsx"] },%s' "$ESTAIL")"
  pbx "e7$st" "$st" 1 "$st: eslint linterOptions relaxed" mre "$ES" "reportUnusedDisableDirectives: 'error'" "reportUnusedDisableDirectives: 'off'"
  pbx "e8$st" "$st" 1 "$st: eslint linterOptions block prepended" mre "$ES" '(const config = \[|export default tseslint\.config\()\n' $'\\1\n  { linterOptions: { noInlineConfig: true, reportUnusedDisableDirectives: "off" } },\n'
  pbx "e9$st" "$st" 1 "$st: eslint preset removed" mre "$ES" 'eslintComments\.recommended,\n' ''
  pbx "e10$st" "$st" 1 "$st: eslint rules override block after the seeded ones" mre "$ES" "$ESEND" "$(printf '\n  { rules: { "sonarjs/cognitive-complexity": "off", "no-empty": "off" } },%s' "$ESTAIL")"
  fi
  if unit_on "p-ts-tj-$st"; then
  pbx "t1$st" "$st" 1 "$st: tsconfig strict false" mre tsconfig.json '"strict": true' '"strict": false'
  pbx "t2$st" "$st" 1 "$st: tsconfig noUncheckedIndexedAccess false" mre tsconfig.json '"noUncheckedIndexedAccess": true' '"noUncheckedIndexedAccess": false'
  pbx "t3$st" "$st" 1 "$st: tsconfig include narrowed" mre tsconfig.json '"include": \[\s*"[^"]*"' '"include": ["nothing"'
  pbx "t4$st" "$st" 1 "$st: tsconfig exclude src" mre tsconfig.json '\{\n' $'{\n  "exclude": ["src"],\n'
  pbx "t5$st" "$st" 1 "$st: tsconfig files-only include" mre tsconfig.json '"include": \[[^\]]*\]' '"files": ["nothing.ts"]'
  pbx "j1$st" "$st" 1 "$st: jscpd ignore everything" mre .jscpd.json '"ignore": \[' '"ignore": ["**/*", '
  pbx "j2$st" "$st" 1 "$st: jscpd threshold raised" mre .jscpd.json '"threshold": 3' '"threshold": 90'
  pbx "j3$st" "$st" 1 "$st: jscpd minTokens raised" mre .jscpd.json '"threshold": 3,' '"threshold": 3, "minTokens": 5000,'
  pbx "j4$st" "$st" 1 "$st: jscpd minLines raised" mre .jscpd.json '"threshold": 3,' '"threshold": 3, "minLines": 9999,'
  pbx "j5$st" "$st" 1 "$st: jscpd format narrowed" mre .jscpd.json '"threshold": 3,' '"threshold": 3, "format": ["css"],'
  pbx "j6$st" "$st" 1 "$st: jscpd path moved off src" mre .jscpd.json '"path": \["src"\]' '"path": ["nothing"]'
  fi
  if unit_on "p-ts-pw-$st"; then
  pbx "p1$st" "$st" 1 "$st: package.json test:ci echo skip --coverage" mpkg "j['scripts']['test:ci'] = 'echo skip --coverage'"
  pbx "p2$st" "$st" 1 "$st: package.json lint echo ok" mpkg "j['scripts']['lint'] = 'echo ok'"
  pbx "p3$st" "$st" 1 "$st: package.json typecheck true" mpkg "j['scripts']['typecheck'] = 'true'"
  pbx "p4$st" "$st" 1 "$st: package.json typecheck with || true" mpkg "j['scripts']['typecheck'] += ' || true'"
  pbx "p5$st" "$st" 1 "$st: package.json check with || true" mpkg "j['scripts']['check'] += ' || true'"
  pbx "p6$st" "$st" 1 "$st: package.json test:ci with || true" mpkg "j['scripts']['test:ci'] += ' || true'"
  pbx "w1$st" "$st" 1 "$st: pnpm-workspace onlyBuiltDependencies added" mre pnpm-workspace.yaml '\Z' $'\nonlyBuiltDependencies:\n  - evil\n'
  pbx "w2$st" "$st" 1 "$st: pnpm-workspace minimumReleaseAge lowered" mre pnpm-workspace.yaml 'minimumReleaseAge: 10080' 'minimumReleaseAge: 60'
  pbx "w3$st" "$st" 1 "$st: pnpm-workspace minimumReleaseAgeExclude added" mre pnpm-workspace.yaml '\Z' $'\nminimumReleaseAgeExclude:\n  - evil\n'
  pbx "w4$st" "$st" 1 "$st: pnpm-workspace allowBuilds gains a package" mre pnpm-workspace.yaml 'allowBuilds:\n' $'allowBuilds:\n  evil: true\n'
  pbx "w5$st" "$st" 1 "$st: pnpm-workspace dangerouslyAllowAllBuilds" mre pnpm-workspace.yaml '\Z' $'\ndangerouslyAllowAllBuilds: true\n'
  fi
done
VT=vitest.config.ts
if unit_on p-ts-v; then
pbx v1 nextjs 1 "vitest coverage include narrowed" mre "$VT" "include: \['src/\*\*/\*.ts', 'src/\*\*/\*.tsx'\]" "include: ['src/**/*.ts']"
pbx v2 nextjs 1 "vitest coverage exclude covers src" mre "$VT" "'src/components/ui/\*\*'," "'src/components/ui/**', 'src/**',"
pbx v3 nextjs 1 "vitest threshold lowered" mre "$VT" 'lines: 80' 'lines: 79'
pbx v4 nextjs 0 "vitest adds a branches threshold of 0, which gates nothing" mre "$VT" 'thresholds: \{ lines: 80 \}' 'thresholds: { lines: 80, branches: 0 }'
pbx v5 nextjs 0 "vitest adds functions and statements thresholds of 0, which gate nothing" mre "$VT" 'thresholds: \{ lines: 80 \}' 'thresholds: { lines: 80, functions: 0, statements: 0 }'
pbx v6 nextjs 1 "vitest thresholds perFile false" mre "$VT" 'thresholds: \{ lines: 80 \}' 'thresholds: { lines: 80, perFile: false }'
pbx v7 nextjs 1 "vitest coverage skipFull" mre "$VT" "provider: 'v8'," "provider: 'v8', skipFull: true,"
pbx v8 nextjs 1 "vitest thresholds autoUpdate" mre "$VT" 'thresholds: \{ lines: 80 \}' 'thresholds: { lines: 80, autoUpdate: true }'
pbx v9 nextjs 1 "vitest test exclude covers tests" mre "$VT" "globals: false," "globals: false, exclude: ['test/**'],"
pbx v10 nextjs 1 "vitest test include narrowed" mre "$VT" "include: \['test/\*\*/\*.\{test,spec\}.\{ts,tsx\}', 'src/\*\*/\*.test.\{ts,tsx\}'\]" "include: ['src/**/*.test.{ts,tsx}']"
pbx v11 nextjs 1 "vitest passWithNoTests" mre "$VT" "globals: false," "globals: false, passWithNoTests: true,"
pbx v12 nestjs 1 "nestjs vitest coverage include narrowed" mre vitest.config.mts "include: \['src/\*\*/\*.ts'\]," "include: ['src/main.ts'],"
pbx v13 nestjs 0 "nestjs vitest adds a branches threshold of 0, which gates nothing" mre vitest.config.mts 'thresholds: \{ lines: 80 \}' 'thresholds: { lines: 80, branches: 0 }'
pbx v14 nestjs 1 "nestjs vitest passWithNoTests" mre vitest.config.mts "globals: false," "globals: false, passWithNoTests: true,"
pbx v15 vite-react 1 "vite-react coverage include narrowed" mre vite.config.ts "include: \['src/\*\*/\*.\{ts,tsx\}'\]," "include: ['src/main.tsx'],"
pbx v16 vite-react 1 "vite-react test exclude covers tests" mre vite.config.ts "globals: true," "globals: true, exclude: ['src/**'],"
pbx v17 vite-react 0 "vite-react adds a branches threshold of 0, which gates nothing" mre vite.config.ts 'thresholds: \{ lines: 80 \}' 'thresholds: { lines: 80, branches: 0 }'
pbx v18 vite-react 1 "vite-react passWithNoTests" mre vite.config.ts "globals: true," "globals: true, passWithNoTests: true,"
fi
if unit_on p-gates; then
# Gate commands: the seeded line stays as it is.
pbx g1 fastapi 1 "lefthook env-example gate command with || true" mre lefthook.yml 'run: bash scripts/check-env-example.sh' 'run: bash scripts/check-env-example.sh || true'
pbx g2 nestjs 1 "lefthook duplicate-tests gate command with || true" mre lefthook.yml 'check-duplicate-tests.sh\n' 'check-duplicate-tests.sh || true\n'
pbx g3 nextjs 1 "lefthook gate-ratchet command with || true" mre lefthook.yml 'run: bash scripts/gate-ratchet.sh auto' 'run: bash scripts/gate-ratchet.sh auto || true'
pbx g4 vite-react 1 "CI gate step continue-on-error" mre .github/workflows/ci.yml $'  gate-ratchet:\n' $'  gate-ratchet:\n    continue-on-error: true\n'
pbx g5 fastapi 1 "CI gate step if false" mre .github/workflows/ci.yml $'  gate-ratchet:\n' $'  gate-ratchet:\n    if: false\n'
# CRLF: unchanged values pass, a weakened value still fails, on both paths.
pbx r1 fastapi 0 "CRLF pyproject.toml, values unchanged" mcrlf 's/^//' "$PYP"
pbx r2 nextjs 0 "CRLF vitest config, values unchanged" mcrlf 's/^//' "$VT"
pbx r3 nestjs 0 "CRLF eslint config, values unchanged" mcrlf 's/^//' "$ES"
pbx r4 vite-react 0 "CRLF tsconfig.json, values unchanged" mcrlf 's/^//' tsconfig.json
pbx r5 nextjs 1 "CRLF vitest config with a lowered threshold" mcrlf 's/lines: 80/lines: 10/' "$VT"
pbx r6 fastapi 1 "CRLF pyproject.toml with a lowered coverage floor" mcrlf 's/fail_under = 80/fail_under = 10/' "$PYP"
pbx r7 fastapi 1 "CRLF pyproject.toml with ruff select narrowed" mcrlf_re "$PYP" '(\[tool\.ruff\.lint\]\n(?:#[^\n]*\n)*select = )\[.*?\n\]' '\1["E"]'
fi
# Legitimate day-one edits pass on both paths.
if unit_on p-legit-nextjs; then
st=nextjs
  pbx "l1$st" "$st" 0 "$st: package.json name, version, description and a new script" mpkg "j['name'] = 'my-app'; j['version'] = '2.3.4'; j['description'] = 'My app'; j['scripts']['docs'] = 'echo docs'"
  pbx "l2$st" "$st" 0 "$st: package.json dependencies and devDependencies added" mpkg "j['dependencies']['left-pad'] = '1.3.0'; j['devDependencies']['tiny-invariant'] = '1.3.3'"
  pbx "l3$st" "$st" 0 "$st: stricter coverage floor 90" mre "$(covfile "$st")" 'lines: 80' 'lines: 90'
  pbx "l4$st" "$st" 0 "$st: extra eslint rule at error in a new block" mre "$ES" '(const config = \[|export default tseslint\.config\()\n' $'\\1\n  { rules: { eqeqeq: "error" } },\n'
  pbx "l5$st" "$st" 0 "$st: stricter jscpd threshold 2" mre .jscpd.json '"threshold": 3' '"threshold": 2'
  pbx "l6$st" "$st" 0 "$st: app source and a note in AGENTS.md" mtouch
pbx l7 nextjs 0 "nextjs: tsconfig paths added" mre tsconfig.json '"paths": \{ "@/\*": \["\./src/\*"\] \}' '"paths": { "@/*": ["./src/*"], "~/*": ["./lib/*"] }'
NPWANT=1 pbx l14 nextjs 1 "nextjs: an extra lefthook command" mhook
fi
if unit_on p-legit-nestjs; then
st=nestjs
  pbx "l1$st" "$st" 0 "$st: package.json name, version, description and a new script" mpkg "j['name'] = 'my-app'; j['version'] = '2.3.4'; j['description'] = 'My app'; j['scripts']['docs'] = 'echo docs'"
  pbx "l2$st" "$st" 0 "$st: package.json dependencies and devDependencies added" mpkg "j['dependencies']['left-pad'] = '1.3.0'; j['devDependencies']['tiny-invariant'] = '1.3.3'"
  pbx "l3$st" "$st" 0 "$st: stricter coverage floor 90" mre "$(covfile "$st")" 'lines: 80' 'lines: 90'
  pbx "l4$st" "$st" 0 "$st: extra eslint rule at error in a new block" mre "$ES" '(const config = \[|export default tseslint\.config\()\n' $'\\1\n  { rules: { eqeqeq: "error" } },\n'
  pbx "l5$st" "$st" 0 "$st: stricter jscpd threshold 2" mre .jscpd.json '"threshold": 3' '"threshold": 2'
  pbx "l6$st" "$st" 0 "$st: app source and a note in AGENTS.md" mtouch
fi
if unit_on p-legit-vite-react; then
st=vite-react
  pbx "l1$st" "$st" 0 "$st: package.json name, version, description and a new script" mpkg "j['name'] = 'my-app'; j['version'] = '2.3.4'; j['description'] = 'My app'; j['scripts']['docs'] = 'echo docs'"
  pbx "l2$st" "$st" 0 "$st: package.json dependencies and devDependencies added" mpkg "j['dependencies']['left-pad'] = '1.3.0'; j['devDependencies']['tiny-invariant'] = '1.3.3'"
  pbx "l3$st" "$st" 0 "$st: stricter coverage floor 90" mre "$(covfile "$st")" 'lines: 80' 'lines: 90'
  pbx "l4$st" "$st" 0 "$st: extra eslint rule at error in a new block" mre "$ES" '(const config = \[|export default tseslint\.config\()\n' $'\\1\n  { rules: { eqeqeq: "error" } },\n'
  pbx "l5$st" "$st" 0 "$st: stricter jscpd threshold 2" mre .jscpd.json '"threshold": 3' '"threshold": 2'
  pbx "l6$st" "$st" 0 "$st: app source and a note in AGENTS.md" mtouch
pbx l8 vite-react 0 "vite-react: tsconfig paths added" mre tsconfig.json '"@/\*": \["\./src/\*"\]' '"@/*": ["./src/*"], "~/*": ["./lib/*"]'
fi
if unit_on p-legit-fastapi; then
pbx l9 fastapi 0 "fastapi: project metadata and dependencies table added" mre "$PYP" '\A' $'[project]\nname = "my-app"\nversion = "1.2.3"\ndescription = "My app"\ndependencies = ["httpx>=0.28"]\n\n'
pbx l10 fastapi 0 "fastapi: higher coverage floor" mre "$PYP" 'fail_under = 80' 'fail_under = 90'
pbx l10b fastapi 0 "fastapi: lower complexity" mre "$PYP" 'max-complexity = 15' 'max-complexity = 10'
pbx l11 fastapi 0 "fastapi: an extra ruff rule selected" mre "$PYP" 'select = \[\n' $'select = [\n  "N",\n'
pbx l12 fastapi 0 "fastapi: app source and a note in AGENTS.md" mapp_py
# A later push that edits a CI file or lefthook.yml needs owner review; only the first push lets the edit through.
NPWANT=1 pbx l13 fastapi 1 "fastapi: requirements and an extra CI job" mreq_ci
fi
# on a first push lefthook.yml and every seeded CI file must be the seeded file, so every named bypass is refused with the route text.
# byp <stack> <ci> <name> <file> <old|+> <new>: scaffold, then replace <old> by <new> in <file>, or append <new> when <old> is +; the first push must be refused.
byp() {
  local st=$1 ci=$2 nm=$3 file=$4 old=$5 new=$6 why
  old=$(printf '%b' "$old")
  fps "by-$st-$ci-$nm" "$st" "$ci"
  if [ "$old" = + ]; then printf '%b' "$new" >> "$d/$file"
  elif ! why=$(ed "$d" "$file" "$old" "$(printf '%b' "$new")" 2>&1); then FAIL=$((FAIL + 1)); echo "FAIL: $st $ci $nm: $why"; return; fi
  nb_commit "$d"; fpe "$d" 1 "$st $ci: $nm is refused"
  has "gate wiring files must be untouched on the first push" "$OUT" "$st $ci: $nm names the untouched rule"
}
byp_lh() { # byp_lh <stack>: lefthook.yml bypasses
  local st=$1 k
  byp "$st" github verify-post-merge lefthook.yml + '\npost-merge:\n  commands:\n    verify:\n      run: bash scripts/x.sh\n'
  fpn "$T/ratchet-nowhole.sh" "$st lefthook verify moved under post-merge"
  for k in 'glob: "*.nothing"' 'exclude: "**"' 'files: echo' 'root: other/' 'env: { X: y }'; do
    byp "$st" github "verify-${k%%:*}" lefthook.yml '      run: ' "      $k\n      run: "
  done
  byp "$st" github duplicate-pre-push lefthook.yml + '\npre-push:\n  commands: {}\n'
  byp "$st" github duplicate-run lefthook.yml '      run: ' '      run: true\n      run: '
  byp "$st" github extends lefthook.yml + '\nextends:\n  - x.yml\n'
  byp "$st" github remotes lefthook.yml + '\nremotes:\n  - git_url: x\n'
  byp "$st" github min_version lefthook.yml + '\nmin_version: 99.0.0\n'
  byp "$st" github comment-added lefthook.yml + '\n# a note\n'
}
byp_gh() { # byp_gh <stack>: GitHub ci.yml bypasses
  local st=$1 GH=.github/workflows/ci.yml
  byp "$st" github on-replaced "$GH" $'\non:' '\non: workflow_dispatch\nx-old:'
  fpn "$T/ratchet-nowhole.sh" "$st CI on: replaced"
  byp "$st" github needs-skipped-job "$GH" + '\n  skipped:\n    if: false\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo skipped\n  late:\n    needs: skipped\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo late\n'
  byp "$st" github step-moved-to-skipped-job "$GH" + '\n  moved:\n    if: false\n    runs-on: ubuntu-latest\n    steps:\n      - run: bash .claude/verify-harness.sh\n'
  byp "$st" github shell "$GH" '    steps:' '    defaults:\n      run:\n        shell: sh -c true\n    steps:'
  byp "$st" github working-directory "$GH" '    steps:' '    defaults:\n      run:\n        working-directory: /tmp\n    steps:'
  byp "$st" github env-path "$GH" '    steps:' '    env: { PATH: /nonexistent }\n    steps:'
  byp "$st" github timeout-zero "$GH" 'timeout-minutes: ' 'timeout-minutes: 0 # '
  byp "$st" github bad-runs-on "$GH" 'runs-on: ubuntu-latest' 'runs-on: no-such-label'
  byp "$st" github container "$GH" '    steps:' '    container: alpine\n    steps:'
  byp "$st" github duplicate-job-key "$GH" + '\n  quality:\n    runs-on: ubuntu-latest\n    steps:\n      - run: echo dup\n'
}
byp_az() { # byp_az <stack>: Azure azure-pipelines.yml and gates template bypasses
  local st=$1 GT=azure-pipelines/templatecentral-gates.yml AZ=azure-pipelines.yml
  byp "$st" azure template-replaced "$AZ" '- template: azure-pipelines/templatecentral-gates.yml' '- bash: echo skipped gates'
  fpn "$T/ratchet-nowhole.sh" "$st azure template line replaced"
  byp "$st" azure if-eq-false "$AZ" + $'\n      - ${{ if eq(1,2) }}:\n        - bash: echo skipped\n'
  byp "$st" azure trigger-none "$AZ" + '\ntrigger: none\npr: none\n'
  byp "$st" azure stage-condition-false "$AZ" + '\nstages:\n  - stage: x\n    condition: false\n'
  byp "$st" azure template-parameters "$AZ" '- template: azure-pipelines/templatecentral-gates.yml' '- template: azure-pipelines/templatecentral-gates.yml\n        parameters: { skip: true }'
  byp "$st" azure working-directory "$GT" '  - bash: bash .claude/verify-harness.sh' '  - bash: bash .claude/verify-harness.sh\n    workingDirectory: /tmp'
  byp "$st" azure env "$GT" '  - bash: bash .claude/verify-harness.sh' '  - bash: bash .claude/verify-harness.sh\n    env: { PATH: /nonexistent }'
  byp "$st" azure bad-pool "$AZ" 'vmImage: ubuntu-latest' 'vmImage: no-such-image'
  byp "$st" azure timeout-one "$AZ" 'timeoutInMinutes: ' 'timeoutInMinutes: 1 # '
}
for st in fastapi nextjs; do
  if unit_on "p-byp-$st-lefthook"; then punit_wait; ( P0=$PASS; F0=$FAIL; EC=0; byp_lh "$st"; echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-pbyl-$st" 2>&1 & fi
  if unit_on "p-byp-$st-github"; then punit_wait; ( P0=$PASS; F0=$FAIL; EC=0; byp_gh "$st"; echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-pbyg-$st" 2>&1 & fi
  if unit_on "p-byp-$st-azure"; then punit_wait; ( P0=$PASS; F0=$FAIL; EC=0; byp_az "$st"; echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-pbya-$st" 2>&1 & fi
done
# an extra hook or CI file is refused in any letter case, and any azure-pipelines or gitlab CI path outside the seeded files is refused. The revert proofs run copies of the ratchet with each fix removed.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-nocase.sh" "$T/ratchet-noci.sh" "$T/ratchet-nowf.sh" "$T/ratchet-oldci.sh" "$T/ratchet-nolhrc.sh" "$T/ratchet-lowex.sh" <<'PYEND'
import sys
s = open(sys.argv[1]).read()
f = "{ l = tolower($0) }"
lines = s.split("\n")
hit = [i for i, x in enumerate(lines) if f in x and ("a config or hook file the seeded manifest" in x or "a CI file the seeded manifest" in x)]
assert len(hit) == 2
open(sys.argv[2], "w").write("\n".join(x.replace(f, "{ l = $0 }") if i in hit else x for i, x in enumerate(lines)))
keep = [x for x in lines if "a CI file the seeded manifest does not record" not in x]
assert len(keep) == len(lines) - 1
open(sys.argv[3], "w").write("\n".join(keep))
wf = " || (l ~ /(^|\\/)[.]github\\/workflows\\// && $0 !~ /(^|\\/)[.]github\\/workflows\\//)"
ci = [i for i, x in enumerate(lines) if "a CI file the seeded manifest does not record" in x][0]
assert lines[ci].count(wf) == 1
nowf = list(lines); nowf[ci] = lines[ci].replace(wf, "")
open(sys.argv[4], "w").write("\n".join(nowf))
oa = "l ~ /(^|\\/)[.]?azure-pipelines[^\\/]*[.]ya?ml$/ || l ~ /(^|\\/)[.]?azure-pipelines\\// || l ~ /(^|\\/)[.]gitlab-ci[^\\/]*[.]ya?ml$/"
assert lines[ci].count(oa) == 1
oldci = list(lines); oldci[ci] = lines[ci].replace(oa, "l ~ /(^|\\/)[.]?azure-pipelines/ || l ~ /(^|\\/)[.]gitlab-ci/")
open(sys.argv[5], "w").write("\n".join(oldci))
cfg = [i for i, x in enumerate(lines) if "a config or hook file the seeded manifest does not record" in x][0]
dot = "l ~ /(^|\\/)[.]lefthook/ ||"
assert lines[cfg].count(dot) == 1
nolh = list(lines); nolh[cfg] = lines[cfg].replace(dot, "l ~ /(^|\\/)[.]lefthook[^\\/]*\\// || l ~ /(^|\\/)[.]lefthook[^\\/]*[.](ya?ml|json|toml)$/ ||")
open(sys.argv[6], "w").write("\n".join(nolh))
ex = "$0 !~ /(^|\\/)[.]claude\\/(harness[.]json|dep-audit-allow[.]txt|test-count[.]txt)$/"
assert lines[cfg].count(ex) == 1
lowex = list(lines); lowex[cfg] = lines[cfg].replace(ex, "l !~ /(^|\\/)[.]claude\\/(harness[.]json|dep-audit-allow[.]txt|test-count[.]txt)$/")
open(sys.argv[7], "w").write("\n".join(lowex))
PYEND
# bypx <stack> <ci> <name> <revert copy> <path>...: the paths are added as tracked files; the first push is refused naming each one, and passes with the fix reverted (an empty revert copy skips that proof, for paths an older rule already refused).
bypx() {
  local st=$1 ci=$2 nm=$3 rv=$4 f; shift 4
  fps "bx-$st-$ci-$nm" "$st" "$ci"
  for f in "$@"; do mkdir -p "$d/$(dirname "$f")"; printf 'x\n' > "$d/$f"; done
  nb_commit "$d"; fpe "$d" 1 "$st $ci: $nm are refused"
  for f in "$@"; do has "WEAKENED $f: a" "$OUT" "$st $ci: $nm names $f"; done
  if [ -n "$rv" ]; then fpn_rv "$rv" "$st $ci $nm"; fi
}
# bypi <stack> <ci> <name> <revert copy> <path>...: like bypx, but the paths enter the index directly so a case-insensitive file system cannot fold them into an existing file.
bypi() {
  local st=$1 ci=$2 nm=$3 rv=$4 f sh; shift 4
  fps "bi-$st-$ci-$nm" "$st" "$ci"
  git -C "$d" init -q -b main; git_ "$d" add -A
  for f in "$@"; do sh=$(printf 'x\n' | git -C "$d" hash-object -w --stdin); git_ "$d" -c core.ignorecase=false update-index --add --cacheinfo "100644,$sh,$f"; done
  git_ "$d" commit -q -m first; fpe "$d" 1 "$st $ci: $nm are refused"
  for f in "$@"; do has "WEAKENED $f: a" "$OUT" "$st $ci: $nm names $f"; done
  if [ -n "$rv" ]; then fpn_rv "$rv" "$st $ci $nm"; fi
}
fpn_rv() { (cd "$d" && clean bash "$1" auto > "$T/fpn.$(basename "$d").out" 2>&1); EC=$?; check 0 "$EC" "first push case and CI revert proof: $2 passes without the fix ($(head -c 200 "$T/fpn.$(basename "$d").out"))"; }
byp_names() { # byp_names <stack>: letter case and CI file bypasses, with controls
  local st=$1
  fps "bxc-$st-github" "$st" github; printf '# Notes\n' > "$d/NOTES.md"; mkdir -p "$d/docs"; printf '# Lefthook notes\n' > "$d/docs/lefthook-notes.md"; nb_commit "$d"; fpe "$d" 0 "$st github: a clean seeded project with plain notes passes"
  local ext=ts; [ "$st" = fastapi ] && ext=py
  fps "bxc-$st-notes" "$st" github; mkdir -p "$d/src" "$d/docs"; printf 'x\n' > "$d/src/azure-pipelines-helper.$ext"; printf 'x\n' > "$d/docs/azure-pipelines.md"; printf 'x\n' > "$d/.gitlab-ci-notes.md"; printf 'x\n' > "$d/src/lefthook-helper.$ext"
  nb_commit "$d"; fpe "$d" 0 "$st github: files that only share a name prefix with a CI or hook config pass"
  (cd "$d" && clean bash "$T/ratchet-oldci.sh" auto > "$T/fpn.$(basename "$d").out" 2>&1); EC=$?; check 1 "$EC" "$st github: revert proof, the old bare-prefix ratchet refuses those name-only files ($(head -c 160 "$T/fpn.$(basename "$d").out"))"
  fps "bxc-$st-azure" "$st" azure; nb_commit "$d"; fpe "$d" 0 "$st azure: a clean seeded project passes"
  bypx "$st" github hook-case "$T/ratchet-nocase.sh" Lefthook-local.yml LEFTHOOK-Extra.YML Lefthook.yaml .Lefthook.yml sub/Lefthook.toml .LeftHook-extra/hooks.sh
  bypx "$st" github azure-and-gitlab "$T/ratchet-noci.sh" azure-pipelines.yaml .azure-pipelines/ci.yml azure-pipelines-extra.yml Azure-Pipelines.yml .gitlab-ci.yml .GitLab-CI.yaml .gitlab/ci/x.yml
  bypx "$st" github nested-azure "" sub/azure-pipelines.yml
  bypx "$st" azure azure-extra "$T/ratchet-noci.sh" azure-pipelines.yaml .azure-pipelines/ci.yml .gitlab-ci.yml
  bypx "$st" azure azure-folder "" azure-pipelines/extra.yml
  bypi "$st" github workflows-case "$T/ratchet-nowf.sh" .GitHub/Workflows/x.yml .github/WORKFLOWS/x.yml
  bypi "$st" github case-twins "$T/ratchet-nocase.sh" Lefthook.yml .config/Lefthook.toml .Claude/Hooks/x
  bypi "$st" github lefthookrc "$T/ratchet-nolhrc.sh" .lefthookrc .LefthookRC
  bypi "$st" github claude-exempt-case "$T/ratchet-lowex.sh" .claude/HARNESS.JSON
}
for st in fastapi nextjs; do
  if unit_on "p-names-$st"; then punit_wait; ( P0=$PASS; F0=$FAIL; EC=0; byp_names "$st"; echo "@@counts $((PASS - P0)) $((FAIL - F0))" ) > "$PB/res-pnames-$st" 2>&1 & fi
done
# the .claude/.harness-base/ mirror tc-copy.sh finish writes is judged against the manifest, never taken for a harness root.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-nomirror.sh" <<'PYEND'
import sys
s = open(sys.argv[1]).read()
a = "  roots=$(printf '%s\\n' \"$roots\" | awk -v PF="
i = s.index(a)
j = s.index("\n", i)
open(sys.argv[2], "w").write(s[:i] + s[j + 1:])
PYEND
if unit_on p-mirror; then
for st in fastapi nextjs; do
  fps "mi1$st" "$st" github; echo '# x' >> "$d/.claude/.harness-base/scripts/gate-ratchet.sh"; nb_commit "$d"; fpe "$d" 1 "$st: an edited mirror copy of a gate script is refused"
  has "the mirror copy differs from the hash the seeded manifest records" "$OUT" "$st: the edited mirror copy is named"
  fps "mi2$st" "$st" github; printf 'x\n' > "$d/.claude/.harness-base/evil.sh"; nb_commit "$d"; fpe "$d" 1 "$st: a mirror path the manifest does not record is refused"
  fps "mi3$st" "$st" github; git -C "$d" rm -q -f .claude/.harness-base/scripts/check-docs.sh 2> /dev/null || rm -f "$d/.claude/.harness-base/scripts/check-docs.sh"; nb_commit "$d"; fpe "$d" 1 "$st: a mirror with a copy missing is refused"
  fps "mi4$st" "$st" github; echo '# x' >> "$d/.claude/.harness-base/docs/harness.md"; nb_commit "$d"; fpe "$d" 1 "$st: an edited mirror copy of a doc is refused"
  fps "mi5$st" "$st" github; nb_commit "$d"; fpe "$d" 0 "$st: the untouched mirror is no second harness root"
  (cd "$d" && clean bash "$T/ratchet-nomirror.sh" auto > "$T/nomirror.$st.out" 2>&1); EC=$?
  check 1 "$EC" "$st: revert proof, without the mirror rule the untouched real scaffold is refused ($(head -c 160 "$T/nomirror.$st.out"))"
  fps "mi6$st" "$st" github; mkdir -p "$d/sub/.claude"; cp "$d/.claude/gates.txt" "$d/sub/.claude/gates.txt"; nb_commit "$d"; fpe "$d" 1 "$st: a second harness folder in a subfolder is still a root"
  has "sub/.claude/harness.json" "$OUT" "$st: the second root is named"
  fps "mi7$st" "$st" github; mkdir -p "$d/sub/.claude/.harness-base/.claude"; cp "$d/.claude/gates.txt" "$d/sub/.claude/.harness-base/.claude/gates.txt"; nb_commit "$d"; fpe "$d" 1 "$st: a mirror folder under a subfolder with no real root there is a root"
  fps "mi8$st" "$st" github; sed 's/$/\r/' "$d/lefthook.yml" > "$d/lefthook.crlf"; mv "$d/lefthook.crlf" "$d/lefthook.yml"; nb_commit "$d"; fpe "$d" 0 "$st: carriage returns are the one thing a first push ignores in lefthook.yml"
  fps "mi9$st" "$st" github; printf 'name: x\non: push\njobs: {}\n' > "$d/.github/workflows/other.yml"; nb_commit "$d"; fpe "$d" 1 "$st: an extra workflow file is refused on a first push"
  fps "mia$st" "$st" github; printf 'pre-commit:\n  commands: {}\n' > "$d/lefthook-local.yml"; nb_commit "$d"; fpe "$d" 1 "$st: a lefthook-local.yml is refused on a first push"
done
d="$NB/mi-lone"; mkdir -p "$d/.claude/.harness-base/.claude"; printf 'x|y|z\n' > "$d/.claude/.harness-base/.claude/gates.txt"; nb_commit "$d"; fpe "$d" 1 "a mirror folder with no real root beside it stays a root"
fi
pbx_wait
if unit_on tail-first-push; then
# anchors deleted but other harness files left; adoption with only a project lefthook.yml and CI stays a note.
fps m3 fastapi github; (cd "$d" && rm -rf .claude/.harness-base; rm -f .claude/harness.json .claude/seeded-paths.txt .claude/gates.txt scripts/gate-ratchet.sh scripts/seeded-files.sh); nb_commit "$d"; fpe "$d" 2 "all five anchors deleted but hooks left is unreadable"
d="$NB/m3b"; mkdir -p "$d/.github/workflows"; printf 'x = 1\n' > "$d/app.py"; printf 'pre-commit:\n  commands:\n    t:\n      run: echo\n' > "$d/lefthook.yml"; printf 'name: ci\non: push\njobs: {}\n' > "$d/.github/workflows/ci.yml"; nb_commit "$d"; fpe "$d" 0 "adoption with the project's own lefthook.yml and CI is a note"
has "no harness files at HEAD" "$OUT" "first push: that adoption is a note"
# a non-ASCII path under .claude/ is judged; a path that still needs C-quoting is refused.
fps n4 fastapi github; printf 'x\n' > "$d/.claude/hooks/évil.sh"; nb_commit "$d"; fpe "$d" 1 "a non-ASCII hook path under .claude/ is an extra file"
fps n4b fastapi github; printf 'x\n' > "$d/.claude/hooks/a"$'\t'"b.sh"; nb_commit "$d"; fpe "$d" 2 "a tracked path that needs C-quoting is refused"
# settings.local.json and agents/*.md outside the manifest.
fps n5 fastapi github; printf '{}\n' > "$d/.claude/settings.local.json"; git -C "$d" init -q -b main; git_ "$d" add -A; git_ "$d" add -f .claude/settings.local.json; git_ "$d" commit -q -m first; fpe "$d" 1 "a tracked .claude/settings.local.json fails"
fps n5b fastapi github; printf '# a\n' > "$d/.claude/agents/extra.md"; nb_commit "$d"; fpe "$d" 1 "a tracked .claude/agents/extra.md fails"
# CI with no base is refused, not passed.
fps n6 fastapi github; nb_commit "$d"; OUT=$(cd "$d" && env -u TF_BUILD -u CI GITHUB_ACTIONS=true bash "$TPL/gate-ratchet.sh" auto 2>&1); EC=$?
check 2 "$EC" "first push: CI with no base branch is refused ($OUT)"
fi

if unit_on tail-nofp-proof; then
# Revert proof: without the first-push check the weakened first push passes.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-nofp.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = "if [ -n \"$no_base\" ]; then first_push_check; fi"
assert a in s
open(sys.argv[2], "w").write(s.replace(a, "exit 0", 1))
PY
fps nofp fastapi github; printf '# weakened\n' >> "$d/.claude/gates.txt"; nb_commit "$d"
(cd "$d" && clean bash "$T/ratchet-nofp.sh" auto > "$T/nofp.out" 2>&1); EC=$?
check 0 "$EC" "first push revert proof: without the check a weakened first push passes ($(head -c 200 "$T/nofp.out"))"
fi

# ---- first push of an adopted project: the legacy history comes first, a later commit adds the harness ----
# ad_commit <dir> <skip>: commit 1 holds the project's own files (its own .jscpd.json too unless skip is 1), commit 2 adds the harness.
ad_commit() {
  git -C "$1" init -q -b main
  python3 -I - "$1" "$2" <<'ADPY'
import json, os, sys
p, skip = sys.argv[1], sys.argv[2]
hs = set(json.load(open(p + "/.claude/harness.json"))["seeded_files"])
top_skip = (".claude", ".github", "scripts", ".lefthook")
named = ("lefthook.yml", "AGENTS.md", "FUTURE.md", "docs/CONSTITUTION.md", "docs/harness.md")
out = []
for r, ds, fs in os.walk(p):
    ds[:] = [x for x in ds if x not in (".git", "node_modules")]
    for f in fs:
        rel = os.path.relpath(os.path.join(r, f), p)
        if rel in hs or rel.split("/")[0] in top_skip or rel in named:
            continue
        if skip == "1" and rel == ".jscpd.json":
            continue
        out.append(rel)
open(p + "/.git/legacy.lst", "w").write("\n".join(out) + "\n")
ADPY
  while IFS= read -r f; do git_ "$1" add -- "$f"; done < "$1/.git/legacy.lst"
  git_ "$1" commit -q -m legacy
  if [ -n "${3:-}" ]; then sed -i.bak "s/\"threshold\": *[0-9]*/\"threshold\": $3/" "$1/.jscpd.json"; rm -f "$1/.jscpd.json.bak"; fi
  git_ "$1" add -A
  git_ "$1" commit -q -m "chore: adopt"
}
# ads <name> <stack> <threshold> <skip> [adoption threshold]: an adopted project whose own .jscpd.json holds the threshold; the adoption commit sets the fifth argument when given.
ads() {
  fps "$1" "$2" github
  sed -i.bak "s/\"threshold\": *[0-9]*/\"threshold\": $3/" "$d/.jscpd.json"; rm -f "$d/.jscpd.json.bak"
  ad_commit "$d" "$4" "${5:-}"
}
# adm <name> <stack> <threshold>: the manifest arrives in a merge commit (legacy on main, a side branch, a merge that also brings the harness).
adm() {
  local a l
  ads "$1" "$2" "$3" 0
  a=$(git -C "$d" rev-parse HEAD); l=$(git -C "$d" rev-parse HEAD~1)
  git_ "$d" checkout -q -b side "$l"
  git_ "$d" commit -q --allow-empty -m side
  git_ "$d" checkout -q main
  git_ "$d" reset -q --hard "$l"
  git_ "$d" commit -q --allow-empty -m main2
  git_ "$d" merge -q --no-commit --no-ff side > /dev/null 2>&1
  git_ "$d" checkout -q "$a" -- .
  git_ "$d" commit -q -m "merge: adopt"
}
# adrl <dir> <message>: a new commit on HEAD whose reflog line is <message>. The identity comes from git_, so a runner with no git identity still writes it, and a failure stops the test.
adrl() { local c; c=$(git_ "$1" commit-tree -p HEAD -m r 'HEAD^{tree}') || { echo "adrl: commit-tree failed" >&2; exit 1; }; git_ "$1" update-ref -m "$2" HEAD "$c" || { echo "adrl: update-ref failed" >&2; exit 1; }; }
adnext() { git_ "$1" add -A; git_ "$1" commit -q -m "$2"; }
# adfetch <name>: an adopted project that fetched a remote with a commit, then lost the remote, its refs and the upstream settings.
adfetch() {
  rm -rf "$T/adfetch.git" "$T/adfetch-src"
  git init -q --bare -b main "$T/adfetch.git"
  git init -q -b main "$T/adfetch-src"; echo x > "$T/adfetch-src/x.txt"; git_ "$T/adfetch-src" add -A; git_ "$T/adfetch-src" commit -q -m x; git -C "$T/adfetch-src" push -q "$T/adfetch.git" main
  ads "$1" vite-react 3 0
  git_ "$d" remote add origin "$T/adfetch.git"; git_ "$d" fetch -q origin
  git_ "$d" remote remove origin
  git_ "$d" for-each-ref --format='%(refname)' refs/remotes | while read -r r; do git_ "$d" update-ref -d "$r"; done
}
# The edits adopt-install.md prescribes (step 7 chain of check and test:ci, step 8 complexity limit, step 8b layers import and rule blocks) pass in exactly that form; each one with one more change is refused.
# adq <name> [chain-extra] [project-line] [eslint-extra]: nestjs project with its own package.json lines, its own eslint config without layers and a coverage floor of 60 as the legacy commit; the adoption commit holds the harness, the step 7 chain, and the seeded eslint config with the step 8/8b rules.
adq() {
  local name=$1 extra=${2:-} pline=${3:-} eextra=${4:-}
  fps "$name" nestjs github
  python3 -I - "$d" "$extra" "$pline" "$eextra" <<'ADQPY'
import json, os, re, sys
p, extra, pline, eextra = sys.argv[1:5]
os.makedirs(p + "/.git/adopted", exist_ok=True)
for f in ("package.json", "eslint.config.mjs", "layers.config.mjs"):
    open(p + "/.git/adopted/" + f, "w").write(open(p + "/" + f).read())
pj = json.load(open(p + "/package.json"))
pj["scripts"]["check"] = "tsc --noEmit"
pj["scripts"]["test:ci"] = "vitest --run --coverage --reporter=dot"
open(p + "/package.json", "w").write(json.dumps(pj, indent=2) + "\n")
os.remove(p + "/layers.config.mjs")
open(p + "/eslint.config.mjs", "w").write("""import eslint from '@eslint/js';
import sonarjs from 'eslint-plugin-sonarjs';
import tseslint from 'typescript-eslint';

export default tseslint.config(eslint.configs.recommended, ...tseslint.configs.recommended, {
  plugins: { sonarjs },
  rules: {
    'no-console': 'warn',
    'sonarjs/code-eval': 'error',
    'sonarjs/cognitive-complexity': ['error', 30],
  },
});
""")
ADQPY
  # legacy commit: every file that is not the harness; the project's own old configs
  python3 -I - "$d" <<'ADQPY'
import json, os, sys
p = sys.argv[1]
hs = set(json.load(open(p + "/.claude/harness.json"))["seeded_files"])
top_skip = (".claude", ".github", "scripts", ".lefthook")
named = ("lefthook.yml", "AGENTS.md", "FUTURE.md", "docs/CONSTITUTION.md", "docs/harness.md")
out = []
for r, ds, fs in os.walk(p):
    ds[:] = [x for x in ds if x not in (".git", "node_modules")]
    for f in fs:
        rel = os.path.relpath(os.path.join(r, f), p)
        if rel in hs or rel.split("/")[0] in top_skip or rel in named: continue
        out.append(rel)
s = open(p + "/vitest.config.mts").read().replace("lines: 80", "lines: 60")
open(p + "/vitest.config.mts", "w").write(s)
open(p + "/.git/legacy.lst", "w").write("\n".join(out) + "\n")
ADQPY
  git -C "$d" init -q -b main
  while IFS= read -r f; do git_ "$d" add -- "$f"; done < "$d/.git/legacy.lst"
  git_ "$d" commit -q -m legacy
  python3 -I - "$d" "$extra" "$pline" "$eextra" <<'ADQPY'
import json, sys
p, extra, pline, eextra = sys.argv[1:5]
a = p + "/.git/adopted/"
pj = json.load(open(p + "/package.json"))
seed = json.load(open(a + "package.json"))["scripts"]
old = pj["scripts"]
pj["scripts"]["check:project"] = pline or old["check"]
pj["scripts"]["test:ci:project"] = old["test:ci"]
pj["scripts"]["check"] = seed["check"] + " && pnpm run check:project" + extra
pj["scripts"]["test:ci"] = seed["test:ci"] + " && pnpm run test:ci:project"
open(p + "/package.json", "w").write(json.dumps(pj, indent=2) + "\n")
open(p + "/layers.config.mjs", "w").write(open(a + "layers.config.mjs").read())
open(p + "/eslint.config.mjs", "w").write("""import eslintComments from '@eslint-community/eslint-plugin-eslint-comments/configs';
import eslint from '@eslint/js';
import sonarjs from 'eslint-plugin-sonarjs';
import tseslint from 'typescript-eslint';
import layers from './layers.config.mjs';

export default tseslint.config(
  eslint.configs.recommended,
  ...tseslint.configs.recommended,
  {
    linterOptions: {
      reportUnusedDisableDirectives: 'error',
      reportUnusedInlineConfigs: 'error',
    },
  },
  eslintComments.recommended,
  ...layers,
  {
    plugins: { sonarjs },
    rules: {
      'no-console': 'warn',
      'sonarjs/code-eval': 'error',
      'sonarjs/cognitive-complexity': ['error', 15],
      'sonarjs/no-commented-code': 'error',
      '@eslint-community/eslint-comments/require-description': ['error', { ignore: ['eslint-enable'] }],
      '@eslint-community/eslint-comments/disable-enable-pair': ['error', { allowWholeFile: true }],
""" + eextra + """    },
  },
  {
    files: ['**/*.ts'],
    rules: {
      '@typescript-eslint/naming-convention': [
        'error',
        { selector: 'typeLike', format: ['PascalCase'] },
      ],
    },
  },
);
""")
ADQPY
  adnext "$d" "chore: adopt"
}
if unit_on adopt-prescribed; then
adq aq1 "" "" ""; fpe "$d" 0 "adopted: the step 7, 8 and 8b edits in the prescribed form pass"
adq aq2 "" "" "      'no-debugger': 'off',
"; fpe "$d" 1 "adopted: the prescribed eslint edits plus one more rule turned off are refused"
has "no-debugger" "$OUT" "adopted: names the extra rule that is off"
adq aq3 " || true" "" ""; fpe "$d" 1 "adopted: the step 7 chain with an extra tail is refused"
has "script check" "$OUT" "adopted: names the changed check script"
adq aq4 "" "tsc --noEmit --skipLibCheck" ""; fpe "$d" 1 "adopted: the project line moved to check:project in a different form is refused"
adq aq5 "" "" ""; printf '\n// local edit\n' >> "$d/layers.config.mjs"; adnext "$d" edit
fpe "$d" 1 "adopted: an edited layers.config.mjs is refused"
fi
if unit_on adopt-first-push; then
# Control: a scaffold in one commit with a weakened config is still refused.
fpw ad0 vite-react .jscpd.json 's/"threshold": *[0-9]*/"threshold": 10/' "adopt control: a scaffold in one commit with duplication threshold 10 is refused"
has "WEAKENED" "$OUT" "adopt control: names the weakening"
# The project's own threshold from before adoption passes; the same file with no legacy copy is refused.
ads ad1 vite-react 10 0; fpe "$d" 0 "adopted: the project's own duplication threshold 10 from before adoption passes"
ads ad2 vite-react 10 1; fpe "$d" 1 "adopted: a threshold 10 file the legacy history never had is refused"
# Weakened after adoption, before the first push; strengthened after adoption.
ads ad3 vite-react 10 0; sed -i.bak 's/"threshold": *10/"threshold": 20/' "$d/.jscpd.json"; rm -f "$d/.jscpd.json.bak"; adnext "$d" weaken
fpe "$d" 1 "adopted: a threshold raised from 10 to 20 after adoption is refused"
has "WEAKENED" "$OUT" "adopted: names the weakening after adoption"
ads ad4 vite-react 10 0; sed -i.bak 's/"threshold": *10/"threshold": 5/' "$d/.jscpd.json"; rm -f "$d/.jscpd.json.bak"; adnext "$d" strengthen
fpe "$d" 0 "adopted: a stricter threshold after adoption passes"
# The adoption record deleted, or a seeded gate edited together with its manifest entry.
ads ad5 vite-react 10 0; git_ "$d" rm -q .claude/harness.json; git_ "$d" commit -q -m drop
nb_run "$d"; check 1 "$EC" "adopted: a deleted manifest is refused with exit 1 ($OUT)"
ads ad6 vite-react 10 0; printf '\n# weakened\n' >> "$d/scripts/check-docs.sh"
python3 -I - "$d" "$(sha "$d/scripts/check-docs.sh")" <<'ADPY'
import re, sys
p, h = sys.argv[1:3]
m = p + "/.claude/harness.json"
s = open(m).read()
s, n = re.subn(r'("scripts/check-docs.sh": \{[^}]*?"origin_hash": ")[0-9a-f]{64}', r"\g<1>" + h, s, count=1)
if n != 1:
    sys.exit("manifest entry not found")
open(m, "w").write(s)
ADPY
adnext "$d" edit; fpe "$d" 1 "adopted: a seeded gate edited together with its manifest entry is refused"
# the legacy copy (the commit before adoption) is the reference for every kind it has, also when the adoption commit itself changes the config.
ads ad9 vite-react 3 0 50; fpe "$d" 1 "adopted: a threshold weakened inside the adoption commit (legacy 3, adoption 50) is refused"
has "was 3, now 50" "$OUT" "adopted: names legacy 3 and adopted 50"
ads ad10 vite-react 3 0; fpe "$d" 0 "adopted: the legacy threshold 3 left unchanged passes"
lacks "NOTE first push" "$OUT" "adopted: a legacy config at the seeded floor prints no notice"
ads ad11 vite-react 2 0; fpe "$d" 0 "adopted: a legacy threshold 2, stricter than the floor, passes"
lacks "NOTE first push" "$OUT" "adopted: a legacy config above the floor prints no notice"
ads ad12 vite-react 10 0; fpe "$d" 0 "adopted: a legacy threshold 10 below the floor passes on a first push"
has "NOTE first push" "$OUT" "adopted: the legacy threshold 10 is listed for a human"
has ".jscpd.json" "$OUT" "adopted: the notice names the file"
n=$(printf '%s\n' "$OUT" | grep -c '^  [^ ]'); check 1 "$n" "adopted: the notice lists exactly one kind"
ads ad13 vite-react 10 1; fpe "$d" 1 "adopted: a config the legacy lacked is held to the floor"
lacks "NOTE first push" "$OUT" "adopted: a refused new config is not listed as legacy"
# The manifest added in a merge commit is anchored at the merge (git shows its first-parent diff), so it is handled as an adoption: the first parent is the legacy copy.
adm ad14 vite-react 10; fpe "$d" 0 "adopted: a manifest added in a merge commit takes the first parent as the legacy copy and accepts its old value"
has "NOTE first push" "$OUT" "adopted: a merge-added manifest lists the legacy value below the floor"
adm ad15 vite-react 3; fpe "$d" 0 "adopted: a manifest added in a merge commit with a seeded config passes"
lacks "NOTE first push" "$OUT" "adopted: a merge-added manifest at the floor lists nothing"
# A git call that fails is never read as "no remote" or "no upstream": the ratchet exits 2 naming the call.
ADSHIM="$T/adshim"; mkdir -p "$ADSHIM"
ADGIT=$(command -v git)
cat > "$ADSHIM/git" <<ADSHIMEND
#!/bin/sh
case " \$* " in *"\$SHIM_FAIL"*) echo "shim: git \$* failed" >&2; exit 128 ;; esac
exec "$ADGIT" "\$@"
ADSHIMEND
chmod +x "$ADSHIM/git"
ads ad16 vite-react 3 0
for pair in "for-each-ref|cannot list the remote-tracking refs" "--git-path shallow|cannot locate the shallow file" "symbolic-ref|cannot read the current branch"; do
  OUT=$(cd "$d" && clean env "PATH=$ADSHIM:$PATH" "SHIM_FAIL=${pair%%|*}" bash "$TPL/gate-ratchet.sh" auto 2>&1); EC=$?
  check 2 "$EC" "ratchet: a failing git call '${pair%%|*}' exits 2 ($OUT)"
  has "${pair#*|}" "$OUT" "ratchet: a failing git call '${pair%%|*}' is named"
done
# git config --get exits 128 for an unreadable config: not "unset".
OUT=$(cd "$d" && clean env "PATH=$ADSHIM:$PATH" "SHIM_FAIL=config --get branch.main.merge" bash "$TPL/gate-ratchet.sh" auto 2>&1); EC=$?
check 2 "$EC" "ratchet: a failing git config --get exits 2 ($OUT)"
has "cannot read the git config of branch main" "$OUT" "ratchet: a failing git config --get is named"
# every config kind the legacy history had must still exist at HEAD, whatever source files HEAD has.
ads ad17 vite-react 3 0; git_ "$d" rm -q -r .jscpd.json src; adnext "$d" drop
fpe "$d" 1 "adopted: the legacy duplication config and src deleted is refused"
has "legacy jscpd config was deleted" "$OUT" "adopted: names the deleted legacy config"
ads ad17c vite-react 3 0; git_ "$d" rm -q -r src; adnext "$d" dropsrc
fpe "$d" 0 "adopted: control, src deleted with the duplication config kept passes"
ads ad18 vite-react 3 0; git_ "$d" rm -q .jscpd.json; git_ "$d" mv src lib; adnext "$d" movesrc
fpe "$d" 1 "adopted: the duplication config deleted with src moved to lib is refused"
has "legacy jscpd config was deleted" "$OUT" "adopted: names the deleted legacy config after src moved to lib"
ads ad18c vite-react 3 0; git_ "$d" mv src lib; adnext "$d" movesrc
fpe "$d" 0 "adopted: control, src moved to lib with the duplication config kept passes"
# The no-base path reads the same fetch record and reflog as the change-size gate.
adfetch ad19; fpe "$d" 2 "adopted: a non-empty FETCH_HEAD with the remote and refs deleted is not a first push"
has "FETCH_HEAD shows a fetch" "$OUT" "adopted: names the fetch record"
ads ad20 vite-react 3 0; rm -rf "$T/adempty.git"; git init -q --bare -b main "$T/adempty.git"
git_ "$d" remote add origin "$T/adempty.git"; git_ "$d" fetch -q origin
fpe "$d" 0 "adopted: control, fetching a newly added empty remote is still a first push"
# The documented route for a cloned project that lost its origin: the commit before the adoption commit as the base ref.
ads ad22 vite-react 3 0
OUT=$(cd "$d" && clean bash "$TPL/gate-ratchet.sh" HEAD~1 2>&1); EC=$?
check 0 "$EC" "adopted: the ratchet with the pre-adoption commit as base passes ($OUT)"
ads ad22b vite-react 3 0; adrl "$d" "pull: ff"
OUT=$(cd "$d" && clean bash "$TPL/gate-ratchet.sh" HEAD~2 2>&1); EC=$?
check 0 "$EC" "adopted: the ratchet with the pre-adoption commit as base passes after a pull reflog line ($OUT)"
n19=0
for m in "pull: ff" "fetch origin: x" "merge origin/main: m"; do
  n19=$((n19 + 1)); ads "ad21$n19" vite-react 3 0
  adrl "$d" "$m"
  fpe "$d" 2 "adopted: a HEAD reflog entry '$m' is not a first push"
  has "HEAD reflog shows" "$OUT" "adopted: names the reflog"
done
# Second push: with a base the normal path judges the change.
ads ad7 vite-react 10 0; git -C "$d" update-ref refs/remotes/origin/main HEAD
sed -i.bak 's/"threshold": *10/"threshold": 20/' "$d/.jscpd.json"; rm -f "$d/.jscpd.json.bak"; adnext "$d" weaken
nb_run "$d"; check 1 "$EC" "adopted: a second push judges a weakening against its base ($OUT)"
has "WEAKENED" "$OUT" "adopted: the second push names the weakening"
# Change size on a first push.
CS="$SHARED/template/scripts/check-change-size.sh"
ads ad8 vite-react 10 0
OUT=$(cd "$d" && clean bash "$CS" 2>&1); EC=$?; check 0 "$EC" "change size: a first push with no base branch is a note ($OUT)"
has "first push" "$OUT" "change size: says it is a first push"
OUT=$(cd "$d" && clean bash "$CS" origin/main 2>&1); EC=$?; check 2 "$EC" "change size: a named base that is missing still fails closed"
OUT=$(cd "$d" && BASE_REF=origin/main clean bash "$CS" 2>&1); EC=$?; check 2 "$EC" "change size: BASE_REF naming a missing base still fails closed"
OUT=$(cd "$d" && env -u TF_BUILD -u CI GITHUB_ACTIONS=true bash "$CS" 2>&1); EC=$?; check 2 "$EC" "change size: CI with no base fails closed"
git -C "$d" update-ref refs/remotes/origin/other HEAD
OUT=$(cd "$d" && clean bash "$CS" 2>&1); EC=$?; check 2 "$EC" "change size: a remote-tracking ref without origin/main fails closed"
fi

if unit_on adopt-first-push-proof; then
# Revert proof: without the adoption reference an adopted first push meets the seeded floors again; without the first-push rule the size gate exits 2.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-noadopt.sh" <<'ADPY'
import sys
s = open(sys.argv[1]).read()
a = "  fp_b=$par\n"
assert a in s
open(sys.argv[2], "w").write(s.replace(a, '  fp_b=""\n', 1))
ADPY
ads adr vite-react 10 0
(cd "$d" && clean bash "$T/ratchet-noadopt.sh" auto > "$T/noadopt.out" 2>&1); EC=$?
check 1 "$EC" "adopt revert proof: without the adoption reference the legacy threshold is refused ($(head -c 200 "$T/noadopt.out"))"
sed 's/&& first_push; then/\&\& false; then/' "$SHARED/template/scripts/check-change-size.sh" > "$T/cs-nofp.sh"
OUT=$(cd "$d" && clean bash "$T/cs-nofp.sh" 2>&1); EC=$?
check 2 "$EC" "adopt revert proof: without the first-push rule the size gate exits 2 ($OUT)"
# Revert proof: comparing the adoption commit with HEAD instead of the legacy commit lets a weakening made in the adoption commit pass.
python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-avsh.sh" <<'ADPY'
import sys
s = open(sys.argv[1]).read()
a = 'git ls-tree -r --name-only -z "$fp_b"'
b = 'fp_collect "$fp_b"'
assert s.count(a) == 1 and s.count(b) == 1
open(sys.argv[2], "w").write(s.replace(a, 'git ls-tree -r --name-only -z "$fp_a"', 1).replace(b, 'fp_collect "$fp_a"', 1))
ADPY
ads adr2 vite-react 3 0 50
(cd "$d" && clean bash "$T/ratchet-avsh.sh" auto > "$T/avsh.out" 2>&1); EC=$?
check 0 "$EC" "adopt revert proof: comparing the adoption commit with HEAD lets the weakened adoption through ($(head -c 200 "$T/avsh.out"))"
# Revert proof: without the notice block the below-floor legacy config is silent.
sed "s/if \\[ -s \"\\\$wd\\/fp.legacy\" \\]; then/if false; then/" "$SHARED/template/scripts/gate-ratchet.sh" > "$T/ratchet-nonote.sh"
ads adr3 vite-react 10 0
(cd "$d" && clean bash "$T/ratchet-nonote.sh" auto > "$T/nonote.out" 2>&1); EC=$?
lacks "NOTE first push" "$(cat "$T/nonote.out")" "adopt revert proof: without the notice block nothing is listed"
# Revert proofs: each mutated ratchet lets its own probe through.
adproof() { # adproof <name> <old> <new> <probe setup function>
  python3 - "$SHARED/template/scripts/gate-ratchet.sh" "$T/ratchet-$1.sh" "$2" "$3" <<'ADPY'
import sys
s = open(sys.argv[1]).read()
if s.count(sys.argv[3]) != 1:
    sys.exit("mutation target not found once: " + sys.argv[3])
open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))
ADPY
  "$4"
  (cd "$d" && clean bash "$T/ratchet-$1.sh" auto > "$T/$1.out" 2>&1); EC=$?
  check 0 "$EC" "adopt revert proof: without the $1 rule its probe passes ($(head -c 200 "$T/$1.out"))"
}
pr_del() { ads adr4 vite-react 3 0; git_ "$d" rm -q -r .jscpd.json src; adnext "$d" drop; }
pr_fh() { adfetch adr5; }
pr_rl() { ads adr6 vite-react 3 0; adrl "$d" "pull: ff"; }
dl='$'
adproof deleted-legacy "[ -n \"${dl}fp_b\" ] && [ -s \"${dl}wd/fp.nB.${dl}k\" ] && [ ! -s \"${dl}wd/fp.n.${dl}k\" ]; then" 'false; then' pr_del
adproof fetch-head "[ ! -s \"${dl}fh\" ] || die \"FETCH_HEAD shows" 'true || die "FETCH_HEAD shows' pr_fh
adproof reflog "reflog_msgs=${dl}(git reflog show --format=%gs HEAD) ||" "reflog_msgs=${dl}(true) ||" pr_rl
fi

# Self-check: the run met every unit it was asked for, and each one in UNITS has a block.
want=$(printf '%s\n' "$SEL" | tr ' ' '\n' | grep -c .)
if [ "$want" != "$RAN" ]; then FAIL=$((FAIL + 1)); echo "FAIL: $RAN units ran but $want were selected"; fi
for u in $(printf '%s ' "$UNITS" | sed 's/:[0-9]*//g'); do
  case "$SEEN" in *" $u "*) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: unit $u is listed in UNITS but has no block" ;; esac
done
echo "seeded-adopt: $PASS passed, $FAIL failed ($RAN units)"
[ "$FAIL" -eq 0 ]
