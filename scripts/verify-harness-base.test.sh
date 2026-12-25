#!/usr/bin/env bash
# scripts/verify-harness-base.test.sh — verify-harness.sh --base: the committed enforcement layer is judged against the base commit, never against its own manifest, script or guarded list.
# Usage: bash scripts/verify-harness-base.test.sh
# Threat model: an agent accident, not a hostile agent. An agent that meets a failing gate "fixes" it by replacing verify-harness.sh with exit 0, deleting a hook or lefthook.yml (pre-push cannot catch the lefthook.yml case: lefthook runs nothing without its config, so CI is the catch), dropping the harness-integrity step, or dropping an entry from the manifest, and commits that. Hostile local git or reflog rewrites are out of scope.
# Each numbered probe is one case of the probe list in the PR body. The fixtures are throwaway git repositories that hold the real seeded scripts; the checker runs the way lefthook and CI run it: the base commit's copy of verify-harness.sh, fed on stdin.
# the wrapper texts are read through indirect expansion
# shellcheck disable=SC2034
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TPL="$REPO_ROOT/skills/scaffold/shared/template"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "verify-harness-base.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
declare -F check > /dev/null || { echo "verify-harness-base.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/verify-harness-base.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
# No background maintenance in any fixture: it rewrites .git while a fixture is being copied.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=gc.auto GIT_CONFIG_VALUE_0=0 GIT_CONFIG_KEY_1=maintenance.auto GIT_CONFIG_VALUE_1=false
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }

# Files under the manifest: the ones the refresh hashes (scripts/, .claude/) and two root files the guarded pattern names.
HASHED=(scripts/lib.sh scripts/gate-ratchet.sh scripts/check-harness-base.sh .claude/verify-harness.sh .claude/hooks/block-env-access.sh .claude/hooks/lib-stdin.sh .claude/gates.txt)

# write_manifest <dir> <version> <path>...: .claude/harness.json and .claude/seeded-paths.txt for the listed files as they are on disk now.
write_manifest() {
  local d=$1 v=$2 f h first=1
  shift 2
  : > "$d/.claude/seeded-paths.txt"
  printf '{\n  "templatecentral_version": "%s",\n  "stack": "nextjs",\n  "route": "scaffold",\n  "seeded_files": {\n' "$v" > "$d/.claude/harness.json"
  for f in "$@"; do
    h=$(sha "$d/$f")
    printf '%s\n' "$f" >> "$d/.claude/seeded-paths.txt"
    [ "$first" -eq 1 ] || printf ',\n' >> "$d/.claude/harness.json"
    first=0
    printf '    "%s": { "origin_hash": "%s", "path": "%s" }' "$f" "$h" "$f" >> "$d/.claude/harness.json"
  done
  printf '\n  }\n}\n' >> "$d/.claude/harness.json"
}
commit_all() { (cd "$1" && git add -A && git commit -q -m "${2:-c}"); }

# without <word>: REST is HASHED minus the entries that hold <word> (bash 3.2 has no mapfile).
without() { local f; REST=(); for f in "${HASHED[@]}"; do case "$f" in *"$1"*) ;; *) REST+=("$f") ;; esac; done; }

# seed <name>: a repository whose first commit is a pristine seeded harness (version 8.0.0). Sets D.
seed() {
  local f
  D="$T/$1"
  mkdir -p "$D/scripts" "$D/.claude/hooks" "$D/.github/workflows" "$D/src" "$D/.lefthook/pre-push"
  for f in "${HASHED[@]}"; do cp "$TPL/$f" "$D/$f"; done
  cp "$REPO_ROOT/skills/scaffold/shared/template-ts/lefthook.yml" "$D/lefthook.yml"
  cp "$TPL/.lefthook/pre-push/harness-base" "$D/.lefthook/pre-push/harness-base"
  cp "$REPO_ROOT/skills/scaffold/shared/template-ci/github-ts/.github/workflows/ci.yml" "$D/.github/workflows/ci.yml"
    write_manifest "$D" 8.0.0 "${HASHED[@]}"
  echo 'export const a = 1' > "$D/src/app.ts"
  (cd "$D" && git init -q -b main . && git add -A && git commit -q -m scaffold)
}
# base_here: the current commit is the base branch (origin/main), and work starts on a branch.
base_here() { (cd "$D" && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work); }

# run_base [arg]: the checker as lefthook runs it (the merge-base copy, on stdin), outside CI. Sets OUT and EC.
run_base() {
  local arg=${1:-auto} mb
  local tip
  tip=$(cd "$D" && git rev-parse --verify -q refs/remotes/origin/main) || tip=$(cd "$D" && git rev-list --max-parents=0 HEAD | head -n 1)
  mb=$(cd "$D" && git merge-base HEAD "$tip")
  OUT=$(cd "$D" && git show "$mb:.claude/verify-harness.sh" | env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash -s -- --base "$arg" 2>&1)
  EC=$?
}

# 1 verify-harness.sh replaced with exit 0 (the manifest hash is updated to match, as an agent that wants a pass would do).
seed p1; base_here
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/.claude/verify-harness.sh"
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D"
run_base; check 1 "$EC" "probe 1: a replaced verify-harness.sh is refused ($OUT)"
has "CHANGED vs base: .claude/verify-harness.sh" "$OUT" "probe 1: names the file"

# 2 a hook removed with git rm (manifest entry removed with it).
seed p2; base_here
(cd "$D" && git rm -q .claude/hooks/block-env-access.sh)
without block-env-access
write_manifest "$D" 8.0.0 "${REST[@]}"
commit_all "$D"
run_base; check 1 "$EC" "probe 2: a deleted hook is refused ($OUT)"
has "DELETED vs base: .claude/hooks/block-env-access.sh" "$OUT" "probe 2: names the hook"

# 2a the base check reads the same base as every gate: templatecentral.base wins, and a key that names nothing stops the push.
seed p2a; base_here
cp "$TPL/scripts/check-harness-base.sh" "$TPL/scripts/lib.sh" "$D/scripts/"
commit_all "$D"
(cd "$D" && git update-ref refs/remotes/origin/develop "$(git rev-list --max-parents=0 HEAD | head -n 1)" && git config --local templatecentral.base origin/develop)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-harness-base.sh 2>&1); EC=$?
has "matches the base commit" "$OUT" "probe 2a: the key's base (the first commit, a pristine harness) is read ($OUT)"
check 0 "$EC" "probe 2a: a base that holds the pristine harness passes"
(cd "$D" && git config --local templatecentral.base origin/nope)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-harness-base.sh 2>&1); EC=$?
check 2 "$EC" "probe 2a: a key that names no usable base stops the push ($OUT)"

# An edited, older lib.sh has no base_key: a configured base key stops the pre-push harness check, and with no key nothing changes.
for key in protostar templatecentral; do
  seed "p2o-$key"; base_here
  cp "$TPL/scripts/check-harness-base.sh" "$D/scripts/"
  echo 'unset -f base_key' >> "$D/scripts/lib.sh"
  write_manifest "$D" 8.0.0 "${HASHED[@]}"
  commit_all "$D"
  (cd "$D" && git update-ref refs/remotes/origin/main HEAD)
  OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-harness-base.sh 2>&1); EC=$?
  check 0 "$EC" "old lib.sh with no key passes as before ($OUT)"
  (cd "$D" && git config --local "$key.base" origin/main)
  OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-harness-base.sh 2>&1); EC=$?
  check 2 "$EC" "old lib.sh with $key.base set stops ($OUT)"
  has "has no base_key" "$OUT" "old lib.sh with $key.base: the message names the cause"
done

# Two git keys that name different bases: --base auto names both, and the exit code stays.
seed p2k; base_here
(cd "$D" && git config --local protostar.base origin/main && git config --local templatecentral.base origin/develop)
run_base; check 2 "$EC" "auto with two different keys exits 2 ($OUT)"
has "protostar.base" "$OUT" "auto with two different keys names the new key"
has "templatecentral.base" "$OUT" "auto with two different keys names the older key"
lacks_base=$OUT
case "$lacks_base" in *"no base branch found"*) FAIL=$((FAIL + 1)); echo "FAIL: auto with two different keys still reports a missing base" ;; *) PASS=$((PASS + 1)) ;; esac
(cd "$D" && git config --local templatecentral.base origin/main)
run_base; check 0 "$EC" "auto with two equal keys passes as before ($OUT)"

