#!/usr/bin/env bash
# Harness refresh: bring the seeded harness files of a project up to the current templateCentral templates without losing local edits.
# Usage: harness-refresh.sh <project-dir> [--apply [--baseline <scratch-dir>]] [--baseline [--prune]] [--allow-dirty] [--stack <nestjs|nextjs|vite-react|fastapi>] [--route <scaffold|adopt>]
# Default is a dry run: one line per file, nothing written. Classes:
#   SAME     identical to the current template
#   REPLACE  not identical, and identical to a file a released version shipped (replaced on --apply)
#   MODIFIED a local edit, or no proof either way; --apply writes <path>.templatecentral-new beside it and never touches it
#   ADD      missing (added on --apply)
#   GONE     recorded as seeded in .claude/harness.json but no longer in the templates (report only, never deleted)
#   STALE    a file an older release seeded under a name the templates no longer use (superseded-seeded.txt), byte-identical to a shipped one:
#            removed on --apply, and only when the replacement is in place and no settings file still names it
#   SHADOW   the same name, kept: other content, a symlink, unreadable, still named in a settings file, or the replacement is not in place;
#            a human step is printed and the run exits 1
# Proof of "unmodified": the file's sha256 is on pristine-hashes.txt (beside this script) for that path, the hashes of the files
# every released version shipped (made by gen-pristine-hashes.sh). The project's own records (origin_hash in .claude/harness.json,
# the copies under .claude/.harness-base/) prove nothing: regen-harness.sh and the re-baseline step rewrite them from the current
# file. A file with no hash match, or no list, is MODIFIED; the script never guesses.
# A file whose template carries a __TC_<NAME>__ placeholder is never replaced: it is SAME or MODIFIED.
# --apply refuses a dirty git tree (or no git) unless --allow-dirty, so the change is one reviewable diff. It also refreshes the
# records of the files it wrote, runs harness-live.sh, and with --baseline runs quality-baseline.sh before and after and compares.
# --baseline runs the project's lint, typecheck and tests and installs pinned scratch tools (network): use it only after the user's yes.
# A bare --baseline (no directory after it; --gate-baseline is the same flag) records the project's existing lint, type and check-script findings in
# .claude/gate-baseline.txt with gate-baseline.sh, so the gates that call it fail only on new ones; --prune then drops entries that no longer match.
# A dry run with it prints what would be recorded and writes nothing. It runs the project's own lint and type tools; see harness-refresh.md.
# Route: .claude/harness.json records "route": "scaffold" or "adopt" (tc-copy.sh TC_PART=manifest, TC_ROUTE). On "adopt" every --apply also runs
# tc-copy.sh TC_PART=adopt, which appends the lines an adopted project's .gitignore, .prettierignore or requirements-dev.txt lack and, when package.json
# lacks jscpd, adds it to devDependencies (that one write re-serialises package.json, keys sorted, once; a second --apply changes no byte). A manifest with no readable route (older than the field) fails closed: --apply exits 2 and writes nothing, and a dry run exits 1,
# until --route names it; --apply then records it. A recorded route that --route contradicts is exit 2, and so is a manifest with more than one "route" key.
# No manifest: --route adopt still runs the adopt part on --apply but nothing records the route; without --route no adopt part runs.
# Exit 0 when nothing needs the user, 1 when a file is MODIFIED or a check failed, 2 on a usage error or refusal. No secret or .env file is read.
# Needs bash 3.2+, cmp, awk; git for the dirty-tree check.
set -u

NEWSUF=.templatecentral-new
NL='
'
TAB=$(printf '\t')
die() { echo "harness-refresh: $1" >&2; exit 2; }
have() { command -v "$1" >/dev/null 2>&1; }
sha() { if have shasum; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }

PROJ=
APPLY=0
DIRTY_OK=0
STACK=
ROUTE_ARG=
BASEDIR=
GB=0
PRUNE=0
while [ $# -gt 0 ]; do
  case "$1" in
    --apply) APPLY=1 ;;
    --allow-dirty) DIRTY_OK=1 ;;
    --stack) shift; [ $# -gt 0 ] || die "--stack needs a value"; STACK=$1 ;;
    --route) shift; [ $# -gt 0 ] || die "--route needs a value"; ROUTE_ARG=$1 ;;
    --gate-baseline) GB=1 ;;
    --prune) PRUNE=1 ;;
    --baseline)
      case "${2:-}" in
        ''|-*) GB=1 ;;
        *) shift; BASEDIR=$1 ;;
      esac ;;
    -*) die "unknown option $1" ;;
    *) [ -z "$PROJ" ] || die "one project directory only"; PROJ=$1 ;;
  esac
  shift
done
if [ -z "$PROJ" ] || [ ! -d "$PROJ" ]; then die "usage: harness-refresh.sh <project-dir> [--apply [--baseline <scratch-dir>]] [--baseline [--prune]] [--allow-dirty] [--stack <stack>] [--route <scaffold|adopt>]"; fi
[ -z "$BASEDIR" ] || [ "$APPLY" -eq 1 ] || die "--baseline needs --apply"
[ "$PRUNE" -eq 0 ] || [ "$GB" -eq 1 ] || die "--prune needs --baseline (the bare form)"
case "$STACK" in ''|nestjs|nextjs|vite-react|fastapi) ;; *) die "unsupported stack '$STACK': templateCentral supports nestjs, nextjs, vite-react and fastapi only; nothing was written" ;; esac
case "$ROUTE_ARG" in ''|scaffold|adopt) ;; *) die "unknown route '$ROUTE_ARG' (scaffold or adopt)" ;; esac

