#!/usr/bin/env bash
# scripts/gate-ratchet.test.sh — tests for the seeded scripts/gate-ratchet.sh in scratch git repos.
# Usage: bash scripts/gate-ratchet.test.sh
# Standard under test: a change may not weaken a gate. Each probe edits one value on a branch and expects a finding.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SEED="$REPO_ROOT/skills/scaffold/shared/template/scripts"
SEEDT="$REPO_ROOT/skills/scaffold/shared/template"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "gate-ratchet.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/gate-ratchet-test.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null

# mk: a repo on branch main holding one value of each kind the ratchet reads, then a branch "feat".
mk() {
  local w="$T/$1"
  mkdir -p "$w/scripts" "$w/.claude"
  git init -q -b main "$w"
  cp "$SEED/gate-ratchet.sh" "$SEED/lib.sh" "$w/scripts/"
  printf 'export default { test: { coverage: { thresholds: { lines: 80, branches: 80 } } } }\n' > "$w/vitest.config.ts"
  printf '[tool.coverage.run]\nbranch = true\n[tool.coverage.report]\nfail_under = 80\n[tool.ruff.lint]\nselect = [\n  "E",\n  "F",\n  "C90",\n]\n[tool.ruff.lint.mccabe]\nmax-complexity = 10\n[tool.vulture]\nmin_confidence = 80\n' > "$w/pyproject.toml"
  printf '{ "compilerOptions": { "strict": true } }\n' > "$w/tsconfig.json"
  printf '{ "typeCheckingMode": "strict" }\n' > "$w/pyrightconfig.json"
  printf 'min_tests 10\n' > "$w/test-count.txt"
  printf 'max_gzip_kb 200\n' > "$w/.claude/bundle-budget.txt"
  # shellcheck disable=SC2016
  printf 'MAX=${CHANGE_SIZE_MAX_LINES:-800}\n' > "$w/scripts/check-change-size.sh"
  printf 'export default [{ rules: { semi: "error" } }]\n' > "$w/eslint.config.mjs"
  printf '{}\n' > "$w/knip.json"
  printf '{\n  "threshold": 3,\n  "minLines": 10,\n  "minTokens": 100\n}\n' > "$w/.jscpd.json"
  printf 'lint\tbash scripts/check-lint.sh\ntypes\tbash scripts/check-types.sh\n' > "$w/.claude/gates.txt"
  printf '#!/usr/bin/env bash\ntrue\n' > "$w/scripts/check-lint.sh"
  printf '#!/usr/bin/env bash\ntrue\n' > "$w/scripts/check-types.sh"
  printf '#!/usr/bin/env bash\nbash scripts/other-gate.sh\n' > "$w/lefthook.yml"
  printf '#!/usr/bin/env bash\ntrue\n' > "$w/scripts/other-gate.sh"
  git -C "$w" add -A && git -C "$w" commit -q -m base
  git -C "$w" checkout -q -b feat
}
# edit <repo> <cmd...>: commit one change on the branch
edit() { local w=$1; shift; (cd "$w" && "$@" && git add -A && git commit -q -m feat); }
run() { OUT=$(cd "$1" && bash scripts/gate-ratchet.sh "${2:-main}" 2>&1); EC=$?; }
# probe <name> <expected exit> <expected text> <cmd...>
probe() {
  local name=$1 ec=$2 want=$3; shift 3
  mk "$name"
  [ "$#" -eq 0 ] || edit "$T/$name" "$@"
  run "$T/$name"
  check "$ec" "$EC" "$name: exit code ($OUT)"
  [ -z "$want" ] || check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$want")" "$name: output names '$want' ($OUT)"
}

probe untouched 0 "ok, no gate is weaker"
probe unrelated_edit 0 "ok, no gate is weaker" bash -c 'echo x > notes.txt'
probe stricter 0 "ok, no gate is weaker" bash -c 'sed -i.b "s/lines: 80/lines: 90/" vitest.config.ts; rm -f vitest.config.ts.b'

# (a) gate rows and gate scripts
probe row_removed 1 "gate row removed: types" bash -c 'sed -i.b "/^types/d" .claude/gates.txt; rm -f .claude/gates.txt.b'
probe gates_deleted 1 "the gate list is gone" git rm -q .claude/gates.txt
probe script_deleted 1 "gate script named in .claude/gates.txt is deleted" git rm -q scripts/check-lint.sh

# (b) thresholds: floors may not fall, limits may not rise
probe vitest_floor 1 "coverage floor lowered from 80 to 50" bash -c 'sed -i.b "s/lines: 80/lines: 50/" vitest.config.ts; rm -f vitest.config.ts.b'
probe fail_under 1 "coverage fail_under lowered from 80 to 70" bash -c 'sed -i.b "s/fail_under = 80/fail_under = 70/" pyproject.toml; rm -f pyproject.toml.b'
probe branch_floor 1 "coverage branch floor lowered from 80 to 50" bash -c 'sed -i.b "s/branches: 80/branches: 50/" vitest.config.ts; rm -f vitest.config.ts.b'
probe branch_floor_removed 1 "coverage branch floor was 80 at the merge base and cannot be read now" bash -c 'sed -i.b "s/, branches: 80//" vitest.config.ts; rm -f vitest.config.ts.b'
probe branch_floor_raised 0 "ok, no gate is weaker" bash -c 'sed -i.b "s/branches: 80/branches: 90/" vitest.config.ts; rm -f vitest.config.ts.b'
probe branch_off 1 "branch coverage (branch = true) is turned off or removed" bash -c 'sed -i.b "s/branch = true/branch = false/" pyproject.toml; rm -f pyproject.toml.b'
probe branch_removed 1 "branch coverage (branch = true) is turned off or removed" bash -c 'sed -i.b "/^branch = true/d" pyproject.toml; rm -f pyproject.toml.b'
probe base_value 1 "put each named setting back to its merge-base value" bash -c 'sed -i.b "s/lines: 80/lines: 50/" vitest.config.ts; rm -f vitest.config.ts.b'
probe complexity 1 "ruff max-complexity raised from 10 to 20" bash -c 'sed -i.b "s/max-complexity = 10/max-complexity = 20/" pyproject.toml; rm -f pyproject.toml.b'
probe test_count 1 "test-count minimum lowered from 10 to 1" bash -c 'echo "min_tests 1" > test-count.txt'
probe bundle 1 "bundle budget raised from 200 to 900" bash -c 'echo "max_gzip_kb 900" > .claude/bundle-budget.txt'

# (b) jscpd minimum clone size: raising minTokens or minLines hides duplication. An absent key means the jscpd default (minTokens 50, minLines 5); a key that is present but not a plain integer fails closed.
probe jscpd_control 0 "ok, no gate is weaker"
probe jscpd_threshold_same 0 "ok, no gate is weaker" bash -c 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": 100/" .jscpd.json; rm -f .jscpd.json.b; echo x > n.txt'
probe jscpd_tokens_raised 1 "WEAKENED .jscpd.json: duplication minTokens raised from 100 to 150" bash -c 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": 150/" .jscpd.json; rm -f .jscpd.json.b'
probe jscpd_tokens_lowered 0 "ok, no gate is weaker" bash -c 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": 80/" .jscpd.json; rm -f .jscpd.json.b'
probe jscpd_lines_raised 1 "WEAKENED .jscpd.json: duplication minLines raised from 10 to 20" bash -c 'sed -i.b "s/\"minLines\": 10/\"minLines\": 20/" .jscpd.json; rm -f .jscpd.json.b'
probe jscpd_lines_same 0 "ok, no gate is weaker" bash -c 'sed -i.b "s/\"threshold\": 3/\"threshold\": 2/" .jscpd.json; rm -f .jscpd.json.b'
# probe_base <name> <ec> <text> <base cmd> <edit cmd>: like probe, but <base cmd> first changes the merge-base commit (a different starting value).
probe_base() {
  local name=$1 ec=$2 want=$3 setup=$4 chg=$5
  mk "$name"
  (cd "$T/$name" && git checkout -q main && bash -c "$setup" && git add -A && git commit -q --amend -m base && git checkout -q feat && git reset -q --hard main) || { check ok fail "$name: setup failed"; return; }
  edit "$T/$name" bash -c "$chg"
  run "$T/$name"
  check "$ec" "$EC" "$name: exit code ($OUT)"
  [ -z "$want" ] || check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$want")" "$name: output names '$want' ($OUT)"
}
probe_base jscpd_tokens_deleted_raised 1 "WEAKENED .jscpd.json: duplication minTokens raised from 20 to 50" "printf '{\n  \"minTokens\": 20\n}\n' > .jscpd.json" "printf '{\n  \"threshold\": 3\n}\n' > .jscpd.json"
probe_base jscpd_lines_deleted_raised 1 "WEAKENED .jscpd.json: duplication minLines raised from 2 to 5" "printf '{\n  \"minLines\": 2\n}\n' > .jscpd.json" "printf '{\n  \"threshold\": 3\n}\n' > .jscpd.json"
probe_base jscpd_default_added 1 "WEAKENED .jscpd.json: duplication minTokens raised from 50 to 150" "printf '{\n  \"threshold\": 3\n}\n' > .jscpd.json" "printf '{\n  \"threshold\": 3,\n  \"minTokens\": 150\n}\n' > .jscpd.json"
probe_base jscpd_default_added_ok 0 "ok, no gate is weaker" "printf '{\n  \"threshold\": 3\n}\n' > .jscpd.json" "printf '{\n  \"threshold\": 3,\n  \"minTokens\": 50,\n  \"minLines\": 5\n}\n' > .jscpd.json"
probe_base jscpd_one_line 1 "WEAKENED .jscpd.json: duplication minLines raised from 10 to 30" "printf '{\"threshold\":3,\"minLines\":10,\"minTokens\":100}\n' > .jscpd.json" "printf '{\"threshold\":3,\"minLines\":30,\"minTokens\":100}\n' > .jscpd.json"
probe_base jscpd_nested 1 "WEAKENED packages/api/.jscpd.json: duplication minLines raised from 10 to 40" "mkdir -p packages/api && cp .jscpd.json packages/api/.jscpd.json" "sed -i.b 's/\"minLines\": 10/\"minLines\": 40/' packages/api/.jscpd.json; rm -f packages/api/.jscpd.json.b"
probe jscpd_tokens_deleted_stricter 0 "ok, no gate is weaker" bash -c 'sed -i.b "/minTokens/d;s/\"minLines\": 10,/\"minLines\": 10/" .jscpd.json; rm -f .jscpd.json.b'
probe jscpd_tokens_text 1 "UNREADABLE .jscpd.json: duplication minTokens" bash -c 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": \"abc\"/" .jscpd.json; rm -f .jscpd.json.b'
probe jscpd_tokens_float 1 "UNREADABLE .jscpd.json: duplication minTokens" bash -c 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": 1e3/" .jscpd.json; rm -f .jscpd.json.b'
probe jscpd_tokens_quoted_int 1 "UNREADABLE .jscpd.json: duplication minTokens" bash -c 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": \"100\"/" .jscpd.json; rm -f .jscpd.json.b'

