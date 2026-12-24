# shellcheck shell=bash
# Shared helpers for the seeded gate scripts. Sourced by path next to the script, never run: a script that
# cannot read this file fails (exit 2), it never runs without it.
# Callers source it as: . "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "<name>: scripts/lib.sh is missing or unreadable" >&2; exit 2; }.
# The helpers that call die (select_project_python, require_real_venv, refuse_tracked_env) use the die below unless the caller defined its own first.
# No helper here reads a variable that skips a check, and none falls back to HEAD: an unresolved base returns non-zero.

# True in GitHub Actions, Azure Pipelines or any run that sets CI. GITHUB_ACTIONS and TF_BUILD count when
# non-empty, including the value false. CI counts unless it is empty, false or 0 (any case), so CI=no counts
# too. This is stricter than the old copies, which rejected some of these values.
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

# base_key [dir]: prints the base named in this repository's own git config: protostar.base, else the older
# templatecentral.base. Returns 1 when neither is set, 0 when one is (even to an unusable value). When both are set
# and differ it prints "!", which is never a branch name, so resolve_base refuses instead of choosing one.
# Will not catch: a person who sets a wrong but usable base in their own clone.
base_key() {
  local d=${1:-.} new old has_new=0 has_old=0
  new=$(git -C "$d" config --local --get protostar.base 2> /dev/null) && has_new=1
  old=$(git -C "$d" config --local --get templatecentral.base 2> /dev/null) && has_old=1
  case "$has_new$has_old" in
    00) return 1 ;;
    10) printf '%s\n' "$new" ;;
    01) printf '%s\n' "$old" ;;
    *) if [ "$new" = "$old" ]; then printf '%s\n' "$new"; else printf '!\n'; fi ;;
  esac
}

# Prints the base as origin/<branch>, trying in order: the git config key protostar.base or templatecentral.base (base_key; set in this
# repository's own config; it must name a remote-tracking ref of origin, as origin/<branch> or
# refs/remotes/origin/<branch>), origin/HEAD, origin/main, origin/master (never the branch's own upstream: a pushed
# feature branch would then be measured only against its last push). Returns 1 with no output when none exists: the caller fails or judges the whole
# content, never HEAD. A key that is set but is not an existing remote-tracking ref of origin returns 1 with a
# message on stderr and never falls through to the next candidate. A caller that needs a shorter list passes the
# candidates as arguments (the key still wins when it is set).
resolve_base() {
  local cand full cfg
  # The git config key wins with or without candidates, so every gate reads one base.
  if cfg=$(base_key); then
    case "$cfg" in
      '!') echo "git config protostar.base and the older templatecentral.base name different bases: unset the wrong one (git config --unset templatecentral.base)" >&2; return 1 ;;
      '' | -* | *..* | *[!A-Za-z0-9._/-]*) echo "protostar.base (or the older templatecentral.base) '$cfg' is not a plain branch name: set it to origin/<branch>" >&2; return 1 ;;
      origin/?*) cand=refs/remotes/$cfg ;;
      refs/remotes/origin/?*) cand=$cfg ;;
      *) echo "protostar.base (or the older templatecentral.base) '$cfg' is not a remote-tracking ref of origin: set it to origin/<branch>" >&2; return 1 ;;
    esac
    git rev-parse --verify --quiet "$cand^{commit}" > /dev/null 2>&1 || { echo "protostar.base (or the older templatecentral.base) '$cfg' does not exist here: fetch it (git fetch origin), or unset the key" >&2; return 1; }
    printf '%s\n' "${cand#refs/remotes/}"
    return 0
  fi
  [ "$#" -gt 0 ] || set -- refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master
  for cand in "$@"; do
    git rev-parse --verify --quiet "$cand^{commit}" > /dev/null 2>&1 || continue
    full=$(git rev-parse --symbolic-full-name "$cand" 2> /dev/null) || continue
    case "$full" in refs/remotes/origin/?*) printf '%s\n' "${full#refs/remotes/}"; return 0 ;; esac
  done
  return 1
}

# Returns 0 on a genuine first push (no base ref, no remote-tracking ref at all, no shallow clone, no
# upstream on any branch, no fetch or clone in FETCH_HEAD or the HEAD reflog, not CI), 1 when a base ref
# exists, 2 when a base may exist but is not here or git cannot say. It checks remote-tracking refs, not configured remotes:
# a remote that is configured but never fetched has no ref, so it can pass as a first push.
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

# One shared fix line for every gate that refuses because no base branch exists. The usual cause: the remote holds only a feature branch, so origin/main was never created and fetching it cannot work. Prints the line, never decides anything.
missing_base_fix() {
  printf '%s' "Fix: the remote has no base branch (origin/main), so this push has nothing to compare with, and git fetch cannot create it. Create main on the remote host from the branch already pushed (new branch main, set as default), run git fetch origin, then push again. A first push to an empty remote avoids this: git push -u origin HEAD:main. If the remote's default branch is not main, fetch it (git fetch origin) and name it as the base once: git config protostar.base origin/<branch>."
}

