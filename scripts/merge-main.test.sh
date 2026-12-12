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

# mk <name>: origin plus a clone on branch "feature". The stub generator derives every golden file from facts.txt,
# so a merge that brings a new facts.txt makes the goldens stale until merge-main.sh regenerates them.
mk() {
  local o="$T/$1.origin" w="$T/$1"
  git init -q --bare -b main "$o"
  git clone -q "$o" "$w" 2> /dev/null
  mkdir -p "$w/scripts" "$w/tests/golden/files"
  cp "$REPO_ROOT/scripts/merge-main.sh" "$w/scripts/merge-main.sh"
  cat > "$w/scripts/regen-golden.sh" << 'STUB'
#!/usr/bin/env bash
for g in tests/golden/files/*.sha256; do printf '# header\nhash %s\n' "$(cat facts.txt)" > "$g"; done
STUB
  printf 'one\n' > "$w/facts.txt"
  printf '# header\nhash one\n' > "$w/tests/golden/files/a.sha256"
  printf '# header\nhash one\n' > "$w/tests/golden/files/b.sha256"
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

# 1 clean merge, golden drift: main moves facts.txt, goldens are stale after the merge
mk drift
feat "$T/drift" bash -c 'printf "feature\n" > feat.txt'
on_main "$T/drift" bash -c 'printf "two\n" > facts.txt'
run "$T/drift"
check 0 "$EC" "drift: exits 0 ($OUT)"
check "hash two" "$(sed -n 2p "$T/drift/tests/golden/files/a.sha256")" "drift: golden regenerated"
check "$(git -C "$T/drift" rev-parse HEAD)" "$(printf '%s\n' "$OUT" | tail -1)" "drift: prints the new HEAD"
check 3 "$(git -C "$T/drift" rev-list --parents -n1 HEAD | wc -w | tr -d ' ')" "drift: HEAD is a merge commit (hash and two parents)"
check "chore: merge origin/main, regenerate goldens" "$(git -C "$T/drift" log -1 --format=%s)" "drift: commit message"
check "" "$(git -C "$T/drift" status --porcelain)" "drift: tree clean afterwards"

# 2 conflict only in generated files: goldens take main's side, then regenerate
mk gen
feat "$T/gen" bash -c 'printf "# header\nhash mine\n" > tests/golden/files/a.sha256'
on_main "$T/gen" bash -c 'printf "two\n" > facts.txt; printf "# header\nhash two\n" > tests/golden/files/a.sha256'
run "$T/gen"
check 0 "$EC" "generated_conflict: exits 0 ($OUT)"
check "hash two" "$(sed -n 2p "$T/gen/tests/golden/files/a.sha256")" "generated_conflict: golden is main's, regenerated"

# 3 conflict in a real file: stop, name it, leave the merge open
mk real
feat "$T/real" bash -c 'printf "mine\n" > real.txt'
on_main "$T/real" bash -c 'printf "main\n" > real.txt; printf "two\n" > facts.txt'
run "$T/real"
check 1 "$EC" "real_conflict: exits 1 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c '^  real\.txt$')" "real_conflict: names real.txt ($OUT)"
check 0 "$(git -C "$T/real" rev-parse -q --verify MERGE_HEAD > /dev/null; echo $?)" "real_conflict: merge left open"
check "hash one" "$(sed -n 2p "$T/real/tests/golden/files/a.sha256")" "real_conflict: nothing regenerated"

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

# 7 two PRs that change different seeded files: the real per-path store files merge with a plain git merge, no conflict
S="$T/store"
git init -q -b main "$S"
mkdir -p "$S/tests/golden"
cp -R "$REPO_ROOT/tests/golden/files" "$S/tests/golden/files"
git -C "$S" add -A && git -C "$S" commit -q -m base
store_files=$(cd "$S" && find tests/golden/files -type f | LC_ALL=C sort)
f1=$(printf '%s\n' "$store_files" | sed -n 5p)
f2=$(printf '%s\n' "$store_files" | sed -n 9p)
check 1 "$([ -n "$f1" ] && [ -n "$f2" ] && [ "$f1" != "$f2" ] && echo 1 || echo 0)" "disjoint_prs: two distinct store files picked ($f1, $f2)"
combo_line=$(head -1 "$S/$f1" | cut -d' ' -f1)
git -C "$S" checkout -q -b pr-a
sed -i.bak "1s/ [0-9a-f]*\$/ $(printf a | shasum -a 256 | cut -d' ' -f1)/" "$S/$f1" && rm "$S/$f1.bak"
git -C "$S" commit -qam "pr a changes $f1"
git -C "$S" checkout -q main
git -C "$S" checkout -q -b pr-b
sed -i.bak "1s/ [0-9a-f]*\$/ $(printf b | shasum -a 256 | cut -d' ' -f1)/" "$S/$f2" && rm "$S/$f2.bak"
git -C "$S" commit -qam "pr b changes $f2"
git -C "$S" merge --no-edit pr-a > /dev/null 2>&1
check 0 "$?" "disjoint_prs: a plain git merge of two PRs touching different seeded files has no conflict"
check 0 "$(git -C "$S" diff --name-only --diff-filter=U | wc -l | tr -d ' ')" "disjoint_prs: no conflicted file under tests/golden"
check "$(printf a | shasum -a 256 | cut -d' ' -f1)" "$(head -1 "$S/$f1" | cut -d' ' -f2)" "disjoint_prs: pr a's change is in the merge ($combo_line)"
check "$(printf b | shasum -a 256 | cut -d' ' -f1)" "$(head -1 "$S/$f2" | cut -d' ' -f2)" "disjoint_prs: pr b's change is in the merge"

# 8 the same store file changed on both sides still conflicts on a plain merge, and merge-main.sh resolves it
mk same_file
feat "$T/same_file" bash -c 'printf "hash mine\n" > tests/golden/files/a.sha256'
on_main "$T/same_file" bash -c 'printf "two\n" > facts.txt; printf "hash main\n" > tests/golden/files/a.sha256'
git -C "$T/same_file" fetch -q origin
git -C "$T/same_file" merge --no-edit origin/main > /dev/null 2>&1
check 1 "$(git -C "$T/same_file" diff --name-only --diff-filter=U | grep -c '^tests/golden/files/a\.sha256$')" "same_file: a plain merge conflicts on the store file both sides changed"
git -C "$T/same_file" merge --abort
run "$T/same_file"
check 0 "$EC" "same_file: merge-main exits 0 ($OUT)"
check "hash two" "$(sed -n 2p "$T/same_file/tests/golden/files/a.sha256")" "same_file: the store file is main's side, regenerated"

# 9 main deleted a store file this branch changed (a seeded file removed there): merge-main drops it and regenerates
mk gone
feat "$T/gone" bash -c 'printf "# header\nhash mine\n" > tests/golden/files/b.sha256'
on_main "$T/gone" bash -c 'printf "two\n" > facts.txt; git rm -q tests/golden/files/b.sha256'
run "$T/gone"
check 0 "$EC" "deleted_on_main: exits 0 ($OUT)"
check "" "$(git -C "$T/gone" status --porcelain)" "deleted_on_main: tree clean afterwards"

echo "merge-main.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
