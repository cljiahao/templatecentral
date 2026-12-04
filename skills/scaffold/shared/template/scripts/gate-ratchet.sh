#!/usr/bin/env bash
# Gate-config ratchet: gate-ratchet.sh <base-ref|auto>. Fails when HEAD weakens a gate versus the merge base. Offline; runs the merge-base copy of itself and reads tracked files through git only.
# gate-ratchet.sh --list-guarded [ref] prints "kind<TAB>path<TAB>enforced" for every tracked file the ratchet compares; enforced is 1 when the allow-gate-change label can never waive the kind. ci-gates.sh, verify-harness.sh, protect-files.sh and the tests read that one list.
# Scope: the ratchet guards gate scripts and the files that call them, thresholds, test and install scripts and their flags, lint and test-runner settings, and conftest collection control. Test bodies are covered by the coverage gate, not by the ratchet.
# Guarded set, derived from the tracked tree, never listed by hand: each file under .claude/hooks/, each .claude/*.sh, .claude/settings.json, every scripts/ or .claude/ path named in a hook, .claude/*.sh, gates.txt, scripts/, lefthook, a Node hook-manager folder, CI file, Makefile or package.json gate script, and every protect-files.sh pattern except instruction, invariant, agent, MCP, image and merge-snapshot entries. Skill, agent, rule and markdown files are never read. Parsed configs keep their parsed comparison; the rest are compared by content.
# Test scripts: every package.json script whose name has a test, coverage, lint, typecheck, build, check, verify, ci, format or audit word keeps its word list. Any change is a finding except these known-safe words: --reporter, --coverage.reporter, --outputFile (with or without a value), --coverage.reportsDirectory=, --silent, --color, --no-color. A script that is gone is a finding; a new script is covered by the flag checks and the CI and lefthook comparison.
# pytest: any change to a [tool.pytest.ini_options] key or a new key is a finding, except raising --cov-fail-under and the markers, pythonpath and asyncio_default_fixture_loop_scope keys.
# import-linter: every key of [tool.importlinter] and its contracts must stay as it was (layers, root_packages, ignore_imports); a new .importlinter or setup.cfg competes with it.
# Type checkers: tsconfig and pyright strictness may tighten, never loosen; a new tsconfig or pyright config may not switch strictness off.
# Closed list of config keys the ratchet reads beyond the above: pnpm-workspace.yaml strictDepBuilds, ignoreScripts and blockExoticSubdeps (allow-list: only the literal safe value true passes, false is a fact, any other value or key form the reader cannot judge is UNREADABLE), tsconfig files (an empty list, or one holding only empty strings, is a fact), eslint no-empty (any allowEmptyCatch other than literal false is a fact; options, or any key written with a backslash (no-empty options, a quoted pnpm-workspace.yaml key, a tsconfig or pyright key, an eslint rule name), cannot be read and are UNREADABLE), .npmrc ignore-scripts (true safe, false a fact) and dangerously-allow-all-builds (false safe, true a fact; blanks stripped and one matching quote pair removed, any other value UNREADABLE), and every vitest*.config.* file (an existing one is compared by its facts; a new one beside a vite or vitest config is WEAKENED). A value the readers cannot parse fails closed; nothing they read is skipped.
# Gate-time budget: .claude/gate-budget.conf may not be deleted, and its three limits may not rise; a conf with no merge-base copy is held to the seeded defaults (600, 180, 25) and may not set a higher limit or leave one out. The kind is not enforced, so a human applying the allow-gate-change label can waive a raise or a deletion, by design.
# Allow-lists: dep-audit-allow.txt may only lose lines; comment-hygiene-patterns.txt may only gain lines at the end.
# Seeded-file exemptions: when the merge base has .claude/harness.json, a new entry, a changed origin_hash or a path added to .claude/seeded-paths.txt is WEAKENED, a dropped manifest is WEAKENED, an entry or list line removed is fine, and an unreadable or duplicated manifest is UNREADABLE. The seedmf kind is not enforced, so the human-applied allow-gate-change label waives WEAKENED (the bless, upgrade and refresh routes change hashes and entries and need it); UNREADABLE is never waived. When the merge base has .claude/gates.txt but no manifest, a manifest added in this change is WEAKENED (human waiver only). Without any harness at the merge base (adoption) one NOTE counts the exempt files.
# First push: with no base ref at all, every manifest entry is judged by its class (fp_class): gate scripts, hooks and lists by hash; project text by presence; lefthook.yml and the CI files by their whole content (each must equal the seeded file of the stack, carriage returns aside, so an extra step, job or hook is refused too), and the .claude/.harness-base/ mirror by the manifest hashes; the project-owned test, coverage, lint, type, duplication, package and workspace configs by their facts (the same facts.awk and compare.awk as a merge-base file) against the facts of the seeded config, held in fp_seeded and generated in the plugin repository by scripts/seeded-facts.sh, with any new config file a tool would read instead of them WEAKENED. A weakened pinned file names how to change it legitimately: after the first push through the normal path, or with .claude/regen-harness.sh. No harness file may sit outside the manifest, and a history of several commits is held to its root commit's manifest. A missing, malformed or unreadable manifest, harness files with every anchor file gone, a shallow clone or a remote-tracking ref that is not the base fails closed; a single commit has no in-repo anchor, so a self-consistent forged manifest in one commit cannot be told from the scaffold.
# Effective eslint config (TypeScript stacks, needs installed dependencies): scripts/eslint-effective.mjs of the merge base prints, for the merge-base tree and for HEAD, every error-severity rule with its options, the processor, parser, parser options and linter options per lintable file. A rule that was an error and no longer is with the same options, a file that was linted and is now ignored, a new processor, a changed parser or parser options, or a lower report-unused or inline-config setting is a finding; so is a new eslint.config.* in a folder that had none at the merge base. A helper failure, missing node or missing node_modules fails closed. It runs when a tracked script, config, JSON, ignore or eslint.config.* file changed, and is skipped when the merge base has no helper.
# Documented limits of that check: a config that behaves differently when it detects the ratchet (environment sniffing), changes inside node_modules, and rule options that embed an absolute path (the two trees live in different folders).
set -uo pipefail

die() {
  printf 'gate-ratchet: %s\n' "$1" >&2
  exit 2
}
  . "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "gate-ratchet: scripts/lib.sh is missing or unreadable" >&2; exit 2; }
  declare -F tc_lib_loaded > /dev/null || { echo "gate-ratchet: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

list_mode=""
table_mode=""
no_base=""
if [ "${1:-}" = --list-guarded ]; then list_mode=1; list_ref=${2:-HEAD}; fi
if [ "${1:-}" = --seeded-table ]; then table_mode=1; table_stack=${2:-}; fi
wd=$(mktemp -d "${TMPDIR:-/tmp}/gate-ratchet.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$wd"' EXIT

if [ -n "$table_mode" ]; then
  :
elif [ -z "$list_mode" ]; then
  base_ref=${1:-}
  if [ "$base_ref" = auto ]; then
    base_ref=""
    base_ref=$(resolve_base) || base_ref=""
    if [ -z "$base_ref" ]; then
      # No candidate ref: this is a first push only when nothing hints at a base; a remote-tracking ref, a configured upstream or a shallow clone means a base may exist but is not here.
      git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository"
      git rev-parse --verify -q 'HEAD^{commit}' >/dev/null 2>&1 || die "no commit to check yet"
      remotes=$(git for-each-ref --count=1 --format='%(refname)' refs/remotes) || die "cannot list the remote-tracking refs"
      [ -z "$remotes" ] || die "remote-tracking refs exist but none is the upstream, origin/HEAD, origin/main or origin/master; pass the base ref (for example gate-ratchet.sh origin/main)"
      shallow_file=$(git rev-parse --git-path shallow) || die "cannot locate the shallow file"
      [ ! -e "$shallow_file" ] || die "this is a shallow clone, so a base may exist but is not here; fetch full history"
      # Exit 1 is the answer "detached" or "unset"; any other status is a git failure, which is never read as "no upstream".
      sym_rc=0; cur_branch=$(git symbolic-ref -q --short HEAD 2>/dev/null) || sym_rc=$?
      [ "$sym_rc" -le 1 ] || die "cannot read the current branch"
      if [ -n "$cur_branch" ]; then
        cfg_rc=0; git config --get "branch.$cur_branch.merge" >/dev/null 2>&1 || cfg_rc=$?
        case "$cfg_rc" in
          0) die "branch $cur_branch has an upstream configured but its ref is not here; fetch it or pass the base ref" ;;
          1) ;;
          *) die "cannot read the git config of branch $cur_branch" ;;
        esac
      fi
      # A fetch or clone that left no ref behind (FETCH_HEAD, or a clone, pull, fetch or merge of origin in the HEAD reflog) means a base existed: the same signs the change-size gate reads, so both decide a first push alike.
      fh=$(git rev-parse --git-path FETCH_HEAD) || die "cannot locate FETCH_HEAD"
      [ ! -s "$fh" ] || die "FETCH_HEAD shows a fetch, so a base may exist but is not here; pass the base ref (for example gate-ratchet.sh origin/main)"
      reflog_msgs=$(git reflog show --format=%gs HEAD) || die "cannot read the HEAD reflog"
      case "
$reflog_msgs" in
        *"
clone"* | *"
pull"* | *"
fetch"* | *"
merge origin"*) die "the HEAD reflog shows a clone, pull, fetch or merge of origin, so a base may exist but is not here; pass the base ref (for example gate-ratchet.sh origin/main)" ;;
      esac
      # In CI the base branch is always meant to be there, so a missing one is a broken checkout, never a first push.
      if [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${TF_BUILD:-}" ] || { [ -n "${CI:-}" ] && [ "${CI:-}" != false ]; }; then
        die "no base branch found (no upstream, origin/main or origin/master), so the ratchet cannot run in CI; fetch the base branch with full history"
      fi
      no_base=1
    fi
  fi
  base_ref=$(full_ref "$base_ref")
  [ -n "$base_ref" ] || [ -n "$no_base" ] || die "usage: gate-ratchet.sh <base-ref|auto> (for example origin/main; auto picks the upstream or origin/main)"
  if [ -z "$no_base" ]; then
    git rev-parse --git-dir >/dev/null 2>&1 || die "not a git repository"
    mb=$(git merge-base "$base_ref" HEAD 2>/dev/null) || die "no merge base between $base_ref and HEAD (check out with full history)"

    # A PR must not rewrite the checker that judges it: run the merge-base copy when the base has one.
    if [ -z "${GATE_RATCHET_REEXEC:-}" ]; then
      base_ratchet=$(git ls-tree --name-only "$mb" -- scripts/gate-ratchet.sh) || die "cannot list the merge base $mb"
      if [ -n "$base_ratchet" ]; then
        git show "$mb:scripts/lib.sh" > "$wd/lib.sh" 2> /dev/null || die "the merge base $mb has no scripts/lib.sh, so its gate-ratchet.sh cannot run; restore scripts/lib.sh at the base"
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
    vitest.config.* | vite.config.* | vitest.workspace.* | jest.config.* | */vitest.config.* | */vite.config.* | */vitest.workspace.* | */jest.config.*) KIND=vitest ;;
    vitest*.config.* | */vitest*.config.*) KIND=vitest ;;
    .coveragerc | */.coveragerc) KIND=coveragerc ;;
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
    .claude/allowed-licences.txt | */.claude/allowed-licences.txt | .claude/licence-exceptions.txt | */.claude/licence-exceptions.txt | .claude/change-size-exclude.txt | */.claude/change-size-exclude.txt | .claude/release-age-exclude.txt | */.claude/release-age-exclude.txt | scripts/check-comments.licences.txt | */scripts/check-comments.licences.txt) KIND=lines ;;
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
    vitest?*.config.*)
      case "${name#*.config.}" in js | mjs | cjs | ts | mts | cts | json) ;; *) return 1 ;; esac
      for f in vite vitest; do
        if gs_test awk -v pre="${dir}${f}.config." 'index($0, pre) == 1 && substr($0, length(pre) + 1) ~ /^([cm]?[jt]s|json)$/ { hit = 1 } END { exit !hit }' "$wd/base.paths"; then
          echo "a second vitest config can carry its own coverage thresholds, and a run reads only the config it is pointed at"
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
      # gb.sh sources lib.sh beside itself in $wd; this run may be the re-exec child, whose $wd has no lib.sh yet.
      git show "$mb:${pre}scripts/lib.sh" > "$wd/lib.sh" 2>/dev/null || die "the merge base $mb has no ${pre}scripts/lib.sh, so ${pre}scripts/gate-baseline.sh cannot run; restore scripts/lib.sh at the base"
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

# Fails closed when a template literal holds a ${...} substitution with a { or [ or a backtick inside, or one that never closes.
# The string skip jumps the whole literal, so a computed key or rules object inside the substitution would never be judged.
# The scan for the closing } skips quoted strings, so a quoted } does not end it early. A plain ${name} or ${a.b} passes.
# An unquoted / inside a substitution (a comment, a regex literal or a division) also fails closed: its } would end the scan early.
function tpl_guard(s,   r, e, inner, n, q, c, ch, sl) {
  r = s
  while ((e = index(r, "${")) > 0) {
    r = substr(r, e + 2)
    n = length(r); q = ""; e = 0; sl = 0
    for (c = 1; c <= n; c++) {
      ch = substr(r, c, 1)
      if (q != "") { if (ch == "\\") c++; else if (ch == q) q = "" }
      else if (ch == "'" || ch == "\"" || ch == "`") q = ch
      else if (ch == "/") { sl = 1; break }
      else if (ch == "}") { e = c; break }
    }
    inner = (e > 0) ? substr(r, 1, e - 1) : r
    if (sl || e == 0 || index(inner, "{") || index(inner, "[") || index(inner, "`")) fail("a template string holds a ${...} substitution with a brace, bracket or backtick inside, so a key or rule set there cannot be read: " oneline(substr(s, 1, 40)))
    r = substr(r, e + 1)
  }
}

# Brace structure of T: OPN opens in order, CL their closes, PAR the enclosing open; strings are skipped.
function brace_map(   i, n, c, j, ch, sp) {
  n = length(T); NO = 0; sp = 0; i = 1
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "'" || c == "\"" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      if (c == "`") tpl_guard(substr(T, i, j - i + 1))
      i = j + 1; continue
    }
    if (c == "{") { NO++; OPN[NO] = i; sp++; STK[sp] = i; PAR[i] = (sp > 1) ? STK[sp - 1] : 0; CL[i] = n + 1 }
    else if (c == "}" && sp > 0) { CL[STK[sp]] = i; sp-- }
    i++
  }
}

# True when the innermost object around index p is the value of a rules key.
function in_rules(p,   k, o, best) {
  best = 0
  for (k = 1; k <= NO; k++) { o = OPN[k]; if (o < p && CL[o] > p) best = o }
  if (!best) return 0
  return rules_obj(best)
}

