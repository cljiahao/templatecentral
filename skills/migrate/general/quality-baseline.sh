#!/usr/bin/env bash
# Quality baseline: measure a project. It does not intentionally write to it; the last row reports any write.
# Usage: quality-baseline.sh <project-dir> [--label before|after] [--static|--full [--keep-coverage <dir>]]
#        quality-baseline.sh --compare <before-file> [<after-file>]
#   --compare  reads two saved tables (or one table with before and after columns), prints a verdict table and exits 1
#            when lint or type findings, tests failed, suppressions, exclusions, duplication or complexity rose, or
#            coverage or configured thresholds fell, or a number that was measured is no longer measured.
#            Ruff findings of rules that only the after run enables are listed and not counted.
#   --static (default) counts files and lines only. It runs no project code and no tool, uses no network, installs nothing.
#   --full   also runs the project's lint, typecheck and tests, and installs pinned scratch tools into its own scratch directory
#            (network access). Project code runs: tests execute.
#   --keep-coverage <dir>  with --full: copy the Cobertura XML to <dir>/cobertura.xml; <dir> must be outside the project
#            and its parent must exist.
# Prints one markdown table on stdout. Exit 0 when measured, 2 on a usage error.
# --compare exits 0 when nothing got worse and no gate configuration file changed, 1 when a number got worse, 2 on unusable input, 3 when a gate configuration file changed and nothing got worse.
# Seeded files (plugin-shipped, hash-verified) are left out of every count; complexity and jscpd run on a copy or a src dir that holds none.
# Needs bash 3.2+, BSD or GNU coreutils, git; python3 or node reads the JSON/XML reports.
set -u

NL='
'
src=${BASH_SOURCE[0]:-$0}
hops=0
while [ -L "$src" ] && [ "$hops" -lt 40 ]; do
  link=$(readlink -- "$src") || break
  case "$link" in /*) src=$link ;; *) src=$(dirname -- "$src")/$link ;; esac
  hops=$((hops + 1))
done
QB_GEN=$(cd -- "$(dirname -- "$src")" 2>/dev/null && pwd -P) || QB_GEN=.

# Scratch tool versions are pinned so a before run and an after run measure with identical tools.
ESLINT_VERSION=10.14.0
TSESLINT_VERSION=8.72.2
SONARJS_VERSION=4.2.3
JSCPD_VERSION=5.4.3
DIFFCOVER_VERSION=11.0.3   # used by quality-pass.md
COMPLEXITY_LIMIT=15
RUN_LIMIT=${QB_RUN_LIMIT:-600}

# Gate configuration files whose content hash goes into the table; matched on the project-relative path, never on contents.
is_gate_config() {
  case "$1" in
    *'|'*|*$'\n'*|node_modules/*|*/node_modules/*|.venv/*|*/.venv/*|venv/*|*/venv/*|dist/*|*/dist/*|build/*|*/build/*|.next/*|*/.next/*|.git/*|*/.git/*|coverage/*|*/coverage/*|*/__pycache__/*) return 1 ;;
    secrets/*|*/secrets/*|.secrets/*|*/.secrets/*) return 1 ;;
  esac
  case "$(basename "$1" | tr '[:upper:]' '[:lower:]')" in
    .env*|*.pem|*.key|*.p12|*.pfx|*secret*|*credential*|id_rsa*|*.token) return 1 ;;
  esac
  case "$1" in
    # The bracket in .hus[k]y keeps the lint that forbids that hook manager's name in skills/ from matching this fingerprint pattern.
    .github/workflows/*.yml|.github/workflows/*.yaml|.github/actions/*|.github/dependabot.yml|.github/dependabot.yaml|.hus[k]y/*|.azuredevops/*|azure-pipelines/*|*/azure-pipelines/*) return 0 ;;
  esac
  case "$(basename "$1")" in
    playwright.config.*|knip.json|.oxlintrc|.oxlintrc.*|.stylelintrc|.stylelintrc.*|.semgrepignore) return 0 ;;
    eslint.config.*|.eslintrc|.eslintrc.*|.eslintignore|.prettierrc|.prettierrc.*|prettier.config.*|.prettierignore|.editorconfig|biome.json|biome.jsonc) return 0 ;;
    tsconfig*.json|jsconfig.json|next.config.*|nest-cli.json|vite.config.*|vitest.config.*|vitest.workspace.*|jest.config.*|.nycrc|.nycrc.*|.c8rc|.c8rc.*|c8.config.*) return 0 ;;
    codecov.yml|.codecov.yml|.jscpd.json|sonar-project.properties|stryker.conf.*|stryker.config.*|.stryker.conf.*|.stryker.config.*) return 0 ;;
    ruff.toml|.ruff.toml|mypy.ini|.mypy.ini|pyrightconfig.json|.flake8|.pylintrc|pylintrc|pytest.ini|.coveragerc|conftest.py|setup.cfg|tox.ini|pyproject.toml|package.json) return 0 ;;
    lefthook.yml|lefthook.yaml|.gitleaks.toml|gitleaks.toml|.gitleaksignore|.pre-commit-config.yaml|.gitlab-ci.yml|azure-pipelines.yml|Jenkinsfile) return 0 ;;
  esac
  return 1
}

usage() { echo "usage: quality-baseline.sh <project-dir> [--label before|after] [--static|--full [--keep-coverage <dir>]] | --compare <before-file> [<after-file>]" >&2; exit 2; }

# vals <file> <first|last>: print "metric<TAB>value" for each table row, from the first or the last value column.
# A trailing "verdict" column (this script's own compare output) is not a value column.
vals() {
  awk -F'|' -v which="$2" '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    NF >= 4 {
      if (trim($2) == "Metric") off = (trim($(NF - 1)) == "verdict") ? 1 : 0
      k = trim($2); v = trim(which == "first" ? $3 : $(NF - 1 - off))
      if (k != "") print k "\t" v
    }' "$1"
}

# vcount <file>: number of value columns in the table.
vcount() {
  awk -F'|' '
    function trim(s) { gsub(/^[ \t]+|[ \t]+$/, "", s); return s }
    NF >= 4 { n = NF - 3; if (trim($2) == "Metric" && trim($(NF - 1)) == "verdict") n-- }
    END { print n + 0 }' "$1"
}

# row_of <file> <first|last> <metric>: one metric's value from the first or the last value column.
row_of() { vals "$1" "$2" | awk -F'\t' -v k="$3" '$1 == k { print $2; exit }'; }

# commits_ok <before-file> <after-file>: tie the two tables to commits; print a line, return 2 when they are not a before and an after.
commits_ok() {
  local bh ah bt at repo=${QB_REPO:-.} inrepo=0
  git -C "$repo" rev-parse --is-inside-work-tree >/dev/null 2>&1 && inrepo=1
  bh=$(row_of "$1" first "git head"); ah=$(row_of "$2" last "git head")
  bt=$(row_of "$1" first "git tree"); at=$(row_of "$2" last "git tree")
  if ! printf '%s' "$bh" | grep -Eqx '[0-9a-f]{40}|no git' || ! printf '%s' "$ah" | grep -Eqx '[0-9a-f]{40}|no git'; then
    echo "--compare: a table has no git head row; take both runs with this script's --full mode" >&2; return 2
  fi
  if [ "$bh" = "no git" ] || [ "$ah" = "no git" ]; then
    if [ "$inrepo" -eq 1 ]; then echo "--compare: a table says no git but $repo is a git repository; retake the baseline with this script inside the repository" >&2; return 2; fi
    echo "commits: no git, the tie to a commit is not checked"; return 0
  fi
  echo "commits: before ${bh:0:9} ($bt), after ${ah:0:9} ($at)"
  if [ "$inrepo" -eq 0 ]; then echo "--compare: the tables carry commit hashes but $repo is not a git repository; run from the repository or set QB_REPO" >&2; return 2; fi
  if ! git -C "$repo" cat-file -e "$bh^{commit}" 2>/dev/null || ! git -C "$repo" cat-file -e "$ah^{commit}" 2>/dev/null; then
    echo "--compare: a commit named in a table is not in $repo, so the tie cannot be checked" >&2; return 2
  fi
  if [ "$bh" = "$ah" ]; then
    if [ "$bt" = clean ] && [ "$at" = clean ]; then
      echo "--compare: both runs are at one commit with a clean tree, so the before run was not taken before the change" >&2; return 2
    fi
  else
    git -C "$repo" merge-base --is-ancestor "$bh" "$ah" || { echo "--compare: the before commit is not an ancestor of the after commit" >&2; return 2; }
  fi
  return 0
}

# compare_main <before-file> [<after-file>]: print a verdict table; exit 1 when a number got worse or is no longer measured, 2 on a table it cannot trust.
compare_main() {
  local bf=$1 af=${2:-$1} f
  for f in "$bf" "$af"; do [ -f "$f" ] || { echo "--compare: cannot read $f" >&2; exit 2; }; done
  if [ $# -eq 1 ] && [ "$(vcount "$bf")" -lt 2 ]; then
    echo "--compare: $bf has one value column; pass a second file or a file with before and after columns" >&2; exit 2
  fi
  if ! { [ "$(row_of "$bf" first mode)" = full ] && [ "$(row_of "$af" last mode)" = full ]; }; then
    echo "--compare: both tables must come from --full runs (mode row full); a --static table measures no lint, type, test or coverage number" >&2; exit 2
  fi
  commits_ok "$bf" "$af" || exit 2
  { vals "$bf" first; echo "---"; vals "$af" last; } | awk -F'\t' '
    function has(v) { return v ~ /^[0-9]+(\.[0-9]+)?( |%|$)/ }
    function num(v) { match(v, /^[0-9]+(\.[0-9]+)?/); return substr(v, RSTART, RLENGTH) + 0 }
    function na(v) { return v ~ /^n\/a( |$)/ }
    function absent(v) { return v ~ /^n\/a \((no pnpm|dependencies not installed: no node_modules|no eslint\.config\.\*|no tsconfig\.json|no vitest or jest in package\.json|ruff not installed|no configured type checker on PATH or in \.venv|no python|pytest not installed|pytest-cov not installed|no vitest coverage provider installed|no src, app or lib directory|no pnpm or npx|no package\.json, pyproject\.toml or requirements file)\)$/ }
    function total(v) { return match(v, / of [0-9]+$/) ? substr(v, RSTART + 4) + 0 : -1 }
    function key(k) { return k ~ /^complexity over/ ? "complexity" : k }
    $0 == "---" { seen = 1; next }
    !seen { if (key($1) in b) { printf "--compare: the before table has more than one %s row\n", key($1) > "/dev/stderr"; err = 2; exit 2 } b[key($1)] = $2; next }
    { if (key($1) in a) { printf "--compare: the after table has more than one %s row\n", key($1) > "/dev/stderr"; err = 2; exit 2 } a[key($1)] = $2 }
    END {
      if (err) exit err
      n = split("lint findings:-1;type errors:-1;tests failed:-1;complexity:-1;duplication:-1;suppression lines matching (code files):-1;coverage, lint and Sonar exclusions:-1;line coverage:1;coverage thresholds configured:1", spec, ";")
      for (i = 1; i <= n; i++) {
        split(spec[i], p, ":"); m = p[1]
        if (!(m in b) || !(m in a)) { printf "--compare: the table has no %s row\n", m > "/dev/stderr"; exit 2 }
        if (!has(b[m]) && !na(b[m])) { printf "--compare: malformed %s value before: %s\n", m, b[m] > "/dev/stderr"; exit 2 }
        if (!has(a[m]) && !na(a[m])) { printf "--compare: malformed %s value after: %s\n", m, a[m] > "/dev/stderr"; exit 2 }
        if (na(b[m]) && !absent(b[m])) { printf "--compare: %s was not measured before for a reason other than an absent tool: %s\n", m, b[m] > "/dev/stderr"; exit 2 }
      }
      for (w = 1; w <= 2; w++) {
        t = (w == 1) ? "before" : "after"; gv = (w == 1) ? b["gate config files"] : a["gate config files"]
        if (gv == "") { printf "--compare: the %s table has no gate configuration section; retake the baseline with this version of the script\n", t > "/dev/stderr"; exit 2 }
        if (!has(gv)) { printf "--compare: gate configuration files were not hashed in the %s table (%s); install shasum or sha256sum and retake the baseline\n", t, gv > "/dev/stderr"; exit 2 }
      }
      gn = 0
      for (k in b) if (index(k, "gate config: ") == 1 && b[k] != "-") seen_g[k] = 1
      for (k in a) if (index(k, "gate config: ") == 1 && a[k] != "-") seen_g[k] = 1
      for (k in seen_g) { j = ++gn; while (j > 1 && gl[j - 1] > k) { gl[j] = gl[j - 1]; j-- } gl[j] = k }
      # Ruff rules that only the after run enables: their findings are no regression. Both tables need the enabled-rules row, else every finding counts.
      newn = 0; newl = ""
      if (b["lint rules enabled"] != "" && a["lint rules enabled"] != "" && has(a["lint findings"])) {
        k = split(b["lint rules enabled"], x, " "); for (i = 1; i <= k; i++) old[x[i]] = 1
        k = split(b["lint findings by rule"], x, " "); for (i = 1; i <= k; i++) { split(x[i], y, ":"); old[y[1]] = 1 }
        k = split(a["lint rules enabled"], x, " "); for (i = 1; i <= k; i++) cur[x[i]] = 1
        k = split(a["lint findings by rule"], x, " ")
        for (i = 1; i <= k; i++) { split(x[i], y, ":"); if ((y[1] in cur) && !(y[1] in old)) { newn += y[2]; newl = newl " " x[i] } }
        if (newn > num(a["lint findings"])) newn = 0
      }
      print "| Metric | before | after | verdict |"; print "|---|---|---|---|"
      cmp = 0; bad = 0
      for (i = 1; i <= n; i++) {
        split(spec[i], p, ":"); m = p[1]; dir = p[2]; bv = b[m]; av = a[m]
        if (na(bv)) v = has(av) ? "newly measured (" av ")" : "skipped (tool absent before and after)"
        else if (na(av)) { v = "WORSE (not measured after)"; bad++; cmp++ }
        else {
          skipn = (m == "lint findings") ? newn : 0
          cmp++; d = (num(av) - skipn - num(bv)) * dir
          if (d < 0) { v = "WORSE"; bad++ } else if (d > 0) v = "improved"; else v = "same"
          if (skipn > 0) v = v " (" skipn " from rules not enabled before, not counted)"
          if (m ~ /^suppression/ && d < 0) supbad = 1
          if (m == "tests failed" && total(bv) >= 0 && total(av) >= 0 && total(av) < total(bv)) {
            v = "WORSE (test total fell " total(bv) " to " total(av) "; a deliberate, confirmed consolidation is recorded by the user retaking the baseline, not by the agent)"; if (d >= 0) bad++
          }
        }
        printf "| %s | %s | %s | %s |\n", m, bv, av, v
      }
      split("mode;git head;git tree", extra, ";")
      for (i = 1; i <= 3; i++) printf "| %s | %s | %s | - |\n", extra[i], b[extra[i]], a[extra[i]]
      printf "| gate config files | %s | %s | - |\n", b["gate config files"], a["gate config files"]
      gc = 0
      for (i = 1; i <= gn; i++) {
        k = gl[i]; bv = (k in b && b[k] != "-") ? b[k] : "-"; av = (k in a && a[k] != "-") ? a[k] : "-"
        st = (bv == "-") ? "added" : (av == "-") ? "removed" : (bv == av) ? "same" : "changed"
        printf "| %s | %s | %s | %s |\n", k, bv, av, st
        if (st != "same") { gc++; gstate[gc] = st; gpath[gc] = substr(k, 14) }
      }
      if (gc > 0) { printf "\nGate configuration changed (%d):\n", gc; for (i = 1; i <= gc; i++) printf "  %s: %s\n", gstate[i], gpath[i] }
      if (newn > 0) printf "\nLint findings of rules not enabled in the before run (rule:count), listed and not counted as worse:%s\n", newl
      if (supbad) print "\nSuppressions rose: a user-approved suppression is recorded by the user retaking the baseline with the reason; the agent never retakes it."
      if (cmp == 0) { print "\nNothing comparable: the before table has no measured number."; exit 1 }
      if (bad > 0) { printf "\nFAIL: %d metric(s) got worse.\n", bad; exit 1 }
      if (gc > 0) { printf "\nREVIEW: %d gate configuration file(s) changed; show this list to the user before reporting the migration as done.\n", gc; exit 3 }
      print "\nOK: no measured number got worse."
    }'
}

if [ "${1:-}" = --compare ]; then
  shift
  { [ $# -ge 1 ] && [ $# -le 2 ]; } || usage
  compare_main "$@"
  exit $?
fi

LABEL=before
MODE=static
PROJECT=
KEEP=
while [ $# -gt 0 ]; do
  case "$1" in
    --label) [ $# -ge 2 ] || usage; LABEL=$2; shift 2 ;;
    --static) MODE=static; shift ;;
    --full) MODE=full; shift ;;
    --keep-coverage) [ $# -ge 2 ] || usage; KEEP=$2; shift 2 ;;
    -*) usage ;;
    *) [ -z "$PROJECT" ] || usage; PROJECT=$1; shift ;;
  esac
done
if [ -z "$PROJECT" ] || [ ! -d "$PROJECT" ]; then usage; fi
case "$LABEL" in before|after) ;; *) usage ;; esac
P=$(cd "$PROJECT" && pwd -P) || usage
if [ -n "$KEEP" ]; then
  [ "$MODE" = full ] || usage
  KEEPPARENT=$(cd "$(dirname "$KEEP")" 2>/dev/null && pwd -P) || usage
  KEEP="$KEEPPARENT/$(basename "$KEEP")"
  # Refuse a target that resolves to the project or inside it. Resolved paths cover symlinks; -ef covers a
  # case-variant spelling of the project path on a case-insensitive filesystem.
  inside_project() {
    local d=$1
    while :; do
      [ "$d" = "$P" ] && return 0
      [ -e "$d" ] && [ "$d" -ef "$P" ] && return 0
      [ "$d" = / ] && return 1
      d=$(dirname "$d")
    done
  }
  if [ -L "$KEEP" ] || [ -e "$KEEP" ] && [ ! -d "$KEEP" ]; then echo "--keep-coverage: $KEEP must be a directory" >&2; exit 2; fi
  if [ -d "$KEEP" ]; then
    KEEP=$(cd "$KEEP" && pwd -P)
    if inside_project "$KEEP"; then echo "--keep-coverage must name a directory outside the project" >&2; exit 2; fi
  elif inside_project "$KEEPPARENT"; then echo "--keep-coverage must name a directory outside the project" >&2; exit 2
  fi
fi

# Read-only git: no optional lock files, no fsmonitor daemon.
g() { GIT_OPTIONAL_LOCKS=0 git -c core.fsmonitor=false "$@"; }

S=$(mktemp -d "${TMPDIR:-/tmp}/qbaseline.XXXXXX") || { echo "cannot create a scratch directory" >&2; exit 2; }
# `limited` starts each background job in its own process group (set -m), so a signal reaches the tool's children too.
CHILD=; WATCH=
cleanup() {
  local p
  if [ -n "$CHILD$WATCH" ]; then
    for p in $CHILD $WATCH; do kill -TERM -- "-$p" 2>/dev/null; done
    sleep 1
    for p in $CHILD $WATCH; do kill -KILL -- "-$p" 2>/dev/null; done
  fi
  case "${S:-}" in
    */qbaseline.*) if [ -d "$S" ]; then rm -rf "$S"; fi ;;
  esac
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

