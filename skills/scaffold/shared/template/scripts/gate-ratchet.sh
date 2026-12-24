#!/usr/bin/env bash
# Gate ratchet: gate-ratchet.sh <base-ref|auto>. Standard: a change may not weaken a gate. Compares HEAD with the merge base by simple reads of a closed list of values. Offline; reads tracked files through git only.
# gate-ratchet.sh --list-guarded [ref] prints "guard<TAB>path<TAB>1" for each tracked file that enforces a gate; ci-gates.sh, verify-harness.sh and protect-files.sh read that list. The list is the old guard set: the gate scripts, hooks, hook and CI configs, and the other harness files named in the pattern below; verify-harness.sh hashes each one and protect-files.sh blocks edits to it.
# --list-guarded exits 3 (message on stderr, nothing on stdout) when the ref has no guarded file and no harness marker (.claude/harness.json or scripts/gate-ratchet.sh): an adoption base that predates the harness. Limit: a base commit forged to look harness-free is not caught.
# Findings: WEAKENED <path>: <why> (exit 1; the human-applied allow-gate-change label can waive it, except on a file that --list-guarded prints for the merge base: ci-gates.sh refuses the label there), UNREADABLE <path>: <why> (exit 1, never waived), a tool or checkout failure (exit 2).
# Checks, each one a plain read:
#   (a) no gate row of .claude/gates.txt is removed, and no gate script that file names is deleted.
#   (b) no numeric threshold is lowered (floors: coverage lines and branches in vitest, vite and jest configs, fail_under in pyproject.toml and .coveragerc, min_tests in test-count.txt) or raised (limits: ruff max-complexity and max-args, max_gzip_kb in bundle-budget.txt, the change-size budget defaults, the test-budget ratio, the jscpd threshold, and minTokens and minLines in every tracked .jscpd.json, so a larger minimum clone size cannot hide duplication). A jscpd minTokens or minLines key the merge base lacks counts as the jscpd default (50 and 5): adding a higher value is a raise, and deleting a key falls back to that default (lower than the base is clean, higher is WEAKENED). HEAD is read with a strict JSON parse (node): invalid JSON, a duplicate key, either key under a nested object, or a value that is not an integer of 1-9 digits is UNREADABLE (fail closed), so the value read is the value jscpd uses. The merge-base copy is read the same way: one that cannot be read exactly is UNREADABLE BASE (fail closed), not skipped. No node is UNREADABLE too.
#   (c) no gate tool is switched off: tsconfig "strict" turned off, pyright typeCheckingMode lowered, a ruff select entry dropped, a ruff ignore or per-file-ignores entry added for C901, FIX, BLE, ASYNC or A, more eslint "off" settings than before, a knip config or [tool.vulture] section removed.
#   (f) scripts/gate-baselined.sh (the wrapper that forgives recorded findings) changes in any byte, or is deleted: WEAKENED (the wrapper enforces the gates, so the allow-gate-change label cannot waive it: it needs the owner review that branch protection requires). A granted adoption bootstrap skips it only when its verified rows hold this exact path with the hash of the HEAD blob; a grant on some other row does not. The same per-file vouch is required of gate-baseline.sh and lib.sh before check (d) accepts an adoption baseline. Allow-list: the exact name gate-baselined.sh under any project prefix, any case.
#   (e) .claude/complexity-ignore-allow.txt (the directories the complexity check may leave unlinted) gains no entry; a new file counts every entry. The allow-gate-change label waives it, so a person reviews each added directory.
#   (i) smoke.conf (the smoke gate's setting, read by scripts/smoke.sh) gains or changes a line that is neither blank nor a # comment: WEAKENED, waived by the allow-gate-change label; removing one is clean.
# A value the merge base has and HEAD no longer yields fails closed (UNREADABLE). A tracked config file that the merge base had and HEAD lacks is WEAKENED.
# With no base ref at all (a first push) there is nothing to compare: it prints "first push" and exits 0. A missing or shallow base, or CI without a base branch, fails closed.
# Not judged: files under <project>/.claude/.harness-base/ (the harness refresh's merge copies of the seeded files; no gate reads a setting from them). The harness base step (verify-harness.sh --base) reports a hand edit of a copy whose name --list-guarded lists, outside a granted refresh.
# Every path compare in the ratchet (the gate list, the baseline file, the config names, the guarded set) is case-insensitive, so a case-variant name on a case-insensitive checkout is judged like the exact name: a variant baseline file the merge base lacks is WEAKENED as a new file.
# Bootstrap: lib.sh adoption_bootstrap is the one predicate (adoption: merge base has no harness and no ratchet and HEAD declares the adopt route; refresh: the base has an older harness and HEAD keeps its route with a strictly newer version; either way every seeded path matches the manifest hash). Only then check (d) accepts a new .claude/gate-baseline.txt, if it passes gate-baseline.sh validate and holds only either v3 header (lib.sh baseline_header_ok), or that header and rows of gates in BASELINE_GATES (lib.sh). A header-only file (zero recorded debt) is the one added form; it needs the same grant and the same vouched helpers, and a header followed by a blank line or with no final newline is still refused. An empty file or one without the exact header is a malformed header (exit 2). A malformed header exits 2; any other bad file is reported as a new baseline file. Every other finding still fires, and a base that has the harness gets the normal rules whatever HEAD claims.
# Global eslint ignores (the entries check (e) may baseline) are read by an allow-list: a top-level object (no enclosing {}) holding only an ignores array of plain strings and an optional name, or globalIgnores([plain strings]). An ignores key in a file-scoped object, a nested object or a computed array is scoped and gives nothing. No node gives nothing. Limits: an ignores array built from variables, spreads or an IIFE, a config split over imports.
#   (h) eslint config (any tracked eslint.config.{mjs,js,cjs,ts,mts,cts}): the sonarjs/cognitive-complexity limit may stay or fall, never rise, and the rule may not go from error to warn, off, 1 or 0, or disappear. Allow-list read: only the literal forms 'sonarjs/cognitive-complexity': ['error', N] (or "error", or 2) are parsed, in single or double quotes, whitespace and line breaks tolerated, comments (line, block and trailing) stripped, a limit of 1-6 digits; the key more than once at HEAD, or a head value that is not one literal, is UNREADABLE. The merge base has a parseable rule and HEAD does not give the literal form: UNREADABLE (fail closed), restore the literal form ['error', N]. The merge base has no parseable rule: nothing to compare (the adoption step adds it, check-complexity-rule.sh covers that).
# Will not catch: a cognitive-complexity limit computed at run time (a variable, spread or imported constant; the gate then fails closed if the base had the literal), a per-file override added in a separate config block (the ignore and review gates cover that; but a second key anywhere in the file fails closed), a string or template literal that holds the rule text, a regex literal that holds a quote or /* (such as /'/), which can confuse the comment stripper and hide a commented-out rule or make one look present, an assignment after the literal (c.rules[...] = ...), a base that already repeats the key (no single literal to compare), an eslint config outside the project root; jscpd settings passed on the command line or in package.json; an ignore entry added to .jscpd.json (the exclude-reasons gate covers that); a new .jscpd.json with no merge-base copy; a ruff.toml or .ruff.toml that overrides pyproject.toml; hostile local git config or reflog rewrites; NFC/NFD name tricks; anything CI's label path already governs; a gate script rewritten to pass without running its check; a threshold moved to a config this list does not read (a second vitest config, a CLI flag, an environment variable); a config that sets strict or a rule in a form other than the plain key (extends chains, computed values); rules turned off inside a file that already had the same number of "off" settings; changes inside node_modules; a mode-only (chmod) change to scripts/gate-baselined.sh, since check (f) compares blob bytes; a new wrapper script plus a lefthook.yml or CI repoint to it, beyond what the tracked-file list and CI's label path already cover; edits made in the same change to the checker itself (CI runs the merge-base copy); a change that drops the harness-integrity base step or the whole gate-ratchet job from its own CI file (a change controls its own workflow, so that run cannot see it; the pre-push base compare, branch protection and owner review are what catch it); a change that edits the base branch itself; an owner-approved edit of an enforcement file, which lands by owner review and not through verify-harness.sh --base; a harness refresh whose version, manifest and file hashes are rewritten together (the same limit as seeded-diff.sh); a gate, CI file or command repointed at a copy under .claude/.harness-base/ (the repoint is a change to a gate file, which the tracked-file list and CI's label path cover); a hand edit of a copy there that --list-guarded does not list (for example a vitest config copy), which changes no gate; any hand edit of a copy there in a granted refresh (verify-harness.sh --base exits on the grant before it compares the trees, and the grant hashes no copy), which changes no gate either; uncommitted edits (pre-push judges the committed HEAD, verify-harness.sh without arguments judges the working tree); the first upgrade after a base that predates verify-harness.sh --base, which has nothing to run.
set -uo pipefail

