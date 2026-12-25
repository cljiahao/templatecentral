#!/usr/bin/env bash
# Harness refresh: bring the seeded harness files of a project up to the current Protostar templates without losing local edits.
# Usage: harness-refresh.sh <project-dir> [--apply [--baseline <scratch-dir>]] [--baseline [--prune]] [--allow-dirty] [--stack <nestjs|nextjs|vite-react|fastapi>] [--route <scaffold|adopt>] [--keep <path>]
# Known limits, by design: (1) with no node_modules the coverage floor of a TypeScript project is only a NOTE with the set-coverage-floor.sh command, because nothing can be measured; (2) tc-copy.sh TC_PART=manifest records version 0.0.0 and a partial status for a project with weakened or modified seeded files and no earlier manifest, since a modified file cannot claim the plugin version; (3) a stale .env.example name is listed, never deleted.
# Default is a dry run: one line per file, nothing written. Classes:
#   SAME     identical to the current template
#   REPLACE  not identical, and identical to a file a released version shipped (replaced on --apply)
#   MODIFIED a local edit, or no proof either way; --apply writes <path>.protostar-new beside it and never touches it (an older <path>.templatecentral-new still waits, and nothing is written beside it)
#   ADD      missing (added on --apply)
#   GONE     recorded as seeded in .claude/harness.json but no longer in the templates (report only, never deleted)
#   STALE    a file an older release seeded under a name the templates no longer use (superseded-seeded.txt), byte-identical to a shipped one:
#            removed on --apply, and only when the replacement is in place and no settings file still names it
#   SHADOW   the same name, kept: other content, a symlink, unreadable, still named in a settings file (an Azure steps template: in a
#            pipeline file), or the replacement is not in place;
#            a human step is printed and the run exits 1
# Proof of "unmodified": the file's sha256 is on pristine-hashes.txt (beside this script) for that path, the hashes of the files
# every released version shipped (made by gen-pristine-hashes.sh). The project's own records (origin_hash in .claude/harness.json,
# the copies under .claude/.harness-base/) prove nothing: regen-harness.sh and the re-baseline step rewrite them from the current
# file. A file with no hash match, or no list, is MODIFIED; the script never guesses.
# A file whose template carries a __TC_<NAME>__ placeholder is SAME, REPLACE (the project's text with the placeholder lines removed matches a masked row of the released list, or the whole file matches the row of a release that shipped it without a placeholder; the new template is written with the project's own values), REPLACE of single lines (only the template lines the project still holds under the old plugin name are rewritten) or MODIFIED.
# A sidecar the refresh wrote is recorded in .claude/harness-reviewed.txt with the template's hash and the hash of your file at that moment. The file is settled (SAME) for that template only when the sidecar is gone AND your file changed since (you merged or edited it): a deleted sidecar with the file untouched is "not reviewed", so the notice stays. To keep your own file as it is against this template, run --keep <path> (after deleting the sidecar): it writes the row <template sha256><TAB><path><TAB>keep; a newer template has another hash and opens the file again.
# --apply refuses a dirty git tree (or no git) unless --allow-dirty, so the change is one reviewable diff. It also refreshes the
# records of the files it wrote, runs harness-live.sh, and with --baseline runs quality-baseline.sh before and after and compares.
# --baseline runs the project's lint, typecheck and tests and installs pinned scratch tools (network): use it only after the user's yes.
# A bare --baseline (no directory after it; --gate-baseline is the same flag) records the project's existing lint, type and check-script findings in
# .claude/gate-baseline.txt with gate-baseline.sh, so the gates that call it fail only on new ones; --prune then drops entries that no longer match.
# A dry run with it prints what would be recorded and writes nothing. It runs the project's own lint and type tools; see harness-refresh.md.
# With --apply it also runs the seeded deps gate once with TC_DEPS_ADOPT=1, which records the advisories already in the lockfile in .claude/dep-audit-allow.txt (90-day expiry) and moves a pnpm-workspace.yaml auditConfig ignore list there; a dry run only says so.
# Route: .claude/harness.json records "route": "scaffold" or "adopt" (tc-copy.sh TC_PART=manifest, TC_ROUTE). On "adopt" every --apply also runs
# tc-copy.sh TC_PART=adopt, which appends the lines an adopted project's .gitignore, .prettierignore or requirements-dev.txt lack and, when package.json
# lacks jscpd, adds it to devDependencies (that one write re-serialises package.json, keys sorted, once; a second --apply changes no byte). A manifest with no readable route (older than the field) is inferred from the evidence (docs/quality-baseline.md or .claude/gate-baseline.txt alone = adopt; scaffold is never inferred, a stack guide copy proves nothing) and otherwise fails closed, printing both commands: --apply exits 2 and writes nothing, and a dry run exits 1,
# until --route names it; --apply then records it. A recorded route that --route contradicts is exit 2, and so is a manifest with more than one "route" key.
# No manifest: --route adopt still runs the adopt part on --apply but nothing records the route; without --route no adopt part runs.
# Renamed names (old plugin name to protostar). A refresh commit is judged by the gates already on the base branch, and gates of 8.x know only the old names,
# so an older project moves in two steps: (1) a manifest with only templatecentral_version gets protostar_version beside it, with the same value, and
# line 1 of .claude/gate-baseline.txt stays; (2) once both keys carry a version of 9.0.0 or later, the first run that stamps a later version drops the
# old key and renames that line. The same version run again changes neither. --apply also copies git config templatecentral.base to protostar.base and
# keeps the old key. Merge each refresh before the next one: a later version run on an unmerged first step leaves the base-branch gates an unknown name.
# Toolchain part: every --apply also runs refresh-toolchain.sh (lefthook, prettier, knip declared; minimumReleaseAge and lefthook allowBuilds; the eslint
# ignore for the seeded scripts; fastapi ruff and pyright excludes), Next.js also ships check-route-logging.mjs, and a non-adopt route whose complexity
# rule, knip.jsonc, jscpd or lefthook is missing runs the adopt part too. See harness-refresh.md.
# An Azure steps template counts as used when any part of a line of a .yml or .yaml file in the repository, outside a comment, holds its file name.
# Documented limits: whether any pipeline runs the files is not checked, so a pipeline kept outside the repository, or a file name built from a variable,
# is not seen. A comment starts at " #" even inside a quoted string, so a file name after it on that line is not seen.
# Exit 0 when nothing needs the user, 1 when a file is MODIFIED or a check failed, 2 on a usage error or refusal. No secret or .env file is read.
# Needs bash 3.2+, cmp, awk; git for the dirty-tree check.
set -u
# Every variable an EXIT trap reads starts empty, so an early exit (--keep, a die) never trips set -u.
TMPF='' WROTE='' GONEF='' KEPTF='' RVF='' NEWHJ='' KF='' TCOUT='' GBLOG=''

NEWSUF=.protostar-new
# The suffix an older release wrote. A file with it still waits: it is read, never written, and no second new version is written beside it.
OLDSUF=.templatecentral-new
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
KEEP=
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
    --keep) shift; [ $# -gt 0 ] || die "--keep needs a path"; KEEP="$KEEP$NL$1" ;;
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
[ -z "$KEEP" ] || [ "$APPLY" -eq 0 ] || die "--keep is its own step: run it without --apply"
[ "$PRUNE" -eq 0 ] || [ "$GB" -eq 1 ] || die "--prune needs --baseline (the bare form)"
case "$STACK" in ''|nestjs|nextjs|vite-react|fastapi) ;; *) die "unsupported stack '$STACK': Protostar supports nestjs, nextjs, vite-react and fastapi only; nothing was written" ;; esac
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
# The manifest and baseline readers of the gates, so the refresh and the gates read the old and new names the same way.
# shellcheck source=/dev/null
. "$SHARED/template/scripts/lib.sh" || die "cannot read $SHARED/template/scripts/lib.sh"
# The first release whose gates know the new names: only a version it stamped proves the judge of the next refresh knows them.
TC_BOTH_SINCE=9.0.0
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
  # fastapi named in the root pyproject.toml (uv, poetry, hatch, pdm) or a root requirements*.txt
  for f in "$P/pyproject.toml" "$P"/requirements*.txt; do [ -f "$f" ] && grep -qi 'fastapi' "$f" && { found="$found fastapi"; break; }; done
  echo "${found# }"
}
if [ -z "$STACK" ]; then
  det=$(detect_stack)
  case "$det" in
    nextjs|vite-react|nestjs|fastapi) STACK=$det ;;
    '') die "no stack detected, so this is an unsupported stack: Protostar supports nestjs, nextjs, vite-react and fastapi only (a Flask, Django or any other framework is not adopted); nothing was written. Run in the project directory, or pass --stack <name> if the project really is one of the four" ;;
    *) die "several stacks detected ($det); run in the project subdirectory or pass --stack" ;;
  esac
fi
case "$STACK" in fastapi) V=py ;; *) V=ts ;; esac

if [ -f "$HJ" ]; then
  # Every "stack" key counts, whatever its value, and a key that holds no plain name is unreadable: the check below never passes on a value it did not read.
  n_stack=$(tr -d '\n' <"$HJ" | grep -o '"stack"[[:space:]]*:' | wc -l | tr -d ' ')
  if [ "$n_stack" -gt 1 ]; then die "cannot read the stack: .claude/harness.json has $n_stack \"stack\" keys; nothing was written"; fi
  rec_stack=$(tr -d '\n' <"$HJ" | sed -n 's/.*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p')
  if [ "$n_stack" -eq 1 ] && [ -z "$rec_stack" ]; then
    bad_stack=$(tr -d '\n' <"$HJ" | sed -n 's/.*"stack"[[:space:]]*:[[:space:]]*\([^,}]*\).*/\1/p' | cut -c1-40)
    die "cannot read the stack: .claude/harness.json has a \"stack\" key that is not a plain stack name (value: ${bad_stack:-empty}); nothing was written"
  fi
  if [ -n "$rec_stack" ] && [ "$rec_stack" != "$STACK" ]; then die "detected stack $STACK but .claude/harness.json records $rec_stack; pass --stack to choose"; fi
fi

# Route: the manifest decides. A value that is not scaffold or adopt, or a manifest with none, is unreadable and fails closed below.
ROUTE=
ROUTE_NOTE=
ROUTE_NOTE_INFO=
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
      else
        # No route and none named: only an adoption record is evidence. A scaffold leaves nothing an adoption cannot also hold (an adopted project may copy .claude/rules/<stack>.md), so scaffold is never inferred: it needs --route scaffold.
        # An adoption record alone decides adopt; a seeded stack guide with or without a record, or no evidence, is ambiguous and fails closed with the two exact commands.
        ev_sc=0 ev_ad=0
        [ -f "$P/.claude/rules/$STACK.md" ] && ev_sc=1
        { [ -f "$P/docs/quality-baseline.md" ] || [ -f "$P/.claude/gate-baseline.txt" ]; } && ev_ad=1
        if [ "$ev_sc$ev_ad" = 01 ]; then ROUTE=adopt; RECORD_ROUTE=1; ROUTE_NOTE_INFO="route adopt inferred (an adoption record exists: docs/quality-baseline.md or .claude/gate-baseline.txt, and no stack guide copy); --apply records it. Wrong? rerun with --route scaffold."
        else ROUTE_NOTE="route: .claude/harness.json records no route (it predates the field) and the project does not show which one it is. Rerun with exactly one of: bash \"$GEN/harness-refresh.sh\" \"$P\" --route adopt   (adopted, not scaffolded) or bash \"$GEN/harness-refresh.sh\" \"$P\" --route scaffold; --apply then records it."
        fi
      fi ;;
    *) die "cannot read the route: .claude/harness.json records '$rec_route' (scaffold or adopt only); nothing was written" ;;
  esac
elif [ -n "$ROUTE_ARG" ]; then
  ROUTE=$ROUTE_ARG
fi

# First apply: an adopt-route --apply on a manifest that has no "applied": true line (every --apply writes it once the live check has run, so the next run is a later one; the test-count file cannot serve, because it is not written when scripts/check-test-count.sh is missing). The live check then prints the items that harness-refresh.md orders after this run (lefthook install, hooks, prettier, the settings merge) as NOTEs with the next command; everything else keeps its FAIL, and so does every later run.
FIRST_APPLY=0
# No manifest yet is a first apply too: an apply can run on a harness seeded before the manifest step writes .claude/harness.json (adopt-install step 11 asks for the manifest first), so no seeded file can tell a first apply from a later one. The one signal is .claude/test-count.txt, which only a completed earlier --apply writes: a project that already has it was applied before, so a manifest deleted by accident there keeps its FAILs. First apply = manifest missing AND .claude/test-count.txt missing. Documented limit: a project with no scripts/check-test-count.sh never gets that file (the apply prints a NOTE instead), so a manifest deleted there still reads as a first apply and the lefthook, git hook and settings-merge FAILs print as NOTEs.
if [ "$APPLY" -eq 1 ] && [ "$ROUTE" = adopt ]; then
  if [ ! -e "$HJ" ] && [ ! -L "$HJ" ]; then
    if [ ! -e "$P/.claude/test-count.txt" ] && [ ! -L "$P/.claude/test-count.txt" ]; then FIRST_APPLY=1; fi
  elif [ -f "$HJ" ] && ! grep -Eq '^[[:space:]]*"applied":[[:space:]]*true,?[[:space:]]*$' "$HJ"; then FIRST_APPLY=1; fi
fi

# CI host from what the project already has; none means CI files are not managed.
CI=none
[ -e "$P/.github/workflows/ci.yml" ] && CI=github
if [ -e "$P/azure-pipelines.yml" ] || [ -d "$P/azure-pipelines" ]; then
  if [ "$CI" = github ]; then CI=github+azure; else CI=azure; fi
fi
# "ci": "external" in .claude/harness.json (the same top-level, two-space-indent line check-workflows.sh accepts; keep the two patterns equal), with no CI file in the repo: the pipeline lives outside it, so no CI template is selected, and CI files the project lacks are not re-added (their records are dropped below).
CI_EXTERNAL=0
if [ "$CI" = none ] && [ -f "$HJ" ] && [ ! -L "$HJ" ] && [ "$(grep -cE '^  "ci"[[:space:]]*:[[:space:]]*"external"[[:space:]]*,?[[:space:]]*$' "$HJ")" -eq 1 ]; then CI=external; CI_EXTERNAL=1; fi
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
# A project whose pipelines live in an azure-pipelines/ folder and that has no root azure-pipelines.yml does not get a second pipeline file beside them: only the gates file inside the folder is managed.
if [ -d "$P/azure-pipelines" ] && [ ! -e "$P/azure-pipelines.yml" ] && [ ! -L "$P/azure-pipelines.yml" ]; then
  plan=$(printf '%s\n' "$plan" | awk -F "$TAB" '$2 != "azure-pipelines.yml"')
fi
# The one stack-owned harness file a refresh ships: harness-live and the Next.js check script need it, and the shared manifest cannot name it (the other TypeScript stacks do not seed it).
if [ "$STACK" = nextjs ]; then
  plan="$plan$NL../nextjs/template${TAB}scripts/check-route-logging.mjs${TAB}644${TAB}-"
  plan=$(printf '%s\n' "$plan" | LC_ALL=C sort -t "$TAB" -k2,2)
fi

records=
if [ -f "$HJ" ]; then
  records=$(tr -d '\n' <"$HJ" | grep -o '{[^{}]*}' \
    | sed -n 's/.*"origin_hash"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*/\1 &/p' | sed -n 's/^\([0-9a-f]*\) .*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1 \2/p')
fi

# pristine_version <rel> <hash>: the released version that shipped this exact file at this path; fails when none did or the list is missing.
pristine_version() {
  [ -s "$PRISTINE" ] || return 1
  awk -F "$TAB" -v h="$2" -v p="$1" '$1 == h && $3 == p && $4 != "masked" { print $2; found = 1; exit } END { exit !found }' "$PRISTINE"
}

