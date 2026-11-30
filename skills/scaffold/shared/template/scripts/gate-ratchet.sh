#!/usr/bin/env bash
# Gate-config ratchet: gate-ratchet.sh <base-ref|auto>. Fails when HEAD weakens a gate versus the merge base. Offline; runs the merge-base copy of itself and reads tracked files through git only.
# gate-ratchet.sh --list-guarded [ref] prints "kind<TAB>path<TAB>enforced" for every tracked file the ratchet compares; enforced is 1 when the allow-gate-change label can never waive the kind. ci-gates.sh, verify-harness.sh, protect-files.sh and the tests read that one list.
# Scope: the ratchet guards gate scripts and the files that call them, thresholds, test and install scripts and their flags, lint and test-runner settings, and conftest collection control. Test bodies are covered by the coverage gate, not by the ratchet.
# Guarded set, derived from the tracked tree, never listed by hand: each file under .claude/hooks/, each .claude/*.sh, .claude/settings.json, every scripts/ or .claude/ path named in a hook, .claude/*.sh, gates.txt, scripts/, lefthook, a Node hook-manager folder, CI file, Makefile or package.json gate script, and every protect-files.sh pattern except instruction, invariant, agent, MCP, image and merge-snapshot entries. Skill, agent, rule and markdown files are never read. Parsed configs keep their parsed comparison; the rest are compared by content.
# Test scripts: every package.json script whose name has a test, coverage, lint, typecheck, build, check, verify, ci, format or audit word keeps its word list. Any change is a finding except these known-safe words: --reporter, --coverage.reporter, --outputFile (with or without a value), --coverage.reportsDirectory=, --silent, --color, --no-color. A script that is gone is a finding; a new script is covered by the flag checks and the CI and lefthook comparison.
# pytest: any change to a [tool.pytest.ini_options] key or a new key is a finding, except raising --cov-fail-under and the markers, pythonpath and asyncio_default_fixture_loop_scope keys.
# import-linter: every key of [tool.importlinter] and its contracts must stay as it was (layers, root_packages, ignore_imports); a new .importlinter or setup.cfg competes with it.
# Type checkers: tsconfig and pyright strictness may tighten, never loosen; a new tsconfig or pyright config may not switch strictness off.
# Gate-time budget: .claude/gate-budget.conf may not be deleted, and its three limits may not rise; a conf with no merge-base copy is held to the seeded defaults (600, 180, 25) and may not set a higher limit or leave one out. The kind is not enforced, so a human applying the allow-gate-change label can waive a raise or a deletion, by design.
# Allow-lists: dep-audit-allow.txt may only lose lines; comment-hygiene-patterns.txt may only gain lines at the end.
# Seeded-file exemptions: when the merge base has .claude/harness.json, a new entry, a changed origin_hash or a path added to .claude/seeded-paths.txt is WEAKENED, a dropped manifest is WEAKENED, an entry or list line removed is fine, and an unreadable or duplicated manifest is UNREADABLE. The seedmf kind is not enforced, so the human-applied allow-gate-change label waives WEAKENED (the bless, upgrade and refresh routes change hashes and entries and need it); UNREADABLE is never waived. When the merge base has .claude/gates.txt but no manifest, a manifest added in this change is WEAKENED (human waiver only). Without any harness at the merge base (adoption) one NOTE counts the exempt files.
# First push: with no base ref at all, every manifest entry is judged by its class (fp_class): gate scripts, hooks and lists by hash; project text by presence; lefthook.yml and the CI files structurally (every gate in gates.txt present in its seeded form, extra jobs and hooks fine); the project-owned test, coverage, lint, type, duplication, package and workspace configs by their facts (the same facts.awk and compare.awk as a merge-base file) against the facts of the seeded config, held in fp_seeded and generated in the plugin repository by scripts/seeded-facts.sh, with any new config file a tool would read instead of them WEAKENED. A weakened pinned file names how to change it legitimately: after the first push through the normal path, or with .claude/regen-harness.sh. No harness file may sit outside the manifest, and a history of several commits is held to its root commit's manifest. A missing, malformed or unreadable manifest, harness files with every anchor file gone, a shallow clone or a remote-tracking ref that is not the base fails closed; a single commit has no in-repo anchor, so a self-consistent forged manifest in one commit cannot be told from the scaffold.
# Effective eslint config (TypeScript stacks, needs installed dependencies): scripts/eslint-effective.mjs of the merge base prints, for the merge-base tree and for HEAD, every error-severity rule with its options, the processor, parser, parser options and linter options per lintable file. A rule that was an error and no longer is with the same options, a file that was linted and is now ignored, a new processor, a changed parser or parser options, or a lower report-unused or inline-config setting is a finding; so is a new eslint.config.* in a folder that had none at the merge base. A helper failure, missing node or missing node_modules fails closed. It runs when a tracked script, config, JSON, ignore or eslint.config.* file changed, and is skipped when the merge base has no helper.
# Documented limits of that check: a config that behaves differently when it detects the ratchet (environment sniffing), changes inside node_modules, and rule options that embed an absolute path (the two trees live in different folders).
set -uo pipefail

die() {
  printf 'gate-ratchet: %s\n' "$1" >&2
  exit 2
}

list_mode=""
no_base=""
if [ "${1:-}" = --list-guarded ]; then list_mode=1; list_ref=${2:-HEAD}; fi
wd=$(mktemp -d "${TMPDIR:-/tmp}/gate-ratchet.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$wd"' EXIT

if [ -z "$list_mode" ]; then
  base_ref=${1:-}
  if [ "$base_ref" = auto ]; then
    base_ref=""
    for cand in '@{upstream}' origin/HEAD origin/main origin/master; do
      if git rev-parse --verify -q "$cand^{commit}" >/dev/null 2>&1; then base_ref=$cand; break; fi
    done
    if [ -z "$base_ref" ]; then
      # No candidate ref: this is a first push only when nothing hints at a base; a remote-tracking ref, a configured upstream or a shallow clone means a base may exist but is not here.
      git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository"
      git rev-parse --verify -q 'HEAD^{commit}' >/dev/null 2>&1 || die "no commit to check yet"
      remotes=$(git for-each-ref --count=1 --format='%(refname)' refs/remotes) || die "cannot list the remote-tracking refs"
      [ -z "$remotes" ] || die "remote-tracking refs exist but none is the upstream, origin/HEAD, origin/main or origin/master; pass the base ref (for example gate-ratchet.sh origin/main)"
      shallow_file=$(git rev-parse --git-path shallow) || die "cannot locate the shallow file"
      [ ! -e "$shallow_file" ] || die "this is a shallow clone, so a base may exist but is not here; fetch full history"
      cur_branch=$(git symbolic-ref -q --short HEAD 2>/dev/null || true)
      if [ -n "$cur_branch" ] && git config --get "branch.$cur_branch.merge" >/dev/null 2>&1; then
        die "branch $cur_branch has an upstream configured but its ref is not here; fetch it or pass the base ref"
      fi
      # In CI the base branch is always meant to be there, so a missing one is a broken checkout, never a first push.
      if [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${TF_BUILD:-}" ] || { [ -n "${CI:-}" ] && [ "${CI:-}" != false ]; }; then
        die "no base branch found (no upstream, origin/main or origin/master), so the ratchet cannot run in CI; fetch the base branch with full history"
      fi
      no_base=1
    fi
  fi
  [ -n "$base_ref" ] || [ -n "$no_base" ] || die "usage: gate-ratchet.sh <base-ref|auto> (for example origin/main; auto picks the upstream or origin/main)"
  if [ -z "$no_base" ]; then
    git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository"
    mb=$(git merge-base "$base_ref" HEAD 2>/dev/null) || die "no merge base between $base_ref and HEAD (check out with full history)"

    # A PR must not rewrite the checker that judges it: run the merge-base copy when the base has one.
    if [ -z "${GATE_RATCHET_REEXEC:-}" ]; then
      base_ratchet=$(git ls-tree --name-only "$mb" -- scripts/gate-ratchet.sh) || die "cannot list the merge base $mb"
      if [ -n "$base_ratchet" ]; then
        git show "$mb:scripts/gate-ratchet.sh" > "$wd/base-ratchet.sh" || die "cannot read scripts/gate-ratchet.sh at the merge base $mb"
        GATE_RATCHET_REEXEC=1 bash "$wd/base-ratchet.sh" "$base_ref"
        exit $?
      fi
      if git cat-file -e "$mb:.claude/gates.txt" 2>/dev/null; then
        die "the merge base has .claude/gates.txt but no scripts/gate-ratchet.sh, so the checker in this change would judge itself; restore scripts/gate-ratchet.sh at the base"
      fi
    fi
  fi
else
  git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository"
  git rev-parse --verify -q "$list_ref^{commit}" >/dev/null 2>&1 || die "--list-guarded: $list_ref is not a commit"
fi

# Files compared by parsed values, by the kind of parser they need; the guard kind is never listed here, it comes from guard_scan.
kind_of() {
  case "$1" in
    .jscpd.json | */.jscpd.json) KIND=jscpd ;;
    eslint.config.* | */eslint.config.* | layers.config.mjs | */layers.config.mjs) KIND=eslint ;;
    vitest.config.* | vite.config.* | vitest.workspace.* | */vitest.config.* | */vite.config.* | */vitest.workspace.*) KIND=vitest ;;
    sonar-project.properties | */sonar-project.properties) KIND=sonar ;;
    package.json | */package.json) KIND=pkgjson ;;
    pyproject.toml | */pyproject.toml) KIND=pyproject ;;
    .gitleaks.toml | */.gitleaks.toml) KIND=gitleaks ;;
    scripts/test-budget.sh | */scripts/test-budget.sh) KIND=budget ;;
    .claude/gates.txt | */.claude/gates.txt) KIND=gates ;;
    .claude/registry-hosts.txt | */.claude/registry-hosts.txt) KIND=hosts ;;
    .claude/dep-audit-allow.txt | */.claude/dep-audit-allow.txt) KIND=allow ;;
    .claude/comment-hygiene-patterns.txt | */.claude/comment-hygiene-patterns.txt) KIND=patterns ;;
    .claude/gate-budget.conf | */.claude/gate-budget.conf) KIND=gatetime ;;
    .claude/gate-baseline.txt | */.claude/gate-baseline.txt) KIND=baseline ;;
    scripts/gate-baseline.sh | */scripts/gate-baseline.sh | scripts/gate-baselined.sh | */scripts/gate-baselined.sh) KIND=guard ;;
    .claude/allowed-licences.txt | */.claude/allowed-licences.txt | .claude/licence-exceptions.txt | */.claude/licence-exceptions.txt | .claude/change-size-exclude.txt | */.claude/change-size-exclude.txt | scripts/check-comments.licences.txt | */scripts/check-comments.licences.txt) KIND=lines ;;
    .claude/bundle-budget.txt | */.claude/bundle-budget.txt) KIND=bundle ;;
    tsconfig.json | tsconfig.*.json | */tsconfig.json | */tsconfig.*.json) KIND=tsconfig ;;
    pyrightconfig.json | */pyrightconfig.json) KIND=pyright ;;
    pnpm-workspace.yaml | */pnpm-workspace.yaml) KIND=pnpmws ;;
    .github/dependabot.yml | */.github/dependabot.yml) KIND=dependabot ;;
    .npmrc | */.npmrc) KIND=npmrc ;;
    .hadolint.yaml | */.hadolint.yaml | .hadolint.yml | */.hadolint.yml) KIND=hadolint ;;
    .github/workflows/ci.yml | */.github/workflows/ci.yml | azure-pipelines.yml | */azure-pipelines.yml | azure-pipelines/templatecentral-gates.yml | */azure-pipelines/templatecentral-gates.yml) KIND=ci ;;
    .claude/harness.json | */.claude/harness.json | .claude/seeded-paths.txt | */.claude/seeded-paths.txt) KIND=seedmf ;;
    conftest.py | */conftest.py) KIND=conftest ;;
    *) KIND="" ;;
  esac
}

# Runs a match test (grep or awk) and returns its 0 or 1 status; any other status is a tool failure and ends the run with status 2, so a failed test never reads as "no match". Under a command substitution the caller must pass a status of 2 on.
gs_test() {
  local rc
  "$@"
  rc=$?
  [ "$rc" -le 1 ] || die "$1 failed with status $rc"
  return "$rc"
}

# Runs grep and accepts its no-match status (1) as success; any other status, a real failure, is returned as failure.
gs_grep() {
  local rc
  grep "$@"
  rc=$?
  [ "$rc" -le 1 ]
}

# Succeeds when file $1 holds no NUL byte, which awk and grep would silently cut short.
nul_free() {
  local a b
  a=$(wc -c < "$1") || return 1
  b=$(tr -d '\000' < "$1" | wc -c) || return 1
  [ "$a" -eq "$b" ]
}

# Tracked files of <ref> into $wd/tracked.lst, then the derived guard set into $wd/guard.lst: each file under .claude/hooks/, each .claude/*.sh, .claude/settings.json, each Node hook-manager file, every scripts/ or .claude/ path named in a gate-bearing source, and the protect-files.sh gate patterns. Gate-bearing sources are hooks, .claude/*.sh, gates.txt, scripts/, lefthook, a Node hook-manager folder, CI files, the Makefile and the gate or install scripts of a package.json; skill, agent, rule and markdown files are never read. No stage hides a failure: every command writes to a file and its status is checked, so a source that cannot be listed, read or parsed returns 1.
guard_scan() {
  local ref=$1 f pf mre
  mre='(scripts|[.]claude)/[A-Za-z0-9_@./-]*[A-Za-z0-9_@-]'
  git -c core.quotepath=false ls-tree -r "$ref" > "$wd/tree.raw" 2>/dev/null || return 1
  awk -F'\t' '$1 !~ /^160000 / { print substr($0, index($0, "\t") + 1) }' "$wd/tree.raw" > "$wd/tracked.lst" || return 1
  : > "$wd/mentions.lst"; : > "$wd/guard.lst"; : > "$wd/pats.lst"
  gs_grep -E '(^|/)[.]claude/hooks/|(^|/)[.]claude/[^/]*[.]sh$|(^|/)[.]claude/settings[.]json$|(^|/)lefthook[.]yml$|(^|/)[.]lefthook/|(^|/)[.]hus[k]y/' "$wd/tracked.lst" > "$wd/guard.lst" || return 1
  gs_grep -E '(^|/)[.]claude/(hooks/|[^/]*[.]sh$|gates[.]txt$|settings[.]json$)|(^|/)scripts/|(^|/)[.]lefthook/|(^|/)[.]hus[k]y/|(^|/)[.]github/workflows/|(^|/)azure-pipelines|(^|/)(lefthook[.]yml|Makefile|package[.]json)$' "$wd/tracked.lst" > "$wd/sources.raw" || return 1
  gs_grep -Ev '[.]md$' "$wd/sources.raw" > "$wd/sources.lst" || return 1
  gs_grep -vE '(^|/)package[.]json$' "$wd/sources.lst" > "$wd/sources.plain" || return 1
  gs_grep -E '(^|/)package[.]json$' "$wd/sources.lst" > "$wd/sources.pkg" || return 1
  # Every other source is read in one git process and scanned in one awk: a start per file is the cost.
  R="$ref" awk '{ print ENVIRON["R"] ":" $0 }' "$wd/sources.plain" > "$wd/sources.refs" || return 1
  git cat-file --batch < "$wd/sources.refs" > "$wd/sources.blobs" 2>/dev/null || return 1
  nul_free "$wd/sources.blobs" || return 1
  LC_ALL=C awk -v re="$mre" '
    state == 1 {
      s = $0
      while (match(s, re)) { print substr(s, RSTART, RLENGTH); s = substr(s, RSTART + RLENGTH) }
      need -= length($0) + 1
      if (need == 0) state = 2
      else if (need < 0) state = 0
      next
    }
    state == 2 { state = 0; next }
    {
      if (NF != 3 || $2 != "blob") bad = 1
      need = $3 + 0
      state = (need == 0 ? 2 : 1)
    }
    END { exit (bad || state == 1) }
  ' "$wd/sources.blobs" >> "$wd/mentions.lst" || return 1
  while IFS= read -r f; do
    git show "$ref:$f" > "$wd/src.txt" 2>/dev/null || return 1
    nul_free "$wd/src.txt" || return 1
    awk -v K=pkgjson -v B=1 -v CMDS=1 -f "$wd/facts.awk" "$wd/src.txt" > "$wd/cmds.txt" 2>/dev/null || return 1
    gs_grep -aoE "$mre" "$wd/cmds.txt" >> "$wd/mentions.lst" || return 1
  done < "$wd/sources.pkg"
  sort -u -o "$wd/mentions.lst" "$wd/mentions.lst" || return 1
  awk 'NR == FNR { m[$0] = 1; next } { p = $0; while (1) { if (p in m) { print $0; break }; i = index(p, "/"); if (!i) break; p = substr(p, i + 1) } }' "$wd/mentions.lst" "$wd/tracked.lst" >> "$wd/guard.lst" || return 1
  gs_grep -E '(^|/)[.]claude/hooks/protect-files[.]sh$' "$wd/tracked.lst" > "$wd/pf.lst" || return 1
  pf=$(head -n 1 "$wd/pf.lst")
  if [ -n "$pf" ]; then
    git show "$ref:$pf" > "$wd/src.txt" 2>/dev/null || return 1
    nul_free "$wd/src.txt" || return 1
    gs_grep -E '^  [^ #].*\) reason=' "$wd/src.txt" > "$wd/pf.rows" || return 1
    awk '
      {
        i = index($0, "reason="); reason = substr($0, i + 7)
        if (index(reason, "instruction file") || index(reason, "binding invariants") || index(reason, "agent definition") || index(reason, "MCP server") || index(reason, "container image") || index(reason, "merge base snapshot")) next
        j = index($0, ") reason="); labels = (j ? substr($0, 1, j - 1) : $0)
        n = split(labels, a, "|")
        for (k = 1; k <= n; k++) { t = a[k]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", t); print t }
      }
    ' "$wd/pf.rows" > "$wd/pats.split" || return 1
    gs_grep -v '^$' "$wd/pats.split" > "$wd/pats.nz" || return 1
    sort -u "$wd/pats.nz" > "$wd/pats.lst" || return 1
    awk 'NR == FNR { g = $0; gsub(/[.]/, "[.]", g); gsub(/[*]/, ".*", g); re[++n] = "^" g "$"; next } { for (i = 1; i <= n; i++) if ($0 ~ re[i]) { print; break } }' "$wd/pats.lst" "$wd/tracked.lst" >> "$wd/guard.lst" || return 1
  fi
  sort -u -o "$wd/guard.lst" "$wd/guard.lst" || return 1
}

# The content-frozen kinds (guard, budget, ci, gates, hosts, lines, bundle, gitleaks, patterns), which the allow-gate-change label can never waive and verify-harness.sh hashes; ci-gates.sh and verify-harness.sh read this as the third column of --list-guarded.
enforced_kind() {
  case "$1" in guard | budget | ci | gates | hosts | lines | bundle | gitleaks | patterns) return 0 ;; esac
  return 1
}

# Reads paths on stdin and prints "kind<TAB>path<TAB>enforced" (1 or 0) for each one the ratchet compares, in one pass without a subshell per path.
classify() {
  local g p e
  awk 'NR == FNR { g[$0] = 1; next } { print (($0 in g) ? 1 : 0) "\t" $0 }' "$wd/guard.lst" - > "$wd/classify.in" || die "cannot mark the guarded paths (awk failed)"
  while IFS=$'\t' read -r g p; do
    kind_of "$p"
    if [ -z "$KIND" ] && [ "$g" = 1 ]; then KIND=guard; fi
    [ -n "$KIND" ] || continue
    e=0
    if enforced_kind "$KIND"; then e=1; fi
    printf '%s\t%s\t%s\n' "$KIND" "$p" "$e"
  done < "$wd/classify.in"
}

# True when the merge base tracked this exact path.
base_has() { gs_test grep -Fxq -- "$1" "$wd/base.paths"; }

# True when HEAD tracks this exact path.
head_has() { gs_test grep -Fxq -- "$1" "$wd/head.paths"; }

# True when any pyproject.toml the merge base tracked, at any depth, sets pytest, coverage or import-linter options.
py_settings() {
  local f
  gs_grep -E '(^|/)pyproject[.]toml$' "$wd/base.paths" > "$wd/pyproject.lst" || die "cannot list the pyproject.toml files of the merge base"
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    git show "$mb:$f" > "$wd/py.txt" || die "cannot read $f at the merge base $mb"
    if gs_test grep -Eq '^[[:space:]]*[[]tool[.](pytest|coverage|importlinter)' "$wd/py.txt"; then return 0; fi
  done < "$wd/pyproject.lst"
  return 1
}

# A new config file with one of these names competes with a ratcheted config that the merge base already had; prints why and returns 0.
shadow_reason() {
  local name fam fams dir f
  name=${1##*/}
  dir=""
  case "$1" in */*) dir=${1%/*}/ ;; esac
  case "$name" in
    ruff.toml | .ruff.toml) if base_has "${dir}pyproject.toml"; then echo "ruff reads it instead of pyproject.toml"; return 0; fi ;;
    .coveragerc | .importlinter | pytest.ini | tox.ini | setup.cfg) if py_settings; then echo "pytest, coverage and import-linter may read it instead of the pyproject.toml settings"; return 0; fi ;;
    .gitleaksignore) if base_has "${dir}.gitleaks.toml"; then echo "gitleaks reads it besides .gitleaks.toml"; return 0; fi ;;
    .eslintignore) if gs_test grep -Eq "^${dir}eslint[.]config[.][^/]*$" "$wd/base.paths"; then echo "it adds ignores besides eslint.config"; return 0; fi ;;
    jscpd.json | .jscpdrc | .jscpdrc.json | .jscpd.yml | .jscpd.yaml | .jscpd.js) if base_has "${dir}.jscpd.json"; then echo "jscpd may read it instead of .jscpd.json"; return 0; fi ;;
    sonar-project.properties | .sonarcloud.properties) if gs_test grep -Eq '(^|/)sonar-project[.]properties$' "$wd/base.paths"; then echo "sonar may read it besides the tracked sonar-project.properties"; return 0; fi ;;
    vitest.workspace.*)
      for f in vite.config. vitest.config. vitest.workspace.; do
        if gs_test awk -v pre="${dir}${f}" 'index($0, pre) == 1 && index(substr($0, length(pre) + 1), "/") == 0 { hit = 1 } END { exit !hit }' "$wd/base.paths"; then
          echo "a workspace file replaces the test projects of ${f}* and only one is read"
          return 0
        fi
      done
      ;;
    eslint.config.* | vitest.config.* | vite.config.* | jest.config.*)
      case "${name#*.config.}" in js | mjs | cjs | ts | mts | cts | json) ;; *) return 1 ;; esac
      fam=${name%%.config.*}
      case "$fam" in vite | vitest) fams="vite vitest" ;; *) fams=$fam ;; esac
      for f in $fams; do
        if gs_test awk -v pre="${dir}${f}.config." 'index($0, pre) == 1 && substr($0, length(pre) + 1) ~ /^([cm]?[jt]s|json)$/ { hit = 1 } END { exit !hit }' "$wd/base.paths"; then
          echo "a $f.config.* file already exists, and only one is read"
          return 0
        fi
      done
      ;;
  esac
  return 1
}

# CI file text with the tracked coverage number masked and only a full-SHA action pin or a numeric Azure task version masked, so a SHA-to-SHA bump is not a change but a move to a tag or branch is.
mask_ci() {
  sed -E -e 's/--fail-under[= ]+[0-9]+([.][0-9]+)?/--fail-under=N/g' \
    -e 's/(uses:[[:space:]]*[^@[:space:]]+)@[0-9a-f]{40}([[:space:]]+#.*)?[[:space:]]*$/\1@V/' \
    -e 's/(task:[[:space:]]*[^@[:space:]]+)@[0-9]+[[:space:]]*$/\1@V/'
}

# Content check for files whose behaviour is not a parsed value; tracked numbers are masked because the parsed comparison covers them.
content_ok() {
  case "$1" in
    guard) cmp -s "$wd/base" "$wd/head" ;;
    seedmf) return 0 ;;
    budget)
      sed -E 's/TEST_BUDGET_MAX_RATIO-[0-9]+([.][0-9]+)?\}/TEST_BUDGET_MAX_RATIO-N}/' "$wd/base" > "$wd/base.m"
      sed -E 's/TEST_BUDGET_MAX_RATIO-[0-9]+([.][0-9]+)?\}/TEST_BUDGET_MAX_RATIO-N}/' "$wd/head" > "$wd/head.m"
      cmp -s "$wd/base.m" "$wd/head.m"
      ;;
    ci)
      mask_ci < "$wd/base" > "$wd/base.m"
      mask_ci < "$wd/head" > "$wd/head.m"
      cmp -s "$wd/base.m" "$wd/head.m"
      ;;
    allow)
      local l
      while IFS= read -r l || [ -n "$l" ]; do
        case "$l" in '' | '#'*) continue ;; esac
        grep -Fxq -- "$l" "$wd/base" || return 1
      done < "$wd/head"
      return 0
      ;;
    patterns)
      local n
      n=$(awk 'END { print NR }' "$wd/base")
      head -n "$n" "$wd/head" | cmp -s - "$wd/base"
      ;;
    baseline)
      local pre
      pre=${path%.claude/gate-baseline.txt}
      baseline_msg=""
      baseline_unreadable=0
      if ! base_has "${pre}scripts/gate-baseline.sh"; then
        baseline_msg="the merge base has no ${pre}scripts/gate-baseline.sh to judge growth with (fail closed)"
        return 1
      fi
      git show "$mb:${pre}scripts/gate-baseline.sh" > "$wd/gb.sh" 2>/dev/null || die "cannot read ${pre}scripts/gate-baseline.sh at the merge base $mb"
      local grc=0
      (cd "${pre:-.}" && bash "$wd/gb.sh" -C . growth "$mb" HEAD > "$wd/gb.out" 2>&1) || grc=$?
      if [ "$grc" -ne 0 ]; then
        if [ "$grc" -ge 2 ]; then baseline_unreadable=1; fi
        baseline_msg="the baseline grew or cannot be read: $(tr '\n' ' ' < "$wd/gb.out" | cut -c1-300)"
        return 1
      fi
      return 0
      ;;
    gates)
      local l
      while IFS= read -r l || [ -n "$l" ]; do
        case "$l" in '' | '#'*) continue ;; esac
        grep -Fxq -- "$l" "$wd/head" || return 1
      done < "$wd/base"
      return 0
      ;;
    *) return 0 ;;
  esac
}

cat > "$wd/facts.awk" <<'AWK'
function fail(m) { printf "%s\n", m > "/dev/stderr"; ERRSET = 1; exit 3 }
function emit(kind, key, val) { if (kind == "skip" || CMDS != "") return; gsub(/[\t\n]/, " ", key); gsub(/[\t\n]/, " ", val); printf "%s\t%s\t%s\n", kind, key, val }
function blank(k,   s) { s = ""; while (k-- > 0) s = s " "; return s }
function plain_num(v) { return v ~ /^[0-9]+([.][0-9]+)?$/ }

# Copy s with comments blanked; strings are kept whole so a // or # inside one is not a comment.
function clean(s, mode,   i, n, c, c2, c3, out, e, j, ch) {
  n = length(s); out = ""; i = 1
  while (i <= n) {
    c = substr(s, i, 1); c2 = substr(s, i, 2); c3 = substr(s, i, 3)
    if (mode == "toml" && (c3 == "\"\"\"" || c3 == "'''")) {
      e = index(substr(s, i + 3), c3)
      if (!e) fail("unterminated multi-line string")
      out = out substr(s, i, e + 5); i += e + 5; continue
    }
    if (mode != "plain" && (c == "\"" || c == "'" || (mode == "js" && c == "`"))) {
      j = i + 1
      while (j <= n) {
        ch = substr(s, j, 1)
        if (ch == "\\" && !(mode == "toml" && c == "'")) { j += 2; continue }
        if (ch == c) break
        if (ch == "\n" && c != "`") fail("unterminated string")
        j++
      }
      if (j > n) fail("unterminated string")
      out = out substr(s, i, j - i + 1); i = j + 1; continue
    }
    if (mode == "js" && c2 == "//") { while (i <= n && substr(s, i, 1) != "\n") { out = out " "; i++ }; continue }
    if (mode == "js" && c2 == "/*") {
      e = index(substr(s, i + 2), "*/")
      if (!e) fail("unterminated comment")
      out = out blank(e + 3); i += e + 3; continue
    }
    if (mode == "toml" && c == "#") { while (i <= n && substr(s, i, 1) != "\n") { out = out " "; i++ }; continue }
    out = out c; i++
  }
  return out
}

