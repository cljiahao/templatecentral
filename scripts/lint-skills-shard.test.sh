#!/usr/bin/env bash
# scripts/lint-skills-shard.test.sh — proves the shards of scripts/lint-skills.test.sh lose no unit and that CI runs every shard.
# Usage: bash scripts/lint-skills-shard.test.sh   (runs nothing heavy: it only lists unit names)
# Three groups of cases, each with a clean control and a revert probe:
#   1. coverage: for several N, the shards together list exactly the units of the full run, each unit once, in near-equal shards.
#      Revert probes: a shard rule that skips a unit, one that gives a unit to two shards, and a doubled unit name each fail.
#   2. arguments: a bad --shard value, an unknown --unit, --shard with --unit and a bare flag exit 2 and run nothing.
#   3. workflow: validate-skills.yml runs `lint-skills.test.sh --shard K/N` for every K of one N in separate jobs, and the
#      all-checks `needs` list names each of them. Revert probes: a missing shard job, a missing needs entry, a
#      repeated K, a different N in one job and a leftover plain run of the whole file each fail.
# Will not catch: a job that names the right command but cannot run (a bad runner, a step that is skipped by `if:`).
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TESTSH="$ROOT/scripts/lint-skills.test.sh"
WF="$ROOT/.github/workflows/validate-skills.yml"
W=$(mktemp -d "${TMPDIR:-/tmp}/lint-shard-test.XXXXXX") || exit 1
trap 'rm -rf "${W:?}"' EXIT
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "lint-skills-shard.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "lint-skills-shard.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

# copy_tree <dir> — a copy of scripts/ that a mutant test file can run from (the file reaches the repo through its own path).
copy_tree() {
  local d
  mkdir -p "$1"
  cp -R "$ROOT/scripts" "$1/scripts"
  for d in skills tests .claude .claude-plugin CHANGELOG.md; do ln -s "$ROOT/$d" "$1/$d"; done
}

# coverage <test file> <N> — empty when the N shards list exactly the units of the full run, each once and within one of each other; else the reason.
coverage() {
  local f=$1 n=$2 k full cnt min=999999 max=0 all=""
  full=$(bash "$f" --list 2>&1); [[ $? -eq 0 && -n "$full" ]] || { echo "the full --list failed or is empty"; return 0; }
  for k in $(seq 1 "$n"); do
    out=$(bash "$f" --shard "$k/$n" --list 2>&1) || { echo "shard $k/$n --list failed: $out"; return 0; }
    cnt=$(grep -c . <<<"$out")
    (( cnt < min )) && min=$cnt
    (( cnt > max )) && max=$cnt
    all+="$out"$'\n'
  done
  if [[ "$(LC_ALL=C sort <<<"$all" | grep .)" != "$(LC_ALL=C sort <<<"$full")" ]]; then
    LC_ALL=C sort <<<"$all" | grep . > "$W/union.txt"; LC_ALL=C sort <<<"$full" > "$W/full.txt"
    echo "the union of $n shards differs from the full list: $(diff "$W/union.txt" "$W/full.txt" | head -3 | tr '\n' ' ')"
    return 0
  fi
  (( max - min <= 1 )) || echo "shard sizes differ by more than one ($min to $max)"
}

# ---- 1. coverage ----
for n in 1 3 6; do
  check "" "$(coverage "$TESTSH" "$n")" "coverage_every_unit_in_exactly_one_of_${n}_shards"
done
FULL=$(bash "$TESTSH" --list)
check yes "$([[ $(grep -c . <<<"$FULL") -gt 100 ]] && echo yes || echo no)" "full_list_holds_the_units"

