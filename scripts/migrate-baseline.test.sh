#!/usr/bin/env bash
# Behavioural test for skills/scaffold/shared/template/scripts/gate-baseline.sh (format v3: a count per gate and file), gate-baselined.sh and the bare --baseline of harness-refresh.sh.
# Each behaviour has a clean control and a case that fails when the behaviour is reverted. No network; the tools are stubs.
set -u
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
# fixtures are not installed or built; the build preflight refusal is tested in migrate-baseline (NB cases)
export TC_REFRESH_SKIP_BUILD_CHECK=1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
G="$ROOT/skills/scaffold/shared/template/scripts/gate-baseline.sh"
REFRESH="$ROOT/skills/migrate/general/harness-refresh.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/gbtest.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "${T:?}"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output: $3"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output"; fail=1 ;; *) echo "ok   $1" ;; esac; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
treehash() { (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf '%s L %s\n' "$f" "$(readlink "$f")"; else printf '%s %s\n' "$f" "$(sha "$f")"; fi; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }
gitc() { git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t "$@"; }

# gb <dir> <args...>: run the helper on a project dir; stdin is the gate output.
gb() { local d=$1; shift; bash "$G" -C "$d" "$@" 2>&1; }
newproj() { mkdir -p "$T/$1"; echo "$T/$1"; }
BL=.claude/gate-baseline.txt
tab=$(printf '\t')
HEADER_LINE='# templatecentral gate baseline v3'
# nent <file>: the number of entry lines.
nent() { tail -n +2 "$1" | grep -c .; }
# nentx <file>: the entry lines of every gate except docs. A refresh records the project's docs findings too (the seeded docs/harness.md names files this fixture lacks); these checks count the lint entries.
nentx() { tail -n +2 "$1" | grep -v '^docs	' | grep -c .; }

OLD='src/a.ts:3:1: Unexpected any [Error/no-any]
src/a.ts:9:5: Unused variable x [Error/no-unused]
src/b.ts:1:1: Missing return type [Error/types]'


# ---- unit: record, check, prune, growth, corrupt file ----
P=$(newproj rec)
out=$(printf '%s\n\n3 problems\n' "$OLD" | gb "$P" record lint colon); check "record exits 0" 0 $?
contains "record counts findings" "lint recorded 3 finding(s) in 2 file(s)" "$out"
h1=$(sha "$P/$BL")
check "file starts with the header" "$HEADER_LINE" "$(head -n 1 "$P/$BL")"
contains "entry is gate, file, count" "lint${tab}src/a.ts${tab}2" "$(cat "$P/$BL")"
absent "no message and no line number in the file" "Unexpected" "$(cat "$P/$BL")"
printf '%s\n' "$OLD" | gb "$P" record lint colon >/dev/null; check "rerun exits 0" 0 $?
check "rerun leaves the file byte-identical" "$h1" "$(sha "$P/$BL")"
gb "$P" validate >/dev/null; check "validate passes on a recorded file" 0 $?
check "entries sorted" "$(tail -n +2 "$P/$BL")" "$(tail -n +2 "$P/$BL" | LC_ALL=C sort -t "$tab" -k1,1 -k2,2)"

# an unchanged project passes, a new finding fails
out=$(printf '%s\n' "$OLD" | gb "$P" check lint colon); check "control: unchanged findings pass" 0 $?
contains "control says ok" "lint ok (no new finding)" "$out"
out=$(printf '%s\nsrc/c.ts:4:2: Unexpected any [Error/no-any]\n' "$OLD" | gb "$P" check lint colon); check "a new finding in a new file fails" 1 $?
contains "new finding is named with both counts" "NEW lint: src/c.ts: 1 finding(s), baseline 0" "$out"
out=$(printf '%s\nsrc/b.ts:12:1: Another [Error/other]\n' "$OLD" | gb "$P" check lint colon); check "a new finding in a recorded file fails" 1 $?
contains "the count is reported" "src/b.ts: 2 finding(s), baseline 1" "$out"
# line numbers do not matter
MOVED='src/a.ts:103:1: Unexpected any [Error/no-any]
src/a.ts:109:5: Unused variable x [Error/no-unused]
src/b.ts:51:1: Missing return type [Error/types]'
printf '%s\n' "$MOVED" | gb "$P" check lint colon >/dev/null; check "moved findings pass" 0 $?
printf '%s\n' "$OLD" | sed 's#src/b.ts#src/renamed.ts#' | gb "$P" check lint colon >/dev/null; check "a renamed file counts as new" 1 $?
out=$(printf 'a.ts:1:1: x\n' | gb "$P" check lint colon --rc 0); check "rc 0 does not hide a new finding" 1 $?

# a fixed finding passes, is reported, and prune lowers the count
FIXED=$(printf '%s\n' "$OLD" | sed '/Missing return/d')
out=$(printf '%s\n' "$FIXED" | gb "$P" check lint colon); check "a fixed finding passes" 0 $?
contains "fixed finding is removable" "REMOVABLE lint: src/b.ts: baseline 1, found 0" "$out"
# the same hint is not repeated: the second run names the count and not the file again, and a changed set prints in full again
gitc -C "$P" rev-parse --git-dir >/dev/null 2>&1 || { gitc -C "$P" init -q; }
printf '%s\n' "$FIXED" | gb "$P" check lint colon >/dev/null
out=$(printf '%s\n' "$FIXED" | gb "$P" check lint colon)
contains "removable hint, repeat run: the count line stays" "fewer findings than recorded" "$out"
absent "removable hint, repeat run: the per-file line is not printed again" "REMOVABLE lint: src/b.ts" "$out"
out=$(printf '%s\n' "$FIXED" | sed '/Unused/d' | gb "$P" check lint colon)
contains "removable hint, set changed: printed in full again" "REMOVABLE lint: src/b.ts" "$out"
absent "control: nothing removable when all still present" "REMOVABLE" "$(printf '%s\n' "$OLD" | gb "$P" check lint colon)"
# an empty set stores no key: the same set coming back prints in full again (the OLD run above emptied the set)
printf '%s\n' "$FIXED" | gb "$P" check lint colon >/dev/null
out=$(printf '%s\n' "$FIXED" | gb "$P" check lint colon); absent "empty set control: an unchanged set is not repeated" "REMOVABLE lint: src/b.ts" "$out"
printf '%s\n' "$OLD" | gb "$P" check lint colon >/dev/null
out=$(printf '%s\n' "$FIXED" | gb "$P" check lint colon); contains "empty set: the returning set prints in full again" "REMOVABLE lint: src/b.ts" "$out"
# the stored key of a gate is dropped by line start: a gate whose name ends in this gate's name keeps its key
seenf="$(gitc -C "$P" rev-parse --absolute-git-dir)/tc-gate-baseline-removable-seen"
printf 'xlint 111-222\n' >>"$seenf"
printf '%s\n' "$FIXED" | sed '/Unused/d' | gb "$P" check lint colon >/dev/null
contains "suffix gate: the key of a gate ending in this gate's name is kept" "xlint 111-222" "$(cat "$seenf")"
check "suffix gate: this gate has exactly one key line" 1 "$(grep -c '^lint ' "$seenf")"
cp "$P/$BL" "$T/before-prune.txt"
out=$(printf '%s\nsrc/new.ts:1:1: Brand new [Error/new]\n' "$FIXED" | gb "$P" prune lint colon); check "prune exits 0" 0 $?
contains "prune reports" "pruned: 1 file(s) removed, 0 lowered" "$out"
check "prune removed the fixed entry" 1 "$(nent "$P/$BL")"
absent "prune did not add the new finding" "new.ts" "$(cat "$P/$BL")"
printf '%s\n' "$OLD" | gb "$P" check lint colon >/dev/null; check "after prune the removed finding is new again" 1 $?
cp "$T/before-prune.txt" "$P/$BL"
printf 'src/a.ts:1:1: One [Error/e]\n%s\n' "$(printf '%s\n' "$OLD" | sed '/src\/a.ts/d')" | gb "$P" prune lint colon >/dev/null
contains "prune lowers a count" "lint${tab}src/a.ts${tab}1" "$(cat "$P/$BL")"
printf '%s\nsrc/a.ts:40:1: Third [Error/three]\n' "$OLD" | gb "$P" prune lint colon >/dev/null
contains "prune never raises a count" "lint${tab}src/a.ts${tab}1" "$(cat "$P/$BL")"

# record refuses to raise, rebaseline is the documented way
cp "$T/before-prune.txt" "$P/$BL"
out=$(printf '%s\nsrc/a.ts:40:1: Third [Error/three]\n' "$OLD" | gb "$P" record lint colon); check "record refuses a higher count" 1 $?
check "refused record left the file alone" "$(sha "$T/before-prune.txt")" "$(sha "$P/$BL")"
printf '%s\nsrc/a.ts:40:1: Third [Error/three]\n' "$OLD" | gb "$P" rebaseline lint colon >/dev/null; check "rebaseline raises the count" 0 $?
contains "the raised count is in the file" "lint${tab}src/a.ts${tab}3" "$(cat "$P/$BL")"

# growth is flagged for the gate ratchet
G1=$(newproj grow)
(cd "$G1" && git init -q -b main) >/dev/null 2>&1
commit() { (cd "$G1" && git add -A && gitc commit -qm "$1"); }
printf '%s\n' "$OLD" | gb "$G1" record lint colon >/dev/null
commit base
gb "$G1" growth HEAD >/dev/null; check "control: no change is not growth" 0 $?
printf '%s\n' "$FIXED" | gb "$G1" prune lint colon >/dev/null; commit shrink
gb "$G1" growth HEAD~1 >/dev/null; check "control: a shrink is not growth" 0 $?
printf 'src/c.ts:1:1: Added [Error/added]\n' | gb "$G1" record types colon >/dev/null
commit "new gate"
out=$(gb "$G1" growth HEAD~1); check "a new entry is growth" 1 $?
contains "growth line uses the ratchet format" "WEAKENED .claude/gate-baseline.txt: the baseline grew: types src/c.ts (0 -> 1)" "$out"
sed "s/^lint${tab}src\/a.ts${tab}2\$/lint${tab}src\/a.ts${tab}5/" "$G1/$BL" >"$T/raised.txt" && cp "$T/raised.txt" "$G1/$BL"
commit raise
out=$(gb "$G1" growth HEAD~1); check "a raised count is growth" 1 $?
contains "raised count names both numbers" "(2 -> 5)" "$out"
G2=$(newproj intro)
(cd "$G2" && git init -q -b main && echo x >f && git add -A && gitc commit -qm base) >/dev/null 2>&1
printf '%s\n' "$OLD" | gb "$G2" record lint colon >/dev/null
(cd "$G2" && git add -A && gitc commit -qm intro)
out=$(gb "$G2" growth HEAD~1); check "introducing the file is growth" 1 $?
contains "introduction is explained" "new in this change" "$out"
printf 'garbage\n' >"$G2/$BL"; (cd "$G2" && git add -A && gitc commit -qm bad)
out=$(gb "$G2" growth HEAD~1); check "an unreadable head file exits 2" 2 $?
contains "unreadable line is in the ratchet format" "UNREADABLE .claude/gate-baseline.txt" "$out"

# a missing or corrupt file fails closed
M=$(newproj missing)
out=$(printf '%s\n' "$OLD" | gb "$M" check lint colon); check "missing file fails" 2 $?
contains "missing file is named" "is missing" "$out"
C=$(newproj corrupt)
printf '%s\n' "$OLD" | gb "$C" record lint colon >/dev/null
printf '%s\n' "$OLD" | gb "$C" check lint colon >/dev/null; check "control: intact file passes" 0 $?
cp "$C/$BL" "$T/good.txt"
# corrupt <shell command>: restore the good file, damage it with the command, run a check, print its exit code.
corrupt() { rm -f "${C:?}/${BL:?}"; cp "$T/good.txt" "$C/$BL"; sh -c "$1"; printf '%s\n' "$OLD" | gb "$C" check lint colon >/dev/null; echo $?; }
check "unsorted file fails" 2 "$(corrupt "{ head -n 1 '$T/good.txt'; tail -n +2 '$T/good.txt' | sort -r; } >'$C/$BL'")"
check "duplicate entry fails" 2 "$(corrupt "{ cat '$T/good.txt'; tail -n 1 '$T/good.txt'; } >'$C/$BL'")"
check "bad count fails" 2 "$(corrupt "sed 's/${tab}[0-9]*\$/${tab}x/' '$T/good.txt' >'$C/$BL'")"
check "zero count fails" 2 "$(corrupt "sed 's/${tab}[0-9]*\$/${tab}0/' '$T/good.txt' >'$C/$BL'")"
check "missing header fails" 2 "$(corrupt "tail -n +2 '$T/good.txt' >'$C/$BL'")"
check "short line fails" 2 "$(corrupt "printf 'lint${tab}x\\n' >>'$C/$BL'")"
check "no final newline fails" 2 "$(corrupt "printf '%s' \"\$(cat '$T/good.txt')\" >'$C/$BL'")"
check "symlinked file fails" 2 "$(corrupt "rm '$C/$BL'; ln -s '$T/good.txt' '$C/$BL'")"
check "an old-format file fails" 2 "$(corrupt "{ echo '# templatecentral gate baseline v2'; tail -n +2 '$T/good.txt'; } >'$C/$BL'")"
check "control after restore passes" 0 "$(corrupt "true")"

