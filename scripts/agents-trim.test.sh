#!/usr/bin/env bash
# scripts/agents-trim.test.sh — the lean AGENTS.md: a fresh scaffold has no Skills list and a short tail, and agents-trim.sh brings an old-format project to the same shape.
# Usage: bash scripts/agents-trim.test.sh
# Per stack: (1) a fresh scaffold holds no `## Skills`, a tail under 1,100 bytes and the whole file under 3,100 bytes;
# (2) an old-format project (seeded Skills section, old long tail, a project note, hashes recorded) loses the Skills section and the old tail, keeps the note,
#     and its harness.json record and base snapshot match the file while every other record is untouched; a second run changes nothing;
# (2b) a 7.2.2-sized project (old stack file with Skills, project notes, the 5 KB 7.2.2 tail; 8-12 KB) migrates to at most 6 KB, the harness.json record and base snapshot match, and verify-harness.sh passes; sizes are printed;
# (5) the managed tail is prettier-formatted: after a scaffold and after a trim (tight tail, text hard against the markers, project Skills section, CRLF file) `prettier --check AGENTS.md` passes when prettier is found
#     (PRETTIER=<bin>, prettier on PATH, an npx cache copy, or npx), the blank-line rules hold either way (one blank line after BEGIN, before END and around each tail heading), a second trim is byte-identical, and the tail names no retired hook;
# (3) an edited Skills section stays, with a NOTE, while the tail is still refreshed; (4) a tail without markers is a NOTE and the file's tail is untouched.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COPY="$REPO_ROOT/skills/scaffold/shared/tc-copy.sh"
TRIM="$REPO_ROOT/skills/migrate/general/agents-trim.sh"
FIX="$REPO_ROOT/tests/fixtures/agents-trim"
PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/agents-trim.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
BM='<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->'
EM='<!-- END:templatecentral-tail -->'

# seed <dir> <stack>: the scaffold parts that give AGENTS.md, a manifest and a base snapshot (no git, no install).
seed() {
  local d=$1 s=$2 part skill
  mkdir -p "$d"
  for part in base stack agents settings late; do
    TC_STACK=$s TC_PART=$part TC_CI="" bash "$COPY" "$d" > /dev/null 2>&1 || { echo "FAIL: seed $s part $part"; FAIL=$((FAIL + 1)); return 1; }
  done
  if [[ "${SEED_CI:-}" == 1 ]]; then TC_STACK=$s TC_PART=ci TC_CI=github bash "$COPY" "$d" > /dev/null 2>&1 || { echo "FAIL: seed $s part ci"; FAIL=$((FAIL + 1)); return 1; }; fi
  sed -i.bak 's/__TC_PROJECT_TITLE__/Demo/' "$d/AGENTS.md" && rm -f "$d/AGENTS.md.bak"
  printf '@AGENTS.md\n' > "$d/CLAUDE.md"
  case "$s" in fastapi) skill=api-verify ;; nestjs) skill=nest-verify ;; nextjs) skill=next-verify ;; *) skill=vite-verify ;; esac
  mkdir -p "$d/.claude/skills/$skill"
  printf -- '---\nname: %s\n---\n' "$skill" > "$d/.claude/skills/$skill/SKILL.md"
  if [[ "$s" == nextjs ]]; then mkdir -p "$d/.claude/skills/next-migrate"; printf -- '---\nname: next-migrate\n---\n' > "$d/.claude/skills/next-migrate/SKILL.md"; fi
  TC_STACK=$s TC_PART=tail TC_CI="" bash "$COPY" "$d" > /dev/null 2>&1 || { echo "FAIL: seed $s tail"; FAIL=$((FAIL + 1)); return 1; }
  TC_STACK=$s TC_PART=manifest TC_CI="" bash "$COPY" "$d" > /dev/null 2>&1 || { echo "FAIL: seed $s manifest"; FAIL=$((FAIL + 1)); return 1; }
  mkdir -p "$d/.claude/.harness-base" && cp "$d/AGENTS.md" "$d/.claude/.harness-base/AGENTS.md"
}
# rerecord <dir>: what an older release left: the manifest holds the file as it is on disk.
rerecord() {
  sed -i.bak "s/^\( *\"AGENTS.md\": { \"origin_hash\": \"\)[0-9a-f]*\(\", \"path\": \"AGENTS.md\" }\)/\1$(sha "$1/AGENTS.md")\2/" "$1/.claude/harness.json" && rm -f "$1/.claude/harness.json.bak"
  cp "$1/AGENTS.md" "$1/.claude/.harness-base/AGENTS.md"
}
# oldformat <dir> <stack> [skills-file]: the AGENTS.md an older release wrote, plus one project note outside the markers.
oldformat() {
  local d=$1 s=$2 sk=${3:-$FIX/$2.skills.md}
  awk -v sk="$sk" -v bm="$BM" '
    /^## Project-Specific Notes/ { while ((getline l < sk) > 0) print l; print ""; }
    $0 == bm { exit }
    { print }' "$d/AGENTS.md" > "$d/AGENTS.new"
  { printf 'Team rule: keep migrations reversible.\n\n%s\n' "$BM"; cat "$FIX/old-tail.md"; printf '%s\n' "$EM"; } >> "$d/AGENTS.new"
  mv "$d/AGENTS.new" "$d/AGENTS.md"
  rerecord "$d"
}

