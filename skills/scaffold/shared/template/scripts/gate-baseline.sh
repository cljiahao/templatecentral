#!/usr/bin/env bash
# Gate baseline: let a gate fail only on NEW findings. Findings that existed at adoption are recorded once in .claude/gate-baseline.txt and may only shrink.
# Scope is closed: ten gates only, lint (eslint or ruff), types (tsc or pyright), check-workflows.sh, check-dockerfile.sh (with its hadolint output), check-docs.sh --raw, check-duplicate-tests.sh, check-exclude-reasons.sh, check-dead-code.sh, test-budget.sh and check-route-logging.mjs.
# Usage: gate-baseline.sh [-C <project-dir>] [-f <baseline-file>] <command> ...
#   record <gate> <adapter> [--tool NAME] [--rc N]   stdin = the gate's output. Writes the gate's findings and one gate line (the tool that ran) into the file, even with zero findings. A recorded gate must match exactly (use prune to shrink).
#   check  <gate> <adapter> [--tool NAME] [--rc N] [--strict-stale]   stdin = the gate's output. Exit 1 on a finding that is not in the file, on a different tool than the recorded one, on output it cannot parse, or on a tool that failed without findings. Prints REMOVABLE for entries that match nothing now.
#   prune  <gate> <adapter> [--tool NAME] [--rc N]   stdin = the gate's output. Removes entries that match nothing and lowers counts; never adds.
#   validate                           Format only: exit 1 when the file is missing, an older version, unsorted, duplicated, has a carriage return or is unparsable. It does not compare with an earlier version; growth does that.
#   growth <base-ref> [<head-ref>]     Exit 1 when the file at head (default HEAD) has an entry or count that the file at <base-ref> lacks, or lacks or changes a gate line the base has; prints WEAKENED/UNREADABLE lines in the format gate-ratchet.sh uses.
#   run <record|dry|check|prune> [gate]   Runs the project's lint, type check and seeded check scripts itself and applies the command to each (gates: lint types workflows dockerfile docs duplicate-tests exclude-reasons deadcode test-budget route-logging).
#     run check and run prune fail when a recorded gate does not apply now or runs with another tool than the recorded one.
#   apply <gate> --tool NAME --rc N --out FILE --err FILE   Judges the captured output of a wired gate command (used by gate-baselined.sh). Exit 0 pass, 1 fail, 2 cannot apply; a tool the gate does not know exits 2, and a gate the file does not record returns the command exit code.
# dup adapter (check-duplicate-tests.sh): a "FAIL path:line: message" line; the fingerprint is the message with every ":<digits>" removed plus a content hash of each listed test body, so a moved test matches, a further copy (a changed count or case list) is new, and a body rewritten behind the same message is new. excl adapter (check-exclude-reasons.sh): a "check-exclude-reasons: path:line message" line plus a content hash of that source line, and the one project-wide "no coverage, Sonar or mutation config found" finding under the file ".".
#   Both are strict: any line that is not a finding, a NOTE or a known summary line is output the adapter cannot read, so the gate fails and nothing is recorded, with or without findings next to it. A scanner that failed prints such a line, so it fails closed too.
# budget adapter (test-budget.sh, the ratio gate): one breach line "<app>: test LOC T vs source LOC S: R per 100 source LOC, limit L (TEST_BUDGET_MAX_RATIO)" per app over the limit. An entry is the app label, count T0 (test LOC) and fingerprint "src=S0" (source LOC) at adoption; the limit is read from the breach line itself, so it is the one the gate used.
#   Integer arithmetic only, T, S, T0 and S0 of at most 7 digits, S and S0 above 0, the limit at most 5 integer digits and 3 decimals (cut down); anything else is output or an entry that cannot be read.
#   With S > S0 the app passes only when (T - T0) * 100 <= limit * (S - S0): the recorded debt is frozen and new work meets the normal limit. An app under the limit passes with or without an entry.
#   An entry for an app that no longer breaches is only a REMOVABLE notice; prune drops it, and lowers T0 when the app holds fewer test lines at the same or more source. A raised T0 or a changed S0 is a new key or a higher count, so growth refuses it. A line the adapter cannot read, such as the "... and N more" line of a long list, fails the gate.
#   With S <= S0 the source did not grow, so the app passes whatever T is (this replaces the older rule that a shrunk source may not raise the ratio): day-two tests for existing code are never refused. Limit: that allowance banks nothing, so a later change that adds source is measured against the baseline T0 and must carry the tests added before it too; the gate has no history to tell them apart. Not caught: tests that exist but assert nothing, and source deleted to make room for tests (other gates own both).
# routelog adapter (check-route-logging.mjs, Next.js only): one finding line "<file>:<line>: <METHOD>: <message>" per API route handler that is not wrapped in withLogging(). An entry is the file, a count and the message, which names the handler (GET, POST ...); the line number is never recorded, so a moved handler matches and a second unlogged handler in the same file is new. Parsing is the colon adapter's; the pass and failure header lines of the script are the known summary lines.
#   The growth guard is the one every entry has: a new entry or a higher count is growth. A new handler without logging fails in a recorded file and in a new file alike, because only the recorded (file, handler) pairs are forgiven.
#   Not caught: a logging call that exists but logs nothing useful, a handler wrapped in withLogging() that does nothing with it, and a route handler outside src/app/api (the script's own scope).
# Adapters (what each gate prints today): colon = "path:line[:col]: message" (eslint -f json converted to this form, ruff --output-format concise, check-workflows.sh, check-dockerfile.sh) and the hadolint form "path:line CODE level: message";
#   tsc = "path(line,col): error TSnnnn: message" (tsc --pretty false); pyright = "  path:line:col - error: message (rule)".
# --rc N is the tool's exit code (default 1). A line is a finding first; only a line that is not a finding and matches one known full-line summary is a summary.
# At rc 0 a line that is neither is tool noise and is ignored, unless the output holds no finding and no summary line, so output of only unreadable lines fails; at a non-zero rc it fails. Empty output at rc 0 is clean for ruff, tsc and pyright, and a parse failure for eslint, whose json is never empty. A script gate (workflows, dockerfile) needs a finding or a summary line even at rc 0.
# run check, run dry and apply share one verdict function: only the tool's own finding exit code is judged (eslint, ruff, pyright, script 1; tsc 1 or 2), any other code fails, and output is judged at every exit code, rc 0 included, so a new finding fails whatever the command exited with.
# stdout is judged strictly. stderr is judged only for a line in the adapter's finding shape or an "error TSnnnn" line; any other stderr line is passed through to the caller's stderr. A script gate prints findings on stderr, so it runs with 2>&1; at a finding exit code its lines that are neither finding nor summary are ignored when the output holds at least one finding or summary line, and empty output still fails.
# run dry has no baseline to compare with, so it reports whether the same output could be recorded. record replaces a v1 file with a NOTE. Colour, cursor and hyperlink escape sequences and carriage returns are stripped first.
# File format (version 2): line 1 is "# templatecentral gate baseline v2"; then one gate line per recorded gate, "# gate" TAB gate TAB tool, sorted by gate; then one line per entry: gate TAB file TAB count TAB fingerprint, sorted bytewise by gate, file, fingerprint.
# The fingerprint is the message with spaces collapsed, never the line number, so moved code matches and a second copy (count + 1) is new. A renamed file is new. validate, check, prune and growth fail on a version 1 file; record replaces it.
# Exit 0 ok, 1 a finding or growth, 2 a usage error or an unusable file. Nothing is read from .env files; no network. Needs bash 3.2+, POSIX awk, sort; git for growth.
# Not caught: a developer editing outside git or hooks on their own machine and never opening a pull request; git commit --no-verify locally; a hand-made push to a host with no CI; a tool the baseline has no adapter for.
set -u

