#!/usr/bin/env bash
# tc-copy.sh — the one script that copies templateCentral's template trees into a project.
#
# Usage: TC_STACK=<stack> TC_PART=<part> [TC_CI=<host>] bash tc-copy.sh <target>
#        TC_PART=leaf TC_LEAF=<add|migrate>/<path/to/leaf-stem> [TC_TREE=<tree>] bash tc-copy.sh <target>
#   TC_STACK  nestjs | nextjs | vite-react | fastapi (not used by TC_PART=leaf)
#   TC_PART   base | settings | ci | late | stack | agents | tail | manifest | adopt | finish | leaf   (see skills/scaffold/shared/harness-kit.md, Step 0)
#             manifest writes .claude/harness.json (kit Step E); TC_ADO_WIKI (true|false, default false)
#             sets its adoWiki field; TC_ROUTE (scaffold|adopt) sets its route field, which
#             harness-refresh.sh reads to decide whether the adopt part runs again; after TC_PART=adopt the
#             default is adopt (the adopt part leaves .claude/.tc-route, which manifest reads and removes) and
#             TC_ROUTE=scaffold is refused; with no adopt part the default is scaffold
#             adopt (adopting an existing project) appends the gate-output lines the project's .gitignore lacks
#             and, for fastapi, the pyright, pytest-cov and lefthook lines requirements-dev.txt lacks; it never rewrites a line, except that when package.json lacks jscpd it is re-serialised once to add it (sorted devDependencies), and a second run changes no byte
#             finish ends the seeding (kit Step G): refuses while a placeholder is left, re-hashes every
#             seeded_files entry, mirrors each file into .claude/.harness-base/, runs verify-harness once committed
#   TC_CI     github | azure | none; required for TC_PART=ci, empty for every other part
#   TC_LEAF   for leaf: the leaf's stem under skills/, e.g. add/auth/nestjs; its template trees and
#             template.manifest sit in skills/<TC_LEAF>/
#   TC_TREE   for leaf: copy only this tree (template or template-<suffix>); empty copies every tree
#   target    the project root; it must be an existing directory
# TC_ prefix: CI, STACK and PART are common in a caller's environment.
#
# It finds trees and manifests from its own location (symlink followed), in the plugin and dist layouts. A refusal writes nothing and ends with a STOP: line.
[ -n "${BASH_VERSION-}" ] || { echo "tc-copy.sh: run with bash" >&2; exit 1; }
STACK=${TC_STACK-}
CI=${TC_CI-}
PART=${TC_PART-}
LEAF=${TC_LEAF-}
TREE=${TC_TREE-}
WHAT="scaffold"
if [ "$PART" = tail ]; then WHAT="append the tail"; fi
NL='
'
TAB=$(printf '\t')
CR=$(printf '\r')
stop() { printf 'Refusing to %s: %s\nSTOP: do not rm or overwrite anything; report this to the user.\n' "$WHAT" "$1"; exit 1; }
# has_tc_only <template>: true when the template holds any tc-only or tc-end marker-like line (see strip-stack-blocks.sh), so a stray marker is never copied through with plain cp.
has_tc_only() { grep -qE '^[[:space:]]*#[[:space:]]*tc-(only|end)' -- "$1"; }
# resolve_tc_only <template> <out>: writes the template as STACK sees it. A file with no marker is copied byte for byte; a file with markers goes through strip-stack-blocks.sh, which exits non-zero on a bad marker (the caller then writes nothing).
resolve_tc_only() {
  if has_tc_only "$1"; then bash "$SH/strip-stack-blocks.sh" "$STACK" "$1" > "$2"; else cp -- "$1" "$2"; fi
}
# tmpnew <file>: creates a new empty file; fails when the name already exists, even as a dangling symlink, so a planted link is never written through.
tmpnew() { [ ! -e "$1" ] && [ ! -L "$1" ] && ( set -C; : > "$1" ) 2>/dev/null; }
src=${BASH_SOURCE[0]:-$0}
hops=0
while [ -L "$src" ] && [ "$hops" -lt 40 ]; do
  link=$(readlink -- "$src") || break
  case "$link" in
    /*) src=$link ;;
    *) src=$(dirname -- "$src")/$link ;;
  esac
  hops=$((hops + 1))
done
SH=$(cd -- "$(dirname -- "$src")" 2>/dev/null && pwd) || SH=
[ $# -eq 1 ] || stop "want exactly one argument, the target directory (got $#)"
TGT=$1
case "$TGT" in ''|*'<tar'"get>"*) stop "the target path is empty or was not substituted" ;; esac
case "$SH$TGT" in *"$NL"*) stop "a path ends in or contains a newline" ;; esac
case "$TGT" in /*) ;; *) TGT=./$TGT ;; esac
if [ -z "$SH" ] || [ ! -d "$SH" ]; then stop "cannot locate the directory this script lives in"; fi
case "$SH" in
  */shared) ;;
  *) stop "the script must live in a directory named shared" ;;
esac
SK=$SH
[ -d "$TGT" ] || stop "$TGT is not an existing directory"
real=$(cd -- "$TGT" 2>/dev/null && pwd -P) || real=
if [ "$real" = / ]; then stop "$TGT is the filesystem root, not a project directory"; fi
if [ -n "${HOME-}" ] && [ "$real" = "$(cd -- "$HOME" 2>/dev/null && pwd -P)" ]; then stop "$TGT is your home directory, not a project directory"; fi
V=
if [ "$PART" != leaf ]; then
  case "$STACK" in
    nestjs|nextjs|vite-react) V=ts ;;
    fastapi) V=py ;;
    *) stop "unknown STACK '$STACK' (want nestjs, nextjs, vite-react or fastapi)" ;;
  esac
