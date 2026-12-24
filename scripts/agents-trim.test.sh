#!/usr/bin/env bash
# scripts/agents-trim.test.sh — the lean AGENTS.md: a fresh scaffold has no Skills list and a short tail, and agents-trim.sh brings an old-format project to the same shape.
# Usage: bash scripts/agents-trim.test.sh [--stack nextjs|nestjs|vite-react|fastapi|rest|real]
# --stack <s> runs only the per-stack loops for that stack; --stack rest runs the sections that are not per-stack loops except the real AGENTS.md files and the refusals, which --stack real runs; no flag runs all of it. CI runs the six shards in parallel.
# Per stack: (1) a fresh scaffold holds no `## Skills`, a tail under 1,100 bytes and the whole file under 3,100 bytes;
# (2) an old-format project (seeded Skills section, old long tail, a project note, hashes recorded) loses the Skills section and the old tail, keeps the note,
#     and its harness.json record and base snapshot match the file while every other record is untouched; a second run changes nothing;
# (2b) a 7.2.2-sized project (old stack file with Skills, project notes, the 5 KB 7.2.2 tail; 8-12 KB) migrates to at most 6 KB, the harness.json record and base snapshot match, and verify-harness.sh passes; sizes are printed;
# (5) the managed tail is prettier-formatted: after a scaffold and after a trim (tight tail, text hard against the markers, project Skills section, CRLF file) `prettier --check AGENTS.md` passes when prettier is found
#     (PRETTIER=<bin>, prettier on PATH, an npx cache copy, or npx), the blank-line rules hold either way (one blank line after BEGIN, before END and around each tail heading), a second trim is byte-identical, and the tail names no retired hook;
# (3) an edited Skills section stays, with a NOTE, while the tail is still refreshed;
# (a) an old tail with no markers is recognised as templateCentral's (allow-list of seeded lines), wrapped and trimmed to the lean size, prettier-clean and idempotent;
# (b) a project line inside the old tail (wrapped or not) is moved above the block under a notes heading and named in the output, never dropped;
# (c) a tail under `## AI Harness` with fewer than 3 seeded lines is left alone, the NOTE prints a ready wrap command that works, and a file with no tail gets a NOTE;
# (r) real AGENTS.md files (scrubbed copies of seven adopted projects): no hand step, the seeded part inside 6144 bytes, project lines kept, prettier-clean, idempotent, marker never lowered, over-target size caused by project text is a NOTE not a FAIL; a prettier-formatted Skills section still matches;
# (e) the Commands section names the command that honours the gate baseline (seeded fastapi and JS stacks), and trim routes an adopted fastapi project's plain ruff check / pyright through scripts/gate-baselined.sh.
# shellcheck disable=SC2016 # the checks grep for literal backticks inside single quotes
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
COPY="$REPO_ROOT/skills/scaffold/shared/tc-copy.sh"
TRIM="$REPO_ROOT/skills/migrate/general/agents-trim.sh"
FIX="$REPO_ROOT/tests/fixtures/agents-trim"
STACKS="nextjs nestjs vite-react fastapi"; DO_REST=1; DO_REAL=1
case "${1:-}" in
  "") ;;
  --stack) case "${2:-}" in nextjs | nestjs | vite-react | fastapi) STACKS=$2; DO_REST=0; DO_REAL=0 ;; rest) STACKS=""; DO_REAL=0 ;; real) STACKS=""; DO_REST=0 ;; *) echo "agents-trim.test.sh: --stack wants nextjs, nestjs, vite-react, fastapi, rest or real" >&2; exit 2 ;; esac ;;
  *) echo "agents-trim.test.sh: unknown argument $1" >&2; exit 2 ;;
esac
PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
T=$(mktemp -d "${TMPDIR:-/tmp}/agents-trim.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
BM='<!-- BEGIN:protostar-tail (managed by protostar Step G; edits inside are overwritten; put repo rules outside) -->'
EM='<!-- END:protostar-tail -->'
# The pair an older release wrote, for the old-format fixtures.
OBM='<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->'
OEM='<!-- END:templatecentral-tail -->'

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
  { printf 'Team rule: keep migrations reversible.\n\n%s\n' "$OBM"; cat "$FIX/old-tail.md"; printf '%s\n' "$OEM"; } >> "$d/AGENTS.new"
  mv "$d/AGENTS.new" "$d/AGENTS.md"
  rerecord "$d"
}

