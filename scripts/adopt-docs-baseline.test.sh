#!/usr/bin/env bash
# scripts/adopt-docs-baseline.test.sh — an adopted project's own docs failures are recorded in .claude/gate-baseline.txt, and only new ones fail.
# Usage: bash scripts/adopt-docs-baseline.test.sh
# Each stack adopts a small project that has its own README and a docs/guide.md with one broken relative link, with --gate-baseline.
# Probes: the old link passes, a new link fails (also behind 25 recorded ones), a hand-added entry is growth, a fixed link is stale and pruned,
# a malformed, linked or unreadable baseline exits 2, a missing wrapper exits 2, the wrapper refuses other command forms, and a scaffold (no baseline) is unchanged.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"
REFRESH="$REPO_ROOT/skills/migrate/general/harness-refresh.sh"

PASS=0
FAIL=0
DONE=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
  DONE=$((DONE + 1))
  if ((DONE % 10 == 0)); then echo "adopt-docs-baseline.test: $DONE probes finished" >&2; fi
}
has() { # has <regex> <text> <description>
  if grep -Eq -- "$1" <<<"$2"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — no line matches [$1] in: $2"; fi
  DONE=$((DONE + 1))
  if ((DONE % 10 == 0)); then echo "adopt-docs-baseline.test: $DONE probes finished" >&2; fi
}
lacks() { # lacks <regex> <text> <description>
  if grep -Eq -- "$1" <<<"$2"; then FAIL=$((FAIL + 1)); echo "FAIL: $3 — a line matches [$1] in: $2"; else PASS=$((PASS + 1)); fi
  DONE=$((DONE + 1))
  if ((DONE % 10 == 0)); then echo "adopt-docs-baseline.test: $DONE probes finished" >&2; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/adopt-docs-baseline.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# run_docs <dir> [args...] — the project's own docs check; sets OUT and EC.
run_docs() {
  local dir=$1
  shift
  OUT=$(cd "$dir" && bash scripts/check-docs.sh "$@" 2>&1)
  EC=$?
}

# adopt <stack> <dir> <flags...> — a small existing project with its own README and a docs/guide.md holding one broken link, then the refresh as adoption runs it.
adopt() {
  local st=$1 d=$2
  shift 2
  mkdir -p "$d/docs"
  case "$st" in
    fastapi) printf 'fastapi\n' > "$d/requirements.txt" ;;
    nestjs) printf '{"name":"x","dependencies":{"@nestjs/core":"1"}}\n' > "$d/package.json"; printf '{}\n' > "$d/nest-cli.json" ;;
    nextjs) printf '{"name":"x","dependencies":{"next":"1","react":"1"}}\n' > "$d/package.json"; printf 'export default {}\n' > "$d/next.config.mjs" ;;
    vite-react) printf '{"name":"x","dependencies":{"vite":"1","react":"1"}}\n' > "$d/package.json"; printf 'export default {}\n' > "$d/vite.config.ts" ;;
  esac
  printf '# project\n\nA test project. See [the guide](docs/guide.md).\n\n## Run\n\n## Test\n\n## Build\n' > "$d/README.md"
  printf '# Guide\n\nOld setup is in [setup](setup-old.md).\n' > "$d/docs/guide.md"
  printf '# Agents\n' > "$d/AGENTS.md"
  git -C "$d" init -q
  git -C "$d" add -A
  git -C "$d" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm init
  (cd "$d" && bash "$REFRESH" . --apply --stack "$st" "$@" > "$d.out" 2>&1)
  # the files the adopt flow writes after the refresh: the manifest and the codemap (stubs)
  [[ -f "$d/.claude/harness.json" ]] || printf '{}\n' > "$d/.claude/harness.json"
  [[ -f "$d/docs/architecture.md" ]] || printf '# Architecture\n' > "$d/docs/architecture.md"
}

# many_broken <dir> <n> — n more broken links in docs/many.md
many_broken() {
  local i=1
  printf '# Many\n\n' > "$1/docs/many.md"
  while ((i <= $2)); do printf 'See [x%s](gone-%s.md).\n\n' "$i" "$i" >> "$1/docs/many.md"; i=$((i + 1)); done
}

