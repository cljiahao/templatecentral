#!/usr/bin/env bash
# scripts/test-template-copy.sh — tests for the scaffold template trees and the copy
# script that installs them (skills/scaffold/shared/tc-copy.sh, run by harness-kit.md Step 0).
#
# Usage: bash scripts/test-template-copy.sh   (run from anywhere; needs git, python3)
#
# The tests run the real script through the call line the docs give (STACK, CI and PART in the
# environment, the target as its one argument), so they exercise what an agent runs, not a copy of it.
set -uo pipefail
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0

HERE="${PC_SCRIPT_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)}"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=scripts/parallel-cases.sh
source "$HERE/parallel-cases.sh" || { echo "test-template-copy.sh: scripts/parallel-cases.sh missing" >&2; exit 2; }
pc_chunked  # cuts this file at its #@pc-chunk markers and runs the pieces side by side
SK="$REPO_ROOT/skills/scaffold"
SHARED="$SK/shared"
MANIFEST="$SHARED/template.manifest"
KIT_INDEX="$SHARED/harness-kit.md"
T=$(mktemp -d "${TMPDIR:-/tmp}/test-template-copy.XXXXXX") || exit 2
trap 'chmod -R u+w "$T" 2>/dev/null; rm -rf "$T"' EXIT
# The per-path golden store as one `<sha>  <path>` view per combo: $GOLDEN_VIEW/<combo>.sha256.
GOLDEN_VIEW="$T/golden-view"
python3 "$REPO_ROOT/scripts/golden-store.py" load "$REPO_ROOT/tests/golden" "$GOLDEN_VIEW" || { echo "test-template-copy.sh: the golden store is malformed" >&2; exit 2; }

PASS=0
FAIL=0
# snap <dir> — every path under <dir> of any type (files, directories, symlinks), sorted; a refusal test compares it before and after
snap() { (cd "$1" && find . 2>/dev/null | LC_ALL=C sort); }
# shellcheck source=scripts/assert-lib.sh
source "$HERE/assert-lib.sh" || { echo "test-template-copy.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "test-template-copy.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

# snippet <file> <heading regex> <n> — the nth ```bash fence after the first heading that matches.
snippet() {
  python3 - "$1" "$2" "$3" <<'PY'
import re, sys
lines = open(sys.argv[1], encoding="utf-8").read().split("\n")
head, want = re.compile(sys.argv[2]), int(sys.argv[3])
start = next((i for i, l in enumerate(lines) if head.match(l)), None)
if start is None:
    sys.exit(3)
seen = 0
i = start + 1
while i < len(lines) and not re.match(r"^## ", lines[i]):
    if lines[i].strip() == "```bash":
        seen += 1
        j = i + 1
        while lines[j].strip() != "```":
            j += 1
        if seen == want:
            print("\n".join(lines[i + 1:j]))
            sys.exit(0)
        i = j
    i += 1
sys.exit(4)
PY
}

# render_sc <snippet-text> <target> <stack> <ci> [part] — set the STACK, CI and PART lines and put the
# script and target paths into the call line, each shell-quoted so any character in a path arrives
# untouched. A relative path gets a ./ prefix so a leading dash is not read as an option.
render_sc() {
  printf '%s\n' "$1" | python3 -c '
import shlex, sys
sk, tgt, stack, ci = sys.argv[1:5]
part = sys.argv[5] if len(sys.argv) > 5 else None
def q(p):
    return shlex.quote(p if p == "" or p.startswith("/") else "./" + p)
out = []
for line in sys.stdin.read().split("\n"):
    if line.startswith("TC_STACK="):
        line = "TC_STACK=" + shlex.quote(stack)
    elif line.startswith("TC_CI="):
        line = "TC_CI=" + shlex.quote(ci)
    elif line.startswith("TC_PART=") and part is not None:
        line = "TC_PART=" + shlex.quote(part)
    out.append(line)
text = "\n".join(out)
text = text.replace("\"<skill-dir>/shared/tc-copy.sh\"", q(sk + "/shared/tc-copy.sh")).replace("\"<target>\"", q(tgt))
sys.stdout.write(text)
' "$SK" "$2" "$3" "$4" ${5+"$5"}
}

# render <snippet-text> <target> <selector> — a template-tree selector mapped onto STACK and CI:
# "template template-ts" is nextjs, "template template-py" fastapi, "template-ci/github-ts" nextjs on
# GitHub, "template-ci/github-py" fastapi on GitHub, "template-ci/azure" nextjs on Azure (with azure-ts).
render() {
  local stack=bogus ci=""
  case "$3" in
    "template template-ts") stack=nextjs ;;
    "template template-py") stack=fastapi ;;
    template-ci/github-ts) stack=nextjs; ci=github ;;
    template-ci/github-py) stack=fastapi; ci=github ;;
    template-ci/azure) stack=nextjs; ci=azure ;;
    template-ci/nope) stack=nextjs; ci=nope ;;
  esac
  render_sc "$1" "$2" "$stack" "$ci"
}

