#!/usr/bin/env bash
# Behavioural test for skills/migrate/general/harness-merge.sh, the safe "take the template" for a .templatecentral-new file.
# Three findings, each with a case that loses content when the file is taken whole (the control) and a case for the fix:
#   1. .claude/settings.json: project deny/allow rules and project hooks survive; seeded guards stay; a weakening allow rule is refused
#   2. CHANGELOG.md: never replaced by the template when the project has one
#   3. .claude/verify-harness.sh: a project-added line is never dropped silently
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/skills/migrate/general/harness-merge.sh"
TPL_TS="$ROOT/skills/scaffold/shared/template-settings-ts/.claude/settings.json"
TPL_VH="$ROOT/skills/scaffold/shared/template/.claude/verify-harness.sh"
TPL_CL="$ROOT/skills/scaffold/shared/template-late/CHANGELOG.md"
T=$(mktemp -d "${TMPDIR:-/tmp}/mergetest.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in [$3]"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in [$3]"; fail=1 ;; *) echo "ok   $1" ;; esac; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
# fixture <name> <rel> <project content file> <template file>: a project dir with the project's file and the sidecar
fixture() { local d=$T/$1; mkdir -p "$d/$(dirname "$2")"; cp "$3" "$d/$2"; cp "$4" "$d/$2.templatecentral-new"; echo "$d"; }
run() { bash "$SCRIPT" "$@" 2>&1; }
# naive <dir> <rel>: the old "take the template" (mv over the file), for the control cases
naive() { mv -f "$1/$2.templatecentral-new" "$1/$2"; }
jq_py() { python3 -c "import json,sys;d=json.load(open(sys.argv[1]));print($2)" "$1"; }

bash "$SCRIPT" >/dev/null 2>&1; check "no arguments exits 2" 2 $?
bash "$SCRIPT" "$T/nope" CHANGELOG.md >/dev/null 2>&1; check "missing dir exits 2" 2 $?

# ---- settings.json
cat >"$T/proj-settings.json" <<'J'
{
  "permissions": {
    "deny": ["Read(./private/**)", "Bash(rm -rf *)", "Read(.env)"],
    "allow": ["Bash(git status)", "Bash(pnpm test)"]
  },
  "hooks": {
    "PreToolUse": [
      { "matcher": "Bash", "hooks": [{ "type": "command", "command": "bash", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/project-lint.sh"] }] }
    ]
  },
  "env": { "FOO": "bar" }
}
J
d=$(fixture s1 .claude/settings.json "$T/proj-settings.json" "$TPL_TS")
# the base copy of an older release (it lists a retired hook) follows the template once the merge lands
mkdir -p "$d/.claude/.harness-base/.claude"; printf '{"hooks":{"PostToolUse":[{"hooks":[{"type":"command","command":"bash .claude/hooks/post-edit-typecheck.sh"}]}]}}\n' >"$d/.claude/.harness-base/.claude/settings.json"
out=$(run "$d" .claude/settings.json); check "settings: merge exits 0" 0 $?
check "settings: the base copy now equals the new template" "$(sha "$TPL_TS")" "$(sha "$d/.claude/.harness-base/.claude/settings.json")"
# a linked base copy, or a linked folder above it, is never written through
for link in .claude/.harness-base/.claude/settings.json .claude/.harness-base/.claude .claude/.harness-base; do
  dl=$(fixture "l-${link//\//-}" .claude/settings.json "$T/proj-settings.json" "$TPL_TS"); out_dir=$T/outside-${link//\//-}
  mkdir -p "$out_dir/.claude"; echo '{}' >"$out_dir/.claude/settings.json"; mkdir -p "$dl/$(dirname "$link")"
  case "$link" in
    *.json) ln -s "$out_dir/.claude/settings.json" "$dl/$link" ;;
    */.claude) ln -s "$out_dir/.claude" "$dl/$link" ;;
    *) ln -s "$out_dir" "$dl/$link" ;;
  esac
  run "$dl" .claude/settings.json >/dev/null; check "base link $link: merge exits 0" 0 $?
  check "base link $link: the file outside is untouched" '{}' "$(cat "$out_dir/.claude/settings.json")"
done
f=$d/.claude/settings.json
check "settings: project deny kept" True "$(jq_py "$f" '"Read(./private/**)" in d["permissions"]["deny"] and "Bash(rm -rf *)" in d["permissions"]["deny"]')"
check "settings: seeded deny present" True "$(jq_py "$f" '"Bash(eval *)" in d["permissions"]["deny"] and "Read(**/*.pem)" in d["permissions"]["deny"]')"
check "settings: seeded ask present" True "$(jq_py "$f" '"Bash(curl *)" in d["permissions"]["ask"]')"
check "settings: project allow kept" True "$(jq_py "$f" 'd["permissions"]["allow"]==["Bash(git status)","Bash(pnpm test)"]')"
check "settings: project hook kept" True "$(jq_py "$f" 'any("project-lint.sh" in str(h) for g in d["hooks"]["PreToolUse"] for h in g["hooks"])')"
check "settings: seeded hook kept" True "$(jq_py "$f" 'any("protect-files.sh" in str(h) for g in d["hooks"]["PreToolUse"] for h in g["hooks"]) and "Stop" in d["hooks"]')"
check "settings: project env kept" bar "$(jq_py "$f" 'd["env"]["FOO"]')"
check "settings: sidecar removed" no "$([ -e "$f.templatecentral-new" ] && echo yes || echo no)"
contains "settings: message names regen" "regen-harness.sh" "$out"
# control: taking the template whole loses the project's rules and hook
dn=$(fixture s1n .claude/settings.json "$T/proj-settings.json" "$TPL_TS"); naive "$dn" .claude/settings.json
check "settings control: naive mv drops the project deny" False "$(jq_py "$dn/.claude/settings.json" '"Read(./private/**)" in d["permissions"]["deny"]')"
check "settings control: naive mv drops the project hook" False "$(jq_py "$dn/.claude/settings.json" 'any("project-lint.sh" in str(h) for g in d["hooks"]["PreToolUse"] for h in g["hooks"])')"
# merging twice from the merged file is stable
cp "$TPL_TS" "$f.templatecentral-new"; cp "$f" "$T/once.json"
run "$d" .claude/settings.json >/dev/null; check "settings: idempotent" "$(sha "$T/once.json")" "$(sha "$f")"
# a merge that changes no byte reviews nothing for the next refresh: it prints the --keep command
keepcmd="--keep .claude/settings.json (then run --apply again)"
absent "settings: a merge that changes the file prints no --keep command" "--keep" "$out"
cp "$TPL_TS" "$f.templatecentral-new"
out2=$(run "$d" .claude/settings.json); check "settings: unchanged merge exits 0" 0 $?
check "settings: unchanged merge leaves the file" "$(sha "$T/once.json")" "$(sha "$f")"
contains "settings: unchanged merge prints the --keep command" "$keepcmd" "$out2"
# the printed command pastes back as written: a path with a space, a $, a backtick and a quote stays one argument
# shellcheck disable=SC2016  # the literal $x and `y` are the point of this path
dq=$(fixture 'q $x `y` "z' .claude/settings.json "$T/once.json" "$TPL_TS")
line=$(run "$dq" .claude/settings.json | grep 'To settle it, run: ')
line=${line#*To settle it, run: }; line=${line%" (then run --apply again)"}
eval "set -- $line"
check "settings: printed command names the refresh script" "$ROOT/skills/migrate/general/harness-refresh.sh" "${2-}"
check "settings: printed command keeps the project path whole" "$dq" "${3-}"

# a project variant of a seeded hook is replaced by the template's and named
python3 - "$T/proj-settings.json" "$T/variant.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["hooks"]["PreToolUse"].append({"matcher": "Edit", "hooks": [{"type": "command", "command": "true", "args": ["x/.claude/hooks/protect-files.sh"], "timeout": 1}]})
json.dump(d, open(sys.argv[2], "w"))
PY
d=$(fixture s2 .claude/settings.json "$T/variant.json" "$TPL_TS")
out=$(run "$d" .claude/settings.json); check "settings variant: exits 0" 0 $?
contains "settings variant: named" "your variant of the seeded hook protect-files.sh" "$out"
check "settings variant: weak copy gone" 0 "$(grep -c '"timeout": 1\b' "$d/.claude/settings.json")"

# an entry an older release seeded, never edited, is not called the owner's variant; only a released body proves that form
mkdir -p "$T/old-gen"; cp "$SCRIPT" "$ROOT/skills/migrate/general/superseded-seeded.txt" "$T/old-gen/"
python3 - "$TPL_TS" "$T/old-release.json" "$T/old-owner.json" "$T/old-edited.json" <<'PY'
import json, sys
def old(timeout):
    d = json.load(open(sys.argv[1]))
    for g in d["hooks"]["PreToolUse"]:
        for h in g["hooks"]:
            if "protect-files" in json.dumps(h):
                h["timeout"] = timeout
    return d
json.dump(old(2), open(sys.argv[2], "w"), indent=2)
d = old(2); d["permissions"]["deny"].append("Read(./private/**)"); json.dump(d, open(sys.argv[3], "w"), indent=2)
json.dump(old(3), open(sys.argv[4], "w"), indent=2)
PY
printf '%s\t0.0.9\t.claude/settings.json\n' "$(sha "$T/old-release.json")" >"$T/old-gen/pristine-hashes.txt"
oldcase() { # <name> <project settings> <base copy>
  local d; d=$(fixture "$1" .claude/settings.json "$2" "$TPL_TS"); mkdir -p "$d/.claude/.harness-base/.claude"; cp "$3" "$d/.claude/.harness-base/.claude/settings.json"
  bash "$T/old-gen/harness-merge.sh" "$d" .claude/settings.json 2>&1
}
out=$(oldcase old1 "$T/old-owner.json" "$T/old-release.json"); check "older seeded entry: exits 0" 0 $?
contains "older seeded entry: named as older" "the older seeded entry of the hook protect-files.sh" "$out"
absent "older seeded entry: not called the owner's" "your variant" "$out"
out=$(oldcase old2 "$T/old-edited.json" "$T/old-release.json"); contains "edited older entry: the owner's variant" "your variant of the seeded hook protect-files.sh" "$out"
out=$(oldcase old3 "$T/old-edited.json" "$T/old-edited.json"); contains "a base copy that is no released body proves nothing" "your variant of the seeded hook protect-files.sh" "$out"

# refusals: nothing written, sidecar stays
refuses() { # name, mutation python expression on d, expected text
  python3 - "$T/proj-settings.json" "$T/bad.json" "$2" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
exec(sys.argv[3])
json.dump(d, open(sys.argv[2], "w"))
PY
  local dd; dd=$(fixture "r-$1" .claude/settings.json "$T/bad.json" "$TPL_TS")
  local before; before=$(sha "$dd/.claude/settings.json")
  local o; o=$(run "$dd" .claude/settings.json); check "settings refuse $1: exits 1" 1 $?
  contains "settings refuse $1: message" "$3" "$o"
  check "settings refuse $1: file untouched" "$before" "$(sha "$dd/.claude/settings.json")"
  check "settings refuse $1: sidecar kept" yes "$([ -e "$dd/.claude/settings.json.templatecentral-new" ] && echo yes || echo no)"
}
refuses allow-eval 'd["permissions"]["allow"].append("Bash(eval *)")' "would weaken the seeded deny rule"
refuses allow-bare 'd["permissions"]["allow"].append("Bash")' "would weaken the seeded deny rule"
refuses allow-glob 'd["permissions"]["allow"].append("Read(**)")' "would weaken the seeded deny rule"
refuses allow-env 'd["permissions"]["allow"].append("Read(**/.env)")' "would weaken the seeded deny rule"
refuses bypass 'd["permissions"]["defaultMode"]="bypassPermissions"' "defaultMode"
refuses disable 'd["disableAllHooks"]=True' "disableAllHooks"
refuses unknown-perm 'd["permissions"]["additionalDirectories"]=["/"]' "permissions.additionalDirectories"
# a narrower allow is fine (deny still wins)
python3 - "$T/proj-settings.json" "$T/ok2.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["permissions"]["allow"].append("Bash(eval ls)")
json.dump(d, open(sys.argv[2], "w"))
PY
d=$(fixture s3 .claude/settings.json "$T/ok2.json" "$TPL_TS"); run "$d" .claude/settings.json >/dev/null; check "settings: narrower allow accepted" 0 $?
# invalid JSON and duplicate keys
printf '{ "permissions": ' >"$T/broken.json"
d=$(fixture s4 .claude/settings.json "$T/broken.json" "$TPL_TS"); out=$(run "$d" .claude/settings.json); check "settings: broken JSON exits 1" 1 $?
printf '{ "permissions": {"deny": ["a"]}, "permissions": {} }' >"$T/dup.json"
d=$(fixture s5 .claude/settings.json "$T/dup.json" "$TPL_TS"); out=$(run "$d" .claude/settings.json); check "settings: duplicate key exits 1" 1 $?
contains "settings: duplicate key named" "repeats the key" "$out"

# ---- CHANGELOG.md
printf '# Changelog\n\n## 1.2.0\n- real history\n' >"$T/proj-cl.md"
d=$(fixture c1 CHANGELOG.md "$T/proj-cl.md" "$TPL_CL")
before=$(sha "$d/CHANGELOG.md")
out=$(run "$d" CHANGELOG.md); check "changelog: refused exits 1" 1 $?
check "changelog: history untouched" "$before" "$(sha "$d/CHANGELOG.md")"
check "changelog: sidecar kept" yes "$([ -e "$d/CHANGELOG.md.templatecentral-new" ] && echo yes || echo no)"
contains "changelog: message" "history" "$out"
dn=$(fixture c1n CHANGELOG.md "$T/proj-cl.md" "$TPL_CL"); naive "$dn" CHANGELOG.md
check "changelog control: naive mv drops the history" 0 "$(grep -c 'real history' "$dn/CHANGELOG.md")"
check "changelog: project history still there" 1 "$(grep -c 'real history' "$d/CHANGELOG.md")"

# ---- verify-harness.sh
cp "$TPL_VH" "$T/vh-clean.sh"
d=$(fixture v1 .claude/verify-harness.sh "$T/vh-clean.sh" "$TPL_VH"); chmod 755 "$d/.claude/verify-harness.sh"
mkdir -p "$d/.claude/.harness-base/.claude"; printf 'old release\n' >"$d/.claude/.harness-base/.claude/verify-harness.sh"
out=$(run "$d" .claude/verify-harness.sh); check "verify: unchanged project file merges" 0 $?
check "verify: the base copy now equals the new template" "$(sha "$TPL_VH")" "$(sha "$d/.claude/.harness-base/.claude/verify-harness.sh")"
check "verify: sidecar removed" no "$([ -e "$d/.claude/verify-harness.sh.templatecentral-new" ] && echo yes || echo no)"
check "verify: mode kept" 755 "$(if stat -f %Lp "$d/.claude/verify-harness.sh" >/dev/null 2>&1; then stat -f %Lp "$d/.claude/verify-harness.sh"; else stat -c %a "$d/.claude/verify-harness.sh"; fi)"
{ cat "$TPL_VH"; printf '%s\n' 'echo "guard=project-extra"' 'echo "second project line"'; } >"$T/vh-extra.sh"
d=$(fixture v2 .claude/verify-harness.sh "$T/vh-extra.sh" "$TPL_VH")
before=$(sha "$d/.claude/verify-harness.sh")
out=$(run "$d" .claude/verify-harness.sh); check "verify: project line refused exits 1" 1 $?
contains "verify: names the guard line" 'echo "guard=project-extra"' "$out"
contains "verify: names the second line" 'echo "second project line"' "$out"
check "verify: file untouched" "$before" "$(sha "$d/.claude/verify-harness.sh")"
check "verify: sidecar kept" yes "$([ -e "$d/.claude/verify-harness.sh.templatecentral-new" ] && echo yes || echo no)"
dn=$(fixture v2n .claude/verify-harness.sh "$T/vh-extra.sh" "$TPL_VH"); naive "$dn" .claude/verify-harness.sh
check "verify control: naive mv drops the line" 0 "$(grep -c 'guard=project-extra' "$dn/.claude/verify-harness.sh")"

# ---- path and link safety
d=$(fixture p1 .claude/settings.json "$T/proj-settings.json" "$TPL_TS")
echo a >"$d/AGENTS.md"; echo b >"$d/AGENTS.md.templatecentral-new"
out=$(run "$d" AGENTS.md); check "other path refused" 1 $?
contains "other path: AGENTS.md is not a seeded path" "not a path the template seeds" "$out"
rm "$d/.claude/settings.json.templatecentral-new"; ln -s "$TPL_TS" "$d/.claude/settings.json.templatecentral-new"
out=$(run "$d" .claude/settings.json); check "symlink sidecar refused" 1 $?
d=$(fixture p2 .claude/settings.json "$T/proj-settings.json" "$TPL_TS")
out=$(run "$d" ../x); check "dotdot path exits 2" 2 $?

# ---- more verify-harness.sh cases
# CRLF project file: refused, the cause named once instead of every line listed
sed 's/$/\r/' "$TPL_VH" >"$T/vh-crlf.sh"
d=$(fixture v3 .claude/verify-harness.sh "$T/vh-crlf.sh" "$TPL_VH")
out=$(run "$d" .claude/verify-harness.sh); check "verify CRLF: refused exits 1" 1 $?
contains "verify CRLF: cause named" "CRLF line endings" "$out"
check "verify CRLF: not every line listed" 0 "$(printf '%s\n' "$out" | grep -c 'absent from the new version')"
check "verify CRLF: file untouched" "$(sha "$T/vh-crlf.sh")" "$(sha "$d/.claude/verify-harness.sh")"
# CRLF in the new version is refused the same way
d=$(fixture v3b .claude/verify-harness.sh "$TPL_VH" "$T/vh-crlf.sh")
out=$(run "$d" .claude/verify-harness.sh); check "verify CRLF sidecar: refused exits 1" 1 $?
contains "verify CRLF sidecar: cause named" "CRLF line endings" "$out"
check "verify CRLF sidecar: project file untouched" "$(sha "$TPL_VH")" "$(sha "$d/.claude/verify-harness.sh")"
# a project file with no trailing newline and no other change merges
printf '%s' "$(cat "$TPL_VH")" >"$T/vh-nonl.sh"
d=$(fixture v4 .claude/verify-harness.sh "$T/vh-nonl.sh" "$TPL_VH")
out=$(run "$d" .claude/verify-harness.sh); check "verify no trailing newline: merges" 0 $?
# a line that is in the new version but moved: refused (fail closed)
awk 'NR == 1 { first = $0; next } { print } END { print first }' "$TPL_VH" >"$T/vh-moved.sh"
d=$(fixture v5 .claude/verify-harness.sh "$T/vh-moved.sh" "$TPL_VH")
out=$(run "$d" .claude/verify-harness.sh); check "verify moved line: refused exits 1" 1 $?
contains "verify moved line: named" "out of place or repeated" "$out"
check "verify moved line: file untouched" "$(sha "$T/vh-moved.sh")" "$(sha "$d/.claude/verify-harness.sh")"
# a repeated template line: refused
{ cat "$TPL_VH"; printf '%s\n' 'set -euo pipefail'; } >"$T/vh-dup.sh"
d=$(fixture v6 .claude/verify-harness.sh "$T/vh-dup.sh" "$TPL_VH")
out=$(run "$d" .claude/verify-harness.sh); check "verify repeated line: refused exits 1" 1 $?
# second run after a merge and after a refusal
d=$(fixture v7 .claude/verify-harness.sh "$TPL_VH" "$TPL_VH"); run "$d" .claude/verify-harness.sh >/dev/null
out=$(run "$d" .claude/verify-harness.sh); check "verify second run: nothing to merge exits 1" 1 $?
contains "verify second run: names the missing file" "does not exist" "$out"
d=$(fixture v8 .claude/verify-harness.sh "$T/vh-extra.sh" "$TPL_VH"); run "$d" .claude/verify-harness.sh >/dev/null 2>&1
h1=$(sha "$d/.claude/verify-harness.sh"); out=$(run "$d" .claude/verify-harness.sh); check "verify refusal repeated: exits 1" 1 $?
check "verify refusal repeated: same file" "$h1" "$(sha "$d/.claude/verify-harness.sh")"

# ---- changelog dispatch comes first
d=$(fixture c2 CHANGELOG.md "$T/proj-cl.md" "$TPL_CL"); rm "$d/CHANGELOG.md.templatecentral-new"
out=$(run "$d" CHANGELOG.md); check "changelog without sidecar: refused exits 1" 1 $?
contains "changelog without sidecar: history reason, not the sidecar one" "holds your project's history" "$out"
d=$(fixture c3 CHANGELOG.md "$T/proj-cl.md" "$TPL_CL"); mkdir "$d/real-claude"; ln -s real-claude "$d/.claude"
out=$(run "$d" CHANGELOG.md); contains "changelog with symlinked .claude: history reason" "holds your project's history" "$out"

# ---- paths with spaces, links, settings edge cases
d=$(fixture "dir with space" .claude/settings.json "$T/proj-settings.json" "$TPL_TS")
out=$(run "$d" .claude/settings.json); check "project path with spaces: merges" 0 $?
d=$(fixture l1 .claude/settings.json "$T/proj-settings.json" "$TPL_TS"); mv "$d/.claude" "$d/real"; ln -s real "$d/.claude"
out=$(run "$d" .claude/settings.json); check "symlinked .claude refused" 1 $?
contains "symlinked .claude: named" ".claude is a symlink" "$out"
d=$(fixture l2 .claude/settings.json "$T/proj-settings.json" "$TPL_TS"); mv "$d/.claude/settings.json" "$d/real.json"; ln -s ../real.json "$d/.claude/settings.json"
out=$(run "$d" .claude/settings.json); check "symlinked target refused" 1 $?
contains "symlinked target: named" "is a symlink" "$out"
refuses unknown-top 'd["somethingNew"]={"x":1}' "somethingNew"
refuses disable-hooks-false 'd["disableAllHooks"]=False' "disableAllHooks"
refuses unknown-permissions-key 'd["permissions"]["bogus"]=[]' "permissions.bogus"
# a template that switches hooks off is refused by the post-merge check
python3 - "$TPL_TS" "$T/tpl-disable.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["disableAllHooks"] = True
json.dump(d, open(sys.argv[2], "w"))
PY
d=$(fixture td .claude/settings.json "$T/proj-settings.json" "$T/tpl-disable.json"); h1=$(sha "$d/.claude/settings.json")
out=$(run "$d" .claude/settings.json); check "template disableAllHooks: refused exits 1" 1 $?
contains "template disableAllHooks: internal check names it" "internal check: disableAllHooks is on" "$out"
check "template disableAllHooks: file untouched" "$h1" "$(sha "$d/.claude/settings.json")"
# the kept keys come through verbatim
python3 - "$T/proj-settings.json" "$T/keys.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1])); d["statusLine"] = {"type": "command", "command": "echo hi"}; d["model"] = "m"
json.dump(d, open(sys.argv[2], "w"))
PY
d=$(fixture k1 .claude/settings.json "$T/keys.json" "$TPL_TS"); run "$d" .claude/settings.json >/dev/null
check "settings: statusLine and model kept" True "$(jq_py "$d/.claude/settings.json" 'd["statusLine"]["command"]=="echo hi" and d["model"]=="m"')"
# a refusal twice leaves the same bytes
d=$(fixture k2 .claude/settings.json "$T/bad.json" "$TPL_TS"); run "$d" .claude/settings.json >/dev/null 2>&1; h1=$(sha "$d/.claude/settings.json")
run "$d" .claude/settings.json >/dev/null 2>&1; check "settings refusal repeated: same file" "$h1" "$(sha "$d/.claude/settings.json")"

# ---- the sidecar cannot be removed: truthful warning
d=$(fixture w1 .claude/verify-harness.sh "$TPL_VH" "$TPL_VH")
mkdir -p "$T/bin"; printf '#!/bin/sh\nexit 1\n' >"$T/bin/rm"; chmod +x "$T/bin/rm"
out=$(PATH="$T/bin:$PATH" run "$d" .claude/verify-harness.sh); check "unremovable sidecar: still exit 0" 0 $?
contains "unremovable sidecar: warns" "could not remove" "$out"
case "$out" in *"and removed"*) echo "FAIL unremovable sidecar: claims it removed the file"; fail=1 ;; *) echo "ok   unremovable sidecar: no false removal claim" ;; esac

