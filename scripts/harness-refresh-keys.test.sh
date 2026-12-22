#!/usr/bin/env bash
# scripts/harness-refresh-keys.test.sh — harness-refresh.sh reads the "stack" and "route" keys of .claude/harness.json only when each is a single, plain key: a repeated key or a value that is not a plain name stops the run before anything is planned.
# Each refusal has a clean control next to it, and none of them writes into the project.
# It also holds the failure-path probes of gen-pristine-hashes.sh (an unresolved tc-only block, a dangling superseded-seeded.txt symlink).
# Usage: bash scripts/harness-refresh-keys.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPT="$REPO_ROOT/skills/migrate/general/harness-refresh.sh"

PASS=0
FAIL=0
check() { if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/hrk.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
n=0
# proj <harness.json text>: a project folder P that detects as nestjs and holds the given manifest.
proj() {
  n=$((n + 1))
  P="$T/p$n"
  mkdir -p "$P/.claude"
  echo '{}' > "$P/nest-cli.json"
  printf '%s' "$1" > "$P/.claude/harness.json"
}
# refresh [arg ...]: a dry run in P, or the given flags; sets OUT, RC, and CHANGED (1 when anything beyond the two fixture files exists).
refresh() {
  OUT=$(bash "$SCRIPT" "$P" "$@" 2>&1)
  RC=$?
  CHANGED=$(cd "$P" && find . -type f ! -name nest-cli.json ! -name harness.json | wc -l | tr -d ' ')
}

proj '{"stack":"nestjs","route":"adopt"}'
refresh
check 0 "$RC" "control: one plain stack key and one route key"
has "stack nestjs" "$OUT" "control: the plan runs"

proj '{"stack":"nestjs","other":{"stack":"nestjs"}}'
refresh
check 2 "$RC" "a repeated stack key (nested) stops the run"
has '2 "stack" keys' "$OUT" "the repeated stack key is named"
check 0 "$CHANGED" "a repeated stack key writes nothing"

# The smoke setting (scripts/smoke.sh) holds a route or a written reason, which a re-shaped manifest keeps.
H64=$(printf '%064d' 0)
ent="\"seeded_files\":{\"a.txt\":{\"origin_hash\":\"$H64\",\"path\":\"a.txt\"}}"
proj "{\"stack\":\"nestjs\",\"route\":\"adopt\",\"smoke_path\":\"/api/live\",\"smoke_skip\":\"needs MongoDB, which CI (here) doesn't run\",$ent}"
refresh --apply --allow-dirty
case "$OUT" in *malformed*) check accepted refused "a smoke route and a written reason are accepted ($OUT)" ;; *) check accepted accepted "a smoke route and a written reason are accepted" ;; esac
has '"smoke_skip": "needs MongoDB, which CI (here) doesn'"'"'t run",' "$(cat "$P/.claude/harness.json")" "the reason is kept on its own line"
has '"smoke_path": "/api/live",' "$(cat "$P/.claude/harness.json")" "the route is kept on its own line"
proj "{\"stack\":\"nestjs\",\"route\":\"adopt\",\"other\":\"two words\",$ent}"
refresh --apply --allow-dirty
check 2 "$RC" "control: another key with a space is still refused"
has "the value of other" "$OUT" "the refused key is named"

proj '{"stack":null,"x":{"stack":"nestjs"}}'
refresh
check 2 "$RC" "a null first stack key does not hide a second one"
has '2 "stack" keys' "$OUT" "the null-first case counts both keys"

proj '{"stack":5}'
refresh
check 2 "$RC" "a stack that is not a string stops the run"
has "not a plain stack name" "$OUT" "the non-string stack is named"
has "(value: 5)" "$OUT" "the refusal names the bad value"
check 0 "$CHANGED" "a non-string stack writes nothing"

proj '{"route":null,"x":{"route":"adopt"}}'
refresh
check 2 "$RC" "a null first route key does not hide a second one"
has '2 "route" keys' "$OUT" "the null-first route case counts both keys"

# gen-pristine-hashes.sh failure paths (kept here: this test is already wired into the gates; a separate file would need run-gates.map and the workflow).
GENS="$REPO_ROOT/skills/migrate/general/gen-pristine-hashes.sh"
STRIP="$REPO_ROOT/skills/scaffold/shared/strip-stack-blocks.sh"
# fixture <name> <template text>: a tagged git checkout whose one released template holds the given text.
fixture() {
  G="$T/gen-$1"
  local sh="$G/skills/scaffold/shared"
  mkdir -p "$G/skills/migrate/general" "$sh/template/.claude"
  cp "$GENS" "$G/skills/migrate/general/gen-pristine-hashes.sh"
  cp "$STRIP" "$sh/strip-stack-blocks.sh"
  printf '%b' "$2" > "$sh/template/.claude/gate.sh"
  printf 'template/.claude/gate.sh 644 - -\n' > "$sh/template.manifest"
  (cd "$G" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -qm one && git tag v7.0.0)
}
gen() { OUT=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); EC=$?; }

# a resolvable template writes the list
fixture ok 'echo hi\n'; gen
check 0 "$EC" "a resolvable release writes the list"
check 1 "$(grep -c "gate.sh" "$G/skills/migrate/general/pristine-hashes.txt")" "the list names the file"

# an unresolved tc-only block (an unknown stack name) dies with exit 2 and writes no list
fixture unresolved '# tc-only: nosuchstack\necho x\n# tc-end\n'; gen
check 2 "$EC" "an unresolved tc-only block exits 2"
case "$OUT" in *"a released template does not resolve; no list written"*) r=1 ;; *) r=0 ;; esac
check 1 "$r" "the failure says no list was written"
check 0 "$([ -e "$G/skills/migrate/general/pristine-hashes.txt" ] && echo 1 || echo 0)" "no list file is left behind"

# the same failure leaves an existing list untouched
fixture keep '# tc-only: nosuchstack\necho x\n# tc-end\n'; printf 'old\n' > "$G/skills/migrate/general/pristine-hashes.txt"; gen
check 2 "$EC" "an unresolved block exits 2 beside an existing list"
check "old" "$(cat "$G/skills/migrate/general/pristine-hashes.txt")" "the existing list is not overwritten"

# a dangling superseded-seeded.txt symlink is an error, not an absent list
fixture dangling 'echo hi\n'; ln -s no-such-target "$G/skills/migrate/general/superseded-seeded.txt"; gen
check 2 "$EC" "a dangling superseded-seeded.txt symlink fails closed"
case "$OUT" in *"not a readable file"*) r=1 ;; *) r=0 ;; esac
check 1 "$r" "the dangling symlink is named as unreadable"
check 0 "$([ -e "$G/skills/migrate/general/pristine-hashes.txt" ] && echo 1 || echo 0)" "no list is written beside a dangling symlink"


echo "harness-refresh-keys.test.sh: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
