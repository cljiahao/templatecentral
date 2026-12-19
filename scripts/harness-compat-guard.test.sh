#!/usr/bin/env bash
# Behavioural test: a migrated project whose own test reads the 7.x guard='<regex>' line of .claude/verify-harness.sh keeps working after the harness merge, with no edit to project code.
# The flow: a seeded project holds a 7.x verify-harness.sh and a consumer test that reads it; harness-merge.sh takes the template and adds one marked compat block; regen-harness.sh (the human step) rewrites the line from verify-harness.sh --guard-line; verify-harness.sh checks the block.
#   1. control: taking the template whole (mv) leaves the consumer without a guard= line, the failure appcentral hit
#   2. fix: the merge adds the block, the unrefreshed block fails closed, and after regen the consumer finds the pattern, it covers exactly what gate-ratchet.sh --list-guarded lists, and verify-harness.sh passes
#   3. tamper: a shortened, doubled or unterminated block, and a second guard= line, are refused by verify-harness.sh even when the manifest hash is re-blessed
#   4. clean control: a project that no code reads gets no block
# One ok/FAIL line per assertion. Run from the repo root; foreground only.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
FIX="$ROOT/tests/fixtures/pristine-history"
GEN="$ROOT/skills/migrate/general"
TPL_VH="$ROOT/skills/scaffold/shared/template/.claude/verify-harness.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/compatguard.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in [$3]"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in [$3]"; fail=1 ;; *) echo "ok   $1" ;; esac; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
mkdir -p "$T/py"
cat >"$T/py/oneline.py" <<'PYMOD'
import json
def dump(j, path):
    ents = ",\n".join('    "%s": { "origin_hash": "%s", "path": "%s" }' % (k, v["origin_hash"], v["path"]) for k, v in j["seeded_files"].items())
    head = "".join('  %s: %s,\n' % (json.dumps(k), json.dumps(v)) for k, v in j.items() if k != "seeded_files")
    open(path, "w").write('{\n%s  "seeded_files": {\n%s\n  }\n}\n' % (head, ents))
PYMOD
export PYTHONPATH="$T/py"

# The consumer, as appcentral wrote it: read the first guard='...' line of the file, build a RegExp, test paths. It prints MISSING when no line is found, else "match"/"nomatch" per path argument.
cat >"$T/consumer.mjs" <<'JS'
import { readFileSync } from 'node:fs';
const m = /^guard='(.+)'$/m.exec(readFileSync('.claude/verify-harness.sh', 'utf8'));
if (!m) { console.log('MISSING'); process.exit(0); }
const re = new RegExp(m[1]);
for (const p of process.argv.slice(2)) console.log((re.test(p) ? 'match ' : 'nomatch ') + p);
JS
consume() { (cd "$1" && shift && node "$T/consumer.mjs" "$@"); }

# seed <dir> <with reader: 1|0>: a nestjs project adopted at an older release: the 7.x verify-harness.sh on disk and in the manifest, the template as the sidecar
seed() {
  local d=$1 reader=$2 p
  mkdir -p "$d"
  for p in base stack agents settings late; do TC_STACK=nestjs TC_PART=$p bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed part $p"; fail=1; return 1; }; done
  TC_STACK=nestjs TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed ci"; fail=1; return 1; }
  TC_STACK=nestjs TC_PART=adopt bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed adopt"; fail=1; return 1; }
  echo '{"dependencies":{"@nestjs/core":"1"}}' >"$d/package.json"
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed manifest"; fail=1; return 1; }
  sed -i.bak 's/__TC_PROJECT_TITLE__/Demo App/' "$d/docs/CONSTITUTION.md" && rm -f "$d/docs/CONSTITUTION.md.bak"
  cp "$d/.claude/verify-harness.sh" "$d/.claude/verify-harness.sh.templatecentral-new"
  cp "$FIX/verify-harness.v5.7.0.body" "$d/.claude/verify-harness.sh"; chmod +x "$d/.claude/verify-harness.sh"
  (cd "$d" && python3 - "$(sha "$d/.claude/verify-harness.sh")" <<'PY'
import json, sys
import oneline
j = json.load(open(".claude/harness.json"))
j["seeded_files"][".claude/verify-harness.sh"]["origin_hash"] = sys.argv[1]
oneline.dump(j, ".claude/harness.json")
PY
  )
  mkdir -p "$d/test"
  if [ "$reader" = 1 ]; then cp "$T/consumer.mjs" "$d/test/no-em-dash-text.test.mjs"; else printf 'export const x = 1;\n' >"$d/test/plain.test.mjs"; fi
  (cd "$d" && git init -q -b main && git add -A -f && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm seed >/dev/null 2>&1)
}
verify() { (cd "$1" && PATH="/usr/bin:/bin:$(dirname "$(command -v node)"):$(dirname "$(command -v python3)")" bash .claude/verify-harness.sh 2>&1); }
rebless() { # <dir>: store the file's current hash in the manifest, as a tamperer who also edits harness.json would
  (cd "$1" && python3 - "$(sha "$1/.claude/verify-harness.sh")" <<'PY'
import json, sys
import oneline
j = json.load(open(".claude/harness.json"))
j["seeded_files"][".claude/verify-harness.sh"]["origin_hash"] = sys.argv[1]
oneline.dump(j, ".claude/harness.json")
PY
  )
}

