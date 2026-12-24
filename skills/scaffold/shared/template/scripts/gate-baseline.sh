#!/usr/bin/env bash
# Gate baseline: one rule. At adoption the number of findings per gate and file is recorded in .claude/gate-baseline.txt. A gate run then fails only when a file holds more findings than recorded (a file not recorded holds 0). Fixing findings lowers the count (prune); raising it takes the explicit rebaseline command.
# Scope is closed: fifteen gates, comments (scripts/check-comments.sh --whole, see Comments below), bundle-size and licences (the two that are not per-file findings, see Bundle and Licences below), lint (eslint or ruff), types (tsc or pyright), workflows, dockerfile, docs, duplicate-tests, exclude-reasons, deadcode, test-budget, route-logging, py-sonar (scripts/check-py-sonar.sh: cognitive complexity and duplicated literals; its ruff config failures exit 2 and are never forgiven) and duplication (jscpd).
# Usage: gate-baseline.sh [-C <project-dir>] [-f <baseline-file>] <command> ...
#   record <gate> <adapter> [--rc N]      stdin = the gate's output. Writes that gate's per-file counts. Refuses to raise a count the file already holds.
#   rebaseline <gate> <adapter> [--rc N]  Like record, and may raise counts: the one documented way to re-baseline a gate. The gate ratchet still flags the file as grown.
#   check  <gate> <adapter> [--rc N]      Exit 1 when a file holds more findings than recorded, or when the tool failed without a finding it can read. Prints REMOVABLE for counts that are now lower.
#   prune  <gate> <adapter> [--rc N]      Lowers recorded counts to the current ones and drops fixed files; never adds or raises.
#   validate                              Exit 1 when the file is missing, not v3, unsorted, duplicated or unparsable (a missing or corrupt file fails closed).
#   growth <base-ref> [<head-ref>]        Exit 1 when the file at head has a count the file at <base-ref> lacks or holds lower; prints WEAKENED lines in the format gate-ratchet.sh uses.
#   run <record|rebaseline|dry|check|prune> [gate]   Runs the project's own gates and applies the command to each; dry writes nothing.
#   apply <gate> [--scope FILE] --tool NAME --rc N --out FILE --err FILE   Judges the captured output of a wired gate command (used by gate-baselined.sh). Exit 0 pass, 1 fail, 2 unusable baseline or unknown tool.
# Adapters: bundle (check-bundle-size.sh over budget: "emits N bytes gzip"), lic (check-licences.sh "<pkg@version> has licence <licence>, which is not in ...") colon "path:line[:col]: message" (eslint json converted to this form, ruff concise, the script gates; a leading "FAIL " is dropped) and hadolint "path:line CODE level: message"; tsc "path(line,col): error TSnnnn: message"; pyright "  path:line:col - error: message"; excl "check-exclude-reasons: path:line message" and the one project-wide "no coverage, Sonar or mutation config found" finding under the file "."; budget (test-budget.sh); jscpd (duplication: the json report of jscpd, see below).
# A finding line gives its file; the line number and the message are never recorded, so moved code still matches. Colour escapes and carriage returns are stripped first. A line that is not a finding is ignored.
# A tool that exits with a code other than its finding code (eslint, ruff, pyright and scripts 1; tsc 1 or 2), or exits non-zero with no finding line it can read, fails: a crashed tool is never a clean run.
# Duplication: the one gate that reads a report file, not text. Source roots as in check-shared-gates.sh (scripts/lib.sh jscpd_roots): src when it exists, else each of app, pages, components and lib that exists (a Python project: app only), else the gate cannot run and fails closed; code outside those folders is not measured. jscpd runs with its json reporter into a temp dir, --threshold 100 (jscpd's own percentage threshold is not the rule here, the per-file count is), --absolute and the project's .jscpd.json, at the pinned JSCPD_VERSION. The adapter reads only that report: {"duplicates": [{"firstFile": {"name", "start"}, "secondFile": {...}}], "statistics": {...}}. Each clone counts once for each side's file. Any report it cannot read (not JSON, a key missing, a name that is empty or holds a tab), a missing report, or an exit code other than 0 fails: a crashed or absent jscpd is never a clean run. Nothing but the report is read, so jscpd's console text and stderr are ignored.
# Bundle: an app records its gzip total in bytes at adoption, within its max_gzip_kb budget or over it, as one entry (file = the frontend folder, "." unless BUNDLE_DIR is set), so a CI that measures only recorded apps sees it; a later record never raises the entry of an app that is within budget, and record adds no in-budget entry to a baseline already committed. check-bundle-size.sh reads that entry itself and passes while the total stays within it; growth, or a project with no entry, fails as before. Recording needs an existing build (it never builds); with none, run --gate-baseline again after a build.
# Licences: one entry per package name and licence not accepted at adoption (file = "<package name> <licence>", version dropped, count 1). check-licences.sh reads the entries itself: a baselined pair passes, any other package or licence fails. Installed dependencies are needed to record.
# Neither gate is judged by "run check" or "run prune": their scripts read the baseline themselves, so CI runs the same rule. Recording runs the script with TC_BASELINE_OFF=1 (the script then ignores the baseline, which can only make it stricter).
# Dockerfile: hadolint is first obtained the way ci-gates.sh dockerfile obtains it (ensure_hadolint in scripts/lib.sh: the same pinned version, verified download or TC_TOOL_CACHE), so the recorded findings are the ones the gate checks. Only when that fails (offline): when check-dockerfile.sh says it ran without hadolint (it prints "hadolint is not installed"), and printed findings, those built-in findings (digest pin, :latest, USER, ADD url) are recorded with a NOTE that CI also runs hadolint and finds more; when it printed none or did not exit 1, nothing is recorded and a NOTE says to install hadolint and run --gate-baseline again. A check script that does not print that line is recorded as it is. Known limit: check-dockerfile.sh prints its findings on stderr, so the gate reads stdout and stderr together; a stderr line shaped like "x:1: text" from anything else the script runs would be recorded as a finding (it cannot lower a gate, it only adds a baseline entry for that file).
# Comments: recording runs check-comments.sh --whole (every finding, baseline ignored). check-comments.sh reads the entries itself in whole-content mode only; base-ref mode judges every changed line, so "run check" skips it.
# Budget: one breach line per app over the limit. The count is the app's excess test LOC over the limit (T - limit * S / 100); the entry also holds the source LOC S0 at adoption. An app passes while its excess stays within the recorded one, or while S <= S0 (day-two tests for existing code are never refused).
# File format (v3): line 1 "# protostar gate baseline v3" (older projects: "# templatecentral gate baseline v3"; an existing line is kept, and a new file takes the older line while harness.json still has templatecentral_version, because the gates that judge that commit may know no other); then one line per entry "gate TAB file TAB count" (budget entries add "TAB S0"), sorted bytewise by gate and file. Exit 0 ok, 1 a finding or growth, 2 a usage error or an unusable file. No network except that the dockerfile gate may download the pinned hadolint (ensure_hadolint in scripts/lib.sh; any run mode that runs the Dockerfile check, record, rebaseline, dry, check and prune); nothing is read from .env files.
# Limits: the count is the rule (no fingerprints), so a fixed finding swapped for a new one in the same file within the recorded count passes; only findings in the adapter shapes above are counted; a baseline edited outside git or pushed to a host with no CI is not seen; "record" refuses a raise only while the gate has an entry, so after zero findings at adoption or a prune to zero it accepts new ones ("growth" still flags them).
set -u
# Only seeded_set may set the seeded list: an inherited one would turn findings into "@seeded".
unset GB_SEEDED

