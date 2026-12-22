#!/usr/bin/env bash
# scripts/seeded-shared-gates.test.sh — the seeded pre-push run of the changelog, changed-line coverage and duplication checks (check-shared-gates.sh). Fixtures are throwaway git repositories with a bare origin; the
# tools it calls (diff-cover, pipx, jscpd, npx, pnpm, python) are stubs on a private PATH, so nothing is installed and nothing touches the network. The real tools are exercised by the budget proof on a fresh scaffold.
# Usage: bash scripts/seeded-shared-gates.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
GATE="${SEEDED_SHARED_GATES_GATE:-$SH/template/scripts/check-shared-gates.sh}"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-shared-gates.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-shared-gates.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

nonzero_ec() { if [ "$EC" -ne 0 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $1 — expected a non-zero exit"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-sg.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

BASH_BIN=$(command -v bash)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# A private PATH: the system tools the gates need, linked one by one, plus the stub tools of the fixture.
SYS="$T/sys"
mkdir -p "$SYS"
for tool in git bash sh sed awk grep egrep head tail tr wc cat rm mkdir date dirname basename mktemp tee paste sort uniq cut kill cp ls touch env expr sleep readlink find xargs mv tput shasum sha256sum perl node python3; do
  p=$(command -v "$tool" 2>/dev/null) || continue
  case "$p" in /*) ln -sf "$p" "$SYS/$tool" ;; esac
done

# The fake diff-cover reads "pct=<n>" from the report and applies --fail-under like the real one; it logs its arguments. Fixtures write the percentage into the report.
write_stubs() { # write_stubs <bin dir>
  local b=$1
  mkdir -p "$b"
  cat > "$b/diff-cover" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = --version ]; then echo "diff-cover ${FAKE_DC_VERSION:-11.0.3}"; exit 0; fi
echo "diff-cover $*" >> "${FAKE_LOG:-/dev/null}"
report=$1
floor=""
for a in "$@"; do case "$a" in --fail-under=*) floor=${a#--fail-under=} ;; esac; done
pct=$(sed -n '/pct=/{s/.*pct=\([0-9]*\).*/\1/;p;q;}' "$report")
if [ -z "$pct" ]; then echo "No lines with coverage information in this diff."; exit 0; fi
echo "Total: 10 lines"
echo "Coverage: $pct%"
[ "$pct" -ge "$floor" ] || exit 1
STUB
  cat > "$b/pipx" <<'STUB'
#!/usr/bin/env bash
echo "pipx $*" >> "${FAKE_LOG:-/dev/null}"
[ "${1:-}" = run ] || exit 2
shift
spec=$1
shift
FAKE_DC_VERSION=${spec#diff-cover==} exec "$(dirname "$0")/diff-cover" "$@"
STUB
  cat > "$b/python" <<'STUB'
#!/usr/bin/env bash
# python -m coverage xml -o <file>: copies the fixture's .coverage text into the report.
if [ "${1:-}" = -m ] && [ "${2:-}" = coverage ] && [ "${3:-}" = xml ]; then
  [ "${4:-}" = -o ] || exit 2
  cat .coverage > "$5" || exit 1
  exit 0
fi
exit 2
STUB
  cat > "$b/pnpm" <<'STUB'
#!/usr/bin/env bash
echo "pnpm $*" >> "${FAKE_LOG:-/dev/null}"
[ "${1:-}" = exec ] || exit 2
shift
exec "node_modules/.bin/$1" "${@:2}"
STUB
  cat > "$b/npx" <<'STUB'
#!/usr/bin/env bash
echo "npx $*" >> "${FAKE_LOG:-/dev/null}"
# Models npm: without --offline npx asks the registry (logged as registry-request); with it, only the cache answers.
offline=""
for a in "$@"; do [ "$a" = --offline ] && offline=1; done
if [ -z "$offline" ]; then echo "registry-request" >> "${FAKE_LOG:-/dev/null}"; fi
if [ -n "$offline" ] && [ "${FAKE_NPX_CACHED:-1}" != 1 ]; then echo "npm error code ENOTCACHED"; exit 1; fi
if [ -n "${FAKE_CLONES+x}" ]; then
  while [ $# -gt 0 ]; do case "$1" in jscpd@*) shift; exec "$(dirname "$0")/fakejscpd" "$@" ;; esac; shift; done
fi
exit "${FAKE_JSCPD_RC:-0}"
STUB
  # fakejscpd models jscpd: with --output it writes jscpd-report.json holding one clone per word of FAKE_CLONES ("a.ts:b.ts", both files of src/); FAKE_MODE=garbage writes unreadable text and FAKE_MODE=noreport writes nothing. Without --output (the plain threshold run) any clone exits 1, like a run over the threshold.
  cat > "$b/fakejscpd" <<'STUB'
#!/usr/bin/env bash
out=""
while [ $# -gt 0 ]; do case "$1" in --output) out=$2; shift ;; esac; shift; done
echo jscpd-ran
if [ -z "$out" ]; then [ -z "${FAKE_CLONES:-}" ] || exit 1; exit "${FAKE_JSCPD_RC:-0}"; fi
root=$(pwd -P)
case "${FAKE_MODE:-ok}" in
  noreport) ;;
  garbage) mkdir -p "$out"; echo "not json" > "$out/jscpd-report.json" ;;
  *)
    mkdir -p "$out"
    { printf '{"statistics":{"total":{}},"duplicates":['; sep=""
      for c in ${FAKE_CLONES:-}; do printf '%s{"firstFile":{"name":"%s/src/%s","start":1},"secondFile":{"name":"%s/src/%s","start":1}}' "$sep" "$root" "${c%%:*}" "$root" "${c#*:}"; sep=,; done
      printf ']}\n'; } > "$out/jscpd-report.json" ;;
esac
exit "${FAKE_JSCPD_RC:-0}"
STUB
  chmod +x "$b"/*
}
write_stubs "$T/stubs"
# The python stub alone, for the run that must find neither diff-cover nor pipx.
mkdir -p "$T/stubs-py"
cp "$T/stubs/python" "$T/stubs-py/python"

CI_GH=$(cat <<'YML'
env:
  DIFF_COVER_VERSION: "11.0.3"
  JSCPD_VERSION: "5.4.3"
jobs:
  x:
    steps:
      - run: |
          pipx run "diff-cover==${DIFF_COVER_VERSION}" coverage.xml --compare-branch="origin/${BASE_REF:-main}" --fail-under=80 | tee diff-cover.txt
YML
)

# run <dir> <mode> [VAR=value ...]: sets OUT and EC from running the gate in a fixture; STUBS=1 puts the stub tools first on PATH.
run() {
  local d=$1 m=$2
  shift 2
  OUT=$(cd "$d" && env -i HOME="$T" TMPDIR="$T" PATH="${RUN_PATH:-$T/stubs:$SYS}" FAKE_LOG="$d/.fake.log" "$@" "$BASH_BIN" "$GATE" "$m" 2>&1)
  EC=$?
}

# repo <name> <ts|py> [no-origin]: a project with a base commit on main (pushed to a bare origin) and a work branch checked out; sets D.
repo() {
  D="$T/$1"
  mkdir -p "$D/.claude" "$D/src" "$D/scripts"
  cp "$SH/template/.claude/ci-gates.sh" "$D/.claude/"
  cp "$SH/template/.claude/gates.txt" "$D/.claude/gates.txt"
  mkdir -p "$D/.github/workflows"
  printf '%s\n' "$CI_GH" > "$D/.github/workflows/ci.yml"
  echo '{ "threshold": 3, "path": ["src"] }' > "$D/.jscpd.json"
  echo "# changelog" > "$D/CHANGELOG.md"
  printf 'one\ntwo\n' > "$D/src/app.$2"
  cp "$SH/template/scripts/set-coverage-floor.sh" "$D/scripts/"
  cp "$SH/template/scripts/lib.sh" "$D/scripts/"
  if [ "$2" = py ]; then printf '[tool.coverage.report]\nfail_under = 80\n' > "$D/pyproject.toml"; else echo '{ "devDependencies": { "jscpd": "5.4.3", "vitest": "4.0.0" } }' > "$D/package.json"; printf 'export default { test: { coverage: { thresholds: { lines: 80 } } } }\n' > "$D/vitest.config.ts"; fi
  (cd "$D" && git init -q -b main . && git add -A && git commit -q -m base)
  if [ "${3:-}" != no-origin ]; then
    git init -q --bare -b main "$T/$1.git"
    (cd "$D" && git remote add origin "$T/$1.git" && git push -q origin main && git fetch -q origin && git checkout -q -b work)
  else
    (cd "$D" && git checkout -q -b work)
  fi
}
src_file() { if [ -f "$D/package.json" ]; then echo "$D/src/app.ts"; else echo "$D/src/app.py"; fi; }
# pipx_calls: how many times the fixture's pipx stub ran (the gate must never run it).
pipx_calls() { [ -f "$D/.fake.log" ] || { echo 0; return 0; }; grep -c '^pipx' "$D/.fake.log" || true; }
commit_all() { (cd "$D" && git add -A && git commit -q -m change); }
# seal: records the sha256 of the fixture's .claude/ci-gates.sh in .claude/harness.json, one entry per line as regen-harness.sh writes it.
seal() {
  local h
  h=$(shasum -a 256 "$D/.claude/ci-gates.sh" | cut -d' ' -f1)
  printf '{\n  "seeded_files": {\n    "k1": { "origin_hash": "%s", "path": ".claude/ci-gates.sh" }\n  }\n}\n' "$h" > "$D/.claude/harness.json"
  commit_all
}
# change_src: commits a source change; touches nothing else.
change_src() { printf 'three\nfour\n' >> "$(src_file)"; commit_all; }
# report <pct>: writes the coverage report a verify run leaves, newer than the change (python projects hold it in .coverage and convert it).
report() {
  if [ -f "$D/package.json" ]; then mkdir -p "$D/coverage"; echo "<!-- pct=$1 -->" > "$D/coverage/cobertura-coverage.xml"; else echo "<!-- pct=$1 -->" > "$D/.coverage"; fi
  # A fixed mtime in the future keeps the order of the files exact without sleeping.
  if [ -f "$D/package.json" ]; then touch -t 203001010000 "$D/coverage/cobertura-coverage.xml"; else touch -t 203001010000 "$D/.coverage"; fi
}

# ---- static wiring: the lefthook files and gates.txt call this script, hold no threshold and run the coverage entry inside verify, after the tests ----
for st in ts py; do
  lh="$SH/template-$st/lefthook.yml"
  pp=$(sed -n '/^pre-push:/,$p' "$lh")
  has "bash scripts/check-shared-gates.sh changelog" "$pp" "$st: pre-push runs the changelog check"
  has "bash scripts/check-shared-gates.sh duplication" "$pp" "$st: pre-push runs the duplication check"
  has "bash scripts/check-shared-gates.sh coverage" "$pp" "$st: pre-push runs the coverage check"
  # The coverage check reads the report the tests write, so it runs in the verify job after run-verify.sh, never as a parallel job of its own.
  vrun=$(printf '%s\n' "$pp" | sed -n '/^    verify:/,/^    [a-z-]*:$/p' | grep -v '^ *#' | grep 'run:')
  has "run-verify.sh $st {1} && bash scripts/check-shared-gates.sh coverage" "$vrun" "$st: the coverage check runs in verify, after run-verify.sh"
  alone=$(printf '%s\n' "$pp" | grep -c '^    verify-coverage:')
  check "0" "$alone" "$st: no parallel coverage job races the tests that write the report"
  nums=$(printf '%s\n' "$pp" | grep -E 'check-shared-gates' | sed 's/{1}//g' | grep -cE '[0-9]')
  check "0" "$nums" "$st: no number sits in a pre-push line that runs the gate (thresholds come from CI and .jscpd.json)"
done
gt=$(cat "$SH/template/.claude/gates.txt")
has "changelog|scripts/check-shared-gates.sh changelog|" "$gt" "gates.txt: changelog is run by lefthook"
has "diffcover|scripts/check-shared-gates.sh coverage|" "$gt" "gates.txt: diffcover is run by lefthook"
has "duplication|scripts/check-shared-gates.sh duplication|jscpd" "$gt" "gates.txt lists the duplication gate"

for st in ts py; do
  # ---- changelog ----
  repo "cl-$st" "$st"
  change_src
  run "$D" changelog
  check 1 "$EC" "$st changelog: a src change without CHANGELOG.md is refused ($OUT)"
  has "no changelog entry" "$OUT" "$st changelog: the refusal names the cause"
  run "$D" changelog LABELS=skip-changelog
  check 0 "$EC" "$st changelog: the skip-changelog label is read as CI reads it ($OUT)"
  (cd "$D" && echo "- change" >> CHANGELOG.md && git add -A && git commit -q -m log)
  run "$D" changelog
  check 0 "$EC" "$st changelog: src plus CHANGELOG.md passes (clean control) ($OUT)"
  # Evidence forms in a project that kept its own CHANGELOG.md: a fragment added or modified with content, or a CHANGELOG.md edit that is not whitespace only. Each case runs pre-push (check-shared-gates.sh) and as CI runs it (ci-gates.sh), with and without a CI file.
  for mode in prepush ci; do for ci in withci noci; do
    cl_case() { # <name> <expected-ec> <setup-fn>
      repo "cle-$st-$mode-$ci-$1" "$st"
      [ "$ci" = noci ] && rm -rf "$D/.github"
      (cd "$D" && git add -A && git commit -q -m noci --allow-empty >/dev/null)
      if [ "$1" = delfrag ]; then
        (cd "$D" && git checkout -q main && mkdir changelog.d && echo '- old' > changelog.d/old.fixed.md && git add -A && git commit -q -m frag && git push -q origin main && git fetch -q origin && git checkout -q -B work main)
      fi
      change_src
      "$3"
      commit_all
      if [ "$mode" = ci ]; then
        OUT=$(cd "$D" && env -i HOME="$T" TMPDIR="$T" PATH="$T/stubs:$SYS" "${@:4}" "$BASH_BIN" .claude/ci-gates.sh changelog main 2>&1); EC=$?
      else
        run "$D" changelog "${@:4}"
      fi
      check "$2" "$EC" "$st $mode $ci changelog: $1 ($OUT)"
    }
    nothing() { :; }
    newfrag() { mkdir -p "$D/changelog.d" && echo '- fix a thing' > "$D/changelog.d/a.fixed.md"; }
    emptyfrag() { mkdir -p "$D/changelog.d" && : > "$D/changelog.d/a.fixed.md"; }
    blankfrag() { mkdir -p "$D/changelog.d" && printf ' \n\n\t\n' > "$D/changelog.d/a.fixed.md"; }
    delfrag() { rm -f "$D/changelog.d/old.fixed.md"; }
    keptedit() { echo "- change" >> "$D/CHANGELOG.md"; }
    wsedit() { printf '\n  \n' >> "$D/CHANGELOG.md"; }
    nocatfrag() { mkdir -p "$D/changelog.d" && echo '- fix a thing' > "$D/changelog.d/a.md"; }
    badcatfrag() { mkdir -p "$D/changelog.d" && echo '- fix a thing' > "$D/changelog.d/a.tweaked.md"; }
    upperfrag() { mkdir -p "$D/changelog.d" && echo '- fix a thing' > "$D/changelog.d/A.fixed.md"; }
    outsidefrag() { mkdir -p "$D/docs" && echo '- fix a thing' > "$D/docs/a.fixed.md"; }
    catfrag() { mkdir -p "$D/changelog.d" && echo '- a thing' > "$D/changelog.d/a.$1.md"; }
    addedfrag() { catfrag added; }
    changedfrag() { catfrag changed; }
    removedfrag() { catfrag removed; }
    securityfrag() { catfrag security; }
    nestedfrag() { mkdir -p "$D/changelog.d/sub" && echo '- fix a thing' > "$D/changelog.d/sub/a.fixed.md"; }
    cl_case frag-new 0 newfrag
    cl_case frag-nested-only 1 nestedfrag
    # The fragment name is an allow-list: <slug>.<category>.md. A name without or with an unknown category, or an upper-case slug, is no evidence.
    cl_case frag-no-category 1 nocatfrag
    cl_case frag-unknown-category 1 badcatfrag
    cl_case frag-uppercase-slug 1 upperfrag
    # A fragment outside changelog.d/ is no evidence; each category the assembler knows is.
    cl_case frag-outside-dir 1 outsidefrag
    cl_case frag-category-added 0 addedfrag
    cl_case frag-category-changed 0 changedfrag
    cl_case frag-category-removed 0 removedfrag
    cl_case frag-category-security 0 securityfrag
    # A git error on the whitespace-insensitive CHANGELOG.md compare (exit 2 or more) must fail closed with a message, not count as a change.
    mkdir -p "$T/gitfail"
    # shellcheck disable=SC2016
    printf '#!/bin/sh\nfor a in "$@"; do [ "$a" = --ignore-blank-lines ] && exit 128; done\nexec %s "$@"\n' "$(command -v git)" > "$T/gitfail/git"
    chmod +x "$T/gitfail/git"
    RUN_PATH="$T/gitfail:$T/stubs:$SYS" cl_case git-error 1 keptedit PATH="$T/gitfail:$T/stubs:$SYS"
    has "cannot compare CHANGELOG.md" "$OUT" "$st $mode $ci changelog: a git error on the CHANGELOG.md compare names the cause"
    cl_case kept-edit 0 keptedit
    cl_case nothing 1 nothing
    cl_case frag-empty 1 emptyfrag
    cl_case frag-blank 1 blankfrag
    cl_case delfrag 1 delfrag
    cl_case ws-only-edit 1 wsedit
    cl_case label 0 nothing LABELS=skip-changelog
    has "skip-changelog label present" "$OUT" "$st $mode $ci changelog: the label bypass keeps its message"
  done; done
  repo "cl-doc-$st" "$st"
  echo doc > "$D/README.md"
  commit_all
  run "$D" changelog
  check 0 "$EC" "$st changelog: a change outside src passes ($OUT)"
  repo "cl-up-$st" "$st"
  change_src
  (cd "$D" && git branch -q --set-upstream-to=origin/main work)
  run "$D" changelog
  check 1 "$EC" "$st changelog: the upstream branch is the base when one is set ($OUT)"
  repo "cl-tag-$st" "$st"
  change_src
  (cd "$D" && git tag origin/main HEAD)
  run "$D" changelog
  check 1 "$EC" "$st changelog: a tag named origin/main is not the base ($OUT)"
  has "no changelog entry" "$OUT" "$st changelog: the remote-tracking base is still judged with a tag of the same name present"
  repo "cl-nob-$st" "$st" no-origin
  change_src
  run "$D" changelog
  check 1 "$EC" "$st changelog: no base and no ratchet answer fails closed ($OUT)"
  has "ratchet" "$OUT" "$st changelog: the failure names the ratchet"
  printf '#!/bin/sh\necho "gate-ratchet: first push: no base branch"\n' > "$D/scripts/gate-ratchet.sh"
  run "$D" changelog
  check 0 "$EC" "$st changelog: a first push, as the ratchet decides it, is skipped ($OUT)"
  has "first push" "$OUT" "$st changelog: the skip says why"
  printf '#!/bin/sh\necho "gate-ratchet: remote-tracking refs exist but none is the base"\nexit 1\n' > "$D/scripts/gate-ratchet.sh"
  run "$D" changelog
  check 1 "$EC" "$st changelog: a ratchet that does not call it a first push fails closed ($OUT)"
  printf '#!/bin/sh\necho "gate-ratchet: first push"\nexit 1\n' > "$D/scripts/gate-ratchet.sh"
  run "$D" changelog
  check 1 "$EC" "$st changelog: a first push with a failing ratchet fails closed ($OUT)"
  repo "cl-nogates-$st" "$st"
  change_src
  rm -f "$D/.claude/ci-gates.sh"
  run "$D" changelog
  check 1 "$EC" "$st changelog: a missing .claude/ci-gates.sh fails closed ($OUT)"

  # ---- coverage ----
  if [ "$st" = ts ]; then
    # A TS project with no test:ci script, no runner and no test file has no floor and no report: the coverage check skips with a note. With a runner (or a test file) the same project is judged as before.
    repo "nt$st" ts; echo '{ "devDependencies": { "jscpd": "5.4.3" } }' > "$D/package.json"; rm -f "$D"/vitest.config.* "$D"/vite.config.*; commit_all; change_src
    run "$D" coverage
    check 0 "$EC" "$st coverage: a project with no tests yet skips ($OUT)"
    has "coverage skipped: no tests yet" "$OUT" "$st coverage: the skip is named"
    echo '{ "devDependencies": { "jscpd": "5.4.3" }, "scripts": { "test:ci": "vitest --coverage" } }' > "$D/package.json"
    run "$D" coverage
    check 1 "$EC" "$st coverage: a project with a test:ci script is still judged ($OUT)"
  fi
  repo "cv-$st" "$st"
  change_src
  report 100
  run "$D" coverage
  check 0 "$EC" "$st coverage: fully covered changed lines pass (clean control) ($OUT)"
  has "--compare-branch=origin/main --fail-under=80" "$(cat "$D/.fake.log")" "$st coverage: base and floor reach diff-cover"
  repo "cv-low-$st" "$st"
  change_src
  report 60
  run "$D" coverage
  check 1 "$EC" "$st coverage: changed lines under 80% are refused ($OUT)"
  has "under 80% coverage" "$OUT" "$st coverage: the refusal names the floor"
  repo "cv-nofloor-$st" "$st"
  rm -f "$D/vitest.config.ts"
  if [ "$st" = py ]; then : > "$D/pyproject.toml"; fi
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a project with no recorded floor fails closed even at full coverage ($OUT)"
  has "scripts/set-coverage-floor.sh" "$OUT" "$st coverage: the refusal names the script to run"
  check "" "$(cat "$D/.fake.log" 2> /dev/null)" "$st coverage: nothing slow ran before the floor check"
  repo "cv-nogate-$st" "$st"
  rm -f "$D/scripts/set-coverage-floor.sh"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a missing floor script fails closed ($OUT)"
  repo "cv-floor-$st" "$st"
  sed -i.bak 's/--fail-under=80/--fail-under=90/' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
  change_src
  report 85
  run "$D" coverage
  check 1 "$EC" "$st coverage: the floor is the one the CI file declares, not a copy ($OUT)"
  has "--fail-under=90" "$(cat "$D/.fake.log")" "$st coverage: the CI floor reaches diff-cover"
  repo "cv-az-$st" "$st"
  rm -rf "$D/.github"
  cat > "$D/azure-pipelines.yml" <<'YML'
variables:
  DIFF_COVER_VERSION: "11.0.3"
steps:
  - bash: |
      pipx run "diff-cover==$(DIFF_COVER_VERSION)" coverage.xml --compare-branch="origin/x" --fail-under=75 | tee diff-cover.txt
YML
  change_src
  report 76
  run "$D" coverage
  check 0 "$EC" "$st coverage: the Azure CI file gives the pin and floor too ($OUT)"
  has "--fail-under=75" "$(cat "$D/.fake.log")" "$st coverage: the Azure floor reaches diff-cover"
  repo "cv-noreport-$st" "$st"
  change_src
  run "$D" coverage
  check 1 "$EC" "$st coverage: a missing coverage report fails closed ($OUT)"
  has "tests did not run with coverage" "$OUT" "$st coverage: the message names the fix"
  # pre-push ends in ci-gates.sh diffcover, so a file moved into src/ with no covered line fails locally as it does in CI.
  for hits in 0 1; do
    repo "cv-movedin-$hits-$st" "$st"
    (cd "$D" && git checkout -q main && mkdir -p lib && printf 'five\nsix\nseven\n' > "lib/m.$st" && git add -A && git commit -q -m lib && git push -q origin main && git checkout -q -B work main && git mv "lib/m.$st" "src/m.$st" && git commit -q -m move)
    xml="<coverage><packages><package><classes><class filename=\"src/m.$st\"><lines><line number=\"1\" hits=\"$hits\"/></lines></class></classes></package></packages></coverage>"
    if [ "$st" = ts ]; then mkdir -p "$D/coverage"; f="$D/coverage/cobertura-coverage.xml"; else f="$D/.coverage"; fi
    echo "$xml" > "$f"
    touch -t 203001010000 "$f"
    run "$D" coverage
    if [ "$hits" = 0 ]; then
      check 1 "$EC" "$st coverage: an untested moved-in file fails at pre-push ($OUT)"
      has "src/m.$st has 0 of 1 lines covered" "$OUT" "$st coverage: pre-push names the untested moved-in file"
    else
      check 0 "$EC" "$st coverage: a covered moved-in file passes at pre-push ($OUT)"
    fi
  done
  repo "cv-stale-$st" "$st"
  report 100
  change_src
  touch -t 203501010000 "$(src_file)"
  run "$D" coverage
  check 1 "$EC" "$st coverage: a report older than the changed source fails closed ($OUT)"
  has "older than" "$OUT" "$st coverage: the message says the report is stale"
  repo "cv-nosrc-$st" "$st"
  echo doc > "$D/README.md"
  commit_all
  run "$D" coverage
  check 0 "$EC" "$st coverage: no source change needs no report ($OUT)"
  repo "cv-comment-$st" "$st"
  if [ "$st" = ts ]; then printf '// a comment\n' >> "$(src_file)"; else printf '# a comment\n' >> "$(src_file)"; fi
  commit_all
  run "$D" coverage
  check 0 "$EC" "$st coverage: a comment-only change needs no report ($OUT)"
  repo "cv-tool-$st" "$st"
  change_src
  report 100
  RUN_PATH="$SYS:$T/stubs-py" run "$D" coverage
  check 1 "$EC" "$st coverage: no diff-cover installed fails closed ($OUT)"
  has "pipx install diff-cover==11.0.3" "$OUT" "$st coverage: the message gives the one-time install line"
  check 0 "$(pipx_calls)" "$st coverage: pipx is never run, so nothing is fetched at push time"
  repo "cv-pipx-$st" "$st"
  change_src
  report 100
  run "$D" coverage FAKE_DC_VERSION=10.0.0
  check 1 "$EC" "$st coverage: a PATH diff-cover of another version fails closed ($OUT)"
  has "pipx install --force diff-cover==11.0.3" "$OUT" "$st coverage: the message gives the reinstall line"
  has "found at $T/stubs/diff-cover" "$OUT" "$st coverage: the message names where the wrong diff-cover was found"
  check 0 "$(pipx_calls)" "$st coverage: pipx is not run for a wrong version either"
  repo "cv-nopin-$st" "$st"
  sed -i.bak '/DIFF_COVER_VERSION: "11.0.3"/d' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a CI file without the diff-cover pin fails closed ($OUT)"
  repo "cv-noci-$st" "$st"
  rm -rf "$D/.github"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: no CI file and no harness manifest fails closed ($OUT)"
  has "harness.json" "$OUT" "$st coverage: the refusal names the manifest and the fix"
  # No CI file, pristine ci-gates.sh: the seeded pin and floor are used.
  repo "cv-seal-$st" "$st"
  rm -rf "$D/.github"
  seal
  change_src
  report 100
  run "$D" coverage
  check 0 "$EC" "$st coverage: no CI file reads the pin and floor from the sealed ci-gates.sh ($OUT)"
  has "--fail-under=80" "$(cat "$D/.fake.log")" "$st coverage: the ci-gates.sh floor reaches diff-cover"
  report 60
  run "$D" coverage
  check 1 "$EC" "$st coverage: the ci-gates.sh floor still refuses low coverage with no CI file ($OUT)"
  run "$D" coverage FAKE_DC_VERSION=10.0.0
  check 1 "$EC" "$st coverage: the ci-gates.sh pin is enforced against the installed diff-cover ($OUT)"
  # ci-gates.sh edited after it was sealed: refused, whatever it declares.
  repo "cv-edit-$st" "$st"
  rm -rf "$D/.github"
  seal
  sed -i.bak 's/^DIFF_COVER_FAIL_UNDER=80/DIFF_COVER_FAIL_UNDER=1/' "$D/.claude/ci-gates.sh" && rm -f "$D/.claude/ci-gates.sh.bak"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: an edited ci-gates.sh with no CI file is refused ($OUT)"
  has "differs from the hash" "$OUT" "$st coverage: the refusal names the hash drift and the fix"
  # Two declarations in a sealed file: refused.
  repo "cv-dup-$st" "$st"
  rm -rf "$D/.github"
  printf 'DIFF_COVER_VERSION="0.0.1"\n' >> "$D/.claude/ci-gates.sh"
  seal
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a ci-gates.sh with two pin declarations is refused ($OUT)"
  # A CI path that is a link or a folder is a refusal, not "no CI file".
  repo "cv-cilink-$st" "$st"
  rm -rf "$D/.github"
  seal
  ln -s /dev/null "$D/azure-pipelines.yml"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a CI file that is a link is refused, not read as no CI file ($OUT)"
  has "not a regular file" "$OUT" "$st coverage: the refusal names the cause"
  repo "cv-cidir-$st" "$st"
  rm -rf "$D/.github"
  seal
  mkdir -p "$D/.github/workflows/ci.yml"
  : > "$D/.github/workflows/ci.yml/keep"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a CI file that is a folder is refused ($OUT)"
  has "not a regular file" "$OUT" "$st coverage: the folder refusal names the cause"
  # A CI file that exists is read alone: removing its pin does not fall back to ci-gates.sh.
  repo "cv-ci-nofall-$st" "$st"
  seal
  sed -i.bak '/DIFF_COVER_VERSION: "11.0.3"/d' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: a CI file without the pin never falls back to ci-gates.sh ($OUT)"
  # A CI file with a different pin wins over ci-gates.sh.
  repo "cv-ci-wins-$st" "$st"
  seal
  sed -i.bak 's/DIFF_COVER_VERSION: "11.0.3"/DIFF_COVER_VERSION: "12.0.0"/' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
  change_src
  report 100
  run "$D" coverage FAKE_DC_VERSION=12.0.0
  check 0 "$EC" "$st coverage: the CI file pin is used when a CI file exists ($OUT)"
  repo "cv-nobase-$st" "$st" no-origin
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st coverage: no base and no ratchet answer fails closed ($OUT)"
  printf '#!/bin/sh\necho "gate-ratchet: first push: no base branch"\n' > "$D/scripts/gate-ratchet.sh"
  run "$D" coverage
  check 0 "$EC" "$st coverage: a first push is skipped ($OUT)"
done

# ---- the real seeded CI files: the pin and floor readers accept each spelling they declare ----
# Drift: every pin and floor a CI template declares equals the canonical value in the seeded ci-gates.sh.
gv() { sed -n "s/^$1=\"\{0,1\}\([0-9][0-9.]*\)\"\{0,1\}\$/\1/p" "$SH/template/.claude/ci-gates.sh"; }
for ci in github-ts github-py azure-ts azure-py; do
  case "$ci" in github-*) file="$SH/template-ci/$ci/.github/workflows/ci.yml" ;; *) file="$SH/template-ci/$ci/azure-pipelines.yml" ;; esac
  check "$(gv DIFF_COVER_VERSION)" "$(sed -E -n 's/^[[:space:]]*(DIFF_COVER_VERSION|diffCoverVersion):[[:space:]]*"([^"]*)".*/\2/p' "$file")" "$ci: the diff-cover pin equals ci-gates.sh"
  check "$(gv DIFF_COVER_FAIL_UNDER)" "$(sed -n 's/^[[:space:]]*pipx run "diff-cover==[^"]*"[^|]*--fail-under=\([0-9][0-9]*\)\([[:space:]].*\)\{0,1\}$/\1/p' "$file")" "$ci: the diff-cover floor equals ci-gates.sh"
  case "$ci" in *-py) check "$(gv JSCPD_VERSION)" "$(sed -n 's/^[[:space:]]*JSCPD_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' "$file")" "$ci: the jscpd pin equals ci-gates.sh" ;; esac
done
check 1 "$(gv DIFF_COVER_VERSION | wc -l | tr -d ' ')" "ci-gates.sh declares DIFF_COVER_VERSION once"
check 1 "$(gv JSCPD_VERSION | wc -l | tr -d ' ')" "ci-gates.sh declares JSCPD_VERSION once"
check 1 "$(gv DIFF_COVER_FAIL_UNDER | wc -l | tr -d ' ')" "ci-gates.sh declares DIFF_COVER_FAIL_UNDER once"

for ci in github-ts github-py azure-ts azure-py; do
  case "$ci" in *-ts) st=ts ;; *) st=py ;; esac
  src="$SH/template-ci/$ci"
  case "$ci" in github-*) file="$src/.github/workflows/ci.yml" ;; *) file="$src/azure-pipelines.yml" ;; esac
  pin=$(sed -E -n 's/^[[:space:]]*(DIFF_COVER_VERSION|diffCoverVersion):[[:space:]]*"([^"]*)".*/\2/p' "$file")
  fl=$(sed -n 's/^[[:space:]]*pipx run "diff-cover==[^"]*"[^|]*--fail-under=\([0-9][0-9]*\)\([[:space:]].*\)\{0,1\}$/\1/p' "$file")
  check "11.0.3" "$pin" "$ci: the real CI file declares the diff-cover pin this test expects"
  repo "real-$ci" "$st"
  rm -rf "$D/.github" "$D/azure-pipelines.yml"
  case "$ci" in
    github-*) mkdir -p "$D/.github/workflows"; cp "$file" "$D/.github/workflows/ci.yml" ;;
    *) cp "$file" "$D/azure-pipelines.yml" ;;
  esac
  change_src
  report 100
  run "$D" coverage FAKE_DC_VERSION="$pin"
  check 0 "$EC" "$ci: the coverage check reads the pin from the real CI file ($OUT)"
  has "--fail-under=$fl" "$(cat "$D/.fake.log")" "$ci: the floor of the real CI file reaches diff-cover"
  if [ "$st" = py ]; then
    run "$D" duplication
    check 0 "$EC" "$ci: the duplication check reads the jscpd pin from the real CI file ($OUT)"
    has "jscpd@$(sed -n 's/^[[:space:]]*JSCPD_VERSION:[[:space:]]*"\([^"]*\)".*/\1/p' "$file")" "$(cat "$D/.fake.log")" "$ci: the jscpd pin reaches npx"
  fi
done
# ---- the Azure steps templates carry their own pins: each equals ci-gates.sh and the root starters, and an adopted project with a hand-written root pipeline reads them ----
AZ_STEPS="$SH/template-ci/azure/azure-pipelines"
az_pins() { sed -E -n "s/^[[:space:]]*$2:[[:space:]]*\"([^\"]*)\".*/\1/p" "$1" | sort -u; }
check "$(gv DIFF_COVER_VERSION)" "$(az_pins "$AZ_STEPS/templatecentral-test-gates.yml" DIFF_COVER_VERSION)" "azure test-gates: the diff-cover pin equals ci-gates.sh (every stack block)"
check "$(gv DIFF_COVER_FAIL_UNDER)" "$(sed -n 's/^[[:space:]]*pipx run "diff-cover==[^"]*"[^|]*--fail-under=\([0-9][0-9]*\)\([[:space:]].*\)\{0,1\}$/\1/p' "$AZ_STEPS/templatecentral-test-gates.yml" | sort -u)" "azure test-gates: the diff-cover floor equals ci-gates.sh"
check "$(gv JSCPD_VERSION)" "$(az_pins "$AZ_STEPS/templatecentral-code-gates.yml" JSCPD_VERSION)" "azure code-gates: the jscpd pin equals ci-gates.sh (every stack block)"
for ci in azure-ts azure-py; do
  check "$(gv DIFF_COVER_VERSION)" "$(sed -E -n 's/^[[:space:]]*(DIFF_COVER_VERSION|diffCoverVersion):[[:space:]]*"([^"]*)".*/\2/p' "$SH/template-ci/$ci/azure-pipelines.yml")" "$ci: the root diff-cover pin equals the pin in azure test-gates"
done
check "$(gv JSCPD_VERSION)" "$(az_pins "$SH/template-ci/azure-py/azure-pipelines.yml" JSCPD_VERSION)" "azure-py: the root jscpd pin equals the pin in azure code-gates"
for st in ts py; do
  case "$st" in ts) stack=nestjs ;; *) stack=fastapi ;; esac
  repo "az-adopt-$st" "$st"
  rm -rf "$D/.github"
  printf 'steps:\n  - bash: echo my own pipeline\n' > "$D/azure-pipelines.yml"
  mkdir -p "$D/azure-pipelines"
  change_src
  report 100
  run "$D" coverage
  check 1 "$EC" "$st adopted Azure: a hand-written root pipeline and no test-gates file has no diff-cover pin ($OUT)"
  has "DIFF_COVER_VERSION is not declared" "$OUT" "$st adopted Azure: the refusal names the missing pin"
  cp "$SH/template-ci/azure/azure-pipelines/templatecentral-gates.yml" "$D/azure-pipelines/"
  run "$D" coverage
  check 1 "$EC" "$st adopted Azure: the gates file alone does not declare the pin ($OUT)"
  bash "$SH/strip-stack-blocks.sh" "$stack" "$AZ_STEPS/templatecentral-test-gates.yml" > "$D/azure-pipelines/templatecentral-test-gates.yml"
  run "$D" coverage
  check 0 "$EC" "$st adopted Azure: the pin and floor come from the seeded test-gates file ($OUT)"
  has "--fail-under=80" "$(cat "$D/.fake.log")" "$st adopted Azure: the test-gates floor reaches diff-cover"
  if [ "$st" = py ]; then
    run "$D" duplication
    check 1 "$EC" "py adopted Azure: no jscpd pin without the code-gates file ($OUT)"
    bash "$SH/strip-stack-blocks.sh" "$stack" "$AZ_STEPS/templatecentral-code-gates.yml" > "$D/azure-pipelines/templatecentral-code-gates.yml"
    run "$D" duplication
    check 0 "$EC" "py adopted Azure: the jscpd pin comes from the seeded code-gates file ($OUT)"
    has "jscpd@$(gv JSCPD_VERSION)" "$(cat "$D/.fake.log")" "py adopted Azure: the code-gates pin reaches npx"
  fi
  # a root pipeline that declares the pin wins over the template files, so a fresh scaffold (pin in both) is not read as declared twice
  cp "$SH/template-ci/azure-ts/azure-pipelines.yml" "$D/azure-pipelines.yml"
  run "$D" coverage
  check 0 "$EC" "$st Azure: a root pin beside the test-gates pin is not a double declaration ($OUT)"
  sed "s/DIFF_COVER_VERSION: \"[^\"]*\"/DIFF_COVER_VERSION: \"0.0.1\"/" "$D/azure-pipelines/templatecentral-test-gates.yml" > "$D/azure-pipelines/tg.new" && mv "$D/azure-pipelines/tg.new" "$D/azure-pipelines/templatecentral-test-gates.yml"
  run "$D" coverage
  check 1 "$EC" "$st Azure: a root pin and a test-gates pin with different values are refused ($OUT)"
  has "0.0.1 in azure-pipelines/templatecentral-test-gates.yml" "$OUT" "$st Azure: the refusal names both values and the template file"
  sed "s/DIFF_COVER_VERSION: \"[^\"]*\"/DIFF_COVER_VERSION: \"$(gv DIFF_COVER_VERSION)\"/" "$D/azure-pipelines/templatecentral-test-gates.yml" > "$D/azure-pipelines/tg.new" && mv "$D/azure-pipelines/tg.new" "$D/azure-pipelines/templatecentral-test-gates.yml"
  run "$D" coverage
  check 0 "$EC" "$st Azure: a root pin and a test-gates pin with equal values pass ($OUT)"
  printf '      DIFF_COVER_VERSION: "%s"\n' "$(gv DIFF_COVER_VERSION)" >> "$D/azure-pipelines/templatecentral-test-gates.yml"
  run "$D" coverage
  check 1 "$EC" "$st Azure: a step template that declares the pin twice is refused ($OUT)"
  has "declared more than once in azure-pipelines/templatecentral-test-gates.yml" "$OUT" "$st Azure: the refusal names the file and the repeat"
  if [ "$st" = py ]; then
    cp "$SH/template-ci/azure-py/azure-pipelines.yml" "$D/azure-pipelines.yml"
    sed "s/JSCPD_VERSION: \"[^\"]*\"/JSCPD_VERSION: \"0.0.1\"/" "$D/azure-pipelines/templatecentral-code-gates.yml" > "$D/azure-pipelines/cg.new" && mv "$D/azure-pipelines/cg.new" "$D/azure-pipelines/templatecentral-code-gates.yml"
    run "$D" duplication
    check 1 "$EC" "py Azure: a root jscpd pin and a code-gates pin with different values are refused ($OUT)"
  fi
done

# ---- pin and floor readers: exactly one declaration, comments ignored (the real-file loop above is the control) ----
prepend() { # prepend <file> <line>
  { printf '%s\n' "$2"; cat "$1"; } > "$1.new" && mv "$1.new" "$1"
}
repo rd-dup-pin ts
prepend "$D/.github/workflows/ci.yml" '  DIFF_COVER_VERSION: "0.0.1"'
change_src
report 100
run "$D" coverage
check 1 "$EC" "a second DIFF_COVER_VERSION line is refused, not read as the pin ($OUT)"
has "declared 2 times" "$OUT" "the duplicate-pin message names the count"
repo rd-comment-pin ts
prepend "$D/.github/workflows/ci.yml" '# DIFF_COVER_VERSION: "0.0.1"'
change_src
report 100
run "$D" coverage
check 0 "$EC" "a commented pin line is ignored: the real pin is read ($OUT)"
repo rd-dup-floor ts
cat >> "$D/.github/workflows/ci.yml" <<'YML'
          pipx run "diff-cover==11.0.3" coverage/cobertura-coverage.xml --compare-branch=origin/main --fail-under=1 | tee x.txt
YML
change_src
report 100
run "$D" coverage
check 1 "$EC" "a second diff-cover --fail-under command line is refused ($OUT)"
repo rd-comment-floor ts
prepend "$D/.github/workflows/ci.yml" '# diff-cover --fail-under=1'
change_src
report 50
run "$D" coverage
check 1 "$EC" "a commented --fail-under=1 is not read as the floor: 50% still fails 80 ($OUT)"
has "--fail-under=80" "$(cat "$D/.fake.log")" "the real floor, not the comment, reaches diff-cover"
repo rd-dup-jscpd py
prepend "$D/.github/workflows/ci.yml" '  JSCPD_VERSION: "0.0.1"'
run "$D" duplication
check 1 "$EC" "a second JSCPD_VERSION line is refused ($OUT)"
repo real-odd-spelling ts
sed -i.bak 's/DIFF_COVER_VERSION/diff_cover_version/' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
change_src
report 100
run "$D" coverage
check 1 "$EC" "an undeclared spelling of the pin is not read: fails closed ($OUT)"

# ---- coverage, python: the report comes from .coverage ----
repo cv-py-nocov py
change_src
run "$D" coverage
check 1 "$EC" "py coverage: a missing .coverage fails closed ($OUT)"
has ".coverage is missing" "$OUT" "py coverage: the message names the file"
repo cv-py-pyfail py
change_src
report 100
RUN_PATH="$T/stubs-nopy:$SYS" run "$D" coverage
check 1 "$EC" "py coverage: no python fails closed ($OUT)"

# ---- duplication ----
repo dup-ts ts
mkdir -p "$D/node_modules/.bin"
cat > "$D/node_modules/.bin/jscpd" <<'STUB'
#!/bin/sh
echo jscpd-ran
exit "${FAKE_JSCPD_RC:-0}"
STUB
chmod +x "$D/node_modules/.bin/jscpd"
run "$D" duplication
check 0 "$EC" "ts duplication: a clean tree passes (clean control) ($OUT)"
has "jscpd-ran" "$OUT" "ts duplication: jscpd ran through pnpm exec"
has "pnpm exec jscpd" "$(cat "$D/.fake.log")" "ts duplication: the CI command is the pre-push command"
run "$D" duplication FAKE_JSCPD_RC=1
check 1 "$EC" "ts duplication: a jscpd failure (duplicates over the threshold) is refused ($OUT)"
rm -f "$D/node_modules/.bin/jscpd"
run "$D" duplication
check 1 "$EC" "ts duplication: jscpd not installed fails closed ($OUT)"
has "pnpm install" "$OUT" "ts duplication: the message names the fix"
rm -f "$D/.jscpd.json"
run "$D" duplication
check 1 "$EC" "ts duplication: a missing .jscpd.json fails closed ($OUT)"
repo dup-py py
run "$D" duplication
check 0 "$EC" "py duplication: a clean tree passes (clean control) ($OUT)"
has "npx --offline jscpd@5.4.3" "$(cat "$D/.fake.log")" "py duplication: the CI pin reaches npx"
run "$D" duplication FAKE_JSCPD_RC=1
check 1 "$EC" "py duplication: a jscpd failure is refused ($OUT)"
has "npx --yes jscpd@5.4.3 --version" "$OUT" "py duplication: the message names the one-time online fix"
case "$(cat "$D/.fake.log")" in *registry-request*) check 0 1 "py duplication: no registry request when jscpd is cached" ;; *) check 0 0 "py duplication: no registry request when jscpd is cached" ;; esac
run "$D" duplication FAKE_NPX_CACHED=0
check 1 "$EC" "py duplication: jscpd not in the npm cache fails closed ($OUT)"
has "once online run: npx --yes jscpd@5.4.3 --version" "$OUT" "py duplication: the not-cached message gives the exact one-time line"
case "$(cat "$D/.fake.log")" in *registry-request*) check 0 1 "py duplication: no registry request when jscpd is not cached" ;; *) check 0 0 "py duplication: no registry request when jscpd is not cached" ;; esac
sed -i.bak 's/JSCPD_VERSION: "5.4.3"/JSCPD_VERSION: "9.9.9"/' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
run "$D" duplication
has "jscpd@9.9.9" "$(cat "$D/.fake.log")" "py duplication: the pin is read from the CI file, not copied"
RUN_PATH="$SYS" run "$D" duplication
check 1 "$EC" "py duplication: npx missing fails closed ($OUT)"
sed -i.bak '/JSCPD_VERSION/d' "$D/.github/workflows/ci.yml" && rm -f "$D/.github/workflows/ci.yml.bak"
run "$D" duplication
check 1 "$EC" "py duplication: a CI file without the jscpd pin fails closed ($OUT)"
# no CI file: duplication reads the jscpd pin from the sealed ci-gates.sh.
repo "dup-noci" py
rm -rf "$D/.github"
seal
run "$D" duplication
check 0 "$EC" "py duplication: no CI file reads the jscpd pin from the sealed ci-gates.sh ($OUT)"
has "jscpd@5.4.3" "$(cat "$D/.fake.log")" "py duplication: the ci-gates.sh pin reaches npx"
sed -i.bak 's/^JSCPD_VERSION="5.4.3"/JSCPD_VERSION="9.9.9"/' "$D/.claude/ci-gates.sh" && rm -f "$D/.claude/ci-gates.sh.bak"
run "$D" duplication
check 1 "$EC" "py duplication: an edited ci-gates.sh with no CI file is refused ($OUT)"
has "differs from the hash" "$OUT" "py duplication: the refusal names the hash drift"
repo "dup-noci-unsealed" py
rm -rf "$D/.github"
run "$D" duplication
check 1 "$EC" "py duplication: no CI file and no manifest is refused ($OUT)"
has "harness.json" "$OUT" "py duplication: the refusal names the manifest, not a circular fix"
# A real scaffold with TC_CI=none (no CI file): the duplication and coverage checks pass on the seeded pins.
for st2 in fastapi nextjs; do
  D="$T/none-$st2"
  mkdir -p "$D"
  for part in stack base agents settings late; do TC_STACK=$st2 TC_PART=$part bash "$SH/tc-copy.sh" "$D" > /dev/null 2>&1; done
  TC_STACK=$st2 TC_PART=ci TC_CI=none bash "$SH/tc-copy.sh" "$D" > /dev/null 2>&1
  TC_STACK=$st2 TC_PART=manifest bash "$SH/tc-copy.sh" "$D" > /dev/null 2>&1
  if [ -e "$D/.github/workflows/ci.yml" ] || [ -e "$D/azure-pipelines.yml" ]; then check 0 1 "$st2 TC_CI=none: no CI file is seeded"; else check 0 0 "$st2 TC_CI=none: no CI file is seeded"; fi
  (cd "$D" && git init -q -b main . && git add -A && git commit -q -m base)
  git init -q --bare -b main "$T/none-$st2.git"
  (cd "$D" && git remote add origin "$T/none-$st2.git" && git push -q origin main && git fetch -q origin && git checkout -q -b work)
  mkdir -p "$D/src"
  if [ -f "$D/package.json" ]; then echo 'export const a = 1' > "$D/src/none.ts"; else echo 'a = 1' > "$D/src/none.py"; fi
  (cd "$D" && git add -A && git commit -q -m change)
  report 100
  run "$D" coverage
  check 0 "$EC" "$st2 TC_CI=none scaffold: the coverage check passes ($OUT)"
  if [ -f "$D/package.json" ]; then mkdir -p "$D/node_modules/.bin" && printf '#!/bin/sh\nexit 0\n' > "$D/node_modules/.bin/jscpd" && chmod +x "$D/node_modules/.bin/jscpd"; fi
  run "$D" duplication
  check 0 "$EC" "$st2 TC_CI=none scaffold: the duplication check passes ($OUT)"