echo "== 1 control: taking the template whole leaves the consumer without the line"
seed "$T/ctl" 1 || exit 1
check "1 before the merge the consumer finds a pattern" "match .claude/hooks/x.sh" "$(consume "$T/ctl" .claude/hooks/x.sh | head -1)"
mv -f "$T/ctl/.claude/verify-harness.sh.templatecentral-new" "$T/ctl/.claude/verify-harness.sh"
check "1 control: after mv the consumer finds no guard= line" MISSING "$(consume "$T/ctl" .claude/hooks/x.sh)"

echo "== 2 fix: the merge keeps the interface"
seed "$T/p" 1 || exit 1
out=$(bash "$GEN/harness-merge.sh" "$T/p" .claude/verify-harness.sh 2>&1); check "2 merge exits 0" 0 $?
contains "2 merge names the compat block" "ends with a marked compat block" "$out"
absent "2 merge no longer asks for a hand edit through a WARN" "WARN: project files outside" "$out"
check "2 the sidecar is gone" no "$([ -e "$T/p/.claude/verify-harness.sh.templatecentral-new" ] && echo yes || echo no)"
check "2 one guard= line, inside the block" 1 "$(grep -c '^guard=' "$T/p/.claude/verify-harness.sh")"
check "2 the file is the template plus the block" "$(sha "$TPL_VH")" "$(head -n "$(wc -l <"$TPL_VH")" "$T/p/.claude/verify-harness.sh" | sha /dev/stdin)"
check "2 the project test file is untouched" "$(sha "$T/consumer.mjs")" "$(sha "$T/p/test/no-em-dash-text.test.mjs")"
out=$(cd "$T/p" && bash .claude/regen-harness.sh 2>&1); check "2 regen exits 0" 0 $?
out=$(verify "$T/p"); check "2 verify-harness exits 0 after regen" 0 $?
contains "2 verify-harness reports OK" "harness integrity OK" "$out"
(cd "$T/p" && git add -A -f && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm adopt >/dev/null 2>&1)
LISTED=$(cd "$T/p" && bash scripts/gate-ratchet.sh --list-guarded HEAD | awk -F'\t' '{ print $2 }')
check "2 the list is not empty" yes "$([ -n "$LISTED" ] && echo yes || echo no)"
set --; while IFS= read -r f; do set -- "$@" "$f"; done <<<"$LISTED"
RES=$(consume "$T/p" "$@")
check "2 the consumer matches every file --list-guarded lists" 0 "$(printf '%s\n' "$RES" | grep -c '^nomatch\|MISSING')"
check "2 the consumer count equals the list count" "$#" "$(printf '%s\n' "$RES" | grep -c '^match')"
check "2 an ordinary project file does not match" "nomatch src/main.ts" "$(consume "$T/p" src/main.ts)"
check "2 a near-name does not match" "nomatch .claude/hooks.sh" "$(consume "$T/p" .claude/hooks.sh)"
LINE=$(cd "$T/p" && bash .claude/verify-harness.sh --guard-line)
check "2 the file line is what --guard-line prints now" "$LINE" "$(grep '^guard=' "$T/p/.claude/verify-harness.sh")"
out=$(cd "$T/p" && bash .claude/regen-harness.sh 2>&1); check "2 a second regen exits 0" 0 $?
check "2 a second regen changes nothing" "$LINE" "$(grep '^guard=' "$T/p/.claude/verify-harness.sh")"

