#!/usr/bin/env bash
# scripts/check-lefthook-gates.test.sh: probes for check-lefthook-gates.py (unlisted command, neutralised gate, dead dockerfile needle, legitimate routes).
# Usage: bash scripts/check-lefthook-gates.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
LINT="$REPO_ROOT/scripts/check-lefthook-gates.py"
GATES="$SH/template/.claude/gates.txt"
TS="$SH/template-ts/lefthook.yml"
PY="$SH/template-py/lefthook.yml"
GH="$SH/template-ci/github-ts/.github/workflows/ci.yml"
GHPY="$SH/template-ci/github-py/.github/workflows/ci.yml"
AZ="$SH/template-ci/azure/azure-pipelines/templatecentral-gates.yml"
MT="$REPO_ROOT/skills/add/mutation-testing"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/clg.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# lint <expected rc> <expected text or -> <label> [lint args]
lint() {
  local want=$1 text=$2 label=$3 out rc
  shift 3
  out=$(python3 -I "$LINT" "$@" 2>&1)
  rc=$?
  if [ "$rc" -ne "$want" ]; then bad "$label: expected rc $want, got $rc ($out)"; return; fi
  if [ "$text" != "-" ] && [[ "$out" != *"$text"* ]]; then bad "$label: [$text] not in [$out]"; return; fi
  ok
}
# importlinter runs on fastapi only, so a probe config is read together with the py config and every CI file, as the repo default does.
base() { lint "$@" --gates "$GATES" --lefthook "$PY" --ci "$GH" --ci "$GHPY" --ci "$AZ"; }

# Legitimate routes.
lint 0 "every lefthook command is listed" "repo defaults pass"
base 0 - "seeded ts config passes" --lefthook "$TS"
base 0 - "seeded py config passes" --lefthook "$PY"
for lang in typescript python; do
  base 0 - "$lang mutation job merged in passes" --lefthook "$TS" --extra-job "$MT/$lang/template/mutation-wiring/lefthook-job.yml" --extra-row "$MT/$lang/template/mutation-wiring/gates-row.txt"
  base 1 "UNLISTED" "$lang mutation job without its row fails" --lefthook "$TS" --extra-job "$MT/$lang/template/mutation-wiring/lefthook-job.yml"
done

# Unlisted command.
cp "$TS" "$T/unlisted.yml"
printf '    brand-new:\n      run: bash scripts/check-brand-new.sh\n' >> "$T/unlisted.yml"
base 1 "UNLISTED: $T/unlisted.yml job 'brand-new'" "unlisted lefthook command fails" --lefthook "$T/unlisted.yml"
# Allow-list is by exact job name: a new job reusing no needle and no allowed name fails.
cp "$TS" "$T/near.yml"
printf '    verify-more:\n      run: bash scripts/other.sh\n' >> "$T/near.yml"
base 1 "job 'verify-more'" "a job name that only starts like an allowed one fails" --lefthook "$T/near.yml"
# A needle that is a prefix of a longer word does not count.
cp "$TS" "$T/prefix.yml"
printf '    sneaky:\n      run: bash scripts/check-docs.sh-evil\n' >> "$T/prefix.yml"
base 1 "job 'sneaky'" "needle followed by more word characters fails" --lefthook "$T/prefix.yml"

# Neutralised gate: every suffix, on a gate job and on an allow-listed job.
i=0
for suffix in ' || true' ' || :' '; true' ' || exit 0' ' ; true' ' ||true' ' || /bin/true'; do
  i=$((i + 1))
  sed "s#^\(      run: bash scripts/check-comments.sh\)\$#\1$suffix#" "$TS" > "$T/neut$i.yml"
  cmp -s "$TS" "$T/neut$i.yml" && bad "probe $i did not edit the config"
  base 1 "NEUTRALISED" "gate suffix [$suffix] fails" --lefthook "$T/neut$i.yml"
  sed "s#^\(      run: bash .lefthook/commit-msg.sh {1}\)\$#\1$suffix#" "$TS" > "$T/neutc$i.yml"
  base 1 "NEUTRALISED" "allow-listed job suffix [$suffix] fails" --lefthook "$T/neutc$i.yml"
done
# 'exit 1' and an ordinary 'true' word are not neutralisers.
sed 's#^\(      run: bash scripts/check-comments.sh\)$#\1 --note true-positive || exit 1#' "$TS" > "$T/okexit.yml"
base 0 - "|| exit 1 is not flagged" --lefthook "$T/okexit.yml"
# The package.json prepare script is the one allowed || true, and lefthook never reads it.
for pj in "$SH"/../nextjs/template/package.json "$SH"/../nestjs/template/package.json "$SH"/../vite-react/template/package.json; do
  if grep -q '"prepare": "lefthook install || true"' "$pj"; then ok; else bad "prepare script in $pj is not lefthook install || true"; fi
done
base 0 - "prepare is not read from package.json" --lefthook "$TS"

# Dockerfile row: the needle matches the CI line that runs the gate, and a renamed command is a dead needle.
if grep -q '^dockerfile|-|ci-gates.sh dockerfile$' "$GATES"; then ok; else bad "dockerfile row changed"; fi
base 0 - "dockerfile needle matches the real CI command" --lefthook "$TS"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerlint#' "$GH" > "$T/gh-renamed.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerlint#' "$AZ" > "$T/az-renamed.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerlint#' "$GHPY" > "$T/ghpy-renamed.yml"
lint 1 "gate 'dockerfile' CI needle" "renamed dockerfile CI command fails" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --ci "$T/gh-renamed.yml" --ci "$T/ghpy-renamed.yml" --ci "$T/az-renamed.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerfile-x#' "$GH" > "$T/gh-long.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerfile-x#' "$GHPY" > "$T/ghpy-long.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerfile-x#' "$AZ" > "$T/az-long.yml"
lint 1 "gate 'dockerfile' CI needle" "needle does not match a longer command name" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --ci "$T/gh-long.yml" --ci "$T/ghpy-long.yml" --ci "$T/az-long.yml"
# A lefthook needle that matches no command is dead.
sed 's#^envexample|scripts/check-env-example.sh|#envexample|scripts/check-env-renamed.sh|#' "$GATES" > "$T/gates-dead.txt"
lint 1 "lefthook needle 'scripts/check-env-renamed.sh'" "dead lefthook needle fails" --gates "$T/gates-dead.txt" --lefthook "$TS" --lefthook "$PY" --ci "$GH" --ci "$GHPY" --ci "$AZ"
# A run block cannot be read.
printf 'pre-push:\n  commands:\n    blocky:\n      run: |\n        bash scripts/check-docs.sh\n' > "$T/block.yml"
base 1 "UNREADABLE" "run block fails closed" --lefthook "$T/block.yml"

echo "check-lefthook-gates tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