for st in nextjs vite-react nestjs fastapi; do
  d="$T/base-$st"
  adopt "$st" "$d" --gate-baseline
  check 1 "$(grep -c '^docs	docs/guide.md	1	broken link: setup-old.md$' "$d/.claude/gate-baseline.txt")" "record[$st]: the old broken link is recorded"
  check 1 "$(grep -c '^# gate	docs	script$' "$d/.claude/gate-baseline.txt")" "record[$st]: the docs gate line is recorded"

  # a pre-existing broken link passes after adoption
  run_docs "$d"
  check 0 "$EC" "old_link[$st]: a pre-existing broken link passes ($OUT)"
  # control: the same project without its baseline file fails on that link
  c="$T/ctl-$st"
  cp -R "$d" "$c"
  rm "$c/.claude/gate-baseline.txt"
  run_docs "$c"
  check 1 "$EC" "old_link_control[$st]: with no baseline file the same link fails"
  has '^docs/guide\.md:3: broken link: setup-old\.md$' "$OUT" "old_link_control[$st]: the finding names the link"

  # a new broken link fails and is named
  n="$T/new-$st"
  cp -R "$d" "$n"
  printf '\nNew [x](nope.md).\n' >> "$n/docs/guide.md"
  run_docs "$n"
  check 1 "$EC" "new_link[$st]: a new broken link fails"
  has 'broken link: nope\.md' "$OUT" "new_link[$st]: the new link is named"
  # a named-file run (pre-commit) fails the same way
  run_docs "$n" docs/guide.md
  check 1 "$EC" "new_link_files[$st]: a run on a named file fails on the new link"
  # control: a clean new doc passes
  n="$T/okdoc-$st"
  cp -R "$d" "$n"
  printf '# More\n\nSee [guide](guide.md).\n' > "$n/docs/more.md"
  run_docs "$n"
  check 0 "$EC" "new_doc_control[$st]: a new doc with a working link passes ($OUT)"
  run_docs "$n" docs/more.md
  check 0 "$EC" "new_doc_control_files[$st]: a run on the new doc passes ($OUT)"

  # a second copy of a recorded finding is new
  n="$T/copy-$st"
  cp -R "$d" "$n"
  printf '\nAgain [setup](setup-old.md).\n' >> "$n/docs/guide.md"
  run_docs "$n"
  check 1 "$EC" "second_copy[$st]: a further copy of a recorded finding fails"

  # a fixed link leaves a stale entry: reported, passes, and prune drops it
  n="$T/fixed-$st"
  cp -R "$d" "$n"
  printf '# Guide\n\nFixed.\n' > "$n/docs/guide.md"
  run_docs "$n"
  check 0 "$EC" "fixed[$st]: a fixed link passes"
  has 'REMOVABLE docs: docs/guide\.md: broken link: setup-old\.md' "$OUT" "fixed[$st]: the stale entry is reported"
  (cd "$n" && bash scripts/gate-baseline.sh run prune docs > /dev/null 2>&1)
  check 0 "$(grep -c '^docs	docs/guide.md' "$n/.claude/gate-baseline.txt")" "fixed_prune[$st]: prune drops the entry"
  printf '# Guide\n\nOld setup is in [setup](setup-old.md).\n' > "$n/docs/guide.md"
  run_docs "$n"
  check 1 "$EC" "fixed_prune[$st]: after the prune the link fails again"

  # a baseline entry added by hand is growth: the ratchet command reports it
  n="$T/hand-$st"
  cp -R "$d" "$n"
  git -C "$n" add -A
  git -C "$n" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm adopt
  GOUT=$(cd "$n" && bash scripts/gate-baseline.sh growth HEAD 2>&1)
  check 0 "$?" "hand_entry_control[$st]: an unchanged baseline did not grow ($GOUT)"
  printf '\nHand [x](hand.md).\n' >> "$n/docs/guide.md"
  TABC=$(printf '\t')
  {
    grep '^#' "$n/.claude/gate-baseline.txt"
    { grep -v '^#' "$n/.claude/gate-baseline.txt"; printf 'docs\tdocs/guide.md\t1\tbroken link: hand.md\n'; } | LC_ALL=C sort -t "$TABC" -k1,1 -k2,2 -k4,4
  } > "$n/gb.new"
  mv "$n/gb.new" "$n/.claude/gate-baseline.txt"
  run_docs "$n"
  check 0 "$EC" "hand_entry[$st]: the hand-added entry makes the new link pass locally ($OUT)"
  git -C "$n" add -A
  git -C "$n" -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false commit -qm hand
  GOUT=$(cd "$n" && bash scripts/gate-baseline.sh growth HEAD~1 HEAD 2>&1)
  check 1 "$?" "hand_entry[$st]: the ratchet command reports growth"
  has 'WEAKENED .*baseline grew: docs docs/guide\.md broken link: hand\.md' "$GOUT" "hand_entry[$st]: growth names the added entry"

  # a malformed, linked or unreadable baseline exits 2
  n="$T/bad-$st"
  cp -R "$d" "$n"
  printf 'junk\n' > "$n/.claude/gate-baseline.txt"
  run_docs "$n"
  check 2 "$EC" "malformed[$st]: a malformed baseline exits 2"
  n="$T/link-$st"
  cp -R "$d" "$n"
  mv "$n/.claude/gate-baseline.txt" "$n/real-baseline.txt"
  ln -s ../real-baseline.txt "$n/.claude/gate-baseline.txt"
  run_docs "$n"
  check 2 "$EC" "linked[$st]: a linked baseline exits 2"
  n="$T/dir-$st"
  cp -R "$d" "$n"
  rm "$n/.claude/gate-baseline.txt"
  mkdir "$n/.claude/gate-baseline.txt"
  run_docs "$n"
  check 2 "$EC" "notfile[$st]: a baseline that is not a file exits 2"
  n="$T/nowrap-$st"
  cp -R "$d" "$n"
  rm "$n/scripts/gate-baselined.sh"
  run_docs "$n"
  check 2 "$EC" "no_wrapper[$st]: a baseline with no wrapper exits 2"
  n="$T/noread-$st"
  cp -R "$d" "$n"
  rm "$n/scripts/gate-baseline.sh"
  run_docs "$n"
  check 2 "$EC" "no_reader[$st]: a baseline with no reader exits 2"

  # the wrapper allows one exact command
  run_docs "$d"
  W=$(cd "$d" && bash scripts/gate-baselined.sh docs -- bash scripts/check-docs.sh 2>&1)
  check 2 "$?" "wrapper_no_raw[$st]: the wrapper refuses the command without --raw ($W)"
  W=$(cd "$d" && bash scripts/gate-baselined.sh docs -- bash scripts/check-docs.sh --raw --help 2>&1)
  check 2 "$?" "wrapper_flag[$st]: the wrapper refuses another flag ($W)"
  W=$(cd "$d" && bash scripts/gate-baselined.sh docs -- bash scripts/check-docs.sh --raw 'a;b' 2>&1)
  check 2 "$?" "wrapper_path[$st]: the wrapper refuses a path with a shell operator ($W)"
  W=$(cd "$d" && bash scripts/gate-baselined.sh docs -- true 2>&1)
  check 2 "$?" "wrapper_other[$st]: the wrapper refuses another command ($W)"
  W=$(cd "$d" && bash scripts/gate-baselined.sh docs -- bash scripts/check-docs.sh --raw 2>&1)
  check 0 "$?" "wrapper_exact[$st]: the exact command passes ($W)"
