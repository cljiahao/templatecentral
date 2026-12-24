#!/usr/bin/env bash
# Comment gate for project source: check-comments.sh [--root DIR] [--full] [base-ref | --whole | --all path...]
# Standard: a comment is short, sits on its own line in the top-of-file block or directly above a top-level declaration, and is no aside or trailing note; a suppressing directive carries a reason.
# Judges only lines added or changed since the base ref (--all treats every line of the listed paths as new). Offline. Judged extensions: ts tsx js jsx mjs cjs mts cts py pyi.
# Rules: own line only, top-of-file block or directly above a top-level function, class, interface, type, enum, namespace, const, let, var, export, declare or (Python) def, async def, class with its decorators.
# A block is at most MAX_COMMENT_LINES lines (JSDoc @tag lines at most MAX_TAG_LINES, Python docstring section entries such as Args not counted), a line at most MAX_LINE_CHARS characters, no parenthetical aside, not wholly in brackets.
# A tool directive is exempt from placement. A suppressing one (eslint-disable, @ts-ignore, @ts-expect-error, @ts-nocheck, istanbul/c8/v8 ignore, biome-ignore, gitleaks:allow, noqa, type: ignore, pyright: ignore, pylint: disable, nosec, pragma: no cover) needs " -- reason" of three words, at most MAX_REASON_CHARS characters.
# A licence header at the top (its first line starts with Copyright, SPDX-License-Identifier, Licensed under or a standard licence phrase, at most 40 lines) is exempt. Shebangs are never judged.
# Base ref: the argument, else BASE_REF, else the git config key protostar.base, else the merge base with the default branch; only a remote-tracking ref (origin/<branch>) counts, and CI needs the argument or the pipeline target variable.
# With no remote base (first push) or a base standing at HEAD, every tracked source file not equal to its seeded copy is judged as new. On a push to the target branch in CI there is nothing to compare: the gate says so and exits 0.
# Baseline: in whole-content mode .claude/gate-baseline.txt, when present, holds per file the findings recorded at adoption (gate "comments"); only a file over its count fails. Base-ref mode and --all never read it. --whole forces whole content, lists every finding and ignores the baseline, for recording.
# Exit 0 clean, 1 findings, 2 cannot run (missing runtime or reader, no base, unreadable file), always with one line naming the cause. "nothing checked" is printed when the change holds no judged file.
# Will not catch: in whole-content mode a fixed finding swapped for a new one in the same file within the recorded count; a baseline edited outside git; comment-like text inside string, template or regex literals; JSX text not after a tag on its line; a multi-line parenthetical aside; a docstring section entry that restates code; a column-0 comment inside a multi-line expression; unchanged lines in base-ref mode; languages not listed; a developer editing outside git or committing with --no-verify and never opening a pull request.
# Readers are line scans: check-comments.mjs for TypeScript and JavaScript (needs node), check-comments.py for Python (needs python3). A reader is needed only when the scan holds a file of its language.
set -uo pipefail

MAX_COMMENT_LINES=3
MAX_LINE_CHARS=120
MAX_REASON_CHARS=60
MAX_TAG_LINES=10
MAX_REPORT_LINES=30
SOURCE_EXT='ts tsx js jsx mjs cjs mts cts py pyi'

