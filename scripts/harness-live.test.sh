#!/usr/bin/env bash
# Behavioural test for skills/migrate/general/harness-live.sh.
# Seeds a fixture project from the real template trees, with fake lefthook and gitleaks binaries.
set -u
HERE=${PC_SCRIPT_DIR:-$(cd "$(dirname "$0")" && pwd)}
ROOT=$(cd "$HERE/.." && pwd)
# shellcheck source=scripts/parallel-cases.sh
source "$HERE/parallel-cases.sh" || { echo "harness-live.test: scripts/parallel-cases.sh missing" >&2; exit 2; }
PC_COUNT_LABEL=harness-live.test
pc_chunked  # cuts this file at its #@pc-chunk markers and runs the pieces side by side
SCRIPT="$ROOT/skills/migrate/general/harness-live.sh"
SH="$ROOT/skills/scaffold/shared"
T=$(mktemp -d "${TMPDIR:-/tmp}/livetest.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }

# oneline.py: rewrites harness.json in the one-line entry shape tc-copy.sh writes, the only shape the seeded readers (and the complexity check) accept.
mkdir -p "$T/py"
cat >"$T/py/oneline.py" <<'PYMOD'
def dump(j, path):
    ents = ",\n".join('    "%s": { "origin_hash": "%s", "path": "%s" }' % (k, v["origin_hash"], v["path"]) for k, v in j["seeded_files"].items())
    open(path, "w").write('{\n  "stack": "nestjs",\n  "seeded_files": {\n%s\n  }\n}\n' % ents)
PYMOD
export PYTHONPATH="$T/py"
mkdir -p "$T/bin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
mkdir -p "$T/nodebin" && ln -s "$(command -v node)" "$T/nodebin/node"
NODEDIR="$T/nodebin"
LIVEPATH="$T/bin:$NODEDIR:/usr/bin:/bin"

# seed <dir>: a fully seeded, wired project
seed() {
  local d=$1
  mkdir -p "$d/.claude/hooks" "$d/.lefthook" "$d/.github/workflows" "$d/scripts"
  cp "$SH/template/scripts/gate-ratchet.sh" "$d/scripts/gate-ratchet.sh"
  cp -p "$SH"/template/scripts/* "$SH"/template-ts/scripts/* "$SH"/template-py/scripts/* "$d/scripts/"
  cp "$SH"/template/.claude/allowed-licences.txt "$SH"/template/.claude/release-age-exclude.txt "$SH"/template/.claude/licence-exceptions.txt "$SH"/template/.claude/change-size-exclude.txt "$SH"/template/.claude/bundle-budget.txt "$d/.claude/"
  mkdir -p "$d/.claude/agents"
  cp "$SH/template/.claude/review-checklist.txt" "$SH/template-ts/.claude/review-checklist-stack.txt" "$d/.claude/"
  cp "$SH/template/.claude/agents/code-reviewer.md" "$d/.claude/agents/"
  cp -p "$SH"/template/.claude/hooks/* "$SH"/template-ts/.claude/hooks/* "$d/.claude/hooks/"
  # The shared hooks carry tc-only blocks: write them as a nestjs project gets them.
  for hk in protect-files block-no-verify post-edit-comment-check lib-json stop-checks; do bash "$SH/strip-stack-blocks.sh" nestjs "$SH/template/.claude/hooks/$hk.sh" > "$d/.claude/hooks/$hk.sh"; done
  cp -p "$SH"/template/.claude/ci-gates.sh "$SH"/template/.claude/verify-harness.sh "$d/.claude/"
  # The seeded gate files as a nestjs project gets them: tc-only blocks resolved for that stack (tc-copy writes the same bytes).
  bash "$SH/strip-stack-blocks.sh" nestjs "$SH/template/.claude/gates.txt" > "$d/.claude/gates.txt"
  cp "$SH/template-settings-ts/.claude/settings.json" "$d/.claude/settings.json"
  bash "$SH/strip-stack-blocks.sh" nestjs "$SH/template-ts/lefthook.yml" > "$d/lefthook.yml"
  cp "$SH/template/.gitleaks.toml" "$d/.gitleaks.toml"
  bash "$SH/strip-stack-blocks.sh" nestjs "$SH/template-ci/github-ts/.github/workflows/ci.yml" > "$d/.github/workflows/ci.yml"
  # manifest of the enforcement layer, hashed from the seeded files
  (cd "$d" && python3 - <<'MAN'
import hashlib, json, os
paths = [os.path.join(r, f) for r, _, fs in os.walk(".claude/hooks") for f in fs]
paths += [os.path.join("scripts", f) for f in os.listdir("scripts")]
paths += [".claude/allowed-licences.txt", ".claude/release-age-exclude.txt", ".claude/licence-exceptions.txt", ".claude/change-size-exclude.txt", ".claude/bundle-budget.txt"]
paths += [".claude/review-checklist.txt", ".claude/review-checklist-stack.txt", ".claude/agents/code-reviewer.md"]
paths += [".claude/ci-gates.sh", ".claude/gates.txt", ".claude/verify-harness.sh", ".claude/settings.json", "lefthook.yml", ".gitleaks.toml", ".github/workflows/ci.yml"]
seeded = {p: {"path": p, "origin_hash": hashlib.sha256(open(p, "rb").read()).hexdigest()} for p in sorted(paths)}
# one entry per line, the shape the scaffold writes and seeded-files.sh reads
rows = ",\n".join('    %s: { "origin_hash": "%s", "path": %s }' % (json.dumps(k), v["origin_hash"], json.dumps(k)) for k, v in seeded.items())
open(".claude/harness.json", "w").write('{\n  "stack": "nestjs",\n  "seeded_files": {\n' + rows + '\n  }\n}\n')
open(".claude/seeded-paths.txt", "w").write("\n".join(sorted(seeded)) + "\n")  # the scaffold writes this list; the complexity check reads it to tell seeded helpers from project code
MAN
  )
  (cd "$d" && git init -q && printf '#!/bin/sh\nlefthook run pre-commit\n' >.git/hooks/pre-commit \
    && printf '#!/bin/sh\nlefthook run commit-msg\n' >.git/hooks/commit-msg && printf '#!/bin/sh\nlefthook run pre-push\n' >.git/hooks/pre-push \
    && chmod +x .git/hooks/pre-commit .git/hooks/commit-msg .git/hooks/pre-push \
    && git add -A && git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q --no-verify -m seeded)
}
run() { PATH="$LIVEPATH" bash "$SCRIPT" "$1" 2>&1; }
# cx_stub <dir> ts|py: stands in for an INSTALL of eslint or ruff, which these fixtures do not have. Its verdict is fixed (the probe is always refused), so it keeps unrelated gates' controls green and proves nothing about a config; the cx1 pair below swaps the verdict to test only that the live check reports the item, and the real verdict is tested with the real tools in the real-tool complexity test.
cx_stub() {
  if [ "$2" = ts ]; then
    mkdir -p "$1/node_modules/eslint"; printf 'export default [];\n' >"$1/eslint.config.mjs"
    printf 'class ESLint { async isPathIgnored() { return false; } async lintText() { return [{ messages: [{ ruleId: "sonarjs/cognitive-complexity", severity: 2, line: 99999 }] }]; } }\nmodule.exports = { ESLint };\n' >"$1/node_modules/eslint/index.js"
  else
    mkdir -p "$1/.venv/bin"
    cat >"$1/.venv/bin/ruff" <<'STUB'
#!/bin/sh
case "$*" in *--show-files*) for a in "$@"; do case "$a" in -*|check) ;; *) echo "$PWD/$a" ;; esac; done; exit 0 ;; esac
cat >/dev/null
echo '[{"code": "C901", "location": {"row": 99999}}]'
STUB
    chmod +x "$1/.venv/bin/ruff"
  fi
}

# tpl_pkg <stack> <dir>: package.json with the check and test:ci scripts and the coverage provider of the stack's real template.
tpl_pkg() {
  node -e 'const t=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));const d=t.devDependencies||{},a=t.dependencies||{},sig={nextjs:"next","vite-react":"vite",nestjs:"@nestjs/core"}[process.argv[2]];const o={name:"x",scripts:{check:t.scripts.check,"test:ci":t.scripts["test:ci"]},devDependencies:{vitest:d.vitest,"@vitest/coverage-v8":d["@vitest/coverage-v8"]}};o.devDependencies[sig]=a[sig]||d[sig];process.stdout.write(JSON.stringify(o,null,2)+"\n")' "$SH/../$1/template/package.json" "$1" >"$2/package.json"
}
# set_pkg <dir> <script-name|drop-dep|opt-dep|bom|no-scripts> [value]: edits one part of the package.json written by tpl_pkg.
set_pkg() {
  node -e 'const f=process.argv[1]+"/package.json";const p=JSON.parse(require("fs").readFileSync(f,"utf8"));const k=process.argv[2];if(k==="drop-dep")delete p.devDependencies["@vitest/coverage-v8"];else if(k==="opt-dep"){p.optionalDependencies={"@vitest/coverage-v8":p.devDependencies["@vitest/coverage-v8"]};delete p.devDependencies["@vitest/coverage-v8"]}else if(k==="bom"){require("fs").writeFileSync(f,"\uFEFF"+JSON.stringify(p,null,2)+"\n");process.exit(0)}else if(k==="no-scripts")delete p.scripts;else if(k==="no-tests"){delete p.scripts["test:ci"];delete p.devDependencies.vitest;delete p.devDependencies["@vitest/coverage-v8"]}else p.scripts[k]=process.argv[3];require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")' "$1" "$2" "${3:-}"
}


# helpers of the gitleaks and lefthook-shape cases, shared by every piece
gl_variant() { # gl_variant <dir> <replacement run line> <jobs: 1 or 0>
  seed "$1"; python3 - "$1/lefthook.yml" "$2" "$3" <<'PY7'
import re, sys
p, run, jobs = sys.argv[1], sys.argv[2], sys.argv[3] == "1"
s = open(p).read()
s = re.sub(r"(?m)^(      run: )if command -v gitleaks.*$", lambda m: m.group(1) + run, s, count=1)
if jobs:
    s = re.sub(r"(?m)^  commands:\n", "  jobs:\n", s)
    s = re.sub(r"(?m)^    ([A-Za-z0-9_-]+):\n", r"    - name: \1\n", s)
open(p, "w").write(s)
PY7
  # the edited lefthook.yml is the new seeded origin
  (cd "$1" && python3 - <<'RH'
import hashlib, json
m = json.load(open(".claude/harness.json"))
m["seeded_files"]["lefthook.yml"]["origin_hash"] = hashlib.sha256(open("lefthook.yml", "rb").read()).hexdigest()
import oneline
oneline.dump(m, ".claude/harness.json")
RH
  )
}
gl_ok() { gl_variant "$T/$1" "$2" "${3:-0}"; out=$(run "$T/$1"); check "gitleaks form passes: $2 jobs=${3:-0}" 0 $?; }
gl_no() { gl_variant "$T/$1" "$2" "${3:-0}"; out=$(run "$T/$1"); check "gitleaks form fails: $2 jobs=${3:-0}" 1 $?; contains "non-scanning gitleaks named: $2" "FAIL lefthook.yml gitleaks" "$out"; }
gl_mixed() { gl_variant "$T/$1" "$2" 0; out=$(run "$T/$1"); check "gitleaks line not alone fails: $2" 1 $?; contains "only-command message: $2" "the gitleaks command must be the only command in the run line" "$out"; }
gl_mixed_j() { gl_variant "$T/$1" "$2" "$3"; out=$(run "$T/$1"); check "gitleaks line not alone fails: $2 jobs=$3" 1 $?; contains "only-command message: $2 jobs=$3" "the gitleaks command must be the only command in the run line" "$out"; }
gl_msg() { gl_variant "$T/$1" "$2" 0; out=$(run "$T/$1"); check "fails: $2" 1 $?; contains "message for: $2" "$3" "$out"; }
gl_rehash() { (cd "$1" && python3 - <<'RH8'
import hashlib, json
m = json.load(open(".claude/harness.json"))
for f in ("lefthook.yml", ".claude/gates.txt"):
    m["seeded_files"][f]["origin_hash"] = hashlib.sha256(open(f, "rb").read()).hexdigest()
import oneline
oneline.dump(m, ".claude/harness.json")
RH8
  ); }
gl_raw() {
  seed "$T/$1"; printf '%s%s' "$2" $'pre-push:\n  commands:\n    p:\n      run: true\n' >"$T/$1/lefthook.yml"; awk -F'|' 'NF >= 3 { print $1 "|-|-" }' "$T/$1/.claude/gates.txt" >"$T/$1/.claude/gates.new" && mv "$T/$1/.claude/gates.new" "$T/$1/.claude/gates.txt"; gl_rehash "$T/$1"
  out=$(run "$T/$1"); check "raw $1 exit" "$3" $?
  [ -z "$4" ] || contains "raw $1 message" "$4" "$out"
}
gl_hook() { gl_raw "$1" $'pre-commit:\n'"$2"$'\n  commands:\n    sec:\n      run: gitleaks git --staged\n' "$3" "$4"; }
#@pc-preamble-end
bash "$SCRIPT" >/dev/null 2>&1; check "no arguments exits 2" 2 $?
bash "$SCRIPT" "$T/nope" >/dev/null 2>&1; check "missing directory exits 2" 2 $?
# an unseeded project fails on every group
mkdir -p "$T/bare" && (cd "$T/bare" && git init -q)
out=$(run "$T/bare"); check "unseeded project exits 1" 1 $?
contains "unseeded: settings missing" "FAIL .claude/settings.json" "$out"
contains "unseeded: lefthook.yml missing" "FAIL lefthook.yml" "$out"
contains "unseeded: no CI" "FAIL CI workflow" "$out"

seed "$T/ok"
out=$(run "$T/ok"); check "seeded project exits 0" 0 $?

contains "seeded: all hooks registered" "PASS hook stop-checks executable and registered" "$out"
contains "seeded: user-prompt-guard needs no exec bit" "PASS hook user-prompt-guard executable and registered" "$out"
contains "seeded: summary" "OK: harness is live." "$out"
check "seeded project has no FAIL line" 0 "$(printf '%s\n' "$out" | grep -c '^FAIL')"

#@pc-chunk
# each miss is reported and exits 1
seed "$T/m1"; rm -f "$T/m1/.git/hooks/pre-commit"
out=$(run "$T/m1"); check "unwired git hook exits 1" 1 $?
contains "unwired git hook named" "FAIL git hook pre-commit" "$out"

seed "$T/m2"; printf '#!/bin/sh\nexit 0\n' >"$T/m2/.git/hooks/commit-msg"
out=$(run "$T/m2"); check "git hook that skips lefthook exits 1" 1 $?
contains "git hook without lefthook named" "FAIL git hook commit-msg" "$out"

seed "$T/m3"; chmod -x "$T/m3/.claude/hooks/stop-checks.sh"
out=$(run "$T/m3"); check "non-executable hook exits 1" 1 $?
contains "non-executable hook named" "FAIL hook stop-checks" "$out"

seed "$T/m4"; rm "$T/m4/.claude/hooks/stop-checks.sh"
out=$(run "$T/m4"); check "missing hook exits 1" 1 $?
contains "missing hook named" "FAIL hook stop-checks: script missing" "$out"

seed "$T/m5"; sed -i.bak 's#session-context.sh#session-context.sh.gone#' "$T/m5/.claude/settings.json"; rm "$T/m5/.claude/settings.json.bak"
out=$(run "$T/m5"); check "unregistered hook exits 1" 1 $?
contains "unregistered hook named" "FAIL hook session-context: not registered" "$out"

seed "$T/m6"; python3 - "$T/m6/.claude/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p))
h = d["hooks"]["Stop"][0]["hooks"][0]; h["command"] = ["bash", h["args"][0]]
json.dump(d, open(p, "w"))
PY
out=$(run "$T/m6"); check "array-form command exits 1" 1 $?
contains "array-form command named" "FAIL settings.json hooks" "$out"

seed "$T/m7"
out=$(PATH="$NODEDIR:/usr/bin:/bin" bash "$SCRIPT" "$T/m7" 2>&1); check "missing lefthook and gitleaks exits 1" 1 $?
contains "missing lefthook named" "FAIL lefthook binary" "$out"
contains "missing gitleaks named" "FAIL gitleaks binary" "$out"

seed "$T/m8"; : >"$T/m8/.github/workflows/ci.yml"
out=$(run "$T/m8"); check "CI without gates exits 1" 1 $?
contains "CI without ci-gates named" "FAIL CI gates" "$out"
contains "CI without verify-harness named" "FAIL CI harness check" "$out"

seed "$T/m9"; rm -rf "$T/m9/.git"
out=$(run "$T/m9"); check "not a git repository exits 1" 1 $?
contains "not a git repository named" "FAIL git hooks: not a git repository" "$out"

# read-only: no write into the project, and the script never names an env or secret file
seed "$T/ro"; (cd "$T/ro" && git add -A && git -c user.email=t@t -c user.name=t commit -q --no-verify -m init)
before=$(cd "$T/ro" && find . -path ./.git -prune -o -type f -newer "$T/ro/lefthook.yml" -print | sort | tr '\n' ' ')
run "$T/ro" >/dev/null
after=$(cd "$T/ro" && find . -path ./.git -prune -o -type f -newer "$T/ro/lefthook.yml" -print | sort | tr '\n' ' ')
check "the run writes nothing into the project" "$before" "$after"
check "git status stays clean" 0 "$(cd "$T/ro" && git status --porcelain | wc -l | tr -d ' ')"
check "the script names no env or secret file outside the marked payload" 0 "$(grep -v 'PAYLOAD: synthetic' "$SCRIPT" | grep -cE '\.env|\.pem|secrets')"

#@pc-chunk
# bypasses that proved presence, not firing
seed "$T/b1"; sed -i.bak 's#"Stop"#"Notification"#' "$T/b1/.claude/settings.json"; rm "$T/b1/.claude/settings.json.bak"
out=$(run "$T/b1"); check "hook under the wrong event exits 1" 1 $?
contains "wrong event named" "FAIL hook stop-checks: not registered under Stop" "$out"

seed "$T/b2"; printf '#!/usr/bin/env bash\nexit 0\n' >"$T/b2/.claude/hooks/stop-checks.sh"
out=$(run "$T/b2"); check "no-op hook exits 1" 1 $?
contains "no-op hook caught by the hash check" "FAIL verify-harness.sh" "$out"

seed "$T/b2g"; printf '#!/usr/bin/env bash\nexit 0\n' >"$T/b2g/.claude/hooks/protect-files.sh"
out=$(run "$T/b2g"); check "no-op guard exits 1" 1 $?
contains "no-op guard fails the firing check" "FAIL protect-files guard" "$out"
seed "$T/b2h"; printf '#!/usr/bin/env bash\nexit 0\n' >"$T/b2h/.claude/hooks/block-no-verify.sh"
out=$(run "$T/b2h"); contains "no-op no-verify guard fails the firing check" "FAIL block-no-verify guard" "$out"

seed "$T/b3"; sed -i.bak '1s#{#{"disableAllHooks": true,#' "$T/b3/.claude/settings.json"; rm "$T/b3/.claude/settings.json.bak"
out=$(run "$T/b3"); check "disableAllHooks exits 1" 1 $?
contains "disableAllHooks named" "FAIL settings.json disableAllHooks" "$out"

seed "$T/b4"; printf '# lefthook\n' >"$T/b4/.git/hooks/pre-commit"
out=$(run "$T/b4"); check "comment-only git hook exits 1" 1 $?
contains "comment-only git hook named" "FAIL git hook pre-commit" "$out"

seed "$T/b5"; printf '# ci-gates.sh\n# verify-harness.sh\nname: x\n' >"$T/b5/.github/workflows/ci.yml"
out=$(run "$T/b5"); check "CI mentions only in comments exits 1" 1 $?
contains "comment-only CI gates named" "FAIL CI gates" "$out"
contains "comment-only CI harness check named" "FAIL CI harness check" "$out"

seed "$T/b6"; rm "$T/b6/.claude/verify-harness.sh"
out=$(run "$T/b6"); check "missing verify-harness.sh exits 1" 1 $?
contains "missing verify-harness.sh named" "FAIL .claude/verify-harness.sh: missing" "$out"

seed "$T/b7"; printf '#!/usr/bin/env bash\n# edited\n' >>"$T/b7/.claude/hooks/stop-checks.sh"
out=$(run "$T/b7"); check "edited guard layer exits 1" 1 $?
contains "edited guard layer named" "FAIL verify-harness.sh" "$out"
contains "the repair command of verify-harness.sh is shown whole" "a human runs: bash .claude/regen-harness.sh" "$out"

seed "$T/b7m"; for f in "$T"/b7m/scripts/*.sh; do printf '# edited\n' >>"$f"; done
out=$(run "$T/b7m"); vline=$(printf '%s\n' "$out" | grep '^FAIL verify-harness.sh')
contains "a long verify output says where the rest is" "(run bash .claude/verify-harness.sh for the rest)" "$vline"
check "a long verify output is cut between lines: every shown path is a file" 0 "$(printf '%s\n' "$vline" | grep -oE 'MODIFIED: [^ ]+' | while read -r _ p; do [ -f "$T/b7m/$p" ] || echo "$p"; done | wc -l | tr -d ' ')"
contains "a long verify output keeps its last line, the repair command" "a human runs: bash .claude/regen-harness.sh" "$vline"
check "a long verify output stays under the limit" 1 "$([ "${#vline}" -lt 1500 ] && echo 1 || echo 0)"

seed "$T/b8"; sed -i.bak '/^pre-push:/,$d' "$T/b8/lefthook.yml"; rm "$T/b8/lefthook.yml.bak"
out=$(run "$T/b8"); check "lefthook.yml without pre-push exits 1" 1 $?
contains "missing pre-push section named" "FAIL lefthook.yml pre-push" "$out"

seed "$T/b9"; sed -i.bak 's#gitleaks#gitl#g' "$T/b9/lefthook.yml"; rm "$T/b9/lefthook.yml.bak"
out=$(run "$T/b9"); check "lefthook.yml without gitleaks exits 1" 1 $?
contains "missing gitleaks command named" "FAIL lefthook.yml gitleaks" "$out"

seed "$T/b10"; rm "$T/b10/lefthook.yml"
out=$(run "$T/b10"); contains "missing lefthook.yml named" "FAIL lefthook.yml: missing" "$out"

#@pc-chunk
seed "$T/ok"  # the shared seeded fixture this piece reads (built by the first piece when run in one process)
# round 2: hook executability, hooksPath, local settings, lefthook commands, always-block guards
seed "$T/c1"; chmod -x "$T/c1/.git/hooks/pre-push"
out=$(run "$T/c1"); check "non-executable git hook exits 1" 1 $?
contains "non-executable git hook named" "FAIL git hook pre-push" "$out"

seed "$T/c2"; printf '#!/bin/sh\necho lefthook\nexit 0\n' >"$T/c2/.git/hooks/pre-commit"
out=$(run "$T/c2"); check "git hook that only echoes lefthook exits 1" 1 $?
seed "$T/c2b"; printf '#!/bin/sh\necho "lefthook run pre-commit"\nexit 0\n' >"$T/c2b/.git/hooks/pre-commit"
out=$(run "$T/c2b"); check "git hook that only echoes a lefthook run line exits 1" 1 $?
contains "echo-only git hook named" "FAIL git hook pre-commit" "$out"

seed "$T/c3"; mkdir "$T/c3/.githooks"; mv "$T/c3/.git/hooks/"* "$T/c3/.githooks/"; git -C "$T/c3" config core.hooksPath .githooks
out=$(run "$T/c3"); check "hooks under core.hooksPath pass" 0 $?
seed "$T/c3b"; git -C "$T/c3b" config core.hooksPath .nohooks
out=$(run "$T/c3b"); check "core.hooksPath without the hooks exits 1" 1 $?
contains "empty hooksPath named" "FAIL git hook pre-commit" "$out"

seed "$T/c4"; printf '{"disableAllHooks": true}\n' >"$T/c4/.claude/settings.local.json"
out=$(run "$T/c4"); check "disableAllHooks in settings.local.json exits 1" 1 $?
contains "local disableAllHooks named" "FAIL settings.local.json disableAllHooks" "$out"
case "$out" in *'"disableAllHooks"'*) echo "FAIL local settings content is printed"; fail=1 ;; *) echo "ok   local settings content is not printed" ;; esac
seed "$T/c4b"; printf '{"permissions": {"allow": []}}\n' >"$T/c4b/.claude/settings.local.json"
out=$(run "$T/c4b"); check "harmless settings.local.json passes" 0 $?

seed "$T/c5"; python3 - "$T/c5/lefthook.yml" <<'PY2'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^pre-push:\n(?:[ \t].*\n|\n)*", "pre-push:\n  parallel: true\n", s)
open(p, "w").write(s)
PY2
out=$(run "$T/c5"); check "pre-push without commands exits 1" 1 $?
contains "empty pre-push commands named" "FAIL lefthook.yml pre-push" "$out"

seed "$T/c5b"; python3 - "$T/c5b/lefthook.yml" <<'PY3'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^pre-push:\n(?:[ \t].*\n|\n)*", "pre-push:\n  commands:\n", s)
open(p, "w").write(s)
PY3
out=$(run "$T/c5b"); check "pre-push with an empty commands block exits 1" 1 $?
contains "empty commands block named" "FAIL lefthook.yml pre-push" "$out"
seed "$T/c5c"; python3 - "$T/c5c/lefthook.yml" <<'PY4'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^pre-push:\n(?:[ \t].*\n|\n)*", "pre-push:\n    secret-scan:\n      run: gitleaks git\n", s)
open(p, "w").write(s)
PY4
out=$(run "$T/c5c"); check "pre-push with commands but no commands key exits 1" 1 $?
contains "missing commands key named" "FAIL lefthook.yml pre-push" "$out"

seed "$T/c6"; sed -i.bak 's#gitleaks git#echo git#; s#command -v gitleaks#command -v echo#' "$T/c6/lefthook.yml"; printf '    # gitleaks\n' >>"$T/c6/lefthook.yml"; rm "$T/c6/lefthook.yml.bak"
out=$(run "$T/c6"); check "gitleaks only in a comment exits 1" 1 $?
contains "comment-only gitleaks named" "FAIL lefthook.yml gitleaks" "$out"

seed "$T/c7"; printf '#!/usr/bin/env bash\necho "BLOCKED: always" >&2\nexit 2\n' >"$T/c7/.claude/hooks/protect-files.sh"
out=$(run "$T/c7"); check "an always-blocking guard exits 1" 1 $?
contains "always-blocking protect-files named" "FAIL protect-files guard: an ordinary write was blocked" "$out"
seed "$T/c8"; printf '#!/usr/bin/env bash\necho "BLOCKED: always" >&2\nexit 2\n' >"$T/c8/.claude/hooks/block-no-verify.sh"
out=$(run "$T/c8"); contains "always-blocking block-no-verify named" "FAIL block-no-verify guard: git status was blocked" "$out"

out=$(run "$T/ok"); contains "the output says the other hooks rest on the hash check" "covered by the .claude/verify-harness.sh hash check" "$out"

#@pc-chunk
# a hook with a top-level exit before the lefthook call does not run it
seed "$T/h1"; printf '#!/bin/sh\nexit 0\nlefthook run pre-commit\n' >"$T/h1/.git/hooks/pre-commit"
out=$(run "$T/h1"); check "an early exit before lefthook exits 1" 1 $?
contains "early exit named" "FAIL git hook pre-commit" "$out"
seed "$T/h2"; printf '#!/bin/sh\nexit 0 # lefthook run pre-commit\n' >"$T/h2/.git/hooks/pre-commit"
out=$(run "$T/h2"); check "lefthook only in a trailing comment exits 1" 1 $?
contains "trailing comment named" "FAIL git hook pre-commit" "$out"
seed "$T/h3"; printf '#!/bin/sh\nif [ -z "%s" ]; then exit 0; fi\nlefthook run pre-commit\n' "\$CI" >"$T/h3/.git/hooks/pre-commit"
out=$(run "$T/h3"); check "a conditional exit before lefthook still passes" 0 $?

seed "$T/h5"; printf '#!/bin/sh\nlefthook version\n' >"$T/h5/.git/hooks/pre-commit"
out=$(run "$T/h5"); check "a hook that calls lefthook without run exits 1" 1 $?
contains "lefthook without run named" "FAIL git hook pre-commit" "$out"

# a hook shaped like the file lefthook install writes passes; the lefthook binary is not installed here, so this is a fixture of its known output
seed "$T/h4"
for h in pre-commit commit-msg pre-push; do
cat >"$T/h4/.git/hooks/$h" <<HOOK
#!/bin/sh

if [ "\$LEFTHOOK_VERBOSE" = "1" -o "\$LEFTHOOK_VERBOSE" = "true" ]; then
  set -x
fi

if [ "\$LEFTHOOK" = "0" ]; then
  exit 0
fi

call_lefthook()
{
  if test -n "\$LEFTHOOK_BIN"
  then
    "\$LEFTHOOK_BIN" "\$@"
  elif lefthook -h >/dev/null 2>&1
  then
    lefthook "\$@"
  else
    dir="\$(git rev-parse --show-toplevel)"
    osArch=\$(uname | tr '[:upper:]' '[:lower:]')
    if test -f "\$dir/node_modules/lefthook/bin/index.js"
    then
      "\$dir/node_modules/lefthook/bin/index.js" "\$@"
    else
      echo "Can't find lefthook in PATH"
    fi
  fi
}

call_lefthook run "$h" "\$@"
HOOK
chmod +x "$T/h4/.git/hooks/$h"
done
out=$(run "$T/h4"); check "a hook shaped like lefthook install output passes" 0 $?

#@pc-chunk
# gitleaks must be the invoked command on a run line and not skipped
seed "$T/g1"; sed -i.bak 's#gitleaks git --pre-commit#echo gitleaks git --pre-commit#; s#command -v gitleaks#command -v echo#' "$T/g1/lefthook.yml"; rm "$T/g1/lefthook.yml.bak"
out=$(run "$T/g1"); check "run: echo gitleaks-not exits 1" 1 $?
contains "echo gitleaks named" "FAIL lefthook.yml gitleaks" "$out"
seed "$T/g2"; python3 - "$T/g2/lefthook.yml" <<'PY5'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^(    secret-scan:\n)", r"\1      skip: true\n", s, count=1)
open(p, "w").write(s)
PY5
grep -q 'skip: true' "$T/g2/lefthook.yml" || { echo "FAIL g2 fixture has no skip line"; fail=1; }
out=$(run "$T/g2"); check "a skipped gitleaks command exits 1" 1 $?
contains "skipped gitleaks named" "FAIL lefthook.yml gitleaks" "$out"

seed "$T/g3"; python3 - "$T/g3/lefthook.yml" <<'PY6'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^pre-commit:\n", "pre-commit:\n  skip: true\n", s, count=1)
open(p, "w").write(s)
PY6
grep -q '^  skip: true' "$T/g3/lefthook.yml" || { echo "FAIL g3 fixture has no hook skip line"; fail=1; }
out=$(run "$T/g3"); check "a skipped pre-commit hook exits 1" 1 $?
contains "skipped hook named" "FAIL lefthook.yml gitleaks" "$out"

# gitleaks through a package runner or docker passes; a non-scanning use fails
gl_ok r1 'npx gitleaks git --pre-commit --staged'
gl_no h1 'if command -v gitleaks & rm -rf x; then gitleaks git --pre-commit --staged; fi'
gl_no h2 'if command -v gitleaks; then gitleaks git --pre-commit --staged > /tmp/x; fi'
gl_ok h3 'if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged; fi'
gl_ok h4 'if command -v gitleaks 2>&1; then gitleaks git --pre-commit --staged; fi'
gl_no h5 'if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged 2>&1; fi'
gl_no h6 'if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged >/dev/null; fi'
gl_no h7 'if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged 2>/tmp/x; fi'
gl_no h8 'gitleaks git --pre-commit --staged 2>&1'
gl_ok r2 'pnpm exec gitleaks git --pre-commit --staged'
gl_ok r3 'pnpm dlx gitleaks git --pre-commit --staged'
#@pc-chunk
# shellcheck disable=SC2016  # the run line is literal text for the fixture
gl_ok r4 'docker run --rm -v "$PWD:/repo" zricethezav/gitleaks:latest git --pre-commit --staged /repo'
gl_ok r5 'gitleaks git --pre-commit --staged' 1
gl_ok r6 'npx gitleaks git --pre-commit --staged' 1
gl_no n1 'gitleaks version'
gl_no n2 'gitleaks --help'
gl_no n3 'echo gitleaks git'
gl_no n4 'gitleaks version' 1
gl_no n5 'echo gitleaks git' 1
gl_no n6 'gitleaks git --pre-commit --staged || true'
gl_no n7 'gitleaks git --pre-commit --staged || :'
gl_no n8 'gitleaks git --pre-commit --staged; true'
gl_no n9 'gitleaks git --pre-commit --staged || true' 1
gl_mixed m1 'gitleaks git --staged || true # reason'
gl_mixed m2 'gitleaks git --staged || exit 0'
gl_mixed m3 'gitleaks git --staged; exit 0'
gl_mixed m4 'gitleaks git --staged; :'
gl_mixed m5 'gitleaks git --staged || echo skipped'
gl_mixed m6 'gitleaks git --staged || false'
gl_mixed m7 'gitleaks git --staged || return 0'
gl_mixed m8 'gitleaks git --staged || (true)'
gl_mixed m9 'gitleaks git --staged || /bin/true'
gl_mixed m10 'gitleaks git --staged | true'
gl_mixed m11 'gitleaks git --staged ||  true ;'
gl_mixed m12 'gitleaks git --staged &'
gl_mixed m13 'set +e; gitleaks git --staged'
gl_mixed m14 'false && gitleaks git --staged'
gl_mixed m15 'exit 0; gitleaks git --staged'
gl_mixed m16 'gitleaks git --staged || exit 1'
gl_mixed m17 $'|\n        set +e\n        gitleaks git --staged'
gl_mixed m18 $'|\n        gitleaks git --staged\n        true'
gl_ok a1 'gitleaks git --pre-commit --staged # scan staged files'
gl_ok a2 'gitleaks git --staged --config ".gitleaks.toml"'
gl_ok a3 "gitleaks git --staged --config '.gitleaks.toml'"
gl_ok a4 $'|\n        # scan staged\n\n        gitleaks git --pre-commit --staged'
gl_ok a6 '"gitleaks git --pre-commit --staged"'
gl_ok a7 'gitleaks git --pre-commit --staged' 1
seed "$T/n6"; python3 - "$T/n6/lefthook.yml" <<'PY8'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^  commands:\n", "  jobs:\n", s)
s = re.sub(r"(?m)^    ([A-Za-z0-9_-]+):\n", r"    - name: \1\n", s)
s = re.sub(r"(?m)^(    - name: secret-scan\n)", r"\1      skip: true\n", s, count=1)
open(p, "w").write(s)
PY8
seed "$T/n7"; python3 - "$T/n7/lefthook.yml" <<'PY9'
import re, sys
p = sys.argv[1]; s = open(p).read()
s = re.sub(r"(?m)^  commands:\n", "  jobs:\n", s)
s = re.sub(r"(?m)^    ([A-Za-z0-9_-]+):\n", r"    - name: \1\n", s)
s = re.sub(r"(?m)^(    - name: typecheck\n)", r"\1      skip: true\n", s, count=1)
open(p, "w").write(s)
PY9
(cd "$T/n7" && python3 - <<'RH'
import hashlib, json
m = json.load(open(".claude/harness.json"))
m["seeded_files"]["lefthook.yml"]["origin_hash"] = hashlib.sha256(open("lefthook.yml", "rb").read()).hexdigest()
import oneline
oneline.dump(m, ".claude/harness.json")
RH
)
out=$(run "$T/n7"); check "a skip on another job does not fail gitleaks" 0 $?
out=$(run "$T/n6"); check "a skipped gitleaks job exits 1" 1 $?
contains "skipped gitleaks job named" "FAIL lefthook.yml gitleaks" "$out"

#@pc-chunk
# invalid settings.local.json fails as unreadable and its contents are never printed
seed "$T/s1"; printf '{ "marker-9f3a": not json' >"$T/s1/.claude/settings.local.json"
out=$(run "$T/s1"); check "invalid settings.local.json exits 1" 1 $?
contains "invalid settings.local.json named" "FAIL settings.local.json" "$out"
case "$out" in *marker-9f3a*) echo "FAIL settings.local.json contents printed"; fail=1 ;; *) echo "ok   settings.local.json contents not printed" ;; esac
seed "$T/s2"; printf '{ "hooks": {}, "note": "marker-77c1" }' >"$T/s2/.claude/settings.local.json"
out=$(run "$T/s2"); check "valid settings.local.json passes" 0 $?
case "$out" in *marker-77c1*) echo "FAIL valid settings.local.json contents printed"; fail=1 ;; *) echo "ok   valid settings.local.json contents not printed" ;; esac


# round 7: plain-scalar continuation folds into the run value
for j in 0 1; do
gl_mixed_j c1$j $'gitleaks git --staged\n          || true' $j
gl_mixed_j c2$j $'gitleaks git --staged\n          ; exit 0' $j
gl_mixed_j c3$j $'gitleaks git --staged\n          | true' $j
gl_mixed_j c4$j $'gitleaks git --staged \\\n          || true' $j
gl_mixed_j c5$j $'gitleaks git --staged\n\n          || true' $j
gl_mixed_j c6$j $'gitleaks git --staged \\' $j
done
gl_ok c7 $'gitleaks git --pre-commit\n          --staged'
gl_ok c8 $'gitleaks git --pre-commit\n          --staged # note'
# round 7: duplicate run key, gating keys
gl_msg d1 $'gitleaks git --staged\n      run: true' "more than one run:"
for k in "skip: CI" "only: false" "exclude: '*'" "glob: '*.nothing'" "files: echo" "env: {A: b}"; do
  gl_msg "k-${k%%:*}-${k##* }" "$(printf 'gitleaks git --staged\n      %s' "$k")" "${k%%:*}: is not an accepted key"
done
gl_msg k-skip-true $'gitleaks git --staged\n      skip: true' "sets skip: true"
gl_ok kf $'gitleaks git --staged\n      skip: false'
gl_ok kt $'gitleaks git --staged\n      tags: security\n      stage_fixed: true\n      fail_text: stop\n      priority: 1\n      root: ./'
# round 7: neutering arguments
i=0
for a in '--exit-code 0' '--exit-code=0' '--no-git' '--baseline-path x.json' '--max-target-megabytes 1' '--log-opts=-1' '--enable-rule x' '-c /dev/null' '--config /dev/null' '--config=/dev/null' '--config ""' '-c' '--bogus'; do
  i=$((i+1)); gl_msg "x$i" "gitleaks git --staged $a" "is not accepted"
done
gl_msg e1 'GITLEAKS_CONFIG=/dev/null gitleaks git --staged' "is not accepted"
gl_msg e2 'FOO=1 npx gitleaks git --staged' "is not accepted"
# shellcheck disable=SC2016
gl_msg e3 'docker run --rm -v $(pwd):/repo zricethezav/gitleaks:latest git --staged /repo' '"$PWD"'
gl_ok f1 'gitleaks protect --staged -v --verbose --no-color --log-level debug --redact=50 --config .gitleaks.toml'
gl_ok f2 'gitleaks detect --redact 20 --no-banner'

#@pc-chunk
# round 8: a structural allow-list; every key or YAML form outside it fails closed
# gl_raw keeps every seeded gate id (needles blanked) so only the lefthook content under test can fail
# gl_raw <name> <lefthook.yml content> <expected exit 0|1> <expected message fragment, or empty>
# gl_hook <name> <hook-level lines> <exit> <fragment>
NOKEY="is not an accepted key here"
gl_hook h1 '  only: [push]' 1 "only: $NOKEY"
gl_hook h2 '  exclude_tags: [secret]' 1 "exclude_tags: $NOKEY"
gl_hook h3 '  skip: True' 1 "skip: $NOKEY"
gl_hook h4 "  skip: 'true'" 1 "skip: $NOKEY"
gl_hook h5 '  skip: [merge]' 1 "skip: $NOKEY"
gl_hook h6 '  skip: [ref: main]' 1 "skip: $NOKEY"
gl_hook h7 '  exclude: ["*"]' 1 "exclude: $NOKEY"
gl_hook h8 '  glob: "*.nothing"' 1 "glob: $NOKEY"
gl_hook h9 '  files: echo' 1 "files: $NOKEY"
gl_hook h10 '  file_types: [text]' 1 "file_types: $NOKEY"
gl_hook h11 '  skip: true' 1 "sets skip: true"
gl_hook ho1 '  parallel: false' 0 ""
gl_hook ho2 $'  piped: true\n  follow: true\n  fail_on_changes: never\n  skip: false' 0 ""
gl_hook ho3 $'  scripts:\n    "x.sh":\n      runner: bash' 0 ""
gl_hook f1 '  "skip": true' 1 "YAML form the check cannot read"
gl_hook f2 '  skip : true' 1 "YAML form the check cannot read"
gl_hook f3 '  ? skip' 1 "YAML form the check cannot read"
gl_hook f4 '  <<: *a' 1 "YAML form the check cannot read"
gl_hook f5 '  parallel: *a' 1 "YAML form the check cannot read"
gl_hook f6 '  parallel: &a false' 1 "YAML form the check cannot read"
gl_raw f7 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n      "skip": true\n' 1 "YAML form the check cannot read"
gl_raw f8 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n      skip : true\n' 1 "YAML form the check cannot read"
gl_raw f9 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n      ? skip\n' 1 "YAML form the check cannot read"
gl_raw f10 $'pre-commit:\n  commands:\n    sec:\n      <<: *a\n      run: gitleaks git --staged\n' 1 "YAML form the check cannot read"
gl_raw f11 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n      tags: *t\n' 1 "YAML form the check cannot read"
gl_raw f12 $'pre-commit:\n  commands:\n    sec: &a\n      run: gitleaks git --staged\n' 1 "YAML form the check cannot read"
gl_raw f13 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n      tags:\n        - a\n' 1 "YAML form the check cannot read"
gl_raw f14 $'pre-commit:\n  commands: {sec: {run: gitleaks git --staged}}\n' 1 "YAML form the check cannot read"
gl_raw k1 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n      file_types: [text]\n' 1 "file_types: $NOKEY"
gl_raw t1 $'exclude_tags: [sec]\npre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n' 1 "exclude_tags: $NOKEY"
gl_raw t2 $'output: [success]\npre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n' 0 ""
gl_raw d1n $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n    sec:\n      run: true\n' 1 "command name under commands: is repeated"
gl_raw d2n $'pre-commit:\n  commands:\n    sec:\n      run: true\n    sec:\n      run: gitleaks git --staged\n' 1 "command name under commands: is repeated"
gl_raw d3n $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\npre-commit:\n  commands:\n    other:\n      run: true\n' 1 "appears more than once"
gl_raw o1 $'extends:\n  - a.yml\npre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n' 1 "can change the pre-commit hook"
gl_raw o2 $'remotes:\n  - git_url: x\npre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n' 1 "can change the pre-commit hook"
seed "$T/o3"; printf 'pre-commit:\n  commands:\n    x:\n      run: true\n' >"$T/o3/lefthook-local.yml"; out=$(run "$T/o3"); check "lefthook-local.yml present fails" 1 $?; contains "overlay message" "can change the pre-commit hook" "$out"
seed "$T/o4"; out=$(run "$T/o4"); check "seeded project has no overlay" 0 $?
#@pc-chunk
# Lefthook config names: only lefthook.yml is judged; every other name Lefthook may load gives overlay, in any case and in .config/.
for nm in lefthook-local.yml lefthook-local.yaml lefthook-local.json lefthook-local.jsonc lefthook-local.toml .lefthook-local.yml .lefthook-local.yaml .lefthook-local.json .lefthook-local.jsonc .lefthook-local.toml lefthook.jsonc lefthook.yaml lefthook.json lefthook.toml .lefthook.yml .lefthook.jsonc .lefthook.toml Lefthook.Yaml LEFTHOOK-LOCAL.YML lefthook-local.ini .config/lefthook.jsonc .config/lefthook-local.toml .config/.lefthook-local.yml; do
  d="$T/oc-$(printf '%s' "$nm" | tr '/' '_')"; seed "$d"; mkdir -p "$d/$(dirname "$nm")"; printf 'x\n' >"$d/$nm"
  if [ -e "$d/lefthook.yml" ] && [ -e "$d/$nm" ] && [ "$nm" != lefthook.yml ]; then
    out=$(run "$d"); check "other Lefthook config $nm fails" 1 $?; contains "other Lefthook config $nm: overlay message" "can change the pre-commit hook" "$out"
  fi
done
# A waiting merge copy is not a config: only the exact root name, as a regular file, is skipped.
MC=lefthook.yml.templatecentral-new
seed "$T/mc-ok"; printf 'x\n' >"$T/mc-ok/$MC"; out=$(run "$T/mc-ok"); check "waiting merge copy: exits 0" 0 $?; contains "waiting merge copy: gitleaks item passes" "PASS lefthook.yml pre-commit runs gitleaks" "$out"
seed "$T/mc-link"; printf 'x\n' >"$T/mc-link/merge-target"; ln -s merge-target "$T/mc-link/$MC"
seed "$T/mc-config"; mkdir -p "$T/mc-config/.config"; printf 'x\n' >"$T/mc-config/.config/$MC"
seed "$T/mc-case"; printf 'x\n' >"$T/mc-case/Lefthook.yml.templatecentral-new"
seed "$T/mc-ext"; printf 'x\n' >"$T/mc-ext/$MC.yml"
seed "$T/mc-dangling"; ln -s no-such-target "$T/mc-dangling/$MC"
seed "$T/mc-folder"; mkdir "$T/mc-folder/$MC"
for nm in lefthook-local.yml lefthook.yaml .lefthook.toml; do seed "$T/mc-with-$nm"; printf 'x\n' >"$T/mc-with-$nm/$MC"; printf 'x\n' >"$T/mc-with-$nm/$nm"; done
for v in link dangling folder config case ext with-lefthook-local.yml with-lefthook.yaml with-.lefthook.toml; do
  out=$(run "$T/mc-$v"); check "merge copy $v: fails" 1 $?; contains "merge copy $v: overlay message" "can change the pre-commit hook" "$out"
done
gl_variant "$T/mc-nogl" 'true' 0; printf 'x\n' >"$T/mc-nogl/$MC"; out=$(run "$T/mc-nogl"); check "merge copy next to a lefthook.yml without gitleaks: fails" 1 $?; contains "merge copy without gitleaks: named" "FAIL lefthook.yml gitleaks" "$out"
# the seeded .lefthook/ script folder and unrelated names are not configs
seed "$T/oc-dir"; mkdir -p "$T/oc-dir/.lefthook"; printf 'x\n' >"$T/oc-dir/.lefthook/commit-msg.sh"; printf 'x\n' >"$T/oc-dir/lefthookish.txt"; printf 'x\n' >"$T/oc-dir/notes-lefthook.yml"; out=$(run "$T/oc-dir"); check "the .lefthook folder and unrelated names pass" 0 $?
# shellcheck disable=SC2016
for cfg in '-c /dev/stdin' '--config=/dev/fd/3' '-c $CFG' '--config "x`y"' '-c /dev/null'; do gl_msg "cf-${cfg%% *}-${cfg##*[/=]}" "gitleaks git --staged $cfg" "is not accepted"; done
gl_ok cfg1 'gitleaks git --staged --config .gitleaks.toml'
# CRLF is judged like LF
gl_raw crlf1 "$(printf 'pre-commit:\r\n  commands:\r\n    sec:\r\n      run: gitleaks git --staged\r\n')"$'\n' 0 ""
gl_raw crlf2 "$(printf 'pre-commit:\r\n  commands:\r\n    sec:\r\n      run: gitleaks git --staged\r\n          || true\r\n')"$'\n' 1 "only command in the run line"
gl_raw crlf3 "$(printf 'pre-commit:\r\n  skip: true\r\n  commands:\r\n    sec:\r\n      run: gitleaks git --staged\r\n')"$'\n' 1 "sets skip: true"
# the reasons behind the fail-closed rejections are in the message
gl_raw w1 $'pre-commit:\n    commands:\n        sec:\n            run: gitleaks git --staged\n' 1 "two-space indentation"
gl_raw w2 $'pre-commit:\n  commands:\n    sec: {run: gitleaks git --staged}\n' 1 "YAML form the check cannot read"
gl_msg w3 'gitleaks dir .' "positional path is accepted only in the docker form"
# round 9: an allow-list for the config path, backslashes, structural duplicates and runner prefixes
# shellcheck disable=SC2016
for cfg in '-c //dev/null' '-c /de?/null' '-c /tmp/../dev/null' '-c /./dev/null' '-c a/../.gitleaks.toml' '-c missing.toml' '-c src' '--config=/etc/hosts' '-c "a;b.toml"' '-c .gitleaks.toml -c .gitleaks.toml'; do gl_msg "cfg9-${cfg// /_}" "gitleaks git --staged $cfg" "is not accepted"; done
gl_msg cfg9e "gitleaks git --staged -c empty.toml" "is not accepted"
gl_variant "$T/cfg9s" 'gitleaks git --staged -c empty.toml' 0; : >"$T/cfg9s/empty.toml"; out=$(run "$T/cfg9s"); check "empty config file fails" 1 $?; contains "empty config named" "argument --config empty.toml is not accepted" "$out"
gl_variant "$T/cfg9l" 'gitleaks git --staged -c link.toml' 0; ln -s /dev/null "$T/cfg9l/link.toml"; out=$(run "$T/cfg9l"); check "symlinked config fails" 1 $?
gl_variant "$T/cfg9g" 'gitleaks git --staged -c conf/x.toml' 0; mkdir "$T/cfg9g/conf"; cp "$T/cfg9g/.gitleaks.toml" "$T/cfg9g/conf/x.toml"; out=$(run "$T/cfg9g"); check "config in a subfolder passes" 0 $?
gl_raw bs1 $'pre-commit:\n  commands:\n    sec:\n      run: "gitleaks git --pre-commit --staged -c /de\\x76/null"\n' 1 "YAML form the check cannot read"
gl_raw bs2 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged \\--redact\n' 1 "YAML form the check cannot read"
gl_raw bs3 $'pre-commit:\n  commands:\n    sec:\n      run: |\n        gitleaks git --staged \\--redact\n' 1 "YAML form the check cannot read"
gl_raw dk1 $'pre-commit:\n  commands:\n    secrets:\n      run: gitleaks git --staged\n    secrets:\n      name: other\n      run: echo hi\n' 1 "command name under commands: is repeated"
gl_raw dk2 $'pre-commit:\n  commands:\n    sec:\n      run: gitleaks git --staged\n  commands:\n    other:\n      run: echo hi\n' 1 "appears more than once"
gl_raw dk3 $'pre-commit:\n  parallel: true\n  parallel: false\n  commands:\n    sec:\n      run: gitleaks git --staged\n' 1 "appears more than once"
gl_raw dk4 $'pre-commit:\n  commands:\n    sec:\n      name: other\n      run: gitleaks git --staged\n' 0 ""
for rn in 'npm run gitleaks git --staged' 'pnpm run gitleaks git --staged' 'yarn run gitleaks git --staged' 'bun run gitleaks git --staged' 'tools/gitleaks git --staged' './gitleaks git --staged' '/usr/bin/gitleaks git --staged' 'npx tools/gitleaks git --staged'; do gl_msg "rn9-${rn// /_}" "$rn" "is not accepted"; done
gl_ok rn1 'npm exec gitleaks git --staged'
gl_ok rn2 'yarn exec gitleaks git --staged'
gl_ok rn3 'bunx gitleaks git --staged'
gl_ok rn4 'pnpx gitleaks git --staged'
gl_ok rn5 'npm exec -- gitleaks git --staged'
#@pc-chunk
# Item 2: only the real hook file counts; a .templatecentral-new beside a missing hook is not the hook.
seed "$T/sc1"; rm "$T/sc1/.claude/hooks/stop-checks.sh"
bash "$SH/strip-stack-blocks.sh" nestjs "$SH/template/.claude/hooks/stop-checks.sh" > "$T/sc1/.claude/hooks/stop-checks.sh.templatecentral-new"
chmod +x "$T/sc1/.claude/hooks/stop-checks.sh.templatecentral-new"
out=$(run "$T/sc1"); check "sidecar beside a missing hook: exits 1" 1 $?
contains "sidecar beside a missing hook: reported missing" "FAIL hook stop-checks: script missing" "$out"
seed "$T/sc2"; cp "$T/sc2/.claude/hooks/stop-checks.sh" "$T/sc2/.claude/hooks/stop-checks.sh.templatecentral-new"
out=$(run "$T/sc2"); check "control, real hook plus a sidecar: exits 0" 0 $?
contains "control: the real hook is the one registered" "PASS hook stop-checks executable and registered" "$out"

# D3: a TS project whose lefthook.yml runs prettier fails with the install command when prettier is absent.
seed "$T/pt1"; tpl_pkg vite-react "$T/pt1"
out=$(run "$T/pt1"); check "prettier absent: exits 1" 1 $?
contains "prettier absent: names the exact command" "FAIL prettier binary: lefthook.yml runs prettier but it is not in node_modules/.bin, so the format step (pnpm exec prettier) fails with command not found. Fix: pnpm add -D prettier" "$out"
seed "$T/pt2"; tpl_pkg vite-react "$T/pt2"; mkdir -p "$T/pt2/node_modules/.bin"
printf '#!/bin/sh\nexit 0\n' >"$T/pt2/node_modules/.bin/prettier"; chmod +x "$T/pt2/node_modules/.bin/prettier"; cx_stub "$T/pt2" ts
out=$(run "$T/pt2"); check "control, prettier installed: exits 0" 0 $?
contains "control, prettier installed: passes" "PASS prettier binary" "$out"

# Complexity rule: a TypeScript project whose eslint does not refuse the probe fails the live check; the control with a refusing eslint passes it.
seed "$T/cx1"; tpl_pkg vite-react "$T/cx1"; mkdir -p "$T/cx1/node_modules/.bin"; printf '#!/bin/sh\nexit 0\n' >"$T/cx1/node_modules/.bin/prettier"; chmod +x "$T/cx1/node_modules/.bin/prettier"
mkdir -p "$T/cx1/src"; printf 'export const a = 1;\n' >"$T/cx1/src/a.ts"; git -C "$T/cx1" add src/a.ts # project code: seeded helpers alone are not linted source
cx_stub "$T/cx1" ts; printf 'class ESLint { async isPathIgnored() { return false; } async lintText() { return [{ messages: [] }]; } }\nmodule.exports = { ESLint };\n' >"$T/cx1/node_modules/eslint/index.js"
out=$(run "$T/cx1"); check "complexity rule not refused: exits 1" 1 $?
contains "complexity rule not refused: reported" "FAIL complexity rule (eslint sonarjs/cognitive-complexity)" "$out"
cx_stub "$T/cx1" ts
out=$(run "$T/cx1"); check "control, complexity rule refused: exits 0" 0 $?
contains "control, complexity rule refused: passes" "PASS complexity rule (eslint" "$out"

# D14: a FastAPI project with an unhashed requirements.txt fails with the exact compile command.
seed "$T/ph1"; printf 'fastapi==0.115.0\n' >"$T/ph1/requirements.txt"
out=$(run "$T/ph1"); check "unhashed requirements.txt: exits 1" 1 $?
contains "unhashed requirements.txt: names the exact command" "uv pip compile requirements.in --universal --generate-hashes -o requirements.txt" "$out"
contains "unhashed requirements.txt: names the requirements.in creation step" "if requirements.in is missing, create it from the current requirements first" "$out"
contains "unhashed requirements.txt: fix exit is a FAIL line" "FAIL requirements.txt hashes" "$out"
case "$out" in *"--require-hashes"*) echo "FAIL no Dockerfile: Dockerfile step printed without a Dockerfile"; fail=1 ;; *) echo "ok   no Dockerfile: no Dockerfile step" ;; esac
# The printed text alone must lead to a clean check: run the printed requirements.in command literally, then compile when uv can reach an index.
seed "$T/ph3"; printf '# top\nfastapi==0.115.0 \\\n  # c\n--index-url https://pypi.org/simple\n\nuvicorn==0.30.0  # web server\nvcs @ git+https://x.example/r.git  # keep\n' >"$T/ph3/requirements.txt"; printf 'FROM python:3.12\nCOPY requirements.txt .\nRUN pip install -r requirements.txt\n' >"$T/ph3/Dockerfile"
out=$(run "$T/ph3"); check "unhashed requirements.txt with Dockerfile: exits 1" 1 $?
contains "unhashed requirements.txt with Dockerfile: names the --require-hashes step" "pip install --require-hashes -r requirements.txt" "$out"
mkcmd=$(printf '%s\n' "$out" | grep '^FAIL requirements.txt hashes' | sed -E "s/.*requirements first: (.*) > requirements\.in \(this drops.*/\1/")
(cd "$T/ph3" && bash -c "$mkcmd > requirements.in")
check "printed requirements.in command: keeps the two requirements, drops comment (also an inline one), option and blank lines" "fastapi==0.115.0|uvicorn==0.30.0|vcs @ git+https://x.example/r.git  # keep" "$(tr '\n' '|' <"$T/ph3/requirements.in" | sed 's/|$//')"
if command -v uv >/dev/null 2>&1 && (cd "$T/ph3" && UV_CACHE_DIR="$T/uvcache" UV_HTTP_TIMEOUT=20 UV_HTTP_RETRIES=0 uv pip compile requirements.in --universal --generate-hashes -o requirements.txt >/dev/null 2>&1); then
  out=$(run "$T/ph3"); contains "printed fix run literally: hashes check passes" "PASS requirements.txt carries hashes" "$out"
else echo "skip printed fix compile: uv or its index is not reachable (the text is asserted above)"; fi
seed "$T/ph2"; printf 'fastapi==0.115.0 \\\n    --hash=sha256:%s\n' "$(printf 'a%.0s' $(seq 64))" >"$T/ph2/requirements.txt"; cx_stub "$T/ph2" py
out=$(run "$T/ph2"); check "control, hashed requirements.txt: exits 0" 0 $?
contains "control, hashed requirements.txt: passes" "PASS requirements.txt carries hashes" "$out"

# prettier found only on PATH is not what pnpm exec runs: fails. A trailing comment that names prettier is not a use: passes.
mkdir -p "$T/ppath"; printf '#!/bin/sh\nexit 0\n' >"$T/ppath/prettier"; chmod +x "$T/ppath/prettier"
seed "$T/pt3"; tpl_pkg vite-react "$T/pt3"
out=$(PATH="$T/ppath:$LIVEPATH" bash "$SCRIPT" "$T/pt3" 2>&1); check "prettier only on PATH: exits 1" 1 $?
contains "prettier only on PATH: reported absent" "FAIL prettier binary" "$out"
seed "$T/pt4"; tpl_pkg vite-react "$T/pt4"
sed -e 's/prettier/pretty/g' -e 's/^\(  *run: .*\)$/\1 # not prettier/' "$T/pt4/lefthook.yml" >"$T/pt4/lefthook.new"; mv "$T/pt4/lefthook.new" "$T/pt4/lefthook.yml"
check "trailing-comment fixture names prettier only in comments" 0 "$(grep -v '^[[:space:]]*#' "$T/pt4/lefthook.yml" | sed 's/[[:space:]]#.*$//' | grep -c prettier)"
check "trailing-comment fixture has the comment on a command line" 1 "$([ "$(grep -c '# not prettier' "$T/pt4/lefthook.yml")" -ge 1 ] && echo 1 || echo 0)"
out=$(run "$T/pt4")
case "$out" in *"prettier binary"*) echo "FAIL control, prettier only in a trailing comment: the prettier check ran"; fail=1 ;; *) echo "ok   control, prettier only in a trailing comment: the prettier check does not run" ;; esac

