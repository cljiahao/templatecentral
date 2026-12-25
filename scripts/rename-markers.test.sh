#!/usr/bin/env bash
# scripts/rename-markers.test.sh — the markers and the waiting-file suffix written into users' projects that move to protostar.
# Usage: bash scripts/rename-markers.test.sh   (needs the v8.1.0 tag: git fetch --tags)
# Threat model: a project that uses an old and a new name side by side to lose user text, hide a waiting file, or have a refresh counted as complete when it is not. Probe letters follow the probe list in the PR body.
# Allow-list: the two known forms of each name, matched exactly, and nothing else.
# Will not catch: a marker a user edits by hand.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OLD_REL=v8.1.0
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "rename-markers.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
declare -F check > /dev/null || { echo "rename-markers.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }
git -C "$REPO_ROOT" rev-parse --verify --quiet "$OLD_REL^{commit}" > /dev/null || { echo "rename-markers.test: tag $OLD_REL not found; fetch full history and tags (CI: fetch-depth 0 and fetch-tags true; locally: git fetch --tags)" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/rename-markers.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null TC_REFRESH_SKIP_BUILD_CHECK=1
unset CI TF_BUILD GITHUB_ACTIONS BASE_REF GITHUB_BASE_REF SYSTEM_PULLREQUEST_TARGETBRANCH GATE_BASE LABELS

NEW_BM='<!-- BEGIN:protostar-tail (managed by protostar Step G; edits inside are overwritten; put repo rules outside) -->'
NEW_EM='<!-- END:protostar-tail -->'
OLD_BM='<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->'
OLD_EM='<!-- END:templatecentral-tail -->'
OLD_NAMES='templatecentral-(new|tail|check-deps)|<!-- templatecentral|templatecentral: lefthook'

mkdir -p "$T/old" "$T/new" "$T/bin" "$T/nodebin"
git -C "$REPO_ROOT" archive "$OLD_REL" skills .claude-plugin | tar -x -C "$T/old" || exit 2
cp -R "$REPO_ROOT/skills" "$REPO_ROOT/.claude-plugin" "$T/new/" || exit 2
sed 's/"version": *"[^"]*"/"version": "9.0.0"/' "$REPO_ROOT/.claude-plugin/plugin.json" > "$T/new/.claude-plugin/plugin.json"
printf '#!/usr/bin/env bash\nexit 0\n' > "$T/new/skills/migrate/general/harness-live.sh"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' > "$T/bin/$b"; chmod +x "$T/bin/$b"; done
ln -s "$(command -v node)" "$T/nodebin/node"
RP="$T/bin:$T/nodebin:/usr/bin:/bin"
GEN="$T/new/skills/migrate/general"

# scaffold <plugin dir> <project> <stack>: the scaffold copy steps.
scaffold() {
  local C="$1/skills/scaffold/shared/tc-copy.sh" d=$2 s=$3 p ci
  mkdir -p "$d"
  for p in base stack agents settings late ci; do
    ci=''; [ "$p" != ci ] || ci=github
    TC_STACK=$s TC_PART=$p TC_CI=$ci bash "$C" "$d" > "$d.copy.log" 2>&1 || { echo "FAIL: scaffold $s part $p: $(tail -n 3 "$d.copy.log")"; FAIL=$((FAIL + 1)); }
  done
  case "$s" in
    fastapi) printf '[project]\nname = "demo"\nversion = "0.0.0"\ndependencies = ["fastapi"]\n' > "$d/pyproject.toml" ;;
    nextjs) echo '{"dependencies":{"next":"1"}}' > "$d/package.json"; : > "$d/next.config.mjs" ;;
    nestjs) echo '{"dependencies":{"@nestjs/core":"1"}}' > "$d/package.json" ;;
    vite-react) echo '{"dependencies":{"react":"1"},"devDependencies":{"vite":"1"}}' > "$d/package.json"; : > "$d/vite.config.ts" ;;
  esac
  printf '@AGENTS.md\n' > "$d/CLAUDE.md"
  for p in tail manifest finish; do
    [ "$p" != finish ] || { sed -e 's/__TC_PROJECT_TITLE__/Demo App/' -e 's/\[Fill in:[^]]*\]/Demo/g' "$d/docs/CONSTITUTION.md" > "$d.title" && cp "$d.title" "$d/docs/CONSTITUTION.md"; }
    TC_STACK=$s TC_PART=$p TC_CI='' bash "$C" "$d" > "$d.copy.log" 2>&1 || { echo "FAIL: scaffold $s $p: $(tail -n 5 "$d.copy.log")"; FAIL=$((FAIL + 1)); }
  done
}
commit_seed() { (cd "$1" && git init -q -b main && git add -A && git commit -qm seed && git update-ref refs/remotes/origin/main HEAD && git checkout -qb work); }
commit_work() { (cd "$1" && git add -A && git commit -qm "$2"); }
refresh() { OUT=$(PATH=$RP bash "$GEN/harness-refresh.sh" "$1" --apply "${@:2}" 2>&1); EC=$?; }
trim() { OUT=$(bash "$GEN/agents-trim.sh" "$1" 2>&1); EC=$?; }
tail_part() { OUT=$(TC_STACK=nestjs TC_PART=tail TC_CI='' bash "$T/new/skills/scaffold/shared/tc-copy.sh" "$1" 2>&1); EC=$?; }
sum() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }
version_of() { grep -oE "\"$2_version\": \"[0-9.]+\"" "$1/.claude/harness.json" | grep -oE '[0-9][0-9.]+'; }

