#!/usr/bin/env bash
# Change-size guard: fails when the branch changes more lines or files than the budget, so reviews stay small.
# Compares the working tree with the merge base of <base-ref> (argument, BASE_REF, else the git config key templatecentral.base, else origin/main). Local git only, no network.
# templatecentral.base (git config --local) must name a remote-tracking ref of origin (origin/<branch> or refs/remotes/origin/<branch>) that exists here; any other value, or a missing ref, exits 2 and never falls back to origin/main. It is how a pre-push hook, which cannot take an argument, gets the base the adopt guide names.
# First push: with no base ref named, no CI, a full history on a branch and no sign that a remote ever existed (no remote-tracking ref, upstream, FETCH_HEAD or clone, pull or fetch in the reflog), a missing origin/main prints a note and exits 0; any git failure or sign of a remote still fails closed. An agent that deletes the reflog and FETCH_HEAD files too is not caught.
# Counts committed and uncommitted changes to tracked files, plus untracked files that are not ignored.
# Budgets (env overrides): CHANGE_SIZE_MAX_LINES lines added plus deleted, CHANGE_SIZE_MAX_FILES files changed.
# Not counted: paths matching .claude/change-size-exclude.txt (lockfiles), and files marked linguist-generated in .gitattributes. Both are read at the merge base, so a change cannot exclude itself; this needs git 2.40 or newer. A rename counts as a delete plus an add.
# A file that git does not diff as text (binary, a NUL byte, an attribute) and every untracked file weighs max(its newline count, one line per 4 KB rounded up), so no content trick or attribute can make a file weigh less than its lines: a text file with one NUL byte, or a -diff line in .gitattributes or .git/info/attributes, still weighs every line. A changed binary adds the newline count of its old content. A tracked text file weighs max(the lines git reports as added plus deleted, one line per 4 KB rounded up of the bytes on those added and deleted lines), so one huge line, a file with only CR line ends, a huge deleted file and a huge line added to an existing file all weigh their size. The size term counts the changed lines only, never the whole file: a one-line edit to a large existing file weighs what git reports. Replacing a huge line with another huge line counts both (old plus new bytes), because a reviewer must read both.
# Seeded files: a path that is committed at HEAD, unchanged in the working tree, and whose HEAD blob has the sha256 recorded in .claude/harness.json is not counted (seeded-diff.sh --seeded-head holds the rule: the hash in .claude/harness.json decides). An edited seeded file, a copy at another path, a row naming a path outside the tree and every other file count as before. An unreadable table or harness file exits 2. A seeded file that templateCentral itself ships with a bug is not counted either.
# Bootstrap (lib.sh adoption_bootstrap): on the first push of a harness adoption branch (the merge base has no harness, HEAD declares the adopt route) or of a harness refresh branch (the base has an older harness, HEAD keeps its route and records a strictly newer version), with every seeded path matching the manifest hash, a copy under .claude/.harness-base/<p> whose bytes hash to the manifest hash of the seeded file <p> is not counted. Budgets stay as they are, the exclude list is still read from the base only, and project lines still count. A copy that differs, a file under .claude/.harness-base/ with no seeded name, and every file of a normal pull request count as before.
# During a granted bootstrap only, the project-root standard lockfiles (regular files; exact names pnpm-lock.yaml, uv.lock, package-lock.json, npm-shrinkwrap.json, yarn.lock, bun.lock, bun.lockb, poetry.lock, Pipfile.lock, pdm.lock) are not counted either; every other name or folder counts. check-supply-chain.sh judges pnpm-lock.yaml and uv.lock. Will not catch: lockfile content attacks, a compromised shipped harness, hostile local git config or reflog rewrites; NFC/NFD name tricks; anything CI's label path already governs.
# Also in a granted bootstrap, harness-owned files are not counted: the .harness-base copy of a manifest row only when the row's path is listed in .claude/seeded-paths.txt or is one of the named root files (lib.sh tc_root_seeded_name), is a regular file at HEAD whose blob hashes to the row, and the copy hashes to the row too (any other row counts its copy); .claude/harness.json when clean at HEAD, minus its lines of known shape (the header keys and brackets byte for byte, and each added verified row once per path, only in the exact one-line form the seeded manifest writes: four spaces, key equal to path, 64 lowercase hex, no CR or tab, inside the first top-level seeded_files block, and not already a line of the base manifest), every other line counting; a deleted row, a CRLF, tab-indented, uppercase, ./ or ../ row, a row nested in another object or in a second seeded_files block, a row that was on the base and is re-added, and a repeat of a row all count, and a deleted header key or frame line (brace, seeded_files opener) counts unless an added line of the same key in the same diff replaces it, one credit per added line; and a manifest that does not parse in that shape counts every changed line; .claude/gate-baseline.txt when clean at HEAD, valid (v3 header, rows of the fourteen known gates) and either new or holding every merge-base line word for word (append-only; a changed, loosened or deleted row counts the file); and a project-root requirements*.txt that is a pip-compile style lock (every requirement hashed, lib.sh tc_hashed_requirements). Will not catch: a manifest row that is exactly the seeded form with a verified hash (that is the legitimate content, free once per path); a header or frame line deleted and re-added with another value of the same shape (bounded: only lines of the six header keys and the frame, each free once per added replacement, so no line is free without an added twin); content of a file at its exact seeded hash; the correctness of baseline record sizes; rows added to a manifest together with a named root file of that hash (the seeded-diff.sh limit); row order and duplicates in the append-only baseline check; a fully hashed requirements file with new packages (check-supply-chain.sh judges it).
# Limits: bytes weigh 1 line per 4 KB, so a diff of many short lines and no huge line weighs its git line count; a change that git reports as zero lines and zero bytes (a mode change) weighs 0.
# linguist-generated is read at the merge base from a scratch git directory that shares the object store but has no info/attributes, with core.attributesFile off, so neither a changed .gitattributes nor a local .git/info/attributes line can drop a file from the count.
# Every git call reads a changed file's name literally (GIT_LITERAL_PATHSPECS=1), so a name that looks like pathspec magic is a plain file name; a changed path whose own diff has no hunk although git counted lines is an exit 2.
# Exit: 0 within budget, 1 over budget, 2 it could not measure (no git, no base ref, bad budget).
# In GitHub Actions and Azure Pipelines the budget and exclude-file overrides are refused.
# Usage: bash scripts/check-change-size.sh [base-ref]        Env: CHANGE_SIZE_EXCLUDE_FILE overrides the exclude file path.
set -uo pipefail
# A changed file's name is data: every git call reads a path literally, so a name such as :(glob)x, :(top)y or :(attr:foo)z cannot act as a pathspec that matches nothing, or another file, or makes git fail.
export GIT_LITERAL_PATHSPECS=1

