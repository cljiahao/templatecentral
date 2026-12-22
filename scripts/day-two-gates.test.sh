#!/usr/bin/env bash
# scripts/day-two-gates.test.sh — day-two work in an adopted project with a gate baseline: the test budget and the route-logging check.
# Real seeded scripts, a Next.js layout, fixtures built here. Each probe pairs a pass with the failure it must still catch.
# P1 tests added with no new source pass. P2 new source needs its tests within the limit. P3 a new app over budget fails.
# P4 baselined unlogged handlers do not block an unrelated edit. P5 a new unlogged handler in a baselined file fails. P6 in a new file fails.
# P7 the baseline gaining an entry in the same change as a new handler is growth. P8 a corrupt entry fails closed. P9 no baseline: unchanged.
# Usage: bash scripts/day-two-gates.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TPL="$REPO_ROOT/skills/scaffold/shared/template/scripts"
RLC="$REPO_ROOT/skills/scaffold/nextjs/template/scripts/check-route-logging.mjs"
PASS=0
FAIL=0
check() { if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi; }
has() { case "$2" in *"$1"*) PASS=$((PASS + 1)) ;; *) FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in: $2" ;; esac; }
nonzero() { if [ "$1" -ne 0 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $2 — expected a non-zero exit"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/day2.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
git_() { git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t "$@"; }

# mk <name> <source lines> <test lines>: a project with the real seeded scripts, one source file and one test file.
mk() {
  local d=$T/$1
  mkdir -p "$d/scripts" "$d/.claude" "$d/src/app/api" "$d/test"
  cp "$TPL/test-budget.sh" "$TPL/gate-baseline.sh" "$TPL/gate-baselined.sh" "$TPL/lib.sh" "$RLC" "$d/scripts/"
  : > "$d/next.config.mjs"
  setloc "$d" "$2" "$3"
  echo "$d"
}
# setloc <dir> <source lines> <test lines>: rewrites the one source file and the one test file so the counts are exact.
setloc() {
  awk -v n="$2" 'BEGIN { for (i = 1; i <= n; i++) printf "export const a%d = %d;\n", i, i }' > "$1/src/a.ts"
  awk -v n="$3" 'BEGIN { for (i = 1; i <= n; i++) printf "it(\"t%d\", () => {});\n", i }' > "$1/test/a.test.ts"
}
# gate <dir> <gate> <script...>: the wrapper; sets OUT and RC.
gate() { local d=$1; shift; OUT=$(cd "$d" && bash scripts/gate-baselined.sh "$@" 2>&1); RC=$?; }
tb() { gate "$1" test-budget -- bash scripts/test-budget.sh; }
rl() { gate "$1" route-logging -- node scripts/check-route-logging.mjs; }
base() { (cd "$1" && bash scripts/gate-baseline.sh "${@:2}" 2>&1); }

# ---- test budget ----
D=$(mk tb 100 60)
tb "$D"; check 1 "$RC" "control: an over-limit project with no baseline fails"
OUT=$(base "$D" run record test-budget); check 0 "$?" "the adopted debt is recorded"
has "excess test LOC in 1 app(s)" "$OUT" "the record message counts excess test LOC"
tb "$D"; check 0 "$RC" "the recorded state passes ($OUT)"
setloc "$D" 100 260; tb "$D"
check 0 "$RC" "P1: 200 test lines and no new source pass ($OUT)"
setloc "$D" 90 260; tb "$D"
check 0 "$RC" "P1b: a few source lines removed and 200 test lines added pass ($OUT)"
setloc "$D" 200 95; tb "$D"
check 0 "$RC" "P2a: +100 source and +35 tests (exactly 35 per 100) pass ($OUT)"
setloc "$D" 200 96; tb "$D"
check 1 "$RC" "P2b: +100 source and +36 tests fail"
has "NEW test-budget: nextjs (.)" "$OUT" "P2b: the app is named"
has "excess test LOC, baseline" "$OUT" "P2b: the growth is counted in excess test LOC"
setloc "$D" 200 70; tb "$D"
check 0 "$RC" "P2c: +100 source and +10 tests pass"
# P3: a second app over budget that the baseline does not name.
setloc "$D" 100 60
mkdir -p "$D/backend/src" "$D/backend/test"
: > "$D/backend/next.config.mjs"
awk 'BEGIN { for (i = 1; i <= 100; i++) printf "export const b%d = %d;\n", i, i }' > "$D/backend/src/b.ts"
awk 'BEGIN { for (i = 1; i <= 60; i++) printf "it(\"u%d\", () => {});\n", i }' > "$D/backend/test/b.test.ts"
tb "$D"; check 1 "$RC" "P3: a new app over the limit and not in the baseline fails"
has "backend" "$OUT" "P3: the new app is named"
rm -rf "${D:?}/backend"

# P9: a scaffolded project has no baseline file; the gate is the plain script.
D=$(mk tbs 100 30)
tb "$D"; check 0 "$RC" "P9: under the limit passes with no baseline"
setloc "$D" 100 260; tb "$D"; check 1 "$RC" "P9: over the limit fails with no baseline"
has "limit 35" "$OUT" "P9: the plain breach line is printed"

# ---- route logging ----
# route <dir> <name> <code>: one route file.
route() { mkdir -p "$1/src/app/api/$2"; printf '%s\n' "$3" > "$1/src/app/api/$2/route.ts"; }
BARE='export async function GET() { return Response.json({}); }'
WRAPPED='export const GET = withLogging(async () => Response.json({}));'

D=$(mk rl 10 1)
i=1; while [ "$i" -le 55 ]; do route "$D" "r$i" "$BARE"; i=$((i + 1)); done
rl "$D"; check 1 "$RC" "control: 55 unlogged handlers with no baseline fail"
base "$D" run record route-logging > /dev/null; check 0 "$?" "the 55 existing handlers are recorded"
case "$(cat "$D/.claude/gate-baseline.txt")" in *src/app/api/r1/route.ts:[0-9]*) FAIL=$((FAIL + 1)); echo "FAIL: no line number in the baseline" ;; *) PASS=$((PASS + 1)) ;; esac
rl "$D"; check 0 "$RC" "P4: the recorded handlers pass ($OUT)"
echo 'export const unrelated = 1;' >> "$D/src/a.ts"; rl "$D"
check 0 "$RC" "P4: an edit to an unrelated file passes"
printf '// header\n// more\n%s\n' "$BARE" > "$D/src/app/api/r7/route.ts"; rl "$D"
check 0 "$RC" "P4: a recorded handler that moved lines passes ($OUT)"
route "$D" new-ok "$WRAPPED"; rl "$D"
check 0 "$RC" "a new handler wrapped in withLogging passes"
printf '%s\nexport async function POST() { return Response.json({}); }\n' "$BARE" > "$D/src/app/api/r3/route.ts"; rl "$D"
check 1 "$RC" "P5: a new unlogged handler in a baselined file fails"
has "POST" "$OUT" "P5: the handler is named"
route "$D" r3 "$BARE"
route "$D" fresh "$BARE"; rl "$D"
check 1 "$RC" "P6: an unlogged handler in a new file fails"
has "fresh/route.ts" "$OUT" "P6: the new file is named"
rm -rf "${D:?}/src/app/api/fresh"
rl "$D"; check 0 "$RC" "control: back to the recorded state passes"