# ---- adapters ----
S=$(newproj adapters)
TSC='src/x.ts(3,7): error TS2322: Type string is not assignable to type number.
  Types are incompatible here.
src/y.ts(10,1): error TS2304: Cannot find name foo.

Found 2 errors in 2 files.'
printf '%s\n' "$TSC" | gb "$S" record types tsc >/dev/null; check "tsc record exits 0" 0 $?
check "tsc: one entry per file" 2 "$(nent "$S/$BL")"
printf '%s\n' "$TSC" | gb "$S" check types tsc >/dev/null; check "tsc control passes" 0 $?
printf '%s\n' "$TSC" | sed 's/(3,7)/(33,7)/' | gb "$S" check types tsc >/dev/null; check "tsc moved finding passes" 0 $?
printf '%s\n%s\n' "$TSC" 'src/z.ts(1,1): error TS1005: expected.' | gb "$S" check types tsc >/dev/null; check "tsc new finding fails" 1 $?
PYR='/abs/proj/app/m.py
  /abs/proj/app/m.py:4:5 - error: "x" is not defined (reportUndefinedVariable)
1 error, 0 warnings, 0 informations'
PY=$(newproj pyadapter)
printf '%s\n' "$PYR" | gb "$PY" record types pyright >/dev/null; check "pyright record" 0 $?
printf '%s\n' "$PYR" | sed 's/4:5/40:5/' | gb "$PY" check types pyright >/dev/null; check "pyright moved finding passes" 0 $?
printf '%s\n%s\n' "$PYR" '  /abs/proj/app/n.py:1:1 - error: "y" is not defined (reportUndefinedVariable)' | gb "$PY" check types pyright >/dev/null; check "pyright new finding fails" 1 $?
out=$(printf '%s\n' "$PYR" | gb "$PY" record pyr pyright); check "record refuses a gate the ratchet does not know" 2 $?
contains "the unknown gate is named" "unknown gate 'pyr'" "$out"
out=$(printf '%s\n' "$OLD" | gb "$S" check lint colon); check "a gate with no entries blocks every finding" 1 $?
SP=$(newproj "sp ace")
SPP=$(cd "$SP" && pwd -P)
printf 'src/my file.ts:2:2: Bad name [Error/n]\n%s/src/abs path.ts:1:1: Abs [Error/a]\n' "$SPP" | gb "$SP" record lint colon >/dev/null; check "record with spaces" 0 $?
contains "absolute path is made relative" "lint${tab}src/abs path.ts${tab}1" "$(cat "$SP/$BL")"
printf 'src/my file.ts:7:2: Bad name [Error/n]\n' | gb "$SP" check lint colon >/dev/null; check "spaces: old finding passes" 0 $?
printf 'src/my file.ts:7:2: Bad name [Error/n]\nsrc/other file.ts:1:1: Bad name [Error/n]\n' | gb "$SP" check lint colon >/dev/null; check "spaces: new finding fails" 1 $?

# types records only what push and CI type-check (pyright src/), so a test/ error is not debt
TS=$(newproj pyscope)
mkdir -p "$TS/src" "$TS/test" "$TS/.venv/bin"
: >"$TS/pyrightconfig.json"
cat >"$TS/.venv/bin/pyright" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_SRC"
[ "${1:-}" = src/ ] || printf '  %s/test/t.py:1:1 - error: test only (rule)\n' "$PWD"
[ -s "$STUB_SRC" ] && exit 1; exit 0
STUB
chmod +x "$TS/.venv/bin/pyright"
printf '  %s/src/a.py:1:1 - error: old (rule)\n' "$(cd "$TS" && pwd -P)" >"$T/src-old.txt"
runpy() { STUB_SRC="$1" bash "$G" -C "$TS" run "$2" types 2>&1; }
out=$(runpy "$T/src-old.txt" record); check "types record exits 0" 0 $?
check "types records the src error only" "types${tab}src/a.py${tab}1" "$(tail -n +2 "$TS/$BL")"
out=$(runpy "$T/src-old.txt" check); check "types check passes on the recorded state" 0 $?
{ cat "$T/src-old.txt"; printf '  %s/src/b.py:2:1 - error: new (rule)\n' "$(cd "$TS" && pwd -P)"; } >"$T/src-new.txt"
out=$(runpy "$T/src-new.txt" check); check "a new src type error still fails" 1 $?
contains "the new src error is named" "src/b.py" "$out"