# The value read must be the value jscpd uses: a duplicate key, a nested key, an overflowing value and invalid JSON all fail closed (base is minTokens 100, minLines 10).
JU="UNREADABLE .jscpd.json: duplication"
probe jscpd_dup_same_line 1 "$JU minTokens" bash -c 'printf "{\"threshold\":3,\"minLines\":10,\"minTokens\":100,\"minTokens\":9000}\n" > .jscpd.json'
probe jscpd_dup_lines 1 "$JU minTokens" bash -c 'printf "{\n  \"minTokens\": 100,\n  \"minLines\": 10,\n  \"minTokens\": 9000\n}\n" > .jscpd.json'
probe jscpd_decoy_nested 1 "$JU minTokens" bash -c 'printf "{\n  \"x\": {\"minTokens\": 50},\n  \"minLines\": 10,\n  \"minTokens\": 9000\n}\n" > .jscpd.json'
probe jscpd_moved_nested 1 "$JU minTokens" bash -c 'printf "{\n  \"threshold\": 3,\n  \"minLines\": 10,\n  \"options\": {\"minTokens\": 100}\n}\n" > .jscpd.json'
probe jscpd_overflow 1 "$JU minTokens" bash -c 'printf "{\n  \"minLines\": 10,\n  \"minTokens\": 99999999999999999999999\n}\n" > .jscpd.json'
probe jscpd_truncated 1 "$JU minTokens" bash -c 'printf "{\n  \"threshold\": 3,\n  \"minLines\": 10,\n  \"minTokens\": 100,\n  \"ignore\": [\"a\"" > .jscpd.json'
probe jscpd_not_json 1 "$JU minLines" bash -c 'printf "threshold = 3\nminLines: 10\nminTokens: 100\n" > .jscpd.json'
probe jscpd_lowered_both_ok 0 "ok, no gate is weaker" bash -c 'printf "{\n  \"threshold\": 3,\n  \"minLines\": 5,\n  \"minTokens\": 60\n}\n" > .jscpd.json'
probe jscpd_reordered_ok 0 "ok, no gate is weaker" bash -c 'printf "{\"minTokens\":100,\"path\":[\"src\"],\"minLines\":10,\"threshold\":3}\n" > .jscpd.json'
# An unreadable merge-base copy fails closed (UNREADABLE BASE), never skipped: a raise could hide behind it. Base cases below; HEAD is valid JSON that raises minTokens to 9000 unless stated.
UB="UNREADABLE .jscpd.json: UNREADABLE BASE: duplication minTokens"
RAISED="printf '{\"threshold\":3,\"minLines\":10,\"minTokens\":9000}\n' > .jscpd.json"
probe_base jscpd_base_bom 1 "$UB" "printf '\357\273\277{\"threshold\":3,\"minLines\":10,\"minTokens\":100}\n' > .jscpd.json" "$RAISED"
probe_base jscpd_base_dup 1 "$UB" "printf '{\"minTokens\":100,\"minTokens\":200}\n' > .jscpd.json" "$RAISED"
probe_base jscpd_base_dup_unchanged 1 "$UB" "printf '{\"minTokens\":100,\"minTokens\":200}\n' > .jscpd.json" "echo x > n.txt"
probe_base jscpd_base_truncated 1 "$UB" "printf '{\"threshold\":3,\"minLines\":10,\"minTokens\":100,\"ignore\":[\"a\"' > .jscpd.json" "$RAISED"
probe_base jscpd_base_string 1 "$UB" "printf '{\"minLines\":10,\"minTokens\":\"100\"}\n' > .jscpd.json" "$RAISED"
probe_base jscpd_base_float 1 "$UB" "printf '{\"minLines\":10,\"minTokens\":100.5}\n' > .jscpd.json" "$RAISED"
probe_base jscpd_base_null 1 "$UB" "printf '{\"minLines\":10,\"minTokens\":null}\n' > .jscpd.json" "$RAISED"
probe_base jscpd_base_empty 1 "$UB" ": > .jscpd.json" "$RAISED"
probe_base jscpd_base_lines_bad 1 "UNREADABLE .jscpd.json: UNREADABLE BASE: duplication minLines" "printf '{\"minLines\":\"10\",\"minTokens\":100}\n' > .jscpd.json" "printf '{\"minLines\":90,\"minTokens\":100}\n' > .jscpd.json"
# Legit controls (all pass): no base file, key absent at the base, valid base lowered or equal, CRLF base.
probe_base jscpd_base_file_absent_ok 0 "ok, no gate is weaker" "git rm -q .jscpd.json" "printf '{\"minTokens\":9000}\n' > .jscpd.json"
probe_base jscpd_base_key_absent_default_ok 0 "ok, no gate is weaker" "printf '{\"threshold\":3}\n' > .jscpd.json" "printf '{\"threshold\":3,\"minTokens\":50,\"minLines\":5}\n' > .jscpd.json"
probe_base jscpd_base_key_absent_lower_ok 0 "ok, no gate is weaker" "printf '{\"threshold\":3}\n' > .jscpd.json" "printf '{\"threshold\":3,\"minTokens\":30}\n' > .jscpd.json"
probe_base jscpd_base_valid_lowered_ok 0 "ok, no gate is weaker" "printf '{\"minLines\":10,\"minTokens\":100}\n' > .jscpd.json" "printf '{\"minLines\":8,\"minTokens\":60}\n' > .jscpd.json"
probe_base jscpd_base_valid_equal_ok 0 "ok, no gate is weaker" "printf '{\"minLines\":10,\"minTokens\":100}\n' > .jscpd.json" "printf '{\"minLines\":10,\"minTokens\":100}\n{\n' | sed '\$d' > .jscpd.json; echo x > n.txt"
probe_base jscpd_base_crlf_equal_ok 0 "ok, no gate is weaker" "printf '{\r\n  \"minLines\": 10,\r\n  \"minTokens\": 100\r\n}\r\n' > .jscpd.json" "echo x > n.txt"

# The allow-gate-change label waives the raised value (a WEAKENED finding) through ci-gates.sh and never waives an unreadable one.
waive() {
  local name=$1 chg=$2 labels=$3
  mk "$name"
  cp "$SEED/../.claude/ci-gates.sh" "$T/$name/.claude/"
  printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' >> "$T/$name/.claude/gates.txt"
  (cd "$T/$name" && git add -A && git commit -q -m gates && git branch -f main HEAD && git update-ref refs/remotes/origin/main HEAD) || { check ok fail "$name: setup failed"; return; }
  edit "$T/$name" bash -c "$chg"
  OUT=$(cd "$T/$name" && env -u CI -u GITHUB_ACTIONS LABELS="$labels" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
}
RAISE='sed -i.b "s/\"minTokens\": 100/\"minTokens\": 150/" .jscpd.json; rm -f .jscpd.json.b'
waive jscpd_waived "$RAISE" "allow-gate-change"
check 0 "$EC" "jscpd_waived: the label waives a raised minTokens ($OUT)"
waive jscpd_unwaived "$RAISE" ""
check 1 "$EC" "jscpd_unwaived: without the label a raised minTokens fails ($OUT)"
waive jscpd_unreadable_unwaived 'sed -i.b "s/\"minTokens\": 100/\"minTokens\": \"abc\"/" .jscpd.json; rm -f .jscpd.json.b' "allow-gate-change"
check 1 "$EC" "jscpd_unreadable_unwaived: the label does not waive an unreadable minTokens ($OUT)"
probe change_size 1 "change-size line budget raised from 800 to 9000" bash -c 'sed -i.b "s/:-800/:-9000/" scripts/check-change-size.sh; rm -f scripts/check-change-size.sh.b'
probe floor_unreadable 1 "UNREADABLE vitest.config.ts: coverage floor was" bash -c 'echo "export default {}" > vitest.config.ts'
probe config_deleted 1 "the config the gates read is deleted" git rm -q test-count.txt

# (c) tools switched off
probe strict_off 1 "strict is turned off" bash -c 'echo "{ \"compilerOptions\": { \"strict\": false } }" > tsconfig.json'
probe strict_gone 1 "UNREADABLE tsconfig.json" bash -c 'echo "{ \"compilerOptions\": {} }" > tsconfig.json'
probe pyright_lowered 1 "typeCheckingMode lowered from strict to basic" bash -c 'echo "{ \"typeCheckingMode\": \"basic\" }" > pyrightconfig.json'
probe ruff_select 1 "ruff select entry dropped: \"C90\"" bash -c 'sed -i.b "/\"C90\"/d" pyproject.toml; rm -f pyproject.toml.b'
probe ruff_ignore_guarded 1 "ruff ignore added for a guarded rule" bash -c 'printf "[tool.ruff.lint.per-file-ignores]\n\"src/**\" = [\"BLE001\"]\n" >> pyproject.toml'
probe ruff_ignore_single 1 "ruff ignore added for a guarded rule" bash -c 'printf "[tool.ruff.lint.per-file-ignores]\n\"src/**\" = [\x27BLE001\x27]\n" >> pyproject.toml'
probe ruff_ignore_all 1 "ruff ignore added for a guarded rule" bash -c 'printf "[tool.ruff.lint]\nignore = [\"ALL\"]\n" >> pyproject.toml'
probe ruff_ignore_other 0 "ok, no gate is weaker" bash -c 'printf "[tool.ruff.lint.per-file-ignores]\n\"test/**\" = [\"S101\"]\n" >> pyproject.toml'
probe vulture_removed 1 "the [tool.vulture] section is removed" bash -c 'sed -i.b "/tool.vulture/d" pyproject.toml; rm -f pyproject.toml.b'
probe eslint_off 1 "eslint rules set to off grew" bash -c 'echo "export default [{ rules: { semi: \"off\" } }]" > eslint.config.mjs'
probe knip_deleted 1 "the config the gates read is deleted" git rm -q knip.json

# several findings in one change are all reported
mk multi
edit "$T/multi" bash -c 'echo "min_tests 1" > test-count.txt; sed -i.b "/^types/d" .claude/gates.txt; rm -f .claude/gates.txt.b'
run "$T/multi"
check 1 "$EC" "multi: exit code"
check 2 "$(printf '%s\n' "$OUT" | grep -c '^WEAKENED')" "multi: both findings listed ($OUT)"

# no base: a genuine first push passes, CI or a named missing base fails closed
mk first
OUT=$(cd "$T/first" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD bash scripts/gate-ratchet.sh auto 2>&1); EC=$?
check 0 "$EC" "first push: exit code"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'first push')" "first push: says so"
# CI path: the pipelines pass a named, fetched base, so a CI run with every CI variable set still judges against it; with no base in CI, auto fails closed.
mk ci
OUT=$(cd "$T/ci" && CI=true GITHUB_ACTIONS=true TF_BUILD=True bash scripts/gate-ratchet.sh main 2>&1); EC=$?
check 0 "$EC" "CI env with a named base: exit code ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'no gate is weaker')" "CI env with a named base: judged"
OUT=$(cd "$T/first" && CI=true GITHUB_ACTIONS=true TF_BUILD=True bash scripts/gate-ratchet.sh auto 2>&1); EC=$?
check 2 "$EC" "CI env with no base: auto fails closed ($OUT)"
run "$T/first" no-such-branch
check 2 "$EC" "missing base ref: fails closed ($OUT)"
(cd "$T/first" && CI=true bash scripts/gate-ratchet.sh > /dev/null 2>&1; echo "$?" > "$T/usage.res")
check 2 "$(cat "$T/usage.res")" "no argument: usage error"