done
repo "dup-cilink" py
rm -rf "$D/.github"
seal
ln -s /dev/null "$D/azure-pipelines.yml"
run "$D" duplication
check 1 "$EC" "py duplication: a CI file that is a link is refused ($OUT)"
has "not a regular file" "$OUT" "py duplication: the refusal names the cause"
# ---- duplication, ratcheted baseline (probes P1-P11) ----
# dupfix <name> <ts|py>: a project with the real gate-baseline.sh and the fake jscpd (a node_modules bin for ts, the npx stub for py), no baseline file yet.
dupfix() {
  repo "$1" "$2"
  cp "$SH/template/scripts/gate-baseline.sh" "$D/scripts/"
  if [ "$2" = ts ]; then mkdir -p "$D/node_modules/.bin"; cp "$T/stubs/fakejscpd" "$D/node_modules/.bin/jscpd"; fi
  commit_all
}
# bl <entries...>: writes .claude/gate-baseline.txt ("file count" words, duplication gate) with the v3 header.
bl() {
  local e
  { printf '# templatecentral gate baseline v3\n'; for e in "$@"; do printf 'duplication\t%s\t%s\n' "${e%% *}" "${e##* }"; done; } > "$D/.claude/gate-baseline.txt"
}
# $1 is a multi-word subcommand and must split.
# shellcheck disable=SC2086
gb() { OUT=$(cd "$D" && env -i HOME="$T" TMPDIR="$T" PATH="$T/stubs:$SYS" FAKE_LOG="$D/.fake.log" "${@:2}" "$BASH_BIN" scripts/gate-baseline.sh $1 2>&1); EC=$?; }
for st in ts py; do
  dupfix "dupbl-$st" "$st"
  run "$D" duplication
  check 0 "$EC" "P1 $st: no baseline file, no clone: exit 0 ($OUT)"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts"
  check 1 "$EC" "P2 $st: no baseline file, one clone: exit 1 ($OUT)"
  bl "src/a.ts 2" "src/x.ts 2"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts a.ts:x.ts"
  check 0 "$EC" "P3 $st: still the recorded 2 clones: exit 0 ($OUT)"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts a.ts:x.ts a.ts:x.ts"
  check 1 "$EC" "P4 $st: a 3rd clone in a.ts: exit 1 ($OUT)"
  has "src/a.ts" "$OUT" "P4 $st: the file is named"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts a.ts:x.ts b.ts:b.ts"
  check 1 "$EC" "P5 $st: a new clone in b.ts, which has no entry: exit 1 ($OUT)"
  has "src/b.ts" "$OUT" "P5 $st: the new file is named"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts"
  check 0 "$EC" "P6 $st: fewer clones than recorded: exit 0 ($OUT)"
  has "REMOVABLE" "$OUT" "P6 $st: the lower count is reported as removable"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts" FAKE_MODE=garbage
  nonzero_ec "P8 $st: an unreadable report is never a pass ($OUT)"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts a.ts:x.ts" FAKE_MODE=garbage FAKE_JSCPD_RC=1
  nonzero_ec "P8 $st: an unreadable report with exit 1 is never a pass ($OUT)"
  run "$D" duplication FAKE_MODE=noreport
  nonzero_ec "P8 $st: no report and exit 0 is never a pass ($OUT)"
  run "$D" duplication FAKE_MODE=noreport FAKE_JSCPD_RC=1
  nonzero_ec "P8 $st: no report and exit 1 is never a pass ($OUT)"
  run "$D" duplication FAKE_CLONES="" FAKE_JSCPD_RC=2
  nonzero_ec "P8 $st: a jscpd crash (exit 2) with an empty clone list is never a pass ($OUT)"
  printf 'duplication\tsrc/a.ts\t2\n' > "$D/.claude/gate-baseline.txt"
  run "$D" duplication FAKE_CLONES="a.ts:a.ts"
  check 2 "$EC" "P9 $st: a baseline with no v3 header is exit 2 ($OUT)"
  printf '# templatecentral gate baseline v3\nduplication\tsrc/a.ts\tmany\n' > "$D/.claude/gate-baseline.txt"
  run "$D" duplication FAKE_CLONES="a.ts:a.ts"
  check 2 "$EC" "P9 $st: a corrupt count is exit 2 ($OUT)"
  bl "src/a.ts 2" "src/x.ts 2"
  rm "$D/scripts/gate-baseline.sh"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts a.ts:x.ts"
  check 2 "$EC" "P9 $st: a baseline with no gate-baseline.sh is exit 2 ($OUT)"
  cp "$SH/template/scripts/gate-baseline.sh" "$D/scripts/"
  # a valid baseline with other gates only keeps the plain threshold run
  printf '# templatecentral gate baseline v3\nlint\tsrc/a.ts\t1\n' > "$D/.claude/gate-baseline.txt"
  run "$D" duplication FAKE_CLONES="a.ts:x.ts"
  check 1 "$EC" "$st: a baseline with no duplication entry keeps the plain run ($OUT)"
  bl "src/a.ts 2" "src/x.ts 2"
  # P6 prune and P7 record/rebaseline use the project's own run (jscpd through the project's runner)
  gb "run prune duplication" FAKE_CLONES="a.ts:x.ts"
  check 0 "$EC" "P6 $st: prune succeeds ($OUT)"
  check "duplication	src/a.ts	1" "$(sed -n 2p "$D/.claude/gate-baseline.txt")" "P6 $st: prune lowers a.ts to 1"
  gb "run record duplication" FAKE_CLONES="a.ts:x.ts a.ts:x.ts a.ts:x.ts"
  check 1 "$EC" "P7 $st: record refuses to raise an existing count ($OUT)"
  check "duplication	src/a.ts	1" "$(sed -n 2p "$D/.claude/gate-baseline.txt")" "P7 $st: the file is unchanged by the refused record"
  gb "run rebaseline duplication" FAKE_CLONES="a.ts:x.ts a.ts:x.ts a.ts:x.ts"
  check 0 "$EC" "P7 $st: rebaseline may raise ($OUT)"
  check "duplication	src/a.ts	3" "$(sed -n 2p "$D/.claude/gate-baseline.txt")" "P7 $st: the count is raised to 3"
  rm "$D/.claude/gate-baseline.txt"
  gb "run record duplication" FAKE_CLONES="a.ts:x.ts a.ts:x.ts"
  check 0 "$EC" "$st: run record writes the first entry ($OUT)"
  check "duplication	src/a.ts	2" "$(sed -n 2p "$D/.claude/gate-baseline.txt")" "$st: the recorded count is per file, as src/a.ts"
  gb "run record duplication" FAKE_MODE=garbage
  nonzero_ec "$st: run record on an unreadable report is not a record ($OUT)"
