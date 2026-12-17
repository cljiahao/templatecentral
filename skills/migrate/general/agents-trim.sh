#!/usr/bin/env bash
# agents-trim.sh <project-dir> — bring an existing project's AGENTS.md to the lean v8 shape.
#
# What it does, in order:
#   1. Removes the templateCentral-generated `## Skills` section, only when its text is byte-identical to a section a past
#      release seeded (a row for the project's stack in superseded-agents-skills.txt). A section the project edited stays,
#      and a NOTE says so. A project with no such section is left alone.
#   2. Replaces the managed tail between the templatecentral-tail markers (TC_PART=tail of tc-copy.sh). Text outside the
#      markers is never touched. A tail with no markers is a NOTE that names the exact line of `## AI Harness` and the two marker lines to insert (the wrap stays a hand step: text inside the markers is overwritten); then run this again.
#   3. Re-records the AGENTS.md hash in .claude/harness.json and in .claude/.harness-base/, so the harness check sees no
#      drift. Only the AGENTS.md entry changes; no other file's record is touched.
# A second run changes nothing. Exit 0 done (NOTEs are not failures), 2 on a bad project or usage.
# AGENTS.md must be a regular file with the templateCentral marker on line 1; a symlink is a NOTE and the run changes nothing.
set -uo pipefail

die() { echo "agents-trim: $*" >&2; exit 2; }
[ $# -eq 1 ] || die "usage: agents-trim.sh <project-dir>"
P=$1
[ -d "$P" ] || die "$P is not a directory"
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
COPY="$HERE/../../scaffold/shared/tc-copy.sh"
LIST="$HERE/superseded-agents-skills.txt"
[ -f "$COPY" ] || die "cannot find tc-copy.sh next to the plugin's skills"
[ -f "$LIST" ] || die "cannot find superseded-agents-skills.txt"
AG="$P/AGENTS.md"
if [ -L "$AG" ]; then echo "NOTE     AGENTS.md is a symlink: nothing changed. Follow the link and trim its target by hand."; exit 0; fi
[ -f "$AG" ] || die "$AG does not exist"

# sha [file]: sha256 of the file, or of stdin without one.
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$@"; else sha256sum "$@"; fi | cut -d' ' -f1; }
STACK=$(head -n 1 "$AG" | tr -d '\r' | sed -n 's/^<!-- templateCentral: \([a-z-]*\)@[0-9][0-9.]* -->$/\1/p')
case "$STACK" in nextjs | nestjs | vite-react | fastapi) ;; *) die "AGENTS.md line 1 holds no templateCentral marker naming a stack" ;; esac
before=$(sha "$AG")

# The section: from `## Skills` (outside a code fence) to the line before the next `## ` heading, trailing blank lines left out of the text.
bounds=$(awk '
  /^[[:space:]]*(```|~~~)/ { fence = !fence }
  !fence && /^## Skills[[:space:]]*$/ && !s { s = NR; next }
  s && !e && !fence && /^## / { e = NR }
  { n = NR; last[NR] = ($0 ~ /^[[:space:]]*$/) }
  END { if (!s) exit; if (!e) e = n + 1; t = e - 1; while (t > s && last[t]) t--; print s, t, e }' "$AG")
if [ -z "$bounds" ]; then
  echo "ok       no ## Skills section"
else
  # shellcheck disable=SC2086
  set -- $bounds
  s=$1 t=$2 e=$3
  want=$(sed -n "${s},${t}p" "$AG" | sha)
  if awk -F'\t' -v st="$STACK" -v h="$want" '$1 == st && $2 == h { f = 1 } END { exit !f }' "$LIST"; then
    tmp=$(mktemp "$P/.AGENTS.trim.XXXXXX") || die "cannot create a temp file in $P"
    # Drop the section and the blank lines after it, so the headings around it keep one blank line between them.
    if cp -p "$AG" "$tmp" && awk -v s="$s" -v e="$e" 'NR < s || NR >= e' "$AG" > "$tmp" && mv -f -- "$tmp" "$AG"; then
      echo "removed  ## Skills section (unchanged from what templateCentral seeded)"
    else
      rm -f -- "$tmp"; die "removing the ## Skills section failed; AGENTS.md is unchanged"
    fi
  else
    echo "NOTE     ## Skills section differs from what templateCentral seeded: left as it is. Delete it yourself if you do not want it."
  fi
fi

if grep -qE '^<!-- BEGIN:templatecentral-tail' "$AG"; then
  if out=$(TC_STACK="$STACK" TC_PART=tail TC_CI="" bash "$COPY" "$P" 2>&1); then echo "ok       managed tail refreshed"; else echo "NOTE     tail not refreshed: $out"; fi
else
  # The wrap is a human step on purpose: text inside the markers is overwritten, so the script never decides where the project's own text ends. The NOTE names the exact line.
  hl=$(awk '/^[[:space:]]*(```|~~~)/ { fence = !fence } !fence && /^## AI Harness[[:space:]]*$/ { print NR; exit }' "$AG")
  if [ -n "$hl" ]; then
    echo "NOTE     no templatecentral-tail markers: AGENTS.md line $hl is '## AI Harness'. Insert the line '<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->' above line $hl and the line '<!-- END:templatecentral-tail -->' after the last line of that tail (the end of the file when nothing of yours follows it), then run this again. Keep any rule of yours outside the two lines."
  else
    echo "NOTE     no templatecentral-tail markers and no '## AI Harness' heading: there is no generic tail to wrap. Run the kit's TC_PART=tail step to add one, or leave AGENTS.md as it is."
  fi
fi

after=$(sha "$AG")
mf="$P/.claude/harness.json"
if [ "$before" = "$after" ]; then echo "ok       AGENTS.md unchanged; nothing to re-record"; exit 0; fi
if [ ! -f "$mf" ] || [ -L "$mf" ]; then echo "NOTE     no .claude/harness.json: nothing to re-record"; exit 0; fi
if grep -q '^ *"AGENTS.md": { "origin_hash": "[0-9a-f]*", "path": "AGENTS.md" },\{0,1\}$' "$mf"; then
  tmp=$(mktemp "$P/.claude/harness.json.XXXXXX") || die "cannot create a temp file in $P/.claude"
  if cp -p "$mf" "$tmp" && sed "s/^\( *\"AGENTS.md\": { \"origin_hash\": \"\)[0-9a-f]*\(\", \"path\": \"AGENTS.md\" }\)/\1$after\2/" "$mf" > "$tmp" && mv -f -- "$tmp" "$mf"; then
    if [ -d "$P/.claude/.harness-base" ] && [ ! -L "$P/.claude/.harness-base" ] && [ ! -L "$P/.claude/.harness-base/AGENTS.md" ]; then cp -- "$AG" "$P/.claude/.harness-base/AGENTS.md"; fi
    echo "ok       re-recorded the AGENTS.md hash in .claude/harness.json"
  else
    rm -f -- "$tmp"; die "writing .claude/harness.json failed; it is unchanged"
  fi
else
  echo "NOTE     .claude/harness.json has no one-line AGENTS.md entry: run the kit's TC_PART=finish call to re-record it."
fi
exit 0
