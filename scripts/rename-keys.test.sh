#!/usr/bin/env bash
# scripts/rename-keys.test.sh — the three names written into users' projects that move to protostar: the manifest version key, git config <name>.base and line 1 of .claude/gate-baseline.txt.
# Usage: bash scripts/rename-keys.test.sh   (needs the v8.1.0 tag: git fetch --tags)
# Threat model: a project change that weakens a gate by using the two names against each other. Probe numbers follow the probe list in the PR body.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TPL="$REPO_ROOT/skills/scaffold/shared/template"
OLD_REL=v8.1.0
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "rename-keys.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
declare -F check > /dev/null || { echo "rename-keys.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }
lacks() { if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] is in [$2]"; fi; }
git -C "$REPO_ROOT" rev-parse --verify --quiet "$OLD_REL^{commit}" > /dev/null || { echo "rename-keys.test: tag $OLD_REL not found; fetch full history and tags (CI: fetch-depth 0 and fetch-tags true; locally: git fetch --tags)" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/rename-keys.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null TC_REFRESH_SKIP_BUILD_CHECK=1
unset CI TF_BUILD GITHUB_ACTIONS BASE_REF GITHUB_BASE_REF SYSTEM_PULLREQUEST_TARGETBRANCH GATE_BASE LABELS

NEW_HDR='# protostar gate baseline v3'
OLD_HDR='# templatecentral gate baseline v3'

# ---- 1-4 the version reader ----
ver() { OUT=$(bash -c '. "$1/scripts/lib.sh" && manifest_version "$2"' _ "$TPL" "$1" 2>&1); EC=$?; }
n() { printf '"protostar_version": "%s",\n' "$1"; }
o() { printf '"templatecentral_version": "%s",\n' "$1"; }
ver "$(n 9.0.0)"; check "0 9.0.0" "$EC $OUT" "one new key is read"
ver "$(o 8.1.0)"; check "0 8.1.0" "$EC $OUT" "one old key is read"
ver "$(n 9.0.0; o 9.0.0)"; check "0 9.0.0" "$EC $OUT" "one of each, same value, is read"
ver "$(n 9.0.0; o 8.1.0)"; check 1 "$EC" "probe 1: different values are refused"
has "which differ" "$OUT" "probe 1: the cause is named"
ver "$(n 9.0.0; n 9.0.0)"; check 1 "$EC" "probe 2: the new key twice is refused"
has "twice" "$OUT" "probe 2: the cause is named (new)"
ver "$(o 8.1.0; o 9.0.0)"; check 1 "$EC" "probe 2: the old key twice is refused"
has "twice" "$OUT" "probe 2: the cause is named (old)"
ver '"stack": "nextjs",'; check 1 "$EC" "probe 4: neither key is refused"
has "neither" "$OUT" "probe 4: the cause is named"

# ---- 7 the git key: every caller ----
D="$T/callers"
mkdir -p "$D/scripts" "$D/.claude" "$D/src" "$D/changelog.d"
cp "$TPL"/scripts/*.sh "$D/scripts/"
(cd "$D" && git init -q -b main . && echo x > src/a.ts && git add -A && git commit -q -m base && git update-ref refs/remotes/origin/main HEAD && git update-ref refs/remotes/origin/develop HEAD)
# Test code far over the budget, so test-budget.sh goes on to its day-two base lookup.
(cd "$D" && mkdir -p tests && seq 1 10 | sed 's/^/const s/' > src/a.ts && seq 1 200 | sed 's/^/const t/' > tests/a.test.ts && printf -- '- fixed\n' > changelog.d/x.fixed.md && git add -A && git commit -q -m work)
keys() { # keys <new|-> <old|->
  git -C "$D" config --local --unset-all protostar.base 2> /dev/null
  git -C "$D" config --local --unset-all templatecentral.base 2> /dev/null
  [ "$1" = - ] || git -C "$D" config --local protostar.base "$1"
  [ "$2" = - ] || git -C "$D" config --local templatecentral.base "$2"
}
base() { OUT=$(cd "$D" && bash -c '. scripts/lib.sh && resolve_base' 2>&1); EC=$?; }
keys - origin/develop; base; check "0 origin/develop" "$EC $OUT" "probe 7: the old key alone works"
keys origin/develop -; base; check "0 origin/develop" "$EC $OUT" "probe 7: the new key alone works"
keys origin/develop origin/develop; base; check "0 origin/develop" "$EC $OUT" "probe 7: both, same value, work"
keys origin/develop origin/main; base; check 1 "$EC" "probe 7: different values are refused"
has "name different bases" "$OUT" "probe 7: the cause is named"
keys origin/nope origin/develop; base; check 1 "$EC" "probe 7: an unusable new key beside a usable old one is refused"
lacks "origin/develop"$'\n' "$OUT"$'\n' "probe 7: no silent fallback to the old key"
for c in check-change-size check-comments check-contract check-harness-base check-red-on-base test-budget; do
  a=''; [ "$c" != check-red-on-base ] || a=ts
  keys origin/develop origin/main
  OUT=$(cd "$D" && bash "scripts/$c.sh" $a 2>&1)
  has "name different bases" "$OUT" "probe 7: $c refuses two different keys"
  keys origin/nope -
  OUT=$(cd "$D" && bash "scripts/$c.sh" $a 2>&1)
  has "protostar.base (or the older templatecentral.base) 'origin/nope'" "$OUT" "probe 7: $c reads the new key and stops on an unusable one"
  has "names no usable base" "$OUT" "probe 7: $c does not fall back to another base"
done

# ---- fixtures for 3, 5, 6 ----
SEEDED="lib.sh gate-ratchet.sh gate-baseline.sh check-change-size.sh seeded-diff.sh check-workarounds.sh"
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }
# put_seeded <dir> <version key lines>: the seeded scripts with a manifest that holds them.
put_seeded() {
  local d=$1 f sep=''
  mkdir -p "$d/scripts" "$d/.claude" "$d/src"
  : > "$d/.claude/seeded-paths.txt"
  {
    printf '{\n%s\n  "stack": "nextjs",\n  "route": "adopt",\n  "seeded_files": {\n' "$2"
    for f in $SEEDED; do
      cp "$TPL/scripts/$f" "$d/scripts/$f"
      printf 'scripts/%s\n' "$f" >> "$d/.claude/seeded-paths.txt"
      printf '%s    "scripts/%s": { "origin_hash": "%s", "path": "scripts/%s" }' "$sep" "$f" "$(sha "$d/scripts/$f")" "$f"
      sep=$',\n'
    done
    printf '\n  }\n}\n'
  } > "$d/.claude/harness.json"
}
# repo <name> <base: empty|harness> [base baseline]: origin/main holds a README, or the harness with that baseline; branch work starts there. Sets D.
repo() {
  D="$T/$1"
  mkdir -p "$D"
  (cd "$D" && git init -q -b main . && echo base > README.md)
  if [ "$2" = harness ]; then
    put_seeded "$D" "$(o 9.9.9)"
    [ -z "${3:-}" ] || printf '%s' "$3" > "$D/.claude/gate-baseline.txt"
  fi
  (cd "$D" && git add -A && git commit -q -m base && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
}
commit_all() { (cd "$D" && git add -A && git commit -q -m c); }
rat() { OUT=$(cd "$D" && bash scripts/gate-ratchet.sh origin/main 2>&1); EC=$?; }

# 3 the refresh path of the adoption check: a high new version cannot hide beside a low old one.
grant() { OUT=$(cd "$D" && bash -c '. scripts/lib.sh && adoption_bootstrap "$(git rev-parse origin/main)" .' 2>&1); EC=$?; }
repo g1 harness
put_seeded "$D" "$(n 99.0.0; o 99.0.0)"; commit_all
grant; check 0 "$EC" "probe 3 control: both keys on a newer version are granted ($OUT)"
repo g2 harness
put_seeded "$D" "$(n 99.0.0; o 1.0.0)"; commit_all
grant; check 1 "$EC" "probe 3: a high new key beside a low old key is refused"
has "which differ" "$OUT" "probe 3: the cause is named"

# 5 the first line of a baseline: only the two exact lines.
bad_header() { # bad_header <name> <file content> <what>
  repo "$1" empty
  put_seeded "$D" "$(n 9.9.9)"
  printf '%s' "$2" > "$D/.claude/gate-baseline.txt"
  commit_all
  OUT=$(cd "$D" && bash scripts/gate-baseline.sh validate 2>&1); EC=$?
  check 1 "$EC" "probe 5: validate refuses $3 ($OUT)"
  rat
  check 1 "$([ "$EC" -ne 0 ] && echo 1 || echo 0)" "probe 5: the ratchet refuses $3 ($OUT)"
}
bad_header h1 $'# other gate baseline v3\nlint\tsrc/a.ts\t1\n' "an unknown first line"
bad_header h2 "$NEW_HDR"$' extra\nlint\tsrc/a.ts\t1\n' "the new line with trailing text"
bad_header h3 "$NEW_HDR"$'\n'"$OLD_HDR"$'\nlint\tsrc/a.ts\t1\n' "both lines"
for h in "$NEW_HDR" "$OLD_HDR"; do
  repo "ok-${h:2:5}" empty
  put_seeded "$D" "$(n 9.9.9)"
  printf '%s\nlint\tsrc/a.ts\t1\n' "$h" > "$D/.claude/gate-baseline.txt"
  commit_all
  rat; check 0 "$EC" "probe 5 control: an adoption baseline with '$h' passes ($OUT)"
done

# 6 old line to new line.
repo m1 harness "$OLD_HDR"$'\nlint\tsrc/a.ts\t2\n'
printf '%s\nlint\tsrc/a.ts\t2\n' "$NEW_HDR" > "$D/.claude/gate-baseline.txt"; commit_all
rat; check 0 "$EC" "probe 6: the line moves with the same entries ($OUT)"
printf '%s\nlint\tsrc/a.ts\t3\n' "$NEW_HDR" > "$D/.claude/gate-baseline.txt"; commit_all
rat; check 1 "$EC" "probe 6: the line moves and an entry is raised: refused ($OUT)"

# The writer: the new line in a new file, except while the manifest has the old key; an existing line stays.
record() { (cd "$D" && printf 'src/a.ts:1:1: x\n' | bash scripts/gate-baseline.sh record lint colon --rc 1 > /dev/null 2>&1); }
repo w1 empty; put_seeded "$D" "$(n 9.9.9)"; record
check "$NEW_HDR" "$(head -n 1 "$D/.claude/gate-baseline.txt")" "a new baseline takes the new line"
repo w2 empty; put_seeded "$D" "$(o 9.9.9)"; record
check "$OLD_HDR" "$(head -n 1 "$D/.claude/gate-baseline.txt")" "a project with the old key takes the old line"
repo w3 empty; put_seeded "$D" "$(n 9.9.9)"; printf '%s\n' "$OLD_HDR" > "$D/.claude/gate-baseline.txt"; record
check "$OLD_HDR" "$(head -n 1 "$D/.claude/gate-baseline.txt")" "an existing line stays"

# ---- 8-11 the legitimate routes ----
mkdir -p "$T/old" "$T/new" "$T/next" "$T/bin" "$T/nodebin"
git -C "$REPO_ROOT" archive "$OLD_REL" skills .claude-plugin | tar -x -C "$T/old" || exit 2
# plug <dir> <version>: this checkout's plugin at a given version, with the live check stubbed.
plug() {
  cp -R "$REPO_ROOT/skills" "$REPO_ROOT/.claude-plugin" "$1/" || exit 2
  sed "s/\"version\": *\"[^\"]*\"/\"version\": \"$2\"/" "$REPO_ROOT/.claude-plugin/plugin.json" > "$1/.claude-plugin/plugin.json"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$1/skills/migrate/general/harness-live.sh"
}
plug "$T/new" 9.0.0
plug "$T/next" 9.0.1
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/$b"; chmod +x "$T/bin/$b"; done
ln -s "$(command -v node)" "$T/nodebin/node"
RP="$T/bin:$T/nodebin:/usr/bin:/bin"

# scaffold <plugin dir> <project> <stack>: the scaffold copy steps, then a seed commit with origin/main on it.
scaffold() {
  local C="$1/skills/scaffold/shared/tc-copy.sh" d=$2 s=$3 p
  mkdir -p "$d"
  local ci
  for p in base stack agents settings late ci; do
    ci=''; [ "$p" != ci ] || ci=github
    TC_STACK=$s TC_PART=$p TC_CI=$ci bash "$C" "$d" > "$d.copy.log" 2>&1 || { echo "FAIL: scaffold $s part $p: $(tail -n 3 "$d.copy.log")"; FAIL=$((FAIL + 1)); }
  done
  case "$s" in
    fastapi) printf '[project]\nname = "demo"\nversion = "0.0.0"\ndependencies = ["fastapi"]\n' > "$d/pyproject.toml" ;;
    nextjs) echo '{"dependencies":{"next":"1"}}' > "$d/package.json"; : > "$d/next.config.mjs" ;;
    nestjs) echo '{"dependencies":{"@nestjs/core":"1"}}' > "$d/package.json" ;;
    vite-react) echo '{"dependencies":{"react":"1"},"devDependencies":{"vite":"1"}}' > "$d/package.json"; : > "$d/vite.config.ts" ;;
  esac
  printf '@AGENTS.md\n' > "$d/CLAUDE.md"
  for p in manifest finish; do
    [ "$p" = manifest ] || { sed -e 's/__TC_PROJECT_TITLE__/Demo App/' -e 's/\[Fill in:[^]]*\]/Demo/g' "$d/docs/CONSTITUTION.md" > "$d.title" && cp "$d.title" "$d/docs/CONSTITUTION.md"; }
    TC_STACK=$s TC_PART=$p bash "$C" "$d" > "$d.copy.log" 2>&1 || { echo "FAIL: scaffold $s $p: $(tail -n 5 "$d.copy.log")"; FAIL=$((FAIL + 1)); }
  done
}
commit_seed() { (cd "$1" && git init -q -b main && git add -A && git commit -qm seed && git update-ref refs/remotes/origin/main HEAD && git checkout -qb work); }

# 8 a new scaffold on each stack holds only the new names, and its own gates pass.
for s in nextjs vite-react fastapi nestjs; do
  d="$T/s-$s"
  scaffold "$T/new" "$d" "$s"
  commit_seed "$d"
  mj=$(cat "$d/.claude/harness.json")
  has '"protostar_version": "9.0.0"' "$mj" "probe 8 $s: the new key is written"
  lacks 'templatecentral_version' "$mj" "probe 8 $s: no old key"
  check "" "$(cd "$d" && grep -rlE '# templatecentral gate baseline|config (--local )?(--get )?templatecentral\.base origin' . --exclude-dir=.git --exclude=lib.sh --exclude=gate-baseline.sh | head -n 5)" "probe 8 $s: no seeded file writes an old name"
  OUT=$(cd "$d" && bash .claude/verify-harness.sh 2>&1); EC=$?
  check 0 "$EC" "probe 8 $s: verify-harness passes ($(printf '%s' "$OUT" | tail -n 3))"
  OUT=$(cd "$d" && bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
  check 0 "$EC" "probe 8 $s: the ratchet passes ($(printf '%s' "$OUT" | tail -n 3))"
done

# judge <project> <base commit>: the gates on HEAD the way the seeded CI runs them, from the base's copies.
judge() {
  local d=$1 b=$2 o ec
  git -C "$d" update-ref refs/remotes/origin/main "$b"
  git -C "$d" show "$b:.claude/verify-harness.sh" > "$T/vh.sh"
  o=$(cd "$d" && bash "$T/vh.sh" --base origin/main 2>&1); ec=$?
  check 0 "$ec" "$3: the base verify-harness accepts ($(printf '%s' "$o" | tail -n 3))"
  git -C "$d" show "$b:.claude/ci-gates.sh" > "$d/.claude/ci-gates.sh"
  o=$(cd "$d" && bash .claude/ci-gates.sh ratchet main 2>&1); ec=$?
  check 0 "$ec" "$3: the base ratchet accepts ($(printf '%s' "$o" | tail -n 3))"
  git -C "$d" checkout -q -- .claude/ci-gates.sh
  o=$(cd "$d" && bash .claude/ci-gates.sh changesize main 2>&1); ec=$?
  check 0 "$ec" "$3: change-size passes ($(printf '%s' "$o" | tail -n 3))"
}
refresh() { OUT=$(PATH=$RP bash "$1/skills/migrate/general/harness-refresh.sh" "$2" --apply 2>&1); EC=$?; }

# A refresh that stopped part way left both keys on a version whose gates know only the old names: the next one keeps both.
d="$T/half"
scaffold "$T/old" "$d" nestjs
sed 's/"templatecentral_version": "8.1.0",/"protostar_version": "8.1.0",\n  "templatecentral_version": "8.1.0",/' "$d/.claude/harness.json" > "$d.hj" && cp "$d.hj" "$d/.claude/harness.json"
has '"protostar_version": "8.1.0"' "$(cat "$d/.claude/harness.json")" "half-done fixture: both keys on 8.1.0"
commit_seed "$d"
refresh "$T/new" "$d"; check 0 "$EC" "half-done: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
has '"templatecentral_version": "9.0.0"' "$(cat "$d/.claude/harness.json")" "half-done: the old key stays"

# ---- manifest layouts: the new key is added wherever the old one stands ----
# layout <name> <command on the manifest>: an 8.1.0 project whose manifest the owner or a formatter reshaped.
layout() {
  d="$T/l-$1"; scaffold "$T/old" "$d" nestjs
  "$2" "$d/.claude/harness.json" > "$d.hj" && cp "$d.hj" "$d/.claude/harness.json"
  commit_seed "$d"
}
key_last() { awk '/^  "templatecentral_version": / { k = $0; sub(/,$/, "", k); next } /^  }$/ { print "  },"; print k; next } { print }' "$1"; }
spaced_colon() { sed 's/"templatecentral_version":/"templatecentral_version" :/' "$1"; }
one_line() { node -e 'process.stdout.write(JSON.stringify(JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))) + "\n")' "$1"; }
crlf() { perl -pe 's/\n/\r\n/' "$1"; }
for l in key_last spaced_colon one_line crlf; do
  layout "$l" "$l"
  refresh "$T/new" "$d"; check 0 "$EC" "layout $l: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
  check 1 "$(grep -cE '^  "protostar_version": "9\.0\.0",?$' "$d/.claude/harness.json")" "layout $l: the new key is added"
  check 1 "$(grep -cE '^  "templatecentral_version": "9\.0\.0",?$' "$d/.claude/harness.json")" "layout $l: the old key stays at the same value"
done
differ() { sed 's/"templatecentral_version": "8.1.0",/"protostar_version": "8.0.0",\n  "templatecentral_version": "8.1.0",/' "$1"; }
layout differ differ
cp "$d/.claude/harness.json" "$d.before"
refresh "$T/new" "$d"; check 2 "$EC" "layout differ: two different values are refused"
has "which differ" "$OUT" "layout differ: the cause is named"
check 0 "$(cmp -s "$d.before" "$d/.claude/harness.json"; echo $?)" "layout differ: the manifest is untouched"

# A current manifest with nothing to write is left as it is, whatever its layout or custom values.
d="$T/l-current"; scaffold "$T/new" "$d" nestjs
commit_seed "$d"
refresh "$T/new" "$d"; check 0 "$EC" "current layout fixture: settled ($(printf '%s' "$OUT" | tail -n 3))"
awk '/^  "protostar_version": / { k = $0; sub(/,$/, "", k); print "  \"note\": \"our own fork\","; next } /^  }$/ { print "  },"; print k; next } { print }' "$d/.claude/harness.json" > "$d.hj" && cp "$d.hj" "$d/.claude/harness.json"
git -C "$d" add -A && git -C "$d" commit -qm layout
refresh "$T/new" "$d"; check 0 "$EC" "current layout: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 3))"
check 0 "$(cmp -s "$d.hj" "$d/.claude/harness.json"; echo $?)" "current layout: the manifest is not rewritten"

# 9 an 8.1.0 project with a recorded baseline and the old git key, refreshed with this checkout.
d="$T/r"
scaffold "$T/old" "$d" nestjs
printf '%s\nlint\tsrc/a.ts\t2\n' "$OLD_HDR" > "$d/.claude/gate-baseline.txt"
commit_seed "$d"
git -C "$d" config --local templatecentral.base origin/main
refresh "$T/new" "$d"; check 0 "$EC" "probe 9: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
mj=$(cat "$d/.claude/harness.json")
has '"protostar_version": "9.0.0"' "$mj" "probe 9: the new key is added"
has '"templatecentral_version": "9.0.0"' "$mj" "probe 9: the old key stays at the same value"
check "$OLD_HDR" "$(head -n 1 "$d/.claude/gate-baseline.txt")" "probe 9: line 1 stays"
check origin/main "$(git -C "$d" config --local --get protostar.base)" "probe 9: the git key is copied"
check origin/main "$(git -C "$d" config --local --get templatecentral.base)" "probe 9: the old git key stays"
commit_all_in() { (cd "$1" && git add -A && git commit -qm "$2"); }
commit_all_in "$d" refresh
judge "$d" "$(git -C "$d" rev-parse HEAD~1)" "probe 9"

# 11 the same version again changes nothing.
refresh "$T/new" "$d"; check 0 "$EC" "probe 11: a second run succeeds ($(printf '%s' "$OUT" | tail -n 5))"
check "" "$(git -C "$d" status --porcelain)" "probe 11: a second run on the same version changes nothing"
# Same version, but with work to do (a seeded file is gone): the file comes back and both names stay.
rm "$d/scripts/check-docs.sh"; git -C "$d" commit -qam drift
refresh "$T/new" "$d"; check 0 "$EC" "probe 11: a repair run on the same version succeeds ($(printf '%s' "$OUT" | tail -n 5))"
has '"templatecentral_version": "9.0.0"' "$(cat "$d/.claude/harness.json")" "probe 11: a repair run on the same version keeps the old key"
check "$OLD_HDR" "$(head -n 1 "$d/.claude/gate-baseline.txt")" "probe 11: a repair run on the same version keeps line 1"
git -C "$d" reset -q --hard HEAD~1 && git -C "$d" clean -qfd

# 10 a later version drops the old key and moves line 1.
refresh "$T/next" "$d"; check 0 "$EC" "probe 10: the next refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
mj=$(cat "$d/.claude/harness.json")
has '"protostar_version": "9.0.1"' "$mj" "probe 10: the new key is bumped"
lacks 'templatecentral_version' "$mj" "probe 10: the old key is gone"
check "$NEW_HDR" "$(head -n 1 "$d/.claude/gate-baseline.txt")" "probe 10: line 1 is new"
check "lint	src/a.ts	2" "$(tail -n +2 "$d/.claude/gate-baseline.txt")" "probe 10: the entries are unchanged"
commit_all_in "$d" refresh-2
judge "$d" "$(git -C "$d" rev-parse HEAD~1)" "probe 10"

# ---- the Azure pipeline files: templatecentral-*.yml to protostar-*.yml ----
# Defends against a refresh that leaves a pipeline naming a deleted file, or stamps the new version while an old file is still used.
# "pipes" probe numbers follow the pipeline probe list in the PR body.
az_scaffold() { # az_scaffold <project> <stack>: an 8.1.0 Azure project, committed.
  local C="$T/old/skills/scaffold/shared/tc-copy.sh" d=$1 s=$2 p ci
  mkdir -p "$d"
  for p in base stack agents settings late ci; do
    ci=''; [ "$p" != ci ] || ci=azure
    TC_STACK=$s TC_PART=$p TC_CI=$ci bash "$C" "$d" > "$d.copy.log" 2>&1 || { echo "FAIL: az scaffold $s part $p: $(tail -n 3 "$d.copy.log")"; FAIL=$((FAIL + 1)); }
  done
  case "$s" in
    fastapi) printf '[project]\nname = "demo"\nversion = "0.0.0"\ndependencies = ["fastapi"]\n' > "$d/pyproject.toml" ;;
    nestjs) echo '{"dependencies":{"@nestjs/core":"1"}}' > "$d/package.json" ;;
  esac
  printf '@AGENTS.md\n' > "$d/CLAUDE.md"
  sed -e 's/__TC_PROJECT_TITLE__/Demo App/' -e 's/\[Fill in:[^]]*\]/Demo/g' "$d/docs/CONSTITUTION.md" > "$d.title" && cp "$d.title" "$d/docs/CONSTITUTION.md"
  for p in manifest finish; do
    TC_STACK=$s TC_PART=$p bash "$C" "$d" > "$d.copy.log" 2>&1 || { echo "FAIL: az scaffold $s $p: $(tail -n 5 "$d.copy.log")"; FAIL=$((FAIL + 1)); }
  done
  commit_seed "$d"
}
az_files() { local f; for f in "$1/azure-pipelines/$2"*; do [ ! -e "$f" ] || printf '%s ' "${f##*/}"; done; }
old_files() { az_files "$1" templatecentral-; }
new_files() { az_files "$1" protostar-; }
stamp() { sed -n 's/.*"protostar_version": "\([^"]*\)".*/\1/p' "$1/.claude/harness.json"; }
ALL_NEW='protostar-code-gates.yml protostar-gates.yml protostar-test-gates.yml '
GATES_OLD=azure-pipelines/templatecentral-gates.yml

# pipes 1: unedited projects move in one refresh, and the 8.1.0 gates accept the commit.
for s in nestjs fastapi; do
  d="$T/az-$s"; az_scaffold "$d" "$s"
  refresh "$T/new" "$d"; check 0 "$EC" "pipes 1 $s: one refresh succeeds ($(printf '%s' "$OUT" | tail -n 8))"
  check "" "$(old_files "$d")" "pipes 1 $s: the old files are gone"
  check "$ALL_NEW" "$(new_files "$d")" "pipes 1 $s: the new files are there"
  check 9.0.0 "$(stamp "$d")" "pipes 1 $s: the new version is stamped"
  lacks "templatecentral-gates" "$(cat "$d/.claude/harness.json")" "pipes 1 $s: no record of an old file"
  commit_all_in "$d" refresh
  judge "$d" "$(git -C "$d" rev-parse HEAD~1)" "pipes 1 $s"
done

# pipes 9: with the new files gone the project's own check names the missing gates. It does not check that a pipeline runs them.
d="$T/az-nestjs"
rm "$d"/azure-pipelines/protostar-*.yml
OUT=$(cd "$d" && bash .claude/verify-harness.sh 2>&1); EC=$?
check 1 "$EC" "pipes 9: missing new files fail verify-harness"
has "GATE MISSING" "$OUT" "pipes 9: the gates are named missing"
git -C "$d" checkout -q -- azure-pipelines

# pipes 8: the new files wired into the pipeline without a version bump are refused by the base check.
d="$T/az-wire"; az_scaffold "$d" nestjs
mkdir -p "$d/azure-pipelines"
for n in gates code-gates test-gates; do cp "$d/azure-pipelines/templatecentral-$n.yml" "$d/azure-pipelines/protostar-$n.yml"; done
sed 's/templatecentral-gates\.yml/protostar-gates.yml/' "$d/azure-pipelines.yml" > "$d.yml" && cp "$d.yml" "$d/azure-pipelines.yml"
commit_all_in "$d" wire
git -C "$d" show HEAD~1:.claude/verify-harness.sh > "$T/vh.sh"
git -C "$d" update-ref refs/remotes/origin/main "$(git -C "$d" rev-parse HEAD~1)"
OUT=$(cd "$d" && bash "$T/vh.sh" --base origin/main 2>&1); EC=$?
check 1 "$EC" "pipes 8: wiring the new files without a version bump is refused"
has "azure-pipelines.yml" "$OUT" "pipes 8: the changed pipeline is named"

# pipes 2 and 3: an edited azure-pipelines.yml keeps the file it names and the old version; after the merge it moves; --keep does not move it.
d="$T/az-edit"; az_scaffold "$d" nestjs
printf '# our own note\n' >> "$d/azure-pipelines.yml"; git -C "$d" commit -qam edit
git -C "$d" update-ref refs/remotes/origin/main HEAD
base=$(git -C "$d" rev-parse HEAD)
cp -R "$d" "$T/az-keep"
refresh "$T/new" "$d"; check 1 "$EC" "pipes 2: the first run needs the user"
check "templatecentral-gates.yml " "$(old_files "$d")" "pipes 2: only the file the pipeline names stays"
check 8.1.0 "$(stamp "$d")" "pipes 2: the version stays"
has "azure-pipelines.yml line " "$OUT" "pipes 2: the message names the pipeline file and line"
has "change the file name on that line to protostar-gates.yml and keep the rest of the path" "$OUT" "pipes 2: the message names the change"
side=$(cd "$d" && ls azure-pipelines.yml.*-new)
{ cat "$d/$side"; printf '# our own note\n'; } > "$d/azure-pipelines.yml"; rm "$d/$side"
OUT=$(PATH=$RP bash "$T/new/skills/migrate/general/harness-refresh.sh" "$d" --apply --allow-dirty 2>&1); EC=$?
check 0 "$EC" "pipes 2: the second run succeeds ($(printf '%s' "$OUT" | tail -n 8))"
check "" "$(old_files "$d")" "pipes 2: the old file is gone"
check 9.0.0 "$(stamp "$d")" "pipes 2: the new version is stamped"
(cd "$d" && bash .claude/regen-harness.sh > /dev/null 2>&1)
commit_all_in "$d" refresh
judge "$d" "$base" "pipes 2"

d="$T/az-keep"
refresh "$T/new" "$d"
rm "$d"/azure-pipelines.yml.*-new; commit_all_in "$d" first
OUT=$(PATH=$RP bash "$T/new/skills/migrate/general/harness-refresh.sh" "$d" --keep azure-pipelines.yml 2>&1); EC=$?
check 0 "$EC" "pipes 3: --keep records the pipeline ($OUT)"
commit_all_in "$d" keep
refresh "$T/new" "$d"; check 1 "$EC" "pipes 3: the run after --keep still needs the user"
check "templatecentral-gates.yml " "$(old_files "$d")" "pipes 3: the file the kept pipeline names stays"
check 8.1.0 "$(stamp "$d")" "pipes 3: the new version is not stamped"

# pipes 10: a 7.2.2 project has the gates file only; its kept pipeline must be told to include the two gate files that are new to it.
d="$T/az-722"; az_scaffold "$d" nestjs
git -C "$d" rm -q azure-pipelines/templatecentral-code-gates.yml azure-pipelines/templatecentral-test-gates.yml
printf '# our own note\n' >> "$d/azure-pipelines.yml"; git -C "$d" commit -qam kept
refresh "$T/new" "$d"
has "only when bash .claude/verify-harness.sh prints GATE MISSING and names it" "$OUT" "pipes 10: the include is conditional on verify-harness"
has "normally lint, not gates" "$OUT" "pipes 10: the code gates job is the one with the dev tools"
has "the protostar-gates.yml step stays last in its job" "$OUT" "pipes 10: the gates step position is said"
rm "$d"/azure-pipelines.yml.*-new; commit_all_in "$d" first
OUT=$(PATH=$RP bash "$T/new/skills/migrate/general/harness-refresh.sh" "$d" 2>&1)
has "include azure-pipelines/protostar-code-gates.yml" "$OUT" "pipes 10: a later run still says it while the old name is wired"

# pipes 4 and 5: another pipeline file that includes an old file holds it back, also above the project folder; a comment does not.
d="$T/az-other"; az_scaffold "$d" nestjs
printf 'steps:\n  - template: %s\n' "$GATES_OLD" > "$d/nightly.yaml"; commit_all_in "$d" nightly
refresh "$T/new" "$d"; check 1 "$EC" "pipes 4: the run needs the user"
check "templatecentral-gates.yml " "$(old_files "$d")" "pipes 4: the file the other pipeline names stays"
has "nightly.yaml line 2" "$OUT" "pipes 4: the other pipeline is named"
check 8.1.0 "$(stamp "$d")" "pipes 4: the version stays"

# The value need not sit on the template: line.
for form in plain folded flow; do
  d="$T/az-next-$form"; az_scaffold "$d" nestjs
  case "$form" in
    plain) printf 'steps:\n  - template:\n      %s\n' "$GATES_OLD" > "$d/nightly.yml" ;;
    folded) printf 'steps:\n  - template: >-\n      %s\n' "$GATES_OLD" > "$d/nightly.yml" ;;
    flow) printf 'steps:\n  - { template:\n        %s }\n' "$GATES_OLD" > "$d/nightly.yml" ;;
  esac
  commit_all_in "$d" nightly
  refresh "$T/new" "$d"; check 1 "$EC" "pipes 4 $form: a value on the next line needs the user"
  check "templatecentral-gates.yml " "$(old_files "$d")" "pipes 4 $form: the file stays"
  has "nightly.yml line 3" "$OUT" "pipes 4 $form: the line is named"
  check 8.1.0 "$(stamp "$d")" "pipes 4 $form: the version stays"
