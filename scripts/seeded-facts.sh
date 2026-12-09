#!/usr/bin/env bash
# scripts/seeded-facts.sh — keep the seeded facts file beside gate-ratchet.sh in step with the stack templates.
#
# Usage: bash scripts/seeded-facts.sh [--check | --write]
#   --check (the default) fails (exit 1) when scripts/gate-ratchet.facts is missing or differs from what the stack templates yield.
#   --write rewrites that file.
#   SEEDED_FACTS_RATCHET names another copy of gate-ratchet.sh; the facts file beside it is read or rewritten (the tests use it).
#
# Why: on a first push there is no base commit, so a project-owned config (pyproject.toml, eslint.config.mjs, vitest config,
# tsconfig.json, package.json, ...) has no seeded copy to be compared with. The ratchet carries the facts the seeded config of
# each stack yields, read with the same facts.awk gate-ratchet-readers.sh holds, and judges the project's config against them with the same
# compare.awk the merge-base path uses. The facts file lives apart from the script, so a change to one seeded file never touches the script's hash. The table comes from this repo's templates, never from the project, so a harness
# refresh cannot launder a weakened config into it.
#
# The same block holds fp_files <stack>: the sha256 and path of every file a template-only scaffold of the stack writes, read by
# gate-ratchet.sh --seeded-table. On a first push the review, comments and contract gates leave a file out of whole-content judging
# only when its path and bytes both equal a row of the facts file. The rows are made by running the real scaffold (tc-copy.sh) into a scratch
# folder, so no second list of template folders exists. gate-ratchet.facts, .claude/harness.json and their mirror copies are left out of the table: they
# embed the table or its hash, so a row for them could never converge; the manifest pins them and the ratchet judges them as gate files. gate-ratchet.sh stays out too, to keep its edits off the rows.
set -uo pipefail
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
R=$REPO/skills/scaffold
RATCHET=${SEEDED_FACTS_RATCHET:-$R/shared/template/scripts/gate-ratchet.sh}
FACTS=$(dirname "$RATCHET")/gate-ratchet.facts
TAB=$(printf '\t')
case "${1-}" in '' | --check | --write) ;; *) echo "usage: seeded-facts.sh [--check | --write]" >&2; exit 2 ;; esac
[ -f "$RATCHET" ] || { echo "seeded-facts: $RATCHET is missing" >&2; exit 2; }
# The scaffold copies every manifest file, the facts file included, so --write on a tree that lacks it starts from an empty one (the rows of that file are never read: it is left out of the table).
if [ "${1-}" = --write ] && [ ! -e "$FACTS" ]; then : > "$FACTS" || exit 2; fi
T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-facts.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
# facts.awk lives in gate-ratchet-readers.sh beside the ratchet (ratchet_write_awk writes it); the ratchet and its readers are read from the same folder.
READERS=$(dirname "$RATCHET")/gate-ratchet-readers.sh
[ -f "$READERS" ] || { echo "seeded-facts: $READERS is missing" >&2; exit 2; }
awk '/^  cat > "\$1\/facts.awk" <<.AWK.$/ { f = 1; next } f && /^AWK$/ { exit } f' "$READERS" > "$T/facts.awk"
[ -s "$T/facts.awk" ] || { echo "seeded-facts: cannot find the facts.awk heredoc in $READERS" >&2; exit 2; }
# hashes_of <stack>: the sha256 of each seeded gate wiring file of one stack (tc-only blocks resolved for that stack), carriage returns removed as the ratchet removes them, as "hash<TAB>path" lines.
hashes_of() {
  local st=$1 v=ts p src h
  [ "$st" = fastapi ] && v=py
  for p in lefthook.yml .github/workflows/ci.yml azure-pipelines.yml azure-pipelines/templatecentral-gates.yml; do
    case "$p" in
      lefthook.yml) src=$R/shared/template-$v/lefthook.yml ;;
      .github/workflows/ci.yml) src=$R/shared/template-ci/github-$v/.github/workflows/ci.yml ;;
      azure-pipelines.yml) src=$R/shared/template-ci/azure-$v/azure-pipelines.yml ;;
      *) src=$R/shared/template-ci/azure/azure-pipelines/templatecentral-gates.yml ;;
    esac
    [ -f "$src" ] || return 1
    # The file a project of this stack gets: its tc-only blocks resolved, as tc-copy writes it.
    h=$(bash "$R/shared/strip-stack-blocks.sh" "$st" "$src" | tr -d '\r' | { if command -v shasum > /dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -d' ' -f1) || return 1
    [ "${#h}" -eq 64 ] || return 1
    printf '%s\t%s\n' "$h" "$p"
  done
}
# files_of <stack>: "hash<TAB>path" lines, sorted by path, for every regular file a template-only scaffold of the stack writes (the steps the scaffold skill runs, in order), hashed byte for byte.
EXCLUDE_ROWS='scripts/gate-ratchet.sh|scripts/gate-ratchet.facts|.claude/harness.json|.claude/.harness-base/scripts/gate-ratchet.sh|.claude/.harness-base/scripts/gate-ratchet.facts'
files_of() {
  local st=$1 p part f
  p=$(mktemp -d "$T/scaffold-$st.XXXXXX") || return 1
  for part in stack base agents settings; do
    TC_STACK=$st TC_PART=$part bash "$R/shared/tc-copy.sh" "$p" > /dev/null 2>&1 || return 1
  done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$R/shared/tc-copy.sh" "$p" > /dev/null 2>&1 || return 1
  for part in late manifest tail; do
    TC_STACK=$st TC_PART=$part bash "$R/shared/tc-copy.sh" "$p" > /dev/null 2>&1 || return 1
  done
  # finish refuses a placeholder: fill-in lines go and the title is set, as a project author does.
  for f in docs/CONSTITUTION.md FUTURE.md docs/harness.md; do
    if [ -f "$p/$f" ]; then
      grep -v '\[Fill in' "$p/$f" | sed 's/__TC_PROJECT_TITLE__/Probe/g' > "$p/$f.new" || true
      mv "$p/$f.new" "$p/$f" || return 1
    fi
  done
  TC_STACK=$st TC_PART=finish bash "$R/shared/tc-copy.sh" "$p" > /dev/null 2>&1 || return 1
  (
    cd "$p" || exit 1
    find . -type f | sed 's|^\./||' | LC_ALL=C sort > "$T/$st.paths" || exit 1
    grep -Ev "^($EXCLUDE_ROWS)$" "$T/$st.paths" > "$T/$st.keep" || exit 1
    tr '\n' '\0' < "$T/$st.keep" | xargs -0 shasum -a 256 -- | awk 'BEGIN { OFS = "\t" } { h = $1; sub(/^[^ ]+  /, ""); print h, $0 }'
  )
}
kind_of_file() {
  case "$1" in
    .jscpd.json) echo jscpd ;;
    eslint.config.* | layers.config.mjs) echo eslint ;;
    vitest.config.* | vite.config.*) echo vitest ;;
    package.json) echo pkgjson ;;
    pyproject.toml) echo pyproject ;;
    tsconfig.json | tsconfig.*.json) echo tsconfig ;;
    pyrightconfig.json) echo pyright ;;
    pnpm-workspace.yaml) echo pnpmws ;;
    .npmrc) echo npmrc ;;
  esac
}
facts_of() {
  local st=$1 v=ts d f k
  [ "$st" = fastapi ] && v=py
  for d in "$R/$st/template" "$R/shared/template-$v"; do
    [ -d "$d" ] || continue
    for f in $(cd "$d" && find . -maxdepth 1 -type f | sed 's|^\./||' | LC_ALL=C sort); do
      k=$(kind_of_file "$f")
      [ -n "$k" ] || continue
      awk -v K="$k" -v B=1 -f "$T/facts.awk" "$d/$f" | awk -v k="$k" 'BEGIN { FS = OFS = "\t" } { print k, $0 }' || return 1
    done
  done
}
for st in fastapi nestjs nextjs vite-react; do
  ( files_of "$st" > "$T/$st.files" 2> "$T/$st.files.err"; echo $? > "$T/$st.files.rc" ) &
