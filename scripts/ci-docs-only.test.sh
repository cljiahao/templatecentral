#!/usr/bin/env bash
# scripts/ci-docs-only.test.sh — tests for scripts/ci-docs-only.sh and for the docs-only wiring of validate-skills.yml.
# Each probe builds a scratch git repo, commits a base and a head, and checks the one-word verdict. The last
# cases read the workflow: the heavy jobs skip only on mode docs-only, and the all-checks script fails when
# `changes` failed or was skipped (it runs that script's real text against crafted NEEDS).
# Usage: bash scripts/ci-docs-only.test.sh   (needs git, jq and python3 with PyYAML)
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CLS="$ROOT/scripts/ci-docs-only.sh"
WF="$ROOT/.github/workflows/validate-skills.yml"
T=$(mktemp -d "${TMPDIR:-/tmp}/ci-docs-only.XXXXXX") || exit 1
trap 'chmod -R u+w "${T:?}" 2>/dev/null; rm -rf "${T:?}"' EXIT
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "ci-docs-only.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check >/dev/null || { echo "ci-docs-only.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

G() { git -C "$R" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false "$@" >/dev/null 2>&1; }
# repo <name> — scratch repo R with a base commit holding a few tracked files.
repo() {
  R="$T/$1"; rm -rf "$R"; mkdir -p "$R"
  git -C "$R" init -q . 2>/dev/null
  mkdir -p "$R/scripts" "$R/docs" "$R/changelog.d" "$R/skills/scaffold"
  echo a > "$R/README.md"; echo a > "$R/scripts/x.sh"; echo a > "$R/AGENTS.md"
  echo a > "$R/docs/old.md"; echo a > "$R/skills/scaffold/SKILL.md"
  G add -A; G commit -q -m base
  BASE=$(git -C "$R" rev-parse HEAD)
}
# head — commit whatever changed since the base; sets HEAD_SHA.
head_commit() { G add -A; G commit -q -m head; HEAD_SHA=$(git -C "$R" rev-parse HEAD); }
verdict() { (cd "$R" && bash "$CLS" "${1-pull_request}" "${2-$BASE}" "${3-$HEAD_SHA}" 2>/dev/null); }
# probe <name> <expected> — the verdict after the caller's edits (stdin-less; edits done before the call).
probe() { head_commit; check "$2" "$(verdict)" "$1"; }

repo p1; echo b >> "$R/README.md"; probe "probe 1: README.md only is docs-only" docs-only
repo p2; echo b > "$R/docs/a.md"; echo '- x' > "$R/changelog.d/x.added.md"; probe "probe 2: docs/a.md plus a changelog fragment is docs-only" docs-only
repo p2b; mkdir -p "$R/docs/sub"; echo b > "$R/docs/sub/guide.md"; probe "probe 2b: a docs/ file alone is docs-only" docs-only
repo p2c; echo '- x' > "$R/changelog.d/x.fixed.md"; probe "probe 2c: a changelog fragment alone is docs-only" docs-only
repo p3; echo b >> "$R/skills/scaffold/SKILL.md"; probe "probe 3: a skill is full" full
repo p4; echo b >> "$R/README.md"; echo b >> "$R/scripts/x.sh"; probe "probe 4: README plus a script is full" full
repo p5; echo b > "$R/docs/a.png"; probe "probe 5: docs/a.png is full" full
repo p6; git -C "$R" mv scripts/x.sh docs/x.md; probe "probe 6: rename scripts/x.sh to docs/x.md is full" full
repo p6b; git -C "$R" mv docs/old.md scripts/old.md; probe "probe 6b: rename docs/old.md to scripts/old.md is full" full
repo p6c; git -C "$R" mv docs/old.md docs/new.md; probe "control: a rename inside docs is docs-only" docs-only
repo p7; head_commit; check full "$(verdict)" "probe 7: an empty file list is full"
repo p8; echo b >> "$R/README.md"; head_commit
check full "$(verdict pull_request '' "$HEAD_SHA")" "probe 8: missing base SHA is full"
check full "$(verdict pull_request "$BASE" '')" "probe 8: missing head SHA is full"
check full "$(verdict pull_request 'main' "$HEAD_SHA")" "probe 8: a base that is not a SHA is full"
check docs-only "$(verdict pull_request)" "control: README edit with both SHAs is docs-only"
check full "$(verdict pull_request 0000000000000000000000000000000000000000 "$HEAD_SHA")" "probe 9: git diff fails (unknown base object) is full"
check full "$(cd "$T" && bash "$CLS" pull_request "$BASE" "$HEAD_SHA" 2>/dev/null)" "probe 9: git diff fails (not a repo) is full"
check full "$(verdict push)" "probe 10: a push event is full"
check full "$(verdict '')" "probe 10: no event is full"
repo p11a; echo b > "$R/docs/a b.md"; probe "probe 11: a docs path with a space is full" full
repo p11b; printf b > "$R/docs/$(printf 'a\nb').md"; probe "probe 11: a docs path with a newline is full" full
repo p12a; echo b >> "$R/README.md"; echo b >> "$R/scripts/x.sh"; mkdir -p "$R/docs/sub"; probe "probe 12: control docs plus scripts is full" full
repo p12b; mkdir -p "$R/docs/.."; echo b >> "$R/scripts/x.sh"; head_commit
check full "$(verdict)" "probe 12: scripts/x.sh alone is full"
# A traversal path cannot be committed by git; call the matcher on the names directly.
for bad in 'docs/../scripts/x.sh' 'docs/./a.md' 'docs//a.md' '/docs/a.md' 'docs/a.md/../../x.md' 'changelog.d/sub/x.md' 'changelog.d/x.txt' 'docs/a.MD' './README.md' 'README.md.sh' 'readme.md'; do
  got=$(bash -c 'source "$1"; path_allowed "$2" && echo docs-only || echo full' _ "$CLS" "$bad")
  check full "$got" "probe 12: matcher refuses '$bad'"
