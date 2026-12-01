#!/usr/bin/env bash
# Behavioural test for the superseded-file rule of skills/migrate/general/harness-refresh.sh:
# a stale user-prompt-guard.js is removed only when it is a shipped version, and kept and reported in every other case.
# Every case prints its own line; the mutation cases prove the checks fail when the rule is weakened.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/stalegtest.XXXXXX") || exit 1
trap '[ -d "$T" ] && chmod -R u+rwx "$T" 2>/dev/null; [ -d "$T" ] && rm -rf "$T"' EXIT
PLUG="$T/plugin"
mkdir -p "$PLUG/skills/migrate" "$PLUG/skills/scaffold"
cp -R "$ROOT/skills/migrate/general" "$PLUG/skills/migrate/general"
cp -R "$ROOT/skills/scaffold/shared" "$PLUG/skills/scaffold/shared"
cp -R "$ROOT/.claude-plugin" "$PLUG/.claude-plugin"
SCRIPT="$PLUG/skills/migrate/general/harness-refresh.sh"
LIST="$PLUG/skills/migrate/general/superseded-seeded.txt"
OLD=.claude/hooks/user-prompt-guard.js
NEW=.claude/hooks/user-prompt-guard.cjs
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output"; fail=1 ;; *) echo "ok   $1" ;; esac; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
exists() { if [ -e "$1" ] || [ -L "$1" ]; then echo yes; else echo no; fi; }

mkdir -p "$T/bin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
mkdir -p "$T/nodebin" && ln -s "$(command -v node)" "$T/nodebin/node"
RUNPATH="$T/bin:$T/nodebin:/usr/bin:/bin"
run() { local s=$1 d=$2; shift 2; PATH="$RUNPATH" bash "$s" "$d" --allow-dirty "$@" 2>&1; }

# The one body the plugin ever shipped as user-prompt-guard.js: the code block of the stack guides and the harness kit, as the first column of the list.
SHIPPED_SHA=$(awk -F '\t' '$2 == ".claude/hooks/user-prompt-guard.js" { print $1; exit }' "$LIST")
BODY="$T/shipped-guard.js"
(cd "$ROOT" && git show afeeff94:skills/scaffold/nextjs/source-files.md 2>/dev/null) | awk '/user-prompt-guard.js`\*\*/{m=1;next} m==1&&/^```/{m=2;next} m==2&&/^```/{exit} m==2{print}' >"$BODY"
if [ "$(sha "$BODY")" != "$SHIPPED_SHA" ]; then
  # A shallow checkout has no old history: the list row is then checked against its own file only.
  echo "note: the shipped body cannot be rebuilt from git history here; using a stand-in for the hash"
  printf '#!/usr/bin/env node\nprocess.exit(0)\n' >"$BODY"
  printf '%s\t%s\t%s\t%s\n' "$(sha "$BODY")" "$OLD" "$NEW" "test" >>"$LIST"
fi

