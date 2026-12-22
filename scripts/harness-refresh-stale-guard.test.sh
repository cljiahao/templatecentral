#!/usr/bin/env bash
# Behavioural test for the superseded-file rule of skills/migrate/general/harness-refresh.sh:
# a stale user-prompt-guard.js is removed only when it is a shipped version, and kept and reported in every other case.
# Every case prints its own line; the mutation cases prove the checks fail when the rule is weakened.
set -u
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/stalegtest.XXXXXX") || exit 1
trap '[ -d "$T" ] && chmod -R u+rwx "$T" 2>/dev/null; [ -d "$T" ] && rm -rf "$T"' EXIT
PLUG="$T/plugin"
mkdir -p "$PLUG/skills/migrate" "$PLUG/skills/scaffold"
cp -R "$ROOT/skills/migrate/general" "$PLUG/skills/migrate/general"
cp -R "$ROOT/skills/scaffold/shared" "$PLUG/skills/scaffold/shared"
cp -R "$ROOT/.claude-plugin" "$PLUG/.claude-plugin"
# the refresh wires .prettierignore from the stack template: a project seeded without one gets the stack file
mkdir -p "$PLUG/skills/scaffold/nextjs/template" && cp "$ROOT/skills/scaffold/nextjs/template/.prettierignore" "$PLUG/skills/scaffold/nextjs/template/.prettierignore" && cp "$ROOT/skills/scaffold/nextjs/template/package.json" "$ROOT/skills/scaffold/nextjs/template/pnpm-workspace.yaml" "$PLUG/skills/scaffold/nextjs/template/" && mkdir -p "$PLUG/skills/scaffold/nextjs/template/scripts" && cp "$ROOT/skills/scaffold/nextjs/template/scripts/check-route-logging.mjs" "$PLUG/skills/scaffold/nextjs/template/scripts/"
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

# The two bodies the plugin ever shipped as user-prompt-guard.js, rebuilt from release tags: the fenced block under the file name.
# BODY is v4.5.0..v5.8.0, BODY2 is v5.9.0 (adds credential-URL detection).
SHIPPED_SHA=$(awk -F '\t' '$2 == ".claude/hooks/user-prompt-guard.js" { print $1; exit }' "$LIST")
SHIPPED_SHA2=$(awk -F '\t' '$2 == ".claude/hooks/user-prompt-guard.js" { n++; if (n == 2) { print $1; exit } }' "$LIST")
BODY="$T/shipped-guard.js"
BODY2="$T/shipped-guard-v590.js"
tagbody() { (cd "$ROOT" && git show "$1:skills/scaffold/shared/harness-kit.md" 2>/dev/null) | awk '/user-prompt-guard\.js`\*\*/{m=1;next} m==1&&/^```/{m=2;next} m==2&&/^```/{exit} m==2{print}'; }
tagbody v5.8.0 >"$BODY"
tagbody v5.9.0 >"$BODY2"
if [ "$(sha "$BODY")" != "$SHIPPED_SHA" ] || [ "$(sha "$BODY2")" != "$SHIPPED_SHA2" ]; then
  if [ "${CI:-}" = true ]; then echo "FAIL the shipped bodies cannot be rebuilt from the release tags (shallow clone?); the CI job must fetch tags"; exit 1; fi
  # A local checkout without the tags: the list rows are checked against stand-ins only.
  echo "note: the shipped bodies cannot be rebuilt from the release tags here; using stand-ins"
  printf '#!/usr/bin/env node\nprocess.exit(0)\n' >"$BODY"
  printf '#!/usr/bin/env node\nprocess.exit(1)\n' >"$BODY2"
  printf '%s\t%s\t%s\t%s\n' "$(sha "$BODY")" "$OLD" "$NEW" "test" "$(sha "$BODY2")" "$OLD" "$NEW" "test" >>"$LIST"
  SHIPPED_SHA=$(sha "$BODY"); SHIPPED_SHA2=$(sha "$BODY2")
fi