done
for ok in README.md CHANGELOG.md FUTURE.md CONTRIBUTING.md docs/a.md docs/sub/deep/a.md changelog.d/x.added.md; do
  got=$(bash -c 'source "$1"; path_allowed "$2" && echo docs-only || echo full' _ "$CLS" "$ok")
  check docs-only "$got" "control: matcher allows '$ok'"
done
repo p13; echo b >> "$R/AGENTS.md"; probe "probe 13: AGENTS.md is full" full
repo p13b; echo b >> "$R/README.md"; echo b > "$R/CLAUDE.md"; probe "probe 13: CLAUDE.md is full" full
repo p13c; mkdir -p "$R/.github/workflows" "$R/adapters/a" "$R/tests"; echo b > "$R/.github/workflows/a.yml"; probe "probe 13: .github is full" full
repo p13d; mkdir -p "$R/adapters/a"; echo b > "$R/adapters/a/b.md"; probe "probe 13: adapters/**/*.md is full" full
repo p13e; mkdir -p "$R/tests"; echo b > "$R/tests/a.md"; probe "probe 13: tests/**/*.md is full" full
repo p13f; mkdir -p "$R/skills/x"; echo b > "$R/skills/x/notes.md"; probe "probe 13: skills/**/*.md is full" full
repo p14s; ln -s ../scripts/x.sh "$R/docs/link.md"; probe "a symlink named docs/link.md is full" full
repo p14d; git -C "$R" rm -q README.md; probe "a deleted README is docs-only (allow-listed path)" docs-only
repo p14e; git -C "$R" rm -q scripts/x.sh; probe "a deleted script is full" full
# Script errors: a classifier that crashes or prints junk must end as full in the workflow step.
fake="$T/fake.sh"; printf '#!/usr/bin/env bash\necho docs-only extra\n' > "$fake"
mode=$(bash "$fake" a b c 2>/dev/null) || mode=full; [ "$mode" = docs-only ] || mode=full
check full "$mode" "junk output maps to full by the step rule"
# shellcheck disable=SC2016 # the pattern is literal workflow text
check yes "$(grep -q '\[ "\$mode" = docs-only \] || mode=full' "$WF" && echo yes || echo no)" "the workflow step applies the exactly-docs-only rule"
# shellcheck disable=SC2016 # the pattern is literal workflow text
check yes "$(grep -q 'bash scripts/ci-docs-only.sh "\$EVENT" "\$BASE_SHA" "\$HEAD_SHA" 2>/dev/null) || mode=full' "$WF" && echo yes || echo no)" "the workflow step maps a script error to full"

# --- the workflow ---
PY=python3; python3 -c 'import yaml' 2>/dev/null || PY=/usr/bin/python3
"$PY" -c 'import yaml' 2>/dev/null || { echo "ci-docs-only.test.sh: PyYAML missing" >&2; exit 2; }
read -r -d '' PYWF <<'PYEOF'
import sys, yaml, json
doc = yaml.safe_load(open(sys.argv[1]))
jobs = doc["jobs"]
what = sys.argv[2]
if what == "ungated":
    # every job that has no docs-only skip, other than changes and all-checks
    print("\n".join(sorted(k for k, v in jobs.items() if k not in ("changes", "all-checks") and v.get("if") != "needs.changes.outputs.mode != 'docs-only'")))