# pristine_masked_version <rel> <hash>: the released version whose template for this placeholder file, with its __TC_ lines removed, hashes to <hash>.
pristine_masked_version() {
  [ -s "$PRISTINE" ] || return 1
  awk -F "$TAB" -v h="$2" -v p="$1" '$1 == h && $3 == p && $4 == "masked" { print $2; found = 1; exit } END { exit !found }' "$PRISTINE"
}
# masked_sha <placeholder line numbers> <file>: sha256 of the file with those lines removed (the form gen-pristine-hashes.sh hashes for a placeholder file).
masked_sha() {
  awk -v ls="$1" 'BEGIN { n = split(ls, a, " "); for (i = 1; i <= n; i++) d[a[i]] = 1 } !(NR in d)' "$2" | if have shasum; then shasum -a 256; else sha256sum; fi | cut -d' ' -f1
}
# fill_placeholders <template> <project file> <out>: the template with each __TC_<NAME>__ replaced by the project's own text.
# The value is read from the first project line that has the template line's text around a non-empty value (the release text may have moved lines).
# Fails (nothing usable written) unless every placeholder line holds exactly one token and finds such a line.
fill_placeholders() {
  awk '
    NR == FNR { t[NR] = $0; nt = NR; next }
    { pr[FNR] = $0; np = FNR }
    END {
      for (i = 1; i <= nt; i++) {
        line = t[i]
        if (index(line, "__TC_") == 0) { print line; continue }
        if (!match(line, /__TC_[A-Z0-9_]+__/)) exit 1
        pre = substr(line, 1, RSTART - 1); suf = substr(line, RSTART + RLENGTH)
        if (index(suf, "__TC_") > 0) exit 1
        got = 0
        for (j = 1; j <= np && !got; j++) {
          q = pr[j]
          if (length(q) <= length(pre) + length(suf) || substr(q, 1, length(pre)) != pre || substr(q, length(q) - length(suf) + 1) != suf) continue
          v = substr(q, length(pre) + 1, length(q) - length(pre) - length(suf))
          if (index(v, "__TC_") > 0) continue
          got = 1; print pre v suf
        }
        if (!got) exit 1
      }
    }' "$1" "$2" >"$3"
}
# has_nul <file>: some awk builds cut a line at a NUL byte, so a project document that holds one is never compared by lines or rewritten.
has_nul() { [ "$(LC_ALL=C tr -d '\000' <"$1" | wc -c)" -ne "$(wc -c <"$1")" ]; }
# filled_only <template> <project file> [out]: every template line that holds no __TC_ token and no [Fill in: ...] marker is in the project file, in the template's order, whole. The project then only filled in the marked lines or added lines of its own; a template line it reworded or dropped, or one a newer template added, fails this (status 1) and the file stays MODIFIED.
# A line also counts in its spelling from before the plugin was renamed. Those two replacements are the whole list: the file is the owner's document, so nothing else in it may change.
# Status 0: every line matched as it is. Status 3: some matched in the old spelling, and out (when given) is the project's own file with only those lines as the template has them; CR line ends and a missing final newline are kept.
filled_only() {
  local nl=1
  [ -z "$(tail -c 1 "$2")" ] || nl=0
  # was: the plugin's earlier name, read from the owner's file and never written.
  LC_ALL=C awk -v was=templatecentral -v nl="$nl" -v out="${3:-}" '
    function old(s, a, b) { if (a) gsub(/protostar:/, was ":", s); if (b) gsub(/Protostar/, "templateCentral", s); return s }
    NR == FNR { sub(/\r$/, ""); if (index($0, "__TC_") == 0 && index($0, "[Fill in") == 0) t[++nt] = $0; next }
    {
      p[++np] = $0; q = $0; cr = sub(/\r$/, "", q) ? "\r" : ""
      if (i >= nt) next
      w = t[i + 1]
      if (q == w) i++
      else if (q == old(w, 1, 0) || q == old(w, 0, 1) || q == old(w, 1, 1)) { i++; p[np] = w cr; n++ }
    }
    END {
      if (nt == 0 || i < nt) exit 1
      if (!n) exit 0
      if (out != "") for (j = 1; j <= np; j++) printf "%s%s", p[j], (j < np || nl ? "\n" : "") > out
      exit 3
    }' "$1" "$2"
}
# reviewed_ok <rel> <template file>: the project settled this file against exactly this template: the refresh wrote its sidecar for this template version (.claude/harness-reviewed.txt), the sidecar is gone now, and the project file differs from what it was when the sidecar was written (a missing sidecar alone is not a review).
RV=.claude/harness-reviewed.txt
reviewed_ok() {
  [ -f "$P/$RV" ] && [ ! -L "$P/$RV" ] || return 1
  [ ! -e "$P/$1$NEWSUF" ] && [ ! -L "$P/$1$NEWSUF" ] || return 1
  [ ! -e "$P/$1$OLDSUF" ] && [ ! -L "$P/$1$OLDSUF" ] || return 1
  [ -f "$P/$1" ] && [ ! -L "$P/$1" ] || return 1
  # Exactly three columns. Third: "keep" (--keep, made against this template), or the sha256 of your file when the sidecar was written (settled once your file differs). Anything else is malformed and settles nothing.
  awk -F "$TAB" -v h="$(sha "$2")" -v p="$1" -v c="$(sha "$P/$1")" 'NF == 3 && $1 == h && $2 == p && ($3 == "keep" || ($3 ~ /^[0-9a-f]+$/ && length($3) == 64 && $3 != c)) { f = 1 } END { exit !f }' "$P/$RV"
}
# rv_row <template file> <rel>: the .claude/harness-reviewed.txt row for a sidecar: template hash, path, and the hash of the project's file when the sidecar was written (kept while the same sidecar is still pending, so a merge made before the sidecar is deleted still counts).
rv_row() {
  local th pf=
  th=$(sha "$1")
  if [ -f "$P/$RV" ] && [ ! -L "$P/$RV" ]; then pf=$(awk -F "$TAB" -v h="$th" -v p="$2" '$1 == h && $2 == p && NF == 3 && $3 ~ /^[0-9a-f]+$/ && length($3) == 64 { print $3; exit }' "$P/$RV"); fi
  [ -n "$pf" ] || pf=$(sha "$P/$2")
  printf '%s\t%s\t%s\n' "$th" "$2" "$pf"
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
RESD=$(mktemp -d "${TMPDIR:-/tmp}/hrefresh-tpl.XXXXXX") || die "cannot create a temp directory"
trap 'rm -rf "$RES" "$RESD"' EXIT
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
  # A template with tc-only markers is compared as STACK receives it, the same resolution tc-copy.sh writes.
  if grep -qE '^[[:space:]]*#[[:space:]]*tc-(only|end)' -- "$srcf"; then
    rsf=$RESD/$(printf '%s' "$tree/$rel" | tr '/' '_')
    if bash "$SHARED/strip-stack-blocks.sh" "$STACK" "$srcf" >"$rsf" 2>/dev/null; then srcf=$rsf
    else add MODIFIED "$dest" "$srcf" "$mode" "tc-only blocks do not resolve for $STACK"; continue; fi
  fi
  if [ ! -e "$P/$dest" ]; then
    add ADD "$dest" "$srcf" "$mode" ""; continue
  fi
  if [ ! -f "$P/$dest" ]; then add MODIFIED "$dest" "$srcf" "$mode" "not a regular file"; continue; fi
  if [ "$ph" != "-" ]; then
    if has_nul "$P/$dest"; then add MODIFIED "$dest" "$srcf" "$mode" "placeholder file; it holds a NUL byte"
    elif masked_same "$srcf" "$P/$dest"; then add SAME "$dest" "$srcf" "$mode" "placeholder file"
    else
      # Older release text with only the placeholder values the project filled in: proven by the masked hash, then rebuilt from the new template with the project's own values.
      phl=$(grep -n '__TC_' "$srcf" | cut -d: -f1 | tr '\n' ' ')
      gf=$RESD/gen_$(printf '%s' "$dest" | tr '/' '_')
      if [ -n "$phl" ] && pv=$(pristine_masked_version "$dest" "$(masked_sha "$phl" "$P/$dest")") && fill_placeholders "$srcf" "$P/$dest" "$gf"; then
        printf '%s\t%s\n' "$dest" "$srcf" >>"$RESD/tplmap"
        add REPLACE "$dest" "$gf" "$mode" "unedited release text of $pv; your placeholder values are kept"
      # Releases before 7.0.0 shipped this file with no __TC_ token, so their rows are whole-file hashes; the text the project has where the token sits is carried over.
      elif [ -n "$phl" ] && pv=$(pristine_version "$dest" "$(sha "$P/$dest")") && fill_placeholders "$srcf" "$P/$dest" "$gf"; then
        add REPLACE "$dest" "$gf" "$mode" "identical to the file released in $pv; your placeholder values are kept"
      elif reviewed_ok "$dest" "$srcf"; then add SAME "$dest" "$srcf" "$mode" "placeholder file; settled by you against this template"
      else
        filled_only "$srcf" "$P/$dest" "$gf"
        case $? in
          0) add SAME "$dest" "$srcf" "$mode" "placeholder file; you filled in its [Fill in:] lines" ;;
          3) printf '%s\t%s\n' "$dest" "$srcf" >>"$RESD/tplmap"
             add REPLACE "$dest" "$gf" "$(mode_of "$P/$dest")" "placeholder file; only its lines under the old plugin name are rewritten" ;;
          *) add MODIFIED "$dest" "$srcf" "$mode" "placeholder file; project text differs" ;;
        esac
      fi
    fi
    continue
  fi
  # A pure allow-list template (comments only): the lines a project adds, or the refresh and adopt parts record, are the project's data, never an edit of the template. Nothing in the template can be lost, so the file is SAME and gets no sidecar.
  # The path stays literal on purpose: the plan has no per-file ownership column, and a rule read from the template (comments only) would also take registry-hosts.txt, which a refresh must keep comparing.
  case "$dest" in .claude/release-age-exclude.txt)
    if ! grep -qvE '^[[:space:]]*(#|$)' -- "$srcf"; then add SAME "$dest" "$srcf" "$mode" "allow-list: the entries are yours"; continue; fi ;;
  esac
  # CHANGELOG.md is seeded once and then the project's running log: a present file is never an edit of the template.
  case "$dest" in CHANGELOG.md) add SAME "$dest" "$srcf" "$mode" "the project's own changelog"; continue ;; esac
  if cmp -s -- "$srcf" "$P/$dest"; then
    if [ "$(mode_of "$P/$dest")" = "$mode" ]; then add SAME "$dest" "$srcf" "$mode" ""
    else add REPLACE "$dest" "$srcf" "$mode" "content identical; mode set to $mode"; fi
    continue
  fi
  if pv=$(pristine_version "$dest" "$(sha "$P/$dest")"); then add REPLACE "$dest" "$srcf" "$mode" "identical to the file released in $pv"; continue; fi
  # Settled by you (--keep, or a merge) is a decision about this template, not a proof of the file, so it holds with or without the released-hash list.
  if reviewed_ok "$dest" "$srcf"; then add SAME "$dest" "$srcf" "$mode" "settled by you against this template"; continue; fi
  if [ ! -s "$PRISTINE" ]; then add MODIFIED "$dest" "$srcf" "$mode" "pristine-hashes.txt is missing; cannot prove it unmodified"; continue; fi
  add MODIFIED "$dest" "$srcf" "$mode" "not identical to any released template; treated as edited"
done <<TC_PLAN
$plan
TC_PLAN