# no src/: pyright runs with no path argument, so the whole project is type-checked
PF=$(newproj pynosrc)
mkdir -p "$PF/test" "$PF/.venv/bin"
: >"$PF/pyrightconfig.json"
cp "$TS/.venv/bin/pyright" "$PF/.venv/bin/pyright"
printf '  %s/a.py:1:1 - error: old (rule)\n' "$(cd "$PF" && pwd -P)" >"$T/nosrc.txt"
out=$(STUB_SRC="$T/nosrc.txt" bash "$G" -C "$PF" run record types 2>&1); check "no src/: types record exits 0" 0 $?
check "no src/: the whole project is checked" "types${tab}a.py${tab}1 types${tab}test/t.py${tab}1" "$(tail -n +2 "$PF/$BL" | tr '\n' ' ' | sed 's/ $//')"

# bundle-size with no manifest: an absolute BUNDLE_DIR is read as the gate reads it, and a frontend in a subfolder is never "not an app"
mkba() { local d; d=$(newproj "$1"); mkdir -p "$d/scripts"; printf '{}\n' >"$d/package.json"; cp "$ROOT/skills/scaffold/shared/template/scripts/lib.sh" "$d/scripts/"
  printf '#!/usr/bin/env bash\necho "check-bundle-size: vite-react emits 5000 bytes gzip of JS and CSS (5 KB rounded up)." >&2\nexit 1\n' >"$d/scripts/check-bundle-size.sh"; echo "$d"; }
BA=$(mkba bundleabs); mkdir -p "$BA/web"; : >"$BA/web/vite.config.ts"
out=$(BUNDLE_DIR="$BA/web" bash "$G" -C "$BA" run record bundle-size 2>&1); check "absolute BUNDLE_DIR: record exits 0" 0 $?
check "absolute BUNDLE_DIR: the bundle is recorded under a portable key" "bundle-size${tab}web${tab}5000" "$(tail -n +2 "$BA/$BL" 2>/dev/null)"
# the real gate reads that entry back with the same absolute BUNDLE_DIR
cp "$ROOT/skills/scaffold/shared/template/scripts/check-bundle-size.sh" "$BA/scripts/"
mkdir -p "$BA/web/dist" "$BA/.claude"; head -c 3000 /dev/urandom >"$BA/web/dist/a.js"; printf 'max_gzip_kb 1\n' >"$BA/.claude/bundle-budget.txt"; printf '{"stack": "vite-react"}\n' >"$BA/.claude/harness.json"
out=$(cd "$BA" && BUNDLE_DIR="$BA/web" bash scripts/check-bundle-size.sh 2>&1); check "absolute BUNDLE_DIR: the gate passes on the recorded entry" 0 $?
contains "absolute BUNDLE_DIR: it passes by the baseline" "within the adoption baseline" "$out"
# an entry an earlier release recorded under the absolute BUNDLE_DIR still counts
printf '# templatecentral gate baseline v3\nbundle-size\t%s\t5000\n' "$BA/web" >"$BA/$BL"
out=$(cd "$BA" && BUNDLE_DIR="$BA/web" bash scripts/check-bundle-size.sh 2>&1); check "absolute-key entry: the gate still passes" 0 $?
contains "absolute-key entry: it passes by the baseline" "within the adoption baseline" "$out"
printf '# templatecentral gate baseline v3\nbundle-size\t%s\t10\n' "$BA/web" >"$BA/$BL"
(cd "$BA" && BUNDLE_DIR="$BA/web" bash scripts/check-bundle-size.sh >/dev/null 2>&1); check "absolute-key entry: growth past it still fails" 1 $?
NP=$(mkba bundlenopkg); rm -f "$NP/package.json"; mkdir -p "$NP/web"; : >"$NP/web/vite.config.ts"
out=$(bash "$G" -C "$NP" run record bundle-size 2>&1)
contains "no root package.json: the subfolder frontend is not recorded" "gate-baseline: not recorded: bundle-size" "$out"
contains "no root package.json: the folder is named" "web; set BUNDLE_DIR" "$out"
rm -rf "$NP/web"
out=$(bash "$G" -C "$NP" run record bundle-size 2>&1)
contains "no root package.json and no frontend: not applicable" "no package.json" "$out"
absent "no root package.json and no frontend: nothing to record" "not recorded:" "$out"
for v in config dep; do
  BS=$(mkba "bundlesub-$v"); mkdir -p "$BS/apps/web"
  if [ "$v" = config ]; then : >"$BS/apps/web/next.config.mjs"; else printf '{"devDependencies":{"vite":"8"}}\n' >"$BS/apps/web/package.json"; fi
  out=$(bash "$G" -C "$BS" run record bundle-size 2>&1)
  contains "subfolder frontend ($v): NEXT names bundle-size" "gate-baseline: not recorded: bundle-size" "$out"
  contains "subfolder frontend ($v): the folder and BUNDLE_DIR are named" "apps/web; set BUNDLE_DIR" "$out"
done
BN=$(mkba bundlenone); mkdir -p "$BN/node_modules/x" "$BN/api"; : >"$BN/node_modules/x/vite.config.js"; printf '{"devDependencies":{"vitest":"4"}}\n' >"$BN/api/package.json"
out=$(bash "$G" -C "$BN" run record bundle-size 2>&1)
contains "no frontend: a dependency folder and vitest do not count" "not a Next.js or Vite app" "$out"
absent "no frontend: nothing to record" "not recorded:" "$out"
# a manifest (a refresh) does not hide a subfolder frontend, whatever stack it records, and naming the gate and recording nothing is not a pass
for st in nextjs nestjs fastapi vite-react none; do
  BM=$(mkba "bundleman-$st"); mkdir -p "$BM/web" "$BM/.claude"; : >"$BM/web/vite.config.ts"
  if [ "$st" = none ]; then printf '{"route": "adopt"}\n' >"$BM/.claude/harness.json"; else printf '{"stack": "%s"}\n' "$st" >"$BM/.claude/harness.json"; fi
  out=$(bash "$G" -C "$BM" run record bundle-size 2>&1); check "manifest ($st): record bundle-size that records nothing fails" 1 $?
  contains "manifest ($st): the subfolder frontend is listed" "gate-baseline: not recorded: bundle-size" "$out"
  contains "manifest ($st): the full command is printed" "BUNDLE_DIR=web bash scripts/gate-baseline.sh run record bundle-size" "$out"
  out=$(bash "$G" -C "$BM" run rebaseline bundle-size 2>&1); check "manifest ($st): rebaseline that records nothing fails" 1 $?
done
BM=$(mkba bundleman-api); mkdir -p "$BM/.claude"; printf '{"stack": "nestjs"}\n' >"$BM/.claude/harness.json"
out=$(bash "$G" -C "$BM" run record bundle-size 2>&1); check "backend with no frontend: nothing to record passes" 0 $?
contains "backend with no frontend: says why" "not a Next.js or Vite app" "$out"
# a BUNDLE_DIR that holds no frontend is a mistake, not "not an app", whatever the manifest records
for st in nestjs none absent; do
  for bad in missing empty; do
    BW=$(mkba "bundlewrong-$st-$bad"); mkdir -p "$BW/empty" "$BW/.claude"
    case "$st" in nestjs) printf '{"stack": "nestjs"}\n' >"$BW/.claude/harness.json" ;; none) printf '{"route": "adopt"}\n' >"$BW/.claude/harness.json" ;; esac
    for mode in record rebaseline; do
      out=$(BUNDLE_DIR=$bad bash "$G" -C "$BW" run "$mode" bundle-size 2>&1); check "BUNDLE_DIR $bad ($st): $mode fails" 1 $?
      contains "BUNDLE_DIR $bad ($st): $mode names the folder" "BUNDLE_DIR '$bad' holds no Next.js or Vite frontend" "$out"
    done
  done
done
# the printed command, run as printed, records the bundle; the message counts bytes, not findings
BC=$(mkba bundlecmd); mkdir -p "$BC/apps/web"; : >"$BC/apps/web/vite.config.ts"
out=$(bash "$G" -C "$BC" run record bundle-size 2>&1)
cmd=$(printf '%s\n' "$out" | sed -n 's/.*then run: \(BUNDLE_DIR=.*run record bundle-size\).*/\1/p')
contains "NEXT command names the subfolder" "BUNDLE_DIR=apps/web " "$cmd "
cp "$G" "$BC/scripts/"
out=$(cd "$BC" && eval "$cmd" 2>&1); check "the printed command exits 0" 0 $?
check "the printed command records the entry" "bundle-size${tab}apps/web${tab}5000" "$(tail -n +2 "$BC/$BL")"
contains "bundle-size message counts bytes" "bundle-size recorded 5000 gzip byte(s) for 1 frontend folder(s)" "$out"
absent "bundle-size message has no finding count" "finding(s)" "$out"
out=$(BUNDLE_DIR=apps/web bash "$G" -C "$BC" run dry bundle-size 2>&1)
contains "bundle-size dry run counts bytes" "bundle-size would record 5000 gzip byte(s) for 1 frontend folder(s)" "$out"
# every gate in one run (the refresh) still exits 0 and lists what was not recorded
BA2=$(mkba bundleall); mkdir -p "$BA2/web"; : >"$BA2/web/vite.config.ts"
out=$(bash "$G" -C "$BA2" run record 2>&1); check "record of every gate with an unrecorded bundle exits 0" 0 $?
contains "record of every gate lists bundle-size" "not recorded: " "$out"