# Revert probes: the shard rule in the copy is changed, the control (unchanged copy) passes.
M="$W/m"
copy_tree "$M"
check "" "$(coverage "$M/scripts/lint-skills.test.sh" 3)" "coverage_control_copy_passes"
RULE='(( (ORD - 1) % SHARD_N == SHARD_K - 1 )) || return 1'
check yes "$(grep -qF "$RULE" "$M/scripts/lint-skills.test.sh" && echo yes || echo no)" "coverage_shard_rule_present_to_mutate"
mutate() { # mutate <name> <replacement for the shard rule>
  local d="$W/mut-$1"
  copy_tree "$d"
  python3 - "$d/scripts/lint-skills.test.sh" "$RULE" "$2" <<'PY'
import sys
p, old, new = sys.argv[1:]
t = open(p, encoding="utf-8").read()
assert old in t
open(p, "w", encoding="utf-8").write(t.replace(old, new, 1))
PY
  coverage "$d/scripts/lint-skills.test.sh" 3
}
check yes "$([[ -n "$(mutate skip '(( (ORD - 1) % SHARD_N == SHARD_K - 1 && ORD % 50 != 0 )) || return 1')" ]] && echo yes || echo no)" "coverage_fails_when_a_unit_is_skipped"
check yes "$([[ -n "$(mutate twice '(( (ORD - 1) % SHARD_N == SHARD_K - 1 || ORD == 7 )) || return 1')" ]] && echo yes || echo no)" "coverage_fails_when_a_unit_is_in_two_shards"
check yes "$([[ -n "$(mutate lop '(( (ORD - 1) % SHARD_N == SHARD_K - 1 && ORD < 400 )) || return 1')" ]] && echo yes || echo no)" "coverage_fails_when_the_tail_is_dropped"

# A unit name given twice must stop the run, so --unit names one test and a shard never holds a name twice.
D="$W/dup"
copy_tree "$D"
dup_name=$(sed -n 2p <<<"$FULL")
python3 - "$D/scripts/lint-skills.test.sh" "$dup_name" <<'PY'
import sys
p, name = sys.argv[1:]
t = open(p, encoding="utf-8").read()
marker = "# ── template trees ──"
assert marker in t
add = 'pool_start %s true\n' % name
open(p, "w", encoding="utf-8").write(t.replace(marker, add + marker, 1))
PY
dup_out=$(bash "$D/scripts/lint-skills.test.sh" --list 2>&1); dup_rc=$?
check 2 "$dup_rc" "a_unit_name_registered_twice_exits_2"
check yes "$([[ "$dup_out" == *"registered twice"* ]] && echo yes || echo no)" "a_unit_name_registered_twice_is_named"

# ---- 2. arguments ----
for bad in 0/3 4/3 01/3 1/03 +1/3 1/+3 a/b 1/0 1/ /3 1/2/3 "" 1 " 1/3" "1/3 " 1/1000 1000/1000 -1/3; do
  out=$(bash "$TESTSH" --shard "$bad" 2>&1); rc=$?
  check 2 "$rc" "bad_shard_[$bad]_exits_2"
  check no "$([[ "$out" == *"passed"* || "$out" == *"probes finished"* ]] && echo yes || echo no)" "bad_shard_[$bad]_runs_nothing"
done
check 0 "$(bash "$TESTSH" --shard 1/1 --list >/dev/null 2>&1; echo $?)" "shard_1_of_1_control_exits_0"
check 0 "$(bash "$TESTSH" --shard 2/3 --list >/dev/null 2>&1; echo $?)" "shard_2_of_3_control_exits_0"
check 2 "$(bash "$TESTSH" --shard >/dev/null 2>&1; echo $?)" "shard_without_a_value_exits_2"
check 2 "$(bash "$TESTSH" --shard 1/3 --shard 2/3 >/dev/null 2>&1; echo $?)" "two_shard_flags_exit_2"
check 2 "$(bash "$TESTSH" --unit no_such_unit_at_all >/dev/null 2>&1; echo $?)" "unknown_unit_exits_2"
first=$(sed -n 1p <<<"$FULL")
check 2 "$(bash "$TESTSH" --unit "$first,no_such_unit_at_all" >/dev/null 2>&1; echo $?)" "one_unknown_unit_among_known_exits_2"
check 2 "$(bash "$TESTSH" --unit "" >/dev/null 2>&1; echo $?)" "empty_unit_list_exits_2"
check 2 "$(bash "$TESTSH" --shard 1/3 --unit "$first" >/dev/null 2>&1; echo $?)" "shard_with_unit_exits_2"
check 2 "$(bash "$TESTSH" --frobnicate >/dev/null 2>&1; echo $?)" "unknown_flag_exits_2"
check "$first" "$(bash "$TESTSH" --unit "$first" --list 2>&1)" "unit_with_list_names_the_unit"