done
wait
for st in fastapi nestjs nextjs vite-react; do
  [ "$(cat "$T/$st.files.rc" 2> /dev/null)" = 0 ] || { echo "seeded-facts: scaffolding the $st template failed" >&2; exit 2; }
  [ -s "$T/$st.files" ] || { echo "seeded-facts: the $st scaffold yields no files" >&2; exit 2; }
  if cut -f2- "$T/$st.files" | grep -q '|'; then echo "seeded-facts: a file path holds a vertical bar, which the table uses for the slash" >&2; exit 2; fi
done
# The data file is one row per line, grouped by table and stack and sorted by path inside a table, so a change to one seeded file touches only that file's rows (one per stack that ships it).
#   seeded<TAB><stack><TAB><kind><TAB>...   the facts of the seeded configs, in the order facts.awk yields them
#   whole<TAB><stack><TAB><sha256><TAB><path>   each seeded gate wiring file
#   files<TAB><stack><TAB><sha256><TAB><path>   every file a template-only scaffold writes, a | for each / of the path
{
  printf '# BEGIN gate-ratchet.facts\n'
  printf '# Generated by seeded-facts.sh --write; do not edit by hand. gate-ratchet.sh reads this file beside itself and refuses to run when it is missing or malformed.\n'
  printf '# The paths are stored with | for each slash, so that no script mentions a path under scripts/ or .claude/ and the guard scan does not take a seeded rules file for a gate file.\n'
  for st in fastapi nestjs nextjs vite-react; do
    facts_of "$st" > "$T/$st.facts" || { echo "seeded-facts: reading the $st templates failed" >&2; exit 2; }
    [ -s "$T/$st.facts" ] || { echo "seeded-facts: the $st templates yield no facts" >&2; exit 2; }
    awk -v s="$st" 'BEGIN { OFS = "\t" } { print "seeded", s, $0 }' "$T/$st.facts"
  done
  for st in fastapi nestjs nextjs vite-react; do
    hashes_of "$st" > "$T/$st.hashes" || { echo "seeded-facts: reading the $st gate wiring templates failed" >&2; exit 2; }
    [ -s "$T/$st.hashes" ] || { echo "seeded-facts: the $st gate wiring templates yield no hashes" >&2; exit 2; }
    awk -v s="$st" 'BEGIN { OFS = "\t" } { print "whole", s, $0 }' "$T/$st.hashes"
  done
  for st in fastapi nestjs nextjs vite-react; do
    tr '/' '|' < "$T/$st.files" | awk -v s="$st" 'BEGIN { OFS = "\t" } { print "files", s, $0 }'
  done
  printf '# END gate-ratchet.facts\n'
} > "$T/block"
[ -s "$T/block" ] || exit 2
if [ "${1-}" = --write ]; then
  cat "$T/block" > "$FACTS" || exit 2
  echo "seeded-facts: wrote $(grep -c "$TAB" "$T/block") fact lines"
  exit 0
fi
if [ ! -f "$FACTS" ] || ! cmp -s "$T/block" "$FACTS"; then
  echo "seeded-facts: $FACTS is missing or out of date with the stack templates: run bash scripts/seeded-facts.sh --write" >&2
  exit 1
fi
echo "seeded-facts: ok ($(grep -c "$TAB" "$T/block") table lines)"