# --list-guarded: hooks, hook wiring, gate list and every script they name, all enforced
mk guard
mkdir -p "$T/guard/.claude/hooks"
printf '#!/usr/bin/env bash\ntrue\n' > "$T/guard/.claude/hooks/pre.sh"
(cd "$T/guard" && git add -A && git commit -q -m hook)
LIST=$(cd "$T/guard" && bash scripts/gate-ratchet.sh --list-guarded HEAD)
for f in .claude/hooks/pre.sh .claude/gates.txt lefthook.yml scripts/check-lint.sh scripts/check-types.sh scripts/other-gate.sh; do
  check 1 "$(printf '%s\n' "$LIST" | grep -c -F "guard	$f	1")" "list-guarded: $f is enforced"
done
check 0 "$(printf '%s\n' "$LIST" | grep -c 'notes\|vitest.config')" "list-guarded: an ordinary file is not listed"

# (d) gate baseline: growth is judged by the merge-base copy of gate-baseline.sh; shrinking passes; anything unreadable fails closed.
TAB=$(printf '\t')
mkb() {
  mk "$1"
  local w="$T/$1"
  cp "$SEED/gate-baseline.sh" "$w/scripts/"
  git -C "$w" checkout -q main
  printf '# templatecentral gate baseline v3\nlint\tsrc/a.ts\t1\nlint\tsrc/b.ts\t2\ntypes\tsrc/t.ts\t1\n' > "$w/.claude/gate-baseline.txt"
  git -C "$w" add -A && git -C "$w" commit -q -m baseline
  git -C "$w" checkout -q feat && git -C "$w" merge -q --ff-only main
}
bprobe() {
  local name=$1 ec=$2 want=$3; shift 3
  mkb "$name"
  edit "$T/$name" "$@"
  run "$T/$name"
  check "$ec" "$EC" "baseline $name: exit code ($OUT)"
  [ -z "$want" ] || check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$want")" "baseline $name: output names '$want' ($OUT)"
}
mkb bl_control; edit "$T/bl_control" bash -c 'echo x > notes.txt'; run "$T/bl_control"
check 0 "$EC" "baseline control: no baseline change passes ($OUT)"
bprobe bl_raised 1 "the baseline grew" sed -i.b "s/^lint${TAB}src\/a.ts${TAB}1/lint${TAB}src\/a.ts${TAB}2/" .claude/gate-baseline.txt
bprobe bl_new_entry 1 "the baseline grew" bash -c "printf 'types${TAB}src/u.ts${TAB}1\n' >> .claude/gate-baseline.txt"
bprobe bl_lowered 0 "ok, no gate is weaker" sed -i.b "s/^lint${TAB}src\/b.ts${TAB}2/lint${TAB}src\/b.ts${TAB}1/" .claude/gate-baseline.txt
bprobe bl_removed 0 "ok, no gate is weaker" sed -i.b "/^types/d" .claude/gate-baseline.txt
bprobe bl_malformed 1 "UNREADABLE .claude/gate-baseline.txt" bash -c "printf 'lint${TAB}src/z.ts\n' >> .claude/gate-baseline.txt"
bprobe bl_helper_deleted 1 "the baseline grew" bash -c "git rm -q scripts/gate-baseline.sh 2>/dev/null; rm -f scripts/gate-baseline.sh; sed -i.b 's/^lint${TAB}src\/a.ts${TAB}1/lint${TAB}src\/a.ts${TAB}9/' .claude/gate-baseline.txt"
mk bl_nohelper_base; (cd "$T/bl_nohelper_base" && git checkout -q main && printf '# templatecentral gate baseline v3\nlint\tsrc/a.ts\t1\n' > .claude/gate-baseline.txt && git add -A && git commit -q -m b && git checkout -q feat && git merge -q --ff-only main)
edit "$T/bl_nohelper_base" sed -i.b "s/^lint${TAB}src\/a.ts${TAB}1/lint${TAB}src\/a.ts${TAB}2/" .claude/gate-baseline.txt; run "$T/bl_nohelper_base"
check 1 "$EC" "baseline: no helper at the merge base fails closed ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'fail closed')" "baseline: says fail closed"
mk bl_new; edit "$T/bl_new" bash -c "printf '# templatecentral gate baseline v3\nlint\tsrc/a.ts\t1\n' > .claude/gate-baseline.txt"; run "$T/bl_new"
check 1 "$EC" "baseline: a new file is WEAKENED ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'new baseline file')" "baseline: names the new file"
mkb bl_rebase
edit "$T/bl_rebase" bash -c "printf 'src/a.ts:1:1: m\nsrc/a.ts:2:1: m\nsrc/a.ts:3:1: m\n' | bash scripts/gate-baseline.sh rebaseline lint colon > /dev/null"
run "$T/bl_rebase"
check 1 "$EC" "baseline: the rebaseline output is still flagged ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'the baseline grew')" "baseline: rebaseline names the growth"

# The first line is compared byte for byte, as gate-baseline.sh validate compares it: a carriage return after either header is refused, an LF line passes.
for name in protostar templatecentral; do
  h="# $name gate baseline v3"
  mkb "bl_eol_$name"; git -C "$T/bl_eol_$name" checkout -q main
  sed -i.b "1s/.*/$h/" "$T/bl_eol_$name/.claude/gate-baseline.txt"; rm "$T/bl_eol_$name/.claude/gate-baseline.txt.b"
  git -C "$T/bl_eol_$name" commit -q --allow-empty -am hdr; git -C "$T/bl_eol_$name" checkout -q feat; git -C "$T/bl_eol_$name" merge -q --ff-only main
  run "$T/bl_eol_$name"
  check 0 "$EC" "baseline $name header with LF passes ($OUT)"
  (cd "$T/bl_eol_$name" && bash "$SEED/gate-baseline.sh" -C . validate > /dev/null 2>&1)
  check 0 "$?" "baseline $name header with LF validates"
  edit "$T/bl_eol_$name" sed -i.b "1s/\$/$(printf '\r')/" .claude/gate-baseline.txt
  run "$T/bl_eol_$name"
  check 1 "$EC" "baseline $name header followed by CR is refused by the ratchet ($OUT)"
  (cd "$T/bl_eol_$name" && bash "$SEED/gate-baseline.sh" -C . validate > /dev/null 2>&1)
  check 1 "$?" "baseline $name header followed by CR is refused by validate"
done

# A baseline committed with carriage returns may be repaired to the same rows with LF line ends, and nothing else.
# crlf <all|header|rows>: rewrites the baseline with a carriage return on those lines.
crlf() { awk -v w="$1" '{ if (w == "all" || (w == "header" && NR == 1) || (w == "rows" && NR > 1)) printf "%s\r\n", $0; else print }' .claude/gate-baseline.txt > bl.tmp && mv bl.tmp .claude/gate-baseline.txt; }
# mkcr <name> <all|header|rows|none>: mkb, with the base baseline rewritten that way on main and on feat.
mkcr() {
  mkb "$1"
  [ "$2" != none ] || return 0
  git -C "$T/$1" checkout -q main
  (cd "$T/$1" && crlf "$2" && git commit -q -am crlf)
  git -C "$T/$1" checkout -q feat && git -C "$T/$1" merge -q --ff-only main
}
# crprobe <name> <base> <exit> <command...>: the command edits the baseline on feat.
crprobe() {
  local name=$1 base=$2 want=$3; shift 3
  mkcr "$name" "$base"
  edit "$T/$name" "$@"
  run "$T/$name"
  check "$want" "$EC" "baseline $name: exit code ($OUT)"
}
lf() { tr -d '\r' < .claude/gate-baseline.txt > bl.tmp && mv bl.tmp .claude/gate-baseline.txt; }
lf_raised() { lf && sed -i.b "s/^lint${TAB}src\/a.ts${TAB}1/lint${TAB}src\/a.ts${TAB}2/" .claude/gate-baseline.txt && rm .claude/gate-baseline.txt.b; }
lf_added() { lf && printf 'types\tsrc/u.ts\t1\n' >> .claude/gate-baseline.txt; }
for base in all header rows; do
  crprobe "cr_${base}_repair" "$base" 0 lf
  crprobe "cr_${base}_raised" "$base" 1 lf_raised
  crprobe "cr_${base}_added" "$base" 1 lf_added
done
keep_cr() { lf && crlf rows; }
keep_cr_raised() { lf_raised && crlf header; }
crprobe cr_partial_repair all 1 keep_cr
crprobe cr_partial_raised all 1 keep_cr_raised
crprobe cr_added_to_lf none 1 crlf all
crprobe cr_unrelated all 0 bash -c 'echo x > notes.txt'

