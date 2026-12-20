#!/usr/bin/env bash
# Pre-push run of three checks that CI also runs: check-shared-gates.sh <changelog|coverage|duplication>
# changelog    runs .claude/ci-gates.sh changelog against the base branch.
# coverage     checks changed-line coverage with the diff-cover pin and --fail-under value that the CI file declares, on the report the verify entry just wrote.
# duplication  runs jscpd with the project's .jscpd.json, at the version the project or the CI file pins. Source roots: with a src/ folder jscpd runs on the .jscpd.json path (src); without one it is given each of app, pages, components and lib that exists, a Python project (no package.json) app only (scripts/lib.sh jscpd_roots, an adopted create-next-app keeps app/ at the root), and with none of them the check fails closed with a message. Will not catch: code outside those folders. A project whose .claude/gate-baseline.txt holds a duplication entry instead fails only when a file has more clones than recorded (gate-baseline.sh); a corrupt baseline file is exit 2.
# Nothing is copied from CI: the script, the pins and the thresholds are read from the same files CI reads. A project with no CI file (the host is its own choice) reads them from the seeded .claude/ci-gates.sh instead, after its hash matches .claude/harness.json; a CI file that exists is always read alone, strictly.
# Limits: deleting the CI file in the same change that also edits ci-gates.sh and harness.json consistently is not detected here, and neither is a consistent rehash of ci-gates.sh plus harness.json, or a harness.json that is a symlink to a file with a matching hash: all are accepted. CI and review govern those. A missing tool, report or base fails the check with a message that names the fix.
set -uo pipefail

die() {
  echo "check-shared-gates: $1" >&2
  exit 1
}
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-shared-gates: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-shared-gates: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

mode=${1:-}
case "$mode" in
  changelog | coverage | duplication) ;;
  *) die "usage: check-shared-gates.sh <changelog|coverage|duplication>" ;;
esac
git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository"

# Prints how many non-empty lines are on stdin.
count_lines() {
  awk 'NF { c++ } END { print c + 0 }'
}

# The CI files a pin is read from, in order: the root pipelines first, then the Azure steps templates, which carry their own copy of each pin for a project whose root pipeline is its own. The steps templates are read only when no root file declares the pin.
CI_ROOT_FILES=".github/workflows/ci.yml azure-pipelines.yml"
CI_STEP_FILES="azure-pipelines/templatecentral-gates.yml azure-pipelines/templatecentral-code-gates.yml azure-pipelines/templatecentral-test-gates.yml"

# A CI file path that exists as a link, a directory or anything but a regular file is a refusal, never "no CI file": that would send the gate to the fallback pins.
check_ci_paths() {
  local f
  for f in $CI_ROOT_FILES $CI_STEP_FILES; do
    if [ -L "$f" ] || { [ -e "$f" ] && [ ! -f "$f" ]; }; then die "$f exists but is not a regular file (a link or a folder); replace it with the CI file itself"; fi
  done
}