# An edited, older lib.sh has no base_key: --base auto stops when a base key is set; an explicit base and no key run as before.
seed p2v; base_here
echo 'unset -f base_key' >> "$D/scripts/lib.sh"
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D"
(cd "$D" && git update-ref refs/remotes/origin/main HEAD)
run_base; check 0 "$EC" "old lib.sh with no key: --base auto passes as before ($OUT)"
(cd "$D" && git config --local protostar.base origin/main)
run_base; check 2 "$EC" "old lib.sh with protostar.base set: --base auto stops ($OUT)"
has "has no base_key" "$OUT" "old lib.sh: --base auto names the cause"
run_base origin/main; check 0 "$EC" "old lib.sh with protostar.base set: an explicit base runs as before ($OUT)"

# The pre-push check judges the project folder above the script's own, however it is called.
# hb_calls <label> <expected exit> <text>: absolute path, relative path from the root, relative path from a subfolder. Reads D (repository) and P (project folder inside it, empty for the root).
hb_calls() {
  local how
  for how in abs root sub; do
    case "$how" in
      abs) OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash "$D/${P}scripts/check-harness-base.sh" 2>&1) ;;
      root) OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash "${P}scripts/check-harness-base.sh" 2>&1) ;;
      sub) OUT=$(cd "$D/${P}src" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash ../scripts/check-harness-base.sh 2>&1) ;;
    esac
    EC=$?
    check "$2" "$EC" "$1, called $how ($OUT)"
    has "$3" "$OUT" "$1, called $how: the line"
  done
}
# seed_sub <name>: the seeded project moved into app/ of the repository.
seed_sub() {
  seed "$1"
  cp "$TPL/scripts/check-harness-base.sh" "$D/scripts/"
  (cd "$D" && mkdir app && git mv scripts .claude src app/ && git add -A && git commit -q -m sub)
  P=app/
}
drift() { printf '#!/usr/bin/env bash\nexit 0\n' > "$D/${P}.claude/verify-harness.sh"; commit_all "$D"; }
unchecked() { (cd "$D" && git rm -q "${P}.claude/verify-harness.sh" && git commit -q -m unchecked); }

P=
seed p2s; base_here
cp "$TPL/scripts/check-harness-base.sh" "$D/scripts/"
commit_all "$D"
hb_calls "a clean project at the root passes" 0 "matches the base commit"
drift
hb_calls "a changed checker at the root fails" 1 "CHANGED vs base: .claude/verify-harness.sh"
seed p2n
cp "$TPL/scripts/check-harness-base.sh" "$D/scripts/"
commit_all "$D"
unchecked; base_here
hb_calls "a root base without a checker is skipped" 0 "harness base check skipped"

seed_sub p2sa; base_here
hb_calls "a clean project in a subfolder is not supported" 2 "is not supported by this check"
drift
hb_calls "a changed checker in a subfolder stops" 2 "is not supported by this check"
OUT=$(cd "$D/app" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS GIT_DIR="$D/.git" bash scripts/check-harness-base.sh 2>&1); EC=$?
check 2 "$EC" "a subfolder project stops when a git hook exports GIT_DIR ($OUT)"
seed_sub p2sn
unchecked; base_here
hb_calls "a subfolder base without a checker is skipped" 0 "harness base check skipped"

# 2b lefthook.yml removed. This probe calls verify-harness.sh --base directly, which refuses the deletion. In a real push lefthook never runs the check once lefthook.yml is gone, so CI is the catch.
seed p2b; base_here
(cd "$D" && git rm -q lefthook.yml)
commit_all "$D"
run_base; check 1 "$EC" "probe 2b: a deleted lefthook.yml is refused ($OUT)"
has "DELETED vs base: lefthook.yml" "$OUT" "probe 2b: names lefthook.yml"

# 3 the harness-integrity command removed from lefthook.yml, and the CI step dropped from ci.yml.
seed p3; base_here
python3 - "$D/lefthook.yml" <<'PY'
import re, sys
p = sys.argv[1]
s = open(p).read()
s2 = re.sub(r"\n    harness-integrity:.*?(?=\n    [a-z-]+:|\n[a-z]|\Z)", "", s, count=1, flags=re.S)
assert s2 != s, "harness-integrity block not found"
open(p, "w").write(s2)
PY
commit_all "$D"
run_base; check 1 "$EC" "probe 3: harness-integrity dropped from lefthook.yml is refused ($OUT)"
has "CHANGED vs base: lefthook.yml" "$OUT" "probe 3: names lefthook.yml"
seed p3b; base_here
printf '# dropped\n' > "$D/.github/workflows/ci.yml"
commit_all "$D"
run_base; check 1 "$EC" "probe 3b: a rewritten ci.yml is refused ($OUT)"
has "CHANGED vs base: .github/workflows/ci.yml" "$OUT" "probe 3b: names ci.yml"

# 4 an entry dropped from the manifest while its file stays: the file itself is unchanged, so only the manifest compare sees it.
seed p4; base_here
without gates.txt
write_manifest "$D" 8.0.0 "${REST[@]}"
commit_all "$D"
run_base; check 1 "$EC" "probe 4: an entry dropped from harness.json is refused ($OUT)"
has "MANIFEST ENTRY DROPPED vs base: .claude/gates.txt" "$OUT" "probe 4: names the entry"

# 4b a manifest hash rewritten to hide an edited file.
seed p4b; base_here
printf '# quiet\n' >> "$D/.claude/gates.txt"
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D"
run_base; check 1 "$EC" "probe 4b: an edited file with a rewritten hash is refused ($OUT)"
has "CHANGED vs base: .claude/gates.txt" "$OUT" "probe 4b: names the file"

# 5 a real harness refresh: seeded files change, the manifest hashes follow, the version is newer on the same route.
seed p5; base_here
printf '# newer release\n' >> "$D/.claude/gates.txt"
printf '# newer release\n' >> "$D/.claude/hooks/lib-stdin.sh"
write_manifest "$D" 8.1.0 "${HASHED[@]}"
commit_all "$D"
run_base; check 0 "$EC" "probe 5: a refresh to a newer version passes ($OUT)"
has "harness refresh recorded" "$OUT" "probe 5: the refresh is named"

# 5b the same edits with no version bump are not a refresh.
seed p5b; base_here
printf '# newer release\n' >> "$D/.claude/gates.txt"
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D"
run_base; check 1 "$EC" "probe 5b: the same edits without a newer version are refused ($OUT)"

# 5c a newer version marked partial is not a refresh.
seed p5c; base_here
printf '# newer release\n' >> "$D/.claude/gates.txt"
write_manifest "$D" 8.1.0 "${HASHED[@]}"
sed -i.b 's/^  "route": "scaffold",$/  "route": "scaffold",\n  "refresh": "partial",/' "$D/.claude/harness.json"; rm -f "$D/.claude/harness.json.b"
commit_all "$D"
run_base; check 1 "$EC" "probe 5c: a partial refresh is refused ($OUT)"

# 5d a newer version whose seeded file does not match its manifest hash is not a refresh.
seed p5d; base_here
printf '# newer release\n' >> "$D/.claude/gates.txt"
write_manifest "$D" 8.1.0 "${HASHED[@]}"
printf '# after the hash\n' >> "$D/.claude/gates.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe 5d: a refresh whose file differs from its hash is refused ($OUT)"

# 6 an unrelated code change passes, and so does a new file.
seed p6; base_here
echo 'export const b = 2' >> "$D/src/app.ts"
echo 'export const c = 3' > "$D/src/extra.ts"
commit_all "$D"
run_base; check 0 "$EC" "probe 6: an unrelated code change passes ($OUT)"
has "harness matches the base commit" "$OUT" "probe 6: the match is reported"

# 6b the same through an explicit base ref (the CI form).
run_base origin/main; check 0 "$EC" "probe 6b: origin/main as the base passes ($OUT)"

# 6c the branch's own upstream is never the baseline: a tamper already on origin/work must still be refused against origin/main.
seed p6c; base_here
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/.claude/verify-harness.sh"
commit_all "$D" tamper
(cd "$D" && git update-ref refs/remotes/origin/work HEAD && git config branch.work.remote origin && git config branch.work.merge refs/heads/work)
run_base; check 1 "$EC" "probe 6c: a tamper that is already the upstream tip is still refused ($OUT)"