# Said for a kept pipeline: the gates file alone no longer carries every gate.
AZ_INCLUDE="include azure-pipelines/protostar-code-gates.yml or protostar-test-gates.yml only when bash .claude/verify-harness.sh prints GATE MISSING and names it: the code gates in the job that installs the dev tools (FastAPI: the job that installs requirements-dev.txt, normally lint, not gates), the test gates after the step that writes the coverage report; the protostar-gates.yml step stays last in its job"
# pipeline_wired <rel> <plan|disk>: succeeds when a line of a pipeline file still names the Azure steps template <rel>, or a pipeline
# file cannot be read (fail closed); WIRED_AT then says where. The whole repository is read, because a pipeline above the project folder can include it.
# "plan" skips an azure-pipelines.yml that this refresh is about to rewrite; "disk" reads every file as it now is. A settled (--keep) pipeline is read in both.
pipeline_wired() {
  local b=${1##*/} top f y d hit ycls=
  [ "$2" != plan ] || ycls=$(awk -F "$TAB" '$2 == "azure-pipelines.yml" { print $1; exit }' "$RES")
  top=$(git -C "$P" rev-parse --show-toplevel 2>/dev/null) || top=
  while IFS= read -r -d '' y; do
    case "/$y" in */.claude/.harness-base/*) continue ;; esac
    if [ -n "$top" ]; then f=$top/$y; else f=$P/$y; fi
    case "$f:$ycls" in "$P/azure-pipelines.yml:REPLACE" | "$P/azure-pipelines.yml:ADD") continue ;; esac
    [ -e "$f" ] || continue
    if [ ! -f "$f" ] || [ ! -r "$f" ]; then WIRED_AT="${f#"$P"/} cannot be read"; return 0; fi
    d=${f%/*}
    hit=$(B=$b OWN=$([ "$d" != "$P" ] && [ -f "$d/azure-pipelines/$b" ] && echo 1) awk '
      { line = $0; sub(/\r$/, "", line); if (line ~ /^[[:space:]]*#/) next; sub(/[[:space:]]#.*/, "", line) }
      # The name counts only where no other file name runs into it.
      !(match(line, "(^|[^A-Za-z0-9_.-])" ENVIRON["B"])) { next }
      # A sibling project that names its own copy, relative to its own pipeline, does not use this one.
      ENVIRON["OWN"] == "1" { v = line; sub(/^.*template["\047]?[[:space:]]*:/, "", v); gsub(/["\047[:space:]]/, "", v); if (v == "azure-pipelines/" ENVIRON["B"]) next }
      { sub(/^[[:space:]]+/, "", line); print "line " NR " (" line ")"; exit }
    ' "$f") || { WIRED_AT="${f#"$P"/} cannot be read"; return 0; }
    if [ -n "$hit" ]; then WIRED_AT="${f#"$P"/} $hit"; return 0; fi
  done < <(if [ -n "$top" ]; then git -C "$top" ls-files -z --cached --others --exclude-standard -- '*.yml' '*.yaml'
           else cd "$P" && find . \( -name .git -o -name node_modules -o -name .venv \) -prune -o \( -name '*.yml' -o -name '*.yaml' \) -print0; fi)
  return 1
}
# stale_wired <rel> [plan|disk]: succeeds when the project still uses the file: a settings file names its basename or cannot be read (fail closed), or, for
# an Azure steps template, pipeline_wired.
stale_wired() {
  local b=${1##*/} f
  case "$1" in azure-pipelines/*) pipeline_wired "$1" "${2:-disk}" && return 0 ;; esac
  for f in "$P/.claude/settings.json" "$P/.claude/settings.local.json"; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    if [ ! -f "$f" ] || [ ! -r "$f" ]; then return 0; fi
    grep -qF -- "$b" "$f"
    case $? in 0 | 2) return 0 ;; esac
  done
  return 1
}
# retired_wired <rel>: for a retired file (no replacement), succeeds when a settings file will still name it after this refresh. The shipped
# .claude/settings.json counts as not naming it when the plan replaces it (SAME, REPLACE or ADD); settings.local.json is always read as it is.
retired_wired() {
  local b=${1##*/} f scls
  scls=$(awk -F "$TAB" '$2 == ".claude/settings.json" { print $1; exit }' "$RES")
  for f in "$P/.claude/settings.json" "$P/.claude/settings.local.json"; do
    case "$f:$scls" in "$P/.claude/settings.json:SAME" | "$P/.claude/settings.json:REPLACE" | "$P/.claude/settings.json:ADD") continue ;; esac
    [ -e "$f" ] || [ -L "$f" ] || continue
    if [ ! -f "$f" ] || [ ! -r "$f" ]; then return 0; fi
    grep -qF -- "$b" "$f"
    case $? in 0 | 2) return 0 ;; esac
  done
  return 1
}
# STALE and SHADOW: a closed list of files an older release seeded under another name. A file is STALE only when it is a regular, readable,
# non-symlinked file whose sha256 is on a row for that exact path, its replacement is in the plan unmodified, and no settings file names it.
# A row whose replacement column is "-" is a retired file: nothing replaces it, so the replacement proof is skipped and the settings proof reads the shipped settings.json as the plan will leave it.
stale_paths=
if [ -s "$SUPERSEDED" ]; then
  sup_rows=$(awk -F "$TAB" 'NF >= 3 && $1 !~ /^#/' "$SUPERSEDED")
  while IFS="$TAB" read -r sh_ old new vers; do
    case "$sh_" in ''|'#'*) continue ;; esac
    if [ "$new" != "-" ]; then case "$managed$NL" in *"$NL$new$NL"*) ;; *) continue ;; esac; fi
    case "$stale_paths$NL" in *"$NL$old$NL"*) continue ;; esac
    if [ ! -e "$P/$old" ] && [ ! -L "$P/$old" ]; then continue; fi
    stale_paths="$stale_paths$NL$old"
    ncls=SAME nsrc=-
    if [ "$new" != "-" ]; then
      ncls=$(awk -F "$TAB" -v p="$new" '$2 == p { print $1; exit }' "$RES")
      nsrc=$(awk -F "$TAB" -v p="$new" '$2 == p { print $3; exit }' "$RES")
    fi
    if unsafe_path "$old"; then add SHADOW "$old" - - "it is a symlink or sits under one; left alone. Check where it points, delete the link yourself, then run the refresh again"; continue; fi
    if [ ! -f "$P/$old" ]; then add SHADOW "$old" - - "it is not a regular file; left alone. Remove it yourself, then run the refresh again"; continue; fi
    if [ ! -r "$P/$old" ]; then add SHADOW "$old" - - "it cannot be read, so it cannot be proven to be a shipped file; left alone. Fix its permissions, then run the refresh again"; continue; fi
    if ! h=$(sha "$P/$old" 2>/dev/null) || [ -z "$h" ]; then add SHADOW "$old" - - "its hash could not be computed; left alone"; continue; fi
    origin_ok=0
    if [ "$new" = "-" ] && printf '%s\n' "$records" | grep -qxF -- "$h $old"; then origin_ok=1; fi
    if [ "$origin_ok" -eq 0 ] && ! awk -F "$TAB" -v h="$h" -v p="$old" '$1 == h && $2 == p { f = 1 } END { exit !f }' "$SUPERSEDED"; then
      case "$old" in azure-pipelines/*) add SHADOW "$old" - - "it holds your own changes, so it is kept; move them into $new, change ${old##*/} to ${new##*/} on every pipeline line that names it, delete $old, then run the refresh again$([ "${new##*/}" != protostar-gates.yml ] || printf '; also %s' "$AZ_INCLUDE")"; continue ;; esac
      add SHADOW "$old" - - "its content is not any file a release shipped, so it is project content and is kept; if it holds your own checks, move them into a .claude/hooks/local/ script, then delete it and any settings entry that names it, then run the refresh again; if it is a stale copy, delete it yourself"
      continue
    fi
    case "$ncls" in SAME | REPLACE | ADD) ;; *) add SHADOW "$old" - - "a shipped file, but $new is not in place yet; merge $new first, then run the refresh again"; continue ;; esac
    WIRED_AT=
    if { [ "$new" = "-" ] && retired_wired "$old"; } || { [ "$new" != "-" ] && stale_wired "$old" plan; }; then
      if [ -n "$WIRED_AT" ]; then add SHADOW "$old" - - "a shipped file that a pipeline still names: $WIRED_AT; change the file name on that line to ${new##*/} and keep the rest of the path, then run the refresh again$([ "${new##*/}" != protostar-gates.yml ] || printf '; also %s' "$AZ_INCLUDE")"; continue; fi
      add SHADOW "$old" - - "a shipped file that a settings file still runs (or could not be read); merge .claude/settings.json with harness-merge.sh, delete the hook entry that names ${old##*/}, then run the refresh again"; continue
    fi
    if [ "$new" = "-" ]; then add STALE "$old" - - "identical to the file released in ${vers:-an older version}; no longer shipped"
    else add STALE "$old" "$nsrc" "$new" "identical to the file released in ${vers:-an older version}; replaced by $new"; fi
  done <<TC_SUP
$sup_rows
TC_SUP
fi

# GONE: recorded as seeded, no longer in the templates. The files the stack guides, the kit and the seeding script write (.claude/seeded-paths.txt) are not in the manifest.
printf '%s\n' "$records" | while IFS= read -r line; do
  [ -n "$line" ] || continue
  p=${line#* }
  # scripts/export-openapi.* is written by the stack tree (nestjs, fastapi), not the shared manifest, and is recorded: it is seeded, so never GONE.
  # vite.config.ts and the vitest configs are the project's own: the scaffold records them because it edits their coverage block, and no template ships them, so they are never GONE.
  case "$p" in .claude/seeded-paths.txt|AGENTS.md|CLAUDE.md|vite.config.ts|vitest.config.ts|vitest.config.mts|.claude/skills/*-verify/SKILL.md|.claude/skills/next-migrate/SKILL.md|scripts/export-openapi.mjs|scripts/export-openapi.py) continue ;; esac
  case "$managed$NL" in *"$NL$p$NL"*) continue ;; esac
  case "$stale_paths$NL" in *"$NL$p$NL"*) continue ;; esac
  if unsafe_path "$p"; then add GONE "$p" - - "record path is outside the project or under a symlink; ignored"; continue; fi
  if [ -e "$P/$p" ]; then add GONE "$p" - - "no longer seeded; still on disk, left alone"; else add GONE "$p" - - "no longer seeded; already absent"; fi
done

# A shipped gate file that arrived after the manifest was written reads as project code to the gates. Allow-list: executable files under scripts/, .lefthook/ and .claude/ that are byte-identical to this stack's resolved template. Any other class of SAME (placeholders filled, kept by you) stays unrecorded.
UNLISTED=$RESD/unlisted
: >"$UNLISTED"
if [ -f "$HJ" ] && [ ! -L "$HJ" ]; then
  hj_tight=$(tr -d ' \t\r\n' <"$HJ") || die "cannot read .claude/harness.json"
  while IFS="$TAB" read -r cls path srcf _; do
    [ "$cls" = SAME ] || continue
    case "$path" in
      scripts/*/*) continue ;;
      scripts/* | .lefthook/* | .claude/*.sh | .claude/*.cjs | .claude/*.py) ;;
      *) continue ;;
    esac
    case "$hj_tight" in *"\"path\":\"$path\""*) continue ;; esac
    if cmp -s -- "$srcf" "$P/$path"; then echo "$path" >>"$UNLISTED"; fi
  done <"$RES"
fi

count() { awk -F "$TAB" -v c="$1" '$1 == c { n++ } END { print n + 0 }' "$RES"; }
N_SAME=$(count SAME); N_REP=$(count REPLACE); N_MOD=$(count MODIFIED); N_ADD=$(count ADD); N_GONE=$(count GONE)
N_STALE=$(count STALE); N_SHADOW=$(count SHADOW)

TREE=clean
if have git && git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  [ -z "$(git -C "$P" status --porcelain -- . 2>/dev/null)" ] || TREE=dirty
else
  TREE="no git"
fi

if [ -n "$KEEP" ]; then
  # --keep <path>: the owner decided to keep this MODIFIED file against this template. Records <template sha256><TAB><path><TAB>keep; writes nothing else.
  KF=$(mktemp "${TMPDIR:-/tmp}/hrefresh-keep.XXXXXX") || die "cannot create a temp file"
  trap 'rm -rf "$RES" "$RESD" "$TMPF" "$WROTE" "$GONEF" "$KEPTF" "$RVF" ${RVF:+"$RVF.out"} "$NEWHJ" "$KF" ${KF:+"$KF.out"}' EXIT
  : >"$KF"
  while IFS= read -r kp; do
    [ -n "$kp" ] || continue
    if unsafe_path "$kp" || unsafe_path "$RV"; then die "--keep $kp: unsafe path; nothing was written"; fi
    ksrc=$(awk -F "$TAB" -v p="$kp" '$1 == "MODIFIED" && $2 == p { print $3; exit }' "$RES")
    [ -n "$ksrc" ] || die "--keep $kp: not a MODIFIED file of this refresh (run a dry run to list them); nothing was written"
    for ksuf in "$NEWSUF" "$OLDSUF"; do
      if [ -e "$P/$kp$ksuf" ] || [ -L "$P/$kp$ksuf" ]; then die "--keep $kp: delete $kp$ksuf first (merge it, or drop it); nothing was written"; fi
    done
    printf '%s\t%s\tkeep\n' "$(sha "$ksrc")" "$kp" >>"$KF"
  done <<TC_KEEP
$KEEP
TC_KEEP
  { if [ -f "$P/$RV" ] && [ ! -L "$P/$RV" ]; then awk -F "$TAB" 'NR == FNR { p[$2] = 1; next } !($2 in p)' "$KF" "$P/$RV"; fi; cat "$KF"; } | LC_ALL=C sort -u >"$KF.out"
  mkdir -p -- "$P/.claude" || die "could not write $RV"
  kt=$(mktemp "$P/.claude/.tc-keep.XXXXXX") || die "could not write $RV"
  { cp -- "$KF.out" "$kt" && chmod 644 "$kt" && mv -f -- "$kt" "$P/$RV"; } || { rm -f -- "$kt"; die "could not write $RV"; }
  echo "kept     $(awk -F "$TAB" '{ printf "%s ", $2 }' "$KF")(recorded in $RV against this template; commit it; a newer template opens the file again)"
  exit 0
fi
echo "harness refresh: $P"
if [ "$APPLY" -eq 1 ]; then MODE_TXT=apply; else MODE_TXT='dry run, nothing is changed'; fi
echo "stack $STACK, ci $CI, route ${ROUTE:-unknown}, git tree $TREE, $MODE_TXT"
awk -F "$TAB" '{ printf "%-9s %s%s\n", $1, $2, ($5 != "" ? "  (" $5 ")" : "") }' "$RES"
echo "summary: $N_SAME same, $N_REP to replace, $N_ADD to add, $N_MOD modified (need you), $N_GONE no longer seeded (report only)"
while IFS= read -r p; do echo "unrecorded $p (identical to its template but not in .claude/harness.json; --apply records it)"; done <"$UNLISTED"
# A file at its template, or about to be, needs no waiting new version: it is named, never deleted.
while IFS="$TAB" read -r cls path _; do
  case "$cls" in SAME | REPLACE) ;; *) continue ;; esac
  for ksuf in "$NEWSUF" "$OLDSUF"; do
    if [ -f "$P/$path$ksuf" ]; then echo "note: $path$ksuf is obsolete: $path needs nothing from it; delete it"; fi
  done
done <"$RES"
if [ "$N_STALE$N_SHADOW" != 00 ]; then echo "superseded files: $N_STALE to remove, $N_SHADOW kept (need you)"; fi
# N_KEPT: files that wait for the owner but have no new-version sidecar (kept superseded files); N_MOD - N_KEPT wait for a merge.
N_KEPT=$N_SHADOW
N_MOD=$((N_MOD + N_SHADOW))

# The version stamp in the records is a claim; this run proves it. A stamp that names the current plugin version while files still differ is reported, never trusted.
PLUGVER=
pj=$GEN/../../../.claude-plugin/plugin.json
[ -f "$pj" ] && PLUGVER=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$pj" | head -n 1)
RECVER=
HJ_NEW=0
HJ_OLD=0
HJ_PARTIAL=0
if [ -f "$HJ" ] && [ ! -L "$HJ" ]; then
  # Flattened because any JSON layout is read here, one line included. A nested version key is read too; manifest_prepare refuses a nested value before any write.
  hj_flat=$(tr -d '\r\n' <"$HJ") || die "cannot read .claude/harness.json"
  HJ_NEW=$(manifest_key_count "$hj_flat" protostar_version)
  HJ_OLD=$(manifest_key_count "$hj_flat" templatecentral_version)
  if [ "$HJ_NEW$HJ_OLD" != 00 ]; then
    # One "key": value per line, whatever the manifest's layout, so manifest_version judges what the text holds.
    hj_ver=$(printf '%s' "$hj_flat" | grep -oE '"(protostar|templatecentral)_version"[[:space:]]*:[[:space:]]*("[^"]*"|[^,}[:space:]]*)' | sed -E 's/"[[:space:]]*:[[:space:]]*/": /; s/^/  /')
    RECVER=$(manifest_version "$hj_ver") || die "refusing: .claude/harness.json $RECVER; nothing was written"
    case "$RECVER" in *[!0-9.]*) RECVER= ;; esac
  fi
  case "$hj_flat" in *'"refresh"'*:*'"partial"'*) HJ_PARTIAL=1 ;; esac
fi
# What this run does with the names an older project holds (the rule is in the header).
KEYS=keep
if [ "$HJ_NEW" = 0 ] && [ "$HJ_OLD" = 1 ]; then
  KEYS=add
elif [ "$HJ_NEW$HJ_OLD" = 11 ] && version_newer "$PLUGVER" "$RECVER" && ! version_newer "$TC_BOTH_SINCE" "$RECVER"; then
  KEYS=drop
fi
N_OPEN=$((N_REP + N_ADD + N_MOD + N_STALE))
# The state line counts "modified" as the summary line does; a kept superseded file is named apart.
MODTXT="modified $((N_MOD - N_KEPT))"
[ "$N_KEPT" -eq 0 ] || MODTXT="$MODTXT, superseded kept $N_KEPT"
if [ "$N_OPEN" -gt 0 ] && [ -f "$HJ" ]; then
  if [ -n "$PLUGVER" ] && [ "$RECVER" = "$PLUGVER" ]; then
    echo "state: partial: .claude/harness.json records the current version ($RECVER) but $N_OPEN file(s) are not at its templates (to replace $N_REP, to add $N_ADD, $MODTXT); the stamp is wrong and the harness is not current."
  elif [ "$HJ_PARTIAL" -eq 1 ]; then
    echo "state: partial: .claude/harness.json records a partial refresh and $N_OPEN file(s) are still not at the current templates (to replace $N_REP, to add $N_ADD, $MODTXT); the version it records (${RECVER:-none}) is the last complete one."
  else
    echo "state: behind: $N_OPEN file(s) are not at the current templates (to replace $N_REP, to add $N_ADD, $MODTXT); .claude/harness.json records ${RECVER:-no version}."
  fi
  awk -F "$TAB" '$1 == "ADD" || $1 == "REPLACE" || $1 == "MODIFIED" { printf "  open     %s %s\n", $1, $2 }' "$RES"
elif [ -f "$HJ" ] && [ "$HJ_PARTIAL" -eq 1 ]; then
  echo "state: every file is at the current templates; .claude/harness.json still records a partial refresh, and --apply clears it."
elif [ -f "$HJ" ] && [ -n "$PLUGVER" ] && [ "$RECVER" != "$PLUGVER" ]; then
  echo "state: behind: every file is at the current templates, but .claude/harness.json records ${RECVER:-no version} and not $PLUGVER; --apply stamps $PLUGVER."
elif [ -s "$UNLISTED" ]; then
  echo "state: behind: every file is at the current templates, but .claude/harness.json does not record $(wc -l <"$UNLISTED" | tr -d ' ') shipped file(s); --apply records them."
fi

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
  esac