done

d="$T/az-mono/app"; az_scaffold "$d" nestjs
rm -rf "$d/.git"
printf 'steps:\n  - { template: app/%s }\n' "$GATES_OLD" > "$T/az-mono/root-pipeline.yml"
(cd "$T/az-mono" && git init -q -b main && git add -A && git commit -qm seed)
refresh "$T/new" "$d"
check "templatecentral-gates.yml " "$(old_files "$d")" "pipes 4: a pipeline above the project folder holds the file back"

d="$T/az-comment"; az_scaffold "$d" nestjs
printf '# - template: %s\nsteps:\n  - bash: echo x # template: %s\n  - template: azure-pipelines/protostar-gates.yml # was templatecentral-gates.yml\n' "$GATES_OLD" "$GATES_OLD" > "$d/nightly.yml"
commit_all_in "$d" nightly
refresh "$T/new" "$d"; check 0 "$EC" "pipes 5: the run succeeds ($(printf '%s' "$OUT" | tail -n 8))"
check "" "$(old_files "$d")" "pipes 5: a name in a comment does not hold the file"

# pipes 6: an edited old file is kept and reported.
d="$T/az-oldedit"; az_scaffold "$d" nestjs
printf '# ours\n' >> "$d/azure-pipelines/templatecentral-code-gates.yml"; commit_all_in "$d" edit
refresh "$T/new" "$d"; check 1 "$EC" "pipes 6: the run needs the user"
check "templatecentral-code-gates.yml " "$(old_files "$d")" "pipes 6: the edited old file stays"
has "it holds your own changes" "$OUT" "pipes 6: it is reported"
check 8.1.0 "$(stamp "$d")" "pipes 6: the version stays"

# pipes 10: a user's own file whose name ends in an old name does not hold the old file.
d="$T/az-own"; az_scaffold "$d" nestjs
printf 'steps:\n  - template: my-templatecentral-gates.yml\n' > "$d/nightly.yml"
commit_all_in "$d" nightly
refresh "$T/new" "$d"; check 0 "$EC" "pipes 10: the run succeeds ($(printf '%s' "$OUT" | tail -n 8))"
check "" "$(old_files "$d")" "pipes 10: the old files are gone"

echo "rename-keys.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