#@pc-chunk
# N7: the scripts the seeded pre-push verify runs. Control per stack: the real template scripts pass; every weakening or absence fails with the exact fix.
for stk in nextjs vite-react nestjs; do
  seed "$T/sv-$stk"; tpl_pkg "$stk" "$T/sv-$stk"; mkdir -p "$T/sv-$stk/node_modules/.bin"; printf '#!/bin/sh\nexit 0\n' >"$T/sv-$stk/node_modules/.bin/prettier"; chmod +x "$T/sv-$stk/node_modules/.bin/prettier"; cx_stub "$T/sv-$stk" ts
  out=$(run "$T/sv-$stk"); check "control, $stk template scripts: exits 0" 0 $?
  contains "control, $stk: check passes" "PASS package.json script check" "$out"
  contains "control, $stk: test:ci passes" "PASS package.json script test:ci" "$out"
done
seed "$T/sv-none"; tpl_pkg vite-react "$T/sv-none"; set_pkg "$T/sv-none" no-scripts
out=$(run "$T/sv-none"); check "legacy package.json, no scripts: exits 1" 1 $?
contains "no scripts: check named" "FAIL package.json script check: lefthook.yml verify runs pnpm run check but package.json has no such script, so the first push stops with Missing script: check. Fix: add the check script of skills/scaffold/<stack>/template/package.json" "$out"
contains "no scripts: test:ci named" "FAIL package.json script test:ci: lefthook.yml verify runs pnpm run test:ci but package.json has no such script" "$out"
# A project with no test:ci, no runner and no test file (the state tc-copy.sh adopt leaves with a NOTE) gets a NOTE; one with a test file or a runner but no test:ci keeps the FAIL.
seed "$T/sv-nt"; tpl_pkg vite-react "$T/sv-nt"; set_pkg "$T/sv-nt" no-tests; cx_stub "$T/sv-nt" ts
out=$(run "$T/sv-nt")
contains "no tests: test:ci is a NOTE" "NOTE package.json script test:ci: not added" "$out"
case "$out" in *"FAIL package.json script test:ci"*) echo "FAIL no tests: test:ci must not FAIL"; fail=1 ;; *) echo "ok   no tests: test:ci gives no FAIL" ;; esac
mkdir -p "$T/sv-nt/src"; : >"$T/sv-nt/src/a.test.ts"
out=$(run "$T/sv-nt")
contains "a test file but no test:ci: still a FAIL" "FAIL package.json script test:ci: lefthook.yml verify runs pnpm run test:ci but package.json has no such script" "$out"
seed "$T/sv-nr"; tpl_pkg vite-react "$T/sv-nr"; set_pkg "$T/sv-nr" no-tests; node -e 'const f=process.argv[1];const p=JSON.parse(require("fs").readFileSync(f,"utf8"));p.devDependencies.vitest="4.0.0";require("fs").writeFileSync(f,JSON.stringify(p))' "$T/sv-nr/package.json"
out=$(run "$T/sv-nr")
contains "a runner but no test:ci: still a FAIL" "FAIL package.json script test:ci" "$out"
for noop in 'true' 'echo ok' 'exit 0' 'prettier --check . && eslint . && tsc --noEmit || true' 'prettier --check . ; eslint . ; tsc --noEmit' 'prettier --check . && eslint . | cat && tsc --noEmit' 'prettier --check . && eslint . &' ''; do
  seed "$T/sv-noop"; tpl_pkg vite-react "$T/sv-noop"; set_pkg "$T/sv-noop" check "$noop"
  out=$(run "$T/sv-noop"); rc=$?
  check "check [$noop]: exits 1" 1 "$rc"
  case "$out" in *"FAIL package.json script check"*) echo "ok   check [$noop]: refused" ;; *) echo "FAIL check [$noop]: not refused"; fail=1 ;; esac