die() { printf 'gate-ratchet: %s\n' "$1" >&2; exit 2; }
. "$(dirname "$0")/lib.sh" 2> /dev/null || die "scripts/lib.sh is missing or unreadable"
declare -F first_push > /dev/null || die "scripts/lib.sh is empty or incomplete"
git rev-parse --git-dir > /dev/null 2>&1 || die "not a git repository"

# Mentions of a gate script: a scripts/ or .claude/ path inside a gate-bearing file.
MENTION='(scripts|[.]claude)/[A-Za-z0-9_@./-]*[A-Za-z0-9_@-]'

# Prints "guard<TAB>path<TAB>1" for each guarded tracked file of ref $1, cwd-relative.
list_guarded() {
  local ref=$1 tr rc
  tr=$(mktemp "${TMPDIR:-/tmp}/gate-ratchet.XXXXXX") || die "cannot create a temporary file"
  git -c core.quotepath=false ls-tree -r --name-only "$ref" > "$tr" 2> /dev/null || { rm -f "$tr"; die "cannot list the tracked files of $ref"; }
  # Gate-bearing files are read in one git call; every scripts/ or .claude/ path they name is guarded too.
  rc=0; grep -Ei '(^|/)([.]claude/(hooks/|[^/]*[.]sh$|settings[.]json$|gates[.]txt$|bundle-budget[.]txt$)|[.]gitleaks[.]toml$|lefthook[.]yml$|[.]lefthook/|[.]github/workflows/ci[.]yml$|azure-pipelines([^/]*|/[^/]*)[.]yml$|scripts/(check-[^/]*|gate-[^/]*|lib[.]sh|seeded-diff[.]sh|seeded-files[.]sh|set-coverage-floor[.]sh|remove-harness[.]sh|export-openapi[.](py|mjs))$|[.]claude/(review-checklist(-stack)?|registry-hosts|release-age-exclude)[.]txt$|[.]claude/skills/(skill-audit|test-consolidate)/SKILL[.]md$|(tsconfig|pyrightconfig)[.]json$)' "$tr" > "$tr.fixed" 2> /dev/null || rc=$?
  [ "$rc" -le 1 ] || { rm -f "$tr" "$tr.fixed"; die "grep failed while deriving the guarded set (exit $rc)"; }
  rc=0; git grep -hoE "$MENTION" "$ref" -- ':(glob)**/.claude/hooks/**' ':(glob)**/.claude/*.sh' ':(glob)**/.claude/gates.txt' ':(glob)**/lefthook.yml' ':(glob)**/.lefthook/**' ':(glob)**/package.json' ':(glob)**/.github/workflows/*.yml' ':(glob)**/azure-pipelines*.yml' 2> /dev/null | sort -u > "$tr.mentions"; rc=${PIPESTATUS[0]}
  [ "$rc" -le 1 ] || { rm -f "$tr" "$tr.fixed" "$tr.mentions"; die "git grep failed while deriving the guarded set (exit $rc)"; }
  awk 'NR == FNR { m[$0] = 1; next } { p = $0; while (1) { if (p in m) { print; break }; i = index(p, "/"); if (!i) break; p = substr(p, i + 1) } }' "$tr.mentions" "$tr" >> "$tr.fixed" || { rm -f "$tr" "$tr.fixed" "$tr.mentions"; die "cannot derive the guarded set"; }
  sort -u "$tr.fixed" | awk '{ printf "guard\t%s\t1\n", $0 }'
  rm -f "$tr" "$tr.fixed" "$tr.mentions"
}

if [ "${1:-}" = --list-guarded ]; then
  ref=${2:-HEAD}
  git rev-parse --verify -q "$ref^{commit}" > /dev/null 2>&1 || die "--list-guarded: $ref is not a commit"
  listed=$(list_guarded "$ref") || exit $?
  if [ -z "$listed" ]; then
    # Nothing guarded: exit 3 only when the ref also holds no harness marker (the one lib.sh adoption_bootstrap uses), so a legacy adoption base is told apart from a broken checker. A ref with the harness and an empty list prints nothing and exits 0, which callers treat as a failure.
    tree=$(git ls-tree -r --name-only "$ref" 2> /dev/null) || die "cannot list the tracked files of $ref"
    rc=0; printf '%s\n' "$tree" | grep -Ei '(^|/)([.]claude/harness[.]json|scripts/gate-ratchet[.]sh)$' > /dev/null || rc=$?
    [ "$rc" -le 1 ] || die "grep failed while looking for the harness marker in $ref (exit $rc)"
    if [ "$rc" -eq 1 ]; then
      echo "gate-ratchet: $ref has no harness and no guarded files; nothing to ratchet against" >&2
      exit 3
    fi
    exit 0
  fi
  printf '%s\n' "$listed"
  exit 0
fi