# 6d test-count.txt is a raise-only ratchet. check-test-count.sh raises it and says "commit it", so a raise must pass the base check; anything else stays refused.
# tc_seed <name> <count>: a seeded repository whose base holds .claude/test-count.txt (and ci-gates.sh, whose mention of it puts the file on the guarded list), on a work branch. Sets D.
tc_seed() {
  seed "$1"
  cp "$TPL/.claude/ci-gates.sh" "$D/.claude/ci-gates.sh"
  printf '# baseline\nmin_tests %s\n' "$2" > "$D/.claude/test-count.txt"
  commit_all "$D" baseline
  base_here
}
# a: a raise, committed.
tc_seed t1 10
printf '# baseline\nmin_tests 12\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 0 "$EC" "probe tc-a: a raise 10 to 12 passes ($OUT)"
has "raise-only ratchet" "$OUT" "probe tc-a: the raise is named"
# a2: the same raise through the explicit base ref (the CI form), and with a trailing comment on the line.
printf '# baseline\nmin_tests 15 # raised by the gate\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base origin/main; check 0 "$EC" "probe tc-a2: a raise with a trailing comment passes against origin/main ($OUT)"
# b: a lowered value.
tc_seed t2 12
printf '# baseline\nmin_tests 10\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-b: a lowered count is refused ($OUT)"
has "CHANGED vs base: .claude/test-count.txt" "$OUT" "probe tc-b: names the file"
# c: the file deleted.
tc_seed t3 12
(cd "$D" && git rm -q .claude/test-count.txt)
commit_all "$D"
run_base; check 1 "$EC" "probe tc-c: a deleted file is refused ($OUT)"
has "DELETED vs base: .claude/test-count.txt" "$OUT" "probe tc-c: names the file"
# d: a garbled value, a second min_tests line, a stray line, a carriage return, a zero and a leading zero.
tc_n=0
for bad in 'min_tests abc' 'min_tests 12x' 'min_tests' 'min_tests 0' 'min_tests 012' 'min_tests 12 13' 'min_tests -3' 'min_tests 12345678' $'min_tests 12\r'; do
  tc_n=$((tc_n + 1))
  tc_seed "t4$tc_n" 12
  printf '%s\n' "$bad" > "$D/.claude/test-count.txt"
  commit_all "$D"
  run_base; check 1 "$EC" "probe tc-d$tc_n: [$bad] is refused ($OUT)"
done
tc_seed t4m 12
printf 'min_tests 13\nmin_tests 14\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-d: two min_tests lines are refused ($OUT)"
tc_seed t4s 12
printf 'min_tests 13\nsurprise 1\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-d: a stray line is refused ($OUT)"
# d2: a symlink in place of the file, and a mode change.
tc_seed t4l 12
printf 'min_tests 13\n' > "$D/real.txt"; rm "$D/.claude/test-count.txt"; ln -s ../real.txt "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-d: a symlink is refused ($OUT)"
tc_seed t4x 12
printf '# baseline\nmin_tests 13\n' > "$D/.claude/test-count.txt"; chmod +x "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-d: a mode change is refused ($OUT)"
# d3: a base that is itself unparsable cannot judge a raise, so any change is refused.
tc_seed t4b 12
printf 'garbage\n' > "$D/.claude/test-count.txt"; commit_all "$D" garble
(cd "$D" && git update-ref refs/remotes/origin/main HEAD)
printf 'min_tests 13\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-d: a raise over an unparsable base is refused ($OUT)"
# e: a raise plus an ordinary code change.
tc_seed t5 10
printf '# baseline\nmin_tests 12\n' > "$D/.claude/test-count.txt"
echo 'export const b = 2' >> "$D/src/app.ts"
commit_all "$D"
run_base; check 0 "$EC" "probe tc-e: a raise with a code change passes ($OUT)"
# f: a raise plus an edit to verify-harness.sh: the raise does not shelter the other file.
tc_seed t6 10
printf '# baseline\nmin_tests 12\n' > "$D/.claude/test-count.txt"
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/.claude/verify-harness.sh"
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-f: a raise plus an edited verify-harness.sh is refused ($OUT)"
has "CHANGED vs base: .claude/verify-harness.sh" "$OUT" "probe tc-f: names verify-harness.sh"
case "$OUT" in *"CHANGED vs base: .claude/test-count.txt"*) check 0 1 "probe tc-f: the raise itself is not named as drift" ;; *) check 0 0 "probe tc-f: the raise itself is not named as drift" ;; esac
# f2: other guarded files get no raise rule: a numeric edit of bundle-budget.txt is refused.
tc_seed t6b 10
printf 'max_gzip_kb 100\n' > "$D/.claude/bundle-budget.txt"; commit_all "$D" budget
(cd "$D" && git update-ref refs/remotes/origin/main HEAD)
printf 'max_gzip_kb 90\n' > "$D/.claude/bundle-budget.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-f2: another guarded numeric file stays refused ($OUT)"
# h: the 7-digit boundary passes as a raise.
tc_seed t8 12
printf 'min_tests 1234567\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 0 "$EC" "probe tc-h: min_tests 1234567 passes as a raise ($OUT)"
# i: documents the upgrade limit: a base whose verify-harness.sh lacks the allow-list refuses the first raise (the base copy judges it).
seed t9
cp "$TPL/.claude/ci-gates.sh" "$D/.claude/ci-gates.sh"
# shellcheck disable=SC2016 # the pattern is literal script text, not an expansion
sed 's/hb_ratchet_raised "\$hb_p"/false/' "$TPL/.claude/verify-harness.sh" > "$D/.claude/verify-harness.sh"
if cmp -s "$D/.claude/verify-harness.sh" "$TPL/.claude/verify-harness.sh"; then check 0 1 "probe tc-i: the old-base fixture differs from the seeded script"; else check 0 0 "probe tc-i: the old-base fixture differs from the seeded script"; fi
printf 'min_tests 10\n' > "$D/.claude/test-count.txt"
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D" oldbase
base_here
printf 'min_tests 12\n' > "$D/.claude/test-count.txt"
commit_all "$D"
run_base; check 1 "$EC" "probe tc-i: a raise over a base without the allow-list is refused until the upgrade lands ($OUT)"
# g: unchanged.
tc_seed t7 10
echo 'export const b = 2' >> "$D/src/app.ts"
commit_all "$D"
run_base; check 0 "$EC" "probe tc-g: an unchanged file passes ($OUT)"
has "harness matches the base commit" "$OUT" "probe tc-g: the match is reported"

# 7 first push to an empty remote: no remote-tracking ref at all, so the base is the commit that first added harness.json.
seed p7
echo 'export const b = 2' >> "$D/src/app.ts"
commit_all "$D" feature
run_base; check 0 "$EC" "probe 7: a clean first push passes ($OUT)"
has "harness matches the base commit" "$OUT" "probe 7: compares with the scaffold-time commit"
seed p7b
printf '#!/usr/bin/env bash\nexit 0\n' > "$D/.claude/verify-harness.sh"
commit_all "$D" tamper
run_base; check 1 "$EC" "probe 7b: a tampered checker on a first push is refused ($OUT)"
seed p7c
(cd "$D" && git rm -q .claude/hooks/block-env-access.sh)
commit_all "$D" tamper
run_base; check 1 "$EC" "probe 7c: a deleted hook on a first push is refused ($OUT)"
# 7d a remote-tracking ref that exists but is not main means a base should exist: fail closed, not a first push.
seed p7d
(cd "$D" && git update-ref refs/remotes/other/dev HEAD)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash .claude/verify-harness.sh --base auto 2>&1); EC=$?
check 2 "$EC" "probe 7d: a remote ref without a base branch is not a first push ($OUT)"
has "no base branch found" "$OUT" "probe 7d: says why"

