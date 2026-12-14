#!/usr/bin/env bash
# scripts/merge-ready.sh — prove that the latest green CI runs tested the tree a squash merge of a PR will produce.
# Usage: bash scripts/merge-ready.sh <PR number> <full 40-char head sha>
#
# Why: a pull_request run checks out the merge ref (the PR head merged onto the base tip at event time), and the run
# records that base sha (pull_requests[].base.sha). When every workflow's latest run for the head recorded the CURRENT
# origin/main tip and passed, the tree that lands on main is a tree CI has tested, so the PR needs no merge-main round.
# A close + reopen of the PR starts new pull_request runs against the new base (every PR workflow lists `reopened`
# or takes the default types; ai-review.yml lists no `reopened`: its run keeps the old base, see the limits).
#
# Output (stdout, one line) and exit code:
#   READY <pr> <head> base=<main sha>   exit 0
#   STALE-BASE ...    a latest run tested an older main: close + reopen the PR to retest      exit 1
#   HEAD-MOVED ...    the PR head on GitHub is not the given sha                              exit 1
#   NOT-GREEN <check> <conclusion>   a run or job did not conclude success                    exit 1
#   PENDING <check>   a run or job is still queued or in progress                             exit 1
#   NO-RUN <workflow> a workflow that runs on pull requests has no run for the head           exit 1
#   UNKNOWN <detail>  any gh/git/jq/python error, empty or unparseable output, PR not open, base not main   exit 1
#   Usage error (argument count, PR not a number, sha not 40 hex characters)                  exit 2
# When several reasons hold, the first of NO-RUN, STALE-BASE, NOT-GREEN, PENDING is printed.
#
# Design: allow-list. A run and each of its jobs (latest attempt) must have conclusion `success`. `skipped` is allowed
# for no job: the workflow files show no job that a pull request skips by design (the `if:` jobs skip only on push;
# ai-review.yml skips a draft PR, and a draft is not merge-ready). SKIP_ALLOWED below lists the exceptions; it is empty.
# Only the latest run per workflow file for the head is judged, so a cancelled older run does not count. The workflows
# that must have a run are read from the repo (origin/main): every file with a pull_request trigger. A workflow with
# a `paths` filter may have no run when no changed file of the PR matches a filter pattern; any other filter that can
# skip a run (paths-ignore, branches, negated paths pattern) without a run is UNKNOWN. A run from a workflow not in that
# list (a PR that adds a workflow) is judged too.
#
# Does not catch: a push to main between READY and the merge API call (merge serially and pass sha=<head> to the merge
# API); a flaky test that passed; workflows or checks triggered by events other than pull_request, and checks that
# GitHub Apps report outside Actions; ai-review.yml re-running on a reopen (it has no `reopened` type, so STALE-BASE
# persists for it until its types gain `reopened` or the PR gets a new push); a workflow the PR deletes (NO-RUN).
#
# Test seams (read only when TC_TEST=1): TC_GH (command replacing gh), TC_GIT (command replacing git), TC_REPO.
set -uo pipefail

# The repository is the PR's base repository: its url (gh pr view), so a fork checkout still checks the PR's real repo;
# else gh repo view, else the origin remote. TC_REPO overrides it in tests.
REPO=""
GH=gh
GIT=git
if [[ "${TC_TEST:-}" == 1 ]]; then
  GH="${TC_GH:-gh}"
  GIT="${TC_GIT:-git}"
  REPO="${TC_REPO:-}"
fi
# Job names a pull request may skip by design. Empty on purpose: add a name only with the workflow line that skips it.
SKIP_ALLOWED=()

usage() { echo "usage: merge-ready.sh <PR number> <full 40-char head sha>" >&2; exit 2; }
fail() { echo "$*"; exit 1; }
unknown() { fail "UNKNOWN $*"; }