base_ref=${1:-}
[ -n "$base_ref" ] || die "usage: gate-ratchet.sh <base-ref|auto> (for example origin/main; auto picks protostar.base, origin/HEAD, origin/main or origin/master)"
if [ "$base_ref" = auto ]; then
  # An edited, older lib.sh has no base_key: resolve_base may then drop a configured base. A rewritten base_key is not caught.
  if ! declare -F base_key > /dev/null && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
    die "scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) may be ignored: take the current scripts/lib.sh (templatecentral:migrate)"
  fi
  base_ref=$(resolve_base) || base_ref=""
  if [ -z "$base_ref" ]; then
    fp=0; first_push || fp=$?
    [ "$fp" -eq 0 ] || die "no base branch found, and this is not a genuine first push (a remote-tracking ref, upstream, shallow clone or CI run means a base should exist); $(missing_base_fix) Or pass the base (for example origin/main)."
    echo "gate-ratchet: first push: no base branch, nothing to compare with"
    exit 0
  fi
fi
base_ref=$(full_ref "$base_ref")
mb=$(git merge-base "$base_ref" HEAD 2> /dev/null) || die "no merge base between $base_ref and HEAD (check out with full history)"
git ls-tree -r --name-only "$mb" > /dev/null 2>&1 || die "cannot list the merge base $mb"

wd=$(mktemp -d "${TMPDIR:-/tmp}/gate-ratchet.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$wd"' EXIT
# tracked <ref>: the paths the checks below judge. <project>/.claude/.harness-base/ holds the refresh's three-way merge copies, which no gate reads a setting from, so they are left out here, once for every check (the folder name in that exact case).
tracked() { git -c core.quotepath=false ls-tree -r --name-only "$1" | LC_ALL=C awk '!/(^|\/)[.]claude\/[.]harness-base\//'; }
tracked "$mb" > "$wd/base.paths" || die "cannot list the merge base"
tracked HEAD > "$wd/head.paths" || die "cannot list HEAD"
weak=0
finding() { printf '%s %s: %s\n' "$1" "$2" "$3"; weak=1; }
# gr: grep whose only allowed outcomes are match (0) and no match (1). Any other exit (an unreadable file, a bad pattern) stops the gate with exit 2 and leaves a marker, so a grep inside a pipe or a command substitution cannot read as "no match".
gr() { local r=0; grep "$@" || r=$?; if [ "$r" -ge 2 ]; then printf 'gate-ratchet: grep failed (exit %s)\n' "$r" >&2; : > "$wd/grep.err"; exit 2; fi; return "$r"; }
head_has() { gr -Fxq -- "$1" "$wd/head.paths"; }
# lc <text>: lower case, so a path compare cannot be bypassed by a case-variant name on a case-insensitive checkout.
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
# show <ref> <path>: the file text with carriage returns removed.
show() { git show "$1:./$2" 2> /dev/null | tr -d '\r'; }
# blob <ref> <path>: the file byte for byte. The baseline is read this way, as gate-baseline.sh validate reads it, so a carriage return cannot pass here and be refused there.
blob() { git show "$1:./$2" 2> /dev/null; }

# num <ref> <path> <regex with one group>: the first whole number the group captures, or nothing.
num() { show "$1" "$2" | sed -nE "s/.*$3.*/\\1/p" | gr -E '^[0-9]+$' | sed -n 1p; }

# has <ref> <path> <ERE>: the file at the ref matches the pattern (read through a temp file, not an early-exit pipe).
has() { show "$1" "$2" > "$wd/has.txt"; gr -qE "$3" "$wd/has.txt"; }

# cmp_num <path> <regex> <min|max> <label>: a floor may not fall, a limit may not rise.
cmp_num() {
  local p=$1 re=$2 dir=$3 label=$4 b h
  b=$(num "$mb" "$p" "$re"); [ -n "$b" ] || return 0
  h=$(num HEAD "$p" "$re")
  if [ -z "$h" ]; then finding UNREADABLE "$p" "$label was $b at the merge base and cannot be read now"; return; fi
  if [ "$dir" = min ] && [ "$h" -lt "$b" ]; then finding WEAKENED "$p" "$label lowered from $b to $h"; fi
  if [ "$dir" = max ] && [ "$h" -gt "$b" ]; then finding WEAKENED "$p" "$label raised from $b to $h"; fi
}

# JSCPD_READ: a strict JSON reader (node, which the harness already needs). It prints "key=value" for minTokens and minLines, or "ERR reason". Value is an integer of 1-9 digits, or "absent" (the jscpd default). Any parse failure, any duplicate key at any depth, either key under a non-top-level object, or a value that is not a plain integer of 1-9 digits is an ERR, so the value read is the value jscpd uses, or nothing is read.
JSCPD_READ='
const t = require("fs").readFileSync(0, "utf8"); let i = 0;
const fail = (m) => { throw new Error(m); };
const ws = () => { while (i < t.length && " \t\n\r".includes(t[i])) i++; };
const WANT = ["minTokens", "minLines"]; const found = {};
function str() { if (t[i] !== "\"") fail("expected a string"); const m = /^"(?:[^"\\\u0000-\u001f]|\\(?:["\\\/bfnrt]|u[0-9a-fA-F]{4}))*"/.exec(t.slice(i)); if (!m) fail("bad string"); i += m[0].length; return JSON.parse(m[0]); }
function val(depth) {
  ws(); const c = t[i];
  if (c === "{") {
    i++; const seen = new Set(); ws();
    if (t[i] === "}") { i++; return; }
    for (;;) {
      ws(); const k = str(); if (seen.has(k)) fail("duplicate key " + k); seen.add(k);
      ws(); if (t[i++] !== ":") fail("expected a colon"); ws();
      if (WANT.includes(k)) {
        if (depth !== 0) fail(k + " is not a top-level key");
        const m = /^(0|[1-9][0-9]*)(?![0-9.eE+-])/.exec(t.slice(i));
        if (!m || m[1].length > 9) fail(k + " is not an integer of 1-9 digits");
        found[k] = m[1];
      }
      val(depth + 1); ws();
      if (t[i] === ",") { i++; continue; }
      if (t[i] === "}") { i++; return; }
      fail("expected a comma or }");
    }
  }
  if (c === "[") { i++; ws(); if (t[i] === "]") { i++; return; } for (;;) { val(depth + 1); ws(); if (t[i] === ",") { i++; continue; } if (t[i] === "]") { i++; return; } fail("expected a comma or ]"); } }
  if (c === "\"") { str(); return; }
  const m = /^(-?(0|[1-9][0-9]*)(\.[0-9]+)?([eE][+-]?[0-9]+)?|true|false|null)/.exec(t.slice(i));
  if (!m) fail("bad value"); i += m[0].length;
}
try {
  ws(); if (t[i] !== "{") fail("not an object"); val(0); ws(); if (i < t.length) fail("text after the end");
  for (const k of WANT) console.log(k + "=" + (k in found ? found[k] : "absent"));
} catch (e) { console.log("ERR " + e.message); }
'

# jscpd_min <ref> <path> <key> <default>: prints the value of the top-level key as jscpd uses it (an absent key is the default) and returns 0; prints nothing and returns 1 when the file cannot be read exactly (parse failure, a BOM, duplicate key, nested key, not an integer of 1-9 digits, or no node).
jscpd_min() {
  local out v
  command -v node > /dev/null 2>&1 || return 1
  out=$(show "$1" "$2" | node -e "$JSCPD_READ" 2> /dev/null) || return 1
  v=$(printf '%s\n' "$out" | sed -n "s/^$3=//p")
  case "$v" in absent) echo "$4" ;; '' | *[!0-9]*) return 1 ;; *) echo "$v" ;; esac
}

