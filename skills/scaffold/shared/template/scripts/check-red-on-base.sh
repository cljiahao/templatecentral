#!/usr/bin/env bash
# Red-on-base gate: check-red-on-base.sh <ts|py> [base-branch]. A bug fix must come with a test that fails without the fix.
# Defends against: a fix pushed with a new or changed test that would pass even without the fix. Such a test proves nothing.
# Trigger, from a closed list: the push range (merge base with the remote default branch to HEAD) adds a changelog fragment of the "fixed" type: changelog.d/<slug>.fixed.md, a regular file directly under changelog.d/ whose name is lower-case letters, digits and '-' and that holds a non-blank line, the same naming the changelog gate accepts. No such fragment: nothing is checked, exit 0 with its own line.
# No network without a fixed fragment: a local check of the commits since the local origin/HEAD, origin/main or origin/master ref (the whole HEAD tree when none exists) runs first, and a push that adds no fixed fragment exits 0 before the remote is read.
# Base: the remote's own default-branch commit, read with git ls-remote origin HEAD and fetched when it is not local, then git merge-base with HEAD, as check-affected-tests.sh does. A remote that lists no branch at all is a first push: no base, nothing to prove, exit 0. A second argument (CI) names the base branch instead and reads refs/remotes/origin/<branch>. The check reads committed history: HEAD against the merge base; uncommitted edits are not judged.
# Test files: added or changed in the range, still a regular file at HEAD, on a fixed allow-list. ts: src/, test/ or tests/ *.test.ts, *.test.tsx, *.spec.ts or *.spec.tsx outside any e2e/ folder. py: a file named test_*.py or *_test.py under test/, tests/ or src/tests/, outside any fixture/ or fixtures/ folder. Any other changed file is not a test file.
# How: a temporary git worktree at the merge base gets the branch's version of each test file copied in, then only those files run with the stack's runner and no coverage: ts runs the project's own node_modules/.bin/vitest directly (never pnpm) from the worktree, whose node_modules is a real folder of per-entry links to the project's packages; py runs pytest with the project environment's python (VIRTUAL_ENV or .venv), from the worktree so the base source is what imports. The worktree is removed on every exit.
# Read-only toward the project: the gate writes nothing outside its temp folder. pnpm 12 relinks top-level node_modules entries through a symlinked node_modules, so the run never goes through pnpm and never sees the project's node_modules folder as a link (a vitest cache lands in the temp folder). The run has node_modules/.bin of the temp tree first on PATH, as pnpm exec did, so a test that spawns a project bin by name finds it.
# Red counts only when the run log holds a real test-result line (vitest 'Test Files'/'Tests' with N failed; pytest 'N failed' or 'N error' with its time). Exit 1 with no such line (a crash, a start failure, a broken config) is exit 2.
# Pass: at least one of those test files fails at the base, or fails to import or compile.
# Exit: 0 nothing to check, or a test is red at the base. 1 a fixed fragment and no test file in the range ("a fix needs a test that fails without it"), or every test file passes at the base (named). 2 it cannot tell: no git, a base that cannot be resolved or checked out, a missing runner or project environment, a runner that finds no test file or fails to start. Never a silent pass.
# Will not catch (documented limits): a test that fails at the base for an unrelated reason (a missing generated file, an untracked fixture, a config error); a fix pushed without a fixed fragment; a flaky test; a weak test that is red at the base but would pass a wrong fix (mutation testing covers that); a project whose installed package points at the working tree instead of the base source; a pnpm, npm or other command the user runs themselves; a test whose import needs a dot dir of node_modules other than .bin, .pnpm and .prisma (not linked, so it reads red at the base, the unrelated-reason limit above). Pre-push judges HEAD against the remote default branch, not the tips named on stdin; CI judges the pull request base.
# Usage: bash scripts/check-red-on-base.sh ts|py [base-branch]
set -uo pipefail

stack=${1:-}
cibase=${2:-}
die() {
  printf 'check-red-on-base: %s\n' "$1" >&2
  exit 2
}
case "$stack" in
  ts | py) ;;
  *) die "usage: check-red-on-base.sh <ts|py> [base-branch]" ;;
esac
. "$(dirname "$0")/lib.sh" 2> /dev/null || die "scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate"