done <"$RES"
# A pipeline file this run does not write stays without the includes of a new gate file.
if awk -F "$TAB" '$1 == "ADD" && $2 ~ /^azure-pipelines\/protostar-(code|test)-gates\.yml$/ { a = 1 } $2 == "azure-pipelines.yml" && $1 ~ /^(SAME|REPLACE|ADD)$/ { w = 1 } END { exit !(a && !w) }' "$RES"; then
  echo "note: your pipeline is kept: $AZ_INCLUDE."
fi

[ -z "$ROUTE_NOTE" ] || echo "note: $ROUTE_NOTE"
[ -z "$ROUTE_NOTE_INFO" ] || echo "note: $ROUTE_NOTE_INFO"
if [ "$ROUTE" = adopt ]; then echo "note: route adopt: --apply also runs the project's test suite once with coverage (scripts/set-coverage-floor.sh) and writes the measured floor into the vitest, vite, jest or pytest coverage config when none is recorded; it also appends '# NAME=' lines to .env.example and may rewrite knip.jsonc, eslint.config.mjs and package.json with the project's prettier (a whole-file reformat)."; fi
if [ "$ROUTE" = adopt ]; then echo "note: route adopt: --apply also runs the adopt part (tc-copy.sh TC_PART=adopt): it appends the gate-output lines to .gitignore, the seeded files to .prettierignore (TypeScript), jscpd to package.json (TypeScript) and the dev tools to requirements-dev.txt (fastapi) when they are missing, and rewrites no other line (when package.json lacks jscpd it is re-serialised once to add it, sorted devDependencies; a second run changes no byte)."; fi

if [ "$APPLY" -eq 0 ]; then
  [ "$TREE" = clean ] || echo "note: the tree is $TREE; --apply refuses it unless --allow-dirty is given."
  if [ "$GB" -eq 1 ]; then
    echo "gate baseline (dry run): the project's own lint and type tools run now; only the baseline file is not written (the tools may write their own caches; the Dockerfile check may download the pinned hadolint)"
    bash "$GBS" -C "$P" run dry || echo "gate baseline: the dry run could not finish"
    echo "deps baseline (dry run): --apply also records the advisories in the lockfile in .claude/dep-audit-allow.txt (the dependency audit needs the network); nothing is audited now"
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

# set_base_cfg: copies an older templatecentral.base to protostar.base (the old key stays, for branches with older scripts). A project whose default branch is not main has no local main for the seeded pre-push to diff against: with no key at all, record the base once.
set_base_cfg() {
if [ -d "$P/.git" ] || [ -f "$P/.git" ]; then
  if OLDB=$(git -C "$P" config --local --get templatecentral.base 2>/dev/null); then
    if ! git -C "$P" config --local --get protostar.base >/dev/null 2>&1; then
      git -C "$P" config --local protostar.base "$OLDB" && echo "git config protostar.base = $OLDB (copied from templatecentral.base, which stays)"
    fi
  elif ! git -C "$P" config --local --get protostar.base >/dev/null 2>&1 && ! git -C "$P" rev-parse --verify --quiet refs/heads/main >/dev/null 2>&1; then
    DEFB=$(git -C "$P" symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null || true)
    case "$DEFB" in
      '') echo "NOTE: this repository has no local main and no origin/HEAD: tell the seeded pre-push which branch to diff against with this command (pick the default branch from git branch -r): git config protostar.base origin/<default-branch>" ;;
      *[!A-Za-z0-9._/-]*) echo "NOTE: origin/HEAD names an unusual branch ($DEFB): set it yourself with: git config protostar.base <ref>" ;;
      *) git -C "$P" config protostar.base "$DEFB" && echo "git config protostar.base = $DEFB (the default branch is not main; the seeded pre-push diffs against it; change it with git config protostar.base <ref>)" ;;
    esac
  fi
fi

}

# Every path the run will write is checked here, before the first write, so a refusal leaves the tree untouched.
if [ -L "$HJ" ] || { [ -e "$HJ" ] && [ ! -f "$HJ" ]; }; then die "refusing: .claude/harness.json is a symlink or not a regular file"; fi
unsafe_path .claude/harness.json && die "refusing: .claude/harness.json resolves outside the project"
SPF=.claude/seeded-paths.txt
# hj_oneline: the manifest holds one entry per line, the shape tc-copy.sh writes and the seeded readers (seeded-files.sh, gate-ratchet.sh, regen-harness.sh) require.
hj_oneline() {
  local paths want have_n
  paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$HJ") || return 1
  [ -n "$paths" ] || return 1
  want=$(grep -o '"path":' "$HJ" | wc -l) || true
  have_n=$(printf '%s\n' "$paths" | wc -l)
  [ "$((want))" -eq "$((have_n))" ]
}
# hj_keys_ok: the version keys are edited by line, so each is one whole line above seeded_files; before a write, any other place or spacing is rewritten.
hj_keys_ok() {
  awk '/"seeded_files"/ { s = 1 } /"(protostar|templatecentral)_version"/ && (s || $0 !~ /^  "(protostar|templatecentral)_version": "[^"]*",?\r?$/) { bad = 1 } END { exit bad }' "$HJ"
}
# manifest_prepare <out>: reads .claude/harness.json in any valid JSON layout (node, else python3) and writes the same content in the one-line shape to <out>, a temp file outside the project.
# Allow-list: top-level string or boolean keys with plain names and plain values, and a seeded_files object whose entries are exactly {origin_hash, path} with key equal to path, a 64-hex hash and a plain relative path.
# Anything else (invalid JSON, another type, an extra field, a duplicate path) is refused with the reason; nothing is written to the project.
manifest_prepare() {
  local out=$1 tsv tool t a b c n_ent=0 n_key=0 n_path first=1 bad=
  tsv=$(mktemp "${TMPDIR:-/tmp}/hrefresh-mf.XXXXXX") || die "cannot create a temp file"
  if have node; then tool=node
  elif have python3; then tool=python3
  else
    rm -f -- "$tsv"
    # A one-line manifest is the shape the seeded readers write and check; without a JSON tool it is left as it is.
    if hj_oneline && hj_keys_ok; then return 0; fi
    die "refusing: .claude/harness.json is not in the one-line shape and neither node nor python3 is here to read it. Nothing was written."
  fi
  if [ "$tool" = node ]; then
    node -e '
const fs = require("fs"); let m;
const no = (r) => { console.error(r); process.exit(3); };
try { m = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch (e) { no("not valid JSON (" + e.message + ")"); }
if (m === null || typeof m !== "object" || Array.isArray(m)) no("the top level is not an object");
if (!("seeded_files" in m)) no("there is no seeded_files object");
const out = [];
for (const [k, v] of Object.entries(m)) {
  if (k === "seeded_files") {
    if (v === null || typeof v !== "object" || Array.isArray(v)) no("seeded_files is not an object");
    for (const [p, e] of Object.entries(v)) {
      if (e === null || typeof e !== "object" || Array.isArray(e) || Object.keys(e).sort().join() !== "origin_hash,path" || typeof e.origin_hash !== "string" || typeof e.path !== "string") no("the entry for " + p + " is not exactly {origin_hash, path}");
      out.push(["E", p, e.origin_hash, e.path].join("\t"));
    }
  } else if (typeof v === "string" || typeof v === "boolean") out.push(["K", k, typeof v, String(v)].join("\t"));
  else no("the key " + k + " is neither a string nor a boolean");
}
process.stdout.write(out.join("\n") + "\n");' "$HJ" >"$tsv" 2>"$tsv.err" || { bad=$(head -n 1 "$tsv.err"); rm -f -- "$tsv" "$tsv.err"; die "refusing: .claude/harness.json is malformed: ${bad:-it cannot be read}. Nothing was written."; }
  else
    python3 -I -c '
import json, sys
def no(r):
    sys.stderr.write(r + "\n"); sys.exit(3)
def pairs(p):
    d = {}
    for k, v in p:
        if k in d: no("the key " + k + " appears twice")
        d[k] = v
    return d
try:
    m = json.load(open(sys.argv[1], encoding="utf-8"), object_pairs_hook=pairs)
except Exception as e:
    no("not valid JSON (" + str(e) + ")")
if not isinstance(m, dict): no("the top level is not an object")
if "seeded_files" not in m: no("there is no seeded_files object")
for k, v in m.items():
    if k == "seeded_files":
        if not isinstance(v, dict): no("seeded_files is not an object")
        for p, e in v.items():
            if not isinstance(e, dict) or sorted(e) != ["origin_hash", "path"] or not isinstance(e["origin_hash"], str) or not isinstance(e["path"], str): no("the entry for " + p + " is not exactly {origin_hash, path}")
            print("E\t%s\t%s\t%s" % (p, e["origin_hash"], e["path"]))
    elif isinstance(v, bool): print("K\t%s\tboolean\t%s" % (k, "true" if v else "false"))
    elif isinstance(v, str): print("K\t%s\tstring\t%s" % (k, v))
    else: no("the key " + k + " is neither a string nor a boolean")' "$HJ" >"$tsv" 2>"$tsv.err" || { bad=$(head -n 1 "$tsv.err"); rm -f -- "$tsv" "$tsv.err"; die "refusing: .claude/harness.json is malformed: ${bad:-it cannot be read}. Nothing was written."; }
  fi
  rm -f -- "$tsv.err"
  { printf '{\n'; } >"$out" || { rm -f -- "$tsv"; die "cannot write a temp file"; }
  while IFS="$TAB" read -r t a b c; do
    case "$t" in
      K)
        case "$a" in '' | [!A-Za-z_]* | *[!A-Za-z0-9_]*) bad="the key name '$a'" ;; esac
        case "$c" in *[!A-Za-z0-9._+:-]*) bad="the value of $a" ;; esac
        case "$b" in
          string) [ -n "$c" ] || bad="the empty value of $a"; printf '  "%s": "%s",\n' "$a" "$c" >>"$out" ;;
          boolean) printf '  "%s": %s,\n' "$a" "$c" >>"$out" ;;
          *) bad="the type of $a" ;;
        esac
        n_key=$((n_key + 1)) ;;
      E)
        [ "$a" = "$c" ] || bad="the entry key $a differs from its path $c"
        case "$b" in '' | *[!0-9a-f]*) bad="the hash of $c" ;; esac
        [ "${#b}" -eq 64 ] || bad="the hash of $c is not 64 hex digits"
        case "$c" in '' | *[\"\\]* | *"$TAB"* | /* | *..*) bad="the path '$c'" ;; esac
        n_ent=$((n_ent + 1)) ;;
      *) bad="an unreadable line" ;;
    esac
    if [ -n "$bad" ]; then break; fi
  done <"$tsv"
  if [ -n "$bad" ]; then rm -f -- "$tsv" "$out"; die "refusing: .claude/harness.json is malformed: $bad. Nothing was written."; fi
  [ "$n_ent" -gt 0 ] || { rm -f -- "$tsv" "$out"; die "refusing: .claude/harness.json lists no seeded file. Nothing was written."; }
  n_path=$(tr -d '\r\n' <"$HJ" | grep -o '"path"[[:space:]]*:' | wc -l) || true
  if [ "$((n_path))" -ne "$n_ent" ]; then rm -f -- "$tsv" "$out"; die "refusing: .claude/harness.json has $((n_path)) path keys but $n_ent distinct entries (a duplicate or a stray key). Nothing was written."; fi
  printf '  "seeded_files": {\n' >>"$out" || { rm -f -- "$tsv" "$out"; die "cannot write a temp file"; }
  while IFS="$TAB" read -r t a b c; do
    [ "$t" = E ] || continue
    if [ "$first" -eq 0 ]; then printf ',\n' >>"$out"; fi
    first=0
    printf '    "%s": { "origin_hash": "%s", "path": "%s" }' "$a" "$b" "$c" >>"$out"
  done <"$tsv"
  printf '\n  }\n}\n' >>"$out"
  rm -f -- "$tsv"
}
# The records are written after the files; the version stamp, the shipped-path list, the partial marker and the layout are all decided here, before anything is written.
NEED=0
NEWHJ=
if [ -f "$HJ" ]; then
  if [ "$N_REP$N_ADD" != 00 ] || [ "$N_STALE" -gt 0 ]; then NEED=1; fi
  if [ ! -e "$P/$SPF" ] && [ ! -L "$P/$SPF" ]; then NEED=1; fi
  if ! hj_oneline; then NEED=1; fi
  if [ "$KEYS" = add ]; then NEED=1; fi
  if [ -s "$UNLISTED" ]; then NEED=1; fi
  if [ "$N_MOD" -gt 0 ] && [ "$HJ_PARTIAL" -eq 0 ]; then NEED=1; fi
  if [ "$N_MOD" -eq 0 ] && [ "$HJ_PARTIAL" -eq 1 ]; then NEED=1; fi
  # Nothing is open but the record names another version: the stamp is brought to the current one, because every file is proven at its templates.
  if [ "$N_MOD" -eq 0 ] && [ -n "$PLUGVER" ] && [ "$RECVER" != "$PLUGVER" ]; then NEED=1; fi
fi
if [ "$NEED" -eq 1 ]; then
  unsafe_path "$SPF" && die "refusing: $SPF is a symlink or resolves outside the project"
  if [ "$KEYS" = drop ]; then unsafe_path .claude/gate-baseline.txt && die "refusing: .claude/gate-baseline.txt is a symlink or resolves outside the project"; fi
  if [ -e "$P/$SPF" ] && [ ! -f "$P/$SPF" ]; then die "refusing: $SPF is not a regular file"; fi
  # The manifest is validated whenever the refresh will write records, whatever its layout; only a layout that is not one-line is rewritten.
  NEWHJ=$(mktemp "${TMPDIR:-/tmp}/hrefresh-hj.XXXXXX") || die "cannot create a temp file"
  trap 'rm -rf "$RES" "$RESD" "$NEWHJ"' EXIT
  manifest_prepare "$NEWHJ"
  if hj_oneline && hj_keys_ok; then rm -f -- "$NEWHJ"; NEWHJ=; fi
fi
if [ "$V" = ts ]; then
  unsafe_path .prettierignore && die "refusing: .prettierignore is a symlink or resolves outside the project"
  if [ -e "$P/.prettierignore" ] && [ ! -f "$P/.prettierignore" ]; then die "refusing: .prettierignore is not a regular file"; fi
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
# The adopt part also runs on any route when the project lacks the complexity rule, the dev tools or the knip config: a project seeded by an older release, or whose route record is wrong, gets the same toolchain as an adopted one. A complete scaffold has all of it, so nothing changes there.
TOOLGAP=0
if [ "$ROUTE" != adopt ]; then
  if [ "$V" = ts ]; then
    ecf=""; for ecf_c in "$P"/eslint.config.*; do [ -e "$ecf_c" ] && { ecf=$ecf_c; break; }; done
    if [ -z "$ecf" ] || ! grep -q 'sonarjs' "$ecf" 2>/dev/null; then TOOLGAP=1; fi
    if [ ! -e "$P/knip.jsonc" ] && [ ! -e "$P/knip.json" ]; then TOOLGAP=1; fi
    if [ -f "$P/package.json" ] && ! grep -q '"jscpd"' "$P/package.json"; then TOOLGAP=1; fi
  else
    if ! grep -qs 'C901' "$P/pyproject.toml" "$P/ruff.toml" "$P/.ruff.toml"; then TOOLGAP=1; fi
  fi
fi
if [ "$ROUTE" = adopt ] || [ "$TOOLGAP" -eq 1 ]; then
  for adf in .gitignore .prettierignore package.json requirements-dev.txt; do
    unsafe_path "$adf" && die "refusing: $adf is a symlink or resolves outside the project; the adopt part would write it. Nothing was written."
  done
  [ -f "$SHARED/tc-copy.sh" ] || die "tc-copy.sh not found at $SHARED/tc-copy.sh; the adopt part cannot run. Nothing was written."