# ---- an unedited older verify-harness.sh (it holds a line the new version dropped) is replaced; an edited one is not
# The script reads the released-hash list beside itself, so the case runs a copy of it with its own lists.
mkdir -p "$T/gen"; cp "$SCRIPT" "$T/gen/harness-merge.sh"
{ printf '%s\n' 'echo "a check an older release had"'; cat "$TPL_VH"; } >"$T/vh-old.sh"
printf '%s\t%s\t%s\n' "$(sha "$T/vh-old.sh")" 0.0.9 .claude/verify-harness.sh >"$T/gen/pristine-hashes.txt"
: >"$T/gen/superseded-seeded.txt"
runcopy() { bash "$T/gen/harness-merge.sh" "$@" 2>&1; }
d=$(fixture h5a .claude/verify-harness.sh "$T/vh-old.sh" "$TPL_VH")
out=$(runcopy "$d" .claude/verify-harness.sh); check "H5 unedited older release: replaced, exits 0" 0 $?
check "H5 unedited older release: the file is the new version" "$(sha "$TPL_VH")" "$(sha "$d/.claude/verify-harness.sh")"
check "H5 unedited older release: sidecar removed" no "$([ -e "$d/.claude/verify-harness.sh.templatecentral-new" ] && echo yes || echo no)"
{ cat "$T/vh-old.sh"; printf '%s\n' 'echo "guard=project-extra"'; } >"$T/vh-old-edited.sh"
d=$(fixture h5b .claude/verify-harness.sh "$T/vh-old-edited.sh" "$TPL_VH")
out=$(runcopy "$d" .claude/verify-harness.sh); check "H5 edited older release: refused exits 1" 1 $?
check "H5 edited older release: file untouched" "$(sha "$T/vh-old-edited.sh")" "$(sha "$d/.claude/verify-harness.sh")"
check "H5 edited older release: sidecar kept" yes "$([ -e "$d/.claude/verify-harness.sh.templatecentral-new" ] && echo yes || echo no)"
# the same older copy with no list entry is refused: the hash list is the only proof
: >"$T/gen/pristine-hashes.txt"
d=$(fixture h5c .claude/verify-harness.sh "$T/vh-old.sh" "$TPL_VH")
out=$(runcopy "$d" .claude/verify-harness.sh); check "H5 older copy not on any list: refused exits 1" 1 $?
# a row of the superseded list proves it too
printf '%s\t%s\t%s\t%s\n' "$(sha "$T/vh-old.sh")" .claude/verify-harness.sh - 0.0.9 >"$T/gen/superseded-seeded.txt"
d=$(fixture h5d .claude/verify-harness.sh "$T/vh-old.sh" "$TPL_VH")
out=$(runcopy "$d" .claude/verify-harness.sh); check "H5 older copy on the superseded list: replaced" 0 $?
# a placeholder-file row (masked) is never proof for a plain file
printf '%s\t%s\t%s\t%s\n' "$(sha "$T/vh-old.sh")" 0.0.9 .claude/verify-harness.sh masked >"$T/gen/pristine-hashes.txt"; : >"$T/gen/superseded-seeded.txt"
d=$(fixture h5e .claude/verify-harness.sh "$T/vh-old.sh" "$TPL_VH")
out=$(runcopy "$d" .claude/verify-harness.sh); check "H5 masked row is no proof: refused exits 1" 1 $?

