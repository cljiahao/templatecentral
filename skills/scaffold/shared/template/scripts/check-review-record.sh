#!/usr/bin/env bash
# Review gate: passes only when .claude/review/<HEAD sha>.record holds a pass verdict for this exact diff.
# Offline: reads git and one local file, calls no model and no network. Exit 0 pass, 1 gate failure, 2 environment error.
# Fails closed: no merge base, empty diff, base equal to HEAD, dirty tree, or any bad record is a failure.
# --emit and --print-diff exit 3 when there is nothing to review, so record-review.sh --prepare can say so; the gate itself still exits 1.
# Skips only on GITHUB_ACTIONS=true or TF_BUILD=True, because records are local and gitignored and CI cannot hold one.
# A bare CI=1 or GITHUB_ACTIONS=false does not skip. Anyone can set these by hand: the skip is not a security boundary.
# Limit: only the record for HEAD is checked, so a push of another branch or ref is not covered (a pre-push hook gets the pushed refs on stdin).
# Also used by record-review.sh: --emit [base] prints base, HEAD sha and diff hash; --print-diff <base> prints the diff.
# First push: when no remote base exists and nothing hints at one, the base is the empty tree, so the whole pushed content is reviewed, never nothing. --first-push exits 0 for that case, 1 when a base exists, 2 when one may exist but cannot be read (upstream configured, remote-tracking refs, shallow clone, CI); check-comments.sh and check-contract.sh ask it too. An explicit TC_REVIEW_BASE never gets the empty tree: it must name a real ref, and a ref equal to HEAD still leaves nothing to review.
# Seeded files on a first push: a tracked file is left out of the first-push diff only when its path and its sha256 equal a row of the seeded file table (gate-ratchet.sh --seeded-table <stack>, stack from .claude/harness.json); a file edited by one byte, a substituted file and every file not in the table stay in the diff. A missing, unreadable or empty table exits 2. The counts left out and judged go to stderr. --seeded-paths prints those paths for the work tree (check-comments.sh uses it).
# The record is an honesty aid inside one session, not a security boundary.
set -uo pipefail

dir=.claude/review
cr=$(printf '\r')

fail() {
  printf 'check-review-record: %s\n' "$1" >&2
  printf 'check-review-record: fix: run "bash scripts/record-review.sh --prepare", ask Claude to use the code-reviewer agent on .claude/review/current.diff, fix its findings and commit, repeat until it ends with "VERDICT: pass", then save the agent'"'"'s reply verbatim to a file and run "bash scripts/record-review.sh <file>".\n' >&2
  exit 1
}

die() {
  printf 'check-review-record: %s\n' "$1" >&2
  exit 2
}

nothing_rc=1

# Reports that there is nothing to review: exit 1 for the gate, exit 3 for the helper modes.
nothing() {
  printf 'check-review-record: %s\n' "$1" >&2
  exit "$nothing_rc"
}

# Prints the SHA-256 of a file.
hash_file() {
  if command -v shasum > /dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v sha256sum > /dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  else
    die "need shasum or sha256sum"
  fi
}

# Exit 0 on a genuine first push (no upstream, origin/HEAD, origin/main or origin/master, no remote-tracking ref at all, no shallow clone, no configured upstream, not CI), 1 when a base ref exists, 2 when a base may exist but is not here.
first_push() {
  local cand remotes shallow_file cur_branch
  git rev-parse --git-dir > /dev/null 2>&1 || return 2
  git rev-parse --verify --quiet 'HEAD^{commit}' > /dev/null 2>&1 || return 2
  for cand in '@{upstream}' refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
    if git rev-parse --verify --quiet "$cand^{commit}" > /dev/null 2>&1; then return 1; fi
  done
  remotes=$(git for-each-ref --count=1 --format='%(refname)' refs/remotes) || return 2
  [ -z "$remotes" ] || return 2
  shallow_file=$(git rev-parse --git-path shallow) || return 2
  [ ! -e "$shallow_file" ] || return 2
  cur_branch=$(git symbolic-ref -q --short HEAD 2> /dev/null || true)
  if [ -n "$cur_branch" ] && git config --get "branch.$cur_branch.merge" > /dev/null 2>&1; then return 2; fi
  if [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${TF_BUILD:-}" ] || { [ -n "${CI:-}" ] && [ "${CI:-}" != false ]; }; then return 2; fi
  return 0
}

# Names the remote-tracking ref for the two default branches, so a local branch or tag called origin/main is never taken for it.
full_ref() {
  case "$1" in
    origin/main | origin/master) printf 'refs/remotes/%s\n' "$1" ;;
    *) printf '%s\n' "$1" ;;
  esac
}