# P7: growth. The base commit holds the baseline; the head adds a handler and records it in the same change.
git_ -C "$D" init -q -b main 2>/dev/null || git_ -C "$D" init -q
git_ -C "$D" add -A && git_ -C "$D" commit -qm base
git_ -C "$D" checkout -qb change
route "$D" fresh "$BARE"
base "$D" run record route-logging > /dev/null; nonzero "$?" "P7: the recorder itself refuses to add an entry to a recorded gate"
B=$D/.claude/gate-baseline.txt
{ head -n 1 "$B"; { tail -n +2 "$B"; printf 'route-logging\tsrc/app/api/fresh/route.ts\t1\n'; } | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2; } > "$B.new" && mv "$B.new" "$B"
base "$D" validate > /dev/null; check 0 "$?" "P7: the hand-edited baseline is a valid file"
rl "$D"; check 0 "$RC" "P7: the loosened baseline lets the new handler pass the wrapper alone"
git_ -C "$D" add -A && git_ -C "$D" commit -qm head
OUT=$(base "$D" growth main); RC=$?
check 1 "$RC" "P7: the growth guard refuses the baseline entry added in the same change"
has "WEAKENED" "$OUT" "P7: the growth guard says WEAKENED"
has "fresh/route.ts" "$OUT" "P7: the new file is named"
OUT=$(base "$D" growth change); check 0 "$?" "P7: control, the same head against itself does not grow"

# P8: an unreadable entry fails closed.
D=$(mk rlc 10 1)
route "$D" one "$BARE"
base "$D" run record route-logging > /dev/null
rl "$D"; check 0 "$RC" "control: a good baseline passes"
awk -F'\t' 'BEGIN { OFS = "\t" } $1 == "route-logging" && $1 != "# gate" { $3 = "x" } { print }' "$D/.claude/gate-baseline.txt" > "$D/b.tmp" && mv "$D/b.tmp" "$D/.claude/gate-baseline.txt"
rl "$D"; nonzero "$RC" "P8: a corrupt count fails closed"
printf 'garbage line\n' >> "$D/.claude/gate-baseline.txt"
rl "$D"; nonzero "$RC" "P8: a garbage line fails closed"