git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository, so there is no base to check against"
top=$(git rev-parse --show-toplevel 2> /dev/null) || die "cannot find the top of the repository"
cd "$top" || die "cannot enter $top"

# fixed_since <from>: sets fixed to the fixed fragments added between <from> and HEAD. Trigger: a regular changelog.d/<slug>.fixed.md, slug of lower-case letters, digits and '-', with a non-blank line, the naming the changelog gate accepts.
fixed_since() {
  local from=$1 adds f fn slug mode body
  fixed=
  adds=$(git diff --no-renames --name-only --diff-filter=A -z "$from" HEAD -- changelog.d | tr '\0' '\n') || die "cannot list the changelog fragments added since the base"
  while IFS= read -r f; do
    case "$f" in changelog.d/*) ;; *) continue ;; esac
    fn=${f#changelog.d/}
    case "$fn" in */* | *[!a-z0-9.-]* | [!a-z0-9]*) continue ;; esac
    case "$fn" in *.fixed.md) ;; *) continue ;; esac
    slug=${fn%.fixed.md}
    case "$slug" in '' | *.*) continue ;; esac
    mode=$(git ls-tree HEAD -- "$f" 2> /dev/null | awk '{ print $1 }')
    case "$mode" in 100644 | 100755) ;; *) continue ;; esac
    body=$(git show "HEAD:$f" 2> /dev/null) || continue
    case "$body" in *[![:space:]]*) ;; *) continue ;; esac
    fixed=${fixed:+$fixed }$f
  done << EOF2
$adds
EOF2
}

# Local pre-check, no network: a push that adds no fixed fragment needs no base. A remote-tracking ref only widens the range when it is stale, which costs a network read and never hides a fragment; with no such ref the whole HEAD tree is searched.
if [ -z "$cibase" ]; then
  # resolve_base (lib.sh) is the one resolver: protostar.base, then origin/HEAD, origin/main, origin/master. A key that names no usable base stops the run; with no key and no ref the whole HEAD tree is searched.
  # An edited, older lib.sh has no base_key: its 127 would read as "no key set" and drop a configured base. A rewritten base_key is not caught.
  if ! declare -F base_key > /dev/null && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
    die "scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) would be ignored: take the current scripts/lib.sh (templatecentral:migrate)"
  fi
  lref=$(resolve_base) || {
    ! base_key > /dev/null || die "git config protostar.base names no usable base (see the message above): fix or unset it"
    lref=
  }
  lmb=
  [ -z "$lref" ] || lmb=$(git merge-base "$lref" HEAD 2> /dev/null) || lmb=
  if [ -n "$lmb" ]; then
    fixed_since "$lmb"
  else
    fixed_since "$(git hash-object -t tree /dev/null)"
  fi
  if [ -z "$fixed" ]; then
    echo "check-red-on-base: no fixed changelog fragment added since the base, nothing to check"
    exit 0
  fi
fi