# Case-variant names: every path compare is case-insensitive. The variants are added through git plumbing, so a case-insensitive checkout cannot fold them into the exact name.
addpath() { local w=$1 path=$2 content=$3 h; h=$(printf '%s' "$content" | git -C "$w" hash-object -w --stdin) && git -C "$w" update-index --add --cacheinfo "100644,$h,$path"; }
# plumb <repo> <path> <content>: commit one path through the index, then sync the work tree to the commit.
plumb() { addpath "$1" "$2" "$3" && git -C "$1" commit -q -m plumb && git -C "$1" reset -q --hard; }
BLH=$(printf '# templatecentral gate baseline v3\nlint\tsrc/a.ts\t1\nlint\tsrc/b.ts\t2\ntypes\tsrc/t.ts\t1\n')
BLG=$(printf '# templatecentral gate baseline v3\nlint\tsrc/a.ts\t9\nlint\tsrc/b.ts\t2\ntypes\tsrc/t.ts\t1\n')
mkb bl_case_grow; plumb "$T/bl_case_grow" ".Claude/Gate-Baseline.txt" "$BLG"; run "$T/bl_case_grow"
check 1 "$EC" "baseline case: a case-variant baseline file with growth fails ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'WEAKENED .Claude/Gate-Baseline.txt')" "baseline case: names the variant file ($OUT)"
mkb bl_case_same; plumb "$T/bl_case_same" ".Claude/Gate-Baseline.txt" "$BLH"; run "$T/bl_case_same"
check 1 "$EC" "baseline case: even an equal case-variant baseline is a new baseline file ($OUT)"
# base holds a mixed-case baseline and the branch grows it: judged, not skipped
mkb bl_case_base; git -C "$T/bl_case_base" checkout -q main
git -C "$T/bl_case_base" rm -q .claude/gate-baseline.txt; plumb "$T/bl_case_base" ".Claude/Gate-Baseline.txt" "$BLH"
git -C "$T/bl_case_base" checkout -q feat; git -C "$T/bl_case_base" merge -q --ff-only main
plumb "$T/bl_case_base" ".Claude/Gate-Baseline.txt" "$BLG"; run "$T/bl_case_base"
check 1 "$EC" "baseline case: a mixed-case baseline file that changes is refused ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'UNREADABLE .Claude/Gate-Baseline.txt')" "baseline case: a changed case-variant baseline is UNREADABLE, fail closed ($OUT)"
mkb bl_case_unrelated; plumb "$T/bl_case_unrelated" "Notes/Gate-Baseline.md" "x"; run "$T/bl_case_unrelated"
check 0 "$EC" "baseline case: an unrelated file passes ($OUT)"
# a config the base holds under a mixed-case name keeps its floor
mk cfg_case; git -C "$T/cfg_case" checkout -q main
plumb "$T/cfg_case" "Vitest.Config.ts" 'export default { test: { coverage: { thresholds: { lines: 80 } } } }'
git -C "$T/cfg_case" checkout -q feat; git -C "$T/cfg_case" merge -q --ff-only main
plumb "$T/cfg_case" "Vitest.Config.ts" 'export default { test: { coverage: { thresholds: { lines: 10 } } } }'; run "$T/cfg_case"
check 1 "$EC" "config case: a lowered floor in a mixed-case config name fails ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'coverage floor lowered')" "config case: names the floor ($OUT)"
# the config prefilter reads the base name, so a config in a nested folder under a mixed-case name keeps its floor, and a file whose name only contains a config name does not
mk cfg_nested; git -C "$T/cfg_nested" checkout -q main
plumb "$T/cfg_nested" "packages/Web/Vitest.Config.ts" 'export default { test: { coverage: { thresholds: { lines: 80 } } } }'
git -C "$T/cfg_nested" checkout -q feat; git -C "$T/cfg_nested" merge -q --ff-only main
plumb "$T/cfg_nested" "packages/Web/Vitest.Config.ts" 'export default { test: { coverage: { thresholds: { lines: 10 } } } }'; run "$T/cfg_nested"
check 1 "$EC" "config nested: a lowered floor in a nested mixed-case config fails ($OUT)"
mk cfg_nested_ok; git -C "$T/cfg_nested_ok" checkout -q main
plumb "$T/cfg_nested_ok" "packages/Web/Vitest.Config.ts" 'export default { test: { coverage: { thresholds: { lines: 80 } } } }'
git -C "$T/cfg_nested_ok" checkout -q feat; git -C "$T/cfg_nested_ok" merge -q --ff-only main
plumb "$T/cfg_nested_ok" "packages/Web/Vitest.Config.ts" 'export default { test: { coverage: { thresholds: { lines: 95 } } } }'; run "$T/cfg_nested_ok"
check 0 "$EC" "config nested: a raised floor in the same nested config passes ($OUT)"
# guarded set: a case-variant gate file is guarded
mk guard_case; addpath "$T/guard_case" "Scripts/Check-Extra.sh" 'x'; git -C "$T/guard_case" commit -q -m g
check 1 "$(cd "$T/guard_case" && bash scripts/gate-ratchet.sh --list-guarded HEAD | grep -c -i 'check-extra')" "guarded set: a case-variant check script is guarded"

# (e) complexity allow-list: an entry added after the merge base is a weakening; an entry already in the base is not
mk al_add; plumb "$T/al_add" ".claude/complexity-ignore-allow.txt" 'vendor'
git -C "$T/al_add" checkout -q main; git -C "$T/al_add" merge -q --ff-only feat; git -C "$T/al_add" checkout -q feat
plumb "$T/al_add" ".claude/complexity-ignore-allow.txt" 'vendor
src'; run "$T/al_add"
check 1 "$EC" "allow-list: an added entry fails ($OUT)"; check 1 "$(printf '%s\n' "$OUT" | grep -c -F 'complexity allow-list entry added: src')" "allow-list: output names the added entry ($OUT)"
check 0 "$(printf '%s\n' "$OUT" | grep -c -F 'entry added: vendor')" "allow-list: the entry already in the base is not named ($OUT)"
mk al_same; plumb "$T/al_same" ".claude/complexity-ignore-allow.txt" '# assets
vendor/
'; git -C "$T/al_same" checkout -q main; git -C "$T/al_same" merge -q --ff-only feat; git -C "$T/al_same" checkout -q feat
plumb "$T/al_same" ".claude/complexity-ignore-allow.txt" 'vendor/**
# a new comment
'; run "$T/al_same"
check 0 "$EC" "allow-list: the same entry spelled another way, plus a comment, passes ($OUT)"
mk al_new; plumb "$T/al_new" ".claude/complexity-ignore-allow.txt" 'public'; run "$T/al_new"
check 1 "$EC" "allow-list: a new allow-list file counts every entry ($OUT)"
mk al_rm; plumb "$T/al_rm" ".claude/complexity-ignore-allow.txt" 'public'; git -C "$T/al_rm" checkout -q main; git -C "$T/al_rm" merge -q --ff-only feat; git -C "$T/al_rm" checkout -q feat
plumb "$T/al_rm" ".claude/complexity-ignore-allow.txt" ''; run "$T/al_rm"
check 0 "$EC" "allow-list: removing an entry passes ($OUT)"

# (f) gate wrapper: any change to scripts/gate-baselined.sh (the wrapper that forgives recorded findings) is a weakening unless the harness bootstrap grants it.
mkw() { mk "$1"; local w="$T/$1"; git -C "$w" checkout -q main; cp "$SEED/gate-baselined.sh" "$w/scripts/"; git -C "$w" add -A; git -C "$w" commit -q -m wrapper; git -C "$w" checkout -q feat; git -C "$w" merge -q --ff-only main; }
wprobe() { local name=$1 ec=$2 want=$3; shift 3; mkw "$name"; edit "$T/$name" "$@"; run "$T/$name"; check "$ec" "$EC" "wrapper $name: exit code ($OUT)"; [ -z "$want" ] || check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$want")" "wrapper $name: output names '$want' ($OUT)"; }
wprobe wrap_untouched 0 "ok, no gate is weaker" bash -c 'echo x > notes.txt'
wprobe wrap_edit_line 1 "WEAKENED scripts/gate-baselined.sh: the gate wrapper is changed" bash -c 'echo "# harmless-looking line" >> scripts/gate-baselined.sh'
# The wrapper enforces the gates, so ci-gates.sh refuses the label for it: the message names the owner review and does not offer the label.
OR='needs the owner review that branch protection requires'
mkw wrap_route; edit "$T/wrap_route" bash -c 'echo x >> scripts/gate-baselined.sh'; run "$T/wrap_route"
L=$(printf '%s\n' "$OUT" | grep -F 'the gate wrapper is changed')
check 1 "$(printf '%s\n' "$L" | grep -c -F -- "$OR")" "wrapper route: the finding names the owner review ($OUT)"
check 1 "$(printf '%s\n' "$L" | grep -c -F -- 'allow-gate-change label cannot waive it')" "wrapper route: the finding says the label cannot waive it ($OUT)"
check 0 "$(printf '%s\n' "$L" | grep -c -F -- 'label waives')" "wrapper route: the finding does not offer the label ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -F 'Where the merge base has no value' | grep -c -F -- "$OR")" "wrapper route: the closing advice excepts the files that enforce the gates ($OUT)"
wprobe wrap_exit_zero 1 "the gate wrapper is changed" bash -c 'sed -i.b "s/^set -u/set -u; exit 0/" scripts/gate-baselined.sh; rm -f scripts/gate-baselined.sh.b'
wprobe wrap_deleted 1 "the config the gates read is deleted" git rm -q scripts/gate-baselined.sh
mkw wrap_nested; git -C "$T/wrap_nested" checkout -q main; mkdir -p "$T/wrap_nested/app/scripts"; cp "$SEED/gate-baselined.sh" "$T/wrap_nested/app/scripts/"; git -C "$T/wrap_nested" add -A; git -C "$T/wrap_nested" commit -q -m n; git -C "$T/wrap_nested" checkout -q feat; git -C "$T/wrap_nested" merge -q --ff-only main
edit "$T/wrap_nested" bash -c 'echo x >> app/scripts/gate-baselined.sh'; run "$T/wrap_nested"
check 1 "$EC" "wrapper: a nested project wrapper change is flagged ($OUT)"
mkw wrap_case; git -C "$T/wrap_case" checkout -q main; plumb "$T/wrap_case" "Scripts/Gate-Baselined.sh" "x"; git -C "$T/wrap_case" checkout -q feat; git -C "$T/wrap_case" merge -q --ff-only main
plumb "$T/wrap_case" "Scripts/Gate-Baselined.sh" "y"; run "$T/wrap_case"
check 1 "$EC" "wrapper: a case-variant wrapper change is flagged ($OUT)"

# wrapper refresh: a harness refresh (older harness, newer version, same route) that edits the wrapper passes only when the manifest hash of the edited wrapper matches; a forged edit without it still flags.
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }
# put_manifest <repo> <version>: the harness manifest and path list for the wrapper, hashed from the work tree.
put_manifest() {
  local w=$1 v=$2 rows=${3:-wrapper}
  mkdir -p "$w/.claude"
  printf 'scripts/gate-baselined.sh\nscripts/other.sh\n' > "$w/.claude/seeded-paths.txt"
  local wh oh
  wh=$(sha "$w/scripts/gate-baselined.sh"); oh=$(sha "$w/scripts/other-gate.sh")
  [ "$rows" != stale ] || wh=$(printf '%064d' 0)
  printf '{\n  "templatecentral_version": "%s",\n  "stack": "nextjs",\n  "route": "scaffold",\n  "seeded_files": {\n' "$v" > "$w/.claude/harness.json"
  case "$rows" in
    wrapper | stale) printf '    "scripts/gate-baselined.sh": { "origin_hash": "%s", "path": "scripts/gate-baselined.sh" },\n' "$wh" >> "$w/.claude/harness.json" ;;
  esac
  printf '    "scripts/other.sh": { "origin_hash": "%s", "path": "scripts/other.sh" }\n  }\n}\n' "$oh" >> "$w/.claude/harness.json"
}
mkr() { # mkr <name> <honest|forged|samever|omitted|stale>
  local w="$T/$1"
  mk "$1"; git -C "$w" checkout -q main; cp "$SEED/gate-baselined.sh" "$w/scripts/"; cp "$w/scripts/other-gate.sh" "$w/scripts/other.sh"; put_manifest "$w" 8.0.0
  git -C "$w" add -A; git -C "$w" commit -q -m harness; git -C "$w" checkout -q feat; git -C "$w" merge -q --ff-only main
  echo '# refreshed' >> "$w/scripts/gate-baselined.sh"
  case "$2" in
    honest) put_manifest "$w" 8.1.0 ;;
    omitted) put_manifest "$w" 8.1.0 omitted ;;
    stale) put_manifest "$w" 8.1.0 stale ;;
    forged) put_manifest "$w" 8.1.0; printf '{\n  "templatecentral_version": "8.1.0",\n  "stack": "nextjs",\n  "route": "scaffold",\n  "seeded_files": {\n    "scripts/gate-baselined.sh": { "origin_hash": "%064d", "path": "scripts/gate-baselined.sh" }\n  }\n}\n' 0 > "$w/.claude/harness.json" ;;
    samever) put_manifest "$w" 8.0.0 ;;
    tabdup) put_manifest "$w" 8.1.0 omitted
      local tn; tn=$(printf 'scripts/gate-baselined.sh\tx')
      cp "$w/scripts/gate-baselined.sh" "$w/$tn"; printf '%s\n' "$tn" >> "$w/.claude/seeded-paths.txt"
      python3 - "$w/.claude/harness.json" "$tn" "$(sha "$w/$tn")" <<'PY'