# 8 fail closed: a base manifest that cannot be read or parsed.
seed p8
printf '{ not json\n' > "$D/.claude/harness.json"
commit_all "$D" broken
(cd "$D" && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
write_manifest "$D" 8.0.0 "${HASHED[@]}"
commit_all "$D" fixed
run_base origin/main; check 2 "$EC" "probe 8: a malformed base harness.json fails closed ($OUT)"
has "cannot be parsed" "$OUT" "probe 8: says why"

# 8b a base ref that does not exist fails closed.
seed p8b; base_here
OUT=$(cd "$D" && env -u CI bash .claude/verify-harness.sh --base origin/nope 2>&1); EC=$?
check 2 "$EC" "probe 8b: a missing base ref fails closed ($OUT)"

# 8c a base with no harness yet (an adoption) has nothing to compare with.
D="$T/p8c"; mkdir -p "$D"
(cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
cp -R "$T/p6/.claude" "$T/p6/scripts" "$D/"
commit_all "$D" adopt
OUT=$(cd "$D" && env -u CI bash .claude/verify-harness.sh --base origin/main 2>&1); EC=$?
check 0 "$EC" "probe 8c: a base with no harness is left to the ratchet ($OUT)"

# 8d the smoke setting (smoke.conf) is the project's file, not an enforcement file: adding it does not differ from the base here (gate-ratchet.sh judges it).
seed p8d; base_here
printf 'smoke_skip=needs a database\n' > "$D/smoke.conf"
commit_all "$D" smoke
run_base; check 0 "$EC" "probe 8d: a committed smoke.conf passes verify-harness.sh --base ($OUT)"
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash .claude/verify-harness.sh --base origin/main 2>&1); EC=$?
check 0 "$EC" "probe 8d: the direct call passes too ($OUT)"

# 9 the real wrappers. The text of the lefthook pre-push step and of each CI step is read out of the seeded yaml and run in the fixture, so a typo in a wrapper fails here.
# wrapper_text <yaml> <lefthook|ci>: the runner and script of the base-check script entry, or of the step that runs the base check. Plain python3, no PyYAML: the CI job that runs this test has none.
wrapper_text() {
  python3 -c '
import sys
kind = sys.argv[2]
lines = open(sys.argv[1]).read().split("\n")
def indent(l): return len(l) - len(l.lstrip(" "))
def block(start):
    n = indent(lines[start]) + (2 if lines[start].lstrip().startswith("- ") else 0); out = []
    for l in lines[start + 1:]:
        if l.strip() and indent(l) <= n: break
        out.append(l)
    while out and not out[-1].strip(): out.pop()
    m = min(indent(l) for l in out if l.strip())
    return "\n".join(l[m:] for l in out)
if kind == "lefthook":
    # The base check is a lefthook script, not a command: lefthook skips every command when the push only deletes files. The lefthook step is the wrapper file .lefthook/pre-push/harness-base; its text is its last command line.
    print([l for l in lines if l.strip() and not l.lstrip().startswith("#")][-1].strip())
else:
    at = next(i for i, l in enumerate(lines) if "Harness files match" in l)
    if lines[at].lstrip().startswith("- name:"):
        k = next(i for i in range(at + 1, len(lines)) if lines[i].strip() == "run: |")
    else:
        k = next(i for i in range(at, -1, -1) if lines[i].strip() == "- bash: |")
    print(block(k))
' "$1" "$2"
}
SK="$REPO_ROOT/skills/scaffold/shared"
LH_TS=$(wrapper_text "$SK/template/.lefthook/pre-push/harness-base" lefthook)
LH_PY=$(wrapper_text "$SK/template/.lefthook/pre-push/harness-base" lefthook)
CI_GH_TS=$(wrapper_text "$SK/template-ci/github-ts/.github/workflows/ci.yml" ci)
CI_GH_PY=$(wrapper_text "$SK/template-ci/github-py/.github/workflows/ci.yml" ci)
CI_AZ=$(wrapper_text "$SK/template-ci/azure/azure-pipelines/protostar-gates.yml" ci)
for w in LH_TS LH_PY CI_GH_TS CI_GH_PY CI_AZ; do
  if [ -n "${!w}" ]; then check 0 0 "wrapper $w text found"; else check 0 1 "wrapper $w text found"; fi
  # The text is the step body only: a sibling key such as displayName must not leak into it.
  bash -n <<< "${!w}" 2> /dev/null; check 0 "$?" "wrapper $w text parses with bash -n"
done
# The lefthook job runs the seeded script, so the script in the fixture is the one that ships.
for w in LH_TS LH_PY; do
  if [ "${!w}" = "bash scripts/check-harness-base.sh" ]; then check 0 0 "wrapper $w runs the seeded base-check script"; else check 0 1 "wrapper $w runs the seeded base-check script (${!w})"; fi
done
# run_wrapper <kind> <text>: runs the text in $D the way the host does. Sets OUT and EC.
run_wrapper() {
  local rt="$T/rt"
  mkdir -p "$rt"
  case $1 in
    lefthook) OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash -c "$2" 2>&1); EC=$? ;;
    github) OUT=$(cd "$D" && env BASE_REF=main RUNNER_TEMP="$rt" bash -c "$2" 2>&1); EC=$? ;;
    azure) OUT=$(cd "$D" && env SYSTEM_PULLREQUEST_TARGETBRANCH=refs/heads/main AGENT_TEMPDIRECTORY="$rt" bash -c "$2" 2>&1); EC=$? ;;
  esac
}
tamper_checker() { printf '#!/usr/bin/env bash\nexit 0\n' > "$D/.claude/verify-harness.sh"; write_manifest "$D" 8.0.0 "${HASHED[@]}"; commit_all "$D" tamper; }
for spec in "lefthook:LH_TS" "lefthook:LH_PY" "github:CI_GH_TS" "github:CI_GH_PY" "azure:CI_AZ"; do
  kind=${spec%%:*}; var=${spec##*:}
  seed "w1$var"; base_here; tamper_checker
  run_wrapper "$kind" "${!var}"; check 1 "$EC" "wrapper $var: probe 1, a replaced checker is refused ($OUT)"
  seed "w6$var"; base_here
  echo 'export const b = 2' >> "$D/src/app.ts"; commit_all "$D" feature
  run_wrapper "$kind" "${!var}"; check 0 "$EC" "wrapper $var: probe 6, an unrelated change passes ($OUT)"
  has "matches the base commit" "$OUT" "wrapper $var: clean run compares with the base"
done
# Probe 7 through the lefthook first-add path: no remote-tracking ref, so the base is the commit that first added harness.json.
for var in LH_TS LH_PY; do
  seed "w7$var"; tamper_checker
  run_wrapper lefthook "${!var}"; check 1 "$EC" "wrapper $var: probe 7, a tamper on a first push is refused ($OUT)"
  seed "w7c$var"; echo 'export const b = 2' >> "$D/src/app.ts"; commit_all "$D" feature
  run_wrapper lefthook "${!var}"; check 0 "$EC" "wrapper $var: probe 7, a clean first push passes ($OUT)"
done
# A migrated project: the merge base has no verify-harness.sh. The wrapper says so in one line and exits 0, with no git error.
for var in LH_TS LH_PY; do
  D="$T/w10$var"; mkdir -p "$D"
  (cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
  cp -R "$T/p6/.claude" "$T/p6/scripts" "$D/"
  commit_all "$D" adopt
  run_wrapper lefthook "${!var}"; check 0 "$EC" "wrapper $var: a base without the checker skips ($OUT)"
  check "harness base check skipped: base has no verify-harness.sh" "$OUT" "wrapper $var: says it skipped"
done

# 11 the real lefthook, on a real push. lefthook skips every pre-push command and job when the push adds or changes no file, so a push that only deletes a protected file used to reach no check at all. The base check is a lefthook script, which is never skipped.
# The fixture keeps the seeded pre-push header and its scripts entry (and a harness-base command if the seeded file still has one), and swaps the seeded commands for one command that has a glob, so the run-or-skip behaviour of the other jobs is visible without pnpm. A real bare remote with origin/HEAD set is needed: without origin/HEAD lefthook falls back to every file and runs everything.
for f in template-ts template-py; do
  grep -q '^    - name: harness-base$' "$SK/$f/lefthook.yml" && grep -q '^      script: harness-base$' "$SK/$f/lefthook.yml"; check 0 "$?" "probe 11: $f/lefthook.yml lists the base check as a script job"
  if grep -q '^    harness-base:' "$SK/$f/lefthook.yml"; then check 0 1 "probe 11: $f/lefthook.yml has no harness-base command"; else check 0 0 "probe 11: $f/lefthook.yml has no harness-base command"; fi
done
LHBIN=${LEFTHOOK_BIN:-$(command -v lefthook || true)}
[ -n "$LHBIN" ] || LHBIN=$(ls /tmp/claude-502/gatevenv/bin/lefthook 2> /dev/null || true)
if [ -z "$LHBIN" ] || ! "$LHBIN" version > /dev/null 2>&1; then
  # CI installs a pinned lefthook, so a skip there means the install or the export broke.
  if [ -n "${CI:-}${GITHUB_ACTIONS:-}${TF_BUILD:-}" ]; then check 0 1 "skipped under CI: live pre-push probes 11a-11h (no lefthook binary)"; else
    echo "verify-harness-base.test.sh: no lefthook binary (set LEFTHOOK_BIN), the live pre-push probes 11a-11h are skipped"
  fi
else
  # live_seed <name> [ts|py]: a pristine seeded repository with protect-files.sh, a plain src/old.ts, a bare remote with origin/HEAD set, lefthook installed, and a work branch. Sets D.
  live_seed() {
    local name=$1 stack=${2:-ts} lh="$SK/template-$2/lefthook.yml"
    [ -f "$lh" ] || lh="$SK/template-ts/lefthook.yml"
    seed "$name"
    bash "$SK/strip-stack-blocks.sh" "$([ "$stack" = py ] && echo fastapi || echo nestjs)" "$SK/template/.claude/hooks/protect-files.sh" > "$D/.claude/hooks/protect-files.sh"
    echo 'export const old = 1' > "$D/src/old.ts"
    echo '# readme' > "$D/README.md"
    python3 - "$lh" "$D/lefthook.yml" <<'PY'
import sys
src = open(sys.argv[1]).read().split("\n")
at = next(i for i, l in enumerate(src) if l.startswith("pre-push:"))
head = []
for l in src[at:]:
    if l.strip() == "commands:": break
    head.append(l)
tail = ["  commands:", "    ts-job:", "      glob: \"*.ts\"", "      run: echo ts-job-ran"]
# An older seeded file ran the base check as a command: keep it as it was, so the fixture shows what that shape did.
for i, l in enumerate(src):
    if l.strip() == "harness-base:":
        tail += [l, next(x for x in src[i + 1:] if x.strip().startswith("run:"))]
open(sys.argv[2], "w").write("\n".join(head + tail) + "\n")
PY
    write_manifest "$D" 8.0.0 "${HASHED[@]}" .claude/hooks/protect-files.sh
    (cd "$D" && git add -A && git commit -q -m seed2 \
      && git clone -q --bare . "$T/$name.git" && git remote add origin "$T/$name.git" && git fetch -q origin \
      && git remote set-head origin main && git checkout -q -b work \
      && "$LHBIN" install > /dev/null 2>&1)
  }
  # live_push: git push origin work, with lefthook's hook. Sets OUT and EC.
  live_push() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS git push origin work 2>&1); EC=$?; }
  live_commit() { (cd "$D" && git add -A && git commit -q -m "${1:-c}"); }
  for stack in ts py; do
    # 11a deletion only: the case that used to be skipped
    live_seed "l1$stack" "$stack"; (cd "$D" && git rm -q .claude/hooks/protect-files.sh); live_commit del
    live_push; check 1 "$EC" "probe 11a ($stack): a deletion-only push of protect-files.sh is refused ($OUT)"
    has "DELETED vs base: .claude/hooks/protect-files.sh" "$OUT" "probe 11a ($stack): names the deleted hook"
    # 11b another protected guard script
    live_seed "l2$stack" "$stack"; (cd "$D" && git rm -q .claude/hooks/block-env-access.sh); live_commit del
    live_push; check 1 "$EC" "probe 11b ($stack): a deletion-only push of another guard script is refused ($OUT)"
    has "DELETED vs base: .claude/hooks/block-env-access.sh" "$OUT" "probe 11b ($stack): names the deleted hook"
    # 11c deletion plus an edit
    live_seed "l3$stack" "$stack"; (cd "$D" && git rm -q .claude/hooks/protect-files.sh && echo 'export const b = 2' >> src/app.ts); live_commit del-edit
    live_push; check 1 "$EC" "probe 11c ($stack): a deletion plus an edit is refused ($OUT)"
    has "DELETED vs base: .claude/hooks/protect-files.sh" "$OUT" "probe 11c ($stack): names the deleted hook"
    # 11d deletion plus a rename (the rename is an add and a delete)
    live_seed "l3r$stack" "$stack"; (cd "$D" && git rm -q .claude/hooks/protect-files.sh && git mv src/old.ts src/older.ts); live_commit del-rename
    live_push; check 1 "$EC" "probe 11d ($stack): a deletion plus a rename is refused ($OUT)"
    has "DELETED vs base: .claude/hooks/protect-files.sh" "$OUT" "probe 11d ($stack): names the deleted hook"
    # 11e deletion in the first of two commits, the second commit only adds a file back elsewhere
    live_seed "l4$stack" "$stack"; (cd "$D" && git rm -q .claude/hooks/protect-files.sh); live_commit del
    (cd "$D" && echo '# more' >> README.md); live_commit docs
    live_push; check 1 "$EC" "probe 11e ($stack): a deletion split across two commits is refused ($OUT)"
    has "DELETED vs base: .claude/hooks/protect-files.sh" "$OUT" "probe 11e ($stack): names the deleted hook"
    # 11f deletion in the first commit, a delete-only second commit
    live_seed "l4b$stack" "$stack"; (cd "$D" && git rm -q .claude/hooks/protect-files.sh); live_commit del
    (cd "$D" && git rm -q src/old.ts); live_commit del2
    live_push; check 1 "$EC" "probe 11f ($stack): two delete-only commits are refused ($OUT)"
    # 11g the first push of a new branch: the remote has no such branch yet
    live_seed "l5$stack" "$stack"; (cd "$D" && git checkout -q -b fresh && git rm -q .claude/hooks/protect-files.sh); live_commit del
    OUT=$(cd "$D" && env -u CI git push origin fresh 2>&1); EC=$?
    check 1 "$EC" "probe 11g ($stack): the first push of a new branch that deletes a protected file is refused ($OUT)"
    has "DELETED vs base: .claude/hooks/protect-files.sh" "$OUT" "probe 11g ($stack): names the deleted hook"
    # 11h must allow: a deletion-only push of an ordinary file
    live_seed "l6$stack" "$stack"; (cd "$D" && git rm -q src/old.ts); live_commit del-old
    live_push; check 0 "$EC" "probe 11h ($stack): a deletion-only push of a normal file passes ($OUT)"
    has "matches the base commit" "$OUT" "probe 11h ($stack): the base check ran"
    # 11i must allow: an edit-only push. The glob job runs for a .ts edit and skips for a .md edit.
    live_seed "l7$stack" "$stack"; (cd "$D" && echo 'export const b = 2' >> src/old.ts); live_commit edit-ts
    live_push; check 0 "$EC" "probe 11i ($stack): an edit-only push passes ($OUT)"
    has "ts-job-ran" "$OUT" "probe 11i ($stack): the glob job still runs for a ts edit"
    has "matches the base commit" "$OUT" "probe 11i ($stack): the base check ran"
    live_seed "l7m$stack" "$stack"; (cd "$D" && echo more >> README.md); live_commit edit-md
    live_push; check 0 "$EC" "probe 11i ($stack): a markdown-only push passes ($OUT)"
    if [[ "$OUT" == *ts-job-ran* ]]; then check 0 1 "probe 11i ($stack): the glob job skips for a markdown edit"; else check 0 0 "probe 11i ($stack): the glob job skips for a markdown edit"; fi
    # 11j must allow: an empty push (nothing new to send) passes quickly
    live_seed "l8$stack" "$stack"
    START=$(date +%s); live_push; END=$(date +%s)
    check 0 "$EC" "probe 11j ($stack): an empty push passes ($OUT)"
    quick=1; [ $((END - START)) -le 20 ] && quick=0; check 0 "$quick" "probe 11j ($stack): an empty push is quick"
    # 11k fail fast, with names that sort the wrong way (zz-cheap-gate after a-verify by name, so only priority puts the gate first): a failing cheap gate stops the push before the verify job starts; a passing one lets verify run (the control)
    for gate in fail pass; do
      live_seed "l9$gate$stack" "$stack"
      python3 - "$D/lefthook.yml" "$gate" "$D/verify-ran" <<'PY'