safe_ref() {
  case "$1" in
    '' | -* | *[!A-Za-z0-9._/-]*) return 1 ;;
  esac
  return 0
}

# Prints the base ref: the explicit argument must exist; otherwise origin/main, then origin/master.
resolve_base() {
  local c
  if [ -n "$1" ]; then
    safe_ref "$1" || fail "base ref '$1' is not a plain branch name."
    [ "$1" != empty-tree ] || fail "base ref 'empty-tree' is reserved for a first push and cannot be set by hand."
    git rev-parse --verify --quiet "$(full_ref "$1")^{commit}" > /dev/null 2>&1 || fail "base ref '$1' does not exist here: fetch it, or set TC_REVIEW_BASE to a branch that exists here, such as origin/main."
    printf '%s\n' "$1"
    return 0
  fi
  for c in origin/main origin/master; do
    if git rev-parse --verify --quiet "refs/remotes/$c^{commit}" > /dev/null 2>&1; then
      printf '%s\n' "$c"
      return 0
    fi
  done
  if first_push; then
    printf 'empty-tree\n'
    return 0
  fi
  fail "no base ref found (looked for origin/main and origin/master) and this is not a first push, so a base may exist. Fix: fetch it (git fetch origin main), or name the base yourself with TC_REVIEW_BASE=<branch>, for example TC_REVIEW_BASE=origin/main bash scripts/record-review.sh --prepare."
}

mb_out=""
pargs=(.)

# Sets pargs to the pathspecs of the first-push diff: the project folder minus every committed file that equals its seeded copy (exact path and exact sha256 row of the table). Prints the counts to stderr. Dies (exit 2) when the stack or the table cannot be read.
exclude_seeded_head() {
  local st f n m
  mkdir "$sd/head" || die "cannot create a temporary folder"
  git show 'HEAD:./.claude/harness.json' > "$sd/harness.json" 2> "$sd/show.err" || die "a first push needs .claude/harness.json committed, to know the stack of the seeded file table: $(head -n 1 "$sd/show.err")"
  st=$(stack_of "$sd/harness.json") || exit 2
  git archive HEAD > "$sd/head.tar" 2> "$sd/archive.err" || die "cannot read the committed files: $(head -n 1 "$sd/archive.err")"
  tar -xf "$sd/head.tar" -C "$sd/head" 2> "$sd/tar.err" || die "cannot unpack the committed files: $(head -n 1 "$sd/tar.err")"
  ( cd "$sd/head" && find . -type f -print0 > "$sd/all.z" && filter_regular "$sd/all.z" "$sd/cand.z" ) || exit 2
  ( cd "$sd/head" && seeded_core "$st" "$sd/cand.z" ) > "$sd/seeded.lst" || exit 2
  n=0
  while IFS= read -r f; do
    pargs+=(":(exclude,literal)$f")
    n=$((n + 1))
  done < "$sd/seeded.lst"
  m=$(tr -cd '\0' < "$sd/cand.z" | wc -c | tr -d ' ') || die "cannot count the committed files"
  printf 'check-review-record: first push: %s of %s committed files equal their seeded copy (stack %s) and are left out; %s are judged.\n' "$n" "$m" "$st" "$((m - n))" >&2
}

# Writes the committed diff of this project from the merge base of $1 to HEAD into file $2; fails closed on every problem.
write_diff() {
  local bsha bref hsha mb gerr
  hsha=$(git rev-parse HEAD 2> /dev/null) || fail "no commit yet: commit first, then review."
  if [ "$1" = empty-tree ]; then
    first_push || fail "base 'empty-tree' is only for a first push, and a base may exist: fetch origin, then review again."
    mb=$(git hash-object -t tree /dev/null) || fail "cannot name the empty tree."
    exclude_seeded_head
  else
    bref=$(full_ref "$1")
    bsha=$(git rev-parse --verify --quiet "$bref^{commit}" 2> /dev/null) || fail "base ref '$1' does not exist here."
    [ "$bsha" != "$hsha" ] || nothing "base ref '$1' is HEAD itself: there is nothing to review."
    mb=$(git merge-base "$bref" HEAD 2> /dev/null) || fail "no merge base between '$1' and HEAD (shallow clone or unrelated history): fetch more history, for example git fetch --unshallow, or name another base with TC_REVIEW_BASE=<branch>."
    [ "$mb" != "$hsha" ] || nothing "HEAD has no commit beyond '$1': there is nothing to review."
  fi
  mb_out=$mb
  if ! gerr=$(git -c core.quotepath=false -c diff.noprefix=false -c diff.mnemonicPrefix=false diff \
    --no-ext-diff --no-textconv --text --no-color --no-renames --full-index \
    --src-prefix=a/ --dst-prefix=b/ -U3 --diff-algorithm=myers "$mb" HEAD -- "${pargs[@]}" 2>&1 > "$2"); then
    fail "git diff failed against '$1': ${gerr%%$'\n'*}"
  fi
  [ -s "$2" ] || nothing "the diff against '$1' is empty: there is nothing to review."
}

