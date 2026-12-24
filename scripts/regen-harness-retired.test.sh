#!/usr/bin/env bash
# Behavioural test: regen-harness.sh drops the manifest row and base copy of a retired seeded file that is gone, and nothing else.
# Builds its own fixtures from the plugin's templates. One ok/FAIL line per assertion. Run from the repo root; foreground only.
set -u
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
REGEN="$ROOT/skills/scaffold/shared/template/.claude/regen-harness.sh"
SUP="$ROOT/skills/migrate/general/superseded-seeded.txt"
T=$(mktemp -d "${TMPDIR:-/tmp}/regenret.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
RET=.claude/hooks/post-edit-typecheck.sh
rows() { grep -c "\"path\": \"$2\"" "$1/.claude/harness.json" || true; }

# seed <dir>: a nestjs project from the templates, retired hook row, base copy and file added
seed() {
  local d=$1 p
  mkdir -p "$d"
  for p in base stack agents settings late; do TC_STACK=nestjs TC_PART=$p bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed part $p"; fail=1; return 1; }; done
  TC_STACK=nestjs TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed ci"; fail=1; return 1; }
  TC_STACK=nestjs TC_PART=adopt bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed adopt"; fail=1; return 1; }
  echo '{"dependencies":{"@nestjs/core":"1"}}' >"$d/package.json"
  TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed manifest"; fail=1; return 1; }
  printf '#!/usr/bin/env bash\nexit 0\n' >"$d/$RET"
  mkdir -p "$d/.claude/.harness-base/.claude/hooks"; cp "$d/$RET" "$d/.claude/.harness-base/$RET"
  # the row goes in as one more one-line entry, before the closing of the seeded_files block
  awk -v h="$(sha "$d/$RET")" -v r="$RET" '{ L[NR] = $0 } END { for (i = 1; i <= NR; i++) { if (L[i + 1] ~ /^  [}]/ && !done) { sub(/ *$/, "", L[i]); if (L[i] !~ /,$/) L[i] = L[i] ","; print L[i]; print "    \"" r "\": { \"origin_hash\": \"" h "\", \"path\": \"" r "\" }"; done = 1 } else print L[i] } }' "$d/.claude/harness.json" >"$d/hj.new" && mv "$d/hj.new" "$d/.claude/harness.json"
  printf '%s\n' "$RET" >>"$d/.claude/seeded-paths.txt"
  (cd "$d" && git init -q -b main && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm seed)
}
seed "$T/a" || exit 1
# the other fixtures are copies of the seeded one: a seed is slow
for x in b c; do cp -R "$T/a" "$T/$x"; done
check "fixture: retired row present" 1 "$(rows "$T/a" "$RET")"

echo "== probe 1: retired row, gone file -> dropped, verify-harness clean"
rm "$T/a/$RET"
out=$(cd "$T/a" && bash .claude/regen-harness.sh 2>&1); rc=$?
check "regen exits 0" 0 $rc
check "row dropped" 0 "$(rows "$T/a" "$RET")"
check "base copy removed" 0 "$([ -e "$T/a/.claude/.harness-base/$RET" ] && echo 1 || echo 0)"
check "seeded-paths line dropped" 0 "$(grep -c -x -F "$RET" "$T/a/.claude/seeded-paths.txt")"
check "manifest still has other rows" 1 "$([ "$(grep -c '"path":' "$T/a/.claude/harness.json")" -gt 5 ] && echo 1 || echo 0)"
(cd "$T/a" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm regen)
out=$(cd "$T/a" && bash .claude/verify-harness.sh 2>&1); rc=$?
check "verify-harness exits 0" 0 $rc
case "$out" in *MISSING*) echo "FAIL verify-harness reports MISSING: $out"; fail=1 ;; *) echo "ok   verify-harness reports no MISSING" ;; esac

