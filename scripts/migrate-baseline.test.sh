#!/usr/bin/env bash
# Behavioural test for skills/scaffold/shared/template/scripts/gate-baseline.sh and the bare --baseline of harness-refresh.sh.
# Each behaviour has a clean control and a case that fails when the behaviour is reverted. No network; the tools are stubs.
set -u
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
HEADER_LINE='# templatecentral gate baseline v2'
# nent <file>: the number of entry lines (gate lines excluded).
nent() { tail -n +2 "$1" | grep -vc '^# gate'; }
# nentx <file>: the entry lines of every gate except docs. A refresh records the project's docs findings too (the seeded docs/harness.md names files this fixture lacks); these checks count the lint entries.
nentx() { tail -n +2 "$1" | grep -v '^# gate' | grep -vc '^docs	'; }

OLD='src/a.ts:3:1: Unexpected any [Error/no-any]
src/a.ts:9:5: Unused variable x [Error/no-unused]
src/b.ts:1:1: Missing return type [Error/types]'

# record, and a rerun that changes nothing
P=$(newproj rec)
out=$(printf '%s\n\n3 problems\n' "$OLD" | gb "$P" record lint colon); check "record exits 0" 0 $?
contains "record counts findings" "recorded 3 finding(s) in 3 entr" "$out"
h1=$(sha "$P/$BL")
check "file starts with the header" "# templatecentral gate baseline v2" "$(head -n 1 "$P/$BL")"
contains "entry names gate, file, count, fingerprint" "lint${tab}src/a.ts${tab}1${tab}Unexpected any [Error/no-any]" "$(cat "$P/$BL")"
absent "no line number in the file" ":3:1" "$(cat "$P/$BL")"
out=$(printf '%s\n' "$OLD" | gb "$P" record lint colon); check "rerun exits 0" 0 $?
contains "rerun says unchanged" "unchanged" "$out"
check "rerun leaves the file byte-identical" "$h1" "$(sha "$P/$BL")"
out=$(gb "$P" validate); check "validate passes on a recorded file" 0 $?
check "gate line names the tool" "# gate${tab}lint${tab}colon" "$(sed -n 2p "$P/$BL")"
check "entries sorted" "$(tail -n +2 "$P/$BL")" "$(tail -n +2 "$P/$BL" | LC_ALL=C sort -t "$tab" -k1,1 -k2,2 -k4)"

# the gate: old findings pass, a new one fails
out=$(printf '%s\n' "$OLD" | gb "$P" check lint colon); check "control: only old findings pass" 0 $?
contains "control says ok" "lint ok (no new finding)" "$out"
out=$(printf '%s\nsrc/c.ts:4:2: Unexpected any [Error/no-any]\n' "$OLD" | gb "$P" check lint colon); check "a new violation fails" 1 $?
contains "new violation is named" "NEW lint: src/c.ts: Unexpected any [Error/no-any]" "$out"
out=$(printf '%s\nsrc/a.ts:12:1: Another message [Error/other]\n' "$OLD" | gb "$P" check lint colon); check "a new rule in an old file fails" 1 $?

# line numbers do not matter; a repeated finding counts as one more
MOVED='src/a.ts:103:1: Unexpected any [Error/no-any]
src/a.ts:109:5: Unused variable x [Error/no-unused]
src/b.ts:51:1: Missing return type [Error/types]'
out=$(printf '%s\n' "$MOVED" | gb "$P" check lint colon); check "moved old violations pass" 0 $?
out=$(printf '%s\nsrc/a.ts:40:1: Unexpected any [Error/no-any]\n' "$OLD" | gb "$P" check lint colon); check "a second copy fails" 1 $?
contains "second copy reports counts" "found 2, baseline 1" "$out"
out=$(printf '%s\n' "$OLD" | sed 's#src/b.ts#src/renamed.ts#' | gb "$P" check lint colon); check "a renamed file counts as new" 1 $?

# a fixed violation is reported removable, never silently kept
out=$(printf '%s\n' "$OLD" | sed '/Missing return/d' | gb "$P" check lint colon); check "a fixed violation still passes" 0 $?
contains "fixed violation is removable" "REMOVABLE lint: src/b.ts: Missing return type" "$out"
absent "control: nothing removable when all still present" "REMOVABLE" "$(printf '%s\n' "$OLD" | gb "$P" check lint colon)"
out=$(printf '%s\n' "$OLD" | sed '/Missing return/d' | gb "$P" check lint colon --strict-stale); check "--strict-stale fails on removable" 1 $?

# prune shrinks and never adds
cp "$P/$BL" "$T/before-prune.txt"
FIXED=$(printf '%s\n' "$OLD" | sed '/Missing return/d')
out=$(printf '%s\nsrc/new.ts:1:1: Brand new [Error/new]\n' "$FIXED" | gb "$P" prune lint colon); check "prune exits 0" 0 $?
contains "prune reports" "1 entr(ies) removed" "$out"
check "prune removed the fixed entry" 2 "$(nent "$P/$BL")"
absent "prune did not add the new finding" "Brand new" "$(cat "$P/$BL")"
out=$(printf '%s\n' "$OLD" | gb "$P" check lint colon); check "after prune the removed finding is new again" 1 $?
cp "$T/before-prune.txt" "$P/$BL"
printf '%s\nsrc/a.ts:40:1: Unexpected any [Error/no-any]\n' "$OLD" | gb "$P" prune lint colon >/dev/null
contains "prune never raises a count" "lint${tab}src/a.ts${tab}1${tab}Unexpected any" "$(cat "$P/$BL")"

# growth is refused unless a human waives it
G1=$(newproj grow)
(cd "$G1" && git init -q -b main) >/dev/null 2>&1
commit() { (cd "$G1" && git add -A && gitc commit -qm "$1"); }
printf '%s\n' "$OLD" | gb "$G1" record lint colon >/dev/null
commit base
out=$(gb "$G1" growth HEAD); check "control: no change is not growth" 0 $?
printf '%s\n' "$FIXED" | gb "$G1" prune lint colon >/dev/null; commit shrink
out=$(gb "$G1" growth HEAD~1); check "control: a shrink is not growth" 0 $?
printf 'src/c.ts:1:1: Added [Error/added]\n' | gb "$G1" record types colon >/dev/null
commit "new gate"
out=$(gb "$G1" growth HEAD~1); check "a new entry fails" 1 $?
contains "growth line uses the ratchet format" "WEAKENED .claude/gate-baseline.txt: the baseline grew: types src/c.ts" "$out"
sed "s/^lint${tab}src\/a.ts${tab}1${tab}Unexpected/lint${tab}src\/a.ts${tab}2${tab}Unexpected/" "$G1/$BL" >"$T/raised.txt" && cp "$T/raised.txt" "$G1/$BL"
commit raise
out=$(gb "$G1" growth HEAD~1); check "a raised count fails" 1 $?
contains "raised count names both numbers" "(1 -> 2)" "$out"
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
check "bad count fails" 2 "$(corrupt "sed 's/${tab}1${tab}/${tab}x${tab}/' '$T/good.txt' >'$C/$BL'")"
check "zero count fails" 2 "$(corrupt "sed 's/${tab}1${tab}/${tab}0${tab}/' '$T/good.txt' >'$C/$BL'")"
check "missing header fails" 2 "$(corrupt "tail -n +2 '$T/good.txt' >'$C/$BL'")"
check "short line fails" 2 "$(corrupt "printf 'lint${tab}x\\n' >>'$C/$BL'")"
check "no final newline fails" 2 "$(corrupt "printf '%s' \"\$(cat '$T/good.txt')\" >'$C/$BL'")"
check "symlinked file fails" 2 "$(corrupt "rm '$C/$BL'; ln -s '$T/good.txt' '$C/$BL'")"
check "control after restore passes" 0 "$(corrupt "true")"

# what the tools print
S=$(newproj adapters)
TSC='src/x.ts(3,7): error TS2322: Type string is not assignable to type number.
  Types are incompatible here.
src/y.ts(10,1): error TS2304: Cannot find name foo.

Found 2 errors in 2 files.'
out=$(printf '%s\n' "$TSC" | gb "$S" record types tsc); check "tsc record exits 0" 0 $?
contains "tsc continuation joins the fingerprint" "Types are incompatible here" "$(cat "$S/$BL")"
printf '%s\n' "$TSC" | gb "$S" check types tsc >/dev/null; check "tsc control passes" 0 $?
printf '%s\n' "$TSC" | sed 's/(3,7)/(33,7)/' | gb "$S" check types tsc >/dev/null; check "tsc moved finding passes" 0 $?
printf '%s\n%s\n' "$TSC" 'src/z.ts(1,1): error TS1005: expected.' | gb "$S" check types tsc >/dev/null; check "tsc new finding fails" 1 $?
PYR='/abs/proj/app/m.py
  /abs/proj/app/m.py:4:5 - error: "x" is not defined (reportUndefinedVariable)
1 error, 0 warnings, 0 informations'
out=$(printf '%s\n' "$PYR" | gb "$S" record types pyright); check "recording into a gate that has other entries is refused" 1 $?
printf '%s\n' "$PYR" | gb "$S" record pyr pyright >/dev/null; check "pyright record" 0 $?
printf '%s\n' "$PYR" | sed 's/4:5/40:5/' | gb "$S" check pyr pyright >/dev/null; check "pyright moved finding passes" 0 $?
printf '%s\n' "$PYR" | sed 's#reportUndefinedVariable#reportOther#' | gb "$S" check pyr pyright >/dev/null; check "pyright changed rule fails" 1 $?
out=$(printf '%s\n' "$OLD" | gb "$S" check lint colon); check "a gate with no entries blocks every finding" 1 $?
out=$(printf 'Error: Cannot find module eslint.config.js\n' | gb "$P" check lint colon --rc 2); check "a crashed tool is not a clean run" 1 $?
contains "crash line is shown" "cannot be baselined" "$out"
out=$(gb "$P" check lint colon --rc 2 </dev/null); check "rc 2 with no output fails" 1 $?
out=$(gb "$P" check lint colon --rc 0 </dev/null); check "rc 0 passes" 0 $?
out=$(printf '%s\nweird line\n' "$OLD" | gb "$P" check lint colon); check "an unreadable extra line fails even when findings are old" 1 $?

# paths with spaces
SP=$(newproj "sp ace")
SPP=$(cd "$SP" && pwd -P)
printf 'src/my file.ts:2:2: Bad name [Error/n]\n%s/src/abs path.ts:1:1: Abs [Error/a]\n' "$SPP" | gb "$SP" record lint colon >/dev/null; check "record with spaces" 0 $?
contains "absolute path is made relative" "lint${tab}src/abs path.ts${tab}1${tab}Abs" "$(cat "$SP/$BL")"
printf 'src/my file.ts:7:2: Bad name [Error/n]\n' | gb "$SP" check lint colon >/dev/null; check "spaces: old finding passes" 0 $?
printf 'src/my file.ts:7:2: Bad name [Error/n]\nsrc/other file.ts:1:1: Bad name [Error/n]\n' | gb "$SP" check lint colon >/dev/null; check "spaces: new finding fails" 1 $?

# run: the helper runs the project's tools itself (stubs)
R=$(newproj runproj)
mkdir -p "$R/node_modules" "$R/scripts" "$T/stubbin"
printf '{}\n' >"$R/package.json"; printf 'export default []\n' >"$R/eslint.config.mjs"; printf '{}\n' >"$R/tsconfig.json"
# The stub eslint behaves like ESLint 9: no unix formatter, -f json output built from the unix-style lines in $STUB_LINT; lines that are not findings stay off stdout.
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
    node "$(dirname "$0")/unix2json.js" "$STUB_LINT"; if [ -n "${STUB_ERR:-}" ]; then cat "$STUB_ERR" >&2; fi; if [ -n "${STUB_LINT_RC:-}" ]; then exit "$STUB_LINT_RC"; fi; [ -s "$STUB_LINT" ] && exit 1; exit 0 ;;
  tsc) cat "$STUB_TSC"; [ -s "$STUB_TSC" ] && exit 2; exit 0 ;;
esac
exit 3
STUB
chmod +x "$T/stubbin/pnpm"
printf '%s\n' "$OLD" >"$T/lint.txt"; printf '%s\n' "$TSC" >"$T/tsc.txt"
runh() { STUB_LINT="$T/lint.txt" STUB_TSC="$T/tsc.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R" run "$@" 2>&1; }
out=$(runh dry); check "run dry exits 0" 0 $?
contains "run dry reports lint" "lint would record 3 finding(s)" "$out"
contains "run dry reports types" "types would record 2 finding(s)" "$out"
exists=no; [ -e "$R/$BL" ] && exists=yes; check "run dry writes nothing" no "$exists"
out=$(runh record); check "run record exits 0" 0 $?
check "run record wrote both gates' entries" 5 "$(nent "$R/$BL")"
check "run record wrote the tools" "# gate${tab}lint${tab}eslint # gate${tab}types${tab}tsc" "$(grep '^# gate' "$R/$BL" | tr '\n' ' ' | sed 's/ $//')"
out=$(runh check); check "run check passes on the recorded state" 0 $?
printf '%s\nsrc/n.ts:1:1: New [Error/n]\n' "$OLD" >"$T/lint.txt"
out=$(runh check); check "run check fails on a new lint finding" 1 $?
printf '%s\n' "$OLD" >"$T/lint.txt"
rm -rf "${R:?}/node_modules"
out=$(runh check); check "run check fails when a baselined tool cannot run" 1 $?
contains "skipped tool is explained" "cannot run here" "$out"

# harness-refresh: bare --baseline records, a dry run writes nothing
A=$(newproj adopt)
printf '{"dependencies":{"@nestjs/core":"1"}}\n' >"$A/package.json"; printf '{}\n' >"$A/nest-cli.json"
printf 'export default []\n' >"$A/eslint.config.mjs"; printf '{}\n' >"$A/tsconfig.json"; mkdir -p "$A/node_modules" "$A/src with space"
echo 'x' >"$A/src with space/f.ts"
printf 'node_modules\n' >"$A/.gitignore"
# an adopted nestjs project has the knip config and the tool that the adopt steps install, so the dead-code gate has a rule to run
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
contains "second apply reports unchanged" "lint unchanged" "$out"
printf '%s\n' "$FIXED" >"$T/lint.txt"
out=$(refresh --apply --baseline --allow-dirty); contains "a shrunk gate is not re-recorded without --prune" "already baselined" "$out"
check "the file did not change without --prune" "$h2" "$(sha "$A/$BL")"
out=$(refresh --apply --baseline --prune --allow-dirty)
contains "--prune lowers the baseline" "1 entr(ies) removed" "$out"
check "the file shrank with --prune" 4 "$(nentx "$A/$BL")"
printf '%s\nsrc/n.ts:1:1: New [Error/n]\n' "$FIXED" >"$T/lint.txt"
out=$(refresh --apply --baseline --prune --allow-dirty); check "--prune never adds a new finding" 0 "$(grep -c 'New \[Error' "$A/$BL")"