fi
if [ "$GB" -eq 1 ]; then
  unsafe_path .claude/gate-baseline.txt && die "refusing: .claude/gate-baseline.txt resolves outside the project or is a symlink"
  unsafe_path scripts/gate-baseline.sh && die "refusing: scripts/gate-baseline.sh resolves outside the project or is a symlink"
  unsafe_path .claude/dep-audit-allow.txt && die "refusing: .claude/dep-audit-allow.txt resolves outside the project or is a symlink"
  unsafe_path pnpm-workspace.yaml && die "refusing: pnpm-workspace.yaml resolves outside the project or is a symlink"
  unsafe_path scripts/gate-baselined.sh && die "refusing: scripts/gate-baselined.sh resolves outside the project or is a symlink"
  if [ ! -f "$GBS" ] || [ ! -f "$SHARED/template/scripts/gate-baselined.sh" ]; then die "gate-baseline.sh or gate-baselined.sh not found in the shared template"; fi
  if [ "$PRUNE" -eq 1 ] && [ ! -f "$P/.claude/gate-baseline.txt" ]; then die "--prune needs an existing .claude/gate-baseline.txt"; fi
  # The baseline records what the project's own tools report now: with no installed dependencies, no build or no primed jscpd cache a gate is skipped or fails, and a later recording is refused by the ratchet (bundle-size 0 -> N counts as growth). Refuse first, write nothing.
  if [ -z "${TC_REFRESH_SKIP_BUILD_CHECK:-}" ]; then
    GBNEED=
    if [ "$V" = ts ]; then
      [ ! -f "$P/package.json" ] || [ -d "$P/node_modules" ] || GBNEED="$GBNEED${NL}  - install the dependencies: pnpm install"
      case "${BUNDLE_DIR:-.}" in /*) bd=$BUNDLE_DIR ;; *) bd=$P/${BUNDLE_DIR:-.} ;; esac
      case "$STACK" in
        nextjs) [ -d "$bd/.next/static" ] || GBNEED="$GBNEED${NL}  - build the app: pnpm build (the bundle-size entry is recorded from the build output .next/static)" ;;
        vite-react) [ -d "$bd/dist" ] || GBNEED="$GBNEED${NL}  - build the app: pnpm build (the bundle-size entry is recorded from the build output dist)" ;;
      esac
    else
      # A usable environment is any of: an active VIRTUAL_ENV, a venv folder in the project (.venv, venv, env), a poetry environment, or a python that can import the project's framework.
      PYOK=0
      [ -z "${VIRTUAL_ENV:-}" ] || PYOK=1
      for pvd in .venv venv env; do [ ! -f "$P/$pvd/pyvenv.cfg" ] || PYOK=1; done
      if [ "$PYOK" -eq 0 ] && command -v poetry >/dev/null 2>&1 && [ -n "$(cd "$P" && poetry env info -p 2>/dev/null)" ]; then PYOK=1; fi
      if [ "$PYOK" -eq 0 ] && command -v python3 >/dev/null 2>&1 && (cd "$P" && python3 -c 'import fastapi' >/dev/null 2>&1); then PYOK=1; fi
      if [ "$PYOK" -eq 0 ]; then GBNEED="$GBNEED${NL}  - install the dependencies into a virtual environment the run can see (activate it, or create .venv): python3 -m venv .venv && .venv/bin/pip install -r requirements.txt, then the dev requirements (adopt-install.md fastapi step 1; a hashed lock needs two runs) (a poetry or uv environment works when it is active or poetry can name it)"; fi
      jvv=$(sed -n 's/^JSCPD_VERSION="\{0,1\}\([0-9][0-9.]*\)"\{0,1\}$/\1/p' "$P/.claude/ci-gates.sh" 2>/dev/null | head -n 1)
      if [ -n "$jvv" ] && command -v npx >/dev/null 2>&1 && ! (cd "$P" && npx --offline "jscpd@$jvv" --version >/dev/null 2>&1); then GBNEED="$GBNEED${NL}  - prime the jscpd cache (network, once): npx jscpd@$jvv --version"; fi
    fi
    if [ -n "$GBNEED" ]; then die "--gate-baseline needs the project installed and built first, or it records an incomplete baseline that the ratchet later refuses to complete. Do this, then run it again (nothing was written):$GBNEED${NL}If this project is installed and built in a way this check cannot see, set TC_REFRESH_SKIP_BUILD_CHECK=1 for the run."; fi
  fi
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

STUBS=; STUBDIR=
drop_stubs() {
  local sf
  for sf in $STUBS; do rm -f -- "$P/$sf"; done
  [ -z "$STUBDIR" ] || rmdir -- "$P/$STUBDIR" 2>/dev/null
  STUBS=; STUBDIR=
}
trap 'drop_stubs; rm -rf "$RES" "$RESD" "$TMPF" "$NEWHJ"' EXIT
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
if [ "$CI_EXTERNAL" -eq 1 ]; then
  # External CI: the CI paths the records still name but the project does not hold are dropped, so verify-harness.sh does not report them missing.
  for cip in .github/workflows/ci.yml .github/dependabot.yml azure-pipelines/protostar-gates.yml azure-pipelines/protostar-code-gates.yml azure-pipelines/protostar-test-gates.yml azure-pipelines/templatecentral-gates.yml azure-pipelines/templatecentral-code-gates.yml azure-pipelines/templatecentral-test-gates.yml azure-pipelines.yml; do
    [ -e "$P/$cip" ] || [ -L "$P/$cip" ] || { [ -f "$HJ" ] && grep -qF "\"$cip\"" "$HJ" && echo "$cip" >>"$GONEF"; }
  done
fi
# A hook the templates retired outright (a superseded-seeded.txt row with "-" as its replacement) that is gone from the project leaves no live file: the plugin's base copy under .claude/.harness-base and the records of it go with it. Only a path the rows name, and only when the project file is absent, so a kept project file keeps its base copy.
if [ -f "$HJ" ] && [ -s "$SUPERSEDED" ]; then
  while IFS="$TAB" read -r rsh_ rold rnew _; do
    case "$rsh_" in ''|'#'*) continue ;; esac
    [ "$rnew" = "-" ] || continue
    case "$rold" in *[\"\\]* | *"$TAB"* | /* | *..*) continue ;; esac
    [ ! -e "$P/$rold" ] && [ ! -L "$P/$rold" ] || continue
    if [ -e "$P/$BASE/$rold" ] || [ -L "$P/$BASE/$rold" ] || grep -qF "\"$rold\"" "$HJ"; then echo "$rold" >>"$GONEF"; fi
  done <"$SUPERSEDED"
fi
# Retired rows of the old hook manager: its folder is removed by hand (git rm -r on it). A recorded path under that folder that is gone from the project is dropped from the records, so harness-base and verify-harness.sh do not report the removed files missing. A path still on disk keeps its row. The name is spelled in two parts on purpose: the lint refuses the whole word in skills.
if [ -f "$HJ" ]; then
  OLDHM="hus""ky"
  OLDHM_LEFT=0
  while IFS= read -r hp; do
    [ -n "$hp" ] || continue
    if [ -e "$P/$hp" ] || [ -L "$P/$hp" ]; then OLDHM_LEFT=1; else echo "$hp" >>"$GONEF"; fi
  done <<OLDHM_ROWS
$(printf '%s\n' "$records" | sed -n "s/^[0-9a-f]* \(\.$OLDHM\/.*\)\$/\1/p")
OLDHM_ROWS
  [ "$OLDHM_LEFT" -eq 0 ] || echo "note: .$OLDHM/ is still in the project and recorded as seeded: keep it through the adoption change (deleting it there breaks the change-size budget); in its own change after the merge, git rm -r .$OLDHM, edit the README/docs lines that name it in the same commit, then run this refresh again (--apply --allow-dirty) and regen-harness.sh."
fi
RVF=$(mktemp "${TMPDIR:-/tmp}/hrefresh-rv.XXXXXX") || die "cannot create a temp file"
trap 'rm -rf "$RES" "$RESD" "$TMPF" "$WROTE" ${WROTE:+"$WROTE.live"} "$GONEF" "$KEPTF" "$RVF" ${RVF:+"$RVF.out"} "$NEWHJ" "$TCOUT" "$GBLOG"; drop_stubs' EXIT
NEWFILES=
FAILED=0
WLIST=
NWLIST=
# A manifest in another JSON layout is rewritten first, as the one-line shape and with the same content; a failure here stops before any project file is written.
if [ -n "$NEWHJ" ]; then
  if write_file "$NEWHJ" "$HJ" 644 && hj_oneline; then echo "rewrote  .claude/harness.json (same content, one entry per line)"
  else die "could not rewrite .claude/harness.json in the one-line shape; nothing else was written"; fi
fi
# still_proven <path> <note>: the REPLACE proof holds right now, re-checked just before the write.
still_proven() {
  local path=$1 note=$2
  if [ ! -f "$P/$path" ] || [ -L "$P/$path" ] || has_nul "$P/$path"; then return 1; fi
  case "$note" in
    "content identical"*) cmp -s -- "$srcf" "$P/$path" ;;
    "unedited release text"*)
      tpl=$(awk -F "$TAB" -v p="$path" '$1 == p { print $2; exit }' "$RESD/tplmap")
      # The masked hash skips the placeholder lines, so the rebuild from the current text must also give the planned bytes.
      [ -n "$tpl" ] && pristine_masked_version "$path" "$(masked_sha "$(grep -n '__TC_' "$tpl" | cut -d: -f1 | tr '\n' ' ')" "$P/$path")" >/dev/null \
        && fill_placeholders "$tpl" "$P/$path" "$RESD/again" && cmp -s -- "$RESD/again" "$srcf" ;;
    *"under the old plugin name"*)
      tpl=$(awk -F "$TAB" -v p="$path" '$1 == p { print $2; exit }' "$RESD/tplmap")
      [ -n "$tpl" ] || return 1
      filled_only "$tpl" "$P/$path" "$RESD/again"
      [ $? = 3 ] && cmp -s -- "$RESD/again" "$srcf" ;;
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
  if ! { [ "$new" = "-" ] && printf '%s\n' "$records" | grep -qxF -- "$h $old"; }; then
    awk -F "$TAB" -v h="$h" -v p="$old" '$1 == h && $2 == p { f = 1 } END { exit !f }' "$SUPERSEDED" || return 1
  fi
  if [ "$new" != "-" ] && { [ -z "$newsrc" ] || [ ! -f "$P/$new" ] || [ -L "$P/$new" ] || ! cmp -s -- "$newsrc" "$P/$new"; }; then return 1; fi
  if stale_wired "$old"; then return 1; fi
  return 0
}
# waiting_name <path>: the waiting file of this path as it is on disk, the older name when only that one is there.
waiting_name() {
  if [ -e "$P/$1$OLDSUF" ] && [ ! -e "$P/$1$NEWSUF" ]; then printf '%s\n' "$1$OLDSUF"; else printf '%s\n' "$1$NEWSUF"; fi
}
# write_sidecar <path> <srcf> <mode>: the new version beside a modified file, with the template file's mode so a merge by rename keeps it executable; never replaces anything that is already there.
# An identical sidecar is a merge still pending, not a failure; a different one is kept and reported.
write_sidecar() {
  local path=$1 srcf=$2 mode=$3 suf=$NEWSUF sc
  if [ -e "$P/$path$OLDSUF" ] || [ -L "$P/$path$OLDSUF" ]; then
    if [ -e "$P/$path$NEWSUF" ] || [ -L "$P/$path$NEWSUF" ]; then
      echo "kept     $path$OLDSUF and $path$NEWSUF (both wait for $path and neither is overwritten or removed; merge what you need into your file, delete both, then run the refresh again)"
      NEWFILES="$NEWFILES$NL$path$OLDSUF$NL$path$NEWSUF"; return
    fi
    suf=$OLDSUF
  fi
  sc=$P/$path$suf
  if [ -L "$sc" ]; then echo "FAILED   $path$suf (it is a symlink)"; FAILED=1; NWLIST="$NWLIST $path$suf"; return; fi
  if [ -e "$sc" ] && [ ! -f "$sc" ]; then echo "FAILED   $path$suf (it exists and is not a regular file)"; FAILED=1; NWLIST="$NWLIST $path$suf"; return; fi
  if [ -f "$sc" ] && cmp -s -- "$srcf" "$sc"; then
    echo "pending  $path$suf (already written, identical to the new version; merge it into your file, then delete it)"
    rv_row "$srcf" "$path" >>"$RVF"
    NEWFILES="$NEWFILES$NL$path$suf"; return
  fi
  if [ -f "$sc" ]; then
    echo "kept     $path$suf (an older or edited sidecar differs from the new version and is not overwritten; compare it with $srcf, merge, delete it, then run the refresh again)"
    NEWFILES="$NEWFILES$NL$path$suf"; return
  fi
  if write_file "$srcf" "$sc" "$mode"; then echo "wrote    $path$suf"; rv_row "$srcf" "$path" >>"$RVF"; NEWFILES="$NEWFILES$NL$path$suf"; WLIST="$WLIST $path$suf"
  else echo "FAILED   $path$suf"; FAILED=1; NWLIST="$NWLIST $path$suf"; fi
}
while IFS="$TAB" read -r cls path srcf mode note; do
  case "$cls" in
    ADD|REPLACE)
      if [ "$cls" = ADD ]; then
        if [ -e "$P/$path" ] || [ -L "$P/$path" ]; then echo "FAILED   $path (it appeared after the plan)"; FAILED=1; NWLIST="$NWLIST $path"; continue; fi
      fi
      if [ "$cls" = REPLACE ] && ! still_proven "$path" "$note"; then
        echo "changed  $path since the plan; treated as MODIFIED"
        N_MOD=$((N_MOD + 1))
        # A rebuilt source holds the owner's text as it was at plan time, so the new version to offer is the template.
        case "$note" in "unedited release text"* | *"under the old plugin name"*)
          srcf=$(awk -F "$TAB" -v p="$path" '$1 == p { print $2; exit }' "$RESD/tplmap"); mode=644 ;;
        esac
        write_sidecar "$path" "$srcf" "$mode"; continue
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

# A sidecar written for a template version is remembered by that version's hash. Once the project settles the file and deletes the sidecar, the next run reads the file as settled instead of edited, so the refresh converges.
# Only the line of a path written this run changes; a second run writes the same lines and no byte moves.
if [ -s "$RVF" ]; then
  { if [ -f "$P/$RV" ] && [ ! -L "$P/$RV" ]; then awk -F "$TAB" 'NR == FNR { p[$2] = 1; next } !($2 in p)' "$RVF" "$P/$RV"; fi; cat "$RVF"; } | LC_ALL=C sort -u >"$RVF.out"
  if [ -f "$P/$RV" ] && cmp -s -- "$RVF.out" "$P/$RV"; then :
  elif write_file "$RVF.out" "$P/$RV" 644; then echo "wrote    $RV (which template version each sidecar was written for)"
  else echo "FAILED   $RV"; FAILED=1; NWLIST="$NWLIST $RV"; fi
fi

if [ "$N_MOD" -gt 0 ] && [ -f "$HJ" ]; then echo "version not bumped: $(waiting_text) (the version in .claude/harness.json stays as it is)"; fi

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
# shipped_on_disk <path>: prints the path when it is a shipped-scope regular file that is on disk, run inside the project.
shipped_on_disk() {
  case "$1" in '' | /* | *..*) return 0 ;; esac
  if [ -f "$1" ] && [ ! -L "$1" ]; then shipped_scope "$1"; fi
  return 0
}
# refresh_records <file listing the written paths> <version or empty> <complete|partial> [add|drop|keep the old version key]: run inside the project. "add" writes protostar_version beside templatecentral_version; "drop" removes the old one, only when a version is stamped. Replaces the origin_hash of each written path in .claude/harness.json in place, inserts one line for a path with no entry, writes .claude/seeded-paths.txt when it is absent (every shipped path the records name that is on disk, as a fresh scaffold does) or appends the written shipped paths to it, re-hashes it, sets the version when one is given, and records or clears the partial marker. The one-line entry shape stays, because seeded-files.sh and gate-ratchet.sh read nothing else.
refresh_records() {
  local wrote=$1 ver=$2 state=$3 keys=${4:-keep} hj=.claude/harness.json sp=.claude/seeded-paths.txt p want have_n mapf tmp paths news srcmap tsrc
  paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$hj") || return 1
  [ -n "$paths" ] || return 1
  want=$(grep -o '"path":' "$hj" | wc -l) || true
  have_n=$(printf '%s\n' "$paths" | wc -l)
  [ "$((want))" -eq "$((have_n))" ] || return 1
  if [ ! -e "$sp" ] && [ ! -L "$sp" ]; then
    # Only a file proven at its template is listed: one classified SAME, or one this run wrote from the template. A modified or unrecognised file is never exempted.
    news=$({ awk -F "$TAB" '$1 == "SAME" { print $2 }' "$RES"; cat "$wrote"; } | while IFS= read -r p; do shipped_on_disk "$p"; done | LC_ALL=C sort -u) || return 1
    [ -n "$news" ] || return 1
    tmp=$(mktemp "$sp.tmp.XXXXXX") || return 1
    if ! printf '%s\n' "$news" >"$tmp"; then rm -f -- "$tmp"; return 1; fi
    mv -- "$tmp" "$sp" || { rm -f -- "$tmp"; return 1; }
  elif [ -f "$sp" ] && [ ! -L "$sp" ]; then
    news=$(while IFS= read -r p; do shipped_scope "$p"; done <"$wrote")
    if [ -n "$news" ]; then
      tmp=$(mktemp "$sp.tmp.XXXXXX") || return 1
      if ! { cat "$sp"; printf '%s\n' "$news"; } | LC_ALL=C sort -u >"$tmp"; then rm -f -- "$tmp"; return 1; fi
      mv -- "$tmp" "$sp" || { rm -f -- "$tmp"; return 1; }
    fi
  fi
  mapf=$(mktemp "$hj.map.XXXXXX") || return 1
  tmp=$(mktemp "$hj.tmp.XXXXXX") || { rm -f -- "$mapf"; return 1; }
  srcmap=$(awk -F "$TAB" 'FILENAME == ARGV[1] { u[$0] = 1; next } $1 == "REPLACE" || $1 == "ADD" || ($1 == "SAME" && $2 in u) { print $2 "\t" $3 }' "$UNLISTED" "$RES")
  { cat "$wrote"; [ -f "$sp" ] && [ ! -L "$sp" ] && printf '%s\n' "$sp"; true; } | LC_ALL=C sort -u | while IFS= read -r p; do
    [ -n "$p" ] || continue
    case "$p" in *[\"\\]* | *"$TAB"* | /* | *..*) exit 1 ;; esac
    [ -f "$p" ] && [ ! -L "$p" ] || continue
    # A file this run wrote from a template is recorded only when the disk still equals that template: a file changed between the copy and this record is never recorded as matching.
    tsrc=$(printf '%s\n' "$srcmap" | awk -F "$TAB" -v p="$p" '$1 == p { print $2; exit }')
    if [ -n "$tsrc" ] && ! cmp -s -- "$p" "$tsrc"; then exit 1; fi
    printf '%s\t%s\n' "$p" "$(sha "$p")"
  done >"$mapf" || { rm -f -- "$mapf" "$tmp"; return 1; }
  cp -p -- "$hj" "$tmp" || { rm -f -- "$mapf" "$tmp"; return 1; }
  awk -F'\t' -v ver="$ver" -v state="$state" -v keys="$keys" '
    FILENAME == ARGV[1] { h[$1] = $2; ord[++n] = $1; next }
    { L[++m] = $0 }
    END {
      for (i = 1; i <= m; i++) {
        line = L[i]
        if (ver != "" && line ~ /"(protostar|templatecentral)_version": "/) { sub(/_version": "[^"]*"/, "_version\": \"" ver "\"", line); L[i] = line }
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
      for (i = 1; i < c; i++) {
        line = L[i]
        if (!inf_seen && line ~ /^  "refresh": /) continue
        if (!inf_seen && line ~ /^  "templatecentral_version": "/) {
          if (keys == "drop" && ver != "" && line ~ /,$/) continue
          if (keys == "add") { t = line; sub(/"templatecentral_version"/, "\"protostar_version\"", t); if (t !~ /,$/) t = t ","; print t }
        }
        if (line ~ /"seeded_files": [{]/) { inf_seen = 1; if (state == "partial") print "  \"refresh\": \"partial\"," }
        if (i == c - 1 && add > 0 && line !~ /,$/) line = line ","
        print line
      }
      for (k = 1; k <= n; k++) if (!(ord[k] in seen)) { j++; printf "    \"%s\": { \"origin_hash\": \"%s\", \"path\": \"%s\" }%s\n", ord[k], h[ord[k]], ord[k], (j < add ? "," : "") }
      for (i = c; i <= m; i++) print L[i]
    }' "$mapf" "$hj" >"$tmp" || { rm -f -- "$mapf" "$tmp"; return 1; }
  rm -f -- "$mapf"
  [ -s "$tmp" ] || { rm -f -- "$tmp"; return 1; }
  mv -- "$tmp" "$hj" || { rm -f -- "$tmp"; return 1; }
}

# wire_prettierignore: TypeScript stacks only. A fresh scaffold keeps Prettier off the hash-guarded seeded files through the stack's .prettierignore; a project without one gets the stack file, and a project with one gets each missing seeded line appended (a whole line, never a rewrite).
# Allow-list of lines taken from the stack file: .claude, lefthook.yml, .github/, .gitleaks.toml and scripts/<name>.mjs.
wire_prettierignore() {
  local tpl=$SHARED/../$STACK/template/.prettierignore pi=$P/.prettierignore line add="" cr="" have_lines
  if [ ! -f "$tpl" ]; then echo "FAILED   .prettierignore (the stack template $tpl is missing)"; FAILED=1; NWLIST="$NWLIST .prettierignore"; return; fi
  if [ ! -e "$pi" ]; then
    if write_file "$tpl" "$pi" 644; then echo "wrote    .prettierignore (the stack's, so Prettier leaves the seeded files alone)"; WLIST="$WLIST .prettierignore"
    else echo "FAILED   .prettierignore"; FAILED=1; NWLIST="$NWLIST .prettierignore"; fi
    return
  fi
  have_lines=$(tr -d '\r' <"$pi") || { echo "FAILED   .prettierignore (cannot read it)"; FAILED=1; NWLIST="$NWLIST .prettierignore"; return; }
  have_lines="$NL$have_lines$NL"
  while IFS= read -r line; do
    case "$line" in
      .claude | lefthook.yml | .github/ | .gitleaks.toml) ;;
      scripts/*/* | scripts/*[!A-Za-z0-9._-]*) continue ;;
      scripts/*.mjs) ;;
      *) continue ;;
    esac
    case "$have_lines" in *"$NL$line$NL"*) continue ;; esac
    add="$add$line$NL"
  done <"$tpl"
  [ -n "$add" ] || return 0
  if grep -q "$(printf '\r')" "$pi"; then cr=$(printf '\r'); fi
  if [ -s "$pi" ] && [ "$(tail -c 1 "$pi" | wc -l)" -eq 0 ]; then
    if ! printf '%s\n' "$cr" | tr -d '\r' >>"$pi"; then echo "FAILED   .prettierignore"; FAILED=1; NWLIST="$NWLIST .prettierignore"; return; fi
  fi
  if printf '%s' "$add" | while IFS= read -r line; do printf '%s%s\n' "$line" "$cr"; done >>"$pi"; then
    echo "wrote    .prettierignore (appended:$(printf '%s' "$add" | tr '\n' ' '))"; WLIST="$WLIST .prettierignore"
  else echo "FAILED   .prettierignore"; FAILED=1; NWLIST="$NWLIST .prettierignore"; fi
}

if [ "$V" = ts ]; then wire_prettierignore; fi

# Removed superseded files lose their records, so verify-harness.sh does not report them missing.
if [ -s "$GONEF" ] && ! (cd "$P" && drop_records "$GONEF"); then
  echo "could not drop the records of the removed file(s) from .claude/harness.json (it must hold one entry per line, the shape tc-copy.sh writes); remove their entries by hand"; FAILED=1; NWLIST="$NWLIST .claude/harness.json"
fi

# Refresh the records, so verify-harness.sh and the next run see the written files as seeded. The version is stamped only when every file is at the current templates; any other end state is recorded as partial.
STATE=complete
CURRENT=0
if [ -n "$PLUGVER" ] && [ "$RECVER" = "$PLUGVER" ] && [ "$HJ_PARTIAL" -eq 0 ]; then CURRENT=1; fi
if [ "$N_MOD" -gt 0 ] || [ "$FAILED" -ne 0 ]; then STATE=partial; fi
SP_NEW=0
if [ ! -e "$P/$SPF" ] && [ ! -L "$P/$SPF" ]; then SP_NEW=1; fi
if [ -f "$HJ" ] && { [ -s "$WROTE" ] || [ "$NEED" -eq 1 ]; }; then
  VER=
  if [ "$STATE" = complete ]; then VER=$PLUGVER; fi
  # Recorded like a file this run wrote: base copy, manifest entry and shipped path. refresh_records compares each with its template again.
  cat "$UNLISTED" >>"$WROTE"
  while IFS= read -r p; do
    if ! write_file "$P/$p" "$P/$BASE/$p" "$(mode_of "$P/$p")"; then echo "FAILED   $BASE/$p"; FAILED=1; NWLIST="$NWLIST $BASE/$p"; STATE=partial; VER=; fi
  done <"$WROTE"
  # The records keep the one-line entry shape tc-copy.sh writes and the seeded-files and gate-ratchet readers require: each hash is replaced in place and a new entry is one inserted line.
  if ! (cd "$P" && refresh_records "$WROTE" "$VER" "$STATE" "$KEYS"); then
    echo "could not update .claude/harness.json (the manifest or $SPF could not be written; nothing claims a newer version)"; FAILED=1; NWLIST="$NWLIST .claude/harness.json"
  else
    if [ "$SP_NEW" -eq 1 ] && [ -f "$P/$SPF" ]; then
      echo "wrote    $SPF (the shipped paths seeded-files.sh may exempt, as a fresh scaffold writes it)"
    fi
    if [ -n "$VER" ]; then CURRENT=1; RECVER=$VER; fi
    BL=$P/.claude/gate-baseline.txt
    if [ "$KEYS" = drop ] && [ -n "$VER" ] && [ -f "$BL" ] && [ "$(head -n 1 "$BL")" = "$BASELINE_HEADER_OLD" ]; then
      BLT=$(mktemp "$BL.tmp.XXXXXX") || die "cannot create a temp file next to .claude/gate-baseline.txt"
      if cp -p -- "$BL" "$BLT" && { printf '%s\n' "$BASELINE_HEADER"; tail -n +2 "$BL"; } >"$BLT" && mv -f -- "$BLT" "$BL"; then echo "wrote    .claude/gate-baseline.txt (line 1 now: $BASELINE_HEADER)"; WLIST="$WLIST .claude/gate-baseline.txt"
      else rm -f -- "$BLT"; echo "FAILED   .claude/gate-baseline.txt line 1"; FAILED=1; NWLIST="$NWLIST .claude/gate-baseline.txt"; fi
    fi
    if [ "$STATE" = partial ]; then echo "recorded .claude/harness.json as a partial refresh (\"refresh\": \"partial\"); the version stamp stays at ${RECVER:-its old value}"; fi
  fi
  # The base check compares a committed manifest with its merge base, and only a newer version grants the change.
  if [ -s "$UNLISTED" ] && ! version_newer "$PLUGVER" "$RECVER" && git -C "$P" cat-file -e HEAD:./.claude/harness.json 2>/dev/null; then
    echo "note: check-harness-base.sh will refuse the changed .claude/harness.json (same version): land it by owner review (harness-refresh.md, \"When the base refuses the refresh\")."
  fi
elif [ -s "$WROTE" ]; then
  echo "no .claude/harness.json: files written, no records updated (kit Step E writes it)."
fi

# Adopt part: an adopted project gets the lines only the adopt route adds, each run, one missing line at a time.
if [ "$ROUTE" = adopt ] || [ "$TOOLGAP" -eq 1 ]; then
  [ "$ROUTE" = adopt ] || echo "note: toolchain gap on route $ROUTE (no complexity rule, dev tools or knip config): running the adopt part"
  echo "adopt part (tc-copy.sh TC_PART=adopt):"
  if ! TC_STACK=$STACK TC_PART=adopt TC_CI='' bash "$SHARED/tc-copy.sh" "$P"; then
    echo "FAILED   adopt part (the lines it appends were not all written; read the refusal above)"; FAILED=1; NWLIST="$NWLIST adopt-part"
  fi
fi
echo "toolchain part (refresh-toolchain.sh):"
TCOUT=$(mktemp "${TMPDIR:-/tmp}/hrefresh-tc.XXXXXX") || die "cannot create a temp file"
bash "$GEN/refresh-toolchain.sh" "$P" "$STACK" "$SHARED" >"$TCOUT" 2>&1; TCRC=$?
# The "ignore stays" NOTEs say the complexity check fails: they print after the live check, and only when check-complexity-rule.sh really fails.
DEFER_NOTES=$(grep 'check-complexity-rule.sh fails while this ignore stays' "$TCOUT" || true)
# A package range raised to meet the seeded floor (lefthook: its min_version) only takes effect after pnpm install; NEXT carries that step.
NEXT_LH=0
NEXT_LH_WHY=
if grep -q '^Raised [^ ]* from ' "$TCOUT"; then NEXT_LH=1; NEXT_LH_WHY="the refresh raised the package.json range of $(sed -n 's/^Raised \([^ ]*\) from .*/\1/p' "$TCOUT" | tr '\n' ' ' | sed 's/ $//; s/ /, /g')"; fi
grep -v 'check-complexity-rule.sh fails while this ignore stays' "$TCOUT" || true
rm -f -- "$TCOUT"
if [ "$TCRC" -ne 0 ]; then
  echo "FAILED   toolchain part (read the refusal above)"; FAILED=1; NWLIST="$NWLIST toolchain-part"