# seed <dir> <stack>: a seeded project with its records, no git (the runs pass --allow-dirty)
seed() {
  local d=$1 s=$2 part
  mkdir -p "$d"
  for part in base stack agents settings late; do
    TC_STACK=$s TC_PART=$part bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s part $part"; fail=1; return 1; }
  done
  TC_STACK=$s TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s ci"; fail=1; return 1; }
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  case "$s" in
    nextjs) echo '{}' >"$d/package.json"; echo 'export default {}' >"$d/next.config.ts" ;;
    fastapi) echo 'fastapi' >"$d/requirements.txt" ;;
  esac
  TC_STACK=$s TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s manifest"; fail=1; return 1; }
}
# older <dir> [body]: the project as an older release left it: the old guard file on disk and recorded as seeded, settings wiring the new guard
older() {
  local d=$1 body=${2:-$BODY}
  cp "$body" "$d/$OLD"
  chmod 644 "$d/$OLD"
  python3 - "$d/.claude/harness.json" "$(sha "$d/$OLD")" <<'PY'
import re, sys
p, h = sys.argv[1], sys.argv[2]
t = open(p).read()
entry = '    "%s": { "origin_hash": "%s", "path": "%s" },\n' % (".claude/hooks/user-prompt-guard.js", h, ".claude/hooks/user-prompt-guard.js")
i = t.index('"seeded_files": {\n') + len('"seeded_files": {\n')
open(p, "w").write(t[:i] + entry + t[i:])
PY
}
fix() { seed "$T/$1" "${2:-nextjs}" && older "$T/$1" "${3:-$BODY}"; }
treehash() { (cd "$1" && find . \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf '%s L %s\n' "$f" "$(readlink "$f")"; else printf '%s %s\n' "$f" "$(sha "$f")"; fi; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }
recorded() { grep -c '"path": "'"$OLD"'"' "$1/.claude/harness.json"; }

echo "-- reproduction: which guard the seeded settings wire"
fix base1 || exit 1
contains "next.js settings wire the .cjs guard through node" "\"command\": \"node\", \"args\": [\"\${CLAUDE_PROJECT_DIR}/.claude/hooks/user-prompt-guard.cjs\"]" "$(cat "$T/base1/.claude/settings.json")"
absent "next.js settings do not wire the .js guard" "user-prompt-guard.js" "$(cat "$T/base1/.claude/settings.json")"
seed "$T/basepy" fastapi
contains "fastapi settings wire the .py guard through python3" "\"command\": \"python3\", \"args\": [\"\${CLAUDE_PROJECT_DIR}/.claude/hooks/user-prompt-guard.py\"]" "$(cat "$T/basepy/.claude/settings.json")"

echo "-- control: a clean project has nothing superseded"
seed "$T/clean" nextjs
h0=$(treehash "$T/clean")
out=$(run "$SCRIPT" "$T/clean"); rc=$?
check "clean dry run exits 0" 0 $rc
absent "clean dry run: no superseded line" "superseded files" "$out"
out=$(run "$SCRIPT" "$T/clean" --apply)
absent "clean apply: nothing removed" "removed " "$out"
absent "clean apply: no stale file reported" "NEEDS YOU: $OLD" "$out"
check "clean apply: tree unchanged" "$h0" "$(treehash "$T/clean")"

echo "-- known shipped file is removed and the .cjs guard runs"
fix rm1
h1=$(sha "$T/rm1/$NEW")
out=$(run "$SCRIPT" "$T/rm1"); rc=$?
check "dry run: exits 0 when only a removal is planned" 0 $rc
contains "dry run: names the file as STALE" "STALE" "$out"
contains "dry run: count line" "superseded files: 1 to remove, 0 kept" "$out"
check "dry run: the file is still there" yes "$(exists "$T/rm1/$OLD")"
out=$(run "$SCRIPT" "$T/rm1" --apply)
contains "apply: reports the removal" "removed  $OLD" "$out"
check "apply: the stale file is gone" no "$(exists "$T/rm1/$OLD")"
check "apply: its harness.json entry is gone" 0 "$(recorded "$T/rm1")"
check "apply: harness.json is still valid JSON" ok "$(python3 -c "import json;json.load(open('$T/rm1/.claude/harness.json'));print('ok')")"
check "apply: the .cjs guard is untouched" "$h1" "$(sha "$T/rm1/$NEW")"
printf '{"prompt":"my key is AKIAIOSFODNN7EXAMPLE"}' | (cd "$T/rm1" && PATH="$RUNPATH" node "$NEW" >/dev/null 2>&1); check "apply: the .cjs guard still blocks a credential (exit 2)" 2 $?
out=$(cd "$T/rm1" && PATH="$RUNPATH" bash .claude/verify-harness.sh 2>&1)
absent "apply: verify-harness does not call the removed file missing" "MISSING:  $OLD" "$out"
out=$(run "$SCRIPT" "$T/rm1" --apply)
absent "second apply: nothing left to remove" "removed " "$out"
absent "second apply: nothing reported" "NEEDS YOU: $OLD" "$out"
check "second apply: the file stays gone" no "$(exists "$T/rm1/$OLD")"

echo "-- other content is project content: kept and reported"
printf '// my own check\nprocess.exit(0)\n' >"$T/mine.js"
fix mod1 nextjs "$T/mine.js"
hm=$(sha "$T/mod1/$OLD")
out=$(run "$SCRIPT" "$T/mod1" --apply)
check "modified: the file is kept" yes "$(exists "$T/mod1/$OLD")"
check "modified: its bytes are unchanged" "$hm" "$(sha "$T/mod1/$OLD")"
check "modified: its record is kept" 1 "$(recorded "$T/mod1")"
contains "modified: reported with the human step" "NEEDS YOU: $OLD" "$out"
contains "modified: names the local hooks folder" ".claude/hooks/local/" "$out"
absent "modified: never reported as removed" "removed  $OLD" "$out"
run "$SCRIPT" "$T/mod1" >/dev/null; rc=$?
check "modified: the dry run exits 1" 1 $rc
cat "$BODY" >"$T/body-plus.js"; printf '\n' >>"$T/body-plus.js"
fix mod2 nextjs "$T/body-plus.js"
out=$(run "$SCRIPT" "$T/mod2" --apply)
check "a shipped body plus one newline is kept" yes "$(exists "$T/mod2/$OLD")"
head -c -1 "$BODY" >"$T/body-minus.js" 2>/dev/null || sed '$d' "$BODY" >"$T/body-minus.js"
fix mod3 nextjs "$T/body-minus.js"
out=$(run "$SCRIPT" "$T/mod3" --apply)
check "a shipped body missing its last byte is kept" yes "$(exists "$T/mod3/$OLD")"

echo "-- the same shipped body under another name is not touched"
fix oth1
cp "$BODY" "$T/oth1/.claude/hooks/other.js"
out=$(run "$SCRIPT" "$T/oth1" --apply)
check "another name: kept" yes "$(exists "$T/oth1/.claude/hooks/other.js")"

echo "-- symlink"
fix sym1
rm -f "$T/sym1/$OLD"; printf 'outside\n' >"$T/outside.txt"; ln -s "$T/outside.txt" "$T/sym1/$OLD"
out=$(run "$SCRIPT" "$T/sym1" --apply)
check "symlink: the link is kept" yes "$(exists "$T/sym1/$OLD")"
check "symlink: its target is untouched" "outside" "$(tr -d '\n' <"$T/outside.txt")"
contains "symlink: reported" "NEEDS YOU: $OLD" "$out"
fix sym2
rm -f "$T/sym2/$OLD"; ln -s "$BODY" "$T/sym2/$OLD"
out=$(run "$SCRIPT" "$T/sym2" --apply)
check "symlink to a shipped body: still kept (the link is not the file)" yes "$(exists "$T/sym2/$OLD")"
check "symlink to a shipped body: the target is untouched" "$SHIPPED_SHA" "$(sha "$BODY")"
fix sym3
mv "$T/sym3/.claude/hooks" "$T/sym3/hooks-real"; ln -s ../hooks-real "$T/sym3/.claude/hooks"
out=$(run "$SCRIPT" "$T/sym3" --apply)
check "symlinked hooks folder: the real file is kept" yes "$(exists "$T/sym3/hooks-real/user-prompt-guard.js")"

echo "-- unreadable file fails closed"
if [ "$(id -u)" -ne 0 ]; then
  fix unr1
  chmod 000 "$T/unr1/$OLD"
  out=$(run "$SCRIPT" "$T/unr1" --apply)
  check "unreadable: the file is kept" yes "$(exists "$T/unr1/$OLD")"
  contains "unreadable: reported" "cannot be read" "$out"
  chmod 644 "$T/unr1/$OLD"
else
  echo "skip unreadable file (running as root)"
fi

echo "-- settings still wired to the .js"
fix wire1
sed 's#user-prompt-guard.cjs#user-prompt-guard.js#' "$T/wire1/.claude/settings.json" >"$T/w.json" && cp "$T/w.json" "$T/wire1/.claude/settings.json"
out=$(run "$SCRIPT" "$T/wire1" --apply)
check "wired to the .js: the file is kept" yes "$(exists "$T/wire1/$OLD")"
contains "wired to the .js: the step names the merge helper" "harness-merge.sh" "$out"
contains "wired to the .js: the step names the entry to delete" "delete the hook entry that names user-prompt-guard.js" "$out"
fix wire2
printf '{"hooks":{"UserPromptSubmit":[{"hooks":[{"type":"command","command":"node .claude/hooks/user-prompt-guard.js"}]}]}}\n' >"$T/wire2/.claude/settings.local.json"
out=$(run "$SCRIPT" "$T/wire2" --apply)
check "wired in settings.local.json: the file is kept" yes "$(exists "$T/wire2/$OLD")"
if [ "$(id -u)" -ne 0 ]; then
  fix wire3
  chmod 000 "$T/wire3/.claude/settings.json"
  out=$(run "$SCRIPT" "$T/wire3" --apply)
  check "settings unreadable: the file is kept" yes "$(exists "$T/wire3/$OLD")"
  chmod 644 "$T/wire3/.claude/settings.json"
fi

echo "-- the replacement guard must be in place"
fix rep1
printf '// project edit\n' >>"$T/rep1/$NEW"
out=$(run "$SCRIPT" "$T/rep1" --apply)
check "the .cjs guard is edited: the old file is kept" yes "$(exists "$T/rep1/$OLD")"
contains "the .cjs guard is edited: the step says to merge it first" "merge $NEW first" "$out"

echo "-- not a TypeScript project, and no list"
fix py1 fastapi
out=$(run "$SCRIPT" "$T/py1" --apply)
check "fastapi: the .js file is not in scope and stays" yes "$(exists "$T/py1/$OLD")"
absent "fastapi: no superseded line" "superseded files" "$out"
fix nolist1
mv "$LIST" "$T/list.bak"
out=$(run "$SCRIPT" "$T/nolist1" --apply)
check "no list file: nothing is removed" yes "$(exists "$T/nolist1/$OLD")"
mv "$T/list.bak" "$LIST"
fix nolist2
printf '# only a comment\n' >"$LIST.empty"; cp "$LIST" "$T/list.bak"; cp "$LIST.empty" "$LIST"
out=$(run "$SCRIPT" "$T/nolist2" --apply)
check "empty list: nothing is removed" yes "$(exists "$T/nolist2/$OLD")"
cp "$T/list.bak" "$LIST"

echo "-- mutations: each weakened script must fail the matching check"
mutate() { # name, sed args; the mutated script is checked against the removal and the keep scenarios
  local name=$1 m="$PLUG/skills/migrate/general/mut-$1.sh" bad=0
  shift
  sed "$@" "$SCRIPT" >"$m"
  if cmp -s "$SCRIPT" "$m"; then echo "FAIL mutation $name: the edit did not apply"; fail=1; return; fi
  fix "mu-$name-a"; fix "mu-$name-b" nextjs "$T/mine.js"
  run "$m" "$T/mu-$name-a" --apply >/dev/null; run "$m" "$T/mu-$name-b" --apply >/dev/null
  [ "$(exists "$T/mu-$name-a/$OLD")" = no ] || bad=1
  [ "$(exists "$T/mu-$name-b/$OLD")" = yes ] || bad=1
  if [ "$bad" -eq 1 ]; then echo "ok   mutation $name is caught"; else echo "FAIL mutation $name: the checks still pass"; fail=1; fi
}
# Dropping the hash proof (detection and re-check) must remove a project's own file, so the keep case must fail.
mutate no-hash-proof -e 's/^    if ! awk -F/    if false \&\& ! awk -F/' -e 's/^  awk -F .*SUPERSEDED" || return 1$/  true/'
# Dropping the settings check must remove a file settings still wires.
mutate_wired() {
  local m="$PLUG/skills/migrate/general/mut-wired.sh"
  sed -e 's/^stale_wired() {$/stale_wired() { return 1/' "$SCRIPT" >"$m"
  if cmp -s "$SCRIPT" "$m"; then echo "FAIL mutation no-wired-check: the edit did not apply"; fail=1; return; fi
  fix mu-w
  sed 's#user-prompt-guard.cjs#user-prompt-guard.js#' "$T/mu-w/.claude/settings.json" >"$T/w2.json" && cp "$T/w2.json" "$T/mu-w/.claude/settings.json"
  run "$m" "$T/mu-w" --apply >/dev/null
  if [ "$(exists "$T/mu-w/$OLD")" = no ]; then echo "ok   mutation no-wired-check is caught"; else echo "FAIL mutation no-wired-check: the file survived"; fail=1; fi
}
mutate_wired

exit $fail