MAX_CHANGED_LINES=${CHANGE_SIZE_MAX_LINES:-800}
MAX_CHANGED_FILES=${CHANGE_SIZE_MAX_FILES:-40}
base_given=${1:-${BASE_REF:-}}
base=${base_given:-origin/main}

die() {
  printf 'check-change-size: %s\n' "$1" >&2
  exit 2
}
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-change-size: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-change-size: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

# Refuses an environment override that could widen the gate when the run is in CI.
refuse_in_ci() {
  case "${GITHUB_ACTIONS:-}" in
    [Tt][Rr][Uu][Ee]) die "$1 is set, which can widen the gate. It is not allowed in CI: change the file in .claude/ and review the change." ;;
  esac
  case "${TF_BUILD:-}" in
    [Tt][Rr][Uu][Ee]) die "$1 is set, which can widen the gate. It is not allowed in CI: change the file in .claude/ and review the change." ;;
  esac
}
for v in CHANGE_SIZE_MAX_LINES CHANGE_SIZE_MAX_FILES CHANGE_SIZE_EXCLUDE_FILE; do
  if [ -n "${!v:-}" ]; then refuse_in_ci "$v"; fi
done

# Prints the weight of a file of $1 bytes and $2 newline-counted lines: the larger of the line count and one line per 4 KB, rounded up.
file_weight() {
  local w=$((($1 + 4095) / 4096))
  if [ "$2" -gt "$w" ]; then w=$2; fi
  echo "$w"
}

# Prints the number of lines in file $1, counting a last line with no newline, whatever bytes it holds (NUL included). Returns 1 when the file cannot be read, so a caller stops instead of counting 0.
count_lines() {
  local n
  n=$(LC_ALL=C grep -a -c -e '' -- "$1" 2> "$tmp/err.txt")
  if [ $? -gt 1 ]; then
    return 1
  fi
  case "$n" in '' | *[!0-9]*) n=0 ;; esac
  echo "$n"
}

