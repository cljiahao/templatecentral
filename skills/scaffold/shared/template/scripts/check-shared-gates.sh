#!/usr/bin/env bash
# Pre-push run of three checks that CI also runs: check-shared-gates.sh <changelog|coverage|duplication>
# changelog    runs .claude/ci-gates.sh changelog against the base branch.
# coverage     checks changed-line coverage with the diff-cover pin and --fail-under value that the CI file declares, on the report the verify entry just wrote.
# duplication  runs jscpd with the project's .jscpd.json, at the version the project or the CI file pins.
# Nothing is copied from CI: the script, the pins and the thresholds are read from the same files CI reads. A missing tool, report or base fails the check with a message that names the fix.
set -uo pipefail

die() {
  echo "check-shared-gates: $1" >&2
  exit 1
}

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

# Prints the value of a top-level variable (NAME: "value") from the CI file this project has. The names are a closed list: the first argument is the spelling the GitHub and Azure Python files use, the optional second is the Azure TypeScript spelling. Any other spelling is not read and the check fails. Comment lines never match, and the check fails when the key is declared more than once, so an extra line cannot pick the version.
ci_var() {
  local f n v all="" found="" count
  for f in .github/workflows/ci.yml azure-pipelines.yml; do
    [ -f "$f" ] || continue
    found=1
    for n in "$@"; do
      v=$(sed -n "s/^[[:space:]]*$n:[[:space:]]*[\"']\\{0,1\\}\\([^\"' #]*\\)[\"']\\{0,1\\}[[:space:]]*\$/\\1/p" "$f")
      [ -z "$v" ] || all="$all$v"$'\n'
    done
  done
  [ -n "$found" ] || die "no CI file (.github/workflows/ci.yml or azure-pipelines.yml) to read the $1 pin from; restore it with templatecentral:migrate"
  count=$(printf '%s' "$all" | count_lines)
  [ "$count" -ne 0 ] || die "$1 is not declared in the CI file; restore the CI file from templatecentral"
  [ "$count" -eq 1 ] || die "$1 is declared $count times in the CI file; keep exactly one declaration, restore the CI file from templatecentral"
  printf '%s\n' "${all%%$'\n'*}"
}

# Sets branch to the base branch name (origin/<branch>) or prints a first-push skip and exits 0. The first-push decision is gate-ratchet.sh's own: it is asked, not repeated here.
resolve_base() {
  local cand name="" ratchet_out ratchet_rc
  for cand in '@{upstream}' refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
    if git rev-parse --verify -q "$cand^{commit}" >/dev/null 2>&1; then
      # The full ref name is read, not the abbreviation: a tag with the same short name makes git abbreviate to remotes/origin/main.
      name=$(git rev-parse --symbolic-full-name "$cand" 2>/dev/null) || die "cannot name the base ref $cand"
      name=${name#refs/remotes/}
      name=${name#refs/heads/}
      break
    fi
  done
  if [ -z "$name" ]; then
    [ -f scripts/gate-ratchet.sh ] || die "no base branch found and scripts/gate-ratchet.sh is missing, so a first push cannot be told from a broken checkout; fetch origin or restore the script"
    ratchet_rc=0
    ratchet_out=$(bash scripts/gate-ratchet.sh auto 2>&1) || ratchet_rc=$?
    case "$ratchet_out" in
      *"first push"*)
        [ "$ratchet_rc" -eq 0 ] || die "no base branch found and the ratchet did not accept this as a first push; fetch origin or pass the base"
        echo "check-shared-gates: $mode skipped: first push, there is no base branch to compare with"
        exit 0
        ;;
    esac
    die "no base branch found (no upstream, origin/main or origin/master) and this is not a first push; run git fetch origin"
  fi
  case "$name" in
    origin/*) branch=${name#origin/} ;;
    *) die "the base ref $name is not on origin; set the upstream to an origin branch (git branch -u origin/<branch>) or fetch origin" ;;
  esac
  [ -n "$branch" ] || die "cannot name the base branch from $name"
}

case "$mode" in
  changelog)
    resolve_base
    [ -f .claude/ci-gates.sh ] || die ".claude/ci-gates.sh is missing; restore it with templatecentral:migrate"
    bash .claude/ci-gates.sh changelog "$branch"
    ;;
  coverage)
    # An adopted project must hold a line coverage floor in its own config; this runs before the first-push skip so a missing floor never passes silently.
    [ -f scripts/set-coverage-floor.sh ] || die "scripts/set-coverage-floor.sh is missing; restore it with templatecentral:migrate"
    bash scripts/set-coverage-floor.sh --check || die "the coverage floor check failed (above); run: bash scripts/set-coverage-floor.sh"
    resolve_base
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
    floors=""
    for f in .github/workflows/ci.yml azure-pipelines.yml; do
      [ -f "$f" ] || continue
      v=$(sed -n 's/^[[:space:]]*pipx run "diff-cover==[^"]*"[^|]*--fail-under=\([0-9][0-9]*\)\([[:space:]].*\)\{0,1\}$/\1/p' "$f")
      [ -z "$v" ] || floors="$floors$v"$'\n'
    done
    nfloor=$(printf '%s' "$floors" | count_lines)
    [ "$nfloor" -le 1 ] || die "the CI file has $nfloor diff-cover command lines with --fail-under; keep exactly one, restore the CI file from templatecentral"
    floor=${floors%%$'\n'*}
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
    if [ -f package.json ]; then
      [ -x node_modules/.bin/jscpd ] || die "jscpd is not installed; run pnpm install (package.json must declare jscpd, see docs/harness.md)"
      pnpm exec jscpd
    else
      ver=$(ci_var JSCPD_VERSION) || exit 1
      command -v npx >/dev/null 2>&1 || die "npx is missing; install Node.js so jscpd@$ver can run"
      # --offline makes npx send no registry request: it runs only a jscpd already in the npm cache (--no-install alone still asks the registry, and with --offline it can print npm's own version instead).
      dup_rc=0
      npx --offline "jscpd@$ver" || dup_rc=$?
      [ "$dup_rc" -eq 0 ] || die "jscpd failed (above): duplication is over the threshold, or jscpd@$ver is not in the npm cache; once online run: npx --yes jscpd@$ver --version"
    fi
    ;;
esac
