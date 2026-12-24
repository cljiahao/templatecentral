#!/usr/bin/env bash
# scripts/lint-skills.sh — mechanical pattern checks for Protostar skills
#
# Usage:  bash scripts/lint-skills.sh [SKILLS_DIR]   (run from the repo root; default: skills)
#
# HOW TO ADD A NEW CHECK
# 1. Write a check_* function: header, collect offending lines (usually via scan), then report.
# 2. Comment WHY the pattern is banned and when to revisit it.
# 3. Call the function in the "Run all checks" section at the bottom.
# 4. Mark ecosystem-era checks (tied to a specific stack version) ECOSYSTEM-ERA so future
#    maintainers revisit them when the stack upgrades.
#
# TIMELESS checks: always wrong regardless of stack version.
# ECOSYSTEM-ERA checks: correct for the current stack; review on major upgrades.
#
# This runs after every Edit/Write in this repo, so keep checks to one process per file set:
# no per-file or per-line subshells.

set -euo pipefail

SKILLS_DIR="${1:-skills}"
# One spelling of the root: every path below is built as "$SKILLS_DIR/...", so a trailing slash
# (CI passes "skills/") would give "skills//..." and break string comparisons between paths.
while [[ ${#SKILLS_DIR} -gt 1 && "$SKILLS_DIR" == */ ]]; do SKILLS_DIR=${SKILLS_DIR%/}; done
FAILED=0

# HARNESS_SCHEMA_VERSION — the AGENTS.md line-1 marker (`<!-- protostar: <stack>@X.Y.Z -->`)
# is a MIGRATION SCHEMA FLOOR, not the plugin's semver. migrate Phase 0 reads it as
# "@<this> or later → no migration needed". It must stay PINNED at the version where the
# current harness structure was established, and only bump when the harness structure changes
# in a breaking way (a major release). Do NOT bump it every plugin release — that would make
# every existing project falsely report "needs migration". Contrast with `protostar_version`
# in harness.json, which tracks plugin semver and is checked against plugin.json separately.
#
# v5.0.0 — seeded project skills use directory form `.claude/skills/<name>/SKILL.md`. Flat skill
# files are silently ignored by Claude Code (flat files only work under `.claude/commands/`).
# Projects seeded below v5.0.0 must run `protostar:migrate` to convert them.
#
# v6.0.0 — settings.json hooks use the exec form `"command": "<bin>", "args": [...]` with
# `${CLAUDE_PROJECT_DIR}`-anchored script paths; an array-valued `"command": [...]` is silently
# ignored by Claude Code. Projects marked below v6.0.0 carry inert hooks and must re-sync
# settings.json + hooks from the harness kit via `protostar:migrate`.
HARNESS_SCHEMA_VERSION="6.0.0"

fail() { echo "FAIL: $*"; FAILED=1; }
pass() { echo "OK:   $*"; }
header() { echo ""; echo "── $* ──"; }

# report <offending-lines> <fail-msg> <pass-msg>
report() {
  if [[ -n "$1" ]]; then
    echo "$1"
    fail "$2"
  else
    pass "$3"
  fi
}

# scan <grep-flags> <pattern> [exclude...] — `grep -rn` hits under SKILLS_DIR, minus lines
# matching any exclude (basic regex). Pass "" for no extra flags.
# The scaffold template trees (skills/scaffold/shared/template*/) are shipped files that land in every
# scaffolded project, so every rule scans them like any other skill file. A rule that must skip them
# passes the exclude 'scaffold/shared/template'; each such exclusion states its reason where it is used.
scan() {
  local flags=$1 pattern=$2 hits ex
  shift 2
  hits=$(grep -rn ${flags:+"$flags"} -- "$pattern" "$SKILLS_DIR/" 2>/dev/null || true)
  for ex in "$@"; do
    [[ -n "$hits" ]] || break
    hits=$(grep -v -- "$ex" <<<"$hits" || true)
  done
  printf '%s' "$hits"
}

have_python() { command -v python3 >/dev/null 2>&1; }

# TEMPLATED_STACKS — the stacks whose verbatim files live in skills/scaffold/<stack>/template and
# template-agents (listed in <stack>/template.manifest). Add a stack here once its files live in `template/`.
TEMPLATED_STACKS=(nextjs vite-react fastapi nestjs)
# The trees the manifests list. template-tail files are appended to AGENTS.md, never copied as files.
SHARED_TREES="template template-ts template-py template-ci template-settings-ts template-settings-py template-late template-tail"
STACK_TREES="template template-agents template-tail"

# Template trees (CONVENTIONS.md §1): any directory named `template` or `template-*` under the skills
# root. The paths below are matched relative to the root, so a checkout directory whose own name
# contains "template" cannot widen the set; a tree is found wherever it sits, so a new one needs no
# lint edit. Each prints paths prefixed with SKILLS_DIR.
under_root() { awk -v p="$SKILLS_DIR" '{ sub(/^\.\//, ""); print p "/" $0 }'; }

# template_trees — every template tree directory, one path per line.
template_trees() {
  { (cd "$SKILLS_DIR" 2>/dev/null && find . ! -type f \( -name template -o -name 'template-*' \) -prune -print) || true; } \
    | under_root | LC_ALL=C sort
}

# template_files — every file in any template tree, one path per line.
template_files() {
  { (cd "$SKILLS_DIR" 2>/dev/null && find . -type f \( -path '*/template/*' -o -path '*/template-*/*' \)) || true; } \
    | under_root | LC_ALL=C sort
}

# scaffold_template_files — the template files under skills/scaffold, for the checks that compare the
# harness kit with the seeded files and must not see another skill's trees.
scaffold_template_files() {
  template_files | awk -v p="$SKILLS_DIR/scaffold/" 'index($0, p) == 1'
}

# ref_md_files — every reference .md: not SKILL.md, not CONVENTIONS.md, not a file inside a template
# tree. A file merely named template-*.md outside a tree directory is still listed.
ref_md_files() {
  { (cd "$SKILLS_DIR" 2>/dev/null && find . -type f -name '*.md' ! -name 'SKILL.md' ! -name 'CONVENTIONS.md' \
      ! -path '*/template/*' ! -path '*/template-*/*') || true; } | under_root
}

# ── TIMELESS ──────────────────────────────────────────────────────────────────

check_no_cve_identifiers() {
  # CVE IDs drift — advisories get patched, re-scored, or superseded.
  # Skills must not reference CVE-XXXX-NNNNN. Use "security advisory" language instead.
  header "CVE identifiers"
  report "$(scan "" 'CVE-[0-9]\{4\}-[0-9]\+')" \
    "CVE identifiers found — replace with 'security advisory' language" \
    "No CVE identifiers"
}

check_no_jurisdiction_specific() {
  # Protostar is industry- and country-neutral, so known jurisdiction-specific framework
  # names must not appear in skills. Extend the list when a new term is discovered; remove one
  # only if the project explicitly targets that jurisdiction.
  # audit/implementation.md is excluded — it names these patterns in its C6 check. TIMELESS.
  header "Jurisdiction-specific content"
  local pattern='GDPR|CCPA|FISMA|IM8|MAS TRM|GCC2\.0|NRIC|SingPass|MyInfo|PDPA|HIPAA|PCI.DSS|SOC 2|FedRAMP|DISA STIG|NIST SP 800-63'
  report "$(scan -E "$pattern" 'audit/implementation' 'CONVENTIONS.md')" \
    "Jurisdiction-specific content found — skills must be country/industry neutral" \
    "No jurisdiction-specific content"
}

check_no_hardcoded_secrets() {
  # Real secret values must never appear in skill code examples.
  # Safe: placeholders (<your-secret>), change-me strings, env refs (${VAR}), comments (#).
  # POSIX ERE (not grep -P, which silently no-ops on stock macOS BSD grep); the negative
  # lookaheads a PCRE pattern would use are emulated by the grep -v chain. TIMELESS.
  header "Hardcoded secrets"
  local matches
  matches=$(grep -rniE '(secret|api_key|password|database_url|better_auth_secret|private_key|access_token)[[:space:]]*=[[:space:]]*.{8,}' "$SKILLS_DIR/" 2>/dev/null \
    | grep -vE '=[[:space:]]*[<$'"'"'\\]' \
    | grep -vi 'change.me\|change-me\|your[-_]\|example\|placeholder\|changeme' \
    | grep -vE '=[[:space:]]*[a-zA-Z_]+[[(.]' \
    | grep -vE '=[[:space:]]*await ' \
    | grep -vE '=[[:space:]]*[A-Z_]{4,}' \
    | grep -v 'postgresql://\|mysql://\|mongodb://\|https://\|http://' \
    || true)
  report "$matches" \
    "Potential hardcoded secrets — use placeholder syntax (e.g. <your-secret>)" \
    "No hardcoded secrets"
}

check_no_comment_narration() {
  # Change-narration comments rot once the change is no longer recent — same doctrine as
  # comments.md, applied here to scripts/*.sh, bash fences in skill markdown and the comments of the
  # seeded template files (# comments in shell, yaml, toml and python; // comments in .cjs).
  header "Change-narration comments"
  local patterns="$SKILLS_DIR/scaffold/shared/template/.claude/comment-hygiene-patterns.txt"
  if [[ ! -f "$patterns" ]]; then
    fail "Missing $patterns"
    return
  fi
  local tmp matches
  tmp=$(mktemp -d) || exit 2
  # This check blocks CI (lint-patterns has no bypass label), so — like the CI gate seeded into
  # scaffolded projects — it reads only the first 10 (anchored keyword) lines, never the last 3
  # (date/ticket/issue-ref), which false-positive on legitimate terms like UTF-8/SHA-256/RFC-7231.
  head -n 10 "$patterns" > "$tmp/patterns"
  # Comment bodies go to stdout and their source file to the line-aligned "src" file, so the
  # patterns (anchored with ^) only ever see the comment text, never the path prefix.
  # shellcheck disable=SC2016  # awk program: $0 is awk's, not the shell's.
  local extract='
    FNR == 1 { in_bash = 0 }
    FILENAME ~ /\.md$/ {
      if ($0 == "```bash") { in_bash = 1; next }
      if ($0 == "```") { in_bash = 0; next }
      if (!in_bash) next
    }
    FILENAME ~ /\.cjs$/ {
      if ($0 ~ /^[[:space:]]*\/\//) {
        body = $0
        sub(/^[[:space:]]*\/\/[[:space:]]?/, "", body)
        if (body != "") { print body; print FILENAME >> src }
      }
      next
    }
    /^[[:space:]]*#/ {
      body = $0
      sub(/^[[:space:]]*#[[:space:]]?/, "", body)
      if (body != "") { print body; print FILENAME >> src }
    }'
  : > "$tmp/src"
  awk -v src="$tmp/src" "$extract" scripts/*.sh > "$tmp/text" 2>/dev/null || true
  find "$SKILLS_DIR" -name '*.md' -exec awk -v src="$tmp/src" "$extract" {} + >> "$tmp/text"
  # The seeded shell scripts are real files under the template trees; they must be scanned too.
  local tpl_files
  tpl_files=$(template_files | grep -E '\.(sh|yml|yaml|toml|py|cjs)$' || true)
  if [[ -z "$tpl_files" ]]; then
    rm -rf "$tmp"
    fail "No template files under $SKILLS_DIR/scaffold/shared/template*/ — nothing to scan for change-narration comments"
    return
  fi
  # shellcheck disable=SC2086  # newline-separated paths without spaces
  awk -v src="$tmp/src" "$extract" $tpl_files >> "$tmp/text"
  matches=$(grep -nEf "$tmp/patterns" "$tmp/text" \
    | awk 'NR == FNR { file[NR] = $0; next }
           { n = $0; sub(/:.*/, "", n); sub(/^[0-9]+:/, ""); print file[n] ": " $0 }' "$tmp/src" - \
    || true)
  rm -rf "$tmp"
  report "$matches" \
    "Change-narration comments found — state WHAT the code does now, not what changed" \
    "No change-narration comments"
}

check_no_ghost_agent_names() {
  # Ghost agent / skill names that must never appear as invocations in skill files:
  #   shared-(build|review|test|update|cleanup)-agent → de-registered; use the cat-path contract
  #   <stack>-scaffold → protostar:scaffold
  #   protostar:shared-migrate, shared-migrate-database → protostar:migrate
  #   protostar:shared-audit → /tc-audit
  #   shared-code-standards / <stack>-code-standards → protostar:standards
  #   nextjs-add-auth → protostar:add (auth)
  #   protostar:(build|test|review|cleanup) — utilities with no `name:` frontmatter, so they
  #     cannot be invoked as skills; reference them as
  #     `<name> utility (cat skills/<name>/SKILL.md via plugin root)`
  #   protostar:(audit|write-skill) — repo-internal project skills (.claude/skills/), not
  #     shipped; use /tc-audit and /tc-write-skill
  # Legitimate shipped registered skills: protostar:scaffold, :add, :migrate, :standards.
  # audit/implementation.md and CONVENTIONS.md are excluded — they document the banned names.
  header "Ghost agent / skill names"
  # shellcheck disable=SC2016  # literal backticks/colons are regex content, not shell expansions
  report "$(scan -E \
    '`shared-(build|review|test|update|cleanup)-agent`|protostar:(fastapi|nestjs|nextjs|vite-react)-scaffold|protostar:shared-migrate|`shared-migrate-database`|protostar:shared-audit|`shared-code-standards`|`(fastapi|nestjs|nextjs|vite-react)-code-standards`|`nextjs-add-auth`|protostar:(build|test|review|cleanup|audit|write-skill)' \
    'audit/implementation' 'CONVENTIONS\.md')" \
    "Ghost agent/skill name — protostar:(build|test|review|cleanup) are de-registered utilities (load via cat-path). protostar:audit / :write-skill moved to repo-internal project skills /tc-audit / /tc-write-skill (.claude/skills/) and must not be referenced from shipped skills/. Registered shipped skills (invoke normally): protostar:scaffold, :add, :migrate, :standards" \
    "No ghost agent/skill names"
}

check_no_old_skill_prefix() {
  # A skill named with the old plugin prefix does not resolve. The whole repository is read, not only
  # SKILLS_DIR, because docs, issue templates and scripts name skills too. Allowed, and nothing else:
  # CHANGELOG.md, tests/fixtures/, superseded-*.txt, the README upgrade block, and the hook shim
  # marker, which installed clones still carry. TIMELESS.
  header "Old skill prefix"
  local root old=templatecentral top hits rc=0 mode=--no-index
  if ! root=$(cd "$SKILLS_DIR/.." 2>/dev/null && pwd -P); then
    fail "Old skill prefix: cannot resolve the repository root above $SKILLS_DIR"
    return
  fi
  # A git hook exports GIT_DIR, which would point these calls at the wrong repository.
  top=$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$root" rev-parse --show-toplevel 2>/dev/null || true)
  # In a checkout only tracked files are read; a plain directory has no index to go by.
  [[ "$top" != "$root" ]] || mode=
  hits=$(env -u GIT_DIR -u GIT_WORK_TREE git -C "$root" grep ${mode:+"$mode"} -z -nI -F -e "$old:" -- . \
    ':(exclude)CHANGELOG.md' ':(exclude)tests/fixtures' ':(exclude,glob)**/superseded-*.txt' | tr '\000' '\001') || rc=$?
  if ((rc > 1)); then
    fail "Old skill prefix: git grep failed with status $rc, so the repository was not checked"
    return
  fi
  hits=$(printf '%s\n' "$hits" | OLD="$old" ROOT="$root" awk '
    BEGIN {
      old = ENVIRON["OLD"]; marker = old ": lefthook"
      readme = ENVIRON["ROOT"] "/README.md"
      while ((getline line < readme) > 0) {
        n++
        if (line == "<!-- BEGIN:rename-upgrade-steps -->") { begins++; from = n }
        if (line == "<!-- END:rename-upgrade-steps -->") { ends++; to = n }
      }
      if (begins || ends)
        if (begins != 1 || ends != 1 || to < from) {
          print "README.md: the rename-upgrade-steps markers must appear once each, BEGIN first"
          from = 0; to = 0
        }
    }
    $0 != "" {
      # A path may hold ":", so the fields are split on the NUL that git writes, carried here as \001.
      split($0, part, "\001")
      if (part[1] == "README.md" && from && part[2] + 0 > from && part[2] + 0 < to) next
      text = part[3]
      while ((i = index(text, marker)) > 0) text = substr(text, 1, i - 1) substr(text, i + length(marker))
      if (index(text, old ":")) print part[1] ":" part[2] ":" part[3]
    }')
  report "$hits" \
    "Old skill prefix found — name the skill protostar:<skill>" \
    "No old skill prefix outside the allowed paths"
}

check_skillmd_description_length() {
  # SKILL.md description: lines longer than 150 chars are truncated in the Claude Code skill picker,
  # causing the skill's purpose to be invisible to the user. Registered SKILL.md (has name:) only —
  # utility SKILL.md files without name: are loading stubs, not displayed. TIMELESS.
  header "SKILL.md description length (<=150 chars)"
  # Measured in bash, not awk: ${#desc} counts characters, while BSD awk length() counts bytes.
  local bad="" f rel desc
  while IFS= read -r rel; do
    f="$SKILLS_DIR/$rel"
    desc=$(grep -m1 '^description:' "$f" | sed 's/^description:[[:space:]]*//')
    if [[ ${#desc} -gt 150 ]]; then bad+="$f (${#desc} chars)"$'\n'; fi
  done < <(registered_skillmds)
  report "${bad%$'\n'}" \
    "SKILL.md description exceeds 150 chars — shorten it so it displays fully in the skill picker" \
    "All registered SKILL.md descriptions <=150 chars"
}

check_ref_file_headers() {
  # Every reference .md file under skills/ (except SKILL.md and CONVENTIONS.md) must begin with
  # a <!-- ref: --> comment so agents know the file's load path and purpose without reading the body.
  # Missing headers cause agents to silently skip context about how to load the file. TIMELESS.
  # The files under any template*/ tree are shipped verbatim into projects (the AGENTS.md seed starts
  # with its own schema marker on line 1), so they are not reference files and are skipped. A skills
  # tree with no reference file at all fails, so the check cannot pass on nothing.
  header "Ref file <!-- ref: --> headers"
  local bad="" f firstline n=0
  while IFS= read -r f; do
    n=$((n + 1))
    firstline=""
    IFS= read -r firstline < "$f" || true
    [[ "$firstline" == "<!-- ref:"* ]] || bad+="$f"$'\n'
  done < <(ref_md_files)
  [[ "$n" -gt 0 ]] || bad+="$SKILLS_DIR: no reference .md file found — the header check scanned nothing"$'\n'
  report "${bad%$'\n'}" \
    "Ref file missing <!-- ref: --> on line 1 — add a ref header following CONVENTIONS.md §4" \
    "All ref files have <!-- ref: --> headers"
}

# skillmd_states — the one reader of a depth-1 SKILL.md's frontmatter (line 1 `---` to the next `---`,
# trailing spaces, tabs and CR ignored so a CRLF file still registers and then fails the CR rule). One line
# per file, "<state><TAB><path>": reg (closed, has name:), bigfm:<N> (registered, N lines over the cap of 7:
# 2 required fields plus the 5 optional ones in CONVENTIONS §3; the largest real one has 2),
# unclosed-reg / unclosed-none (opened, never closed: an error either way), none (not registered).
skillmd_states() {
  local f st
  for f in "$SKILLS_DIR"/*/SKILL.md; do
    [[ -f "$f" ]] || continue
    st=$(awk -v max=7 '
      { sub(/[ \t\r]+$/, "") }
      NR == 1 { if ($0 != "---") { s = "none"; exit } next }
      /^---$/ { closed = 1; exit }
      /^name:/ { named = 1 }
      { n++ }
      END {
        if (NR == 0) print "none"
        else if (s != "") print s
        else if (!closed) print (named ? "unclosed-reg" : "unclosed-none")
        else if (!named) print "none"
        else if (n > max) print "bigfm:" n
        else print "reg"
      }' "$f")
    printf '%s\t%s\n' "$st" "${f#"$SKILLS_DIR"/}"
  done
}

# registered_skillmds — the one predicate for a registered skill (CONVENTIONS §1), read by the description
# check, the body check and the line budget. An unclosed frontmatter with name: counts as registered so
# no check gets weaker; the line budget fails it on its own.
registered_skillmds() {
  skillmd_states | awk -F'\t' '$1 == "reg" || $1 == "unclosed-reg" || $1 ~ /^bigfm:/ { print $2 }'
}

# line_budget_roots — the template roots the line budget skips: a real directory named template or
# template-*, with a template.manifest beside it (CONVENTIONS §1). Any other directory of that name is scanned.
line_budget_roots() {
  local d
  (cd "$SKILLS_DIR" 2>/dev/null && find . -type d \( -name template -o -name 'template-*' \) -prune -print) | while IFS= read -r d; do
    if [[ -f "$SKILLS_DIR/${d%/*}/template.manifest" ]]; then printf '%s\n' "$d"; fi
  done
}

check_skillmd_body_length() {
  # Registered SKILL.md bodies must be <=30 lines (CONVENTIONS §3). TIMELESS.
  # A long body bloats the skill picker tooltip and forces agents to read unnecessary prose
  # before they can delegate to the appropriate ref file.
  header "SKILL.md body length (<=30 lines)"
  local bad="" f files=()
  while IFS= read -r f; do
    if [[ -n "$f" ]]; then files+=("$SKILLS_DIR/$f"); fi
  done < <(registered_skillmds)
  if [[ ${#files[@]} -gt 0 ]]; then
    bad=$(awk '
      function flush() { if (f != "" && NR_f - fm_end > 30) print f " (" NR_f - fm_end " lines)" }
      FNR == 1 { flush(); f = FILENAME; dashes = 0; fm_end = 0 }
      { NR_f = FNR }
      /^---$/ && ++dashes == 2 { fm_end = FNR }
      END { flush() }' "${files[@]}")
  fi
  report "$bad" \
    "SKILL.md body exceeds 30 lines — move prose into an implementation.md ref file" \
    "All registered SKILL.md bodies <=30 lines"
}

check_file_line_budget() {
  # Everything under skills/ is scanned; only a template root (line_budget_roots) is skipped. Every
  # markdown file (.md, .markdown, .mdx) has a line cap by class (classify below is the one place the
  # class comes from the path); a name that is not lowercase .md fails. A file over its cap passes only
  # through its own exact-path row in tests/golden/line-budget.txt (path<TAB>max_lines<TAB>max_prose, `-`
  # for max_prose on a non-leaf); every file under add/ and migrate/ except a stack router and a registered
  # SKILL.md also has 50 prose lines outside fences. A SKILL.md that registered_skillmds lists stays with
  # check_skillmd_body_length (its frontmatter is capped here: 7 lines, closed); every other SKILL.md is
  # capped at 12. Any symlink, hidden directory or skill.md in another letter case outside a template root, or a carriage return, fails. A row may only shrink
  # and none is ever added: scripts/check-line-budget-frozen.sh compares it with the
  # base ref. TIMELESS.
  # Not caught: text quality; growth that stays under a file's own limit; any file in a template root
  # (a real template directory beside a template.manifest; the template checks list its files); files with
  # another extension.
  header "file line budget"
  local ratchet files links roots input out
  case "$SKILLS_DIR" in */*) ratchet=${SKILLS_DIR%/*} ;; *) ratchet=. ;; esac
  ratchet="$ratchet/tests/golden/line-budget.txt"
  files=$( (cd "$SKILLS_DIR" 2>/dev/null && find . -type f) || true)
  files=$(LC_ALL=C sort <<<"$files")
  links=$( (cd "$SKILLS_DIR" 2>/dev/null && find . -type l) || true)
  roots=$(line_budget_roots)
  input=$(registered_skillmds | sed 's/^/@reg:/'; skillmd_states | awk -F'\t' '$1 ~ /^(bigfm|unclosed)/ { print "@fm:" $1 "\t" $2 }'
    sed '/^$/d; s/^/@root:/' <<<"$roots"; sed '/^$/d; s/^/@link:/' <<<"$links"; cat <<<"$files")
  if ! out=$(awk -v root="$SKILLS_DIR" -v ratchet="$ratchet" '
    function bad(m) { print m }
    function row_error(s, f,   n, k, a, i) {
      n = split(s, f, "\t")
      if (n != 3) return "needs exactly 3 tab-separated columns"
      if (f[1] !~ "^[A-Za-z0-9._/-]+[.]md$") return "path must be A-Za-z0-9._/- ending in .md, no spaces"
      k = split(f[1], a, "/")
      for (i = 1; i <= k; i++) if (a[i] == "" || a[i] == "." || a[i] == "..") return "path has an empty, . or .. segment"
      if (f[2] !~ "^[1-9][0-9]*$") return "max_lines must be a positive integer"
      if (f[3] !~ "^([1-9][0-9]*|-)$") return "max_prose must be a positive integer or -"
      return ""
    }
    function load_row(s,   e, f) {
      nrows++
      if (s ~ /^#/) return
      e = row_error(s, f)
      if (e != "") { bad(ratchet ":" nrows ": malformed row [" s "]: " e " — fix or delete the row"); return }
      if (f[1] in lim) { bad(ratchet ":" nrows ": duplicate row for " f[1] " — delete one"); return }
      lim[f[1]] = f[2] + 0; prs[f[1]] = f[3]; rowno[f[1]] = nrows
    }
    function fence_line(s,   sp, ch, len) {
      sp = match(s, /[^ ]/) - 1
      if (sp < 0 || sp > 3) return 0
      ch = substr(s, sp + 1, 1)
      if (ch != "`" && ch != "~") return 0
      len = 0
      while (substr(s, sp + 1 + len, 1) == ch) len++
      if (len < 3) return 0
      FCH = ch; FRUN = len; FREST = substr(s, sp + len + 1)
      return 1
    }
    function in_root(p,   r) {
      for (r in roots) if (index(p, r "/") == 1) return 1
      return 0
    }
    function classify(p,   n, a, base, top) {
      n = split(p, a, "/"); base = a[n]; top = a[1]; LEAF = 0
      if (p == "CONVENTIONS.md") return 150
      if (base == "SKILL.md") return ((p in regd) ? 0 : 12)
      if (p == "add/database/python.md" || p == "add/database/typescript.md" || p == "migrate/nextjs-backend-extraction.md") return 40
      if (p == "standards/validation-patterns/patterns.md" || p == "standards/code-standards/comments.md") return 60
      if (top == "add" || top == "migrate") { LEAF = 1; return 150 }
      if (top == "scaffold" && ((a[2] == "shared" && n == 3) || base == "source-files.md")) return 120
      if (top == "standards" && (a[2] == "code-standards" || a[2] == "validation-patterns" || a[2] == "drift-check" || a[2] == "full-stack-pairing")) return 120
      return 150
    }
    BEGIN {
      r = (getline s < ratchet)
      if (r < 0) bad(ratchet ": missing — the line budget has no allowance file")
      else if (r == 0) bad(ratchet ": empty — restore it from git")
      else { load_row(s); while ((getline s < ratchet) > 0) load_row(s) }
      close(ratchet)
    }
    /^@reg:/ { regd[substr($0, 6)] = 1; next }
    /^@root:/ { p = substr($0, 7); sub(/^\.\//, "", p); roots[p] = 1; next }
    /^@fm:/ {
      split(substr($0, 5), a, "\t")
      if (a[1] ~ /^bigfm:/) bad(a[2] ": frontmatter is " substr(a[1], 7) " lines, limit 7 — keep name, description and the optional fields of CONVENTIONS.md §3")
      else bad(a[2] ": frontmatter has no closing --- line — close it, or remove the opening ---")
      next
    }
    /^@link:/ {
      p = substr($0, 7); sub(/^\.\//, "", p)
      if (!in_root(p)) bad(p ": is a symbolic link — nothing under skills/ may be a symlink outside a template root; replace it with a real file or directory")
      next
    }
    $0 != "" {
      p = $0; sub(/^\.\//, "", p)
      if (in_root(p)) next
      n = split(p, seg, "/")
      for (i = 1; i < n; i++) if (seg[i] ~ /^[.]/) {
        hd = seg[1]; for (j = 2; j <= i; j++) hd = hd "/" seg[j]
        if (!(hd in hidden)) { hidden[hd] = 1; bad(hd ": hidden directory under skills/ — nothing outside a template root may live in one; remove it or move its files") }
        break
      }
      if (tolower(seg[n]) == "skill.md" && seg[n] != "SKILL.md") { bad(p ": must be named SKILL.md — rename the file"); next }
      if (tolower(p) !~ /[.](md|markdown|mdx)$/) next
      if (p !~ /[.]md$/) { bad(p ": markdown files under skills/ must be named *.md in lowercase — rename the file"); next }
      nfiles++; seen[p] = 1
      path = root "/" p
      nl = 0; prose = 0; infence = 0; fcnt = 0; hascr = 0
      while ((r = (getline s < path)) > 0) {
        nl++
        if (index(s, "\r") > 0) hascr = 1
        if (infence) {
          if (fence_line(s) && FCH == och && FRUN >= olen && FREST ~ /^[ \t]*$/) infence = 0
          else if (s !~ /^[ \t]*$/) fcnt++
        } else if (fence_line(s) && !(FCH == "`" && index(FREST, "`") > 0)) {
          infence = 1; och = FCH; olen = FRUN; fcnt = 0
        } else if (s !~ /^[ \t]*$/) prose++
      }
      close(path)
      if (r < 0) { bad(p ": cannot read the file — fix its permissions"); next }
      if (infence) prose += fcnt
      if (hascr) bad(p ": contains a carriage return — convert it to LF line endings")
      cap = classify(p)
      if (cap == 0) {
        if (p in lim) bad(ratchet ":" rowno[p] ": row for registered " p " — delete it; its body is capped by the SKILL.md body check")
        next
      }
      limit = cap; plimit = 50
      if (p in lim) {
        used[p] = 1; limit = lim[p]
        if (LEAF && prs[p] == "-") bad(ratchet ":" rowno[p] ": " p " is an add/migrate leaf — max_prose must be a number")
        else if (!LEAF && prs[p] != "-") bad(ratchet ":" rowno[p] ": " p " is not a leaf — max_prose must be -")
        else if (LEAF) plimit = prs[p] + 0
      }
      if (nl > limit) bad(p ": " nl " lines, limit " limit " — cut the file; never raise its row in tests/golden/line-budget.txt")
      if (LEAF && prose > plimit) bad(p ": " prose " prose lines outside fences, limit " plimit " — cut the file; never raise its row in tests/golden/line-budget.txt")
    }
    END {
      for (p in lim) if (!(p in seen)) bad(ratchet ":" rowno[p] ": row for " p ", which is no file under skills/ or sits in a template tree — delete the row")
      if (nfiles == 0) bad(root ": no .md file found — the line budget scanned nothing")
    }' <<<"$input" 2>&1); then
    out="line budget scanner failed: $out"
  fi
  out=$(LC_ALL=C sort <<<"$out")
  report "$out" \
    "A skill file is over its line budget — cut the file; the allowance in tests/golden/line-budget.txt only shrinks" \
    "Every skill file is within its line budget"
}

check_nesting_depth() {
  # Skills nested more than 3 directory levels under skills/ are unreachable by Protostar's
  # ref-file loader and indicate a structure drift from CONVENTIONS.md §1. TIMELESS.
  # The depth is counted from the normalised directory name, so "skills" and "skills/"
  # agree: NF>5 catches skills/a/b/c/d/file.md (4+ dirs deep). The files under any template*/ tree
  # are shipped into projects (they mirror a project's own layout), so they are not skill reference
  # files and are skipped.
  header "Nesting depth (<=3 levels under skills/)"
  local base dir=$SKILLS_DIR
  base=$(awk -F'/' '{print NF}' <<<"$dir")
  report "$(ref_md_files | awk -F'/' -v base="$base" 'NF > base + 4')" \
    "File nested >3 levels under skills/ — restructure to match CONVENTIONS.md §1" \
    "No files nested >3 levels under skills/"
}

check_seeded_skills_scope_tools() {
  # Seeded project skills (*-verify, *-migrate) embedded in scaffold templates are written into
  # every scaffolded project. They must declare allowed-tools: with no bare Bash token — bare Bash
  # grants unrestricted shell access (opposite of least-agency). Mixed tool lists like
  # "Read, Edit, Write, Bash(pnpm *), Grep, Glob" are accepted; bare "Bash" (not followed by '(')
  # is rejected. TIMELESS: least-agency (OWASP Agentic ASI02) — seeded skills scope their tools.
  header "Seeded project skills declare scoped allowed-tools"
  local files
  files=$(grep -rlE '^name: [a-z][a-z-]*-(verify|migrate)$' "$SKILLS_DIR/" 2>/dev/null || true)
  if [[ -z "$files" ]]; then
    pass "No seeded *-verify/*-migrate skills found"
    return
  fi
  # shellcheck disable=SC2086  # word-splitting is intentional: $files is newline-separated paths
  report "$(awk '
    /^name: [a-z][a-z-]*-(verify|migrate)$/ { inblock=1; nm=$2; has_tools=0; bare_bash=0; ln=FNR; next }
    inblock && /^allowed-tools:/ {
      has_tools=1
      if ($0 ~ /Bash[^(]/ || $0 ~ /Bash$/) { bare_bash=1 }
      next
    }
    inblock && /^---[[:space:]]*$/ {
      if (!has_tools) print FILENAME":"ln": "nm" - missing allowed-tools"
      else if (bare_bash) print FILENAME":"ln": "nm" - bare Bash in allowed-tools (must be scoped, e.g. Bash(pnpm *))"
      inblock=0
    }
  ' $files 2>/dev/null || true)" \
    "Seeded skill missing scoped allowed-tools — add e.g. 'allowed-tools: Bash(pnpm *)' to its frontmatter" \
    "All seeded project skills declare scoped allowed-tools"
}

check_no_unscoped_bash_grant() {
  # An allowed-tools: line that grants bare 'Bash' (not 'Bash(...)') hands the skill unrestricted
  # shell access — the opposite of least-agency. Every Bash grant must be scoped to a command prefix.
  # TIMELESS: OWASP Agentic ASI02 (Tool Misuse) — never grant unscoped Bash.
  header "No unscoped Bash in allowed-tools grants"
  report "$(scan -E '^allowed-tools:.*\bBash\b' 'Bash(')" \
    "Unscoped 'Bash' in allowed-tools — scope it (e.g. Bash(pnpm *), Bash(git *))" \
    "No unscoped Bash grants"
}

check_seeded_skill_paths_are_directories() {
  # A Claude Code skill is a DIRECTORY with SKILL.md as the entrypoint — flat
  # .claude/skills/<name>.md files are silently ignored (flat files are only valid under
  # .claude/commands/). A seeding instruction that writes the flat form ships a skill that never
  # loads, and nothing at scaffold time catches it. Concrete flat paths (next-verify.md,
  # <stack>-verify.md, next-migrate.md, ...) are banned; the generic '<name>.md' placeholder in
  # explanatory prose is allowed — it documents the anti-pattern.
  # ECOSYSTEM-ERA: skill-discovery rule per current Claude Code docs (directory + SKILL.md entrypoint).
  header "Seeded project skills use directory form (.claude/skills/<name>/SKILL.md)"
  # shellcheck disable=SC2016  # the pattern is a regex, not a shell expansion
  if [[ -z "$(scan -E '\.claude/skills/[a-zA-Z<][a-zA-Z<>-]*-verify/SKILL\.md')" ]]; then
    fail "No .claude/skills/<name>-verify/SKILL.md seeding path found anywhere — the check below would scan nothing"
    return
  fi
  report "$(scan -E '\.claude/skills/[a-zA-Z<][a-zA-Z<>-]*-(verify|migrate)\.md')" \
    "Flat .claude/skills/<name>.md seeding path found — skills are directories; use .claude/skills/<name>/SKILL.md (flat files only work under .claude/commands/)" \
    "No flat .claude/skills/<name>.md seeding paths"
}

check_no_toplevel_command_in_hooks() {
  # Hook commands that read the bash command from top-level `d.command` (or Python d.get('command'))
  # instead of `d.tool_input.command` will silently get an empty string — the check never fires.
  # For Bash tool events, the command lives at tool_input.command, not at the top level.
  # TIMELESS: Claude Code hook stdin schema places tool input under tool_input; this is by design.
  header "Top-level d.command access in hook commands (should be d.tool_input.command)"
  local hook_files
  hook_files=$( { template_files | grep '/\.claude/hooks/' | while IFS= read -r f; do grep -l 'tool_input' "$f" || true; done; } || true)
  if [[ -z "$hook_files" ]]; then
    fail "No template hook reads tool_input — the check below would scan no hook"
    return
  fi
  report "$(scan "" 'd\.command\|d\[.command.\]\|d\.get(.command.' 'tool_input' 'audit/implementation')" \
    "Hook reads bash command from top-level d.command — use d.tool_input.command (or d.get('tool_input',{}).get('command','') in Python)" \
    "No top-level d.command access in hook commands"
}

check_hook_command_uses_args_array() {
  # Hook definitions must use Claude Code's exec form: a STRING "command" naming the binary plus
  # an "args" array — "command": "bash", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/x.sh"].
  # Three failure modes, each silent at runtime:
  #   (1) "command": [ ... ] — an array-valued command is not a valid hook; Claude Code skips the
  #       hook without any error, so the guard simply never runs.
  #   (2) A .claude/hooks/ path without the ${CLAUDE_PROJECT_DIR} prefix — hooks execute in
  #       Claude's current working directory, so a relative path breaks as soon as Claude cd's
  #       into a subdirectory. Claude Code substitutes ${CLAUDE_PROJECT_DIR} in command and args.
  #   (3) A shell-string command ("command": "bash .claude/hooks/x.sh") — runs through a shell,
  #       so the path is subject to word-splitting/interpolation; the exec form passes argv
  #       directly with no shell in between.
  # Every "command"/"args" key in skills/ that mentions .claude/hooks/ is a hook definition.
  # TIMELESS: string command + args[] is the documented exec form.
  header "Hook commands use exec form (string command + args[]) with \${CLAUDE_PROJECT_DIR} paths"
  local bad="" m v n f
  # The settings.json bodies are the files in template-settings-ts/ and template-settings-py/; a
  # settings file with no hook definition left would let every pattern below pass on nothing.
  for v in ts py; do
    f="$SKILLS_DIR/scaffold/shared/template-settings-$v/.claude/settings.json"
    n=$(grep -cE '"args"[[:space:]]*:.*\.claude/hooks/' "$f" 2>/dev/null || true)
    [[ "${n:-0}" -ge 1 ]] || bad+="$f: no hook definition found to check"$'\n'
  done
  m=$(scan -E '"command"[[:space:]]*:[[:space:]]*\[')
  [[ -n "$m" ]] && bad+="$m"$'\n'"  ^ array-valued \"command\" is silently ignored by Claude Code — use \"command\": \"bash\", \"args\": [...]"$'\n'
  # shellcheck disable=SC2016  # ${CLAUDE_PROJECT_DIR} is a literal pattern, not an expansion.
  m=$(scan -E '"(command|args)"[[:space:]]*:.*\.claude/hooks/' \
      | sed 's#\${CLAUDE_PROJECT_DIR}/\.claude/hooks/#__OK__#g' | grep -F '.claude/hooks/' || true)
  [[ -n "$m" ]] && bad+="$m"$'\n'"  ^ hook script path must be \${CLAUDE_PROJECT_DIR}/.claude/hooks/... (hooks run in Claude's current dir)"$'\n'
  m=$(scan -E '"command"[[:space:]]*:[[:space:]]*"[^"]*[[:space:]][^"]*\.claude/hooks/')
  [[ -n "$m" ]] && bad+="$m"$'\n'"  ^ shell-string hook command — use exec form: \"command\": \"bash\", \"args\": [\"\${CLAUDE_PROJECT_DIR}/.claude/hooks/x.sh\"]"$'\n'
  # shellcheck disable=SC2016  # ${CLAUDE_PROJECT_DIR} is literal message text
  report "$bad" \
    'Hook command form invalid — use "command": "<bin>", "args": ["${CLAUDE_PROJECT_DIR}/.claude/hooks/<script>"]' \
    "All hook commands use exec form with \${CLAUDE_PROJECT_DIR}-anchored script paths"
}

check_scaffold_seeds_complete_harness() {
  # The shared harness kit (skills/scaffold/shared/harness-kit*.md — an index plus ts/fastapi
  # variant files and the shared enforcement/finalize files) is the single source of truth for the
  # complete harness: all 6 hook events, the permissions.deny secret-Read block,
  # skillListingBudgetFraction, the .claude/hooks/ script bodies, stop_hook_active guard,
  # CONSTITUTION.md, FUTURE.md, harness.json step, .agents symlink, and the shared AGENTS.md tail.
  # Each of the 4 scaffold source-files.md and migrate/general/implementation.md must load the
  # index, the two shared files, and exactly the right variant, and each variant must carry the
  # full per-stack hook set — this keeps the harness enforceable from one kit rather than 5 copies,
  # while a run loads only its own stack's bodies.
  # The hook, lefthook, gitleaks and CI bodies are real files under shared/template*/ (copied by
  # harness-kit.md Step 0 and the Step B3 CI copy), so the body tokens are read from those files and
  # the check fails when an expected file, or the copy instruction itself, is missing.
  # TIMELESS: these are the load-bearing enforcement hooks; their presence is non-negotiable.
  header "Scaffold/migrate templates seed the complete harness"

  local kit_dir="$SKILLS_DIR/scaffold/shared"
  local kit_files=(
    "$kit_dir/harness-kit.md" "$kit_dir/harness-kit-ts.md" "$kit_dir/harness-kit-fastapi.md"
    "$kit_dir/harness-kit-enforcement.md" "$kit_dir/harness-kit-finalize.md"
  )
  # migrate loads the kit from its router (keeps chains at 2 cat hops); Phase 4 seeds the skill.
  local migrate="$SKILLS_DIR/migrate/general/implementation.md"
  local migrate_phase4="$SKILLS_DIR/migrate/general/phase-4-upgrade.md"
  local scaffolds=(
    "$SKILLS_DIR/scaffold/fastapi/source-files.md"
    "$SKILLS_DIR/scaffold/nestjs/source-files.md"
    "$SKILLS_DIR/scaffold/nextjs/source-files.md"
    "$SKILLS_DIR/scaffold/vite-react/source-files.md"
  )
  local kit_tokens=(
    '"PreToolUse"' '"UserPromptSubmit"' '"PostToolUse"'
    '"Stop"' '"SessionStart"'
    'skillListingBudgetFraction' '"Read(.env)"' '"Read(**/.env)"'
    'protect-files.sh' 'block-no-verify.sh' 'user-prompt-guard'
    'stop-checks.sh' 'session-context.sh'
    # Content-authoring token, not just a path reference: every consumer (settings.json,
    # harness.json, protect-files.sh) can point at comment-hygiene-patterns.txt while the kit never
    # authors it, and verify-harness.sh then hard-fails on MISSING for every fresh scaffold.
    '[Ww][Aa][Ss][[:space:]]'
  )
  # Every per-stack variant file must author the full stack-specific set on its own — a run
  # loads exactly one variant, so a token present only in the other variant never reaches it.
  local variant_tokens=(
    '"PreToolUse"' '"UserPromptSubmit"' '"PostToolUse"'
    '"Stop"' '"SessionStart"'
    'skillListingBudgetFraction' '"Read(.env)"'
    '.claude/hooks/protect-files.sh' '.claude/hooks/block-no-verify.sh' '.claude/hooks/user-prompt-guard.'
    '.claude/hooks/post-edit-comment-check.sh' '.claude/hooks/stop-checks.sh'
    'lefthook.yml'
  )
  # Body tokens are read from the one file that must carry them, not from a haystack of every file:
  # a token that survives in some other file must not hide its removal from the file that needs it.
  local file_tokens=(
    "template-ts/.claude/hooks/user-prompt-guard.cjs|AKIA" "template-py/.claude/hooks/user-prompt-guard.py|AKIA"
    "template/.claude/hooks/stop-checks.sh|stop_hook_active"
    "template/.claude/hooks/block-no-verify.sh|--no-verify"
    "template/.claude/hooks/lib-json.sh|node -e" "template/.claude/hooks/lib-json.sh|python3 -I -c"
    "template/.claude/hooks/session-context.sh|CONSTITUTION"
  )
  local missing="" tok f kf all_kit="" v other tdir hay p
  for kf in "${kit_files[@]}"; do
    [[ -f "$kf" ]] || missing+="$kf — file not found"$'\n'
  done
  # Template files every scaffold copies, per tree; the variant trees must each hold the full hook set.
  local shared_files=(
    .claude/hooks/session-context.sh .claude/hooks/skill-usage-log.sh .claude/ci-gates.sh .claude/gates.txt
    .claude/verify-harness.sh .claude/regen-harness.sh .claude/comment-hygiene-patterns.txt
    .claude/hooks/protect-files.sh .claude/hooks/block-no-verify.sh
    .claude/hooks/post-edit-comment-check.sh .claude/hooks/stop-checks.sh .claude/hooks/lib-json.sh
    .lefthook/commit-msg.sh .gitleaks.toml scripts/check-docs.sh
  )
  local variant_files=(lefthook.yml)
  for p in "${shared_files[@]}"; do
    [[ -f "$kit_dir/template/$p" ]] || missing+="$kit_dir/template/$p — template file not found"$'\n'
  done
  for tdir in ts py; do
    for p in "${variant_files[@]}"; do
      [[ -f "$kit_dir/template-$tdir/$p" ]] || missing+="$kit_dir/template-$tdir/$p — template file not found"$'\n'
    done
  done
  [[ -f "$kit_dir/template-ts/.claude/hooks/user-prompt-guard.cjs" ]] || missing+="$kit_dir/template-ts/.claude/hooks/user-prompt-guard.cjs — template file not found"$'\n'
  [[ -f "$kit_dir/template-py/.claude/hooks/user-prompt-guard.py" ]] || missing+="$kit_dir/template-py/.claude/hooks/user-prompt-guard.py — template file not found"$'\n'
  for p in github-ts/.github/workflows/ci.yml github-py/.github/workflows/ci.yml azure/azure-pipelines/protostar-gates.yml \
    azure/azure-pipelines/protostar-code-gates.yml azure/azure-pipelines/protostar-test-gates.yml azure-ts/azure-pipelines.yml azure-py/azure-pipelines.yml; do
    [[ -f "$kit_dir/template-ci/$p" ]] || missing+="$kit_dir/template-ci/$p — template file not found"$'\n'
  done
  for p in template-settings-ts/.claude/settings.json template-settings-py/.claude/settings.json \
    template-late/FUTURE.md template-late/docs/CONSTITUTION.md template-late/docs/harness.md template-late/.claude/skills/skill-audit/SKILL.md.tmpl \
    template-tail/AGENTS-tail.md; do
    [[ -f "$kit_dir/$p" ]] || missing+="$kit_dir/$p — template file not found"$'\n'
  done
  # The copy instruction is anchored on the script's own lines (the SEL lines and the cp loop in
  # tc-copy.sh) and on the call the kit documents, so prose that merely names the trees cannot satisfy it.
  # shellcheck disable=SC2016  # the anchor is literal text, not an expansion
  local cp_line='cp -- "$SK/$t/$p" "$TGT/$dest"'
  # shellcheck disable=SC2016  # the anchors are literal text, not expansions
  if [[ -f "$kit_dir/tc-copy.sh" ]]; then
    for tok in "$cp_line" 'SEL="template template-$V"' 'SEL="template-settings-$V"' 'SEL="template-late"'; do
      grep -qF -- "$tok" "$kit_dir/tc-copy.sh" || missing+="$kit_dir/tc-copy.sh — Step 0 copy instruction missing: $tok"$'\n'
    done
  else
    missing+="$kit_dir/tc-copy.sh — copy script not found"$'\n'
  fi
  if [[ -f "$kit_dir/harness-kit.md" ]]; then
    for tok in 'bash "<skill-dir>/shared/tc-copy.sh" "<target>"' 'PART=base' 'PART=settings' 'PART=late' 'PART=tail' 'template-py' '<skill-dir>/shared'; do
      grep -qF -- "$tok" "$kit_dir/harness-kit.md" || missing+="$kit_dir/harness-kit.md — Step 0 copy instruction missing: $tok"$'\n'
    done
  fi
  # shellcheck disable=SC2016  # the anchors are literal text, not expansions
  if [[ -f "$kit_dir/harness-kit-enforcement.md" ]]; then
    for tok in 'PART=ci' 'CI=none' 'PART=settings' 'PART=late'; do
      grep -qF -- "$tok" "$kit_dir/harness-kit-enforcement.md" || missing+="$kit_dir/harness-kit-enforcement.md — Step B3 CI copy instruction missing: $tok"$'\n'
    done
  fi
  for tok in "${file_tokens[@]}"; do
    f="$kit_dir/${tok%%|*}"
    [[ -f "$f" ]] && { grep -qF -- "${tok#*|}" "$f" || missing+="$f — missing token: ${tok#*|}"$'\n'; }
  done
  if [[ -z "$missing" ]]; then
    all_kit=$(cat "${kit_files[@]}"; { scaffold_template_files | while IFS= read -r f; do cat "$f"; done; } || true)
    for tok in "${kit_tokens[@]}"; do
      grep -qF -- "$tok" <<<"$all_kit" || missing+="$kit_dir/harness-kit*.md + template*/ — missing harness element: $tok"$'\n'
    done
    for v in ts fastapi; do
      tdir=ts; [[ $v == fastapi ]] && tdir=py
      hay=$(cat "$kit_dir/harness-kit-$v.md"; { scaffold_template_files | grep -E "$kit_dir/template(-settings)?-$tdir/" | while IFS= read -r f; do cat "$f"; done; } || true)
      for tok in "${variant_tokens[@]}"; do
        grep -qF -- "$tok" <<<"$hay" || \
          missing+="$kit_dir/harness-kit-$v.md + template-$tdir/ — variant missing harness element: $tok"$'\n'
      done
    done
  fi

  for f in "${scaffolds[@]}" "$migrate"; do
    [[ -f "$f" ]] || { missing+="$f — file not found"$'\n'; continue; }
    # Form-agnostic: matches the absolute path and the <skill-dir>-relative form.
    for kf in harness-kit.md harness-kit-enforcement.md harness-kit-finalize.md; do
      grep -qF "shared/$kf" "$f" || missing+="$f — does not load shared/$kf"$'\n'
    done
    case "$f" in
      */scaffold/fastapi/*) v=fastapi; other=ts ;;
      */scaffold/*) v=ts; other=fastapi ;;
      *) v='' ; other='' ;;
    esac
    if [[ -n "$v" ]]; then
      grep -qF "shared/harness-kit-$v.md" "$f" || missing+="$f — does not load its variant shared/harness-kit-$v.md"$'\n'
      grep -qF "shared/harness-kit-$other.md" "$f" && \
        missing+="$f — loads the other stack's variant shared/harness-kit-$other.md"$'\n'
    else
      # migrate detects the stack at runtime: one <variant-file> cat, with both names spelled out.
      for kf in 'shared/<variant-file>' harness-kit-ts.md harness-kit-fastapi.md; do
        grep -qF -- "$kf" "$f" || missing+="$f — variant loading must name $kf"$'\n'
      done
    fi
    local seeder="$f"
    [[ "$f" == "$migrate" ]] && seeder="$migrate_phase4"
    grep -qF -- '-verify/SKILL.md' "$seeder" || \
      missing+="$seeder — missing stack verify-skill seeding (-verify/SKILL.md)"$'\n'
  done

  report "$missing" \
    "Harness check failed — kit (scaffold/shared/harness-kit*.md + template*/ trees) must contain all universal tokens and each variant the full per-stack set; all 4 scaffolds + the migrate router must load the index, both shared files, and their own variant; each must seed a *-verify/SKILL.md" \
    "Shared harness kit contains all universal tokens; every scaffold/migrate loader loads its own variant"
}

check_migrate_hook_inventory_matches_kit() {
  # migrate/general/phase-4-upgrade.md enumerates the kit's hooks by name in prose (Step 4d),
  # separate from the kit's own authoring blocks — a hook added to the kit without updating
  # that list leaves every migrated project short a hook.
  header "migrate hook inventory matches the harness kit"
  local kit_dir="$SKILLS_DIR/scaffold/shared"
  local migrate="$SKILLS_DIR/migrate/general/phase-4-upgrade.md"
  if [[ ! -d "$kit_dir" || ! -f "$migrate" ]]; then
    fail "Missing $kit_dir or $migrate"
    return
  fi
  local hooks missing="" h
  # The hooks the kit seeds are the files in the template trees' .claude/hooks/ directories.
  hooks=$(scaffold_template_files | grep '/\.claude/hooks/' | sed -E 's#.*/##; s#\.[a-z]+$##' | sort -u || true)
  if [[ -z "$hooks" ]]; then
    fail "No hook files under the template trees' .claude/hooks/ — nothing to compare against migrate's inventory"
    return
  fi
  for h in $hooks; do
    grep -qF -- "$h" "$migrate" || missing+="migrate is missing hook: $h"$'\n'
  done
  grep -qF -- '.claude/comment-hygiene-patterns.txt' "$migrate" || \
    missing+="migrate does not mention .claude/comment-hygiene-patterns.txt"$'\n'
  # Both migrate docs name the template trees and the manifest as the canonical source of a re-sync.
  local doc tok
  for doc in "$migrate" "$SKILLS_DIR/migrate/general/phase-5-health-check.md"; do
    for tok in 'scaffold/shared/template.manifest' 'template-ts/' 'template-py/'; do
      grep -qF -- "$tok" "$doc" 2>/dev/null || missing+="$doc — missing template anchor $tok"$'\n'
    done
  done
  # Phase 4 runs the kit's Step G from the migrate directory, where <skill-dir>/shared does not exist:
  # its Step 4f-3 paragraph must name the copy script through ../scaffold (another paragraph naming it does not count).
  # shellcheck disable=SC2016  # the anchor is literal text with backticks, not an expansion
  grep -qF -- 'a source named `<name>.tmpl` is copied to `<name>`' "$migrate" 2>/dev/null || \
    missing+="$migrate — the Template files paragraph must say a source named <name>.tmpl is copied to <name>"$'\n'
  local step_4f3
  step_4f3=$(awk '/^\*\*Step 4f-3[: ]/ { on = 1; next } /^\*\*Step / { on = 0 } on' "$migrate" 2>/dev/null || true)
  grep -qF -- '<skill-dir>/../scaffold/shared/tc-copy.sh' <<<"$step_4f3" || \
    missing+="$migrate — Step 4f-3 must name <skill-dir>/../scaffold/shared/tc-copy.sh"$'\n'
  for tok in 'scaffold/shared/template-settings-ts/' 'scaffold/shared/template-late/'; do
    grep -qF -- "$tok" "$migrate" 2>/dev/null || missing+="$migrate — missing template anchor $tok"$'\n'
  done
  # The Step B3 runs of the copy script (PART=ci, CI=github, azure or none) assume Step 0 ran, so each doc that describes
  # them states that they are scaffold-only and that a migration copies the CI file by hand.
  # Each anchor is a phrase that appears once in its file, so a later mention of the same word cannot
  # stand in for the note.
  local note_docs=(
    "$migrate|runs of the copy script are scaffold-only"
    "$SKILLS_DIR/migrate/general/phase-5-health-check.md|runs of the copy script are scaffold-only"
    "$kit_dir/harness-kit-enforcement.md|runs of the copy script are scaffold-only"
  )
  local entry
  for entry in "${note_docs[@]}"; do
    grep -qF -- "${entry#*|}" "${entry%%|*}" 2>/dev/null || missing+="${entry%%|*} — missing the scaffold-only note"$'\n'
  done
  report "$missing" \
    "migrate's hook/file inventory has drifted from the template trees — update skills/migrate/general/phase-4-upgrade.md Step 4d" \
    "migrate's phase-4 names every hook file in the template trees' .claude/hooks/ and the .claude/comment-hygiene-patterns.txt path"
}

check_duplicated_iam_blocks_match() {
  # The AWS IAM session/config modules exist in two independently-loaded flows: the add-database
  # leaf that installs them and the migrate-database leaf that retrofits them.
  # Deduplicating by cross-catting is the wrong trade here — the add leaves are long
  # from-scratch install guides, so a migrate flow would pay their full token cost to reuse ~70
  # lines, and risks re-running the install steps. Duplicating the block costs nothing at runtime
  # (each flow loads exactly one copy) and only risks silent drift — which this check removes.
  # The add leaf is canonical; the migrate copy must match it byte for byte. Security-critical:
  # these blocks carry sslmode=verify-full / rejectUnauthorized + CA-bundle settings, where a
  # one-sided edit silently downgrades TLS on the migrate path only.
  # TIMELESS: enforces the invariant, not any particular stack version.
  header "Duplicated IAM session/config blocks match their canonical source"
  if ! have_python; then
    pass "skipped (python3 not available)"
    return
  fi
  local out
  out=$(python3 - "$SKILLS_DIR" "$(dirname "${BASH_SOURCE[0]}")/check-fences.py" <<'PY'
import importlib.util, os, sys
skills, cf_path = sys.argv[1], sys.argv[2]
root = os.path.dirname(os.path.abspath(skills))

# check-fences.py owns the moved.d row format, the fence heading and the fence-opening rule; load it
# rather than re-implement them, and leave no bytecode behind in scripts/.
sys.dont_write_bytecode = True
spec = importlib.util.spec_from_file_location("check_fences", cf_path)
cf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(cf)

# Each pair is (label, canonical side, copy side). A side is (markdown file, anchor line, fence
# language, index). The anchor line gives the heading; the index is the fence's index under that
# heading in tests/golden/fences/*.tsv. A fence that lives in a template file resolves through its
# row in tests/golden/fences/moved.d/*.tsv (key: skills/<file>, heading, index). A fence still in the
# markdown is the live fence whose rank among the heading's live fences equals the index's rank
# among its unmapped indexes, as check-fences.py pairs them.
PAIRS = [
    ("FastAPI IAM session.py",
     ("add/database/python/sqlalchemy-iam.md", "### A4. Create `src/database/session.py`", "python", 0),
     ("migrate/database/fastapi.md", "### Step 2 — Replace `src/database/session.py`", "python", 0)),
    ("FastAPI IAM alembic/env.py",
     ("add/database/python/sqlalchemy-iam.md", "### A6. Update `alembic/env.py`", "python", 0),
     ("migrate/database/fastapi.md", "### Step 4 — Update `alembic/env.py`", "python", 0)),
    ("NestJS IAM KyselyService",
     ("add/database/typescript/nestjs-kysely-iam.md", "Replace the entire contents of `kysely.service.ts` with:", "typescript", 0),
     ("migrate/database/nestjs.md", "### Step 4 — Create `src/database/kysely.service.ts` (IAM variant)", "typescript", 0)),
    ("NestJS IAM envSchema fields",
     ("add/database/typescript/nestjs-kysely-iam.md", "Add IAM fields to `envSchema`", "typescript", 1),
     ("migrate/database/nestjs.md", "### Step 10 — Update `src/config/env.config.ts`", "typescript", 0)),
    ("NestJS IAM serviceConfig mapping",
     ("add/database/typescript/nestjs-kysely-iam.md", "Then map the validated fields into `serviceConfig`", "typescript", 2),
     ("migrate/database/nestjs.md", "Then map the validated fields into `serviceConfig`", "typescript", 1)),
]

def read_text(path):
    """Return (text, problem): the file's text with its line endings kept, or why it could not be read."""
    try:
        with open(path, encoding="utf-8", newline="") as fh:
            return fh.read(), None
    except FileNotFoundError:
        return None, "not found"
    except (OSError, UnicodeDecodeError):
        return None, "unreadable or not UTF-8"

def dedent(lines, n):
    return "".join((l[n:] if l[:n] == " " * n else l.lstrip(" ")) + "\n" for l in lines)

def fences(text):
    """Return ([(heading, start line, opener indent, lang, body lines)], heading of each line, lines).

    Opening and closing follow check-fences.py: an opener is indented by at most 3 spaces, or sits
    0 to 3 spaces past the content column of the list item above it, and carries 3+ backticks or
    tildes; a closer is the same character, at least as long, with nothing else on the line.
    """
    lines = text.split("\n")
    out, heading, cur, per_line, list_col = [], "(top)", None, [], None
    for n, raw in enumerate(lines):
        line = raw.rstrip("\r")
        if cur is None:
            m = cf.OPEN.match(line)
            if m and not (m.group(2)[0] == "`" and "`" in m.group(3)):
                indent = len(m.group(1))
                if indent <= 3 or (list_col is not None and list_col <= indent <= list_col + 3):
                    info = m.group(3).split()
                    lang = (info[0] if info else "-").lower().split("{")[0]
                    cur = [heading, n, indent, lang, [], m.group(2)[0], len(m.group(2))]
                    per_line.append(heading)
                    continue
            h = cf.HEADING.match(line)
            if h:
                heading, list_col = h.group(1).replace("\t", " "), None
            else:
                li = cf.LIST_ITEM.match(line)
                if li:
                    list_col = len(li.group(1)) + len(li.group(2)) + len(li.group(3))
                elif line.strip() and not line.startswith(" "):
                    list_col = None
        else:
            s = line.strip()
            if s and set(s) == {cur[5]} and len(s) >= cur[6]:
                out.append(tuple(cur[:5]))
                cur = None
            else:
                cur[4].append(raw)
        per_line.append(heading)
    return out, per_line, lines

def resolve(side, moved):
    """Return (text, problem): the side's fence body without its indent, or why it could not be read."""
    md, anchor, lang, index = side
    text, why = read_text(skills + "/" + md)
    if text is None:
        return None, "%s %s" % (md, why)
    found, per_line, lines = fences(text)
    at = next((n for n, l in enumerate(lines) if anchor in l), None)
    if at is None:
        return None, "anchor/fence not found in %s (%r)" % (md, anchor)
    heading = per_line[at]
    row = moved.get(("skills/" + md, heading, index))
    live = [f for f in found if f[0] == heading and f[3] not in cf.SHELL_TAGS]
    mapped_idx = {i for (f, h, i) in moved if f == "skills/" + md and h == heading}
    # The heading keeps exactly its unmapped snapshot fences; a mapped fence still in the markdown (or
    # an added one) breaks that count.
    want = snapshot.get(("skills/" + md, heading), 0) - len(mapped_idx)
    if snapshot.get(("skills/" + md, heading)) and len(live) != want:
        return None, "%s holds %d fence(s) under %r where the snapshot and moved.d leave %d (a mapped fence still in the markdown?)" % (md, len(live), heading, want)
    if row is None:
        unmapped = [i for i in range(len(live) + len(mapped_idx)) if i not in mapped_idx]
        if index not in unmapped or unmapped.index(index) >= len(live):
            return None, "anchor/fence not found in %s (%r): no fence under %r and no moved.d row for index %d" % (md, anchor, heading, index)
        _, _, indent, flang, blines = live[unmapped.index(index)]
        if flang != lang:
            return None, "fence %d under %r in %s is %s, expected %s" % (index, heading, md, flang, lang)
        body = dedent(blines, indent)
    else:
        tpl, indent, src = row
        parts = tpl.split("/")
        if parts[0] != "skills" or ".." in parts or "" in parts or not any(q.startswith("template") for q in parts[1:-1]):
            return None, "moved.d row (%s) maps %s outside a template* directory of skills/" % (src, tpl)
        if cf.symlink_in_chain(root, tpl):
            return None, "moved.d row (%s) maps %s through a symlink" % (src, tpl)
        # The file holds the fence body without its indent; the row's indent=N only re-adds it for hashing.
        data, why = read_text(os.path.join(root, tpl))
        if data is None:
            return None, "mapped file %s (moved.d row %s) %s" % (tpl, src, why)
        if data and not data.endswith("\n"):
            return None, "mapped file %s must end in a newline" % tpl
        body = data
        md = tpl
    if not body.strip():
        return None, "%s is empty" % md
    return body, None

gdir = os.path.join(root, "tests", "golden", "fences")
moved, snapshot = {}, {}
try:
    for src, f, h, i, tpl, ind in cf.read_moved(gdir):
        if (f, h, i) in moved:
            print("moved.d: %s :: %s :: %d is mapped twice (%s and %s)" % (f, h, i, moved[(f, h, i)][2], src))
        moved[(f, h, i)] = (tpl, ind, src)
    for skill in cf.SKILLS:
        tsv = os.path.join(gdir, skill + ".tsv")
        if os.path.isfile(tsv):
            for _digest, f, h, _i, _lang in cf.read_rows(tsv, (5,)):
                snapshot[(f, h)] = snapshot.get((f, h), 0) + 1
except (OSError, ValueError) as e:
    print("moved.d or the fence snapshot is unreadable: %s" % e)

for label, canon, copy in PAIRS:
    a, pa = resolve(canon, moved)
    b, pb = resolve(copy, moved)
    if pa:
        print("%s: canonical %s" % (label, pa))
    elif pb:
        print("%s: copy %s" % (label, pb))
    elif a != b:
        print("%s: %s has drifted from canonical %s" % (label, copy[0], canon[0]))
PY
)
  report "$out" \
    "Duplicated IAM block drifted — the add/ leaf is canonical; re-copy it into the migrate/ leaf" \
    "All duplicated IAM blocks match their canonical source"
}

check_yaml_fences_parse() {
  # A seeded lefthook.yml/ci.yml is authored as a ```yaml fence in prose docs — nothing else
  # ever parses it before it reaches a real project. A shell variable assignment that spans
  # physical lines inside a `run: |` block scalar silently breaks YAML indentation rules
  # without any syntax error in the shell itself, so this must parse the fence content, not
  # just lint the shell inside it. The lefthook and CI files are real files in the
  # template trees and are parsed as files; a tree with no yaml file at all fails rather than passing on nothing.
  # TIMELESS: catches this bug class regardless of cause.
  header "Seeded \`\`\`yaml fences and template yaml files parse as valid YAML"
  if ! have_python || ! python3 -c 'import yaml' >/dev/null 2>&1; then
    if [[ "${CI:-}" == true ]]; then
      fail "python3/PyYAML not available in CI — the yaml fences and template yaml files went unparsed"
    else
      pass "skipped (python3/PyYAML not available)"
    fi
    return
  fi
  local out
  out=$(template_files | grep -E '\.(yml|yaml)$' | python3 -c '
import sys, yaml
tpl = 0
for p in sys.stdin.read().split("\n"):
    if not p:
        continue
    tpl += 1
    try:
        list(yaml.safe_load_all(open(p, encoding="utf-8").read()))
    except Exception as e:
        print(f"{p}: {str(e).splitlines()[0]}")
if tpl == 0:
    print("no yaml files under any template tree — nothing was parsed")
' || true
  python3 - "$SKILLS_DIR" <<'PY'
import os, sys, yaml
root = sys.argv[1]
for dp, _, fs in os.walk(root):
    for f in fs:
        if not f.endswith('.md'): continue
        p = os.path.join(dp, f)
        lines = open(p, encoding='utf-8').read().split('\n')
        i = 0
        while i < len(lines):
            if lines[i].strip() != '```yaml':
                i += 1
                continue
            start = j = i + 1
            while j < len(lines) and lines[j].strip() != '```':
                j += 1
            try:
                list(yaml.safe_load_all('\n'.join(lines[start:j])))
            except Exception as e:
                print(f"{p}:{start+1}-{j}: {str(e).splitlines()[0]}")
            i = j + 1
PY
)
  report "$out" \
    "Seeded yaml fence(s) or template yaml file(s) fail to parse — check block-scalar (run: |) indentation" \
    "All seeded yaml fences and template yaml files parse"
}

check_no_absolute_plugin_path() {
  # References load via the <skill-dir> placeholder (the tool-provided skill directory at invocation),
  # never an absolute install path, and never ${CLAUDE_SKILL_DIR} (empty in agent-run bash — only
  # populated for CC !-injection, not the agent-run cat blocks used here). See CONVENTIONS.md §1.
  # TIMELESS: skills must be portable across Agent-Skills tools; the install path is never hardcoded.
  header "No absolute plugin-path or \${CLAUDE_SKILL_DIR} references"
  report "$(scan -E 'plugins/marketplaces/(protostar|templatecentral)|CLAUDE_SKILL_DIR' 'CONVENTIONS.md')" \
    "Use the <skill-dir> placeholder (CONVENTIONS.md §1), not an absolute plugin path or \${CLAUDE_SKILL_DIR}." \
    "No absolute plugin-path / \${CLAUDE_SKILL_DIR} references (all use <skill-dir>)"
}

check_skilldir_refs_resolve() {
  # Every concrete <skill-dir>/<path> reference must resolve to a real file, so the cat-routing
  # contract (CONVENTIONS §1/§8 "every reference file referenced in a cat command actually exists")
  # cannot silently break when a ref file is moved or renamed. Placeholder refs (containing <, >, or |
  # — e.g. <skill-dir>/<stack>/source-files.md) are skipped. TIMELESS: this is the core load mechanism.
  header "<skill-dir> references resolve to real files"
  if ! have_python; then
    pass "skipped (python3 not available)"
    return
  fi
  local out
  out=$(python3 - "$SKILLS_DIR" <<'PY'
import os, re, sys
root = sys.argv[1]
def owning(p):
    d = os.path.dirname(p)
    while d.startswith(root):
        if os.path.exists(os.path.join(d, "SKILL.md")): return d
        nd = os.path.dirname(d)
        if nd == d: break
        d = nd
    return None
# Tight char class: matches a concrete path and stops cleanly at backtick/quote/paren/space and
# at placeholder markers (<stack>, <path>, |), so doc placeholders are skipped without a filter.
tok = re.compile(r'<skill-dir>(/[A-Za-z0-9._/*{}-]+)')
for dp, _, fs in os.walk(root):
    for f in fs:
        if not f.endswith('.md'): continue
        p = os.path.join(dp, f)
        try: t = open(p, encoding='utf-8').read()
        except Exception: continue
        base = owning(p)
        if not base: continue
        for m in tok.finditer(t):
            rel = m.group(1).lstrip('/')
            if not os.path.exists(os.path.join(base, rel)):
                print(p + ': <skill-dir>/' + rel)
# The copy instructions must exist and name every template tree, so a deleted instruction is not
# mistaken for "no broken references".
need = {
    "scaffold/shared/harness-kit.md": ["PART=base", "PART=tail", "<skill-dir>/shared/tc-copy.sh", "<skill-dir>/shared"],
    "scaffold/shared/tc-copy.sh": ['cp -- "$SK/$t/$p" "$TGT/$dest"', 'SEL="template template-$V"', 'SEL="template"', 'SEL="template-agents"', 'SEL="template-late"', 'SEL="template-settings-$V"', 'SEL="template-ci/github-$V"', 'SEL="template-ci/azure template-ci/azure-$V"', "settings | late | tail)", "stack | agents)", "none) SEL= ;;", '[ "$PART" = ci ] && [ "$CI" = none ]'],
    "scaffold/shared/harness-kit-enforcement.md": ["PART=ci", "CI=none", "PART=settings", "PART=late"],
    "scaffold/nextjs/source-files.md": ["PART=stack", "PART=base", "PART=agents", "STACK=nextjs", "<skill-dir>/nextjs/template.manifest", "<skill-dir>/nextjs/template-agents/"],
    "scaffold/nestjs/source-files.md": ["PART=stack", "PART=base", "PART=agents", "STACK=nestjs", "<skill-dir>/nestjs/template.manifest", "<skill-dir>/nestjs/template-agents/"],
    "scaffold/vite-react/source-files.md": ["PART=stack", "PART=base", "PART=agents", "STACK=vite-react", "<skill-dir>/vite-react/template.manifest", "<skill-dir>/vite-react/template-agents/"],
    "scaffold/fastapi/source-files.md": ["PART=stack", "PART=base", "PART=agents", "STACK=fastapi", "<skill-dir>/fastapi/template.manifest", "<skill-dir>/fastapi/template-agents/"],
}
for rel, toks in need.items():
    try: t = open(os.path.join(root, rel), encoding='utf-8').read()
    except OSError:
        print(rel + ': file not found'); continue
    for tok in toks:
        if tok not in t: print(rel + ': copy instruction ' + tok + ' missing')
# The CI=none branch of tc-copy.sh must stay a no-op: it keeps .claude/ci-gates.sh. Allow-list: the body holds only comments, blank lines, plain echo lines (no expansion, no redirect but a trailing >&2) and a final exit 0. Any other command, call, redirect or nested block fails.
try: cp = open(os.path.join(root, "scaffold/shared/tc-copy.sh"), encoding='utf-8').read().split('\n')
except OSError: cp = []
head = '[ "$PART" = ci ] && [ "$CI" = none ]'
want = 'if ' + head + '; then'
at = [n for n, l in enumerate(cp) if l.strip() == want]
other = [l.strip() for l in cp if head in l and l.strip() != want and not l.lstrip().startswith('#')]
for l in other:
    print('scaffold/shared/tc-copy.sh: a line other than the CI=none branch head names its condition: ' + l)
# Allow-list for every other line that reads CI: a second early exit written in any other form (a reordered test, a case arm, a [ ... ] && exit) fails here, not only one with the exact head text.
ci_ok = [r'CI=\$\{TC_CI-\}', r'\[ -z "\$CI" \] \|\| stop "TC_CI must stay empty [^"]*"', r'case "\$CI" in', r'\*. stop "unknown CI [^"]*" ;;']
span = set()
if len(at) == 1:
    j = at[0]
    while j < len(cp) and cp[j] != cp[at[0]][:len(cp[at[0]]) - len(cp[at[0]].lstrip())] + 'fi': j += 1
    span = set(range(at[0], j + 1))
for n, l in enumerate(cp):
    if n in span or l.lstrip().startswith('#') or not re.search(r'\bCI\b', l): continue
    if not any(re.fullmatch(r'\s*' + ok + r'\s*', l) for ok in ci_ok):
        print('scaffold/shared/tc-copy.sh: a line reads CI outside the allowed forms (a second CI=none exit must not hide here): ' + l.strip())
if len(at) != 1:
    print('scaffold/shared/tc-copy.sh: the CI=none branch head must appear exactly once, as ' + want + ' (found ' + str(len(at)) + ')')
else:
    ind = cp[at[0]][:len(cp[at[0]]) - len(cp[at[0]].lstrip())]
    body, closed = [], False
    for l in cp[at[0] + 1:]:
        if l == ind + 'fi': closed = True; break
        body.append(l)
    if not closed:
        print('scaffold/shared/tc-copy.sh: the CI=none branch has no closing fi')
    else:
        live = [l.strip() for l in body if l.strip() and not l.lstrip().startswith('#')]
        for l in live:
            if not (re.fullmatch(r'echo "[^"$`\\]*"( >&2)?', l) or l == 'exit 0'):
                print('scaffold/shared/tc-copy.sh: the CI=none branch may hold only echo and exit 0: ' + l)
        if not live or live[-1] != 'exit 0':
            print('scaffold/shared/tc-copy.sh: the CI=none branch must end with exit 0')
PY
)
  report "$out" \
    "Broken <skill-dir> reference(s) — target file does not exist (CONVENTIONS §8)" \
    "All concrete <skill-dir> references resolve"
}

check_ref_header_prereq_suffix() {
  # CONVENTIONS §4: a ref file's prereq must state how it is loaded — ending with
  # "— it is loaded at runtime by the protostar:<skill> skill" (or noting it is a
  # de-registered agent utility). The bare "Do not invoke this file directly." form tends to
  # drift back in; this locks the full form so routing intent stays self-documenting. TIMELESS.
  header "Ref-header prereq carries the §4 'loaded at runtime by' clause"
  local bad
  # shellcheck disable=SC2016  # awk program passed through find -exec.
  bad=$(find "$SKILLS_DIR" -name '*.md' -exec awk '
    function flush() { if (f != "" && ref && prereq && !ok) print f }
    FNR == 1 { flush(); f = FILENAME; ref = prereq = ok = 0 }
    FNR <= 6 {
      if (index($0, "<!-- ref:")) ref = 1
      if (index($0, "prereq:")) prereq = 1
      if (index($0, "loaded at runtime by the protostar:") \
          || tolower($0) ~ /de-registered|agent utilit|catted directly/) ok = 1
    }
    END { flush() }' {} + 2>/dev/null)
  report "$bad" \
    "Ref-header prereq missing the §4 'loaded at runtime by the protostar:<skill> skill' clause" \
    "All ref-header prereqs carry the §4 'loaded at runtime by' clause"
}

check_owasp_llm_sections_complete() {
  # add/ai-security/implementation.md must cover all 10 OWASP LLM Top 10 v2.0 sections.
  # A missing section leaves a gap in AI security guidance — agents won't know to guard against it.
  # TIMELESS: LLM01-LLM10 are stable section names; the guidance may evolve but the structure is fixed.
  header "OWASP LLM Top 10 v2.0 completeness in ai-security skill"
  local ai_sec="$SKILLS_DIR/add/ai-security/implementation.md"
  if [[ ! -f "$ai_sec" ]]; then
    fail "add/ai-security/implementation.md not found"
    return
  fi
  local present missing="" n f
  # The sections may sit in implementation.md or in a ref file split out beside it; template trees
  # (copied content, not guidance) never count.
  present=$({ ref_md_files | awk -v p="$SKILLS_DIR/add/ai-security/" 'index($0, p) == 1' \
    | while IFS= read -r f; do grep -o '### LLM[0-9][0-9]' "$f" || true; done; } || true)
  for n in 01 02 03 04 05 06 07 08 09 10; do
    [[ "$present" == *"### LLM${n}"* ]] || missing+=" LLM${n}"
  done
  if [[ -n "$missing" ]]; then
    fail "add/ai-security/implementation.md is missing OWASP LLM Top 10 sections:$missing"
  else
    pass "All LLM01-LLM10 sections present"
  fi
}

check_no_bare_nextjs_route_handlers() {
  # Next.js scaffold wires check-route-logging.mjs into `pnpm check`, which fails the build
  # on any bare `export async function GET/POST/...` App Router handler — every skill example
  # must wrap handlers in withLogging() (the pattern add/endpoint/nextjs.md documents).
  # TIMELESS: tied to the scaffold's own enforced convention (scripts/check-route-logging.mjs).
  header "Bare Next.js route handler exports (must be wrapped in withLogging)"
  report "$(scan -E 'export[[:space:]]+(async[[:space:]]+)?function[[:space:]]+(GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS)[[:space:]]*\(' \
    'check-route-logging' 'audit/implementation' 'nextjs-backend-extraction')" \
    "Bare Next.js route handler export — wrap it in withLogging() (see add/endpoint/nextjs.md); pnpm check's check-route-logging.mjs fails the build on this pattern" \
    "No bare Next.js route handler exports"
}

check_no_husky() {
  # The git-hook layer is lefthook (harness-kit Step B2) — the single source for ALL stacks,
  # since it installs from Node OR Python (Husky is Node-only and cannot run in a FastAPI scaffold).
  # A stray husky reference means a scaffold drifted back to a contradictory dual-hook setup.
  # TIMELESS: lefthook is the harness design SSOT.
  header "No husky references (lefthook is the git-hook SSOT)"
  local lf
  for lf in template-ts template-py; do
    [[ -f "$SKILLS_DIR/scaffold/shared/$lf/lefthook.yml" ]] || { fail "Missing $SKILLS_DIR/scaffold/shared/$lf/lefthook.yml — the lefthook layer this check protects is gone"; return; }
  done
  report "$(scan "" 'husky')" \
    "husky reference found — the git-hook layer is lefthook (harness-kit Step B2). Remove husky." \
    "No husky references (lefthook only)"
}

check_lefthook_prepare_has_fallback() {
  # lefthook's "install" CLI command has no graceful skip when .git is absent (verified against
  # lefthook's own Go source — unlike husky, which checks existsSync('.git') and no-ops). Every
  # TS scaffold's Dockerfile `deps` stage runs `pnpm i`/`npm ci` before `.git` exists in the build
  # context (dockerignored), which fires the "prepare" script and hard-fails the install unless it
  # tolerates a non-zero exit. A bare "lefthook install" prepare script (missing `|| true`) breaks
  # every Docker build derived from it.
  # TIMELESS: lefthook's install-command behavior is a fixed property of the tool, not ecosystem drift.
  header "lefthook prepare script has Docker-safe fallback"
  if [[ -z "$(scan "" '"prepare":')" ]]; then
    fail "No \"prepare\" script found in any skill file — the check below would scan nothing"
    return
  fi
  report "$(scan "" '"prepare":[[:space:]]*"lefthook install"')" \
    "prepare script runs bare 'lefthook install' with no fallback — breaks Docker builds (.git absent in build context). Use \"lefthook install || true\"." \
    "All lefthook prepare scripts tolerate a missing .git"
}

# posttooluse_files_running <ERE> — files whose "PostToolUse" block (next 15 lines) matches ERE.
posttooluse_files_running() {
  local file
  while IFS= read -r file; do
    [[ -n "$file" ]] || continue
    grep -qE -- "$1" < <(grep -A15 '"PostToolUse"' "$file" 2>/dev/null) && echo "$file"
  done < <(grep -rl '"PostToolUse"' "$SKILLS_DIR/" 2>/dev/null | grep -v 'audit/implementation' || true)
  return 0
}

# have_posttooluse — succeed when any skill file defines a "PostToolUse" hook, so the two checks
# that read those definitions cannot pass on nothing.
have_posttooluse() { [[ -n "$(grep -rl '"PostToolUse"' "$SKILLS_DIR/" 2>/dev/null | grep -v 'audit/implementation' || true)" ]]; }

check_no_postToolUse_full_test_suite() {
  # PostToolUse hooks are feedback-only and cannot block execution.
  # Full test suites (pnpm test, pytest, etc.) belong in Stop hooks, not PostToolUse.
  # Running tests on every file edit is slow and masks real TypeScript feedback.
  # TIMELESS: PostToolUse semantic is feedback-only by design in Claude Code.
  header "Full test suite in PostToolUse hook"
  have_posttooluse || { fail "No \"PostToolUse\" hook definition found in any skill file — nothing to check"; return; }
  report "$(posttooluse_files_running '"(pnpm test|pytest|npm test|yarn test)')" \
    "Full test suite in PostToolUse — use Stop hook for tests; PostToolUse should run tsc --noEmit only" \
    "No full test suite in PostToolUse hook"
}

check_no_bare_pytest_invocation() {
  # A bare `pytest ...` invocation resolves via PATH — if the caller's shell doesn't have the
  # project .venv activated, it silently runs a different/system pytest or fails with
  # "command not found." `python -m pytest` always resolves via the active Python, matching
  # the `python -m pyright` convention used everywhere else in the FastAPI skills.
  # TIMELESS: tied to the venv-based invocation convention (skills/test/implementation.md).
  header "Bare pytest invocation (must use python -m pytest)"
  report "$(scan -E '(^|[^-.a-zA-Z])pytest[[:space:]]+(test/|-[a-zA-Z])' 'python -m pytest' 'audit/implementation')" \
    "Bare 'pytest ...' invocation — use 'python -m pytest' so it resolves via the active venv (see skills/test/implementation.md)" \
    "No bare pytest invocation"
}

# ── ECOSYSTEM-ERA ──────────────────────────────────────────────────────────────

check_no_version_pins() {
  # SSOT policy: version pins belong only in .claude/rules/*.md, not in SKILL.md files.
  # Catches: scoped npm pins (@org/pkg@version), unscoped npm pins (pkg@X.Y.Z),
  # and Python exact pins (pkg==X.Y). Exclusions:
  #   shadcn@latest: the official shadcn CLI invocation, not a dependency pin
  #   protostar: schema markers (<!-- protostar: stack@X.Y.Z -->)
  #   "packageManager" field: corepack requires an exact version in this field by design
  #   import-linter==X.Y.Z: the seeded layer contract reads its semantics from the version, so a later release must not change it unseen; versions.txt records it
  #   uv==X.Y.Z: the one exact Python pin (the seeded Dockerfile, CI and docs install uv itself); versions.txt records it and check-versions.sh enforces every copy
  #   ":<space>stack@version" prose (drift-check example output, schema version references)
  # REVISIT: if the SSOT policy changes, remove this check.
  header "Version pins in skills (SSOT)"
  report "$( {
      scan "" '@[a-zA-Z][a-zA-Z0-9_/@-]*@[0-9^~><]'
      echo
      scan -E '[a-zA-Z0-9_-]+@[0-9]+\.[0-9]+\.[0-9]+' 'templateCentral:' '"packageManager"' \
        | grep -vE ':[[:space:]]+[a-zA-Z][a-zA-Z0-9_-]*@[0-9]' || true
      echo
      scan -E '[a-zA-Z0-9_-]+[=]{2}[0-9]+\.[0-9]+'
    } | grep -v '^$' | sort -u | grep -v 'shadcn@latest' | grep -vE '[^a-zA-Z0-9_-]uv==[0-9]' | grep -vE '^[^:]*requirements-dev\.txt:[0-9]+:import-linter==[0-9]' || true)" \
    "Version pins found — move floors/pins to .claude/rules/*.md" \
    "No version pins in skills"

  # The template package.json files carry caret floors, so a dependency written as an exact
  # "name": "X.Y.Z" is an unreviewed pin. eslint-plugin-sonarjs and jscpd are the exact pins by design
  # (sonarjs: its enabled-rule set changes across minor versions; jscpd: the CI duplication gate pins
  # the same version, so a local run and CI measure alike).
  # eslint-plugin-no-unsanitized: its rule set decides which sinks fail the lint, so a later minor must not change it unseen.
  # eslint-plugin-jsx-a11y: its recommended set decides which accessibility rules fail the lint, so a later minor must not change it unseen.
  # nestjs-zod: an exact pin keeps a later 5.x from changing behaviour unseen.
  # @vitest/eslint-plugin: its rule set decides which test shapes fail the lint, so a later minor must not change it unseen.
  header "Template package.json dependencies use floors, not exact pins"
  local pj pins="" n=0
  while IFS= read -r pj; do
    n=$((n + 1))
    pins+=$(grep -nE '^[[:space:]]+"[^"]+":[[:space:]]*"[0-9]+\.[0-9]+\.[0-9]+"' "$pj" \
      | grep -vE '"(version|packageManager|eslint-plugin-sonarjs|eslint-plugin-no-unsanitized|eslint-plugin-jsx-a11y|jscpd|nestjs-zod|@vitest/eslint-plugin)"' | sed "s#^#$pj:#" || true)
  done < <(template_files | grep '/package\.json$' || true)
  [[ "$n" -gt 0 ]] || pins="no template package.json found — nothing to check"
  report "$pins" \
    "Exact dependency pin in a template package.json — use a caret floor aligned with .claude/rules/*.md (eslint-plugin-sonarjs, eslint-plugin-no-unsanitized, jscpd, eslint-plugin-jsx-a11y, @vitest/eslint-plugin and nestjs-zod are the only exact pins)" \
    "Template package.json dependencies use floors (eslint-plugin-sonarjs, jscpd and nestjs-zod exact by design)"

  # A floor written as prose (≥X.Y outside a fence and outside inline code) restates a rule that
  # .claude/rules/*.md owns, and drifts when the floor moves. Install commands and requirement lines
  # sit in a fence or in backticks and are not matched.
  header "Version floors in skill prose (SSOT: .claude/rules)"
  local prose
  # shellcheck disable=SC2016  # the awk program is single-quoted on purpose
  prose=$(find "$SKILLS_DIR" -name '*.md' ! -path '*/template/*' ! -path '*/template-*/*' -print0 2>/dev/null \
    | xargs -0 awk '
        FNR == 1 { infence = 0 }
        /^ {0,3}(```|~~~)/ { infence = !infence; next }
        infence { next }
        { line = $0; gsub(/`[^`]*`/, "", line); if (line ~ /≥ ?[0-9]+\.[0-9]+/) print FILENAME ":" FNR ": " $0 }
      ' 2>/dev/null || true)
  report "$prose" \
    "Version floor in skill prose — state it in .claude/rules/<stack>.md and point there (install lines in a fence or backticks are fine)" \
    "No version floors in skill prose"
}

check_no_bcrypt() {
  # Project standard is argon2id (OWASP/NIST SP 800-63B recommendation).
  # REVISIT: if the project standard changes, update this check.
  # audit/implementation.md is excluded — it references bcrypt in its own checklist items.
  header "bcrypt references"
  report "$(scan "" '\bbcrypt\b' 'audit/implementation')" \
    "bcrypt found — project standard is argon2id" \
    "No bcrypt references"
}

check_no_deprecated_zod_flatten() {
  # Zod v4 deprecated error.flatten() — use z.flattenError(error) instead.
  # REVISIT: if the project ever drops to Zod v3, remove this check.
  # audit/implementation.md is excluded — it references .flatten() in its own checklist items.
  header "Deprecated Zod .flatten()"
  report "$(scan "" '\.flatten()' 'audit/implementation')" \
    ".flatten() is deprecated in Zod v4 — use z.flattenError()" \
    "No deprecated .flatten() calls"
}

check_no_middleware_ts() {
  # Next.js 16 replaced middleware.ts with proxy.ts for auth/proxy patterns.
  # REVISIT: if Next.js reintroduces middleware.ts, remove or adjust this check.
  # Excluded files are meta-documents (audit checklist, migration guide) and the Next.js AGENTS.md
  # seed, which legitimately reference middleware.ts to explain the deprecation. The exclusion
  # names that one template file, so every other template file is still scanned.
  header "middleware.ts references"
  report "$(scan "" 'middleware\.ts' 'audit/implementation' 'migrate/general/phase-4-upgrade' 'scaffold/nextjs/template-agents/AGENTS\.md')" \
    "middleware.ts found — Next.js 16 uses proxy.ts" \
    "No middleware.ts references"
}

check_no_pragma_or_expires_headers() {
  # Pragma: no-cache and Expires: 0 are HTTP/1.0 relics — deprecated in HTTP/1.1+.
  # Cache-Control is sufficient. These headers add noise without benefit.
  # REVISIT: if a target environment requires HTTP/1.0 compat, reconsider.
  header "Deprecated HTTP/1.0 cache headers"
  report "$(scan -E 'Pragma: no-cache|Expires: 0')" \
    "Deprecated HTTP/1.0 headers found — Cache-Control is sufficient" \
    "No deprecated HTTP/1.0 cache headers"
}

check_no_jest_apis_in_skills() {
  # All Node scaffold stacks (NestJS, Next.js, Vite+React) use Vitest — not Jest.
  # jest.fn(), jest.spyOn(), and jest-e2e.json must not appear in skill code examples.
  # ECOSYSTEM-ERA: correct for NestJS 11+ (Vitest default). Revisit if the project adopts Jest.
  # audit/implementation.md is excluded — it may reference these patterns in checklist items.
  header "Jest APIs in skill code examples"
  report "$(scan -E 'jest\.(fn|spyOn|mock|clearAllMocks|resetAllMocks|restoreAllMocks)\(|jest-e2e\.json' 'audit/implementation')" \
    "Jest API found in skill code example — all Node stacks use Vitest (vi.fn(), vi.spyOn())" \
    "No Jest APIs in skill code examples"
}

check_no_globals_jest_in_vitest_projects() {
  # All Node scaffold stacks use Vitest with globals: false — eslint-globals-jest is not needed.
  # Adding ...globals.jest to an ESLint config in a Vitest project is misleading and unused.
  # ECOSYSTEM-ERA: correct for NestJS 11+ / Vite+React (Vitest default). Revisit if Jest is re-adopted.
  # audit/implementation.md is excluded — it may reference this in checklist items.
  header "globals.jest in ESLint config templates"
  report "$(scan "" 'globals\.jest' 'audit/implementation')" \
    "globals.jest found in ESLint template — Node stacks use Vitest with globals: false; remove globals.jest" \
    "No globals.jest in ESLint config templates"
}

check_no_sync_secret_comparison() {
  # Comparing stored secrets (hashes, tokens) with == or === is not timing-safe.
  # Use a constant-time function (e.g. crypto.timingSafeEqual, argon2.verify).
  # NOTE: password === confirmPassword in Zod refine() is safe — both are user inputs,
  #       there is no stored value and no timing oracle. This check targets stored values.
  # REVISIT: if a safe wrapper is introduced, refine the pattern.
  header "Unsafe stored-secret comparison"
  report "$(scan -E '\b(storedHash|passwordHash|hashedPassword|sessionToken|accessToken|refreshToken)\s*(===|==)\s*')" \
    "Timing-unsafe comparison of stored secret — use a constant-time compare function" \
    "No unsafe stored-secret comparisons"
}

check_no_zod_string_format_methods() {
  # Zod v4 deprecated chained string-format methods: .string().url(), .string().datetime(),
  # .string().email(), .string().uuid(). Use top-level z.url(), z.iso.datetime(), z.email(), z.uuid() instead.
  # ECOSYSTEM-ERA: correct for Zod v4+. Revisit if the project downgrades to Zod v3.
  # audit/implementation.md is excluded — it may reference these in checklist items.
  header "Deprecated Zod v4 string format methods"
  report "$(scan -E 'z\.string\(\)\.(url|datetime|email|uuid)\(' 'audit/implementation')" \
    "Deprecated Zod string-chained format method — use top-level z.url(), z.iso.datetime(), z.email(), z.uuid()" \
    "No deprecated Zod string format methods"
}

check_no_zod_deprecated_message_key() {
  # Zod v4 custom error params use { error: '...' }, not { message: '...' }.
  # { message: '...' } is the Zod v3 form — still accepted but deprecated in v4 and will be removed.
  # Matches any z.<method>({ message: so z.string(), z.number(), z.object(), ... are all covered.
  # ECOSYSTEM-ERA: correct for Zod v4.
  # audit/implementation.md is excluded — it may reference this pattern in checklist items.
  header "Deprecated Zod v3 message key in validators"
  report "$(scan -E 'z\.[a-z]+\([[:space:]]*\{[[:space:]]*message:' 'audit/implementation')" \
    "Zod validator uses deprecated { message: '...' } — use { error: '...' } for custom error messages in Zod v4" \
    "No deprecated Zod v3 message key in validators"
}

check_no_mypy_in_postToolUse() {
  # pyright is 2-5x faster than mypy with near-complete spec conformance.
  # mypy in PostToolUse adds 45+ seconds per edit on real projects.
  # REVISIT: if mypy regains a speed advantage or pyright has correctness regressions, update.
  header "mypy in PostToolUse hook"
  have_posttooluse || { fail "No \"PostToolUse\" hook definition found in any skill file — nothing to check"; return; }
  report "$(posttooluse_files_running 'mypy')" \
    "mypy in PostToolUse — use pyright instead (2-5x faster, community standard as of May 2026)" \
    "No mypy in PostToolUse hook"
}

check_no_env_api_base_url_fallback() {
  # Vite+React code-standards rule: NEVER use `ENV.API_BASE_URL ?? ''` — use `getApiBaseUrl()`.
  # The fallback '' silently returns empty string when the env var is missing, hiding config errors.
  # getApiBaseUrl() throws at startup so misconfiguration is caught immediately.
  # ECOSYSTEM-ERA: Vite 8 / React 19 stack. Revisit if ENV helper API changes.
  header "ENV.API_BASE_URL ?? '' anti-pattern in Vite skills"
  report "$(scan "" "API_BASE_URL ?? ''" 'audit/implementation' 'code-standards')" \
    "Use getApiBaseUrl() not ENV.API_BASE_URL ?? '' — see code-standards/vite-react.md" \
    "No ENV.API_BASE_URL ?? '' anti-pattern"
}

check_no_tanstack_isLoading() {
  # TanStack Query v5 renamed isLoading to isPending on useQuery()/useMutation() destructuring.
  # isLoading still exists as a derived bool on the query object but has different semantics
  # (true when fetching WITH existing data; isPending is true when there is no data yet).
  # Using isLoading instead of isPending causes the loading state to not show on first render.
  # ECOSYSTEM-ERA: correct for TanStack Query v5+. Revisit if the project pins to TQ v4.
  header "TanStack Query v5 isLoading usage"
  report "$(scan "" '{ .*isLoading.*} = use\(Query\|Mutation\)\|isPending\s*:\s*isLoading\b' 'audit/implementation')" \
    "TanStack Query v5: use isPending (not isLoading) from useQuery/useMutation destructuring" \
    "No TanStack Query isLoading usage"
}

check_no_tanstack_isInitialLoading() {
  # TanStack Query v5 deprecated isInitialLoading (alias for isLoading && isLoading) and removed
  # it in v6. Using it causes a runtime error once projects upgrade to v6.
  # ECOSYSTEM-ERA: correct for TanStack Query v5+. Retire when v6 is the project baseline.
  header "TanStack Query v5 isInitialLoading usage"
  report "$(scan "" '\bisInitialLoading\b' 'audit/implementation')" \
    "TanStack Query v5: isInitialLoading is deprecated (removed in v6); use isPending instead" \
    "No TanStack Query isInitialLoading usage"
}

check_no_starlette_startup_events() {
  # Starlette 1.0.0 removed on_startup/on_shutdown event handlers and add_event_handler().
  # FastAPI 0.136.x requires lifespan= context manager exclusively.
  # ECOSYSTEM-ERA: correct for Starlette ≥1.0.0 / FastAPI ≥0.128.0.
  header "Starlette 1.0 deprecated startup events"
  report "$(scan "" '@app\.on_event\|add_event_handler\|on_startup=\|on_shutdown=' 'audit/implementation' 'standards/code-standards')" \
    "Starlette 1.0: use lifespan= context manager — on_startup/on_shutdown/add_event_handler removed" \
    "No Starlette deprecated startup events"
}

check_no_fastapi_orjson_response() {
  # ORJSONResponse and UJSONResponse deprecated in FastAPI 0.130+.
  # Native JSON serialization now uses Pydantic's Rust-based serializer.
  # ECOSYSTEM-ERA: correct for FastAPI ≥0.130.0.
  header "Deprecated FastAPI ORJSONResponse/UJSONResponse"
  report "$(scan "" 'ORJSONResponse\|UJSONResponse' 'audit/implementation')" \
    "FastAPI 0.130+: ORJSONResponse/UJSONResponse deprecated — use standard JSONResponse" \
    "No deprecated FastAPI ORJSONResponse/UJSONResponse"
}

check_security_seeds_present() {
  # The deps gate and the deny-by-default authz helpers are shipped security seeds: dropping one
  # from a skill file silently removes the protection from every project scaffolded afterwards.
  # Matches anchor on the pipeline step lines and the code definitions, not on prose mentions; an authz
  # definition counts in the add/auth leaf or in a template tree under that leaf's directory.
  # The gate script and CI files are real files under shared/template*/; a missing file fails.
  header "Deps gate and deny-by-default authz seeds present"
  local missing="" spec file pattern tree_files found
  local shared="$SKILLS_DIR/scaffold/shared" gates f
  gates="$shared/template/.claude/ci-gates.sh"
  if [[ -f "$gates" ]]; then
    grep -qE '^  deps\)$' "$gates" || missing+=$'\n'"$gates: ci-gates.sh has no deps case"
  else
    missing+=$'\n'"$gates: file not found"
  fi
  for f in "$shared/template-ci/github-ts/.github/workflows/ci.yml" "$shared/template-ci/github-py/.github/workflows/ci.yml"; do
    if [[ -f "$f" ]]; then
      grep -qE '^[[:space:]]+run: bash \.claude/ci-gates\.sh deps$' "$f" || missing+=$'\n'"$f: GitHub pipeline step 'run: bash .claude/ci-gates.sh deps' missing"
    else
      missing+=$'\n'"$f: file not found"
    fi
  done
  f="$shared/template-ci/azure/azure-pipelines/protostar-gates.yml"
  if [[ -f "$f" ]]; then
    grep -qE '^[[:space:]]+- bash: bash \.claude/ci-gates\.sh deps$' "$f" || missing+=$'\n'"$f: Azure pipeline step '- bash: bash .claude/ci-gates.sh deps' missing"
  else
    missing+=$'\n'"$f: file not found"
  fi
  # The starter pipelines must include the gates template, so a fresh Azure scaffold never ships it unwired.
  for f in "$shared/template-ci/azure-ts/azure-pipelines.yml" "$shared/template-ci/azure-py/azure-pipelines.yml"; do
    if [[ -f "$f" ]]; then
      grep -qE '^[[:space:]]+- template: azure-pipelines/protostar-gates\.yml$' "$f" || missing+=$'\n'"$f: Azure starter pipeline step '- template: azure-pipelines/protostar-gates.yml' missing"
    else
      missing+=$'\n'"$f: file not found"
    fi
  done
  for spec in \
    "fastapi|^def require_roles\(" "fastapi|^def get_current_roles\(" "fastapi|^def ensure_owner\(" \
    "nestjs|^export class RolesGuard " "nestjs|^export function assertOwner\(" \
    "nextjs|^export function hasRole\(" "nextjs|^export function isOwner\("; do
    file="$SKILLS_DIR/add/auth/${spec%%|*}.md"
    pattern="${spec#*|}"
    # The definition lives in the leaf, or in the leaf's template trees once it has moved there.
    tree_files=$(template_files | awk -v p="$SKILLS_DIR/add/auth/${spec%%|*}/" 'index($0, p) == 1')
    [[ -f "$file" || -n "$tree_files" ]] || continue
    found=0
    if [[ -f "$file" ]] && grep -qE "$pattern" "$file"; then found=1; fi
    if [[ "$found" == 0 && -n "$tree_files" ]]; then
      # shellcheck disable=SC2086  # newline-separated paths without spaces
      if grep -qE "$pattern" $tree_files; then found=1; fi
    fi
    [[ "$found" == 1 ]] || missing+=$'\n'"$file: authz definition /$pattern/ missing"
  done
  report "${missing#$'\n'}" \
    "Deps gate or authz seed missing — restore it (see the harness engineering checks in .claude/skills/tc-audit/implementation.md)" \
    "Deps gate and authz seeds present"
}

check_template_security_defaults() {
  # Security defaults the audit used to verify by hand, now greped in the shipped template trees so a
  # drop fails the lint. Each row is "<file under skills/>|<ERE>|<what it guards>"; a missing file or a
  # pattern that no longer matches fails. ABSENT rows fail when the pattern is present.
  header "Template security defaults present (JWT alg, proxy trust, headers, anti-clickjacking, pnpm)"
  local missing="" row file pattern what f s="$SKILLS_DIR" sc="$SKILLS_DIR/scaffold"
  for row in \
    "add/auth/nestjs/template/src/modules/auth/jwt.strategy.ts|algorithms: \['HS256'\]|NestJS JWT algorithm whitelist" \
    "scaffold/nestjs/template/src/config/setups/security.setup.ts|referrerPolicy: \{|NestJS helmet referrerPolicy" \
    "scaffold/nestjs/template/src/config/setups/security.setup.ts|frameguard: .*action: 'deny'|NestJS frameguard deny default" \
    "scaffold/nestjs/template/src/config/setups/security.setup.ts|portal \?\? \"'none'\"|NestJS frame-ancestors 'none' fallback" \
    "scaffold/nestjs/template/src/app.factory.ts|new FastifyAdapter\(\{|NestJS FastifyAdapter" \
    "scaffold/nestjs/template/src/app.factory.ts|\.\.\.\(trustProxy \? \{ trustProxy \} : \{\}\)|NestJS TRUST_PROXY reaches FastifyAdapter" \
    "scaffold/nestjs/template/package.json|\"nestjs-zod\"|NestJS nestjs-zod dependency" \
    "scaffold/fastapi/template/src/app.py|^class SecurityHeadersMiddleware|FastAPI SecurityHeadersMiddleware" \
    "scaffold/fastapi/template/src/app.py|add_middleware\(SecurityHeadersMiddleware\)|FastAPI SecurityHeadersMiddleware registered" \
    "scaffold/fastapi/template/src/app.py|if not api_settings\.TRUST_PROXY:|FastAPI proxy headers gated by TRUST_PROXY" \
    "scaffold/fastapi/template/src/core/security_headers.py|portal or b\"'none'\"|FastAPI frame-ancestors 'none' default" \
    "scaffold/fastapi/template/src/core/security_headers.py|b\"x-frame-options\", b\"DENY\"|FastAPI X-Frame-Options DENY default" \
    "scaffold/nextjs/template/src/lib/security/frame-protection.ts|frame-ancestors 'none'|Next.js frame-ancestors 'none' default" \
    "scaffold/nextjs/template/src/lib/security/frame-protection.ts|'X-Frame-Options', 'DENY'|Next.js X-Frame-Options DENY default" \
    "scaffold/nextjs/template/src/lib/utils/request-origin.ts|export function getAppOrigin|Next.js getAppOrigin" \
    "scaffold/nextjs/template/src/lib/utils/request-origin.ts|process\.env\.TRUST_PROXY|Next.js getAppOrigin gated by TRUST_PROXY" \
    "scaffold/vite-react/template/pnpm-workspace.yaml|^blockExoticSubdeps: true$|Vite blockExoticSubdeps" \
    "scaffold/vite-react/template/docker/15-frame-protection.envsh|TC_FRAME_ANCESTORS=\"'none'\"|Vite frame-ancestors 'none' default" \
    "scaffold/vite-react/template/docker/15-frame-protection.envsh|TC_X_FRAME_OPTIONS=\"DENY\"|Vite X-Frame-Options DENY default" \
    "scaffold/vite-react/template/nginx.conf.template|add_header X-Frame-Options|Vite nginx X-Frame-Options" \
    "scaffold/vite-react/template/nginx.conf.template|frame-ancestors \\$\{TC_FRAME_ANCESTORS\}|Vite nginx frame-ancestors" \
    "scaffold/nextjs/template/Dockerfile|COPY .*pnpm-workspace\.yaml\* |Next.js Dockerfile copies pnpm-workspace.yaml" \
    "scaffold/vite-react/template/Dockerfile|COPY .*pnpm-workspace\.yaml\* |Vite Dockerfile copies pnpm-workspace.yaml"; do
    file="$s/${row%%|*}"; what="${row##*|}"; pattern="${row#*|}"; pattern="${pattern%|*}"
    if [[ ! -f "$file" ]]; then missing+=$'\n'"$file: file not found ($what)"; continue; fi
    grep -qE -- "$pattern" "$file" || missing+=$'\n'"$file: $what — /$pattern/ not found"
  done
  # Absent rows: the CSP is set in one place (applyFrameProtection), not also in next.config.ts; the
  # NestJS template must not bring in class-validator (nestjs-zod is the validator).
  if [[ -f "$sc/nextjs/template/next.config.ts" ]]; then
    grep -qE "key: 'Content-Security-Policy'|key: 'X-Frame-Options'" "$sc/nextjs/template/next.config.ts" \
      && missing+=$'\n'"$sc/nextjs/template/next.config.ts: sets CSP or X-Frame-Options; applyFrameProtection must be the only source"
  else
    missing+=$'\n'"$sc/nextjs/template/next.config.ts: file not found"
  fi
  # The NestJS Dockerfile has a build stage and a prod stage; both must copy pnpm-workspace.yaml.
  f="$sc/nestjs/template/Dockerfile"
  if [[ -f "$f" ]]; then
    [[ $(grep -cE 'COPY .*pnpm-workspace\.yaml\* ' "$f") -ge 2 ]] \
      || missing+=$'\n'"$f: NestJS Dockerfile must copy pnpm-workspace.yaml in both stages (need >= 2 COPY lines)"
  else
    missing+=$'\n'"$f: file not found"
  fi
  if [[ -d "$sc/nestjs/template/src" ]] && grep -rqE "from ['\"](class-validator|class-transformer)['\"]" "$sc/nestjs/template/src"; then
    missing+=$'\n'"$sc/nestjs/template/src: imports class-validator/class-transformer; use nestjs-zod"
  fi
  if [[ -f "$sc/nestjs/template/package.json" ]]; then
    grep -qE '"class-validator"|"class-transformer"' "$sc/nestjs/template/package.json" \
      && missing+=$'\n'"$sc/nestjs/template/package.json: class-validator/class-transformer present; use nestjs-zod"
  fi
  f="$sc/nextjs/template/src/proxy.ts"
  [[ -f "$f" ]] && { grep -q 'applyFrameProtection' "$f" || missing+=$'\n'"$f: applyFrameProtection not applied"; } \
    || missing+=$'\n'"$f: file not found"
  report "${missing#$'\n'}" \
    "A shipped security default is missing — restore it in the template (these were manual tc-audit steps)" \
    "Template security defaults present"
}

# tree_problems <root> <tree>... — one line per disagreement between <root>/template.manifest and
# the files in the named trees under <root> (path and mode), plus a line for each empty or missing tree.
tree_problems() {
  python3 - "$@" <<'PY'
import os, sys
shared = sys.argv[1]
want_trees = sys.argv[2:]
actual = {}
import subprocess
# Inside a git work tree the index mode is what a checkout (and the plugin cache) reproduces; a
# working-tree mode can differ (umask, a copy). Outside git, or for an untracked file, use the file mode.
indexed = {}
try:
    r = subprocess.run(["git", "-C", shared, "ls-files", "-s", "--", "."], capture_output=True, text=True)
    if r.returncode == 0:
        for line in r.stdout.splitlines():
            meta, path = line.split("\t", 1)
            indexed[path] = meta.split()[0][-3:]
except OSError:
    pass
for tree in want_trees:
    root = os.path.join(shared, tree)
    n = 0
    if os.path.islink(root):
        print(f"{root}: symlink in a template tree")
        continue
    for dp, ds, fs in os.walk(root):
        # Claude Code leaves an empty .claude/.cc-writes where a session cd'd; tc-copy.sh excuses the same path.
        if not ds and not fs and dp != root and not dp.endswith("/.claude/.cc-writes"):
            print(f"{dp}: empty directory in a template tree")
        for name in ds + fs:
            if os.path.islink(os.path.join(dp, name)):
                print(f"{os.path.join(dp, name)}: symlink in a template tree")
        for f in fs:
            full = os.path.join(dp, f)
            rel = os.path.relpath(full, shared)
            actual[rel] = indexed.get(rel, "%o" % (os.stat(full).st_mode & 0o777))
            n += 1
    if n == 0:
        print(f"{root}: tree is missing or empty")
manifest = os.path.join(shared, "template.manifest")
if not want_trees:
    print(f"{manifest}: no template tree sits beside this manifest")
listed = {}
try:
    for line in open(manifest, encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#"):
            cols = line.split()
            if len(cols) != 4:
                print(f"{manifest}: malformed line: {line}")
                continue
            listed[cols[0]] = cols[1]
except OSError:
    print(f"{manifest}: file not found")
for p in sorted(actual):
    if p not in listed:
        print(f"{manifest}: {p} is in the tree but not listed")
    elif listed[p] != actual[p]:
        print(f"{manifest}: {p} is mode {actual[p]} but listed as {listed[p]}")
    elif p.endswith(".sh") and listed[p] != "755":
        print(f"{manifest}: {p} is a script and must be mode 755, not {listed[p]}")
for p in sorted(listed):
    if p not in actual:
        print(f"{manifest}: lists {p}, which is not in the tree")
# a <name>.tmpl source is copied to <name>, so two paths that agree once the suffix is dropped would write one project file twice
by_target = {}
for p in sorted(set(actual) | set(listed)):
    by_target.setdefault(p[:-5] if p.endswith(".tmpl") else p, []).append(p)
for target, srcs in sorted(by_target.items()):
    if len(srcs) > 1:
        print(f"{manifest}: {' and '.join(srcs)} both copy to {target}")
PY
}

check_template_trees_complete() {
  # Every skill copies its template trees verbatim (CONVENTIONS.md §1), so the file set is the
  # contract: the template.manifest beside the trees lists every file with its mode, and the trees
  # hold exactly those files. A file added without a manifest line, a manifest line without a file,
  # or a mode that differs from the manifest (a hook that lost its exec bit) fails here. The scaffold
  # trees are required by name, so an empty or missing one fails and the checks that scan them cannot
  # pass on nothing; every other tree, and every manifest, is found by directory name and checked the
  # same way, so a new tree needs no edit here. TIMELESS.
  header "Template trees are complete and listed in the manifest"
  if ! have_python; then
    pass "skipped (python3 not available)"
    return
  fi
  local out="" st d pairs root trees
  # One "<root>\t<tree>" line per tree; a manifest with no tree contributes its root alone.
  pairs=$(
    for d in $SHARED_TREES; do printf '%s\t%s\n' "$SKILLS_DIR/scaffold/shared" "$d"; done
    for st in ${TEMPLATED_STACKS[@]+"${TEMPLATED_STACKS[@]}"}; do
      for d in $STACK_TREES; do printf '%s\t%s\n' "$SKILLS_DIR/scaffold/$st" "$d"; done
    done
    template_trees | awk '{ r = $0; sub(/\/[^\/]*$/, "", r); t = $0; sub(/.*\//, "", t); printf "%s\t%s\n", r, t }'
    { (cd "$SKILLS_DIR" 2>/dev/null && find . -name template.manifest ! -type d) || true; } | under_root \
      | awk '{ r = $0; sub(/\/[^\/]*$/, "", r); printf "%s\t\n", r }'
  )
  out=$(
    while IFS= read -r root; do
      trees=$(awk -F'\t' -v r="$root" '$1 == r && $2 != "" { print $2 }' <<<"$pairs" | LC_ALL=C sort -u | tr '\n' ' ')
      # shellcheck disable=SC2086  # the tree list is space-separated names
      tree_problems "$root" $trees
    done < <(cut -f1 <<<"$pairs" | LC_ALL=C sort -u)
  )
  report "$out" \
    "Template tree and template.manifest disagree — list every file (path mode placeholders seams) and keep each .sh mode 755" \
    "Template trees match template.manifest"
}

check_no_template_skill_md() {
  # A skill loader that scans a skills path recursively for SKILL.md registers any such file it
  # finds, so a template skill that ships under that name would load as a skill of this plugin.
  # Template skills ship as SKILL.md.tmpl; the copy step drops the suffix in the project. This holds
  # for every template tree under skills/, not only the scaffold ones. TIMELESS.
  header "Template trees hold no file named SKILL.md"
  local bad tmpl
  tmpl=$(template_files | awk -F/ '$NF == "SKILL.md.tmpl"')
  if [[ -z "$tmpl" ]]; then
    fail "No SKILL.md.tmpl found in any template tree under $SKILLS_DIR — the check below would scan nothing"
    return
  fi
  bad=$({ (cd "$SKILLS_DIR" 2>/dev/null && find . ! -type d -name 'SKILL.md' \( -path '*/template/*' -o -path '*/template-*/*' \)) || true; } \
    | under_root | LC_ALL=C sort)
  report "$bad" \
    "A file named SKILL.md sits in a template tree — rename it to SKILL.md.tmpl so no skill loader registers it" \
    "No template tree holds a file named SKILL.md"
}

check_copy_script_single() {
  # Every copy in a scaffold (base, settings, ci, late, the stack parts and the AGENTS.md tail) is one
  # real script, skills/scaffold/shared/tc-copy.sh, run with another PART. A second copy body would
  # drift from the first, so no skills file may carry a copy heredoc under any name or spelling, no
  # second tc-copy.sh may exist, and Step B3 must say it runs that script with PART=ci. TIMELESS.
  header "The copy script has exactly one copy"
  local script="$SKILLS_DIR/scaffold/shared/tc-copy.sh" enf="$SKILLS_DIR/scaffold/shared/harness-kit-enforcement.md"
  local bad="" tok b3 hits line copies
  # Any heredoc that feeds a shell, in any spelling: a shell named bare, by path or through env, with
  # options; a heredoc delimiter that is quoted, double-quoted, backslashed or bare; a TC_ delimiter;
  # and a heredoc piped into a shell. Only skills/**/*.md is scanned: the script itself and the template
  # files are not instructions.
  # shellcheck disable=SC2016  # the awk program is single-quoted on purpose
  hits=$(find "$SKILLS_DIR" -name '*.md' -print0 2>/dev/null | LC_ALL=C sort -z | xargs -0 awk '
    {
      hit = 0
      # a shell word (any path, bash/sh/zsh/dash/ksh) then a heredoc, with or without a space before it
      if ($0 ~ /(^|[^A-Za-z0-9_])(ba|z|da|k)?sh([^A-Za-z0-9_<]|$)([^<]*)<</ || $0 ~ /(^|[^A-Za-z0-9_])(ba|z|da|k)?sh[ \t]*<<[^<]/) hit = 1
      if ($0 ~ /(^|[^A-Za-z0-9_])(ba|z|da|k)?sh[ \t]*<\([^)]*<</) hit = 1
      if ($0 ~ /eval[^<]*<</) hit = 1
      if ($0 ~ /<<-?[ \t]*["\047\\]*TC_/) hit = 1
      if ($0 ~ /<<[^|]*\|[ \t]*([^ \t|]*\/)?(env[ \t]+)?(ba|z|da|k)?sh([^A-Za-z0-9_]|$)/) hit = 1
      if (hit) print FILENAME ":" FNR ":" $0
    }' 2>/dev/null || true)
  while IFS= read -r line; do
    [[ -n "$line" ]] || continue
    bad+="a shell heredoc in $line — copying is done by $script, run with PART=...; a heredoc copy script drifts from it"$'\n'
  done <<<"$hits"
  copies=$(find "$SKILLS_DIR" -name 'tc-copy*.sh' 2>/dev/null | LC_ALL=C sort)
  # No other script outside the template trees may carry the copy loop either, whatever its name.
  local other
  # shellcheck disable=SC2016  # the anchors are literal script text
  # The paths are made relative first: the checkout's own path may contain "template".
  other=$(
    cd "$SKILLS_DIR" || exit 0
    grep -rlF -e 'cp -- "$SK/$t/$p"' -e 'while IFS="$TAB" read -r mode t p' . 2>/dev/null | grep -v -e '^\./scaffold/shared/tc-copy\.sh$' -e '/template[^/]*/' | LC_ALL=C sort
  ) || true
  [[ -z "$other" ]] || bad+="another file carries the template copy loop: ${other//$'\n'/, }"$'\n'
  [[ "$copies" == "$script" ]] || bad+="skills/ must hold exactly one copy script, $script (found: ${copies:-none})"$'\n'
  if [[ -f "$script" && ! -x "$script" ]]; then bad+="$script — not executable"$'\n'; fi
  # Only the Step B3 section counts: the same words elsewhere in the file would satisfy a whole-file grep.
  b3=$(awk '/^## Step B3[. ]/ { on = 1; next } /^## / { on = 0 } on' "$enf" 2>/dev/null || true)
  if [[ -z "$b3" ]]; then bad+="$enf — no Step B3 section found"$'\n'; fi
  for tok in 'harness-kit.md' 'PART=ci' 'CI=none'; do
    grep -qF -- "$tok" <<<"$b3" || bad+="$enf — Step B3 must name $tok"$'\n'
  done
  report "${bad%$'\n'}" \
    "The copy script is not a single copy — keep tc-copy.sh the only one, hold no copy heredoc in skills/, and run it with PART=ci from Step B3" \
    "One copy script (skills/scaffold/shared/tc-copy.sh), run with PART=ci from Step B3"

  # The template-tail trees are appended to AGENTS.md, never copied as files: no selector may name them.
  header "No copy selector names template-tail"
  bad=""
  n=$(grep -cE '^[[:space:]]*(.*;[[:space:]]*)?(then[[:space:]]+|else[[:space:]]+)?SEL=' "$script" 2>/dev/null || true)
  [[ "${n:-0}" -ge 1 ]] || bad+="$script — no SEL assignment found, so the selector check would scan nothing"$'\n'
  b3=$(grep -rn 'SEL=.*template-tail' "$SKILLS_DIR/" 2>/dev/null || true)
  [[ -z "$b3" ]] || bad+="$b3"$'\n'"  ^ a copy selector names template-tail; those files are appended to AGENTS.md, not copied"$'\n'
  report "${bad%$'\n'}" \
    "A copy selector reaches template-tail, which must never be copied as a file" \
    "No copy selector names template-tail"
}

check_step0_before_install() {
  # Step 0 copies lefthook.yml. A `pnpm install` (whose prepare script runs `lefthook install`) or a
  # `lefthook install` that runs first writes a stub lefthook.yml, and tc-copy.sh then refuses the
  # scaffold. So in the TS stack files the first install must come after the Step 0 line. FastAPI has
  # no install that writes a lefthook config (its `lefthook install` is a later Step B2 note), so its
  # Step 0 line is anchored to the step 6b section instead, and still ordered before any install it
  # mentions. Every stack file must name its own STACK value on that line, because the Step 0 and
  # Step B3 runs of tc-copy.sh derive the template trees from it. TIMELESS: the order is a property of the guard.
  header "Scaffold runs kit Step 0 before the first install"
  local f bad="" fmt_name s0 step0 inst st vals step0_line h6b hnext base_line agents_line fmt_line step_ad agents_step
  for st in nestjs nextjs vite-react fastapi; do
    f="$SKILLS_DIR/scaffold/$st/source-files.md"
    if [[ ! -f "$f" ]]; then bad+="$f — file not found"$'\n'; continue; fi
    vals=$(grep -oE 'STACK=[a-z-]+' "$f" | sort -u || true)
    [[ "$vals" == "STACK=$st" ]] || bad+="$f — must name STACK=$st and no other STACK value (found: ${vals:-none})"$'\n'
    step0_line=$(grep -m1 -E 'Step \*\*0\*\*' "$f" || true)
    [[ "$step0_line" == *"STACK=$st"* ]] || bad+="$f — must name STACK=$st on the Step 0 line"$'\n'
    [[ "$step0_line" == *tc-copy.sh* ]] || bad+="$f — the Step 0 line must run tc-copy.sh"$'\n'
    step0=$(grep -nE 'Step \*\*0\*\*' "$f" | head -n 1 | cut -d: -f1 || true)
    # Every stack runs kit Step 0 for PART=base, PART=stack and PART=agents; its install commands are
    # the ones on a line of their own (prose notes mention `pnpm install` too).
    inst=$(grep -nE '^(pnpm install|lefthook install)' "$f" | head -n 1 | cut -d: -f1 || true)
    base_line=$(grep -nE 'tc-copy\.sh' "$f" | grep -E 'TC_STACK=.*TC_PART=base|TC_PART=base.*TC_STACK=' | head -n 1 | cut -d: -f1 || true)
    agents_line=$(grep -nE 'tc-copy\.sh' "$f" | grep -E 'TC_STACK=.*TC_PART=agents|TC_PART=agents.*TC_STACK=' | head -n 1 | cut -d: -f1 || true)
    fmt_line=$(grep -nE '^pnpm format' "$f" | head -n 1 | cut -d: -f1 || true)
    # FastAPI has no pnpm: its AGENTS.md copy must follow the verification-gate step instead.
    fmt_name="pnpm format line"
    if [[ "$st" == fastapi ]]; then fmt_name="format/verification-gate step"; fmt_line=$(grep -nE '^### [0-9]+[a-z]?\. Verification gate' "$f" | head -n 1 | cut -d: -f1 || true); fi
    if [[ -z "$base_line" ]]; then
      bad+="$f — no kit Step 0 instruction with STACK=$st and PART=base"$'\n'
    elif [[ -n "$inst" && "$base_line" -ge "$inst" ]]; then
      bad+="$f:$base_line — the PART=base copy comes after the first install (line $inst)"$'\n'
    fi
    if [[ -z "$agents_line" ]]; then
      bad+="$f — no PART=agents instruction (the AGENTS.md copy must follow the ${fmt_name})"$'\n'
    elif [[ -z "$fmt_line" ]]; then
      bad+="$f — no ${fmt_name} for the PART=agents copy to follow"$'\n'
    elif [[ "$agents_line" -le "$fmt_line" ]]; then
      bad+="$f:$agents_line — the PART=agents copy comes before the ${fmt_name} ($fmt_line); the AGENTS.md copy must follow it"$'\n'
    fi
    if [[ "$st" == fastapi && -n "$step0" ]]; then
      h6b=$(grep -nE '^### 6b\.' "$f" | head -n 1 | cut -d: -f1 || true)
      hnext=$(awk -v h="${h6b:-0}" 'NR > h && /^### / { print NR; exit }' "$f")
      s0=${base_line:-$step0}
      if [[ -z "$h6b" || "$s0" -le "$h6b" || ( -n "$hnext" && "$s0" -ge "$hnext" ) ]]; then
        bad+="$f:$s0 — the Step 0 line must be in the step 6b section"$'\n'
      fi
    fi
    # PART=settings and PART=late refuse until AGENTS.md exists, so the "Steps A through D" instruction
    # must come after the step that writes AGENTS.md (which follows the verification gate).
    step_ad=$(grep -nE 'A through D' "$f" | head -n 1 | cut -d: -f1 || true)
    agents_step=$(grep -nE '^### [0-9]+[a-z]?\. .*AGENTS\.md' "$f" | head -n 1 | cut -d: -f1 || true)
    if [[ -z "$step_ad" || -z "$agents_step" ]]; then
      bad+="$f — needs a \"Steps A through D\" instruction and an AGENTS.md step heading"$'\n'
    elif [[ "$step_ad" -le "$agents_step" ]]; then
      bad+="$f:$step_ad — \"Steps A through D\" comes before the AGENTS.md step (line $agents_step)"$'\n'
    fi
    if [[ -z "$step0" ]]; then
      bad+="$f — no kit Step 0 instruction"$'\n'
    elif [[ -n "$inst" && "$inst" -lt "$step0" ]]; then
      bad+="$f:$inst — install runs before kit Step 0 (line $step0)"$'\n'
    fi
  done
  report "${bad%$'\n'}" \
    "A stack runs its first install before kit Step 0 — move the Step 0 instruction ahead of it" \
    "Every scaffold stack runs kit Step 0 before its first install"
}

check_harness_version_matches_plugin() {
  # tc-copy.sh TC_PART=manifest reads protostar_version from plugin.json when it writes harness.json.
  # A semver literal next to the key in skill text would be a second source that drifts on every bump.
  header "harness.json protostar_version is read from plugin.json, never written as a literal"
  report "$(scan "-E" '"(protostar|templatecentral)_version"[[:space:]]*:[[:space:]]*"[0-9]')" \
    "a skill writes protostar_version as a literal — let tc-copy.sh TC_PART=manifest read it from plugin.json" \
    "No protostar_version literal in skill text"
}

check_agents_marker_not_drifted_to_semver() {
  # The AGENTS.md line-1 marker (`<!-- protostar: <stack>@X.Y.Z -->`) is a migration schema
  # floor, NOT plugin semver. Legitimate values: @1.0.0 (migrate light-adoption / legacy examples)
  # and @HARNESS_SCHEMA_VERSION (full current harness). The failure mode this guards against is a
  # well-meaning "version bump" pushing a marker UP to the plugin semver (e.g. 4.5.0), which would
  # break migrate Phase 0's floor logic. Rule: every marker version must be <= HARNESS_SCHEMA_VERSION.
  # ECOSYSTEM-ERA: tied to the current plugin semver scheme; the floor marker and schema version concept may evolve.
  header "AGENTS.md schema marker not drifted above HARNESS_SCHEMA_VERSION ($HARNESS_SCHEMA_VERSION)"
  # Only the marker comment counts; prose mentions like "@4.0.0 through @4.x" are ignored.
  # Numeric per-component compare in awk instead of a sort -V subshell per marker.
  report "$(grep -rnoE '<!-- (protostar|templateCentral): [a-z<>-]+@[0-9]+\.[0-9]+\.[0-9]+' "$SKILLS_DIR/" 2>/dev/null \
    | awk -v floor="$HARNESS_SCHEMA_VERSION" '
        BEGIN { split(floor, f, ".") }
        {
          v = $0; sub(/.*@/, "", v); split(v, p, ".")
          for (i = 1; i <= 3; i++) {
            if (p[i] + 0 > f[i] + 0) { print; next }
            if (p[i] + 0 < f[i] + 0) next
          }
        }' || true)" \
    "AGENTS.md schema marker exceeds HARNESS_SCHEMA_VERSION ($HARNESS_SCHEMA_VERSION) — the marker is a migration floor, not plugin semver; revert it, or bump HARNESS_SCHEMA_VERSION deliberately if the harness structure changed" \
    "All AGENTS.md schema markers <= @$HARNESS_SCHEMA_VERSION"
}

check_migrate_marker_literals_current() {
  # Migrate docs name the AGENTS.md schema marker by deriving it from the scaffold template, so a literal
  # <stack>@X.Y.Z in them is the one way to go stale: after a deliberate HARNESS_SCHEMA_VERSION bump, a
  # leftover literal would write projects an old marker and report every one of them as needing migration.
  # Rule: every <stack>@X.Y.Z literal under migrate/ outside the template trees equals HARNESS_SCHEMA_VERSION.
  header "Migrate docs: schema marker literals equal HARNESS_SCHEMA_VERSION ($HARNESS_SCHEMA_VERSION)"
  report "$(find "$SKILLS_DIR/migrate" -name '*.md' ! -path '*/template/*' ! -path '*/template-*/*' -print0 2>/dev/null \
    | xargs -0 grep -noE '(<stack>|[{]stack[}]|[$]stack|[$][{]stack[}]|nextjs|nestjs|fastapi|vite-react)@[0-9]+\.[0-9]+\.[0-9]+' 2>/dev/null \
    | grep -vE "@$(printf '%s' "$HARNESS_SCHEMA_VERSION" | sed 's/\./\\./g')\$" || true)" \
    "Stale schema marker literal in a migrate doc — derive it from the scaffold template-agents marker, or set it to $HARNESS_SCHEMA_VERSION" \
    "Migrate docs carry no schema marker literal other than @$HARNESS_SCHEMA_VERSION"
}

check_seeded_agents_paths_exist() {
  # A seeded AGENTS.md is read by the agent on day one, so a path it names that the scaffold never writes sends
  # the agent looking for a file that is not there. Rule: every backticked token with a slash in a stack's
  # template-agents/AGENTS.md exists under that stack's own template tree or the shared trees that stack
  # receives (template, template-ci, template-late, plus template-ts and template-settings-ts for the three
  # TypeScript stacks, template-py and template-settings-py for fastapi). A token with <, {, * or a leading
  # slash is an example, not a path. A token with a space is a command or a path with a space: each word with a
  # slash is checked, and the whole token too when its first word is a path. A stack whose template-agents/AGENTS.md is missing fails.
  header "Seeded AGENTS.md: every path it names is seeded"
  local out="" st f tok w t hit lang whole
  local tick; tick=$(printf '\140')
  for st in nextjs nestjs vite-react fastapi; do
    f="$SKILLS_DIR/scaffold/$st/template-agents/AGENTS.md"
    if [[ ! -f "$f" ]]; then out="$out$st: template-agents/AGENTS.md is missing"$'\n'; continue; fi
    lang=ts; [[ "$st" == fastapi ]] && lang=py
    while IFS= read -r tok; do
      case "$tok" in */* ) ;; *) continue ;; esac
      case "$tok" in /* | *"<"* | *"{"* | *"*"* ) continue ;; esac
      whole=""; case "${tok%% *}" in */*) whole=1 ;; esac
      set -f  # split on spaces without letting ? [ or * expand against the current directory
      for w in ${whole:+"$tok"} $tok; do
        case "$w" in */* ) ;; *) continue ;; esac
        case "$w" in /* | -* | *"="* ) continue ;; esac
        hit=""
        for t in "$SKILLS_DIR/scaffold/$st/template" "$SKILLS_DIR/scaffold/shared/template" "$SKILLS_DIR/scaffold/shared/template-ci" \
                 "$SKILLS_DIR/scaffold/shared/template-late" "$SKILLS_DIR/scaffold/shared/template-$lang" "$SKILLS_DIR/scaffold/shared/template-settings-$lang"; do
          if [[ -e "$t/${w%/}" ]]; then hit=1; break; fi
        done
        [[ -n "$hit" ]] || out="$out$st: $w"$'\n'
      done
      set +f
    done < <(grep -o "${tick}[^${tick}]*${tick}" "$f" | tr -d "$tick")
  done
  report "$out" \
    "Seeded AGENTS.md names a path the scaffold does not seed — fix the name in template-agents/AGENTS.md, or seed the file" \
    "Every path in the four seeded AGENTS.md files exists in the seeded tree"
}

check_seeded_docs_paths_exist() {
  # A scaffolded project runs scripts/check-docs.sh over its docs/**/*.md, and a path a doc names that the project does not
  # hold fails it (this broke PRs 406 and 409 with backticked `refs/` and `src/` prose). Rule: for each stack, assemble the
  # trees that stack receives (its template, template-agents, the shared template, template-ci, template-late, and the
  # language's template-ts or template-py and template-settings-*), drop the .tmpl suffix, add empty stand-ins for the files
  # the scaffold writes at run time (RUNTIME_FILES), and run the seeded check-docs.sh --raw itself on every docs/**/*.md.
  # Because it is the same script, the lint cannot disagree with it: relative and ../ paths, fences, indented code, comments,
  # multi-backtick spans, ellipsis forms and soft spans (src/foo with no extension) all follow its rules.
  # Known gap: a file a generator creates after the scaffold (create-next-app and the like) is not in the trees, so a doc that
  # names one fails here; add it to RUNTIME_FILES, or reword the doc.
  header "Seeded docs: every path a doc names is seeded"
  local out="" st lang t d r res rc
  local RUNTIME_FILES=".claude/harness.json"
  local trees
  for st in nextjs nestjs vite-react fastapi; do
    lang=ts; [[ "$st" == fastapi ]] && lang=py
    d=$(mktemp -d) || { out="$out$st: cannot create a temp folder"$'\n'; continue; }
    for t in "$SKILLS_DIR/scaffold/shared/template" "$SKILLS_DIR/scaffold/shared/template-ci" "$SKILLS_DIR/scaffold/shared/template-late" \
             "$SKILLS_DIR/scaffold/shared/template-$lang" "$SKILLS_DIR/scaffold/shared/template-settings-$lang" "$SKILLS_DIR/scaffold/$st/template" "$SKILLS_DIR/scaffold/$st/template-agents"; do
      [[ -d "$t" ]] && cp -R "$t/." "$d/"
    done
    while IFS= read -r -d '' r; do mv "$r" "${r%.tmpl}"; done < <(find "$d" -name '*.tmpl' -print0)
    for r in $RUNTIME_FILES; do mkdir -p "$d/${r%/*}"; [[ -e "$d/$r" ]] || : > "$d/$r"; done
    [[ -f "$d/README.md" ]] || printf '# stand-in\n' > "$d/README.md"
    if [[ ! -f "$d/scripts/check-docs.sh" ]]; then out="$out$st: scripts/check-docs.sh is not seeded"$'\n'; rm -rf "$d"; continue; fi
    res=$(cd "$d" && files=() && while IFS= read -r f; do files+=("$f"); done < <(find docs -name '*.md' | LC_ALL=C sort) && { ((${#files[@]} == 0)) || bash scripts/check-docs.sh --raw "${files[@]}"; } 2>&1) && rc=0 || rc=$?
    [[ "$rc" -eq 0 ]] || out="$out$st: ${res//$'\n'/$'\n'$st: }"$'\n'
    rm -rf "$d"
  done
  report "$out" \
    "A seeded doc names a path a scaffolded project would not hold, so its own check-docs.sh fails it — reword the doc so it names no such path (say 'the src folder', not the slashed form), or seed the path" \
    "Every path the seeded docs name exists in every stack's seeded tree (checked by the seeded check-docs.sh itself)"
}

check_template_fragments_say_merge() {
  # A template file that is a fragment of a file the scaffold already ships (same relative path under
  # scaffold/<stack>/template, different content) must be merged, not copied: a step that says only "Copy"
  # overwrites the scaffold file and drops what the fragment lacks (security headers, coverage floor, plugins).
  # Rule: a doc line that names such a fragment as <skill-dir>/<path>/template/<stack>/<rel> (any of the four stacks) says Merge or
  # Insert and names the destination <rel> in backticks.
  header "Fragment templates: the step says Merge and names the destination"
  local out="" md line ref tpl st rel seeded
  local tick; tick=$(printf '\140')
  while IFS= read -r -d '' md; do
    while IFS= read -r line; do
      while IFS= read -r ref; do
        [[ -n "$ref" ]] || continue
        tpl="${ref#<skill-dir>/}"
        st="${tpl#*/template/}"; rel="${st#*/}"; st="${st%%/*}"
        seeded="$SKILLS_DIR/scaffold/$st/template/$rel"
        [[ -f "$seeded" ]] || continue
        tpl=$(find "$SKILLS_DIR" -path "*/${tpl}" -type f 2>/dev/null | head -n 1)
        [[ -n "$tpl" ]] && cmp -s "$seeded" "$tpl" && continue
        case "$line" in
          *Merge* | *Insert* ) ;;
          * ) out="$out$md: ${ref#<skill-dir>/} is a fragment of a seeded file, the step must say Merge"$'\n'; continue ;;
        esac
        case "$line" in
          *"${tick}${rel}${tick}"* ) ;;
          * ) out="$out$md: ${ref#<skill-dir>/} is a fragment, the step must name the destination ${tick}${rel}${tick}"$'\n' ;;
        esac
      done < <(printf '%s\n' "$line" | grep -oE '<skill-dir>/[A-Za-z0-9_./-]+/template/(nextjs|nestjs|vite-react|fastapi)/[A-Za-z0-9_./-]+')
    done < <(grep -E '/template/(nextjs|nestjs|vite-react|fastapi)/' "$md" 2>/dev/null)
  done < <(find "$SKILLS_DIR" -name '*.md' ! -path '*/template/*' ! -path '*/template-*/*' -print0 2>/dev/null)
  report "$out" \
    "A step points at a fragment template without Merge and a destination — say Merge the <part> into the project's existing <file>" \
    "Every step that points at a fragment template says Merge and names the destination"
}

check_seeded_pipefail_readers() {
  # A seeded script that sets pipefail must not pipe into a reader that can quit before the writer
  # finishes: grep -q (any flag spelling, also -m, -l, -L), head, sed with q, awk with an exit outside
  # END, or read. Past 64 KB the writer is killed (EPIPE), the pipeline returns non-zero, and a real
  # match reads as no match, so a gate is skipped. Use printf piped into a reader that reads to the end,
  # a case match or a temp file you check. No waiver comment exists. The scan covers every .sh, .envsh, .yml
  # and .yaml file in a template tree and under migrate/general that sets pipefail, and the inline
  # run/script blocks of the CI yaml. Heredoc bodies and backtick bodies are skipped. A file the
  # tokenizer cannot finish also fails, the scanner must report every file it was given (a crash
  # part way fails the lint), and the four anchor scripts must still set pipefail, so neither a parse
  # failure nor dropping pipefail can hide a pipe. Forms caught: a reader behind xargs, timeout, sudo,
  # stdbuf, nice, ionice or nohup; a reader inside a { } group or ( ) subshell that is fed by a pipe;
  # a piped while, until or for loop whose body can break, return or exit; abbreviated long options
  # such as --max=1, --m=1 or --q (an option that exactly names a known grep option that keeps
  # reading, such as --file=, is left alone). Flagged on purpose, conservative: a subshell (exit 1)
  # inside a piped loop body, and a prefix that GNU grep rejects as ambiguous. Will not catch, a
  # closed list: a reader hidden inside a shell function, inside another script that the pipe runs,
  # or inside a quoted sh -c or bash -c string. TIMELESS.
  header "Seeded pipefail scripts do not pipe into an early-exit reader"
  if ! have_python; then
    fail "python3 is required for this check"
    return
  fi
  local py out hits anchors a missing="" scan_list expected scanned
  read -r -d '' py <<'PY' || true
import json, os, re, sys


WHY = "the reader can exit before the writer finishes, so under pipefail a real match reads as no match; use printf piped into a reader that reads to the end (grep without -q, with >/dev/null), a case match or a temp file you check"
PREFIX = ("command", "builtin", "env", "exec", "time", "nice", "!", "{", "(", "if", "then", "do", "else", "while", "until")
WRAPPERS = ("xargs", "timeout", "sudo", "stdbuf", "nice", "ionice", "nohup")
READERS = ("grep", "egrep", "fgrep", "ggrep", "head", "ghead", "sed", "gsed", "awk", "gawk", "mawk", "nawk", "read")
LOOPS = ("while", "until", "for")
QUITTING_LONG = ("quiet", "silent", "max-count", "files-with-matches", "files-without-match")
KEEPING_LONG = ("extended-regexp", "fixed-strings", "basic-regexp", "perl-regexp", "regexp", "file", "ignore-case", "no-ignore-case", "word-regexp", "line-regexp", "null-data", "no-messages", "invert-match", "version", "help", "byte-offset", "line-number", "line-buffered", "with-filename", "no-filename", "label", "only-matching", "text", "directories", "devices", "recursive", "dereference-recursive", "include", "exclude", "exclude-from", "exclude-dir", "count", "color", "colour", "binary-files", "binary", "unix-byte-offsets", "initial-tab", "null", "after-context", "before-context", "context", "group-separator", "no-group-separator")
ASSIGN = re.compile(r"[A-Za-z_][A-Za-z0-9_]*=")
KEYS = ("run", "script", "bash", "powershell", "pwsh", "inlineScript", "command")


class Parser:
    def __init__(self, text, base_lines):
        self.t = text
        self.n = len(text)
        self.lines = base_lines
        self.hits = []
        self.problems = []
        self.pending = []
        self.ctx = None

    def line_at(self, i):
        return self.lines[min(i, self.n - 1)] if self.n else 1

    def run(self):
        end = self.commands(0, False)
        if self.pending:
            self.problems.append((self.line_at(self.n - 1), "heredoc is never closed"))
        return end

    def judge(self, chain, ctx):
        for seg in chain:
            self.track(seg, ctx)
            if seg["pipe"] and not seg["dead"]:
                self.reader(seg)

    def lead(self, text):
        words = text.split()
        k = 0
        while k < len(words) and (ASSIGN.match(words[k]) or words[k] in PREFIX):
            k += 1
        if k < len(words) and words[k].startswith("(") and len(words[k]) > 1:
            words[k] = words[k].lstrip("(")
        return words, k

    def track(self, seg, ctx):
        text = seg["text"]
        body = re.sub(r"""'[^']*'|"(?:\\.|[^"\\])*\"""", "", text)
        stripped = body.strip()
        words, k = self.lead(text)
        first = words[k] if k < len(words) else ""
        raw = text.split()
        r = 0
        while r < len(raw) and (ASSIGN.match(raw[r]) or raw[r] in ("!", "{", "(", "then", "do", "else")):
            r += 1
        head = raw[r] if r < len(raw) else ""
        if ctx["loop"] > 0 and not seg["dead"]:
            if head in LOOPS:
                ctx["loop"] += 1
            elif first == "done":
                ctx["loop"] -= 1
            elif first in ("return", "exit") or (first == "break" and ctx["loop"] == 1):
                self.hits.append((seg["line"], "piped loop body can " + first + " before the writer finishes: " + WHY))
        elif seg["pipe"] and head in LOOPS and not seg["dead"]:
            ctx["loop"] = 1
        opener = False
        if seg["pipe"] and not seg["dead"]:
            if stripped.startswith("{"):
                ctx["stack"].append("{")
                opener = True
            elif stripped.startswith("(") and not stripped.startswith("(("):
                opener = True
                if body.count("(") > body.count(")"):
                    ctx["stack"].append("(")
        if not opener and ctx["stack"]:
            if ctx["stack"][-1] == "{" and stripped.startswith("}"):
                ctx["stack"].pop()
            elif ctx["stack"][-1] == "(" and body.count(")") > body.count("("):
                ctx["stack"].pop()

    def reader(self, seg):
        text = seg["text"]
        words, k = self.lead(text)
        if k >= len(words):
            return
        loop_cond = any(w in ("while", "until") for w in text.split()[:k])
        if os.path.basename(words[k]) in WRAPPERS:
            for j in range(k + 1, len(words)):
                if os.path.basename(words[j]) in READERS:
                    k = j
                    break
        name = os.path.basename(words[k])
        rest = " ".join(words[k + 1:])
        line = seg["line"]
        if name in ("grep", "egrep", "fgrep", "ggrep") and self.grep_quits(words[k + 1:]):
            self.hits.append((line, "pipe into grep that quits at the first match: " + WHY))
        elif name in ("head", "ghead"):
            self.hits.append((line, "pipe into head: " + WHY))
        elif name in ("sed", "gsed") and re.search(r"""(^|[\s'";{}0-9$/!])[qQ]([0-9]+)?(?=$|[\s'";}])""", rest):
            self.hits.append((line, "pipe into sed that quits: " + WHY))
        elif name in ("awk", "gawk", "mawk", "nawk") and self.awk_exits(rest):
            self.hits.append((line, "pipe into awk that exits before the end of input: " + WHY))
        elif name == "read" and not loop_cond:
            self.hits.append((line, "pipe into read: " + WHY))

    def grep_quits(self, args):
        for w in args:
            if w == "--":
                break
            if w.startswith("--"):
                opt = w[2:].split("=", 1)[0]
                if opt in KEEPING_LONG:
                    continue
                if opt and any(q.startswith(opt) for q in QUITTING_LONG):
                    return True
                continue
            if w.startswith("-") and len(w) > 1:
                for c in w[1:]:
                    if c in "qmlL":
                        return True
                    if c in "efABCDd":
                        break
        return False

    def awk_exits(self, prog):
        prog = re.sub(r'"(?:\\.|[^"\\])*"', '""', prog)
        prog = re.sub(r"(?<![\w)\]])/(?:\\.|[^/\\\n])+/", "//", prog)
        spans = []
        for m in re.finditer(r"\bEND\s*\{", prog):
            depth, j = 1, m.end()
            while j < len(prog) and depth:
                depth += (prog[j] == "{") - (prog[j] == "}")
                j += 1
            spans.append((m.start(), j))
        for m in re.finditer(r"\bexit\b", prog):
            if not any(a <= m.start() < b for a, b in spans):
                return True
        return False

    def commands(self, i, in_sub):
        t, n = self.t, self.n
        chain = []
        seg = None
        depth = 0

        ctx = {"stack": [], "loop": 0}

        def new(pipe, at):
            nonlocal seg
            seg = {"pipe": pipe or bool(ctx["stack"]), "text": "", "line": self.line_at(at), "dead": False, "started": False}
            chain.append(seg)

        def add(s, at):
            if seg is None:
                new(False, at)
            if not seg["started"] and s.strip():
                seg["started"] = True
                seg["line"] = self.line_at(at)
            seg["text"] += s

        def flush():
            nonlocal chain, seg
            self.judge(chain, ctx)
            chain, seg = [], None

        new(False, i)
        while i < n:
            c = t[i]
            if c == "\\":
                if i + 1 < n and t[i + 1] == "\n":
                    add(" ", i)
                    i += 2
                else:
                    add(t[i:i + 2], i)
                    i += 2
                continue
            if c == "#" and (i == 0 or t[i - 1] in " \t\n;(&|"):
                while i < n and t[i] != "\n":
                    i += 1
                continue
            if c == "'":
                j = t.find("'", i + 1)
                if j < 0:
                    self.problems.append((self.line_at(i), "single quote is never closed"))
                    return n
                add(t[i:j + 1], i)
                i = j + 1
                continue
            if c == "$" and t.startswith("$'", i):
                j = i + 2
                while j < n and t[j] != "'":
                    j += 2 if t[j] == "\\" else 1
                add(t[i:j + 1], i)
                i = j + 1
                continue
            if c == '"':
                j = self.dquote(i + 1)
                if j < 0:
                    self.problems.append((self.line_at(i), "double quote is never closed"))
                    return n
                add(t[i:j], i)
                i = j
                continue
            if c == "`":
                j = t.find("`", i + 1)
                if j < 0:
                    self.problems.append((self.line_at(i), "backtick is never closed"))
                    return n
                add(t[i:j + 1], i)
                i = j + 1
                continue
            if t.startswith("$((", i):
                j = t.find("))", i)
                j = n - 1 if j < 0 else j + 1
                add(t[i:j + 1], i)
                i = j + 1
                continue
            if t.startswith("$(", i) or t.startswith("<(", i) or t.startswith(">(", i):
                start = i
                j = self.sub(i + 2)
                add(t[start:j], start)
                i = j
                continue
            if c == "<" and t.startswith("<<<", i):
                add("<<<", i)
                i += 3
                continue
            if c == "<" and t.startswith("<<", i):
                m = re.compile(r"<<(-?)[ \t]*(?:'([^'\n]*)'|\"([^\"\n]*)\"|\\?([A-Za-z0-9_]+))").match(t, i)
                if m:
                    self.pending.append((m.group(1) == "-", m.group(2) or m.group(3) or m.group(4)))
                    add(m.group(0), i)
                    i = m.end()
                    continue
            if c == "\n":
                i += 1
                if self.pending:
                    i = self.heredocs(i)
                if seg is not None and seg["text"].strip() == "" and len(chain) > 1 and seg["pipe"]:
                    continue
                flush()
                new(False, i)
                continue
            if c == "|":
                pipe = not t.startswith("||", i)
                i += 2 if not pipe else (2 if t.startswith("|&", i) else 1)
                if not pipe:
                    flush()
                    new(False, i)
                else:
                    new(True, i)
                continue
            if c == "&" and t.startswith("&&", i):
                flush()
                i += 2
                new(False, i)
                continue
            if c == ";":
                flush()
                i += 1
                new(False, i)
                continue
            if c == "(" and t.startswith("((", i) and (seg is None or (seg["text"].split() or [""])[-1] in ("", "for", "if", "then", "do", "while", "until", "else", "elif", "!")):
                j = self.arith(i)
                add(t[i:j], i)
                i = j
                continue
            if c == "(":
                depth += 1
                add(c, i)
                i += 1
                continue
            if c == ")":
                if depth:
                    depth -= 1
                    add(c, i)
                    i += 1
                    continue
                if in_sub:
                    flush()
                    return i + 1
                for s in chain:
                    s["dead"] = True
                flush()
                i += 1
                new(False, i)
                continue
            add(c, i)
            i += 1
        flush()
        return i

    def sub(self, i):
        return self.commands(i, True)

    def arith(self, i):
        t, n = self.t, self.n
        depth = 0
        while i < n:
            if t[i] == "(":
                depth += 1
            elif t[i] == ")":
                depth -= 1
                if depth == 0:
                    return i + 1
            i += 1
        return n

    def dquote(self, i):
        t, n = self.t, self.n
        while i < n:
            c = t[i]
            if c == "\\":
                i += 2
            elif c == '"':
                return i + 1
            elif t.startswith("$((", i):
                j = t.find("))", i)
                i = n if j < 0 else j + 2
            elif t.startswith("$(", i):
                i = self.sub(i + 2)
            elif c == "`":
                j = t.find("`", i + 1)
                if j < 0:
                    return -1
                i = j + 1
            else:
                i += 1
        return -1

    def heredocs(self, i):
        t, n = self.t, self.n
        while self.pending and i <= n:
            dash, word = self.pending.pop(0)
            while i < n:
                j = t.find("\n", i)
                j = n if j < 0 else j
                row = t[i:j]
                i = min(j + 1, n)
                if (row.lstrip("\t") if dash else row) == word:
                    break
            else:
                self.pending = []
                self.problems.append((self.line_at(n - 1), "heredoc %s is never closed" % word))
                return n
        return i


def sets_pipefail(text):
    for row in text.split("\n"):
        if "pipefail" in row and not row.lstrip(" \t").startswith("#"):
            return True
    return False


KEY_ALT = "|".join(KEYS)
KEY_RE = re.compile(r"^( *)(?:-\s+)*([\"']?)(?:" + KEY_ALT + r")\2\s*:(?:\s+(.*))?$")
LOOSE_RE = re.compile(r"(?:^|[{,\[]|^\s*[-?]\s)\s*[\"']?(?:" + KEY_ALT + r")[\"']?\s*:|^\s*(?:-\s+)*\?\s+[\"']?(?:" + KEY_ALT + r")")
HEADER_RE = re.compile(r"^(?:[&!][^\s]*\s+)*[|>](?:[1-9][-+]?|[-+][1-9]?)?\s*(?:#.*)?$")
COMMENT_RE = re.compile(r"^\s*(?:#.*)?$")


def indent_of(row):
    return len(row) - len(row.lstrip(" "))


def scalar_text(val):
    if val.startswith('"'):
        end = 1
        while end < len(val):
            if val[end] == "\\":
                end += 2
                continue
            if val[end] == '"':
                break
            end += 1
        else:
            return None
        rest = val[end + 1:].strip()
        if rest and not rest.startswith("#"):
            return None
        try:
            return json.loads(val[: end + 1])
        except ValueError:
            return None
    if val.startswith("'"):
        end = 1
        while end < len(val):
            if val[end] == "'":
                if val[end + 1:end + 2] == "'":
                    end += 2
                    continue
                break
            end += 1
        else:
            return None
        rest = val[end + 1:].strip()
        if rest and not rest.startswith("#"):
            return None
        return val[1:end].replace("''", "'")
    if val[:1] in "[{*&!@`%" or val.startswith(("? ", "- ")):
        return None
    cut = val.find(" #")
    return val if cut < 0 else val[:cut].rstrip()


def yaml_blocks(text):
    rows = [r.rstrip("\r") for r in text.split("\n")]
    out, numbers, problems = [], [], []

    def refuse(k, why):
        problems.append((k + 1, "yaml form not understood (%s); scripts in it were not checked" % why))

    k = 0
    while k < len(rows):
        row = rows[k]
        m = KEY_RE.match(row)
        if re.match(r"^ *\t", row):
            refuse(k, "a tab in the indentation")
            k += 1
            continue
        if not m:
            if LOOSE_RE.search(row):
                refuse(k, "a script key in flow, complex or inline form")
            k += 1
            continue
        indent = indent_of(row)
        val = (m.group(3) or "").strip()
        body_start = k + 1
        if val == "" or val.startswith("#"):
            j = body_start
            while j < len(rows) and COMMENT_RE.match(rows[j]):
                j += 1
            if j < len(rows) and indent_of(rows[j]) > indent and re.match(r"^\s*[|>]", rows[j]) and HEADER_RE.match(rows[j].strip()):
                k = j
                val = rows[j].strip()
            else:
                lines = []
                while j < len(rows) and (rows[j].strip() == "" or indent_of(rows[j]) > indent):
                    lines.append((j, rows[j]))
                    j += 1
                if not any(t.strip() for _, t in lines):
                    refuse(k, "a script key with no value")
                    k += 1
                    continue
                for n, t in lines:
                    out.append(t.strip())
                    numbers.append(n + 1)
                out.append("")
                numbers.append(j)
                k = j
                continue
        if HEADER_RE.match(val):
            k += 1
            while k < len(rows) and (rows[k].strip() == "" or indent_of(rows[k]) > indent):
                out.append(rows[k])
                numbers.append(k + 1)
                k += 1
            out.append("")
            numbers.append(k)
            continue
        txt = scalar_text(val)
        if txt is None:
            refuse(k, "a quoted, flow or alias value that does not end on its line")
            k += 1
            continue
        k += 1
        cont = []
        while k < len(rows) and rows[k].strip() != "" and indent_of(rows[k]) > indent and not COMMENT_RE.match(rows[k]):
            cont.append(k)
            k += 1
        if cont:
            if val[:1] in "\"'":
                refuse(cont[0] - 1, "a quoted value that continues on the next line")
            for n in cont:
                out.append(rows[n].strip())
                numbers.append(n + 1)
        out.insert(len(out) - len(cont), txt)
        numbers.insert(len(numbers) - len(cont), cont[0] if cont else k)
        out.append("")
        numbers.append(k)
    return out, numbers, problems


def scan(path):
    # newline="" keeps a lone CR as a word character; only CR LF becomes LF, so a CRLF file is judged like its LF twin.
    with open(path, encoding="utf-8", errors="replace", newline="") as fh:
        text = fh.read().replace("\r\n", "\n")
    if not sets_pipefail(text):
        return [], [], False
    yaml_problems = []
    if path.endswith((".yml", ".yaml")):
        rows, numbers, yaml_problems = yaml_blocks(text)
        if not rows:
            return [], yaml_problems, True
        body = "\n".join(rows) + "\n"
        per_char = []
        for r, no in zip(rows, numbers):
            per_char.extend([no] * (len(r) + 1))
    else:
        body = text if text.endswith("\n") else text + "\n"
        per_char, no = [], 1
        for ch in body:
            per_char.append(no)
            if ch == "\n":
                no += 1
    p = Parser(body, per_char)
    p.run()
    return p.hits, yaml_problems + p.problems, True


def main():
    for path in sys.argv[1:]:
        hits, problems, sets = scan(path)
        if sets:
            print("SETS " + path)
        for line, msg in hits:
            print("HIT %s:%d: %s" % (path, line, msg))
        for line, msg in problems:
            print("PARSE %s:%d: %s" % (path, line, msg))
    print("DONE %d" % len(sys.argv[1:]))


main()
PY
  scan_list=$({
    template_files
    { (cd "$SKILLS_DIR" 2>/dev/null && find migrate/general -type f -name '*.sh') || true; } | sed "s|^|$SKILLS_DIR/|"
  } | grep -E '\.(sh|envsh|yml|yaml)$' | LC_ALL=C sort -u)
  out=$(xargs python3 -I -c "$py" <<<"$scan_list" || true)
  hits=$(grep -E '^(HIT|PARSE) ' <<<"$out" | sed -E 's/^(HIT|PARSE) //' || true)
  expected=$(grep -c . <<<"$scan_list" || true)
  scanned=$(awk '/^DONE / { n += $2 } END { print n + 0 }' <<<"$out")
  if [[ "$scanned" != "$expected" ]]; then
    hits="${hits:+$hits$'\n'}the scanner stopped early: it finished $scanned of $expected files (a crash or a killed process), so the files after it were not checked"
  fi
  anchors="scripts/gate-ratchet.sh .claude/ci-gates.sh scripts/check-supply-chain.sh .lefthook/commit-msg.sh"
  for a in $anchors; do
    grep -qxF "SETS $SKILLS_DIR/scaffold/shared/template/$a" <<<"$out" || missing="$missing$a "
  done
  if [[ -n "$missing" ]]; then
    hits="${hits:+$hits$'\n'}anchor script missing or no longer sets pipefail: $missing"
  fi
  report "$hits" \
    "A seeded pipefail script pipes into an early-exit reader (or cannot be parsed) — pipe printf into a reader that reads to the end (grep without -q, with >/dev/null), use a case match or a temp file you check" \
    "No seeded pipefail script pipes into an early-exit reader"
}

# Lines that hold the characters <<< but are not a here-string: "path<TAB>exact line", path relative to the skills folder.
HERE_STRING_ALLOW=()

check_seeded_here_strings() {
  # A here-string is written to a temp file before the command starts. When the temp folder is
  # unwritable or full, bash prints one error and the command reads nothing: a grep match test reads as
  # no match, a read leaves its variable empty, a loop runs no turns. A gate then passes unchecked. So
  # the lint does not parse bash: a seeded script that sets pipefail, and every hook, may not hold the
  # three characters <<< on any line, except a full-line comment (not one that follows a line ending in a backslash) and the exact lines in
  # HERE_STRING_ALLOW (text that is not a here-string, such as an awk pattern). An allow row that
  # matches no line fails, so a stale row cannot hide a later hit. A file that cannot be read fails and
  # the scanner must report every file it was given. Use printf piped into a reader that reads to the
  # end, a redirect, a case match or a process substitution instead. TIMELESS.
  header "Seeded pipefail scripts and hooks use no here-string"
  if ! have_python; then
    fail "python3 is required for this check"
    return
  fi
  local py out hits scan_list expected scanned allow
  read -r -d '' py <<'PY' || true
import os, sys

root = os.environ["HS_ROOT"].rstrip("/") + "/"
allow = {}
for row in os.environ.get("HS_ALLOW", "").split("\n"):
    if row:
        path, _, text = row.partition("\t")
        allow[(path, text)] = False


def is_comment(lines, i):
    # A full-line comment starts with # after blanks only (space and tab: Python lstrip() would also
    # strip U+00A0, U+2028, \x1c-\x1f and \x85, which bash reads as word characters), and the line before
    # does not end with a backslash (that joins the two lines, so the # is no comment). A CR before the
    # line break stays part of the line; it is not stripped as a blank, and a backslash before it still counts
    # as a joiner (fail closed: bash would not join there, so a comment line may be read as code, never the reverse).
    if i > 0 and lines[i - 1].rstrip("\r").endswith("\\"):
        return False
    return lines[i].lstrip(" \t").startswith("#")


def sets_pipefail(lines):
    return any("pipefail" in r and not is_comment(lines, i) for i, r in enumerate(lines))


for path in sys.argv[1:]:
    # newline="" keeps every CR: text mode would turn a lone CR into a line break, and a line such as
    # `grep -q x<CR># <<< "$v"` would then read as a comment while bash runs it (CR is a word character).
    with open(path, encoding="utf-8", errors="replace", newline="") as fh:
        lines = fh.read().split("\n")
    rel = path[len(root):] if path.startswith(root) else path
    if not (sets_pipefail(lines) or "/hooks/" in path):
        continue
    for n, text in enumerate(lines, 1):
        if "<<<" not in text or is_comment(lines, n - 1):
            continue
        if (rel, text) in allow:
            allow[(rel, text)] = True
            continue
        print("HIT %s:%d: <<< is a here-string; use a pipe or a redirect, or add a HERE_STRING_ALLOW row with a reason if it is not one" % (path, n))
for (rel, text), used in allow.items():
    if not used:
        print("HIT %s: HERE_STRING_ALLOW row matches no line: %s" % (rel, text))
print("DONE %d" % len(sys.argv[1:]))
PY
  scan_list=$({
    template_files
    { (cd "$SKILLS_DIR" 2>/dev/null && find migrate/general -type f -name '*.sh') || true; } | sed "s|^|$SKILLS_DIR/|"
  } | grep -E '\.(sh|envsh|yml|yaml)$' | LC_ALL=C sort -u)
  allow=$(printf '%s\n' ${HERE_STRING_ALLOW[@]+"${HERE_STRING_ALLOW[@]}"})
  out=$(printf '%s\n' "$scan_list" | HS_ROOT="$SKILLS_DIR" HS_ALLOW="$allow" xargs python3 -I -c "$py" || true)
  hits=$(printf '%s\n' "$out" | grep -E '^HIT ' | sed -E 's/^HIT //' || true)
  expected=$(printf '%s\n' "$scan_list" | grep -c . || true)
  scanned=$(printf '%s\n' "$out" | awk '/^DONE / { n += $2 } END { print n + 0 }')
  if [[ "$scanned" != "$expected" ]]; then
    hits="${hits:+$hits$'\n'}the scanner stopped early: it finished $scanned of $expected files, so the files after it were not checked"
  fi
  report "$hits" \
    "A seeded pipefail script or hook holds <<< — a here-string's temp file can fail to open and the command then reads nothing; pipe printf into a reader that reads to the end, use a redirect or a case match" \
    "No seeded pipefail script or hook holds <<<"
}

# ── RUN ALL CHECKS ─────────────────────────────────────────────────────────────

echo "=== Protostar skill lint ==="
echo "Checking: $SKILLS_DIR/"
echo ""
echo "TIMELESS"
check_no_cve_identifiers
check_no_jurisdiction_specific
check_no_hardcoded_secrets
check_no_ghost_agent_names
check_no_old_skill_prefix
check_no_comment_narration
check_owasp_llm_sections_complete
check_skillmd_description_length
check_ref_file_headers
check_skillmd_body_length
check_file_line_budget
check_nesting_depth
check_seeded_skills_scope_tools
check_no_unscoped_bash_grant
check_seeded_skill_paths_are_directories
check_no_toplevel_command_in_hooks
check_hook_command_uses_args_array
check_scaffold_seeds_complete_harness
check_template_trees_complete
check_no_template_skill_md
check_copy_script_single
check_seeded_pipefail_readers
check_seeded_here_strings
check_step0_before_install
check_migrate_hook_inventory_matches_kit
check_duplicated_iam_blocks_match
check_yaml_fences_parse
check_no_absolute_plugin_path
check_skilldir_refs_resolve
check_ref_header_prereq_suffix
check_no_husky
check_lefthook_prepare_has_fallback
check_no_bare_nextjs_route_handlers
check_no_postToolUse_full_test_suite
check_no_bare_pytest_invocation
echo ""
echo "ECOSYSTEM-ERA"
check_no_version_pins
check_no_bcrypt
check_no_deprecated_zod_flatten
check_no_middleware_ts
check_no_pragma_or_expires_headers
check_no_jest_apis_in_skills
check_no_globals_jest_in_vitest_projects
check_no_sync_secret_comparison
check_no_zod_string_format_methods
check_no_zod_deprecated_message_key
check_no_mypy_in_postToolUse
check_no_env_api_base_url_fallback
check_no_tanstack_isLoading
check_no_tanstack_isInitialLoading
check_no_starlette_startup_events
check_no_fastapi_orjson_response
check_security_seeds_present
check_template_security_defaults
check_harness_version_matches_plugin
check_agents_marker_not_drifted_to_semver
check_migrate_marker_literals_current
check_seeded_agents_paths_exist
check_seeded_docs_paths_exist
check_template_fragments_say_merge
echo ""

if [[ $FAILED -ne 0 ]]; then
  echo "=== LINT FAILED — fix the above before pushing ==="
  exit 1
fi

echo "=== All checks passed ==="