# jscpd_min_ratchet <path>: minTokens and minLines may not rise above the merge-base value (a larger minimum clone size hides duplication). The caller only reaches a path the merge base tracks, so a base file that cannot be read exactly (a BOM, a duplicate key, invalid JSON, a nested key, a non-integer value) is UNREADABLE BASE (fail closed, never waived): it would otherwise let a raise through unseen. A HEAD value that cannot be read is UNREADABLE too.
jscpd_min_ratchet() {
  local p=$1 k d b h
  if ! command -v node > /dev/null 2>&1; then finding UNREADABLE "$p" "node is not installed, so minTokens and minLines cannot be read (fail closed)"; return; fi
  for k in minTokens:50 minLines:5; do
    d=${k#*:}; k=${k%%:*}
    if ! b=$(jscpd_min "$mb" "$p" "$k" "$d"); then finding UNREADABLE "$p" "UNREADABLE BASE: duplication $k at the merge base cannot be read exactly (a BOM, invalid JSON, a duplicate key, a nested key or not an integer of 1-9 digits), so a raise cannot be judged. Repair the file on the base branch in its own reviewed change; the allow-gate-change label does not waive this"; continue; fi
    if ! h=$(jscpd_min HEAD "$p" "$k" "$d"); then finding UNREADABLE "$p" "duplication $k was $b at the merge base and cannot be read exactly now (invalid JSON, a duplicate key, a nested key or not an integer of 1-9 digits)"; continue; fi
    if [ "$h" -gt "$b" ]; then finding WEAKENED "$p" "duplication $k raised from $b to $h"; fi
  done
}

# rules_for <path>: the closed list of values read from one config, one "regex|min or max|label" row each.
rules_for() {
  case "$(lc "${1##*/}")" in
    vitest.config.* | vite.config.* | jest.config.*) printf '%s\n' 'lines:[[:space:]]*([0-9]+)|min|coverage floor' 'branches:[[:space:]]*([0-9]+)|min|coverage branch floor' ;;
    pyproject.toml) printf '%s\n' '^[[:space:]]*fail_under[[:space:]]*=[[:space:]]*([0-9]+)|min|coverage fail_under' '^[[:space:]]*max-complexity[[:space:]]*=[[:space:]]*([0-9]+)|max|ruff max-complexity' '^[[:space:]]*max-args[[:space:]]*=[[:space:]]*([0-9]+)|max|ruff max-args' ;;
    .coveragerc) echo '^[[:space:]]*fail_under[[:space:]]*=[[:space:]]*([0-9]+)|min|coverage fail_under' ;;
    test-count.txt) echo '^[[:space:]]*min_tests[[:space:]]+([0-9]+)|min|test-count minimum' ;;
    bundle-budget.txt) echo '^[[:space:]]*max_gzip_kb[[:space:]]+([0-9]+)|max|bundle budget' ;;
    check-change-size.sh) printf '%s\n' 'CHANGE_SIZE_MAX_LINES:-([0-9]+)|max|change-size line budget' 'CHANGE_SIZE_MAX_FILES:-([0-9]+)|max|change-size file budget' ;;
    test-budget.sh) echo 'TEST_BUDGET_MAX_RATIO-([0-9]+)|max|test budget ratio' ;;
    .jscpd.json) echo '"threshold"[[:space:]]*:[[:space:]]*([0-9]+)|max|duplication threshold' ;;
  esac
}

# branch_on <path>: branch coverage was switched on at the merge base (branch = true) and must stay on at HEAD.
branch_on() {
  local re='^[[:space:]]*branch[[:space:]]*[=:][[:space:]]*["'"'"']?[Tt]rue'
  if has "$mb" "$1" "$re" && ! has HEAD "$1" "$re"; then finding WEAKENED "$1" "branch coverage (branch = true) is turned off or removed"; fi
}

# ruff_select <ref> <path>: the quoted entries of the first select array, one per line.
ruff_select() {
  show "$1" "$2" | awk '/^[[:space:]]*select[[:space:]]*=/ { on = 1 } on && !done { print } on && /]/ { done = 1 }' | gr -oE '"[^"]+"' | sort -u
}

# ruff_ignored <ref> <path>: the lines of the ruff tables (select arrays left out) that name C901, FIX*, BLE*, ASYNC* or A* codes, which are the Sonar-parity rules; a new such line is an ignore added for a guarded rule.
ruff_ignored() {
  show "$1" "$2" | awk '/^[[:space:]]*\[/ { on = ($0 ~ /^[[:space:]]*\[tool[.]ruff/); insel = 0; next }
    on { if ($0 ~ /^[[:space:]]*(extend-)?select[[:space:]]*=/) insel = 1; if (insel) { if ($0 ~ /]/) insel = 0; next } print }' | gr -E "[\"'](ALL|C|C9|C90|C901|FIX[0-9]*|BLE[0-9]*|ASYNC[0-9]*|A[0-9]*)[\"']" | sort -u || true
}

# rank <mode>: pyright type-checking modes in strictness order.
rank() { case "$1" in off) echo 0 ;; basic) echo 1 ;; standard) echo 2 ;; strict) echo 3 ;; *) echo -1 ;; esac; }

# off_count <ref> <path>: how many eslint rules are set to off.
off_count() { show "$1" "$2" | gr -cE "['\"]off['\"]|:[[:space:]]*0[,[:space:]}]" || true; }