# From the [ or { at index i, emit every string in the array or table; ARR_END is the index of its closing bracket.
function scan_array(i, kind, key,   n, d, c, c3, e, j, ch) {
  n = length(T); d = 0
  while (i <= n) {
    c = substr(T, i, 1); c3 = substr(T, i, 3)
    if (c == "[" || c == "{") d++
    else if (c == "]" || c == "}") { d--; if (d == 0) { ARR_END = i; return } }
    else if (TOML && (c3 == "'''" || c3 == "\"\"\"")) {
      e = index(substr(T, i + 3), c3)
      if (!e) fail("unterminated string in an array")
      emit(kind, key, substr(T, i + 3, e - 1)); i += e + 5; continue
    } else if (c == "\"" || c == "'" || c == "`") {
      j = i + 1
      while (j <= n) {
        ch = substr(T, j, 1)
        if (ch == "\\" && !(TOML && c == "'")) { j += 2; continue }
        if (ch == c) break
        j++
      }
      if (j > n) fail("unterminated string in an array")
      emit(kind, key, substr(T, i + 1, j - i - 1)); i = j + 1; continue
    }
    i++
  }
  fail("unterminated array")
}

# Leftmost match of re at or after index from; sets MS (start) and ML (length).
function find(re, from,   r) {
  if (from > length(T)) return 0
  r = match(substr(T, from), re)
  if (!r) return 0
  MS = from + RSTART - 1; ML = RLENGTH
  return 1
}
function num_in(s) { match(s, /[0-9]+([.][0-9]+)?/); return substr(s, RSTART, RLENGTH) }

# The value text starting at index p, up to the next comma, closing bracket or line end.
function tok(p,   n, c, s) {
  n = length(T); s = ""
  while (p <= n) { c = substr(T, p, 1); if (c == "," || c == "}" || c == "]" || c == "\n") break; s = s c; p++ }
  gsub(/^[ \t]+/, "", s); gsub(/[ \t]+$/, "", s)
  return s
}

function sq(s) { gsub(/[ \t\n]+/, " ", s); gsub(/^ | $/, "", s); return s }

# Value text from index p up to the comma or closing bracket that ends it at depth 0; VEND is the index of that terminator.
function vtext(p,   n, c, d, j, ch, s0) {
  n = length(T); d = 0; s0 = p
  while (p <= n) {
    c = substr(T, p, 1)
    if (c == "\"" || c == "'" || c == "`") {
      j = p + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      p = j + 1; continue
    }
    if (c == "(" || c == "[" || c == "{") d++
    else if (c == ")" || c == "]" || c == "}") { if (d == 0) break; d-- }
    else if (c == "," && d == 0) break
    p++
  }
  VEND = p
  return sq(substr(T, s0, p - s0))
}

# Every <name>: [ ... ] array in T becomes one fact of the given kind per string.
function arrays_named(name, kind,   from) {
  from = 1
  while (find(name "[ \t\n]*:[ \t\n]*[[]", from)) {
    scan_array(MS + ML - 1, kind, name); from = ARR_END + 1
  }
}

# A JSON object may not repeat a key: parsers disagree on which copy wins.
function json_dups(   i, n, c, d, st, nid, j, ch, key, tail) {
  n = length(T); i = 1; d = 0; nid = 0
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "{") { d++; nid++; st[d] = nid }
    else if (c == "}") d--
    else if (c == "\"") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
      key = substr(T, i + 1, j - i - 1); tail = substr(T, j + 1, 200)
      if (d > 0 && tail ~ /^[ \t\n]*:/) {
        if ((st[d] SUBSEP key) in JSEEN) fail("duplicate JSON key \"" key "\"")
        JSEEN[st[d] SUBSEP key] = 1
      }
      i = j
    }
    i++
  }
}

# Top-level keys of the JSON object: each key not in KN (tracked or neutral) becomes a cfg fact, so an unknown setting that changes is a finding.
function json_top(   p, n, j, ch, key, v) {
  n = length(T); p = index(T, "{") + 1
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") break
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    key = substr(T, p + 1, j - p - 1); p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    v = vtext(p); p = VEND
    if (!(key in KN)) emit("cfg", key, v)
  }
}

# A numeric JSON key that must be a plain decimal; absent means def (a default the tool applies) when def is set.
function jnum(key, fact, def,   v) {
  if (find("\"" key "\"[ \t\n]*:[ \t\n]*", 1)) {
    v = tok(MS + ML)
    if (!plain_num(v)) fail("\"" key "\" is not a plain decimal literal: " v)
    emit("max", fact, v)
  } else if (def != "") emit("max", fact, def)
}

function do_jscpd(   from, v, i, kl) {
  json_dups()
  split("threshold minTokens minLines path gitignore skipLocal ignore reporters output silent verbose absolute blame", kl, " ")
  for (i in kl) KN[kl[i]] = 1
  json_top()
  if (!find("\"threshold\"[ \t\n]*:[ \t\n]*", 1)) fail("no \"threshold\" value")
  v = tok(MS + ML)
  if (!plain_num(v)) fail("\"threshold\" is not a plain decimal literal: " v)
  emit("max", "duplication-threshold", v)
  jnum("minTokens", "jscpd-minTokens", 50)
  jnum("minLines", "jscpd-minLines", 5)
  if (find("\"path\"[ \t\n]*:[ \t\n]*[[]", 1)) scan_array(MS + ML - 1, "req", "path")
  else emit("req", "path", "(cwd)")
  if (find("\"gitignore\"[ \t\n]*:[ \t\n]*true", 1)) emit("set", "flag", "gitignore")
  if (find("\"skipLocal\"[ \t\n]*:[ \t\n]*true", 1)) emit("set", "flag", "skipLocal")
  from = 1
  while (find("\"ignore\"[ \t\n]*:[ \t\n]*[[]", from)) { scan_array(MS + ML - 1, "set", "ignore"); from = ARR_END + 1 }
}

# Brace structure of T: OPN opens in order, CL their closes, PAR the enclosing open; strings are skipped.
function brace_map(   i, n, c, j, ch, sp) {
  n = length(T); NO = 0; sp = 0; i = 1
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "'" || c == "\"" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      i = j + 1; continue
    }
    if (c == "{") { NO++; OPN[NO] = i; sp++; STK[sp] = i; PAR[i] = (sp > 1) ? STK[sp - 1] : 0; CL[i] = n + 1 }
    else if (c == "}" && sp > 0) { CL[STK[sp]] = i; sp-- }
    i++
  }
}

# True when the innermost object around index p is the value of a rules key.
function in_rules(p,   k, o, best, pre) {
  best = 0
  for (k = 1; k <= NO; k++) { o = OPN[k]; if (o < p && CL[o] > p) best = o }
  if (!best) return 0
  pre = substr(T, (best > 40) ? best - 40 : 1, (best > 40) ? 40 : best - 1)
  return (pre ~ /rules['"]?[ \t\n]*:[ \t\n]*$/)
}

# The files: array of the config object holding the rules block that contains index p, or "global".
function scope_of(p,   k, o, best, par, txt, s) {
  best = 0
  for (k = 1; k <= NO; k++) { o = OPN[k]; if (o < p && CL[o] > p) best = o }
  if (!best) return "global"
  par = PAR[best]
  if (!par) return "global"
  txt = substr(T, par, CL[par] - par + 1)
  if (match(txt, /files[ \t\n]*:[ \t\n]*[[][^]]*[]]/)) { s = substr(txt, RSTART, RLENGTH); gsub(/[ \t\n]+/, "", s); return s }
  return "global"
}

function occurrences(s, needle,   c, p) {
  c = 0
  while ((p = index(s, needle)) > 0) { c++; s = substr(s, p + length(needle)) }
  return c
}

# The entries of the exported config array: spreads and bare presets by text, object entries by count.
function eslint_entries(   p, id, v, nobj) {
  p = 0
  if (match(T, /export[ \t\n]+default[ \t\n]+[A-Za-z_$][A-Za-z0-9_$]*[ \t\n]*;/)) {
    id = substr(T, RSTART, RLENGTH); sub(/^export[ \t\n]+default[ \t\n]+/, "", id); sub(/[ \t\n]*;$/, "", id)
    if (find("(const|let|var)[ \t\n]+" id "[ \t\n]*=[ \t\n]*[[]", 1)) p = MS + ML
  } else if (match(T, /export[ \t\n]+default[ \t\n]+[[]/)) p = RSTART + RLENGTH
  else if (match(T, /export[ \t\n]+default[ \t\n]+[^(;]*[(][ \t\n]*[[]?/)) p = RSTART + RLENGTH
  if (!p) fail("cannot find the exported config array")
  nobj = 0
  while (p <= length(T)) {
    while (p <= length(T) && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) ~ /[])]/) break
    v = vtext(p)
    if (v ~ /^[{]/) nobj++
    else emit("req", "entry", v)
    if (substr(T, VEND, 1) != ",") break
    p = VEND + 1
  }
  emit("min", "eslint-config-objects", nobj)
}

# Copy of T with the inside of every string and template literal replaced by "_", so a word inside a string is not read as code. T is already comment-free and its strings are known to end.
function oneline(x) { gsub(/[ \t\n]+/, " ", x); return x }

function strmask(s,   i, n, c, j, ch, out, k) {
  n = length(s); out = ""; i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\"" || c == "'" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(s, j, 1); if (ch == "\\") { j += 2; continue } if (ch == c) break; j++ }
      out = out c
      for (k = i + 1; k < j; k++) out = out "_"
      out = out c; i = j + 1; continue
    }
    out = out c; i++
  }
  return out
}

# Start of the last import or export keyword in pre, or 0.
function last_stmt_kw(pre,   off, best, r, st) {
  off = 0; best = 0; r = pre
  while (match(r, /(^|[^A-Za-z0-9_$.])(import|export)([^A-Za-z0-9_$]|$)/)) {
    st = RSTART; if (substr(r, st, 1) !~ /[a-z]/) st++
    best = off + st
    off += RSTART + RLENGTH - 1; r = substr(pre, off + 1)
  }
  return best
}

# A config that can load code the ratchet never reads fails closed (head only: BASEREAD skips the merge base, which only supplies the facts to compare with): any token that loads or builds code at run time, anywhere in the raw text (comments too), and any import or export whose source is not one plain quoted string.
function code_scan(   toks, nt, i, S, pos, rest, fs, before, after, pre, kw, seg, b, a) {
  if (BASEREAD) return
  nt = 0
  toks[++nt] = "import[ \t\n]*[(]"
  toks[++nt] = "require[ \t\n]*[(]"
  toks[++nt] = "createRequire"
  toks[++nt] = "(^|[^A-Za-z0-9_$])eval([^A-Za-z0-9_$]|$)"
  toks[++nt] = "(^|[^A-Za-z0-9_$])Function[ \t\n]*[(]"
  toks[++nt] = "import[ \t\n]*[.][ \t\n]*meta[ \t\n]*[.][ \t\n]*resolve"
  toks[++nt] = "process[ \t\n]*[.][ \t\n]*binding"
  toks[++nt] = "module[ \t\n]*[.][ \t\n]*constructor"
  for (i = 1; i <= nt; i++) if (match(T, toks[i])) fail("it can load code the ratchet does not read: '" oneline(substr(T, RSTART, RLENGTH > 40 ? 40 : RLENGTH)) "' (an import, require, eval, Function or module-internals call hidden behind a comment; fail closed)")
  for (i = 1; i <= nt; i++) if (match(T0, toks[i])) fail("it can load code the ratchet does not read: '" oneline(substr(T0, RSTART, RLENGTH > 40 ? 40 : RLENGTH)) "' (an import, require, eval, Function or module-internals call; fail closed)")
  S = strmask(T); pos = 1
  while (pos <= length(S)) {
    rest = substr(S, pos)
    if (!match(rest, /(^|[^A-Za-z0-9_$.])from([^A-Za-z0-9_$]|$)/)) break
    fs = pos + RSTART - 1
    if (substr(S, fs, 4) != "from") fs++
    pos = fs + 4
    pre = substr(S, 1, fs - 1)
    b = pre; sub(/[ \t\n]+$/, "", b); before = substr(b, length(b), 1)
    if (before !~ /[A-Za-z0-9_$}*]/) continue
    a = substr(S, fs + 4); sub(/^[ \t\n]+/, "", a); after = substr(a, 1, 1)
    if (after ~ /[:=,;()}.]/ || after == "") continue
    kw = last_stmt_kw(pre)
    if (kw == 0) continue
    seg = substr(pre, kw)
    if (index(seg, ";")) continue
    if (a ~ /^'_*'/ || a ~ /^"_*"/) continue
    fail("an import or export source is not one plain quoted string: '" oneline(substr(a, 1, 30)) "' (fail closed)")
  }
}

# A file the eslint config imports is read only for code that loads other code and for its own local imports; the ratchet judges rules in the config itself.
function do_eslint_import(   from, m) {
  code_scan(); from = 1
  while (find("(from|import|require)[ \t\n]*[(]?[ \t\n]*['\"][.][.]?/[^'\"]*['\"]", from)) {
    m = substr(T, MS, ML); from = MS + ML
    sub(/^[^'"]*['"]/, "", m); sub(/['"]$/, "", m)
    emit("req", "local-import", m)
  }
}

function do_eslint(   from, m, name, rest, sev, seen, p, opt, sc, key, lim) {
  code_scan()
  seen = 0; from = 1
  brace_map()
  while (find("['\"]?[@A-Za-z0-9/_.-]+['\"]?[ \t\n]*:[ \t\n]*([[][ \t\n]*)?(['\"](off|warn|error)['\"]|[012][],} \t\n])", from)) {
    sc = scope_of(MS)
    m = substr(T, MS, ML); from = MS + ML
    name = substr(m, 1, index(m, ":") - 1); gsub(/['" \t\n]/, "", name)
    rest = substr(m, index(m, ":") + 1)
    sev = (rest ~ /off|^[ \t\n]*[[]?[ \t\n]*0/) ? 0 : ((rest ~ /warn|^[ \t\n]*[[]?[ \t\n]*1/) ? 1 : 2)
    key = (sc == "global") ? name : name "#" sc
    lim = (sc == "global") ? name ".limit" : name ".limit#" sc
    emit("sev", key, sev); seen = 1
    if (sev < 2 && in_rules(MS)) emit("set", "rule-below-error", key)
    p = substr(T, from)
    if (match(p, /^[ \t\n]*,[ \t\n]*[0-9]+[ \t\n]*[],]/)) emit("max", lim, num_in(substr(p, 1, RLENGTH)))
    else if (match(p, /^[ \t\n]*,[ \t\n]*[{][^}]*(max|maximum|threshold|complexity)[ \t\n]*:[ \t\n]*[0-9]+/)) { opt = substr(p, 1, RLENGTH); sub(/.*:[ \t\n]*/, "", opt); emit("max", lim, opt) }
  }
  from = 1
  while (find("[A-Za-z0-9_]+[.]configs[.][A-Za-z0-9_.]+|[A-Za-z0-9_]+[.]recommended", from)) { emit("req", "preset", substr(T, MS, ML)); from = MS + ML; seen = 1 }
  from = 1
  while (find("(from|import|require)[ \t\n]*[(]?[ \t\n]*['\"][.][.]?/[^'\"]*['\"]", from)) {
    m = substr(T, MS, ML); from = MS + ML
    sub(/^[^'"]*['"]/, "", m); sub(/['"]$/, "", m)
    emit("req", "local-import", m); emit("set", "local-import", m)
  }
  from = 1
  while (find("globalIgnores[(][ \t\n]*[[]", from)) { scan_array(MS + ML - 1, "set", "ignore"); from = ARR_END + 1 }
  arrays_named("ignores", "set")
  emit("max", "eslint-disable-comments", occurrences(T0, "eslint-disable") - occurrences(T, "eslint-disable"))
  if (!seen) fail("no lint rules or presets found")
  eslint_entries()
}

# The value at index p must be a bare array literal of plain strings with nothing chained after it; anything else cannot be read, so it fails closed. STRICT_END is the index after the array.
function strict_array(p, kind, key,   n, c, j, ch, q) {
  n = length(T)
  if (substr(T, p, 1) != "[") fail(key " is not a bare array literal of strings: " substr(vtext(p), 1, 60))
  p++
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n]/) p++
    c = substr(T, p, 1)
    if (c == "]") break
    if (c != "\"" && c != "'" && c != "`") fail(key " array holds something other than a string literal: " substr(vtext(p), 1, 60))
    j = p + 1
    while (j <= n) {
      ch = substr(T, j, 1)
      if (ch == "\\") { j += 2; continue }
      if (ch == c) break
      if (c == "`" && ch == "$" && substr(T, j + 1, 1) == "{") fail(key " array holds a template string with an expression")
      j++
    }
    if (j > n) fail("unterminated string in " key)
    emit(kind, key, substr(T, p + 1, j - p - 1))
    p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n]/) p++
    c = substr(T, p, 1)
    if (c == ",") { p++; continue }
    if (c != "]") fail(key " array element is followed by something other than a comma or ]")
    break
  }
  if (p > n || substr(T, p, 1) != "]") fail("unterminated array in " key)
  p++
  while (p <= n && substr(T, p, 1) ~ /[ \t\n]/) p++
  c = substr(T, p, 1)
  if (p <= n && c != "," && c != "}") fail(key " array has something chained after it: " substr(vtext(p), 1, 60))
  STRICT_END = p
}

# Every quoted or bare <name>: key must hold a strict array; each string becomes one fact of the given kind.
function strict_named(name, kind,   from) {
  from = 1
  while (find("(^|[^A-Za-z0-9_$.])[\"']?" name "[\"']?[ \t\n]*:[ \t\n]*", from)) {
    strict_array(MS + ML, kind, name); from = STRICT_END
  }
}