have() { command -v "$1" >/dev/null 2>&1; }
ROWS=
row() { ROWS="${ROWS}| $1 | $2 |
"; }

# limited <out-file> <cmd...>: run in the project dir, stdin closed, stdout to the file and stderr to <file>.err,
# killed after RUN_LIMIT seconds. Sets RC; 124 means timeout.
limited() {
  local out=$1; shift
  set -m
  # The braces hide bash's harmless "setpgid: Operation not permitted" race notice (the child sets its own group).
  # pnpm 12 runs an install before `pnpm exec`/`run` (verifyDepsBeforeRun): it would write pnpm-lock.yaml and rewrite node_modules in the project. This script must leave the tree as it found it, so that install is off.
  { ( cd "$P" && exec env pnpm_config_verify_deps_before_run=false "$@" ) </dev/null >"$out" 2>"$out.err" & CHILD=$!; } 2>/dev/null
  { ( sleep "$RUN_LIMIT"; : >"$out.timeout"; kill -TERM -- "-$CHILD"; sleep 2; kill -KILL -- "-$CHILD" ) >/dev/null 2>&1 & WATCH=$!; } 2>/dev/null
  set +m
  { wait "$CHILD"; RC=$?; } 2>/dev/null
  kill -KILL -- "-$WATCH" 2>/dev/null; wait "$WATCH" 2>/dev/null
  kill -KILL -- "-$CHILD" 2>/dev/null
  CHILD=; WATCH=
  if [ -f "$out.timeout" ]; then RC=124; fi
  return 0
}

# jval <kind> <file> [<exempt-file> <root>]: print a number from a JSON or XML report, empty when unreadable.
# With an exempt file (one project-relative path per line) the eslint, list and cobertura kinds leave those files out; a path that cannot be made relative to the root stays counted.
jval() {
  [ -f "$2" ] || return 0
  if have python3; then
    python3 - "$1" "$2" "${3:-}" "${4:-}" <<'PY' 2>/dev/null
import json, os, re, sys
k, f = sys.argv[1], sys.argv[2]
ex = set(x for x in open(sys.argv[3]).read().split("\n") if x) if sys.argv[3] else set()
root = sys.argv[4]
def skip(p):
    p = os.path.normpath(p)
    if os.path.isabs(p):
        if not root or not p.startswith(root.rstrip("/") + "/"):
            return False
        p = p[len(root.rstrip("/")) + 1:]
    # The refresh's own pristine copies under .claude/.harness-base/ are never project code, whatever the seeded list says.
    if p.startswith(".claude/.harness-base/"):
        return True
    return p in ex
def cover(txt):
    srcs = re.findall(r"<source>([^<]*)</source>", txt)
    drop = tot = hit = 0
    for c in re.split(r"<class\s", txt)[1:]:
        m = re.match(r'[^>]*filename="([^"]*)"', c)
        c = c.split("</class>")[0]
        name = m.group(1) if m else ""
        cand = [os.path.join(s, name) for s in srcs] if srcs else [name]
        if ex and any(skip(x) for x in cand):
            drop += 1
            continue
        seen = {}
        for ln in re.finditer(r'<line\s[^>]*?number="(\d+)"[^>]*?hits="(\d+)"', c):
            seen[ln.group(1)] = max(seen.get(ln.group(1), 0), int(ln.group(2)))
        tot += len(seen)
        hit += sum(1 for h in seen.values() if h > 0)
    return drop, tot, hit
try:
    if k == "eslint":
        print(sum(len(x["messages"]) for x in json.load(open(f)) if not skip(x["filePath"])))
    elif k == "eslint-nocx":
        print(sum(1 for x in json.load(open(f)) if not skip(x["filePath"]) for m in x["messages"] if m.get("ruleId") != "sonarjs/cognitive-complexity"))
    elif k == "sonar":
        print(sum(1 for x in json.load(open(f)) for m in x["messages"] if m.get("ruleId") == "sonarjs/cognitive-complexity"))
    elif k == "list":
        print(sum(1 for x in json.load(open(f)) if not skip(x.get("filename", ""))))
    elif k == "codes":
        n = {}
        for x in json.load(open(f)):
            if not skip(x.get("filename", "")) and re.match(r"[A-Z]+[0-9]+$", x.get("code") or ""):
                n[x["code"]] = n.get(x["code"], 0) + 1
        print(" ".join("%s:%d" % (c, n[c]) for c in sorted(n)) or "none")
    elif k == "eslint-codes":
        n = {}
        for x in json.load(open(f)):
            if not skip(x["filePath"]):
                for m in x["messages"]:
                    if m.get("ruleId"):
                        n[m["ruleId"]] = n.get(m["ruleId"], 0) + 1
        print(" ".join("%s:%d" % (c, n[c]) for c in sorted(n)) or "none")
    elif k == "jscpd":
        print(json.load(open(f))["statistics"]["total"]["percentage"])
    elif k == "vitest":
        d = json.load(open(f)); print(d["numFailedTests"], d["numTotalTests"])
    elif k == "pyright":
        d = json.load(open(f))
        g = d.get("generalDiagnostics")
        print(sum(1 for x in g if x.get("severity") == "error" and not skip(x.get("file", ""))) if g is not None else d["summary"]["errorCount"])
    elif k == "cobertura":
        txt = open(f).read()
        drop, tot, hit = cover(txt)
        if tot:
            print(round(hit * 100.0 / tot, 2))
        else:
            m = re.search(r'<coverage[^>]*line-rate="([0-9.]+)"', txt[:4000]); print(round(float(m.group(1)) * 100, 2))
    elif k == "junit":
        t = re.search(r"<testsuite\s[^>]*>", open(f).read()).group(0)
        a = lambda n: int(re.search(n + r'="(\d+)"', t).group(1))
        print(a("failures") + a("errors"), a("tests"))
except Exception:
    pass
PY
  elif have node; then
    node - "$1" "$2" "${3:-}" "${4:-}" <<'JS' 2>/dev/null
const fs = require("fs");
const path = require("path");
const [k, f, exf, root] = process.argv.slice(2);
const ex = new Set(exf ? fs.readFileSync(exf, "utf8").split("\n").filter(Boolean) : []);
const skip = (p0) => {
  if (ex.size === 0) return false;
  let p = path.normalize(p0);
  if (path.isAbsolute(p)) {
    const r = root.replace(/\/+$/, "") + "/";
    if (!root || !p.startsWith(r)) return false;
    p = p.slice(r.length);
  }
  return ex.has(p);
};
const cover = (txt) => {
  const srcs = [...txt.matchAll(/<source>([^<]*)<\/source>/g)].map((m) => m[1]);
  let drop = 0, tot = 0, hit = 0;
  for (let c of txt.split(/<class\s/).slice(1)) {
    const m = c.match(/^[^>]*filename="([^"]*)"/);
    c = c.split("</class>")[0];
    const name = m ? m[1] : "";
    if ((srcs.length ? srcs.map((s) => path.join(s, name)) : [name]).some(skip)) { drop++; continue; }
    const seen = new Map();
    for (const l of c.matchAll(/<line\s[^>]*?number="(\d+)"[^>]*?hits="(\d+)"/g)) seen.set(l[1], Math.max(seen.get(l[1]) || 0, parseInt(l[2], 10)));
    tot += seen.size;
    for (const h of seen.values()) if (h > 0) hit++;
  }
  return [drop, tot, hit];
};
try {
  const txt = fs.readFileSync(f, "utf8");
  const j = () => JSON.parse(txt);
  if (k === "eslint") console.log(j().reduce((n, x) => n + (skip(x.filePath) ? 0 : x.messages.length), 0));
  else if (k === "eslint-nocx") console.log(j().reduce((n, x) => n + (skip(x.filePath) ? 0 : x.messages.filter((m) => m.ruleId !== "sonarjs/cognitive-complexity").length), 0));
  else if (k === "sonar") console.log(j().reduce((n, x) => n + x.messages.filter((m) => m.ruleId === "sonarjs/cognitive-complexity").length, 0));
  else if (k === "list") console.log(j().filter((x) => !skip(x.filename || "")).length);
  else if (k === "codes") {
    const n = {};
    for (const x of j()) if (!skip(x.filename || "") && /^[A-Z]+[0-9]+$/.test(x.code || "")) n[x.code] = (n[x.code] || 0) + 1;
    console.log(Object.keys(n).sort().map((c) => c + ":" + n[c]).join(" ") || "none");
  }
  else if (k === "eslint-codes") {
    const n = {};
    for (const x of j()) if (!skip(x.filePath)) for (const m of x.messages) if (m.ruleId) n[m.ruleId] = (n[m.ruleId] || 0) + 1;
    console.log(Object.keys(n).sort().map((c) => c + ":" + n[c]).join(" ") || "none");
  }
  else if (k === "jscpd") console.log(j().statistics.total.percentage);
  else if (k === "vitest") console.log(j().numFailedTests, j().numTotalTests);
  else if (k === "pyright") { const d = j(); const g = d.generalDiagnostics; console.log(g ? g.filter((x) => x.severity === "error" && !skip(x.file || "")).length : d.summary.errorCount); }
  else if (k === "cobertura") {
    const [drop, tot, hit] = cover(txt);
    if (tot) console.log(Math.round((hit * 10000) / tot) / 100);
    else console.log(Math.round(parseFloat(txt.slice(0, 4000).match(/<coverage[^>]*line-rate="([0-9.]+)"/)[1]) * 10000) / 100);
  }
  else if (k === "junit") {
    const t = txt.match(/<testsuite\s[^>]*>/)[0];
    const a = (n) => parseInt(t.match(new RegExp(n + '="(\\d+)"'))[1], 10);
    console.log(a("failures") + a("errors"), a("tests"));
  }
} catch (e) { /* unreadable report: print nothing */ }
JS
  fi
}

