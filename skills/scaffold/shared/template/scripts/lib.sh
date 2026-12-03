# shellcheck shell=bash
# Shared helpers for the seeded gate scripts. Sourced by path next to the script, never run: a script that cannot read this file fails (exit 2), it never runs without it.
# Callers source it as: . "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "<name>: scripts/lib.sh is missing or unreadable" >&2; exit 2; }. Callers define die and, for the base helpers, set -u. No helper here reads a variable that skips a check, and none falls back to HEAD: an unresolved base returns non-zero.

# True in GitHub Actions, Azure Pipelines or any run that sets CI. The strictest of the old copies: GITHUB_ACTIONS and TF_BUILD count when set to anything, CI counts unless it is empty, false or 0 (any case). The same three variables as before; the only values that read as not-CI are the ones the old copies already accepted, except that no is now CI too (stricter).
in_ci() {
  [ -z "${GITHUB_ACTIONS:-}" ] || return 0
  [ -z "${TF_BUILD:-}" ] || return 0
  case "$(printf '%s' "${CI:-}" | tr '[:upper:]' '[:lower:]')" in '' | false | 0) return 1 ;; esac
  return 0
}

# Names the remote-tracking ref of origin/<branch>, so a local branch or tag called origin/main is never taken for it.
full_ref() {
  case "$1" in
    origin/?*) printf 'refs/remotes/%s\n' "$1" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# Prints the base as origin/<branch>: origin/main, else origin/master, else origin/HEAD, else the upstream when it is a remote-tracking ref of origin. The widest base comes first, so a diff is never narrower than the default branch's. Returns 1 with no output when none exists: the caller fails or judges the whole content, never HEAD.
resolve_base() {
  local cand full
  for cand in refs/remotes/origin/main refs/remotes/origin/master refs/remotes/origin/HEAD '@{upstream}'; do
    git rev-parse --verify --quiet "$cand^{commit}" > /dev/null 2>&1 || continue
    full=$(git rev-parse --symbolic-full-name "$cand" 2> /dev/null) || continue
    case "$full" in refs/remotes/origin/?*) printf '%s\n' "${full#refs/remotes/}"; return 0 ;; esac
  done
  return 1
}

# Returns 0 on a genuine first push (no base ref, no remote-tracking ref at all, no shallow clone, no upstream on any branch, no fetch or clone in FETCH_HEAD or the HEAD reflog, not CI), 1 when a base ref exists, 2 when a base may exist but is not here or git cannot say.
first_push() {
  local cand remotes shallow_file cur fh msgs rc
  git rev-parse --git-dir > /dev/null 2>&1 || return 2
  git rev-parse --verify --quiet 'HEAD^{commit}' > /dev/null 2>&1 || return 2
  for cand in '@{upstream}' refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
    if git rev-parse --verify --quiet "$cand^{commit}" > /dev/null 2>&1; then return 1; fi
  done
  # first_push is stricter than in_ci: any non-empty CI other than false, even 0, rules a first push out.
  if [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${TF_BUILD:-}" ] || { [ -n "${CI:-}" ] && [ "${CI:-}" != false ]; }; then return 2; fi
  remotes=$(git for-each-ref --count=1 --format='%(refname)' refs/remotes) || return 2
  [ -z "$remotes" ] || return 2
  shallow_file=$(git rev-parse --git-path shallow) || return 2
  [ ! -e "$shallow_file" ] || return 2
  rc=0
  cur=$(git symbolic-ref -q HEAD 2> /dev/null) || rc=$?
  { [ "$rc" -eq 0 ] && [ -n "$cur" ]; } || return 2
  rc=0
  git config --get-regexp '^branch[.].*[.]merge$' > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 1 ] || return 2
  fh=$(git rev-parse --git-path FETCH_HEAD) || return 2
  [ ! -s "$fh" ] || return 2
  msgs=$(git reflog show --format=%gs HEAD) || return 2
  case "
$msgs" in
    *"
clone"* | *"
pull"* | *"
fetch"* | *"
merge origin"*) return 2 ;;
  esac
  return 0
}

# Dies unless $1 is a real virtual environment (pyvenv.cfg beside bin/, a regular-file bin/python, sys.prefix differing from sys.base_prefix); the caller already tests that bin/python is executable.
require_real_venv() {
  local dir=$1 p=$1/bin/python
  if [ ! -f "$p" ]; then die "'$p' is not a regular file, so '$dir' is not a usable Python environment. Recreate it: uv venv && uv pip install --require-hashes -r requirements.txt"; fi
  if [ ! -f "$dir/pyvenv.cfg" ]; then die "'$dir' has no pyvenv.cfg, so it is not a real virtual environment and its python is not trusted. Recreate it: uv venv && uv pip install --require-hashes -r requirements.txt"; fi
  if ! "$p" -I -c 'import sys; sys.exit(0 if sys.prefix != sys.base_prefix else 1)' > /dev/null 2>&1; then die "'$p' does not run as a virtual environment interpreter (sys.prefix equals sys.base_prefix, or it failed to start). Recreate it: uv venv && uv pip install --require-hashes -r requirements.txt"; fi
}

# Refuses a Python environment that git tracks: a committed .venv can carry .pth files or fake package metadata that run or lie inside the gate.
refuse_tracked_env() {
  local d tracked
  for d in .venv "${VIRTUAL_ENV:-}"; do
    if [ -z "$d" ]; then continue; fi
    tracked=$(git ls-files -- "$d" 2> /dev/null) || tracked=''
    tracked=${tracked%%$'\n'*}
    if [ -n "$tracked" ]; then die "the Python environment '$d' is tracked by git ($tracked is committed). Remove it from git (git rm -r --cached $d) and add it to .gitignore; a committed environment cannot be trusted."; fi
  done
}

# Sets the caller's py to the project Python (VIRTUAL_ENV, else .venv) and dies unless it is a real, untracked environment.
select_project_python() {
  local env
  if [ -n "${VIRTUAL_ENV:-}" ] && [ -x "$VIRTUAL_ENV/bin/python" ]; then
    env=$VIRTUAL_ENV
  elif [ -x .venv/bin/python ]; then
    env=.venv
  else
    die "no project Python environment (VIRTUAL_ENV or .venv). Create the environment and install first: uv venv && uv pip install --require-hashes -r requirements.txt"
  fi
  refuse_tracked_env
  require_real_venv "$env"
  # shellcheck disable=SC2034 # read by the caller
  py=$env/bin/python
}