# a crashed tool is never a clean run
out=$(printf 'Error: Cannot find module eslint.config.js\n' | gb "$P" check lint colon --rc 2); check "a crashed tool fails" 1 $?
gb "$P" check lint colon --rc 2 </dev/null >/dev/null; check "rc 2 with no output fails" 1 $?
cp "$T/before-prune.txt" "$P/$BL"
gb "$P" check lint colon --rc 0 </dev/null >/dev/null; check "rc 0 with no output passes (every finding fixed)" 0 $?
printf 'x\n' | gb "$M" record lint colon --rc 2 >/dev/null; check "record refuses a crashed run" 1 $?
exists=no; [ -e "$M/$BL" ] && exists=yes; check "a crashed record writes nothing" no "$exists"

# ---- run: the helper runs the project's tools itself (stubs) ----
R=$(newproj runproj)
mkdir -p "$R/node_modules" "$R/scripts" "$T/stubbin"
printf '{}\n' >"$R/package.json"; printf 'export default []\n' >"$R/eslint.config.mjs"; printf '{}\n' >"$R/tsconfig.json"
# The stub eslint behaves like ESLint 9: no unix formatter, -f json output built from the unix-style lines in $STUB_LINT.
cat >"$T/stubbin/unix2json.js" <<'JS'
var fs = require("fs"), by = {}, order = [], re = /^(.*?):([0-9]+):([0-9]+): (.*?)(?: \[(Error|Warning)(?:\/(.+))?\])?$/;
fs.readFileSync(process.argv[2], "utf8").split("\n").forEach(function (l) {
  var m = re.exec(l);
  if (!m) return;
  if (!by[m[1]]) { by[m[1]] = []; order.push(m[1]); }
  by[m[1]].push({ ruleId: m[6] || null, severity: m[5] === "Warning" ? 1 : 2, message: m[4], line: +m[2], column: +m[3] });
});
console.log(JSON.stringify(order.map(function (f) { return { filePath: f, messages: by[f] }; })));
JS
ln -sf "$(command -v node)" "$T/stubbin/node"
cat >"$T/stubbin/pnpm" <<'STUB'
#!/usr/bin/env bash
case "$2" in
  eslint) case " $* " in *" unix "*) echo "Error: Could not find formatter 'unix'" >&2; exit 2 ;; esac
    node "$(dirname "$0")/unix2json.js" "$STUB_LINT"; if [ -n "${STUB_LINT_RC:-}" ]; then exit "$STUB_LINT_RC"; fi; [ -s "$STUB_LINT" ] && exit 1; exit 0 ;;
  tsc) cat "$STUB_TSC"; [ -s "$STUB_TSC" ] && exit 2; exit 0 ;;
esac
exit 3
STUB
chmod +x "$T/stubbin/pnpm"
printf '%s\n' "$OLD" >"$T/lint.txt"; printf '%s\n' "$TSC" >"$T/tsc.txt"; : >"$T/empty.txt"
runh() { STUB_LINT="$T/lint.txt" STUB_TSC="$T/tsc.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R" run "$@" 2>&1; }
out=$(runh dry); check "run dry exits 0" 0 $?
contains "run dry reports lint" "lint would record 3 finding(s) in 2 file(s)" "$out"
contains "run dry reports types" "types would record 2 finding(s) in 2 file(s)" "$out"
exists=no; [ -e "$R/$BL" ] && exists=yes; check "run dry writes nothing" no "$exists"
out=$(runh record); check "run record exits 0" 0 $?
check "run record wrote both gates' entries" 4 "$(nent "$R/$BL")"
out=$(runh check); check "run check passes on the recorded state" 0 $?
printf '%s\nsrc/n.ts:1:1: New [Error/n]\n' "$OLD" >"$T/lint.txt"
out=$(runh check); check "run check fails on a new lint finding" 1 $?
printf '%s\n' "$FIXED" >"$T/lint.txt"
out=$(runh prune); check "run prune lowers after a fix" 0 $?
check "the fixed file left the baseline" 0 "$(grep -c "^lint${tab}src/b.ts" "$R/$BL")"
printf '%s\n' "$OLD" >"$T/lint.txt"
out=$(runh check); check "after prune the removed finding is new again" 1 $?
printf '%s\n' "$OLD" >"$T/lint.txt"
out=$(runh rebaseline); check "run rebaseline raises back to the current findings" 0 $?
out=$(runh check); check "run check passes after rebaseline" 0 $?
rm -rf "${R:?}/node_modules"
out=$(runh check); check "run check fails when a baselined tool cannot run" 1 $?
contains "skipped tool is explained" "cannot run here" "$out"
mkdir -p "$R/node_modules"
printf 'Error: crashed\n' >"$T/lint.txt"
out=$(STUB_LINT_RC=2 runh check); check "an eslint crash fails" 1 $?
printf '%s\n' "$OLD" >"$T/lint.txt"

