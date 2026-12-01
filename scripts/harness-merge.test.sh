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
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
# fixture <name> <rel> <project content file> <template file>: a project dir with the project's file and the sidecar
fixture() { local d=$T/$1; mkdir -p "$d/$(dirname "$2")"; cp "$3" "$d/$2"; cp "$4" "$d/$2.templatecentral-new"; echo "$d"; }
run() { bash "$SCRIPT" "$@" 2>&1; }
jq_py() { python3 -c "import json,sys;d=json.load(open(sys.argv[1]));print($2)" "$1"; }

bash "$SCRIPT" >/dev/null 2>&1; check "no arguments exits 2" 2 $?
bash "$SCRIPT" "$T/nope" CHANGELOG.md >/dev/null 2>&1; check "missing dir exits 2" 2 $?

# ---- finding 1: settings.json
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
out=$(run "$d" .claude/settings.json); check "settings: merge exits 0" 0 $?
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
cp "$TPL_TS" "$T/naive.json"
check "settings control: whole take drops project deny" False "$(jq_py "$T/naive.json" '"Read(./private/**)" in d["permissions"]["deny"]')"
# merging twice from the merged file is stable
cp "$TPL_TS" "$f.templatecentral-new"; cp "$f" "$T/once.json"
run "$d" .claude/settings.json >/dev/null; check "settings: idempotent" "$(sha "$T/once.json")" "$(sha "$f")"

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

# ---- finding 2: CHANGELOG.md
printf '# Changelog\n\n## 1.2.0\n- real history\n' >"$T/proj-cl.md"
d=$(fixture c1 CHANGELOG.md "$T/proj-cl.md" "$TPL_CL")
before=$(sha "$d/CHANGELOG.md")
out=$(run "$d" CHANGELOG.md); check "changelog: refused exits 1" 1 $?
check "changelog: history untouched" "$before" "$(sha "$d/CHANGELOG.md")"
check "changelog: sidecar kept" yes "$([ -e "$d/CHANGELOG.md.templatecentral-new" ] && echo yes || echo no)"
contains "changelog: message" "history" "$out"
cp "$TPL_CL" "$T/naive-cl.md"
check "changelog control: whole take drops history" 0 "$(grep -c 'real history' "$T/naive-cl.md")"
check "changelog: project history still there" 1 "$(grep -c 'real history' "$d/CHANGELOG.md")"

# ---- finding 3: verify-harness.sh
cp "$TPL_VH" "$T/vh-clean.sh"
d=$(fixture v1 .claude/verify-harness.sh "$T/vh-clean.sh" "$TPL_VH"); chmod 755 "$d/.claude/verify-harness.sh"
out=$(run "$d" .claude/verify-harness.sh); check "verify: unchanged project file merges" 0 $?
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
cp "$TPL_VH" "$T/naive-vh.sh"
check "verify control: whole take drops the line" 0 "$(grep -c 'guard=project-extra' "$T/naive-vh.sh")"

# ---- path and link safety
d=$(fixture p1 .claude/settings.json "$T/proj-settings.json" "$TPL_TS")
out=$(run "$d" AGENTS.md); check "other path refused" 1 $?
contains "other path: by hand" "by hand" "$out"
rm "$d/.claude/settings.json.templatecentral-new"; ln -s "$TPL_TS" "$d/.claude/settings.json.templatecentral-new"
out=$(run "$d" .claude/settings.json); check "symlink sidecar refused" 1 $?
d=$(fixture p2 .claude/settings.json "$T/proj-settings.json" "$TPL_TS")
out=$(run "$d" ../x); check "dotdot path exits 2" 2 $?

[ "$fail" -eq 0 ] && echo "all harness-merge checks passed"
exit "$fail"
