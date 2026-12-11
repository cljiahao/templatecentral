#!/usr/bin/env bash
# Seeded-file helper for the diff gates: lists the committed files that equal their seeded copy, so a gate judges only what the project changed.
# Usage: seeded-diff.sh --seeded-paths          prints those paths for the work tree (check-comments.sh uses it)
#        seeded-diff.sh --seeded-head [base]    prints those paths of HEAD relative to the top of the repository (check-change-size.sh uses it); [base] is a merge-base sha
# A file counts only when its path and the sha256 of its content equal a row of the seeded file table (gate-ratchet.sh --seeded-table <stack>, stack from the committed .claude/harness.json). A file edited by one byte, a substituted file, a seeded file copied to another path and every file not in the table stay judged. When the merge base already has scripts/gate-ratchet.facts, a row counts only if the merge base holds the same row.
# A project with no committed .claude/harness.json leaves nothing out under --seeded-head; --seeded-paths needs it. A harness file or table that is missing, unreadable or empty exits 2.
# Exit 0 done, 2 environment error.
# Will not catch: a seeded file that templateCentral itself ships with a bug is left out too; the table is read from scripts/ at HEAD (--seeded-paths) or from the merge base (--seeded-head), so a project that rewrites its own table is not detected here (the ratchet pins gate-ratchet.sh).
set -uo pipefail

die() {
  printf 'seeded-diff: %s\n' "$1" >&2
  exit 2
}

. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "seeded-diff: scripts/lib.sh is missing or unreadable, so this helper cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "seeded-diff: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

here=$(cd "$(dirname "$0")" && pwd) || die "cannot find the scripts folder"
sd=""

# Prints the stack named in the harness file $1; dies unless it is one of the four known stacks.
stack_of() {
  local st
  st=$(sed -n 's/^[[:space:]]*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p' "$1" | awk 'NR == 1') || die "cannot read the stack from the harness file"
  case "$st" in
    fastapi | nestjs | nextjs | vite-react) printf '%s\n' "$st" ;;
    *) die "the seeded file table needs the stack in .claude/harness.json (fastapi, nestjs, nextjs or vite-react), found '$st'" ;;
  esac
}

# Keeps the regular, non-symlink files of the NUL list $1 whose names have no newline, NUL separated, into $2.
filter_regular() {
  local f
  {
    while IFS= read -r -d '' f; do
      case "$f" in *$'\n'*) continue ;; esac
      if [ -f "$f" ] && [ ! -L "$f" ]; then printf '%s\0' "$f"; fi
    done < "$1"
  } > "$2" || die "cannot write a temporary file"
}