# The call line every doc runs (harness-kit.md Step 0): the three variables in the environment, the target as the argument.
STEP0='TC_STACK=
TC_CI=
TC_PART=base
export TC_STACK TC_CI TC_PART
bash "<skill-dir>/shared/tc-copy.sh" "<target>"'
# Step B3 runs the same script with PART=ci.
CI_SNIPPET=$(printf '%s\n' "$STEP0" | sed 's/^TC_PART=base$/TC_PART=ci/')
COPY_SCRIPT="$SHARED/tc-copy.sh"
stack_of() { if [[ "$1" == py ]]; then echo fastapi; else echo nextjs; fi; }
run_step0() { # run_step0 <target> <variant ts|py>
  bash -c "$(render_sc "$STEP0" "$1" "$(stack_of "$2")" "")" 2>&1
}
run_ci() { # run_ci <target> <variant ts|py> <host github|azure> — Step B3 requires Step 0's lefthook.yml, so run Step 0 first when it is absent
  [[ -f "$1/lefthook.yml" ]] || bash -c "$(render_sc "$STEP0" "$1" "$(stack_of "$2")" "")" >/dev/null 2>&1
  bash -c "$(render_sc "$CI_SNIPPET" "$1" "$(stack_of "$2")" "$3")" 2>&1
}
run_part() { # run_part <target> <stack> <part> [ci] — the Step 0 script with another PART
  bash -c "$(render_sc "$STEP0" "$1" "$2" "${4:-}" "$3")" 2>&1
}
run_copy() { # run_copy <target> <variant> <host> — Step 0, then the CI step; echoes output, returns the first failing exit code
  local out ec
  out=$(run_step0 "$1" "$2"); ec=$?
  printf '%s\n' "$out"
  [[ $ec -eq 0 ]] || return "$ec"
  run_ci "$1" "$2" "$3"
}
alt_skill() { rm -rf "$T/alt-$1"; mkdir -p "$T/alt-$1/scaffold"; cp -Rp "$SHARED" "$T/alt-$1/scaffold/shared"; echo "$T/alt-$1/scaffold"; }
refuses() {
  local name=$1 sk=$2 sel=$3 tgt=$4 snip=$STEP0 out ec saved=$SK
  [[ "$sel" == template-ci/* ]] && snip=$CI_SNIPPET
  local before
  before=$(snap "$tgt")
  SK=$sk
  out=$(bash -c "$(render "$snip" "$tgt" "$sel")" 2>&1); ec=$?
  SK=$saved
  check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "$name: nonzero exit ($out)"
  check "$before" "$(snap "$tgt")" "$name: nothing copied"
}
STOPLINE="STOP: do not rm or overwrite anything; report this to the user"
hostile_ok() { # hostile_ok <dir name> — Step 0 must copy into the literal path and run nothing
  local name=$1 tgt out ec
  tgt="$T/h/$name"; mkdir -p "$tgt"
  out=$(run_step0 "$tgt" ts); ec=$?
  check 0 "$ec" "hostile_target[$name]: exits 0 ($out)"
  check 1 "$([[ -f "$tgt/.gitleaks.toml" && -x "$tgt/.claude/hooks/session-context.sh" ]] && echo 1 || echo 0)" "hostile_target[$name]: copied into the literal path"
}
refuses_raw() { # refuses_raw <name> <snippet text> <expected message substring>
  local out ec
  out=$(bash -c "$2" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "$1: nonzero exit"
  check 1 "$([[ "$out" == *"$3"* ]] && echo 1 || echo 0)" "$1: message names the cause ($out)"
  check 1 "$([[ "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "$1: ends with the stop line"
}
guard_no_script() { # guard_no_script <name> <skill-dir text> — the call line with the script path replaced; bash must fail to open it and write nothing
  local out ec before
  before=$(snap "$T/h")
  out=$(printf '%s\n' "$STEP0" | python3 -c 'import sys; print(sys.stdin.read().replace("<skill-dir>", sys.argv[1]).replace("<target>", sys.argv[2]))' "$2" "$T/h" | bash 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"No such file"* ]] && echo 1 || echo 0)" "$1: bash cannot open the script ($out)"
  check "$before" "$(snap "$T/h")" "$1: nothing written"
}
norm() { printf '%s\n' "$1" | grep -v '^TC_STACK=\|^TC_CI=\|^TC_PART=\|^WHAT=' ; }
modeof() { stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"; }
refuses_dir() { # refuses_dir <name> <snippet text> <message substring> <dir that must stay empty of new files>
  refuses_raw "$1" "$2" "$3"
}
noop_untouched() { # noop_untouched <name> <target dir>
  local before out ec
  before=$(snap "$2")
  out=$(bash -c "$(render_sc "$NEITHER" "$2" nextjs none)" 2>&1); ec=$?
  check 0 "$ec" "$1: exits 0 ($out)"
  check "$before" "$(snap "$2")" "$1: nothing written"
}
NL_=$'\n'
raw_render() { # raw_render <snippet text> <target> — substitute only the script and target paths; STACK, CI and PART stay as shipped
  printf '%s\n' "$1" | python3 -c 'import shlex, sys; print(sys.stdin.read().replace("\"<skill-dir>/shared/tc-copy.sh\"", shlex.quote(sys.argv[1] + "/shared/tc-copy.sh")).replace("\"<target>\"", shlex.quote(sys.argv[2])))' "$SK" "$2"
}
NX="$SK/nextjs"
STACK_SNIPPET=$(printf '%s\n' "$STEP0" | sed 's/^TC_PART=base$/TC_PART=stack/')
AGENTS_SNIPPET=$(printf '%s\n' "$STEP0" | sed 's/^TC_PART=base$/TC_PART=agents/')
run_stack() { bash -c "$(render_sc "$STACK_SNIPPET" "$1" nextjs "")" 2>&1; }   # run_stack <target>
run_agents() { bash -c "$(render_sc "$AGENTS_SNIPPET" "$1" nextjs "")" 2>&1; } # run_agents <target>
count_files() { find "$1" -type f | wc -l | tr -d ' '; }
N_STACK=$(count_files "$NX/template")
N_AGENTS=$(count_files "$NX/template-agents")
alt_nx() { rm -rf "$T/altnx-$1"; mkdir -p "$T/altnx-$1/scaffold/shared"; cp -p "$SHARED/tc-copy.sh" "$T/altnx-$1/scaffold/shared/"; cp -Rp "$NX" "$T/altnx-$1/scaffold/nextjs"; echo "$T/altnx-$1/scaffold"; }
refuses_nx() {
  local name=$1 sk=$2 snip=$3 tgt=$4 stack=${5:-nextjs} out ec saved=$SK before
  before=$(snap "$tgt")
  SK=$sk
  out=$(bash -c "$(render_sc "$snip" "$tgt" "$stack" "")" 2>&1); ec=$?
  SK=$saved
  check 1 "$([[ $ec -ne 0 && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "$name: nonzero exit and the stop line ($out)"
  check "$before" "$(snap "$tgt")" "$name: nothing copied"
}
stack_manifest_diff() { # stack_manifest_diff <stack dir>
  python3 - "$1" <<'PY'
import os, re, sys
root = sys.argv[1]
trees = ["template", "template-agents", "template-tail"]
actual = {}
for tree in trees:
    for dp, _, fs in os.walk(os.path.join(root, tree)):
        for f in fs:
            full = os.path.join(dp, f)
            data = open(full, "rb").read()
            actual[os.path.relpath(full, root)] = (
                "%o" % (os.stat(full).st_mode & 0o777),
                sorted(set(m.decode() for m in re.findall(rb"__TC_[A-Z0-9_]+__", data))),
                sorted(set(m.decode() for m in re.findall(rb"\[\[post-harness\]\]", data))),
            )
listed = {}
manifest = os.path.join(root, "template.manifest")
if os.path.isfile(manifest):
    for line in open(manifest, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#"):
            cols = line.split()
            if len(cols) != 4:
                print("BADLINE", line)
                continue
            if cols[0] in listed:
                print("DUPLICATE", cols[0])
            listed[cols[0]] = (cols[1], [] if cols[2] == "-" else cols[2].split(","), [] if cols[3] == "-" else cols[3].split(","))
else:
    print("NOMANIFEST", manifest)
if not actual:
    print("EMPTYTREE", root)
for tree in trees:
    if not any(p.startswith(tree + "/") for p in actual):
        print("EMPTYTREE", tree)
for p in sorted(actual):
    if p not in listed:
        print("UNLISTED", p)
        continue
    if listed[p][0] != actual[p][0]:
        print("MODE", p, "manifest", listed[p][0], "tree", actual[p][0])
    if sorted(listed[p][1]) != actual[p][1]:
        print("PLACEHOLDERS", p, "manifest", listed[p][1], "file", actual[p][1])
    if sorted(listed[p][2]) != actual[p][2]:
        print("SEAMS", p, "manifest", listed[p][2], "file", actual[p][2])
for p in sorted(listed):
    if p not in actual:
        print("MISSING", p)
PY
}
big_placeholders() { # big_placeholders <dir>... — one line per template file over 4 KB that carries a placeholder, then TOOMANY when the dirs together hold more than 5 such files
  python3 - "$@" <<'PY'
import os, sys
n = 0
for root in sys.argv[1:]:
    for dp, _, fs in os.walk(root):
        for f in fs:
            full = os.path.join(dp, f)
            data = open(full, "rb").read()
            if b"__TC_" in data:
                n += 1
                if len(data) >= 4096:
                    print("BIG", os.path.relpath(full, root), len(data))
if n > 5:
    print("TOOMANY", n, "placeholder files across", " ".join(sys.argv[1:]))
PY
}
substitute_placeholders() { # substitute_placeholders <dir> <env file>
  python3 - "$1" "$2" <<'PY'
import os, sys
root, env = sys.argv[1:]
values = {}
for line in open(env, encoding="utf-8"):
    line = line.rstrip("\n")
    if line and not line.startswith("#") and "=" in line:
        k, v = line.split("=", 1)
        values[k] = v
for dp, _, fs in os.walk(root):
    for f in fs:
        full = os.path.join(dp, f)
        data = open(full, "rb").read()
        new = data
        for k, v in values.items():
            new = new.replace(("__TC_%s__" % k).encode(), v.encode())
        if new != data:
            open(full, "wb").write(new)
PY
}
VR="$SK/vite-react"
run_vr_stack() { bash -c "$(render_sc "$STACK_SNIPPET" "$1" vite-react "")" 2>&1; }
run_vr_agents() { bash -c "$(render_sc "$AGENTS_SNIPPET" "$1" vite-react "")" 2>&1; }
N_VR=$(count_files "$VR/template")
N_VR_AGENTS=$(count_files "$VR/template-agents")
alt_vr() { rm -rf "$T/altvr-$1"; mkdir -p "$T/altvr-$1/scaffold/shared"; cp -p "$SHARED/tc-copy.sh" "$T/altvr-$1/scaffold/shared/"; cp -Rp "$VR" "$T/altvr-$1/scaffold/vite-react"; echo "$T/altvr-$1/scaffold"; }
vsc() {
  local w="$T/vsc" out ec
  rm -rf "$w"; mkdir -p "$w/scripts" "$w/skills"
  cp "$REPO_ROOT/scripts/validate-scaffold-configs.sh" "$w/scripts/"; cp -R "$SK" "$w/skills/scaffold"
  (cd "$w" && eval "$1")
  out=$(cd "$w" && bash scripts/validate-scaffold-configs.sh 2>&1); ec=$?
  printf '%s\nEXIT=%s\n' "$out" "$ec"
}
commit_fixture() {
  if ! { git -C "$1" init -q -b main && git -C "$1" add -A \
    && git -C "$1" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: scaffold"; }; then
    echo "commit_fixture: fixture commit failed" >&2; exit 1
  fi
}
hash_of() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["seeded_files"][sys.argv[2]]["origin_hash"])' "$1/.claude/harness.json" "$2" 2>&1; }
fin_copy() { rm -rf "$1"; cp -R "$T/finish-pristine" "$1"; }
fin_run() { TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$1" 2>&1; }
leftover() { [ -z "$(find "$1/.claude" -maxdepth 1 -name 'harness.json.*')" ]; }
TAIL_FILE="$SHARED/template-tail/AGENTS-tail.md"
run_tail() { # run_tail <stack> <project dir> [skill-dir for the script] — PART=tail on <project dir>
  (cd "$2" && TC_STACK=$1 TC_PART=tail TC_CI="" bash "${3:-$SK}/shared/tc-copy.sh" "$2" 2>&1)
}
BM='<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->'
EM='<!-- END:templatecentral-tail -->'
no_tail_tmp() { # no_tail_tmp <dir>... — succeeds when no .AGENTS.* temp file is left in any dir
  local d
  for d in "$@"; do ! compgen -G "$d/.AGENTS.*" >/dev/null || return 1; done
}
alt_leaf() { # alt_leaf <name> — a writable skills tree with one fixture leaf, add/zz/leaf, holding two trees; echoes the skills dir
  local d="$T/leaf-$1"; rm -rf "$d"; mkdir -p "$d"; cp -Rp "$SK/.." "$d/skills" 2>/dev/null || cp -Rp "$SK/.." "$d/skills"
  local l="$d/skills/add/zz/leaf"; mkdir -p "$l/template/src/zz" "$l/template-test/test" "$l/template/.claude/skills/zz"
  printf 'export const a = 1;\n' > "$l/template/src/zz/a.ts"; printf 'x\n' > "$l/template-test/test/a.spec.ts"; printf -- '---\nname: zz\n---\n' > "$l/template/.claude/skills/zz/SKILL.md.tmpl"
  printf 'template/src/zz/a.ts 644 - -\ntemplate/.claude/skills/zz/SKILL.md.tmpl 644 - -\ntemplate-test/test/a.spec.ts 644 - -\n' > "$l/template.manifest"
  echo "$d/skills"
}
leaf_run() { # leaf_run <skills dir> <target> [leaf] [tree]
  TC_PART=leaf TC_LEAF="${3-add/zz/leaf}" TC_TREE="${4-}" bash "$1/scaffold/shared/tc-copy.sh" "$2" 2>&1
}
FA="${SHARED%/shared}/fastapi"
fa_stack() { bash -c "$(render_sc "$STACK_SNIPPET" "$1" fastapi "")" 2>&1; }   # fa_stack <target>
fa_agents() { bash -c "$(render_sc "$AGENTS_SNIPPET" "$1" fastapi "")" 2>&1; } # fa_agents <target>
FN_STACK=$(count_files "$FA/template")
FN_AGENTS=$(count_files "$FA/template-agents")
alt_fa() { rm -rf "$T/altfa-$1"; mkdir -p "$T/altfa-$1/scaffold/shared"; cp -p "$SHARED/tc-copy.sh" "$T/altfa-$1/scaffold/shared/"; cp -Rp "$FA" "$T/altfa-$1/scaffold/fastapi"; echo "$T/altfa-$1/scaffold"; }
NS="$REPO_ROOT/skills/scaffold/nestjs"
run_ns_stack() { bash -c "$(render_sc "$STACK_SNIPPET" "$1" nestjs "")" 2>&1; }   # run_ns_stack <target>
run_ns_agents() { bash -c "$(render_sc "$AGENTS_SNIPPET" "$1" nestjs "")" 2>&1; } # run_ns_agents <target>
NS_STACK=$(count_files "$NS/template")
NS_AGENTS=$(count_files "$NS/template-agents")
alt_ns() { rm -rf "$T/altns-$1"; mkdir -p "$T/altns-$1/scaffold/shared"; cp -p "$SHARED/tc-copy.sh" "$T/altns-$1/scaffold/shared/"; cp -Rp "$NS" "$T/altns-$1/scaffold/nestjs"; echo "$T/altns-$1/scaffold"; }
hsb() { awk -v n="$1" -v p="$2" -v f="$3" '$1 == n && $2 == p { print $f }' "$HSB/res.txt"; }
gfc_slow() { # gfc_slow <stack> <hook> <cap value>: four 64 KiB chunks 2 s apart; writes the status, the seconds taken and the cap-message flag
  # Timed on the reading side of the pipe, so the seconds are the hook's own, not the writer's.
  { cat "$GFC/$2.0"; sleep 2; cat "$GFC/$2.1"; sleep 2; cat "$GFC/$2.2"; sleep 2; cat "$GFC/$2.3"; } | {
    s0=$SECONDS
    env TC_HOOK_INPUT_CAP_S="$3" CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$1/$2.sh" >"$GFC/out.$1.$2.$3" 2>&1
    rc=$?
    if grep -qF "within the cap of $3 s" "$GFC/out.$1.$2.$3"; then m=1; else m=0; fi
    echo "$rc $((SECONDS - s0)) $m" >"$GFC/res.$1.$2.$3"
  }
}
r6b_copy() { # <stack> <dir> — the copy the docs give: every part, then the CI host and the manifest
  local st=$1 d=$2 part
  mkdir -p "$d"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$d" >/dev/null 2>&1 || return 1; done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$d" >/dev/null 2>&1 || return 1
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$d" >/dev/null 2>&1 || return 1
}
r6b_n() { grep -cF -- "$2" "$1" 2>/dev/null; } # <file> <fixed text> — the count of matching lines
ci_of() { echo "$1/.github/workflows/ci.yml"; }
r6b_bad() { # <label> <expected message> <template-relative file> <line>...: append the lines to a copy of the shared tree; tc-copy must refuse, say why and write nothing
  local label=$1 want=$2 rel=$3 alt tgt out ec; shift 3
  alt="$T/r6b-bad-$label"; rm -rf "$alt"; mkdir -p "$alt"; cp -Rp "$SHARED" "$alt/shared"
  printf '%s\n' "$@" >> "$alt/shared/$rel"
  tgt="$T/r6b-bad-$label-tgt"; rm -rf "$tgt"; mkdir -p "$tgt"
  out=$(TC_STACK=nestjs TC_PART=base bash "$alt/shared/tc-copy.sh" "$tgt" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "r6b_marker[$label]: tc-copy refuses ($out)"
  check 1 "$([[ $out == *"$want"* ]] && echo 1 || echo 0)" "r6b_marker[$label]: the refusal says [$want], so an unrelated failure cannot pass ($out)"
  check "" "$(ls -A "$tgt")" "r6b_marker[$label]: the target holds no file"
}
COMBOS="ts:github ts:azure py:github py:azure"
NEITHER=$CI_SNIPPET
# shellcheck disable=SC2016  # the dollar signs and backticks are part of the hostile directory names
HOSTILE=("sp ace" "q'uote" 'dollar$x$(touch PWN)' 'back`touch PWN`tick' 'dq"uote' $'ta\tb' "new${NL_}line" 'hash#tag' 'amp&semi;' 'ünï-日本' '*?[a]' '~' '{a,b}' 'bang!' '  lead and trail  ')
valued=$(grep -v '^#' "$REPO_ROOT/tests/golden/placeholders.env" | grep . | cut -d= -f1 | LC_ALL=C sort -u)
#@pc-preamble-end
check 1 "$([[ -x "$COPY_SCRIPT" ]] && echo 1 || echo 0)" "the copy script exists and is executable"
check 1 "$([[ "$(sed -n '/^## Step 0 /,/^## Per-stack/p' "$KIT_INDEX")" == *'bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* ]] && echo 1 || echo 0)" "kit Step 0 shows the call line the tests run"



# ── manifest_matches_tree ────────────────────────────────────────────────────
# Every file under the template trees is listed, with its mode; nothing listed is missing.
python3 - "$SHARED" "$MANIFEST" > "$T/manifest.diff" <<'PY'
import os, sys
shared, manifest = sys.argv[1:]
trees = sorted(d for d in os.listdir(shared) if d.startswith("template") and os.path.isdir(os.path.join(shared, d)))
actual = {}
for tree in trees:
    for dp, _, fs in os.walk(os.path.join(shared, tree)):
        for f in fs:
            full = os.path.join(dp, f)
            rel = os.path.relpath(full, shared)
            actual[rel] = "%o" % (os.stat(full).st_mode & 0o777)
listed = {}
if os.path.isfile(manifest):
    for line in open(manifest, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#"):
            cols = line.split()
            if len(cols) != 4:
                print("BADLINE", line)
                continue
            if cols[0] in listed:
                print("DUPLICATE", cols[0])
            listed[cols[0]] = cols[1]
else:
    print("NOMANIFEST", manifest)
if not actual:
    print("EMPTYTREE", shared)
for p in sorted(actual):
    if p not in listed:
        print("UNLISTED", p)
    elif listed[p] != actual[p]:
        print("MODE", p, "manifest", listed[p], "tree", actual[p])
for p in sorted(listed):
    if p not in actual:
        print("MISSING", p)
PY
check "" "$(cat "$T/manifest.diff")" "manifest_matches_tree"

#@pc-chunk
# ── template_sh_executable ───────────────────────────────────────────────────
bad=$(cd "$REPO_ROOT" && git ls-files -s -- 'skills/scaffold/shared/template*' 'skills/scaffold/nextjs/template*' 'skills/scaffold/vite-react/template*' 'skills/scaffold/fastapi/template*' 'skills/scaffold/nestjs/template*' | awk '$4 ~ /\.sh$/ && $1 != "100755" { print $4 }')
count=$(git -C "$REPO_ROOT" ls-files -- 'skills/scaffold/shared/template*' 'skills/scaffold/nextjs/template*' 'skills/scaffold/vite-react/template*' 'skills/scaffold/fastapi/template*' 'skills/scaffold/nestjs/template*' | grep -c '\.sh$' || true)
check "" "$bad" "template_sh_executable: git mode 100755 for every template .sh"
check 1 "$([[ "$count" -gt 0 ]] && echo 1 || echo 0)" "template_sh_executable: at least one template .sh is tracked"

#@pc-chunk
# ── copy_keeps_dotfiles (and exec bits, and no stray ci/ or template dir) ─────
for combo in $COMBOS; do
  v=${combo%%:*}; h=${combo##*:}
  tgt="$T/copy-$v-$h"; mkdir -p "$tgt"
  out=$(run_copy "$tgt" "$v" "$h"); ec=$?
  check 0 "$ec" "copy_keeps_dotfiles[$combo]: copy exits 0 ($out)"
  ci_file=.github/workflows/ci.yml; [[ $h == azure ]] && ci_file="azure-pipelines/templatecentral-gates.yml azure-pipelines.yml"
  want=".claude/ci-gates.sh .claude/comment-hygiene-patterns.txt .claude/hooks/session-context.sh .claude/hooks/skill-usage-log.sh .claude/hooks/protect-files.sh .claude/verify-harness.sh .claude/regen-harness.sh .gitleaks.toml .lefthook/commit-msg.sh scripts/check-docs.sh scripts/check-supply-chain.sh scripts/check-workflows.sh scripts/check-env-example.sh scripts/check-dockerfile.sh scripts/check-workarounds.sh scripts/scan-secrets.sh .claude/registry-hosts.txt .claude/release-age-exclude.txt scripts/check-licences.sh scripts/generate-sbom.sh scripts/check-change-size.sh scripts/check-red-on-base.sh scripts/check-shared-gates.sh scripts/check-affected-tests.sh scripts/run-verify.sh scripts/set-coverage-floor.sh scripts/check-bundle-size.sh scripts/smoke.sh scripts/check-comments.sh scripts/check-comments.mjs scripts/check-comments.py scripts/check-duplicate-tests.sh scripts/duplicate-tests-ts.mjs scripts/assertless_tests_py.py scripts/check-exclude-reasons.sh scripts/py-env.py .claude/allowed-licences.txt .claude/licence-exceptions.txt .claude/change-size-exclude.txt .claude/bundle-budget.txt lefthook.yml $ci_file"
  # Language helpers ship per stack: drop the other language's helpers from the expected set.
  case "$v" in
    ts) want=$(printf '%s\n' "$want" | tr ' ' '\n' | grep -vE '(check-comments\.py|assertless_tests_py\.py|py-env\.py)$' | tr '\n' ' ') ;;
    py) want=$(printf '%s\n' "$want" | tr ' ' '\n' | grep -vE '(check-comments\.mjs|duplicate-tests-ts\.mjs)$' | tr '\n' ' ') ;;
  esac
  missing=""
  for p in $want; do [[ -f "$tgt/$p" ]] || missing+=" $p"; done
  check "" "$missing" "copy_keeps_dotfiles[$combo]: dotfiles and CI file arrived"
  unexec=""
  while IFS= read -r p; do [[ -x "$tgt/$p" ]] || unexec+=" $p"; done < <(cd "$tgt" && find . -type f -name '*.sh' | sed 's|^\./||')
  check "" "$unexec" "template_sh_executable[$combo]: exec bits survive the copy"
  stray=""
  [[ -e "$tgt/ci" ]] && stray+=" ci"
  [[ -e "$tgt/template" || -e "$tgt/template-ts" || -e "$tgt/template-py" || -e "$tgt/template-ci" ]] && stray+=" template"
  check "" "$stray" "copy_keeps_dotfiles[$combo]: no stray directory in the target"
  other=ts; [[ $v == ts ]] && other=py
  hook=user-prompt-guard.py; [[ $v == ts ]] && hook=user-prompt-guard.cjs
  otherhook=user-prompt-guard.cjs; [[ $v == ts ]] && otherhook=user-prompt-guard.py
  check 1 "$([[ -f "$tgt/.claude/hooks/$hook" && ! -e "$tgt/.claude/hooks/$otherhook" ]] && echo 1 || echo 0)" "copy_keeps_dotfiles[$combo]: only the $v variant of user-prompt-guard arrived (not $other)"
done

#@pc-chunk
# ── copy_refuses_existing_path ───────────────────────────────────────────────
tgt="$T/refuse"; mkdir -p "$tgt/.claude" "$tgt/azure-pipelines"
printf 'mine\n' > "$tgt/.gitleaks.toml"
printf 'mine\n' > "$tgt/.claude/ci-gates.sh"
before=$(snap "$tgt")
out=$(run_copy "$tgt" ts github); ec=$?
check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "copy_refuses_existing_path: nonzero exit"
case "$out" in *".gitleaks.toml"*".claude/ci-gates.sh"* | *".claude/ci-gates.sh"*".gitleaks.toml"*) r=names ;; *) r="$out" ;; esac
check names "$r" "copy_refuses_existing_path: names every clashing path"
check "mine" "$(cat "$tgt/.gitleaks.toml")" "copy_refuses_existing_path: existing file untouched"
check "$before" "$(snap "$tgt")" "copy_refuses_existing_path: nothing written"
# a clash on the chosen host's CI path refuses; the other host's CI path does not
tgt="$T/refuse-ci"; mkdir -p "$tgt/azure-pipelines"; printf 'mine\n' > "$tgt/azure-pipelines/templatecentral-gates.yml"
run_step0 "$tgt" ts >/dev/null; check 0 $? "copy_refuses_existing_path: the CI file is not part of the Step 0 check"
if run_ci "$tgt" ts azure >/dev/null; then r=0; else r=1; fi
check 1 "$r" "copy_refuses_existing_path: Azure CI file clash refused by the CI step"
check "mine" "$(cat "$tgt/azure-pipelines/templatecentral-gates.yml")" "copy_refuses_existing_path: existing CI file untouched"
rm -rf "$T/refuse-ci-gh"; mkdir -p "$T/refuse-ci-gh/azure-pipelines"; printf 'mine\n' > "$T/refuse-ci-gh/azure-pipelines/templatecentral-gates.yml"
run_ci "$T/refuse-ci-gh" ts github >/dev/null; check 0 $? "copy_refuses_existing_path: Azure CI file does not block a GitHub CI copy"
# a clash on the starter pipeline alone refuses too, and leaves the gates template unwritten
tgt="$T/refuse-ci-pipe"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/azure-pipelines.yml"
run_step0 "$tgt" py >/dev/null
if run_ci "$tgt" py azure >/dev/null; then r=0; else r=1; fi
check 1 "$r" "copy_refuses_existing_path: Azure starter pipeline clash refused by the CI step"
check "mine" "$(cat "$tgt/azure-pipelines.yml")" "copy_refuses_existing_path: existing starter pipeline untouched"
check 1 "$([[ ! -e "$tgt/azure-pipelines" ]] && echo 1 || echo 0)" "copy_refuses_existing_path: no gates template written beside the clash"
# a clash on the other variant's hook does not block (only the chosen variant is seeded)
tgt="$T/refuse-variant"; mkdir -p "$tgt/.claude/hooks"; printf 'mine\n' > "$tgt/.claude/hooks/user-prompt-guard.py"
run_copy "$tgt" ts github >/dev/null; check 0 $? "copy_refuses_existing_path: other variant's file does not block"
# alt_skill <name> — a writable copy of the shared trees; echoes its skill dir.
# the refusal tests compare every path, so a directory created before the clash check shows up
tgt="$T/refuse-snap"; mkdir -p "$tgt"; : > "$tgt/.gitleaks.toml"; before=$(snap "$tgt")
sk=$(alt_skill mutclash); body=$(<"$sk/shared/tc-copy.sh")
# shellcheck disable=SC2016  # the patterns are literal script text, not expansions
mut=${body/'[ -z "$clash" ] || stop'/'mkdir -p "$TGT/.zz"; [ -z "$clash" ] || stop'}
check 1 "$([[ "$mut" != "$body" ]] && echo 1 || echo 0)" "snap_catches_a_directory_made_before_the_clash_check: the mutation applies"
printf '%s\n' "$mut" > "$sk/shared/tc-copy.sh"
saved=$SK; SK=$sk; bash -c "$(render "$STEP0" "$tgt" "template template-ts")" >/dev/null 2>&1; SK=$saved
check 1 "$([[ "$before" != "$(snap "$tgt")" ]] && echo 1 || echo 0)" "snap_catches_a_directory_made_before_the_clash_check: a file-only count would not"

#@pc-chunk
# ── the guard fails closed ───────────────────────────────────────────────────
# refuses <name> <skill-dir> <selector> <target> — Step 0 or CI snippet must exit nonzero and write nothing.
sk=$(alt_skill nomanifest); rm "$sk/shared/template.manifest"; mkdir -p "$T/g1"
refuses copy_refuses_missing_manifest "$sk" "template template-ts" "$T/g1"
sk=$(alt_skill emptymanifest); : > "$sk/shared/template.manifest"; mkdir -p "$T/g2"
refuses copy_refuses_empty_manifest "$sk" "template template-ts" "$T/g2"
mkdir -p "$T/g3"
refuses copy_refuses_unmatched_selector "$SK" "template template-bogus" "$T/g3"
mkdir -p "$T/g3b"
refuses ci_copy_refuses_unmatched_selector "$SK" "template-ci/nope" "$T/g3b"
sk=$(alt_skill unlisted); printf 'x\n' > "$sk/shared/template/.claude/unlisted.txt"; mkdir -p "$T/g4"
refuses copy_refuses_file_missing_from_manifest "$sk" "template template-ts" "$T/g4"
sk=$(alt_skill ghost); printf 'template/.claude/ghost.sh 755 - -\n' >> "$sk/shared/template.manifest"; mkdir -p "$T/g5"
refuses copy_refuses_manifest_line_without_file "$sk" "template template-ts" "$T/g5"
sk=$(alt_skill ci-nomanifest); rm "$sk/shared/template.manifest"; mkdir -p "$T/g6"
refuses ci_copy_refuses_missing_manifest "$sk" "template-ci/github-ts" "$T/g6"
# a symlinked top-level directory is refused, and nothing is written through it
mkdir -p "$T/g7" "$T/elsewhere"; ln -s "$T/elsewhere" "$T/g7/.claude"
refuses copy_refuses_symlinked_top_level_dir "$SK" "template template-ts" "$T/g7"
check . "$(snap "$T/elsewhere")" "copy_refuses_symlinked_top_level_dir: nothing written through the link"
mkdir -p "$T/g8" "$T/elsewhere2"; ln -s "$T/elsewhere2" "$T/g8/.github"
refuses ci_copy_refuses_symlinked_top_level_dir "$SK" "template-ci/github-ts" "$T/g8"
mkdir -p "$T/g9" "$T/elsewhere3"; ln -s "$T/elsewhere3" "$T/g9/.lefthook"
refuses copy_refuses_symlinked_lefthook_dir "$SK" "template template-ts" "$T/g9"
# a symlink anywhere in the dirname chain is refused
mkdir -p "$T/g11/.claude" "$T/elsewhere4"; ln -s "$T/elsewhere4" "$T/g11/.claude/hooks"
refuses copy_refuses_nested_symlink_dir "$SK" "template template-ts" "$T/g11"
check . "$(snap "$T/elsewhere4")" "copy_refuses_nested_symlink_dir: nothing written through the link"
mkdir -p "$T/g12/.github" "$T/elsewhere5"; ln -s "$T/elsewhere5" "$T/g12/.github/workflows"
refuses ci_copy_refuses_nested_symlink_dir "$SK" "template-ci/github-ts" "$T/g12"

# the fences behave the same under zsh (which does not split $SEL), and a refusal never kills the caller's shell
if command -v zsh >/dev/null 2>&1; then
  tgt="$T/z1"; mkdir -p "$tgt"
  out=$(zsh -c "$(render "$STEP0" "$tgt" "template template-ts")" 2>&1); ec=$?
  check 0 "$ec" "zsh_step0_success_exits_0 ($out)"
  check 1 "$([[ -x "$tgt/.claude/hooks/session-context.sh" && -f "$tgt/.gitleaks.toml" && -f "$tgt/lefthook.yml" ]] && echo 1 || echo 0)" "zsh_step0_success_copies"
  out=$(zsh -c "$(render "$STEP0" "$tgt" "template template-ts")" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "zsh_step0_refusal_exits_nonzero"
  tgt="$T/z2"; mkdir -p "$tgt"
  zsh -c "$(render "$STEP0" "$tgt" "template template-ts")" >/dev/null 2>&1
  out=$(zsh -c "$(render "$CI_SNIPPET" "$tgt" "template-ci/azure")" 2>&1); ec=$?
  check 0 "$ec" "zsh_ci_success_exits_0 ($out)"
  check 1 "$([[ -f "$tgt/azure-pipelines/templatecentral-gates.yml" && -f "$tgt/azure-pipelines.yml" ]] && echo 1 || echo 0)" "zsh_ci_success_copies"
  tgt="$T/z3"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/.gitleaks.toml"; before=$(snap "$tgt")
  out=$(zsh -c "$(render "$STEP0" "$tgt" "template template-ts")
echo CALLER_SURVIVED" 2>&1)
  check 1 "$([[ "$out" == *CALLER_SURVIVED* && "$out" == *Refusing* ]] && echo 1 || echo 0)" "zsh_refusal_leaves_caller_shell_alive"
  check "$before" "$(snap "$tgt")" "zsh_refusal_copies_nothing"
  out=$(bash -c "$(render "$STEP0" "$tgt" "template template-ts")
echo CALLER_SURVIVED" 2>&1)
  check 1 "$([[ "$out" == *CALLER_SURVIVED* ]] && echo 1 || echo 0)" "bash_refusal_leaves_caller_shell_alive"
elif [[ "${CI:-}" == true ]]; then
  FAIL=$((FAIL + 1)); echo "FAIL: zsh is not installed but CI=true; the zsh guard tests must run in CI"
else
  echo "SKIP: zsh tests (zsh not installed)"
fi

# a real top-level directory that already holds other files is fine
mkdir -p "$T/g10/.claude"; printf 'mine\n' > "$T/g10/.claude/own.txt"
out=$(run_step0 "$T/g10" ts); check 0 "$?" "copy_allows_existing_directory_with_other_files ($out)"
check mine "$(cat "$T/g10/.claude/own.txt")" "copy_allows_existing_directory_with_other_files: own file kept"
#@pc-chunk
# ── hostile paths, unsubstituted values, stop line, odd trees ─────────────────
mkdir -p "$T/h"
hostile_ok 'sp ace'
hostile_ok "q'uote"
# shellcheck disable=SC2016  # the dollar signs are part of the hostile directory names
hostile_ok 'dollar$x'
# shellcheck disable=SC2016
hostile_ok 'home$HOME'
hostile_ok 'dq"uote'
hostile_ok 'back\slash'
hostile_ok 'semi;colon'
hostile_ok "bt\`touch $T/PWNED\`x"
hostile_ok "sub\$(touch $T/PWNED2)x"
check 0 "$([[ -e "$T/PWNED" || -e "$T/PWNED2" ]] && echo 1 || echo 0)" "hostile_target: no command in a path was executed"
# a path with a newline is refused, not truncated
tgt="$T/h/new
line"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" ts); ec=$?
check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "hostile_target[newline]: refused"
check . "$(snap "$tgt")" "hostile_target[newline]: nothing copied"
# the same through the CI block
tgt="$T/h/ci'q\$x"; mkdir -p "$tgt"; out=$(run_ci "$tgt" ts github); check 0 "$?" "hostile_target[ci]: exits 0 ($out)"
check 1 "$([[ -f "$tgt/.github/workflows/ci.yml" ]] && echo 1 || echo 0)" "hostile_target[ci]: copied into the literal path"

# empty, unsubstituted and non-directory values are refused
refuses_raw guard_refuses_empty_target "$(render "$STEP0" "" "template template-ts")" "target"
refuses_raw guard_refuses_unsubstituted_target "$(printf '%s\n' "$STEP0" | python3 -c 'import sys; print(sys.stdin.read().replace("<skill-dir>", sys.argv[1]))' "$SK")" "not substituted"
# a skill dir that is unsubstituted or empty names no script: bash cannot open it, so nothing runs
guard_no_script guard_refuses_unsubstituted_skill_dir "<skill-dir>"
guard_no_script guard_refuses_empty_skill_dir ""
: > "$T/regular-file"
refuses_raw guard_refuses_regular_file_target "$(render "$STEP0" "$T/regular-file" "template template-ts")" "existing directory"
refuses_raw guard_refuses_missing_target "$(render "$STEP0" "$T/no/such/dir" "template template-ts")" "existing directory"
refuses_raw guard_refuses_clash_with_stop_line "$(mkdir -p "$T/c1" && : > "$T/c1/.gitleaks.toml" && render "$STEP0" "$T/c1" "template template-ts")" ".gitleaks.toml"

# an unwritable project root is caught by the pre-check, before any write
if [[ "$(id -u)" != 0 ]]; then
  tgt="$T/ro"; mkdir -p "$tgt"; chmod a-w "$tgt"
  refuses_raw readonly_root_refused_before_writing "$(render "$STEP0" "$tgt" "template template-ts")" "not writable"
  chmod u+w "$tgt"
fi

# a symlink or an empty directory inside a template tree is refused, because find -type f misses both
sk=$(alt_skill treelink); ln -s /etc/hosts "$sk/shared/template/zz-link"; mkdir -p "$T/o1"
refuses tree_with_symlink_is_refused "$sk" "template template-ts" "$T/o1"
sk=$(alt_skill treeempty); mkdir -p "$sk/shared/template/zz-empty"; mkdir -p "$T/o2"
refuses tree_with_empty_dir_is_refused "$sk" "template template-ts" "$T/o2"

# the one excused artefact: Claude Code leaves an empty .claude/.cc-writes where a session cd'd, at any depth of a tree
sk=$(alt_skill ccwrites); mkdir -p "$sk/shared/template/.claude/.cc-writes" "$sk/shared/template/scripts/.claude/.cc-writes" "$sk/shared/template-ts/.claude/.cc-writes" "$T/o5" "$T/o5-clean"
run_step0 "$T/o5-clean" ts >/dev/null 2>&1
saved=$SK; SK=$sk; out=$(run_step0 "$T/o5" ts); ec=$?; SK=$saved
check 0 "$ec" "empty_cc_writes_in_a_tree_is_ignored ($out)"
check "$(snap "$T/o5-clean")" "$(snap "$T/o5")" "empty_cc_writes_is_not_copied: the project equals a copy from a clean tree"

# everything near that artefact is still refused, each with its message
cc_refused() { # cc_refused <name> <message substring> — plants are already in $T/alt-<name>
  local tgt="$T/cc-$1" saved=$SK out ec
  mkdir -p "$tgt"
  SK=$T/alt-$1/scaffold; out=$(run_step0 "$tgt" ts); ec=$?; SK=$saved
  check 1 "$([[ $ec -ne 0 && "$out" == *"$2"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "$1: refused and the message names the cause ($out)"
  check "" "$(ls -A "$tgt")" "$1: nothing copied"
}
ODD="holds a symlink or an empty directory"
sk=$(alt_skill ccfile); mkdir -p "$sk/shared/template/.claude/.cc-writes"; printf 'x\n' > "$sk/shared/template/.claude/.cc-writes/zz"
cc_refused ccfile ".claude/.cc-writes/zz"
sk=$(alt_skill ccdir); mkdir -p "$sk/shared/template/.claude/.cc-writes/zz"; cc_refused ccdir "$ODD"
sk=$(alt_skill cclink); ln -s /etc "$sk/shared/template/.claude/.cc-writes"; cc_refused cclink "$ODD"
sk=$(alt_skill ccname); mkdir -p "$sk/shared/template/.cc-writes"; cc_refused ccname "$ODD"
sk=$(alt_skill ccother); mkdir -p "$sk/shared/template/.claude/zz-empty"; cc_refused ccother "$ODD"
sk=$(alt_skill ccasfile); mkdir -p "$sk/shared/template/scripts/.claude"; : > "$sk/shared/template/scripts/.claude/.cc-writes"
cc_refused ccasfile "scripts/.claude/.cc-writes"

# a read-only plugin cache must not leave read-only directories in the project
sk=$(alt_skill readonly); chmod -R a-w "$sk/shared/template" "$sk/shared/template-ts"; tgt="$T/o3"; mkdir -p "$tgt"
saved=$SK; SK=$sk; out=$(run_step0 "$tgt" ts); ec=$?; SK=$saved
check 0 "$ec" "copy_from_read_only_cache_exits_0 ($out)"
check 1 "$([[ -w "$tgt/.claude" && -w "$tgt/.claude/hooks" && -w "$tgt/.claude/hooks/session-context.sh" && -w "$tgt/lefthook.yml" ]] && echo 1 || echo 0)" "copy_from_read_only_cache_leaves_writable_paths"
chmod -R u+w "$sk/shared"

# the STACK, CI, PART and WHAT lines differ between runs; norm drops them so a text comparison sees the script alone
check 1 "$([[ "$(norm "$STEP0")" == "$(norm "$CI_SNIPPET")" ]] && echo 1 || echo 0)" "single_script: the PART=ci run is Step 0's call with the PART line set"

# the PART=ci CI=none path writes no CI file and changes nothing: the tree is the golden tree minus the CI file, ci-gates.sh included
tgt="$T/o4"; mkdir -p "$tgt"; run_step0 "$tgt" ts >/dev/null
check 1 "$([[ "$(<"$COPY_SCRIPT")" == *'TC_CI=none: no CI file written'* ]] && echo 1 || echo 0)" "ci_none: the no-op branch exists in the copy script"
bash -c "$(render_sc "$NEITHER" "$tgt" nextjs none)" >/dev/null 2>&1
want=$(python3 - "$MANIFEST" "$GOLDEN_VIEW/nextjs-github.sha256" "$REPO_ROOT/tests/golden/exceptions.txt" <<'PY'
import sys
manifest, golden, exc = sys.argv[1:]
gold = {l.split("  ", 1)[1].strip() for l in open(golden) if l.strip() and not l.startswith("#")}
# Paths exceptions.txt lists for every combo (the generated facts file) are templated files with no golden line.
for l in open(exc):
    f = l.split("#", 1)[0].split()
    # Only nextjs-github (the combo whose golden this check reads) and "*" lines count; lines for other combos are ignored by design.
    if len(f) >= 2 and f[0] in ("*", "nextjs-github"):
        gold.add(f[1])
out = set()
for l in open(manifest):
    if l.strip() and not l.startswith("#"):
        p = l.split()[0]
        for tree in ("template/", "template-ts/"):
            if p.startswith(tree):
                out.add(p[len(tree):])
print("\n".join(sorted(out & gold)))
PY
)
check "$want" "$(cd "$tgt" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)" "ci_none: tree equals the golden file set without a CI host, ci-gates.sh included"

#@pc-chunk
# ── write only the listed paths, derive trees from STACK and CI ───────────────
# stack_check <stack> <ci> <guard file> <other guard file> — the right hook variant and CI file arrive
for sc in nestjs:cjs nextjs:cjs vite-react:cjs fastapi:py; do
  st=${sc%%:*}; ext=${sc##*:}; other=py; [[ $ext == py ]] && other=cjs
  for ci in github azure; do
    tgt="$T/st-$st-$ci"; mkdir -p "$tgt"
    out=$(bash -c "$(render_sc "$STEP0" "$tgt" "$st" "")" 2>&1); e1=$?
    out2=$(bash -c "$(render_sc "$CI_SNIPPET" "$tgt" "$st" "$ci")" 2>&1); e2=$?
    check 00 "$e1$e2" "stack_derives_trees[$st/$ci]: both fences exit 0 ($out $out2)"
    check 1 "$([[ -f "$tgt/.claude/hooks/user-prompt-guard.$ext" && ! -e "$tgt/.claude/hooks/user-prompt-guard.$other" ]] && echo 1 || echo 0)" "stack_derives_trees[$st/$ci]: the right user-prompt-guard (.$ext, not .$other)"
    if [[ $ci == azure ]]; then
      check 1 "$([[ -f "$tgt/azure-pipelines/templatecentral-gates.yml" && -f "$tgt/azure-pipelines.yml" && ! -e "$tgt/.github" ]] && echo 1 || echo 0)" "stack_derives_trees[$st/$ci]: the Azure files only"
      want=0; [[ $ext == py ]] && want=1
      check "$want" "$(grep -c 'pyright' "$tgt/azure-pipelines.yml")" "stack_derives_trees[$st/$ci]: the Azure pipeline for this stack (pyright step only for fastapi)"
      check 1 "$(grep -c '^      - template: azure-pipelines/templatecentral-gates\.yml$' "$tgt/azure-pipelines.yml")" "stack_derives_trees[$st/$ci]: the Azure pipeline includes the gates template"
    else
      want=0; [[ $ext == py ]] && want=1
      check "$want" "$(grep -c 'pyright' "$tgt/.github/workflows/ci.yml")" "stack_derives_trees[$st/$ci]: the GitHub workflow for this stack (pyright job only for fastapi)"
      check 1 "$([[ ! -e "$tgt/azure-pipelines" && ! -e "$tgt/azure-pipelines.yml" ]] && echo 1 || echo 0)" "stack_derives_trees[$st/$ci]: no Azure file"
    fi
  done
done
refuses_raw unknown_stack_refused "$(mkdir -p "$T/u1" && render_sc "$STEP0" "$T/u1" "rails" "")" "unknown STACK"
check . "$(snap "$T/u1")" "unknown_stack_refused: nothing copied"
refuses_raw empty_stack_refused "$(mkdir -p "$T/u2" && render_sc "$STEP0" "$T/u2" "" "")" "unknown STACK"
refuses_raw unknown_ci_refused "$(mkdir -p "$T/u3" && render_sc "$CI_SNIPPET" "$T/u3" "nextjs" "gitlab")" "unknown CI"
refuses_raw empty_ci_in_ci_step_refused "$(mkdir -p "$T/u4" && render_sc "$CI_SNIPPET" "$T/u4" "nextjs" "")" "unknown CI"
check ". ." "$(snap "$T/u3") $(snap "$T/u4")" "unknown_ci_refused: nothing copied"

# the project root and existing directories keep their modes; the user's own files are not touched
for m in 0700 2775 0750; do
  tgt="$T/mode-$m"; mkdir -p "$tgt/.claude" "$tgt/.github"; chmod "$m" "$tgt" "$tgt/.claude"
  before=$(modeof "$tgt"); beforec=$(modeof "$tgt/.claude")
  out=$(run_step0 "$tgt" ts); run_ci "$tgt" ts github >/dev/null
  check "$before" "$(modeof "$tgt")" "root_mode_kept[$m]: the project root mode is unchanged ($out)"
  check "$beforec" "$(modeof "$tgt/.claude")" "root_mode_kept[$m]: an existing .claude keeps its mode"
done
tgt="$T/ownfile"; mkdir -p "$tgt/.claude"; printf 'mine\n' > "$tgt/.claude/own.txt"; chmod 0400 "$tgt/.claude/own.txt"
run_step0 "$tgt" ts >/dev/null
check 400 "$(modeof "$tgt/.claude/own.txt")" "user_file_mode_kept: a 0400 file in an existing .claude stays 0400"
# a regular file where a directory is needed refuses with nothing written
for name in .claude .lefthook; do
  tgt="$T/notdir$name"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/$name"
  before=$(snap "$tgt")
  refuses_raw "not_a_directory_refused[$name]" "$(render_sc "$STEP0" "$tgt" nextjs "")" "not a directory"
  check "$before" "$(snap "$tgt")" "not_a_directory_refused[$name]: only the user's file is there"
done
tgt="$T/notdirgh"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/.github"
refuses_raw "not_a_directory_refused[.github via CI]" "$(render_sc "$CI_SNIPPET" "$tgt" nextjs github)" "not a directory"
# a read-only template source still yields the manifest modes in the target
sk=$(alt_skill rosrc); chmod -R a-w "$sk/shared/template" "$sk/shared/template-ts"; tgt="$T/romodes"; mkdir -p "$tgt"
saved=$SK; SK=$sk; run_step0 "$tgt" ts >/dev/null; SK=$saved
bad=""
while read -r p m _; do
  case "$p" in template/*) f=${p#template/} ;; template-ts/*) f=${p#template-ts/} ;; *) continue ;; esac
  [[ "$(modeof "$tgt/$f")" == "$m" ]] || bad+=" $f"
done < <(grep -v '^#' "$MANIFEST")
check "" "$bad" "read_only_source_yields_manifest_modes"
check 1 "$([[ -w "$tgt/.claude/hooks" ]] && echo 1 || echo 0)" "read_only_source_leaves_directories_writable"
chmod -R u+w "$sk/shared"

# a failure after the pre-checks reports the state: cp and chmod are stubbed to fail on a chosen call
mkdir -p "$T/stubs"
# shellcheck disable=SC2016  # the stubs are scripts; their variables expand when they run
printf '#!/usr/bin/env bash\nn=$(cat "$STUB_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB_COUNT"\nif [ "$n" -eq "$STUB_FAIL_AT" ]; then echo "stub cp failure" >&2; exit 1; fi\nexec /bin/cp "$@"\n' > "$T/stubs/cp"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\nn=$(cat "$STUB_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB_COUNT"\nif [ "$n" -eq "$STUB_FAIL_AT" ]; then echo "stub chmod failure" >&2; exit 1; fi\nexec /bin/chmod "$@"\n' > "$T/stubs/chmod"
chmod +x "$T/stubs/cp" "$T/stubs/chmod"
for which in cp chmod; do
  tgt="$T/stub-$which"; mkdir -p "$tgt"; rm -f "$T/stub-count"
  out=$(PATH="$T/stubs:$PATH" STUB_COUNT="$T/stub-count" STUB_FAIL_AT=3 bash -c "$(render_sc "$STEP0" "$tgt" nextjs "")" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"partly written"* && "$out" == *"may also have written"* || "$out" == *"chmod failed"* ]] && echo 1 || echo 0)" "stub_${which}_failure_reports_state: nonzero and says so ($out)"
  check 1 "$([[ "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "stub_${which}_failure_reports_state: ends with the stop line"
  written=$(cd "$tgt" && find . -type f | sed 's|^\./||' | LC_ALL=C sort)
  listed_out=$(printf '%s\n' "$out" | sed -n '/^Files already written:/,/^STOP/p' | grep -v '^Files already\|^STOP' | grep . | LC_ALL=C sort)
  if [[ $which == cp ]]; then
    # the third cp is the failed one: two files are listed and two are on disk (cp wrote nothing for the third)
    check "$written" "$listed_out" "stub_cp_failure_reports_state: the reported files are exactly the files on disk"
  else
    # the third chmod fails after its file was copied: the file is listed, so listed equals on disk
    check "$written" "$listed_out" "stub_chmod_failure_reports_state: a file whose chmod failed is still listed"
  fi
done

# hostile skill-dir paths
# shellcheck disable=SC2016  # the dollar sign is part of the hostile directory name
for name in 'sp ace' "q'uote" 'dollar$x' 'dq"uote' 'back\slash'; do
  alt="$T/sk-$name"; mkdir -p "$alt"; cp -Rp "$SHARED" "$alt/shared"
  tgt="$T/hs-target"; rm -rf "$tgt"; mkdir -p "$tgt"
  saved=$SK; SK=$alt; out=$(run_step0 "$tgt" ts); ec=$?; SK=$saved
  check 0 "$ec" "hostile_skill_dir[$name]: exits 0 ($out)"
  check 1 "$([[ -f "$tgt/.gitleaks.toml" ]] && echo 1 || echo 0)" "hostile_skill_dir[$name]: copied"
done
alt="$T/sk-bt\`touch $T/PWNED3\`x"; mkdir -p "$alt"; cp -Rp "$SHARED" "$alt/shared"; tgt="$T/hs-target2"; mkdir -p "$tgt"
saved=$SK; SK=$alt; run_step0 "$tgt" ts >/dev/null; SK=$saved
check 0 "$([[ -e "$T/PWNED3" ]] && echo 1 || echo 0)" "hostile_skill_dir: no command in a skill-dir path was executed"

# a relative target that starts with a dash
mkdir -p "$T/rel/-proj"
out=$(cd "$T/rel" && bash -c "$(render_sc "$STEP0" "-proj" nextjs "")" 2>&1); ec=$?
check 0 "$ec" "dash_target: exits 0 ($out)"
check 1 "$([[ -f "$T/rel/-proj/.gitleaks.toml" && -x "$T/rel/-proj/.claude/hooks/session-context.sh" ]] && echo 1 || echo 0)" "dash_target: copied into -proj"

# PART=ci CI=none changes nothing: a modified, an identical or a missing gate script is left as it is
tgt="$T/sn1"; mkdir -p "$tgt"; run_step0 "$tgt" ts >/dev/null
printf '# local edit\n' >> "$tgt/.claude/ci-gates.sh"
before=$(snap "$tgt")
out=$(bash -c "$(render_sc "$NEITHER" "$tgt" nextjs none)" 2>&1); ec=$?
check 0 "$ec" "ci_none_keeps_a_modified_script: exits 0 ($out)"
check 1 "$(grep -c 'local edit' "$tgt/.claude/ci-gates.sh")" "ci_none_keeps_a_modified_script: the user's edit survives"
check "$before" "$(snap "$tgt")" "ci_none_keeps_a_modified_script: nothing written"
refuses_raw ci_none_refuses_unsubstituted_target "$(printf '%s\n' "$NEITHER" | python3 -c 'import sys; print(sys.stdin.read().replace("<skill-dir>", sys.argv[1]))' "$SK")" "not substituted"
refuses_raw ci_none_refuses_missing_dir "$(render_sc "$NEITHER" "$T/no/such" nextjs none)" "existing directory"
refuses_raw ci_none_refuses_a_file_as_target "$(render_sc "$NEITHER" "$T/sn1/.claude/ci-gates.sh" nextjs none)" "existing directory"
tgt="$T/sn2"; mkdir -p "$tgt"; run_step0 "$tgt" ts >/dev/null; before=$(snap "$tgt")
out=$(bash -c "$(render_sc "$NEITHER" "$tgt" nextjs none)" 2>&1); ec=$?
check 0 "$ec" "ci_none_keeps_an_identical_script ($out)"
check 1 "$([[ -f "$tgt/.claude/ci-gates.sh" && -e "$tgt/.claude/verify-harness.sh" && "$out" == *"ci-gates.sh stays"* ]] && echo 1 || echo 0)" "ci_none_keeps_an_identical_script: the script stays and the run says so ($out)"
check "$before" "$(snap "$tgt")" "ci_none_keeps_an_identical_script: nothing written"
tgt="$T/sn3"; mkdir -p "$tgt/.claude"; printf 'mine\n' > "$tgt/own.txt"; before=$(snap "$tgt")
out=$(bash -c "$(render_sc "$NEITHER" "$tgt" nextjs none)" 2>&1); ec=$?
check 0 "$ec" "ci_none_without_a_gate_script: exits 0 ($out)"
check 1 "$([[ ! -e "$tgt/.claude/ci-gates.sh" ]] && echo 1 || echo 0)" "ci_none_without_a_gate_script: no script is created"
check "$before" "$(snap "$tgt")" "ci_none_without_a_gate_script: nothing written"

# the refusal for a manifest/tree mismatch names the offending files
sk=$(alt_skill dsstore); printf 'x\n' > "$sk/shared/template/.DS_Store"; mkdir -p "$T/ds"
saved=$SK; SK=$sk; out=$(bash -c "$(render "$STEP0" "$T/ds" "template template-ts")" 2>&1); SK=$saved
check 1 "$([[ "$out" == *".DS_Store"* ]] && echo 1 || echo 0)" "mismatch_refusal_names_the_file ($out)"

#@pc-chunk
# ── PART=ci CI=none symlinks, pre-checks, PART, hostile-name matrix ──────────────
# PART=ci CI=none follows no symlink and touches nothing: a symlinked .claude, a symlinked or dangling gate, a directory gate
tgt="$T/sl1"; mkdir -p "$tgt" "$T/sl1-real/.claude"; cp "$SHARED/template/.claude/ci-gates.sh" "$T/sl1-real/.claude/ci-gates.sh"
ln -s "$T/sl1-real/.claude" "$tgt/.claude"
noop_untouched ci_none_symlinked_claude_dir "$tgt"
check 1 "$([[ -f "$T/sl1-real/.claude/ci-gates.sh" && -L "$tgt/.claude" ]] && echo 1 || echo 0)" "ci_none_symlinked_claude_dir: the link and its target are untouched"
tgt="$T/sl2"; mkdir -p "$tgt/.claude"; cp "$SHARED/template/.claude/ci-gates.sh" "$T/sl2-real.sh"; ln -s "$T/sl2-real.sh" "$tgt/.claude/ci-gates.sh"
noop_untouched ci_none_symlinked_gate "$tgt"
check 1 "$([[ -f "$T/sl2-real.sh" && -L "$tgt/.claude/ci-gates.sh" ]] && echo 1 || echo 0)" "ci_none_symlinked_gate: the link and its target are untouched"
tgt="$T/sl3"; mkdir -p "$tgt/.claude"; ln -s "$T/does-not-exist" "$tgt/.claude/ci-gates.sh"
noop_untouched ci_none_dangling_symlink_gate "$tgt"
check 1 "$([[ -L "$tgt/.claude/ci-gates.sh" && ! -e "$T/does-not-exist" ]] && echo 1 || echo 0)" "ci_none_dangling_symlink_gate: the link is still there and nothing was created behind it"
tgt="$T/sl4"; mkdir -p "$tgt/.claude/ci-gates.sh"
noop_untouched ci_none_directory_gate "$tgt"

# an unwritable existing directory is caught before anything is written
if [[ "$(id -u)" != 0 ]]; then
  tgt="$T/prew"; mkdir -p "$tgt/.lefthook"; chmod 0555 "$tgt/.lefthook"
  before=$(snap "$tgt")
  refuses_raw prewrite_check_refuses_unwritable_dir "$(render_sc "$STEP0" "$tgt" nextjs "")" "not writable"
  check "$before" "$(snap "$tgt")" "prewrite_check_refuses_unwritable_dir: zero files written"
  chmod u+w "$tgt/.lefthook"
  sk=$(alt_skill unreadable); chmod 000 "$sk/shared/template/.gitleaks.toml"; mkdir -p "$T/prer"
  saved=$SK; SK=$sk
  refuses_raw prewrite_check_refuses_unreadable_source "$(render_sc "$STEP0" "$T/prer" nextjs "")" "unreadable"
  SK=$saved
  check . "$(snap "$T/prer")" "prewrite_check_refuses_unreadable_source: zero files written"
  chmod 644 "$sk/shared/template/.gitleaks.toml"
fi

# PART and CI must agree with the fence they are in
for combo in "STEP0|github|base|CI must stay empty" "STEP0||ci|unknown CI" "CI|github|base|CI must stay empty" "CI||ci|unknown CI" "STEP0||weird|unknown PART" "CI|github|weird|unknown PART"; do
  IFS='|' read -r which ci part msg <<<"$combo"
  snip=$STEP0; [[ $which == CI ]] && snip=$CI_SNIPPET
  tgt="$T/part-$which-$part-$ci"; mkdir -p "$tgt"; before=$(snap "$tgt")
  refuses_raw "part_mismatch[$which ci=$ci part=$part]" "$(render_sc "$snip" "$tgt" nextjs "$ci" "$part")" "$msg"
  check "$before" "$(snap "$tgt")" "part_mismatch[$which ci=$ci part=$part]: nothing written"
done

# a relative path that starts with a dash is not read as an option
mkdir -p "$T/dsh/-sk"; cp -Rp "$SHARED" "$T/dsh/-sk/shared"; mkdir -p "$T/dsh/-tgt"
saved=$SK; SK="-sk"
out=$(cd "$T/dsh" && bash -c "$(render_sc "$STEP0" "-tgt" nextjs "")" 2>&1); ec=$?
SK=$saved
check 0 "$ec" "dash_skill_dir_and_target: exits 0 ($out)"
check 1 "$([[ -f "$T/dsh/-tgt/.gitleaks.toml" ]] && echo 1 || echo 0)" "dash_skill_dir_and_target: copied"

# hostile names for the skill dir and the target, both stacks, both fences
# shellcheck disable=SC2016  # the dollar signs and backticks are part of the hostile names
run="$T/run"; mkdir -p "$run"
for stack in nextjs fastapi; do
  rm -rf "$T/ref0" "$T/refci"; mkdir -p "$T/ref0" "$T/refci"
  bash -c "$(render_sc "$STEP0" "$T/ref0" "$stack" "")" >/dev/null 2>&1
  bash -c "$(render_sc "$STEP0" "$T/refci" "$stack" "")" >/dev/null 2>&1
  bash -c "$(render_sc "$CI_SNIPPET" "$T/refci" "$stack" github)" >/dev/null 2>&1
  n0=$(find "$T/ref0" -type f | wc -l | tr -d ' '); nci=$(( $(find "$T/refci" -type f | wc -l | tr -d ' ') - n0 ))
  for kind in TGT SK; do
    for name in "${HOSTILE[@]}"; do
      for fence in STEP0 CI; do
        rm -rf "$T/hm"; mkdir -p "$T/hm"
        if [[ $kind == TGT ]]; then
          tgt="$T/hm/$name"; mkdir -p "$tgt"; sk=$SK
        else
          sk="$T/hm/$name"; mkdir -p "$sk"; cp -Rp "$SHARED" "$sk/shared"; tgt="$T/hm-tgt"; rm -rf "$tgt"; mkdir -p "$tgt"
        fi
        saved=$SK; SK=$sk
        if [[ $fence == STEP0 ]]; then snip=$STEP0; ci=""; want=$n0; else snip=$CI_SNIPPET; ci=github; want=$nci; fi
        if [[ $fence == CI ]]; then
          (cd "$run" && bash -c "$(render_sc "$STEP0" "$tgt" "$stack" "")" >/dev/null 2>&1)
          want=$((n0 + nci))
        fi
        out=$(cd "$run" && bash -c "$(render_sc "$snip" "$tgt" "$stack" "$ci")" 2>&1); ec=$?
        SK=$saved
        got=$(find "$tgt" -type f | wc -l | tr -d ' ')
        label="hostile_${kind}[$stack/$fence/$(printf '%q' "$name")]"
        if [[ "$name" == *$'\n'* ]]; then
          check 1 "$([[ $ec -ne 0 && "$(snap "$tgt")" == . ]] && echo 1 || echo 0)" "$label: refused with nothing written"
        else
          check 1 "$([[ $ec -eq 0 && $got == "$want" ]] && echo 1 || echo 0)" "$label: copied $want files (exit $ec, got $got: $out)"
        fi
        check 0 "$([[ -e "$run/PWN" || -e "$T/PWN" || -e "$tgt/PWN" ]] && echo 1 || echo 0)" "$label: no command ran"
      done
    done
  done
done
# relative names that need the ./ prefix or a literal tilde
for name in '-dash' '~'; do
  for fence in STEP0 CI; do
    rm -rf "$run"; mkdir -p "$run/$name"
    snip=$STEP0; ci=""
    if [[ $fence == CI ]]; then
      snip=$CI_SNIPPET; ci=github
      (cd "$run" && bash -c "$(render_sc "$STEP0" "$name" nextjs "")" >/dev/null 2>&1)
    fi
    out=$(cd "$run" && bash -c "$(render_sc "$snip" "$name" nextjs "$ci")" 2>&1); ec=$?
    check 1 "$([[ $ec -eq 0 && -n "$(find "$run/$name" -type f | head -1)" ]] && echo 1 || echo 0)" "hostile_relative_target[$name/$fence]: copied ($out)"
  done
done

#@pc-chunk
# ── shipped STACK line is empty, and Step B3 must match Step 0 ────────────────
mkdir -p "$T/ship0" "$T/ship1"
refuses_raw shipped_step0_fence_refuses_until_stack_is_set "$(raw_render "$STEP0" "$T/ship0")" "unknown STACK"
check . "$(snap "$T/ship0")" "shipped_step0_fence_refuses_until_stack_is_set: nothing written"
run_step0 "$T/ship1" ts >/dev/null
before=$(snap "$T/ship1")
refuses_raw shipped_ci_fence_refuses_until_stack_is_set "$(raw_render "$CI_SNIPPET" "$T/ship1")" "unknown STACK"
check "$before" "$(snap "$T/ship1")" "shipped_ci_fence_refuses_until_stack_is_set: nothing written"
# a B3 STACK that differs from Step 0's is refused
mkdir -p "$T/mis1"; run_step0 "$T/mis1" ts >/dev/null
before=$(snap "$T/mis1")
refuses_raw ci_stack_differs_from_step0 "$(render_sc "$CI_SNIPPET" "$T/mis1" fastapi github)" "does not match"
check "$before" "$(snap "$T/mis1")" "ci_stack_differs_from_step0: nothing written"
# B3 without Step 0's lefthook.yml is refused too
mkdir -p "$T/mis2"
refuses_raw ci_without_step0_refused "$(render_sc "$CI_SNIPPET" "$T/mis2" nextjs github)" "does not match"
check . "$(snap "$T/mis2")" "ci_without_step0_refused: nothing written"

#@pc-chunk
# ── searchable directories, rm and mkdir failures, relative targets, manifest message ──
if [[ "$(id -u)" != 0 ]]; then
  # a directory that is writable but not searchable is refused before any write
  for pair in ".lefthook:0666" ".claude:0600"; do
    d=${pair%%:*}; m=${pair##*:}
    tgt="$T/nosearch$d"; mkdir -p "$tgt/$d"; chmod "$m" "$tgt/$d"
    before=$(snap "$tgt")
    refuses_raw "prewrite_check_refuses_unsearchable_dir[$d $m]" "$(render_sc "$STEP0" "$tgt" nextjs "")" "not writable"
    chmod 0755 "$tgt/$d"
    check "$before" "$(snap "$tgt")" "prewrite_check_refuses_unsearchable_dir[$d $m]: zero files written"
  done
  # PART=ci CI=none on a read-only .claude writes nothing, so it needs no write access and leaves the gate in place
  tgt="$T/rmfail"; mkdir -p "$tgt"; run_step0 "$tgt" ts >/dev/null; chmod 0555 "$tgt/.claude"
  out=$(bash -c "$(render_sc "$NEITHER" "$tgt" nextjs none)" 2>&1); ec=$?
  check 0 "$ec" "ci_none_read_only_claude: exits 0 ($out)"
  check 1 "$([[ -f "$tgt/.claude/ci-gates.sh" ]] && echo 1 || echo 0)" "ci_none_read_only_claude: the gate is still there"
  chmod 0755 "$tgt/.claude"
fi
# a failing mkdir after the pre-checks stops with the state report (mkdir stubbed to fail)
mkdir -p "$T/stubs"; printf '#!/usr/bin/env bash\necho "stub mkdir failure" >&2\nexit 1\n' > "$T/stubs/mkdir"; chmod +x "$T/stubs/mkdir"
for which in STEP0 CI; do
  tgt="$T/mkfail-$which"; mkdir -p "$tgt"
  snip=$STEP0; ci=""
  if [[ $which == CI ]]; then snip=$CI_SNIPPET; ci=github; bash -c "$(render_sc "$STEP0" "$tgt" nextjs "")" >/dev/null 2>&1; fi
  before=$(snap "$tgt")
  out=$(PATH="$T/stubs:$PATH" bash -c "$(render_sc "$snip" "$tgt" nextjs "$ci")" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"mkdir failed"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "mkdir_failure_stops[$which]: nonzero, names mkdir, ends with the stop line ($out)"
  check "$before" "$(snap "$tgt")" "mkdir_failure_stops[$which]: nothing was written"
done
# a relative target is prefixed with ./ (the refusal for a missing one shows it), and a copy into -proj lands in ./-proj
for which in STEP0 CI; do
  snip=$STEP0; ci=""; [[ $which == CI ]] && { snip=$CI_SNIPPET; ci=github; }
  out=$(cd "$T" && bash -c "$(render_sc "$snip" "-nodir" nextjs "$ci")" 2>&1)
  check 1 "$([[ "$out" == *"./-nodir is not an existing directory"* ]] && echo 1 || echo 0)" "relative_target_gets_dot_slash[$which] ($out)"
done
mkdir -p "$T/relp/-proj"
(cd "$T/relp" && bash -c "$(render_sc "$STEP0" "-proj" nextjs "")" >/dev/null 2>&1 && bash -c "$(render_sc "$CI_SNIPPET" "-proj" nextjs github)" >/dev/null 2>&1)
check 1 "$([[ -f "$T/relp/-proj/.gitleaks.toml" && -f "$T/relp/-proj/.github/workflows/ci.yml" ]] && echo 1 || echo 0)" "relative_target_dash_proj: both fences wrote into ./-proj"
# the manifest check has its own message
sk=$(alt_skill mfmissing); rm "$sk/shared/template.manifest"; mkdir -p "$T/mf1"
saved=$SK; SK=$sk
refuses_raw missing_manifest_message "$(render_sc "$STEP0" "$T/mf1" nextjs "")" "missing or empty"
SK=$saved
sk=$(alt_skill mfempty); : > "$sk/shared/template.manifest"; mkdir -p "$T/mf2"
saved=$SK; SK=$sk
refuses_raw empty_manifest_message "$(render_sc "$STEP0" "$T/mf2" nextjs "")" "missing or empty"
SK=$saved

#@pc-chunk
# ── nextjs stack trees ───────────────────────────────────────────────────────
# The stack's own verbatim files: <stack>/template (copied at Step 1) and <stack>/template-agents
# (AGENTS.md, copied at Step 6), listed in <stack>/template.manifest. The copy is kit Step 0's guard
# run with PART=stack and PART=agents, so the stack fences are that fence with the PART line set.
check 1 "$([[ "$STACK_SNIPPET" == *"TC_PART=stack"* && "$AGENTS_SNIPPET" == *"TC_PART=agents"* ]] && echo 1 || echo 0)" "stack copy fences derive from kit Step 0 (PART=stack, PART=agents)"
# the nextjs docs run kit Step 0 for each part, with the stack named
nxdoc=$(cat "$NX/source-files.md")
# shellcheck disable=SC2016  # the backticks are literal text in the docs, not command substitution
check 1 "$([[ "$nxdoc" == *'TC_STACK=nextjs TC_PART=stack bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$nxdoc" == *'TC_STACK=nextjs TC_PART=base bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$nxdoc" == *'TC_STACK=nextjs TC_PART=agents bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* ]] && echo 1 || echo 0)" "nextjs_docs_run_kit_step0_for_stack_base_and_agents"
# the nextjs docs carry no copy of the guard: the kit index holds the only one
check 0 "$(grep -cE "<<-? *['\"\\\\]?TC_GUARD" "$NX/source-files.md" || true)" "nextjs_docs_hold_no_second_guard"
check 1 "$([[ "$N_STACK" -gt 50 && "$N_AGENTS" -eq 1 ]] && echo 1 || echo 0)" "stack trees are not empty (template $N_STACK files, template-agents $N_AGENTS)"

# alt_nx <name> — a writable skill dir with an empty shared/ and a copy of the nextjs trees; echoes it.
# refuses_nx <name> <skill dir> <snippet text> <target> [stack] — the stack fence must exit nonzero, write nothing, and end with the stop line.

#@pc-chunk
# ── nextjs_manifest_matches_tree ─────────────────────────────────────────────
# Every file under the stack's trees is listed with its mode, its placeholders and its seams.
check "" "$(stack_manifest_diff "$NX")" "nextjs_manifest_matches_tree"
sk=$(alt_nx mf-unlisted); printf 'x\n' > "$sk/nextjs/template/zz-unlisted.txt"
check 1 "$([[ "$(stack_manifest_diff "$sk/nextjs")" == *"UNLISTED template/zz-unlisted.txt"* ]] && echo 1 || echo 0)" "nextjs_manifest_matches_tree: an unlisted file is reported"
sk=$(alt_nx mf-ghost); printf 'template/ghost.txt 644 - -\n' >> "$sk/nextjs/template.manifest"
check 1 "$([[ "$(stack_manifest_diff "$sk/nextjs")" == *"MISSING template/ghost.txt"* ]] && echo 1 || echo 0)" "nextjs_manifest_matches_tree: a listed file without a file is reported"
sk=$(alt_nx mf-empty); rm -rf "$sk/nextjs/template" "$sk/nextjs/template-agents"
check 1 "$([[ "$(stack_manifest_diff "$sk/nextjs")" == *"EMPTYTREE"* ]] && echo 1 || echo 0)" "nextjs_manifest_matches_tree: an empty tree is reported"
sk=$(alt_nx mf-ph); python3 -c 'import sys; p=sys.argv[1]; t=open(p).read(); open(p,"w").write(t.replace("__TC_PROJECT_NAME__","__TC_OTHER_NAME__"))' "$sk/nextjs/template/package.json"
check 1 "$([[ "$(stack_manifest_diff "$sk/nextjs")" == *"PLACEHOLDERS template/package.json"* ]] && echo 1 || echo 0)" "nextjs_manifest_matches_tree: an undeclared placeholder is reported"

#@pc-chunk
# ── placeholders_only_in_small_files ─────────────────────────────────────────
# A file that carries __TC_ tokens is read and edited by the model, so it stays small, and a stack has at most 5.
# every shared tree plus the stack's own trees count together: a stack's project receives all of them
check "" "$(big_placeholders "$NX/template" "$NX/template-agents" "$SHARED"/template*)" "placeholders_only_in_small_files: nextjs with every shared tree"
check "" "$(big_placeholders "$SHARED"/template*)" "placeholders_only_in_small_files: shared"
rm -rf "$T/span-shared"; mkdir -p "$T/span-shared"; cp -Rp "$SHARED" "$T/span-shared/shared"; cp -Rp "$NX" "$T/span-shared/nextjs"
for f in template/.gitleaks.toml template/.claude/ci-gates.sh template-ts/lefthook.yml; do printf '__TC_X__\n' >> "$T/span-shared/shared/$f"; done
check 1 "$([[ "$(big_placeholders "$T/span-shared/nextjs/template" "$T/span-shared/nextjs/template-agents" "$T/span-shared"/shared/template*)" == *"TOOMANY 6"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: 4 shared plus 2 stack files is over the limit per stack"
python3 -c 'import sys; open(sys.argv[1],"a").write("__TC_X__\n"+"x"*5000+"\n")' "$T/span-shared/shared/template-late/FUTURE.md"
check 1 "$([[ "$(big_placeholders "$T/span-shared"/shared/template-late)" == "BIG FUTURE.md"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: a placeholder in a large template-late file is reported"
sk=$(alt_nx big-ph); python3 -c 'import sys; open(sys.argv[1],"a").write("// __TC_PROJECT_NAME__\n"+"x"*5000+"\n")' "$sk/nextjs/template/vitest.config.ts"
check 1 "$([[ "$(big_placeholders "$sk/nextjs/template")" == "BIG vitest.config.ts"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: a placeholder in a file over 4 KB is reported"
sk=$(alt_nx many-ph); for f in .npmrc .prettierrc .gitignore .dockerignore .env.example tsconfig.json; do printf '__TC_X__\n' >> "$sk/nextjs/template/$f"; done
check 1 "$([[ "$(big_placeholders "$sk/nextjs/template")" == *"TOOMANY"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: more than 5 placeholder files is reported"
sk=$(alt_nx span-ph); for f in .npmrc .prettierrc; do printf '__TC_X__\n' >> "$sk/nextjs/template/$f"; done; printf '__TC_Y__\n' > "$sk/nextjs/template-agents/zz-a.md"; printf '__TC_Z__\n' > "$sk/nextjs/template-agents/zz-b.md"
check 1 "$([[ "$(big_placeholders "$sk/nextjs/template" "$sk/nextjs/template-agents")" == *"TOOMANY 6"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: 4 in template/ plus 2 in template-agents/ is over the limit per stack"

#@pc-chunk
# ── no_leftover_placeholders ─────────────────────────────────────────────────
# After the copy and the substitution, grep -rn '__TC_' over the project is empty. The values come from tests/golden/placeholders.env.
tgt="$T/nlp"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" ts); out2=$(run_ci "$tgt" ts github); out3=$(run_stack "$tgt"); out4=$(run_agents "$tgt"); out4+=$(run_part "$tgt" nextjs late)
check 1 "$([[ $(count_files "$tgt") -gt $((N_STACK + N_AGENTS)) ]] && echo 1 || echo 0)" "no_leftover_placeholders: the kit, CI and stack trees all copied ($out $out2 $out3 $out4)"
before=$(grep -rln '__TC_' "$tgt" | sed "s|^$tgt/||" | LC_ALL=C sort | tr '\n' ' ')
check "AGENTS.md docs/CONSTITUTION.md package.json " "$before" "no_leftover_placeholders: the placeholders are present before the substitution"
substitute_placeholders "$tgt" "$REPO_ROOT/tests/golden/placeholders.env"
check "" "$(grep -rn '__TC_' "$tgt" || true)" "no_leftover_placeholders: nothing is left after the substitution"
check 1 "$([[ "$(grep -c '"name": "PROJECT_NAME_PLACEHOLDER"' "$tgt/package.json")" == 1 && "$(grep -c '^# AGENTS.md — \[Project Name\]$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "no_leftover_placeholders: the values landed where the golden holds them"
# every placeholder a manifest declares has a value in placeholders.env, so the substitution cannot skip one
declared=$(grep -v '^#' "$NX/template.manifest" | awk '$3 != "-" { print $3 }' | tr ',' '\n' | sed 's/^__TC_//; s/__$//' | LC_ALL=C sort -u)
check "" "$(comm -23 <(printf '%s\n' "$declared") <(printf '%s\n' "$valued"))" "no_leftover_placeholders: every declared placeholder has a value in placeholders.env"

#@pc-chunk
# ── copy_keeps_dotfiles, extended to the stack ───────────────────────────────
tgt="$T/nx-copy"; mkdir -p "$tgt"
out=$(run_stack "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[nextjs]: stack copy exits 0 ($out)"
missing=""
for p in .dockerignore .env.example .gitignore .npmrc .prettierignore .prettierrc docker-entrypoint.sh package.json src/app/layout.tsx 'src/app/(public)/page.tsx' public/image_assets/logo.svg test/api/health.test.ts; do
  [[ -f "$tgt/$p" ]] || missing+=" $p"
done
check "" "$missing" "copy_keeps_dotfiles[nextjs]: dotfiles and nested files arrived"
check 1 "$([[ -x "$tgt/docker-entrypoint.sh" && "$(modeof "$tgt/docker-entrypoint.sh")" == 755 ]] && echo 1 || echo 0)" "template_sh_executable[nextjs]: docker-entrypoint.sh keeps its exec bit"
stray=""
for p in template template-agents template.manifest nextjs ci; do [[ -e "$tgt/$p" ]] && stray+=" $p"; done
check "" "$stray" "copy_keeps_dotfiles[nextjs]: no stray directory or manifest in the target"
check "$N_STACK" "$(count_files "$tgt")" "copy_keeps_dotfiles[nextjs]: exactly the template tree was written"
check 1 "$([[ ! -e "$tgt/AGENTS.md" ]] && echo 1 || echo 0)" "copy_keeps_dotfiles[nextjs]: AGENTS.md waits for the second copy"
out=$(run_agents "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[nextjs]: agents copy exits 0 ($out)"
check "$((N_STACK + 1))" "$(count_files "$tgt")" "copy_keeps_dotfiles[nextjs]: the agents copy wrote one file"
check 1 "$([[ -f "$tgt/AGENTS.md" ]] && cmp -s "$tgt/AGENTS.md" "$NX/template-agents/AGENTS.md" && echo 1 || echo 0)" "copy_keeps_dotfiles[nextjs]: AGENTS.md is the template byte for byte"
# the stack copy composes with the kit copy: no path is written twice
tgt="$T/nx-both"; mkdir -p "$tgt"
out=$(run_stack "$tgt"); ec=$?; out2=$(run_step0 "$tgt" ts); ec2=$?; out3=$(run_ci "$tgt" ts github); ec3=$?
check 000 "$ec$ec2$ec3" "copy_keeps_dotfiles[nextjs]: stack copy, Step 0 and the CI copy all exit 0 ($out $out2 $out3)"
tgt="$T/nx-both2"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" ts); ec=$?; out2=$(run_stack "$tgt"); ec2=$?
check 00 "$ec$ec2" "copy_keeps_dotfiles[nextjs]: Step 0 then the stack copy exit 0 ($out $out2)"

#@pc-chunk
# the cp and chmod stubs the earlier piece builds, rebuilt here so this piece stands alone
mkdir -p "$T/stubs"
# shellcheck disable=SC2016  # the stubs are scripts; their variables expand when they run
printf '#!/usr/bin/env bash\nn=$(cat "$STUB_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB_COUNT"\nif [ "$n" -eq "$STUB_FAIL_AT" ]; then echo "stub cp failure" >&2; exit 1; fi\nexec /bin/cp "$@"\n' > "$T/stubs/cp"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\nn=$(cat "$STUB_COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$STUB_COUNT"\nif [ "$n" -eq "$STUB_FAIL_AT" ]; then echo "stub chmod failure" >&2; exit 1; fi\nexec /bin/chmod "$@"\n' > "$T/stubs/chmod"
chmod +x "$T/stubs/cp" "$T/stubs/chmod"
printf '#!/usr/bin/env bash\necho "stub mkdir failure" >&2\nexit 1\n' > "$T/stubs/mkdir"; chmod +x "$T/stubs/mkdir"
# ── the stack copy refuses and writes nothing ────────────────────────────────
tgt="$T/nx-refuse"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/package.json"; mkdir -p "$tgt/src/app"; printf 'mine\n' > "$tgt/src/app/layout.tsx"
before=$(snap "$tgt")
out=$(run_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"package.json"* && "$out" == *"src/app/layout.tsx"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "stack_copy_refuses_existing_file: nonzero, names every clashing path, ends with the stop line ($out)"
check mine "$(cat "$tgt/package.json")" "stack_copy_refuses_existing_file: existing file untouched"
check "$before" "$(snap "$tgt")" "stack_copy_refuses_existing_file: nothing written"
# a <name>.tmpl source is checked under its project name: a file or a symlink there is a clash, and is never overwritten
tgt="$T/nx-tmpl-clash"; mkdir -p "$tgt/.claude/skills/next-verify"; printf 'mine\n' > "$tgt/.claude/skills/next-verify/SKILL.md"
before=$(snap "$tgt")
out=$(run_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".claude/skills/next-verify/SKILL.md (exists)"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "stack_copy_refuses_existing_tmpl_target: nonzero and names SKILL.md (exists) ($out)"
check mine "$(cat "$tgt/.claude/skills/next-verify/SKILL.md")" "stack_copy_refuses_existing_tmpl_target: the user's SKILL.md is untouched"
check "$before" "$(snap "$tgt")" "stack_copy_refuses_existing_tmpl_target: nothing written"
tgt="$T/nx-tmpl-link"; mkdir -p "$tgt/.claude/skills/next-verify"; printf 'mine\n' > "$T/nx-tmpl-link-real.md"
ln -s "$T/nx-tmpl-link-real.md" "$tgt/.claude/skills/next-verify/SKILL.md"
before=$(snap "$tgt")
out=$(run_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".claude/skills/next-verify/SKILL.md (exists)"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "stack_copy_refuses_symlinked_tmpl_target: nonzero and names SKILL.md (exists) ($out)"
check "mine|L" "$(cat "$T/nx-tmpl-link-real.md")|$([[ -L "$tgt/.claude/skills/next-verify/SKILL.md" ]] && echo L)" "stack_copy_refuses_symlinked_tmpl_target: the link and its target are untouched"
check "$before" "$(snap "$tgt")" "stack_copy_refuses_symlinked_tmpl_target: nothing written"
tgt="$T/nx-refuse-agents"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/AGENTS.md"
out=$(run_agents "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"AGENTS.md"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "agents_copy_refuses_existing_file: nonzero and names AGENTS.md ($out)"
check mine "$(cat "$tgt/AGENTS.md")" "agents_copy_refuses_existing_file: existing AGENTS.md untouched"
# a user's own files in other places do not block the copy
tgt="$T/nx-own"; mkdir -p "$tgt/src/app" "$tgt/docs"; printf 'mine\n' > "$tgt/README.md"; printf 'mine\n' > "$tgt/src/app/own.tsx"
out=$(run_stack "$tgt"); check 0 "$?" "stack_copy_allows_existing_directory_with_other_files ($out)"
check mine "$(cat "$tgt/src/app/own.tsx")" "stack_copy_allows_existing_directory_with_other_files: own file kept"
# symlinked parents, at the top and nested
mkdir -p "$T/nx-l1" "$T/nx-l1-real"; ln -s "$T/nx-l1-real" "$T/nx-l1/src"
refuses_nx stack_copy_refuses_symlink_parent "$SK" "$STACK_SNIPPET" "$T/nx-l1"
check . "$(snap "$T/nx-l1-real")" "stack_copy_refuses_symlink_parent: nothing written through the link"
mkdir -p "$T/nx-l2/src" "$T/nx-l2-real"; ln -s "$T/nx-l2-real" "$T/nx-l2/src/app"
refuses_nx stack_copy_refuses_nested_symlink_parent "$SK" "$STACK_SNIPPET" "$T/nx-l2"
check . "$(snap "$T/nx-l2-real")" "stack_copy_refuses_nested_symlink_parent: nothing written through the link"
mkdir -p "$T/nx-l3" "$T/nx-l3-real"; ln -s "$T/nx-l3-real" "$T/nx-l3/public"
refuses_nx stack_copy_refuses_symlinked_public "$SK" "$STACK_SNIPPET" "$T/nx-l3"
mkdir -p "$T/nx-l4"; printf 'mine\n' > "$T/nx-l4/src"; before=$(snap "$T/nx-l4")
refuses_raw stack_copy_refuses_file_where_a_directory_is_needed "$(render_sc "$STACK_SNIPPET" "$T/nx-l4" nextjs "")" "not a directory"
check "$before" "$(snap "$T/nx-l4")" "stack_copy_refuses_file_where_a_directory_is_needed: only the user's file is there"
# unwritable and unsearchable directories, caught before the first write
if [[ "$(id -u)" != 0 ]]; then
  tgt="$T/nx-ro"; mkdir -p "$tgt/src/lib"; chmod 0555 "$tgt/src/lib"
  before=$(snap "$tgt")
  refuses_raw stack_copy_refuses_unwritable_dir "$(render_sc "$STACK_SNIPPET" "$tgt" nextjs "")" "not writable"
  check "$before" "$(snap "$tgt")" "stack_copy_refuses_unwritable_dir: zero files written"
  chmod u+w "$tgt/src/lib"
  tgt="$T/nx-ro-root"; mkdir -p "$tgt"; chmod a-w "$tgt"
  refuses_raw stack_copy_refuses_unwritable_root "$(render_sc "$STACK_SNIPPET" "$tgt" nextjs "")" "not writable"
  chmod u+w "$tgt"
  tgt="$T/nx-nosearch"; mkdir -p "$tgt/test"; chmod 0600 "$tgt/test"
  before=$(snap "$tgt")
  refuses_raw stack_copy_refuses_unsearchable_dir "$(render_sc "$STACK_SNIPPET" "$tgt" nextjs "")" "not writable"
  chmod 0755 "$tgt/test"
  check "$before" "$(snap "$tgt")" "stack_copy_refuses_unsearchable_dir: zero files written"
  sk=$(alt_nx unreadable); chmod 000 "$sk/nextjs/template/tsconfig.json"; mkdir -p "$T/nx-unr"
  saved=$SK; SK=$sk
  refuses_raw stack_copy_refuses_unreadable_source "$(render_sc "$STACK_SNIPPET" "$T/nx-unr" nextjs "")" "unreadable"
  SK=$saved
  check . "$(snap "$T/nx-unr")" "stack_copy_refuses_unreadable_source: zero files written"
  chmod 644 "$sk/nextjs/template/tsconfig.json"
fi
# manifest and tree problems
sk=$(alt_nx empty-manifest); : > "$sk/nextjs/template.manifest"; mkdir -p "$T/nx-m1"
refuses_nx stack_copy_refuses_empty_manifest "$sk" "$STACK_SNIPPET" "$T/nx-m1"
saved=$SK; SK=$sk; refuses_raw stack_copy_empty_manifest_message "$(render_sc "$STACK_SNIPPET" "$T/nx-m1" nextjs "")" "missing or empty"; SK=$saved
sk=$(alt_nx no-manifest); rm "$sk/nextjs/template.manifest"; mkdir -p "$T/nx-m2"
refuses_nx stack_copy_refuses_missing_manifest "$sk" "$STACK_SNIPPET" "$T/nx-m2"
sk=$(alt_nx unlisted); printf 'x\n' > "$sk/nextjs/template/zz-unlisted.txt"; mkdir -p "$T/nx-m3"
refuses_nx stack_copy_refuses_file_missing_from_manifest "$sk" "$STACK_SNIPPET" "$T/nx-m3"
sk=$(alt_nx ghost); printf 'template/zz-ghost.txt 644 - -\n' >> "$sk/nextjs/template.manifest"; mkdir -p "$T/nx-m4"
refuses_nx stack_copy_refuses_manifest_line_without_file "$sk" "$STACK_SNIPPET" "$T/nx-m4"
sk=$(alt_nx treelink); ln -s /etc/hosts "$sk/nextjs/template/zz-link"; mkdir -p "$T/nx-m5"
refuses_nx stack_copy_refuses_tree_with_symlink "$sk" "$STACK_SNIPPET" "$T/nx-m5"
sk=$(alt_nx treeempty); mkdir -p "$sk/nextjs/template/zz-empty"; mkdir -p "$T/nx-m6"
refuses_nx stack_copy_refuses_tree_with_empty_dir "$sk" "$STACK_SNIPPET" "$T/nx-m6"
sk=$(alt_nx notree); rm -rf "$sk/nextjs/template"; mkdir -p "$T/nx-m7"
refuses_nx stack_copy_refuses_missing_tree "$sk" "$STACK_SNIPPET" "$T/nx-m7"
sk=$(alt_nx noagents); rm -rf "$sk/nextjs/template-agents"; mkdir -p "$T/nx-m8"
refuses_nx agents_copy_refuses_missing_tree "$sk" "$AGENTS_SNIPPET" "$T/nx-m8"
sk=$(alt_nx dsstore); printf 'x\n' > "$sk/nextjs/template/.DS_Store"; mkdir -p "$T/nx-m9"
saved=$SK; SK=$sk; out=$(bash -c "$(render_sc "$STACK_SNIPPET" "$T/nx-m9" nextjs "")" 2>&1); SK=$saved
check 1 "$([[ "$out" == *".DS_Store"* ]] && echo 1 || echo 0)" "stack_copy_mismatch_refusal_names_the_file ($out)"
# the manifest rows of the other tree do not leak into this copy: the agents copy writes AGENTS.md only
tgt="$T/nx-only-agents"; mkdir -p "$tgt"; run_agents "$tgt" >/dev/null
check "AGENTS.md" "$(cd "$tgt" && find . -type f | sed 's|^\./||')" "agents_copy_writes_only_AGENTS_md"
# the guard values: STACK, CI, PART
mkdir -p "$T/nx-v1" "$T/nx-v2" "$T/nx-v3" "$T/nx-v4" "$T/nx-v5" "$T/nx-v6"
refuses_raw stack_unknown_stack_refused "$(render_sc "$STACK_SNIPPET" "$T/nx-v1" rails "")" "unknown STACK"
refuses_raw stack_empty_stack_refused "$(render_sc "$STACK_SNIPPET" "$T/nx-v2" "" "")" "unknown STACK"
refuses_raw stack_ci_must_stay_empty "$(render_sc "$STACK_SNIPPET" "$T/nx-v3" nextjs github)" "CI must stay empty"
refuses_raw agents_ci_must_stay_empty "$(render_sc "$AGENTS_SNIPPET" "$T/nx-v4" nextjs azure)" "CI must stay empty"
refuses_raw stack_unknown_part_refused "$(render_sc "$STACK_SNIPPET" "$T/nx-v5" nextjs "" weird)" "unknown PART"
sk=$(alt_nx notshared); mkdir -p "$sk/other"; cp -p "$SHARED/tc-copy.sh" "$sk/other/tc-copy.sh"
saved=$SK; SK=$sk
refuses_raw stack_skill_dir_must_end_in_shared "$(render_sc "$STACK_SNIPPET" "$T/nx-v6" nextjs "" | python3 -c 'import sys; print(sys.stdin.read().replace(sys.argv[1] + "/shared", sys.argv[1] + "/other"))' "$sk")" "directory named shared"
SK=$saved
check ". . . . . ." "$(snap "$T/nx-v1") $(snap "$T/nx-v2") $(snap "$T/nx-v3") $(snap "$T/nx-v4") $(snap "$T/nx-v5") $(snap "$T/nx-v6")" "stack_guard_value_refusals: nothing copied"
refuses_raw stack_empty_target_refused "$(render_sc "$STACK_SNIPPET" "" nextjs "")" "target"
refuses_raw stack_unsubstituted_target_refused "$(printf '%s\n' "$STACK_SNIPPET" | python3 -c 'import sys; print(sys.stdin.read().replace("<skill-dir>", sys.argv[1]))' "$SK")" "not substituted"
out=$(printf '%s\n' "$STACK_SNIPPET" | python3 -c 'import sys; print(sys.stdin.read().replace("<target>", sys.argv[1]))' "$T/h" | bash 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"No such file"* ]] && echo 1 || echo 0)" "stack_unsubstituted_skill_dir_refused: bash cannot open the script ($out)"
refuses_raw stack_missing_target_refused "$(render_sc "$STACK_SNIPPET" "$T/no/such/dir" nextjs "")" "existing directory"
# hostile names for the target and the skill dir, through both stack fences
run="$T/runnx"; mkdir -p "$run"
for fence in stack agents; do
  snip=$STACK_SNIPPET; want=$N_STACK; [[ $fence == agents ]] && { snip=$AGENTS_SNIPPET; want=$N_AGENTS; }
  for kind in TGT SK; do
    for name in "${HOSTILE[@]}"; do
      rm -rf "$T/hmx"; mkdir -p "$T/hmx"
      if [[ $kind == TGT ]]; then
        tgt="$T/hmx/$name"; mkdir -p "$tgt"; sk=$SK
      else
        sk="$T/hmx/$name"; mkdir -p "$sk/shared"; cp -p "$SHARED/tc-copy.sh" "$sk/shared/"; cp -Rp "$NX" "$sk/nextjs"; tgt="$T/hmx-tgt"; rm -rf "$tgt"; mkdir -p "$tgt"
      fi
      saved=$SK; SK=$sk
      out=$(cd "$run" && bash -c "$(render_sc "$snip" "$tgt" nextjs "")" 2>&1); ec=$?
      SK=$saved
      got=$(count_files "$tgt")
      label="hostile_${kind}[nextjs/$fence/$(printf '%q' "$name")]"
      if [[ "$name" == *$'\n'* ]]; then
        check 1 "$([[ $ec -ne 0 && "$(snap "$tgt")" == . ]] && echo 1 || echo 0)" "$label: refused with nothing written"
      else
        check 1 "$([[ $ec -eq 0 && $got == "$want" ]] && echo 1 || echo 0)" "$label: copied $want files (exit $ec, got $got: $out)"
      fi
      check 0 "$([[ -e "$run/PWN" || -e "$T/PWN" || -e "$tgt/PWN" ]] && echo 1 || echo 0)" "$label: no command ran"
    done
  done
done
# relative targets: a dash and a literal tilde
for name in '-dash' '~'; do
  rm -rf "$run"; mkdir -p "$run/$name"
  out=$(cd "$run" && bash -c "$(render_sc "$STACK_SNIPPET" "$name" nextjs "")" 2>&1); ec=$?
  check 1 "$([[ $ec -eq 0 && -f "$run/$name/package.json" ]] && echo 1 || echo 0)" "hostile_relative_target[nextjs/$name]: copied ($out)"
done
# an unsubstituted guard and a read-only plugin cache
sk=$(alt_nx rocache); chmod -R a-w "$sk/nextjs"; tgt="$T/nx-rocache"; mkdir -p "$tgt"
saved=$SK; SK=$sk; out=$(run_stack "$tgt"); ec=$?; SK=$saved
check 0 "$ec" "stack_copy_from_read_only_cache_exits_0 ($out)"
check 1 "$([[ -w "$tgt/src" && -w "$tgt/src/app" && -w "$tgt/package.json" ]] && echo 1 || echo 0)" "stack_copy_from_read_only_cache_leaves_writable_paths"
check "" "$(cd "$tgt" && find . -type f -name '*.sh' ! -perm -u+x)" "stack_copy_from_read_only_cache_keeps_exec_bits"
chmod -R u+w "$sk/nextjs"
# the project root and existing directories keep their modes
for m in 0700 2775 0750; do
  tgt="$T/nx-mode-$m"; mkdir -p "$tgt/src" "$tgt/test"; chmod "$m" "$tgt" "$tgt/src"
  before=$(modeof "$tgt"); beforec=$(modeof "$tgt/src")
  run_stack "$tgt" >/dev/null
  check "$before" "$(modeof "$tgt")" "stack_root_mode_kept[$m]: the project root mode is unchanged"
  check "$beforec" "$(modeof "$tgt/src")" "stack_root_mode_kept[$m]: an existing src keeps its mode"
done
# every copied file gets the manifest mode
tgt="$T/nx-modes"; mkdir -p "$tgt"; run_stack "$tgt" >/dev/null; run_agents "$tgt" >/dev/null
bad=""
while read -r p m _; do
  case "$p" in template/*) f=${p#template/} ;; template-agents/*) f=${p#template-agents/} ;; *) continue ;; esac
  f=${f%.tmpl}
  [[ "$(modeof "$tgt/$f")" == "$m" ]] || bad+=" $f"
done < <(grep -v '^#' "$NX/template.manifest")
check "" "$bad" "stack_copy_yields_manifest_modes"
# cp and chmod failures after the pre-checks report the state
for which in cp chmod; do
  tgt="$T/nx-stub-$which"; mkdir -p "$tgt"; rm -f "$T/stub-count"
  out=$(PATH="$T/stubs:$PATH" STUB_COUNT="$T/stub-count" STUB_FAIL_AT=3 bash -c "$(render_sc "$STACK_SNIPPET" "$tgt" nextjs "")" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"$STOPLINE"* && "$out" == *"Files already written:"* ]] && echo 1 || echo 0)" "stack_${which}_failure_reports_state: nonzero, lists the written files, ends with the stop line ($out)"
done
# the fences behave the same under zsh, and a refusal never kills the caller's shell
if command -v zsh >/dev/null 2>&1; then
  tgt="$T/nx-z1"; mkdir -p "$tgt"
  out=$(zsh -c "$(render_sc "$STACK_SNIPPET" "$tgt" nextjs "")" 2>&1); ec=$?
  check 0 "$ec" "zsh_stack_success_exits_0 ($out)"
  check "$N_STACK" "$(count_files "$tgt")" "zsh_stack_success_copies"
  out=$(zsh -c "$(render_sc "$AGENTS_SNIPPET" "$tgt" nextjs "")" 2>&1); ec=$?
  check 0 "$ec" "zsh_agents_success_exits_0 ($out)"
  before=$(snap "$tgt")
  out=$(zsh -c "$(render_sc "$STACK_SNIPPET" "$tgt" nextjs "")
echo CALLER_SURVIVED" 2>&1)
  check 1 "$([[ "$out" == *CALLER_SURVIVED* && "$out" == *Refusing* ]] && echo 1 || echo 0)" "zsh_stack_refusal_leaves_caller_shell_alive"
  check "$before" "$(snap "$tgt")" "zsh_stack_refusal_copies_nothing"
fi
#@pc-chunk
# ── vite-react stack trees ───────────────────────────────────────────────────
# The same copy as the nextjs trees above, run for STACK=vite-react.
vrdoc=$(cat "$VR/source-files.md")
# shellcheck disable=SC2016  # the backticks are literal text in the docs, not command substitution
check 1 "$([[ "$vrdoc" == *'TC_STACK=vite-react TC_PART=stack bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$vrdoc" == *'TC_STACK=vite-react TC_PART=base bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$vrdoc" == *'TC_STACK=vite-react TC_PART=agents bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* ]] && echo 1 || echo 0)" "vite_react_docs_run_kit_step0_for_stack_base_and_agents"
check 0 "$(grep -cE "<<-? *['\"\\\\]?TC_GUARD" "$VR/source-files.md" || true)" "vite_react_docs_hold_no_second_guard"
check 0 "$([[ -e "$VR/config-files.md" ]] && echo 1 || echo 0)" "vite_react_has_no_config_files_md"
check 1 "$([[ "$N_VR" -gt 50 && "$N_VR_AGENTS" -eq 1 ]] && echo 1 || echo 0)" "vite_react_trees_are_not_empty (template $N_VR files, template-agents $N_VR_AGENTS)"

# vite_react_manifest_matches_tree
check "" "$(stack_manifest_diff "$VR")" "vite_react_manifest_matches_tree"
sk=$(alt_vr mf-unlisted); printf 'x\n' > "$sk/vite-react/template/zz-unlisted.txt"
check 1 "$([[ "$(stack_manifest_diff "$sk/vite-react")" == *"UNLISTED template/zz-unlisted.txt"* ]] && echo 1 || echo 0)" "vite_react_manifest_matches_tree: an unlisted file is reported"
sk=$(alt_vr mf-ghost); printf 'template/ghost.txt 644 - -\n' >> "$sk/vite-react/template.manifest"
check 1 "$([[ "$(stack_manifest_diff "$sk/vite-react")" == *"MISSING template/ghost.txt"* ]] && echo 1 || echo 0)" "vite_react_manifest_matches_tree: a listed file without a file is reported"
sk=$(alt_vr mf-empty); rm -rf "$sk/vite-react/template" "$sk/vite-react/template-agents"
check 1 "$([[ "$(stack_manifest_diff "$sk/vite-react")" == *"EMPTYTREE"* ]] && echo 1 || echo 0)" "vite_react_manifest_matches_tree: an empty tree is reported"
sk=$(alt_vr mf-ph); python3 -c 'import sys; p=sys.argv[1]; t=open(p).read(); open(p,"w").write(t.replace("__TC_PROJECT_NAME__","__TC_OTHER_NAME__"))' "$sk/vite-react/template/package.json"
check 1 "$([[ "$(stack_manifest_diff "$sk/vite-react")" == *"PLACEHOLDERS template/package.json"* ]] && echo 1 || echo 0)" "vite_react_manifest_matches_tree: an undeclared placeholder is reported"
sk=$(alt_vr mf-mode); chmod -x "$sk/vite-react/template/docker-entrypoint.sh"
check 1 "$([[ "$(stack_manifest_diff "$sk/vite-react")" == "MODE template/docker-entrypoint.sh manifest 755 tree 644" ]] && echo 1 || echo 0)" "vite_react_manifest_matches_tree: a lost exec bit is reported"

# placeholders_only_in_small_files, for vite-react
check "" "$(big_placeholders "$VR/template" "$VR/template-agents" "$SHARED"/template*)" "placeholders_only_in_small_files: vite-react with every shared tree"
sk=$(alt_vr big-ph); python3 -c 'import sys; open(sys.argv[1],"a").write("// __TC_PROJECT_NAME__\n"+"x"*5000+"\n")' "$sk/vite-react/template/vite.config.ts"
check 1 "$([[ "$(big_placeholders "$sk/vite-react/template")" == "BIG vite.config.ts"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: a vite-react placeholder in a file over 4 KB is reported"
sk=$(alt_vr many-ph); for f in .npmrc .prettierrc .gitignore .dockerignore .env.example tsconfig.json; do printf '__TC_X__\n' >> "$sk/vite-react/template/$f"; done
check 1 "$([[ "$(big_placeholders "$sk/vite-react/template")" == *"TOOMANY"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: more than 5 vite-react placeholder files is reported"

# no_leftover_placeholders, for vite-react
tgt="$T/vr-nlp"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" ts); out2=$(run_ci "$tgt" ts github); out3=$(run_vr_stack "$tgt"); out4=$(run_vr_agents "$tgt"); out4+=$(run_part "$tgt" vite-react late)
check 1 "$([[ $(count_files "$tgt") -gt $((N_VR + N_VR_AGENTS)) ]] && echo 1 || echo 0)" "no_leftover_placeholders[vite-react]: the kit, CI and stack trees all copied ($out $out2 $out3 $out4)"
before=$(grep -rln '__TC_' "$tgt" | sed "s|^$tgt/||" | LC_ALL=C sort | tr '\n' ' ')
check "AGENTS.md docs/CONSTITUTION.md package.json " "$before" "no_leftover_placeholders[vite-react]: the placeholders are present before the substitution"
substitute_placeholders "$tgt" "$REPO_ROOT/tests/golden/placeholders.env"
check "" "$(grep -rn '__TC_' "$tgt" || true)" "no_leftover_placeholders[vite-react]: nothing is left after the substitution"
check 1 "$([[ "$(grep -c '"name": "PROJECT_NAME_PLACEHOLDER"' "$tgt/package.json")" == 1 && "$(grep -c '^# AGENTS.md — \[Project Name\]$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "no_leftover_placeholders[vite-react]: the values landed where the golden holds them"
declared=$(grep -v '^#' "$VR/template.manifest" | awk '$3 != "-" { print $3 }' | tr ',' '\n' | sed 's/^__TC_//; s/__$//' | LC_ALL=C sort -u)
check "" "$(comm -23 <(printf '%s\n' "$declared") <(printf '%s\n' "$valued"))" "no_leftover_placeholders[vite-react]: every declared placeholder has a value in placeholders.env"

# copy_keeps_dotfiles[vite-react]
tgt="$T/vr-copy"; mkdir -p "$tgt"
out=$(run_vr_stack "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[vite-react]: stack copy exits 0 ($out)"
missing=""
for p in .dockerignore .env.example .gitignore .npmrc .prettierignore .prettierrc docker-entrypoint.sh docker/15-frame-protection.envsh package.json src/main.tsx src/features/example/schemas/index.ts .claude/skills/vite-verify/SKILL.md; do
  [[ -f "$tgt/$p" ]] || missing+=" $p"
done
check "" "$missing" "copy_keeps_dotfiles[vite-react]: dotfiles and nested files arrived"
check 1 "$([[ -x "$tgt/docker-entrypoint.sh" && "$(modeof "$tgt/docker-entrypoint.sh")" == 755 ]] && echo 1 || echo 0)" "template_sh_executable[vite-react]: docker-entrypoint.sh keeps its exec bit"
check 1 "$([[ ! -e "$tgt/.claude/skills/vite-verify/SKILL.md.tmpl" ]] && echo 1 || echo 0)" "copy_strips_tmpl_suffix[vite-react]: no .tmpl file in the project"
stray=""
for p in template template-agents template-tail template.manifest vite-react ci; do [[ -e "$tgt/$p" ]] && stray+=" $p"; done
check "" "$stray" "copy_keeps_dotfiles[vite-react]: no stray directory or manifest in the target"
check "$N_VR" "$(count_files "$tgt")" "copy_keeps_dotfiles[vite-react]: exactly the template tree was written"
check 1 "$([[ ! -e "$tgt/AGENTS.md" ]] && echo 1 || echo 0)" "copy_keeps_dotfiles[vite-react]: AGENTS.md waits for the second copy"
out=$(run_vr_agents "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[vite-react]: agents copy exits 0 ($out)"
check 1 "$([[ -f "$tgt/AGENTS.md" ]] && cmp -s "$tgt/AGENTS.md" "$VR/template-agents/AGENTS.md" && echo 1 || echo 0)" "copy_keeps_dotfiles[vite-react]: AGENTS.md is the template byte for byte"
tgt="$T/vr-both"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" ts); ec=$?; out2=$(run_vr_stack "$tgt"); ec2=$?; out3=$(run_ci "$tgt" ts github); ec3=$?
check 000 "$ec$ec2$ec3" "copy_keeps_dotfiles[vite-react]: Step 0, the stack copy and the CI copy all exit 0 ($out $out2 $out3)"

# the stack copy refuses and writes nothing
tgt="$T/vr-refuse"; mkdir -p "$tgt/src"; printf 'mine\n' > "$tgt/package.json"; printf 'mine\n' > "$tgt/src/main.tsx"
before=$(snap "$tgt")
out=$(run_vr_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"package.json"* && "$out" == *"src/main.tsx"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "stack_copy_refuses_existing_file[vite-react]: nonzero, names every clashing path, ends with the stop line ($out)"
check "$before" "$(snap "$tgt")" "stack_copy_refuses_existing_file[vite-react]: nothing written"
tgt="$T/vr-tmpl-clash"; mkdir -p "$tgt/.claude/skills/vite-verify"; printf 'mine\n' > "$tgt/.claude/skills/vite-verify/SKILL.md"
before=$(snap "$tgt")
out=$(run_vr_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".claude/skills/vite-verify/SKILL.md (exists)"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "stack_copy_refuses_existing_tmpl_target[vite-react]: nonzero and names SKILL.md (exists) ($out)"
check "$before" "$(snap "$tgt")" "stack_copy_refuses_existing_tmpl_target[vite-react]: nothing written"
tgt="$T/vr-refuse-agents"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/AGENTS.md"
out=$(run_vr_agents "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"AGENTS.md"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "agents_copy_refuses_existing_file[vite-react]: nonzero and names AGENTS.md ($out)"
sk=$(alt_vr ghost); printf 'template/zz-ghost.txt 644 - -\n' >> "$sk/vite-react/template.manifest"; mkdir -p "$T/vr-m1"
saved=$SK; SK=$sk
out=$(bash -c "$(render_sc "$STACK_SNIPPET" "$T/vr-m1" vite-react "")" 2>&1); ec=$?
SK=$saved
check 1 "$([[ $ec -ne 0 && "$out" == *"$STOPLINE"* && "$(snap "$T/vr-m1")" == . ]] && echo 1 || echo 0)" "stack_copy_refuses_manifest_line_without_file[vite-react]: nothing copied ($out)"
tgt="$T/vr-modes"; mkdir -p "$tgt"; run_vr_stack "$tgt" >/dev/null; run_vr_agents "$tgt" >/dev/null
bad=""
while read -r p m _; do
  case "$p" in template/*) f=${p#template/} ;; template-agents/*) f=${p#template-agents/} ;; *) continue ;; esac
  f=${f%.tmpl}
  [[ "$(modeof "$tgt/$f")" == "$m" ]] || bad+=" $f"
done < <(grep -v '^#' "$VR/template.manifest")
check "" "$bad" "stack_copy_yields_manifest_modes[vite-react]"

#@pc-chunk
# ── validate-scaffold-configs.sh checks the stack template files ─────────────
# vsc <shell snippet run in the scratch repo before the check> — echoes the check's output, then its exit code.
if command -v jq >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  out=$(vsc ':')
  check 1 "$([[ "$out" == *"ok    skills/scaffold/nextjs/template/package.json"* && "$out" == *"ok    skills/scaffold/nextjs/template/eslint.config.mjs"* && "$out" == *"EXIT=0" ]] && echo 1 || echo 0)" "validate_configs_checks_template_files: json and mjs files are validated ($out)"
  check 1 "$([[ "$out" != *"FAIL  skills/scaffold/shared"* && "$out" == *"EXIT=0" ]] && echo 1 || echo 0)" "validate_configs_shared_manifest_does_not_trip_the_stack_check: the shared manifest has no JSON or JS by design ($out)"
  out=$(vsc "printf '{' >> skills/scaffold/nextjs/template/package.json")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/nextjs/template/package.json"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_template_json ($out)"
  out=$(vsc "printf 'const = ;\\n' >> skills/scaffold/nextjs/template/eslint.config.mjs")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/nextjs/template/eslint.config.mjs"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_template_mjs ($out)"
  out=$(vsc "printf 'const = ;\\n' > skills/scaffold/nextjs/template/zz.cjs")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/nextjs/template/zz.cjs"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_template_cjs ($out)"
  out=$(vsc "mv skills/scaffold/nextjs/template skills/scaffold/nextjs/template-moved")
  check 1 "$([[ "$out" == *"template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_when_anchor_deleted: a renamed template/ tree fails while its manifest exists ($out)"
  out=$(vsc "find skills/scaffold/nextjs/template \\( -name '*.json' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' \\) -delete")
  check 1 "$([[ "$out" == *"template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_empty_match: a template/ tree with no JSON or JS file ($out)"
  out=$(vsc ':')
  check 1 "$([[ "$out" == *"ok    skills/scaffold/vite-react/template/package.json"* && "$out" == *"ok    skills/scaffold/vite-react/template/tsconfig.json"* && "$out" == *"ok    skills/scaffold/vite-react/template/eslint.config.mjs"* && "$out" == *"EXIT=0" ]] && echo 1 || echo 0)" "validate_configs_checks_vite_react_template_files: json and mjs files are validated ($out)"
  out=$(vsc "printf '{' >> skills/scaffold/vite-react/template/package.json")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/vite-react/template/package.json"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_vite_react_json ($out)"
  out=$(vsc "printf 'const = ;\\n' >> skills/scaffold/vite-react/template/postcss.config.mjs")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/vite-react/template/postcss.config.mjs"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_vite_react_mjs ($out)"
  out=$(vsc "mv skills/scaffold/vite-react/template skills/scaffold/vite-react/template-moved")
  check 1 "$([[ "$out" == *"vite-react  — template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_when_vite_react_anchor_deleted ($out)"
  out=$(vsc "find skills/scaffold/vite-react/template \\( -name '*.json' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' \\) -delete")
  check 1 "$([[ "$out" == *"vite-react  — template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_empty_match_vite_react ($out)"
  out=$(vsc "printf '{' >> skills/scaffold/shared/template-settings-ts/.claude/settings.json")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/shared/template-settings-ts/.claude/settings.json"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_settings_json ($out)"
  out=$(vsc "rm -rf skills/scaffold/shared/template-settings-py")
  check 1 "$([[ "$out" == *"template-settings-py  — no settings.json to validate"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_empty_match: a missing settings tree ($out)"
  out=$(vsc "rm -rf skills/scaffold/shared/template-settings-ts skills/scaffold/shared/template-settings-py")
  check 1 "$([[ "$out" == *"template-settings-ts  — no settings.json to validate"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_when_anchor_deleted: both settings trees gone ($out)"
  out=$(vsc "rm -rf skills/scaffold/*/template skills/scaffold/*/template.manifest skills/scaffold/shared/template-settings-*")
  check 1 "$([[ "$out" == *"nothing was validated"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_when_nothing_is_validated ($out)"
elif [[ "${CI:-}" == true ]]; then
  FAIL=$((FAIL + 1)); echo "FAIL: jq or node is missing but CI=true; the validate-scaffold-configs tests must run in CI"
else
  echo "SKIP: validate-scaffold-configs tests (jq or node not installed)"
fi

#@pc-chunk
# ── PART=settings, PART=late, PART=claude and the AGENTS.md tail ─────────────
for sv in nextjs:ts fastapi:py; do
  st=${sv%%:*}; v=${sv##*:}
  tgt="$T/part-$st"; mkdir -p "$tgt"
  out=$(run_part "$tgt" "$st" base)
  out2=$(run_part "$tgt" "$st" settings); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out2" == *"AGENTS.md does not exist yet"* && ! -e "$tgt/.claude/settings.json" ]] && echo 1 || echo 0)" "part_settings[$st]: refused before AGENTS.md exists ($out2)"
  out3=$(run_part "$tgt" "$st" late); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out3" == *"AGENTS.md does not exist yet"* && ! -e "$tgt/FUTURE.md" ]] && echo 1 || echo 0)" "part_late[$st]: refused before AGENTS.md exists ($out3)"
  printf '# AGENTS.md\n' > "$tgt/AGENTS.md"
  out2=$(run_part "$tgt" "$st" settings); ec=$?
  check 0 "$ec" "part_settings[$st]: exits 0 ($out2)"
  check 1 "$([[ -f "$tgt/.claude/settings.json" ]] && cmp -s "$tgt/.claude/settings.json" "$SHARED/template-settings-$v/.claude/settings.json" && echo 1 || echo 0)" "part_settings[$st]: settings.json is the $v variant byte for byte"
  want=$(grep -F '  .claude/settings.json' "$GOLDEN_VIEW/$st-github.sha256" | cut -d' ' -f1)
  check "$want" "$(python3 -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$tgt/.claude/settings.json")" "part_settings[$st]: settings.json matches the golden"
  out3=$(run_part "$tgt" "$st" late); ec=$?
  check 0 "$ec" "part_late[$st]: exits 0 ($out3)"
  missing=""
  for p in FUTURE.md docs/CONSTITUTION.md docs/harness.md .claude/skills/skill-audit/SKILL.md; do [[ -f "$tgt/$p" ]] || missing+=" $p"; done
  check "" "$missing" "part_late[$st]: the three late files arrived"
  check 1 "$([[ "$(grep -c '__TC_PROJECT_TITLE__' "$tgt/docs/CONSTITUTION.md")" == 1 ]] && echo 1 || echo 0)" "part_late[$st]: CONSTITUTION carries its one placeholder"
  check 1 "$([[ ! -e "$tgt/AGENTS-tail.md" && ! -e "$tgt/template-tail" && ! -e "$tgt/.claude/AGENTS-tail.md" ]] && echo 1 || echo 0)" "part_late[$st]: the tail is never copied as a file"
  out=$(run_part "$tgt" "$st" late); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "part_late[$st]: a second run refuses (the files exist)"
  out=$(run_part "$tgt" "$st" settings); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "part_settings[$st]: a second run refuses (settings.json exists)"
done
# commit_fixture <dir>: a real scaffold commits before it verifies; verify-harness derives its enforcement layer from HEAD
# part_manifest: Step E writes harness.json from the files present, with the plugin version and doc flags
pv=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$REPO_ROOT/.claude-plugin/plugin.json" | head -n 1)
for st in nextjs fastapi; do
  tgt="$T/manifest-$st"; mkdir -p "$tgt"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1; done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
  out=$(TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
  check 0 "$ec" "part_manifest[$st]: exits 0 ($out)"
  got=$(python3 -c 'import json, sys; j = json.load(open(sys.argv[1])); print(j["templatecentral_version"], j["stack"], j["adoWiki"], "AGENTS.md" in j["seeded_files"], ".claude/hooks/protect-files.sh" in j["seeded_files"], "CLAUDE.md" in j["seeded_files"])' "$tgt/.claude/harness.json" 2>&1)
  check "$pv $st False True True False" "$got" "part_manifest[$st]: version from plugin.json, flags, core and hook entries, no CLAUDE.md entry when absent"
  commit_fixture "$tgt"
  vh=$(cd "$tgt" && bash .claude/verify-harness.sh 2>&1); ec=$?
  check 0 "$ec" "part_manifest[$st]: verify-harness passes on the written manifest ($vh)"
  # Each keyless gate file is hashed into harness.json, and losing any one of them is drift.
  for kf in scripts/check-licences.sh scripts/generate-sbom.sh scripts/check-change-size.sh scripts/check-shared-gates.sh scripts/check-affected-tests.sh scripts/run-verify.sh scripts/set-coverage-floor.sh scripts/check-bundle-size.sh scripts/smoke.sh scripts/check-comments.sh scripts/check-comments.mjs scripts/check-comments.py scripts/check-duplicate-tests.sh scripts/duplicate-tests-ts.mjs scripts/assertless_tests_py.py scripts/check-exclude-reasons.sh scripts/py-env.py .claude/allowed-licences.txt .claude/licence-exceptions.txt .claude/change-size-exclude.txt .claude/bundle-budget.txt; do
    # Language helpers ship per stack: skip the other language's helpers for this stack.
    case "$st:$kf" in
      fastapi:*duplicate-tests-ts.mjs) continue ;;
      nextjs:*check-comments.py|nextjs:*assertless_tests_py.py|nextjs:*py-env.py) continue ;;
    esac
    got=$(python3 -c 'import json, sys; print(sys.argv[2] in json.load(open(sys.argv[1]))["seeded_files"])' "$tgt/.claude/harness.json" "$kf" 2>&1)
    check "True" "$got" "part_manifest[$st]: harness.json hashes $kf"
    pr="$T/manifest-probe-$st"; rm -rf "$pr"; cp -R "$tgt" "$pr"; rm -f "$pr/$kf"
    vh=$(cd "$pr" && bash .claude/verify-harness.sh 2>&1); ec=$?
    check 1 "$([[ $ec -ne 0 && "$vh" == *"MISSING:  $kf"* ]] && echo 1 || echo 0)" "part_manifest[$st]: deleting $kf makes verify-harness fail with MISSING ($vh)"
  done
  out=$(TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"already exists"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "part_manifest[$st]: a second run refuses ($out)"
done
# part_manifest on Azure: the gates template and the starter pipeline are both hashed, so dropping the
# template: line from the pipeline shows as drift
tgt="$T/manifest-azure"; mkdir -p "$tgt"
for part in stack base agents settings late; do TC_STACK=fastapi TC_PART=$part bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1; done
TC_STACK=fastapi TC_PART=ci TC_CI=azure bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
TC_STACK=fastapi TC_PART=manifest bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
got=$(python3 -c 'import json, sys; j = json.load(open(sys.argv[1]))["seeded_files"]; print("azure-pipelines/templatecentral-gates.yml" in j, "azure-pipelines.yml" in j)' "$tgt/.claude/harness.json" 2>&1)
check "True True" "$got" "part_manifest_azure: both Azure files are hashed"
commit_fixture "$tgt"
(cd "$tgt" && bash .claude/verify-harness.sh > /dev/null 2>&1); check 0 $? "part_manifest_azure: verify-harness passes"
sed -i.bak '/- template: azure-pipelines\/templatecentral-gates.yml/d' "$tgt/azure-pipelines.yml"; rm -f "$tgt/azure-pipelines.yml.bak"
(cd "$tgt" && bash .claude/verify-harness.sh > /dev/null 2>&1); check 1 $? "part_manifest_azure: verify-harness flags an unwired pipeline as drift"
tgt="$T/manifest-noskill"; mkdir -p "$tgt"
for part in base agents settings late; do TC_STACK=nextjs TC_PART=$part bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1; done
out=$(TC_STACK=nextjs TC_PART=manifest bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"verify-skill step"* && ! -e "$tgt/.claude/harness.json" ]] && echo 1 || echo 0)" "part_manifest_refuses_without_verify_skill ($out)"
rm -rf "$tgt/.claude/harness.json"; mkdir -p "$tgt/.claude/skills/next-verify" "$tgt/.claude/skills/next-migrate"; : > "$tgt/.claude/skills/next-verify/SKILL.md"; : > "$tgt/.claude/skills/next-migrate/SKILL.md"
out=$(TC_STACK=nextjs TC_PART=manifest TC_ADO_WIKI=yes bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"takes true or false"* && ! -e "$tgt/.claude/harness.json" ]] && echo 1 || echo 0)" "part_manifest_refuses_a_bad_flag ($out)"
out=$(TC_STACK=nextjs TC_PART=manifest TC_CI=github bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"TC_CI must stay empty"* ]] && echo 1 || echo 0)" "part_manifest_refuses_ci ($out)"
# part_finish: Step G ends the seeding: refuses on a placeholder, re-hashes, mirrors the base snapshot, verifies
tgt="$T/finish"; mkdir -p "$tgt"
for part in stack base agents settings late; do TC_STACK=nextjs TC_PART=$part bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1; done
TC_STACK=nextjs TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
mkdir -p "$tgt/.claude/skills/next-verify" "$tgt/.claude/skills/next-migrate"; : > "$tgt/.claude/skills/next-verify/SKILL.md"; : > "$tgt/.claude/skills/next-migrate/SKILL.md"
out=$(TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"run kit Step E first"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "part_finish_refuses_without_manifest ($out)"
TC_STACK=nextjs TC_PART=manifest bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
out=$(TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"still holds a placeholder"* && ! -e "$tgt/.claude/.harness-base" ]] && echo 1 || echo 0)" "part_finish_refuses_on_placeholder ($out)"
sed -i.bak -e 's/__TC_PROJECT_TITLE__/Demo/g' -e '/\[Fill in/d' "$tgt/docs/CONSTITUTION.md"; rm -f "$tgt/docs/CONSTITUTION.md.bak"
printf '\n# edited after seeding\n' >> "$tgt/AGENTS.md"
commit_fixture "$tgt"
out=$(TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 0 "$ec" "part_finish: exits 0 ($out)"
want=$(shasum -a 256 "$tgt/AGENTS.md" 2>/dev/null | cut -d' ' -f1)
got=$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))["seeded_files"]["AGENTS.md"]["origin_hash"])' "$tgt/.claude/harness.json" 2>&1)
check "$want" "$got" "part_finish: AGENTS.md re-hashed after a later edit"
check 1 "$(cmp -s "$tgt/AGENTS.md" "$tgt/.claude/.harness-base/AGENTS.md" && echo 1 || echo 0)" "part_finish: the base snapshot mirrors the final bytes"
hook_before=$(hash_of "$tgt" .claude/hooks/protect-files.sh)
printf '\n# drift\n' >> "$tgt/.claude/hooks/protect-files.sh"
out=$(TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 0 "$ec" "part_finish: a rerun re-baselines edited files and still verifies ($out)"
check "$(shasum -a 256 "$tgt/.claude/hooks/protect-files.sh" | cut -d' ' -f1)" "$(hash_of "$tgt" .claude/hooks/protect-files.sh)" "part_finish: the drifted hook's hash was re-baselined"
check 1 "$([[ "$(hash_of "$tgt" .claude/hooks/protect-files.sh)" != "$hook_before" ]] && echo 1 || echo 0)" "part_finish: the rerun changed the drifted hook's hash"
# A live adoption copies verify skills with cp -p from 0444 plugin files: finish mirrors them 0444, so a rerun must overwrite the read-only mirror.
ro="$T/finish-ro"; rm -rf "$ro"; cp -Rp "$tgt" "$ro"; rm -rf "$ro/.claude/.harness-base"
chmod 444 "$ro/AGENTS.md" "$ro/.claude/skills/next-verify/SKILL.md"
out=$(TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$ro" 2>&1); ec=$?
check 0 "$ec" "part_finish_ro: the first run on 0444 files exits 0 ($out)"
mir1=$(cd "$ro/.claude/.harness-base" && find . -type f | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256)
out=$(TC_STACK=nextjs TC_PART=finish bash "$SHARED/tc-copy.sh" "$ro" 2>&1); ec=$?
check 0 "$ec" "part_finish_ro: the rerun over a 0444 mirror exits 0 ($out)"
mir2=$(cd "$ro/.claude/.harness-base" && find . -type f | LC_ALL=C sort | xargs shasum -a 256 | shasum -a 256)
check "$mir1" "$mir2" "part_finish_ro: the rerun leaves the same mirror"
check 1 "$(cmp -s "$ro/AGENTS.md" "$ro/.claude/.harness-base/AGENTS.md" && [ ! -w "$ro/.claude/.harness-base/AGENTS.md" ] && echo 1 || echo 0)" "part_finish_ro: the mirror stays read-only and matches"
# BEGIN finish_extra
# Fresh copies of one pristine fixture (placeholders filled, no commit) keep each case independent.
tgt="$T/finish-pristine"; rm -rf "$tgt"; mkdir -p "$tgt"
for part in stack base agents settings late; do TC_STACK=nextjs TC_PART=$part bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1; done
mkdir -p "$tgt/.claude/skills/next-verify" "$tgt/.claude/skills/next-migrate"; : > "$tgt/.claude/skills/next-verify/SKILL.md"; : > "$tgt/.claude/skills/next-migrate/SKILL.md"
TC_STACK=nextjs TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
TC_STACK=nextjs TC_PART=manifest bash "$SHARED/tc-copy.sh" "$tgt" > /dev/null 2>&1
sed -i.bak -e 's/__TC_PROJECT_TITLE__/Demo/g' -e '/\[Fill in/d' "$tgt/docs/CONSTITUTION.md"; rm -f "$tgt/docs/CONSTITUTION.md.bak"
# every listed path missing: harness.json must stay byte for byte, never become empty
fin_copy "$T/fin-gone"; sed -i.bak 's/"path": "/"path": "gone\//' "$T/fin-gone/.claude/harness.json"; rm -f "$T/fin-gone/.claude/harness.json.bak"
cp "$T/fin-gone/.claude/harness.json" "$T/fin-gone.before"
out=$(fin_run "$T/fin-gone"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"none of the files"* && "$out" == *"$STOPLINE"* ]] && cmp -s "$T/fin-gone.before" "$T/fin-gone/.claude/harness.json" && [ -s "$T/fin-gone/.claude/harness.json" ] && echo 1 || echo 0)" "part_finish_all_paths_missing_keeps_the_manifest ($out)"
check 1 "$([ ! -e "$T/fin-gone/.claude/.harness-base" ] && [ -z "$(find "$T/fin-gone/.claude" -maxdepth 1 -name 'harness.json.*')" ] && echo 1 || echo 0)" "part_finish_all_paths_missing: no snapshot and no temp file left"
# an entry in another shape is a stop, never a silent skip
fin_copy "$T/fin-shape"; python3 -c 'import json, sys; j = json.load(open(sys.argv[1])); open(sys.argv[1], "w").write(json.dumps(j, indent=2) + "\n")' "$T/fin-shape/.claude/harness.json"
out=$(fin_run "$T/fin-shape"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"one-line entry shape"* && ! -e "$T/fin-shape/.claude/.harness-base" ]] && [ -z "$(find "$T/fin-shape/.claude" -maxdepth 1 -name 'harness.json.*')" ] && echo 1 || echo 0)" "part_finish_pretty_printed_manifest_stops ($out)"
fin_copy "$T/fin-mixed"; python3 -c '
import sys
p = sys.argv[1]; out = []
for l in open(p).read().split("\n"):
    if "\"path\": \"lefthook.yml\"" in l:
        k, rest = l.split(": {", 1)
        out += [k + ": {", "      \"origin_hash\": \"0\",", "      \"path\": \"lefthook.yml\" }" + ("," if l.rstrip().endswith(",") else "")]
    else:
        out.append(l)
open(p, "w").write("\n".join(out))' "$T/fin-mixed/.claude/harness.json"
out=$(fin_run "$T/fin-mixed"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"\"path\" keys but"* && ! -e "$T/fin-mixed/.claude/.harness-base" ]] && [ -z "$(find "$T/fin-mixed/.claude" -maxdepth 1 -name 'harness.json.*')" ] && echo 1 || echo 0)" "part_finish_mixed_shapes_stop ($out)"
# a path that leaves the project is a stop before any copy
for bad in '../escape-finish.txt' '/tmp/escape-finish.txt' 'a/../../escape-finish.txt' 'a/..'; do
  fin_copy "$T/fin-esc"; rm -f "$T/escape-finish.txt"
  sed -i.bak "s|\"path\": \"AGENTS.md\"|\"path\": \"$bad\"|" "$T/fin-esc/.claude/harness.json"; rm -f "$T/fin-esc/.claude/harness.json.bak"
  : > "$T/escape-finish.txt"
  out=$(fin_run "$T/fin-esc"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"absolute or holds a .. segment"* && ! -e "$T/fin-esc/.claude/.harness-base" ]] && [ -z "$(find "$T/fin-esc/.claude" -maxdepth 1 -name 'harness.json.*')" ] && echo 1 || echo 0)" "part_finish_escaping_path_stops[$bad] ($out)"
  rm -f "$T/escape-finish.txt"
done
# no commit: the verifier is not run and the output says so; a parent repository's commit does not count
fin_copy "$T/fin-nocommit"; git -C "$T/fin-nocommit" init -q -b main
out=$(fin_run "$T/fin-nocommit"); ec=$?
check 1 "$([[ $ec -eq 0 && "$out" == *"verify-harness.sh not run"* ]] && echo 1 || echo 0)" "part_finish_no_commit_skips_verify ($out)"
rm -rf "$T/fin-parent"; mkdir -p "$T/fin-parent"; cp -R "$T/finish-pristine" "$T/fin-parent/proj"; printf 'x\n' > "$T/fin-parent/README.md"
rm -rf "$T/fin-parent/proj/.git"; git -C "$T/fin-parent" init -q -b main && git -C "$T/fin-parent" add README.md \
  && git -C "$T/fin-parent" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: parent"
out=$(fin_run "$T/fin-parent/proj"); ec=$?
check 1 "$([[ $ec -eq 0 && "$out" == *"verify-harness.sh not run"* ]] && echo 1 || echo 0)" "part_finish_parent_repository_commit_skips_verify ($out)"
# the verifier really runs once the project has a commit: a pipeline without the harness gate fails it
fin_copy "$T/fin-verify"; sed -i.bak '/verify-harness/d' "$T/fin-verify/lefthook.yml"; rm -f "$T/fin-verify/lefthook.yml.bak"
commit_fixture "$T/fin-verify"
out=$(fin_run "$T/fin-verify"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"verify-harness.sh failed"* && "$out" == *"already rewritten"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "part_finish_verify_failure_stops ($out)"
fin_copy "$T/fin-control"; commit_fixture "$T/fin-control"
out=$(fin_run "$T/fin-control"); ec=$?
check 0 "$ec" "part_finish_verify_control: the same fixture without the edit passes ($out)"
# temp files: a planted symlink at either name stops the run and is never written through; other names are the control
for case_ in map tmp; do
  fin_copy "$T/fin-link-$case_"; printf 'victim\n' > "$T/fin-link-$case_.victim"; cp "$T/fin-link-$case_.victim" "$T/fin-link-$case_.before"
  out=$(bash -c 'ln -s "$1" "$2/.claude/harness.json.$4.$$"; exec env TC_STACK=nextjs TC_PART=finish bash "$3/tc-copy.sh" "$2"' _ "$T/fin-link-$case_.victim" "$T/fin-link-$case_" "$SHARED" "$case_" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"the name is taken"* ]] && cmp -s "$T/fin-link-$case_.victim" "$T/fin-link-$case_.before" && echo 1 || echo 0)" "part_finish_planted_symlink_${case_}_stops_and_target_unchanged ($out)"
  if [ "$case_" = tmp ]; then check 1 "$([ -z "$(find "$T/fin-link-$case_/.claude" -maxdepth 1 -name 'harness.json.map.*')" ] && echo 1 || echo 0)" "part_finish_tmp_name_taken_removes_the_map_file"; fi
done
fin_copy "$T/fin-link-ctl"; printf 'victim\n' > "$T/fin-link-ctl.victim"
out=$(bash -c 'ln -s "$1" "$2/.claude/harness.json.map.0"; ln -s "$1" "$2/.claude/harness.json.tmp.0"; exec env TC_STACK=nextjs TC_PART=finish bash "$3/tc-copy.sh" "$2"' _ "$T/fin-link-ctl.victim" "$T/fin-link-ctl" "$SHARED" 2>&1); ec=$?
check 0 "$ec" "part_finish_planted_symlink_control: links at other names do not matter ($out)"
check 1 "$([ "$(cat "$T/fin-link-ctl.victim")" = victim ] && echo 1 || echo 0)" "part_finish_planted_symlink_control: the target is unchanged"
# the manifest part refuses a taken temp name the same way
fin_copy "$T/man-link"; rm -f "$T/man-link/.claude/harness.json"; printf 'victim\n' > "$T/man-link.victim"
out=$(bash -c 'ln -s "$1" "$2/.claude/harness.json.tmp.$$"; exec env TC_STACK=nextjs TC_PART=manifest bash "$3/tc-copy.sh" "$2"' _ "$T/man-link.victim" "$T/man-link" "$SHARED" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"the name is taken"* ]] && [ "$(cat "$T/man-link.victim")" = victim ] && [ ! -e "$T/man-link/.claude/harness.json" ] && echo 1 || echo 0)" "part_manifest_planted_symlink_stops_and_target_unchanged ($out)"
# a user hook with a tab in its name is not a listed path (the manifest records only hooks the plugin ships), so the manifest part neither stops on it nor records it; the stop on a tab in a listed path is part_finish_tab_in_path_stops below
fin_copy "$T/man-tab"; rm -f "$T/man-tab/.claude/harness.json"; printf 'x\n' > "$T/man-tab/.claude/hooks/a	b"
out=$(TC_STACK=nextjs TC_PART=manifest bash "$SHARED/tc-copy.sh" "$T/man-tab" 2>&1); ec=$?
check 0 "$ec" "part_manifest_tab_user_hook_not_listed: a user hook with a tab writes the manifest ($out)"
check 1 "$([ -f "$T/man-tab/.claude/harness.json" ] && ! grep -q 'a	b' "$T/man-tab/.claude/harness.json" && leftover "$T/man-tab" && echo 1 || echo 0)" "part_manifest_tab_user_hook_not_recorded"
# a tab in a manifest path is a stop, not a silent skip
fin_copy "$T/fin-tab"; cp "$T/fin-tab/.claude/harness.json" "$T/fin-tab.before"
python3 -c 'import sys; p = sys.argv[1]; s = open(p).read(); open(p, "w").write(s.replace("\"path\": \"AGENTS.md\"", "\"path\": \"AGENTS.md\tx\"", 1))' "$T/fin-tab/.claude/harness.json"; cp "$T/fin-tab/.claude/harness.json" "$T/fin-tab.edited"
out=$(fin_run "$T/fin-tab"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"holds a tab"* ]] && cmp -s "$T/fin-tab.edited" "$T/fin-tab/.claude/harness.json" && leftover "$T/fin-tab" && [ ! -e "$T/fin-tab/.claude/.harness-base" ] && echo 1 || echo 0)" "part_finish_tab_in_path_stops ($out)"
# a listed file that is missing is named on one line and keeps its old hash
fin_copy "$T/fin-skip"; rm -f "$T/fin-skip/lefthook.yml"
out=$(fin_run "$T/fin-skip"); ec=$?
check 1 "$([[ $ec -eq 0 && "$out" == *"Skipped lefthook.yml: not present"* ]] && echo 1 || echo 0)" "part_finish_missing_listed_file_is_named ($out)"
fin_copy "$T/fin-noskip"; out=$(fin_run "$T/fin-noskip"); ec=$?
check 1 "$([[ $ec -eq 0 && "$out" != *"Skipped "* ]] && echo 1 || echo 0)" "part_finish_no_skip_line_when_all_present ($out)"
# a symlinked base-snapshot folder is a stop: cp would write through it
fin_copy "$T/fin-base-link"; mkdir -p "$T/fin-base-link.outside"; ln -s "$T/fin-base-link.outside" "$T/fin-base-link/.claude/.harness-base"
out=$(fin_run "$T/fin-base-link"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".harness-base is a symlink"* && -z "$(find "$T/fin-base-link.outside" -type f)" ]] && echo 1 || echo 0)" "part_finish_base_snapshot_symlink_stops ($out)"
# a symlink planted inside the snapshot folder (a file or a folder) is a stop before any write
for kind in file dir; do
  fin_copy "$T/fin-inl-$kind"; mkdir -p "$T/fin-inl-$kind/.claude/.harness-base" "$T/fin-inl-$kind.outside"
  printf 'victim\n' > "$T/fin-inl-$kind.victim"
  if [ "$kind" = file ]; then ln -s "$T/fin-inl-$kind.victim" "$T/fin-inl-$kind/.claude/.harness-base/AGENTS.md"; else ln -s "$T/fin-inl-$kind.outside" "$T/fin-inl-$kind/.claude/.harness-base/.claude"; fi
  cp "$T/fin-inl-$kind/.claude/harness.json" "$T/fin-inl-$kind.before"
  out=$(fin_run "$T/fin-inl-$kind"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"a symlink sits inside"* && "$(cat "$T/fin-inl-$kind.victim")" = victim && -z "$(find "$T/fin-inl-$kind.outside" -type f)" ]] && cmp -s "$T/fin-inl-$kind.before" "$T/fin-inl-$kind/.claude/harness.json" && leftover "$T/fin-inl-$kind" && echo 1 || echo 0)" "part_finish_symlink_inside_snapshot_${kind}_stops ($out)"
done
fin_copy "$T/fin-inl-ctl"; mkdir -p "$T/fin-inl-ctl/.claude/.harness-base"; : > "$T/fin-inl-ctl/.claude/.harness-base/stale.txt"
out=$(fin_run "$T/fin-inl-ctl"); ec=$?
check 0 "$ec" "part_finish_snapshot_folder_without_links_control ($out)"
# a doc path that is a directory is a stop (not a regular file); an unreadable doc is a stop through the grep status
fin_copy "$T/fin-docdir"; rm -f "$T/fin-docdir/FUTURE.md"; mkdir "$T/fin-docdir/FUTURE.md"
out=$(fin_run "$T/fin-docdir"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"not a regular file"* ]] && echo 1 || echo 0)" "part_finish_doc_directory_stops ($out)"
fin_copy "$T/fin-docperm"; chmod 000 "$T/fin-docperm/FUTURE.md"
if [ ! -r "$T/fin-docperm/FUTURE.md" ]; then
  out=$(fin_run "$T/fin-docperm"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"cannot read FUTURE.md"* ]] && echo 1 || echo 0)" "part_finish_unreadable_doc_stops ($out)"
else
  echo "SKIP: part_finish_unreadable_doc_stops (chmod 000 leaves the file readable, running as root)"
fi
chmod 644 "$T/fin-docperm/FUTURE.md"
# the line-count guard: an awk that prints nothing, or drops a line, must stop the run and leave harness.json byte-identical; a pass-through awk is the control
realawk=$(command -v awk); mkdir -p "$T/stubawk"
for mode in empty dropline passthrough; do
  case $mode in
    empty) printf '#!/bin/sh\nexit 0\n' > "$T/stubawk/awk" ;;
    dropline) printf '#!/bin/sh\n%s "$@" | sed 1d\n' "$realawk" > "$T/stubawk/awk" ;;
    *) printf '#!/bin/sh\nexec %s "$@"\n' "$realawk" > "$T/stubawk/awk" ;;
  esac
  chmod +x "$T/stubawk/awk"
  fin_copy "$T/fin-awk-$mode"; cp "$T/fin-awk-$mode/.claude/harness.json" "$T/fin-awk-$mode.before"
  out=$(PATH="$T/stubawk:$PATH" fin_run "$T/fin-awk-$mode"); ec=$?
  if [ "$mode" = passthrough ]; then
    check 0 "$ec" "part_finish_awk_control: a pass-through awk finishes ($out)"
  else
    check 1 "$([[ $ec -ne 0 && "$out" == *"does not have the lines of the original"* && "$out" == *"$STOPLINE"* ]] && cmp -s "$T/fin-awk-$mode.before" "$T/fin-awk-$mode/.claude/harness.json" && [ -z "$(find "$T/fin-awk-$mode/.claude" -maxdepth 1 -name 'harness.json.*')" ] && echo 1 || echo 0)" "part_finish_awk_${mode}_stops_and_keeps_the_manifest ($out)"
  fi
done
# END finish_extra
tgt="$T/finish"
out=$(TC_STACK=nextjs TC_PART=finish TC_CI=github bash "$SHARED/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"TC_CI must stay empty"* ]] && echo 1 || echo 0)" "part_finish_refuses_ci ($out)"

# settings and late refuse without Step 0, and with a STACK that does not match it
for part in settings late; do
  tgt="$T/part-nostep0-$part"; mkdir -p "$tgt"; printf '# AGENTS.md\n' > "$tgt/AGENTS.md"
  refuses_raw "part_${part}_refuses_without_step0" "$(render_sc "$STEP0" "$tgt" nextjs "" "$part")" "does not match"
  check "$(printf '.\n./AGENTS.md')" "$(snap "$tgt")" "part_${part}_refuses_without_step0: nothing written but the AGENTS.md the test placed"
  tgt="$T/part-mismatch-$part"; mkdir -p "$tgt"; run_part "$tgt" nextjs base >/dev/null; printf '# AGENTS.md\n' > "$tgt/AGENTS.md"
  before=$(snap "$tgt")
  refuses_raw "part_${part}_refuses_a_stack_that_differs_from_step0" "$(render_sc "$STEP0" "$tgt" fastapi "" "$part")" "does not match"
  check "$before" "$(snap "$tgt")" "part_${part}_refuses_a_stack_that_differs_from_step0: nothing written"
  refuses_raw "part_${part}_ci_must_stay_empty" "$(render_sc "$STEP0" "$T/part-nostep0-$part" nextjs github "$part")" "CI must stay empty"
done
# an existing settings.json is never overwritten
tgt="$T/part-own-settings"; mkdir -p "$tgt/.claude"; printf 'mine\n' > "$tgt/.claude/settings.json"; run_part "$tgt" nextjs base >/dev/null; printf '# AGENTS.md\n' > "$tgt/AGENTS.md"
out=$(run_part "$tgt" nextjs settings); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".claude/settings.json"* ]] && echo 1 || echo 0)" "part_settings_refuses_existing_file: names settings.json ($out)"
check mine "$(cat "$tgt/.claude/settings.json")" "part_settings_refuses_existing_file: the user's file is untouched"
# the AGENTS.md tail: one marker, fixed per-stack values, atomic append, and the migrate path
check 1 "$(grep -c 'see delta table for stack command' "$TAIL_FILE")" "agents_tail: the tail file holds the marker exactly once"
script_txt=$(<"$COPY_SCRIPT")
# shellcheck disable=SC2016  # the anchors are literal script text
tail_blk=${script_txt#*$'\nif [ "$PART" = tail ]; then\n'}; tail_blk=${tail_blk%%$'\nfi\n'*}
check 1 "$([[ "$tail_blk" == *'ENVIRON["TC"]'* && "$tail_blk" != *'sed '* ]] && echo 1 || echo 0)" "agents_tail: the script fills the marker from fixed values, with no sed pattern"
for sc in nextjs:'pnpm exec tsc --noEmit --incremental' vite-react:'pnpm exec tsc --noEmit --incremental' nestjs:'pnpm exec tsc --noEmit --incremental' fastapi:'python -m pyright src/'; do
  st=${sc%%:*}; cmd=${sc#*:}
  tgt="$T/tail-$st"; rm -rf "$tgt"; mkdir -p "$tgt"; cp "$NX/template-agents/AGENTS.md" "$tgt/AGENTS.md"
  out=$(run_tail "$st" "$tgt"); ec=$?
  check 0 "$ec" "agents_tail[$st]: the documented command exits 0 ($out)"
  check 1 "$([[ "$(grep -c '^## AI Harness$' "$tgt/AGENTS.md")" == 1 && "$(grep -c 'see delta table for stack command' "$tgt/AGENTS.md")" == 0 && "$(grep -cF "type-check (\`$cmd\`)" "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail[$st]: one tail, with the fixed command inside the parentheses"
  check ok "$(python3 - "$NX/template-agents/AGENTS.md" "$TAIL_FILE" "$cmd" "$tgt/AGENTS.md" <<'PY'
import sys
base, tail, cmd, got = sys.argv[1:]
body = open(tail, "rb").read().replace(b"see delta table for stack command", cmd.encode())
BEGIN = b"<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->\n"
END = b"<!-- END:templatecentral-tail -->\n"
want = open(base, "rb").read() + b"\n" + BEGIN + b"\n" + body.rstrip(b"\n") + b"\n\n" + END
print("ok" if open(got, "rb").read() == want else "differs")
PY
)" "agents_tail[$st]: the appended bytes are one blank line, then the marker-wrapped tail (a blank line inside each marker) with the command filled"
done
# an unknown or empty STACK appends nothing
for bad in rails ''; do
  tgt="$T/tail-bad"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'body\n' > "$tgt/AGENTS.md"
  out=$(run_tail "$bad" "$tgt"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$(cat "$tgt/AGENTS.md")" == body ]] && echo 1 || echo 0)" "agents_tail_refuses_stack[$bad]: nonzero, AGENTS.md untouched ($out)"
done
tgt="$T/tail-nofile"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'body\n' > "$tgt/AGENTS.md"
sk=$(alt_skill notail); rm -rf "$sk/shared/template-tail"
out=$(run_tail nextjs "$tgt" "$sk"); ec=$?
check 1 "$([[ $ec -ne 0 && "$(cat "$tgt/AGENTS.md")" == body ]] && echo 1 || echo 0)" "agents_tail_is_atomic: a failed read appends nothing, not even the blank line ($out)"
# idempotent re-run: the tail between the markers is replaced, bytes outside stay, bad marker states refuse
tgt="$T/tail-idem"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'top\n' > "$tgt/AGENTS.md"
run_tail nextjs "$tgt" >/dev/null; printf '\n## Repo rules\nmine\n' >> "$tgt/AGENTS.md"
cp "$tgt/AGENTS.md" "$T/tail-idem.once"
out=$(run_tail nextjs "$tgt"); ec=$?
check 0 "$ec" "agents_tail_idempotent: the re-run exits 0 ($out)"
check 1 "$(cmp -s "$T/tail-idem.once" "$tgt/AGENTS.md" && echo 1 || echo 0)" "agents_tail_idempotent: a second identical run changes nothing"
check 1 "$([[ "$(grep -c 'BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail_idempotent: one BEGIN marker"
sed 's/^## Security$/## Security EDITED/' "$T/tail-idem.once" > "$tgt/AGENTS.md"
run_tail nextjs "$tgt" >/dev/null
check 1 "$(cmp -s "$T/tail-idem.once" "$tgt/AGENTS.md" && echo 1 || echo 0)" "agents_tail_idempotent: an edit inside the markers is overwritten, the text outside kept"
tgt="$T/tail-heading"; rm -rf "$tgt"; mkdir -p "$tgt"; printf '## AI Harness\nold\n' > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"has an '## AI Harness' heading but no"* && "$out" == *"wrap the existing generic tail"* && "$(cat "$tgt/AGENTS.md")" == $'## AI Harness\nold' ]] && echo 1 || echo 0)" "agents_tail_heading_without_markers: refuses, file untouched ($out)"
for bad in "$BM" "$BM"$'\n'"$BM"$'\n'"$EM" "$EM"$'\n'"$BM"; do
  tgt="$T/tail-malformed"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'x\n%s\n' "$bad" > "$tgt/AGENTS.md"; cp "$tgt/AGENTS.md" "$T/tail-malformed.before"
  out=$(run_tail nextjs "$tgt"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"templatecentral-tail"* ]] && cmp -s "$T/tail-malformed.before" "$tgt/AGENTS.md" && echo 1 || echo 0)" "agents_tail_malformed_markers: refuses, file untouched ($out)"
done
# whole-line markers: prose that quotes a marker is not a marker; a heading with a suffix still counts; END last without a newline
tgt="$T/tail-prose"; rm -rf "$tgt"; mkdir -p "$tgt"
# shellcheck disable=SC2016  # literal backticks: the prose quotes the marker names
printf 'Mention `BEGIN:templatecentral-tail` and `END:templatecentral-tail` in prose.\n' > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail_prose_mention: backticked marker text is ignored, the tail is appended ($out)"
out=$(run_tail nextjs "$tgt"); ec=$?
check 0 "$ec" "agents_tail_prose_mention: the re-run replaces ($out)"
check 1 "$([[ "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail_prose_mention: still one tail after the re-run"
tgt="$T/tail-suffix"; rm -rf "$tgt"; mkdir -p "$tgt"; printf '## Harness (project)\nold\n' > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^## Harness (project)$' "$tgt/AGENTS.md")" == 1 && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail_heading_suffix: a ## Harness (project) section is the repo's own, so the tail appends ($out)"
tgt="$T/tail-fenced"; rm -rf "$tgt"; mkdir -p "$tgt"
# shellcheck disable=SC2016  # a literal code fence
printf '```md\n## Harness\n```\n' > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 0 "$ec" "agents_tail_heading_in_fence: a heading inside a code fence is ignored ($out)"
tgt="$T/tail-nonl"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'top\n' > "$tgt/AGENTS.md"
run_tail nextjs "$tgt" >/dev/null; printf '\nlast line without newline' >> "$tgt/AGENTS.md"; chmod 640 "$tgt/AGENTS.md"
cp "$tgt/AGENTS.md" "$T/tail-nonl.once"
run_tail nextjs "$tgt" >/dev/null
check 1 "$(cmp -s "$T/tail-nonl.once" "$tgt/AGENTS.md" && echo 1 || echo 0)" "agents_tail_no_final_newline: bytes after END are unchanged, including a missing final newline"
check 1 "$([[ "$(modeof "$tgt/AGENTS.md")" == 640 ]] && no_tail_tmp "$tgt" && echo 1 || echo 0)" "agents_tail_replace: file mode kept, no temp file left behind"
# symlinked AGENTS.md, CRLF, fastapi, suffixed BEGIN, fenced markers
tgt="$T/tail-link"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'top\n' > "$tgt/CLAUDE.md"; ln -s CLAUDE.md "$tgt/AGENTS.md"
run_tail nextjs "$tgt" >/dev/null; run_tail nextjs "$tgt" >/dev/null
check 1 "$([[ -L "$tgt/AGENTS.md" && "$(readlink "$tgt/AGENTS.md")" == CLAUDE.md && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/CLAUDE.md")" == 1 ]] && no_tail_tmp "$tgt" && echo 1 || echo 0)" "agents_tail_symlink: the link survives two runs and the target holds one block"
tgt="$T/tail-crlf"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'top\r\nrules\r\n' > "$tgt/AGENTS.md"
run_tail nextjs "$tgt" >/dev/null; cp "$tgt/AGENTS.md" "$T/tail-crlf.once"; run_tail nextjs "$tgt" >/dev/null
check 1 "$([[ "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 1 ]] && cmp -s "$T/tail-crlf.once" "$tgt/AGENTS.md" && echo 1 || echo 0)" "agents_tail_crlf: two runs leave one block and the file is idempotent"
printf '<!-- BEGIN:templatecentral-tail (managed by templateCentral Step G; edits inside are overwritten; put repo rules outside) -->\r\nold\r\n<!-- END:templatecentral-tail -->\r\n' > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 1 && "$(grep -c '^old' "$tgt/AGENTS.md")" == 0 ]] && echo 1 || echo 0)" "agents_tail_crlf: CRLF marker lines still match ($out)"
tgt="$T/tail-fastapi"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'top\n' > "$tgt/AGENTS.md"
run_tail fastapi "$tgt" >/dev/null; cp "$tgt/AGENTS.md" "$T/tail-fastapi.once"; run_tail fastapi "$tgt" >/dev/null
check 1 "$(cmp -s "$T/tail-fastapi.once" "$tgt/AGENTS.md" && grep -qF 'python -m pyright src/' "$tgt/AGENTS.md" && echo 1 || echo 0)" "agents_tail_idempotent[fastapi]: two runs are byte-identical"
tgt="$T/tail-suffixed-begin"; rm -rf "$tgt"; mkdir -p "$tgt"; printf '<!-- BEGIN:templatecentral-tail-foo -->\n' > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^<!-- BEGIN:templatecentral-tail-foo' "$tgt/AGENTS.md")" == 1 && "$(grep -c '^<!-- BEGIN:templatecentral-tail (managed' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail_suffixed_begin: a BEGIN line with a suffix is not a marker ($out)"
tgt="$T/tail-fenced-markers"; rm -rf "$tgt"; mkdir -p "$tgt"
# shellcheck disable=SC2016  # a literal code fence
printf '```md\n%s\n%s\n```\n' "$BM" "$EM" > "$tgt/AGENTS.md"
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/AGENTS.md")" == 2 && "$(head -4 "$tgt/AGENTS.md" | tail -1)" == '```' ]] && echo 1 || echo 0)" "agents_tail_fenced_markers: markers inside a code fence are ignored and the tail is appended ($out)"
tgt="$T/tail-chain"; rm -rf "$tgt"; mkdir -p "$tgt/sub"; printf 'top\n' > "$tgt/sub/real.md"; ln -s sub/real.md "$tgt/mid.md"; ln -s mid.md "$tgt/AGENTS.md"
run_tail nextjs "$tgt" >/dev/null; run_tail nextjs "$tgt" >/dev/null
check 1 "$([[ -L "$tgt/AGENTS.md" && -L "$tgt/mid.md" && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/sub/real.md")" == 1 ]] && no_tail_tmp "$tgt" "$tgt/sub" && echo 1 || echo 0)" "agents_tail_symlink_chain: both links survive and the real file holds one block"
tgt="$T/tail-abslink"; rm -rf "$tgt"; mkdir -p "$tgt/proj" "$tgt/elsewhere"; printf 'top\n' > "$tgt/elsewhere/CLAUDE.md"; ln -s "$tgt/elsewhere/CLAUDE.md" "$tgt/proj/AGENTS.md"
run_tail nextjs "$tgt/proj" >/dev/null; run_tail nextjs "$tgt/proj" >/dev/null
check 1 "$([[ -L "$tgt/proj/AGENTS.md" && "$(grep -c '^<!-- BEGIN:templatecentral-tail' "$tgt/elsewhere/CLAUDE.md")" == 1 ]] && no_tail_tmp "$tgt/proj" "$tgt/elsewhere" && echo 1 || echo 0)" "agents_tail_symlink_absolute: the absolute link survives and its target holds one block"
# without an AGENTS.md the command refuses and creates nothing, so >> cannot make the file
tgt="$T/tail-noagents"; rm -rf "$tgt"; mkdir -p "$tgt"; before=$(snap "$tgt")
out=$(run_tail nextjs "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"AGENTS.md does not exist"* ]] && echo 1 || echo 0)" "agents_tail_refuses_without_agents_md: nonzero and says so ($out)"
check "$before" "$(snap "$tgt")" "agents_tail_refuses_without_agents_md: no AGENTS.md was created"
# the tail command behaves the same under zsh, and a refusal never kills the caller's shell
if command -v zsh >/dev/null 2>&1; then
  zsh_tail() { # zsh_tail <stack> <project dir> — the documented call under zsh, then a marker line
    (cd "$2" && zsh -c "TC_STACK=$1 TC_PART=tail TC_CI= bash '$SK/shared/tc-copy.sh' '$2'
echo CALLER_SURVIVED" 2>&1)
  }
  tgt="$T/tail-zsh"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'body\n' > "$tgt/AGENTS.md"
  out=$(zsh_tail nextjs "$tgt")
  check 1 "$([[ "$out" == *CALLER_SURVIVED* && "$(grep -c '^## AI Harness$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "zsh_agents_tail_success: appends and returns ($out)"
  tgt="$T/tail-zsh-bad"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'body\n' > "$tgt/AGENTS.md"
  out=$(zsh_tail rails "$tgt")
  check 1 "$([[ "$out" == *CALLER_SURVIVED* && "$out" == *Refusing* && "$(cat "$tgt/AGENTS.md")" == body ]] && echo 1 || echo 0)" "zsh_agents_tail_refusal_leaves_caller_shell_alive: unknown STACK ($out)"
  tgt="$T/tail-zsh-none"; rm -rf "$tgt"; mkdir -p "$tgt"; before=$(snap "$tgt")
  out=$(zsh_tail nextjs "$tgt")
  check 1 "$([[ "$out" == *CALLER_SURVIVED* && "$out" == *"AGENTS.md does not exist"* ]] && echo 1 || echo 0)" "zsh_agents_tail_refusal_leaves_caller_shell_alive: no AGENTS.md ($out)"
  check "$before" "$(snap "$tgt")" "zsh_agents_tail_refusal: no AGENTS.md was created"
elif [[ "${CI:-}" == true ]]; then
  FAIL=$((FAIL + 1)); echo "FAIL: zsh is not installed but CI=true; the zsh tail tests must run in CI"
else
  echo "SKIP: zsh tail tests (zsh not installed)"
fi
# migrate reads the tail from <skill-dir>/../scaffold/shared/..., with <skill-dir> the migrate directory
tgt="$T/tail-migrate"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'body\n' > "$tgt/AGENTS.md"
out=$(cd "$tgt" && TC_STACK=nextjs TC_PART=tail TC_CI="" bash "$REPO_ROOT/skills/migrate/../scaffold/shared/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^## AI Harness$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "agents_tail_migrate_path: the path the migrate doc names resolves and appends ($out)"
# the script path Step 4f-3 itself names (not another paragraph of the phase) resolves from the migrate directory
step_4f3=$(awk '/^\*\*Step 4f-3[: ]/ { on = 1; next } /^\*\*Step / { on = 0 } on' "$REPO_ROOT/skills/migrate/general/phase-4-upgrade.md")
named=$(grep -o '<skill-dir>/\.\./scaffold/shared/tc-copy\.sh' <<<"$step_4f3" | head -n 1)
check 1 "$([[ -n "$named" ]] && echo 1 || echo 0)" "agents_tail_migrate_path: Step 4f-3 names the copy script path"
check 1 "$([[ -f "$REPO_ROOT/skills/migrate/${named#<skill-dir>/}" ]] && echo 1 || echo 0)" "agents_tail_migrate_path: the path Step 4f-3 names resolves to a file"
# the task-management text appends with a plain command
TM_CMD=$(snippet "$NX/source-files.md" '^### 7b\.' 1)
tgt="$T/tail-tm"; rm -rf "$tgt"; mkdir -p "$tgt"; printf 'body\n' > "$tgt/AGENTS.md"
out=$(cd "$tgt" && bash -c "$(printf '%s\n' "$TM_CMD" | python3 -c 'import sys; print(sys.stdin.read().replace("<skill-dir>", sys.argv[1]))' "$SK")" 2>&1); ec=$?
check 1 "$([[ $ec -eq 0 && "$(grep -c '^## Task Management$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "task_management_append: the documented command appends the section ($out)"
# Step D fills the title with the Edit tool: no script and no heredoc carries the name
check 0 "$(grep -c 'TC_NAME' "$SHARED/harness-kit-finalize.md")" "step_d_has_no_name_heredoc"
check 1 "$(awk '/^## Step D\./ {on=1; next} /^## / {on=0} on' "$SHARED/harness-kit-finalize.md" | grep -c 'TC_PART=finish' | sed 's/^ *[1-9][0-9]*$/1/')" "step_d_names_finish_as_the_placeholder_check"

# every template .sh parses
bad=""; while IFS= read -r f; do bash -n "$f" 2>/dev/null || bad+=" $f"; done < <(find "$SHARED" \( -path '*/template*' -o -name tc-copy.sh \) -name '*.sh')
check "" "$bad" "template_sh_parses: bash -n over every template .sh and the copy script"

#@pc-chunk
# ── the caller's environment, symlinks, other shells, / and $HOME, the tail's refusals ──
# CI=true is exported by most CI hosts and agent sandboxes; STACK and PART are common names too. None may reach the script.
for part in base stack agents; do
  clean="$T/envc-$part"; dirty="$T/envd-$part"; rm -rf "$clean" "$dirty"; mkdir -p "$clean" "$dirty"
  out1=$(TC_STACK=nextjs TC_PART=$part TC_CI="" bash "$COPY_SCRIPT" "$clean" 2>&1); e1=$?
  out2=$(CI=true STACK=rails PART=bogus TC_STACK=nextjs TC_PART=$part TC_CI="" bash "$COPY_SCRIPT" "$dirty" 2>&1); e2=$?
  check "$e1" "$e2" "env_isolation[$part]: same exit with CI=true STACK=rails PART=bogus exported ($out1 / $out2)"
  check "$(snap "$clean")" "$(snap "$dirty")" "env_isolation[$part]: same files with the junk exported"
done
mkdir -p "$T/envs-base"
out=$(CI=true STACK=nextjs PART=base bash "$COPY_SCRIPT" "$T/envs-base" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"unknown STACK ''"* ]] && echo 1 || echo 0)" "env_isolation: unset TC_STACK refuses even with STACK=nextjs exported ($out)"
for part in settings late ci_github ci_none tail; do
  tgt="$T/envp-$part"; rm -rf "$tgt"; mkdir -p "$tgt"
  TC_STACK=nextjs TC_PART=base TC_CI="" bash "$COPY_SCRIPT" "$tgt" >/dev/null 2>&1; printf '# AGENTS.md\n' > "$tgt/AGENTS.md"
  case "$part" in ci_github) p=ci; c=github ;; ci_none) p=ci; c=none ;; *) p=$part; c="" ;; esac
  out=$(CI=true STACK=rails PART=bogus TC_STACK=nextjs TC_PART=$p TC_CI=$c bash "$COPY_SCRIPT" "$tgt" 2>&1); ec=$?
  check 0 "$ec" "env_isolation[$part]: exits 0 with CI=true STACK=rails PART=bogus exported ($out)"