here=$(cd "$(dirname "$0")" && pwd) || die "cannot find the scripts folder"
sd=""

# Prints the stack named in the harness file $1; dies unless it is one of the four known stacks.
stack_of() {
  local st
  st=$(sed -n 's/^[[:space:]]*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p' "$1" | awk 'NR == 1') || die "cannot read the stack from the harness file"
  case "$st" in
    fastapi | nestjs | nextjs | vite-react) printf '%s\n' "$st" ;;
    *) die "the seeded file table needs the stack in .claude/harness.json (fastapi, nestjs, nextjs or vite-react), found '$st'" ;;
  esac
}

# Keeps the regular, non-symlink files of the NUL list $1 whose names have no newline, NUL separated, into $2.
filter_regular() {
  local f
  {
    while IFS= read -r -d '' f; do
      case "$f" in *$'\n'*) continue ;; esac
      if [ -f "$f" ] && [ ! -L "$f" ]; then printf '%s\0' "$f"; fi
    done < "$1"
  } > "$2" || die "cannot write a temporary file"
}

# Prints, one per line, each file of the NUL list $2 (names relative to the current folder) whose path and sha256 equal a row of the seeded table of stack $1.
seeded_core() {
  [ -s "$2" ] || return 0
  bash "$here/gate-ratchet.sh" --seeded-table "$1" > "$sd/table" 2> "$sd/table.err" || die "the seeded file table of $1 cannot be read: $(head -n 1 "$sd/table.err")"
  [ -s "$sd/table" ] || die "the seeded file table of $1 is empty"
  if command -v shasum > /dev/null 2>&1; then
    xargs -0 shasum -a 256 -- < "$2" > "$sd/hashes" 2> "$sd/hashes.err" || die "cannot hash the tracked files: $(head -n 1 "$sd/hashes.err")"
  elif command -v sha256sum > /dev/null 2>&1; then
    xargs -0 sha256sum -- < "$2" > "$sd/hashes" 2> "$sd/hashes.err" || die "cannot hash the tracked files: $(head -n 1 "$sd/hashes.err")"
  else
    die "need shasum or sha256sum"
  fi
  LC_ALL=C awk -F'\t' '
    NR == FNR { t[$2] = $1; next }
    { h = substr($0, 1, 64); p = substr($0, 67); sub(/^\.\//, "", p); if ((p in t) && t[p] == h) print p }
  ' "$sd/table" "$sd/hashes" || die "cannot compare the files with the seeded table"
}

require_clean() {
  local st
  st=$(git status --porcelain -- . 2> /dev/null) || fail "cannot read the git status."
  [ -z "$st" ] || fail "the working tree has uncommitted or untracked changes: commit the changes, then review again."
}

# Judges the repository of the caller's folder, so check-comments.sh and check-contract.sh ask about their own project.
if [ "${1:-}" = --first-push ]; then
  first_push
  exit $?
fi

root=$(cd "$(dirname "$0")/.." && pwd) || die "cannot find the project root"
cd "$root" || die "cannot enter $root"
git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository"
tmpf=$(mktemp "${TMPDIR:-/tmp}/review-record.XXXXXX") || die "cannot create a temporary file"
sd=$(mktemp -d "${TMPDIR:-/tmp}/review-record.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -f "$tmpf"; rm -rf "$sd"' EXIT

mode=${1:-}
case "$mode" in
  --emit)
    nothing_rc=3
    require_clean
    base=$(resolve_base "${2:-${TC_REVIEW_BASE:-}}") || exit 1
    write_diff "$base" "$tmpf"
    head_sha=$(git rev-parse HEAD 2> /dev/null) || die "cannot read HEAD"
    h=$(hash_file "$tmpf") || exit 2
    [ -n "$h" ] || die "could not compute the diff hash"
    printf '%s\n%s\n%s\n%s\n' "$base" "$head_sha" "$h" "$mb_out"
    exit 0
    ;;
  --print-diff)
    nothing_rc=3
    safe_ref "${2:-}" || die "usage: --print-diff <base-ref>"
    write_diff "$2" "$tmpf"
    cat "$tmpf"
    exit 0
    ;;
  --seeded-paths)
    # The stack is read from the committed .claude/harness.json, the same source exclude_seeded_head uses, so the review and comments gates cannot pick different stacks from an edited working copy.
    git show 'HEAD:./.claude/harness.json' > "$sd/harness.json" 2> "$sd/show.err" || die "a first push needs .claude/harness.json committed, to know the stack of the seeded file table: $(head -n 1 "$sd/show.err")"
    st=$(stack_of "$sd/harness.json") || exit 2
    git ls-files -z -co --exclude-standard > "$sd/all.z" 2> "$sd/ls.err" || die "cannot list the project files: $(head -n 1 "$sd/ls.err")"
    filter_regular "$sd/all.z" "$sd/cand.z"
    seeded_core "$st" "$sd/cand.z"
    exit 0
    ;;
  '') ;;
  *) die "usage: check-review-record.sh" ;;