fi
case "$PART" in
  leaf)
    [ -z "$CI" ] || stop "TC_CI must stay empty for TC_PART=leaf"
    case "$SH" in
      */scaffold/shared) SKILLS=${SH%/scaffold/shared} ;;
      *) stop "TC_PART=leaf needs the script in skills/scaffold/shared" ;;
    esac
    case "$LEAF" in
      add/* | migrate/*) ;;
      *) stop "unknown TC_LEAF '$LEAF' (want add/... or migrate/..., the leaf's stem under skills/)" ;;
    esac
    case "/$LEAF/" in
      *//* | */./* | */../*) stop "TC_LEAF '$LEAF' holds an empty, . or .. path segment" ;;
    esac
    case "$LEAF" in
      *[!A-Za-z0-9._/-]*) stop "TC_LEAF '$LEAF' holds a character outside A-Za-z0-9._/-" ;;
    esac
    SK=$SKILLS/$LEAF
    [ -d "$SK" ] || stop "$SK is not a directory: no leaf '$LEAF'"
    if [ -L "$SK" ]; then stop "$SK is a symlink"; fi
    if [ -n "$TREE" ]; then
      case "$TREE" in
        template | template-[a-z0-9]*) ;;
        *) stop "unknown TC_TREE '$TREE' (want template or template-<suffix>)" ;;
      esac
      case "$TREE" in
        *[!a-z0-9-]*) stop "unknown TC_TREE '$TREE' (want template or template-<suffix>)" ;;
      esac
      SEL=$TREE
    else
      SEL=$(cd "$SK" && find . -maxdepth 1 -type d \( -name template -o -name 'template-*' \) | sed 's|^\./||' | LC_ALL=C sort | tr '\n' ' ')
      SEL=${SEL% }
      [ -n "$SEL" ] || stop "no template tree under $SK"
    fi ;;
  base)
    [ -z "$CI" ] || stop "TC_CI must stay empty in Step 0"
    SEL="template template-$V" ;;
  settings | late | tail)
    [ -z "$CI" ] || stop "TC_CI must stay empty for TC_PART=$PART"
    [ -f "$TGT/AGENTS.md" ] || stop "$TGT/AGENTS.md does not exist yet: TC_PART=$PART runs after the stack's AGENTS.md step and its verification gate"
    if [ "$PART" = settings ]; then SEL="template-settings-$V"; else SEL="template-late"; fi ;;
  ci)
    case "$CI" in
      github) SEL="template-ci/github-$V" ;;
      azure) SEL="template-ci/azure template-ci/azure-$V" ;;
      none) SEL= ;;
      *) stop "unknown CI '$CI' (want github, azure or none)" ;;
    esac ;;
  manifest | finish)
    [ -z "$CI" ] || stop "TC_CI must stay empty for TC_PART=$PART"
    SEL= ;;
  adopt)
    [ -z "$CI" ] || stop "TC_CI must stay empty for TC_PART=adopt"
    SK=${SH%/shared}/$STACK
    SEL= ;;
  stack | agents)
    [ -z "$CI" ] || stop "TC_CI must stay empty for TC_PART=$PART"
    SK=${SH%/shared}/$STACK
    if [ "$PART" = stack ]; then SEL="template"; else SEL="template-agents"; fi ;;
  *) stop "unknown PART '$PART'" ;;
esac
if [ "$PART" = tail ]; then
  case "$STACK" in
    fastapi) TC='python -m pyright src/' ;;
    *) TC='pnpm exec tsc --noEmit --incremental' ;;
  esac
  out=$(TC="$TC" awk 'BEGIN { m = "see delta table for stack command" } { i = index($0, m); if (i) $0 = substr($0, 1, i - 1) ENVIRON["TC"] substr($0, i + length(m)); print }' "$SH/template-tail/AGENTS-tail.md") || stop "cannot read the tail file"
  [ -n "$out" ] || stop "the tail file is empty"
  # The tail sits between fixed markers, so a re-run replaces it instead of appending a second copy.
  # Written with the protostar name; the templatecentral pair of an older project is read and replaced whole. Both lines are matched as whole lines, so a near miss is the project's text.
  BEGIN_M='<!-- BEGIN:protostar-tail (managed by protostar Step G; edits inside are overwritten; put repo rules outside) -->'
  END_M='<!-- END:protostar-tail -->'
  AG="$TGT/AGENTS.md"
  # Blank lines after BEGIN and before END keep the block prettier-clean (`prettier --check .` runs over AGENTS.md).
  wrapped=$(printf '%s\n\n%s\n\n%s\n' "$BEGIN_M" "$out" "$END_M")
  # One pass: marker counts, first line numbers, whether `## AI Harness` sits outside a code fence (heuristic), and line count.
  scan=$(awk '
    /^[[:space:]]*(```|~~~)/ { fence = !fence }
    !fence && /^<!-- BEGIN:protostar-tail \(managed by protostar Step G; edits inside are overwritten; put repo rules outside\) -->[[:space:]]*$/ { nb++; nbn++; if (!bl) bl = NR }
    !fence && /^<!-- BEGIN:templatecentral-tail \(managed by templateCentral Step G; edits inside are overwritten; put repo rules outside\) -->[[:space:]]*$/ { nb++; if (!bl) bl = NR }
    !fence && /^<!-- END:protostar-tail -->[[:space:]]*$/ { ne++; nen++; if (!el) el = NR }
    !fence && /^<!-- END:templatecentral-tail -->[[:space:]]*$/ { ne++; if (!el) el = NR }
    !fence && /^## AI Harness[[:space:]]*$/ { hh = 1 }
    END { print nb + 0, ne + 0, bl + 0, el + 0, hh + 0, NR, (nbn + 0 != nen + 0) }' "$AG") || stop "cannot read $AG"
  # shellcheck disable=SC2086
  set -- $scan
  nb=$1 ne=$2 bl=$3 el=$4 hh=$5 tot=$6 mixed=$7
  if [ "$nb" -eq 0 ] && [ "$ne" -eq 0 ]; then
    if [ "$hh" -eq 1 ]; then
      stop "$AG has an '## AI Harness' heading but no protostar-tail markers: wrap the existing generic tail in the BEGIN:protostar-tail and END:protostar-tail lines by hand, then re-run"
    fi
    printf '\n%s\n' "$wrapped" >> "$AG" || stop "appending to $AG failed"
    exit 0
  fi
  if ! { [ "$nb" -eq 1 ] && [ "$ne" -eq 1 ]; }; then
    stop "$AG has malformed protostar-tail (or older templatecentral-tail) markers ($nb BEGIN, $ne END): want exactly one of each"
  fi
  [ "$mixed" -eq 0 ] || stop "$AG has malformed protostar-tail markers: BEGIN of one name (protostar or templatecentral) with END of the other"
  [ "$bl" -lt "$el" ] || stop "$AG has the protostar-tail (or older templatecentral-tail) END marker before BEGIN"
  nonl=0
  [ -z "$(tail -c 1 "$AG")" ] || nonl=1
  # A symlinked AGENTS.md (say to CLAUDE.md) is followed, so the link survives and the target is replaced.
  real=$AG
  hops=0
  while [ -L "$real" ] && [ "$hops" -lt 40 ]; do
    link=$(readlink -- "$real") || break
    case "$link" in
      /*) real=$link ;;
      *) real=$(dirname -- "$real")/$link ;;
    esac
    hops=$((hops + 1))
  done
  [ ! -L "$real" ] || stop "$AG is a symlink loop"
  rdir=$(dirname -- "$real")
  # Temp files sit beside the real file so mv stays on one filesystem.
  tmpn=
  tmpo=
  trap 'rm -f "$tmpn" "$tmpo"' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  tmpn=$(mktemp "$rdir/.AGENTS.tail.XXXXXX") || stop "cannot create a temp file in $rdir"
  tmpo=$(mktemp "$rdir/.AGENTS.new.XXXXXX") || stop "cannot create a temp file in $rdir"
  printf '%s\n' "$wrapped" > "$tmpn" || stop "cannot write the temp file in $rdir"
  # A blank line is added before BEGIN and after END only when the line there holds text (markdown needs one around an HTML comment block).
  if cp -p "$real" "$tmpo" && awk -v b="$bl" -v e="$el" -v nf="$tmpn" -v nonl="$nonl" -v tot="$tot" '
      NR == b { if (NR > 1 && prev !~ /^[[:space:]]*$/) print ""; while ((getline l < nf) > 0) print l; close(nf) }
      NR == e + 1 && $0 !~ /^[[:space:]]*$/ { print "" }
      NR < b { prev = $0 }
      NR < b || NR > e { if (nonl && NR == tot) printf "%s", $0; else print }' "$AG" > "$tmpo" && mv "$tmpo" "$real"; then
    rm -f "$tmpn"
    trap - EXIT INT TERM
    exit 0
  fi
  stop "replacing the tail in $AG failed; $AG is unchanged"
fi
if [ "$PART" = manifest ]; then
  # Writes .claude/harness.json: seeded_files with origin_hash, plus the plugin version.
  WHAT="write .claude/harness.json"
  mf=.claude/harness.json
  [ -f "$TGT/AGENTS.md" ] || stop "$TGT/AGENTS.md does not exist yet: run this at kit Step E"
  if [ ! -d "$TGT/.claude" ] || [ -L "$TGT/.claude" ]; then stop "$TGT/.claude is missing or a symlink: run kit Steps 0 through D first"; fi
  if [ -e "$TGT/$mf" ] || [ -L "$TGT/$mf" ]; then stop "$TGT/$mf already exists"; fi
  pj=${SH%/skills/scaffold/shared}/.claude-plugin/plugin.json
  [ -f "$pj" ] || pj=${SH%/scaffold/shared}/../.claude-plugin/plugin.json
  [ -f "$pj" ] || stop "cannot find .claude-plugin/plugin.json next to the plugin's skills directory"
  ver=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$pj" | head -n 1)
  [ -n "$ver" ] || stop "no version in $pj"
  case "$STACK" in
    fastapi) skills=api-verify ;;
    nestjs) skills=nest-verify ;;
    nextjs) skills="next-verify next-migrate" ;;
    vite-react) skills=vite-verify ;;
  esac
  for s in $skills; do [ -f "$TGT/.claude/skills/$s/SKILL.md" ] || stop "$TGT/.claude/skills/$s/SKILL.md is missing: the stack's verify-skill step comes before Step E"; done
  case "${TC_ADO_WIKI:-false}" in true | false) ;; *) stop "TC_ADO_WIKI takes true or false (got '${TC_ADO_WIKI}')" ;; esac
  # Recovery of a project that already had a manifest (moved to .bak): this run only re-hashes the files on disk, so it cannot prove the project is at the current plugin version. Keep the version the old manifest recorded (0.0.0 when unreadable) and mark the record partial; the next harness-refresh.sh run that brings every file to the templates stamps the current version and clears the mark.
  partial=""
  oldver=""
  bak="$TGT/$mf.bak"
  if [ -f "$bak" ] && [ ! -L "$bak" ]; then
    # Either name, the older templatecentral_version included; two different values are unreadable.
    oldver=$(tr -d '\r\n' < "$bak" | grep -oE '"(protostar|templatecentral)_version"[[:space:]]*:[[:space:]]*"[0-9][0-9.]*"' | sed 's/.*"\([0-9.]*\)"$/\1/' | sort -u)
    case "$oldver" in '' | *"$NL"*) oldver=0.0.0 ;; esac
    if [ "$oldver" != "$ver" ]; then ver=$oldver; partial=1; fi
  fi
  pristine=${SH%/scaffold/shared}/migrate/general/pristine-hashes.txt
  # AGENTS.md and CLAUDE.md are the project's own text once the kit has filled them: recorded as they are on disk and never compared with a template (verify-harness.sh and the gate ratchet already exempt them).
  echo "Project-owned, recorded as they are on disk and not compared with a template: AGENTS.md CLAUDE.md"
  # masked_eq <template> <file>: equal once the template's placeholder lines are dropped from both.
  masked_eq() {
    local ls
    ls=$(grep -n '__TC_' "$1" | cut -d: -f1 | tr '\n' ' ')
    [ "$(wc -l <"$1")" -eq "$(wc -l <"$2")" ] || return 1
    cmp -s <(awk -v ls="$ls" 'BEGIN { n = split(ls, a, " "); for (i = 1; i <= n; i++) d[a[i]] = 1 } !(NR in d)' "$1") \
           <(awk -v ls="$ls" 'BEGIN { n = split(ls, a, " "); for (i = 1; i <= n; i++) d[a[i]] = 1 } !(NR in d)' "$2")
  }
  case "${TC_ROUTE:-scaffold}" in scaffold | adopt) ;; *) stop "TC_ROUTE takes scaffold or adopt (got '${TC_ROUTE}')" ;; esac
  # TC_PART=adopt leaves .claude/.tc-route behind, so an adopted project cannot record "scaffold" by a forgotten TC_ROUTE.
  rtm="$TGT/.claude/.tc-route"
  route=${TC_ROUTE:-scaffold}
  if [ -L "$rtm" ]; then stop "$rtm is a symlink"; fi
  if [ -e "$rtm" ]; then
    [ -f "$rtm" ] || stop "$rtm is not a regular file"
    if [ -z "${TC_ROUTE:-}" ]; then route=adopt
    elif [ "$TC_ROUTE" != adopt ]; then stop "TC_PART=adopt ran in $TGT (it left $rtm), but TC_ROUTE is $TC_ROUTE: an adopted project records adopt; remove $rtm only if this is a scaffold"
    fi
  fi
  sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
  # tpl_sha <template>: the hash of the template as STACK receives it (tc-only blocks resolved), so a marker file compares with the copy the project holds.
  tpl_sha() { local t r; t=$(mktemp "${TMPDIR:-/tmp}/tc-copy.XXXXXX") || return 1; if resolve_tc_only "$1" "$t"; then sha "$t"; r=$?; else r=1; fi; rm -f -- "$t"; return $r; }
  # Core seeded files, then every hook, in fixed order; absent files are left out.
  list=$(
    printf '%s\n' AGENTS.md CLAUDE.md .claude/settings.json vitest.config.ts vitest.config.mts vite.config.ts
    for s in $skills; do printf '.claude/skills/%s/SKILL.md\n' "$s"; done
    printf '%s\n' .claude/skills/skill-audit/SKILL.md
    # Only hooks the plugin ships: a user's own hook in .claude/hooks is never recorded as seeded.
    (cd "$TGT" && find .claude/hooks -type f 2>/dev/null | LC_ALL=C sort) | while IFS= read -r hk; do
      for ht in "$SH"/template* "${SH%/shared}/$STACK"/template*; do
        if [ -f "$ht/$hk" ]; then printf '%s\n' "$hk"; break; fi
      done
    done
    printf '%s\n' lefthook.yml .lefthook/commit-msg.sh .lefthook/pre-push/harness-base .gitleaks.toml .claude/comment-hygiene-patterns.txt \
      .github/workflows/ci.yml azure-pipelines/protostar-gates.yml azure-pipelines/protostar-code-gates.yml azure-pipelines/protostar-test-gates.yml azure-pipelines.yml .claude/ci-gates.sh .claude/gates.txt \
      .claude/verify-harness.sh .claude/regen-harness.sh scripts/check-docs.sh scripts/test-budget.sh scripts/gate-ratchet.sh \
      scripts/check-shared-gates.sh scripts/check-affected-tests.sh scripts/run-verify.sh scripts/check-harness-base.sh scripts/set-coverage-floor.sh scripts/smoke.sh scripts/check-head-match.sh scripts/check-supply-chain.sh scripts/check-workflows.sh scripts/check-env-example.sh scripts/check-dockerfile.sh scripts/check-dead-code.sh scripts/check-workarounds.sh scripts/scan-secrets.sh scripts/lib.sh scripts/seeded-diff.sh scripts/check-route-logging.mjs scripts/gate-baseline.sh scripts/gate-baselined.sh scripts/remove-harness.sh scripts/check-bundle-size.sh scripts/check-test-count.sh scripts/check-red-on-base.sh scripts/check-comments.sh scripts/check-comments.mjs scripts/check-comments.py scripts/check-duplicate-tests.sh scripts/duplicate-tests-ts.mjs scripts/assertless_tests_py.py scripts/check-exclude-reasons.sh scripts/seeded-files.sh scripts/check-change-size.sh scripts/check-licences.sh scripts/generate-sbom.sh scripts/py-env.py scripts/check-py-sonar.sh scripts/check-dup-literals.py scripts/py-test-dirs.sh scripts/hook-shim.sh scripts/check-contract.sh scripts/check-import-layers.sh scripts/export-openapi.py scripts/export-openapi.mjs .claude/allowed-licences.txt .claude/bundle-budget.txt .claude/change-size-exclude.txt .claude/licence-exceptions.txt .claude/review-checklist.txt .claude/review-checklist-stack.txt .claude/agents/code-reviewer.md .claude/registry-hosts.txt .claude/release-age-exclude.txt \
      .claude/skills/test-consolidate/SKILL.md docs/adr/0001-test-each-behaviour-once.md docs/harness.md .github/dependabot.yml
  )
  # The exact paths the plugin ships under scripts/, .lefthook/ and .claude/: the only ones seeded-files.sh may exempt. The ratchet freezes this file.
  sp=.claude/seeded-paths.txt
  shipped_one() {
    case "$1" in
      scripts/*/*) return 0 ;;
      scripts/* | .lefthook/* | .claude/*) ;;
      *) return 0 ;;
    esac
    if [ -f "$TGT/$1" ] && [ ! -L "$TGT/$1" ]; then printf '%s\n' "$1"; fi
  }
  shipped=$(printf '%s\n' "$list" | while IFS= read -r p; do shipped_one "$p"; done | LC_ALL=C sort -u) || stop "cannot build the shipped-path list"
  [ -n "$shipped" ] || stop "no shipped script found in $TGT"
  if [ -L "$TGT/$sp" ] || { [ -e "$TGT/$sp" ] && [ ! -f "$TGT/$sp" ]; }; then stop "$TGT/$sp is a symlink or not a regular file"; fi
  # Built under a temporary name and moved into place only after harness.json is written, so a stop leaves neither file and a rerun is safe; an upgrade that moved the old harness.json aside replaces the old list too.
  tmps="$TGT/$sp.tmp.$$"
  tmpnew "$tmps" || stop "cannot create $tmps: the name is taken or the folder is not writable"
  trap 'rm -f -- "$tmps" "$TGT/$mf.tmp.$$"' EXIT
  printf '%s\n' "$shipped" > "$tmps" || stop "writing $TGT/$sp failed"
  list="$list$NL$sp"
  body=""
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    src="$TGT/$p"
    if [ "$p" = "$sp" ]; then src=$tmps; fi
    if [ -L "$src" ]; then stop "$src is a symlink"; fi
    [ -f "$src" ] || continue
    case "$p" in *[\"\\]*) stop "the path $p holds a quote or backslash" ;; esac
    case "$p" in *"$TAB"*) stop "the path $p holds a tab" ;; esac
    h=$(sha "$src") || stop "cannot hash $p"
    # Fail closed: a file that is not byte-identical to the plugin's template is never recorded as matching it. The record keeps the hash the old manifest held (or, with none, the template's), the manifest is marked partial, and the version drops to the old one.
    if [ "$p" != "$sp" ]; then
      cand=""; fbh=""; have=0; ok=0; inscope=0
      case "$p" in scripts/*/*) ;; scripts/* | .lefthook/* | .claude/*) inscope=1 ;; esac
      for ht in "$SH"/template* "${SH%/shared}/$STACK"/template*; do
        # the other language's variant of a template is not this project's
        case "$ht" in *-py) [ "$STACK" = fastapi ] || continue ;; *-ts) [ "$STACK" != fastapi ] || continue ;; esac
        [ -f "$ht/$p" ] || continue
        if ! grep -q '__TC_' "$ht/$p"; then
          have=1; th=$(tpl_sha "$ht/$p") || stop "cannot resolve the tc-only blocks in $ht/$p"; cand="$cand $th"
          if [ "$th" = "$h" ]; then ok=1; fi
        elif [ "$inscope" -eq 1 ]; then
          # A placeholder template of a harness file the kit never edits: equal once the placeholder lines are dropped from both. AGENTS.md and CLAUDE.md are the project's own text and are not compared.
          have=1; fbh=$(sha "$ht/$p")
          if masked_eq "$ht/$p" "$src"; then ok=1; fi
        fi
      done
      if [ "$have" -eq 1 ] && [ "$ok" -eq 0 ]; then
        # The old record's hash is trusted only when it is the hash of a released template; any other value (a tampered or weakened entry) is replaced by the template's, so the file still compares as modified.
        oldh=""
        if [ -f "$bak" ] && [ ! -L "$bak" ]; then
          # the old manifest may be pretty-printed: the entry is the innermost object that names this path
          oldh=$(tr -d '\r\n' < "$bak" | grep -o '{[^{}]*}' | grep -F "\"$p\"" | sed -n 's/.*"origin_hash"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*/\1/p' | head -n 1) || oldh=""
          # a hash from an older release is trusted too, but only when pristine-hashes.txt lists it for this very path
          if [ -n "$oldh" ] && ! case " $cand " in *" $oldh "*) true ;; *) false ;; esac; then
            if ! { [ -s "$pristine" ] && awk -F '\t' -v h="$oldh" -v p="$p" '$1 == h && $3 == p { f = 1; exit } END { exit !f }' "$pristine"; }; then oldh=""; fi
          fi
        fi
        h=${oldh:-${cand# }}
        h=${h%% *}
        [ -n "$h" ] || h=$fbh
        # The project's own coverage configs hold the coverage floor, so a difference there is the project's content, not a stale harness file: the record keeps the template hash (a refresh then offers the template as a .protostar-new file) and the manifest is not partial.
        case "$p" in
          vitest.config.ts | vitest.config.mts | vite.config.ts) ;;
          *)
            partial=1
            if [ -z "$oldver" ]; then ver=0.0.0; elif [ "$oldver" != "$ver" ]; then ver=$oldver; fi
            echo "NOT RECORDED AS CURRENT: $p differs from the plugin's template; its record keeps the ${oldh:+old }hash of the template and the manifest is marked partial." ;;
        esac
      fi
    fi
    body="$body,$NL    \"$p\": { \"origin_hash\": \"$h\", \"path\": \"$p\" }"
  done <<TC_LIST