src=${BASH_SOURCE[0]:-$0}
hops=0
while [ -L "$src" ] && [ "$hops" -lt 40 ]; do
  link=$(readlink -- "$src") || break
  case "$link" in /*) src=$link ;; *) src=$(dirname -- "$src")/$link ;; esac
  hops=$((hops + 1))
done
if ! GEN=$(cd -- "$(dirname -- "$src")" 2>/dev/null && pwd -P); then die "cannot locate the script directory"; fi
SHARED=$GEN/../../scaffold/shared
MANIFEST=$SHARED/template.manifest
GBS=$SHARED/template/scripts/gate-baseline.sh
[ -s "$MANIFEST" ] || die "template.manifest not found at $MANIFEST"
if ! P=$(cd -P -- "$PROJ" 2>/dev/null && pwd -P); then die "cannot enter $PROJ"; fi
case "$P$GEN" in *"$NL"*) die "a path contains a newline" ;; esac
[ "$P" != / ] || die "the project directory is the filesystem root"
if [ -L "$P/.claude" ]; then die ".claude is a symlink; refusing to touch it"; fi

HJ=$P/.claude/harness.json
BASE=.claude/.harness-base
PRISTINE=$GEN/pristine-hashes.txt
SUPERSEDED=$GEN/superseded-seeded.txt

# Stack from the signals in AGENTS.md; both a frontend and a backend signal means a monorepo root.
detect_stack() {
  local found="" f
  for f in "$P"/next.config.*; do [ -e "$f" ] && { found="$found nextjs"; break; }; done
  if [ -z "$found" ]; then
    for f in "$P"/vite.config.*; do [ -e "$f" ] && { found="$found vite-react"; break; }; done
  fi
  if [ -f "$P/nest-cli.json" ] || { [ -f "$P/package.json" ] && grep -q '"@nestjs/core"' "$P/package.json"; }; then found="$found nestjs"; fi
  if [ -f "$P/requirements.txt" ] && grep -qi 'fastapi' "$P/requirements.txt"; then found="$found fastapi"; fi
  echo "${found# }"
}
if [ -z "$STACK" ]; then
  det=$(detect_stack)
  case "$det" in
    nextjs|vite-react|nestjs|fastapi) STACK=$det ;;
    '') die "no stack detected, so this is an unsupported stack: templateCentral supports nestjs, nextjs, vite-react and fastapi only (a Flask, Django or any other framework is not adopted); nothing was written. Run in the project directory, or pass --stack <name> if the project really is one of the four" ;;
    *) die "several stacks detected ($det); run in the project subdirectory or pass --stack" ;;
  esac
fi
case "$STACK" in fastapi) V=py ;; *) V=ts ;; esac

if [ -f "$HJ" ]; then
  rec_stack=$(tr -d '\n' <"$HJ" | sed -n 's/.*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p')
  if [ -n "$rec_stack" ] && [ "$rec_stack" != "$STACK" ]; then die "detected stack $STACK but .claude/harness.json records $rec_stack; pass --stack to choose"; fi
fi

# Route: the manifest decides. A value that is not scaffold or adopt, or a manifest with none, is unreadable and fails closed below.
ROUTE=
ROUTE_NOTE=
RECORD_ROUTE=0
if [ -f "$HJ" ]; then
  if [ -L "$HJ" ]; then die "refusing: .claude/harness.json is a symlink"; fi
  # Every "route" key counts, whatever its value, so a null or number first key cannot hide a second one. (A seeded file named exactly route would count too: refused, fail closed.)
  n_route=$(tr -d '\n' <"$HJ" | grep -o '"route"[[:space:]]*:' | wc -l | tr -d ' ')
  if [ "$n_route" -gt 1 ]; then die "cannot read the route: .claude/harness.json has $n_route \"route\" keys; nothing was written"; fi
  rec_route=$(tr -d '\n' <"$HJ" | sed -n 's/.*"route"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p')
  case "$rec_route" in
    scaffold|adopt)
      if [ -n "$ROUTE_ARG" ] && [ "$ROUTE_ARG" != "$rec_route" ]; then die "--route $ROUTE_ARG but .claude/harness.json records route $rec_route; the manifest decides, so fix the manifest first"; fi
      ROUTE=$rec_route ;;
    '')
      if [ -n "$ROUTE_ARG" ]; then ROUTE=$ROUTE_ARG; RECORD_ROUTE=1
      else ROUTE_NOTE="route: .claude/harness.json records no route (it predates the field). Say which one this project is: rerun with --route adopt (adopted, not scaffolded) or --route scaffold; --apply then records it."
      fi ;;
    *) die "cannot read the route: .claude/harness.json records '$rec_route' (scaffold or adopt only); nothing was written" ;;
  esac
elif [ -n "$ROUTE_ARG" ]; then
  ROUTE=$ROUTE_ARG
fi

# CI host from what the project already has; none means CI files are not managed.
CI=none
[ -e "$P/.github/workflows/ci.yml" ] && CI=github
if [ -e "$P/azure-pipelines.yml" ] || [ -d "$P/azure-pipelines" ]; then
  if [ "$CI" = github ]; then CI=github+azure; else CI=azure; fi
fi
SEL="template template-$V template-settings-$V template-late"
case "$CI" in
  github) SEL="$SEL template-ci/github-$V" ;;
  azure) SEL="$SEL template-ci/azure template-ci/azure-$V" ;;
  github+azure) SEL="$SEL template-ci/github-$V template-ci/azure template-ci/azure-$V" ;;
esac

plan=$(awk -v sel="$SEL" '
  BEGIN { n = split(sel, s, " ") }
  /^#/ || NF == 0 { next }
  { for (i = 1; i <= n; i++) if (index($1, s[i] "/") == 1) { print s[i] "\t" substr($1, length(s[i]) + 2) "\t" $2 "\t" $3; next } }
' "$MANIFEST" | LC_ALL=C sort -t "$TAB" -k2,2)
[ -n "$plan" ] || die "no manifest entries selected for $STACK"

records=
if [ -f "$HJ" ]; then
  records=$(tr -d '\n' <"$HJ" | grep -o '"origin_hash"[[:space:]]*:[[:space:]]*"[0-9a-f]*"[[:space:]]*,[[:space:]]*"path"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | sed 's/.*"origin_hash"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)"/\1 \2/')
fi

# pristine_version <rel> <hash>: the released version that shipped this exact file at this path; fails when none did or the list is missing.
pristine_version() {
  [ -s "$PRISTINE" ] || return 1
  awk -F "$TAB" -v h="$2" -v p="$1" '$1 == h && $3 == p { print $2; found = 1; exit } END { exit !found }' "$PRISTINE"
}

# unsafe_path <rel>: the one check for every write site (targets, sidecars, base copies). Succeeds when the file or any
# parent below the project is a symlink or not a directory, the path escapes the project, or the nearest existing
# ancestor resolves outside the project root.
unsafe_path() {
  local d=$1 a r
  case "$d" in /*|..|../*|*/..|*/../*) return 0 ;; esac
  [ -L "$P/$d" ] && return 0
  while [ "${d%/*}" != "$d" ]; do
    d=${d%/*}
    if [ -L "$P/$d" ]; then return 0; fi
    if [ -e "$P/$d" ] && [ ! -d "$P/$d" ]; then return 0; fi
  done
  a=$1
  while [ "${a%/*}" != "$a" ] && [ ! -d "$P/${a%/*}" ]; do a=${a%/*}; done
  if [ "${a%/*}" != "$a" ]; then
    if ! r=$(cd -P -- "$P/${a%/*}" 2>/dev/null && pwd -P); then return 0; fi
  else
    r=$P
  fi
  case "$r/" in "$P"/*) return 1 ;; esac
  return 0
}

# masked_same <template> <file>: equal once the template's placeholder lines are dropped from both.
masked_same() {
  local ls
  ls=$(grep -n '__TC_' "$1" | cut -d: -f1 | tr '\n' ' ')
  [ "$(wc -l <"$1")" -eq "$(wc -l <"$2")" ] || return 1
  cmp -s <(awk -v ls="$ls" 'BEGIN { n = split(ls, a, " "); for (i = 1; i <= n; i++) d[a[i]] = 1 } !(NR in d)' "$1") \
         <(awk -v ls="$ls" 'BEGIN { n = split(ls, a, " "); for (i = 1; i <= n; i++) d[a[i]] = 1 } !(NR in d)' "$2")
}

mode_of() { if stat -f %Lp -- "$1" >/dev/null 2>&1; then stat -f %Lp -- "$1"; else stat -c %a -- "$1"; fi; }

# Result lines: class, path, source file, mode, note.
RES=$(mktemp "${TMPDIR:-/tmp}/hrefresh.XXXXXX") || die "cannot create a temp file"
trap 'rm -f "$RES"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
add() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" >>"$RES"; }

managed=
while IFS="$TAB" read -r tree rel mode ph; do
  dest=${rel%.tmpl}
  srcf=$SHARED/$tree/$rel
  managed="$managed$NL$dest"
  [ -r "$srcf" ] || die "template file $srcf is unreadable"
  if unsafe_path "$dest"; then add MODIFIED "$dest" "$srcf" "$mode" "path is or sits under a symlink; left alone"; continue; fi
  if [ ! -e "$P/$dest" ]; then
    add ADD "$dest" "$srcf" "$mode" ""; continue
  fi
  if [ ! -f "$P/$dest" ]; then add MODIFIED "$dest" "$srcf" "$mode" "not a regular file"; continue; fi
  if [ "$ph" != "-" ]; then
    if masked_same "$srcf" "$P/$dest"; then add SAME "$dest" "$srcf" "$mode" "placeholder file"
    else add MODIFIED "$dest" "$srcf" "$mode" "placeholder file; project text differs"; fi
    continue
  fi
  if cmp -s -- "$srcf" "$P/$dest"; then
    if [ "$(mode_of "$P/$dest")" = "$mode" ]; then add SAME "$dest" "$srcf" "$mode" ""
    else add REPLACE "$dest" "$srcf" "$mode" "content identical; mode set to $mode"; fi
    continue
  fi
  if pv=$(pristine_version "$dest" "$(sha "$P/$dest")"); then add REPLACE "$dest" "$srcf" "$mode" "identical to the file released in $pv"; continue; fi
  if [ ! -s "$PRISTINE" ]; then add MODIFIED "$dest" "$srcf" "$mode" "pristine-hashes.txt is missing; cannot prove it unmodified"; continue; fi
  add MODIFIED "$dest" "$srcf" "$mode" "not identical to any released template; treated as edited"
done <<TC_PLAN
$plan
TC_PLAN

# stale_wired <rel>: succeeds when a settings file of the project names the file's basename, or cannot be read (fail closed).
stale_wired() {
  local b=${1##*/} f
  for f in "$P/.claude/settings.json" "$P/.claude/settings.local.json"; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    if [ ! -f "$f" ] || [ ! -r "$f" ]; then return 0; fi
    grep -qF -- "$b" "$f"
    case $? in 0 | 2) return 0 ;; esac
  done
  return 1
}
# STALE and SHADOW: a closed list of files an older release seeded under another name. A file is STALE only when it is a regular, readable,
# non-symlinked file whose sha256 is on a row for that exact path, its replacement is in the plan unmodified, and no settings file names it.
stale_paths=
if [ -s "$SUPERSEDED" ]; then
  sup_rows=$(awk -F "$TAB" 'NF >= 3 && $1 !~ /^#/' "$SUPERSEDED")
  while IFS="$TAB" read -r sh_ old new vers; do
    case "$sh_" in ''|'#'*) continue ;; esac
    case "$managed$NL" in *"$NL$new$NL"*) ;; *) continue ;; esac
    case "$stale_paths$NL" in *"$NL$old$NL"*) continue ;; esac
    if [ ! -e "$P/$old" ] && [ ! -L "$P/$old" ]; then continue; fi
    stale_paths="$stale_paths$NL$old"
    ncls=$(awk -F "$TAB" -v p="$new" '$2 == p { print $1; exit }' "$RES")
    nsrc=$(awk -F "$TAB" -v p="$new" '$2 == p { print $3; exit }' "$RES")
    if unsafe_path "$old"; then add SHADOW "$old" - - "it is a symlink or sits under one; left alone. Check where it points, delete the link yourself, then run the refresh again"; continue; fi
    if [ ! -f "$P/$old" ]; then add SHADOW "$old" - - "it is not a regular file; left alone. Remove it yourself, then run the refresh again"; continue; fi
    if [ ! -r "$P/$old" ]; then add SHADOW "$old" - - "it cannot be read, so it cannot be proven to be a shipped file; left alone. Fix its permissions, then run the refresh again"; continue; fi
    if ! h=$(sha "$P/$old" 2>/dev/null) || [ -z "$h" ]; then add SHADOW "$old" - - "its hash could not be computed; left alone"; continue; fi
    if ! awk -F "$TAB" -v h="$h" -v p="$old" '$1 == h && $2 == p { f = 1 } END { exit !f }' "$SUPERSEDED"; then
      add SHADOW "$old" - - "its content is not any file a release shipped, so it is project content and is kept; if it holds your own checks, move them into a .claude/hooks/local/ script, then delete it and any settings entry that names it, then run the refresh again; if it is a stale copy, delete it yourself"
      continue
    fi
    case "$ncls" in SAME | REPLACE | ADD) ;; *) add SHADOW "$old" - - "a shipped file, but $new is not in place yet; merge $new first, then run the refresh again"; continue ;; esac
    if stale_wired "$old"; then add SHADOW "$old" - - "a shipped file that a settings file still runs (or could not be read); merge .claude/settings.json with harness-merge.sh, delete the hook entry that names ${old##*/}, then run the refresh again"; continue; fi
    add STALE "$old" "$nsrc" "$new" "identical to the file released in ${vers:-an older version}; replaced by $new"
  done <<TC_SUP