for s in nextjs nestjs vite-react fastapi; do
  echo "== $s"
  f="$T/$s-fresh"; seed "$f" "$s" || continue
  check 0 "$(grep -c '^## Skills' "$f/AGENTS.md")" "$s fresh: no Skills list"
  check 0 "$(grep -c 'superpowers\|caveman' "$f/AGENTS.md")" "$s fresh: no superpowers or caveman mention"
  check 1 "$(grep -c '^## AI Harness$' "$f/AGENTS.md")" "$s fresh: AI Harness pointer present"
  check 0 "$(grep -c '^## Skills Security\|^## Git Workflow' "$f/AGENTS.md")" "$s fresh: the long tail sections are gone"
  tail_bytes=$(sed -n "/^<!-- BEGIN:templatecentral-tail/,/^<!-- END:templatecentral-tail/p" "$f/AGENTS.md" | wc -c | tr -d ' ')
  check 1 "$((tail_bytes < 1100))" "$s fresh: tail is short ($tail_bytes bytes)"
  total=$(wc -c < "$f/AGENTS.md" | tr -d ' ')
  check 1 "$((total < 3100))" "$s fresh: AGENTS.md is lean ($total bytes)"
  check 1 "$(sed -n '/^<!-- BEGIN:templatecentral-tail/,$p' "$f/AGENTS.md" | grep -c 'docs/harness.md')" "$s fresh: tail points to docs/harness.md"

  # old-format project
  o="$T/$s-old"; seed "$o" "$s" || continue; oldformat "$o" "$s"
  check 1 "$(grep -c '^## Skills$' "$o/AGENTS.md")" "$s old: fixture holds the Skills section"
  check 1 "$(grep -c '^## Git Workflow' "$o/AGENTS.md")" "$s old: fixture holds the old tail"
  cp "$o/.claude/harness.json" "$T/$s-before.json"
  out=$(bash "$TRIM" "$o" 2>&1); ec=$?
  check 0 "$ec" "$s old: exit 0 ($out)"
  check 0 "$(grep -c '^## Skills$' "$o/AGENTS.md")" "$s old: Skills section removed"
  check 0 "$(grep -c '^## Skills Security\|^## Git Workflow' "$o/AGENTS.md")" "$s old: old tail removed"
  check 1 "$(grep -c 'Team rule: keep migrations reversible' "$o/AGENTS.md")" "$s old: project note kept"
  check 1 "$(grep -c '^## Project-Specific Notes' "$o/AGENTS.md")" "$s old: Project-Specific Notes kept"
  check 1 "$(grep -c '^## Rules' "$o/AGENTS.md")" "$s old: Rules kept"
  check 1 "$(grep -c '^## Commands' "$o/AGENTS.md")" "$s old: Commands kept"
  check 1 "$(grep -c "^$BM\$" "$o/AGENTS.md")" "$s old: one marker block"
  check "$(tail -n +1 "$f/AGENTS.md" | sed -n '/^<!-- BEGIN:templatecentral-tail/,$p' | shasum | cut -d' ' -f1)" "$(sed -n '/^<!-- BEGIN:templatecentral-tail/,$p' "$o/AGENTS.md" | shasum | cut -d' ' -f1)" "$s old: tail equals a fresh scaffold's tail"
  rec=$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$o/.claude/harness.json")
  check "$(sha "$o/AGENTS.md")" "$rec" "$s old: harness.json records the file as it is"
  check "$(sha "$o/AGENTS.md")" "$(sha "$o/.claude/.harness-base/AGENTS.md")" "$s old: base snapshot matches"
  check 0 "$(diff "$T/$s-before.json" "$o/.claude/harness.json" | grep -c '^>' | awk '{print ($1 == 1) ? 0 : 1}')" "$s old: only the AGENTS.md record changed"
  before=$(sha "$o/AGENTS.md")
  out=$(bash "$TRIM" "$o" 2>&1); check "$before" "$(sha "$o/AGENTS.md")" "$s old: a second run changes nothing"

  # a 7.2.2-sized project: the full old stack file (Skills list) plus the long 7.2.2 tail, 8 KB or more, markers around the tail
  v="$T/$s-v722"; SEED_CI=1 seed "$v" "$s" || continue
  { sed 's/__TC_PROJECT_TITLE__/Demo/' "$FIX/v722-$s.md"; cat "$FIX/project-notes.md"; printf '\n%s\n' "$BM"; cat "$FIX/v722-tail.md"; printf '%s\n' "$EM"; } > "$v/AGENTS.md"; rerecord "$v"
  git -C "$v" init -q -b main && git -C "$v" add -A && git -C "$v" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: scaffold"
  old_bytes=$(wc -c < "$v/AGENTS.md" | tr -d ' ')
  check 1 "$((old_bytes >= 8000 && old_bytes <= 12000))" "$s v722: old file is 8-12 KB ($old_bytes bytes)"
  check 1 "$(grep -c '^## Skills Security$' "$v/AGENTS.md")" "$s v722: fixture holds the long tail"
  out=$(bash "$TRIM" "$v" 2>&1); check 0 "$?" "$s v722: exit 0 ($out)"
  new_bytes=$(wc -c < "$v/AGENTS.md" | tr -d ' ')
  echo "size[$s]: $old_bytes -> $new_bytes bytes"
  check 1 "$((new_bytes <= 6144))" "$s v722: migrated AGENTS.md is at most 6 KB ($new_bytes bytes)"
  check 0 "$(grep -c '^## Skills$\|^## Skills Security\|^## Git Workflow\|^## Skill capture' "$v/AGENTS.md")" "$s v722: Skills list and long tail sections gone"
  check "$(sha "$v/AGENTS.md")" "$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$v/.claude/harness.json")" "$s v722: harness.json record matches the file"
  check "$(sha "$v/AGENTS.md")" "$(sha "$v/.claude/.harness-base/AGENTS.md")" "$s v722: base snapshot matches"
  vh=$(cd "$v" && bash .claude/verify-harness.sh 2>&1); check 0 "$?" "$s v722: verify-harness.sh passes (${vh##*$'\n'})"

  # project-edited Skills section
  e="$T/$s-edited"; seed "$e" "$s" || continue
  { cat "$FIX/$s.skills.md"; printf 'Project skill: /ship releases to staging.\n'; } > "$T/$s-edited.skills"
  oldformat "$e" "$s" "$T/$s-edited.skills"
  out=$(bash "$TRIM" "$e" 2>&1)
  check 1 "$(grep -c '^## Skills$' "$e/AGENTS.md")" "$s edited: Skills section kept"
  check 1 "$(grep -c '/ship releases to staging' "$e/AGENTS.md")" "$s edited: the project line kept"
  check 1 "$(grep -c '^NOTE .*Skills section differs' <<< "$out")" "$s edited: NOTE printed"
  check 0 "$(grep -c '^## Git Workflow' "$e/AGENTS.md")" "$s edited: tail still refreshed"
  check "$(sha "$e/AGENTS.md")" "$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$e/.claude/harness.json")" "$s edited: record matches"

  # old tail without markers
  n="$T/$s-nomark"; seed "$n" "$s" || continue; oldformat "$n" "$s"
  awk -v bm="$BM" -v em="$EM" '$0 != bm && $0 != em' "$n/AGENTS.md" > "$n/AGENTS.new" && mv "$n/AGENTS.new" "$n/AGENTS.md"; rerecord "$n"
  out=$(bash "$TRIM" "$n" 2>&1)
  check 0 "$(grep -c '^## Skills$' "$n/AGENTS.md")" "$s nomark: Skills section still removed"
  check 1 "$(grep -c '^## Git Workflow' "$n/AGENTS.md")" "$s nomark: unmarked tail left alone"
  check 1 "$(grep -c '^NOTE .*no templatecentral-tail markers' <<< "$out")" "$s nomark: NOTE printed"
  hl=$(grep -n '^## AI Harness' "$n/AGENTS.md" | head -1 | cut -d: -f1)
  check 1 "$(grep -c "AGENTS.md line $hl is '## AI Harness'" <<< "$out")" "$s nomark: NOTE names the exact heading line"
  check 1 "$(grep -cF "$BM" <<< "$out")" "$s nomark: NOTE prints the exact BEGIN marker"
  check 1 "$(grep -cF "$EM" <<< "$out")" "$s nomark: NOTE prints the exact END marker"