# ---- a b c: a waiting file, under either suffix or both ----
scaffold "$T/old" "$T/base" nestjs
commit_seed "$T/base"
F=scripts/check-docs.sh
# waiting <name> <suffix>...: an edited seeded file with a waiting new version under each suffix.
waiting() {
  local d="$T/$1" s
  cp -R "$T/base" "$d"; shift
  printf '# mine\n' >> "$d/$F"
  for s in "$@"; do printf 'waiting %s\n' "$s" > "$d/$F.$s"; done
  commit_work "$d" edit
}
stamped() { check "" "$(version_of "$1" protostar | grep -x 9.0.0; version_of "$1" templatecentral | grep -x 9.0.0)" "$2: the version is not stamped"; }

waiting a templatecentral-new
refresh "$T/a"
check 1 "$EC" "probe a: the refresh reports a waiting file"
has "$F.templatecentral-new" "$OUT" "probe a: the old waiting file is named"
stamped "$T/a" "probe a"
check "waiting templatecentral-new" "$(cat "$T/a/$F.templatecentral-new")" "probe a: the old waiting file is not written over"
check 0 "$([ -e "$T/a/$F.protostar-new" ] && echo 1 || echo 0)" "probe a: no second new version is written beside it"
refresh "$T/a" --allow-dirty
stamped "$T/a" "probe a, second run"
OUT=$(bash "$GEN/harness-refresh.sh" "$T/a" --keep "$F" 2>&1); EC=$?
check 1 "$([ "$EC" -ne 0 ] && echo 1 || echo 0)" "probe a: --keep refuses while the old file waits"
has "$F.templatecentral-new" "$OUT" "probe a: --keep names it"

waiting b protostar-new
refresh "$T/b"
check 1 "$EC" "probe b: the refresh reports a waiting file"
has "$F.protostar-new" "$OUT" "probe b: the new waiting file is named"
stamped "$T/b" "probe b"
check "waiting protostar-new" "$(cat "$T/b/$F.protostar-new")" "probe b: the waiting file is not written over"