done

# the 20-line cap must not hide a new finding behind recorded ones
st=fastapi
d="$T/many"
adopt "$st" "$d" --gate-baseline
rm -rf "$d/.claude/gate-baseline.txt"
many_broken "$d" 25
(cd "$d" && bash scripts/gate-baseline.sh run record docs > /dev/null 2>&1)
check 25 "$(grep -c 'broken link: gone-' "$d/.claude/gate-baseline.txt" | tr -d ' ')" "cap: 25 broken links are recorded as entries"
run_docs "$d"
check 0 "$EC" "cap_control: 25 recorded findings pass ($OUT)"
printf '\nNew [y](fresh-gone.md).\n' >> "$d/docs/guide.md"
run_docs "$d"
check 1 "$EC" "cap: one new finding beyond 25 recorded ones fails"
has 'broken link: fresh-gone\.md' "$OUT" "cap: the new finding is named, not cut off"

# the raw form: every finding, no cap, no summary line
d="$T/raw"
adopt "$st" "$d"
many_broken "$d" 25
run_docs "$d" --raw
check 1 "$EC" "raw: --raw exits 1 with findings"
check 26 "$(grep -c ':[0-9]*: ' <<<"$OUT" | tr -d ' ')" "raw: every finding is printed"
lacks 'more findings not shown' "$OUT" "raw: no cap line"
run_docs "$d"
has 'check-docs: [0-9]+ more findings not shown' "$OUT" "raw_control: without --raw the cap still applies on a project with no baseline"

# the scaffold route has no baseline file and behaves as before
for st in nextjs vite-react nestjs fastapi; do
  d="$T/scaf-$st"
  mkdir -p "$d"
  for part in stack base agents settings late; do
    TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1
  done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1
  TC_STACK=$st TC_PART=tail bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1
  printf '# project\n\nA test project.\n\n## Run\n\n## Test\n\n## Build\n' > "$d/README.md"
  check 0 "$([[ -e "$d/.claude/gate-baseline.txt" ]] && echo 1 || echo 0)" "scaffold[$st]: a scaffold has no baseline file"
  run_docs "$d"
  check 0 "$EC" "scaffold[$st]: a clean scaffold passes ($OUT)"
  printf '\nBroken [x](nope.md).\n' >> "$d/README.md"
  run_docs "$d"
  check 1 "$EC" "scaffold_broken[$st]: a broken link in a scaffold fails"
  has '^README\.md:[0-9]+: broken link: nope\.md$' "$OUT" "scaffold_broken[$st]: the finding is the plain one"
  lacks 'gate-baseline' "$OUT" "scaffold_broken[$st]: no baseline wording"
done

echo "adopt-docs-baseline.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
