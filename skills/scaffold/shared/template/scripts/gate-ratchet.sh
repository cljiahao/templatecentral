#!/usr/bin/env bash
# Gate-config ratchet: gate-ratchet.sh <base-ref|auto>. Fails when HEAD weakens a gate versus the merge base. Offline; runs the merge-base copy of itself and reads tracked files through git only.
# gate-ratchet.sh --list-guarded [ref] prints "kind<TAB>path<TAB>enforced" for every tracked file the ratchet compares; enforced is 1 when the allow-gate-change label can never waive the kind. ci-gates.sh, verify-harness.sh, protect-files.sh and the tests read that one list.
# Scope: the ratchet guards gate scripts and the files that call them, thresholds, test and install scripts and their flags, lint and test-runner settings. Test bodies are covered by the coverage gate, not by the ratchet.
# Guarded set, derived from the tracked tree, never listed by hand: each file under .claude/hooks/, each .claude/*.sh, .claude/settings.json, every scripts/ or .claude/ path named in a hook, .claude/*.sh, gates.txt, scripts/, lefthook, a Node hook-manager folder, CI file, Makefile or package.json gate script, and every protect-files.sh pattern except instruction, invariant, agent, MCP, image and merge-snapshot entries. Skill, agent, rule and markdown files are never read. Parsed configs keep their parsed comparison; the rest are compared by content.
# Test scripts: every package.json script whose name has a test, coverage, lint, typecheck, build, check, verify, ci, format or audit word keeps its word list. Any change is a finding except these known-safe words: --reporter, --coverage.reporter, --outputFile (with or without a value), --coverage.reportsDirectory=, --silent, --color, --no-color. A script that is gone is a finding; a new script is covered by the flag checks and the CI and lefthook comparison.
# pytest: any change to a [tool.pytest.ini_options] key or a new key is a finding, except raising --cov-fail-under and the markers, pythonpath and asyncio_default_fixture_loop_scope keys.
# import-linter: every key of [tool.importlinter] and its contracts must stay as it was (layers, root_packages, ignore_imports); a new .importlinter or setup.cfg competes with it.
# Type checkers: tsconfig and pyright strictness may tighten, never loosen; a new tsconfig or pyright config may not switch strictness off.
# Closed list of config keys the ratchet reads beyond the above: pnpm-workspace.yaml strictDepBuilds, ignoreScripts and blockExoticSubdeps (allow-list: only the literal safe value true passes, false is a fact, any other value or key form the reader cannot judge is UNREADABLE), tsconfig files (an empty list, or one holding only empty strings, is a fact), eslint no-empty (any allowEmptyCatch other than literal false is a fact; options, or any key written with a backslash (no-empty options, a quoted pnpm-workspace.yaml key, a tsconfig or pyright key, an eslint rule name), cannot be read and are UNREADABLE), .npmrc ignore-scripts (true safe, false a fact) and dangerously-allow-all-builds (false safe, true a fact; blanks stripped and one matching quote pair removed, any other value UNREADABLE), and every vitest*.config.* file (an existing one is compared by its facts; a new one beside a vite or vitest config is WEAKENED). A value the readers cannot parse fails closed; nothing they read is skipped.
# Allow-lists: dep-audit-allow.txt may only lose lines; comment-hygiene-patterns.txt may only gain lines at the end.
# Seeded-file exemptions: when the merge base has .claude/harness.json, a new entry, a changed origin_hash or a path added to .claude/seeded-paths.txt is WEAKENED, a dropped manifest is WEAKENED, an entry or list line removed is fine, and an unreadable or duplicated manifest is UNREADABLE. The seedmf kind is not enforced, so the human-applied allow-gate-change label waives WEAKENED (the bless, upgrade and refresh routes change hashes and entries and need it); UNREADABLE is never waived. When the merge base has .claude/gates.txt but no manifest, a manifest added in this change is WEAKENED (human waiver only). Without any harness at the merge base (adoption) one NOTE counts the exempt files.
# First push: with no base ref at all, every manifest entry is judged by its class (fp_class): gate scripts, hooks and lists by hash; project text by presence; lefthook.yml and the CI files by their whole content (each must equal the seeded file of the stack, carriage returns aside, so an extra step, job or hook is refused too), and the .claude/.harness-base/ mirror by the manifest hashes; the project-owned test, coverage, lint, type, duplication, package and workspace configs by their facts (the same facts.awk and compare.awk as a merge-base file) against the facts of the seeded config, held in fp_seeded and generated in the plugin repository by scripts/seeded-facts.sh, with any new config file a tool would read instead of them WEAKENED. A weakened pinned file names how to change it legitimately: after the first push through the normal path, or with .claude/regen-harness.sh. No harness file may sit outside the manifest, and a history of several commits is held to its root commit's manifest. A missing, malformed or unreadable manifest, harness files with every anchor file gone, a shallow clone or a remote-tracking ref that is not the base fails closed; a single commit has no in-repo anchor, so a self-consistent forged manifest in one commit cannot be told from the scaffold.
# Effective eslint config (TypeScript stacks, needs installed dependencies): scripts/eslint-effective.mjs of the merge base prints, for the merge-base tree and for HEAD, every error-severity rule with its options, the processor, parser, parser options and linter options per lintable file. A rule that was an error and no longer is with the same options, a file that was linted and is now ignored, a new processor, a changed parser or parser options, or a lower report-unused or inline-config setting is a finding; so is a new eslint.config.* in a folder that had none at the merge base. A helper failure, missing node or missing node_modules fails closed. It runs when a tracked script, config, JSON, ignore or eslint.config.* file changed, and is skipped when the merge base has no helper.
# Documented limits of that check: a config that behaves differently when it detects the ratchet (environment sniffing), changes inside node_modules, and rule options that embed an absolute path (the two trees live in different folders).
# Adoption: a first adoption (the merge base has no .claude/gates.txt) compares each adopted config with the merge base copy, and holds a kind the base lacked to the seeded floor. Edits the adopt guide prescribes pass only in their exact form: the step 7 check and test:ci chain (seeded line, then ` && pnpm run <name>:project`, with the old line kept as <name>:project) and the step 8b import of the unchanged seeded layers.config.mjs spread as ...layers. Anything more is judged as before.
# Does not catch: a config weakened through a plugin the reader cannot load.
set -uo pipefail