# Keys of the coverage object at index p (just after its brace): tracked keys are read here or elsewhere, neutral ones ignored, the rest become cfg facts; a repeated key cannot be read.
function cov_walk(p, pre,   n, k, kn, v, e, id) {
  n = length(T); id = ++WALKN
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (p > n || substr(T, p, 1) == "}") return
    if (match(substr(T, p), /^(["'][^"']*["']|[A-Za-z0-9_$]+)[ \t\n]*:[ \t\n]*/)) {
      k = substr(T, p, RLENGTH); p += RLENGTH
      kn = k; sub(/[ \t\n]*:[ \t\n]*$/, "", kn); gsub(/["']/, "", kn)
      if ((id SUBSEP kn) in SEENK) fail("coverage key " pre kn " is given twice, so the file cannot be read reliably")
      SEENK[id SUBSEP kn] = 1
      v = vtext(p); e = VEND
      if (pre == "" && kn == "thresholds" && v ~ /^[{]/) cov_walk(p + 1, "thresholds.")
      else if (pre == "" && kn ~ /^(include|exclude)$/) strict_array(p, (kn == "exclude" ? "set" : "req"), kn)
      else if (pre == "" && kn ~ /^(provider|reporter|reportsDirectory|reportOnFailure)$/) { }
      else if (pre == "thresholds." && kn ~ /^(lines|functions|branches|statements)$/) {
        if (!plain_num(v)) fail("coverage threshold " kn " is not a plain decimal literal: " v)
        emit("min", "coverage-" kn, v)
      }
      else emit("cfg", "coverage." pre kn, v)
      p = e
    } else {
      v = vtext(p); emit("cfg", "coverage." pre "?", v); p = VEND
    }
  }
}

# Keys of the test object at index p (just after its brace): the neutral list and the keys read elsewhere are skipped, every other key is a cfg fact, so a new or changed one is a finding.
function test_walk(p,   n, k, kn, v, e, id) {
  n = length(T); id = ++WALKN
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (p > n || substr(T, p, 1) == "}") return
    if (match(substr(T, p), /^(["'][^"']*["']|[A-Za-z0-9_$]+)[ \t\n]*:[ \t\n]*/)) {
      k = substr(T, p, RLENGTH); p += RLENGTH
      kn = k; sub(/[ \t\n]*:[ \t\n]*$/, "", kn); gsub(/["']/, "", kn)
      if ((id SUBSEP kn) in SEENT) fail("test key " kn " is given twice, so the file cannot be read reliably")
      SEENT[id SUBSEP kn] = 1
      v = vtext(p); e = VEND
      if (kn !~ /^(globals|environment|env|pool|poolOptions|maxWorkers|minWorkers|setupFiles|globalSetup|reporters|outputFile|testTimeout|hookTimeout|teardownTimeout|css|alias|clearMocks|mockReset|restoreMocks|unstubEnvs|unstubGlobals|silent|coverage|include|exclude|passWithNoTests)$/) emit("cfg", "test." kn, v)
      p = e
    } else {
      v = vtext(p); emit("cfg", "test.?", v); p = VEND
    }
  }
}

function do_vitest(   from, m, name, v, p) {
  from = 1
  while (find("(^|[^A-Za-z0-9_$.])[\"']?test[\"']?[ \t\n]*:[ \t\n]*[{]", from)) {
    p = MS + ML - 1
    test_walk(p + 1); from = p + 1
  }
  from = 1
  while (find("(^|[^A-Za-z0-9_$.])[\"']?coverage[\"']?[ \t\n]*:[ \t\n]*", from)) {
    p = MS + ML
    if (substr(T, p, 1) != "{") fail("coverage is not an object literal: " substr(vtext(p), 1, 60))
    cov_walk(p + 1, ""); from = p + 1
  }
  from = 1
  while (find("(lines|functions|branches|statements)[\"']?[ \t\n]*:[ \t\n]*", from)) {
    m = substr(T, MS, ML); name = substr(m, 1, index(m, ":") - 1); gsub(/[ \t\n"']/, "", name)
    v = tok(MS + ML)
    if (!plain_num(v)) fail("coverage threshold " name " is not a plain decimal literal: " v)
    emit("min", "coverage-" name, v)
    from = MS + ML
  }
  strict_named("exclude", "set")
  strict_named("include", "req")
  nopass = "passWith" "NoTests"
  from = 1
  while (find(nopass "[\"']?[ \t\n]*:[ \t\n]*", from)) {
    v = tok(MS + ML)
    if (v != "false") emit("set", nopass, v)
    from = MS + ML
  }
}

# Line-by-line walk of a TOML file; dotted keys are folded into their section so a.b.c = v reads like [a.b] c = v.
function toml_lines(   i, line, raw, rest, p, sect, csect, pos, kind, s2, k2, n, parts, j, pre, v, known, vtxt, d3, q, e, qe) {
  NL = 0; p = 1
  while (p <= length(T)) {
    i = index(substr(T, p), "\n"); NL++; LO[NL] = p
    if (!i) { LT[NL] = substr(T, p); break }
    LT[NL] = substr(T, p, i - 1); p += i
  }
  sect = ""
  for (i = 1; i <= NL; i++) {
    line = LT[i]
    if (line ~ /^[ \t]*[[]/) {
      sect = line; gsub(/^[ \t]*[[]+[ \t]*/, "", sect); gsub(/[ \t]*[]]+[ \t]*$/, "", sect)
      gsub(/[ \t]*[.][ \t]*/, ".", sect); gsub(/["']/, "", sect); SECTS[sect] = 1
      csect = sect
      if (line ~ /^[ \t]*[[][[]/) {
        HC[sect]++; csect = sect "#" HC[sect]
        if (cfg_scope(sect) && !(sect ~ /allowlist/)) emit("cfg", "[[" csect "]]", "")
      }
      continue
    }
    if (!match(line, /^[ \t]*([A-Za-z0-9_.-]+[.])?("[^"]*"|'[^']*'|[A-Za-z0-9_.-]+)[ \t]*=/)) continue
    raw = substr(line, 1, RLENGTH - 1); gsub(/^[ \t]*/, "", raw); gsub(/[ \t]*$/, "", raw)
    rest = substr(line, RLENGTH + 1); pos = LO[i] + RLENGTH
    s2 = sect; k2 = raw
    if (raw !~ /^["']/ && match(raw, /[.]["']/)) {
      pre = substr(raw, 1, RSTART - 1); k2 = substr(raw, RSTART + 1)
      s2 = (sect == "") ? pre : sect "." pre
    } else if (raw !~ /["']/ && raw ~ /[.]/) {
      n = split(raw, parts, "."); k2 = parts[n]; pre = parts[1]
      for (j = 2; j < n; j++) pre = pre "." parts[j]
      s2 = (sect == "") ? pre : sect "." pre
    }
    gsub(/["']/, "", k2)
    v = rest; gsub(/^[ \t]+/, "", v); gsub(/[ \t]+$/, "", v)
    known = 0; vtxt = v
    if (rest ~ /^[ \t]*[[{]/) {
      kind = toml_kind(s2, k2)
      p = index(rest, (rest ~ /^[ \t]*[[]/) ? "[" : "{")
      scan_array(pos + p - 1, (kind == "" ? "skip" : (kind == "req" ? "req" : "set")), (kind == "" ? "" : toml_key(s2, k2)))
      vtxt = sq(substr(T, pos + p - 1, ARR_END - (pos + p - 1) + 1)); known = (kind != "")
      while (i < NL && LO[i + 1] <= ARR_END) i++
    } else if (rest ~ /^[ \t]*('''|""")/) {
      d3 = (rest ~ /^[ \t]*'''/) ? "'''" : "\"\"\""
      q = pos + index(rest, d3) - 1
      e = index(substr(T, q + 3), d3)
      if (!e) fail("unterminated multi-line string")
      qe = q + e + 4; vtxt = sq(substr(T, q, qe - q + 1))
      while (i < NL && LO[i + 1] <= qe) i++
    } else if (toml_track(s2, k2)) {
      if (!plain_num(v)) fail(k2 " is not a plain decimal literal: " v)
      emit(TK, TN, v); known = 1
      if (TN == "coverage-fail_under") CFU = v
    } else if (MODE == "gitleaks" && (s2 ~ /allowlist/ || s2 == "extend") && k2 ~ /^(path|paths|regex|regexes|commit|commits|stopword|stopwords|url)$/) {
      emit("set", "allow:" k2, v); known = 1
    } else if (MODE == "pyproject" && s2 ~ /^tool[.]ruff$/ && k2 == "extend") {
      emit("set", "ruff-extend", v); known = 1
    }
    if (!known && cfg_scope(s2) && !cfg_neutral(s2, k2)) {
      if (s2 ~ /^tool[.]pytest/) vtxt = mask_cov(vtxt)
      if (!cov_only(vtxt) || (s2 ~ /^tool[.]pytest/ && k2 == "testpaths")) emit("cfg", csect "|" raw, vtxt)
    }
    else if (!known && ((s2 == "" && k2 == "tool") || (s2 == "tool" && k2 ~ /^(ruff|coverage|pytest|pyright|mypy|importlinter)$/))) emit("cfg", csect "|" raw, vtxt)
    if (k2 == "useDefault" && rest ~ /true/) emit("req", "extend", "useDefault")
  }
}
# addopts text with the --cov-fail-under number masked; the min fact already stops a lower number.
function mask_cov(v) {
  gsub(/["'][ \t]*--cov-fail-under(=|[ \t]+)[0-9]+([.][0-9]+)?[ \t]*["']/, "", v)
  gsub(/["']--cov-fail-under["'][ \t\n]*,[ \t\n]*["'][0-9]+([.][0-9]+)?["']/, "", v)
  gsub(/[ \t]+--cov-fail-under(=|[ \t]+)[0-9]+([.][0-9]+)?/, "", v)
  gsub(/--cov-fail-under(=|[ \t]+)[0-9]+([.][0-9]+)?[ \t]*/, "", v)
  gsub(/[ \t\n]+/, " ", v); gsub(/ ?, ?/, ",", v); gsub(/,+/, ",", v)
  gsub(/\[ /, "[", v); gsub(/ \]/, "]", v); gsub(/\[,/, "[", v); gsub(/,\]/, "]", v)
  return v
}
# True for a masked pytest value that holds nothing once --cov-fail-under is gone.
function cov_only(v) {
  gsub(/[]["' ,\t\n]/, "", v)
  return v == ""
}
# Tables whose every key must be known: all of .gitleaks.toml, and the ruff, coverage, pytest, pyright and mypy tables of pyproject.toml.
function cfg_scope(s) {
  if (MODE == "gitleaks") return 1
  return (s ~ /^tool[.](ruff|coverage|pytest|pyright|mypy|importlinter)([.]|$)/)
}
# Keys that change nothing about what a gate catches.
function cfg_neutral(s, k) {
  if (MODE == "gitleaks") return (k ~ /^(title|description)$/ || (s == "extend" && k == "useDefault"))
  if (s ~ /^tool[.]ruff[.]format/ || s ~ /^tool[.]ruff[.]lint[.]isort/) return 1
  if (s == "tool.ruff" && k ~ /^(line-length|indent-width|target-version|src|output-format|cache-dir)$/) return 1
  if (s == "tool.coverage.report" && k ~ /^(show_missing|skip_covered|precision)$/) return 1
  if (s ~ /^tool[.]pytest/ && k ~ /^(markers|pythonpath|asyncio_default_fixture_loop_scope)$/) return 1
  return 0
}
function toml_kind(s, k) {
  if (MODE == "gitleaks") {
    if (s ~ /allowlist/ && k ~ /^(paths|regexes|commits|stopwords|files)$/) return "set"
    if (s == "extend" && k == "disabledRules") return "set"
    return ""
  }
  if (s ~ /^tool[.]ruff([.]lint)?$/ && k ~ /^(select|extend-select)$/) return "req"
  if (s ~ /^tool[.]ruff([.]lint)?$/ && k ~ /^(ignore|extend-ignore|exclude|extend-exclude|per-file-ignores|extend-per-file-ignores)$/) return "set"
  if (s ~ /^tool[.]ruff([.]lint)?[.](extend-)?per-file-ignores$/) return "set"
  if (s ~ /^tool[.]coverage[.]run$/ && k == "omit") return "set"
  return ""
}
function toml_key(s, k) {
  if (MODE == "gitleaks") return (s == "extend") ? k : "allow:" k
  if (s ~ /per-file-ignores$/) return "per-file-ignores:" k
  if (k ~ /per-file-ignores$/) return "per-file-ignores"
  return (k ~ /select/) ? "select" : k
}
function toml_track(s, k) {
  if (s ~ /^tool[.]ruff[.]lint[.]mccabe$/ && k == "max-complexity") { TK = "max"; TN = "ruff-max-complexity"; return 1 }
  if (s ~ /^tool[.]ruff[.]lint[.]pylint$/ && k ~ /^max-/) { TK = "max"; TN = "ruff-pylint-" k; return 1 }
  if (s ~ /^tool[.]coverage[.]report$/ && k == "fail_under") { TK = "min"; TN = "coverage-fail_under"; return 1 }
  return 0
}

# A number after a flag must end at whitespace, a quote or the line end.
function flag_end_ok(c) { return (c == "" || c == " " || c == "\t" || c == "\n" || c == "\"" || c == "'" || c == "\\") }

function do_pyproject(   from, r, seen) {
  toml_lines()
  if (B == 1 && !(("tool.ruff" in SECTS) || ("tool.ruff.lint" in SECTS))) fail("no [tool.ruff] section")
  from = 1; seen = 0
  while (find("--cov-fail-under", from)) {
    from = MS + ML
    r = substr(T, from, 40)
    if (match(r, /^(=|[ \t]+|["'][ \t\n]*,[ \t\n]*["'])/)) r = substr(r, RLENGTH + 1)
    else fail("--cov-fail-under is not followed by a plain decimal literal")
    if (!match(r, /^[0-9]+([.][0-9]+)?/) || !flag_end_ok(substr(r, RLENGTH + 1, 1))) fail("--cov-fail-under is not a plain decimal literal")
    emit("min", "pytest-cov-fail-under", substr(r, 1, RLENGTH)); seen = 1
  }
  if (!seen && CFU != "") emit("min", "pytest-cov-fail-under", CFU)
  from = 1
  while (find("(^|[^A-Za-z0-9_-])--no-cov([^A-Za-z0-9_-]|$)", from)) { emit("set", "pytest-flag", "--no-cov"); from = MS + ML }
  from = 1
  while (find("--cov-config", from)) { from = MS + ML; emit("set", "pytest-flag", "--cov-config" tok(from)) }
  from = 1
  while (find("(^|[^A-Za-z0-9_-])-p([ \t]|[\"'][ \t\n]*,[ \t\n]*[\"'])?no:(cov|pytest_cov)", from)) { emit("set", "pytest-flag", "-p no:cov"); from = MS + ML }
  from = 1
  while (find("(^|[^A-Za-z0-9_-])(-c|--config-file)([ =\t]|[\"'][ \t\n]*,[ \t\n]*[\"'])", from)) { emit("set", "pytest-flag", "config-file"); from = MS + ML }
}

# One logical properties line: key, then the value after = or : or blanks. Escapes, interpolation and a repeated key cannot be read.
function sonar_line(l,   key, rest, items, ni, i, it, kk) {
  if (!match(l, /^[^=: \t\f]+/)) fail("sonar line without a key: " l)
  key = substr(l, 1, RLENGTH); rest = substr(l, RLENGTH + 1)
  sub(/^[ \t\f]*[=:]?[ \t\f]*/, "", rest); sub(/[ \t\f]+$/, "", rest)
  if (key ~ /\\/ || rest ~ /\\/) fail("sonar key or value with an escape sequence: " key)
  if (rest ~ /[$][{]/) fail("sonar value with interpolation: " key)
  if (key in SKEY) fail("sonar key " key " is given twice, so the file cannot be read reliably")
  SKEY[key] = 1
  kk = key
  if (kk ~ /^sonar[.](exclusions|coverage[.]exclusions|test[.]exclusions|cpd[.]exclusions)$/ || kk ~ /^sonar[.]issue[.]ignore[.]/) {
    ni = split(rest, items, ",")
    for (i = 1; i <= ni; i++) { it = items[i]; gsub(/^[ \t]+|[ \t]+$/, "", it); if (it != "") emit("set", kk, it) }
  } else if (kk ~ /^sonar[.](inclusions|sources)$/) {
    if (kk == "sonar.inclusions") emit("set", "sonar-inclusions", "defined")
    ni = split(rest, items, ",")
    for (i = 1; i <= ni; i++) { it = items[i]; gsub(/^[ \t]+|[ \t]+$/, "", it); if (it != "") emit("req", kk, it) }
  } else if (kk ~ /^sonar[.](projectKey|projectName|projectVersion|organization|sourceEncoding|host[.]url|links[.][A-Za-z0-9_.]+|python[.]version)$/) {
  } else emit("cfg", kk, rest)
}

function do_sonar(   n, L, i, line, buf, m) {
  n = split(T, L, "\n"); buf = ""; cont = 0
  for (i = 1; i <= n; i++) {
    line = L[i]; sub(/\r$/, "", line)
    sub(/^[ \t\f]+/, "", line)
    if (!cont && (line == "" || line ~ /^[#!]/)) continue
    if (match(line, /\\+$/) && RLENGTH % 2 == 1) { buf = buf substr(line, 1, length(line) - 1); cont = 1; continue }
    sonar_line(buf line); buf = ""; cont = 0
  }
  if (cont) sonar_line(buf)
}

# Flags that change what a test script measures or which config it reads; each exact word is a fact, so a flag the merge base already had stays allowed and a new one is a finding.
function script_flags(name, s,   nw, W, i, w, opt, hasv) {
  if (s ~ /\\u/) fail("script " name " holds a \\u escape, which hides what it runs")
  hasv = (s ~ /(^|[^A-Za-z0-9_-])vitest([^A-Za-z0-9_-]|$)/)
  nw = split(s, W, /[ \t]+/)
  for (i = 1; i <= nw; i++) {
    w = W[i]; gsub(/^[\\"'(]+/, "", w); gsub(/[\\"');&|]+$/, "", w)
    if (w == "--coverage") emit("req", "coverage-flag", name)
    else if (w ~ /^--coverage=/) { if (w !~ /^--coverage=(true|1)$/) emit("set", "script-flag", name ": " w) }
    else if (w ~ /^--coverage[.]/) {
      opt = substr(w, 12); sub(/=.*$/, "", opt)
      if (opt !~ /^(reporter|reportsDirectory|provider|clean|cleanOnRerun|reportOnFailure|skipFull)$/) emit("set", "script-flag", name ": " w)
    }
    else if (w == "--no-coverage" || w ~ /^--(pass[W]ithNoTests|pass-with-no-tests)(=|$)/) emit("set", "script-flag", name ": " w)
    else if (hasv && (w == "--config" || w == "-c" || w == "--workspace" || w == "--root")) emit("set", "script-flag", name ": " w " " W[i + 1])
    else if (hasv && w ~ /^--(config|workspace|root)=/) emit("set", "script-flag", name ": " w)
  }
}

# Scripts the gates run: a test, coverage, lint, type-check, build, check, verify, ci, format or audit word in the name, with a pre or post prefix ignored.
function gate_script(name,   n, parts, i, t) {
  n = split(tolower(name), parts, /[:._\/-]+/)
  for (i = 1; i <= n; i++) {
    t = parts[i]
    if (t ~ /^(prepare|prepublish|prepack|postinstall|preinstall)$/) return 1
    sub(/^(pre|post)/, "", t)
    if (t ~ /^(install|test|tests|coverage|cov|lint|eslint|ruff|typecheck|tsc|types|build|check|verify|ci|format|fmt|audit|e2e|mutation|mutate|dup|cpd|jscpd|secrets|scan|sonar|validate|gate|gates|pyright|mypy|vitest|pytest|knip)$/) return 1
  }
  return 0
}

# A script's words with the known-safe ones dropped; any other difference from the merge base is a finding.
function wl_norm(s,   nw, W, i, w, out, skip) {
  nw = split(s, W, /[ \t]+/); out = ""; skip = 0
  for (i = 1; i <= nw; i++) {
    w = W[i]; gsub(/^[\\"'(]+/, "", w); gsub(/[\\"');]+$/, "", w)
    if (w == "") continue
    if (skip) { skip = 0; if (w !~ /^-/ && W[i] !~ /^[;&|<>]/) continue }
    if (w ~ /^(--reporter|--coverage[.]reporter|--outputFile)$/) { skip = 1; continue }
    if (w ~ /^--(reporter|coverage[.]reporter|coverage[.]reportsDirectory|outputFile)=/ || w == "--silent" || w == "--color" || w == "--no-color") continue
    out = out (out == "" ? "" : " ") w
  }
  return out
}

function scripts_walk(p,   n, j, ch, name, c, s) {
  n = length(T)
  if (substr(T, p, 1) != "{") fail("scripts is not an object literal")
  p++
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    c = substr(T, p, 1)
    if (c == "}") return
    if (c != "\"") fail("a scripts entry has no quoted name")
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    name = substr(T, p + 1, j - p - 1); p = j + 1
    if (name ~ /\\/) fail("script name with an escape sequence: " name)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (substr(T, p, 1) != "\"") fail("script " name " is not a string")
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    s = substr(T, p + 1, j - p - 1); p = j + 1
    if (CMDS != "") { if (gate_script(name)) print s; continue }
    script_flags(name, s)
    emit("scr", name, "")
    if (gate_script(name)) emit("wl", name, wl_norm(s))
  }
  fail("unterminated scripts object")
}

function do_pkgjson(   p, n, j, ch, key, v) {
  json_dups()
  n = length(T); p = index(T, "{") + 1
  if (p <= 1) fail("package.json is not a JSON object")
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") break
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    key = substr(T, p + 1, j - p - 1); p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (key == "scripts") scripts_walk(p)
    v = vtext(p); p = VEND
  }
}

function jstr_end(p,   j, ch, n) {
  n = length(T); j = p + 1
  while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
  return j
}

function ts_strict(k) {
  return k ~ /^(strict|noImplicitAny|strictNullChecks|strictFunctionTypes|strictBindCallApply|strictPropertyInitialization|noImplicitThis|alwaysStrict|useUnknownInCatchVariables|noUncheckedIndexedAccess|exactOptionalPropertyTypes|noImplicitReturns|noFallthroughCasesInSwitch|noUnusedLocals|noUnusedParameters|noImplicitOverride|checkJs)$/
}

function ts_options(p,   n, j, key, v) {
  n = length(T)
  if (substr(T, p, 1) != "{") fail("compilerOptions is not an object literal")
  p++
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) == "}") return
    if (substr(T, p, 1) != "\"") fail("a compilerOptions entry has no quoted name")
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    if (key ~ /\\/) fail("compiler option name with an escape sequence: " key)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    v = vtext(p); p = VEND
    if (ts_strict(key)) {
      if (v == "true") emit("flag", key, 1)
      else if (v == "false") emit("flag", key, 0)
      else fail("compiler option " key " is not true or false: " v)
    }
  }
  fail("unterminated compilerOptions")
}

function do_tsconfig(   p, n, j, key, v) {
  n = length(T); p = index(T, "{") + 1
  if (p <= 1) fail("tsconfig is not a JSON object")
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") break
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (key == "compilerOptions") ts_options(p)
    else if (key == "extends") emit("cfg", "extends", vtext(p))
    else if (key == "exclude") strict_array(p, "set", "exclude")
    else if (key == "include" || key == "files") strict_array(p, "req", key)
    v = vtext(p); p = VEND
  }
}

function sev_of(v) {
  gsub(/^"|"$/, "", v)
  if (v == "none" || v == "false") return 0
  if (v == "information" || v == "warning") return 1
  if (v == "error" || v == "true") return 2
  return -1
}

function do_pyright(   p, n, j, key, v, m, sv, mode) {
  n = length(T); p = index(T, "{") + 1; mode = 2
  if (p <= 1) fail("pyrightconfig is not a JSON object")
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") break
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    v = vtext(p)
    if (key == "typeCheckingMode") {
      m = v; gsub(/^"|"$/, "", m)
      if (m == "off") mode = 0; else if (m == "basic") mode = 1; else if (m == "standard") mode = 2; else if (m == "strict") mode = 3
      else fail("typeCheckingMode is not a plain mode name: " v)
    } else if (key ~ /^report[A-Za-z]+$/) {
      sv = sev_of(v)
      if (sv < 0) fail(key " is not a plain severity: " v)
      emit("sev", key, sv)
    } else if (key == "ignore" || key == "exclude") strict_array(p, "set", key)
    else if (key == "include") { strict_array(p, "req", "pyright-include"); strict_array(p, "set", "pyright-include-added") }
    else if (key == "strict") strict_array(p, "req", "pyright-strict")
    else if (key !~ /^(venvPath|venv|pythonVersion|pythonPlatform|extraPaths|stubPath|typeshedPath|verboseOutput)$/) emit("cfg", key, v)
    p = VEND
  }
  emit("min", "pyright-mode", mode)
  emit("flag", "typeCheckingMode", (mode >= 2) ? 1 : 0)
}

function do_gitleaks(   n) {
  toml_lines()
  n = 0; for (s in SECTS) n++
  if (n == 0 && !find("useDefault", 1)) fail("no section or useDefault found")
}

# Plugins that only add features and cannot hide tests.
function neutral_plugin(name) { return name ~ /^pytest_(asyncio|cov|mock|timeout|xdist|randomly|django|env|socket|httpx|anyio|benchmark)$/ }

# Python line with the comment and triple-quoted string text removed; QS carries an open triple quote to the next line.
function py_code(line,   i, n, c, c3, out, q, e) {
  n = length(line); out = ""; i = 1
  while (i <= n) {
    if (QS != "") {
      e = index(substr(line, i), QS)
      if (!e) return out
      i += e + 2; QS = ""; out = out "\"\""; continue
    }
    c = substr(line, i, 1); c3 = substr(line, i, 3)
    if (c3 == "\"\"\"" || c3 == "'''") { QS = c3; i += 3; continue }
    if (c == "#") return out
    if (c == "\"" || c == "'") {
      q = c; out = out c; i++
      while (i <= n) {
        c = substr(line, i, 1)
        if (c == "\\") { out = out substr(line, i, 2); i += 2; continue }
        out = out c; i++
        if (c == q) break
      }
      continue
    }
    out = out c; i++
  }
  return out
}

# True for a code line that can hide tests: a collection or run hook, collect_ignore, an autouse fixture, pytestmark, or a skip or exit call.
function py_hit(code,   rest, tk) {
  if (code ~ /(^|[^A-Za-z0-9_])(autouse|pytestmark|importorskip)([^A-Za-z0-9_]|$)/) return 1
  if (code ~ /(^|[^A-Za-z0-9_.])(pytest[.](skip|xfail|exit)|sys[.]exit|os[.]_exit)([^A-Za-z0-9_]|$)/) return 1
  rest = code
  while (match(rest, /(^|[^A-Za-z0-9_.])(collect_ignore_glob|collect_ignore|pytest_[A-Za-z0-9_]*)([^A-Za-z0-9_]|$)/)) {
    tk = substr(rest, RSTART, RLENGTH); gsub(/^[^A-Za-z]|[^A-Za-z0-9_]$/, "", tk)
    if (!neutral_plugin(tk) && tk !~ /^pytest_(plugins|configure|addoption)$/) return 1
    rest = substr(rest, RSTART + RLENGTH - 1)
  }
  return 0
}

function py_start(code) { return py_hit(code) || code ~ /(^|[^A-Za-z0-9_.])pytest_(plugins|configure|addoption)([^A-Za-z0-9_]|$)/ }
function bal(s,   k, c, d) { gsub(/"[^"]*"|'[^']*'/, "", s); d = 0; for (k = 1; k <= length(s); k++) { c = substr(s, k, 1); if (c ~ /[([{]/) d++; else if (c ~ /[)\]}]/) d-- }; return d }
function indent_of(line) { match(line, /^[ \t]*/); return RLENGTH }

# A pytest_plugins assignment whose entries are all neutral plugin names.
function plugins_neutral(blk,   r, rest, tk) {
  if (blk !~ /^[ \t]*pytest_plugins[ \t]*(:[^=]*)?[+]?=/) return 0
  r = blk; sub(/^[^=]*=/, "", r); rest = r
  while (match(rest, /"[^"]*"|'[^']*'/)) {
    tk = substr(rest, RSTART + 1, RLENGTH - 2)
    if (!neutral_plugin(tk)) return 0
    rest = substr(rest, 1, RSTART - 1) " " substr(rest, RSTART + RLENGTH)
  }
  gsub(/[][(), \t\n]/, "", rest)
  return rest == ""
}

function reg_stmt(c) {
  if (c ~ /^[ \t]*pass[ \t]*$/) return 1
  if (c ~ /^[ \t]*config[.]addinivalue_line[(][ \t]*["']markers["']/) return 1
  if (c ~ /^[ \t]*(parser|group)[.](addoption|addini)[(]/) return 1
  if (c ~ /^[ \t]*[A-Za-z_][A-Za-z0-9_]*[ \t]*=[ \t]*parser[.]getgroup[(]/) return 1
  return 0
}

# A pytest_configure or pytest_addoption hook whose body only registers markers or options.
function reg_neutral(blk,   n, B, i, d) {
  n = split(blk, B, "\n")
  if (B[1] !~ /^[ \t]*(async[ \t]+)?def[ \t]+pytest_(configure|addoption)[ \t]*[(]/) return 0
  if (B[1] ~ /[)][ \t]*:[ \t]*[^ \t]/) return 0
  d = bal(B[1])
  for (i = 2; i <= n; i++) {
    if (d <= 0 && !reg_stmt(B[i])) return 0
    d += bal(B[i])
  }
  return 1
}

# Code blocks that can hide tests, one set fact each, so a new or edited block is a finding and plain fixtures and helpers are not read.
function do_conftest(   n, L, C, i, j, m, B, k, blk, base, depth, l, hit) {
  n = split(T, L, "\n"); QS = ""
  for (i = 1; i <= n; i++) { C[i] = py_code(L[i]); sub(/[ \t]+$/, "", C[i]) }
  for (i = 1; i <= n; i++) {
    if (!py_start(C[i])) continue
    base = indent_of(C[i]); blk = C[i]; depth = bal(C[i])
    for (j = i + 1; j <= n; j++) {
      l = C[j]
      if (l ~ /[^ \t]/ && depth <= 0 && indent_of(l) <= base) break
      if (l ~ /[^ \t]/) blk = blk "\n" l
      depth += bal(l)
    }
    hit = 0; m = split(blk, B, "\n")
    for (k = 1; k <= m; k++) if (py_hit(B[k])) { hit = 1; break }
    if (!hit) hit = (B[1] ~ /(^|[^A-Za-z0-9_.])pytest_plugins([^A-Za-z0-9_]|$)/) ? !plugins_neutral(blk) : !reg_neutral(blk)
    if (hit) emit("set", "conftest-hook", blk)
    i = j - 1
  }
}

function do_budget() {
  if (!find("TEST_BUDGET_MAX_RATIO-[0-9]+([.][0-9]+)?[}]", 1)) fail("no TEST_BUDGET_MAX_RATIO default found")
  emit("max", "test-budget-ratio", num_in(substr(T, MS + 21, ML - 21)))
}

function do_gatetime(   i, n, L, line, k, v) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]
    if (line == "" || line ~ /^#/) continue
    if (line !~ /^[a-z_]+=[0-9]+$/) fail("gate-budget.conf line " i " is not key=integer")
    k = substr(line, 1, index(line, "=") - 1); v = substr(line, index(line, "=") + 1)
    if (k == "total_budget_seconds" || k == "per_gate_budget_seconds" || k == "regression_percent") emit("max", "gatetime:" k, v)
    else if (k != "runs_kept") fail("gate-budget.conf line " i ": unknown key " k)
  }
}

function do_hosts(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "" || line ~ /^#/) continue
    emit("set", "registry-host", tolower(line))
  }
}

# Licence allow-list, licence exceptions and change-size exclude list: each non-comment line is one set member, compared exactly, so a new line is a finding.
function do_lines(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "" || line ~ /^#/) continue
    emit("set", "list-line", line)
  }
}

# Bundle budget: the max_gzip_kb value may not rise; a file without one valid line is unreadable and fails closed.
function do_bundle(   i, n, L, line, v, seen) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    if (index(L[i], "\r")) fail("carriage return in .claude/bundle-budget.txt (line " i "): save it with LF line endings")
    line = L[i]; sub(/#.*$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "") continue
    if (line !~ /^max_gzip_kb[ \t]+[0-9]+$/) fail("bundle-budget.txt line " i " is not 'max_gzip_kb <whole number>'")
    if (seen) fail("bundle-budget.txt has more than one max_gzip_kb line")
    v = line; sub(/^max_gzip_kb[ \t]+/, "", v); seen = 1
    emit("max", "bundle-max-gzip-kb", v + 0)
  }
  if (!seen) fail("bundle-budget.txt has no max_gzip_kb line")
}

function yes(v) { return v ~ /^[Tt][Rr][Uu][Ee]$/ }
function no(v) { return v ~ /^[Ff][Aa][Ll][Ss][Ee]$/ }
function norm_yaml(line) {
  sub(/\r$/, "", line)
  sub(/[ \t]+#.*$/, "", line)
  if (line ~ /^["'][A-Za-z]+["'][ \t]*:/) { sub(/^["']/, "", line); sub(/["'][ \t]*:/, ":", line) }
  return line
}
function do_pnpmws(   i, n, L, line, v, inbuilds, inlist) {
  n = split(T, L, "\n"); inbuilds = 0; inlist = ""
  for (i = 1; i <= n; i++) {
    line = norm_yaml(L[i])
    if (line ~ /^[^ \t#-]/) { inbuilds = (line ~ /^allowBuilds:/); inlist = ""; if (line ~ /^(onlyBuiltDependencies|minimumReleaseAgeExclude|neverBuiltDependencies):/) { inlist = line; sub(/:.*$/, "", inlist) } }
    if (inlist != "" && line ~ /^[ \t]*-[ \t]/) { v = line; sub(/^[ \t]*-[ \t]+/, "", v); gsub(/^[ \t'"'"'"]+|[ \t'"'"'"]+$/, "", v); if (inlist != "neverBuiltDependencies") emit("set", inlist, v); continue }
    if (line ~ /^minimumReleaseAge:/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (!plain_num(v)) fail("minimumReleaseAge is not a plain number"); emit("min", "minimumReleaseAge", v) }
    else if (line ~ /^minimumReleaseAgeExclude:/) emit("set", "minimumReleaseAgeExclude", "present")
    else if (line ~ /^dangerouslyAllowAllBuilds:/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (yes(v)) emit("set", "dangerouslyAllowAllBuilds", "true") }
    else if (line ~ /^(strictDepBuilds|ignoreScripts):/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (no(v)) { sub(/:.*$/, "", line); emit("set", line, "false") } }
    else if (inbuilds && line ~ /^[ \t]+[^ \t].*:[ \t]*["']?[Tt][Rr][Uu][Ee]["']?[ \t]*$/) { v = line; sub(/:[ \t]*["']?[Tt][Rr][Uu][Ee]["']?[ \t]*$/, "", v); gsub(/^[ \t'"'"'"]+|[ \t'"'"'"]+$/, "", v); emit("set", "allowBuilds", v) }
  }
}

function do_dependabot(   i, n, L, line, v) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = norm_yaml(L[i])
    if (match(line, /default-days:[ \t]*["']?[0-9]+/)) {
      v = substr(line, RSTART, RLENGTH); sub(/^[^:]*:[ \t]*["']?/, "", v)
      emit("min", "dependabot-cooldown", v)
    }
  }
}

function do_npmrc(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; sub(/\r$/, "", line); line = tolower(line); gsub(/[ \t]+/, "", line)
    if (line ~ /^ignore-scripts=false/) emit("set", "npmrc", "ignore-scripts=false")
    else if (line ~ /^dangerously-allow-all-builds=true/) emit("set", "npmrc", "dangerously-allow-all-builds=true")
    else if (line ~ /^(@[^:]+:)?registry=/) emit("set", "npmrc-registry", line)
  }
}

function do_hadolint(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; sub(/\r$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "" || line ~ /^#/) continue
    emit("set", "hadolint", line)
  }
}

function do_gates(   i, nl, n, line, f, c) {
  n = split(T, GL, "\n"); c = 0
  for (i = 1; i <= n; i++) {
    line = GL[i]
    if (line ~ /^[ \t]*(#|$)/) continue
    nl = split(line, f, "|")
    if (nl != 3) fail("gate line needs three | separated fields: " line)
    emit("req", "gate", f[1]); c++
    if (f[2] != "-") emit("req", "gate-in-lefthook", f[1])
    if (f[3] != "-") emit("req", "gate-in-ci", f[1])
  }
  if (!c) fail("no gate listed")
}

function do_ci(   i, n, from, L) {
  n = split(T, L, "\n"); T2 = ""
  for (i = 1; i <= n; i++) if (L[i] !~ /^[ \t]*#/) T2 = T2 L[i] "\n"
  T = T2; from = 1
  while (find("--fail-under[= ]+[0-9]+([.][0-9]+)?", from)) {
    if (!flag_end_ok(substr(T, MS + ML, 1))) fail("--fail-under is not a plain decimal literal")
    emit("min", "diff-cover-fail-under", num_in(substr(T, MS + 12, ML - 12))); from = MS + ML
  }
}

{ T = T $0 "\n" }
END {
  if (ERRSET) exit 3
  MODE = K; TOML = (K == "pyproject" || K == "gitleaks"); T0 = T
  if (K == "jscpd") { T = clean(T, "plain"); do_jscpd() }
  else if (K == "eslint") { T = clean(T, "js"); do_eslint() }
  else if (K == "eslintimport") { T = clean(T, "js"); do_eslint_import() }
  else if (K == "vitest") { T = clean(T, "js"); do_vitest() }
  else if (K == "pyproject") { T = clean(T, "toml"); do_pyproject() }
  else if (K == "gitleaks") { T = clean(T, "toml"); do_gitleaks() }
  else if (K == "sonar") do_sonar()
  else if (K == "pkgjson") do_pkgjson()
  else if (K == "tsconfig") { T = clean(T, "js"); do_tsconfig() }
  else if (K == "pyright") { T = clean(T, "js"); do_pyright() }
  else if (K == "conftest") do_conftest()
  else if (K == "budget") do_budget()
  else if (K == "gates") do_gates()
  else if (K == "hosts") do_hosts()
  else if (K == "lines") do_lines()
  else if (K == "bundle") do_bundle()
  else if (K == "gatetime") do_gatetime()
  else if (K == "pnpmws") do_pnpmws()
  else if (K == "dependabot") do_dependabot()
  else if (K == "npmrc") do_npmrc()
  else if (K == "hadolint") do_hadolint()
  else if (K == "ci") do_ci()
  if (ERRSET) exit 3
}
AWK

cat > "$wd/compare.awk" <<'AWK'
BEGIN { FS = "\t"; sevname[0] = "off"; sevname[1] = "warn"; sevname[2] = "error" }
function label(kind, v) { return (kind == "sev") ? sevname[v] : v }
function script_at_base(v,   s) {
  for (s in bscr) if (index(v, s ": ") == 1) return 1
  return 0
}
function nm(key,   i) { i = index(key, "#"); return i ? substr(key, 1, i - 1) : key }
function stronger(kind, a, b) { return (kind == "max") ? (a + 0 < b + 0) : (a + 0 > b + 0) }
{
  k = $1 SUBSEP $2
  if (FILENAME == ARGV[1]) {
    if ($1 == "set") bset[k SUBSEP $3] = 1
    else if ($1 == "req") breq[k SUBSEP $3] = 1
    else if ($1 == "cfg") { bcfg[$2] = $3; split($2, tb, "|"); btab[tb[1]] = 1 }
    else if ($1 == "wl") bwl[$2] = $3
    else if ($1 == "scr") bscr[$2] = 1
    else if ($1 == "flag") { if (!($2 in bflag) || $3 + 0 < bflag[$2] + 0) bflag[$2] = $3 }
    else {
      if (!(k in bagg)) { bagg[k] = $3; order[++no] = k }
      else if (($1 == "max" && $3 + 0 > bagg[k] + 0) || ($1 != "max" && $3 + 0 < bagg[k] + 0)) bagg[k] = $3
      n = nm($2)
      if ($1 == "sev" && (!(n in bsevmax) || $3 + 0 > bsevmax[n] + 0)) bsevmax[n] = $3
      if ($1 == "max" && (!(n in blim) || $3 + 0 < blim[n] + 0)) blim[n] = $3
    }
  } else {
    if ($1 == "set") { if (!((k SUBSEP $3) in hset) && !((k SUBSEP $3) in bset)) hnew[++nn] = k SUBSEP $3; hset[k SUBSEP $3] = 1 }
    else if ($1 == "req") hreq[k SUBSEP $3] = 1
    else if ($1 == "cfg") hcfg[$2] = $3
    else if ($1 == "wl") hwl[$2] = $3
    else if ($1 == "scr") { }
    else if ($1 == "flag") { if (!($2 in hflag) || $3 + 0 < hflag[$2] + 0) hflag[$2] = $3 }
    else if (!(k in hagg)) { hagg[k] = $3; horder[++nh] = k }
    else if (($1 == "max" && $3 + 0 > hagg[k] + 0) || ($1 != "max" && $3 + 0 < hagg[k] + 0)) hagg[k] = $3
  }
}
END {
  bad = 0
  for (i = 1; i <= no; i++) {
    k = order[i]; split(k, p, SUBSEP)
    if (!(k in hagg)) { printf "WEAKENED %s: %s %s was %s, now removed\n", F, p[1], p[2], label(p[1], bagg[k]); bad = 1 }
    else if (p[1] == "max" && hagg[k] + 0 > bagg[k] + 0) { printf "WEAKENED %s: limit %s was %s%s, now %s\n", F, p[2], bagg[k], (SEEDED + 0 ? " (seeded default)" : ""), hagg[k]; bad = 1 }
    else if (p[1] != "max" && hagg[k] + 0 < bagg[k] + 0) {
      printf "WEAKENED %s: %s %s was %s, now %s\n", F, (p[1] == "sev" ? "lint rule" : "threshold"), p[2], label(p[1], bagg[k]), label(p[1], hagg[k]); bad = 1
    }
  }
  for (i = 1; i <= nh; i++) {
    k = horder[i]
    if (k in bagg) continue
    split(k, p, SUBSEP); n = nm(p[2])
    if (p[1] == "sev" && hagg[k] + 0 == 0) { printf "WEAKENED %s: lint rule %s is off in a block the merge base did not have\n", F, p[2]; bad = 1 }
    else if (p[1] == "sev" && (n in bsevmax) && hagg[k] + 0 < bsevmax[n] + 0) { printf "WEAKENED %s: lint rule %s is %s in a new block, below %s at the merge base\n", F, p[2], label("sev", hagg[k]), label("sev", bsevmax[n]); bad = 1 }
    else if (p[1] == "max" && p[2] ~ /[.]limit/ && (n in blim) && hagg[k] + 0 > blim[n] + 0) { printf "WEAKENED %s: limit %s is %s in a new block, above %s at the merge base\n", F, p[2], hagg[k], blim[n]; bad = 1 }
  }
  if (!NEWFILE) for (i = 1; i <= nn; i++) { split(hnew[i], p, SUBSEP); if (p[2] == "script-flag" && p[3] ~ /: (--config|-c|--workspace|--root)([ =]|$)/ && !script_at_base(p[3])) continue; if (p[2] == "local-import") printf "WEAKENED %s: new local import '%s' (rules it carries are not read here; only a file the merge base already had is judged)\n", F, p[3]; else if (p[2] == "conftest-hook") printf "WEAKENED %s: new or edited collection hook, plugin list, collect_ignore, autouse, skip or exit block, which can hide tests: '%s'\n", F, substr(p[3], 1, 120); else printf "WEAKENED %s: new ignore or exclude in %s was absent, now '%s'\n", F, p[2], p[3]; bad = 1 }
  for (k in hwl) if (!(k in bwl) && k ~ /^(prepare|prepublish|prepack|install|preinstall|postinstall)$/) { printf "WEAKENED %s: new install-time script %s (it runs on every install and can skip the gates; a gate script may only change by the known-safe words in the gate-ratchet.sh header)\n", F, k; bad = 1 }
  for (k in bwl) {
    if (!(k in hwl)) { printf "WEAKENED %s: script %s was '%s', now removed (a gate script may only change by the known-safe words in the gate-ratchet.sh header)\n", F, k, bwl[k]; bad = 1 }
    else if (hwl[k] != bwl[k]) { printf "WEAKENED %s: script %s was '%s', now '%s' (a gate script may only change by the known-safe words in the gate-ratchet.sh header)\n", F, k, bwl[k], hwl[k]; bad = 1 }
  }
  for (k in bflag) {
    if (bflag[k] + 0 != 1) continue
    if (!(k in hflag)) { printf "WEAKENED %s: strictness option %s was on, now removed\n", F, k; bad = 1 }
    else if (hflag[k] + 0 == 0) { printf "WEAKENED %s: strictness option %s was on, now off\n", F, k; bad = 1 }
  }
  for (k in hflag) if (hflag[k] + 0 == 0 && !(k in bflag)) { printf "WEAKENED %s: strictness option %s is off in a setting the merge base did not have\n", F, k; bad = 1 }
  for (k in bcfg) {
    if (!(k in hcfg)) { printf "WEAKENED %s: setting %s was '%s', now removed (a setting the checker does not know must stay as it was)\n", F, k, bcfg[k]; bad = 1 }
    else if (hcfg[k] != bcfg[k]) { printf "WEAKENED %s: setting %s was '%s', now '%s' (a setting the checker does not know must stay as it was)\n", F, k, bcfg[k], hcfg[k]; bad = 1 }
  }
  if (!NEWFILE) for (k in hcfg) if (!(k in bcfg)) { split(k, tb, "|"); if (NEWTABLES + 0 && index(k, "|") && tb[1] ~ /^tool[.]mypy([.]|$)/ && !(tb[1] in btab)) continue; printf "WEAKENED %s: new setting %s = '%s' (a setting the checker does not know must stay as it was)\n", F, k, hcfg[k]; bad = 1 }
  for (k in breq) if (!(k in hreq) && !NEWFILE) { split(k, p, SUBSEP); printf "WEAKENED %s: required %s '%s' was present, now removed\n", F, p[2], p[3]; bad = 1 }
  exit bad
}
AWK

# Fails with the first local import source of config $1 (facts file $2) that names no file tracked at HEAD, so a config cannot pull its rules from a place the ratchet cannot see.
local_imports_resolve() {
  local dir src target
  dir=""
  case "$1" in */*) dir=${1%/*}/ ;; esac
  while IFS=$'\t' read -r _ _ src; do
    target=$(awk -v p="$dir$src" 'BEGIN { m = split(p, a, "/"); n = 0; for (i = 1; i <= m; i++) { if (a[i] == "." || a[i] == "") continue; if (a[i] == "..") { if (n == 0) { print "outside-the-repository"; exit } n-- } else { n++; q[n] = a[i] } } out = q[1]; for (i = 2; i <= n; i++) out = out "/" q[i]; print out }') || { echo "cannot resolve the local import '$src'"; return 1; }
    if ! head_has "$target"; then
      echo "the local import '$src' names no file tracked at HEAD, so the rules it brings cannot be judged"
      return 1
    fi
  done < <(awk -F'\t' '$1 == "req" && $2 == "local-import"' "$2")
  return 0
}

# Fails when a file the eslint config $1 imports, directly or through other local files (facts file $2 holds the config's own imports), can load code the ratchet does not read.
local_imports_closure() {
  local dir target todo seen cur msg
  todo="$wd/closure.todo"; seen="$wd/closure.seen"
  : > "$seen"
  dir=""
  case "$1" in */*) dir=${1%/*}/ ;; esac
  awk -F'\t' -v d="$dir" '$1 == "req" && $2 == "local-import" { print d $3 }' "$2" > "$todo"
  while [ -s "$todo" ]; do
    cur=$(sed -n '1p' "$todo")
    sed '1d' "$todo" > "$todo.n" && mv "$todo.n" "$todo"
    target=$(awk -v p="$cur" 'BEGIN { m = split(p, a, "/"); n = 0; for (i = 1; i <= m; i++) { if (a[i] == "." || a[i] == "") continue; if (a[i] == "..") { if (n == 0) { print "outside-the-repository"; exit } n-- } else { n++; q[n] = a[i] } } out = q[1]; for (i = 2; i <= n; i++) out = out "/" q[i]; print out }') || { echo "cannot resolve the local import '$cur'"; return 1; }
    if grep -Fxq -- "$target" "$seen"; then continue; fi
    printf '%s\n' "$target" >> "$seen"
    case "$target" in
      *.mjs | *.js | *.cjs | *.ts | *.mts | *.cts) ;;
      *) continue ;;
    esac
    git show "HEAD:$target" > "$wd/closure.file" 2> /dev/null || { echo "cannot read the local import '$target' at HEAD"; return 1; }
    tr -d '\r' < "$wd/closure.file" > "$wd/closure.lf" || return 1
    if ! msg=$(awk -v K=eslintimport -v B=1 -f "$wd/facts.awk" "$wd/closure.lf" 2>&1 > "$wd/closure.f"); then
      echo "$target: $msg"
      return 1
    fi
    case "$target" in */*) dir=${target%/*}/ ;; *) dir="" ;; esac
    awk -F'\t' -v d="$dir" '$1 == "req" && $2 == "local-import" { print d $3 }' "$wd/closure.f" >> "$todo"
  done
  return 0
}

# Keeps the tracked files that can shape the eslint config: scripts, JSON, any eslint.config.* and any ignore file.
eff_keep() {
  awk 'FNR == NR { dirs[++nd] = $0; next }
    $0 ~ /(^|\/)node_modules\// { next }
    { n = split($0, seg, "/"); name = tolower(seg[n]) }
    name ~ /^eslint[.]config[.]([cm]?[jt]s)$/ || name == ".gitignore" || name == ".eslintignore" { print; next }
    $0 !~ /[.](mjs|cjs|js|json|ts|mts|cts)$/ { next }
    { for (i = 1; i <= nd; i++) if (index($0, dirs[i] "src/") == 1 || index($0, dirs[i] "test/") == 1) next; print }' "$1" "$2"
}

# eff_run <ref> <paths-file> <dest> <config-dir> <list-file> <out-file>: checks the files that can shape the config out into <dest> and prints the effective rules into <out-file>; returns 1 with the reason in $eff_msg.
eff_run() {
  local ref=$1 paths=$2 dest=$3 d=$4 list=$5 out=$6 idx="$wd/eff.idx"
  eff_msg=""
  eff_keep "$wd/eff.dirs" "$paths" > "$wd/eff.keep" || { eff_msg="cannot list the config files"; return 1; }
  mkdir -p "$dest" || { eff_msg="cannot create $dest"; return 1; }
  rm -f "$idx"
  GIT_INDEX_FILE=$idx git read-tree "$ref" > /dev/null 2> "$wd/eff.err" || { eff_msg="cannot read the tree of $ref"; return 1; }
  GIT_INDEX_FILE=$idx git checkout-index --prefix="$dest/" --stdin < "$wd/eff.keep" > /dev/null 2> "$wd/eff.err" || { eff_msg="cannot check out the config files of $ref"; return 1; }
  if [ -d "$PWD/node_modules" ]; then ln -s "$PWD/node_modules" "$dest/node_modules" || { eff_msg="cannot link node_modules"; return 1; }; fi
  if [ -n "$d" ] && [ -d "$PWD/${d}node_modules" ]; then ln -s "$PWD/${d}node_modules" "$dest/${d}node_modules" || { eff_msg="cannot link node_modules"; return 1; }; fi
  if ! node "$wd/eslint-effective.mjs" "$dest/$d" < "$list" > "$out" 2> "$wd/eff.err"; then
    eff_msg=$(sed -n '1p' "$wd/eff.err")
    [ -n "$eff_msg" ] || eff_msg="the helper failed without a message"
    return 1
  fi
  return 0
}

# Prints WEAKENED lines for the config $1 from the base and HEAD effective output ($2, $3); returns 1 when weakened and 2 when the output cannot be trusted.
eff_compare() {
  awk -v C="$1" '
    function show(v) { return length(v) > 90 ? substr(v, 1, 90) "..." : v }
    function rep(f, r, bv, hv) { bad++; if (bad <= 10) printf "WEAKENED %s: eslint rule %s is an error for %s at the merge base (%s) and is now %s\n", C, r, f, show(bv), show(hv) }
    function repm(f, what, bv, hv) { bad++; if (bad <= 10) printf "WEAKENED %s: eslint %s for %s was %s at the merge base and is now %s\n", C, what, f, show(bv), show(hv) }
    function num(s, key,   t) { if (match(s, "\"" key "\":[0-9]")) { t = substr(s, RSTART + length(key) + 3, 1); return t + 0 } return -1 }
    function flag(s, key) { return index(s, "\"" key "\":true") > 0 }
    function dup(side, f) { printf "UNREADABLE %s: the effective eslint output lists %s twice at %s (fail closed)\n", C, f, side; broken = 1; exit 2 }
    BEGIN { FS = "\t" }
    FNR == NR { if ($1 in b) dup("the merge base", $1); n++; order[n] = $1; b[$1] = $0; next }
    { if ($1 in h) dup("HEAD", $1); h[$1] = $0 }
    END {
      if (broken) exit 2
      for (i = 1; i <= n; i++) {
        f = order[i]
        nb = split(b[f], B, "\t")
        if (B[2] == "IGNORED") continue
        if (!(f in h)) { rep(f, "(every rule)", "linted", "missing from the HEAD list"); continue }
        nh = split(h[f], H, "\t")
        if (H[2] == "IGNORED") { rep(f, "(every rule)", "linted", "ignored"); continue }
        split("", hr); split("", hm)
        for (j = 2; j <= nh; j++) {
          k = index(H[j], "=")
          if (substr(H[j], 1, 1) == "#") hm[substr(H[j], 1, k - 1)] = substr(H[j], k + 1)
          else hr[substr(H[j], 1, k - 1)] = substr(H[j], k + 1)
        }
        for (j = 2; j <= nb; j++) {
          k = index(B[j], "="); r = substr(B[j], 1, k - 1); v = substr(B[j], k + 1)
          if (substr(r, 1, 1) == "#") {
            meta = 1
            seen[r] = 1
            if (!(r in hm)) { repm(f, substr(r, 2), v, "missing"); continue }
            hv = hm[r]
            if (r == "#processor" || r == "#processorFn") { if (hv != v && hv != "none") repm(f, substr(r, 2), v, hv) }
            else if (r == "#globals") {
              split(v, bg, ","); split("", have)
              for (g in bg) have[bg[g]] = 1
              nhg = split(hv, hg, ",")
              for (g = 1; g <= nhg; g++) if (hg[g] != "" && !(hg[g] in have)) repm(f, "global", "not defined that way", hg[g])
            }
            else if (r == "#linterOptions") {
              if (num(hv, "reportUnusedDisableDirectives") < num(v, "reportUnusedDisableDirectives")) repm(f, "reportUnusedDisableDirectives", v, hv)
              if (num(hv, "reportUnusedInlineConfigs") < num(v, "reportUnusedInlineConfigs")) repm(f, "reportUnusedInlineConfigs", v, hv)
              if (flag(v, "noInlineConfig") && !flag(hv, "noInlineConfig")) repm(f, "noInlineConfig", v, hv)
            }
            else if (hv != v) repm(f, substr(r, 2), v, hv)
            continue
          }
          if (!(r in hr)) rep(f, r, v, "not an error")
          else if (hr[r] != v) rep(f, r, v, hr[r])
        }
      }
      if (n > 0 && !meta) printf "NOTE %s: the merge-base helper predates the processor, parser and linter-option comparison, so only rules and ignored files were compared\n", C
      else if (n > 0 && !("#parserFn" in seen)) printf "NOTE %s: the merge-base helper predates the function-source, settings and globals comparison, so those were not compared\n", C
      if (bad > 10) printf "WEAKENED %s: ... %d more, %d in all (rule, file and option changes against the merge base)\n", C, bad - 10, bad
      exit bad ? 1 : 0
    }' "$2" "$3"
}

# Fails closed on a new eslint config in a folder that had none at the merge base, since the effective comparison skips it.
eff_new_config() {
  local dir=""
  case "$1" in */*) dir=${1%/*}/ ;; esac
  if gs_test awk -v pre="${dir}eslint.config." 'BEGIN { pre = tolower(pre) } { l = tolower($0) } index(l, pre) == 1 && substr(l, length(pre) + 1) ~ /^[cm]?[jt]s$/ { hit = 1 } END { exit !hit }' "$wd/base.paths"; then return 1; fi
  return 0
}

# Prints the eslint config of folder $1 listed in path file $2; the folder matches exactly, the file name without regard to case, and the first one wins.
eff_pick() {
  D="$1" awk 'BEGIN { d = ENVIRON["D"] } index($0, d) == 1 && tolower(substr($0, length(d) + 1)) ~ /^eslint[.]config[.](mjs|js|cjs)$/ { print; exit }' "$2"
}

# Compares the effective eslint rules and settings of every config the merge base had, per tracked lintable file.
eff_main() {
  local d base_cfg head_cfg
  git show "$mb:scripts/eslint-effective.mjs" > "$wd/eslint-effective.mjs" 2> /dev/null || return 0
  git diff --no-renames --name-only "$mb" HEAD > "$wd/eff.changed" || die "cannot list the files changed since the merge base $mb"
  awk '{ n = split($0, seg, "/"); if (tolower(seg[n]) ~ /^eslint[.]config[.][cm]?ts$/) print }' "$wd/eff.changed" > "$wd/eff.tsc" || die "cannot filter the changed files"
  if [ -s "$wd/eff.tsc" ]; then
    printf 'UNREADABLE %s: a TypeScript eslint config changed and eslint cannot load it here without extra tooling, so its effective rules cannot be compared (fail closed). Fix: use an eslint.config.mjs instead of a TypeScript config.\n' "$(sed -n '1p' "$wd/eff.tsc")"
    unreadable=1
    return 0
  fi
  awk '{ n = split($0, seg, "/"); if (tolower(seg[n]) ~ /^eslint[.]config[.](mjs|js|cjs)$/) print }' "$wd/paths.lst" > "$wd/eff.cfgs" || die "cannot list the eslint configs"
  [ -s "$wd/eff.cfgs" ] || return 0
  awk '{ sub(/[^\/]*$/, ""); print }' "$wd/eff.cfgs" | sort -u > "$wd/eff.dirs" || die "cannot list the eslint config folders"
  eff_keep "$wd/eff.dirs" "$wd/eff.changed" > "$wd/eff.hit" || die "cannot filter the changed files"
  [ -s "$wd/eff.hit" ] || return 0
  while IFS= read -r d; do
    base_cfg=$(eff_pick "$d" "$wd/base.paths") || die "cannot pick the merge base eslint config"
    head_cfg=$(eff_pick "$d" "$wd/head.paths") || die "cannot pick the HEAD eslint config"
    if [ -z "$base_cfg" ] || [ -z "$head_cfg" ]; then continue; fi
    case "${base_cfg##*/}${head_cfg##*/}" in
      *[A-Z]*) printf 'UNREADABLE %s: the eslint config name has upper case letters, so it loads on some file systems and not on others and its effective rules cannot be compared (fail closed). Fix: rename it to a lower case eslint.config.mjs.\n' "$head_cfg"; unreadable=1; continue ;;
    esac
    command -v node > /dev/null 2>&1 || { printf 'UNREADABLE %s: node is not installed, so the effective eslint rules cannot be read (fail closed). Fix: install Node.js and the project dependencies (for example pnpm install), then rerun.\n' "$head_cfg"; unreadable=1; return 0; }
    awk -v d="$d" 'index($0, d) == 1 && $0 ~ /[.](ts|tsx|mts|cts|js|jsx|mjs|cjs)$/ && $0 !~ /(^|\/)node_modules\// { print substr($0, length(d) + 1) }' "$wd/head.paths" > "$wd/eff.list" || die "cannot list the lintable files"
    if ! eff_run "$mb" "$wd/base.paths" "$wd/eff-base" "$d" "$wd/eff.list" "$wd/eff.base.out"; then
      printf 'UNREADABLE %s: the effective eslint rules cannot be read at the merge base: %s (fail closed). Fix: install the project dependencies (for example pnpm install), then rerun.\n' "$head_cfg" "$eff_msg"
      unreadable=1
      continue
    fi
    if ! eff_run HEAD "$wd/head.paths" "$wd/eff-head" "$d" "$wd/eff.list" "$wd/eff.head.out"; then
      printf 'UNREADABLE %s: the effective eslint rules cannot be read at HEAD: %s (fail closed). Fix: make the config load again (restore it from the merge base), then rerun.\n' "$head_cfg" "$eff_msg"
      unreadable=1
      continue
    fi
    eff_compare "$head_cfg" "$wd/eff.base.out" "$wd/eff.head.out"
    case $? in
      0) ;;
      1) weakened=1 ;;
      *) unreadable=1 ;;
    esac
    rm -rf "$wd/eff-base" "$wd/eff-head"
  done < "$wd/eff.dirs"
  return 0
}

# Seeded-file exemptions: .claude/harness.json plus .claude/seeded-paths.txt decide which files scripts/seeded-files.sh exempts from lint and the test budget, and the change author controls both. When the merge base has the manifest, a new entry, a changed hash, a path added to the shipped list or a dropped manifest is WEAKENED (the seedmf kind is not enforced, so the human-applied allow-gate-change label waives it), an entry or list line removed is fine, and an unreadable or duplicated manifest on either side is UNREADABLE. When the merge base has none (adoption), one NOTE counts the files the manifest and list would exempt.
sm_tab=$(printf '\t')
# sm_read <ref> <manifest path> <out file>: writes sorted "path<TAB>hash" lines; returns 1 and sets sm_err when the manifest cannot be read strictly.
sm_read() {
  local ref=$1 mpath=$2 out=$3 n_hash n_path n_ent rc dups
  local -a ps
  sm_err=""
  git show "$ref:$mpath" 2> /dev/null | tr -d '\r' > "$wd/sm.raw"
  ps=("${PIPESTATUS[@]}")
  if [ "${ps[0]}" -ne 0 ] || [ "${ps[1]}" -ne 0 ]; then sm_err="cannot read $mpath at $ref"; return 1; fi
  # CRLF line endings (a checkout with autocrlf) are tolerated: the carriage returns are stripped before every check.
  if command -v node > /dev/null 2>&1; then
    node -e 'JSON.parse(require("fs").readFileSync(process.argv[1], "utf8"))' "$wd/sm.raw" > /dev/null 2>&1 || { sm_err="$mpath at $ref is not valid JSON"; return 1; }
  elif command -v python3 > /dev/null 2>&1; then
    python3 -I -c 'import json,sys; json.load(open(sys.argv[1]))' "$wd/sm.raw" > /dev/null 2>&1 || { sm_err="$mpath at $ref is not valid JSON"; return 1; }
  else
    sm_err="neither node nor python3 is installed, so $mpath at $ref cannot be checked as JSON (the one-line shape check alone does not decide validity)"; return 1
  fi
  sed -n "s/^ *\"\([^\"]*\)\": { \"origin_hash\": \"\([0-9a-f]*\)\", \"path\": \"\([^\"]*\)\" },\{0,1\}\$/\1${sm_tab}\2${sm_tab}\3/p" "$wd/sm.raw" > "$wd/sm.ent" || { sm_err="cannot parse $mpath at $ref"; return 1; }
  n_ent=$(wc -l < "$wd/sm.ent" | tr -d ' ')
  n_hash=$(grep -c 'origin_hash' "$wd/sm.raw"); rc=$?
  if [ "$rc" -gt 1 ] || [ -z "$n_hash" ]; then sm_err="cannot count the entries of $mpath at $ref"; return 1; fi
  n_path=$(grep -c '"path"' "$wd/sm.raw"); rc=$?
  if [ "$rc" -gt 1 ] || [ -z "$n_path" ] || [ -z "$n_ent" ]; then sm_err="cannot count the entries of $mpath at $ref"; return 1; fi
  if [ "$n_hash" -ne "$n_ent" ] || [ "$n_path" -ne "$n_ent" ]; then sm_err="$mpath at $ref holds a seeded_files entry outside the one-line shape"; return 1; fi
  awk -F'\t' '$1 != $3 { bad = 1 } END { exit bad ? 0 : 1 }' "$wd/sm.ent"; rc=$?
  if [ "$rc" -gt 1 ]; then sm_err="cannot compare the keys of $mpath at $ref with their paths (awk failed)"; return 1; fi
  if [ "$rc" -eq 0 ]; then sm_err="$mpath at $ref has an entry whose key differs from its path"; return 1; fi
  dups=$(cut -f3 "$wd/sm.ent" | LC_ALL=C sort | uniq -d) || { sm_err="cannot check $mpath at $ref for duplicate paths"; return 1; }
  if [ -n "$dups" ]; then sm_err="$mpath at $ref lists the same path twice"; return 1; fi
  awk -F'\t' '{ print $3 "\t" $2 }' "$wd/sm.ent" | LC_ALL=C sort > "$out"
  ps=("${PIPESTATUS[@]}")
  if [ "${ps[0]}" -ne 0 ] || [ "${ps[1]}" -ne 0 ]; then sm_err="cannot sort $mpath at $ref"; return 1; fi
  return 0
}
# sm_list <ref> <list path> <out file>: writes the sorted shipped-path list, empty when the file is absent.
sm_list() {
  local ref=$1 lpath=$2 out=$3
  : > "$out"
  if git cat-file -e "$ref:$lpath" 2> /dev/null; then
    git show "$ref:$lpath" 2> /dev/null | tr -d '\r' | LC_ALL=C sort -u > "$out"
    local -a ps=("${PIPESTATUS[@]}")
    [ "${ps[0]}" -eq 0 ] && [ "${ps[1]}" -eq 0 ] && [ "${ps[2]}" -eq 0 ] || return 1
  fi
  return 0
}
seeded_manifest_check() {
  local mode=$1 mpath dir lpath n added_paths
  while IFS= read -r mpath; do
    [ -n "$mpath" ] || continue
    dir=${mpath%harness.json}
    lpath=${dir}seeded-paths.txt
    if head_has "$mpath"; then
      if ! sm_read HEAD "$mpath" "$wd/sm.head"; then printf 'UNREADABLE %s: %s (fail closed)\n' "$mpath" "$sm_err"; unreadable=1; continue; fi
      sm_list HEAD "$lpath" "$wd/sm.headlist" || { printf 'UNREADABLE %s: cannot read it at HEAD (fail closed)\n' "$lpath"; unreadable=1; continue; }
    else
      : > "$wd/sm.head"; : > "$wd/sm.headlist"
    fi
    if [ "$mode" = adopt ]; then
      n=$(cut -f1 "$wd/sm.head" | LC_ALL=C sort | comm -12 - "$wd/sm.headlist" | wc -l | tr -d ' ')
      if [ "$n" -gt 0 ]; then printf 'NOTE %s: adoption, no merge-base manifest to compare; %s files are exempt from lint and the test budget while their hash matches\n' "$mpath" "$n"; fi
      continue
    fi
    if base_has "$mpath" && ! head_has "$mpath"; then
      printf 'WEAKENED %s: file was present at the merge base, now removed; the seeded-file exemptions it held are no longer recorded here\n' "$mpath"
      weakened=1
      continue
    fi
    if ! base_has "$mpath"; then
      # A merge base that already has the harness but no manifest cannot vouch for one added now: the author could list their own files and exempt them from lint and the test budget unseen.
      if base_has "${dir}gates.txt"; then
        printf 'WEAKENED %s: the merge base has %sgates.txt but no manifest; a manifest added in this change is not compared with anything. A project upgrading to its first manifest needs the human allow-gate-change step\n' "$mpath" "$dir"
        weakened=1
        continue
      fi
      if [ -s "$wd/sm.head" ]; then
        n=$(cut -f1 "$wd/sm.head" | LC_ALL=C sort | comm -12 - "$wd/sm.headlist" | wc -l | tr -d ' ')
        if [ "$n" -gt 0 ]; then printf 'NOTE %s: the merge base has no manifest; %s files are exempt from lint and the test budget while their hash matches\n' "$mpath" "$n"; fi
      fi
      continue
    fi
    if ! sm_read "$mb" "$mpath" "$wd/sm.base"; then printf 'UNREADABLE %s: %s (fail closed)\n' "$mpath" "$sm_err"; unreadable=1; continue; fi
    sm_list "$mb" "$lpath" "$wd/sm.baselist" || { printf 'UNREADABLE %s: cannot read it at the merge base (fail closed)\n' "$lpath"; unreadable=1; continue; }
    awk -F'\t' -v M="$mpath" 'NR == FNR { b[$1] = $2; next } !($1 in b) { printf "WEAKENED %s: new seeded-file entry %s; an entry the project adds exempts that file from lint and the test budget\n", M, $1; bad = 1; next } b[$1] != $2 { printf "WEAKENED %s: origin_hash of %s changed since the merge base; it stays exempt only while its bytes match the shipped hash\n", M, $1; bad = 1 } END { exit bad ? 3 : 0 }' "$wd/sm.base" "$wd/sm.head" || weakened=1
    added_paths=$(comm -13 "$wd/sm.baselist" "$wd/sm.headlist")
    if [ -n "$added_paths" ]; then
      printf 'WEAKENED %s: the shipped-path list gained a path (%s)\n' "$lpath" "${added_paths%%$'\n'*}"
      weakened=1
    fi
  done < <(grep -E '(^|/)[.]claude/harness[.]json$' "$wd/paths.lst" || true)
}

if [ -n "$list_mode" ]; then
  guard_scan "$list_ref" || die "--list-guarded: cannot list or read the tracked files of $list_ref"
  [ -s "$wd/tracked.lst" ] || die "--list-guarded: cannot list the tracked files of $list_ref"
  classify < "$wd/tracked.lst"
  exit 0
fi

# Prints the mode of a tracked path at HEAD, empty when the path is not tracked there.
fp_mode() { awk -F'\t' -v p="$1" '$2 == p { split($1, a, " "); print a[1]; exit }' "$wd/fp.tree"; }

# Prints the sha256 of the file $1.
fp_sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }

# Class of a seeded manifest entry at a first push, by its path inside the harness folder. This is the one table: a path that no row names is pinned to its manifest hash, so a new seeded file fails closed until it is classed here.
#   text: project text the ratchet never reads; it must stay tracked and not blank.
#   struct: lefthook.yml and the CI files; they may gain jobs and hooks but must still run every gate .claude/gates.txt lists.
#   gatetime, dependabot: read by the same facts.awk reader as at a merge base and held to the seeded value.
#   append: lines may only be added at the end; judged against the first commit.
#   pinned: gate scripts, hooks, settings, scanner config, lists and every other file, equal to the manifest hash.
fp_class() {
  case "$1" in
    AGENTS.md | CLAUDE.md | docs/* | .claude/skills/* | .claude/agents/* | .claude/review-checklist.txt | .claude/review-checklist-stack.txt) echo text ;;
    lefthook.yml | .github/workflows/ci.yml | azure-pipelines.yml | azure-pipelines/templatecentral-gates.yml) echo struct ;;
    .claude/gate-budget.conf) echo gatetime ;;
    .github/dependabot.yml) echo dependabot ;;
    .claude/comment-hygiene-patterns.txt) echo append ;;
    *) echo pinned ;;
  esac
}

# The facts the seeded configs of each stack yield, per config kind (generated: scripts/seeded-facts.sh). A first push has no base commit to read the seeded configs from, so a project-owned config is compared with these, by the same compare.awk the merge-base path uses.
# BEGIN seeded-facts (generated by scripts/seeded-facts.sh --write; do not edit by hand)
fp_seeded() {
  case "$1" in
    fastapi)
      cat <<'SEEDED_FACTS'
pyproject	set	extend-exclude	scripts/check-comments.py
pyproject	set	extend-exclude	scripts/check-exclude-reasons.py
pyproject	set	extend-exclude	scripts/duplicate_tests_py.py
pyproject	set	extend-exclude	scripts/py-env.py
pyproject	cfg	tool.ruff|force-exclude	true
pyproject	req	select	E4
pyproject	req	select	E7
pyproject	req	select	E9
pyproject	req	select	F
pyproject	req	select	I
pyproject	req	select	S
pyproject	req	select	B
pyproject	req	select	FAST
pyproject	req	select	SIM
pyproject	req	select	C4
pyproject	req	select	RET
pyproject	req	select	PT
pyproject	req	select	PIE
pyproject	req	select	UP
pyproject	req	select	ERA
pyproject	req	select	PGH003
pyproject	req	select	PGH004
pyproject	req	select	RUF100
pyproject	req	select	TD005
pyproject	req	select	C901
pyproject	req	select	PLR0911
pyproject	req	select	PLR0912
pyproject	req	select	PLR0913
pyproject	req	select	PLR0915
pyproject	req	select	ARG
pyproject	req	select	PLW0602
pyproject	req	select	PLW0603
pyproject	req	select	PLW2901
pyproject	req	select	PLR1714
pyproject	req	select	PLR5501
pyproject	req	select	N801
pyproject	req	select	N802
pyproject	req	select	N806
pyproject	req	select	N999
pyproject	req	select	TID251
pyproject	req	select	TID252
pyproject	cfg	tool.ruff.lint.flake8-tidy-imports|ban-relative-imports	"all"
pyproject	max	ruff-max-complexity	15
pyproject	max	ruff-pylint-max-args	7
pyproject	set	per-file-ignores:test/**/*.py	S101
pyproject	set	per-file-ignores:test/**/*.py	S105
pyproject	cfg	tool.pytest.ini_options|asyncio_mode	"auto"
pyproject	cfg	tool.pytest.ini_options|addopts	["--import-mode=importlib"]
pyproject	min	coverage-fail_under	80
pyproject	cfg	tool.importlinter|root_packages	["api", "logic", "models", "core", "utils", "constants"]
pyproject	cfg	[[tool.importlinter.contracts#1]]	
pyproject	cfg	tool.importlinter.contracts#1|name	"Layer rule (docs/architecture.md): a layer imports only the layers below it"
pyproject	cfg	tool.importlinter.contracts#1|type	"layers"
pyproject	cfg	tool.importlinter.contracts#1|layers	["api", "logic", "models", "core", "utils", "constants"]
pyproject	min	pytest-cov-fail-under	80
pyright	min	pyright-mode	3
pyright	flag	typeCheckingMode	1
jscpd	max	duplication-threshold	3
jscpd	max	jscpd-minTokens	50
jscpd	max	jscpd-minLines	5
jscpd	req	path	src
jscpd	set	ignore	.venv/**
SEEDED_FACTS
      ;;
    nestjs)
      cat <<'SEEDED_FACTS'
eslint	sev	reportUnusedDisableDirectives	2
eslint	sev	reportUnusedInlineConfigs	2
eslint	sev	@typescript-eslint/no-explicit-any	2
eslint	sev	@typescript-eslint/no-unsafe-argument	1
eslint	set	rule-below-error	@typescript-eslint/no-unsafe-argument
eslint	sev	@typescript-eslint/no-unsafe-call	0
eslint	set	rule-below-error	@typescript-eslint/no-unsafe-call
eslint	sev	@typescript-eslint/no-unused-vars	2
eslint	sev	no-inline-comments	2
eslint	sev	sonarjs/no-commented-code	2
eslint	sev	sonarjs/cognitive-complexity	2
eslint	max	sonarjs/cognitive-complexity.limit	15
eslint	sev	no-warning-comments	2
eslint	sev	sonarjs/todo-tag	1
eslint	set	rule-below-error	sonarjs/todo-tag
eslint	sev	sonarjs/fixme-tag	1
eslint	set	rule-below-error	sonarjs/fixme-tag
eslint	sev	@eslint-community/eslint-comments/require-description	2
eslint	sev	@eslint-community/eslint-comments/disable-enable-pair	2
eslint	sev	@typescript-eslint/naming-convention#files:['**/*.ts']	2
eslint	sev	@typescript-eslint/naming-convention#files:['**/*.ts']	2
eslint	sev	sonarjs/no-hardcoded-secrets#files:['test/**/*.{spec,test}.ts','src/**/*.spec.ts','test/**/*.e2e-spec.ts']	0
eslint	set	rule-below-error	sonarjs/no-hardcoded-secrets#files:['test/**/*.{spec,test}.ts','src/**/*.spec.ts','test/**/*.e2e-spec.ts']
eslint	sev	sonarjs/no-clear-text-protocols#files:['test/**/*.{spec,test}.ts','src/**/*.spec.ts','test/**/*.e2e-spec.ts']	0
eslint	set	rule-below-error	sonarjs/no-clear-text-protocols#files:['test/**/*.{spec,test}.ts','src/**/*.spec.ts','test/**/*.e2e-spec.ts']
eslint	sev	no-restricted-syntax#files:['src/**/*.{mts,cts,tsx,jsx,mjs,cjs,js}','test/**/*.{mts,cts,tsx,jsx,mjs,cjs,js}']	2
eslint	req	preset	sonarjs.configs.recommended.plugins.sonarjs
eslint	req	preset	eslint.configs.recommended
eslint	req	preset	tseslint.configs.recommendedTypeChecked
eslint	req	preset	eslintComments.recommended
eslint	req	preset	sonarjs.configs.recommended
eslint	req	preset	sonarjs.configs.recommended.rules
eslint	req	preset	tseslint.configs.disableTypeChecked
eslint	req	local-import	./layers.config.mjs
eslint	set	local-import	./layers.config.mjs
eslint	set	ignores	eslint.config.mjs
eslint	set	ignores	vitest.config.mts
eslint	set	ignores	vitest.config.e2e.mts
eslint	set	ignores	coverage/**
eslint	set	ignores	.claude/**
eslint	set	ignores	scripts/{check-comments,check-exclude-reasons,duplicate-tests-ts,eslint-effective,export-openapi}.mjs
eslint	max	eslint-disable-comments	0
eslint	req	entry	eslint.configs.recommended
eslint	req	entry	...tseslint.configs.recommendedTypeChecked
eslint	req	entry	eslintPluginPrettierRecommended
eslint	req	entry	eslintComments.recommended
eslint	req	entry	...layers
eslint	min	eslint-config-objects	9
eslint	sev	depth	0
eslint	sev	no-restricted-imports#files:[`${unit}/${'*/'.repeat(d)}${d===MAX_DEPTH?'**/':''}*.ts`]	2
eslint	sev	no-restricted-syntax#files:[`${unit}/${'*/'.repeat(d)}${d===MAX_DEPTH?'**/':''}*.ts`]	2
eslint	max	eslint-disable-comments	0
eslint	req	entry	layerBlocks
eslint	min	eslint-config-objects	0
pkgjson	scr	build	
pkgjson	wl	build	nest build
pkgjson	scr	start	
pkgjson	scr	start:dev	
pkgjson	scr	start:prod	
pkgjson	scr	format	
pkgjson	wl	format	prettier --write src/**/*.ts test/**/*.ts
pkgjson	scr	lint	
pkgjson	wl	lint	eslint {src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js} --fix
pkgjson	scr	typecheck	
pkgjson	wl	typecheck	tsc --noEmit --incremental
pkgjson	scr	check	
pkgjson	wl	check	prettier --check src/**/*.ts test/**/*.ts && bash scripts/gate-baselined.sh lint -- eslint {src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js} && bash scripts/gate-baselined.sh types -- tsc --noEmit
pkgjson	scr	test	
pkgjson	wl	test	vitest --run
pkgjson	scr	test:watch	
pkgjson	wl	test:watch	vitest
pkgjson	req	coverage-flag	test:cov
pkgjson	scr	test:cov	
pkgjson	wl	test:cov	vitest --run --coverage
pkgjson	set	script-flag	test:e2e: --config vitest.config.e2e.mts
pkgjson	scr	test:e2e	
pkgjson	wl	test:e2e	vitest --run --config vitest.config.e2e.mts
pkgjson	req	coverage-flag	test:ci
pkgjson	scr	test:ci	
pkgjson	wl	test:ci	vitest --run --coverage
pkgjson	scr	prepare	
pkgjson	wl	prepare	lefthook install || true
pnpmws	min	minimumReleaseAge	10080
tsconfig	cfg	extends	"./tsconfig.json"
tsconfig	set	exclude	node_modules
tsconfig	set	exclude	test
tsconfig	set	exclude	dist
tsconfig	set	exclude	**/*spec.ts
tsconfig	flag	strict	1
tsconfig	flag	noUncheckedIndexedAccess	1
tsconfig	flag	noImplicitOverride	1
tsconfig	flag	exactOptionalPropertyTypes	1
tsconfig	flag	strictPropertyInitialization	0
tsconfig	req	include	src/**/*
tsconfig	req	include	test/**/*
tsconfig	req	include	src/common/types/**/*.d.ts
vitest	req	include	test/**/*.e2e-spec.ts
vitest	req	include	src/**/*.ts
vitest	set	exclude	**/*.{test,spec}.ts
vitest	set	exclude	**/*.d.ts
vitest	min	coverage-lines	80
vitest	min	coverage-lines	80
vitest	set	exclude	**/*.{test,spec}.ts
vitest	set	exclude	**/*.d.ts
vitest	req	include	test/**/*.{spec,test,e2e-spec}.ts
vitest	req	include	src/**/*.spec.ts
vitest	req	include	src/**/*.ts
jscpd	max	duplication-threshold	3
jscpd	max	jscpd-minTokens	50
jscpd	max	jscpd-minLines	5
jscpd	req	path	src
jscpd	set	ignore	**/*.{test,spec}.{ts,tsx}
jscpd	set	ignore	**/*.d.ts
jscpd	set	ignore	dist/**
jscpd	set	ignore	.next/**
jscpd	set	ignore	coverage/**
SEEDED_FACTS
      ;;
    nextjs)
      cat <<'SEEDED_FACTS'
eslint	sev	reportUnusedDisableDirectives	2
eslint	sev	reportUnusedInlineConfigs	2
eslint	sev	@typescript-eslint/no-unused-vars	2
eslint	sev	no-inline-comments	2
eslint	sev	sonarjs/no-commented-code	2
eslint	sev	sonarjs/cognitive-complexity	2
eslint	max	sonarjs/cognitive-complexity.limit	15
eslint	sev	no-warning-comments	2
eslint	sev	sonarjs/todo-tag	1
eslint	set	rule-below-error	sonarjs/todo-tag
eslint	sev	no-empty	2
eslint	sev	no-debugger	2
eslint	sev	@typescript-eslint/no-unused-expressions	2
eslint	sev	sonarjs/fixme-tag	1
eslint	set	rule-below-error	sonarjs/fixme-tag
eslint	sev	@eslint-community/eslint-comments/require-description	2
eslint	sev	@eslint-community/eslint-comments/disable-enable-pair	2
eslint	sev	@typescript-eslint/naming-convention#files:['**/*.{ts,tsx}']	2
eslint	sev	no-restricted-exports#files:['src/**/*.{ts,tsx}']	2
eslint	sev	sonarjs/prefer-read-only-props#files:['src/components/ui/**/*.{ts,tsx}']	0
eslint	set	rule-below-error	sonarjs/prefer-read-only-props#files:['src/components/ui/**/*.{ts,tsx}']
eslint	sev	sonarjs/no-hardcoded-secrets#files:['test/**/*.{test,spec}.{ts,tsx}','src/**/*.test.{ts,tsx}']	0
eslint	set	rule-below-error	sonarjs/no-hardcoded-secrets#files:['test/**/*.{test,spec}.{ts,tsx}','src/**/*.test.{ts,tsx}']
eslint	sev	sonarjs/no-clear-text-protocols#files:['test/**/*.{test,spec}.{ts,tsx}','src/**/*.test.{ts,tsx}']	0
eslint	set	rule-below-error	sonarjs/no-clear-text-protocols#files:['test/**/*.{test,spec}.{ts,tsx}','src/**/*.test.{ts,tsx}']
eslint	sev	no-restricted-syntax#files:['src/**/*.{mts,cts,jsx,mjs,cjs,js}','test/**/*.{mts,cts,jsx,mjs,cjs,js}']	2
eslint	req	preset	sonarjs.configs.recommended.plugins.sonarjs
eslint	req	preset	eslintComments.recommended
eslint	req	preset	flatConfigs.recommended
eslint	req	preset	noUnsanitized.configs.recommended
eslint	req	preset	sonarjs.configs.recommended
eslint	req	preset	sonarjs.configs.recommended.rules
eslint	req	local-import	./layers.config.mjs
eslint	set	local-import	./layers.config.mjs
eslint	set	ignores	src/app/**/{page,layout,loading,error,global-error,not-found,template,default}.tsx
eslint	set	ignores	coverage/**
eslint	set	ignores	.claude/**
eslint	set	ignores	scripts/{check-comments,check-exclude-reasons,duplicate-tests-ts,eslint-effective,check-route-logging}.mjs
eslint	max	eslint-disable-comments	0
eslint	req	entry	...coreWebVitals
eslint	req	entry	...typescript
eslint	req	entry	eslintComments.recommended
eslint	req	entry	...layers
eslint	req	entry	noUnsanitized.configs.recommended
eslint	min	eslint-config-objects	9
eslint	sev	depth	0
eslint	sev	no-restricted-imports#files:[`${unit}/${'*/'.repeat(d)}${d===MAX_DEPTH?'**/':''}*.{ts,tsx}`]	2
eslint	sev	no-restricted-syntax#files:[`${unit}/${'*/'.repeat(d)}${d===MAX_DEPTH?'**/':''}*.{ts,tsx}`]	2
eslint	max	eslint-disable-comments	0
eslint	req	entry	layerBlocks
eslint	min	eslint-config-objects	0
pkgjson	scr	dev	
pkgjson	scr	build	
pkgjson	wl	build	next build
pkgjson	scr	start	
pkgjson	scr	lint	
pkgjson	wl	lint	eslint . --cache
pkgjson	scr	format	
pkgjson	wl	format	prettier --write .
pkgjson	scr	format:check	
pkgjson	wl	format:check	prettier --check .
pkgjson	scr	typecheck	
pkgjson	wl	typecheck	tsc --noEmit --incremental
pkgjson	scr	check:logging	
pkgjson	wl	check:logging	node scripts/check-route-logging.mjs
pkgjson	scr	check	
pkgjson	wl	check	prettier --check . && bash scripts/gate-baselined.sh lint -- eslint . && bash scripts/gate-baselined.sh types -- tsc --noEmit && node scripts/check-route-logging.mjs
pkgjson	scr	test	
pkgjson	wl	test	vitest run
pkgjson	req	coverage-flag	test:ci
pkgjson	scr	test:ci	
pkgjson	wl	test:ci	vitest run --coverage
pkgjson	scr	prepare	
pkgjson	wl	prepare	lefthook install || true
pnpmws	min	minimumReleaseAge	10080
pnpmws	set	allowBuilds	sharp
pnpmws	set	allowBuilds	unrs-resolver
tsconfig	flag	strict	1
tsconfig	flag	noUncheckedIndexedAccess	1
tsconfig	flag	noImplicitOverride	1
tsconfig	req	include	next-env.d.ts
tsconfig	req	include	**/*.ts
tsconfig	req	include	**/*.tsx
tsconfig	req	include	.next/types/**/*.ts
tsconfig	req	include	.next/dev/types/**/*.ts
tsconfig	set	exclude	node_modules
vitest	req	include	src/**/*.ts
vitest	req	include	src/**/*.tsx
vitest	set	exclude	**/*.{test,spec}.{ts,tsx}
vitest	set	exclude	**/*.d.ts
vitest	set	exclude	src/components/ui/**
vitest	min	coverage-lines	80
vitest	min	coverage-lines	80
vitest	set	exclude	**/*.{test,spec}.{ts,tsx}
vitest	set	exclude	**/*.d.ts
vitest	set	exclude	src/components/ui/**
vitest	req	include	test/**/*.{test,spec}.{ts,tsx}
vitest	req	include	src/**/*.test.{ts,tsx}
vitest	req	include	src/**/*.ts
vitest	req	include	src/**/*.tsx
jscpd	max	duplication-threshold	3
jscpd	max	jscpd-minTokens	50
jscpd	max	jscpd-minLines	5
jscpd	req	path	src
jscpd	set	ignore	**/*.{test,spec}.{ts,tsx}
jscpd	set	ignore	**/*.d.ts
jscpd	set	ignore	dist/**
jscpd	set	ignore	.next/**
jscpd	set	ignore	coverage/**
SEEDED_FACTS
      ;;
    vite-react)
      cat <<'SEEDED_FACTS'
eslint	sev	reportUnusedDisableDirectives	2
eslint	sev	reportUnusedInlineConfigs	2
eslint	sev	@typescript-eslint/no-unused-vars#files:['**/*.{ts,tsx}']	2
eslint	sev	no-inline-comments#files:['**/*.{ts,tsx}']	2
eslint	sev	sonarjs/no-commented-code#files:['**/*.{ts,tsx}']	2
eslint	sev	sonarjs/cognitive-complexity#files:['**/*.{ts,tsx}']	2
eslint	max	sonarjs/cognitive-complexity.limit#files:['**/*.{ts,tsx}']	15
eslint	sev	no-warning-comments#files:['**/*.{ts,tsx}']	2
eslint	sev	sonarjs/todo-tag#files:['**/*.{ts,tsx}']	1
eslint	set	rule-below-error	sonarjs/todo-tag#files:['**/*.{ts,tsx}']
eslint	sev	sonarjs/fixme-tag#files:['**/*.{ts,tsx}']	1
eslint	set	rule-below-error	sonarjs/fixme-tag#files:['**/*.{ts,tsx}']
eslint	sev	@eslint-community/eslint-comments/require-description#files:['**/*.{ts,tsx}']	2
eslint	sev	@eslint-community/eslint-comments/disable-enable-pair#files:['**/*.{ts,tsx}']	2
eslint	sev	@typescript-eslint/naming-convention#files:['**/*.{ts,tsx}']	2
eslint	sev	no-restricted-exports#files:['src/**/*.{ts,tsx}']	2
eslint	sev	sonarjs/prefer-read-only-props#files:['src/components/ui/**/*.tsx']	0
eslint	set	rule-below-error	sonarjs/prefer-read-only-props#files:['src/components/ui/**/*.tsx']
eslint	sev	jsx-a11y/click-events-have-key-events#files:['src/components/ui/**/*.tsx']	0
eslint	set	rule-below-error	jsx-a11y/click-events-have-key-events#files:['src/components/ui/**/*.tsx']
eslint	sev	jsx-a11y/no-noninteractive-element-interactions#files:['src/components/ui/**/*.tsx']	0
eslint	set	rule-below-error	jsx-a11y/no-noninteractive-element-interactions#files:['src/components/ui/**/*.tsx']
eslint	sev	sonarjs/no-hardcoded-secrets#files:['src/**/*.{test,spec}.{ts,tsx}']	0
eslint	set	rule-below-error	sonarjs/no-hardcoded-secrets#files:['src/**/*.{test,spec}.{ts,tsx}']
eslint	sev	sonarjs/no-clear-text-protocols#files:['src/**/*.{test,spec}.{ts,tsx}']	0
eslint	set	rule-below-error	sonarjs/no-clear-text-protocols#files:['src/**/*.{test,spec}.{ts,tsx}']
eslint	sev	no-restricted-syntax#files:['src/**/*.{mts,cts,jsx,mjs,cjs,js}','test/**/*.{mts,cts,jsx,mjs,cjs,js}']	2
eslint	req	preset	sonarjs.configs.recommended.plugins.sonarjs
eslint	req	preset	eslintComments.recommended
eslint	req	preset	noUnsanitized.configs.recommended
eslint	req	preset	js.configs.recommended
eslint	req	preset	tseslint.configs.recommended
eslint	req	preset	sonarjs.configs.recommended.plugins
eslint	req	preset	reactHooks.configs.recommended.rules
eslint	req	preset	flatConfigs.recommended
eslint	req	preset	sonarjs.configs.recommended.rules
eslint	req	local-import	./layers.config.mjs
eslint	set	local-import	./layers.config.mjs
eslint	set	ignores	dist
eslint	set	ignores	coverage/**
eslint	set	ignores	.claude/**
eslint	set	ignores	scripts/{check-comments,check-exclude-reasons,duplicate-tests-ts,eslint-effective}.mjs
eslint	max	eslint-disable-comments	0
eslint	req	entry	eslintComments.recommended
eslint	req	entry	...layers
eslint	req	entry	noUnsanitized.configs.recommended
eslint	min	eslint-config-objects	8
eslint	sev	depth	0
eslint	sev	no-restricted-imports#files:[`${unit}/${'*/'.repeat(d)}${d===MAX_DEPTH?'**/':''}*.{ts,tsx}`]	2
eslint	sev	no-restricted-syntax#files:[`${unit}/${'*/'.repeat(d)}${d===MAX_DEPTH?'**/':''}*.{ts,tsx}`]	2
eslint	max	eslint-disable-comments	0
eslint	req	entry	layerBlocks
eslint	min	eslint-config-objects	0
pkgjson	scr	dev	
pkgjson	scr	build	
pkgjson	wl	build	tsc -b && vite build
pkgjson	scr	preview	
pkgjson	scr	test	
pkgjson	wl	test	vitest --run
pkgjson	scr	test:watch	
pkgjson	wl	test:watch	vitest
pkgjson	req	coverage-flag	test:ci
pkgjson	scr	test:ci	
pkgjson	wl	test:ci	vitest --run --coverage
pkgjson	scr	typecheck	
pkgjson	wl	typecheck	tsc --noEmit --incremental
pkgjson	scr	lint	
pkgjson	wl	lint	eslint . --cache
pkgjson	scr	format	
pkgjson	wl	format	prettier --write .
pkgjson	scr	format:check	
pkgjson	wl	format:check	prettier --check .
pkgjson	scr	check	
pkgjson	wl	check	prettier --check . && bash scripts/gate-baselined.sh lint -- eslint . && bash scripts/gate-baselined.sh types -- tsc --noEmit
pkgjson	scr	prepare	
pkgjson	wl	prepare	lefthook install || true
pnpmws	min	minimumReleaseAge	10080
tsconfig	flag	strict	1
tsconfig	flag	noUnusedLocals	1
tsconfig	flag	noUnusedParameters	1
tsconfig	flag	noFallthroughCasesInSwitch	1
tsconfig	flag	noUncheckedIndexedAccess	1
tsconfig	flag	noImplicitOverride	1
tsconfig	req	include	src
tsconfig	req	include	vite-env.d.ts
tsconfig	req	include	vite.config.ts
vitest	req	include	src/**/*.{ts,tsx}
vitest	set	exclude	**/*.{test,spec}.{ts,tsx}
vitest	set	exclude	src/test/**
vitest	set	exclude	**/*.d.ts
vitest	set	exclude	src/components/ui/**
vitest	min	coverage-lines	80
vitest	min	coverage-lines	80
vitest	set	exclude	**/*.{test,spec}.{ts,tsx}
vitest	set	exclude	src/test/**
vitest	set	exclude	**/*.d.ts
vitest	set	exclude	src/components/ui/**
vitest	req	include	src/**/*.{test,spec}.{ts,tsx}
vitest	req	include	src/**/*.{ts,tsx}
jscpd	max	duplication-threshold	3
jscpd	max	jscpd-minTokens	50
jscpd	max	jscpd-minLines	5
jscpd	req	path	src
jscpd	set	ignore	**/*.{test,spec}.{ts,tsx}
jscpd	set	ignore	**/*.d.ts
jscpd	set	ignore	dist/**
jscpd	set	ignore	.next/**
jscpd	set	ignore	coverage/**
SEEDED_FACTS
      ;;
  esac
}
# fp_pinned <stack> <host>: the lines of the seeded lefthook.yml (lh), CI file (gh) or Azure files (az) a first push must still hold, the run, script and bash steps and the hook names, in the stack order of the files.
fp_pinned() {
  case "$1/$2" in
    fastapi/lh)
      cat <<'SEEDED_PINS'
pre-commit:
commands:
format-lint:
run: '[ -f .venv/bin/activate ] && . .venv/bin/activate; bash scripts/gate-baselined.sh lint -- bash scripts/seeded-files.sh run ruff check --fix -- {staged_files} && bash scripts/seeded-files.sh run ruff format -- {staged_files}'
typecheck:
run: '[ -f .venv/bin/activate ] && . .venv/bin/activate; bash scripts/gate-baselined.sh types -- python -I -m pyright src/'
secret-scan:
run: if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged --redact --no-banner -v; fi
scanner-present:
run: bash scripts/check-secret-scanner.sh
docs-check:
run: bash scripts/check-docs.sh {staged_files}
env-example:
run: bash scripts/check-env-example.sh
workflow-lint:
run: bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh
dockerfile-lint:
run: bash scripts/gate-baselined.sh dockerfile -- bash scripts/check-dockerfile.sh
supply-chain:
run: bash scripts/check-supply-chain.sh
comment-hygiene:
run: |\npatterns=".claude/comment-hygiene-patterns.txt"\n[ -f "$patterns" ] || exit 0\nnl=$(printf '\nx'); nl=${nl%x}\nflagged=""\nstaged=$(mktemp)\ngit diff --cached --name-only -z | tr '\0' '\n' > "$staged"\nwhile IFS= read -r f <&3; do\ncase "$f" in *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.py) ;; *) continue ;; esac\n[ -f "$f" ] || continue\nblock_len=0\nprev_lineno=0\ncandidates=$(mktemp)\ngrep -nE '^[[:space:]]*(#|//|\*|"""|/\*\*?)' "$f" > "$candidates" || true\nwhile IFS= read -r cline; do\nlineno="${cline%%:*}"\ncontent="${cline#*:}"\nif [ "$prev_lineno" -ne 0 ] && [ "$lineno" -ne $((prev_lineno + 1)) ]; then\n[ "$block_len" -gt 5 ] && flagged="$flagged$nl  - $f: oversized comment block ($block_len lines)"\nblock_len=0\nfi\nstripped=$(printf '%s' "$content" | sed -E 's@^[[:space:]]*(#|//|\*|"""|/\*\*?)[[:space:]]?@@')\nif [ -n "$stripped" ] && printf '%s' "$stripped" | grep -qEf "$patterns"; then\nflagged="$flagged$nl  - $f: $stripped"\nfi\nif printf '%s' "$content" | grep -qE '^[[:space:]]*(#|//)'; then\nblock_len=$((block_len + 1))\nelse\n[ "$block_len" -gt 5 ] && flagged="$flagged$nl  - $f: oversized comment block ($block_len lines)"\nblock_len=0\nfi\nprev_lineno="$lineno"\ndone < "$candidates"\nrm -f "$candidates"\n[ "$block_len" -gt 5 ] && flagged="$flagged$nl  - $f: oversized comment block ($block_len lines, end of file)"\ndone 3< "$staged"\nrm -f "$staged"\nif [ -n "$flagged" ]; then\necho "⚠ comment hygiene (commit still proceeds):"\nprintf '%s\n' "$flagged"\nfi\nexit 0
commit-msg:
commands:
conventional:
run: bash .lefthook/commit-msg.sh {1}
pre-push:
commands:
harness-integrity:
run: bash .claude/verify-harness.sh
docs-check:
run: bash scripts/check-docs.sh
test-budget:
run: bash scripts/test-budget.sh
gate-ratchet:
run: bash scripts/gate-ratchet.sh auto
workarounds:
run: bash scripts/check-workarounds.sh
review-record:
run: bash scripts/check-review-record.sh
licences:
run: bash scripts/check-licences.sh
sbom:
run: bash scripts/generate-sbom.sh
duplicate-tests:
run: bash scripts/check-duplicate-tests.sh
exclude-reasons:
run: bash scripts/check-exclude-reasons.sh
comment-shape:
run: bash scripts/check-comments.sh
mutation:
run: bash scripts/check-mutation-diff.sh
importlinter:
run: bash scripts/check-import-layers.sh
contract:
run: bash scripts/check-contract.sh
change-size:
run: bash scripts/check-change-size.sh
bundle-size:
run: bash scripts/check-bundle-size.sh
verify:
run: '[ -f .venv/bin/activate ] && . .venv/bin/activate; bash scripts/gate-baselined.sh lint -- ruff check src/ test/ && bash scripts/gate-baselined.sh types -- python -I -m pyright src/ && python -m pytest test/ --cov=src -q'
SEEDED_PINS
      ;;
    nestjs/lh | nextjs/lh | vite-react/lh)
      cat <<'SEEDED_PINS'
pre-commit:
commands:
format-lint:
run: bash scripts/gate-baselined.sh lint -- bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored -- {staged_files} && bash scripts/seeded-files.sh run pnpm exec prettier --write -- {staged_files}
typecheck:
run: bash scripts/gate-baselined.sh types -- pnpm exec tsc --noEmit --incremental
lockfile:
run: pnpm install --frozen-lockfile
secret-scan:
run: if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged --redact --no-banner -v; fi
scanner-present:
run: bash scripts/check-secret-scanner.sh
docs-check:
run: bash scripts/check-docs.sh {staged_files}
env-example:
run: bash scripts/check-env-example.sh
workflow-lint:
run: bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh
dockerfile-lint:
run: bash scripts/gate-baselined.sh dockerfile -- bash scripts/check-dockerfile.sh
supply-chain:
run: bash scripts/check-supply-chain.sh
comment-hygiene:
run: |\npatterns=".claude/comment-hygiene-patterns.txt"\n[ -f "$patterns" ] || exit 0\nnl=$(printf '\nx'); nl=${nl%x}\nflagged=""\nstaged=$(mktemp)\ngit diff --cached --name-only -z | tr '\0' '\n' > "$staged"\nwhile IFS= read -r f <&3; do\ncase "$f" in *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.py) ;; *) continue ;; esac\n[ -f "$f" ] || continue\nblock_len=0\nprev_lineno=0\ncandidates=$(mktemp)\ngrep -nE '^[[:space:]]*(#|//|\*|"""|/\*\*?)' "$f" > "$candidates" || true\nwhile IFS= read -r cline; do\nlineno="${cline%%:*}"\ncontent="${cline#*:}"\nif [ "$prev_lineno" -ne 0 ] && [ "$lineno" -ne $((prev_lineno + 1)) ]; then\n[ "$block_len" -gt 5 ] && flagged="$flagged$nl  - $f: oversized comment block ($block_len lines)"\nblock_len=0\nfi\nstripped=$(printf '%s' "$content" | sed -E 's@^[[:space:]]*(#|//|\*|"""|/\*\*?)[[:space:]]?@@')\nif [ -n "$stripped" ] && printf '%s' "$stripped" | grep -qEf "$patterns"; then\nflagged="$flagged$nl  - $f: $stripped"\nfi\nif printf '%s' "$content" | grep -qE '^[[:space:]]*(#|//)'; then\nblock_len=$((block_len + 1))\nelse\n[ "$block_len" -gt 5 ] && flagged="$flagged$nl  - $f: oversized comment block ($block_len lines)"\nblock_len=0\nfi\nprev_lineno="$lineno"\ndone < "$candidates"\nrm -f "$candidates"\n[ "$block_len" -gt 5 ] && flagged="$flagged$nl  - $f: oversized comment block ($block_len lines, end of file)"\ndone 3< "$staged"\nrm -f "$staged"\nif [ -n "$flagged" ]; then\necho "⚠ comment hygiene (commit still proceeds):"\nprintf '%s\n' "$flagged"\nfi\nexit 0
commit-msg:
commands:
conventional:
run: bash .lefthook/commit-msg.sh {1}
pre-push:
commands:
harness-integrity:
run: bash .claude/verify-harness.sh
docs-check:
run: bash scripts/check-docs.sh
test-budget:
run: bash scripts/test-budget.sh
gate-ratchet:
run: bash scripts/gate-ratchet.sh auto
workarounds:
run: bash scripts/check-workarounds.sh
review-record:
run: bash scripts/check-review-record.sh
licences:
run: bash scripts/check-licences.sh
sbom:
run: bash scripts/generate-sbom.sh
duplicate-tests:
run: bash scripts/check-duplicate-tests.sh
exclude-reasons:
run: bash scripts/check-exclude-reasons.sh
comment-shape:
run: bash scripts/check-comments.sh
mutation:
run: bash scripts/check-mutation-diff.sh
importlinter:
run: bash scripts/check-import-layers.sh
contract:
run: bash scripts/check-contract.sh
change-size:
run: bash scripts/check-change-size.sh
bundle-size:
run: bash scripts/check-bundle-size.sh --build
verify:
run: pnpm run check && pnpm run test:ci
SEEDED_PINS
      ;;
    fastapi/gh)
      cat <<'SEEDED_PINS'
run: |\nset -euo pipefail\nif [ -n "$(git ls-files .venv)" ]; then echo "::error::.venv is tracked by git; remove it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\npython -I -m venv --clear .venv\necho "VIRTUAL_ENV=$PWD/.venv" >> "$GITHUB_ENV"\necho "$PWD/.venv/bin" >> "$GITHUB_PATH"\n.venv/bin/python -I -m pip install --require-hashes -r requirements.txt
run: bash .claude/ci-gates.sh deps
run: bash .claude/verify-harness.sh
run: bash scripts/check-docs.sh
run: bash .claude/ci-gates.sh testbudget
run: bash .claude/ci-gates.sh nosonar
run: bash .claude/ci-gates.sh supplychain
run: bash .claude/ci-gates.sh workflows
run: bash .claude/ci-gates.sh envexample
run: bash .claude/ci-gates.sh dockerfile
run: bash .claude/ci-gates.sh licences
run: bash .claude/ci-gates.sh sbom
run: bash .claude/ci-gates.sh secrets "$BASE_REF"
run: bash .claude/ci-gates.sh changesize "$BASE_REF"
run: bash .claude/ci-gates.sh duptests
run: bash .claude/ci-gates.sh exclusions
run: bash .claude/ci-gates.sh commentshape "$BASE_REF"
run: bash .claude/ci-gates.sh contract "$BASE_REF"
run: bash .claude/ci-gates.sh bundle
run: npx --yes "jscpd@${JSCPD_VERSION}"
run: |\nset -euo pipefail\nif [ -f requirements-dev.txt ]; then\n.venv/bin/python -I -m pip install -r requirements-dev.txt\nLICENCES_SCOPE=all bash scripts/check-licences.sh\nfi
run: bash scripts/gate-baselined.sh lint -- ruff check src/ test/ && ruff format --check src/ test/
run: bash scripts/gate-baselined.sh types -- python -I -m pyright src/
run: bash .claude/ci-gates.sh importlinter
run: python -m pytest test/ --cov=src --cov-report=xml -q
run: |\nset -euo pipefail\npipx run "diff-cover==${DIFF_COVER_VERSION}" coverage.xml --compare-branch="origin/${BASE_REF:-main}" --fail-under=80 | tee diff-cover.txt
run: bash .claude/ci-gates.sh diffcover "$BASE_REF"
run: bash .claude/ci-gates.sh mutation "$BASE_REF"
run: bash .claude/gate-budget.sh check
run: bash .claude/ci-gates.sh changelog "$BASE_REF"
run: bash .claude/ci-gates.sh comments "$BASE_REF"
run: bash .claude/ci-gates.sh workarounds "$BASE_REF"
run: |\nset -euo pipefail\nif ! base_sha=$(git rev-parse --verify --quiet "origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\nif ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\ntmp=$(mktemp "$RUNNER_TEMP/ci-gates.XXXXXX")\ntrap 'rm -f "$tmp"' EXIT\nif git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then git show "$mbase:.claude/ci-gates.sh" > "$tmp"; cp "$tmp" .claude/ci-gates.sh; fi\nbash .claude/ci-gates.sh ratchet "$BASE_REF"
SEEDED_PINS
      ;;
    nestjs/gh | nextjs/gh | vite-react/gh)
      cat <<'SEEDED_PINS'
run: pnpm install --frozen-lockfile
run: |\nset -euo pipefail\npnpm exec vitest list --filesOnly --json | node -e '\nconst fs = require("node:fs");\nconst files = JSON.parse(fs.readFileSync(0, "utf8")).length;\nif (files < 1) {\nconsole.error("vitest resolved no test files");\nprocess.exit(1);\n}\nconst count = Math.min(Number(process.env.SHARD_MAX), files);\nconst list = Array.from({ length: count }, (_, i) => i + 1);\nfs.appendFileSync(process.env.GITHUB_OUTPUT, "count=" + count + "\nlist=" + JSON.stringify(list) + "\n");\nconsole.log(files + " test files, " + count + " shards");\n'
run: pnpm install --frozen-lockfile
run: bash .claude/ci-gates.sh deps
run: bash .claude/verify-harness.sh
run: bash scripts/check-docs.sh
run: bash .claude/ci-gates.sh testbudget
run: bash .claude/ci-gates.sh nosonar
run: bash .claude/ci-gates.sh supplychain
run: bash .claude/ci-gates.sh workflows
run: bash .claude/ci-gates.sh envexample
run: bash .claude/ci-gates.sh dockerfile
run: bash .claude/ci-gates.sh licences
run: bash .claude/ci-gates.sh sbom
run: pnpm run check
run: pnpm exec jscpd
run: bash .claude/ci-gates.sh secrets "$BASE_REF"
run: bash .claude/ci-gates.sh changesize "$BASE_REF"
run: bash .claude/ci-gates.sh duptests
run: bash .claude/ci-gates.sh exclusions
run: bash .claude/ci-gates.sh commentshape "$BASE_REF"
run: |\nset -euo pipefail\nif [ -f nest-cli.json ]; then pnpm run build; fi
run: bash .claude/ci-gates.sh contract "$BASE_REF"
run: bash .claude/ci-gates.sh importlinter
run: bash .claude/ci-gates.sh mutation "$BASE_REF"
run: bash .claude/ci-gates.sh bundle
run: bash .claude/gate-budget.sh check
run: pnpm install --frozen-lockfile
run: |\nset -euo pipefail\ncase "$SHARD_COUNT" in\n''|*[!0-9]*|0*|??????????*)\necho "invalid shard count: '$SHARD_COUNT'" >&2\nexit 1\n;;\nesac
run: pnpm exec vitest run --coverage --coverage.thresholds.lines=0 --reporter=default --reporter=blob --outputFile.blob="blob/shard-${{ matrix.shard }}.json" --shard="${{ matrix.shard }}/${{ needs.plan.outputs.count }}"
run: pnpm install --frozen-lockfile
run: |\nset -euo pipefail\ncase "$SHARD_COUNT" in\n''|*[!0-9]*|0*|??????????*)\necho "invalid shard count: '$SHARD_COUNT'" >&2\nexit 1\n;;\nesac\nfound=$(find blob -name "*.json" | wc -l | tr -d ' ')\nif [ "$found" != "$SHARD_COUNT" ]; then\necho "expected $SHARD_COUNT shard reports, found $found" >&2\nexit 1\nfi
run: pnpm exec vitest run --merge-reports=blob --coverage
run: pnpm exec vitest run --merge-reports=blob --reporter=json --outputFile.json=report/merged.json
run: pnpm exec vitest run -t '^$' --reporter=json --outputFile.json=report/collected.json
run: |\nset -euo pipefail\nnode -e '\nconst fs = require("node:fs");\nconst read = (f) => JSON.parse(fs.readFileSync(f, "utf8"));\nconst merged = read("report/merged.json");\nconst collected = read("report/collected.json");\nconsole.log("merged " + merged.numTotalTests + ", unsharded " + collected.numTotalTests + ", failed " + merged.numFailedTests);\nconst ok = merged.numTotalTests === collected.numTotalTests && merged.numTotalTests > 0 && merged.numFailedTests === 0 && merged.success === true;\nprocess.exit(ok ? 0 : 1);\n'
run: |\nset -euo pipefail\npipx run "diff-cover==${DIFF_COVER_VERSION}" coverage/cobertura-coverage.xml --compare-branch="origin/${BASE_REF:-main}" --fail-under=80 | tee diff-cover.txt
run: bash .claude/ci-gates.sh diffcover "$BASE_REF"
run: bash .claude/ci-gates.sh changelog "$BASE_REF"
run: bash .claude/ci-gates.sh comments "$BASE_REF"
run: bash .claude/ci-gates.sh workarounds "$BASE_REF"
run: |\nset -euo pipefail\nif ! base_sha=$(git rev-parse --verify --quiet "origin/$BASE_REF^{commit}"); then echo "::error::origin/$BASE_REF not found; check out with fetch-depth: 0"; exit 1; fi\nif ! mbase=$(git merge-base "$base_sha" HEAD); then echo "::error::no merge base with origin/$BASE_REF; check out with fetch-depth: 0"; exit 1; fi\ntmp=$(mktemp "$RUNNER_TEMP/ci-gates.XXXXXX")\ntrap 'rm -f "$tmp"' EXIT\nif git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then git show "$mbase:.claude/ci-gates.sh" > "$tmp"; cp "$tmp" .claude/ci-gates.sh; fi\nbash .claude/ci-gates.sh ratchet "$BASE_REF"
SEEDED_PINS
      ;;
    fastapi/az)
      cat <<'SEEDED_PINS'
bash: |\nset -euo pipefail\nif [ -n "$(git ls-files .venv)" ]; then echo "##vso[task.logissue type=error].venv is tracked by git; remove it (git rm -r --cached .venv): a committed environment is not trusted."; exit 1; fi\npython -I -m venv --clear .venv\necho "##vso[task.setvariable variable=VIRTUAL_ENV]$PWD/.venv"\necho "##vso[task.prependpath]$PWD/.venv/bin"\n.venv/bin/python -I -m pip install --require-hashes -r requirements.txt\nif [ -f uv.lock ]; then .venv/bin/python -I -m pip install --only-binary=:all: uv==0.13.7; fi
bash: npx --yes "jscpd@$(JSCPD_VERSION)"
bash: |\nset -euo pipefail\nif [ -f requirements-dev.txt ]; then\n.venv/bin/python -I -m pip install -r requirements-dev.txt\nLICENCES_SCOPE=all bash scripts/check-licences.sh\nfi
bash: bash scripts/gate-baselined.sh lint -- ruff check src/ test/ && ruff format --check src/ test/
bash: bash scripts/gate-baselined.sh types -- python -I -m pyright src/
bash: bash .claude/ci-gates.sh importlinter
bash: python -m pytest test/ --cov=src --cov-report=xml -q
bash: |\nset -euo pipefail\ntarget=${SYSTEM_PULLREQUEST_TARGETBRANCH:-main}\npipx run "diff-cover==$(DIFF_COVER_VERSION)" coverage.xml --compare-branch="origin/${target#refs/heads/}" --fail-under=80 | tee diff-cover.txt
bash: bash .claude/ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh mutation "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/verify-harness.sh
bash: bash scripts/check-docs.sh
bash: bash .claude/ci-gates.sh testbudget
bash: bash .claude/ci-gates.sh secrets "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh deps
bash: bash .claude/ci-gates.sh nosonar
bash: bash .claude/ci-gates.sh supplychain
bash: bash .claude/ci-gates.sh workflows
bash: bash .claude/ci-gates.sh envexample
bash: bash .claude/ci-gates.sh dockerfile
bash: bash .claude/ci-gates.sh licences
bash: bash .claude/ci-gates.sh sbom
bash: bash .claude/ci-gates.sh workarounds "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh changelog "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh comments "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: |\nset -euo pipefail\nbranch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\nbranch="${branch#refs/heads/}"\nif [ -n "$branch" ]; then\nif ! base_sha=$(git rev-parse --verify --quiet "origin/$branch^{commit}"); then echo "##vso[task.logissue type=error]origin/$branch not found; check out with fetchDepth: 0"; exit 1; fi\nif ! mbase=$(git merge-base "$base_sha" HEAD); then echo "##vso[task.logissue type=error]no merge base with origin/$branch; check out with fetchDepth: 0"; exit 1; fi\ntmp=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/ci-gates.XXXXXX")\ntrap 'rm -f "$tmp"' EXIT\nif git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then git show "$mbase:.claude/ci-gates.sh" > "$tmp"; cp "$tmp" .claude/ci-gates.sh; fi\nfi\nbash .claude/ci-gates.sh ratchet "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh changesize "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh duptests
bash: bash .claude/ci-gates.sh exclusions
bash: bash .claude/ci-gates.sh commentshape "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: |\nset -euo pipefail\nif [ -f nest-cli.json ]; then pnpm run build; fi
bash: bash .claude/ci-gates.sh contract "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh bundle
bash: bash .claude/gate-budget.sh check
SEEDED_PINS
      ;;
    nestjs/az | nextjs/az | vite-react/az)
      cat <<'SEEDED_PINS'
bash: npm install -g "$(node -p "require('./package.json').packageManager.split('+')[0]")"
bash: pnpm install --frozen-lockfile
bash: pnpm run check
bash: bash .claude/ci-gates.sh importlinter
bash: bash .claude/ci-gates.sh mutation "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: pnpm exec jscpd
bash: npm install -g "$(node -p "require('./package.json').packageManager.split('+')[0]")"
bash: pnpm install --frozen-lockfile
bash: |\nset -euo pipefail\npnpm exec vitest list --filesOnly --json | SHARD_MAX="$(shardMax)" node -e '\nconst fs = require("node:fs");\nconst files = JSON.parse(fs.readFileSync(0, "utf8")).length;\nif (files < 1) {\nconsole.error("vitest resolved no test files");\nprocess.exit(1);\n}\nconst count = Math.min(Number(process.env.SHARD_MAX), files);\nconst matrix = {};\nfor (let i = 1; i <= count; i++) matrix["shard" + i] = { shard: String(i) };\nconsole.log(files + " test files, " + count + " shards");\nconsole.log("##vso[task.setvariable variable=count;isOutput=true]" + count);\nconsole.log("##vso[task.setvariable variable=matrix;isOutput=true]" + JSON.stringify(matrix));\n'
bash: npm install -g "$(node -p "require('./package.json').packageManager.split('+')[0]")"
bash: pnpm install --frozen-lockfile
bash: |\nset -euo pipefail\ncase "$(shardCount)" in\n''|*[!0-9]*|0*|??????????*)\necho "invalid shard count: '$(shardCount)'" >&2\nexit 1\n;;\nesac
bash: pnpm exec vitest run --coverage --coverage.thresholds.lines=0 --reporter=default --reporter=blob --outputFile.blob="blob/shard-$(shard).json" --shard="$(shard)/$(shardCount)"
bash: npm install -g "$(node -p "require('./package.json').packageManager.split('+')[0]")"
bash: pnpm install --frozen-lockfile
bash: |\nset -euo pipefail\nmkdir -p blob\ncp "$(Pipeline.Workspace)"/blobs/*/*.json blob/
bash: |\nset -euo pipefail\ncase "$(shardCount)" in\n''|*[!0-9]*|0*|??????????*)\necho "invalid shard count: '$(shardCount)'" >&2\nexit 1\n;;\nesac\ncount=$(find blob -name '*.json' | wc -l | tr -d ' ')\nif [ "$count" != "$(shardCount)" ]; then\necho "expected $(shardCount) shard reports, found $count" >&2\nexit 1\nfi
bash: |\nset -euo pipefail\npnpm exec vitest run --merge-reports=blob --coverage
bash: pnpm exec vitest run --merge-reports=blob --reporter=json --outputFile.json=report/merged.json
bash: pnpm exec vitest run -t '^$' --reporter=json --outputFile.json=report/collected.json
bash: |\nset -euo pipefail\nnode -e '\nconst fs = require("node:fs");\nconst read = (f) => JSON.parse(fs.readFileSync(f, "utf8"));\nconst merged = read("report/merged.json");\nconst collected = read("report/collected.json");\nconsole.log("merged " + merged.numTotalTests + ", unsharded " + collected.numTotalTests + ", failed " + merged.numFailedTests);\nconst ok = merged.numTotalTests === collected.numTotalTests && merged.numTotalTests > 0 && merged.numFailedTests === 0 && merged.success === true;\nprocess.exit(ok ? 0 : 1);\n'
bash: |\nset -euo pipefail\ntarget=${SYSTEM_PULLREQUEST_TARGETBRANCH:-main}\npipx run "diff-cover==$(diffCoverVersion)" coverage/cobertura-coverage.xml --compare-branch="origin/${target#refs/heads/}" --fail-under=80 | tee diff-cover.txt
bash: bash .claude/ci-gates.sh diffcover "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/verify-harness.sh
bash: bash scripts/check-docs.sh
bash: bash .claude/ci-gates.sh testbudget
bash: bash .claude/ci-gates.sh secrets "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh deps
bash: bash .claude/ci-gates.sh nosonar
bash: bash .claude/ci-gates.sh supplychain
bash: bash .claude/ci-gates.sh workflows
bash: bash .claude/ci-gates.sh envexample
bash: bash .claude/ci-gates.sh dockerfile
bash: bash .claude/ci-gates.sh licences
bash: bash .claude/ci-gates.sh sbom
bash: bash .claude/ci-gates.sh workarounds "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh changelog "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh comments "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: |\nset -euo pipefail\nbranch="${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"\nbranch="${branch#refs/heads/}"\nif [ -n "$branch" ]; then\nif ! base_sha=$(git rev-parse --verify --quiet "origin/$branch^{commit}"); then echo "##vso[task.logissue type=error]origin/$branch not found; check out with fetchDepth: 0"; exit 1; fi\nif ! mbase=$(git merge-base "$base_sha" HEAD); then echo "##vso[task.logissue type=error]no merge base with origin/$branch; check out with fetchDepth: 0"; exit 1; fi\ntmp=$(mktemp "${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}/ci-gates.XXXXXX")\ntrap 'rm -f "$tmp"' EXIT\nif git cat-file -e "$mbase:.claude/ci-gates.sh" 2>/dev/null; then git show "$mbase:.claude/ci-gates.sh" > "$tmp"; cp "$tmp" .claude/ci-gates.sh; fi\nfi\nbash .claude/ci-gates.sh ratchet "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh changesize "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh duptests
bash: bash .claude/ci-gates.sh exclusions
bash: bash .claude/ci-gates.sh commentshape "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: |\nset -euo pipefail\nif [ -f nest-cli.json ]; then pnpm run build; fi
bash: bash .claude/ci-gates.sh contract "${SYSTEM_PULLREQUEST_TARGETBRANCH:-}"
bash: bash .claude/ci-gates.sh bundle
bash: bash .claude/gate-budget.sh check
SEEDED_PINS
      ;;
  esac
}
# END seeded-facts

# fp_judge <label> <kind> <blob file> <base facts file> <seeded flag> <newfile flag> <b flag>: reads one file with facts.awk and compares it with the given facts the way a merge-base file is compared.
fp_judge() {
  local msg
  tr -d '\r' < "$3" > "$wd/fp.judge.lf" || die "cannot read $1"
  if ! msg=$(awk -v K="$2" -v B="$7" -f "$wd/facts.awk" "$wd/fp.judge.lf" 2>&1 > "$wd/fp.head.f"); then
    printf 'UNREADABLE %s: %s (fail closed)\n' "$1" "$msg"; unreadable=1; return 0
  fi
  awk -v F="$1" -v NEWFILE="$6" -v SEEDED="$5" -f "$wd/compare.awk" "$4" "$wd/fp.head.f" || weakened=1
}

# fp_gate_report <prefix> <file label> <gate id> <needle> <comment-free file> <hint>: prints a WEAKENED line when the gate is missing from the file, not in its seeded form, or switched off by a key around it.
fp_gate_report() {
  local r
  r=$(awk -v N="$4" -f "$wd/gate.awk" "$5") || die "cannot read the $2 of HEAD"
  case "$r" in
    OK) ;;
    FORM) printf 'WEAKENED %s%s: gate %s is not run by it in its seeded form (expects a bash command containing %s with nothing chained, piped or redirected); %s\n' "$1" "$2" "$3" "$4" "$6"; weakened=1 ;;
    *) printf 'WEAKENED %s%s: gate %s (%s) has a "%s" key around it that can switch it off or make it optional; remove the key\n' "$1" "$2" "$3" "$4" "${r#KEY }"; weakened=1 ;;
  esac
}

# Prints OK, FORM or KEY <name> for needle N in the comment-free YAML file given: OK when a line holds the gate in its seeded form (a "bash <path containing N>" command with no pipe, redirect, chain or substitution, or the seeded gitleaks line) and no mapping around it (its own step or hook, then every parent) has skip, only, if, continue-on-error, enabled, condition or continueOnError, except the two seeded if values; FORM when no line holds the gate in that form; KEY when only lines with such a key around them do.
fp_gate_awk() {
  cat > "$wd/gate.awk" <<'AWK'
function formok(j,   c, pre, rest) {
  c = U[j]
  sub(/^(run|bash|script): */, "", c)
  if (c ~ /^'.*'$/) c = substr(c, 2, length(c) - 2)
  if (N == "gitleaks" && c ~ /^if command -v gitleaks >\/dev\/null 2>&1; then gitleaks git [^;|&<>`$]*; fi$/) return 1
  sub(/^\[ -f [.]venv\/bin\/activate \] && [.] [.]venv\/bin\/activate; /, "", c)
  sub(/^bash scripts\/gate-baselined[.]sh [a-z]+ -- /, "", c)
  while (match(c, /^[A-Za-z_][A-Za-z0-9_]*=[^ ]* /)) c = substr(c, RLENGTH + 1)
  if (c !~ /^bash / || !index(c, N)) return 0
  pre = substr(c, 1, index(c, N) - 1)
  if (pre !~ /^bash [^ ]*$/) return 0
  rest = substr(c, index(c, N) + length(N))
  if (rest != "" && rest != " {staged_files}" && rest != " auto" && rest != " --build" && rest != " \"$BASE_REF\"" && rest != " \"${SYSTEM_PULLREQUEST_TARGETBRANCH:-}\"") return 0
  return c !~ /([|;&<>`]|[$][(])/
}
function badkey(j,   Km, s, e, i, key, v, p) {
  Km = K[j]
  while (1) {
    s = j
    while (s > 1 && !(D[s] && K[s] == Km)) { if (I[s - 1] >= Km || (D[s - 1] && K[s - 1] == Km)) s--; else break }
    e = j
    while (e < n && I[e + 1] >= Km) e++
    for (i = s; i <= e; i++) {
      if (K[i] != Km || (D[i] && i != s)) continue
      key = U[i]; v = U[i]
      sub(/:.*/, "", key); sub(/^[^:]*: */, "", v); sub(/ +$/, "", v)
      if (key !~ /^(skip|only|if|continue-on-error|enabled|condition|continueOnError)$/) continue
      if (key == "if" && (v == "github.event_name == 'pull_request'" || v == "hashFiles('uv.lock') != ''")) continue
      return key
    }
    p = 0
    for (i = s - 1; i >= 1; i--) if (K[i] < Km) { p = i; break }
    if (!p) return ""
    j = p; Km = K[p]
  }
}
{
  t = $0; sub(/^ +/, "", t)
  if (t == "") next
  n++; I[n] = length($0) - length(t); D[n] = (t ~ /^- /); u = t; R[n] = t; sub(/ +$/, "", R[n])
  if (D[n]) { sub(/^- +/, "", u); K[n] = length($0) - length(u) } else K[n] = I[n]
  U[n] = u
}
# Fills PT and PA with every pinned item: a run, script or bash line with its continuation lines, and in lefthook (LH set) each key line whose block holds a run line; PA is the line whose mapping is checked for off switches.
function collect(   j, m, a, t) {
  for (j = 1; j <= n; j++) {
    if (U[j] ~ /^(run|script|bash|pwsh|powershell): /) {
      t = U[j]
      for (m = j + 1; m <= n && I[m] > K[j]; m++) t = t "\\n" R[m]
      np++; PT[np] = t; PA[np] = j
      j = m - 1
    } else if (LH && U[j] ~ /^[A-Za-z0-9_.-]+:$/) {
      a = 0
      for (m = j + 1; m <= n && I[m] > I[j]; m++) if (U[m] ~ /^run: /) { a = m; break }
      if (a) { np++; PT[np] = U[j]; PA[np] = a }
    }
  }
}
END {
  if (EMIT != "") { collect(); for (j = 1; j <= np; j++) print PT[j]; exit }
  if (PINS != "") {
    collect()
    while ((getline l < PINS) > 0) need[l]++
    for (j = 1; j <= np; j++) {
      k = badkey(PA[j])
      if (k == "") have[PT[j]]++; else if (!(PT[j] in bad)) bad[PT[j]] = k
    }
    for (l in need) if (have[l] + 0 < need[l]) { if (l in bad) printf "KEY\t%s\t%s\n", bad[l], l; else printf "MISS\t-\t%s\n", l }
    exit
  }
  form = 0; key = ""
  for (j = 1; j <= n; j++) {
    if (!index(U[j], N) || !formok(j)) continue
    form = 1; k = badkey(j)
    if (k == "") { print "OK"; exit }
    key = k
  }
  if (!form) print "FORM"; else print "KEY " key
}
AWK
}

# fp_pin_report <prefix> <file label> <stack> <host> <comment-free file> <lefthook flag>: prints a WEAKENED line for each seeded run, script or bash line (and each lefthook hook name) that the file no longer holds as many times as the seeded one, or holds only under a key that can switch it off.
fp_pin_report() {
  local kind line key tab
  tab=$(printf '\t')
  fp_pinned "$3" "$4" > "$wd/fp.pins" || die "cannot read the pinned lines of $3"
  awk -v PINS="$wd/fp.pins" -v LH="$6" -f "$wd/gate.awk" "$5" > "$wd/fp.pinout" || die "cannot read the $2 of HEAD"
  while IFS="$tab" read -r kind key line || [ -n "$kind" ]; do
    line=$(printf '%s' "$line" | cut -c1-110)
    case "$kind" in
      KEY) printf 'WEAKENED %s%s: the seeded line "%s" sits under a "%s" key that can switch it off or make it optional; remove the key\n' "$1" "$2" "$line" "$key" ;;
      *) printf 'WEAKENED %s%s: the seeded line "%s" is missing, changed or renamed (every seeded command and hook name must stay as seeded on a first push; extra hooks, jobs and steps are fine)\n' "$1" "$2" "$line" ;;
    esac
    weakened=1
  done < "$wd/fp.pinout"
}

# Every gate .claude/gates.txt lists must still be run by the tracked lefthook.yml and by each tracked CI host file (comment lines do not count, as verify-harness.sh reads them), in the seeded form and not switched off or made optional (fp_gate_awk). Extra jobs and hooks are allowed.
fp_struct() {
  local pre=$1 f tgt gid lh ci stack n_ci=0 n_hk=0 n_gh=0 n_az=0
  fp_gate_awk
  : > "$wd/fp.hk"; : > "$wd/fp.gh"; : > "$wd/fp.az"
  while IFS= read -r f; do
    case "${f#"$pre"}" in
      lefthook.yml) tgt=fp.hk; n_hk=1 ;;
      .github/workflows/ci.yml) tgt=fp.gh; n_gh=1; n_ci=$((n_ci + 1)) ;;
      azure-pipelines.yml | azure-pipelines/templatecentral-gates.yml) tgt=fp.az; n_az=1; n_ci=$((n_ci + 1)) ;;
      *) continue ;;
    esac
    git show "HEAD:$f" > "$wd/fp.blob" || die "cannot read $f at HEAD"
    tr -d '\r' < "$wd/fp.blob" > "$wd/fp.blob.lf" || die "cannot read $f"
    gs_grep -vE '^[[:space:]]*#' "$wd/fp.blob.lf" >> "$wd/$tgt" || die "cannot read $f"
  done < "$wd/fp.paths"
  if [ "$n_hk" -eq 0 ]; then printf 'WEAKENED %slefthook.yml: not recorded and tracked, so no gate runs before a commit\n' "$pre"; weakened=1; fi
  if [ "$n_ci" -eq 0 ]; then printf 'WEAKENED %s.github/workflows/ci.yml: no CI file is recorded and tracked, so no gate runs in CI\n' "$pre"; weakened=1; fi
  git show "HEAD:${pre}.claude/gates.txt" 2> /dev/null | tr -d '\r' > "$wd/fp.gates" || die "cannot read ${pre}.claude/gates.txt at HEAD"
  while IFS='|' read -r gid lh ci || [ -n "$gid" ]; do
    case "$gid" in "" | "#"*) continue ;; esac
    if [ -z "$lh" ] || [ -z "$ci" ]; then printf 'UNREADABLE %s.claude/gates.txt: the line for %s needs three | separated fields (fail closed)\n' "$pre" "$gid"; unreadable=1; continue; fi
    if [ "$n_hk" -eq 1 ] && [ "$lh" != "-" ]; then
      fp_gate_report "$pre" "lefthook.yml" "$gid" "$lh" "$wd/fp.hk" "extra hooks are fine, a gate left out is not"
    fi
    if [ "$ci" != "-" ]; then
      if [ "$n_gh" -eq 1 ]; then fp_gate_report "$pre" ".github/workflows/ci.yml" "$gid" "$ci" "$wd/fp.gh" "extra jobs are fine, a gate left out is not"; fi
      if [ "$n_az" -eq 1 ]; then fp_gate_report "$pre" "azure-pipelines.yml" "$gid" "$ci" "$wd/fp.az" "extra jobs are fine, a gate left out is not"; fi
    fi
  done < "$wd/fp.gates"
  stack=$(git show "HEAD:${pre}.claude/harness.json" | tr -d '\r' | sed -n 's/^[[:space:]]*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p' | awk 'NR == 1') || die "cannot read ${pre}.claude/harness.json at HEAD"
  case "$stack" in
    fastapi | nestjs | nextjs | vite-react) ;;
    *) return 0 ;;
  esac
  if [ "$n_hk" -eq 1 ]; then fp_pin_report "$pre" "lefthook.yml" "$stack" lh "$wd/fp.hk" 1; fi
  if [ "$n_gh" -eq 1 ]; then fp_pin_report "$pre" ".github/workflows/ci.yml" "$stack" gh "$wd/fp.gh" ""; fi
  if [ "$n_az" -eq 1 ]; then fp_pin_report "$pre" "azure-pipelines.yml" "$stack" az "$wd/fp.az" ""; fi
}

# The project-owned config kinds of one harness folder, held to the seeded floors with the effective-value readers the merge-base comparison uses; override files that a tool reads instead of a config the scaffold ships are WEAKENED. Python and TypeScript are told apart by the source under src/.
fp_cfg() {
  local pre=$1 f rel name kind k fam need why src dir
  local py_fam ts_fam stack
  stack=$(git show "HEAD:${pre}.claude/harness.json" | tr -d '\r' | sed -n 's/^[[:space:]]*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p' | awk 'NR == 1') || die "cannot read ${pre}.claude/harness.json at HEAD"
  case "$stack" in
    fastapi | nestjs | nextjs | vite-react) ;;
    *) printf 'UNREADABLE %s.claude/harness.json: no known "stack" field, so the seeded facts to judge the configs by cannot be chosen (fail closed)\n' "$pre"; unreadable=1; return 0 ;;
  esac
  py_fam=$(awk -v p="${pre}src/" 'index($0, p) == 1 && $0 ~ /[.]py$/ { print 1; exit }' "$wd/fp.paths") || die "cannot read the tracked files of HEAD"
  ts_fam=$(awk -v p="${pre}src/" 'index($0, p) == 1 && $0 ~ /[.]tsx?$/ { print 1; exit }' "$wd/fp.paths") || die "cannot read the tracked files of HEAD"
  for k in pyproject pyright tsconfig vitest jscpd eslint pnpmws pkgjson npmrc; do : > "$wd/fp.k.$k"; : > "$wd/fp.n.$k"; done
  while IFS= read -r f; do
    case "$f" in "$pre"*) rel=${f#"$pre"} ;; *) continue ;; esac
    case "$rel" in */*) continue ;; esac
    kind_of "$rel"; kind=$KIND
    case "$kind" in pyproject | pyright | tsconfig | vitest | jscpd | eslint | pnpmws | pkgjson | npmrc) ;; *) continue ;; esac
    case "$rel" in vitest.workspace.*) continue ;; esac
    git show "HEAD:$f" > "$wd/fp.blob" || die "cannot read $f at HEAD"
    tr -d '\r' < "$wd/fp.blob" > "$wd/fp.blob.lf" || die "cannot read $f"
    if ! why=$(awk -v K="$kind" -v B=1 -f "$wd/facts.awk" "$wd/fp.blob.lf" 2>&1 > "$wd/fp.head.f"); then
      printf 'UNREADABLE %s: %s (fail closed)\n' "$f" "$why"; unreadable=1; continue
    fi
    cat "$wd/fp.head.f" >> "$wd/fp.k.$kind"
    printf 'x' >> "$wd/fp.n.$kind"
  done < "$wd/fp.paths"
  for k in pyproject pyright tsconfig vitest jscpd eslint pnpmws pkgjson npmrc; do
    need=""
    case "$k" in
      pyproject | pyright) [ -z "$py_fam" ] || need=1 ;;
      jscpd) [ -z "$py_fam$ts_fam" ] || need=1 ;;
      tsconfig | vitest | eslint | pnpmws | pkgjson) [ -z "$ts_fam" ] || need=1 ;;
    esac
    if [ -s "$wd/fp.n.$k" ] || [ -n "$need" ]; then
      if [ ! -s "$wd/fp.n.$k" ]; then printf 'WEAKENED %s: no %s config file is tracked, so the seeded floors it holds are not recorded anywhere\n' "$pre" "$k"; weakened=1; continue; fi
      fp_seeded "$stack" | awk -F'\t' -v k="$k" '$1 == k { print substr($0, length(k) + 2) }' > "$wd/fp.seed" || die "cannot read the seeded facts of $k"
      awk -v F="${pre}$k config" -v NEWFILE=0 -v NEWTABLES=1 -v SEEDED=1 -f "$wd/compare.awk" "$wd/fp.seed" "$wd/fp.k.$k" || weakened=1
    fi
  done
  while IFS= read -r f; do
    case "$f" in "$pre"*) ;; *) continue ;; esac
    name=${f##*/}
    case "$name" in conftest.py) ;; *) continue ;; esac
    git show "HEAD:$f" > "$wd/fp.blob" || die "cannot read $f at HEAD"
    : > "$wd/fp.empty"
    fp_judge "$f" conftest "$wd/fp.blob" "$wd/fp.empty" 0 "" 0
  done < "$wd/fp.paths"
  while IFS= read -r f; do
    case "$f" in "$pre"*) ;; *) continue ;; esac
    name=${f##*/}
    case "$name" in eslint.config.* | vitest.config.* | vite.config.* | jest.config.* | sonar-project.properties | vitest.workspace.*) continue ;; esac
    why=$(shadow_reason "$f"); src=$?
    if [ "$src" -ge 2 ]; then die "cannot check $f against the ratcheted config files"; fi
    if [ "$src" -eq 0 ]; then printf 'WEAKENED %s: a config file the seeded scaffold does not ship competes with a ratcheted one (%s)\n' "$f" "$why"; weakened=1; fi
  done < "$wd/fp.paths"
  awk -v p="$pre" '
    index($0, p) == 1 {
      n = split($0, a, "/"); name = a[n]; dir = substr($0, 1, length($0) - length(name))
      if (name ~ /^(vite|vitest)[.]config[.]([cm]?[jt]s|json)$/) v[dir]++
      if (name ~ /^eslint[.]config[.]([cm]?[jt]s|json)$/) e[dir]++
      if (name ~ /^vitest[.]workspace[.]/) printf "WEAKENED %s: a vitest workspace file replaces the test projects of the seeded vitest config, so its coverage floor may not apply\n", $0
      if (name ~ /^sonar-project[.]properties$/ || name ~ /^[.]sonarcloud[.]properties$/) s[dir]++
    }
    END {
      for (d in v) if (v[d] > 1) printf "WEAKENED %s: more than one vite or vitest config; only one is read, so another can drop the coverage floor\n", d
      for (d in e) if (e[d] > 1) printf "WEAKENED %s: more than one eslint config; only one is read, so another can switch rules off\n", d
      for (d in s) if (s[d] > 1) printf "WEAKENED %s: more than one sonar config; sonar may read the one that skips files\n", d
    }
  ' "$wd/fp.paths" >> "$wd/fp.extra" || die "cannot compare the config files of HEAD"
}

# Checks one harness root of a repository with no base: every file the manifest records is judged by its class (fp_class), the manifest equals the one in the first commit when the history has more than one commit, and the project-owned configs are held to the seeded floors.
fp_root() {
  local pre=$1 mpath lpath need p h m full bad=0 core derived cls n
  mpath=${pre}.claude/harness.json
  lpath=${pre}.claude/seeded-paths.txt
  for need in .claude/harness.json .claude/seeded-paths.txt .claude/gates.txt scripts/gate-ratchet.sh scripts/seeded-files.sh; do
    p=$pre$need
    m=$(fp_mode "$p") || die "cannot read the tree of HEAD"
    if [ -z "$m" ]; then
      printf 'WEAKENED %s: not tracked at HEAD, so the harness cannot be proved to be the seeded one\n' "$p"; weakened=1; bad=1; continue
    fi
    case "$m" in
      100644 | 100755) ;;
      *) printf 'UNREADABLE %s: is not a regular file (mode %s) (fail closed)\n' "$p" "$m"; unreadable=1; bad=1 ;;
    esac
  done
  [ "$bad" -eq 0 ] || return 0
  if ! sm_read HEAD "$mpath" "$wd/fp.man"; then printf 'UNREADABLE %s: %s (fail closed)\n' "$mpath" "$sm_err"; unreadable=1; return 0; fi
  sm_list HEAD "$lpath" "$wd/fp.list" || { printf 'UNREADABLE %s: cannot read it at HEAD (fail closed)\n' "$lpath"; unreadable=1; return 0; }
  if awk -F'\t' 'NF != 2 || length($2) != 64 || $2 ~ /[^0-9a-f]/ || $1 == "" || ("/" $1 "/") ~ /^\/\// || ("/" $1 "/") ~ /\/[.][.]\// || ("/" $1 "/") ~ /\/[.]\// { bad = 1 } END { exit bad ? 0 : 1 }' "$wd/fp.man"; then
    printf 'UNREADABLE %s: an entry has a path that is absolute or holds a . or .. segment, or a hash that is not 64 hex digits (fail closed)\n' "$mpath"; unreadable=1; return 0
  fi
  for core in .claude/gates.txt .claude/seeded-paths.txt scripts/gate-ratchet.sh scripts/seeded-files.sh; do
    if ! awk -F'\t' -v c="$core" '$1 == c { f = 1 } END { exit f ? 0 : 1 }' "$wd/fp.man"; then printf 'WEAKENED %s: records no entry for %s, so that file is not held to the seeded one\n' "$mpath" "$core"; weakened=1; fi
  done
  while IFS="$sm_tab" read -r p h; do
    full=$pre$p
    printf '%s\n' "$full" >> "$wd/fp.covered"
    m=$(fp_mode "$full") || die "cannot read the tree of HEAD"
    if [ -z "$m" ]; then printf 'WEAKENED %s: listed in %s but not tracked at HEAD\n' "$full" "$mpath"; weakened=1; continue; fi
    case "$m" in 100644 | 100755) ;; *) printf 'WEAKENED %s: is not a regular file (mode %s)\n' "$full" "$m"; weakened=1; continue ;; esac
    case "$p" in
      *.sh) if [ "$m" != 100755 ]; then printf 'WEAKENED %s: is not executable (mode %s); a hook or gate script that cannot run is a gate switched off\n' "$full" "$m"; weakened=1; fi ;;
    esac
    git show "HEAD:$full" > "$wd/fp.blob" || die "cannot read $full at HEAD"
    cls=$(fp_class "$p")
    case "$cls" in
      text)
        n=$(LC_ALL=C tr -d '[:space:]\000' < "$wd/fp.blob" | wc -c) || die "cannot read $full"
        if [ "$n" -eq 0 ]; then printf 'WEAKENED %s: is blank; the harness expects it to hold the text the scaffold wrote\n' "$full"; weakened=1; fi
        ;;
      struct) ;;
      gatetime)
        printf 'max\tgatetime:total_budget_seconds\t600\nmax\tgatetime:per_gate_budget_seconds\t180\nmax\tgatetime:regression_percent\t25\n' > "$wd/fp.seed"
        fp_judge "$full" gatetime "$wd/fp.blob" "$wd/fp.seed" 1 "" 1
        ;;
      dependabot)
        printf 'min\tdependabot-cooldown\t7\n' > "$wd/fp.seed"
        fp_judge "$full" dependabot "$wd/fp.blob" "$wd/fp.seed" 0 "" 1
        ;;
      append)
        if [ "$fp_multi" -eq 1 ] && git cat-file -e "$fp_root_commit:$full" 2> /dev/null; then
          git show "$fp_root_commit:$full" > "$wd/fp.rootblob" || die "cannot read $full at the first commit"
          n=$(awk 'END { print NR }' "$wd/fp.rootblob")
          if [ "$(fp_sha "$wd/fp.rootblob")" != "$h" ]; then
            printf 'WEAKENED %s: the first commit'"'"'s copy differs from the hash the seeded manifest records\n' "$full"; weakened=1
          elif ! head -n "$n" "$wd/fp.blob" | cmp -s - "$wd/fp.rootblob"; then
            printf 'WEAKENED %s: lines were removed, edited or reordered since the first commit (they may only be added at the end)\n' "$full"; weakened=1
          fi
        elif [ "$(fp_sha "$wd/fp.blob")" != "$h" ]; then
          printf 'WEAKENED %s: differs from the hash the seeded manifest records, and there is no earlier commit to show it only gained lines at the end\n' "$full"; weakened=1
        fi
        ;;
      *)
        if [ "$(fp_sha "$wd/fp.blob")" != "$h" ]; then printf 'WEAKENED %s: differs from the hash the seeded manifest records\n' "$full"; weakened=1; fi
        ;;
    esac
  done < "$wd/fp.man"
  fp_struct "$pre"
  fp_cfg "$pre"
  derived=$(cut -f1 "$wd/fp.man" | awk '$0 == ".claude/seeded-paths.txt" { next } /^scripts\/.*\/|^\// { next } /^(scripts|[.]lefthook|[.]claude)\// { print }' | LC_ALL=C sort -u) || die "cannot derive the shipped-path list"
  if [ "$derived" != "$(cat "$wd/fp.list")" ]; then printf 'WEAKENED %s: differs from the shipped paths the manifest implies (the list decides which files lint and the test budget skip)\n' "$lpath"; weakened=1; fi
  if [ "$fp_multi" -eq 1 ]; then
    if ! git cat-file -e "$fp_root_commit:$mpath" 2> /dev/null; then
      git ls-tree -r --name-only -z "$fp_root_commit" | tr '\0' '\n' > "$wd/fp.roottree" || die "cannot list the first commit"
      if gs_test grep -Eq "$fp_harness_re" "$wd/fp.roottree"; then
        printf 'WEAKENED %s: the first commit holds harness files but no manifest, so a later change to the harness has nothing to be compared with\n' "$mpath"; weakened=1
      fi
      return 0
    fi
    if ! sm_read "$fp_root_commit" "$mpath" "$wd/fp.rootman" || ! sm_list "$fp_root_commit" "$lpath" "$wd/fp.rootlist"; then
      printf 'UNREADABLE %s: cannot read the manifest of the first commit (fail closed)\n' "$mpath"; unreadable=1; return 0
    fi
    if ! cmp -s "$wd/fp.man" "$wd/fp.rootman" || ! cmp -s "$wd/fp.list" "$wd/fp.rootlist"; then
      printf 'WEAKENED %s: the manifest or the shipped-path list differs from the first commit'"'"'s; with no base branch nothing else vouches for the change\n' "$mpath"; weakened=1
    fi
  fi
}

# Paths only a templateCentral harness ships. With none of the anchor files (manifest, list, gates.txt, the ratchet, seeded-files.sh) but one of these tracked, the harness was stripped of what could judge it; a lefthook.yml or CI file alone is no sign, since a project may have its own before adoption.
fp_harness_re='(^|/)([.]claude/(verify-harness|ci-gates|gate-budget|regen-harness)[.]sh|[.]claude/hooks/[^/]+|[.]claude/(comment-hygiene-patterns|registry-hosts|allowed-licences|licence-exceptions|change-size-exclude|review-checklist|review-checklist-stack|bundle-budget)[.]txt|[.]claude/gate-budget[.]conf|[.]lefthook/commit-msg[.]sh|scripts/(check-[^/]+|test-budget[.]sh|scan-secrets[.]sh|record-review[.]sh|remove-harness[.]sh|py-env[.]py|generate-sbom[.]sh|eslint-effective[.]mjs|duplicate-tests-ts[.]mjs|duplicate_tests_py[.]py|export-openapi[.][a-z]+|gate-baseline[.]sh))$'

# No base at all (a first push): passes only when every harness file at HEAD is the seeded one or a project edit the class of the file allows, the project-owned configs hold the seeded floors, and no file outside the manifest can change a gate. The manifest cannot vouch for itself: after more than one commit it must equal the first commit's; a single commit that rewrites files and manifest together cannot be told from a pristine scaffold by anything in the repository, so a human reads that push.
first_push_check() {
  local roots r n stray
  export GIT_NO_REPLACE_OBJECTS=1
  weakened=0; unreadable=0; fp_multi=0; fp_root_commit=""
  git -c core.quotepath=false ls-tree -r HEAD > "$wd/fp.tree" || die "cannot list the tracked files of HEAD"
  if awk -F'\t' '$2 ~ /^"/ { f = 1 } END { exit f ? 0 : 1 }' "$wd/fp.tree"; then
    echo "gate-ratchet: FAIL, a tracked path needs C-style quoting (a quote, backslash or control character in its name), so no rule can match it reliably; rename it"
    exit 2
  fi
  awk -F'\t' '$1 !~ /^160000 / { print substr($0, index($0, "\t") + 1) }' "$wd/fp.tree" > "$wd/fp.paths" || die "cannot read the tracked files of HEAD"
  roots=$(sed -n -E 's@^(.*/)?([.]claude/(gates[.]txt|harness[.]json|seeded-paths[.]txt)|scripts/(gate-ratchet|seeded-files)[.]sh)$@./\1@p' "$wd/fp.paths" | LC_ALL=C sort -u) || die "cannot find the harness folders of HEAD"
  if [ -z "$roots" ]; then
    stray=$(gs_grep -E "$fp_harness_re" "$wd/fp.paths" | awk 'NR <= 3' | tr '\n' ' ') || die "cannot scan the tracked files of HEAD"
    if [ -n "$stray" ]; then
      printf 'UNREADABLE %s: harness files are tracked but the manifest, the shipped-path list, gates.txt, the ratchet and seeded-files.sh are all gone, so nothing can judge them (fail closed)\n' "${stray% }"
      echo "gate-ratchet: FAIL, a harness without its anchor files (not waivable); restore them from the plugin"
      exit 2
    fi
    echo "gate-ratchet: NOTE first push: no harness files at HEAD, nothing to hold to a manifest"
    exit 0
  fi
  git rev-list --max-parents=0 HEAD > "$wd/fp.roots" || die "cannot list the root commits"
  n=$(wc -l < "$wd/fp.roots" | tr -d ' ')
  if [ "$n" -ne 1 ]; then
    printf 'WEAKENED history: %s root commits; the first commit cannot anchor the harness manifest\n' "$n"; weakened=1
  else
    fp_root_commit=$(cat "$wd/fp.roots")
    if [ "$fp_root_commit" != "$(git rev-parse HEAD)" ]; then fp_multi=1; fi
  fi
  : > "$wd/fp.covered"; : > "$wd/fp.extra"
  cp "$wd/fp.paths" "$wd/base.paths"
  mb=HEAD
  while IFS= read -r r; do
    fp_root "${r#./}"
  done <<FP_ROOTS
$roots
FP_ROOTS
  guard_scan HEAD || die "cannot derive the guarded set of HEAD (a tracked file could not be read)"
  classify < "$wd/tracked.lst" > "$wd/fp.rows"
  # Project-owned kinds a root's configs are judged for (fp_cfg); every other guarded file must be one the manifest records.
  awk -F'\t' 'NR == FNR { c[$0] = 1; next } !($2 in c) && $1 !~ /^(jscpd|npmrc|eslint|pkgjson|pnpmws|tsconfig|vitest|pyproject|pyright|conftest|sonar|hadolint|seedmf|allow)$/ { printf "WEAKENED %s: a guarded %s file the seeded manifest does not record\n", $2, $1 }' "$wd/fp.covered" "$wd/fp.rows" >> "$wd/fp.extra" || die "cannot compare the guarded files with the manifest"
  awk 'NR == FNR { c[$0] = 1; next } !($0 in c) && ($0 ~ /(^|\/)lefthook[^\/]*[.](ya?ml|json|toml)$/ || $0 ~ /(^|\/)[.]lefthook/ || $0 ~ /(^|\/)[.]eslintrc/ || ($0 ~ /(^|\/)[.]claude\// && $0 !~ /(^|\/)[.]claude\/(rules|skills|commands)\// && $0 !~ /(^|\/)[.]claude\/(harness[.]json|dep-audit-allow[.]txt)$/)) { printf "WEAKENED %s: a config or hook file the seeded manifest does not record, and it can override a gate\n", $0 }' "$wd/fp.covered" "$wd/fp.paths" >> "$wd/fp.extra" || die "cannot compare the harness folders with the manifest"
  if [ -s "$wd/fp.extra" ]; then LC_ALL=C sort -u "$wd/fp.extra"; weakened=1; fi
  if [ "$weakened" -eq 1 ]; then
    echo "gate-ratchet: FAIL, the harness at HEAD is not the seeded one and there is no base branch to compare with"
    echo "Fix: restore each WEAKENED file above from the plugin, or commit the scaffold first, then make this change in a later commit and apply the allow-gate-change step to that push."
    echo "A pinned file you changed on purpose: commit the scaffold first, then change it in a later commit (the normal path judges it against that base), or run bash .claude/regen-harness.sh after a reviewed edit. A narrower or weaker setting that cannot be told from a weakening (for example a new pyright include) goes in a later commit, where a maintainer applies the allow-gate-change step to that push."
    exit 1
  fi
  if [ "$unreadable" -eq 1 ]; then
    echo "gate-ratchet: FAIL, a manifest or harness file is unreadable (not waivable)"
    exit 2
  fi
  echo "gate-ratchet: first push: no base branch; $(wc -l < "$wd/fp.covered" | tr -d ' ') harness files match the seeded manifest or a project edit its class allows"
  exit 0
}

if [ -n "$no_base" ]; then first_push_check; fi

# A gitlink (mode 160000, a submodule) is listed here but is no blob: `git show` cannot read it, so leave it out as guard_scan does.
git ls-tree -r "$mb" > "$wd/base.tree" || die "cannot list the tracked files of the merge base $mb"
git ls-tree -r HEAD > "$wd/head.tree" || die "cannot list the tracked files of HEAD"
awk -F'\t' '$1 !~ /^160000 / { print substr($0, index($0, "\t") + 1) }' "$wd/base.tree" > "$wd/base.paths" || die "cannot read the tracked files of the merge base $mb"
awk -F'\t' '$1 !~ /^160000 / { print substr($0, index($0, "\t") + 1) }' "$wd/head.tree" > "$wd/head.paths" || die "cannot read the tracked files of HEAD"
sort -u "$wd/base.paths" "$wd/head.paths" > "$wd/paths.lst" || die "cannot merge the tracked file lists"
[ -s "$wd/paths.lst" ] || die "cannot list tracked files"
if ! gs_test grep -Eq '(^|/)[.]claude/gates[.]txt$' "$wd/base.paths"; then
  echo "gate-ratchet: first adoption: the merge base has no .claude/gates.txt, nothing to compare"
  unreadable=0
  seeded_manifest_check adopt
  [ "$unreadable" -eq 0 ] || exit 2
  exit 0
fi
guard_scan "$mb" || die "cannot derive the guarded set of the merge base $mb (a tracked file could not be read)"
classify < "$wd/paths.lst" > "$wd/kinds.tsv"
git diff -M --name-status --diff-filter=R "$mb" HEAD > "$wd/renames.txt" || die "cannot list the renames since the merge base $mb"

weakened=0
unreadable=0
checked=0
while IFS=$'\t' read -r kind path _; do
  checked=$((checked + 1))
  : > "$wd/base"; : > "$wd/head"; : > "$wd/base.f"; : > "$wd/head.f"
  have_base=0; have_head=0
  if base_has "$path"; then
    git show "$mb:$path" > "$wd/base" || die "cannot read $path at the merge base $mb"
    have_base=1
  fi
  if head_has "$path"; then
    git show "HEAD:$path" > "$wd/head" || die "cannot read $path at HEAD"
    have_head=1
  fi
  if [ "$have_head" -eq 0 ]; then
    if [ "$kind" = conftest ] || [ "$kind" = baseline ] || [ "$kind" = seedmf ]; then continue; fi
    moved=$(awk -F'\t' -v p="$path" '$2 == p { print $3; exit }' "$wd/renames.txt") || die "cannot read the renames since the merge base"
    if [ -n "$moved" ]; then
      printf 'WEAKENED %s: file was present at the merge base, now removed (renamed to %s; tools read the original name, so a rename counts as a removal)\n' "$path" "$moved"
    else
      printf 'WEAKENED %s: file was present at the merge base, now removed\n' "$path"
    fi
    weakened=1
    continue
  fi
  file_bad=0
  newfile=""
  seeded=0
  if [ "$kind" != guard ] && [ "$kind" != allow ] && [ "$kind" != patterns ] && [ "$kind" != baseline ] && [ "$kind" != seedmf ]; then
    if [ "$kind" = bundle ]; then cp "$wd/head" "$wd/head.lf" || die "cannot read $path"; else tr -d '\r' < "$wd/head" > "$wd/head.lf" || die "cannot read $path"; fi
    if ! msg=$(awk -v K="$kind" -v B="$have_base" -f "$wd/facts.awk" "$wd/head.lf" 2>&1 > "$wd/head.f"); then
      printf 'UNREADABLE %s: %s (fail closed)\n' "$path" "$msg"
      unreadable=1
      continue
    fi
    if [ "$kind" = eslint ] && ! msg=$(local_imports_resolve "$path" "$wd/head.f"); then
      printf 'UNREADABLE %s: %s (fail closed)\n' "$path" "$msg"
      unreadable=1
      continue
    fi
    if [ "$kind" = eslint ] && ! msg=$(local_imports_closure "$path" "$wd/head.f"); then
      printf 'UNREADABLE %s: %s (fail closed)\n' "$path" "$msg"
      unreadable=1
      continue
    fi
    if [ "$kind" = bundle ]; then cp "$wd/base" "$wd/base.lf" || die "cannot read the merge-base copy of $path"; else tr -d '\r' < "$wd/base" > "$wd/base.lf" || die "cannot read the merge-base copy of $path"; fi
    if [ "$have_base" -eq 0 ]; then
      case "$kind" in tsconfig | pyright) newfile=1; : > "$wd/base.f" ;; conftest) : > "$wd/base.f" ;; gatetime) seeded=1; printf 'max\tgatetime:total_budget_seconds\t600\nmax\tgatetime:per_gate_budget_seconds\t180\nmax\tgatetime:regression_percent\t25\n' > "$wd/base.f" ;; *) continue ;; esac
    elif ! msg=$(awk -v K="$kind" -v B="$have_base" -v BASEREAD=1 -f "$wd/facts.awk" "$wd/base.lf" 2>&1 > "$wd/base.f"); then
      printf 'NOTE %s: unreadable at the merge base (%s); compared with an empty baseline\n' "$path" "$msg"
      : > "$wd/base.f"
    fi
    if ! awk -v F="$path" -v NEWFILE="$newfile" -v SEEDED="$seeded" -f "$wd/compare.awk" "$wd/base.f" "$wd/head.f"; then
      file_bad=1
    fi
  fi
  if [ "$have_base" -eq 0 ]; then
    if [ "$kind" = baseline ]; then
      printf 'WEAKENED %s: a new baseline file lets known findings pass; the merge base had none\n' "$path"
      file_bad=1
    fi
    if [ "$file_bad" -eq 1 ]; then weakened=1; fi
    continue
  fi
  if [ "$file_bad" -eq 0 ] && ! content_ok "$kind"; then
    case "$kind" in
      allow) printf 'WEAKENED %s: the advisory allow-list gained a line the merge base did not have\n' "$path" ;;
      baseline)
        if [ "$baseline_unreadable" -eq 1 ]; then printf 'UNREADABLE %s: %s (fail closed)\n' "$path" "$baseline_msg"; unreadable=1; continue; fi
        printf 'WEAKENED %s: %s\n' "$path" "$baseline_msg" ;;
      patterns) printf 'WEAKENED %s: comment-hygiene patterns were removed, edited or reordered (lines may only be added at the end)\n' "$path" ;;
      *) printf 'WEAKENED %s: gate script, runner or manifest changed (content differs from the merge base)\n' "$path" ;;
    esac
    file_bad=1
  fi
  if [ "$file_bad" -eq 1 ]; then weakened=1; fi
done < "$wd/kinds.tsv"

seeded_manifest_check compare
if [ "$weakened" -eq 0 ] && [ "$unreadable" -eq 0 ]; then eff_main; fi

added=$(git diff --no-renames --name-only --diff-filter=A "$mb" HEAD) || die "cannot list the files added since the merge base $mb"
while IFS= read -r path; do
  [ -n "$path" ] || continue
  case "$(printf '%s' "${path##*/}" | tr '[:upper:]' '[:lower:]')" in
    eslint.config.js | eslint.config.mjs | eslint.config.cjs | eslint.config.ts | eslint.config.mts | eslint.config.cts)
      if eff_new_config "$path"; then
        printf 'WEAKENED %s: new eslint config in a folder that had none at the merge base; the ratchet cannot compare it with a base config, so it could switch rules off or ignore files there\n' "$path"
        weakened=1
      fi
      ;;
  esac
  why=$(shadow_reason "$path")
  src=$?
  if [ "$src" -ge 2 ]; then die "cannot check $path against the ratcheted config files"; fi
  if [ "$src" -eq 0 ]; then
    printf 'WEAKENED %s: new config file competes with a ratcheted one (%s)\n' "$path" "$why"
    weakened=1
  fi
done < <(printf '%s\n' "$added")

if [ "$weakened" -eq 1 ]; then
  echo "gate-ratchet: FAIL, a gate is weaker than at the merge base ($checked config files compared)"
  echo "Fix: restore each WEAKENED setting above to its merge-base value. If the rule is wrong for the whole project, change it in its own reviewed change that touches only that config."
  exit 1
fi
if [ "$unreadable" -eq 1 ]; then
  echo "gate-ratchet: FAIL, a gate config file could not be read ($checked config files compared)"
  echo "Fix: make the file parseable again (restore it from the merge base), then rerun."
  exit 2
fi
echo "gate-ratchet: ok, no gate weaker than at the merge base ($checked config files compared)"