for v in "$MAX_CHANGED_LINES" "$MAX_CHANGED_FILES"; do
  case "$v" in
    '' | *[!0-9]*) die "budgets must be whole numbers (got '$v' from CHANGE_SIZE_MAX_LINES or CHANGE_SIZE_MAX_FILES)" ;;
  esac
done
git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository"
if [ -z "$base_given" ] && git config --local --get templatecentral.base > /dev/null 2>&1; then
  base=$(resolve_base) || die "git config templatecentral.base names no usable base (see the message above): fix or unset it"
elif [ -z "$base_given" ]; then
  # No base named and no key: the remote's default branch (origin/HEAD), else origin/main, else origin/master, so a repository whose default branch is develop is measured against it. None found leaves base empty, and the check below ends the run there: a first push passes, anything else fails with the fix.
  base=$(resolve_base refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master 2> /dev/null) || base=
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
  die "base ref 'origin/main' not found (none of the templatecentral.base key, origin/HEAD, origin/main or origin/master resolves) and this is not a first push, so the change size cannot be measured. $(missing_base_fix) Or pass another base ref as the first argument. With no origin (a cloned project whose remote was removed), the base ref argument is the way: for example the commit before the adoption commit."
fi
# A tag or a local branch named origin/<branch> must not stand in for the remote-tracking branch, so an origin/<branch> base is read as refs/remotes/origin/<branch>.
bref=$base
case "$base" in
  origin/?*) bref=refs/remotes/$base ;;
esac
# A first push has no base to measure against: with no base ref named, no CI, a full history on a branch, and no sign that a remote ever existed (first_push in lib.sh), there is no change to size. Any sign of a remote, or a git failure, means a base should exist, so the caller fails closed. CI never takes this path.
if ! git rev-parse --verify --quiet "${bref}^{commit}" > /dev/null && [ -z "$base_given" ] && first_push; then
  printf 'check-change-size: first push: no base branch yet, so there is no change to measure against one\n'
  exit 0
fi
git rev-parse --verify --quiet "${bref}^{commit}" > /dev/null || die "base ref '$base' not found, so the change size cannot be measured. $(missing_base_fix) Or pass another base ref as the first argument. With no origin (a cloned project whose remote was removed), the base ref argument is the way: for example the commit before the adoption commit."
mb=$(git merge-base "$bref" HEAD 2> /dev/null) || die "no merge base between '$base' and HEAD (shallow clone?). Fetch full history (git fetch --unshallow), or pass another base ref."

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-change-size.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$tmp"' EXIT

# The exclude list and the linguist-generated attributes are read as they were at the merge base, so a change cannot switch off its own gate.
# The working-tree list is never read: with no list at the merge base nothing is excluded, so every changed line counts. CHANGE_SIZE_EXCLUDE_FILE names another list (refused in CI).
exclude_path=.claude/change-size-exclude.txt
if [ -n "${CHANGE_SIZE_EXCLUDE_FILE:-}" ]; then
  if [ ! -f "$CHANGE_SIZE_EXCLUDE_FILE" ]; then die "$CHANGE_SIZE_EXCLUDE_FILE is missing."; fi
  cp "$CHANGE_SIZE_EXCLUDE_FILE" "$tmp/exclude.txt" || die "cannot read $CHANGE_SIZE_EXCLUDE_FILE"
elif git cat-file -e "$mb:./$exclude_path" 2> /dev/null; then
  git show "$mb:./$exclude_path" > "$tmp/exclude.txt" 2> "$tmp/err.txt" || die "cannot read $exclude_path at the merge base: $(head -n 1 "$tmp/err.txt")"
else
  : > "$tmp/exclude.txt"
  printf 'check-change-size: %s is not on %s yet, so nothing is excluded and every changed line counts. Exclusions apply once the file is on the base branch.\n' "$exclude_path" "$base" >&2
fi
git -c core.attributesFile=/dev/null check-attr --source="$mb" linguist-generated -- "$exclude_path" > /dev/null 2> "$tmp/err.txt" || die "git check-attr --source needs git 2.40 or newer to read the attributes at the merge base ($(git --version)): $(head -n 1 "$tmp/err.txt")"
git --attr-source="$mb" -c core.attributesFile=/dev/null check-attr diff -- "$exclude_path" > /dev/null 2> "$tmp/err.txt" || die "git --attr-source needs git 2.40 or newer, so the diff and binary attributes cannot be read at the merge base ($(git --version)): $(head -n 1 "$tmp/err.txt")"