# Tracked and untracked-but-not-ignored files that still exist, NUL separated.
# Falls back to find when the project is not a git repository.
list_files_raw() {
  if is_git; then
    ( cd "$P" && g ls-files -z --cached --others --exclude-standard )
  else
    ( cd "$P" && find . \( -name node_modules -o -name .venv -o -name dist -o -name .next -o -name .git \) -prune -o -type f -print0 )
  fi
}

# list_files: the file list taken once at start ($S/files.raw, so a listing failure exits 2 in the main shell) without the plugin's own seeded files, so every count covers project code only.
# A file name with a newline is never exempt: the newline-joined set cannot tell it from two entries.
list_files() {
  local f
  while IFS= read -r -d '' f; do
    case "$f" in
      *"$NL"*) ;;
      *) case "$EXEMPT_NL" in *"$NL${f#./}$NL"*) continue ;; esac ;;
    esac
    printf '%s\0' "$f"
  done <"$S/files.raw"
}

# hash_of <file>: the sha256 of a file, empty output and status 1 when it cannot be hashed.
hash_of() {
  local h
  if have shasum; then h=$(shasum -a 256 -- "$1") || return 1; elif have sha256sum; then h=$(sha256sum -- "$1") || return 1; else return 1; fi
  printf '%s\n' "${h%% *}"
}