done
# a symlink to the script resolves to the real shared directory
mkdir -p "$T/lnk/bin" "$T/lnk/p" "$T/lnk/p2" "$T/lnk/rel"; ln -s "$COPY_SCRIPT" "$T/lnk/bin/tc"; ln -s "$T/lnk/bin/tc" "$T/lnk/bin/tc2"
out=$(TC_STACK=fastapi TC_PART=base TC_CI="" bash "$T/lnk/bin/tc2" "$T/lnk/p" 2>&1); ec=$?
check 0 "$ec" "symlinked_script: a link to a link resolves ($out)"
check 1 "$([[ -f "$T/lnk/p/lefthook.yml" ]] && echo 1 || echo 0)" "symlinked_script: the base files arrived"
ln -s "$COPY_SCRIPT" "$T/lnk/rel/real"; (cd "$T/lnk/rel" && ln -s real viarel)
out=$(TC_STACK=fastapi TC_PART=base TC_CI="" bash "$T/lnk/rel/viarel" "$T/lnk/p2" 2>&1); ec=$?
check 0 "$ec" "symlinked_script: a relative link resolves ($out)"
# other shells refuse with one clear line, and write nothing
if command -v zsh >/dev/null 2>&1; then
  mkdir -p "$T/shz"; out=$(TC_STACK=nextjs TC_PART=base TC_CI="" zsh "$COPY_SCRIPT" "$T/shz" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"run with bash"* ]] && echo 1 || echo 0)" "run_with_zsh_refuses_clearly ($out)"
  check . "$(snap "$T/shz")" "run_with_zsh_refuses_clearly: nothing written"