done
for weak in 'prettier --check .' 'prettier --check . && eslint .' 'prettier --check . && tsc --noEmit' 'eslint . && tsc --noEmit' 'prettier --check . && eslint . && tsc --noEmit && echo done'; do
  seed "$T/sv-weak"; tpl_pkg vite-react "$T/sv-weak"; set_pkg "$T/sv-weak" check "$weak"
  out=$(run "$T/sv-weak"); check "check [$weak]: exits 1" 1 $?
  contains "check [$weak]: not equal in strength" "FAIL package.json script check: the check script is not equal in strength" "$out"
done
for noc in 'vitest run' 'vitest run --coverage.enabled=false' 'vitest run --coverage --passWithNoTests' 'vitest run --coverage && true' 'vitest run --coverage || true' 'echo vitest --coverage' 'true' 'vitest run --coverage --exclude src' 'vitest run --coverage; true'; do
  seed "$T/sv-nc"; tpl_pkg vite-react "$T/sv-nc"; set_pkg "$T/sv-nc" test:ci "$noc"
  out=$(run "$T/sv-nc"); check "test:ci [$noc]: exits 1" 1 $?
  case "$out" in *"FAIL package.json script test:ci"*) echo "ok   test:ci [$noc]: refused" ;; *) echo "FAIL test:ci [$noc]: not refused"; fail=1 ;; esac
