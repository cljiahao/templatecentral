#!/usr/bin/env bash
# CI merge gates for GitHub Actions and Azure Pipelines: ci-gates.sh <secrets|changelog|comments|duptests|exclusions|mutation|contract|importlinter|deadcode|deps|testbudget|ratchet|supplychain|workflows|envexample|dockerfile|workarounds|diffcover|licences|sbom|changesize|bundle|testcount|redonbase|smoke|list> [base-branch]
set -uo pipefail
gate=${1:-}
branch=${2:-}
# The base may be named main, origin/main, refs/heads/main or refs/remotes/origin/main; each means the remote-tracking branch origin/main, so the prefix is never doubled.
branch=${branch#refs/heads/}
branch=${branch#refs/remotes/}
branch=${branch#origin/}
base="origin/$branch"
# The git commands below read the full remote-tracking ref: a tag or a local branch named origin/<branch> must not stand in for the base. The scripts and diff-cover that receive $base get the short name.
bref="refs/remotes/$base"
# The canonical tool pins and diff-cover floor. The diffcover gate below is the only user of the two diff-cover values. check-shared-gates.sh reads these three lines (it never runs this file for them) when a project has no CI file, to refuse an edited copy of this file, and for jscpd a CI file that exists is read instead; the CI templates' jscpd pin must equal this one (scripts/seeded-shared-gates.test.sh checks it). This file is hash-guarded, so an edit here is drift.
DIFF_COVER_VERSION="11.0.3"
JSCPD_VERSION="5.4.3"
DIFF_COVER_FAIL_UNDER=80
# Exported so the value is a declared setting for tools that read it; no gate here runs jscpd.
export JSCPD_VERSION

error_line() {
  if [ -n "${TF_BUILD:-}" ]; then echo "##vso[task.logissue type=error]$1"; else echo "::error::$1"; fi
}
fail() {
  error_line "$1"
  exit 1
}
# fail_rc <rc> <setup-message> <finding-message>: gate scripts exit 1 for a finding and 2 for a setup error; both fail, with the text that fits.
fail_rc() {
  if [ "$1" -eq 2 ]; then fail "$2"; fi
  fail "$3"
}
# A gate script must be a regular file with content: a link can point anywhere and an empty script exits 0.
gate_script() {
  local grc=0
  [ ! -L "$1" ] || fail "$1 is a symlink; replace it with the file itself"
  [ -f "$1" ] || fail "$1 is missing"
  grep '[^[:space:]]' "$1" >/dev/null || grc=$?
  [ "$grc" -le 1 ] || fail "cannot read $1 (grep exit $grc)"
  [ "$grc" -eq 0 ] || fail "$1 holds no content"
}
# Matches a variable against grep options without a here-string (it needs a writable TMPDIR) or grep -q in a pipe (SIGPIPE under pipefail): 0 match, 1 none, a grep error fails the gate.
vgrep() {
  local text=$1 vrc=0
  shift
  printf '%s\n' "$text" | grep "$@" >/dev/null || vrc=$?
  [ "$vrc" -le 1 ] || { error_line "grep failed while matching a value (exit $vrc); this is a checker error, not a finding."; exit 2; }
  return "$vrc"
}
bypassed() {
  case " ${LABELS:-} " in *" $1 "*) echo "$1 label present — OK"; return 0 ;; esac
  return 1
}
# A gate runs only when .claude/gates.txt lists it; `list` prints the listed gates.
gate_listed() {
  local manifest line
  manifest="$(dirname "$0")/gates.txt"
  [ -f "$manifest" ] || fail "$manifest is missing — the gate manifest is the authority for which gates exist"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    if [ "${line%%|*}" = "$1" ]; then return 0; fi
  done < "$manifest"
  return 1
}
# Prints one anchored extended regex for the globs the project's own coverage config leaves out of measurement: the coverage exclude array of the vitest or vite config, or omit of pyproject.toml. Prints nothing when there is none.
coverage_excludes() {
  local f
  for f in vitest.config.ts vitest.config.mts vitest.config.js vitest.config.mjs vite.config.ts vite.config.mts vite.config.js vite.config.mjs pyproject.toml; do
    [ -f "$f" ] || continue
    awk -v toml="$([ "$f" = pyproject.toml ] && echo 1 || echo 0)" '
      function conv(g,   i, n, c, o, d) {
        n = length(g); o = ""; d = 0; i = 1
        while (i <= n) {
          c = substr(g, i, 1)
          if (substr(g, i, 3) == "**/") { o = o "(.*/)?"; i += 3; continue }
          if (substr(g, i, 2) == "**") { o = o ".*"; i += 2; continue }
          if (c == "*") o = o "[^/]*"
          else if (c == "?") o = o "[^/]"
          else if (c == "{") { o = o "("; d++ }
          else if (c == "}") { o = o ")"; d-- }
          else if (c == "," && d > 0) o = o "|"
          else if (c ~ /[.+()^$|\\[\]]/) o = o "\\" c
          else o = o c
          i++
        }
        return o
      }
      { T = T $0 "\n" }
      END {
        gsub(/\/\/[^\n]*/, "", T)
        if (toml) { if (!match(T, /\[tool\.coverage\.run\]/)) exit; T = substr(T, RSTART); if (!match(T, /omit[ \t]*=[ \t]*\[/)) exit }
        else { if (!match(T, /coverage[ \t\n]*:[ \t\n]*\{/)) exit; T = substr(T, RSTART); if (!match(T, /exclude[ \t\n]*:[ \t\n]*\[/)) exit }
        T = substr(T, RSTART + RLENGTH); e = index(T, "]"); T = substr(T, 1, e - 1)
        while (match(T, /"[^"]*"|\047[^\047]*\047/)) {
          g = substr(T, RSTART + 1, RLENGTH - 2); T = substr(T, RSTART + RLENGTH)
          printf "%s\n", conv(g)
        }
      }' "$f"
  done | paste -sd '|' - | sed 's/^\(.\)/^(\1/; s/\(.\)$/\1)$/'
}
pr_only() {
  [ -n "$branch" ] || { echo "$gate: not a pull request — skipped"; exit 0; }
  git rev-parse --verify -q "$bref^{commit}" >/dev/null || fail "$base not found — check out with full history (fetch-depth 0)"
}
# list_renames <file>: the renames of this change, found by git's rename detection, as NUL records written to <file>.
list_renames() { git diff -M -z --name-status --diff-filter=R "$bref"...HEAD > "$1"; }
# file_diff <renames file> <moved-in list> <path>: the -U0 diff of one file against the base. A renamed file is diffed against its old path, so only the lines it changes read as added; one in the moved-in list (moved_in of scripts/lib.sh) reads as wholly added.
file_diff() {
  local a b old=""
  while IFS= read -r -d '' _ && IFS= read -r -d '' a && IFS= read -r -d '' b; do
    if [ "$b" = "$3" ]; then old=$a; break; fi
  done < "$1"
  case $'\n'"$2"$'\n' in *$'\n'"$3"$'\n'*) old="" ;; esac
  git --literal-pathspecs diff -M -U0 --no-color --no-ext-diff --no-textconv --text "$bref"...HEAD -- ${old:+"$old"} "$3"
}

case "$gate" in
  secrets|changelog|comments|duptests|exclusions|mutation|contract|importlinter|deadcode|deps|testbudget|ratchet|supplychain|workflows|envexample|dockerfile|workarounds|diffcover|licences|sbom|changesize|bundle|testcount|redonbase|smoke)
    gate_listed "$gate" || fail "gate '$gate' is not listed in .claude/gates.txt"
    ;;
  list)
    manifest="$(dirname "$0")/gates.txt"
    [ -f "$manifest" ] || fail "$manifest is missing — the gate manifest is the authority for which gates exist"
    # Only gates this script runs: harness and docs are run by their own scripts (their CI field names those, not ci-gates.sh).
    listed=$(grep -vE '^[[:space:]]*(#|$)' "$manifest" | awk -F'|' '$3 == "ci-gates.sh " $1 { print $1 }')
    [ -n "$listed" ] || fail "$manifest lists no gate this script runs"
    printf '%s\n' "$listed"
    exit 0
    ;;
esac
# app_code_re: the one definition of where a project's application code lives, used by every gate that asks "did app code change" (changelog, diffcover). Closed lists. TypeScript (no pyproject.toml): src, app, pages, components, lib and Next's root entry files. Python: src, app, the layer folders, and the usual root modules of a flat app. Code kept anywhere else is not app code to these gates.
app_code_re() {
  if [ -f pyproject.toml ]; then
    printf '%s' '^(src|app|api|logic|models|core|utils|constants|routers|services|schemas)/|^(main|app|server|config|database|dependencies|models|schemas|routes)[.]py$'
  else
    printf '%s' '^(src|app|pages|components|lib)/|^(middleware|proxy|instrumentation)[.](ts|js)$'
  fi
}

case "$gate" in
  secrets)
    # Bump version and SHA256 together, from the release's gitleaks_<version>_checksums.txt
    GITLEAKS_VERSION="8.30.1"
    GITLEAKS_SHA256="551f6fc83ea457d62a0d98237cbad105af8d557003051f41f3e7ca7b3f2470eb"
    if ! command -v gitleaks >/dev/null 2>&1; then
      tmp=$(mktemp -d "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/gitleaks.XXXXXX")
      # TC_TOOL_CACHE (a folder a CI cache step restores) only holds the download: the checksum below is checked on every run, so a stale or tampered cached file is downloaded again, never run.
      gl_tgz="$tmp/gitleaks.tar.gz"
      if [ -n "${TC_TOOL_CACHE:-}" ] && mkdir -p "$TC_TOOL_CACHE" 2>/dev/null; then gl_tgz="$TC_TOOL_CACHE/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz"; fi
      if ! { [ -f "$gl_tgz" ] && echo "${GITLEAKS_SHA256}  $gl_tgz" | sha256sum -c - >/dev/null 2>&1; }; then
        rm -f "$gl_tgz"
        curl -fsSL -o "$gl_tgz" "https://github.com/gitleaks/gitleaks/releases/download/v${GITLEAKS_VERSION}/gitleaks_${GITLEAKS_VERSION}_linux_x64.tar.gz" || fail "gitleaks download failed"
      fi
      echo "${GITLEAKS_SHA256}  $gl_tgz" | sha256sum -c - || fail "gitleaks checksum mismatch"
      tar -xzf "$gl_tgz" -C "$tmp" gitleaks || fail "gitleaks install failed"
      # No sudo: works on hosted and self-hosted Linux x64 agents
      PATH="$tmp:$PATH"
    fi
    gate_script scripts/scan-secrets.sh
    if [ -n "$branch" ]; then
      ss_rc=0; bash scripts/scan-secrets.sh git --log-opts="$bref..HEAD" || ss_rc=$?
      [ "$ss_rc" -eq 0 ] || fail_rc "$ss_rc" "the secret scan could not run (message above). Fix: make gitleaks available and the repository readable, then rerun." "possible secrets in this PR's commits (file, line and rule above). Remove the value, rotate it if it was ever pushed, and read it from the environment."
    else
      ss_rc=0; bash scripts/scan-secrets.sh git || ss_rc=$?
      [ "$ss_rc" -eq 0 ] || fail_rc "$ss_rc" "the secret scan could not run (message above). Fix: make gitleaks available and the repository readable, then rerun." "possible secrets in history (file, line and rule above). Remove the value, rotate it, and read it from the environment."
    fi
    ;;
  changelog)
    pr_only
    # Defends against: an app code change (app_code_re) merged with no changelog entry. Accepted evidence, and nothing else: (a) a changelog.d/ fragment added or modified that holds a non-blank line; (b) CHANGELOG.md modified by more than whitespace (a project that kept its own file when adopting). A deleted file never counts. A fragment is a regular file directly under changelog.d/ named <slug>.<added|changed|removed|fixed|security>.md (allow-list); a nested path such as changelog.d/sub/n.md or a name without the category such as n.md is refused. A git error on the CHANGELOG.md compare (exit 2 or more) fails the gate, never counts as a change. Does not catch: a meaningless entry, or one about a different change; a CHANGELOG.md edit that adds only whitespace-different prose (treated as unchanged).
    changed=$(git diff -z --name-only "$bref"...HEAD | tr '\0' '\n') || fail "cannot diff against $base"
    if vgrep "$changed" -E "$(app_code_re)"; then
      cl_ok=0
      added=$(git diff --name-only --diff-filter=AM -z "$bref"...HEAD -- changelog.d | tr '\0' '\n') || fail "cannot diff against $base"
      while IFS= read -r f; do
        case "$f" in changelog.d/*) ;; *) continue ;; esac
        case "${f#changelog.d/}" in */*) continue ;; esac
        # Allow-list of the file name, the one changelog.d/README.md of templateCentral documents: <slug>.<added|changed|removed|fixed|security>.md, the slug of lower-case letters, digits and '-' starting with a letter or digit. Any other character (a newline included) is refused.
        fn=${f#changelog.d/}
        case "$fn" in *[!a-z0-9.-]* | [!a-z0-9]*) continue ;; esac
        case "$fn" in *.added.md | *.changed.md | *.removed.md | *.fixed.md | *.security.md) ;; *) continue ;; esac
        fslug=${fn%.*.md}
        case "$fslug" in '' | *.*) continue ;; esac
        [ "$f" != changelog.d/README.md ] || continue
        [ -f "$f" ] && [ ! -L "$f" ] || continue
        grep '[^[:space:]]' "$f" >/dev/null && { cl_ok=1; break; }
      done <<EOF
