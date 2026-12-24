#!/usr/bin/env bash
# Change-size guard: fails when the branch changes more lines or files than the budget, so reviews stay small.
# Compares the working tree with the merge base of <base-ref> (argument, BASE_REF, else the git config key protostar.base, else origin/HEAD, origin/main or origin/master). Local git only, no network.
# protostar.base (git config --local; older projects: templatecentral.base) must name a remote-tracking ref of origin that exists here; it is how a pre-push hook, which cannot take an argument, gets the base.
# No base resolves: lib.sh first_push passes a first push with a note; anything else exits 2 with the one shared fix line.
# Counts committed and uncommitted changes to tracked files, plus untracked files that are not ignored. A rename counts as a delete plus an add.
# Budgets (env overrides): CHANGE_SIZE_MAX_LINES lines added plus deleted, CHANGE_SIZE_MAX_FILES files changed.
# Not counted: paths matching .claude/change-size-exclude.txt (lockfiles; CHANGE_SIZE_EXCLUDE_FILE names another list), files marked linguist-generated in .gitattributes, and seeded files that are unchanged and still hash to their row in .claude/harness.json (seeded-diff.sh --seeded-head holds that rule).
# A binary, a file git does not diff as text and every untracked file weighs max(its newline count, one line per 4 KB). A changed text file weighs max(the lines git reports, one line per 4 KB of its changed lines), so a minified or one-line file still weighs its size.
# Harness bootstrap (lib.sh adoption_bootstrap: the first push of an adoption or refresh branch): lockfiles at the project root, the .harness-base copies that hash to their manifest row, .claude/harness.json and .claude/gate-baseline.txt are not counted. A row under .claude/ needs no .claude/seeded-paths.txt line; a scripts/ or .lefthook/ row does. Project lines still count against the same budgets. The baseline's content is gate-ratchet.sh's to judge, not this gate's.
# Exit: 0 within budget, 1 over budget, 2 it could not measure (no git, no base ref, bad budget).
# Usage: bash scripts/check-change-size.sh [base-ref]
set -uo pipefail

MAX_CHANGED_LINES=${CHANGE_SIZE_MAX_LINES:-800}
MAX_CHANGED_FILES=${CHANGE_SIZE_MAX_FILES:-40}
base_given=${1:-${BASE_REF:-}}
base=$base_given

die() {
  printf 'check-change-size: %s\n' "$1" >&2
  exit 2
}
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-change-size: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-change-size: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

# Prints the weight of a file of $1 bytes and $2 newline-counted lines: the larger of the line count and one line per 4 KB, rounded up.
file_weight() {
  local w=$((($1 + 4095) / 4096))
  if [ "$2" -gt "$w" ]; then w=$2; fi
  echo "$w"
}

# Prints the number of newlines in file $1. Returns 1 when the file cannot be read.
count_lines() {
  local n
  n=$(wc -l < "$1" 2> /dev/null) || return 1
  echo "${n//[!0-9]/}"
}

# drop_paths <file of paths, one per line>: removes those paths from the counted list and sets dropped to how many went.
drop_paths() {
  awk -F '\t' 'NR == FNR { s[$0] = 1; next } { p = $0; sub(/^[^\t]*\t/, "", p); if (p in s) next; print }' "$1" "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot update the counted list"
  dropped=$(($(wc -l < "$tmp/counted.txt") - $(wc -l < "$tmp/kept.txt")))
  mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
}

for v in "$MAX_CHANGED_LINES" "$MAX_CHANGED_FILES"; do
  case "$v" in
    '' | *[!0-9]*) die "budgets must be whole numbers (got '$v' from CHANGE_SIZE_MAX_LINES or CHANGE_SIZE_MAX_FILES)" ;;
  esac
done
git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository"
if [ -z "$base_given" ]; then
  # The git config key wins inside resolve_base; a key that names no usable ref prints its own message there.
  # An edited, older lib.sh has no base_key: its 127 would read as "no key set" and drop a configured base. A rewritten base_key is not caught.
  if ! declare -F base_key > /dev/null && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
    die "scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) would be ignored: take the current scripts/lib.sh (templatecentral:migrate)"
  fi
  if base_key > /dev/null; then
    base=$(resolve_base) || die "git config protostar.base names no usable base (see the message above): fix or unset it"
  else
    base=$(resolve_base 2> /dev/null) || base=
  fi