# COG_STRIP: reads an eslint config on stdin and prints it with every comment removed (line comments, block comments across lines, trailing comments) and line breaks turned into spaces. Strings and template literals are copied as they are, so a "//" inside a string stays.
IFS= read -r -d '' COG_STRIP << 'JS' || true
const raw = require("fs").readFileSync(0, "utf8");
let t = "";
for (let k = 0; k < raw.length;) {
  const ch = raw[k];
  if (ch === "/" && raw[k + 1] === "/") { while (k < raw.length && raw[k] !== "\n") k++; t += " "; continue; }
  if (ch === "/" && raw[k + 1] === "*") { const e = raw.indexOf("*/", k + 2); k = e < 0 ? raw.length : e + 2; t += " "; continue; }
  if (ch === '"' || ch === "'" || ch === "`") { let j = k + 1; while (j < raw.length && raw[j] !== ch) { if (raw[j] === "\\") j++; j++; } t += raw.slice(k, j + 1); k = j + 1; continue; }
  t += ch === "\n" || ch === "\r" ? " " : ch; k++;
}
process.stdout.write(t);
JS
# cog_read <ref> <path>: the sonarjs/cognitive-complexity setting of an eslint config, read by an allow-list on the comment-stripped text. Prints "absent" (no such key), "nonode" (the key is there and node is missing), "multi" (the key is there more than once, so no single literal decides it), "ok N" (literal severity error or 2 with a limit of 1-6 digits), "weak SEV" (literal severity warn, off, 1 or 0) or "unparsed" (the key is there in any other form: a variable, a spread, no limit, a longer number).
COG_KEY="['\"]sonarjs/cognitive-complexity['\"]"
cog_read() {
  local flat first rest sev n ws='[[:space:]]*' sevre q="['\"]"
  local num6='[0-9]{1,6}'
  sevre="($q(error|warn|off)$q|[012])"
  if ! command -v node > /dev/null 2>&1; then
    show "$1" "$2" > "$wd/cog.raw"
    if gr -F 'sonarjs/cognitive-complexity' "$wd/cog.raw" > /dev/null; then echo nonode; else echo absent; fi
    return
  fi
  flat=$(show "$1" "$2" | node -e "$COG_STRIP" 2> /dev/null) || { echo unparsed; return; }
  n=$(printf '%s' "$flat" | gr -oE "$COG_KEY" | wc -l | tr -d '[:space:]')
  [ "${n:-0}" -le 1 ] || { echo multi; return; }
  first=$(printf '%s' "$flat" | gr -oE "$COG_KEY$ws:.{0,120}" | sed -n 1p)
  if [ -z "$first" ]; then
    if [ "${n:-0}" -eq 0 ]; then echo absent; else echo unparsed; fi
    return
  fi
  rest=$(printf '%s' "$first" | sed -E "s#^$COG_KEY$ws:$ws##")
  if printf '%s' "$rest" | gr -E "^\\[$ws$sevre$ws,$ws$num6$ws,?${ws}\\]" > /dev/null; then
    sev=$(printf '%s' "$rest" | sed -E "s/^\\[$ws$sevre.*/\\1/" | tr -d "'\"")
    case "$sev" in error | 2) printf 'ok %s\n' "$(printf '%s' "$rest" | sed -E "s/^\\[$ws$sevre$ws,$ws($num6).*/\\3/")" ;; *) echo "weak $sev" ;; esac
  elif printf '%s' "$rest" | gr -E "^$sevre${ws}[],}]" > /dev/null; then
    sev=$(printf '%s' "$rest" | sed -E "s/^$sevre.*/\\1/" | tr -d "'\"")
    case "$sev" in error | 2) echo unparsed ;; *) echo "weak $sev" ;; esac
  else echo unparsed; fi
}

# cog_ratchet <path>: the eslint cognitive-complexity limit and severity may not weaken against the merge base. Any head value that is not a single readable literal fails closed.
cog_ratchet() {
  local p=$1 b h bn hn
  b=$(cog_read "$mb" "$p")
  case "$b" in
    "ok "*) bn=${b#ok } ;;
    nonode) finding UNREADABLE "$p" "node is not installed, so the eslint sonarjs/cognitive-complexity rule cannot be read (fail closed)"; return ;;
    *) return 0 ;;
  esac
  h=$(cog_read HEAD "$p")
  case "$h" in
    "ok "*)
      hn=${h#ok }
      case "$hn$bn" in '' | *[!0-9]*) finding UNREADABLE "$p" "eslint sonarjs/cognitive-complexity limit cannot be compared (fail closed)" ;; *) if [ "$hn" -gt "$bn" ]; then finding WEAKENED "$p" "eslint sonarjs/cognitive-complexity limit raised from $bn to $hn"; fi ;; esac ;;
    "weak "*) finding WEAKENED "$p" "eslint sonarjs/cognitive-complexity severity lowered from error to ${h#weak }" ;;
    absent) finding WEAKENED "$p" "eslint sonarjs/cognitive-complexity rule removed (it was error, limit $bn, at the merge base)" ;;
    multi) finding UNREADABLE "$p" "eslint sonarjs/cognitive-complexity appears more than once now (fail closed, a later entry can override the first); keep one literal 'sonarjs/cognitive-complexity': ['error', $bn] or lower" ;;
    *) finding UNREADABLE "$p" "eslint sonarjs/cognitive-complexity was error with limit $bn at the merge base and is not in the literal form now (fail closed); restore it as 'sonarjs/cognitive-complexity': ['error', $bn] or lower" ;;
  esac
}