done

# ---- (5) the managed tail is prettier-formatted and a second trim changes nothing
# Prettier: PRETTIER, else prettier on PATH, else a copy in the npx cache, else npx (needs the network). None found: only the blank-line rules run.
PRET=${PRETTIER:-}
[[ -n "$PRET" ]] || PRET=$(command -v prettier || true)
if [[ -z "$PRET" ]]; then
  for c in "$HOME"/.npm/_npx/*/node_modules/.bin/prettier; do [[ -x "$c" ]] && { PRET=$c; break; }; done
fi
if [[ -z "$PRET" ]] && command -v npx > /dev/null 2>&1 && npx --yes prettier@3 --version > /dev/null 2>&1; then PRET="npx --yes prettier@3"; fi
echo "== prettier tail (prettier: ${PRET:-none, blank-line rules only})"
# pcheck <file> <description>: prettier --check passes on the managed tail block (skipped without prettier). The stack body above it is formatted by the scaffold's Step 2, not by the tail part, so only the block is checked.
pcheck() {
  [[ -n "$PRET" ]] || return 0
  local blk="$T/tail-block.md" out
  tr -d '\r' < "$1" | sed -n '/^<!-- BEGIN:templatecentral-tail/,/^<!-- END:templatecentral-tail/p' > "$blk"
  # shellcheck disable=SC2086
  out=$($PRET --no-config --no-editorconfig --check "$blk" 2>&1); check 0 "$?" "$2: prettier --check on the tail block ($out)"
}
# rules <file> <description>: blank line after BEGIN, before END and around each `## ` heading inside the tail.
rules() {
  local bad
  bad=$(tr -d '\r' < "$1" | awk -v bm="$BM" -v em="$EM" '
    { l[NR] = $0 } $0 == bm { b = NR } $0 == em { e = NR }
    END {
      if (!b || !e) { print "no markers"; exit }
      if (l[b + 1] != "") print "no blank line after BEGIN"
      if (b > 1 && l[b - 1] != "") print "no blank line before BEGIN"
      if (e < NR && l[e + 1] != "") print "no blank line after END"
      if (l[e - 1] != "") print "no blank line before END"
      for (i = b + 1; i < e; i++) if (l[i] ~ /^## /) { if (l[i - 1] != "" && i - 1 != b) print "no blank before: " l[i]; if (l[i + 1] != "") print "no blank after: " l[i] }
    }')
  check "" "$bad" "$2: blank-line rules"
}
# twice <dir> <description>: a second trim leaves AGENTS.md byte-identical.
twice() { local b; b=$(sha "$1/AGENTS.md"); bash "$TRIM" "$1" > /dev/null 2>&1; check "$b" "$(sha "$1/AGENTS.md")" "$2: a second trim changes nothing"; }
# tighten <dir>: the text an older tc-copy.sh wrote: no blank line after BEGIN, before END or around headings; project text hard against both markers.
tighten() {
  awk -v bm="$BM" -v em="$EM" '
    $0 == bm { print "Team rule: keep migrations reversible."; print; t = 1; next }
    $0 == em { print; print "Trailing team rule: ask before deleting data."; t = 0; next }
    t && $0 == "" { next }
    { print }' "$1/AGENTS.md" > "$1/AGENTS.new" && mv "$1/AGENTS.new" "$1/AGENTS.md"
}
for s in nextjs nestjs vite-react fastapi; do
  echo "== $s tail format"
  f="$T/$s-pfresh"; seed "$f" "$s" || continue
  rules "$f/AGENTS.md" "$s scaffold"; pcheck "$f/AGENTS.md" "$s scaffold"
  check 0 "$(grep -c 'type-check (`' "$f/AGENTS.md" | awk '{print ($1 == 1) ? 0 : 1}')" "$s scaffold: tail names the Stop-gate type-check"
  check 0 "$(sed -n '/^<!-- BEGIN:templatecentral-tail/,$p' "$f/AGENTS.md" | grep -c 'type-check (.*) after each edit')" "$s scaffold: tail no longer says hooks type-check after each edit"
  check 1 "$(sed -n '/^<!-- BEGIN:templatecentral-tail/,$p' "$f/AGENTS.md" | grep -c 'Stop-gate runs the type-check')" "$s scaffold: tail says the Stop-gate runs the type-check"
  # a re-run of the tail part leaves the file as it is
  b=$(sha "$f/AGENTS.md"); TC_STACK=$s TC_PART=tail TC_CI="" bash "$COPY" "$f" > /dev/null 2>&1; check "$b" "$(sha "$f/AGENTS.md")" "$s scaffold: a second tail part changes nothing"

  # tight tail with project text hard against both markers
  t="$T/$s-ptight"; seed "$t" "$s" || continue; tighten "$t"
  check 1 "$(grep -c '^Team rule: keep migrations reversible.$' "$t/AGENTS.md")" "$s tight: fixture holds the rule above BEGIN"
  out=$(bash "$TRIM" "$t" 2>&1); check 0 "$?" "$s tight: exit 0 ($out)"
  rules "$t/AGENTS.md" "$s tight"; pcheck "$t/AGENTS.md" "$s tight"
  check 1 "$(grep -c '^Team rule: keep migrations reversible.$' "$t/AGENTS.md")" "$s tight: rule above BEGIN kept"
  check 1 "$(grep -c '^Trailing team rule: ask before deleting data.$' "$t/AGENTS.md")" "$s tight: rule below END kept"
  twice "$t" "$s tight"

  # project Skills section (seeded text) plus tight tail
  k="$T/$s-pskills"; seed "$k" "$s" || continue; oldformat "$k" "$s"
  bash "$TRIM" "$k" > /dev/null 2>&1; rules "$k/AGENTS.md" "$s skills"; pcheck "$k/AGENTS.md" "$s skills"; twice "$k" "$s skills"

  # CRLF file: the tail block is rewritten, project lines keep their CRLF, a second trim changes nothing
  c="$T/$s-pcrlf"; seed "$c" "$s" || continue; tighten "$c"
  sed -i.bak 's/$/\r/' "$c/AGENTS.md" && rm -f "$c/AGENTS.md.bak"
  out=$(bash "$TRIM" "$c" 2>&1); check 0 "$?" "$s crlf: exit 0 ($out)"
  rules "$c/AGENTS.md" "$s crlf"
  check 1 "$(grep -c 'Team rule: keep migrations reversible.' "$c/AGENTS.md")" "$s crlf: project rule kept"
  twice "$c" "$s crlf"
done

# refusals
check 2 "$(bash "$TRIM" "$T/nope" > /dev/null 2>&1; echo $?)" "a missing folder exits 2"
mkdir -p "$T/nomarker"; printf '# Mine\n' > "$T/nomarker/AGENTS.md"
check 2 "$(bash "$TRIM" "$T/nomarker" > /dev/null 2>&1; echo $?)" "an AGENTS.md with no templateCentral marker exits 2"

echo "agents-trim.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
