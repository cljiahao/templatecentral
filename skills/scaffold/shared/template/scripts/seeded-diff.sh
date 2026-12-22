#!/usr/bin/env bash
# Seeded-file helper for the diff gates: lists the seeded files that still equal what the plugin shipped, so a gate judges only what the project changed.
# Usage: seeded-diff.sh --seeded-paths          prints those paths relative to the project folder (check-comments.sh uses it)
#        seeded-diff.sh --seeded-head [base]    prints the same paths with the project folder's prefix inside the repository (check-change-size.sh uses it); [base] is accepted and not used
# Standard: a file whose sha256 differs from its hash in .claude/harness.json counts as changed by the project and is judged; a file that still matches is skipped.
# A project with no .claude/harness.json leaves nothing out. A manifest that lists no entry, or cannot be hashed, exits 2.
# Exit 0 done, 2 environment error.
# Will not catch: a project that rewrites a seeded file and its manifest hash together, or adds a manifest entry for its own file; the ratchet pins the manifest hash of the harness scripts, not the rest.
set -uo pipefail

die() {
  printf 'seeded-diff: %s\n' "$1" >&2
  exit 2
}

here=$(cd "$(dirname "$0")" && pwd) || die "cannot find the scripts folder"

mode=${1:-}
case "$mode" in
  --seeded-paths | --seeded-head) ;;
  *) die "usage: seeded-diff.sh --seeded-paths | --seeded-head [merge-base sha]" ;;
esac
case "${2:-}" in *[!0-9a-f]*) die "usage: --seeded-head [merge-base sha]" ;; esac

root=$(cd "$here/.." && pwd) || die "cannot find the project root"
cd "$root" || die "cannot enter $root"
wd=$(mktemp -d "${TMPDIR:-/tmp}/seeded-diff.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$wd"' EXIT

mf=.claude/harness.json
: > "$wd/list.txt"
if [ -f "$mf" ] && [ ! -L "$mf" ]; then
  # Any JSON layout is read: flattened to one line, then each {origin_hash, path} pair in that key order.
  flat=$(tr -d '\r\n' < "$mf") || die "cannot read $mf"
  printf '%s' "$flat" | grep -o '"origin_hash"[[:space:]]*:[[:space:]]*"[0-9a-f]*"[[:space:]]*,[[:space:]]*"path"[[:space:]]*:[[:space:]]*"[^"]*"' | sed 's/.*"origin_hash"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)"/\1 \2/' > "$wd/entries.txt" || true
  [ -s "$wd/entries.txt" ] || die "$mf lists no seeded file in the one-line entry shape"
  while IFS=' ' read -r want p; do
    case "$p" in /* | *..* | "") continue ;; esac
    if [ ! -f "$p" ] || [ -L "$p" ]; then continue; fi
    if command -v shasum > /dev/null 2>&1; then
      have=$(shasum -a 256 -- "$p" | cut -d' ' -f1) || die "cannot hash $p"
    else
      have=$(sha256sum -- "$p" | cut -d' ' -f1) || die "cannot hash $p"
    fi
    if [ "$have" = "$want" ]; then printf '%s\n' "$p" >> "$wd/list.txt"; fi
  done < "$wd/entries.txt"
fi

prefix=""
if [ "$mode" = --seeded-head ]; then
  git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository"
  prefix=$(git rev-parse --show-prefix 2> /dev/null) || die "cannot read the project folder inside the repository"
fi
while IFS= read -r f; do printf '%s%s\n' "$prefix" "$f"; done < "$wd/list.txt"