# ---- retired hook entries: an entry that runs a file retired in superseded-seeded.txt is dropped; other content stays wired
printf 'old retired body\n' >"$T/retired-body.sh"
printf '%s\t%s\t%s\t%s\n' "$(sha "$T/retired-body.sh")" .claude/hooks/old-retired.sh - 0.0.9 >"$T/gen/superseded-seeded.txt"
cat >"$T/proj-retired.json" <<'J'
{
  "hooks": {
    "PostToolUse": [
      { "matcher": "Edit", "hooks": [{ "type": "command", "command": "bash", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/old-retired.sh"] }, { "type": "command", "command": "bash", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/project-lint.sh"] }] }
    ]
  }
}
J
hookhas() { jq_py "$1" "any('$2' in str(h) for ev in d['hooks'].values() for g in ev for h in g['hooks'])"; }
d=$(fixture r1 .claude/settings.json "$T/proj-retired.json" "$TPL_TS"); mkdir -p "$d/.claude/hooks"; cp "$T/retired-body.sh" "$d/.claude/hooks/old-retired.sh"
out=$(runcopy "$d" .claude/settings.json); check "retired hook (shipped body): merge exits 0" 0 $?
check "retired hook (shipped body): entry dropped" False "$(hookhas "$d/.claude/settings.json" old-retired.sh)"
check "retired hook (shipped body): the project's own hook stays in the same group" True "$(hookhas "$d/.claude/settings.json" project-lint.sh)"
contains "retired hook (shipped body): the drop is named" "dropped your hook entry" "$out"
d=$(fixture r2 .claude/settings.json "$T/proj-retired.json" "$TPL_TS")
out=$(runcopy "$d" .claude/settings.json); check "retired hook (file gone): merge exits 0" 0 $?
check "retired hook (file gone): entry dropped" False "$(hookhas "$d/.claude/settings.json" old-retired.sh)"
d=$(fixture r3 .claude/settings.json "$T/proj-retired.json" "$TPL_TS"); mkdir -p "$d/.claude/hooks"; printf 'my own check\n' >"$d/.claude/hooks/old-retired.sh"
out=$(runcopy "$d" .claude/settings.json); check "retired hook (other content): merge exits 0" 0 $?
check "retired hook (other content): entry kept" True "$(hookhas "$d/.claude/settings.json" old-retired.sh)"
contains "retired hook (other content): the keep is named" "kept your hook entry" "$out"