[[ $# -eq 2 ]] || usage
PR="$1"
HEAD_SHA="$2"
[[ "$PR" =~ ^[0-9]+$ ]] || usage
[[ "$HEAD_SHA" =~ ^[0-9a-f]{40}$ ]] || usage
command -v jq > /dev/null 2>&1 || unknown "jq missing"
if [[ -z "$REPO" ]]; then
  pr_url=$($GH pr view "$PR" --json url --jq .url 2> /dev/null) || pr_url=""
  if [[ "$pr_url" =~ ^https://[^/]+/([^/]+/[^/]+)/pull/[0-9]+$ ]]; then REPO="${BASH_REMATCH[1]}"; fi
fi
if [[ -z "$REPO" ]]; then
  REPO=$($GH repo view --json nameWithOwner --jq .nameWithOwner 2> /dev/null) || REPO=""
fi
if [[ -z "$REPO" ]]; then
  REPO=$($GIT remote get-url origin 2> /dev/null | sed -E 's#^.*[:/]([^/:]+/[^/]+)$#\1#; s#\.git$##') || REPO=""
fi
[[ "$REPO" =~ ^[^/]+/[^/]+$ ]] || unknown "cannot work out the repository (gh repo view and the origin remote both failed)"
PY=""
for cand in python3 /usr/bin/python3; do
  if command -v "$cand" > /dev/null 2>&1 && "$cand" -c "import yaml" > /dev/null 2>&1; then PY="$cand"; break; fi
done
[[ -n "$PY" ]] || unknown "python3 with PyYAML missing"

# api <endpoint>: sets API_OUT to the gh api output, or UNKNOWN when gh fails, prints nothing, or prints something jq
# cannot parse. Called without command substitution, so the exit reaches the main shell.
API_OUT=""
api() {
  API_OUT=$($GH api "$@") || unknown "gh api $1 failed"
  [[ -n "$API_OUT" ]] || unknown "gh api $1 returned nothing"
  printf '%s' "$API_OUT" | jq -e . > /dev/null 2>&1 || unknown "gh api $1 returned unparseable output"
}

# 1, 7: the PR is open, targets main and still has the given head.
api "repos/$REPO/pulls/$PR"
pr_json=$API_OUT
pr_fields=$(printf '%s' "$pr_json" | jq -r '[.state, .base.ref, .head.sha] | map(. // "none") | @tsv') || unknown "pull request json unreadable"
IFS=$'\t' read -r pr_state pr_base pr_head <<< "$pr_fields"
[[ "$pr_state" == open ]] || unknown "PR $PR is not open (state=${pr_state:-none})"
[[ "$pr_base" == main ]] || unknown "PR $PR targets '${pr_base:-none}', not main"
[[ "$pr_head" =~ ^[0-9a-f]{40}$ ]] || unknown "PR $PR head sha unreadable"
[[ "$pr_head" == "$HEAD_SHA" ]] || fail "HEAD-MOVED $PR given=$HEAD_SHA now=$pr_head"

# 2: the current main tip.
$GIT fetch -q origin main || unknown "git fetch origin main failed"
MAIN_TIP=$($GIT rev-parse origin/main) || unknown "git rev-parse origin/main failed"
[[ "$MAIN_TIP" =~ ^[0-9a-f]{40}$ ]] || unknown "origin/main tip unreadable"

# The pull_request workflows, read from origin/main: <file>\t<paths filter as json>\t<ok|unfilterable>.
PYWF='
import sys, json, yaml
d = yaml.safe_load(sys.stdin.read())
if not isinstance(d, dict):
    sys.exit(3)
on = d.get("on", d.get(True))
if isinstance(on, str):
    on = {on: None}
elif isinstance(on, list):
    on = {k: None for k in on}
if not isinstance(on, dict):
    sys.exit(3)
if "pull_request" not in on:
    print("-")
    sys.exit(0)
pr = on["pull_request"] or {}
paths = pr.get("paths")
other = [k for k in ("paths-ignore", "branches", "branches-ignore") if k in pr]
if paths is not None and (not isinstance(paths, list) or any(str(p).startswith("!") for p in paths)):
    other.append("paths-shape")
print(json.dumps({"paths": paths, "other": other}))
'
wf_files=$($GIT ls-tree -r --name-only origin/main -- .github/workflows) || unknown "git ls-tree failed"
[[ -n "$wf_files" ]] || unknown "no workflow files on origin/main"
wf_table=""
while IFS= read -r f; do
  [[ "$f" == *.yml || "$f" == *.yaml ]] || continue
  text=$($GIT show "origin/main:$f") || unknown "git show $f failed"
  res=$(printf '%s' "$text" | "$PY" -c "$PYWF") || unknown "cannot parse triggers of $f"
  [[ -n "$res" ]] || unknown "empty trigger parse of $f"
  [[ "$res" == "-" ]] && continue
  wf_table+="$f"$'\t'"$res"$'\n'
done <<< "$wf_files"
[[ -n "$wf_table" ]] || unknown "no workflow with a pull_request trigger found"

# The runs of the head, pull_request event only, for this PR.
api "repos/$REPO/actions/runs?head_sha=$HEAD_SHA&event=pull_request&per_page=100"
runs_json=$API_OUT
printf '%s' "$runs_json" | jq -e '(.workflow_runs | type) == "array" and .total_count == (.workflow_runs | length)' > /dev/null 2>&1 \
  || unknown "workflow runs listing unreadable or paged"
# Latest run per workflow file (highest run_number) among the runs that belong to this PR.
latest=$(printf '%s' "$runs_json" | jq -c --argjson pr "$PR" --arg head "$HEAD_SHA" '
  [.workflow_runs[] | select(.head_sha == $head and any(.pull_requests[]?; .number == $pr))]
  | group_by(.path) | map(max_by(.run_number))[]') || unknown "run grouping failed"

first_norun="" first_stale="" first_notgreen="" first_pending=""
changed_files=""

# changed_match <paths json>: 0 when a changed file of the PR matches a pattern. Fetches the file list once.
changed_match() {
  if [[ -z "$changed_files" ]]; then
    local pages
    pages=$($GH api --paginate "repos/$REPO/pulls/$PR/files?per_page=100" --jq '.[].filename') || unknown "gh api pulls/$PR/files failed"
    [[ -n "$pages" ]] || unknown "pulls/$PR/files returned nothing"
    changed_files="$pages"
  fi
  printf '%s' "$changed_files" | "$PY" -c '
import sys, re, json
pats = json.loads(sys.argv[1])
def rx(p):
    out, i = "", 0
    while i < len(p):
        if p.startswith("**", i):
            out += ".*"; i += 2
        elif p[i] == "*":
            out += "[^/]*"; i += 1
        elif p[i] == "?":
            out += "[^/]"; i += 1
        else:
            out += re.escape(p[i]); i += 1
    return re.compile("^" + out + "$")
res = [rx(str(p)) for p in pats]
for line in sys.stdin.read().splitlines():
    if any(r.match(line) for r in res):
        sys.exit(0)
sys.exit(1)
' "$1"
}

while IFS=$'\t' read -r wf spec; do
  [[ -n "$wf" ]] || continue
  run=$(printf '%s' "$latest" | jq -c --arg p "$wf" 'select(.path == $p)') || unknown "run lookup failed"
  if [[ -z "$run" ]]; then
    # 5: no run. Allowed only when a `paths` filter explains it.
    other=$(printf '%s' "$spec" | jq -r '.other | length') || unknown "spec unreadable for $wf"
    paths=$(printf '%s' "$spec" | jq -c '.paths') || unknown "spec unreadable for $wf"
    if [[ "$other" != 0 ]]; then
      unknown "no run for $wf and its trigger filter cannot be evaluated"
    elif [[ "$paths" == null ]]; then
      [[ -n "$first_norun" ]] || first_norun="$wf"
    elif changed_match "$paths"; then
      [[ -n "$first_norun" ]] || first_norun="$wf"
    else
      rc=$?
      [[ "$rc" == 1 ]] || unknown "path filter match failed for $wf"
    fi
    continue
  fi
done <<< "$wf_table"

# Judge every latest run, the ones above and any from a workflow not in the table.
while IFS= read -r run; do
  [[ -n "$run" ]] || continue
  fields=$(printf '%s' "$run" | jq -r --argjson pr "$PR" '
    [.id, .path, .status, (.conclusion // "none"),
     ([.pull_requests[] | select(.number == $pr) | .base.sha] | first // "none")] | @tsv') || unknown "run json unreadable"
  IFS=$'\t' read -r rid rpath rstatus rconc rbase <<< "$fields"
  [[ "$rid" =~ ^[0-9]+$ ]] || unknown "run id unreadable for ${rpath:-?}"
  [[ "$rbase" =~ ^[0-9a-f]{40}$ ]] || unknown "run $rid of $rpath records no base sha"
  # 2: the base the run tested.
  if [[ "$rbase" != "$MAIN_TIP" ]]; then
    [[ -n "$first_stale" ]] || first_stale="$rpath run=$rid base=$rbase main=$MAIN_TIP"
  fi
  # 4: still running.
  if [[ "$rstatus" != completed ]]; then
    [[ -n "$first_pending" ]] || first_pending="$rpath"
    continue
  fi
  [[ "$rconc" == success ]] || { [[ -n "$first_notgreen" ]] || first_notgreen="$rpath $rconc"; }
  # 3: every job of the latest attempt.
  api "repos/$REPO/actions/runs/$rid/jobs?per_page=100"
  jobs_json=$API_OUT
  printf '%s' "$jobs_json" | jq -e '(.jobs | type) == "array" and (.jobs | length) > 0 and .total_count == (.jobs | length)' > /dev/null 2>&1 \
    || unknown "jobs of run $rid unreadable, empty or paged"
  while IFS=$'\t' read -r jname jstatus jconc; do
    if [[ "$jstatus" != completed ]]; then
      [[ -n "$first_pending" ]] || first_pending="$jname"
    elif [[ "$jconc" == success ]]; then
      :
    elif [[ "$jconc" == skipped ]] && grep -qxF -- "$jname" < <(printf '%s\n' "${SKIP_ALLOWED[@]+"${SKIP_ALLOWED[@]}"}"); then
      :
    else
      [[ -n "$first_notgreen" ]] || first_notgreen="$jname $jconc"
    fi
  done < <(printf '%s' "$jobs_json" | jq -r '.jobs[] | [.name, .status, (.conclusion // "none")] | @tsv') || unknown "jobs json unreadable"
done <<< "$latest"

[[ -z "$first_norun" ]] || fail "NO-RUN $first_norun"
[[ -z "$first_stale" ]] || fail "STALE-BASE $first_stale"
[[ -z "$first_notgreen" ]] || fail "NOT-GREEN $first_notgreen"
[[ -z "$first_pending" ]] || fail "PENDING $first_pending"
echo "READY $PR $HEAD_SHA base=$MAIN_TIP"
exit 0