$list
TC_LIST
  [ -n "$body" ] || stop "no seeded file found in $TGT"
  tmp="$TGT/$mf.tmp.$$"
  tmpnew "$tmp" || stop "cannot create $tmp: the name is taken or the folder is not writable"
  {
    printf '{\n  "protostar_version": "%s",\n  "stack": "%s",\n  "seeded_at": "%s",\n' "$ver" "$STACK" "$(date -u +%Y-%m-%d)"
    printf '  "adoWiki": %s,\n' "${TC_ADO_WIKI:-false}"
    if [ -n "$partial" ]; then printf '  "refresh": "partial",\n'; fi
    printf '  "route": "%s",\n' "$route"
    printf '  "seeded_files": {%s\n  }\n}\n' "${body#,}"
  } > "$tmp" || { rm -f -- "$tmp"; stop "writing $TGT/$mf failed"; }
  mv -- "$tmp" "$TGT/$mf" || { rm -f -- "$tmp"; stop "writing $TGT/$mf failed"; }
  mv -- "$tmps" "$TGT/$sp" || stop "writing $TGT/$sp failed after $mf was written: remove $mf and rerun this part"
  rm -f -- "$rtm"
  echo "Wrote $TGT/$mf ($(printf '%s' "$body" | grep -c origin_hash) entries, protostar_version $ver)."
  if [ -n "$partial" ]; then echo "Recorded the old version and \"refresh\": \"partial\": run harness-refresh.sh on the project to bring it to the current templates."; fi
  exit 0