# compute_exempt: sets EXEMPT_NL and writes $S/exempt.txt, the paths of the plugin's seeded files that still match their recorded hash.
# A listed file counts only when its sha256 also equals the plugin's own shipped copy, so code an agent writes to a shipped path is never exempt.
# A project seeded by an older plugin version, whose file differs from this plugin's copy, is not exempt and is counted: the fail-closed result.
# The set is the project's hash-verified list (seeded-files.sh list and mirror) intersected with the paths the plugin itself ships, read from the plugin's template.manifest.
# A path the plugin does not ship is never exempt, whatever the project's manifest says. The plugin's own seeded-files.sh is used, not the project's copy.
# A copy under .claude/.harness-base/ counts only when the same path is a listed seeded file and the copy still matches the recorded hash. Any failure exits 2.
compute_exempt() {
  local seeder=$QB_GEN/../../scaffold/shared/template/scripts/seeded-files.sh
  local manifest=$QB_GEN/../../scaffold/shared/template.manifest
  local list m p mp links rc ph sh sp sf srcs k
  EXEMPT_NL=$NL
  : >"$S/exempt.txt"
  [ -f "$seeder" ] || { echo "quality-baseline: cannot find the plugin's seeded-files.sh at $seeder" >&2; exit 2; }
  [ -f "$manifest" ] || { echo "quality-baseline: cannot find the plugin's template.manifest at $manifest" >&2; exit 2; }
  awk '/^#/ || NF == 0 { next } { p = $1; sub(/^[^\/]*\//, "", p); if ($1 ~ /^template-ci\//) sub(/^[^\/]*\//, "", p); sub(/\.tmpl$/, "", p); print p }' "$manifest" >"$S/shipped.txt" \
    || { echo "quality-baseline: cannot read the plugin's template.manifest" >&2; exit 2; }
  [ -s "$S/shipped.txt" ] || { echo "quality-baseline: the plugin's template.manifest lists no files" >&2; exit 2; }
  list=$(bash "$seeder" list "$P") || { echo "quality-baseline: seeded-files.sh could not read the seeded set of $P (message above)" >&2; exit 2; }
  mp="$P/.claude"
  if [ -d "$mp/.harness-base" ] && [ ! -L "$mp/.harness-base" ]; then
    links=$(find "$mp/.harness-base" -type l) || { echo "quality-baseline: cannot scan $mp/.harness-base for links" >&2; exit 2; }
    if [ -z "$links" ]; then
      m=$(bash "$seeder" mirror "$P") || { echo "quality-baseline: seeded-files.sh could not read the mirror set (message above)" >&2; exit 2; }
      while IFS= read -r p; do
        if [ -n "$p" ]; then list="$list$NL$p"; fi
      done <<MIRROR_LIST
$m
MIRROR_LIST
    fi
  fi
  printf '%s\n' "$list" >"$S/verified.txt"
  awk 'FILENAME == ARGV[1] { s[$0] = 1; next } { k = $0; sub(/^\.claude\/\.harness-base\//, "", k); if ($0 != "" && (k in s)) print }' "$S/shipped.txt" "$S/verified.txt" >"$S/inshipped.txt"
  rc=$?
  [ "$rc" -eq 0 ] || { echo "quality-baseline: cannot intersect the seeded set with the plugin's files" >&2; exit 2; }
  : >"$S/exempt.txt"
  # Content check against the plugin's own copy: the recorded hash lives in the project, so it proves nothing alone. A source that carries placeholders exempts nothing.
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    ph=$(hash_of "$P/$p") || { echo "quality-baseline: cannot hash $p" >&2; exit 2; }
    k=${p#.claude/.harness-base/}
    srcs=$(awk -v k="$k" '/^#/ || NF == 0 { next } $3 != "-" { next } { d = $1; sub(/^[^\/]*\//, "", d); if ($1 ~ /^template-ci\//) sub(/^[^\/]*\//, "", d); sub(/\.tmpl$/, "", d); if (d == k) print $1 }' "$manifest") \
      || { echo "quality-baseline: cannot read the plugin's template.manifest" >&2; exit 2; }
    while IFS= read -r sp; do
      [ -n "$sp" ] || continue
      sf=$QB_GEN/../../scaffold/shared/$sp
      [ -f "$sf" ] || { echo "quality-baseline: the plugin's shipped file $sp cannot be read" >&2; exit 2; }
      sh=$(hash_of "$sf") || { echo "quality-baseline: cannot hash the plugin's shipped file $sp" >&2; exit 2; }
      if [ "$sh" = "$ph" ]; then printf '%s\n' "$p" >>"$S/exempt.txt"; break; fi
    done <<SHIPPED_SRCS
$srcs
SHIPPED_SRCS
  done <"$S/inshipped.txt"
  EXEMPT_NL="$NL$(cat "$S/exempt.txt")$NL"
}

is_git() { ( cd "$P" && g rev-parse --is-inside-work-tree ) >/dev/null 2>&1; }

# Everything a run could have written to the project: git status, a hash of the working diff, and any file
# newer than a stamp (this also catches caches in ignored directories and non-git projects).
status_snapshot() {
  if is_git; then
    ( cd "$P" && g status --porcelain -z --untracked-files=all ) | tr '\0' '\n'
    ( cd "$P" && g diff --no-ext-diff --no-textconv HEAD 2>/dev/null | cksum )
  fi
}
newer_files() { find "$P" -type f -newer "$S/stamp" -not -path '*/.git/*' -not -path "$S/*" 2>/dev/null; }

# code_files: the code files of list_files (no config, no env file, no key, no registry credential), NUL separated.
code_files() {
  local f
  while IFS= read -r -d '' f; do
    printf '%s' "$f" | grep -Eq "$CODERE" || continue
    printf '%s' "$f" | grep -Eq "$SKIPRE" && continue
    printf '%s\0' "$f"
  done < <(list_files)
}

# copy_tree <dest>: scratch copy of the working tree's code files, including uncommitted and untracked ones.
# Configs, .npmrc, .env*, keys and other secrets are never copied.
copy_tree() {
  mkdir -p "$1" || return 1
  code_files | ( cd "$P" && tar --null -T - -cf - 2>/dev/null ) | tar -x -C "$1"
}

STACK=unknown
if [ -f "$P/package.json" ]; then STACK=typescript
elif [ -f "$P/pyproject.toml" ] || ls "$P"/requirements*.txt >/dev/null 2>&1; then STACK=python
fi

SRC=
for d in src app lib; do [ -d "$P/$d" ] && { SRC=$d; break; }; done
[ -n "$SRC" ] || SRC=.

compute_exempt
list_files_raw >"$S/files.raw" || { echo "quality-baseline: cannot list the project files" >&2; exit 2; }
BEFORE=$(status_snapshot)
# The commit and tree state the table was taken at; --compare ties a before and an after run to them.
GITHEAD="no git"; GITTREE="no git"
if is_git; then
  h=$( cd "$P" && g rev-parse HEAD 2>/dev/null ) && [ -n "$h" ] && GITHEAD=$h
  if [ "$GITHEAD" != "no git" ]; then
    if [ -n "$( cd "$P" && g status --porcelain --untracked-files=all 2>/dev/null )" ]; then GITTREE=dirty; else GITTREE=clean; fi
  fi
fi
: >"$S/stamp"

NA_NOSTACK="n/a (no package.json, pyproject.toml or requirements file)"
RULES='' BY_RULE='' LINT_NOCX='' LINT=$NA_NOSTACK TYPES=$NA_NOSTACK TESTS=$NA_NOSTACK TESTRC=$NA_NOSTACK SECS=$NA_NOSTACK COV=$NA_NOSTACK CPLX=$NA_NOSTACK DUP=$NA_NOSTACK
TOOLS=

# ---------------------------------------------------------------- TypeScript
# vitest_provider: true when a coverage provider may be present up to the repository root, else sets NOPROVIDER=1.
vitest_provider() {
  NOPROVIDER=0
  local d=$P f
  while :; do
    for f in "$d"/node_modules/@vitest/coverage-*; do
      if [ -e "$f" ] || [ -L "$f" ]; then return 0; fi
    done
    if [ -e "$d/.git" ]; then break; fi
    if [ "$d" = "/" ] || [ -z "$d" ]; then break; fi
    d=${d%/*}
    [ -n "$d" ] || d=/
  done
  for f in "$P"/vitest.config.* "$P"/vitest.workspace.* "$P"/vite.config.* "$P"/package.json; do
    if [ -f "$f" ] && grep -Eq 'provider[[:space:]]*[:=]|coverage\.provider|customProviderModule' "$f" 2> /dev/null; then return 0; fi
  done
  NOPROVIDER=1
  return 1
}
# count_unexempt <log> <tsc|mypy>: count the error lines of the log that do not name a seeded file.
# tsc: every line with `error TS<n>` counts; the path is the text before `(line,col): `. A line with no such path, or with a second `error TS` after the first, is counted.
# mypy: every line with `: error:` counts; the path is the text before it, minus a trailing :line and :col. A line with no path, or with a second `: error` after the first, is counted.
count_unexempt() {
  awk -v kind="$2" -v root="$P/" 'FILENAME == ARGV[1] { s[$0] = 1; next }
    {
      if (kind == "tsc") {
        if (!match($0, /error TS[0-9]+/)) next
        head = substr($0, 1, RSTART - 1); rest = substr($0, RSTART + RLENGTH)
        if (!sub(/\([0-9]+,[0-9]+\): $/, "", head)) { n++; next }
        if (rest ~ /error TS[0-9]/) { n++; next }
      } else {
        i = index($0, ": error:")
        if (i == 0) next
        head = substr($0, 1, i - 1); rest = substr($0, i + 8)
        sub(/(:[0-9]+)?(:[0-9]+)?$/, "", head)
        if (head == "" || index(rest, ": error") > 0) { n++; next }
      }
      sub(/^\.\//, "", head); if (index(head, root) == 1) head = substr(head, length(root) + 1)
      if (!(head in s)) n++
    }
    END { print n + 0 }' "$S/exempt.txt" "$1"
}
# Reads the eslint arguments the project's check script hands to the gate wrapper (never runs the script): one per line, none when the project has no such call.
GATE_ESLINT_ARGS_PY='
import json, shlex, sys
try:
    sc = json.load(open(sys.argv[1])).get("scripts", {})
    for cmd in (sc.get("check", ""), sc.get("lint", "")):
        key = "gate-baselined.sh lint -- eslint"
        i = cmd.find(key)
        if i < 0:
            continue
        seg = cmd[i + len(key):]
        for sep in ("&&", "||", ";"):
            seg = seg.split(sep)[0]
        args = [a for a in shlex.split(seg) if not a.startswith("-") and "$" not in a and "`" not in a and not a.startswith("/") and ".." not in a]
        if args:
            print("\n".join(args))
        break
except Exception:
    pass
'
measure_typescript() {
  local nm="n/a (no pnpm)"
  have pnpm || { LINT=$nm; TYPES=$nm; TESTS=$nm; TESTRC=$nm; SECS=$nm; COV=$nm; return; }
  nm="n/a (dependencies not installed: no node_modules)"
  [ -d "$P/node_modules" ] || { LINT=$nm; TYPES=$nm; TESTS=$nm; TESTRC=$nm; SECS=$nm; COV=$nm; return; }

  # Lint: the tool is called directly, never through a project script.
  if ls "$P"/eslint.config.* >/dev/null 2>&1; then
    # The scope the gate wrapper lints (`gate-baselined.sh lint -- eslint <args>` in the project's check script), so the baseline holds the same findings; `.` when the project has none.
    local eargs=(.) ea
    if have python3 && [ -f "$P/package.json" ]; then
      ea=$(python3 -c "$GATE_ESLINT_ARGS_PY" "$P/package.json" 2>/dev/null)
      if [ -n "$ea" ]; then eargs=(); while IFS= read -r a; do eargs+=("$a"); done <<<"$ea"; fi
    fi
    limited "$S/eslint.log" pnpm exec eslint "${eargs[@]}" -f json -o "$S/eslint.json"
    local n; n=$(jval eslint "$S/eslint.json" "$S/exempt.txt" "$P")
    if [ -n "$n" ]; then LINT=$n; LINT_NOCX=$(jval eslint-nocx "$S/eslint.json" "$S/exempt.txt" "$P"); eslint_rules; else LINT="n/a (failed: eslint failed, exit $RC)"; fi
  else LINT="n/a (no eslint.config.*)"; fi

  # Types: tsc has no machine-readable output; count its own `error TS` lines from the captured file.
  if [ -f "$P/tsconfig.json" ]; then
    # Never write build info into the project: composite needs incremental, so point its file into scratch.
    # --showConfig resolves extends and JSON comments.
    local tscflags=(--noEmit --incremental false)
    limited "$S/tsconfig.shown" pnpm exec tsc --showConfig
    grep -Eq '"composite"[[:space:]]*:[[:space:]]*true' "$S/tsconfig.shown" && tscflags=(--noEmit --tsBuildInfoFile "$S/tsbuildinfo")
    limited "$S/tsc.log" pnpm exec tsc "${tscflags[@]}"
    if [ "$RC" -eq 124 ]; then TYPES="n/a (failed: timeout)"
    elif [ "$RC" -eq 0 ]; then TYPES=0
    elif grep -q 'error TS' "$S/tsc.log"; then TYPES=$(count_unexempt "$S/tsc.log" tsc)
    else TYPES="n/a (failed: tsc failed, exit $RC)"; fi
  else TYPES="n/a (no tsconfig.json)"; fi

  # Tests and coverage in one run.
  local t0 t1
  t0=$(date +%s)
  if grep -q '"vitest"' "$P/package.json"; then
    local covflags=(--coverage --coverage.reporter=cobertura --coverage.reportsDirectory="$S/cov")
    if ! vitest_provider; then covflags=(); fi
    limited "$S/test.log" pnpm exec vitest run --cache=false ${covflags[@]+"${covflags[@]}"} --reporter=json --outputFile="$S/vitest.json"
    t1=$(date +%s)
    local r; r=$(jval vitest "$S/vitest.json")
    if [ -n "$r" ]; then TESTS="${r% *} failed of ${r#* }"; else TESTS="n/a (failed: no test report, exit $RC)"; fi
  elif grep -q '"jest"' "$P/package.json"; then
    limited "$S/test.log" pnpm exec jest --coverage --coverageReporters=cobertura --coverageDirectory="$S/cov" --json --outputFile="$S/jest.json"
    t1=$(date +%s)
    local jt
    jt=$(jval vitest "$S/jest.json")   # jest --json uses the same numFailedTests / numTotalTests keys
    if [ -n "$jt" ]; then TESTS="${jt% *} failed of ${jt#* }"; else TESTS="n/a (failed: no test report, exit $RC)"; fi
  else
    TESTS="n/a (no vitest or jest in package.json)"; TESTRC=$TESTS; SECS=$TESTS; COV=$TESTS; return
  fi
  if [ "$RC" -eq 124 ]; then TESTRC="timeout"; else TESTRC=$RC; fi
  SECS=$((t1 - t0))
  if [ "${NOPROVIDER:-0}" -eq 1 ]; then COV="n/a (no vitest coverage provider installed)"; return; fi
  local c; c=$(jval cobertura "$S/cov/cobertura-coverage.xml" "$S/exempt.txt" "$P")
  if [ -n "$c" ]; then COV="$c%"; else COV="n/a (failed: no coverage report; is a coverage provider installed?)"; fi
}

# eslint_rules: record the rules on for any linted file and the findings per rule, so compare can tell a newly enabled rule from a regression.
# The project's own eslint answers from its config; when it cannot, nothing is recorded and compare counts every finding.
eslint_rules() {
  have node || return 0
  limited "$S/eslint-rules.txt" node -e '
    const fs = require("fs");
    const { ESLint } = require(require.resolve("eslint", { paths: [process.cwd()] }));
    const eslint = new ESLint({ cwd: process.cwd() });
    (async () => {
      const on = new Set();
      for (const { filePath } of JSON.parse(fs.readFileSync(process.argv[1], "utf8"))) {
        const config = await eslint.calculateConfigForFile(filePath);
        for (const [rule, value] of Object.entries((config && config.rules) || {})) {
          const level = Array.isArray(value) ? value[0] : value;
          if (level !== 0 && level !== "off") on.add(rule);
        }
      }
      fs.writeFileSync(process.argv[2], [...on].sort().join(" "));
    })().catch(() => process.exit(1));
  ' "$S/eslint.json" "$S/eslint-rules.out"
  [ "$RC" -eq 0 ] && [ -s "$S/eslint-rules.out" ] || return 0
  RULES=$(cat "$S/eslint-rules.out")
  BY_RULE=$(jval eslint-codes "$S/eslint.json" "$S/exempt.txt" "$P")
}

complexity_typescript() {
  have pnpm || { CPLX="n/a (no pnpm)"; return; }
  local cc="$S/cc"
  copy_tree "$cc" || { CPLX="n/a (failed: could not copy the working tree)"; return; }
  # A minimal manifest: the scratch run needs the three lint packages and no project dependency.
  rm -f "$cc/pnpm-lock.yaml" "$cc/pnpm-workspace.yaml" "$cc/package-lock.json" "$cc/yarn.lock"
  printf '{"name":"qbaseline-scratch","private":true}\n' >"$cc/package.json"
  cat >"$cc/cc.eslint.config.mjs" <<CFG
import tseslint from 'typescript-eslint';
import sonarjs from 'eslint-plugin-sonarjs';
export default [
  { ignores: ['**/node_modules/**', '**/dist/**', '**/.next/**', '**/coverage/**', '**/build/**', '**/*.d.ts', '**/*.d.mts', '**/*.d.cts'] },
  {
    files: ['**/*.{ts,tsx,mts,cts,js,jsx,mjs,cjs}'],
    languageOptions: { parser: tseslint.parser, parserOptions: { ecmaFeatures: { jsx: true } } },
    plugins: { sonarjs },
    rules: { 'sonarjs/cognitive-complexity': ['error', ${COMPLEXITY_LIMIT}] },
  },
];
CFG
  ( cd "$cc" && pnpm add -D --ignore-workspace --ignore-scripts --save-exact "eslint@$ESLINT_VERSION" "typescript-eslint@$TSESLINT_VERSION" "eslint-plugin-sonarjs@$SONARJS_VERSION" ) </dev/null >"$S/cc-install.log" 2>&1 \
    || { CPLX="n/a (failed: private registry or no network: could not install the scratch lint tools)"; return; }
  ( cd "$cc" && pnpm exec eslint -c cc.eslint.config.mjs --no-inline-config . -f json -o "$S/cc.json" ) </dev/null >"$S/cc-run.log" 2>&1
  local n; n=$(jval sonar "$S/cc.json")
  if [ -n "$n" ]; then CPLX=$n; else CPLX="n/a (failed: complexity run failed)"; fi
}

# ---------------------------------------------------------------- Python
py_bin() { # py_bin <tool>: project virtualenv first, then PATH
  if [ -x "$P/.venv/bin/$1" ]; then echo "$P/.venv/bin/$1"; elif have "$1"; then command -v "$1"; fi
}

# ruff_rules <ruff>: record the enabled rule codes and the findings per code, so compare can tell a newly enabled rule from a regression.
# A ruff config below the project root can enable a different set, so then nothing is recorded and compare counts every finding.
ruff_rules() {
  local nested
  nested=$(cd "$P" && find . -mindepth 2 \( -name .git -o -name .venv -o -name node_modules -o -path ./.claude \) -prune -o \( -name ruff.toml -o -name .ruff.toml -o \( -name pyproject.toml -exec grep -q '^\[tool\.ruff' {} \; \) \) -print 2>/dev/null)
  [ -z "$nested" ] || return 0
  limited "$S/ruff-settings.log" "$1" check --no-cache --show-settings .
  RULES=$(awk '/^linter\.rules\.enabled = \[/ { f = 1; next } f && /^\]/ { exit } f && match($0, /\([A-Z]+[0-9]+\)/) { print substr($0, RSTART + 1, RLENGTH - 2) }' "$S/ruff-settings.log" | tr '\n' ' ')
  RULES=${RULES% }
  [ -n "$RULES" ] && BY_RULE=$(jval codes "$S/ruff.json" "$S/exempt.txt" "$P")
}

measure_python() {
  local ruff py
  ruff=$(py_bin ruff)
  py=$(py_bin python); [ -n "$py" ] || py=$(py_bin python3)

  if [ -n "$ruff" ]; then
    limited "$S/ruff.log" "$ruff" check --no-cache --output-format json -o "$S/ruff.json" .
    local n; n=$(jval list "$S/ruff.json" "$S/exempt.txt" "$P")
    if [ -n "$n" ]; then LINT=$n; ruff_rules "$ruff"; else LINT="n/a (ruff failed, exit $RC)"; fi
    TOOLS="${TOOLS}$("$ruff" --version 2>/dev/null); "
  else LINT="n/a (ruff not installed)"; fi

  local pyright mypy
  pyright=$(py_bin pyright); mypy=$(py_bin mypy)
  if [ -n "$pyright" ] && { [ -f "$P/pyrightconfig.json" ] || grep -q 'tool.pyright' "$P/pyproject.toml" 2>/dev/null; }; then
    limited "$S/pyright.json" "$pyright" --outputjson
    local n; n=$(jval pyright "$S/pyright.json" "$S/exempt.txt" "$P")
    if [ -n "$n" ]; then TYPES=$n; else TYPES="n/a (failed: pyright failed, exit $RC)"; fi
  elif [ -n "$mypy" ] && { [ -f "$P/mypy.ini" ] || grep -q 'tool.mypy' "$P/pyproject.toml" 2>/dev/null; }; then
    limited "$S/mypy.log" "$mypy" --cache-dir "$S/mypy" .
    if [ "$RC" -eq 124 ]; then TYPES="n/a (failed: timeout)"; else
      TYPES=$(count_unexempt "$S/mypy.log" mypy)
      if ! grep -q ': error:' "$S/mypy.log" && [ "$RC" -ne 0 ]; then TYPES="n/a (failed: mypy failed, exit $RC)"; fi
    fi
  else TYPES="n/a (no configured type checker on PATH or in .venv)"; fi

  if [ -z "$py" ]; then TESTS="n/a (no python)"; TESTRC=$TESTS; SECS=$TESTS; COV=$TESTS; return; fi
  if ! "$py" -c 'import pytest' >/dev/null 2>&1; then TESTS="n/a (pytest not installed)"; TESTRC=$TESTS; SECS=$TESTS; COV=$TESTS; return; fi
  local covarg=(--cov="$SRC" --cov-report="xml:$S/coverage.xml") t0 t1
  "$py" -c 'import pytest_cov' >/dev/null 2>&1 || covarg=()
  t0=$(date +%s)
  PYTHONDONTWRITEBYTECODE=1 COVERAGE_FILE="$S/.coverage" limited "$S/pytest.log" "$py" -m pytest --junitxml="$S/junit.xml" -q -p no:cacheprovider ${covarg[@]+"${covarg[@]}"}
  t1=$(date +%s)
  local r; r=$(jval junit "$S/junit.xml")
  if [ -n "$r" ]; then TESTS="${r% *} failed of ${r#* }"; else TESTS="n/a (failed: no test report, exit $RC)"; fi
  if [ "$RC" -eq 124 ]; then TESTRC="timeout"; else TESTRC=$RC; fi
  SECS=$((t1 - t0))
  if [ "${#covarg[@]}" -eq 0 ]; then COV="n/a (pytest-cov not installed)"
  else
    local c; c=$(jval cobertura "$S/coverage.xml" "$S/exempt.txt" "$P")
    if [ -n "$c" ]; then COV="$c%"; else COV="n/a (failed: no coverage report)"; fi
  fi
}

complexity_python() {
  local ruff; ruff=$(py_bin ruff)
  [ -n "$ruff" ] || { CPLX="n/a (ruff not installed)"; return; }
  local cc="$S/cc"
  copy_tree "$cc" || { CPLX="n/a (failed: could not copy the working tree)"; return; }
  ( cd "$cc" && "$ruff" check --isolated --select C901 --config "lint.mccabe.max-complexity = $COMPLEXITY_LIMIT" --output-format json -o "$S/c901.json" . ) </dev/null >"$S/c901.log" 2>&1
  local n; n=$(jval list "$S/c901.json")
  if [ -n "$n" ]; then CPLX="$n (cyclomatic proxy)"; else CPLX="n/a (failed: ruff C901 run failed)"; fi
}

# ---------------------------------------------------------------- Duplication
measure_duplication() {
  [ "$SRC" != . ] || { DUP="n/a (no src, app or lib directory)"; return; }
  local runner
  if have pnpm && [ "$STACK" = typescript ]; then runner=(pnpm dlx)
  elif have npx; then runner=(npx --yes)
  elif have pnpm; then runner=(pnpm dlx)
  else DUP="n/a (no pnpm or npx)"; return; fi
  # Code formats only; tests, generated output, lock files, JSON and markdown are out.
  limited "$S/jscpd.log" "${runner[@]}" "jscpd@$JSCPD_VERSION" --reporters json --output "$S/jscpd" \
    --format "typescript,tsx,javascript,jsx,python" \
    --ignore '**/node_modules/**,**/.next/**,**/dist/**,**/build/**,**/coverage/**,**/.venv/**,**/__pycache__/**,**/*.json,**/*.md,**/*.lock,**/*.d.ts,**/*.test.*,**/*.spec.*,**/__tests__/**,**/tests/**,**/test/**' "$SRC"
  local n; n=$(jval jscpd "$S/jscpd/jscpd-report.json")
  if [ -n "$n" ]; then DUP="$n%"; else DUP="n/a (failed: jscpd failed, exit $RC)"; fi
}

# ---------------------------------------------------------------- Static counts
TESTRE='(\.(test|spec)\.[cm]?[jt]sx?$|(^|/)(__tests__|tests?)/|(^|/)test_[^/]*\.py$|_test\.py$)'
CODERE='\.([cm]?[jt]sx?|py)$'
SKIPRE='(\.d\.ts$|(^|/)(__snapshots__|generated|fixtures|node_modules|vendor|dist|\.next|\.venv)/)'
SUPPRESS='eslint-disable|biome-ignore|[Nn][Oo][Qq][Aa]|nosec|pylint:[[:space:]]*disable|type:[[:space:]]*ignore|pyright:[[:space:]]*ignore|@ts-expect-error|@ts-ignore|@ts-nocheck|SuppressWarnings|istanbul[[:space:]]+ignore|c8[[:space:]]+ignore|v8[[:space:]]+ignore|pragma:[[:space:]]*no[[:space:]]+(cover|branch)'
EXCLUDE="coverage\.exclude|collectCoverageFrom|coveragePathIgnorePatterns|testPathIgnorePatterns|modulePathIgnorePatterns|testIgnore|globalIgnores[[:space:]]*\(|\[tool\.coverage|coverage:[[:space:]]*\{[^}]*exclude|ignore_errors|ignorePatterns|extend-exclude|exclude_lines|exclude_also|per-file-ignores|--ignore[= ]|^[[:space:]]*(lint\.)?(ignore|extend-ignore|exclude|omit)[[:space:]]*[=:]|(^|[^A-Za-z_])ignores[[:space:]]*:|[\"'](exclude|excludes|ignore|ignores|omit|includes)[\"'][[:space:]]*:"
THRESH='coverageThreshold|thresholds|fail_under|fail-under'
CASERE='^[[:space:]]*((it|test)(\.[a-z]+)?\(|(async )?def test_)'

# strip_comments <file>: the file with block comments, // comments and # comments (after whitespace) outside strings removed; newlines are kept so line structure survives.
strip_comments() {
  awk 'BEGIN { RS = "\001"; ORS = "" }
    { s = $0; n = length(s); o = ""; q = ""; i = 1
      while (i <= n) {
        c = substr(s, i, 1); d = substr(s, i + 1, 1)
        if (q != "") {
          if (c == "\n" && q != "`") q = ""
          else if (c == "\\") { o = o c d; i += 2; continue }
          else if (c == q) q = ""
          o = o c; i++; continue }
        if (c == "\"" || c == "\047" || c == "`") { q = c; o = o c; i++; continue }
        if (c == "/" && d == "*") {
          j = index(substr(s, i + 2), "*/"); blk = (j == 0) ? substr(s, i) : substr(s, i, j + 3)
          k = gsub(/\n/, "", blk); o = o " "; while (k-- > 0) o = o "\n"
          i += (j == 0) ? length(s) : j + 3; continue }
        if ((c == "/" && d == "/") || (c == "#" && (i == 1 || substr(s, i - 1, 1) ~ /[ \t\n]/))) {
          while (i <= n && substr(s, i, 1) != "\n") i++
          continue }
        o = o c; i++ }
      print o }' "$1"
}

# seeded_excl <file>: the exclusion entries the harness itself writes into a project file, one per line, read at run time from the plugin's own files so there is no second copy to drift:
# the `ignore` array of the seeded .jscpd.json for the project's stack (template-ts or template-py), and for eslint.config.* the ignores in scaffold/shared/seeded-ignores.txt, which the
# adopt scripts (tc-copy.sh, refresh-toolchain.sh) read too. `scripts=` there lists script names; drop_seeded matches them as scripts/NAME.mjs or a brace list of them.
# For pyproject.toml, the quoted entries of the fastapi template's ruff extend-exclude array and, as `line:` entries, its per-file-ignores lines (a glob with its rule codes; compare counts the codes, so a line is exempt only whole, with the same glob and codes).
# For eslint.config.* it also lists the seeded hook files in the project's own .claude/seeded-paths.txt that the plugin's template.manifest also ships.
# They are the harness's, not the project's, so a compare right after a clean adoption does not report them as added exclusions. A file that cannot be found or parsed exempts nothing: the count then rises, which is the safe direction.
seeded_excl() {
  local sh=$QB_GEN/../../scaffold/shared t
  case "$(basename "$1")" in
    .jscpd.json)
      if [ "$STACK" = python ]; then t=$sh/template-py/.jscpd.json; else t=$sh/template-ts/.jscpd.json; fi
      [ -f "$t" ] || return 0
      if have python3; then python3 -c 'import json,sys
for e in json.load(open(sys.argv[1])).get("ignore", []):
    if isinstance(e, str) and "\n" not in e: print(e)' "$t" 2>/dev/null
      elif have node; then node -e 'for (const e of (JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).ignore || [])) if (typeof e === "string" && !e.includes("\n")) console.log(e)' "$t" 2>/dev/null
      fi ;;
    pyproject.toml)
      t=$sh/../fastapi/template/pyproject.toml
      [ -f "$t" ] || return 0
      awk '/^\[/ { sec = $0; ex = 0; next }
        sec == "[tool.ruff]" && /^extend-exclude[ \t]*=/ { ex = 1; next }
        ex && /^\]/ { ex = 0; next }
        ex { if (match($0, /"[^"]+"/)) print substr($0, RSTART + 1, RLENGTH - 2); next }
        sec == "[tool.ruff.lint.per-file-ignores]" && /^"[^"]*"[ \t]*=[ \t]*\[/ { print "line:" $0 }' "$t" ;;
    eslint.config.*)
      [ -f "$sh/seeded-ignores.txt" ] || return 0
      sed -n -e 's/^coverage-ignore=//p' -e 's/^base-ignore=//p' "$sh/seeded-ignores.txt"
      sed -n 's/^scripts=//p' "$sh/seeded-ignores.txt" | tr ' ' '\n' | sed '/^$/d; s|^|scripts/|; s|$|.mjs|'
      # the seeded hook files the project's own .claude/seeded-paths.txt records: refresh-toolchain.sh ignores exactly those (same filter), so they are the harness's too
      if [ -f "$P/.claude/seeded-paths.txt" ] && [ ! -L "$P/.claude/seeded-paths.txt" ]; then
        # Only paths the plugin ships (its template.manifest, the path transform of compute_exempt) count: a path the project adds to the file is its own code. No manifest exempts nothing.
        [ -f "$sh/template.manifest" ] || return 0
        grep -E '^\.claude/[A-Za-z0-9._/-]+\.[cm]?[jt]s$' "$P/.claude/seeded-paths.txt" | grep -vE '\.\.|\.d\.[cm]?ts$|^\.claude/\.harness-base/' \
          | awk 'FILENAME == ARGV[1] { s[$0] = 1; next } ($0 in s)' \
            <(awk '/^#/ || NF == 0 { next } { p = $1; sub(/^[^\/]*\//, "", p); if ($1 ~ /^template-ci\//) sub(/^[^\/]*\//, "", p); sub(/\.tmpl$/, "", p); print p }' "$sh/template.manifest") - || true
      fi ;;
  esac
}