# a gate with no entries still blocks new findings; a gate that does not apply is skipped
R2=$(newproj emptybl)
mkdir -p "$R2/node_modules" "$R2/.claude"
printf '{}\n' >"$R2/package.json"; printf 'export default []\n' >"$R2/eslint.config.mjs"; printf '{}\n' >"$R2/tsconfig.json"
printf '%s\n' "$HEADER_LINE" >"$R2/$BL"
runh2() { STUB_LINT="$T/lint2.txt" STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R2" run "$@" 2>&1; }
: >"$T/lint2.txt"
out=$(runh2 check); check "empty baseline, clean gate passes" 0 $?
printf 'a.ts:1:1: NEW [Error/new]\n' >"$T/lint2.txt"
out=$(runh2 check); check "empty baseline, new lint finding fails" 1 $?
contains "empty baseline names the finding" "NEW lint: a.ts" "$out"
rm -rf "${R2:?}/node_modules"
out=$(runh2 check); check "a configured gate whose tool cannot run fails even with no entries" 1 $?
rm -f "${R2:?}/eslint.config.mjs" "${R2:?}/tsconfig.json"
out=$(runh2 check); check "a gate that does not apply (no config) is skipped" 0 $?
contains "skip is explained" "does not apply" "$out"
R3=$(newproj wfproj)
mkdir -p "$R3/scripts" "$R3/.claude"
printf '#!/usr/bin/env bash\necho "check-workflows: no workflow or pipeline file found" >&2\nexit 1\n' >"$R3/scripts/check-workflows.sh"
printf '%s\n' "$HEADER_LINE" >"$R3/$BL"
PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R3" run check >/dev/null 2>&1; check "no workflow files: gate does not apply" 0 $?
mkdir -p "$R3/.github/workflows"; : >"$R3/.github/workflows/ci.yml"
PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R3" run check >/dev/null 2>&1; check "a workflow file makes the gate run, and its failure counts" 1 $?

# ---- harness-refresh: bare --baseline records, a dry run writes nothing ----
A=$(newproj adopt)
printf '{"dependencies":{"@nestjs/core":"1"}}\n' >"$A/package.json"; printf '{}\n' >"$A/nest-cli.json"
printf 'export default []\n' >"$A/eslint.config.mjs"; printf '{}\n' >"$A/tsconfig.json"; mkdir -p "$A/node_modules" "$A/src with space"
echo 'x' >"$A/src with space/f.ts"
printf 'node_modules\n' >"$A/.gitignore"
printf '{ "entry": ["scripts/*.mjs"] }\n' >"$A/knip.jsonc"; mkdir -p "$A/node_modules/.bin"
printf '#!/usr/bin/env bash\necho "{\\"issues\\":[]}"\n' >"$A/node_modules/.bin/knip"; chmod 755 "$A/node_modules/.bin/knip"
(cd "$A" && git init -q -b main && git add -A && gitc commit -qm init) >/dev/null 2>&1
refresh() { STUB_LINT="$T/lint.txt" STUB_TSC="$T/tsc.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$REFRESH" "$A" "$@" 2>&1; }
h0=$(treehash "$A")
out=$(refresh --baseline); contains "dry run prints what would be recorded" "lint would record 3 finding(s)" "$out"
check "dry run with --baseline writes nothing" "$h0" "$(treehash "$A")"
refresh >/dev/null
check "plain dry run writes nothing either" "$h0" "$(treehash "$A")"
bash "$REFRESH" "$A" --baseline "$T" >/dev/null 2>&1; check "--baseline <dir> without --apply still exits 2" 2 $?
bash "$REFRESH" "$A" --prune >/dev/null 2>&1; check "--prune alone exits 2" 2 $?
bash "$REFRESH" "$A" --apply --baseline --prune >/dev/null 2>&1; check "--prune without a file exits 2" 2 $?
out=$(refresh --apply --baseline)
contains "apply records lint" "lint recorded 3 finding(s)" "$out"
contains "apply records types" "types recorded 2 finding(s)" "$out"
exists=no; [ -f "$A/$BL" ] && exists=yes; check "apply wrote the baseline file" yes "$exists"
exists=no; [ -x "$A/scripts/gate-baseline.sh" ] && exists=yes; check "apply copied an executable helper" yes "$exists"
cmp -s "$G" "$A/scripts/gate-baseline.sh"; check "the copied helper is the plugin's" 0 $?
out=$(STUB_LINT="$T/lint.txt" STUB_TSC="$T/tsc.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$A/scripts/gate-baseline.sh" -C "$A" run check 2>&1); rc=$?; check "the project's own copy passes run check" 0 $rc; [ "$rc" = 0 ] || echo "$out"
h2=$(sha "$A/$BL")
(cd "$A" && git add -A && gitc commit -qm adopt)
out=$(refresh --apply --baseline)
check "a second apply keeps the baseline byte-identical" "$h2" "$(sha "$A/$BL")"
printf '%s\n' "$FIXED" >"$T/lint.txt"
out=$(refresh --apply --baseline --allow-dirty)
h3=$(sha "$A/$BL"); same=no; [ "$h3" = "$h2" ] && same=yes; check "a shrunk gate is re-recorded at the lower count" no "$same"
out=$(refresh --apply --baseline --prune --allow-dirty)
check "the file shrank with --prune" 1 "$(nentx "$A/$BL" | awk '{ print $1 - 2 }')"
printf '%s\nsrc/n.ts:1:1: New [Error/n]\n' "$FIXED" >"$T/lint.txt"
out=$(refresh --apply --baseline --prune --allow-dirty); check "--prune never adds a new finding" 0 "$(grep -c 'src/n.ts' "$A/$BL")"
printf '%s\n' "$OLD" >"$T/lint.txt"

# ---- the seeded wrapper scripts/gate-baselined.sh ----
WRAP="$ROOT/skills/scaffold/shared/template/scripts/gate-baselined.sh"
# mkwp <name>: a project with a workflows gate that prints two findings, a reader, a wrapper and no baseline yet.
mkwp() {
  local d; d=$(newproj "$1")
  mkdir -p "$d/scripts" "$d/.claude" "$d/.github/workflows"
  cp "$G" "$d/scripts/gate-baseline.sh"; cp "$WRAP" "$d/scripts/gate-baselined.sh"; cp "$(dirname "$G")/lib.sh" "$d/scripts/lib.sh"
  : >"$d/.github/workflows/ci.yml"
  printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\necho ".github/workflows/ci.yml:9: Add a permissions block" >&2\nexit 1\n' >"$d/scripts/check-workflows.sh"
  echo "$d"
}
wr() { (cd "$WP" && bash scripts/gate-baselined.sh "$@" 2>&1); }
WP=$(mkwp wrap)
WQ=$(mkwp wrapq)
printf '#!/usr/bin/env bash\necho passthrough\nexit 7\n' >"$WQ/scripts/check-workflows.sh"
out=$(cd "$WQ" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "no baseline file: the command runs unchanged, exit code kept" 7 $?
contains "no baseline file: its output is kept" "passthrough" "$out"
bash "$WP/scripts/gate-baseline.sh" -C "$WP" run record >/dev/null 2>&1; check "wrapper fixture: baseline recorded" 0 $?
check "wrapper fixture: one entry holding two findings" 1 "$(nent "$WP/$BL")"
wr workflows -- bash scripts/check-workflows.sh >/dev/null; check "recorded findings only: control passes" 0 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\necho ".github/workflows/ci.yml:9: Add a permissions block" >&2\necho ".github/workflows/ci.yml:12: Do not echo secrets" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "a new finding fails" 1 $?
contains "the new finding is counted" "NEW workflows: .github/workflows/ci.yml: 3 finding(s), baseline 2" "$out"
printf '#!/usr/bin/env bash\necho ".github/workflows/other.yml:9: Add a permissions block" >&2\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
wr workflows -- bash scripts/check-workflows.sh >/dev/null; check "a finding in another file fails" 1 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:30: Add a permissions block" >&2\necho ".github/workflows/ci.yml:31: Pin the action to a SHA" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
wr workflows -- bash scripts/check-workflows.sh >/dev/null; check "control: the same findings on other lines pass" 0 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "a fixed finding passes" 0 $?
contains "a fixed finding is reported" "REMOVABLE workflows" "$out"
printf '#!/usr/bin/env bash\nexit 0\n' >"$WP/scripts/check-workflows.sh"
wr workflows -- bash scripts/check-workflows.sh >/dev/null; check "all fixed passes" 0 $?
# a missing or corrupt baseline, or a missing reader, fails closed
WD=$(mkwp wrapbad)
bash "$WD/scripts/gate-baseline.sh" -C "$WD" run record >/dev/null 2>&1
printf 'junk\n' >"$WD/$BL"
(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh >/dev/null 2>&1); check "a corrupt baseline exits 2" 2 $?
bash "$WD/scripts/gate-baseline.sh" -C "$WD" run record >/dev/null 2>&1; printf '%s\n' "$HEADER_LINE" >"$WD/$BL"
rm "$WD/scripts/gate-baseline.sh"
(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh >/dev/null 2>&1); check "a baseline with no reader exits 2" 2 $?
WE=$(mkwp wrapdir)
mkdir "$WE/$BL"
(cd "$WE" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh >/dev/null 2>&1); check "a baseline that is not a file exits 2" 2 $?
# a baseline recorded in folder A matches in folder B
WF=$(mkwp wrapmv)
bash "$WF/scripts/gate-baseline.sh" -C "$WF" run record >/dev/null 2>&1
cp -R "$WF" "$T/wrapmv-copy"
(cd "$T/wrapmv-copy" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh >/dev/null 2>&1); check "a copied project passes with the same baseline" 0 $?

# wrapped tools: the wrapper pins the format and judges the output
# mkgp <name>: a project with the reader, the wrapper, stub tools in bin/ and no baseline.
mkgp() {
  local d; d=$(cd "$(newproj "$1")" && pwd)
  mkdir -p "$d/scripts" "$d/.claude" "$d/bin"
  cp "$G" "$d/scripts/gate-baseline.sh"; cp "$WRAP" "$d/scripts/gate-baselined.sh"; cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$d/scripts/seeded-files.sh"; cp "$(dirname "$G")/lib.sh" "$d/scripts/lib.sh"
  cat >"$d/bin/stub" <<'STUB'
#!/bin/sh
echo "$RUFF_OUTPUT_FORMAT|$*" >>"$STUBLOG"
if [ -n "$STUBERR" ]; then echo "$STUBERR" >&2; fi
if [ -f "$STUBOUT" ]; then cat "$STUBOUT"; fi
exit "${STUBRC:-1}"
STUB
  chmod +x "$d/bin/stub"
  for n in eslint ruff tsc pyright; do cp "$d/bin/stub" "$d/bin/$n"; done
  printf '#!/bin/sh\nshift\nexec "$@"\n' >"$d/bin/pnpm"; chmod +x "$d/bin/pnpm"
  echo "$d"
}
# tw <dir> <gate> <tool rc> <stdout file> <command...>: runs the wrapper with stub tools; the output is in $OUT, the arguments the tool saw in $dir/argv.log.
tw() {
  local d=$1 g=$2 trc=$3 sf=$4
  shift 4
  : >"$d/argv.log"
  OUT=$(cd "$d" && PATH="$d/bin:$PATH" STUBLOG="$d/argv.log" STUBOUT="$sf" STUBRC="$trc" STUBERR="${STUBERR:-}" bash scripts/gate-baselined.sh "$g" -- "$@" 2>&1)
  local rc=$?
  export OUT
  return "$rc"
}
KV=$(mkgp kverdict)
printf '%s\n' 'src/a.py:1:1: F401 os imported' | gb "$KV" record lint colon >/dev/null
printf 'src/a.py:1:1: F401 os imported\n' >"$T/v-old.txt"
printf 'src/a.py:1:1: F401 os imported\nsrc/n.py:2:1: E999 new\n' >"$T/v-new.txt"
tw "$KV" lint 1 "$T/v-old.txt" ruff check src/; check "ruff, rc 1, only baselined findings passes" 0 $?
contains "the wrapper pins the ruff format" "concise|check src/" "$(cat "$KV/argv.log")"
tw "$KV" lint 1 "$T/v-new.txt" ruff check src/; check "ruff, rc 1, a new finding fails" 1 $?
tw "$KV" lint 0 "$T/v-new.txt" ruff check src/; check "ruff, rc 0, a new stdout finding fails" 1 $?
contains "the rc 0 new finding is named" "NEW lint: src/n.py" "$OUT"
tw "$KV" lint 0 "$T/empty.txt" ruff check src/; check "ruff, rc 0, no output passes" 0 $?
tw "$KV" lint 2 "$T/empty.txt" ruff check src/; check "ruff crash (rc 2, no output) fails" 1 $?
tw "$KV" lint 127 "$T/empty.txt" ruff check src/; check "a tool that is not found (rc 127) fails" 1 $?
printf '[{"filePath":"%s/src/a.py","messages":[{"ruleId":"r","severity":2,"message":"F401 os imported","line":1,"column":1}]}]\n' "$KV" >"$T/e-old.json"
printf '[{"filePath":"%s/src/a.py","messages":[{"ruleId":"r","severity":2,"message":"F401 os imported","line":1,"column":1},{"ruleId":"r","severity":2,"message":"second","line":4,"column":1}]}]\n' "$KV" >"$T/e-new.json"
tw "$KV" lint 1 "$T/e-old.json" eslint .; check "eslint json, a baselined finding passes" 0 $?
contains "the wrapper pins the eslint json format" "--format json" "$(cat "$KV/argv.log")"
tw "$KV" lint 1 "$T/e-new.json" eslint .; check "eslint json, a second finding in the file fails" 1 $?
KT=$(mkgp ktypes)
printf '%s\n' 'src/x.ts(3,7): error TS2322: bad' | gb "$KT" record types tsc >/dev/null
printf 'src/x.ts(30,7): error TS2322: bad\n' >"$T/t-old.txt"
printf 'src/x.ts(30,7): error TS2322: bad\nsrc/y.ts(1,1): error TS2304: new\n' >"$T/t-new.txt"
tw "$KT" types 2 "$T/t-old.txt" tsc --noEmit; check "tsc, a moved baselined finding passes" 0 $?
contains "the wrapper pins the tsc format" "--pretty false" "$(cat "$KT/argv.log")"
tw "$KT" types 2 "$T/t-new.txt" tsc --noEmit; check "tsc, a new finding fails" 1 $?
tw "$KT" types 3 "$T/empty.txt" tsc --noEmit; check "tsc exit 3 with no finding fails" 1 $?
# a gate with no entry in a project with a baseline file: the command's own exit code
KG=$(mkgp kother)
printf '%s\n' 'a.py:3:5 - error: old (rule)' | gb "$KG" record types pyright >/dev/null
tw "$KG" lint 1 "$T/empty.txt" ruff check src/; check "a gate with no entry keeps the command's exit 1" 1 $?
tw "$KG" lint 0 "$T/empty.txt" ruff check src/; check "control: the same command exiting 0 passes" 0 $?

# ---- the plugin's own seeded files never fail the lint or types gates ----
RS=$(newproj ruffseeded)
mkdir -p "$RS/.claude" "$RS/scripts" "$T/ruffbin"
cat >"$T/ruffbin/ruff" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_RUFF"; exit "${STUB_RUFF_RC:-0}"
STUB
chmod +x "$T/ruffbin/ruff"
printf '{}\n' >"$RS/pyproject.toml"
cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$RS/scripts/seeded-files.sh"
printf 'x = 1\n' >"$RS/scripts/py-env.py"; printf 'y = 1\n' >"$RS/scripts/mine.py"
RSH=$(shasum -a 256 "$RS/scripts/py-env.py" | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/py-env.py": { "origin_hash": "%s", "path": "scripts/py-env.py" }\n  }\n}\n' "$RSH" >"$RS/.claude/harness.json"
printf 'scripts/py-env.py\n' >"$RS/.claude/seeded-paths.txt"
printf 'scripts/py-env.py:1:1: E501 Line too long\nscripts/py-env.py:2:1: D100 Missing docstring\nscripts/mine.py:1:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\nFound 4 errors.\n' >"$T/ruff-seeded.txt"
runrs() { STUB_RUFF="$T/ruff-seeded.txt" STUB_RUFF_RC=1 PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RS" run "$@" 2>&1; }
out=$(runrs record); check "seeded lint: record exits 0" 0 $?
check "seeded lint: only the project files are entries" 2 "$(nent "$RS/$BL")"
absent "seeded lint: no seeded file in the baseline" "py-env.py" "$(cat "$RS/$BL")"
contains "seeded lint: an unlisted file under scripts/ is recorded" "scripts/mine.py" "$(cat "$RS/$BL")"
runrs check >/dev/null; check "seeded lint: control passes" 0 $?
printf 'scripts/py-env.py:1:1: E501 Line too long\nscripts/py-env.py:5:1: D103 Missing docstring\nscripts/mine.py:1:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-seeded.txt"
runrs check >/dev/null; check "seeded lint: a new finding in a seeded file does not fail the gate" 0 $?
printf 'scripts/mine.py:1:1: E501 Line too long\nscripts/mine.py:2:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-seeded.txt"
runrs check >/dev/null; check "seeded lint: a new finding in an unlisted file fails" 1 $?
printf '# edited\n' >>"$RS/scripts/py-env.py"
printf 'scripts/py-env.py:1:1: E501 Line too long\n' >"$T/ruff-seeded.txt"
runrs check >/dev/null; check "seeded lint: an edited seeded file is gated again" 1 $?
printf 'not a manifest\n' >"$RS/.claude/harness.json"
printf 'app/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-seeded.txt"
runrs check >/dev/null; check "seeded lint: an unreadable manifest fails closed" 2 $?

# ---- dockerfile: no hadolint, the built-in findings are recorded when the check ran; nothing is recorded when it found none or could not run ----
DR=$(newproj dkreal); mkdir -p "$DR/scripts" "$DR/.claude" "$T/nohl"
# the baseline now tries to fetch the pinned hadolint (ensure_hadolint); this curl always fails, so these cases keep the no-hadolint path and never use the network
printf '#!/bin/sh\nexit 22\n' >"$T/nohl/curl"; chmod +x "$T/nohl/curl"
cp "$ROOT/skills/scaffold/shared/template/scripts/check-dockerfile.sh" "$ROOT/skills/scaffold/shared/template/scripts/lib.sh" "$DR/scripts/"
printf 'FROM node:24-alpine\nUSER 1000\n' >"$DR/Dockerfile"
out=$(PATH="$T/nohl:/usr/bin:/bin" bash "$G" -C "$DR" run record dockerfile 2>&1); rc=$?
check "dockerfile real check, no hadolint: exits 0" 0 "$rc"
contains "dockerfile real check, no hadolint: the digest finding is recorded" "dockerfile recorded 1 finding(s)" "$out"
contains "dockerfile real check, no hadolint: a NOTE says CI also runs hadolint" "only the built-in Dockerfile findings are recorded" "$out"
printf 'FROM node:24-alpine@sha256:%s\nUSER 1000\n' "$(printf '%064d' 0)" >"$DR/Dockerfile"; rm -f "$DR/$BL"
out=$(PATH="$T/nohl:/usr/bin:/bin" bash "$G" -C "$DR" run record dockerfile 2>&1)
check "dockerfile real check, no hadolint, no finding: no file recorded" "no" "$([ -e "$DR/$BL" ] && echo yes || echo no)"
printf '#!/bin/sh\necho "WARNING check-dockerfile: hadolint is not installed" >&2\nexit 2\n' >"$DR/scripts/check-dockerfile.sh"
out=$(PATH="$T/nohl:/usr/bin:/bin" bash "$G" -C "$DR" run record dockerfile 2>&1)
check "dockerfile check could not run (exit 2): no file recorded" "no" "$([ -e "$DR/$BL" ] && echo yes || echo no)"

# ---- dockerfile: no hadolint, a check with its own finding line is recorded as built-in findings ----
DK=$(newproj dk); mkdir -p "$DK/scripts" "$DK/.claude" "$T/nohl"
printf 'FROM node\n' >"$DK/Dockerfile"
printf '#!/bin/sh\ncommand -v hadolint >/dev/null 2>&1 || echo "WARNING check-dockerfile: hadolint is not installed, so the Dockerfile was only linted by the built-in rules" >&2\necho "Dockerfile:1: DL3006 info: tag the image"\nexit 1\n' >"$DK/scripts/check-dockerfile.sh"
nohl_path="$T/nohl:/usr/bin:/bin"
out=$(PATH="$nohl_path" bash "$G" -C "$DK" run record dockerfile 2>&1); rc=$?
check "dockerfile: no hadolint exits 0" 0 "$rc"
contains "dockerfile: no hadolint prints the NOTE" "Install hadolint, then run: bash scripts/gate-baseline.sh run rebaseline dockerfile" "$out"
contains "dockerfile: no hadolint records the built-in finding" "dockerfile recorded 1 finding(s)" "$out"
printf '#!/bin/sh\nexit 0\n' >"$T/nohl/hadolint"; chmod +x "$T/nohl/hadolint"
out=$(PATH="$nohl_path" bash "$G" -C "$DK" run record dockerfile 2>&1)
contains "dockerfile: with hadolint the finding is recorded" "dockerfile recorded 1 finding(s)" "$out"
# a check script that prints no hadolint warning (it found its findings without needing hadolint) is recorded as it is
rm -f "$T/nohl/hadolint" "$DK/$BL"
printf '#!/bin/sh\necho "Dockerfile:1: DL3006 info: tag the image"\nexit 1\n' >"$DK/scripts/check-dockerfile.sh"
out=$(PATH="$nohl_path" bash "$G" -C "$DK" run record dockerfile 2>&1)
contains "dockerfile: no hadolint warning from the check, the finding is recorded" "dockerfile recorded 1 finding(s)" "$out"
# no hadolint and nothing recordable: a check that exits 0, and one that exits 1 with no "path:line: " line, record nothing
rm -f "$DK/$BL"
printf '#!/bin/sh\necho "WARNING check-dockerfile: hadolint is not installed, so the Dockerfile was only linted by the built-in rules" >&2\nexit 0\n' >"$DK/scripts/check-dockerfile.sh"
out=$(PATH="$nohl_path" bash "$G" -C "$DK" run record dockerfile 2>&1)
check "dockerfile, no hadolint, check exits 0: no file recorded" "no" "$([ -e "$DK/$BL" ] && echo yes || echo no)"
printf '#!/bin/sh\necho "WARNING check-dockerfile: hadolint is not installed, so the Dockerfile was only linted by the built-in rules" >&2\necho "something failed without a finding line" >&2\nexit 1\n' >"$DK/scripts/check-dockerfile.sh"
out=$(PATH="$nohl_path" bash "$G" -C "$DK" run record dockerfile 2>&1)
check "dockerfile, no hadolint, exit 1 with no finding line: no file recorded" "no" "$([ -e "$DK/$BL" ] && echo yes || echo no)"
absent "dockerfile, no hadolint, exit 1 with no finding line: nothing reported as recorded" "dockerfile recorded" "$out"

# ---- dockerfile: no hadolint on PATH, the baseline fetches the same pinned hadolint as ci-gates.sh dockerfile, so the gate passes on the clean tree ----
HB="$T/hlfetch"; mkdir -p "$HB/bin"
printf '#!/bin/sh\nexit 0\n' >"$HB/hl-body"
HLSHA=$(shasum -a 256 "$HB/hl-body" | awk '{print $1}')
cat >"$HB/bin/curl" <<'STUB'
#!/bin/bash
out=""; while [ "$#" -gt 0 ]; do case "$1" in -o) out=$2; shift ;; esac; shift; done
echo fetched >>"$HL_FETCH_LOG"
[ -z "${HL_FETCH_FAIL:-}" ] || exit 22
cp "$HL_BODY" "$out"
STUB
chmod +x "$HB/bin/curl"
SHT="$ROOT/skills/scaffold/shared/template"
HF=$(newproj hlfetch); mkdir -p "$HF/scripts" "$HF/.claude"
cp "$SHT/scripts/check-dockerfile.sh" "$SHT/scripts/gate-baselined.sh" "$HF/scripts/"
cp "$SHT/.claude/ci-gates.sh" "$SHT/.claude/gates.txt" "$HF/.claude/"
cp "$G" "$HF/scripts/gate-baseline.sh"
# the pinned sha of every platform is swapped for the stub body's, so the verified path runs for real
sed -E "s/hl_sha=[0-9a-f]{64}/hl_sha=$HLSHA/" "$SHT/scripts/lib.sh" >"$HF/scripts/lib.sh"
printf 'FROM node\n' >"$HF/Dockerfile"
# built-in rules find 2, hadolint finds 5: the same shape as the proof (2 vs 5)
cat >"$HF/scripts/check-dockerfile.sh" <<'CHK'
#!/bin/bash
if command -v hadolint >/dev/null 2>&1; then
  printf 'Dockerfile:1: DL3006 info: a\nDockerfile:1: DL3007 info: b\nDockerfile:1: DL3008 info: c\nDockerfile:1: DL3009 info: d\nDockerfile:1: DL3010 info: e\n' >&2; exit 1
fi
echo "WARNING check-dockerfile: hadolint is not installed, so the Dockerfile was only linted by the built-in rules" >&2
printf 'Dockerfile:1: DL3006 info: a\nDockerfile:1: DL3007 info: b\n' >&2; exit 1
CHK
HLENV_PATH="$HB/bin:/usr/bin:/bin"
: >"$HB/log"
out=$(env -u CI -u GITHUB_ACTIONS -u TF_BUILD HL_FETCH_LOG="$HB/log" HL_BODY="$HB/hl-body" TMPDIR="$T" PATH="$HLENV_PATH" bash "$HF/scripts/gate-baseline.sh" -C "$HF" run record dockerfile 2>&1); rc=$?
check "dockerfile fetch: no hadolint on PATH, the baseline run exits 0" 0 "$rc"
contains "dockerfile fetch: the baseline records the 5 findings hadolint finds" "dockerfile recorded 5 finding(s)" "$out"
absent "dockerfile fetch: no built-in-only NOTE when hadolint was obtained" "only the built-in Dockerfile findings are recorded" "$out"
check "dockerfile fetch: the pinned hadolint was downloaded once" "1" "$(wc -l <"$HB/log" | tr -d ' ')"
out=$(cd "$HF" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD HL_FETCH_LOG="$HB/log" HL_BODY="$HB/hl-body" TMPDIR="$T" PATH="$HLENV_PATH" bash .claude/ci-gates.sh dockerfile 2>&1); rc=$?
check "dockerfile fetch: the gate exits 0 on the tree the baseline just recorded ($out)" 0 "$rc"
# the download does not match the pinned checksum: the reason is printed, nothing unverified runs, the NOTE path holds
rm -f "$HF/$BL"; printf '#!/bin/sh\necho tampered\n' >"$HB/hl-bad"
out=$(env -u CI -u GITHUB_ACTIONS -u TF_BUILD HL_FETCH_LOG="$HB/log" HL_BODY="$HB/hl-bad" TMPDIR="$T" PATH="$HLENV_PATH" bash "$HF/scripts/gate-baseline.sh" -C "$HF" run record dockerfile 2>&1); rc=$?
check "dockerfile checksum mismatch: the run exits 0" 0 "$rc"
contains "dockerfile checksum mismatch: the reason is printed" "gate-baseline: hadolint checksum mismatch for" "$out"
contains "dockerfile checksum mismatch: only the built-in findings are recorded" "dockerfile recorded 2 finding(s)" "$out"
# fetch fails (offline): today's NOTE path holds, only the built-in findings are recorded
rm -f "$HF/$BL"
out=$(env -u CI -u GITHUB_ACTIONS -u TF_BUILD HL_FETCH_FAIL=1 HL_FETCH_LOG="$HB/log" HL_BODY="$HB/hl-body" TMPDIR="$T" PATH="$HLENV_PATH" bash "$HF/scripts/gate-baseline.sh" -C "$HF" run record dockerfile 2>&1); rc=$?
check "dockerfile fetch fails: the run exits 0" 0 "$rc"
contains "dockerfile fetch fails: the NOTE says only the built-in findings are recorded" "only the built-in Dockerfile findings are recorded" "$out"
contains "dockerfile fetch fails: the 2 built-in findings are recorded" "dockerfile recorded 2 finding(s)" "$out"

# ---- a lint run on staged files only: the other recorded files are not offered as removable ----
WS=$(mkwp wrapscope)
mkdir -p "$WS/bin"
cat >"$WS/bin/ruff" <<'STUB'
#!/usr/bin/env bash
for f in "$@"; do case "$f" in -*) ;; *) [ -f "$f" ] && [ -s "$f" ] && echo "$f:1:1: F401 unused import" ;; esac; done
exit 0
STUB
chmod +x "$WS/bin/ruff"
printf 'x\n' >"$WS/a.py"; printf 'x\n' >"$WS/b.py"
printf 'a.py:1:1: F401 x\nb.py:1:1: F401 x\nsub/c.py:1:1: F401 x\n' | gb "$WS" record lint colon >/dev/null
sr() { (cd "$WS" && PATH="$WS/bin:$PATH" bash scripts/gate-baselined.sh lint -- "$@" 2>&1); }
out=$(sr ruff check -- a.py); check "staged-only run: the recorded count passes" 0 $?
absent "staged-only run: a file outside the run is not offered as removable" "REMOVABLE" "$out"
out=$(sr ruff check a.py); check "control, no -- paths: a whole-repo style run still passes" 0 $?
contains "control, no -- paths: a file outside the run is offered as removable" "REMOVABLE lint: b.py" "$out"
: >"$WS/a.py"
out=$(sr ruff check -- a.py); check "staged-only run: a fixed staged file passes" 0 $?
contains "staged-only run: a fixed staged file is still offered as removable" "REMOVABLE lint: a.py: baseline 1, found 0" "$out"
absent "staged-only run: and only that file" "REMOVABLE lint: b.py" "$out"
mkdir -p "$WS/sub"; : >"$WS/sub/c.py"
out=$(sr ruff check -- sub/); check "a staged directory path passes" 0 $?
contains "a directory in scope covers the files below it" "REMOVABLE lint: sub/c.py" "$out"
printf 'x\n' >"$WS/a.py"; printf 'x\n' >"$WS/new.py"; printf 'x\n' >"$WS/sub/c.py"
out=$(sr ruff check -- a.py new.py); check "staged-only run: a new finding still fails" 1 $?
contains "staged-only run: the new finding is named" "NEW lint: new.py" "$out"

# scope edges: a finding outside the scope still fails, and anything that is not a plain path list stays unscoped
WT=$(mkwp wrapedge)
mkdir -p "$WT/bin" "$WT/sub" "$WT/subx"
cat >"$WT/bin/ruff" <<'STUB'
#!/usr/bin/env bash
[ -z "${STUB_EXTRA:-}" ] || printf '%b\n' "$STUB_EXTRA"
for f in "$@"; do case "$f" in -*) ;; *) [ -f "$f" ] && [ -s "$f" ] && echo "$f:1:1: F401 unused import" ;; esac; done
exit 0
STUB
chmod +x "$WT/bin/ruff"
printf 'x\n' >"$WT/a.py"; printf 'x\n' >"$WT/b.py"; printf 'x\n' >"$WT/sub/c.py"; printf 'x\n' >"$WT/subx/d.py"
printf 'a.py:1:1: F401 x\nb.py:1:1: F401 x\nsub/c.py:1:1: F401 x\nsubx/d.py:1:1: F401 x\n' | gb "$WT" record lint colon >/dev/null
st() { (cd "$WT" && PATH="$WT/bin:$PATH" bash scripts/gate-baselined.sh lint -- "$@" 2>&1); }
out=$(STUB_EXTRA='b.py:5:1: F401 x\nb.py:6:1: F401 x' st ruff check -- a.py); check "bypass: a finding above the baseline outside the scope fails" 1 $?
contains "bypass: it is a NEW finding" "NEW lint: b.py: 2 finding(s), baseline 1" "$out"
out=$(st ruff check --); check "empty list after --: passes" 0 $?
contains "empty list after --: treated as unscoped" "REMOVABLE lint: " "$(: >"$WT/b.py"; st ruff check --)"
printf 'x\n' >"$WT/b.py"
: >"$WT/a.py"; : >"$WT/b.py"
out=$(st ruff check -- ./a.py); check "./a.py passes" 0 $?
contains "./a.py is normalised to a.py" "REMOVABLE lint: a.py" "$out"
absent "./a.py: other files stay quiet" "REMOVABLE lint: b.py" "$out"
out=$(st ruff check -- .); contains "scope . means everything" "REMOVABLE lint: b.py" "$out"
out=$(st ruff check -- ./); contains "scope ./ means everything" "REMOVABLE lint: b.py" "$out"
: >"$WT/sub/c.py"; : >"$WT/subx/d.py"
out=$(st ruff check -- sub/); contains "sub/ covers sub/c.py" "REMOVABLE lint: sub/c.py" "$out"
absent "sub/ does not match the sibling subx/" "REMOVABLE lint: subx/d.py" "$out"
# an exported GB_SCOPE never narrows a direct apply
: >"$WT/o.txt"; : >"$WT/e.txt"; printf 'zzz\n' >"$WT/scope.txt"
out=$(cd "$WT" && GB_SCOPE="$WT/scope.txt" bash scripts/gate-baseline.sh -C "$WT" apply lint --tool ruff --rc 0 --out "$WT/o.txt" --err "$WT/e.txt" 2>&1); check "direct apply with an inherited GB_SCOPE passes" 0 $?
contains "direct apply ignores an inherited GB_SCOPE" "REMOVABLE lint: b.py" "$out"