# True when the { at index o is the value of a rules key: rules, 'rules' or "rules", then :, with any whitespace around the colon. T has its comments blanked, so whitespace also covers any comment between them, however long.
function rules_obj(o,   j, q, b) {
  j = o - 1
  while (j > 0 && substr(T, j, 1) ~ /[ \t\n\r]/) j--
  if (j < 1 || substr(T, j, 1) != ":") return 0
  j--
  while (j > 0 && substr(T, j, 1) ~ /[ \t\n\r]/) j--
  q = ""
  if (j > 0 && substr(T, j, 1) ~ /['"`]/) { q = substr(T, j, 1); j-- }
  if (j < 5 || substr(T, j - 4, 5) != "rules") return 0
  if (j == 5) return (q == "")
  b = substr(T, j - 5, 1)
  return (q == "") ? (b !~ /[A-Za-z0-9_$]/) : (b == q)
}

# Every computed key [ ... ]: in the whole config, not only inside a rules object that the reader can see: an object can reach a rules key through a spread, a ternary, Object.assign, an array index or a computed or backtick rules key. A [ right after { or a comma whose matching ] is followed by a colon is a computed key; its text fails closed when it holds a backslash, or holds a quote without being exactly one plain quoted string. A bare name such as [k] is judged only inside a rules object (rules_keys), so a key outside one is not refused.
function computed_keys(   n, i, c, p, j, ch, d, w, k) {
  n = length(T); i = 1
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "'" || c == "\"" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      if (c == "`") tpl_guard(substr(T, i, j - i + 1))
      i = j + 1; continue
    }
    if (c == "[") {
      p = i - 1
      while (p > 0 && substr(T, p, 1) ~ /[ \t\n\r]/) p--
      if (p > 0 && substr(T, p, 1) ~ /[{,]/) {
        d = 0; j = i
        while (j <= n) {
          ch = substr(T, j, 1)
          if (ch == "'" || ch == "\"" || ch == "`") { w = ch; j++; while (j <= n && substr(T, j, 1) != w) { if (substr(T, j, 1) == "\\") j++; j++ }; j++; continue }
          if (ch ~ /[[({]/) d++
          else if (ch ~ /[])}]/) { d--; if (!d) break }
          j++
        }
        k = j + 1
        while (k <= n && substr(T, k, 1) ~ /[ \t\n\r]/) k++
        if (j <= n && substr(T, k, 1) == ":") {
          w = substr(T, i + 1, j - i - 1); gsub(/^[ \t\n]+|[ \t\n]+$/, "", w)
          if ((index(w, "\\") || w ~ /['"`]/) && w !~ /^'[^'\\]*'$/ && w !~ /^"[^"\\]*"$/ && !(w ~ /^`[^`\\]*`$/ && index(w, "${") == 0)) fail("a computed key is built from something other than one plain quoted string, or holds a backslash, so the name it sets cannot be read: " oneline(substr(T, i, 40)))
        }
      }
    }
    i++
  }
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

# no-empty options (index i is just after the severity): none, or one object literal whose allowEmptyCatch is only ever the literal false. Any other allowEmptyCatch (true, !0, 1, a variable, a shorthand, nested) is a fact; an options argument that is not an object literal, or one with a spread, a computed key or any backslash, cannot be read and fails closed.
function no_empty(i, arr, key,   q, n, body, r, after, flagged) {
  if (!arr) return
  n = length(T); q = i
  if (substr(T, i - 1, 1) == "]") return
  if (substr(T, i - 1, 1) == ",") q = i - 1
  while (q <= n && substr(T, q, 1) ~ /[ \t\n]/) q++
  if (substr(T, q, 1) == "]") return
  if (substr(T, q, 1) != ",") fail("no-empty is set in a form the reader cannot judge: " oneline(substr(T, q, 30)))
  q++
  while (q <= n && substr(T, q, 1) ~ /[ \t\n]/) q++
  if (substr(T, q, 1) != "{") fail("no-empty options are not an object literal, so allowEmptyCatch cannot be read: " oneline(substr(T, q, 30)))
  body = substr(T, q, CL[q] - q + 1)
  if (body ~ /[.][.][.]/ || body ~ /[[]/) fail("no-empty options use a spread or a computed key, so allowEmptyCatch cannot be read")
  if (body ~ /[\\]/) fail("no-empty options hold a backslash, so a key could hide allowEmptyCatch behind an escape and cannot be read")
  flagged = 0; r = body
  while (match(r, /allowEmptyCatch/)) {
    after = substr(r, RSTART + RLENGTH)
    if (after !~ /^["']?[ \t\n]*:[ \t\n]*false[ \t\n]*([,}]|$)/) flagged = 1
    r = after
  }
  if (flagged) emit("set", "allow-empty-catch", key)
}

# Keys of a rules object: a computed key [ ... ] must hold exactly one plain quoted string ('...', "..." or a backtick string with no ${) with no backslash, and a getter, setter or method-style key is refused, because the reader cannot tell which rule such a key names. Both fail closed. A spread (...) is left to the preset check.
function rules_keys(   k, o, p, e, d, c, j, ch, kt, ks, w) {
  for (k = 1; k <= NO; k++) {
    o = OPN[k]
    if (!rules_obj(o)) continue
    e = CL[o]; p = o + 1
    while (p < e) {
      while (p < e && substr(T, p, 1) ~ /[ \t\n,]/) p++
      if (p >= e) break
      c = substr(T, p, 1); ks = p; kt = "key"
      if (substr(T, p, 3) == "...") kt = "spread"
      else if (c == "[") {
        d = 0; j = p
        while (j < e) {
          ch = substr(T, j, 1)
          if (ch == "'" || ch == "\"" || ch == "`") { w = ch; j++; while (j < e && substr(T, j, 1) != w) { if (substr(T, j, 1) == "\\") j++; j++ }; j++; continue }
          if (ch ~ /[[({]/) d++
          else if (ch ~ /[])}]/) { d--; if (!d) break }
          j++
        }
        w = substr(T, p + 1, j - p - 1); gsub(/^[ \t\n]+|[ \t\n]+$/, "", w)
        if (w !~ /^'[^'\\]*'$/ && w !~ /^"[^"\\]*"$/ && !(w ~ /^`[^`\\]*`$/ && index(w, "${") == 0)) fail("a rules key is computed from something other than one plain quoted string, so the rule it names cannot be read: " oneline(substr(T, ks, 40)))
        p = j + 1
      } else if (c == "'" || c == "\"" || c == "`") {
        j = p + 1; while (j < e && substr(T, j, 1) != c) { if (substr(T, j, 1) == "\\") j++; j++ }
        p = j + 1
      } else if (c ~ /[A-Za-z0-9_$*#@-]/) {
        j = p; while (j < e && substr(T, j, 1) ~ /[A-Za-z0-9_$*#@\/.-]/) j++
        w = substr(T, p, j - p); p = j
        if (w ~ /^[*]/) fail("a rules key is a generator method, so the rule it names cannot be read: " oneline(substr(T, ks, 40)))
        if (w ~ /^(get|set|async|static)$/) { j = p; while (j < e && substr(T, j, 1) ~ /[ \t\n]/) j++; if (substr(T, j, 1) !~ /[:,}]/) fail("a rules key is a getter, setter or method, so the rule it names cannot be read: " oneline(substr(T, ks, 40))) }
      } else fail("a rules key has a form the reader cannot judge: " oneline(substr(T, ks, 40)))
      if (kt == "key") { j = p; while (j < e && substr(T, j, 1) ~ /[ \t\n]/) j++; if (substr(T, j, 1) == "(") fail("a rules key is a method, so the rule it names cannot be read: " oneline(substr(T, ks, 40))) }
      d = 0
      while (p < e) {
        ch = substr(T, p, 1)
        if (ch == "'" || ch == "\"" || ch == "`") { w = ch; p++; while (p < e && substr(T, p, 1) != w) { if (substr(T, p, 1) == "\\") p++; p++ }; p++; continue }
        if (ch ~ /[[({]/) d++
        else if (ch ~ /[])}]/) d--
        else if (ch == "," && d == 0) break
        p++
      }
    }
  }
}

function do_eslint(   from, m, name, rest, sev, seen, p, opt, sc, key, lim, ne_seen, ne_all) {
  code_scan()
  seen = 0; from = 1; ne_seen = 0
  brace_map()
  computed_keys()
  rules_keys()
  # A key is a bare or quoted name, or a computed key that is one plain quoted string (rules_keys refuses every other computed key).
  while (find("(['\"`][@A-Za-z0-9/_.-]+['\"`][ \t\n]*[]]|['\"]?[@A-Za-z0-9/_.-]+['\"]?)[ \t\n]*:[ \t\n]*([[][ \t\n]*)?(['\"](off|warn|error)['\"]|[012][],} \t\n])", from)) {
    sc = scope_of(MS)
    m = substr(T, MS, ML); from = MS + ML
    name = substr(m, 1, index(m, ":") - 1); gsub(/['"`\] \t\n]/, "", name)
    rest = substr(m, index(m, ":") + 1)
    sev = (rest ~ /off|^[ \t\n]*[[]?[ \t\n]*0/) ? 0 : ((rest ~ /warn|^[ \t\n]*[[]?[ \t\n]*1/) ? 1 : 2)
    key = (sc == "global") ? name : name "#" sc
    lim = (sc == "global") ? name ".limit" : name ".limit#" sc
    emit("sev", key, sev); seen = 1
    if (sev < 2 && in_rules(MS)) emit("set", "rule-below-error", key)
    p = substr(T, from)
    if (name == "no-empty") { ne_seen++; no_empty(from, rest ~ /^[ \t\n]*[[]/, key) }
    if (match(p, /^[ \t\n]*,[ \t\n]*[0-9]+[ \t\n]*[],]/)) emit("max", lim, num_in(substr(p, 1, RLENGTH)))
    else if (match(p, /^[ \t\n]*,[ \t\n]*[{][^}]*(max|maximum|threshold|complexity)[ \t\n]*:[ \t\n]*[0-9]+/)) { opt = substr(p, 1, RLENGTH); sub(/.*:[ \t\n]*/, "", opt); emit("max", lim, opt) }
  }
  from = 1; ne_all = 0
  while (find("(^|[^A-Za-z0-9_$./@-])[\"'`]?no-empty[\"'`]?([ \t\n]*[]])?[ \t\n]*:", from)) { ne_all++; from = MS + ML }
  if (ne_all > ne_seen) fail("no-empty is set in a form the reader cannot judge (its value is not a severity or a [severity, options] array)")
  from = 1
  # One rule for an escaped key at any value: a quoted key (', " or a backtick, each matched with its own closing quote) holding a backslash, after {, a comma or [ (a computed key), then :. A string after ? is a ternary branch, not a key, so it does not count.
  if (find("(^|[{,[])[ \t\n]*('[^'\n]*[\\\\][^'\n]*'|\"[^\"\n]*[\\\\][^\"\n]*\"|`[^`\n]*[\\\\][^`\n]*`)[ \t\n]*[]]?[ \t\n]*:", from)) fail("a rule name with a backslash is set to a value the reader cannot judge, so the rule behind the escape cannot be read: " oneline(substr(T, MS, 40)))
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

# A .coveragerc: the fail_under of its [report] section is a floor that may only rise; a repeated one or one that is not a plain decimal cannot be read.
function do_coveragerc(   n, i, L, line, sect, v, seen) {
  n = split(T, L, "\n"); sect = ""
  for (i = 1; i <= n; i++) {
    line = L[i]
    if (line ~ /^[ \t]*[#;]/) continue
    if (line ~ /^[ \t]*[[][^]]*[]]/) { sect = line; gsub(/[][ \t]/, "", sect); sub(/[#;].*$/, "", sect); continue }
    if (sect == "report" && line ~ /^fail_under[ \t]*[=:]/) {
      v = line; sub(/^fail_under[ \t]*[=:][ \t]*/, "", v); sub(/[ \t]*[#;].*$/, "", v); sub(/[ \t]+$/, "", v)
      if (!plain_num(v)) fail("coverage fail_under is not a plain decimal literal: " v)
      if (seen++) fail("coverage fail_under is given twice, so the file cannot be read reliably")
      emit("min", "coverage-fail_under", v)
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
    if (substr(T, p, 1) != "\"") { if (substr(T, p, 1) != "}") fail("a key is not a quoted name, so the rest of the file is unread: " substr(T, p, 20)); break }
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    if (key ~ /\\/) fail("tsconfig key with an escape sequence: " key)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (key == "compilerOptions") ts_options(p)
    else if (key == "extends") emit("cfg", "extends", vtext(p))
    else if (key == "exclude") strict_array(p, "set", "exclude")
    else if (key == "include" || key == "files") {
      strict_array(p, "req", key)
      if (key == "files") { v = vtext(p); gsub(/""|''|``/, "", v); if (v ~ /^\[[ \t\n,]*\]$/) emit("set", "files", "empty") }
    }
    v = vtext(p); p = VEND
  }
  if (p > n) fail("the top-level object is not closed")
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
    if (substr(T, p, 1) != "\"") { if (substr(T, p, 1) != "}") fail("a key is not a quoted name, so the rest of the file is unread: " substr(T, p, 20)); break }
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    if (key ~ /\\/) fail("pyrightconfig key with an escape sequence: " key)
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
  if (p > n) fail("the top-level object is not closed")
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
# strictDepBuilds, ignoreScripts and blockExoticSubdeps are safe only as the plain literal true at column 0. The weak literal false is a fact; any other value, and any other spelling or place of the key (nested, flow style, spaced colon), cannot be judged and fails closed.
function pnpm_switch(line,   k, v) {
  match(line, /(strictDepBuilds|ignoreScripts|blockExoticSubdeps)/); k = substr(line, RSTART, RLENGTH)
  if (line !~ ("^" k ":[ \t]*[^ \t]")) fail("pnpm-workspace.yaml has " k " in a form the reader cannot judge (nested, flow style, quoted with a space, or with no value): " substr(line, 1, 60))
  v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v)
  if (yes(v)) return
  if (no(v)) { emit("set", k, "false"); return }
  fail("pnpm-workspace.yaml " k " is not the plain literal true or false: " v)
}
function do_pnpmws(   i, n, L, line, v, inbuilds, inlist) {
  n = split(T, L, "\n"); inbuilds = 0; inlist = ""
  for (i = 1; i <= n; i++) {
    if (L[i] ~ /^[ \t]*#/) continue
    if (L[i] ~ /^[ \t]*([-][ \t]+)?["'][^"']*[\\][^"']*["'][ \t]*:/) fail("pnpm-workspace.yaml has a quoted key with a backslash, which can hide a switch key behind an escape and cannot be read: " substr(L[i], 1, 60))
    line = norm_yaml(L[i])
    if (line ~ /(strictDepBuilds|ignoreScripts|blockExoticSubdeps)/) { pnpm_switch(line); continue }
    if (line ~ /^[^ \t#-]/) { inbuilds = (line ~ /^allowBuilds:/); inlist = ""; if (line ~ /^(onlyBuiltDependencies|minimumReleaseAgeExclude|neverBuiltDependencies):/) { inlist = line; sub(/:.*$/, "", inlist) } }
    if (inlist != "" && line ~ /^[ \t]*-[ \t]/) { v = line; sub(/^[ \t]*-[ \t]+/, "", v); gsub(/^[ \t'"'"'"]+|[ \t'"'"'"]+$/, "", v); if (inlist != "neverBuiltDependencies") emit("set", inlist, v); continue }
    if (line ~ /^minimumReleaseAge:/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (!plain_num(v)) fail("minimumReleaseAge is not a plain number"); emit("min", "minimumReleaseAge", v) }
    else if (line ~ /^minimumReleaseAgeExclude:/) emit("set", "minimumReleaseAgeExclude", "present")
    else if (line ~ /^dangerouslyAllowAllBuilds:/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (yes(v)) emit("set", "dangerouslyAllowAllBuilds", "true") }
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

# ignore-scripts is safe only as true; false is a fact. dangerously-allow-all-builds is safe only as false or absent; true is a fact. Blanks are stripped and one matching quote pair around the key or around the value is removed; any other value (a quote anywhere else included), or the key with no value, cannot be judged and fails closed.
function unquote(x) {
  if (length(x) >= 2 && (x ~ /^".*"$/ || x ~ /^'.*'$/)) return substr(x, 2, length(x) - 2)
  return x
}
function npmrc_switch(k, v, safe, weak) {
  if (v == safe) return
  if (v == weak) { emit("set", "npmrc", k "=" weak); return }
  fail(".npmrc " k " is not the plain literal true or false: " v)
}
function do_npmrc(   i, n, L, line, k, v) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; sub(/\r$/, "", line); line = tolower(line); gsub(/[ \t]+/, "", line)
    if (line ~ /^[#;]/) continue
    k = line; sub(/=.*$/, "", k); k = unquote(k)
    if (k == "ignore-scripts" || k == "dangerously-allow-all-builds") {
      if (line !~ /=/) fail(".npmrc has " k " with no value: " substr(line, 1, 60))
      v = line; sub(/^[^=]*=/, "", v); v = unquote(v)
      if (k == "ignore-scripts") npmrc_switch(k, v, "true", "false")
      else npmrc_switch(k, v, "false", "true")
    }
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
  else if (K == "coveragerc") do_coveragerc()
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
#   struct: lefthook.yml and the CI files; each must equal the seeded file of the stack (fp_struct).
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
pyproject	set	extend-exclude	scripts/assertless_tests_py.py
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
# fp_wholefile <stack>: the hash and path of each seeded gate wiring file of the stack (lefthook.yml, the GitHub CI file, the Azure files); a first push must hold each tracked one byte for byte, carriage returns aside.
fp_wholefile() {
  case "$1" in
    fastapi)
      cat <<'SEEDED_HASHES'
ca6fa43b6f7055ea558d6cf0d9dacdec403006f5952253357c94f5f8209d46ff	lefthook.yml
89e06afffe9a62b027f43deb8552e13cc875f3076b8fff3d86e1e961e3b35a0f	.github/workflows/ci.yml
f56dfbf5c46f2579c50953cb4c739a7323be4ff6ceda41007389861892e0d2d4	azure-pipelines.yml
cc7399cea5d14b71dcfc49bc53584b1cfcd2ec4421d391aaba48629ccefa2a65	azure-pipelines/templatecentral-gates.yml
SEEDED_HASHES
      ;;
    nestjs)
      cat <<'SEEDED_HASHES'
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	lefthook.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.github/workflows/ci.yml
970a7388f41ce4022541cc643b1c8215d4d84fb8b2dc29fb526b93c78cc5b374	azure-pipelines.yml
cc7399cea5d14b71dcfc49bc53584b1cfcd2ec4421d391aaba48629ccefa2a65	azure-pipelines/templatecentral-gates.yml
SEEDED_HASHES
      ;;
    nextjs)
      cat <<'SEEDED_HASHES'
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	lefthook.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.github/workflows/ci.yml
970a7388f41ce4022541cc643b1c8215d4d84fb8b2dc29fb526b93c78cc5b374	azure-pipelines.yml
cc7399cea5d14b71dcfc49bc53584b1cfcd2ec4421d391aaba48629ccefa2a65	azure-pipelines/templatecentral-gates.yml
SEEDED_HASHES
      ;;
    vite-react)
      cat <<'SEEDED_HASHES'
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	lefthook.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.github/workflows/ci.yml
970a7388f41ce4022541cc643b1c8215d4d84fb8b2dc29fb526b93c78cc5b374	azure-pipelines.yml
cc7399cea5d14b71dcfc49bc53584b1cfcd2ec4421d391aaba48629ccefa2a65	azure-pipelines/templatecentral-gates.yml
SEEDED_HASHES
      ;;
  esac
}
# fp_files <stack>: the sha256 and path of every file a template-only scaffold of the stack writes (generated: scripts/seeded-facts.sh). A first push leaves a file out of whole-content judging only on an exact path and exact bytes row here; the table sits in this pinned script, so an edit to it is a gate-script change.
# The paths are stored with | for each slash, so that no script mentions a path under scripts/ or .claude/ and the guard scan does not take a seeded rules file for a gate file; fp_files turns the bars back.
fp_files() {
  fp_files_stored "$1" | tr '|' '/'
}
fp_files_stored() {
  case "$1" in
    fastapi)
      cat <<'SEEDED_FILES'
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|.harness-base|.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|.harness-base|.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|.harness-base|.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|.harness-base|.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|.harness-base|.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|.harness-base|.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|.harness-base|.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|.harness-base|.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|.harness-base|.claude|gates.txt
d4391df44c3eb55917446ae16262b45d70953694e6b14f37504249073ccf98ba	.claude|.harness-base|.claude|hooks|block-no-verify.sh
69939f2a7ce6744cef50a89706731415c48f8745a5188f1d6d090659fd7ac926	.claude|.harness-base|.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|.harness-base|.claude|hooks|lib-stdin.sh
ef86fab9f94788f3b7cc4387aa0d7fd3084e9fca5e5fbf8f8a74bbd9c54318a3	.claude|.harness-base|.claude|hooks|post-edit-comment-check.sh
ec82a61a1d391f4359fd18a00b8273b73a4b46ec8bbe49fc51e3731c55a25b39	.claude|.harness-base|.claude|hooks|post-edit-typecheck.sh
85440c0a19216ca1d5f66a1831b76a28fed5aebb08231958b326e36542e6ea2d	.claude|.harness-base|.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|.harness-base|.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|.harness-base|.claude|hooks|skill-usage-log.sh
ad07d51d016694210a6146f8208a37a79b5b11b2bf6eb6dfdf21675f8278d6f1	.claude|.harness-base|.claude|hooks|stop-checks.sh
f8a0608b5ba89c6f5beef7eced1c43f83c21c3344262f8fcb6240dd6422e29bb	.claude|.harness-base|.claude|hooks|subagent-stop.sh
20ec81995ed709d3e038e2f43eeb25fb6491c27cd4245db46398437baf080af7	.claude|.harness-base|.claude|hooks|user-prompt-guard.py
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|.harness-base|.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|.harness-base|.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|.harness-base|.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|.harness-base|.claude|release-age-exclude.txt
c2a95d39b93e2e9c3afeaf3c3b19ef158b2b1a5268b5bf3d64760a699738ef6b	.claude|.harness-base|.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|.harness-base|.claude|review-checklist.txt
459d6867f3df837bb863619eeba1d505c5da994230f248d22819a35d7b7db47b	.claude|.harness-base|.claude|seeded-paths.txt
d2a2904080c7c3f345b70beaecf5b0ae9b2371a87748e9610769080efd27640a	.claude|.harness-base|.claude|settings.json
51283eeb6d52ffc88f66a852cb5dca2a93655f5456fdc43d27dee927ed336888	.claude|.harness-base|.claude|skills|api-verify|SKILL.md
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|.harness-base|.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|.harness-base|.claude|skills|test-consolidate|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|.harness-base|.claude|verify-harness.sh
c34439d3ec8e70df23ecea08ffb63e5d750313cd5269a5c656a87a68a7c49629	.claude|.harness-base|.github|dependabot.yml
89e06afffe9a62b027f43deb8552e13cc875f3076b8fff3d86e1e961e3b35a0f	.claude|.harness-base|.github|workflows|ci.yml
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.claude|.harness-base|.gitleaks.toml
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.claude|.harness-base|.lefthook|commit-msg.sh
558cbfa7e1c0e7b89e28f537431a8753b049493862ae22f400419237f649754c	.claude|.harness-base|AGENTS.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	.claude|.harness-base|docs|adr|0001-test-each-behaviour-once.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	.claude|.harness-base|docs|harness.md
ca6fa43b6f7055ea558d6cf0d9dacdec403006f5952253357c94f5f8209d46ff	.claude|.harness-base|lefthook.yml
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	.claude|.harness-base|scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	.claude|.harness-base|scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	.claude|.harness-base|scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	.claude|.harness-base|scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	.claude|.harness-base|scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	.claude|.harness-base|scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	.claude|.harness-base|scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	.claude|.harness-base|scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	.claude|.harness-base|scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	.claude|.harness-base|scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	.claude|.harness-base|scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	.claude|.harness-base|scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	.claude|.harness-base|scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	.claude|.harness-base|scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	.claude|.harness-base|scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	.claude|.harness-base|scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	.claude|.harness-base|scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	.claude|.harness-base|scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	.claude|.harness-base|scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	.claude|.harness-base|scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	.claude|.harness-base|scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	.claude|.harness-base|scripts|check-review-record.sh
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	.claude|.harness-base|scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	.claude|.harness-base|scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	.claude|.harness-base|scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	.claude|.harness-base|scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	.claude|.harness-base|scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	.claude|.harness-base|scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	.claude|.harness-base|scripts|duplicate_tests_py.py
84d10ea43df30579ca62c7d212bff597b7a5d14fd2b2be631b636ee038ff3476	.claude|.harness-base|scripts|export-openapi.py
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	.claude|.harness-base|scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	.claude|.harness-base|scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	.claude|.harness-base|scripts|generate-sbom.sh
55604fae082ab98f07e6b263221a614e5399f46c1dbbf89aad5351eb68531748	.claude|.harness-base|scripts|hook-shim.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	.claude|.harness-base|scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	.claude|.harness-base|scripts|py-env.py
e0064665b086fb07593a255667c69dcc2080618666df6b6e1d14f8451d5ca5f5	.claude|.harness-base|scripts|py-test-dirs.sh
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	.claude|.harness-base|scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	.claude|.harness-base|scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	.claude|.harness-base|scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	.claude|.harness-base|scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	.claude|.harness-base|scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	.claude|.harness-base|scripts|test-budget.sh
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|gates.txt
d4391df44c3eb55917446ae16262b45d70953694e6b14f37504249073ccf98ba	.claude|hooks|block-no-verify.sh
69939f2a7ce6744cef50a89706731415c48f8745a5188f1d6d090659fd7ac926	.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|hooks|lib-stdin.sh
ef86fab9f94788f3b7cc4387aa0d7fd3084e9fca5e5fbf8f8a74bbd9c54318a3	.claude|hooks|post-edit-comment-check.sh
ec82a61a1d391f4359fd18a00b8273b73a4b46ec8bbe49fc51e3731c55a25b39	.claude|hooks|post-edit-typecheck.sh
85440c0a19216ca1d5f66a1831b76a28fed5aebb08231958b326e36542e6ea2d	.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|hooks|skill-usage-log.sh
ad07d51d016694210a6146f8208a37a79b5b11b2bf6eb6dfdf21675f8278d6f1	.claude|hooks|stop-checks.sh
f8a0608b5ba89c6f5beef7eced1c43f83c21c3344262f8fcb6240dd6422e29bb	.claude|hooks|subagent-stop.sh
20ec81995ed709d3e038e2f43eeb25fb6491c27cd4245db46398437baf080af7	.claude|hooks|user-prompt-guard.py
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|release-age-exclude.txt
c2a95d39b93e2e9c3afeaf3c3b19ef158b2b1a5268b5bf3d64760a699738ef6b	.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|review-checklist.txt
3851819b0e6dfc1930276dbc8181f5f03f44d8803f8cc17de11f6f036bc4a5ee	.claude|rules|fastapi.md
459d6867f3df837bb863619eeba1d505c5da994230f248d22819a35d7b7db47b	.claude|seeded-paths.txt
d2a2904080c7c3f345b70beaecf5b0ae9b2371a87748e9610769080efd27640a	.claude|settings.json
51283eeb6d52ffc88f66a852cb5dca2a93655f5456fdc43d27dee927ed336888	.claude|skills|api-verify|SKILL.md
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|skills|test-consolidate|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|verify-harness.sh
f653017b648f781dcb87349a24e97dffeb70609921c093f860cc7f021a58df41	.dockerignore
55cc958e854659ca6addaa8c12a3954f3c7afd78710d7cfbcb0bfaf10f038fd3	.env.example
c34439d3ec8e70df23ecea08ffb63e5d750313cd5269a5c656a87a68a7c49629	.github|dependabot.yml
89e06afffe9a62b027f43deb8552e13cc875f3076b8fff3d86e1e961e3b35a0f	.github|workflows|ci.yml
43b8d0938f205f63e03ef9bf24b77899b52dc91383dcae0c65672683f7ffbb1c	.gitignore
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.gitleaks.toml
dad71493182865313b83c70f7651196346669c78409784a0274d86fdb47ff8aa	.jscpd.json
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.lefthook|commit-msg.sh
558cbfa7e1c0e7b89e28f537431a8753b049493862ae22f400419237f649754c	AGENTS.md
d4a44fe67b98b29a691d075a2c499773a555a3799bbccac1b0572dce9156030a	CHANGELOG.md
2445fb2402262043a62bd6c5c8e5f952902ad2e115d7db276623c108d293208d	Dockerfile
0a19b2752a6c21cdd6fd9b74330c938e5a3f1042eded2c139428446d95de9c5f	FUTURE.md
4174391cb3afea88f9e116db0967791aca49da374c86e91b17ac667ed917d350	docker-entrypoint.sh
1983f9772efec802a4ed120049212cdcda57cd8be696bf6f630bf7cd97ac1c3c	docs|CONSTITUTION.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	docs|adr|0001-test-each-behaviour-once.md
981d5626d83b7e231fb3c7f3b7fab1ca15c79152aea54a047f7d336313eee449	docs|architecture.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	docs|harness.md
ca6fa43b6f7055ea558d6cf0d9dacdec403006f5952253357c94f5f8209d46ff	lefthook.yml
88581548a0a89a9ea4759b9de9261cd27bcf1083551b8c5726c7bb289c3d2609	pyproject.toml
504251a5eeb938827d4ae4189ac3d39d30ba4c4651acdbf602f691bc1964f16e	pyrightconfig.json
35097cf7fd9b982fcb90a352a2b87d8b9e7bb12bf25a3e3aa3e4cb1100384fb9	requirements-dev.txt
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	scripts|check-review-record.sh
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	scripts|duplicate_tests_py.py
84d10ea43df30579ca62c7d212bff597b7a5d14fd2b2be631b636ee038ff3476	scripts|export-openapi.py
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	scripts|generate-sbom.sh
55604fae082ab98f07e6b263221a614e5399f46c1dbbf89aad5351eb68531748	scripts|hook-shim.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	scripts|py-env.py
e0064665b086fb07593a255667c69dcc2080618666df6b6e1d14f8451d5ca5f5	scripts|py-test-dirs.sh
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	scripts|test-budget.sh
fdf01c2ee1cedcb1a811b73d54ec1c84e84cb28acedf5dfb20101995a2378a41	src|.env.default
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|api|__init__.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|api|routers|__init__.py
0d7cae69d0093de6c4dc881b6f44627b0e108fa5260510a580b8435a2b93d274	src|api|routers|example.py
223427aade91963287c8417b96b6d35c4bf65c946dea07f8176d46d9e9917f5e	src|api|routes.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|api|schemas|__init__.py
ada7b093d85ec417b3f329cd660ed086556755d16b489f53087fe02588bb6a45	src|api|schemas|base.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|api|schemas|request|__init__.py
d3271f5d64df38f74366a1e8b5ff03c50f694efb9a7aaad667e03fc2da82a030	src|api|schemas|request|example.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|api|schemas|response|__init__.py
20f10932b7da5f1b9d89953d720ec24e43340e6ad9c02cc09f43501e9532a2f7	src|api|schemas|response|example.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|api|services|__init__.py
347647269ad655e1cd3928aec6c314600f89375f1adb7e08de1b172b324358d9	src|api|services|example.py
68b7e05a36fb9d0ff3491ba3af593373f970961b9a8cb97dc8e74171ebdf447c	src|api|tags.py
ee7caa71f0818d0ca423e30f5c4b063e5e7a703685606ee7235385abee165310	src|app.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|constants|__init__.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|core|__init__.py
fc17ce46901c5629e63c99221cbe5523fd25d5493177307e73093c44edd52282	src|core|config.py
f9ec0ffd6650ec8a92300d848ef7fa8a61638bf059b7c7750e0332d22c264b86	src|core|directory_manager.py
0308b448856b12778add5404b57686d325a1b88c38bf66f46a604e0c65926b40	src|core|exceptions.py
fb1e8f90becf23cffeede929b011c1e3bf293ab953e11a4afc454486f135c1d2	src|core|logging.py
77aa90da4984e8c0469f75e9eb73e0f49686a686c35cf5752f66a971ef955535	src|core|security_headers.py
4e0d8d6ab0e86f47dcb8cb6324d1dc84b89154ed7d308a405ea04e24b143439b	src|core|uvicorn_log_config.json
d9ac8c8c0723e0c51ee072f258151e5d7058a8d35d3894512118bede27eadb1a	src|error_handler.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|logic|__init__.py
8247157016abac7ab0529666a2f578a175f31253b88c83dac748a7fe24a88e47	src|main.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|models|__init__.py
b0df782fc8c64a29022aa89914801c335608e1189f7169beb7f6295e51df0864	src|models|base.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|utils|__init__.py
d23613bc784ff5a9ab39af9dd9dd3d7cda63893958ba09295a10ddc5c24b3500	src|utils|date.py
2eed193efcfca22b82da83734564eec0b7ded92ba9361e48f1025a1bfe735dca	test|conftest.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	test|factories|__init__.py
bdcc34c42c679fdad6ba54160f3fad042a598cb402ac71068aaf5fb04b9bc776	test|factories|models.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	test|test_api|__init__.py
4cf36ea311a2d0f5befd6b496efca864357460dd8b59b0cb086b875cd43b475c	test|test_api|test_example.py
7fe21fbd42a4c4ec38727b87b4acfdedef04448cce3969a4d428fc33ec5a3b99	test|test_api|test_health.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	test|test_logic|__init__.py
5efbfe047f0b094b4dceae30073b08debc65f47c06db92b924eb897134e65bc6	test|test_main.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	test|test_models|__init__.py
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	test|test_utils|__init__.py
87e299879b4012134d4ab1c034bc9a6440b098c58e044456895fdf813385d204	test|test_utils|test_date.py
596cde394ac3506a78725eabc1e0500b73d0ba482762b60815e754668526b81e	test|test_utils|test_logging.py
6e061edaf34fa025a8236bc411649ce79029e3474da23289030e8c617de4fcc0	test|test_utils|test_security_headers.py
SEEDED_FILES
      ;;
    nestjs)
      cat <<'SEEDED_FILES'
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|.harness-base|.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|.harness-base|.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|.harness-base|.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|.harness-base|.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|.harness-base|.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|.harness-base|.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|.harness-base|.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|.harness-base|.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|.harness-base|.claude|gates.txt
b7fcf080af0a5704d962ef63a2bf5293c90bbb929ce4248aa57bc95b25c5e169	.claude|.harness-base|.claude|hooks|block-no-verify.sh
fef492e205c0d63ed55533bfb6eff66b332e600e2623fdf159171b920a0af9ea	.claude|.harness-base|.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|.harness-base|.claude|hooks|lib-stdin.sh
fa86f3af9968369c22b1361983e3c46dcebc299b73920596de44d4ab9038f410	.claude|.harness-base|.claude|hooks|post-edit-comment-check.sh
c56d809839ac6a986cc476971bf0ccc808c84d22e49112d7146401275a51b9d4	.claude|.harness-base|.claude|hooks|post-edit-typecheck.sh
5daf82908bb7ca95db20e8fb195ffc478e419b6066967cb52d6fe0940d378f81	.claude|.harness-base|.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|.harness-base|.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|.harness-base|.claude|hooks|skill-usage-log.sh
c94218d0cddb734cda11fcc73a89704ca1c666e78dad16400b4abf088c36faad	.claude|.harness-base|.claude|hooks|stop-checks.sh
29f0534dcf497e986a21d693da69fa5653416ab625d185aeabea047ee32f867e	.claude|.harness-base|.claude|hooks|subagent-stop.sh
7883f086d37e83a2e45e1da4abed01a9dc42e69e30f0b7797efab6a4390e007f	.claude|.harness-base|.claude|hooks|user-prompt-guard.cjs
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|.harness-base|.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|.harness-base|.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|.harness-base|.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|.harness-base|.claude|release-age-exclude.txt
ed29d2aebe2e3f5c852c1b9bd29aea87c0fa07b176c0de4823ce54f16af85de0	.claude|.harness-base|.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|.harness-base|.claude|review-checklist.txt
b0d3a1a093a0d8885be005fdc7b918a3d7315edd82df50568c4f11d8ab3a3440	.claude|.harness-base|.claude|seeded-paths.txt
6dd80b02208d66b2acfaf55f20bc875fcd003a476fb0cab8fc6d20f90e48af12	.claude|.harness-base|.claude|settings.json
66eaf32dab2335f6a69c5f51e8155cacbe2bb9d85cc4701de0225e675d4032c2	.claude|.harness-base|.claude|skills|nest-verify|SKILL.md
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|.harness-base|.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|.harness-base|.claude|skills|test-consolidate|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|.harness-base|.claude|verify-harness.sh
0472a1ed6b700e1548cc16a5cc8357b73f0df7e3e38d30f35d617548c3cd0b9b	.claude|.harness-base|.github|dependabot.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.claude|.harness-base|.github|workflows|ci.yml
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.claude|.harness-base|.gitleaks.toml
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.claude|.harness-base|.lefthook|commit-msg.sh
130143a80da307f859d1ac9385a8850192f1d5d0324bb875d1280a22bd37bdf2	.claude|.harness-base|AGENTS.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	.claude|.harness-base|docs|adr|0001-test-each-behaviour-once.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	.claude|.harness-base|docs|harness.md
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	.claude|.harness-base|lefthook.yml
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	.claude|.harness-base|scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	.claude|.harness-base|scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	.claude|.harness-base|scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	.claude|.harness-base|scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	.claude|.harness-base|scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	.claude|.harness-base|scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	.claude|.harness-base|scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	.claude|.harness-base|scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	.claude|.harness-base|scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	.claude|.harness-base|scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	.claude|.harness-base|scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	.claude|.harness-base|scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	.claude|.harness-base|scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	.claude|.harness-base|scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	.claude|.harness-base|scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	.claude|.harness-base|scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	.claude|.harness-base|scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	.claude|.harness-base|scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	.claude|.harness-base|scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	.claude|.harness-base|scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	.claude|.harness-base|scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	.claude|.harness-base|scripts|check-review-record.sh
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	.claude|.harness-base|scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	.claude|.harness-base|scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	.claude|.harness-base|scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	.claude|.harness-base|scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	.claude|.harness-base|scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	.claude|.harness-base|scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	.claude|.harness-base|scripts|duplicate_tests_py.py
32a4c641ed3fa587143c2638c02c8ee86dc7a57119ef87f7dfd435487c531144	.claude|.harness-base|scripts|eslint-effective.mjs
5cf243f9c1e927b4b5fa4bdbffc2cb7331643405b2cb15c2cebf4d44f2c42530	.claude|.harness-base|scripts|export-openapi.mjs
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	.claude|.harness-base|scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	.claude|.harness-base|scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	.claude|.harness-base|scripts|generate-sbom.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	.claude|.harness-base|scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	.claude|.harness-base|scripts|py-env.py
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	.claude|.harness-base|scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	.claude|.harness-base|scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	.claude|.harness-base|scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	.claude|.harness-base|scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	.claude|.harness-base|scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	.claude|.harness-base|scripts|test-budget.sh
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|gates.txt
b7fcf080af0a5704d962ef63a2bf5293c90bbb929ce4248aa57bc95b25c5e169	.claude|hooks|block-no-verify.sh
fef492e205c0d63ed55533bfb6eff66b332e600e2623fdf159171b920a0af9ea	.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|hooks|lib-stdin.sh
fa86f3af9968369c22b1361983e3c46dcebc299b73920596de44d4ab9038f410	.claude|hooks|post-edit-comment-check.sh
c56d809839ac6a986cc476971bf0ccc808c84d22e49112d7146401275a51b9d4	.claude|hooks|post-edit-typecheck.sh
5daf82908bb7ca95db20e8fb195ffc478e419b6066967cb52d6fe0940d378f81	.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|hooks|skill-usage-log.sh
c94218d0cddb734cda11fcc73a89704ca1c666e78dad16400b4abf088c36faad	.claude|hooks|stop-checks.sh
29f0534dcf497e986a21d693da69fa5653416ab625d185aeabea047ee32f867e	.claude|hooks|subagent-stop.sh
7883f086d37e83a2e45e1da4abed01a9dc42e69e30f0b7797efab6a4390e007f	.claude|hooks|user-prompt-guard.cjs
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|release-age-exclude.txt
ed29d2aebe2e3f5c852c1b9bd29aea87c0fa07b176c0de4823ce54f16af85de0	.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|review-checklist.txt
4bf47e1f7b11b4626f5b101ecd6c048407a2b5612784c0d2bead6801e5376f28	.claude|rules|nestjs.md
b0d3a1a093a0d8885be005fdc7b918a3d7315edd82df50568c4f11d8ab3a3440	.claude|seeded-paths.txt
6dd80b02208d66b2acfaf55f20bc875fcd003a476fb0cab8fc6d20f90e48af12	.claude|settings.json
66eaf32dab2335f6a69c5f51e8155cacbe2bb9d85cc4701de0225e675d4032c2	.claude|skills|nest-verify|SKILL.md
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|skills|test-consolidate|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|verify-harness.sh
dcf7f166300f51b18591329d7cc911f03e75ece443605995d7ecc856d0956d2b	.dockerignore
1432114e78428530f7e3bb3a8718f48cfa2a97abbe722a18da14dc9c058355f7	.env.example
0472a1ed6b700e1548cc16a5cc8357b73f0df7e3e38d30f35d617548c3cd0b9b	.github|dependabot.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.github|workflows|ci.yml
010415f0a833c83d4007f002162ff7af3c6dca3b94ad15ecefe34d1c23228026	.gitignore
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.gitleaks.toml
79532a2683b753ca54cca9b7ab4e53c7b2631fcd7ee221fa60e7a1a694b9d029	.jscpd.json
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.lefthook|commit-msg.sh
d76c138f28da0f0acb33eb0048b6213930b9e67072421202bd77f04981bdb8f3	.npmrc
ba3e9f56ab9b1b692e930e62bd027b368fc1289302f70177d4796a2a64eeef88	.prettierignore
d2c1e1db2ffa1985124064c5d89152fb7e47b64732fc1e2c0cb1e98cffe3d792	.prettierrc
130143a80da307f859d1ac9385a8850192f1d5d0324bb875d1280a22bd37bdf2	AGENTS.md
d4a44fe67b98b29a691d075a2c499773a555a3799bbccac1b0572dce9156030a	CHANGELOG.md
94456b670c2ac93ca7131aa0a43a1ce3c9f88ee7d55c099677d1946bf666b9d8	Dockerfile
0a19b2752a6c21cdd6fd9b74330c938e5a3f1042eded2c139428446d95de9c5f	FUTURE.md
a8843001d6694f8f4fe4a4756872feaa0c2c0c4a0d769414454a23d11b7cdb4b	docker-entrypoint.sh
1983f9772efec802a4ed120049212cdcda57cd8be696bf6f630bf7cd97ac1c3c	docs|CONSTITUTION.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	docs|adr|0001-test-each-behaviour-once.md
7b2da90507df827e00ca40d52087f15565081820797e0a5fb7b7aa224ad7c3b8	docs|architecture.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	docs|harness.md
61e90cf5615f3b53a20059f0e65c8848341e6fe742e06b435fd80970bd6a0dc2	eslint.config.mjs
a23371132a4ff515017655c6307bc6267fa3efc629cf482dea7f3d75b6921255	layers.config.mjs
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	lefthook.yml
bcb15e3049ff5d131762d2bfe3a6f917c3c64c83ac772467a4073975cd423b5b	nest-cli.json
7403d81aac7ce6807ffd8cce2d21f4182b3593903635e10aeb85a92eb688266d	package.json
10e8d5deb855633c52bc5ae40fcf4c91db3b18cb6573af5b08b704b77c97fe1c	pnpm-workspace.yaml
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	scripts|check-review-record.sh
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	scripts|duplicate_tests_py.py
32a4c641ed3fa587143c2638c02c8ee86dc7a57119ef87f7dfd435487c531144	scripts|eslint-effective.mjs
5cf243f9c1e927b4b5fa4bdbffc2cb7331643405b2cb15c2cebf4d44f2c42530	scripts|export-openapi.mjs
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	scripts|generate-sbom.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	scripts|py-env.py
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	scripts|test-budget.sh
31dbdab0c530d4650646c0b6f68b85533ab3bbf8cf7d6c8303bacf416fc9d0c0	src|app.factory.ts
bfac1fb50d5a973c8b5e21570e5e488663ce30e1a2a646a18b66718647a72f0e	src|app.module.ts
ee376046d9d03bd3d37801875563774eba0cd1c08d49f31179d49fc1e78cde32	src|bootstrap.ts
4e4c26774fca41ba7983e8e0a5ffab908857ada74ba22f4d5fdb814dc71b6033	src|common|constants|http.constants.ts
9f66ee333257110beedcc510032be943043e4b7d0dc89de34a947440b20711fe	src|common|constants|index.ts
de6e8bc88bf0c2235e00be46e47465d2d6d1ce69019539c873249441f98c04e8	src|common|filters|http-exception.filter.ts
26d7e7814de0704b17133a3df922a3d7f36bcc688804841d4833bea065121285	src|common|utils|date.utils.ts
8e1272068caafd95f5962e585429458f0e48ca2782ad60b83048fb720214684a	src|common|utils|string.utils.ts
826f94ec9ef5d0c58d1579bcfbd75efe923b0b409acf5934bf577d85f25f86b3	src|config|env.config.ts
31d555dd2162db02eeddbdac2e1fa41be2439c7243d6df0402179f42989fbeef	src|config|index.ts
30ade94db2cfd562bddf398011ae937cefeaaeb3977665dc4e1c0c5c262882ce	src|config|setups|security.setup.ts
28e4e9de157a228d1fc4e0f77d4fa3d8d2b559b854626c000d68947fc8ff4bb0	src|config|setups|swagger.setup.ts
965f7591d8796711be50dc01630b82f3e686505e820b926ca2f9b4375b4f2448	src|main.ts
dad9892e3c35c31ebd964210259ee4a3e25fe606c0aae96ea30582e45b1b095d	src|modules|base|base.controller.ts
364a373805ba50e8d67a686685567e23864dcd6c0e6735952f02c51732d510fe	src|modules|base|base.module.ts
9a931e3ef489b65d17e4d0dd6de16e19e26e7bd832de878e52e11147b8418bb7	src|modules|base|base.service.ts
4007bd36d6a279e27616df9afd4071d423fe6ca6062574d9fc300d71e1ebb56d	src|modules|example|example.controller.ts
d325eb68755dbd4ebba806192ee50f894360c7115f2284ad978dd0654ae251ad	src|modules|example|example.dto.ts
5ab1c2d99c9772df01bd8cc7556375e61195cbe544decae2d1fbe74b3393f7c5	src|modules|example|example.module.ts
2513b6a24385176a7098491f06e496f00d49db4a8f4b5aaec275e7632e847ccf	src|modules|example|example.repository.ts
c01acca2fd53717b251c633ac229cfd0f5d877f026b381f5b368cd2ec3c80a95	src|modules|example|example.service.ts
da042ea34cb99e6a86bd151406ebd90646cf4db07fe63cbd9c2576d6b56c1908	src|modules|example|example.types.ts
1a1c57c5b8159ea23950cd8d6297b35afade1ff543b754456724fbf00577d1ee	src|modules|index.ts
227cc3a803acf5ea714b2a61d4bb3b0d85db1791ee46fd1a99604197fc6c403c	test|app.e2e-spec.ts
14446031a9d8371983e263ccbbcc27a694c02da8ce0f3d7022610c8bd764f7e4	test|app.factory.spec.ts
b4ef12832e3ee386d269732142e25986a7956f06dfd6ca9a04e1c4c1a86703d1	test|bootstrap.spec.ts
75ac98544b8a65c4de6ec22e39b5a9f3b2cb6331fa2658ee7c7f0ac40247e85b	test|config|security.setup.spec.ts
40bcc69dd1f8d8dbb623121eb949de50186658887b7cd63f12621176473774a9	test|main.spec.ts
800a895e585e1f211f75762c1bd4c200044bd9a7f84bf5d3f241ff1ad979b206	tsconfig.build.json
8fb1e3f877ed71e60d9e8bff319e3799ecfdd56d5d470539702fbb2583480ad7	tsconfig.json
2040bd4160b2adc4ff59ed9099fb994e7c22f6a54b6642cd422fcee2ac94c0ba	vitest.config.e2e.mts
d2a1547469ed687add8b309003b38e947cce5aca9b4301187c6d1fc9d09ecb9f	vitest.config.mts
SEEDED_FILES
      ;;
    nextjs)
      cat <<'SEEDED_FILES'
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|.harness-base|.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|.harness-base|.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|.harness-base|.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|.harness-base|.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|.harness-base|.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|.harness-base|.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|.harness-base|.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|.harness-base|.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|.harness-base|.claude|gates.txt
b7fcf080af0a5704d962ef63a2bf5293c90bbb929ce4248aa57bc95b25c5e169	.claude|.harness-base|.claude|hooks|block-no-verify.sh
fef492e205c0d63ed55533bfb6eff66b332e600e2623fdf159171b920a0af9ea	.claude|.harness-base|.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|.harness-base|.claude|hooks|lib-stdin.sh
fa86f3af9968369c22b1361983e3c46dcebc299b73920596de44d4ab9038f410	.claude|.harness-base|.claude|hooks|post-edit-comment-check.sh
c56d809839ac6a986cc476971bf0ccc808c84d22e49112d7146401275a51b9d4	.claude|.harness-base|.claude|hooks|post-edit-typecheck.sh
5daf82908bb7ca95db20e8fb195ffc478e419b6066967cb52d6fe0940d378f81	.claude|.harness-base|.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|.harness-base|.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|.harness-base|.claude|hooks|skill-usage-log.sh
c94218d0cddb734cda11fcc73a89704ca1c666e78dad16400b4abf088c36faad	.claude|.harness-base|.claude|hooks|stop-checks.sh
29f0534dcf497e986a21d693da69fa5653416ab625d185aeabea047ee32f867e	.claude|.harness-base|.claude|hooks|subagent-stop.sh
7883f086d37e83a2e45e1da4abed01a9dc42e69e30f0b7797efab6a4390e007f	.claude|.harness-base|.claude|hooks|user-prompt-guard.cjs
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|.harness-base|.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|.harness-base|.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|.harness-base|.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|.harness-base|.claude|release-age-exclude.txt
ed29d2aebe2e3f5c852c1b9bd29aea87c0fa07b176c0de4823ce54f16af85de0	.claude|.harness-base|.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|.harness-base|.claude|review-checklist.txt
0094e99953c2c6f4a5da218b9107a3f48192edb9c0c37edb9f082276e15dc8ea	.claude|.harness-base|.claude|seeded-paths.txt
6dd80b02208d66b2acfaf55f20bc875fcd003a476fb0cab8fc6d20f90e48af12	.claude|.harness-base|.claude|settings.json
1b14ad6ef54edfb3096e056a0dc82a51f8b6f6149e7c354bcfe5cb538911c89f	.claude|.harness-base|.claude|skills|next-migrate|SKILL.md
6a34b8d1287b7ea4e1c51f0e7dc16a671e4f678dd980fc0681436dc0406073f5	.claude|.harness-base|.claude|skills|next-verify|SKILL.md
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|.harness-base|.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|.harness-base|.claude|skills|test-consolidate|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|.harness-base|.claude|verify-harness.sh
0472a1ed6b700e1548cc16a5cc8357b73f0df7e3e38d30f35d617548c3cd0b9b	.claude|.harness-base|.github|dependabot.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.claude|.harness-base|.github|workflows|ci.yml
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.claude|.harness-base|.gitleaks.toml
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.claude|.harness-base|.lefthook|commit-msg.sh
f916ad2b20af3e24d6ba23ed16d6dc06aa37551cdf22dfbc70576be2332774b1	.claude|.harness-base|AGENTS.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	.claude|.harness-base|docs|adr|0001-test-each-behaviour-once.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	.claude|.harness-base|docs|harness.md
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	.claude|.harness-base|lefthook.yml
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	.claude|.harness-base|scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	.claude|.harness-base|scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	.claude|.harness-base|scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	.claude|.harness-base|scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	.claude|.harness-base|scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	.claude|.harness-base|scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	.claude|.harness-base|scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	.claude|.harness-base|scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	.claude|.harness-base|scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	.claude|.harness-base|scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	.claude|.harness-base|scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	.claude|.harness-base|scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	.claude|.harness-base|scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	.claude|.harness-base|scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	.claude|.harness-base|scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	.claude|.harness-base|scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	.claude|.harness-base|scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	.claude|.harness-base|scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	.claude|.harness-base|scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	.claude|.harness-base|scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	.claude|.harness-base|scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	.claude|.harness-base|scripts|check-review-record.sh
c0a3b7f131a8d202ff90af2f7dcae4ee710c9624e84127e67676c75b1f230373	.claude|.harness-base|scripts|check-route-logging.mjs
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	.claude|.harness-base|scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	.claude|.harness-base|scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	.claude|.harness-base|scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	.claude|.harness-base|scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	.claude|.harness-base|scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	.claude|.harness-base|scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	.claude|.harness-base|scripts|duplicate_tests_py.py
32a4c641ed3fa587143c2638c02c8ee86dc7a57119ef87f7dfd435487c531144	.claude|.harness-base|scripts|eslint-effective.mjs
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	.claude|.harness-base|scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	.claude|.harness-base|scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	.claude|.harness-base|scripts|generate-sbom.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	.claude|.harness-base|scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	.claude|.harness-base|scripts|py-env.py
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	.claude|.harness-base|scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	.claude|.harness-base|scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	.claude|.harness-base|scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	.claude|.harness-base|scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	.claude|.harness-base|scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	.claude|.harness-base|scripts|test-budget.sh
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|gates.txt
b7fcf080af0a5704d962ef63a2bf5293c90bbb929ce4248aa57bc95b25c5e169	.claude|hooks|block-no-verify.sh
fef492e205c0d63ed55533bfb6eff66b332e600e2623fdf159171b920a0af9ea	.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|hooks|lib-stdin.sh
fa86f3af9968369c22b1361983e3c46dcebc299b73920596de44d4ab9038f410	.claude|hooks|post-edit-comment-check.sh
c56d809839ac6a986cc476971bf0ccc808c84d22e49112d7146401275a51b9d4	.claude|hooks|post-edit-typecheck.sh
5daf82908bb7ca95db20e8fb195ffc478e419b6066967cb52d6fe0940d378f81	.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|hooks|skill-usage-log.sh
c94218d0cddb734cda11fcc73a89704ca1c666e78dad16400b4abf088c36faad	.claude|hooks|stop-checks.sh
29f0534dcf497e986a21d693da69fa5653416ab625d185aeabea047ee32f867e	.claude|hooks|subagent-stop.sh
7883f086d37e83a2e45e1da4abed01a9dc42e69e30f0b7797efab6a4390e007f	.claude|hooks|user-prompt-guard.cjs
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|release-age-exclude.txt
ed29d2aebe2e3f5c852c1b9bd29aea87c0fa07b176c0de4823ce54f16af85de0	.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|review-checklist.txt
c65862ea0316046635cb97ca3c755cb14573ae69112ff9cf6943d769ac1c5a3e	.claude|rules|nextjs.md
0094e99953c2c6f4a5da218b9107a3f48192edb9c0c37edb9f082276e15dc8ea	.claude|seeded-paths.txt
6dd80b02208d66b2acfaf55f20bc875fcd003a476fb0cab8fc6d20f90e48af12	.claude|settings.json
1b14ad6ef54edfb3096e056a0dc82a51f8b6f6149e7c354bcfe5cb538911c89f	.claude|skills|next-migrate|SKILL.md
6a34b8d1287b7ea4e1c51f0e7dc16a671e4f678dd980fc0681436dc0406073f5	.claude|skills|next-verify|SKILL.md
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|skills|test-consolidate|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|verify-harness.sh
ec0e64c9102bf53f381a2a32c68fcb3f479a8ac0ae5c8463299b21f3f98a53c5	.dockerignore
53f406abef7e392fb497f48b1447e09f66cfd1171df63747667cec0ff7bd0e4a	.env.example
0472a1ed6b700e1548cc16a5cc8357b73f0df7e3e38d30f35d617548c3cd0b9b	.github|dependabot.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.github|workflows|ci.yml
9287aefb10c73fdfe04b5cd79951b3cef3dd17a3bb28b82531629afe03c7d46e	.gitignore
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.gitleaks.toml
79532a2683b753ca54cca9b7ab4e53c7b2631fcd7ee221fa60e7a1a694b9d029	.jscpd.json
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.lefthook|commit-msg.sh
d76c138f28da0f0acb33eb0048b6213930b9e67072421202bd77f04981bdb8f3	.npmrc
c5ebe984251ed4d55a410355354bc497d9138dff86a3a49ab02b9ef11876c539	.prettierignore
51a5686d6d1d4f2712a90345c6513021f742757633a60858b7f3169084538161	.prettierrc
f916ad2b20af3e24d6ba23ed16d6dc06aa37551cdf22dfbc70576be2332774b1	AGENTS.md
d4a44fe67b98b29a691d075a2c499773a555a3799bbccac1b0572dce9156030a	CHANGELOG.md
f14b0a143e3ffa79523936bf5aa7d1cd991340350602d65a82a75c704743b99e	Dockerfile
0a19b2752a6c21cdd6fd9b74330c938e5a3f1042eded2c139428446d95de9c5f	FUTURE.md
13f4720a1f45a2f5788190326ed3ca1a3f326da360638197c19edec2ac74db95	components.json
c587baf49bdcd12005ef8c42d49269e6c53f51e46e8999097573b7e26897a113	docker-entrypoint.sh
1983f9772efec802a4ed120049212cdcda57cd8be696bf6f630bf7cd97ac1c3c	docs|CONSTITUTION.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	docs|adr|0001-test-each-behaviour-once.md
d46e12db381cdf8e180fb9f7d7321da0f75eccbf3c0c0d51f38d18a9af05bafe	docs|architecture.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	docs|harness.md
ddf04e7feabe9c3d85e23fbcb00271dda2ab7176448c52482c8409af40b5b874	eslint.config.mjs
ceeae25100907f2a6629439c5c3ddda9818c696984f65c773343844aef4f5a89	layers.config.mjs
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	lefthook.yml
0e137bc9d7040c5fd29e15e7469a2e42df371d1364d911ad14151a2828d6574b	next.config.ts
2960d1471a0516eb9664b46359d752242c5e49e35d47385d590646c11d63fa89	package.json
cdf8c0aba8325f27292f71f7e9c4292c3f250bafe78fa3eec680b8e99cc663e0	pnpm-workspace.yaml
9ca55411b62b2c9cc5631a3e6c631d80c8b8171c7b9ea1e19f83400f4100e910	postcss.config.mjs
ce6bcee1376163e3c8adb1495cf7f70810b474bbf071fe7ca50ee2eb2a1f8a5a	public|image_assets|default-square.svg
7f364931e0cf19f7308563f479cae21677d6f1318b065d13856b36caf60c1517	public|image_assets|logo.svg
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	scripts|check-review-record.sh
c0a3b7f131a8d202ff90af2f7dcae4ee710c9624e84127e67676c75b1f230373	scripts|check-route-logging.mjs
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	scripts|duplicate_tests_py.py
32a4c641ed3fa587143c2638c02c8ee86dc7a57119ef87f7dfd435487c531144	scripts|eslint-effective.mjs
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	scripts|generate-sbom.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	scripts|py-env.py
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	scripts|test-budget.sh
96df2c5e47a8bf7eb3dd54b3e2b47b824dc248f25bf55feadd322fb95b7fed53	src|app|(public)|layout.tsx
f7352a16541e15dee7aa3e591aab00867e28153479b579b3598d5c3bea8d1f1b	src|app|(public)|page.tsx
a922d122f4915fa8c66b23287140cb968c159751e7f7c7d935997e5c0650379e	src|app|api|health|route.ts
57a00241ac8993474b70f785c8f74659be76c075d452d8c597de1a1f3ca3f101	src|app|dashboard|(overview)|page.tsx
bacc3363a4969babf7067736ebcbd442bd85f5e01e4b3410659abf874e13375e	src|app|dashboard|layout.tsx
bc9179d23a7e020cbdbe5528c9ddd94d6e534bbba1d77d090a8b778fcd2c2ae5	src|app|error.tsx
c117a387abb4a597d834e92b0fb9c444eedbbef014481f04b735eff6f765ba89	src|app|globals.css
ff99693b06906cfe6bc13d26893415dcde96f347a231b606bbfcf8ff06d0f461	src|app|layout.tsx
afac84765b7f9ef9c499d1c3aa645b2f36a238dfe5cbdd048c0dedb003d0256b	src|app|not-found.tsx
86764b27653bc2ef33ed876326fcf2ff4a8f50b0cce61bcdaf128d56de6afd01	src|components|layout|index.ts
9ad454df99168e3844fc1e8d75a0dec2bb98cb1e735f91c106e944b7141ac7de	src|components|layout|navbar.tsx
fa3515f681208d3157fb92a424ae3cbf1ab0f05399bdfd35657caddff754c162	src|components|layout|providers.tsx
f16cf853eacc6461ca486b4a4140e6c7534b954ceb6bf850ecb6d9a8692b46dc	src|components|layout|site-footer.tsx
7ac07ad872eaee09673233168f84260a4d56124d8155d05eb65a2dce9cd15167	src|components|layout|theme-provider.tsx
73a840ab8b71ba13dc587ceb5c1e18607cd52225b8f8106e69665a85bee81cf9	src|components|widgets|brand-logo.tsx
8c3bb336674cf344ac008be63e4575c00e9bb5b68a4701b8980449342575929a	src|components|widgets|brand-text.tsx
315813096b412173128c61c4e2d41115ba072466d8690af8f6f03ed2b017267c	src|components|widgets|custom-card.tsx
43df4df6aaacffd9850950d5613e5257c31bbae01880681e4174d26df751b743	src|components|widgets|custom-dialog.tsx
b1604cb9b345a10ee63b3c57ae851b7292b80b9bd22d486e01461c25f964a3e1	src|components|widgets|custom-form-field.tsx
cf8978d74a7a2933ca3d02ac82656f42a12471b947145390467080e7d8d2e925	src|components|widgets|floating-shape.tsx
ee474c2d0ffaf37662ff7fdee47652c5d631f66cd403bb4cedc33252b5f463e3	src|components|widgets|index.ts
0435208c803fdbb085930bbe8839ee27b24524655cb4153e9259d565420599ff	src|components|widgets|link-list.tsx
5ca3d146f0e9e2c87e7e109acee657c8cfabe8dbeda1aa37866878d5783d6943	src|components|widgets|media-card.tsx
6e285bbcf2a2de5a04fbd177b2fa9693c4fa556456c19c3b711946d74f177955	src|components|widgets|pill.tsx
6d3e1a1206d465cc0ac8be779decd99b2fb9ca85692f8f7fb76c8c3bb88dede5	src|components|widgets|theme-toggle-button.tsx
195c73f99a71406dfab9159e683e86f5f5b5a72bb7702b16d331e2cb60edf04c	src|features|example|api|example-service.ts
39ecaebef34bae5a01749c309ef7521d8b7fb5c121f031efa98c83ff0ffa5425	src|features|example|api|index.ts
34861ba1bafed9f136396065d6989e61c7d963745f8789f264d94bfd2cb61c46	src|features|example|components|example-card.tsx
04fa72659cb0473908a561488accb8dd3d3b43845a2aff47a674694bf39ec651	src|features|example|components|example-list.tsx
e88d43b1ea8ac1cb75c7b5abe192d6da2f5542461ac5331cde44287a14673a7c	src|features|example|components|index.ts
3c95971aff9b72f9c98b7b78756e9253d89d9f021e311938c629d5a9fbd44ea1	src|features|example|constants.ts
6946fbafa176f562b9323a9aadddfac646742c7138b2a5ac9ebfa1803b40d278	src|features|example|hooks|index.ts
8791d9424fe804f7d787aa1e9943b30ebbc59e0ae5017a7bdd0e302ee2c8ffc3	src|features|example|hooks|use-example-items.query.ts
1d16c871e1fe525899098e11820c172c94c21e9afc1ac610399dca89fb25373f	src|features|example|index.ts
8e609bb71c20b858c77f0e9f90bb1319db8477b13f9f965f1a1e18524bf50881	src|features|example|schemas|index.ts
bb8b348ca0b248f3f1ca4ba64c774b3bc1e9d9f7976114d6561b936682602379	src|features|example|types.ts
8e609bb71c20b858c77f0e9f90bb1319db8477b13f9f965f1a1e18524bf50881	src|hooks|index.ts
fe9c5d7c103f508a704c723b72a325c6dbd2f4d6ea8f039b741c24a7e294d58a	src|integrations|clients|base|axios-client.ts
457d33a6e31bdd7f5c678a8a062d9a55bae55a9591f485ad03c55f3b48bda49d	src|integrations|clients|base|fetch-client.ts
5546e495d82e450a6d0b13afdb2702b31048e308b0c4340f3f25f94e2400bbf2	src|integrations|clients|base|https-agent.ts
14297103b093d9f0ab3c1a9be3b0381d14ff7ae193a5117c61a6e09185b0bdfe	src|integrations|error.ts
99fa5f66b1f0b993a4e156a44a38f483a430b07e5dcffab1347c0414369c6ddb	src|integrations|factories.ts
3800de9438d18caa82b7abe52c5443ed19f16b367cb4aa1fffa47961b4c8fe37	src|lib|constants|env.ts
874d367d69fbf3447ca00b405bc59cc0b41eb1f4f0a6c4a2553ee5076e20104b	src|lib|constants|index.ts
827e04b9511036626f660b0e183e46ca0ccf5e97af10c453c064411e0b785202	src|lib|constants|routes.ts
9e3679b62b703c20f634058268cfc46cf212fd179335616546877991fd152455	src|lib|errors|error-log-handler.ts
e932aea0539c0fe9962d8305f3cc7a44d5638f85cda7412f6a905991d5f552df	src|lib|errors|handle-api-error.ts
7417b9f25fb9050c809c81aa4336c6e7b69d8d776e60ca301dc16aaae73ae006	src|lib|errors|index.ts
6d9104ca6fabcb906c505eae55481a8b91a9f8e1bf8993da2deefcbe94489f8e	src|lib|logger.ts
0291061b460fef762e5f034dee584607381f065e0f949d33614c4488550f05c7	src|lib|security|frame-protection.ts
9304a861c8673bee09e0f12de31773abbde503b02e59dfd74763ddec2e37cf05	src|lib|utils|index.ts
e32f8ff1d5b8df2e0b498c4c1dae0afd321f4edd6511b9858823b5f9b71dbaf1	src|lib|utils|request-origin.ts
e3a9eee3d39eaedcce9df26162e29592fd70a3164ea590745229dac4d06f7830	src|lib|utils|with-logging.ts
73bef9a7f7d3f7db91aec85ac8e2da6b45be9c2d97cdeee72353071959030dde	src|proxy.ts
59bb27a48746048c5b733cf843efd96aa849ffecb00a384f5f4289d59e377f87	test|api|health.test.ts
a0f6862e7a5e608dce98bc8c7f33f8211299a372c16272d8bc6d3cf7f274b459	test|api|with-logging.test.ts
55ff6e4e72b7eb027db687af40f2e2db35f975a32475b0d6accbfabfd60d5f3b	test|components|render.test.tsx
d99fcd6caff08874d243eee6f992636c69b4762afc0ca7fbb33adb4ecfe3b7ba	test|integrations|clients.test.ts
30a466d987770abb446babb94293e9e1e7dc5730fca6eb98c4d7209030ef9dd6	test|lib|errors.test.ts
4d4dbacfe3c09484e20ee4b98c53f1a77e6679e0f53ea78697605e0b97861e8b	test|lib|frame-protection.test.ts
74159179676b3ff608f01ed41938ec546fdde34c79ccdfff14b400261d5fcafc	tsconfig.json
4e667bf1bad95899048df2231687a2f8da9e5581a912f245ec539e2d2da36cac	vitest.config.ts
SEEDED_FILES
      ;;
    vite-react)
      cat <<'SEEDED_FILES'
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|.harness-base|.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|.harness-base|.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|.harness-base|.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|.harness-base|.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|.harness-base|.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|.harness-base|.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|.harness-base|.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|.harness-base|.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|.harness-base|.claude|gates.txt
b7fcf080af0a5704d962ef63a2bf5293c90bbb929ce4248aa57bc95b25c5e169	.claude|.harness-base|.claude|hooks|block-no-verify.sh
fef492e205c0d63ed55533bfb6eff66b332e600e2623fdf159171b920a0af9ea	.claude|.harness-base|.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|.harness-base|.claude|hooks|lib-stdin.sh
fa86f3af9968369c22b1361983e3c46dcebc299b73920596de44d4ab9038f410	.claude|.harness-base|.claude|hooks|post-edit-comment-check.sh
c56d809839ac6a986cc476971bf0ccc808c84d22e49112d7146401275a51b9d4	.claude|.harness-base|.claude|hooks|post-edit-typecheck.sh
5daf82908bb7ca95db20e8fb195ffc478e419b6066967cb52d6fe0940d378f81	.claude|.harness-base|.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|.harness-base|.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|.harness-base|.claude|hooks|skill-usage-log.sh
c94218d0cddb734cda11fcc73a89704ca1c666e78dad16400b4abf088c36faad	.claude|.harness-base|.claude|hooks|stop-checks.sh
29f0534dcf497e986a21d693da69fa5653416ab625d185aeabea047ee32f867e	.claude|.harness-base|.claude|hooks|subagent-stop.sh
7883f086d37e83a2e45e1da4abed01a9dc42e69e30f0b7797efab6a4390e007f	.claude|.harness-base|.claude|hooks|user-prompt-guard.cjs
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|.harness-base|.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|.harness-base|.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|.harness-base|.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|.harness-base|.claude|release-age-exclude.txt
ed29d2aebe2e3f5c852c1b9bd29aea87c0fa07b176c0de4823ce54f16af85de0	.claude|.harness-base|.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|.harness-base|.claude|review-checklist.txt
e24df12f7490f0e8aa3c75a19dcc31c8ba5937db4b98807a809de4d949579b9d	.claude|.harness-base|.claude|seeded-paths.txt
6dd80b02208d66b2acfaf55f20bc875fcd003a476fb0cab8fc6d20f90e48af12	.claude|.harness-base|.claude|settings.json
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|.harness-base|.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|.harness-base|.claude|skills|test-consolidate|SKILL.md
5fe482a02e0ff020cc0286654dcceba1c893b693cfe3d0c7919d44bd34ba45b7	.claude|.harness-base|.claude|skills|vite-verify|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|.harness-base|.claude|verify-harness.sh
0472a1ed6b700e1548cc16a5cc8357b73f0df7e3e38d30f35d617548c3cd0b9b	.claude|.harness-base|.github|dependabot.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.claude|.harness-base|.github|workflows|ci.yml
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.claude|.harness-base|.gitleaks.toml
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.claude|.harness-base|.lefthook|commit-msg.sh
7acb4296d872630763f900f8893ebfe61b9ec155c661f79e19adfb3abb57b283	.claude|.harness-base|AGENTS.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	.claude|.harness-base|docs|adr|0001-test-each-behaviour-once.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	.claude|.harness-base|docs|harness.md
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	.claude|.harness-base|lefthook.yml
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	.claude|.harness-base|scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	.claude|.harness-base|scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	.claude|.harness-base|scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	.claude|.harness-base|scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	.claude|.harness-base|scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	.claude|.harness-base|scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	.claude|.harness-base|scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	.claude|.harness-base|scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	.claude|.harness-base|scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	.claude|.harness-base|scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	.claude|.harness-base|scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	.claude|.harness-base|scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	.claude|.harness-base|scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	.claude|.harness-base|scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	.claude|.harness-base|scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	.claude|.harness-base|scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	.claude|.harness-base|scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	.claude|.harness-base|scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	.claude|.harness-base|scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	.claude|.harness-base|scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	.claude|.harness-base|scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	.claude|.harness-base|scripts|check-review-record.sh
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	.claude|.harness-base|scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	.claude|.harness-base|scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	.claude|.harness-base|scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	.claude|.harness-base|scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	.claude|.harness-base|scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	.claude|.harness-base|scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	.claude|.harness-base|scripts|duplicate_tests_py.py
32a4c641ed3fa587143c2638c02c8ee86dc7a57119ef87f7dfd435487c531144	.claude|.harness-base|scripts|eslint-effective.mjs
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	.claude|.harness-base|scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	.claude|.harness-base|scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	.claude|.harness-base|scripts|generate-sbom.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	.claude|.harness-base|scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	.claude|.harness-base|scripts|py-env.py
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	.claude|.harness-base|scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	.claude|.harness-base|scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	.claude|.harness-base|scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	.claude|.harness-base|scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	.claude|.harness-base|scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	.claude|.harness-base|scripts|test-budget.sh
1029a45ca118fdb8e440928413a5cb8f86f74fd6dc81b269e82690ee36318320	.claude|agents|code-reviewer.md
af4cc4a30768a329da916b21de9960dce48bae8bfea1b0237e20be678af3683d	.claude|allowed-licences.txt
4237aa3d384bf3d2e27e7163149a0d7f3a4e12ccb5ab66bbaecb04d78b79cc5c	.claude|bundle-budget.txt
eb8cf70089062a9c297309be2b2e20f0240223feff1fe1eb5e188b371539f1b6	.claude|change-size-exclude.txt
685a09eafeba31bf2f0fbb1f16ed688ac8f2f62491eae49055ceb9396b1677b2	.claude|ci-gates.sh
493e60c9326a091f17b62a1ddc088696825546f77f8214915360dd3616e3f392	.claude|comment-hygiene-patterns.txt
7f468ec04debaa70989ed1c65771d06d89a5ab7a61b9becb6fbc3b77e4f6f0d0	.claude|gate-budget.conf
1f21807fe7ec1e090a62ff067b952115f15a415163c233aa69be5556619cbda1	.claude|gate-budget.sh
4a76d433a06f85ab967b7e0c1c251f9f56585cec8a70997060f052e794004849	.claude|gates.txt
b7fcf080af0a5704d962ef63a2bf5293c90bbb929ce4248aa57bc95b25c5e169	.claude|hooks|block-no-verify.sh
fef492e205c0d63ed55533bfb6eff66b332e600e2623fdf159171b920a0af9ea	.claude|hooks|lib-json.sh
fb0c2df04a44ddb2d003b562230f78d76c6a72d2e1c2eee0a074cff92f9ac020	.claude|hooks|lib-stdin.sh
fa86f3af9968369c22b1361983e3c46dcebc299b73920596de44d4ab9038f410	.claude|hooks|post-edit-comment-check.sh
c56d809839ac6a986cc476971bf0ccc808c84d22e49112d7146401275a51b9d4	.claude|hooks|post-edit-typecheck.sh
5daf82908bb7ca95db20e8fb195ffc478e419b6066967cb52d6fe0940d378f81	.claude|hooks|protect-files.sh
27ddadc62ab6bda57b25cc29103cc827390f5013a0620599b1c1b929d3da47e0	.claude|hooks|session-context.sh
3fa6b6ceba7ca8900f9b09790fc430bf45ce1bf7a06b78c82444ef8a4ef262c2	.claude|hooks|skill-usage-log.sh
c94218d0cddb734cda11fcc73a89704ca1c666e78dad16400b4abf088c36faad	.claude|hooks|stop-checks.sh
29f0534dcf497e986a21d693da69fa5653416ab625d185aeabea047ee32f867e	.claude|hooks|subagent-stop.sh
7883f086d37e83a2e45e1da4abed01a9dc42e69e30f0b7797efab6a4390e007f	.claude|hooks|user-prompt-guard.cjs
e8f19a996f5e512fa8f22ab4ea3f7f55827020f6bff7c596c2b087f00f2adb91	.claude|licence-exceptions.txt
23e894af3145fbe2ff9f54fa9a9181e189c6aa14156ba151df7422d1c9346b0c	.claude|regen-harness.sh
bdaa785c95e21e9dc4ef70a8c376784784344426858620fd2b4d4c04f5daef22	.claude|registry-hosts.txt
41777b1a66bc13a7ff72eaaffcc82af7413206f1a06596d0789e3d441434da3e	.claude|release-age-exclude.txt
ed29d2aebe2e3f5c852c1b9bd29aea87c0fa07b176c0de4823ce54f16af85de0	.claude|review-checklist-stack.txt
fdf9fca2a99ae6f1a9efd417807c64847b65c07613cd02d47053b3bc71894cb1	.claude|review-checklist.txt
9bae4d396712ea547685f50ce18a6ce978aadccc1e38fed51452212c2ee2a457	.claude|rules|vite-react.md
e24df12f7490f0e8aa3c75a19dcc31c8ba5937db4b98807a809de4d949579b9d	.claude|seeded-paths.txt
6dd80b02208d66b2acfaf55f20bc875fcd003a476fb0cab8fc6d20f90e48af12	.claude|settings.json
8436a463b24cffbcfcbba9e6f9d88e1aee3048957c54424deef018d0b024a5b4	.claude|skills|skill-audit|SKILL.md
805c987b975e0a4c66019d6de553ffcf1503c3f78c459bec67ff4fa5b9251bd5	.claude|skills|test-consolidate|SKILL.md
5fe482a02e0ff020cc0286654dcceba1c893b693cfe3d0c7919d44bd34ba45b7	.claude|skills|vite-verify|SKILL.md
840a354de29df2d25f791dc9bf47e672f6cde9724940708e3eda8727b4947212	.claude|verify-harness.sh
bd94a2fe74c8ec8e562e462ac8a87dc2571a98110ccff8bd6cb1f97873d35671	.dockerignore
5707cdbef3c210a1b4fbe6a1c7168a39ab23affd7283edda80559fde83b8e843	.env.example
0472a1ed6b700e1548cc16a5cc8357b73f0df7e3e38d30f35d617548c3cd0b9b	.github|dependabot.yml
260defec51a0ecd829af2c8ce32287341818b6e844adf1e1bd54394bdea64340	.github|workflows|ci.yml
c133b621a08f15125bfbc8ec28ad7bf4d25f3a086fcae8e96074bd0330a51a1f	.gitignore
a1978b7a1e366072692ed55ab372a83b62908ccf6eaa5e2e261906c92c704e43	.gitleaks.toml
79532a2683b753ca54cca9b7ab4e53c7b2631fcd7ee221fa60e7a1a694b9d029	.jscpd.json
143fa3d4218dd82360a68b69a00ac6f5f26e81453f05842c80a67e8b12fab40f	.lefthook|commit-msg.sh
d76c138f28da0f0acb33eb0048b6213930b9e67072421202bd77f04981bdb8f3	.npmrc
33a30ca144211b42630db26107541e7107026a43c30f99649af907c4b1a66070	.prettierignore
51a5686d6d1d4f2712a90345c6513021f742757633a60858b7f3169084538161	.prettierrc
7acb4296d872630763f900f8893ebfe61b9ec155c661f79e19adfb3abb57b283	AGENTS.md
d4a44fe67b98b29a691d075a2c499773a555a3799bbccac1b0572dce9156030a	CHANGELOG.md
fd36a68221423be928710c778fd7f15e950475601702fec7c3e82b0639ef82d2	Dockerfile
0a19b2752a6c21cdd6fd9b74330c938e5a3f1042eded2c139428446d95de9c5f	FUTURE.md
18c341a90141f3082347084460eea28120bdbce79abc7f9e3464365e9e467efd	components.json
14be19fc48507ab3a02e5e39be66b66754386d80e3e2992cf7f51237ab50d2c2	docker-entrypoint.sh
ecdcb4c6824889733f39872883083d9d8afc2c8f6f4fe41434570f2f30763e22	docker|15-frame-protection.envsh
1983f9772efec802a4ed120049212cdcda57cd8be696bf6f630bf7cd97ac1c3c	docs|CONSTITUTION.md
f62f6d822cd73580c8ac858385aef13f627eca4aad0b54bdca2ec8d03001a142	docs|adr|0001-test-each-behaviour-once.md
6706338b75d6b63e1713126c27e808b8d6351461d9c140711d985c57a45cabac	docs|architecture.md
f32e0081370eba56df359145dd0f0a86fc1697927211a4a03cc8f869a6d3d967	docs|harness.md
23ea29a1005ac8386deaa63bd39d81728c2405d93397fb9cb2e55d930d81d2eb	eslint.config.mjs
aaea542dcd638a628af0dbadf04d299101629c453cf324746d7c9ab4908eb648	index.html
a6a011ea91bc27d23aa45eb6dafd752ec0e0ab4bc65169b6e121cea43a604053	layers.config.mjs
eeec20bfc0861c308877721179631117fac6ca438b6d4e7cd8441feaeb36c744	lefthook.yml
5a58d7739d51b4cdcdeb8838223f4443105fa5d634d700179a205e1a13acc6b1	nginx.conf.template
7c6d3e691fae8520829c495151021c184e60884a7eb4665e35a44c4f07d88498	package.json
50301a4b562ef6fc48a48c85326c659414e74d308734c5b1943bc67e0199f608	pnpm-workspace.yaml
4cae941be9bc3bee9a6905e47ea7a51aee216d587d34a8cc4ae48f78fd6d8159	postcss.config.mjs
f17cae7331a1803e3637b03789b683676e0ea9415c3735b38dbe8df341ce7187	scripts|assertless_tests_py.py
21caf005962dc5a9b9cac8008ab08d73e92eb718297c7dd143e7ab7c4b1604aa	scripts|check-affected-tests.sh
db2586ce1bb8d0dc3ce42bc01fac844bcf97621d00138ff5ef044e55e02ac3d7	scripts|check-bundle-size.sh
b82e18d6357c55faa00be6cad16345696de362378760e276fa5e4d73ca51a086	scripts|check-change-size.sh
46821202801e1a1c4869a1b8a60ce50d568a05ea7fce2d9e57f24eb4366f0274	scripts|check-comments.licences.txt
c291d1628ad177cad9dfefde6efc94a206219584dec80cad4d3aa9e8368b815b	scripts|check-comments.mjs
7c046666c979def84f80d047e8a99a0e608fbb320ad3ea103eeeee465571b301	scripts|check-comments.py
a12678e9d41bd040aa1e8e3a66057cc76eafd10233a5cff5ed1c45876fe0f922	scripts|check-comments.sh
b6763fb4842470002d2d8a26c6dc967b7372bfb342ef9c709b3f931e92134aa7	scripts|check-contract.sh
42c99b7c6a9056fc6d4a8ffc6db4577dd76bf22111d5ec0b83006c4ed97f37ba	scripts|check-dockerfile.sh
afe420bf0134c63cb1e327588cdf781b29eb1139f16addf9e334784e1491f26d	scripts|check-docs.sh
678a9233a9c44c140753fb0dc796f21f4fc771015fa4b2e02ac2d79ec7b2ccd1	scripts|check-duplicate-tests.sh
73331e83849face750576d78bfb425c3f44c28d7f488b3bcebc8c59183407e0c	scripts|check-env-example.sh
0ca9a800fd02355467d3f8f0c5c85a729871b8535eaaa6f965989b2514412135	scripts|check-exclude-reasons.awk
8bae9957f35c8134add1eba6a3d4d30d57a701ab72fbaaa4b92d759833941220	scripts|check-exclude-reasons.mjs
13c41f6f1047ada17700b885c2f8840da44073a6b7459d726bc08eaf72f5c8ec	scripts|check-exclude-reasons.py
8d04b7b35d5bfb1d2ca4c82499f3a17e779b3329374cd40bfcad484f30f6791e	scripts|check-exclude-reasons.sh
e1ecedf8d056fd430b53ff83245d07c5f563086ea1a0c6bf28bf3467105989ff	scripts|check-exclude-rules.sh
d5b8d21bc41c33aeedb93db8b19994f663ecb1e6c51c1d26f11e6c928e756f28	scripts|check-import-layers.sh
da5fa4fdaf46ab075f67e39893c213892c84db3e913be39faccba032368566fc	scripts|check-licences.sh
bd20970e0f8893fc5613061a274d8ef0330483799ff713fc65b28920999e4472	scripts|check-mutation-diff.sh
1e82a9cd55338a2c6042e793de8244c7490c119a065c43c2626edef08678e716	scripts|check-review-record.sh
c92f398cf751fd8c709925d134488a03d05ee92eae31c4d3f468dedd23722f7e	scripts|check-secret-scanner.sh
16fda2dd3032e94ab8e746fda4f31b3f8a4bf052200c506e5e112b1b76f01883	scripts|check-shared-gates.sh
e871f3dd5850309717e8556d30d0126f771c3a880093b6079dd8edfa937a7c6c	scripts|check-supply-chain.sh
ae6d5f02ad08c8f1d7042cbf5dc96f01c0be9d78cfdf52f59ba4758630751e84	scripts|check-workarounds.sh
ab80c3ab9f8ac2eeab4c5a0f0004f1e26fd6adacbc75469fd4bfe00e791070e7	scripts|check-workflows.sh
13e8cc294be6fe5a315c29b827b43bb82cad7b4bf004e7393acce85fd76edda3	scripts|duplicate-tests-ts.mjs
8aab7e87a42fa451fdddc2b3939b72e8d07bd3c3080f0e8abde6af8c043d910b	scripts|duplicate_tests_py.py
32a4c641ed3fa587143c2638c02c8ee86dc7a57119ef87f7dfd435487c531144	scripts|eslint-effective.mjs
74053d56338a7dcbc0d08a5958d759bc85057c69c8fc42e91cd461c85f7533bf	scripts|gate-baseline.sh
7567a3181d6d4fd875011d680d2fb082eedffaa814bfebfccc6d5c754742be7d	scripts|gate-baselined.sh
b255760e872862241abb1463acf09b05f907a3b891cc0760364d591b8e7f0c3c	scripts|generate-sbom.sh
d252f87091d003acbd273c49d226f1dfe15d6ff030478825ec88ab9c983b472d	scripts|lib.sh
70edb543475618e2dddc2954a0b9f24309a312cb114cfe3596ff9ebe91db6d7e	scripts|py-env.py
ff24e2d2b39700e7434a461746fadfcd285814185f1ac297e3f6f0517f4479ac	scripts|record-review.sh
6a66f6723971b052ad0b7b3371a8838cdc323f654a2361321ba40b5fcecd89a2	scripts|remove-harness.sh
4063966fec5a5021ed09906289f89c2e5935dd4dc680ae6625affb3aecfd2dee	scripts|scan-secrets.sh
09bbb6dc4d1be61544a0cd8b8344ac4f6f1a3b04c0dbb986fea090a702b8faa9	scripts|seeded-files.sh
330ce7e4aca5db5e074d021cb6b5580c17464679c6fee83732c918aac1c8d230	scripts|set-coverage-floor.sh
b78a9ae43f5b9ad0b5d6c92c1f986b1e0005ed1313b01e8e8fc4ca09c5e5f65b	scripts|test-budget.sh
5d6857c5dd2610665ce9be6c7b9870345d9d3451f4cbecae42b5f8f5855c961b	src|app.test.tsx
bd43caebd208435102e89ba538fbe9377b7feed90cb9412542364519deed421a	src|app.tsx
8e9f6d518b73a60c978110736cf4d6b0a28e307250283e47b6318bc20d1f2b26	src|components|layout|error-boundary.tsx
38fd1e902f02659905689c4176c3f405539afefbaa3aad854b57ad75b4a74ab4	src|components|layout|index.ts
af08d5c43cabe45942af39fdaedb94c119b9ace7f44120d851bf13cb89d0c03d	src|components|layout|navbar.tsx
8bd386cc8b5655924e793c7b211882cfc3dfe7bf713501121f5d871de727d4f3	src|components|layout|providers.tsx
8b8763471492a09d9115442cf90dd2bce8ab3bae9ef48a10522d388b41ecfe0c	src|components|layout|root-layout.tsx
8f61cfc6a59458f48b4be3c92fe2778419e4edb6e65c8af0ce9598f2bdab0f1f	src|components|layout|site-footer.tsx
8c3bb336674cf344ac008be63e4575c00e9bb5b68a4701b8980449342575929a	src|components|widgets|brand-text.tsx
670d7167d825d5d254ef66f27e12f23b26c9d71739573230dcc6fe781b4f4583	src|components|widgets|custom-card.tsx
87420ad1384a147ad4b16a9cfd14df9979985d11d0037cef37b47cbb8a23fb5e	src|components|widgets|custom-dialog.tsx
d31111ebe18ae274df1729c92da2bc70c285f2b90febba0657e4e0cc6e224bb5	src|components|widgets|custom-form-field.tsx
ba76804281006c5826d1d989f2e572359a479dffce0240539e7c2739d0b9ebc5	src|components|widgets|index.ts
66f44b356269cabf6c2035c950c802e204b1e09b446976abe89098c73621c2d6	src|components|widgets|link-list.tsx
77c194046612c335a4613a0e23e6e21e4a445c281f1260306991e3f0b43df695	src|components|widgets|media-card.tsx
6535a01d454fd1d899ff34c19d736e3d872a3322cb8f710b6b0e52eff3cdcb56	src|components|widgets|pill.tsx
877a55a1b9e2ba1849e827af597e54a4c091b191442feb3dc4069a24cd5f9b3b	src|features|auth|components|auth-provider.tsx
5856ac0f114df83dc438888fab1b931cce30dc76ecbbcc6456b962685cd3e3d6	src|features|auth|components|index.ts
95bf565f02f0f4b88f1c0f53e8aa2f3adec502c7b3e5b2856fdbc9d9954000ee	src|features|auth|components|login-card.tsx
4bf3e699118b0d8188e03239161a8009e6037187a8b656ad89cda9a7e2ada885	src|features|auth|components|protected-route.tsx
dd3d953ced9562f90455a0ad7883f7ce31ebccc558117f2bb545f33ea87ceecc	src|features|auth|hooks|index.ts
5414087edb4e273ee64440d0323329a56483dcc24d05f4edbe742c18a3fedbd5	src|features|auth|hooks|use-auth.ts
244d6366af8260c523645e8acb68a8a7c1e51975ddab47f970d4addcda249392	src|features|auth|index.ts
7b109c9fee52f15a1feef873732c9804f54c955de77b0f3b2b24cef1a4587da3	src|features|auth|types.ts
02cad49b8d26185e3ebddde3e5c4f739d15a3ab3f5785e097dd177ca9345bd49	src|features|example|api|example-service.test.ts
f49bd2895e579354e857f2f2ec7be7501d93f6e21c39641d84fab8bf313b320f	src|features|example|api|example-service.ts
1cceca65c4f680b7db4ff1c09847c9b93856ae74e45ad50b68ce4927c98274b7	src|features|example|api|index.ts
ab675cdc3bc8e7d077806697ed82d5f406530ed777de65b8fd6108b8d90d9722	src|features|example|components|example-card.test.tsx
67f9e3066fe551221adbafdf59d46d61896dd555a65f77613f61e12d62a0672a	src|features|example|components|example-card.tsx
97a7760d41f8627a760d24425464851c43180a34c307855235fea1fe3fbe0863	src|features|example|components|example-list.tsx
e88d43b1ea8ac1cb75c7b5abe192d6da2f5542461ac5331cde44287a14673a7c	src|features|example|components|index.ts
3d051492e79bb6ff85514b48303012c9dfc474ce2a04d17c90190f88313d2730	src|features|example|constants.ts
6946fbafa176f562b9323a9aadddfac646742c7138b2a5ac9ebfa1803b40d278	src|features|example|hooks|index.ts
1c83cd1eca824e1359acbe6bcc09cfa6b23c2c415fa4995e1a026628e75f3ec8	src|features|example|hooks|use-example-items.query.ts
e3e12d00057f3a7d6a20c93400e0948f9845d8e536d06ffd09f05f369d7f1b3c	src|features|example|index.ts
e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855	src|features|example|schemas|index.ts
77133584ac517cdacdc880962555a9369047476c06b1ab47c2c26b4da2aaa6ed	src|features|example|types.ts
8a243cdc0cc20804b7aac06bf314a121bf12772daa02aa040257033363f229ed	src|hooks|index.ts
da7f4c797fdf14d97080156378f5560d17762add578656638523a36fdd4751d4	src|lib|clients|fetch-client.test.ts
607783761ff5951392be2967dbaff297e76a5f5988aee4671f4adc175e06c80a	src|lib|clients|fetch-client.ts
d8ef54b8a0e6b0261b87372b05b81345fcc5905bd3772b7d49cfa8c78988c133	src|lib|constants|env.ts
e24d12245bb2fe02d1763bbf754b2ec2fc825c6fafd106a3a5a543895ff6da37	src|lib|constants|index.ts
856eeb26b1d009283ea5b12ed308292a44f0f5e42cdf6395355ece7bdc5a1b84	src|lib|constants|routes.ts
236a5b3ace2596f18520fb4e1d3883e899f69b2ba65e94ec299482bf848f5055	src|lib|errors|api-error.ts
58d6f573500198cfd0cdf7d73b74d8ec9abca8ee8de2cc8fbd461250732a3b6e	src|lib|errors|error-log-handler.ts
931fabb34afdea740693a59a4964d1c2978746c3a07c309bdb161830131cbf60	src|lib|errors|global-handlers.test.ts
b493a2b4aff71277c27005ed7f1318f870b5d3bdf0358e0544e4a31eda6e3ff9	src|lib|errors|global-handlers.ts
79de14caa02f8060fe7c987178f8f1e0598fc2c48ce1871b7409ed670ca13055	src|lib|errors|index.ts
9304a861c8673bee09e0f12de31773abbde503b02e59dfd74763ddec2e37cf05	src|lib|utils|index.ts
0abecc59bdef63bddb77ffe667954deda290fe61e59ef10d3f394ae969f63086	src|main.tsx
9c6d883c2af9de65ca68cf8581644642e297baddc8402f8296035debc64141f9	src|pages|dashboard.tsx
dde160de65278cef2bca887038fb74d089104c01d144e82463756685d2ace519	src|pages|home.tsx
e766c4187acdf61e93669ae2ca27018fcd72a4cbf138349ad1a3ef420bbfaca2	src|pages|index.ts
8e5f749d9ea2f277227b92412123aa5d760d4832362ac05a1059cdb4aa426a83	src|pages|login.tsx
7576695a640ace9e4605c3af92685eed6fab458dd140beba1749b516bf637e2b	src|pages|not-found.tsx
301ea478d4d2760adaf5df239aafd573cd6a5fa4916a78f5f0dbbc3ffd97e90d	src|router.tsx
be571557f1bf7194ab7ccc562485198d1027e9c01662ec08196bd5296fd9a594	src|styles|globals.css
e696e3641a7e5ccf290230e22fd4e174a0e7705877c3bfafc22000c2092dea02	src|test|setup.ts
18f3a45a70088a553d4b029c0fc44270884c943a83e16bd8ab1949fdaf5ae70f	tsconfig.json
41555af3f516578eb8d948261621ceaaea54246006909b71c793fa117fdc67f1	vite-env.d.ts
450424abf50b6af7d4221b54f613f91159cf25c6a001b65e6e9284447c6c4b5f	vite.config.ts
SEEDED_FILES
      ;;
  esac
}
# END seeded-facts

# gate-ratchet.sh --seeded-table <stack> prints "sha256<TAB>path" for every file a template-only scaffold of the stack writes (fp_files); the review, comments and contract gates read it to leave out exactly the files that equal their seed. An unknown stack or an empty table exits 2.
if [ -n "$table_mode" ]; then
  case "$table_stack" in
    fastapi | nestjs | nextjs | vite-react) ;;
    *) die "--seeded-table: unknown stack '$table_stack'" ;;
  esac
  fp_files "$table_stack" > "$wd/table.out" || die "--seeded-table: cannot read the seeded file table of $table_stack"
  [ -s "$wd/table.out" ] || die "--seeded-table: the seeded file table of $table_stack is empty"
  cat "$wd/table.out"
  exit 0
fi

# fp_judge <label> <kind> <blob file> <base facts file> <seeded flag> <newfile flag> <b flag>: reads one file with facts.awk and compares it with the given facts the way a merge-base file is compared.
fp_judge() {
  local msg
  tr -d '\r' < "$3" > "$wd/fp.judge.lf" || die "cannot read $1"
  if ! msg=$(awk -v K="$2" -v B="$7" -f "$wd/facts.awk" "$wd/fp.judge.lf" 2>&1 > "$wd/fp.head.f"); then
    printf 'UNREADABLE %s: %s (fail closed)\n' "$1" "$msg"; unreadable=1; return 0
  fi
  awk -v F="$1" -v NEWFILE="$6" -v SEEDED="$5" -f "$wd/compare.awk" "$4" "$wd/fp.head.f" || weakened=1
}

# On a first push lefthook.yml and every tracked CI file must be the seeded file of the stack, byte for byte once carriage returns are removed (fp_wholefile). Nothing else is normalised, so an extra step, job, hook, key or comment is refused.
fp_struct() {
  local pre=$1 f rel stack h want n_ci=0 n_hk=0 known=0
  stack=$(git show "HEAD:${pre}.claude/harness.json" | tr -d '\r' | sed -n 's/^[[:space:]]*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p' | awk 'NR == 1') || die "cannot read ${pre}.claude/harness.json at HEAD"
  case "$stack" in
    fastapi | nestjs | nextjs | vite-react) known=1; fp_wholefile "$stack" > "$wd/fp.whole" || die "cannot read the seeded hashes of $stack" ;;
  esac
  while IFS= read -r f; do
    case "$f" in "$pre"*) rel=${f#"$pre"} ;; *) continue ;; esac
    case "$rel" in
      lefthook.yml) n_hk=1 ;;
      .github/workflows/ci.yml | azure-pipelines.yml | azure-pipelines/templatecentral-gates.yml) n_ci=$((n_ci + 1)) ;;
      *) continue ;;
    esac
    [ "$known" -eq 1 ] || continue
    git show "HEAD:$f" > "$wd/fp.blob" || die "cannot read $f at HEAD"
    tr -d '\r' < "$wd/fp.blob" > "$wd/fp.blob.lf" || die "cannot read $f"
    h=$(fp_sha "$wd/fp.blob.lf") || die "cannot hash $f"
    want=$(awk -F'\t' -v p="$rel" '$2 == p { print $1; exit }' "$wd/fp.whole") || die "cannot read the seeded hashes of $stack"
    if [ "$h" != "$want" ]; then
      printf 'WEAKENED %s: differs from the seeded file of the %s stack (the gate wiring files must be untouched on the first push)\n' "$f" "$stack"; weakened=1
    fi
  done < "$wd/fp.paths"
  if [ "$n_hk" -eq 0 ]; then printf 'WEAKENED %slefthook.yml: not recorded and tracked, so no gate runs before a commit\n' "$pre"; weakened=1; fi
  if [ "$n_ci" -eq 0 ]; then printf 'WEAKENED %s.github/workflows/ci.yml: no CI file is recorded and tracked, so no gate runs in CI\n' "$pre"; weakened=1; fi
}

# The tracked files under one harness folder's .claude/.harness-base/ mirror: each must be a manifest path whose bytes equal the manifest hash, as tc-copy.sh finish writes it; a mirror with files missing is refused. An absent mirror is fine. The mirror is the one place a harness path may sit under a real root, so it is judged here and not as a root of its own.
fp_mirror() {
  local pre=$1 mp full rel want m
  mp=${pre}.claude/.harness-base/
  awk -v p="$mp" 'index($0, p) == 1' "$wd/fp.paths" > "$wd/fp.mir" || die "cannot read the tracked files of HEAD"
  [ -s "$wd/fp.mir" ] || return 0
  while IFS= read -r full; do
    rel=${full#"$mp"}
    printf '%s\n' "$full" >> "$wd/fp.covered"
    want=$(awk -F'\t' -v r="$rel" '$1 == r { print $2; exit }' "$wd/fp.man") || die "cannot read the manifest of HEAD"
    if [ -z "$want" ]; then printf 'WEAKENED %s: the mirror holds a path the seeded manifest does not record\n' "$full"; weakened=1; continue; fi
    m=$(fp_mode "$full") || die "cannot read the tree of HEAD"
    case "$m" in 100644 | 100755) ;; *) printf 'WEAKENED %s: is not a regular file (mode %s)\n' "$full" "$m"; weakened=1; continue ;; esac
    git show "HEAD:$full" > "$wd/fp.blob" || die "cannot read $full at HEAD"
    if [ "$(fp_sha "$wd/fp.blob")" != "$want" ]; then printf 'WEAKENED %s: the mirror copy differs from the hash the seeded manifest records (after a reviewed edit and regen-harness.sh, copy the file over its mirror copy too)\n' "$full"; weakened=1; fi
  done < "$wd/fp.mir"
  awk -F'\t' -v pre="$pre" -v mp="$mp" 'NR == FNR { t[$0] = 1; next } FILENAME == ARGV[2] { m[$0] = 1; next } (pre $1) in t && !((mp $1) in m) { print $1 }' "$wd/fp.paths" "$wd/fp.mir" "$wd/fp.man" > "$wd/fp.mirmiss" || die "cannot compare the mirror with the manifest"
  while IFS= read -r rel; do
    printf 'WEAKENED %s%s: the mirror has no copy of it (a partial mirror cannot vouch for the harness)\n' "$mp" "$rel"; weakened=1
  done < "$wd/fp.mirmiss"
}

# Reads the root-level config files of one harness folder at <rev> (paths listed in <paths>) into their facts: fp.k<tag>.<kind> holds the facts, fp.n<tag>.<kind> a mark per file read. <loud> 1 reports an unreadable file; 0 leaves that kind unmarked, so a caller falls back to the seeded floors.
fp_collect() {
  local rev=$1 pre=$2 paths=$3 tag=$4 loud=$5 f rel kind k why bad=""
  for k in pyproject pyright tsconfig vitest jscpd eslint pnpmws pkgjson npmrc; do : > "$wd/fp.k$tag.$k"; : > "$wd/fp.n$tag.$k"; : > "$wd/fp.f$tag.$k"; done
  while IFS= read -r f; do
    case "$f" in "$pre"*) rel=${f#"$pre"} ;; *) continue ;; esac
    case "$rel" in */*) continue ;; esac
    kind_of "$rel"; kind=$KIND
    case "$kind" in pyproject | pyright | tsconfig | vitest | jscpd | eslint | pnpmws | pkgjson | npmrc) ;; *) continue ;; esac
    case "$rel" in vitest.workspace.* | jest.config.*) continue ;; esac
    if [ "$loud" -eq 1 ]; then git show "$rev:$f" > "$wd/fp.blob" || die "cannot read $f at $rev"; else git show "$rev:$f" > "$wd/fp.blob" 2> /dev/null || { bad="$bad $kind"; continue; }; fi
    tr -d '\r' < "$wd/fp.blob" > "$wd/fp.blob.lf" || die "cannot read $f"
    if ! why=$(awk -v K="$kind" -v B=1 -f "$wd/facts.awk" "$wd/fp.blob.lf" 2>&1 > "$wd/fp.head.f"); then
      if [ "$loud" -eq 1 ]; then printf 'UNREADABLE %s: %s (fail closed)\n' "$f" "$why"; unreadable=1; else bad="$bad $kind"; fi
      continue
    fi
    if [ "$kind" = pnpmws ] && [ -z "$tag" ]; then fp_release_age_allowed "$pre"; fi
    cat "$wd/fp.head.f" >> "$wd/fp.k$tag.$kind"
    printf 'x' >> "$wd/fp.n$tag.$kind"
    printf '%s ' "$rel" >> "$wd/fp.f$tag.$kind"
  done < "$paths"
  for k in $bad; do : > "$wd/fp.n$tag.$k"; done
}

# Sets fp_a to the oldest commit on the first-parent history of HEAD that tracks the manifest of the harness folder <pre>, and fp_b to its parent when that parent holds none of the anchor files, the case of an adopted project: the legacy history first, the harness added in a later commit. A manifest in the first commit leaves fp_b empty, so a scaffolded project is judged as before.
fp_anchor() {
  local pre=$1 par
  fp_a=""; fp_b=""
  fp_a=$(git log --first-parent --diff-filter=A --format=%H -- "${pre}.claude/harness.json" | tail -n 1) || die "cannot find the commit that added ${pre}.claude/harness.json"
  [ -n "$fp_a" ] || return 0
  par=$(git rev-parse -q --verify "$fp_a^1^{commit}" 2> /dev/null) || return 0
  git ls-tree -r --name-only -z "$par" | tr '\0' '\n' > "$wd/fp.bt" || die "cannot list the tracked files before the adoption commit"
  if gs_test grep -Eq '(^|/)([.]claude/(gates[.]txt|harness[.]json|seeded-paths[.]txt)|scripts/(gate-ratchet|seeded-files)[.]sh)$' "$wd/fp.bt"; then return 0; fi
  fp_b=$par
}

# The project-owned config kinds of one harness folder, held to the seeded floors with the effective-value readers the merge-base comparison uses; override files that a tool reads instead of a config the scaffold ships are WEAKENED. Python and TypeScript are told apart by the source under src/.
# A first push has no base to show that a minimumReleaseAgeExclude entry was already there, so the adoption record decides: the facts of an entry that is one exact package name listed in the manifest-pinned .claude/release-age-exclude.txt are dropped from the pnpm-workspace facts (and the key's "present" fact when every entry was dropped). An entry the file does not list, a wildcard or a range stays a fact and fails the compare with the seeded floors.
fp_release_age_allowed() {
  local lf="$wd/fp.raa.list"
  if git cat-file -e "HEAD:${1}.claude/release-age-exclude.txt" 2> /dev/null; then
    git show "HEAD:${1}.claude/release-age-exclude.txt" | tr -d '\r' > "$lf" || die "cannot read ${1}.claude/release-age-exclude.txt at HEAD"
  else
    : > "$lf"
  fi
  awk -F'\t' -v re='^(@[A-Za-z0-9][A-Za-z0-9._~-]*/)?[A-Za-z0-9][A-Za-z0-9._~-]*(@[0-9]+[.][0-9]+[.][0-9]+([-+][A-Za-z0-9.+-]+)?)?$' '
    NR == FNR { l = $0; gsub(/^[ \t]+|[ \t]+$/, "", l); if (l != "" && l !~ /^#/ && l ~ re) ok[l] = 1; next }
    $1 == "set" && $2 == "minimumReleaseAgeExclude" && $3 != "present" { if (($3 in ok)) { dropped++; next } kept++ }
    $1 == "set" && $2 == "minimumReleaseAgeExclude" && $3 == "present" { pres = NR; held[NR] = $0; next }
    { out[++n] = $0; at[n] = NR }
    END { for (i = 1; i <= n; i++) print out[i]; if (pres && !(dropped > 0 && kept == 0)) print held[pres] }
  ' "$lf" "$wd/fp.head.f" > "$wd/fp.head.g" || die "cannot read the release-age allow-list"
  mv "$wd/fp.head.g" "$wd/fp.head.f" || die "cannot replace the pnpm facts"
}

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
  fp_collect HEAD "$pre" "$wd/fp.paths" "" 1
  # An adopted project's own configs are held to what the legacy history had (the commit before the adoption commit, read as B): a kind B had is compared with B, never weaker; a kind B lacked is held to the seeded floors. A legacy value below the seeded floor is accepted at its old value and listed in fp.legacy, because a forged legacy commit cannot be told from a real one.
  if [ -n "$fp_b" ]; then
    git ls-tree -r --name-only -z "$fp_b" | tr '\0' '\n' > "$wd/fp.paths.b" || die "cannot list the tracked files before the adoption commit"
    fp_collect "$fp_b" "$pre" "$wd/fp.paths.b" B 0
  fi
  for k in pyproject pyright tsconfig vitest jscpd eslint pnpmws pkgjson npmrc; do
    need=""
    case "$k" in
      pyproject | pyright) [ -z "$py_fam" ] || need=1 ;;
      jscpd) [ -z "$py_fam$ts_fam" ] || need=1 ;;
      tsconfig | vitest | eslint | pnpmws | pkgjson) [ -z "$ts_fam" ] || need=1 ;;
    esac
    if [ -n "$fp_b" ] && [ -s "$wd/fp.nB.$k" ] && [ ! -s "$wd/fp.n.$k" ]; then
      printf 'WEAKENED %s: the legacy %s config was deleted, and every config the project had before the adoption commit must stay and not be weaker\n' "$pre" "$k"; weakened=1; continue
    fi
    if [ -s "$wd/fp.n.$k" ] || [ -n "$need" ]; then
      if [ ! -s "$wd/fp.n.$k" ]; then printf 'WEAKENED %s: no %s config file is tracked, so the seeded floors it holds are not recorded anywhere\n' "$pre" "$k"; weakened=1; continue; fi
      fp_seeded "$stack" | awk -F'\t' -v k="$k" '$1 == k { print substr($0, length(k) + 2) }' > "$wd/fp.seed" || die "cannot read the seeded facts of $k"
      if [ -n "$fp_b" ] && [ -s "$wd/fp.nB.$k" ]; then
        leg_rc=0
        awk -v F="$(sed 's/ *$//' "$wd/fp.fB.$k")" -v NEWFILE=0 -v NEWTABLES=1 -v SEEDED=1 -f "$wd/compare.awk" "$wd/fp.seed" "$wd/fp.kB.$k" > "$wd/fp.leg" 2>&1 || leg_rc=$?
        if [ "$leg_rc" -ne 0 ]; then sed 's/^WEAKENED /  /' "$wd/fp.leg" >> "$wd/fp.legacy"; fi
        awk -v F="${pre}$k config" -v NEWFILE= -v SEEDED=0 -f "$wd/compare.awk" "$wd/fp.kB.$k" "$wd/fp.k.$k" || weakened=1
        continue
      fi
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
      if (name ~ /^(vite[.]config|vitest[^\/]*[.]config)[.]([cm]?[jt]s|json)$/) v[dir]++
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
  fp_anchor "$pre"
  fp_anc=${fp_a:-$fp_root_commit}
  fp_multi=0
  if [ -n "$fp_anc" ] && [ "$fp_anc" != "$(git rev-parse HEAD)" ]; then fp_multi=1; fi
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
        if [ "$fp_multi" -eq 1 ] && git cat-file -e "$fp_anc:$full" 2> /dev/null; then
          git show "$fp_anc:$full" > "$wd/fp.rootblob" || die "cannot read $full at the adoption commit or the first commit"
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
  fp_mirror "$pre"
  fp_cfg "$pre"
  derived=$(cut -f1 "$wd/fp.man" | awk '$0 == ".claude/seeded-paths.txt" { next } /^scripts\/.*\/|^\// { next } /^(scripts|[.]lefthook|[.]claude)\// { print }' | LC_ALL=C sort -u) || die "cannot derive the shipped-path list"
  if [ "$derived" != "$(cat "$wd/fp.list")" ]; then printf 'WEAKENED %s: differs from the shipped paths the manifest implies (the list decides which files lint and the test budget skip)\n' "$lpath"; weakened=1; fi
  if [ "$fp_multi" -eq 1 ]; then
    if [ -n "$fp_root_commit" ] && [ "$fp_root_commit" != "$fp_anc" ]; then
      git ls-tree -r --name-only -z "$fp_root_commit" | tr '\0' '\n' > "$wd/fp.roottree" || die "cannot list the first commit"
      if gs_test grep -Eq "$fp_harness_re" "$wd/fp.roottree"; then
        printf 'WEAKENED %s: the first commit holds harness files but no manifest, so a later change to the harness has nothing to be compared with\n' "$mpath"; weakened=1
        return 0
      fi
    fi
    if [ -z "$fp_anc" ] || ! git cat-file -e "$fp_anc:$mpath" 2> /dev/null; then
      printf 'UNREADABLE %s: cannot find the commit that holds the manifest to compare with (fail closed)\n' "$mpath"; unreadable=1; return 0
    fi
    if ! sm_read "$fp_anc" "$mpath" "$wd/fp.rootman" || ! sm_list "$fp_anc" "$lpath" "$wd/fp.rootlist"; then
      printf 'UNREADABLE %s: cannot read the manifest of the commit that recorded it (fail closed)\n' "$mpath"; unreadable=1; return 0
    fi
    if ! cmp -s "$wd/fp.man" "$wd/fp.rootman" || ! cmp -s "$wd/fp.list" "$wd/fp.rootlist"; then
      printf 'WEAKENED %s: the manifest or the shipped-path list differs from the one the first commit or the adoption commit recorded; with no base branch nothing else vouches for the change\n' "$mpath"; weakened=1
    fi
  fi
}

# Paths only a templateCentral harness ships. With none of the anchor files (manifest, list, gates.txt, the ratchet, seeded-files.sh) but one of these tracked, the harness was stripped of what could judge it; a lefthook.yml or CI file alone is no sign, since a project may have its own before adoption.
fp_harness_re='(^|/)([.]claude/(verify-harness|ci-gates|gate-budget|regen-harness)[.]sh|[.]claude/hooks/[^/]+|[.]claude/(comment-hygiene-patterns|registry-hosts|release-age-exclude|allowed-licences|licence-exceptions|change-size-exclude|review-checklist|review-checklist-stack|bundle-budget)[.]txt|[.]claude/gate-budget[.]conf|[.]lefthook/commit-msg[.]sh|scripts/(check-[^/]+|test-budget[.]sh|scan-secrets[.]sh|record-review[.]sh|remove-harness[.]sh|py-env[.]py|generate-sbom[.]sh|eslint-effective[.]mjs|duplicate-tests-ts[.]mjs|duplicate_tests_py[.]py|export-openapi[.][a-z]+|gate-baseline[.]sh))$'

# No base at all (a first push): passes only when every harness file at HEAD is the seeded one or a project edit the class of the file allows, the project-owned configs hold the seeded floors, and no file outside the manifest can change a gate. The manifest cannot vouch for itself: after more than one commit it must equal the first commit's; a single commit that rewrites files and manifest together cannot be told from a pristine scaffold by anything in the repository, so a human reads that push.
first_push_check() {
  local roots r n stray
  export GIT_NO_REPLACE_OBJECTS=1
  weakened=0; unreadable=0; fp_multi=0; fp_root_commit=""; fp_anc=""; fp_a=""; fp_b=""
  : > "$wd/fp.legacy"
  git -c core.quotepath=false ls-tree -r HEAD > "$wd/fp.tree" || die "cannot list the tracked files of HEAD"
  if awk -F'\t' '$2 ~ /^"/ { f = 1 } END { exit f ? 0 : 1 }' "$wd/fp.tree"; then
    echo "gate-ratchet: FAIL, a tracked path needs C-style quoting (a quote, backslash or control character in its name), so no rule can match it reliably; rename it"
    exit 2
  fi
  awk -F'\t' '$1 !~ /^160000 / { print substr($0, index($0, "\t") + 1) }' "$wd/fp.tree" > "$wd/fp.paths" || die "cannot read the tracked files of HEAD"
  roots=$(sed -n -E 's@^(.*/)?([.]claude/(gates[.]txt|harness[.]json|seeded-paths[.]txt)|scripts/(gate-ratchet|seeded-files)[.]sh)$@./\1@p' "$wd/fp.paths" | LC_ALL=C sort -u) || die "cannot find the harness folders of HEAD"
  # The .claude/.harness-base/ mirror of a real root holds copies of the manifest paths; it is judged by fp_mirror, so it is no root of its own. A folder of that name with no real root beside it stays a root.
  roots=$(printf '%s\n' "$roots" | awk -v PF="$wd/fp.paths" 'BEGIN { while ((getline l < PF) > 0) t[l] = 1 } { r = substr($0, 3); k = ".claude/.harness-base/"; if (length(r) >= length(k) && substr(r, length(r) - length(k) + 1) == k && ((substr(r, 1, length(r) - length(k))) ".claude/harness.json") in t) next; print }') || die "cannot find the harness folders of HEAD"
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
  awk -F'\t' 'NR == FNR { c[$0] = 1; next } !($2 in c) && $1 !~ /^(jscpd|npmrc|eslint|pkgjson|pnpmws|tsconfig|vitest|coveragerc|pyproject|pyright|conftest|sonar|hadolint|seedmf|allow)$/ { printf "WEAKENED %s: a guarded %s file the seeded manifest does not record\n", $2, $1 }' "$wd/fp.covered" "$wd/fp.rows" >> "$wd/fp.extra" || die "cannot compare the guarded files with the manifest"
  # Names are matched in lower case: a case-insensitive file system loads Lefthook-local.yml as lefthook-local.yml. Only an exact manifest path (in c) is accepted.
  awk 'NR == FNR { c[$0] = 1; next } { l = tolower($0) } !($0 in c) && (l ~ /(^|\/)lefthook[^\/]*[.](ya?ml|json|toml)$/ || l ~ /(^|\/)[.]lefthook/ || l ~ /(^|\/)[.]eslintrc/ || (l ~ /(^|\/)[.]claude\// && l !~ /(^|\/)[.]claude\/(rules|skills|commands)\// && $0 !~ /(^|\/)[.]claude\/(harness[.]json|dep-audit-allow[.]txt)$/)) { printf "WEAKENED %s: a config or hook file the seeded manifest does not record, and it can override a gate\n", $0 }' "$wd/fp.covered" "$wd/fp.paths" >> "$wd/fp.extra" || die "cannot compare the harness folders with the manifest"
  # Only the seeded CI files may exist: any other azure-pipelines yaml or azure-pipelines folder, any gitlab CI yaml, and any case variant of the workflows folder is refused.
  awk 'NR == FNR { c[$0] = 1; next } { l = tolower($0) } !($0 in c) && (l ~ /(^|\/)[.]?azure-pipelines[^\/]*[.]ya?ml$/ || l ~ /(^|\/)[.]?azure-pipelines\// || l ~ /(^|\/)[.]gitlab-ci[^\/]*[.]ya?ml$/ || l ~ /(^|\/)[.]gitlab\// || (l ~ /(^|\/)[.]github\/workflows\// && $0 !~ /(^|\/)[.]github\/workflows\//)) { printf "WEAKENED %s: a CI file the seeded manifest does not record\n", $0 }' "$wd/fp.covered" "$wd/fp.paths" >> "$wd/fp.extra" || die "cannot compare the CI files with the manifest"
  if [ -s "$wd/fp.extra" ]; then LC_ALL=C sort -u "$wd/fp.extra"; weakened=1; fi
  if [ -s "$wd/fp.legacy" ]; then
    echo "NOTE first push: these configs existed before the adoption commit and are accepted at their old value, which is below the seeded floor; a human must read them (each line: the value the seeded floor holds, then the legacy value):"
    LC_ALL=C sort -u "$wd/fp.legacy"
  fi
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
[ "$checked" -gt 0 ] || die "no config file was compared, so nothing was checked; a run that checked nothing is never a pass"
echo "gate-ratchet: ok, no gate weaker than at the merge base ($checked config files compared)"