import sys
p, tn, oh = sys.argv[1:4]
s = open(p).read()
i = s.index('"seeded_files": {\n') + len('"seeded_files": {\n')
open(p, 'w').write(s[:i] + '    "%s": { "origin_hash": "%s", "path": "%s" },\n' % (tn, oh, tn) + s[i:])
PY
      ;;
  esac
  git -C "$w" add -A; git -C "$w" commit -q -m refresh; run "$w"
}
mkr wrap_refresh_ok honest
check 0 "$EC" "wrapper refresh: a refresh with a matching manifest hash and a newer version passes ($OUT)"
mkr wrap_refresh_forged forged
check 1 "$EC" "wrapper refresh: a manifest hash that does not match still flags ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'the gate wrapper is changed')" "wrapper refresh: forged names the wrapper ($OUT)"
mkr wrap_refresh_omitted omitted
check 1 "$EC" "wrapper refresh: a manifest that omits the wrapper but lists another file with a correct hash still flags ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'the gate wrapper is changed')" "wrapper refresh: omitted names the wrapper ($OUT)"
mkr wrap_refresh_stale stale
check 1 "$EC" "wrapper refresh: a manifest row with a stale wrapper hash still flags ($OUT)"
mkr wrap_refresh_tabdup tabdup
check 1 "$EC" "wrapper refresh: a tab-named copy of the edited wrapper does not vouch for the edited wrapper ($OUT)"
mkr wrap_refresh_same samever
check 1 "$EC" "wrapper refresh: no newer version still flags ($OUT)"

# The .claude/.harness-base/ mirror holds the refresh's three-way merge copies: no gate reads a setting from it, so the ratchet does not judge it, and the harness-base step reports a hand edit. Every name the ratchet judges is put in the mirror here.
HB=.claude/.harness-base
# strong <dir> / weak <dir>: write under <dir> every judged name with a value, then a weaker value of it (or the file gone).
strong() {
  local d=$1
  mkdir -p "$d/scripts" "$d/.claude"
  cp "$SEED/gate-baselined.sh" "$d/scripts/"
  # shellcheck disable=SC2016
  printf 'MAX=${CHANGE_SIZE_MAX_LINES:-800}\n' > "$d/scripts/check-change-size.sh"
  # shellcheck disable=SC2016
  printf 'R=${TEST_BUDGET_MAX_RATIO-1}\n' > "$d/scripts/test-budget.sh"
  printf 'lint\tbash scripts/check-lint.sh\ntypes\tbash scripts/check-types.sh\n' > "$d/.claude/gates.txt"
  printf 'max_gzip_kb 200\n' > "$d/.claude/bundle-budget.txt"
  printf 'export default { test: { coverage: { thresholds: { lines: 80 } } } }\n' > "$d/vitest.config.ts"
  cp "$d/vitest.config.ts" "$d/vite.config.ts"
  cp "$d/vitest.config.ts" "$d/jest.config.js"
  printf 'export default [{ rules: { semi: "error" } }]\n' > "$d/eslint.config.mjs"
  printf '{ "compilerOptions": { "strict": true } }\n' > "$d/tsconfig.json"
  printf '{ "typeCheckingMode": "strict" }\n' > "$d/pyrightconfig.json"
  printf '{}\n' > "$d/knip.json"; printf '{}\n' > "$d/knip.jsonc"
  printf '[tool.coverage.report]\nfail_under = 80\n' > "$d/pyproject.toml"
  printf '[report]\nfail_under = 80\n' > "$d/.coveragerc"
  printf '{ "threshold": 3 }\n' > "$d/.jscpd.json"
  printf 'min_tests 10\n' > "$d/test-count.txt"
}
weak() {
  local d=$1
  echo '# refreshed' >> "$d/scripts/gate-baselined.sh"
  rm -f "$d/scripts/check-change-size.sh" "$d/.claude/bundle-budget.txt" "$d/knip.json" "$d/knip.jsonc"
  # shellcheck disable=SC2016
  printf 'R=${TEST_BUDGET_MAX_RATIO-9}\n' > "$d/scripts/test-budget.sh"
  printf 'lint\tbash scripts/check-lint.sh\n' > "$d/.claude/gates.txt"
  printf '# templatecentral gate baseline v3\n' > "$d/.claude/gate-baseline.txt"
  printf 'src\n' > "$d/.claude/complexity-ignore-allow.txt"
  printf 'export default { test: { coverage: { thresholds: { lines: 1 } } } }\n' > "$d/vitest.config.ts"
  cp "$d/vitest.config.ts" "$d/vite.config.ts"
  cp "$d/vitest.config.ts" "$d/jest.config.js"
  printf 'export default [{ rules: { semi: "off" } }]\n' > "$d/eslint.config.mjs"
  printf '{ "compilerOptions": { "strict": false } }\n' > "$d/tsconfig.json"
  printf '{ "typeCheckingMode": "off" }\n' > "$d/pyrightconfig.json"
  printf '[tool.coverage.report]\nfail_under = 1\n' > "$d/pyproject.toml"
  printf '[report]\nfail_under = 1\n' > "$d/.coveragerc"
  printf '{ "threshold": 30 }\n' > "$d/.jscpd.json"
  printf 'min_tests 1\n' > "$d/test-count.txt"
  printf 'smoke_skip=needs a database\n' > "$d/smoke.conf"
}
# mkm <name> [project prefix]: a harness at 8.0.0 with a full mirror, on main and on feat.
mkm() {
  local w="$T/$1" pr="$T/$1${2:+/$2}"
  mk "$1"; git -C "$w" checkout -q main
  mkdir -p "$pr/scripts" "$pr/.claude"
  cp "$SEED/gate-baselined.sh" "$pr/scripts/"; [ -z "${2:-}" ] || cp "$w/scripts/other-gate.sh" "$pr/scripts/"; cp "$w/scripts/other-gate.sh" "$pr/scripts/other.sh"
  put_manifest "$pr" 8.0.0
  strong "$pr/$HB"
  git -C "$w" add -A; git -C "$w" commit -q -m harness; git -C "$w" checkout -q feat; git -C "$w" merge -q --ff-only main
}
# refresh <name> [project prefix]: the wrapper and its mirror move to a newer version, and every other mirror file changes, appears or goes.
refresh() {
  local w="$T/$1" pr="$T/$1${2:+/$2}"
  echo '# refreshed' >> "$pr/scripts/gate-baselined.sh"
  put_manifest "$pr" 8.1.0
  weak "$pr/$HB"
  cp "$pr/scripts/gate-baselined.sh" "$pr/$HB/scripts/gate-baselined.sh"
  git -C "$w" add -A; git -C "$w" commit -q -m refresh; run "$w"
}
for pr in "" app; do
  n="mirror_refresh${pr:+_nested}"
  mkm "$n" "$pr"; refresh "$n" "$pr"
  check 0 "$EC" "$n: a granted refresh that changes the wrapper and the mirror passes ($OUT)"
  check 0 "$(printf '%s\n' "$OUT" | grep -c -F '.harness-base')" "$n: no finding names the mirror ($OUT)"
done

# No grant: the real wrapper is judged, with or without the mirror moving along.
for pr in "" app; do
  n="mirror_nogrant${pr:+_nested}"; p="${pr:+$pr/}"
  mkm "$n" "$pr"
  edit "$T/$n" bash -c "printf x >> ${p}scripts/gate-baselined.sh; printf x >> ${p}$HB/scripts/gate-baselined.sh"; run "$T/$n"
  check 1 "$EC" "$n: a changed wrapper without a grant is flagged ($OUT)"
  check 1 "$(printf '%s\n' "$OUT" | grep -c -F "WEAKENED ${p}scripts/gate-baselined.sh: the gate wrapper is changed")" "$n: the finding names the real wrapper ($OUT)"
done

# A look-alike of the mirror folder is judged like any other folder.
alike=0
for d in .claude/.harness-base-x foo.claude/.harness-base .harness-base .claude/.HARNESS-BASE .claude/harness-base; do
  alike=$((alike + 1)); n="mirror_alike_$alike" # numbered: folder names that differ only in case collide on macOS
  mk "$n"; git -C "$T/$n" checkout -q main; mkdir -p "$T/$n/$d/scripts"; cp "$SEED/gate-baselined.sh" "$T/$n/$d/scripts/"; git -C "$T/$n" add -A; git -C "$T/$n" commit -q -m alike; git -C "$T/$n" checkout -q feat; git -C "$T/$n" merge -q --ff-only main
  edit "$T/$n" bash -c "printf x >> $d/scripts/gate-baselined.sh"; run "$T/$n"
  check 1 "$(printf '%s\n' "$OUT" | grep -c -F "WEAKENED $d/scripts/gate-baselined.sh: the gate wrapper is changed")" "$n: a look-alike folder is judged ($OUT)"
done

# Real configs next to the mirror are judged, whether the mirror moved or not.
for moved in still moved; do
  for row in "vitest.config.ts|s/lines: 80/lines: 1/|coverage floor lowered" "tsconfig.json|s/true/false/|strict is turned off" "test-count.txt|s/10/1/|test-count minimum lowered"; do
    IFS='|' read -r f sedx want <<< "$row"
    n="mirror_real_${moved}_${f%%.*}"
    mkm "$n"
    extra=:; [ "$moved" = still ] || extra="sed -i.b '$sedx' $HB/$f; rm -f $HB/$f.b"
    edit "$T/$n" bash -c "sed -i.b '$sedx' $f; rm -f $f.b; $extra"; run "$T/$n"
    check 1 "$(printf '%s\n' "$OUT" | grep -c -F "WEAKENED $f: $want")" "$n: the real file is flagged ($OUT)"
    check 0 "$(printf '%s\n' "$OUT" | grep -c -F '.harness-base')" "$n: the mirror is not flagged ($OUT)"
  done
done

# A hand edit of the mirror with no refresh is the harness-base step's finding.
mkm mirror_hand; w="$T/mirror_hand"
git -C "$w" checkout -q main; cp "$SEEDT/.claude/verify-harness.sh" "$w/.claude/"; git -C "$w" add -A; git -C "$w" commit -q -m verify; git -C "$w" checkout -q feat; git -C "$w" merge -q --ff-only main
edit "$w" bash -c "printf x >> $HB/scripts/gate-baselined.sh"
OUT=$(cd "$w" && bash .claude/verify-harness.sh --base main 2>&1); EC=$?
check 1 "$EC" "mirror hand edit: the harness-base step fails ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c -F "CHANGED vs base: $HB/scripts/gate-baselined.sh")" "mirror hand edit: the step names the mirror file ($OUT)"