# ---- a baseline recorded before install and build is refused before any write ----
rm -rf "$T/nb" && cp -R "$A" "$T/nb" && rm -rf "$T/nb/node_modules" "$T/nb/dist" "$T/nb/.next" "$T/nb/.venv" && rm -f "$T/nb/$BL"
out=$(env -u TC_REFRESH_SKIP_BUILD_CHECK -u VIRTUAL_ENV bash "$REFRESH" "$T/nb" --apply --allow-dirty --gate-baseline 2>&1); rc=$?
check "NB --gate-baseline on a project that is not installed and built exits 2" 2 "$rc"
contains "NB the refusal says install and build first" "needs the project installed and built first" "$out"
contains "NB the refusal says nothing was written" "nothing was written" "$out"
check "NB no baseline file was written" no "$([ -e "$T/nb/$BL" ] && echo yes || echo no)"
out=$(bash "$REFRESH" "$T/nb" --apply --allow-dirty --gate-baseline 2>&1)
absent "NB with the preflight skipped (fixtures only) the refusal does not print" "needs the project installed and built first" "$out"

contains "NB the refusal names the escape" "TC_REFRESH_SKIP_BUILD_CHECK=1" "$(env -u TC_REFRESH_SKIP_BUILD_CHECK -u VIRTUAL_ENV bash "$REFRESH" "$T/nb" --apply --allow-dirty --gate-baseline 2>&1)"

