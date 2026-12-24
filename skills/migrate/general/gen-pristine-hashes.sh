#!/usr/bin/env bash
# Maintainer tool, run at release time from a templateCentral checkout: writes pristine-hashes.txt beside this script.
# Usage: gen-pristine-hashes.sh [--check]
# One line per file shipped by a released version: <sha256><TAB><version><TAB><project path>.
# harness-refresh.sh treats a project file as pristine only when its hash is on this list, so a file seeded by a released version
# can be replaced and every other file is kept. Source: template.manifest and the files it names, read from every git tag vN.N.N.
# A tag without a template.manifest (before 7.0.0) shipped its seeded files as code blocks in the scaffold docs: the first fenced block after a **`path`** or ### `path` line is that path's body, and every such body is listed like a manifest file (one row per distinct body, so each stack's variant is covered). harness-kit*.md names only seeded files, so each of its **`path`** blocks counts; its headings and every other doc under skills/scaffold also hold app source, so only a path a refresh can plan counts there. harness.json is never listed.
# A file that harness-refresh.sh plans from a stack's own template tree (STACK_OWNED) is listed from every release that shipped it, as a file or as a doc block.
# Retired files: a path with a "-" row in the hand-written part of superseded-seeded.txt is retired. Every body of it that any tag shipped is written as a "-" row between the BEGIN/END generated markers in that file, so harness-refresh.sh removes the file whatever release seeded it. --check fails when those rows are out of date.
# A file that carries a __TC_ placeholder is listed as a fourth-column "masked" row: the hash of the template with its __TC_ lines removed. harness-refresh.sh uses it to prove the project's text is unedited release text, apart from the placeholder values it filled in.
# A retired file (a "-" row in superseded-seeded.txt) is left out too: that list removes it, so a pristine row would never be read.
# A file with # tc-only blocks is listed once per distinct stripped form (strip-stack-blocks.sh, one run per stack), never raw; a file without them is listed once.
# Run it after each release tag exists (the tag carries the files to hash) and commit the result. --check exits 1 when the committed list is out of date.
# Needs bash 3.2+, git, awk, sort, and shasum or sha256sum.
set -u

die() { echo "gen-pristine-hashes: $1" >&2; exit 2; }
TAB=$(printf '\t')
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi | cut -d' ' -f1; }

CHECK=0
case "${1:-}" in
  '') ;;
  --check) CHECK=1 ;;
  *) die "usage: gen-pristine-hashes.sh [--check]" ;;
esac

src=${BASH_SOURCE[0]:-$0}
if ! GEN=$(cd -- "$(dirname -- "$src")" 2>/dev/null && pwd -P); then die "cannot locate the script directory"; fi
OUT=$GEN/pristine-hashes.txt
REPO=$(git -C "$GEN" rev-parse --show-toplevel 2>/dev/null) || die "not inside a git checkout"
SHARED=skills/scaffold/shared
# The trees tc-copy.sh and harness-refresh.sh copy from (template-tail is appended to AGENTS.md, never a file).
# The destination is the manifest path minus its tree, as in both of them.
TREES="template template-ts template-py template-settings-ts template-settings-py template-late template-ci/github-ts template-ci/github-py template-ci/azure template-ci/azure-ts template-ci/azure-py"

# Files harness-refresh.sh adds to its plan from a stack's template tree, as <stack>/<project path>. pristine-history.test.sh fails when the refresh plans a path that has no row.
STACK_OWNED="nextjs/scripts/check-route-logging.mjs"

# The stacks a template is stripped for, the same list strip-stack-blocks.sh accepts. Every stripped form a project can hold is pristine.
STACKS="nestjs nextjs vite-react fastapi"
# The strip tc-copy.sh runs, taken from this checkout: a tag's file without tc markers passes through unchanged, so old tags are unaffected.
STRIP=$REPO/$SHARED/strip-stack-blocks.sh
[ -f "$STRIP" ] || die "strip-stack-blocks.sh is missing at $STRIP"

TMP=$(mktemp "${TMPDIR:-/tmp}/pristine.XXXXXX") || die "cannot create a temp file"
trap 'rm -f "$TMP" "$TMP.plan" "$TMP.sup" "$TMP.hand" "$TMP.retired" "$TMP.gen" "$TMP.supout" "$TMP.out" "$TMP.all" "$TMP.dests" "$TMP.src" "$TMP.strip" "$TMP.failed" "$TMP.blk"' EXIT

# Every path a refresh of this checkout can plan: the manifest's destinations and the stack-owned files.
{
  [ ! -f "$REPO/$SHARED/template.manifest" ] || awk -v sel="$TREES" '
    BEGIN { n = split(sel, s, " ") }
    /^#/ || NF == 0 { next }
    { for (i = 1; i <= n; i++) if (index($1, s[i] "/") == 1) { p = substr($1, length(s[i]) + 2); sub(/[.]tmpl$/, "", p); print p; next } }
  ' "$REPO/$SHARED/template.manifest"
  for f in $STACK_OWNED; do printf '%s\n' "${f#*/}"; done
} >"$TMP.plan"