die() {
  printf 'gate-ratchet: %s\n' "$1" >&2
  exit 2
}
  . "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "gate-ratchet: scripts/lib.sh is missing or unreadable" >&2; exit 2; }
  declare -F tc_lib_loaded > /dev/null || { echo "gate-ratchet: scripts/lib.sh is empty or incomplete" >&2; exit 2; }
  . "$(dirname "$0")/gate-ratchet-readers.sh" 2> /dev/null || { echo "gate-ratchet: scripts/gate-ratchet-readers.sh is missing or unreadable" >&2; exit 2; }
  declare -F ratchet_write_awk > /dev/null || { echo "gate-ratchet: scripts/gate-ratchet-readers.sh is empty or incomplete" >&2; exit 2; }

# The facts file beside this script: fails closed (exit 2) when it is missing, unreadable, truncated or malformed. It must open with the BEGIN line and close with the END line, hold only comment lines and well-formed rows (seeded: stack, kind and a fact; whole and files: stack, a 64 hex digit hash and a path), and hold rows of every table for every stack.
gr_facts="$(dirname "$0")/gate-ratchet.facts"
[ -f "$gr_facts" ] && [ -r "$gr_facts" ] || die "scripts/gate-ratchet.facts is missing or unreadable"
gr_msg=$(awk -F'\t' '
  NR == 1 && $0 != "# BEGIN gate-ratchet.facts" { print "it does not open with the BEGIN line"; bad = 1; exit }
  { last = $0 }
  /^#/ { next }
  $2 !~ /^(fastapi|nestjs|nextjs|vite-react)$/ { printf "line %d names no known stack\n", NR; bad = 1; exit }
  $1 == "seeded" && NF >= 4 && $3 != "" { n[$1 " " $2]++; next }
  ($1 == "whole" || $1 == "files") && NF == 4 && $3 ~ /^[0-9a-f]+$/ && length($3) == 64 && $4 != "" { n[$1 " " $2]++; next }
  { printf "line %d is not a well-formed row\n", NR; bad = 1; exit }
  END {
    if (bad) exit 1
    if (NR == 0 || last != "# END gate-ratchet.facts") { print "it does not close with the END line (truncated?)"; exit 1 }
    split("seeded whole files", tb, " "); split("fastapi nestjs nextjs vite-react", st, " ")
    for (i = 1; i <= 3; i++) for (j = 1; j <= 4; j++) if (!n[tb[i] " " st[j]]) { printf "it holds no %s row for %s\n", tb[i], st[j]; exit 1 }
  }
' "$gr_facts") || die "scripts/gate-ratchet.facts is malformed: ${gr_msg:-unreadable}"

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
        # The base copy sources its readers beside itself. A base from before the split has none and reads its own awk, so a missing file is not an error here; a base that sources one and lacks it fails closed in the child.
        git show "$mb:scripts/gate-ratchet-readers.sh" > "$wd/gate-ratchet-readers.sh" 2> /dev/null || rm -f "$wd/gate-ratchet-readers.sh"
        # Likewise the facts file: a base from before it existed keeps its table inline, so a missing file is not an error here; a base that reads one and lacks it fails closed in the child.
        git show "$mb:scripts/gate-ratchet.facts" > "$wd/gate-ratchet.facts" 2> /dev/null || rm -f "$wd/gate-ratchet.facts"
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
    package.json | */package.json) KIND=pkgjson ;;
    pyproject.toml | */pyproject.toml) KIND=pyproject ;;
    .gitleaks.toml | */.gitleaks.toml) KIND=gitleaks ;;
    scripts/test-budget.sh | */scripts/test-budget.sh) KIND=budget ;;
    .claude/gates.txt | */.claude/gates.txt) KIND=gates ;;
    .claude/registry-hosts.txt | */.claude/registry-hosts.txt) KIND=hosts ;;
    .claude/dep-audit-allow.txt | */.claude/dep-audit-allow.txt) KIND=allow ;;
    .claude/comment-hygiene-patterns.txt | */.claude/comment-hygiene-patterns.txt) KIND=patterns ;;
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
    .claude/test-count.txt | */.claude/test-count.txt) KIND=testcount ;;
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