esac

if [ "${GITHUB_ACTIONS:-}" = true ] || [ "${TF_BUILD:-}" = True ]; then
  echo "check-review-record: SKIP in CI: review records are local and gitignored."
  exit 0
fi

sha=$(git rev-parse HEAD 2> /dev/null) || fail "no commit yet: commit first, then review."
require_clean
rec="$dir/$sha.record"
[ -f "$rec" ] || fail "no review record for commit $sha."

r_sha=""
r_base=""
r_hash=""
r_mb=""
r_verdict=""
seen=" "
while IFS= read -r line || [ -n "$line" ]; do
  case "$line" in
    *"$cr"*) fail "review record $rec is malformed (carriage return)." ;;
    '') continue ;;
    sha=* | base=* | diff_hash=* | merge_base=* | verdict=*) ;;
    *) fail "review record $rec is malformed (unknown line)." ;;
  esac
  key=${line%%=*}
  case "$seen" in
    *" $key "*) fail "review record $rec is malformed (duplicate $key)." ;;
  esac
  seen="$seen$key "
  case "$key" in
    sha) r_sha=${line#*=} ;;
    base) r_base=${line#*=} ;;
    diff_hash) r_hash=${line#*=} ;;
    merge_base) r_mb=${line#*=} ;;
    verdict) r_verdict=${line#*=} ;;
  esac
done < "$rec"

[ "$r_sha" = "$sha" ] || fail "review record $rec is for a different commit."
safe_ref "$r_base" || fail "review record $rec is malformed (bad base)."
case "$r_hash" in
  *[!0-9a-f]* | '') fail "review record $rec is malformed (bad diff_hash)." ;;
esac
[ "${#r_hash}" -eq 64 ] || fail "review record $rec is malformed (bad diff_hash)."
case "$r_mb" in
  *[!0-9a-f]* | '') fail "review record $rec is malformed (bad merge_base)." ;;
esac
case "$r_verdict" in
  pass | fail) ;;
  *) fail "review record $rec is malformed (verdict must be pass or fail)." ;;
esac

want_base=$(resolve_base "${TC_REVIEW_BASE:-}") || exit 1
[ "$r_base" = "$want_base" ] || fail "review record is for base '$r_base' but the base now is '$want_base': review again against '$want_base'."
write_diff "$r_base" "$tmpf"
[ "$mb_out" = "$r_mb" ] || fail "review record is stale: the merge base of '$r_base' moved from $r_mb to $mb_out since it was reviewed."
now_hash=$(hash_file "$tmpf") || exit 2
[ -n "$now_hash" ] || die "could not compute the diff hash"
[ "$now_hash" = "$r_hash" ] || fail "review record is stale: the diff against $r_base changed since it was reviewed."
[ "$r_verdict" = pass ] || fail "the recorded review verdict is fail."
echo "check-review-record: ok, commit $sha reviewed against $r_base."