# ---- (5) the managed tail is prettier-formatted and a second trim changes nothing
# Prettier: PRETTIER, else prettier on PATH, else a copy in the npx cache, else npx (needs the network). None found: only the blank-line rules run.
PRET=${PRETTIER:-}
[[ -n "$PRET" ]] || PRET=$(command -v prettier || true)
if [[ -z "$PRET" ]]; then
  for c in "$HOME"/.npm/_npx/*/node_modules/.bin/prettier; do [[ -x "$c" ]] && { PRET=$c; break; }; done
fi
if [[ -z "$PRET" ]] && command -v npx > /dev/null 2>&1 && npx --yes prettier@3 --version > /dev/null 2>&1; then PRET="npx --yes prettier@3"; fi
echo "== prettier tail (prettier: ${PRET:-none, blank-line rules only})"
[[ -n "$PRET" ]] || echo "SKIP: prettier --check not run: no PRETTIER, no prettier on PATH, no copy in the npx cache, and npx could not fetch prettier@3 (offline or npx missing); only the blank-line rules run"
# pcheck <file> <description>: prettier --check passes on the managed tail block (skipped without prettier). The stack body above it is formatted by the scaffold's Step 2, not by the tail part, so only the block is checked.
pcheck() {
  [[ -n "$PRET" ]] || return 0
  local blk="$T/tail-block.md" out
  tr -d '\r' < "$1" | sed -n '/^<!-- BEGIN:protostar-tail/,/^<!-- END:protostar-tail/p' > "$blk"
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
for s in $STACKS; do
  echo "== $s"
  f="$T/$s-fresh"; seed "$f" "$s" || continue
  check 0 "$(grep -c '^## Skills' "$f/AGENTS.md")" "$s fresh: no Skills list"
  check 0 "$(grep -c 'superpowers\|caveman' "$f/AGENTS.md")" "$s fresh: no superpowers or caveman mention"
  check 1 "$(grep -c '^## AI Harness$' "$f/AGENTS.md")" "$s fresh: AI Harness pointer present"
  check 0 "$(grep -c '^## Skills Security\|^## Git Workflow' "$f/AGENTS.md")" "$s fresh: the long tail sections are gone"
  tail_bytes=$(sed -n "/^<!-- BEGIN:protostar-tail/,/^<!-- END:protostar-tail/p" "$f/AGENTS.md" | wc -c | tr -d ' ')
  check 1 "$((tail_bytes < 1100))" "$s fresh: tail is short ($tail_bytes bytes)"
  total=$(wc -c < "$f/AGENTS.md" | tr -d ' ')
  check 1 "$((total < 3100))" "$s fresh: AGENTS.md is lean ($total bytes)"
  check 1 "$(sed -n '/^<!-- BEGIN:protostar-tail/,$p' "$f/AGENTS.md" | grep -c 'docs/harness.md')" "$s fresh: tail points to docs/harness.md"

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
  check "$(tail -n +1 "$f/AGENTS.md" | sed -n '/^<!-- BEGIN:protostar-tail/,$p' | shasum | cut -d' ' -f1)" "$(sed -n '/^<!-- BEGIN:protostar-tail/,$p' "$o/AGENTS.md" | shasum | cut -d' ' -f1)" "$s old: tail equals a fresh scaffold's tail"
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

  # (a) old tail without markers: recognised as templateCentral's, wrapped and trimmed to the lean tail
  n="$T/$s-nomark"; seed "$n" "$s" || continue; oldformat "$n" "$s"
  awk -v bm="$OBM" -v em="$OEM" '$0 != bm && $0 != em' "$n/AGENTS.md" > "$n/AGENTS.new" && mv "$n/AGENTS.new" "$n/AGENTS.md"; rerecord "$n"
  out=$(bash "$TRIM" "$n" 2>&1)
  check 0 "$(grep -c '^## Skills$' "$n/AGENTS.md")" "$s nomark: Skills section still removed"
  check 0 "$(grep -c '^## Git Workflow' "$n/AGENTS.md")" "$s nomark: unmarked old tail replaced"
  check 1 "$(grep -c '^wrapped ' <<< "$out")" "$s nomark: wrap reported ($out)"
  check 0 "$(grep -c '^kept ' <<< "$out")" "$s nomark: nothing of the project's moved"
  check 0 "$(grep -c '^NOTE' <<< "$out")" "$s nomark: no NOTE"
  check 1 "$(grep -c "^$BM\$" "$n/AGENTS.md")" "$s nomark: one BEGIN marker"
  check 1 "$(grep -c "^$EM\$" "$n/AGENTS.md")" "$s nomark: one END marker"
  check 1 "$(grep -c 'Team rule: keep migrations reversible' "$n/AGENTS.md")" "$s nomark: project note kept"
  check "$(sed -n '/^<!-- BEGIN:protostar-tail/,$p' "$f/AGENTS.md" | shasum | cut -d' ' -f1)" "$(sed -n '/^<!-- BEGIN:protostar-tail/,$p' "$n/AGENTS.md" | shasum | cut -d' ' -f1)" "$s nomark: tail equals a fresh scaffold's tail"
  check 1 "$(( $(wc -c < "$n/AGENTS.md") <= 6144 ))" "$s nomark: lean size"
  check "$(sha "$n/AGENTS.md")" "$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$n/.claude/harness.json")" "$s nomark: record matches"
  nb=$(sha "$n/AGENTS.md"); bash "$TRIM" "$n" > /dev/null 2>&1; check "$nb" "$(sha "$n/AGENTS.md")" "$s nomark: a second trim changes nothing"
  rules "$n/AGENTS.md" "$s nomark"; pcheck "$n/AGENTS.md" "$s nomark"

  # (b) a project line inside the old tail (unmarked, then hand-wrapped) is moved out above the block, named in the output, never dropped
  for kind in unmarked marked; do
    m="$T/$s-keep-$kind"; seed "$m" "$s" || continue; oldformat "$m" "$s"
    awk -v bm="$BM" -v em="$EM" -v kind="$kind" '
      $0 == bm && kind == "unmarked" { next } $0 == em && kind == "unmarked" { next }
      { print } /^## Git Workflow/ { print "Our rule: deploys freeze on Fridays." }
      /^## Security/ { print "Capture notes go in docs/notes.md." }' "$m/AGENTS.md" > "$m/AGENTS.new" && mv "$m/AGENTS.new" "$m/AGENTS.md"; rerecord "$m"
    out=$(bash "$TRIM" "$m" 2>&1); check 0 "$?" "$s keep $kind: exit 0"
    check 1 "$(grep -c '^Our rule: deploys freeze on Fridays.$' "$m/AGENTS.md")" "$s keep $kind: first project line kept once"
    check 1 "$(grep -c '^Capture notes go in docs/notes.md.$' "$m/AGENTS.md")" "$s keep $kind: second project line kept once"
    check 2 "$(grep -c '^kept \|^           old line ' <<< "$out" | awk '{print ($1 == 3) ? 2 : $1}')" "$s keep $kind: both lines named in the output ($out)"
    check 1 "$(grep -c 'Our rule: deploys freeze on Fridays' <<< "$out")" "$s keep $kind: output names the line"
    check 0 "$(sed -n "/^$BM\$/,/^$EM\$/p" "$m/AGENTS.md" | grep -c 'deploys freeze\|Capture notes')" "$s keep $kind: nothing of the project's inside the managed block"
    check 1 "$(grep -c '^## Project notes kept from the old tail' "$m/AGENTS.md")" "$s keep $kind: notes heading added"
    check 0 "$(grep -c '^## Git Workflow\|^## Skills Security' "$m/AGENTS.md")" "$s keep $kind: old tail sections gone"
    twice "$m" "$s keep $kind"; rules "$m/AGENTS.md" "$s keep $kind"; pcheck "$m/AGENTS.md" "$s keep $kind"
    check 1 "$(grep -c '^## Project notes kept from the old tail' "$m/AGENTS.md")" "$s keep $kind: still one notes heading after a second run"
  done

  # (c) a tail under `## AI Harness` with fewer than 3 seeded lines is not recognised: left alone, and the NOTE prints the exact wrap command
  x="$T/$s-arb"; seed "$x" "$s" || continue
  awk -v bm="$BM" '$0 == bm { exit } { print }' "$x/AGENTS.md" > "$x/AGENTS.new" && mv "$x/AGENTS.new" "$x/AGENTS.md"
  printf '## AI Harness\n\nWe run our own hooks from tools/hooks: see the wiki.\nWe also gate merges by hand.\n' >> "$x/AGENTS.md"; rerecord "$x"
  xb=$(sha "$x/AGENTS.md"); out=$(bash "$TRIM" "$x" 2>&1)
  check 1 "$(grep -c '^NOTE .*no protostar-tail markers' <<< "$out")" "$s arbitrary: NOTE printed"
  check 0 "$(grep -c 'BEGIN:protostar-tail' "$x/AGENTS.md")" "$s arbitrary: no marker added"
  check "$xb" "$(sha "$x/AGENTS.md")" "$s arbitrary: AGENTS.md is byte-identical"
  hl=$(grep -n '^## AI Harness' "$x/AGENTS.md" | head -1 | cut -d: -f1)
  check 1 "$(grep -c "lines $hl-" <<< "$out")" "$s arbitrary: NOTE names the heading line"
  # the printed command is ready to run: run it, then trim again; the foreign lines end under the notes heading, the tail is templateCentral's
  cmd=$(grep -m1 "^ *awk -v h=" <<< "$out" | sed 's/^ *//')
  check 1 "$(grep -c "mv .*AGENTS.md" <<< "$cmd")" "$s arbitrary: NOTE prints a ready command"
  (cd "$x" && eval "$cmd") > /dev/null 2>&1; check 0 "$?" "$s arbitrary: the printed command runs"
  check 1 "$(grep -c "^$BM\$" "$x/AGENTS.md")" "$s arbitrary: the command wrapped the section"
  out=$(bash "$TRIM" "$x" 2>&1); check 0 "$?" "$s arbitrary: trim after the wrap exits 0 ($out)"
  check 1 "$(grep -c '^We run our own hooks from tools/hooks' "$x/AGENTS.md")" "$s arbitrary: foreign line kept"
  check 0 "$(sed -n "/^$BM\$/,/^$EM\$/p" "$x/AGENTS.md" | grep -c 'tools/hooks')" "$s arbitrary: foreign line not inside the block"
  twice "$x" "$s arbitrary"
  # no tail at all: nothing to wrap
  y="$T/$s-nohead"; seed "$y" "$s" || continue
  awk -v bm="$BM" '$0 == bm { exit } { print }' "$y/AGENTS.md" > "$y/AGENTS.new" && mv "$y/AGENTS.new" "$y/AGENTS.md"; rerecord "$y"
  yb=$(sha "$y/AGENTS.md"); out=$(bash "$TRIM" "$y" 2>&1)
  check 1 "$(grep -c "^NOTE .*no '## AI Harness' heading" <<< "$out")" "$s noheading: NOTE printed"
  check "$yb" "$(sha "$y/AGENTS.md")" "$s noheading: AGENTS.md untouched"
