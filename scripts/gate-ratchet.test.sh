#!/usr/bin/env bash
# scripts/gate-ratchet.test.sh — tests for the seeded scripts/gate-ratchet.sh against the real seeded configs.
# Usage: bash scripts/gate-ratchet.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
RATCHET="$SH/template/scripts/gate-ratchet.sh"
FX="$REPO_ROOT/tests/fixtures/gate-ratchet"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "gate-ratchet.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "gate-ratchet.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/gr.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

git_() { git -C "$R" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false "$@"; }

# seed <stack>: a repo holding the seeded gate config of one stack, committed on main.
seed() {
  R="$T/$1"
  rm -rf "$R"
  mkdir -p "$R/.claude" "$R/scripts" "$R/.github/workflows"
  cp "$SH/template/.claude/gates.txt" "$R/.claude/gates.txt"
  cp "$SH/template/scripts/test-budget.sh" "$R/scripts/test-budget.sh"
  cp "$SH/template/.gitleaks.toml" "$R/.gitleaks.toml"
  cp "$RATCHET" "$R/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
  cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"
  cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
  cp "$SH/template/scripts/check-docs.sh" "$R/scripts/check-docs.sh"
  cp "$SH/template/.claude/comment-hygiene-patterns.txt" "$R/.claude/comment-hygiene-patterns.txt"
  for kf in allowed-licences licence-exceptions change-size-exclude bundle-budget release-age-exclude; do cp "$SH/template/.claude/$kf.txt" "$R/.claude/$kf.txt"; done
  printf '# advisory allow-list\nGHSA-aaaa-bbbb-cccc 2099-01-01 reason\n' > "$R/.claude/dep-audit-allow.txt"
  printf '# test-count floor\nmin_tests 38\n' > "$R/.claude/test-count.txt"
  printf '{}\n' > "$R/.claude/settings.json"
  cp "$SH/template/.claude/ci-gates.sh" "$SH/template/.claude/verify-harness.sh" "$R/.claude/"
  cp "$SH/template-$1/lefthook.yml" "$R/lefthook.yml"
  if [[ "$1" == ts ]]; then
    cp "$SH/../nestjs/template/eslint.config.mjs" "$SH/../nestjs/template/layers.config.mjs" "$R/" && cp "$SH/../nestjs/template/vitest.config.mts" "$R/vitest.config.ts"
    cp "$SH/template-ts/.jscpd.json" "$R/.jscpd.json"
    cp "$SH/../nestjs/template/package.json" "$R/package.json"
    cp "$SH/../nestjs/template/tsconfig.json" "$R/tsconfig.json"
    cp "$SH/../nestjs/template/pnpm-workspace.yaml" "$R/pnpm-workspace.yaml"
    cp "$SH/template/.claude/registry-hosts.txt" "$R/.claude/registry-hosts.txt"
    mkdir -p "$R/.github"
    cp "$SH/template-ci/github-ts/.github/dependabot.yml" "$R/.github/dependabot.yml"
    printf '# note\n' > "$R/.npmrc"
    printf '# note\n' > "$R/.hadolint.yaml"
    for sc in check-supply-chain check-workflows check-env-example check-dockerfile; do cp "$SH/template/scripts/$sc.sh" "$R/scripts/$sc.sh"; done
    cp "$SH/template-ci/github-ts/.github/workflows/ci.yml" "$R/.github/workflows/ci.yml"
    mkdir -p "$R/.claude/hooks" "$R/azure-pipelines"
    cp "$SH"/template-ts/.claude/hooks/protect-files.sh "$SH"/template-ts/.claude/hooks/lib-json.sh "$SH"/template/.claude/hooks/lib-stdin.sh "$R/.claude/hooks/"
    cp "$SH/template-ci/azure/azure-pipelines/templatecentral-gates.yml" "$R/azure-pipelines/templatecentral-gates.yml"
    cp "$SH/template-ci/azure-ts/azure-pipelines.yml" "$R/azure-pipelines.yml"
    python3 - "$R/vitest.config.ts" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace("thresholds: { lines: 80 },", "thresholds: { lines: 80, branches: 70 },", 1)
open(p, "w").write(s)
PY
  else
    cp "$SH/../fastapi/template/pyproject.toml" "$R/pyproject.toml"
    cp "$SH/../fastapi/template/pyrightconfig.json" "$R/pyrightconfig.json"
    cp "$SH/template-py/.jscpd.json" "$R/.jscpd.json"
    cp "$SH/template-ci/github-py/.github/workflows/ci.yml" "$R/.github/workflows/ci.yml"
    printf '\n[tool.coverage.report]\nfail_under = 80\n' >> "$R/pyproject.toml"
  fi
  git -C "$R" init -q -b main
  git_ add -A
  git_ commit -q -m base
}

# edit <file> <old> <new>: literal replace in the working tree, then commit on a branch off main.
edit() {
  git_ checkout -q -B work main
  python3 - "$R/$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if old not in s:
    sys.exit("fixture text not found: " + old)
open(p, "w").write(s.replace(old, new, 1))
PY
  git_ commit -q -am work
}

# ratchet: sets OUT and EC from running the script on the current branch against main.
ratchet() {
  OUT=$(cd "$R" && bash "$RATCHET" main 2>&1)
  EC=$?
}

# edit_more <file> <old> <new>: like edit, but stacks on the current branch.
edit_more() {
  python3 - "$R/$1" "$2" "$3" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if old not in s:
    sys.exit("fixture text not found: " + old)
open(p, "w").write(s.replace(old, new, 1))
PY
  git_ commit -q -am more
}

# ci_gate <labels>: sets OUT and EC from the CI entry point on the current branch against main.
ci_gate() {
  git_ update-ref refs/remotes/origin/main main
  OUT=$(cd "$R" && LABELS="$1" bash .claude/ci-gates.sh ratchet main 2>&1)
  EC=$?
}

# run_step <gh|ghpy|az> <base branch>: sets OUT and EC from the seeded CI ratchet step script, run in the current repo.
run_step() {
  mkdir -p "$T/rt"
  rm -f "$T/rt"/*
  git_ update-ref refs/remotes/origin/main main
  OUT=$(cd "$R" && BASE_REF="$2" SYSTEM_PULLREQUEST_TARGETBRANCH="refs/heads/$2" RUNNER_TEMP="$T/rt" AGENT_TEMPDIRECTORY="$T/rt" LABELS="" bash "$T/step-$1.sh" 2>&1)
  EC=$?
  LEFT=$(find "$T/rt" -type f | wc -l | tr -d ' ')
}

# weakens <file> <old> <new> <fragments...>: the edit must exit 1 and name the file, old and new values.
weakens() {
  local file=$1 old=$2 new=$3 label=$4 frag
  shift 4
  edit "$file" "$old" "$new"
  ratchet
  check 1 "$EC" "$label: exits 1 ($OUT)"
  has "$file" "$OUT" "$label: names the file"
  for frag in "$@"; do has "$frag" "$OUT" "$label: reports $frag"; done
}

# drop <file>: delete a tracked file on a branch off main.
drop() {
  git_ checkout -q -B work main
  git_ rm -q "$1"
  git_ commit -q -m drop
}

# passes <file> <old> <new> <label>: a tightening or unrelated edit must exit 0.
passes() {
  edit "$1" "$2" "$3"
  ratchet
  check 0 "$EC" "$4: exits 0 ($OUT)"
}

# add_file <path> <content>: a new file on a branch off main.
add_file() {
  git_ checkout -q -B work main
  mkdir -p "$(dirname "$R/$1")"
  printf '%s\n' "$2" > "$R/$1"
  git_ add -A
  git_ commit -q -m add
}

# expect <exit code> <label> <fragments...>: run the ratchet on the current branch and check its exit code and output.
expect() {
  local want=$1 label=$2 frag
  shift 2
  ratchet
  check "$want" "$EC" "$label: exits $want ($OUT)"
  for frag in "$@"; do has "$frag" "$OUT" "$label: reports $frag"; done
}

# Config holes: each probe has a clean control that must pass. GR_ONLY=holes runs only this section; it prints one line per case.
holes_cases() {
  local sel hts
  hc() { echo "gate-ratchet.test: holes: $1"; }

  hc "ts controls"
  seed ts
  hts=$(git_ rev-parse HEAD)
  reseed() { git_ checkout -q -f -B main "$1" && git_ clean -fdq; }
  git_ checkout -q -B work main
  expect 0 "holes: unchanged TS config passes"
  passes pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 20160" "holes: tightened pnpm workspace"
  passes tsconfig.json '"noImplicitOverride": true,' '"noImplicitOverride": true,
    "noImplicitReturns": true,' "holes: tightened tsconfig"
  passes eslint.config.mjs "['error', 15]" "['error', 10]" "holes: tightened eslint limit"

  hc "blockExoticSubdeps"
  weakens pnpm-workspace.yaml "blockExoticSubdeps: true" "blockExoticSubdeps: false" "holes: blockExoticSubdeps false" "blockExoticSubdeps"
  weakens pnpm-workspace.yaml "blockExoticSubdeps: true" '"blockExoticSubdeps": false' "holes: blockExoticSubdeps quoted key false" "blockExoticSubdeps"
  weakens pnpm-workspace.yaml "blockExoticSubdeps: true" "blockExoticSubdeps: true
ignoreScripts: false" "holes: ignoreScripts false" "ignoreScripts"
  passes pnpm-workspace.yaml "blockExoticSubdeps: true" "blockExoticSubdeps: true
ignoreScripts: true" "holes: ignoreScripts true"
  passes pnpm-workspace.yaml "blockExoticSubdeps: true" "'blockExoticSubdeps': true" "holes: blockExoticSubdeps quoted key true"
  for v in no off 0 '~' '!!bool false' null; do
    edit pnpm-workspace.yaml "blockExoticSubdeps: true" "blockExoticSubdeps: $v"
    expect 2 "holes: blockExoticSubdeps $v is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  done
  edit pnpm-workspace.yaml "blockExoticSubdeps: true" "strictDepBuilds: no
blockExoticSubdeps: true"
  expect 2 "holes: strictDepBuilds no is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  edit pnpm-workspace.yaml "blockExoticSubdeps: true" "blockExoticSubdeps: true
nested:
  blockExoticSubdeps: false"
  expect 2 "holes: nested blockExoticSubdeps is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  edit pnpm-workspace.yaml "blockExoticSubdeps: true" "{blockExoticSubdeps: false}"
  expect 2 "holes: flow-style blockExoticSubdeps is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  passes pnpm-workspace.yaml "blockExoticSubdeps: true" "# blockExoticSubdeps: false
blockExoticSubdeps: true" "holes: blockExoticSubdeps false only in a comment"

  hc "tsconfig files"
  weakens tsconfig.json '"include": [' '"files": [], "include": [' "holes: tsconfig empty files list" "files"
  passes tsconfig.json '"include": [' '"files": ["src/main.ts"], "include": [' "holes: tsconfig files with an entry"
  weakens tsconfig.json '"include": [' '"files": [ /* none */ ], "include": [' "holes: tsconfig files list holding only a comment" "files"
  weakens tsconfig.json '"include": [' '"files": [""], "include": [' "holes: tsconfig files list holding only an empty string" "files"

  hc "npmrc switches"
  for v in 'ignore-scripts="false"' "ignore-scripts='false'" " Ignore-Scripts = false"; do
    weakens .npmrc "# note" "# note
$v" "holes: npmrc $v" "ignore-scripts=false"
  done
  for v in 'ignore-scripts=0' 'ignore-scripts=no' 'ignore-scripts=off' 'ignore-scripts=' 'ignore-scripts' 'dangerously-allow-all-builds=1' 'dangerously-allow-all-builds=yes' 'dangerously-allow-all-builds='; do
    edit .npmrc "# note" "# note
$v"
    expect 2 "holes: npmrc $v is unreadable" "UNREADABLE .npmrc" "fail closed"
  done
  for v in 'ignore-scripts="tr"ue' "ignore-scripts=\"true'" 'ignore-scripts=tr"ue"'; do
    edit .npmrc "# note" "# note
$v"
    expect 2 "holes: npmrc $v is unreadable" "UNREADABLE .npmrc" "fail closed"
  done
  weakens .npmrc "# note" '# note
"ignore-scripts"="false"' "holes: npmrc quoted key and value false" "ignore-scripts=false"
  passes .npmrc "# note" '# note
dangerously-allow-all-builds="false"' "holes: npmrc quoted dangerously-allow-all-builds false stays a pass"
  passes .npmrc "# note" "# note
ignore-scripts='true'" "holes: npmrc single-quoted ignore-scripts true stays a pass"
  weakens .npmrc "# note" '# note
dangerously-allow-all-builds="true"' "holes: npmrc dangerously-allow-all-builds quoted true" "dangerously-allow-all-builds=true"
  weakens .npmrc "# note" "# note
dangerously-allow-all-builds=true" "holes: npmrc dangerously-allow-all-builds true" "dangerously-allow-all-builds=true"
  for v in 'ignore-scripts=true' 'ignore-scripts="true"' 'dangerously-allow-all-builds=false' '# ignore-scripts=false' '; ignore-scripts=0'; do
    passes .npmrc "# note" "# note
$v" "holes: npmrc $v"
  done

  hc "pnpm escaped key"
  edit pnpm-workspace.yaml "blockExoticSubdeps: true" '"blockExoticSubdeps": true
"ignore\x53cripts": false'
  expect 2 "holes: pnpm escaped switch key is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  passes pnpm-workspace.yaml "blockExoticSubdeps: true" '"blockExoticSubdeps": true
"ignoreScripts": true' "holes: pnpm double-quoted switch keys without an escape"
  edit pnpm-workspace.yaml "blockExoticSubdeps: true" 'blockExoticSubdeps: true
nested:
  "ignore\x53cripts": false'
  expect 2 "holes: pnpm indented escaped switch key is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  edit pnpm-workspace.yaml "blockExoticSubdeps: true" "blockExoticSubdeps: true
'ignore\\x53cripts': false"
  expect 2 "holes: pnpm single-quoted key with a backslash is unreadable" "UNREADABLE pnpm-workspace.yaml" "fail closed"
  passes pnpm-workspace.yaml "blockExoticSubdeps: true" 'blockExoticSubdeps: true
# "ignore\x53cripts": false' "holes: pnpm escaped key only in a comment"

  weakens tsconfig.json '"include": [' '"files": [], "include": [' "holes: tsconfig plain files key control" "files"
  edit tsconfig.json '"include": [' '"fil\u0065s": [], "include": ['
  expect 2 "holes: tsconfig escaped top-level key is unreadable" "UNREADABLE tsconfig.json" "fail closed"
  edit tsconfig.json '"include": [' '"compilerOptions": { "str\u0069ct": false }, "include": ['
  expect 2 "holes: tsconfig nested compilerOptions escaped key is unreadable" "UNREADABLE tsconfig.json" "fail closed"

  hc "second vitest config"
  add_file vitest.unit.config.ts "export default { test: { coverage: { thresholds: { lines: 1 } } } };"
  expect 1 "holes: new second vitest config" "vitest.unit.config.ts"
  add_file vitest.config.e2e.mts "export default {};"
  expect 0 "holes: new e2e vitest config keeps its old route"
  reseed "$hts"
  git_ checkout -q -B work main
  printf 'export default { test: { coverage: { thresholds: { lines: 80 } } } };\n' > "$R/vitest.unit.config.ts"
  git_ add -A; git_ commit -q -m "second config"; git_ checkout -q -B main work
  weakens vitest.unit.config.ts "lines: 80" "lines: 1" "holes: threshold lowered in a second vitest config" "was 80" "now 1"
  passes vitest.unit.config.ts "lines: 80" "lines: 90" "holes: threshold raised in a second vitest config"

  hc "vitest config renamed"
  reseed "$hts"
  git_ checkout -q -B work main
  git_ mv vitest.config.ts vitest.main.config.ts
  git_ commit -q -m rename
  expect 1 "holes: renamed vitest config is a removal" "vitest.config.ts" "now removed"

  hc "allowEmptyCatch"
  reseed "$hts"
  weakens eslint.config.mjs "// @ts-check" "// @ts-check
const noEmpty = { rules: { 'no-empty': ['error', { allowEmptyCatch: true }] } };" "holes: no-empty allowEmptyCatch true" "allow-empty-catch"
  passes eslint.config.mjs "// @ts-check" "// @ts-check
const noEmpty = { rules: { 'no-empty': ['error', { allowEmptyCatch: false }] } };" "holes: no-empty allowEmptyCatch false"
  ne() { printf '// @ts-check\nconst opts = { allowEmptyCatch: true };\nconst base = {};\nconst noEmpty = { rules: { %s } };' "$1"; }
  weakens eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { 'allowEmptyCatch': true }]")" "holes: no-empty quoted allowEmptyCatch" "allow-empty-catch"
  weakens eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { allowEmptyCatch: !0 }]")" "holes: no-empty allowEmptyCatch !0" "allow-empty-catch"
  weakens eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { allowEmptyCatch: /* x */ true }]")" "holes: no-empty allowEmptyCatch after a comment" "allow-empty-catch"
  weakens eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { x: { y: 1 }, allowEmptyCatch: true }]")" "holes: no-empty allowEmptyCatch after a nested object" "allow-empty-catch"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { 'allowEmptyC\\atch': true }]")"
  expect 2 "holes: no-empty identity-escaped key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { \"allowEmpty\\Catch\": true }]")"
  expect 2 "holes: no-empty double-quoted identity-escaped key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { 'allowEmpty\\