echo "== probe 4: second run is idempotent"
h1=$(sha "$T/a/.claude/harness.json")
out=$(cd "$T/a" && bash .claude/regen-harness.sh 2>&1); rc=$?
check "second run exits 0" 0 $rc
check "manifest unchanged" "$h1" "$(sha "$T/a/.claude/harness.json")"

echo "== probe 2: a non-retired seeded file the user deleted stays MISSING"
rm "$T/b/$RET"
gone=$(sed -n 's/.*"path": "\(.claude\/hooks\/[^"]*\)".*/\1/p' "$T/b/.claude/harness.json" | grep -v -F "$RET" | head -1)
[ -n "$gone" ] || { echo "FAIL no seeded hook row to delete"; fail=1; }
rm "$T/b/$gone"
(cd "$T/b" && bash .claude/regen-harness.sh >/dev/null 2>&1)
check "retired row dropped" 0 "$(rows "$T/b" "$RET")"
check "other row kept" 1 "$(rows "$T/b" "$gone")"
out=$(cd "$T/b" && bash .claude/verify-harness.sh 2>&1); rc=$?
check "verify-harness exits 1" 1 $rc
case "$out" in *"MISSING:  $gone"*) echo "ok   verify-harness reports $gone MISSING" ;; *) echo "FAIL no MISSING for $gone: $out"; fail=1 ;; esac

echo "== probe 3: retired name, user's own file present -> not adopted"
printf '#!/usr/bin/env bash\necho mine\n' >"$T/c/$RET"
(cd "$T/c" && bash .claude/regen-harness.sh >/dev/null 2>&1)
check "row kept" 1 "$(rows "$T/c" "$RET")"
check "row hash not re-baselined" 1 "$(grep -c "\"origin_hash\": \"$(sha "$T/c/.claude/.harness-base/$RET")\", \"path\": \"$RET\"" "$T/c/.claude/harness.json")"
check "user file kept" 1 "$(grep -c mine "$T/c/$RET")"
check "base copy kept" 1 "$([ -e "$T/c/.claude/.harness-base/$RET" ] && echo 1 || echo 0)"

echo "== renamed pipeline files: the row of a gone old file is dropped, a present one is not re-hashed"
cp -R "$T/b" "$T/p"
for n in gates code-gates; do
  f=azure-pipelines/templatecentral-$n.yml
  awk -v r="$f" '{ L[NR] = $0 } END { for (i = 1; i <= NR; i++) { if (L[i + 1] ~ /^  [}]/ && !done) { sub(/ *$/, "", L[i]); if (L[i] !~ /,$/) L[i] = L[i] ","; print L[i]; print "    \"" r "\": { \"origin_hash\": \"abc\", \"path\": \"" r "\" }"; done = 1 } else print L[i] } }' "$T/p/.claude/harness.json" >"$T/p/hj.new" && mv "$T/p/hj.new" "$T/p/.claude/harness.json"
done
mkdir -p "$T/p/azure-pipelines"; echo mine >"$T/p/azure-pipelines/templatecentral-code-gates.yml"
(cd "$T/p" && bash .claude/regen-harness.sh >/dev/null 2>&1); check "regen exits 0" 0 $?
check "gone old pipeline file: row dropped" 0 "$(rows "$T/p" azure-pipelines/templatecentral-gates.yml)"
check "present old pipeline file: row kept and not re-hashed" 1 "$(grep -c '"origin_hash": "abc", "path": "azure-pipelines/templatecentral-code-gates.yml"' "$T/p/.claude/harness.json")"

echo "== the embedded retired list matches superseded-seeded.txt"
want=$(awk -F'\t' 'NF >= 3 && $1 !~ /^#/ { print $2 }' "$SUP" | LC_ALL=C sort -u)
have=$(sed -n '/^is_retired()/,/^}/p' "$REGEN" | grep -oE '(\.claude/hooks|azure-pipelines)/[^ )]*' | LC_ALL=C sort -u)
check "retired list in regen-harness.sh" "$want" "$have"

exit "$fail"