fi
if command -v dash >/dev/null 2>&1; then
  mkdir -p "$T/shd"; out=$(TC_STACK=nextjs TC_PART=base TC_CI="" dash "$COPY_SCRIPT" "$T/shd" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"run with bash"* ]] && echo 1 || echo 0)" "run_with_dash_refuses_clearly ($out)"
  check . "$(snap "$T/shd")" "run_with_dash_refuses_clearly: nothing written"
fi
# the project root must not be / or the home directory, by any spelling
out=$(TC_STACK=nextjs TC_PART=base TC_CI="" bash "$COPY_SCRIPT" / 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"filesystem root"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "root_target_refused ($out)"
mkdir -p "$T/fakehome/sub"; ln -s "$T/fakehome" "$T/homelink"
for spelling in "$T/fakehome" "$T/homelink" "$T/fakehome/sub/.."; do
  out=$(HOME="$T/fakehome" TC_STACK=nextjs TC_PART=base TC_CI="" bash "$COPY_SCRIPT" "$spelling" 2>&1); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"home directory"* ]] && echo 1 || echo 0)" "home_target_refused[$spelling] ($out)"
done
check 0 "$(find "$T/fakehome" -type f | wc -l | tr -d ' ')" "home_target_refused: nothing landed in the fake home"
# the tail's refusals say what they refuse
tgt="$T/tailwhat"; mkdir -p "$tgt"
out=$(TC_STACK=rails TC_PART=tail TC_CI="" bash "$COPY_SCRIPT" "$tgt" 2>&1)
check 1 "$([[ "$out" == "Refusing to append the tail: "* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "tail_refusal_names_the_action ($out)"
out=$(TC_STACK=nextjs TC_PART=tail TC_CI="" bash "$COPY_SCRIPT" "$tgt" 2>&1)
check 1 "$([[ "$out" == "Refusing to append the tail: "*"AGENTS.md does not exist"* ]] && echo 1 || echo 0)" "tail_refusal_without_agents_names_the_action ($out)"