waiting c templatecentral-new protostar-new
refresh "$T/c"
check 1 "$EC" "probe c: the refresh reports the waiting files"
has "$F.templatecentral-new and $F.protostar-new" "$OUT" "probe c: both are reported"
stamped "$T/c" "probe c"
OUT=$(bash "$GEN/harness-merge.sh" "$T/c" "$F" 2>&1); EC=$?
check 1 "$EC" "probe c: the merge refuses to pick one"
has "both $F.templatecentral-new and $F.protostar-new wait" "$OUT" "probe c: the cause is named"
for s in templatecentral-new protostar-new; do check "waiting $s" "$(cat "$T/c/$F.$s" 2>&1)" "probe c: $s is neither overwritten nor deleted"; done
# A merge takes the one waiting file there is, whichever name it has.
for s in templatecentral-new protostar-new; do
  d="$T/merge-$s"; cp -R "$T/base" "$d"
  { cat "$d/$F"; echo '# newer'; } > "$d/$F.$s"
  OUT=$(bash "$GEN/harness-merge.sh" "$d" "$F" 2>&1); EC=$?
  check 0 "$EC" "merge takes a lone $s file ($OUT)"
  check "# newer" "$(tail -n 1 "$d/$F")" "merge of $s: the content is taken"
  check 0 "$([ -e "$d/$F.$s" ] && echo 1 || echo 0)" "merge of $s: the waiting file is removed"
done

# ---- d: tail markers that are not one pair of one name ----
refused() { # refused <name> <what> <line>...
  local d="$T/d-$1" what=$2
  cp -R "$T/base" "$d"; shift 2
  { printf '<!-- templateCentral: nestjs@6.0.0 -->\ntop\n'; printf '%s\n' "$@"; printf 'bottom\n'; } > "$d/AGENTS.md"
  cp "$d/AGENTS.md" "$d.before"
  tail_part "$d"
  check 1 "$([ "$EC" -ne 0 ] && echo 1 || echo 0)" "probe d: the tail part refuses $what ($OUT)"
  check 0 "$(cmp -s "$d.before" "$d/AGENTS.md"; echo $?)" "probe d: the tail part leaves the file unchanged on $what"
  trim "$d"
  has "nothing changed" "$OUT" "probe d: the trim says so on $what"
  check 0 "$(cmp -s "$d.before" "$d/AGENTS.md"; echo $?)" "probe d: the trim leaves the file unchanged on $what"
}
refused both "an old and a new block" "$OLD_BM" mine "$OLD_EM" "$NEW_BM" mine "$NEW_EM"
refused new2 "a doubled new block" "$NEW_BM" mine "$NEW_EM" "$NEW_BM" mine "$NEW_EM"
refused old2 "a doubled old block" "$OLD_BM" mine "$OLD_EM" "$OLD_BM" mine "$OLD_EM"
refused mix1 "an old BEGIN with a new END" "$OLD_BM" mine "$NEW_EM"
refused mix2 "a new BEGIN with an old END" "$NEW_BM" mine "$OLD_EM"
refused lone "a lone BEGIN" "$NEW_BM" mine
refused order "END before BEGIN" "$NEW_EM" mine "$NEW_BM"

# ---- e: a near miss is not a marker ----
n=0
for near in '<!-- BEGIN:protostar-tail -->' "${NEW_BM/Step G/Step H}" "${OLD_BM/templatecentral-tail/protostar-tail}" "${NEW_BM/protostar-tail/templatecentral-tail}" "${NEW_BM/BEGIN:protostar/BEGIN:Protostar}" " $NEW_BM" "$NEW_BM trailing"; do
  n=$((n + 1)); d="$T/e-$n"; mkdir -p "$d"
  printf '%s\nmine\n' "$near" > "$d/AGENTS.md"
  tail_part "$d"
  check 0 "$EC" "probe e: the tail part treats [$near] as text ($OUT)"
  check "$near|mine" "$(head -n 2 "$d/AGENTS.md" | paste -sd '|' -)" "probe e: [$near] stays"
  check 1 "$(grep -cxF -- "$NEW_BM" "$d/AGENTS.md")" "probe e: one real block beside [$near]"