$added
EOF
      if [ "$cl_ok" -eq 0 ] && vgrep "$(git diff --name-only --diff-filter=AM "$bref"...HEAD -- CHANGELOG.md)" -x 'CHANGELOG.md'; then
        wrc=0
        git diff -w --ignore-blank-lines --quiet "$bref"...HEAD -- CHANGELOG.md || wrc=$?
        [ "$wrc" -le 1 ] || fail "cannot compare CHANGELOG.md against $base (git exit $wrc)"
        [ "$wrc" -eq 0 ] || cl_ok=1
      fi
      if [ "$cl_ok" -eq 0 ]; then
        bypassed skip-changelog && exit 0
        fail "app code changed but no changelog entry was added. Add a non-empty changelog.d/<slug>.<added|changed|removed|fixed|security>.md fragment or edit CHANGELOG.md, or apply the 'skip-changelog' label."
      fi
    fi
    ;;
  comments)
    pr_only
    # cerr <message>: a tool or checker error, never a finding: exit 2.
    cerr() { error_line "$1; this is a checker error, not a finding."; exit 2; }
    # cgrep <grep args>: grep whose only outcomes are match (0) and no match (1); any other exit stops the gate with exit 2.
    cgrep() {
      local crc=0
      grep "$@" || crc=$?
      [ "$crc" -le 1 ] || cerr "grep failed while reading the diff (exit $crc)"
    }
    (gate_script scripts/check-comments.sh) || cerr "scripts/check-comments.sh is missing, empty, a symlink or unreadable"
    patterns=".claude/comment-hygiene-patterns.txt"
    [ -f "$patterns" ] || fail "comment-hygiene pattern list missing ($patterns)"
    wd=$(mktemp -d "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/comments.XXXXXX") || cerr "cannot create a temporary folder"
    trap 'rm -rf "$wd"' EXIT
    strict_patterns="$wd/strict"
    head -n 10 "$patterns" > "$strict_patterns" || cerr "cannot read $patterns"
    nl=$(printf '\nx'); nl=${nl%x}
    flagged=""
    # The paths the narration check reads; prints those of the list on stdin.
    code_paths() { local p; while IFS= read -r p; do case "$p" in *.ts|*.tsx|*.js|*.jsx|*.mjs|*.cjs|*.py) printf '%s\n' "$p" ;; esac; done; }
    git diff -z --name-only "$bref"...HEAD > "$wd/names" || cerr "git diff --name-only failed"
    list_renames "$wd/renames" || cerr "git diff --name-status failed"
    (gate_script scripts/lib.sh) || cerr "scripts/lib.sh is missing, empty, a symlink or unreadable"
    . scripts/lib.sh
    moved=$(moved_in code_paths "$bref"...HEAD) || cerr "cannot list the files moved in"
    while IFS= read -r -d '' f; do
      [ -n "$(printf '%s\n' "$f" | code_paths)" ] || continue
      [ -f "$f" ] || continue
      file_diff "$wd/renames" "$moved" "$f" > "$wd/d1" || cerr "git diff failed for $f"
      cgrep '^+' "$wd/d1" > "$wd/d2"
      cgrep -vE '^\+\+\+' "$wd/d2" > "$wd/d3"
      sed 's/^+//' "$wd/d3" > "$wd/d4" || cerr "sed failed while reading the diff"
      cgrep -E '^[[:space:]]*(#|//|\*|"""|/\*\*?)' "$wd/d4" > "$wd/d5"
      sed -E 's@^[[:space:]]*(#|//|\*|"""|/\*\*?)[[:space:]]?@@' "$wd/d5" > "$wd/d6" || cerr "sed failed while reading the diff"
      while IFS= read -r stripped; do
        if [ -n "$stripped" ] && vgrep "$stripped" -E -f "$strict_patterns"; then
          flagged="$flagged$nl  - $f: $stripped"
        fi
      done < "$wd/d6"
    done < "$wd/names"
    narration_rc=0
    if [ -n "$flagged" ] && ! bypassed skip-comment-check; then
      printf '%s\n' "$flagged"
      error_line "Change-narration comments found (listed above). State WHAT the code does now, or apply the 'skip-comment-check' label."
      narration_rc=1
    fi
    # The comment-shape check runs even when the label skipped the narration check, and after a narration finding so one run lists both.
    shape_rc=0
    bash scripts/check-comments.sh "$bref" || shape_rc=$?
    if [ "$shape_rc" -ge 2 ]; then
      error_line "scripts/check-comments.sh hit a checker error (exit $shape_rc, output above); this is not a finding. Fix the checker or its inputs."
      exit 2
    fi
    [ "$shape_rc" -eq 0 ] && [ "$narration_rc" -eq 0 ] && exit 0
    [ "$shape_rc" -eq 0 ] || error_line "a comment this change adds breaks the comment rules (output above). Delete the comment or shorten it to one reason; never add a disable."
    exit 1
    ;;
  ratchet)
    pr_only
    # A PR may not weaken gate config versus its merge base; the merge-base copy of the checker runs, so a PR cannot rewrite the script that judges it.
    runner=scripts/gate-ratchet.sh
    # fail2: the same error line as fail, then exit 2: a git failure is a checker error, not a finding.
    fail2() { (fail "$1"); exit 2; }
    # base_has <path>: 0 the merge base holds the path, 1 it truly lacks it (a valid base, no entry), 2 git failed (bad base, unreadable object). Only 0 and 1 are answers.
    base_has() {
      local lt
      git rev-parse --verify -q "$mbase^{commit}" >/dev/null 2>&1 || return 2
      lt=$(git ls-tree "$mbase" -- "$1" 2>/dev/null) || return 2
      [ -n "$lt" ]
    }
    mbase=$(git merge-base "$bref" HEAD) || fail2 "no merge base with $base — check out with full history (fetch-depth 0)"
    runner_dir=$(mktemp -d "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/gate-ratchet.XXXXXX") || fail2 "cannot create a temporary folder"
    runner_tmp="$runner_dir/gate-ratchet.sh"
    if git show "$mbase:scripts/gate-ratchet.sh" > "$runner_tmp" 2>/dev/null; then
      git show "$mbase:scripts/lib.sh" > "$runner_dir/lib.sh" 2>/dev/null || { rm -rf "$runner_dir"; fail2 "the merge base has scripts/gate-ratchet.sh but no scripts/lib.sh, so its checker cannot run; restore scripts/lib.sh at the base"; }
      runner=$runner_tmp
    else
      rm -rf "$runner_dir"
      hrc=0; base_has .claude/gates.txt || hrc=$?
      [ "$hrc" -ne 2 ] || fail2 "cannot read the merge base $mbase (git failed), so the ratchet cannot tell whether it holds the gate list"
      if [ "$hrc" -eq 0 ]; then fail "the merge base has .claude/gates.txt but no scripts/gate-ratchet.sh, so the checker in this change would judge itself; restore scripts/gate-ratchet.sh at the base"; fi
      [ -f "$runner" ] || fail "scripts/gate-ratchet.sh is missing"
    fi
    findings=$(GATE_RATCHET_REEXEC=1 bash "$runner" "$base" 2>&1)
    rc=$?
    guarded_list=$(bash "$runner" --list-guarded "$mbase"); list_rc=$?
    rm -rf "$runner_dir"
    [ "$list_rc" -ne 2 ] || fail2 "gate-ratchet.sh --list-guarded $mbase hit a checker error (exit 2, output above), so the files that enforce the gates are unknown; fix the checker."
    base_harness=0
    if [ "$list_rc" -eq 3 ] && [ -z "$guarded_list" ]; then
      for hp in .claude/harness.json scripts/gate-ratchet.sh; do
        hrc=0; base_has "$hp" || hrc=$?
        [ "$hrc" -ne 2 ] || fail2 "cannot read the merge base $mbase (git failed), so the ratchet cannot tell whether it holds a harness"
        [ "$hrc" -ne 0 ] || base_harness=1
      done
    fi
    if [ "$base_harness" -eq 1 ]; then
      fail "gate-ratchet.sh --list-guarded $mbase reported no harness, but the merge base holds one, so the files that enforce the gates are unknown; fix the checker."
    elif [ "$list_rc" -eq 3 ] && [ -z "$guarded_list" ]; then
      echo "NOTE: the merge base $mbase has no harness and no guarded files (an adoption base), so there is nothing to ratchet against; later changes are judged against the harness this change adds."
      guarded_list=""
    elif [ "$list_rc" -ne 0 ] || [ -z "$guarded_list" ]; then
      fail "gate-ratchet.sh --list-guarded $mbase failed or listed nothing (output above), so the files that enforce the gates are unknown; fix the checker."
    elif short_rc=0; printf '%s\n' "$guarded_list" | awk -F'\t' 'NF < 3 { bad = 1 } END { exit !bad }' || short_rc=$?; [ "$short_rc" -le 1 ] || fail2 "awk failed while reading the --list-guarded output (exit $short_rc)"; [ "$short_rc" -eq 0 ]; then
      fail "gate-ratchet.sh --list-guarded $mbase listed a row with fewer than three fields (a runner older than the enforced column), so the files that enforce the gates are unknown; fix the checker."
    fi
    enforced=$(printf '%s\n' "$guarded_list" | awk -F'\t' '$3 == 1 { print $2 }') || fail2 "awk failed while reading the --list-guarded output"
    printf '%s\n' "$findings"
    [ "$rc" -lt 2 ] || fail2 "gate-ratchet.sh hit a checker error (exit $rc, output above); this is not a finding. Fix the checker or the checkout."
    if [ "$rc" -ne 0 ]; then
      enforced_e=$(printf '%s\n' "$enforced" | sed 's/^/E /') || fail2 "sed failed while reading the enforced file list"
      hit_rc=0
      printf '%s\n%s\n' "$enforced_e" "$findings" | awk '/^E / { E[substr($0, 3)] = 1; next } /^(WEAKENED|UNREADABLE) / { p = $0; sub(/^[A-Z]+ /, "", p); for (e in E) if (p == e ":" || substr(p, 1, length(e) + 2) == e ": ") hit = 1 } END { exit !hit }' || hit_rc=$?
      [ "$hit_rc" -le 1 ] || fail2 "awk failed while matching findings against the enforced files (exit $hit_rc)"
      if [ "$hit_rc" -eq 0 ]; then
        fail "the allow-gate-change label cannot waive a change to the files that enforce the gates (listed above); it needs the owner review that branch protection requires."
      fi
      if [ "$rc" -ne 1 ] || vgrep "$findings" '^UNREADABLE '; then
        fail "the allow-gate-change label cannot waive an unreadable config or a checker failure (output above); fix the cause."
      fi
      if bypassed allow-gate-change; then echo "gate-ratchet: the allow-gate-change label waived every finding printed above"; exit 0; fi
      fail "a gate is weaker than at the base branch, or its config is unreadable (output above). Restore it, or have a maintainer apply the 'allow-gate-change' label after review."
    fi
    ;;
  testbudget)
    # ADR-0001: test code may not outgrow source code; the limit lives in scripts/test-budget.sh. On a pull request the change is measured against its target branch.
    gate_script scripts/test-budget.sh
    bash scripts/gate-baselined.sh test-budget -- bash scripts/test-budget.sh ${branch:+--base "$base"} || fail "test budget exceeded or unreadable (output above). Consolidate duplicate tests with the test-consolidate skill."
    ;;
  deps)
    # pip-audit release run through pipx; bump deliberately, it decides what fails the build
    PIP_AUDIT_VERSION="2.10.1"
    # An allowlist entry may not silence an advisory for longer than this many days
    MAX_EXPIRY_DAYS=90
    allow=".claude/dep-audit-allow.txt"
    tmp=$(mktemp -d "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/deps.XXXXXX")
    # fail() exits, so the trap covers every failure path; it also puts back a pnpm-workspace.yaml that an adoption run rewrote when the run did not finish.
    ws_restore=""
    # pa_pids holds the pip-audit jobs started below; an early exit stops them and their children before the work folder goes, so none writes into a deleted folder.
    pa_pids=()
    pa_stop() {
      local pid
      for pid in ${pa_pids[@]+"${pa_pids[@]}"}; do
        pkill -P "$pid" 2> /dev/null
        kill "$pid" 2> /dev/null
      done
    }
    trap 'if [ -n "$ws_restore" ]; then cp "$tmp/ws.orig" pnpm-workspace.yaml; fi; pa_stop; rm -rf "$tmp"' EXIT
    # Adoption baseline: only `harness-refresh.sh --gate-baseline` sets TC_DEPS_ADOPT . It records the advisories already in the lockfile as expiring allow-list entries, so the first push of an adopted project passes while a new advisory still fails. It never runs in CI.
    adopt=0
    if [ -n "${TC_DEPS_ADOPT:-}" ]; then
      [ "$TC_DEPS_ADOPT" = 1 ] || fail "TC_DEPS_ADOPT must be 1 when set"
      adopt=1
      [ -z "${CI:-}${TF_BUILD:-}${GITHUB_ACTIONS:-}" ] || fail "TC_DEPS_ADOPT records the adoption baseline and never runs in CI"
    fi
    adopt_id_re='^(GHSA-[A-Za-z0-9-]+|CVE-[0-9]{4}-[0-9]+|PYSEC-[0-9]{4}-[0-9]+)$'
    : > "$tmp/migrated"
    : > "$tmp/recorded"
    need() { command -v "$1" >/dev/null 2>&1 || fail "$1 not found — install it before the deps gate"; }
    # pnpm's own suppression settings would bypass the expiring allowlist, so they are rejected; unparsed formats fail closed.
    for f in package.json5 package.yaml; do
      [ ! -f "$f" ] || fail "unsupported pnpm manifest format: $f — use package.json"
    done
    if [ -f package.json ]; then
      need node
      rc=0
      node -e '
        let pkg;
        try { pkg = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8").replace(/^\uFEFF/, "")); } catch (e) { process.exit(2); }
        const walk = (v) => v !== null && typeof v === "object" &&
          Object.entries(v).some(([k, x]) => k === "ignoreGhsas" || k === "ignoreCves" || walk(x));
        const pnpm = pkg && typeof pkg === "object" ? pkg.pnpm : undefined;
        const native = pnpm !== null && typeof pnpm === "object" && ("audit" in pnpm || "auditConfig" in pnpm);
        process.exit(native || walk(pkg) ? 1 : 0);
      ' package.json || rc=$?
      [ "$rc" -ne 2 ] || fail "package.json is not valid JSON — the deps gate cannot check it for advisory suppressions"
      [ "$rc" -eq 0 ] || fail "advisory suppressions belong in $allow, not package.json"
    fi
    # Adoption: move a pnpm-workspace.yaml `auditConfig` block that holds only ignoreGhsas/ignoreCves id lists into the allow-list (written below with an expiry); any other shape stays a refusal.
    if [ "$adopt" -eq 1 ] && [ -f pnpm-workspace.yaml ]; then
      cp pnpm-workspace.yaml "$tmp/ws.orig"
      rc=0
      : > "$tmp/ws.new"
      LC_ALL=C awk -v sq="'" -v ids="$tmp/migrated" -v out="$tmp/ws.new" -v re="$adopt_id_re" '
        /^auditConfig[[:space:]]*:[[:space:]]*(#.*)?$/ { inb = 1; found = 1; next }
        inb && /^[^[:space:]#]/ { inb = 0 }
        inb {
          line = $0; sub(/[[:space:]]+#.*$/, "", line)
          if (line ~ /^[[:space:]]*$/) next
          if (line ~ /^[[:space:]]+(ignoreGhsas|ignoreCves)[[:space:]]*:[[:space:]]*$/) next
          if (line ~ /^[[:space:]]*-[[:space:]]+[^[:space:]]+[[:space:]]*$/) {
            id = line; sub(/^[[:space:]]*-[[:space:]]+/, "", id); sub(/[[:space:]]+$/, "", id); gsub("^[\"" sq "]|[\"" sq "]$", "", id)
            if (toupper(id) ~ re) { print toupper(id) > ids; next }
          }
          bad = 1; next
        }
        { print > out }
        END { if (bad) exit 2; exit found ? 0 : 1 }
      ' pnpm-workspace.yaml || rc=$?
      if [ "$rc" -eq 2 ]; then fail "pnpm-workspace.yaml auditConfig holds more than ignoreGhsas/ignoreCves id lists; move its entries into $allow by hand (id, expiry date, reason)"; fi
      [ "$rc" -le 1 ] || fail "cannot read pnpm-workspace.yaml (awk exit $rc)"
      if [ "$rc" -eq 0 ]; then
        cp "$tmp/ws.new" pnpm-workspace.yaml || fail "cannot rewrite pnpm-workspace.yaml"
        ws_restore=1
      fi
    fi
    # An optionally quoted key: audit, "audit" or 'audit'
    q="[\"']"
    for f in pnpm-workspace.yaml .npmrc; do
      [ -f "$f" ] || continue
      # Flow style (audit: { ignore: [...] }) and block style are both caught; any `ignore` under an audit key fails closed.
      if grep -qE "auditConfig|ignoreGhsas|ignoreCves|(^|[^[:alnum:]_.-])${q}?audit${q}?[[:space:]]*:[[:space:]]*\\{" "$f" \
        || awk -v q="$q" '$0 ~ "^" q "?audit" q "?[[:space:]]*:" { inblock = 1; if ($0 ~ /ignore/) found = 1; next } /^[^[:space:]#]/ { inblock = 0 } inblock && /ignore/ { found = 1 } END { exit !found }' "$f"; then
        fail "advisory suppressions belong in $allow, not $f"
      fi
    done
    # Allowlist lines: <ADVISORY-ID> <YYYY-MM-DD expiry> <reason>. An entry stops suppressing on its expiry date.
    today=$(date -u +%Y-%m-%d)
    latest=$(date -u -d "+$MAX_EXPIRY_DAYS days" +%Y-%m-%d 2>/dev/null || date -u -v"+${MAX_EXPIRY_DAYS}d" +%Y-%m-%d) || fail "cannot compute the expiry horizon"
    : > "$tmp/allowed"
    if [ -f "$allow" ]; then
      while IFS= read -r line || [ -n "$line" ]; do
        line=${line#"${line%%[![:space:]]*}"}
        line=${line%"${line##*[![:space:]]}"}
        case "$line" in ''|'#'*) continue ;; esac
        if ! vgrep "$line" -iE '^(GHSA-[A-Za-z0-9-]+|CVE-[0-9]{4}-[0-9]+|PYSEC-[0-9]{4}-[0-9]+)[[:space:]]+[0-9]{4}-[0-9]{2}-[0-9]{2}[[:space:]]+[^[:space:]]'; then
          echo "malformed allowlist line: $line" >&2
          fail "$allow has a malformed line. Format: <GHSA|CVE|PYSEC id> <YYYY-MM-DD expiry> <reason>"
        fi
        id=${line%%[[:space:]]*}
        expiry=${line#"$id"}
        expiry=${expiry#"${expiry%%[![:space:]]*}"}
        expiry=${expiry%%[[:space:]]*}
        y=${expiry%%-*}; md=${expiry#*-}; m=$((10#${md%%-*})); d=$((10#${md#*-}))
        case $m in 1|3|5|7|8|10|12) dim=31 ;; 4|6|9|11) dim=30 ;; 2) dim=28
          if [ $((10#$y % 4)) -eq 0 ] && { [ $((10#$y % 100)) -ne 0 ] || [ $((10#$y % 400)) -eq 0 ]; }; then dim=29; fi ;; *) dim=0 ;; esac
        if [ "$d" -lt 1 ] || [ "$d" -gt "$dim" ]; then
          echo "malformed allowlist line (not a calendar date): $line" >&2
          fail "$allow has an invalid expiry date: $expiry"
        fi
        if [[ ! "$today" < "$expiry" ]]; then
          echo "expired allowlist entry: $id (expired $expiry)" >&2
          fail "$allow entry for $id expired on $expiry. Fix the dependency or renew the entry with a new date and reason."
        fi
        if [[ "$expiry" > "$latest" ]]; then
          echo "allowlist entry too far out: $id ($expiry)" >&2
          fail "$allow entry for $id has an expiry more than $MAX_EXPIRY_DAYS days out ($expiry). Use a date on or before $latest."
        fi
        printf '%s\n' "$id" | tr '[:lower:]' '[:upper:]' >> "$tmp/allowed"
      done < "$allow"
    fi
    # One line per finding: <package>|<severity>|<ids>, or !<package>: not audited
    : > "$tmp/found"
    : > "$tmp/seen"
    cat > "$tmp/pa.py" <<'PY'
import json, re, sys
try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        report = json.load(fh)
except (OSError, ValueError):
    sys.exit(3)
deps = report.get("dependencies") if isinstance(report, dict) else None
if not isinstance(deps, list):
    sys.exit(3)
if not deps:
    sys.exit(4)
for dep in deps:
    name = str(dep.get("name"))
    if dep.get("skip_reason"):
        print("!" + name + ": not audited (" + re.sub(r"\s+", " ", str(dep.get("skip_reason"))).strip() + ")")
    for vuln in dep.get("vulns") or []:
        ids = [vuln.get("id")] + list(vuln.get("aliases") or [])
        print(name + "|n/a|" + (" ".join(i for i in ids if i) or "unnamed"))
PY
    # One pip-audit run: $1 requirements file, $2 label for messages, $3 private work folder, remaining arguments are extra pip-audit flags. Each run keeps its own files, so several run at the same time; the findings are collected from the folders after every run has ended.
    py_audit() {
      local file=$1 label=$2 w=$3 rc arc
      shift 3
      mkdir -p "$w" || fail "cannot create a work folder for the audit ($label)"
      # pip-audit reports no severity, so every known vulnerability counts.
      # Exit 0 is clean and 1 is "found something"; any other code is an error, and a 1 that names nothing is no report.
      pipx run "pip-audit==${PIP_AUDIT_VERSION}" -r "$file" "$@" --format json --progress-spinner off > "$w/report.json" 2> "$w/err.txt"
      arc=$?
      python3 -I "$tmp/pa.py" "$w/report.json" > "$w/run.txt"; rc=$?
      [ "$rc" -ne 4 ] || fail "dependency audit covered no packages ($label): the lockfile or requirements file lists nothing to audit, or pip-audit skipped every entry. Fix: check that $file lists the pinned dependencies, then run again."
      [ "$rc" -eq 0 ] || { cat "$w/err.txt" >&2; fail "dependency audit returned no report (pip-audit, $label). Fix: the error is printed above; fix it, then run again."; }
      { [ "$arc" -le 1 ] && { [ "$arc" -eq 0 ] || [ -s "$w/run.txt" ]; }; } || { cat "$w/err.txt" >&2; fail "dependency audit failed with exit $arc and no advisory in its report (pip-audit, $label). Fix: the error is printed above; fix it, then run again."; }
    }
    # The pip-audit runs of one gate run go out together: each waits on the package index, so the wall time is the slowest run, not their sum. A run that fails fails the gate, and the findings of all runs are read afterwards, as before.
    pa_n=0
    py_audit_bg() {
      pa_n=$((pa_n + 1))
      ( py_audit "$1" "$2" "$tmp/pa.$pa_n" "${@:3}" ) &
      pa_pids+=("$!")
    }
    py_audit_wait() {
      local pid bad=0
      for pid in ${pa_pids[@]+"${pa_pids[@]}"}; do wait "$pid" || bad=1; done
      [ "$bad" -eq 0 ] || exit 1
      for f in "$tmp"/pa.*/run.txt; do
        [ -f "$f" ] || continue
        cat "$f" >> "$tmp/found"
      done
    }
    reqs=()
    for f in requirements*.txt; do if [ -f "$f" ]; then reqs+=("$f"); fi; done
    audited=0
    if [ -f pnpm-lock.yaml ]; then
      audited=1
      need pnpm
      # Production and dev dependencies, every severity. Exits non-zero when it finds anything; the report decides
      pnpm audit --json > "$tmp/report.json" 2> "$tmp/err.txt"
      arc=$?
      node - "$tmp/report.json" > "$tmp/run.txt" <<'JS'
const fs = require("fs");
let report;
try { report = JSON.parse(fs.readFileSync(process.argv[2], "utf8")); } catch { process.exit(3); }
if (!report || typeof report.advisories !== "object" || report.advisories === null) process.exit(3);
if ("error" in report || "errors" in report) process.exit(5);
const meta = report.metadata || {};
const total = Number.isFinite(meta.totalDependencies) ? meta.totalDependencies
  : ["dependencies", "devDependencies", "optionalDependencies"].reduce((n, k) => n + (Number.isFinite(meta[k]) ? meta[k] : 0), 0);
if (!(total > 0)) process.exit(4);
for (const a of Object.values(report.advisories)) {
  const ids = [a.github_advisory_id, ...(Array.isArray(a.cves) ? a.cves : [])].filter(Boolean);
  console.log((a.module_name || "unknown") + "|" + a.severity + "|" + (ids.length ? ids : ["advisory-" + a.id]).join(" "));
}
JS
      rc=$?
      [ "$rc" -ne 5 ] || { cat "$tmp/err.txt" >&2; fail "dependency audit reported an error (pnpm audit). Fix: the error is printed above; fix it, then run again."; }
      [ "$rc" -ne 4 ] || fail "dependency audit covered no packages (pnpm audit): the lockfile lists no dependencies, or the audit could not read it. Fix: run pnpm install so pnpm-lock.yaml lists the packages, then run again."
      [ "$rc" -eq 0 ] || { cat "$tmp/err.txt" >&2; fail "dependency audit returned no report (pnpm audit). Fix: the error is printed above; fix it, then run again."; }
      # Exit 0 is clean and 1 is "found something"; any other code is an error, and a 1 that names nothing is no report.
      { [ "$arc" -le 1 ] && { [ "$arc" -eq 0 ] || [ -s "$tmp/run.txt" ]; }; } || { cat "$tmp/err.txt" >&2; fail "dependency audit failed with exit $arc and no advisory in its report (pnpm audit). Fix: the error is printed above; fix it, then run again."; }
      cat "$tmp/run.txt" >> "$tmp/found"
    fi
    uvlock=0
    if [ -f uv.lock ]; then
      uvlock=1
      # uv.lock is passed over for requirements.txt only when it is empty (0 bytes), or whole and dependency-free: it ends with a newline, has the version and requires-python header lines, no package besides the project itself and no dependency list, and holds the project package whenever pyproject.toml has a [project] table. Anything else, a cut or garbled lock included, goes to uv export. awk exit 1 is the only "no dependency" answer. Does not catch: a lock cut exactly after the project package's source line.
      if [ -f requirements.txt ]; then
        lock_rc=0
        if [ -s uv.lock ]; then
          proj=0
          if [ -f pyproject.toml ] && grep -qE '^[[:space:]]*\[[[:space:]]*project[[:space:]]*[].]' pyproject.toml; then proj=1; fi
          [ -z "$(tail -c 1 uv.lock)" ] || proj='cut'
          awk -v proj="$proj" '{ sub(/\r$/, "") }
            /^version = [0-9]+$/ { header = 1 }
            /^requires-python = "/ { python = 1 }
            /^(dependencies = \[$|requires-dist = \[.*name|\[package[.](optional-dependencies|dev-dependencies)\])/ { other = 1 }
            /^\[\[/ { if ($0 == "[[package]]") pkgs++; else other = 1 }
            /^source = / { if ($0 ~ /^source = [{] (virtual|editable) = "[.]" [}]$/) own++; else other = 1 }
            END { exit (proj != "cut" && header && python && !other && pkgs == own && (own || proj == "0")) ? 1 : 0 }' uv.lock || lock_rc=$?
        else
          lock_rc=1
        fi
        if [ "$lock_rc" -eq 1 ]; then
          uvlock=0
          echo "deps: uv.lock lists no dependency; auditing requirements.txt instead"
        fi
      fi
    fi
    if [ "$uvlock" -eq 1 ] || [ "${#reqs[@]}" -gt 0 ]; then
      audited=1
      need pipx
      # Several runs start together, so pipx must have built its pip-audit environment before they do; a cold start of two runs at once would write the same cache folder. A failure here is ignored: the runs below fail on their own.
      if [ "$(( ${#reqs[@]} + uvlock ))" -gt 1 ]; then
        pipx run "pip-audit==${PIP_AUDIT_VERSION}" --version > /dev/null 2>&1 < /dev/null || true
      fi
      if [ "$uvlock" -eq 1 ]; then
        need uv
        # --no-emit-project: a packaged project exports itself as "-e .", which pip-audit can only skip.
        uv export --frozen --no-emit-project --no-emit-workspace --quiet --format requirements-txt -o "$tmp/req.txt" 2> "$tmp/err.txt" || { cat "$tmp/err.txt" >&2; fail "dependency audit returned no report (uv export). Fix: the error is printed above; fix it, then run again."; }
        # The export is hash-pinned, so pip-audit has nothing to resolve or build.
        py_audit_bg "$tmp/req.txt" uv.lock --no-deps --disable-pip
      fi
      n=0
      for f in ${reqs[@]+"${reqs[@]}"}; do
        src=$f
        # `-r other.txt` of a requirements file this gate audits on its own is dropped from the copy audited here: a hashed include next to unhashed pins makes pip-audit refuse the whole file (--require-hashes). An include of a file the gate does not audit stays, so that file fails closed.
        if grep -Eq '^(-r|--requirement)' "$f"; then
          n=$((n + 1))
          src="$tmp/req-$n.txt"
          : > "$src"
          while IFS= read -r line || [ -n "$line" ]; do
            inc=""
            case "$line" in
              -r*|--requirement[=[:space:]]*)
                inc=${line#--requirement=}; inc=${inc#-r}; inc=${inc#--requirement}
                inc=${inc#"${inc%%[![:space:]]*}"}; inc=${inc%"${inc##*[![:space:]]}"}; inc=${inc#./} ;;
            esac
            skip=0
            if [ -n "$inc" ] && [ "$inc" != "$f" ]; then
              for r in ${reqs[@]+"${reqs[@]}"}; do if [ "$r" = "$inc" ]; then skip=1; fi; done
            fi
            [ "$skip" -eq 1 ] || printf '%s\n' "$line" >> "$src"
          done < "$f"
        fi
        py_audit_bg "$src" "$f"
      done
      py_audit_wait
    fi
    [ "$audited" -eq 1 ] || fail "no lockfile found (pnpm-lock.yaml, uv.lock or requirements*.txt) — nothing to audit"
    blocked=""
    while IFS= read -r line; do
      [ -n "$line" ] || continue
      case "$line" in "!"*) blocked="$blocked${blocked:+$'\n'}  - ${line#!}"; continue ;; esac
      pkg=${line%%|*}; rest=${line#*|}; sev=${rest%%|*}; ids=${rest#*|}
      covered=0
      for id in $ids; do
        id_upper=$(printf '%s' "$id" | tr '[:lower:]' '[:upper:]')
        printf '%s\n' "$id_upper" >> "$tmp/seen"
        if vgrep "$id_upper" -x -F -f "$tmp/allowed"; then covered=1; break; fi
      done
      if [ "$covered" -eq 0 ] && [ "$adopt" -ne 0 ]; then
        # Record the first id the allow-list can hold; a finding with no such id stays blocked.
        for id in $ids; do
          id_upper=$(printf '%s' "$id" | tr '[:lower:]' '[:upper:]')
          vgrep "$id_upper" -E "$adopt_id_re" || continue
          reason="adopted: $pkg ($sev) present at adoption; upgrade it or renew with a human reason"
          for m in $ids; do
            m_upper=$(printf '%s' "$m" | tr '[:lower:]' '[:upper:]')
            if vgrep "$m_upper" -x -F -f "$tmp/migrated"; then reason="adopted: $pkg ($sev) migrated from pnpm-workspace.yaml audit ignore at adoption; upgrade it or renew with a human reason"; fi
          done
          printf '%s %s %s\n' "$id_upper" "$latest" "$reason" >> "$tmp/recorded"
          covered=1
          break
        done
      fi
      [ "$covered" -eq 1 ] || blocked="$blocked${blocked:+$'\n'}  - $pkg: $ids ($sev)"
    done < <(sort -u "$tmp/found")
    # An allowlist entry that matches no current advisory is stale: remove it, so the list cannot grow into a blanket pass.
    while IFS= read -r id; do
      [ -n "$id" ] || continue
      vgrep "$id" -x -F -f "$tmp/seen" || { echo "stale allowlist entry: $id matches no current advisory" >&2; blocked="$blocked${blocked:+$'\n'}  - stale allowlist entry $id"; }
    done < <(sort -u "$tmp/allowed")
    if [ -n "$blocked" ]; then
      printf '%s\n' "$blocked" >&2
      fail "Known advisories (any severity, production or dev dependency), stale allowlist entries or unaudited packages (listed above). Upgrade the dependency; never allowlist it unless no fix exists. A human may allowlist an audited advisory in $allow with an expiry date (at most $MAX_EXPIRY_DAYS days) and a reason. Delete stale entries. Unaudited packages cannot be allowlisted: install the missing audit tool or make the package auditable, or remove it."
    fi
    if [ -s "$tmp/recorded" ]; then
      sort -u "$tmp/recorded" > "$tmp/recorded.u"
      # Adoption is one-shot: a later run would take advisories that appeared after adoption as old ones with a fresh expiry.
      if grep -Eq '^[^#].*[[:space:]]adopted:' "$allow" 2>/dev/null || git ls-files --error-unmatch .claude/gate-baseline.txt >/dev/null 2>&1; then
        echo "adoption already happened here (an adopted: entry in $allow, or a tracked .claude/gate-baseline.txt); these advisories need an entry written by hand with a real reason:" >&2
        cut -d' ' -f1 "$tmp/recorded.u" | sed 's/^/  - /' >&2
        fail "TC_DEPS_ADOPT is one-shot and found advisories it did not record at adoption. Upgrade the dependency, or add $allow entries by hand (id, expiry at most $MAX_EXPIRY_DAYS days out, reason)."
      fi
      mkdir -p "$(dirname "$allow")" || fail "cannot create the directory of $allow"
      if [ -s "$allow" ]; then
        [ -z "$(tail -c 1 "$allow")" ] || printf '\n' >> "$allow"
      else
        printf '# <advisory id> <YYYY-MM-DD expiry> <reason>. Entries written at adoption expire; upgrade the dependency or renew with a reason.\n' > "$allow"
      fi
      cat "$tmp/recorded.u" >> "$allow" || fail "cannot write $allow"
      echo "deps adoption: recorded $(wc -l < "$tmp/recorded.u" | tr -d ' ') advisory id(s) in $allow, expiring $latest"
    fi
    ws_restore=""
    echo "deps: no unallowlisted advisories of any severity, every package audited"
    ;;
  workarounds)
    pr_only
    gate_script scripts/check-workarounds.sh
    wa_rc=0; bash scripts/check-workarounds.sh "$bref" || wa_rc=$?
    [ "$wa_rc" -eq 0 ] || fail_rc "$wa_rc" "the workaround check could not run (message above). Fix: fetch the base branch or set git config protostar.base to an existing origin/<branch>, then rerun." "this change silences a tool or removes covering tests (output above). Fix the cause; there is no waiver."
    ;;
  diffcover)
    # The one place changed-line coverage is decided: CI, pre-push (check-shared-gates.sh coverage) and a local run all call this with the base branch, so they share the diff-cover pin, the floor, the report and the message. diff-cover exits 0 when the diff has no covered lines, so that is turned into a failure whenever measured source changed. Deleted files, files the coverage config leaves out, and files whose added lines are all blank or comment-only have no lines to cover and are skipped.
    pr_only
    changed=$(git diff -z --name-only --diff-filter=d "$bref"...HEAD | tr '\0' '\n') || fail "cannot diff against $base"
    excl=$(coverage_excludes)
    # Source files that are not test files, not root-level tool configs (vitest.config.ts) and not left out by the coverage config, wherever they are; prints those of the list on stdin. Exit 2: grep failed (message on stderr).
    code_paths() {
      local list
      list=$(grep -E '[.](py|ts|tsx|js|jsx|mjs|cjs)$') || { [ "$?" -le 1 ] || { error_line "grep failed while listing the changed source files" >&2; return 2; }; return 0; }
      list=$(printf '%s\n' "$list" | grep -vE '(^|/)(test|tests|__tests__)/|[.](test|spec)[.]|(^|/)test_[^/]*[.]py$|_test[.]py$|[.]d[.]ts$|^[^/]*[.]config[.](ts|js|mjs|cjs)$') || { [ "$?" -le 1 ] || { error_line "grep failed while dropping the test files from the changed source files" >&2; return 2; }; return 0; }
      if [ -n "$excl" ]; then
        list=$(printf '%s\n' "$list" | grep -vE "$excl") || { [ "$?" -le 1 ] || { error_line "grep failed while applying the coverage excludes" >&2; return 2; }; return 0; }
      fi
      printf '%s\n' "$list"
    }
    # The changed app code (app_code_re): for these the report must have the file.
    measured_paths() {
      local list
      list=$(code_paths) || return 2
      printf '%s\n' "$list" | grep -E "$(app_code_re)" || { [ "$?" -le 1 ] || { error_line "grep failed while picking the app code files" >&2; return 2; }; }
    }
    # Every changed source file goes on, app code or not: diff-cover judges whatever its report lists.
    all=$(printf '%s\n' "$changed" | code_paths) || exit 1
    renames=$(mktemp "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/renames.XXXXXX") || fail "cannot create a temporary file"
    trap 'rm -f "$renames"' EXIT
    list_renames "$renames" || fail "cannot list the renamed files against $base"
    gate_script scripts/lib.sh
    . scripts/lib.sh
    # src/ is what the seeded coverage configs measure: a move into it from another app folder is new measured code, as is a move into app code from outside.
    src_paths() {
      local list
      list=$(code_paths) || return 2
      printf '%s\n' "$list" | grep -E '^src/' || { [ "$?" -le 1 ] || { error_line "grep failed while picking the source files under src/" >&2; return 2; }; }
    }
    moved=$(moved_in src_paths "$bref"...HEAD && moved_in measured_paths "$bref"...HEAD) || fail "cannot list the files moved in against $base"
    code=""
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      is_py=0
      case "$f" in *.py) is_py=1 ;; esac
      dtext=$(file_diff "$renames" "$moved" "$f") || fail "cannot read the diff of $f against $base"
      awk_rc=0
      printf '%s\n' "$dtext" | awk -v py="$is_py" '
        /^@@/ { inbody = 1; next }
        inbody && /^[+]/ {
          t = substr($0, 2); sub(/^[ \t]+/, "", t)
          if (t == "") next
          if (py == 1) { if (t ~ /^#/) next }
          else if (t ~ /^(\/\/|\/\*|\*\/|\*( |$))/) next
          code = 1
        }
        END { exit code ? 0 : 1 }' || awk_rc=$?
      [ "$awk_rc" -le 1 ] || fail "cannot scan the diff of $f (awk exit $awk_rc)"
      if [ "$awk_rc" -eq 0 ]; then
        code="$code$f
"
      fi
    done < <(printf '%s\n' "$all")
    all=${code%$'\n'}
    if [ -z "$all" ]; then echo "diffcover: no source file changed that needs coverage (deleted, excluded from coverage, or only comments and blank lines) — skipped"; exit 0; fi
    # The same rule CI and pre-push use for a TypeScript project with no tests yet: there is no report to judge.
    if [ ! -f pyproject.toml ] && ts_no_tests .; then echo "diffcover: skipped: no tests yet (no test:ci script, no vitest or jest dependency, no test file)"; exit 0; fi
    # report_lines(path): {real path of each file the Cobertura report lists: {line number: hits}}. A file name is relative to one of the report's <source> folders (the working folder when it has none). A name that exists under two of them (main.py under . and under src) does not say which file was measured: such a file maps to None unless another entry names it alone.
    REPORT_PY='
import ast, os, sys, warnings
import xml.etree.ElementTree as ET
def report_lines(report):
    root = ET.parse(report).getroot()
    sources = [(s.text or "").strip() for s in root.iter("source")] or [""]
    found, unclear = {}, set()
    for cls in root.iter("class"):
        name = cls.get("filename", "")
        paths = {os.path.realpath(os.path.join(base, name)) for base in sources}
        paths = [p for p in paths if os.path.isfile(p)]
        if len(paths) > 1:
            unclear.update(paths)
            continue
        for path in paths:
            lines = found.setdefault(path, {})
            for line in cls.iter("line"):
                number = line.get("number")
                lines[number] = max(lines.get(number, 0), int(line.get("hits", "0")))
    for path in unclear:
        found.setdefault(path, None)
    return found
def unclear_file(found, name, report):
    path = os.path.realpath(name)
    if path not in found or found[path] is not None:
        return False
    print("diffcover: %s cannot be told apart in %s: a file of that name is under two coverage roots. Give one of them a unique name." % (name, report))
    return True
'
    out=${DIFF_COVER_OUTPUT:-diff-cover.txt}
    report=coverage/cobertura-coverage.xml
    data=""
    if [ -f pyproject.toml ]; then
      report=coverage.xml
      data=.coverage
    fi
    # A report older than a changed source file was made before the change and says nothing about it. For Python the .coverage data is checked too: a report rebuilt from old data looks new.
    newer_than() { # newer_than <coverage file>
      local f
      while IFS= read -r f; do
        if [ -n "$f" ] && [ -f "$f" ] && [ "$f" -nt "$1" ]; then
          fail "$1 is older than $f; run the tests again so the report covers the change (pnpm run test:ci, or python -m pytest test/ --cov=src)"
        fi
      done < <(printf '%s\n' "$all")
    }
    if [ -n "$data" ] && [ -f "$data" ]; then
      newer_than "$data"
      # A test run without --cov-report=xml leaves only the data, so the report is made from it.
      if [ ! -f "$report" ] || [ "$data" -nt "$report" ]; then
        python -m coverage xml -o "$report" >/dev/null || fail "python -m coverage xml failed; activate the project virtualenv and run python -m pytest test/ --cov=src"
      fi
    fi
    [ -f "$report" ] || fail "$report is missing, so the tests did not run with coverage; run them first (pnpm run test:ci, or python -m pytest test/ --cov=src)"
    newer_than "$report"
    # The floor is DIFF_COVER_FAIL_UNDER. A project whose CI file has its own diff-cover command line with a higher --fail-under raises it; nothing lowers it.
    floor=$DIFF_COVER_FAIL_UNDER
    for f in .github/workflows/ci.yml azure-pipelines.yml azure-pipelines/protostar-gates.yml azure-pipelines/protostar-code-gates.yml azure-pipelines/protostar-test-gates.yml azure-pipelines/templatecentral-gates.yml azure-pipelines/templatecentral-code-gates.yml azure-pipelines/templatecentral-test-gates.yml; do
      [ -f "$f" ] || continue
      raised=$(sed -n 's/^[[:space:]]*pipx run "diff-cover==[^"]*"[^|]*--fail-under=\([0-9][0-9]*\)\([[:space:]].*\)\{0,1\}$/\1/p' "$f") || fail "cannot read $f"
      for n in $raised; do
        [ "$n" -le "$floor" ] || floor=$n
      done
    done
    # An installed diff-cover of the pinned version runs as it is. Only CI downloads one: a push or a local run never does.
    have=""
    if command -v diff-cover >/dev/null 2>&1; then have=$(diff-cover --version 2>/dev/null | awk '{print $NF}'); fi
    if [ "$have" = "$DIFF_COVER_VERSION" ]; then
      dc=(diff-cover)
    elif [ -n "${CI:-}${GITHUB_ACTIONS:-}${TF_BUILD:-}" ] && command -v pipx >/dev/null 2>&1; then
      dc=(pipx run "diff-cover==$DIFF_COVER_VERSION")
    elif command -v diff-cover >/dev/null 2>&1; then
      fail "the diff-cover found at $(command -v diff-cover) is not the pinned $DIFF_COVER_VERSION; run: pipx install --force diff-cover==$DIFF_COVER_VERSION"
    else
      fail "diff-cover is not installed; once online run: pipx install diff-cover==$DIFF_COVER_VERSION"
    fi
    rm -f "$out"
    "${dc[@]}" "$report" --compare-branch="$base" --fail-under="$floor" 2>&1 | tee "$out" || fail "diff-cover failed (above): changed lines are under $floor% coverage or the tool could not run; add tests"
    [ -s "$out" ] || fail "diff-cover wrote no report; check that diff-cover==$DIFF_COVER_VERSION runs"
    # diff-cover reads a moved-in file as a rename, so its lines are not in the diff-cover result: each one is checked in the coverage report instead.
    movedin=(); others=()
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      case $'\n'"$moved"$'\n' in *$'\n'"$f"$'\n'*) movedin+=("$f") ;; *) others+=("$f") ;; esac
    done < <(printf '%s\n' "$all")
    src=$(printf '%s\n' "$all" | measured_paths) || exit 1
    # A moved-in file counts only when it is app code.
    mapp=()
    for f in "${movedin[@]+"${movedin[@]}"}"; do
      case $'\n'"$src"$'\n' in *$'\n'"$f"$'\n'*) mapp+=("$f") ;; *) others+=("$f") ;; esac
    done
    movedin=("${mapp[@]+"${mapp[@]}"}")
    if [ "${#movedin[@]}" -gt 0 ]; then
      command -v python3 >/dev/null || fail "python3 is missing, so the coverage of the moved-in files (${movedin[*]}) cannot be read"
      python3 -I -c "$REPORT_PY"'
report, floor, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
found = report_lines(report)
bad = 0
for f in files:
    if unclear_file(found, f, report):
        bad = 1
        continue
    lines = found.get(os.path.realpath(f))
    if lines is None:
        print("diffcover: %s is not in %s" % (f, report))
        bad = 1
        continue
    covered = sum(1 for n in lines.values() if n > 0)
    if covered * 100 < floor * len(lines):
        print("diffcover: %s has %d of %d lines covered, under %d%%" % (f, covered, len(lines), floor))
        bad = 1
sys.exit(bad)
' "$report" "$floor" "${movedin[@]}" || fail "a file moved into measured source is judged as new and is not covered (above): ${movedin[*]}. Add tests that cover it, then rerun the tests with coverage. Do not exclude the files."
    fi
    # diff-cover judges only the lines the report lists, so what it cannot see is checked here, file by file and whatever it printed. An app file must be in the report. A report lists a statement by its first line, so an edit further down an unchanged statement adds no listed line: that statement (the nearest listed line above the added one) must have run. An added line under an added statement is left to diff-cover. A docstring or type change in code that ran passes. Limits: the rule knows no function boundaries, so in TypeScript a multi-line signature or parameter default, a case label, or an arrow whose body opens on the const line can borrow a statement that ran in the block above and pass; and a type-only, case-label or signature line added below a statement that did not run fails.
    if [ "${#others[@]}" -gt 0 ]; then
      command -v python3 >/dev/null || fail "python3 is missing, so the coverage report cannot be read"
      dc_rc=0; grep -q "No lines with coverage information" "$out" || dc_rc=$?
      [ "$dc_rc" -le 1 ] || fail "cannot read $out (grep exit $dc_rc)"
      nothing=$((1 - dc_rc))
      rows=""
      for f in "${others[@]}"; do
        dtext=$(file_diff "$renames" "$moved" "$f") || fail "cannot read the diff of $f against $base"
        is_py=0; case "$f" in *.py) is_py=1 ;; esac
        is_app=0; case $'\n'"$src"$'\n' in *$'\n'"$f"$'\n'*) is_app=1 ;; esac
        # One row per added line: file, app code or not, line number, code or not (blank and comment-only lines are not).
        r=$(printf '%s\n' "$dtext" | f="$f" app="$is_app" awk -v py="$is_py" '
          /^@@/ { split($3, a, ","); n = substr(a[1], 2) + 0; inbody = 1; next }
          inbody && /^[+]/ {
            t = substr($0, 2); sub(/^[ \t]+/, "", t); code = 1
            if (t == "") code = 0
            else if (py == 1) { if (t ~ /^#/) code = 0 }
            else if (t ~ /^(\/\/|\/\*|\*\/|\*( |$))/) code = 0
            print ENVIRON["f"] "\t" ENVIRON["app"] "\t" n "\t" code; n++; next
          }
          inbody && /^ / { n++ }') || fail "cannot scan the diff of $f"
        [ -n "$r" ] || fail "no added line could be read from the diff of $f, so it cannot be checked against $report"
        rows="$rows$r
"
      done
      printf '%s' "$rows" | python3 -I -c "$REPORT_PY"'
report, nothing = sys.argv[1], sys.argv[2] == "1"
found = report_lines(report)
added = {}
for row in sys.stdin.read().splitlines():
    name, app, number, code = row.rsplit("\t", 3)
    added.setdefault((name, app == "1"), {})[int(number)] = code == "1"
# docstring_lines <file>: the lines of bare string statements. It only picks the pass message, so no failure to parse may change the verdict.
def docstring_lines(name):
    try:
        with open(name, "rb") as fh, warnings.catch_warnings():
            warnings.simplefilter("ignore")
            tree = ast.parse(fh.read())
        return {
            n
            for node in ast.walk(tree)
            if isinstance(node, ast.Expr) and isinstance(node.value, ast.Constant) and isinstance(node.value.value, str)
            for n in range(node.lineno, node.end_lineno + 1)
        }
    except Exception:
        return set()


unlisted, bad, borrowed = [], 0, False
for (name, app), rows in added.items():
    if unclear_file(found, name, report):
        bad = 1
        continue
    lines = found.get(os.path.realpath(name))
    if lines is None:
        if app:
            unlisted.append(name)
        continue
    listed = {int(k): v for k, v in lines.items()}
    if nothing and any(n in listed for n in rows):
        unlisted.append(name)
        continue
    doc = None
    for n, code in sorted(rows.items()):
        above = [k for k in listed if k < n]
        if not code or n in listed or not above:
            continue
        start = max(above)
        if start not in rows and listed[start] == 0:
            print("diffcover: %s line %d changes the statement that starts at line %d, which no test runs" % (name, n, start))
            bad = 1
            break
        if nothing and not borrowed:
            if doc is None:
                doc = docstring_lines(name)
            borrowed = n not in doc
if unlisted:
    print("diffcover: source changed but the coverage report has no lines for it (%s). The tests did not run with coverage, or the report is stale or does not include that folder (vitest coverage.include, pytest --cov); fix that and regenerate it. Do not exclude the files." % " ".join(sorted(unlisted)))
    bad = 1
if nothing and not bad:
    if borrowed:
        print("diffcover: the changed lines add no statement to the coverage report; each one continues a statement that the tests ran, or is a docstring, string or type line - passed")
    else:
        print("diffcover: the changed lines hold nothing to run (docstring, string or type only) - passed")
sys.exit(bad)
' "$report" "$nothing" || fail "changed lines are not covered or not measured (above); add tests or measure the folder"
      if [ "$nothing" -eq 1 ]; then exit 0; fi
    fi
    echo "diffcover: the coverage report covers the changed source lines"
    ;;
  supplychain)
    gate_script scripts/check-supply-chain.sh
    bash scripts/check-supply-chain.sh || fail "supply-chain check failed (output above)."
    ;;
  workflows)
    gate_script scripts/check-workflows.sh
    bash scripts/gate-baselined.sh workflows -- bash scripts/check-workflows.sh || fail "workflow hardening check failed (output above)."
    ;;
  envexample)
    gate_script scripts/check-env-example.sh
    ee_rc=0; bash scripts/check-env-example.sh || ee_rc=$?
    [ "$ee_rc" -eq 0 ] || fail_rc "$ee_rc" "the .env.example check could not run (message above). Fix: run it from the repository root with git available, then rerun." ".env.example drifted from the variables the code reads (output above)."
    ;;
  dockerfile)
    gate_script scripts/check-dockerfile.sh
    gate_script scripts/lib.sh
    . scripts/lib.sh
    # The pinned, checksum-verified hadolint comes from ensure_hadolint in scripts/lib.sh; gate-baseline.sh uses the same one.
    ensure_hadolint || fail "$HL_ERR"
    # record refuses to raise a gate that already has a row, so the advised command depends on the baseline.
    if grep -q "^dockerfile$(printf '\t')" .claude/gate-baseline.txt 2> /dev/null; then
      df_fix="The baseline already has dockerfile findings, so they cannot be recorded again: fix the new ones. If they were there before this change and were missed (hadolint was not available when the baseline was recorded), only the repository owner can accept them: on a machine with hadolint installed run bash scripts/gate-baseline.sh run rebaseline dockerfile, commit .claude/gate-baseline.txt, then the repository owner reviews the raised counts, as branch protection requires; the allow-gate-change label cannot waive a raised count in a baseline that the base branch already has."
    else
      df_fix="Findings that were already there before this change are recorded once, on a machine with hadolint installed: bash scripts/gate-baseline.sh run record dockerfile, then commit .claude/gate-baseline.txt; the repository owner reviews the added counts (the allow-gate-change label works only if the base branch has no .claude/gate-baseline.txt)."
    fi
    bash scripts/gate-baselined.sh dockerfile -- bash scripts/check-dockerfile.sh || fail "Dockerfile check failed (output above). $df_fix"
    ;;
  licences)
    gate_script scripts/check-licences.sh
    bash scripts/check-licences.sh || fail "licence check failed (output above). Install the dependencies first; change .claude/allowed-licences.txt only after a licence review."
    ;;
  duptests)
    gate_script scripts/check-duplicate-tests.sh
    bash scripts/gate-baselined.sh duplicate-tests -- bash scripts/check-duplicate-tests.sh || fail "a test holds no assertion, or the gate could not run (output above). Assert on the result."
    ;;
  exclusions)
    gate_script scripts/check-exclude-reasons.sh
    bash scripts/gate-baselined.sh exclude-reasons -- bash scripts/check-exclude-reasons.sh || fail "an exclude or inline ignore has no reason, or an exclude hides a whole source root (output above). Write a reason: line above it, or remove the exclude."
    ;;
  mutation)
    pr_only
    gate_script scripts/check-mutation-diff.sh
    bash scripts/check-mutation-diff.sh "$base" || fail "a mutant in a line this change touches survived, a mutation config was weakened, or the gate could not run (output above). Add a test that kills the mutant; never loosen the mutation config."
    ;;
  importlinter)
    gate_script scripts/check-import-layers.sh
    bash scripts/check-import-layers.sh || fail "a layer imports one it must not, or import-linter could not run (output above). Fix the import, or restore the [tool.importlinter] contract."
    ;;
  deadcode)
    gate_script scripts/check-dead-code.sh
    bash scripts/gate-baselined.sh deadcode -- bash scripts/check-dead-code.sh || fail "dead code found, or knip or vulture could not run (output above). Delete the unused file, export, dependency or function; add a config entry with a reason only for a name the tool cannot see used."
    ;;
  contract)
    gate_script scripts/check-contract.sh
    bash scripts/check-contract.sh ${branch:+"$base"} || fail "the OpenAPI document the code produces differs from the committed openapi.json, or the gate could not run (output above). Regenerate the contract with the command shown and commit it, or revert the route change."
    ;;
  sbom)
    gate_script scripts/generate-sbom.sh
    bash scripts/generate-sbom.sh || fail "SBOM generation failed (output above). Install the dependencies first."
    ;;
  changesize)
    pr_only
    gate_script scripts/check-change-size.sh
    bash scripts/check-change-size.sh "$base" || fail "this change is over the size budget, or could not be measured (output above). Split it into smaller reviewed changes."
    ;;
  bundle)
    gate_script scripts/check-bundle-size.sh
    # --build deletes dist and .next in the frontend folder (BUNDLE_DIR, else the current one) and builds there, then measures; a project with no Next.js or Vite config skips with a reason. The pre-push hook runs the same command.
    bash scripts/check-bundle-size.sh --build || fail "bundle size check failed (output above). Lazy-load heavy routes or drop the large dependency; raise .claude/bundle-budget.txt only after a human decision."
    ;;
  testcount)
    gate_script scripts/check-test-count.sh
    # A TypeScript CI job that already wrote the merged vitest report passes it in, so the suite does not run twice; otherwise the gate runs the runner once. CI never writes the baseline.
    if [ -f report/merged.json ]; then
      bash scripts/check-test-count.sh --no-write --report report/merged.json || fail "test count is below .claude/test-count.txt or could not be measured (output above). Restore the removed, skipped or renamed tests; lower min_tests only in the same commit that removes a test on purpose."
    else
      bash scripts/check-test-count.sh --no-write || fail "test count is below .claude/test-count.txt or could not be measured (output above). Restore the removed, skipped or renamed tests; lower min_tests only in the same commit that removes a test on purpose."
    fi
    ;;
  redonbase)
    pr_only
    gate_script scripts/check-red-on-base.sh
    # A pull request that adds a fixed changelog fragment must change a test file that fails against the merge base. The base is the pull request's own base branch; stack is py with a pyproject.toml, else ts.
    rob_stack=ts
    if [ -f pyproject.toml ]; then rob_stack=py; fi
    # The py gates job installs requirements.txt only, and pytest is a dev tool. When a fixed fragment is added and pytest is missing, a separate environment with the dev tools is made, so the project .venv the later gates read stays as it is.
    if [ "$rob_stack" = py ] && [ -f requirements-dev.txt ] && [ -n "$(git diff --name-only --diff-filter=A "$bref"...HEAD -- 'changelog.d/*.fixed.md' 2>/dev/null)" ] && ! python -m pytest --version >/dev/null 2>&1; then
      rob_env=$(mktemp -d "${RUNNER_TEMP:-${AGENT_TEMPDIRECTORY:-${TMPDIR:-/tmp}}}/rob-venv.XXXXXX") || fail "cannot create a temporary folder for the red-on-base environment. Check that RUNNER_TEMP, AGENT_TEMPDIRECTORY or TMPDIR is writable."
      trap 'rm -rf "$rob_env"' EXIT
      python -I -m venv --without-pip "$rob_env" || fail "cannot create the temporary Python environment for the red-on-base gate. Check that python can run venv on this runner."
      uv --no-config pip install --python "$rob_env/bin/python" --require-hashes -r requirements.txt || fail "cannot install requirements.txt for the red-on-base gate (output above). Fix the lockfile or the package index, then rerun."
      uv --no-config pip install --python "$rob_env/bin/python" -r requirements-dev.txt || fail "cannot install requirements-dev.txt for the red-on-base gate (output above). Fix the lockfile or the package index, then rerun."
      export VIRTUAL_ENV=$rob_env
    fi
    bash scripts/check-red-on-base.sh "$rob_stack" "$branch" || fail "a fix needs a test that fails without it (output above). Add or change a test that fails on the base branch and passes with the fix, or rename the fragment if this is not a bug fix."
    ;;
  smoke)
    gate_script scripts/smoke.sh
    # Builds the app, starts it on 127.0.0.1 and needs a 2xx from its health route (the root page for vite-react) within SMOKE_TIMEOUT seconds; the app is stopped on every exit.
    bash scripts/smoke.sh || fail "the app did not build, start and answer 2xx (output above). Fix what the log shows; do not raise SMOKE_TIMEOUT to hide a slow or broken start."
    ;;
  *)
    echo "usage: ci-gates.sh <secrets|changelog|comments|duptests|exclusions|mutation|contract|importlinter|deadcode|deps|testbudget|ratchet|supplychain|workflows|envexample|dockerfile|workarounds|diffcover|licences|sbom|changesize|bundle|testcount|redonbase|smoke|list> [base-branch]" >&2
    exit 2
    ;;
esac
exit 0