# ---- python: a virtual environment the project folder does not hold is accepted; none at all is refused ----
rm -rf "$T/pe" && cp -R "$A" "$T/pe" && rm -rf "$T/pe/node_modules" "$T/pe/dist" "$T/pe/.next" "$T/pe/.venv" && rm -f "$T/pe/$BL" "$T/pe/package.json"
printf 'fastapi\n' >"$T/pe/requirements.txt"; mkdir -p "$T/pe/src"
# host-independent: a python3 that cannot import fastapi and a poetry with no environment, whatever the host has
REALPY=$(command -v python3); mkdir -p "$T/nopy"
printf '#!/bin/sh\ncase "$*" in *"import fastapi"*) exit 1 ;; esac\nexec %s "$@"\n' "$REALPY" >"$T/nopy/python3"
printf '#!/bin/sh\nexit 0\n' >"$T/nopy/poetry"; chmod +x "$T/nopy/python3" "$T/nopy/poetry"
out=$(env -u TC_REFRESH_SKIP_BUILD_CHECK -u VIRTUAL_ENV PATH="$T/nopy:$PATH" bash "$REFRESH" "$T/pe" --stack fastapi --apply --allow-dirty --gate-baseline 2>&1)
if printf '%s' "$out" | grep -q 'needs the project installed and built first'; then
  contains "PY no environment: the refusal names the virtual environment step" "virtual environment the run can see" "$out"
  out=$(env -u TC_REFRESH_SKIP_BUILD_CHECK VIRTUAL_ENV="$T/elsewhere-venv" PATH="$T/nopy:$PATH" bash "$REFRESH" "$T/pe" --stack fastapi --apply --allow-dirty --gate-baseline 2>&1)
  absent "PY an active VIRTUAL_ENV is accepted" "virtual environment the run can see" "$out"
  mkdir -p "$T/pe/venv"; : >"$T/pe/venv/pyvenv.cfg"
  out=$(env -u TC_REFRESH_SKIP_BUILD_CHECK -u VIRTUAL_ENV PATH="$T/nopy:$PATH" bash "$REFRESH" "$T/pe" --stack fastapi --apply --allow-dirty --gate-baseline 2>&1)
  absent "PY a venv/ folder with pyvenv.cfg is accepted" "virtual environment the run can see" "$out"