done
for near in '<!-- protostarX: nestjs@6.0.0 -->' '<!--protostar: nestjs@6.0.0 -->' '<!-- Protostar: nestjs@6.0.0 -->' '<!-- protostar: nestjs@6.0.0 --> x'; do
  d="$T/e-line"; rm -rf "$d"; mkdir -p "$d"
  printf '%s\nmine\n' "$near" > "$d/AGENTS.md"; cp "$d/AGENTS.md" "$d.before"
  trim "$d"; check 2 "$EC" "probe e: the trim finds no line-1 marker in [$near]"
  OUT=$(bash "$T/new/skills/cleanup/remove-example/remove-example.sh" "$d" 2>&1); EC=$?
  has "no protostar" "$OUT" "probe e: remove-example finds no line-1 marker in [$near]"
  check 0 "$(cmp -s "$d.before" "$d/AGENTS.md"; echo $?)" "probe e: [$near] leaves the file unchanged"
done
for name in protostar templateCentral; do
  d="$T/e-line"; rm -rf "$d"; mkdir -p "$d"
  printf '<!-- %s: nestjs@6.0.0 -->\n' "$name" > "$d/AGENTS.md"
  OUT=$(bash "$T/new/skills/cleanup/remove-example/remove-example.sh" "$d" 2>&1); EC=$?
  check 0 "$([[ "$OUT" == *"no protostar"* ]] && echo 1 || echo 0)" "remove-example reads the $name marker ($OUT)"
done