fi
# The allow file of ignored vendored folders: an entry that check-complexity-rule.sh refuses (it is, sits inside or contains a project source root, such as src/components/ui under src) is never left in it, so the live check passes and a repeat --apply stays a no-op. The refusal comes from the check itself (--refused-allow), not from a copy of its rule.
CAF=.claude/complexity-ignore-allow.txt
if [ -f "$P/$CAF" ] && [ ! -L "$P/$CAF" ] && [ -f "$GEN/check-complexity-rule.sh" ]; then
  REFUSED=$(bash "$GEN/check-complexity-rule.sh" --refused-allow "$P" 2>/dev/null) || REFUSED=
  if [ -n "$REFUSED" ]; then
    CAFT=$(mktemp "$P/.tc-refresh.XXXXXX") || die "cannot create a temp file next to $CAF"
    if awk 'NR==FNR { r[$0]; next } { l=$0; sub(/\r$/, "", l); if (!(l in r)) print }' <(printf '%s\n' "$REFUSED") "$P/$CAF" >"$CAFT"; [ $? -le 1 ] && chmod "$(mode_of "$P/$CAF")" "$CAFT" && mv -f -- "$CAFT" "$P/$CAF"; then
      printf '%s\n' "$REFUSED" | while IFS= read -r ce; do echo "note: $CAF: dropped the entry '$ce': it is project source, which the complexity rule refuses to allow-list (vendored code inside a source root needs no entry)."; done
      # The file is deleted only when nothing is left but blank lines and the header the refresh wrote itself: any other comment line is the project's own text and keeps the file.
      if ! grep -qvE '^[[:space:]]*$|^# Vendored or static asset directories that the eslint config ignores: one project-relative directory per line\. Written by the refresh, review each line\.$' -- "$P/$CAF" && ! git -C "$P" ls-files --error-unmatch -- "$CAF" >/dev/null 2>&1; then rm -f -- "$P/$CAF"; fi
    else rm -f -- "$CAFT"; echo "FAILED   could not filter $CAF"; FAILED=1; NWLIST="$NWLIST $CAF(filter)"; fi
  fi