# (a) gate rows and gate scripts.
while IFS= read -r g; do
  [ -n "$g" ] || continue
  gsuf=.claude/gates.txt; dir=${g:0:$((${#g} - ${#gsuf}))} # strip the suffix by length, so any case spelling works
  if ! head_has "$g"; then finding WEAKENED "$g" "the gate list is gone"; continue; fi
  show HEAD "$g" > "$wd/gates.head"
  show "$mb" "$g" | while IFS= read -r l; do
    case "$l" in '' | '#'*) continue ;; esac
    gr -Fxq -- "$l" "$wd/gates.head" || printf '%s\n' "$l"
  done > "$wd/gates.gone"
  while IFS= read -r l; do finding WEAKENED "$g" "gate row removed: $l"; done < "$wd/gates.gone"
  show "$mb" "$g" | gr -oE 'scripts/[A-Za-z0-9_.-]+' | sort -u | while IFS= read -r s; do
    gr -Fxq -- "$dir$s" "$wd/base.paths" && ! head_has "$dir$s" && printf '%s\n' "$dir$s"
  done > "$wd/scripts.gone"
  while IFS= read -r s; do finding WEAKENED "$s" "gate script named in $g is deleted"; done < "$wd/scripts.gone"
done < <(gr -Ei '(^|/)[.]claude/gates[.]txt$' "$wd/base.paths")

# config_candidates <path-list>: the paths whose lower-cased file name is one the case below judges, found in one awk pass; the loop then forks only for those, not for every tracked file.
config_candidates() {
  LC_ALL=C awk '{ n = $0; sub(/.*\//, "", n); n = tolower(n)
    if (n ~ /^(vitest|vite|jest|eslint)[.]config[.]/ || n ~ /^tsconfig.*[.]json$/ || n == ".coveragerc" || n == "pyproject.toml" || n == ".jscpd.json" || n == "test-count.txt" || n == "bundle-budget.txt" || n == "check-change-size.sh" || n == "test-budget.sh" || n == "gate-baselined.sh" || n == "pyrightconfig.json" || n == "knip.json" || n == "knip.jsonc") print }' "$1"
}

# vouched <bootstrap-output> <project-dir> <path relative to the project>: returns 0 only when the granted bootstrap lists exactly one row for the path and that row's hash equals the sha256 of the HEAD blob. adoption_bootstrap grants on any one matching seeded row, so a grant alone says nothing about this file; no row, a stale hash, two rows, a matching row with extra tab-separated fields (a path holding a tab would otherwise pose as the real one) or an unreadable blob is no vouch (fail closed). Known limit: check (e) (al_baselined) still grants on any one matching manifest row, with no per-file vouch; it runs no seeded script.
vouched() {
  local want have
  want=$(printf '%s\n' "$1" | awk -F'\t' -v r="$3" '$2 == r { if (NF != 2) bad = 1; print $1; n++ } END { exit (n == 1 && !bad) ? 0 : 1 }') || return 1
  if command -v shasum > /dev/null 2>&1; then have=$(git -C "$2" cat-file blob "HEAD:./$3" 2> /dev/null | shasum -a 256 | cut -d' ' -f1); else have=$(git -C "$2" cat-file blob "HEAD:./$3" 2> /dev/null | sha256sum | cut -d' ' -f1); fi
  [ -n "$want" ] && [ "$want" = "$have" ]
}

# (i) the smoke setting. smoke.conf is not on the --list-guarded list on purpose, so the label can waive the finding.
# smoke_lines <ref> <path>: the setting lines; empty when the file is absent.
smoke_lines() { git cat-file blob "$1:./$2" 2> /dev/null | tr -d '\r' | grep -vE '^[[:space:]]*(#|$)'; }
while IFS= read -r p; do
  now=$(smoke_lines HEAD "$p")
  [ -z "$now" ] || [ "$now" = "$(smoke_lines "$mb" "$p")" ] || finding WEAKENED "$p" "the smoke setting is added or changed (the smoke gate checks less or another route); the allow-gate-change label waives this, so a person reviews it"
done < <(gr -Ei '(^|/)smoke[.]conf$' "$wd/head.paths")

# (b) thresholds and (c) switched-off tools, per tracked config of the merge base.
while IFS= read -r p; do
  name=$(lc "${p##*/}")
  rules_for "$p" > "$wd/rules.txt"
  case "$name" in
    vitest.config.* | vite.config.* | jest.config.* | .coveragerc | pyproject.toml | .jscpd.json | test-count.txt | bundle-budget.txt | check-change-size.sh | test-budget.sh | gate-baselined.sh | tsconfig*.json | pyrightconfig.json | eslint.config.* | knip.json | knip.jsonc) ;;
    *) continue ;;
  esac
  if ! head_has "$p"; then
    case "$name" in
      tsconfig*.json) ;; # a tsconfig may be renamed or merged; the strict check below only judges files HEAD still has
      *) finding WEAKENED "$p" "the config the gates read is deleted"; continue ;;
    esac
    continue
  fi
  if [ "$name" = gate-baselined.sh ]; then
    # (f) the wrapper that forgives recorded findings: any byte of change is a weakening, unless the harness bootstrap (one predicate, same as (d)) grants a refresh whose seeded files all match the manifest.
    if [ "$(git rev-parse "$mb:./$p" 2> /dev/null)" != "$(git rev-parse "HEAD:./$p" 2> /dev/null)" ]; then
      wrel=scripts/gate-baselined.sh
      wpre=${p:0:$((${#p} - ${#wrel}))} # strip the suffix by length, so any case spelling gives the project prefix
      if [ "${wrap_pre:-x}" != "$wpre" ]; then
        wrap_pre=$wpre; wrap_state=no
        # the grant must also vouch for the wrapper itself: a manifest row for exactly this path, with the hash of the HEAD blob (an exact-case path only)
        if [ "$p" = "${wpre}${wrel}" ] && wrap_out=$(adoption_bootstrap "$mb" "${wpre:-.}" 2> /dev/null) && vouched "$wrap_out" "${wpre:-.}" "$wrel"; then wrap_state=yes; fi
      fi
      [ "$wrap_state" = yes ] || finding WEAKENED "$p" "the gate wrapper is changed (it decides which findings a gate forgives); this file enforces the gates, so the allow-gate-change label cannot waive it: it needs the owner review that branch protection requires"
    fi
    continue
  fi
  while IFS='|' read -r re dir label; do
    [ -n "$re" ] || continue
    cmp_num "$p" "$re" "$dir" "$label"
  done < "$wd/rules.txt"
  case "$name" in
    tsconfig*.json)
      if has HEAD "$p" '"strict"[[:space:]]*:[[:space:]]*false'; then finding WEAKENED "$p" "strict is turned off"
      elif has "$mb" "$p" '"strict"[[:space:]]*:[[:space:]]*true' && ! has HEAD "$p" '"strict"[[:space:]]*:[[:space:]]*true|"extends"'; then finding UNREADABLE "$p" "strict was true at the merge base and cannot be read now"; fi ;;
    pyrightconfig.json)
      bm=$(show "$mb" "$p" | sed -nE 's/.*"typeCheckingMode"[[:space:]]*:[[:space:]]*"([a-z]+)".*/\1/p' | sed -n 1p)
      hm=$(show HEAD "$p" | sed -nE 's/.*"typeCheckingMode"[[:space:]]*:[[:space:]]*"([a-z]+)".*/\1/p' | sed -n 1p)
      if [ -n "$bm" ] && [ "$(rank "${hm:-none}")" -lt "$(rank "$bm")" ]; then finding WEAKENED "$p" "typeCheckingMode lowered from $bm to ${hm:-unset}"; fi ;;
    pyproject.toml)
      ruff_select "$mb" "$p" > "$wd/sel.base"; ruff_select HEAD "$p" > "$wd/sel.head"
      while IFS= read -r r; do finding WEAKENED "$p" "ruff select entry dropped: $r"; done < <(comm -23 "$wd/sel.base" "$wd/sel.head")
      ruff_ignored "$mb" "$p" > "$wd/ign.base"; ruff_ignored HEAD "$p" > "$wd/ign.head"
      while IFS= read -r r; do finding WEAKENED "$p" "ruff ignore added for a guarded rule: $(printf '%s' "$r" | tr -s ' ')"; done < <(comm -13 "$wd/ign.base" "$wd/ign.head")
      if has "$mb" "$p" '^[[:space:]]*[[]tool[.]vulture[]]' && ! has HEAD "$p" '^[[:space:]]*[[]tool[.]vulture[]]'; then finding WEAKENED "$p" "the [tool.vulture] section is removed"; fi
      branch_on "$p" ;;
    .coveragerc) branch_on "$p" ;;
    .jscpd.json) jscpd_min_ratchet "$p" ;;
    eslint.config.*)
      b=$(off_count "$mb" "$p"); h=$(off_count HEAD "$p")
      [ "$h" -le "$b" ] || finding WEAKENED "$p" "eslint rules set to off grew from $b to $h"
      cog_ratchet "$p" ;;
  esac