TAB=$(printf '\t')
CR=$(printf '\r')
NL='
'
HEADER='# templatecentral gate baseline v2'
HEADER_V1='# templatecentral gate baseline v1'
die() { echo "gate-baseline: $1" >&2; exit 2; }
  . "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "gate-baseline: scripts/lib.sh is missing or unreadable" >&2; exit 2; }
  declare -F tc_lib_loaded > /dev/null || { echo "gate-baseline: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

ROOT=.
BFILE=
while [ $# -gt 0 ]; do
  case "$1" in
    -C) shift; [ $# -gt 0 ] || die "-C needs a directory"; ROOT=$1 ;;
    -f) shift; [ $# -gt 0 ] || die "-f needs a path"; BFILE=$1 ;;
    *) break ;;
  esac
  shift
done
[ $# -gt 0 ] || die "usage: gate-baseline.sh [-C dir] [-f file] <record|check|prune|validate|growth|run> ..."
CMD=$1
shift
ROOT_LOGICAL=$ROOT
if ! ROOT=$(cd -P -- "$ROOT" 2>/dev/null && pwd -P); then die "cannot enter $ROOT_LOGICAL"; fi
BREL=${BFILE:-.claude/gate-baseline.txt}
case "$BREL" in /*) BPATH=$BREL ;; *) BPATH=$ROOT/$BREL ;; esac
case "$BREL$ROOT" in *"$NL"*|*"$TAB"*) die "a path contains a newline or tab" ;; esac

W=$(mktemp -d "${TMPDIR:-/tmp}/gatebl.XXXXXX") || die "cannot create a temp dir"
trap 'rm -rf "$W"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

valid_gate() { case "$1" in ''|*[!a-z0-9-]*) return 1 ;; esac; return 0; }
valid_adapter() { case "$1" in colon|tsc|pyright|dup|excl|budget|routelog) return 0 ;; esac; return 1; }

# abs_roots: the absolute project roots to strip from a message, one per line; a relative or root-only path is never one.
abs_roots() {
  local r out=
  for r in "$ROOT" "$ROOT_LOGICAL"; do
    while [ "${r%/}" != "$r" ]; do r=${r%/}; done
    case "$r" in
      /?*) case "$NL$out$NL" in *"$NL$r$NL"*) ;; *) out="$out$r$NL" ;; esac ;;
    esac
  done
  printf '%s' "${out%"$NL"}"
}

# norm <adapter>: stdin to "file TAB fingerprint TAB original line"; a line it cannot read becomes "! TAB TAB line", a summary line "= TAB TAB line".
# A line is tried as a finding first; it is a summary only when it is not a finding and matches one full-line pattern.
norm() {
  LC_ALL=C GB_PROJ="$ROOT" GB_ROOTS="$ROOT$NL$ROOT_LOGICAL" GB_ABS="$(abs_roots)" awk -v ad="$1" '
    function collapse(s) { gsub(/[[:space:]]+/, " ", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    function relpath(p,   i, r) {
      for (i = 1; i <= nr; i++) { r = R[i] "/"; if (R[i] != "" && index(p, r) == 1) { p = substr(p, length(r) + 1); break } }
      while (index(p, "./") == 1) p = substr(p, 3)
      return p
    }
    function boundary(o, s, i,   c) {
      c = i > 1 ? substr(s, i - 1, 1) : substr(o, length(o), 1)
      return c == "" || c ~ /[[:space:]'"'"'"`(\[=]/
    }
    function strip_roots(s,   i, r, out, rest, p) {
      for (i = 1; i <= na; i++) {
        r = A[i] "/"; out = ""; rest = s
        while ((p = index(rest, r)) > 0) {
          if (boundary(out, rest, p)) { out = out substr(rest, 1, p - 1); rest = substr(rest, p + length(r)) }
          else { out = out substr(rest, 1, p + length(r) - 1); rest = substr(rest, p + length(r)) }
        }
        s = out rest
      }
      return s
    }
    function strip_store(s,   out, rest) {
      out = ""; rest = s
      while (match(rest, /\/[^[:space:]'"'"'"`()]*node_modules\/\.pnpm\//)) {
        if (boundary(out, rest, RSTART)) { out = out substr(rest, 1, RSTART - 1) "node_modules/.pnpm/"; rest = substr(rest, RSTART + RLENGTH) }
        else { out = out substr(rest, 1, RSTART); rest = substr(rest, RSTART + 1) }
      }
      return out rest
    }
    function srcline(f, n,   k) {
      if (!(f in LN)) {
        k = 0
        while ((getline l < f) > 0) LC[f, ++k] = l
        close(f); LN[f] = k
      }
      return n >= 1 && n <= LN[f] ? LC[f, n] : ""
    }
    # The hash is two polynomial sums (mod 2^31-1 and mod 2147483629), about 62 bits, added over the locations so their order is lost. It tells a changed body from an unchanged one; it is not collision resistant by design.
    # awk runs under LC_ALL=C, so every byte, including bytes >= 128, is one character and hashes by its own value.
    function acc(t,   i, c) {
      for (i = 1; i <= length(t); i++) { c = index(CH, substr(t, i, 1)); h1 = (h1 * 257 + c) % 2147483647; h2 = (h2 * 509 + c) % 2147483629 }
      h1 = (h1 * 257 + 10) % 2147483647; h2 = (h2 * 509 + 10) % 2147483629
    }
    # locid: hash the source at path:line. An unreadable file, a line outside it or a blank line sets badloc, which makes the finding an unreadable line, so the gate fails closed.
    # line mode: the one line. body mode: the line itself unless it only opens the block (ends in a colon, brace, bracket or open parenthesis), then every following line indented deeper than it (a closer at the base indent that starts with ) or ] does not end the scan).
    # An opener line with no deeper-indented line after it (an unindented body, an empty body, the last line of the file) has no body this scan can delimit: it sets badloc, so the gate fails closed and nothing is recorded. No path leaves the id at the empty-hash start value (7, 11): the final guard turns that into badloc too.
    function locid(p, n,   f, k, base, t, nb, op) {
      f = p ~ /^\// ? p : PROJ "/" p
      h1 = 7; h2 = 11
      srcline(f, n)
      if (n < 1 || n > LN[f]) { badloc = 1; return }
      t = srcline(f, n)
      if (collapse(t) == "") { badloc = 1; return }
      if (mode == "line") acc(collapse(t))
      else {
        match(t, /^[ \t]*/); base = RLENGTH; nb = 0
        op = t ~ /[:{(\[][ \t]*$/
        if (!op) acc(collapse(t))
        for (k = n + 1; k <= LN[f] && k < n + 400; k++) {
          t = srcline(f, k)
          if (t ~ /^[[:space:]]*$/) continue
          match(t, /^[ \t]*/)
          if (RLENGTH <= base && t !~ /^[ \t]*[)\]]/) break
          acc(collapse(t)); nb++
        }
        if (op && nb == 0) badloc = 1
      }
      if (h1 == 7 && h2 == 11) badloc = 1
    }
    function bodyhash(spec, md,   n, i, a, t, seen, s1, s2, loc) {
      mode = md; s1 = 0; s2 = 0
      n = split(spec, a, "\n")
      for (i = 1; i <= n; i++) {
        if (a[i] == "" || (a[i] in seen)) continue
        seen[a[i]] = 1
        t = a[i]; match(t, /:[0-9]+$/)
        loc = substr(t, 1, RSTART - 1)
        locid(loc, substr(t, RSTART + 1) + 0)
        s1 = (s1 + h1) % 2147483647; s2 = (s2 + h2) % 2147483629
      }
      return " [body " s1 "-" s2 "]"
    }
    function flush() {
      if (have) { printf "%s\t%s\t%s\n", collapse(relpath(pf)), collapse(strip_store(strip_roots(pm))), po }
      have = 0
    }
    function is_summary(l) {
      if (ad == "budget") return (l ~ /^test-budget: FAIL, [0-9]+ breach\(es\); fix per ADR-0001 \(test each behaviour once\)$/ || l ~ /^test-budget: ok\. / || l == "test-budget: ok, no source or test files")
      if (l ~ /^[0-9]+ problems?$/) return 1
      if (l ~ /^Found [0-9]+ errors?\.?$/ || l ~ /^Found [0-9]+ errors? in .+$/ || l ~ /^Found [0-9]+ errors? \([0-9]+ fixed, [0-9]+ remaining\)\.?$/) return 1
      if (l ~ /^\[\*\] [0-9]+ (potentially )?fixable with the `--fix` option( \([0-9]+ hidden (fix|fixes) can be enabled with the `--unsafe-fixes` option\))?\.$/) return 1
      if (l ~ /^No fixes available( \([0-9]+ hidden (fix|fixes) can be enabled with the `--unsafe-fixes` option\))?\.$/) return 1
      if (l ~ /^All checks passed!?$/) return 1
      if (ad == "routelog" && (l ~ /^Route logging check passed \([0-9]+ route file\(s\)\)\.$/ || l ~ /^Route logging check failed — every API handler must be wrapped in withLogging\(\):$/)) return 1
      if (l ~ /^check-dead-code: (ok \([0-9]+ app\(s\), no dead code\)|nothing checked: .+)$/) return 1
      if (l ~ /^check-(workflows|dockerfile): ok \([0-9]+ files?\)$/) return 1
      if (l ~ /^check-dockerfile: no Dockerfile found, nothing to check$/) return 1
      if (l ~ /^WARNING check-dockerfile: .+$/) return 1
      if (l ~ /^check-dockerfile: hadolint reported findings for .+ \(above\)\. Fix them\. .+$/) return 1
      if (ad == "dup" && (l ~ /^NOTE / || l ~ /^check-duplicate-tests: ok, [0-9]+ test cases compared, [0-9]+ read$/ || l == "check-duplicate-tests: nothing to check, no test files and no declared test script or config")) return 1
      if (ad == "excl" && (l ~ /^check-exclude-reasons: NOTE / || l ~ /^check-exclude-reasons: [0-9]+ problem\(s\); see the Fix lines above\.$/ || l ~ /^check-exclude-reasons: OK\. [0-9]+ exclude\(s\) carry a reason, [0-9]+ framework default\(s\) need none\.$/ || l == "check-exclude-reasons: no source files and no coverage, Sonar or mutation config found; nothing to check.")) return 1
      if (ad == "pyright" && (l ~ /^WARNING: there is a new pyright version available/ || l ~ /^Please install the new version or set PYRIGHT_PYTHON_FORCE_VERSION to/)) return 1
      if (ad == "pyright" && (l ~ /^[0-9]+ errors?, [0-9]+ warnings?, [0-9]+ informations?[ ]*$/ || l ~ /^([\/]|[A-Za-z]:[\\\/]).*$/)) return 1
      return 0
    }
    BEGIN { nr = split(ENVIRON["GB_ROOTS"], R, "\n"); na = ENVIRON["GB_ABS"] == "" ? 0 : split(ENVIRON["GB_ABS"], A, "\n"); esc = sprintf("%c", 27); bel = sprintf("%c", 7); PROJ = ENVIRON["GB_PROJ"]; CH = ""; for (i = 1; i < 256; i++) CH = CH sprintf("%c", i) }
    {
      line = $0
      gsub(esc "\\\\", bel, line)
      gsub(esc "\\][^" bel "]*" bel, "", line)
      gsub(esc "\\[[0-?]*[ -/]*[@-~]", "", line)
      sub(/\r$/, "", line)
      sub(/[[:space:]]+$/, "", line)
      if (line ~ /^[[:space:]]*$/) next
      found = 0
      if (ad == "tsc") {
        if (line !~ /^[[:space:]]/ && match(line, /\([0-9]+,[0-9]+\): /)) { nf = substr(line, 1, RSTART - 1); nm = substr(line, RSTART + RLENGTH); found = 1 }
      } else if (ad == "pyright") {
        if (match(line, /:[0-9]+:[0-9]+ - [a-z]+: /)) {
          nf = substr(line, 1, RSTART - 1); sub(/^[[:space:]]+/, "", nf)
          nm = substr(line, RSTART + index(substr(line, RSTART), " - ") + 2); found = 1
        }
      } else if (ad == "dup") {
        if (substr(line, 1, 5) == "FAIL ") {
          rest = substr(line, 6)
          if (match(rest, /:[0-9]+: /)) {
            nf = substr(rest, 1, RSTART - 1); ln = substr(rest, RSTART + 1, RLENGTH - 3); nm = substr(rest, RSTART + RLENGTH)
            if (nf != "" && nf !~ / /) {
              found = 1; spec = nf ":" ln
              lst = ""
              if (match(nm, /\([^()]*:[0-9]+[^()]*\)/)) lst = substr(nm, RSTART + 1, RLENGTH - 2)
              else if (match(nm, /Cases: .*\.$/)) { lst = substr(nm, RSTART + 7); sub(/\.$/, "", lst) }
              k = split(lst, la, ", "); for (j = 1; j <= k; j++) if (la[j] ~ /^[^ ]+:[0-9]+$/) spec = spec "\n" la[j]
              badloc = 0; gsub(/:[0-9]+/, "", nm); nm = nm bodyhash(spec, "body")
              if (badloc) found = 0
            }
          }
        }
      } else if (ad == "budget") {
        if (index(line, "\t") == 0 && match(line, /: test LOC [0-9]+ vs source LOC [0-9]+: [0-9.]+ per 100 source LOC, limit [0-9.]+ \(TEST_BUDGET_MAX_RATIO\)$/)) {
          nf = substr(line, 1, RSTART - 1)
          split(substr(line, RSTART + 11), bp, " ")
          bt = bp[1]; bs = bp[5]; sub(/:$/, "", bs); bl = bp[12]
          bi = bl; bf = ""
          if (index(bl, ".") > 0) { bi = substr(bl, 1, index(bl, ".") - 1); bf = substr(bl, index(bl, ".") + 1) }
          if (nf != "" && nf != "!" && nf != "=" && length(bt) <= 7 && length(bs) <= 7 && bs + 0 > 0 && bl !~ /\..*\./ && (bi bf) != "" && length(bi) <= 5) {
            flush()
            printf "%s\tsrc=%d\t%s\t%d\t%d\n", nf, bs + 0, line, bt + 0, (bi + 0) * 1000 + substr(bf "000", 1, 3)
            next
          }
        }
      } else if (ad == "excl") {
        pre = "check-exclude-reasons: "
        if (index(line, pre) == 1) {
          rest = substr(line, length(pre) + 1)
          if (match(rest, /:[0-9]+ /) && RSTART > 1 && substr(rest, 1, RSTART - 1) !~ / /) { nf = substr(rest, 1, RSTART - 1); ln = substr(rest, RSTART + 1, RLENGTH - 2); nm = substr(rest, RSTART + RLENGTH); found = 1; badloc = 0; nm = nm bodyhash(nf ":" ln, "line"); if (badloc) found = 0 }
          else if (rest ~ /^no coverage, Sonar or mutation config found, but the project has source files/) { nf = "."; nm = rest; sub(/ \(for example [^)]*\)/, "", nm); found = 1 }
        }
      } else {
        if (match(line, /:[0-9]+ [A-Z]+[0-9]+ (error|warning|info|style): /)) {
          nf = substr(line, 1, RSTART - 1); nm = substr(line, RSTART + 1); sub(/^[0-9]+ /, "", nm); found = 1
        } else if (match(line, /:[0-9]+(:[0-9]+)?: /)) { nf = substr(line, 1, RSTART - 1); nm = substr(line, RSTART + RLENGTH); found = 1 }
      }
      if (found) { flush(); pf = nf; pm = nm; po = line; have = 1; next }
      if (is_summary(line)) { flush(); printf "=\t\t%s\n", line; next }
      if ((ad == "tsc" || ad == "pyright") && line ~ /^[[:space:]]/ && have) { pm = pm " " line; po = po " " collapse(line); next }
      flush()
      printf "!\t\t%s\n", line
    }
    END { flush() }'
}