# Prints the pin NAME from the seeded .claude/ci-gates.sh (NAME="value", exactly one such line), for a project with no CI file. The file is read as text, never run, and only after its sha256 equals the origin_hash that .claude/harness.json records for it, so an edited copy is refused.
gates_var() {
  local f=.claude/ci-gates.sh mf=.claude/harness.json want have v count
  [ -f "$f" ] && [ ! -L "$f" ] || die "there is no CI file and $f is missing or a link, so the $1 pin cannot be read; restore it with: git checkout -- $f (or add a CI file that declares $1)"
  [ -f "$mf" ] || die "there is no CI file and $mf is missing, so $f cannot be verified; restore it with: git checkout -- $mf (or add a CI file that declares $1)"
  want=$(sed -n 's/^ *"[^"]*": { "origin_hash": "\([0-9a-f]*\)", "path": "\.claude\/ci-gates\.sh" },\{0,1\}$/\1/p' "$mf") || die "cannot read $mf"
  [ "$(printf '%s' "$want" | count_lines)" -eq 1 ] || die "$mf must record exactly one hash for $f; restore it with: git checkout -- $mf"
  have=$(if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$f"; else sha256sum -- "$f"; fi | cut -d' ' -f1) || die "cannot hash $f"
  [ "$have" = "$want" ] || die "$f differs from the hash in $mf, so its $1 value is not trusted; restore it with: git checkout -- $f"
  v=$(sed -n "s/^$1=\"\{0,1\}\([0-9][0-9.]*\)\"\{0,1\}\$/\1/p" "$f")
  count=$(printf '%s' "$v" | count_lines)
  [ "$count" -eq 1 ] || die "$f declares $1 $count times; restore it with: git checkout -- $f"
  printf '%s\n' "$v"
}

# Prints the value of a top-level variable (NAME: "value") from the CI file this project has. The names are a closed list: the first argument is the spelling the GitHub and Azure Python files use, the optional second is the Azure TypeScript spelling. Any other spelling is not read and the check fails. Comment lines never match, and the check fails when the key is declared more than once, so an extra line cannot pick the version.
ci_var() {
  local f n v all="" found="" count files
  check_ci_paths
  for files in "$CI_ROOT_FILES" "$CI_STEP_FILES"; do
    for f in $files; do
      [ -f "$f" ] || continue
      [ "$files" != "$CI_ROOT_FILES" ] || found=1
      for n in "$@"; do
        v=$(sed -n "s/^[[:space:]]*$n:[[:space:]]*[\"']\\{0,1\\}\\([^\"' #]*\\)[\"']\\{0,1\\}[[:space:]]*\$/\\1/p" "$f")
        [ -z "$v" ] || { all="$all$v"$'\n'; found=1; }
      done
    done
    [ -z "$all" ] || break
  done
  [ -n "$found" ] || { gates_var "$1"; return; }
  count=$(printf '%s' "$all" | count_lines)
  [ "$count" -ne 0 ] || die "$1 is not declared in the CI file; restore the CI file from templatecentral"
  [ "$count" -eq 1 ] || die "$1 is declared $count times in the CI file; keep exactly one declaration, restore the CI file from templatecentral"
  v=${all%%$'\n'*}
  [ "$files" != "$CI_ROOT_FILES" ] || ci_var_agrees "$v" "$@"
  printf '%s\n' "$v"
}

# Fails when an included step template declares the pin with another value than the root pipeline did. $1 is the root value, the rest are the spellings.
ci_var_agrees() {
  local want=$1 f n other
  shift
  for f in $CI_STEP_FILES; do
    [ -f "$f" ] || continue
    for n in "$@"; do
      other=$(sed -n "s/^[[:space:]]*$n:[[:space:]]*[\"']\\{0,1\\}\\([^\"' #]*\\)[\"']\\{0,1\\}[[:space:]]*\$/\\1/p" "$f")
      [ "$(printf '%s' "$other" | count_lines)" -le 1 ] || die "$n is declared more than once in $f; keep exactly one declaration"
      [ -z "$other" ] || [ "$other" = "$want" ] || die "$n is $want in the root pipeline but $other in $f; make the two values equal"
    done
  done
}

# Sets branch to the base branch name (origin/<branch>) or prints a first-push skip and exits 0. The first-push decision is gate-ratchet.sh's own: it is asked, not repeated here.
pick_base() {
  local name="" ratchet_out ratchet_rc
  name=$(resolve_base) || name=""
  if [ -z "$name" ]; then
    [ -f scripts/gate-ratchet.sh ] || die "no base branch found and scripts/gate-ratchet.sh is missing, so a first push cannot be told from a broken checkout; fetch origin or restore the script"
    ratchet_rc=0
    ratchet_out=$(bash scripts/gate-ratchet.sh auto 2>&1) || ratchet_rc=$?
    case "$ratchet_out" in
      *"first push"*)
        [ "$ratchet_rc" -eq 0 ] || die "no base branch found and the ratchet did not accept this as a first push. $(missing_base_fix) Or pass the base"
        echo "check-shared-gates: $mode skipped: first push, there is no base branch to compare with"
        exit 0
        ;;
    esac
    die "no base branch found (no templatecentral.base key, origin/HEAD, origin/main or origin/master) and this is not a first push. $(missing_base_fix)"
  fi
  branch=${name#origin/}
  [ -n "$branch" ] || die "cannot name the base branch from $name"
}

case "$mode" in
  changelog)
    pick_base
    [ -f .claude/ci-gates.sh ] || die ".claude/ci-gates.sh is missing; restore it with templatecentral:migrate"
    bash .claude/ci-gates.sh changelog "$branch"
    ;;
  coverage)
    # run-verify.sh leaves a marker holding the pid of the shell that runs both commands when the push only deletes remote refs. It counts for that one shell only and is removed when read, so an old marker never skips a later push.
    marker=$(git rev-parse --git-path tc-delete-only-push) || die "cannot locate the git directory"
    if [ -f "$marker" ]; then
      marker_pid=$(cat "$marker" 2> /dev/null) || marker_pid=""
      rm -f "$marker"
      if [ -n "$marker_pid" ] && [ "$marker_pid" = "$PPID" ]; then
        echo "check-shared-gates: coverage skipped: the push only deletes remote refs and sends no content"
        exit 0
      fi
    fi
    # A TS project with no tests yet (no test:ci script, no vitest or jest dependency, no test file) has no floor and no report; run-verify.sh skipped its tests for the same reason.
    if [ ! -f pyproject.toml ] && ts_no_tests .; then
      echo "check-shared-gates: coverage skipped: no tests yet (no test:ci script, no vitest or jest dependency, no test file)"
      exit 0
    fi
    # An adopted project must hold a line coverage floor in its own config; this runs before the first-push skip so a missing floor never passes silently.
    [ -f scripts/set-coverage-floor.sh ] || die "scripts/set-coverage-floor.sh is missing; restore it with templatecentral:migrate"
    bash scripts/set-coverage-floor.sh --check || die "the coverage floor check failed (above); run: bash scripts/set-coverage-floor.sh"
    pick_base
    [ -f .claude/ci-gates.sh ] || die ".claude/ci-gates.sh is missing; restore it with templatecentral:migrate"
    out=$(git rev-parse --git-path tc-diff-cover.txt) || die "cannot locate the git directory"
    rm -f "$out"
    # The CI gate decides whether any measured source line changed; with none, no report is needed.
    probe_rc=0
    probe=$(TC_LOCAL_RUN=1 DIFF_COVER_OUTPUT="$out" bash .claude/ci-gates.sh diffcover "$branch" 2>&1) || probe_rc=$?
    if [ "$probe_rc" -ne 0 ]; then
      printf '%s\n' "$probe" >&2
      die "the changed-line coverage precondition failed (above)"
    fi
    case "$probe" in
      *"no source file changed that needs coverage"* | *"not a pull request"*)
        printf '%s\n' "$probe"
        exit 0
        ;;
    esac
    ver=$(ci_var DIFF_COVER_VERSION diffCoverVersion) || exit 1
    # The floor is read only from the real command line of the CI step (pipx run "diff-cover==..." ... --fail-under=N); comment lines are never read, and exactly one such line must exist.
    check_ci_paths
    floors=""
    have_ci=""
    for files in "$CI_ROOT_FILES" "$CI_STEP_FILES"; do
      for f in $files; do
        [ -f "$f" ] || continue
        [ "$files" != "$CI_ROOT_FILES" ] || have_ci=1
        v=$(sed -n 's/^[[:space:]]*pipx run "diff-cover==[^"]*"[^|]*--fail-under=\([0-9][0-9]*\)\([[:space:]].*\)\{0,1\}$/\1/p' "$f")
        [ -z "$v" ] || { floors="$floors$v"$'\n'; have_ci=1; }
      done
      [ -z "$floors" ] || break
    done
    nfloor=$(printf '%s' "$floors" | count_lines)
    [ "$nfloor" -le 1 ] || die "the CI file has $nfloor diff-cover command lines with --fail-under; keep exactly one, restore the CI file from templatecentral"
    floor=${floors%%$'\n'*}
    # No CI file at all: the floor is the seeded ci-gates.sh value, read the same trusted way as the pins.
    if [ -z "$have_ci" ]; then floor=$(gates_var DIFF_COVER_FAIL_UNDER) || exit 1; fi
    [ -n "$floor" ] || die "cannot read --fail-under from the diff-cover step of the CI file; restore the CI file from templatecentral"
    report=coverage/cobertura-coverage.xml
    fresh_ref=$report
    if [ -f pyproject.toml ]; then
      report=coverage.xml
      fresh_ref=.coverage
      [ -f .coverage ] || die ".coverage is missing, so the tests did not run with coverage; run the verify entry first (python -m pytest test/ --cov=src)"
      python -m coverage xml -o "$report" >/dev/null || die "python -m coverage xml failed; activate the project virtualenv and run python -m pytest test/ --cov=src"
    fi
    [ -f "$report" ] || die "$report is missing, so the tests did not run with coverage; run pnpm run test:ci first"
    # A report older than a changed source file was made before the change and says nothing about it; a Python report is rebuilt just now from .coverage, so the age of .coverage is what counts.
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      [ -f "$f" ] || continue
      if [ "$f" -nt "$fresh_ref" ]; then
        die "$fresh_ref is older than $f; run the tests again so the report covers the change (pnpm run test:ci, or python -m pytest test/ --cov=src)"
      fi
    done < <(git diff --name-only --diff-filter=d "origin/$branch...HEAD" -- src)
    # No download at push time: only a diff-cover that is already installed at the pinned version runs.
    command -v diff-cover >/dev/null 2>&1 || die "diff-cover is not installed; once online run: pipx install diff-cover==$ver"
    [ "$(diff-cover --version 2>/dev/null | awk '{print $NF}')" = "$ver" ] || die "the diff-cover found at $(command -v diff-cover) is not the pinned $ver; run: pipx install --force diff-cover==$ver"
    dc=(diff-cover)
    dc_rc=0
    "${dc[@]}" "$report" --compare-branch="origin/$branch" --fail-under="$floor" 2>&1 | tee "$out" || dc_rc=$?
    [ "$dc_rc" -eq 0 ] || die "diff-cover failed (above): changed lines are under $floor% coverage or the tool could not run; add tests"
    [ -s "$out" ] || die "diff-cover wrote no report; check that diff-cover==$ver runs"
    DIFF_COVER_OUTPUT="$out" bash .claude/ci-gates.sh diffcover "$branch"
    ;;
  duplication)
    [ -f .jscpd.json ] || die ".jscpd.json is missing; restore it with templatecentral:migrate"
    # A baseline file with a duplication entry (recorded at adoption by gate-baseline.sh) turns the rule into "no file may hold more clones than recorded". The file is checked first: a corrupt, linked or non-v3 file, or a missing helper, is exit 2, never a pass. No file, or a valid one with no duplication entry, keeps the plain jscpd threshold run below.
    baselined=0
    if [ -e .claude/gate-baseline.txt ] || [ -L .claude/gate-baseline.txt ]; then
      if [ -L scripts/gate-baseline.sh ] || [ ! -s scripts/gate-baseline.sh ]; then
        echo "check-shared-gates: .claude/gate-baseline.txt exists but scripts/gate-baseline.sh is missing, linked or empty; restore it with templatecentral:migrate" >&2
        exit 2
      fi
      bash scripts/gate-baseline.sh -C . validate >/dev/null || { echo "check-shared-gates: .claude/gate-baseline.txt is not a valid v3 baseline (above); fix it or record the baseline again" >&2; exit 2; }
      if awk -F'\t' 'NR > 1 && $1 == "duplication" { f = 1 } END { exit !f }' .claude/gate-baseline.txt; then baselined=1; fi
    fi
    if [ -f package.json ]; then
      [ -x node_modules/.bin/jscpd ] || die "jscpd is not installed; run pnpm install (package.json must declare jscpd, see docs/harness.md)"
      dup_cmd=(pnpm exec jscpd)
    else
      ver=$(ci_var JSCPD_VERSION) || exit 1
      command -v npx >/dev/null 2>&1 || die "npx is missing; install Node.js so jscpd@$ver can run"
      # --offline makes npx send no registry request: it runs only a jscpd already in the npm cache (--no-install alone still asks the registry, and with --offline it can print npm's own version instead).
      dup_cmd=(npx --offline "jscpd@$ver")
    fi
    # The folders jscpd scans: none added when src/ exists (the .jscpd.json path applies), else each allow-listed source folder the project has; none at all fails here.
    jscpd_roots . || exit 1
    if [ "$baselined" -eq 1 ]; then
      # Baselined run: jscpd writes its json report; gate-baseline.sh counts clones per file and fails on a file above its recorded count. jscpd's own percentage threshold is lifted (100); the recorded counts are the rule.
      dup_dir=$(mktemp -d "${TMPDIR:-/tmp}/dupbl.XXXXXX") || die "cannot create a temp dir"
      trap 'rm -rf "$dup_dir"' EXIT
      dup_rc=0
      "${dup_cmd[@]}" --reporters json --output "$dup_dir/r" --threshold 100 --absolute --silent ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"} >"$dup_dir/out" 2>"$dup_dir/err" || dup_rc=$?
      if [ "$dup_rc" -ne 0 ]; then cat "$dup_dir/out" "$dup_dir/err" >&2; die "jscpd failed (above), so duplication cannot be judged; if it is not in the npm cache run once online: npx --yes jscpd@${ver:-<the pinned version>} --version"; fi
      bash scripts/gate-baseline.sh -C . apply duplication --tool jscpd --rc "$dup_rc" --out "$dup_dir/r/jscpd-report.json" --err "$dup_dir/err"
      exit $?
    fi
    if [ -f package.json ]; then
      "${dup_cmd[@]}" ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"}
    else
      dup_rc=0
      "${dup_cmd[@]}" ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"} || dup_rc=$?
      [ "$dup_rc" -eq 0 ] || die "jscpd failed (above): duplication is over the threshold, or jscpd@$ver is not in the npm cache; once online run: npx --yes jscpd@$ver --version"
    fi
    ;;
esac