# The merge base of HEAD and the base, in mb.
if [ -n "$cibase" ]; then
  cibase=${cibase#refs/heads/}
  cibase=${cibase#refs/remotes/}
  cibase=${cibase#origin/}
  bref=refs/remotes/origin/$cibase
  git rev-parse --verify --quiet "$bref^{commit}" > /dev/null || die "base ref origin/$cibase not found, so the base cannot be checked. Fetch full history: git fetch origin $cibase"
  mb=$(git merge-base "$bref" HEAD 2> /dev/null) || die "no merge base between origin/$cibase and HEAD (shallow clone?). Fetch full history: git fetch --unshallow"
else
  export GIT_TERMINAL_PROMPT=0
  sshc=${GIT_SSH_COMMAND:-}
  [ -n "$sshc" ] || sshc=$(git config --get core.sshCommand 2> /dev/null) || sshc=""
  [ -n "$sshc" ] || sshc=${GIT_SSH:-}
  [ -n "$sshc" ] || sshc=ssh
  export GIT_SSH_COMMAND="$sshc -o BatchMode=yes"
  lsout=$(git ls-remote -- origin HEAD < /dev/null 2> /dev/null) || die "cannot read the default branch of origin, so the base cannot be checked (offline, or no remote named origin). Check the network and git remote -v, then push again"
  nhead=$(printf '%s\n' "$lsout" | awk '$2 == "HEAD" { n++ } END { print n + 0 }')
  [ "$nhead" -le 1 ] || die "origin returned more than one default-branch line, so the base cannot be checked. Check the origin remote URL and its default branch"
  rsha=$(printf '%s\n' "$lsout" | awk '$2 == "HEAD" { print $1 }')
  if [ -z "$rsha" ]; then
    heads=$(git ls-remote --heads -- origin < /dev/null 2> /dev/null) || die "cannot read the branches of origin, so the base cannot be checked"
    if [ -z "$heads" ]; then
      echo "check-red-on-base: origin lists no branch (a first push): no base to compare with, nothing to check"
      exit 0
    fi
    die "origin lists branches but no default branch (HEAD), so the base cannot be checked. Set the default branch on the remote"
  fi
  case "$rsha" in
    *[!0-9a-f]*) die "origin default branch is not a commit id, so the base cannot be checked. Check the origin remote URL" ;;
  esac
  if ! git cat-file -e "$rsha^{commit}" 2> /dev/null; then
    git fetch -q --no-tags -- origin "$rsha" < /dev/null > /dev/null 2>&1 || die "the origin default-branch commit cannot be fetched, so the base cannot be checked. Run git fetch origin and push again"
    git cat-file -e "$rsha^{commit}" 2> /dev/null || die "the origin default-branch commit cannot be fetched, so the base cannot be checked. Run git fetch origin and push again"
  fi
  mb=$(git merge-base "$rsha" HEAD 2> /dev/null) || die "no common ancestor with the origin default branch, so the base cannot be checked. Rebase the branch on the default branch"
fi
[ -n "$mb" ] || die "no merge base, so the base cannot be checked"

fixed_since "$mb"

if [ -z "$fixed" ]; then
  echo "check-red-on-base: no fixed changelog fragment added since the base, nothing to check"
  exit 0
fi

# Test files added or changed in the range, on the allow-list.
allowed_test() {
  local p=$1
  case "$p" in
    '' | *[!A-Za-z0-9_./@+-]*) return 1 ;;
    /* | -* | ../* | */../* | */e2e/* | e2e/* | node_modules/* | */node_modules/*) return 1 ;;
  esac
  case "$stack" in
    ts)
      case "$p" in
        src/*.test.ts | src/*.test.tsx | src/*.spec.ts | src/*.spec.tsx | test/*.test.ts | test/*.test.tsx | test/*.spec.ts | test/*.spec.tsx | tests/*.test.ts | tests/*.test.tsx | tests/*.spec.ts | tests/*.spec.tsx) return 0 ;;
      esac
      ;;
    py)
      # The file name must itself be test_*.py or *_test.py (a loose glob would take latest_x.py), and a fixtures folder holds data, not tests.
      case "$p" in */fixture/* | */fixtures/*) return 1 ;; esac
      case "$p" in
        test/* | tests/* | src/tests/*)
          case "${p##*/}" in test_*.py | *_test.py) return 0 ;; esac
          ;;
      esac
      ;;
  esac
  return 1
}
files=()
changed=$(git diff --no-renames --name-only --diff-filter=AM -z "$mb" HEAD | tr '\0' '\n') || die "cannot list the files changed since the base"
while IFS= read -r f; do
  [ -n "$f" ] || continue
  allowed_test "$f" || continue
  mode=$(git ls-tree HEAD -- "$f" 2> /dev/null | awk '{ print $1 }')
  case "$mode" in 100644 | 100755) ;; *) continue ;; esac
  files+=("$f")
done << EOF
$changed
EOF
if [ "${#files[@]}" -eq 0 ]; then
  printf 'check-red-on-base: %s is a fix, and no test file was added or changed with it: a fix needs a test that fails without it. Add a test that asserts the fixed behaviour, or rename the fragment if this is not a bug fix.\n' "$fixed" >&2
  exit 1
fi