# ---- f g j: an 8.1.0 project moves to the new names ----
d="$T/r"; cp -R "$T/base" "$d"
git -C "$d" checkout -q main
awk 'NR == 1 { print; print ""; print "Team rule above."; next } { print } END { print ""; print "Team rule below the tail." }' "$d/AGENTS.md" > "$d.agents" && cp "$d.agents" "$d/AGENTS.md"
check 1 "$(grep -cxF -- "$OLD_BM" "$d/AGENTS.md")" "probe f fixture: an 8.1.0 project holds the old pair"
commit_work "$d" rules
git -C "$d" update-ref refs/remotes/origin/main HEAD && git -C "$d" checkout -qB work
# outside <file>: every byte but line 1 and the managed block.
outside() { awk 'NR == 1 { next } /^<!-- BEGIN:[a-z]+-tail/ { b = 1 } !b { print } /^<!-- END:[a-z]+-tail/ { b = 0 }' "$1"; }
outside "$d/AGENTS.md" > "$d.outside"
base_sha=$(git -C "$d" rev-parse HEAD)
refresh "$d"; check 0 "$EC" "probe f: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
check '<!-- protostar: nestjs@6.0.0 -->' "$(head -n 1 "$d/AGENTS.md")" "probe f: the refresh rewrites line 1"
check 1 "$(grep -cxF -- "$OLD_BM" "$d/AGENTS.md")" "probe f: the refresh rewrites only the line-1 marker"
trim "$d"; check 0 "$EC" "probe f: the trim succeeds ($OUT)"
check 1 "$(grep -cxF -- "$NEW_BM" "$d/AGENTS.md")" "probe f: the BEGIN line is new"
check 1 "$(grep -cxF -- "$NEW_EM" "$d/AGENTS.md")" "probe f: the END line is new"
check 0 "$(grep -ciE "$OLD_NAMES" "$d/AGENTS.md")" "probe f: no old marker is left"
outside "$d/AGENTS.md" > "$d.outside.after"
check 0 "$(cmp -s "$d.outside" "$d.outside.after"; echo $?)" "probe f: text outside line 1 and the tail is byte-identical"
commit_work "$d" refresh
git -C "$d" update-ref refs/remotes/origin/main "$base_sha"
git -C "$d" show "$base_sha:.claude/verify-harness.sh" > "$T/vh.sh"
OUT=$(cd "$d" && bash "$T/vh.sh" --base origin/main 2>&1); EC=$?
check 0 "$EC" "probe j: the 8.1.0 verify-harness accepts the refresh commit ($(printf '%s' "$OUT" | tail -n 3))"
git -C "$d" show "$base_sha:.claude/ci-gates.sh" > "$d/.claude/ci-gates.sh"
OUT=$(cd "$d" && bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 0 "$EC" "probe j: the 8.1.0 ratchet accepts ($(printf '%s' "$OUT" | tail -n 3))"
git -C "$d" checkout -q -- .claude/ci-gates.sh
OUT=$(cd "$d" && bash .claude/ci-gates.sh changesize main 2>&1); EC=$?
check 0 "$EC" "probe j: change-size passes ($(printf '%s' "$OUT" | tail -n 3))"
refresh "$d"; check 0 "$EC" "probe g: a second refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
trim "$d"; check 0 "$EC" "probe g: a second trim succeeds ($OUT)"
check "" "$(git -C "$d" status --porcelain)" "probe g: a second run on the same version changes nothing"
# ---- k: the owner's document: only known lines under the old plugin name change ----
cp -R "$T/new" "$T/new1"
cp -R "$T/new" "$T/new2"
C=docs/CONSTITUTION.md
export WAS=templatecentral
WASP=templateCentral
TPL1="$T/new1/skills/scaffold/shared/template-late/$C"
# The "one" case has one old line only, whichever spelling the prose of the real template has.
sed "s/Protostar skills, or any other guidance/$WASP skills, or any other guidance/" "$TPL1" > "$T/tpl1" && cp "$T/tpl1" "$TPL1"
check 1 "$(grep -c "$WASP skills, or any other guidance" "$TPL1")" "probe k fixture: the one-line template holds the old prose"
TPL2="$T/new2/skills/scaffold/shared/template-late/$C"
# A later release renames the prose too: stand in for it, so both old spellings are exercised.
sed 's/templateCentral skills, or any other guidance/Protostar skills, or any other guidance/' "$TPL2" > "$T/tpl2" && cp "$T/tpl2" "$TPL2"
check 1 "$(grep -c 'Protostar skills, or any other guidance' "$TPL2")" "probe k fixture: the template holds the new prose"
# project <name>: a copy of the filled 8.1.0 project that also names the old plugin in the owner's own text.
project() {
  d="$T/$1"; cp -R "$T/base" "$d"
  perl -pi -e 's/Demo/the $ENV{WAS}:add users/ if !$done && /Demo/ && !/Demo App/ && ($done = 1)' "$d/$C"
  printf '\nOwner: we still say templateCentral and %s:migrate here.\n' "$WAS" >> "$d/$C"
  check 1 "$(grep -c "the $WAS:add users" "$d/$C")" "$1 fixture: a filled value names the old plugin"
}
# only_known <file> <out> [both]: the file with only the known template lines renamed (the prose one with "both"), every other byte kept.
only_known() { BOTH="${3:-}" perl -pe 's/$ENV{WAS}:add auth`\) before the first/protostar:add auth`) before the first/; s/templateCentral skills, or any other guidance/Protostar skills, or any other guidance/ if $ENV{BOTH}' "$1" > "$2"; }
for v in one both crlf; do
  project "k-$v"
  G="$T/new2/skills/migrate/general"; [ "$v" != one ] || G="$T/new1/skills/migrate/general"
  if [ "$v" = crlf ]; then perl -pi -e 's/\n/\r\n/' "$d/$C"; perl -0pi -e 's/\r\n\z//' "$d/$C"; fi
  chmod 600 "$d/$C"
  commit_work "$d" owner
  only_known "$d/$C" "$d.want" "$([ "$v" = one ] || echo both)"
  check 1 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe k $v fixture: a line waits to be renamed"
  OUT=$(PATH=$RP bash "$G/harness-refresh.sh" "$d" 2>&1)
  has "lines under the old plugin name" "$(printf '%s' "$OUT" | grep -F "$C")" "probe k $v: the plan line names the reason"
  GEN=$G refresh "$d"; check 0 "$EC" "probe k $v: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
  check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe k $v: only the known lines changed"
  check 600 "$(stat -c %a "$d/$C" 2> /dev/null || stat -f %Lp "$d/$C")" "probe k $v: the file mode is kept"
  commit_work "$d" refresh
  GEN=$G refresh "$d"; check 0 "$EC" "probe k $v: a second refresh succeeds"
  check "" "$(git -C "$d" status --porcelain)" "probe k $v: a second refresh changes nothing"
done
# A template line the owner reworded is not known: the file waits for a merge.
project k-edited
perl -pi -e 's/before the first such route/before any such route/' "$d/$C"
commit_work "$d" owner; cp "$d/$C" "$d.want"
refresh "$d"; check 1 "$EC" "probe k edited: the refresh stays partial"
check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe k edited: the document is untouched"
check 1 "$([ -f "$d/$C.protostar-new" ] && echo 1 || echo 0)" "probe k edited: the new version waits beside it"

# The owner edits the document between the plan and the write: nothing is rewritten.
project k-race
commit_work "$d" owner; cp "$d/$C" "$d.want"; printf '# race\n' >> "$d.want"
mkdir -p "$T/gitbin"
REALGIT=$(command -v git)
cat > "$T/gitbin/git" << EOF
#!/usr/bin/env bash
out=\$("$REALGIT" "\$@"); rc=\$?
printf '%s\n' "\$out"
case " \$* " in *" status "*) if [ ! -e "$T/raced" ]; then printf '# race\n' >> "$d/$C"; : > "$T/raced"; fi ;; esac
exit \$rc
EOF
chmod +x "$T/gitbin/git"
OUT=$(PATH="$T/gitbin:$RP" bash "$GEN/harness-refresh.sh" "$d" --apply 2>&1); EC=$?
check 1 "$EC" "probe k race: the refresh stays partial"
has "changed  $C since the plan; treated as MODIFIED" "$OUT" "probe k race: the change is reported"
check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe k race: the owner's text is kept"
check 0 "$(cmp -s "$d/$C.protostar-new" "$T/new/skills/scaffold/shared/template-late/$C"; echo $?)" "probe k race: the waiting file is the new template"

