#!/usr/bin/env bash
# scripts/merge-main.test.sh — tests for scripts/merge-main.sh, run in scratch git repos with stub generators.
# Usage: bash scripts/merge-main.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "merge-main.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "merge-main.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/merge-main-test.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
RATCHET=skills/scaffold/shared/template/scripts/gate-ratchet.sh
FACTS=skills/scaffold/shared/template/scripts/gate-ratchet.facts

# mk <name>: origin plus a clone on branch "feature". The stub generators derive every generated file from facts.txt,
# so a merge that brings a new facts.txt makes the generated files stale until merge-main.sh regenerates them.
mk() {
  local o="$T/$1.origin" w="$T/$1"
  git init -q --bare -b main "$o"
  git clone -q "$o" "$w" 2> /dev/null
  mkdir -p "$w/scripts" "$w/tests/golden" "$w/$(dirname "$RATCHET")"
  cp "$REPO_ROOT/scripts/merge-main.sh" "$w/scripts/merge-main.sh"
  cat > "$w/scripts/seeded-facts.sh" << 'STUB'
#!/usr/bin/env bash
echo "row $(cat facts.txt)" > skills/scaffold/shared/template/scripts/gate-ratchet.facts
STUB
  cat > "$w/scripts/regen-golden.sh" << 'STUB'
#!/usr/bin/env bash
for g in tests/golden/*.sha256; do printf '# header\nhash %s\n' "$(cat facts.txt)" > "$g"; done
STUB
  printf 'one\n' > "$w/facts.txt"
  printf 'tool\nlogic a\n' > "$w/$RATCHET"
  # mk <name> legacy: the base still holds the generated block inside the ratchet, as a branch cut before the facts file existed does.
  if [ "${2-}" = legacy ]; then printf 'tool\n# BEGIN seeded-facts (generated)\nrow one\n# END seeded-facts\nlogic a\n' > "$w/$RATCHET"; fi
  printf 'row one\n' > "$w/$FACTS"
  printf '# header\nhash one\n' > "$w/tests/golden/a.sha256"
  printf '# header\nhash one\n' > "$w/tests/golden/b.sha256"
  printf 'x\n' > "$w/real.txt"
  git -C "$w" add -A && git -C "$w" commit -q -m base && git -C "$w" push -q origin HEAD:main 2> /dev/null
  git -C "$w" checkout -q -b feature
}
run() { OUT=$(cd "$1" && bash scripts/merge-main.sh 2>&1); EC=$?; }
# on_main <repo> <cmd...>: commit a change on origin/main made from a second clone of the repo
on_main() {
  local w=$1; shift
  rm -rf "$w.m"; git clone -q "$w.origin" "$w.m" 2> /dev/null
  (cd "$w.m" && "$@" && git add -A && git commit -q -m main && git push -q origin HEAD:main 2> /dev/null)
}
feat() { (cd "$1" && shift && "$@" && git add -A && git commit -q -m feat); }

# 1 clean merge, golden drift: main moves facts.txt, goldens and table are stale after the merge
mk drift
feat "$T/drift" bash -c 'printf "feature\n" > feat.txt'
on_main "$T/drift" bash -c 'printf "two\n" > facts.txt'
run "$T/drift"
check 0 "$EC" "drift: exits 0 ($OUT)"
check "hash two" "$(sed -n 2p "$T/drift/tests/golden/a.sha256")" "drift: golden regenerated"
check "row two" "$(cat "$T/drift/$FACTS")" "drift: seeded facts file regenerated"
check "$(git -C "$T/drift" rev-parse HEAD)" "$(printf '%s\n' "$OUT" | tail -1)" "drift: prints the new HEAD"
check 3 "$(git -C "$T/drift" rev-list --parents -n1 HEAD | wc -w | tr -d ' ')" "drift: HEAD is a merge commit (hash and two parents)"
check "chore: merge origin/main, regenerate goldens and seeded facts" "$(git -C "$T/drift" log -1 --format=%s)" "drift: commit message"
check "" "$(git -C "$T/drift" status --porcelain)" "drift: tree clean afterwards"

# 2 conflict only in generated files: goldens and the facts file take main's side, then regenerate
mk gen
feat "$T/gen" bash -c 'printf "# header\nhash mine\n" > tests/golden/a.sha256; printf "row mine\n" > '"$FACTS"
on_main "$T/gen" bash -c 'printf "two\n" > facts.txt; printf "# header\nhash two\n" > tests/golden/a.sha256; printf "row two\n" > '"$FACTS"
run "$T/gen"
check 0 "$EC" "generated_conflict: exits 0 ($OUT)"
check "hash two" "$(sed -n 2p "$T/gen/tests/golden/a.sha256")" "generated_conflict: golden is main's, regenerated"
check "row two" "$(cat "$T/gen/$FACTS")" "generated_conflict: facts file is main's, regenerated"
check 0 "$(grep -c '^<<<<<<<\|^>>>>>>>' "$T/gen/$FACTS")" "generated_conflict: no marker left in the facts file"

# 2a a branch cut before the facts file existed: it changed rows inside the old block, main removed the block
mk legacy legacy
feat "$T/legacy" bash -c "printf 'tool\n# BEGIN seeded-facts (generated)\nrow mine\n# END seeded-facts\nlogic a\n' > $RATCHET"
on_main "$T/legacy" bash -c "printf 'tool\nlogic a\nlogic b\n' > $RATCHET; printf 'two\n' > facts.txt"
run "$T/legacy"
check 0 "$EC" "legacy_block_conflict: exits 0 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c "$RATCHET was changed here only inside the old seeded-facts block")" "legacy_block_conflict: notice names the ratchet ($OUT)"
check "logic b" "$(sed -n 3p "$T/legacy/$RATCHET")" "legacy_block_conflict: the ratchet is main's"
check "row two" "$(cat "$T/legacy/$FACTS")" "legacy_block_conflict: facts regenerated"

# 2c a branch that changed the old block and also logic outside it is a real conflict
mk legacy2 legacy
feat "$T/legacy2" bash -c "printf 'tool\n# BEGIN seeded-facts (generated)\nrow mine\n# END seeded-facts\nlogic mine\n' > $RATCHET"
on_main "$T/legacy2" bash -c "printf 'tool\nlogic b\n' > $RATCHET"
run "$T/legacy2"
check 1 "$EC" "legacy_logic_conflict: exits 1 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c "^  $RATCHET$")" "legacy_logic_conflict: names the ratchet ($OUT)"

# 2b a conflict in the ratchet outside the table is a real conflict and keeps the markers
mk logic
feat "$T/logic" bash -c "sed -i.bak 's/^logic a/logic mine/' $RATCHET; rm -f $RATCHET.bak"
on_main "$T/logic" bash -c "sed -i.bak 's/^logic a/logic main/' $RATCHET; rm -f $RATCHET.bak"
run "$T/logic"
check 1 "$EC" "ratchet_logic_conflict: exits 1 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c "^  $RATCHET$")" "ratchet_logic_conflict: names the ratchet ($OUT)"
check 1 "$(grep -c '^<<<<<<<' "$T/logic/$RATCHET")" "ratchet_logic_conflict: markers kept for the human"

# 3 conflict in a real file: stop, name it, leave the merge open
mk real
feat "$T/real" bash -c 'printf "mine\n" > real.txt'
on_main "$T/real" bash -c 'printf "main\n" > real.txt; printf "two\n" > facts.txt'
run "$T/real"
check 1 "$EC" "real_conflict: exits 1 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c '^  real\.txt$')" "real_conflict: names real.txt ($OUT)"
check 0 "$(git -C "$T/real" rev-parse -q --verify MERGE_HEAD > /dev/null; echo $?)" "real_conflict: merge left open"
check "hash one" "$(sed -n 2p "$T/real/tests/golden/a.sha256")" "real_conflict: nothing regenerated"

# 4 dirty tree refused before any fetch or merge
mk dirty
printf 'y\n' >> "$T/dirty/real.txt"
run "$T/dirty"
check 1 "$EC" "dirty: exits 1 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'not clean')" "dirty: says so ($OUT)"
check 1 "$(git -C "$T/dirty" rev-list --count HEAD..origin/main 2> /dev/null | grep -c '^0$')" "dirty: no merge started"
printf 'z\n' > "$T/dirty/untracked.txt"
git -C "$T/dirty" checkout -q real.txt
run "$T/dirty"
check 1 "$EC" "dirty_untracked: exits 1 ($OUT)"

# 5 already up to date: no commit
mk same
before=$(git -C "$T/same" rev-parse HEAD)
run "$T/same"
check 0 "$EC" "up_to_date: exits 0 ($OUT)"
check "$before" "$(git -C "$T/same" rev-parse HEAD)" "up_to_date: no commit"

# 6 refused merge with no conflict (unrelated histories): exit 1, HEAD unchanged
mk unrel
rm -rf "$T/unrel.o2"; git init -q -b main "$T/unrel.o2"
(cd "$T/unrel.o2" && printf 'q\n' > other.txt && git add -A && git commit -q -m other)
git -C "$T/unrel" remote set-url origin "$T/unrel.o2"
before=$(git -C "$T/unrel" rev-parse HEAD)
run "$T/unrel"
check 1 "$EC" "unrelated_histories: exits 1 ($OUT)"
check "$before" "$(git -C "$T/unrel" rev-parse HEAD)" "unrelated_histories: HEAD unchanged"
check 0 "$(printf '%s\n' "$OUT" | grep -c 'already up to date')" "unrelated_histories: not reported as up to date ($OUT)"

echo "merge-main.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