# (h) eslint sonarjs/cognitive-complexity: limit may not rise, severity may not drop, the literal form must stay.
cog_cfg() { printf 'export default [{ rules: {\n  %s\n  semi: "error",\n} }];\n' "$1"; }
# cog <name> <exit> <text> <base rule line|-> <head rule line|-> [file]: base config at main, head config on feat.
cog() {
  local name=$1 ec=$2 want=$3 b=$4 h=$5 f=${6:-eslint.config.mjs} w="$T/$1"
  mk "$name"
  git -C "$w" checkout -q main; rm -f "$w/eslint.config.mjs"
  if [ "$b" = - ]; then cog_cfg "" > "$w/$f"; else cog_cfg "$b" > "$w/$f"; fi
  (cd "$w" && git add -A && git commit -q --amend -m base && git checkout -q -B feat)
  if [ "$h" = - ]; then edit "$w" bash -c "$(declare -f cog_cfg); cog_cfg '' > '$f'"; else edit "$w" bash -c "$(declare -f cog_cfg); cog_cfg \"\$1\" > '$f'" _ "$h"; fi
  run "$w"
  check "$ec" "$EC" "$name: exit code ($OUT)"
  [ -z "$want" ] || check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$want")" "$name: output names '$want' ($OUT)"
}
SQ="'sonarjs/cognitive-complexity'"
cog cog_same 0 "ok, no gate is weaker" "$SQ: ['error', 15]," "$SQ: ['error', 15],"
cog cog_lower 0 "ok, no gate is weaker" "$SQ: ['error', 15]," "$SQ: ['error', 10],"
cog cog_raised 1 "eslint.config.mjs: eslint sonarjs/cognitive-complexity limit raised from 15 to 40" "$SQ: ['error', 15]," "$SQ: ['error', 40],"
cog cog_warn 1 "severity lowered from error to warn" "$SQ: ['error', 15]," "$SQ: ['warn', 15],"
cog cog_off_array 1 "severity lowered from error to off" "$SQ: ['error', 15]," "$SQ: ['off', 15],"
cog cog_off 1 "severity lowered from error to off" "$SQ: ['error', 15]," "$SQ: 'off',"
cog cog_zero 1 "severity lowered from error to 0" "$SQ: ['error', 15]," "$SQ: 0,"
cog cog_one 1 "severity lowered from error to 1" "$SQ: ['error', 15]," "$SQ: [1, 15],"
cog cog_removed 1 "rule removed" "$SQ: ['error', 15]," -
cog cog_const 1 "UNREADABLE eslint.config.mjs" "$SQ: ['error', 15]," "$SQ: ['error', LIMIT],"
cog cog_const_msg 1 "['error', 15]" "$SQ: ['error', 15]," "$SQ: ['error', LIMIT],"
cog cog_spread 1 "UNREADABLE" "$SQ: ['error', 15]," "$SQ: [...base],"
cog cog_commented 1 "rule removed" "$SQ: ['error', 15]," "// $SQ: ['error', 15],"
cog cog_none 0 "ok, no gate is weaker" - -
cog cog_added 0 "ok, no gate is weaker" - "$SQ: ['error', 15],"
cog cog_dq 0 "ok, no gate is weaker" '"sonarjs/cognitive-complexity": ["error", 15],' '"sonarjs/cognitive-complexity": [ "error" , 12 ],'
cog cog_dq_raised 1 "raised from 15 to 16" '"sonarjs/cognitive-complexity": ["error", 15],' '"sonarjs/cognitive-complexity": ["error", 16],'
cog cog_two 1 "raised from 15 to 40" "$SQ: [2, 15]," "$SQ: [2, 40],"
cog cog_js 1 "eslint.config.js: eslint sonarjs/cognitive-complexity limit raised" "$SQ: ['error', 15]," "$SQ: ['error', 40]," eslint.config.js
cog cog_cjs 1 "eslint.config.cjs: eslint sonarjs/cognitive-complexity limit raised" "$SQ: ['error', 15]," "$SQ: ['error', 40]," eslint.config.cjs
cog cog_ts 1 "eslint.config.ts: eslint sonarjs/cognitive-complexity limit raised" "$SQ: ['error', 15]," "$SQ: ['error', 40]," eslint.config.ts
# cogfull <name> <exit> <text> <head config text>: base is the plain 15 config, head is the given whole config.
cogfull() {
  local name=$1 ec=$2 want=$3 w="$T/$1"
  mk "$name"
  git -C "$w" checkout -q main; cog_cfg "$SQ: ['error', 15]," > "$w/eslint.config.mjs"
  (cd "$w" && git add -A && git commit -q --amend -m base && git checkout -q -B feat)
  # shellcheck disable=SC2016  # $1 expands in the inner bash -c, so the single quotes are intended
  edit "$w" bash -c 'printf "%s\n" "$1" > eslint.config.mjs' _ "$4"
  run "$w"
  check "$ec" "$EC" "$name: exit code ($OUT)"
  check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$want")" "$name: output names '$want' ($OUT)"
}
cogfull cog_dup_warn 1 "UNREADABLE eslint.config.mjs" "export default [{ rules: { $SQ: ['error', 15],
  $SQ: 'warn' } }];"
cogfull cog_dup_99 1 "UNREADABLE eslint.config.mjs" "export default [{ rules: { $SQ: ['error', 15],
  $SQ: ['error', 99] } }];"
cogfull cog_global_warn 1 "UNREADABLE eslint.config.mjs" "export default [{ rules: { $SQ: ['error', 15] } }, { rules: { $SQ: 'warn' } }];"
cogfull cog_global_99 1 "UNREADABLE eslint.config.mjs" "export default [{ rules: { $SQ: ['error', 15] } }, { rules: { $SQ: ['error', 99] } }];"
cogfull cog_block_wrap 1 "rule removed" "export default [{ rules: { semi: 'error',
/*
  $SQ: ['error', 15],
  more
*/
} }];"
cogfull cog_trailing_remnant 1 "rule removed" "export default [{ rules: { semi: 'error', // $SQ: ['error', 15],
} }];"
cogfull cog_overflow 1 "UNREADABLE eslint.config.mjs" "export default [{ rules: { $SQ: ['error', 99999999999999999999999] } }];"
cogfull cog_trailing_ok 0 "ok, no gate is weaker" "export default [{ rules: { $SQ: ['error', 15], // keep
} }];"
cogfull cog_slash_in_string 0 "ok, no gate is weaker" "export default [{ settings: { u: 'http://x/y' }, rules: { $SQ: ['error', 15] } }];"
probe cog_unrelated 0 "ok, no gate is weaker" bash -c 'echo "// note" >> eslint.config.mjs'

