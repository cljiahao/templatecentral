#!/usr/bin/env bash
# scripts/changelog-assemble.sh — fold changelog.d/ fragments into a new release section of
# CHANGELOG.md.
#
# Usage: bash scripts/changelog-assemble.sh [--dry-run] <version N.N.N> <date YYYY-MM-DD>
#        bash scripts/changelog-assemble.sh [--dry-run] --fold
#   Groups fragments by category (Added, Changed, Removed, Fixed, Security), sorts them by file name
#   inside a category, inserts "## [version] — date" after the [Unreleased] block, then deletes
#   the fragments. --dry-run prints the section and changes nothing.
#   Every check runs before the first write. The file is replaced by one mv of a temp file from
#   the same directory, with the same mode as before. The fragments are deleted after that mv.
#   If a delete fails, the run exits non-zero with CHANGELOG.md already updated; a re-run then
#   refuses (the version exists), so nothing is folded twice.
#   Each fragment is copied, validated by cl_content_ok (the check script's rule) and emitted
#   from that copy byte for byte: the validated text is the emitted text.
#   Refuses (non-zero, no change) on: no fragments, an invalid fragment, an existing version
#   heading, a bad version or date, CHANGELOG.md missing or a symlink, no [Unreleased] heading
#   or no release heading after it, any entry still under [Unreleased]. Entries belong in
#   fragments, so move them there first.
# --fold (no version, no date): only for a version that is not published as an immutable GitHub
#   release, because GitHub locks the tag of such a release; after that, ship a new version with a
#   release PR. Folds every fragment into
#   the EXISTING top release section, the first "## [N.N.N] — YYYY-MM-DD" after [Unreleased]: same
#   version, same date, no bump. N.N.N must equal "version" in .claude-plugin/plugin.json. An
#   entry goes at the end of its category inside that section; a category the section lacks is
#   inserted in the canonical order (Added, Changed, Removed, Fixed, Security), before the next
#   later category that the section has, else at the end. Nothing else in the file changes. Same
#   fragment validation, atomic write, delete step and refusals as above, plus: a malformed top
#   heading, a version that differs from plugin.json (missing, or not one version line), a
#   category heading that appears twice in the top section. --dry-run prints the folded section.
# Does not catch (fold): whether moving a tag is wise; fragment wording beyond cl_content_ok.
set -uo pipefail
export LC_ALL=C
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=/dev/null
. "$here/changelog-lib.sh"

die() { echo "changelog-assemble: $*" >&2; exit 1; }

dry=0 fold=0
while [[ ${1:-} == --dry-run || ${1:-} == --fold ]]; do
  if [[ $1 == --dry-run ]]; then dry=1; else fold=1; fi
  shift
