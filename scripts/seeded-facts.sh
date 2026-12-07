#!/usr/bin/env bash
# scripts/seeded-facts.sh — keep the seeded config facts inside gate-ratchet.sh in step with the stack templates.
#
# Usage: bash scripts/seeded-facts.sh [--write]
#   Without --write it fails (exit 1) when the table in gate-ratchet.sh differs from what the stack templates yield.
#   --write rewrites the table between the BEGIN and END seeded-facts markers.
#   SEEDED_FACTS_RATCHET names another copy of gate-ratchet.sh to read or rewrite (the tests use it).
#
# Why: on a first push there is no base commit, so a project-owned config (pyproject.toml, eslint.config.mjs, vitest config,
# tsconfig.json, package.json, ...) has no seeded copy to be compared with. The ratchet carries the facts the seeded config of
# each stack yields, read with the same facts.awk gate-ratchet-readers.sh holds, and judges the project's config against them with the same
# compare.awk the merge-base path uses. The table comes from this repo's templates, never from the project, so a harness
# refresh cannot launder a weakened config into it.
#
# The same block holds fp_files <stack>: the sha256 and path of every file a template-only scaffold of the stack writes, read by
# gate-ratchet.sh --seeded-table. On a first push the review, comments and contract gates leave a file out of whole-content judging
# only when its path and bytes both equal a row here. The rows are made by running the real scaffold (tc-copy.sh) into a scratch
# folder, so no second list of template folders exists. gate-ratchet.sh, .claude/harness.json and its mirror copy are left out of the table: they
# embed the table or its hash, so a row for them could never converge; the ratchet pins all three itself.
set -uo pipefail
REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
R=$REPO/skills/scaffold
RATCHET=${SEEDED_FACTS_RATCHET:-$R/shared/template/scripts/gate-ratchet.sh}
TAB=$(printf '\t')
[ -f "$RATCHET" ] || { echo "seeded-facts: $RATCHET is missing" >&2; exit 2; }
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
EXCLUDE_ROWS='scripts/gate-ratchet.sh|.claude/harness.json|.claude/.harness-base/scripts/gate-ratchet.sh'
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
  if grep -q '^SEEDED_FILES$' "$T/$st.files"; then echo "seeded-facts: a file row equals the here-document delimiter" >&2; exit 2; fi
done
{
  printf '# BEGIN seeded-facts (generated by scripts/seeded-facts.sh --write; do not edit by hand)\n'
  printf 'fp_seeded() {\n  case "%s1" in\n' '$'
  for st in fastapi nestjs nextjs vite-react; do
    facts_of "$st" > "$T/$st.facts" || { echo "seeded-facts: reading the $st templates failed" >&2; exit 2; }
    [ -s "$T/$st.facts" ] || { echo "seeded-facts: the $st templates yield no facts" >&2; exit 2; }
    if grep -q '^SEEDED_FACTS$' "$T/$st.facts"; then echo "seeded-facts: a fact line equals the here-document delimiter" >&2; exit 2; fi
    printf '    %s)\n      cat <<'"'"'SEEDED_FACTS'"'"'\n' "$st"
    cat "$T/$st.facts"
    printf 'SEEDED_FACTS\n      ;;\n'
  done
  printf '  esac\n}\n'
  printf '# fp_wholefile <stack>: the hash and path of each seeded gate wiring file of the stack (lefthook.yml, the GitHub CI file, the Azure files); a first push must hold each tracked one byte for byte, carriage returns aside.\n'
  printf 'fp_wholefile() {\n  case "%s1" in\n' '$'
  for st in fastapi nestjs nextjs vite-react; do
    hashes_of "$st" > "$T/$st.hashes" || { echo "seeded-facts: reading the $st gate wiring templates failed" >&2; exit 2; }
    [ -s "$T/$st.hashes" ] || { echo "seeded-facts: the $st gate wiring templates yield no hashes" >&2; exit 2; }
    printf '    %s)\n      cat <<'"'"'SEEDED_HASHES'"'"'\n' "$st"
    cat "$T/$st.hashes"
    printf 'SEEDED_HASHES\n      ;;\n'
  done
  printf '  esac\n}\n'
  printf '# fp_files <stack>: the sha256 and path of every file a template-only scaffold of the stack writes (generated: scripts/seeded-facts.sh). A first push leaves a file out of whole-content judging only on an exact path and exact bytes row here; the table sits in this pinned script, so an edit to it is a gate-script change.\n'
  printf '# The paths are stored with | for each slash, so that no script mentions a path under scripts/ or .claude/ and the guard scan does not take a seeded rules file for a gate file; fp_files turns the bars back.\n'
  printf 'fp_files() {\n  fp_files_stored "%s1" | tr '"'|' '/'"'\n}\nfp_files_stored() {\n  case "%s1" in\n' '$' '$'
  for st in fastapi nestjs nextjs vite-react; do
    printf '    %s)\n      cat <<'"'"'SEEDED_FILES'"'"'\n' "$st"
    tr '/' '|' < "$T/$st.files"
    printf 'SEEDED_FILES\n      ;;\n'
  done
  printf '  esac\n}\n# END seeded-facts\n'
} > "$T/block"
[ -s "$T/block" ] || exit 2
cur=$(awk '/^# BEGIN seeded-facts/ { f = 1 } f { print } /^# END seeded-facts$/ { f = 0 }' "$RATCHET")
if [ "${1-}" = --write ]; then
  if [ -z "$cur" ]; then echo "seeded-facts: no BEGIN/END markers in $RATCHET" >&2; exit 2; fi
  awk -v blk="$T/block" '/^# BEGIN seeded-facts/ { while ((getline l < blk) > 0) print l; skip = 1; next } skip && /^# END seeded-facts$/ { skip = 0; next } !skip { print }' "$RATCHET" > "$T/new" || exit 2
  cat "$T/new" > "$RATCHET" || exit 2
  echo "seeded-facts: wrote $(grep -c "$TAB" "$T/block") fact lines"
  exit 0
fi
if [ "$cur" != "$(cat "$T/block")" ]; then
  echo "seeded-facts: the table in gate-ratchet.sh is out of date with the stack templates: run bash scripts/seeded-facts.sh --write" >&2
  exit 1
fi
echo "seeded-facts: ok ($(grep -c "$TAB" "$T/block") table lines)"