fi
if [ "$PART" = adopt ]; then
  # Adopt: add what a project built without templateCentral lacks, one missing line at a time, never touching a line it has.
  WHAT="adopt the harness"
  [ -d "$TGT" ] || stop "$TGT is not a directory"
  [ -f "$SK/template/.gitignore" ] || stop "$SK/template/.gitignore is missing"
  # Before the manifest exists, leave the proof that this is the adopt route; the manifest step reads it and removes it.
  if [ ! -e "$TGT/.claude/harness.json" ] && [ ! -L "$TGT/.claude/harness.json" ]; then
    if [ -L "$TGT/.claude" ] || [ -L "$TGT/.claude/.tc-route" ]; then stop "$TGT/.claude or its .tc-route is a symlink"; fi
    mkdir -p "$TGT/.claude" || stop "cannot create $TGT/.claude"
    printf 'adopt\n' > "$TGT/.claude/.tc-route" || stop "cannot write $TGT/.claude/.tc-route"
  fi
  # append_missing <project file> <source file> <pattern...>: appends each pattern that the source lists and the project file lacks as a whole line.
  append_missing() {
    local dest=$1 src=$2 pat added="" cr="" eol lf
    shift 2
    if [ -L "$dest" ]; then stop "$dest is a symlink"; fi
    [ -e "$dest" ] || : > "$dest" || stop "cannot create $dest"
    [ -f "$dest" ] || stop "$dest is not a regular file"
    # A file with CRLF line endings keeps them: lines compare without the trailing CR and new lines end in CRLF.
    if [ -s "$dest" ] && grep -q "$CR\$" "$dest"; then cr=$CR; fi
    lf="$dest.tc-lf.$$"
    tmpnew "$lf" || stop "cannot create $lf: the name is taken or the folder is not writable"
    tr -d '\r' < "$dest" > "$lf" || { rm -f -- "$lf"; stop "cannot read $dest"; }
    for pat in "$@"; do
      [ -n "$pat" ] || continue
      grep -qxF -- "$pat" "$src" || continue
      if grep -qxF -- "$pat" "$lf"; then continue; fi
      added="$added$pat$NL"
    done
    rm -f -- "$lf"
    [ -n "$added" ] || return 0
    eol="$cr$NL"
    # A last line with no line feed is closed first; one that already ends in a bare CR only needs the LF, so it never becomes CR CR LF.
    if [ -s "$dest" ] && [ "$(tail -c 1 "$dest" | wc -l)" -eq 0 ]; then
      if [ "$(tail -c 1 "$dest" | tr -d '\r' | wc -c)" -eq 0 ]; then printf '%s' "$NL" >> "$dest" || stop "cannot write $dest"; else printf '%s' "$eol" >> "$dest" || stop "cannot write $dest"; fi
    fi
    { printf '# Added by templateCentral: %s%s' "${am_note:-files the harness gates write}" "$eol"; printf '%s' "$added" | while IFS= read -r l; do printf '%s%s' "$l" "$eol"; done; } >> "$dest" || stop "cannot write $dest"
    printf 'Appended to %s:\n%s' "$dest" "$added"
  }
  gi_common=".agents${NL}.claude/skill-usage.log${NL}diff-cover.txt${NL}sbom.json"
  case "$V" in
    ts) gi_stack="/coverage${NL}*.tsbuildinfo${NL}/dist${NL}/dist/" ;;
    py) gi_stack="/dist/${NL}.coverage${NL}.coverage.*${NL}coverage.xml${NL}htmlcov/${NL}.pytest_cache/${NL}.pyright/${NL}.ruff_cache/" ;;
  esac
  gi_pats=()
  while IFS= read -r l; do [ -z "$l" ] || gi_pats+=("$l"); done <<TC_PATS
$gi_common
$gi_stack
TC_PATS
  # Patterns not in the stack's own .gitignore (sbom.json, .coverage.* that pytest-xdist and pytest-cov write per worker) come from this script, so source them from a temp list that holds both.
  srcl="$TGT/.gitignore.tc-src.$$"
  tmpnew "$srcl" || stop "cannot create $srcl"
  { cat "$SK/template/.gitignore"; printf 'sbom.json\n.coverage.*\n'; } > "$srcl" || { rm -f -- "$srcl"; stop "cannot read $SK/template/.gitignore"; }
  append_missing "$TGT/.gitignore" "$srcl" "${gi_pats[@]}"
  rm -f -- "$srcl"
  # A project .gitignore with a broad pattern (create-next-app's .env*) also ignores .env.example, which the env-example gate needs committed: add the negation when git says it is ignored.
  if git -C "$TGT" rev-parse --git-dir > /dev/null 2>&1 && git -C "$TGT" check-ignore -q .env.example 2> /dev/null; then
    if [ -n "$(tail -c 1 "$TGT/.gitignore")" ]; then printf '\n' >> "$TGT/.gitignore" || stop "cannot write $TGT/.gitignore"; fi
    printf '!.env.example\n' >> "$TGT/.gitignore" || stop "cannot write $TGT/.gitignore"
    echo "Appended to $TGT/.gitignore: !.env.example (the project's patterns ignored it, so it could never be committed)."
  fi
  # Day one: the changelog gate needs a fragment in changelog.d/ for a src/ change, and git cannot track an empty folder, so the first fragment would have no folder to go in. A README there (the gate ignores it as a fragment) names the form and makes the folder exist after a clone. An existing changelog.d is never touched.
  if [ ! -e "$TGT/changelog.d" ] && [ ! -L "$TGT/changelog.d" ]; then
    mkdir -p -- "$TGT/changelog.d" || stop "cannot create $TGT/changelog.d"
    # shellcheck disable=SC2016
    printf '# Changelog fragments\n\nAdd one file per change: `changelog.d/<slug>.<added|changed|removed|fixed|security>.md`, holding one or more bullets that start with `- `. A push that changes source code needs one.\n' > "$TGT/changelog.d/README.md" || stop "cannot write $TGT/changelog.d/README.md"
    echo "Wrote $TGT/changelog.d/README.md (the folder the changelog gate reads fragments from)."
  fi
  # Files this part writes or edits must pass the project's own prettier --check (its .prettierrc may differ from the defaults): a checksum snapshot tells afterwards which ones changed.
  fmt_sum() { local f; for f in knip.jsonc eslint.config.mjs package.json; do printf '%s:%s\n' "$f" "$(cksum 2>/dev/null < "$TGT/$f")"; done; }
  fmt_before=$(fmt_sum)
  if [ "$V" = ts ]; then
    # Prettier would reformat hash-guarded seeded files and fail the format check, so the ignore file lists what this stack's own one lists.
    [ -f "$SK/template/.prettierignore" ] || stop "$SK/template/.prettierignore is missing"
    if [ ! -e "$TGT/.prettierignore" ] && [ ! -L "$TGT/.prettierignore" ]; then
      # A project with none gets the whole stack file: Prettier 2 reads only this file and would lose the ignores it took from .gitignore.
      cp -f -- "$SK/template/.prettierignore" "$TGT/.prettierignore" || stop "cannot write $TGT/.prettierignore"
      echo "Wrote $TGT/.prettierignore from the stack template."
    else
      am_note="seeded files prettier must not reformat"
      append_missing "$TGT/.prettierignore" "$SK/template/.prettierignore" .claude lefthook.yml .github/ azure-pipelines.yml azure-pipelines/ .gitleaks.toml scripts/check-comments.mjs scripts/duplicate-tests-ts.mjs scripts/export-openapi.mjs
      am_note=""
    fi
    # The seeded CI step and the pre-push duplication check run `pnpm exec jscpd`, which fails with "command not found" when the project does not declare it. Declare it at the version the stack template pins; the install itself stays the user's `pnpm install`.
    pj="$TGT/package.json"
    if [ -f "$pj" ] && [ ! -L "$pj" ]; then
      pins=()
      for dep in jscpd eslint-plugin-sonarjs; do
        jv=$(sed -n "/^[[:space:]]*\"$dep\":/{s/^[[:space:]]*\"$dep\":[[:space:]]*\"\([^\"]*\)\".*/\1/;p;q;}" "$SK/template/package.json")
        [ -n "$jv" ] || stop "$SK/template/package.json has no $dep version"
        pins+=("$dep@$jv")
      done
      # eslint-plugin-sonarjs carries the complexity rule the live check probes; the config edit below needs it declared.
      node -e '
        const fs = require("fs"), f = process.argv[1], pins = process.argv.slice(2);
        const text = fs.readFileSync(f, "utf8"), pkg = JSON.parse(text);
        const dev = Object.assign({}, pkg.devDependencies), added = [];
        for (const pin of pins) {
          const i = pin.lastIndexOf("@"), name = pin.slice(0, i);
          if ((pkg.dependencies && pkg.dependencies[name]) || dev[name]) continue;
          dev[name] = pin.slice(i + 1); added.push(pin);
        }
        if (!added.length) process.exit(0);
        pkg.devDependencies = Object.fromEntries(Object.entries(dev).sort(([a], [b]) => (a < b ? -1 : 1)));
        const m = /^[ \t]+/m.exec(text);
        fs.writeFileSync(f, JSON.stringify(pkg, null, m ? m[0] : 2) + (text.endsWith("\n") ? "\n" : ""));
        console.log("Declared " + added.join(", ") + " in devDependencies of " + f + ": run pnpm install to fetch it.");
      ' "$pj" "${pins[@]}" || stop "cannot declare jscpd and eslint-plugin-sonarjs in $pj (is it valid JSON?)"
      # Seeded gate lines (adopt-install.md steps 7 and 7a): rewire check, test:ci and lint when the project's script is a plain known form; any other form stays a manual step with the reason named.
      node - "$pj" "$SK/template/package.json" <<'JS' || stop "cannot rewire the scripts in $pj"