# Prints, one per line, each file of the NUL list $2 (names relative to the current folder) whose path and sha256 equal a row of the seeded table of stack $1.
seeded_core() {
  [ -s "$2" ] || return 0
  bash "$here/gate-ratchet.sh" --seeded-table "$1" > "$sd/table" 2> "$sd/table.err" || die "the seeded file table of $1 cannot be read: $(head -n 1 "$sd/table.err")"
  [ -s "$sd/table" ] || die "the seeded file table of $1 is empty"
  if command -v shasum > /dev/null 2>&1; then
    xargs -0 shasum -a 256 -- < "$2" > "$sd/hashes" 2> "$sd/hashes.err" || die "cannot hash the tracked files: $(head -n 1 "$sd/hashes.err")"
  elif command -v sha256sum > /dev/null 2>&1; then
    xargs -0 sha256sum -- < "$2" > "$sd/hashes" 2> "$sd/hashes.err" || die "cannot hash the tracked files: $(head -n 1 "$sd/hashes.err")"
  else
    die "need shasum or sha256sum"
  fi
  LC_ALL=C awk -F'\t' '
    NR == FNR { t[$2] = $1; next }
    { h = substr($0, 1, 64); p = substr($0, 67); sub(/^\.\//, "", p); if ((p in t) && t[p] == h) print p }
  ' "$sd/table" "$sd/hashes" || die "cannot compare the files with the seeded table"
}

# Writes to $sd/seeded.lst the committed files of this project folder that equal their seeded copy. $1 is the merge base, or empty: a row then counts only when the merge base table holds it too. A missing committed harness file leaves nothing out.
seeded_head() {
  local st
  : > "$sd/seeded.lst"
  if ! git cat-file -e 'HEAD:./.claude/harness.json' 2> /dev/null; then return 0; fi
  mkdir "$sd/head" || die "cannot create a temporary folder"
  git show 'HEAD:./.claude/harness.json' > "$sd/harness.json" 2> "$sd/show.err" || die "cannot read the committed .claude/harness.json: $(head -n 1 "$sd/show.err")"
  st=$(stack_of "$sd/harness.json") || exit 2
  bash "$here/gate-ratchet.sh" --seeded-table "$st" > "$sd/table" 2> "$sd/table.err" || die "the seeded file table of $st cannot be read: $(head -n 1 "$sd/table.err")"
  [ -s "$sd/table" ] || die "the seeded file table of $st is empty"
  git -c core.quotepath=false ls-tree -r HEAD -- . > "$sd/tree.txt" 2> "$sd/ls.err" || die "cannot list the committed files: $(head -n 1 "$sd/ls.err")"
  # The files that are regular blobs and have a path in the table: the only ones worth hashing.
  LC_ALL=C awk -F'\t' 'NR == FNR { t[$2] = 1; next } { split($1, m, " "); if ((m[1] == "100644" || m[1] == "100755") && ($2 in t)) print $2 }' "$sd/table" "$sd/tree.txt" > "$sd/cand.lst" || die "cannot pick the seeded candidates"
  if [ -s "$sd/cand.lst" ]; then
    tr '\n' '\0' < "$sd/cand.lst" > "$sd/cand.z" || die "cannot write a temporary file"
    GIT_LITERAL_PATHSPECS=1 xargs -0 git archive HEAD -- < "$sd/cand.z" > "$sd/head.tar" 2> "$sd/archive.err" || die "cannot read the committed files: $(head -n 1 "$sd/archive.err")"
    tar -xf "$sd/head.tar" -C "$sd/head" 2> "$sd/tar.err" || die "cannot unpack the committed files: $(head -n 1 "$sd/tar.err")"
    ( cd "$sd/head" && filter_regular "$sd/cand.z" "$sd/cand2.z" && seeded_core "$st" "$sd/cand2.z" ) > "$sd/seeded.lst" || exit 2
  fi
  if [ -n "$1" ] && git cat-file -e "$1:./scripts/gate-ratchet.facts" 2> /dev/null; then
    git show "$1:./scripts/gate-ratchet.facts" 2> "$sd/show.err" | LC_ALL=C awk -F'\t' -v st="$st" '$1 == "files" && $2 == st { p = $4; gsub(/[|]/, "/", p); print $3 "\t" p }' > "$sd/mbtable" || die "cannot read the seeded table at the merge base"
    LC_ALL=C awk -F'\t' 'FILENAME == ARGV[1] { mb[$2] = $1; next } FILENAME == ARGV[2] { t[$2] = $1; next } ($0 in t) && mb[$0] == t[$0]' "$sd/mbtable" "$sd/table" "$sd/seeded.lst" > "$sd/seeded2.lst" || die "cannot compare the seeded table with the merge base"
    mv "$sd/seeded2.lst" "$sd/seeded.lst" || die "cannot update the seeded list"
  fi
}

mode=${1:-}
case "$mode" in
  --seeded-paths | --seeded-head) ;;
  *) die "usage: seeded-diff.sh --seeded-paths | --seeded-head [merge-base sha]" ;;
esac

root=$(cd "$(dirname "$0")/.." && pwd) || die "cannot find the project root"
cd "$root" || die "cannot enter $root"
git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository"
sd=$(mktemp -d "${TMPDIR:-/tmp}/seeded-diff.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$sd"' EXIT

case "$mode" in
  --seeded-paths)
    # The stack is read from the committed .claude/harness.json, the same source --seeded-head uses, so two gates cannot pick different stacks from an edited working copy.
    git show 'HEAD:./.claude/harness.json' > "$sd/harness.json" 2> "$sd/show.err" || die "needs .claude/harness.json committed, to know the stack of the seeded file table: $(head -n 1 "$sd/show.err")"
    st=$(stack_of "$sd/harness.json") || exit 2
    git ls-files -z -co --exclude-standard > "$sd/all.z" 2> "$sd/ls.err" || die "cannot list the project files: $(head -n 1 "$sd/ls.err")"
    filter_regular "$sd/all.z" "$sd/cand.z"
    seeded_core "$st" "$sd/cand.z"
    ;;
  --seeded-head)
    case "${2:-}" in *[!0-9a-f]*) die "usage: --seeded-head [merge-base sha]" ;; esac
    seeded_head "${2:-}"
    prefix=$(git rev-parse --show-prefix 2> /dev/null) || die "cannot read the project folder inside the repository"
    while IFS= read -r f; do printf '%s%s\n' "$prefix" "$f"; done < "$sd/seeded.lst"
    ;;
esac