Catch': true }]")"
  expect 2 "holes: no-empty key with a line continuation is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-em\\u0070ty': ['error', { allowEmptyCatch: true }]")"
  expect 2 "holes: escaped no-empty rule name is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-em\\u0070ty': level")"
  expect 2 "holes: escaped rule name with a variable value is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-em\\u0070ty': [level, {}]")"
  expect 2 "holes: escaped rule name with a non-literal array value is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "\`no-em\\u0070ty\`: 'off'")"
  expect 2 "holes: escaped rule name in a backtick-quoted key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "[\`no-\\x65mpty\`]: 'off'")"
  expect 2 "holes: escaped rule name in a backtick computed key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "\"no-em\\u0070ty\": 0")"
  expect 2 "holes: escaped double-quoted rule name at a numeric severity is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-em\\u0070ty': 'off'")"
  expect 2 "holes: escaped rule name at a string severity is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'x': 1, 'a:b\\x65': level")"
  expect 2 "holes: escaped rule name with a colon before the escape is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  passes eslint.config.mjs "// @ts-check" "// @ts-check
const cond = true;
const msg = { m: cond ? 'a\\\\b' : 'c' };
const pick = [cond ? 'a\\\\b' : 'c'];
const noEmpty = { rules: { 'no-empty': 'error' } };" "holes: a ternary branch holding a backslash string is not a rule name"
  # A rules key the reader cannot resolve to one rule name fails closed: a computed key that is not one plain quoted string, a getter or a method.
  ck() { printf '// @ts-check\nconst c = true;\nconst k = "no-empty";\nconst noEmpty = { rules: { %s } };' "$1"; }
  edit eslint.config.mjs "// @ts-check" "$(ck "[c ? 'no-inline-comm\\x65nts' : 'zz']: 'off'")"
  expect 2 "holes: a ternary computed key holding an escape is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "[c ? 'no-empty' : 'x']: 'off'")"
  expect 2 "holes: a ternary computed key naming no-empty is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "[c ? 'no-inline-comments' : 'zz']: 'off'")"
  expect 2 "holes: a plain ternary computed key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "['no-em' + 'pty']: 'off'")"
  expect 2 "holes: a concatenated computed key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "[k]: 'off'")"
  expect 2 "holes: a variable computed key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "[('no-empty')]: 'off'")"
  expect 2 "holes: a parenthesised computed key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst c = true;\nconst s = `x ${ { [c ? "no-empty" : "zz"]: 1 } }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a computed key inside a template substitution is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst name = "a";\nconst s = `hello ${name}`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 0 "holes: an ordinary template literal passes"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst k = "a";\nconst s = `x ${ "}" + { [k]: 1 } }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a double-quoted } inside a substitution does not end the scan" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst k = "a";\nconst s = `x ${ '"'}'"' + { [k]: 1 } }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a single-quoted } inside a substitution does not end the scan" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst s = `x ${ {a:1}.a }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a nested object substitution stays unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst x = 1;\nconst s = `x ${ x /* } */ + {a:1}.a }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a } inside a block comment in a substitution is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst x = "a";\nconst s = `x ${ /}/.test(x) ? {a:1} : 2 }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a } inside a regex literal in a substitution is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst x = 1;\nconst s = `x ${ x // }\n + {a:1}.a }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a } inside a line comment in a substitution is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst d = 2;\nconst s = `x ${'"'*/'"'.repeat(d)}`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 0 "holes: a quoted / inside a substitution passes"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst x = "a";\nconst s = `x ${ /\\}/.test(x) }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: an escaped } inside a regex literal in a substitution is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst a = 1;\nconst b = 2;\nconst s = `x ${ a } ${ `nested ${b}` }`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 2 "holes: a nested template in a substitution stays unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst s = `a/b`;\nconst u = `https://x.test/p/${"q"}`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 0 "holes: a / outside any substitution passes"
  # shellcheck disable=SC2016 # the ${...} is test input text, not shell expansion
  edit eslint.config.mjs "// @ts-check" "$(printf '// @ts-check\nconst s = `plain`;\nconst noEmpty = { rules: { "no-empty": "error" } };')"
  expect 0 "holes: a template literal with no substitution passes"
  edit eslint.config.mjs "// @ts-check" "$(ck "[c && 'no-empty']: 'off'")"
  expect 2 "holes: an && computed key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "[\`no-\${'empty'}\`]: 'off'")"
  expect 2 "holes: a template computed key with an expression is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "get 'no-empty'() { return 'off'; }")"
  expect 2 "holes: a getter rules key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "'no-empty'() { return 'off'; }")"
  expect 2 "holes: a method rules key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ck "\"a'b\\x65\": 0")"
  expect 2 "holes: an escaped double-quoted key holding an apostrophe is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  weakens eslint.config.mjs "// @ts-check" "$(ck "[\`no-empty\`]: 'off'")" "holes: a plain backtick computed key is read like the literal key" "no-empty"
  weakens eslint.config.mjs "// @ts-check" "$(ck "['no-empty']: 'off'")" "holes: a plain quoted computed key is read like the literal key" "no-empty"
  passes eslint.config.mjs "// @ts-check" "$(ck "['no-empty']: 'error'")" "holes: a plain quoted computed key at error passes like the literal key"
  passes eslint.config.mjs "// @ts-check" "$(ck "[\"no-empty\"]: 'error', eqeqeq: ['error', 'always']")" "holes: a plain double-quoted computed key next to a bare key passes"
  # A rules object is found however much whitespace or comment sits between rules: and its {.
  pk() { printf '// @ts-check\nconst c = true;\nconst k = "no-empty";\nconst noEmpty = { rules:%s{ %s } };' "$1" "$2"; }
  edit eslint.config.mjs "// @ts-check" "$(pk " /* pad pad pad pad pad pad pad pad pad pad */ " "[c ? 'no-inline-comm\\x65nts' : k]: 'off'")"
  expect 2 "holes: a block comment between rules: and { does not hide a computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(pk " /* pad pad pad pad pad pad pad pad pad pad */ " "[c ? 'no-inline-comm\\x65nts' : 'zz']: 'off'")"
  expect 2 "holes: a block comment between rules: and { does not turn a computed key into a plain rule" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(pk " /* a much longer comment that runs well past forty characters before the brace opens */ " "[k]: 'off'")"
  expect 2 "holes: a long comment between rules: and { does not hide a variable key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(pk "$(printf '%60s' '')" "[k]: 'off'")"
  expect 2 "holes: 60 spaces between rules: and { do not hide a variable key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(pk "$(printf '\n  // a line comment that is longer than forty characters in all\n  ')" "[k]: 'off'")"
  expect 2 "holes: a newline and a line comment between rules: and { do not hide a variable key" "UNREADABLE eslint.config.mjs" "fail closed"
  # A computed key anywhere in the file is judged, not only one directly inside a rules object: every route to a rules object fails closed.
  wk() { printf '// @ts-check\nconst c = true;\nconst k = "no-empty";\nconst noEmpty = { %s };' "$1"; }
  edit eslint.config.mjs "// @ts-check" "$(wk "rules: ({ [c ? 'no-inline-comm\\x65nts' : k]: 'off' })")"
  expect 2 "holes: paren object hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "rules: { ...{ [c ? 'no-inline-comm\\x65nts' : k]: 'off' } }")"
  expect 2 "holes: spread object hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "rules: { a: 'error', ...{ [c ? 'no-inline-comm\\x65nts' : k]: 'off' } }")"
  expect 2 "holes: spread after a key hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "rules: c ? { [c ? 'no-inline-comm\\x65nts' : k]: 'off' } : {}")"
  expect 2 "holes: ternary branch hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "rules: Object.assign({}, { [c ? 'no-inline-comm\\x65nts' : k]: 'off' })")"
  expect 2 "holes: Object.assign hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "rules: [{ [c ? 'no-inline-comm\\x65nts' : k]: 'off' }][0]")"
  expect 2 "holes: array index hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "['rules']: { [c ? 'no-inline-comm\\x65nts' : k]: 'off' }")"
  expect 2 "holes: computed rules key hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(wk "\`rules\`: { [c ? 'no-inline-comm\\x65nts' : k]: 'off' }")"
  expect 2 "holes: backtick rules key hides no computed key" "UNREADABLE eslint.config.mjs" "fail closed"
  passes eslint.config.mjs "// @ts-check" "// @ts-check
const k = 'no-empty';
const noEmpty = { prerules: { [k]: 1 }, myRules: { [k]: 1 }, rules: { 'no-empty': 'error' } };" "holes: a key that only ends in rules is not a rules object"
  weakens eslint.config.mjs "// @ts-check" "$(pk " /* a much longer comment that runs well past forty characters before the brace opens */ " "'no-empty': 'off'")" "holes: a plain rule after a long comment between rules: and { still weakens" "no-empty"
  weakens eslint.config.mjs "// @ts-check" "$(ne "'no-empty': 0")" "holes: the same rule name written plainly and switched off still weakens" "no-empty"
  passes eslint.config.mjs "// @ts-check" "$(ne "'no-empty': 'error'")" "holes: the same rule name written plainly at error passes"
  passes eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { 'allowEmptyCatch': false }]")" "holes: no-empty quoted key false passes"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { \\u0061llowEmptyCatch: true }]")"
  expect 2 "holes: no-empty unicode-escaped key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { 'allow\\x45mptyCatch': true }]")"
  expect 2 "holes: no-empty hex-escaped quoted key is unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  weakens eslint.config.mjs "// @ts-check" "$(ne "'no-empty': [2, { allowEmptyCatch: true }]")" "holes: no-empty numeric severity allowEmptyCatch true" "allow-empty-catch"
  passes eslint.config.mjs "// @ts-check" "$(ne "'no-empty': [2, { allowEmptyCatch: false }]")" "holes: no-empty numeric severity allowEmptyCatch false"
  passes eslint.config.mjs "// @ts-check" "$(ne "'no-empty': [2]")" "holes: no-empty numeric severity only"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', opts]")"
  expect 2 "holes: no-empty options by variable are unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error', { ...base }]")"
  expect 2 "holes: no-empty options with a spread are unreadable" "UNREADABLE eslint.config.mjs" "fail closed"
  edit eslint.config.mjs "// @ts-check" "$(ne "'no-empty': ['error']")"
  expect 0 "holes: no-empty with severity only passes"

  hc "unreadable effective eslint config"
  reseed "$hts"
  cp "$SH/template-ts/scripts/eslint-effective.mjs" "$R/scripts/eslint-effective.mjs"
  git_ add -A; git_ commit -q -m helper
  edit eslint.config.mjs "['error', 15]" "['error', 10]"
  expect 2 "holes: no installed eslint is unreadable, never a pass" "UNREADABLE eslint.config.mjs" "fail closed"

  hc "malformed tsconfig"
  reseed "$hts"
  edit tsconfig.json '"compilerOptions": {' 'oops: 1, "compilerOptions": {'
  expect 2 "holes: malformed tsconfig fails closed" "UNREADABLE tsconfig.json"

  hc "python controls"
  seed py
  git_ checkout -q -B work main
  expect 0 "holes: unchanged Python config passes"
  passes pyproject.toml '"TID251", "TID252",' '"TID251", "TID252", "ANN",' "holes: ruff select gains a family"
  sel='"E4", "E7", "E9", "F", "I",'
  weakens pyproject.toml "$sel" '"E4", "E7", "E9", "F",' "holes: ruff select loses a family" "select 'I'"
  weakens pyproject.toml "$sel" '"E4",' "holes: ruff select narrowed" "select 'E7'"
  hc "pyright"
  edit pyrightconfig.json '"venvPath": ".",' '"venvPath": ".", oops: 1, "reportMissingImports": "none",'
  expect 2 "holes: malformed pyrightconfig fails closed" "UNREADABLE pyrightconfig.json"
  git_ checkout -q -B work main
  printf '{ "typeCheckingMode": "strict"\n' > "$R/pyrightconfig.json"
  git_ commit -q -am truncated
  expect 2 "holes: truncated pyrightconfig fails closed" "UNREADABLE pyrightconfig.json"
  passes pyrightconfig.json '"typeCheckingMode": "strict"' '"typeCheckingMode": "strict", "reportMissingImports": "error"' "holes: pyright gains a report setting"
  edit pyrightconfig.json '"typeCheckingMode": "strict"' '"typeCheckingMode": "strict", "reportMissingImp\u006frts": "none"'
  expect 2 "holes: pyright escaped key is unreadable" "UNREADABLE pyrightconfig.json" "fail closed"
}

holes_cases
if [[ "${GR_ONLY:-}" == holes ]]; then
  echo "gate-ratchet.test: $PASS passed, $FAIL failed"
  [[ "$FAIL" -eq 0 ]]
  exit
fi

TAB=$(printf '\t')
NEWSHA=$(printf 'a%.0s' {1..40})
seed ts
ratchet
check 0 "$EC" "unchanged branch passes ($OUT)"
git_ checkout -q -B work main
ratchet
check 0 "$EC" "branch equal to main passes ($OUT)"

weakens eslint.config.mjs "['error', 15]" "['error', 25]" "complexity limit raised" "was 15" "now 25"
weakens eslint.config.mjs "['error', 15]" "['warn', 15]" "complexity severity downgraded" "was error" "now warn"
weakens eslint.config.mjs "      'sonarjs/cognitive-complexity': ['error', 15],
" "" "complexity rule removed (adopted-project guard)" "sonarjs/cognitive-complexity" "now removed"
weakens eslint.config.mjs "'sonarjs/cognitive-complexity': ['error', 15]" "'sonarjs/cognitive-complexity': 'off'" "complexity rule turned off" "sonarjs/cognitive-complexity" "now off"
weakens eslint.config.mjs "'sonarjs/no-commented-code': 'error'" "'sonarjs/no-commented-code': 'off'" "rule turned off" "sonarjs/no-commented-code" "was error" "now off"
weakens eslint.config.mjs "      'sonarjs/no-commented-code': 'error',
" "" "rule removed" "sonarjs/no-commented-code" "now removed"
weakens eslint.config.mjs "'sonarjs/todo-tag': 'warn'" "'sonarjs/todo-tag': 'off'" "warn lowered to off" "sonarjs/todo-tag" "now off"
weakens eslint.config.mjs "    ignores: [
      'eslint.config.mjs'," "    ignores: [
      'src/legacy/**',
      'eslint.config.mjs'," "new eslint ignore" "src/legacy/**"
weakens eslint.config.mjs "  eslint.configs.recommended,
" "" "eslint preset dropped" "eslint.configs.recommended"
weakens vitest.config.ts "lines: 80" "lines: 60" "coverage threshold lowered" "was 80" "now 60"
weakens vitest.config.ts "branches: 70" "branches: 0" "branch threshold zeroed" "was 70" "now 0"
weakens vitest.config.ts "exclude: ['**/*.{test,spec}.ts'," "exclude: ['src/big/**', '**/*.{test,spec}.ts'," "new coverage exclude" "src/big/**"
weakens vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "" "coverage thresholds removed" "coverage-lines" "now removed"
weakens .jscpd.json '"threshold": 3' '"threshold": 5' "duplication limit raised" "was 3" "now 5"
weakens .jscpd.json '"ignore": [' '"ignore": ["src/gen/**", ' "new jscpd ignore" "src/gen/**"
weakens .gitleaks.toml "'''\\.env\\.example\$''',
" "'''\\.env\\.example\$''',
  '''fixtures/.*''',
" "new gitleaks allowlist path" "fixtures/.*"
weakens .gitleaks.toml "useDefault = true" "useDefault = false" "gitleaks default rules off" "useDefault"
weakens .claude/gates.txt "deps|-|ci-gates.sh deps
" "" "gate removed from the manifest" "gate 'deps'" "now removed"
weakens .claude/gates.txt "secrets|gitleaks|ci-gates.sh secrets" "secrets|-|ci-gates.sh secrets" "gate dropped from lefthook" "gate-in-lefthook" "secrets"
weakens scripts/test-budget.sh "TEST_BUDGET_MAX_RATIO-35}" "TEST_BUDGET_MAX_RATIO-50}" "test ratio raised" "was 35" "now 50"
weakens .github/workflows/ci.yml "--fail-under=80" "--fail-under=50" "diff coverage lowered" "was 80" "now 50"

edit .jscpd.json '"threshold": 3' '"threshold": 2'
git_ rm -q .jscpd.json
git_ commit -q -m "drop jscpd"
ratchet
check 1 "$EC" "deleted config file: exits 1 ($OUT)"
has ".jscpd.json" "$OUT" "deleted config file: names it"

passes eslint.config.mjs "['error', 15]" "['error', 10]" "complexity limit lowered"
passes .jscpd.json '"threshold": 3' '"threshold": 2' "duplication limit lowered"
passes vitest.config.ts "lines: 80" "lines: 90" "coverage threshold raised"
passes scripts/test-budget.sh "TEST_BUDGET_MAX_RATIO-35}" "TEST_BUDGET_MAX_RATIO-30}" "test ratio lowered"
passes .github/workflows/ci.yml "--fail-under=80" "--fail-under=90" "diff coverage raised"
passes eslint.config.mjs "'sonarjs/todo-tag': 'warn'" "'sonarjs/todo-tag': 'error'" "rule upgraded"
passes eslint.config.mjs "      'sonarjs/no-commented-code': 'error'," "      'sonarjs/no-commented-code': 'error',
      'no-debugger': 'error'," "rule added"
passes eslint.config.mjs "// @ts-check" "// @ts-check
// ignores: ['src/commented/**']" "ignore inside a comment"
passes .gitleaks.toml "description = \"Known non-secrets\"" "description = \"Known non-secrets and lockfiles\"" "gitleaks description edit"
passes .claude/gates.txt "secrets|gitleaks|ci-gates.sh secrets" "secrets|gitleaks|ci-gates.sh secrets
extra|-|ci-gates.sh extra" "gate added"

edit eslint.config.mjs "    ignores: [
      'eslint.config.mjs'," "    ignores: [
      'eslint.config.mjs"
ratchet
check 2 "$EC" "broken eslint config: exits 2 ($OUT)"
has "UNREADABLE eslint.config.mjs" "$OUT" "broken eslint config: names the file"
weakens eslint.config.mjs "from './layers.config.mjs'" "from './vitest.config.ts'" "layers import repointed to another tracked file" "local-import"
# An eslint config that can load code the ratchet does not read fails closed. Each probe adds one line to the seeded config.
probe() { # probe <label> <text>
  edit eslint.config.mjs "// @ts-check" "// @ts-check
$2"
  ratchet
  check 2 "$EC" "load-code probe $1: exits 2 ($OUT)"
  has "UNREADABLE eslint.config.mjs" "$OUT" "load-code probe $1: names the file"
}
probe "import call" "const a = await import('./x.mjs');"
probe "import call, space" "const a = import  (x);"
probe "import call, newline" "const a = import
('./x.mjs');"
probe "require" "const r = require('./x.cjs');"
probe "createRequire" "const c = createRequire(url);"
probe "eval" "eval('1');"
probe "Function" "const f = new Function('return 1');"
probe "import.meta.resolve" "const m = import.meta.resolve('./x');"
probe "process.binding" "process.binding('fs');"
probe "module.constructor" "module.constructor._load('x');"
probe "token in a comment" "// loads import() later"
probe "backtick source" "import q from \`./x.mjs\`;"
probe "joined source" "import q from ['.', '/x.mjs'].join('');"
probe "multi-line import, backtick source" "import {
  a,
  b
}
from \`./x.mjs\`;"
probe "from after a brace, source on the next line" "import { a } from
\`./x.mjs\`;"
probe "export star, backtick source" "export * from \`./x.mjs\`;"
probe "export star, identifier source" "export * from someVar;"
passes eslint.config.mjs "// @ts-check" "// @ts-check
const a = Array.from({ length: 2 });" "Array.from is not an import source"
passes eslint.config.mjs "// @ts-check" "// @ts-check
const o = { from: 1 }; // loads rules from here" "from as a key or in prose is not an import source"
passes eslint.config.mjs "// @ts-check" "// @ts-check
const e = 'import x from y';" "from inside a string is not an import source"
passes eslint.config.mjs "// @ts-check" "// @ts-check
export * from './layers.config.mjs';" "export star from a plain quoted source"
# R1: a rule name that holds the word eval is a quoted key, not the eval call.
passes eslint.config.mjs "      'sonarjs/no-commented-code': 'error'," "      'sonarjs/no-commented-code': 'error',
      'sonarjs/code-eval': 'error',
      'no-eval': 'error',
      \"@scope/plugin/no-implied-eval\": 'error'," "R1: rule names holding eval are not the eval call"
# R2: a real eval call or a quoted 'eval' used as a property stays UNREADABLE, even beside a rule name.
probe "R2 eval beside a rule name" "const k = 'sonarjs/code-eval'; eval(\"1\");"
probe "R2 eval after a quoted word" "const k = 'a'; const v = eval ('1');"
probe "R2 bracket eval" "globalThis['eval']('1');"
probe "R2 minus eval call" "const n = 1-eval('1');"
MAIN0=$(git_ rev-parse main)
git_ checkout -q -B work main
printf 'export const extra = 1;\n' > "$R/helper.mjs"
git_ add helper.mjs
git_ commit -q -m helper
git_ branch -f main work
git_ checkout -q -B work main
python3 - "$R/helper.mjs" <<'PY'
import sys
open(sys.argv[1], "w").write("export const extra = eval('1');\n")
PY
python3 - "$R/layers.config.mjs" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write("import { extra } from './helper.mjs';\n" + s)
PY
git_ commit -q -am "helper loads code"
ratchet
check 2 "$EC" "a file the layers config imports that loads code: exits 2 ($OUT)"
has "helper.mjs: it can load code the ratchet does not read" "$OUT" "a file the layers config imports that loads code: names the file"
git_ checkout -q -B work "$MAIN0"
git_ branch -f main "$MAIN0"
for st in nestjs nextjs vite-react; do
  for cf in eslint.config.mjs layers.config.mjs; do
    for mode in eslint eslintimport; do
      awk '/^cat > "[$]wd\/facts.awk" <<.AWK.$/ { f = 1; next } f && /^AWK$/ { exit } f' "$RATCHET" > "$T/facts.awk"
      awk -v K=$mode -v B=1 -f "$T/facts.awk" "$SH/../$st/template/$cf" > /dev/null 2> "$T/facts.err"
      check 0 "$?" "pristine $st $cf reads clean as $mode ($(cat "$T/facts.err"))"
    done
  done
done
# A branch that adds layers.config.mjs to the ignores, or removes it from them, is judged like any ignore change.
edit eslint.config.mjs "      'eslint.config.mjs',
" "      'eslint.config.mjs',
      'layers.config.mjs',
"
ratchet
check 1 "$EC" "layers.config.mjs added to the ignores: exits 1 ($OUT)"
has "layers.config.mjs" "$OUT" "layers.config.mjs added to the ignores: names it"
edit eslint.config.mjs "from './layers.config.mjs'" "from './missing.mjs'"
ratchet
check 2 "$EC" "eslint config importing an untracked file: exits 2 ($OUT)"
has "names no file tracked at HEAD" "$OUT" "eslint config importing an untracked file: says why"
edit .jscpd.json '"threshold": 3,' ''
ratchet
check 2 "$EC" "jscpd without a threshold: exits 2 ($OUT)"
edit .claude/gates.txt "deps|-|ci-gates.sh deps" "deps broken"
ratchet
check 2 "$EC" "malformed gate line: exits 2 ($OUT)"
has "three | separated fields" "$OUT" "malformed gate line: says why"
edit .gitleaks.toml "paths = [" "paths = [ '''x"
ratchet
check 2 "$EC" "gitleaks unterminated string: exits 2 ($OUT)"
has "UNREADABLE .gitleaks.toml" "$OUT" "gitleaks unterminated string: names the file"

weakens scripts/gate-ratchet.sh "set -uo pipefail" "set -uo pipefail
exit 0" "ratchet script replaced by exit 0" "gate script, runner or manifest changed"
weakens scripts/test-budget.sh "#!/usr/bin/env bash
" "#!/usr/bin/env bash
exit 0
" "exit 0 injected into the test budget" "gate script, runner or manifest changed"
weakens scripts/test-budget.sh "#!/usr/bin/env bash
" "#!/usr/bin/env bash
TEST_BUDGET_MAX_RATIO=9999
" "ratio forced by assignment" "gate script, runner or manifest changed"
weakens .github/workflows/ci.yml "runs-on: ubuntu-latest" "runs-on: ubuntu-latest
    if: false" "CI job disabled" "gate script, runner or manifest changed"
weakens .github/workflows/ci.yml "runs-on: ubuntu-latest" "runs-on: ubuntu-latest
    continue-on-error: true" "CI job may fail" "gate script, runner or manifest changed"
weakens .claude/gates.txt "ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet" "ratchet|scripts/gate-ratchet.sh|ratchet" "gate needle rewritten" "gate script, runner or manifest changed"
weakens .claude/ci-gates.sh "set -uo pipefail" "set -uo pipefail
exit 0" "ci-gates changed" "gate script, runner or manifest changed"
weakens .claude/verify-harness.sh "set -euo pipefail" "set -euo pipefail
exit 0" "verify-harness changed" "gate script, runner or manifest changed"
weakens lefthook.yml "parallel: false" "parallel: true" "lefthook changed" "gate script, runner or manifest changed"

add_file eslint.config.js "export default [];"
expect 1 "second eslint config" "eslint.config.js" "competes"
add_file vitest.config.mts "export default {};"
expect 1 "second vitest config" "vitest.config.mts" "competes"
add_file vite.config.js "export default {};"
expect 1 "vite config competes with vitest config" "vite.config.js" "competes"
add_file jest.config.js "module.exports = {};"
expect 0 "first jest config in a repo without one"
add_file .gitleaksignore "abc"
expect 1 ".gitleaksignore" ".gitleaksignore" "competes"
add_file .eslintignore "src"
expect 1 ".eslintignore" ".eslintignore" "competes"
add_file jscpd.json '{ "threshold": 99 }'
expect 1 "jscpd.json variant" "jscpd.json" "competes"
add_file .jscpdrc '{ "threshold": 99 }'
expect 1 ".jscpdrc variant" ".jscpdrc" "competes"
git_ checkout -q -B work main
git_ mv eslint.config.mjs eslint.config.js
git_ commit -q -m rename
expect 1 "eslint config renamed" "eslint.config.mjs" "renamed to eslint.config.js"

weakens eslint.config.mjs "  {
    files: ['test/**/*.{spec,test}.ts', 'src/**/*.spec.ts', 'test/**/*.e2e-spec.ts']," "  {
    rules: { 'sonarjs/no-hardcoded-secrets': 'off' },
  },
  {
    files: ['test/**/*.{spec,test}.ts', 'src/**/*.spec.ts', 'test/**/*.e2e-spec.ts']," "global rule off while a test override already has it off" "sonarjs/no-hardcoded-secrets" "is off"
weakens eslint.config.mjs "// @ts-check" "/* eslint-disable */" "file-level eslint-disable in the config" "eslint-disable-comments" "now 1"
weakens eslint.config.mjs "      'sonarjs/todo-tag': 'warn'," "      'sonarjs/todo-tag': 'warn',
      'sonarjs/cognitive-complexity': 'off'," "second global entry turns a rule off" "sonarjs/cognitive-complexity"
weakens eslint.config.mjs "'sonarjs/no-clear-text-protocols': 'off'," "'sonarjs/no-clear-text-protocols': 'off',
      'sonarjs/no-commented-code': 'warn'," "new scoped block lowers a rule below the base" "sonarjs/no-commented-code"
weakens vitest.config.ts "include: ['src/**/*.ts']," "include: ['src/app/**/*.ts']," "coverage include narrowed" "src/**/*.ts" "now removed"
weakens .jscpd.json '"threshold": 3' '"threshold": 3, "minTokens": 500' "jscpd minTokens raised" "jscpd-minTokens" "now 500"
weakens .jscpd.json '"threshold": 3' '"threshold": 3, "minLines": 50' "jscpd minLines raised" "jscpd-minLines" "now 50"
weakens .jscpd.json '"path": ["src"]' '"path": ["src/app"]' "jscpd path narrowed" "src"
weakens .jscpd.json '"threshold": 3' '"threshold": 3, "gitignore": true' "jscpd gitignore on" "gitignore"
weakens .jscpd.json '"threshold": 3' '"threshold": 3, "skipLocal": true' "jscpd skipLocal on" "skipLocal"
weakens .gitleaks.toml "useDefault = true" "useDefault = true
disabledRules = [\"generic-api-key\"]" "gitleaks disabledRules" "generic-api-key"

for bad in 'lines: 80 - 79' 'lines: Number(process.env.COV)' 'lines: LIMIT'; do
  edit vitest.config.ts "lines: 80" "$bad"
  expect 2 "unreadable vitest threshold [$bad]" "UNREADABLE vitest.config.ts" "plain decimal"
done
edit .jscpd.json '"threshold": 3' '"threshold": 1e2'
expect 2 "jscpd threshold in exponent form" "UNREADABLE .jscpd.json" "plain decimal"
edit .jscpd.json '"threshold": 3' '"threshold": $''{JSCPD_MAX}'
expect 2 "jscpd threshold from the environment" "UNREADABLE .jscpd.json"
edit .jscpd.json '"threshold": 3,' '"threshold": 3, "threshold": 99,'
expect 2 "jscpd duplicate key" "UNREADABLE .jscpd.json" "duplicate JSON key"
edit .github/workflows/ci.yml "--fail-under=80" "--fail-under=80-1"
expect 2 "diff coverage not a plain literal" "UNREADABLE .github/workflows/ci.yml"

passes .claude/gates.txt "# Required merge gates" "# Required merge gates (edited comment)" "gates comment edit"
passes eslint.config.mjs "        { ignore: ['eslint-enable'] }," "        { ignore: ['eslint-enable'] }, // note" "trailing comment"

git_ checkout -q -B work main
sed -i.bak 's/lines: 80/lines: 60/' "$R/vitest.config.ts" && rm -f "$R/vitest.config.ts.bak"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/scripts/test-budget.sh"
python3 - "$R/.github/workflows/ci.yml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
i = s.index("gate-ratchet:")
j = s.index("dependency-review:")
blk = s[i:j]
blk = blk.replace("""          LABELS: "${{ join(github.event.pull_request.labels.*.name, ' ') }}\"""", "          LABELS: allow-gate-change")
k = blk.index("        run: |")
blk = blk[:k] + "        run: bash .claude/ci-gates.sh ratchet \"$BASE_REF\"\n  "
open(p, "w").write(s[:i] + blk + s[j:])
PY
git_ commit -q -am "self-granted waiver"
ci_gate ""
check 1 "$EC" "waiver M1: CI file grants its own label, exits 1 ($OUT)"
has "cannot waive a change to the files that enforce" "$OUT" "waiver M1: says the label cannot waive enforcer files"
has "WEAKENED" "$OUT" "waiver M1: still prints the findings"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver M1: label with enforcer change still exits 1 ($OUT)"
has "cannot waive" "$OUT" "waiver M1: label does not waive an enforcer change"

git_ checkout -q -B work main
sed -i.bak 's/lines: 80/lines: 60/' "$R/vitest.config.ts" && rm -f "$R/vitest.config.ts.bak"
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/scripts/test-budget.sh"
sed -i.bak 's/LABELS: [$](LABELS)/LABELS: allow-gate-change/' "$R/azure-pipelines/templatecentral-gates.yml" && rm -f "$R/azure-pipelines/templatecentral-gates.yml.bak"
git_ commit -q -am "azure self-granted waiver"
ci_gate ""
check 1 "$EC" "waiver M1: azure gates file, exits 1 ($OUT)"
has "cannot waive" "$OUT" "waiver M1: azure says the label cannot waive"

edit eslint.config.mjs "['error', 15]" "['error', 25]"
ci_gate ""
check 1 "$EC" "waiver: non-enforcer finding without the label exits 1 ($OUT)"
ci_gate "allow-gate-change"
check 0 "$EC" "waiver: non-enforcer finding with the label exits 0 ($OUT)"
has "waived every finding printed above" "$OUT" "waiver: visible waiver line"
has "WEAKENED" "$OUT" "waiver: findings are still printed"

edit .claude/hooks/protect-files.sh "#!/usr/bin/env bash" "#!/usr/bin/env bash
exit 0"
expect 1 "protect-files hook change" ".claude/hooks/protect-files.sh" "gate script, runner or manifest changed"

for sc in check-supply-chain check-workflows check-env-example check-dockerfile; do
  edit "scripts/$sc.sh" "set -uo pipefail" "set -uo pipefail
exit 0"
  expect 1 "$sc script change" "scripts/$sc.sh" "gate script, runner or manifest changed"
done
weakens pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 60" "release age lowered" "minimumReleaseAge"
passes pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 20000" "release age raised"
weakens pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 10080
minimumReleaseAgeExclude:
  - left-pad" "release age exclusion added" "minimumReleaseAgeExclude"
weakens pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 10080
dangerouslyAllowAllBuilds: true" "all builds allowed" "dangerouslyAllowAllBuilds"
weakens pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 10080
strictDepBuilds: False" "strictDepBuilds False spelling" "strictDepBuilds"
weakens pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 10080
\"ignoreScripts\": FALSE" "quoted ignoreScripts key" "ignoreScripts"
weakens pnpm-workspace.yaml "minimumReleaseAge: 10080" "minimumReleaseAge: 10080
\"minimumReleaseAgeExclude\":
  - left-pad" "quoted exclusion key" "minimumReleaseAgeExclude"
weakens .github/dependabot.yml "default-days: 7" "default-days: 0" "dependabot cooldown zeroed" "dependabot-cooldown"
passes .github/dependabot.yml "default-days: 7" "default-days: 14" "dependabot cooldown raised"
weakens .github/dependabot.yml "default-days: 7" "default-days: \"0\"" "dependabot cooldown zeroed with quotes" "dependabot-cooldown"
passes .github/dependabot.yml "default-days: 7" "default-days: \"14\"" "dependabot cooldown raised with quotes"
edit scripts/check-dockerfile.sh 'DOCKERFILE_IGNORED_RULES="DL3008 DL3018"' 'DOCKERFILE_IGNORED_RULES="DL3008 DL3018 DL3013"'
expect 1 "dockerfile gate ignore list grown" "scripts/check-dockerfile.sh" "gate script, runner or manifest changed"
weakens .npmrc "# note" "# note
ignore-scripts=false" "npmrc re-enables scripts" "ignore-scripts=false"
weakens .npmrc "# note" "# note
registry=https://evil.example.com/" "npmrc registry redirect" "registry"
weakens .hadolint.yaml "# note" "# note
ignored:
  - DL3008" "hadolint ignore added" "DL3008"
git_ checkout -q -B work main
printf '  esbuild: true\n' >> "$R/pnpm-workspace.yaml"
git_ commit -q -am allowbuild
expect 1 "allowBuilds entry added" "esbuild"
git_ checkout -q -B work main
printf 'registry.example.com\n' >> "$R/.claude/registry-hosts.txt"
git_ commit -q -am host
expect 1 "registry host added" ".claude/registry-hosts.txt" "registry.example.com"
ci_gate "allow-gate-change"
check 1 "$EC" "registry host addition cannot be waived by label ($OUT)"
passes .claude/registry-hosts.txt "#" "# note" "registry hosts comment edit"

passes .github/workflows/ci.yml "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1" "actions/checkout@${NEWSHA} # v7.0.2" "pinned action bump"
passes azure-pipelines.yml "NodeTool@0" "NodeTool@1" "azure task version bump"
weakens .github/workflows/ci.yml "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1" "evil/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1" "action swapped for another repo" "gate script, runner or manifest changed"
weakens azure-pipelines.yml "NodeTool@0" "OtherTool@0" "azure task swapped" "gate script, runner or manifest changed"

git_ checkout -q -B work main
mv "$R/.claude/gates.txt" "$R/.claude/gates.txt.gone"
OUT=$(cd "$R" && bash .claude/ci-gates.sh list 2>&1)
check 1 "$?" "list: missing manifest exits 1 ($OUT)"
mv "$R/.claude/gates.txt.gone" "$R/.claude/gates.txt"
printf '# nothing\n' > "$R/.claude/gates.txt"
OUT=$(cd "$R" && bash .claude/ci-gates.sh list 2>&1)
check 1 "$?" "list: empty manifest exits 1 ($OUT)"
git_ checkout -q -f work
git_ checkout -q -B work main

for pair in 'format|"format": ["css"]' 'maxSize|"maxSize": "1b"' 'maxLines|"maxLines": 1' 'mode|"mode": "weak"' 'ignorePattern|"ignorePattern": ["x"]' 'exitCode|"exitCode": 0'; do
  edit .jscpd.json '"threshold": 3' "\"threshold\": 3, ${pair#*|}"
  expect 1 "jscpd unknown key ${pair%%|*}" ".jscpd.json" "does not know"
done
passes .jscpd.json '"reporters": ["console"]' '"reporters": ["console", "json"]' "jscpd neutral reporters key"
weakens .gitleaks.toml "useDefault = true" "useDefault = true

[[rules]]
id = \"generic-api-key\"
regex = '''zzz-never'''
" "gitleaks rule reusing a default id" "generic-api-key"
weakens vitest.config.ts "include: ['src/**/*.ts']," "include: ['src/**/*.ts'],
      all: false," "vitest coverage all: false" "coverage.all"
weakens vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "thresholds: { lines: 80, branches: 70, perFile: false }," "vitest perFile false" "perFile"
passes vitest.config.ts "reporter: ['text', 'cobertura', 'lcov']," "reporter: ['text']," "vitest coverage reporter edit"
weakens eslint.config.mjs "  eslint.configs.recommended,
" "" "eslint entry removed (M4)" "eslint.configs.recommended"
passes eslint.config.mjs "// @ts-check" "// @ts-check
import globals from 'globals';" "new eslint import"
passes eslint.config.mjs "  eslint.configs.recommended," "  eslint.configs.recommended,
  { languageOptions: { globals: { process: 'readonly' } } }," "new eslint config object"

R_TS=$R
R="$T/next"
rm -rf "$R"
mkdir -p "$R/.claude" "$R/scripts"
cp "$SH/template/.claude/gates.txt" "$R/.claude/gates.txt"
cp "$RATCHET" "$R/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
cp "$SH/../nextjs/template/eslint.config.mjs" "$SH/../nextjs/template/layers.config.mjs" "$R/"
git -C "$R" init -q -b main
git_ add -A
git_ commit -q -m base
ratchet
check 0 "$EC" "nextjs eslint seed: unchanged passes ($OUT)"
weakens eslint.config.mjs "  ...typescript,
" "" "nextjs: typescript preset spread removed" "typescript"
weakens eslint.config.mjs "  ...coreWebVitals,
" "" "nextjs: coreWebVitals preset spread removed" "coreWebVitals"
for UI in next:nextjs/template/vitest.config.ts vite:vite-react/template/vite.config.ts; do
  R="$T/ui-${UI%%:*}"
  CFG=$(basename "${UI#*:}")
  rm -rf "$R"
  mkdir -p "$R/.claude" "$R/scripts"
  cp "$SH/template/.claude/gates.txt" "$R/.claude/gates.txt"
  cp "$RATCHET" "$R/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
  cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"
  cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
  cp "$SH/../${UI#*:}" "$R/$CFG"
  git -C "$R" init -q -b main
  git_ add -A
  git_ commit -q -m base
  ratchet
  check 0 "$EC" "${UI%%:*}: seeded coverage exclude with src/components/ui/** passes ($OUT)"
  weakens "$CFG" "        'src/components/ui/**',
      ]" "        'src/components/ui/**',
        'src/lib/**',
      ]" "${UI%%:*}: src/lib/** added to the coverage exclude" "src/lib/**" "new ignore or exclude"
  passes "$CFG" "        'src/components/ui/**',
      ]" "      ]" "${UI%%:*}: dropping the ui exclude is a tightening"
done
R=$R_TS

R="$T/adopt"
rm -rf "$R"
mkdir -p "$R/src"
echo 'export const a = 1;' > "$R/src/a.ts"
cp "$SH/../nestjs/template/eslint.config.mjs" "$SH/../nestjs/template/layers.config.mjs" "$R/" && cp "$SH/../nestjs/template/vitest.config.mts" "$R/vitest.config.ts"
git -C "$R" init -q -b main
git_ add -A
git_ commit -q -m "plain project"
git_ checkout -q -b work
mkdir -p "$R/.claude" "$R/scripts"
cp "$SH/template/.claude/gates.txt" "$R/.claude/gates.txt"
cp "$SH/template-ts/.jscpd.json" "$R/.jscpd.json"
cp "$SH/template/.gitleaks.toml" "$R/.gitleaks.toml"
echo "abc" > "$R/.gitleaksignore"
echo "src" > "$R/.eslintignore"
git_ add -A
git_ commit -q -m "adopt the harness"
expect 0 "first adoption: base without gates.txt" "first adoption"

# R5: a first adoption (the merge base has no gates.txt) holds the project's own configs to what the merge base had, or to the seeded floor when it had none.
# adopt_floor <name> <base floor or none> <head floor>: base commit with the project's own configs, a branch that adds the harness record and sets the coverage floor.
adopt_floor() {
  R="$T/$1"
  rm -rf "$R"
  mkdir -p "$R/src" "$R/.claude" "$R/scripts"
  echo 'export const a = 1;' > "$R/src/a.ts"
  cp "$SH/../nestjs/template/eslint.config.mjs" "$SH/../nestjs/template/layers.config.mjs" "$SH/../nestjs/template/package.json" "$SH/../nestjs/template/tsconfig.json" "$SH/../nestjs/template/pnpm-workspace.yaml" "$R/"
  cp "$SH/template-ts/.jscpd.json" "$R/.jscpd.json"
  printf '# note\n' > "$R/.npmrc"
  if [[ "$2" != none ]]; then sed "s/lines: 80/lines: $2/" "$SH/../nestjs/template/vitest.config.mts" > "$R/vitest.config.ts"; cp "$SH/../nestjs/template/vitest.config.e2e.mts" "$R/"; fi
  git -C "$R" init -q -b main
  git_ add -A
  git_ commit -q -m "plain project"
  git_ checkout -q -b work
  cp "$SH/template/.claude/gates.txt" "$R/.claude/gates.txt"
  printf '{\n  "stack": "nestjs",\n  "seeded_files": {}\n}\n' > "$R/.claude/harness.json"
  sed "s/lines: 80/lines: $3/" "$SH/../nestjs/template/vitest.config.mts" > "$R/vitest.config.ts"
  cp "$SH/../nestjs/template/vitest.config.e2e.mts" "$R/"
  git_ add -A
  git_ commit -q -m "adopt the harness"
  ratchet
}
adopt_floor adopt5a 80 80
check 0 "$EC" "R5: a floor left at the seeded 80 passes on a first adoption ($OUT)"
adopt_floor adopt5b 80 79
check 1 "$EC" "R5: a floor lowered from 80 to 79 is refused on a first adoption ($OUT)"
has "WEAKENED" "$OUT" "R5: names the weakening"
adopt_floor adopt5c none 80
check 0 "$EC" "R5: a floor of 80 in a config the base lacked passes ($OUT)"
adopt_floor adopt5d none 79
check 1 "$EC" "R5: a floor of 79 in a config the base lacked is refused ($OUT)"
adopt_floor adopt5e 60 60
check 0 "$EC" "R5: a floor the base already held at 60 is kept, not raised, and passes ($OUT)"
adopt_floor adopt5f 60 59
check 1 "$EC" "R5: a floor lowered below the one the base held is refused ($OUT)"

seed ts
git_ checkout -q -B work main
git_ rm -q .jscpd.json
git_ commit -q -m "base without jscpd"
git_ checkout -q -B main work
git_ checkout -q -B work main
cp "$SH/template-ts/.jscpd.json" "$R/.jscpd.json"
git_ add -A
git_ commit -q -m "add jscpd"
expect 0 "base without a jscpd config: adding one is not a shadow"
git_ checkout -q -B main work~1
git_ checkout -q -B work main
git_ rm -q .gitleaks.toml
git_ commit -q -m "base drop gitleaks"
git_ checkout -q -B main work
git_ checkout -q -B work main
echo abc > "$R/.gitleaksignore"
git_ add -A
git_ commit -q -m "add ignore"
expect 0 "base without .gitleaks.toml: .gitleaksignore is not a shadow"
seed ts

# The CI ratchet steps are cut out of the shipped files with awk, so the test needs no PyYAML.
# block_scalar <file> <start text> <key regex> <out file> writes the dedented body of the first block scalar after the start line, and stops the test run when that body is not the ratchet step.
block_scalar() {
  awk -v start="$2" -v key="$3" '
    state == 0 && index($0, start) { state = 1; next }
    state == 1 && $0 ~ key { state = 2; match($0, /[^ ]/); ind = RSTART - 1; bi = -1; next }
    state == 2 {
      if ($0 ~ /^ *$/) { if (bi >= 0) print ""; next }
      match($0, /[^ ]/)
      if (bi < 0) { if (RSTART - 1 <= ind) exit; bi = RSTART - 1 }
      if (RSTART - 1 < bi) exit
      print substr($0, bi + 1)
    }
  ' "$1" > "$4"
  if ! grep -q 'ci-gates.sh ratchet' "$4"; then
    echo "gate-ratchet.test: could not cut the ratchet step out of $1 (start '$2'); the CI step cases cannot run" >&2
    exit 2
  fi
}
block_scalar "$SH/template-ci/github-ts/.github/workflows/ci.yml" "  gate-ratchet:" '^ +run: [|]$' "$T/step-gh.sh"
block_scalar "$SH/template-ci/github-py/.github/workflows/ci.yml" "  gate-ratchet:" '^ +run: [|]$' "$T/step-ghpy.sh"
NOSTEP="$T/ci-no-ratchet.yml"
awk '/^  gate-ratchet:/ { skip = 1; next } /^  [a-z]/ { skip = 0 } !skip' "$SH/template-ci/github-py/.github/workflows/ci.yml" > "$NOSTEP"
( block_scalar "$NOSTEP" "  gate-ratchet:" '^ +run: [|]$' "$T/step-none.sh" ) >/dev/null 2>&1
check 2 "$?" "ci step ghpy: a template without the ratchet step is refused"
block_scalar "$SH/template-ci/azure/azure-pipelines/templatecentral-gates.yml" "# The merge-base copy of ci-gates.sh runs" '^ +- bash: [|]$' "$T/step-az.sh"
git_ checkout -q -B main main
printf '#!/usr/bin/env bash\necho BASE-ENTRY\nexit 9\n' > "$R/.claude/ci-gates.sh"
git_ commit -q -am "base entry"
git_ checkout -q -B work main
cp "$SH/template/.claude/ci-gates.sh" "$R/.claude/ci-gates.sh"
git_ commit -q -am "head entry"
for kind in gh ghpy az; do
  run_step "$kind" main
  check 9 "$EC" "ci step $kind: the merge-base entry point runs ($OUT)"
  has "BASE-ENTRY" "$OUT" "ci step $kind: output from the base entry point"
  check 0 "$LEFT" "ci step $kind: temporary copy removed"
  git_ checkout -q -f work
done
for kind in gh ghpy az; do
  run_step "$kind" no-such-branch
  check 1 "$EC" "ci step $kind: missing base ref exits 1 ($OUT)"
  has "fetch" "$OUT" "ci step $kind: says how to fix a missing base ref"
  if [[ "$OUT" == *BASE-ENTRY* ]]; then check no yes "ci step $kind: head script must not run when the base ref is missing"; fi
  git_ diff --quiet
  check 0 "$?" "ci step $kind: entry point untouched when the base ref is missing"
done
git_ checkout -q --orphan lone
git_ commit -q -m lone
for kind in gh ghpy az; do
  run_step "$kind" main
  check 1 "$EC" "ci step $kind: no merge base exits 1 ($OUT)"
  has "no merge base" "$OUT" "ci step $kind: names the missing merge base"
done
seed ts
git_ checkout -q -B main main
git_ rm -q .claude/ci-gates.sh .claude/gates.txt
git_ commit -q -m "base without the harness entry"
git_ checkout -q -B work main
git_ checkout main~1 -- .claude/ci-gates.sh .claude/gates.txt
git_ commit -q -m "adopt"
for kind in gh ghpy az; do
  run_step "$kind" main
  check 0 "$EC" "ci step $kind: first adoption falls back to the head entry point ($OUT)"
  has "first adoption" "$OUT" "ci step $kind: first adoption reported"
done
seed ts

TAGREF=v4
weakens .github/workflows/ci.yml "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1" "actions/checkout@${TAGREF}" "action pin moved to a tag" "gate script, runner or manifest changed"
ci_gate "allow-gate-change"
check 1 "$EC" "pin moved to a tag: label cannot waive it ($OUT)"
has "cannot waive" "$OUT" "pin moved to a tag: says the label cannot waive it"
weakens azure-pipelines.yml "NodeTool@0" "NodeTool@latest" "azure task moved off a numeric version" "gate script, runner or manifest changed"
passes .github/workflows/ci.yml "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1 # v7.0.1" "actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1" "pin comment dropped"

edit eslint.config.mjs "    ignores: [
      'eslint.config.mjs'," "    ignores: [
      'eslint.config.mjs"
ci_gate "allow-gate-change"
check 1 "$EC" "unreadable config: the label does not waive it ($OUT)"
has "cannot waive an unreadable config" "$OUT" "unreadable config: says why"
if [[ "$OUT" == *"waived every finding"* ]]; then check no yes "unreadable config must not print the waiver line"; fi

git_ checkout -q -B main main
printf '#!/usr/bin/env bash\necho BASE-COPY-RAN\nexit 7\n' > "$R/scripts/gate-ratchet.sh"
git_ commit -q -am "base ratchet"
git_ checkout -q -B work main
cp "$RATCHET" "$R/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
git_ commit -q -am "head ratchet"
expect 7 "the merge-base copy of the ratchet is the one that runs" "BASE-COPY-RAN"

OUT=$(cd "$R" && bash "$RATCHET" no-such-ref 2>&1)
check 2 "$?" "unknown base ref: exits 2 ($OUT)"
OUT=$(cd "$R" && bash "$RATCHET" 2>&1)
check 2 "$?" "missing argument: exits 2 ($OUT)"
OUT=$(cd "$T" && bash "$RATCHET" main 2>&1)
check 2 "$?" "outside a git repository: exits 2 ($OUT)"

seed ts

# Coverage arrays: bare literals of strings, nothing chained, no repeated key; anything else is unreadable.
EXC="exclude: ['**/*.{test,spec}.ts', '**/*.d.ts'],"
weakens vitest.config.ts "$EXC" "'exclude': ['**/*.{test,spec}.ts', '**/*.d.ts', 'src/**']," "quoted exclude key with a new item" "src/**"
passes vitest.config.ts "$EXC" "'exclude': ['**/*.{test,spec}.ts', '**/*.d.ts']," "quoted exclude key with the same items"
passes vitest.config.ts "$EXC" "exclude: [ '**/*.{test,spec}.ts', '**/*.d.ts', ]," "exclude array with a trailing comma"
edit vitest.config.ts "$EXC" "exclude: ['**/*.{test,spec}.ts', '**/*.d.ts'].concat(['src/**']),"
expect 2 "exclude with .concat" "has something chained after it"
edit vitest.config.ts "$EXC" "exclude: ['**/*.{test,spec}.ts', '**/*.d.ts'].filter(Boolean).concat(process.env.X ? ['src/**'] : []),"
expect 2 "exclude with filter and a conditional concat" "has something chained after it"
edit vitest.config.ts "$EXC" "exclude: EXCL,"
expect 2 "exclude through a constant" "not a bare array literal"
edit vitest.config.ts "$EXC" "exclude: [...BASE, '**/*.d.ts'],"
expect 2 "exclude with a spread" "other than a string literal"
edit vitest.config.ts "$EXC" "exclude: ['a', \`src/\${X}\`],"
expect 2 "exclude with a template expression" "template string"
edit vitest.config.ts "$EXC" "exclude,"
expect 1 "exclude as a shorthand property" "new setting"
edit vitest.config.ts "include: ['src/**/*.ts']," "include: ['src/**/*.ts'].slice(1),"
expect 2 "include with .slice" "has something chained after it"
edit vitest.config.ts "include: ['src/**/*.ts']," "include: ['src/**/*.ts'],
      include: ['x'],"
expect 2 "include given twice" "given twice"
edit vitest.config.ts "include: ['src/**/*.ts']," "'include': ['src/**/*.ts'],"
expect 0 "quoted include key with the same items"
edit vitest.config.ts "include: ['src/**/*.ts']," "'include': ['x'],"
expect 1 "quoted include key that drops the item" "required include 'src/**/*.ts'"

# Thresholds: a quoted key is read, and a repeated key is unreadable.
edit vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "thresholds: { lines: 80, branches: 70, 'lines': 1 },"
expect 2 "quoted duplicate threshold key" "given twice"
edit vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "thresholds: { lines: 80, branches: 70, lines: 1 },"
expect 2 "plain duplicate threshold key" "given twice"
weakens vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "thresholds: { 'lines': 60, branches: 70 }," "quoted threshold key lowered" "was 80" "now 60"
passes vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "thresholds: { 'lines': 90, branches: 70 }," "quoted threshold key raised"
edit vitest.config.ts "thresholds: { lines: 80, branches: 70 }," "thresholds: { lines: 80x, branches: 70 },"
expect 2 "threshold that is not a plain number" "plain decimal"
edit vitest.config.ts "coverage: {" "coverage: COV, xcoverage: {"
expect 2 "coverage that is not an object" "not an object literal"
weakens vitest.config.ts "reporter: ['text', 'cobertura', 'lcov']," "passWithNoTests: true," "passWithNoTests added" "passWithNoTests"
weakens vitest.config.ts "reporter: ['text', 'cobertura', 'lcov']," "'passWithNoTests': !!1," "passWithNoTests as a quoted truthy expression" "passWithNoTests"
passes vitest.config.ts "globals: false," "globals: false, passWithNoTests: false," "passWithNoTests set to false"
add_file vitest.workspace.ts "export default ['packages/*'];"
expect 1 "workspace file competes with the vitest config" "vitest.workspace.ts" "competes"

# package.json scripts: flags that override the coverage config, and a dropped --coverage, are findings; forms the base had stay allowed.
TCI='"test:ci": "vitest --run --coverage",'
for flag in '--coverage.thresholds.lines=0' '--coverage.exclude=src/**' '--coverage.include=nothing/**' '--coverage.all=false' '--coverage.enabled=false' '--coverage=false' '--no-coverage' '--passWithNoTests' '--pass-with-no-tests' '--config=weak.config.ts' '--coverage.thresholds.autoUpdate=true'; do
  weakens package.json "$TCI" "\"test:ci\": \"vitest --run --coverage $flag\"," "script flag $flag" "$flag" "script-flag"
done
weakens package.json "$TCI" '"test:ci": "vitest --run --coverage --config weak.config.ts",' "script --config added" "weak.config.ts"
weakens package.json "$TCI" '"test:ci": "pnpm test -- --coverage.thresholds.lines=0",' "flag passed through pnpm" "--coverage.thresholds.lines=0"
weakens package.json "$TCI" '"test:ci": "vitest --run",' "--coverage dropped from the CI script" "coverage-flag" "test:ci"
weakens package.json "$TCI" '"test:ci": "vitest --run --coverage",
    "test:cheat": "vitest --run --no-coverage",' "flag in a new script" "test:cheat: --no-coverage"
passes package.json "$TCI" '"test:ci": "vitest --run --coverage --coverage.reporter=text --reporter=dot",' "benign coverage reporter flag"
passes package.json "$TCI" '"test:ci": "vitest --run --coverage",
    "test:more": "vitest --run src/x.test.ts",' "new script without flags"
passes package.json '"name":' '"name":' "package.json untouched"
edit package.json "$TCI" '"test:ci": "vitest --run --coverage",
    "test:ci": "vitest --run",'
expect 2 "repeated script name" "duplicate JSON key"
edit package.json "$TCI" '"test:ci": "vitest --run --no-cover\u0061ge",'
expect 2 "script hidden behind a \u escape" "escape"
edit package.json "$TCI" '"test:ci": 3,'
expect 2 "script that is not a string" "not a string"

seed py
git_ checkout -q -B work main
ratchet
check 0 "$EC" "python: branch equal to main passes ($OUT)"
weakens pyproject.toml "max-complexity = 15" "max-complexity = 20" "ruff complexity raised" "was 15" "now 20"
weakens pyproject.toml "max-args = 7" "max-args = 9" "ruff max-args raised" "was 7" "now 9"
weakens pyproject.toml '  "ERA", ' '  ' "ruff rule dropped from select" "'ERA'"
weakens pyproject.toml '"C901", ' '' "ruff C901 dropped from select (adopted-project guard)" "C901"
weakens pyproject.toml '"test/**/*.py" = ["S101", "S105"]' '"test/**/*.py" = ["S101", "S105", "C901"]' "ruff per-file ignore of C901" "C901"
weakens pyproject.toml '"test/**/*.py" = ["S101", "S105"]' '"test/**/*.py" = ["S101", "S105", "S106"]' "ruff per-file ignore widened" "S106"
weakens pyproject.toml '"test/**/*.py" = ["S101", "S105"]' '"test/**/*.py" = ["S101", "S105"]
"src/**/*.py" = ["S608"]' "ruff per-file ignore added" "S608"
weakens pyproject.toml "[tool.ruff.lint]
" "[tool.ruff.lint]
ignore = [\"E501\"]
" "ruff ignore added" "E501"
weakens pyproject.toml "fail_under = 80" "fail_under = 70" "python coverage threshold lowered" "was 80" "now 70"
weakens .jscpd.json '"threshold": 3' '"threshold": 9' "python duplication limit raised" "was 3" "now 9"
passes pyproject.toml "max-complexity = 15" "max-complexity = 12" "ruff complexity lowered"
passes pyproject.toml "fail_under = 80" "fail_under = 85" "python coverage raised"
weakens pyproject.toml '"core", "utils", "constants"]
' '"core", "utils"]
' "import-linter root package dropped" "importlinter"
weakens pyproject.toml 'layers = ["api", "logic", "models", "core", "utils", "constants"]' 'layers = ["api", "logic", "models", "core", "constants", "utils"]' "import-linter layer order changed" "importlinter"
weakens pyproject.toml 'type = "layers"
' 'type = "layers"
ignore_imports = ["api.* -> models.*"]
' "import-linter ignore_imports added" "importlinter"
weakens pyproject.toml "[tool.importlinter]
" "[tool.importlinter]
include_external_packages = true
" "import-linter setting added" "importlinter"
add_file .importlinter "[importlinter]
root_package = api"
expect 1 "new .importlinter beside pyproject settings" ".importlinter" "may read it instead"
passes pyproject.toml "line-length = 88" "line-length = 100" "line length edit"
weakens pyproject.toml "line-length = 88" "line-length = 88
lint.ignore = [\"E501\"]" "dotted lint.ignore" "E501"
weakens pyproject.toml "[tool.ruff.lint]
" "[tool.ruff.lint]
per-file-ignores = { \"src/**\" = [\"S608\"] }
" "inline per-file-ignores table" "S608"
weakens pyproject.toml "[tool.ruff.lint]
" "[tool.ruff.lint]
extend-per-file-ignores = { \"src/**\" = [\"S608\"] }
" "extend-per-file-ignores" "S608"
weakens pyproject.toml "[tool.ruff.lint.per-file-ignores]
" "[tool.ruff.lint.extend-per-file-ignores]
\"src/**/*.py\" = [\"S608\"]
[tool.ruff.lint.per-file-ignores]
" "extend-per-file-ignores section" "S608"
for bad in '15 + 5' '1e1' '"15"'; do
  edit pyproject.toml "max-complexity = 15" "max-complexity = $bad"
  expect 2 "unreadable ruff complexity [$bad]" "UNREADABLE pyproject.toml"
done
edit pyproject.toml "fail_under = 80" "fail_under = 1e2"
expect 2 "coverage fail_under in exponent form" "UNREADABLE pyproject.toml" "plain decimal"
add_file ruff.toml "line-length = 100"
expect 1 "ruff.toml shadows pyproject" "ruff.toml" "competes"
add_file .ruff.toml "line-length = 100"
expect 1 ".ruff.toml shadows pyproject" ".ruff.toml" "competes"
add_file .coveragerc "[run]"
expect 1 ".coveragerc" ".coveragerc" "competes"
for kv in 'fix = true' 'preview = true' 'exclude = ["src"]'; do
  edit pyproject.toml "line-length = 88" "line-length = 88
$kv"
  expect 1 "ruff unknown key [$kv]" "pyproject.toml"
done
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.report]
exclude_lines = [\"def \"]" "coverage exclude_lines" "exclude_lines"
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.run]
source = [\"x\"]
[tool.coverage.report]" "coverage run source" "source"
passes pyproject.toml "[tool.coverage.report]" "[tool.ruff.format]
quote-style = \"single\"
[tool.coverage.report]" "ruff format quote-style"
weakens pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = \"-q\"
[tool.coverage.report]" "pytest options edit" "addopts"
git_ checkout -q -B work main
sed -i.bak 's/tool[.]ruff/tool.rff/g' "$R/pyproject.toml" && rm -f "$R/pyproject.toml.bak"
git_ commit -q -am rename
ratchet
check 2 "$EC" "pyproject without [tool.ruff]: exits 2 ($OUT)"

# Python: coverage and pytest bypasses, Sonar scope, and shadow config files.
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.run]
'omit' = [\"src/**\"]
[tool.coverage.report]" "single-quoted omit key" "src/**"
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.run]
\"omit\" = [\"src/**\"]
[tool.coverage.report]" "double-quoted omit key" "src/**"
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.run]
omit = [\"src/**\"]
[tool.coverage.report]" "plain omit key" "src/**"
weakens pyproject.toml "[tool.coverage.report]" "[ tool . coverage . run ]
omit = [\"src/**\"]
[tool.coverage.report]" "omit under a spaced header" "src/**"
weakens pyproject.toml "[tool.coverage.report]" "[tool.\"coverage\".run]
omit = [\"src/**\"]
[tool.coverage.report]" "omit under a quoted header" "src/**"
weakens pyproject.toml "[tool.coverage.report]" "[tool]
coverage = { run = { omit = [\"src/**\"] } }
[tool.coverage.report]" "coverage inside an inline table of [tool]" "new setting"
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage]
run = { omit = [\"src/**\"] }
[tool.coverage.report]" "run as an inline table" "new setting"
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.report]
exclude_also = [\"def \"]" "coverage exclude_also" "exclude_also"
weakens pyproject.toml "[tool.coverage.report]" "[tool.coverage.run]
source = [\"x\"]
[tool.coverage.report]" "coverage source" "source"
passes pyproject.toml "[tool.coverage.report]" "[tool.coverage.report]
precision = 1" "neutral coverage key"
for fl in '--no-cov' '--cov-config=weak.rc' '-p no:cov' '-p no:pytest_cov' '-c weak.ini'; do
  weakens pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = \"$fl\"
[tool.coverage.report]" "addopts $fl" "pytest-flag"
done
weakens pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = [\"-q\", \"-p\", \"no:cov\"]
[tool.coverage.report]" "addopts split -p no:cov" "pytest-flag"
weakens pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = \"--cov-fail-under=1\"
[tool.coverage.report]" "addopts --cov-fail-under=1" "pytest-cov-fail-under" "was 80" "now 1"
weakens pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = [\"--cov-fail-under\", \"0\"]
[tool.coverage.report]" "addopts split --cov-fail-under 0" "pytest-cov-fail-under" "now 0"
passes pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = \"--cov-fail-under=90\"
[tool.coverage.report]" "addopts --cov-fail-under raised"
weakens pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = \"--no-cov-on-fail\"
[tool.coverage.report]" "addopts --no-cov-on-fail is no longer a known-safe edit" "addopts"
edit pyproject.toml "[tool.coverage.report]" "[tool.pytest.ini_options]
addopts = \"--cov-fail-under=abc\"
[tool.coverage.report]"
expect 2 "addopts --cov-fail-under not a number" "--cov-fail-under"
for f in pytest.ini tox.ini setup.cfg; do
  add_file "$f" "[pytest]"
  expect 1 "$f shadows pyproject" "$f" "competes"
done


# test-script words are an allow-list.
seed ts
for fl in '--dir test/x' '--exclude **/*' '--changed' '-t nothing' '--bail=1' '--shard=1/2' '--testNamePattern=none'; do
  weakens package.json '"test:ci": "vitest --run --coverage"' "\"test:ci\": \"vitest --run --coverage $fl\"" "test:ci word $fl" "known-safe words" "test:ci"
done
weakens package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run"' "test:ci loses --coverage" "known-safe words" "test:ci"
weakens package.json '"test:cov": "vitest --run --coverage"' '"test:cov": "vitest --run --coverage --changed"' "test:cov word added" "test:cov"
passes package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --reporter=verbose"' "test:ci --reporter=verbose is known-safe"
passes package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --silent"' "test:ci --silent is known-safe"
passes package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --coverage.reporter=text"' "test:ci --coverage.reporter is known-safe"

# pytest keys.
seed py
for fl in '--cov=src/narrow' '-m unit' '--ignore=test' '--deselect=test/a' '-k nothing' '-o addopts=' '--lf' '--co'; do
  weakens pyproject.toml '"--import-mode=importlib",' "\"--import-mode=importlib\", \"$fl\"," "addopts adds $fl" "addopts"
done
for key in 'testpaths = ["test/x"]' 'python_files = ["nomatch_*.py"]' 'python_classes = ["Nothing"]' 'python_functions = ["nothing_*"]' 'norecursedirs = ["test"]' 'filterwarnings = ["ignore"]'; do
  weakens pyproject.toml 'asyncio_mode = "auto"' "$key
asyncio_mode = \"auto\"" "pytest key $key" "new setting" "${key%% =*}"
done
passes pyproject.toml '"--import-mode=importlib",' '"--import-mode=importlib", "--cov-fail-under=90",' "pytest --cov-fail-under raised from nothing"
passes pyproject.toml '"--import-mode=importlib",' '"--import-mode=importlib", "--cov-fail-under", "90",' "pytest --cov-fail-under split form raised"
passes pyproject.toml '  "integration: needs a running service",' '  "integration: needs a running service",
  "slow: takes a while",' "pytest new marker"

# gate-bearing files that were never compared.
seed ts
weakens scripts/check-docs.sh "" "exit 0
" "gate script gets an early exit" "scripts/check-docs.sh" "content differs"
weakens .claude/settings.json "{}" '{"hooks": {}}' "settings.json edited" ".claude/settings.json" "content differs"
weakens .claude/hooks/protect-files.sh "#!/usr/bin/env bash" "#!/usr/bin/env bash
exit 0" "hook edited" ".claude/hooks/protect-files.sh" "content differs"
edit .claude/dep-audit-allow.txt "reason
" "reason
GHSA-dddd-eeee-ffff 2099-01-01 new
"
expect 1 "allow-list gains a line" ".claude/dep-audit-allow.txt" "advisory allow-list gained a line"
passes .claude/dep-audit-allow.txt "GHSA-aaaa-bbbb-cccc 2099-01-01 reason
" "" "allow-list loses a line"
passes .claude/dep-audit-allow.txt "# advisory allow-list" "# advisory allow-list, reviewed" "allow-list comment edit"

# The keyless gate config files are content-frozen: a loosening edit fails and no label waives it, a tightening or comment edit passes, a deletion fails.
for kf in allowed-licences licence-exceptions change-size-exclude release-age-exclude; do
  git_ checkout -q -B work main
  printf 'Zzz-Extra-1.0\n' >> "$R/.claude/$kf.txt"
  git_ commit -q -am "loosen $kf"
  expect 1 "$kf gains a line" ".claude/$kf.txt" "Zzz-Extra-1.0"
  ci_gate "allow-gate-change"
  check 1 "$EC" "$kf gained line cannot be waived by label ($OUT)"
  git_ checkout -q -B work main
  sed '$d' "$R/.claude/$kf.txt" > "$R/.claude/$kf.new"
  mv "$R/.claude/$kf.new" "$R/.claude/$kf.txt"
  git_ commit -q -am "tighten $kf"
  expect 0 "$kf loses its last line"
  git_ checkout -q -B work main
  printf '# a reviewed note\n' >> "$R/.claude/$kf.txt"
  git_ commit -q -am "comment $kf"
  expect 0 "$kf gains a comment"
  drop ".claude/$kf.txt"
  expect 1 "$kf deleted" ".claude/$kf.txt"
done
weakens .claude/bundle-budget.txt "max_gzip_kb 400" "max_gzip_kb 900" "bundle budget raised" ".claude/bundle-budget.txt" "was 400" "now 900"
git_ checkout -q -B work main
ci_gate "allow-gate-change"
check 0 "$EC" "clean control: unchanged keyless config passes in CI ($OUT)"
edit .claude/bundle-budget.txt "max_gzip_kb 400" "max_gzip_kb 900"
ci_gate "allow-gate-change"
check 1 "$EC" "bundle budget raise cannot be waived by label ($OUT)"
passes .claude/bundle-budget.txt "max_gzip_kb 400" "max_gzip_kb 300" "bundle budget lowered"
edit .claude/bundle-budget.txt "max_gzip_kb 400" "max_gzip_kb lots"
expect 2 "bundle budget with a bad value fails closed" "UNREADABLE .claude/bundle-budget.txt"
# Parser parity with check-bundle-size.sh: forms the gate refuses are refused here, and a number written in a way that reads differently is never read as a lower one.
# bundle_text <label> <text as printf %b> <want exit> [fragment]: the budget file holds exactly this text on a branch off main (base is 400).
bundle_text() {
  git_ checkout -q -B work main
  printf '%b' "$2" > "$R/.claude/bundle-budget.txt"
  git_ commit -q -am work
  ratchet
  check "$3" "$EC" "bundle budget $1: exits $3 ($OUT)"
  if [ -n "${4:-}" ]; then has "$4" "$OUT" "bundle budget $1: reports $4"; fi
}
bundle_text "no trailing newline, lowered" 'max_gzip_kb 300' 0
bundle_text "duplicate key" 'max_gzip_kb 400\nmax_gzip_kb 900\n' 2 "UNREADABLE .claude/bundle-budget.txt"
bundle_text "key with a colon" 'max_gzip_kb: 900\n' 2 "UNREADABLE"
bundle_text "key with an equals sign" 'max_gzip_kb=900\n' 2 "UNREADABLE"
bundle_text "plus sign" 'max_gzip_kb +900\n' 2 "UNREADABLE"
bundle_text "hex" 'max_gzip_kb 0x384\n' 2 "UNREADABLE"
bundle_text "exponent" 'max_gzip_kb 4e3\n' 2 "UNREADABLE"
bundle_text "leading zero is read as the number, a raise" 'max_gzip_kb 0900\n' 1 "now 900"
bundle_text "huge value, a raise" 'max_gzip_kb 99999999999999999999\n' 1 ".claude/bundle-budget.txt"
bundle_text "empty file" '' 2 "UNREADABLE"
bundle_text "carriage return" 'max_gzip_kb 400\r\n' 2 "carriage return in .claude/bundle-budget.txt"
bundle_text "carriage return on a comment line" '# note\r\nmax_gzip_kb 400\n' 2 "carriage return"
drop .claude/bundle-budget.txt
expect 1 "bundle budget deleted" ".claude/bundle-budget.txt"
# Each keyless gate row is frozen in the manifest, so removing one fails the ratchet.
for g in licences sbom changesize bundle smoke; do
  row=$(grep "^$g|" "$SH/template/.claude/gates.txt")
  weakens .claude/gates.txt "$row
" "" "keyless gate $g removed from the manifest" "gate '$g'" "now removed"
done
git_ checkout -q -B work main
: > "$R/.claude/comment-hygiene-patterns.txt"
git_ commit -q -am "empty patterns"
expect 1 "patterns emptied" ".claude/comment-hygiene-patterns.txt" "patterns were removed"
git_ checkout -q -B work main
printf '^[Nn]ote[[:space:]]\n' >> "$R/.claude/comment-hygiene-patterns.txt"
git_ commit -q -am "append pattern"
expect 0 "patterns appended"
weakens tsconfig.json '"strict": true' '"strict": false' "tsconfig strict off" "tsconfig.json" "strictness option strict was on, now off"
weakens tsconfig.json '"strict": true' '"strict": true, "noImplicitAny": false' "tsconfig noImplicitAny off" "noImplicitAny"
passes tsconfig.json '"strictPropertyInitialization": false' '"strictPropertyInitialization": true' "tsconfig tightened"
add_file tsconfig.spec.json '{"extends": "./tsconfig.json", "compilerOptions": {"strict": false}}'
expect 1 "new tsconfig with strict off" "tsconfig.spec.json" "strictness option strict is off"
add_file tsconfig.spec.json '{"extends": "./tsconfig.json", "compilerOptions": {"strict": true}}'
expect 0 "new tsconfig with strict on"
# The test-count floor: raising min_tests is free; lowering it with no test removed fails and only the allow-gate-change label waives it; untouched passes.
for st in ts py; do
  seed "$st"
  git_ checkout -q -B work main
  ratchet
  check 0 "$EC" "[$st] test-count floor untouched passes ($OUT)"
  passes .claude/test-count.txt "min_tests 38" "min_tests 60" "[$st] test-count floor raised"
  weakens .claude/test-count.txt "min_tests 38" "min_tests 2" "[$st] test-count floor lowered" ".claude/test-count.txt" "lower than at the merge base"
  weakens .claude/test-count.txt "min_tests 38" "min_tests 37" "[$st] test-count floor lowered by one" ".claude/test-count.txt"
  weakens .claude/test-count.txt "min_tests 38" "min_tests lots" "[$st] test-count floor made unreadable" ".claude/test-count.txt"
  passes .claude/test-count.txt "# test-count floor" "# test-count floor, reviewed" "[$st] test-count floor comment edit"
  passes .claude/test-count.txt "min_tests 38" "min_tests 39  # raised" "[$st] test-count floor raised with a trailing comment"
  weakens .claude/test-count.txt "min_tests 38" "min_tests 038" "[$st] test-count floor with a leading zero" ".claude/test-count.txt" "unreadable"
  weakens .claude/test-count.txt "min_tests 38" "min_tests 38"$'\r' "[$st] test-count floor with CRLF" ".claude/test-count.txt" "unreadable"
  weakens .claude/test-count.txt "min_tests 38" "min_tests 12345678" "[$st] test-count floor with 8 digits" ".claude/test-count.txt" "unreadable"
  weakens .claude/test-count.txt "min_tests 38" $'min_tests 60\nmin_tests 2' "[$st] test-count floor with a duplicate lower line" ".claude/test-count.txt" "unreadable"
  weakens .claude/test-count.txt "min_tests 38" $'min_tests 38\nstray' "[$st] test-count floor with a stray line" ".claude/test-count.txt" "unreadable"
  drop .claude/test-count.txt
  expect 1 "[$st] test-count floor deleted" ".claude/test-count.txt" "now removed"
  git_ checkout -q -B work main
  git_ mv .claude/test-count.txt .claude/test-count.moved
  git_ commit -q -m rename
  expect 1 "[$st] test-count floor renamed" ".claude/test-count.txt" "renamed to"
done

seed py
weakens pyrightconfig.json '"typeCheckingMode": "strict"' '"typeCheckingMode": "off"' "pyright mode off" "pyrightconfig.json" "typeCheckingMode"
weakens pyrightconfig.json '"typeCheckingMode": "strict"' '"typeCheckingMode": "standard"' "pyright strict lowered to standard" "pyrightconfig.json" "pyright-mode"
passes pyrightconfig.json '"venv": ".venv"' '"venv": ".venv", "reportMissingImports": "error"' "pyright rule set to error"
weakens pyrightconfig.json '"venvPath": "."' '"reportMissingImports": "none", "venvPath": "."' "pyright rule none" "reportMissingImports"

# the guarded set is derived from the tree.
seed ts
printf '#!/usr/bin/env bash\necho gate\n' > "$R/scripts/check-extra.sh"
printf '# runs scripts/check-extra.sh\n' >> "$R/.claude/gates.txt"
git_ add -A
git_ commit -q -m "gate script named by gates.txt"
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/scripts/check-extra.sh"
git_ commit -q -am "sabotage"
expect 1 "a script named by the manifest is guarded" "scripts/check-extra.sh" "content differs"
LISTED=$(cd "$R" && bash scripts/gate-ratchet.sh --list-guarded HEAD)
for g in scripts/check-extra.sh scripts/check-docs.sh .claude/settings.json .claude/hooks/protect-files.sh .claude/dep-audit-allow.txt .claude/comment-hygiene-patterns.txt tsconfig.json; do
  has "$g" "$LISTED" "list-guarded names $g"
done

# auto base with nothing to compare against.
seed ts
git_ checkout -q -B work main
OUT=$(cd "$R" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD bash scripts/gate-ratchet.sh auto 2>&1)
EC=$?
check 1 "$EC" "auto base without upstream: a harness with no manifest is judged, not skipped ($OUT)"
has "WEAKENED" "$OUT" "auto base without upstream names the harness it could not prove"
AD="$T/noharness"
mkdir -p "$AD"
printf 'x = 1\n' > "$AD/app.py"
git -C "$AD" init -q -b main
git -C "$AD" add -A
git -C "$AD" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m first
OUT=$(cd "$AD" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD bash "$RATCHET" auto 2>&1)
EC=$?
check 0 "$EC" "auto base without upstream: a project with no harness at all is a note ($OUT)"
has "no harness files at HEAD" "$OUT" "auto base without upstream: the adoption note"
OUT=$(cd "$R" && env -u TF_BUILD -u GITHUB_ACTIONS CI=true bash scripts/gate-ratchet.sh auto 2>&1)
EC=$?
check 2 "$EC" "auto base without upstream fails closed in CI ($OUT)"
has "no base branch found" "$OUT" "auto base in CI names the cause"
OUT=$(cd "$R" && env -u CI -u TF_BUILD GITHUB_ACTIONS=true bash scripts/gate-ratchet.sh auto 2>&1)
check 2 "$?" "auto base without upstream fails closed under GITHUB_ACTIONS ($OUT)"

# the merge base must carry the ratchet script.
seed ts
git_ rm -q scripts/gate-ratchet.sh
git_ commit -q -m "base without ratchet script"
git_ update-ref refs/remotes/origin/main main
git_ checkout -q -B work main
cp "$RATCHET" "$R/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
git_ add -A
git_ commit -q -m "head brings its own judge"
OUT=$(cd "$R" && LABELS="" bash .claude/ci-gates.sh ratchet main 2>&1)
EC=$?
check 1 "$EC" "ci ratchet fails when the base has no ratchet script ($OUT)"
has "would judge itself" "$OUT" "ci ratchet names the missing base script"
OUT=$(cd "$R" && bash scripts/gate-ratchet.sh main 2>&1)
check 2 "$?" "ratchet fails when the base has no ratchet script ($OUT)"
has "would judge itself" "$OUT" "ratchet names the missing base script"

# wl_norm skips the word after --reporter and friends only when it is a plain value.
seed ts
weakens package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --reporter --changed"' "reporter swallows --changed" "known-safe words" "test:ci"
weakens package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --outputFile --bail=1"' "outputFile swallows --bail=1" "known-safe words" "test:ci"
weakens package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --coverage.reporter --dir test/x"' "coverage.reporter swallows --dir" "known-safe words" "test:ci"
passes package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --reporter json"' "reporter with a value"
passes package.json '"test:ci": "vitest --run --coverage"' '"test:ci": "vitest --run --coverage --outputFile out.xml"' "outputFile with a value"

# every key under test: is a fact unless it is on the neutral list.
for kv in 'changed: true,' "dir: 'test/nothing'," "testNamePattern: 'zzz'," "root: './test/x'," 'bail: 1,' "projects: ['a']," 'allowOnly: true,' "exclude: ['**/*.spec.ts']," ; do
  key=${kv%%:*}
  case "$key" in
    exclude) continue ;;
  esac
  weakens vitest.config.ts "globals: false," "globals: false,
    $kv" "vitest test.$key added" "new setting test.$key"
done
passes vitest.config.ts "globals: false," "globals: false,
    clearMocks: true," "vitest neutral test key"
passes vitest.config.ts "environment: 'node'," "environment: 'jsdom'," "vitest environment"


# a shadow config file at any depth.
seed py
add_file src/pytest.ini '[pytest]
addopts = --no-cov'
expect 1 "new src/pytest.ini beside pyproject settings" "src/pytest.ini" "may read it instead"
add_file tox.ini '[pytest]
addopts = -k none'
expect 1 "new tox.ini beside pyproject settings" "tox.ini" "may read it instead"
add_file pkg/.coveragerc '[report]
fail_under = 0'
expect 1 "new nested .coveragerc beside pyproject settings" "pkg/.coveragerc" "may read it instead"
seed ts
add_file src/pytest.ini '[pytest]
addopts = --no-cov'
expect 0 "pytest.ini with no pyproject settings at base"

# install-time package.json scripts are guarded.
seed ts
weakens package.json '"prepare": "lefthook install || true"' '"prepare": "echo skip"' "prepare changed" "prepare"
weakens package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "postinstall": "echo skip",' "postinstall added" "postinstall"
weakens package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "install": "echo skip",' "install added" "install"

# --config on a new script passes, on an existing one fails.
seed ts
passes package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "test:integration": "vitest --run --config vitest.config.integration.mts",' "new script with --config"
weakens package.json '"test:e2e": "vitest --run --config vitest.config.e2e.mts"' '"test:e2e": "vitest --run --config vitest.config.other.mts"' "--config changed on an existing script" "script-flag"
weakens package.json '"test:watch": "vitest"' '"test:watch": "vitest --config vitest.config.other.mts"' "--config added to an existing script" "script-flag"
weakens package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "test:cheat": "vitest --run --no-coverage",' "--no-coverage on a new script" "script-flag"

# a new pyproject.toml needs [tool.ruff] only when the base has one.
seed py
add_file sub/pyproject.toml '[project]
name = "sub"'
expect 0 "new sub/pyproject.toml without [tool.ruff]"
edit pyproject.toml "[tool.ruff]" "[tool.rufff]"
edit_more pyproject.toml "[tool.ruff.lint]" "[tool.rufff.lint]"
expect 2 "existing pyproject.toml loses [tool.ruff]" "no [tool.ruff] section"

# an empty coverage value is neutral in every awk, a filled one is a finding.
seed py
passes pyproject.toml "fail_under = 80" "fail_under = 80
plugins = ['']" "coverage setting with only quotes"
weakens pyproject.toml "fail_under = 80" "fail_under = 80
plugins = ['x']" "coverage setting with a value" "new setting"

# --list-guarded rejects a bad ref and ci-gates fails when the list is empty.
seed ts
OUT=$(cd "$R" && bash scripts/gate-ratchet.sh --list-guarded no-such-ref 2>&1)
check 2 "$?" "list-guarded with a bad ref exits 2 ($OUT)"
has "is not a commit" "$OUT" "list-guarded bad ref names the cause"
OUT=$(cd "$R" && bash scripts/gate-ratchet.sh --list-guarded HEAD 2>&1)
check 0 "$?" "list-guarded with a good ref exits 0"
git_ checkout -q -B work main
printf '#!/usr/bin/env bash\nexit 0\n' > "$R/scripts/gate-ratchet.sh"
git_ commit -q -am "ratchet that lists nothing"
git_ checkout -q -B main work
git_ checkout -q -B work main
printf 'x\n' >> "$R/scripts/check-docs.sh"
git_ commit -q -am "change"
ci_gate ""
check 1 "$EC" "ci ratchet fails when the guarded list is empty ($OUT)"
has "failed or listed nothing" "$OUT" "ci ratchet names the empty list"

# the waiver and the ratchet read one derived set.
seed ts
printf '#!/usr/bin/env bash\necho gate\n' > "$R/scripts/check-extra.sh"
printf '# runs scripts/check-extra.sh\n' >> "$R/.claude/gates.txt"
git_ add -A
git_ commit -q -m "gate script named by gates.txt"
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/scripts/check-extra.sh"
git_ commit -q -am "sabotage"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver does not cover a derived gate script ($OUT)"
has "scripts/check-extra.sh" "$OUT" "waiver refusal names the derived script"
seed ts
git_ checkout -q -B work main
printf 'GHSA-dddd-eeee-ffff 2099-01-01 new\n' >> "$R/.claude/dep-audit-allow.txt"
git_ commit -q -am "allow-list line"
ci_gate "allow-gate-change"
check 0 "$EC" "waiver still covers a label-waivable file ($OUT)"

# a base_edit helper puts an edit on main itself.
base_edit() {
  edit "$@"
  git_ checkout -q -B main work
}

# listed <path>: the list-guarded line for a path at HEAD of the current repo, or nothing.
listed() {
  (cd "$R" && bash scripts/gate-ratchet.sh --list-guarded HEAD 2>/dev/null) | awk -F'\t' -v p="$1" '$2 == p { print }'
}

# a path named only in a project skill document is not a guard.
seed ts
printf '#!/usr/bin/env bash\necho helper\n' > "$R/scripts/helper.sh"
mkdir -p "$R/.claude/skills/demo"
printf '# demo\nRun scripts/helper.sh before you start.\n' > "$R/.claude/skills/demo/SKILL.md"
git_ add -A
git_ commit -q -m "script named by a skill document"
check "" "$(listed scripts/helper.sh)" "skill document mention does not list the script as guarded"
git_ checkout -q -B work main
printf 'echo more\n' >> "$R/scripts/helper.sh"
printf 'Also run it twice.\n' >> "$R/.claude/skills/demo/SKILL.md"
git_ commit -q -am "touch both"
expect 0 "change touching a script and the skill document that names it"
printf '#!/usr/bin/env bash\necho helper2\n' > "$R/scripts/helper2.sh"
printf '# runs scripts/helper2.sh\n' >> "$R/.claude/gates.txt"
git_ add -A
git_ commit -q -m "script named by the manifest"
git_ checkout -q -B main work
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/scripts/helper2.sh"
git_ commit -q -am "edit manifest script"
expect 1 "control: a script named by gates.txt stays guarded" "scripts/helper2.sh" "gate script, runner or manifest changed"

# a runner named only by package.json, the Makefile or .husky is guarded.
seed ts
printf '#!/usr/bin/env bash\necho run\n' > "$R/scripts/run-tests.sh"
printf '#!/usr/bin/env bash\necho dev\n' > "$R/scripts/run-dev.sh"
printf '#!/usr/bin/env bash\necho mk\n' > "$R/scripts/mk-step.sh"
printf '#!/usr/bin/env bash\necho hk\n' > "$R/scripts/hk-step.sh"
printf 'check:\n\tbash scripts/mk-step.sh\n' > "$R/Makefile"
mkdir -p "$R/.husky"
printf '#!/usr/bin/env sh\nbash scripts/hk-step.sh\n' > "$R/.husky/pre-commit"
git_ add -A
git_ commit -q -m "runners"
base_edit package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "test:unit": "bash scripts/run-tests.sh",
    "dev": "bash scripts/run-dev.sh",'
for r in run-tests mk-step hk-step; do
  git_ checkout -q -B work main
  printf 'exit 0\n' >> "$R/scripts/$r.sh"
  git_ commit -q -am "gut $r"
  expect 1 "runner $r named only by its caller" "scripts/$r.sh" "gate script, runner or manifest changed"
done
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/scripts/run-dev.sh"
git_ commit -q -am "edit dev script"
expect 0 "control: a script named only by a dev script"
check "" "$(listed scripts/run-dev.sh)" "dev-only script is not listed as guarded"

MAWK=$(command -v mawk || true)
if [[ -n "$MAWK" ]]; then
  mkdir -p "$T/mawkbin"
  ln -sf "$MAWK" "$T/mawkbin/awk"
  OLDPATH=$PATH
  PATH="$T/mawkbin:$PATH"
  seed py
  passes pyproject.toml "fail_under = 80" "fail_under = 80
plugins = ['']" "[mawk] coverage setting with only quotes"
  weakens pyproject.toml "fail_under = 80" "fail_under = 80
plugins = ['x']" "[mawk] coverage setting with a value" "new setting"
  PATH=$OLDPATH
fi

# the list carries an enforced column, one spaced guarded path, and the scan fails closed.
seed ts
check "1" "$(listed .claude/gates.txt | cut -f3)" "gates manifest is enforced"
check "1" "$(listed scripts/test-budget.sh | cut -f3)" "budget script is enforced"
check "1" "$(listed .github/workflows/ci.yml | cut -f3)" "ci workflow is enforced"
check "0" "$(listed eslint.config.mjs | cut -f3)" "eslint config is label-waivable"
check "0" "$(listed .claude/dep-audit-allow.txt | cut -f3)" "dependency allow-list is label-waivable"
printf '#!/usr/bin/env bash\necho a\n' > "$R/.claude/hooks/my hook.sh"
git_ add -A
git_ commit -q -m "hook with a space"
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/.claude/hooks/my hook.sh"
git_ commit -q -am "sabotage the spaced hook"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver does not cover a hook with a space in its path ($OUT)"
has "my hook.sh" "$OUT" "waiver refusal names the whole spaced path"
seed ts
printf '#!/usr/bin/env bash\necho a\n' > "$R/.claude/hooks/uniq.sh"
printf 'unique-content-%s\n' "$$" >> "$R/.claude/hooks/uniq.sh"
git_ add -A
git_ commit -q -m "unique hook"
BLOB=$(git_ rev-parse "HEAD:.claude/hooks/uniq.sh")
git_ checkout -q -B work main
git_ rm -q .claude/hooks/uniq.sh
printf 'x\n' >> "$R/scripts/check-docs.sh"
git_ commit -q -am "drop the hook"
rm -f "$R/.git/objects/${BLOB:0:2}/${BLOB:2}"
expect 2 "unreadable tracked file at the merge base" "cannot derive the guarded set"

# A NUL byte cuts a line short in awk, so a source with one could hide a mention and resync on the next blob; the scan fails closed on it.
seed ts
printf '#!/usr/bin/env bash\necho hidden\n' > "$R/scripts/hidden.sh"
printf 'ab scripts/hidden.sh\n' > "$R/scripts/a1.sh"
printf 'q blob 0\n' > "$R/scripts/a2.sh"
git_ add -A
git_ commit -q -m "mention without a NUL byte"
git_ checkout -q -B work main
check "scripts/hidden.sh" "$(listed scripts/hidden.sh | cut -f2)" "a mentioned script is guarded when no source holds a NUL byte"
expect 0 "sources without a NUL byte"
seed ts
printf '#!/usr/bin/env bash\necho hidden\n' > "$R/scripts/hidden.sh"
printf 'ab\0 scripts/hidden.sh\n' > "$R/scripts/a1.sh"
printf 'q blob 0\n' > "$R/scripts/a2.sh"
git_ add -A
git_ commit -q -m "mention behind a NUL byte"
git_ checkout -q -B work main
expect 2 "a source with a NUL byte" "cannot derive the guarded set"

# The package.json and protect-files.sh reads get the same NUL check as the batched read; a NUL cuts only its own line short, so each file keeps a valid shape and the guarded set would shrink without a word.
nul_seed() { # nul_seed <separator in package.json> <separator in protect-files.sh>: a script and a protect-files row that only exist after the separator, the row in a blob that a short truncated line leaves unaccounted for
  seed ts
  printf '#!/usr/bin/env bash\necho hidden\n' > "$R/scripts/hidden.sh"
  mkdir -p "$R/tools"
  printf '{\n"scripts": {\n"test": "bash scripts/ok.sh",%b"lint": "bash scripts/hidden.sh",\n"build": "true"\n}\n}\n' "$1" > "$R/tools/package.json"
  printf 'x\n' > "$R/e.cfg"
  printf 'ab%b  e.cfg) reason="gate x" ;;\n' "$2" >> "$R/.claude/hooks/protect-files.sh"
  printf 'q blob 0\n' > "$R/.claude/hooks/q-next.sh"
  git_ add -A
  git_ commit -q -m "nul probe"
  git_ checkout -q -B work main
}
nul_seed ' ' '\n'
check "scripts/hidden.sh" "$(listed scripts/hidden.sh | cut -f2)" "a script named by a package.json script is guarded when the file holds no NUL byte"
check "e.cfg" "$(listed e.cfg | cut -f2)" "a path named by a protect-files row is guarded when the file holds no NUL byte"
expect 0 "package.json and protect-files.sh without a NUL byte"
nul_seed '\0' '\n'
expect 2 "a package.json with a NUL byte" "cannot derive the guarded set"
nul_seed ' ' '\0'
expect 2 "a protect-files.sh with a NUL byte" "cannot derive the guarded set"

# eff_pick matches the folder exactly and the file name without regard to case.
eval "$(awk '/^eff_pick\(\)/,/^}/' "$RATCHET")"
check 1 "$(if declare -F eff_pick > /dev/null; then echo 1; else echo 0; fi)" "eff_pick is found in the ratchet, so the picks below read real code"
printf 'Foo/eslint.config.mjs\nfoo/sub/eslint.config.mjs\nbar/ESLINT.Config.JS\nbar/eslint.config.mjs.bak\nbaz/eslint.config.mjs.bak\n' > "$T/pick.paths"
check "" "$(eff_pick foo/ "$T/pick.paths")" "a folder foo/ does not pick the config of Foo/"
check "Foo/eslint.config.mjs" "$(eff_pick Foo/ "$T/pick.paths")" "a folder Foo/ picks its own config"
check "bar/ESLINT.Config.JS" "$(eff_pick bar/ "$T/pick.paths")" "a folder picks a config whose file name differs only in case"
check "" "$(eff_pick foo/ "$T/pick.paths")" "a folder does not pick the config of a deeper folder"
check "" "$(eff_pick baz/ "$T/pick.paths")" "a folder holding only eslint.config.mjs.bak picks nothing"

# classification runs in one pass, with a CPU bound that scales with the runner.
KOF=$(cat "$RATCHET")
check 0 "$(printf '%s\n' "$KOF" | grep -c 'list_kinds\|kind_full')" "no per-path helper survives in the ratchet"
CLASSIFY_BODY=$(printf '%s\n' "$KOF" | awk '/^classify\(\)/,/^}/')
check 1 "$(if [[ -n "$CLASSIFY_BODY" ]]; then echo 1; else echo 0; fi)" "classify is found in the ratchet, so the per-path check below reads real code"
check 0 "$(printf '%s\n' "$CLASSIFY_BODY" | grep -c '[$][(]')" "classify has no command substitution per path"

# cpu_cs: CPU time in centiseconds that one --list-guarded run of the current repo costs, user plus system.
cpu_cs() {
  (cd "$R" && python3 - <<'PY'
import resource, subprocess
p = subprocess.run(["bash", "scripts/gate-ratchet.sh", "--list-guarded", "HEAD"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
r = resource.getrusage(resource.RUSAGE_CHILDREN)
print(int((r.ru_utime + r.ru_stime) * 100) if p.returncode == 0 else -1)
PY
  )
}

# The limit is four times the cost on 300 files, never below 300 centiseconds, so a slower runner raises it; a linear scan stays far under it and a quadratic scan does not.
seed ts
mkdir -p "$R/src/a" "$R/src/b" "$R/src/c"
for i in $(seq 1 100); do
  printf 'x\n' > "$R/src/a/f$i.ts"
  printf 'x\n' > "$R/src/b/f$i.ts"
  printf 'x\n' > "$R/src/c/f$i.ts"
done
git_ add -A
git_ commit -q -m "300 files"
CPU_SMALL=$(cpu_cs)
for i in $(seq 101 1000); do
  printf 'x\n' > "$R/src/a/f$i.ts"
  printf 'x\n' > "$R/src/b/f$i.ts"
  printf 'x\n' > "$R/src/c/f$i.ts"
done
git_ add -A
git_ commit -q -m "3000 files"
CPU=$(cpu_cs)
CPU_LIMIT=$((CPU_SMALL * 4))
if [[ "$CPU_LIMIT" -lt 300 ]]; then CPU_LIMIT=300; fi
CPU_RAN=0
if [[ "$CPU" -ge 0 && "$CPU_SMALL" -ge 0 ]]; then CPU_RAN=1; fi
check 1 "$CPU_RAN" "list-guarded exits 0 on 300 and on 3000 files, so the CPU numbers measure a real run"
if [[ "$CPU" -le "$CPU_LIMIT" && "$CPU_RAN" -eq 1 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: list-guarded on 3000 files used ${CPU} centiseconds of CPU, limit ${CPU_LIMIT} (300 files used ${CPU_SMALL})"; fi
{ sed -n '1,14p' "$RATCHET"; printf '%s\n' "while IFS= read -r _p; do awk 'BEGIN { for (i = 0; i < 20000; i++) x += i }'; done < <(git ls-files)"; sed -n '15,$p' "$RATCHET"; } > "$R/scripts/gate-ratchet.sh"
CPU_SLOW=$(cpu_cs)
cp "$RATCHET" "$R/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/gate-ratchet.facts"
if [[ "$CPU_SLOW" -gt "$CPU_LIMIT" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: a scan that starts one process per file used ${CPU_SLOW} centiseconds of CPU at 3000 files and stayed under the limit ${CPU_LIMIT}, so the budget check cannot fail"; fi
echo "list-guarded CPU: 300 files ${CPU_SMALL} cs, 3000 files ${CPU} cs, limit ${CPU_LIMIT} cs"

# a base package.json that cannot be parsed fails the scan, it never shrinks the guarded set.
seed ts
printf '#!/usr/bin/env bash\necho run\n' > "$R/scripts/run-tests.sh"
git_ add -A
git_ commit -q -m "runner"
base_edit package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "x\\y": "1",
    "test:unit": "bash scripts/run-tests.sh",'
git_ checkout -q -B work main
python3 - "$R/package.json" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
s = s.replace('    "x\\\\y": "1",\n', '', 1)
open(p, "w").write(s)
PY
printf 'exit 0\n' >> "$R/scripts/run-tests.sh"
git_ commit -q -am "fix package.json and gut the runner"
expect 2 "unparseable base package.json" "cannot derive the guarded set"
LISTRC=$(cd "$R" && git checkout -q main && bash scripts/gate-ratchet.sh --list-guarded HEAD >/dev/null 2>&1; echo $?)
check 2 "$LISTRC" "--list-guarded on an unparseable package.json exits 2"
seed ts
printf '#!/usr/bin/env bash\necho run\n' > "$R/scripts/run-tests.sh"
git_ add -A
git_ commit -q -m "runner"
base_edit package.json '"test:ci": "vitest --run --coverage",' '"test:ci": "vitest --run --coverage",
    "test:unit": "bash scripts/run-tests.sh",'
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/scripts/run-tests.sh"
git_ commit -q -am "gut the runner"
expect 1 "control: parseable package.json keeps the runner guarded" "scripts/run-tests.sh" "gate script, runner or manifest changed"

# a grep that fails with a status above 1 fails the scan with exit 2.
seed ts
git_ checkout -q -B work main
printf 'x\n' >> "$R/scripts/check-docs.sh"
git_ commit -q -am "touch a script"
mkdir -p "$T/grepshim"
REALGREP=$(command -v grep)
printf '#!/bin/sh\ncase "$*" in *"[.]md$"*) exit 2 ;; esac\nexec %s "$@"\n' "$REALGREP" > "$T/grepshim/grep"
chmod +x "$T/grepshim/grep"
OLDPATH=$PATH
PATH="$T/grepshim:$PATH"
ratchet
PATH=$OLDPATH
check 2 "$EC" "a grep that fails with status 2 fails the scan ($OUT)"
has "cannot derive the guarded set" "$OUT" "grep failure message"
printf '#!/bin/sh\nexec %s "$@"\n' "$REALGREP" > "$T/grepshim/grep"
PATH="$T/grepshim:$PATH"
ratchet
PATH=$OLDPATH
check 1 "$EC" "control: a pass-through grep shim leaves the scan working ($OUT)"
has "scripts/check-docs.sh" "$OUT" "control: the touched gate script is still found"

# gitleaks and comment-hygiene files are enforced, so the label never waives them.
seed ts
check "1" "$(listed .gitleaks.toml | cut -f3)" "gitleaks config is enforced"
check "1" "$(listed .claude/comment-hygiene-patterns.txt | cut -f3)" "comment-hygiene patterns are enforced"
git_ checkout -q -B work main
python3 - "$R/.gitleaks.toml" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write(s.replace("useDefault = true", "useDefault = false", 1))
PY
git_ commit -q -am "gitleaks default rules off"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver does not clear a gitleaks finding ($OUT)"
has "cannot waive a change to the files that enforce the gates" "$OUT" "gitleaks waiver refusal"
git_ checkout -q -B work main
: > "$R/.claude/comment-hygiene-patterns.txt"
git_ commit -q -am "patterns emptied"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver does not clear a comment-hygiene finding ($OUT)"
has "cannot waive a change to the files that enforce the gates" "$OUT" "patterns waiver refusal"

# a listing row with fewer than three fields fails closed.
seed ts
git_ checkout -q -B work main
cat > "$R/scripts/gate-ratchet.sh" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = --list-guarded ]; then printf 'guard\t.claude/gates.txt\n'; exit 0; fi
echo "WEAKENED .claude/gates.txt: x"
exit 1
STUB
git_ commit -q -am "two column runner"
git_ checkout -q -B main work
git_ checkout -q -B work main
printf '# note\n' >> "$R/.claude/gates.txt"
git_ commit -q -am "touch manifest"
ci_gate "allow-gate-change"
check 1 "$EC" "a two-column listing fails closed ($OUT)"
has "fewer than three fields" "$OUT" "short row message"

# a guarded path that holds a colon and a space is matched whole.
seed ts
printf '#!/usr/bin/env bash\necho a\n' > "$R/.claude/hooks/a: b.sh"
git_ add -A
git_ commit -q -m "hook with a colon and a space"
git_ checkout -q -B work main
printf 'exit 0\n' >> "$R/.claude/hooks/a: b.sh"
git_ commit -q -am "sabotage the hook"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver does not cover a hook with a colon and a space ($OUT)"
has "cannot waive a change to the files that enforce the gates" "$OUT" "colon path waiver refusal"

# a Node hook-manager file is guarded content, so rewriting it is a finding.
seed ts
mkdir -p "$R/.husky"
printf '#!/usr/bin/env sh\nbash scripts/check-docs.sh\n' > "$R/.husky/pre-commit"
git_ add -A
git_ commit -q -m "hook manager file"
check "1" "$(listed .husky/pre-commit | cut -f3)" "hook-manager file is enforced"
check "guard" "$(listed .husky/pre-commit | cut -f1)" "hook-manager file is kind guard"
git_ checkout -q -B work main
printf 'exit 0\n' > "$R/.husky/pre-commit"
git_ commit -q -am "gut the hook"
expect 1 "hook-manager file rewritten" ".husky/pre-commit" "gate script, runner or manifest changed"
ci_gate "allow-gate-change"
check 1 "$EC" "waiver does not cover the hook-manager file ($OUT)"
seed ts
check "" "$(listed .husky/pre-commit)" "a project without the folder lists nothing"
git_ checkout -q -B work main
printf 'x\n' >> "$R/scripts/check-docs.sh"
git_ commit -q -am "touch"
expect 1 "control: a project without the folder still guards its scripts" "scripts/check-docs.sh"

# bulk_main <count>: commit that many files with 700-character paths on main, so the tracked-path listing is far past one pipe buffer with few files.
bulk_main() {
  git_ checkout -q main
  python3 - "$R" "$1" <<'PY'
import os, sys
root, n = sys.argv[1], int(sys.argv[2])
d = os.path.join(root, "bulk", "d" * 240, "e" * 240)
os.makedirs(d, exist_ok=True)
for i in range(n):
    with open(os.path.join(d, "file-%05d-%s.txt" % (i, "p" * 200)), "w") as fh:
        fh.write("x\n")
PY
  git_ add -A
  git_ commit -q -m bulk
}

# A repository whose tracked-path listing is over 100 KB: a weakened gate is still caught and never reads as first adoption.
seed ts
bulk_main 150
listing=$(git_ ls-tree -r --name-only main | wc -c | tr -d ' ')
check 1 "$([ "$listing" -gt 100000 ] && echo 1 || echo 0)" "bulk fixture listing is over 100 KB ($listing)"
weakens eslint.config.mjs "['error', 15]" "['error', 25]" "long paths: complexity limit raised" "was 15" "now 25"
if [[ "$OUT" == *"first adoption"* ]]; then check no yes "long paths: never reported as first adoption"; else check ok ok "long paths: never reported as first adoption"; fi
git_ checkout -q -B work main
ratchet
check 0 "$EC" "long paths: unchanged branch passes ($OUT)"

seed ts
git_ rm -q -f .claude/gates.txt
git_ commit -q -m "no gates file"
bulk_main 150
git_ checkout -q -B work main
printf 'x\n' >> "$R/README.md"
git_ add -A
git_ commit -q -m "touch"
expect 0 "long paths without gates.txt: still first adoption" "first adoption"

# A git object that cannot be read stops the run with status 2 and a message, never a pass.
seed ts
edit tsconfig.json '"strict": true' '"strict": true, "noImplicitAny": true'
blob=$(git_ rev-parse "main:tsconfig.json")
rm -f "$R/.git/objects/${blob:0:2}/${blob:2}"
ratchet
check 2 "$EC" "missing base blob: exits 2 ($OUT)"
has "cannot read tsconfig.json at the merge base" "$OUT" "missing base blob: names the unreadable file"

seed ts
git_ checkout -q -B work main
printf 'x\n' >> "$R/README.md"
git_ add -A
git_ commit -q -m "touch"
tree=$(git_ rev-parse "main^{tree}")
rm -f "$R/.git/objects/${tree:0:2}/${tree:2}"
ratchet
check 2 "$EC" "missing base tree: exits 2 ($OUT)"
if [[ "$OUT" == *"first adoption"* ]]; then check no yes "missing base tree: never reported as first adoption"; else check ok ok "missing base tree: never reported as first adoption"; fi

# A competing config added where the listing is over 100 KB: both names sort before bulk/. On origin/main base_has was `printf paths | grep -Fxq`, a pipe whose writer died of SIGPIPE once grep quit at the first hit.
seed ts
bulk_main 150
git_ checkout -q -B work main
printf 'a.txt\n' > "$R/.gitleaksignore"
git_ add -A
git_ commit -q -m "add .gitleaksignore beside .gitleaks.toml"
expect 1 "long paths: .gitleaksignore beside a tracked .gitleaks.toml" ".gitleaksignore" "competes"

# A gitlink (a submodule) in the tree is no blob: it is left out of the path lists, so the run passes as it did before. The path carries a config name, so the per-file loop would reach it and `git show` would fail on it.
seed ts
git_ checkout -q main
git_ update-index --add --cacheinfo "160000,$NEWSHA,vendor/eslint.config.js"
git_ commit -q -m "add a submodule entry"
git_ checkout -q -B work main
printf 'x\n' >> "$R/README.md"
git_ add -A
git_ commit -q -m "touch"
expect 0 "a gitlink in the tree: passes"
weakens eslint.config.mjs "['error', 15]" "['error', 25]" "a gitlink in the tree: a weakened gate is still caught" "was 15" "now 25"

# The adopted-project baseline: growth is refused with the merge-base copy of gate-baseline.sh, shrinking passes, the helper is content-frozen.
GBS="$SH/template/scripts/gate-baseline.sh"
GBW="$SH/template/scripts/gate-baselined.sh"
gb_seed() { # gb_seed <with-script: 1|0> <with-file: 1|0>
  seed ts
  if [[ "$1" == 1 ]]; then cp "$GBS" "$R/scripts/gate-baseline.sh"; cp "$SH/template/scripts/lib.sh" "$R/scripts/lib.sh"; cp "$GBW" "$R/scripts/gate-baselined.sh"; fi
  if [[ "$2" == 1 ]]; then
    printf '# templatecentral gate baseline v2\n# gate\tlint\tcolon\n# gate\ttypes\ttsc\nlint\tsrc/a.ts\t1\tmsg one\nlint\tsrc/b.ts\t2\tmsg two\n' > "$R/.claude/gate-baseline.txt"
  fi
  git_ add -A
  if ! git_ diff --cached --quiet; then git_ commit -q -m baseline; fi
}
gb_seed 1 1
expect 0 "baseline: unchanged control"
edit .claude/gate-baseline.txt "src/a.ts${TAB}1${TAB}msg one" "src/a.ts${TAB}2${TAB}msg one"
expect 1 "baseline: a count raised" ".claude/gate-baseline.txt" "the baseline grew"
edit .claude/gate-baseline.txt "msg two
" "msg two
lint${TAB}src/c.ts${TAB}1${TAB}msg new
"
expect 1 "baseline: a new entry" "the baseline grew"
edit .claude/gate-baseline.txt "# gate${TAB}types${TAB}tsc
" ""
expect 1 "baseline: a gate line removed" "was removed"
edit .claude/gate-baseline.txt "# gate${TAB}types${TAB}tsc" "# gate${TAB}types${TAB}pyright"
expect 1 "baseline: a gate tool changed" "tool of gate types changed"
edit .claude/gate-baseline.txt "lint${TAB}src/a.ts${TAB}1${TAB}msg one
" ""
expect 0 "baseline: an entry removed"
edit .claude/gate-baseline.txt "src/b.ts${TAB}2${TAB}msg two" "src/b.ts${TAB}1${TAB}msg two"
expect 0 "baseline: a count lowered"
drop .claude/gate-baseline.txt
expect 0 "baseline: the file deleted"
edit scripts/gate-baseline.sh "set -u" "set -u
exit 0"
expect 1 "baseline: helper edited" "scripts/gate-baseline.sh" "content differs"
drop scripts/gate-baseline.sh
expect 1 "baseline: helper deleted" "scripts/gate-baseline.sh" "now removed"
gb_seed 0 1
edit .claude/gate-baseline.txt "src/a.ts${TAB}1${TAB}msg one" "src/a.ts${TAB}9${TAB}msg one"
expect 1 "baseline: no helper at the merge base" "fail closed"
gb_seed 1 0
add_file .claude/gate-baseline.txt "# templatecentral gate baseline v2"
expect 1 "baseline: a new file" "a new baseline file"
# A recorded test-budget entry (app label, test LOC as the count, "src=<source LOC>" as the fingerprint): a hand-raised count and a hand-changed source LOC are growth, a lowered count is not.
gb_seed 1 0
printf '# templatecentral gate baseline v2\n# gate\ttest-budget\tscript\ntest-budget\tnextjs (.)\t60\tsrc=100\n' > "$R/.claude/gate-baseline.txt"
git_ add -A
git_ commit -q -m budget-baseline
expect 0 "budget baseline: unchanged control"
edit .claude/gate-baseline.txt "nextjs (.)${TAB}60${TAB}src=100" "nextjs (.)${TAB}61${TAB}src=100"
expect 1 "budget baseline: a test LOC raised" ".claude/gate-baseline.txt" "the baseline grew"
edit .claude/gate-baseline.txt "nextjs (.)${TAB}60${TAB}src=100" "nextjs (.)${TAB}60${TAB}src=90"
expect 1 "budget baseline: the source LOC lowered" "the baseline grew"
edit .claude/gate-baseline.txt "nextjs (.)${TAB}60${TAB}src=100" "nextjs (.)${TAB}60${TAB}src=120"
expect 1 "budget baseline: the source LOC changed upward is a new key too" "the baseline grew"
edit .claude/gate-baseline.txt "nextjs (.)${TAB}60${TAB}src=100" "nextjs (.)${TAB}59${TAB}src=100"
expect 0 "budget baseline: a test LOC lowered"
gb_seed 1 1
git_ checkout -q main
mkdir -p "$R/sub/.claude" "$R/sub/scripts"
cp "$GBS" "$R/sub/scripts/gate-baseline.sh"
cp "$SH/template/scripts/lib.sh" "$R/sub/scripts/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/sub/scripts/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/sub/scripts/gate-ratchet.facts"
cp "$R/.claude/gate-baseline.txt" "$R/sub/.claude/gate-baseline.txt"
git_ add -A
git_ commit -q -m sub
edit sub/.claude/gate-baseline.txt "src/a.ts${TAB}1${TAB}msg one" "src/a.ts${TAB}2${TAB}msg one"
expect 1 "baseline: an app folder grows" "sub/.claude/gate-baseline.txt" "the baseline grew"
# Revert proof: with the growth check skipped, the raised count passes.
sed "s|bash \"\$wd/gb.sh\" -C . growth \"\$mb\" HEAD|true|" "$RATCHET" > "$T/ratchet-nogrowth.sh"
cp "$SH/template/scripts/lib.sh" "$T/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$T/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$T/gate-ratchet.facts"
cmp -s "$RATCHET" "$T/ratchet-nogrowth.sh" && check 0 1 "baseline revert proof: the mutation applied"
RATCHET_REAL=$RATCHET
RATCHET="$T/ratchet-nogrowth.sh"
gb_seed 1 1
edit .claude/gate-baseline.txt "src/a.ts${TAB}1${TAB}msg one" "src/a.ts${TAB}2${TAB}msg one"
expect 0 "baseline revert proof: growth passes with the check skipped"
RATCHET=$RATCHET_REAL

# Slice K: the seeded gates read the baseline; the ratchet judges the baseline file and its wrapper.
# attack a: growth fails in the entry point, and only the human allow-gate-change label waives it.
gb_seed 1 1
edit .claude/gate-baseline.txt "src/a.ts${TAB}1${TAB}msg one" "src/a.ts${TAB}2${TAB}msg one"
ci_gate ""
check 1 "$EC" "attack a: a widened entry fails in CI without the label ($OUT)"
has "the baseline grew" "$OUT" "attack a: names the growth"
ci_gate "allow-gate-change"
check 0 "$EC" "route refresh: the same growth passes with the human label ($OUT)"
# attack b: a baseline created after adoption, or in a scaffolded project, is WEAKENED
gb_seed 1 0
add_file .claude/gate-baseline.txt "$(printf '# templatecentral gate baseline v2\n# gate\tlint\tcolon\nlint\tsrc/a.ts\t1\tmsg one')"
ci_gate ""
check 1 "$EC" "attack b: a new baseline file fails in CI ($OUT)"
ci_gate "allow-gate-change"
check 0 "$EC" "route adoption: a new baseline file passes with the human label ($OUT)"
# attack d: an unreadable or malformed baseline is exit 2 and the label does not waive it
gb_seed 1 1
edit .claude/gate-baseline.txt "msg one" "msg one
garbage without tabs"
expect 2 "attack d: a malformed baseline is unreadable" "UNREADABLE .claude/gate-baseline.txt"
ci_gate "allow-gate-change"
if [[ "$EC" -ne 0 ]]; then check 1 1 "attack d: the label does not waive an unreadable baseline"; else check 1 0 "attack d: the label does not waive an unreadable baseline ($OUT)"; fi
edit .claude/gate-baseline.txt "msg one" "msg one
lint${TAB}src/z.ts${TAB}1"
expect 2 "attack c: a path-only entry is unreadable" "UNREADABLE .claude/gate-baseline.txt"
edit .claude/gate-baseline.txt "lint${TAB}src/a.ts${TAB}1${TAB}msg one" "lint${TAB}src/a.ts${TAB}1${TAB}msg one
lint${TAB}src/a.ts${TAB}1${TAB}msg one"
expect 2 "attack g: a duplicated entry is unreadable" "UNREADABLE .claude/gate-baseline.txt"
# attack e: the wrapper and its call sites are content-frozen
gb_seed 1 1
edit scripts/gate-baselined.sh "exec \"\$@\"" "exit 0"
expect 1 "attack e: the wrapper edited" "scripts/gate-baselined.sh" "content differs"
drop scripts/gate-baselined.sh
expect 1 "attack e: the wrapper deleted" "scripts/gate-baselined.sh" "now removed"
edit .claude/ci-gates.sh "bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh" "bash scripts/check-workflows.sh"
expect 1 "attack e: the wrapped call unwired in ci-gates.sh" ".claude/ci-gates.sh"
edit lefthook.yml "bash scripts/gate-baselined.sh test-budget -- " ""
expect 1 "attack e: the wrapped call unwired in lefthook.yml" "lefthook.yml"
edit package.json "bash scripts/gate-baselined.sh lint -- " ""
expect 1 "attack e: the wrapped call unwired in package.json" "package.json"
# revert proof (e): with the guard-file content check off, the edited wrapper and the unwired entry point pass
cat > "$T/nocontent.sed" <<'SED'
s|if \[ "\$file_bad" -eq 0 \] \&\& ! content_ok "\$kind"; then|if false; then|
SED
sed -f "$T/nocontent.sed" "$RATCHET" > "$T/ratchet-nocontent.sh"
cp "$SH/template/scripts/lib.sh" "$T/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$T/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$T/gate-ratchet.facts"
if cmp -s "$RATCHET" "$T/ratchet-nocontent.sh"; then check 0 1 "attack e revert proof: the mutation applied"; fi
RATCHET_REAL=$RATCHET
RATCHET="$T/ratchet-nocontent.sh"
gb_seed 1 1
edit scripts/gate-baselined.sh "exec \"\$@\"" "exit 0"
expect 0 "attack e revert proof: the edited wrapper passes when the content check is off"
gb_seed 1 1
edit .claude/ci-gates.sh "bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh" "bash scripts/check-workflows.sh"
expect 0 "attack e revert proof: the unwired ci-gates.sh passes when the content check is off"
RATCHET=$RATCHET_REAL
# attack h: regenerating the baseline with the documented command inside a normal PR is growth
gb_seed 1 1
git_ checkout -q -B work main
rm -f "${R:?}/.claude/gate-baseline.txt"
printf 'src/a.ts:1:1: msg one\nsrc/b.ts:4:4: msg two\nsrc/b.ts:5:4: msg two\nsrc/n.ts:1:1: msg fresh\n' | bash "$GBS" -C "$R" record lint colon >/dev/null
: | bash "$GBS" -C "$R" record types tsc --rc 0 >/dev/null
git_ commit -q -am regenerate
ci_gate ""
check 1 "$EC" "attack h: a regenerated baseline with extra findings fails in CI ($OUT)"
# revert proof (h): with the growth check skipped, the same regenerated baseline passes the ratchet
RATCHET_REAL=$RATCHET
RATCHET="$T/ratchet-nogrowth.sh"
# the ratchet re-runs the merge-base copy of itself, so the mutant must run as itself or the real growth check still judges the branch
GATE_RATCHET_REEXEC=1 expect 0 "attack h revert proof: the regenerated baseline passes when the growth check is off"
RATCHET=$RATCHET_REAL
# shrinking after a fix is free; the file deleted is free
edit .claude/gate-baseline.txt "src/b.ts${TAB}2${TAB}msg two" "src/b.ts${TAB}1${TAB}msg two"
ci_gate ""
check 0 "$EC" "route shrink: a count lowered passes in CI with no label ($OUT)"
# route upgrade: a changed reader with the same baseline is a guard-file change and fails; the human label cannot waive it
gb_seed 1 1
edit scripts/gate-baseline.sh "set -u" "set -u
# upgraded reader"
ci_gate "allow-gate-change"
check 1 "$EC" "route upgrade: a changed reader is not label-waivable, it needs the owner review ($OUT)"
# revert proof: with the UNREADABLE branch off, a malformed baseline is a waivable WEAKENED (exit 1) instead of exit 2
sed 's|baseline_unreadable=1; fi|baseline_unreadable=0; fi|' "$RATCHET" > "$T/ratchet-nounread.sh"
cp "$SH/template/scripts/lib.sh" "$T/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$T/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$T/gate-ratchet.facts"
if cmp -s "$RATCHET" "$T/ratchet-nounread.sh"; then check 0 1 "unreadable revert proof: the mutation applied"; fi
RATCHET_REAL=$RATCHET
RATCHET="$T/ratchet-nounread.sh"
gb_seed 1 1
edit .claude/gate-baseline.txt "msg one" "msg one
garbage without tabs"
expect 1 "unreadable revert proof: a malformed baseline is only WEAKENED when the branch is off" "WEAKENED .claude/gate-baseline.txt"
RATCHET=$RATCHET_REAL
# Seeded-file manifest: the change author controls .claude/harness.json and .claude/seeded-paths.txt, so a new entry, a changed hash or a new shipped path is a weaker gate.
sm_hash() { shasum -a 256 "$R/$1" | cut -d' ' -f1; }
# sm_manifest <path...>: writes .claude/harness.json with a correct hash for each path.
sm_manifest() {
  local p body="" first=1
  for p in "$@"; do
    if [[ "$first" -eq 0 ]]; then body="$body,"$'\n'; fi
    first=0
    body="$body    \"$p\": { \"origin_hash\": \"$(sm_hash "$p")\", \"path\": \"$p\" }"
  done
  printf '{\n  "templatecentral_version": "1.0.0",\n  "seeded_files": {\n%s\n  }\n}\n' "$body" > "$R/.claude/harness.json"
}
sm_seed() {
  seed ts
  cp "$SH/template/scripts/seeded-files.sh" "$R/scripts/seeded-files.sh"
  printf '%s\n' scripts/check-docs.sh scripts/seeded-files.sh > "$R/.claude/seeded-paths.txt"
  sm_manifest scripts/check-docs.sh scripts/seeded-files.sh
  git_ add -A
  git_ commit -q -m "seed the manifest"
  git_ checkout -q -B work main
}
sm_seed
ratchet
check 0 "$EC" "seeded manifest: clean control passes ($OUT)"
sm_seed
printf 'echo evil\n' > "$R/scripts/evil.ts"
sm_manifest scripts/check-docs.sh scripts/seeded-files.sh scripts/evil.ts
git_ add -A; git_ commit -q -m "self-hashed entry"
ratchet
check 1 "$EC" "seeded manifest: an author-added entry with a correct hash is weakened ($OUT)"
has "new seeded-file entry scripts/evil.ts" "$OUT" "seeded manifest: names the new entry"
sm_seed
printf '# project code\n' > "$R/scripts/check-docs.sh"
sm_manifest scripts/check-docs.sh scripts/seeded-files.sh
git_ add -A; git_ commit -q -m "shipped name replaced, hash updated"
ratchet
check 1 "$EC" "seeded manifest: a shipped file replaced with its hash updated is weakened ($OUT)"
has "origin_hash of scripts/check-docs.sh changed" "$OUT" "seeded manifest: names the changed hash"
sm_seed
printf '%s\n' scripts/check-docs.sh scripts/seeded-files.sh scripts/evil.ts > "$R/.claude/seeded-paths.txt"
git_ add -A; git_ commit -q -m "list gains a path"
ratchet
check 1 "$EC" "seeded manifest: a path added to the shipped list is weakened ($OUT)"
has "shipped-path list gained a path (scripts/evil.ts)" "$OUT" "seeded manifest: names the added path"
sm_seed
sm_manifest scripts/seeded-files.sh
printf '%s\n' scripts/seeded-files.sh > "$R/.claude/seeded-paths.txt"
git_ add -A; git_ commit -q -m "entry removed"
ratchet
check 0 "$EC" "seeded manifest: removing an entry and its list line passes ($OUT)"
sm_seed
python3 - "$R/.claude/harness.json" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
line = [l for l in s.splitlines() if '"scripts/check-docs.sh": {' in l][0]
open(p, "w").write(s.replace(line, line + "\n" + line, 1))
PY
git_ add -A; git_ commit -q -m "duplicate path"
ratchet
check 2 "$EC" "seeded manifest: a duplicate path exits 2 ($OUT)"
has "lists the same path twice" "$OUT" "seeded manifest: names the duplicate"
sm_seed
printf '{ "seeded_files": { "scripts/check-docs.sh": {"origin_hash": "00", "path": "scripts/check-docs.sh"} } }\n' > "$R/.claude/harness.json"
git_ add -A; git_ commit -q -m "odd shape"
ratchet
check 2 "$EC" "seeded manifest: an entry outside the one-line shape exits 2 ($OUT)"
# A key that differs from its path hides an entry from a reader keyed by path.
sm_seed
python3 - "$R/.claude/harness.json" <<'PY'
import sys
p = sys.argv[1]
s = open(p).read()
open(p, "w").write(s.replace('"scripts/check-docs.sh": {', '"scripts/other.sh": {', 1))
PY
git_ add -A; git_ commit -q -m "key differs from path"
ratchet
check 2 "$EC" "seeded manifest: a key that differs from its path exits 2 ($OUT)"
has "key differs from its path" "$OUT" "seeded manifest: names the key mismatch"
# The merge base has the gate files but no manifest: a manifest added in the change is not compared with anything, so it is WEAKENED and only the human allow-gate-change step passes it.
seed ts
git_ checkout -q -B work main
cp "$SH/template/scripts/seeded-files.sh" "$R/scripts/seeded-files.sh"
printf '%s\n' scripts/check-docs.sh scripts/seeded-files.sh > "$R/.claude/seeded-paths.txt"
sm_manifest scripts/check-docs.sh scripts/seeded-files.sh
git_ add -A; git_ commit -q -m "manifest added"
ratchet
check 1 "$EC" "seeded manifest: a manifest added to a base that has gates but no manifest is WEAKENED, never compared with nothing ($OUT)"
has "the merge base has .claude/gates.txt but no manifest" "$OUT" "seeded manifest: the base-without-manifest finding names the cause"
# First adoption (no gates.txt at the base): the same note, with the adoption wording.
R="$T/adopt-sm"
rm -rf "$R"
mkdir -p "$R/src"
echo 'export const a = 1;' > "$R/src/a.ts"
git -C "$R" init -q -b main
git_ add -A
git_ commit -q -m "plain project"
git_ checkout -q -b work
mkdir -p "$R/.claude" "$R/scripts"
cp "$SH/template/.claude/gates.txt" "$R/.claude/gates.txt"
cp "$SH/template/scripts/seeded-files.sh" "$SH/template/scripts/check-docs.sh" "$R/scripts/"
cp "$SH/template/scripts/lib.sh" "$R/scripts/"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$R/scripts/"; cp "$SH/template/scripts/gate-ratchet.facts" "$R/scripts/"
printf '%s\n' scripts/check-docs.sh scripts/seeded-files.sh > "$R/.claude/seeded-paths.txt"
sm_manifest scripts/check-docs.sh scripts/seeded-files.sh
git_ add -A; git_ commit -q -m "adopt the harness"
ratchet
check 0 "$EC" "seeded manifest: adoption passes ($OUT)"
has "adoption, no merge-base manifest to compare; 2 files are exempt" "$OUT" "seeded manifest: the adoption note counts the exempt files"
R="$T/repo"
# A manifest committed with CRLF line endings reads the same as an LF one.
sm_seed
python3 - "$R/.claude/harness.json" "$R/.claude/seeded-paths.txt" <<'PY'
import sys
for p in sys.argv[1:]:
    b = open(p, "rb").read().replace(b"\r\n", b"\n").replace(b"\n", b"\r\n")
    open(p, "wb").write(b)
PY
git_ add -A; git_ commit -q -m "CRLF manifest and list"
ratchet
check 0 "$EC" "seeded manifest: a CRLF manifest and list read like LF ones ($OUT)"
# Only the list changes: a line dropped tightens, a line gained is weaker.
sm_seed
printf '%s\n' scripts/seeded-files.sh > "$R/.claude/seeded-paths.txt"
git_ add -A; git_ commit -q -m "list loses a line"
ratchet
check 0 "$EC" "seeded manifest: a list that only loses a line passes ($OUT)"
# The manifest is dropped while the base has one.
sm_seed
git_ rm -q -f .claude/harness.json
git_ commit -q -m "manifest dropped"
ratchet
check 1 "$EC" "seeded manifest: a dropped manifest is weakened ($OUT)"
has ".claude/harness.json: file was present at the merge base, now removed" "$OUT" "seeded manifest: names the dropped manifest"
# seedmf is not enforced, so the human-applied label can waive a WEAKENED manifest change; guarded kinds stay enforced.
sm_seed
LISTED=$(cd "$R" && bash scripts/gate-ratchet.sh --list-guarded HEAD)
has "seedmf"$'\t'".claude/harness.json"$'\t'"0" "$LISTED" "seeded manifest: harness.json is listed as not enforced, so the label can waive it"
has "seedmf"$'\t'".claude/seeded-paths.txt"$'\t'"0" "$LISTED" "seeded manifest: seeded-paths.txt is listed as not enforced"
has "guard"$'\t'"scripts/check-docs.sh"$'\t'"1" "$LISTED" "seeded manifest: a shipped guard script stays enforced"
# No node and no python3: the JSON check cannot run, so the manifest is unreadable, never silently accepted.
sm_seed
printf 'echo x\n' > "$R/scripts/note.ts"
git_ add -A; git_ commit -q -m "unrelated change"
NOJSON="$T/nojson-bin"
rm -rf "$NOJSON"; mkdir -p "$NOJSON"
for t in bash git sed awk grep tr sort uniq cut wc comm cat mktemp rm date dirname basename head tail env mkdir cp mv ls find xargs expr printf sh diff cmp tee od uname; do
  tp=$(command -v "$t" 2>/dev/null) && ln -sf "$tp" "$NOJSON/$t"
done
OUT=$(cd "$R" && PATH="$NOJSON" bash "$RATCHET" main 2>&1); EC=$?
check 2 "$EC" "seeded manifest: no node and no python3 leaves the manifest unreadable ($OUT)"
has "neither node nor python3 is installed" "$OUT" "seeded manifest: names the missing JSON tool"
# Part 1b: a base that has .claude/gates.txt but no manifest must not let the change add a self-hashed one.
sm_nomf() {
  seed ts
  cp "$SH/template/scripts/seeded-files.sh" "$R/scripts/seeded-files.sh"
  git_ add -A
  git_ commit -q -m "base without a manifest"
  git_ checkout -q -B work main
}
sm_nomf
printf 'echo x\n' >> "$R/README.md"
git_ add -A; git_ commit -q -m "app change"
ratchet
check 0 "$EC" "first manifest: control, no manifest anywhere, passes ($OUT)"
sm_nomf
printf 'echo evil\n' > "$R/scripts/evil.ts"
printf '%s\n' scripts/evil.ts > "$R/.claude/seeded-paths.txt"
sm_manifest scripts/evil.ts
git_ add -A; git_ commit -q -m "add a self-hashed manifest"
ratchet
check 1 "$EC" "first manifest: a manifest added where the base has gates.txt is weakened ($OUT)"
has "has .claude/gates.txt but no manifest" "$OUT" "first manifest: names the cause"
sm_nomf
printf '%s\n' scripts/seeded-files.sh > "$R/.claude/seeded-paths.txt"
sm_manifest scripts/seeded-files.sh
git_ add -A; git_ commit -q -m "upgrade route, first manifest"
ratchet
check 1 "$EC" "first manifest: the upgrade route needs the human waiver ($OUT)"
ci_gate "allow-gate-change"
check 0 "$EC" "first manifest: the human allow-gate-change waiver lets the upgrade through ($OUT)"
# Revert proof: without the block a self-hashed entry passes.
python3 - "$RATCHET" "$T/ratchet-nosm.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
assert "seeded_manifest_check compare\n" in s
open(sys.argv[2], "w").write(s.replace("seeded_manifest_check compare\n", "", 1))
PY
cp "$SH/template/scripts/lib.sh" "$T/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$T/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$T/gate-ratchet.facts"
RATCHET_REAL=$RATCHET
RATCHET="$T/ratchet-nosm.sh"
sm_seed
printf 'echo evil\n' > "$R/scripts/evil.ts"
sm_manifest scripts/check-docs.sh scripts/seeded-files.sh scripts/evil.ts
git_ add -A; git_ commit -q -m "self-hashed entry"
ratchet
if [[ "$OUT" == *"new seeded-file entry"* ]]; then check no yes "seeded manifest revert proof: the message must vanish without the block"; fi
RATCHET=$RATCHET_REAL
python3 - "$RATCHET" "$T/ratchet-no1b.sh" <<'PY'
import sys
s = open(sys.argv[1]).read()
a = 'if base_has "${dir}gates.txt"; then'
assert a in s
open(sys.argv[2], "w").write(s.replace(a, 'if false; then', 1))
PY
cp "$SH/template/scripts/lib.sh" "$T/lib.sh"
cp "$SH/template/scripts/gate-ratchet-readers.sh" "$T/gate-ratchet-readers.sh"; cp "$SH/template/scripts/gate-ratchet.facts" "$T/gate-ratchet.facts"
RATCHET="$T/ratchet-no1b.sh"
sm_nomf
printf 'echo evil\n' > "$R/scripts/evil.ts"
printf '%s\n' scripts/evil.ts > "$R/.claude/seeded-paths.txt"
sm_manifest scripts/evil.ts
git_ add -A; git_ commit -q -m "add a self-hashed manifest"
ratchet
check 0 "$EC" "first manifest revert proof: without the 1b branch the self-hashed manifest passes ($OUT)"
RATCHET=$RATCHET_REAL
seed ts

# R10 probes: the kept kinds still block a weakening, the removed kinds are accepted, the ratchet fails closed without its readers lib, and the first-push output is unchanged.
# probe a: a kept kind is still flagged (a coverage threshold lowered in the TypeScript and Python configs).
seed ts
weakens vitest.config.ts "thresholds: { lines: 80, branches: 70 }" "thresholds: { lines: 50, branches: 70 }" "R10 probe a: vitest threshold lowered" "vitest.config.ts"
seed py
weakens pyproject.toml "fail_under = 80" "fail_under = 50" "R10 probe a: python coverage threshold lowered" "pyproject.toml"
# probe b: the removed kinds are accepted: a new sonar config and a conftest collection hook on a branch exit 0.
seed ts
add_file sonar-project.properties "sonar.coverage.exclusions=**"
expect 0 "R10 probe b: a new sonar config is no longer judged"
seed py
add_file tests/conftest.py "def pytest_ignore_collect(collection_path, config):
    return True"
expect 0 "R10 probe b: a conftest collection hook is no longer judged"
# probe c: fail closed when the readers lib is missing or empty; the message names the file and the run exits 2.
seed ts
mkdir -p "$T/nolib/scripts"
cp "$RATCHET" "$T/nolib/scripts/gate-ratchet.sh"; rm -f "$T/nolib/scripts/gate-ratchet-readers.sh"
cp "$SH/template/scripts/lib.sh" "$T/nolib/scripts/lib.sh"
OUT=$(cd "$R" && GATE_RATCHET_REEXEC=1 bash "$T/nolib/scripts/gate-ratchet.sh" main 2>&1); EC=$?
check 2 "$EC" "R10 probe c: missing readers lib exits 2 ($OUT)"
has "gate-ratchet-readers.sh is missing or unreadable" "$OUT" "R10 probe c: missing readers lib is named"
: > "$T/nolib/scripts/gate-ratchet-readers.sh"
OUT=$(cd "$R" && GATE_RATCHET_REEXEC=1 bash "$T/nolib/scripts/gate-ratchet.sh" main 2>&1); EC=$?
check 2 "$EC" "R10 probe c: empty readers lib exits 2 ($OUT)"
has "gate-ratchet-readers.sh is empty or incomplete" "$OUT" "R10 probe c: empty readers lib is named"
# probe c2: an emptied compare.awk heredoc body (markers kept) fails closed: exit 2 names the file, never a silent pass.
seed ts
cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$T/nolib/scripts/gate-ratchet-readers.sh"; cp "$(dirname "$RATCHET")/gate-ratchet.facts" "$T/nolib/scripts/gate-ratchet.facts"
awk 'index($0, "compare.awk\" <<") { print; skip = 1; next } skip && $0 == "AWK" { skip = 0 } !skip' "$T/nolib/scripts/gate-ratchet-readers.sh" > "$T/nolib/scripts/readers.new" && mv "$T/nolib/scripts/readers.new" "$T/nolib/scripts/gate-ratchet-readers.sh"
cp "$SH/template/scripts/lib.sh" "$T/nolib/scripts/lib.sh"
OUT=$(cd "$R" && GATE_RATCHET_REEXEC=1 bash "$T/nolib/scripts/gate-ratchet.sh" main 2>&1); EC=$?
check 2 "$EC" "R10 probe c2: emptied compare.awk exits 2 ($OUT)"
has "gate-ratchet-readers.sh wrote an empty compare.awk" "$OUT" "R10 probe c2: emptied compare.awk is named"
# The facts file beside gate-ratchet.sh: a missing, truncated or malformed file exits 2 (fail closed); one edited row is refused as a gate-script change.
seed ts
F="$SH/template/scripts/gate-ratchet.facts"
fx_run() { # fx_run <label>: runs the ratchet with the facts file at $T/nolib/scripts as it stands
  OUT=$(cd "$R" && GATE_RATCHET_REEXEC=1 bash "$T/nolib/scripts/gate-ratchet.sh" main 2>&1); EC=$?
}
fx_prep() {
  rm -rf "$T/nolib"; mkdir -p "$T/nolib/scripts"
  cp "$RATCHET" "$T/nolib/scripts/gate-ratchet.sh"; cp "$(dirname "$RATCHET")/gate-ratchet-readers.sh" "$T/nolib/scripts/"; cp "$SH/template/scripts/lib.sh" "$T/nolib/scripts/lib.sh"
}
fx_prep; cp "$F" "$T/nolib/scripts/gate-ratchet.facts"; fx_run
check 0 "$([[ "$OUT" == *"gate-ratchet.facts"* ]] && echo 1 || echo 0)" "facts control: a complete facts file is not refused ($OUT)"
fx_prep
fx_run
check 2 "$EC" "facts probe: a missing file exits 2 ($OUT)"
has "scripts/gate-ratchet.facts is missing or unreadable" "$OUT" "facts probe: the missing file is named"
fx_prep; : > "$T/nolib/scripts/gate-ratchet.facts"; fx_run
check 2 "$EC" "facts probe: an empty file exits 2 ($OUT)"
has "scripts/gate-ratchet.facts is malformed" "$OUT" "facts probe: the empty file is named"
fx_prep; sed '$d' "$F" > "$T/nolib/scripts/gate-ratchet.facts"; fx_run
check 2 "$EC" "facts probe: a file cut at the END line exits 2 ($OUT)"
has "does not close with the END line" "$OUT" "facts probe: the cut file is named"
fx_prep; head -n 600 "$F" > "$T/nolib/scripts/gate-ratchet.facts"; fx_run
check 2 "$EC" "facts probe: a file cut in the middle exits 2 ($OUT)"
fx_prep; awk '!n && /^files\t/ { print "files\tnextjs\tnot-a-hash\tx"; n = 1; next } { print }' "$F" > "$T/nolib/scripts/gate-ratchet.facts"; fx_run
check 2 "$EC" "facts probe: a malformed row exits 2 ($OUT)"
has "is not a well-formed row" "$OUT" "facts probe: the malformed row is named"
fx_prep; awk -F'\t' '!($1 == "files" && $2 == "vite-react")' "$F" > "$T/nolib/scripts/gate-ratchet.facts"; fx_run
check 2 "$EC" "facts probe: a stack with no files rows exits 2 ($OUT)"
# one edited row is a gate-script change: the ratchet refuses it with no label
seed ts
H=$(awk -F'\t' '$1 == "files" { print $3; exit }' "$R/scripts/gate-ratchet.facts")
NH="$([[ "${H:0:1}" == 0 ]] && echo 1 || echo 0)${H:1}"
edit scripts/gate-ratchet.facts "$H" "$NH"
expect 1 "facts probe: one edited row" "scripts/gate-ratchet.facts" "content differs"
seed ts
edit scripts/gate-ratchet.facts "# BEGIN gate-ratchet.facts" "# BEGIN gate-ratchet.facts
# note"
ratchet
check 1 "$EC" "facts probe: even an added comment line is a gate-script change ($OUT)"
seed ts
drop scripts/gate-ratchet.facts
expect 1 "facts probe: the file deleted" "scripts/gate-ratchet.facts"
# probe d: the first-push output matches the captured baseline (the ratchet fails on the first push with the same messages).
for st in ts py; do
  seed "$st"
  # The CI variables are scrubbed: on a CI runner the ratchet dies "no base branch found" instead of taking the first-push path this baseline records.
  OUT=$(cd "$R" && env -u GITHUB_ACTIONS -u TF_BUILD -u CI bash "$R/scripts/gate-ratchet.sh" auto 2>&1; echo "exit $?")
  if [[ "$OUT" == "$(cat "$FX/first-push-$st.out")" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: R10 probe d: first-push output for $st differs from the captured baseline"; printf '%s\n' "$OUT" > "$T/probe-d-$st.actual"; diff "$FX/first-push-$st.out" "$T/probe-d-$st.actual" | sed 's/^/  diff: /'; fi
done
seed ts

echo "gate-ratchet.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