# retired match is the executed script only: command itself, or the script right after an interpreter
cat >"$T/proj-retired-forms.json" <<'J'
{
  "hooks": {
    "PostToolUse": [
      { "matcher": "Edit", "hooks": [
        { "type": "command", "command": "\"$CLAUDE_PROJECT_DIR\"/.claude/hooks/old-retired.sh" },
        { "type": "command", "command": "bash .claude/hooks/old-retired.sh" },
        { "type": "command", "command": "node", "args": ["tools/x.js", "--skip", ".claude/hooks/old-retired.sh"] },
        { "type": "command", "command": "node tools/y.js --skip .claude/hooks/old-retired.sh" },
        { "type": "command", "command": "bash", "args": ["-c", "echo .claude/hooks/old-retired.sh"] },
        { "type": "command", "command": "bash", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/project-lint.sh"] }
      ] }
    ]
  }
}
J
d=$(fixture r4 .claude/settings.json "$T/proj-retired-forms.json" "$TPL_TS")
out=$(runcopy "$d" .claude/settings.json); check "retired match: merge exits 0" 0 $?
check "retired match: command-is-the-hook form dropped" 0 "$(jq_py "$d/.claude/settings.json" "sum('\"\$CLAUDE_PROJECT_DIR\"/.claude/hooks/old-retired.sh' == h.get('command') for ev in d['hooks'].values() for g in ev for h in g['hooks'])")"
check "retired match: bash <hook> form dropped" 0 "$(jq_py "$d/.claude/settings.json" "sum(h.get('command') == 'bash .claude/hooks/old-retired.sh' for ev in d['hooks'].values() for g in ev for h in g['hooks'])")"
check "retired match: project tool with the path as an option value (args form) kept" True "$(hookhas "$d/.claude/settings.json" tools/x.js)"
check "retired match: project tool with the path as an option value (string form) kept" True "$(hookhas "$d/.claude/settings.json" tools/y.js)"
check "retired match: bash -c with the path in a string kept" True "$(hookhas "$d/.claude/settings.json" 'echo .claude/hooks/old-retired.sh')"
check "retired match: project tool with no retired mention kept" True "$(hookhas "$d/.claude/settings.json" project-lint.sh)"

# retired hook, file not on the shipped list but equal to the copy harness.json records as seeded (shape-c): the project never changed it, entry dropped
mkharness() { printf '{ "seeded_files": { "%s": { "origin_hash": "%s", "path": "%s" } } }\n' "$2" "$3" "$2" >"$1/.claude/harness.json"; }
d=$(fixture r5 .claude/settings.json "$T/proj-retired.json" "$TPL_TS"); mkdir -p "$d/.claude/hooks"; printf 'seeded by an older release\n' >"$d/.claude/hooks/old-retired.sh"
mkharness "$d" .claude/hooks/old-retired.sh "$(sha "$d/.claude/hooks/old-retired.sh")"
out=$(runcopy "$d" .claude/settings.json); check "retired hook (recorded copy): merge exits 0" 0 $?
check "retired hook (recorded copy): entry dropped" False "$(hookhas "$d/.claude/settings.json" old-retired.sh)"
contains "retired hook (recorded copy): the drop is named" "you did not change it" "$out"
d=$(fixture r6 .claude/settings.json "$T/proj-retired.json" "$TPL_TS"); mkdir -p "$d/.claude/hooks"; printf 'edited since\n' >"$d/.claude/hooks/old-retired.sh"
mkharness "$d" .claude/hooks/old-retired.sh "$(printf 'seeded by an older release\n' | sha /dev/stdin)"
out=$(runcopy "$d" .claude/settings.json); check "retired hook (edited after record): merge exits 0" 0 $?
check "retired hook (edited after record): entry kept" True "$(hookhas "$d/.claude/settings.json" old-retired.sh)"
contains "retired hook (edited after record): the keep names the cause" "holds your own changes" "$out"

# ---- verify-harness.sh: a file that harness.json records as seeded is replaced, the lines the template lacks are named (shape-b and shape-a)
cat >"$T/vh-shape-a.sh" <<'V'
#!/usr/bin/env bash
# Harness integrity sensor, as adapted by a project header that no release ever shipped.
set -euo pipefail
manifest=".claude/harness.json"
echo "old body"
V
cat >"$T/vh-shape-b.sh" <<'V'
#!/usr/bin/env bash
set -euo pipefail
guard='^(\.husky/[^/_]+$|\.claude/hooks/|\.claude/settings\.json$)'
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
V
for shape in shape-a shape-b; do
  d=$(fixture vh-$shape .claude/verify-harness.sh "$T/vh-$shape.sh" "$TPL_VH")
  mkharness "$d" .claude/verify-harness.sh "$(sha "$T/vh-$shape.sh")"
  out=$(run "$d" .claude/verify-harness.sh); check "verify $shape shape: recorded copy is replaced, exit 0" 0 $?
  check "verify $shape shape: file is the template" "$(sha "$TPL_VH")" "$(sha "$d/.claude/verify-harness.sh")"
  check "verify $shape shape: sidecar removed" no "$([ -e "$d/.claude/verify-harness.sh.templatecentral-new" ] && echo yes || echo no)"
  contains "verify $shape shape: the dropped lines are named" "these" "$out"
done
contains "verify shape-b shape: the husky guard line is named" "guard='^(\\.husky" "$out"
# an edit after the record is still a project change: refused as before
d=$(fixture vh-edited .claude/verify-harness.sh "$T/vh-shape-b.sh" "$TPL_VH")
mkharness "$d" .claude/verify-harness.sh "$(sha "$T/vh-shape-a.sh")"
out=$(run "$d" .claude/verify-harness.sh); check "verify edited after record: refused exits 1" 1 $?
check "verify edited after record: file untouched" "$(sha "$T/vh-shape-b.sh")" "$(sha "$d/.claude/verify-harness.sh")"

# a re-baselined edit (regen-harness.sh stored the edited file's hash) reads as the seeded copy and is replaced; more than 20 dropped lines end with an "and N more" line
{ echo '#!/usr/bin/env bash'; i=1; while [ "$i" -le 25 ]; do echo "echo project-only-line-$i"; i=$((i + 1)); done; } >"$T/vh-rebaselined.sh"
d=$(fixture vh-rebase .claude/verify-harness.sh "$T/vh-rebaselined.sh" "$TPL_VH")
mkharness "$d" .claude/verify-harness.sh "$(sha "$T/vh-rebaselined.sh")"
out=$(run "$d" .claude/verify-harness.sh); check "verify re-baselined: replaced, exit 0" 0 $?
check "verify re-baselined: file is the template" "$(sha "$TPL_VH")" "$(sha "$d/.claude/verify-harness.sh")"
contains "verify re-baselined: the first dropped line is named" "project-only-line-1" "$out"
contains "verify re-baselined: the omitted count is named" "and 5 more line(s) not shown" "$out"
case "$out" in *project-only-line-25*) echo "FAIL verify re-baselined: line 25 should be cut"; fail=1 ;; *) echo "ok   verify re-baselined: lines past 20 are cut" ;; esac