# run check: a gate with no baseline entries still blocks new findings
R2=$(newproj emptybl)
mkdir -p "$R2/node_modules" "$R2/.claude"
printf '{}\n' >"$R2/package.json"; printf 'export default []\n' >"$R2/eslint.config.mjs"; printf '{}\n' >"$R2/tsconfig.json"
printf '%s\n' "$HEADER_LINE" >"$R2/$BL"
: >"$T/empty.txt"
runh2() { STUB_LINT="$T/lint2.txt" STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R2" run "$@" 2>&1; }
: >"$T/lint2.txt"
out=$(runh2 check); check "empty baseline, clean gate passes" 0 $?
printf 'a.ts:1:1: NEW [Error/new]\n' >"$T/lint2.txt"
out=$(runh2 check); check "empty baseline, new lint finding fails" 1 $?
contains "empty baseline names the finding" "NEW lint: a.ts" "$out"
printf '%s\n# gate\ttypes\ttsc\ntypes\tsrc/x.ts\t1\tType problem\n' "$HEADER_LINE" >"$R2/$BL"
: >"$T/lint2.txt"
out=$(runh2 check); check "entries only for another gate, clean lint passes" 0 $?
printf 'a.ts:1:1: NEW [Error/new]\n' >"$T/lint2.txt"
out=$(runh2 check); check "entries only for another gate, new lint finding fails" 1 $?
printf 'Error: crashed\n' >"$T/lint2.txt"
out=$(runh2 check); check "a crashed tool on a gate with no entries fails" 1 $?
rm -rf "${R2:?}/node_modules"
out=$(runh2 check); check "a configured gate whose tool cannot run fails even with no entries" 1 $?
contains "cannot-run reason is shown" "cannot run here" "$out"
rm -f "${R2:?}/eslint.config.mjs" "${R2:?}/tsconfig.json"
printf '%s\n' "$HEADER_LINE" >"$R2/$BL"
out=$(runh2 check); check "a gate that does not apply (no config) is skipped" 0 $?
contains "skip is explained" "does not apply" "$out"

# workflows: no workflow file means the gate does not apply; a file means it runs
R3=$(newproj wfproj)
mkdir -p "$R3/scripts" "$R3/.claude"
printf '#!/usr/bin/env bash\necho "check-workflows: no workflow or pipeline file found" >&2\nexit 1\n' >"$R3/scripts/check-workflows.sh"
printf '%s\n' "$HEADER_LINE" >"$R3/$BL"
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R3" run check 2>&1); check "no workflow files: gate does not apply" 0 $?
mkdir -p "$R3/.github/workflows"; : >"$R3/.github/workflows/ci.yml"
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R3" run check 2>&1); check "a workflow file makes the gate run, and its failure counts" 1 $?

# run prune: a gate with entries whose tool cannot run fails
R4=$(newproj prunefail)
mkdir -p "$R4/.claude"; printf '{}\n' >"$R4/package.json"; printf 'export default []\n' >"$R4/eslint.config.mjs"
printf '%s\n# gate\tlint\teslint\nlint\ta.ts\t1\tOld [Error/old]\n' "$HEADER_LINE" >"$R4/$BL"
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R4" run prune 2>&1); check "run prune fails when the tool cannot run" 1 $?
mkdir -p "$R4/node_modules"; printf 'a.ts:1:1: Old [Error/old]\n' >"$T/lint4.txt"
out=$(STUB_LINT="$T/lint4.txt" STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$R4" run prune 2>&1); check "control: run prune with a working tool passes" 0 $?

# rc 0 does not hide output
out=$(printf '%s\nsrc/new.ts:1:1: Sneaky [Error/s]\n' "$OLD" | gb "$P" check lint colon --rc 0); check "rc 0 with a new finding fails" 1 $?
out=$(printf '%s\n' "$OLD" | gb "$P" check lint colon --rc 0); check "control: rc 0 with only old findings passes" 0 $?
out=$(printf '%s\nwhat is this\n' "$OLD" | gb "$P" check lint colon --rc 0); check "rc 0 ignores a line that is not a finding" 0 $?
out=$(printf '%s\nwhat is this\n' "$OLD" | gb "$P" check lint colon --rc 1); check "control: rc 1 fails on the same line" 1 $?
out=$(printf 'check-workflows: ok (2 files)\n' | gb "$P" check lint colon --rc 0); check "rc 0 success banner passes" 0 $?

# tool output quirks
Q=$(newproj quirks)
printf 'src/a.ts:3:1: Unexpected any [Error/no-any]\r\nsrc/b.ts:1:1: Two  spaced\tby tab and back\\slash\r\n' | gb "$Q" record lint colon >/dev/null
check "CRLF record exits 0" 0 $?
absent "no carriage return in the file" "$(printf '\r')" "$(cat "$Q/$BL")"
printf 'src/a.ts:9:1: Unexpected any [Error/no-any]\r\nsrc/b.ts:7:1: Two spaced by tab and back\\slash\r\n' | gb "$Q" check lint colon >/dev/null; check "CRLF and whitespace differences still match" 0 $?
printf 'src/b.ts:7:1: Two spaced by tab and back/slash\n' | gb "$Q" check lint colon >/dev/null; check "a different backslash is a different finding" 1 $?
printf 'src/a.ts:3:1: Unexpected any [Error/no-any]\n' | gb "$Q" check lint colon >/dev/null; check "control: LF output of the old finding passes" 0 $?
ESC=$(printf '\033')
printf '%s[31msrc/a.ts:3:1:%s[0m Unexpected any [Error/no-any]\n%s[1msrc/b.ts:1:1: Two spaced by tab and back\\slash%s[0m\n' "$ESC" "$ESC" "$ESC" "$ESC" | gb "$Q" check lint colon >/dev/null; check "colour codes are stripped" 0 $?
printf -- '-dash.ts:1:1: Dash [Error/d]\nsrc/é ü.ts:2:2: Accent [Error/a]\n' | gb "$Q" record types colon >/dev/null; check "leading dash and non-ASCII names record" 0 $?
printf -- '-dash.ts:5:1: Dash [Error/d]\nsrc/é ü.ts:9:2: Accent [Error/a]\n' | gb "$Q" check types colon >/dev/null; check "leading dash and non-ASCII names match" 0 $?
printf -- '-dash.ts:5:1: Dash [Error/d]\nsrc/é ü.ts:9:2: Accent [Error/a]\nsrc/ü.ts:1:1: Accent [Error/a]\n' | gb "$Q" check types colon >/dev/null; check "a non-ASCII new file fails" 1 $?

# validate: a carriage return in an entry; format only
CR=$(newproj crfile)
mkdir -p "$CR/.claude"
printf '%s\n# gate\tlint\tcolon\nlint\ta.ts\t1\tOld\r\n' "$HEADER_LINE" >"$CR/$BL"
out=$(gb "$CR" validate); check "an entry with a carriage return fails validate" 1 $?
printf '%s\n# gate\tlint\tcolon\nlint\ta.ts\t1\tOld\n' "$HEADER_LINE" >"$CR/$BL"
out=$(gb "$CR" validate); check "control: the same entry without it passes" 0 $?

# growth: not a repository, unreadable file, subdirectory, absolute -f
NG=$(newproj nogit)
out=$(gb "$NG" growth HEAD); check "growth outside a repository exits 2" 2 $?
UN=$(newproj unreadable)
printf '%s\n' "$OLD" | gb "$UN" record lint colon >/dev/null
chmod 000 "$UN/$BL"
out=$(printf '%s\n' "$OLD" | gb "$UN" check lint colon); check "an unreadable baseline file exits 2" 2 $?
chmod 644 "$UN/$BL"
out=$(printf '%s\n' "$OLD" | gb "$UN" check lint colon); check "control: readable again passes" 0 $?
SUB=$(newproj subrepo)
(cd "$SUB" && git init -q -b main && mkdir app && echo x >app/f) >/dev/null 2>&1
(cd "$SUB" && git add -A && gitc commit -qm base)
printf '%s\n' "$OLD" | gb "$SUB/app" record lint colon >/dev/null
(cd "$SUB" && git add -A && gitc commit -qm add)
out=$(gb "$SUB/app" growth HEAD~1); check "growth from a subdirectory sees the file" 1 $?
contains "subdirectory growth names the file" "WEAKENED .claude/gate-baseline.txt" "$out"
out=$(gb "$SUB/app" growth HEAD); check "control: subdirectory, same commit, no growth" 0 $?
out=$(bash "$G" -C "$SUB/app" -f "$SUB/app/$BL" growth HEAD~1 2>&1); check "growth with an absolute -f exits 2" 2 $?

# a finding line is a finding even when it starts like a summary
FF=$(newproj findfirst)
printf 'old.ts:1:1: Old\n' | gb "$FF" record lint colon >/dev/null
out=$(printf 'old.ts:1:1: Old\n' | gb "$FF" check lint colon); check "control: only the old finding passes" 0 $?
out=$(printf 'old.ts:1:1: Old\n1 error.ts:1:1: New\n' | gb "$FF" check lint colon); check "a file named '1 error.ts' is a finding" 1 $?
contains "the file named like a summary is reported" "NEW lint: 1 error.ts" "$out"
out=$(printf 'old.ts:1:1: Old\n2 errors/x.ts:1:1: New\n' | gb "$FF" check lint colon); check "a folder named '2 errors/' is a finding" 1 $?
out=$(printf 'old.ts:1:1: Old\ncheck-workflows: ok a.ts:1:1: New\n' | gb "$FF" check lint colon); check "a finding after 'check-x: ok' is a finding" 1 $?
out=$(printf 'old.ts:1:1: Old\n\n1 problem\n' | gb "$FF" check lint colon); check "control: the real summary line passes" 0 $?
out=$(printf 'old.ts:1:1: Old\n1 problem found nearby\n' | gb "$FF" check lint colon); check "a summary pattern is anchored at the end" 1 $?
out=$(printf 'old.ts:1:1: Old\ncheck-workflows: ok (2 files) extra\n' | gb "$FF" check lint colon); check "the ok banner is anchored at the end" 1 $?

# escape sequences
BEL=$(printf '\007')
printf '%s[?25lsrc/a.ts:3:1: Unexpected any [Error/no-any]%s[?25h\n' "$ESC" "$ESC" | gb "$Q" check lint colon >/dev/null; check "ESC [ ? 25 l is stripped" 0 $?
printf '%s]8;;http://h/x%s\\src/a.ts:3:1: Unexpected any [Error/no-any]%s]8;;%s\\\n' "$ESC" "$ESC" "$ESC" "$ESC" | gb "$Q" check lint colon >/dev/null; check "an OSC 8 hyperlink ended by ESC backslash is stripped" 0 $?
printf '%s]8;;http://h/x%ssrc/a.ts:3:1: Unexpected any [Error/no-any]%s]8;;%s\n' "$ESC" "$BEL" "$ESC" "$BEL" | gb "$Q" check lint colon >/dev/null; check "an OSC 8 hyperlink ended by BEL is stripped" 0 $?
printf '%s]8;;http://h/x%ssrc/new.ts:3:1: Unexpected any [Error/no-any]%s]8;;%s\n' "$ESC" "$BEL" "$ESC" "$BEL" | gb "$Q" check lint colon >/dev/null; check "control: a new finding inside a hyperlink still fails" 1 $?

# tool noise passes at rc 0 and fails at a non-zero rc
NOISE='WARN  Unsupported engine: wanted node 26
(node:123) ExperimentalWarning: something
npm notice New version available'
out=$(printf '%s\n%s\n' "$NOISE" "$OLD" | gb "$P" check lint colon --rc 0); check "rc 0: package-manager and runtime noise is ignored" 0 $?
out=$(printf '%s\n%s\n' "$NOISE" "$OLD" | gb "$P" check lint colon --rc 1); check "rc 1: the same noise fails" 1 $?
out=$(printf '%s\n%s\nsrc/new.ts:1:1: Sneaky [Error/s]\n' "$NOISE" "$OLD" | gb "$P" check lint colon --rc 0); check "rc 0: a new finding between noise fails" 1 $?

# a version 1 file asks to record again
V1=$(newproj v1file)
mkdir -p "$V1/.claude"
printf '# templatecentral gate baseline v1\nlint\ta.ts\t1\tOld\n' >"$V1/$BL"
out=$(gb "$V1" validate); check "a v1 file fails validate" 1 $?
contains "the v1 message says to record again" "Record it again" "$out"
out=$(printf 'a.ts:1:1: Old\n' | gb "$V1" check lint colon); check "a v1 file fails check with exit 2" 2 $?

# a change cannot switch a gate off
RS=$(newproj switch)
mkdir -p "$RS/node_modules" "$RS/.claude" "$T/ruffbin"
printf '{}\n' >"$RS/package.json"; printf 'export default []\n' >"$RS/eslint.config.mjs"
cat >"$T/ruffbin/ruff" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_RUFF"; exit "${STUB_RUFF_RC:-0}"
STUB
cat >"$T/ruffbin/pyright" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_PYR"; exit "${STUB_PYR_RC:-0}"
STUB
chmod +x "$T/ruffbin/ruff" "$T/ruffbin/pyright"
printf '%s\n' "$OLD" >"$T/lint5.txt"; printf 'All checks passed!\n' >"$T/ruffok.txt"
runs() { local pth=$1; shift; STUB_LINT="$T/lint5.txt" STUB_TSC="$T/empty.txt" STUB_RUFF="$T/ruffok.txt" PATH="$pth:/usr/bin:/bin" bash "$G" -C "$RS" run "$@" 2>&1; }
out=$(runs "$T/stubbin" record); check "switch: record exits 0" 0 $?
contains "switch: the gate line names eslint" "# gate${tab}lint${tab}eslint" "$(cat "$RS/$BL")"
out=$(runs "$T/stubbin" check); check "switch: control passes" 0 $?
mv "$RS/eslint.config.mjs" "$RS/eslint-cfg.mjs"
out=$(runs "$T/ruffbin:$T/stubbin" check); check "switch: renamed config with a clean ruff on PATH fails" 1 $?
contains "switch: the tool change is named" "ran with 'ruff'" "$out"
out=$(runs "$T/stubbin" check); check "switch: renamed config with no ruff fails" 1 $?
contains "switch: the recorded gate cannot run" "cannot run here" "$out"
out=$(runs "$T/ruffbin:$T/stubbin" prune); check "switch: prune with another tool fails" 1 $?
contains "switch: prune names the tool change, not another failure" "ran with 'ruff'" "$out"
out=$(runs "$T/stubbin" prune); check "switch: prune with no tool fails" 1 $?
contains "switch: prune with no tool says the recorded gate cannot run" "cannot run here" "$out"
mv "$RS/eslint-cfg.mjs" "$RS/eslint.config.mjs"
out=$(runs "$T/stubbin" check); check "switch: control passes again with the config back" 0 $?
RS2=$(newproj neverhad)
mkdir -p "$RS2/.claude"; printf '%s\n' "$HEADER_LINE" >"$RS2/$BL"
out=$(STUB_RUFF="$T/ruffok.txt" PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RS2" run check 2>&1); check "a project that never had the gate passes with a clean ruff" 0 $?
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RS2" run check 2>&1); check "a project that never had the gate skips it" 0 $?
contains "the skip is explained" "does not apply" "$out"

# the gate line is covered by growth
GR=$(newproj gline)
(cd "$GR" && git init -q -b main) >/dev/null 2>&1
printf '%s\n' "$OLD" | gb "$GR" record lint colon >/dev/null
printf 'a.ts:1:1: E\n' | gb "$GR" record types colon --tool tsc >/dev/null
printf 'check-dockerfile: ok (1 file)\n' | gb "$GR" record dockerfile colon --tool script --rc 0 >/dev/null
(cd "$GR" && git add -A && gitc commit -qm base && git tag base)
out=$(gb "$GR" growth base); check "gate lines: control, no change" 0 $?
grep -v "^# gate${tab}dockerfile${tab}" "$GR/$BL" >"$T/gl1.txt" && cp "$T/gl1.txt" "$GR/$BL"
(cd "$GR" && git add -A && gitc commit -qm "drop empty gate")
out=$(gb "$GR" growth base); check "removing the gate line of a gate with no findings fails" 1 $?
contains "the removed gate is named" "the gate line for dockerfile" "$out"
(cd "$GR" && gitc reset -q --hard base)
grep -v -e "^# gate${tab}types${tab}" -e "^types${tab}" "$GR/$BL" >"$T/gl2.txt" && cp "$T/gl2.txt" "$GR/$BL"
(cd "$GR" && git add -A && gitc commit -qm "drop types")
out=$(gb "$GR" growth base); check "removing a gate with its entries fails" 1 $?
(cd "$GR" && gitc reset -q --hard base)
sed "s/^# gate${tab}lint${tab}colon/# gate${tab}lint${tab}other/" "$GR/$BL" >"$T/gl3.txt" && cp "$T/gl3.txt" "$GR/$BL"
(cd "$GR" && git add -A && gitc commit -qm "change tool")
out=$(gb "$GR" growth base); check "changing the tool of a gate fails" 1 $?
contains "the tool change is named" "the tool of gate lint changed" "$out"
(cd "$GR" && gitc reset -q --hard base)
out=$(gb "$GR" growth base); check "control: back at base passes" 0 $?

# growth refuses a path outside the project or a wrong folder
GT=$(newproj growpath)
(cd "$GT" && git init -q -b main && mkdir app && echo x >app/f) >/dev/null 2>&1
printf '%s\n' "$OLD" | gb "$GT" record lint colon >/dev/null
(cd "$GT" && git add -A && gitc commit -qm base)
out=$(gb "$GT" growth HEAD); check "growth path: control at the project root" 0 $?
out=$(gb "$GT/app" growth HEAD); check "growth in a folder without the baseline exits 2" 2 $?
contains "the wrong folder is explained" "probably wrong" "$out"
out=$(gb "$GT" -f ../x growth HEAD); check "growth with -f ../x exits 2" 2 $?
out=$(gb "$GT" -f .claude/../gate-baseline.txt growth HEAD); check "growth with a .. segment exits 2" 2 $?
out=$(gb "$GT" -f .claude/gate-baseline.txt growth HEAD); check "control: -f with the real relative path passes" 0 $?
GN=$(newproj nobl)
(cd "$GN" && git init -q -b main && echo x >f && git add -A && gitc commit -qm base) >/dev/null 2>&1
out=$(gb "$GN" growth HEAD); check "control: a repository that never had a baseline passes" 0 $?

# the full-line summaries of check-dockerfile.sh
DK=$(newproj dockerline)
printf 'Dockerfile:1: base image x is not pinned by digest.\n' | gb "$DK" record dockerfile colon >/dev/null
out=$(printf 'Dockerfile:1: base image x is not pinned by digest.\ncheck-dockerfile: no Dockerfile found, nothing to check\n' | gb "$DK" check dockerfile colon --rc 1); check "the no Dockerfile line is a summary" 0 $?
out=$(printf 'Dockerfile:1: base image x is not pinned by digest.\nWARNING check-dockerfile: hadolint is not installed, so the Dockerfile was only linted by the built-in rules; CI runs hadolint and will fail on what it finds.\nWARNING check-dockerfile: install it with: brew install hadolint   (Linux: https://github.com/hadolint/hadolint/releases)\n' | gb "$DK" check dockerfile colon --rc 1); check "the WARNING check-dockerfile lines are summaries" 0 $?
out=$(printf 'Dockerfile:1: base image x is not pinned by digest.\nWARNING check-other: something\n' | gb "$DK" check dockerfile colon --rc 1); check "control: another WARNING line fails" 1 $?
out=$(printf 'Dockerfile:1: base image x is not pinned by digest.\ncheck-dockerfile: hadolint is not installed, and CI never skips it. Run it through ci-gates.sh dockerfile, which installs the pinned release.\n' | gb "$DK" check dockerfile colon --rc 1); check "control: the CI hadolint-missing line fails" 1 $?

# the Dockerfile skip and the workflow globs
DF=$(newproj dfskip)
mkdir -p "$DF/scripts" "$DF/.claude" "$DF/node_modules"
printf '#!/usr/bin/env bash\necho "check-dockerfile: boom" >&2\nexit 1\n' >"$DF/scripts/check-dockerfile.sh"
printf '%s\n' "$HEADER_LINE" >"$DF/$BL"
out=$(bash "$G" -C "$DF" run check 2>&1); check "no Dockerfile: the gate does not apply" 0 $?
: >"$DF/node_modules/Dockerfile"
out=$(bash "$G" -C "$DF" run check 2>&1); check "a Dockerfile under node_modules does not count" 0 $?
: >"$DF/Dockerfile"
out=$(bash "$G" -C "$DF" run check 2>&1); check "a Dockerfile makes the gate run, and its failure counts" 1 $?
rm -f "${DF:?}/Dockerfile"; mkdir -p "$DF/sub"; : >"$DF/sub/Dockerfile.prod"
out=$(bash "$G" -C "$DF" run check 2>&1); check "a nested Dockerfile.prod makes the gate run" 1 $?
glob_case() {
  local d rc
  d=$(newproj "glob-$1"); mkdir -p "$d/scripts" "$d/.claude" "$(dirname "$d/$2")"
  printf '#!/usr/bin/env bash\necho "check-workflows: boom" >&2\nexit 1\n' >"$d/scripts/check-workflows.sh"
  printf '%s\n' "$HEADER_LINE" >"$d/$BL"
  : >"$d/$2"
  out=$(bash "$G" -C "$d" run check 2>&1); rc=$?
  check "$1 makes the workflows gate run" 1 "$rc"
}
glob_case yaml .github/workflows/ci.yaml
glob_case azroot azure-pipelines.yml
glob_case azdir azure-pipelines/build.yml
glob_case actyml .github/actions/x/action.yml
glob_case actyaml .github/actions/x/action.yaml
GO=$(newproj glob-none)
mkdir -p "$GO/scripts" "$GO/.claude" "$GO/notes"
printf '#!/usr/bin/env bash\nexit 1\n' >"$GO/scripts/check-workflows.sh"; : >"$GO/notes/ci.yml"
printf '%s\n' "$HEADER_LINE" >"$GO/$BL"
out=$(bash "$G" -C "$GO" run check 2>&1); check "control: a yml file outside the workflow folders does not count" 0 $?

# ruff summary forms (0.16 and earlier): read by shape, an unknown summary never reads as clean
RS1=$(newproj ruffsum)
BT='\140'
FIND='app/m.py:1:8: F401 [*] os imported but unused
app/m.py:3:1: E402 Module level import not at top of file'
ruff_sum() { printf '%s\n%b\n' "$FIND" "$1" | gb "$RS1" "$2" lint colon --rc 1 >/dev/null; echo $?; }
SUM_OK=(
  'Found 2 errors.'
  "Found 2 errors.\n[*] 2 fixable with the ${BT}--fix${BT} option."
  "Found 2 errors.\n[*] 1 fixable with the ${BT}--fix${BT} option (1 hidden fix can be enabled with the ${BT}--unsafe-fixes${BT} option)."
  "Found 2 errors.\n[*] 1 fixable with the ${BT}--fix${BT} option (2 hidden fixes can be enabled with the ${BT}--unsafe-fixes${BT} option)."
  "Found 2 errors.\nNo fixes available (1 hidden fix can be enabled with the ${BT}--unsafe-fixes${BT} option)."
  'Found 2 errors.\nNo fixes available.'
  'Found 2 errors (0 fixed, 2 remaining).'
  "Found 2 errors.\n[*] 2 potentially fixable with the ${BT}--fix${BT} option."
)
i=0
for f in "${SUM_OK[@]}"; do
  i=$((i + 1))
  check "ruff summary form $i records" 0 "$(ruff_sum "$f" record)"
  check "ruff summary form $i checks" 0 "$(ruff_sum "$f" check)"
done
check "ruff one-error summary reads" 0 "$(printf 'app/m.py:1:8: F401 [*] os imported but unused\nFound 1 error.\n' | gb "$RS1" check lint colon --rc 1 >/dev/null; echo $?)"
check "ruff all checks passed, rc 0, is clean" 0 "$(printf 'All checks passed!\n' | gb "$RS1" check lint colon --rc 0 >/dev/null; echo $?)"
check "ruff unknown summary shape fails" 1 "$(printf '%s\nFound 2 errors, all of them fine.\n' "$FIND" | gb "$RS1" check lint colon --rc 1 >/dev/null; echo $?)"
check "ruff unknown summary alone at rc 0 is not clean" 1 "$(printf 'Everything looks great\n' | gb "$RS1" check lint colon --rc 0 >/dev/null; echo $?)"
check "ruff unknown fix-hint shape fails" 1 "$(printf '%s\nFound 2 errors.\n[*] 2 can be repaired with magic.\n' "$FIND" | gb "$RS1" check lint colon --rc 1 >/dev/null; echo $?)"

# the ruff, pyright and hadolint paths with stubs on PATH
RF=$(newproj ruffproj)
mkdir -p "$RF/.claude"
printf 'app/m.py:1:8: F401 [*] os imported but unused\napp/m.py:3:1: E402 Module level import not at top of file\nFound 2 errors.\n[*] 1 fixable with the \140--fix\140 option.\n' >"$T/ruff2.txt"
runr() { STUB_RUFF="$T/ruff2.txt" STUB_RUFF_RC="${RUFF_RC:-1}" PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RF" run "$@" 2>&1; }
out=$(runr record); check "ruff: record exits 0" 0 $?
check "ruff: both findings are entries" 2 "$(nent "$RF/$BL")"
contains "ruff: the gate line names ruff" "# gate${tab}lint${tab}ruff" "$(cat "$RF/$BL")"
out=$(runr check); check "ruff: control passes" 0 $?
printf 'app/m.py:9:1: F401 [*] os imported but unused\napp/m.py:30:1: E402 Module level import not at top of file\nFound 2 errors.\n' >"$T/ruff2.txt"
out=$(runr check); check "ruff: moved findings pass" 0 $?
printf 'app/m.py:1:8: F401 [*] os imported but unused\napp/m.py:3:1: E402 Module level import not at top of file\napp/n.py:1:1: F821 Undefined name x\n' >"$T/ruff2.txt"
out=$(runr check); check "ruff: a new finding fails" 1 $?
contains "ruff: the new finding is named" "NEW lint: app/n.py" "$out"
# the findings of the plugin's own seeded files never enter the baseline and never fail the gate; every other file does.
RS=$(newproj ruffseeded)
mkdir -p "$RS/.claude" "$RS/scripts"
cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$RS/scripts/seeded-files.sh"
printf 'x = 1\n' >"$RS/scripts/py-env.py"; printf 'y = 1\n' >"$RS/scripts/mine.py"
RSH=$(shasum -a 256 "$RS/scripts/py-env.py" | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/py-env.py": { "origin_hash": "%s", "path": "scripts/py-env.py" }\n  }\n}\n' "$RSH" >"$RS/.claude/harness.json"
printf 'scripts/py-env.py\n' >"$RS/.claude/seeded-paths.txt"
printf 'scripts/py-env.py:1:1: E501 Line too long\nscripts/py-env.py:2:1: D100 Missing docstring\nscripts/mine.py:1:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\nFound 4 errors.\n' >"$T/ruff-seeded.txt"
runrs() { STUB_RUFF="$T/ruff-seeded.txt" STUB_RUFF_RC="${RUFF_RC:-1}" PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RS" run "$@" 2>&1; }
out=$(runrs record); check "seeded lint: record exits 0" 0 $?
check "seeded lint: only the project findings are entries" 2 "$(nent "$RS/$BL")"
case "$(cat "$RS/$BL")" in *py-env.py*) echo "FAIL seeded lint: a seeded file is in the baseline"; fail=1 ;; *) echo "ok   seeded lint: no seeded file in the baseline" ;; esac
contains "seeded lint: a file under scripts/ that is not on the list is recorded" "scripts/mine.py" "$(cat "$RS/$BL")"
out=$(runrs check); check "seeded lint: control passes" 0 $?
printf 'scripts/py-env.py:1:1: E501 Line too long\nscripts/py-env.py:5:1: D103 Missing docstring\nscripts/mine.py:1:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-seeded.txt"
out=$(runrs check); check "seeded lint: a new finding in a seeded file does not fail the gate" 0 $?
printf 'scripts/mine.py:1:1: E501 Line too long\nscripts/mine.py:2:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-seeded.txt"
out=$(runrs check); check "seeded lint: a new finding in an unlisted file under scripts/ fails" 1 $?
printf '# edited\n' >>"$RS/scripts/py-env.py"
printf 'scripts/py-env.py:1:1: E501 Line too long\n' >"$T/ruff-seeded.txt"
out=$(runrs check); check "seeded lint: an edited seeded file is gated again" 1 $?
printf 'not a manifest\n' >"$RS/.claude/harness.json"
printf 'app/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-seeded.txt"
out=$(runrs check); check "seeded lint: an unreadable manifest fails closed" 1 $?
# the path of a ruff line is the text before :line:col:, so a project file with a colon in its name is not mistaken for a seeded file.
RC1=$(newproj ruffcolon)
mkdir -p "$RC1/.claude" "$RC1/scripts"
cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$RC1/scripts/seeded-files.sh"
printf 'x = 1\n' >"$RC1/scripts/py-env.py"; printf 'z = 1\n' >"$RC1/scripts/py-env.py:x.py"
RC1H=$(shasum -a 256 "$RC1/scripts/py-env.py" | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/py-env.py": { "origin_hash": "%s", "path": "scripts/py-env.py" }\n  }\n}\n' "$RC1H" >"$RC1/.claude/harness.json"
printf 'scripts/py-env.py\n' >"$RC1/.claude/seeded-paths.txt"
printf 'scripts/py-env.py:1:1: E501 Line too long\nscripts/py-env.py:x.py:1:1: E501 Line too long\nFound 2 errors.\n' >"$T/ruff-colon.txt"
runrc() { STUB_RUFF="$T/ruff-colon.txt" STUB_RUFF_RC="${RUFF_RC:-1}" PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RC1" run "$@" 2>&1; }
out=$(runrc record); check "colon name: record exits 0" 0 $?
check "colon name: the project file is the only entry" 1 "$(nent "$RC1/$BL")"
contains "colon name: the entry names the project file" "scripts/py-env.py:x.py" "$(cat "$RC1/$BL")"
out=$(runrc check); check "colon name: control passes" 0 $?
printf 'scripts/py-env.py:x.py:1:1: E501 Line too long\nscripts/py-env.py:x.py:2:1: E501 Line too long\n' >"$T/ruff-colon.txt"
out=$(runrc check); check "colon name: a new finding in the project file fails" 1 $?
printf 'scripts/py-env.py:3:1: E501 Line too long\nscripts/py-env.py:x.py:1:1: E501 Line too long\n' >"$T/ruff-colon.txt"
out=$(runrc check); check "colon name: a new finding in the seeded file still passes" 0 $?
printf 'no position here\n' >"$T/ruff-colon.txt"
out=$(runrc check); check "colon name: a line with no position is kept and fails" 1 $?

# eslint output, under the same rules.
mkdir -p "$T/esbin"
cat >"$T/esbin/eslint" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_ESLINT"; exit "${STUB_ESLINT_RC:-1}"
STUB
printf '#!/bin/sh\nshift\nexec "$@"\n' >"$T/esbin/pnpm"; chmod +x "$T/esbin/eslint" "$T/esbin/pnpm"
ln -sf "$(command -v node)" "$T/esbin/node"
RE=$(cd "$(newproj eslintseeded)" && pwd -P)
mkdir -p "$RE/.claude" "$RE/scripts" "$RE/node_modules"
printf '{}\n' >"$RE/package.json"; printf 'export default []\n' >"$RE/eslint.config.mjs"
cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$RE/scripts/seeded-files.sh"
REH=$(shasum -a 256 "$RE/scripts/seeded-files.sh" | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/seeded-files.sh": { "origin_hash": "%s", "path": "scripts/seeded-files.sh" }\n  }\n}\n' "$REH" >"$RE/.claude/harness.json"
printf 'scripts/seeded-files.sh\n' >"$RE/.claude/seeded-paths.txt"
eslj() { # eslj <seeded message count> <project message count>: eslint json with that many findings in the seeded file and in src/a.ts
  node -e 'var r=process.argv[1],n=+process.argv[2],m=+process.argv[3],mk=function(c){var a=[],i;for(i=0;i<c;i++)a.push({ruleId:"semi"+i,severity:2,message:"Msg"+i+".",line:i+1,column:1});return a;};console.log(JSON.stringify([{filePath:r+"/scripts/seeded-files.sh",messages:mk(n)},{filePath:r+"/src/a.ts",messages:mk(m)}]));' "$RE" "$1" "$2"
}
runre() { STUB_ESLINT="$T/eslj.json" STUB_ESLINT_RC="${ESRC:-1}" PATH="$T/esbin:/usr/bin:/bin" bash "$G" -C "$RE" run "$@" 2>&1; }
eslj 2 1 >"$T/eslj.json"
out=$(runre record); check "seeded eslint: record exits 0" 0 $?
check "seeded eslint: only the project finding is an entry" 1 "$(nent "$RE/$BL")"
case "$(cat "$RE/$BL")" in *seeded-files.sh*) echo "FAIL seeded eslint: a seeded file is in the baseline"; fail=1 ;; *) echo "ok   seeded eslint: no seeded file in the baseline" ;; esac
out=$(runre check); check "seeded eslint: control passes" 0 $?
eslj 5 1 >"$T/eslj.json"
out=$(runre check); check "seeded eslint: new findings in a seeded file do not fail" 0 $?
eslj 0 2 >"$T/eslj.json"
out=$(runre check); check "seeded eslint: a new finding in a project file fails" 1 $?
eslj 1 1 >"$T/eslj.json"
printf '# edited\n' >>"$RE/scripts/seeded-files.sh"
out=$(runre check); check "seeded eslint: an edited seeded file is gated again" 1 $?

PYP=$(newproj pyproj)
mkdir -p "$PYP/.claude"; printf '{}\n' >"$PYP/pyrightconfig.json"
printf '/abs/proj/app/m.py\n  /abs/proj/app/m.py:4:5 - error: "x" is not defined (reportUndefinedVariable)\n1 error, 0 warnings, 0 informations \n' >"$T/pyr2.txt"
runp() { STUB_PYR="$T/pyr2.txt" STUB_PYR_RC=1 PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$PYP" run "$@" 2>&1; }
out=$(runp record); check "pyright: record exits 0" 0 $?
check "pyright: one entry" 1 "$(nent "$PYP/$BL")"
contains "pyright: the gate line names pyright" "# gate${tab}types${tab}pyright" "$(cat "$PYP/$BL")"
out=$(runp check); check "pyright: control passes" 0 $?
sed 's/4:5/44:5/' "$T/pyr2.txt" >"$T/pyr3.txt"; cp "$T/pyr3.txt" "$T/pyr2.txt"
out=$(runp check); check "pyright: a moved finding passes" 0 $?
sed 's/reportUndefinedVariable/reportOther/' "$T/pyr2.txt" >"$T/pyr3.txt"; cp "$T/pyr3.txt" "$T/pyr2.txt"
out=$(runp check); check "pyright: a changed rule fails" 1 $?
HD=$(newproj hado)
mkdir -p "$HD/scripts" "$HD/.claude" "$T/hadobin"
cp "$ROOT/skills/scaffold/shared/template/scripts/check-dockerfile.sh" "$HD/scripts/check-dockerfile.sh"; cp "$ROOT/skills/scaffold/shared/template/scripts/lib.sh" "$HD/scripts/lib.sh"
printf 'FROM node:22@sha256:%064d\nUSER 1000\n' 0 >"$HD/Dockerfile"
cat >"$T/hadobin/hadolint" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_HADO"; exit "${STUB_HADO_RC:-0}"
STUB
chmod +x "$T/hadobin/hadolint"
printf 'Dockerfile:2 DL3059 info: Multiple consecutive RUN instructions. Consider consolidation.\n' >"$T/hado.txt"
runhd() { STUB_HADO="$T/hado.txt" STUB_HADO_RC="${HADO_RC:-1}" PATH="$T/hadobin:/usr/bin:/bin" bash "$G" -C "$HD" run "$@" 2>&1; }
out=$(runhd record); check "hadolint: record exits 0" 0 $?
check "hadolint: the finding is one entry" 1 "$(nent "$HD/$BL")"
contains "hadolint: the entry has the code and message" "Dockerfile${tab}1${tab}DL3059 info: Multiple consecutive" "$(cat "$HD/$BL")"
out=$(runhd check); check "hadolint: control passes with its summary line in the output" 0 $?
sed 's/Dockerfile:2/Dockerfile:7/' "$T/hado.txt" >"$T/hado2.txt"; cp "$T/hado2.txt" "$T/hado.txt"
out=$(runhd check); check "hadolint: a moved finding passes" 0 $?
printf 'Dockerfile:7 DL3059 info: Multiple consecutive RUN instructions. Consider consolidation.\nDockerfile:9 DL3025 warning: Use arguments JSON notation for CMD and ENTRYPOINT arguments\n' >"$T/hado.txt"
out=$(runhd check); check "hadolint: a new finding fails" 1 $?
contains "hadolint: the new finding is named" "NEW dockerfile: Dockerfile: DL3025 warning" "$out"
HADO_RC=0; : >"$T/hado.txt"
out=$(runhd check); check "hadolint: clean output passes" 0 $?

# a script gate that prints nothing did not run
SG=$(newproj silent)
mkdir -p "$SG/scripts" "$SG/.claude"; printf 'FROM scratch\n' >"$SG/Dockerfile"
printf '#!/usr/bin/env bash\necho "Dockerfile:1: Use a pinned base image" >&2\necho "Dockerfile:2: Add a USER" >&2\nexit 1\n' >"$SG/scripts/check-dockerfile.sh"
out=$(bash "$G" -C "$SG" run record 2>&1); check "script gate: record exits 0" 0 $?
check "script gate: two entries recorded" 2 "$(nent "$SG/$BL")"
out=$(bash "$G" -C "$SG" run check 2>&1); check "script gate: control passes" 0 $?
printf '#!/usr/bin/env bash\nexit 0\n' >"$SG/scripts/check-dockerfile.sh"
out=$(bash "$G" -C "$SG" run check 2>&1); check "script gate: a silent script fails run check" 1 $?
contains "script gate: the silence is explained" "did not run" "$out"
out=$(bash "$G" -C "$SG" run prune 2>&1); check "script gate: a silent script fails run prune" 1 $?
SG2=$(newproj silent2)
mkdir -p "$SG2/scripts"; printf 'FROM scratch\n' >"$SG2/Dockerfile"; cp "$SG/scripts/check-dockerfile.sh" "$SG2/scripts/"; cp "$SG/scripts/lib.sh" "$SG2/scripts/"
out=$(bash "$G" -C "$SG2" run record 2>&1); check "script gate: a silent script fails run record" 1 $?
exists=no; [ -f "$SG2/$BL" ] && exists=yes; check "script gate: nothing was written" no "$exists"
printf '#!/usr/bin/env bash\necho "check-dockerfile: ok (1 file)"\n' >"$SG2/scripts/check-dockerfile.sh"
out=$(bash "$G" -C "$SG2" run record 2>&1); check "script gate: control, an ok line records" 0 $?
out=$(bash "$G" -C "$SG2" run check 2>&1); check "script gate: control, an ok line passes run check" 0 $?

# trailing whitespace does not hide a summary
out=$(printf '%s\n1 problem  \t\n' "$OLD" | gb "$P" check lint colon --rc 1); check "a summary with trailing spaces is a summary" 0 $?

# record replaces a v1 file; check, prune, validate and growth keep failing on it
V3=$(newproj v1rec)
mkdir -p "$V3/.claude"; printf '# templatecentral gate baseline v1\nlint\ta.ts\t1\tOld\n' >"$V3/$BL"
out=$(printf 'a.ts:1:1: Old\n' | gb "$V3" record lint colon); check "record replaces a v1 file" 0 $?
contains "record says it replaced a v1 file" "NOTE" "$out"
check "the replacement is v2" "$HEADER_LINE" "$(head -n 1 "$V3/$BL")"
out=$(gb "$V3" validate); check "the replacement validates" 0 $?
V4=$(newproj v1refresh)
mkdir -p "$V4/node_modules" "$V4/.claude"
printf '{"dependencies":{"@nestjs/core":"1"}}\n' >"$V4/package.json"; printf '{}\n' >"$V4/nest-cli.json"
printf 'export default []\n' >"$V4/eslint.config.mjs"; printf 'node_modules\n' >"$V4/.gitignore"
printf '# templatecentral gate baseline v1\nlint\ta.ts\t1\tOld\n' >"$V4/$BL"
(cd "$V4" && git init -q -b main && git add -A && gitc commit -qm init) >/dev/null 2>&1
printf 'a.ts:1:1: Old\n' >"$T/lint6.txt"
out=$(STUB_LINT="$T/lint6.txt" STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$REFRESH" "$V4" --apply --gate-baseline 2>&1)
check "harness-refresh replaces a v1 file" "$HEADER_LINE" "$(head -n 1 "$V4/$BL")"
check "the replacement keeps the finding" 1 "$(nentx "$V4/$BL")"
# the refresh route copies the wrapper next to the reader, and the copied wrapper fails closed
check "refresh copies the reader" yes "$([ -x "$V4/scripts/gate-baseline.sh" ] && echo yes || echo no)"
check "refresh copies the wrapper" yes "$([ -x "$V4/scripts/gate-baselined.sh" ] && echo yes || echo no)"
check "the copied wrapper is the template" 0 "$(cmp -s "$V4/scripts/gate-baselined.sh" "$ROOT/skills/scaffold/shared/template/scripts/gate-baselined.sh"; echo $?)"
printf '#!/usr/bin/env bash\nexit 3\n' >"$V4/scripts/check-workflows.sh"
(cd "$V4" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh) >/dev/null 2>&1; check "refresh route: an unrecorded gate returns the command's own rc" 3 $?
bash "$V4/scripts/gate-baselined.sh" lint -- sh -c 'echo not json; exit 1' >/dev/null 2>&1; check "refresh route: a failing recorded lint gate never passes unread" 2 $?

# stderr noise does not fail a run; a crash with only stderr does
RE=$(newproj stderr)
mkdir -p "$RE/node_modules" "$RE/.claude"
printf '{}\n' >"$RE/package.json"; printf 'export default []\n' >"$RE/eslint.config.mjs"
printf '%s\n' "$OLD" >"$T/lint7.txt"
rune() { STUB_LINT="$T/lint7.txt" STUB_TSC="$T/empty.txt" STUB_ERR="${ERRF:-}" STUB_LINT_RC="${LRC:-}" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RE" run "$@" 2>&1; }
out=$(rune record); check "stderr: record exits 0" 0 $?
printf 'WARN deprecated package foo\n' >"$T/err7.txt"; ERRF="$T/err7.txt"
out=$(rune check); check "stderr: findings at rc 1 with a WARN line on stderr pass" 0 $?
ERRF=
printf 'a.ts:1:1: New [Error/n]\n%s\n' "$OLD" >"$T/lint7.txt"; ERRF="$T/err7.txt"
out=$(rune check); check "stderr: a new finding still fails with stderr noise" 1 $?
ERRF=; : >"$T/lint7.txt"; printf 'Error: eslint crashed\n' >"$T/err8.txt"; ERRF="$T/err8.txt"; LRC=2
out=$(rune check); check "stderr: a crash with only stderr text fails" 1 $?
contains "stderr: the crash text is shown" "eslint crashed" "$out"
ERRF=; LRC=2
out=$(rune check); check "stderr: a non-zero exit with no output fails" 1 $?
ERRF=; LRC=
# eslint exiting 2 is a crash by exit code, whatever stderr says; stderr is shown, not judged
printf '%s\n' "$OLD" >"$T/lint7.txt"; printf 'Error: Cannot read config file: eslint.config.mjs\n' >"$T/err9.txt"; ERRF="$T/err9.txt"; LRC=1
out=$(rune check); check "stderr: control, baselined stdout and stderr text at exit 1 pass" 0 $?
LRC=2
out=$(rune check); check "stderr: baselined stdout and crash text at exit 2 fail" 1 $?
contains "stderr: the exit 2 crash text is shown" "Cannot read config file" "$out"
ERRF=; LRC=2
out=$(rune check); check "stderr: eslint at exit 2 with baselined stdout and no stderr text fails" 1 $?
# a finding that only stderr carries is not judged, so exit 1 with no finding on stdout fails
: >"$T/lint7.txt"; printf 'a.ts:1:1: New [Error/n]\n' >"$T/err10.txt"; ERRF="$T/err10.txt"; LRC=1
out=$(rune check); check "stderr: a finding on stderr only, at exit 1, fails" 1 $?
contains "stderr: a finding on stderr only is not read, and stderr is shown" "a.ts:1:1: New" "$out"
ERRF=; LRC=
# a pyright version notice is not a finding, whatever the exit code
PYN='  app/m.py:3:1 - error: Old type problem (reportGeneralTypeIssues)
1 error, 0 warnings, 0 informations'
PYW='WARNING: there is a new pyright version available (v1.1.400 -> v1.1.410).
Please install the new version or set PYRIGHT_PYTHON_FORCE_VERSION to latest'
PY=$(newproj pynotice)
printf '%s\n' "$PYN" | gb "$PY" record types pyright --tool pyright >/dev/null
out=$(printf '%s\n%s\n' "$PYN" "$PYW" | gb "$PY" check types pyright --tool pyright --rc 1); check "pyright: a version notice at exit 1 passes" 0 $?
out=$(printf '%s\n%s\n' "$PYN" "WARNING: something else is wrong" | gb "$PY" check types pyright --tool pyright --rc 1); check "pyright: control, another unreadable line at exit 1 fails" 1 $?

# pyright configured but missing is a failure, not a skip
RPM=$(newproj pyrmissing)
mkdir -p "$RPM/.claude"; printf '{}\n' >"$RPM/pyrightconfig.json"
printf '%s\n# gate\ttypes\tpyright\ntypes\tapp/m.py\t1\tOld\n' "$HEADER_LINE" >"$RPM/$BL"
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RPM" run check 2>&1); check "pyright: configured, binary missing fails run check" 1 $?
contains "pyright: the reason is named" "configured but not installed" "$out"
printf '%s\n' "$HEADER_LINE" >"$RPM/$BL"
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RPM" run check 2>&1); check "pyright: configured, binary missing fails even when not recorded" 1 $?
rm -f "$RPM/pyrightconfig.json"
out=$(PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RPM" run check 2>&1); check "pyright: control, not configured is skipped" 0 $?

# record and run dry refuse a failed run with no output
out=$(: | gb "$P" record fresh colon --rc 1); check "record refuses rc 1 with empty output" 1 $?
out=$(: | gb "$P" record fresh colon --rc 0); check "control: record accepts rc 0 with empty output" 0 $?
RD=$(newproj dryfail)
mkdir -p "$RD/node_modules"; printf '{}\n' >"$RD/package.json"; printf 'export default []\n' >"$RD/eslint.config.mjs"
: >"$T/empty2.txt"
out=$(STUB_LINT="$T/empty2.txt" STUB_LINT_RC=2 STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RD" run dry 2>&1)
contains "run dry refuses a failed run with no output" "would NOT be recorded" "$out"
out=$(STUB_LINT="$T/empty2.txt" STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RD" run dry 2>&1)
contains "control: run dry on a clean run records zero" "lint would record 0 finding(s)" "$out"

# eslint 9 has no unix formatter; the gate reads -f json and fails closed on output it cannot parse
RJ=$(newproj eslintjson)
mkdir -p "$RJ/node_modules" "$RJ/.claude"
printf '{}\n' >"$RJ/package.json"; printf 'export default []\n' >"$RJ/eslint.config.mjs"
printf 'src/a.ts:3:1: Unexpected any [Error/no-any]\nsrc/a.ts:5:2: Unused [Warning/no-unused]\nsrc/b.ts:1:1: Bare message\n' >"$T/lint9.txt"
runj() { STUB_LINT="$T/lint9.txt" STUB_TSC="$T/empty.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$RJ" run "$@" 2>&1; }
out=$(runj record); check "eslint 9: run record works without the unix formatter" 0 $?
contains "eslint 9: record counts every finding" "lint recorded 3 finding(s)" "$out"
contains "eslint 9: the entry keeps message and rule" "lint${tab}src/a.ts${tab}1${tab}Unexpected any [Error/no-any]" "$(cat "$RJ/$BL")"
contains "eslint 9: a warning keeps its severity" "Unused [Warning/no-unused]" "$(cat "$RJ/$BL")"
out=$(runj check); check "eslint 9: run check passes on the recorded state" 0 $?
printf '%s\nsrc/c.ts:1:1: New [Error/n]\n' "$(cat "$T/lint9.txt")" >"$T/lint9.txt"
out=$(runj check); check "eslint 9: a new finding fails" 1 $?
contains "eslint 9: the new finding is named" "NEW lint: src/c.ts" "$out"
mkdir -p "$T/badjson"
ln -sf "$(command -v node)" "$T/badjson/node"
for kind in text object empty; do
  case $kind in
    text) body='not json at all' ;;
    object) body='{"results":[]}' ;;
    empty) body='' ;;
  esac
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" '"'"'%s'"'"'\nexit 0\n' "$body" >"$T/badjson/pnpm"; chmod +x "$T/badjson/pnpm"
  out=$(PATH="$T/badjson:/usr/bin:/bin" bash "$G" -C "$RJ" run check 2>&1); check "eslint 9: $kind output at exit 0 fails closed" 1 $?
  contains "eslint 9: $kind output is named" "cannot be parsed" "$out"
  out=$(PATH="$T/badjson:/usr/bin:/bin" bash "$G" -C "$RJ" run dry 2>&1)
  contains "eslint 9: run dry refuses $kind output" "would NOT be recorded" "$out"
done
printf '#!/usr/bin/env bash\necho "[]"\nexit 0\n' >"$T/badjson/pnpm"
out=$(PATH="$T/badjson:/usr/bin:/bin" bash "$G" -C "$RJ" run dry 2>&1)
contains "eslint 9: control, an empty JSON array is a clean run" "lint would record 0 finding(s)" "$out"
mkdir -p "$T/nonode"
printf '#!/usr/bin/env bash\necho "[]"\nexit 0\n' >"$T/nonode/pnpm"; chmod +x "$T/nonode/pnpm"
if ! PATH="$T/nonode:/usr/bin:/bin" command -v node >/dev/null 2>&1; then
  out=$(PATH="$T/nonode:/usr/bin:/bin" bash "$G" -C "$RJ" run check 2>&1); check "eslint 9: no node to read the JSON fails closed" 1 $?
fi

# a message that holds an absolute path matches on another machine; nothing else about the entry is relaxed
PA=$(newproj machineA); PB=$(newproj machineB)
PAP=$(cd "$PA" && pwd -P); PBP=$(cd "$PB" && pwd -P)
STORE='node_modules/.pnpm/vite@6.0.11/node_modules/vite/dist/x.js'
printf 'src/a.ts:3:1: Cannot resolve %s/%s here [Error/no-resolve]\nsrc/a.ts:4:1: See %s/src/other.ts [Error/ref]\n' "$PAP" "$STORE" "$PAP" | gb "$PA" record lint colon >/dev/null; check "paths in messages: record exits 0" 0 $?
absent "paths in messages: the project root is not recorded" "$PAP" "$(cat "$PA/$BL")"
contains "paths in messages: the store path stays with its package and version" "Cannot resolve $STORE here" "$(cat "$PA/$BL")"
mkdir -p "$PB/.claude"; cp "$PA/$BL" "$PB/$BL"
printf 'src/a.ts:30:1: Cannot resolve %s/%s here [Error/no-resolve]\nsrc/a.ts:40:1: See %s/src/other.ts [Error/ref]\n' "$PBP" "$STORE" "$PBP" | gb "$PB" check lint colon >/dev/null; check "paths in messages: another machine's root still matches" 0 $?
printf 'src/a.ts:3:1: Cannot resolve %s/%s here [Error/no-resolve]\n' "$PBP" "node_modules/.pnpm/vite@5.4.0/node_modules/vite/dist/x.js" | gb "$PB" check lint colon >/dev/null; check "paths in messages: another package version is a new finding" 1 $?
printf 'src/a.ts:3:1: Cannot resolve %s/%s here [Error/no-resolve]\n' "$PBP" "node_modules/.pnpm/vite@6.0.11/node_modules/vite/dist/y.js" | gb "$PB" check lint colon >/dev/null; check "paths in messages: another file under the package is a new finding" 1 $?
printf 'src/a.ts:3:1: Cannot resolve %s/%s here [Error/no-resolve]\nsrc/a.ts:9:1: Cannot resolve %s/%s here [Error/no-resolve]\n' "$PBP" "$STORE" "$PBP" "$STORE" | gb "$PB" check lint colon >/dev/null; check "paths in messages: a second copy is still growth" 1 $?
printf 'src/a.ts:4:1: See %s/src/another.ts [Error/ref]\n' "$PBP" | gb "$PB" check lint colon >/dev/null; check "paths in messages: a different project file is a new finding" 1 $?
# each pair below differs only through the stripping, so a wrong strip makes the check pass
printf 'a.ts:1:1: See xsrc/other.ts [Error/ref]\na.ts:2:1: See other/x.ts [Error/ref]\na.ts:3:1: Elsewhere node_modules/.pnpm/zed@1.0.0/x.js [Error/ref]\n' | gb "$PB" record lint3 colon >/dev/null
printf 'a.ts:1:1: See x%s/src/other.ts [Error/ref]\n' "$PBP" | gb "$PB" check lint3 colon >/dev/null; check "paths in messages: a root glued to other text is left alone" 1 $?
printf 'a.ts:2:1: See /other/x.ts [Error/ref]\n' | gb "$PB" check lint3 colon >/dev/null; check "paths in messages: a non-store path outside the project keeps its leading slash" 1 $?
printf 'a.ts:3:1: Elsewhere x/third/node_modules/.pnpm/zed@1.0.0/x.js [Error/ref]\n' | gb "$PB" check lint3 colon >/dev/null; check "paths in messages: a store prefix glued to other text is left alone" 1 $?
printf 'a.ts:1:1: See xsrc/other.ts [Error/ref]\na.ts:2:1: See other/x.ts [Error/ref]\na.ts:3:1: Elsewhere node_modules/.pnpm/zed@1.0.0/x.js [Error/ref]\n' | gb "$PB" check lint3 colon >/dev/null; check "paths in messages: control, the recorded lines pass unchanged" 0 $?

# a relative root is never stripped from a message: ./foo/bar and foo/bar stay different, with the default root and with -C app
RR=$(newproj relroot); mkdir -p "$RR/.claude" "$RR/app/.claude"
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module './foo/bar'. [Error/import/no-unresolved]\n" | bash "$G" record lint colon >/dev/null 2>&1); check "relative root: record with the default root" 0 $?
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module 'foo/bar'. [Error/import/no-unresolved]\n" | bash "$G" check lint colon >/dev/null 2>&1); check "relative root: foo/bar is not the recorded ./foo/bar (default root)" 1 $?
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module './foo/bar'. [Error/import/no-unresolved]\n" | bash "$G" check lint colon >/dev/null 2>&1); check "relative root: the recorded line itself passes (default root)" 0 $?
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module './app/x'. [Error/import/no-unresolved]\n" | bash "$G" -C app record lint colon >/dev/null 2>&1); check "relative root: record with -C app" 0 $?
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module 'app/x'. [Error/import/no-unresolved]\n" | bash "$G" -C app check lint colon >/dev/null 2>&1); check "relative root: app/x is not the recorded ./app/x (-C app)" 1 $?
# revert detector: a relative root named app must not make app/x look like x
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module 'y'. [Error/import/no-unresolved]\n" | bash "$G" -C app record lint4 colon >/dev/null 2>&1); check "relative root: record y with -C app" 0 $?
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module 'app/y'. [Error/import/no-unresolved]\n" | bash "$G" -C app check lint4 colon >/dev/null 2>&1); check "relative root: app/y is not the recorded y (-C app)" 1 $?
RA=$(cd "$RR/app" && pwd -P)
printf "a.ts:1:1: Unable to resolve path to module './foo/bar'. [Error/import/no-unresolved]\n" | gb "$RR" record lint2 colon >/dev/null
(cd "$RR" && printf "a.ts:1:1: Unable to resolve path to module './foo/bar'. [Error/import/no-unresolved]\n" | bash "$G" check lint2 colon >/dev/null 2>&1); check "relative root: an absolute -C record and a default-root check agree on ./foo/bar (no false NEW)" 0 $?
printf 'a.ts:1:1: See %s/x.ts [Error/ref]\n' "$RA" | gb "$RR/app" record lint3 colon >/dev/null
(cd "$RR" && printf 'a.ts:1:1: See x.ts [Error/ref]\n' | bash "$G" -C app check lint3 colon >/dev/null 2>&1); check "relative root: an absolute root in a message is still stripped under -C app" 0 $?
# a root of / and a root with regex characters strip nothing wrong
RX=$(newproj 'we+ird.(root)[1]'); mkdir -p "$RX/.claude"; RXP=$(cd "$RX" && pwd -P)
printf 'a.ts:1:1: See %s/x.ts [Error/ref]\n' "$RXP" | gb "$RX" record lint colon >/dev/null
printf 'a.ts:1:1: See x.ts [Error/ref]\n' | gb "$RX" check lint colon >/dev/null; check "regex characters in the root: the root is stripped literally" 0 $?
printf 'a.ts:1:1: See %s/x.ts [Error/ref]\n' "$(dirname "$RXP")/weird.(root)[1]" | gb "$RX" check lint colon >/dev/null; check "regex characters in the root: a look-alike root is not stripped" 1 $?
printf 'a.ts:1:1: See /x.ts [Error/ref]\n' | bash "$G" -C / -f "$T/rootslash.txt" record lint colon >/dev/null 2>&1
absent "root /: nothing is stripped, a message keeps its leading slash" "See x.ts" "$(cat "$T/rootslash.txt" 2>/dev/null)"

# path hardening: a file name cannot forge a finding line
printf '#!/usr/bin/env bash\nprintf %%s '"'"'[{"filePath":"a.ts:1:1: forged\nb.ts","messages":[{"line":2,"column":3,"message":"real","severity":2,"ruleId":"r"}]}]'"'"'\n' >"$T/badjson/pnpm"; chmod +x "$T/badjson/pnpm"
out=$(PATH="$T/badjson:/usr/bin:/bin" bash "$G" -C "$RJ" run dry 2>&1)
contains "eslint json: a file name with a newline cannot forge a finding" "would NOT be recorded" "$out"
printf '#!/usr/bin/env bash\nprintf %%s '"'"'[{"filePath":"a.ts:1:1: forged:9:9: x","messages":[{"line":2,"column":3,"message":"real","severity":2,"ruleId":"r"}]}]'"'"'\n' >"$T/badjson/pnpm"
out=$(PATH="$T/badjson:/usr/bin:/bin" bash "$G" -C "$RJ" -f "$T/forge.txt" run record 2>&1)
absent "eslint json: a file name with :1:1: cannot become the recorded file" "lint${tab}a.ts${tab}" "$(cat "$T/forge.txt" 2>/dev/null)"

printf 'src/z.ts:3:1: Cannot resolve %s/%s here [Error/no-resolve]\n' "$PBP" "$STORE" | gb "$PB" check lint colon >/dev/null; check "paths in messages: the same message in another file is a new finding" 1 $?
printf 'a.ts:1:1: Elsewhere /other/node_modules/.pnpm/zed@1.0.0/node_modules/zed/i.js [Error/e]\n' | gb "$PB" record lint2 colon >/dev/null
printf 'a.ts:1:1: Elsewhere /third/place/node_modules/.pnpm/zed@1.0.0/node_modules/zed/i.js [Error/e]\n' | gb "$PB" check lint2 colon >/dev/null; check "paths in messages: an outside store prefix is dropped, package and version kept" 0 $?
printf 'a.ts:1:1: Elsewhere /third/place/node_modules/.pnpm/zed@2.0.0/node_modules/zed/i.js [Error/e]\n' | gb "$PB" check lint2 colon >/dev/null; check "paths in messages: control, another version of the outside package fails" 1 $?

# The seeded wrapper scripts/gate-baselined.sh: the entry point every seeded gate calls.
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
out=$(cd "$WQ" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "wrapper, no baseline file: the command runs unchanged, exit code kept" 7 $?
contains "wrapper, no baseline file: its output is kept" "passthrough" "$out"
printf '#!/usr/bin/env bash\nexit 0\n' >"$WQ/scripts/check-workflows.sh"
out=$(cd "$WQ" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "wrapper, no baseline file: a passing command passes" 0 $?
bash "$WP/scripts/gate-baseline.sh" -C "$WP" run record >/dev/null 2>&1; check "wrapper fixture: baseline recorded" 0 $?
check "wrapper fixture: two entries" 2 "$(nent "$WP/$BL")"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "wrapper, recorded findings only: control passes" 0 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\necho ".github/workflows/ci.yml:9: Add a permissions block" >&2\necho ".github/workflows/ci.yml:12: Do not echo secrets" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "wrapper: a new finding fails" 1 $?
contains "wrapper: the new finding is named" "Do not echo secrets" "$out"
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\necho ".github/workflows/ci.yml:9: Add a permissions block" >&2\necho ".github/workflows/ci.yml:9: Add a permissions block" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "attack g: a second copy of a recorded finding fails (count N+1)" 1 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/other.yml:9: Add a permissions block" >&2\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "attack f: a recorded message in another file is a new finding" 1 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:30: Add a permissions block" >&2\necho ".github/workflows/ci.yml:31: Pin the action to a SHA" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "control for f: the same findings on other lines of the same file pass" 0 $?
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2\necho ".github/workflows/ci.yml:9: Add a permissions block" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
# attack c: loosened keys forgive nothing extra, or are refused
WC=$(mkwp wild)
printf '%s\n# gate\tworkflows\tscript\nworkflows\t.github/workflows/ci.yml\t5\t*\n' "$HEADER_LINE" >"$WC/$BL"
out=$(cd "$WC" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack c: a wildcard fingerprint does not forgive findings" 1 $?
printf '%s\n# gate\tworkflows\tscript\nworkflows\t.github/workflows/ci.yml\t1\t\n' "$HEADER_LINE" >"$WC/$BL"
out=$(cd "$WC" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack c: an empty fingerprint is unreadable (exit 2)" 2 $?
printf '%s\n# gate\tworkflows\tscript\nworkflows\t.github/workflows/ci.yml\t1\n' "$HEADER_LINE" >"$WC/$BL"
out=$(cd "$WC" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack c: a path-only entry is unreadable (exit 2)" 2 $?
printf '%s\n# gate\tworkflows\tscript\nworkflows\t.github/workflows/ci.yml\t1\tPin the action to a SHA\nworkflows\t.github/workflows/ci.yml\t1\tPin the action to a SHA\n' "$HEADER_LINE" >"$WC/$BL"
out=$(cd "$WC" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack g: a duplicated entry is unreadable (exit 2)" 2 $?
# attack d: the baseline cannot be made to skip the gate
WD=$(mkwp bad)
bash "$WD/scripts/gate-baseline.sh" -C "$WD" run record >/dev/null 2>&1
good=$(cat "$WD/$BL")
# bad_bl <label> <command run in the project that damages the baseline>
bad_bl() {
  (cd "$WD" && eval "$2")
  out=$(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack d: $1 gives exit 2" 2 $?
  chmod 644 "${WD:?}/$BL" 2>/dev/null
  rm -rf "${WD:?}/${BL:?}"
  printf '%s\n' "$good" >"$WD/$BL"
}
bad_bl "an empty file" ': >.claude/gate-baseline.txt'
bad_bl "garbage" "printf 'hello\n' >.claude/gate-baseline.txt"
bad_bl "an old version header" "printf '# templatecentral gate baseline v1\n' >.claude/gate-baseline.txt"
bad_bl "a carriage return" "printf '%s\r\n' '$HEADER_LINE' >.claude/gate-baseline.txt"
bad_bl "unsorted entries" "printf '%s\n# gate\tworkflows\tscript\nworkflows\tb\t1\tx\nworkflows\ta\t1\tx\n' '$HEADER_LINE' >.claude/gate-baseline.txt"
bad_bl "a symlink" "rm -f .claude/gate-baseline.txt; ln -s ../scripts/check-workflows.sh .claude/gate-baseline.txt"
bad_bl "a dangling symlink" "rm -f .claude/gate-baseline.txt; ln -s /nonexistent/x .claude/gate-baseline.txt"
bad_bl "a directory" "rm -f .claude/gate-baseline.txt; mkdir .claude/gate-baseline.txt"
if [ "$(id -u)" != 0 ]; then bad_bl "an unreadable file (mode 000)" 'chmod 000 .claude/gate-baseline.txt'; fi
out=$(wr workflows -- bash scripts/check-workflows.sh); check "attack d control: the restored baseline passes" 0 $?
# attack e: the reader cannot be removed or swapped while a baseline exists
mv "$WD/scripts/gate-baseline.sh" "$T/reader.sh"
out=$(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack e: no reader script while a baseline exists is exit 2" 2 $?
ln -s "$T/reader.sh" "$WD/scripts/gate-baseline.sh"
out=$(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack e: a linked reader script is exit 2" 2 $?
rm -f "${WD:?}/scripts/gate-baseline.sh"; : >"$WD/scripts/gate-baseline.sh"
out=$(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack e: an empty reader script is exit 2" 2 $?
rm -f "${WD:?}/scripts/gate-baseline.sh"; cp "$G" "$WD/scripts/gate-baseline.sh"; cp "$(dirname "$G")/lib.sh" "$WD/scripts/lib.sh"
out=$(cd "$WD" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "attack e control: the restored reader passes" 0 $?
out=$(wr nonsense -- bash scripts/check-workflows.sh); check "wrapper: an unknown gate is exit 2" 2 $?
out=$(wr workflows); check "wrapper: a missing command is exit 2" 2 $?
WN=$(mkwp noreader); rm -f "${WN:?}/scripts/gate-baseline.sh"
printf '#!/usr/bin/env bash\nexit 5\n' >"$WN/scripts/check-workflows.sh"
out=$(cd "$WN" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "no baseline and no reader: the command runs unchanged" 5 $?
# Revert proof: a wrapper that does not call the reader lets a new finding through, so the cases above depend on the reader call.
printf '#!/usr/bin/env bash\nshift 2\nexec true\n' >"$WP/scripts/gate-baselined.sh"
printf '#!/usr/bin/env bash\necho ".github/workflows/ci.yml:3: Brand new" >&2\nexit 1\n' >"$WP/scripts/check-workflows.sh"
out=$(cd "$WP" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); check "wrapper revert proof: a no-op wrapper lets a new finding pass" 0 $?
cp "$WRAP" "$WP/scripts/gate-baselined.sh"
out=$(wr workflows -- bash scripts/check-workflows.sh); check "wrapper revert proof: the real wrapper fails it" 1 $?

# a baseline recorded in folder A matches in folder B
DA=$(cd "$(newproj foldA)" && pwd); DB=$(cd "$(newproj foldB)" && pwd)
for d in "$DA" "$DB"; do
  mkdir -p "$d/node_modules" "$d/scripts" "$d/src" "$d/.claude"; printf '{}\n' >"$d/package.json"; printf 'export default []\n' >"$d/eslint.config.mjs"
done
printf '%s/src/a.ts:3:1: Cannot find %s/src/b.ts [Error/r]\n' "$DA" "$DA" >"$T/lintA.txt"; : >"$T/tscA.txt"
printf '%s/src/a.ts:8:1: Cannot find %s/src/b.ts [Error/r]\n' "$DB" "$DB" >"$T/lintB.txt"
out=$(STUB_LINT="$T/lintA.txt" STUB_TSC="$T/tscA.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$DA" run record 2>&1); check "folder A: record exits 0" 0 $?
absent "folder A: the file holds no machine path" "$DA" "$(cat "$DA/$BL")"
cp "$DA/$BL" "$DB/$BL"
out=$(STUB_LINT="$T/lintB.txt" STUB_TSC="$T/tscA.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$DB" run check 2>&1); check "folder B: the baseline recorded in A matches" 0 $?
printf '%s/src/a.ts:8:1: Cannot find %s/src/c.ts [Error/r]\n' "$DB" "$DB" >"$T/lintB.txt"
out=$(STUB_LINT="$T/lintB.txt" STUB_TSC="$T/tscA.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$DB" run check 2>&1); check "folder B control: a different finding fails" 1 $?
# the lint gate also runs for an ESLint 8 project (.eslintrc*) and fails closed on output it cannot read
DE=$(newproj eslint8); mkdir -p "$DE/node_modules" "$DE/scripts"; printf '{}\n' >"$DE/package.json"; printf '{}\n' >"$DE/.eslintrc.json"
printf '%s\n' "$OLD" >"$T/lint8.txt"
out=$(STUB_LINT="$T/lint8.txt" STUB_TSC="$T/tscA.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$DE" run dry 2>&1); check "eslint 8 project (.eslintrc): the lint gate runs" 0 $?
contains "eslint 8 project: lint is read" "lint would record 3 finding(s)" "$out"
mkdir -p "$T/notjson"; printf '#!/usr/bin/env bash\necho "not json at all"\nexit 1\n' >"$T/notjson/pnpm"; chmod +x "$T/notjson/pnpm"; ln -sf "$(command -v node)" "$T/notjson/node"
out=$(PATH="$T/notjson:/usr/bin:/bin" bash "$G" -C "$DE" run record 2>&1); check "eslint output it cannot parse: record fails closed" 1 $?
# run <mode> <gate>: only the named gate runs
out=$(STUB_LINT="$T/lint8.txt" STUB_TSC="$T/tscA.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$DE" run dry lint 2>&1); check "run dry lint exits 0" 0 $?
contains "run dry lint: lint ran" "lint would record" "$out"
absent "run dry lint: types did not run" "types would record" "$out"
out=$(bash "$G" -C "$DE" run dry nonsense 2>&1); check "run: an unknown gate is exit 2" 2 $?

# the command after -- is the command that runs; the reader only reads its output.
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
  for n in eslint ruff tsc pyright python; do cp "$d/bin/stub" "$d/bin/$n"; done
  printf '#!/bin/sh\nshift\nexec "$@"\n' >"$d/bin/pnpm"; chmod +x "$d/bin/pnpm"
  printf '#!/bin/sh\nshift\nexec "$@"\n' >"$d/bin/uv"; printf '#!/bin/sh\nexec "$@"\n' >"$d/bin/npx"; chmod +x "$d/bin/uv" "$d/bin/npx"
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
# rec <dir> <gate> <adapter> <tool> <line...>: record the gate with these finding lines.
rec() { local d=$1 g=$2 a=$3 t=$4; shift 4; printf '%s\n' "$@" | gb "$d" record "$g" "$a" --tool "$t" --rc 1 >/dev/null; }
KG=$(mkgp kprobe)
rec "$KG" types pyright pyright 'a.py:3:5 - error: old (rule)'
tw "$KG" lint 1 /nonexistent ruff check src/; check "probe: a baseline with only a types gate, lint command exits 1: exit 1, not skipped" 1 $?
tw "$KG" lint 0 /nonexistent ruff check src/; check "probe control: the same lint command exiting 0 passes" 0 $?
printf '#!/usr/bin/env bash\nexit 3\n' >"$KG/scripts/check-workflows.sh"
tw "$KG" workflows 3 /nonexistent bash scripts/check-workflows.sh; check "probe: an unrecorded gate returns the command exit code" 3 $?
# Revert proof: the old design (the reader picks its own tool) skips to 0 here.
out=$(bash "$KG/scripts/gate-baseline.sh" -C "$KG" run check lint 2>&1); check "probe revert proof: the old run-check path exits 0 for the same project" 0 $?
contains "probe revert proof: it says the gate does not apply" "does not apply" "$out"
# recorded gate, command whose tool cannot be told: exit 2, never 0 for a failed command
tw "$KG" types 1 /nonexistent sh -c 'exit 1'; check "recorded gate, unknown tool, command fails: exit 2" 2 $?
tw "$KG" types 0 /nonexistent sh -c 'exit 0'; check "recorded gate, unknown tool, command passes: refused, exit 2" 2 $?
# per tool: the wrapped command keeps its own scope and flags
printf '%s/a.py:3:5 - error: old (rule)\n' "$KG" >"$T/k-pyr.txt"
tw "$KG" types 1 "$T/k-pyr.txt" python -I -m pyright src/; check "py wiring: pyright with its own scope, a recorded finding passes" 0 $?
contains "py wiring: the tool got its own arguments" "-I -m pyright src/" "$(cat "$KG/argv.log")"
printf '%s/a.py:3:5 - error: old (rule)\n%s/a.py:9:5 - error: new (rule)\n' "$KG" "$KG" >"$T/k-pyr2.txt"
tw "$KG" types 1 "$T/k-pyr2.txt" python -I -m pyright src/; check "py wiring: a new pyright finding fails" 1 $?
printf '' >"$T/k-empty.txt"
STUBERR='Traceback: boom' tw "$KG" types 2 "$T/k-empty.txt" python -I -m pyright src/; check "crash case: pyright crash with zero findings fails" 1 $?
KR=$(mkgp kruff)
rec "$KR" lint colon ruff 'src/a.py:1:1: F401 [*] os imported but unused'
printf 'src/a.py:1:1: F401 [*] os imported but unused\n' >"$T/k-ruff.txt"
tw "$KR" lint 1 "$T/k-ruff.txt" ruff check src/ test/; check "py wiring: ruff check src/ test/, a recorded finding passes" 0 $?
contains "py wiring: ruff got its scope and the concise format" "concise|check src/ test/" "$(cat "$KR/argv.log")"
printf 'src/a.py:1:1: F401 [*] os imported but unused\nsrc/b.py:2:1: E501 line too long\n' >"$T/k-ruff2.txt"
tw "$KR" lint 1 "$T/k-ruff2.txt" bash scripts/seeded-files.sh run ruff check --fix -- src/a.py; check "py lefthook wiring: ruff --fix {staged_files}, a new finding fails" 1 $?
contains "py lefthook wiring: --fix reaches ruff" "check --fix src/a.py" "$(cat "$KR/argv.log")"
STUBERR='ruff: error: boom' tw "$KR" lint 2 "$T/k-empty.txt" ruff check src/ test/; check "crash case: ruff crash with zero findings fails" 1 $?
KE=$(mkgp keslint)
rec "$KE" lint colon eslint 'src/a.ts:3:1: Unexpected any. [Error/no-explicit-any]'
printf '[{"filePath":"%s/src/a.ts","messages":[{"ruleId":"no-explicit-any","severity":2,"message":"Unexpected any.","line":3,"column":1}]}]\n' "$KE" >"$T/k-es.json"
tw "$KE" lint 1 "$T/k-es.json" eslint '{src,test}/**/*.{ts,tsx}'; check "nest wiring: eslint with its glob, a recorded finding passes" 0 $?
contains "nest wiring: the glob and the json format reach eslint" "--format json {src,test}/**/*.{ts,tsx}" "$(cat "$KE/argv.log")"
tw "$KE" lint 1 "$T/k-es.json" eslint .; check "next and vite wiring: eslint ., a recorded finding passes" 0 $?
printf '[{"filePath":"%s/src/a.ts","messages":[{"ruleId":"no-explicit-any","severity":2,"message":"Unexpected any.","line":3,"column":1},{"ruleId":"semi","severity":1,"message":"Missing semicolon.","line":4,"column":1}]}]\n' "$KE" >"$T/k-es2.json"
tw "$KE" lint 1 "$T/k-es2.json" bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored -- src/a.ts; check "ts lefthook wiring: eslint --fix {staged_files}, a new finding fails" 1 $?
contains "ts lefthook wiring: --fix and the other flags reach eslint" "--format json --fix --max-warnings=0 --no-warn-ignored src/a.ts" "$(cat "$KE/argv.log")"
printf 'not json\n' >"$T/k-nj.txt"
tw "$KE" lint 1 "$T/k-nj.txt" eslint .; check "eslint output that is not json, gate recorded: exit 2" 2 $?
STUBERR='eslint: boom' tw "$KE" lint 2 "$T/k-empty.txt" eslint .; check "crash case: eslint crash with zero findings fails" 2 $?
printf '[]\n' >"$T/k-es-clean.json"
tw "$KE" lint 0 "$T/k-es-clean.json" eslint .; check "eslint clean run passes" 0 $?
tw "$KE" lint 0 "$T/k-empty.txt" eslint .; check "eslint at exit 0 with no json at all cannot be read: exit 2" 2 $?
KT=$(mkgp ktsc)
rec "$KT" types tsc tsc 'src/a.ts(3,5): error TS2322: Type x is not assignable.'
printf 'src/a.ts(3,5): error TS2322: Type x is not assignable.\n' >"$T/k-tsc.txt"
tw "$KT" types 2 "$T/k-tsc.txt" tsc --noEmit; check "ts wiring: tsc --noEmit, a recorded finding passes" 0 $?
contains "ts wiring: tsc got --noEmit and the plain format" "--pretty false --noEmit" "$(cat "$KT/argv.log")"
printf 'src/a.ts(3,5): error TS2322: Type x is not assignable.\nsrc/a.ts(8,1): error TS1005: new.\n' >"$T/k-tsc2.txt"
tw "$KT" types 2 "$T/k-tsc2.txt" tsc --noEmit; check "ts wiring: a new tsc finding fails" 1 $?
STUBERR='tsc: boom' tw "$KT" types 1 "$T/k-empty.txt" tsc --noEmit; check "crash case: tsc failure with zero findings fails" 1 $?
# a run cut short (signal, 126, 127, 255) never passes on baselined output; stderr is not judged but reaches the caller; stdout is judged strictly
for badrc in 3 64 126 127 130 137 139 143 255; do
  tw "$KT" types "$badrc" "$T/k-tsc.txt" tsc --noEmit; check "tsc killed or failed to start (exit $badrc) with only baselined findings fails" 1 $?
  tw "$KG" types "$badrc" "$T/k-pyr.txt" python -I -m pyright src/; check "pyright at exit $badrc with only baselined findings fails" 1 $?
  tw "$KR" lint "$badrc" "$T/k-ruff.txt" ruff check src/ test/; check "ruff at exit $badrc with only baselined findings fails" 1 $?
  tw "$KE" lint "$badrc" "$T/k-es.json" eslint .; check "eslint at exit $badrc with valid json fails" 1 $?
done
tw "$KT" types 137 "$T/k-tsc.txt" tsc --noEmit
contains "the message names the exit code" "exited 137" "$OUT"
tw "$KT" types 1 "$T/k-tsc.txt" tsc --noEmit; check "control: tsc at exit 1 with only baselined findings passes" 0 $?
tw "$KT" types 0 "$T/k-empty.txt" tsc --noEmit; check "control: tsc at exit 0 passes" 0 $?
tw "$KR" lint 1 "$T/k-ruff.txt" ruff check src/ test/; check "control: ruff at exit 1 with only baselined findings passes" 0 $?
tw "$KE" lint 1 "$T/k-es.json" eslint .; check "control: eslint at exit 1 with only baselined json passes" 0 $?
tw "$KG" types 1 "$T/k-pyr.txt" python -I -m pyright src/; check "control: pyright at exit 1 with only baselined findings passes" 0 $?
# stderr is not judged at a finding exit code, and it reaches the caller unchanged
STUBERR='warning: benign stderr note' tw "$KT" types 1 "$T/k-tsc.txt" tsc --noEmit; check "stderr: tsc at exit 1 with benign stderr and baselined stdout passes" 0 $?
contains "stderr: tsc stderr reaches the caller" "warning: benign stderr note" "$OUT"
STUBERR='warning: benign stderr note' tw "$KT" types 2 "$T/k-tsc.txt" tsc --noEmit; check "stderr: tsc at exit 2 with benign stderr and baselined stdout passes" 0 $?
STUBERR='warning: benign stderr note' tw "$KE" lint 1 "$T/k-es.json" eslint .; check "stderr: eslint with benign stderr and baselined json passes" 0 $?
contains "stderr: eslint stderr reaches the caller" "warning: benign stderr note" "$OUT"
STUBERR='warning: benign stderr note' tw "$KR" lint 1 "$T/k-ruff.txt" ruff check src/ test/; check "stderr: ruff with benign stderr and baselined stdout passes" 0 $?
contains "stderr: ruff stderr reaches the caller" "warning: benign stderr note" "$OUT"
STUBERR='warning: benign stderr note' tw "$KG" types 1 "$T/k-pyr.txt" python -I -m pyright src/; check "stderr: pyright with benign stderr and baselined stdout passes" 0 $?
contains "stderr: pyright stderr reaches the caller" "warning: benign stderr note" "$OUT"
# stdout is strict: a diagnostic line that is not a finding fails, including a tsc config error with no file position
printf '%s\nerror TS5083: Cannot read file tsconfig.json.\n' "$(cat "$T/k-tsc.txt")" >"$T/k-tsc-cfg.txt"
tw "$KT" types 1 "$T/k-tsc-cfg.txt" tsc --noEmit; check "stdout: tsc config error line at exit 1 fails" 1 $?
tw "$KT" types 2 "$T/k-tsc-cfg.txt" tsc --noEmit; check "stdout: tsc config error line at exit 2 fails" 1 $?
printf '%s\nerror: cannot read the configuration\n' "$(cat "$T/k-pyr.txt")" >"$T/k-pyr-bad.txt"
tw "$KG" types 1 "$T/k-pyr-bad.txt" python -I -m pyright src/; check "stdout: pyright diagnostic line fails" 1 $?
printf '%s\nerror: failed to parse ruff.toml\n' "$(cat "$T/k-ruff.txt")" >"$T/k-ruff-bad.txt"
tw "$KR" lint 1 "$T/k-ruff-bad.txt" ruff check src/ test/; check "stdout: ruff diagnostic line fails" 1 $?
printf '%s\nerror: config problem\n' "$(cat "$T/k-es.json")" >"$T/k-es-bad.txt"
tw "$KE" lint 1 "$T/k-es-bad.txt" eslint .; check "stdout: eslint output with a diagnostic line cannot be read: exit 2" 2 $?
# run record and apply judge the same output the same way, stderr noise included
KRR=$(newproj runapply)
mkdir -p "$KRR/node_modules" "$KRR/scripts"
printf '{}\n' >"$KRR/package.json"; printf '{}\n' >"$KRR/tsconfig.json"
cp "$G" "$KRR/scripts/gate-baseline.sh"; cp "$WRAP" "$KRR/scripts/gate-baselined.sh"; cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$KRR/scripts/"; cp "$(dirname "$G")/lib.sh" "$KRR/scripts/lib.sh"
cat >"$T/stubbin/pnpm" <<'STUB'
#!/usr/bin/env bash
case "$2" in
  tsc) echo "warning: benign stderr note" >&2; cat "$STUB_TSC"; [ -s "$STUB_TSC" ] && exit 2; exit 0 ;;
esac
exit 3
STUB
out=$(STUB_TSC="$T/k-tsc.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$KRR" run record types 2>&1); check "run record with stderr noise at exit 2 records" 0 $?
mkdir -p "$KRR/bin"; cp "$KT/bin/tsc" "$KRR/bin/tsc"
OUT=$(cd "$KRR" && PATH="$KRR/bin:$PATH" STUBLOG="$KRR/argv.log" STUBOUT="$T/k-tsc.txt" STUBRC=2 STUBERR='warning: benign stderr note' bash scripts/gate-baselined.sh types -- tsc --noEmit 2>&1); check "apply on the output that run record recorded passes" 0 $?
out=$(STUB_TSC="$T/k-tsc.txt" PATH="$T/stubbin:/usr/bin:/bin" bash "$G" -C "$KRR" run check types 2>&1); check "run check on the same output passes" 0 $?
rec "$KT" types tsc eslint 'x:1:1: y' 2>/dev/null
tw "$KT" types 2 "$T/k-tsc.txt" pnpm exec eslint .; check "a command for another gate's tool is exit 2 when recorded (cannot tell the adapter)" 2 $?
# the wired strings in the templates are the ones tested above
TPL="$ROOT/skills/scaffold"
for wired in \
  "$TPL/nextjs/template/package.json|gate-baselined.sh lint -- eslint ." \
  "$TPL/nextjs/template/package.json|gate-baselined.sh types -- tsc --noEmit" \
  "$TPL/vite-react/template/package.json|gate-baselined.sh lint -- eslint ." \
  "$TPL/nestjs/template/package.json|gate-baselined.sh lint -- eslint" \
  "$TPL/shared/template-py/lefthook.yml|gate-baselined.sh lint -- bash scripts/seeded-files.sh run ruff check --fix -- {staged_files}" \
  "$TPL/shared/template-py/lefthook.yml|gate-baselined.sh types -- python -I -m pyright src/" \
  "$TPL/shared/template-ts/lefthook.yml|gate-baselined.sh lint -- bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored -- {staged_files}" \
  "$TPL/shared/template-ci/github-py/.github/workflows/ci.yml|gate-baselined.sh lint -- ruff check src/ \"\${t[@]}\"" ; do
  if grep -qF -- "${wired#*|}" "${wired%%|*}"; then echo "ok   wired command present: ${wired#*|}"; else echo "FAIL wired command missing: ${wired#*|} in ${wired%%|*}"; fail=1; fi
done
# route: first adoption. record picks whole-project scope, so a baseline recorded for the project passes the wired command that covers less
KA=$(mkgp kadopt)
printf 'src/a.py:1:1: F401 os imported\nlegacy/z.py:4:1: E501 long\n' >"$T/k-ruffall.txt"
printf '%s\n' 'src/a.py:1:1: F401 os imported' 'legacy/z.py:4:1: E501 long' | gb "$KA" record lint colon --tool ruff --rc 1 >/dev/null
tw "$KA" lint 1 "$T/k-ruffall.txt" ruff check src/ test/; check "first adoption: a baseline recorded for the whole project passes the narrower wired command" 0 $?
# the wired gate still fails closed on a new finding after adoption
printf 'src/a.py:1:1: F401 os imported\nsrc/n.py:2:1: E999 new\n' >"$T/k-ruffall2.txt"
tw "$KA" lint 1 "$T/k-ruffall2.txt" ruff check src/ test/; check "first adoption: a new finding after adoption fails" 1 $?

# one verdict for run, dry and apply; a new finding fails at any exit code
KV=$(mkgp kverdict)
rec "$KV" lint colon ruff 'src/a.py:1:1: F401 os imported'
printf 'src/a.py:1:1: F401 os imported\n' >"$T/v-old.txt"
printf 'src/a.py:1:1: F401 os imported\nsrc/n.py:2:1: E999 new\n' >"$T/v-new.txt"
tw "$KV" lint 1 "$T/v-old.txt" ruff check src/; check "verdict control: apply, rc 1, only baselined findings passes" 0 $?
tw "$KV" lint 1 "$T/v-new.txt" ruff check src/; check "verdict control: apply, rc 1, a new finding fails" 1 $?
tw "$KV" lint 0 "$T/v-new.txt" ruff check src/; check "verdict: apply, rc 0, a new stdout finding fails" 1 $?
contains "verdict: the rc 0 new finding is named" "NEW lint: src/n.py" "$OUT"
tw "$KV" lint 0 "$T/v-old.txt" ruff check src/; check "verdict: apply, rc 0, only baselined findings passes" 0 $?
tw "$KV" lint 0 "$T/k-empty.txt" ruff check src/; check "verdict: apply, rc 0, no output passes" 0 $?
# run gives the same verdict as apply for the same two inputs, and dry reads the same output the same way
RV=$(newproj verdictrun)
mkdir -p "$RV/.claude"
printf 'src/a.py:1:1: F401 os imported\n' >"$T/ruff-v.txt"
runv() { local o=$1 rcv=$2; shift 2; STUB_RUFF="$o" STUB_RUFF_RC="$rcv" PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RV" run "$@" 2>&1; }
out=$(runv "$T/v-old.txt" 1 record); check "verdict run fixture: recorded" 0 $?
out=$(runv "$T/v-old.txt" 0 check); check "verdict: run check, rc 0, only baselined findings passes" 0 $?
out=$(runv "$T/v-new.txt" 0 check); check "verdict: run check, rc 0, a new stdout finding fails" 1 $?
out=$(runv "$T/v-old.txt" 0 dry); check "verdict: run dry, rc 0, baselined output reads" 0 $?
contains "verdict: run dry, rc 0, says it would record" "would record" "$out"
out=$(runv "$T/v-old.txt" 3 dry); contains "verdict: run dry, odd rc, would not record" "would NOT be recorded" "$out"
# a script adapter: a harmless stderr line next to baselined findings passes at a finding exit code
WS=$(mkwp scriptnoise)
bash "$WS/scripts/gate-baseline.sh" -C "$WS" run record >/dev/null 2>&1
sw() { printf '#!/usr/bin/env bash\n%s\nexit %s\n' "$1" "$2" >"$WS/scripts/check-workflows.sh"; out=$(cd "$WS" && bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh 2>&1); }
F1='echo ".github/workflows/ci.yml:3: Pin the action to a SHA" >&2'
F2='echo ".github/workflows/ci.yml:9: Add a permissions block" >&2'
NOISE='echo "warning: this option is deprecated" >&2'
sw "$F1; $F2" 1; check "script: control, baselined findings at rc 1 pass" 0 $?
sw "$F1; $NOISE; $F2" 1; check "script: baselined findings plus a harmless stderr line at rc 1 pass" 0 $?
sw "$F1; $NOISE; $F2; echo '.github/workflows/ci.yml:12: Do not echo secrets' >&2" 1; check "script: control, a new finding next to a harmless line fails" 1 $?
sw ":" 1; check "script: empty output at rc 1 fails" 1 $?
sw "$NOISE" 1; check "script: only a harmless line and no finding or summary at rc 1 fails" 1 $?
sw "$F1; $NOISE; $F2" 2; check "script: baselined findings at an odd rc fail" 1 $?
sw "$F1; $F2" 0; check "script: apply, rc 0, only baselined findings passes" 0 $?
sw "$F1; $F2; echo '.github/workflows/ci.yml:12: Do not echo secrets' >&2" 0; check "script: apply, rc 0, a new finding fails" 1 $?
# stderr: a new finding printed on stderr fails even when stdout holds only baselined findings
STUBERR='src/n.py:2:1: E999 new' tw "$KV" lint 1 "$T/v-old.txt" ruff check src/; check "stderr: a new finding on stderr with baselined stdout fails" 1 $?
contains "stderr: it fails as a new finding, not as empty output" "NEW lint: src/n.py" "$OUT"
STUBERR='warning: benign stderr note' tw "$KV" lint 1 "$T/v-old.txt" ruff check src/; check "stderr: control, a benign stderr line with baselined stdout passes" 0 $?
KV2=$(mkgp kverdict2)
rec "$KV2" types tsc tsc 'src/a.ts(3,5): error TS2322: Type x is not assignable.'
printf 'src/a.ts(3,5): error TS2322: Type x is not assignable.\n' >"$T/v-tsc.txt"
tw "$KV2" types 2 "$T/v-tsc.txt" tsc --noEmit; check "verdict control: tsc at rc 2 with baselined stdout passes" 0 $?
STUBERR='error TS5083: Cannot read file tsconfig.json.' tw "$KV2" types 2 "$T/v-tsc.txt" tsc --noEmit; check "stderr: an error TSnnnn line on stderr with baselined stdout fails" 1 $?
STUBERR='src/a.ts(8,1): error TS1005: new.' tw "$KV2" types 2 "$T/v-tsc.txt" tsc --noEmit; check "stderr: a new tsc finding on stderr with baselined stdout fails" 1 $?
printf '%s\nerror TS5083: Cannot read file tsconfig.json.\n' "$(cat "$T/v-tsc.txt")" >"$T/v-tsc-cfg.txt"
tw "$KV2" types 2 "$T/v-tsc-cfg.txt" tsc --noEmit; check "verdict: a tsc config error on stdout fails" 1 $?
tw "$KV2" types 3 "$T/v-tsc.txt" tsc --noEmit; check "verdict: an odd rc fails" 1 $?

# the wrapper is a closed command list; refused commands exit 2 and run nothing, with or without a baseline
KN=$(mkgp knobaseline)
KC=$(mkgp kclosed)
rec "$KC" lint colon ruff 'src/a.py:1:1: F401 os imported'
printf 'src/a.py:1:1: F401 os imported\n' >"$T/c-old.txt"
# refused <label> <gate> <command...>: exit 2 and the tool never ran, in a project with a baseline and in one without.
refused() {
  local lbl=$1 g=$2
  shift 2
  tw "$KC" "$g" 0 "$T/c-old.txt" "$@"; check "closed list: $lbl: recorded, exit 2" 2 $?
  check "closed list: $lbl: recorded, nothing ran" "" "$(cat "$KC/argv.log")"
  contains "closed list: $lbl: the header list is named" "closed command list" "$OUT"
  tw "$KN" "$g" 0 "$T/c-old.txt" "$@"; check "closed list: $lbl: no baseline, exit 2" 2 $?
  check "closed list: $lbl: no baseline, nothing ran" "" "$(cat "$KN/argv.log")"
}
refused "P1 ruff --exit-zero" lint ruff check --exit-zero src/
refused "P1 ruff --exit-zero with a format flag" lint ruff check --exit-zero --output-format json src/
refused "P1 ruff -q" lint ruff check -q src/
refused "P1 ruff --quiet" lint ruff check --quiet src/
refused "P1 eslint --exit-on-fatal-error" lint eslint --exit-on-fatal-error .
refused "P1 eslint --format" lint eslint --format json .
refused "P1 eslint -o output file" lint eslint -o out.json .
refused "P2 sh -c chained true" lint sh -c 'eslint . ; true'
refused "P2 bash -c" lint bash -c 'ruff check src/'
refused "P2 env prefix" lint env X=1 ruff check src/
refused "P2 semicolon argument" lint eslint . ';' true
refused "P2 pipe argument" lint eslint . '|' cat
refused "P2 double and argument" lint eslint . '&&' true
refused "P3 eslint --quiet" lint eslint --quiet .
refused "P3 eslint --max-warnings 5" lint eslint --max-warnings=5 .
refused "P3 eslint --max-warnings 0 as two words" lint eslint --max-warnings 0 .
refused "unknown binary" lint foo src/
refused "unknown tool on types" types sh -c 'exit 0'
refused "a lint tool on the types gate" types eslint .
refused "a types tool on the lint gate" lint tsc --noEmit
refused "eslint --rule" lint eslint --rule 'no-console: off' .
refused "eslint --no-eslintrc" lint eslint --no-eslintrc .
refused "eslint --config" lint eslint --config other.js .
refused "eslint a double dash outside seeded-files" lint eslint -- .
refused "ruff --select" lint ruff check --select E src/
refused "ruff --config" lint ruff check --config x.toml src/
refused "ruff without check" lint ruff src/
refused "ruff format" lint ruff format src/
refused "tsc --skipLibCheck" types tsc --noEmit --skipLibCheck
refused "tsc --pretty" types tsc --noEmit --pretty
refused "tsc a path" types tsc --noEmit src/a.ts
refused "pyright --outputjson" types pyright --outputjson src/
refused "pyright via python -c" types python -c 'print(1)'
refused "pyright python -m other module" types python -m pytest
refused "a path with a flag look" lint eslint -
refused "a path holding a backtick" lint eslint 'a`b.ts'
refused "a path holding a dollar sign" lint eslint "a\$b.ts"
refused "seeded-files without paths separator" lint bash scripts/seeded-files.sh run ruff check --fix src/a.py
refused "seeded-files, a flag after the separator" lint bash scripts/seeded-files.sh run ruff check --fix -- --exit-zero
refused "seeded-files running an unknown tool" lint bash scripts/seeded-files.sh run sh -c true --
refused "seeded-files on the types gate" types bash scripts/seeded-files.sh run tsc --noEmit --
# a bare word is also refused by the takes-no-path rule; only a seeded-files run with no tool word reaches the unknown-tool rule alone
refused "bare word, no tool" lint foo
refused "bare word, no tool, on types" types foo
refused "seeded-files run with no tool word (only the unknown-tool rule refuses it)" lint bash scripts/seeded-files.sh run --
refused "workflows with an argument" workflows bash scripts/check-workflows.sh --quiet
refused "workflows with another script" workflows bash scripts/other.sh
refused "workflows with sh" workflows sh scripts/check-workflows.sh
refused "dockerfile with an argument" dockerfile bash scripts/check-dockerfile.sh extra
refused "dockerfile with the workflows script" dockerfile bash scripts/check-workflows.sh
# controls: the same project accepts the plain listed forms
tw "$KC" lint 1 "$T/c-old.txt" ruff check src/; check "closed list control: ruff check src/ passes" 0 $?
tw "$KC" lint 1 "$T/c-old.txt" ruff check --fix src/; check "closed list control: ruff check --fix passes" 0 $?
tw "$KC" lint 1 "$T/c-old.txt" uv run ruff check src/; check "closed list control: uv run ruff passes" 0 $?
tw "$KC" lint 1 "$T/c-old.txt" ruff check --fix src/ other/; check "closed list control: ruff with two paths passes" 0 $?
# eslint, tsc, pyright: a listed form passes, the wrapper pins the format, and a new finding still fails
KEL=$(mkgp keslintclosed)
printf '[{"filePath":"%s/src/a.ts","messages":[{"ruleId":"no-explicit-any","severity":2,"message":"Unexpected any.","line":3,"column":1}]}]\n' "$KEL" >"$T/e-old.json"
printf '[{"filePath":"%s/src/a.ts","messages":[{"ruleId":"no-explicit-any","severity":2,"message":"Unexpected any.","line":3,"column":1},{"ruleId":"semi","severity":1,"message":"Missing semicolon.","line":4,"column":1}]}]\n' "$KEL" >"$T/e-new.json"
rec "$KEL" lint colon eslint 'src/a.ts:3:1: Unexpected any. [Error/no-explicit-any]'
tw "$KEL" lint 1 "$T/e-old.json" eslint --fix --max-warnings=0 --no-warn-ignored src/; check "eslint listed flags and a path: baselined finding passes" 0 $?
contains "eslint listed flags: the wrapper pinned the json format" "--format json" "$(cat "$KEL/argv.log")"
tw "$KEL" lint 1 "$T/e-new.json" eslint --fix --max-warnings=0 --no-warn-ignored src/; check "eslint listed flags and a path: a new finding fails" 1 $?
tw "$KEL" lint 1 "$T/e-old.json" pnpm exec eslint src/; check "eslint via pnpm exec passes" 0 $?
tw "$KEL" lint 1 "$T/e-old.json" npx eslint src/; check "eslint via npx passes" 0 $?
tw "$KEL" lint 1 "$T/e-old.json" bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored -- "$KEL/src/a.ts"; check "eslint through seeded-files: baselined finding passes" 0 $?
tw "$KEL" lint 1 "$T/e-new.json" bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored -- "$KEL/src/a.ts"; check "eslint through seeded-files: a new finding fails" 1 $?
# Zero paths after the double dash is refused, never a silent pass; a path list that is all seeded and hash-verified is the one documented pass.
KZ=$(mkgp kzeropaths)
KZN=$(mkgp kzeronobase)
rec "$KZ" lint colon eslint 'src/a.ts:3:1: Unexpected any. [Error/no-explicit-any]'
ZRUN=(bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored --)
tw "$KZ" lint 0 "$T/e-old.json" "${ZRUN[@]}"; check "seeded-files zero paths, baseline: refused with 2" 2 $?
check "seeded-files zero paths, baseline: the tool never ran" "" "$(cat "$KZ/argv.log")"
contains "seeded-files zero paths: the refusal says why" "at least one path" "$OUT"
tw "$KZN" lint 0 "$T/e-old.json" "${ZRUN[@]}"; check "seeded-files zero paths, no baseline: refused with 2" 2 $?
check "seeded-files zero paths, no baseline: the tool never ran" "" "$(cat "$KZN/argv.log")"
tw "$KZN" lint 0 "$T/e-old.json" "${ZRUN[@]}" src/a.ts; check "seeded-files control: one plain path runs the tool and passes" 0 $?
contains "seeded-files control: the tool saw the path" "src/a.ts" "$(cat "$KZN/argv.log")"
# A seeded path counts only while its bytes match the manifest hash; a changed one is linted, an intact one is the documented pass.
ZH=$(cd "$KZN" && shasum -a 256 scripts/seeded-files.sh | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/seeded-files.sh": { "origin_hash": "%s", "path": "scripts/seeded-files.sh" }\n  }\n}\n' "$ZH" >"$KZN/.claude/harness.json"
printf 'scripts/seeded-files.sh\n' >"$KZN/.claude/seeded-paths.txt"
tw "$KZN" lint 0 "$T/e-old.json" "${ZRUN[@]}" scripts/seeded-files.sh; check "seeded-files control: only intact seeded paths, documented pass" 0 $?
check "seeded-files control: only intact seeded paths, the tool did not run" "" "$(cat "$KZN/argv.log")"
printf '# edited\n' >>"$KZN/scripts/seeded-files.sh"
tw "$KZN" lint 0 "$T/e-old.json" "${ZRUN[@]}" scripts/seeded-files.sh; check "seeded-files: an edited seeded path is not exempt, the tool runs" 0 $?
contains "seeded-files: an edited seeded path reached the tool" "scripts/seeded-files.sh" "$(cat "$KZN/argv.log")"
# with a baseline, a run whose paths are all intact seeded files is a clean pass with a clear line, never exit 2.
KS=$(mkgp kseededonly)
rec "$KS" lint colon eslint 'src/a.ts:3:1: Unexpected any. [Error/no-explicit-any]'
SH2=$(cd "$KS" && shasum -a 256 scripts/seeded-files.sh | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/seeded-files.sh": { "origin_hash": "%s", "path": "scripts/seeded-files.sh" }\n  }\n}\n' "$SH2" >"$KS/.claude/harness.json"
printf 'scripts/seeded-files.sh\n' >"$KS/.claude/seeded-paths.txt"
tw "$KS" lint 0 /nonexistent "${ZRUN[@]}" scripts/seeded-files.sh; check "seeded-only staged set with a baseline: clean pass" 0 $?
contains "seeded-only staged set with a baseline: a clear line" "every path is a hash-verified seeded file" "$OUT"
check "seeded-only staged set with a baseline: the tool did not run" "" "$(cat "$KS/argv.log")"
tw "$KS" lint 2 "$T/e-garbage.txt" "${ZRUN[@]}" src/a.ts; check "an eslint crash on a project path still exits 2" 2 $?
printf 'not json\n' >"$T/e-garbage.txt"
tw "$KS" lint 2 "$T/e-garbage.txt" "${ZRUN[@]}" src/a.ts; check "unreadable eslint output on a project path still exits 2" 2 $?
tw "$KS" lint 1 "$T/e-new.json" "${ZRUN[@]}" scripts/seeded-files.sh src/a.ts; check "seeded plus a project path: the project path is gated, a new finding fails" 1 $?
contains "seeded plus a project path: the tool saw only the project path" "src/a.ts" "$(cat "$KS/argv.log")"
printf '# edited\n' >>"$KS/scripts/seeded-files.sh"
tw "$KS" lint 1 "$T/e-old.json" "${ZRUN[@]}" scripts/seeded-files.sh
contains "an edited seeded path is not exempt: the tool runs on it" "scripts/seeded-files.sh" "$(cat "$KS/argv.log")"
KT=$(mkgp ktsc)
rec "$KT" types tsc tsc 'src/a.ts(3,5): error TS2322: Type x is not assignable.'
tw "$KT" types 2 "$T/v-tsc.txt" tsc --noEmit --incremental; check "tsc listed flags: baselined finding passes" 0 $?
contains "tsc listed flags: the wrapper pinned the pretty flag" "--pretty false" "$(cat "$KT/argv.log")"
tw "$KT" types 2 "$T/v-tsc.txt" pnpm exec tsc --noEmit --incremental; check "tsc via pnpm exec passes" 0 $?
tw "$KT" types 2 "$T/v-tsc.txt" npx tsc --noEmit; check "tsc via npx passes" 0 $?
printf 'src/a.ts(3,5): error TS2322: Type x is not assignable.\nsrc/a.ts(9,5): error TS1005: new.\n' >"$T/v-tsc-new.txt"
tw "$KT" types 2 "$T/v-tsc-new.txt" tsc --noEmit --incremental; check "tsc listed flags: a new finding fails" 1 $?
KP=$(mkgp kpyright)
rec "$KP" types pyright pyright "a.py:3:5 - error: old (rule)"
printf '%s/a.py:3:5 - error: old (rule)\n' "$KP" >"$T/p-old.txt"
printf '%s/a.py:3:5 - error: old (rule)\n%s/a.py:9:5 - error: new (rule)\n' "$KP" "$KP" >"$T/p-new.txt"
tw "$KP" types 1 "$T/p-old.txt" python -I -m pyright src/; check "pyright via python -I -m: baselined finding passes" 0 $?
tw "$KP" types 1 "$T/p-new.txt" python -I -m pyright src/; check "pyright via python -I -m: a new finding fails" 1 $?
tw "$KP" types 1 "$T/p-old.txt" python -m pyright; check "pyright via python -m passes" 0 $?
tw "$KP" types 1 "$T/p-old.txt" uv run pyright src/; check "pyright via uv run passes" 0 $?
# the whole wired command inventory, verbatim, is accepted in a project without a baseline
KI=$(mkgp kinventory)
mkdir -p "$KI/src"; : >"$KI/src/a.ts"; : >"$KI/src/a.py"
printf '#!/usr/bin/env bash\necho ok\n' >"$KI/scripts/check-workflows.sh"; printf '#!/usr/bin/env bash\necho ok\n' >"$KI/scripts/check-dockerfile.sh"
inv() {
  local g=$1
  shift
  tw "$KI" "$g" 0 "$T/k-empty.txt" "$@"; check "inventory: $g $*" 0 $?
}
inv lint eslint '{src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js}'
inv lint eslint .
inv types tsc --noEmit
inv lint ruff check src/ test/
inv types python -I -m pyright src/
inv lint bash scripts/seeded-files.sh run ruff check --fix -- src/a.py
inv lint bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored -- src/a.ts
inv types pnpm exec tsc --noEmit --incremental
inv workflows bash scripts/check-workflows.sh
inv dockerfile bash scripts/check-dockerfile.sh
# known tool, rc 0: output of only unreadable lines fails, output with a finding next to noise still reads
KU=$(mkgp kunreadable)
rec "$KU" lint colon ruff 'src/a.py:1:1: F401 os imported'
printf 'this is not a finding\nneither is this\n' >"$T/u-junk.txt"
printf 'src/a.py:1:1: F401 os imported\nnote: some noise\n' >"$T/u-noise.txt"
tw "$KU" lint 0 "$T/u-junk.txt" ruff check src/; check "rc 0, ruff, only unreadable lines: fails" 1 $?
tw "$KU" lint 0 "$T/u-noise.txt" ruff check src/; check "rc 0, ruff, a baselined finding next to noise: passes" 0 $?
KU2=$(mkgp kunreadable2)
rec "$KU2" types tsc tsc 'src/a.ts(3,5): error TS2322: Type x is not assignable.'
tw "$KU2" types 0 "$T/u-junk.txt" tsc --noEmit; check "rc 0, tsc, only unreadable lines: fails" 1 $?
KU3=$(mkgp kunreadable3)
rec "$KU3" types pyright pyright 'a.py:3:5 - error: old (rule)'
tw "$KU3" types 0 "$T/u-junk.txt" pyright src/; check "rc 0, pyright, only unreadable lines: fails" 1 $?
# the reader never judges a tool it does not know, recorded gate or not
printf '' >"$T/u-empty.txt"
bash "$KU/scripts/gate-baseline.sh" -C "$KU" apply lint --tool nothing --rc 0 --out "$T/u-empty.txt" --err "$T/u-empty.txt" >/dev/null 2>&1; check "apply: an unknown tool at rc 0 on a recorded gate is exit 2" 2 $?
bash "$KU/scripts/gate-baseline.sh" -C "$KU" apply types --tool nothing --rc 0 --out "$T/u-empty.txt" --err "$T/u-empty.txt" >/dev/null 2>&1; check "apply: an unknown tool at rc 0 on an unrecorded gate is exit 2" 2 $?

# the wrapper runs the seeded filter from the repo root, so a call from a subdirectory or with absolute paths still sees the seeded file.
KW=$(mkgp ksubdir)
rec "$KW" lint colon eslint 'src/a.ts:3:1: Unexpected any. [Error/no-explicit-any]'
SH3=$(cd "$KW" && shasum -a 256 scripts/seeded-files.sh | cut -d' ' -f1)
printf '{\n  "files": {\n    "scripts/seeded-files.sh": { "origin_hash": "%s", "path": "scripts/seeded-files.sh" }\n  }\n}\n' "$SH3" >"$KW/.claude/harness.json"
printf 'scripts/seeded-files.sh\n' >"$KW/.claude/seeded-paths.txt"
mkdir -p "$KW/src/deep"
: >"$KW/argv.log"
OUT=$(cd "$KW/src/deep" && PATH="$KW/bin:$PATH" STUBLOG="$KW/argv.log" STUBOUT=/nonexistent STUBRC=0 bash ../../scripts/gate-baselined.sh lint -- "${ZRUN[@]}" ../../scripts/seeded-files.sh 2>&1); check "subdir call with a relative seeded path: clean pass" 0 $?
contains "subdir call: the seeded-only line is printed" "every path is a hash-verified seeded file" "$OUT"
check "subdir call: the tool did not run" "" "$(cat "$KW/argv.log")"
OUT=$(cd "$KW/src" && PATH="$KW/bin:$PATH" STUBLOG="$KW/argv.log" STUBOUT=/nonexistent STUBRC=0 bash "$KW/scripts/gate-baselined.sh" lint -- "${ZRUN[@]}" "$KW/scripts/seeded-files.sh" 2>&1); check "absolute seeded path from a subdir: clean pass" 0 $?
printf '[{"filePath":"%s/src/a.ts","messages":[{"ruleId":"no-explicit-any","severity":2,"message":"Unexpected any.","line":3,"column":1},{"ruleId":"semi","severity":1,"message":"Missing semicolon.","line":4,"column":1}]}]\n' "$KW" >"$T/e-kw.json"
: >"$KW/argv.log"
OUT=$(cd "$KW" && PATH="$KW/bin:$PATH" STUBLOG="$KW/argv.log" STUBOUT="$T/e-kw.json" STUBRC=1 bash scripts/gate-baselined.sh lint -- "${ZRUN[@]}" "$KW/scripts/seeded-files.sh" "$KW/src/a.ts" 2>&1); check "absolute seeded and project paths: the project path is gated" 1 $?

# a project file named like a finding cannot hide behind a seeded path, and the types gate drops seeded findings too.
mkseed() { # mkseed <dir>: a project with scripts/py-env.py recorded as a seeded file
  mkdir -p "$1/.claude" "$1/scripts"
  cp "$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh" "$1/scripts/seeded-files.sh"
  printf 'x = 1\n' >"$1/scripts/py-env.py"
  printf '{\n  "files": {\n    "scripts/py-env.py": { "origin_hash": "%s", "path": "scripts/py-env.py" }\n  }\n}\n' "$(shasum -a 256 "$1/scripts/py-env.py" | cut -d' ' -f1)" >"$1/.claude/harness.json"
  printf 'scripts/py-env.py\n' >"$1/.claude/seeded-paths.txt"
}
RC2=$(newproj ruffspoof); mkseed "$RC2"
printf 'app/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-spoof.txt"
runsp() { STUB_RUFF="$T/ruff-spoof.txt" STUB_RUFF_RC=1 PATH="$T/ruffbin:/usr/bin:/bin" bash "$G" -C "$RC2" run "$@" 2>&1; }
out=$(runsp record); check "ruff spoof: record exits 0" 0 $?
printf 'scripts/py-env.py:3:1: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-spoof.txt"
out=$(runsp check); check "ruff spoof: control, a seeded finding passes" 0 $?
printf 'scripts/py-env.py:3:1: z.py:5:2: E501 Line too long\napp/m.py:1:8: F401 [*] os imported but unused\n' >"$T/ruff-spoof.txt"
out=$(runsp check); check "ruff spoof: a line with a second position after a seeded path is kept and fails" 1 $?

GT=$(newproj typestsc); mkseed "$GT"; mkdir -p "$GT/node_modules" "$GT/src" "$T/gtbin"
printf '{}\n' >"$GT/package.json"; printf '{}\n' >"$GT/tsconfig.json"
cat >"$T/gtbin/pnpm" <<'STUB'
#!/usr/bin/env bash
case "$2" in tsc) cat "$STUB_TSC"; [ -s "$STUB_TSC" ] && exit 2; exit 0 ;; esac
exit 3
STUB
chmod +x "$T/gtbin/pnpm"
printf 'src/a.ts(1,1): error TS1005: expected.\n' >"$T/gt-tsc.txt"
runtt() { STUB_TSC="$T/gt-tsc.txt" PATH="$T/gtbin:/usr/bin:/bin" bash "$G" -C "$GT" run "$@" types 2>&1; }
out=$(runtt record); check "types tsc: record exits 0" 0 $?
check "types tsc: the project finding is the only entry" 1 "$(nent "$GT/$BL")"
out=$(runtt check); check "types tsc: control passes" 0 $?
printf 'scripts/py-env.py(3,5): error TS2322: Type is wrong.\nsrc/a.ts(1,1): error TS1005: expected.\n' >"$T/gt-tsc.txt"
out=$(runtt check); check "types tsc: a finding in a seeded file does not fail" 0 $?
printf 'scripts/py-env.py(3,5): error TS2322: Type is wrong.\n' >"$T/gt-tsc.txt"
out=$(runtt check); check "types tsc: only a seeded finding left, the recorded one is gone, passes" 0 $?
printf 'scripts/py-env.py(3,5): error TS2322: x.ts(1,1): error TS9999: spoof\nsrc/a.ts(1,1): error TS1005: expected.\n' >"$T/gt-tsc.txt"
out=$(runtt check); check "types tsc: a second position after a seeded path is kept and fails" 1 $?
printf 'src/b.ts(1,1): error TS1005: expected.\nsrc/a.ts(1,1): error TS1005: expected.\n' >"$T/gt-tsc.txt"
out=$(runtt check); check "types tsc: a new project finding fails" 1 $?

GP=$(newproj typespyr); mkseed "$GP"; mkdir -p "$GP/src" "$T/gpbin"
printf '{}\n' >"$GP/pyrightconfig.json"
cat >"$T/gpbin/pyright" <<'STUB'
#!/usr/bin/env bash
cat "$STUB_PYR"; exit "${STUB_PYR_RC:-1}"
STUB
chmod +x "$T/gpbin/pyright"
printf '  %s/src/a.py:1:1 - error: Bad thing (reportGeneral)\n1 error, 0 warnings, 0 informations\n' "$GP" >"$T/gp-pyr.txt"
runpp() { STUB_PYR="$T/gp-pyr.txt" PATH="$T/gpbin:/usr/bin:/bin" bash "$G" -C "$GP" run "$@" types 2>&1; }
out=$(runpp record); check "types pyright: record exits 0" 0 $?
check "types pyright: the project finding is the only entry" 1 "$(nent "$GP/$BL")"
out=$(runpp check); check "types pyright: control passes" 0 $?
printf '  %s/scripts/py-env.py:3:5 - error: Other (reportGeneral)\n  %s/src/a.py:1:1 - error: Bad thing (reportGeneral)\n2 errors, 0 warnings, 0 informations\n' "$GP" "$GP" >"$T/gp-pyr.txt"
out=$(runpp check); check "types pyright: a finding in a seeded file does not fail" 0 $?
printf '  %s/scripts/py-env.py:3:5 - error: a.py:1:1 - error: spoof (reportGeneral)\n  %s/src/a.py:1:1 - error: Bad thing (reportGeneral)\n' "$GP" "$GP" >"$T/gp-pyr.txt"
out=$(runpp check); check "types pyright: a second position after a seeded path is kept and fails" 1 $?

# duplicate-tests and exclude-reasons through the wrapper, with the real seeded scanners and python fixtures.
TPLS="$ROOT/skills/scaffold/shared/template/scripts"
DUPBODY='    x = [1, 2, 3, 4, 5, 6, 7, 8]
    assert sum(x) == 36
    assert len(x) == 8
'
# mkdx <name>: a python project with two duplicate tests, an exclude without a reason and a pragma: no cover without a reason; the seeded scripts, no baseline.
mkdx() {
  local d; d=$(newproj "$1")
  mkdir -p "$d/scripts" "$d/.claude" "$d/tests"
  cp -R "$TPLS"/. "$d/scripts/"
  cp "$ROOT/skills/scaffold/shared/template-py/scripts"/duplicate_tests_py.py "$ROOT/skills/scaffold/shared/template-py/scripts"/check-comments.py "$ROOT/skills/scaffold/shared/template-py/scripts"/assertless_tests_py.py "$d/scripts/"
  printf 'def test_one():\n%s\ndef test_two():\n%s' "$DUPBODY" "$DUPBODY" >"$d/tests/test_a.py"
  printf '[tool.coverage.run]\nomit = ["src/x.py"]\n' >"$d/pyproject.toml"
  printf 'x=1  # pragma: no cover\n' >"$d/m.py"
  gitc -C "$d" init -q 2>/dev/null
  echo "$d"
}
# wx <gate>: the wrapper on the project in XP.
wx() { (cd "$XP" && bash scripts/gate-baselined.sh "$1" -- bash "scripts/check-$1.sh" 2>&1); }
XP=$(mkdx dx)
out=$(wx duplicate-tests); check "duplicate-tests, no baseline: control, the finding fails as before" 1 $?
out=$(wx exclude-reasons); check "exclude-reasons, no baseline: control, the findings fail as before" 1 $?
XC=$(mkdx dxclean)
printf 'def test_one():\n%s' "$DUPBODY" >"$XC/tests/test_a.py"; : >"$XC/pyproject.toml"; printf 'x=1\n' >"$XC/m.py"
out=$(cd "$XC" && bash scripts/gate-baselined.sh duplicate-tests -- bash scripts/check-duplicate-tests.sh 2>&1); check "duplicate-tests, no baseline: a clean project passes" 0 $?
out=$(cd "$XC" && bash scripts/gate-baselined.sh exclude-reasons -- bash scripts/check-exclude-reasons.sh 2>&1); check "exclude-reasons, no baseline: a clean project passes" 0 $?
out=$(gb "$XP" run record); check "adoption records both gates" 0 $?
contains "duplicate-tests is recorded" "duplicate-tests" "$(cat "$XP/$BL")"
contains "exclude-reasons is recorded" "exclude-reasons" "$(cat "$XP/$BL")"
absent "no line number in a recorded duplicate-tests entry" ".py:1:" "$(grep '^duplicate-tests' "$XP/$BL")"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: the legacy finding does not block" 0 $?
out=$(wx exclude-reasons); check "exclude-reasons, adopted: the legacy findings do not block" 0 $?
# legacy code on other lines keeps passing
printf '# moved down\n\n' >"$T/pre"; cat "$T/pre" "$XP/tests/test_a.py" >"$T/moved" && cp "$T/moved" "$XP/tests/test_a.py"
cat "$T/pre" "$XP/m.py" >"$T/moved" && cp "$T/moved" "$XP/m.py"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: legacy code moved down still passes" 0 $?
out=$(wx exclude-reasons); check "exclude-reasons, adopted: legacy code moved down still passes" 0 $?
# a new finding in a new file
printf 'def test_three():\n%s\ndef test_four():\n%s' "$DUPBODY" "$DUPBODY" >"$XP/tests/test_b.py"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: a new finding in a new file is refused" 1 $?
contains "duplicate-tests: the new file is named" "tests/test_b.py" "$out"
rm "$XP/tests/test_b.py"
printf 'y=2  # pragma: no cover\n' >"$XP/n.py"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: a new finding in a new file is refused" 1 $?
contains "exclude-reasons: the new file is named" "n.py" "$out"
rm "$XP/n.py"
# a new finding in a file that already has a baselined one
printf '\ndef test_five():\n%s' "$DUPBODY" >>"$XP/tests/test_a.py"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: one more copy in a file with baselined ones is refused" 1 $?
printf 'def test_one():\n%s\ndef test_two():\n%s' "$DUPBODY" "$DUPBODY" >"$XP/tests/test_a.py"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: control, back to the recorded state passes" 0 $?
printf 'z=3  # pragma: no cover\n' >>"$XP/m.py"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: a second finding in a file with a baselined one is refused" 1 $?
sed -i.bak '$d' "$XP/m.py"; rm -f "$XP/m.py.bak"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: control, back to the recorded state passes" 0 $?
# a rewritten body or a moved marker behind the same message is new: the fingerprint holds a content hash
SWAPBODY='    y = [9, 8, 7, 6, 5, 4, 3, 2]
    assert sum(y) == 44
    assert len(y) == 8
'
printf 'def test_one():\n%s\ndef test_two():\n%s' "$SWAPBODY" "$SWAPBODY" >"$XP/tests/test_a.py"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: a baselined pair rewritten with another body is refused" 1 $?
printf 'def test_one():\n%s\ndef test_two():\n%s' "$DUPBODY" "$DUPBODY" >"$XP/tests/test_a.py"
out=$(wx duplicate-tests); check "duplicate-tests, adopted: control, the recorded pair passes again" 0 $?
printf 'x=1\ny=2  # pragma: no cover\n' >"$XP/m.py"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: a baselined marker moved to another line of code is refused" 1 $?
printf 'x=1  # pragma: no cover\n' >"$XP/m.py"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: control, the recorded line passes again" 0 $?
printf 'x=1\n' >"$XP/m.py"
out=$(gb "$XP" run prune); check "exclude-reasons, adopted: a removed finding is pruned" 0 $?
absent "the pruned exclude-reasons entry for m.py is gone" "m.py" "$(grep '^exclude-reasons' "$XP/$BL")"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: the other recorded finding still passes after the prune" 0 $?
printf 'x=1  # pragma: no cover\n' >"$XP/m.py"
out=$(wx exclude-reasons); check "exclude-reasons, adopted: a pruned finding that returns is refused" 1 $?
printf 'x=1\n' >"$XP/m.py"
# one-line bodies, the "Cases:" message and unreadable sources, through the dup adapter with the scanner output given on stdin
HP=$(newproj hashone); mkdir -p "$HP/src" "$HP/.claude"; gitc -C "$HP" init -q 2>/dev/null
dupchk() { local mode=$1; shift; printf '%s\n' "$@" | gb "$HP" "$mode" duplicate-tests dup --tool script --rc 1; }
printf 'def test_one(): assert sum([1, 2]) == 3\ndef test_two(): assert sum([1, 2]) == 3\n' >"$HP/src/t.py"
PYOUT='FAIL src/t.py:1: 2 test cases have the same body (src/t.py:1, src/t.py:2). Fix: delete all but one.'
out=$(dupchk record "$PYOUT"); check "one-line bodies: the pair is recorded" 0 $?
out=$(dupchk check "$PYOUT"); check "one-line bodies: control, the recorded pair passes" 0 $?
printf 'def test_one(): assert sum([4, 5]) == 9\ndef test_two(): assert sum([4, 5]) == 9\n' >"$HP/src/t.py"
out=$(dupchk check "$PYOUT"); check "one-line bodies: a different pair on the same lines is refused" 1 $?
rm -f "$HP/$BL"
printf 'it("a", () => expect(1).toBe(1));\nit("b", () => expect(1).toBe(1));\n' >"$HP/src/t.test.ts"
TSOUT='FAIL src/t.test.ts:1: 2 test cases have the same body (src/t.test.ts:1, src/t.test.ts:2). Fix: delete all but one.'
out=$(dupchk record "$TSOUT"); check "one-line ts bodies: the pair is recorded" 0 $?
out=$(dupchk check "$TSOUT"); check "one-line ts bodies: control, the recorded pair passes" 0 $?
printf 'it("a", () => expect(2).toBe(2));\nit("b", () => expect(2).toBe(2));\n' >"$HP/src/t.test.ts"
out=$(dupchk check "$TSOUT"); check "one-line ts bodies: a different pair on the same lines is refused" 1 $?
printf 'it("a", () => expect(1).toBe(1));\nit("b", () => expect(1).toBe(1));\n' >"$HP/src/t.test.ts"
# the "differ only in literal values" message lists its cases after "Cases: ", without parentheses
printf 'def test_c1():\n    assert f(1) == 1\n\ndef test_c2():\n    assert f(2) == 2\n' >"$HP/src/c.py"
CSOUT='FAIL src/c.py:1: 2 test cases in one file differ only in literal values. Fix: merge them. Cases: src/c.py:1, src/c.py:4.'
rm -f "$HP/$BL"
out=$(dupchk record "$CSOUT"); check "cases message: recorded" 0 $?
out=$(dupchk check "$CSOUT"); check "cases message: control, the recorded cases pass" 0 $?
printf 'def test_c1():\n    assert f(1) == 1\n\ndef test_c2():\n    assert f(3) == 3\n' >"$HP/src/c.py"
out=$(dupchk check "$CSOUT"); check "cases message: a changed second case is refused" 1 $?
printf 'def test_c1():\n    assert f(1) == 1\n\ndef test_c2():\n    assert f(2) == 2\n' >"$HP/src/c.py"
# a source that cannot be read or a line outside it is an unreadable line: it fails and records nothing
out=$(dupchk check 'FAIL src/gone.py:1: 2 test cases have the same body (src/gone.py:1, src/gone.py:2). Fix: delete all but one.'); check "an unreadable source file fails closed" 1 $?
out=$(dupchk check 'FAIL src/c.py:99: 2 test cases have the same body (src/c.py:99, src/c.py:100). Fix: delete all but one.'); check "a line outside the source fails closed" 1 $?
rm -f "$HP/$BL"
out=$(dupchk record 'FAIL src/gone.py:1: 2 test cases have the same body (src/gone.py:1, src/gone.py:2). Fix: delete all but one.'); check "recording a finding in an unreadable source is refused" 1 $?
# every shape of body: a body the scan cannot delimit is unreadable, never a constant id; a delimitable one changes its id with its text
# shape <name> <file> <line1> <line2> <old-content> <new-content> <expect-record>: record the pair at line1/line2 (a "same body" finding), check it unchanged, then with new content.
shape() {
  local nm=$1 f=$2 l1=$3 l2=$4 old=$5 new=$6 want=$7 o rcr rcc word=refused
  if [ "$want" = 0 ]; then word=accepted; fi
  o="FAIL $f:$l1: 2 test cases have the same body ($f:$l1, $f:$l2). Fix: delete all but one."
  rm -f "$HP/$BL"; mkdir -p "$HP/$(dirname "$f")"
  printf '%b' "$old" >"$HP/$f"
  out=$(dupchk record "$o"); rcr=$?
  check "shape $nm: recording is $word" "$want" "$rcr"
  if [ "$want" = 0 ]; then
    out=$(dupchk check "$o"); check "shape $nm: control, the unchanged pair passes" 0 $?
    printf '%b' "$new" >"$HP/$f"
    out=$(dupchk check "$o"); check "shape $nm: a different pair at the same lines is refused" 1 $?
  else
    out=$(dupchk check "$o"); rcc=$?; if [ "$rcc" -ne 0 ]; then rcc=nonzero; fi; check "shape $nm: the finding fails closed" nonzero "$rcc"
  fi
}
shape ts-indented src/s1.test.ts 1 4 'it("a", () => {\n  expect(1).toBe(1);\n});\nit("b", () => {\n  expect(1).toBe(1);\n});\n' 'it("a", () => {\n  expect(7).toBe(7);\n});\nit("b", () => {\n  expect(7).toBe(7);\n});\n' 0
shape blank-line src/s8.test.ts 2 4 'it("a", () => {\n\n  expect(1).toBe(1);\n});\nit("b", () => {\n  expect(1).toBe(1);\n});\n' '' 1
shape ts-unindented src/s2.test.ts 1 4 'it("a", () => {\nexpect(1).toBe(1);\n});\nit("b", () => {\nexpect(1).toBe(1);\n});\n' '' 1
shape ts-empty-body src/s3.test.ts 1 3 'it("a", () => {\n});\nit("b", () => {\n});\n' '' 1
shape last-line src/s4.test.ts 1 2 'it("a", () => {\nit("b", () => {' '' 1
shape py-multiline-signature src/s5.py 1 6 'def test_a(\n    x,\n):\n    assert x == 1\n\ndef test_b(\n    x,\n):\n    assert x == 1\n' 'def test_a(\n    x,\n):\n    assert x == 7\n\ndef test_b(\n    x,\n):\n    assert x == 7\n' 0
shape tabs src/s6.py 1 3 'def test_a():\n\tassert 1 == 1\ndef test_b():\n\tassert 1 == 1\n' 'def test_a():\n\tassert 7 == 7\ndef test_b():\n\tassert 7 == 7\n' 0
shape mixed-tabs-spaces src/s7.py 1 3 '  def test_a():\n\tassert 1 == 1\n  def test_b():\n\tassert 1 == 1\n' '' 1
# the baseline cannot grow without a human step: the existing growth guard refuses it
gitc -C "$XP" add -A >/dev/null 2>&1; gitc -C "$XP" commit -q -m base >/dev/null 2>&1
printf 'exclude-reasons\tn.py\t1\t%s\n' "'# pragma: no cover' has no reason. Fix: add a reason." >>"$XP/$BL"
{ head -n 3 "$XP/$BL"; tail -n +4 "$XP/$BL" | LC_ALL=C sort -t "$tab" -k1,1 -k2,2 -k4; } >"$T/sorted" && cp "$T/sorted" "$XP/$BL"
gitc -C "$XP" commit -q -am grow >/dev/null 2>&1
out=$(gb "$XP" growth HEAD~1); check "a hand-added exclude-reasons entry is refused by the growth guard" 1 $?
contains "growth names the gate" "exclude-reasons" "$out"
printf '%s\nhello\n' "$HEADER_LINE" >"$XP/$BL"
out=$(wx duplicate-tests); check "a malformed baseline fails closed (exit 2)" 2 $?
gitc -C "$XP" checkout -q HEAD~1 -- "$BL" 2>/dev/null
# crashes fail closed
XK=$(mkdx dxcrash)
gb "$XK" run record >/dev/null 2>&1
cp "$XK/scripts/check-duplicate-tests.sh" "$T/real-dup.sh"; cp "$XK/scripts/check-exclude-reasons.sh" "$T/real-excl.sh"
nz() { if [ "$1" -ne 0 ]; then echo nonzero; else echo zero; fi; }
crash() { # crash <gate> <script body>: replace the scanner and run the wrapper
  printf '%s\n' "$2" >"$XK/scripts/check-$1.sh"
  out=$(cd "$XK" && bash scripts/gate-baselined.sh "$1" -- bash "scripts/check-$1.sh" 2>&1); rcx=$?
}
crash duplicate-tests '#!/usr/bin/env bash
exit 2'; check "duplicate-tests: a scanner that cannot run (exit 2) fails closed" nonzero "$(nz "$rcx")"
crash duplicate-tests '#!/usr/bin/env bash
exit 1'; check "duplicate-tests: exit 1 with no finding fails closed" 1 $rcx
crash duplicate-tests '#!/usr/bin/env bash
exit 0'; check "duplicate-tests: silent exit 0 is not read as zero findings" nonzero "$(nz "$rcx")"
crash duplicate-tests '#!/usr/bin/env bash
bash "'"$T"'/real-dup.sh"
echo "Traceback: boom" >&2
exit 1'; check "duplicate-tests: a stray crash line next to a legacy finding is refused" nonzero "$(nz "$rcx")"
crash exclude-reasons '#!/usr/bin/env bash
exit 2'; check "exclude-reasons: a scanner that cannot run (exit 2) fails closed" nonzero "$(nz "$rcx")"
crash exclude-reasons '#!/usr/bin/env bash
exit 1'; check "exclude-reasons: exit 1 with no finding fails closed" 1 $rcx
crash exclude-reasons '#!/usr/bin/env bash
exit 0'; check "exclude-reasons: silent exit 0 is not read as zero findings" nonzero "$(nz "$rcx")"
crash exclude-reasons '#!/usr/bin/env bash
bash "'"$T"'/real-excl.sh"
echo "check-exclude-reasons: scanner failed" >&2
exit 1'; check "exclude-reasons: a stray crash line next to a legacy finding is refused" nonzero "$(nz "$rcx")"
# recording refuses a crashed gate
XR=$(mkdx dxrec)
printf '#!/usr/bin/env bash\nexit 2\n' >"$XR/scripts/check-duplicate-tests.sh"
out=$(gb "$XR" run record)
absent "adoption does not record a crashed duplicate-tests gate" "duplicate-tests${tab}" "$(cat "$XR/$BL" 2>/dev/null)"

# test-budget through the wrapper: the ratio gate (limit 35 test LOC per 100 source LOC), the real seeded scripts, a Next.js layout.
# setloc <dir> <source lines> <test lines>: rewrites the one source file and the one test file, so the counts are exact.
setloc() {
  awk -v n="$2" 'BEGIN { for (i = 1; i <= n; i++) printf "export const a%d = %d;\n", i, i }' >"$1/src/a.ts"
  awk -v n="$3" 'BEGIN { for (i = 1; i <= n; i++) printf "it(\"t%d\", () => {});\n", i }' >"$1/test/a.test.ts"
}
# mkbp <name> <source lines> <test lines>: a project over the limit (or under it), the seeded scripts, no baseline file.
mkbp() {
  local d; d=$(newproj "$1")
  mkdir -p "$d/scripts" "$d/.claude" "$d/src" "$d/test"
  cp "$TPLS/test-budget.sh" "$TPLS/gate-baseline.sh" "$TPLS/gate-baselined.sh" "$d/scripts/"; cp "$TPLS/lib.sh" "$d/scripts/"
  : >"$d/next.config.mjs"
  setloc "$d" "$2" "$3"
  gitc -C "$d" init -q 2>/dev/null
  echo "$d"
}
# tbw: the wrapper on the project in TP; tbl <limit>: the same with TEST_BUDGET_MAX_RATIO set.
tbw() { (cd "$TP" && bash scripts/gate-baselined.sh test-budget -- bash scripts/test-budget.sh 2>&1); }
tbl() { (cd "$TP" && TEST_BUDGET_MAX_RATIO=$1 bash scripts/gate-baselined.sh test-budget -- bash scripts/test-budget.sh 2>&1); }
# tbsetent <count> <fingerprint>: replaces the baseline file with one test-budget entry for the app.
tbsetent() { printf '%s\n# gate\ttest-budget\tscript\ntest-budget\tnextjs (.)\t%s\t%s\n' "$HEADER_LINE" "$1" "$2" >"$TP/$BL"; }
# nzr <rc>: "nonzero" for any failing exit code.
nzr() { if [ "$1" -ne 0 ]; then echo nonzero; else echo zero; fi; }

TP=$(mkbp tb 100 60)
out=$(tbw); check "test-budget, no baseline: control, an over-limit project fails as before" 1 $?
contains "test-budget, no baseline: the breach line is printed" "nextjs (.): test LOC 60 vs source LOC 100" "$out"
out=$(gb "$TP" run dry test-budget); check "test-budget: a dry run reads the breach" 0 $?
contains "test-budget: the dry run says what it would record" "would record 60" "$out"
out=$(gb "$TP" run record test-budget); check "test-budget: the adopted debt is recorded" 0 $?
check "test-budget: the gate line names the script tool" "# gate${tab}test-budget${tab}script" "$(sed -n 2p "$TP/$BL")"
check "test-budget: the entry is the label, the test LOC and the source LOC" "test-budget${tab}nextjs (.)${tab}60${tab}src=100" "$(sed -n 3p "$TP/$BL")"
out=$(gb "$TP" validate); check "test-budget: the recorded file validates" 0 $?
out=$(tbw); check "test-budget, adopted: the recorded state passes" 0 $?
contains "test-budget, adopted: the verdict is printed" "test-budget ok (no new debt)" "$out"

# New work meets the normal limit: 35 per 100 new source lines, exactly.
setloc "$TP" 120 67; out=$(tbw); check "test-budget, adopted: +20 source +7 tests (exactly 35 per 100) passes" 0 $?
setloc "$TP" 120 68; out=$(tbw); check "test-budget, adopted: +20 source +8 tests (one line over) fails" 1 $?
contains "test-budget, adopted: the app is named" "NEW test-budget: nextjs (.)" "$out"
setloc "$TP" 100 61; out=$(tbw); check "test-budget, adopted: one test line and no new source fails" 1 $?
setloc "$TP" 100 60; out=$(tbw); check "test-budget, adopted: control, back to the recorded state passes" 0 $?
setloc "$TP" 100 40; out=$(tbw); check "test-budget, adopted: fewer test lines than recorded passes" 0 $?
# Shrinking source: the ratio may not rise above the recorded one (60 per 100).
setloc "$TP" 50 30; out=$(tbw); check "test-budget, adopted: source and tests deleted in proportion passes" 0 $?
setloc "$TP" 50 31; out=$(tbw); check "test-budget, adopted: tests one line above the recorded ratio fails" 1 $?
contains "test-budget, adopted: the shrunk case says why" "source shrank and the ratio rose" "$out"
setloc "$TP" 50 60; out=$(tbw); check "test-budget, adopted: source deleted and its tests kept fails" 1 $?
# The limit comes from the environment the gate runs in, never from the baseline.
setloc "$TP" 120 70; out=$(tbl 50); check "test-budget, limit 50: +20 source +10 tests passes" 0 $?
setloc "$TP" 120 71; out=$(tbl 50); check "test-budget, limit 50: +11 tests fails" 1 $?
setloc "$TP" 120 70; out=$(tbw); check "test-budget, limit 35: the same +10 tests fails" 1 $?
setloc "$TP" 120 66; out=$(tbl 33.5); check "test-budget, limit 33.5: +20 source +6 tests passes" 0 $?
setloc "$TP" 120 67; out=$(tbl 33.5); check "test-budget, limit 33.5: +7 tests (700 over 670) fails" 1 $?

# A second app over the limit is not covered by the first app's entry.
setloc "$TP" 100 60
mkdir -p "$TP/backend/src" "$TP/backend/test"
: >"$TP/backend/next.config.mjs"
awk 'BEGIN { for (i = 1; i <= 100; i++) printf "export const b%d = %d;\n", i, i }' >"$TP/backend/src/b.ts"
awk 'BEGIN { for (i = 1; i <= 60; i++) printf "it(\"u%d\", () => {});\n", i }' >"$TP/backend/test/b.test.ts"
out=$(tbw); check "test-budget, adopted: a second over-limit app with no entry fails" 1 $?
contains "test-budget, adopted: the second app is named" "backend" "$out"
rm -rf "${TP:?}/backend"
out=$(tbw); check "test-budget, adopted: control, one app again passes" 0 $?

# Stale entries: a notice, never a failure; prune removes them; a later breach is judged against no entry.
setloc "$TP" 100 30; out=$(tbw); check "test-budget, adopted: back under the limit passes" 0 $?
contains "test-budget, adopted: the stale entry is a notice" "REMOVABLE test-budget: nextjs (.)" "$out"
setloc "$TP" 100 61; out=$(tbw); check "test-budget, adopted: a stale entry does not forgive more than the recorded debt" 1 $?
setloc "$TP" 100 30
out=$(gb "$TP" run prune test-budget); check "test-budget: prune runs on a stale entry" 0 $?
contains "test-budget: prune reports the removal" "1 entr(ies) removed" "$out"
absent "test-budget: the pruned entry is gone" "src=100" "$(cat "$TP/$BL")"
setloc "$TP" 100 60; out=$(tbw); check "test-budget, pruned: the same debt returning is refused" 1 $?

# prune lowers the recorded test LOC when the app holds fewer tests at the same or more source; it never raises or moves the source LOC.
tbsetent 60 src=100
setloc "$TP" 100 50
out=$(gb "$TP" run prune test-budget); check "test-budget: prune lowers a count" 0 $?
check "test-budget: the lowered entry" "test-budget${tab}nextjs (.)${tab}50${tab}src=100" "$(sed -n 3p "$TP/$BL")"
setloc "$TP" 100 60; out=$(tbw); check "test-budget, after a lowering: the old debt no longer passes" 1 $?
tbsetent 60 src=100
setloc "$TP" 50 45
out=$(gb "$TP" run prune test-budget); check "test-budget: prune on a shrunk app" 0 $?
check "test-budget: a shrunk app keeps its recorded entry" "test-budget${tab}nextjs (.)${tab}60${tab}src=100" "$(sed -n 3p "$TP/$BL")"

# An entry that cannot be read is exit 2, never a pass.
setloc "$TP" 100 60
tbsetent 60 src=100; out=$(tbw); check "test-budget, entry: control, a readable entry passes" 0 $?
for bad in "0|src=100" "-5|src=100" "1e9|src=100" "12345678|src=100" "60|src=0" "60|src=" "60|src=abc" "60|src=-3" "60|src=12345678" "60|lines=100" "60|src=1.5"; do
  tbsetent "${bad%%|*}" "${bad#*|}"; out=$(tbw); check "test-budget, entry [$bad] is exit 2" 2 $?
done
tbsetent 60 src=100
printf 'test-budget\tnextjs (.)\t5\tsrc=100\n' >>"$TP/$BL"
out=$(tbw); check "test-budget, entry: two entries for one app are exit 2" 2 $?
printf '%s\n# gate\ttest-budget\tscript\n' "$HEADER_LINE" >"$TP/$BL"
out=$(tbw); check "test-budget, entry: a gate line with no entry fails the debt" 1 $?
printf '%s\n# gate\tlint\tcolon\n' "$HEADER_LINE" >"$TP/$BL"
out=$(tbw); check "test-budget, entry: a baseline that does not record the gate leaves the gate as it was" 1 $?
printf 'not a baseline\n' >"$TP/$BL"
out=$(tbw); check "test-budget, entry: a malformed baseline file is exit 2" 2 $?
tbsetent 60 src=100; cp "$TP/$BL" "$T/tb-real.txt"; rm -f "${TP:?}/${BL:?}"; ln -s "$T/tb-real.txt" "$TP/$BL"
out=$(tbw); check "test-budget, entry: a symlinked baseline file is exit 2" 2 $?
rm -f "${TP:?}/${BL:?}"; tbsetent 60 src=100

# Output the adapter cannot read, numbers it cannot hold, and the closed command form: all fail closed.
cp "$TP/scripts/test-budget.sh" "$T/tb-real.sh"
# tbstub <rc> <lines...>: the project's test-budget.sh prints the lines and exits with rc.
tbstub() { local rc=$1 l; shift; { printf '#!/usr/bin/env bash\n'; for l in "$@"; do printf "printf '%%s\\\\n' '%s'\n" "$l"; done; printf 'exit %s\n' "$rc"; } >"$TP/scripts/test-budget.sh"; }
FAIL1='test-budget: FAIL, 1 breach(es); fix per ADR-0001 (test each behaviour once)'
BREACH='nextjs (.): test LOC 60 vs source LOC 100: 60.00 per 100 source LOC, limit 35 (TEST_BUDGET_MAX_RATIO)'
tbstub 1 "$FAIL1" "$BREACH"
out=$(tbw); check "test-budget, stub: control, the recorded breach line passes" 0 $?
tbstub 1 "$FAIL1" "$BREACH" 'Traceback: boom'
out=$(tbw); check "test-budget, stub: a stray line next to a recorded breach fails" 1 $?
tbstub 1 "$FAIL1" "$BREACH" '... and 3 more'
out=$(tbw); check "test-budget, stub: a cut-off list (... and N more) fails" 1 $?
tbstub 1 "$FAIL1" "$BREACH" 'nextjs (.): test LOC 1 vs source LOC 100: 1.00 per 100 source LOC, limit 35 (TEST_BUDGET_MAX_RATIO)'
out=$(tbw); check "test-budget, stub: two breach lines for one app fail" 1 $?
tbstub 1 "$FAIL1"
out=$(tbw); check "test-budget, stub: exit 1 with no breach line fails" 1 $?
tbstub 2 'test-budget: cannot read src/x.ts (an unreadable file could hide a breach)'
out=$(tbw); rcx=$?; check "test-budget, stub: a gate that cannot run (exit 2) fails" nonzero "$(nzr "$rcx")"
tbstub 0 'nothing useful'
out=$(tbw); rcx=$?; check "test-budget, stub: exit 0 with no ok line fails" nonzero "$(nzr "$rcx")"
tbstub 0 'test-budget: ok. nextjs (.) 30 per 100'
out=$(tbw); check "test-budget, stub: control, an ok line at exit 0 passes" 0 $?
for big in 'test LOC 99999999 vs source LOC 100' 'test LOC 60 vs source LOC 99999999' 'test LOC 60 vs source LOC 0' 'test LOC 60 vs source LOC 100000000000000000000'; do
  tbstub 1 "$FAIL1" "nextjs (.): $big: 60.00 per 100 source LOC, limit 35 (TEST_BUDGET_MAX_RATIO)"
  out=$(tbw); check "test-budget, stub: [$big] fails closed" 1 $?
done
for lim in 99999999 1.2.3 '.'; do
  tbstub 1 "$FAIL1" "nextjs (.): test LOC 60 vs source LOC 100: 60.00 per 100 source LOC, limit $lim (TEST_BUDGET_MAX_RATIO)"
  out=$(tbw); check "test-budget, stub: limit [$lim] fails closed" 1 $?
done
cp "$T/tb-real.sh" "$TP/scripts/test-budget.sh"
out=$(tbw); check "test-budget: control, the real script again passes" 0 $?

# The closed command form: nothing else runs, with or without a baseline file.
printf '#!/usr/bin/env bash\ntouch ran-marker\necho "test-budget: ok, no source or test files"\nexit 0\n' >"$T/tb-marker.sh"
cp "$T/tb-marker.sh" "$TP/scripts/test-budget.sh"
# tbclosed <argv...>: the wrapper with that command; it must be exit 2 and run nothing.
tbclosed() {
  rm -f "${TP:?}/ran-marker"
  out=$(cd "$TP" && bash scripts/gate-baselined.sh test-budget -- "$@" 2>&1); check "test-budget, closed form: [$*] is exit 2" 2 $?
  check "test-budget, closed form: [$*] runs nothing" "no" "$([ -e "$TP/ran-marker" ] && echo yes || echo no)"
}
tbclosed bash scripts/test-budget.sh -v
tbclosed bash scripts/test-budget.sh x
tbclosed bash ./scripts/test-budget.sh
tbclosed env TEST_BUDGET_MAX_RATIO=99 bash scripts/test-budget.sh
tbclosed sh scripts/test-budget.sh
tbclosed bash scripts/check-docs.sh
out=$(cd "$TP" && bash scripts/gate-baselined.sh test-budget -- bash scripts/test-budget.sh 2>&1); check "test-budget, closed form: control, the exact form runs" 0 $?
check "test-budget, closed form: control ran the script" "yes" "$([ -e "$TP/ran-marker" ] && echo yes || echo no)"
cp "$T/tb-real.sh" "$TP/scripts/test-budget.sh"
out=$(tbw); check "test-budget: the real script is back" 0 $?

# Recording goes only through the owner-reviewed run record; check and apply never write the file, and a recorded gate cannot be recorded again with a different state.
setloc "$TP" 100 60
h1=$(sha "$TP/$BL")
out=$(tbw); check "test-budget: a check passes" 0 $?
check "test-budget: a check leaves the file as it was" "$h1" "$(sha "$TP/$BL")"
setloc "$TP" 100 70
out=$(gb "$TP" run record test-budget); check "test-budget: record refuses a state that differs from the recorded one" 1 $?
check "test-budget: the refused record left the file as it was" "$h1" "$(sha "$TP/$BL")"
setloc "$TP" 100 60

# The growth guard: a hand-raised test LOC and a hand-changed source LOC are refused; a lowered test LOC is not.
gitc -C "$TP" add -A >/dev/null 2>&1
gitc -C "$TP" commit -q -m base 2>/dev/null
tbgrow() { gitc -C "$TP" add -A >/dev/null 2>&1; gitc -C "$TP" commit -q --allow-empty -m c 2>/dev/null; gb "$TP" growth HEAD~1; }
out=$(tbgrow); check "test-budget growth: control, no change is not growth" 0 $?
tbsetent 61 src=100; out=$(tbgrow); check "test-budget growth: a hand-raised test LOC is refused" 1 $?
contains "test-budget growth: the entry is named" "WEAKENED" "$out"
tbsetent 60 src=100; tbgrow >/dev/null
tbsetent 60 src=90; out=$(tbgrow); check "test-budget growth: a hand-lowered source LOC is refused" 1 $?
tbsetent 60 src=100; tbgrow >/dev/null
tbsetent 60 src=120; out=$(tbgrow); check "test-budget growth: a hand-raised source LOC is refused" 1 $?
tbsetent 60 src=100; tbgrow >/dev/null
tbsetent 59 src=100; out=$(tbgrow); check "test-budget growth: a lowered test LOC is shrinking" 0 $?

if [ "$fail" -eq 0 ]; then echo "all migrate-baseline checks passed"; fi
exit "$fail"