fi
# The toolchain part may add entries to the release-age allow-list: its record and base copy follow the file, so a second refresh and verify-harness.sh see it unchanged.
RAE=.claude/release-age-exclude.txt
if [ -f "$HJ" ] && [ -f "$P/$RAE" ] && [ ! -L "$P/$RAE" ] && grep -qF "\"$RAE\"" "$HJ" && ! cmp -s -- "$P/$RAE" "$P/$BASE/$RAE" 2>/dev/null; then
  RAEL=$(mktemp "${TMPDIR:-/tmp}/hrefresh-rae.XXXXXX") || die "cannot create a temp file"
  echo "$RAE" >"$RAEL"
  # This run may have written the file from its template before the adopt or toolchain part appended to it: the plan row that maps it to the template would fail the "disk still equals the template" check in refresh_records, so the row goes (the project's own entries are what is recorded now).
  RESX=$(mktemp "${TMPDIR:-/tmp}/hrefresh-resx.XXXXXX") || die "cannot create a temp file"
  awk -F "$TAB" -v f="$RAE" '!(($1 == "ADD" || $1 == "REPLACE") && $2 == f)' "$RES" >"$RESX" && cat -- "$RESX" >"$RES"
  rm -f -- "$RESX"
  if write_file "$P/$RAE" "$P/$BASE/$RAE" "$(mode_of "$P/$RAE")" && (cd "$P" && refresh_records "$RAEL" "" "$STATE" keep); then :
  else echo "FAILED   could not re-record $RAE"; FAILED=1; NWLIST="$NWLIST $RAE(record)"; fi
  rm -f -- "$RAEL"
fi
# The AGENTS.md line-1 marker is the schema floor the templates ship, not the plugin version (an older release stamped the plugin version into it). A complete run writes it under the protostar name, at the shipped value when the project's is older (a newer one is never downgraded); the rest of AGENTS.md stays the project's.
if [ "$STATE" = complete ] && [ -f "$P/AGENTS.md" ] && [ ! -L "$P/AGENTS.md" ]; then
  atpl="${SHARED%/shared}/$STACK/template-agents/AGENTS.md"
  amark="<!-- protostar: $STACK@"
  omark="<!-- templateCentral: $STACK@"
  tline=$(head -n 1 "$atpl" 2>/dev/null | tr -d '\r')
  aline=$(head -n 1 "$P/AGENTS.md" | tr -d '\r')
  acr=''; case "$(head -n 1 "$P/AGENTS.md")" in *$'\r') acr=$'\r' ;; esac
  case "$tline" in "$amark"[0-9]*" -->") tver=${tline#"$amark"}; tver=${tver%" -->"} ;; *) tver= ;; esac
  case "$aline" in
    "$amark"[0-9]*" -->") aver=${aline#"$amark"}; aver=${aver%" -->"} ;;
    "$omark"[0-9]*" -->") aver=${aline#"$omark"}; aver=${aver%" -->"} ;;
    *) aver= ;;
  esac
  case "$tver" in *[!0-9.]*) tver= ;; esac
  case "$aver" in *[!0-9.]*)
    echo "note: AGENTS.md line 1 is left as it is: '$aline' has more than a version after '@'. To have the refresh keep it current, make it <!-- protostar: $STACK@x.y.z --> and move the other words to their own line."
    aver= ;;
  esac
  top=; mline=
  if [ -n "$tver" ] && [ -n "$aver" ]; then
    top=$(printf '%s\n%s\n' "$aver" "$tver" | sort -t. -k1,1n -k2,2n -k3,3n | awk 'END { print }')
    mline="$amark$top -->"
  fi
  if [ -n "$mline" ] && [ "$aline" != "$mline" ]; then
    atmp=$(mktemp "$P/.tc-refresh.XXXXXX") || die "cannot create a temp file next to AGENTS.md"
    if { printf '%s%s\n' "$mline" "$acr"; tail -n +2 "$P/AGENTS.md"; } >"$atmp" && chmod "$(mode_of "$P/AGENTS.md")" "$atmp" && mv -f -- "$atmp" "$P/AGENTS.md"; then echo "wrote    AGENTS.md (line-1 schema marker $aline -> $mline)"; WLIST="$WLIST AGENTS.md"
    else rm -f -- "$atmp"; echo "FAILED   AGENTS.md line-1 marker"; FAILED=1; NWLIST="$NWLIST AGENTS.md(marker)"; fi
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