done
# P10: a raised duplication count between base and head is WEAKENED.
dupfix dupbl-growth ts
bl "src/a.ts 2"
commit_all
(cd "$D" && git branch -q basepoint)
bl "src/a.ts 3"
commit_all
gb "growth basepoint HEAD"
check 1 "$EC" "P10: a raised duplication count is growth ($OUT)"
has "WEAKENED" "$OUT" "P10: the finding is WEAKENED"
bl "src/a.ts 2" "src/c.ts 1"
commit_all
gb "growth basepoint HEAD"
check 1 "$EC" "P10: a new duplication entry is growth ($OUT)"
bl "src/a.ts 1"
commit_all
gb "growth basepoint HEAD"
check 0 "$EC" "P10: a lowered count is not growth ($OUT)"
# P12: growth refuses a baseline path that is absolute or has a .. segment (exit 2); a relative path inside the repo is judged.
for bad in "/tmp/gb-outside.txt" "../gb-outside.txt" "a/../../gb-outside.txt" ".." "./.." "a/.." "a/../"; do
  gb "-f $bad growth basepoint HEAD"
  check 2 "$EC" "P12: growth refuses baseline path $bad ($OUT)"
  has "inside the project directory" "$OUT" "P12: the refusal for $bad says why"
done
gb "-f .claude/gate-baseline.txt growth basepoint HEAD"
check 0 "$EC" "P12: a relative baseline path inside the repo is judged ($OUT)"
# An empty -f must reach gate-baseline.sh as an empty argument (gb splits $1 on spaces, so call it directly) and use the default file: raise the count there and growth is found, which a missing file would not show.
bl "src/a.ts 5"
commit_all
OUT=$(cd "$D" && env -i HOME="$T" TMPDIR="$T" PATH="$T/stubs:$SYS" FAKE_LOG="$D/.fake.log" "$BASH_BIN" scripts/gate-baseline.sh -f '' growth basepoint HEAD 2>&1); EC=$?
check 1 "$EC" "P12: an empty -f uses the default baseline path, whose raised count is growth ($OUT)"
has "WEAKENED" "$OUT" "P12: the empty -f finding is WEAKENED"
bl "src/a.ts 1"
commit_all
run "$D" nonsense
check 1 "$EC" "an unknown mode fails ($OUT)"

echo "seeded-shared-gates: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