# Release order (5.2.0 before 5.10.0), so the earliest version that shipped a body is the one a row names.
HASHCMD="sha256sum"; command -v shasum >/dev/null 2>&1 && HASHCMD="shasum -a 256"
for tag in $(git -C "$REPO" tag --list 'v[0-9]*.[0-9]*.[0-9]*' | LC_ALL=C sort -t. -k1.2,1n -k2,2n -k3,3n); do
  ver=${tag#v}
  for f in $STACK_OWNED; do
    path=skills/scaffold/${f%%/*}/template/${f#*/}
    git -C "$REPO" cat-file -e "$tag:$path" 2>/dev/null || continue
    git -C "$REPO" show "$tag:$path" >"$TMP.src" 2>/dev/null || die "cannot read $tag:$path"
    printf '%s\t%s\t%s\n' "$(sha <"$TMP.src")" "$ver" "${f#*/}" >>"$TMP"
  done
  if ! man=$(git -C "$REPO" show "$tag:$SHARED/template.manifest" 2>/dev/null); then
    # Before the manifest: the bodies are the fenced blocks of the scaffold docs, one row per labelled block.
    for doc in $(git -C "$REPO" ls-tree -r --name-only "$tag" -- skills/scaffold | grep -E "[.]md$"); do
      kit=0
      case "$doc" in "$SHARED"/harness-kit*) kit=1 ;; esac
      # Each block is hashed on its own and the row is written with its own label, so a block with no body (no row) cannot shift a later row.
      git -C "$REPO" show "$tag:$doc" 2>/dev/null | awk -v shacmd="$HASHCMD | cut -c1-64" -v v="$ver" -v blk="$TMP.blk" -v kit="$kit" '
        FILENAME != "-" { plan[$0] = 1; next }
        /^```/ {
          if (inb) {
            close(blk)
            if (got && lab != ".claude/harness.json") { cmd = "(" shacmd ") < \"" blk "\""; if ((cmd | getline h) > 0) printf "%s\t%s\t%s\n", h, v, lab; close(cmd) }
            inb = 0; got = 0; lab = ""; next
          }
          if (lab != "") { inb = 1; printf "" > blk; next }
        }
        !inb {
          if (match($0, /^[*][*]`[^` ]+`[*][*]/)) { lab = substr($0, 4, RLENGTH - 6); if (!kit && !(lab in plan)) lab = "" }
          else if ($0 ~ /^#+ /) { lab = ""; if (match($0, /^#+ `[^` ]+`/)) { l = substr($0, index($0, "`") + 1, RLENGTH - index($0, "`") - 1); if (l in plan) lab = l } }
          next
        }
        { got = 1; print > blk }
      ' "$TMP.plan" - >>"$TMP"
    done
    continue
  fi
  printf '%s\n' "$man" | awk -v sel="$TREES" '
    BEGIN { n = split(sel, s, " ") }
    /^#/ || NF == 0 { next }
    { for (i = 1; i <= n; i++) if (index($1, s[i] "/") == 1) { print $1 "\t" substr($1, length(s[i]) + 2) "\t" ($3 == "-" ? "plain" : "masked"); next } }
  ' | while IFS="$TAB" read -r path rel kind; do
    dest=${rel%.tmpl}
    git -C "$REPO" cat-file -e "$tag:$SHARED/$path" 2>/dev/null || continue
    git -C "$REPO" show "$tag:$SHARED/$path" >"$TMP.src" 2>/dev/null || { : >"$TMP.failed"; break; }
    if [ "$kind" = masked ]; then
      # A placeholder file is proven by its text without the __TC_ lines (the project filled those in); the row carries "masked" in column 4.
      printf '%s\t%s\t%s\tmasked\n' "$(awk 'index($0, "__TC_") == 0' "$TMP.src" | sha)" "$ver" "$dest"
      continue
    fi
    if grep -qE '^[[:space:]]*#[[:space:]]*tc-(only|end)' -- "$TMP.src"; then
      # A file with tc-only blocks ships stripped: one row per distinct stripped form, one per stack. The raw bytes never reach a project.
      for st in $STACKS; do
        if ! bash "$STRIP" "$st" "$TMP.src" >"$TMP.strip" 2>/dev/null; then
          echo "gen-pristine-hashes: $tag:$SHARED/$path: tc-only blocks do not resolve for $st" >&2
          : >"$TMP.failed"; break 2
        fi
        printf '%s\t%s\t%s\n' "$(sha <"$TMP.strip")" "$ver" "$dest"
      done
    else
      printf '%s\t%s\t%s\n' "$(sha <"$TMP.src")" "$ver" "$dest"
    fi
  done >>"$TMP"
  [ -e "$TMP.failed" ] && die "a released template does not resolve; no list written"
done