else
  echo "FAIL PY fixture did not take the python route: $(printf '%s' "$out" | head -n 3)"; fail=1
fi

# ---- dead code: an app that could not be checked is never recorded or forgiven, whatever another app found ----
dead_proj() { # dead_proj <name> <check output line>...: a project whose check-dead-code.sh prints those lines and exits 1
  local d; d=$(newproj "$1"); shift; mkdir -p "$d/scripts"
  cp "$(dirname "$G")/lib.sh" "$d/scripts/lib.sh"
  { echo '#!/usr/bin/env bash'; printf 'printf "%%s\\n" %q >&2\n' "$@"; echo 'exit 1'; } >"$d/scripts/check-dead-code.sh"
  echo "$d"
}
NOKNIP='check-dead-code: FAIL: frontend: no knip.json or knip.jsonc, so no dead-code rule is enforced.'
VULT='src/core/a.py:3: unused function (60% confidence)'
P=$(dead_proj dcok "$VULT")
out=$(gb "$P" run record deadcode); check "dead code control: findings only are recorded" 0 $?
contains "dead code control: the vulture row is in the baseline" "deadcode${tab}src/core/a.py${tab}1" "$(cat "$P/$BL")"
P=$(dead_proj dcfail "$NOKNIP")
out=$(gb "$P" run record deadcode); check "dead code: an unchecked app alone refuses the record" 1 $?
contains "dead code: the refusal names the cause" "frontend: no knip.json or knip.jsonc" "$out"
P=$(dead_proj dcmix "$VULT" "$NOKNIP")
out=$(gb "$P" run record deadcode); check "dead code: an unchecked app beside findings refuses the record" 1 $?
contains "dead code: the mixed refusal names the cause" "frontend: no knip.json or knip.jsonc" "$out"
absent "dead code: nothing is recorded from the partial run" "src/core/a.py" "$(cat "$P/$BL" 2>/dev/null)"
printf '%s\n' "$VULT" | gb "$(newproj dcapply)" record deadcode colon >/dev/null
printf '%s\n' "$VULT" | gb "$T/dcapply" check deadcode colon >/dev/null; check "dead code control: a recorded finding passes" 0 $?
out=$(printf '%s\n%s\n' "$VULT" "$NOKNIP" | gb "$T/dcapply" check deadcode colon --rc 1); check "dead code: a recorded finding does not forgive an unchecked app" 1 $?

if [ "$fail" -eq 0 ]; then echo "migrate-baseline: all probes passed"; else echo "migrate-baseline: FAILED"; fi
exit "$fail"