# (g) eslint global ignores: only a top-level object whose only keys are ignores (and name) is global; an ignores nested in a file-scoped object is scoped and is not baselined.
al_with_eslint() {
  local name=$1 cfg=$2 w="$T/$1"
  mk "$name"; git -C "$w" checkout -q main
  printf '%s\n' "$cfg" > "$w/eslint.config.mjs"
  git -C "$w" add -A; git -C "$w" commit -q -m e; git -C "$w" checkout -q feat; git -C "$w" merge -q --ff-only main
}
# bootstrap-granted repo: a refresh that records an ignore; reproduces what base_ignores reads
base_ign() { (cd "$1" && mb=$(git merge-base main HEAD) && wd=$(mktemp -d "$T/wd.XXXXXX") && export mb wd && eval "$(sed -n '/^show()/p;/^gr()/p;/^ign_norm()/p;/^ign_strings()/p' scripts/gate-ratchet.sh)" && eval "$(sed -n "/^IFS= read -r -d '' ESL_IGN/,/^base_ignores() {/p" scripts/gate-ratchet.sh | sed '$d')" && eval "$(awk '/^base_ignores\(\)/,/^}/' scripts/gate-ratchet.sh)" && base_ignores "" | ign_norm | sort -u; rm -rf "$wd"); }
al_with_eslint ig_scoped "export default [{ files: ['src/**'], ignores: ['src/x/**'], rules: { semi: 'error' } }];"
check 0 "$(base_ign "$T/ig_scoped" | grep -c 'src/x')" "ignores: a file-scoped ignores is not a global ignore"
al_with_eslint ig_scoped_nested "export default [{ files: ['src/**'], ignores: ['src/x/**'] }, { ignores: ['dist/**'] }];"
check 0 "$(base_ign "$T/ig_scoped_nested" | grep -c 'src/x')" "ignores: a scoped ignores beside a global one is not baselined"
check 1 "$(base_ign "$T/ig_scoped_nested" | grep -c '^dist$')" "ignores: the top-level global ignores is read"
al_with_eslint ig_scoped_braces "export default [{ files: ['**/*.ts'], languageOptions: { parserOptions: { project: true } }, rules: {}, ignores: ['src/x/**'] }];"
check 0 "$(base_ign "$T/ig_scoped_braces" | grep -c 'src/x')" "ignores: a scoped ignores after nested braces is not global"
al_with_eslint ig_scoped_inner "export default [{ files: ['**/*.ts'], settings: { ignores: ['src/z/**'] } }, { ignores: ['dist/**'] }];"
check 0 "$(base_ign "$T/ig_scoped_inner" | grep -c 'src/z')" "ignores: an ignores inside a nested object of a scoped object is not global"
check 1 "$(base_ign "$T/ig_scoped_inner" | grep -c '^dist$')" "ignores: the real global one beside it is read"
al_with_eslint ig_global "export default [{ ignores: ['dist/**'] }, { rules: { semi: 'error' } }];"
check 1 "$(base_ign "$T/ig_global" | grep -c '^dist$')" "ignores: a top-level ignores-only object is global"
al_with_eslint ig_global_name "export default [{ name: 'g', ignores: ['dist/**'] }];"
check 1 "$(base_ign "$T/ig_global_name" | grep -c '^dist$')" "ignores: a named ignores-only object is global"
al_with_eslint ig_nested_in_array "export default [{ files: ['a'], rules: { x: [{ ignores: ['src/y/**'] }] } }];"
check 0 "$(base_ign "$T/ig_nested_in_array" | grep -c 'src/y')" "ignores: an ignores object nested deeper is not global"
al_with_eslint ig_global_fn "export default [globalIgnores(['build/**'])];"
check 1 "$(base_ign "$T/ig_global_fn" | grep -c '^build$')" "ignores: globalIgnores is read"

# Pinned list: files the previous ratchet guarded must stay guarded, because verify-harness hashes them and protect-files blocks edits to them.
mk pinned
(cd "$T/pinned" && mkdir -p .claude/skills/skill-audit .claude/skills/test-consolidate \
  && for f in scripts/seeded-diff.sh scripts/seeded-files.sh scripts/set-coverage-floor.sh scripts/remove-harness.sh scripts/export-openapi.py scripts/export-openapi.mjs scripts/check-extra.sh scripts/gate-other.sh \
    .claude/review-checklist.txt .claude/review-checklist-stack.txt .claude/registry-hosts.txt .claude/release-age-exclude.txt .claude/skills/skill-audit/SKILL.md .claude/skills/test-consolidate/SKILL.md \
    .claude/bundle-budget.txt .gitleaks.toml tsconfig.json pyrightconfig.json .github/workflows/ci.yml azure-pipelines.yml; do
    mkdir -p "$(dirname "$f")"; printf 'x\n' > "$f"
  done && git add -A && git commit -q -m pinned)
PLIST=$(cd "$T/pinned" && bash scripts/gate-ratchet.sh --list-guarded HEAD)
for f in scripts/seeded-diff.sh scripts/seeded-files.sh scripts/set-coverage-floor.sh scripts/remove-harness.sh scripts/export-openapi.py scripts/export-openapi.mjs scripts/check-extra.sh scripts/gate-other.sh \
  .claude/review-checklist.txt .claude/review-checklist-stack.txt .claude/registry-hosts.txt .claude/release-age-exclude.txt .claude/skills/skill-audit/SKILL.md .claude/skills/test-consolidate/SKILL.md \
  .claude/bundle-budget.txt .gitleaks.toml tsconfig.json pyrightconfig.json .github/workflows/ci.yml azure-pipelines.yml; do
  check 1 "$(printf '%s\n' "$PLIST" | grep -c -F "guard	$f	1")" "pinned list: $f stays guarded"
done

# Adoption base with no harness and no guarded files: the ratchet has nothing to compare, passes with a NOTE; a broken checker still fails.
mkdir "$T/legacy" && git init -q -b main "$T/legacy" && printf 'print(1)\n' > "$T/legacy/app.py"
git -C "$T/legacy" add -A && git -C "$T/legacy" commit -q -m legacy && git -C "$T/legacy" checkout -q -b adopt
mkdir -p "$T/legacy/scripts" "$T/legacy/.claude"
cp "$SEED/gate-ratchet.sh" "$SEED/lib.sh" "$T/legacy/scripts/"; cp "$SEEDT/.claude/ci-gates.sh" "$T/legacy/.claude/"
printf '{}\n' > "$T/legacy/.claude/harness.json"; printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' > "$T/legacy/.claude/gates.txt"
git -C "$T/legacy" add -A && git -C "$T/legacy" commit -q -m adopt && git -C "$T/legacy" update-ref refs/remotes/origin/main main
OUT=$(cd "$T/legacy" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 0 "$EC" "adopt base without harness: ratchet passes ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'NOTE: the merge base .* has no harness')" "adopt base without harness: says NOTE"
LG=$(cd "$T/legacy" && bash scripts/gate-ratchet.sh --list-guarded main 2>&1); EC=$?
check 3 "$EC" "list-guarded: a harness-free base with no guarded file exits 3 ($LG)"
# stub_base <name> <stub body>: a base that has the harness (stub scripts/gate-ratchet.sh) and a feature branch with ci-gates.sh.
stub_base() {
  local w="$T/$1"; mkdir -p "$w/scripts" "$w/.claude"; git init -q -b main "$w"
  cp "$SEED/lib.sh" "$w/scripts/"; printf '{}\n' > "$w/.claude/harness.json"; printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' > "$w/.claude/gates.txt"
  printf '#!/usr/bin/env bash\n%s\n' "$2" > "$w/scripts/gate-ratchet.sh"
  git -C "$w" add -A && git -C "$w" commit -q -m base && git -C "$w" checkout -q -b feat
  cp "$SEEDT/.claude/ci-gates.sh" "$w/.claude/" && git -C "$w" add -A && git -C "$w" commit -q -m gates && git -C "$w" update-ref refs/remotes/origin/main main
  OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
}
# shellcheck disable=SC2016
stub_base stub_empty 'if [ "${1:-}" = --list-guarded ]; then exit 0; fi; exit 0'
check 1 "$EC" "harness base, empty list: fails ($OUT)"
# shellcheck disable=SC2016
stub_base stub_nonzero 'if [ "${1:-}" = --list-guarded ]; then echo boom >&2; exit 2; fi; exit 0'
check 2 "$EC" "checker exits 2 on --list-guarded: gate exits 2 and names a checker error ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'hit a checker error')" "checker exits 2 on --list-guarded: message names the checker error"
# shellcheck disable=SC2016
stub_base stub_forged3 'if [ "${1:-}" = --list-guarded ]; then exit 3; fi; exit 0'
check 1 "$EC" "exit 3 from a base that holds the harness: fails ($OUT)"
# shellcheck disable=SC2016
stub_base stub_runner2 'if [ "${1:-}" = --list-guarded ]; then printf "guard\tx\t1\n"; exit 0; fi; echo boom >&2; exit 2'
check 2 "$EC" "runner exits 2 (a checker error, not a finding): the gate exits 2 ($OUT)"

# Fail-closed probes: git and grep errors are never read as "absent" or "no match". Allowed outcomes only: found, or truly missing in a valid base.
# shim <name> <real-tool> <deny-ERE>: a PATH dir whose <real-tool> exits 2 (git: 128) when its arguments match the ERE, and runs the real tool otherwise.
shim() {
  local d="$T/shim_$1" real; real=$(command -v "$2"); mkdir -p "$d"
  printf '#!/usr/bin/env bash\nif printf "%%s " "$@" | /usr/bin/grep -Eq -- %q; then exit %s; fi\nexec %q "$@"\n' "$3" "$4" "$real" > "$d/$2"
  chmod +x "$d/$2"; SHIM="$d"
}
# (a) real runner, base holds .claude/harness.json but no guarded file: the R1 exemption does not apply.
mk harness_empty_list
w="$T/harness_empty_list"; git -C "$w" checkout -q main && git -C "$w" rm -q -r scripts .claude/gates.txt .claude/bundle-budget.txt lefthook.yml tsconfig.json pyrightconfig.json
mkdir -p "$w/.claude"; printf '{}\n' > "$w/.claude/harness.json"; git -C "$w" add -A && git -C "$w" commit -q --amend -m base && git -C "$w" checkout -q -B feat
mkdir -p "$w/scripts"; cp "$SEED/gate-ratchet.sh" "$SEED/lib.sh" "$w/scripts/"; cp "$SEEDT/.claude/ci-gates.sh" "$w/.claude/"
printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' > "$w/.claude/gates.txt"
git -C "$w" add -A && git -C "$w" commit -q -m head && git -C "$w" update-ref refs/remotes/origin/main main
OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 1 "$EC" "probe a: harness base with an empty guarded list fails ($OUT)"
check 0 "$(printf '%s\n' "$OUT" | grep -c 'NOTE: the merge base')" "probe a: no R1 NOTE ($OUT)"
# (b) end to end: head deletes the harness on a base that had it.
mk harness_deleted
w="$T/harness_deleted"; cp "$SEEDT/.claude/ci-gates.sh" "$w/.claude/"; printf '{}\n' > "$w/.claude/harness.json"
printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' >> "$w/.claude/gates.txt"
(cd "$w" && git add -A && git commit -q -m gates && git branch -f main HEAD && git update-ref refs/remotes/origin/main HEAD)
edit "$w" git rm -q .claude/harness.json scripts/check-types.sh
OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 1 "$EC" "probe b: a head that deletes the harness fails ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'WEAKENED scripts/check-types.sh')" "probe b: names the deleted gate script ($OUT)"
# (b2) each awk/sed stage of the ratchet decision fails on its own: exit 2, never read as a finding or a pass. Shims key on one stage's args.
mk harness_clean
c="$T/harness_clean"; cp "$SEEDT/.claude/ci-gates.sh" "$c/.claude/"; printf '{}\n' > "$c/.claude/harness.json"
printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' >> "$c/.claude/gates.txt"
(cd "$c" && git add -A && git commit -q -m gates && git branch -f main HEAD && git update-ref refs/remotes/origin/main HEAD)
edit "$c" bash -c 'echo x > notes.txt'
OUT=$(cd "$c" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 0 "$EC" "probe b2 control: a clean harness change passes through the awk stages ($OUT)"
stage_probe() { # <name> <awk deny ERE> <expected text> [LABELS]
  shim "$1" awk "$2" 2
  OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS LABELS="${4:-}" PATH="$SHIM:$PATH" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
  check 2 "$EC" "probe $1: exit 2 ($OUT)"
  check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$3")" "probe $1: output names the failed stage ($OUT)"
}
stage_probe awkshort 'NF < 3' "awk failed while reading the --list-guarded output (exit 2)"
stage_probe awkenforced '[$]3 == 1' "awk failed while reading the --list-guarded output"
stage_probe awkwaiver '\^E /' "awk failed while matching findings against the enforced files" allow-gate-change
OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS LABELS=allow-gate-change bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 1 "$EC" "probe b2 control: unshimmed, the label cannot waive the harness deletion ($OUT)"
shim sedwaiver sed 's/\^/E /' 2
OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS LABELS=allow-gate-change PATH="$SHIM:$PATH" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 2 "$EC" "probe sedwaiver: exit 2 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'sed failed while reading the enforced file list')" "probe sedwaiver: names the sed stage ($OUT)"
# (c) missing base ref: no pass.
OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet nosuchbranch 2>&1); EC=$?
[ "$EC" -ne 0 ] && EC=nonzero; check nonzero "$EC" "probe c: an unresolvable base ref does not pass ($OUT)"
# (c2) git fails while reading the merge base (not "absent"): rc 2, not the R1 pass. Legacy-style base, runner at head only.
shim gitfail git 'ls-tree.*(harness[.]json|gates[.]txt)|cat-file.*(harness[.]json|gates[.]txt)' 128
OUT=$(cd "$T/legacy" && env -u CI -u GITHUB_ACTIONS PATH="$SHIM:$PATH" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 2 "$EC" "probe c2: git error on the merge base reads as error, not absent ($OUT)"
check 0 "$(printf '%s\n' "$OUT" | grep -c 'NOTE: the merge base')" "probe c2: no R1 NOTE on a git error ($OUT)"
# (d) grep exit 2 inside a process substitution (marker path) and in the direct list-guarded path.
shim grepfail grep 'complexity-ignore-allow' 2
OUT=$(cd "$T/untouched" && PATH="$SHIM:$PATH" bash scripts/gate-ratchet.sh main 2>&1); EC=$?
check 2 "$EC" "probe d: grep rc 2 in a loop source gives exit 2 ($OUT)"
shim grepfail2 grep 'harness' 2
OUT=$(cd "$T/legacy" && PATH="$SHIM:$PATH" bash scripts/gate-ratchet.sh --list-guarded main 2>&1); EC=$?
check 2 "$EC" "probe d2: grep rc 2 in --list-guarded gives exit 2, not 3 ($OUT)"
# (d3) the --list-guarded harness-marker grep (not the guarded-set grep) returns rc 2: exit 2, and the ratchet gate exits 2 too.
shim grepmarker grep 'harness\[[.]\]json' 2
OUT=$(cd "$T/legacy" && PATH="$SHIM:$PATH" bash scripts/gate-ratchet.sh --list-guarded main 2>&1); EC=$?
check 2 "$EC" "probe d3: marker grep rc 2 in --list-guarded gives exit 2 ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'harness marker')" "probe d3: the marker grep is the one that failed"
OUT=$(cd "$T/legacy" && env -u CI -u GITHUB_ACTIONS PATH="$SHIM:$PATH" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 2 "$EC" "probe d3: the ratchet gate exits 2 on a marker grep error ($OUT)"
# (e) legitimate route: R1 unchanged (adoption base, no harness, no guarded files) still passes.
OUT=$(cd "$T/legacy" && env -u CI -u GITHUB_ACTIONS bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
check 0 "$EC" "probe e: adoption base without harness still passes ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'NOTE: the merge base')" "probe e: NOTE printed ($OUT)"

# (i) the smoke setting in smoke.conf: adding or changing it weakens the smoke gate; removing it does not.
conf() { # conf <line>...: writes smoke.conf; no argument removes it.
  if [ "$#" -eq 0 ]; then rm -f smoke.conf; else printf '%s\n' "$@" > smoke.conf; fi
}
smoke_setup() { # smoke_setup <name> <base conf args> <head conf args>: base on main, the change on feat.
  local w="$T/$1"
  mk "$1"
  git -C "$w" checkout -q main
  (cd "$w" && eval "conf $2" && echo b > b.txt && git add -A && git commit -q -m conf && git checkout -q feat && git reset -q --hard main)
  (cd "$w" && eval "conf $3" && echo x > n.txt && git add -A && git commit -q -m feat)
}
smoke_probe() { # smoke_probe <name> <base> <head> <expected exit> <expected text>
  smoke_setup "$1" "$2" "$3"
  run "$T/$1"
  check "$4" "$EC" "$1: exit code ($OUT)"
  check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$5")" "$1: output names '$5' ($OUT)"
}
P='WEAKENED smoke.conf: the smoke setting is added or changed'
smoke_probe smoke_none "" "" 0 "ok, no gate is weaker"
smoke_probe smoke_skip_added "" "'smoke_skip=needs a database'" 1 "$P"
smoke_probe smoke_path_added "" "'smoke_path=/api/live'" 1 "$P"
smoke_probe smoke_path_changed "'smoke_path=/api/live'" "'smoke_path=/'" 1 "$P"
smoke_probe smoke_same "'smoke_path=/api/live'" "'# why' 'smoke_path=/api/live'" 0 "ok, no gate is weaker"
smoke_probe smoke_removed "'smoke_skip=needs a database'" "" 0 "ok, no gate is weaker"
# The label waives exactly this finding through ci-gates.sh: smoke.conf is not a file that enforces the gates.
smoke_ci() { # smoke_ci <name> <labels>
  local w="$T/$1"
  mk "$1"
  git -C "$w" checkout -q main
  cp "$SEED/../.claude/ci-gates.sh" "$w/.claude/"
  printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' >> "$w/.claude/gates.txt"
  (cd "$w" && git add -A && git commit -q -m gates && git update-ref refs/remotes/origin/main HEAD && git checkout -q feat && git reset -q --hard main && conf 'smoke_skip=needs a database' && git add -A && git commit -q -m feat)
  OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS LABELS="$2" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
}
smoke_ci smoke_ci_unlabelled ""
check 1 "$EC" "smoke.conf without the label fails CI ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "Where the merge base has no value")" "a finding with no base value says what to do ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$P")" "unlabelled output names the finding ($OUT)"
smoke_ci smoke_ci_labelled allow-gate-change
check 0 "$EC" "the allow-gate-change label waives the smoke setting ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c 'label waived every finding')" "the waiver is printed ($OUT)"

# An adoption PR (base without a harness) that brings smoke.conf is flagged too, and the label waives it.
adopt_smoke() { # adopt_smoke <name> <labels>
  local w="$T/$1"
  mkdir "$w" && git init -q -b main "$w" && printf 'print(1)\n' > "$w/app.py"
  git -C "$w" add -A && git -C "$w" commit -q -m legacy && git -C "$w" checkout -q -b adopt
  mkdir -p "$w/scripts" "$w/.claude"
  cp "$SEED/gate-ratchet.sh" "$SEED/lib.sh" "$w/scripts/"; cp "$SEED/../.claude/ci-gates.sh" "$w/.claude/"
  printf '{}\n' > "$w/.claude/harness.json"; printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' > "$w/.claude/gates.txt"
  printf 'smoke_skip=needs a database\n' > "$w/smoke.conf"
  git -C "$w" add -A && git -C "$w" commit -q -m adopt && git -C "$w" update-ref refs/remotes/origin/main main
  OUT=$(cd "$w" && env -u CI -u GITHUB_ACTIONS LABELS="$2" bash .claude/ci-gates.sh ratchet main 2>&1); EC=$?
}
adopt_smoke adopt_smoke_unlabelled ""
check 1 "$EC" "adoption with smoke.conf fails without the label ($OUT)"
check 1 "$(printf '%s\n' "$OUT" | grep -c -F -- "$P")" "adoption output names the finding ($OUT)"
adopt_smoke adopt_smoke_labelled allow-gate-change
check 0 "$EC" "adoption with smoke.conf passes with the label ($OUT)"

# The seeded CI step around the ratchet, run as each host runs it, against merge bases from before and after the ratchet.
CIT="$REPO_ROOT/skills/scaffold/shared/template-ci"
# step_text <yaml>: the body of the one block step that calls the ratchet.
step_text() {
  python3 - "$1" <<'PY'
import sys
lines = open(sys.argv[1]).read().split("\n")
def block(k):
    ind = len(lines[k]) - len(lines[k].lstrip())
    out = []
    for l in lines[k + 1:]:
        if l.strip() and len(l) - len(l.lstrip()) <= ind + (2 if lines[k].lstrip().startswith("- ") else 0):
            break
        out.append(l)
    pad = min(len(l) - len(l.lstrip()) for l in out if l.strip())
    return "\n".join(l[pad:] for l in out)
found = [block(k) for k, l in enumerate(lines) if l.strip() in ("run: |", "- bash: |")]
found = [b for b in found if "ci-gates.sh ratchet" in b]
assert len(found) == 1, found
print(found[0])
PY
}
OLD_COPY='#!/usr/bin/env bash
# A comment naming the ratchet is not the command. A copy from a 7.x release: its closed gate list answers any other name with the usage line.
echo "usage: ci-gates.sh <secrets|changelog|readme|comments|deps> [base-branch]"
exit 2'
# step_repo <name> <base ci-gates: old|now|seven|none>: main holds the base, branch feat holds an honest upgrade to the current harness.
# The stub written for "seven" must keep its $1 unexpanded.
# shellcheck disable=SC2016
step_repo() {
  w="$T/$1"; mkdir -p "$w/scripts" "$w/.claude" "$w.rt"; git init -q -b main "$w"
  printf 'export default { test: { coverage: { thresholds: { lines: 80, branches: 80 } } } }\n' > "$w/vitest.config.ts"
  printf '{}\n' > "$w/.claude/harness.json"
  case $2 in
    old) printf '%s\n' "$OLD_COPY" > "$w/.claude/ci-gates.sh" ;;
    now) cp "$SEEDT/.claude/ci-gates.sh" "$w/.claude/"; cp "$SEED/gate-ratchet.sh" "$SEED/lib.sh" "$w/scripts/"; printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' > "$w/.claude/gates.txt" ;;
    none) rm "$w/.claude/harness.json" ;; # an adoption base
    seven) printf '#!/usr/bin/env bash\ncase "$1" in\n  ratchet)\n    exit 7 ;;\nesac\n' > "$w/.claude/ci-gates.sh" ;;
  esac
  git -C "$w" add -A && git -C "$w" commit -q -m base && git -C "$w" update-ref refs/remotes/origin/main HEAD && git -C "$w" checkout -q -b feat
  cp "$SEED/gate-ratchet.sh" "$SEED/lib.sh" "$w/scripts/"; cp "$SEEDT/.claude/ci-gates.sh" "$w/.claude/"
  printf 'ratchet|scripts/gate-ratchet.sh|ci-gates.sh ratchet\n' > "$w/.claude/gates.txt"
  git -C "$w" add -A && git -C "$w" commit -q --allow-empty -m upgrade
}
weaken() { sed -i.b 's/lines: 80/lines: 50/' "$w/vitest.config.ts" && rm -f "$w/vitest.config.ts.b" && git -C "$w" commit -q -am weaken; }
neuter() { printf '#!/usr/bin/env bash\nexit 0\n' > "$w/.claude/ci-gates.sh"; git -C "$w" commit -q -am neuter; }
# run_step <branch>: sets OUT and EC, and KEPT to 0 when the workspace ci-gates.sh still is the committed one.
run_step() {
  if [ "$HOST" = azure ]; then OUT=$(cd "$w" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u LABELS SYSTEM_PULLREQUEST_TARGETBRANCH="refs/heads/$1" AGENT_TEMPDIRECTORY="$w.rt" bash -c "$STEP" 2>&1); EC=$?
  else OUT=$(cd "$w" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u LABELS BASE_REF="$1" RUNNER_TEMP="$w.rt" bash -c "$STEP" 2>&1); EC=$?; fi
  git -C "$w" diff --quiet HEAD -- .claude/ci-gates.sh; KEPT=$?
}
said() { printf '%s\n' "$OUT" | grep -c -F -- "$1"; }
PREDATES='predates the gate ratchet'
for HOST in github-ts github-py azure; do
  if [ "$HOST" = azure ]; then STEP=$(step_text "$CIT/azure/azure-pipelines/protostar-gates.yml"); else STEP=$(step_text "$CIT/$HOST/.github/workflows/ci.yml"); fi

  step_repo "s_old_$HOST" old; run_step main
  check "0 1 0 0" "$EC $(said "$PREDATES") $(said 'usage:') $KEPT" "$HOST: pre-ratchet base, honest upgrade: the PR copy runs the ratchet ($OUT)"
  weaken; run_step main
  check "1 1 0" "$EC $(said 'WEAKENED vitest.config.ts') $KEPT" "$HOST: pre-ratchet base, weakened gate: the PR copy's ratchet is red ($OUT)"

  step_repo "s_now_$HOST" now; run_step main
  check "0 0 0" "$EC $(said "$PREDATES") $KEPT" "$HOST: ratchet base, honest PR: green ($OUT)"
  neuter; run_step main
  check "0 0" "$EC $KEPT" "$HOST: ratchet base, a neutered PR copy alone is restored after the run ($OUT)"
  weaken; run_step main
  check "1 1 0" "$EC $(said 'WEAKENED vitest.config.ts') $KEPT" "$HOST: ratchet base, a neutered ratchet does not judge: the base copy is red ($OUT)"

  step_repo "s_seven_$HOST" seven; run_step main
  check "7 0" "$EC $KEPT" "$HOST: the ratchet's exit code survives the restore ($OUT)"
  git -C "$w" rm -q .claude/ci-gates.sh && git -C "$w" commit -q -m drop; run_step main
  check "7 absent" "$EC $([ -e "$w/.claude/ci-gates.sh" ] && echo present || echo absent)" "$HOST: a PR without ci-gates.sh is judged by the base copy, which does not stay ($OUT)"

  step_repo "s_none_$HOST" none; run_step main
  check "0 0 0" "$EC $(said "$PREDATES") $KEPT" "$HOST: base without ci-gates.sh: the PR copy runs ($OUT)"
  run_step nosuch
  check "1 1" "$EC $(said 'origin/nosuch not found')" "$HOST: missing base branch is an error ($OUT)"
  git -C "$w" update-ref refs/remotes/origin/lone "$(git -C "$w" commit-tree -m lone 'HEAD^{tree}')"; run_step lone
  check "1 1" "$EC $(said 'no merge base')" "$HOST: missing merge base is an error ($OUT)"
done

echo "gate-ratchet.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