done < <(config_candidates "$wd/base.paths")

# adoption_baseline_ok <baseline-path> <project-prefix>: true when the adoption bootstrap holds (computed once) and the HEAD baseline is the allowed shape: the v3 header, then either nothing (a clean project that records zero debt) or only "gate TAB file TAB count" rows (a test-budget row adds TAB source count) of gates in BASELINE_GATES (lib.sh), passing the HEAD gate-baseline.sh validate. A malformed header is an unusable file (exit 2); any other refusal returns 1 so the caller reports the new file. Nothing else of the ratchet is relaxed.
adoption_baseline_ok() {
  local b=$1 pre=$2 dir=${2:-.} bad
  if [ -z "${adopt_state:-}" ]; then
    adopt_out=$(adoption_bootstrap "$mb" "$dir") && adopt_state=yes || adopt_state=no
  fi
  [ "$adopt_state" = yes ] || return 1
  # the helpers that judge the baseline are run from HEAD, so the manifest must vouch for each one (a row with the HEAD blob hash), not only grant on some other row
  vouched "$adopt_out" "$dir" scripts/gate-baseline.sh && vouched "$adopt_out" "$dir" scripts/lib.sh || return 1
  blob HEAD "$b" > "$wd/bl.new"
  baseline_header_ok "$(head -n 1 "$wd/bl.new")" || die "$b: the baseline header is not '# protostar gate baseline v3'; record the baseline again with scripts/gate-baseline.sh"
  bad=$(tail -n +2 "$wd/bl.new" | baseline_rows_bad) || die "$b: cannot check the baseline rows"
  [ -z "$bad" ] || { printf 'gate-ratchet: %s: %s\n' "$b" "${bad%%$'\n'*}" >&2; return 1; }
  gr -Fxq -- "${pre}scripts/gate-baseline.sh" "$wd/head.paths" && gr -Fxq -- "${pre}scripts/lib.sh" "$wd/head.paths" || return 1
  mkdir -p "$wd/gbh"
  git show "HEAD:./${pre}scripts/gate-baseline.sh" > "$wd/gbh/gate-baseline.sh" 2> /dev/null && git show "HEAD:./${pre}scripts/lib.sh" > "$wd/gbh/lib.sh" 2> /dev/null || return 1
  bash "$wd/gbh/gate-baseline.sh" -C . -f "$wd/bl.new" validate > /dev/null 2>&1
}