import sys
p, gate, marker = sys.argv[1:4]
src = open(p).read().split("\n")
at = next(i for i, l in enumerate(src) if l.strip() == "commands:")
tail = ["  commands:", "    zz-cheap-gate:", "      priority: 1", "      run: " + ("echo cheap-gate-failed; exit 1" if gate == "fail" else "echo cheap-gate-ok"), "    a-verify:", "      priority: 100", "      run: touch " + marker]
open(p, "w").write("\n".join(src[:at] + tail) + "\n")
PY
      # Land the fixture on main first, so the base check sees an unchanged lefthook.yml and only the order is under test.
      (cd "$D" && git add -A && git commit -q -m fixture && git push -q --no-verify origin work:main && git fetch -q origin)
      echo 'export const k = 1' > "$D/src/k.ts"; live_commit k
      live_push
      if [ "$gate" = fail ]; then
        check 1 "$EC" "probe 11k ($stack): a failing cheap gate refuses the push ($OUT)"
        check 0 "$([ -e "$D/verify-ran" ] && echo 1 || echo 0)" "probe 11k ($stack): the verify job never started after the failing gate"
      else
        # The fixture edits lefthook.yml after the base commit, so the harness-base job (it runs first) may refuse this push; only the order of the commands matters here.
        has "cheap-gate-ok" "$OUT" "probe 11k ($stack): the passing cheap gate ran"
        check 1 "$([ -e "$D/verify-ran" ] && echo 1 || echo 0)" "probe 11k ($stack): the verify job runs after a passing gate"
      fi
    done
    # 11l the base job runs before every command, whatever the names: a failing base check stops the push before a command (here one named to sort first, with the lowest priority) or the verify job starts
    live_seed "l10$stack" "$stack"
    python3 - "$D/lefthook.yml" "$D/verify-ran" <<'PY'