# A NUL byte cuts a line in some awk builds, so such a document is never rewritten.
project k-nul
printf 'Owner\000note\n' >> "$d/$C"
commit_work "$d" owner; cp "$d/$C" "$d.want"
refresh "$d"; check 1 "$EC" "probe k nul: the refresh stays partial"
check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe k nul: the document is untouched"

# A waiting file left beside a file that is at its template is named as obsolete and kept.
for sfx in protostar-new templatecentral-new; do
  project "k-old-$sfx"
  printf 'older\n' > "$d/$C.$sfx"
  commit_work "$d" owner
  refresh "$d"; check 0 "$EC" "probe k $sfx: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
  has "$C.$sfx is obsolete" "$OUT" "probe k $sfx: the old waiting file is named"
  check older "$(cat "$d/$C.$sfx")" "probe k $sfx: it is not deleted"
done

# ---- l: line 1 of AGENTS.md ----
d="$T/l-crlf"; cp -R "$T/base" "$d"
perl -pi -e 's/\n/\r\n/' "$d/AGENTS.md"
commit_work "$d" crlf
refresh "$d"; check 0 "$EC" "probe l crlf: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
check $'<!-- protostar: nestjs@6.0.0 -->\r' "$(head -n 1 "$d/AGENTS.md")" "probe l crlf: line 1 keeps its CR"
check 0 "$(printf '%s\n' "$OUT" | grep -c '^note: AGENTS.md line 1')" "probe l crlf: a readable line gets no note"
d="$T/l-words"; cp -R "$T/base" "$d"
sed '1s/@6\.0\.0 -->/@6.0.0 our fork -->/' "$d/AGENTS.md" > "$d.agents" && cp "$d.agents" "$d/AGENTS.md"
commit_work "$d" words
refresh "$d"; check '<!-- templateCentral: nestjs@6.0.0 our fork -->' "$(head -n 1 "$d/AGENTS.md")" "probe l words: a line with words after the version is left alone"
has "note: AGENTS.md line 1 is left as it is" "$OUT" "probe l words: the line is named"