TAB=$(printf '\t')
NL='
'
die() { echo "gate-baseline: $1" >&2; exit 2; }
. "$(dirname "$0")/lib.sh" 2> /dev/null || die "scripts/lib.sh is missing or unreadable"
declare -F tc_lib_loaded > /dev/null && [ -n "${BASELINE_GATES:-}" ] || die "scripts/lib.sh is empty or incomplete"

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
[ $# -gt 0 ] || die "usage: gate-baseline.sh [-C dir] [-f file] <record|rebaseline|check|prune|validate|growth|run|apply> ..."
CMD=$1
shift
ROOT_LOGICAL=$ROOT
if ! ROOT=$(cd -P -- "$ROOT" 2>/dev/null && pwd -P); then die "cannot enter $ROOT_LOGICAL"; fi
BREL=${BFILE:-.claude/gate-baseline.txt}
case "$BREL" in /*) BPATH=$BREL ;; *) BPATH=$ROOT/$BREL ;; esac

W=$(mktemp -d "${TMPDIR:-/tmp}/gatebl.XXXXXX") || die "cannot create a temp dir"
trap 'rm -rf "$W"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

valid_gate() { case "$1" in ''|*[!a-z0-9-]*) return 1 ;; esac; return 0; }

# parse <adapter>: stdin to one line per finding, "file TAB count TAB src". Normal findings count 1 with no src; a budget breach gives its excess test LOC and S. A seeded file (GB_SEEDED list) becomes "@seeded".
parse() {
  LC_ALL=C GB_ROOTS="$ROOT$NL$ROOT_LOGICAL" GB_SEEDED="${GB_SEEDED:-}" awk -v ad="$1" '
    function rel(p,   i, r) {
      for (i = 1; i <= nr; i++) { r = R[i]; while (r ~ /\/$/) r = substr(r, 1, length(r) - 1); if (r != "" && index(p, r "/") == 1) { p = substr(p, length(r) + 2); break } }
      while (index(p, "./") == 1) p = substr(p, 3)
      return p
    }
    BEGIN {
      nr = split(ENVIRON["GB_ROOTS"], R, "\n"); esc = sprintf("%c", 27)
      if (ENVIRON["GB_SEEDED"] != "") while ((getline s < ENVIRON["GB_SEEDED"]) > 0) S[s] = 1
    }
    {
      line = $0
      gsub(esc "\\[[0-?]*[ -/]*[@-~]", "", line); sub(/\r$/, "", line); sub(/[[:space:]]+$/, "", line)
      f = ""; n = 1; src = ""
      if (ad == "tsc") {
        if (line !~ /^[[:space:]]/ && match(line, /\([0-9]+,[0-9]+\): (error|warning) /)) f = substr(line, 1, RSTART - 1)
      } else if (ad == "pyright") {
        if (match(line, /:[0-9]+:[0-9]+ - [a-z]+: /)) { f = substr(line, 1, RSTART - 1); sub(/^[[:space:]]+/, "", f) }
      } else if (ad == "excl") {
        pre = "check-exclude-reasons: "
        if (index(line, pre) == 1) {
          rest = substr(line, length(pre) + 1)
          if (match(rest, /:[0-9]+ /) && RSTART > 1 && substr(rest, 1, RSTART - 1) !~ / /) f = substr(rest, 1, RSTART - 1)
        }
      } else if (ad == "budget") {
        if (match(line, /: test LOC [0-9]+ vs source LOC [0-9]+: [0-9.]+ per 100 source LOC, limit [0-9.]+ \(TEST_BUDGET_MAX_RATIO\)$/)) {
          f = substr(line, 1, RSTART - 1)
          split(substr(line, RSTART + 11), bp, " ")
          t = bp[1] + 0; s = bp[5]; sub(/:$/, "", s); s += 0; lim = bp[12] + 0
          n = t - int(lim * s / 100); src = s
          if (n < 1) n = 1
        }
      } else if (ad == "bundle") {
        if (match(line, /^check-bundle-size: [^ ]+ emits [0-9]+ bytes gzip /)) {
          split(substr(line, 20), bp, " ")
          f = ENVIRON["GB_KEY"]; n = bp[3] + 0
          if (f == "" || f ~ /\t/ || n < 1) f = ""
        }
      } else if (ad == "lic") {
        pre = "check-licences: "
        if (index(line, pre) == 1) {
          rest = substr(line, length(pre) + 1)
          hp = index(rest, " has licence ")
          tail = 0
          for (q = 1; q <= length(rest); q++) if (substr(rest, q, 17) == ", which is not in") tail = q
          if (hp > 1 && tail > hp + 13) {
            pk = substr(rest, 1, hp - 1); lc = substr(rest, hp + 13, tail - hp - 13)
            sub(/@[^@\/]+$/, "", pk)
            f = pk " " lc
            if (f in seenlic) f = ""
            else seenlic[f] = 1
          }
        }
      } else {
        if (match(line, /:[0-9]+ [A-Z]+[0-9]+ (error|warning|info|style): /)) f = substr(line, 1, RSTART - 1)
        else if (match(line, /:[0-9]+(:[0-9]+)?: /)) { f = substr(line, 1, RSTART - 1); sub(/^[[:space:]]+/, "", f); sub(/^FAIL /, "", f) }
      }
      if (f == "" || f ~ /\t/) next
      f = rel(f)
      if (f in S) { printf "@seeded\t1\t\n"; next }
      printf "%s\t%d\t%s\n", f, n, src
    }'
}

# eslint_lines <json file>: eslint -f json as "path:line:col: message [Severity/rule]" lines; exit 3 on JSON that is not eslint output.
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
        o.push(f.filePath.replace(/[\r\n]+/g, " ") + ":" + (m.line || 0) + ":" + (m.column || 0) + ": " + String(m.message).replace(/[\r\n]+/g, " ") + " [" + (m.severity === 2 ? "Error" : "Warning") + (m.ruleId ? "/" + m.ruleId : "") + "]");
      }
    }
    if (o.length) console.log(o.join("\n"));
  ' "$1"
}

# jscpd_lines <json file>: jscpd's json report as one "path:line: clone" line per file side; exit 3 on anything that is not that report.
jscpd_lines() {
  node -e '
    var fs = require("fs"), d, o = [], i, x, k, n;
    function bad() { console.log("gate-baseline: the jscpd json report cannot be parsed"); process.exit(3); }
    try { d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch (e) { bad(); }
    if (!d || typeof d !== "object" || !Array.isArray(d.duplicates) || !d.statistics || typeof d.statistics !== "object") bad();
    for (i = 0; i < d.duplicates.length; i++) {
      x = d.duplicates[i];
      if (!x || typeof x !== "object") bad();
      for (k of ["firstFile", "secondFile"]) {
        n = x[k] && x[k].name;
        if (typeof n !== "string" || n === "" || /[\t\r\n]/.test(n)) bad();
        o.push(n + ":" + (Number.isInteger(x[k].start) ? x[k].start : 1) + ": clone");
      }
    }
    if (o.length) console.log(o.join("\n"));
  ' "$1"
}

# --- the file ---
# entries <file>: its entry lines. gate_lines <gate>: that gate's entries as "file TAB count TAB src".
entries() { tail -n +2 "$1" 2>/dev/null; }
gate_lines() { entries "$BPATH" | awk -F'\t' -v g="$1" '$1 == g { print $2 "\t" $3 "\t" $4 }'; }

# validate_file <path> <label>: prints each problem, returns 1 when there is any.
validate_file() {
  local f=$1 label=$2 out
  if [ -L "$f" ]; then echo "gate-baseline: $label is a symlink; replace it with the regular file (restore it from git)" >&2; return 1; fi
  if [ ! -f "$f" ]; then echo "gate-baseline: $label is missing; restore it from git, or record it with: bash scripts/gate-baseline.sh record" >&2; return 1; fi
  if ! baseline_header_ok "$(head -n 1 "$f")"; then echo "gate-baseline: $label does not start with the line: $BASELINE_HEADER (record the baseline again)" >&2; return 1; fi
  if [ -n "$(tail -c 1 "$f")" ]; then echo "gate-baseline: $label does not end in a newline" >&2; return 1; fi
  out=$(tail -n +2 "$f" | LC_ALL=C awk -F'\t' '
    NF < 3 || NF > 4 { printf "line %d: expected gate, file, count (and a budget source count)\n", NR + 1; next }
    $1 !~ /^[a-z0-9-]+$/ { printf "line %d: bad gate name\n", NR + 1 }
    $2 == "" { printf "line %d: empty file\n", NR + 1 }
    $3 !~ /^[1-9][0-9]*$/ { printf "line %d: count is not a positive integer\n", NR + 1 }
    NF == 4 && $4 !~ /^[1-9][0-9]*$/ { printf "line %d: source count is not a positive integer\n", NR + 1 }
    { k = $1 "\t" $2; if (k <= prev && NR > 1) printf "line %d: not sorted, or a duplicate gate and file\n", NR + 1; prev = k }')
  if [ -n "$out" ]; then printf 'gate-baseline: %s: %s\n' "$label" "$out" >&2; return 1; fi
  return 0
}

# write_baseline <entries-file>: header plus the sorted entries replace the file.
write_baseline() {
  local tmp d
  d=$(dirname -- "$BPATH")
  [ ! -L "$BPATH" ] || die "$BREL is a symlink; refusing to write it"
  mkdir -p -- "$d" || die "cannot create $d"
  tmp=$(mktemp "$d/.gate-baseline.XXXXXX") || die "cannot write in $d"
  h=$(head -n 1 "$BPATH" 2>/dev/null)
  if ! baseline_header_ok "$h"; then
    h=$BASELINE_HEADER
    if grep -q '"templatecentral_version"[[:space:]]*:' "$ROOT/.claude/harness.json" 2>/dev/null; then h=$BASELINE_HEADER_OLD; fi
  fi
  if ! { { printf '%s\n' "$h"; LC_ALL=C sort -t "$TAB" -k1,1 -k2,2 "$1"; } >"$tmp" && mv -f -- "$tmp" "$BPATH"; }; then rm -f -- "$tmp"; die "cannot write $BREL"; fi
}

# --- loading a run ---
RC=1
ADAPTER=
GATE=
TOOL=
# load <adapter> <rc>: stdin through the adapter; $W/cur.tsv gets "file TAB count TAB src", sorted. Returns 1 (saying why) when the tool failed with no finding it can read.
load() {
  cat >"$W/load.in"
  # A dead-code app that could not be checked (no config, tool missing or crashed) prints FAIL lines, not findings: another app's findings must not stand in for it.
  if [ "$GATE" = deadcode ] && grep -q '^check-dead-code: FAIL: ' "$W/load.in"; then
    grep '^check-dead-code: FAIL: ' "$W/load.in" >&2
    echo "gate-baseline: $GATE could not check every app (cause above); a failed tool is not a clean run. Fix it and run again." >&2
    return 1
  fi
  parse "$1" <"$W/load.in" >"$W/raw.tsv"
  awk -F'\t' '$1 != "@seeded" { c[$1] += $2; if ($3 != "") s[$1] = $3 } END { for (f in c) printf "%s\t%d\t%s\n", f, c[f], s[f] }' "$W/raw.tsv" | LC_ALL=C sort -t "$TAB" -k1,1 >"$W/cur.tsv"
  if [ "$2" -ne 0 ] && [ ! -s "$W/raw.tsv" ]; then
    tail -n 10 "$W/load.in" >&2
    echo "gate-baseline: $GATE exited $2 with no finding it can read; a failed tool is not a clean run. Fix the tool error above and run again." >&2
    return 1
  fi
  return 0
}

# compare_gate: $W/cur.tsv against the gate's recorded lines. Prints NEW lines to stderr and REMOVABLE notes to stdout; returns 1 on a new finding.
SCOPEF=
compare_gate() {
  gate_lines "$GATE" >"$W/old.tsv"
  local unit="finding(s)"
  case "$GATE" in bundle-size) unit="gzip byte(s)" ;; test-budget) unit="excess test LOC" ;; esac
  awk -F'\t' -v g="$GATE" -v unit="$unit" -v sum="$W/sum" -v scopef="${SCOPEF:-}" '
    BEGIN { if (scopef != "") while ((getline l < scopef) > 0) if (l != "") { ns++; sc[ns] = l } }
    function in_scope(f,   i) {
      if (ns == 0) return 1
      for (i = 1; i <= ns; i++) if (f == sc[i] || index(f, sc[i] "/") == 1) return 1
      return 0
    }
    FILENAME == oldf { b[$1] = $2 + 0; bs[$1] = $3; next }
    { c[$1] = $2 + 0; cs[$1] = $3 }
    END {
      for (f in c) {
        if (c[f] <= b[f] + 0) continue
        if (f in bs && bs[f] != "" && cs[f] != "" && cs[f] + 0 <= bs[f] + 0) continue
        printf "NEW %s: %s: %d %s, baseline %d\n", g, f, c[f], unit, b[f] + 0; nn++
      }
      for (f in b) if (b[f] > c[f] + 0 && in_scope(f)) { printf "REMOVABLE %s: %s: baseline %d, found %d\n", g, f, b[f], c[f] + 0; nr++ }
      print nn + 0, nr + 0 > sum
    }' oldf="$W/old.tsv" "$W/old.tsv" "$W/cur.tsv" >"$W/report" 2>&1
  read -r NNEW NREM <"$W/sum"
  grep -v '^REMOVABLE' "$W/report" | sed 's/^/gate-baseline: /' >&2
  # The per-file REMOVABLE lines are an offer to prune, not a finding: they print in full the first time a given set shows up and as the count line alone while the set is unchanged, so a push does not repeat the same hint. The seen-key sits in the git directory (never a tracked file) and a failed read or write only means the full list prints again.
  grep '^REMOVABLE' "$W/report" | LC_ALL=C sort >"$W/removable"
  rkey=; rfile=
  if rgd=$(git -C "$ROOT" rev-parse --absolute-git-dir 2>/dev/null) && [ -n "$rgd" ]; then rfile="$rgd/tc-gate-baseline-removable-seen"; fi
  [ -s "$W/removable" ] && [ -n "$rfile" ] && rkey="$GATE $(cksum <"$W/removable" | tr ' ' '-')"
  if [ -n "$rkey" ] && [ -f "$rfile" ] && grep -qxF -- "$rkey" "$rfile" 2>/dev/null; then :
  else
    sed 's/^/gate-baseline: /' "$W/removable"
    # The gate's own stored key is dropped by its line start (awk index, a fixed prefix), never by a substring: a gate whose name ends in this gate's name keeps its key. An empty set stores no key, so the full list prints again when the same set returns.
    if [ -n "$rfile" ]; then { awk -v p="$GATE " 'index($0, p) != 1' "$rfile" 2>/dev/null; [ -z "$rkey" ] || printf '%s\n' "$rkey"; } >"$W/seen.new" 2>/dev/null && cat "$W/seen.new" >"$rfile" 2>/dev/null; fi
  fi
  if [ "$NNEW" -gt 0 ]; then echo "gate-baseline: $GATE has findings beyond $BREL. Fix them; the baseline may not grow." >&2; return 1; fi
  if [ "$NREM" -gt 0 ]; then echo "gate-baseline: $GATE has $NREM file(s) with fewer findings than recorded; lower the counts with: bash scripts/gate-baseline.sh run prune $GATE"; fi
  echo "gate-baseline: $GATE ok (no new finding)"
  return 0
}

# amount: what $W/cur.tsv holds for $GATE, in that gate's unit.
amount() {
  local n f
  n=$(awk -F'\t' '{ n += $2 } END { print n + 0 }' "$W/cur.tsv")
  f=$(wc -l <"$W/cur.tsv" | tr -d ' ')
  case "$GATE" in
    bundle-size) echo "$n gzip byte(s) for $f frontend folder(s)" ;;
    test-budget) echo "$n excess test LOC in $f app(s)" ;;
    *) echo "$n finding(s) in $f file(s)" ;;
  esac
}

# store_gate <record|rebaseline>: replaces the gate's entries with $W/cur.tsv. record refuses to raise a count the file holds.
store_gate() {
  local mode=$1
  if [ "$mode" = record ] && [ -f "$BPATH" ]; then
    gate_lines "$GATE" >"$W/old.tsv"
    # A new row in a committed baseline is growth to the ratchet, whose merge-base copy judges a refresh, so record adds none for a bundle that needs no forgiveness.
    if [ "$GATE" = bundle-size ] && [ -n "$RUNMODE" ] && [ "$RCV" -eq 0 ] && [ ! -s "$W/old.tsv" ] && git -C "$ROOT" cat-file -e "HEAD:./$BREL" 2>/dev/null; then
      echo "gate-baseline: bundle-size is within its budget and the committed baseline has no entry for it; record adds none. To add one, run: bash scripts/gate-baseline.sh run rebaseline bundle-size (growth the owner must approve)"; return 0
    fi
    if [ -s "$W/old.tsv" ] && ! compare_gate >/dev/null 2>&1; then
      # RCV 0 means the bundle is within its budget, so growth since the recorded size is allowed; the entry is not raised.
      if [ "$GATE" = bundle-size ] && [ -n "$RUNMODE" ] && [ "$RCV" -eq 0 ]; then echo "gate-baseline: bundle-size is within its budget; the recorded entry stands"; return 0; fi
      echo "gate-baseline: $GATE is already baselined and its findings grew; the file may only shrink. Fix them, or run rebaseline if the growth is intended." >&2
      return 1
    fi
  fi
  : >"$W/body"
  if [ -f "$BPATH" ] || [ -L "$BPATH" ]; then
    validate_file "$BPATH" "$BREL" || exit 2
    entries "$BPATH" | awk -F'\t' -v g="$GATE" '$1 != g' >"$W/body"
  fi
  awk -F'\t' -v g="$GATE" '{ printf "%s\t%s\t%s", g, $1, $2; if ($3 != "") printf "\t%s", $3; printf "\n" }' "$W/cur.tsv" >>"$W/body"
  write_baseline "$W/body"
  echo "gate-baseline: $GATE recorded $(amount)"
}

# prune_gate: lowers the gate's counts to the current ones, drops files with none; never adds or raises, a budget source count included, so verify-harness.sh --base accepts the result.
prune_gate() {
  gate_lines "$GATE" >"$W/old.tsv"
  entries "$BPATH" | awk -F'\t' -v g="$GATE" '$1 != g' >"$W/body"
  awk -F'\t' -v g="$GATE" -v sum="$W/sum" '
    FILENAME == curf { c[$1] = $2 + 0; cs[$1] = $3; next }
    { n = $2 + 0; s = $3
      if (!($1 in c)) { gone++; next }
      if (c[$1] < n) { n = c[$1]; if (s != "" && cs[$1] != "" && cs[$1] + 0 < s + 0) s = cs[$1]; lowered++ }
      printf "%s\t%s\t%d", g, $1, n; if (s != "") printf "\t%s", s; printf "\n" }
    END { print gone + 0, lowered + 0 > sum }' curf="$W/cur.tsv" "$W/cur.tsv" "$W/old.tsv" >>"$W/body"
  write_baseline "$W/body"
  read -r NGONE NLOW <"$W/sum"
  echo "gate-baseline: $GATE pruned: $NGONE file(s) removed, $NLOW lowered"
}

# gate_args <args...>: gate, adapter and options of the stdin commands.
gate_args() {
  [ $# -ge 2 ] || die "usage: gate-baseline.sh $CMD <gate> <adapter> [--rc N]"
  GATE=$1; ADAPTER=$2; shift 2
  valid_gate "$GATE" || die "bad gate name '$GATE'"
  case "$CMD" in record|rebaseline) case " $BASELINE_GATES " in *" $GATE "*) ;; *) die "unknown gate '$GATE'" ;; esac ;; esac
  case "$ADAPTER" in colon|tsc|pyright|excl|budget|bundle|lic) ;; *) die "unknown adapter '$ADAPTER' (colon, tsc, pyright, excl, budget, bundle, lic)" ;; esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --rc) shift; [ $# -gt 0 ] || die "--rc needs a number"; RC=$1; case "$RC" in ''|*[!0-9]*) die "--rc needs a number" ;; esac ;;
      *) die "unknown option $1" ;;
    esac
    shift
  done
}

cmd_validate() {
  validate_file "$BPATH" "$BREL" || exit 1
  echo "gate-baseline: $BREL ok ($(entries "$BPATH" | wc -l | tr -d ' ') entries)"
}
cmd_store() { gate_args "$@"; load "$ADAPTER" "$RC" || exit 1; store_gate "$MODE" || exit 1; }
cmd_check() {
  gate_args "$@"
  validate_file "$BPATH" "$BREL" || exit 2
  load "$ADAPTER" "$RC" || exit 1
  compare_gate || exit 1
}
cmd_prune() {
  gate_args "$@"
  validate_file "$BPATH" "$BREL" || exit 2
  load "$ADAPTER" "$RC" || die "not pruning on a failed run"
  prune_gate
}

cmd_growth() {
  [ $# -ge 1 ] || die "usage: gate-baseline.sh growth <base-ref> [<head-ref>]"
  local base=$1 head=${2:-HEAD} intro=0
  case "$BREL" in
    /*|..|../*|*/..|*/../*) die "growth needs a baseline path inside the project directory (relative, no .. segment), not $BREL" ;;
  esac
  base=$(full_ref "$base")
  command -v git >/dev/null 2>&1 || die "git not found"
  git -C "$ROOT" rev-parse --verify -q "$base^{commit}" >/dev/null || die "$base is not a commit"
  git -C "$ROOT" rev-parse --verify -q "$head^{commit}" >/dev/null || die "$head is not a commit"
  if ! git -C "$ROOT" show "$head:./$BREL" >"$W/head.txt" 2>/dev/null; then
    echo "gate-baseline: $BREL does not exist at $head; nothing grew (the gates fail closed without it)"; exit 0
  fi
  if ! validate_file "$W/head.txt" "$BREL at $head" 2>"$W/err"; then printf 'UNREADABLE %s: %s\n' "$BREL" "$(tr '\n' ' ' <"$W/err")"; exit 2; fi
  if git -C "$ROOT" show "$base:./$BREL" >"$W/base.txt" 2>/dev/null; then
    if ! validate_file "$W/base.txt" "$BREL at $base" 2>"$W/err"; then printf 'UNREADABLE %s: %s\n' "$BREL" "$(tr '\n' ' ' <"$W/err")"; exit 2; fi
  else
    printf '%s\n' "$BASELINE_HEADER" >"$W/base.txt"; intro=1
  fi
  awk -F'\t' -v p="$BREL" -v intro="$intro" '
    FILENAME == base { if (FNR > 1) { b[$1 "\t" $2] = $3; bs[$1 "\t" $2] = $4 } next }
    FNR > 1 {
      k = $1 "\t" $2
      if ($3 + 0 > b[k] + 0 || ($4 + 0 > 0 && bs[k] + 0 > 0 && $4 + 0 > bs[k] + 0)) { printf "WEAKENED %s: the baseline grew: %s %s (%d -> %d)\n", p, $1, $2, b[k] + 0, $3; n++ }
    }
    END {
      if (n + 0 == 0) exit 0
      if (intro) printf "WEAKENED %s: the baseline file is new in this change, so every entry counts as growth\n", p
      exit 1
    }' base="$W/base.txt" "$W/base.txt" "$W/head.txt" || exit 1
  echo "gate-baseline: the baseline did not grow"
}

# --- judging a captured command (run and apply) ---
# judge_rc <gate> <tool> <rc>: only a tool's own finding exit codes can be judged; any other code may have cut the run short, so it fails.
judge_rc() {
  case "$2:$3" in
    ?*:0|eslint:1|ruff:1|pyright:1|script:1|tsc:1|tsc:2) return 0 ;;
  esac
  echo "gate-baseline: $1: the $2 command exited $3, which is not an exit code for findings, so the run may be incomplete and the gate fails." >&2
  return 1
}

# verdict <gate> <tool> <adapter> <rc> <stdout file> <stderr file>: findings from stdout, plus stderr for a tool that is not a script (a script gate runs with 2>&1). Returns 0 pass, 1 fail.
verdict() {
  GATE=$1; TOOL=$2; ADAPTER=$3; RC=$4
  judge_rc "$GATE" "$TOOL" "$RC" || return 1
  cp "$5" "$W/judged.txt"
  if [ "$TOOL" != script ] && [ "$TOOL" != jscpd ] && [ -s "$6" ]; then cat "$6" >>"$W/judged.txt"; fi
  load "$ADAPTER" "$RC" <"$W/judged.txt" || return 1
  compare_gate
}

# adapter_for <gate> <tool>: the adapter that reads the output, empty for a tool the baseline does not know.
adapter_for() {
  case "$2" in
    eslint|ruff) echo colon ;;
    tsc) echo tsc ;;
    pyright) echo pyright ;;
    jscpd) echo colon ;;
    script) case "$1" in exclude-reasons) echo excl ;; test-budget) echo budget ;; bundle-size) echo bundle ;; licences) echo lic ;; *) echo colon ;; esac ;;
  esac
}

cmd_apply() {
  [ $# -ge 1 ] || die "usage: gate-baseline.sh apply <gate> --tool NAME --rc N --out FILE --err FILE"
  local g=$1 t=unknown rc="" of="" ef="" ad
  shift
  valid_gate "$g" || die "bad gate name '$g'"
  while [ $# -gt 0 ]; do
    case "$1" in
      --scope) shift; [ $# -gt 0 ] || die "--scope needs a file"; [ -f "$1" ] || die "--scope needs a file"; SCOPEF=$1 ;;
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
  ad=$(adapter_for "$g" "$t")
  [ -n "$ad" ] || { echo "gate-baseline: $g: the tool '$t' is not one this gate knows, so the command is not judged and fails." >&2; exit 2; }
  if [ "$t" = eslint ]; then
    eslint_lines "$of" >"$W/eslint.txt" 2>"$W/lines.err" || { echo "gate-baseline: $g: the eslint output cannot be read, so the gate cannot be judged." >&2; exit 2; }
    of=$W/eslint.txt
  fi
  if [ "$t" = jscpd ]; then
    jscpd_lines "$of" >"$W/jscpd.txt" 2>"$W/lines.err" || { echo "gate-baseline: $g: the jscpd report cannot be read, so the gate cannot be judged." >&2; exit 2; }
    of=$W/jscpd.txt
  fi
  verdict "$g" "$t" "$ad" "$rc" "$of" "$ef" || exit 1
}

# --- run: the project's own gates ---
GATES=$BASELINE_GATES
RUNMODE=
SKIP=
SKIPKIND=
RCV=0
# A bundle app has a next or vite config or dependency, or a manifest that records nextjs or vite-react. Anything else has no bundle to measure.
# BUNDLE_DIR is read as check-bundle-size.sh reads it: absolute as it stands, relative from the project. With no BUNDLE_DIR, a frontend found in a subfolder sets SUBAPP, whatever stack a manifest records: the gate cannot measure it from here, which is not the same as no bundle.
SUBAPP=
bundle_app() {
  local d f
  SUBAPP=
  case "${BUNDLE_DIR:-.}" in /*) d=$BUNDLE_DIR ;; *) d="$ROOT/${BUNDLE_DIR:-.}" ;; esac
  has_frontend "$d" && return 0
  if [ -z "${BUNDLE_DIR:-}" ]; then
    while IFS= read -r f; do
      f=${f%/*}
      if has_frontend "$f"; then SUBAPP=${f#"$ROOT"/}; break; fi
    done < <(find "$ROOT" -mindepth 1 \( -name node_modules -o -name .git -o -name .venv -o -name .next -o -name dist -o -name .claude \) -prune -o -type f \( -name 'next.config.*' -o -name 'vite.config.*' -o -name package.json \) -print | LC_ALL=C sort)
    [ -z "$SUBAPP" ] || return 1
  fi
  grep -Eqs '"stack"[[:space:]]*:[[:space:]]*"(nextjs|vite-react)"' "$ROOT/.claude/harness.json"
}
# bundle_cmd <frontend folder>: the command that records the bundle-size entry, as it must be typed.
bundle_cmd() { printf 'BUNDLE_DIR=%q bash scripts/gate-baseline.sh run record bundle-size' "$1"; }
# has_frontend <dir>: a next or vite config, or a package.json that depends on next or vite.
has_frontend() {
  local f
  for f in "$1"/next.config.* "$1"/vite.config.*; do [ ! -e "$f" ] || return 0; done
  grep -Eqs '"(next|vite)"[[:space:]]*:[[:space:]]*"' "$1/package.json"
}
gate_node_ok() {
  command -v pnpm >/dev/null 2>&1 || { SKIP="pnpm not found"; SKIPKIND=cannot; return 1; }
  [ -d "$ROOT/node_modules" ] || { SKIP="dependencies not installed (no node_modules)"; SKIPKIND=cannot; return 1; }
  return 0
}
py_bin() { if [ -x "$ROOT/.venv/bin/$1" ]; then echo "$ROOT/.venv/bin/$1"; else command -v "$1" 2>/dev/null || true; fi; }
# seeded_set: the hash-verified list of scripts/seeded-files.sh into $W/seeded.txt and GB_SEEDED; findings in those files stay covered by the harness integrity check. A list that cannot be read fails the run.
seeded_set() {
  unset GB_SEEDED
  [ -f "$ROOT/scripts/seeded-files.sh" ] || return 0
  if ! (cd "$ROOT" && bash scripts/seeded-files.sh list .) >"$W/seeded.txt" 2>"$W/lines.err"; then
    echo "gate-baseline: scripts/seeded-files.sh could not read the seeded set, so the gate output cannot be told apart." >&2
    return 1
  fi
  [ -s "$W/seeded.txt" ] && export GB_SEEDED=$W/seeded.txt
  return 0
}
# gate_run <gate>: runs the gate's tool in the project, output in $W/out.txt, exit code in RCV, adapter in ADAPTER, tool name in TOOL.
# Returns 1 with SKIP set when it cannot run: SKIPKIND is na when the gate does not apply to the project, cannot when the project has it but the tool is unavailable.
gate_run() {
  local g=$1 bin f found
  SKIP=
  SKIPKIND=na
  : >"$W/err.txt"
  case "$g" in
    lint)
      if ls "$ROOT"/eslint.config.* >/dev/null 2>&1 || ls "$ROOT"/.eslintrc* >/dev/null 2>&1; then
        gate_node_ok || return 1
        ADAPTER="colon"; TOOL="eslint"; (cd "$ROOT" && pnpm exec eslint . -f json) >"$W/eslint.json" 2>"$W/err.txt"; RCV=$?
        if ! eslint_lines "$W/eslint.json" >"$W/out.txt" 2>>"$W/err.txt"; then RCV=2; cat "$W/out.txt" >>"$W/err.txt"; fi
      elif bin=$(py_bin ruff) && [ -n "$bin" ]; then
        ADAPTER="colon"; TOOL="ruff"; (cd "$ROOT" && "$bin" check --no-cache --output-format concise .) >"$W/out.txt" 2>"$W/err.txt"; RCV=$?
      elif [ -f "$ROOT/ruff.toml" ] || [ -f "$ROOT/.ruff.toml" ] || grep -q '^\[tool\.ruff' "$ROOT/pyproject.toml" 2>/dev/null; then SKIP="ruff is configured but not installed"; SKIPKIND=cannot; return 1
      else SKIP="no eslint.config.* and no ruff"; return 1; fi ;;
    types)
      if [ -f "$ROOT/tsconfig.json" ]; then
        gate_node_ok || return 1
        if ls "$ROOT"/next.config.* >/dev/null 2>&1 && [ -x "$ROOT/node_modules/.bin/next" ]; then (cd "$ROOT" && ./node_modules/.bin/next typegen >/dev/null 2>&1) || true; fi
        ADAPTER=tsc; TOOL=tsc; (cd "$ROOT" && pnpm exec tsc --noEmit --incremental false --pretty false) >"$W/out.txt" 2>"$W/err.txt"; RCV=$?
      elif [ -f "$ROOT/pyrightconfig.json" ] || grep -q 'tool.pyright' "$ROOT/pyproject.toml" 2>/dev/null; then
        bin=$(py_bin pyright)
        [ -n "$bin" ] || { SKIP="pyright is configured but not installed"; SKIPKIND=cannot; return 1; }
        # The scope push and CI type-check (pyright src/), so no debt is recorded that they never see.
        local scope=()
        [ ! -d "$ROOT/src" ] || scope=(src/)
        ADAPTER=pyright; TOOL=pyright; (cd "$ROOT" && "$bin" ${scope[@]+"${scope[@]}"}) >"$W/out.txt" 2>"$W/err.txt"; RCV=$?
      else SKIP="no tsconfig.json and no configured pyright"; return 1; fi ;;
    duplication)
      [ -f "$ROOT/.jscpd.json" ] || { SKIP="no .jscpd.json"; return 1; }
      local jv jc=
      if [ -f "$ROOT/package.json" ]; then
        gate_node_ok || return 1
        [ -x "$ROOT/node_modules/.bin/jscpd" ] || { SKIP="jscpd is not installed (no node_modules/.bin/jscpd)"; SKIPKIND=cannot; return 1; }
        jc="pnpm exec jscpd"
      else
        command -v npx >/dev/null 2>&1 || { SKIP="npx not found"; SKIPKIND=cannot; return 1; }
        jv=$(sed -n 's/^JSCPD_VERSION="\{0,1\}\([0-9][0-9.]*\)"\{0,1\}$/\1/p' "$ROOT/.claude/ci-gates.sh" 2>/dev/null)
        case "$jv" in ''|*$NL*) SKIP="no single JSCPD_VERSION in .claude/ci-gates.sh"; SKIPKIND=cannot; return 1 ;; esac
        jc="npx --offline jscpd@$jv"
      fi
      command -v node >/dev/null 2>&1 || { SKIP="node not found"; SKIPKIND=cannot; return 1; }
      jscpd_roots "$ROOT" 2>"$W/err.txt" || { SKIP="$(cat "$W/err.txt")"; SKIPKIND=cannot; return 1; }
      ADAPTER="colon"; TOOL="jscpd"
      rm -rf "$W/jscpd"
      (cd "$ROOT" && $jc --reporters json --output "$W/jscpd" --threshold 100 --absolute --silent ${JSCPD_ROOTS[@]+"${JSCPD_ROOTS[@]}"}) >"$W/jscpd.log" 2>"$W/err.txt"; RCV=$?
      : >"$W/out.txt"
      if [ "$RCV" -eq 0 ] && ! jscpd_lines "$W/jscpd/jscpd-report.json" >"$W/out.txt" 2>>"$W/err.txt"; then RCV=2; cat "$W/out.txt" >>"$W/err.txt"; : >"$W/out.txt"; fi
      return 0 ;;
    bundle-size)
      [ -f "$ROOT/scripts/check-bundle-size.sh" ] || { SKIP="scripts/check-bundle-size.sh is missing"; return 1; }
      if ! bundle_app; then
        if [ -n "${BUNDLE_DIR:-}" ]; then SKIP="BUNDLE_DIR '$BUNDLE_DIR' holds no Next.js or Vite frontend; set it to the folder with next.config.*, vite.config.* or a next or vite dependency, or unset it"; SKIPKIND=cannot
        elif [ -n "$SUBAPP" ]; then SKIP="a Next.js or Vite frontend sits in $SUBAPP; set BUNDLE_DIR to it, build the app, then run: $(bundle_cmd "$SUBAPP")"; SKIPKIND=cannot
        elif [ ! -f "$ROOT/package.json" ]; then SKIP="no package.json"
        else SKIP="not a Next.js or Vite app"; fi
        return 1
      fi
      ADAPTER=bundle; TOOL=script
      (cd "$ROOT" && TC_BASELINE_OFF=1 bash scripts/check-bundle-size.sh) >"$W/out.txt" 2>&1; RCV=$?
      if [ "$RCV" -eq 2 ]; then SKIP="the bundle was not measured, so no bundle-size entry is recorded; build the app, then run --gate-baseline again${BUNDLE_DIR:+, or: $(bundle_cmd "$BUNDLE_DIR")} ($(head -n 1 "$W/out.txt" | cut -c1-160))"; SKIPKIND=cannot; return 1; fi
      return 0 ;;
    comments)
      [ -f "$ROOT/scripts/check-comments.sh" ] || { SKIP="scripts/check-comments.sh is missing"; return 1; }
      ADAPTER="colon"; TOOL="script"
      (cd "$ROOT" && bash scripts/check-comments.sh --whole) >"$W/out.txt" 2>&1; RCV=$?
      if [ "$RCV" -ge 2 ]; then tail -n 3 "$W/out.txt" >&2; fi
      return 0 ;;
    licences)
      [ -f "$ROOT/scripts/check-licences.sh" ] || { SKIP="scripts/check-licences.sh is missing"; return 1; }
      [ -f "$ROOT/package.json" ] || [ -f "$ROOT/requirements.txt" ] || [ -f "$ROOT/pyproject.toml" ] || { SKIP="no package.json, requirements.txt or pyproject.toml"; return 1; }
      ADAPTER=lic; TOOL=script
      (cd "$ROOT" && TC_BASELINE_OFF=1 bash scripts/check-licences.sh) >"$W/out.txt" 2>&1; RCV=$?
      if [ "$RCV" -eq 2 ]; then SKIP="the licences were not read, so no licences entry is recorded; install the dependencies, then run --gate-baseline again ($(head -n 1 "$W/out.txt" | cut -c1-160))"; SKIPKIND=cannot; return 1; fi
      return 0 ;;
    duplicate-tests|exclude-reasons|deadcode|docs|test-budget|workflows|dockerfile|route-logging|py-sonar)
      case "$g" in
        deadcode) f=check-dead-code.sh ;; test-budget) f=test-budget.sh ;; route-logging) f=check-route-logging.mjs ;; py-sonar) f=check-py-sonar.sh ;; *) f=check-$g.sh ;;
      esac
      [ -f "$ROOT/scripts/$f" ] || { SKIP="scripts/$f is missing"; return 1; }
      ADAPTER="colon"; TOOL="script"
      case "$g" in exclude-reasons) ADAPTER="excl" ;; test-budget) ADAPTER="budget" ;; esac
      case "$g" in
        workflows)
          found=0
          for bin in "$ROOT"/.github/workflows/*.yml "$ROOT"/.github/workflows/*.yaml "$ROOT"/.github/actions/*/action.yml "$ROOT"/.github/actions/*/action.yaml "$ROOT"/azure-pipelines.yml "$ROOT"/azure-pipelines/*.yml; do
            if [ -f "$bin" ]; then found=1; break; fi
          done
          [ "$found" -eq 1 ] || { SKIP="no workflow or pipeline file"; return 1; } ;;
        dockerfile)
          if [ -z "$(find "$ROOT" \( -name node_modules -o -name .git -o -name .venv \) -prune -o -type f \( -name Dockerfile -o -name 'Dockerfile.*' \) -print -quit)" ]; then SKIP="no Dockerfile"; return 1; fi ;;
        route-logging)
          command -v node >/dev/null 2>&1 || { SKIP="node not found"; SKIPKIND=cannot; return 1; } ;;
      esac
      # The baseline must see what the gate sees: get the same pinned hadolint ci-gates.sh dockerfile uses (ensure_hadolint in lib.sh). When it cannot be had, the check runs without it and the NOTE path below holds.
      if [ "$g" = dockerfile ]; then ensure_hadolint || echo "gate-baseline: $HL_ERR" >&2; fi
      case "$g" in
        docs) (cd "$ROOT" && bash scripts/check-docs.sh --raw) >"$W/out.txt" 2>&1; RCV=$? ;;
        route-logging) (cd "$ROOT" && node scripts/check-route-logging.mjs) >"$W/out.txt" 2>&1; RCV=$? ;;
        *) (cd "$ROOT" && bash "scripts/$f") >"$W/out.txt" 2>&1; RCV=$? ;;
      esac
      if [ "$g" = dockerfile ] && [ "$RUNMODE" != check ] && [ "$RUNMODE" != prune ] && grep -q 'hadolint is not installed' "$W/out.txt" 2>/dev/null; then
        # The built-in rules (digest pin, :latest, USER, ADD url) need no hadolint. Their findings are recorded when the check ran and printed findings; nothing is recorded when it could not run or found nothing.
        if [ "$RCV" -eq 1 ] && grep -Eq '^[^[:space:]:][^:]*:[0-9]+: ' "$W/out.txt"; then
          echo "NOTE: hadolint is not installed, so only the built-in Dockerfile findings are recorded; CI also runs hadolint and reports more until a baseline that includes it is recorded. Install hadolint, then run: bash scripts/gate-baseline.sh run rebaseline dockerfile"
          return 0
        fi
        SKIP="NOTE: hadolint is not installed, so no dockerfile entry is recorded, and CI (which always runs hadolint) will report the Dockerfile findings until one is. Install hadolint, then re-run --gate-baseline (or only this gate: bash scripts/gate-baseline.sh run record dockerfile), and commit .claude/gate-baseline.txt"; SKIPKIND=cannot; return 1
      fi ;;
  esac
  return 0
}

cmd_run() {
  if [ $# -lt 1 ] || [ $# -gt 2 ]; then die "usage: gate-baseline.sh run <record|rebaseline|dry|check|prune> [gate]"; fi
  local mode=$1 g worst=0 rec unrec='' only=${2:-}
  case "$mode" in record|rebaseline|dry|check|prune) ;; *) die "unknown run mode '$mode'" ;; esac
  if [ -n "$only" ]; then
    case " $GATES " in *" $only "*) ;; *) die "unknown gate '$only'" ;; esac
  fi
  if [ "$mode" = check ] || [ "$mode" = prune ]; then validate_file "$BPATH" "$BREL" || exit 2; fi
  RUNMODE=$mode
  GB_KEY=$(bundle_key "$ROOT")
  export GB_KEY
  for g in $GATES; do
    if [ -n "$only" ] && [ "$g" != "$only" ]; then continue; fi
    GATE=$g
    case "$g:$mode" in
      bundle-size:check|bundle-size:prune|licences:check|licences:prune|comments:check)
        [ -z "$only" ] || echo "gate-baseline: $g is judged by its own script, which reads $BREL itself, not by run $mode"
        continue ;;
    esac
    case "$g" in lint|types) seeded_set || exit 2 ;; *) unset GB_SEEDED ;; esac
    rec=0
    if [ -f "$BPATH" ] && [ -n "$(gate_lines "$g")" ]; then rec=1; fi
    if [ "$mode" = prune ] && [ "$rec" -eq 0 ]; then echo "gate-baseline: $g has no entry; nothing to prune"; continue; fi
    if ! gate_run "$g"; then
      if [ "$SKIPKIND" = cannot ] && [ "$rec" -eq 0 ]; then unrec="$unrec $g"; fi
      # a run that names one gate and records nothing for it is not a pass; a run of every gate lists them below.
      if [ "$SKIPKIND" = cannot ] && [ -n "$only" ]; then case "$mode" in record|rebaseline) worst=1 ;; esac; fi
      # duplication with no entry keeps the plain jscpd threshold run elsewhere, so a missing jscpd is not this gate's failure.
      if [ "$g" = duplication ] && [ "$rec" -eq 0 ]; then SKIPKIND=na; fi
      if { [ "$mode" = check ] || [ "$mode" = prune ]; } && { [ "$SKIPKIND" = cannot ] || [ "$rec" -eq 1 ]; }; then
        echo "gate-baseline: $g cannot run here ($SKIP)" >&2; worst=1
      else echo "gate-baseline: $g does not apply or was not run ($SKIP)"; fi
      continue
    fi
    if [ -s "$W/err.txt" ]; then cat "$W/err.txt" >&2; fi
    if [ "$mode" = check ]; then verdict "$g" "$TOOL" "$ADAPTER" "$RCV" "$W/out.txt" "$W/err.txt" || worst=1; continue; fi
    if ! judge_rc "$g" "$TOOL" "$RCV"; then worst=1; [ "$rec" -eq 1 ] || unrec="$unrec $g"; continue; fi
    if [ "$TOOL" != script ] && [ "$TOOL" != jscpd ] && [ -s "$W/err.txt" ]; then cat "$W/err.txt" >>"$W/out.txt"; fi
    if ! load "$ADAPTER" "$RCV" <"$W/out.txt"; then worst=1; [ "$rec" -eq 1 ] || unrec="$unrec $g"; continue; fi
    case "$mode" in
      dry) echo "gate-baseline: $g would record $(amount)" ;;
      prune) prune_gate ;;
      *) store_gate "$mode" || worst=1 ;;
    esac
  done
  # harness-refresh.sh reads this line: every gate that has a tool to run here and ended with no baseline entry.
  if [ "$mode" = record ] && [ -n "$unrec" ]; then echo "gate-baseline: not recorded:$unrec"; fi
  exit "$worst"
}

case "$CMD" in
  validate) cmd_validate ;;
  record|rebaseline) MODE=$CMD; cmd_store "$@" ;;
  check) cmd_check "$@" ;;
  prune) cmd_prune "$@" ;;
  growth) cmd_growth "$@" ;;
  run) cmd_run "$@" ;;
  apply) cmd_apply "$@" ;;
  *) die "unknown command '$CMD'" ;;
esac