# file_gl <file>: the gate lines of a baseline file as "gate TAB tool". file_entries <file>: its entry lines.
file_gl() { tail -n +2 "$1" 2>/dev/null | awk -F'\t' '$1 == "# gate" { print $2 "\t" $3 }'; }
file_entries() { tail -n +2 "$1" 2>/dev/null | awk -F'\t' '$1 != "# gate"'; }

# validate_file <path> <label>: prints each problem, returns 1 when there is any.
validate_file() {
  local f=$1 label=$2 bad=0 out first
  if [ -L "$f" ]; then echo "gate-baseline: $label is a symlink" >&2; return 1; fi
  if [ ! -f "$f" ]; then echo "gate-baseline: $label is missing" >&2; return 1; fi
  first=$(head -n 1 "$f")
  if [ "$first" = "$HEADER_V1" ]; then echo "gate-baseline: $label is an older format (v1). Record it again: run harness-refresh.sh --apply --gate-baseline on the project." >&2; return 1; fi
  if [ "$first" != "$HEADER" ]; then echo "gate-baseline: $label does not start with the line: $HEADER" >&2; return 1; fi
  if [ -n "$(tail -c 1 "$f")" ]; then echo "gate-baseline: $label does not end in a newline" >&2; bad=1; fi
  out=$(tail -n +2 "$f" | LC_ALL=C awk -F'\t' -v cr="$CR" '
    index($0, cr) { printf "line %d: carriage return\n", NR + 1; next }
    $1 == "# gate" {
      if (NF != 3 || $2 !~ /^[a-z0-9-]+$/ || $3 !~ /^[a-z0-9-]+$/) { printf "line %d: bad gate line\n", NR + 1; next }
      if (entries) printf "line %d: gate line after entries\n", NR + 1
      if (prev != "" && $2 <= prev) printf "line %d: gate lines are not sorted or one gate has two\n", NR + 1
      prev = $2; G[$2] = 1; next
    }
    {
      entries = 1
      if (NF != 4) { printf "line %d: expected 4 tab-separated fields\n", NR + 1; next }
      if ($1 !~ /^[a-z0-9-]+$/) printf "line %d: bad gate name\n", NR + 1
      else if (!($1 in G)) printf "line %d: gate %s has entries but no gate line\n", NR + 1, $1
      if ($2 == "" || $4 == "") printf "line %d: empty file or fingerprint\n", NR + 1
      if ($3 !~ /^[1-9][0-9]*$/) printf "line %d: count is not a positive integer\n", NR + 1
    }')
  if [ -n "$out" ]; then printf 'gate-baseline: %s: %s\n' "$label" "$out" >&2; bad=1; fi
  if [ "$bad" -eq 0 ] && ! file_entries "$f" | LC_ALL=C sort -c -u -t "$TAB" -k1,1 -k2,2 -k4 2>/dev/null; then
    echo "gate-baseline: $label is not sorted, or has two entries for one gate, file and fingerprint" >&2; bad=1
  fi
  return "$bad"
}

# counts <normalized-file>: "file TAB fingerprint TAB count", sorted.
counts() {
  awk -F'\t' '$1 != "!" { c[$1 "\t" $2]++ } END { for (k in c) print k "\t" c[k] }' "$1" | LC_ALL=C sort -t "$TAB" -k1,1 -k2,2
}
# gate_entries <gate>: that gate's entries as "file TAB fingerprint TAB count", sorted.
gate_entries() {
  file_entries "$BPATH" | awk -F'\t' -v g="$1" '$1 == g { print $2 "\t" $4 "\t" $3 }' | LC_ALL=C sort -t "$TAB" -k1,1 -k2,2
}
# gate_tool <gate>: the tool recorded for the gate, empty when the gate is not recorded.
gate_tool() { file_gl "$BPATH" | awk -F'\t' -v g="$1" '$1 == g { print $2 }'; }
# write_baseline <gate-lines-file> <body-file>: header, sorted gate lines and sorted entries replace the file.
write_baseline() {
  local tmp d
  d=$(dirname -- "$BPATH")
  [ ! -L "$BPATH" ] || die "$BREL is a symlink; refusing to write it"
  mkdir -p -- "$d" || die "cannot create $d"
  tmp=$(mktemp "$d/.gate-baseline.XXXXXX") || die "cannot write in $d"
  if ! { {
    printf '%s\n' "$HEADER"
    LC_ALL=C sort -t "$TAB" -k1,1 "$1" | awk -F'\t' '{ printf "# gate\t%s\t%s\n", $1, $2 }'
    LC_ALL=C sort -t "$TAB" -k1,1 -k2,2 -k4 "$2"
  } >"$tmp" && mv -f -- "$tmp" "$BPATH"; }; then rm -f -- "$tmp"; die "cannot write $BREL"; fi
}

RC=1
STRICT=0
NOSIG=0
GATE=
ADAPTER=
TOOL=
# take_gate_args <args...>: gate, adapter and options of record, check and prune.
take_gate_args() {
  [ $# -ge 2 ] || die "usage: gate-baseline.sh $CMD <gate> <adapter> [--tool NAME] [--rc N]"
  GATE=$1; ADAPTER=$2; shift 2
  TOOL=$ADAPTER
  valid_gate "$GATE" || die "bad gate name '$GATE'"
  valid_adapter "$ADAPTER" || die "unknown adapter '$ADAPTER' (colon, tsc, pyright, dup, excl, budget, routelog)"
  while [ $# -gt 0 ]; do
    case "$1" in
      --rc) shift; [ $# -gt 0 ] || die "--rc needs a number"; RC=$1; case "$RC" in ''|*[!0-9]*) die "--rc needs a number" ;; esac ;;
      --tool) shift; [ $# -gt 0 ] || die "--tool needs a name"; TOOL=$1; valid_gate "$TOOL" || die "bad tool name '$TOOL'" ;;
      --strict-stale) STRICT=1 ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
}
# load_findings: stdin through the adapter into $W/norm.tsv and $W/cur.tsv. At rc 0 a line that is not a finding is tool noise and is dropped, unless the output holds no finding and no summary line: then every line is kept and fails as unreadable.
# A script gate (tool "script") always prints a finding or a summary line, so none of either means the script did not run: NOSIG is 1.
# A script gate runs with 2>&1, so at a finding exit code a line that is neither is dropped too when the output holds a finding or a summary line.
load_findings() {
  local nsum nfind keep=0
  if [ "$ADAPTER" = budget ]; then load_budget; return; fi
  norm "$ADAPTER" >"$W/norm.raw"
  nsum=$(awk -F'\t' '$1 == "=" { n++ } END { print n + 0 }' "$W/norm.raw")
  nfind=$(awk -F'\t' '$1 != "!" && $1 != "=" { n++ } END { print n + 0 }' "$W/norm.raw")
  if [ "$RC" -ne 0 ] && { [ "$TOOL" != script ] || [ $((nfind + nsum)) -eq 0 ]; }; then keep=1; fi
  if [ "$RC" -eq 0 ] && [ $((nfind + nsum)) -eq 0 ]; then keep=1; fi
  case "$ADAPTER" in dup|excl) keep=1 ;; esac
  if [ "$keep" -eq 0 ]; then awk -F'\t' '$1 != "!" && $1 != "="' "$W/norm.raw" >"$W/norm.tsv"; else awk -F'\t' '$1 != "="' "$W/norm.raw" >"$W/norm.tsv"; fi
  counts "$W/norm.tsv" >"$W/cur.tsv"
  NUNP=$(awk -F'\t' '$1 == "!" { n++ } END { print n + 0 }' "$W/norm.tsv")
  NOSIG=0
  if [ "$TOOL" = script ] && [ $((nfind + nsum)) -eq 0 ]; then NOSIG=1; fi
  # check-docs.sh prints nothing when it is clean: no output at exit code 0 is a clean run for the docs gate only.
  if [ "$GATE" = docs ] && [ "$RC" -eq 0 ] && [ ! -s "$W/norm.raw" ]; then NOSIG=0; fi
}
# load_budget: the budget adapter's loader. Every line that is not a breach line or a known summary line is unreadable. cur.tsv holds "label TAB src=S TAB T" (the entry shape), lim.tsv "label TAB limit*1000".
# Two breach lines for one label could hide each other, so they are unreadable too.
load_budget() {
  local nsum nfind ndup
  norm budget >"$W/norm.raw"
  nsum=$(awk -F'\t' '$1 == "=" { n++ } END { print n + 0 }' "$W/norm.raw")
  nfind=$(awk -F'\t' '$1 != "!" && $1 != "=" { n++ } END { print n + 0 }' "$W/norm.raw")
  awk -F'\t' '$1 != "="' "$W/norm.raw" >"$W/norm.tsv"
  awk -F'\t' '$1 != "!" && $1 != "=" { print $1 "\t" $2 "\t" $4 }' "$W/norm.tsv" | LC_ALL=C sort -t "$TAB" -k1,1 >"$W/cur.tsv"
  awk -F'\t' '$1 != "!" && $1 != "=" { print $1 "\t" $5 }' "$W/norm.tsv" | LC_ALL=C sort -t "$TAB" -k1,1 >"$W/lim.tsv"
  ndup=$(awk -F'\t' 'seen[$1]++ { n++ } END { print n + 0 }' "$W/cur.tsv")
  if [ "$ndup" -gt 0 ]; then printf '!\t\ttwo breach lines carry the same app label\n' >>"$W/norm.tsv"; fi
  NUNP=$(awk -F'\t' '$1 == "!" { n++ } END { print n + 0 }' "$W/norm.tsv")
  NOSIG=0
  if [ "$TOOL" = script ] && [ $((nfind + nsum)) -eq 0 ]; then NOSIG=1; fi
}
# budget_old_ok: $W/old.tsv entries are all of the shape the budget gate writes; returns 1 (printing why) when one is not, or when an app has two.
budget_old_ok() {
  if ! awk -F'\t' '
    function dig(x, m) { return x ~ /^[0-9]+$/ && length(x) <= m && x + 0 > 0 }
    $2 !~ /^src=/ || !dig(substr($2, 5), 7) || !dig($3, 7) { printf "  %s: %s %s\n", $1, $2, $3; bad = 1; next }
    seen[$1]++ { printf "  %s: two entries for one app\n", $1; bad = 1 }
    END { exit bad }' "$W/old.tsv" >"$W/old.bad"; then
    echo "gate-baseline: $GATE: an entry in $BREL cannot be read (an app label, its test LOC and src=source LOC of at most 7 digits are needed):" >&2
    head -n 10 "$W/old.bad" >&2
    return 1
  fi
  return 0
}
# budget_compare: the budget verdict, see the header. Returns 0 pass, 1 fail; an entry that cannot be read is exit 2.
budget_compare() {
  gate_entries "$GATE" >"$W/old.tsv"
  budget_old_ok || exit 2
  awk -F'\t' -v g="$GATE" -v oldf="$W/old.tsv" -v limf="$W/lim.tsv" -v sum="$W/sum" '
    FILENAME == oldf { T0[$1] = $3 + 0; S0[$1] = substr($2, 5) + 0; next }
    FILENAME == limf { L[$1] = $2 + 0; next }
    { n++; lab[n] = $1; cs[n] = substr($2, 5) + 0; ct[n] = $3 + 0; seen[$1] = 1 }
    END {
      for (i = 1; i <= n; i++) {
        l = lab[i]; t = ct[i]; s = cs[i]
        if (!(l in T0)) { printf "NEW %s: %s: test LOC %d vs source LOC %d, over the limit and not in the baseline\n", g, l, t, s; nn++; continue }
        if (s <= S0[l]) continue
        if ((t - T0[l]) * 100000 > L[l] * (s - S0[l])) { printf "NEW %s: %s: test LOC %d (baseline %d), source LOC %d (baseline %d): new test code exceeds the limit per 100 new source LOC\n", g, l, t, T0[l], s, S0[l]; nn++ }
      }
      for (l in T0) if (!(l in seen)) { printf "REMOVABLE %s: %s: no longer over the limit (baseline test LOC %d, source LOC %d)\n", g, l, T0[l], S0[l]; nr++ }
      print nn + 0, nr + 0 > sum
    }' "$W/old.tsv" "$W/lim.tsv" "$W/cur.tsv" >"$W/report" 2>&1
  read -r NNEW NREM <"$W/sum"
  grep -v '^REMOVABLE' "$W/report" | sed 's/^/gate-baseline: /' >&2
  grep '^REMOVABLE' "$W/report" | LC_ALL=C sort | sed 's/^/gate-baseline: /'
  if [ "$NNEW" -gt 0 ]; then
    echo "gate-baseline: $GATE: $NNEW app(s) beyond $BREL. Fix them; the recorded debt is frozen and new work meets the limit." >&2
    return 1
  fi
  if [ "$NREM" -gt 0 ]; then
    echo "gate-baseline: $GATE has $NREM removable entr(ies); run prune to drop them."
    [ "$STRICT" -eq 0 ] || return 1
  fi
  echo "gate-baseline: $GATE ok (no new debt)"
  return 0
}
# require_same_tool: returns 1 when the gate was recorded with another tool than the one that ran now.
require_same_tool() {
  local rtool
  rtool=$(gate_tool "$GATE")
  if [ -n "$rtool" ] && [ "$rtool" != "$TOOL" ]; then
    echo "gate-baseline: $GATE was recorded with the tool '$rtool' but ran with '$TOOL'. A change may have switched the gate off; restore the tool, or record the gate again by hand." >&2
    return 1
  fi
  return 0
}

cmd_validate() {
  validate_file "$BPATH" "$BREL" || exit 1
  echo "gate-baseline: $BREL ok ($(file_entries "$BPATH" | wc -l | tr -d ' ') entries, $(file_gl "$BPATH" | wc -l | tr -d ' ') gates)"
}

cmd_record() {
  take_gate_args "$@"
  load_findings
  if [ "$NUNP" -gt 0 ]; then
    echo "gate-baseline: $GATE: output the adapter cannot read, so nothing is recorded:" >&2
    awk -F'\t' '$1 == "!" { print "  " $3 }' "$W/norm.tsv" | head -n 10 >&2
    exit 1
  fi
  if [ "$NOSIG" -eq 1 ]; then echo "gate-baseline: $GATE: a script gate printed no finding and no summary line, so it did not run; nothing is recorded." >&2; exit 1; fi
  if [ "$RC" -ne 0 ] && [ ! -s "$W/norm.tsv" ]; then
    echo "gate-baseline: $GATE exited $RC with no finding it can read; a failed tool is not a clean run, so nothing is recorded." >&2
    exit 1
  fi
  local otool='' haveold=0
  if [ -f "$BPATH" ] && [ ! -L "$BPATH" ] && [ "$(head -n 1 "$BPATH")" = "$HEADER_V1" ]; then
    echo "gate-baseline: NOTE: $BREL is an older v1 file; it is replaced by a v2 file, and each gate is recorded again by its own run." >&2
  elif [ -e "$BPATH" ] || [ -L "$BPATH" ]; then
    validate_file "$BPATH" "$BREL" || exit 2
    haveold=1
  fi
  : >"$W/body"; : >"$W/gl"
  if [ "$haveold" -eq 1 ]; then
    file_entries "$BPATH" | awk -F'\t' -v g="$GATE" '$1 != g' >"$W/body"
    file_gl "$BPATH" | awk -F'\t' -v g="$GATE" '$1 != g' >"$W/gl"
    otool=$(gate_tool "$GATE")
  fi
  if [ -n "$otool" ]; then
    if [ "$otool" != "$TOOL" ]; then
      echo "gate-baseline: $GATE is already baselined with the tool '$otool', not '$TOOL'; the file may only shrink." >&2
      exit 1
    fi
    gate_entries "$GATE" >"$W/old.tsv"
    if cmp -s "$W/old.tsv" "$W/cur.tsv"; then echo "gate-baseline: $GATE unchanged ($(wc -l <"$W/cur.tsv" | tr -d ' ') entries)"; exit 0; fi
    echo "gate-baseline: $GATE is already baselined and the findings differ; the file may only shrink. Fix new findings, or run prune to drop fixed ones." >&2
    exit 1
  fi
  printf '%s\t%s\n' "$GATE" "$TOOL" >>"$W/gl"
  awk -F'\t' -v g="$GATE" '{ printf "%s\t%s\t%s\t%s\n", g, $1, $3, $2 }' "$W/cur.tsv" >>"$W/body"
  write_baseline "$W/gl" "$W/body"
  echo "gate-baseline: $GATE recorded $(awk -F'\t' '{ n += $3 } END { print n + 0 }' "$W/cur.tsv") finding(s) in $(wc -l <"$W/cur.tsv" | tr -d ' ') entr(ies)"
}

# judge_loaded <check|dry>: the verdict on findings loaded by load_findings. check compares them with the baseline file; dry only says whether they could be recorded. Returns 0 pass, 1 fail.
judge_loaded() {
  local mode=$1
  if [ "$NUNP" -gt 0 ]; then
    if [ "$mode" = dry ]; then echo "gate-baseline: $GATE would NOT be recorded: its output has $NUNP line(s) the adapter cannot read"; return 1; fi
    echo "gate-baseline: $GATE printed output that cannot be baselined (not a finding line):" >&2
    awk -F'\t' '$1 == "!" { print "  " $3 }' "$W/norm.tsv" | head -n 10 >&2
    return 1
  fi
  if [ "$NOSIG" -eq 1 ]; then
    if [ "$mode" = dry ]; then echo "gate-baseline: $GATE would NOT be recorded: the script printed no finding and no summary line"; return 1; fi
    echo "gate-baseline: $GATE: a script gate printed no finding and no summary line; the script did not run." >&2
    return 1
  fi
  if [ "$RC" -ne 0 ] && [ ! -s "$W/norm.tsv" ]; then
    if [ "$mode" = dry ]; then echo "gate-baseline: $GATE would NOT be recorded: it exited $RC with no finding it can read"; return 1; fi
    echo "gate-baseline: $GATE exited $RC with no finding it can read; a failed tool is not a clean run." >&2
    return 1
  fi
  if [ "$mode" = dry ]; then
    echo "gate-baseline: $GATE would record $(awk -F'\t' '{ n += $3 } END { print n + 0 }' "$W/cur.tsv") finding(s) in $(wc -l <"$W/cur.tsv" | tr -d ' ') entr(ies)"
    return 0
  fi
  if [ "$ADAPTER" = budget ]; then budget_compare; return; fi
  gate_entries "$GATE" >"$W/old.tsv"
  awk -F'\t' -v g="$GATE" -v sum="$W/sum" '
    FILENAME == base { b[$1 "\t" $2] = $3; next }
    FILENAME == cur { c[$1 "\t" $2] = $3; next }
    { k = $1 "\t" $2; o[k] = o[k] "\n    " $3 }
    END {
      for (k in c) if (c[k] > b[k] + 0) { split(k, a, "\t"); printf "NEW %s: %s: %s (found %d, baseline %d)%s\n", g, a[1], a[2], c[k], b[k] + 0, o[k]; nn++ }
      for (k in b) if (b[k] > c[k] + 0) { split(k, a, "\t"); printf "REMOVABLE %s: %s: %s (baseline %d, found %d)\n", g, a[1], a[2], b[k], c[k] + 0; nr++ }
      print nn + 0, nr + 0 > sum
    }' base="$W/old.tsv" cur="$W/cur.tsv" "$W/old.tsv" "$W/cur.tsv" "$W/norm.tsv" >"$W/report" 2>&1
  read -r NNEW NREM <"$W/sum"
  grep -v '^REMOVABLE' "$W/report" | sed 's/^/gate-baseline: /' >&2
  grep '^REMOVABLE' "$W/report" | LC_ALL=C sort | sed 's/^/gate-baseline: /'
  if [ "$NNEW" -gt 0 ]; then
    echo "gate-baseline: $GATE has $NNEW new finding(s) beyond $BREL. Fix them; the baseline may not grow." >&2
    return 1
  fi
  if [ "$NREM" -gt 0 ]; then
    echo "gate-baseline: $GATE has $NREM removable entr(ies); run prune to drop them."
    [ "$STRICT" -eq 0 ] || return 1
  fi
  echo "gate-baseline: $GATE ok (no new finding)"
  return 0
}

cmd_check() {
  take_gate_args "$@"
  validate_file "$BPATH" "$BREL" || exit 2
  require_same_tool || exit 1
  load_findings
  judge_loaded check || exit 1
}

cmd_prune() {
  take_gate_args "$@"
  validate_file "$BPATH" "$BREL" || exit 2
  [ -n "$(gate_tool "$GATE")" ] || die "$GATE is not recorded in $BREL; nothing to prune"
  require_same_tool || exit 1
  load_findings
  [ "$NUNP" -eq 0 ] || die "$GATE printed output the adapter cannot read; not pruning on a failed run"
  [ "$NOSIG" -eq 0 ] || die "$GATE: a script gate printed no finding and no summary line; the script did not run; not pruning"
  if [ "$RC" -ne 0 ] && [ ! -s "$W/norm.tsv" ]; then die "$GATE exited $RC with no finding it can read; not pruning on a failed run"; fi
  gate_entries "$GATE" >"$W/old.tsv"
  file_entries "$BPATH" | awk -F'\t' -v g="$GATE" '$1 != g' >"$W/body"
  file_gl "$BPATH" >"$W/gl"
  if [ "$ADAPTER" = budget ]; then
    budget_old_ok || exit 2
    awk -F'\t' -v g="$GATE" -v sum="$W/sum" -v curf="$W/cur.tsv" '
      FILENAME == curf { cs[$1] = substr($2, 5) + 0; ct[$1] = $3 + 0; next }
      { if (!($1 in cs)) { gone++; next }
        n = $3 + 0
        if (cs[$1] >= substr($2, 5) + 0 && ct[$1] < n) { n = ct[$1]; lowered++ }
        printf "%s\t%s\t%d\t%s\n", g, $1, n, $2 }
      END { print gone + 0, lowered + 0 > sum }' "$W/cur.tsv" "$W/old.tsv" >>"$W/body"
    write_baseline "$W/gl" "$W/body"
    read -r NGONE NLOW <"$W/sum"
    echo "gate-baseline: $GATE pruned: $NGONE entr(ies) removed, $NLOW lowered"
    return 0
  fi
  awk -F'\t' -v g="$GATE" -v sum="$W/sum" '
    FILENAME == cur { c[$1 "\t" $2] = $3; next }
    { k = $1 "\t" $2; n = ($3 < c[k] + 0) ? $3 : c[k] + 0
      if (n > 0) printf "%s\t%s\t%d\t%s\n", g, $1, n, $2
      if (n == 0) gone++
      if (n > 0 && n < $3) lowered++ }
    END { print gone + 0, lowered + 0 > sum }' cur="$W/cur.tsv" "$W/cur.tsv" "$W/old.tsv" >>"$W/body"
  write_baseline "$W/gl" "$W/body"
  read -r NGONE NLOW <"$W/sum"
  echo "gate-baseline: $GATE pruned: $NGONE entr(ies) removed, $NLOW lowered"
}

cmd_growth() {
  [ $# -ge 1 ] || die "usage: gate-baseline.sh growth <base-ref> [<head-ref>]"
  local base=$1 head=${2:-HEAD} top
  base=$(full_ref "$base")
  command -v git >/dev/null 2>&1 || die "git not found"
  case "$BREL" in
    /*) die "growth needs a baseline path relative to the project directory, not $BREL" ;;
    ..|../*|*/..|*/../*) die "growth needs a baseline path inside the project directory, not $BREL" ;;
  esac
  git -C "$ROOT" rev-parse --verify -q "$base^{commit}" >/dev/null || die "$base is not a commit"
  git -C "$ROOT" rev-parse --verify -q "$head^{commit}" >/dev/null || die "$head is not a commit"
  if ! git -C "$ROOT" show "$head:./$BREL" >"$W/head.txt" 2>/dev/null; then
    if ! git -C "$ROOT" show "$base:./$BREL" >/dev/null 2>&1 && [ ! -e "$BPATH" ]; then
      top=$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null) || top=
      if [ -n "$top" ] && [ -f "$top/.claude/gate-baseline.txt" ] && [ "$top/.claude/gate-baseline.txt" != "$BPATH" ]; then
        die "$BREL is missing here, but $top/.claude/gate-baseline.txt exists: the project directory is probably wrong"
      fi
    fi
    echo "gate-baseline: $BREL does not exist at $head; nothing grew (the gates fail closed without it)"; exit 0
  fi
  if ! validate_file "$W/head.txt" "$BREL at $head" 2>"$W/err"; then
    printf 'UNREADABLE %s: %s\n' "$BREL" "$(tr '\n' ' ' <"$W/err")"
    exit 2
  fi
  if git -C "$ROOT" show "$base:./$BREL" >"$W/base.txt" 2>/dev/null; then
    if ! validate_file "$W/base.txt" "$BREL at $base" 2>"$W/err"; then printf 'UNREADABLE %s: %s\n' "$BREL" "$(tr '\n' ' ' <"$W/err")"; exit 2; fi
    INTRO=0
  else
    printf '%s\n' "$HEADER" >"$W/base.txt"; INTRO=1
  fi
  awk -F'\t' -v p="$BREL" -v intro="$INTRO" '
    FILENAME == base { if (FNR > 1) { if ($1 == "# gate") bg[$2] = $3; else b[$1 "\t" $2 "\t" $4] = $3 } next }
    FNR > 1 {
      if ($1 == "# gate") { hg[$2] = $3; next }
      k = $1 "\t" $2 "\t" $4
      if ($3 + 0 > b[k] + 0) { printf "WEAKENED %s: the baseline grew: %s %s %s (%d -> %d)\n", p, $1, $2, $4, b[k] + 0, $3; n++ }
    }
    END {
      for (g in bg) {
        if (!(g in hg)) { printf "WEAKENED %s: the gate line for %s (tool %s) was removed\n", p, g, bg[g]; n++ }
        else if (hg[g] != bg[g]) { printf "WEAKENED %s: the tool of gate %s changed: %s -> %s\n", p, g, bg[g], hg[g]; n++ }
      }
      if (n + 0 == 0) exit 0
      if (intro) printf "WEAKENED %s: the baseline file is new in this change, so every entry counts as growth\n", p
      exit 1
    }' base="$W/base.txt" "$W/base.txt" "$W/head.txt" || exit 1
  echo "gate-baseline: the baseline did not grow"
}

# --- run: the project's own gates ---
GATES="lint types workflows dockerfile docs duplicate-tests exclude-reasons deadcode test-budget route-logging"
SKIP=
SKIPKIND=
RCV=0
gate_node_ok() {
  command -v pnpm >/dev/null 2>&1 || { SKIP="pnpm not found"; SKIPKIND=cannot; return 1; }
  [ -d "$ROOT/node_modules" ] || { SKIP="dependencies not installed (no node_modules)"; SKIPKIND=cannot; return 1; }
  return 0
}
py_bin() {
  if [ -x "$ROOT/.venv/bin/$1" ]; then echo "$ROOT/.venv/bin/$1"; else command -v "$1" 2>/dev/null || true; fi
}
# eslint_lines <json file>: eslint -f json as "path:line:col: message [Severity/rule]" lines, exit 3 on bad JSON.
eslint_lines() {
  node -e '
    var fs = require("fs"), d, o = [], i, j, f, m;
    function bad() { console.log("gate-baseline: eslint -f json output cannot be parsed"); process.exit(3); }
    try { d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch (e) { bad(); }
    if (!Array.isArray(d)) bad();
    for (i = 0; i < d.length; i++) {
      f = d[i];
      if (!f || typeof f.filePath !== "string" || !Array.isArray(f.messages)) bad();
      for (j = 0; j < f.messages.length; j++) {
        m = f.messages[j];
        if (!m || typeof m.message !== "string") bad();
        o.push(f.filePath.replace(/[\r\n]+/g, " ").replace(/:(?=[0-9])/g, "%3A") + ":" + (m.line || 0) + ":" + (m.column || 0) + ": " + m.message.replace(/[\r\n]+/g, " ") + " [" + (m.severity === 2 ? "Error" : "Warning") + (m.ruleId ? "/" + m.ruleId : "") + "]");
      }
    }
    if (o.length) console.log(o.join("\n"));
  ' "$1"
}
# drop_seeded <colon|tsc|pyright>: removes the findings of the plugin's own seeded files from $W/out.txt, which stay covered by the harness integrity check.
# The set is the hash-verified list of scripts/seeded-files.sh, never a name or a folder; a list that cannot be read makes the run fail, and a project without the script has no seeded set.
# The path is the text before the first finding marker of the adapter; a line with a second marker after it is kept, so a file named like a finding cannot hide a real one.
# It runs for the lint gate and for both tools of the types gate, tsc and pyright.
drop_seeded() {
  local list ad=$1 before after
  [ -f "$ROOT/scripts/seeded-files.sh" ] || return 0
  if ! list=$(cd "$ROOT" && bash scripts/seeded-files.sh list . 2>"$W/lines.err"); then
    echo "gate-baseline: scripts/seeded-files.sh could not read the seeded set, so the gate output cannot be told apart." >&2
    RCV=2
    return 0
  fi
  [ -n "$list" ] || return 0
  printf '%s\n' "$list" >"$W/seeded.txt"
  GB_ROOTS=$(abs_roots) awk -v ad="$ad" 'FILENAME == ARGV[1] { s[$0] = 1; next }
    BEGIN { nr = split(ENVIRON["GB_ROOTS"], R, "\n") }
    {
      l = $0
      if (ad == "tsc") { re = "\\([0-9]+,[0-9]+\\): error TS[0-9]+"; again = "\\([0-9]+,[0-9]+\\): error TS[0-9]" }
      else if (ad == "pyright") { re = ":[0-9]+:[0-9]+ - (error|warning|information)"; again = ":[0-9]+:[0-9]+ - " }
      else { re = ":[0-9]+:[0-9]+: "; again = ":[0-9]+:[0-9]+: " }
      if (match(l, re)) {
        p = substr(l, 1, RSTART - 1); rest = substr(l, RSTART + RLENGTH)
        if (ad == "pyright") sub(/^[ \t]+/, "", p)
        for (i = 1; i <= nr; i++) if (index(p, R[i] "/") == 1) { p = substr(p, length(R[i]) + 2); break }
        if ((p in s) && rest !~ again) next
      }
      print
    }' "$W/seeded.txt" "$W/out.txt" >"$W/out.kept" || { RCV=2; return 0; }
  before=$(wc -l <"$W/out.txt") || { RCV=2; return 0; }
  after=$(wc -l <"$W/out.kept") || { RCV=2; return 0; }
  if [ "$before" -ne "$after" ] && [ "$RCV" -ge 1 ] && ! grep -Eq ':[0-9]+:[0-9]+: |\([0-9]+,[0-9]+\): error TS|:[0-9]+:[0-9]+ - (error|warning|information)' "$W/out.kept"; then RCV=0; fi
  mv "$W/out.kept" "$W/out.txt"
}
# gate_run <gate>: runs the gate's tool in the project, output in $W/out.txt, exit code in RCV, adapter in ADAPTER, tool name in TOOL.
# Returns 1 with SKIP set when it cannot run: SKIPKIND is na when the gate does not apply to the project (decided from the files on disk), cannot when the project has it but the tool is unavailable.
gate_run() {
  local g=$1 bin f found
  SKIP=
  SKIPKIND=na
  : >"$W/err.txt"
  case "$g" in
    lint)
      if ls "$ROOT"/eslint.config.* >/dev/null 2>&1 || ls "$ROOT"/.eslintrc* >/dev/null 2>&1; then
        gate_node_ok || return 1
        ADAPTER="colon"; TOOL=eslint; (cd "$ROOT" && pnpm exec eslint . -f json) >"$W/eslint.json" 2>"$W/err.txt"; RCV=$?
        if ! eslint_lines "$W/eslint.json" >"$W/out.txt" 2>>"$W/err.txt"; then RCV=2; cat "$W/out.txt" >>"$W/err.txt"; fi
      elif bin=$(py_bin ruff) && [ -n "$bin" ]; then
        ADAPTER="colon"; TOOL=ruff; (cd "$ROOT" && "$bin" check --no-cache --output-format concise .) >"$W/out.txt" 2>"$W/err.txt"; RCV=$?
      else SKIP="no eslint.config.* and no ruff"; return 1; fi
      if [ "$RCV" -le 1 ]; then drop_seeded colon; fi ;;
    types)
      if [ -f "$ROOT/tsconfig.json" ]; then
        gate_node_ok || return 1
        ADAPTER="tsc"; TOOL=tsc; (cd "$ROOT" && pnpm exec tsc --noEmit --incremental false --pretty false) >"$W/out.txt" 2>"$W/err.txt"; RCV=$?
        if [ "$RCV" -le 2 ]; then drop_seeded tsc; fi
      elif [ -f "$ROOT/pyrightconfig.json" ] || grep -q 'tool.pyright' "$ROOT/pyproject.toml" 2>/dev/null; then
        bin=$(py_bin pyright)
        [ -n "$bin" ] || { SKIP="pyright is configured but not installed"; SKIPKIND=cannot; return 1; }
        ADAPTER="pyright"; TOOL=pyright; (cd "$ROOT" && "$bin") >"$W/out.txt" 2>"$W/err.txt"; RCV=$?
        if [ "$RCV" -le 1 ]; then drop_seeded pyright; fi
      else SKIP="no tsconfig.json and no configured pyright"; return 1; fi ;;
    duplicate-tests|exclude-reasons)
      [ -f "$ROOT/scripts/check-$g.sh" ] || { SKIP="scripts/check-$g.sh is missing"; return 1; }
      if [ "$g" = duplicate-tests ]; then ADAPTER=dup; else ADAPTER=excl; fi
      TOOL=script; (cd "$ROOT" && bash "scripts/check-$g.sh") >"$W/out.txt" 2>&1; RCV=$? ;;
    deadcode)
      [ -f "$ROOT/scripts/check-dead-code.sh" ] || { SKIP="scripts/check-dead-code.sh is missing"; return 1; }
      ADAPTER="colon"; TOOL=script; (cd "$ROOT" && bash scripts/check-dead-code.sh) >"$W/out.txt" 2>&1; RCV=$? ;;
    docs)
      [ -f "$ROOT/scripts/check-docs.sh" ] || { SKIP="scripts/check-docs.sh is missing"; return 1; }
      ADAPTER="colon"; TOOL=script; (cd "$ROOT" && bash scripts/check-docs.sh --raw) >"$W/out.txt" 2>&1; RCV=$? ;;
    test-budget)
      [ -f "$ROOT/scripts/test-budget.sh" ] || { SKIP="scripts/test-budget.sh is missing"; return 1; }
      ADAPTER=budget; TOOL=script; (cd "$ROOT" && bash scripts/test-budget.sh) >"$W/out.txt" 2>&1; RCV=$? ;;
    route-logging)
      [ -f "$ROOT/scripts/check-route-logging.mjs" ] || { SKIP="scripts/check-route-logging.mjs is missing"; return 1; }
      command -v node >/dev/null 2>&1 || { SKIP="node not found"; SKIPKIND=cannot; return 1; }
      ADAPTER=routelog; TOOL=script; (cd "$ROOT" && node scripts/check-route-logging.mjs) >"$W/out.txt" 2>&1; RCV=$? ;;
    workflows|dockerfile)
      [ -f "$ROOT/scripts/check-$g.sh" ] || { SKIP="scripts/check-$g.sh is missing"; return 1; }
      found=0
      if [ "$g" = workflows ]; then
        for f in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml "$ROOT"/.github/actions/*/action.yml "$ROOT"/.github/actions/*/action.yaml "$ROOT"/azure-pipelines.yml "$ROOT"/azure-pipelines/*.yml; do
          if [ -f "$f" ]; then found=1; break; fi
        done
        [ "$found" -eq 1 ] || { SKIP="no workflow or pipeline file"; return 1; }
      elif [ -z "$(find "$ROOT" \( -name node_modules -o -name .git -o -name .venv \) -prune -o -type f \( -name Dockerfile -o -name 'Dockerfile.*' \) -print -quit)" ]; then
        SKIP="no Dockerfile"; return 1
      fi
      ADAPTER="colon"; TOOL=script; (cd "$ROOT" && bash "scripts/check-$g.sh") >"$W/out.txt" 2>&1; RCV=$? ;;
  esac
  return 0
}
# gate_recorded <gate>: the baseline file has a gate line for the gate.
gate_recorded() { [ -f "$BPATH" ] && [ -n "$(gate_tool "$1")" ]; }

# judge_rc <gate> <tool> <rc>: only a tool's own finding exit codes can be judged; any other code may have cut the run short, so it fails (run and apply share this).
judge_rc() {
  case "$2:$3" in
    eslint:1|ruff:1|pyright:1|script:1|tsc:1|tsc:2) return 0 ;;
  esac
  echo "gate-baseline: $1: the $2 command exited $3, which is not an exit code for findings, so the run may be incomplete and the gate fails." >&2
  return 1
}

# verdict <check|dry> <gate> <tool> <adapter> <rc> <stdout file> <stderr file>: the one judgement of a captured run, used by run, dry and apply; no mode has its own shortcut. Returns 0 pass, 1 fail.
# The exit code is judged first, at any value. Output is then judged at any exit code, rc 0 included, so a new finding fails whatever the command exited with.
# stdout is judged strictly. stderr is judged only for a line in the adapter's finding shape or an "error TSnnnn" line; any other stderr line is passed through by the caller.
verdict() {
  local mode=$1
  GATE=$2; TOOL=$3; ADAPTER=$4; RC=$5
  local of=$6 ef=$7
  if [ "$RC" -ne 0 ]; then
    if [ "$mode" = dry ]; then
      if ! judge_rc "$GATE" "$TOOL" "$RC" 2>/dev/null; then echo "gate-baseline: $GATE would NOT be recorded: the $TOOL command exited $RC, which is not an exit code for findings"; return 1; fi
    else
      judge_rc "$GATE" "$TOOL" "$RC" || return 1
    fi
  fi
  if [ "$mode" = check ]; then require_same_tool || return 1; fi
  cp "$of" "$W/judged.txt"
  if [ "$TOOL" != script ] && [ -s "$ef" ]; then
    if grep -Eq 'error TS[0-9]+' "$ef"; then
      if [ "$mode" = dry ]; then echo "gate-baseline: $GATE would NOT be recorded: stderr holds a TypeScript error line"; return 1; fi
      echo "gate-baseline: $GATE: stderr holds a TypeScript error line, so the gate fails." >&2
      return 1
    fi
    norm "$ADAPTER" <"$ef" | awk -F'\t' '$1 != "!" && $1 != "=" { print $3 }' >>"$W/judged.txt"
  fi
  load_findings <"$W/judged.txt"
  judge_loaded "$mode"
}

cmd_run() {
  if [ $# -lt 1 ] || [ $# -gt 2 ]; then die "usage: gate-baseline.sh run <record|dry|check|prune> [gate]"; fi
  local mode=$1 g worst=0 rec only=${2:-}
  case "$mode" in record|dry|check|prune) ;; *) die "unknown run mode '$mode'" ;; esac
  if [ -n "$only" ]; then
    case " $GATES " in *" $only "*) ;; *) die "unknown gate '$only'" ;; esac
  fi
  if [ "$mode" = check ] || [ "$mode" = prune ]; then validate_file "$BPATH" "$BREL" || exit 2; fi
  for g in $GATES; do
    if [ -n "$only" ] && [ "$g" != "$only" ]; then continue; fi
    rec=0
    if gate_recorded "$g"; then rec=1; fi
    if [ "$mode" = prune ] && [ "$rec" -eq 0 ]; then echo "gate-baseline: $g is not recorded; nothing to prune"; continue; fi
    if ! gate_run "$g"; then
      if { [ "$mode" = check ] || [ "$mode" = prune ]; } && { [ "$SKIPKIND" = cannot ] || [ "$rec" -eq 1 ]; }; then
        echo "gate-baseline: $g cannot run here ($SKIP)" >&2; worst=1
      else echo "gate-baseline: $g does not apply or was not run ($SKIP)"; fi
      continue
    fi
    if [ -s "$W/err.txt" ]; then cat "$W/err.txt" >&2; fi
    if [ "$mode" = dry ]; then
      verdict dry "$g" "$TOOL" "$ADAPTER" "$RCV" "$W/out.txt" "$W/err.txt" || :
      continue
    fi
    if [ "$mode" = check ]; then
      verdict check "$g" "$TOOL" "$ADAPTER" "$RCV" "$W/out.txt" "$W/err.txt" || worst=1
      continue
    fi
    if [ "$RCV" -ne 0 ] && ! judge_rc "$g" "$TOOL" "$RCV"; then worst=1; continue; fi
    if bash "$0" -C "$ROOT_LOGICAL" -f "$BREL" "$mode" "$g" "$ADAPTER" --tool "$TOOL" --rc "$RCV" <"$W/out.txt"; then :; else
      worst=1
    fi
  done
  exit "$worst"
}

# adapter_for <tool>: the adapter that reads the tool's output, empty for a tool the baseline does not know.
adapter_for() {
  case "$1" in
    eslint|ruff|script) echo colon ;;
    tsc) echo tsc ;;
    pyright) echo pyright ;;
    *) echo "" ;;
  esac
}

# cmd_apply <gate> ...: judge a wired command's captured output; rc 0 passes, else only recorded findings pass, and a recorded gate that cannot be read is exit 2.
cmd_apply() {
  [ $# -ge 1 ] || die "usage: gate-baseline.sh apply <gate> --tool NAME --rc N --out FILE --err FILE"
  local g=$1 t=unknown rc="" of="" ef="" rtool ad
  shift
  valid_gate "$g" || die "bad gate name '$g'"
  while [ $# -gt 0 ]; do
    case "$1" in
      --tool) shift; [ $# -gt 0 ] || die "--tool needs a name"; t=$1 ;;
      --rc) shift; [ $# -gt 0 ] || die "--rc needs a number"; rc=$1 ;;
      --out) shift; [ $# -gt 0 ] || die "--out needs a file"; of=$1 ;;
      --err) shift; [ $# -gt 0 ] || die "--err needs a file"; ef=$1 ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
  case "$rc" in ''|*[!0-9]*) die "--rc needs a number" ;; esac
  if [ ! -f "$of" ] || [ ! -f "$ef" ]; then die "--out and --err need files"; fi
  validate_file "$BPATH" "$BREL" || exit 2
  ad=$(adapter_for "$t")
  if [ "$t" = script ]; then
    case "$g" in duplicate-tests) ad=dup ;; exclude-reasons) ad=excl ;; test-budget) ad=budget ;; route-logging) ad=routelog ;; esac
  fi
  if [ -z "$ad" ]; then echo "gate-baseline: $g: the tool '$t' is not one this gate knows, so the command is not judged and fails." >&2; exit 2; fi
  rtool=$(gate_tool "$g")
  if [ -z "$rtool" ]; then exit "$rc"; fi
  if [ "$t" != "$rtool" ]; then
    echo "gate-baseline: $g was recorded with the tool '$rtool' but ran with '$t'. A change may have switched the gate off." >&2
    exit 1
  fi
  if [ "$t" = eslint ]; then
    if ! eslint_lines "$of" >"$W/out.txt" 2>"$W/lines.err"; then echo "gate-baseline: $g: the eslint output cannot be read, so the gate cannot be judged." >&2; exit 2; fi
  else
    cp "$of" "$W/out.txt"
  fi
  if verdict check "$g" "$t" "$ad" "$rc" "$W/out.txt" "$ef"; then exit 0; fi
  exit 1
}

case "$CMD" in
  validate) cmd_validate ;;
  record) cmd_record "$@" ;;
  check) cmd_check "$@" ;;
  prune) cmd_prune "$@" ;;
  growth) cmd_growth "$@" ;;
  run) cmd_run "$@" ;;
  apply) cmd_apply "$@" ;;
  *) die "unknown command '$CMD'" ;;
esac