# ---- m: the release text with only the title filled in is rebuilt from the new template ----
# release <name>: a project whose document is the 8.1.0 release text with its title.
release() {
  d="$T/$1"; cp -R "$T/base" "$d"
  sed 's/__TC_PROJECT_TITLE__/Demo App/' "$T/old/skills/scaffold/shared/template-late/docs/CONSTITUTION.md" > "$d/$C"
}
NEWC="$T/new/skills/scaffold/shared/template-late/$C"
release m-plain; commit_work "$d" release
refresh "$d"; check 0 "$EC" "probe m: the refresh succeeds ($(printf '%s' "$OUT" | tail -n 5))"
sed 's/__TC_PROJECT_TITLE__/Demo App/' "$NEWC" > "$d.want"
check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe m: the new template holds the project title"
release m-nul; perl -pi -e 's/^(This document .*)$/$1\x00 OWNER WORDS/' "$d/$C"
commit_work "$d" release; cp "$d/$C" "$d.want"
refresh "$d"; check 1 "$EC" "probe m nul: the refresh stays partial"
check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe m nul: the document is untouched"
check 0 "$(cmp -s "$d/$C.protostar-new" "$NEWC"; echo $?)" "probe m nul: the waiting file is the new template"
release m-title; commit_work "$d" release
sed 's/Demo App/Our Name/' "$d/$C" > "$d.want"
cat > "$T/gitbin/git" << EOF
#!/usr/bin/env bash
out=\$("$REALGIT" "\$@"); rc=\$?
printf '%s\n' "\$out"
case " \$* " in *" status "*) if [ ! -e "$T/titled" ]; then cp "$d.want" "$d/$C"; : > "$T/titled"; fi ;; esac
exit \$rc
EOF
OUT=$(PATH="$T/gitbin:$RP" bash "$GEN/harness-refresh.sh" "$d" --apply 2>&1); EC=$?
check 1 "$EC" "probe m title: a title changed between plan and write stops the rewrite"
has "changed  $C since the plan; treated as MODIFIED" "$OUT" "probe m title: the change is reported"
check 0 "$(cmp -s "$d/$C" "$d.want"; echo $?)" "probe m title: the new title is kept"
check 0 "$(cmp -s "$d/$C.protostar-new" "$NEWC"; echo $?)" "probe m title: the waiting file is the new template"

# A newer version under the old name keeps its number.
d="$T/floor"; cp -R "$T/base" "$d"
sed '1s/@6\.0\.0 -->/@7.0.0 -->/' "$d/AGENTS.md" > "$d.agents" && cp "$d.agents" "$d/AGENTS.md"
trim "$d"; check '<!-- protostar: nestjs@7.0.0 -->' "$(head -n 1 "$d/AGENTS.md")" "a newer marker is renamed, never lowered"

# ---- h: a new scaffold holds only new names ----
for s in nextjs vite-react fastapi nestjs; do
  d="$T/h-$s"; scaffold "$T/new" "$d" "$s"
  check "<!-- protostar: $s@6.0.0 -->" "$(head -n 1 "$d/AGENTS.md")" "probe h $s: line 1 is new"
  check 1 "$(grep -cxF -- "$NEW_BM" "$d/AGENTS.md")" "probe h $s: the tail markers are new"
  # hook-shim.sh is the one seeded file that names an old form, to read it.
  check "" "$(cd "$d" && grep -rilE "$OLD_NAMES" . --exclude=hook-shim.sh | head -n 5)" "probe h $s: no seeded file holds an old name"