done

for s in $STACKS; do
  echo "== $s tail format"
  f="$T/$s-pfresh"; seed "$f" "$s" || continue
  rules "$f/AGENTS.md" "$s scaffold"; pcheck "$f/AGENTS.md" "$s scaffold"
  check 0 "$(grep -c 'type-check (`' "$f/AGENTS.md" | awk '{print ($1 == 1) ? 0 : 1}')" "$s scaffold: tail names the Stop-gate type-check"
  check 0 "$(sed -n '/^<!-- BEGIN:protostar-tail/,$p' "$f/AGENTS.md" | grep -c 'type-check (.*) after each edit')" "$s scaffold: tail no longer says hooks type-check after each edit"
  check 1 "$(sed -n '/^<!-- BEGIN:protostar-tail/,$p' "$f/AGENTS.md" | grep -c 'Stop-gate runs the type-check')" "$s scaffold: tail says the Stop-gate runs the type-check"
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

# ---- (e) Commands name the command that honours the gate baseline
echo "== commands"
for s in $STACKS; do
  f="$T/$s-cmds"; seed "$f" "$s" || continue
  cl=$(sed -n '/^## Commands/,/^## /p' "$f/AGENTS.md")
  if [[ "$s" == fastapi ]]; then
    check 1 "$(grep -c 'gate-baselined.sh lint -- ruff check src/ test/' <<< "$cl")" "$s commands: lint through the baseline wrapper"
    check 1 "$(grep -c 'gate-baselined.sh types -- python -I -m pyright src/' <<< "$cl")" "$s commands: types through the baseline wrapper"
    check 0 "$(grep -c '` · `ruff check\|^`ruff check' <<< "$cl")" "$s commands: no plain ruff check"
  else
    check 1 "$(grep -c 'pnpm check' <<< "$cl")" "$s commands: pnpm check (wrapped lint) named"
    check 0 "$(grep -c 'pnpm lint\|eslint' <<< "$cl")" "$s commands: no plain lint command"
    check 1 "$(grep -c 'gate-baselined.sh lint -- eslint' "$REPO_ROOT/skills/scaffold/$s/template/package.json")" "$s commands: seeded check runs the baselined lint"
  fi