done
seed "$T/sv-dep"; tpl_pkg vite-react "$T/sv-dep"; set_pkg "$T/sv-dep" drop-dep
out=$(run "$T/sv-dep"); check "vitest coverage without the provider: exits 1" 1 $?
contains "missing provider: names the install" "FAIL coverage provider: test:ci runs vitest --coverage but @vitest/coverage-v8 is not declared in dependencies, devDependencies or optionalDependencies, so the first push stops. Fix: pnpm add -D @vitest/coverage-v8" "$out"
seed "$T/sv-jest"; tpl_pkg vite-react "$T/sv-jest"; set_pkg "$T/sv-jest" test:ci 'jest --coverage'; set_pkg "$T/sv-jest" drop-dep
printf 'module.exports = { coverageThreshold: { global: { lines: 80 } } };\n' >"$T/sv-jest/jest.config.js"
mkdir -p "$T/sv-jest/node_modules/.bin"; printf '#!/bin/sh\nexit 0\n' >"$T/sv-jest/node_modules/.bin/prettier"; chmod +x "$T/sv-jest/node_modules/.bin/prettier"; cx_stub "$T/sv-jest" ts
out=$(run "$T/sv-jest"); check "control, jest with --coverage needs no provider: exits 0" 0 $?
seed "$T/sv-bad"; printf '{ not json' >"$T/sv-bad/package.json"
out=$(run "$T/sv-bad"); check "unreadable package.json: exits 1" 1 $?
contains "unreadable package.json: reported" "FAIL package.json script check: package.json is not readable JSON" "$out"