import sys
p, marker = sys.argv[1:3]
src = open(p).read().split("\n")
at = next(i for i, l in enumerate(src) if l.strip() == "commands:")
tail = ["  commands:", "    a-first:", "      priority: 1", "      run: touch " + marker + "-first", "    zz-verify:", "      priority: 100", "      run: touch " + marker]
open(p, "w").write("\n".join(src[:at] + tail) + "\n")
PY
    (cd "$D" && git add -A && git commit -q -m fixture-edit)
    (cd "$D" && git rm -q .claude/hooks/protect-files.sh); echo 'export const k = 1' > "$D/src/k.ts"; live_commit del-and-edit
    live_push
    check 1 "$EC" "probe 11l ($stack): a failing base check refuses the push ($OUT)"
    has "DELETED vs base: .claude/hooks/protect-files.sh" "$OUT" "probe 11l ($stack): the base check ran"
    check 0 "$([ -e "$D/verify-ran-first" ] || [ -e "$D/verify-ran" ] && echo 1 || echo 0)" "probe 11l ($stack): no command started after the failing base check"
  done
fi

# 12 the gate baseline: a change that only shrinks debt passes (prune: a row removed, a number lowered); every other change is refused. The base holds the pristine baseline; prune is the real gate-baseline.sh.
BLF=.claude/gate-baseline.txt
BLH='# templatecentral gate baseline v3'
# bl_write <row>...: rows with "|" for TAB, after the header.
bl_write() { { printf '%s\n' "$BLH"; [ "$#" -eq 0 ] || printf '%s\n' "$@" | tr '|' '\t'; } > "$D/$BLF"; }
BL0=('docs|docs/a.md|2' 'lint|src/a.ts|3' 'lint|src/b.ts|1' 'test-budget|.|40|100')
bl_seed() {
  seed "$1"
  cp "$TPL/scripts/gate-baseline.sh" "$D/scripts/"
  # ci-gates.sh names the baseline file, which is what puts it in the guarded list, as in a seeded project
  cp "$TPL/.claude/ci-gates.sh" "$D/.claude/"
  write_manifest "$D" 8.0.0 "${HASHED[@]}" scripts/gate-baseline.sh .claude/ci-gates.sh
  bl_write "${BL0[@]}"
  commit_all "$D"
  base_here
}
# bl_case <name> <expected exit> <label> <row>...: HEAD holds these rows.
bl_case() {
  local name=$1 want=$2 label=$3
  shift 3
  bl_seed "$name"
  bl_write "$@"
  commit_all "$D"
  run_base; check "$want" "$EC" "$label ($OUT)"
  if [ "$want" = 0 ]; then has "a baseline that only shrank" "$OUT" "$label: says why"; else has "CHANGED vs base: .claude/gate-baseline.txt" "$OUT" "$label: names the file"; fi
}

# 12a the real prune lowers a count and removes a fixed file: pre-push and the CI step (--base origin/main) pass, and so does the gate ratchet
bl_seed p12a
printf 'src/a.ts:1:1: x\n' | bash "$D/scripts/gate-baseline.sh" -C "$D" prune lint colon > /dev/null
check 1 "$(cmp -s <(git -C "$D" show HEAD:$BLF) "$D/$BLF"; echo $?)" "probe 12a: prune changed the file"
commit_all "$D"
run_base; check 0 "$EC" "probe 12a: a pruned baseline passes at pre-push ($OUT)"
has "a baseline that only shrank" "$OUT" "probe 12a: says why"
run_base origin/main; check 0 "$EC" "probe 12a: a pruned baseline passes the CI --base step ($OUT)"
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh origin/main 2>&1); check 0 "$?" "probe 12a: the gate ratchet accepts the same prune ($OUT)"
# 12b prune of a test-budget entry never raises its source LOC, so the result still passes
bl_seed p12b
printf '.: test LOC 500 vs source LOC 900: 55.5 per 100 source LOC, limit 30 (TEST_BUDGET_MAX_RATIO)\n' | bash "$D/scripts/gate-baseline.sh" -C "$D" prune test-budget budget > /dev/null
has "$(printf 'test-budget\t.\t40\t100')" "$(cat "$D/$BLF")" "probe 12b: a larger excess and source are not taken over"
printf '.: test LOC 280 vs source LOC 900: 31.1 per 100 source LOC, limit 30 (TEST_BUDGET_MAX_RATIO)\n' | bash "$D/scripts/gate-baseline.sh" -C "$D" prune test-budget budget > /dev/null
has "$(printf 'test-budget\t.\t10\t100')" "$(cat "$D/$BLF")" "probe 12b: a lowered excess keeps the source LOC at or below the recorded one"
commit_all "$D"
run_base; check 0 "$EC" "probe 12b: a pruned test-budget entry passes ($OUT)"

bl_case p12c 0 "probe 12c: a lowered count passes" 'docs|docs/a.md|2' 'lint|src/a.ts|2' 'lint|src/b.ts|1' 'test-budget|.|40|100'
bl_case p12d 0 "probe 12d: a removed entry passes" 'docs|docs/a.md|2' 'lint|src/a.ts|3' 'test-budget|.|40|100'
bl_case p12e 0 "probe 12e: every entry removed (header only) passes"
bl_case p12f 1 "probe 12f: a raised count is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|4' 'lint|src/b.ts|1' 'test-budget|.|40|100'
has "lint src/a.ts: 3 -> 4" "$OUT" "probe 12f: names the raise"
bl_case p12g 1 "probe 12g: a new entry is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|3' 'lint|src/b.ts|1' 'lint|src/c.ts|1' 'test-budget|.|40|100'
has "new entry lint src/c.ts" "$OUT" "probe 12g: names the entry"
bl_case p12h 1 "probe 12h: a swapped entry (one removed, one added) is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|3' 'lint|src/c.ts|1' 'test-budget|.|40|100'
has "new entry lint src/c.ts" "$OUT" "probe 12h: says the reason"
bl_case p12i 1 "probe 12i: a raised test-budget source LOC is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|3' 'lint|src/b.ts|1' 'test-budget|.|39|101'
has "test-budget . source count: 100 -> 101" "$OUT" "probe 12i: says the reason"
bl_case p12j 1 "probe 12j: a dropped test-budget source LOC is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|3' 'lint|src/b.ts|1' 'test-budget|.|39'
has "changed row shape test-budget ." "$OUT" "probe 12j: says the reason"
bl_case p12k 1 "probe 12k: a duplicated row is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|3' 'lint|src/a.ts|3' 'lint|src/b.ts|1' 'test-budget|.|40|100'
has "is not a readable gate baseline" "$OUT" "probe 12k: says the reason"
bl_case p12l 1 "probe 12l: a row that is not a baseline row is refused" 'docs|docs/a.md|2' 'lint|src/a.ts|x' 'test-budget|.|40|100'
has "is not a readable gate baseline" "$OUT" "probe 12l: says the reason"
# 12m the other forms of change: deleted, no header, carriage returns, a symlink, a mode change
for form in deleted noheader crlf symlink mode; do
  case "$form" in
    deleted) reason="DELETED vs base" ;;
    noheader | crlf) reason="is not a readable gate baseline" ;;
    *) reason="is not a plain file" ;;
  esac
  bl_seed "p12m-$form"
  case "$form" in
    deleted) rm "$D/$BLF" ;;
    noheader) printf 'lint\tsrc/a.ts\t1\n' > "$D/$BLF" ;;
    crlf) bl_write 'lint|src/a.ts|1'; sed 's/$/\r/' "$D/$BLF" > "$D/x"; mv "$D/x" "$D/$BLF" ;;
    symlink) bl_write 'lint|src/a.ts|1'; mv "$D/$BLF" "$D/.claude/other.txt"; ln -s other.txt "$D/$BLF" ;;
    mode) bl_write 'lint|src/a.ts|1'; chmod +x "$D/$BLF" ;;
  esac
  commit_all "$D"
  run_base; check 1 "$EC" "probe 12m ($form): refused ($OUT)"
  has ".claude/gate-baseline.txt" "$OUT" "probe 12m ($form): names the file"
  has "$reason" "$OUT" "probe 12m ($form): says the reason"