$sup_rows
TC_SUP
fi

# GONE: recorded as seeded, no longer in the templates. The files the stack guides, the kit and the seeding script write (.claude/seeded-paths.txt) are not in the manifest.
printf '%s\n' "$records" | while IFS= read -r line; do
  [ -n "$line" ] || continue
  p=${line#* }
  case "$p" in .claude/seeded-paths.txt|AGENTS.md|CLAUDE.md|.claude/skills/*-verify/SKILL.md|.claude/skills/next-migrate/SKILL.md) continue ;; esac
  case "$managed$NL" in *"$NL$p$NL"*) continue ;; esac
  case "$stale_paths$NL" in *"$NL$p$NL"*) continue ;; esac
  if unsafe_path "$p"; then add GONE "$p" - - "record path is outside the project or under a symlink; ignored"; continue; fi
  if [ -e "$P/$p" ]; then add GONE "$p" - - "no longer seeded; still on disk, left alone"; else add GONE "$p" - - "no longer seeded; already absent"; fi
done

count() { awk -F "$TAB" -v c="$1" '$1 == c { n++ } END { print n + 0 }' "$RES"; }
N_SAME=$(count SAME); N_REP=$(count REPLACE); N_MOD=$(count MODIFIED); N_ADD=$(count ADD); N_GONE=$(count GONE)
N_STALE=$(count STALE); N_SHADOW=$(count SHADOW)

TREE=clean
if have git && git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  [ -z "$(git -C "$P" status --porcelain -- . 2>/dev/null)" ] || TREE=dirty
else
  TREE="no git"
fi

echo "harness refresh: $P"
if [ "$APPLY" -eq 1 ]; then MODE_TXT=apply; else MODE_TXT='dry run, nothing is changed'; fi
echo "stack $STACK, ci $CI, route ${ROUTE:-unknown}, git tree $TREE, $MODE_TXT"
awk -F "$TAB" '{ printf "%-9s %s%s\n", $1, $2, ($5 != "" ? "  (" $5 ")" : "") }' "$RES"
echo "summary: $N_SAME same, $N_REP to replace, $N_ADD to add, $N_MOD modified (need you), $N_GONE no longer seeded (report only)"
if [ "$N_STALE$N_SHADOW" != 00 ]; then echo "superseded files: $N_STALE to remove, $N_SHADOW kept (need you)"; fi
# N_KEPT: files that wait for the owner but have no new-version sidecar (kept superseded files); N_MOD - N_KEPT wait for a merge.
N_KEPT=$N_SHADOW
N_MOD=$((N_MOD + N_SHADOW))

# Plan notes: seeded files that land next to the project's own CI or git-hook manager, for the owner to review.
OWNCI=
for f in "$P"/.github/workflows/* "$P"/azure-pipelines*; do
  [ -e "$f" ] || continue
  case "$f" in "$P/.github/workflows/ci.yml") continue ;; esac
  OWNCI="$OWNCI ${f#"$P"/}"
done
OTHERHK=
[ -d "$P/.githooks" ] && OTHERHK="$OTHERHK .githooks"
[ -f "$P/.pre-commit-config.yaml" ] && OTHERHK="$OTHERHK .pre-commit-config.yaml"
[ -f "$P/package.json" ] && grep -q '"simple-git-hooks"' "$P/package.json" && OTHERHK="$OTHERHK package.json(simple-git-hooks)"
while IFS="$TAB" read -r cls path _; do
  [ "$cls" = ADD ] || continue
  case "$path" in
    .github/*|azure-pipelines*)
      [ -z "$OWNCI" ] || echo "note: $path will be added next to the project's own CI (${OWNCI# }); review it before you commit." ;;
    lefthook.yml)
      [ -z "$OTHERHK" ] || echo "note: lefthook.yml will be added but the project already uses another git-hook manager (${OTHERHK# }); two managers can fight over .git/hooks, so choose one." ;;
    scripts/record-review.sh)
      grep -qx '\.claude\/review\/\{0,1\}' "$P/.gitignore" 2>/dev/null || echo "note: the review gate is added but the refresh never edits .gitignore; add the line .claude/review/ to .gitignore, or scripts/record-review.sh refuses to record." ;;
  esac
done <"$RES"

[ -z "$ROUTE_NOTE" ] || echo "note: $ROUTE_NOTE"
if [ "$ROUTE" = adopt ]; then echo "note: route adopt: --apply also runs the adopt part (tc-copy.sh TC_PART=adopt): it appends the gate-output lines to .gitignore, the seeded files to .prettierignore (TypeScript), jscpd to package.json (TypeScript) and the dev tools to requirements-dev.txt (fastapi) when they are missing, and rewrites no other line (when package.json lacks jscpd it is re-serialised once to add it, sorted devDependencies; a second run changes no byte)."; fi

if [ "$APPLY" -eq 0 ]; then
  [ "$TREE" = clean ] || echo "note: the tree is $TREE; --apply refuses it unless --allow-dirty is given."
  if [ "$GB" -eq 1 ]; then
    echo "gate baseline (dry run): the project's own lint and type tools run now; only the baseline file is not written (the tools may write their own caches)"
    bash "$GBS" -C "$P" run dry || echo "gate baseline: the dry run could not finish"
  fi
  if [ "$N_MOD" -gt 0 ]; then
    if [ "$N_MOD" -gt "$N_KEPT" ]; then echo "NEEDS YOU: --apply writes each MODIFIED file's new version beside it as <path>$NEWSUF; merge by hand."; fi
    awk -F "$TAB" '$1 == "SHADOW" { print "NEEDS YOU: " $2 ": " $5 }' "$RES"
    exit 1
  fi
  [ -z "$ROUTE_NOTE" ] || exit 1
  exit 0
fi

if [ -f "$HJ" ] && [ -z "$ROUTE" ]; then
  echo "refusing to apply: $ROUTE_NOTE Nothing was written." >&2
  exit 2
fi

if [ "$TREE" != clean ] && [ "$DIRTY_OK" -eq 0 ]; then
  echo "refusing to apply: git tree is $TREE. Commit or stash first so the refresh is one reviewable diff, or pass --allow-dirty." >&2
  exit 2
fi

# Every path the run will write is checked here, before the first write, so a refusal leaves the tree untouched.
if [ -L "$HJ" ] || { [ -e "$HJ" ] && [ ! -f "$HJ" ]; }; then die "refusing: .claude/harness.json is a symlink or not a regular file"; fi
unsafe_path .claude/harness.json && die "refusing: .claude/harness.json resolves outside the project"
# The records are updated after the files are written; a manifest outside the one-line shape cannot take them, so it is refused here with nothing written.
if { [ "$N_REP$N_ADD" != 00 ] || [ "$N_STALE" -gt 0 ]; } && [ -f "$HJ" ]; then
  hj_paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$HJ") || die "cannot read .claude/harness.json"
  hj_want=$(grep -o '"path":' "$HJ" | wc -l) || true
  hj_have=$(printf '%s\n' "$hj_paths" | wc -l)
  if [ -z "$hj_paths" ] || [ "$((hj_want))" -ne "$((hj_have))" ]; then
    die "refusing: .claude/harness.json must hold one entry per line, the shape tc-copy.sh writes; rebuild it with the manifest step of phase-4-upgrade.md. Nothing was written."
  fi
fi
if [ "$N_REP$N_ADD" != 00 ] || [ "$N_STALE" -gt 0 ]; then
  unsafe_path "$BASE/x" && die "refusing: $BASE is a symlink or resolves outside the project"
  while IFS="$TAB" read -r cls path _; do
    case "$cls" in
      ADD|REPLACE|STALE)
        unsafe_path "$path" && die "refusing: $path is a symlink, sits under one, or resolves outside the project"
        unsafe_path "$BASE/$path" && die "refusing: the base copy of $path ($BASE/$path) is a symlink, sits under one, or resolves outside the project" ;;
    esac
  done <"$RES"
fi
if [ "$ROUTE" = adopt ]; then
  for adf in .gitignore .prettierignore package.json requirements-dev.txt; do
    unsafe_path "$adf" && die "refusing: $adf is a symlink or resolves outside the project; the adopt part would write it. Nothing was written."
  done
  [ -f "$SHARED/tc-copy.sh" ] || die "tc-copy.sh not found at $SHARED/tc-copy.sh; the adopt part cannot run. Nothing was written."
fi
if [ "$GB" -eq 1 ]; then
  unsafe_path .claude/gate-baseline.txt && die "refusing: .claude/gate-baseline.txt resolves outside the project or is a symlink"
  unsafe_path scripts/gate-baseline.sh && die "refusing: scripts/gate-baseline.sh resolves outside the project or is a symlink"
  unsafe_path scripts/gate-baselined.sh && die "refusing: scripts/gate-baselined.sh resolves outside the project or is a symlink"
  if [ ! -f "$GBS" ] || [ ! -f "$SHARED/template/scripts/gate-baselined.sh" ]; then die "gate-baseline.sh or gate-baselined.sh not found in the shared template"; fi
  if [ "$PRUNE" -eq 1 ] && [ ! -f "$P/.claude/gate-baseline.txt" ]; then die "--prune needs an existing .claude/gate-baseline.txt"; fi
fi
if [ -n "$BASEDIR" ]; then
  [ -d "$BASEDIR" ] || die "--baseline directory $BASEDIR does not exist"
  BD=$(cd -P -- "$BASEDIR" && pwd -P)
  case "$BD/" in "$P"/*) die "--baseline directory must be outside the project" ;; esac
  QB=$GEN/quality-baseline.sh
  echo "baseline before the refresh (runs project code, uses the network for scratch tools)"
  bash "$QB" "$P" --full --label before --keep-coverage "$BD/cov-before" >"$BD/before.md" || die "baseline before failed"
  cat "$BD/before.md"
  if tail -n 1 "$BD/before.md" | grep -q 'CHANGED'; then die "the baseline run changed project files; stop and look at the last row of $BD/before.md"; fi
fi

TMPF=
trap 'rm -f "$RES" "$TMPF"' EXIT
write_file() {
  local srcf=$1 out=$2 mode=$3 d
  d=$(dirname -- "$out")
  if unsafe_path "${out#"$P"/}"; then return 1; fi
  mkdir -p -- "$d" || return 1
  TMPF=$(mktemp "$d/.tc-refresh.XXXXXX") || return 1
  if ! { cp -- "$srcf" "$TMPF" && chmod -- "$mode" "$TMPF" && mv -f -- "$TMPF" "$out"; }; then rm -f -- "$TMPF"; return 1; fi
  TMPF=
}

WROTE=$(mktemp "${TMPDIR:-/tmp}/hrefresh-wrote.XXXXXX") || die "cannot create a temp file"
GONEF=$(mktemp "${TMPDIR:-/tmp}/hrefresh-gone.XXXXXX") || die "cannot create a temp file"
KEPTF=$(mktemp "${TMPDIR:-/tmp}/hrefresh-kept.XXXXXX") || die "cannot create a temp file"
trap 'rm -f "$RES" "$TMPF" "$WROTE" "$GONEF" "$KEPTF"' EXIT
NEWFILES=
FAILED=0
WLIST=
NWLIST=
# still_proven <path> <note>: the REPLACE proof holds right now, re-checked just before the write.
still_proven() {
  local path=$1 note=$2
  if [ ! -f "$P/$path" ] || [ -L "$P/$path" ]; then return 1; fi
  case "$note" in
    "content identical"*) cmp -s -- "$srcf" "$P/$path" ;;
    *) pristine_version "$path" "$(sha "$P/$path")" >/dev/null ;;
  esac
}
# In a STALE row the source column holds the replacement's template file and the mode column the replacement's path.
# waiting_text <article>: "M file(s) wait for [a ]merge" and/or "K file(s) kept for you to settle", from N_MOD and N_KEPT.
waiting_text() {
  local m=$((N_MOD - N_KEPT)) s=
  if [ "$m" -gt 0 ]; then s="$m file(s) wait for ${1:+$1 }merge"; fi
  if [ "$N_KEPT" -gt 0 ]; then
    if [ -n "$s" ]; then s="$s; "; fi
    s="$s$N_KEPT file(s) kept for you to settle (see NEEDS YOU)"
  fi
  printf '%s' "$s"
}
# still_stale <old> <new> <new template>: the STALE proof holds right now, re-checked just before the removal.
still_stale() {
  local old=$1 new=$2 newsrc=$3 h
  if [ ! -f "$P/$old" ] || [ -L "$P/$old" ] || [ ! -r "$P/$old" ]; then return 1; fi
  if unsafe_path "$old"; then return 1; fi
  if ! h=$(sha "$P/$old" 2>/dev/null) || [ -z "$h" ]; then return 1; fi
  awk -F "$TAB" -v h="$h" -v p="$old" '$1 == h && $2 == p { f = 1 } END { exit !f }' "$SUPERSEDED" || return 1
  if [ -z "$newsrc" ] || [ ! -f "$P/$new" ] || [ -L "$P/$new" ] || ! cmp -s -- "$newsrc" "$P/$new"; then return 1; fi
  if stale_wired "$old"; then return 1; fi
  return 0
}
# write_sidecar <path> <srcf> <mode>: the new version beside a modified file, with the template file's mode so a merge by rename keeps it executable; never replaces anything that is already there.
# An identical sidecar is a merge still pending, not a failure; a different one is kept and reported.
write_sidecar() {
  local path=$1 srcf=$2 mode=$3 sc=$P/$1$NEWSUF
  if [ -L "$sc" ]; then echo "FAILED   $path$NEWSUF (it is a symlink)"; FAILED=1; NWLIST="$NWLIST $path$NEWSUF"; return; fi
  if [ -e "$sc" ] && [ ! -f "$sc" ]; then echo "FAILED   $path$NEWSUF (it exists and is not a regular file)"; FAILED=1; NWLIST="$NWLIST $path$NEWSUF"; return; fi
  if [ -f "$sc" ] && cmp -s -- "$srcf" "$sc"; then
    echo "pending  $path$NEWSUF (already written, identical to the new version; merge it into your file, then delete it)"
    NEWFILES="$NEWFILES$NL$path$NEWSUF"; return
  fi
  if [ -f "$sc" ]; then
    echo "kept     $path$NEWSUF (an older or edited sidecar differs from the new version and is not overwritten; compare it with $srcf, merge, delete it, then run the refresh again)"
    NEWFILES="$NEWFILES$NL$path$NEWSUF"; return
  fi
  if write_file "$srcf" "$sc" "$mode"; then echo "wrote    $path$NEWSUF"; NEWFILES="$NEWFILES$NL$path$NEWSUF"; WLIST="$WLIST $path$NEWSUF"
  else echo "FAILED   $path$NEWSUF"; FAILED=1; NWLIST="$NWLIST $path$NEWSUF"; fi
}
while IFS="$TAB" read -r cls path srcf mode note; do
  case "$cls" in
    ADD|REPLACE)
      if [ "$cls" = ADD ]; then
        if [ -e "$P/$path" ] || [ -L "$P/$path" ]; then echo "FAILED   $path (it appeared after the plan)"; FAILED=1; NWLIST="$NWLIST $path"; continue; fi
      fi
      if [ "$cls" = REPLACE ] && ! still_proven "$path" "$note"; then
        echo "changed  $path since the plan; treated as MODIFIED"
        N_MOD=$((N_MOD + 1)); write_sidecar "$path" "$srcf" "$mode"; continue
      fi
      if write_file "$srcf" "$P/$path" "$mode"; then echo "wrote    $path"; echo "$path" >>"$WROTE"; WLIST="$WLIST $path"
      else echo "FAILED   $path"; FAILED=1; NWLIST="$NWLIST $path"; fi ;;
    MODIFIED)
      if unsafe_path "$path" || { [ -e "$P/$path" ] && [ ! -f "$P/$path" ]; }; then echo "left     $path (no new version written: $note)"; continue; fi
      write_sidecar "$path" "$srcf" "$mode" ;;
    STALE)
      if still_stale "$path" "$mode" "$srcf"; then
        if rm -f -- "$P/$path" && [ ! -e "$P/$path" ] && [ ! -L "$P/$path" ]; then echo "removed  $path ($note)"; echo "$path" >>"$GONEF"; WLIST="$WLIST $path"
        else echo "FAILED   $path (could not remove it)"; FAILED=1; NWLIST="$NWLIST $path"; fi
      else
        echo "kept     $path (the proof that it is a shipped, unwired file no longer holds; left alone)"; N_MOD=$((N_MOD + 1)); N_KEPT=$((N_KEPT + 1)); echo "$path" >>"$KEPTF"
      fi ;;
  esac
done <"$RES"

if [ "$N_MOD" -gt 0 ] && [ -f "$HJ" ]; then echo "version not bumped: $(waiting_text) (templatecentral_version in .claude/harness.json stays as it is)"; fi

# drop_records <file listing the removed paths>: run inside the project. Deletes the one-line .claude/harness.json entry of each removed path (fixing the comma of the entry before the block end), its .claude/.harness-base copy and its .claude/seeded-paths.txt line.
drop_records() {
  local gone=$1 hj=.claude/harness.json sp=.claude/seeded-paths.txt p tmp
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in *[\"\\]* | *"$TAB"* | /* | *..*) return 1 ;; esac
    [ ! -L "$BASE/$p" ] || return 1
    rm -f -- "$BASE/$p" || return 1
  done <"$gone"
  if [ -f "$hj" ] && [ ! -L "$hj" ]; then
    tmp=$(mktemp "$hj.tmp.XXXXXX") || return 1
    cp -p -- "$hj" "$tmp" || { rm -f -- "$tmp"; return 1; }
    awk -F'\t' '
      FILENAME == ARGV[1] { d[$1] = 1; next }
      { L[++m] = $0; drop[m] = 0
        if (match($0, /"origin_hash": "[0-9a-f]*", "path": "/)) {
          rest = substr($0, RSTART + RLENGTH); q = substr(rest, 1, index(rest, "\"") - 1)
          if (q in d) drop[m] = 1
        } }
      END {
        for (i = 1; i <= m; i++) if (!drop[i]) K[++k] = L[i]
        for (i = 1; i <= k; i++) {
          line = K[i]
          if (i < k && line ~ /"origin_hash": "[0-9a-f]*", "path": "[^"]*" },$/ && K[i + 1] ~ /^  [}]/) sub(/,$/, "", line)
          print line
        }
      }' "$gone" "$hj" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    [ -s "$tmp" ] || { rm -f -- "$tmp"; return 1; }
    mv -- "$tmp" "$hj" || { rm -f -- "$tmp"; return 1; }
  fi
  if [ -f "$sp" ] && [ ! -L "$sp" ]; then
    tmp=$(mktemp "$sp.tmp.XXXXXX") || return 1
    awk 'FILENAME == ARGV[1] { d[$0] = 1; next } !($0 in d)' "$gone" "$sp" >"$tmp" || { rm -f -- "$tmp"; return 1; }
    mv -- "$tmp" "$sp" || { rm -f -- "$tmp"; return 1; }
  fi
}
# shipped_scope <path>: prints the path when it is one the seeded-files exemption can cover (scripts/<name>, .lefthook/ or .claude/).
shipped_scope() {
  case "$1" in
    scripts/*/*) return 0 ;;
    scripts/* | .lefthook/* | .claude/*) printf '%s\n' "$1" ;;
  esac
}
# refresh_records <file listing the written paths> <version or empty>: run inside the project. Replaces the origin_hash of each written path in .claude/harness.json in place, inserts one line for a path with no entry, appends a written shipped path to .claude/seeded-paths.txt (when that file exists, and re-hashes it), and sets the version. The one-line entry shape stays, because seeded-files.sh and gate-ratchet.sh read nothing else.
refresh_records() {
  local wrote=$1 ver=$2 hj=.claude/harness.json sp=.claude/seeded-paths.txt p want have_n mapf tmp paths news
  paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$hj") || return 1
  [ -n "$paths" ] || return 1
  want=$(grep -o '"path":' "$hj" | wc -l) || true
  have_n=$(printf '%s\n' "$paths" | wc -l)
  [ "$((want))" -eq "$((have_n))" ] || return 1
  if [ -f "$sp" ] && [ ! -L "$sp" ]; then
    news=$(while IFS= read -r p; do shipped_scope "$p"; done <"$wrote")
    if [ -n "$news" ]; then
      tmp=$(mktemp "$sp.tmp.XXXXXX") || return 1
      if ! { cat "$sp"; printf '%s\n' "$news"; } | LC_ALL=C sort -u >"$tmp"; then rm -f -- "$tmp"; return 1; fi
      mv -- "$tmp" "$sp" || { rm -f -- "$tmp"; return 1; }
    fi
  fi
  mapf=$(mktemp "$hj.map.XXXXXX") || return 1
  tmp=$(mktemp "$hj.tmp.XXXXXX") || { rm -f -- "$mapf"; return 1; }
  { cat "$wrote"; [ -f "$sp" ] && [ ! -L "$sp" ] && printf '%s\n' "$sp"; true; } | LC_ALL=C sort -u | while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in *[\"\\]* | *"$TAB"* | /* | *..*) exit 1 ;; esac
    [ -f "$p" ] && [ ! -L "$p" ] || continue
    printf '%s\t%s\n' "$p" "$(sha "$p")"
  done >"$mapf" || { rm -f -- "$mapf" "$tmp"; return 1; }
  cp -p -- "$hj" "$tmp" || { rm -f -- "$mapf" "$tmp"; return 1; }
  awk -F'\t' -v ver="$ver" '
    FILENAME == ARGV[1] { h[$1] = $2; ord[++n] = $1; next }
    { L[++m] = $0 }
    END {
      for (i = 1; i <= m; i++) {
        line = L[i]
        if (ver != "" && line ~ /"templatecentral_version": "/) { sub(/"templatecentral_version": "[^"]*"/, "\"templatecentral_version\": \"" ver "\"", line); L[i] = line }
        if (line ~ /"seeded_files": [{]/) inf = 1
        else if (inf && !c && line ~ /^  [}]/) c = i
        if (inf && match(line, /"origin_hash": "[0-9a-f]*", "path": "/)) {
          rest = substr(line, RSTART + RLENGTH); p = substr(rest, 1, index(rest, "\"") - 1)
          seen[p] = 1
          if (p in h) L[i] = substr(line, 1, RSTART - 1) "\"origin_hash\": \"" h[p] "\", \"path\": \"" p substr(rest, length(p) + 1)
        }
      }
      if (!c) exit 2
      for (k = 1; k <= n; k++) if (!(ord[k] in seen)) add++
      for (i = 1; i < c; i++) { line = L[i]; if (i == c - 1 && add > 0 && line !~ /,$/) line = line ","; print line }
      for (k = 1; k <= n; k++) if (!(ord[k] in seen)) { j++; printf "    \"%s\": { \"origin_hash\": \"%s\", \"path\": \"%s\" }%s\n", ord[k], h[ord[k]], ord[k], (j < add ? "," : "") }
      for (i = c; i <= m; i++) print L[i]
    }' "$mapf" "$hj" >"$tmp" || { rm -f -- "$mapf" "$tmp"; return 1; }
  rm -f -- "$mapf"
  [ -s "$tmp" ] || { rm -f -- "$tmp"; return 1; }
  mv -- "$tmp" "$hj" || { rm -f -- "$tmp"; return 1; }
}

# Removed superseded files lose their records, so verify-harness.sh does not report them missing.
if [ -s "$GONEF" ] && ! (cd "$P" && drop_records "$GONEF"); then
  echo "could not drop the records of the removed file(s) from .claude/harness.json (it must hold one entry per line, the shape tc-copy.sh writes); remove their entries by hand"; FAILED=1; NWLIST="$NWLIST .claude/harness.json"
fi

# Refresh the records of the files written, so verify-harness.sh and the next run see them as seeded.
if [ -s "$WROTE" ] && [ -f "$HJ" ]; then
  VER=
  pj=$GEN/../../../.claude-plugin/plugin.json
  [ -f "$pj" ] && VER=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$pj" | head -n 1)
  [ "$N_MOD" -eq 0 ] || VER=
  while IFS= read -r p; do
    if ! write_file "$P/$p" "$P/$BASE/$p" 644; then echo "FAILED   $BASE/$p"; FAILED=1; NWLIST="$NWLIST $BASE/$p"; fi
  done <"$WROTE"
  # The records keep the one-line entry shape tc-copy.sh writes and the seeded-files and gate-ratchet readers require: each hash is replaced in place and a new entry is one inserted line.
  if ! (cd "$P" && refresh_records "$WROTE" "$VER"); then
    echo "could not update .claude/harness.json (it must hold one entry per line, the shape tc-copy.sh writes; rebuild it with the manifest step of phase-4-upgrade.md)"; FAILED=1; NWLIST="$NWLIST .claude/harness.json"
  fi
elif [ -s "$WROTE" ]; then
  echo "no .claude/harness.json: files written, no records updated (kit Step E writes it)."
fi

# Adopt part: an adopted project gets the lines only the adopt route adds, each run, one missing line at a time.
if [ "$ROUTE" = adopt ]; then
  echo "adopt part (tc-copy.sh TC_PART=adopt):"
  if ! TC_STACK=$STACK TC_PART=adopt TC_CI='' bash "$SHARED/tc-copy.sh" "$P"; then
    echo "FAILED   adopt part (the lines it appends were not all written; read the refusal above)"; FAILED=1; NWLIST="$NWLIST adopt-part"
  fi
fi
# A manifest with no route takes the one --route named, so the next refresh reads it instead of asking.
if [ "$RECORD_ROUTE" -eq 1 ]; then
  rtmp=$(mktemp "$HJ.tmp.XXXXXX") || die "cannot create a temp file next to .claude/harness.json"
  if awk -v r="$ROUTE" '/"seeded_files": [{]/ && !d { printf "  \"route\": \"%s\",\n", r; d = 1 } { print } END { exit !d }' "$HJ" >"$rtmp" && [ -s "$rtmp" ] && cp -p -- "$HJ" "$rtmp.m" && cat "$rtmp" >"$rtmp.m" && mv -- "$rtmp.m" "$HJ"; then
    echo "recorded route $ROUTE in .claude/harness.json"
  else
    echo "FAILED   could not record route $ROUTE in .claude/harness.json"; FAILED=1; NWLIST="$NWLIST .claude/harness.json(route)"
  fi
  rm -f -- "$rtmp" "$rtmp.m"
fi

echo "live check:"
bash "$GEN/harness-live.sh" "$P"
LIVE=$?

GBRC=0
if [ "$GB" -eq 1 ]; then
  # The helper that the gates call is copied into the project; an existing different copy is kept and gets a sidecar.
  for gbf in gate-baseline.sh gate-baselined.sh; do
    if [ ! -e "$P/scripts/$gbf" ]; then
      if write_file "$SHARED/template/scripts/$gbf" "$P/scripts/$gbf" 755; then echo "wrote    scripts/$gbf"; else echo "FAILED   scripts/$gbf"; FAILED=1; NWLIST="$NWLIST scripts/$gbf"; fi
    elif ! cmp -s -- "$SHARED/template/scripts/$gbf" "$P/scripts/$gbf"; then
      write_sidecar "scripts/$gbf" "$SHARED/template/scripts/$gbf" 755; GBRC=1
    fi
  done
  if [ "$PRUNE" -eq 1 ]; then GBMODE=prune; else GBMODE=record; fi
  echo "gate baseline ($GBMODE): the project's own lint and type tools run now"
  bash "$GBS" -C "$P" run "$GBMODE" || GBRC=1
  echo "Put .claude/gate-baseline.txt under review: it may only shrink after this change (the gate ratchet refuses growth once the merge base carries scripts/gate-baseline.sh; see harness-refresh.md)."
fi

CMP=0
if [ -n "$BASEDIR" ]; then
  bash "$QB" "$P" --full --label after >"$BD/after.md" || die "baseline after failed"
  echo "baseline compare (before vs after the refresh):"
  bash "$QB" --compare "$BD/before.md" "$BD/after.md"
  CMP=$?
fi

echo "---"
if [ -s "$WROTE" ] && grep -q '\.md$' "$WROTE"; then echo "Run the project's formatter over the written Markdown files: the templates are unformatted."; fi
if [ -n "$NEWFILES" ]; then
  echo "NEEDS YOU: merge each new version into your file, then delete the $NEWSUF file:${NEWFILES}"
  echo "The refresh does not edit AGENTS.md: its line-1 marker and the version line are yours; see harness-refresh.md."
fi
if awk -F "$TAB" '$1 == "MODIFIED" && $2 == ".claude/settings.json" { f = 1 } END { exit !f }' "$RES" && [ -s "$WROTE" ]; then
  GATEW=$(grep -E '^\.claude/(hooks/|verify-harness\.sh$)' "$WROTE" | tr '\n' ' ')
  if [ -n "$GATEW" ]; then
    echo "WAITING FOR MERGE: .claude/settings.json was kept as it is. The refresh wrote ${GATEW% } and the new settings.json is in .claude/settings.json$NEWSUF."
    echo "Until you merge it, .claude/verify-harness.sh and the live check above fail (for example DENY RULE MISSING: Bash(eval *)) and the new hooks are not registered. That is expected, not a broken refresh."
    echo "Next: merge it with bash \"$GEN/harness-merge.sh\" \"$P\" .claude/settings.json (never mv or cp the $NEWSUF file over it), then run: bash .claude/verify-harness.sh && bash \"$GEN/harness-live.sh\" ."
  fi
fi
awk -F "$TAB" '$1 == "SHADOW" { print "NEEDS YOU: " $2 ": " $5 }' "$RES"
if [ -s "$KEPTF" ]; then while IFS= read -r kp; do echo "NEEDS YOU: $kp: kept because the proof changed during the run; run the refresh again"; done <"$KEPTF"; fi
[ "$N_GONE" -eq 0 ] || echo "GONE is not an error: $N_GONE file(s) were seeded by an earlier run and this version no longer seeds them, so the refresh leaves them as they are and deleted nothing. Keep a file that is yours or that your project uses. Delete one by hand only when you do not want it."
if [ "$FAILED" -eq 0 ]; then echo "Review with git diff, then commit the refresh as one change."; fi
if [ "$FAILED" -ne 0 ]; then
  echo "PARTIAL: the tree is partly applied. written:${WLIST:- none}. not written:${NWLIST:- none}."
fi
if [ "$N_MOD" -gt 0 ] && [ "$FAILED" -eq 0 ]; then echo "Exit 1: $(waiting_text a); the refresh itself did not fail."; fi
if [ "$N_MOD" -gt 0 ] || [ "$FAILED" -ne 0 ] || [ "$LIVE" -ne 0 ] || [ "$CMP" -ne 0 ] || [ "$GBRC" -ne 0 ]; then exit 1; fi
exit 0
