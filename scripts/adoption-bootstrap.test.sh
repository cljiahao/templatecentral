#!/usr/bin/env bash
# scripts/adoption-bootstrap.test.sh — the first push of a harness ADOPTION branch: lib.sh adoption_bootstrap, check-change-size.sh (.harness-base mirror copies), gate-ratchet.sh check (d) (new gate-baseline.txt) and check-workarounds.sh (first-push base).
# Usage: bash scripts/adoption-bootstrap.test.sh
# Threat model: a normal PR or careless agent self-exempting from change-size, forging a baseline that forgives new debt, hiding code under .claude/.harness-base/, or faking a bootstrap marker. Hostile local git/reflog rewriting is out of scope (CI is the final gate).
# Each numbered probe below is one case of the probe list in the PR body; fixtures are throwaway git repositories that hold the real seeded scripts.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SEED="$REPO_ROOT/skills/scaffold/shared/template/scripts"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "adoption-bootstrap.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
declare -F check > /dev/null || { echo "adoption-bootstrap.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/adoption-bootstrap.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
SEEDED="lib.sh gate-ratchet.sh gate-baseline.sh check-change-size.sh seeded-diff.sh check-workarounds.sh"
HDR='# templatecentral gate baseline v3'
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }

# put_seeded <dir>: the seeded scripts, the manifest (adopt route), the path list and the .harness-base mirror, all pristine.
put_seeded() {
  local d=$1 f h first=1
  mkdir -p "$d/scripts" "$d/.claude/.harness-base/scripts"
  : > "$d/.claude/seeded-paths.txt"
  printf '{\n  "templatecentral_version": "9.9.9",\n  "stack": "nextjs",\n  "route": "adopt",\n  "seeded_files": {\n' > "$d/.claude/harness.json"
  for f in $SEEDED; do
    cp "$SEED/$f" "$d/scripts/$f"
    cp "$SEED/$f" "$d/.claude/.harness-base/scripts/$f"
    h=$(sha "$d/scripts/$f")
    printf 'scripts/%s\n' "$f" >> "$d/.claude/seeded-paths.txt"
    [ "$first" -eq 1 ] || printf ',\n' >> "$d/.claude/harness.json"
    first=0
    printf '    "scripts/%s": { "origin_hash": "%s", "path": "scripts/%s" }' "$f" "$h" "$f" >> "$d/.claude/harness.json"
  done
  printf '\n  }\n}\n' >> "$d/.claude/harness.json"
}
commit_all() { (cd "$1" && git add -A && git commit -q -m "${2:-c}"); }
lines() { seq 1 "$1" > "$2"; }

# adopt <name> [harness]: a repository whose origin/main holds only a README (or, with "harness", already holds the seeded harness) and whose branch "work" holds the adoption: seeded files plus 50 project lines. Sets D.
adopt() {
  D="$T/$1"
  mkdir -p "$D"
  (cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base)
  if [ "${2:-}" = harness ]; then put_seeded "$D"; commit_all "$D" harness; fi
  (cd "$D" && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
  if [ "${2:-}" != harness ]; then put_seeded "$D"; fi
  mkdir -p "$D/src"
  lines 50 "$D/src/app.ts"
}
cs() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u BASE_REF bash scripts/check-change-size.sh origin/main 2>&1); EC=$?; }
rat() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh origin/main 2>&1); EC=$?; }
# shellcheck disable=SC2059 # the callers pass a printf format
baseline() { { printf '%s\n' "$HDR"; printf "$@"; } > "$D/.claude/gate-baseline.txt"; }

# 1 adopt onto a harness-less base, pristine seeded files, in-budget project diff: both gates pass.
adopt p1
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
cs; check 0 "$EC" "probe 1: pristine adoption passes change-size ($OUT)"
has "adoption bootstrap" "$OUT" "probe 1: the mirror exemption is reported"
rat; check 0 "$EC" "probe 1: the new baseline passes the ratchet ($OUT)"

# 1b the adoption baseline may hold a duplication row (the eleventh gate).
adopt p1b
baseline 'duplication\tsrc/app.ts\t4\n'
commit_all "$D"
rat; check 0 "$EC" "probe 1b: a duplication row in the adoption baseline passes the ratchet ($OUT)"

# 2 the same with 900 project lines: change-size fails, budgets unchanged.
adopt p2
lines 900 "$D/src/big.ts"
commit_all "$D"
cs; check 1 "$EC" "probe 2: 900 project lines fail change-size ($OUT)"

# 3 a normal PR on a harness base adds a baseline file: WEAKENED.
adopt p3 harness
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "probe 3: a new baseline on a harness base is refused ($OUT)"
has "WEAKENED" "$OUT" "probe 3: WEAKENED"

# 4 bootstrap, a .harness-base copy differs from its manifest hash: counted.
adopt p4
lines 900 "$D/.claude/.harness-base/scripts/lib.sh"
commit_all "$D"
cs; check 1 "$EC" "probe 4: a differing mirror copy is counted ($OUT)"