# drop_seeded <file>: stdin without the quoted seeded entries of <file> (and the comma that separated each), so the entry count sees only the project's own.
# A quoted `scripts/{a,b}.mjs` brace list is dropped when every name in it is a seeded script. Each seeded entry is dropped once per file: the harness writes it once, so a second copy of the same token is the project's own and still counts.
drop_seeded() {
  local list; list=$(seeded_excl "$1" 2>/dev/null) || list=
  if [ -z "$list" ]; then cat; return; fi
  LIST="$list" awk 'BEGIN { n = split(ENVIRON["LIST"], L, "\n")
      for (i = 1; i <= n; i++) { if (L[i] ~ /^line:/) { w = substr(L[i], 6); gsub(/[ \t]/, "", w); W[w]++ } else S[L[i]] = 1 } }
    function seeded(t,  inner, k, parts, m) {
      if (t in D) return 0
      if (t in S) { D[t] = 1; return 1 }
      if (t ~ /^scripts\/\{[^{}]+\}\.mjs$/) {
        inner = substr(t, 10, length(t) - 14); m = split(inner, parts, ",")
        for (k = 1; k <= m; k++) if (!(("scripts/" parts[k] ".mjs") in S)) return 0
        D[t] = 1; return 1 }
      return 0 }
    { w = $0; gsub(/[ \t]/, "", w)
      if ((w in W) && WD[w] < W[w]) { WD[w]++; print ""; next }
      s = $0; out = ""
      while (match(s, /["\047][^"\047]*["\047]/)) {
        tok = substr(s, RSTART, RLENGTH); inner = substr(tok, 2, RLENGTH - 2); q = substr(tok, 1, 1)
        a = out substr(s, 1, RSTART - 1); b = substr(s, RSTART + RLENGTH)
        if (substr(tok, RLENGTH, 1) == q && seeded(inner)) {
          if (b ~ /^[ \t]*,/) sub(/^[ \t]*,/, "", b); else if (a ~ /,[ \t]*$/) sub(/,[ \t]*$/, "", a)
          out = a; s = b }
        else { out = a tok; s = b } }
      print out s }'
}

# excl_entries <file> <js|ini|yaml>: the number of exclusion entries, so a new entry in an existing list counts, including entries on continuation lines.
excl_entries() {
  local kind=$2 pkg=0
  [ "$(basename "$1")" = package.json ] && pkg=1
  { if [ "$kind" = js ]; then strip_comments "$1"; else cat "$1"; fi; } | drop_seeded "$1" | RE="$EXCLUDE" KIND="$kind" PKG="$pkg" awk -v q="'" '
    function strip(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function items(s,  m, parts, k, n) {
      sub(/[ \t]+[#;].*$/, "", s); gsub(/[][]/, "", s); m = split(s, parts, ","); n = 0
      for (k = 1; k <= m; k++) if (strip(parts[k]) != "") n++
      return n }
    function scan(s, ng,  i, n, ch, e, st, j, k, cc, cls) {
      n = length(s); rest = ""
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch ~ /[ \t]/) continue
        st = (opened && dep == base && eexp)
        if (ch == "\"" || ch == q) {
          e = i + 1
          while (e <= n && substr(s, e, 1) != ch) { if (substr(s, e, 1) == "\\") e++; e++ }
          if (st) { eexp = 0; if (!ng || substr(s, i + 1, 1) == "!") { c++; got++ } }
          i = e; continue }
        if (ch == "#" || (ch == "/" && substr(s, i + 1, 1) == "/")) break
        if (ch == ",") { if (opened && dep == base) eexp = 1; continue }
        if (ch == "[" || ch == "{" || ch == "(") {
          if (st) { eexp = 0; if (!ng) { c++; got++ } }
          dep++
          if (!opened && ch != "(") { opened = 1; base = dep; eexp = 1 }
          continue }
        if (ch == "]" || ch == "}" || ch == ")") {
          dep--
          if (opened && dep < base) { inl = 0; rest = substr(s, i + 1); return }
          continue }
        if (st) { eexp = 0; if (!ng) { c++; got++ } }
        if (st && ch == "/") {
          cls = 0
          for (j = i + 1; j <= n; j++) {
            cc = substr(s, j, 1)
            if (cc == "\\") { j++; continue }
            if (cc == "[") cls = 1
            else if (cc == "]") cls = 0
            else if (cc == "/" && !cls) break
          }
          i = j }
      }
      inl = (opened && dep >= base) }
    function ocount(s, pat,  k, n) { n = 0; while ((k = match(s, pat)) > 0) { n++; s = substr(s, RSTART + RLENGTH) } return n }
    BEGIN { re = ENVIRON["RE"]; kind = ENVIRON["KIND"]; pkg = ENVIRON["PKG"] + 0
      ikey = "^(omit|exclude|excludes|exclude_lines|exclude-lines|exclude_also|exclude_patterns|ignore|extend-ignore|extend-exclude|disable|per-file-ignores|extend-per-file-ignores|ignore-paths|ignore-patterns|ignore-modules|norecursedirs|ignore_errors|addopts|sonar\\..*(exclusions|ignore).*)$" }
    kind == "ini" {
      if ($0 ~ /^[ \t]*[#;]/) next
      if (cont == 1 && $0 ~ /^[ \t]+[^ \t]/) { if ($0 !~ /^[ \t]+[A-Za-z_.-]+[ \t]*[=:]/) c += items($0); next }
      if (cont == 2 && $0 ~ /^[ \t]+[^ \t]/) { c += ocount($0, "--ignore"); next }
      cont = 0
      if (match($0, /^[ \t]*[A-Za-z_.-]+[ \t]*[=:]/)) {
        k = $0; sub(/[ \t]*[=:].*$/, "", k); k = tolower(strip(k))
        v = substr($0, RLENGTH + 1)
        if (k ~ ikey) {
          if (k == "addopts") { c += ocount(v, "--ignore"); cont = 2 }
          else if (k == "ignore_errors") c++
          else { c += items(v); cont = 1 }
        }
      }
      next }
    kind == "yaml" {
      if ($0 ~ /^[ \t]*(#|$)/) next
      match($0, /[^ \t]/); ind = RSTART - 1
      if (ylist) {
        if ($0 ~ /^[ \t]*-([ \t]|$)/ && ind >= kind_ind) { if (iind < 0) iind = ind; if (ind == iind) c++; next }
        if (ind > kind_ind) {
          if ($0 ~ /^[ \t]*(paths|patterns|files|globs)[ \t]*:[ \t]*(#.*)?$/ && iind < 0) { kind_ind = ind; next }
          next }
        ylist = 0 }
      if (yflow) { s = $0; sub(/[ \t]+#.*$/, "", s); e = index(s, "]"); c += items(e > 0 ? substr(s, 1, e - 1) : s); if (e > 0) yflow = 0; next }
      if (yrules && ind <= rind) yrules = 0
      if (pend) {
        pend = 0
        if ($0 ~ /^[ \t]*-[ \t]*["'"'"']?(off|0)["'"'"']?[ \t]*(#.*)?$/) { c++; next }
      }
      if ($0 ~ /^[ \t]*rules[ \t]*:[ \t]*(#.*)?$/) { yrules = 1; rind = ind; next }
      if (yrules && match($0, /^[ \t]*[^ \t:#][^:]*:/)) {
        v = substr($0, RSTART + RLENGTH); sub(/[ \t]+#.*$/, "", v); v = strip(v)
        if (v ~ /^["'"'"']?(off|0)["'"'"']?$/ || v ~ /^\[[ \t]*["'"'"']?(off|0)["'"'"']?[ \t]*[,\]]/) c++
        else if (v == "") pend = 1
        next }
      if ($0 ~ /^[ \t]*(ignorePatterns|exclude|excludes|ignore|ignores|omit)[ \t]*:/) {
        v = $0; sub(/^[^:]*:/, "", v); sub(/[ \t]+#.*$/, "", v); v = strip(v)
        if (v == "") { ylist = 1; kind_ind = ind; iind = -1 }
        else if (substr(v, 1, 1) == "[") { sub(/^\[/, "", v); e = index(v, "]"); if (e > 0) c += items(substr(v, 1, e - 1)); else { c += items(v); yflow = 1 } }
        else c++
      }
      next }
    {
      line = $0
      if (tsec) {
        if (!inl && line ~ /^[ \t]*\[/) tsec = 0
        else if (inl) { scan(line, 0); next }
        else { got = 0; dep = 0; opened = 0; eexp = 0; base = 0; scan(line, 0); if (got == 0 && !opened && line ~ /=/) c++; next }
      }
      if (inl) { scan(line, ng); line = inl ? "" : rest; if (line == "") next }
      if (pend && line ~ /[^ \t]/) { pend = 0; got = 0; dep = 0; opened = 0; eexp = 0; base = 0; scan(line, png); if (got == 0 && !inl && !png && !opened) c++; line = inl ? "" : rest; if (line == "") next }
      if (line ~ /^[ \t]*\[[^]]*per-file-ignores[^]]*\][ \t]*$/) { tsec = 1; next }
      while (line != "" && match(line, re)) {
        key = substr(line, RSTART, RLENGTH); rem = substr(line, RSTART + RLENGTH); quoted = (key ~ /["'"'"']/ && key !~ /\[tool/)
        if (key ~ /^coverage:[ \t]*\{/) { k = index(key, "exclude"); rem = substr(key, k + 7) rem; key = "exclude" }
        ng = (key ~ /collectCoverageFrom|includes/)
        if (key ~ /--ignore/) { c += 1; line = rem; continue }
        if (key ~ /^\[tool/) { line = ""; continue }
        if (key ~ /ignore_errors/ && rem ~ /^[ \t]*["'"'"']?[ \t]*(=|:)?[ \t]*(false|False|no|off|0)[ \t]*(#.*)?$/) { line = ""; continue }
        sub(/^["'"'"']?[ \t]*[:=]/, "", rem)
        if (pkg && quoted && rem ~ /^[ \t]*["'"'"']/) { line = rem; continue }
        got = 0; dep = 0; opened = 0; eexp = 0; base = 0; inl = 0
        if (rem !~ /[^ \t]/) { pend = 1; png = ng; line = ""; continue }
        scan(rem, ng)
        if (got == 0 && !inl && !ng && !opened) c++
        line = inl ? "" : rest
      }
    }
    END { print c + 0 }'
}

# eslint_off <file>: the number of rules set to off or 0 directly under a rules object, as a bare value or the first element of the array form.
eslint_off() {
  awk -v q="'" -v deep="${2:-0}" '
    BEGIN { RS = "\001" }
    function nextnb(j) { while (j <= n && substr(s, j, 1) ~ /[ \t\r\n]/) j++; return j }
    function strend(j,  c, k) { c = substr(s, j, 1); k = j + 1; while (k <= n && substr(s, k, 1) != c) { if (substr(s, k, 1) == "\\") k++; k++ } return k }
    function isoff(j,  c, e) {
      c = substr(s, j, 1)
      if (c == "\"" || c == q) { e = strend(j); return substr(s, j + 1, e - j - 1) == "off" }
      if (c == "0") return substr(s, j + 1, 1) !~ /[0-9A-Za-z_.]/
      return 0 }
    {
      s = $0; n = length(s); sp = 0; last = ""; pend = 0
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (ch == "/" && substr(s, i + 1, 1) == "/") { while (i <= n && substr(s, i, 1) != "\n") i++; continue }
        if (ch == "/" && substr(s, i + 1, 1) == "*") { i += 2; while (i < n && !(substr(s, i, 1) == "*" && substr(s, i + 1, 1) == "/")) i++; i++; continue }
        if (ch == "\"" || ch == q || ch == "`") { e = strend(i); last = substr(s, i + 1, e - i - 1); i = e; continue }
        if (ch ~ /[A-Za-z_$]/) { j = i; while (j < n && substr(s, j + 1, 1) ~ /[A-Za-z0-9_$]/) j++; last = substr(s, i, j - i + 1); i = j; continue }
        if (ch == "{") { st[++sp] = (pend || (deep && sp > 0 && st[sp] == "R")) ? "R" : "O"; pend = 0; last = ""; continue }
        if (ch == "[") { st[++sp] = "A"; last = ""; continue }
        if (ch == "}" || ch == "]") { if (sp > 0) sp--; last = ""; continue }
        if (ch == ",") { last = ""; continue }
        if (ch == ":") {
          j = nextnb(i + 1)
          if (last == "rules" && substr(s, j, 1) == "{") pend = 1
          else if (sp > 0 && st[sp] == "R") {
            if (substr(s, j, 1) == "[") { if (isoff(nextnb(j + 1))) c++ }
            else if (isoff(j)) c++
          }
        }
      }
    }
    END { print c + 0 }' "$1"
}

# sha256_stdin: the SHA-256 of standard input.
sha256_stdin() { if have shasum; then shasum -a 256; else sha256sum; fi; }

# gate_config_rows: one row per gate configuration file with the first 16 hex digits of its SHA-256, and a count row; only paths and hashes are printed.
gate_config_rows() {
  local f h list=
  if ! have shasum && ! have sha256sum; then row "gate config files" "n/a (no shasum or sha256sum)"; return; fi
  while IFS= read -r -d '' f; do
    f=${f#./}
    case "/$f" in */.claude/.harness-base/*) continue ;; esac # the refresh's merge copies: no gate reads them
    if ! { is_gate_config "$f" && [ -f "$P/$f" ] && [ ! -L "$P/$f" ]; }; then continue; fi
    h=$(sha256_stdin <"$P/$f" 2>/dev/null | cut -c1-16)
    [ -n "$h" ] && list="${list}gate config: $f|$h
"
  done < <(list_files)
  row "gate config files" "$(printf '%s' "$list" | awk 'END { print NR }')"
  while IFS='|' read -r f h; do
    [ -n "$f" ] && row "$f" "$h"
  done <<EOF
$(printf '%s' "$list" | LC_ALL=C sort)
EOF
}

count_static() {
  local f tl=0 sl=0 cases=0 supp=0 excl=0 thr=0 n base kind
  while IFS= read -r -d '' f; do
    [ -f "$P/$f" ] || continue
    if printf '%s' "$f" | grep -Eq "$CODERE" && ! printf '%s' "$f" | grep -Eq "$SKIPRE"; then
      n=$(grep -c . "$P/$f" 2>/dev/null); n=${n:-0}
      if printf '%s' "$f" | grep -Eq "$TESTRE"; then
        tl=$((tl + n))
        n=$(grep -cE "$CASERE" "$P/$f" 2>/dev/null); cases=$((cases + ${n:-0}))
      else
        sl=$((sl + n))
      fi
      n=$(grep -oE "$SUPPRESS" "$P/$f" 2>/dev/null | wc -l); supp=$((supp + ${n:-0}))
    fi
    case "$(basename "$f")" in
      .eslintignore)
        n=$(grep -cvE '^[[:space:]]*(#|$)' "$P/$f" 2>/dev/null); excl=$((excl + ${n:-0})) ;;
      vitest.config.*|vite.config.*|jest.config.*|playwright.config.*|.eslintrc|.eslintrc.*|package.json|pyproject.toml|.coveragerc|sonar-project.properties|eslint.config.*|.jscpd.json|biome.json|biome.jsonc|ruff.toml|.ruff.toml|.nycrc|.nycrc.json|.pylintrc|pylintrc|pytest.ini|setup.cfg|tox.ini)
        base=$(basename "$f")
        case "$base" in
          .coveragerc|sonar-project.properties|.pylintrc|pylintrc|pytest.ini|setup.cfg|tox.ini) kind=ini ;;
          *.yml|*.yaml) kind=yaml ;;
          *) kind=js ;;
        esac
        n=$(excl_entries "$P/$f" "$kind"); excl=$((excl + ${n:-0}))
        case "$base" in
          eslint.config.*|package.json) n=$(eslint_off "$P/$f") ;;
          .eslintrc|.eslintrc.json|.eslintrc.js|.eslintrc.cjs) n=$(eslint_off "$P/$f") ;;
          biome.json|biome.jsonc) n=$(eslint_off "$P/$f" 1) ;;
          *) n=0 ;;
        esac
        excl=$((excl + ${n:-0}))
        n=$(grep -cE "$THRESH" "$P/$f" 2>/dev/null); thr=$((thr + ${n:-0})) ;;
      tsconfig*.json)
        n=$(excl_entries "$P/$f" js); excl=$((excl + ${n:-0})) ;;
    esac
  done < <(list_files)
  TESTLOC=$tl SRCLOC=$sl CASES=$cases SUPP=$supp EXCL=$excl THR=$thr
  if [ "$sl" -gt 0 ]; then RATIO=$(awk -v t="$tl" -v s="$sl" 'BEGIN { printf "%.2f", t / s }'); else RATIO="n/a (no source lines)"; fi
}

# ---------------------------------------------------------------- Run
NA_STATIC="n/a (static mode: nothing was run)"
if [ "$MODE" = full ]; then
  case "$STACK" in
    typescript) measure_typescript; complexity_typescript
      # A complexity finding is counted once, in the complexity row: dropped from lint only when that row was measured, so a run with the row n/a keeps every finding in lint.
      if [ -n "${LINT_NOCX:-}" ] && printf '%s' "$CPLX" | grep -Eqx '[0-9]+'; then
        LINT=$LINT_NOCX
        # Dropped from the per-rule row too, else compare excuses the rule's findings a second time and hides new ones.
        BY_RULE=$(printf '%s' "$BY_RULE" | tr ' ' '\n' | grep -v '^sonarjs/cognitive-complexity:' | tr '\n' ' '); BY_RULE=${BY_RULE% }
      fi
      TOOLS="${TOOLS}eslint $ESLINT_VERSION, typescript-eslint $TSESLINT_VERSION, eslint-plugin-sonarjs $SONARJS_VERSION" ;;
    python) measure_python; complexity_python ;;
  esac
  [ "$STACK" = unknown ] || { measure_duplication; TOOLS="${TOOLS:+$TOOLS, }jscpd $JSCPD_VERSION"; }
  [ "$STACK" = unknown ] || TOOLS="${TOOLS:+$TOOLS, }diff-cover $DIFFCOVER_VERSION (quality pass)"
elif [ "$STACK" != unknown ]; then
  LINT=$NA_STATIC TYPES=$NA_STATIC TESTS=$NA_STATIC TESTRC=$NA_STATIC SECS=$NA_STATIC COV=$NA_STATIC CPLX=$NA_STATIC DUP=$NA_STATIC
fi
count_static
KEPT=
if [ -n "$KEEP" ] && [ "$MODE" = full ]; then
  KEPT="n/a (no coverage report)"
  for x in "$S/cov/cobertura-coverage.xml" "$S/coverage.xml"; do
    [ -f "$x" ] || continue
    # Create and resolve the directory, re-check it, copy to a temporary name inside it, then rename into place.
    # rename(2) replaces a destination symlink instead of following it, and the link is refused first anyway.
    mkdir -p "$KEEP" || { KEPT="n/a (cannot create $KEEP)"; break; }
    KEEP=$(cd "$KEEP" && pwd -P) || { KEPT="n/a (cannot resolve $KEEP)"; break; }
    if inside_project "$KEEP"; then KEPT="n/a ($KEEP is inside the project)"; break; fi
    tmpcov=$(mktemp "$KEEP/.cobertura.XXXXXX") || { KEPT="n/a (cannot write in $KEEP)"; break; }
    if [ -L "$KEEP/cobertura.xml" ]; then rm -f "$tmpcov"; KEPT="n/a ($KEEP/cobertura.xml is a symlink)"; break; fi
    if cp "$x" "$tmpcov" && mv -f "$tmpcov" "$KEEP/cobertura.xml"; then KEPT="$KEEP/cobertura.xml"; else rm -f "$tmpcov"; KEPT="n/a (could not write $KEEP/cobertura.xml)"; fi
    break
  done
fi

AFTER=$(status_snapshot)
NEWER=$(newer_files)
# Files a run wrote that git ignores (logs, caches) are listed apart from changes git can see.
VISIBLE=; IGN=
while IFS= read -r f; do
  [ -n "$f" ] || continue
  if is_git && ( cd "$P" && g check-ignore -q -- "$f" ); then IGN="${IGN}${f#"$P"/} "; else VISIBLE="${VISIBLE}${f#"$P"/} "; fi
done <<EOF
$NEWER
EOF
if [ "$BEFORE" != "$AFTER" ] || [ -n "$VISIBLE" ]; then TREE="CHANGED (git state differs or files written: ${VISIBLE:-see git status})"
elif [ -n "$IGN" ]; then TREE="unchanged in git; the run wrote ignored files: ${IGN%% *} (and $(printf '%s' "$IGN" | wc -w | tr -d ' ') in all)"
else TREE="unchanged"; fi

row "stack" "$STACK"
row "lint findings" "$LINT"
if [ -n "$RULES" ]; then row "lint findings by rule" "${BY_RULE:-none}"; row "lint rules enabled" "$RULES"; fi
row "type errors" "$TYPES"
row "tests failed" "$TESTS"
row "test exit status" "$TESTRC"
row "test seconds" "$SECS"
row "line coverage" "$COV"
row "complexity over $COMPLEXITY_LIMIT" "$CPLX"
row "duplication" "$DUP"
row "test LOC" "$TESTLOC"
row "source LOC" "$SRCLOC"
row "test:source ratio" "$RATIO"
row "test cases (static count; a parametrized case counts once)" "$CASES"
row "suppression lines matching (code files)" "$SUPP"
row "coverage, lint and Sonar exclusions" "$EXCL"
row "coverage thresholds configured" "$THR"
gate_config_rows
row "mode" "$MODE"
row "git head" "$GITHEAD"
row "git tree" "$GITTREE"
[ -z "$KEEP" ] || row "coverage xml kept" "$KEPT"
row "scratch tool versions" "${TOOLS:-none (static mode)}"
row "project tree after the run" "$TREE"

printf '| Metric | %s |\n|---|---|\n%s' "$LABEL" "$ROWS"
# Normal exit: clean up here as well as in the EXIT trap; the function is idempotent.
cleanup
exit 0