const fs = require("fs"), path = require("path");
const [f, tf] = process.argv.slice(2);
const text = fs.readFileSync(f, "utf8"), pkg = JSON.parse(text), tpl = JSON.parse(fs.readFileSync(tf, "utf8"));
if (pkg.scripts === undefined) pkg.scripts = {};
const scripts = pkg.scripts && typeof pkg.scripts === "object" && !Array.isArray(pkg.scripts) ? pkg.scripts : null;
if (!scripts) process.exit(0);
const arg = "[^;|&<>$`()\\\\]*";
const known = [
  new RegExp("^prettier --check" + "( " + arg + ")?$"),
  new RegExp("^eslint( " + arg + ")?$"),
  /^tsc --noEmit$/,
  /^node scripts\/check-route-logging\.mjs$/,
  /^bash scripts\/gate-baselined\.sh [a-z-]+ -- [^;|&<>$`()\\]+$/,
];
const plainLink = (seg) => known.some((r) => r.test(seg));
const plainChain = (line, depth) => {
  if (/[;|<>$`()\\]/.test(line.replace(/ && /g, " "))) return false;
  return line.split(" && ").every((raw) => {
    const seg = raw.trim();
    if (plainLink(seg)) return true;
    const m = /^(?:pnpm run|pnpm|npm run) ([A-Za-z0-9:_-]+)$/.exec(seg);
    return !!(m && depth === 0 && typeof scripts[m[1]] === "string" && plainChain(scripts[m[1]], 1));
  });
};
const out = [];
let changed = false;
const manual = (name, why) => out.push("NOTE: package.json script " + name + " " + why + " (adopt-install.md steps 7 and 7a); the harness-live check and the first-push gate stay red until it carries the seeded line.");
// A test:ci script makes check-duplicate-tests.sh read the project as one that declares tests, and it exits 2 when it finds no test file; vitest itself fails the same way. So a project with no runner and no test file does not get one.
const holdsTests = () => {
  const d = Object.assign({}, pkg.dependencies, pkg.devDependencies);
  if (d.vitest || d.jest) return true;
  const walk = (dir) => fs.readdirSync(dir, { withFileTypes: true }).some((e) => {
    if (e.isDirectory()) return !["node_modules", ".git"].includes(e.name) && walk(path.join(dir, e.name));
    return /\.(test|spec)\.[cm]?[jt]sx?$/.test(e.name);
  });
  return walk(path.dirname(f));
};
const move = (name, keep, why) => {
  const want = tpl.scripts && tpl.scripts[name];
  if (!want) return;
  const cur = scripts[name];
  if (cur === want) return;
  if (cur === undefined && name === "test:ci" && !holdsTests()) { out.push("NOTE: package.json script test:ci was not added: the project has no vitest or jest dependency and no test file, and the duplicate-tests gate fails a project that declares tests without having any. Add the tests, then add the test:ci line of the stack's template/package.json (adopt-install.md step 7)."); return; }
  if (cur === undefined) { scripts[name] = want; changed = true; out.push("Added package.json script " + name + " (seeded line)."); return; }
  if (typeof cur !== "string" || !why(cur)) return manual(name, "is not a plain known form");
  if (scripts[keep] !== undefined) return manual(name, "is not the seeded line and " + keep + " already exists, so the old line cannot be moved there");
  scripts[keep] = cur; scripts[name] = want; changed = true;
  out.push("Rewired package.json script " + name + " to the seeded line; the old line is kept as " + keep + (name === "test:ci" ? ", not chained: pre-push runs the unit tests only, so run " + keep + " (an e2e that needs a database) in the project's pipeline. If pre-push stops with Hook timed out in 10000ms, a unit test is waiting for a service: mock it." : "."));
};
move("check", "check:project", (c) => plainChain(c, 0));
// A plain vitest or jest unit run, optionally followed by more plain runners (a second e2e command that may need a database): the whole line moves to test:ci:project and is not chained, so pre-push runs the unit tests only. Nothing seeded runs test:ci:project, neither the pre-push hook nor the seeded pipeline files: the project's own pipeline must run it (the printed message and adopt-install.md step 7 say so).
const runner = /^(?:vitest|jest)(?: [A-Za-z0-9=:@./,"'*{}_-]+)*$/;
move("test:ci", "test:ci:project", (c) => /^vitest( run| --run)?( --coverage)?( --reporter=[A-Za-z-]+)?$/.test(c) || (!/[;|<>$`()\\]/.test(c.replace(/ && /g, " ")) && c.includes(" && ") && runner.test(c.split(" && ")[0].trim()) && c.split(" && ").slice(1).every((x) => /^[A-Za-z0-9@][^;|&<>$`()\\]*$/.test(x.trim()))));
const lint = scripts.lint;
if (typeof lint === "string" && !lint.includes("gate-baselined.sh")) {
  // Only paths, --fix, --cache and --max-warnings (either spelling) are understood; any other flag may take a separate value token, so it stays manual.
  const t = lint.split(/\s+/).filter((x) => x !== "");
  const rest = [];
  let ok = t[0] === "eslint" && !/[;|&<>$`()\\]/.test(lint);
  for (let i = 1; ok && i < t.length; i++) {
    const x = t[i];
    if (x === "--cache" || /^--max-warnings=\d+$/.test(x)) continue;
    if (x === "--max-warnings") { if (/^\d+$/.test(t[i + 1] || "")) i++; else ok = false; continue; }
    if (x === "--fix" || !x.startsWith("-")) { rest.push(x); continue; }
    ok = false;
  }
  if (!ok) manual("lint", "is not a plain eslint command (" + JSON.stringify(lint) + ")");
  else if (scripts["lint:project"] !== undefined) manual("lint", "has a lint:project already, so the old line " + JSON.stringify(lint) + " cannot be moved there");
  else {
    scripts["lint:project"] = lint;
    scripts.lint = ("bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 " + rest.join(" ")).trim();
    changed = true;
    out.push("Rewired package.json script lint to the gate-baselined wrapper (--cache and any --max-warnings dropped); the old line " + JSON.stringify(lint) + " is kept as lint:project.");
  }
}
if (changed) {
  const m = /^[ \t]+/m.exec(text);
  fs.writeFileSync(f, JSON.stringify(pkg, null, m ? m[0] : 2) + (text.endsWith("\n") ? "\n" : ""));
}
for (const l of out) console.log(l);
JS
    else
      echo "No package.json in $TGT: declare jscpd (the version in the stack template) in the project's dev dependencies yourself."
    fi
    # Complexity rule (adopt-install.md step 8): edit eslint.config.mjs only in a closed shape, else print the manual step. A config that already names the rule is left alone, whatever its limit.
    ec="$TGT/eslint.config.mjs"
    ec_manual="NOTE: add eslint-plugin-sonarjs and set 'sonarjs/cognitive-complexity': ['error', 15] in the flat eslint config yourself (adopt-install.md step 8); the live complexity check fails until then."
    if [ -f "$ec" ] && [ ! -L "$ec" ]; then
      if grep -q 'sonarjs/cognitive-complexity' "$ec"; then :
      elif grep -q "$CR" "$ec" || [ "$(grep -c '^export default ' "$ec")" -ne 1 ] || ! grep -Eq '^export default (\[|[A-Za-z_$][A-Za-z0-9_$]*;$|tseslint\.config\(|defineConfig\()' "$ec"; then echo "$ec_manual"
      else
        cov_ign=$(sed -n 's/^coverage-ignore=//p' "$SH/seeded-ignores.txt" 2>/dev/null | head -n 1)
        [ -n "$cov_ign" ] || stop "$SH/seeded-ignores.txt is missing or has no coverage-ignore line"
        tmpe="$ec.tc-new.$$"
        tmpnew "$tmpe" || stop "cannot create $tmpe"
        { awk 'BEGIN { lead = 1; inb = 0; done = 0 }
          { if (lead) {
              if (inb) { if ($0 ~ /\*\//) inb = 0; print; next }
              if ($0 ~ /^[ \t]*\/\*/) { if ($0 !~ /\*\//) inb = 1; print; next }
              if ($0 ~ /^[ \t]*\/\// || $0 ~ /^[ \t]*$/) { print; next }
              lead = 0; print "import tcSonarjs from '"'"'eslint-plugin-sonarjs'"'"';"; done = 1
            }
            print }
          END { if (!done) print "import tcSonarjs from '"'"'eslint-plugin-sonarjs'"'"';" }' "$ec" | sed 's/^export default /const tcBase = /'; printf "\nconst tcConfig = [\n  ...[tcBase].flat(),\n  { ignores: ['%s'] },\n  {\n    plugins: { sonarjs: tcSonarjs.configs.recommended.plugins.sonarjs },\n    rules: { 'sonarjs/cognitive-complexity': ['error', 15] },\n  },\n];\n\nexport default tcConfig;\n" "$cov_ign"; } > "$tmpe" || { rm -f -- "$tmpe"; stop "cannot write $tmpe"; }
        cat "$tmpe" > "$ec" || { rm -f -- "$tmpe"; stop "cannot write $ec"; }
        rm -f -- "$tmpe"
        echo "Added the sonarjs/cognitive-complexity rule (error, 15) and the coverage/** ignore as the last blocks of $ec."
      fi
    else
      echo "$ec_manual"
    fi
  fi
  if [ "$V" = ts ]; then
    # Dead-code gate (adopt-install.md step 10): without knip.jsonc the gate fails, never skips. A project with none gets the stack file's $schema, entry and ignore keys, each with its reason comment, and without the scaffold's example-file entries. An existing knip config is never touched.
    kn="$TGT/knip.jsonc"
    if [ ! -e "$kn" ] && [ ! -L "$kn" ] && [ ! -e "$TGT/knip.json" ] && [ ! -L "$TGT/knip.json" ]; then
      kt="$SK/template/knip.jsonc"
      [ -f "$kt" ] || stop "$kt is missing"
      kh=$(sed -n '1,6p' "$kt")
      case "$kh" in
        "{$NL  \"\$schema\": "*"$NL  // reason: "*"$NL  \"entry\": "*"$NL  // reason: "*"$NL  \"ignore\": "*",") ;;
        *) stop "$kt does not start with the \$schema, entry and ignore keys this step copies" ;;
      esac
      # The seeded pipeline file names the vitest binary; a project with no tests has no vitest, so knip would record "unlisted binary vitest" as a baseline row. ts_no_tests is the one rule that run-verify and harness-live use.
      # jscpd is the one devDependency the adopt part declares that no import reaches (the duplication gate runs it by name, and eslint-plugin-sonarjs is imported by the eslint config), so knip would report it as unused.
      kd="  // reason: the duplication gate runs jscpd by name, never from an import${NL}  \"ignoreDependencies\": [\"jscpd\"]"
      # adopt-install step 8c installs pino-pretty, which the seeded logger names only as a transport string.
      if [ "$STACK" = nextjs ]; then kd="  // reason: the duplication gate runs jscpd by name, and the seeded logger names pino-pretty only as a transport string; neither is imported${NL}  \"ignoreDependencies\": [\"jscpd\", \"pino-pretty\"]"; fi
      kv=
      # shellcheck disable=SC1091
      if (. "$SH/template/scripts/lib.sh" 2> /dev/null && declare -F ts_no_tests > /dev/null && ts_no_tests "$TGT"); then
        kv="  // reason: the seeded pipeline file runs vitest; this project has no tests and no vitest yet, so knip must not report the binary as unlisted. Remove this line once vitest is a dependency${NL}  \"ignoreBinaries\": [\"vitest\"]"
      fi
      { printf '%s\n' "$kh"; if [ -n "$kv" ]; then printf '%s,\n%s\n' "$kd" "$kv"; else printf '%s\n' "$kd"; fi; printf '}\n'; } > "$kn" || { rm -f -- "$kn"; stop "cannot write $kn"; }
      echo "Wrote $kn from the stack template (\$schema, entry and ignore only): run pnpm add -D knip and pnpm exec knip, then record its findings in the gate baseline (adopt-install.md step 10)."
    fi
  fi
  if [ "$V" = ts ]; then
    # Entries minimumReleaseAgeExclude already holds are recorded once in the allow-list, so the supply-chain gate accepts exactly those; a later entry is refused. Refresh never writes here. Each accepted entry is printed for a human to review.
    rl="$TGT/.claude/release-age-exclude.txt"
    if [ -f "$TGT/pnpm-workspace.yaml" ] && [ ! -L "$TGT/pnpm-workspace.yaml" ]; then
      # A range exclude (two exact versions joined by ||) is not a name the allow-list can hold: split each exact-version range into one list line per version, in place.
      pw="$TGT/pnpm-workspace.yaml"
      if grep -Eq '^[[:space:]]*-[[:space:]]+["'"'"']?(@?[A-Za-z0-9._/-]+)@[0-9][^ ]*([[:space:]]+\|\|[[:space:]]+[0-9][^ "'"'"']*)+["'"'"']?[[:space:]]*$' "$pw"; then
        # The old file stays as .tc-bak so the split can be undone; an existing .tc-bak is never overwritten.
        # A .tc-bak that is a regular file with the exact bytes of the workspace file is the leftover of a run that stopped before the split was written: the split is still undoable from it, so a rerun keeps it. Any other .tc-bak is not touched.
        if [ -L "$pw.tc-bak" ] || { [ -e "$pw.tc-bak" ] && ! cmp -s -- "$pw" "$pw.tc-bak"; }; then stop "$pw.tc-bak already exists and is not a copy of the current $pw: move it away, then run this step again"; fi
        if [ ! -e "$pw.tc-bak" ]; then cp -p -- "$pw" "$pw.tc-bak" || stop "cannot write $pw.tc-bak"; fi
        rm -f -- "$pw".tc-new.* # temp files of an earlier run that stopped; removed only once the step is sure to go on
        pwt="$pw.tc-new.$$"
        tmpnew "$pwt" || stop "cannot create $pwt"
        perl -ne '
          my $eol = s/(\r?\n)\z// ? $1 : "";
          if (/^([ \t]*)-[ \t]+(["\x27]?)(@?[A-Za-z0-9._\/-]+)@(\d[^\s"\x27|]*)((?:[ \t]+\|\|[ \t]+\d[^\s"\x27|]*)+)\2[ \t]*\z/) {
            my ($i, $q, $n, $v, $r) = ($1, $2, $3, $4, $5);
            my @v = ($v, map { s/^\s*\|\|\s*//r } split /(?=\s+\|\|)/, $r);
            print "$i- $q$n\@$_$q$eol" for @v;
            print STDERR "Split the range exclude $n\@" . join(" || ", @v) . " in pnpm-workspace.yaml into one entry per version (old file kept as pnpm-workspace.yaml.tc-bak).\n";
          } else { print $_ . $eol }
        ' "$pw" > "$pwt" || { rm -f -- "$pwt"; stop "cannot split the range excludes in $pw"; }
        cat "$pwt" > "$pw" || { rm -f -- "$pwt"; stop "cannot write $pw"; }
        rm -f -- "$pwt"
        # When git holds the original (tracked, and HEAD has the same bytes), the backup is redundant and would stay as an untracked file: remove it and say how to undo.
        if git -C "$TGT" ls-files --error-unmatch -- pnpm-workspace.yaml >/dev/null 2>&1 && [ "$(git -C "$TGT" show HEAD:pnpm-workspace.yaml 2>/dev/null | cksum)" = "$(cksum < "$pw.tc-bak")" ]; then
          rm -f -- "$pw.tc-bak" && echo "Removed pnpm-workspace.yaml.tc-bak: git holds the original (undo the split with: git checkout -- pnpm-workspace.yaml)."
        fi
      fi
      ex_ok=0
      ex=$(cd "$TGT" && bash "$SH/template/scripts/check-supply-chain.sh" --list-excludes) && ex_ok=1
      if [ "$ex_ok" -eq 0 ]; then
        echo "NOTE: minimumReleaseAgeExclude could not be read as exact package names (messages above), so no entry was recorded and check-supply-chain will refuse it. Fix the entries, then run this step again."
      elif [ -n "$ex" ]; then
        [ -L "$TGT/.claude" ] && stop "$TGT/.claude is a symlink"
        mkdir -p "$TGT/.claude" || stop "cannot create $TGT/.claude"
        if [ ! -e "$rl" ] && [ ! -L "$rl" ]; then cp -- "$SH/template/.claude/release-age-exclude.txt" "$rl" || stop "cannot write $rl"; fi
        srcl="$TGT/.claude/release-age-exclude.tc-src.$$"
        tmpnew "$srcl" || stop "cannot create $srcl"
        printf '%s\n' "$ex" > "$srcl" || { rm -f -- "$srcl"; stop "cannot write $srcl"; }
        ex_pats=()
        while IFS= read -r l; do [ -z "$l" ] || ex_pats+=("$l"); done <<TC_PATS
$ex
TC_PATS
        am_note="release-age exemptions the project already had at adoption"
        append_missing "$rl" "$srcl" "${ex_pats[@]}"
        am_note=""
        rm -f -- "$srcl"
        printf 'Release-age exemption accepted at adoption (review each): %s\n' "${ex_pats[@]}"
      fi
    fi
  fi
  if [ "$V" = ts ]; then
    # Format what this part wrote or edited with the project's own prettier, so the first push's prettier --check passes whatever its .prettierrc says (trailingComma and the like). Without an installed prettier the exact command is printed.
    fmt_after=$(fmt_sum)
    fmt_files=()
    for f in knip.jsonc eslint.config.mjs package.json; do
      if [ "$(printf '%s\n' "$fmt_before" | grep "^$f:")" != "$(printf '%s\n' "$fmt_after" | grep "^$f:")" ] && [ -f "$TGT/$f" ] && [ ! -L "$TGT/$f" ]; then fmt_files+=("$f"); fi
    done
    if [ "${#fmt_files[@]}" -gt 0 ]; then
      if [ -x "$TGT/node_modules/.bin/prettier" ] && (cd "$TGT" && ./node_modules/.bin/prettier --write -- "${fmt_files[@]}" >/dev/null); then
        echo "Formatted with the project's prettier: ${fmt_files[*]}."
      else
        echo "NOTE: run pnpm install, then pnpm exec prettier --write ${fmt_files[*]} (files this step wrote or edited; prettier --check fails on the first push until they are formatted)."
      fi
    fi
  fi
  if [ "$V" = py ]; then
    rd="$TGT/requirements-dev.txt"
    if [ -f "$rd" ] && [ ! -L "$rd" ]; then
      add=""
      for pkg in pyright pytest-cov lefthook; do
        if grep -qiE "^[[:space:]]*$pkg([[:space:]]*[<>=!~;\[]|[[:space:]]*\$|[[:space:]]*#)" "$rd"; then continue; fi
        line=$(grep -iE "^$pkg([<>=!~]|\$)" "$SK/template/requirements-dev.txt" | head -n 1)
        [ -n "$line" ] || stop "$SK/template/requirements-dev.txt has no $pkg line"
        add="$add$line$NL"
      done
      if [ -n "$add" ]; then
        if [ -s "$rd" ] && [ "$(tail -c 1 "$rd" | wc -l)" -eq 0 ]; then printf '\n' >> "$rd" || stop "cannot write $rd"; fi
        printf '%s' "$add" >> "$rd" || stop "cannot write $rd"
        printf 'Appended to %s:\n%s' "$rd" "$add"
      fi
    else
      echo "No requirements-dev.txt in $TGT: add pyright, pytest-cov and lefthook to the project's dev dependencies yourself (the Stop hook, pre-push and the lefthook hooks need them)."
    fi
    # Complexity rule (adopt-install.md step 6): edit pyproject.toml only in a closed shape, else print the manual step.
    pt="$TGT/pyproject.toml"
    py_manual="NOTE: select C901 and set max-complexity = 15 under [tool.ruff.lint.mccabe] in the config ruff reads yourself (adopt-install.md step 6); the live complexity check fails until then."
    if [ -e "$TGT/ruff.toml" ] || [ -e "$TGT/.ruff.toml" ] || [ ! -f "$pt" ] || [ -L "$pt" ]; then echo "$py_manual"
    else
      # The edit re-parses its result, so it needs a Python with tomllib (3.11+); without one it prints the manual step.
      pyx=""
      for c in python3 python3.14 python3.13 python3.12 python3.11; do
        if command -v "$c" >/dev/null 2>&1 && "$c" -c "import tomllib" >/dev/null 2>&1; then pyx=$c; break; fi
      done
      if [ -z "$pyx" ]; then echo "$py_manual"; else
      "$pyx" - "$pt" <<'PY' || stop "cannot edit $pt"
import re, sys, tomllib
f = sys.argv[1]
t = open(f, newline="").read()
manual = "NOTE: select C901 and set max-complexity = 15 under [tool.ruff.lint.mccabe] in pyproject.toml yourself (adopt-install.md step 6); the live complexity check fails until then."
def stop(msg=manual):
    print(msg); sys.exit(0)
try:
    d = tomllib.loads(t)
except Exception:
    stop()
if "\r" in t: stop()
ruff = d.get("tool", {}).get("ruff", {})
lint = ruff.get("lint") if isinstance(ruff.get("lint"), dict) else {}
if "lint" in ruff and not isinstance(ruff["lint"], dict): stop()
lines = t.split("\n")
def hdr(name):
    for i, l in enumerate(lines):
        if l.strip() == "[" + name + "]":
            j = i + 1
            while j < len(lines) and not lines[j].lstrip().startswith("["): j += 1
            return i, j
    return None
any_lint_hdr = any(l.strip().startswith("[tool.ruff.lint") for l in lines)
if "lint" in ruff and not any_lint_hdr: stop()
selected = any(c in ("C", "C9", "C90", "C901") for k in ("select", "extend-select") for c in lint.get(k, []) if isinstance(c, str))
if not selected and "C901" in t:
    only_comments = all("#" in l and l.index("#") < l.index("C901") for l in lines if "C901" in l)
    stop("NOTE: C901 not added: found in %s; select it by hand (adopt-install.md step 6); the live complexity check fails until then." % ("a comment" if only_comments else "an ignore list"))
if "mccabe" in lint and hdr("tool.ruff.lint.mccabe") is None: stop()
msgs = []
if not selected:
    sp = hdr("tool.ruff.lint")
    if sp is None:
        while lines and lines[-1] == "": lines.pop()
        lines += ["", "[tool.ruff.lint]", 'extend-select = ["C901"]', ""]
    else:
        body = lines[sp[0] + 1:sp[1]]
        def find(key):
            return [k for k, l in enumerate(body) if re.match(r"\s*" + key + r"\s*=", l)]
        sel = find("select") or find("extend-select")
        if not sel:
            lines.insert(sp[0] + 1, 'extend-select = ["C901"]')
        else:
            at = sp[0] + 1 + sel[0]
            val = lines[at].split("=", 1)[1].strip()
            one = re.match(r"^\[(.*)\]([ \t]*#.*)?$", val)
            if val == "[":
                lines.insert(at + 1, '  "C901",')
            elif one and "[" not in one.group(1) and "\n" not in one.group(1):
                inner = one.group(1).rstrip().rstrip(",").rstrip()
                head = lines[at].split("=", 1)[0]
                tail = one.group(2) or ""
                lines[at] = head + "= [" + (inner + ", " if inner else "") + '"C901"]' + tail
            else:
                stop()
sp = hdr("tool.ruff.lint.mccabe")
if sp is None:
    while lines and lines[-1] == "": lines.pop()
    lines += ["", "[tool.ruff.lint.mccabe]", "max-complexity = 15", ""]
else:
    for k in range(sp[0] + 1, sp[1]):
        m = re.match(r"(\s*max-complexity\s*=\s*)(\d+)\s*(#.*)?$", lines[k])
        if m:
            if int(m.group(2)) > 15:
                msgs.append("Raised max-complexity from %s to 15 in %s." % (m.group(2), f)); lines[k] = m.group(1) + "15"
            break
        if re.match(r"\s*max-complexity\s*=", lines[k]): stop()
    else:
        lines.insert(sp[0] + 1, "max-complexity = 15")
out = "\n".join(lines)
try:
    tomllib.loads(out)
except Exception:
    stop()
if out != t:
    open(f, "w", newline="").write(out)
    print("Set the ruff C901 complexity rule (max-complexity 15) in " + f + ".")
for m in msgs: print(m)
PY
      fi
    fi
  fi
  exit 0
fi
if [ "$PART" = finish ]; then
  # Ends the seeding: placeholder check, re-hash of every manifest entry, base-snapshot mirror, verify-harness.
  WHAT="finish seeding"
  mf=.claude/harness.json
  if [ -L "$TGT/.claude" ] || [ -L "$TGT/$mf" ] || [ ! -f "$TGT/$mf" ]; then stop "$TGT/$mf is missing or a symlink: run kit Step E first"; fi
  if [ -L "$TGT/.claude/.harness-base" ]; then stop "$TGT/.claude/.harness-base is a symlink, so the snapshot would be written outside the project"; fi
  if [ -d "$TGT/.claude/.harness-base" ]; then
    links=$(find "$TGT/.claude/.harness-base" -type l 2>/dev/null) || stop "cannot scan $TGT/.claude/.harness-base for symlinks"
    [ -z "$links" ] || stop "a symlink sits inside $TGT/.claude/.harness-base ($(printf '%s' "$links" | head -n 1)), so the snapshot would be written outside the project: remove it and rerun"
  fi
  for d in docs/CONSTITUTION.md FUTURE.md docs/harness.md; do
    [ -e "$TGT/$d" ] || [ -L "$TGT/$d" ] || continue
    [ -f "$TGT/$d" ] || stop "cannot read $d: it is not a regular file"
    grep -nE '__TC_|\[Fill in' "$TGT/$d" >&2
    case $? in
      0) stop "$d still holds a placeholder (lines above): fill it in or delete it where it says so" ;;
      1) ;;
      *) stop "cannot read $d" ;;
    esac
  done
  sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
  paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$TGT/$mf")
  [ -n "$paths" ] || stop "$TGT/$mf lists no seeded file in the one-line entry shape"
  want=$(grep -o '"path":' "$TGT/$mf" | wc -l)
  have=$(printf '%s\n' "$paths" | wc -l)
  [ "$((want))" -eq "$((have))" ] || stop "$mf holds $((want)) \"path\" keys but $((have)) entries in the one-line shape: rewrite it with TC_PART=manifest"
  mapf="$TGT/$mf.map.$$"
  tmp="$TGT/$mf.tmp.$$"
  tmpnew "$mapf" || stop "cannot create $mapf: the name is taken or the folder is not writable"
  found=0
  while IFS= read -r p; do
    case "/$p/" in
      //* | */../*) rm -f -- "$mapf"; stop "the path $p in $mf is absolute or holds a .. segment" ;;
    esac
    case "$p" in *"$TAB"*) rm -f -- "$mapf"; stop "the path $p in $mf holds a tab" ;; esac
    if [ -L "$TGT/$p" ]; then rm -f -- "$mapf"; stop "$TGT/$p is a symlink"; fi
    if [ ! -f "$TGT/$p" ]; then echo "Skipped $p: not present in $TGT, so its entry keeps the old hash."; continue; fi
    h=$(sha "$TGT/$p") || { rm -f -- "$mapf"; stop "cannot hash $p"; }
    printf '%s\t%s\n' "$p" "$h" >> "$mapf" || { rm -f -- "$mapf"; stop "cannot write $mapf"; }
    found=$((found + 1))
  done <<TC_LIST
$paths
TC_LIST
  [ "$found" -gt 0 ] || { rm -f -- "$mapf"; stop "none of the files $mf lists exists in $TGT"; }
  tmpnew "$tmp" || { rm -f -- "$mapf"; stop "cannot create $tmp: the name is taken or the folder is not writable"; }
  # The map file is named by ARGV[1], so an empty map could never be mistaken for the manifest.
  awk -F'\t' 'FILENAME == ARGV[1] { h[$1] = $2; next }
    match($0, /"origin_hash": "[0-9a-f]*", "path": "/) {
      rest = substr($0, RSTART + RLENGTH); p = substr(rest, 1, index(rest, "\"") - 1)
      if (p in h) $0 = substr($0, 1, RSTART - 1) "\"origin_hash\": \"" h[p] "\", \"path\": \"" p substr(rest, length(p) + 1)
    } { print }' "$mapf" "$TGT/$mf" > "$tmp" || { rm -f -- "$mapf" "$tmp"; stop "re-hashing $mf failed"; }
  rm -f -- "$mapf"
  if [ "$(wc -l < "$tmp")" -ne "$(wc -l < "$TGT/$mf")" ] || [ ! -s "$tmp" ]; then rm -f -- "$tmp"; stop "the re-hashed $mf does not have the lines of the original: $mf is unchanged"; fi
  n=0
  while IFS= read -r p; do
    [ -f "$TGT/$p" ] || continue
    mkdir -p -- "$TGT/.claude/.harness-base/$(dirname -- "$p")" || { rm -f -- "$tmp"; stop "cannot create the snapshot folder for $p; the snapshot may be partly written, $mf is unchanged, and a rerun is safe"; }
    # -f: a read-only (0444) mirror from an earlier run is replaced, not refused; the new copy keeps the source mode.
    cp -f -- "$TGT/$p" "$TGT/.claude/.harness-base/$p" || { rm -f -- "$tmp"; stop "cannot mirror $p into .claude/.harness-base/; the snapshot may be partly written, $mf is unchanged, and a rerun is safe"; }
    n=$((n + 1))
  done <<TC_LIST
$paths
TC_LIST
  mv -- "$tmp" "$TGT/$mf" || { rm -f -- "$tmp"; stop "writing $TGT/$mf failed"; }
  echo "Re-hashed $mf and mirrored $n files into .claude/.harness-base/."
  top=$(cd "$TGT" && git rev-parse --show-toplevel 2>/dev/null)
  if [ "$top" = "$real" ] && (cd "$TGT" && git rev-parse --verify -q HEAD >/dev/null 2>&1); then
    (cd "$TGT" && bash .claude/verify-harness.sh) || stop "verify-harness.sh failed (output above); $mf and .claude/.harness-base are already rewritten, so fix the cause and rerun this part, which is safe"
  else
    echo "verify-harness.sh not run: the project has no commit of its own yet (run it after the first commit)."
  fi
  exit 0
fi
if [ "$PART" = ci ] && [ "$CI" = none ]; then
  # No CI file for this project, and .claude/ci-gates.sh stays: gates.txt, the docs and the local gate hints all name it.
  echo "TC_CI=none: no CI file written; .claude/ci-gates.sh stays."
  exit 0
fi
for t in $SEL; do
  [ -n "$(find "$SK/$t" -type f 2>/dev/null | head -n 1)" ] || stop "no files under $SK/$t"
  # Claude Code leaves an empty .claude/.cc-writes where a session cd'd. It is the one empty directory excused; only listed files are copied, so it never reaches the project.
  [ -z "$(find "$SK/$t" \( -type l -o \( -type d -empty ! -path '*/.claude/.cc-writes' \) \) 2>/dev/null | head -n 1)" ] || stop "$SK/$t holds a symlink or an empty directory"
done
[ -s "$SK/template.manifest" ] || stop "$SK/template.manifest is missing or empty"
plan=$(awk -v sel="$SEL" '
  BEGIN { n = split(sel, s, " ") }
  /^#/ || NF == 0 { next }
  { for (i = 1; i <= n; i++) if (index($1, s[i] "/") == 1) { print $2 "\t" s[i] "\t" substr($1, length(s[i]) + 2); next } }
' "$SK/template.manifest")
listed=$(printf '%s\n' "$plan" | cut -f3 | LC_ALL=C sort)
found=$(for t in $SEL; do (cd "$SK/$t" && find . -type f | sed 's|^\./||'); done | LC_ALL=C sort)
if [ -z "$listed" ] || [ "$listed" != "$found" ]; then
  stop "template.manifest and the template trees ($SEL) disagree.${NL}Only in the manifest:${NL}$(comm -23 <(printf '%s\n' "$listed") <(printf '%s\n' "$found"))${NL}Only in the trees:${NL}$(comm -13 <(printf '%s\n' "$listed") <(printf '%s\n' "$found"))"
fi
clash=$(printf '%s\n' "$found" | while IFS= read -r p; do
  p=${p%.tmpl}
  if [ -e "$TGT/$p" ] || [ -L "$TGT/$p" ]; then echo "$p (exists)"; fi
  d=$p
  while [ "${d%/*}" != "$d" ]; do
    d=${d%/*}
    if [ -L "$TGT/$d" ]; then echo "$d (symlink)"; elif [ -e "$TGT/$d" ] && [ ! -d "$TGT/$d" ]; then echo "$d (not a directory)"; fi
  done
done | LC_ALL=C sort -u)
[ -z "$clash" ] || stop "these paths already exist, are symlinks or are not directories in $TGT:$NL$clash"
if [ "$PART" = ci ] || [ "$PART" = settings ] || [ "$PART" = late ]; then
  lhr=$(mktemp "${TMPDIR:-/tmp}/tc-copy.XXXXXX") || stop "cannot make a temp file for the lefthook check"
  if ! resolve_tc_only "$SH/template-$V/lefthook.yml" "$lhr"; then rm -f -- "$lhr"; stop "the lefthook template does not resolve its tc-only blocks for STACK=$STACK"; fi
  cmp -s -- "$TGT/lefthook.yml" "$lhr"; lhc=$?; rm -f -- "$lhr"
  [ "$lhc" -eq 0 ] || stop "$TGT/lefthook.yml is not the one Step 0 copied for STACK=$STACK, so this STACK does not match Step 0 (or Step 0 has not run)"
fi
bad=$(printf '%s\n' "$plan" | while IFS="$TAB" read -r mode t p; do
  [ -r "$SK/$t/$p" ] || echo "$SK/$t/$p (unreadable)"
  if has_tc_only "$SK/$t/$p" && ! msg=$(bash "$SH/strip-stack-blocks.sh" "$STACK" "$SK/$t/$p" 2>&1 >/dev/null); then echo "$SK/$t/$p: $msg"; fi
  d=${p%.tmpl}
  if [ "${d%/*}" != "$d" ]; then d=${d%/*}; else d=; fi
  while [ -n "$d" ] && [ ! -d "$TGT/$d" ]; do
    if [ "${d%/*}" != "$d" ]; then d=${d%/*}; else d=; fi
  done
  if [ -n "$d" ]; then base="$TGT/$d"; else base="$TGT"; fi
  if [ ! -w "$base" ] || [ ! -x "$base" ]; then echo "$base (not writable or not searchable)"; fi
done | LC_ALL=C sort -u)
[ -z "$bad" ] || stop "nothing was written, because the copy would fail part way:$NL$bad"
copied=""
while IFS="$TAB" read -r mode t p; do
  dest=${p%.tmpl}
  d=${dest%/*}
  if [ "$d" != "$dest" ]; then
    mkdir -p -- "$TGT/$d" || stop "mkdir failed for $d; the copy may have created parent directories and files may be partly written in $TGT.${NL}Files already written:$copied"
  fi
  if has_tc_only "$SK/$t/$p"; then
    rs=$(mktemp "${TMPDIR:-/tmp}/tc-copy.XXXXXX") || stop "cannot make a temp file for $dest; files may be partly written in $TGT.${NL}Files already written:$copied"
    if ! resolve_tc_only "$SK/$t/$p" "$rs"; then rm -f -- "$rs"; stop "the tc-only blocks in $dest do not resolve for STACK=$STACK; files may be partly written in $TGT.${NL}Files already written:$copied"; fi
    cp -- "$rs" "$TGT/$dest"; rcp=$?; rm -f -- "$rs"
    [ "$rcp" -eq 0 ] || stop "copy failed for $dest; the copy may also have written a partial $dest or created parent directories, so files may be partly written in $TGT.${NL}Files already written:$copied"
  else
    cp -- "$SK/$t/$p" "$TGT/$dest" || stop "copy failed for $dest; the copy may also have written a partial $dest or created parent directories, so files may be partly written in $TGT.${NL}Files already written:$copied"
  fi
  copied="$copied$NL$dest"
  chmod -- "$mode" "$TGT/$dest" || stop "chmod failed for $dest; files may be partly written in $TGT.${NL}Files already written:$copied"
done <<TC_PLAN
$plan
TC_PLAN