elif what == "gated-needs":
    bad = [k for k, v in jobs.items() if v.get("if") == "needs.changes.outputs.mode != 'docs-only'" and v.get("needs") != "changes"]
    print("\n".join(bad))
elif what == "allchecks-needs":
    print("\n".join(sorted(jobs["all-checks"]["needs"])))
elif what == "script":
    for s in jobs["all-checks"]["steps"]:
        if "run" in s:
            print(s["run"])
elif what == "docs-steps":
    for s in jobs["docs-checks"]["steps"]:
        if "run" in s:
            print(s["run"])
elif what == "docs-gated":
    for k, v in jobs.items():
        if k == "docs-checks": continue
        for s in v.get("steps", []):
            r = s.get("run", "")
            if any(x in r for x in ("check-doc-sync.sh", "check-versions.sh", "check-docs.test.sh", "check-doc-sync.test.sh")) and v.get("if") == "needs.changes.outputs.mode != 'docs-only'":
                print(k)
elif what == "ids":
    print("\n".join(sorted(k for k in jobs if k != "all-checks")))
elif what == "on-push-paths":
    print(json.dumps(doc[True]["push"]["paths"] if True in doc else doc["on"]["push"]["paths"]))
PYEOF
wfq() { "$PY" -c "$PYWF" "$WF" "$1"; }
check "$(printf 'docs-checks\nfrozen-gates\nquick-checks\nrun-gates-tests\nshell-lint\nsmall-gates')" "$(wfq ungated)" "only the quick lint, changelog and process-rule jobs always run"
check "" "$(wfq gated-needs)" "every gated job needs the changes job"
check "$(wfq ids)" "$(wfq allchecks-needs)" "all-checks needs every job, changes included"

# all-checks logic: run its real script against crafted NEEDS.
script="$T/allchecks.sh"; wfq script > "$script"
mkdir -p "$T/ac/scripts" "$T/ac/.github/workflows"; cp "$ROOT/scripts/workflow-job-ids.sh" "$T/ac/scripts/"; cp "$WF" "$T/ac/.github/workflows/"
# needs_json <changes result> <changes mode> <heavy result> — NEEDS with every job `ok` except the heavy ones.
needs_json() {
  wfq ids | jq -R . | jq -s --arg cr "$1" --arg cm "$2" --arg hr "$3" '
    map(. as $k | {key: $k, value: {result: "success", outputs: {}}}) | from_entries
    | .changes = {result: $cr, outputs: {mode: $cm}}
    | with_entries(if (.key | IN("changes","docs-checks","quick-checks","small-gates","shell-lint","run-gates-tests","frozen-gates")) then . else .value.result = $hr end)
    | .changes = {result: $cr, outputs: {mode: $cm}}'
}
ac() { (cd "$T/ac" && NEEDS="$1" EVENT="$2" bash "$script" >/dev/null 2>&1; echo $?); }
check 0 "$(ac "$(needs_json success full success)" pull_request)" "all-checks: everything success passes"
check 0 "$(ac "$(needs_json success docs-only skipped)" pull_request)" "all-checks: docs-only with the heavy jobs skipped passes"
check 1 "$(ac "$(needs_json success full skipped)" pull_request)" "all-checks: heavy jobs skipped on a full run fails"
check 1 "$(ac "$(needs_json failure docs-only skipped)" pull_request)" "probe 14: changes failed fails all-checks"
check 1 "$(ac "$(needs_json skipped docs-only skipped)" pull_request)" "probe 14: changes skipped fails all-checks"
check 1 "$(ac "$(needs_json cancelled '' skipped)" pull_request)" "probe 14: changes cancelled fails all-checks"
check 1 "$(ac "$(needs_json success docs-only skipped)" push)" "all-checks: a push may not skip the heavy jobs"
check 1 "$(ac "$(needs_json success docs-only failure)" pull_request)" "all-checks: a failed heavy job fails on docs-only"
check 1 "$(ac "$(needs_json success docs-only skipped | jq '.["quick-checks"].result = "skipped"')" pull_request)" "all-checks: quick-checks may never skip"
check 1 "$(ac "$(needs_json success docs-only skipped | jq '.["small-gates"].result = "skipped"')" pull_request)" "all-checks: small-gates may never skip"
check 1 "$(ac "$(needs_json success docs-only skipped | jq '.["run-gates-tests"].result = "skipped"')" pull_request)" "all-checks: run-gates-tests may never skip"