echo "== 2b the unrefreshed block fails closed"
cp -R "$T/p" "$T/q"
sed -i.bak "s/^guard=.*/guard='^\$'/" "$T/q/.claude/verify-harness.sh" && rm -f "$T/q/.claude/verify-harness.sh.bak"; rebless "$T/q"
out=$(verify "$T/q"); check "2b a block that matches no guarded file exits 1" 1 $?
contains "2b GUARD LINE SHORT is named" "GUARD LINE SHORT" "$out"

echo "== 2c a guarded file added later must be covered"
cp -R "$T/p" "$T/r"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/r/.claude/hooks/zz-new-hook.sh"; (cd "$T/r" && git add -A -f)
out=$(verify "$T/r"); check "2c a new hook the line misses exits 1" 1 $?
contains "2c the missed file is named" "does not match .claude/hooks/zz-new-hook.sh" "$out"
(cd "$T/r" && bash .claude/regen-harness.sh >/dev/null 2>&1)
out=$(verify "$T/r"); check "2c after regen it exits 0" 0 $?

echo "== 2d --gate-baseline rewrites the guard= line, so no regen-harness.sh step follows the baseline"
seed "$T/gb" 1 || exit 1
bash "$GEN/harness-merge.sh" "$T/gb" .claude/verify-harness.sh >/dev/null 2>&1
(cd "$T/gb" && bash .claude/regen-harness.sh >/dev/null 2>&1)
(cd "$T/gb" && git add -A -f && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm adopt >/dev/null 2>&1)
out=$(TC_REFRESH_SKIP_BUILD_CHECK=1 bash "$GEN/harness-refresh.sh" "$T/gb" --apply --allow-dirty --gate-baseline 2>&1); RUN2D=$out
contains "2d the run says it rewrote the guard line" "guard line: rewrote the guard= block" "$out"
check "2d the baseline file exists" yes "$([ -f "$T/gb/.claude/gate-baseline.txt" ] && echo yes || echo no)"
check "2d the file line is what --guard-line prints now" "$(cd "$T/gb" && bash .claude/verify-harness.sh --guard-line)" "$(grep '^guard=' "$T/gb/.claude/verify-harness.sh")"
check "2d one guard= line" 1 "$(grep -c '^guard=' "$T/gb/.claude/verify-harness.sh")"
out=$(verify "$T/gb"); contains "2d verify-harness does not report GUARD LINE SHORT" "harness integrity OK" "$out"
absent "2d no GUARD LINE SHORT" "GUARD LINE SHORT" "$out"

echo "== 2e a drifted verify-harness.sh is not re-recorded, and NEXT asks for regen-harness.sh"
# shellcheck disable=SC2016  # the backticks are literal text in the NEXT line
check "2e the clean run printed no regen step" 0 "$(printf '%s\n' "$RUN2D" | grep -c 'Run `bash .claude/regen-harness.sh`')"
seed "$T/gd" 1 || exit 1
bash "$GEN/harness-merge.sh" "$T/gd" .claude/verify-harness.sh >/dev/null 2>&1
(cd "$T/gd" && bash .claude/regen-harness.sh >/dev/null 2>&1)
printf '# local note\n' >>"$T/gd/.claude/verify-harness.sh"
(cd "$T/gd" && git add -A -f && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm adopt >/dev/null 2>&1)
out=$(TC_REFRESH_SKIP_BUILD_CHECK=1 bash "$GEN/harness-refresh.sh" "$T/gd" --apply --allow-dirty --gate-baseline 2>&1)
contains "2e the run says the hash is left as it is" "differed from its manifest hash before this run" "$out"
# shellcheck disable=SC2016  # the backticks are literal text in the NEXT line
contains "2e NEXT asks for regen-harness.sh" 'Run `bash .claude/regen-harness.sh`' "$out"