done
if [[ "$DO_REST" == 1 ]]; then
# an adopted fastapi project with the wrapper script: plain ruff / pyright calls in Commands are routed through it; a second trim changes nothing
for form in bash backtick; do
  a="$T/fastapi-cmd-$form"; seed "$a" fastapi || continue
  mkdir -p "$a/scripts"; : > "$a/scripts/gate-baselined.sh"
  if [[ "$form" == bash ]]; then
    awk '/^## Commands/ { print; print "```bash"; print "python src/main.py          # dev"; print ".venv/bin/python -m ruff check src/          # lint (after: pip install)"; print "pyright src/ && ruff format src/"; print "```"; skip = 1; next } skip && /^## / { skip = 0 } !skip { print }' "$a/AGENTS.md" > "$a/AGENTS.new"
  else
    awk '/^## Commands/ { print; print "`ruff check src/ test/` · `ruff format src/` · `python -m pyright src/`"; skip = 1; next } skip && /^## / { skip = 0; print "" } !skip { print }' "$a/AGENTS.md" > "$a/AGENTS.new"
  fi
  mv "$a/AGENTS.new" "$a/AGENTS.md"; rerecord "$a"
  out=$(bash "$TRIM" "$a" 2>&1)
  check 1 "$(grep -c '^rewrote  Commands' <<< "$out")" "fastapi $form: Commands rewrite reported ($out)"
  check 1 "$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md" | grep -c 'bash scripts/gate-baselined.sh lint -- .*ruff check')" "fastapi $form: ruff check wrapped"
  check 1 "$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md" | grep -c 'bash scripts/gate-baselined.sh types -- .*pyright')" "fastapi $form: pyright wrapped"
  check 1 "$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md" | grep -c 'ruff format src/')" "fastapi $form: ruff format untouched"
  check "$(sha "$a/AGENTS.md")" "$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$a/.claude/harness.json")" "fastapi $form: record matches"
  twice "$a" "fastapi $form"
done
# every allow-listed form is wrapped before the whole command; a form off the list stays as it is, with a NOTE; each match on a line is judged on its own
a="$T/fastapi-cmd-forms"; seed "$a" fastapi || true
mkdir -p "$a/scripts"; : > "$a/scripts/gate-baselined.sh"
awk '/^## Commands/ { print; print "```bash"
  print "uv run pyright src/"
  print "poetry run ruff check src/"
  print "python -I -m ruff check src/"
  print "/usr/bin/python3 -m pyright src/"
  print "bash scripts/gate-baselined.sh lint -- ruff check src/ && ruff check test/"
  print "ruff check src/ && ruff check test/ && pyright src/   # ruff check and pyright in a comment"
  print ".venv/bin/ruff check src/"
  print "npx pyright src/"
  print "FOO=1 ruff check src/"
  print "pipenv run ruff check src/"
  print "python -m pyright src/"
  print "true && ruff check src/"
  print "true; pyright src/"
  print "echo x | ruff check -"
  print "out=$(ruff check src/)"
  print "uv run \\"
  print "  ruff check src/"
  print "FOO=2 \\"
  print "  pyright src/"
  print "ruff check src/ \\"
  print ""
  print "pyright src/"
  print "```"; skip = 1; next } skip && /^## / { skip = 0; print "" } !skip { print }' "$a/AGENTS.md" > "$a/AGENTS.new" && mv "$a/AGENTS.new" "$a/AGENTS.md"; rerecord "$a"
out=$(bash "$TRIM" "$a" 2>&1)
cl=$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md")
W='bash scripts/gate-baselined.sh'
for want in "$W types -- uv run pyright src/" "$W lint -- poetry run ruff check src/" "$W lint -- python -I -m ruff check src/" "$W types -- /usr/bin/python3 -m pyright src/" \
  "$W lint -- ruff check src/ && $W lint -- ruff check test/" "$W lint -- ruff check src/ && $W lint -- ruff check test/ && $W types -- pyright src/   # ruff check and pyright in a comment"; do
  check 1 "$(grep -cxF "$want" <<< "$cl")" "fastapi forms: [$want]"
done
for keep in ".venv/bin/ruff check src/" "npx pyright src/" "FOO=1 ruff check src/"; do
  check 1 "$(grep -cxF "$keep" <<< "$cl")" "fastapi forms: unchanged [$keep]"
  check 1 "$(grep -c "^NOTE .*Commands line .*($keep)" <<< "$out")" "fastapi forms: NOTE names [$keep]"
done
for want in "$W lint -- pipenv run ruff check src/" "$W types -- python -m pyright src/" "true && $W lint -- ruff check src/" "true; $W types -- pyright src/" "echo x | $W lint -- ruff check -" \
  "out=\$($W lint -- ruff check src/)" "$W lint -- ruff check src/ \\" "$W types -- pyright src/"; do
  check 1 "$(grep -cxF -- "$want" <<< "$cl")" "fastapi forms: [$want]"
done
# a tool at the start of a backslash-continuation line is no command start: unchanged, with a NOTE
for keep in "  ruff check src/" "  pyright src/"; do
  check 1 "$(grep -cxF -- "$keep" <<< "$cl")" "fastapi forms: continuation line unchanged [$keep]"
  check 1 "$(grep -cF "left as it is (${keep#"${keep%%[! ]*}"})" <<< "$out")" "fastapi forms: NOTE for continuation [$keep]"
done
check 1 "$(grep -cxF -- "uv run \\" <<< "$cl")" "fastapi forms: continued uv run line unchanged"
check 1 "$(grep -cxF -- "FOO=2 \\" <<< "$cl")" "fastapi forms: continued env line unchanged"
check 0 "$(grep -c 'bin/bash\|run bash\|-- bash' <<< "$cl")" "fastapi forms: no wrapper spliced inside a command"
twice "$a" "fastapi forms"
# without the wrapper script the Commands stay as they are
a="$T/fastapi-cmd-noscript"; seed "$a" fastapi || true
rm -f "$a/scripts/gate-baselined.sh"
sed -i.bak 's|`bash scripts/gate-baselined.sh lint -- ruff check src/ test/`|`ruff check src/ test/`|' "$a/AGENTS.md" && rm -f "$a/AGENTS.md.bak"; rerecord "$a"
bash "$TRIM" "$a" > /dev/null 2>&1; check 1 "$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md" | grep -cF '`ruff check src/ test/`')" "fastapi no script: plain ruff check kept"

# ---- minors: marker, blank lines, trailing lines, size NOTE, every NOTE, prose, continuation rules
echo "== trim minors"
s=fastapi
# the line-1 marker is a schema floor, not the plugin version: an older marker is raised to the floor the templates ship, a newer one is never lowered; the blank lines before BEGIN collapse to one
m="$T/minor-marker"; seed "$m" "$s" || true
sed -i.bak '1s/@[0-9.]*/@1.0.0/' "$m/AGENTS.md" && rm -f "$m/AGENTS.md.bak"
awk -v bm="$BM" '$0 == bm { print ""; print "" } { print }' "$m/AGENTS.md" > "$m/AGENTS.new" && mv "$m/AGENTS.new" "$m/AGENTS.md"; rerecord "$m"
out=$(bash "$TRIM" "$m" 2>&1)
check "$(head -n 1 "$REPO_ROOT/skills/scaffold/$s/template-agents/AGENTS.md")" "$(head -n 1 "$m/AGENTS.md")" "marker: line 1 updated ($out)"
check 1 "$(grep -c '^updated  AGENTS.md line 1' <<< "$out")" "marker: update reported"
check 0 "$(awk -v bm="$BM" '$0 == bm { print (p == "" && q == "") ? 1 : 0 } { q = p; p = $0 }' "$m/AGENTS.md" | grep -c 1)" "blank lines: at most one before BEGIN"
twice "$m" "marker"
check "$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$m/.claude/harness.json")" "$(sha "$m/AGENTS.md")" "marker: record matches"
for mk in 6.1.0 8.0.0; do
  m2="$T/minor-marker-$mk"; seed "$m2" "$s" || true
  sed -i.bak "1s/@[0-9.]*/@$mk/" "$m2/AGENTS.md" && rm -f "$m2/AGENTS.md.bak"; rerecord "$m2"
  out=$(bash "$TRIM" "$m2" 2>&1)
  check "<!-- protostar: $s@$mk -->" "$(head -n 1 "$m2/AGENTS.md")" "marker $mk: a newer marker is never lowered ($out)"
  check 0 "$(grep -c '^updated  AGENTS.md line 1' <<< "$out")" "marker $mk: no update reported"
