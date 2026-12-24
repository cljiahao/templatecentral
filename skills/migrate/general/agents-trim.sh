#!/usr/bin/env bash
# agents-trim.sh <project-dir> — bring an existing project's AGENTS.md to the lean v8 shape.
#
# What it does, in order:
#   1. Removes the templateCentral-generated `## Skills` section when its text, ignoring whitespace, table alignment and emphasis marks, equals a section a past
#      release seeded (a row for the project's stack in superseded-agents-skills.txt: raw hash or formatting-blind hash). A section the project edited stays, and a NOTE says so.
#   2. Commands (fastapi): with scripts/gate-baselined.sh present, a plain `ruff check` or `pyright` call in `## Commands` is routed through
#      `bash scripts/gate-baselined.sh lint|types -- ...`, the entry point that honours the gate baseline.
#   3. Replaces the managed tail between the protostar-tail markers (TC_PART=tail of tc-copy.sh; an older templatecentral-tail pair is read and replaced by the new one). An unmarked tail is wrapped automatically when its
#      `## AI Harness` section holds at least 3 lines a release seeded (superseded-agents-tail.txt, plus the current tail file); fewer is a NOTE that prints the exact wrap command.
#      A line inside the block that is not on that list is the project's: it moves above the block under `## Project notes kept from the old tail` and is listed,
#      never overwritten. A heading templateCentral seeds whose section holds only project lines stays where it is, heading and lines, above the block. Text outside the markers is never touched.
#   4. Writes line 1 as `<!-- protostar: ... -->` and raises an older version to the schema floor the templates ship (the line written is the higher of the existing marker and the floor, so a marker is never lowered: it is a schema floor, not the plugin version).
#   5. Re-records the AGENTS.md hash in .claude/harness.json and in .claude/.harness-base/, so the harness check sees no
#      drift. Only the AGENTS.md entry changes; no other file's record is touched.
#   6. Sizes the result against the lean target (6144 bytes). The seeded part over target is a FAIL (exit 1); a file over target only because of project-owned text is a NOTE
#      that names the project-owned bytes.
# A second run changes nothing. Exit 0 done (NOTEs are not failures), 1 when the seeded part is over target, 2 on a bad project or usage.
# AGENTS.md must be a regular file with the protostar (or older templateCentral) marker on line 1; a symlink is a NOTE and the run changes nothing.
# Tail markers that are doubled, one-sided, out of order or of two names are refused before any step, and the run changes nothing.
# Does not catch: a marker a user edits by hand. It is no longer a marker, and the text around it is read as the project's.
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
STACK=$(head -n 1 "$AG" | tr -d '\r' | sed -n -e 's/^<!-- protostar: \([a-z-]*\)@[0-9][0-9.]* -->$/\1/p' -e 's/^<!-- templateCentral: \([a-z-]*\)@[0-9][0-9.]* -->$/\1/p')
case "$STACK" in nextjs | nestjs | vite-react | fastapi) ;; *) die "AGENTS.md line 1 holds no protostar (or older templateCentral) marker naming a stack" ;; esac
# The tail markers: the new pair is written; the pair an older release wrote is read. Exact whole lines only.
BM='<!-- BEGIN:protostar-tail (managed by protostar Step G; edits inside are overwritten; put repo rules outside) -->'
EM='<!-- END:protostar-tail -->'
OBM='<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->'
OEM='<!-- END:templatecentral-tail -->'
if ! awk -v bm="$BM" -v em="$EM" -v obm="$OBM" -v oem="$OEM" '
  /^[ \t]*(```|~~~)/ { fence = !fence; next }
  !fence { t = $0; sub(/\r$/, "", t); sub(/[ \t]+$/, "", t)
    if (t == bm || t == obm) { nb++; bn = (t == bm); bl = NR }
    if (t == em || t == oem) { ne++; en = (t == em); el = NR } }
  END { exit !((nb + ne == 0) || (nb == 1 && ne == 1 && bn == en && bl < el)) }' "$AG"; then
  echo "NOTE     tail markers in AGENTS.md are not one BEGIN and one END of the same name, in order: nothing changed. Keep one protostar-tail (or templatecentral-tail) pair, then run again."
  exit 0
fi
before=$(sha "$AG")
SIZEFAIL=0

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
  # The same text with whitespace, `|`, `\`, `*`, `_` and `-` removed: what a formatter (Prettier: table padding, rewrapped lines, `*` to `_`) leaves of a seeded section.
  wantn=$(sed -n "${s},${t}p" "$AG" | tr -d '[:space:]|\\*_-' | sha)
  if awk -F'\t' -v st="$STACK" -v h="$want" -v hn="$wantn" '$1 == st && ($2 == h || $3 == hn) { f = 1 } END { exit !f }' "$LIST"; then
    tmp=$(mktemp "$P/.AGENTS.trim.XXXXXX") || die "cannot create a temp file in $P"
    # Drop the section and the blank lines after it, so the headings around it keep one blank line between them.
    if cp -p "$AG" "$tmp" && awk -v s="$s" -v e="$e" 'NR < s || NR >= e' "$AG" > "$tmp" && mv -f -- "$tmp" "$AG"; then
      echo "removed  ## Skills section (what templateCentral seeded, apart from formatting)"
    else
      rm -f -- "$tmp"; die "removing the ## Skills section failed; AGENTS.md is unchanged"
    fi
  else
    echo "NOTE     ## Skills section differs from what templateCentral seeded: left as it is. Delete it yourself if you do not want it."
  fi
fi

# Commands (fastapi): a plain `ruff check` or `pyright` in the Commands section exits 1 on an adopted tree whose findings the gate baseline forgives, so it is routed
# through scripts/gate-baselined.sh, the entry point the seeded gates use. Allow-list of the forms rewritten (every match on a line, each judged on its own): the bare tool, or
# the tool after `uv run `, `poetry run `, `pipenv run ` or `[path/]python[3] [-I] -m `, at the start of the line or after a backtick, `(`, `;`, `|`, `&&` or `$`. The wrapper goes before the
# whole command. Any other form (a path to the tool, an env prefix, another runner) is left as it is and named in a NOTE: the wrapper needs the bare tool word. A match at the start of a line that continues the previous line (it ends in a backslash) is no command start, so that line is left as it is with a NOTE. Text after a `#` is not read.
if [ "$STACK" = fastapi ] && [ -f "$P/scripts/gate-baselined.sh" ] && [ ! -L "$AG" ]; then
  tmp=$(mktemp "$P/.AGENTS.trim.XXXXXX") || die "cannot create a temp file in $P"
  cnotes=$(mktemp "$P/.AGENTS.cnotes.XXXXXX") || { rm -f -- "$tmp"; die "cannot create a temp file in $P"; }
  if cp -p "$AG" "$tmp" && awk -v nf="$cnotes" '
    # commentpos(s): column of the `#` that starts a shell comment (at the start of a word, outside quotes), or 0.
    function commentpos(s,   i, n, ch, q, esc, pv) {
      n = length(s); q = ""; esc = 0; pv = " "
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (esc) { esc = 0 }
        else if (ch == "\\" && q != "\047") esc = 1
        else if (q == "" && (ch == "\047" || ch == "\"")) q = ch
        else if (ch == q) q = ""
        else if (q == "" && ch == "#" && (pv == " " || pv == "\t")) return i
        pv = ch
      }
      return 0
    }
    function wrapline(line, ln,   out, off, c, p, len, tool, post, pre, st, ok, b, gate, nb, tb, lsb, rest, shaped, ccont) {
      out = ""; off = 0
      c = commentpos(line)
      if (!c) c = length(line) + 2
      while (match(substr(line, off + 1), /(ruff check|pyright)/)) {
        p = off + RSTART; len = RLENGTH; tool = substr(line, p, len)
        if (p > c) break
        post = substr(line, p + len, 1)
        if (post ~ /[A-Za-z0-9_.-]/) { out = out substr(line, off + 1, p + len - 1 - off); off = p + len - 1; continue }
        pre = substr(line, 1, p - 1)
        st = p; ok = 1
        if (match(pre, /((uv|poetry|pipenv) run |[.A-Za-z0-9_\/-]*python[0-9.]* (-I )?-m )$/)) st = RSTART
        else if (match(pre, /[.A-Za-z0-9_\/-]*\/$/)) { st = RSTART; ok = 0 }
        b = substr(line, 1, st - 1)
        if (b ~ /gate-baselined\.sh (lint|types) -- $/) { out = out substr(line, off + 1, p + len - 1 - off); off = p + len - 1; continue }
        if (ok && b !~ /(^|[`(;|]|&&|\$) *$/ && b !~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+$/) ok = 0
        ccont = 0
        if (ok && cont && b ~ /^[ \t]*$/ && !contcmd) { ok = 0; ccont = 1 }
        # Outside a code fence a match is a command only inside a backtick span, after a `$ ` prompt, on an indented code line, or at the start of a line (bare or after a bullet)
        # when what follows looks like arguments. Anything else is prose: left alone, with no NOTE.
        if (!fence) {
          tb = b; nb = gsub(/`/, "", tb)
          lsb = (b ~ /^[ \t]*(([-*+]|[0-9]+[.)]|\$)[ \t]+)?$/)
          rest = substr(line, p + len)
          shaped = (rest ~ /^[ \t]*$/ || rest ~ /^[ \t]+(-|\.|[A-Za-z0-9_.\/-]*\/|[A-Za-z0-9_.-]+\.(py|toml|md|txt)([ \t]|$)|(src|tests?|app|lib)([ \t]|$))/)
          if (!(nb % 2 == 1 || (lsb && (b ~ /\$[ \t]+$/ || b ~ /^(    |\t)/ || shaped)))) { out = out substr(line, off + 1, p + len - 1 - off); off = p + len - 1; continue }
        }
        if (!ok) {
          t = line; gsub(/^[ \t]+/, "", t); if (length(t) > 100) t = substr(t, 1, 97) "..."; why = ccont ? "in a form not rewritten: it continues the previous line after `\\`, so it is an argument of the command that line starts, and the wrapper must go before that whole command, on an earlier line (a wrap here would put `bash scripts/gate-baselined.sh` inside the command)" : "in a form this script does not rewrite"
          print "NOTE     Commands line " ln ", column " p " calls " tool " " why ": left as it is (" t "). Run it through `bash scripts/gate-baselined.sh " ((tool == "pyright") ? "types" : "lint") " -- <the command>` yourself, with the bare tool word (the wrapper needs it)." >> nf
          out = out substr(line, off + 1, p + len - 1 - off); off = p + len - 1; continue
        }
        gate = (tool == "pyright") ? "types" : "lint"
        out = out substr(line, off + 1, st - 1 - off) "bash scripts/gate-baselined.sh " gate " -- " substr(line, st, p + len - st)
        off = p + len - 1
      }
      return out substr(line, off + 1)
    }
    /^[[:space:]]*(```|~~~)/ { fence = !fence }
    !fence && /^## / { cmds = ($0 ~ /^## Commands[[:space:]\r]*$/) }
    # A line continues onto the next only when it ends in an odd run of backslashes (nothing after them but a CR) and is not a comment: a `#` comment ends at the newline, `\\` is a literal backslash and `\ ` escapes a space.
    # contcmd: the previous line ended `&&`, `;` or `|` before its backslash, so the continuation line starts a new command.
    function continues(s,   x, r) {
      sub(/\r$/, "", s)
      if (commentpos(s)) return 0
      if (!match(s, /\\+$/)) return 0
      return RLENGTH % 2 == 1
    }
    { cont = prevcont; contcmd = prevcmd; orig = $0 }
    cmds { $0 = wrapline($0, NR) }
    { prevcont = continues(orig); x = orig; sub(/\r$/, "", x); prevcmd = prevcont && (x ~ /(&&|;|\|)[ \t]*\\$/); print }' "$AG" > "$tmp"; then
    if ! cmp -s "$AG" "$tmp"; then
      cat "$tmp" > "$AG" && echo "rewrote  Commands: plain ruff check / pyright now run through scripts/gate-baselined.sh (the entry point that honours the gate baseline)"
    fi
    [ ! -s "$cnotes" ] || cat "$cnotes"
    rm -f -- "$tmp" "$cnotes"
  else
    rm -f -- "$tmp" "$cnotes"; die "rewriting the Commands section failed; AGENTS.md is unchanged"
  fi
fi

# The managed tail. A block already between the protostar-tail (or older templatecentral-tail) markers is replaced; an unmarked tail is wrapped first, but only when it is a templateCentral tail:
# its `## AI Harness` section must hold nothing but lines a release seeded (superseded-agents-tail.txt, plus the current tail file). Any other line inside the block is
# the project's: it is moved above the block under `## Project notes kept from the old tail` and listed, never overwritten. A tail that is not recognised stays as it is, with a NOTE.
TAILF="$HERE/../../scaffold/shared/template-tail/AGENTS-tail.md"
KNOWN="$HERE/superseded-agents-tail.txt"
[ -f "$TAILF" ] && [ -f "$KNOWN" ] || die "cannot find the tail file or superseded-agents-tail.txt"
prep=$(mktemp "$P/.AGENTS.prep.XXXXXX") || die "cannot create a temp file in $P"
rep=$(mktemp "$P/.AGENTS.rep.XXXXXX") || { rm -f -- "$prep"; die "cannot create a temp file in $P"; }
trap 'rm -f -- "$prep" "$rep"; [ -z "${tdir:-}" ] || rm -rf -- "$tdir"' EXIT
awk -v minseeded=3 -v known="$KNOWN" -v tailf="$TAILF" -v bm="$BM" -v em="$EM" -v obm="$OBM" -v oem="$OEM" -v out="$prep" -v rep="$rep" '
  function norm(s) { sub(/\r$/, "", s); sub(/[ \t]+$/, "", s); gsub(/type-check \((`[^`]*`|[^)]*)\)/, "type-check (@TC@)", s); gsub(/type-check `[^`]*`/, "type-check (@TC@)", s); return s }
  function isfence(s) { return s ~ /^[ \t]*(```|~~~)/ }
  function isknown(s) { return s != "" && !isfence(s) && (s in K) }
  function plain(s) { sub(/\r$/, "", s); return s }
  BEGIN {
    while ((getline l < known) > 0) if (l !~ /^@@/) K[l] = 1
    while ((getline l < tailf) > 0) { l = norm(l); if (l != "") K[l] = 1 }
  }
  { L[NR] = $0 }
  END {
    n = NR
    for (i = 1; i <= n; i++) { F[i] = fence; if (isfence(L[i])) fence = !fence }
    for (i = 1; i <= n; i++) {
      if (F[i] || isfence(L[i])) continue
      t = plain(L[i]); sub(/[ \t]+$/, "", t)
      if (t == bm || t == obm) { nb++; if (!bl) bl = i }
      if (t == em || t == oem) { ne++; if (!el) el = i }
      if (t ~ /^## AI Harness$/ && !h) h = i
    }
    mode = ""
    if (nb == 0 && ne == 0) {
      if (!h) { print "STATUS\tnoheading" > rep; exit }
      stop = n + 1; body = 0; lastany = h
      for (i = h + 1; i <= n; i++) {
        t = norm(L[i])
        if (t == "") continue
        if (!F[i] && !isfence(L[i])) {
          if (t ~ /^##? / && !(t in K)) { stop = i; break }
          if (t ~ /^<!--/ && !(t in K) && t !~ /^<!-- Per-repo/) { stop = i; break }
          if (isknown(t)) body++
        }
        lastany = i
      }
      if (body < minseeded) { print "STATUS\tarbitrary\t" h "\t" lastany "\t" body > rep; exit }
      mode = "wrap"; lo = h + 1; hi = lastany
    } else if (nb == 1 && ne == 1 && bl < el) { mode = "marked"; lo = bl + 1; hi = el - 1 }
    else { print "STATUS\tmalformed" > rep; exit }
    # A seeded heading whose section holds only project lines (no line a release seeded) is the project'"'"'s section: it stays in place, heading and lines, above the block.
    sec = 0
    for (i = lo; i <= hi; i++) {
      t = norm(L[i])
      if (t == "") { S[i] = sec; continue }
      if (!F[i] && !isfence(L[i]) && t ~ /^## /) { sec++; SH[sec] = i; SK[sec] = isknown(t); SB[sec] = 0; SP[sec] = 0; SE[sec] = i }
      else if (sec) { if (isknown(t)) SB[sec]++; else SP[sec]++; SE[sec] = i }
      S[i] = sec
    }
    for (k = 1; k <= sec; k++) KIP[k] = (SK[k] && SB[k] == 0 && SP[k] > 0)
    head = ""; np = 0; prevk = 0; nip = 0
    for (i = lo; i <= hi; i++) {
      t = norm(L[i])
      if (t == "") continue
      if (S[i] && KIP[S[i]]) { if (i > SH[S[i]]) { nip++; IPL[nip] = i } ; continue }
      if (!F[i] && !isfence(L[i]) && t ~ /^## /) head = t
      if (isknown(t)) continue
      np++; PL[np] = plain(L[i]); PN[np] = i; PH[np] = (head == "" ? "the managed tail" : head)
    }
    start = (mode == "wrap") ? h : bl
    pe = start - 1
    while (pe > 0 && norm(L[pe]) == "") pe--
    for (i = 1; i <= pe; i++) print L[i] > out
    if (pe > 0) print ((pe + 1 < start) ? L[pe + 1] : "") > out
    for (k = 1; k <= sec; k++) if (KIP[k]) {
      if (ipdone++) print "" > out
      print plain(L[SH[k]]) > out
      for (i = SH[k] + 1; i <= SE[k]; i++) { print L[i] > out; if (norm(L[i]) != "") print "INPLACE\t" i "\t" plain(L[i]) >> rep }
    }
    if (nip) print "" > out
    if (np) {
      print "## Project notes kept from the old tail" > out
      print "" > out
      print "These lines sat inside the templateCentral-managed tail, which is overwritten. They are kept here: fold each into the right section above, then delete this heading." > out
      cur = ""
      for (k = 1; k <= np; k++) {
        if (PH[k] != cur) { cur = PH[k]; print "" > out; print "### Was under \"" cur "\"" > out; print "" > out }
        else if (PN[k] != PN[k - 1] + 1) print "" > out
        print PL[k] > out
        print "KEEP\t" PN[k] "\t" PL[k] >> rep
      }
      print "" > out
    }
    if (mode == "wrap") {
      print bm > out; print "" > out; print em > out
      for (i = hi + 1; i <= n; i++) print L[i] > out
      print "STATUS\twrapped\t" h "\t" hi >> rep
    } else {
      for (i = start; i <= n; i++) print L[i] > out
      print "STATUS\tmarked" >> rep
    }
  }' "$AG" || { echo "NOTE     could not read the tail of AGENTS.md: left as it is."; }
st=$(awk -F'[\t]' '$1 == "STATUS" { print $2; exit }' "$rep")
case "$st" in
  wrapped | marked)
    tdir=$(mktemp -d "$P/.agents-trim.XXXXXX") || die "cannot create a temp folder in $P"
    cp -p "$prep" "$tdir/AGENTS.md"
    if out=$(TC_STACK="$STACK" TC_PART=tail TC_CI="" bash "$COPY" "$tdir" 2>&1); then
      if ! cmp -s "$AG" "$tdir/AGENTS.md"; then cat "$tdir/AGENTS.md" > "$AG" || die "writing AGENTS.md failed"; fi
      if [ "$st" = wrapped ]; then
        read -r wl we < <(awk -F'\t' '$1 == "STATUS" { print $3, $4; exit }' "$rep")
        echo "wrapped  the unmarked templateCentral tail (old lines ${wl}-${we}) in the protostar-tail markers"
      fi
      kept=$(grep -c '^KEEP' "$rep")
      if [ "$kept" -gt 0 ]; then
        echo "kept     $kept line(s) inside the old tail that templateCentral did not write: moved above the managed block under '## Project notes kept from the old tail':"
        awk -F'\t' '$1 == "KEEP" { t = $3; if (length(t) > 100) t = substr(t, 1, 97) "..."; print "           old line " $2 ": " t }' "$rep"
      fi
      inpl=$(grep -c '^INPLACE' "$rep")
      if [ "$inpl" -gt 0 ]; then echo "kept     $inpl project line(s) in place, under their own headings above the managed block (a heading templateCentral seeds, but holding only project text)"; fi
      echo "ok       managed tail refreshed"
    else
      echo "NOTE     tail not refreshed: $out"
    fi ;;
  arbitrary)
    hl=$(awk -F'\t' '$1 == "STATUS" { print $3; exit }' "$rep")
    he=$(awk -F'\t' '$1 == "STATUS" { print $4; exit }' "$rep")
    nk=$(awk -F'\t' '$1 == "STATUS" { print $5; exit }' "$rep")
    echo "NOTE     no protostar-tail markers, and the '## AI Harness' section (AGENTS.md lines $hl-$he) holds only ${nk:-0} line(s) templateCentral seeded (3 needed to call it templateCentral's tail): not wrapped. If those lines are the tail, run this to wrap them, then run agents-trim.sh again (lines it does not recognise are moved out, never overwritten):"
    echo "           awk -v h=$hl -v e=$he -v bm='$BM' -v em='$EM' 'NR == h { print bm; print \"\" } { print } NR == e { print \"\"; print em }' \"$AG\" > \"$AG.wrap\" && mv \"$AG.wrap\" \"$AG\" && bash \"$HERE/agents-trim.sh\" \"$P\"" ;;
  noheading)
    echo "NOTE     no protostar-tail markers and no '## AI Harness' heading: there is no generic tail to wrap. Run the kit's TC_PART=tail step to add one, or leave AGENTS.md as it is." ;;
  *)
    out=$(TC_STACK="$STACK" TC_PART=tail TC_CI="" bash "$COPY" "$P" 2>&1) && echo "ok       managed tail refreshed" || echo "NOTE     tail not refreshed: $out" ;;
esac

# The line-1 marker is the schema floor the templates ship (not the plugin version: migrate reads it as "this harness shape or later"). An older marker is raised to that floor; a
# marker at or above it is never lowered (only line 1 changes).
want=$(head -n 1 "$HERE/../../scaffold/$STACK/template-agents/AGENTS.md" 2>/dev/null | tr -d '\r' | sed -n "s/^<!-- protostar: $STACK@\([0-9][0-9.]*\) -->$/\1/p")
have=$(head -n 1 "$AG" | tr -d '\r')
hv=$(printf '%s\n' "$have" | sed -n -e "s/^<!-- protostar: $STACK@\([0-9][0-9.]*\) -->$/\1/p" -e "s/^<!-- templateCentral: $STACK@\([0-9][0-9.]*\) -->$/\1/p")
if [ -n "$want" ] && [ -n "$hv" ]; then
  top=$(printf '%s\n%s\n' "$hv" "$want" | sort -t. -k1,1n -k2,2n -k3,3n | awk 'END { print }')
  line="<!-- protostar: $STACK@$top -->"
  if [ "$have" != "$line" ]; then
    tmp=$(mktemp "$P/.AGENTS.trim.XXXXXX") || die "cannot create a temp file in $P"
    cr=""; case "$(head -n 1 "$AG")" in *$'\r') cr=$'\r' ;; esac
    if { printf '%s%s\n' "$line" "$cr"; tail -n +2 "$AG"; } > "$tmp" && cat "$tmp" > "$AG"; then rm -f -- "$tmp"; echo "updated  AGENTS.md line 1: $have -> $line"; else rm -f -- "$tmp"; die "updating the line-1 marker failed"; fi
  fi
fi

# Size against the lean target (6144 bytes). Project text is the project's: it is kept, so an over-target file caused by it is a NOTE, never a FAIL. Seeded part = the file minus the project-owned text,
# which is the `## Project notes kept from the old tail` and `## Project-Specific Notes` sections, a kept `## Skills` section, every section whose heading the stack's template does not ship, and the text after the END marker.
# A FAIL needs the seeded part itself over the target (a template section grown by a project is counted as seeded; the NOTE names the biggest).
LEAN=6144
size=$(wc -c < "$AG" | tr -d ' ')
sizes=$(LC_ALL=C awk -v tpl="$HERE/../../scaffold/$STACK/template-agents/AGENTS.md" -v bm="$BM" -v em="$EM" '
  { sub(/\r$/, "", $0) }
  BEGIN {
    while ((getline l < tpl) > 0) if (l ~ /^## /) { sub(/[ \t]+$/, "", l); S[l] = 1 }
    S["## File Layout"] = 1; S["## Rules (always)"] = 1; S["## Rules"] = 1; S["## Layout"] = 1
    delete S["## Project-Specific Notes"]
  }
  /^[ \t]*(```|~~~)/ { fence = !fence }
  !fence && $0 == bm { blk = 1; cur = "block"; own = 0 }
  { bytes = length($0) + 1 }
  !fence && /^## / && !blk { h = $0; sub(/[ \t]+$/, "", h); own = !(h in S); cur = h }
  blk { tail_b += bytes }
  !blk { if (own) { proj += bytes } else { seeded += bytes; sec[cur] += bytes } }
  !fence && $0 == em { blk = 0; own = 1; cur = "after the tail" }
  END { best = ""; for (k in sec) if (sec[k] > bmax) { bmax = sec[k]; best = k } ; printf "%d %d %d %s\n", seeded + tail_b, proj, tail_b, best }' "$AG")
# shellcheck disable=SC2086 # the four fields are split on purpose
set -- $sizes; seeded=$1; proj=$2; tailb=$3; big=${*:4}
if [ "$size" -gt "$LEAN" ] || [ "$proj" -gt 0 ]; then
  if [ "$seeded" -le "$LEAN" ]; then
    [ "$size" -le "$LEAN" ] || echo "NOTE     AGENTS.md is $size bytes, over the lean target of $LEAN, because $proj bytes of it are project-owned text (kept sections and notes: not trimmed, yours to shorten). The seeded part is $seeded bytes, inside the target; nothing to fix in it."
  else
    echo "FAIL     the seeded part of AGENTS.md is $seeded bytes after the trim, over the lean target of $LEAN (project-owned text, $proj bytes, not counted; managed tail $tailb bytes; biggest seeded section: ${big:-none}). Shorten that section, or move its text under '## Project-Specific Notes'."
    SIZEFAIL=1
  fi
fi

after=$(sha "$AG")
mf="$P/.claude/harness.json"
if [ "$before" = "$after" ]; then echo "ok       AGENTS.md unchanged; nothing to re-record"; exit "$SIZEFAIL"; fi
if [ ! -f "$mf" ] || [ -L "$mf" ]; then echo "NOTE     no .claude/harness.json: nothing to re-record"; exit "$SIZEFAIL"; fi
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
exit "$SIZEFAIL"