echo "== 3 tamper: each edit is refused even with the manifest hash re-blessed"
tamper() { # <name> <label> <sed script or function> <expected text>
  local n=$1 label=$2 expect=$4
  cp -R "$T/p" "$T/$n"
  eval "$3"
  rebless "$T/$n"
  local o; o=$(verify "$T/$n"); local rc=$?
  check "3 $label: exit 1" 1 "$rc"
  contains "3 $label: named" "$expect" "$o"
}
# shellcheck disable=SC2329  # called inside eval strings
VH() { echo "$T/$1/.claude/verify-harness.sh"; }
tamper t1 "pattern shortened to one path" "sed -i.bak \"s/^guard=.*/guard='^(\\\\.claude\\\\/settings\\\\.json)\$'/\" \"\$(VH t1)\" && rm -f \"\$(VH t1).bak\"" "GUARD LINE SHORT"
tamper t2 "second guard= line before the block" "{ printf \"guard='.*'\\n\"; cat \"\$(VH t2)\"; } >\"\$T/t2.new\" && cp \"\$T/t2.new\" \"\$(VH t2)\"" "GUARD BLOCK MALFORMED"
tamper t3 "end marker removed" "sed -i.bak '/^# end templatecentral compat guard=/d' \"\$(VH t3)\" && rm -f \"\$(VH t3).bak\"" "GUARD BLOCK MALFORMED"
tamper t4 "block doubled" "cat \"\$T/t4/.claude/verify-harness.sh\" | sed -n '/^# begin templatecentral compat guard=/,/^# end templatecentral compat guard=/p' >>\"\$(VH t4)\"" "GUARD BLOCK MALFORMED"
tamper t5 "guard line emptied" "sed -i.bak \"s/^guard=.*/guard=''/\" \"\$(VH t5)\" && rm -f \"\$(VH t5).bak\"" "GUARD BLOCK MALFORMED"
tamper t8 "extra line inside the block ending in a quote" "sed -i.bak \"s/^guard=.*/guard='.*|^\\\$'\\\\
echo 'x'/\" \"\$(VH t8)\" && rm -f \"\$(VH t8).bak\"" "GUARD BLOCK MALFORMED"
tamper t9 "pattern wider than the guarded set" "sed -i.bak \"s/^guard=.*/guard='^.*\\\$'/\" \"\$(VH t9)\" && rm -f \"\$(VH t9).bak\"" "GUARD LINE WIDE"
# a guarded path holding a quote cannot be written in a guard= line: the run names that cause, not a wide pattern
tamper t10 "guarded path with a quote under a wide pattern" "sed -i.bak \"s/^guard=.*/guard='^.*\\\$'/\" \"\$(VH t10)\" && rm -f \"\$(VH t10).bak\"; printf '#!/usr/bin/env bash\\nexit 0\\n' > \"\$T/t10/.claude/hooks/it's.sh\"; (cd \"\$T/t10\" && git add -A -f)" "holds a quote or control character"
out=$(verify "$T/t10"); absent "3 guarded path with a quote: no misleading WIDE message" "GUARD LINE WIDE" "$out"
# without re-blessing the hash, the existing integrity check catches the edit too
cp -R "$T/p" "$T/t6"
sed -i.bak "s/^guard=.*/guard='^\$'/" "$T/t6/.claude/verify-harness.sh" && rm -f "$T/t6/.claude/verify-harness.sh.bak"
out=$(verify "$T/t6"); check "3 hash not re-blessed: exit 1" 1 $?
contains "3 hash not re-blessed: MODIFIED" "MODIFIED: .claude/verify-harness.sh" "$out"
# regen cannot be tricked into blessing a broken block: it rewrites the line from the list
cp -R "$T/p" "$T/t7"
GOOD=$(grep '^guard=' "$T/t7/.claude/verify-harness.sh")
sed -i.bak "s/^guard=.*/guard='^\$'/" "$T/t7/.claude/verify-harness.sh" && rm -f "$T/t7/.claude/verify-harness.sh.bak"
(cd "$T/t7" && bash .claude/regen-harness.sh >/dev/null 2>&1)
check "3 regen restores the line from the list" "$GOOD" "$(grep '^guard=' "$T/t7/.claude/verify-harness.sh")"

