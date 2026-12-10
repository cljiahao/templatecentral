#!/usr/bin/env bash
# scripts/seeded-review-gate.test.sh — tests for the seeded check-review-record.sh and record-review.sh in real git fixtures.
# Usage: bash scripts/seeded-review-gate.test.sh
# Runs once as a local run (CI markers cleared) and once with CI=true GITHUB_ACTIONS=true, where the gate skips.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SC="$REPO_ROOT/skills/scaffold/shared/template/scripts"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-review-gate.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-review-gate.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
hasnt() { # hasnt <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] is in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/review-gate.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# fixture <name> [noignore]: a git repo with main (also origin/main) and a feature branch one commit ahead; sets D.
fixture() {
  D="$T/$1"
  rm -rf "$D"
  mkdir -p "$D/scripts"
  cp "$SC/check-review-record.sh" "$SC/record-review.sh" "$SC/gate-ratchet.sh" "$SC/gate-ratchet-readers.sh" "$SC/gate-ratchet.facts" "$D/scripts/"
  cp "$SC/lib.sh" "$D/scripts/"
  mkdir -p "$D/.claude"
  printf '{\n  "stack": "nextjs"\n}\n' > "$D/.claude/harness.json"
  (
    cd "$D" || exit 2
    git init -q
    git checkout -q -b main
    git config user.email t@example.com
    git config user.name t
    git config commit.gpgsign false
    if [ "${2:-}" = noignore ]; then echo "node_modules/" > .gitignore; else echo ".claude/review/" > .gitignore; fi
    echo base > a.txt
    git add -A
    git commit -q -m base
    git update-ref refs/remotes/origin/main main
    git checkout -q -b feature
    echo change > b.txt
    git add -A
    git commit -q -m change
  ) || exit 2
  if [ "${2:-}" != noignore ]; then
    mkdir -p "$D/.claude/review"
    printf 'b.txt exists\n' > "$D/.claude/review/criteria.md"
  fi
}

# run <script> [args]: runs a seeded script in $D under the current mode; sets OUT and EC. Stdin comes from $IN when set.
run() {
  local s=$1
  shift
  if [ -n "${IN:-}" ]; then
    OUT=$(cd "$D" && env "${ENVARGS[@]}" "${EXTRA[@]}" bash "scripts/$s" "$@" 2>&1 < "$IN")
  else
    OUT=$(cd "$D" && env "${ENVARGS[@]}" "${EXTRA[@]}" bash "scripts/$s" "$@" 2>&1 < /dev/null)
  fi
  EC=$?
}

# reply <file> <lines...>: writes a reviewer reply.
reply() {
  local f=$1
  shift
  printf '%s\n' "$@" > "$f"
}

# gate_fail <description>: expects the gate to fail locally and to skip in CI.
gate_fail() {
  run check-review-record.sh
  if [ "$MODE" = local ]; then
    check 1 "$EC" "$1 fails ($OUT)"
  else
    check 0 "$EC" "$1 skips in CI"
    has "SKIP in CI" "$OUT" "$1 says it skipped"
  fi
}

# local_has <needle> <description>: asserts message text on the last OUT, local mode only.
local_has() {
  if [ "$MODE" = local ]; then has "$1" "$OUT" "$2"; fi
}

# prep: runs --prepare in $D.
prep() {
  run record-review.sh --prepare
}

# record_pass: prepares, then records a pass reply with no findings.
record_pass() {
  prep
  reply "$T/pass.txt" "FINDINGS: none" "VERDICT: pass"
  run record-review.sh "$T/pass.txt"
}

# manual_record <sha> <base> <hash> <verdict>: writes a record by hand.
manual_record() {
  mkdir -p "$D/.claude/review"
  mbv=$(git -C "$D" merge-base "$2" HEAD 2> /dev/null) || mbv=$(printf '%040d' 0)
  printf 'sha=%s\nbase=%s\ndiff_hash=%s\nmerge_base=%s\nverdict=%s\n' "$1" "$2" "$3" "$mbv" "$4" > "$D/.claude/review/$1.record"
}

zeros=$(printf '%064d' 0)

suite() {
  fixture nofile
  gate_fail "no record"
  local_has "no review record for commit" "no-record message"
  local_has "code-reviewer agent" "no-record message tells how to fix"
  local_has "verbatim" "fix message says to save the reply verbatim"

  fixture good
  prep
  check 0 "$EC" "prepare succeeds ($OUT)"
  has "current.diff" "$OUT" "prepare names the diff file"
  has "+change" "$(cat "$D/.claude/review/current.diff")" "prepared diff holds the change"
  reply "$T/pass.txt" "a.txt:1 | nit | naming: x | y" "VERDICT: pass"
  run record-review.sh "$T/pass.txt"
  check 0 "$EC" "record of a pass verdict succeeds ($OUT)"
  has "verdict pass" "$OUT" "record message names the verdict"
  run check-review-record.sh
  check 0 "$EC" "valid pass record passes (control) ($OUT)"
  local_has "ok, commit" "pass message"

  (cd "$D" && echo more > c.txt && git add -A && git commit -q -m more)
  gate_fail "record for another commit"

  fixture content
  (cd "$D" && echo second > c.txt && git add -A && git commit -q -m second)
  record_pass
  second_hash=$(sed -n 's/^diff_hash=//p' "$D/.claude/review/$(cd "$D" && git rev-parse HEAD).record")
  (cd "$D" && git reset -q --hard HEAD~1 && echo different > b.txt && git add -A && git commit -q -m different)
  manual_record "$(cd "$D" && git rev-parse HEAD)" origin/main "$second_hash" pass
  gate_fail "record whose hash belongs to other content"
  local_has "stale" "stale message for changed content"

  fixture stalehash
  record_pass
  sha=$(cd "$D" && git rev-parse HEAD)
  manual_record "$sha" origin/main "$zeros" pass
  gate_fail "record with another diff hash"
  local_has "stale" "stale message"

  fixture failv
  prep
  reply "$T/fail.txt" "b.txt:1 | major | errors: swallowed | rethrow" "VERDICT: fail"
  run record-review.sh "$T/fail.txt"
  check 0 "$EC" "record of a fail verdict is written ($OUT)"
  gate_fail "fail verdict"
  local_has "verdict is fail" "fail verdict message"

  fixture bad
  record_pass
  sha=$(cd "$D" && git rev-parse HEAD)
  rec="$D/.claude/review/$sha.record"
  mbv=$(git -C "$D" merge-base origin/main HEAD)
  printf 'sha=%s\nbase=origin/main\nverdict=pass\nsurprise=1\n' "$sha" > "$rec"
  printf 'merge_base=%s\n' "$mbv" >> "$rec"
  gate_fail "malformed record"
  local_has "malformed" "malformed message"
  printf 'sha=%s\nbase=--evil\ndiff_hash=%s\nverdict=pass\n' "$sha" "$zeros" > "$rec"
  gate_fail "record with an option-like base"
  printf 'sha=%s\nbase=origin/main\ndiff_hash=short\nverdict=pass\n' "$sha" > "$rec"
  printf 'merge_base=%s\n' "$mbv" >> "$rec"
  gate_fail "record with a short hash"
  printf 'sha=%s\nbase=origin/main\ndiff_hash=%s\nverdict=maybe\n' "$sha" "$zeros" > "$rec"
  printf 'merge_base=%s\n' "$mbv" >> "$rec"
  gate_fail "record with an unknown verdict"
  printf 'sha=%s\r\nbase=origin/main\r\ndiff_hash=%s\r\nverdict=pass\r\n' "$sha" "$zeros" > "$rec"
  printf 'merge_base=%s\n' "$mbv" >> "$rec"
  gate_fail "CRLF record"
  local_has "carriage return" "CRLF message"
  printf 'sha=%s\nbase=origin/main\ndiff_hash=%s\nverdict=fail\nverdict=pass\n' "$sha" "$zeros" > "$rec"
  printf 'merge_base=%s\n' "$mbv" >> "$rec"
  gate_fail "record with a duplicate key"
  local_has "duplicate verdict" "duplicate-key message"

  fixture orphan
  (cd "$D" && git checkout -q --orphan solo && git commit -q -m solo)
  manual_record "$(cd "$D" && git rev-parse HEAD)" origin/main "$zeros" pass
  gate_fail "orphan branch with no merge base"
  local_has "no merge base" "no-merge-base message"
  reply "$T/pass.txt" "FINDINGS: none" "VERDICT: pass"
  run record-review.sh "$T/pass.txt"
  check 1 "$EC" "record-review refuses with no merge base"
  has "no merge base" "$OUT" "record-review names the missing merge base"

  fixture dirty
  record_pass
  run check-review-record.sh
  check 0 "$EC" "clean tree passes (control) ($OUT)"
  echo more >> "$D/b.txt"
  gate_fail "dirty tree"
  local_has "commit the changes, then review again" "dirty-tree message"
  (cd "$D" && git checkout -q -- b.txt && echo new > untracked.txt)
  gate_fail "untracked file"
  rm -f "$D/untracked.txt"
  echo more >> "$D/b.txt"
  prep
  check 1 "$EC" "prepare refuses a dirty tree"
  has "commit the changes, then review again" "$OUT" "prepare dirty-tree message"

  fixture empty
  (cd "$D" && git checkout -q main && git checkout -q -b same)
  prep
  mkdir -p "$D/.claude/review" && echo stale > "$D/.claude/review/current.diff"
  prep
  check 0 "$EC" "prepare on a branch with nothing beyond base exits 0 ($OUT)"
  has "nothing to review" "$OUT" "empty-diff message"
  check no "$([ -e "$D/.claude/review/current.diff" ] && echo yes || echo no)" "prepare removes the stale current.diff"
  echo '+x' > "$D/.claude/review/current.diff"
  printf 'FINDINGS: none\nVERDICT: pass\n' > "$T/empty.reply"
  run record-review.sh "$T/empty.reply"
  check 1 "$EC" "recording on an empty diff is refused, not exit 3 ($OUT)"
  check 0 "$(find "$D/.claude/review" -name '*.record' | wc -l | tr -d ' ')" "no record written for an empty diff"
  manual_record "$(cd "$D" && git rev-parse HEAD)" origin/main "$zeros" pass
  gate_fail "record for a branch with no commits beyond base"
  local_has "nothing to review" "gate empty-diff message"

  fixture headbase
  EXTRA=(TC_REVIEW_BASE=HEAD)
  prep
  check 0 "$EC" "base equal to HEAD owes no review ($OUT)"
  has "nothing to review" "$OUT" "base-is-HEAD message"
  EXTRA=(TC_NOOP=1)

  fixture detached
  (cd "$D" && git checkout -q --detach)
  record_pass
  check 0 "$EC" "detached HEAD records ($OUT)"
  run check-review-record.sh
  check 0 "$EC" "detached HEAD passes (control) ($OUT)"

  fixture badbase
  EXTRA=(TC_REVIEW_BASE=nope/branch)
  prep
  check 1 "$EC" "unknown TC_REVIEW_BASE is refused"
  has "does not exist" "$OUT" "unknown-base message"
  EXTRA=(TC_REVIEW_BASE=--evil)
  prep
  check 1 "$EC" "option-like TC_REVIEW_BASE is refused"
  has "not a plain branch name" "$OUT" "option-like base message"
  EXTRA=(TC_NOOP=1)

  fixture nobase
  (cd "$D" && git update-ref -d refs/remotes/origin/main && git config branch.feature.remote . && git config branch.feature.merge refs/heads/feature)
  prep
  check 1 "$EC" "the upstream is not used as a base"
  has "no base ref found" "$OUT" "no-base message"
  EXTRA=(TC_NOOP=1)

  fixture originbase
  prep
  has "base origin/main" "$OUT" "default base is origin/main"

  # First push: no remote base at all. Local mode reviews the whole content against the empty tree; CI never takes this route.
  fixture firstpush
  (cd "$D" && git update-ref -d refs/remotes/origin/main)
  prep
  if [ "$MODE" = local ]; then
    check 0 "$EC" "first push: prepare works with no origin/main ($OUT)"
    has "base empty-tree" "$OUT" "first push: base is the empty tree"
    has "+base" "$(cat "$D/.claude/review/current.diff")" "first push: the diff holds the content of the first commit, not only the last"
    has "+change" "$(cat "$D/.claude/review/current.diff")" "first push: the diff holds the later commit"
    reply "$T/pass.txt" "FINDINGS: none" "VERDICT: pass"
    run record-review.sh "$T/pass.txt"
    check 0 "$EC" "first push: a clean review records ($OUT)"
    run check-review-record.sh
    check 0 "$EC" "first push: the recorded review passes the gate ($OUT)"
    # A second push (a base now exists) must not reuse the first-push record.
    (cd "$D" && git update-ref refs/remotes/origin/main main)
    run check-review-record.sh
    check 1 "$EC" "second push: the first-push record is refused ($OUT)"
    has "base now is 'origin/main'" "$OUT" "second push: the base mismatch is named"
    # Refused content: a fail verdict stays a failure on a first push.
    (cd "$D" && git update-ref -d refs/remotes/origin/main)
    reply "$T/fail.txt" "a.txt:1 | blocker | wrong: x | y" "VERDICT: fail"
    rm -f "$D"/.claude/review/*.record
    run record-review.sh "$T/fail.txt"
    run check-review-record.sh
    check 1 "$EC" "first push: a fail verdict is refused ($OUT)"
  else
    check 1 "$EC" "first push: CI never takes the empty-tree route ($OUT)"
  fi
  EXTRA=(TC_REVIEW_BASE=empty-tree)
  prep
  check 1 "$EC" "first push: the empty-tree token cannot be set by hand ($OUT)"
  EXTRA=(TC_REVIEW_BASE=HEAD)
  prep
  check 0 "$EC" "first push: a base override at HEAD owes no review ($OUT)"
  if [ "$MODE" = local ]; then
    run check-review-record.sh
    check 1 "$EC" "first push: a base override at HEAD leaves no passing gate ($OUT)"
  fi
  EXTRA=(TC_NOOP=1)
  # A remote-tracking ref that is not the base, or a shallow clone, is not a first push: the gate still refuses.
  fixture fpother
  (cd "$D" && git update-ref -d refs/remotes/origin/main && git update-ref refs/remotes/upstream/dev main)
  prep
  check 1 "$EC" "a remote-tracking ref that is not the base is not a first push ($OUT)"
  has "no base ref found" "$OUT" "not-first-push message"
  fixture fpdeleted
  (cd "$D" && git config branch.feature.remote origin && git config branch.feature.merge refs/heads/feature && git update-ref -d refs/remotes/origin/main)
  prep
  check 1 "$EC" "a ref deleted after a first push is not a first push ($OUT)"

  # Seeded files on a first push: left out only on an exact path and exact bytes row of the seeded file table; everything else is judged.
  if [ "$MODE" = local ]; then
    # seed_row <file>: adds a table row for <file> (its current bytes) to the nextjs table of the fixture's ratchet copy and commits.
    seed_row() {
      local h
      h=$(shasum -a 256 "$D/$1" | cut -d' ' -f1)
      awk -F'\t' -v row="files\tnextjs\t$h\t$(printf '%s' "$1" | tr / '|')" '!f && $1 == "files" && $2 == "nextjs" { print row; f = 1 } { print }' "$D/scripts/gate-ratchet.facts" > "$D/gr.new" && mv "$D/gr.new" "$D/scripts/gate-ratchet.facts"
    }
    fixture fpseed
    (cd "$D" && git update-ref -d refs/remotes/origin/main && printf 'seeded line\n' > seed-probe.txt && seed_row seed-probe.txt && cp seed-probe.txt other-name.txt && git add -A && git commit -q -m seeds)
    prep
    check 0 "$EC" "seeded: a first push with a seeded file prepares ($OUT)"
    has "left out" "$OUT" "seeded: the count of left-out files is printed"
    has "are judged" "$OUT" "seeded: the count of judged files is printed"
    has "+base" "$(cat "$D/.claude/review/current.diff")" "seeded: a file not in the table is judged"
    hasnt "diff --git a/seed-probe.txt" "$(cat "$D/.claude/review/current.diff")" "seeded: a file equal to its table row is left out"
    has "other-name.txt" "$(cat "$D/.claude/review/current.diff")" "seeded: the same bytes under another path are judged"
    (cd "$D" && printf 'seeded linf\n' > seed-probe.txt && git add -A && git commit -q -m "one byte")
    prep
    has "+seeded linf" "$(cat "$D/.claude/review/current.diff")" "seeded: a seeded file changed by one byte is judged"
    # Seeded files when a base exists (an adoption push): left out on an exact path and exact bytes row that the merge base table already holds.
    # main_seed <file>: puts a seeded file's row on main (and origin/main) so the merge base table holds it, then returns to feature with the file added.
    main_seed() {
      (cd "$D" && git checkout -q main && printf 'seeded line %s\n' "$1" > "$1" && seed_row "$1" && git add scripts/gate-ratchet.facts && git commit -q -m "table row" && git update-ref refs/remotes/origin/main main && git checkout -q feature && git rebase -q main && printf 'seeded line %s\n' "$1" > "$1" && git add -A && git commit -q -m "adopt $1")
    }
    fixture adoptbase
    main_seed adopted.txt
    prep
    check 0 "$EC" "adoption: a seeded file beside a project change prepares ($OUT)"
    has "b.txt" "$(cat "$D/.claude/review/current.diff")" "adoption: the project change is reviewed"
    hasnt "adopted.txt" "$(cat "$D/.claude/review/current.diff")" "adoption: the seeded file is left out of the review scope"
    has "left out" "$OUT" "adoption: the count of left-out files is printed"
    # A copy of the seeded bytes at another path, and a seeded file edited by one byte, are reviewed.
    (cd "$D" && cp adopted.txt copy-of-adopted.txt && printf 'seeded line adopted.txt!\n' > adopted.txt && git add -A && git commit -q -m "copy and edit")
    prep
    has "copy-of-adopted.txt" "$(cat "$D/.claude/review/current.diff")" "adoption: a copy at another path is reviewed"
    has "adopted.txt!" "$(cat "$D/.claude/review/current.diff")" "adoption: a seeded file edited by one byte is reviewed"
    # A row added in the same push is not trusted: the merge base table lacks it.
    fixture adoptforged
    (cd "$D" && printf 'forged\n' > forged.txt && seed_row forged.txt && git add -A && git commit -q -m "forged row")
    prep
    has "forged.txt" "$(cat "$D/.claude/review/current.diff")" "adoption: a row added in this push does not hide its file"
    # Nothing but seeded files: no review is owed, and the gate passes with no record.
    fixture adoptonly
    main_seed only.txt
    (cd "$D" && git rm -q b.txt && git commit -q -m "only seeded")
    run check-review-record.sh
    check 0 "$EC" "adoption: a push of seeded files only needs no record ($OUT)"
    has "only seeded files" "$OUT" "adoption: the message says only seeded files changed"
    prep
    check 0 "$EC" "adoption: preparing a seeded-only push is not an error ($OUT)"
    has "nothing to review" "$OUT" "adoption: preparing says nothing is owed"
    # A harness.json that is missing leaves nothing out when a base exists, and a broken table exits 2 only when the file is there.
    fixture adoptnoharness
    (cd "$D" && git rm -q .claude/harness.json && git commit -q -m "no manifest")
    prep
    check 0 "$EC" "adoption: with no manifest at HEAD and a base, nothing is left out and the review is prepared ($OUT)"
    # A8: the only base is origin/develop (the upstream); the old origin/main-or-master list found none.
    fixture upstreamdevelop
    (cd "$D" && git update-ref refs/remotes/origin/develop main && git update-ref -d refs/remotes/origin/main && git config branch.feature.remote origin && git config branch.feature.merge refs/heads/develop && git config remote.origin.url . && git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*')
    prep
    check 0 "$EC" "A8: --prepare finds origin/develop as the upstream ($OUT)"
    has "base origin/develop" "$OUT" "A8: the base is origin/develop"
    # A7: the git config key is the first candidate and must name a remote-tracking ref of origin.
    fixture cfgbase
    (cd "$D" && git update-ref refs/remotes/origin/develop main && git config --local templatecentral.base origin/develop)
    prep
    check 0 "$EC" "A7: templatecentral.base origin/develop is used ($OUT)"
    has "base origin/develop" "$OUT" "A7: the key wins over origin/main"
    for bad in HEAD~1 refs/heads/main main origin/nope refs/tags/v1 -x; do
      (cd "$D" && git tag -f v1 > /dev/null 2>&1; git config --local templatecentral.base "$bad")
      prep
      check yes "$([ "$EC" != 0 ] && echo yes || echo no)" "A7: templatecentral.base '$bad' fails closed ($OUT)"
      hasnt "empty-tree" "$OUT" "A7: templatecentral.base '$bad' never becomes a first push"
    done
    fixture fpnotable
    (cd "$D" && git update-ref -d refs/remotes/origin/main && printf 'exit 3\n' > scripts/gate-ratchet.sh && git add -A && git commit -q -m "broken ratchet")
    prep
    check yes "$([ "$EC" != 0 ] && echo yes || echo no)" "seeded: an unreadable table fails closed ($OUT)"
    has "seeded file table" "$OUT" "seeded: the unreadable table is named"
    fixture fpnostack
    (cd "$D" && git update-ref -d refs/remotes/origin/main && git rm -q .claude/harness.json && git commit -q -m "no stack")
    prep
    check yes "$([ "$EC" != 0 ] && echo yes || echo no)" "seeded: a missing harness file fails closed ($OUT)"
    # A local branch called origin/main is not the remote base.
    fixture fplocalbranch
    (cd "$D" && git update-ref -d refs/remotes/origin/main && git update-ref refs/heads/origin/main HEAD)
    prep
    check 0 "$EC" "a local branch named origin/main is not taken for the base ($OUT)"
    has "base empty-tree" "$OUT" "a local branch named origin/main leaves the first-push route"
    # A tag called origin/main is not the remote base either: with a real base present, the change after it is still in the diff.
    fixture tagbase
    (cd "$D" && git tag origin/main HEAD)
    prep
    check 0 "$EC" "a tag named origin/main is not the base: the review still prepares ($OUT)"
    has "+change" "$(cat "$D/.claude/review/current.diff")" "a tag named origin/main: the change after the real base is in the diff"
    # A symlink at a seeded path is not a regular file, so it is judged and shows in the diff.
    fixture fplink
    (cd "$D" && git update-ref -d refs/remotes/origin/main && printf 'seeded line\n' > real-probe.txt && seed_row real-probe.txt && ln -s real-probe.txt seed-probe.txt && seed_row seed-probe.txt && git add -A && git commit -q -m link)
    prep
    check 0 "$EC" "seeded: a first push with a symlink at a seeded path prepares ($OUT)"
    has "diff --git a/seed-probe.txt" "$(cat "$D/.claude/review/current.diff")" "seeded: a symlink at a seeded path is judged"
  fi

  # A failing git diff reports git's own message, not only "git diff failed"; the clean control (no stub) emits the diff.
  fixture gitdiff
  mkdir -p "$T/gitstub"
  command -v git > "$T/gitstub/real"
  cat > "$T/gitstub/git" << 'STUB'
#!/bin/sh
for a in "$@"; do
  if [ "$a" = diff ]; then echo "fatal: stub diff failure: bad object abc123" >&2; exit 128; fi
done
real=$(cat "$(dirname "$0")/real")
exec "$real" "$@"
STUB
  chmod +x "$T/gitstub/git"
  run check-review-record.sh --emit
  check 0 "$EC" "git diff control: the diff is emitted without the stub ($OUT)"
  EXTRA=("PATH=$T/gitstub:$PATH")
  run check-review-record.sh --emit
  check 1 "$EC" "a failing git diff fails closed"
  has "stub diff failure: bad object abc123" "$OUT" "a failing git diff names git's own error text"
  has "git diff failed against" "$OUT" "a failing git diff keeps the gate's own message"
  EXTRA=(TC_NOOP=1)

  fixture config
  run check-review-record.sh --emit
  h1=$(printf '%s\n' "$OUT" | grep -v '^check-review-record:' | sed -n 3p)
  (cd "$D" && git config core.abbrev 4 && git config diff.noprefix true && git config diff.mnemonicPrefix true && git config diff.algorithm patience && git config color.ui always && git config diff.context 9)
  run check-review-record.sh --emit
  h2=$(printf '%s\n' "$OUT" | grep -v '^check-review-record:' | sed -n 3p)
  check "$h1" "$h2" "diff hash ignores user git config"
  check 64 "${#h1}" "diff hash is 64 hex characters"

  fixture ci1
  OUT=$(cd "$D" && env -u GITHUB_ACTIONS -u TF_BUILD CI=1 bash scripts/check-review-record.sh 2>&1 < /dev/null)
  EC=$?
  check 1 "$EC" "a bare CI=1 does not skip the gate ($OUT)"
  OUT=$(cd "$D" && env -u GITHUB_ACTIONS -u TF_BUILD CI=true bash scripts/check-review-record.sh 2>&1 < /dev/null)
  EC=$?
  check 1 "$EC" "a bare CI=true does not skip the gate"
  OUT=$(cd "$D" && env TF_BUILD=True bash scripts/check-review-record.sh 2>&1 < /dev/null)
  EC=$?
  check 0 "$EC" "TF_BUILD skips the gate"
  has "SKIP in CI" "$OUT" "TF_BUILD skip message"

  fixture blocking
  prep
  reply "$T/block.txt" "b.txt:1 | blocker | injection: raw query | use parameters" "VERDICT: pass"
  run record-review.sh "$T/block.txt"
  check 1 "$EC" "pass verdict with a blocker finding is refused"
  has "refused" "$OUT" "refusal message"
  has "1 blocker or major" "$OUT" "refusal counts findings"
  REC="$D/.claude/review/$(cd "$D" && git rev-parse HEAD).record"
  if [ -e "$REC" ]; then REC_N=1; else REC_N=0; fi
  check 0 "$REC_N" "refused pass wrote no record"
  reply "$T/x.txt" "b.txt:2 | major | logic: edge | fix" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "pass verdict with a major finding is refused"
  reply "$T/x.txt" "- \`dir with space/f.ts:3-9\` | Blocker | injection: x | y" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "bulleted finding with a spaced path and a range is refused"
  has "refused" "$OUT" "bulleted refusal message"
  reply "$T/x.txt" "src/app.ts | MAJOR | logic: x | y" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "finding with no line number and upper case is refused"
  reply "$T/x.txt" "> a.ts:1 |blocker| x | y" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "finding with tight pipes is refused"

  fixture verdicts
  prep
  reply "$T/x.txt" "b.txt:1 | nit | naming: x | y"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "reply without a verdict line is refused"
  has "VERDICT" "$OUT" "missing-verdict message"
  reply "$T/x.txt" "VERDICT: pass" "FINDINGS: none"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "verdict that is not the last line is refused"
  reply "$T/x.txt" "FINDINGS: none" "VERDICT: fail" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "two verdict lines are refused"
  reply "$T/x.txt" "b.txt:1 | nit | naming: x | y" "VERDICT: pass"
  printf 'FINDINGS: none\r\nVERDICT: pass\r\n' > "$T/crlf.txt"
  run record-review.sh "$T/crlf.txt"
  check 0 "$EC" "a CRLF reply is accepted (control) ($OUT)"
  rm -f "$D/.claude/review/"*.record
  reply "$T/x.txt" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "pass with no finding lines and no FINDINGS: none is refused"
  has "FINDINGS: none" "$OUT" "explicit-none message"
  reply "$T/x.txt" "b.txt:1 | nit | naming: x | y" "FINDINGS: none" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "FINDINGS: none beside a finding line is refused"
  reply "$T/x.txt" "VERDICT: fail"
  run record-review.sh "$T/x.txt"
  check 0 "$EC" "a fail verdict needs no FINDINGS line ($OUT)"

  fixture nocriteria
  rm -f "$D/.claude/review/criteria.md"
  prep
  check 0 "$EC" "prepare without criteria.md still writes the diff ($OUT)"
  has "criteria.md is missing" "$OUT" "prepare warns when criteria.md is missing"
  reply "$T/pass.txt" "FINDINGS: none" "VERDICT: pass"
  run record-review.sh "$T/pass.txt"
  check 1 "$EC" "a pass without criteria.md is refused"
  has "no pass without the task criteria" "$OUT" "missing criteria message"
  check no "$(ls "$D/.claude/review/"*.record > /dev/null 2>&1 && echo yes || echo no)" "no record is written without criteria.md"
  : > "$D/.claude/review/criteria.md"
  run record-review.sh "$T/pass.txt"
  check 1 "$EC" "a pass with an empty criteria.md is refused"
  for blank in '   ' '\n\n\n' '\t\t' '\r\n\r\n' ' \t\r\n \n'; do
    printf '%b' "$blank" >"$D/.claude/review/criteria.md"
    run record-review.sh "$T/pass.txt"
    check 1 "$EC" "a pass with a whitespace-only criteria.md is refused ($(printf '%s' "$blank" | od -An -c | tr -s ' '))"
    has "no pass without the task criteria" "$OUT" "blank criteria.md gets the missing-criteria message"
  done
  check no "$(ls "$D/.claude/review/"*.record > /dev/null 2>&1 && echo yes || echo no)" "no record is written for a blank criteria.md"
  printf '   \n' > "$D/.claude/review/criteria.md"
  prep
  has "criteria.md is missing or blank" "$OUT" "prepare warns when criteria.md is whitespace only"
  reply "$T/fail.txt" "b.txt:1 | major | criteria: x | y" "VERDICT: fail"
  run record-review.sh "$T/fail.txt"
  check 0 "$EC" "a fail verdict needs no criteria.md ($OUT)"
  rm -f "$D/.claude/review/"*.record
  printf 'b.txt exists\n' > "$D/$(printf .claude/review/criteria.md)"
  run record-review.sh "$T/pass.txt"
  check 0 "$EC" "a pass with criteria.md succeeds (control) ($OUT)"

  fixture stalediff
  record_pass
  check 0 "$EC" "record with a fresh current.diff succeeds (control) ($OUT)"
  (cd "$D" && echo more > c.txt && git add -A && git commit -q -m more)
  reply "$T/x.txt" "FINDINGS: none" "VERDICT: pass"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "record with a stale current.diff is refused"
  has "current.diff is stale: run" "$OUT" "stale current.diff message"
  rm -f "$D/.claude/review/current.diff"
  run record-review.sh "$T/x.txt"
  check 1 "$EC" "record without current.diff is refused"
  has "run 'bash scripts/record-review.sh --prepare'" "$OUT" "missing current.diff message"

  fixture stdin
  prep
  reply "$T/pass.txt" "FINDINGS: none" "VERDICT: pass"
  IN="$T/pass.txt" run record-review.sh
  check 0 "$EC" "record reads the reply from stdin ($OUT)"
  IN=""

  fixture nearer
  (cd "$D" && echo two > c.txt && git add -A && git commit -q -m two && git branch near HEAD~1)
  EXTRA=(TC_REVIEW_BASE=near)
  record_pass
  check 0 "$EC" "record against a nearer branch is written ($OUT)"
  EXTRA=(TC_NOOP=1)
  gate_fail "record made against a nearer base than the gate wants"
  local_has "base 'near' but the base now is 'origin/main'" "base-mismatch message names both"
  EXTRA=(TC_REVIEW_BASE=near)
  run check-review-record.sh
  check 0 "$EC" "same base passes (control) ($OUT)"
  EXTRA=(TC_NOOP=1)

  fixture movedbase
  (cd "$D" && echo two > c.txt && git add -A && git commit -q -m two)
  record_pass
  (cd "$D" && git update-ref refs/remotes/origin/main HEAD~1)
  gate_fail "base ref moved to a different merge base"
  local_has "stale" "moved-base message"

  fixture ghfalse
  OUT=$(cd "$D" && env -u TF_BUILD GITHUB_ACTIONS=false bash scripts/check-review-record.sh 2>&1 < /dev/null)
  EC=$?
  check 1 "$EC" "GITHUB_ACTIONS=false does not skip ($OUT)"
  OUT=$(cd "$D" && env -u TF_BUILD GITHUB_ACTIONS=true bash scripts/check-review-record.sh 2>&1 < /dev/null)
  EC=$?
  check 0 "$EC" "GITHUB_ACTIONS=true skips (control)"
  OUT=$(cd "$D" && env -u GITHUB_ACTIONS TF_BUILD=1 bash scripts/check-review-record.sh 2>&1 < /dev/null)
  EC=$?
  check 1 "$EC" "TF_BUILD=1 does not skip"

  fixture nohash
  mkdir -p "$T/nohash-bin"
  for t in git bash sed cut cat rm mktemp mkdir dirname tr cmp grep head wc env awk sort xargs tar; do
    printf '#!/bin/sh\nexec %s "$@"\n' "$(command -v "$t")" > "$T/nohash-bin/$t"
    chmod +x "$T/nohash-bin/$t"
  done
  OUT=$(cd "$D" && env "${ENVARGS[@]}" PATH="$T/nohash-bin" bash scripts/check-review-record.sh --emit 2>&1 < /dev/null)
  EC=$?
  check 2 "$EC" "--emit with no hash tool exits 2 ($OUT)"
  has "need shasum or sha256sum" "$OUT" "no-hash-tool message"
  OUT=$(cd "$D" && env "${ENVARGS[@]}" PATH="$T/nohash-bin" bash scripts/record-review.sh --prepare 2>&1 < /dev/null)
  EC=$?
  check 2 "$EC" "record-review with no hash tool exits 2"
  check 0 "$(find "$D/.claude/review" -name "*.record" 2> /dev/null | wc -l | tr -d ' ')" "no record written without a hash tool"

  fixture noignore noignore
  reply "$T/pass.txt" "FINDINGS: none" "VERDICT: pass"
  run record-review.sh "$T/pass.txt"
  check 1 "$EC" "record refuses when .claude/review/ is not gitignored"
  has ".claude/review/" "$OUT" "gitignore message names the line"
}

for MODE in local ci; do
  echo "progress: suite, $MODE mode"
  if [ "$MODE" = local ]; then
    ENVARGS=(-u CI -u GITHUB_ACTIONS -u TF_BUILD -u TC_REVIEW_BASE)
  else
    ENVARGS=(-u TC_REVIEW_BASE CI=true GITHUB_ACTIONS=true)
  fi
  IN=""
  EXTRA=(TC_NOOP=1)
  suite
done

# ── wiring: a scaffolded project gets the gate, and the probes below must make verify-harness or the ratchet fail ──
SHARED="$REPO_ROOT/skills/scaffold/shared"
GUARDED_FILES=".claude/agents/code-reviewer.md .claude/review-checklist-stack.txt .claude/review-checklist.txt scripts/check-review-record.sh scripts/record-review.sh scripts/remove-harness.sh"
CLEAN=(env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u TC_REVIEW_BASE)
GIT=(git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false)

# yn <command>: prints yes when the command succeeds and no when it fails.
yn() {
  if "$@"; then echo yes; else echo no; fi
}

# wf_status <stack> <shared-dir> <target>: prints ok when the copy works and refused when a part refuses.
wf_status() {
  if wf_scaffold "$@"; then echo ok; else echo refused; fi
}

# wf_scaffold <stack> <shared-dir> <target>: copies every part into <target>, commits it on main and branches to work; returns 1 when a part refuses.
wf_scaffold() {
  local st=$1 sh=$2 d=$3 part
  rm -rf "$d"
  mkdir -p "$d"
  for part in stack base agents settings late; do
    TC_STACK=$st TC_PART=$part bash "$sh/tc-copy.sh" "$d" > /dev/null 2>&1 || return 1
  done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$sh/tc-copy.sh" "$d" > /dev/null 2>&1 || return 1
  TC_STACK=$st TC_PART=manifest bash "$sh/tc-copy.sh" "$d" > /dev/null 2>&1 || return 1
  printf '# %s\n' "$st" > "$d/README.md"
  git -C "$d" init -q -b main
  git -C "$d" add -A
  "${GIT[@]}" -C "$d" commit -q -m scaffold || return 1
  git -C "$d" update-ref refs/remotes/origin/main main
  git -C "$d" checkout -q -b work
}

# wf_reset: puts $W back on the scaffold commit.
wf_reset() {
  git -C "$W" checkout -q -f work
  git -C "$W" reset -q --hard main
  git -C "$W" clean -fdq
}

# wf_commit <message>: commits every change in $W.
wf_commit() {
  git -C "$W" add -A
  "${GIT[@]}" -C "$W" commit -q --allow-empty -m "$1"
}

# wf_verify: runs verify-harness in $W; sets OUT and EC.
wf_verify() {
  OUT=$(cd "$W" && "${CLEAN[@]}" bash .claude/verify-harness.sh 2>&1)
  EC=$?
}

# wf_ratchet: runs the gate ratchet against main in $W; sets OUT and EC.
wf_ratchet() {
  OUT=$(cd "$W" && "${CLEAN[@]}" bash scripts/gate-ratchet.sh auto 2>&1)
  EC=$?
}

# wf_bless: re-hashes harness.json the way a human would, so only the structural checks can still fail.
wf_bless() {
  (cd "$W" && bash .claude/regen-harness.sh > /dev/null 2>&1)
}

for ST in nextjs nestjs vite-react fastapi; do
  echo "progress: wiring, $ST"
  W="$T/wf-$ST"
  if ! wf_scaffold "$ST" "$SHARED" "$W"; then check ok scaffold-failed "wiring[$ST]: scaffold copies every part"; continue; fi
  for f in $GUARDED_FILES; do check yes "$(yn test -s "$W/$f")" "wiring[$ST]: scaffold seeds $f"; done
  check yes "$(yn grep -q 'review-record' "$W/lefthook.yml")" "wiring[$ST]: lefthook carries the review gate"
  check 1 "$(sed -n '/^pre-push:/,$p' "$W/lefthook.yml" | grep -c 'run: bash scripts/check-review-record.sh')" "wiring[$ST]: the review gate runs in pre-push"
  check yes "$(yn grep -q '^review|scripts/check-review-record.sh|-$' "$W/.claude/gates.txt")" "wiring[$ST]: gates.txt row is pre-push only"
  check no "$(yn grep -q 'check-review-record' "$W/.github/workflows/ci.yml")" "wiring[$ST]: CI has no always-skipping review step"
  check yes "$(yn git -C "$W" check-ignore -q .claude/review/abc.record)" "wiring[$ST]: .gitignore covers .claude/review/"
  guarded=$(cd "$W" && bash scripts/gate-ratchet.sh --list-guarded HEAD 2>&1)
  for f in $GUARDED_FILES; do
    check yes "$(printf '%s\n' "$guarded" | awk -F'\t' -v p="$f" '$2 == p && $3 == 1 { h = 1 } END { print h ? "yes" : "no" }')" "wiring[$ST]: $f is guarded and enforced"
  done
  for f in $GUARDED_FILES; do check 1 "$(grep -c "\"path\": \"$f\"" "$W/.claude/harness.json")" "wiring[$ST]: harness.json lists $f"; done

  # clean control
  wf_verify; check 0 "$EC" "wiring[$ST]: control, verify-harness passes ($OUT)"
  wf_ratchet; check 0 "$EC" "wiring[$ST]: control, ratchet passes ($OUT)"

  # (t) the seeded file table sits in the pinned ratchet script: on a first push an added or changed table line is refused
  echo "progress: wiring, $ST, step (t)"
  git -C "$W" update-ref -d refs/remotes/origin/main
  wf_ratchet
  hasnt "scripts/gate-ratchet.facts" "$OUT" "wiring[$ST]: (t) control, the first-push ratchet does not name the unedited facts file"
  wf_reset
  awk -F'\t' -v st="$ST" '!f && $1 == "files" && $2 == st { printf "files\t%s\t0000000000000000000000000000000000000000000000000000000000000000\tevil.txt\n", st; f = 1 } { print }' "$W/scripts/gate-ratchet.facts" > "$W/gr.new" && mv "$W/gr.new" "$W/scripts/gate-ratchet.facts"
  check yes "$(yn grep -q 'evil.txt' "$W/scripts/gate-ratchet.facts")" "wiring[$ST]: (t) the probe added a table line"
  wf_commit "add a table line"
  wf_ratchet; check 1 "$EC" "wiring[$ST]: (t) an added table line is refused on a first push ($OUT)"
  has "scripts/gate-ratchet.facts" "$OUT" "wiring[$ST]: (t) the refusal names the ratchet script"
  wf_reset
  awk -F'\t' -v OFS='\t' -v st="$ST" '!n && $1 == "files" && $2 == st { c = (substr($3, 1, 1) == "0") ? "1" : "0"; $3 = c substr($3, 2); n = 1 } { print }' "$W/scripts/gate-ratchet.facts" > "$W/gr.new" && mv "$W/gr.new" "$W/scripts/gate-ratchet.facts"
  wf_commit "change a table line"
  wf_ratchet; check 1 "$EC" "wiring[$ST]: (t) a changed table line is refused on a first push ($OUT)"
  has "scripts/gate-ratchet.facts" "$OUT" "wiring[$ST]: (t) the changed table line names the ratchet script"
  wf_reset
  git -C "$W" update-ref refs/remotes/origin/main main

  # (a) gate script removed, then emptied; the second case is blessed so only the structural check is left
  echo "progress: wiring, $ST, step (a)"
  wf_reset; git -C "$W" rm -q scripts/check-review-record.sh; wf_commit "remove gate"
  wf_verify; check 1 "$EC" "wiring[$ST]: (a) removed gate script fails verify-harness"
  has "check-review-record.sh" "$OUT" "wiring[$ST]: (a) the message names the script"
  wf_bless; wf_verify; check 1 "$EC" "wiring[$ST]: (a) removed gate script still fails after re-hashing"
  wf_reset; : > "$W/scripts/check-review-record.sh"; wf_commit "empty gate"
  wf_verify; check 1 "$EC" "wiring[$ST]: (a) emptied gate script fails verify-harness"
  wf_bless; wf_verify; check 1 "$EC" "wiring[$ST]: (a) emptied gate script still fails after re-hashing"
  has "REVIEW GATE FILE MISSING" "$OUT" "wiring[$ST]: (a) the empty file is named"
  wf_reset; printf '\n  \n' > "$W/scripts/check-review-record.sh"; wf_commit "blank gate"
  wf_bless; wf_verify; check 1 "$EC" "wiring[$ST]: (a) whitespace-only gate script fails after re-hashing"
  has "REVIEW GATE FILE MISSING" "$OUT" "wiring[$ST]: (a) the whitespace-only file is named"
  wf_reset; wf_bless; wf_verify; check 0 "$EC" "wiring[$ST]: (a) control, an untouched gate script passes after re-hashing"

  # (b) lefthook pre-push line removed
  echo "progress: wiring, $ST, step (b)"
  wf_reset
  awk '/^    review-record:/ { skip = 1; next } skip && /^    [a-z]/ { skip = 0 } skip && /^[a-z]/ { skip = 0 } !skip' "$W/lefthook.yml" > "$W/lefthook.new" && mv "$W/lefthook.new" "$W/lefthook.yml"
  check no "$(yn grep -q 'check-review-record' "$W/lefthook.yml")" "wiring[$ST]: (b) the probe removed the lefthook line"
  wf_commit "drop review hook"
  wf_verify; check 1 "$EC" "wiring[$ST]: (b) removed lefthook line fails verify-harness"
  wf_bless; wf_verify; check 1 "$EC" "wiring[$ST]: (b) removed lefthook line still fails after re-hashing"
  has "GATE MISSING: review" "$OUT" "wiring[$ST]: (b) the review gate is named"

  # (c) checklist edited in the change under review
  echo "progress: wiring, $ST, step (c)"
  wf_reset; printf 'nothing to see\n' > "$W/.claude/review-checklist.txt"; wf_commit "weaken checklist"
  wf_verify; check 1 "$EC" "wiring[$ST]: (c) edited checklist fails verify-harness"
  wf_ratchet; check 1 "$EC" "wiring[$ST]: (c) edited checklist fails the ratchet"
  has ".claude/review-checklist.txt" "$OUT" "wiring[$ST]: (c) the ratchet names the checklist"
  wf_bless; wf_verify; check 0 "$EC" "wiring[$ST]: (c) a re-hashed checklist passes verify-harness, the ratchet is the catch"
  wf_ratchet; check 1 "$EC" "wiring[$ST]: (c) re-hashed checklist still fails the ratchet"
  wf_reset; printf 'x\n' >> "$W/.claude/agents/code-reviewer.md"; wf_commit "edit reviewer"
  wf_ratchet; check 1 "$EC" "wiring[$ST]: (c) edited reviewer agent fails the ratchet"
  wf_reset; printf 'x\n' >> "$W/scripts/record-review.sh"; wf_commit "edit recorder"
  wf_ratchet; check 1 "$EC" "wiring[$ST]: (c) edited record-review.sh fails the ratchet"

  # (e) the review row deleted from gates.txt: the hash check catches it until a human re-hashes; verify-harness.sh does not yet fail on the missing row after that
  echo "progress: wiring, $ST, step (e)"
  wf_reset; grep -v '^review|' "$W/.claude/gates.txt" > "$W/.claude/gates.new" && mv "$W/.claude/gates.new" "$W/.claude/gates.txt"
  check 0 "$(grep -c '^review|' "$W/.claude/gates.txt")" "wiring[$ST]: (e) the probe removed the review row"
  wf_commit "drop review row"
  wf_verify; check 1 "$EC" "wiring[$ST]: (e) a deleted review row fails verify-harness"
  has ".claude/gates.txt" "$OUT" "wiring[$ST]: (e) the failure names gates.txt"
  wf_reset; wf_bless; wf_verify; check 0 "$EC" "wiring[$ST]: (e) control, the untouched row passes after re-hashing"
done

# (d) each new manifest row dropped in turn: the copy refuses every stack it feeds; a row only one stack uses leaves the other stack copying
for ROW in template/.claude/agents/code-reviewer.md template/.claude/review-checklist.txt template/scripts/check-review-record.sh template/scripts/record-review.sh template/scripts/remove-harness.sh template-ts/.claude/review-checklist-stack.txt template-py/.claude/review-checklist-stack.txt; do
  ALT="$T/alt-$(basename "$ROW")"
  rm -rf "$ALT"
  mkdir -p "$ALT/skills"
  cp -Rp "$REPO_ROOT/skills/scaffold" "$ALT/skills/scaffold"
  cp -Rp "$REPO_ROOT/.claude-plugin" "$ALT/.claude-plugin"
  grep -vF "$ROW " "$SHARED/template.manifest" > "$ALT/skills/scaffold/shared/template.manifest"
  check 1 "$(grep -cF "$ROW " "$SHARED/template.manifest")" "wiring: manifest row $ROW exists"
  case "$ROW" in
    template-ts/*) BADS="nextjs nestjs vite-react"; OK=fastapi ;;
    template-py/*) BADS="fastapi"; OK=nextjs ;;
    *) BADS="nextjs nestjs vite-react fastapi"; OK="" ;;
  esac
  for BAD in $BADS; do
    check refused "$(wf_status "$BAD" "$ALT/skills/scaffold/shared" "$T/alt-bad")" "wiring: (d) missing row $ROW makes the $BAD copy refuse"
  done
  if [ -n "$OK" ]; then
    check ok "$(wf_status "$OK" "$ALT/skills/scaffold/shared" "$T/alt-ok")" "wiring: (d) control, the $OK copy is not affected by $ROW"
  fi
done
check ok "$(wf_status nextjs "$SHARED" "$T/alt-full")" "wiring: (d) control, the unmodified manifest copies"

# Base order: review_base uses resolve_base from lib.sh, the order of the other gates: the templatecentral.base key, @{upstream},
# origin/HEAD, origin/main, origin/master. Runs the real review_base from check-review-record.sh.
fixture base-order
(
  cd "$D" || exit 2
  git update-ref refs/remotes/origin/main main
  git update-ref refs/remotes/origin/feature feature
  git update-ref refs/remotes/origin/HEAD refs/remotes/origin/feature
  git config remote.origin.url .
  git config remote.origin.fetch '+refs/heads/*:refs/remotes/origin/*'
  git branch -q --set-upstream-to=origin/feature feature
)
RB_FN="$T/review_base.fn"
sed -n '/^review_base() {/,/^}/p' "$D/scripts/check-review-record.sh" > "$RB_FN"
rb_run() {
  (
    cd "$D" || exit 2
    bash -c '
      set -u
      . scripts/lib.sh
      fail() { echo "$1" >&2; exit 2; }
      safe_ref() { return 0; }
      full_ref() { printf "%s\n" "$1"; }
      first_push() { return 2; }
      . "$1"
      review_base ""
    ' _ "$RB_FN" 2>&1
  )
}
check "origin/feature" "$(rb_run)" "review_base: the upstream (origin/feature) wins over origin/HEAD and origin/main"
(
  cd "$D" || exit 2
  git branch -q --unset-upstream feature
)
check "origin/HEAD" "$(rb_run)" "review_base: origin/HEAD is the next candidate"
(
  cd "$D" || exit 2
  git update-ref -d refs/remotes/origin/HEAD
)
check "origin/main" "$(rb_run)" "review_base: origin/main is the next candidate"
(
  cd "$D" || exit 2
  git update-ref -d refs/remotes/origin/main
  git update-ref -d refs/remotes/origin/master 2> /dev/null || true
)
case "$(rb_run)" in
  *"no base ref found"*) PASS=$((PASS + 1)) ;;
  *) FAIL=$((FAIL + 1)); echo "FAIL: review_base: with no candidate at all it finds no base" ;;
esac

# Emptied lib.sh (R4 review): an empty or truncated lib.sh still sources without error, so every caller that sources it
# must test the tc_lib_loaded sentinel and exit 2 at once. Runs each caller beside an empty lib.sh; the check comes
# before any gate work, so the run needs no tool and no git state.
EMPTY_LIB_CALLERS="check-contract check-change-size check-comments check-dockerfile check-licences check-review-record check-shared-gates check-workarounds gate-baseline gate-ratchet generate-sbom"
EL="$T/empty-lib"
mkdir -p "$EL/scripts"
: > "$EL/scripts/lib.sh"
for c in $EMPTY_LIB_CALLERS; do
  cp "$SC/$c.sh" "$EL/scripts/"
  rc=0
  (cd "$EL" && GITHUB_ACTIONS=true CI=true bash "scripts/$c.sh" > "$EL/$c.out" 2>&1) || rc=$?
  check 2 "$rc" "emptied lib.sh: $c exits 2"
  has "scripts/lib.sh is empty or incomplete" "$(cat "$EL/$c.out")" "emptied lib.sh: $c names the empty lib.sh"
done
echo "seeded-review-gate: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
