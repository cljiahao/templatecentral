#!/bin/sh
# Exclusion-reason gate. Standard: every exclusion carries a "reason:" with text after it, and no reason excuses a broad exclude.
# Usage: sh scripts/check-exclude-reasons.sh [project-dir]   (default: the current directory)   TC_LIST=1 also prints allowed entries.
# Checked (exclusions): entries of exclude, ignore, ignorePatterns, coveragePathIgnorePatterns, excludedMutations, omit, exclude_lines,
#   exclude_also, do_not_mutate, paths_to_exclude and sonar.*exclusions / sonar.issue.ignore.* in vitest, jest, stryker, vite, nyc, c8,
#   .jscpd.json, package.json, pyproject.toml, .coveragerc, setup.cfg, tox.ini and sonar-project*.properties files; and inline markers
#   (eslint-disable, @ts-ignore, @ts-expect-error, @ts-nocheck, noqa, type: ignore, pyright: ignore, istanbul/c8/v8 ignore,
#   node:coverage, pragma: no cover, stryker disable) that start a comment in a .ts .tsx .js .jsx .mjs .cjs .mts .cts .py file.
# A reason is a comment (// or #) on the same line, or on the line directly above the entry, or directly above the list key (it then
#   covers the whole list), written "reason: <text>". A Sonar key takes its reason on the line above the key.
# Framework defaults need no reason: test files, type declarations, and node_modules, dist, build, coverage, .next, .venv at the root.
# Broad: an entry that is a whole source root or a whole file type (**, src/**, **/*.ts, ...) fails whatever the reason.
# Exit 0 clean, 1 on a finding, 2 on bad usage. Needs sh, awk, find (git when available).
# Will not catch: spread, variable or computed lists; a list written on one line after another entry; include lists, mutate lists and
#   coverage.py source; excludes on command lines; configs outside the project or reached by import or --config; YAML and karma configs;
#   a project with source and no coverage config; broad patterns that are not literally a root or type glob; marker text in a string;
#   exclusions of tools the plugin does not seed; a developer who skips hooks and CI.
set -u
export LC_ALL=C
dir=${1:-.}
[ -d "$dir" ] || { echo "check-exclude-reasons: not a directory: $dir" >&2; exit 2; }
cd "$dir" || exit 2

if command -v git > /dev/null 2>&1 && git rev-parse --is-inside-work-tree > /dev/null 2>&1; then
  files=$(git ls-files -co --exclude-standard)
else
  echo "check-exclude-reasons: NOTE not inside a git work tree, so every file except node_modules, .git and .venv is read" >&2
  files=$(find . \( -name node_modules -o -name .git -o -name .venv -o -name venv \) -prune -o -type f -print | sed 's|^\./||')
fi
[ -n "$files" ] || { echo "check-exclude-reasons: no source files and no coverage, Sonar or mutation config found; nothing to check."; exit 0; }