echo "== 5 the old hook manager folder stays exempt while git tracks it"
OLDHM="hus""ky"
cp -R "$T/p" "$T/h"
mkdir -p "$T/h/.$OLDHM"; printf '#!/usr/bin/env sh\nexit 0\n' >"$T/h/.$OLDHM/pre-commit"; printf 'notes\n' >"$T/h/.$OLDHM/notes.txt"
mkdir -p "$T/h/.$OLDHM-x" "$T/h/.$OLDHM/sp ace" "$T/h/.$OLDHM/we(ird)+[x]"
printf 'x\n' >"$T/h/.$OLDHM-x/f"; printf 'x\n' >"$T/h/.$OLDHM/sp ace/c.d"; printf 'x\n' >"$T/h/.$OLDHM/we(ird)+[x]/f"
(cd "$T/h" && git add -A -f)
out=$(verify "$T/h"); check "5 a tracked hook-manager folder the line misses exits 1" 1 $?
contains "5 the line is named wide (it must list the folder)" "GUARD LINE WIDE" "$out"
(cd "$T/h" && bash .claude/regen-harness.sh >/dev/null 2>&1)
out=$(verify "$T/h"); check "5 after regen verify-harness exits 0" 0 $?
check "5 the consumer matches the folder's hook" "match .$OLDHM/pre-commit" "$(consume "$T/h" ".$OLDHM/pre-commit")"
check "5 the consumer matches the folder notes" "match .$OLDHM/notes.txt" "$(consume "$T/h" ".$OLDHM/notes.txt")"
check "5 a sibling folder .$OLDHM-x is not on the line" "nomatch .$OLDHM-x/f" "$(consume "$T/h" ".$OLDHM-x/f")"
check "5 a name with a space matches" "match .$OLDHM/sp ace/c.d" "$(consume "$T/h" ".$OLDHM/sp ace/c.d")"
check "5 a name with regex characters matches exactly" "match .$OLDHM/we(ird)+[x]/f" "$(consume "$T/h" ".$OLDHM/we(ird)+[x]/f")"
check "5 regex characters do not widen the match" "nomatch .$OLDHM/weird/f" "$(consume "$T/h" ".$OLDHM/weird/f")"
check "5 a near-name does not match" "nomatch .$OLDHM/other" "$(consume "$T/h" ".$OLDHM/other")"
check "5 an untracked-name sibling does not match" "nomatch x.$OLDHM/pre-commit" "$(consume "$T/h" "x.$OLDHM/pre-commit")"
# a tracked name the line cannot hold: skipped with a NOTE, verify does not fail
printf 'x\n' >"$T/h/.$OLDHM/it's"; printf 'x\n' >"$T/h/.$OLDHM/tab	x"; (cd "$T/h" && git add -A -f)
out=$(verify "$T/h"); check "5 an unwritable tracked name does not fail verify" 0 $?
contains "5 the NOTE names the skipped file" "NOTE: not exempt in the guard= line" "$out"
contains "5 the NOTE names the quote name" "it's" "$out"
check "5 regen still works with it" 0 "$(cd "$T/h" && bash .claude/regen-harness.sh >/dev/null 2>&1; echo $?)"
(cd "$T/h" && git rm -rqf ".$OLDHM")
out=$(verify "$T/h"); check "5 after git rm the old line is wide again, exit 1" 1 $?
(cd "$T/h" && bash .claude/regen-harness.sh >/dev/null 2>&1)
out=$(verify "$T/h"); check "5 after regen verify-harness exits 0" 0 $?
check "5 the line is back to the guarded files only" "nomatch .$OLDHM/pre-commit" "$(consume "$T/h" ".$OLDHM/pre-commit")"
check "5 the line equals the one before the folder existed" "$LINE" "$(grep '^guard=' "$T/h/.claude/verify-harness.sh")"

echo "== 6 a guarded file deleted in the adoption commit does not change the line (appcentral: stale hooks removed, push refused WIDE)"
cp -R "$T/p" "$T/d"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/d/.claude/hooks/zz-stale.sh"
(cd "$T/d" && git add -A -f && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "has stale hook" >/dev/null 2>&1)
rm -f "$T/d/.claude/hooks/zz-stale.sh"
(cd "$T/d" && bash .claude/regen-harness.sh >/dev/null 2>&1)
out=$(verify "$T/d"); check "6 verify exits 0 before the commit" 0 $?
absent "6 the deleted file is not on the line" "zz-stale" "$(grep '^guard=' "$T/d/.claude/verify-harness.sh")"
(cd "$T/d" && git add -A -f && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm adopt >/dev/null 2>&1)
out=$(verify "$T/d"); check "6 verify exits 0 after the commit, with no second regen" 0 $?
absent "6 no GUARD LINE WIDE" "GUARD LINE WIDE" "$out"

echo "== 4 clean control: nothing reads guard=, so no block"
seed "$T/c" 0 || exit 1
out=$(bash "$GEN/harness-merge.sh" "$T/c" .claude/verify-harness.sh 2>&1); check "4 merge exits 0" 0 $?
check "4 the file is the template, no block" "$(sha "$TPL_VH")" "$(sha "$T/c/.claude/verify-harness.sh")"
absent "4 no compat note" "compat block" "$out"
(cd "$T/c" && bash .claude/regen-harness.sh >/dev/null 2>&1)
out=$(verify "$T/c"); check "4 verify-harness exits 0" 0 $?

[ "$fail" -eq 0 ] && echo "all harness-compat-guard checks passed"
exit "$fail"
