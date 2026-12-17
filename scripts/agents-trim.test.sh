#!/usr/bin/env bash
# scripts/agents-trim.test.sh — the lean AGENTS.md: a fresh scaffold has no Skills list and a short tail, and agents-trim.sh brings an old-format project to the same shape.
# Usage: bash scripts/agents-trim.test.sh
# Per stack: (1) a fresh scaffold holds no `## Skills`, a tail under 1,100 bytes and the whole file under 3,100 bytes;
# (2) an old-format project (seeded Skills section, old long tail, a project note, hashes recorded) loses the Skills section and the old tail, keeps the note,
#     and its harness.json record and base snapshot match the file while every other record is untouched; a second run changes nothing;
# (2b) a 7.2.2-sized project (old stack file with Skills, project notes, the 5 KB 7.2.2 tail; 8-12 KB) migrates to at most 6 KB, the harness.json record and base snapshot match, and verify-harness.sh passes; sizes are printed;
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

# refusals
check 2 "$(bash "$TRIM" "$T/nope" > /dev/null 2>&1; echo $?)" "a missing folder exits 2"
mkdir -p "$T/nomarker"; printf '# Mine\n' > "$T/nomarker/AGENTS.md"
check 2 "$(bash "$TRIM" "$T/nomarker" > /dev/null 2>&1; echo $?)" "an AGENTS.md with no templateCentral marker exits 2"

echo "agents-trim.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