done

# ---- i: the hook shim ----
d="$T/shim"; mkdir -p "$d/scripts" "$d/.venv/bin"
git -C "$d" init -q -b main
cp "$T/new/skills/scaffold/shared/template-py/scripts/hook-shim.sh" "$d/scripts/"
printf 'pre-commit:\n  jobs: []\n' > "$d/lefthook.yml"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/.venv/bin/lefthook"; chmod +x "$d/.venv/bin/lefthook"
H="$d/.git/hooks/pre-commit"
shim() { printf '#!/bin/sh\nif no-such-lefthook -h >/dev/null 2>&1; then\n  :\nelse\n  echo "%s: lefthook not found, hook refused; run: bash scripts/hook-shim.sh install" >&2\n  exit 1\nfi\n' "$1" > "$H"; chmod +x "$H"; }
run_shim() { OUT=$(cd "$d" && bash "scripts/$1" "$2" 2>&1); EC=$?; }
# Git hooks are shared by every branch of a clone, so check leaves the older line: a branch with the release script does not know the new one.
cp "$T/old/skills/scaffold/shared/template-py/scripts/hook-shim.sh" "$d/scripts/hook-shim-old.sh"
shim templatecentral; before=$(sum "$H")
for run in first second; do
  run_shim hook-shim.sh check
  check 0 "$EC" "probe i: $run check accepts an older shim ($OUT)"
  check "" "$OUT" "probe i: $run check of an older shim prints nothing"
  check "$before" "$(sum "$H")" "probe i: $run check leaves an older shim byte for byte"
done
run_shim hook-shim-old.sh check
check 0 "$EC" "probe i: the $OLD_REL script still accepts the hook after check ($OUT)"
OUT=$("$H" 2>&1); EC=$?
check 1 "$EC" "probe i: an older shim refuses when lefthook is missing"
has "templatecentral: lefthook not found, hook refused" "$OUT" "probe i: the older shim says why"
chmod -x "$H"; run_shim hook-shim.sh check
check 1 "$EC" "probe i: check refuses an older shim that is not executable"
has "not executable; run: bash scripts/hook-shim.sh install" "$OUT" "probe i: the refusal names the repair"
# An older refusal and a stock fail-open fallback in one file: the stock line must go.
shim templatecentral; printf 'if true; then\n  :\nelse\n  echo "Can\047t find lefthook in PATH"\nfi\n' >> "$H"
run_shim hook-shim.sh check
check 0 "$EC" "probe i: check repairs a stock fallback beside an older refusal ($OUT)"
check 0 "$(grep -c "find lefthook in PATH" "$H")" "probe i: no fail-open line is left"
shim templatecentral; run_shim hook-shim.sh install
check 0 "$EC" "probe i: install accepts an older shim ($OUT)"
check 1 "$(grep -c '^  echo "protostar: lefthook not found, hook refused; run:' "$H")" "probe i: install writes the new line"
check 0 "$(grep -c templatecentral "$H")" "probe i: install leaves no older line"
check 1 "$([ -x "$H" ] && echo 1 || echo 0)" "probe i: install keeps the hook executable"
for own in $'#!/bin/sh\necho mine\n' $'#!/bin/sh\n# templatecentral: lefthook not found, hook refused\necho mine\n' $'#!/bin/sh\nif true; then :; else\n  echo "templatecentral: lefthook not found, hook refused; my own words" >&2\n  exit 1\nfi\n'; do
  for mode in install check; do
    printf '%s' "$own" > "$H"; chmod +x "$H"; before=$(sum "$H")
    OUT=$(cd "$d" && bash scripts/hook-shim.sh "$mode" 2>&1); EC=$?
    check 1 "$EC" "probe i: $mode does not call a user's own hook safe ($OUT)"
    check "$before" "$(sum "$H")" "probe i: $mode does not touch a user's own hook"
  done
done

echo "rename-markers.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