done
re_v='^[0-9]+\.[0-9]+\.[0-9]+$'
re_d='^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'
if [[ $fold -eq 1 ]]; then
  [[ $# -eq 0 ]] || die "usage: changelog-assemble.sh [--dry-run] --fold (no version or date)"
else
  [[ $# -eq 2 ]] || die "usage: changelog-assemble.sh [--dry-run] <version> <date> | [--dry-run] --fold"
  version=$1 date=$2
  [[ $version =~ $re_v ]] || die "version must look like N.N.N, got '$version'"
  [[ $date =~ $re_d ]] || die "date must look like YYYY-MM-DD, got '$date'"
fi

root=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repository"
cd "$root" || die "cannot enter $root"
[[ -f CHANGELOG.md && ! -L CHANGELOG.md ]] || die "CHANGELOG.md must be a regular file"
[[ -d $CL_DIR && ! -L $CL_DIR ]] || die "$CL_DIR/ must be a directory"

work=$(mktemp -d "${TMPDIR:-/tmp}/clasm.XXXXXX") || die "mktemp failed"
new=""
trap 'rm -rf "$work"; if [[ -n $new ]]; then rm -f "$new"; fi' EXIT

if [[ $fold -eq 0 ]]; then
  awk -v v="$version" 'index($0, "## [" v "]") == 1 { f = 1 } END { exit f ? 0 : 1 }' CHANGELOG.md \
    && die "CHANGELOG.md already has a section for $version"
fi
awk '/^## \[Unreleased\]/ { u = 1; next }
     u && /^## \[/ { f = 1 }
     END { exit f ? 0 : 1 }' CHANGELOG.md \
  || die "CHANGELOG.md needs '## [Unreleased]' followed by a release heading"

cl_unreleased_entries CHANGELOG.md > "$work/entries" || die "cannot read [Unreleased]"
[[ ! -s $work/entries ]] \
  || die "CHANGELOG.md has entries under '## [Unreleased]'; move them into $CL_DIR/ fragments first"

mkdir "$work/frags" || die "mkdir failed"
find "$CL_DIR" -mindepth 1 -print0 > "$work/all" || die "cannot list $CL_DIR/"
: > "$work/names"
nfrag=0
while IFS= read -r -d '' p; do
  name=${p#"$CL_DIR"/}
  if [[ $name == README.md && -f $p && ! -L $p ]]; then continue; fi
  label=${p//[[:cntrl:]]/?}
  [[ $name != */* && ! ( -d $p && ! -L $p ) ]] \
    || die "$label: fragments cannot live in a subdirectory"
  cl_name_category "$name" >/dev/null || die "$label: not a valid fragment name"
  [[ -f $p && ! -L $p ]] || die "$label: not a valid fragment: not a regular file"
  cp -P "$p" "$work/frags/$name" || die "$label: cannot read it"
  why=$(cl_content_ok "$work/frags/$name") || die "$label: not a valid fragment: $why"
  printf '%s\n' "$name" >> "$work/names"
  nfrag=$((nfrag + 1))
done < "$work/all"
[[ $nfrag -gt 0 ]] || die "no fragments in $CL_DIR/"

LC_ALL=C sort "$work/names" > "$work/sorted" || die "sort failed"

if [[ $fold -eq 1 ]]; then
  heading=$(awk '/^## \[Unreleased\]/ { u = 1; next } u && /^## \[/ { print; exit }' CHANGELOG.md)
  re_h='^## \[([0-9]+\.[0-9]+\.[0-9]+)\] — [0-9]{4}-[0-9]{2}-[0-9]{2}$'
  [[ $heading =~ $re_h ]] \
    || die "the top release heading must be '## [N.N.N] — YYYY-MM-DD', got '${heading//[[:cntrl:]]/?}'"
  version=${BASH_REMATCH[1]}
  pj=.claude-plugin/plugin.json
  [[ -f $pj && ! -L $pj ]] || die "$pj must be a regular file"
  [[ $(grep -cE '^[[:space:]]*"version"[[:space:]]*:' "$pj") -eq 1 ]] \
    || die "$pj needs exactly one \"version\" line"
  pv=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$pj")
  [[ $pv == "$version" ]] \
    || die "top release heading $version differs from $pj version '$pv'"
  mkdir "$work/cat" || die "mkdir failed"
  for cat in $CL_CATEGORIES; do
    while IFS= read -r name; do
      [[ $name == *".$cat.md" ]] || continue
      cat "$work/frags/$name" >> "$work/cat/$cat" || die "cannot read $name"
    done < "$work/sorted"
  done
  # Fold awk: copy the file; inside the top release section, append each category's text after
  # the last non-blank line of its block, or insert a missing category before the next later
  # category present (else after the last non-blank line before the closing rule).
  # shellcheck disable=SC2016  # awk program, no shell expansion wanted
  fold_awk='
    function flush(   i, k, j, e, p, last, lim) {
      lim = m + 1
      for (i = m; i >= 1; i--) { if (S[i] !~ /^[ \t]*$/) break }
      last = i
      if (last >= 1 && S[last] ~ /^---[ \t]*$/) { lim = last; last-- ; while (last >= 1 && S[last] ~ /^[ \t]*$/) last-- }
      for (i = 1; i < lim; i++) {
        if (S[i] ~ /^### /) {
          nm = substr(S[i], 5)
          for (k = 1; k <= nc; k++) if (nm == hd[k]) {
            if (k in pos) { print "twice: " nm > "/dev/stderr"; exit 1 }
            pos[k] = i
          }
          hs[++nh] = i
        }
      }
      for (k = 1; k <= nc; k++) {
        if (txt[k] == "") continue
        if (k in pos) {
          e = lim; for (j = 1; j <= nh; j++) if (hs[j] > pos[k] && hs[j] < e) e = hs[j]
          p = e - 1; while (p > pos[k] && S[p] ~ /^[ \t]*$/) p--
          after[p] = after[p] txt[k]
        } else {
          for (j = k + 1; j <= nc; j++) if (j in pos) break
          if (j <= nc) before[pos[j]] = before[pos[j]] "### " hd[k] "\n" txt[k] "\n"
          else after[last] = after[last] "\n### " hd[k] "\n" txt[k]
        }
      }
      for (i = 1; i <= m; i++) {
        if (i in before) printf "%s", before[i]
        print S[i]
        if (i in after) printf "%s", after[i]
      }
    }
    BEGIN {
      nc = split(cats, C, " ")
      for (k = 1; k <= nc; k++) {
        hd[k] = toupper(substr(C[k], 1, 1)) substr(C[k], 2); txt[k] = ""
        f = dir "/" C[k]
        while ((getline l < f) > 0) txt[k] = txt[k] l "\n"
        close(f)
      }
    }
    mode == 0 && /^## \[Unreleased\]/ { u = 1; print; next }
    mode == 0 && u && /^## \[/ { mode = 1; S[++m] = $0; next }
    mode == 0 { print; next }
    mode == 1 && /^## \[/ { flush(); mode = 2; print; next }
    mode == 1 { S[++m] = $0; next }
    { print }
    END { if (mode == 1) flush(); exit (mode == 0 ? 1 : 0) }
  '
  new=$(mktemp "$root/CHANGELOG.md.XXXXXX") || die "mktemp failed"
  cp -p CHANGELOG.md "$new" || die "cannot copy CHANGELOG.md mode"
  awk -v cats="$CL_CATEGORIES" -v dir="$work/cat" "$fold_awk" CHANGELOG.md > "$new" 2> "$work/awkerr" \
    || die "cannot fold into the top section: $(head -c 200 "$work/awkerr")"
  if [[ $dry -eq 1 ]]; then
    awk '/^## \[Unreleased\]/ { u = 1; next } u && /^## \[/ { if (p) exit; p = 1 } p { print }' "$new"
    exit 0
  fi
  mv "$new" CHANGELOG.md || die "cannot replace CHANGELOG.md"
  new=""
  while IFS= read -r name; do
    rm -f "$CL_DIR/$name" || die "CHANGELOG.md updated but cannot delete $CL_DIR/$name"
  done < "$work/sorted"
  echo "changelog-assemble: $version: $nfrag fragment(s) folded into the existing section of CHANGELOG.md"
  exit 0
fi

{
  printf '## [%s] — %s\n' "$version" "$date"
  for cat in $CL_CATEGORIES; do
    heading="$(printf '%s' "${cat:0:1}" | tr '[:lower:]' '[:upper:]')${cat:1}"
    first=1
    while IFS= read -r name; do
      [[ $name == *".$cat.md" ]] || continue
      if [[ $first -eq 1 ]]; then printf '\n### %s\n' "$heading"; first=0; fi
      cat "$work/frags/$name" || die "cannot read $name"
    done < "$work/sorted"
  done
  printf '\n---\n\n'
} > "$work/section" || die "cannot build the section"

if [[ $dry -eq 1 ]]; then
  cat "$work/section"
  exit 0
fi

new=$(mktemp "$root/CHANGELOG.md.XXXXXX") || die "mktemp failed"
cp -p CHANGELOG.md "$new" || die "cannot copy CHANGELOG.md mode"
awk -v secf="$work/section" '
  /^## \[Unreleased\]/ { u = 1 }
  u && !done && /^## \[/ && !/^## \[Unreleased\]/ {
    while ((getline l < secf) > 0) print l
    done = 1
  }
  { print }
  END { exit done ? 0 : 1 }
' CHANGELOG.md > "$new" || die "cannot insert the section"
mv "$new" CHANGELOG.md || die "cannot replace CHANGELOG.md"
new=""
while IFS= read -r name; do
  rm -f "$CL_DIR/$name" || die "CHANGELOG.md updated but cannot delete $CL_DIR/$name"
done < "$work/sorted"
echo "changelog-assemble: $version: $nfrag fragment(s) folded into CHANGELOG.md"