# The runner must exist before anything is built.
py=
case "$stack" in
  ts)
    [ -x node_modules/.bin/vitest ] || die "node_modules/.bin/vitest is missing, so the tests cannot run at the base. Run pnpm install"
    ;;
  py)
    select_project_python
    case "$py" in /*) ;; *) py=$top/$py ;; esac
    PATH=${py%/*}:$PATH python -m pytest --version > /dev/null 2>&1 || die "pytest is not installed in the project environment ($py), so the tests cannot run at the base. Install the dev requirements"
    ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-red-on-base.XXXXXX") || die "cannot create a temporary folder"
wt=$tmp/base
cleanup() {
  [ -z "${wt_made:-}" ] || git worktree remove --force "$wt" > /dev/null 2>&1
  [ -z "${wt_made:-}" ] || git worktree prune > /dev/null 2>&1
  rm -rf "$tmp"
}
trap cleanup EXIT
git worktree add --detach -q "$wt" "$mb" > "$tmp/wt.log" 2>&1 || die "cannot check out the base ${mb:0:12} into a temporary worktree: $(head -n 2 "$tmp/wt.log" | tr '\n' ' ')"
wt_made=1

for f in "${files[@]}"; do
  mkdir -p "$wt/$(dirname "$f")" || die "cannot make the folder of $f in the base worktree"
  rm -f "$wt/$f"
  git show "HEAD:$f" > "$wt/$f" 2> /dev/null || die "cannot read $f from HEAD"
done
if [ "$stack" = ts ]; then
  # A real folder in the temp tree, one link per project entry, and among the dot entries only an allow-list of .bin, .pnpm and .prisma (read-only); every other dot dir (.vite, .vite-temp, .tmp, .cache) is a place a tool writes to, so it is not linked: a tool that rewrites an entry rewrites a link in the temp tree, never the project's own node_modules.
  mkdir "$wt/node_modules" || die "cannot make node_modules in the base worktree"
  for e in "$top"/node_modules/* "$top"/node_modules/.[!.]*; do
    [ -e "$e" ] || [ -L "$e" ] || continue
    case "${e##*/}" in .bin | .pnpm | .prisma) ;; .*) continue ;; esac
    ln -s "$e" "$wt/node_modules/${e##*/}" || die "cannot link node_modules/${e##*/} into the base worktree"
  done
fi

printf 'check-red-on-base: %s fixes a bug; running %d test file(s) against the base %s\n' "$fixed" "${#files[@]}" "${mb:0:12}"
case "$stack" in
  ts) (cd "$wt" && PATH="$wt/node_modules/.bin:$PATH" "$top/node_modules/.bin/vitest" run --coverage.enabled=false "${files[@]}" < /dev/null > "$tmp/run.log" 2>&1) ;;
  py) (cd "$wt" && PATH=${py%/*}:$PATH PYTHONDONTWRITEBYTECODE=1 python -m pytest -q -p no:cacheprovider -o addopts= "${files[@]}" < /dev/null > "$tmp/run.log" 2>&1) ;;
esac
rc=$?

# Red counts only when the run log holds a real test-result line: vitest "Test Files ... N failed" or "Tests ... N failed", pytest "N failed" or "N error" with its time. A crash, a start failure or a broken config prints none, so it is exit 2.
sed 's/\x1b\[[0-9;]*m//g' "$tmp/run.log" > "$tmp/run.clean" 2> /dev/null || cp "$tmp/run.log" "$tmp/run.clean"
marker=0
case "$stack" in
  ts) grep -E -q '^[[:space:]]*(Test Files|Tests)[[:space:]]+.*[0-9]+ failed' "$tmp/run.clean" && marker=1 ;;
  py) grep -E -q '[0-9]+ (failed|errors?)\b.* in [0-9.]+s' "$tmp/run.clean" && marker=1 ;;
esac
red=0
case "$stack:$rc" in
  ts:0 | py:0) ;;
  ts:1 | py:1 | py:2)
    if [ "$marker" -ne 1 ]; then
      tail -n 15 "$tmp/run.log" >&2
      die "the test runner exited $rc but printed no test result (no failed-tests summary), so the base was not tested: a crash, a start failure or a broken config is not a red test. Run the tests locally and fix the runner error"
    fi
    red=1
    ;;
  *)
    tail -n 15 "$tmp/run.log" >&2
    die "the test runner ended with exit $rc and not with a test result, so the base was not tested. Run the tests locally and fix the runner error"
    ;;
esac
if [ "$red" -eq 1 ]; then
  echo "check-red-on-base: ok, at least one of ${#files[@]} test file(s) fails at the base, so the test sees the bug"
  exit 0
fi
printf 'check-red-on-base: every test file passes against the base source: %s\n' "${files[*]}" >&2
echo "check-red-on-base: a test that passes without the fix proves nothing. Make a test assert the fixed behaviour so it fails on the base, or rename the fragment if this is not a bug fix." >&2
exit 1