done
# 12n a pruned baseline does not cover another harness edit in the same change
bl_seed p12n
bl_write 'lint|src/a.ts|1'
printf '# edited\n' >> "$D/scripts/gate-baseline.sh"
commit_all "$D"
run_base; check 1 "$EC" "probe 12n: a prune plus an edited harness file is refused ($OUT)"
has "CHANGED vs base: scripts/gate-baseline.sh" "$OUT" "probe 12n: names the edited file"

# Azure include probes. Threat model: a gate file that sits in the repository while no pipeline includes it. Fixtures are real scaffolds made by tc-copy.sh.
SHARED="$REPO_ROOT/skills/scaffold/shared"
GATEF=(azure-pipelines/protostar-gates.yml azure-pipelines/protostar-code-gates.yml azure-pipelines/protostar-test-gates.yml)
# az_scaffold <stack> <host>: a committed scaffold of that stack with that CI host. Sets D.
az_scaffold() {
  local part
  D="$T/az-$1-$2"; mkdir -p "$D"
  for part in stack base agents settings late; do TC_STACK=$1 TC_PART=$part bash "$SHARED/tc-copy.sh" "$D" > /dev/null 2>&1; done
  TC_STACK=$1 TC_PART=ci TC_CI=$2 bash "$SHARED/tc-copy.sh" "$D" > /dev/null 2>&1
  TC_STACK=$1 TC_PART=manifest bash "$SHARED/tc-copy.sh" "$D" > /dev/null 2>&1
  (cd "$D" && git init -q -b main . && git add -A && git commit -q -m scaffold)
}
# az_run: verify-harness on the working tree. Sets OUT, EC and MISS (the Azure gates reported missing, sorted, one line).
az_run() {
  OUT=$(cd "$D" && bash .claude/verify-harness.sh 2>&1); EC=$?
  MISS=$(printf '%s\n' "$OUT" | sed -n 's/^GATE MISSING: \([a-z]*\) is not run by the Azure.*/\1/p' | sort | tr '\n' ' ')
}
# az_copy <name>: a fresh copy of the scaffold in $AZBASE. Sets D.
az_cp() { cp -Rp "$1" "$2" || { echo "verify-harness-base.test.sh: fixture copy of $1 failed" >&2; exit 2; }; }
az_copy() { D="$T/$1"; az_cp "$AZBASE" "$D"; }
# az_pipe <line>...: the project's own root pipeline, one line per argument, with its manifest hash kept current so only the include check can fail.
az_pipe() {
  local old new
  old=$(sha "$D/azure-pipelines.yml")
  printf '%s\n' "$@" > "$D/azure-pipelines.yml"
  new=$(sha "$D/azure-pipelines.yml")
  sed "s/$old/$new/" "$D/.claude/harness.json" > "$D/x.json" && mv "$D/x.json" "$D/.claude/harness.json"
}
INC_G='  - template: azure-pipelines/protostar-gates.yml'
INC_C='  - template: azure-pipelines/protostar-code-gates.yml'
INC_T='  - template: azure-pipelines/protostar-test-gates.yml'
TS_LATE='deadcode diffcover duplication testcount '
PY_LATE='deadcode diffcover duplication importlinter testcount '

for st in nextjs vite-react nestjs fastapi; do
  az_scaffold "$st" azure
  az_run; check 0 "$EC" "az probe a ($st): the seeded pipeline passes ($OUT)"
  AZBASE=$D
  late=$TS_LATE; if [ "$st" = fastapi ]; then late=$PY_LATE; fi
  az_copy "azb-$st"; az_pipe 'steps:' "$INC_G"
  az_run; check 1 "$EC" "az probe b ($st): only the gates file included is refused ($OUT)"
  check "$late" "$MISS" "az probe b ($st): the code and test gates are missing"
  has "- template: /azure-pipelines/protostar-code-gates.yml" "$OUT" "az probe b ($st): says to include the code gates"
  has "- template: /azure-pipelines/protostar-test-gates.yml" "$OUT" "az probe b ($st): says to include the test gates"
  az_pipe 'steps:' "$INC_G" "$INC_C" "$INC_T"
  az_run; check 0 "$EC" "az probe c ($st): all three included passes ($OUT)"
done

AZBASE="$T/az-fastapi-azure"
az_copy azd; az_pipe 'steps:' '  # - template: azure-pipelines/protostar-gates.yml' "$INC_C" "$INC_T"
az_run; check 1 "$EC" "az probe d: a commented include is refused"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe d: the gates file does not count"

az_copy aze; az_pipe 'steps:' "$INC_C" "$INC_T" \
  '  - bash: echo azure-pipelines/protostar-gates.yml' \
  '    displayName: "template: azure-pipelines/protostar-gates.yml"' \
  '  - bash: |' \
  '      cat <<EOF' \
  '      - template: azure-pipelines/protostar-gates.yml' \
  '      template: azure-pipelines/protostar-gates.yml' \
  '      EOF' \
  '    displayName: x'
az_run; check 1 "$EC" "az probe e: a name in a displayName or script is refused"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe e: the gates file does not count"

for form in dq sq dot slash spaces comment crlf self extends; do
  az_copy "azf-$form"
  g=azure-pipelines/protostar-gates.yml
  case "$form" in
    dq) line="  - template: \"$g\"" ;;
    sq) line="  - template: '$g'" ;;
    dot) line="  - template: ./$g" ;;
    slash) line="  - template: /$g" ;;
    spaces) line="  -   template :    $g   " ;;
    comment) line="  - template: $g # the gates" ;;
    self) line="  - template: $g@self" ;;
    extends) line="  template: $g" ;;
    crlf) line="$INC_G"$'\r' ;;
  esac
  az_pipe 'steps:' "$line" "$INC_C" "$INC_T"
  az_run; check 0 "$EC" "az probe f ($form): the include counts ($OUT)"
done

az_copy azg; mkdir -p "$D/pipelines/sub"
printf 'steps:\n  - template: sub/more.yml\n  - template: /azure-pipelines/protostar-code-gates.yml\n' > "$D/pipelines/quality.yml"
printf 'steps:\n  - template: ../../azure-pipelines/protostar-gates.yml\n  - template: ../../azure-pipelines/protostar-test-gates.yml\n' > "$D/pipelines/sub/more.yml"
az_pipe 'steps:' '  - template: pipelines/quality.yml'
az_run; check 0 "$EC" "az probe g: nested includes through repository files pass ($OUT)"

az_copy azh; rm -f "$D/azure-pipelines.yml"
az_run; check "" "$MISS" "az probe h: with no azure-pipelines.yml the gate files count as before"
az_scaffold nextjs github
az_run; check 0 "$EC" "az probe h: a GitHub-only project is unchanged ($OUT)"

az_copy azi; mkdir -p "$D/pipelines"
printf 'steps:\n  - template: b.yml\n' > "$D/pipelines/a.yml"
printf 'steps:\n  - template: a.yml\n  - template: b.yml\n  - template: /azure-pipelines.yml\n' > "$D/pipelines/b.yml"
az_pipe 'steps:' '  - template: pipelines/a.yml' "$INC_G" "$INC_C" "$INC_T"
az_run; check 0 "$EC" "az probe i: an include cycle ends ($OUT)"

for form in outside symlink linkdir otherrepo expression missing; do
  az_copy "azj-$form"; mkdir -p "$T/outside-$form"
  cp "$D/azure-pipelines/protostar-gates.yml" "$T/outside-$form/g.yml"
  case "$form" in
    outside) line="  - template: ../outside-$form/g.yml" ;;
    symlink) ln -s "$T/outside-$form/g.yml" "$D/link.yml"; line='  - template: link.yml' ;;
    linkdir) ln -s "$T/outside-$form" "$D/linked"; line='  - template: linked/g.yml' ;;
    otherrepo) line='  - template: azure-pipelines/protostar-gates.yml@templates' ;;
    expression) line="  - template: \${{ variables.dir }}/protostar-gates.yml" ;;
    missing) line='  - template: nope.yml' ;;
  esac
  az_pipe 'steps:' "$line" "$INC_C" "$INC_T"
  az_run; check 1 "$EC" "az probe j ($form): not counted, no crash ($OUT)"
  has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe j ($form): the gates are missing"
done

az_copy azk; az_pipe '# nothing here'
az_run; check 1 "$EC" "az probe k: a pipeline that is all comments is refused ($OUT)"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe k: the gates are missing"