tab=$(printf '\t')
: > "$tmp/counted.txt"

git --attr-source="$mb" -c core.attributesFile=/dev/null -c core.quotepath=false diff --no-textconv --numstat -z --no-renames "$mb" > "$tmp/numstat.z" 2> "$tmp/err.txt" || die "git diff failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
while IFS= read -r -d '' rec; do
  added=${rec%%"$tab"*}
  rest=${rec#*"$tab"}
  deleted=${rest%%"$tab"*}
  path=${rest#*"$tab"}
  if [ -z "$path" ]; then continue; fi
  if [ "$added" = - ]; then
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
  git --attr-source="$mb" -c core.attributesFile=/dev/null -c core.quotepath=false diff --no-color --no-ext-diff --no-textconv --no-renames -U0 "$mb" -- "$path" > "$tmp/one.diff" 2> "$tmp/err.txt" || die "git diff failed for $path: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
  # Fail closed: git reported changed lines for this path, so its own diff must hold a hunk. A diff with none means the path was not read as this file.
  if [ "$w" -gt 0 ] && ! grep -a -q -e '^@@' -- "$tmp/one.diff"; then die "git reported $w changed lines in $path but its diff has no hunk, so the file cannot be weighed"; fi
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
    awk -F '\t' 'FILENAME == ARGV[1] { d[$0] = 1; next } FILENAME == ARGV[2] { if (!($0 in d)) s[$0] = 1; next } { p = $0; sub(/^[^\t]*\t/, "", p); if (p in s) next; print }' "$tmp/dirty.txt" "$tmp/seeded.txt" "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot drop the seeded files"
    left=$(($(wc -l < "$tmp/counted.txt") - $(wc -l < "$tmp/kept.txt")))
    mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
    printf 'check-change-size: %s seeded files equal to their seeded copy are not counted.\n' "$left" >&2
  fi
  # Adoption bootstrap (lib.sh adoption_bootstrap): only on the first push of an adoption branch onto a base with no harness, the .claude/.harness-base/<p> mirror of a seeded file <p> is not counted when its bytes hash to the manifest hash of <p>. Any other file under .claude/.harness-base/, and a mirror that differs by one byte, counts. The budgets are unchanged.
  proj_prefix=$(git -C "$here/.." rev-parse --show-prefix 2> /dev/null) || die "cannot read the project folder inside the repository"
  adopt_entries=$(adoption_bootstrap "$mb" "$here/..") || adopt_entries=""
  if [ -n "$adopt_entries" ]; then
    : > "$tmp/mirror.txt"
    mirror_entries=$(adoption_manifest_entries "$here/..") || die "cannot read the manifest rows"
    while IFS=' ' read -r want p; do
      [ -n "$p" ] || continue
      m="$top/${proj_prefix}.claude/.harness-base/$p"
      if [ ! -f "$m" ] || [ -L "$m" ]; then continue; fi
      if command -v shasum > /dev/null 2>&1; then have=$(shasum -a 256 -- "$m" | cut -d' ' -f1); else have=$(sha256sum -- "$m" | cut -d' ' -f1); fi
      [ "$have" = "$want" ] || continue
      printf '%s\n' "${proj_prefix}.claude/.harness-base/$p" >> "$tmp/mirror.txt"
    done <<ADOPT_LIST
$mirror_entries
ADOPT_LIST
    if [ -s "$tmp/mirror.txt" ]; then
      awk -F '\t' 'NR == FNR { s[$0] = 1; next } { p = $0; sub(/^[^\t]*\t/, "", p); if (p in s) next; print }' "$tmp/mirror.txt" "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot drop the seeded mirror copies"
      left=$(($(wc -l < "$tmp/counted.txt") - $(wc -l < "$tmp/kept.txt")))
      mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
      printf 'check-change-size: adoption bootstrap: %s .harness-base copies equal to their seeded file are not counted.\n' "$left" >&2
    fi
    # Granted bootstrap only (adopt or refresh): the project-root standard lockfiles (lib.sh TC_SUPPLY_CHAIN_LOCKS and TC_OTHER_LOCKS) are not counted when they are regular files. Every other name or folder counts.
    : > "$tmp/lock.txt"
    while IFS="$tab" read -r _w p; do
      case "$p" in "$proj_prefix"*) ;; *) continue ;; esac
      if [ -n "$p" ] && tc_lockfile_path "${p#"$proj_prefix"}" && [ -f "$p" ] && [ ! -L "$p" ]; then printf '%s\n' "$p" >> "$tmp/lock.txt"; fi
    done < "$tmp/counted.txt"
    if [ -s "$tmp/lock.txt" ]; then
      awk -F '\t' 'NR == FNR { s[$0] = 1; next } { p = $0; sub(/^[^\t]*\t/, "", p); if (p in s) next; print }' "$tmp/lock.txt" "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot drop the lockfiles"
      left=$(($(wc -l < "$tmp/counted.txt") - $(wc -l < "$tmp/kept.txt")))
      mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
      printf 'check-change-size: bootstrap: %s lockfile(s) are not counted (the project-root standard lockfiles, exact names only).\n' "$left" >&2
    fi
    # Granted bootstrap only: a project-root requirements*.txt that is a pip-compile style lock (every requirement hashed, tc_hashed_requirements in lib.sh) is a lockfile in all but name and is not counted either; check-supply-chain.sh reads requirements*.txt and judges it.
    : > "$tmp/lock.txt"
    while IFS="$tab" read -r _w p; do
      case "$p" in "$proj_prefix"*) ;; *) continue ;; esac
      case "${p#"$proj_prefix"}" in */*) continue ;; requirements*.txt) ;; *) continue ;; esac
      if tc_hashed_requirements "$p"; then printf '%s\n' "$p" >> "$tmp/lock.txt"; fi
    done < "$tmp/counted.txt"
    # The harness-written records: the manifest, and the gate baseline that the adoption wrote. Each is counted unless it is exactly what a clean HEAD holds and passes its own check (below).
    bl=${proj_prefix}.claude/gate-baseline.txt
    mfp=${proj_prefix}.claude/harness.json
    # harness.json: only lines of the known shape stay out (the header keys, brackets, and rows the harness verifiably owns: mirror_entries above). Every other line counts, an unverified row too, by lines or by 4 KB of bytes, whichever is more.
    if grep -Fq -- "$tab$mfp" "$tmp/counted.txt" && git diff --quiet HEAD -- "$mfp" 2> /dev/null && [ -f "$mfp" ] && [ ! -L "$mfp" ]; then
      printf '%s\n' "$mirror_entries" > "$tmp/ver.txt"
      git --attr-source="$mb" -c core.attributesFile=/dev/null diff --no-color --no-ext-diff --no-textconv --no-renames -U0 "$mb" -- "$mfp" > "$tmp/mf.diff" 2> "$tmp/err.txt" || die "git diff failed for $mfp: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
      # The merge-base manifest, for the rule that a row already on the base is never free again; none when the base has no manifest.
      if git cat-file -e "$mb:$mfp" 2> /dev/null; then git show "$mb:$mfp" > "$tmp/mf.base" 2> /dev/null || die "cannot read $mfp at the merge base"; else : > "$tmp/mf.base"; fi
      mf_w=$(LC_ALL=C awk -v vf="$tmp/ver.txt" -v bf="$tmp/mf.base" -v wf="$mfp" -v df="$tmp/mf.diff" '
        # rowkey(l): "hash path" when l is exactly the line the seeded manifest writes for a row (four spaces, key equal to the path, 64 lowercase hex, optional comma, no CR or tab), else "".
        function rowkey(l,   u, r, h) {
          u = l; sub(/,$/, "", u)
          if (u !~ /^    "[^"]*": \{ "origin_hash": "[0-9a-f]+", "path": "[^"]*" \}$/) return ""
          r = u; sub(/^    "[^"]*": \{ "origin_hash": "/, "", r); h = r; sub(/".*$/, "", h); sub(/^[0-9a-f]+", "path": "/, "", r); sub(/" \}$/, "", r)
          if (length(h) == 64 && u == "    \"" r "\": { \"origin_hash\": \"" h "\", \"path\": \"" r "\" }") return h " " r
          return ""
        }
        # hdr(l): a header line of the seeded shape, byte for byte (two spaces, no CR or tab). Braces are the manifest frame.
        function hdr(l) {
          if (l ~ /^  "templatecentral_version": "[0-9]+\.[0-9]+\.[0-9]+[0-9A-Za-z.+-]*",?$/) return 1
          if (l ~ /^  "stack": "[a-z0-9-]+",?$/) return 1
          if (l ~ /^  "seeded_at": "[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]",?$/) return 1
          if (l ~ /^  "adoWiki": (true|false),?$/) return 1
          if (l ~ /^  "refresh": "partial",?$/) return 1
          if (l ~ /^  "route": "(scaffold|adopt)",?$/) return 1
          return 0
        }
        # fkey(l): the key of a frame or header line (a header key name, or the frame text without its comma), else "".
        function fkey(l,   k) {
          if (l == "{" || l == "}" || l == "  }" || l == "  }," || l == "  \"seeded_files\": {") { k = l; sub(/,$/, "", k); return "F" k }
          if (hdr(l)) { k = l; sub(/^  "/, "", k); sub(/".*$/, "", k); return "H" k }
          return ""
        }
        BEGIN {
          while ((getline l < vf) > 0) v[l] = 1; close(vf)
          # Credit for deleted frame and header lines: one per added line of the same key in this diff, so a replaced header value or a moved frame line is free and a bare deletion counts.
          while ((getline l < df) > 0) {
            if (l ~ /^@@/) { dh = 1; continue }
            if (dh != 1 || l !~ /^\+/) continue
            k = fkey(substr(l, 2)); if (k != "") credit[k]++
          }
          close(df)
          while ((getline l < bf) > 0) { k = l; sub(/,$/, "", k); base[k] = 1 }; close(bf)
          # Parse the manifest as it is now. Fail closed: any line outside the seeded shape, a repeated header key, a second seeded_files block, a row anywhere but the first top-level seeded_files block, or a block that never closes makes valid 0, and then every changed line counts.
          valid = 1; st = 0; nb = 0; n = 0
          while ((getline l < wf) > 0) w[++n] = l
          close(wf)
          if (n < 2 || w[1] != "{" || w[n] != "}") valid = 0
          for (i = 2; i < n && valid; i++) {
            l = w[i]
            if (st == 1) {
              if (rowkey(l) != "") okrow[i] = 1
              else if (l == "  }" || l == "  },") st = 2
              else valid = 0
            } else if (l == "  \"seeded_files\": {") { if (nb++) valid = 0; st = 1 }
            else if (hdr(l)) { k = l; sub(/^  "/, "", k); sub(/".*$/, "", k); if (k in hk) valid = 0; hk[k] = 1 }
            else valid = 0
          }
          if (st != 2) valid = 0
          if (!valid) for (i in okrow) delete okrow[i]
        }
        /^@@/ { hdrseen = 1; ln = $0; sub(/^@@ -[0-9,]+ \+/, "", ln); sub(/[ ,].*$/, "", ln); nl = ln + 0; next }
        hdrseen != 1 || $0 !~ /^[-+]/ { next }
        { sg = substr($0, 1, 1); t = substr($0, 2)
          cur = (sg == "+") ? nl++ : 0
          if (valid) {
            fk = fkey(t)
            if (fk != "") {
              if (sg == "+") next
              if (credit[fk] > 0) { credit[fk]--; next }
            }
            rk = rowkey(t)
            # A row is free only as an added line, at a seeded-block position, verified, not on the base, and once per path. A deleted row counts.
            if (sg == "+" && rk != "" && (cur in okrow) && (rk in v)) {
              u = t; sub(/,$/, "", u)
              r = rk; sub(/^[0-9a-f]+ /, "", r)
              if (!(u in base) && !(r in seen)) { seen[r] = 1; next }
            }
          }
          cnt++; b += length($0) + 1 }
        END { sw = int((b + 4095) / 4096); if (sw > cnt) cnt = sw; print cnt + 0 }' "$tmp/mf.diff") || die "cannot weigh $mfp"
      if [ "$mf_w" = 0 ]; then printf '%s\n' "$mfp" >> "$tmp/lock.txt"
      else
        awk -F '\t' -v mfp="$mfp" -v w="$mf_w" 'BEGIN { OFS = "\t" } { p = $0; sub(/^[^\t]*\t/, "", p); if (p == mfp) print w, p; else print }' "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot weigh $mfp"
        mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
      fi
    fi
    if grep -Fq -- "$tab$bl" "$tmp/counted.txt" && git diff --quiet HEAD -- "$bl" 2> /dev/null && [ -f "$bl" ] && [ ! -L "$bl" ]; then
      git show "HEAD:$bl" > "$tmp/bl.head" 2> /dev/null || die "cannot read $bl at HEAD"
      bl_ok=1
      [ "$(head -n 1 "$tmp/bl.head")" = '# templatecentral gate baseline v3' ] || bl_ok=0
      [ -n "$(tail -n +2 "$tmp/bl.head")" ] || bl_ok=0
      bl_bad=$(tail -n +2 "$tmp/bl.head" | baseline_rows_bad) || die "cannot check the rows of $bl"
      [ -z "$bl_bad" ] || bl_ok=0
      # Present at the merge base: every line it had must still be there word for word, so only rows were added; a changed, loosened or deleted row counts the whole file.
      if [ "$bl_ok" = 1 ] && git cat-file -e "$mb:$bl" 2> /dev/null; then
        git show "$mb:$bl" > "$tmp/bl.base" 2> /dev/null || die "cannot read $bl at the merge base"
        # grep exits 0 (a base line is gone: loosened), 1 (none gone) or 2 (an error); an error must not read as append-only.
        bl_rc=0
        bl_gone=$(grep -vxFf "$tmp/bl.head" "$tmp/bl.base") || bl_rc=$?
        case "$bl_rc" in 0 | 1) ;; *) die "cannot compare $bl with the merge base" ;; esac
        [ -z "$bl_gone" ] || bl_ok=0
      fi
      if [ "$bl_ok" = 1 ]; then printf '%s\n' "$bl" >> "$tmp/lock.txt"; fi
    fi
    if [ -s "$tmp/lock.txt" ]; then
      awk -F '\t' 'NR == FNR { s[$0] = 1; next } { p = $0; sub(/^[^\t]*\t/, "", p); if (p in s) next; print }' "$tmp/lock.txt" "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot drop the harness records"
      left=$(($(wc -l < "$tmp/counted.txt") - $(wc -l < "$tmp/kept.txt")))
      mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
      printf 'check-change-size: bootstrap: %s harness record(s) are not counted (hashed requirements lock, harness.json, the adoption gate-baseline.txt).\n' "$left" >&2
    fi
  fi
fi

# A scratch git directory that shares the object store but has no info/attributes, so a local attributes line cannot mark a file generated.
git init -q --bare "$tmp/attr.git" > /dev/null 2> "$tmp/err.txt" || die "cannot create a scratch git directory: $(head -n 1 "$tmp/err.txt")"
objdir=$(git rev-parse --path-format=absolute --git-path objects 2> "$tmp/err.txt") || die "cannot find the object store: $(head -n 1 "$tmp/err.txt")"
printf '%s\n' "$objdir" > "$tmp/attr.git/objects/info/alternates" || die "cannot link the object store"
rm -f "$tmp/attr.git/info/attributes"

cut -f2- "$tmp/counted.txt" | tr '\n' '\0' > "$tmp/paths.z"
: > "$tmp/generated.txt"
if [ -s "$tmp/paths.z" ]; then
  git --git-dir="$tmp/attr.git" -c core.attributesFile=/dev/null -c core.quotepath=false check-attr --source="$mb" -z linguist-generated --stdin < "$tmp/paths.z" > "$tmp/attr.z" 2> "$tmp/err.txt" || die "git check-attr failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
  while IFS= read -r -d '' apath && IFS= read -r -d '' _attr && IFS= read -r -d '' aval; do
    case "$aval" in
      set | true) printf '%s\n' "$apath" >> "$tmp/generated.txt" ;;
    esac
  done < "$tmp/attr.z"
fi
if [ -s "$tmp/generated.txt" ]; then
  awk -F '\t' 'NR == FNR { g[$0] = 1; next } { p = $0; sub(/^[^\t]*\t/, "", p); if (!(p in g)) print }' "$tmp/generated.txt" "$tmp/counted.txt" > "$tmp/kept.txt" || die "cannot drop generated files"
  mv "$tmp/kept.txt" "$tmp/counted.txt" || die "cannot update the counted list"
fi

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