#@pc-chunk
# ── TC_PART=leaf: a leaf's own template trees under skills/add and skills/migrate ──
lsk=$(alt_leaf ok); mkdir -p "$T/lf1"
out=$(leaf_run "$lsk" "$T/lf1"); ec=$?
check 0 "$ec" "leaf_copies_every_tree ($out)"
check 1 "$([[ -f "$T/lf1/src/zz/a.ts" && -f "$T/lf1/test/a.spec.ts" && -f "$T/lf1/.claude/skills/zz/SKILL.md" && ! -e "$T/lf1/.claude/skills/zz/SKILL.md.tmpl" ]] && echo 1 || echo 0)" "leaf_copies_every_tree: files landed, .tmpl stripped"
mkdir -p "$T/lf2"; out=$(leaf_run "$lsk" "$T/lf2" add/zz/leaf template-test); ec=$?
check 0 "$ec" "leaf_copies_one_tree ($out)"
check 1 "$([[ -f "$T/lf2/test/a.spec.ts" && ! -e "$T/lf2/src" ]] && echo 1 || echo 0)" "leaf_copies_one_tree: only the named tree"
out=$(leaf_run "$lsk" "$T/lf1"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"already exist"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "leaf_refuses_existing_path ($out)"
# shellcheck disable=SC2016  # the dollar sign is part of the bad value
for bad in "../../etc" "add/../migrate/x" "add//zz" "add/zz/leaf/" "add/z z/leaf" 'add/$x' "scaffold/shared" "standards/x" ""; do
  mkdir -p "$T/lf3"; out=$(leaf_run "$lsk" "$T/lf3" "$bad"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "leaf_refuses_leaf_value[$bad] ($out)"
done
check . "$(snap "$T/lf3")" "leaf_refuses_leaf_value: nothing written"
mkdir -p "$T/lf4"; out=$(leaf_run "$lsk" "$T/lf4" add/zz/missing); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"no leaf"* ]] && echo 1 || echo 0)" "leaf_refuses_a_missing_leaf ($out)"
for tr in "tmpl" "template/" "template-" "template-A" "../template" "template-x/y"; do
  out=$(leaf_run "$lsk" "$T/lf4" add/zz/leaf "$tr"); ec=$?
  check 1 "$([[ $ec -ne 0 && "$out" == *"unknown TC_TREE"* ]] && echo 1 || echo 0)" "leaf_refuses_tree_value[$tr] ($out)"
