#!/usr/bin/env bash
# scripts/regen-golden.test.sh — tests for scripts/regen-golden.sh, run on a scratch copy of the repo.
# Usage: bash scripts/regen-golden.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "regen-golden.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "regen-golden.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/regen-golden-test.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

S="$T/repo"
mkdir -p "$S/skills" "$S/tests"
cp -R "$REPO_ROOT/scripts" "$S/scripts"
cp -R "$REPO_ROOT/tests/golden" "$S/tests/golden"
for d in scaffold add migrate standards; do cp -R "$REPO_ROOT/skills/$d" "$S/skills/$d"; done

# snap <dir> — one checksum line per file under the folder
snap() { (cd "$1" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do printf '%s %s\n' "$(cksum < "$f")" "$f"; done); }

regen() { OUT=$(cd "$S" && bash scripts/regen-golden.sh "$@" 2>&1); EC=$?; }

golden_before=$(snap "$S/tests/golden")
fences_before=$(snap "$S/tests/golden/fences")

# a changed template file makes the check fail
printf '# changed\n' >> "$S/skills/scaffold/shared/template/scripts/check-docs.sh"
(cd "$S" && bash scripts/check-golden.sh nextjs-github > /dev/null 2>&1)
check 1 "$?" "precondition: check-golden fails on a changed template file"

# default mode names the files and changes nothing
regen
check 0 "$EC" "dry_run: exits 0 ($OUT)"
check 8 "$(printf '%s\n' "$OUT" | grep -c '^would change tests/golden/[a-z-]*\.sha256$')" "dry_run: names all 8 goldens ($OUT)"
check "$golden_before" "$(snap "$S/tests/golden")" "dry_run: nothing changes"

# --write fixes the goldens, and only the one changed hash moves; the fence snapshots stay as they were
regen --write
check 0 "$EC" "write: exits 0 ($OUT)"
check 8 "$(printf '%s\n' "$OUT" | grep -c '^wrote tests/golden/[a-z-]*\.sha256$')" "write: names all 8 goldens ($OUT)"
(cd "$S" && bash scripts/check-golden.sh > /dev/null 2>&1)
check 0 "$?" "write: check-golden passes afterwards"
check "$fences_before" "$(snap "$S/tests/golden/fences")" "write: fence snapshots unchanged without --fences"
check 0 "$(cd "$S" && grep -c 'scripts/check-docs\.sh$' tests/golden/*.sha256 | grep -vc ':1$')" "write: the entry is still one line per golden"
check 4 "$(grep -c '^#' "$S/tests/golden/nextjs-github.sha256")" "write: the header comments are kept"
regen nextjs-github
check 1 "$(printf '%s\n' "$OUT" | grep -c '^regen-golden: no golden file would change$')" "second_run: nothing left to change ($OUT)"

# a stale snapshot is left alone without --fences and refused while moved.d holds a row
fence=$(printf '\140\140\140')
printf '# t\n\n## Heading\n\n%sts\nconst a = 1;\n%s\n' "$fence" "$fence" > "$S/skills/add/zz-regen-test.md"
regen --write nextjs-github
check "$fences_before" "$(snap "$S/tests/golden/fences")" "stale_fences_without_flag: snapshots unchanged"
regen --fences nextjs-github
check 2 "$EC" "fences_with_moved_rows: refused with exit 2 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'moved.d has rows')" "fences_with_moved_rows: the refusal is passed on ($OUT)"
check "$fences_before" "$(snap "$S/tests/golden/fences")" "fences_with_moved_rows: snapshots unchanged"

# --write --fences is all or nothing: a refused snapshot leaves the goldens as they were
printf '# changed again\n' >> "$S/skills/scaffold/shared/template/scripts/check-docs.sh"
golden_now=$(snap "$S/tests/golden")
regen --write --fences nextjs-github
check 2 "$EC" "atomic_write: refused with exit 2 ($OUT)"
check 0 "$(printf '%s\n' "$OUT" | grep -c '^wrote ')" "atomic_write: nothing reported as written ($OUT)"
check "$golden_now" "$(snap "$S/tests/golden")" "atomic_write: no golden file changes when the snapshot fails"