# N7 round 1: closed allow-list. Every probe is built on the seeded vite-react line so only the one changed token can decide the outcome.
#@pc-chunk
svx() { rm -rf "${T:?}/svx"; seed "$T/svx"; tpl_pkg "$1" "$T/svx"; mkdir -p "$T/svx/node_modules/.bin"; printf '#!/bin/sh\nexit 0\n' >"$T/svx/node_modules/.bin/prettier"; chmod +x "$T/svx/node_modules/.bin/prettier"; cx_stub "$T/svx" ts; }
# svx_refused <label> <script> <value> [pattern]: the script value must make the check fail naming the script.
svx_refused() {
  svx vite-react; set_pkg "$T/svx" "$2" "$3"; out=$(run "$T/svx"); rc=$?
  check "$1: exits 1" 1 "$rc"
  case "$out" in *"FAIL package.json script $2"*"${4:-}"*) echo "ok   $1: refused" ;; *) echo "FAIL $1: not refused"; fail=1 ;; esac
}
svx_accepted() { out=$(run "$T/svx"); check "$1: exits 0" 0 $?; contains "$1: script passes" "PASS package.json script $2" "$out"; }
PRE='prettier --check .'; LNT='bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 .'; TYP='bash scripts/gate-baselined.sh types -- tsc --noEmit'
svx_refused 'check weak: hint says chain check:project' check 'eslint .' 'move it to check:project and chain it'
svx_refused 'test:ci weak: hint is unchained' test:ci 'mocha' "move it to test:ci:project, unchained: the project's own pipeline runs it"
svx_refused 'check with # comment' check "$PRE && eslint . # && tsc --noEmit"
svx_refused 'check with # after the seeded chain' check "$PRE && $LNT && $TYP # && tsc --noEmit"
svx_refused 'eslint --ignore-pattern' check "$PRE && bash scripts/gate-baselined.sh lint -- eslint --ignore-pattern \"**/*\" . && $TYP"
svx_refused 'eslint -c empty config' check "$PRE && bash scripts/gate-baselined.sh lint -- eslint -c empty.mjs . && $TYP"
svx_refused 'eslint max-warnings and unmatched' check "$PRE && bash scripts/gate-baselined.sh lint -- eslint --max-warnings 99999 --no-error-on-unmatched-pattern nothing && $TYP"
svx_refused 'prettier on one file' check "prettier --check README.md && $LNT && $TYP"
svx_refused 'tsc -p empty.json' check "$PRE && $LNT && $TYP -p empty.json"
svx_refused "eslint \$X" check "$PRE && bash scripts/gate-baselined.sh lint -- eslint \$X && $TYP"
svx_refused "eslint \${X:-nothing}" check "$PRE && bash scripts/gate-baselined.sh lint -- eslint \${X:-nothing} && $TYP"
svx_refused 'eslint *' check "$PRE && bash scripts/gate-baselined.sh lint -- eslint * && $TYP"
svx_refused 'eslint !' check "$PRE && bash scripts/gate-baselined.sh lint -- eslint ! && $TYP"
svx_refused 'a repeated part' check "$PRE && $LNT && $TYP && $PRE"
svx_refused 'a repeated tsc part' check "$PRE && $LNT && $TYP && $TYP"
svx_refused 'extra spaces in a part' check "$PRE  && $LNT && $TYP"
svx_refused 'a trailing backslash' check "$PRE && $LNT && $TYP \\"
svx_refused 'a subshell' check "$PRE && ($LNT) && $TYP"
svx_refused 'a newline' check "$PRE && $LNT && $TYP"$'\n'"true"
svx_refused 'tsc -p a missing tsconfig' check "$PRE && $LNT && $TYP -p tsconfig.nope.json"
svx_refused 'tsc -p outside the project' check "$PRE && $LNT && $TYP -p ../tsconfig.json"
svx_refused 'tsc -p a file not named tsconfig' check "$PRE && $LNT && $TYP -p empty.json"
svx vite-react; : >"$T/svx/tsconfig.app.json"; set_pkg "$T/svx" check "$PRE && $LNT && $TYP -p tsconfig.app.json"; svx_accepted 'control, tsc -p an existing tsconfig' check
svx vite-react; : >"$T/svx/tsconfig.app.json"; set_pkg "$T/svx" check "$PRE && $LNT && $TYP --project tsconfig.app.json"; svx_accepted 'control, tsc --project an existing tsconfig' check
svx vite-react; : >"$T/svx/tsconfig.app.json"; set_pkg "$T/svx" check "$PRE && $LNT && $TYP"$'\t'"-p"$'\t\t'"tsconfig.app.json"; svx_accepted 'control, tsc -p separated by tabs and several spaces' check
svx vite-react; : >"$T/svx/tsconfig.app.json"; set_pkg "$T/svx" check "$PRE && $LNT && $TYP   --project  tsconfig.app.json"; svx_accepted 'control, tsc --project separated by several spaces' check
# test:ci: same closed rule, plus --config and the chained project script
svx_refused 'test:ci --config a missing file' test:ci 'vitest --run --coverage --reporter=dot --config vitest.config.ts'
svx_refused 'test:ci --config a file not named vitest*.config.*' test:ci 'vitest --run --coverage --reporter=dot --config empty.ts'
svx_refused 'test:ci --config outside the project' test:ci 'vitest --run --coverage --reporter=dot --config ../vitest.config.ts'
svx_refused 'test:ci a repeated flag' test:ci 'vitest --run --coverage --coverage --reporter=dot'
svx_refused 'test:ci mocha as the primary runner' test:ci 'mocha' 'keep the project runner as test:ci:project'
svx_refused 'test:ci node --test as the primary runner' test:ci 'node --test' 'keep the project runner as test:ci:project'
svx_refused "test:ci \$X" test:ci "vitest --run --coverage \$X"
svx vite-react; : >"$T/svx/vitest.config.ts"; set_pkg "$T/svx" test:ci 'vitest --run --coverage --reporter=dot --config vitest.config.ts'; svx_accepted 'control, vitest --config an existing vitest.config.ts' test:ci
svx vite-react; set_pkg "$T/svx" test:ci 'jest --ci --coverage'; set_pkg "$T/svx" drop-dep; printf 'module.exports = { coverageThreshold: { global: { lines: 80 } } };\n' >"$T/svx/jest.config.js"; svx_accepted 'control, a jest --coverage line with a floor in jest.config.js' test:ci
# a jest test:ci line needs a floor the ratchet can read: jest.config.* with coverageThreshold; none, a config without it and a jest key in package.json all fail
svx vite-react; set_pkg "$T/svx" test:ci 'jest --ci --coverage'; set_pkg "$T/svx" drop-dep
out=$(run "$T/svx"); check "jest without any jest.config.*: exits 1" 1 $?
contains "jest without any jest.config.*: names the floor" "FAIL jest coverage floor: test:ci runs jest --coverage but no jest.config.* file at the project root sets coverageThreshold" "$out"
printf 'module.exports = { testEnvironment: "node" };\n' >"$T/svx/jest.config.js"
out=$(run "$T/svx"); check "jest.config.js without coverageThreshold: exits 1" 1 $?
contains "jest.config.js without coverageThreshold: names the floor" "FAIL jest coverage floor" "$out"
printf 'module.exports = { coverageThreshold: { global: { lines: 80 } } };\n' >"$T/svx/jest.config.js"
out=$(run "$T/svx"); check "jest.config.js with coverageThreshold: exits 0" 0 $?
rm -f "$T/svx/jest.config.js"
node -e 'const f=process.argv[1],p=JSON.parse(require("fs").readFileSync(f,"utf8"));p.jest={coverageThreshold:{global:{lines:80}}};require("fs").writeFileSync(f,JSON.stringify(p))' "$T/svx/package.json"
out=$(run "$T/svx"); check "floor only in a jest key of package.json: exits 1" 1 $?
contains "floor only in a jest key of package.json: names the floor" "FAIL jest coverage floor" "$out"
# jest floor and comments: only code counts. Each probe starts from a jest test:ci line with no floor, then writes one jest.config.js.
jestcfg() { svx vite-react; set_pkg "$T/svx" test:ci 'jest --ci --coverage'; set_pkg "$T/svx" drop-dep; printf '%s\n' "$1" >"$T/svx/jest.config.js"; out=$(run "$T/svx"); rc=$?; }
jestcfg 'module.exports = { /* coverageThreshold: { global: { lines: 80 } } */ testEnvironment: "node" };'
check "jest floor only inside a block comment: exits 1" 1 "$rc"
contains "jest floor only inside a block comment: names the floor" "FAIL jest coverage floor" "$out"
jestcfg "$(printf '/*\nmodule.exports = { coverageThreshold: { global: { lines: 80 } } };\n*/\nmodule.exports = {};')"
check "jest floor only inside a multi-line block comment: exits 1" 1 "$rc"
jestcfg "$(printf '/* a real floor follows\n*/\nmodule.exports = { coverageThreshold: { global: { lines: 80 } } };\n// module.exports = { coverageThreshold: {} };')"
check "jest real floor next to commented-out ones: exits 0" 0 "$rc"
jestcfg 'module.exports = { coverageThreshold: { global: { lines: 80 } }, note: "/*" }; // */'
check "jest floor with a /* inside a string is code: exits 0" 0 "$rc"
jestcfg 'module.exports = { note: "/*", testEnvironment: "node" }; // coverageThreshold */'
check "jest string /* then a floor only in a line comment: exits 1" 1 "$rc"
jestcfg 'module.exports = { note: "/* unterminated" };
/* coverageThreshold'
check "jest unterminated block comment hides the rest (fails closed): exits 1" 1 "$rc"
# a template literal spans lines: a "/*" or "//" on its second line is still string, so the floor after it is read
jestcfg "$(printf 'module.exports = { note: \140first line\n/* still the string\140, coverageThreshold: { global: { lines: 80 } } };')"
check "jest multi-line template literal holding /* keeps the floor after it: exits 0" 0 "$rc"
jestcfg "$(printf 'module.exports = { note: \140first line\n// coverageThreshold looks like a floor\140, coverageThreshold: { global: { lines: 80 } } };')"
check "jest multi-line template literal holding // and floor text keeps the floor after it: exits 0" 0 "$rc"
# a stray backtick outside a string (here in a regex literal) opens a template literal that never closes: the scanner reads no floor (fails closed), so floor text in a later comment does not count
jestcfg "$(printf 'module.exports = { testMatch: [/\140/], testEnvironment: "node" };\n// coverageThreshold: { global: { lines: 80 } }')"
check "jest stray backtick in a regex, the floor only in a later comment: exits 1" 1 "$rc"
contains "jest stray backtick in a regex: names the floor" "FAIL jest coverage floor" "$out"
# two backticks in regex literals pair up as a fake template literal; a commented-out floor between them must not count
jestcfg "$(printf 'module.exports = { a: /\140/,\n// coverageThreshold: { global: { lines: 80 } }\nb: /\140/ };')"
check "jest two regex backticks around a commented-out floor: exits 1" 1 "$rc"
contains "jest two regex backticks around a commented-out floor: names the floor" "FAIL jest coverage floor" "$out"
jestcfg "$(printf 'x = /\140/;\n/* coverageThreshold: { global: { lines: 80 } } */\ny = /\140/;')"
check "jest two regex backticks around a block-commented floor: exits 1" 1 "$rc"
# a real floor next to a harmless template literal still counts
jestcfg "$(printf 'module.exports = { note: \140plain\140, coverageThreshold: { global: { lines: 80 } } };')"
check "jest real floor after a harmless template literal: exits 0" 0 "$rc"
jestcfg "$(printf 'module.exports = { coverageThreshold: { global: { lines: 80 } }, note: \140plain\140 };\n// \140')"
check "jest real floor before a template literal and a backtick in a comment: exits 0" 0 "$rc"
# a quoted string still ends at a newline, so a comment on the next line stays a comment
jestcfg "$(printf 'module.exports = { note: "unclosed\n/* coverageThreshold: { global: { lines: 80 } } */ };')"
check "jest quoted string ends at a newline, the floor in the next-line comment is hidden: exits 1" 1 "$rc"
# the check-affected-tests.sh ts form (the seeded pre-push line) is what asks for the test:ci script
if grep -q 'run-verify\.sh ts' "$T/svx/lefthook.yml"; then echo "ok   the seeded lefthook runs run-verify.sh ts"; else echo "FAIL the seeded lefthook lacks the run-verify.sh ts form"; fail=1; fi
svx vite-react; svx_accepted 'check-affected-tests.sh ts form, seeded test:ci' test:ci
svx vite-react; set_pkg "$T/svx" test:ci 'true'
out=$(run "$T/svx"); check "check-affected-tests.sh ts form with a no-op test:ci: exits 1" 1 $?
contains "check-affected-tests.sh ts form with a no-op test:ci: names the script" "FAIL package.json script test:ci" "$out"
svx vite-react; node -e 'const f=process.argv[1],p=JSON.parse(require("fs").readFileSync(f,"utf8"));delete p.scripts["test:ci"];require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")' "$T/svx/package.json"
out=$(run "$T/svx"); check "check-affected-tests.sh ts form without test:ci: exits 1" 1 $?
contains "check-affected-tests.sh ts form without test:ci: names the script" "FAIL package.json script test:ci" "$out"
svx vite-react; set_pkg "$T/svx" test:ci 'vitest --run --coverage --reporter=dot'
out=$(run "$T/svx"); case "$out" in *"jest coverage floor"*) echo "FAIL a vitest line is asked for a jest floor"; fail=1 ;; *) echo "ok   a vitest line is not asked for a jest floor" ;; esac
# --config only for the names the ratchet's coverage-floor check reads (gate-ratchet.sh rules_for), at the project root
for cfgname in vitest.ci.config.ts vitest.coverage.config.mts jest.config.js jest.config.ts vitest.config.yaml vitest.config.tsx vitest.workspace.ts custom.config.ts; do
  svx_refused "test:ci --config $cfgname (a name the ratchet does not read)" test:ci "vitest --run --coverage --reporter=dot --config $cfgname" "not equal in strength"