done

# wrap mode: project lines after the last seeded line of the old tail move up under their heading
for s in nextjs fastapi; do
  w="$T/minor-wrap-$s"; seed "$w" "$s" || continue; oldformat "$w" "$s"
  awk -v bm="$OBM" -v em="$OEM" '$0 != bm && $0 != em' "$w/AGENTS.md" > "$w/AGENTS.new" && mv "$w/AGENTS.new" "$w/AGENTS.md"
  printf '\nTrailing project rule: tag every release.\n' >> "$w/AGENTS.md"; rerecord "$w"
  out=$(bash "$TRIM" "$w" 2>&1)
  check 1 "$(grep -c '^Trailing project rule: tag every release.$' "$w/AGENTS.md")" "$s wrap trailing: line kept once ($out)"
  check 0 "$(sed -n "/^$EM\$/,\$p" "$w/AGENTS.md" | grep -c 'Trailing project rule')" "$s wrap trailing: not left after END"
  check 1 "$(grep -c '^### Was under "## ' "$w/AGENTS.md")" "$s wrap trailing: kept under its heading"
  twice "$w" "$s wrap trailing"
done

# a seeded heading whose section holds only project lines stays in place, heading and lines, above the block; a seeded heading that also holds seeded lines moves its project lines to the notes section
for s in nextjs fastapi; do
  w="$T/minor-inplace-$s"; seed "$w" "$s" || continue; oldformat "$w" "$s"
  awk -v bm="$OBM" -v em="$OEM" '$0 != bm && $0 != em' "$w/AGENTS.md" > "$w/AGENTS.new" && mv "$w/AGENTS.new" "$w/AGENTS.md"
  # ## Security: drop every line under it, put two project lines there; ## Git Workflow keeps its seeded lines and gains one project line
  awk '
    /^## / { sec = ($0 == "## Security"); if (sec) { print; print ""; print "Own rule A: review every dependency bump by hand."; print "Own rule B: no direct pushes to the release branch."; print ""; next } }
    sec { next }
    { print }
    /^## Git Workflow$/ { print ""; print "Own rule C: tag every release." }
  ' "$w/AGENTS.md" > "$w/AGENTS.new" && mv "$w/AGENTS.new" "$w/AGENTS.md"; rerecord "$w"
  hs=$(grep -c '^## Security$' "$w/AGENTS.md"); gw=$(grep -c '^## Git Workflow$' "$w/AGENTS.md")
  out=$(bash "$TRIM" "$w" 2>&1); ec=$?
  check 0 "$ec" "$s in place: exit 0 ($out)"
  if [[ "$hs" -ge 1 ]]; then
    check 1 "$(grep -c '^Own rule A: review every dependency bump by hand.$' "$w/AGENTS.md")" "$s in place: project line A kept once"
    check 1 "$(grep -c '^Own rule B: no direct pushes to the release branch.$' "$w/AGENTS.md")" "$s in place: project line B kept once"
    check 0 "$(sed -n "/^$BM\$/,/^$EM\$/p" "$w/AGENTS.md" | grep -c '^Own rule [AB]')" "$s in place: lines not inside the managed block"
    check 1 "$(awk -v bm="$BM" '$0 == bm { exit } /^## Security$/ { n++ } END { print n + 0 }' "$w/AGENTS.md")" "$s in place: the heading stays above the block with its lines"
    check 0 "$(grep -c '^### Was under "## Security"' "$w/AGENTS.md")" "$s in place: no notes entry for it"
    check 1 "$(grep -c '^kept     2 project line(s) in place' <<< "$out")" "$s in place: reported"
    check 1 "$(awk '/^## Security$/ { f = 1; next } f && /^Own rule A/ { a = 1 } f && /^Own rule B/ { if (a) ok = 1 } /^## / && !/^## Security$/ { f = 0 } END { print ok + 0 }' "$w/AGENTS.md" | awk 'NR == 1')" "$s in place: lines sit under their heading"
  fi
  if [[ "$gw" -ge 1 ]]; then
    check 1 "$(grep -c '^Own rule C: tag every release.$' "$w/AGENTS.md")" "$s mixed: project line C kept once"
    check 1 "$(grep -c '^### Was under "## Git Workflow"' "$w/AGENTS.md")" "$s mixed: project line C moved to the notes section"
  fi
  rules "$w/AGENTS.md" "$s in place"; pcheck "$w/AGENTS.md" "$s in place"; twice "$w" "$s in place"
done