# cx_stub <dir>: stands in for an INSTALL of eslint or ruff, which these fixtures do not have (the live check of --apply fails closed without the tool). The stub's verdict is fixed (the probe is always refused), so a complexity item passing here proves nothing about any config; this suite tests only the superseded-file rule, not the complexity verdict. The real verdict on each stack's scaffolded config is tested with the real tools in the real-tool test next to the complexity check's offline test. Both stubs are untracked.
cx_stub() {
  if [ -f "$1/package.json" ]; then
    mkdir -p "$1/node_modules/eslint"; [ -f "$1/eslint.config.mjs" ] || printf 'export default [];\n' >"$1/eslint.config.mjs"
    printf 'class ESLint { async isPathIgnored() { return false; } async lintText() { return [{ messages: [{ ruleId: "sonarjs/cognitive-complexity", severity: 2, line: 99999 }] }]; } }\nmodule.exports = { ESLint };\n' >"$1/node_modules/eslint/index.js"
  else
    mkdir -p "$1/.venv/bin"
    cat >"$1/.venv/bin/ruff" <<'STUB'
#!/bin/sh
case "$*" in *--show-files*) for a in "$@"; do case "$a" in -*|check) ;; *) echo "$PWD/$a" ;; esac; done; exit 0 ;; esac
cat >/dev/null
echo '[{"code": "C901", "location": {"row": 99999}}]'
STUB
    chmod +x "$1/.venv/bin/ruff"; echo .venv >>"$1/.git/info/exclude"
  fi
}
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
    nextjs)
      # the live check needs the check and test:ci scripts and the coverage provider of the real template
      node -e 'const t=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));const d=t.devDependencies;process.stdout.write(JSON.stringify({dependencies:{},scripts:{check:t.scripts.check,"test:ci":t.scripts["test:ci"],prepare:t.scripts.prepare},devDependencies:{"@vitest/coverage-v8":d["@vitest/coverage-v8"],jscpd:d.jscpd,lefthook:d.lefthook,prettier:d.prettier,knip:d.knip}})+"\n")' "$ROOT/skills/scaffold/nextjs/template/package.json" >"$d/package.json"
      cp "$ROOT/skills/scaffold/nextjs/template/eslint.config.mjs" "$ROOT/skills/scaffold/nextjs/template/knip.jsonc" "$d/"
      echo 'export default {}' >"$d/next.config.ts" ;;
    fastapi) echo 'fastapi' >"$d/requirements.txt" ;;
  esac
  TC_STACK=$s TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s manifest"; fail=1; return 1; }
  # the live check of a refresh needs a git project with the git hooks and a formatter in place, as in a real one
  (cd "$d" && python3 -c "import json;[print(v['path']) for v in json.load(open('.claude/harness.json'))['seeded_files'].values()]" | while IFS= read -r p; do
    mkdir -p ".claude/.harness-base/$(dirname "$p")"; cp "$p" ".claude/.harness-base/$p"; done
    git init -q -b main \
    && { [ ! -f package.json ] || { mkdir -p node_modules/.bin && printf '#!/bin/sh\nexit 0\n' >node_modules/.bin/prettier && chmod +x node_modules/.bin/prettier && echo node_modules >>.git/info/exclude; }; } \
    && printf '#!/bin/sh\nlefthook run pre-commit\n' >.git/hooks/pre-commit && printf '#!/bin/sh\nlefthook run commit-msg\n' >.git/hooks/commit-msg \
    && printf '#!/bin/sh\nlefthook run pre-push\n' >.git/hooks/pre-push && chmod +x .git/hooks/pre-commit .git/hooks/commit-msg .git/hooks/pre-push \
    && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm seed) >/dev/null 2>&1 || { echo "FAIL seed $s git"; fail=1; return 1; }
  cx_stub "$d"
}
# older <dir> [body]: the project as an older release left it: the old guard file on disk and recorded as seeded, settings wiring the new guard
older() {
  local d=$1 body=${2:-$BODY}
  cp "$body" "$d/$OLD"
  chmod 644 "$d/$OLD"
  mkdir -p "$d/.claude/.harness-base/.claude/hooks" && cp "$d/$OLD" "$d/.claude/.harness-base/$OLD"
  python3 - "$d/.claude/harness.json" "$(sha "$d/$OLD")" <<'PY'
import re, sys
p, h = sys.argv[1], sys.argv[2]
t = open(p).read()
entry = '    "%s": { "origin_hash": "%s", "path": "%s" },\n' % (".claude/hooks/user-prompt-guard.js", h, ".claude/hooks/user-prompt-guard.js")
i = t.index('"seeded_files": {\n') + len('"seeded_files": {\n')
open(p, "w").write(t[:i] + entry + t[i:])
PY
}
# seeding is slow: seed each stack once, copy it per fixture
fix() {
  local s=${2:-nextjs}
  if [ ! -d "$T/seed-$s" ]; then seed "$T/seed-$s" "$s" || return 1; fi
  cp -R "$T/seed-$s" "$T/$1" && older "$T/$1" "${3:-$BODY}"
}
treehash() { (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf '%s L %s\n' "$f" "$(readlink "$f")"; else printf '%s %s\n' "$f" "$(sha "$f")"; fi; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }
recorded() { grep -c '"path": "'"$OLD"'"' "$1/.claude/harness.json"; }

echo "-- reproduction: which guard the seeded settings wire"
fix base1 || exit 1
contains "next.js settings wire the .cjs guard through node" "\"command\": \"node\", \"args\": [\"\${CLAUDE_PROJECT_DIR}/.claude/hooks/user-prompt-guard.cjs\"]" "$(cat "$T/base1/.claude/settings.json")"
absent "next.js settings do not wire the .js guard" "user-prompt-guard.js" "$(cat "$T/base1/.claude/settings.json")"
fix basepy fastapi
contains "fastapi settings wire the .py guard through python3" "\"command\": \"python3\", \"args\": [\"\${CLAUDE_PROJECT_DIR}/.claude/hooks/user-prompt-guard.py\"]" "$(cat "$T/basepy/.claude/settings.json")"

echo "-- control: a clean project has nothing superseded"
fix clean >/dev/null; rm -f "$T/clean/$OLD"; python3 - "$T/clean/.claude/harness.json" <<'PY'
import sys
p = sys.argv[1]
t = open(p).read().split("\n")
open(p, "w").write("\n".join(l for l in t if "user-prompt-guard.js" not in l))
PY
out=$(run "$SCRIPT" "$T/clean"); rc=$?
check "clean dry run exits 0" 0 $rc
absent "clean dry run: no superseded line" "superseded files" "$out"
cp -R "$T/clean" "$T/clean-before"
out=$(run "$SCRIPT" "$T/clean" --apply)
absent "clean apply: nothing removed" "removed " "$out"
absent "clean apply: no stale file reported" "NEEDS YOU: $OLD" "$out"
# the first adopt-route apply records the one "applied" line in the manifest; nothing else changes, and a second apply changes no byte
check "clean apply: only the manifest changed" "Files $T/clean-before/.claude/harness.json and $T/clean/.claude/harness.json differ" "$(diff -rq -x .git "$T/clean-before" "$T/clean")"
h1=$(treehash "$T/clean")
out=$(run "$SCRIPT" "$T/clean" --apply --allow-dirty)
check "clean apply: a second apply leaves the tree unchanged" "$h1" "$(treehash "$T/clean")"

echo "-- known shipped file is removed and the .cjs guard runs"
STARTED=$(date +%s)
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

echo "-- the v5.9.0 body (second shipped version) is removed with exactly one removal line"
fix rm2 nextjs "$BODY2"
out=$(run "$SCRIPT" "$T/rm2" --apply); rc=$?
check "v5.9.0 body: exits 0" 0 $rc
check "v5.9.0 body: removed" no "$(exists "$T/rm2/$OLD")"
check "v5.9.0 body: exactly one removed line" 1 "$(printf '%s\n' "$out" | grep -c '^removed  ')"
absent "v5.9.0 body: nothing left for the owner" "NEEDS YOU" "$out"

echo "-- two list rows for one path give one removal, not a kept-after-removal failure"
cp "$LIST" "$T/list.bak"
DUPROW=$(awk -F '\t' '$2 == ".claude/hooks/user-prompt-guard.js" { print; exit }' "$LIST")
printf '%s\n' "$DUPROW" >>"$LIST"
fix dup1 nextjs "$BODY"
out=$(run "$SCRIPT" "$T/dup1" --apply); rc=$?
check "duplicate rows: exits 0" 0 $rc
check "duplicate rows: exactly one removed line" 1 "$(printf '%s\n' "$out" | grep -c '^removed  ')"
absent "duplicate rows: no proof-changed line" "no longer holds" "$out"
check "duplicate rows: the file is gone" no "$(exists "$T/dup1/$OLD")"
cp "$T/list.bak" "$LIST"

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
contains "modified: the exit line says it is kept for the owner" "1 file(s) kept for you to settle" "$out"
absent "modified: the exit line does not call it a merge" "wait for a merge" "$out"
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
# shellcheck disable=SC2016 # the sed expressions are literal text for sed
mutate no-hash-proof -e 's/^    if \[ "\$origin_ok" -eq 0 \] \&\& ! awk -F/    if false \&\& ! awk -F/' -e 's/^    awk -F .*SUPERSEDED" || return 1$/    true/'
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
# Dropping the once-per-path dedupe must fail the two-rows case.
mutate_dedupe() {
  local m="$PLUG/skills/migrate/general/mut-dedupe.sh" out rc
  sed -e 's/^    case ..stale_paths.NL. in .*continue ;; esac$/    :/' "$SCRIPT" >"$m"
  if cmp -s "$SCRIPT" "$m"; then echo "FAIL mutation no-dedupe: the edit did not apply"; fail=1; return; fi
  cp "$LIST" "$T/list.bak"; printf '%s\n' "$DUPROW" >>"$LIST"
  fix mu-d
  out=$(run "$m" "$T/mu-d" --apply); rc=$?
  cp "$T/list.bak" "$LIST"
  if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q 'no longer holds'; then echo "ok   mutation no-dedupe is caught"; else echo "FAIL mutation no-dedupe: the two-rows case still passes (rc=$rc)"; fail=1; fi
}
mutate_dedupe

echo "done in $(( $(date +%s) - STARTED ))s"
exit $fail