# Generated and vendored paths nobody edits by hand, relative to the project root; one place to extend.
is_skipped() {
  case "/$1" in
    */node_modules/* | */__pycache__/* | */.git/*) return 0 ;;
  esac
  case "$1" in
    dist/* | build/* | coverage/* | .next/* | .turbo/* | storybook-static/* | .venv/* | venv/* | .claude/*) return 0 ;;
    migrations/* | alembic/versions/* | src/components/ui/*) return 0 ;;
    next-env.d.ts | *.min.js | *.lock | package-lock.json | pnpm-lock.yaml) return 0 ;;
  esac
  return 1
}

die() {
  printf 'check-comments: %s\n' "$1" >&2
  exit 2
}
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-comments: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-comments: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

abs_dir() {
  if [ -d "$1" ]; then (cd "$1" && pwd); else return 1; fi
}

here=$(abs_dir "$(dirname "$0")") || die "cannot locate the script folder"
root=$here/..
full=0
all=0
whole=0
first=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) [ $# -ge 2 ] || die "--root needs a folder"; root=$2; shift 2 ;;
    --full) full=1; shift ;;
    --whole) whole=1; full=1; shift ;;
    --all) all=1; shift; break ;;
    --) shift; break ;;
    -*) die "unknown option: $1" ;;
    *) break ;;
  esac
done
cd "$root" || die "cannot enter the project folder ($root)"
root=$PWD

for tool in awk sort mktemp rm find; do
  command -v "$tool" > /dev/null 2>&1 || die "missing tool: $tool"
done
wd=$(mktemp -d "${TMPDIR:-/tmp}/check-comments.XXXXXX") || die "cannot create a temp folder"
trap 'rm -rf "$wd"' EXIT
specs=$wd/specs
: > "$specs"
decision=
src_seen=0
: > "$wd/skipped"
: > "$wd/links"

# Prints refs/remotes/origin/<branch> for origin/<branch> or refs/remotes/origin/<branch>; fails for anything else (a local branch, a tag, HEAD, a sha, refs/heads/...). Only the remote-tracking ref is a base: a local branch or a tag is writable by the agent and can stand at HEAD.
qualify_base() {
  case "$1" in
    '' | -* | *..* | *[!A-Za-z0-9._/-]*) return 1 ;;
    refs/remotes/origin/?*) printf '%s\n' "$1" ;;
    origin/?*) printf 'refs/remotes/%s\n' "$1" ;;
    *) return 1 ;;
  esac
}

# Sets up the whole-content mode: the base is the empty tree and every tracked source file is judged as new, except files equal to their seeded copy.
whole_content() {
  first=1
  wclabel="first push"
  ref="the empty tree"
  decision=$1
  bash "$here/seeded-diff.sh" --seeded-paths > "$wd/seeded.lst" 2> "$wd/seeded.err" || die "the seeded file list cannot be read, so whole content cannot tell seeded files from changed ones: $(head -n 1 "$wd/seeded.err")"
  seeded=$(cat "$wd/seeded.lst") || die "cannot read the seeded file list"
}

# Joins the lines of a file with commas, at most 20 of them.
list_lines() {
  LC_ALL=C awk 'NR <= 20 { printf "%s%s", (NR > 1 ? ", " : ""), $0 } END { if (NR > 20) printf ", and %d more", NR - 20 }' "$1"
}

has_source_ext() {
  local e
  for e in $SOURCE_EXT; do
    case "$1" in *."$e") return 0 ;; esac
  done
  return 1
}

# Adds one "path<TAB>ranges" line unless the path is skipped or not source.
add_spec() {
  has_source_ext "$1" || return 0
  src_seen=1
  if is_skipped "$1"; then
    printf '%s\n' "$1" >> "$wd/skipped"
    return 0
  fi
  case "$1" in *$'\t'* | *$'\n'*) die "path holds a tab or newline, rename it: $1" ;; esac
  printf '%s\t%s\n' "$1" "$2" >> "$specs"
}

# The paths this gate judges; prints those of the list on stdin.
judged_paths() {
  local p
  while IFS= read -r p; do
    if has_source_ext "$p" && ! is_skipped "$p"; then printf '%s\n' "$p"; fi
  done
}

ci=0
if in_ci; then ci=1; fi

if [ "$all" = 1 ]; then
  [ "$whole" = 0 ] || die "--whole and --all do not combine"
  [ $# -gt 0 ] || die "--all needs at least one path"
  for p in "$@"; do
    [ -e "$p" ] || die "path does not exist: $p. Fix: check the path, it is relative to the project root."
  done
  while IFS= read -r -d '' f; do
    add_spec "${f#./}" all
  done < <(find "$@" -type f -print0 2> /dev/null)
  while IFS= read -r -d '' f; do
    if has_source_ext "$f"; then printf '%s\n' "${f#./}" >> "$wd/links"; fi
  done < <(find "$@" -type l -print0 2> /dev/null)
else
  command -v git > /dev/null 2>&1 || die "missing tool: git"
  git rev-parse --git-dir > /dev/null 2>&1 || die "not a git work tree, so there is no base to diff against. Fix: run inside the repository, or use --all"
  [ $# -le 1 ] || die "unexpected extra argument after the base ref: $2"
  arg_base=${1:-}
  env_base=${BASE_REF:-}
  target=
  [ -z "${GITHUB_BASE_REF:-}" ] || target=$GITHUB_BASE_REF
  if [ -z "$target" ]; then
    target=${SYSTEM_PULLREQUEST_TARGETBRANCHNAME:-}
  fi
  if [ -z "$target" ] && [ -n "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}" ]; then
    target=${SYSTEM_PULLREQUEST_TARGETBRANCH#refs/heads/}
  fi
  ref=
  first=0
  ref_full=""
  seeded=""
  NL=$'\n'
  if [ "$whole" = 1 ]; then
    [ -z "$arg_base" ] || die "--whole takes no base ref"
    whole_content "--whole: every tracked source file is judged as new, except files equal to their seeded copy"
    wclabel="whole content"
  elif [ -n "$arg_base" ]; then
    ref_full=$(qualify_base "$arg_base") || die "base ref '$arg_base' is refused: only a remote-tracking base (origin/<branch>) counts, never a local branch, a tag, HEAD or a sha. Fix: fetch it (git fetch origin) and pass origin/<branch>."
    ref=$arg_base
    decision="base ref taken from the command-line argument"
  elif [ -n "$env_base" ]; then
    if [ "$ci" = 1 ]; then
      [ -n "$target" ] || die "BASE_REF from the environment is refused in CI: no pipeline target branch variable is set. Fix: pass the base ref as an argument in the pipeline step."
      case "$env_base" in
        "$target" | "origin/$target" | "refs/heads/$target" | "refs/remotes/origin/$target") ;;
        *) die "BASE_REF=$env_base is refused in CI: it is not the pipeline target branch ($target). Fix: unset BASE_REF, or pass the base ref as an argument in the pipeline step." ;;
      esac
      decision="BASE_REF from the environment, accepted because it names the pipeline target branch ($target)"
      env_base=origin/$target
    else
      if first_push > /dev/null 2>&1; then
        die "BASE_REF from the environment is refused on a first push: no base exists, so a base set by hand could only empty the diff. Fix: unset BASE_REF."
      fi
      decision="BASE_REF from the environment (not CI)"
    fi
    ref_full=$(qualify_base "$env_base") || die "BASE_REF=$env_base is refused: only a remote-tracking base (origin/<branch>) counts, never a local branch, a tag, HEAD or a sha. Fix: unset BASE_REF, or set it to origin/<branch>."
    ref=$env_base
  elif [ "$ci" = 1 ] && [ -n "$target" ]; then
    ref=origin/$target
    ref_full=$(qualify_base "$ref") || die "the pipeline target branch name '$target' is not a plain branch name. Fix: pass the base ref as an argument in the pipeline step."
    decision="pipeline target branch ($target)"
  elif [ "$ci" = 1 ]; then
    die "in CI the base ref is never guessed and no pull-request target variable is set (GITHUB_BASE_REF or SYSTEM_PULLREQUEST_TARGETBRANCH). Fix: pass the base ref as an argument in the pipeline step."
  elif first_push > /dev/null 2>&1; then
    whole_content "first push, no base branch: every tracked source file is judged as new, except files equal to their seeded copy"
  else
    head_ref=$(git symbolic-ref -q refs/remotes/origin/HEAD 2> /dev/null || true)
    head_ref=${head_ref#refs/remotes/}
    head_rev=$(git rev-parse --verify -q 'HEAD^{commit}' 2> /dev/null) || die "cannot read HEAD"
    equal_head=0
    # Only remote-tracking refs are a base. A candidate that stands at HEAD is skipped: a ref written by hand at HEAD would empty the diff, as it does in check-workarounds.sh.
    # The git config key protostar.base wins, resolved by resolve_base in lib.sh as every other gate does; a key that names no usable base stops the run.
    candidates="$head_ref origin/main origin/master"
    # An edited, older lib.sh has no base_key: its 127 would read as "no key set" and drop a configured base. A rewritten base_key is not caught.
    if ! declare -F base_key > /dev/null && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
      die "scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) would be ignored: take the current scripts/lib.sh (templatecentral:migrate)"
    fi
    if base_key > /dev/null; then
      candidates=$(resolve_base) || die "git config protostar.base names no usable base (see the message above): fix or unset it"
    fi
    for cand in $candidates; do
      [ -n "$cand" ] || continue
      full=$(qualify_base "$cand") || continue
      cand_rev=$(git rev-parse --verify -q "$full^{commit}" 2> /dev/null) || continue
      if [ "$cand_rev" = "$head_rev" ]; then equal_head=1; continue; fi
      ref=$cand
      ref_full=$full
      break
    done
    if [ -z "$ref" ] && [ "$equal_head" = 1 ]; then
      whole_content "every remote-tracking base stands at HEAD, so none can be told from a ref written by hand: every tracked source file is judged as new, except files equal to their seeded copy"
      wclabel="whole content"
    elif [ -z "$ref" ]; then
      first_push > /dev/null 2>&1
      [ $? -ne 2 ] || die "no remote base branch is readable, yet a remote-tracking ref, an upstream, a shallow clone or a CI marker says one may exist, and a local branch is not a base. $(missing_base_fix) Or name the base yourself: pass it as the base-ref argument, or set BASE_REF outside CI."
      die "no default branch found to diff against. $(missing_base_fix) Or name the base yourself: pass it as the base-ref argument, or set BASE_REF outside CI."
    fi
    if [ "$first" = 0 ]; then decision="merge base with the default branch ($ref)"; fi
  fi
  # Outside CI an explicit base that stands at HEAD cannot be told from a ref written by hand to empty the diff, so the whole content is judged.
  if [ "$first" = 0 ] && [ "$ci" = 0 ] && { [ -n "$arg_base" ] || [ -n "$env_base" ]; }; then
    head_rev=$(git rev-parse --verify -q 'HEAD^{commit}' 2> /dev/null) || die "cannot read HEAD"
    base_rev=$(git rev-parse --verify -q "$ref_full^{commit}" 2> /dev/null) || base_rev=""
    if [ -n "$base_rev" ] && [ "$base_rev" = "$head_rev" ]; then
      whole_content "the base $ref stands at HEAD, so it cannot be told from a ref written by hand: every tracked source file is judged as new, except files equal to their seeded copy"
      wclabel="whole content"
    fi
  fi
  if [ "$first" = 1 ]; then
    mb=$(git hash-object -t tree /dev/null) || die "cannot name the empty tree"
  else
    git rev-parse --verify -q "$ref_full^{commit}" > /dev/null 2>&1 || die "base ref not found: $ref. Fix: fetch it (CI needs fetch-depth: 0)."
    mb=$(git merge-base "$ref_full" HEAD 2> /dev/null) || die "no merge base between $ref and HEAD. Fix: fetch full history (CI needs fetch-depth: 0)."
  fi
  head_sha=$(git rev-parse HEAD 2> /dev/null) || die "cannot read HEAD"
  # A base diff also leaves out seeded files equal to their manifest hash; with no readable manifest nothing is left out, so every file is judged.
  if [ "$first" = 0 ]; then
    seeded=$(bash "$here/seeded-diff.sh" --seeded-paths 2> /dev/null) || seeded=""
  fi
  git -c core.quotePath=false diff --relative --src-prefix=a/ --dst-prefix=b/ --no-color --no-ext-diff --no-textconv --text -U0 -M --diff-filter=AMR "$mb" -- . > "$wd/diff" 2> "$wd/diff.err" || die "git diff failed: $(head -n 1 "$wd/diff.err")"
  LC_ALL=C awk '
    /^diff --git / { hdr = 1; f = ""; next }
    hdr && /^\+\+\+ / {
      f = substr($0, 5)
      sub(/\t.*$/, "", f)
      if (f ~ /^"/) { r[f] = "!quoted"; f = ""; next }
      sub(/^b\//, "", f)
      next
    }
    /^@@ / {
      hdr = 0
      if (!match($0, /\+[0-9]+(,[0-9]+)?/)) next
      s = substr($0, RSTART + 1, RLENGTH - 1)
      split(s, a, ",")
      n = (a[2] == "") ? 1 : a[2]
      if (n > 0 && f != "") r[f] = (r[f] == "" ? "" : r[f] ",") a[1] "-" (a[1] + n - 1)
    }
    END { for (k in r) printf "%s\t%s\n", k, r[k] }
  ' "$wd/diff" > "$wd/ranges" || die "cannot read the git diff"
  moved=$(moved_in judged_paths --relative "$mb" -- .) || die "cannot list the renamed files (git diff failed, see the message above)"
  while IFS="$(printf '\t')" read -r f r; do
    [ "$r" != '!quoted' ] || die "a changed path needs quoting, rename it: $f"
    case "$NL$moved$NL" in *"$NL$f$NL"*) continue ;; esac
    case "$NL$seeded$NL" in *"$NL$f$NL"*) continue ;; esac
    add_spec "$f" "$r"
  done < "$wd/ranges"
  # A file moved in from a path this gate does not judge is new to it, so every line is judged.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$NL$seeded$NL" in *"$NL$f$NL"*) continue ;; esac
    add_spec "$f" all
  done < <(printf '%s\n' "$moved")
  git ls-files -o --exclude-standard -z > "$wd/untracked.z" || die "cannot list the untracked files (git ls-files failed, see the message above)"
  while IFS= read -r -d '' f; do
    case "$NL$seeded$NL" in *"$NL$f$NL"*) continue ;; esac
    add_spec "$f" all
  done < "$wd/untracked.z"
  if [ "$ci" = 1 ] && [ "$mb" = "$head_sha" ] && [ ! -s "$specs" ]; then
    printf 'check-comments: diff base: %s\n' "$decision"
    printf 'check-comments: nothing to compare: HEAD is the base (%s), as on a push to the target branch. The gate judges pull requests, so no comment was checked.\n' "$ref"
    printf 'check-comments: nothing checked\n'
    exit 0
  fi
fi

: > "$wd/spec.ts"
: > "$wd/spec.py"
while IFS= read -r line; do
  case "${line%%$'\t'*}" in
    *.py | *.pyi) printf '%s\n' "$line" >> "$wd/spec.py" ;;
    *) printf '%s\n' "$line" >> "$wd/spec.ts" ;;
  esac
done < "$specs"

: > "$wd/out"

if [ -s "$wd/spec.ts" ]; then
  need_helper "$here/check-comments.mjs"
  command -v node > /dev/null 2>&1 || die "node is missing, so TypeScript and JavaScript comments cannot be read. Fix: install Node.js and re-run."
  set -- --max "$MAX_COMMENT_LINES" --max-line "$MAX_LINE_CHARS" --max-reason "$MAX_REASON_CHARS" --max-tags "$MAX_TAG_LINES" --root "$root"
  node "$here/check-comments.mjs" "$@" < "$wd/spec.ts" > "$wd/out.ts" 2> "$wd/err.ts"
  rc=$?
  msg=$(tail -n 1 "$wd/err.ts")
  [ "$rc" -le 1 ] || die "${msg#check-comments: }"
  if [ "$rc" = 1 ] && [ ! -s "$wd/out.ts" ]; then die "the TypeScript reader failed: ${msg#check-comments: }"; fi
  cat "$wd/out.ts" >> "$wd/out"
fi
if [ -s "$wd/spec.py" ]; then
  need_helper "$here/check-comments.py"
  py=python3
  command -v "$py" > /dev/null 2>&1 || die "python3 is missing, so Python comments cannot be read. Fix: install Python 3 and re-run."
  set -- --max "$MAX_COMMENT_LINES" --max-line "$MAX_LINE_CHARS" --max-reason "$MAX_REASON_CHARS"
  "$py" -I "$here/check-comments.py" "$@" < "$wd/spec.py" > "$wd/out.py" 2> "$wd/err.py"
  rc=$?
  msg=$(tail -n 1 "$wd/err.py")
  [ "$rc" -le 1 ] || die "${msg#check-comments: }"
  if [ "$rc" = 1 ] && [ ! -s "$wd/out.py" ]; then die "the Python reader failed: ${msg#check-comments: }"; fi
  cat "$wd/out.py" >> "$wd/out"
fi

nfiles=$(wc -l < "$specs" | tr -d ' ')
[ -z "$decision" ] || printf 'check-comments: diff base: %s\n' "$decision"
if [ "${first:-0}" = 1 ]; then
  nseeded=$(wc -l < "$wd/seeded.lst" | tr -d ' ')
  printf 'check-comments: %s: %s project files equal their seeded copy and are left out; %s source files are judged.\n' "${wclabel:-first push}" "$nseeded" "$nfiles"
  if [ "$ci" = 0 ]; then printf 'check-comments: hint: this mode judges every tracked source file, not only your changes. Once the remote base branch is fetched (git fetch origin), a run judges only the files this branch changed.\n'; fi
fi
if [ "$nfiles" = 0 ]; then
  if [ "$all" = 1 ] && [ "$src_seen" = 0 ]; then
    if [ -s "$wd/links" ]; then
      die "no regular source file under the given paths ($*). The only source files are symlinks ($(list_lines "$wd/links")), which the gate does not follow out of the project. Fix: name the real file."
    fi
    die "no source file under the given paths ($*). Fix: name a folder or file with one of these extensions: $SOURCE_EXT."
  fi
  if [ "$all" = 1 ]; then why="every source file under the given paths is a skipped generated or vendored path ($(list_lines "$wd/skipped"))"
  elif [ -s "$wd/skipped" ]; then why="every changed source file is on a skipped generated or vendored path ($(list_lines "$wd/skipped"))"
  elif [ "$mb" = "$head_sha" ]; then why="HEAD is the base ($ref) and the work tree has no changed source file"
  else why="no source file was added, changed or renamed since the base ($ref)"
  fi
  printf 'check-comments: nothing checked: %s. This is not a pass.\n' "$why"
  exit 0
fi
if [ -s "$wd/links" ]; then
  printf 'check-comments: note: symlinked source files were not followed and not judged: %s\n' "$(list_lines "$wd/links")"
fi
total=$(wc -l < "$wd/out" | tr -d ' ')
bl=.claude/gate-baseline.txt
if [ "$total" -gt 0 ] && [ "${first:-0}" = 1 ] && [ "$whole" = 0 ] && { [ -e "$bl" ] || [ -L "$bl" ]; }; then
  [ -f "$here/gate-baseline.sh" ] || die "$bl exists but scripts/gate-baseline.sh is missing, so the recorded findings cannot be judged; restore it with templatecentral:migrate"
  brc=0
  bash "$here/gate-baseline.sh" -C "$root" check comments colon --rc 1 < "$wd/out" > "$wd/gb.out" || brc=$?
  cat "$wd/gb.out"
  # Exit 0 alone is not a verdict: an empty or cut-off script exits 0 too.
  if [ "$brc" = 0 ] && ! grep -q '^gate-baseline: comments ok ' "$wd/gb.out"; then die "scripts/gate-baseline.sh exited 0 without its verdict line; restore it with templatecentral:migrate"; fi
  case "$brc" in
    0) printf 'check-comments: ok (%d finding(s) within the recorded baseline, %d file(s) checked)\n' "$total" "$nfiles"; exit 0 ;;
    1) ;;
    *) die "scripts/gate-baseline.sh could not judge against $bl (exit $brc, output above)" ;;
  esac
fi
if [ "$total" -gt 0 ]; then
  if [ "$full" = 1 ]; then
    sort -t: -k1,1 -k2,2n "$wd/out"
  else
    sort -t: -k1,1 -k2,2n "$wd/out" | LC_ALL=C awk -v n="$MAX_REPORT_LINES" 'NR <= n'
    [ "$total" -le "$MAX_REPORT_LINES" ] || printf '... and %d more (run with --full to list all)\n' $((total - MAX_REPORT_LINES))
  fi
  printf 'check-comments: FAIL (%d finding(s) in %d file(s) checked)\n' "$total" "$nfiles"
  exit 1
fi
printf 'check-comments: ok (%d file(s) checked)\n' "$nfiles"