fi
# Every path below is relative to the top of the repository, so work from there whatever folder the run started in; an exclude-file override is made absolute first.
case "${CHANGE_SIZE_EXCLUDE_FILE:-}" in '' | /*) ;; *) CHANGE_SIZE_EXCLUDE_FILE=$PWD/$CHANGE_SIZE_EXCLUDE_FILE ;; esac
top=$(git rev-parse --show-toplevel 2> /dev/null) || die "cannot find the top of the repository (a bare repository has none)"
cd "$top" || die "cannot enter the top of the repository $top"
# Nothing resolved: a genuine first push has no change to size; any other push stops here with the fix, never with an empty diff.
if [ -z "$base" ]; then
  if first_push; then
    printf 'check-change-size: first push: no base branch yet, so there is no change to measure against one\n'
    exit 0
  fi
  die "base ref 'origin/main' not found (none of the protostar.base key, origin/HEAD, origin/main or origin/master resolves) and this is not a first push, so the change size cannot be measured. $(missing_base_fix) Or pass another base ref as the first argument. With no origin (a cloned project whose remote was removed), the base ref argument is the way: for example the commit before the adoption commit."
fi
# A tag or a local branch named origin/<branch> must not stand in for the remote-tracking branch, so an origin/<branch> base is read as refs/remotes/origin/<branch>.
bref=$base
case "$base" in
  origin/?*) bref=refs/remotes/$base ;;
esac
git rev-parse --verify --quiet "${bref}^{commit}" > /dev/null || die "base ref '$base' not found, so the change size cannot be measured. $(missing_base_fix) Or pass another base ref as the first argument. With no origin (a cloned project whose remote was removed), the base ref argument is the way: for example the commit before the adoption commit."
mb=$(git merge-base "$bref" HEAD 2> /dev/null) || die "no merge base between '$base' and HEAD (shallow clone?). Fetch full history (git fetch --unshallow), or pass another base ref."

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-change-size.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$tmp"' EXIT

exclude=${CHANGE_SIZE_EXCLUDE_FILE:-.claude/change-size-exclude.txt}
if [ -f "$exclude" ]; then
  cp "$exclude" "$tmp/exclude.txt" || die "cannot read $exclude"
elif [ -n "${CHANGE_SIZE_EXCLUDE_FILE:-}" ]; then
  die "$CHANGE_SIZE_EXCLUDE_FILE is missing."
else
  : > "$tmp/exclude.txt"
  printf 'check-change-size: %s is missing, so nothing is excluded and every changed line counts.\n' "$exclude" >&2
fi

tab=$(printf '\t')
: > "$tmp/counted.txt"

git -c core.quotepath=false diff --no-textconv --numstat -z --no-renames "$mb" > "$tmp/numstat.z" 2> "$tmp/err.txt" || die "git diff failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
while IFS= read -r -d '' rec; do
  added=${rec%%"$tab"*}
  rest=${rec#*"$tab"}
  deleted=${rest%%"$tab"*}
  path=${rest#*"$tab"}
  if [ -z "$path" ]; then continue; fi
  if [ "$added" = - ]; then
    # Binary, or a file git is told not to diff: weigh the new and the old content by size and newlines.
    nl=0
    bytes=0
    if [ -f "$path" ]; then
      bytes=$(wc -c < "$path" | tr -d ' ')
      nl=$(count_lines "$path") || die "cannot read $path"
    fi
    if git cat-file -e "$mb:$path" 2> /dev/null; then
      git cat-file blob "$mb:$path" > "$tmp/base.bin" 2> "$tmp/err.txt" || die "cannot read $path at the merge base: $(head -n 1 "$tmp/err.txt")"
      obytes=$(wc -c < "$tmp/base.bin" | tr -d ' ')
      if [ "$obytes" -gt "$bytes" ]; then bytes=$obytes; fi
      onl=$(count_lines "$tmp/base.bin") || die "cannot read $path at the merge base"
      nl=$((nl + onl))
    fi
    printf '%s\t%s\n' "$(file_weight "$bytes" "$nl")" "$path" >> "$tmp/counted.txt"
    continue
  fi
  case "$added" in *[!0-9]*) added=0 ;; esac
  case "$deleted" in *[!0-9]*) deleted=0 ;; esac
  w=$((added + deleted))
  git diff --no-color --no-ext-diff --no-textconv --no-renames -U0 "$mb" -- "$path" > "$tmp/one.diff" 2> "$tmp/err.txt" || die "git diff failed for $path: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
  cbytes=$(LC_ALL=C awk 'hdr == 0 && /^@@/ { hdr = 1 } hdr == 1 && /^[-+]/ { n += length($0) + 1 } END { print n + 0 }' "$tmp/one.diff") || die "cannot measure the changed bytes of $path"
  sw=$(((cbytes + 4095) / 4096))
  if [ "$sw" -gt "$w" ]; then w=$sw; fi
  printf '%s\t%s\n' "$w" "$path" >> "$tmp/counted.txt"
done < "$tmp/numstat.z"

git -c core.quotepath=false ls-files -z --others --exclude-standard > "$tmp/untracked.z" 2> "$tmp/err.txt" || die "git ls-files failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
while IFS= read -r -d '' path; do
  n=0
  if [ -f "$path" ] && [ ! -L "$path" ]; then
    bytes=$(wc -c < "$path" | tr -d ' ')
    nl=$(count_lines "$path") || die "cannot read untracked file $path"
    n=$(file_weight "$bytes" "$nl")
  fi
  printf '%s\t%s\n' "$n" "$path" >> "$tmp/counted.txt"
done < "$tmp/untracked.z"

# Seeded files left out: committed at HEAD, clean in the working tree, equal to their hash in the manifest. The rule lives in seeded-diff.sh, shared with check-comments.sh. Only a gate that sits in the repository it measures is asked.
here=$(cd "$(dirname "$0")" && pwd) || die "cannot find the scripts folder"
if [ "$(git -C "$here" rev-parse --show-toplevel 2> /dev/null)" = "$top" ]; then
  [ -f "$here/seeded-diff.sh" ] || die "scripts/seeded-diff.sh is missing, so the seeded files cannot be told apart; restore it with templatecentral:migrate"
  bash "$here/seeded-diff.sh" --seeded-head "$mb" > "$tmp/seeded.txt" 2> "$tmp/seeded.err" || die "cannot read the seeded file list: $(head -n 1 "$tmp/seeded.err")"
  if [ -s "$tmp/seeded.txt" ]; then
    git diff --name-only -z HEAD > "$tmp/dirty.z" 2> "$tmp/err.txt" || die "git diff failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
    tr '\0' '\n' < "$tmp/dirty.z" > "$tmp/dirty.txt"
    # A seeded path with an uncommitted edit still counts.
    awk -F '\t' 'FILENAME == ARGV[1] { d[$0] = 1; next } !($0 in d) { print }' "$tmp/dirty.txt" "$tmp/seeded.txt" > "$tmp/seeded-clean.txt" || die "cannot drop the seeded files"
    drop_paths "$tmp/seeded-clean.txt"
    printf 'check-change-size: %s seeded files equal to their seeded copy are not counted.\n' "$dropped" >&2
  fi
  # Harness bootstrap (lib.sh adoption_bootstrap): the first push of an adoption or refresh branch. What the harness itself writes is not the project's change.
  proj_prefix=$(git -C "$here/.." rev-parse --show-prefix 2> /dev/null) || die "cannot read the project folder inside the repository"
  adopt_entries=$(adoption_bootstrap "$mb" "$here/..") || adopt_entries=""
  if [ -n "$adopt_entries" ]; then
    # The .harness-base/<p> mirror of a seeded file <p> when its bytes hash to the manifest row.
    : > "$tmp/bootstrap.txt"
    mirror_entries=$(adoption_manifest_entries "$here/..") || die "cannot read the manifest rows"
    while IFS=' ' read -r want p; do
      [ -n "$p" ] || continue
      m="$top/${proj_prefix}.claude/.harness-base/$p"
      if [ ! -f "$m" ] || [ -L "$m" ]; then continue; fi
      if command -v shasum > /dev/null 2>&1; then have=$(shasum -a 256 -- "$m" | cut -d' ' -f1); else have=$(sha256sum -- "$m" | cut -d' ' -f1); fi
      [ "$have" = "$want" ] || continue
      printf '%s\n' "${proj_prefix}.claude/.harness-base/$p" >> "$tmp/bootstrap.txt"
    done <<ADOPT_LIST
$mirror_entries
ADOPT_LIST
    if [ -s "$tmp/bootstrap.txt" ]; then
      drop_paths "$tmp/bootstrap.txt"
      printf 'check-change-size: adoption bootstrap: %s .harness-base copies equal to their seeded file are not counted.\n' "$dropped" >&2
    fi
    # Lockfiles at the project root (regular files), and the two records the harness writes.
    : > "$tmp/bootstrap.txt"
    while IFS="$tab" read -r _w p; do
      case "$p" in "$proj_prefix"*) ;; *) continue ;; esac
      rel=${p#"$proj_prefix"}
      case "$rel" in
        */*) continue ;;
        *.lock | *-lock.json | *-lock.yaml | *.lockb | npm-shrinkwrap.json | requirements.txt) if [ -f "$p" ] && [ ! -L "$p" ]; then printf '%s\n' "$p" >> "$tmp/bootstrap.txt"; fi ;;
      esac
    done < "$tmp/counted.txt"
    if [ -s "$tmp/bootstrap.txt" ]; then
      drop_paths "$tmp/bootstrap.txt"
      printf 'check-change-size: bootstrap: %s lockfile(s) are not counted.\n' "$dropped" >&2
    fi
    printf '%s\n%s\n' "${proj_prefix}.claude/harness.json" "${proj_prefix}.claude/gate-baseline.txt" > "$tmp/bootstrap.txt"
    drop_paths "$tmp/bootstrap.txt"
    printf 'check-change-size: bootstrap: %s harness record(s) (harness.json, gate-baseline.txt) are not counted.\n' "$dropped" >&2
  fi