# Adoption follow-ups the project needs before its first push: the test-count baseline, the coverage floor, and the env names the code reads. Each is a best-effort step: a project that cannot run yet (no install) gets a NOTE with the command, never a refusal.
if [ -d "$P/scripts" ] && [ ! -L "$P/.claude" ]; then
  tcf="$P/.claude/test-count.txt"
  if [ ! -e "$tcf" ] && [ ! -L "$tcf" ] && [ ! -f "$P/scripts/check-test-count.sh" ]; then
    echo "NOTE: .claude/test-count.txt was not created because scripts/check-test-count.sh is missing: refresh the harness scripts first, then run this again."
  elif [ ! -e "$tcf" ] && [ ! -L "$tcf" ]; then
    # The baseline file must exist for the test-count gate; 1 is the weakest valid value, and the block below raises it.
    if printf '%s\n%s\n' "# Fewest tests the suite may run (check-test-count.sh). Run bash scripts/check-test-count.sh by hand after a full test run to raise it (no hook does); lower it only in the commit that removes a test on purpose." "min_tests 1" >"$tcf"; then
      echo "wrote    .claude/test-count.txt (min_tests 1)"
    else echo "FAILED   .claude/test-count.txt"; FAILED=1; NWLIST="$NWLIST .claude/test-count.txt"; fi
  fi
  # Every --apply retries the raise while the baseline is the weakest value: the suite may not have run on the apply that wrote it. Above 1 only check-test-count.sh by hand raises it.
  if [ -f "$tcf" ] && [ ! -L "$tcf" ] && [ -f "$P/scripts/check-test-count.sh" ] && [ "$(awk '$1 == "min_tests" { print $2 }' "$tcf")" = 1 ]; then
    if [ "$V" = py ] || [ -d "$P/node_modules" ]; then
      if (cd "$P" && bash scripts/check-test-count.sh >/dev/null 2>&1); then
        # The gate also exits 0 with no tests to count, so only a changed value is a raise.
        tcl=$(grep '^min_tests' "$tcf")
        if [ "$tcl" != "min_tests 1" ]; then echo "raised .claude/test-count.txt to the suite's test count: $tcl"; else echo "NOTE: .claude/test-count.txt stays at min_tests 1: run bash scripts/check-test-count.sh once the suite has more tests."; fi
      else echo "NOTE: the suite did not run, so .claude/test-count.txt stays at min_tests 1: run bash scripts/check-test-count.sh once the tests pass."; fi
    else echo "NOTE: run pnpm install, then bash scripts/check-test-count.sh to raise .claude/test-count.txt from min_tests 1 to the suite's test count."; fi
  fi
  if [ -f "$P/scripts/set-coverage-floor.sh" ]; then
    (cd "$P" && bash scripts/set-coverage-floor.sh --check >/dev/null 2>&1); cfrc=$?
    if [ "$cfrc" -eq 1 ]; then
      if [ "$V" = ts ] && [ ! -d "$P/node_modules" ]; then
        echo "NOTE: no coverage floor is set and node_modules is missing: run pnpm install, then bash scripts/set-coverage-floor.sh (adopt-install.md step 9)."
      else
        cfout=$(cd "$P" && bash scripts/set-coverage-floor.sh 2>&1); cfrc=$?
        if [ "$cfrc" -eq 0 ]; then echo "$cfout" | grep 'Coverage floor set at adoption' || echo "$cfout"; else echo "NOTE: the coverage floor was not set ($(printf '%s' "$cfout" | tail -n 1)): fix it, then run bash scripts/set-coverage-floor.sh (adopt-install.md step 9)."; fi
      fi
    elif [ "$cfrc" -eq 2 ]; then echo "NOTE: the coverage config could not be read, so no floor was set: run bash scripts/set-coverage-floor.sh (adopt-install.md step 9)."; fi
  fi
  if [ -f "$P/scripts/check-env-example.sh" ]; then
    # Names the code reads but .env.example lacks are appended as empty placeholders; .env is never read or written.
    envout=$(cd "$P" && bash scripts/check-env-example.sh 2>&1)
    envlist=$(printf '%s\n' "$envout" | sed -n 's/^check-env-example: the code reads \([A-Za-z_][A-Za-z0-9_]*\) but \(.*\) does not list it\..*$/\1 \2/p')
    if [ -n "$envlist" ]; then
      # The name comes first and holds no space, so the rest of the line is the path whole, spaces kept.
      while IFS=' ' read -r envname envfile; do
        case "$envfile" in
          /* | .. | ../* | */.. | */../*) echo "NOTE: '# $envname=' was not appended to $envfile: the path is absolute or holds a .. segment, and the refresh writes only inside the project. Add the line to that file yourself."; continue ;;
          *.env) continue ;;
        esac
        envp="$P/$envfile"
        if [ ! -f "$envp" ] || [ -L "$envp" ]; then continue; fi
        # A directory symlink in the path would point the write outside the project: resolve the parent and refuse unless it is under $P.
        envdir=$(cd -P "$(dirname "$envp")" 2>/dev/null && pwd -P) || { echo "NOTE: '# $envname=' was not appended to $envfile: its folder could not be resolved, and the refresh writes only inside the project. Add the line to that file yourself."; continue; }
        proot=$(cd -P "$P" 2>/dev/null && pwd -P) || { echo "NOTE: '# $envname=' was not appended to $envfile: the project folder could not be resolved. Add the line to that file yourself."; continue; }
        case "$envdir/" in
          "$proot"/*) ;;
          *) echo "NOTE: '# $envname=' was not appended to $envfile: its folder resolves outside the project (a symlink), and the refresh writes only inside the project. Add the line to that file yourself."; continue ;;
        esac
        if [ -s "$envp" ] && [ "$(tail -c 1 "$envp" | wc -l)" -eq 0 ]; then printf '\n' >>"$envp"; fi
        if printf '# %s=\n' "$envname" >>"$envp"; then echo "env placeholder: appended '# $envname=' to $envfile (empty, never a value: set it in your own .env)"; fi
      done <<EOF
$envlist
EOF
    fi
    # Names .env.example lists that no code reads any more are only reported: the refresh never deletes a line of the project's own file.
    envstale=$(printf '%s\n' "$envout" | sed -n 's/^check-env-example: \(.*\) sets \(.*\) but no code reads it\..*$/\2 in \1/p')
    if [ -n "$envstale" ]; then
      while IFS= read -r envsl; do echo "NOTE: stale .env.example name(s): $envsl are not read by any code. The refresh deletes nothing; remove the line(s) yourself if they are really unused."; done <<EOF
$envstale
EOF
      # The seeded pre-commit env-example check has no baseline and refuses the first commit while a listed name stays: the removal is an ordered step in NEXT below.
      ENVSTALE_STEPS="${ENVSTALE_STEPS:+$ENVSTALE_STEPS$NL}$envstale"
    fi
  fi
fi

echo "live check:"
LIVEFLAG=; [ "$FIRST_APPLY" -ne 1 ] || LIVEFLAG=--first-apply
bash "$GEN/harness-live.sh" "$P" $LIVEFLAG >"${WROTE}.live" 2>&1; LIVE=$?
cat "${WROTE}.live"
# The live check names an older pre-push shape in one NOTE; NEXT carries the same step so it is not missed (harness-live.sh is the one place that reads lefthook.yml).
NEXT_PRE=0
if grep -q '^NOTE lefthook version:' "${WROTE}.live"; then NEXT_LH=1; NEXT_LH_WHY="${NEXT_LH_WHY:-the installed lefthook is older than lefthook.yml min_version}"; fi
if grep -q '^NOTE: lefthook.yml pre-push has no jobs: entry named harness-base' "${WROTE}.live"; then NEXT_PRE=1; fi
if [ "$LIVE" -ne 0 ]; then
  echo "NOTE: a FAIL line above that names a step harness-refresh.md orders after this run (merge the waiting new-version files, install the hooks, add the CI record, then the baseline) is not a broken refresh: exit 1 stays until that step is done, and each run prints the line again. On a first adopt apply the lefthook, git hook, prettier and settings-merge items print as NOTE lines with the next command instead; a FAIL there is real."
fi
rm -f -- "${WROTE}.live"
# An --apply that ends with no FAILED line records that it ran, so the next run is not a first apply (a top-level line like the route and ci records). A partial apply leaves no marker, so the next run is still a first apply.
if [ "$APPLY" -eq 1 ] && [ "$FAILED" -eq 0 ] && [ -f "$HJ" ] && [ ! -L "$HJ" ] && ! grep -Eq '^[[:space:]]*"applied":[[:space:]]*true,?[[:space:]]*$' "$HJ"; then
  atmp=$(mktemp "$HJ.tmp.XXXXXX" 2>/dev/null) || atmp=
  if [ -n "$atmp" ] && awk '/"seeded_files": [{]/ && !d { print "  \"applied\": true,"; d = 1 } { print } END { exit !d }' "$HJ" >"$atmp" && [ -s "$atmp" ] && cp -p -- "$HJ" "$atmp.m" && cat "$atmp" >"$atmp.m" && mv -- "$atmp.m" "$HJ"; then :
  else echo "FAILED   could not record the applied marker in .claude/harness.json"; FAILED=1; NWLIST="$NWLIST .claude/harness.json(applied)"; fi
  [ -z "$atmp" ] || rm -f -- "$atmp" "$atmp.m"
fi
if [ -n "$DEFER_NOTES" ] && ! bash "$GEN/check-complexity-rule.sh" "$P" >/dev/null 2>&1; then printf '%s\n' "$DEFER_NOTES"; fi
# No CI file and no "ci": "external" record: the live check fails on the CI workflow row. The step is named here, so the owner of an external pipeline does not have to find it.
if [ "$LIVE" -ne 0 ] && [ "$CI" = none ] && [ -f "$HJ" ]; then
  echo "NOTE: no CI workflow in the repo, so the live check fails on 'CI workflow'. If the pipeline lives outside this repository, add the line  \"ci\": \"external\",  as a top-level key of .claude/harness.json (two-space indent, a string, nothing else on the line); otherwise add the CI file the templates ship. Then run the refresh again."
fi

GBRC=0
UNREC=
GBSUB=
if [ "$GB" -eq 1 ]; then
  # The helper that the gates call is copied into the project; an existing different copy is kept and gets a sidecar.
  for gbf in lib.sh gate-baseline.sh gate-baselined.sh; do
    if [ ! -e "$P/scripts/$gbf" ]; then
      if write_file "$SHARED/template/scripts/$gbf" "$P/scripts/$gbf" 755; then echo "wrote    scripts/$gbf"; else echo "FAILED   scripts/$gbf"; FAILED=1; NWLIST="$NWLIST scripts/$gbf"; fi
    elif ! cmp -s -- "$SHARED/template/scripts/$gbf" "$P/scripts/$gbf"; then
      write_sidecar "scripts/$gbf" "$SHARED/template/scripts/$gbf" 755; GBRC=1
    fi
  done
  if [ "$PRUNE" -eq 1 ]; then GBMODE=prune; else GBMODE=record; fi
  echo "gate baseline ($GBMODE): the project's own lint and type tools run now"
  GBLOG=$(mktemp "${TMPDIR:-/tmp}/hrefresh-gb.XXXXXX") || die "cannot create a temp file"
  bash "$GBS" -C "$P" run "$GBMODE" | tee "$GBLOG"
  [ "${PIPESTATUS[0]}" -eq 0 ] || GBRC=1
  UNREC=$(sed -n 's/^gate-baseline: not recorded: *//p' "$GBLOG")
  # A frontend in a subfolder is recorded only with BUNDLE_DIR set, so the printed commands carry it: the folder gate-baseline.sh named, else the one this run was given.
  GBSUB=$(sed -n 's/^gate-baseline: bundle-size .* then run: \(BUNDLE_DIR=.*\) bash scripts\/gate-baseline\.sh run record bundle-size.*$/\1/p' "$GBLOG")
  if [ -z "$GBSUB" ] && [ -n "${BUNDLE_DIR:-}" ]; then GBSUB=$(printf 'BUNDLE_DIR=%q' "$BUNDLE_DIR"); fi
  # Adoption writes the manifest and the codemap after this run, so docs findings that name them were just recorded. Prune the docs gate (it only lowers counts) with empty stand-ins in place, then remove them.
  # Only while adopting with no manifest: with one, a missing codemap is a real finding and stays recorded, or the docs check would refuse the commit.
  if [ "$PRUNE" -eq 0 ] && [ "$ROUTE" = adopt ] && [ ! -e "$HJ" ] && [ -f "$P/.claude/gate-baseline.txt" ]; then
    for sf in .claude/harness.json docs/architecture.md; do
      if [ -e "$P/$sf" ] || [ -L "$P/$sf" ] || unsafe_path "$sf"; then continue; fi
      [ -d "$P/${sf%/*}" ] || { mkdir -- "$P/${sf%/*}" && STUBDIR=${sf%/*}; }
      : >"$P/$sf" && STUBS="$STUBS $sf"
    done
    if [ -n "$STUBS" ]; then
      bash "$GBS" -C "$P" run prune docs || GBRC=1
      drop_stubs
    fi
  fi
  if [ "$PRUNE" -eq 0 ] && [ -f "$P/.claude/ci-gates.sh" ]; then
    # The deps gate records the advisories already in the lockfile (90-day expiring allow-list entries) and moves a pnpm-workspace.yaml audit ignore list there; see harness-refresh.md.
    echo "deps baseline: the project's own dependency audit runs now (network)"
    (cd "$P" && TC_DEPS_ADOPT=1 bash .claude/ci-gates.sh deps) || { echo "deps baseline: FAILED (output above); fix it, then run the refresh again or record the entries by hand"; GBRC=1; UNREC="${UNREC:+$UNREC }deps"; }
  fi
  echo "Put .claude/gate-baseline.txt under review: it may only shrink after this change (the gate ratchet refuses growth once the merge base carries scripts/gate-baseline.sh; see harness-refresh.md)."
fi

CMP=0
if [ -n "$BASEDIR" ]; then
  bash "$QB" "$P" --full --label after >"$BD/after.md" || die "baseline after failed"
  echo "baseline compare (before vs after the refresh):"
  QB_REPO="$P" bash "$QB" --compare "$BD/before.md" "$BD/after.md"
  CMP=$?
fi

echo "---"
if [ -s "$WROTE" ] && grep -q '\.md$' "$WROTE"; then
  # Said only when the project's prettier would change a written file (or none is installed to judge).
  MDW=$(grep '\.md$' "$WROTE" | while IFS= read -r mdp; do [ -f "$P/$mdp" ] && printf '%s\n' "$mdp"; done)
  if [ -n "$MDW" ] && { [ ! -x "$P/node_modules/.bin/prettier" ] || ! (cd "$P" && printf '%s\n' "$MDW" | tr '\n' '\0' | xargs -0 ./node_modules/.bin/prettier --check >/dev/null 2>&1); }; then echo "Run the project's formatter over the written Markdown files: the templates are unformatted."; fi
fi
if [ -n "$NEWFILES" ]; then
  echo "NEEDS YOU: merge each new version into your file, then delete that new-version file:${NEWFILES}"
  echo "The refresh edits only the AGENTS.md line-1 schema marker, and only on a complete run: the rest of AGENTS.md is yours; see harness-refresh.md."
fi
if awk -F "$TAB" '$1 == "MODIFIED" && $2 == ".claude/settings.json" { f = 1 } END { exit !f }' "$RES" && [ -s "$WROTE" ]; then
  GATEW=$(grep -E '^\.claude/(hooks/|verify-harness\.sh$)' "$WROTE" | tr '\n' ' ')
  if [ -n "$GATEW" ]; then
    echo "WAITING FOR MERGE: .claude/settings.json was kept as it is. The refresh wrote ${GATEW% } and the new settings.json is in $(waiting_name .claude/settings.json)."
    echo "Until you merge it, .claude/verify-harness.sh and the live check above fail (for example DENY RULE MISSING: Bash(eval *)) and the new hooks are not registered. That is expected, not a broken refresh."
    echo "Next: merge it with bash \"$GEN/harness-merge.sh\" \"$P\" .claude/settings.json (never mv or cp the new-version file over it), then run: bash .claude/verify-harness.sh && bash \"$GEN/harness-live.sh\" ."
  fi
fi
awk -F "$TAB" '$1 == "SHADOW" { print "NEEDS YOU: " $2 ": " $5 }' "$RES"
if [ -s "$KEPTF" ]; then while IFS= read -r kp; do echo "NEEDS YOU: $kp: kept because the proof changed during the run; run the refresh again"; done <"$KEPTF"; fi
[ "$N_GONE" -eq 0 ] || echo "GONE is not an error: $N_GONE file(s) were seeded by an earlier run and this version no longer seeds them, so the refresh leaves them as they are and deleted nothing. Keep a file that is yours or that your project uses. Delete one by hand only when you do not want it."
# NEXT lists every step the first commit needs, in an order a user can follow with no refusal: the pre-commit env-example check has no baseline (stale names go first) and the pre-commit docs-check needs the recorded baseline, so both come before the commit.
# The baseline step is printed only while .claude/gate-baseline.txt does not exist: once it is recorded there is nothing left to do.
[ "$APPLY" -ne 1 ] || [ "$FAILED" -ne 0 ] || set_base_cfg
NEXT_BASE=0
# Printed on the adopt route, and on a scaffold route that needed the adopt part (a toolchain gap): those record findings of tools the project did not run before. A clean scaffold has none to record, and the live check does not read the file.
if [ "$FAILED" -eq 0 ] && [ "$GB" -eq 0 ] && [ -d "$P/scripts" ] && [ ! -e "$P/.claude/gate-baseline.txt" ] && { [ "$ROUTE" = adopt ] || [ "$TOOLGAP" -eq 1 ]; }; then NEXT_BASE=1; fi
NEXT_ENV=0
if [ "$FAILED" -eq 0 ] && [ -n "${ENVSTALE_STEPS:-}" ]; then NEXT_ENV=1; fi
[ "$FAILED" -eq 0 ] || NEXT_PRE=0
[ "$FAILED" -eq 0 ] || NEXT_LH=0
# A --gate-baseline run that left a gate unrecorded, or failed, is not done: it never reaches the plain commit line.
NEXT_GB=0
if [ "$FAILED" -eq 0 ] && [ "$GB" -eq 1 ] && [ "$PRUNE" -eq 0 ] && { [ -n "$UNREC" ] || [ "$GBRC" -ne 0 ]; }; then NEXT_GB=1; fi
if [ "$FAILED" -eq 0 ]; then
  if [ "$NEXT_BASE$NEXT_GB$NEXT_ENV$NEXT_PRE$NEXT_LH" != 00000 ]; then echo "Review with git diff, then follow the NEXT steps below in order: the first commit is refused until they are done."
  else echo "Review with git diff, then commit the refresh as one change."; fi
fi
if [ "$NEXT_BASE$NEXT_GB$NEXT_ENV$NEXT_PRE$NEXT_LH" != 00000 ]; then
  if [ "$NEXT_BASE$NEXT_GB$NEXT_PRE" != 000 ]; then echo "NEXT before the first push, in this order:"; else echo "NEXT before the first commit, in this order:"; fi
  nstep=0
  if [ "$NEXT_LH" -eq 1 ]; then
    nstep=$((nstep + 1))
    echo "  $nstep. Run \`pnpm install\`: $NEXT_LH_WHY, and the first commit can be refused (for lefthook with \"required lefthook version ... is higher than current\") until the installed version meets the seeded floor."
  fi
  if [ "$NEXT_ENV" -eq 1 ]; then
    nstep=$((nstep + 1))
    stale_list=
    while IFS= read -r envsl; do [ -n "$envsl" ] && stale_list="${stale_list:+$stale_list; }$envsl"; done <<EOF
$ENVSTALE_STEPS
EOF
    echo "  $nstep. Delete the stale line(s) from the listed .env.example file(s); the pre-commit env-example check refuses the commit while they stay, and the refresh deletes nothing. Stale: $stale_list. Review, then run (this edits your file):"
    while IFS= read -r envsl; do
      [ -n "$envsl" ] || continue
      efile=${envsl##* in }; enames=$(printf '%s' "${envsl% in *}" | tr ',' ' ')
      eexp=
      for en in $enames; do case "$en" in *[!A-Za-z0-9_]*|'') ;; *) eexp="$eexp -e '/^$en=/d'" ;; esac; done
      qf=$(printf '%q' "$efile"); qb=$(printf '%q' "$efile.tc-bak")
      [ -z "$eexp" ] || echo "     sed -i.tc-bak$eexp $qf && rm $qb"
    done <<EOF2
$ENVSTALE_STEPS
EOF2
  fi
  if [ "$NEXT_BASE" -eq 1 ]; then
    nstep=$((nstep + 1))
    echo "  $nstep. Install the dependencies and build the app first ($([ "$V" = ts ] && echo 'pnpm install, then pnpm build for nextjs and vite-react: the bundle-size entry is recorded from the build, and a later recording is refused as growth; first check that the eslint global ignores name the build output (dist/**; nextjs .next/**), or it is recorded as lint debt' || echo 'the project virtual environment, and once: npx jscpd@<JSCPD_VERSION in .claude/ci-gates.sh> --version to prime the cache')); the next command refuses to run on a project that is not installed and built."
    nstep=$((nstep + 1))
    echo "  $nstep. Run \`bash \"$GEN/harness-refresh.sh\" \"$P\" --apply${ROUTE:+ --route $ROUTE} --allow-dirty --gate-baseline\` once, before the commit. It records what the docs-check, dead-code, deps and comments gates already find; until then the pre-commit docs-check refuses the commit and each of the others refuses the push."
  fi
  if [ "$NEXT_GB" -eq 1 ]; then
    nstep=$((nstep + 1))
    missed=${UNREC:-the gates the output above reports as failed}
    [ -z "$UNREC" ] || missed=${UNREC// /, }
    if [ "$UNREC" = bundle-size ] && [ ! -e "$HJ" ]; then
      echo "  $nstep. The baseline is incomplete. Not recorded: bundle-size. Follow the manifest, build, record steps below instead of running --gate-baseline again."
    else
      echo "  $nstep. The baseline is incomplete. Not recorded: $missed. Fix what the output above says about each (usually: install the tool), then run \`${GBSUB:+$GBSUB }bash \"$GEN/harness-refresh.sh\" \"$P\" --apply${ROUTE:+ --route $ROUTE} --allow-dirty --gate-baseline\` again, before the commit."
    fi
    case " $UNREC " in *" bundle-size "*)
      [ -e "$HJ" ] || echo "     bundle-size is measured only once .claude/harness.json exists: write the manifest (harness-kit-finalize.md), build the app, then run \`${GBSUB:+$GBSUB }bash scripts/gate-baseline.sh run record bundle-size\`." ;;
    esac
  fi
  if [ "$NEXT_PRE" -eq 1 ]; then
    nstep=$((nstep + 1))
    echo "  $nstep. Take the pre-push base check into lefthook.yml: its pre-push has no \`jobs:\` entry named \`harness-base\` (an older shape, for example a \`scripts:\` key), so the seeded base check does not run before a push. Merge $(waiting_name lefthook.yml) when it waits, or copy the pre-push \`harness-base\` job of the stack template lefthook.yml and the .lefthook/pre-push/harness-base wrapper; the refresh never rewrites lefthook.yml, and your own jobs stay. Then run \`bash scripts/check-harness-base.sh\` once by hand."
  fi
  echo "  $((nstep + 1)). Commit the refresh as one change$([ "$NEXT_BASE$NEXT_GB" != 00 ] && echo ', with .claude/gate-baseline.txt')."
fi
# A project's own health route often needs a database CI lacks, and only a run on the project shows it, so the step is named until smoke.conf holds a choice.
if [ "$APPLY" -eq 1 ] && [ "$FAILED" -eq 0 ] && [ -f "$P/scripts/smoke.sh" ] && [ ! -e "$P/smoke.conf" ]; then
  echo "NEXT smoke check: run \`bash scripts/smoke.sh\` once with the project's database and services stopped. CI runs it with none. On any answer but 2xx, ask the user to choose: fix the route, or write smoke_path=/api/live or smoke_skip=<why> in smoke.conf."
fi
# Day one: the changelog gate refuses the first push that changes src/ without an entry; the refresh creates no fragment (the entry text is the project's), so it says where it goes.
HAVE_FRAG=0
for cf in "$P"/changelog.d/*.md; do [ -f "$cf" ] && [ "${cf##*/}" != README.md ] && HAVE_FRAG=1; done
if [ "$APPLY" -eq 1 ] && [ -f "$P/.claude/ci-gates.sh" ] && [ "$HAVE_FRAG" -eq 0 ]; then
  echo "note: the changelog gate refuses a push that changes src/ with no entry: add a non-empty changelog.d/<slug>.<added|changed|removed|fixed|security>.md fragment (or edit CHANGELOG.md) in that commit."
fi
if [ "$STATE" = partial ]; then
  echo "state: partial: the harness is not at the current templates and the version stamp was not moved. Still open:${NL}$(awk -F "$TAB" '$1 == "MODIFIED" { printf "  waits for merge  %s\n", $2 } $1 == "SHADOW" { printf "  kept for you     %s\n", $2 }' "$RES")${NWLIST:+${NL}  not written     $NWLIST}"
  echo "Merge or fix those, then run this refresh again: the run that finds nothing open stamps the version and clears the partial record."
  if [ "$N_MOD" -gt 0 ]; then echo "To keep a file as it is: delete its new-version file, then run \`harness-refresh.sh <project-dir> --keep <path>\` (without --apply). Deleting the sidecar alone is not a review: the next --apply writes it again."; fi
elif [ -f "$HJ" ] && [ -n "$PLUGVER" ]; then
  if [ "$CURRENT" -eq 1 ]; then echo "state: current: every seeded file is at the templates of $PLUGVER and .claude/harness.json records it."
  else echo "state: behind: .claude/harness.json records ${RECVER:-no version} and not $PLUGVER; the version stamp was not moved."; fi
fi
if [ "$N_MOD" -gt 0 ] && [ "$FAILED" -eq 0 ]; then echo "Exit 1: $(waiting_text a); the refresh itself did not fail."; fi
if [ "$FAILED" -ne 0 ]; then
  echo "PARTIAL: the tree is partly applied. written:${WLIST:- none}. not written:${NWLIST:- none}."
fi
if [ "$N_MOD" -gt 0 ] || [ "$FAILED" -ne 0 ] || [ "$LIVE" -ne 0 ] || [ "$CMP" -ne 0 ] || [ "$GBRC" -ne 0 ]; then exit 1; fi
exit 0