# Prints the message to stderr and exits 2. A caller that defines its own die before sourcing keeps it.
if ! declare -F die > /dev/null 2>&1; then
  die() { echo "${0##*/}: $1" >&2; exit 2; }
fi

# Dies unless $1 is a real virtual environment (pyvenv.cfg beside bin/, a regular-file bin/python, sys.prefix
# differing from sys.base_prefix); the caller already tests that bin/python is executable.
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

# adoption_bootstrap <merge-base-sha> [project-dir]: the one predicate for the first push of a harness ADOPTION branch and of a harness REFRESH branch (an older harness upgraded to a newer one).
# Prints the verified seeded entries ("sha256<TAB>path", project-relative) and returns 0 only when ALL hold; otherwise returns 1 and prints nothing on stdout.
#   Allow-list of grant conditions (anything else is no grant; every refusal that names a bootstrap attempt prints "adoption bootstrap: not granted: <reason>" on stderr):
#   1. HEAD .claude/harness.json and .claude/seeded-paths.txt are regular files (not links), and the manifest has exactly one "route" key; the version is read by manifest_version.
#   2. ADOPT: the merge base holds no .claude/harness.json and no scripts/gate-ratchet.sh anywhere in its tree (any case), and HEAD declares "route": "adopt".
#      REFRESH: the merge base holds .claude/harness.json (a regular file, one route and a readable version, x.y.z); HEAD declares route "scaffold" or "adopt", the same route the base records (a base whose route is doubled, malformed or of an unknown value is refused; a base with NO route key at all is a legacy harness and is accepted only when its version is older than TC_ROUTE_SINCE, in which case HEAD's scaffold or adopt route stands); HEAD's version is x.y.z and STRICTLY newer than the base's (numeric compare per part, so 9.10.0 is newer than 9.9.99); HEAD does not carry a "refresh": "partial" mark. Same, older, equal-looking or unreadable versions, a missing or unknown route and a changed route are refused.
#   3. Every entry of the HEAD manifest whose path the seeded-files rules exempt (scripts/<name>, .lefthook/, .claude/, and listed in .claude/seeded-paths.txt) is a regular file at HEAD whose blob sha256 equals the manifest hash.
# The seeded tree is read from HEAD blobs, never from the working tree, so what is judged is what is pushed. The manifest and the path list are the ones the plugin wrote at seed or refresh time; a project that rewrites a seeded file AND its manifest hash together is not caught here (the same limit as seeded-diff.sh). CI, which the label path governs, is the final gate.
# Will not catch: a base whose route key was removed in an earlier pushed commit (the base is committed history; that commit passed the gates itself, and the version condition limits it to a base older than TC_ROUTE_SINCE); a compromised shipped harness itself (the hashes prove a file is what the manifest says, not that the plugin shipped it clean); lockfile content attacks (check-supply-chain.sh judges the lockfile; the callers only stop COUNTING its lines); hostile local git config or reflog rewrites; NFC/NFD name tricks; anything CI's label path already governs.
# A base that has the harness and a HEAD manifest identical to the base's says nothing (an ordinary push); any other refusal prints its reason once.
adoption_bootstrap() {
  local mb=${1:-} dir=${2:-.} tree brn entries allow h p line mode type want have n=0 out="" base_has=0 hj bj hv bv hr br hmode
  git -C "$dir" rev-parse --verify --quiet "${mb}^{commit}" > /dev/null 2>&1 || return 1
  adoption_refuse() { printf 'adoption bootstrap: not granted: %s\n' "$1" >&2; return 1; }
  # The tree is captured first, then searched by a reader that consumes all of it: grep -q on a pipe exits at the first match, git then dies of SIGPIPE (141) and, under the callers' pipefail, a base that HAS the harness reads as having none.
  tree=$(git -C "$dir" ls-tree -r --name-only "$mb" 2> /dev/null) || { adoption_refuse "cannot read the merge base tree"; return 1; }
  if printf '%s\n' "$tree" | grep -Ei '(^|/)([.]claude/harness[.]json|scripts/gate-ratchet[.]sh)$' > /dev/null; then base_has=1; fi
  hmode=$(git -C "$dir" ls-tree HEAD -- .claude/harness.json 2> /dev/null | cut -c1-6)
  if [ "$base_has" = 1 ] && [ -z "$hmode" ]; then return 1; fi
  [ "$hmode" = 100644 ] || { adoption_refuse ".claude/harness.json is not a regular file at HEAD"; return 1; }
  hj=$(git -C "$dir" show HEAD:./.claude/harness.json 2> /dev/null | tr -d '\r')
  if [ "$base_has" = 1 ]; then
    bj=$(git -C "$dir" show "$mb:./.claude/harness.json" 2> /dev/null | tr -d '\r') || bj=''
    [ "$bj" != "$hj" ] || return 1
    [ "$(git -C "$dir" ls-tree "$mb" -- .claude/harness.json 2> /dev/null | cut -c1-6)" = 100644 ] && [ -n "$bj" ] || { adoption_refuse "the merge base holds a harness but no readable regular .claude/harness.json to compare versions with"; return 1; }
  fi
  [ "$(git -C "$dir" ls-tree HEAD -- .claude/seeded-paths.txt 2> /dev/null | cut -c1-6)" = 100644 ] || { adoption_refuse ".claude/seeded-paths.txt is not a regular file at HEAD"; return 1; }
  hr=$(manifest_field "$hj" route) || { adoption_refuse ".claude/harness.json must hold exactly one \"route\" key with a plain string value"; return 1; }
  if [ "$base_has" = 0 ]; then
    [ "$hr" = adopt ] || { adoption_refuse ".claude/harness.json does not declare the adopt route"; return 1; }
  else
    case "$hr" in scaffold | adopt) ;; *) adoption_refuse ".claude/harness.json declares route '$hr', not scaffold or adopt"; return 1 ;; esac
    hv=$(manifest_version "$hj") || { adoption_refuse ".claude/harness.json $hv"; return 1; }
    bv=$(manifest_version "$bj") || { adoption_refuse "the merge base .claude/harness.json $bv"; return 1; }
    brn=$(manifest_key_count "$bj" route)
    if [ "$brn" = 0 ]; then
      # LEGACY base: a harness seeded before the manifest carried a route key. Only the absence of the key counts, and only on a base older than TC_ROUTE_SINCE; HEAD's route (scaffold or adopt, checked above) is then accepted.
      version_newer "$TC_ROUTE_SINCE" "$bv" || { adoption_refuse "the merge base .claude/harness.json has no \"route\" key but its version '$bv' is not older than $TC_ROUTE_SINCE, the first version that records one"; return 1; }
    else
      br=$(manifest_field "$bj" route) || { adoption_refuse "the merge base .claude/harness.json does not hold exactly one readable \"route\" key, so the route cannot be compared"; return 1; }
      if [ "$br" != "$hr" ]; then adoption_refuse "the route changed from '$br' at the merge base to '$hr'; a refresh keeps the route"; return 1; fi
    fi
    printf '%s\n' "$hj" | grep -E '^ *"refresh": *"partial",?$' > /dev/null && { adoption_refuse ".claude/harness.json marks a partial refresh"; return 1; }
    version_newer "$hv" "$bv" || { adoption_refuse "harness version '$hv' is not strictly newer than '$bv' at the merge base (x.y.z numbers only)"; return 1; }
  fi
  entries=$(printf '%s\n' "$hj" | sed -n 's/^ *"[^"]*": { "origin_hash": "\([0-9a-f]*\)", "path": "\([^"]*\)" },\{0,1\}$/\1 \2/p')
  [ -n "$entries" ] || { adoption_refuse "the manifest lists no seeded file"; return 1; }
  allow=$'\n'$(git -C "$dir" show HEAD:./.claude/seeded-paths.txt 2> /dev/null | tr -d '\r')$'\n'
  # read -r h p trims leading and trailing spaces of a path; a trimmed path then fails the hash match (fails closed).
  while IFS=' ' read -r h p; do
    case "$p" in
      *[[:cntrl:]]*) adoption_refuse "a manifest path holds a control character"; return 1 ;;
    esac
    case "$p" in
      /* | *..* | "" | scripts/*/*) continue ;;
      scripts/* | .lefthook/* | .claude/*) ;;
      *) continue ;;
    esac
    case "$allow" in *$'\n'"$p"$'\n'*) ;; *) continue ;; esac
    line=$(git -C "$dir" ls-tree HEAD -- "$p" 2> /dev/null)
    mode=${line%% *}
    type=${line#* }; type=${type%% *}
    if [ "$type" != blob ] || { [ "$mode" != 100644 ] && [ "$mode" != 100755 ]; }; then adoption_refuse "$p is not a regular file at HEAD"; return 1; fi
    want=$h
    if command -v shasum > /dev/null 2>&1; then
      have=$(git -C "$dir" cat-file blob "HEAD:./$p" 2> /dev/null | shasum -a 256 | cut -d' ' -f1)
    else
      have=$(git -C "$dir" cat-file blob "HEAD:./$p" 2> /dev/null | sha256sum | cut -d' ' -f1)
    fi
    [ "$have" = "$want" ] || { adoption_refuse "$p differs from its seeded hash"; return 1; }
    out="$out$want"$'\t'"$p"$'\n'
    n=$((n + 1))
  done <<ADOPT_ENTRIES
$entries
ADOPT_ENTRIES
  [ "$n" -gt 0 ] || { adoption_refuse "no exempt seeded path is listed"; return 1; }
  printf '%s' "$out"
}

# manifest_field <json-text> <key>: prints the plain string value of the top-level "key" line and returns 0 only when the key occurs exactly once anywhere in the text (any value shape, so a second key cannot hide) and that one is a line of its own, not nested inside another object or array, with a plain string value. Depth is counted from the brackets outside strings; a bare key line with no outer braces still reads. Will not catch: text that is not valid JSON in other ways.
manifest_field() {
  local n
  n=$(printf '%s\n' "$1" | tr -d '\n' | grep -o "\"$2\"[[:space:]]*:" | wc -l | tr -d ' ')
  [ "$n" = 1 ] || return 1
  local v
  v=$(printf '%s\n' "$1" | awk '{ if (depth < 2) print; s = $0; gsub(/\\./, "", s); gsub(/"[^"]*"/, "", s); depth += gsub(/[{[]/, "", s); depth -= gsub(/[]}]/, "", s) }' | sed -n "s/^ *\"$2\": \"\([^\"]*\)\",\{0,1\}\$/\1/p") || return 1
  v=${v%%$'\n'*}
  [ -n "$v" ] || return 1
  printf '%s\n' "$v"
}

# manifest_key_count <json-text> <key>: prints how many times "key": occurs anywhere in the text (any value shape, so a second key cannot hide).
manifest_key_count() {
  printf '%s\n' "$1" | tr -d '\n' | grep -o "\"$2\"[[:space:]]*:" | wc -l | tr -d ' '
}

# manifest_version <manifest-text>: prints the harness version. Readable in three forms only: one protostar_version key, one templatecentral_version key (older projects), or one of each with the same value. Anything else prints the cause instead and returns 1, so neither name can hide the other.
manifest_version() {
  local n o v='' w
  n=$(manifest_key_count "$1" protostar_version)
  o=$(manifest_key_count "$1" templatecentral_version)
  if [ "$n" -gt 1 ] || [ "$o" -gt 1 ]; then echo "holds a version key twice (protostar_version: $n, templatecentral_version: $o)"; return 1; fi
  if [ "$n$o" = 00 ]; then echo "holds neither a protostar_version nor a templatecentral_version key"; return 1; fi
  if [ "$n" = 1 ]; then v=$(manifest_field "$1" protostar_version) || { echo "holds a protostar_version that is not a plain string"; return 1; }; fi
  if [ "$o" = 1 ]; then
    w=$(manifest_field "$1" templatecentral_version) || { echo "holds a templatecentral_version that is not a plain string"; return 1; }
    if [ "$n" = 1 ] && [ "$v" != "$w" ]; then echo "holds protostar_version '$v' and templatecentral_version '$w', which differ"; return 1; fi
    v=$w
  fi
  printf '%s\n' "$v"
}

# TC_ROUTE_SINCE: the first plugin version whose manifest records a "route" key (written by the harness-refresh manifest step, PR 199, merged after 7.2.2, so first released in 8.0.0). Every released version before it seeds no route key.
TC_ROUTE_SINCE=8.0.0

# version_newer <new> <old>: returns 0 only when both are x.y.z (digits, at most 6 each) and new is greater than old, compared number by number.
version_newer() {
  local a=$1 b=$2 i x y
  [[ "$a" =~ ^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$ ]] && [[ "$b" =~ ^[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}$ ]] || return 1
  for i in 1 2 3; do
    x=$(printf '%s' "$a" | cut -d. -f$i); y=$(printf '%s' "$b" | cut -d. -f$i)
    if [ $((10#$x)) -gt $((10#$y)) ]; then return 0; fi
    if [ $((10#$x)) -lt $((10#$y)) ]; then return 1; fi
  done
  return 1
}

# py_pythonpath: the folders of [tool.pytest.ini_options] pythonpath in pyproject.toml, as absolute paths joined with ":". Prints nothing when the project declares none. pytest reads the same key itself; the scripts also export it as PYTHONPATH so the tests, the coverage run and the pytest versions below 7 all resolve imports the same way, whatever folder the script runs from. Exit 1 with a message when an entry is not a plain relative folder (absolute path, "..", symlink); an entry that is not a folder yet is skipped, as pytest does.
# Will not catch: a pythonpath key that is not a plain string or array of plain strings on its own lines, a comment inside the array that holds a quote, or a setting kept in pytest.ini, tox.ini or setup.cfg (set it in pyproject.toml).
py_pythonpath() {
  [ -f pyproject.toml ] || return 0
  local entries e out=
  entries=$(awk '
    /^[ \t]*\[/ && !inarr { insec = ($0 ~ /^\[tool\.pytest\.ini_options\][ \t]*(#.*)?$/) ? 1 : 0; next }
    insec && !inarr && /^pythonpath[ \t]*=/ { inarr = 1; sub(/^pythonpath[ \t]*=[ \t]*/, "") }
    inarr {
      line = $0; sub(/[ \t]#.*$/, "", line)
      buf = buf " " line
      if (buf ~ /^[ \t]*\[/) { if (buf ~ /\]/) { inarr = 0; done = 1 } } else { inarr = 0; done = 1 }
    }
    done { exit }
    END {
      while (match(buf, /"[^"]*"|'"'"'[^'"'"']*'"'"'/)) { print substr(buf, RSTART + 1, RLENGTH - 2); buf = substr(buf, RSTART + RLENGTH) }
    }
  ' pyproject.toml) || return 1
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    case "$e" in
      /* | .. | ../* | */.. | */../* | -* | *:*) echo "pythonpath entry '$e' in pyproject.toml must be a relative folder inside the project, without '..' or ':'" >&2; return 1 ;;
    esac
    if [ -L "$e" ]; then echo "pythonpath entry '$e' in pyproject.toml is a symlink; use a real folder of the project" >&2; return 1; fi
    [ -d "$e" ] || continue
    out="$out${out:+:}$PWD/${e#./}"
  done < <(printf '%s\n' "$entries")
  printf '%s\n' "$out"
}

# tc_root_seeded_name <path>: returns 0 for the closed list of root-level files the plugin seeds outside scripts/, .lefthook/ and .claude/ (the names tc-copy.sh records), plus the path list itself. seeded-paths.txt never lists these, so a manifest row for any other name is not a harness file.
tc_root_seeded_name() {
  case "$1" in
    lefthook.yml | .gitleaks.toml | .github/workflows/ci.yml | azure-pipelines/protostar-gates.yml | azure-pipelines/protostar-code-gates.yml | azure-pipelines/protostar-test-gates.yml | azure-pipelines/templatecentral-gates.yml | azure-pipelines/templatecentral-code-gates.yml | azure-pipelines/templatecentral-test-gates.yml | azure-pipelines.yml | docs/harness.md | docs/adr/0001-test-each-behaviour-once.md | .github/dependabot.yml | AGENTS.md | CLAUDE.md | vitest.config.ts | vitest.config.mts | vite.config.ts | .claude/seeded-paths.txt) return 0 ;;
  esac
  return 1
}

# adoption_manifest_entries <project-dir>: prints "sha256 path" for every HEAD manifest row that the harness verifiably owns: the path is plain and relative, it is under .claude/ (never .claude/.harness-base/ or harness.json; no listing needed, since not every seeded hook is listed), or it is listed in .claude/seeded-paths.txt (under scripts/ one level deep or .lefthook/), or it is one of the named root files (tc_root_seeded_name), and in every case it is a regular file at HEAD whose blob hashes to the row. Any other row is left out, so whatever it points at is counted. Call it only after adoption_bootstrap granted. It returns 1 when the manifest or the path list cannot be read.
adoption_manifest_entries() {
  local dir=${1:-.} hj allow h p line mode type have ok
  hj=$(git -C "$dir" show HEAD:./.claude/harness.json 2> /dev/null) || return 1
  allow=$(git -C "$dir" show HEAD:./.claude/seeded-paths.txt 2> /dev/null) || return 1
  hj=$(printf '%s\n' "$hj" | tr -d '\r')
  allow=$'\n'$(printf '%s\n' "$allow" | tr -d '\r')$'\n'
  while IFS=' ' read -r h p; do
    case "$p" in /* | *..* | ./* | */./* | *//* | */ | */. | "") continue ;; esac
    ok=0
    case "$p" in
      scripts/*/*) ;;
      .claude/.harness-base/* | .claude/harness.json) ;;
      .claude/*) ok=1 ;;
      scripts/* | .lefthook/*) case "$allow" in *$'\n'"$p"$'\n'*) ok=1 ;; esac ;;
    esac
    if [ "$ok" = 0 ] && tc_root_seeded_name "$p"; then ok=1; fi
    [ "$ok" = 1 ] || continue
    line=$(git -C "$dir" ls-tree HEAD -- "$p" 2> /dev/null)
    mode=${line%% *}
    type=${line#* }; type=${type%% *}
    [ "$type" = blob ] || continue
    [ "$mode" = 100644 ] || [ "$mode" = 100755 ] || continue
    if command -v shasum > /dev/null 2>&1; then
      have=$(git -C "$dir" cat-file blob "HEAD:./$p" 2> /dev/null | shasum -a 256 | cut -d' ' -f1)
    else
      have=$(git -C "$dir" cat-file blob "HEAD:./$p" 2> /dev/null | sha256sum | cut -d' ' -f1)
    fi
    [ -n "$have" ] && [ "$have" = "$h" ] || continue
    printf '%s %s\n' "$h" "$p"
  done <<ROWS
$(printf '%s\n' "$hj" | sed -n 's/^ *"[^"]*": { "origin_hash": "\([0-9a-f]*\)", "path": "\([^"]*\)" },\{0,1\}$/\1 \2/p')
ROWS
}

# BASELINE_GATES: the only list of gates the baseline holds. gate-baseline.sh records these and the ratchet accepts these, so a new gate is added here and nowhere else.
BASELINE_GATES="lint types workflows dockerfile docs duplicate-tests exclude-reasons deadcode test-budget route-logging py-sonar duplication bundle-size licences comments"

# bundle_key <project root>: the file column of the bundle-size baseline entry. gate-baseline.sh records it and check-bundle-size.sh looks it up, so both take it from here. An absolute BUNDLE_DIR inside the project becomes relative, so the committed entry holds on every machine.
bundle_key() {
  local k=${BUNDLE_DIR:-.} r d
  case "$k" in
    /*)
      if r=$(cd -P -- "$1" 2> /dev/null && pwd -P) && d=$(cd -P -- "$k" 2> /dev/null && pwd -P); then
        case "$d" in "$r") k=. ;; "$r"/*) k=${d#"$r"/} ;; esac
      fi ;;
  esac
  k=${k#./}; k=${k%/}
  printf '%s\n' "${k:-.}"
}

# The two accepted first lines of gate-baseline.txt: the current one and the one older projects hold.
BASELINE_HEADER='# protostar gate baseline v3'
BASELINE_HEADER_OLD='# templatecentral gate baseline v3'
baseline_header_ok() { [ "$1" = "$BASELINE_HEADER" ] || [ "$1" = "$BASELINE_HEADER_OLD" ]; }

# baseline_rows_bad: reads the rows of a gate-baseline.txt (the header line already removed) on stdin and prints the first refusal, or nothing when every row is "gate TAB file TAB count" of a gate in BASELINE_GATES (a test-budget row adds TAB source count) with a positive whole count.
baseline_rows_bad() {
  LC_ALL=C awk -F'\t' -v gates="$BASELINE_GATES" '
    BEGIN { n = split(gates, a, " "); for (i = 1; i <= n; i++) ok[a[i]] = 1 }
    $0 == "" { print "empty row"; exit }
    !($1 in ok) { print "unknown gate " $1; exit }
    NF != 3 && !(NF == 4 && $1 == "test-budget") { print "bad row shape"; exit }
    $3 !~ /^[1-9][0-9]*$/ { print "bad count"; exit }'
}

# build_stamp_key: one hash over the path and content of every tracked and unignored file; an ignored file, a dependency or a tool upgrade does not change it. It fails (non-zero, no output) when git cannot list or hash them, so a caller treats that as a stale build.
build_stamp_key() {
  local list
  list=$(git ls-files -z -c -o --exclude-standard --deduplicate 2> /dev/null | tr '\0' '\n') || return 1
  [ -n "$list" ] || return 1
  { printf '%s\n' "$list"; printf '%s\n' "$list" | git hash-object --stdin-paths; } 2> /dev/null | git hash-object --stdin 2> /dev/null
}

# build_stamp_write: records the sources the build output was made from, inside the git folder so no tracked file changes. Returns 1 when it cannot, which only means the next gate builds again.
build_stamp_write() {
  local key gd
  key=$(build_stamp_key) || return 1
  [ -n "$key" ] || return 1
  gd=$(git rev-parse --git-dir 2> /dev/null) || return 1
  printf '%s\n' "$key" > "$gd/tc-build-stamp" 2> /dev/null
}

# build_stamp_fresh <output folder>: true only when the folder holds a file and the stamp equals the key of the sources as they are now. A missing stamp, an empty folder, an edited, added or removed file, or a failed hash all return 1, so the caller builds.
build_stamp_fresh() {
  local key gd stamp
  [ -n "$(find "$1" -type f -print -quit 2> /dev/null)" ] || return 1
  key=$(build_stamp_key) || return 1
  [ -n "$key" ] || return 1
  gd=$(git rev-parse --git-dir 2> /dev/null) || return 1
  [ -f "$gd/tc-build-stamp" ] && [ ! -L "$gd/tc-build-stamp" ] || return 1
  stamp=$(cat "$gd/tc-build-stamp" 2> /dev/null) || return 1
  [ "$stamp" = "$key" ]
}

# ts_no_tests [dir]: succeeds only for a TS project that has no tests yet: a package.json with no test:ci script, no vitest or jest dependency and no test file (*.test.* or *.spec.* with a js or ts extension, node_modules and .git skipped). tc-copy.sh adopt, harness-live.sh and the pre-push verify all read this one rule: adoption adds no test:ci for such a project, so the first push skips the tests and the coverage check instead of stopping with Missing script. A project with a test:ci script, a runner or a test file is not matched; a missing node or an unreadable package.json fails closed (returns 1, the tests run as before).
ts_no_tests() {
  command -v node > /dev/null 2>&1 || return 1
  node -e '
    const fs = require("fs"), path = require("path");
    const dir = process.argv[1];
    let pkg;
    try { pkg = JSON.parse(fs.readFileSync(path.join(dir, "package.json"), "utf8").replace(/^﻿/, "")); } catch (e) { process.exit(1); }
    if (!pkg || typeof pkg !== "object" || Array.isArray(pkg)) process.exit(1);
    if (pkg.scripts && pkg.scripts["test:ci"] !== undefined) process.exit(1);
    for (const k of ["dependencies", "devDependencies", "optionalDependencies"]) { const d = pkg[k] || {}; if (d.vitest || d.jest) process.exit(1); }
    const walk = (d) => fs.readdirSync(d, { withFileTypes: true }).some((e) => {
      if (e.isDirectory()) return !["node_modules", ".git"].includes(e.name) && walk(path.join(d, e.name));
      return /\.(test|spec)\.[cm]?[jt]sx?$/.test(e.name);
    });
    try { process.exit(walk(dir) ? 1 : 0); } catch (e) { process.exit(1); }
  ' "${1:-.}"
}

# jscpd_roots <project dir>: fills the array JSCPD_ROOTS with the folders jscpd must scan, and returns 0. A project with a src/ folder gets none: the .jscpd.json path (src) applies and jscpd runs with the arguments it always had. Without src/, a project that was not made from the stack template gets each folder of its allow-list that exists as a real folder (a link is skipped). TypeScript (a package.json at the root; create-next-app without --src-dir keeps app/ at the root): app pages components lib. Python (no package.json; a FastAPI project adopted with a root app/): app only; a Python package folder named by pyproject is not scanned, so move such code under src or app. None of them: prints why on stderr and returns 1, so the gate fails with a clear message and never scans nothing.
jscpd_roots() {
  local d=${1:-.} r list="app pages components lib"
  JSCPD_ROOTS=()
  if [ -d "$d/src" ] && [ ! -L "$d/src" ]; then return 0; fi
  [ -f "$d/package.json" ] || list="app"
  for r in $list; do
    if [ -d "$d/$r" ] && [ ! -L "$d/$r" ]; then JSCPD_ROOTS+=("$r"); fi
  done
  [ "${#JSCPD_ROOTS[@]}" -gt 0 ] && return 0
  echo "no source folder to check for duplication: the project has none of src, ${list// /, }, so jscpd would measure nothing; keep the code in one of them" >&2
  return 1
}

# count_in <file> <extended pattern>: prints how many lines of the file match (case-insensitive); stops the run (die) when the file cannot be read. Uses the caller's $tmp folder for the error text.
count_in() {
  local n
  # shellcheck disable=SC2154 # $tmp is the caller's folder
  n=$(grep -a -i -E -c -e "$2" -- "$1" 2> "$tmp/err.txt")
  if [ $? -gt 1 ]; then die "cannot read $1: $(head -n 1 "$tmp/err.txt")"; fi
  echo "$n"
}

# need_helper <path> [missing-hint]: a helper script must be a regular file with content: a link can point anywhere and an empty reader judges nothing. Stops the run (die) otherwise; the hint is appended to the missing-file message.
need_helper() {
  [ ! -L "$1" ] || die "$1 is a symlink; restore the file itself"
  [ -f "$1" ] || die "$1 is missing${2:+, $2}"
  grep '[^[:space:]]' "$1" > /dev/null || die "$1 holds no content or cannot be read"
}
# need_py_helper <path>: need_helper for the Python dependency reader, whose absence means a Python project cannot be read.
need_py_helper() {
  need_helper "$1" "but a pyproject.toml or requirements.txt was found and needs it to read the Python dependencies. Remove pyproject.toml or requirements.txt if it is stray, or restore $1 from the scaffold."
}

# ensure_hadolint: puts the pinned hadolint first on PATH unless one is already installed. The one copy of the pin: ci-gates.sh dockerfile and gate-baseline.sh both call it, so a baseline records what the gate checks. TC_TOOL_CACHE only holds the download; the checksum is checked on every run and a file that fails it is downloaded again. Returns 1 with the reason in HL_ERR when it cannot (unsupported platform, no temp dir, no checksum tool, failed download, checksum mismatch); nothing unverified is ever put on PATH.
# Bump the version and every SHA256 together, from the release's checksums.sha256.
# shellcheck disable=SC2034 # HL_ERR is read by the callers (ci-gates.sh, gate-baseline.sh)
ensure_hadolint() {
  local HADOLINT_VERSION="2.15.1" _hl_nosum hl_asset hl_sha hl_tmp hl_file hl_got
  HL_ERR=""
  if command -v hadolint > /dev/null 2>&1; then return 0; fi
  case "$(uname -s)/$(uname -m)" in
    Linux/x86_64) hl_asset=hadolint-linux-x86_64; hl_sha=c7187db94eeeeca956519a6af171adc31453941a1e777961f6e680f697c8c507 ;;
    Linux/aarch64 | Linux/arm64) hl_asset=hadolint-linux-arm64; hl_sha=f6198ef8090f404dbb771abfee086eb8c48ac177f30da7fd3510aca35b344b5d ;;
    Darwin/x86_64) hl_asset=hadolint-macos-x86_64; hl_sha=ffe9bb18b23d5ed1eae50237aecdbb523d016e96da0bd4e7aa432040acfc3fde ;;
    Darwin/arm64) hl_asset=hadolint-macos-arm64; hl_sha=5c09f3213f8e40406abe048233d985eebef336d4a6a20021be47fadb6cf480a2 ;;
    *) HL_ERR="hadolint is not installed and no pinned download exists for $(uname -s) $(uname -m) (Linux and macOS, x86_64 and arm64, only). Install hadolint ${HADOLINT_VERSION} on the runner and run again."; return 1 ;;
  esac
  hl_tmp=$(mktemp -d "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/hadolint.XXXXXX") || { HL_ERR="cannot create a temp dir for hadolint"; return 1; }
  if [ -z "$hl_tmp" ] || [ ! -d "$hl_tmp" ]; then HL_ERR="cannot create a temp dir for hadolint"; return 1; fi
  hl_file="$hl_tmp/hadolint"
  if [ -n "${TC_TOOL_CACHE:-}" ] && mkdir -p "$TC_TOOL_CACHE" 2> /dev/null; then hl_file="$TC_TOOL_CACHE/hadolint-${HADOLINT_VERSION}-${hl_asset}"; fi
  _hl_nosum="neither sha256sum nor shasum is on this runner, so the hadolint download cannot be verified. Install one, or install hadolint ${HADOLINT_VERSION} on the runner."
  if [ ! -f "$hl_file" ] || [ "$(_hl_sum "$hl_file")" != "$hl_sha" ]; then
    rm -f "$hl_file"
    curl -fsSL --connect-timeout 15 --max-time 120 -o "$hl_file" "https://github.com/hadolint/hadolint/releases/download/v${HADOLINT_VERSION}/${hl_asset}" || { _hl_fail "$hl_tmp" "hadolint download failed"; return 1; }
  fi
  hl_got=$(_hl_sum "$hl_file") || { _hl_fail "$hl_tmp" "$_hl_nosum"; return 1; }
  [ "$hl_got" = "$hl_sha" ] || { _hl_fail "$hl_tmp" "hadolint checksum mismatch for ${hl_asset}: expected ${hl_sha}, got ${hl_got:-nothing}. The download was not run."; return 1; }
  { [ "$hl_file" = "$hl_tmp/hadolint" ] || cp "$hl_file" "$hl_tmp/hadolint"; } || { _hl_fail "$hl_tmp" "cannot copy the verified hadolint into $hl_tmp"; return 1; }
  chmod +x "$hl_tmp/hadolint" || { _hl_fail "$hl_tmp" "cannot make the verified hadolint executable"; return 1; }
  PATH="$hl_tmp:$PATH"
}
# _hl_fail <tmp-dir> <message>: records the reason and removes the temp dir of a failed fetch.
# shellcheck disable=SC2034 # HL_ERR is read by the callers
_hl_fail() { HL_ERR=$2; rm -rf "$1"; }
_hl_sum() {
  if command -v sha256sum > /dev/null 2>&1; then sha256sum "$1" | awk '{ print $1 }'
  elif command -v shasum > /dev/null 2>&1; then shasum -a 256 "$1" | awk '{ print $1 }'
  else return 1; fi
}

# moved_in <filter> <git diff argument>...: prints, one per line, each file renamed into its path from a path the gate does not judge. <filter> is the gate's function that keeps, from a path list on stdin, the paths it judges. Exit 2: git, mktemp or the filter failed.
moved_in() {
  local filter=$1 list a b kept rc=0
  shift
  list=$(mktemp "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/moved.XXXXXX") || return 2
  git diff -M -z --name-status --diff-filter=R "$@" > "$list" || { rm -f "$list"; return 2; }
  while IFS= read -r -d '' _ && IFS= read -r -d '' a && IFS= read -r -d '' b; do
    kept=$(printf '%s\n' "$a" | "$filter") || { rc=2; break; }
    [ -n "$kept" ] || printf '%s\n' "$b"
  done < "$list"
  rm -f "$list"
  return "$rc"
}

# tc_lib_loaded: a sentinel the callers test right after sourcing. An emptied or truncated lib.sh still sources without error, so the callers check for this function and exit 2 when it is missing.
tc_lib_loaded() { :; }