# Prints the min_tests value of a test-count file when check-test-count.sh would accept the file, else returns 1. Keep in step with that script.
testcount_floor() {
  local f=$1 v
  if grep -q "$(printf '\r')" "$f"; then return 1; fi
  [ "$(awk '$1 == "min_tests" { n++ } END { print n + 0 }' "$f")" -eq 1 ] || return 1
  awk '/^[[:space:]]*$/ || /^[[:space:]]*#/ || $1 == "min_tests" { next } { bad = 1 } END { exit bad ? 1 : 0 }' "$f" || return 1
  v=$(awk '$1 == "min_tests" { $1 = ""; sub(/#.*$/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit }' "$f") || return 1
  case "$v" in
    '' | *[!0-9]* | 0* | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]*) return 1 ;;
  esac
  printf '%s\n' "$v"
}

# Content check for files whose behaviour is not a parsed value; tracked numbers are masked because the parsed comparison covers them.
content_ok() {
  case "$1" in
    guard) cmp -s "$wd/base" "$wd/head" ;;
    seedmf) return 0 ;;
    testcount)
      # The floor may rise freely; a lower or unreadable min_tests than the merge base is a weakening. Same rules as check-test-count.sh: no carriage return, exactly one min_tests line, no other non-comment line, a whole number of 1 to 7 digits with no leading zero.
      local tb th
      th=$(testcount_floor "$wd/head") || return 1
      tb=$(testcount_floor "$wd/base") || return 0
      [ "$th" -ge "$tb" ]
      ;;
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

ratchet_write_awk "$wd"
# An emptied awk heredoc keeps the function but writes no program; every judge would then pass silently, so refuse to run.
for f in facts.awk compare.awk; do
  [ -s "$wd/$f" ] || die "scripts/gate-ratchet-readers.sh wrote an empty $f: the readers file is incomplete"