done
out=$(TC_PART=leaf TC_LEAF=add/zz/leaf TC_CI=github bash "$lsk/scaffold/shared/tc-copy.sh" "$T/lf4" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"TC_CI must stay empty"* ]] && echo 1 || echo 0)" "leaf_refuses_ci"
out=$(CI=true STACK=rails PART=bogus TC_PART=leaf TC_LEAF=add/zz/leaf bash "$lsk/scaffold/shared/tc-copy.sh" "$T/lf4" 2>&1); ec=$?
check 0 "$ec" "leaf_ignores_the_callers_env ($out)"
lsk=$(alt_leaf nomanifest); rm "$lsk/add/zz/leaf/template.manifest"; mkdir -p "$T/lf5"
out=$(leaf_run "$lsk" "$T/lf5"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"template.manifest is missing or empty"* ]] && echo 1 || echo 0)" "leaf_refuses_a_missing_manifest ($out)"
lsk=$(alt_leaf unlisted); printf 'x\n' > "$lsk/add/zz/leaf/template/src/zz/extra.ts"; mkdir -p "$T/lf6"
out=$(leaf_run "$lsk" "$T/lf6"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"extra.ts"* ]] && echo 1 || echo 0)" "leaf_refuses_an_unlisted_file ($out)"
check . "$(snap "$T/lf6")" "leaf_refuses_an_unlisted_file: nothing written"
lsk=$(alt_leaf symlink); ln -s /etc/hosts "$lsk/add/zz/leaf/template/src/zz/link"; mkdir -p "$T/lf7"
out=$(leaf_run "$lsk" "$T/lf7"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"symlink"* ]] && echo 1 || echo 0)" "leaf_refuses_a_symlink_in_a_tree ($out)"
lsk=$(alt_leaf notrees); rm -rf "$lsk/add/zz/leaf/template" "$lsk/add/zz/leaf/template-test"; mkdir -p "$T/lf8"
out=$(leaf_run "$lsk" "$T/lf8"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"no template tree"* ]] && echo 1 || echo 0)" "leaf_refuses_a_leaf_with_no_tree ($out)"
lsk=$(alt_leaf symleaf); mv "$lsk/add/zz/leaf" "$lsk/add/zz/real"; ln -s real "$lsk/add/zz/leaf"; mkdir -p "$T/lf9"
out=$(leaf_run "$lsk" "$T/lf9"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"symlink"* ]] && echo 1 || echo 0)" "leaf_refuses_a_symlinked_leaf_dir ($out)"
if command -v zsh >/dev/null 2>&1; then
  mkdir -p "$T/lf10"; out=$(zsh -c "TC_PART=leaf TC_LEAF=add/zz/leaf bash '$(alt_leaf zsh)/scaffold/shared/tc-copy.sh' '$T/lf10'" 2>&1); ec=$?
  check 0 "$ec" "leaf_runs_from_zsh ($out)"
fi
mkdir -p "$T/lf11"; out=$(cd "$T/lf11" && TC_PART=leaf TC_LEAF=add/zz/leaf bash "$lsk/scaffold/shared/tc-copy.sh" . 2>&1)
check 1 "$([[ "$out" == *"symlink"* || "$out" == *"STOP"* ]] && echo 1 || echo 0)" "leaf_relative_target_still_guarded"

#@pc-chunk
# ── dist_keeps_templates ─────────────────────────────────────────────────────
dist="$T/dist/agents-skills"
bash "$REPO_ROOT/scripts/build-agents-dist.sh" "$SK/.." "$dist" >/dev/null 2>&1
check 0 $? "dist_keeps_templates: build-agents-dist.sh runs"
check 1 "$([[ -x "$dist/scaffold/shared/tc-copy.sh" ]] && echo 1 || echo 0)" "dist_keeps_templates: the copy script keeps its exec bit"
mkdir -p "$T/dist-run"
out=$(TC_STACK=fastapi TC_PART=base TC_CI="" bash "$dist/scaffold/shared/tc-copy.sh" "$T/dist-run" 2>&1); ec=$?
check 0 "$ec" "dist_keeps_templates: the copy script runs from the dist layout ($out)"
check 1 "$([[ -f "$T/dist-run/lefthook.yml" && -x "$T/dist-run/.claude/hooks/session-context.sh" ]] && echo 1 || echo 0)" "dist_keeps_templates: the dist copy writes the base files"
python3 - "$SHARED" "$dist/scaffold/shared" > "$T/dist.diff" <<'PY'
import os, sys
src, dist = sys.argv[1:]
def listing(root):
    out = {}
    for tree in sorted(d for d in os.listdir(root) if d.startswith("template") and os.path.isdir(os.path.join(root, d))):
        for dp, _, fs in os.walk(os.path.join(root, tree)):
            for f in fs:
                full = os.path.join(dp, f)
                out[os.path.relpath(full, root)] = (os.stat(full).st_mode & 0o777, open(full, "rb").read())
    return out
a, b = (listing(src) if os.path.isdir(src) else {}), (listing(dist) if os.path.isdir(dist) else {})
if not a:
    print("EMPTY source templates")
for p in sorted(a):
    if p not in b:
        print("LOST", p)
    elif a[p][0] != b[p][0]:
        print("MODE", p, "%o" % a[p][0], "%o" % b[p][0])
    elif a[p][1] != b[p][1]:
        print("CONTENT", p)
for p in sorted(b):
    if p not in a:
        print("EXTRA", p)
if not os.path.isfile(os.path.join(dist, "template.manifest")):
    print("LOST template.manifest")
PY
check "" "$(cat "$T/dist.diff")" "dist_keeps_templates"
# the dist copy works the same way: copy from the dist skill dir
tgt="$T/dist-copy"; mkdir -p "$tgt"
# shellcheck disable=SC2030,SC2031  # the subshell keeps the dist skill dir out of the rest of the run
(SK="$dist/scaffold"; run_step0 "$tgt" ts) >/dev/null 2>&1
check 1 "$([[ -x "$tgt/.claude/hooks/session-context.sh" && -f "$tgt/.gitleaks.toml" ]] && echo 1 || echo 0)" "dist_keeps_templates: copy from the dist layout keeps dotfiles and exec bits"
# the registered skill set (top-level skills/*/SKILL.md) is the same in the dist, and the SKILL.md files
# the templates carry sit deeper, so a loader that reads one level never registers them
src_set=$(cd "$REPO_ROOT/skills" && find . -mindepth 2 -maxdepth 2 -name SKILL.md | LC_ALL=C sort | tr '\n' ' ')
dist_set=$(cd "$dist" && find . -mindepth 2 -maxdepth 2 -name SKILL.md | LC_ALL=C sort | tr '\n' ' ')
check "$src_set" "$dist_set" "dist_registered_skill_set: the top-level skills match the source"
check 1 "$([[ -n "$src_set" ]] && echo 1 || echo 0)" "dist_registered_skill_set: the source has registered skills"
tpl_skills=$(cd "$dist" && find . -name SKILL.md.tmpl -path '*/template*/*' | wc -l | tr -d ' ')
check 1 "$([[ "$tpl_skills" -ge 3 ]] && echo 1 || echo 0)" "dist_registered_skill_set: the template skills are in the dist as SKILL.md.tmpl ($tpl_skills)"
check "" "$(cd "$dist" && find . -name SKILL.md -path '*/template*/*')" "dist_registered_skill_set: no file named SKILL.md sits in a dist template tree"
# the stack trees and their manifest reach the dist too, with dotfiles, modes and bytes
python3 - "$NX" "$dist/scaffold/nextjs" > "$T/dist-nx.diff" <<'PY'
import os, sys
src, dist = sys.argv[1:]
def listing(root):
    out = {}
    for tree in ("template", "template-agents"):
        for dp, _, fs in os.walk(os.path.join(root, tree)):
            for f in fs:
                full = os.path.join(dp, f)
                out[os.path.relpath(full, root)] = (os.stat(full).st_mode & 0o777, open(full, "rb").read())
    return out
a, b = listing(src), (listing(dist) if os.path.isdir(dist) else {})
if not a:
    print("EMPTY source nextjs templates")