# P9: a scaffolded project, no baseline: the plain check, unchanged.
D=$(mk rls 10 1)
route "$D" ok "$WRAPPED"; rl "$D"; check 0 "$RC" "P9: a wrapped handler passes with no baseline"
has "Route logging check passed" "$OUT" "P9: the plain pass line is printed"
route "$D" bad "$BARE"; rl "$D"; check 1 "$RC" "P9: an unlogged handler fails with no baseline"
has "Route logging check failed" "$OUT" "P9: the plain failure header is printed"

# P10: the API root follows the app router Next.js serves: root app/ first, else src/app/.
# at <dir> <path> <code>: one file at a project-relative path.
at() { mkdir -p "$1/$(dirname "$2")"; printf '%s\n' "$3" > "$1/$2"; }
# mkr <name>: a project with no app directory at all.
mkr() { local d; d=$(mk "$1" 10 1); rm -rf "${d:?}/src/app"; echo "$d"; }

D=$(mkr p10s); at "$D" src/app/api/x/route.ts "$BARE"; rl "$D"
check 1 "$RC" "P10a: an unlogged src/app handler fails"
has "src/app/api/x/route.ts:1:" "$OUT" "P10a: the file is named"

D=$(mkr p10r); at "$D" app/api/x/route.ts "$BARE"; rl "$D"
check 1 "$RC" "P10b: an unlogged root app handler fails"
has "app/api/x/route.ts:1:" "$OUT" "P10b: the file is named"
base "$D" run record route-logging > /dev/null; check 0 "$?" "P10b: root app handlers can be recorded"
has "app/api/x/route.ts" "$(cat "$D/.claude/gate-baseline.txt")" "P10b: the baseline names the root app file"
rl "$D"; check 0 "$RC" "P10b: the recorded root app handler passes ($OUT)"
at "$D" app/api/y/route.ts "$BARE"; rl "$D"; check 1 "$RC" "P10b: a new unlogged root app handler fails"
has "app/api/y/route.ts" "$OUT" "P10b: the new file is named"

D=$(mkr p10w); at "$D" app/api/x/route.ts "$WRAPPED"; rl "$D"
check 0 "$RC" "P10c: a wrapped root app handler passes"
has "(1 route file(s))" "$OUT" "P10c: the file is scanned"

D=$(mkr p10n); rl "$D"
check 0 "$RC" "P10d: no app router passes"
has "no app router found" "$OUT" "P10d: the note says so"

D=$(mkr p10e); mkdir -p "$D/src/app"; rl "$D"
check 0 "$RC" "P10d: an app router with no api folder passes"
case "$OUT" in *"no app router"*) FAIL=$((FAIL + 1)); echo "FAIL: P10d: src/app exists, so no missing-router note" ;; *) PASS=$((PASS + 1)) ;; esac

D=$(mkr p10b); at "$D" app/api/x/route.ts "$BARE"; at "$D" src/app/api/x/route.ts "$WRAPPED"; rl "$D"
check 1 "$RC" "P10e: with both, the root app handler is judged"
has "app/api/x/route.ts:1:" "$OUT" "P10e: the root app file is named"
D=$(mkr p10c); at "$D" app/api/x/route.ts "$WRAPPED"; at "$D" src/app/api/x/route.ts "$BARE"; rl "$D"
check 0 "$RC" "P10e: with both, src/app is ignored ($OUT)"
has "(1 route file(s))" "$OUT" "P10e: only the root app file is scanned"
D=$(mkr p10d); mkdir -p "$D/app"; at "$D" src/app/api/x/route.ts "$BARE"; rl "$D"
check 0 "$RC" "P10e: an empty root app still hides src/app, as in Next.js ($OUT)"
has "(0 route file(s))" "$OUT" "P10e: nothing is scanned"

D=$(mkr p10f); : > "$D/app"; at "$D" src/app/api/x/route.ts "$BARE"; rl "$D"
nonzero "$RC" "P10f: a plain file named app is not a pass"
has "app is not a directory" "$OUT" "P10f: the message says why"
D=$(mkr p10l); : > "$D/other"; ln -s other "$D/app"; at "$D" src/app/api/x/route.ts "$BARE"; rl "$D"
nonzero "$RC" "P10f: a symlink named app that points to a file is not a pass"
has "app is not a directory" "$OUT" "P10f: the symlink message says why"

# A tool that crashed must not pass as clean when a baseline exists.
D=$(mk rlk 10 1); route "$D" one "$BARE"; base "$D" run record route-logging > /dev/null
rm "$D/scripts/check-route-logging.mjs"; printf 'throw new Error("boom");\n' > "$D/scripts/check-route-logging.mjs"; rl "$D"
nonzero "$RC" "a crashed check is not a pass when a baseline exists"

echo "day-two-gates: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