# (d) the gate baseline may only shrink: the merge-base copy of gate-baseline.sh judges growth. A new file, a missing base helper or an unreadable file fails closed.
while IFS= read -r b; do
  bl=.claude/gate-baseline.txt; pre=${b:0:$((${#b} - ${#bl}))} # strip the suffix by length, so any case spelling works
  if ! gr -Fxq -- "$b" "$wd/base.paths"; then
    # Adoption bootstrap (lib.sh adoption_bootstrap): the first push of an adoption branch onto a base with no harness records the existing debt as a new baseline. Only that one case, and only a file that validates and holds known gates.
    if [ "$b" = "${pre}.claude/gate-baseline.txt" ] && adoption_baseline_ok "$b" "$pre"; then continue; fi
    finding WEAKENED "$b" "a new baseline file (every recorded count is growth)"; continue
  fi
  blob "$mb" "$b" > "$wd/bl.base"; blob HEAD "$b" > "$wd/bl.head"
  cmp -s "$wd/bl.base" "$wd/bl.head" && continue
  case "$b" in *.claude/gate-baseline.txt) ;; *) finding UNREADABLE "$b" "a baseline file under a case-variant name changed and the exact-name helper cannot judge it (fail closed)"; continue ;; esac
  # The one repair let through without a growth check: HEAD is the merge-base file with its carriage returns removed, byte for byte, so no row differs. The helper cannot read a base with carriage returns.
  tr -d '\r' < "$wd/bl.base" | cmp -s - "$wd/bl.head" && continue
  if ! gr -Fxq -- "${pre}scripts/gate-baseline.sh" "$wd/base.paths" || ! gr -Fxq -- "${pre}scripts/lib.sh" "$wd/base.paths"; then
    finding UNREADABLE "$b" "the merge base has no ${pre}scripts/gate-baseline.sh and lib.sh to judge growth with (fail closed)"; continue
  fi
  mkdir -p "$wd/gb"
  if ! { git show "$mb:${pre}scripts/gate-baseline.sh" > "$wd/gb/gate-baseline.sh" 2> /dev/null && git show "$mb:${pre}scripts/lib.sh" > "$wd/gb/lib.sh" 2> /dev/null; }; then die "cannot read the baseline helper at the merge base"; fi
  grc=0
  (cd "${pre:-.}" && bash "$wd/gb/gate-baseline.sh" -C . growth "$mb" HEAD > "$wd/gb.out" 2>&1) || grc=$?
  [ "$grc" -eq 0 ] && continue
  if [ "$grc" -ge 2 ]; then finding UNREADABLE "$b" "the baseline cannot be read: $(tr '\n' ' ' < "$wd/gb.out" | cut -c1-300)"
  else while IFS= read -r l; do case "$l" in WEAKENED*) printf '%s\n' "$l" ;; esac; done < "$wd/gb.out"; weak=1; fi
done < <(gr -Ei '(^|/)[.]claude/gate-baseline[.]txt$' "$wd/head.paths")

# (e) the complexity ignore allow-list may only shrink: an entry that HEAD has and the merge base lacks is growth (a new file counts every entry). It is waived by the human-applied allow-gate-change label, so a person reviews each added directory.
# One exception, a granted bootstrap (adoption_bootstrap, the same predicate as check (d)): an added entry that only records an ignore the project's own config already had at the merge base is a baseline, not a weakening. "Ignored at the merge base" is a plain read of that config: the directory is a quoted string (spelled E, E/, E/**, **/E or **/E/**, with or without ./) inside an ignores or exclude list of the project eslint.config.* or pyproject.toml. Any other entry is growth as before.
al_entries() { show "$1" "$2" | sed -e 's/[[:space:]]*$//' -e '/^$/d' -e '/^#/d' -e 's#/\*\*$##' -e 's#/$##' | sort -u; }
# base_ignores <project-prefix>: the paths the project config ignored at the merge base, one per line, with a leading ./ and **/ and a trailing /, /** taken off. Only what the complexity gate itself reads counts: the lists of a global eslint ignores object (a {} that holds nothing but ignores and name, so no files, rules or plugins key) or of globalIgnores([...]) in an eslint.config.*, and the exclude and extend-exclude lists inside the [tool.ruff] and [tool.ruff.*] tables of pyproject.toml. A file-scoped eslint ignores, a mypy or pytest exclude, coverage exclude_lines and anything this cannot parse give nothing, so the entry is not baselined.
ign_norm() { sed -E "s/^[\"']//; s/[\"']\$//; s#^[.]/##; s#^[*][*]/##; s#/[*][*]\$##; s#/\$##"; }
ign_strings() { gr -oE "[\"'][^\"']+[\"']" || [ "$?" = 1 ]; }
# ESL_IGN: reads an eslint config on stdin with a small JS scanner (strings, template literals and comments are skipped, brackets are counted) and prints each string of a GLOBAL ignore, quoted, one per line. Global means an allow-list of two shapes only, both with no enclosing {} (a top-level element of the config array or call): an object that holds nothing but an ignores array of plain string literals and an optional name string, or globalIgnores([plain strings]). An ignores key inside any object that has files, rules, plugins or any other key, or inside a nested object, is a scoped ignore and prints nothing.
IFS= read -r -d '' ESL_IGN << 'JS' || true
const raw = require("fs").readFileSync(0, "utf8");
const strEnd = (x, at) => { const q = x[at]; let j = at + 1; while (j < x.length && x[j] !== q) { if (x[j] === "\\") j++; j++; } return j + 1; };
let t = "";
for (let k = 0; k < raw.length;) {
  const ch = raw[k];
  if (ch === "/" && raw[k + 1] === "/") { while (k < raw.length && raw[k] !== "\n") k++; t += " "; continue; }
  if (ch === "/" && raw[k + 1] === "*") { const e = raw.indexOf("*/", k + 2); k = e < 0 ? raw.length : e + 2; t += " "; continue; }
  if (ch === '"' || ch === "'" || ch === "`") { const e = strEnd(raw, k); t += raw.slice(k, e); k = e; continue; }
  t += ch; k++;
}
const n = t.length;
const STR = "(?:\"[^\"\\\\\\n]*\"|'[^'\\\\\\n]*')";
const LIST = "\\[((?:\\s*" + STR + "\\s*,?)*)\\s*\\]";
const objRe = [new RegExp("^\\s*ignores\\s*:\\s*" + LIST + "\\s*,?\\s*(?:name\\s*:\\s*" + STR + "\\s*,?\\s*)?$"), new RegExp("^\\s*name\\s*:\\s*" + STR + "\\s*,\\s*ignores\\s*:\\s*" + LIST + "\\s*,?\\s*$")];
const gRe = new RegExp("^\\s*" + LIST + "\\s*$");
const out = [], stack = [], frames = [];
let i = 0;
const emit = (inner) => { for (const m of inner.matchAll(new RegExp(STR, "g"))) out.push(m[0]); };
const braces = () => stack.filter((x) => x === "{").length;
while (i < n) {
  const c = t[i];
  if (c === '"' || c === "'" || c === "`") { i = strEnd(t, i); continue; }
  if (c === "{" || c === "[" || c === "(") { frames.push({ c, at: i, braces: braces() }); stack.push(c); i++; continue; }
  if (c === "}" || c === "]" || c === ")") {
    const f = frames.pop(); stack.pop();
    if (f && f.c === "{" && f.braces === 0) {
      const body = t.slice(f.at + 1, i);
      for (const r of objRe) { const m = r.exec(body); if (m) { emit(m[1]); break; } }
    }
    i++; continue;
  }
  if (t.startsWith("globalIgnores", i) && !/[A-Za-z0-9_$]/.test(t[i - 1] || " ")) {
    let j = i + 13; while (/\s/.test(t[j] || "")) j++;
    if (t[j] === "(" && braces() === 0) {
      let k = j + 1, d = 0, e = -1;
      for (; k < n; k++) {
        if (t[k] === '"' || t[k] === "'") { k = strEnd(t, k) - 1; continue; }
        if (t[k] === "[") d++;
        else if (t[k] === "]") { d--; if (d === 0) { e = k; break; } }
      }
      if (e > 0) { const m = gRe.exec(t.slice(j + 1, e + 1)); if (m) emit(m[1]); }
    }
    i += 13; continue;
  }
  i++;
}
console.log(out.join("\n"));
JS
base_ignores() {
  local f
  for f in eslint.config.mjs eslint.config.js eslint.config.cjs eslint.config.ts eslint.config.mts eslint.config.cts; do
    command -v node > /dev/null 2>&1 || break
    show "$mb" "$1$f" | node -e "$ESL_IGN" 2> /dev/null | gr -E '^["'"'"']' || [ "$?" = 1 ]
  done
  show "$mb" "${1}pyproject.toml" | awk '
    /^[[:space:]]*\[/ { insec = ($0 ~ /^[[:space:]]*\[tool\.ruff(\]|\.)/); cap = 0 }
    insec && !cap && /^[[:space:]]*(extend-)?exclude[[:space:]]*=[[:space:]]*\[/ { cap = 1 }
    cap { sub(/#.*$/, ""); print; if ($0 ~ /\]/) cap = 0 }' | ign_strings
}
# al_baselined <allow-file-path> <entry>: returns 0 when the bootstrap is granted for the project that holds the file and the entry is an ignore at the merge base.
al_baselined() {
  local suf=.claude/complexity-ignore-allow.txt pre; pre=${1:0:$((${#1} - ${#suf}))} # strip the suffix by length
  [ "$1" = "${pre}.claude/complexity-ignore-allow.txt" ] || return 1
  if [ "${al_state_pre:-x}" != "$pre" ]; then
    al_state_pre=$pre
    if adoption_bootstrap "$mb" "${pre:-.}" > /dev/null 2>&1; then al_state=yes; else al_state=no; fi
    base_ignores "$pre" | ign_norm | sort -u > "$wd/al.ign"
  fi
  [ "$al_state" = yes ] && gr -Fxq -- "$2" "$wd/al.ign"
}
while IFS= read -r a; do
  al_entries "$mb" "$a" > "$wd/al.base"; al_entries HEAD "$a" > "$wd/al.head"
  while IFS= read -r l; do
    al_baselined "$a" "$l" && continue
    finding WEAKENED "$a" "complexity allow-list entry added: $l"
  done < <(comm -13 "$wd/al.base" "$wd/al.head")
done < <(gr -Ei '(^|/)[.]claude/complexity-ignore-allow[.]txt$' "$wd/head.paths")

[ ! -e "$wd/grep.err" ] || die "grep failed inside a pipe (exit 2 or more); no verdict can be given"
if [ "$weak" -ne 0 ]; then
  echo "gate-ratchet: a gate is weaker than at the merge base (findings above). Fix: put each named setting back to its merge-base value (git diff ${mb:0:12} -- <file>). Where the merge base has no value (this change adds the setting, entry or file), remove the addition; if it must stay, the repository owner reviews it and adds the allow-gate-change label. The label cannot waive a change to a file that enforces the gates; that needs the owner review that branch protection requires." >&2
  exit 1
fi
echo "gate-ratchet: ok, no gate is weaker than at the merge base ${mb:0:12}"