# 5 bootstrap, a seeded script edited: no bootstrap, the mirror copies and the new baseline are judged normally.
adopt p5
baseline 'lint\tsrc/app.ts\t3\n'
printf '# edited\n' >> "$D/scripts/check-workarounds.sh"
commit_all "$D"
cs; check 1 "$EC" "probe 5: an edited seeded script ends the bootstrap, so the mirror counts ($OUT)"
rat; check 1 "$EC" "probe 5: the new baseline is refused ($OUT)"
has "new baseline file" "$OUT" "probe 5: reported as a new baseline file"

# 6 a forged adopt route on a base that already has gate-ratchet.sh: normal rules.
adopt p6 harness
baseline 'lint\tsrc/app.ts\t3\n'
lines 900 "$D/.claude/.harness-base/scripts/lib.sh"
commit_all "$D"
rat; check 1 "$EC" "probe 6: a forged adopt route on a harness base gets the normal ratchet ($OUT)"
cs; check 1 "$EC" "probe 6: and the mirror is counted ($OUT)"

# 7 harness-less base, a baseline with an unknown gate row or a bad count: refused.
adopt p7a
baseline 'madeup\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "probe 7: an unknown gate row is refused ($OUT)"
adopt p7b
baseline 'lint\tsrc/app.ts\t0\n'
commit_all "$D"
rat; check 1 "$EC" "probe 7: a zero count is refused ($OUT)"
adopt p7c
baseline 'lint\tsrc/app.ts\tmany\n'
commit_all "$D"
rat; check 1 "$EC" "probe 7: a non-numeric count is refused ($OUT)"

adopt p7d
printf '%s\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "probe 7: a header-only baseline is refused ($OUT)"
has "has no rows" "$OUT" "probe 7: the header-only message says no rows"

# 8 a malformed baseline header is an unusable file: exit 2.
adopt p8
printf '# not the header\nlint\tsrc/app.ts\t3\n' > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 2 "$EC" "probe 8: a malformed header exits 2 ($OUT)"

# 9 a lockfile in the diff and no exclude file on the base: counted.
adopt p9
lines 900 "$D/package-lock.json"
commit_all "$D"
cs; check 1 "$EC" "probe 9: a lockfile with no exclude file on the base is counted ($OUT)"

# 10 first push: no remote at all, workarounds exits 0 and agrees with the ratchet; a remote with no base fails closed.
D="$T/p10"
mkdir -p "$D/scripts"
(cd "$D" && git init -q -b work . && cp "$SEED/lib.sh" "$SEED/gate-ratchet.sh" "$SEED/check-workarounds.sh" scripts/ && echo 'export const a = 1;' > a.ts && git add -A && git commit -q -m first)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-workarounds.sh 2>&1); EC=$?
check 0 "$EC" "probe 10: workarounds on a first push exits 0 ($OUT)"
has "first push" "$OUT" "probe 10: workarounds says first push"
ROUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh auto 2>&1); REC=$?
check 0 "$REC" "probe 10: the ratchet agrees ($ROUT)"
(cd "$D" && git update-ref refs/remotes/origin/other HEAD && git remote add origin https://example.invalid/x.git)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-workarounds.sh 2>&1); EC=$?
check 1 "$EC" "probe 10: origin present but no base fails closed ($OUT)"
ROUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh auto 2>&1); REC=$?
check 2 "$REC" "probe 10: the ratchet fails closed too ($ROUT)"

# 11 extra code hidden in a .harness-base file under a seeded name: counted.
adopt p11
lines 900 "$D/extra.tmp"
cat "$D/extra.tmp" >> "$D/.claude/.harness-base/scripts/gate-baseline.sh"
rm "$D/extra.tmp"
commit_all "$D"
cs; check 1 "$EC" "probe 11: code appended to a mirror copy is counted ($OUT)"

# 12 a normal PR adds a .harness-base file on a harness base: counted.
adopt p12 harness
lines 900 "$D/.claude/.harness-base/scripts/new-copy.sh"
commit_all "$D"
cs; check 1 "$EC" "probe 12: a new .harness-base file is counted on a normal PR ($OUT)"

# Legitimate route: day two on an adopted project is unchanged.
adopt d2 harness
printf '%s\nlint\tsrc/app.ts\t3\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D" bl
(cd "$D" && git update-ref refs/remotes/origin/main HEAD)
printf '%s\nlint\tsrc/app.ts\t2\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 0 "$EC" "day two: a shrinking baseline passes ($OUT)"
cs; check 0 "$EC" "day two: a small change passes ($OUT)"
printf '%s\nlint\tsrc/app.ts\t9\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "day two: a growing baseline is still refused ($OUT)"

if [ "$FAIL" -ne 0 ]; then echo "adoption-bootstrap.test.sh: $FAIL failed, $PASS passed"; exit 1; fi
echo "adoption-bootstrap.test.sh: $PASS passed"
