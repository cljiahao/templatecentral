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

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-sg.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

BASH_BIN=$(command -v bash)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# A private PATH: the system tools the gates need, linked one by one, plus the stub tools of the fixture.
SYS="$T/sys"
mkdir -p "$SYS"
for tool in git bash sh sed awk grep egrep head tail tr wc cat rm mkdir date dirname basename mktemp tee paste sort uniq cut kill cp ls touch env expr sleep readlink find xargs mv tput; do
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
  cp "$SH/template/.claude/ci-gates.sh" "$SH/template/.claude/gate-budget.sh" "$SH/template/.claude/gate-budget.conf" "$D/.claude/"
  cp "$SH/template/.claude/gates.txt" "$D/.claude/gates.txt"
  mkdir -p "$D/.github/workflows"
  printf '%s\n' "$CI_GH" > "$D/.github/workflows/ci.yml"
  echo '{ "threshold": 3, "path": ["src"] }' > "$D/.jscpd.json"
  echo "# changelog" > "$D/CHANGELOG.md"
  printf 'one\ntwo\n' > "$D/src/app.$2"
  cp "$SH/template/scripts/set-coverage-floor.sh" "$D/scripts/"
  cp "$SH/template/scripts/lib.sh" "$D/scripts/"
  if [ "$2" = py ]; then printf '[tool.coverage.report]\nfail_under = 80\n' > "$D/pyproject.toml"; else echo '{ "devDependencies": { "jscpd": "5.4.3" } }' > "$D/package.json"; printf 'export default { test: { coverage: { thresholds: { lines: 80 } } } }\n' > "$D/vitest.config.ts"; fi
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
# change_src: commits a source change; touches nothing else.
change_src() { printf 'three\nfour\n' >> "$(src_file)"; commit_all; }
# report <pct>: writes the coverage report a verify run leaves, newer than the change (python projects hold it in .coverage and convert it).
report() {
  if [ -f "$D/package.json" ]; then mkdir -p "$D/coverage"; echo "<!-- pct=$1 -->" > "$D/coverage/cobertura-coverage.xml"; else echo "<!-- pct=$1 -->" > "$D/.coverage"; fi
  # A fixed mtime in the future keeps the order of the files exact without sleeping.
  if [ -f "$D/package.json" ]; then touch -t 203001010000 "$D/coverage/cobertura-coverage.xml"; else touch -t 203001010000 "$D/.coverage"; fi
}

# ---- static wiring: the lefthook files and gates.txt call this script, hold no threshold and order the coverage entry after verify ----
for st in ts py; do
  lh="$SH/template-$st/lefthook.yml"
  pp=$(sed -n '/^pre-push:/,$p' "$lh")
  has "bash scripts/check-shared-gates.sh changelog" "$pp" "$st: pre-push runs the changelog check"
  has "bash scripts/check-shared-gates.sh duplication" "$pp" "$st: pre-push runs the duplication check"
  has "bash scripts/check-shared-gates.sh coverage" "$pp" "$st: pre-push runs the coverage check"
  names=$(printf '%s\n' "$pp" | sed -n 's/^    \([a-z-]*\):$/\1/p')
  vi=$(printf '%s\n' "$names" | grep -nx 'verify' | cut -d: -f1)
  ci=$(printf '%s\n' "$names" | grep -nx 'verify-coverage' | cut -d: -f1)
  order=0
  if [ -n "$vi" ] && [ -n "$ci" ] && [ "$ci" -gt "$vi" ]; then order=1; fi
  check "1" "$order" "$st: the coverage entry comes after verify (lefthook runs entries in this order)"
  nums=$(printf '%s\n' "$pp" | grep -E 'check-shared-gates' | grep -cE '[0-9]')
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
  has "CHANGELOG.md was not updated" "$OUT" "$st changelog: the refusal names the cause"
  run "$D" changelog LABELS=skip-changelog
  check 0 "$EC" "$st changelog: the skip-changelog label is read as CI reads it ($OUT)"
  (cd "$D" && echo "- change" >> CHANGELOG.md && git add -A && git commit -q -m log)
  run "$D" changelog
  check 0 "$EC" "$st changelog: src plus CHANGELOG.md passes (clean control) ($OUT)"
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
  has "CHANGELOG.md was not updated" "$OUT" "$st changelog: the remote-tracking base is still judged with a tag of the same name present"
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
  check 1 "$EC" "$st coverage: no CI file fails closed ($OUT)"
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
run "$D" nonsense
check 1 "$EC" "an unknown mode fails ($OUT)"

echo "seeded-shared-gates: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