done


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
#   dependabot: read by the same facts.awk reader as at a merge base and held to the seeded value.
#   append: lines may only be added at the end; judged against the first commit.
#   pinned: gate scripts, hooks, settings, scanner config, lists and every other file, equal to the manifest hash.
fp_class() {
  case "$1" in
    AGENTS.md | CLAUDE.md | docs/* | .claude/skills/* | .claude/agents/* | .claude/review-checklist.txt | .claude/review-checklist-stack.txt) echo text ;;
    lefthook.yml | .github/workflows/ci.yml | azure-pipelines.yml | azure-pipelines/templatecentral-gates.yml) echo struct ;;
    .github/dependabot.yml) echo dependabot ;;
    .claude/comment-hygiene-patterns.txt) echo append ;;
    *) echo pinned ;;
  esac
}

# The seeded facts, gate wiring hashes and file hashes live in scripts/gate-ratchet.facts (generated by seeded-facts.sh; the file is a pinned gate file, so an edit to it is a gate-script change). One row per line: table, stack, then the row.
#   seeded: the facts the seeded configs of each stack yield, per config kind. A first push has no base commit to read the seeded configs from, so a project-owned config is compared with these, by the same compare.awk the merge-base path uses.
#   whole: the hash and path of each seeded gate wiring file; a first push must hold each tracked one byte for byte, carriage returns aside.
#   files: the sha256 and path (| for each slash) of every file a template-only scaffold of the stack writes. A first push leaves a file out of whole-content judging only on an exact path and exact bytes row here.
fp_rows() {
  awk -F'\t' -v t="$1" -v s="$2" '$1 == t && $2 == s { print substr($0, length(t) + length(s) + 3) }' "$gr_facts" || die "cannot read scripts/gate-ratchet.facts"
}
fp_seeded() { fp_rows seeded "$1"; }
fp_wholefile() { fp_rows whole "$1"; }
fp_files() { fp_rows files "$1" | tr '|' '/'; }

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
    if [ "$rel" = layers.config.mjs ] && [ -z "$tag" ] && [ "${fp_skip_layers:-0}" -eq 1 ]; then continue; fi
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
    FILENAME == ARGV[1] { l = $0; gsub(/^[ \t]+|[ \t]+$/, "", l); if (l != "" && l !~ /^#/ && l ~ re) ok[l] = 1; next }
    $1 == "set" && $2 == "minimumReleaseAgeExclude" && $3 != "present" { if (($3 in ok)) { dropped++; next } kept++ }
    $1 == "set" && $2 == "minimumReleaseAgeExclude" && $3 == "present" { pres = NR; held[NR] = $0; next }
    { out[++n] = $0; at[n] = NR }
    END { for (i = 1; i <= n; i++) print out[i]; if (pres && !(dropped > 0 && kept == 0)) print held[pres] }
  ' "$lf" "$wd/fp.head.f" > "$wd/fp.head.g" || die "cannot read the release-age allow-list"
  mv "$wd/fp.head.g" "$wd/fp.head.f" || die "cannot replace the pnpm facts"
}

# Succeeds when layers.config.mjs of the harness folder <pre> at HEAD is byte for byte the seeded file of <stack> (adopt-install step 8b copies it unchanged); only then may compare.awk take the new './layers.config.mjs' import of eslint.config.mjs as that step.
fp_layers_ok() {
  local want have
  want=$(fp_files "$1" | awk -F'\t' '$2 == "layers.config.mjs" { w = $1 } END { print w }') || return 1
  [ -n "$want" ] || return 1
  git cat-file -e "HEAD:${2}layers.config.mjs" 2> /dev/null || return 1
  git show "HEAD:${2}layers.config.mjs" > "$wd/fp.layers" 2> /dev/null || return 1
  have=$(fp_sha "$wd/fp.layers") || return 1
  [ "$have" = "$want" ]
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
  # Adopt-install step 8b copies layers.config.mjs unchanged into a project that had none. Its facts are then the seeded ones and are left out of the legacy comparison (the import and the spread in eslint.config.mjs are still read), because a file the legacy lacked would otherwise read as new rules switched off.
  layers_ok=0; fp_layers_ok "$stack" "$pre" && layers_ok=1
  fp_skip_layers=0
  if [ "$layers_ok" -eq 1 ] && [ -n "$fp_b" ] && ! git cat-file -e "$fp_b:${pre}layers.config.mjs" 2> /dev/null; then fp_skip_layers=1; fi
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
        awk -v F="${pre}$k config" -v NEWFILE= -v SEEDED=0 -v SEEDFILE="$wd/fp.seed" -v LAYERS_OK="$layers_ok" -f "$wd/compare.awk" "$wd/fp.kB.$k" "$wd/fp.k.$k" || weakened=1
        continue
      fi
      awk -v F="${pre}$k config" -v NEWFILE=0 -v NEWTABLES=1 -v SEEDED=1 -f "$wd/compare.awk" "$wd/fp.seed" "$wd/fp.k.$k" || weakened=1
    fi
  done
  while IFS= read -r f; do
    case "$f" in "$pre"*) ;; *) continue ;; esac
    name=${f##*/}
    case "$name" in eslint.config.* | vitest.config.* | vite.config.* | jest.config.* | vitest.workspace.*) continue ;; esac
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
    }
    END {
      for (d in v) if (v[d] > 1) printf "WEAKENED %s: more than one vite or vitest config; only one is read, so another can drop the coverage floor\n", d
      for (d in e) if (e[d] > 1) printf "WEAKENED %s: more than one eslint config; only one is read, so another can switch rules off\n", d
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
  for need in .claude/harness.json .claude/seeded-paths.txt .claude/gates.txt scripts/gate-ratchet.sh scripts/gate-ratchet.facts scripts/seeded-files.sh; do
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
  for core in .claude/gates.txt .claude/seeded-paths.txt scripts/gate-ratchet.sh scripts/gate-ratchet.facts scripts/seeded-files.sh; do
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
fp_harness_re='(^|/)([.]claude/(verify-harness|ci-gates|regen-harness)[.]sh|[.]claude/hooks/[^/]+|[.]claude/(comment-hygiene-patterns|registry-hosts|release-age-exclude|allowed-licences|licence-exceptions|change-size-exclude|review-checklist|review-checklist-stack|bundle-budget)[.]txt|[.]lefthook/commit-msg[.]sh|scripts/(check-[^/]+|test-budget[.]sh|scan-secrets[.]sh|record-review[.]sh|remove-harness[.]sh|py-env[.]py|generate-sbom[.]sh|eslint-effective[.]mjs|duplicate-tests-ts[.]mjs|duplicate_tests_py[.]py|export-openapi[.][a-z]+|gate-baseline[.]sh))$'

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
  awk -F'\t' 'NR == FNR { c[$0] = 1; next } !($2 in c) && $1 !~ /^(jscpd|npmrc|eslint|pkgjson|pnpmws|tsconfig|vitest|coveragerc|pyproject|pyright|hadolint|seedmf|testcount|allow)$/ { printf "WEAKENED %s: a guarded %s file the seeded manifest does not record\n", $2, $1 }' "$wd/fp.covered" "$wd/fp.rows" >> "$wd/fp.extra" || die "cannot compare the guarded files with the manifest"
  # Names are matched in lower case: a case-insensitive file system loads Lefthook-local.yml as lefthook-local.yml. Only an exact manifest path (in c) is accepted.
  awk 'NR == FNR { c[$0] = 1; next } { l = tolower($0) } !($0 in c) && (l ~ /(^|\/)lefthook[^\/]*[.](ya?ml|json|toml)$/ || l ~ /(^|\/)[.]lefthook/ || l ~ /(^|\/)[.]eslintrc/ || (l ~ /(^|\/)[.]claude\// && l !~ /(^|\/)[.]claude\/(rules|skills|commands)\// && $0 !~ /(^|\/)[.]claude\/(harness[.]json|dep-audit-allow[.]txt|test-count[.]txt)$/)) { printf "WEAKENED %s: a config or hook file the seeded manifest does not record, and it can override a gate\n", $0 }' "$wd/fp.covered" "$wd/fp.paths" >> "$wd/fp.extra" || die "cannot compare the harness folders with the manifest"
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
    echo "An adopted project: commit the adoption as its own commit after the existing history, or run: bash scripts/gate-ratchet.sh <commit before the adoption commit> (the configs that commit had are then the floor)."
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
  # The merge base has no harness, but the project's own configs there are the legacy ones: a kind the base had may not get weaker, a kind it lacked is held to the seeded floors (the same judgement a first push makes, with the merge base as the legacy commit).
  weakened=0
  : > "$wd/fp.legacy"; : > "$wd/fp.extra"
  cp "$wd/head.paths" "$wd/fp.paths"
  git -c core.quotepath=false ls-tree -r HEAD > "$wd/fp.tree" || die "cannot list the tracked files of HEAD"
  fp_b=$(git rev-parse "$mb^{commit}") || die "cannot resolve the merge base $mb"
  while IFS= read -r mpath; do
    [ -n "$mpath" ] || continue
    fp_cfg "${mpath%.claude/harness.json}"
  done < <(grep -E '(^|/)[.]claude/harness[.]json$' "$wd/head.paths" || true)
  if [ -s "$wd/fp.extra" ]; then LC_ALL=C sort -u "$wd/fp.extra"; weakened=1; fi
  if [ -s "$wd/fp.legacy" ]; then
    echo "NOTE first adoption: these configs existed at the merge base and are accepted at their old value, which is below the seeded floor; a human must read them (each line: the value the seeded floor holds, then the old value):"
    LC_ALL=C sort -u "$wd/fp.legacy"
  fi
  if [ "$weakened" -eq 1 ]; then
    echo "gate-ratchet: FAIL, an adopted config is weaker than the merge base had it, or below the seeded floor"
    echo "Fix: restore each WEAKENED setting above to its value at the merge base (or to the seeded floor for a config the merge base lacked), then push again."
    exit 1
  fi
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
    if [ "$kind" = baseline ] || [ "$kind" = seedmf ]; then continue; fi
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
  if [ "$kind" != guard ] && [ "$kind" != allow ] && [ "$kind" != patterns ] && [ "$kind" != baseline ] && [ "$kind" != seedmf ] && [ "$kind" != testcount ]; then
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
      case "$kind" in tsconfig | pyright) newfile=1; : > "$wd/base.f" ;; *) continue ;; esac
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
      testcount) printf 'WEAKENED %s: min_tests is lower than at the merge base (or unreadable); the test-count floor may only rise\n' "$path" ;;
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