# Kind of each file: c = JS/JSON config, t = TOML, i = INI, p = Sonar properties, m = source with inline markers.
list=$(printf '%s\n' "$files" | awk '
  { n = $0; sub(/.*\//, "", n); k = ""
    if (n ~ /^(vitest|jest|stryker|\.stryker|nyc|vite)[^\/]*\.(js|ts|mjs|cjs|mts|cts|json)$/ || n ~ /^(\.nycrc|\.c8rc)/ || n == ".jscpd.json" || n == "package.json") k = "c"
    else if (n == "pyproject.toml") k = "t"
    else if (n ~ /^(\.coveragerc|setup\.cfg|tox\.ini)$/) k = "i"
    else if (n ~ /^sonar-project.*\.properties$/) k = "p"
    else if (n ~ /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts|py)$/ && $0 !~ /(^|\/)node_modules\//) k = "m"
    if (k != "") print k "\t" $0 }')

# One awk process reads every listed file (a process per file made a large tree slow). The list comes on stdin, one "kind<TAB>path" line per file; state is reset at each file and a file that cannot be read is skipped, as before.
out=$(printf '%s\n' "$list" | awk -v list="${TC_LIST:-}" '
  function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
  function hasreason(s) { return s ~ /(\/\/|#|\/\*)[ \t]*(-- *)?reason:[ \t]*[^ \t*\/]/ || s ~ /--[ \t]*reason:[ \t]*[^ \t*\/]/ }
  function isdef(e) { return e ~ /(^|\/)[^\/]*\.d\.ts$/ || e ~ /[.{](test|spec)[,.}]|(^|\/)test_[^\/]*\.py$|(^|\/)(tests?|__tests__)(\/|$)/ || e ~ /^\/?(node_modules|dist|build|coverage|\.next|\.venv|venv)(\/|$)/ || e == "pragma: no cover" }
  function broad(e,  x) { x = e; sub(/^\.?\//, "", x)
    return x ~ /^\*\*?(\/\*\*?)?$/ || x ~ /^(src|app|lib|libs|pages|components|server|api|backend|frontend|source|packages|apps|services|cmd|internal|pkg|modules)\/\*\*(\/\*)?$/ || x ~ /^(\*\*\/|(src|app|lib|server|backend|frontend)\/\*\*\/)?\*\.(\{[a-z,]+\}|ts|tsx|js|jsx|py)$/ }
  function entry(e, ln, covered) {
    e = trim(e); if (e == "") return
    if (broad(e)) { say(ln, "exclude entry \"" e "\" hides a whole source root or file type, and no reason excuses that. Fix: narrow it to the generated or vendored folder."); return }
    if (isdef(e)) { dflt++; if (list != "") print "ok\t" file ":" ln " framework default " e; return }
    if (covered) { ok++; if (list != "") print "ok\t" file ":" ln " has reason " e; return }
    say(ln, "exclude entry \"" e "\" has no reason. Fix: add a comment line directly above it: reason: <why it is not hand-written code>.")
  }
  function say(ln, m) { print "bad\tcheck-exclude-reasons: " file ":" ln " " m }
  function proc(raw) {
    line = raw; sub(/\r$/, "", line)
    if (kind == "m") {
      if (line ~ /(^|[ \t;{}])(\/\/|\/\*|#)[ \t]*(eslint-disable|@ts-ignore|@ts-expect-error|@ts-nocheck|noqa|type: ?ignore|pyright: ?ignore|istanbul ignore|[cv]8 ignore|node:coverage (disable|ignore)|pragma: ?no cover|stryker[ -]disable)/ && line !~ /(ignore|disable) (stop|end)/) {
        if (hasreason(line) || prev) ok++; else say(ln, "inline marker has no reason. Fix: add reason: <text> in the same comment or the comment line directly above.")
      }
      prev = (hasreason(line) && line ~ /^[ \t]*(\/\/|#|\/\*|\*)/); return
    }
    if (kind == "p") {
      if (line ~ /^[ \t]*$/ && !inl) prev = 0
      if (!inl && line ~ /^[ \t]*sonar\.[A-Za-z.]*(exclusions|inclusions|issue\.ignore\.[A-Za-z.]*)[ \t]*[=:]/) {
        key = ln; v = line; sub(/^[^=:]*[=:]/, "", v); covered = prev; inl = 1; vals = ""
      } else if (inl) v = line
      if (inl) { cont = (v ~ /\\[ \t]*$/); sub(/\\[ \t]*$/, "", v); vals = vals "," v
        if (!cont) { inl = 0; n = split(vals, a, ","); for (i = 1; i <= n; i++) if (trim(a[i]) != "") entry(a[i], key, covered) } }
      prev = (hasreason(line) && line ~ /^[ \t]*#/); return
    }
    iscom = (line ~ /^[ \t]*(\/\/|#)/)
    if (iscom) { if (hasreason(line)) prev = 1; return }
    if (line ~ /^[ \t]*$/) { prev = 0; if (kind == "i") inl = 0; return }
    keys = (kind == "c") ? "exclude|ignore|ignorePatterns|coveragePathIgnorePatterns|excludedMutations" : "omit|exclude_lines|exclude_also|do_not_mutate|paths_to_exclude"
    if (!inl && match(line, "(^|[{,])[ \t]*[\"\047]?(" keys ")[\"\047]?[ \t]*[:=]")) {
      keyr = prev; rest = substr(line, RSTART + RLENGTH)
      inl = 1; style = (rest ~ /\[/) ? "br" : "ind"; sub(/^[^\[]*\[/, "", rest); if (style == "ind") rest = trim(rest)
      if (style == "ind" && rest != "") entry(rest, ln, keyr || hasreason(line))
      if (style == "br") { r2 = rest; if (r2 ~ /\]/) { sub(/\].*/, "", r2); inl = 0 } ; while (match(r2, /["\047][^"\047]*["\047]/)) { entry(substr(r2, RSTART + 1, RLENGTH - 2), ln, keyr || hasreason(line)); r2 = substr(r2, RSTART + RLENGTH) } }
      prev = 0; return
    }
    if (inl) {
      if (style == "ind") { if (line ~ /^[ \t]/) { entry(line, ln, keyr || prev); prev = 0; return } else inl = 0 }
      else { r2 = line; if (r2 ~ /\]/) { sub(/\].*/, "", r2); inl = 0 }
        cv = keyr || prev || hasreason(line)
        while (match(r2, /["\047][^"\047]*["\047]/)) { entry(substr(r2, RSTART + 1, RLENGTH - 2), ln, cv); r2 = substr(r2, RSTART + RLENGTH) }
        prev = 0; return }
    }
    prev = 0
  }
  BEGIN {
    while ((getline rec < "/dev/stdin") > 0) {
      if (rec == "") continue
      tab = index(rec, "\t"); kind = substr(rec, 1, tab - 1); file = substr(rec, tab + 1)
      prev = 0; inl = 0; keyr = 0; ln = 0
      while ((getline raw < file) > 0) { ln++; proc(raw) }
      close(file)
    }
    print "n\t" ok + 0 "\t" dflt + 0
  }')

bad=$(printf '%s\n' "$out" | grep -c '^bad')
printf '%s\n' "$out" | grep '^bad' | cut -f2- >&2
[ -z "${TC_LIST:-}" ] || printf '%s\n' "$out" | grep '^ok' | cut -f2-
if [ "$bad" -gt 0 ]; then
  echo "check-exclude-reasons: $bad problem(s); see the Fix lines above." >&2
  exit 1
fi
ok=$(printf '%s\n' "$out" | awk -F'\t' '$1 == "n" { a += $2; b += $3 } END { print a + 0, b + 0 }')
echo "check-exclude-reasons: OK. ${ok% *} exclude(s) carry a reason, ${ok#* } framework default(s) need none."