# ---- a dropped NAME= line that project code reads is named in a WARN; the 7.x guard= line is one such name (no compat block is kept for it)
{ echo '#!/usr/bin/env bash'; echo "guard='no-em-dash'"; echo 'echo only-text-line'; } >"$T/vh-guard.sh"
{ echo '#!/usr/bin/env bash'; echo "limit='5'"; echo 'echo only-text-line'; } >"$T/vh-limit.sh"
warnfix() { # <name> <file to add to the project, relative> <content> [old verify-harness body, default vh-guard.sh]
  local old=${4:-$T/vh-guard.sh} d; d=$(fixture "$1" .claude/verify-harness.sh "$old" "$TPL_VH")
  mkharness "$d" .claude/verify-harness.sh "$(sha "$old")"
  mkdir -p "$d/$(dirname "$2")"; printf '%s\n' "$3" >"$d/$2"
  git -C "$d" init -q && git -C "$d" add -A -f && echo "$d"
}
d=$(warnfix wg1 test/architecture/no-em-dash.test.ts "const m = text.match(/^limit='(.+)'\$/m); // ^limit=" "$T/vh-limit.sh")
out=$(run "$d" .claude/verify-harness.sh); check "dropped-key WARN: merge exits 0" 0 $?
contains "dropped-key WARN: warns" "WARN: project files outside .claude/" "$out"
contains "dropped-key WARN: names file:line" "test/architecture/no-em-dash.test.ts:1:" "$out"
contains "dropped-key WARN: names the replacement" "gate-ratchet.sh --list-guarded HEAD" "$out"
check "dropped-key WARN: project file untouched" 1 "$(grep -c 'limit=' "$d/test/architecture/no-em-dash.test.ts")"
check "dropped-key WARN: no compat block for another key" 0 "$(grep -c '^# begin templatecentral compat guard=' "$d/.claude/verify-harness.sh")"
d=$(warnfix wg1g test/architecture/no-em-dash.test.ts "const m = text.match(/^guard='(.+)'\$/m); // ^guard=")
out=$(run "$d" .claude/verify-harness.sh); check "guard= reader: merge exits 0" 0 $?
contains "guard= reader: named in the WARN" "WARN: project files outside .claude/" "$out"
check "guard= reader: the line is gone and no compat block is kept" 0 "$(grep -c 'guard=' "$d/.claude/verify-harness.sh")"
check "guard= reader: project file untouched" 1 "$(grep -c 'guard=' "$d/test/architecture/no-em-dash.test.ts")"
d=$(warnfix wg2 src/readme.txt "nothing here reads that")
out=$(run "$d" .claude/verify-harness.sh); check "no reader: merge exits 0" 0 $?
case "$out" in *WARN:*) echo "FAIL no reader: should not WARN"; fail=1 ;; *) echo "ok   no reader: no WARN" ;; esac
d=$(warnfix wg3 .claude/hooks/local/x.sh "grep '^guard=' x")
out=$(run "$d" .claude/verify-harness.sh); check "reader under .claude: merge exits 0" 0 $?
case "$out" in *WARN:*) echo "FAIL reader under .claude: should be ignored"; fail=1 ;; *) echo "ok   reader under .claude: ignored" ;; esac
d=$(fixture wg4 .claude/verify-harness.sh "$T/vh-guard.sh" "$TPL_VH"); mkharness "$d" .claude/verify-harness.sh "$(sha "$T/vh-guard.sh")"
out=$(run "$d" .claude/verify-harness.sh); check "not a git checkout: merge exits 0" 0 $?
case "$out" in *WARN:*) echo "FAIL not a git checkout: should not WARN"; fail=1 ;; *) echo "ok   not a git checkout: no WARN" ;; esac