fi

# Files marked linguist-generated are not counted.
cut -f2- "$tmp/counted.txt" | tr '\n' '\0' > "$tmp/paths.z"
: > "$tmp/generated.txt"
if [ -s "$tmp/paths.z" ]; then
  git -c core.quotepath=false check-attr -z linguist-generated --stdin < "$tmp/paths.z" > "$tmp/attr.z" 2> "$tmp/err.txt" || die "git check-attr failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
  while IFS= read -r -d '' apath && IFS= read -r -d '' _attr && IFS= read -r -d '' aval; do
    case "$aval" in
      set | true) printf '%s\n' "$apath" >> "$tmp/generated.txt" ;;
    esac
  done < "$tmp/attr.z"
fi
if [ -s "$tmp/generated.txt" ]; then drop_paths "$tmp/generated.txt"; fi

awk -F '\t' -v pattern_file="$tmp/exclude.txt" '
  function glob2re(g,   i, c, r) {
    r = "^"
    for (i = 1; i <= length(g); i++) {
      c = substr(g, i, 1)
      if (c == "*") r = r ".*"
      else if (index("\\.^$()[]{}|+?/", c) > 0) r = r "\\" c
      else r = r c
    }
    return r "$"
  }
  BEGIN {
    while ((getline line < pattern_file) > 0) {
      sub(/#.*$/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line != "") re[++n] = glob2re(line)
    }
  }
  { p = $0; sub(/^[^\t]*\t/, "", p); for (i = 1; i <= n; i++) if (p ~ re[i]) next; print }
' "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot apply the exclude list"
mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"

files=$(wc -l < "$tmp/counted.txt" | tr -d ' ')
lines=$(awk -F '\t' '{ s += $1 } END { print s + 0 }' "$tmp/counted.txt") || die "cannot add up the changed lines"

if [ "$lines" -gt "$MAX_CHANGED_LINES" ] || [ "$files" -gt "$MAX_CHANGED_FILES" ]; then
  printf 'check-change-size: %s changed lines (budget %s) in %s files (budget %s) against %s. Lockfiles and files marked linguist-generated are not counted; untracked files and binaries (one line per 4 KB) are.\n' "$lines" "$MAX_CHANGED_LINES" "$files" "$MAX_CHANGED_FILES" "$base" >&2
  printf 'check-change-size: largest changes:\n' >&2
  sort -rn "$tmp/counted.txt" > "$tmp/counted-sorted.txt"
  head -n 5 "$tmp/counted-sorted.txt" | while IFS="$tab" read -r n p; do printf 'check-change-size:   %s lines  %s\n' "$n" "$p" >&2; done
  printf 'check-change-size: split the change into smaller pull requests that each do one thing. Raise CHANGE_SIZE_MAX_LINES or CHANGE_SIZE_MAX_FILES only for a reviewed exception.\n' >&2
  exit 1
fi
echo "check-change-size: ok ($lines lines in $files files, budget $MAX_CHANGED_LINES lines and $MAX_CHANGED_FILES files)"