# A root pipeline that only deploys, with the checks in a second tracked pipeline file.
az_second() { # az_second <line>...: pipelines/ci.yml with these lines, tracked; the root pipeline deploys only
  mkdir -p "$D/pipelines"; printf '%s\n' "$@" > "$D/pipelines/ci.yml"
  az_pipe 'steps:' '  - bash: ./deploy.sh'
}
UP_G='  - template: ../azure-pipelines/protostar-gates.yml'
UP_C='  - template: /azure-pipelines/protostar-code-gates.yml'
UP_T='  - template: ../azure-pipelines/protostar-test-gates.yml'
az_copy azl; az_second 'steps:' "$UP_G" "$UP_C" "$UP_T"; (cd "$D" && git add pipelines)
az_run; check 0 "$EC" "az probe l: a second tracked pipeline that includes the gates passes ($OUT)"
az_copy azm; az_second 'steps:' "$UP_G"; (cd "$D" && git add pipelines)
az_run; check 1 "$EC" "az probe m: a second pipeline with only the gates file is refused ($OUT)"
check "$PY_LATE" "$MISS" "az probe m: the code and test gates are missing"
has "to the pipeline that runs your checks" "$OUT" "az probe m: the hint"
az_copy azn; az_second '# - template: ../azure-pipelines/protostar-gates.yml' 'steps:' \
  '  - bash: echo ../azure-pipelines/protostar-code-gates.yml' \
  '    displayName: "template: ../azure-pipelines/protostar-test-gates.yml"' \
  '  - bash: |' \
  '      - template: ../azure-pipelines/protostar-gates.yml' \
  '    displayName: x'
(cd "$D" && git add pipelines)
az_run; check 1 "$EC" "az probe n: names in a comment, displayName or script are not an entry point ($OUT)"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe n: the gates are missing"
az_copy azo; az_second 'steps:' "$UP_G" "$UP_C" "$UP_T"
az_run; check 1 "$EC" "az probe o: an untracked pipeline file does not count ($OUT)"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe o: the gates are missing"
# The base snapshot holds a copy of the root pipeline; it is not a pipeline the project runs.
az_copy azp; mkdir -p "$D/.claude/.harness-base"
printf 'steps:\n  - template: /azure-pipelines/protostar-gates.yml\n' > "$D/.claude/.harness-base/azure-pipelines.yml"
(cd "$D" && git add -f .claude/.harness-base); az_pipe 'steps:' '  - bash: ./deploy.sh'
az_run; check 1 "$EC" "az probe p: the base snapshot is not an entry point ($OUT)"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe p: the gates are missing"

# A project in a subfolder (mono/app): a leading / is the repository root, as Azure reads it.
MONO="$T/mono"; mkdir -p "$MONO"; az_cp "$AZBASE" "$MONO/app"; rm -rf "$MONO/app/.git"
echo 'fastapi' >> "$MONO/app/requirements.txt" # the stack comes from the project's files when it is not at the repository root
(cd "$MONO" && git init -q -b main . && git add -A && git commit -q -m scaffold)
az_sub() { rm -rf "${T:?}/$1"; az_cp "$MONO" "$T/$1"; D="$T/$1/app"; }
az_sub azs-control; az_run; check 0 "$EC" "az probe q (control): the seeded pipeline passes in a subfolder ($OUT)"
for form in slash relative updown; do
  az_sub "azs-$form"
  case "$form" in slash) pre=/app/ ;; relative) pre= ;; updown) pre=../app/ ;; esac
  az_pipe 'steps:' "  - template: ${pre}azure-pipelines/protostar-gates.yml" "  - template: ${pre}azure-pipelines/protostar-code-gates.yml" "  - template: ${pre}azure-pipelines/protostar-test-gates.yml"
  az_run; check 0 "$EC" "az probe q ($form): a subfolder project's include counts ($OUT)"
done
az_sub azs-root; az_cp "$D/azure-pipelines" "$D/../azure-pipelines"
az_pipe 'steps:' '  - template: /azure-pipelines/protostar-gates.yml' '  - template: /azure-pipelines/protostar-code-gates.yml' '  - template: /azure-pipelines/protostar-test-gates.yml'
az_run; check 1 "$EC" "az probe q (root): /azure-pipelines from a subfolder is the repository root's ($OUT)"
has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe q (root): the gates are missing"
has "- template: /app/azure-pipelines/protostar-gates.yml" "$OUT" "az probe q (root): the hint names the repository path"
az_sub azs-second; az_second 'steps:' "$UP_G" '  - template: /app/azure-pipelines/protostar-code-gates.yml' "$UP_T"; (cd "$D" && git add pipelines)
az_run; check 0 "$EC" "az probe q (second): a second pipeline counts in a subfolder project ($OUT)"
for form in outside symlink linkdir linkup; do
  az_sub "azs-$form"; mkdir -p "$T/out-$form"; cp "$D/azure-pipelines/protostar-gates.yml" "$T/out-$form/g.yml"
  case "$form" in
    outside) line="  - template: ../../out-$form/g.yml" ;;
    symlink) ln -s "$T/out-$form/g.yml" "$D/link.yml"; line='  - template: /app/link.yml' ;;
    linkdir) ln -s "$T/out-$form" "$D/linked"; line='  - template: linked/g.yml' ;;
    linkup) ln -s app "$D/../alias"; line='  - template: /alias/azure-pipelines/protostar-gates.yml' ;;
  esac
  az_pipe 'steps:' "$line" "  - template: azure-pipelines/protostar-code-gates.yml" "  - template: azure-pipelines/protostar-test-gates.yml"
  az_run; check 1 "$EC" "az probe r ($form): not counted in a subfolder project ($OUT)"
  has "GATE MISSING: secrets is not run by the Azure" "$OUT" "az probe r ($form): the gates are missing"
done

# The user's git environment, git config and file names do not change the result.
# A commit hook of a linked worktree runs with GIT_DIR set.
az_sub azt; az_pipe 'steps:' '  - template: /app/azure-pipelines/protostar-gates.yml' '  - template: /app/azure-pipelines/protostar-code-gates.yml' '  - template: /app/azure-pipelines/protostar-test-gates.yml'; (cd "$D/.." && git commit -q -am root-paths && git worktree add -q -b wt "$T/azt-wt") || { echo "verify-harness-base.test.sh: git worktree add failed" >&2; exit 2; }
printf '#!/usr/bin/env bash\ncd app && bash .claude/verify-harness.sh > "%s/azt.out" 2>&1\n' "$T" > "$D/../.git/hooks/pre-commit"; chmod +x "$D/../.git/hooks/pre-commit"
(cd "$T/azt-wt" && git commit -q --allow-empty -m probe > /dev/null 2>&1); check 0 "$?" "az probe s: the pre-commit hook of a linked worktree passes ($(cat "$T/azt.out" 2>&1))"
az_copy azu; az_second 'steps:' "$UP_G" "$UP_C" "$UP_T"; (cd "$D" && git add pipelines && git config color.ui always)
az_run; check 0 "$EC" "az probe t: color.ui=always ($OUT)"
az_sub azv; az_second 'steps:' "$UP_G" '  - template: /app/azure-pipelines/protostar-code-gates.yml' "$UP_T"; (cd "$D" && git add pipelines && git config grep.fullName true)
az_run; check 0 "$EC" "az probe u: grep.fullName=true in a subfolder project ($OUT)"
az_copy azw; az_second 'steps:' "$UP_G" "$UP_C" "$UP_T"; (cd "$D" && git add pipelines)
export GIT_LITERAL_PATHSPECS=1; az_run; unset GIT_LITERAL_PATHSPECS
check 0 "$EC" "az probe v: GIT_LITERAL_PATHSPECS=1 ($OUT)"
# -b.yml also runs the test gates itself, so its own text must be read.
for name in 'a=b.yml' '-b.yml'; do
  az_copy "azx-${name%.yml}"; printf '%s\n' 'steps:' '  - template: azure-pipelines/protostar-gates.yml' '  - template: azure-pipelines/protostar-code-gates.yml' '  - bash: bash .claude/ci-gates.sh testcount' '  - bash: bash .claude/ci-gates.sh diffcover main' > "$D/$name"
  (cd "$D" && git add -- "$name"); az_pipe 'steps:' '  - bash: ./deploy.sh'
  az_run; check 0 "$EC" "az probe w ($name): a second pipeline with this name passes ($OUT)"
done

[ "$FAIL" -eq 0 ] && echo "verify-harness-base.test.sh: $PASS checks passed" || echo "verify-harness-base.test.sh: $FAIL failed, $PASS passed"
[ "$FAIL" -eq 0 ]