# project text that leaves the file over 6 KB is not a FAIL: the NOTE says how many bytes are project-owned and that the seeded part is inside the target
s=nextjs
b="$T/minor-big"; seed "$b" "$s" || true; oldformat "$b" "$s"
for i in $(seq 1 120); do printf 'Project rule number %s: keep this sentence long enough to count toward the size.\n' "$i"; done > "$T/big.txt"
awk -v f="$T/big.txt" '/^## Git Workflow/ { print; while ((getline l < f) > 0) print l; next } { print }' "$b/AGENTS.md" > "$b/AGENTS.new" && mv "$b/AGENTS.new" "$b/AGENTS.md"; rerecord "$b"
out=$(bash "$TRIM" "$b" 2>&1); check 0 "$?" "size NOTE: project-owned size is not a failure ($out)"
check 1 "$(grep -c '^NOTE     AGENTS.md is [0-9]* bytes, over the lean target of 6144, because [0-9]* bytes of it are project-owned' <<< "$out")" "size NOTE: names the project-owned bytes"
check 1 "$(grep -c 'The seeded part is [0-9]* bytes, inside the target' <<< "$out")" "size NOTE: says the seeded part fits"
check 0 "$(grep -c '^FAIL' <<< "$out")" "size NOTE: no FAIL"
check 1 "$(grep -c '^Project rule number 120:' "$b/AGENTS.md")" "size NOTE: project lines kept"
out=$(bash "$TRIM" "$T/minor-wrap-nextjs" 2>&1); check 0 "$(grep -c 'lean target' <<< "$out")" "size NOTE: not printed on a small file"

# Commands: every unrewritten match is noted; prose is left alone; continuation rules
a="$T/minor-cmds"; seed "$a" fastapi || true
mkdir -p "$a/scripts"; : > "$a/scripts/gate-baselined.sh"
awk '/^## Commands/ { print
  print "ruff check is slow; pyright is slower, so run both in CI."
  print "Run `ruff check src/` and `pyright src/` before a push."
  print "```bash"
  print ".venv/bin/ruff check src/ && npx pyright src/"
  print "FOO=1 ruff check src/ && FOO=2 ruff check test/"
  print "true && \\"
  print "  ruff check src/"
  print "echo a; \\"
  print "ruff check src/"
  print "echo a | \\"
  print "  pyright src/"
  print "echo done \\\\"
  print "ruff check src/"
  print "echo done \\ "
  print "ruff check test/"
  print "# a comment ending in a backslash \\"
  print "ruff check docs/"
  print "echo x # trailing comment \\"
  print "pyright test/"
  print "```"; skip = 1; next } skip && /^## / { skip = 0; print "" } !skip { print }' "$a/AGENTS.md" > "$a/AGENTS.new" && mv "$a/AGENTS.new" "$a/AGENTS.md"; rerecord "$a"
out=$(bash "$TRIM" "$a" 2>&1)
cl=$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md")
check 1 "$(grep -cxF 'ruff check is slow; pyright is slower, so run both in CI.' <<< "$cl")" "minors: prose with a tool word unchanged"
check 1 "$(grep -cF 'Run `bash scripts/gate-baselined.sh lint -- ruff check src/` and `bash scripts/gate-baselined.sh types -- pyright src/` before a push.' <<< "$cl")" "minors: backticked commands in prose wrapped"
check 1 "$(grep -cxF -- '.venv/bin/ruff check src/ && npx pyright src/' <<< "$cl")" "minors: two off-list forms unchanged"
check 2 "$(grep -c '^NOTE .*Commands line .*(\.venv/bin/ruff check src/ && npx pyright' <<< "$out")" "minors: both unrewritten matches on one line are noted"
check 2 "$(grep -c '^NOTE .*(FOO=1 ruff check src/ && FOO=2 ruff check test/)' <<< "$out")" "minors: both env-prefixed matches on one line are noted"
check 1 "$(grep -cxF -- '  bash scripts/gate-baselined.sh lint -- ruff check src/' <<< "$cl")" "minors: tool after 'true && \\' continuation wrapped"
check 2 "$(grep -cxF -- 'bash scripts/gate-baselined.sh lint -- ruff check src/' <<< "$cl")" "minors: tool after 'echo a; \\' and after a double backslash wrapped"
check 1 "$(grep -cxF -- '  bash scripts/gate-baselined.sh types -- pyright src/' <<< "$cl")" "minors: tool after 'echo a | \\' wrapped"
check 1 "$(grep -cxF -- 'bash scripts/gate-baselined.sh lint -- ruff check test/' <<< "$cl")" "minors: backslash-space is no continuation (no false NOTE)"
check 1 "$(grep -cxF -- 'bash scripts/gate-baselined.sh lint -- ruff check docs/' <<< "$cl")" "minors: a comment line ending in a backslash does not continue"
check 1 "$(grep -cxF -- 'bash scripts/gate-baselined.sh types -- pyright test/' <<< "$cl")" "minors: a trailing comment ending in a backslash does not continue"
check 0 "$(grep -c 'Commands line [0-9]*, column [0-9]* calls ruff check in a form.*(ruff check src/)$' <<< "$out")" "minors: no NOTE for a line after a double backslash"
twice "$a" "minors commands"

# comment lines and `&&` continuations: a comment stays a comment, a `&&` continuation stays valid shell; an argument line cannot be wrapped and the NOTE says why
a="$T/minor-cmds-cc"; seed "$a" fastapi || true
mkdir -p "$a/scripts"; : > "$a/scripts/gate-baselined.sh"
awk '/^## Commands/ { print
  print "```bash"
  print "# ruff check src/ and pyright src/"
  print "true &&"
  print "  ruff check src/"
  print "pyright src/ &&"
  print "  echo ok"
  print "true && \\"
  print "  # a comment inside the continuation"
  print "  ruff check docs/"
  print "uv run \\"
  print "  ruff check lib/"
  print "```"; skip = 1; next } skip && /^## / { skip = 0; print "" } !skip { print }' "$a/AGENTS.md" > "$a/AGENTS.new" && mv "$a/AGENTS.new" "$a/AGENTS.md"; rerecord "$a"
