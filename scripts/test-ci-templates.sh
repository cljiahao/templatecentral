#!/usr/bin/env bash
# scripts/test-ci-templates.sh — regression tests for the seeded CI templates (skills/scaffold/shared/template-ci):
#   1. every multi-line `bash: |` / `run: |` block starts with `set -euo pipefail` (Azure `bash:` reports only the
#      last command's status; without it an earlier failure is swallowed);
#   2. the Azure and GitHub shard-count assertions really fail when a shard report is missing;
#   3. no gate step can be neutralised (`|| true`, continue-on-error, always()/succeededOrFailed(), if/condition), and
#      every template keeps its merge command and the `ci-gates.sh diffcover` step unguarded;
#   4. each of those static checks and the GitHub assertion is proven by mutating a copy of the templates.
# Usage: bash scripts/test-ci-templates.sh   (needs bash, python3 and PyYAML)
# shellcheck disable=SC2015,SC2016 # test assertions use "cond && ok || bad" and quote template text literally
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CI_DIR="$REPO_ROOT/skills/scaffold/shared/template-ci"
T=$(mktemp -d "${TMPDIR:-/tmp}/ct.XXXXXX") || exit 1
trap 'rm -rf "$T"' EXIT
python3 -c 'import yaml' 2>/dev/null || { echo "test-ci-templates: PyYAML is required: pip install pyyaml==6.0.3" >&2; exit 1; }
fail=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1" >&2; fail=1; }

# 1. set -euo pipefail at the top of every multi-line script block
while IFS= read -r f; do
  out=$(python3 - "$f" <<'PY'
import re, sys
lines = open(sys.argv[1]).read().split("\n")
for i, line in enumerate(lines):
    m = re.match(r"^(\s*)(?:- )?(?:bash|script|run):\s*\|\s*$", line)
    if not m:
        continue
    body = next((l for l in lines[i + 1:] if l.strip()), "")
    if body.strip() != "set -euo pipefail":
        print(f"{sys.argv[1]}:{i + 1}: multi-line script block must start with `set -euo pipefail`")
PY
)
  if [[ -n "$out" ]]; then bad "$out"; else ok "strict shell: ${f#"$REPO_ROOT"/}"; fi
done < <(find "$CI_DIR" -type f \( -name 'azure-pipelines.yml' -o -name 'ci.yml' \) | sort)

# 2. Shard steps: extract the real step scripts of each template (GitHub `run`, Azure `bash` with the shard macros mapped
#    to SHARD / SHARD_MAX) and run them against fixtures. Four things are proven: each shard writes its plan and runs
#    vitest once (idle above the plan, fail on no files), the coverage job needs every planned shard report, the merged
#    count must equal what the shards ran and the shards must hold every test file, and an invalid shard count fails.
extract_scripts() { # extract_scripts <ci-dir> — writes run-/require-/count-<host>.sh into $T
python3 - "$1" "$T" <<'PY2'
import sys, yaml
root, out = sys.argv[1:3]
gh = yaml.safe_load(open(f"{root}/github-ts/.github/workflows/ci.yml"))["jobs"]
az = {j["job"]: j["steps"] for j in yaml.safe_load(open(f"{root}/azure-ts/azure-pipelines.yml"))["jobs"]}
def pick(steps, key, key2, prefix):
    return next(x[key] for x in steps if str(x.get(key2, "")).startswith(prefix))
def az_text(t):
    return t.replace("$(shardMax)", "${SHARD_MAX}").replace("$(shard)", "${SHARD}")
want = {
    "run":     ("Tests (", "Tests ("),
    "require": ("Require every planned shard report", "Require every planned shard report"),
    "count":   ("Require the merged test count", "Require the merged test count"),
    "merge":   ("Merge shard reports", "Merge shard reports"),
    "testcount": ("Test count", "Test count"),
    "diffcover": ("Changed-line coverage", "Changed-line coverage"),
}
for k, (g, a) in want.items():
    scope = "test" if k == "run" else "coverage"
    open(f"{out}/{k}-gh.sh", "w").write(pick(gh[scope]["steps"], "run", "name", g))
    open(f"{out}/{k}-az.sh", "w").write(az_text(pick(az[scope], "bash", "displayName", a)))
PY2
}
extract_scripts "$CI_DIR"

mkdir -p "$T/planbin"
cat > "$T/planbin/pnpm" <<'STUB'
#!/usr/bin/env bash
if [[ "$*" == *"vitest list"* ]]; then
  if [[ -n "${STUB_LIST:-}" ]]; then echo "$STUB_LIST"; exit 0; fi
  node -p 'JSON.stringify(Array.from({ length: Number(process.env.STUB_FILES) }, (_, i) => ({ file: "/p/t" + i + ".test.ts" })))'
else
  echo "$*" >> "$STUB_RUNLOG"
fi
STUB
chmod +x "$T/planbin/pnpm"
# run_case <host> <shard> <files> [list-override] -> "<rc> <plan-file> <vitest-run-args-or-none>"
run_case() {
  rm -rf "$T/rc" && mkdir -p "$T/rc"
  local rc=0 plan runlog="$T/rc.log"
  : > "$runlog"
  ( cd "$T/rc" && PATH="$T/planbin:$PATH" STUB_FILES="$3" STUB_LIST="${4:-}" STUB_RUNLOG="$runlog" SHARD="$2" SHARD_MAX=4 bash "$T/run-$1.sh" ) >/dev/null 2>&1 || rc=$?
  plan=$(cat "$T/rc/shard/plan-$2.txt" 2>/dev/null || echo none)
  echo "$rc|$plan|$(grep -o -- '--shard=[0-9/]*' "$runlog" || echo none)|$(grep -c vitest "$runlog" || true)"
}
for host in gh az; do
  for tuple in "1 1 1 1" "3 9 3 4" "4 9 4 4" "2 3 2 3" "1 2 1 2"; do
    read -r shard files _ count <<<"$tuple"
    got=$(run_case "$host" "$shard" "$files")
    [[ "$got" == "0|$shard $count $files|--shard=$shard/$count|1" ]] && ok "$host shard $shard of $files test files runs vitest once as --shard=$shard/$count" || bad "$host shard $shard of $files test files: $got"
  done
  got=$(run_case "$host" 3 2)
  [[ "$got" == "0|3 2 2|none|0" ]] && ok "$host shard above the plan is idle and runs no vitest" || bad "$host idle shard wrong: $got"
  for list in 0 "" abc "[]" "NaN"; do
    got=$(run_case "$host" 1 0 "$list")
    [[ "$got" == 1* && "$got" == *"|0" ]] && ok "$host shard fails closed when vitest lists '$list' test files" || bad "$host shard passed on list output '$list': $got"
  done
  got=$(run_case "$host" 1 0)
  [[ "$got" == 1* ]] && ok "$host shard fails when vitest resolves no test files" || bad "$host shard passed with zero test files: $got"
done