for p in sorted(a):
    if p not in b:
        print("LOST", p)
    elif a[p][0] != b[p][0]:
        print("MODE", p, "%o" % a[p][0], "%o" % b[p][0])
    elif a[p][1] != b[p][1]:
        print("CONTENT", p)
for p in sorted(b):
    if p not in a:
        print("EXTRA", p)
if not os.path.isfile(os.path.join(dist, "template.manifest")):
    print("LOST template.manifest")
PY
check "" "$(cat "$T/dist-nx.diff")" "dist_keeps_templates[nextjs]"
tgt="$T/dist-nx-copy"; mkdir -p "$tgt"
# shellcheck disable=SC2030  # the dist skill dir stays inside the subshell on purpose
(SK="$dist/scaffold"; run_stack "$tgt") >/dev/null 2>&1
check 1 "$([[ -f "$tgt/.gitignore" && -x "$tgt/docker-entrypoint.sh" && "$(count_files "$tgt")" == "$N_STACK" ]] && echo 1 || echo 0)" "dist_keeps_templates[nextjs]: the stack copy from the dist layout keeps dotfiles and exec bits"

#@pc-chunk
# ── fastapi stack trees ──────────────────────────────────────────────────────
dist="$T/dist/agents-skills"  # the dist build piece "dist_keeps_templates" makes, rebuilt here so this piece stands alone
# shellcheck disable=SC2031  # the dist skill dir is set in subshells elsewhere; this build reads the real SK
bash "$REPO_ROOT/scripts/build-agents-dist.sh" "$SK/.." "$dist" >/dev/null 2>&1
# Same trees, manifest and copy script as nextjs: <stack>/template (Step 1), template-agents (Step 6),
# template-tail (appended on request), with kit Step 0 run for PART=stack and PART=agents.
check 1 "$([[ "$FN_STACK" -gt 40 && "$FN_AGENTS" -eq 1 ]] && echo 1 || echo 0)" "fastapi trees are not empty (template $FN_STACK files, template-agents $FN_AGENTS)"
fadoc=$(cat "$FA/source-files.md")
# shellcheck disable=SC2016  # the backticks are literal text in the docs, not command substitution
check 1 "$([[ "$fadoc" == *'TC_STACK=fastapi TC_PART=stack bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$fadoc" == *'TC_STACK=fastapi TC_PART=base bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$fadoc" == *'TC_STACK=fastapi TC_PART=agents bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* ]] && echo 1 || echo 0)" "fastapi_docs_run_kit_step0_for_stack_base_and_agents"
check 0 "$(grep -cE "<<-? *['\"\\\\]?TC_GUARD" "$FA/source-files.md" || true)" "fastapi_docs_hold_no_second_guard"
check 0 "$(grep -c '^```' "$FA/source-files.md" | awk '{ print ($1 > 16) ? 1 : 0 }')" "fastapi_docs_hold_no_verbatim_file_fences: only the command fences and the @AGENTS.md text fence remain"
check 1 "$([[ ! -e "$FA/config-files.md" ]] && echo 1 || echo 0)" "fastapi_has_no_config_files_md"

# fastapi_manifest_matches_tree
check "" "$(stack_manifest_diff "$FA")" "fastapi_manifest_matches_tree"
sk=$(alt_fa mf-unlisted); printf 'x\n' > "$sk/fastapi/template/zz-unlisted.txt"
check 1 "$([[ "$(stack_manifest_diff "$sk/fastapi")" == *"UNLISTED template/zz-unlisted.txt"* ]] && echo 1 || echo 0)" "fastapi_manifest_matches_tree: an unlisted file is reported"
sk=$(alt_fa mf-ghost); printf 'template/ghost.txt 644 - -\n' >> "$sk/fastapi/template.manifest"
check 1 "$([[ "$(stack_manifest_diff "$sk/fastapi")" == *"MISSING template/ghost.txt"* ]] && echo 1 || echo 0)" "fastapi_manifest_matches_tree: a listed file without a file is reported"
sk=$(alt_fa mf-empty); rm -rf "$sk/fastapi/template" "$sk/fastapi/template-agents"
check 1 "$([[ "$(stack_manifest_diff "$sk/fastapi")" == *"EMPTYTREE"* ]] && echo 1 || echo 0)" "fastapi_manifest_matches_tree: an empty tree is reported"
sk=$(alt_fa mf-ph); python3 -c 'import sys; p=sys.argv[1]; t=open(p).read(); open(p,"w").write(t.replace("__TC_PROJECT_TITLE__","__TC_OTHER_NAME__"))' "$sk/fastapi/template-agents/AGENTS.md"
check 1 "$([[ "$(stack_manifest_diff "$sk/fastapi")" == *"PLACEHOLDERS template-agents/AGENTS.md"* ]] && echo 1 || echo 0)" "fastapi_manifest_matches_tree: an undeclared placeholder is reported"
sk=$(alt_fa mf-mode); chmod 755 "$sk/fastapi/template/.gitignore"
check 1 "$([[ "$(stack_manifest_diff "$sk/fastapi")" == *"MODE template/.gitignore"* ]] && echo 1 || echo 0)" "fastapi_manifest_matches_tree: a mode that differs from the manifest is reported"

# placeholders_only_in_small_files, fastapi
check "" "$(big_placeholders "$FA/template" "$FA/template-agents" "$SHARED"/template*)" "placeholders_only_in_small_files: fastapi with every shared tree"
sk=$(alt_fa big-ph); python3 -c 'import sys; open(sys.argv[1],"a").write("# __TC_PROJECT_TITLE__\n"+"x"*5000+"\n")' "$sk/fastapi/template/pyproject.toml"
check 1 "$([[ "$(big_placeholders "$sk/fastapi/template")" == "BIG pyproject.toml"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files[fastapi]: a placeholder in a file over 4 KB is reported"
sk=$(alt_fa many-ph); for f in .gitignore .dockerignore .env.example pyproject.toml pyrightconfig.json requirements-dev.txt; do printf '__TC_X__\n' >> "$sk/fastapi/template/$f"; done
check 1 "$([[ "$(big_placeholders "$sk/fastapi/template")" == *"TOOMANY"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files[fastapi]: more than 5 placeholder files is reported"

# no_leftover_placeholders, fastapi
tgt="$T/fa-nlp"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" py); out2=$(run_ci "$tgt" py github); out3=$(fa_stack "$tgt"); out4=$(fa_agents "$tgt"); out4+=$(run_part "$tgt" fastapi late)
check 1 "$([[ $(count_files "$tgt") -gt $((FN_STACK + FN_AGENTS)) ]] && echo 1 || echo 0)" "no_leftover_placeholders[fastapi]: the kit, CI and stack trees all copied ($out $out2 $out3 $out4)"
before=$(grep -rln '__TC_' "$tgt" | sed "s|^$tgt/||" | LC_ALL=C sort | tr '\n' ' ')
check "AGENTS.md docs/CONSTITUTION.md " "$before" "no_leftover_placeholders[fastapi]: the placeholders are present before the substitution"
substitute_placeholders "$tgt" "$REPO_ROOT/tests/golden/placeholders.env"
check "" "$(grep -rn '__TC_' "$tgt" || true)" "no_leftover_placeholders[fastapi]: nothing is left after the substitution"
check 1 "$([[ "$(grep -c '^# AGENTS.md — \[Project Name\]$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "no_leftover_placeholders[fastapi]: the value landed where the golden holds it"
declared=$(grep -v '^#' "$FA/template.manifest" | awk '$3 != "-" { print $3 }' | tr ',' '\n' | sed 's/^__TC_//; s/__$//' | LC_ALL=C sort -u)
check "" "$(comm -23 <(printf '%s\n' "$declared") <(printf '%s\n' "$valued"))" "no_leftover_placeholders[fastapi]: every declared placeholder has a value in placeholders.env"

# copy_keeps_dotfiles[fastapi]
tgt="$T/fa-copy"; mkdir -p "$tgt"
out=$(fa_stack "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[fastapi]: stack copy exits 0 ($out)"
missing=""
for p in .dockerignore .env.example .gitignore Dockerfile docker-entrypoint.sh pyproject.toml pyrightconfig.json requirements-dev.txt src/.env.default src/main.py src/core/security_headers.py src/api/routers/example.py test/conftest.py test/test_api/test_health.py .claude/skills/api-verify/SKILL.md; do
  [[ -f "$tgt/$p" ]] || missing+=" $p"
done
check "" "$missing" "copy_keeps_dotfiles[fastapi]: dotfiles and nested files arrived"
check 1 "$([[ -x "$tgt/docker-entrypoint.sh" && "$(modeof "$tgt/docker-entrypoint.sh")" == 755 ]] && echo 1 || echo 0)" "template_sh_executable[fastapi]: docker-entrypoint.sh keeps its exec bit"
check 1 "$([[ ! -e "$tgt/.claude/skills/api-verify/SKILL.md.tmpl" ]] && echo 1 || echo 0)" "copy_keeps_dotfiles[fastapi]: the skill is copied without the .tmpl suffix"
stray=""
for p in template template-agents template-tail template.manifest fastapi ci; do [[ -e "$tgt/$p" ]] && stray+=" $p"; done
check "" "$stray" "copy_keeps_dotfiles[fastapi]: no stray directory or manifest in the target"
check "$FN_STACK" "$(count_files "$tgt")" "copy_keeps_dotfiles[fastapi]: exactly the template tree was written"
check 1 "$([[ ! -e "$tgt/AGENTS.md" && ! -e "$tgt/requirements.txt" ]] && echo 1 || echo 0)" "copy_keeps_dotfiles[fastapi]: AGENTS.md waits for the second copy and requirements.txt is not copied"
out=$(fa_agents "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[fastapi]: agents copy exits 0 ($out)"
check "$((FN_STACK + 1))" "$(count_files "$tgt")" "copy_keeps_dotfiles[fastapi]: the agents copy wrote one file"
check 1 "$([[ -f "$tgt/AGENTS.md" ]] && cmp -s "$tgt/AGENTS.md" "$FA/template-agents/AGENTS.md" && echo 1 || echo 0)" "copy_keeps_dotfiles[fastapi]: AGENTS.md is the template byte for byte"
tgt="$T/fa-both"; mkdir -p "$tgt"
out=$(fa_stack "$tgt"); ec=$?; out2=$(run_step0 "$tgt" py); ec2=$?; out3=$(run_ci "$tgt" py github); ec3=$?
check 000 "$ec$ec2$ec3" "copy_keeps_dotfiles[fastapi]: stack copy, Step 0 and the CI copy all exit 0 ($out $out2 $out3)"
tgt="$T/fa-both2"; mkdir -p "$tgt"
out=$(run_step0 "$tgt" py); ec=$?; out2=$(fa_stack "$tgt"); ec2=$?
check 00 "$ec$ec2" "copy_keeps_dotfiles[fastapi]: Step 0 then the stack copy exit 0 ($out $out2)"

# the fastapi stack copy refuses and writes nothing
tgt="$T/fa-refuse"; mkdir -p "$tgt/src"; printf 'mine\n' > "$tgt/src/main.py"; printf 'mine\n' > "$tgt/Dockerfile"
before=$(snap "$tgt")
out=$(fa_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"src/main.py"* && "$out" == *"Dockerfile"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "fastapi_stack_copy_refuses_existing_file: nonzero, names every clashing path, ends with the stop line ($out)"
check mine "$(cat "$tgt/src/main.py")" "fastapi_stack_copy_refuses_existing_file: existing file untouched"
check "$before" "$(snap "$tgt")" "fastapi_stack_copy_refuses_existing_file: nothing written"
tgt="$T/fa-tmpl-clash"; mkdir -p "$tgt/.claude/skills/api-verify"; printf 'mine\n' > "$tgt/.claude/skills/api-verify/SKILL.md"
before=$(snap "$tgt")
out=$(fa_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".claude/skills/api-verify/SKILL.md (exists)"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "fastapi_stack_copy_refuses_existing_tmpl_target: nonzero and names SKILL.md (exists) ($out)"
check "$before" "$(snap "$tgt")" "fastapi_stack_copy_refuses_existing_tmpl_target: nothing written"
tgt="$T/fa-refuse-agents"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/AGENTS.md"
out=$(fa_agents "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"AGENTS.md"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "fastapi_agents_copy_refuses_existing_file: nonzero and names AGENTS.md ($out)"
check mine "$(cat "$tgt/AGENTS.md")" "fastapi_agents_copy_refuses_existing_file: existing AGENTS.md untouched"
sk=$(alt_fa unlisted); printf 'x\n' > "$sk/fastapi/template/zz-unlisted.txt"; mkdir -p "$T/fa-m1"
refuses_nx fastapi_stack_copy_refuses_unlisted_file "$sk" "$STACK_SNIPPET" "$T/fa-m1" fastapi
sk=$(alt_fa ghost); printf 'template/zz-ghost.txt 644 - -\n' >> "$sk/fastapi/template.manifest"; mkdir -p "$T/fa-m2"
refuses_nx fastapi_stack_copy_refuses_ghost_manifest_row "$sk" "$STACK_SNIPPET" "$T/fa-m2" fastapi
mkdir -p "$T/fa-l1" "$T/fa-l1-real"; ln -s "$T/fa-l1-real" "$T/fa-l1/src"
refuses_nx fastapi_stack_copy_refuses_symlink_parent "${SHARED%/shared}" "$STACK_SNIPPET" "$T/fa-l1" fastapi
check . "$(snap "$T/fa-l1-real")" "fastapi_stack_copy_refuses_symlink_parent: nothing written through the link"
refuses_raw fastapi_stack_ci_must_stay_empty "$(mkdir -p "$T/fa-v1" && render_sc "$STACK_SNIPPET" "$T/fa-v1" fastapi github)" "CI must stay empty"

# validate-scaffold-configs.sh checks the fastapi template files
if command -v jq >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  out=$(vsc ':')
  check 1 "$([[ "$out" == *"ok    skills/scaffold/fastapi/template/src/core/uvicorn_log_config.json"* && "$out" == *"ok    skills/scaffold/fastapi/template/pyrightconfig.json"* && "$out" == *"EXIT=0" ]] && echo 1 || echo 0)" "validate_configs_checks_fastapi_template_files: json files are validated ($out)"
  out=$(vsc "printf '{' >> skills/scaffold/fastapi/template/pyrightconfig.json")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/fastapi/template/pyrightconfig.json"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_fastapi_template_json ($out)"
  out=$(vsc "mv skills/scaffold/fastapi/template skills/scaffold/fastapi/template-moved")
  check 1 "$([[ "$out" == *"fastapi  — template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_when_anchor_deleted[fastapi]: a renamed template/ tree fails while its manifest exists ($out)"
  out=$(vsc "find skills/scaffold/fastapi/template -name '*.json' -delete")
  check 1 "$([[ "$out" == *"fastapi  — template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_empty_match[fastapi]: a template/ tree with no JSON file ($out)"
fi

# dist_keeps_templates[fastapi]
python3 - "$FA" "$dist/scaffold/fastapi" > "$T/dist-fa.diff" <<'PY'
import os, sys
src, dist = sys.argv[1:]
def listing(root):
    out = {}
    for tree in ("template", "template-agents", "template-tail"):
        for dp, _, fs in os.walk(os.path.join(root, tree)):
            for f in fs:
                full = os.path.join(dp, f)
                out[os.path.relpath(full, root)] = (os.stat(full).st_mode & 0o777, open(full, "rb").read())
    return out
a, b = listing(src), (listing(dist) if os.path.isdir(dist) else {})
if not a:
    print("EMPTY source fastapi templates")
for p in sorted(a):
    if p not in b:
        print("LOST", p)
    elif a[p][0] != b[p][0]:
        print("MODE", p, "%o" % a[p][0], "%o" % b[p][0])
    elif a[p][1] != b[p][1]:
        print("CONTENT", p)
for p in sorted(b):
    if p not in a:
        print("EXTRA", p)
if not os.path.isfile(os.path.join(dist, "template.manifest")):
    print("LOST template.manifest")
PY
check "" "$(cat "$T/dist-fa.diff")" "dist_keeps_templates[fastapi]"
tgt="$T/dist-fa-copy"; mkdir -p "$tgt"
# shellcheck disable=SC2030  # the dist skill dir stays inside the subshell on purpose
(SK="$dist/scaffold"; fa_stack "$tgt") >/dev/null 2>&1
check 1 "$([[ -f "$tgt/.gitignore" && -x "$tgt/docker-entrypoint.sh" && "$(count_files "$tgt")" == "$FN_STACK" ]] && echo 1 || echo 0)" "dist_keeps_templates[fastapi]: the stack copy from the dist layout keeps dotfiles and exec bits"

#@pc-chunk
# ── nestjs stack trees ───────────────────────────────────────────────────────
dist="$T/dist/agents-skills"  # the dist build piece "dist_keeps_templates" makes, rebuilt here so this piece stands alone
# shellcheck disable=SC2031  # the dist skill dir is set in subshells elsewhere; this build reads the real SK
bash "$REPO_ROOT/scripts/build-agents-dist.sh" "$SK/.." "$dist" >/dev/null 2>&1
# Same copy and the same checks as the nextjs trees: kit Step 0's guard run with PART=stack and PART=agents.
nsdoc=$(cat "$NS/source-files.md")
# shellcheck disable=SC2016  # the backticks are literal text in the docs, not command substitution
check 1 "$([[ "$nsdoc" == *'TC_STACK=nestjs TC_PART=stack bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$nsdoc" == *'TC_STACK=nestjs TC_PART=base bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* && "$nsdoc" == *'TC_STACK=nestjs TC_PART=agents bash "<skill-dir>/shared/tc-copy.sh" "<target>"'* ]] && echo 1 || echo 0)" "nestjs_docs_run_kit_step0_for_stack_base_and_agents"
check 0 "$(grep -cE "<<-? *['\"\\\\]?TC_GUARD" "$NS/source-files.md" || true)" "nestjs_docs_hold_no_second_guard"
check 0 "$(grep -c '^```' "$NS/source-files.md" | awk '{ print ($1 > 16) ? 1 : 0 }')" "nestjs_docs_hold_no_verbatim_file_fences: only the command fences and the @AGENTS.md text fence remain"
check 1 "$([[ ! -e "$NS/config-files.md" ]] && echo 1 || echo 0)" "nestjs_has_no_config_files_md"
check 1 "$([[ "$NS_STACK" -gt 30 && "$NS_AGENTS" -eq 1 ]] && echo 1 || echo 0)" "nestjs stack trees are not empty (template $NS_STACK files, template-agents $NS_AGENTS)"
# alt_ns <name> — a writable skill dir with an empty shared/ and a copy of the nestjs trees; echoes it.

# nestjs_manifest_matches_tree
check "" "$(stack_manifest_diff "$NS")" "nestjs_manifest_matches_tree"
sk=$(alt_ns mf-unlisted); printf 'x\n' > "$sk/nestjs/template/zz-unlisted.txt"
check 1 "$([[ "$(stack_manifest_diff "$sk/nestjs")" == *"UNLISTED template/zz-unlisted.txt"* ]] && echo 1 || echo 0)" "nestjs_manifest_matches_tree: an unlisted file is reported"
sk=$(alt_ns mf-ghost); printf 'template/ghost.txt 644 - -\n' >> "$sk/nestjs/template.manifest"
check 1 "$([[ "$(stack_manifest_diff "$sk/nestjs")" == *"MISSING template/ghost.txt"* ]] && echo 1 || echo 0)" "nestjs_manifest_matches_tree: a listed file without a file is reported"
sk=$(alt_ns mf-empty); rm -rf "$sk/nestjs/template" "$sk/nestjs/template-agents"
check 1 "$([[ "$(stack_manifest_diff "$sk/nestjs")" == *"EMPTYTREE"* ]] && echo 1 || echo 0)" "nestjs_manifest_matches_tree: an empty tree is reported"
sk=$(alt_ns mf-ph); python3 -c 'import sys; p=sys.argv[1]; t=open(p).read(); open(p,"w").write(t.replace("__TC_PROJECT_NAME__","__TC_OTHER_NAME__"))' "$sk/nestjs/template/package.json"
check 1 "$([[ "$(stack_manifest_diff "$sk/nestjs")" == *"PLACEHOLDERS template/package.json"* ]] && echo 1 || echo 0)" "nestjs_manifest_matches_tree: an undeclared placeholder is reported"
sk=$(alt_ns mf-mode); chmod 644 "$sk/nestjs/template/docker-entrypoint.sh"
check 1 "$([[ "$(stack_manifest_diff "$sk/nestjs")" == *"MODE template/docker-entrypoint.sh"* ]] && echo 1 || echo 0)" "nestjs_manifest_matches_tree: a script that lost its exec bit is reported"

# placeholders_only_in_small_files, for nestjs
check "" "$(big_placeholders "$NS/template" "$NS/template-agents" "$SHARED"/template*)" "placeholders_only_in_small_files: nestjs with every shared tree"
sk=$(alt_ns big-ph); python3 -c 'import sys; open(sys.argv[1],"a").write("// __TC_PROJECT_NAME__\n"+"x"*5000+"\n")' "$sk/nestjs/template/vitest.config.mts"
check 1 "$([[ "$(big_placeholders "$sk/nestjs/template")" == "BIG vitest.config.mts"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: a placeholder in a nestjs file over 4 KB is reported"
sk=$(alt_ns many-ph); for f in .npmrc .prettierrc .gitignore .dockerignore .env.example tsconfig.json; do printf '__TC_X__\n' >> "$sk/nestjs/template/$f"; done
check 1 "$([[ "$(big_placeholders "$sk/nestjs/template")" == *"TOOMANY"* ]] && echo 1 || echo 0)" "placeholders_only_in_small_files: more than 5 nestjs placeholder files is reported"

# no_leftover_placeholders, for nestjs
tgt="$T/nslp"; mkdir -p "$tgt"
out=$(run_part "$tgt" nestjs base); out2=$(run_part "$tgt" nestjs ci github); out3=$(run_ns_stack "$tgt"); out4=$(run_ns_agents "$tgt"); out4+=$(run_part "$tgt" nestjs late)
check 1 "$([[ $(count_files "$tgt") -gt $((NS_STACK + NS_AGENTS)) ]] && echo 1 || echo 0)" "no_leftover_placeholders[nestjs]: the kit, stack and agents trees all copied ($out $out2 $out3 $out4)"
before=$(grep -rln '__TC_' "$tgt" | sed "s|^$tgt/||" | LC_ALL=C sort | tr '\n' ' ')
check "AGENTS.md docs/CONSTITUTION.md package.json " "$before" "no_leftover_placeholders[nestjs]: the placeholders are present before the substitution"
substitute_placeholders "$tgt" "$REPO_ROOT/tests/golden/placeholders.env"
check "" "$(grep -rn '__TC_' "$tgt" || true)" "no_leftover_placeholders[nestjs]: nothing is left after the substitution"
check 1 "$([[ "$(grep -c '"name": "PROJECT_NAME_PLACEHOLDER"' "$tgt/package.json")" == 1 && "$(grep -c '^# AGENTS.md — \[Project Name\]$' "$tgt/AGENTS.md")" == 1 ]] && echo 1 || echo 0)" "no_leftover_placeholders[nestjs]: the values landed where the golden holds them"
declared=$(grep -v '^#' "$NS/template.manifest" | awk '$3 != "-" { print $3 }' | tr ',' '\n' | sed 's/^__TC_//; s/__$//' | LC_ALL=C sort -u)
check "" "$(comm -23 <(printf '%s\n' "$declared") <(printf '%s\n' "$valued"))" "no_leftover_placeholders[nestjs]: every declared placeholder has a value in placeholders.env"

# copy_keeps_dotfiles, for nestjs
tgt="$T/ns-copy"; mkdir -p "$tgt"
out=$(run_ns_stack "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[nestjs]: stack copy exits 0 ($out)"
missing=""
for p in .dockerignore .env.example .gitignore .npmrc .prettierignore .prettierrc docker-entrypoint.sh package.json src/main.ts src/config/setups/security.setup.ts test/app.e2e-spec.ts .claude/skills/nest-verify/SKILL.md; do
  [[ -f "$tgt/$p" ]] || missing+=" $p"
done
check "" "$missing" "copy_keeps_dotfiles[nestjs]: dotfiles and nested files arrived"
check 1 "$([[ -x "$tgt/docker-entrypoint.sh" && "$(modeof "$tgt/docker-entrypoint.sh")" == 755 ]] && echo 1 || echo 0)" "template_sh_executable[nestjs]: docker-entrypoint.sh keeps its exec bit"
check "$NS_STACK" "$(count_files "$tgt")" "copy_keeps_dotfiles[nestjs]: exactly the template tree was written"
check 1 "$([[ ! -e "$tgt/AGENTS.md" && ! -e "$tgt/.claude/skills/nest-verify/SKILL.md.tmpl" ]] && echo 1 || echo 0)" "copy_keeps_dotfiles[nestjs]: AGENTS.md waits and the .tmpl suffix is dropped"
out=$(run_ns_agents "$tgt"); ec=$?
check 0 "$ec" "copy_keeps_dotfiles[nestjs]: agents copy exits 0 ($out)"
check 1 "$([[ -f "$tgt/AGENTS.md" ]] && cmp -s "$tgt/AGENTS.md" "$NS/template-agents/AGENTS.md" && echo 1 || echo 0)" "copy_keeps_dotfiles[nestjs]: AGENTS.md is the template byte for byte"
tgt="$T/ns-both"; mkdir -p "$tgt"
out=$(run_part "$tgt" nestjs base); ec=$?; out2=$(run_ns_stack "$tgt"); ec2=$?
check 00 "$ec$ec2" "copy_keeps_dotfiles[nestjs]: Step 0 then the stack copy exit 0 ($out $out2)"

# the stack copy refuses and writes nothing
tgt="$T/ns-refuse"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/package.json"
before=$(snap "$tgt")
out=$(run_ns_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"package.json"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "nestjs_stack_copy_refuses_existing_file: nonzero, names the clash, ends with the stop line ($out)"
check "$before" "$(snap "$tgt")" "nestjs_stack_copy_refuses_existing_file: nothing written"
tgt="$T/ns-tmpl-clash"; mkdir -p "$tgt/.claude/skills/nest-verify"; printf 'mine\n' > "$tgt/.claude/skills/nest-verify/SKILL.md"
before=$(snap "$tgt")
out=$(run_ns_stack "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *".claude/skills/nest-verify/SKILL.md (exists)"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "nestjs_stack_copy_refuses_existing_tmpl_target: nonzero and names SKILL.md (exists) ($out)"
check "$before" "$(snap "$tgt")" "nestjs_stack_copy_refuses_existing_tmpl_target: nothing written"
tgt="$T/ns-refuse-agents"; mkdir -p "$tgt"; printf 'mine\n' > "$tgt/AGENTS.md"
out=$(run_ns_agents "$tgt"); ec=$?
check 1 "$([[ $ec -ne 0 && "$out" == *"AGENTS.md"* && "$out" == *"$STOPLINE"* ]] && echo 1 || echo 0)" "nestjs_agents_copy_refuses_existing_file: nonzero and names AGENTS.md ($out)"
sk=$(alt_ns unlisted); printf 'x\n' > "$sk/nestjs/template/zz-unlisted.txt"; mkdir -p "$T/ns-m1"
refuses_nx nestjs_stack_copy_refuses_file_missing_from_manifest "$sk" "$STACK_SNIPPET" "$T/ns-m1" nestjs
sk=$(alt_ns notree); rm -rf "$sk/nestjs/template"; mkdir -p "$T/ns-m2"
refuses_nx nestjs_stack_copy_refuses_missing_tree "$sk" "$STACK_SNIPPET" "$T/ns-m2" nestjs
sk=$(alt_ns noagents); rm -rf "$sk/nestjs/template-agents"; mkdir -p "$T/ns-m3"
refuses_nx nestjs_agents_copy_refuses_missing_tree "$sk" "$AGENTS_SNIPPET" "$T/ns-m3" nestjs
mkdir -p "$T/ns-l1" "$T/ns-l1-real"; ln -s "$T/ns-l1-real" "$T/ns-l1/src"
refuses_nx nestjs_stack_copy_refuses_symlink_parent "$REPO_ROOT/skills/scaffold" "$STACK_SNIPPET" "$T/ns-l1" nestjs
check . "$(snap "$T/ns-l1-real")" "nestjs_stack_copy_refuses_symlink_parent: nothing written through the link"
mkdir -p "$T/ns-l2/src" "$T/ns-l2-real"; ln -s "$T/ns-l2-real" "$T/ns-l2/src/modules"
refuses_nx nestjs_stack_copy_refuses_nested_symlink_parent "$REPO_ROOT/skills/scaffold" "$STACK_SNIPPET" "$T/ns-l2" nestjs
check . "$(snap "$T/ns-l2-real")" "nestjs_stack_copy_refuses_nested_symlink_parent: nothing written through the link"
mkdir -p "$T/ns-v1" "$T/ns-v2"
refuses_raw nestjs_stack_ci_must_stay_empty "$(render_sc "$STACK_SNIPPET" "$T/ns-v1" nestjs github)" "CI must stay empty"
refuses_raw nestjs_agents_ci_must_stay_empty "$(render_sc "$AGENTS_SNIPPET" "$T/ns-v2" nestjs azure)" "CI must stay empty"
check ". ." "$(snap "$T/ns-v1") $(snap "$T/ns-v2")" "nestjs_ci_must_stay_empty: nothing copied"
tgt="$T/ns-modes"; mkdir -p "$tgt"; run_ns_stack "$tgt" >/dev/null; run_ns_agents "$tgt" >/dev/null
bad=""
while read -r p m _; do
  case "$p" in template/*) f=${p#template/} ;; template-agents/*) f=${p#template-agents/} ;; *) continue ;; esac
  f=${f%.tmpl}
  [[ "$(modeof "$tgt/$f")" == "$m" ]] || bad+=" $f"
done < <(grep -v '^#' "$NS/template.manifest")
check "" "$bad" "nestjs_stack_copy_yields_manifest_modes"

# validate-scaffold-configs.sh checks the nestjs template files
if command -v jq >/dev/null 2>&1 && command -v node >/dev/null 2>&1; then
  out=$(vsc ':')
  check 1 "$([[ "$out" == *"ok    skills/scaffold/nestjs/template/package.json"* && "$out" == *"ok    skills/scaffold/nestjs/template/eslint.config.mjs"* && "$out" == *"ok    skills/scaffold/nestjs/template/nest-cli.json"* && "$out" == *"EXIT=0" ]] && echo 1 || echo 0)" "validate_configs_checks_nestjs_template_files: json and mjs files are validated ($out)"
  out=$(vsc "printf '{' >> skills/scaffold/nestjs/template/package.json")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/nestjs/template/package.json"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_nestjs_template_json ($out)"
  out=$(vsc "printf 'const = ;\\n' >> skills/scaffold/nestjs/template/eslint.config.mjs")
  check 1 "$([[ "$out" == *"FAIL  skills/scaffold/nestjs/template/eslint.config.mjs"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_invalid_nestjs_template_mjs ($out)"
  out=$(vsc "mv skills/scaffold/nestjs/template skills/scaffold/nestjs/template-moved")
  check 1 "$([[ "$out" == *"skills/scaffold/nestjs  — template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_when_nestjs_anchor_deleted: a renamed template/ tree fails while its manifest exists ($out)"
  out=$(vsc "find skills/scaffold/nestjs/template \\( -name '*.json' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' \\) -delete")
  check 1 "$([[ "$out" == *"skills/scaffold/nestjs  — template.manifest exists but template/ holds no JSON or JS file"* && "$out" == *"EXIT=1" ]] && echo 1 || echo 0)" "validate_configs_fails_on_empty_match: a nestjs template/ tree with no JSON or JS file ($out)"
fi

# dist_keeps_templates, for nestjs
python3 - "$NS" "$dist/scaffold/nestjs" > "$T/dist-ns.diff" <<'PY'
import os, sys
src, dist = sys.argv[1:]
def listing(root):
    out = {}
    for tree in ("template", "template-agents", "template-tail"):
        for dp, _, fs in os.walk(os.path.join(root, tree)):
            for f in fs:
                full = os.path.join(dp, f)
                out[os.path.relpath(full, root)] = (os.stat(full).st_mode & 0o777, open(full, "rb").read())
    return out
a, b = listing(src), (listing(dist) if os.path.isdir(dist) else {})
if not a:
    print("EMPTY source nestjs templates")
for p in sorted(a):
    if p not in b:
        print("LOST", p)
    elif a[p][0] != b[p][0]:
        print("MODE", p, "%o" % a[p][0], "%o" % b[p][0])
    elif a[p][1] != b[p][1]:
        print("CONTENT", p)
for p in sorted(b):
    if p not in a:
        print("EXTRA", p)
if not os.path.isfile(os.path.join(dist, "template.manifest")):
    print("LOST template.manifest")
PY
check "" "$(cat "$T/dist-ns.diff")" "dist_keeps_templates[nestjs]"
tgt="$T/dist-ns-copy"; mkdir -p "$tgt"
(SK="$dist/scaffold"; run_ns_stack "$tgt") >/dev/null 2>&1
check 1 "$([[ -f "$tgt/.gitignore" && -x "$tgt/docker-entrypoint.sh" && "$(count_files "$tgt")" == "$NS_STACK" ]] && echo 1 || echo 0)" "dist_keeps_templates[nestjs]: the stack copy from the dist layout keeps dotfiles and exec bits"

#@pc-chunk-serial
# The two timed sections below (the 5 s stdin bound, the 2 s-apart cap payloads) run alone, after the other pieces end, so a busy pool cannot trip their time bounds.
# --- bounded stdin: every seeded hook reads its payload with a bound, so a hook started without a writer exits instead of hanging ---
# Threat model: the guards (block-no-verify, protect-files) stay fail-closed when the payload is late or cut short, the redaction hook never passes a payload it could not read in full as if redacted, and every other hook exits quietly. Valid input behaves as before.
# Probes: stdin held open with no writer; stdin closed (empty, and fd 0 closed with <&-); /dev/null; a payload holding a raw NUL; a non-empty payload that does not parse; invalid UTF-8 sent to redaction; a payload over 1 MiB; a payload in two chunks 1 s apart; the same guard decisions on a small and a big payload.
HSB="$T/hook-stdin-bound"
mkdir -p "$HSB/proj"
# A scaffold merges the shared and the stack hook dirs, so the hooks run from a merged copy here: the libs sit in the shared tree.
for s in py ts; do mkdir -p "$HSB/hk-$s"; cp "$REPO_ROOT"/skills/scaffold/shared/template/.claude/hooks/* "$REPO_ROOT/skills/scaffold/shared/template-$s/.claude/hooks/"* "$HSB/hk-$s/"; done
cat > "$HSB/drv.py" <<'PY'
import hashlib, json, os, subprocess, sys, tempfile, threading, time
root, work = sys.argv[1], sys.argv[2]
sh = f"{root}/skills/scaffold/shared"
red = f"{root}/skills/add/redaction/hook-python/template/.claude/hooks/redact_sensitive_output.py"
proj = f"{work}/proj"
PAD = "x" * (1 << 20)
H = {}
for s, d in (("py", "template-py"), ("ts", "template-ts")):
    for n, p in {
        "block-no-verify": {"tool_input": {"command": "git commit --no-verify -m x"}, "cwd": proj},
        "block-no-verify+allow": {"tool_input": {"command": "git status"}, "cwd": proj},
        "protect-files": {"tool_input": {"file_path": ".env"}},
        "protect-files+allow": {"tool_input": {"file_path": "src/a.py"}},
        "post-edit-comment-check": {"tool_input": {"file_path": "a.txt"}},
        "stop-checks": {"stop_hook_active": True},
    }.items():
        H[f"{s}/{n}"] = (["bash", f"{work}/hk-{s}/{n.split('+')[0]}.sh"], p, proj)
for n, p in {"session-context": {"source": "compact"}, "skill-usage-log": {"tool_input": {"skill": "demo"}}}.items():
    H[f"shared/{n}"] = (["bash", f"{work}/hk-ts/{n}.sh"], p, proj)
def redproj(tag):
    d = f"{work}/red-{tag}"
    os.makedirs(f"{d}/.claude", exist_ok=True)
    json.dump({"cidrs": ["192.168.1.0/24"]}, open(f"{d}/.claude/redaction-config.json", "w"))
    return d
def pad(p):
    p = json.loads(json.dumps(p))
    if "tool_response" in p:
        p["tool_response"] = PAD + " " + p["tool_response"]
    else:
        p["pad"] = PAD
    return p
res, jobs = {}, []
def run(name, probe, cmd, feed, cwd):
    t = time.time()
    env = dict(os.environ, CLAUDE_PROJECT_DIR=cwd)
    with tempfile.TemporaryFile() as fo, tempfile.TemporaryFile() as fe:
        pr = subprocess.Popen(cmd, stdin=subprocess.DEVNULL if feed is None else subprocess.PIPE, stdout=fo, stderr=fe, env=env, cwd=cwd)
        def w():
            if feed is None:
                return
            try:
                for delay, chunk in feed:
                    if delay is None:
                        return
                    time.sleep(delay); pr.stdin.write(chunk); pr.stdin.flush()
                pr.stdin.close()
            except (BrokenPipeError, ValueError):
                pass
        th = threading.Thread(target=w); th.start()
        try:
            rc = pr.wait(timeout=40)
        except subprocess.TimeoutExpired:
            pr.kill(); pr.wait(); rc = "HUNG"
        th.join(); fo.seek(0)
        out = fo.read()
    res[(name, probe)] = (rc, time.time() - t, hashlib.sha256(out).hexdigest()[:12], b"192.168.1.5" in out, b"no complete hook input" in out)
allp = dict(H)
allp["redact"] = (["python3", red], {"tool_response": "host 192.168.1.5 up"}, None)
for name, (cmd, p, cwd) in allp.items():
    raw = json.dumps(p).encode(); big = json.dumps(pad(p)).encode(); half = len(raw) // 2
    mk = (lambda probe: redproj(probe)) if name == "redact" else (lambda probe: cwd)
    exact = {}
    for size in (65536, 65537):
        q = json.loads(json.dumps(p)); q["pad"] = ""
        q["pad"] = "x" * (size - len(json.dumps(q).encode())); exact[size] = json.dumps(q).encode()
        assert len(exact[size]) == size
    for probe, feed in (("held", [(None, b"")]), ("exact65536", [(0, exact[65536])]), ("exact65537", [(0, exact[65537])]), ("empty", []), ("devnull", None), ("closed", None), ("small", [(0, raw)]), ("big", [(0, big)]), ("slow", [(0, raw[:half]), (1, raw[half:])]), ("nul", [(0, raw[:half] + b"\0" + raw[half:])]), ("bad", [(0, b'{"tool_input": {"file_path": ')])):
        c = ["bash", "-c", 'exec "$@" <&-', "_"] + cmd if probe == "closed" else cmd
        jobs.append(threading.Thread(target=run, args=(name, probe, c, feed, mk(probe))))
    if name == "redact":
        jobs.append(threading.Thread(target=run, args=(name, "badutf8", cmd, [(0, b'{"tool_response": "host 192.168.1.5 \xff up"}')], mk("badutf8"))))
for t in jobs: t.start()
for t in jobs: t.join()
for (n, p), (rc, el, h, leak, msg) in sorted(res.items()):
    print(n, p, rc, round(el, 1), h, int(leak), int(msg))
PY
python3 "$HSB/drv.py" "$REPO_ROOT" "$HSB" > "$HSB/res.txt" 2>&1
# hsb <name> <probe> <field 3..7>: rc, seconds, stdout hash, leaked-ip flag, no-input-message flag
while IFS= read -r name; do
  case "$name" in
    */block-no-verify | */block-no-verify+allow) held_rc=2 ;;
    */protect-files | */protect-files+allow) held_rc=2 ;;
    *) held_rc=0 ;;
  esac
  if [ "$held_rc" != skip ]; then
    check "$held_rc" "$(hsb "$name" held 3)" "hook_stdin_bound[$name]: stdin held open with no writer ends with the expected status, not a hang"
    check 1 "$(awk -v n="$(hsb "$name" held 4)" 'BEGIN { print (n >= 4.5 && n <= 8) ? 1 : 0 }')" "hook_stdin_bound[$name]: the held-open hook exits within the 5 s bound plus 2 s"
  fi
  for probe in empty devnull closed; do
    check 0 "$(hsb "$name" $probe 3)" "hook_stdin_bound[$name]: stdin $probe behaves as before (no writer, no hang)"
  done
  case "$name" in
    */block-no-verify | */protect-files) want_valid=2 ;;
    *) want_valid=0 ;;
  esac
  [[ "$name" == "redact" ]] || check "$want_valid" "$(hsb "$name" small 3)" "hook_stdin_bound[$name]: a valid small payload keeps its decision"
  for probe in big slow exact65536 exact65537; do
    check "$(hsb "$name" small 3)" "$(hsb "$name" $probe 3)" "hook_stdin_bound[$name]: the $probe payload gets the same status as the small one"
    [[ "$name" == "redact" ]] || check "$(hsb "$name" small 5)" "$(hsb "$name" $probe 5)" "hook_stdin_bound[$name]: the $probe payload gets the same output as the small one"
  done
done < <(awk '{print $1}' "$HSB/res.txt" | sort -u)
check 1 "$(hsb redact held 7)" "hook_stdin_bound[redact]: a payload that never arrives is reported, not silently passed"
check 1 "$(hsb redact closed 7)" "hook_stdin_bound[redact]: a closed fd 0 is reported as no input, not a crash"
check 0 "$(hsb redact closed 3)" "hook_stdin_bound[redact]: a closed fd 0 exits 0"
check 0 "$(hsb redact badutf8 3)" "hook_stdin_bound[redact]: invalid UTF-8 input does not crash the hook"
check 0 "$(hsb redact badutf8 6)" "hook_stdin_bound[redact]: invalid UTF-8 input is still masked, the real address is not in the output"
check 0 "$(hsb redact nul 6)" "hook_stdin_bound[redact]: a NUL payload leaks nothing"
for name in py/block-no-verify py/block-no-verify+allow ts/block-no-verify ts/block-no-verify+allow; do
  check 2 "$(hsb "$name" nul 3)" "hook_stdin_bound[$name]: a payload holding a raw NUL is refused"
done
for name in py/protect-files py/protect-files+allow ts/protect-files ts/protect-files+allow; do
  check 2 "$(hsb "$name" bad 3)" "hook_stdin_bound[$name]: a non-empty payload that does not parse is refused"
done
for name in py/post-edit-comment-check py/stop-checks ts/post-edit-comment-check ts/stop-checks shared/session-context shared/skill-usage-log; do
  check 0 "$(hsb "$name" nul 3)" "hook_stdin_bound[$name]: a payload holding a raw NUL exits quietly"
done
for probe in small big slow exact65536 exact65537; do
  check 0 "$(hsb redact $probe 6)" "hook_stdin_bound[redact]: the $probe payload is masked, the real address is not in the output"
done
check 1 "$(hsb redact small 5 | grep -c .)" "hook_stdin_bound[redact]: the small payload produced a result row"
for name in py/block-no-verify+allow ts/block-no-verify+allow py/protect-files+allow ts/protect-files+allow; do
  check 0 "$(hsb "$name" big 3)" "hook_stdin_bound[$name]: a benign big payload is still allowed"
done
check 0 "$(grep -c HUNG "$HSB/res.txt")" "hook_stdin_bound: no probe hung"

# --- guards fail closed without their parser, and on the total input cap ---
# Threat model: a guard must never fail open. A missing or crashing node or python3 must block, not wave the write through; a payload that keeps arriving past the cap must block, not pass.
# Probes: each protect-files run with an empty PATH (no node, no python3) on a payload it would block and on one it would allow; empty input with no parser still exits 0;
# a valid payload sent as four 64 KiB chunks 2 s apart is blocked with TC_HOOK_INPUT_CAP_S=3 and still judged as before with an out-of-range value (600: the 60 s default holds).
GFC="$T/guard-fail-closed"
mkdir -p "$GFC/nobin" "$GFC/proj"
for s in py ts; do
  mkdir -p "$GFC/hk-$s"; cp "$REPO_ROOT"/skills/scaffold/shared/template/.claude/hooks/* "$REPO_ROOT/skills/scaffold/shared/template-$s/.claude/hooks/"* "$GFC/hk-$s/"
  stk=nextjs; [ "$s" = py ] && stk=fastapi
  for hk in protect-files block-no-verify post-edit-comment-check lib-json stop-checks; do bash "$REPO_ROOT/skills/scaffold/shared/strip-stack-blocks.sh" "$stk" "$REPO_ROOT/skills/scaffold/shared/template/.claude/hooks/$hk.sh" > "$GFC/hk-$s/$hk.sh"; done
done
for s in py ts; do
  for pv in ".env" "src/a.py"; do
    out=$(printf '{"tool_input": {"file_path": "%s"}}' "$pv" | env PATH="$GFC/nobin" CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/protect-files.sh" 2>&1); rc=$?
    check 2 "$rc" "guard_fail_closed[$s/protect-files]: no parser on PATH, a write to $pv is blocked"
    check 1 "$(if grep -qF 'the parser is missing or failed' <<< "$out"; then echo 1; else echo 0; fi)" "guard_fail_closed[$s/protect-files]: no parser on PATH, the block for $pv names the parser"
  done
  printf '' | env PATH="$GFC/nobin" CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/protect-files.sh" >/dev/null 2>&1
  check 0 "$?" "guard_fail_closed[$s/protect-files]: empty input with no parser on PATH still exits 0"
done
python3 -I - "$GFC" <<'GFCPY'
import json, sys
d = sys.argv[1]
for name, p in (("protect-files", {"tool_input": {"file_path": "src/a.py"}}), ("block-no-verify", {"tool_input": {"command": "git status"}, "cwd": d + "/proj"})):
    q = dict(p, pad=""); n = 4 * 65536
    q["pad"] = "x" * (n - len(json.dumps(q).encode())); b = json.dumps(q).encode()
    assert len(b) == n
    for i in range(4):
        open(f"{d}/{name}.{i}", "wb").write(b[i * 65536:(i + 1) * 65536])
GFCPY
slow_hooks="block-no-verify protect-files" # both guards read stdin through the bounded loop
for s in py ts; do for h in $slow_hooks; do for c in 3 600; do gfc_slow "$s" "$h" "$c" & done; done; done
wait
for s in py ts; do
  for h in $slow_hooks; do
    read -r rc el msg <"$GFC/res.$s.$h.3"
    check 2 "$rc" "guard_fail_closed[$s/$h]: a payload still arriving past TC_HOOK_INPUT_CAP_S=3 is blocked"
    check 1 "$msg" "guard_fail_closed[$s/$h]: the cap block names the cap of 3 s"
    check 1 "$(if [ "$el" -lt 8 ]; then echo 1; else echo 0; fi)" "guard_fail_closed[$s/$h]: the cap block comes promptly, under 8 s (took ${el}s)"
    read -r rc el msg <"$GFC/res.$s.$h.600"
    check 0 "$rc" "guard_fail_closed[$s/$h]: TC_HOOK_INPUT_CAP_S=600 is out of range, the 60 s default holds and the benign payload is allowed"
  done
done

#@pc-chunk
# the guard fixtures the timed piece builds (without its timed runs), rebuilt here so this piece stands alone
GFC="$T/guard-fail-closed"
mkdir -p "$GFC/nobin" "$GFC/proj"
for s in py ts; do
  mkdir -p "$GFC/hk-$s"; cp "$REPO_ROOT"/skills/scaffold/shared/template/.claude/hooks/* "$REPO_ROOT/skills/scaffold/shared/template-$s/.claude/hooks/"* "$GFC/hk-$s/"
  stk=nextjs; [ "$s" = py ] && stk=fastapi
  for hk in protect-files block-no-verify post-edit-comment-check lib-json stop-checks; do bash "$REPO_ROOT/skills/scaffold/shared/strip-stack-blocks.sh" "$stk" "$REPO_ROOT/skills/scaffold/shared/template/.claude/hooks/$hk.sh" > "$GFC/hk-$s/$hk.sh"; done
done
# --- the shared libs: a missing or unsourceable lib, and the decisions the libs carry, still fail closed ---
# Threat model: the guards must not fail open when a helper lib is deleted or unreadable; the advisory hooks stay quiet; the stop hooks do not loop.
# Probes: each guard with a lib deleted (block and no-fail-open); protect-files still blocks an .env write; block-no-verify still blocks git commit --no-verify; invalid JSON, empty and over-cap input keep their old results.
# The stop hook keeps a block count in the git dir of its project: probe it in a throwaway repository with a clean count each run.
git init -q "$GFC/stopproj"
stop_probe() { # <hook> <stdin> <err file> [count]: clean count, or the given one; sets the exit code in $?
  rm -rf "$GFC/stopproj/.git/tc-stop-count" "$GFC/stopproj/.git/tc-stop-budget"
  if [ -n "${4:-}" ]; then printf -- '- %s\n' "$4" > "$GFC/stopproj/.git/tc-stop-count"; fi
  printf '%s' "$2" | env CLAUDE_PROJECT_DIR="$GFC/stopproj" "$BASH" "$1" >/dev/null 2>"$3"
}
for s in py ts; do
  for lib in lib-stdin.sh lib-json.sh; do
    rm -rf "$GFC/nolib"; mkdir -p "$GFC/nolib"; cp "$GFC/hk-$s/"* "$GFC/nolib/"; rm "$GFC/nolib/$lib"
    printf '{"tool_input": {"file_path": "src/a.py"}}' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/nolib/protect-files.sh" >/dev/null 2>&1
    check 2 "$?" "guard_fail_closed[$s/protect-files]: $lib deleted, a benign write is blocked"
    printf '{"tool_input": {"command": "git status"}}' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/nolib/block-no-verify.sh" >/dev/null 2>&1
    check 2 "$?" "guard_fail_closed[$s/block-no-verify]: $lib deleted, a benign command is blocked"
    stop_probe "$GFC/nolib/stop-checks.sh" '{"stop_hook_active": true}' "$GFC/nolib.err" 3
    check "0 yes" "$? $(grep -q '^UNVERIFIED:' "$GFC/nolib.err" && echo yes || echo no)" "guard_fail_closed[$s/stop-checks]: $lib deleted, a re-entry payload with the budget spent ends UNVERIFIED, never a silent pass"
    stop_probe "$GFC/nolib/stop-checks.sh" '{}' /dev/null
    check 2 "$?" "guard_fail_closed[$s/stop-checks]: $lib deleted, a first stop is blocked"
  done
  for lib in lib-stdin.sh lib-json.sh; do
    rm -rf "$GFC/emptylib"; mkdir -p "$GFC/emptylib"; cp "$GFC/hk-$s/"* "$GFC/emptylib/"; : > "$GFC/emptylib/$lib"
    printf '{"tool_input": {"file_path": "src/a.py"}}' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/emptylib/protect-files.sh" >/dev/null 2>&1
    check 2 "$?" "lib_probe[$s/protect-files]: $lib emptied, a benign write is blocked"
    printf '{"tool_input": {"command": "git status"}}' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/emptylib/block-no-verify.sh" >/dev/null 2>&1
    check 2 "$?" "lib_probe[$s/block-no-verify]: $lib emptied, a benign command is blocked"
    stop_probe "$GFC/emptylib/stop-checks.sh" '{}' /dev/null
    check 2 "$?" "lib_probe[$s/stop-checks]: $lib emptied, a first stop is blocked"
    stop_probe "$GFC/emptylib/stop-checks.sh" '{"stop_hook_active": true}' "$GFC/emptylib.err" 3
    check "0 yes" "$? $(grep -q '^UNVERIFIED:' "$GFC/emptylib.err" && echo yes || echo no)" "lib_probe[$s/stop-checks]: $lib emptied, a re-entry payload with the budget spent ends UNVERIFIED, never a silent pass"
  done
  printf '{"tool_input": {"file_path": ".env"}}' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/protect-files.sh" >/dev/null 2>&1
  check 2 "$?" "lib_probe[$s/protect-files]: an .env write is still blocked"
  printf '{"tool_input": {"command": "git commit --no-verify -m x"}, "cwd": "%s"}' "$GFC/proj" | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/block-no-verify.sh" >/dev/null 2>&1
  check 2 "$?" "lib_probe[$s/block-no-verify]: git commit --no-verify is still blocked"
  printf '{"tool_input": {"command": ' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/block-no-verify.sh" >/dev/null 2>&1
  check 0 "$?" "lib_probe[$s/block-no-verify]: invalid JSON keeps passing as before"
  printf '{"tool_input": {"file_path": ' | env CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/protect-files.sh" >/dev/null 2>&1
  check 2 "$?" "lib_probe[$s/protect-files]: invalid JSON is still blocked"
  printf '{"tool_input": {"command": "git status"}}' | env PATH="$GFC/nobin" CLAUDE_PROJECT_DIR="$GFC/proj" "$BASH" "$GFC/hk-$s/block-no-verify.sh" >/dev/null 2>&1
  check 2 "$?" "guard_fail_closed[$s/block-no-verify]: no parser on PATH, a benign command is blocked"
done

# --- per-stack gate and CI shape: each copy carries only the checks its stack runs ---
# Threat model: a copy that keeps a marker line, a no-op gate step or a missing gate row misleads the CI and the harness; a harness.json without its stack must not drop a gate silently.
# Probes: (a) no tc-only or tc-end line in any copy; (b) the exact contract and importlinter steps, rows and hooks per stack; (c) an unclosed marker stops tc-copy with nothing written; (d) a nextjs project with a planted export-openapi helper passes with stack and fails without it.
for st in nestjs nextjs vite-react fastapi; do
  d="$T/r6b-$st"; rm -rf "$d"
  r6b_copy "$st" "$d"; ec=$?
  check 0 "$ec" "r6b_shape[$st]: the copy completes"
  check "" "$(grep -rlE '^[[:space:]]*#[[:space:]]*tc-(only|end)' "$d" 2>/dev/null)" "r6b_shape[$st]: no tc-only or tc-end line in the copy"
done
# (b) each stack's exact steps, rows and hooks
got="$(r6b_n "$(ci_of "$T/r6b-nestjs")" 'API contract') $(r6b_n "$(ci_of "$T/r6b-nestjs")" 'Build for the contract gate') $(r6b_n "$(ci_of "$T/r6b-nestjs")" 'Import layers') $(r6b_n "$T/r6b-nestjs/lefthook.yml" '    contract:') $(r6b_n "$T/r6b-nestjs/lefthook.yml" 'importlinter:')"
check "1 1 0 1 0" "$got" "r6b_steps[nestjs]: contract step and build step present, no Import layers step; lefthook has contract and no importlinter"
got="$(r6b_n "$(ci_of "$T/r6b-nextjs")" 'API contract') $(r6b_n "$(ci_of "$T/r6b-nextjs")" 'Build for the contract gate') $(r6b_n "$(ci_of "$T/r6b-nextjs")" 'Import layers') $(r6b_n "$T/r6b-nextjs/lefthook.yml" '    contract:') $(r6b_n "$T/r6b-nextjs/lefthook.yml" 'importlinter:')"
check "0 0 0 0 0" "$got" "r6b_steps[nextjs]: no contract, build or Import layers step; lefthook has neither contract nor importlinter"
got="$(r6b_n "$(ci_of "$T/r6b-vite-react")" 'API contract') $(r6b_n "$(ci_of "$T/r6b-vite-react")" 'Build for the contract gate') $(r6b_n "$(ci_of "$T/r6b-vite-react")" 'Import layers') $(r6b_n "$T/r6b-vite-react/lefthook.yml" '    contract:') $(r6b_n "$T/r6b-vite-react/lefthook.yml" 'importlinter:')"
check "0 0 0 0 0" "$got" "r6b_steps[vite-react]: no contract, build or Import layers step; lefthook has neither contract nor importlinter"
got="$(r6b_n "$(ci_of "$T/r6b-fastapi")" 'ci-gates.sh contract') $(r6b_n "$(ci_of "$T/r6b-fastapi")" 'ci-gates.sh importlinter') $(r6b_n "$T/r6b-fastapi/.claude/gates.txt" 'importlinter|scripts/check-import-layers.sh|ci-gates.sh importlinter') $(r6b_n "$T/r6b-fastapi/.claude/gates.txt" 'contract|scripts/check-contract.sh|ci-gates.sh contract')"
check "1 1 1 1" "$got" "r6b_steps[fastapi]: contract and importlinter CI steps run, gates.txt keeps both real rows"
got="$(r6b_n "$T/r6b-nextjs/.claude/gates.txt" 'contract|-|-') $(r6b_n "$T/r6b-nextjs/.claude/gates.txt" 'importlinter|-|-') $(r6b_n "$T/r6b-nestjs/.claude/gates.txt" 'importlinter|-|-')"
check "1 1 1" "$got" "r6b_steps: nextjs gates.txt marks contract and importlinter as not needed; nestjs marks importlinter as not needed"
# the dead-code gate: every stack runs it in CI and pre-push, and only the stack that uses a tool ships its config
for st in nestjs nextjs vite-react fastapi; do
  got="$(r6b_n "$(ci_of "$T/r6b-$st")" 'ci-gates.sh deadcode') $(r6b_n "$T/r6b-$st/lefthook.yml" '    dead-code:') $(r6b_n "$T/r6b-$st/.claude/gates.txt" 'deadcode|scripts/check-dead-code.sh|ci-gates.sh deadcode')"
  check "1 1 1" "$got" "r6b_deadcode[$st]: one CI step, one lefthook job and the real gates.txt row"
  check "1" "$([[ -x "$T/r6b-$st/scripts/check-dead-code.sh" ]] && echo 1 || echo 0)" "r6b_deadcode[$st]: the gate script is copied and executable"
  if [[ "$st" == fastapi ]]; then
    check "0 1" "$([[ -e "$T/r6b-$st/knip.jsonc" ]] && echo 1 || echo 0) $(r6b_n "$T/r6b-$st/pyproject.toml" '[tool.vulture]')" "r6b_deadcode[$st]: no knip.jsonc, the vulture config is in pyproject.toml"
  else
    check "1 0" "$([[ -f "$T/r6b-$st/knip.jsonc" ]] && echo 1 || echo 0) $([[ -e "$T/r6b-$st/pyproject.toml" ]] && echo 1 || echo 0)" "r6b_deadcode[$st]: knip.jsonc is copied and there is no vulture config"
  fi
done
# (c) an unclosed marker in the copied tree stops tc-copy before any file is written
alt="$T/r6b-unclosed"; rm -rf "$alt"; mkdir -p "$alt"; cp -Rp "$SHARED" "$alt/shared"
printf '%s\n' '# tc-only: nestjs' >> "$alt/shared/template/.claude/gates.txt"
tgt="$T/r6b-unclosed-tgt"; rm -rf "$tgt"; mkdir -p "$tgt"
out=$(TC_STACK=nestjs TC_PART=base bash "$alt/shared/tc-copy.sh" "$tgt" 2>&1); ec=$?
check 1 "$([[ $ec -ne 0 ]] && echo 1 || echo 0)" "r6b_unclosed: tc-copy exits non-zero on an unclosed marker ($out)"
check "" "$(ls -A "$tgt")" "r6b_unclosed: the target holds no file"
# (d) a planted export-openapi helper in a nextjs project: the contract need comes from the stack, so a nextjs project does not need it, whether the stack is recorded or read from next.config.*
d="$T/r6b-d"; rm -rf "$d"; r6b_copy nextjs "$d"; ec=$?
check 0 "$ec" "r6b_stack_need: nextjs copy completes for the stack probe"
git -C "$d" init -q -b main && mkdir -p "$d/scripts" && printf '%s\n' '// planted helper' > "$d/scripts/export-openapi.mjs" && git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: scaffold" >/dev/null 2>&1
vh=$(cd "$d" && bash .claude/verify-harness.sh 2>&1); ec=$?
check 0 "$ec" "r6b_stack_need: nextjs with stack passes with a planted export-openapi helper ($vh)"
python3 -c 'import json, sys; p = sys.argv[1]; j = json.load(open(p)); j.pop("stack", None); json.dump(j, open(p, "w"), indent=2)' "$d/.claude/harness.json"
git -C "$d" add -A && git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: drop stack" >/dev/null 2>&1
vh=$(cd "$d" && bash .claude/verify-harness.sh 2>&1); ec=$?
check 0 "$ec" "r6b_stack_need: without a recorded stack, next.config.* gives nextjs, so the planted helper is not needed ($vh)"
# (e) a marker-like line that is not an exact open or close must stop tc-copy, never reach the target through plain cp
r6b_bad stray_end 'tc-end with no open tc-only block' template/.claude/verify-harness.sh '# tc-end'
r6b_bad trailing_end 'malformed tc marker' template/.claude/verify-harness.sh '# tc-only: nestjs' 'N' '# tc-end' '# tc-end trailing'
r6b_bad open_spacing 'malformed tc marker' template/.claude/verify-harness.sh '#tc-only:nestjs' 'N' '# tc-end'
r6b_bad close_spacing 'malformed tc marker' template/.claude/verify-harness.sh '# tc-only: nestjs' 'N' '#  tc-end'
r6b_bad open_no_colon 'malformed tc marker' template/.claude/verify-harness.sh '# tc-only nestjs' 'N' '# tc-end'
r6b_bad close_tab 'malformed tc marker' template/.claude/verify-harness.sh '# tc-only: nestjs' 'N' "$(printf '#\ttc-end')"
r6b_bad open_trailing_space 'malformed tc marker' template/.claude/verify-harness.sh '# tc-only: nestjs ' 'N' '# tc-end'

#@pc-footer
pc_child_end test-template-copy "$PASS" "$FAIL"