# Every path a covered tag's manifest can produce, for --check.
awk -F "$TAB" '{ print $3 }' "$TMP" | LC_ALL=C sort -u >"$TMP.dests"

# One line per hash and path, keeping the earliest version that shipped it.
# A retired file ("-" in superseded-seeded.txt: no replacement) is dropped by that list, so a pristine row for the same hash and path is dead weight.
# No superseded-seeded.txt means no retired rows (a checkout or fixture without the list). A file that exists must be readable and well formed: a data line is sha256, path, replacement, versions, tab separated.
SUPERSEDED=$GEN/superseded-seeded.txt
# -e is false for a dangling symlink; -L catches it so the readable-file check below fails instead of the list being read as absent.
if [ -e "$SUPERSEDED" ] || [ -L "$SUPERSEDED" ]; then
  [ -f "$SUPERSEDED" ] && [ -r "$SUPERSEDED" ] || die "$SUPERSEDED is not a readable file"
  awk -F "$TAB" '/^#/ || NF == 0 { next } NF != 4 || $1 !~ /^[0-9a-f]{64}$/ { bad = 1 } END { exit bad }' "$SUPERSEDED" || die "$SUPERSEDED has a line that is not 'sha256<TAB>path<TAB>replacement<TAB>versions'"
else
  SUPERSEDED=/dev/null
fi
awk -F "$TAB" '!seen[$1 FS $3]++' "$TMP" | LC_ALL=C sort -t "$TAB" -k3,3 -k1,1 >"$TMP.all"
# The hand-written part of the list is everything outside the generated block; its "-" rows name the retired paths.
GBEGIN='# BEGIN generated retired rows (gen-pristine-hashes.sh writes these; do not edit by hand)'
GEND='# END generated retired rows'
awk -v b="$GBEGIN" -v e="$GEND" '$0 == b { skip = 1; next } $0 == e { skip = 0; next } !skip' "$SUPERSEDED" >"$TMP.hand"
# Every body of a retired path that any release shipped, earliest version first: a "-" row each, unless the hand part already has that hash.
awk -F "$TAB" '
  FILENAME == ARGV[1] { if ($0 !~ /^#/ && $3 == "-") { ret[$2] = 1; have[$1 FS $2] = 1 } next }
  ($3 in ret) && !(($1 FS $3) in have) { printf "%s\t%s\t-\t%s\n", $1, $3, $2 }
' "$TMP.hand" "$TMP.all" | LC_ALL=C sort -t "$TAB" -k2,2 -k1,1 >"$TMP.gen"
awk -F "$TAB" 'FILENAME == ARGV[1] { if ($0 !~ /^#/ && $3 == "-") retired[$1 FS $2] = 1; next } FILENAME == ARGV[2] { retired[$1 FS $2] = 1; next } !(($1 FS $3) in retired)' "$TMP.hand" "$TMP.gen" "$TMP.all" >"$TMP.out"
if [ -f "$SUPERSEDED" ]; then
  { cat "$TMP.hand"; if [ -s "$TMP.gen" ]; then printf '%s\n' "$GBEGIN"; cat "$TMP.gen"; printf '%s\n' "$GEND"; fi; } >"$TMP.supout"
fi
bad=$(awk -F "$TAB" '$3 ~ /^(template(-[a-z]+)?|template-ci\/.*|github-(ts|py)|azure(-ts|-py)?)\// { print $3 }' "$TMP.out" | head -n 3)
if [ -n "$bad" ]; then die "a listed path still carries its tree name: $bad"; fi
if [ ! -s "$TMP.out" ]; then die "no tagged release with a template.manifest found; fetch the tags first"; fi

if [ "$CHECK" -eq 1 ]; then
  if [ -f "$OUT" ]; then
    stray=$(awk -F "$TAB" 'NR == FNR { d[$1] = 1; next } !($3 in d) { print $3 }' "$TMP.dests" "$OUT" | head -n 3)
    if [ -n "$stray" ]; then
      echo "pristine-hashes.txt lists a path no tagged manifest can produce: $stray" >&2
      exit 1
    fi
  fi
  if [ -f "$SUPERSEDED" ] && ! cmp -s "$TMP.supout" "$SUPERSEDED"; then
    echo "superseded-seeded.txt generated rows are out of date; run gen-pristine-hashes.sh and commit the result" >&2
    exit 1
  fi
  if cmp -s "$TMP.out" "$OUT"; then echo "pristine-hashes.txt is current"; exit 0; fi
  echo "pristine-hashes.txt is out of date; run gen-pristine-hashes.sh and commit the result" >&2
  exit 1
fi
if [ -f "$SUPERSEDED" ] && ! cmp -s "$TMP.supout" "$SUPERSEDED"; then cat "$TMP.supout" >"$SUPERSEDED" || die "cannot write $SUPERSEDED"; fi
mv -f "$TMP.out" "$OUT" || die "cannot write $OUT"
echo "wrote $OUT ($(wc -l <"$OUT" | tr -d ' ') lines)"
