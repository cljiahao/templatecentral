#!/usr/bin/env bash
# scripts/check-workflow-push-branches.test.sh — tests for scripts/check-workflow-push-branches.sh on scratch dirs.
# Clean controls: push limited to [main], a workflow with no push trigger, and workflow_dispatch/schedule only.
# Failing cases: push with no filter, push with only paths, only tags, only branches-ignore, an empty
# branches list, a glob branch, a negated branch, `on: push`, `on: [push]`, an unparsable file, a missing
# `on`, a non-mapping file, an empty dir and missing PyYAML. The last case runs the check on this repo.
# Usage: bash scripts/check-workflow-push-branches.test.sh   (needs python3 with PyYAML)
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CHECK="$ROOT/scripts/check-workflow-push-branches.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/push-branches.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "check-workflow-push-branches.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "check-workflow-push-branches.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

# run <name> — the workflow on stdin goes to a scratch dir; sets RC and OUT.
run() {
  rm -rf "${T:?}/$1"; mkdir -p "$T/$1"
  cat > "$T/$1/w.yml"
  OUT=$(bash "$CHECK" "$T/$1" 2>&1); RC=$?
}

run ok <<'Y'
on:
  push:
    branches: [main]
    paths: ['skills/**']
  pull_request:
jobs: {}
Y
check 0 "$RC" "control: push limited to main passes"

run nopush <<'Y'
on:
  pull_request:
  workflow_dispatch:
jobs: {}
Y
check 0 "$RC" "control: no push trigger passes"

run sched <<'Y'
on:
  schedule:
    - cron: "0 2 1 * *"
  workflow_dispatch:
jobs: {}
Y
check 0 "$RC" "control: schedule and dispatch only pass"

run bare <<'Y'
on:
  push:
  pull_request:
jobs: {}
Y
check 1 "$RC" "push with no filter fails"

run pathsonly <<'Y'
on:
  push:
    paths: ['skills/**']
  pull_request:
jobs: {}
Y
check 1 "$RC" "push with only paths fails (the pre-fix shape of two workflows)"

run tagsonly <<'Y'
on:
  push:
    tags: ['v*']
jobs: {}
Y
check 1 "$RC" "push with only tags fails"

run ignore <<'Y'
on:
  push:
    branches-ignore: [main]
jobs: {}
Y
check 1 "$RC" "push with only branches-ignore fails"

run empty <<'Y'
on:
  push:
    branches: []
jobs: {}
Y
check 1 "$RC" "push with an empty branches list fails"

run glob <<'Y'
on:
  push:
    branches: ['**']
jobs: {}
Y
check 1 "$RC" "push with a glob branch fails"

run neg <<'Y'
on:
  push:
    branches: [main, '!release']
jobs: {}
Y
check 1 "$RC" "push with a negated branch fails"

run str <<'Y'
on: push
jobs: {}
Y
check 1 "$RC" "on: push fails"

run lst <<'Y'
on: [push, pull_request]
jobs: {}
Y
check 1 "$RC" "on: [push, pull_request] fails"

run mixed <<'Y'
on:
  pull_request:
  push:
    branches: [main]
jobs: {}
Y
cp "$T/ok/w.yml" "$T/mixed/a.yml"
check 0 "$RC" "control: two files, both clean, pass"
printf 'on:\n  push:\n' > "$T/mixed/b.yml"
OUT=$(bash "$CHECK" "$T/mixed" 2>&1); RC=$?
check 1 "$RC" "one bad file among clean ones fails"
case "$OUT" in *b.yml*) check yes yes "the failing file is named" ;; *) check yes no "the failing file is named" ;; esac

run broken <<'Y'
on: [unclosed
Y
check 1 "$RC" "an unparsable file fails"

run noon <<'Y'
jobs: {}
Y
check 1 "$RC" "a workflow with no on key fails"

run scalar <<'Y'
just text
Y
check 1 "$RC" "a non-mapping file fails"

mkdir -p "$T/emptydir"
OUT=$(bash "$CHECK" "$T/emptydir" 2>&1); RC=$?
check 1 "$RC" "a dir with no workflow fails"

OUT=$(WIRED_PYTHONS="/nonexistent-python" bash "$CHECK" "$T/ok" 2>&1); RC=$?
check 1 "$RC" "missing PyYAML fails closed"

OUT=$(bash "$CHECK" 2>&1); RC=$?
check 0 "$RC" "this repo's workflows pass"

echo "check-workflow-push-branches tests: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