out=$(bash "$TRIM" "$a" 2>&1)
cl=$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md")
check 1 "$(grep -cxF -- '# ruff check src/ and pyright src/' <<< "$cl")" "cc: a full comment line is left a comment, unwrapped"
check 0 "$(grep -c 'Commands line [0-9]*, column [0-9]* calls .*# ruff' <<< "$out")" "cc: no NOTE for a comment line"
check 1 "$(grep -cxF -- 'true &&' <<< "$cl")" "cc: the && line keeps its operator"
check 1 "$(grep -cxF -- '  bash scripts/gate-baselined.sh lint -- ruff check src/' <<< "$cl")" "cc: the command after a bare && line is wrapped"
check 1 "$(grep -cxF -- 'bash scripts/gate-baselined.sh types -- pyright src/ &&' <<< "$cl")" "cc: a tool before a trailing && is wrapped, the && stays"
check 1 "$(grep -cxF -- '  # a comment inside the continuation' <<< "$cl")" "cc: a comment inside a continuation stays a comment"
check 1 "$(grep -cxF -- '  bash scripts/gate-baselined.sh lint -- ruff check docs/' <<< "$cl")" "cc: the command after that comment is wrapped"
check 1 "$(grep -cxF -- '  ruff check lib/' <<< "$cl")" "cc: an argument line of a continued command is left as it is"
check 1 "$(grep -c '^NOTE .*Commands line .*it continues the previous line after .*the wrapper must go before that whole command.*(ruff check lib/)' <<< "$out")" "cc: the NOTE says why the argument line is not wrapped"
check 0 "$(bash -n <(sed -n '/^```bash/,/^```/p' "$a/AGENTS.md" | sed '1d;$d') 2>&1 | wc -l | tr -d ' ')" "cc: the rewritten block is valid shell"
twice "$a" "cc commands"

# outside a fence: prose with a tool word stays quiet; bare command lines (indented code, $ prompt, bullet) are rewritten; a quoted # is no comment
a="$T/minor-cmds2"; seed "$a" fastapi || true
mkdir -p "$a/scripts"; : > "$a/scripts/gate-baselined.sh"
awk '/^## Commands/ { print
  print "Run uvx ruff check first, then read the report."
  print "ruff check is slow; pyright is slower."
  print ""
  print "    ruff check src/"
  print ""
  print "$ pyright src/"
  print "- ruff check src/ test/"
  print "- ruff check the report"
  print "```bash"
  print "echo \"a #1\" \\"
  print "ruff check src/"
  print "```"; skip = 1; next } skip && /^## / { skip = 0; print "" } !skip { print }' "$a/AGENTS.md" > "$a/AGENTS.new" && mv "$a/AGENTS.new" "$a/AGENTS.md"; rerecord "$a"
out=$(bash "$TRIM" "$a" 2>&1)
cl=$(sed -n '/^## Commands/,/^## /p' "$a/AGENTS.md")
check 1 "$(grep -cxF 'Run uvx ruff check first, then read the report.' <<< "$cl")" "minors2: prose with uvx ruff check unchanged"
check 0 "$(grep -c 'uvx\|Run uvx\|first, then' <<< "$out")" "minors2: no NOTE for prose ($out)"
check 1 "$(grep -cxF 'ruff check is slow; pyright is slower.' <<< "$cl")" "minors2: prose at line start unchanged"
check 1 "$(grep -cxF -- '    bash scripts/gate-baselined.sh lint -- ruff check src/' <<< "$cl")" "minors2: indented code line wrapped"
check 1 "$(grep -cxF -- '$ bash scripts/gate-baselined.sh types -- pyright src/' <<< "$cl")" "minors2: dollar-prompt line wrapped"
check 1 "$(grep -cxF -- '- bash scripts/gate-baselined.sh lint -- ruff check src/ test/' <<< "$cl")" "minors2: bullet command wrapped"
check 1 "$(grep -cxF -- '- ruff check the report' <<< "$cl")" "minors2: bullet prose unchanged"
check 1 "$(grep -cxF -- 'ruff check src/' <<< "$cl")" "minors2: line after a quoted-# continuation unchanged"
check 1 "$(grep -c '^NOTE .*left as it is (ruff check src/)' <<< "$out")" "minors2: NOTE for the continuation after a quoted #"
twice "$a" "minors2 commands"

# CRLF file: the line-1 marker keeps its carriage return when it is updated
m="$T/minor-crlf-marker"; seed "$m" fastapi || true
sed -i.bak '1s/@[0-9.]*/@1.0.0/' "$m/AGENTS.md" && rm -f "$m/AGENTS.md.bak"
sed -i.bak 's/$/\r/' "$m/AGENTS.md" && rm -f "$m/AGENTS.md.bak"; rerecord "$m"
bash "$TRIM" "$m" > /dev/null 2>&1
check "$(head -n 1 "$REPO_ROOT/skills/scaffold/fastapi/template-agents/AGENTS.md")"$'\r' "$(head -n 1 "$m/AGENTS.md")" "crlf marker: line 1 updated and keeps its CR"
check 1 "$(sed -n 2p "$m/AGENTS.md" | grep -c $'\r$')" "crlf marker: line 2 untouched"