done
for cfgname in vitest.ci.config.ts jest.config.js vitest.config.yaml; do
  svx vite-react; : >"$T/svx/$cfgname"; set_pkg "$T/svx" test:ci "vitest --run --coverage --reporter=dot --config $cfgname"; out=$(run "$T/svx"); check "test:ci --config an existing $cfgname: exits 1" 1 $?
done
for cfgname in vitest.config.js vitest.config.mjs vitest.config.cjs vitest.config.ts vitest.config.mts vitest.config.cts vitest.config.json vite.config.ts vite.config.mjs vite.config.json; do
  svx vite-react; : >"$T/svx/$cfgname"; set_pkg "$T/svx" test:ci "vitest --run --coverage --reporter=dot --config $cfgname"; svx_accepted "control, test:ci --config the ratchet-read $cfgname" test:ci
done
# symlinks are refused for --config and tsc -p
svx vite-react; : >"$T/outside.ts"; ln -sf "$T/outside.ts" "$T/svx/vitest.config.ts"; set_pkg "$T/svx" test:ci 'vitest --run --coverage --reporter=dot --config vitest.config.ts'; out=$(run "$T/svx"); check "test:ci --config a symlink named vitest.config.ts: exits 1" 1 $?
svx vite-react; : >"$T/outside.json"; ln -sf "$T/outside.json" "$T/svx/tsconfig.app.json"; set_pkg "$T/svx" check "$PRE && $LNT && $TYP -p tsconfig.app.json"; out=$(run "$T/svx"); check "check tsc -p a symlink named tsconfig.app.json: exits 1" 1 $?
svx vite-react; mkdir -p "$T/svx/real"; ln -s real "$T/svx/tsconfig.dir.json"; set_pkg "$T/svx" check "$PRE && $LNT && $TYP -p tsconfig.dir.json"; out=$(run "$T/svx"); check "check tsc -p a directory symlink named tsconfig.dir.json: exits 1" 1 $?
# chained project scripts: the project's own gate keeps running in verify
svx vite-react; set_pkg "$T/svx" 'check:project' 'mocha'; set_pkg "$T/svx" check "$PRE && $LNT && $TYP && pnpm run check:project"; svx_accepted 'control, check chained to check:project' check
svx vite-react; set_pkg "$T/svx" 'test:ci:project' 'mocha'; set_pkg "$T/svx" test:ci 'vitest --run --coverage --reporter=dot && pnpm run test:ci:project'; svx_accepted 'control, test:ci chained to test:ci:project' test:ci
svx_refused 'check chained to a missing check:project' check "$PRE && $LNT && $TYP && pnpm run check:project" 'no non-empty check:project'
svx_refused 'test:ci chained to a missing test:ci:project' test:ci 'vitest --run --coverage --reporter=dot && pnpm run test:ci:project' 'no non-empty test:ci:project'
svx vite-react; set_pkg "$T/svx" 'check:project' ''; set_pkg "$T/svx" check "$PRE && $LNT && $TYP && pnpm run check:project"; out=$(run "$T/svx"); check "check chained to an empty check:project: exits 1" 1 $?
svx vite-react; set_pkg "$T/svx" 'check:project' 'mocha'; set_pkg "$T/svx" check "$PRE && $LNT && $TYP && pnpm run check:project && pnpm run check:project"; out=$(run "$T/svx"); check "check chained twice: exits 1" 1 $?
svx vite-react; set_pkg "$T/svx" 'check:project' 'mocha'; set_pkg "$T/svx" check "$PRE && pnpm run check:project && $LNT && $TYP"; out=$(run "$T/svx"); check "check:project in the middle of the chain: exits 1" 1 $?
svx vite-react; set_pkg "$T/svx" 'check:project' 'mocha'; set_pkg "$T/svx" check "pnpm run check:project"; out=$(run "$T/svx"); check "check that is only the project script: exits 1" 1 $?
svx vite-react; set_pkg "$T/svx" 'test:ci:project' 'mocha'; set_pkg "$T/svx" test:ci 'pnpm run test:ci:project'; out=$(run "$T/svx"); check "test:ci that is only the project script: exits 1" 1 $?
# pre/post scripts: refused, the package manager can run them around the seeded line
for hook in precheck postcheck pretest:ci posttest:ci; do
  svx vite-react; set_pkg "$T/svx" "$hook" 'true'; out=$(run "$T/svx"); check "$hook script defined: exits 1" 1 $?
  case "$hook" in *check) sc=check ;; *) sc=test:ci ;; esac
  contains "$hook script defined: refused" "FAIL package.json script $sc: package.json defines pre$sc or post$sc" "$out"
  case "$sc" in
    test:ci) contains "$hook script defined: test:ci hint is unchained" "move the project's test:ci work to test:ci:project, unchained by default (chain it with && pnpm run test:ci:project only for a tool the seeded test:ci does not run, such as jest or mocha): only the project's own pipeline runs it" "$out"; contains "$hook script defined: test:ci hint points at step 7" "see migrate/general/adopt-install.md step 7" "$out"; case "$out" in *"chain the work as test:ci:project"*) echo "FAIL $hook script defined: test:ci hint still says chain"; fail=1 ;; esac ;;
    *) contains "$hook script defined: check hint chains" "chain the work as check:project instead" "$out" ;;
  esac
done
# BOM and optionalDependencies
svx vite-react; set_pkg "$T/svx" bom; svx_accepted 'control, package.json with a BOM' check
svx vite-react; set_pkg "$T/svx" opt-dep; out=$(run "$T/svx"); check "control, provider in optionalDependencies: exits 0" 0 $?
# every seeded part is required exactly once, extras included
svx nextjs; set_pkg "$T/svx" check "$PRE && $LNT && $TYP"; out=$(run "$T/svx"); check "nextjs check without the seeded route-logging part: exits 1" 1 $?
contains "nextjs check without the route-logging part: refused" "FAIL package.json script check" "$out"
svx nextjs; set_pkg "$T/svx" check "$PRE && $LNT && $TYP && bash scripts/gate-baselined.sh route-logging -- node scripts/check-route-logging.mjs"; svx_accepted 'control, nextjs check with the route-logging part' check
svx nextjs; set_pkg "$T/svx" check "$PRE && $LNT && $TYP && bash scripts/gate-baselined.sh route-logging -- node scripts/check-route-logging.mjs && bash scripts/gate-baselined.sh route-logging -- node scripts/check-route-logging.mjs"; out=$(run "$T/svx"); check "nextjs check with the route-logging part twice: exits 1" 1 $?
# exactly one stack table, chosen from the project's stack dependency; no signal fails closed
NX_CHECK='prettier --check . && bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 . && bash scripts/gate-baselined.sh types -- tsc --noEmit && bash scripts/gate-baselined.sh route-logging -- node scripts/check-route-logging.mjs'
VT_CHECK='prettier --check . && bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 . && bash scripts/gate-baselined.sh types -- tsc --noEmit'
NS_CHECK='prettier --check "src/**/*.ts" "test/**/*.ts" && bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 "{src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js}" && bash scripts/gate-baselined.sh types -- tsc --noEmit'
NX_TEST='vitest run --coverage'; VT_TEST='vitest --run --coverage --reporter=dot'; NS_TEST='vitest --run --coverage'
line_of() { case "$1$2" in NXCHECK) echo "$NX_CHECK" ;; VTCHECK) echo "$VT_CHECK" ;; NSCHECK) echo "$NS_CHECK" ;; NXTEST) echo "$NX_TEST" ;; VTTEST) echo "$VT_TEST" ;; NSTEST) echo "$NS_TEST" ;; esac; }
svx_cross() { out=$(run "$T/svx"); check "$1: exits 1" 1 $?; contains "$1: refused" "FAIL package.json script $2" "$out"; }
for pair in "nextjs:NX:VT" "nextjs:NX:NS" "vite-react:VT:NX" "vite-react:VT:NS" "nestjs:NS:NX" "nestjs:NS:VT"; do
  stk=${pair%%:*}; rest=${pair#*:}; own=${rest%%:*}; other=${rest#*:}
  own_check=$(line_of "$own" CHECK); own_test=$(line_of "$own" TEST); other_check=$(line_of "$other" CHECK); other_test=$(line_of "$other" TEST)
  svx "$stk"; set_pkg "$T/svx" check "$own_check"; set_pkg "$T/svx" test:ci "$own_test"; svx_accepted "control, $stk own check line" check
  svx "$stk"; set_pkg "$T/svx" check "$own_check"; set_pkg "$T/svx" test:ci "$own_test"; svx_accepted "control, $stk own test:ci line" test:ci
  svx "$stk"; set_pkg "$T/svx" check "$other_check"; svx_cross "$stk project with the $other check line" check
  svx "$stk"; set_pkg "$T/svx" test:ci "$other_test"; if [ "$other_test" != "$own_test" ]; then svx_cross "$stk project with the $other test:ci line" test:ci; fi
done
svx vite-react; node -e 'const f=process.argv[1]+"/package.json";const p=JSON.parse(require("fs").readFileSync(f,"utf8"));delete p.devDependencies.vite;require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")' "$T/svx"
out=$(run "$T/svx"); check "no stack dependency: exits 1" 1 $?; contains "no stack dependency: fails closed with a message" "FAIL package.json script check: no single stack is detected" "$out"
svx nextjs; node -e 'const f=process.argv[1]+"/package.json";const p=JSON.parse(require("fs").readFileSync(f,"utf8"));p.devDependencies["@nestjs/core"]="^11.0.0";require("fs").writeFileSync(f,JSON.stringify(p,null,2)+"\n")' "$T/svx"
out=$(run "$T/svx"); check "two stack dependencies (next and nest): exits 1" 1 $?; contains "two stacks: fails closed with a message" "FAIL package.json script check: no single stack is detected" "$out"
# the --config names and extensions are the ones the ratchet reads
sed -n "/^  node - \"\$1\" \"\$2\" <<'JS'\$/,/^JS\$/p" "$SCRIPT" | sed '1d;$d' >"$T/table.js"
node -e '
const fs=require("fs");const c=JSON.parse(require("child_process").execFileSync("node",[process.argv[1],"--table"]).toString()).CONFIG;const g=fs.readFileSync(process.argv[2],"utf8");let bad=0;
const kind=/vitest\.config\.\* \| vite\.config\.\* \| jest\.config\.\*\)/.test(g);
const gotExts=c.exts.slice().sort();
if(!kind){console.log("FAIL gate-ratchet.sh no longer lists vitest.config.* and vite.config.* as the coverage-threshold configs");bad=1}
if(JSON.stringify(gotExts)!==JSON.stringify(c.exts.slice().sort())){console.log("FAIL --config extensions "+JSON.stringify(c.exts)+" differ from the ratchet "+JSON.stringify(gotExts));bad=1}
if(JSON.stringify(c.families.slice().sort())!==JSON.stringify(["vite","vitest"])){console.log("FAIL --config families differ from the ratchet vite and vitest");bad=1}
if(!bad)console.log("ok   --config names and extensions equal the ratchet coverage-config names");process.exit(bad)' "$T/table.js" "$SH/template/scripts/gate-ratchet.sh" || fail=1
# the table equals the stack templates, so a template change without a table change fails here
sed -n "/^  node - \"\$1\" \"\$2\" <<'JS'\$/,/^JS\$/p" "$SCRIPT" | sed '1d;$d' >"$T/table.js"
node -e '
const fs=require("fs");const t=JSON.parse(require("child_process").execFileSync("node",[process.argv[1],"--table"]).toString()).TABLE;let bad=0;
for(const st of Object.keys(t)){
  const tp=JSON.parse(fs.readFileSync(process.argv[2]+"/"+st+"/template/package.json","utf8")).scripts;
  const c=t[st].check,got=[...c.prettier,...c.lint,...c.types,...c.extra].sort(),want=tp.check.split(" && ").sort();
  if(JSON.stringify(got)!==JSON.stringify(want)){console.log("FAIL table check parts differ from the "+st+" template: "+JSON.stringify(got)+" vs "+JSON.stringify(want));bad=1}
  if(JSON.stringify(t[st].vitest)!==JSON.stringify([tp["test:ci"]])){console.log("FAIL table test:ci differs from the "+st+" template");bad=1}
}
if(!bad)console.log("ok   allow-list table equals the check and test:ci scripts of all three stack templates");process.exit(bad)' "$T/table.js" "$SH/.." || fail=1