# --- docs-reading checks stay in an always-run job ---
# A docs-only PR that breaks a docs claim must fail a job that runs on docs-only PRs. Archive the committed tree,
# break the docs, confirm the classifier says docs-only, and that the always-run checks fail.
check "$(wfq docs-steps | grep -c .)" 5 "docs-checks job holds the doc sync, doc sync tests, docs check tests, practice map test and version check"
check "" "$(wfq docs-gated)" "no docs-reading script is left in a gated job"
X="$T/tree"; rm -rf "$X"; mkdir -p "$X"; (cd "$ROOT" && git archive HEAD) | tar -x -C "$X"
cp "$ROOT/scripts/ci-docs-only.sh" "$X/scripts/" 2>/dev/null
rc() { (cd "$X" && "$@" >/dev/null 2>&1; echo $?); }
check 0 "$(rc bash scripts/check-doc-sync.sh)" "control: clean tree passes the doc sync"
check 0 "$(rc bash scripts/check-versions.sh)" "control: clean tree passes the version check"
cp "$X/README.md" "$X/README.good"
python3 - "$X" <<'PYC'
import re, sys
p = sys.argv[1] + "/README.md"
s = open(p).read()
open(p, "w").write(re.sub(r"[A-Za-z]+ user-invocable skills", "Ninety user-invocable skills", s, count=1))
PYC
check 1 "$(rc bash scripts/check-doc-sync.sh)" "a README with a wrong skill count fails the always-run doc sync"
cp "$X/README.good" "$X/README.md"; printf '\nReact 99 is the floor.\n' >> "$X/README.md"
check 1 "$(rc bash scripts/check-versions.sh)" "a README with a wrong version claim fails the always-run version check"
cp "$X/README.good" "$X/README.md"; rm -f "$X/README.good"
# The same checks also read EXAMPLES.md (doc sync), AGENTS.md (doc sync and version claims) and skills markdown (version claims): a docs-only change to those must fail them too.
for f in EXAMPLES.md AGENTS.md skills/scaffold/SKILL.md; do cp "$X/$f" "$X/$f.good"; done
printf '\nTry templatecentral:no-such-skill here.\n' >> "$X/EXAMPLES.md"
check 1 "$(rc bash scripts/check-doc-sync.sh)" "an EXAMPLES.md reference to a missing skill fails the always-run doc sync"
cp "$X/EXAMPLES.md.good" "$X/EXAMPLES.md"
python3 - "$X" <<'PYC'
import sys
p = sys.argv[1] + "/AGENTS.md"
s = open(p).read()
assert "`auth` · " in s
open(p, "w").write(s.replace("`auth` · ", "", 1))
PYC
check 1 "$(rc bash scripts/check-doc-sync.sh)" "an AGENTS.md add row that drops a capability fails the always-run doc sync"
check "FAIL: AGENTS.md add row differs from skills/add/" "$(cd "$X" && bash scripts/check-doc-sync.sh 2>&1 | grep -o '^FAIL: AGENTS.md add row differs from skills/add/' | head -1)" "the dropped-capability failure names the AGENTS.md add row"
cp "$X/AGENTS.md.good" "$X/AGENTS.md"; printf '\nReact 99 is the floor.\n' >> "$X/AGENTS.md"
check 1 "$(rc bash scripts/check-versions.sh)" "an AGENTS.md with a wrong version claim fails the always-run version check"
cp "$X/AGENTS.md.good" "$X/AGENTS.md"; printf '\nReact 99 is the floor.\n' >> "$X/skills/scaffold/SKILL.md"
check 1 "$(rc bash scripts/check-versions.sh)" "a skills markdown file with a wrong version claim fails the always-run version check"
for f in EXAMPLES.md AGENTS.md skills/scaffold/SKILL.md; do cp "$X/$f.good" "$X/$f"; rm -f "$X/$f.good"; done
check 0 "$(rc bash scripts/check-doc-sync.sh)" "control: the restored docs pass the doc sync again"
check 0 "$(rc bash scripts/check-versions.sh)" "control: the restored docs pass the version check again"
git -C "$X" init -q . 2>/dev/null; git -C "$X" add -A >/dev/null 2>&1
git -C "$X" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m base >/dev/null 2>&1; XB=$(git -C "$X" rev-parse HEAD)
echo "docs edit" >> "$X/docs/probe-note.md" 2>/dev/null || { mkdir -p "$X/docs"; echo x > "$X/docs/probe-note.md"; }
git -C "$X" add -A >/dev/null 2>&1; git -C "$X" -c user.name=t -c user.email=t@example.com -c commit.gpgsign=false commit -q -m head >/dev/null 2>&1
check docs-only "$(cd "$X" && bash scripts/ci-docs-only.sh pull_request "$XB" "$(git rev-parse HEAD)")" "a clean docs-only change is classified docs-only, so the heavy jobs skip"
check 0 "$(rc bash scripts/check-doc-sync.sh)" "a clean docs-only change passes the always-run checks"

echo "ci-docs-only.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