# ---- stop-checks.sh and lefthook.yml: no line merge; the refusal names the one supported step and writes nothing
for f in .claude/hooks/stop-checks.sh lefthook.yml; do
  d=$T/nm-$(basename "$f"); mkdir -p "$d/$(dirname "$f")"; echo mine >"$d/$f"; echo new >"$d/$f.templatecentral-new"
  out=$(run "$d" "$f"); check "$f: refused exits 1" 1 $?
  contains "$f: names the diff step" "diff $f $f.templatecentral-new" "$out"
  contains "$f: names the take-whole step" "mv -f $f.templatecentral-new $f" "$out"
  check "$f: file untouched" mine "$(cat "$d/$f")"
  check "$f: sidecar kept" yes "$([ -e "$d/$f.templatecentral-new" ] && echo yes || echo no)"
done

# ---- any other seeded file: taken whole when it equals the manifest copy, recorded again so it stays exempt
SF="$ROOT/skills/scaffold/shared/template/scripts/seeded-files.sh"
mkseed() { # <dir> <rel> <recorded-hash>: a manifest with the target row and a second row that must not change
  mkdir -p "$1/.claude"
  printf '{\n  "seeded_files": {\n    "a": { "origin_hash": "%s", "path": "%s" },\n    "b": { "origin_hash": "%s", "path": ".claude/other.sh" }\n  }\n}\n' "$3" "$2" "$(printf x | sha /dev/stdin)" >"$1/.claude/harness.json"; printf '%s\n' "$2" ".claude/other.sh" >"$1/.claude/seeded-paths.txt"
}
printf 'old seeded body\n' >"$T/old-body.sh"; printf 'new template body\n' >"$T/new-body.sh"
d=$(fixture tk1 scripts/check-route-logging.mjs "$T/old-body.sh" "$T/new-body.sh"); mkdir -p "$d/.claude/.harness-base/scripts"; cp "$T/old-body.sh" "$d/.claude/.harness-base/scripts/check-route-logging.mjs"
mkseed "$d" scripts/check-route-logging.mjs "$(sha "$T/old-body.sh")"
before=$(sha "$d/.claude/harness.json")
check "take: control, the seeded list names it before the take" 1 "$(bash "$SF" list "$d" | grep -c check-route-logging)"
out=$(run "$d" scripts/check-route-logging.mjs); check "take: unedited seeded file exits 0" 0 $?
check "take: file is the template" "new template body" "$(cat "$d/scripts/check-route-logging.mjs")"
check "take: sidecar removed" no "$([ -e "$d/scripts/check-route-logging.mjs.templatecentral-new" ] && echo yes || echo no)"
check "take: manifest row holds the new hash" 1 "$(grep -c "\"origin_hash\": \"$(sha "$T/new-body.sh")\", \"path\": \"scripts/check-route-logging.mjs\"" "$d/.claude/harness.json")"
check "take: other manifest row untouched" 1 "$(grep -c '"path": ".claude/other.sh"' "$d/.claude/harness.json")"
check "take: manifest keeps one row per line" 6 "$(wc -l <"$d/.claude/harness.json" | tr -d ' ')"
check "take: base copy follows" "new template body" "$(cat "$d/.claude/.harness-base/scripts/check-route-logging.mjs")"
check "take: still listed as seeded (exempt from comment-shape)" 1 "$(bash "$SF" list "$d" | grep -c check-route-logging)"
check "take: manifest changed" no "$([ "$before" = "$(sha "$d/.claude/harness.json")" ] && echo yes || echo no)"
# control: a hand cp leaves the old hash, so the file drops out of the seeded list and its own regex is judged
dc=$(fixture tk1c scripts/check-route-logging.mjs "$T/old-body.sh" "$T/new-body.sh"); mkseed "$dc" scripts/check-route-logging.mjs "$(sha "$T/old-body.sh")"
cp "$dc/scripts/check-route-logging.mjs.templatecentral-new" "$dc/scripts/check-route-logging.mjs"
check "take control: a hand cp is no longer listed as seeded" 0 "$(bash "$SF" list "$dc" | grep -c check-route-logging)"
# edited since seeding: refused, nothing written
d=$(fixture tk2 scripts/check-route-logging.mjs "$T/old-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/check-route-logging.mjs "$(printf 'something else\n' | sha /dev/stdin)"
out=$(run "$d" scripts/check-route-logging.mjs); check "take: edited file exits 1" 1 $?
contains "take: edited file names the cause" "holds your own changes" "$out"
check "take: edited file untouched" "old seeded body" "$(cat "$d/scripts/check-route-logging.mjs")"
check "take: edited file keeps its sidecar" yes "$([ -e "$d/scripts/check-route-logging.mjs.templatecentral-new" ] && echo yes || echo no)"
# a path the manifest does not record: edited, so refused without the flag (any seeded path, checker or hook), with the exact commands
printf 'my own edit\n' >"$T/mine-body.sh"
for rel in scripts/check-route-logging.mjs .claude/hooks/block-no-verify.sh; do
  k=$(printf '%s' "$rel" | tr -c '[:lower:]' _)
  d=$(fixture "un-$k" "$rel" "$T/mine-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/other.sh deadbeef
  out=$(run "$d" "$rel"); check "unrecorded $rel: edited file exits 1" 1 $?
  contains "unrecorded $rel: names the diff command" "diff $rel $rel.templatecentral-new" "$out"
  contains "unrecorded $rel: names the take command" "--take-seeded" "$out"
  absent "unrecorded $rel: no placeholder in the command" "<skill-dir>" "$out"
  # the printed command is what the reader runs: run it as printed, on a copy of the project
  cmd=${out#*and record it: }; cmd=${cmd%%$'\n'*}
  rm -rf "$d.printed"; cp -R "$d" "$d.printed"; cmd=${cmd//"$d"/"$d.printed"}
  eval "$cmd" >/dev/null 2>&1; check "unrecorded $rel: the printed command runs and takes the template" 0 $?
  check "unrecorded $rel: printed command wrote the template" "new template body" "$(cat "$d.printed/$rel")"
  check "unrecorded $rel: file untouched" "my own edit" "$(cat "$d/$rel")"
  check "unrecorded $rel: sidecar kept" yes "$([ -e "$d/$rel.templatecentral-new" ] && echo yes || echo no)"
  check "unrecorded $rel: manifest untouched" 0 "$(grep -c "\"path\": \"$rel\"" "$d/.claude/harness.json")"
  out=$(run "$d" "$rel" --take-seeded); check "unrecorded $rel: --take-seeded exits 0" 0 $?
  check "unrecorded $rel: file is the template" "new template body" "$(cat "$d/$rel")"
  check "unrecorded $rel: sidecar removed" no "$([ -e "$d/$rel.templatecentral-new" ] && echo yes || echo no)"
  check "unrecorded $rel: manifest row added" 1 "$(grep -c "\"origin_hash\": \"$(sha "$T/new-body.sh")\", \"path\": \"$rel\"" "$d/.claude/harness.json")"
  check "unrecorded $rel: manifest stays valid JSON" ok "$(python3 -c 'import json,sys;json.load(open(sys.argv[1]));print("ok")' "$d/.claude/harness.json")"
  check "unrecorded $rel: manifest keeps one row per line" 7 "$(wc -l <"$d/.claude/harness.json" | tr -d ' ')"
done
# a sidecar for a path the template does not seed: refused with and without the flag, nothing written
for rel in src/app.ts AGENTS.md scripts/not-seeded-anywhere.sh; do
  k=$(printf '%s' "$rel" | tr -c '[:lower:]' _)
  d=$(fixture "ns-$k" "$rel" "$T/mine-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/other.sh deadbeef
  out=$(run "$d" "$rel" --take-seeded); check "non-seeded $rel: --take-seeded exits 1" 1 $?
  contains "non-seeded $rel: says so" "not a path the template seeds" "$out"
  check "non-seeded $rel: file unchanged" "my own edit" "$(cat "$d/$rel")"
  check "non-seeded $rel: manifest has no row" 0 "$(grep -c "\"path\": \"$rel\"" "$d/.claude/harness.json")"
done
d=$(fixture ns-same src/app.ts "$T/new-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/other.sh deadbeef
out=$(run "$d" src/app.ts); check "non-seeded identical: exits 1" 1 $?
check "non-seeded identical: manifest has no row" 0 "$(grep -c '"path": "src/app.ts"' "$d/.claude/harness.json")"
# unrecorded and identical to the template: recorded with no flag and no refusal
d=$(fixture un-same scripts/check-route-logging.mjs "$T/new-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/other.sh deadbeef
out=$(run "$d" scripts/check-route-logging.mjs); check "unrecorded identical: exits 0" 0 $?
absent "unrecorded identical: no NOTE or refusal" "refused" "$out"
check "unrecorded identical: manifest row added" 1 "$(grep -c "\"origin_hash\": \"$(sha "$T/new-body.sh")\", \"path\": \"scripts/check-route-logging.mjs\"" "$d/.claude/harness.json")"
# a recorded file: the flag does not apply, behaviour otherwise unchanged
d=$(fixture rec-flag scripts/p.sh "$T/old-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/p.sh "$(sha "$T/old-body.sh")"
out=$(run "$d" scripts/p.sh --take-seeded); check "recorded: --take-seeded exits 1" 1 $?
check "recorded: file untouched" "old seeded body" "$(cat "$d/scripts/p.sh")"
out=$(run "$d" scripts/p.sh); check "recorded: plain take still exits 0" 0 $?
# a row that already exists is never duplicated (no python3 shape aside): the take of a hand-edited recorded file stays refused
d=$(fixture rec-edit scripts/p.sh "$T/mine-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/p.sh "$(sha "$T/old-body.sh")"
out=$(run "$d" scripts/p.sh); check "recorded and edited: exits 1" 1 $?
# a template with a placeholder
printf 'x __TC_NAME__\n' >"$T/ph.sh"
d=$(fixture tk4 scripts/p.sh "$T/old-body.sh" "$T/ph.sh"); mkseed "$d" scripts/p.sh "$(sha "$T/old-body.sh")"
out=$(run "$d" scripts/p.sh); check "take: placeholder template exits 1" 1 $?
check "take: placeholder refusal leaves the file" "old seeded body" "$(cat "$d/scripts/p.sh")"

# a symlinked parent directory: the take writes nothing outside the project
d=$(fixture tk5 scripts/p.sh "$T/old-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/p.sh "$(sha "$T/old-body.sh")"
mkdir -p "$T/elsewhere"; cp -R "$d/scripts/." "$T/elsewhere/"; rm -rf "$d/scripts"; ln -s "$T/elsewhere" "$d/scripts"
out=$(run "$d" scripts/p.sh); check "take: symlinked parent exits 1" 1 $?
contains "take: symlinked parent names the link" "scripts is a symlink" "$out"
check "take: nothing was written outside the project" "old seeded body" "$(cat "$T/elsewhere/p.sh")"
check "take: no temp file left outside" 0 "$(find "$T/elsewhere" -name '.tc-merge*' | wc -l | tr -d ' ')"
# a symlinked folder under .harness-base is refused too, and nothing is written through it
d=$(fixture tk7 scripts/p.sh "$T/old-body.sh" "$T/new-body.sh"); mkseed "$d" scripts/p.sh "$(sha "$T/old-body.sh")"
mkdir -p "$T/basefar"; rm -rf "$d/.claude/.harness-base/scripts"; mkdir -p "$d/.claude/.harness-base"; ln -s "$T/basefar" "$d/.claude/.harness-base/scripts"
out=$(run "$d" scripts/p.sh); check "take: symlinked base subfolder exits 1" 1 $?
contains "take: symlinked base subfolder names the link" ".claude/.harness-base/scripts is a symlink" "$out"
check "take: nothing was written through the base link" 0 "$(find "$T/basefar" -type f | wc -l | tr -d ' ')"
check "take: the project file is untouched" "old seeded body" "$(cat "$d/scripts/p.sh")"
# the pristine-list branch: the file is a shipped release body that the manifest no longer records
SCB="$ROOT/tests/fixtures/pristine-history/session-context.v6.0.0.body"
d=$(fixture tk6 .claude/hooks/session-context.sh "$SCB" "$T/new-body.sh"); mkseed "$d" .claude/hooks/session-context.sh "$(printf 'not this one\n' | sha /dev/stdin)"
out=$(run "$d" .claude/hooks/session-context.sh); check "take: a shipped release body is taken" 0 $?
check "take: shipped body file is the template" "new template body" "$(cat "$d/.claude/hooks/session-context.sh")"
check "take: shipped body row holds the new hash" 1 "$(grep -c "\"origin_hash\": \"$(sha "$T/new-body.sh")\", \"path\": \".claude/hooks/session-context.sh\"" "$d/.claude/harness.json")"
contains "take: success line says the file matched the manifest copy" "your file matched the copy" "$out"
absent "take: success line makes no claim about lost edits" "no edit of yours is lost" "$out"
check "take: no temp or backup left in .claude" 0 "$(find "$d/.claude" -name '.tc-merge*' | wc -l | tr -d ' ')"

[ "$fail" -eq 0 ] && echo "all harness-merge checks passed"
exit "$fail"