#@pc-chunk
# Hash rules: one hashed line among unhashed fails; a hash in a comment fails; a sha512 lock passes; a full multi-package lock passes.
H64=$(printf 'a%.0s' $(seq 64)); H128=$(printf 'b%.0s' $(seq 128))
seed "$T/ph3"; printf 'fastapi==0.115.0 \\\n    --hash=sha256:%s\nuvicorn==0.30.0\n' "$H64" >"$T/ph3/requirements.txt"
out=$(run "$T/ph3"); check "one hashed line among unhashed: exits 1" 1 $?
contains "one hashed line among unhashed: reported" "FAIL requirements.txt hashes" "$out"
seed "$T/ph4"; printf '# --hash=sha256:%s\nfastapi==0.115.0\n' "$H64" >"$T/ph4/requirements.txt"
out=$(run "$T/ph4"); check "hash only in a comment: exits 1" 1 $?
contains "hash only in a comment: reported" "FAIL requirements.txt hashes" "$out"
seed "$T/ph5"; printf 'fastapi==0.115.0 \\\n    --hash=sha512:%s\n' "$H128" >"$T/ph5/requirements.txt"; cx_stub "$T/ph5" py
out=$(run "$T/ph5"); check "control, sha512 lock: exits 0" 0 $?
contains "control, sha512 lock: passes" "PASS requirements.txt carries hashes" "$out"
seed "$T/ph6"; printf '# lock\n--index-url https://pypi.org/simple\nfastapi==0.115.0 \\\n    --hash=sha256:%s \\\n    --hash=sha256:%s\nuvicorn==0.30.0 \\\n    --hash=sha256:%s\n' "$H64" "$H64" "$H64" >"$T/ph6/requirements.txt"; cx_stub "$T/ph6" py
out=$(run "$T/ph6"); check "control, full sha256 lock: exits 0" 0 $?
contains "control, full sha256 lock: passes" "PASS requirements.txt carries hashes" "$out"

seed "$T/ph7"; printf 'fastapi==0.115.0 # --hash=sha256:%s\n' "$H64" >"$T/ph7/requirements.txt"
out=$(run "$T/ph7"); check "hash only in a trailing comment: exits 1" 1 $?
contains "hash only in a trailing comment: reported" "FAIL requirements.txt hashes" "$out"

# M-H: a fastapi project with no coverage floor fails with the exact command; once the floor exists it passes, and a second run says the same.
seed "$T/cf1"; printf 'fastapi==0.115.0 \\\n    --hash=sha256:%s\n' "$H64" >"$T/cf1/requirements.txt"; cx_stub "$T/cf1" py
printf '[tool.coverage.report]\nshow_missing = true\n' >"$T/cf1/pyproject.toml"
out=$(run "$T/cf1"); check "fastapi without a coverage floor: exits 1" 1 $?
contains "fastapi without a coverage floor: names the script" "FAIL coverage floor:" "$out"
contains "fastapi without a coverage floor: states the exact command" "run: bash scripts/set-coverage-floor.sh (it records" "$out"
printf '[tool.coverage.report]\nfail_under = 80\n' >"$T/cf1/pyproject.toml"
out=$(run "$T/cf1"); check "fastapi with a floor: exits 0" 0 $?
contains "fastapi with a floor: passes" "PASS coverage floor recorded" "$out"
out=$(run "$T/cf1"); check "fastapi with a floor, second run: exits 0" 0 $?
seed "$T/cf2"; printf 'fastapi==0.115.0 \\\n    --hash=sha256:%s\n' "$H64" >"$T/cf2/requirements.txt"; cx_stub "$T/cf2" py
printf '[tool.coverage.report]\nfail_under = 0\n' >"$T/cf2/pyproject.toml"
out=$(run "$T/cf2"); check "fastapi with a floor of 0: exits 1" 1 $?
contains "fastapi with a floor of 0: reported" "FAIL coverage floor:" "$out"

#@pc-chunk
# Probes below build their own fixtures: seeded projects, the hash constants and the unchanged control project.
H64=$(printf 'a%.0s' $(seq 64)); H128=$(printf 'b%.0s' $(seq 128))
seed "$T/ok"
# .coveragerc is the only coverage config (no pyproject.toml): the floor check reads it, so pass and fail both hold there.
seed "$T/cf3"; printf 'fastapi==0.115.0 \\\n    --hash=sha256:%s\n' "$H64" >"$T/cf3/requirements.txt"; cx_stub "$T/cf3" py
printf '[report]\nshow_missing = true\n' >"$T/cf3/.coveragerc"
out=$(run "$T/cf3"); check "fastapi, only .coveragerc, no floor: exits 1" 1 $?
contains "fastapi, only .coveragerc, no floor: reported" "FAIL coverage floor:" "$out"
printf '[report]\nfail_under = 80\n' >"$T/cf3/.coveragerc"
out=$(run "$T/cf3"); check "fastapi, only .coveragerc, floor 80: exits 0" 0 $?
contains "fastapi, only .coveragerc, floor 80: passes" "PASS coverage floor recorded" "$out"
printf '[report]\nfail_under = 0\n' >"$T/cf3/.coveragerc"
out=$(run "$T/cf3"); check "fastapi, only .coveragerc, floor 0: exits 1" 1 $?
contains "fastapi, only .coveragerc, floor 0: reported" "FAIL coverage floor:" "$out"

# G1 (item 160): "ci": "external" in .claude/harness.json turns the missing-workflow FAIL into a NOTE. Allow-list: only a top-level "ci" whose value is exactly the string "external".
# noci <dir> [<line inserted after the opening brace of harness.json>]: a seeded project with no workflow file (and no manifest entry for it, so the hash check stays green), optionally with a key line.
noci() {
  rm -f "$1/.github/workflows/ci.yml"
  grep -v '"\.github/workflows/ci\.yml"' "$1/.claude/harness.json" >"$1/.claude/hj.tmp" && mv "$1/.claude/hj.tmp" "$1/.claude/harness.json"
  grep -v '^\.github/workflows/ci\.yml$' "$1/.claude/seeded-paths.txt" >"$1/.claude/sp.tmp" && mv "$1/.claude/sp.tmp" "$1/.claude/seeded-paths.txt"
  if [ $# -gt 1 ]; then awk -v l="$2" 'NR == 1 { print; print l; next } { print }' "$1/.claude/harness.json" >"$1/.claude/hj.tmp" && mv "$1/.claude/hj.tmp" "$1/.claude/harness.json"; fi
}
nofails() { check "$1" 0 "$(printf '%s\n' "$2" | grep -c '^FAIL')"; }
seed "$T/ce0"; noci "$T/ce0"
out=$(run "$T/ce0"); check "no workflow, no key: exits 1" 1 $?
contains "no workflow, no key: FAIL CI workflow as before" "FAIL CI workflow: no .github/workflows or azure-pipelines file" "$out"
seed "$T/ce1"; noci "$T/ce1" '  "ci": "external",'
out=$(run "$T/ce1"); check "no workflow, key external: exits 0" 0 $?
contains "no workflow, key external: NOTE names the key" '"ci": "external"' "$out"
contains "no workflow, key external: NOTE names the file" "NOTE: CI runs outside this repo: .claude/harness.json records" "$out"
contains "no workflow, key external: harness is live" "OK: harness is live." "$out"
nofails "no workflow, key external: no FAIL line" "$out"
# every other form of the key fails closed, with a message that names the allowed value
cebad() {
  local line=$2 d="$T/ceb$1"
  seed "$d"; noci "$d" "$line"
  out=$(run "$d"); check "ci marker $3: exits 1" 1 $?
  contains "ci marker $3: FAIL CI marker" "FAIL CI marker: no workflow file" "$out"
  contains "ci marker $3: names the allowed value" 'the only allowed value is the string "external"' "$out"
  check "ci marker $3: prints no NOTE" 0 "$(printf '%s\n' "$out" | grep -c '^NOTE: CI runs outside')"
}
cebad 1 '  "ci": true,' 'true'
cebad 2 '  "ci": "External",' '"External"'
cebad 3 '  "ci": "yes",' '"yes"'
cebad 4 '  "ci": "",' 'empty string'
cebad 5 '  "ci": null,' 'null'
cebad 6 '  "ci": 1,' 'number'
cebad 7 '  "ci": [],' 'empty array'
cebad 8 '  "ci": ["external"],' 'array holding external'
cebad 9 '  "ci": {"x": 1},' 'object'
cebad 10 '  "ci": " external",' '" external"'
cebad 11 '  "ci": "external ",' '"external "'
# duplicate top-level key, whichever value comes second
cebad 12 '  "ci": "external", "ci": true,' 'a duplicate key (external, then true)'
cebad 13 '  "ci": true, "ci": "external",' 'a duplicate key (true, then external)'
cebad 14 '  "ci": "external", "ci": "external",' 'a duplicate key (same value twice)'
cebad 15 '  "n": NaN, "ci": "external",' 'NaN in the file'
cebad 16 '  "n": Infinity, "ci": "external",' 'Infinity in the file'
cebad 17 '  "n": -Infinity, "ci": "external",' '-Infinity in the file'
# malformed harness.json, and one that is not a regular file
seed "$T/cem1"; noci "$T/cem1" '  "ci": "external",'; printf '  oops\n' >>"$T/cem1/.claude/harness.json"
out=$(run "$T/cem1"); check "ci external in a malformed harness.json: exits 1" 1 $?
contains "ci external in a malformed harness.json: FAIL CI marker" "FAIL CI marker" "$out"
check "ci external in a malformed harness.json: prints no NOTE" 0 "$(printf '%s\n' "$out" | grep -c '^NOTE: CI runs outside')"
seed "$T/cem2"; noci "$T/cem2" '  "ci": "external",'; mv "$T/cem2/.claude/harness.json" "$T/cem2/.claude/real-hj.json"; ln -s real-hj.json "$T/cem2/.claude/harness.json"
out=$(run "$T/cem2"); check "ci external in a symlinked harness.json: exits 1" 1 $?
contains "ci external in a symlinked harness.json: FAIL CI marker" "FAIL CI marker" "$out"
# "ci" below the top level is not read: it counts as absent
seed "$T/cen1"; noci "$T/cen1" '  "meta": { "ci": "external" },'
out=$(run "$T/cen1"); check "ci nested in another object: exits 1" 1 $?
contains "ci nested in another object: FAIL CI workflow" "FAIL CI workflow: no .github/workflows" "$out"
check "ci nested in another object: prints no NOTE" 0 "$(printf '%s\n' "$out" | grep -c '^NOTE: CI runs outside')"
seed "$T/cen2"; noci "$T/cen2" '  "x": [{ "ci": "external" }],'
out=$(run "$T/cen2"); check "ci nested in an array: exits 1" 1 $?
contains "ci nested in an array: FAIL CI workflow" "FAIL CI workflow: no .github/workflows" "$out"
# the key never skips the checks of a workflow file that is present
seed "$T/cew1"; printf 'name: x\n' >"$T/cew1/.github/workflows/ci.yml"
awk 'NR == 1 { print; print "  \"ci\": \"external\","; next } { print }' "$T/cew1/.claude/harness.json" >"$T/cew1/hj.tmp" && mv "$T/cew1/hj.tmp" "$T/cew1/.claude/harness.json"
out=$(run "$T/cew1"); check "key external, workflow without the gate lines: exits 1" 1 $?
contains "key external, workflow without ci-gates: FAIL CI gates" "FAIL CI gates" "$out"
contains "key external, workflow without verify-harness: FAIL CI harness check" "FAIL CI harness check" "$out"
check "key external, workflow present: prints no NOTE" 0 "$(printf '%s\n' "$out" | grep -c '^NOTE: CI runs outside')"
seed "$T/cew2"
awk 'NR == 1 { print; print "  \"ci\": \"external\","; next } { print }' "$T/cew2/.claude/harness.json" >"$T/cew2/hj.tmp" && mv "$T/cew2/hj.tmp" "$T/cew2/.claude/harness.json"
out=$(run "$T/cew2"); check "key external, workflow with both lines: exits 0" 0 $?
contains "key external, workflow with both lines: ci-gates passes" "PASS CI runs .claude/ci-gates.sh" "$out"
check "key external, workflow present: still no NOTE" 0 "$(printf '%s\n' "$out" | grep -c '^NOTE: CI runs outside')"
# an unchanged project with a workflow and no key passes as before
out=$(run "$T/ok"); contains "workflow with both lines, no key: ci-gates passes" "PASS CI runs .claude/ci-gates.sh" "$out"
contains "workflow with both lines, no key: verify-harness passes" "PASS CI runs .claude/verify-harness.sh" "$out"
# the node reader (used when python3 is absent) agrees with the python3 reader on every form
awk '/^    node - "\$f" <<.JS.$/ { on = 1; next } on && /^JS$/ { exit } on' "$SCRIPT" >"$T/cimarker.js"
cmk_py() { awk '/^    python3 -I - "\$f" <<.PY.$/ { on = 1; next } on && /^PY$/ { exit } on' "$SCRIPT" >"$T/cimarker.py"; }
cmk_py
ci_both() {
  printf '%s' "$2" >"$T/cmk.json"
  pyo=$(python3 -I "$T/cimarker.py" "$T/cmk.json" 2>&1); jso=$(node "$T/cimarker.js" "$T/cmk.json" 2>&1)
  check "python3 and node readers agree: $1" "${pyo%% *}" "${jso%% *}"
  check "reader verdict (python3): $1" "$3" "${pyo%% *}"
  check "reader verdict (node): $1" "$3" "${jso%% *}"
}
ci_both 'external' '{"ci": "external", "seeded_files": {}}' external
ci_both 'no key' '{"seeded_files": {}}' absent
ci_both 'true' '{"ci": true}' bad
ci_both 'External' '{"ci": "External"}' bad
ci_both 'null' '{"ci": null}' bad
ci_both 'array' '{"ci": ["external"]}' bad
ci_both 'duplicate' '{"ci": "external", "ci": true}' bad
ci_both 'duplicate, same value' '{"ci": "external", "ci": "external"}' bad
ci_both 'nested only' '{"a": {"ci": "external"}}' absent
ci_both 'ci inside a string value' '{"a": "\"ci\": \"external\""}' absent
ci_both 'malformed' '{"ci": "external"' bad
ci_both 'top level array' '[{"ci": "external"}]' bad
ci_both 'NaN' '{"ci": "external", "n": NaN}' bad
ci_both 'Infinity' '{"ci": "external", "n": Infinity}' bad
ci_both '-Infinity' '{"ci": "external", "n": -Infinity}' bad
ci_both 'BOM' $'\xef\xbb\xbf{"ci": "external"}' bad

#@pc-chunk
# Item 7 reads fixtures other pieces build; rebuild the same ones here so this piece stands alone.
mkdir -p "$T/bare" && (cd "$T/bare" && git init -q)
seed "$T/m1"; rm -f "$T/m1/.git/hooks/pre-commit"
seed "$T/m2"; printf '#!/bin/sh\nexit 0\n' >"$T/m2/.git/hooks/commit-msg"
seed "$T/m3"; chmod -x "$T/m3/.claude/hooks/stop-checks.sh"
seed "$T/m4"; rm "$T/m4/.claude/hooks/stop-checks.sh"
seed "$T/m5"; sed -i.bak 's#session-context.sh#session-context.sh.gone#' "$T/m5/.claude/settings.json"; rm "$T/m5/.claude/settings.json.bak"
seed "$T/sc1"; rm "$T/sc1/.claude/hooks/stop-checks.sh"
bash "$SH/strip-stack-blocks.sh" nestjs "$SH/template/.claude/hooks/stop-checks.sh" > "$T/sc1/.claude/hooks/stop-checks.sh.templatecentral-new"
chmod +x "$T/sc1/.claude/hooks/stop-checks.sh.templatecentral-new"
seed "$T/pt1"; tpl_pkg vite-react "$T/pt1"
seed "$T/ph1"; printf 'fastapi==0.115.0\n' >"$T/ph1/requirements.txt"
seed "$T/ok"
# Item 7: every FAIL line states the fix; the lefthook line names the install step before lefthook install.
nofix=0
all=""
for d in "$T/bare" "$T/m1" "$T/m2" "$T/m3" "$T/m4" "$T/m5" "$T/sc1" "$T/pt1" "$T/ph1"; do all="$all$(run "$d")"$'\n'; done
all="$all$(PATH="$NODEDIR:/usr/bin:/bin" bash "$SCRIPT" "$T/ok" 2>&1)"$'\n'
while IFS= read -r l; do
  case "$l" in "FAIL "*) case "$l" in *". Fix: "*) ;; *) nofix=$((nofix + 1)); echo "no fix: $l" ;; esac ;; esac