# mk_shards <dir> <count> <files> <tests-per-shard> — the layout the shard jobs upload and the coverage job downloads
mk_shards() {
  local d="$1" count="$2" files="$3" per="$4" i
  rm -rf "$d" && mkdir -p "$d/shard/blob" "$d/shard/counts" "$d/report"
  for i in 1 2 3 4; do echo "$i $count $files" > "$d/shard/plan-$i.txt"; done
  for i in $(seq 1 "$count"); do
    echo '[]' > "$d/shard/blob/shard-$i.json"
    node -e 'const [n, per, files, count] = process.argv.slice(1).map(Number); const per_shard = Math.ceil(files / count); process.stdout.write(JSON.stringify({ numTotalTests: per, testResults: Array.from({ length: per_shard }, () => ({})) }))' "$i" "$per" "$files" "$count" > "$d/shard/counts/shard-$i.json"
  done
}
req_case() { # req_case <host> <setup-fn-args...> -> exit code of the require step
  local rc=0
  ( cd "$T/rq" && SHARD_MAX=4 bash "$T/require-$1.sh" ) >/dev/null 2>&1 || rc=$?
  echo "$rc"
}
for host in gh az; do
  mk_shards "$T/rq" 2 4 5
  [[ "$(req_case "$host")" == 0 ]] && ok "$host require step passes with every planned shard report" || bad "$host require step failed with every planned shard report"
  mk_shards "$T/rq" 4 8 5
  [[ "$(req_case "$host")" == 0 ]] && ok "$host require step passes with four planned shards" || bad "$host require step failed with four planned shards"
  mk_shards "$T/rq" 2 4 5; rm "$T/rq/shard/blob/shard-2.json"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when a planned shard blob is missing" || bad "$host require step passed with a shard blob missing"
  mk_shards "$T/rq" 2 4 5; rm "$T/rq/shard/counts/shard-2.json"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when a planned shard count report is missing" || bad "$host require step passed with a shard count report missing"
  mk_shards "$T/rq" 2 4 5; rm "$T/rq/shard/plan-3.txt"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when a shard plan is missing" || bad "$host require step passed with a shard plan missing"
  mk_shards "$T/rq" 2 4 5; echo "4 3 4" > "$T/rq/shard/plan-4.txt"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when the shard plans disagree on the count" || bad "$host require step passed with disagreeing plans"
  mk_shards "$T/rq" 2 4 5; echo "4 2 9" > "$T/rq/shard/plan-4.txt"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when the shard plans disagree on the file count" || bad "$host require step passed with disagreeing file counts"
  mk_shards "$T/rq" 2 4 5; mv "$T/rq/shard/blob/shard-2.json" "$T/rq/shard/blob/decoy.json"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when a planned blob is replaced by a differently named file" || bad "$host require step passed with a decoy blob"
  mk_shards "$T/rq" 2 4 5; mv "$T/rq/shard/counts/shard-2.json" "$T/rq/shard/counts/decoy.json"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails when a planned count report is replaced by a differently named file" || bad "$host require step passed with a decoy count report"
  mk_shards "$T/rq" 2 4 5; echo '[]' > "$T/rq/shard/blob/shard-3.json"
  [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails on an unplanned extra report" || bad "$host require step passed with an extra report"
  for value in "" abc 1.5 -1 0 03 5 99999999999999999999 9223372036854775808; do
    mk_shards "$T/rq" 2 4 5
    for i in 1 2 3 4; do echo "$i $value 4" > "$T/rq/shard/plan-$i.txt"; done
    [[ "$(req_case "$host")" != 0 ]] && ok "$host require step fails on shard count '$value'" || bad "$host require step passed on shard count '$value'"
  done
done

# 2b. A TS project with no tests yet (the adoption state: scripts/lib.sh ts_no_tests and the recorded min_tests 1) passes
#     the shard steps and every coverage step, the test-count step included, without running vitest or diff-cover; a recorded
#     baseline above 1, a runner, a test:ci script or a test file is not that state and the shard step fails on zero test
#     files as before. Above a baseline of 1 the require step also refuses testless plans, so the coverage job stops there:
#     the merge, count and diffcover steps after it key on the plan file alone.
# testless_project <dir> <min_tests|none> <package.json>
testless_project() {
  rm -rf "$1" && mkdir -p "$1/scripts" "$1/.claude" "$1/shard"
  cp "$REPO_ROOT"/skills/scaffold/shared/template/scripts/{lib.sh,check-test-count.sh} "$1/scripts/"
  cp "$REPO_ROOT"/skills/scaffold/shared/template/.claude/{ci-gates.sh,gates.txt} "$1/.claude/"
  printf '{\n  "stack": "vite-react"\n}\n' > "$1/.claude/harness.json"
  printf '%s\n' "$3" > "$1/package.json"
  [[ "$2" == none ]] || printf '# baseline\nmin_tests %s\n' "$2" > "$1/.claude/test-count.txt"
  # A checkout with origin/main: the test-count gate reads history to tell a project that never had tests from one that lost them.
  git -C "$1" init -q && git -C "$1" add -A && git -C "$1" -c user.email=t@example.com -c user.name=t -c commit.gpgsign=false commit -qm one
  git -C "$1" update-ref refs/remotes/origin/main HEAD
}
# step_in <dir> <script> <shard> -> "<rc> <pnpm-and-pipx-calls>"
step_in() {
  local rc=0 runlog="$T/tl.log"
  : > "$runlog"
  ( cd "$1" && unset GITHUB_BASE_REF SYSTEM_PULLREQUEST_TARGETBRANCH SYSTEM_PULLREQUEST_TARGETBRANCHNAME && PATH="$T/planbin:$PATH" STUB_FILES=0 STUB_LIST="" STUB_RUNLOG="$runlog" SHARD="$3" SHARD_MAX=4 BASE_REF=main bash "$2" ) >/dev/null 2>&1 || rc=$?
  echo "$rc $(grep -c . "$runlog" || true)"
}
cp "$T/planbin/pnpm" "$T/planbin/pipx"
for host in gh az; do
  P="$T/tl"
  testless_project "$P" 1 '{"name":"a"}'
  got=""
  for i in 1 2 3 4; do got="$got$(step_in "$P" "$T/run-$host.sh" "$i")|$(cat "$P/shard/plan-$i.txt" 2>/dev/null || echo none);"; done
  [[ "$got" == "0 0|1 0 0;0 0|2 0 0;0 0|3 0 0;0 0|4 0 0;" ]] && ok "$host shards of a testless project pass without running vitest" || bad "$host testless shards: $got"
  for step in require merge count testcount diffcover; do
    got=$(step_in "$P" "$T/$step-$host.sh" 1)
    [[ "$got" == "0 0" ]] && ok "$host $step step passes on a testless project without running a tool" || bad "$host $step step on a testless project: $got"
  done
  for min in 2 5; do
    printf 'min_tests %s\n' "$min" > "$P/.claude/test-count.txt"
    got=$(step_in "$P" "$T/require-$host.sh" 1)
    [[ "$got" == "1 0" ]] && ok "$host require step refuses testless plans when the recorded baseline is $min" || bad "$host require step accepted testless plans over a baseline of $min: $got"
  done
  for case in '{"devDependencies":{"vitest":"1"}}|vitest dependency' '{"scripts":{"test:ci":"x"}}|test:ci script'; do
    IFS='|' read -r pkg label <<<"$case"
    testless_project "$P" 1 "$pkg"
    got=$(step_in "$P" "$T/testcount-$host.sh" 1)
    [[ "$got" != "0 "* && "$got" != *" 0" ]] && ok "$host testcount step runs the runner and fails without a report: $label" || bad "$host testcount step skipped ($label): $got"
  done
  for case in '2|{"name":"a"}|baseline of 2' '5|{"name":"a"}|baseline of 5' 'none|{"name":"a"}|no baseline file' '1|{"devDependencies":{"vitest":"1"}}|vitest dependency' '1|{"scripts":{"test:ci":"x"}}|test:ci script'; do
    IFS='|' read -r min pkg label <<<"$case"
    testless_project "$P" "$min" "$pkg"
    got=$(step_in "$P" "$T/run-$host.sh" 1)
    [[ "$got" == "1 0" && ! -e "$P/shard/plan-1.txt" ]] && ok "$host shard with zero test files fails: $label" || bad "$host shard with zero test files passed ($label): $got"
  done
  # tests, runner and test:ci removed together at a baseline of 1
  testless_project "$P" 1 '{"scripts":{"test:ci":"x"},"devDependencies":{"vitest":"1"}}'
  printf '{"name":"a"}\n' > "$P/package.json"
  got=$(step_in "$P" "$T/testcount-$host.sh" 1)
  [[ "$got" == "1 0" ]] && ok "$host testcount step fails when the tests, runner and test:ci are removed" || bad "$host testcount step passed a removed suite: $got"
  testless_project "$P" 1 '{"name":"a"}'
  : > "$P/a.test.ts"
  got=$(step_in "$P" "$T/run-$host.sh" 1)
  [[ "$got" == "1 0" ]] && ok "$host shard with a test file that vitest does not list fails" || bad "$host shard passed with an unlisted test file: $got"
done

# merge_case <host> <merged-total> <merged-failed> <success> <shard-tests> <planned-files> — shards 1 and 2 each ran <shard-tests>
# tests over half of the 4 test files unless the planned file count says otherwise
merge_case() {
  mk_shards "$T/mg" 2 4 "$5"
  if [[ -n "${6:-}" ]]; then for i in 1 2 3 4; do echo "$i 2 $6" > "$T/mg/shard/plan-$i.txt"; done; fi
  printf '{"numTotalTests":%s,"numFailedTests":%s,"success":%s}' "$2" "$3" "$4" > "$T/mg/report/merged.json"
  local rc=0
  ( cd "$T/mg" && bash "$T/count-$1.sh" ) >/dev/null 2>&1 || rc=$?
  echo "$rc"
}
for host in gh az; do
  [[ "$(merge_case "$host" 10 0 true 5)" == 0 ]] && ok "$host count step passes when merged equals the sum of the shards and every file ran" || bad "$host count step failed on equal counts"
  [[ "$(merge_case "$host" 9 0 true 5)" != 0 ]] && ok "$host count step fails when a test is lost in the merge" || bad "$host count step passed with 9 of 10 tests"
  [[ "$(merge_case "$host" 11 0 true 5)" != 0 ]] && ok "$host count step fails when the merge holds more tests than the shards ran" || bad "$host count step passed with 11 of 10 tests"
  [[ "$(merge_case "$host" 10 1 true 5)" != 0 ]] && ok "$host count step fails on a failed test" || bad "$host count step passed with a failed test"
  [[ "$(merge_case "$host" 0 0 true 0)" != 0 ]] && ok "$host count step fails on zero tests" || bad "$host count step passed with zero tests"
  [[ "$(merge_case "$host" 10 0 false 5)" != 0 ]] && ok "$host count step fails when the merged report says success is false" || bad "$host count step passed with success: false"
  [[ "$(merge_case "$host" 10 0 true 5 6)" != 0 ]] && ok "$host count step fails when a test file is in no shard (6 planned, 4 ran)" || bad "$host count step passed with a test file dropped from the shards"
done
if grep -q 'SHARD_MAX: "4"' "$CI_DIR/github-ts/.github/workflows/ci.yml" && grep -q 'shardMax: 4' "$CI_DIR/azure-ts/azure-pipelines.yml"; then ok "both TS templates cap the shards at four"; else bad "a TS template does not cap the shards at four"; fi
if grep -rq -- ' -n auto' "$CI_DIR/github-py" "$CI_DIR/azure-py"; then bad "a Python CI template runs pytest with xdist"; else ok "Python CI templates run pytest serially"; fi

# 5. static guards over all four templates
cat > "$T/static.py" <<'PY'
import re, sys
try:
    import yaml
except ImportError:
    sys.exit("PyYAML is required by the job-condition guard: pip install pyyaml==6.0.3")
root = sys.argv[1]
files = {
    "github-ts": "github-ts/.github/workflows/ci.yml",
    "azure-ts": "azure-ts/azure-pipelines.yml",
    "github-py": "github-py/.github/workflows/ci.yml",
    "azure-py": "azure-py/azure-pipelines.yml",
}
GUARD = re.compile(r"\|\|\s*(true|:)|continue-on-error|condition:|succeededOrFailed\(|\balways\(\)|\bcancelled\(\)|\bfailure\(\)")
errors = []
def step_bounds(lines, n):
    start = n
    while start > 0 and not re.match(r"^\s*- ", lines[start]):
        start -= 1
    indent = len(lines[start]) - len(lines[start].lstrip())
    end = n + 1
    while end < len(lines) and not (re.match(r"^\s*- ", lines[end]) and len(lines[end]) - len(lines[end].lstrip()) <= indent) and not re.match(r"^\s{0,2}\S", lines[end]):
        end += 1
    return start, end
# Only the PR-only gates may carry a job- or stage-level if/condition, and only this exact one: the gates themselves
# skip off-PR runs, so any other if/condition on a job or stage could silently switch a gate off. The templates are
# parsed with PyYAML and walked structurally, so quoting, spacing, indent, flow style and anchors cannot hide a key.
PR_ONLY_JOBS = {"changelog", "workarounds", "comment-hygiene", "gate-ratchet", "dependency-review"}
PR_ONLY_IF = "github.event_name == 'pull_request'"
# Every step of every job must always run and fail the job: no if/condition/enabled/continue-on-error/continueOnError and
# no non-positive timeout. Allowlist keyed by (template, job, step name, or its exact uses/task/script first line when
# unnamed); the value is the exact key/value allowed, nothing is matched by pattern or prefix.
STEP_NEUTRALISERS = ("if", "condition", "enabled", "continue-on-error", "continueOnError")
STEP_ALLOWLIST = {}
# The one job-level `if: always()` allowed: the join job that fails when a job it needs did not succeed. Without it a failed
# need would skip the join, and a skipped required check reads as passed. The join job holds one step that fails on any
# result that is not success (checked below), and the line check below lets this one exact line through.
JOIN_JOBS = {("github-py", "quality")}
JOIN_IF = "always()"
JOIN_STEP_RUN = ('set -euo pipefail\nif [ -z "$RESULTS" ]; then echo "::error::no job results to check"; exit 1; fi\nfor r in $RESULTS; do\n  if [ "$r" != success ]; then echo "::error::a required job did not succeed: $RESULTS"; exit 1; fi\ndone\n')
# Jobs that install the unhashed dev tools but run none of the pre-install gates: no gate step shares the job, so the install cannot rewrite one. They still need the duplication gate first when they run it.
LICENCE_SCAN_ELSEWHERE = {("github-py", "tests"), ("azure-py", "tests")}
ONCE_CHECK = re.compile(r"ci-gates\.sh [a-z]+|check-licences\.sh|check-docs\.sh|gate-baselined\.sh (?:lint|types)|pytest|jscpd@|verify-harness\.sh(?!\x22)")
ISOLATED_DEV_JOBS = {("github-py", "lint"), ("github-py", "tests"), ("azure-py", "lint"), ("azure-py", "tests")}
GATES_INCLUDE = "azure-pipelines/protostar-gates.yml"
class MergeKeyError(yaml.YAMLError):
    pass
class UniqueKeyLoader(yaml.SafeLoader):
    def construct_mapping(self, node, deep=False):
        if any(k.tag == "tag:yaml.org,2002:merge" for k, _ in node.value):
            raise MergeKeyError("YAML merge keys are not allowed in CI templates")
        keys = [self.construct_object(k, deep=True) for k, _ in node.value]
        dupes = sorted({str(k) for k in keys if keys.count(k) > 1})
        if dupes:
            raise yaml.constructor.ConstructorError(None, None, "duplicate key " + ", ".join(dupes), node.start_mark)
        return super().construct_mapping(node, deep)
def condition_errors(rel, doc, tmpl):
    def step_ident(step):
        for key in ("name", "displayName"):
            if isinstance(step.get(key), str):
                return step[key]
        for key in ("uses", "task", "script", "bash", "run", "template"):
            if isinstance(step.get(key), str):
                return step[key].split("\n")[0]
        return "?"
    cmd_seen = {}
    def check_steps(job, steps):
        if steps is None:
            return
        if not isinstance(steps, list):
            errors.append(f"{rel}: job {job} steps is not a list the step guard can read")
            return
        seen_steps = []
        for step in steps:
            if not isinstance(step, dict):
                errors.append(f"{rel}: job {job} has a step that is not a mapping the step guard can read")
                continue
            ident = step_ident(step)
            if "template" in step and step["template"] != GATES_INCLUDE:
                errors.append(f"{rel}: job {job} step includes template {step['template']}; only {GATES_INCLUDE} is checked")
            allowed = STEP_ALLOWLIST.get((tmpl, job, ident), {})
            for key in STEP_NEUTRALISERS:
                if key in step and not (key in allowed and step[key] == allowed[key]):
                    errors.append(f"{rel}: job {job} step {ident} has {key}: {step[key]}")
            run = step.get("run")
            if tmpl.startswith("github") and isinstance(run, str) and re.search(r"(?<!\|)\|(?!\|)", run) and "pipefail" not in run and step.get("shell") != "bash":
                errors.append(f"{rel}: job {job} step {ident} pipes without pipefail, so a failing gate on the left of the pipe exits 0 (GitHub's default shell is bash -e); start the run with set -euo pipefail")
            script = next((step[k] for k in ("run", "bash", "script") if isinstance(step.get(k), str)), "")
            for text in script.split("\n"):
                if text.lstrip().startswith("#"):
                    continue
                # Every python call in a step runs isolated (-I): the project folder is not on sys.path, so a root venv.py or pip/__init__.py cannot stand in for the module. pytest runs the project's own tests and is the one exception.
                # A pip, pip3, pip3.N, pipx or uv pip, with or without a path, quotes or $(pwd) in front, cannot take -I: use python -I -m pip. pipx run is the one exception, and only for an exact pin (name==version) because it installs into its own isolated environment.
                # A command word is any token whose base name, after quotes, a path prefix and shell punctuation are stripped, is python, python3, python3.N, pip, pip3 or pip3.N.
                words = re.findall(r"[^\s;&|()\"'`]+", text)
                for pos, word in enumerate(words):
                    base = word.rsplit("/", 1)[-1]
                    rest = words[pos + 1:]
                    before = words[pos - 1] if pos else ""
                    if re.fullmatch(r"python3?(\.[0-9]+)?", base):
                        if before == "--python" and base == "python" and word == ".venv/bin/python" and "uv" in words[:pos]:
                            pass
                        elif rest[:1] != ["-I"] and rest[:2] != ["-m", "pytest"]:
                            errors.append(f"{rel}: job {job} step {ident} runs {word} without -I, so a root venv.py or pip/__init__.py in the project can run in place of the module")
                    elif re.fullmatch(r"pip(3(\.[0-9]+)?)?", base) and before == "--no-config" and pos > 1 and words[pos - 2] == "uv" and rest[:3] == ["install", "--python", ".venv/bin/python"]:
                        pass
                    elif re.fullmatch(r"pip(3(\.[0-9]+)?)?", base) and before != "-m":
                        name = "uv pip" if before == "uv" else word
                        errors.append(f"{rel}: job {job} step {ident} runs bare {name}, which cannot run isolated: use python -I -m pip (pipx run only with an exact == pin)")
                    elif base == "pipx":
                        if not (rest[:1] == ["run"] and len(rest) > 1 and re.search(r"==\S", rest[1])):
                            errors.append(f"{rel}: job {job} step {ident} runs bare {word}, which cannot run isolated: use python -I -m pip (pipx run only with an exact == pin)")
            seen_steps.append(script + " " + str(step.get("template", "")))
            if tmpl in ("github-py", "azure-py"):
                for cmd_line in script.splitlines():
                    found = None if cmd_line.strip().startswith("#") else ONCE_CHECK.search(cmd_line)
                    if found:
                        if found.group(0) in cmd_seen:
                            errors.append(f"{rel}: job {job} runs {found.group(0)!r} a second time (first in job {cmd_seen[found.group(0)]}); every check runs exactly once per pipeline")
                        cmd_seen.setdefault(found.group(0), job)
            if "requirements-dev.txt" in script and "pip install" in script:
                scans = "LICENCES_SCOPE=all" in script and "scripts/check-licences.sh" in script
                if (tmpl, job) in LICENCE_SCAN_ELSEWHERE:
                    if scans:
                        errors.append(f"{rel}: job {job} step {ident} runs the licence scan the lint job already runs; the scan belongs in exactly one job")
                elif not scans:
                    errors.append(f"{rel}: job {job} step {ident} installs the dev tools without a licence check over everything installed (LICENCES_SCOPE=all bash scripts/check-licences.sh)")
                before = " ".join(seen_steps[:-1])
                isolated = (tmpl, job) in ISOLATED_DEV_JOBS
                if isolated:
                    for other in seen_steps[:-1]:
                        if "ci-gates.sh" in other and "ci-gates.sh testcount" not in other and "ci-gates.sh diffcover" not in other and "ci-gates.sh importlinter" not in other and "ci-gates.sh deadcode" not in other:
                            errors.append(f"{rel}: job {job} installs the dev tools after a gate that belongs in the gates job: {other.splitlines()[0]}")
                if not isolated and not (("ci-gates.sh licences" in before and "ci-gates.sh sbom" in before) or GATES_INCLUDE in before):
                    errors.append(f"{rel}: job {job} step {ident} installs the unhashed dev requirements before the licence and SBOM gates have read the hash-pinned environment")
                # Every gate that does not need the dev tools runs before the unhashed install, which can run code (setup.py, a build backend, a .pth file) and rewrite scripts/ and .claude/ci-gates.sh.
                for gate in ("secrets", "changesize", "duptests", "exclusions", "bundle", "smoke"):
                    if not isolated and f"ci-gates.sh {gate}" not in before and GATES_INCLUDE not in before:
                        errors.append(f"{rel}: job {job} step {ident} installs the unhashed dev requirements before the {gate} gate, so the install can rewrite the gate or its inputs")
                if "jscpd" not in before and (tmpl, job) not in {("github-py", "tests"), ("azure-py", "tests")}:
                    errors.append(f"{rel}: job {job} step {ident} installs the unhashed dev requirements before the duplication gate, which does not need the dev tools")
            for key in ("timeout-minutes", "timeoutInMinutes"):
                if key in step and not (isinstance(step[key], int) and not isinstance(step[key], bool) and step[key] > 0):
                    errors.append(f"{rel}: job {job} step {ident} has {key}: {step[key]}")
    def check(kind, name, node, allowed):
        if not isinstance(node, dict):
            errors.append(f"{rel}: {kind} {name} is not a mapping the job-condition guard can read")
            return
        for key in ("if", "condition"):
            if key in node and not (allowed and key == "if" and node[key] == PR_ONLY_IF) and not ((tmpl, name) in JOIN_JOBS and key == "if" and node[key] == JOIN_IF):
                errors.append(f"{rel}: {kind} {name} has a run condition: {key}: {node[key]}")
        for key in ("continue-on-error", "continueOnError"):
            if key in node:
                errors.append(f"{rel}: {kind} {name} has {key}: {node[key]}")
        if kind == "job":
            check_steps(name, node.get("steps"))
    count = [0]
    def azure_jobs(owner, jobs):
        if isinstance(jobs, list):
            count[0] += len(jobs)
        if not isinstance(jobs, list):
            errors.append(f"{rel}: {owner} jobs is not a list the job-condition guard can read")
            return
        for entry in jobs:
            name = entry.get("job") or entry.get("deployment") or entry.get("template") if isinstance(entry, dict) else None
            check("job", name or "?", entry, False)
    if not isinstance(doc, dict):
        errors.append(f"{rel}: not a YAML mapping the job-condition guard can read")
        return
    seen = False
    if "steps" in doc:
        seen = True
        count[0] += 1
        check_steps("(top-level)", doc["steps"])
    jobs = doc.get("jobs")
    if isinstance(jobs, dict):
        seen = True
        count[0] += len(jobs)
        for name, node in jobs.items():
            check("job", name, node, name in PR_ONLY_JOBS)
    elif jobs is not None:
        seen = True
        azure_jobs("top-level", jobs)
    stages = doc.get("stages")
    if stages is not None:
        seen = True
        if not isinstance(stages, list):
            errors.append(f"{rel}: stages is not a list the job-condition guard can read")
        else:
            for stage in stages:
                check("stage", stage.get("stage", "?") if isinstance(stage, dict) else "?", stage, False)
                if isinstance(stage, dict) and "jobs" in stage:
                    azure_jobs("stage " + str(stage.get("stage", "?")), stage["jobs"])
    if not seen:
        errors.append(f"{rel}: no jobs or stages the job-condition guard can read")
    elif count[0] == 0:
        errors.append(f"{rel}: the template yields zero jobs, so the job-condition guard has nothing to check")
def gate_include_errors(rel, doc):
    steps = doc.get("steps") if isinstance(doc, dict) else None
    if not isinstance(steps, list) or not steps:
        errors.append(f"{rel}: expected a non-empty top-level steps list")
        return
    for step in steps:
        name = step.get("displayName", "?") if isinstance(step, dict) else "?"
        if not isinstance(step, dict):
            errors.append(f"{rel}: step {name} is not a mapping the gate guard can read")
            continue
        for key in ("condition", "enabled", "continueOnError", "if"):
            if key in step:
                errors.append(f"{rel}: gate step {name} has {key}: {step[key]}; every step in the gates include must always run and fail the job")
# Required-gate manifest, one entry per template: for each required gate the job it lives in and the exact `run`/`bash`/
# `uses`/`task`/`template` value of its step (compared on the parsed value, trailing whitespace trimmed), plus the exact
# needs/dependsOn edges of every job. A missing step, a changed command, a step in the wrong job, an unlisted job or a
# missing edge fails and names the gate. Exact text also rules out `set +e`, `exit 0` and `|| true` in a gate command.
# The github and azure variants differ only where the platform differs (task vs uses, $(var) vs ${VAR}), each recorded.
# Exact step scripts of the shard, require and count steps (the behaviour tests in section 2 run the shipped scripts).
GH_TEST = r'''set -euo pipefail
mkdir -p shard/blob shard/counts
# No tests yet: ts_no_tests matches and the recorded min_tests is 1.
testless() {
  [ "$(awk '$1 == "min_tests" { print $2 }' .claude/test-count.txt)" = 1 ] && [ -f scripts/lib.sh ] && bash -c '. scripts/lib.sh && ts_no_tests .'
}
if testless; then
  echo "NOTE no tests yet: this shard has nothing to run."
  echo "$SHARD 0 0" > "shard/plan-$SHARD.txt"
  exit 0
fi
files=$(pnpm exec vitest list --filesOnly --json | node -p 'JSON.parse(require("node:fs").readFileSync(0, "utf8")).length')
case "$files" in
  ''|*[!0-9]*|0*)
    echo "vitest resolved no test files: '$files'" >&2
    exit 1
    ;;
esac
count=$(( files < SHARD_MAX ? files : SHARD_MAX ))
echo "$SHARD $count $files" > "shard/plan-$SHARD.txt"
if [ "$SHARD" -gt "$count" ]; then
  echo "shard $SHARD has nothing to run: $files test files give $count shards"
  exit 0
fi
pnpm exec vitest run --coverage --coverage.thresholds.lines=0 --coverage.thresholds.branches=0 --reporter=default --reporter=blob --reporter=json --outputFile.blob="shard/blob/shard-$SHARD.json" --outputFile.json="shard/counts/shard-$SHARD.json" --shard="$SHARD/$count"
'''
AZ_TEST = r'''set -euo pipefail
mkdir -p shard/blob shard/counts
# No tests yet: ts_no_tests matches and the recorded min_tests is 1.
testless() {
  [ "$(awk '$1 == "min_tests" { print $2 }' .claude/test-count.txt)" = 1 ] && [ -f scripts/lib.sh ] && bash -c '. scripts/lib.sh && ts_no_tests .'
}
if testless; then
  echo "NOTE no tests yet: this shard has nothing to run."
  echo "$(shard) 0 0" > "shard/plan-$(shard).txt"
  exit 0
fi
files=$(pnpm exec vitest list --filesOnly --json | node -p 'JSON.parse(require("node:fs").readFileSync(0, "utf8")).length')
case "$files" in
  ''|*[!0-9]*|0*)
    echo "vitest resolved no test files: '$files'" >&2
    exit 1
    ;;
esac
# shellcheck disable=SC2004
count=$(( files < $(shardMax) ? files : $(shardMax) ))
echo "$(shard) $count $files" > "shard/plan-$(shard).txt"
if [ "$(shard)" -gt "$count" ]; then
  echo "shard $(shard) has nothing to run: $files test files give $count shards"
  exit 0
fi
pnpm exec vitest run --coverage --coverage.thresholds.lines=0 --coverage.thresholds.branches=0 --reporter=default --reporter=blob --reporter=json --outputFile.blob="shard/blob/shard-$(shard).json" --outputFile.json="shard/counts/shard-$(shard).json" --shard="$(shard)/$count"
'''
GH_REQUIRE = r'''set -euo pipefail
for i in $(seq 1 "$SHARD_MAX"); do
  if [ ! -f "shard/plan-$i.txt" ]; then
    echo "no plan from shard $i" >&2
    exit 1
  fi
done
read -r _ count files < shard/plan-1.txt
for i in $(seq 1 "$SHARD_MAX"); do
  read -r _ c f < "shard/plan-$i.txt"
  if [ "$c $f" != "$count $files" ]; then
    echo "shard $i planned $c shards and $f files, shard 1 planned $count and $files" >&2
    exit 1
  fi
done
# No tests yet: ts_no_tests matches and the recorded min_tests is 1.
testless() {
  [ "$(awk '$1 == "min_tests" { print $2 }' .claude/test-count.txt)" = 1 ] && [ -f scripts/lib.sh ] && bash -c '. scripts/lib.sh && ts_no_tests .'
}
if [ "$count $files" = "0 0" ] && testless; then
  echo "NOTE no tests yet: no shard reports to check, skipped."
  exit 0
fi
case "$count" in
  ''|*[!0-9]*|0*|??????????*)
    echo "invalid shard count: '$count'" >&2
    exit 1
    ;;
esac
if [ "$count" -gt "$SHARD_MAX" ]; then
  echo "shard count $count is above SHARD_MAX $SHARD_MAX" >&2
  exit 1
fi
for i in $(seq 1 "$count"); do
  if [ ! -f "shard/blob/shard-$i.json" ]; then
    echo "shard $i is planned but its blob report is missing" >&2
    exit 1
  fi
  if [ ! -f "shard/counts/shard-$i.json" ]; then
    echo "shard $i is planned but its count report is missing" >&2
    exit 1
  fi
done
found=$(find shard/blob shard/counts -name "*.json" | wc -l | tr -d ' ')
if [ "$found" != "$((count * 2))" ]; then
  echo "expected $count blob and $count count reports, found $found files" >&2
  exit 1
fi
'''
AZ_REQUIRE = r'''set -euo pipefail
for i in $(seq 1 "$(shardMax)"); do
  if [ ! -f "shard/plan-$i.txt" ]; then
    echo "no plan from shard $i" >&2
    exit 1
  fi
done
read -r _ count files < shard/plan-1.txt
for i in $(seq 1 "$(shardMax)"); do
  read -r _ c f < "shard/plan-$i.txt"
  if [ "$c $f" != "$count $files" ]; then
    echo "shard $i planned $c shards and $f files, shard 1 planned $count and $files" >&2
    exit 1
  fi
done
# No tests yet: ts_no_tests matches and the recorded min_tests is 1.
testless() {
  [ "$(awk '$1 == "min_tests" { print $2 }' .claude/test-count.txt)" = 1 ] && [ -f scripts/lib.sh ] && bash -c '. scripts/lib.sh && ts_no_tests .'
}
if [ "$count $files" = "0 0" ] && testless; then
  echo "NOTE no tests yet: no shard reports to check, skipped."
  exit 0
fi
case "$count" in
  ''|*[!0-9]*|0*|??????????*)
    echo "invalid shard count: '$count'" >&2
    exit 1
    ;;
esac
if [ "$count" -gt "$(shardMax)" ]; then
  echo "shard count $count is above shardMax $(shardMax)" >&2
  exit 1
fi
for i in $(seq 1 "$count"); do
  if [ ! -f "shard/blob/shard-$i.json" ]; then
    echo "shard $i is planned but its blob report is missing" >&2
    exit 1
  fi
  if [ ! -f "shard/counts/shard-$i.json" ]; then
    echo "shard $i is planned but its count report is missing" >&2
    exit 1
  fi
done
found=$(find shard/blob shard/counts -name "*.json" | wc -l | tr -d ' ')
if [ "$found" != "$((count * 2))" ]; then
  echo "expected $count blob and $count count reports, found $found files" >&2
  exit 1
fi
'''
COUNT_CHECK = r'''set -euo pipefail
if [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to count, skipped."; exit 0; fi
node -e '
const fs = require("node:fs");
const read = (f) => JSON.parse(fs.readFileSync(f, "utf8"));
const merged = read("report/merged.json");
let tests = 0;
let files = 0;
for (const f of fs.readdirSync("shard/counts")) {
  const r = read("shard/counts/" + f);
  tests += r.numTotalTests;
  files += r.testResults.length;
}
const planned = Number(fs.readFileSync("shard/plan-1.txt", "utf8").split(" ")[2]);
console.log("merged " + merged.numTotalTests + ", shards " + tests + ", files in shards " + files + ", test files " + planned + ", failed " + merged.numFailedTests);
const ok = merged.numTotalTests === tests && tests > 0 && files === planned && merged.numFailedTests === 0 && merged.success === true;
process.exit(ok ? 0 : 1);
'
'''
AZ_COLLECT = r'''set -euo pipefail
# No artifact name, so the task puts each artifact in its own subfolder: <path>/<artifact>/{plan-N.txt,blob,counts}.
mkdir -p shard
cp -R "$(Pipeline.Workspace)"/shards/*/. shard/
'''
# The py gates job sets up the frontend folder for the bundle gate; the two hosts differ in the base branch name and the variable export.
GH_FRONT = ('set -euo pipefail\n'
"# The bundle gate measures a frontend folder only when BUNDLE_DIR names it: the bundle-size entry recorded at adoption does. The base branch's entry still counts when this change drops it.\n"
'f=.claude/gate-baseline.txt\n'
'base="origin/${BASE_REF:-main}"\n'
'folders() { awk -F\'\\t\' \'$1 == "bundle-size" { print $2 }\' | sort -u; }\n'
'if [ -n "${BASE_REF:-}" ] && ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then echo "::error::$base not found; check out with fetch-depth: 0"; exit 1; fi\n'
'dir="" from_base=0\n'
'if [ -f "$f" ]; then dir=$(folders < "$f"); fi\n'
'if [ -z "$dir" ] && git cat-file -e "$base:$f" 2>/dev/null; then dir=$(git show "$base:$f" | folders); from_base=1; fi\n'
'if [ -z "$dir" ]; then echo "No bundle-size entry: no frontend folder to set up."; exit 0; fi\n'
'if [ "$from_base" = 1 ] && [ ! -e "$dir" ]; then echo "The folder $dir was removed: no frontend folder to set up."; exit 0; fi\n'
'if [[ $dir =~ ^(\\.|[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*)*)$ ]] && [ ! -L "$dir" ] && [ -f "$dir/package.json" ]; then :; else echo "::error::the bundle-size entry in $f must name one frontend folder inside the repository that holds a package.json, got: $dir"; exit 1; fi\n'
'pm=$(cd "$dir" && node -p \'String(require("./package.json").packageManager).split("+")[0]\')\n'
'if ! [[ $pm =~ ^pnpm@[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then echo "::error::$dir/package.json needs an exact packageManager (pnpm@x.y.z) so CI can install it for the bundle gate"; exit 1; fi\n'
'npm install -g "$pm"\n'
'cd "$dir"\n'
'pnpm install --frozen-lockfile\n'
'echo "BUNDLE_DIR=$dir" >> "$GITHUB_ENV"\n')
AZ_FRONT = ('set -euo pipefail\n'
"# The bundle gate measures a frontend folder only when BUNDLE_DIR names it: the bundle-size entry recorded at adoption does. The base branch's entry still counts when this change drops it.\n"
'f=.claude/gate-baseline.txt\n'
'branch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n'
'branch="${branch#refs/heads/}"\n'
'base="origin/${branch:-main}"\n'
'folders() { awk -F\'\\t\' \'$1 == "bundle-size" { print $2 }\' | sort -u; }\n'
'if [ -n "$branch" ] && ! git rev-parse --verify --quiet "$base^{commit}" >/dev/null; then echo "##vso[task.logissue type=error]$base not found; check out with fetchDepth: 0"; exit 1; fi\n'
'dir="" from_base=0\n'
'if [ -f "$f" ]; then dir=$(folders < "$f"); fi\n'
'if [ -z "$dir" ] && git cat-file -e "$base:$f" 2>/dev/null; then dir=$(git show "$base:$f" | folders); from_base=1; fi\n'
'if [ -z "$dir" ]; then echo "No bundle-size entry: no frontend folder to set up."; exit 0; fi\n'
'if [ "$from_base" = 1 ] && [ ! -e "$dir" ]; then echo "The folder $dir was removed: no frontend folder to set up."; exit 0; fi\n'
'if [[ $dir =~ ^(\\.|[A-Za-z0-9_][A-Za-z0-9._-]*(/[A-Za-z0-9_][A-Za-z0-9._-]*)*)$ ]] && [ ! -L "$dir" ] && [ -f "$dir/package.json" ]; then :; else echo "##vso[task.logissue type=error]the bundle-size entry in $f must name one frontend folder inside the repository that holds a package.json, got: $dir"; exit 1; fi\n'
'pm=$(cd "$dir" && node -p \'String(require("./package.json").packageManager).split("+")[0]\')\n'
'if ! [[ $pm =~ ^pnpm@[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then echo "##vso[task.logissue type=error]$dir/package.json needs an exact packageManager (pnpm@x.y.z) so CI can install it for the bundle gate"; exit 1; fi\n'
'npm install -g "$pm"\n'
'cd "$dir"\n'
'pnpm install --frozen-lockfile\n'
'echo "##vso[task.setvariable variable=BUNDLE_DIR]$dir"\n')

MANIFEST = {'github-ts': {'file': 'github-ts/.github/workflows/ci.yml',
               'needs': {'quality': [],
                         'test': [],
                         'coverage': ['test'],
                         'changelog': [],
                         'comment-hygiene': [], 'workarounds': [], 'gate-ratchet': [],
                         'dependency-review': []},
               'gates': [('dependency audit', 'quality', 'run', 'bash .claude/ci-gates.sh deps'),
                         ('harness integrity', 'quality', 'run', 'bash .claude/verify-harness.sh'),
                         ('docs check', 'quality', 'run', 'bash scripts/check-docs.sh'),
                         ('test budget', 'quality', 'run', 'bash .claude/ci-gates.sh testbudget'),
                         ('supplychain', 'quality', 'run', 'bash .claude/ci-gates.sh supplychain'),
                         ('workflows', 'quality', 'run', 'bash .claude/ci-gates.sh workflows'),
                         ('envexample', 'quality', 'run', 'bash .claude/ci-gates.sh envexample'),
                         ('dockerfile', 'quality', 'run', 'bash .claude/ci-gates.sh dockerfile'),
                         ('licences', 'quality', 'run', 'bash .claude/ci-gates.sh licences'),
                         ('sbom', 'quality', 'run', 'bash .claude/ci-gates.sh sbom'),
                         ('format, lint and typecheck', 'quality', 'run', 'pnpm run check'),
                         ('jscpd', 'quality', 'run', 'bash scripts/check-shared-gates.sh duplication'),
                         ('secret scan', 'quality', 'run', 'bash .claude/ci-gates.sh secrets "$BASE_REF"'),
                         ('change size', 'quality', 'run', 'bash .claude/ci-gates.sh changesize "$BASE_REF"'),
                         ('red on base', 'quality', 'run', 'bash .claude/ci-gates.sh redonbase "$BASE_REF"'),
                         ('duplicate tests', 'quality', 'run', 'bash .claude/ci-gates.sh duptests'),
                         ('exclude reasons', 'quality', 'run', 'bash .claude/ci-gates.sh exclusions'),
                         ('contract build', 'quality', 'run',
                           'set -euo pipefail\nif [ -f nest-cli.json ]; then bash scripts/smoke.sh --build-only; fi\n'),
                         ('api contract', 'quality', 'run', 'bash .claude/ci-gates.sh contract "$BASE_REF"'),
                         ('bundle size', 'quality', 'run', 'bash .claude/ci-gates.sh bundle'),
                         ('dead code', 'quality', 'run', 'bash .claude/ci-gates.sh deadcode'),
                         ('smoke', 'quality', 'run', 'bash .claude/ci-gates.sh smoke'),
                         ('tests', 'test', 'run', GH_TEST),
                         ('shard upload', 'test', 'uses', 'actions/upload-artifact@cf430e030ddbb5b0abf93d22962f4752f3646cd9'),
                         ('shard download', 'coverage', 'uses', 'actions/download-artifact@9000827ccba6bdab643e8b6fd33ac0654aef8333'),
                         ('shard require', 'coverage', 'run', GH_REQUIRE),
                         ('coverage merge',
                          'coverage',
                          'run',
                          'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to merge, skipped."; exit 0; fi\npnpm exec vitest run --merge-reports=shard/blob --coverage --reporter=json --outputFile.json=report/merged.json\n'),
                         ('test count equality', 'coverage', 'run', COUNT_CHECK),
                         ('changed-line coverage', 'coverage', 'run', 'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to cover, skipped."; exit 0; fi\nbash .claude/ci-gates.sh diffcover "$BASE_REF"\n'),
                         ('changelog check', 'changelog', 'run', 'bash .claude/ci-gates.sh changelog "$BASE_REF"'),
                         ('comment check', 'comment-hygiene', 'run', 'bash .claude/ci-gates.sh comments "$BASE_REF"'),
                         ('workarounds check', 'workarounds', 'run', 'bash .claude/ci-gates.sh workarounds "$BASE_REF"'),
                         ('harness base check',
                          'gate-ratchet',
                          'run',
                          'set -euo pipefail\n'
                          'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                          'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                          'tmp=$(mktemp "$RUNNER_TEMP/verify-harness.XXXXXX")\n'
                          'trap \'rm -f "$tmp"\' EXIT\n'
                          'if git show "$mbase:.claude/verify-harness.sh" > "$tmp" 2>/dev/null && grep -q \'verify-harness --base:\' "$tmp"; then bash "$tmp" --base "origin/$BASE_REF"; else echo "::notice::the base branch predates the harness base check; the first harness refresh adds it"; fi\n'),
                         ('gate ratchet',
                          'gate-ratchet',
                          'run',
                          'set -euo pipefail\n'
                          'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                          'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                          'tmp=$(mktemp "$RUNNER_TEMP/ci-gates.XXXXXX")\n'
                          'own=$(mktemp "$RUNNER_TEMP/ci-gates-pr.XXXXXX")\n'
                          'trap \'rm -f "$tmp" "$own"\' EXIT\n'
                          'if git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then\n'
                          '  git show "$mbase:.claude/ci-gates.sh" > "$tmp"\n'
                          '  if grep -qE \'^[[:space:]]*([a-z-]+\\|)*ratchet[)|]\' "$tmp"; then\n'
                          '    # The PR\'s own file is put back afterwards, so nothing later runs the base copy.\n'
                          '    if [ -f .claude/ci-gates.sh ]; then cp .claude/ci-gates.sh "$own"; trap \'cp "$own" .claude/ci-gates.sh; rm -f "$tmp" "$own"\' EXIT; else trap \'rm -f .claude/ci-gates.sh "$tmp" "$own"\' EXIT; fi\n'
                          '    cp "$tmp" .claude/ci-gates.sh\n'
                          '  else echo "::notice::the base branch predates the gate ratchet; the PR\'s own ci-gates.sh runs it"; fi\n'
                          'fi\n'
                          'bash .claude/ci-gates.sh ratchet "$BASE_REF"\n'),
                         ('dependency review at high',
                          'dependency-review',
                          'uses',
                          'actions/dependency-review-action@a1d282b36b6f3519aa1f3fc636f609c47dddb294')]},
 'github-py': {'file': 'github-py/.github/workflows/ci.yml',
               'needs': {'gates': [], 'lint': [], 'tests': [], 'quality': ['gates', 'lint', 'tests'], 'changelog': [], 'comment-hygiene': [], 'workarounds': [], 'gate-ratchet': [], 'dependency-review': []},
               'gates': [('dependency audit', 'gates', 'run', 'bash .claude/ci-gates.sh deps'),
                         ('harness integrity', 'gates', 'run', 'bash .claude/verify-harness.sh'),
                         ('docs check', 'gates', 'run', 'bash scripts/check-docs.sh'),
                         ('test budget', 'gates', 'run', 'bash .claude/ci-gates.sh testbudget'),
                         ('supplychain', 'gates', 'run', 'bash .claude/ci-gates.sh supplychain'),
                         ('workflows', 'gates', 'run', 'bash .claude/ci-gates.sh workflows'),
                         ('envexample', 'gates', 'run', 'bash .claude/ci-gates.sh envexample'),
                         ('dockerfile', 'gates', 'run', 'bash .claude/ci-gates.sh dockerfile'),
                         ('licences', 'gates', 'run', 'bash .claude/ci-gates.sh licences'),
                         ('sbom', 'gates', 'run', 'bash .claude/ci-gates.sh sbom'),
                         ('lint and format', 'lint', 'run', 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit 1; fi; bash scripts/gate-baselined.sh lint -- ruff check src/ "${t[@]}" && ruff format --check src/ "${t[@]}"'),
                         ('typecheck', 'lint', 'run', 'bash scripts/gate-baselined.sh types -- python -I -m pyright src/'),
                         ('import layers', 'lint', 'run', 'bash .claude/ci-gates.sh importlinter'),
                         ('dead code frontend packages', 'lint', 'run', 'set -euo pipefail\n# A FastAPI root with a frontend folder: the dead-code gate runs knip there, so install the same folders it checks. With none, this does nothing.\nwhile IFS= read -r -d \'\' p <&3; do\n  if grep -Eq \'"(next|vite|@nestjs/core|knip)"\' "$p"; then\n    dir=$(dirname "$p")\n    pm=$(cd "$dir" && node -p \'String(require("./package.json").packageManager).split("+")[0]\')\n    if ! [[ $pm =~ ^pnpm@[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then echo "::error::$dir/package.json needs an exact packageManager (pnpm@x.y.z) so CI can install it for the dead-code gate"; exit 1; fi\n    npm install -g "$pm" < /dev/null\n    (cd "$dir" && pnpm install --frozen-lockfile < /dev/null)\n  fi\ndone 3< <(git ls-files -z -- \'package.json\' \'*/package.json\')\n'),
                         ('dead code', 'lint', 'run', 'bash .claude/ci-gates.sh deadcode'),
                         ('jscpd', 'lint', 'run', 'set -euo pipefail\n# shellcheck source=/dev/null\n. scripts/lib.sh\njscpd_roots .\nnpx --yes "jscpd@${JSCPD_VERSION}" ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"}\n'),
                         ('tests', 'tests', 'run', 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit 1; fi; python -m pytest "${t[@]}" --cov=src --cov-report=xml -q'),
                         ('changed-line coverage', 'tests', 'run', 'bash .claude/ci-gates.sh diffcover "$BASE_REF"'),
                         ('secret scan', 'gates', 'run', 'bash .claude/ci-gates.sh secrets "$BASE_REF"'),
                         ('change size', 'gates', 'run', 'bash .claude/ci-gates.sh changesize "$BASE_REF"'),
                         ('red on base', 'gates', 'run', 'bash .claude/ci-gates.sh redonbase "$BASE_REF"'),
                         ('duplicate tests', 'gates', 'run', 'bash .claude/ci-gates.sh duptests'),
                         ('exclude reasons', 'gates', 'run', 'bash .claude/ci-gates.sh exclusions'),
                         ('api contract', 'gates', 'run', 'bash .claude/ci-gates.sh contract "$BASE_REF"'),
                         ('bundle size', 'gates', 'run', 'bash .claude/ci-gates.sh bundle'),
                         ('smoke', 'gates', 'run', 'bash .claude/ci-gates.sh smoke'),
                         ('join results', 'quality', 'run', JOIN_STEP_RUN),
                         ('changelog check', 'changelog', 'run', 'bash .claude/ci-gates.sh changelog "$BASE_REF"'),
                         ('comment check', 'comment-hygiene', 'run', 'bash .claude/ci-gates.sh comments "$BASE_REF"'),
                         ('workarounds check', 'workarounds', 'run', 'bash .claude/ci-gates.sh workarounds "$BASE_REF"'),
                         ('harness base check',
                          'gate-ratchet',
                          'run',
                          'set -euo pipefail\n'
                          'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                          'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                          'tmp=$(mktemp "$RUNNER_TEMP/verify-harness.XXXXXX")\n'
                          'trap \'rm -f "$tmp"\' EXIT\n'
                          'if git show "$mbase:.claude/verify-harness.sh" > "$tmp" 2>/dev/null && grep -q \'verify-harness --base:\' "$tmp"; then bash "$tmp" --base "origin/$BASE_REF"; else echo "::notice::the base branch predates the harness base check; the first harness refresh adds it"; fi\n'),
                         ('gate ratchet',
                          'gate-ratchet',
                          'run',
                          'set -euo pipefail\n'
                          'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                          'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                          'tmp=$(mktemp "$RUNNER_TEMP/ci-gates.XXXXXX")\n'
                          'own=$(mktemp "$RUNNER_TEMP/ci-gates-pr.XXXXXX")\n'
                          'trap \'rm -f "$tmp" "$own"\' EXIT\n'
                          'if git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then\n'
                          '  git show "$mbase:.claude/ci-gates.sh" > "$tmp"\n'
                          '  if grep -qE \'^[[:space:]]*([a-z-]+\\|)*ratchet[)|]\' "$tmp"; then\n'
                          '    # The PR\'s own file is put back afterwards, so nothing later runs the base copy.\n'
                          '    if [ -f .claude/ci-gates.sh ]; then cp .claude/ci-gates.sh "$own"; trap \'cp "$own" .claude/ci-gates.sh; rm -f "$tmp" "$own"\' EXIT; else trap \'rm -f .claude/ci-gates.sh "$tmp" "$own"\' EXIT; fi\n'
                          '    cp "$tmp" .claude/ci-gates.sh\n'
                          '  else echo "::notice::the base branch predates the gate ratchet; the PR\'s own ci-gates.sh runs it"; fi\n'
                          'fi\n'
                          'bash .claude/ci-gates.sh ratchet "$BASE_REF"\n'),
                         ('dependency review at high',
                          'dependency-review',
                          'uses',
                          'actions/dependency-review-action@a1d282b36b6f3519aa1f3fc636f609c47dddb294')]},
 'azure-ts': {'file': 'azure-ts/azure-pipelines.yml',
              'needs': {'quality': [], 'test': [], 'coverage': ['test']},
              'gates': [('format, lint and typecheck', 'quality', 'bash', 'pnpm run check'),
                        ('jscpd', 'quality', 'bash', 'bash scripts/check-shared-gates.sh duplication'),
                        ('gates include', 'quality', 'template', 'azure-pipelines/protostar-gates.yml'),
                        ('tests', 'test', 'bash', AZ_TEST),
                        ('shard upload', 'test', 'task', 'PublishPipelineArtifact@1'),
                        ('shard download', 'coverage', 'task', 'DownloadPipelineArtifact@2'),
                        ('shard collect', 'coverage', 'bash', AZ_COLLECT),
                        ('shard require', 'coverage', 'bash', AZ_REQUIRE),
                        ('coverage merge',
                         'coverage',
                         'bash',
                         'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to merge, skipped."; exit 0; fi\npnpm exec vitest run --merge-reports=shard/blob --coverage --reporter=json --outputFile.json=report/merged.json\n'),
                        ('test count equality', 'coverage', 'bash', COUNT_CHECK),
                        ('changed-line coverage', 'coverage', 'bash', 'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to cover, skipped."; exit 0; fi\nbash .claude/ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n')]},
 'azure-py': {'file': 'azure-py/azure-pipelines.yml',
              'needs': {'gates': [], 'lint': [], 'tests': []},
              'gates': [('lint and format', 'lint', 'bash', 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit 1; fi; bash scripts/gate-baselined.sh lint -- ruff check src/ "${t[@]}" && ruff format --check src/ "${t[@]}"'),
                        ('typecheck', 'lint', 'bash', 'bash scripts/gate-baselined.sh types -- python -I -m pyright src/'),
                        ('import layers', 'lint', 'bash', 'bash .claude/ci-gates.sh importlinter'),
                        ('dead code frontend packages', 'lint', 'bash', 'set -euo pipefail\n# A FastAPI root with a frontend folder: the dead-code gate runs knip there, so install the same folders it checks. With none, this does nothing.\nwhile IFS= read -r -d \'\' p <&3; do\n  if grep -Eq \'"(next|vite|@nestjs/core|knip)"\' "$p"; then\n    dir=$(dirname "$p")\n    pm=$(cd "$dir" && node -p \'String(require("./package.json").packageManager).split("+")[0]\')\n    if ! [[ $pm =~ ^pnpm@[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then echo "##vso[task.logissue type=error]$dir/package.json needs an exact packageManager (pnpm@x.y.z) so CI can install it for the dead-code gate"; exit 1; fi\n    npm install -g "$pm" < /dev/null\n    (cd "$dir" && pnpm install --frozen-lockfile < /dev/null)\n  fi\ndone 3< <(git ls-files -z -- \'package.json\' \'*/package.json\')\n'),
                        ('dead code', 'lint', 'bash', 'bash .claude/ci-gates.sh deadcode'),
                        ('jscpd', 'lint', 'bash', 'set -euo pipefail\n# shellcheck source=/dev/null\n. scripts/lib.sh\njscpd_roots .\nnpx --yes "jscpd@$(JSCPD_VERSION)" ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"}\n'),
                        ('gates include', 'gates', 'template', 'azure-pipelines/protostar-gates.yml'),
                        ('tests', 'tests', 'bash', 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit 1; fi; python -m pytest "${t[@]}" --cov=src --cov-report=xml -q'),
                        ('changed-line coverage', 'tests', 'bash', 'bash .claude/ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"')]},
 'azure-gates': {'file': 'azure/azure-pipelines/protostar-gates.yml',
                 'gates': [('Harness integrity', '(gates include)', 'bash', 'bash .claude/verify-harness.sh'),
                           ('Docs check (links and paths in README.md, AGENTS.md, docs/)',
                            '(gates include)',
                            'bash',
                            'bash scripts/check-docs.sh'),
                           ('Test budget (test code <= 35 lines per 100 source lines, ADR-0001)',
                            '(gates include)',
                            'bash',
                            'bash .claude/ci-gates.sh testbudget'),
                           ('Secret scan (gitleaks CLI, checksum-verified)',
                            '(gates include)',
                            'bash',
                            'bash .claude/ci-gates.sh secrets "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Dependency audit (high/critical; allowlist .claude/dep-audit-allow.txt)',
                            '(gates include)',
                            'bash',
                            'bash .claude/ci-gates.sh deps'),
                           ('Supply chain (install scripts, release age, lockfile hosts, frozen installs)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh supplychain'),
                           ('Workflow hardening (pinned actions, token permissions, no injection)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh workflows'),
                           ('.env.example matches the variables the code reads', '(gates include)', 'bash', 'bash .claude/ci-gates.sh envexample'),
                           ('Dockerfile lint (digest pin, non-root USER, hadolint)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh dockerfile'),
                           ('Licences (every installed dependency has an allowed licence)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh licences'),
                           ('SBOM (CycloneDX bill of materials matches the lockfile)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh sbom'),
                           ('No suppression markers, no removed covering tests', '(gates include)', 'bash', 'bash .claude/ci-gates.sh workarounds "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Changelog gate',
                            '(gates include)',
                            'bash',
                            'bash .claude/ci-gates.sh changelog "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Comments (no change narration, added comments sit on their own line, short, at top level, never a bare disable)',
                            '(gates include)',
                            'bash',
                            'bash .claude/ci-gates.sh comments "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Harness files match the base branch (a harness refresh is the only sanctioned change)',
                            '(gates include)',
                            'bash',
                            'set -euo pipefail\n'
                            'branch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n'
                            'branch="${branch#refs/heads/}"\n'
                            'if [ -n "$branch" ]; then\n'
                            '  if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$branch^{commit}"); then echo "##vso[task.logissue type=error]origin/$branch not found; check out with fetchDepth: 0"; exit 1; fi\n'
                            '  if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "##vso[task.logissue type=error]no merge base with origin/$branch; check out with fetchDepth: 0"; exit 1; fi\n'
                            '  tmp=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/verify-harness.XXXXXX")\n'
                            '  trap \'rm -f "$tmp"\' EXIT\n'
                            '  if git show "$mbase:.claude/verify-harness.sh" > "$tmp" 2>/dev/null && grep -q \'verify-harness --base:\' "$tmp"; then bash "$tmp" --base "origin/$branch"; else echo "the base branch predates the harness base check; the first harness refresh adds it"; fi\n'
                            'fi\n'),
                           ('Change size (the PR stays within the line and file budget)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh changesize "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Red on base (the test of a fix fails against the base branch)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh redonbase "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Build for the contract gate (NestJS only; it reads dist/)', '(gates include)', 'bash',
                             'set -euo pipefail\nif [ -f nest-cli.json ]; then bash scripts/smoke.sh --build-only; fi\n'),
                           ('Duplicate tests (no two cases with the same body and context)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh duptests'),
                           ('Exclude reasons (every coverage, Sonar and mutation exclude has a reason)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh exclusions'),
                           ('API contract (the code\'s OpenAPI document equals the committed openapi.json)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh contract "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'),
                           ('Bundle size (gzip JS and CSS within .claude/bundle-budget.txt)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh bundle'),
                           ('Smoke (the app starts and answers 2xx on its health route or root page; it builds only when no earlier gate built these sources)', '(gates include)', 'bash', 'bash .claude/ci-gates.sh smoke'),
                           ('Gate ratchet (no gate weaker than the base branch)',
                            '(gates include)',
                            'bash',
                            'set -euo pipefail\n'
                            'branch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n'
                            'branch="${branch#refs/heads/}"\n'
                            'if [ -n "$branch" ]; then\n'
                            '  if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$branch^{commit}"); then echo "##vso[task.logissue type=error]origin/$branch not found; check out with fetchDepth: 0"; exit 1; fi\n'
                            '  if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "##vso[task.logissue type=error]no merge base with origin/$branch; check out with fetchDepth: 0"; exit 1; fi\n'
                            '  tmp=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/ci-gates.XXXXXX")\n'
                            '  own=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/ci-gates-pr.XXXXXX")\n'
                            '  trap \'rm -f "$tmp" "$own"\' EXIT\n'
                            '  if git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then\n'
                            '    git show "$mbase:.claude/ci-gates.sh" > "$tmp"\n'
                            '    if grep -qE \'^[[:space:]]*([a-z-]+\\|)*ratchet[)|]\' "$tmp"; then\n'
                            '      # The PR\'s own file is put back afterwards, so nothing later runs the base copy.\n'
                            '      if [ -f .claude/ci-gates.sh ]; then cp .claude/ci-gates.sh "$own"; trap \'cp "$own" .claude/ci-gates.sh; rm -f "$tmp" "$own"\' EXIT; else trap \'rm -f .claude/ci-gates.sh "$tmp" "$own"\' EXIT; fi\n'
                            '      cp "$tmp" .claude/ci-gates.sh\n'
                            '    else echo "the base branch predates the gate ratchet; the PR\'s own ci-gates.sh runs it"; fi\n'
                            '  fi\n'
                            'fi\n'
                            'bash .claude/ci-gates.sh ratchet "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n')]}}

# Full pin of every job and step: for each job the exact non-step keys (runs-on, timeout, strategy, outputs, needs, if,
# permissions, defaults, env, container) and the full ordered list of steps with every key except name/displayName; a
# `uses` is compared by action name, its SHA is checked separately. Anything added, removed, reordered or changed,
# so an inserted rewrite step, a gate-step env/working-directory/target or a shorter hard-coded shard list, fails.
PINNED = {'github-ts': {'jobs': {'quality': {'runs-on': 'ubuntu-latest', 'timeout-minutes': 20},
                        'test': {'runs-on': 'ubuntu-latest',
                                 'timeout-minutes': 20,
                                 'strategy': {'fail-fast': False,
                                              'matrix': {'shard': [1, 2, 3, 4]}}},
                        'coverage': {'needs': 'test', 'runs-on': 'ubuntu-latest', 'timeout-minutes': 10},
                        'changelog': {'if': "github.event_name == 'pull_request'",
                                      'runs-on': 'ubuntu-latest',
                                      'timeout-minutes': 5},
                        'comment-hygiene': {'if': "github.event_name == 'pull_request'",
                                            'runs-on': 'ubuntu-latest',
                                            'timeout-minutes': 5},
                        'gate-ratchet': {'if': "github.event_name == 'pull_request'",
                                         'runs-on': 'ubuntu-latest',
                                         'timeout-minutes': 5},
                        'dependency-review': {'if': "github.event_name == 'pull_request'",
                                              'runs-on': 'ubuntu-latest',
                                              'timeout-minutes': 5}},
               'steps': {'quality': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                                     {'uses': 'pnpm/action-setup'},
                                     {'uses': 'actions/setup-node', 'with': {'node-version': '26', 'cache': 'pnpm'}},
                                     {'run': 'pnpm install --frozen-lockfile'},
                                     {'uses': 'actions/cache',
                                      'with': {'path': '/home/runner/.cache/tc-tools',
                                               'key': "tc-tools-${{ runner.os }}-${{ hashFiles('.claude/ci-gates.sh') }}"}},
                                     {'run': 'bash .claude/ci-gates.sh deps'},
                                     {'run': 'bash .claude/verify-harness.sh'},
                                     {'run': 'bash scripts/check-docs.sh'},
                                     {'run': 'bash .claude/ci-gates.sh testbudget'},
                                     {'run': 'bash .claude/ci-gates.sh supplychain'},
                                     {'run': 'bash .claude/ci-gates.sh workflows'},
                                     {'run': 'bash .claude/ci-gates.sh envexample'},
                                     {'run': 'bash .claude/ci-gates.sh dockerfile'},
                                     {'run': 'bash .claude/ci-gates.sh licences'},
                                     {'run': 'bash .claude/ci-gates.sh sbom'},
                                     {'run': 'pnpm run check'},
                                     {'run': 'bash scripts/check-shared-gates.sh duplication'},
                                     {'env': {'BASE_REF': '${{ github.base_ref }}'},
                                      'run': 'bash .claude/ci-gates.sh secrets "$BASE_REF"'},
                                     {'env': {'BASE_REF': '${{ github.base_ref }}'},
                                      'run': 'bash .claude/ci-gates.sh changesize "$BASE_REF"'},
                                     {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh redonbase "$BASE_REF"'},
                                     {'run': 'bash .claude/ci-gates.sh duptests'},
                                     {'run': 'bash .claude/ci-gates.sh exclusions'},
                                     {'run': 'set -euo pipefail\nif [ -f nest-cli.json ]; then bash scripts/smoke.sh --build-only; fi\n'},
                                     {'env': {'BASE_REF': '${{ github.base_ref }}'},
                                      'run': 'bash .claude/ci-gates.sh contract "$BASE_REF"'},
                                     {'run': 'bash .claude/ci-gates.sh bundle'},
                                     {'run': 'bash .claude/ci-gates.sh deadcode'},
                                     {'run': 'bash .claude/ci-gates.sh smoke'}],
                         'test': [{'uses': 'actions/checkout', 'with': {'persist-credentials': False}},
                                  {'uses': 'pnpm/action-setup'},
                                  {'uses': 'actions/setup-node', 'with': {'node-version': '26', 'cache': 'pnpm'}},
                                  {'run': 'pnpm install --frozen-lockfile'},
                                  {'env': {'SHARD': '${{ matrix.shard }}'}, 'run': GH_TEST},
                                  {'uses': 'actions/upload-artifact',
                                   'with': {'name': 'vitest-shard-${{ matrix.shard }}',
                                            'path': 'shard',
                                            'if-no-files-found': 'error',
                                            'retention-days': 1}}],
                         'coverage': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                                      {'uses': 'pnpm/action-setup'},
                                      {'uses': 'actions/setup-node', 'with': {'node-version': '26', 'cache': 'pnpm'}},
                                      {'run': 'pnpm install --frozen-lockfile'},
                                      {'uses': 'actions/download-artifact',
                                       'with': {'pattern': 'vitest-shard-*', 'path': 'shard', 'merge-multiple': True}},
                                      {'run': GH_REQUIRE},
                                      {'run': 'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to merge, skipped."; exit 0; fi\npnpm exec vitest run --merge-reports=shard/blob --coverage --reporter=json '
                                              '--outputFile.json=report/merged.json\n'},
                                      {'run': COUNT_CHECK},
                                      {'run': 'bash .claude/ci-gates.sh testcount'},
                                      {'env': {'BASE_REF': '${{ github.base_ref }}'},
                                       'run': 'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to cover, skipped."; exit 0; fi\nbash .claude/ci-gates.sh diffcover "$BASE_REF"\n'}],
                         'changelog': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                                       {'env': {'BASE_REF': '${{ github.base_ref }}',
                                                'LABELS': "${{ join(github.event.pull_request.labels.*.name, ' ') "
                                                          '}}'},
                                        'run': 'bash .claude/ci-gates.sh changelog "$BASE_REF"'}],
                         'comment-hygiene': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                                             {'uses': 'actions/setup-node', 'with': {'node-version': '26'}},
                                             {'env': {'BASE_REF': '${{ github.base_ref }}',
                                                      'LABELS': "${{ join(github.event.pull_request.labels.*.name, ' "
                                                                "') }}"},
                                              'run': 'bash .claude/ci-gates.sh comments "$BASE_REF"'}],
                         'gate-ratchet': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                                          {'env': {'BASE_REF': '${{ github.base_ref }}'},
                                           'run': 'set -euo pipefail\n'
                                                  'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                                                  'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                                                  'tmp=$(mktemp "$RUNNER_TEMP/verify-harness.XXXXXX")\n'
                                                  'trap \'rm -f "$tmp"\' EXIT\n'
                                                  'if git show "$mbase:.claude/verify-harness.sh" > "$tmp" 2>/dev/null && grep -q \'verify-harness --base:\' "$tmp"; then bash "$tmp" --base "origin/$BASE_REF"; else echo "::notice::the base branch predates the harness base check; the first harness refresh adds it"; fi\n'},
                                          {'env': {'BASE_REF': '${{ github.base_ref }}',
                                                   'LABELS': "${{ join(github.event.pull_request.labels.*.name, ' "
                                                             "') }}"},
                                           'run': 'set -euo pipefail\n'
                                                  'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                                                  'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                                                  'tmp=$(mktemp "$RUNNER_TEMP/ci-gates.XXXXXX")\n'
                                                  'own=$(mktemp "$RUNNER_TEMP/ci-gates-pr.XXXXXX")\n'
                                                  'trap \'rm -f "$tmp" "$own"\' EXIT\n'
                                                  'if git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then\n'
                                                  '  git show "$mbase:.claude/ci-gates.sh" > "$tmp"\n'
                                                  '  if grep -qE \'^[[:space:]]*([a-z-]+\\|)*ratchet[)|]\' "$tmp"; then\n'
                                                  '    # The PR\'s own file is put back afterwards, so nothing later runs the base copy.\n'
                                                  '    if [ -f .claude/ci-gates.sh ]; then cp .claude/ci-gates.sh "$own"; trap \'cp "$own" .claude/ci-gates.sh; rm -f "$tmp" "$own"\' EXIT; else trap \'rm -f .claude/ci-gates.sh "$tmp" "$own"\' EXIT; fi\n'
                                                  '    cp "$tmp" .claude/ci-gates.sh\n'
                                                  '  else echo "::notice::the base branch predates the gate ratchet; the PR\'s own ci-gates.sh runs it"; fi\n'
                                                  'fi\n'
                                                  'bash .claude/ci-gates.sh ratchet "$BASE_REF"\n'}],
                         'dependency-review': [{'uses': 'actions/dependency-review-action',
                                                'with': {'fail-on-severity': 'high'}}]}},
 'azure-ts': {'jobs': {'quality': {'timeoutInMinutes': 20},
                       'test': {'timeoutInMinutes': 20,
                                'strategy': {'matrix': {'shard1': {'shard': '1'},
                                                        'shard2': {'shard': '2'},
                                                        'shard3': {'shard': '3'},
                                                        'shard4': {'shard': '4'}}}},
                       'coverage': {'dependsOn': 'test', 'timeoutInMinutes': 10}},
              'steps': {'quality': [{'checkout': 'self', 'fetchDepth': 0},
                                    {'task': 'NodeTool@0', 'inputs': {'versionSpec': '26.x'}},
                                    {'bash': 'npm install -g "$(node -p '
                                             '"require(\'./package.json\').packageManager.split(\'+\')[0]")"'},
                                    {'bash': 'pnpm install --frozen-lockfile'},
                                    {'task': 'Cache@2',
                                     'inputs': {'key': 'tc-tools | "$(Agent.OS)" | .claude/ci-gates.sh',
                                                'path': '$(Pipeline.Workspace)/tc-tools'}},
                                    {'bash': 'pnpm run check'},
                                    {'bash': 'bash scripts/check-shared-gates.sh duplication'},
                                    {'bash': 'bash .claude/ci-gates.sh deadcode'},
                                    {'template': 'azure-pipelines/protostar-gates.yml'}],
                        'test': [{'checkout': 'self'},
                                 {'task': 'NodeTool@0', 'inputs': {'versionSpec': '26.x'}},
                                 {'bash': 'npm install -g "$(node -p '
                                          '"require(\'./package.json\').packageManager.split(\'+\')[0]")"'},
                                 {'bash': 'pnpm install --frozen-lockfile'},
                                 {'bash': AZ_TEST},
                                 {'task': 'PublishPipelineArtifact@1',
                                  'inputs': {'targetPath': 'shard',
                                             'artifact': 'vitest-shard-$(shard)'}}],
                        'coverage': [{'checkout': 'self', 'fetchDepth': 0},
                                     {'task': 'NodeTool@0', 'inputs': {'versionSpec': '26.x'}},
                                     {'bash': 'npm install -g "$(node -p '
                                              '"require(\'./package.json\').packageManager.split(\'+\')[0]")"'},
                                     {'bash': 'pnpm install --frozen-lockfile'},
                                     {'task': 'DownloadPipelineArtifact@2',
                                      'inputs': {'patterns': 'vitest-shard-*/**',
                                                 'path': '$(Pipeline.Workspace)/shards'}},
                                     {'bash': AZ_COLLECT},
                                     {'bash': AZ_REQUIRE},
                                     {'bash': 'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to merge, skipped."; exit 0; fi\npnpm exec vitest run --merge-reports=shard/blob --coverage --reporter=json '
                                              '--outputFile.json=report/merged.json\n'},
                                     {'bash': COUNT_CHECK},
                                     {'bash': 'bash .claude/ci-gates.sh testcount'},
                                     {'bash': 'set -euo pipefail\nif [ "$(cat shard/plan-1.txt 2>/dev/null)" = "1 0 0" ]; then echo "NOTE no tests yet: nothing to cover, skipped."; exit 0; fi\nbash .claude/ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n'}]}},
 'github-py': {'jobs': {'gates': {'runs-on': 'ubuntu-latest', 'timeout-minutes': 20},
           'lint': {'runs-on': 'ubuntu-latest', 'timeout-minutes': 20},
           'tests': {'runs-on': 'ubuntu-latest', 'timeout-minutes': 20},
           'quality': {'if': 'always()', 'needs': ['gates', 'lint', 'tests'], 'runs-on': 'ubuntu-latest', 'timeout-minutes': 5},
           'changelog': {'if': "github.event_name == 'pull_request'", 'runs-on': 'ubuntu-latest', 'timeout-minutes': 5},
           'comment-hygiene': {'if': "github.event_name == 'pull_request'", 'runs-on': 'ubuntu-latest', 'timeout-minutes': 5},
           'workarounds': {'if': "github.event_name == 'pull_request'", 'runs-on': 'ubuntu-latest', 'timeout-minutes': 5},
           'gate-ratchet': {'if': "github.event_name == 'pull_request'", 'runs-on': 'ubuntu-latest', 'timeout-minutes': 5},
           'dependency-review': {'if': "github.event_name == 'pull_request'", 'runs-on': 'ubuntu-latest', 'timeout-minutes': 5}},
  'steps': {'gates': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                      {'uses': 'actions/setup-python',
                       'with': {'python-version': '3.14'}},
                      {'uses': 'astral-sh/setup-uv',
                       'with': {'version': '0.13.7', 'enable-cache': True, 'cache-dependency-glob': 'requirements*.txt\nuv.lock\n'}},
                      {'run': 'set -euo pipefail\n'
                              '# The licence and SBOM gates read the project environment at .venv.\n'
                              'if [ -n "$(git ls-files .venv)" ]; then echo "::error::.venv is tracked by git; remove it (git rm -r '
                              '--cached .venv): a committed environment is not trusted."; exit 1; fi\n'
                              '# python -I: the project folder is not on sys.path, so a root venv.py or pip/ cannot stand in for the stdlib '
                              'module. uv --no-config ignores a uv.toml or [tool.uv] table in the project.\n'
                              'python -I -m venv --without-pip --clear .venv\n'
                              'echo "VIRTUAL_ENV=$PWD/.venv" >> "$GITHUB_ENV"\n'
                              'echo "$PWD/.venv/bin" >> "$GITHUB_PATH"\n'
                              'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n'},
                      {'run': 'bash .claude/ci-gates.sh deps'},
                      {'run': 'bash .claude/verify-harness.sh'},
                      {'run': 'bash scripts/check-docs.sh'},
                      {'run': 'bash .claude/ci-gates.sh testbudget'},
                      {'run': 'bash .claude/ci-gates.sh supplychain'},
                      {'run': 'bash .claude/ci-gates.sh workflows'},
                      {'run': 'bash .claude/ci-gates.sh envexample'},
                      {'run': 'bash .claude/ci-gates.sh dockerfile'},
                      {'run': 'bash .claude/ci-gates.sh licences'},
                      {'run': 'bash .claude/ci-gates.sh sbom'},
                      {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh secrets "$BASE_REF"'},
                      {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh changesize "$BASE_REF"'},
                      {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh redonbase "$BASE_REF"'},
                      {'run': 'bash .claude/ci-gates.sh duptests'},
                      {'run': 'bash .claude/ci-gates.sh exclusions'},
                      {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh contract "$BASE_REF"'},
                      {'uses': 'actions/setup-node', 'with': {'node-version': '26', 'package-manager-cache': False}},
                      {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': GH_FRONT},
                      {'run': 'bash .claude/ci-gates.sh bundle'},
                      {'run': 'bash .claude/ci-gates.sh smoke'}],
            'lint': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                     {'uses': 'actions/setup-python',
                      'with': {'python-version': '3.14'}},
                     {'uses': 'astral-sh/setup-uv',
                      'with': {'version': '0.13.7', 'enable-cache': True, 'cache-dependency-glob': 'requirements*.txt\nuv.lock\n'}},
                     {'uses': 'actions/cache', 'with': {'path': '~/.npm', 'key': 'npm-jscpd-${{ runner.os }}-${{ env.JSCPD_VERSION }}'}},
                     {'run': 'set -euo pipefail\n'
                             '# The licence and SBOM gates read the project environment at .venv.\n'
                             'if [ -n "$(git ls-files .venv)" ]; then echo "::error::.venv is tracked by git; remove it (git rm -r --cached '
                             '.venv): a committed environment is not trusted."; exit 1; fi\n'
                             '# python -I: the project folder is not on sys.path, so a root venv.py or pip/ cannot stand in for the stdlib '
                             'module. uv --no-config ignores a uv.toml or [tool.uv] table in the project.\n'
                             'python -I -m venv --without-pip --clear .venv\n'
                             'echo "VIRTUAL_ENV=$PWD/.venv" >> "$GITHUB_ENV"\n'
                             'echo "$PWD/.venv/bin" >> "$GITHUB_PATH"\n'
                             'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n'},
                     {'env': {'NPM_CONFIG_PREFER_OFFLINE': 'true'}, 'run': 'set -euo pipefail\n# shellcheck source=/dev/null\n. scripts/lib.sh\njscpd_roots .\nnpx --yes "jscpd@${JSCPD_VERSION}" ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"}\n'},
                     {'run': 'set -euo pipefail\n'
                             'if [ -f requirements-dev.txt ]; then\n'
                             '  uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt\n'
                             '  LICENCES_SCOPE=all bash scripts/check-licences.sh\n'
                             'fi\n'},
                     {'run': 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit 1; '
                             'fi; bash scripts/gate-baselined.sh lint -- ruff check src/ "${t[@]}" && ruff format --check src/ "${t[@]}"'},
                     {'run': 'bash scripts/gate-baselined.sh types -- python -I -m pyright src/'},
                     {'run': 'bash .claude/ci-gates.sh importlinter'},
                     {'uses': 'actions/setup-node', 'with': {'node-version': '26', 'package-manager-cache': False}},
                     {'run': 'set -euo pipefail\n# A FastAPI root with a frontend folder: the dead-code gate runs knip there, so install the same folders it checks. With none, this does nothing.\nwhile IFS= read -r -d \'\' p <&3; do\n  if grep -Eq \'"(next|vite|@nestjs/core|knip)"\' "$p"; then\n    dir=$(dirname "$p")\n    pm=$(cd "$dir" && node -p \'String(require("./package.json").packageManager).split("+")[0]\')\n    if ! [[ $pm =~ ^pnpm@[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then echo "::error::$dir/package.json needs an exact packageManager (pnpm@x.y.z) so CI can install it for the dead-code gate"; exit 1; fi\n    npm install -g "$pm" < /dev/null\n    (cd "$dir" && pnpm install --frozen-lockfile < /dev/null)\n  fi\ndone 3< <(git ls-files -z -- \'package.json\' \'*/package.json\')\n'},
                     {'run': 'bash .claude/ci-gates.sh deadcode'}],
            'tests': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                      {'uses': 'actions/setup-python',
                       'with': {'python-version': '3.14'}},
                      {'uses': 'astral-sh/setup-uv',
                       'with': {'version': '0.13.7', 'enable-cache': True, 'cache-dependency-glob': 'requirements*.txt\nuv.lock\n'}},
                      {'run': 'set -euo pipefail\n'
                              '# The licence and SBOM gates read the project environment at .venv.\n'
                              'if [ -n "$(git ls-files .venv)" ]; then echo "::error::.venv is tracked by git; remove it (git rm -r '
                              '--cached .venv): a committed environment is not trusted."; exit 1; fi\n'
                              '# python -I: the project folder is not on sys.path, so a root venv.py or pip/ cannot stand in for the stdlib '
                              'module. uv --no-config ignores a uv.toml or [tool.uv] table in the project.\n'
                              'python -I -m venv --without-pip --clear .venv\n'
                              'echo "VIRTUAL_ENV=$PWD/.venv" >> "$GITHUB_ENV"\n'
                              'echo "$PWD/.venv/bin" >> "$GITHUB_PATH"\n'
                              'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n'},
                      {'run': 'set -euo pipefail\n'
                              'if [ -f requirements-dev.txt ]; then\n'
                              '  uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt\n'
                              'fi\n'},
                      {'run': 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit '
                              '1; fi; python -m pytest "${t[@]}" --cov=src --cov-report=xml -q'},
                      {'run': 'bash .claude/ci-gates.sh testcount'},
                      {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh diffcover "$BASE_REF"'}],
            'quality': [{'env': {'RESULTS': "${{ join(needs.*.result, ' ') }}"},
                         'run': 'set -euo pipefail\n'
                                'if [ -z "$RESULTS" ]; then echo "::error::no job results to check"; exit 1; fi\n'
                                'for r in $RESULTS; do\n'
                                '  if [ "$r" != success ]; then echo "::error::a required job did not succeed: $RESULTS"; exit 1; fi\n'
                                'done\n'}],
            'changelog': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                          {'env': {'BASE_REF': '${{ github.base_ref }}',
                                   'LABELS': "${{ join(github.event.pull_request.labels.*.name, ' ') }}"},
                           'run': 'bash .claude/ci-gates.sh changelog "$BASE_REF"'}],
            'comment-hygiene': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                                {'uses': 'actions/setup-python', 'with': {'python-version': '3.14'}},
                                {'env': {'BASE_REF': '${{ github.base_ref }}',
                                         'LABELS': "${{ join(github.event.pull_request.labels.*.name, ' ') }}"},
                                 'run': 'bash .claude/ci-gates.sh comments "$BASE_REF"'}],
            'workarounds': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                            {'env': {'BASE_REF': '${{ github.base_ref }}'}, 'run': 'bash .claude/ci-gates.sh workarounds "$BASE_REF"'}],
            'gate-ratchet': [{'uses': 'actions/checkout', 'with': {'fetch-depth': 0, 'persist-credentials': False}},
                             {'env': {'BASE_REF': '${{ github.base_ref }}'},
                              'run': 'set -euo pipefail\n'
                                     'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                                     'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                                     'tmp=$(mktemp "$RUNNER_TEMP/verify-harness.XXXXXX")\n'
                                     'trap \'rm -f "$tmp"\' EXIT\n'
                                     'if git show "$mbase:.claude/verify-harness.sh" > "$tmp" 2>/dev/null && grep -q \'verify-harness --base:\' "$tmp"; then bash "$tmp" --base "origin/$BASE_REF"; else echo "::notice::the base branch predates the harness base check; the first harness refresh adds it"; fi\n'},
                             {'env': {'BASE_REF': '${{ github.base_ref }}',
                                      'LABELS': "${{ join(github.event.pull_request.labels.*.name, ' ') }}"},
                              'run': 'set -euo pipefail\n'
                                     'if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$BASE_REF^{commit}"); then echo '
                                     '"::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\n'
                                     'if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with '
                                     'origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\n'
                                     'tmp=$(mktemp "$RUNNER_TEMP/ci-gates.XXXXXX")\n'
                                     'own=$(mktemp "$RUNNER_TEMP/ci-gates-pr.XXXXXX")\n'
                                     'trap \'rm -f "$tmp" "$own"\' EXIT\n'
                                     'if git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then\n'
                                     '  git show "$mbase:.claude/ci-gates.sh" > "$tmp"\n'
                                     '  if grep -qE \'^[[:space:]]*([a-z-]+\\|)*ratchet[)|]\' "$tmp"; then\n'
                                     '    # The PR\'s own file is put back afterwards, so nothing later runs the base copy.\n'
                                     '    if [ -f .claude/ci-gates.sh ]; then cp .claude/ci-gates.sh "$own"; trap \'cp "$own" .claude/ci-gates.sh; rm -f "$tmp" "$own"\' EXIT; else trap \'rm -f .claude/ci-gates.sh "$tmp" "$own"\' EXIT; fi\n'
                                     '    cp "$tmp" .claude/ci-gates.sh\n'
                                     '  else echo "::notice::the base branch predates the gate ratchet; the PR\'s own ci-gates.sh runs it"; fi\n'
                                     'fi\n'
                                     'bash .claude/ci-gates.sh ratchet "$BASE_REF"\n'}],
            'dependency-review': [{'uses': 'actions/dependency-review-action', 'with': {'fail-on-severity': 'high'}}]}},
 'azure-py': {'jobs': {'gates': {'timeoutInMinutes': 20}, 'lint': {'timeoutInMinutes': 20}, 'tests': {'timeoutInMinutes': 20}},
  'steps': {'gates': [{'checkout': 'self', 'fetchDepth': 0},
                      {'task': 'UsePythonVersion@0', 'inputs': {'versionSpec': '3.14'}},
                      {'task': 'Cache@2', 'inputs': {'key': 'uv | "$(Agent.OS)" | requirements*.txt, uv.lock', 'path': '$(UV_CACHE_DIR)'}},
                      {'bash': 'set -euo pipefail\n'
                               '# The licence and SBOM gates read the project environment at .venv.\n'
                               'if [ -n "$(git ls-files .venv)" ]; then echo "##vso[task.logissue type=error].venv is tracked by git; '
                               'remove it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\n'
                               '# python -I: the project folder is not on sys.path, so a root venv.py or pip/ cannot stand in for the '
                               'stdlib module or pip. uv --no-config ignores a uv.toml or [tool.uv] table in the project.\n'
                               'printf \'uv==0.13.7 --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s\\n\' 2c9bdc4a872b60a93c5f26c0791089ea11585a4f9d3b3c017d78eb8487505e25 a90f5d95716ab83091f0f73a8e7ec64e557abf2a28537fcd719b2ac88e6f725a 08f16fd463926786b702b497473511deae4b3e17a2fa6d22180950d6059a120d fd04bf01ba5f2829f4f94ca8f0c24a743f21e73d75045613ed6fc2fd66fc7bda f91a229093163eefca89ea1b220a221d64c3beade05d03519a6584d1797a5a5f > "$AGENT_TEMPDIRECTORY/uv-requirements.txt"\n'
                               'python -I -m pip install --only-binary=:all: --require-hashes -r "$AGENT_TEMPDIRECTORY/uv-requirements.txt"\n'
                               'python -I -m venv --without-pip --clear .venv\n'
                               'echo "##vso[task.setvariable variable=VIRTUAL_ENV]$PWD/.venv"\n'
                               'echo "##vso[task.prependpath]$PWD/.venv/bin"\n'
                               'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n'},
                      {'task': 'NodeTool@0', 'inputs': {'versionSpec': '26.x'}},
                      {'bash': AZ_FRONT},
                      {'template': 'azure-pipelines/protostar-gates.yml'}],
            'lint': [{'checkout': 'self', 'fetchDepth': 0},
                     {'task': 'UsePythonVersion@0', 'inputs': {'versionSpec': '3.14'}},
                     {'task': 'Cache@2', 'inputs': {'key': 'uv | "$(Agent.OS)" | requirements*.txt, uv.lock', 'path': '$(UV_CACHE_DIR)'}},
                     {'bash': 'set -euo pipefail\n'
                              '# The licence and SBOM gates read the project environment at .venv.\n'
                              'if [ -n "$(git ls-files .venv)" ]; then echo "##vso[task.logissue type=error].venv is tracked by git; remove '
                              'it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\n'
                              '# python -I: the project folder is not on sys.path, so a root venv.py or pip/ cannot stand in for the stdlib '
                              'module or pip. uv --no-config ignores a uv.toml or [tool.uv] table in the project.\n'
                              'printf \'uv==0.13.7 --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s\\n\' 2c9bdc4a872b60a93c5f26c0791089ea11585a4f9d3b3c017d78eb8487505e25 a90f5d95716ab83091f0f73a8e7ec64e557abf2a28537fcd719b2ac88e6f725a 08f16fd463926786b702b497473511deae4b3e17a2fa6d22180950d6059a120d fd04bf01ba5f2829f4f94ca8f0c24a743f21e73d75045613ed6fc2fd66fc7bda f91a229093163eefca89ea1b220a221d64c3beade05d03519a6584d1797a5a5f > "$AGENT_TEMPDIRECTORY/uv-requirements.txt"\n'
                              'python -I -m pip install --only-binary=:all: --require-hashes -r "$AGENT_TEMPDIRECTORY/uv-requirements.txt"\n'
                              'python -I -m venv --without-pip --clear .venv\n'
                              'echo "##vso[task.setvariable variable=VIRTUAL_ENV]$PWD/.venv"\n'
                              'echo "##vso[task.prependpath]$PWD/.venv/bin"\n'
                              'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n'},
                     {'task': 'Cache@2',
                      'inputs': {'key': 'npm | jscpd | "$(Agent.OS)" | "$(JSCPD_VERSION)"', 'path': '$(npm_config_cache)'}},
                     {'bash': 'set -euo pipefail\n# shellcheck source=/dev/null\n. scripts/lib.sh\njscpd_roots .\nnpx --yes "jscpd@$(JSCPD_VERSION)" ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"}\n', 'env': {'NPM_CONFIG_PREFER_OFFLINE': 'true'}},
                     {'bash': 'set -euo pipefail\n'
                              'if [ -f requirements-dev.txt ]; then\n'
                              '  uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt\n'
                              '  LICENCES_SCOPE=all bash scripts/check-licences.sh\n'
                              'fi\n'},
                     {'bash': 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit '
                              '1; fi; bash scripts/gate-baselined.sh lint -- ruff check src/ "${t[@]}" && ruff format --check src/ '
                              '"${t[@]}"'},
                     {'bash': 'bash scripts/gate-baselined.sh types -- python -I -m pyright src/'},
                     {'bash': 'bash .claude/ci-gates.sh importlinter'},
                     {'task': 'NodeTool@0', 'inputs': {'versionSpec': '26.x'}},
                     {'bash': 'set -euo pipefail\n# A FastAPI root with a frontend folder: the dead-code gate runs knip there, so install the same folders it checks. With none, this does nothing.\nwhile IFS= read -r -d \'\' p <&3; do\n  if grep -Eq \'"(next|vite|@nestjs/core|knip)"\' "$p"; then\n    dir=$(dirname "$p")\n    pm=$(cd "$dir" && node -p \'String(require("./package.json").packageManager).split("+")[0]\')\n    if ! [[ $pm =~ ^pnpm@[0-9]+\\.[0-9]+\\.[0-9]+$ ]]; then echo "##vso[task.logissue type=error]$dir/package.json needs an exact packageManager (pnpm@x.y.z) so CI can install it for the dead-code gate"; exit 1; fi\n    npm install -g "$pm" < /dev/null\n    (cd "$dir" && pnpm install --frozen-lockfile < /dev/null)\n  fi\ndone 3< <(git ls-files -z -- \'package.json\' \'*/package.json\')\n'},
                     {'bash': 'bash .claude/ci-gates.sh deadcode'}],
            'tests': [{'checkout': 'self', 'fetchDepth': 0},
                      {'task': 'UsePythonVersion@0', 'inputs': {'versionSpec': '3.14'}},
                      {'task': 'Cache@2', 'inputs': {'key': 'uv | "$(Agent.OS)" | requirements*.txt, uv.lock', 'path': '$(UV_CACHE_DIR)'}},
                      {'bash': 'set -euo pipefail\n'
                               '# The licence and SBOM gates read the project environment at .venv.\n'
                               'if [ -n "$(git ls-files .venv)" ]; then echo "##vso[task.logissue type=error].venv is tracked by git; '
                               'remove it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\n'
                               '# python -I: the project folder is not on sys.path, so a root venv.py or pip/ cannot stand in for the '
                               'stdlib module or pip. uv --no-config ignores a uv.toml or [tool.uv] table in the project.\n'
                               'printf \'uv==0.13.7 --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s --hash=sha256:%s\\n\' 2c9bdc4a872b60a93c5f26c0791089ea11585a4f9d3b3c017d78eb8487505e25 a90f5d95716ab83091f0f73a8e7ec64e557abf2a28537fcd719b2ac88e6f725a 08f16fd463926786b702b497473511deae4b3e17a2fa6d22180950d6059a120d fd04bf01ba5f2829f4f94ca8f0c24a743f21e73d75045613ed6fc2fd66fc7bda f91a229093163eefca89ea1b220a221d64c3beade05d03519a6584d1797a5a5f > "$AGENT_TEMPDIRECTORY/uv-requirements.txt"\n'
                               'python -I -m pip install --only-binary=:all: --require-hashes -r "$AGENT_TEMPDIRECTORY/uv-requirements.txt"\n'
                               'python -I -m venv --without-pip --clear .venv\n'
                               'echo "##vso[task.setvariable variable=VIRTUAL_ENV]$PWD/.venv"\n'
                               'echo "##vso[task.prependpath]$PWD/.venv/bin"\n'
                               'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n'},
                      {'bash': 'set -euo pipefail\n'
                               'if [ -f requirements-dev.txt ]; then\n'
                               '  uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt\n'
                               'fi\n'},
                      {'bash': 'set -e; d=$(bash scripts/py-test-dirs.sh); read -r -a t < <(echo "$d"); if [ "${#t[@]}" -eq 0 ]; then exit '
                               '1; fi; python -m pytest "${t[@]}" --cov=src --cov-report=xml -q'},
                      {'bash': 'bash .claude/ci-gates.sh testcount'},
                      {'bash': 'bash .claude/ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'}]}},
 'azure-gates': {'steps': {'(gates include)': [{'bash': 'bash .claude/verify-harness.sh'},
                                               {'bash': 'bash scripts/check-docs.sh'},
                                               {'bash': 'bash .claude/ci-gates.sh testbudget'},
                                               {'bash': 'bash .claude/ci-gates.sh secrets '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'},
                                               {'bash': 'bash .claude/ci-gates.sh deps'},
                                               {'bash': 'bash .claude/ci-gates.sh supplychain'},
                                               {'bash': 'bash .claude/ci-gates.sh workflows'},
                                               {'bash': 'bash .claude/ci-gates.sh envexample'},
                                               {'bash': 'bash .claude/ci-gates.sh dockerfile'},
                                               {'bash': 'bash .claude/ci-gates.sh licences'},
                                               {'bash': 'bash .claude/ci-gates.sh sbom'},
                                               {'bash': 'bash .claude/ci-gates.sh workarounds '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'},
                                               {'bash': 'bash .claude/ci-gates.sh changelog '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"',
                                                'env': {'LABELS': '$(LABELS)'}},
                                               {'bash': 'bash .claude/ci-gates.sh comments '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"',
                                                'env': {'LABELS': '$(LABELS)'}},
                                               {'bash': 'set -euo pipefail\n'
                                                        'branch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n'
                                                        'branch="${branch#refs/heads/}"\n'
                                                        'if [ -n "$branch" ]; then\n'
                                                        '  if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$branch^{commit}"); then echo "##vso[task.logissue type=error]origin/$branch not found; check out with fetchDepth: 0"; exit 1; fi\n'
                                                        '  if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "##vso[task.logissue type=error]no merge base with origin/$branch; check out with fetchDepth: 0"; exit 1; fi\n'
                                                        '  tmp=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/verify-harness.XXXXXX")\n'
                                                        '  trap \'rm -f "$tmp"\' EXIT\n'
                                                        '  if git show "$mbase:.claude/verify-harness.sh" > "$tmp" 2>/dev/null && grep -q \'verify-harness --base:\' "$tmp"; then bash "$tmp" --base "origin/$branch"; else echo "the base branch predates the harness base check; the first harness refresh adds it"; fi\n'
                                                        'fi\n'},
                                               {'bash': 'bash .claude/ci-gates.sh changesize '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'},
                                               {'bash': 'bash .claude/ci-gates.sh redonbase '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'},
                                               {'bash': 'set -euo pipefail\nif [ -f nest-cli.json ]; then bash scripts/smoke.sh --build-only; fi\n'},
                                               {'bash': 'bash .claude/ci-gates.sh duptests'},
                                               {'bash': 'bash .claude/ci-gates.sh exclusions'},
                                               {'bash': 'bash .claude/ci-gates.sh contract '
                                                        '"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"'},
                                               {'bash': 'bash .claude/ci-gates.sh bundle'},
                                               {'bash': 'bash .claude/ci-gates.sh smoke'},
                                               {'bash': 'set -euo pipefail\n'
                                                        'branch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n'
                                                        'branch="${branch#refs/heads/}"\n'
                                                        'if [ -n "$branch" ]; then\n'
                                                        '  if ! base_sha=$(git rev-parse --verify --quiet "refs/remotes/origin/$branch^{commit}"); then echo "##vso[task.logissue type=error]origin/$branch not found; check out with fetchDepth: 0"; exit 1; fi\n'
                                                        '  if ! mbase=$(git merge-base "$base_sha" HEAD); then echo "##vso[task.logissue type=error]no merge base with origin/$branch; check out with fetchDepth: 0"; exit 1; fi\n'
                                                        '  tmp=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/ci-gates.XXXXXX")\n'
                                                        '  own=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/ci-gates-pr.XXXXXX")\n'
                                                        '  trap \'rm -f "$tmp" "$own"\' EXIT\n'
                                                        '  if git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then\n'
                                                        '    git show "$mbase:.claude/ci-gates.sh" > "$tmp"\n'
                                                        '    if grep -qE \'^[[:space:]]*([a-z-]+\\|)*ratchet[)|]\' "$tmp"; then\n'
                                                        '      # The PR\'s own file is put back afterwards, so nothing later runs the base copy.\n'
                                                        '      if [ -f .claude/ci-gates.sh ]; then cp .claude/ci-gates.sh "$own"; trap \'cp "$own" .claude/ci-gates.sh; rm -f "$tmp" "$own"\' EXIT; else trap \'rm -f .claude/ci-gates.sh "$tmp" "$own"\' EXIT; fi\n'
                                                        '      cp "$tmp" .claude/ci-gates.sh\n'
                                                        '    else echo "the base branch predates the gate ratchet; the PR\'s own ci-gates.sh runs it"; fi\n'
                                                        '  fi\n'
                                                        'fi\n'
                                                        'bash .claude/ci-gates.sh ratchet "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\n',
                                                'env': {'LABELS': '$(LABELS)'}}]}}}

for _h, _p in PINNED.items():
    MANIFEST[_h]["pins"] = _p
def norm_step(st):
    if not isinstance(st, dict):
        return st
    d = {k: v for k, v in st.items() if k not in ("name", "displayName")}
    if isinstance(d.get("uses"), str):
        d["uses"] = d["uses"].split("@")[0]
    return d
def manifest_errors(rel, doc, entry, needs_key, gate_file=False):
    if gate_file:
        jobs = {"(gates include)": {"steps": doc.get("steps") if isinstance(doc, dict) else None}}
    elif isinstance(doc.get("jobs"), dict):
        jobs = doc["jobs"]
    elif isinstance(doc.get("jobs"), list):
        jobs = {j.get("job"): j for j in doc["jobs"] if isinstance(j, dict)}
    else:
        jobs = {}
    if not gate_file:
        for name, node in jobs.items():
            if name not in entry["needs"]:
                errors.append(f"{rel}: job {name} is not in the required-gate manifest")
        for name, expected in entry["needs"].items():
            node = jobs.get(name)
            if node is None:
                errors.append(f"{rel}: required job {name} is missing")
                continue
            got = node.get(needs_key) or []
            got = [got] if isinstance(got, str) else got
            if sorted(got) != sorted(expected):
                errors.append(f"{rel}: job {name} must have {needs_key} {expected}, found {got}")
    pins = entry["pins"]
    for name, node in jobs.items():
        if not gate_file and isinstance(node, dict) and name in pins["jobs"]:
            meta = {k: v for k, v in node.items() if k not in ("steps", "job")}
            want = pins["jobs"][name]
            for k in sorted(set(meta) | set(want), key=str):
                if meta.get(k) != want.get(k):
                    errors.append(f"{rel}: job {name} key {k} must be {want.get(k)!r}, found {meta.get(k)!r}")
    for name, want in pins["steps"].items():
        node = jobs.get(name)
        steps = node.get("steps") if isinstance(node, dict) else None
        if not isinstance(steps, list):
            continue
        got = [norm_step(st) for st in steps]
        if got != want:
            at = next((i for i in range(min(len(got), len(want))) if got[i] != want[i]), min(len(got), len(want)))
            errors.append(f"{rel}: job {name} steps differ from the pinned ordered list at step {at + 1}: expected {want[at] if at < len(want) else 'end of list'}, found {got[at] if at < len(got) else 'end of list'}")
    for gate, job, key, text in entry["gates"]:
        node = jobs.get(job)
        steps = node.get("steps") if isinstance(node, dict) else None
        found = [st for st in steps if isinstance(st, dict) and isinstance(st.get(key), str) and st[key].rstrip() == text.rstrip()] if isinstance(steps, list) else []
        if not found:
            errors.append(f"{rel}: required gate '{gate}' is missing from job {job}: expected {key}: {text.splitlines()[0] if text else text}")
        for st in found:
            if "shell" in st:
                errors.append(f"{rel}: required gate '{gate}' in job {job} must not set shell: {st['shell']}")
GH_TRIGGERS = {"pull_request": {"branches": ["main", "uat", "develop"]}, "push": {"branches": ["main"]}}
AZ_TRIGGER = {"branches": {"include": ["main"]}}
AZ_PR = {"branches": {"include": ["main", "uat", "develop"]}}
def azure_trigger_errors(rel, doc):
    if doc.get("trigger") != AZ_TRIGGER:
        errors.append(f"{rel}: trigger must be exactly {AZ_TRIGGER!r}, found {doc.get('trigger')!r}")
    if doc.get("pr") != AZ_PR:
        errors.append(f"{rel}: pr must be exactly {AZ_PR!r}, found {doc.get('pr')!r}")
GH_ENV_KEYS = {"JSCPD_VERSION", "SHARD_MAX", "NODE_OPTIONS", "TC_TOOL_CACHE"}
USES_LINE = re.compile(r"^\s*(?:-\s+)?uses:")
USES_PINNED = re.compile(r"^\s*(?:-\s+)?uses:\s*[\w.-]+/[\w./-]+@[0-9a-f]{40} # v\d[\w.+-]*\s*$")
def workflow_errors(rel, doc, lines):
    if "defaults" in doc:
        errors.append(f"{rel}: workflow-level defaults is not allowed: {doc['defaults']}")
    if doc.get("permissions") != {"contents": "read"}:
        errors.append(f"{rel}: workflow permissions must be exactly {{contents: read}}, found {doc.get('permissions')!r}")
    triggers = doc.get(True, doc.get("on"))
    if triggers != GH_TRIGGERS:
        errors.append(f"{rel}: workflow triggers must be exactly {GH_TRIGGERS!r}, found {triggers!r}")
    env = doc.get("env")
    if not isinstance(env, dict) or not set(env) <= GH_ENV_KEYS:
        errors.append(f"{rel}: workflow env keys must be within {sorted(GH_ENV_KEYS)}, found {env!r}")
    for i, l in enumerate(lines):
        if "pull_request_target" in l:
            errors.append(f"{rel}:{i + 1}: pull_request_target is not allowed: {l.strip()}")
        if USES_LINE.match(l) and not USES_PINNED.match(l):
            errors.append(f"{rel}:{i + 1}: uses must be pinned to a full commit SHA with the version in a trailing comment: {l.strip()}")
    for name, job in (doc.get("jobs") or {}).items():
        for st in (job.get("steps") or []) if isinstance(job, dict) else []:
            run = st.get("run") if isinstance(st, dict) else None
            if isinstance(run, str) and re.search(r"\$\{\{\s*(secrets\.|github\.token)|\b(echo|printf)\b[^\n]*(TOKEN|SECRET|PASSWORD|API_KEY)", run):
                errors.append(f"{rel}: job {name} step prints or interpolates a secret in run: {run.splitlines()[0]}")
def load_yaml(rel, path):
    try:
        return yaml.load(open(path).read(), Loader=UniqueKeyLoader)
    except MergeKeyError as e:
        errors.append(f"{rel}: {e}")
    except yaml.YAMLError as e:
        errors.append(f"{rel}: not parseable YAML, so the guards cannot check it: {e}")
    return None
for host, rel in files.items():
    lines = open(f"{root}/{rel}").read().split("\n")
    doc = load_yaml(rel, f"{root}/{rel}")
    if doc is not None:
        condition_errors(rel, doc, host)
        manifest_errors(rel, doc, MANIFEST[host], "needs" if host.startswith("github") else "dependsOn")
        if host.startswith("github"):
            workflow_errors(rel, doc, lines)
        else:
            azure_trigger_errors(rel, doc)
    for i, l in enumerate(lines):
        code = re.sub(r"\s#\s.*$", "", l)
        if (host, lines[i - 1].strip()[:-1]) in JOIN_JOBS and code.strip() == "if: " + JOIN_IF:
            continue
        if re.search(r"\|\||continue-on-error|succeededOrFailed\(|\balways\(\)", code):
            errors.append(f"{rel}:{i + 1}: gate-neutralising construct: {l.strip()}")
    pins = [(n, l) for n, l in enumerate(lines) if re.match(r"^\s*JSCPD_VERSION:", l)]
    for n, l in pins:
        if not re.match(r"^\s*\w+:\s*\"\d+\.\d+\.\d+\"(\s|$)", l):
            errors.append(f"{rel}:{n + 1}: tool version must be an exact x.y.z string: {l.strip()}")
    for n, l in enumerate(lines):
        if "upload-artifact" in l and "uses:" in l:
            a, b = step_bounds(lines, n)
            if not any(re.match(r"^\s*if-no-files-found:\s*error\s*$", lines[k]) for k in range(a, b)):
                errors.append(f"{rel}:{n + 1}: upload-artifact step must keep `if-no-files-found: error`")
# A step after a failed one never runs, so the gate ratchet is the last step of its Azure job: a red ratchet skips no check.
def ratchet_last_errors():
    steps = yaml.safe_load(open(f"{root}/azure/azure-pipelines/protostar-gates.yml"))["steps"]
    if "ci-gates.sh ratchet" not in str(steps[-1].get("bash", "")):
        errors.append("azure/azure-pipelines/protostar-gates.yml: the gate ratchet is not the last step")
    for rel in ("azure-ts/azure-pipelines.yml", "azure-py/azure-pipelines.yml"):
        for job in yaml.safe_load(open(f"{root}/{rel}"))["jobs"]:
            used = [s.get("template") for s in job["steps"]]
            if "azure-pipelines/protostar-gates.yml" in used and used[-1] != "azure-pipelines/protostar-gates.yml":
                errors.append(f"{rel}: the gate ratchet is not the last step of job {job['job']}")
ratchet_last_errors()
gates = "azure/azure-pipelines/protostar-gates.yml"
for i, l in enumerate(open(f"{root}/{gates}").read().split("\n")):
    code = re.sub(r"\s#\s.*$", "", l)
    if re.search(r"\|\||continue-on-error|succeededOrFailed\(|\balways\(\)", code):
        errors.append(f"{gates}:{i + 1}: gate-neutralising construct: {l.strip()}")
gate_doc = load_yaml(gates, f"{root}/{gates}")
if gate_doc is not None:
    gate_include_errors(gates, gate_doc)
    if set(gate_doc) != {"steps"}:
        errors.append(f"{gates}: the gates include must hold only a steps list (a parameters block can switch a gate off), found keys {sorted(map(str, gate_doc))}")
    manifest_errors(gates, gate_doc, MANIFEST["azure-gates"], None, True)
import os
for dirpath, _dirs, names in os.walk(root):
    for name in names:
        path = os.path.join(dirpath, name)
        try:
            text = open(path).read()
        except (UnicodeDecodeError, OSError):
            continue
        for i, l in enumerate(text.split("\n")):
            if "TC_LOCAL_RUN" in l:
                errors.append(f"{os.path.relpath(path, root)}:{i + 1}: a CI template must never set TC_LOCAL_RUN, a marker for local runs: {l.strip()}")
            if re.search(r"npx --yes\s+jscpd@", l):
                errors.append(f"{os.path.relpath(path, root)}:{i + 1}: the jscpd version must be quoted, as in npx --yes \"jscpd@VERSION\" (shellcheck SC2086): {l.strip()}")
print("\n".join(errors))
sys.exit(1 if errors else 0)
PY
static_check() { python3 "$T/static.py" "$1"; }
if out=$(static_check "$CI_DIR" 2>&1); then ok "static guards: no gate-neutralising construct, merge and diffcover present and unguarded"; else bad "static guards flagged the shipped templates: $out"; fi

# 6. mutation proof: each mutation of a copy must be caught
mutate() { # mutate <label> <relative file> <old text> <new text> <static|behaviour> [expected message substring, or the probe for behaviour]; \n in the texts is a newline
  local label=$1 rel=$2 kind=$5 want=${6:-}
  rm -rf "$T/mut" && cp -R "$CI_DIR" "$T/mut"
  python3 - "$T/mut/$rel" "$3" "$4" <<'PY'
import sys
p, old, new = sys.argv[1], sys.argv[2].replace("\\n", "\n"), sys.argv[3].replace("\\n", "\n")
s = open(p).read()
if old not in s:
    sys.exit("mutation target not found: " + old)
open(p, "w").write(s.replace(old, new))
PY
  if [[ $kind == static ]]; then
    if out=$(static_check "$T/mut" 2>&1); then bad "mutation not caught: $label"
    elif [[ -n "$want" && "$out" != *"$want"* ]]; then bad "mutation caught by the wrong check, expected '$want': $label -> $(head -1 <<<"$out")"
    else ok "mutation caught: $label -> $(head -1 <<<"$out")"; fi
  else
    # behaviour: re-extract the step scripts from the mutated copy and run a probe that must fail on a sound gate;
    # the probe prints 0 when the mutated gate lets the bad input through, which is the mutation being caught
    extract_scripts "$T/mut"
    res=$(eval "$want")
    extract_scripts "$CI_DIR"
    if [[ "$res" == 0 ]]; then ok "mutation caught by a probe: $label"; else bad "mutation not caught by its probe: $label ($res)"; fi
  fi
}
mutate "a step after the ratchet in the gates include (azure gates)" azure/azure-pipelines/protostar-gates.yml '    displayName: Gate ratchet (no gate weaker than the base branch)\n    env: { LABELS: $(LABELS) }' '    displayName: Gate ratchet (no gate weaker than the base branch)\n    env: { LABELS: $(LABELS) }\n  - bash: echo later' static "the gate ratchet is not the last step"
mutate "a step after the gates include (azure-ts)" azure-ts/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml\n' '      - template: azure-pipelines/protostar-gates.yml\n      - bash: echo later\n' static "the gate ratchet is not the last step of job quality"
mutate "a step after the gates include (azure-py)" azure-py/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml\n' '      - template: azure-pipelines/protostar-gates.yml\n      - bash: echo later\n' static "the gate ratchet is not the last step of job gates"
mutate "|| true after the diffcover gate (github-ts)" github-ts/.github/workflows/ci.yml 'bash .claude/ci-gates.sh diffcover "$BASE_REF"' 'bash .claude/ci-gates.sh diffcover "$BASE_REF" || true' static
mutate "|| echo after the diffcover gate (azure-py)" azure-py/azure-pipelines.yml 'ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"' 'ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}" || echo ignored' static
mutate "diffcover gate replaced (github-py)" github-py/.github/workflows/ci.yml 'run: bash .claude/ci-gates.sh diffcover "$BASE_REF"' 'run: echo skipped' static
mutate "BASE_REF env changed on the diffcover step (github-py)" github-py/.github/workflows/ci.yml '      - name: Changed-line coverage (>= 80%)\n        env:\n          BASE_REF: ${{ github.base_ref }}' '      - name: Changed-line coverage (>= 80%)\n        env:\n          BASE_REF: HEAD' static "differ from the pinned ordered list"
mutate "continueOnError on the merge step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Merge shard reports (one run' '        continueOnError: true\n        displayName: Merge shard reports (one run' static
mutate "condition: always() on the diff-cover step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Changed-line coverage' '        condition: always()\n        displayName: Changed-line coverage' static
mutate "if: always() on the diff-cover step (github-py)" github-py/.github/workflows/ci.yml '      - name: Changed-line coverage (>= 80%)' '      - if: always()\n        name: Changed-line coverage (>= 80%)' static
mutate "merge command removed (github-ts)" github-ts/.github/workflows/ci.yml '--merge-reports=shard/blob --coverage --reporter=json' '--coverage --reporter=json' static
mutate "job-level if: always() on the coverage job (github-ts)" github-ts/.github/workflows/ci.yml '  coverage:\n    needs: test\n' '  coverage:\n    if: always()\n    needs: test\n' static
mutate "|| true inside the Azure merge script (azure-ts)" azure-ts/azure-pipelines.yml 'vitest run --merge-reports=shard/blob --coverage' 'vitest run --merge-reports=shard/blob --coverage || true' static
mutate 'require step no longer needs the count reports (github-ts)' github-ts/.github/workflows/ci.yml 'if [ ! -f "shard/counts/shard-$i.json" ]; then' 'if false; then' behaviour 'mk_shards "$T/rq" 2 4 5; mv "$T/rq/shard/counts/shard-2.json" "$T/rq/shard/counts/decoy.json"; req_case gh'
mutate 'require step no longer needs the blob reports (github-ts)' github-ts/.github/workflows/ci.yml 'if [ ! -f "shard/blob/shard-$i.json" ]; then' 'if false; then' behaviour 'mk_shards "$T/rq" 2 4 5; mv "$T/rq/shard/blob/shard-2.json" "$T/rq/shard/blob/decoy.json"; req_case gh'
mutate 'require step no longer compares the shard plans (github-ts)' github-ts/.github/workflows/ci.yml 'if [ "$c $f" != "$count $files" ]; then' 'if false; then' behaviour 'mk_shards "$T/rq" 2 4 5; echo "4 3 4" > "$T/rq/shard/plan-4.txt"; req_case gh'
mutate 'require step no longer needs the count reports (azure-ts)' azure-ts/azure-pipelines.yml 'if [ ! -f "shard/counts/shard-$i.json" ]; then' 'if false; then' behaviour 'mk_shards "$T/rq" 2 4 5; mv "$T/rq/shard/counts/shard-2.json" "$T/rq/shard/counts/decoy.json"; req_case az'
mutate 'require step no longer needs the blob reports (azure-ts)' azure-ts/azure-pipelines.yml 'if [ ! -f "shard/blob/shard-$i.json" ]; then' 'if false; then' behaviour 'mk_shards "$T/rq" 2 4 5; mv "$T/rq/shard/blob/shard-2.json" "$T/rq/shard/blob/decoy.json"; req_case az'
mutate 'require step no longer compares the shard plans (azure-ts)' azure-ts/azure-pipelines.yml 'if [ "$c $f" != "$count $files" ]; then' 'if false; then' behaviour 'mk_shards "$T/rq" 2 4 5; echo "4 3 4" > "$T/rq/shard/plan-4.txt"; req_case az'
mutate 'count step no longer compares merged to the shard sum (github-ts)' github-ts/.github/workflows/ci.yml 'merged.numTotalTests === tests && ' '' behaviour 'merge_case gh 9 0 true 5'
mutate 'count step no longer checks every test file ran (github-ts)' github-ts/.github/workflows/ci.yml 'files === planned && ' '' behaviour 'merge_case gh 10 0 true 5 6'
mutate 'count step no longer fails on a failed test (github-ts)' github-ts/.github/workflows/ci.yml 'merged.numFailedTests === 0 && ' '' behaviour 'merge_case gh 10 1 true 5'
mutate 'count step no longer needs success (github-ts)' github-ts/.github/workflows/ci.yml ' && merged.success === true' '' behaviour 'merge_case gh 10 0 false 5'
mutate 'count step accepts zero tests (github-ts)' github-ts/.github/workflows/ci.yml 'tests > 0 && ' '' behaviour 'merge_case gh 0 0 true 0'
mutate 'shard step runs vitest on an idle shard (github-ts)' github-ts/.github/workflows/ci.yml 'if [ "$SHARD" -gt "$count" ]; then' 'if false; then' behaviour '[[ "$(run_case gh 3 2)" == "0|3 2 2|none|0" ]] && echo 1 || echo 0'
mutate 'shard step accepts zero test files (github-ts)' github-ts/.github/workflows/ci.yml "''|*[!0-9]*|0*)" "''|*[!0-9]*)" behaviour 'run_case gh 1 0 | cut -c1'
mutate 'count step no longer compares merged to the shard sum (azure-ts)' azure-ts/azure-pipelines.yml 'merged.numTotalTests === tests && ' '' behaviour 'merge_case az 9 0 true 5'
mutate 'count step no longer checks every test file ran (azure-ts)' azure-ts/azure-pipelines.yml 'files === planned && ' '' behaviour 'merge_case az 10 0 true 5 6'
mutate 'count step no longer fails on a failed test (azure-ts)' azure-ts/azure-pipelines.yml 'merged.numFailedTests === 0 && ' '' behaviour 'merge_case az 10 1 true 5'
mutate 'count step no longer needs success (azure-ts)' azure-ts/azure-pipelines.yml ' && merged.success === true' '' behaviour 'merge_case az 10 0 false 5'
mutate 'count step accepts zero tests (azure-ts)' azure-ts/azure-pipelines.yml 'tests > 0 && ' '' behaviour 'merge_case az 0 0 true 0'
mutate 'shard step runs vitest on an idle shard (azure-ts)' azure-ts/azure-pipelines.yml 'if [ "$(shard)" -gt "$count" ]; then' 'if false; then' behaviour '[[ "$(run_case az 3 2)" == "0|3 2 2|none|0" ]] && echo 1 || echo 0'
mutate 'shard step accepts zero test files (azure-ts)' azure-ts/azure-pipelines.yml "''|*[!0-9]*|0*)" "''|*[!0-9]*)" behaviour 'run_case az 1 0 | cut -c1'
mutate "|| true mid-command before a following command (github-ts supplychain)" github-ts/.github/workflows/ci.yml 'run: bash .claude/ci-gates.sh supplychain' 'run: bash .claude/ci-gates.sh supplychain || true; echo done' static
mutate "|| : mid-command (azure gates supplychain)" azure/azure-pipelines/protostar-gates.yml 'bash .claude/ci-gates.sh supplychain' 'bash .claude/ci-gates.sh supplychain || : ; echo done' static
mutate "|| exit 0 after the jscpd step (github-ts)" github-ts/.github/workflows/ci.yml 'run: bash scripts/check-shared-gates.sh duplication' 'run: bash scripts/check-shared-gates.sh duplication || exit 0' static
mutate "|| exit 0 after supplychain (azure gates)" azure/azure-pipelines/protostar-gates.yml 'bash .claude/ci-gates.sh supplychain' 'bash .claude/ci-gates.sh supplychain || exit 0' static
mutate "|| echo after the merge command (github-py pytest is the merge) " github-py/.github/workflows/ci.yml '--cov-report=xml -q' '--cov-report=xml -q || echo ignored' static
gh_venv_line=$(cat <<'EOF'
          if [ -n "$(git ls-files .venv)" ]; then echo "::error::.venv is tracked by git; remove it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\n
EOF
)
mutate "tracked .venv check removed (github-py)" github-py/.github/workflows/ci.yml "$gh_venv_line" '' static
mutate "venv --clear removed (github-py)" github-py/.github/workflows/ci.yml 'python -I -m venv --without-pip --clear .venv' 'python -I -m venv .venv' static
az_venv_line=$(cat <<'EOF'
          if [ -n "$(git ls-files .venv)" ]; then echo "##vso[task.logissue type=error].venv is tracked by git; remove it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\n
EOF
)
mutate "tracked .venv check removed (azure-py)" azure-py/azure-pipelines.yml "$az_venv_line" '' static
mutate "venv --clear removed (azure-py)" azure-py/azure-pipelines.yml 'python -I -m venv --without-pip --clear .venv' 'python -I -m venv .venv' static
# The tracked-environment line itself, run as the job runs it: a tracked .venv fails the step, a clean tree passes.
for host_file in github-py/.github/workflows/ci.yml azure-py/azure-pipelines.yml; do
  line=$(grep -m1 'git ls-files .venv' "$CI_DIR/$host_file" | sed 's/^ *//')
  rm -rf "$T/venvchk" && mkdir -p "$T/venvchk" && (cd "$T/venvchk" && git init -q . && echo x > a.txt && git add -A && git -c user.email=t@e.x -c user.name=t commit -q -m c)
  if (cd "$T/venvchk" && bash -c "$line" > /dev/null 2>&1); then ok "clean tree passes the tracked .venv step ($host_file)"; else bad "clean tree failed the tracked .venv step ($host_file)"; fi
  (cd "$T/venvchk" && mkdir -p .venv/lib && echo 'import os' > .venv/lib/evil.pth && git add -f .venv && git -c user.email=t@e.x -c user.name=t commit -q -m venv)
  if (cd "$T/venvchk" && bash -c "$line" > /dev/null 2>&1); then bad "a tracked .venv passed the step ($host_file)"; else ok "a tracked .venv fails the step ($host_file)"; fi
done
# Isolated python (-I): dropping it from any call, or installing the dev requirements ahead of the licence and SBOM gates, is caught.
for host in github-py/.github/workflows/ci.yml:github-py azure-py/azure-pipelines.yml:azure-py; do
  hf=${host%%:*}; hn=${host##*:}
  mutate "-I removed from venv ($hn)" "$hf" 'python -I -m venv --without-pip --clear .venv' 'python -m venv --clear .venv' static "without -I"
  mutate "--no-config removed from the hashed uv install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python --require-hashes' 'uv pip install --python .venv/bin/python --require-hashes' static "bare uv pip"
  mutate "--no-config removed from the dev uv install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'uv pip install --python .venv/bin/python -r requirements-dev.txt' static "bare uv pip"
  mutate "--python target removed from the dev uv install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'uv --no-config pip install -r requirements-dev.txt' static "runs bare pip"
  mutate "licence check of the dev tools removed ($hn)" "$hf" '\n            LICENCES_SCOPE=all bash scripts/check-licences.sh' '' static "dev tools"
  mutate "-I removed from pyright ($hn)" "$hf" 'python -I -m pyright' 'python -m pyright' static "without -I"
  mutate "dev requirements installed with the hashed ones, before the licence gate ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt' 'uv --no-config pip install --python .venv/bin/python --require-hashes -r requirements.txt\n          if [ -f requirements-dev.txt ]; then uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt; fi' static "before the licence and SBOM gates"
  mutate "bare pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'pip install -r requirements-dev.txt' static "bare pip"
  mutate "bare pip3 for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'pip3 install -r requirements-dev.txt' static "bare pip3"
  mutate "bare pipx for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'pipx install -r requirements-dev.txt' static "bare pipx"
  mutate "uv pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'uv pip install -r requirements-dev.txt' static "bare uv pip"
  mutate "VIRTUAL_ENV python without -I for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\$VIRTUAL_ENV/bin/python -m pip install -r requirements-dev.txt" static "without -I"
  mutate "PWD-prefixed pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\$PWD/.venv/bin/pip install -r requirements-dev.txt" static "runs bare"
  mutate "GITHUB_WORKSPACE-prefixed pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\$GITHUB_WORKSPACE/.venv/bin/pip install -r requirements-dev.txt" static "runs bare"
  mutate "quoted VIRTUAL_ENV pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\"\$VIRTUAL_ENV/bin/pip\" install -r requirements-dev.txt" static "runs bare"
  mutate "/usr/bin/pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' '/usr/bin/pip install -r requirements-dev.txt' static "runs bare"
  mutate "PWD-prefixed python without -I for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\$PWD/.venv/bin/python -m pip install -r requirements-dev.txt" static "without -I"
  mutate "/usr/bin/pip3 for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' '/usr/bin/pip3 install -r requirements-dev.txt' static "runs bare"
  mutate "command-substitution-prefixed pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\$(pwd)/.venv/bin/pip install -r requirements-dev.txt" static "runs bare"
  mutate "single-quoted path pip for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "'/usr/bin/pip' install -r requirements-dev.txt" static "runs bare"
  mutate "pip3.12 for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' 'pip3.12 install -r requirements-dev.txt' static "runs bare"
  mutate "python3.12 without -I for the dev install ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' '.venv/bin/python3.12 -m pip install -r requirements-dev.txt' static "without -I"
  mutate "quoted python3.12 without -I behind a command substitution ($hn)" "$hf" 'uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt' "\"\$(pwd)/.venv/bin/python3.12\" -m pip install -r requirements-dev.txt" static "without -I"
  while IFS= read -r good; do
    rm -rf "$T/mut" && cp -R "$CI_DIR" "$T/mut"
    python3 - "$T/mut/$hf" "uv --no-config pip install --python .venv/bin/python -r requirements-dev.txt" "$good" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if old not in s:
    sys.exit("control target not found: " + old)
open(p, "w").write(s.replace(old, new))
PY
    out=$(static_check "$T/mut" 2>&1 || true)
    if [[ "$out" == *"without -I"* || "$out" == *"runs bare"* ]]; then bad "control: the isolated form raised an -I finding ($hn): $good -> $(grep -E 'without -I|runs bare' <<<"$out" | head -1)"; else ok "control: no -I finding for $good ($hn)"; fi
  done <<'GOODS'
$PWD/.venv/bin/python -I -m pip install -r requirements-dev.txt
"$VIRTUAL_ENV/bin/python" -I -m pip install -r requirements-dev.txt
/usr/bin/python3 -I -m pip install -r requirements-dev.txt
$(pwd)/.venv/bin/python3.12 -I -m pip install -r requirements-dev.txt
'/usr/bin/python3.12' -I -m pip install -r requirements-dev.txt
GOODS
done
# The unhashed dev install runs after every gate that does not need the dev tools: a dev install placed ahead of any of them is caught.
mutate "dev install ahead of the secret scan (github-py)" github-py/.github/workflows/ci.yml "      # PR: the PR's commits; push: full history\n" "      - run: |\n          .venv/bin/python -I -m pip install -r requirements-dev.txt\n          LICENCES_SCOPE=all bash scripts/check-licences.sh\n      # PR: the PR's commits; push: full history\n" static "before the secrets gate"
mutate "dev install ahead of change size (github-py)" github-py/.github/workflows/ci.yml "      - name: Change size (the PR" "      - run: |\n          .venv/bin/python -I -m pip install -r requirements-dev.txt\n          LICENCES_SCOPE=all bash scripts/check-licences.sh\n      - name: Change size (the PR" static "before the changesize gate"
mutate "dev install ahead of bundle size (github-py)" github-py/.github/workflows/ci.yml "      - name: Bundle size (gzip" "      - run: |\n          .venv/bin/python -I -m pip install -r requirements-dev.txt\n          LICENCES_SCOPE=all bash scripts/check-licences.sh\n      - name: Bundle size (gzip" static "before the bundle gate"
mutate "dev install ahead of duplication (github-py)" github-py/.github/workflows/ci.yml "      - name: Duplication (production" "      - run: |\n          .venv/bin/python -I -m pip install -r requirements-dev.txt\n          LICENCES_SCOPE=all bash scripts/check-licences.sh\n      - name: Duplication (production" static "before the duplication gate"
mutate "dev install ahead of duplication (azure-py)" azure-py/azure-pipelines.yml "      # Pinned by JSCPD_VERSION; bump it deliberately.\n      - bash: |\n          set -euo pipefail\n          # shellcheck" "      - bash: |\n          .venv/bin/python -I -m pip install -r requirements-dev.txt\n          LICENCES_SCOPE=all bash scripts/check-licences.sh\n      # Pinned by JSCPD_VERSION; bump it deliberately.\n      - bash: |\n          set -euo pipefail\n          # shellcheck" static "before the duplication gate"
mutate "licence scan repeated in the tests job (github-py)" github-py/.github/workflows/ci.yml "      # Serial on purpose: xdist measured slower at this suite size.\n" "      - run: LICENCES_SCOPE=all bash scripts/check-licences.sh\n      # Serial on purpose: xdist measured slower at this suite size.\n" static "a second time"
mutate "docs check repeated in the same pipeline (github-py)" github-py/.github/workflows/ci.yml "        run: bash scripts/check-docs.sh\n" "        run: bash scripts/check-docs.sh\n      - run: bash scripts/check-docs.sh\n" static "a second time"
# shellcheck disable=SC2016
mutate "unhashed uv install (azure-py)" azure-py/azure-pipelines.yml ' --require-hashes -r "$AGENT_TEMPDIRECTORY/uv-requirements.txt"' ' -r "$AGENT_TEMPDIRECTORY/uv-requirements.txt"' static "uv"
mutate "-I removed from the uv install (azure-py)" azure-py/azure-pipelines.yml 'python -I -m pip install --only-binary=:all: --require-hashes' 'python -m pip install --only-binary=:all: --require-hashes' static "without -I"
# The venv and pip lines as the jobs run them, in a project with a root venv.py / pip/__init__.py that plants a marker: with -I the marker never appears; the same line without -I (probe) plants it; a clean project has none.
for host_file in github-py/.github/workflows/ci.yml azure-py/azure-pipelines.yml; do
  venv_line=$(grep -m1 'python -I -m venv --without-pip --clear .venv' "$CI_DIR/$host_file" | sed 's/^ *//; s/^python /python3 /')
  pip_line=$(grep -m1 'uv --no-config pip install --python .venv/bin/python --require-hashes' "$CI_DIR/$host_file" | sed 's/^ *//; s/ pip install .*/ --version/')
  for probe in isolated unisolated; do
    for plant in venv.py pip clean; do
      d="$T/iso-$probe-$plant"; rm -rf "$d" && mkdir -p "$d"
      case $plant in
        venv.py) echo 'open("PLANTED", "w").close()' > "$d/venv.py" ;;
        pip) mkdir "$d/pip" && echo 'open("PLANTED", "w").close()' > "$d/pip/__init__.py" ;;
      esac
      v=$venv_line p=$pip_line
      if [[ $probe == unisolated ]]; then v=${v/ -I/}; p="python3 -m pip --version"; fi
      (cd "$d" && bash -c "$v" > /dev/null 2>&1; bash -c "$p" > /dev/null 2>&1) || true
      label="$probe python, $plant project ($host_file)"
      if [[ $probe == isolated || $plant == clean ]]; then
        if [[ -e "$d/PLANTED" ]]; then bad "a planted $plant ran in the job: $label"; else ok "nothing planted ran: $label"; fi
      else
        if [[ -e "$d/PLANTED" ]]; then ok "probe: without -I the planted $plant runs: $label"; else bad "probe failed, the planted $plant did not run without -I: $label"; fi
      fi
    done
  done
done
mutate "if: false on the jscpd step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Duplication (production source <= 3%, per .jscpd.json)\n        run: bash scripts/check-shared-gates.sh duplication' '      - if: false\n        name: Duplication (production source <= 3%, per .jscpd.json)\n        run: bash scripts/check-shared-gates.sh duplication' static
mutate "if: false on the merge step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Merge shard reports (one run' '      - if: false\n        name: Merge shard reports (one run' static
mutate "if: false on the diff-cover step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Changed-line coverage (>= 80%)' '      - if: false\n        name: Changed-line coverage (>= 80%)' static
mutate "condition: false on the jscpd step (azure-py)" azure-py/azure-pipelines.yml '        displayName: Duplication (production source <= 3%, per .jscpd.json)' '        condition: false\n        displayName: Duplication (production source <= 3%, per .jscpd.json)' static
mutate "job-level if != pull_request on the coverage job (github-ts)" github-ts/.github/workflows/ci.yml '  coverage:\n    needs: test\n' "  coverage:\n    if: github.event_name != 'pull_request'\n    needs: test\n" static
mutate "job-level if != pull_request on the gates job (github-py)" github-py/.github/workflows/ci.yml '  gates:\n    runs-on: ubuntu-latest\n' "  gates:\n    if: github.event_name != 'pull_request'\n    runs-on: ubuntu-latest\n" static
mutate "job-level if: false on a PR-only job (github-ts changelog)" github-ts/.github/workflows/ci.yml "  changelog:\n    if: github.event_name == 'pull_request'" '  changelog:\n    if: false' static
mutate "different condition on a PR-only job (github-py comment-hygiene)" github-py/.github/workflows/ci.yml "  comment-hygiene:\n    if: github.event_name == 'pull_request'" "  comment-hygiene:\n    if: github.event_name != 'push'" static
mutate "PR-only condition on a non-PR-only job (github-ts quality)" github-ts/.github/workflows/ci.yml '  quality:\n    runs-on: ubuntu-latest\n' "  quality:\n    if: github.event_name == 'pull_request'\n    runs-on: ubuntu-latest\n" static
mutate "job-level condition: false on the coverage job (azure-ts)" azure-ts/azure-pipelines.yml '  - job: coverage\n' '  - job: coverage\n    condition: false\n' static
mutate "job-level condition on the gates job (azure-py)" azure-py/azure-pipelines.yml '  - job: gates\n' "  - job: gates\n    condition: ne(variables['Build.Reason'], 'PullRequest')\n" static
mutate "explicit if: github.event_name != pull_request on the diff-cover (coverage) job (github-py)" github-py/.github/workflows/ci.yml '    timeout-minutes: 20\n' "    timeout-minutes: 20\n    if: github.event_name != 'pull_request'\n" static
mutate "job head with a trailing comment and a forbidden if (github-ts changelog)" github-ts/.github/workflows/ci.yml "  changelog:\n    if: github.event_name == 'pull_request'" '  changelog: # PR only\n    if: false' static
mutate "job head with a trailing comment and a forbidden condition (azure-ts coverage)" azure-ts/azure-pipelines.yml '  - job: coverage\n' '  - job: coverage # merge\n    condition: false\n' static
mutate "Azure stages: template with a stage-level condition (azure-py)" azure-py/azure-pipelines.yml 'trigger:' "stages:\n  - stage: s\n    condition: false\n    jobs:\n      - job: x\n        steps: []\ntrigger:" static
mutate "quoted \"stages\" key with a stage-level condition (azure-py)" azure-py/azure-pipelines.yml 'trigger:' '"stages":\n  - stage: s\n    "condition": false\n    jobs:\n      - job: x\n        steps: []\ntrigger:' static
mutate "space before the colon in stages : and a stage condition (azure-py)" azure-py/azure-pipelines.yml 'trigger:' 'stages :\n  - stage: s\n    condition : false\n    jobs:\n      - job: x\n        steps: []\ntrigger:' static
mutate "double-quoted \"if\" key on a job (github-ts changelog)" github-ts/.github/workflows/ci.yml "  changelog:\n    if: github.event_name == 'pull_request'" '  changelog:\n    "if": false' static
mutate "single-quoted 'if' key on a job (github-py)" github-py/.github/workflows/ci.yml '    timeout-minutes: 20\n' "    timeout-minutes: 20\n    'if': false\n" static
mutate "space before the colon in if : false on a job (github-py)" github-py/.github/workflows/ci.yml '    timeout-minutes: 20\n' '    timeout-minutes: 20\n    if : false\n' static
mutate "job key at column 6 after -   job: with a condition (azure-ts)" azure-ts/azure-pipelines.yml '  - job: coverage\n' '  -   job: zz\n      condition: false\n      steps: []\n  - job: coverage\n' static
mutate "duplicate if key hiding a forbidden value (github-ts changelog)" github-ts/.github/workflows/ci.yml "  changelog:\n    if: github.event_name == 'pull_request'" "  changelog:\n    if: false\n    if: github.event_name == 'pull_request'" static
mutate "merge key giving a job if: false (github-ts)" github-ts/.github/workflows/ci.yml 'jobs:\n' 'jobs:\n  base: &off\n    if: false\n  merged:\n    <<: *off\n' static
mutate "merge key in a job mapping (github-ts changelog)" github-ts/.github/workflows/ci.yml "  changelog:\n    if: github.event_name == 'pull_request'" "  changelog:\n    <<: {if: false}" static
mutate "empty jobs mapping (github-py)" github-py/.github/workflows/ci.yml 'jobs:\n  # gates, lint' 'jobs: {}\nx-unused:\n  # gates, lint' static
mutate "empty jobs list (azure-py)" azure-py/azure-pipelines.yml 'jobs:\n  - job: gates\n' 'jobs: []\nx-unused:\n  - job: gates\n' static
mutate "empty stages list and no jobs (azure-ts)" azure-ts/azure-pipelines.yml 'jobs:\n' 'stages: []\nx-unused:\n' static
mutate "condition: false on the secrets step (azure gates)" azure/azure-pipelines/protostar-gates.yml '    displayName: Secret scan (gitleaks CLI, checksum-verified)' '    condition: false\n    displayName: Secret scan (gitleaks CLI, checksum-verified)' static
mutate "enabled: false on the dependency step (azure gates)" azure/azure-pipelines/protostar-gates.yml '    displayName: Dependency audit (high/critical; allowlist .claude/dep-audit-allow.txt)' '    enabled: false\n    displayName: Dependency audit (high/critical; allowlist .claude/dep-audit-allow.txt)' static
mutate "quoted \"condition\" on the secrets step (azure gates)" azure/azure-pipelines/protostar-gates.yml '    displayName: Secret scan (gitleaks CLI, checksum-verified)' '    "condition": false\n    displayName: Secret scan (gitleaks CLI, checksum-verified)' static
mutate "continueOnError on the changelog step (azure gates)" azure/azure-pipelines/protostar-gates.yml '    displayName: Changelog gate' '    continueOnError: true\n    displayName: Changelog gate' static
mutate "step-level if: false on Dependency audit (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Dependency audit' '      - if: false\n        name: Dependency audit' static
mutate "step-level if: false on Harness integrity (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Harness integrity' '      - if: false\n        name: Harness integrity' static
mutate "step-level if: false on Secret scan (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Secret scan' '      - if: false\n        name: Secret scan' static
mutate "step-level if: false on Require one blob report per shard (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Require every planned shard report' '      - if: false\n        name: Require every planned shard report' static
mutate "step-level if: false on the Tests step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Tests (shard' '      - if: false\n        name: Tests (shard' static
mutate "step-level if: false on the changelog step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Require CHANGELOG for src changes' '      - if: false\n        name: Require CHANGELOG for src changes' static
mutate "step-level if: false on the docs check step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Docs check (links and paths in README.md, AGENTS.md, docs/)' '      - if: false\n        name: Docs check (links and paths in README.md, AGENTS.md, docs/)' static
mutate "step-level if: false on the comment step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Comments (no change narration' '      - if: false\n        name: Comments (no change narration' static
mutate "step-level if: false on Dependency audit (github-py)" github-py/.github/workflows/ci.yml '      - name: Dependency audit' '      - if: false\n        name: Dependency audit' static
mutate "step-level if: false on Secret scan (github-py)" github-py/.github/workflows/ci.yml '      - name: Secret scan' '      - if: false\n        name: Secret scan' static
mutate "step-level if: false on the Tests step (github-py)" github-py/.github/workflows/ci.yml '      - name: Tests (serial' '      - if: false\n        name: Tests (serial' static
mutate "step-level if: false on the changelog step (github-py)" github-py/.github/workflows/ci.yml '      - name: Require CHANGELOG for src changes' '      - if: false\n        name: Require CHANGELOG for src changes' static
mutate "enabled: false on the merge step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Merge shard reports (one run' '        enabled: false\n        displayName: Merge shard reports (one run' static
mutate "enabled: false on the diff-cover step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Changed-line coverage' '        enabled: false\n        displayName: Changed-line coverage' static
mutate "enabled: false on the diff-cover step (azure-py)" azure-py/azure-pipelines.yml '        displayName: Changed-line coverage' '        enabled: false\n        displayName: Changed-line coverage' static
mutate "condition: false on Assert all shard reports present (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Require every planned shard report' '        condition: false\n        displayName: Require every planned shard report' static
mutate "condition: false on the Tests step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Tests (this shard' '        condition: false\n        displayName: Tests (this shard' static
mutate "continueOnError: true on the Tests step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Tests (this shard' '        continueOnError: true\n        displayName: Tests (this shard' static
mutate "condition: false on the Tests step (azure-py)" azure-py/azure-pipelines.yml '        displayName: Tests with coverage' '        condition: false\n        displayName: Tests with coverage' static
mutate "timeoutInMinutes: 0 on the Tests step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Tests (this shard' '        timeoutInMinutes: 0\n        displayName: Tests (this shard' static
mutate "job-level continue-on-error (github-ts coverage)" github-ts/.github/workflows/ci.yml '  coverage:\n    needs: test\n' '  coverage:\n    continue-on-error: true\n    needs: test\n' static
mutate "job-level continueOnError (azure-py gates)" azure-py/azure-pipelines.yml '  - job: gates\n' '  - job: gates\n    continueOnError: true\n' static
mutate "step include of an unchecked template (azure-py)" azure-py/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml' '      - template: azure-pipelines/other.yml' static
mutate "if on the setup-uv step (github-py)" github-py/.github/workflows/ci.yml "      - uses: astral-sh/setup-uv@" "      - if: hashFiles('uv.lock') != ''\n        uses: astral-sh/setup-uv@" static
mutate "continue-on-error on the setup-uv step (github-py)" github-py/.github/workflows/ci.yml "      - uses: astral-sh/setup-uv@" "      - continue-on-error: true\n        uses: astral-sh/setup-uv@" static
mutate "join job if changed from always() (github-py)" github-py/.github/workflows/ci.yml "    if: always()\n" "    if: success()\n" static
mutate "join job if: always() on another job (github-py)" github-py/.github/workflows/ci.yml "  gates:\n    runs-on: ubuntu-latest\n" "  gates:\n    if: always()\n    runs-on: ubuntu-latest\n" static
mutate "join job drops a needed job (github-py)" github-py/.github/workflows/ci.yml "needs: [gates, lint, tests]" "needs: [gates, lint]" static
# shellcheck disable=SC2016
mutate "join job accepts skipped results (github-py)" github-py/.github/workflows/ci.yml 'if [ "$r" != success ]' 'if [ "$r" = failure ]' static
# shellcheck disable=SC2016
mutate "join job passes on empty results (github-py)" github-py/.github/workflows/ci.yml 'if [ -z "$RESULTS" ]; then echo "::error::no job results to check"; exit 1; fi' 'true' static
mutate "tests job dropped from the pipeline (azure-py)" azure-py/azure-pipelines.yml '  - job: tests\n' '  - job: other\n' static
mutate "secret scan deleted (github-ts)" github-ts/.github/workflows/ci.yml "      - name: Secret scan (gitleaks CLI, checksum-verified)\\n        env:\\n          BASE_REF: \${{ github.base_ref }}\\n        run: bash .claude/ci-gates.sh secrets \"\$BASE_REF\"\\n" "" static
mutate "dependency audit deleted (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Dependency audit (high/critical; allowlist .claude/dep-audit-allow.txt)\n        run: bash .claude/ci-gates.sh deps\n' '' static
mutate "harness integrity deleted (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Harness integrity\n        run: bash .claude/verify-harness.sh\n' '' static
mutate "secret scan deleted (azure gates)" azure/azure-pipelines/protostar-gates.yml "  - bash: bash .claude/ci-gates.sh secrets \"\${SYSTEM_PULLREQUEST_TARGETBRANCH:-}\"\\n    displayName: Secret scan (gitleaks CLI, checksum-verified)\\n" "" static
mutate "harness integrity deleted (azure gates)" azure/azure-pipelines/protostar-gates.yml '  - bash: bash .claude/verify-harness.sh\n    displayName: Harness integrity\n' '' static
mutate "docs check deleted (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Docs check (links and paths in README.md, AGENTS.md, docs/)\n        run: bash scripts/check-docs.sh\n' '' static
mutate "docs check deleted (github-py)" github-py/.github/workflows/ci.yml '      - name: Docs check (links and paths in README.md, AGENTS.md, docs/)\n        run: bash scripts/check-docs.sh\n' '' static
mutate "docs check deleted (azure gates)" azure/azure-pipelines/protostar-gates.yml '  - bash: bash scripts/check-docs.sh\n    displayName: Docs check (links and paths in README.md, AGENTS.md, docs/)\n' '' static
mutate "test budget deleted (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Test budget (test code <= 35 lines per 100 source lines, ADR-0001)\n        run: bash .claude/ci-gates.sh testbudget\n' '' static
mutate "test budget deleted (github-py)" github-py/.github/workflows/ci.yml '      - name: Test budget (test code <= 35 lines per 100 source lines, ADR-0001)\n        run: bash .claude/ci-gates.sh testbudget\n' '' static
mutate "test budget deleted (azure gates)" azure/azure-pipelines/protostar-gates.yml '  - bash: bash .claude/ci-gates.sh testbudget\n    displayName: Test budget (test code <= 35 lines per 100 source lines, ADR-0001)\n' '' static
mutate "test budget made non-failing (github-py)" github-py/.github/workflows/ci.yml 'run: bash .claude/ci-gates.sh testbudget' 'run: bash .claude/ci-gates.sh testbudget || true' static
mutate "docs check made non-failing (github-ts)" github-ts/.github/workflows/ci.yml 'run: bash scripts/check-docs.sh' 'run: bash scripts/check-docs.sh || true' static
mutate "shard upload step deleted (azure-ts)" azure-ts/azure-pipelines.yml '      - task: PublishPipelineArtifact@1\n        inputs: { targetPath: shard, artifact: "vitest-shard-$(shard)" }\n        displayName: Publish shard report\n' "" static "required gate 'shard upload'"
mutate "needs removed from coverage (github-ts)" github-ts/.github/workflows/ci.yml '  coverage:\n    needs: test\n' '  coverage:\n' static
mutate "dependsOn removed from coverage (azure-ts)" azure-ts/azure-pipelines.yml '    dependsOn: test\n' '' static
mutate "set +e prefixed to the Tests command (github-ts)" github-ts/.github/workflows/ci.yml 'pnpm exec vitest run --coverage --coverage.thresholds.lines=0 --coverage.thresholds.branches=0 --reporter=default' 'set +e; pnpm exec vitest run --coverage --coverage.thresholds.lines=0 --coverage.thresholds.branches=0 --reporter=default' static
for flag in lines branches; do
  mutate "plan-less shard command loses --coverage.thresholds.$flag=0 (github-ts)" github-ts/.github/workflows/ci.yml "--coverage.thresholds.$flag=0 " '' static
  mutate "plan-less shard command loses --coverage.thresholds.$flag=0 (azure-ts)" azure-ts/azure-pipelines.yml "--coverage.thresholds.$flag=0 " '' static
done
mutate "&& exit 0 appended to the Tests command (github-ts)" github-ts/.github/workflows/ci.yml '--shard="$SHARD/$count"\n' '--shard="$SHARD/$count" && exit 0\n' static
mutate "shell: bash {0} on the dependency audit (github-ts)" github-ts/.github/workflows/ci.yml '        run: bash .claude/ci-gates.sh deps\n' '        run: bash .claude/ci-gates.sh deps\n        shell: bash {0}\n' static
mutate "dependency audit run replaced by echo skip (github-ts)" github-ts/.github/workflows/ci.yml 'run: bash .claude/ci-gates.sh deps' 'run: echo skip' static
mutate "extra needs edge on test (github-ts)" github-ts/.github/workflows/ci.yml '  test:\n    runs-on: ubuntu-latest\n' '  test:\n    needs: quality\n    runs-on: ubuntu-latest\n' static "job test must have needs"
mutate "unlisted extra job (github-py)" github-py/.github/workflows/ci.yml '  changelog:\n' '  extra:\n    runs-on: ubuntu-latest\n    steps: []\n  changelog:\n' static
mutate "gates include removed from the quality job (azure-py)" azure-py/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml\n' '' static
mutate "flow-style job mapping with a forbidden if (github-ts coverage)" github-ts/.github/workflows/ci.yml '  coverage:\n    needs: test\n' '  coverage: { needs: test, if: false }\n  extra:\n    needs: test\n' static
mutate "if-no-files-found: ignore on the shard upload (github-ts)" github-ts/.github/workflows/ci.yml 'if-no-files-found: error' 'if-no-files-found: ignore' static
mutate "if-no-files-found removed from the shard upload (github-ts)" github-ts/.github/workflows/ci.yml '          if-no-files-found: error\n' '' static
mutate "jscpd step replaced (github-ts)" github-ts/.github/workflows/ci.yml 'run: bash scripts/check-shared-gates.sh duplication' 'run: echo skipped' static
mutate "jscpd version unquoted, the SC2086 finding (github-py)" github-py/.github/workflows/ci.yml "npx --yes \"jscpd@\${JSCPD_VERSION}\"" "npx --yes jscpd@\${JSCPD_VERSION}" static "must be quoted"
mutate "jscpd version unquoted, the SC2086 finding (azure-py)" azure-py/azure-pipelines.yml "npx --yes \"jscpd@\$(JSCPD_VERSION)\"" "npx --yes jscpd@\$(JSCPD_VERSION)" static "must be quoted"
mutate "TC_LOCAL_RUN set on the diffcover step (github-py)" github-py/.github/workflows/ci.yml "run: bash .claude/ci-gates.sh diffcover \"\$BASE_REF\"" "run: TC_LOCAL_RUN=1 bash .claude/ci-gates.sh diffcover \"\$BASE_REF\"" static "never set TC_LOCAL_RUN"
mutate "TC_LOCAL_RUN set on the diffcover step (azure-ts)" azure-ts/azure-pipelines.yml '          bash .claude/ci-gates.sh diffcover' '          TC_LOCAL_RUN=1 bash .claude/ci-gates.sh diffcover' static "never set TC_LOCAL_RUN"
mutate "jscpd step replaced (github-py)" github-py/.github/workflows/ci.yml 'npx --yes "jscpd@' 'echo skipped #' static
mutate "jscpd step replaced (azure-ts)" azure-ts/azure-pipelines.yml '- bash: bash scripts/check-shared-gates.sh duplication' '- bash: echo skipped' static
mutate "jscpd step replaced (azure-py)" azure-py/azure-pipelines.yml 'npx --yes "jscpd@' 'echo skipped #' static
mutate "jscpd version range instead of exact (azure-py)" azure-py/azure-pipelines.yml 'JSCPD_VERSION: "5.4.3"' 'JSCPD_VERSION: "^5"' static
mutate "supplychain step removed (github-py)" github-py/.github/workflows/ci.yml 'run: bash .claude/ci-gates.sh supplychain' 'run: echo skipped' static
mutate "supplychain step removed (azure gates, used by azure-ts and azure-py)" azure/azure-pipelines/protostar-gates.yml 'bash .claude/ci-gates.sh supplychain' 'echo skipped' static

# 6b. pinned step options, defaults, step order, shard matrix, gate-include parameters
mutate "working-directory on the diff-cover step (github-ts)" github-ts/.github/workflows/ci.yml '      - name: Changed-line coverage (>= 80%)\n        env:' '      - name: Changed-line coverage (>= 80%)\n        working-directory: docs\n        env:' static "differ from the pinned ordered list"
mutate "env added on the tests step (github-py)" github-py/.github/workflows/ci.yml '      - name: Tests (serial; pytest-cov writes coverage.xml)\n' '      - name: Tests (serial; pytest-cov writes coverage.xml)\n        env: { PYTEST_ADDOPTS: --co }\n' static "differ from the pinned ordered list"
mutate "workingDirectory on the diff-cover step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Changed-line coverage (>= 80%)' '        workingDirectory: docs\n        displayName: Changed-line coverage (>= 80%)' static "differ from the pinned ordered list"
mutate "count comparison neutered (github-ts)" github-ts/.github/workflows/ci.yml "process.exit(ok ? 0 : 1);" "process.exit(0);" static "required gate 'test count equality'"
mutate "|| true on the merge command (azure-ts)" azure-ts/azure-pipelines.yml "outputFile.json=report/merged.json" "outputFile.json=report/merged.json || true" static
mutate "|| true on the merged report step (github-ts)" github-ts/.github/workflows/ci.yml "outputFile.json=report/merged.json" "outputFile.json=report/merged.json || true" static
mutate "target on the merge step (azure-ts)" azure-ts/azure-pipelines.yml '        displayName: Merge shard reports (one run' '        target: host\n        displayName: Merge shard reports (one run' static "differ from the pinned ordered list"
mutate "LABELS env changed on the changelog gate (azure gates)" "azure/azure-pipelines/protostar-gates.yml" "    displayName: Changelog gate\n    env: { LABELS: \$(LABELS) }" "    displayName: Changelog gate\n    env: { LABELS: skip-changelog }" "static" "differ from the pinned ordered list"
mutate "workflow-level defaults with a working-directory (github-ts)" github-ts/.github/workflows/ci.yml 'permissions: { contents: read }\n' 'permissions: { contents: read }\ndefaults:\n  run:\n    working-directory: docs\n' static "workflow-level defaults"
mutate "job-level defaults with a working-directory (github-py gates)" github-py/.github/workflows/ci.yml '  gates:\n    runs-on: ubuntu-latest\n' '  gates:\n    defaults:\n      run:\n        working-directory: docs\n    runs-on: ubuntu-latest\n' static "key defaults must be None"
mutate "job-level env added to the coverage job (github-ts)" github-ts/.github/workflows/ci.yml '  coverage:\n    needs: test\n' '  coverage:\n    env: { BASE_REF: HEAD }\n    needs: test\n' static "key env must be None"
mutate "step inserted before the first gate (github-ts quality)" github-ts/.github/workflows/ci.yml '      - name: Dependency audit (high/critical; allowlist .claude/dep-audit-allow.txt)\n        run: bash .claude/ci-gates.sh deps\n' '      - run: echo "{}" > .claude/dep-audit-allow.txt\n      - name: Dependency audit (high/critical; allowlist .claude/dep-audit-allow.txt)\n        run: bash .claude/ci-gates.sh deps\n' static "differ from the pinned ordered list"
mutate "step inserted between install and the gates (azure-py)" azure-py/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml\n' '      - bash: rm -f .jscpd.json\n      - template: azure-pipelines/protostar-gates.yml\n' static "differ from the pinned ordered list"
mutate "gates reordered (azure gates, harness integrity after secret scan)" "azure/azure-pipelines/protostar-gates.yml" "  - bash: bash .claude/verify-harness.sh\n    displayName: Harness integrity\n  - bash: bash scripts/check-docs.sh\n    displayName: Docs check (links and paths in README.md, AGENTS.md, docs/)\n  - bash: bash .claude/ci-gates.sh testbudget\n    displayName: Test budget (test code <= 35 lines per 100 source lines, ADR-0001)\n  - bash: bash .claude/ci-gates.sh secrets \"\${SYSTEM_PULLREQUEST_TARGETBRANCH:-}\"\n    displayName: Secret scan (gitleaks CLI, checksum-verified)\n" "  - bash: bash scripts/check-docs.sh\n    displayName: Docs check (links and paths in README.md, AGENTS.md, docs/)\n  - bash: bash .claude/ci-gates.sh testbudget\n    displayName: Test budget (test code <= 35 lines per 100 source lines, ADR-0001)\n  - bash: bash .claude/ci-gates.sh secrets \"\${SYSTEM_PULLREQUEST_TARGETBRANCH:-}\"\n    displayName: Secret scan (gitleaks CLI, checksum-verified)\n  - bash: bash .claude/verify-harness.sh\n    displayName: Harness integrity\n" "static" "differ from the pinned ordered list"
mutate "gates reordered (github-py, secret scan before tests)" "github-py/.github/workflows/ci.yml" "      # PR: the PR's commits; push: full history\n      - name: Secret scan (gitleaks CLI, checksum-verified)\n        env:\n          BASE_REF: \${{ github.base_ref }}\n        run: bash .claude/ci-gates.sh secrets \"\$BASE_REF\"\n" "" "static"
mutate "shorter shard list (github-ts)" "github-ts/.github/workflows/ci.yml" "shard: [1, 2, 3, 4]" "shard: [1]" "static" "key strategy must be"
mutate "shorter shard matrix (azure-ts)" "azure-ts/azure-pipelines.yml" '        shard4: { shard: "4" }\n' "" "static" "key strategy must be"
mutate "constant shard count restored, larger than the file count (github-ts)" github-ts/.github/workflows/ci.yml 'count=$(( files < SHARD_MAX ? files : SHARD_MAX ))' 'count=$SHARD_MAX' static "required gate 'tests'"
mutate "constant shard count restored, larger than the file count (azure-ts)" azure-ts/azure-pipelines.yml 'count=$(( files < $(shardMax) ? files : $(shardMax) ))' 'count=$(shardMax)' static "required gate 'tests'"
mutate "empty shard count allowed (github-ts)" github-ts/.github/workflows/ci.yml "''|*[!0-9]*|0*|??????????*)" "*[!0-9]*|0*|??????????*)" static "required gate 'shard require'"
mutate "oversized shard count allowed (github-ts)" github-ts/.github/workflows/ci.yml "|0*|??????????*)" "|0*)" static "required gate 'shard require'"
mutate "empty shard count allowed (azure-ts)" azure-ts/azure-pipelines.yml "''|*[!0-9]*|0*|??????????*)" "*[!0-9]*|0*|??????????*)" static "required gate 'shard require'"
mutate "oversized shard count allowed (azure-ts)" azure-ts/azure-pipelines.yml "|0*|??????????*)" "|0*)" static "required gate 'shard require'"
mutate "zero test files no longer fails the shard (github-ts)" github-ts/.github/workflows/ci.yml "''|*[!0-9]*|0*)" "''|*[!0-9]*)" static "required gate 'tests'"
mutate "zero test files no longer fails the shard (azure-ts)" azure-ts/azure-pipelines.yml "''|*[!0-9]*|0*)" "''|*[!0-9]*)" static "required gate 'tests'"
mutate "parameters passed to the gates include (azure-ts)" azure-ts/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml\n' '      - template: azure-pipelines/protostar-gates.yml\n        parameters: { skipDeps: true }\n' static "differ from the pinned ordered list"
mutate "parameters passed to the gates include (azure-py)" azure-py/azure-pipelines.yml '      - template: azure-pipelines/protostar-gates.yml\n' '      - template: azure-pipelines/protostar-gates.yml\n        parameters: { runDeps: false }\n' static "differ from the pinned ordered list"
mutate "parameters block declared in the gates include" azure/azure-pipelines/protostar-gates.yml 'steps:\n' 'parameters:\n  - name: runDeps\n    default: true\nsteps:\n' static "only a steps list"

# 6c. supply chain: SHA pins, least-privilege token, no pull_request_target, no secret output, dependency review
mutate "action pinned by tag instead of SHA (github-ts)" github-ts/.github/workflows/ci.yml 'uses: actions/setup-node@949feb2413d6458794dcd2491c4babbbce0c15c1 # v7.1.0' 'uses: actions/setup-node@v7' static "full commit SHA"
mutate "SHA pin without a version comment (github-py)" github-py/.github/workflows/ci.yml 'actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0 # v7.1.0' 'actions/setup-python@6d4fd22b20465ccc0f7354476588e8df7c9ca0e0' static "full commit SHA"
mutate "workflow permissions raised to write (github-ts)" github-ts/.github/workflows/ci.yml 'permissions: { contents: read }' 'permissions: { contents: write }' static "permissions must be exactly"
mutate "workflow permissions removed (github-py)" github-py/.github/workflows/ci.yml 'permissions: { contents: read }\n' '' static "permissions must be exactly"
mutate "pull_request branches narrowed (github-ts)" github-ts/.github/workflows/ci.yml '  pull_request: { branches: [main, uat, develop] }' '  pull_request: { branches: [main] }' static "workflow triggers must be exactly"
mutate "pull_request paths-ignore added (github-py)" github-py/.github/workflows/ci.yml '  pull_request: { branches: [main, uat, develop] }' '  pull_request: { branches: [main, uat, develop], paths-ignore: ["src/**"] }' static "workflow triggers must be exactly"
mutate "push trigger widened to every branch (github-ts)" github-ts/.github/workflows/ci.yml '  push: { branches: [main] }' '  push: { branches: [main, feature] }' static "workflow triggers must be exactly"
mutate "azure pr branches narrowed (azure-ts)" azure-ts/azure-pipelines.yml 'branches: { include: [main, uat, develop] }' 'branches: { include: [main] }' static "pr must be exactly"
mutate "azure pr switched off (azure-py)" azure-py/azure-pipelines.yml 'pr:\n  branches: { include: [main, uat, develop] }' 'pr: none' static "pr must be exactly"
mutate "azure trigger paths exclude added (azure-ts)" azure-ts/azure-pipelines.yml 'trigger:\n  branches: { include: [main] }' 'trigger:\n  branches: { include: [main] }\n  paths: { exclude: [src] }' static "trigger must be exactly"
mutate "pull_request_target trigger (github-ts)" github-ts/.github/workflows/ci.yml '  pull_request: { branches: [main, uat, develop] }' '  pull_request_target: { branches: [main, uat, develop] }' static "pull_request_target"
mutate "secret echoed in a run step (github-py)" "github-py/.github/workflows/ci.yml" "        run: bash .claude/ci-gates.sh supplychain" "        run: bash .claude/ci-gates.sh supplychain && echo \"\${{ secrets.DEPLOY_TOKEN }}\"" "static" "secret in run"
mutate "dependency-review job removed (github-ts)" github-ts/.github/workflows/ci.yml '  dependency-review:\n    if: github.event_name == '"'"'pull_request'"'"'\n    runs-on: ubuntu-latest\n    timeout-minutes: 5\n    steps:\n      # fails the PR when it adds a dependency with a high or critical advisory\n      - uses: actions/dependency-review-action@a1d282b36b6f3519aa1f3fc636f609c47dddb294 # v5.0.0\n        with: { fail-on-severity: high }\n' '' static "required job dependency-review is missing"
mutate "dependency-review threshold lowered to critical (github-py)" github-py/.github/workflows/ci.yml 'fail-on-severity: high' 'fail-on-severity: critical' static "differ from the pinned ordered list"
mutate "dependency-review warn-only (github-ts)" github-ts/.github/workflows/ci.yml 'with: { fail-on-severity: high }' 'with: { fail-on-severity: high, warn-only: true }' static "differ from the pinned ordered list"
mutate "dependency-review action swapped for echo (github-py)" github-py/.github/workflows/ci.yml 'uses: actions/dependency-review-action@a1d282b36b6f3519aa1f3fc636f609c47dddb294 # v5.0.0\n        with: { fail-on-severity: high }' 'run: echo skipped' static "dependency review at high"

# 9. Dependabot templates: version 2, the stack's ecosystem plus github-actions, weekly, minor and patch grouped
dependabot_check() { # dependabot_check <template-ci dir>
  python3 - "$1" <<'PY'
import sys
import yaml
want = {"github-ts": "npm", "github-py": "pip"}
bad = []
for host, eco in want.items():
    rel = f"{sys.argv[1]}/{host}/.github/dependabot.yml"
    try:
        doc = yaml.safe_load(open(rel))
    except (OSError, yaml.YAMLError) as e:
        bad.append(f"{rel}: unreadable: {e}")
        continue
    ups = doc.get("updates") if isinstance(doc, dict) else None
    if not isinstance(doc, dict) or doc.get("version") != 2 or not isinstance(ups, list):
        bad.append(f"{rel}: expected version 2 and an updates list")
        continue
    if sorted(u.get("package-ecosystem") for u in ups if isinstance(u, dict)) != sorted([eco, "github-actions"]):
        bad.append(f"{rel}: updates must cover exactly {eco} and github-actions")
    for u in ups:
        if not isinstance(u, dict):
            continue
        grp = (u.get("groups") or {}).get("minor-and-patch") or {}
        if (u.get("schedule") or {}).get("interval") != "weekly" or u.get("directory") != "/":
            bad.append(f"{rel}: {u.get('package-ecosystem')} must update / weekly")
        if sorted(grp.get("update-types") or []) != ["minor", "patch"] or grp.get("patterns") != ["*"]:
            bad.append(f"{rel}: {u.get('package-ecosystem')} must group minor and patch updates over *")
        if set(u) != {"package-ecosystem", "directory", "schedule", "groups", "cooldown"}:
            bad.append(f"{rel}: {u.get('package-ecosystem')} may only set package-ecosystem, directory, schedule, groups and cooldown, found {sorted(map(str, u))}")
        if u.get("cooldown") != {"default-days": 7}:
            bad.append(f"{rel}: {u.get('package-ecosystem')} needs cooldown: {{ default-days: 7 }} so a fresh release waits before it is proposed")
        if u.get("schedule") != {"interval": "weekly"} or set(u.get("groups") or {}) != {"minor-and-patch"} or set(grp) != {"patterns", "update-types"}:
            bad.append(f"{rel}: {u.get('package-ecosystem')} schedule and groups may hold nothing beyond weekly and the minor-and-patch group")
    if set(doc) != {"version", "updates"}:
        bad.append(f"{rel}: only version and updates are allowed at the top level, found {sorted(map(str, doc))}")
print("\n".join(bad))
sys.exit(1 if bad else 0)
PY
}
if out=$(dependabot_check "$CI_DIR" 2>&1); then ok "dependabot templates: stack ecosystem plus github-actions, weekly, minor and patch grouped"; else bad "dependabot templates drifted: $out"; fi
dep_mutate() { # dep_mutate <label> <host> <old> <new>
  rm -rf "$T/mut" && cp -R "$CI_DIR" "$T/mut"
  python3 - "$T/mut/$2/.github/dependabot.yml" "$3" "$4" <<'PY'
import sys
p, old, new = sys.argv[1], sys.argv[2].replace("\\n", "\n"), sys.argv[3].replace("\\n", "\n")
s = open(p).read()
if old not in s:
    sys.exit("mutation target not found: " + old)
open(p, "w").write(s.replace(old, new))
PY
  if out=$(dependabot_check "$T/mut" 2>&1); then bad "mutation not caught: $1"; else ok "mutation caught: $1 -> $(head -1 <<<"$out")"; fi
}
dep_mutate "github-actions ecosystem removed (github-ts)" github-ts '  - package-ecosystem: github-actions' '  - package-ecosystem: docker'
dep_mutate "daily instead of weekly (github-py)" github-py 'interval: weekly' 'interval: daily'
dep_mutate "major updates grouped (github-ts)" github-ts 'update-types: [minor, patch]' 'update-types: [minor, patch, major]'
dep_mutate "open-pull-requests-limit 0 (github-ts)" github-ts '  - package-ecosystem: npm\n    directory: /' '  - package-ecosystem: npm\n    open-pull-requests-limit: 0\n    directory: /'
dep_mutate "ignore list added (github-py)" github-py '  - package-ecosystem: pip\n    directory: /' '  - package-ecosystem: pip\n    ignore:\n      - dependency-name: "*"\n    directory: /'
dep_mutate "ignore added to github-actions (github-ts)" github-ts '  - package-ecosystem: github-actions\n    directory: /' '  - package-ecosystem: github-actions\n    ignore:\n      - dependency-name: "*"\n    directory: /'
dep_mutate "extra top-level key (github-py)" github-py 'version: 2' 'version: 2\nregistries: {}'
dep_mutate "cooldown removed (github-ts)" github-ts '    cooldown: { default-days: 7 }\n    groups' '    groups'
dep_mutate "cooldown shortened to 1 day (github-py)" github-py 'default-days: 7' 'default-days: 1'
dep_mutate "schedule day added (github-ts)" github-ts 'schedule: { interval: weekly }' 'schedule: { interval: weekly, day: sunday }'
dep_mutate "stack ecosystem changed (github-py)" github-py 'package-ecosystem: pip' 'package-ecosystem: npm'

# 7. passWithNoTests must not appear anywhere in the seeded templates (it would let a project with no test files pass).
# Vitest itself fails a shard that gets no file (--shard=i/N with N above the file count), so each shard derives N
# from the project: min(4, test files), runs nothing above N, and fails when there are no test files.
nopass_check() { # nopass_check <scaffold dir>
  local hits
  # A use is the CLI flag or the key given a value (key: v, key = v, "key": v, ['key']: v). A bare mention, such as
  # the key name in gate-ratchet.sh's own list of Vitest keys, is not a use.
  hits=$(grep -rIn -E -e '--passWithNoTests' -e "passWithNoTests[]\"']*[[:space:]]*[:=]" "$1" 2>/dev/null | grep '/template' || true)
  if [[ -n "$hits" ]]; then echo "$hits"; return 1; fi
}
if out=$(nopass_check "$REPO_ROOT/skills/scaffold" 2>&1); then ok "no passWithNoTests in any template"; else bad "passWithNoTests found in a template: $out"; fi
nopass_mutate() { # nopass_mutate <label> <source file> <old> <new>; copies one template file into a scratch tree
  local label=$1 src=$2 d="$T/np/x/template"
  rm -rf "$T/np" && mkdir -p "$d" && cp "$REPO_ROOT/$src" "$d/$(basename "$src")"
  python3 - "$d/$(basename "$src")" "$3" "$4" <<'PY'
import sys
p, old, new = sys.argv[1:4]
s = open(p).read()
if old not in s:
    sys.exit("mutation target not found: " + old)
open(p, "w").write(s.replace(old, new, 1))
PY
  if out=$(nopass_check "$T/np" 2>&1); then bad "mutation not caught: $label"; else ok "mutation caught: $label -> $(head -1 <<<"$out")"; fi
}
nopass_mutate "passWithNoTests: true in vitest.config.ts" skills/scaffold/nestjs/template/vitest.config.mts 'test: {' 'test: { passWithNoTests: true,'
nopass_mutate "--passWithNoTests in a package.json script" skills/scaffold/nestjs/template/package.json '"test": "vitest --run' '"test": "vitest --run --passWithNoTests'

# 8. Python lint scope: CI and the lefthook pre-push gate check the same paths (src/ and test/)
py_scope_check() { # py_scope_check <template-ci dir> <run-verify.sh> <lefthook.yml>
  local f
  for f in "$1/github-py/.github/workflows/ci.yml" "$1/azure-py/azure-pipelines.yml"; do
    grep -qF "ruff check src/ \"\${t[@]}\" && ruff format --check src/ \"\${t[@]}\"" "$f" || { echo "$f: ruff must check src/ and the resolved test folders"; return 1; }
  done
  grep -qF "ruff check src/ \$d &&" "$2" || { echo "$2: pre-push ruff must check src/ and the resolved test folders"; return 1; }
  grep -qF "bash scripts/run-verify.sh py " "$3" || { echo "$3: the pre-push verify job must run the verify script that holds the ruff scope"; return 1; }
}
LEFTHOOK_PY="$REPO_ROOT/skills/scaffold/shared/template-py/lefthook.yml"
RUN_VERIFY="$REPO_ROOT/skills/scaffold/shared/template/scripts/run-verify.sh"
if out=$(py_scope_check "$CI_DIR" "$RUN_VERIFY" "$LEFTHOOK_PY" 2>&1); then ok "python lint scope: CI and lefthook both check src/ and the resolved test folders"; else bad "python lint scope drifted: $out"; fi
rm -rf "$T/mut" && cp -R "$CI_DIR" "$T/mut" && sed -i.bak 's#ruff check src/ "[$]{t\[@\]}" \&\&#ruff check src/ \&\&#' "$T/mut/github-py/.github/workflows/ci.yml"
if out=$(py_scope_check "$T/mut" "$RUN_VERIFY" "$LEFTHOOK_PY" 2>&1); then bad "mutation not caught: CI ruff scope narrowed to src/"; else ok "mutation caught: CI ruff scope narrowed to src/ -> $out"; fi
cp "$RUN_VERIFY" "$T/run-verify.bad" && sed -i.bak 's#ruff check src/ [$]d &&#ruff check src/ \&\&#' "$T/run-verify.bad"
if out=$(py_scope_check "$CI_DIR" "$T/run-verify.bad" "$LEFTHOOK_PY" 2>&1); then bad "mutation not caught: pre-push ruff scope narrowed to src/"; else ok "mutation caught: pre-push ruff scope narrowed to src/ -> $out"; fi
cp "$LEFTHOOK_PY" "$T/lefthook.bad" && sed -i.bak 's#bash scripts/run-verify.sh py #bash scripts/check-affected-tests.sh py #' "$T/lefthook.bad"
if out=$(py_scope_check "$CI_DIR" "$RUN_VERIFY" "$T/lefthook.bad" 2>&1); then bad "mutation not caught: pre-push verify no longer runs the verify script"; else ok "mutation caught: pre-push verify no longer runs the verify script -> $out"; fi

# 9. Gate manifest: verify-harness fails when lefthook or any CI file of a stack omits a gate listed in .claude/gates.txt
SHARED="$REPO_ROOT/skills/scaffold/shared"
gate_fixture() { # gate_fixture <dir> <ts|py> <github|azure>
  local d="$1" st="$2" host="$3" h
  rm -rf "$d" && mkdir -p "$d/.claude/hooks"
  cp "$SHARED/template/.claude/verify-harness.sh" "$d/.claude/"
  # The manifest a project of this stack gets: its tc-only blocks resolved, so a TS project has no import-layers row.
  local tcst=nestjs; [[ "$st" == py ]] && tcst=fastapi
  bash "$SHARED/strip-stack-blocks.sh" "$tcst" "$SHARED/template/.claude/gates.txt" > "$d/.claude/gates.txt" || { echo "gate_fixture: cannot strip gates.txt for $st" >&2; exit 1; }
  mkdir -p "$d/scripts" && cp "$SHARED/template/scripts/gate-ratchet.sh" "$d/scripts/gate-ratchet.sh"; cp "$SHARED/template/scripts/lib.sh" "$d/scripts/lib.sh"
  cp "$SHARED/template-$st/lefthook.yml" "$d/lefthook.yml"
  if [[ "$host" == github ]]; then
    mkdir -p "$d/.github/workflows" && cp "$CI_DIR/github-$st/.github/workflows/ci.yml" "$d/.github/workflows/ci.yml"
  else
    mkdir -p "$d/azure-pipelines" && cp "$CI_DIR/azure-$st/azure-pipelines.yml" "$d/azure-pipelines.yml"
    cp "$CI_DIR/azure/azure-pipelines/protostar-gates.yml" "$d/azure-pipelines/protostar-gates.yml"
  fi
  echo x > "$d/.claude/hooks/a.sh"
  h=$(shasum -a 256 "$d/.claude/hooks/a.sh" | cut -d' ' -f1)
  # A gate whose lefthook needle names a script must have that script registered, so the fixture registers each one.
  local entries gp gid lh ci
  entries=$(printf '"a":{"path":".claude/hooks/a.sh","origin_hash":"%s"}' "$h")
  while IFS='|' read -r gid lh ci; do
    [[ -z "$gid" || "$gid" == \#* ]] && continue
    case "$lh" in
      scripts/*|.claude/*)
        gp=${lh%% *}
        mkdir -p "$d/$(dirname "$gp")"
        [[ -f "$d/$gp" ]] || echo "$gid" > "$d/$gp"
        entries="$entries,$(printf '"%s":{"path":"%s","origin_hash":"%s"}' "$gid" "$gp" "$(shasum -a 256 "$d/$gp" | cut -d' ' -f1)")"
        ;;
    esac
  done < "$d/.claude/gates.txt"
  # verify-harness also needs the config files each gate reads registered (GATE FILE UNREGISTERED)
  for gp in scripts/check-test-count.sh .claude/allowed-licences.txt .claude/release-age-exclude.txt .claude/licence-exceptions.txt scripts/lib.sh scripts/py-env.py .claude/bundle-budget.txt .claude/change-size-exclude.txt scripts/duplicate-tests-ts.mjs scripts/assertless_tests_py.py scripts/check-comments.mjs scripts/check-comments.py; do
    mkdir -p "$d/$(dirname "$gp")"
    [[ -f "$d/$gp" ]] || echo "$gp" > "$d/$gp"
    entries="$entries,$(printf '"%s":{"path":"%s","origin_hash":"%s"}' "$gp" "$gp" "$(shasum -a 256 "$d/$gp" | cut -d' ' -f1)")"
  done
  printf '{"stack":"%s","seeded_files":{%s}}' "$tcst" "$entries" > "$d/.claude/harness.json"
  # A real scaffold commits before it verifies; verify-harness derives its enforcement layer from HEAD
  if ! { git -C "$d" init -q -b main && git -C "$d" add -A \
    && git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "chore: scaffold"; }; then
    echo "gate_fixture: fixture commit failed" >&2; exit 1
  fi
}
gate_verify() { (cd "$1" && bash .claude/verify-harness.sh 2>&1); }
for st in ts py; do
  for host in github azure; do
    gate_fixture "$T/gm" "$st" "$host"
    if out=$(gate_verify "$T/gm"); then ok "gate manifest: $st/$host lefthook and CI run every listed gate"; else bad "gate manifest: $st/$host omits a listed gate: $out"; fi
    while IFS='|' read -r gid lh ci; do
      [[ -z "$gid" || "$gid" == \#* ]] && continue
      files=(lefthook.yml)
      if [[ "$host" == github ]]; then files+=(.github/workflows/ci.yml); else files+=(azure-pipelines/protostar-gates.yml azure-pipelines.yml); fi
      for f in "${files[@]}"; do
        want=$ci; [[ "$f" == lefthook.yml ]] && want=$lh
        [[ "$want" == "-" ]] && continue
        grep -qF -- "$want" "$T/gm/$f" || continue
        gate_fixture "$T/gmm" "$st" "$host"
        sed -i.bak "s#$want#removed-gate#g" "$T/gmm/$f"
        if out=$(gate_verify "$T/gmm"); then bad "mutation not caught: $st/$host $f drops gate $gid"; else ok "mutation caught: $st/$host $f drops gate $gid"; fi
      done
    done < "$T/gm/.claude/gates.txt"
    # Dropping a keyless gate's manifest row while CI still calls it is drift: the row is the only thing that lists it.
    for g in licences sbom changesize bundle smoke; do
      grep -q "^$g|" "$SHARED/template/.claude/gates.txt" || { bad "gate manifest: $g has no row in gates.txt"; continue; }
      gate_fixture "$T/gmr" "$st" "$host"
      sed -i.bak "/^$g|/d" "$T/gmr/.claude/gates.txt"
      git -C "$T/gmr" add -A && git -C "$T/gmr" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -q -m "drop $g row"
      if out=$(gate_verify "$T/gmr"); then bad "mutation not caught: $st/$host drops the $g row from gates.txt"; else
        case "$out" in *"GATE UNLISTED: CI runs gate '$g'"*) ok "mutation caught: $st/$host drops the $g row from gates.txt" ;; *) bad "$st/$host $g row removal failed for the wrong reason: $out" ;; esac
      fi
    done
  done
done

# Python CI "Frontend folder for the bundle gate": the step script of each host runs against a scratch repo with a fake npm and pnpm.
python3 - "$CI_DIR" "$T" <<'PY3'
import sys, yaml
root, out = sys.argv[1:3]
gh = yaml.safe_load(open(f"{root}/github-py/.github/workflows/ci.yml"))["jobs"]["gates"]["steps"]
az = yaml.safe_load(open(f"{root}/azure-py/azure-pipelines.yml"))["jobs"][0]["steps"]
open(f"{out}/front-gh.sh", "w").write(next(x["run"] for x in gh if x.get("name") == "Frontend folder for the bundle gate"))
open(f"{out}/front-az.sh", "w").write(next(x["bash"] for x in az if x.get("displayName") == "Frontend folder for the bundle gate"))
PY3
mkdir -p "$T/frontbin"
printf '#!/bin/sh\necho "npm $*" >> "$FRONT_LOG"\n' > "$T/frontbin/npm"
printf '#!/bin/sh\necho "pnpm $* in ${PWD##*/}" >> "$FRONT_LOG"\n' > "$T/frontbin/pnpm"
chmod +x "$T/frontbin/npm" "$T/frontbin/pnpm"
FG=(git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false -c core.hooksPath=/dev/null)
front_repo() { # front_repo <base-rows|-> <head-rows|->; rows are printf text for .claude/gate-baseline.txt
  rm -rf "$T/front" && mkdir -p "$T/front/.claude" "$T/front/frontend"
  printf '{"packageManager":"pnpm@12.1.0+sha512.abc"}\n' > "$T/front/frontend/package.json"
  [ "$1" = - ] || printf '%b' "$1" > "$T/front/.claude/gate-baseline.txt"
  "${FG[@]}" -C "$T/front" init -q -b main && "${FG[@]}" -C "$T/front" add -A && "${FG[@]}" -C "$T/front" commit -q -m base
  "${FG[@]}" -C "$T/front" update-ref refs/remotes/origin/main HEAD
  if [ "$2" = - ]; then rm -f "$T/front/.claude/gate-baseline.txt"; else printf '%b' "$2" > "$T/front/.claude/gate-baseline.txt"; fi
}
front_run() { # front_run <gh|az> [base branch]; sets FOUT, FEC, FSET (the folder exported, empty when none) and FLOG
  : > "$T/front.log"; : > "$T/front.env"
  local v=()
  if [ "$1" = gh ]; then v=(BASE_REF="${2-main}" GITHUB_ENV="$T/front.env"); else v=(SYSTEM_PULLREQUEST_TARGETBRANCH="refs/heads/${2-main}"); fi
  FEC=0
  FOUT=$(cd "$T/front" && env "${v[@]}" FRONT_LOG="$T/front.log" PATH="$T/frontbin:$PATH" bash "$T/front-$1.sh" 2>&1) || FEC=$?
  if [ "$1" = gh ]; then FSET=$(sed -n 's/^BUNDLE_DIR=//p' "$T/front.env"); else FSET=$(printf '%s\n' "$FOUT" | sed -n 's/^##vso\[task.setvariable variable=BUNDLE_DIR\]//p'); fi
  FLOG=$(tr '\n' ';' < "$T/front.log")
}
front_is() { # front_is <label> <rc> <exported folder> <text in output>
  if [[ "$FEC" == "$2" && "$FSET" == "$3" && "$FOUT" == *"$4"* && ( -n "$3" || -z "$FLOG" ) ]]; then ok "$1"; else bad "$1: rc=$FEC folder=[$FSET] log=[$FLOG] out=$FOUT"; fi
}
ROW='bundle-size\tfrontend\t900000\n'
for h in gh az; do
  front_repo - -; front_run $h; front_is "$h frontend step: no baseline does nothing" 0 "" "No bundle-size entry"
  front_repo "$ROW" "$ROW"; front_run $h; front_is "$h frontend step: a recorded folder is installed and exported" 0 frontend ""
  if [[ "$FLOG" == "npm install -g pnpm@12.1.0;pnpm install --frozen-lockfile in frontend;" ]]; then ok "$h frontend step: pinned pnpm, frozen install in the folder"; else bad "$h frontend step: install log [$FLOG]"; fi
  front_repo "$ROW" -; front_run $h; front_is "$h frontend step: an entry dropped by the change still counts" 0 frontend ""
  front_repo "$ROW" "# empty\n"; rm -rf "$T/front/frontend"; front_run $h; front_is "$h frontend step: a removed frontend folder is skipped" 0 "" "was removed"
  front_repo - "$ROW"; rm -rf "$T/front/frontend"; front_run $h; front_is "$h frontend step: a current entry naming a missing folder fails" 1 "" "must name one frontend folder"
  for bad_dir in ../front /tmp 'a b' 'x;touch y' 'frontend/..' '-C'; do
    front_repo - "bundle-size\t$bad_dir\t1\n"; front_run $h; front_is "$h frontend step: folder [$bad_dir] is refused" 1 "" "must name one frontend folder"
  done
  front_repo - "$ROW"'bundle-size\tother\t1\n'; front_run $h; front_is "$h frontend step: two folders are refused" 1 "" "must name one frontend folder"
  front_repo - 'bundle-size\tlink\t1\n'; ln -s frontend "$T/front/link"; front_run $h; front_is "$h frontend step: a symlinked folder is refused" 1 "" "must name one frontend folder"
  front_repo - "$ROW"; printf '{}\n' > "$T/front/frontend/package.json"; front_run $h; front_is "$h frontend step: no exact packageManager is refused" 1 "" "needs an exact packageManager"
  front_repo - "$ROW"; front_run $h gone; front_is "$h frontend step: a base branch that is not fetched fails" 1 "" "origin/gone not found"
  front_repo - "$ROW"; front_run $h ""; front_is "$h frontend step: a push build reads origin/main" 0 frontend ""
done

# Python CI "Frontend packages for the dead-code gate": installs every folder check-dead-code.sh checks with knip, and no other.
python3 - "$CI_DIR" "$T" <<'PY4'
import sys, yaml
root, out = sys.argv[1:3]
gh = yaml.safe_load(open(f"{root}/github-py/.github/workflows/ci.yml"))["jobs"]["lint"]["steps"]
az = next(j for j in yaml.safe_load(open(f"{root}/azure-py/azure-pipelines.yml"))["jobs"] if j["job"] == "lint")["steps"]
open(f"{out}/knip-gh.sh", "w").write(next(x["run"] for x in gh if x.get("name") == "Frontend packages for the dead-code gate"))
open(f"{out}/knip-az.sh", "w").write(next(x["bash"] for x in az if x.get("displayName") == "Frontend packages for the dead-code gate"))
PY4
knip_repo() { # knip_repo <folder> <package.json>...: pairs, committed
  rm -rf "$T/knip" && mkdir -p "$T/knip"
  while [ $# -gt 1 ]; do mkdir -p "$T/knip/$1" && printf '%s\n' "$2" > "$T/knip/$1/package.json"; shift 2; done
  "${FG[@]}" -C "$T/knip" init -q -b main && "${FG[@]}" -C "$T/knip" add -A && "${FG[@]}" -C "$T/knip" commit -q --allow-empty -m base
}
knip_is() { # knip_is <label> <gh|az> <rc> <install log> <text in output>
  : > "$T/front.log"; local out rc=0 log
  out=$(cd "$T/knip" && env FRONT_LOG="$T/front.log" PATH="$T/frontbin:$PATH" bash "$T/knip-$2.sh" 2>&1) || rc=$?
  log=$(tr '\n' ';' < "$T/front.log")
  if [[ "$rc" == "$3" && "$log" == "$4" && "$out" == *"$5"* ]]; then ok "$2 $1"; else bad "$2 $1: rc=$rc log=[$log] out=$out"; fi
}
VITE='{"packageManager":"pnpm@12.1.0+sha512.abc","devDependencies":{"vite":"^8"}}'
for h in gh az; do
  knip_repo; knip_is "dead-code packages: no package.json does nothing" $h 0 "" ""
  knip_repo tools '{"dependencies":{"left-pad":"1"}}'; knip_is "dead-code packages: a folder knip does not check is left alone" $h 0 "" ""
  knip_repo frontend "$VITE"; knip_is "dead-code packages: a frontend folder gets a frozen install" $h 0 "npm install -g pnpm@12.1.0;pnpm install --frozen-lockfile in frontend;" ""
  knip_repo web "$VITE" admin "$VITE"; knip_is "dead-code packages: every frontend folder is installed" $h 0 "npm install -g pnpm@12.1.0;pnpm install --frozen-lockfile in admin;npm install -g pnpm@12.1.0;pnpm install --frozen-lockfile in web;" ""
  knip_repo frontend '{"devDependencies":{"vite":"^8"}}'; knip_is "dead-code packages: no exact packageManager is refused" $h 1 "" "needs an exact packageManager"
done

# 5. actionlint (runs shellcheck on every run block) on the GitHub templates; shellcheck on the Azure bash blocks with each macro stubbed as a variable.
azure_blocks() { # azure_blocks <azure-pipelines.yml> <outdir>: writes each bash step as a script, $(MACRO) turned into $AZMACRO
  python3 - "$1" "$2" << 'AZPY'
import os, re, sys
src, out = sys.argv[1], sys.argv[2]
os.makedirs(out, exist_ok=True)
lines = open(src).read().split("\n")
n = 0
for i, line in enumerate(lines):
    m = re.match(r"^(\s*)(- )?bash:\s*(\|?)\s*(.*)$", line)
    if not m:
        continue
    indent = len(m.group(1)) + (2 if m.group(2) else 0)
    if m.group(3):
        body = []
        for l in lines[i + 1:]:
            if l.strip() and len(l) - len(l.lstrip()) <= indent:
                break
            body.append(l[indent + 2:] if l.strip() else "")
        text = "\n".join(body)
    else:
        text = m.group(4)
    text = re.sub(r"\$\(([A-Za-z_][A-Za-z0-9_.]*)\)", "$AZMACRO", text)
    n += 1
    open(os.path.join(out, "block-%d.sh" % n), "w").write("#!/usr/bin/env bash\n" + text + "\n")
AZPY
}
if command -v actionlint > /dev/null 2>&1 && command -v shellcheck > /dev/null 2>&1; then
  while IFS= read -r f; do
    if out=$(actionlint "$f" 2>&1); then ok "actionlint: ${f#"$REPO_ROOT"/}"; else bad "actionlint: $out"; fi
  done < <(find "$CI_DIR" -type f -path '*/.github/workflows/*.yml' | sort)
  while IFS= read -r f; do
    rm -rf "$T/azb"
    azure_blocks "$f" "$T/azb"
    [[ -n "$(ls "$T/azb" 2> /dev/null)" ]] || { bad "azure blocks: none found in ${f#"$REPO_ROOT"/}"; continue; }
    if out=$(shellcheck -s bash "$T"/azb/block-*.sh 2>&1); then ok "shellcheck azure blocks: ${f#"$REPO_ROOT"/}"; else bad "shellcheck azure blocks: $out"; fi
  done < <(find "$CI_DIR" -type f -name azure-pipelines.yml | sort)
  # Mutation proof: the old unquoted jscpd lines are flagged by both checks.
  mkdir -p "$T/lint-mut/.github/workflows"
  quoted_gh="\"jscpd@\${JSCPD_VERSION}\""
  bare_gh="jscpd@\${JSCPD_VERSION}"
  quoted_az="\"jscpd@\$(JSCPD_VERSION)\""
  bare_az="jscpd@\$(JSCPD_VERSION)"
  sed "s#$quoted_gh#$bare_gh#" "$CI_DIR/github-py/.github/workflows/ci.yml" > "$T/lint-mut/.github/workflows/ci.yml"
  if actionlint "$T/lint-mut/.github/workflows/ci.yml" > /dev/null 2>&1; then bad "mutation not caught: actionlint passes an unquoted jscpd version"; else ok "mutation caught: actionlint flags an unquoted jscpd version"; fi
  sed "s#$quoted_az#$bare_az#" "$CI_DIR/azure-py/azure-pipelines.yml" > "$T/lint-mut/azure-pipelines.yml"
  rm -rf "$T/azb"
  azure_blocks "$T/lint-mut/azure-pipelines.yml" "$T/azb"
  if shellcheck -s bash "$T"/azb/block-*.sh > /dev/null 2>&1; then bad "mutation not caught: shellcheck passes an unquoted Azure jscpd version"; else ok "mutation caught: shellcheck flags an unquoted Azure jscpd version"; fi
else
  echo "SKIPPED: actionlint or shellcheck is not installed, so the SC2086 guard on the CI templates did not run here; the quoted jscpd version is still pinned by the static guard and its mutation proofs in section 6"
fi

if [[ $fail -eq 0 ]]; then
  echo "test-ci-templates: all passed"
else
  echo "test-ci-templates: failures" >&2
  exit 1
fi