# a failed replace stops at once, names the files already replaced and leaves no staging file; TERM also cleans up
printf '# changed third\n' >> "$S/skills/scaffold/shared/template/scripts/check-docs.sh"
golden_now=$(snap "$S/tests/golden")
mkdir -p "$T/fakebin"
cat > "$T/fakebin/mv" << 'EOF'
#!/bin/bash
case "$*" in
  *nestjs-azure.sha256*) [ "${FAKE_MV:-}" = term ] && kill -TERM "$PPID"; [ "${FAKE_MV:-}" = fail ] && exit 1 ;;
esac
exec /bin/mv "$@"
EOF
chmod +x "$T/fakebin/mv"
OUT=$(cd "$S" && PATH="$T/fakebin:$PATH" FAKE_MV=fail bash scripts/regen-golden.sh --write 2>&1)
EC=$?
check 1 "$EC" "mv_failure: exits 1 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'cannot replace tests/golden/nestjs-azure\.sha256')" "mv_failure: names the file that failed ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'already replaced: tests/golden/fastapi-azure\.sha256 tests/golden/fastapi-github\.sha256 $')" "mv_failure: names the files already replaced ($OUT)"
check 0 "$(printf '%s\n' "$OUT" | grep -c '^wrote tests/golden/\(nestjs\|nextjs\|vite\)')" "mv_failure: stops at once ($OUT)"
check 0 "$(find "$S/tests/golden" -name '*.regen.*' | wc -l | tr -d ' ')" "mv_failure: no staging file is left"
OUT=$(cd "$S" && PATH="$T/fakebin:$PATH" FAKE_MV=term bash scripts/regen-golden.sh --write 2>&1)
EC=$?
check 143 "$EC" "term_signal: exits 143 ($OUT)"
check 0 "$(find "$S/tests/golden" -name '*.regen.*' | wc -l | tr -d ' ')" "term_signal: no staging file is left"
regen --write
check 0 "$EC" "after_failures: a clean run writes the rest ($OUT)"

# with moved.d empty, a deleted.d row still refuses --fences
rm -f "$S"/tests/golden/fences/moved.d/*.tsv "$S"/tests/golden/fences/deleted.d/*.tsv
printf 'skills/add/zz-regen-test.md\tHeading\t0\t%064d\n' 0 > "$S/tests/golden/fences/deleted.d/zz-regen-test.tsv"
fences_before=$(snap "$S/tests/golden/fences")
regen --fences nextjs-github
check 2 "$EC" "fences_with_deleted_rows: refused with exit 2 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'deleted.d has rows')" "fences_with_deleted_rows: the refusal is passed on ($OUT)"
check "$fences_before" "$(snap "$S/tests/golden/fences")" "fences_with_deleted_rows: snapshots unchanged"

# with moved.d and deleted.d empty, --fences lists the snapshot change in a dry run and writes it with --write
rm -f "$S"/tests/golden/fences/deleted.d/*.tsv
fences_before=$(snap "$S/tests/golden/fences")
regen --fences nextjs-github
check 0 "$EC" "fences_dry_run: exits 0 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c '^would change tests/golden/fences/add\.tsv$')" "fences_dry_run: names the snapshot ($OUT)"
check "$fences_before" "$(snap "$S/tests/golden/fences")" "fences_dry_run: nothing changes"
regen --fences --write nextjs-github
check 0 "$EC" "fences_write: exits 0 ($OUT)"
check 1 "$(grep -c 'zz-regen-test\.md' "$S/tests/golden/fences/add.tsv")" "fences_write: the new fence is in the snapshot"

echo "regen-golden.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