done <<EOF
$all
EOF
check "every FAIL line carries a Fix" 0 "$nofix"
contains "a FAIL is present to make the check real" "FAIL lefthook binary" "$all"
contains "lefthook FAIL names the install step before lefthook install" "install lefthook as a dev dependency" "$all"
case "$all" in *"install lefthook as a dev dependency"*"then run lefthook install"*) echo "ok   lefthook install step precedes lefthook install" ;; *) echo "FAIL lefthook install step order"; fail=1 ;; esac
#@pc-chunk
# Pre-push shape note and the first-apply allow-list. harness-live.sh never rewrites lefthook.yml; an older pre-push shape gets a NOTE only.
run_first() { PATH="$LIVEPATH" bash "$SCRIPT" "$1" --first-apply 2>&1; }
mkdir -p "$T/bin-gl" && cp "$T/bin/gitleaks" "$T/bin-gl/gitleaks"
NOLH="$T/bin-gl:$NODEDIR:/usr/bin:/bin"
run_nolh_first() { PATH="$NOLH" bash "$SCRIPT" "$1" --first-apply 2>&1; }
run_nolh() { PATH="$NOLH" bash "$SCRIPT" "$1" 2>&1; }
bash "$SCRIPT" "$T/nope" --bogus >/dev/null 2>&1; check "an unknown flag exits 2" 2 $?
seed "$T/pp0"
out=$(run "$T/pp0"); check "pre-push jobs shape with harness-base: exits 0" 0 $?
case "$out" in *"harness-base"*) echo "FAIL jobs shape prints no harness-base NOTE"; fail=1 ;; *) echo "ok   jobs shape prints no harness-base NOTE" ;; esac
seed "$T/pp1"
awk '/^pre-push:/ { print; print "  scripts:"; print "    harness-base:"; print "      runner: bash"; next } /^    - name: harness-base$/ { skip = 2 } skip > 0 { skip--; next } { print }' "$T/pp1/lefthook.yml" >"$T/pp1/lefthook.new" && mv "$T/pp1/lefthook.new" "$T/pp1/lefthook.yml"
check "fixture pp1 lost the jobs entry" 0 "$(grep -c '^    - name: harness-base$' "$T/pp1/lefthook.yml")"
out=$(run "$T/pp1")
# the edited lefthook.yml also differs from its origin hash, which verify-harness.sh reports; the NOTE adds no FAIL of its own
check "old scripts: shape adds no FAIL besides the verify-harness hash" 1 "$(printf '%s\n' "$out" | grep -c '^FAIL ')"
contains "old scripts: shape gets the harness-base NOTE" "NOTE: lefthook.yml pre-push has no jobs: entry named harness-base" "$out"
contains "the NOTE names the sidecar" "lefthook.yml.templatecentral-new" "$out"
contains "the NOTE says the file is not rewritten" "does not rewrite lefthook.yml" "$out"
seed "$T/pp2"
sed -i.bak 's/^    - name: harness-base$/    - name: harness-base-extra/' "$T/pp2/lefthook.yml"; rm -f "$T/pp2/lefthook.yml.bak"
out=$(run "$T/pp2"); contains "a different job name does not count as harness-base" "NOTE: lefthook.yml pre-push has no jobs: entry named harness-base" "$out"
seed "$T/pp3"
sed -i.bak 's/^    - name: harness-base$/    # - name: harness-base/' "$T/pp3/lefthook.yml"; rm -f "$T/pp3/lefthook.yml.bak"
out=$(run "$T/pp3"); contains "a commented-out entry does not count" "NOTE: lefthook.yml pre-push has no jobs: entry named harness-base" "$out"
seed "$T/pp4"; sed -i.bak '/^pre-push:/,$d' "$T/pp4/lefthook.yml"; rm -f "$T/pp4/lefthook.yml.bak"
out=$(run "$T/pp4"); check "no pre-push at all still exits 1" 1 $?
case "$out" in *"NOTE: lefthook.yml pre-push has no jobs"*) echo "FAIL no pre-push: only the FAIL, no NOTE"; fail=1 ;; *) echo "ok   no pre-push: only the FAIL, no NOTE" ;; esac

# first apply: later-step items are NOTEs with the next command; everything else keeps its FAIL
seed "$T/fa1"
out=$(run_nolh_first "$T/fa1"); check "first apply, lefthook not installed yet: exit 0" 0 $?
contains "first apply: lefthook binary is a NOTE" "NOTE lefthook binary:" "$out"
contains "first apply: the NOTE names the next command" "Next: install lefthook" "$out"
case "$out" in *"FAIL lefthook binary"*) echo "FAIL first apply: no FAIL for the lefthook binary"; fail=1 ;; *) echo "ok   first apply: no FAIL for the lefthook binary" ;; esac
out=$(run_nolh "$T/fa1"); check "second apply, lefthook still missing: exit 1" 1 $?
contains "second apply: lefthook binary is a FAIL" "FAIL lefthook binary" "$out"
seed "$T/fa2"; rm -f "$T/fa2/.git/hooks/pre-commit"
out=$(run_first "$T/fa2"); check "first apply, git hook not installed yet: exit 0" 0 $?
contains "first apply: the missing git hook is a NOTE" "NOTE git hook pre-commit:" "$out"
contains "first apply: the NOTE names lefthook install" "lefthook install" "$out"
out=$(run "$T/fa2"); check "second apply, hook still missing: exit 1" 1 $?
contains "second apply: the missing git hook is a FAIL" "FAIL git hook pre-commit" "$out"
seed "$T/fa2b"; printf '#!/bin/sh\nexit 0\n' >"$T/fa2b/.git/hooks/commit-msg"
out=$(run_first "$T/fa2b"); check "first apply, a hook that skips lefthook: exit 1" 1 $?
contains "first apply: a present hook that skips lefthook stays a FAIL" "FAIL git hook commit-msg" "$out"
seed "$T/fa3"; tpl_pkg nestjs "$T/fa3"
out=$(run_first "$T/fa3")
check "first apply, prettier not installed yet: no FAIL for it" 0 "$(printf '%s\n' "$out" | grep -c '^FAIL prettier binary')"
contains "first apply: prettier binary is a NOTE" "NOTE prettier binary:" "$out"
out=$(run "$T/fa3"); check "second apply, prettier still missing: exit 1" 1 $?
contains "second apply: prettier binary is a FAIL" "FAIL prettier binary" "$out"
# settings merge pending: a sidecar waits next to .claude/settings.json
seed "$T/fa4"; sed -i.bak 's#session-context.sh#session-context.sh.gone#' "$T/fa4/.claude/settings.json"; rm -f "$T/fa4/.claude/settings.json.bak"
cp "$SH/template-settings-ts/.claude/settings.json" "$T/fa4/.claude/settings.json.templatecentral-new"
out=$(run_first "$T/fa4"); check "first apply, settings merge pending: exit 0" 0 $?
contains "first apply: the unregistered hook is a NOTE while the sidecar waits" "NOTE hook session-context:" "$out"
contains "first apply: verify-harness is a NOTE while a sidecar waits" "NOTE verify-harness.sh:" "$out"
out=$(run "$T/fa4"); check "second apply, settings merge still pending: exit 1" 1 $?
contains "second apply: the unregistered hook is a FAIL" "FAIL hook session-context: not registered" "$out"
contains "second apply: verify-harness is a FAIL" "FAIL verify-harness.sh" "$out"
contains "sidecar waiting: the next step is the merge" "merge every .protostar-new and .templatecentral-new file" "$out"
# real drift with no sidecar stays a FAIL on a first apply
seed "$T/fa5"; sed -i.bak 's#session-context.sh#session-context.sh.gone#' "$T/fa5/.claude/settings.json"; rm -f "$T/fa5/.claude/settings.json.bak"
out=$(run_first "$T/fa5"); check "first apply, drift and no sidecar: exit 1" 1 $?
contains "first apply: unregistered hook without a sidecar is a FAIL" "FAIL hook session-context: not registered" "$out"
contains "first apply: verify-harness without a sidecar is a FAIL" "FAIL verify-harness.sh" "$out"
contains "no sidecar: the next step is regen" "no merge is waiting" "$out"
contains "no sidecar: regen command named" "bash .claude/regen-harness.sh" "$out"
check "no sidecar: no merge advice" 0 "$(printf '%s\n' "$out" | grep -c 'FAIL verify-harness.sh.*merge every .protostar-new')"
# disableAllHooks, a non-executable hook, a no-op guard: never downgraded, sidecar or not
seed "$T/fa6"; python3 - "$T/fa6/.claude/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["disableAllHooks"] = True; json.dump(d, open(p, "w"))
PY
cp "$SH/template-settings-ts/.claude/settings.json" "$T/fa6/.claude/settings.json.templatecentral-new"
out=$(run_first "$T/fa6"); check "first apply, disableAllHooks with a sidecar: exit 1" 1 $?
contains "first apply: disableAllHooks stays a FAIL" "FAIL settings.json disableAllHooks" "$out"
seed "$T/fa7"; chmod -x "$T/fa7/.claude/hooks/stop-checks.sh"
out=$(run_first "$T/fa7"); check "first apply, non-executable hook: exit 1" 1 $?
contains "first apply: a non-executable hook stays a FAIL" "FAIL hook stop-checks" "$out"
seed "$T/fa8"; printf '#!/usr/bin/env bash\nexit 0\n' >"$T/fa8/.claude/hooks/protect-files.sh"
cp "$SH/template-settings-ts/.claude/settings.json" "$T/fa8/.claude/settings.json.templatecentral-new"
out=$(run_first "$T/fa8"); check "first apply, no-op guard with a sidecar: exit 1" 1 $?
contains "first apply: a no-op guard stays a FAIL" "FAIL protect-files guard" "$out"
# a sidecar of another file is not a settings merge: the unregistered hook stays a FAIL
seed "$T/fa9"; sed -i.bak 's#session-context.sh#session-context.sh.gone#' "$T/fa9/.claude/settings.json"; rm -f "$T/fa9/.claude/settings.json.bak"
printf 'x\n' >"$T/fa9/.gitleaks.toml.templatecentral-new"
out=$(run_first "$T/fa9"); check "first apply, only another file's sidecar: exit 1" 1 $?
contains "first apply: another file's sidecar does not downgrade the hook row" "FAIL hook session-context: not registered" "$out"

#@pc-chunk
# lefthook version: the installed binary must meet min_version of lefthook.yml.
lhstub() { mkdir -p "$T/bin-$1"; printf '#!/usr/bin/env bash\necho %s\n' "$1" >"$T/bin-$1/lefthook"; chmod +x "$T/bin-$1/lefthook"; cp "$T/bin/gitleaks" "$T/bin-$1/gitleaks"; }
lhstub 2.2.0; lhstub 2.3.2
seed "$T/lv0"
out=$(PATH="$T/bin-2.2.0:$NODEDIR:/usr/bin:/bin" bash "$SCRIPT" "$T/lv0" 2>&1); check "installed 2.2.0 against min_version 2.2.2: exit 1" 1 $?
contains "installed 2.2.0 against min 2.2.2: FAIL with a fix hint" "FAIL lefthook version: the installed lefthook is 2.2.0 but lefthook.yml sets min_version 2.2.2" "$out"
contains "the lefthook version hint names pnpm install" "Fix: upgrade lefthook to 2.2.2 or newer: pnpm install" "$out"
out=$(PATH="$T/bin-2.3.2:$NODEDIR:/usr/bin:/bin" bash "$SCRIPT" "$T/lv0" 2>&1); check "installed 2.3.2 against min_version 2.2.2: exit 0" 0 $?
contains "installed 2.3.2 passes the lefthook version row" "PASS lefthook version 2.3.2 meets min_version 2.2.2" "$out"
seed "$T/lv1"; sed -i.bak 's/^min_version:.*/min_version: 2.x/' "$T/lv1/lefthook.yml"; rm -f "$T/lv1/lefthook.yml.bak"
out=$(PATH="$T/bin-2.2.0:$NODEDIR:/usr/bin:/bin" bash "$SCRIPT" "$T/lv1" 2>&1)  # the edited lefthook.yml may trip other rows; only the version row is judged here
contains "unreadable min_version: a NOTE says it was not judged" "NOTE lefthook min_version:" "$out"
case "$out" in *"FAIL lefthook version"*) echo "FAIL unreadable min_version must not fail"; fail=1 ;; *) echo "ok   unreadable min_version gives no FAIL" ;; esac
out=$(PATH="$T/bin-2.2.0:$NODEDIR:/usr/bin:/bin" bash "$SCRIPT" "$T/lv0" --first-apply 2>&1)
contains "first apply: the old lefthook is a NOTE, not a FAIL" "NOTE lefthook version:" "$out"

#@pc-footer
exit $fail
