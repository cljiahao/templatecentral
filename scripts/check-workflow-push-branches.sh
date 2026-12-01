#!/usr/bin/env bash
# scripts/check-workflow-push-branches.sh — fail when a workflow runs on `push` with no branch filter.
# Usage: bash scripts/check-workflow-push-branches.sh [workflow dir]   (default: this repo's .github/workflows)
#
# Why: a workflow with both `push` and `pull_request` triggers and no `branches` filter on `push` runs twice
# for one commit on a pull request branch (once per event), and the `push` copy is not cancelled by the
# pull-request concurrency rule. The allow-list: a `push` trigger must carry a non-empty `branches` list
# whose entries are plain branch names (no glob character, no leading `!`), so it cannot match a PR branch.
# `tags`, `tags-ignore` and `branches-ignore` are not accepted in place of `branches`. A workflow whose `on`
# has no `push` passes. `on` as a string or list is read too (`on: push` is a refusal: it has no filter).
#
# It fails closed: no workflow file, a workflow that cannot be parsed or is not a mapping, a missing `on`,
# or no python3 with PyYAML (python3 first, then /usr/bin/python3; WIRED_PYTHONS can name others).
# Will not catch: a `pull_request` trigger that is itself filtered away; a branch named in `branches` that
# is also a PR head branch (a PR from a branch called main in a fork runs both, by design).
set -uo pipefail

DIR="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/.github/workflows}"
[[ -d "$DIR" ]] || { echo "FAIL: no workflow dir: $DIR"; exit 1; }
files=("$DIR"/*.yml "$DIR"/*.yaml)
found=()
for f in "${files[@]}"; do [[ -f "$f" ]] && found+=("$f"); done
[[ ${#found[@]} -gt 0 ]] || { echo "FAIL: no workflow file in $DIR"; exit 1; }

PY=""
read -r -a cands <<<"${WIRED_PYTHONS-python3 /usr/bin/python3}"
for cand in "${cands[@]}"; do
  if "$cand" -c 'import yaml' >/dev/null 2>&1; then PY=$cand; break; fi
done
[[ -n "$PY" ]] || { echo "FAIL: no python3 with PyYAML (python3 or /usr/bin/python3); install python3-yaml"; exit 1; }

"$PY" - "${found[@]}" <<'PYEOF'
import sys, yaml

bad = 0
for path in sys.argv[1:]:
    try:
        with open(path) as fh:
            doc = yaml.safe_load(fh)
    except Exception as exc:
        print("FAIL: %s: cannot be parsed: %s" % (path, str(exc).splitlines()[0]))
        bad = 1
        continue
    if not isinstance(doc, dict):
        print("FAIL: %s: not a mapping" % path)
        bad = 1
        continue
    on = doc.get("on", doc.get(True))  # PyYAML reads the bare key `on` as True
    if on is None:
        print("FAIL: %s: no `on` key" % path)
        bad = 1
        continue
    if isinstance(on, str):
        on = {on: None}
    elif isinstance(on, list):
        on = {k: None for k in on}
    if not isinstance(on, dict) or "push" not in on:
        continue
    push = on["push"]
    branches = push.get("branches") if isinstance(push, dict) else None
    ok = (
        isinstance(branches, list)
        and len(branches) > 0
        and all(isinstance(b, str) and b and not b.startswith("!") and not any(c in b for c in "*?[+") for b in branches)
    )
    if not ok:
        print("FAIL: %s: `push` has no plain `branches` list (it would run on every pull request branch)" % path)
        bad = 1
sys.exit(bad)
PYEOF
rc=$?
[[ $rc -eq 0 ]] && echo "OK: every workflow with a push trigger limits it to named branches"
exit "$rc"