# ---- 3. workflow ----
# wf_problems <workflow file> — empty when the workflow runs shards 1..N of the file in N jobs and all-checks needs each; else the reasons.
wf_problems() {
  python3 - "$1" <<'PY'
import re, sys
text = open(sys.argv[1], encoding="utf-8").read()
m = re.search(r"^jobs:\n(.*)", text, re.S | re.M)
body = m.group(1) if m else ""
jobs = {}
cur = None
for line in body.split("\n"):
    j = re.match(r"^  ([A-Za-z0-9_-]+):\s*(#.*)?$", line)
    if j:
        cur = j.group(1)
        jobs[cur] = []
    elif cur:
        jobs[cur].append(line)
cmd = re.compile(r"lint-skills\.test\.sh(.*)$")
shards = {}   # job id -> (K, N)
problems = []
for jid, lines in jobs.items():
    for line in lines:
        s = line.strip()
        if "lint-skills.test.sh" not in s or not s.startswith("run:"):
            continue
        rest = cmd.search(s).group(1).strip()
        sm = re.fullmatch(r"--shard ([1-9][0-9]*)/([1-9][0-9]*)", rest)
        if not sm:
            problems.append("job %s runs lint-skills.test.sh without exactly --shard K/N: [%s]" % (jid, rest))
        else:
            if jid in shards:
                problems.append("job %s runs two shards" % jid)
            shards[jid] = (int(sm.group(1)), int(sm.group(2)))
if not shards:
    problems.append("no job runs a shard of lint-skills.test.sh")
ns = {n for _, n in shards.values()}
if len(ns) > 1:
    problems.append("the shard jobs disagree on N: %s" % sorted(ns))
elif ns:
    n = ns.pop()
    ks = sorted(k for k, _ in shards.values())
    if ks != list(range(1, n + 1)):
        problems.append("the shard jobs run K=%s, want exactly 1..%d once each" % (ks, n))
needs = []
if "all-checks" not in jobs:
    problems.append("no all-checks job")
else:
    inside = False
    for line in jobs["all-checks"]:
        if re.match(r"^    needs:\s*$", line):
            inside = True
            continue
        if inside:
            nm = re.match(r"^      - ([A-Za-z0-9_-]+)\s*(#.*)?$", line)
            if nm:
                needs.append(nm.group(1))
            else:
                break
for jid in shards:
    if jid not in needs:
        problems.append("all-checks does not need shard job %s" % jid)
for jid in needs:
    if jid not in jobs:
        problems.append("all-checks needs %s, which is not a job" % jid)
if "lint-negative-tests" in jobs or "lint-negative-tests" in needs:
    problems.append("the unsharded job lint-negative-tests is still there")
print("\n".join(problems))
PY
}
check "" "$(wf_problems "$WF")" "workflow_runs_every_shard_and_all_checks_needs_each"
check yes "$(grep -cF -- '--shard 1/3' "$WF" | grep -q '^[1-9]' && echo yes || echo no)" "workflow_runs_shard_1_of_3"

wf_mutant() { # wf_mutant <name> <python expression rewriting the text t>
  local f="$W/wf-$1.yml"
  python3 - "$WF" "$f" "$2" <<'PY'
import re, sys
src, dst, expr = sys.argv[1:]
t = open(src, encoding="utf-8").read()
t2 = eval(expr, {"t": t, "re": re})
assert t2 != t, "mutation changed nothing"
open(dst, "w", encoding="utf-8").write(t2)
PY
  wf_problems "$f"
}
check yes "$([[ -n "$(wf_mutant needs 't.replace("      - lint-negative-tests-3\n", "", 1)')" ]] && echo yes || echo no)" "workflow_fails_when_all_checks_misses_a_shard"
check yes "$([[ -n "$(wf_mutant nojob 're.sub(r"  lint-negative-tests-2:\n.*?\n\n", "", t, count=1, flags=re.S)')" ]] && echo yes || echo no)" "workflow_fails_when_a_shard_job_is_deleted"
check yes "$([[ -n "$(wf_mutant dupk 't.replace("--shard 3/3", "--shard 2/3", 1)')" ]] && echo yes || echo no)" "workflow_fails_when_two_jobs_run_the_same_shard"
check yes "$([[ -n "$(wf_mutant othern 't.replace("--shard 2/3", "--shard 2/7", 1)')" ]] && echo yes || echo no)" "workflow_fails_when_a_job_names_another_N"
check yes "$([[ -n "$(wf_mutant whole 't.replace("lint-skills.test.sh --shard 3/3", "lint-skills.test.sh", 1)')" ]] && echo yes || echo no)" "workflow_fails_when_a_job_runs_the_whole_file"
check yes "$([[ -n "$(wf_mutant badk 't.replace("--shard 1/3", "--shard 01/3", 1)')" ]] && echo yes || echo no)" "workflow_fails_on_a_leading_zero_shard"

echo "lint-skills-shard.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