fi # REST
if [[ "$DO_REAL" == 1 ]]; then
# ---- real AGENTS.md files (names and project text scrubbed): no hand step, the seeded part inside the lean target, project text kept, prettier-clean, idempotent
# fixture|stack|Skills removed (1) or kept with a NOTE (0)|a project line that must survive
echo "== real files"
REAL="nextjs-plain|nextjs|1|> STOP — Next.js 16 breaking changes
vite-react-plain|vite-react|1|Git hooks: none
nestjs-plain|nestjs|1|Route (trunk): topic branch
fastapi-edited-skills|fastapi|0|Route (trunk): topic branch
nextjs-edited-skills|nextjs|0|PR route: 
fastapi-big-project|fastapi|0|Route for this repo:
nextjs-big-project|nextjs|1|Hard rule: **No skill may be installed"
while IFS='|' read -r name stack skills keep; do
  r="$T/real-$name"; seed "$r" "$stack" || continue
  cp "$FIX/real/$name.md" "$r/AGENTS.md"; rerecord "$r"
  fresh="$T/real-fresh-$stack"; [[ -d "$fresh" ]] || seed "$fresh" "$stack"
  mk=$(head -n 1 "$r/AGENTS.md")
  out=$(bash "$TRIM" "$r" 2>&1); ec=$?
  check 0 "$ec" "real $name: exit 0 ($out)"
  check 0 "$(grep -c 'run this to wrap\|^NOTE .*no protostar-tail markers\|^FAIL' <<< "$out")" "real $name: no hand step, no FAIL"
  check 1 "$(grep -c '^wrapped ' <<< "$out")" "real $name: tail wrapped by the script"
  check 1 "$(grep -c "^$BM\$" "$r/AGENTS.md")" "real $name: one BEGIN marker"
  check "$skills" "$(grep -c '^## Skills$' "$r/AGENTS.md" | awk '{print ($1 == 0) ? 1 : 0}')" "real $name: Skills section removed only when it is templateCentral's text"
  if grep -q '^## Skills$' "$FIX/real/$name.md"; then check "$skills" "$(grep -c '^removed  ## Skills section' <<< "$out")" "real $name: Skills outcome reported"; fi
  check 1 "$(grep -cF -- "$keep" "$r/AGENTS.md")" "real $name: project text kept once ($keep)"
  check 0 "$(sed -n "/^$BM\$/,/^$EM\$/p" "$r/AGENTS.md" | grep -cF -- "$keep")" "real $name: project text not inside the managed block"
  # an old tail heading that holds only project text stays once, above the block (item: seeded heading with only project lines); none is repeated or left inside the block
  for hd in '## Git Workflow' '## Skills Security' '## Skill capture'; do
    check 1 "$(grep -cxF -- "$hd" "$r/AGENTS.md" | awk '{print ($1 <= 1) ? 1 : 0}')" "real $name: '$hd' at most once"
    check 0 "$(sed -n "/^$BM\$/,/^$EM\$/p" "$r/AGENTS.md" | grep -cxF -- "$hd")" "real $name: '$hd' not inside the managed block"
  done
  check "${mk/templateCentral/protostar}" "$(head -n 1 "$r/AGENTS.md")" "real $name: marker renamed, not lowered"
  check "$(sed -n "/^$BM\$/,/^$EM\$/p" "$fresh/AGENTS.md" | sha256sum | cut -d' ' -f1)" "$(sed -n "/^$BM\$/,/^$EM\$/p" "$r/AGENTS.md" | sha256sum | cut -d' ' -f1)" "real $name: managed block equals a fresh scaffold's"
  # the seeded part: the whole file when it fits, else the figure the NOTE gives
  total=$(wc -c < "$r/AGENTS.md" | tr -d ' ')
  if [[ "$total" -le 6144 ]]; then seeded=$total; else seeded=$(sed -n 's/.*The seeded part is \([0-9]*\) bytes, inside the target.*/\1/p' <<< "$out"); fi
  check 1 "$(( ${seeded:-99999} <= 6144 ))" "real $name: seeded part inside the lean target (${seeded:-none} of $total bytes)"
  if [[ "$total" -gt 6144 ]]; then check 1 "$(grep -c "^NOTE     AGENTS.md is $total bytes, over the lean target of 6144, because [0-9]* bytes of it are project-owned" <<< "$out")" "real $name: over-target size is a NOTE naming the project-owned bytes"; fi
  check "$(sha "$r/AGENTS.md")" "$(sed -n 's/^ *"AGENTS.md": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$r/.claude/harness.json")" "real $name: record matches"
  check "$(sha "$r/AGENTS.md")" "$(sha "$r/.claude/.harness-base/AGENTS.md")" "real $name: base snapshot matches"
  rules "$r/AGENTS.md" "real $name"; pcheck "$r/AGENTS.md" "real $name"; twice "$r" "real $name"
done <<< "$REAL"

# a real file whose line-1 marker is above the schema floor (nextjs@6.1.0 from a later release) keeps it through the wrap path too: the marker written is max(existing, floor)
while IFS='|' read -r name stack skills keep; do
  r="$T/real-hi-$name"; seed "$r" "$stack" || continue
  cp "$FIX/real/$name.md" "$r/AGENTS.md"
  sed -i.bak "1s/@[0-9.]*/@6.1.0/" "$r/AGENTS.md" && rm -f "$r/AGENTS.md.bak"; rerecord "$r"
  out=$(bash "$TRIM" "$r" 2>&1)
  check "<!-- protostar: $stack@6.1.0 -->" "$(head -n 1 "$r/AGENTS.md")" "real $name: a marker above the floor is not lowered ($out)"
  check 1 "$(grep -c "^updated  AGENTS.md line 1: .* -> <!-- protostar: $stack@6.1.0 -->" <<< "$out")" "real $name: the update above the floor only renames"
done <<< "$REAL"

# a prettier-formatted seeded Skills section (columns re-aligned, wrapped) still counts as templateCentral's text
if [[ -n "$PRET" ]]; then
  for s in nextjs nestjs vite-react fastapi; do
    pf="$T/pretty-$s"; seed "$pf" "$s" || continue; oldformat "$pf" "$s"
    awk '/^## Skills$/ { p = 1 } /^## / && !/^## Skills$/ { if (p) exit } p { print }' "$pf/AGENTS.md" > "$T/skills-section.md"
    # shellcheck disable=SC2086
    $PRET --no-config --no-editorconfig --prose-wrap always --print-width 60 --write "$T/skills-section.md" > /dev/null 2>&1
    awk -v f="$T/skills-section.md" '/^## Skills$/ { while ((getline l < f) > 0) print l; skip = 1; next } skip && /^## / { skip = 0; print "" } !skip { print }' "$pf/AGENTS.md" > "$pf/AGENTS.new" && mv "$pf/AGENTS.new" "$pf/AGENTS.md"; rerecord "$pf"
    check 1 "$(grep -c '^## Skills$' "$pf/AGENTS.md")" "$s prettier skills: fixture holds a Skills section"
    out=$(bash "$TRIM" "$pf" 2>&1)
    check 0 "$(grep -c '^## Skills$' "$pf/AGENTS.md")" "$s prettier skills: reformatted Skills section removed ($out)"
    check 0 "$(grep -c 'Skills section differs' <<< "$out")" "$s prettier skills: no NOTE"
  done
fi

# refusals
check 2 "$(bash "$TRIM" "$T/nope" > /dev/null 2>&1; echo $?)" "a missing folder exits 2"
mkdir -p "$T/nomarker"; printf '# Mine\n' > "$T/nomarker/AGENTS.md"
check 2 "$(bash "$TRIM" "$T/nomarker" > /dev/null 2>&1; echo $?)" "an AGENTS.md with no templateCentral marker exits 2"

fi # REAL

echo "agents-trim.test.sh: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
