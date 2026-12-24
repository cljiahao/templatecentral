#!/usr/bin/env bash
# Workaround detector: check-workarounds.sh [base-ref]. The standard: a change adds no suppression marker and removes no covering test.
# 1. Added lines that silence a tool (lint, type, coverage markers, skipped or focused tests, "as any"). Only the lines this change adds are read, taken from the diff.
# 2. Test files this change deletes or empties while the source they cover is still in the tree.
# Exit: 0 clean; 1 a suppression or removed test found; 2 setup error (no usable base, no temporary directory, git failed).
# Base: the base-ref argument (CI passes origin/<branch>), else resolve_base (the pre-push hook passes none). With no base, a genuine first push (the decision gate-ratchet.sh auto makes, as in check-shared-gates.sh) prints a note and exits 0; any other case fails closed.
# The root eslint.config is judged by the ratchet, so only its eslint-disable markers are skipped here.
# Empty error handlers are left to the seeded lint (ruff S110 and SIM105, ESLint no-empty, eslint-config-next).
# No waiver file and no allow comment exist: fix the cause, or change the rule in config in its own reviewed change.
# Will not catch (documented limits, one per line):
# - a base ref moved by hand, a local branch or tag taken as the base, a reflog or a forged remote-tracking ref: the base is trusted as given
# - a marker split across lines (a skip on the line after its receiver, "as" and "any" on separate lines) or computed (describe['skip'])
# - a marker in a string that has an unbalanced quote before it on the line, or in a docstring line that starts with a comment sign: it is read as a comment and flagged (a comment sign after a closed string literal is a real comment)
# - a marker in a changed file whose extension is not py, pyi, ts, tsx, mts, cts, js, jsx, mjs or cjs
set -uo pipefail
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-workarounds: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-workarounds: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

head=$(git rev-parse --verify -q "HEAD^{commit}") || { echo "check-workarounds: no commit yet; nothing to compare. Commit first, then push."; exit 0; }

base=${1:-}
if [ -n "$base" ]; then
  case "$base" in -* | *[!A-Za-z0-9._/-]*) echo "check-workarounds: base '$base' is not a ref name. Pass origin/<branch>." >&2; exit 2 ;; esac
  git rev-parse --verify -q "$base^{commit}" > /dev/null || { echo "check-workarounds: base '$base' not found. Fetch with full history (fetch-depth 0) and run again." >&2; exit 2; }
else
  # No base named: resolve_base picks it (protostar.base, origin/HEAD, origin/main, origin/master). With none, the first-push decision is gate-ratchet.sh's own, the one check-shared-gates.sh asks: it is asked, not repeated here.
  # An edited, older lib.sh has no base_key: resolve_base may then drop a configured base. A rewritten base_key is not caught.
  if ! declare -F base_key > /dev/null && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
    echo "check-workarounds: scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) may be ignored: take the current scripts/lib.sh (templatecentral:migrate)" >&2
    exit 2
  fi
  base=$(resolve_base) || base=""
  if [ -z "$base" ]; then
    [ -f scripts/gate-ratchet.sh ] || { echo "check-workarounds: no base found and scripts/gate-ratchet.sh is missing, so a first push cannot be told from a broken checkout. Fetch origin, or pass the base: bash scripts/check-workarounds.sh origin/<branch>." >&2; exit 2; }
    ratchet_rc=0
    ratchet_out=$(bash scripts/gate-ratchet.sh auto 2>&1) || ratchet_rc=$?
    case "$ratchet_out" in
      *"first push"*)
        [ "$ratchet_rc" -eq 0 ] || { echo "check-workarounds: no base found and the ratchet did not accept this as a first push. $(missing_base_fix) Or pass the base." >&2; exit 2; }
        echo "check-workarounds: first push: there is no base branch to compare with"
        exit 0
        ;;
    esac
    echo "check-workarounds: no base found (no protostar.base key, origin/HEAD, origin/main, origin/master) and this is not a first push. $(missing_base_fix) In CI fetch with full history (fetch-depth 0). Or pass the base: bash scripts/check-workarounds.sh origin/<branch>." >&2
    exit 2
  fi
  base=$(full_ref "$base")
fi
from=$(git merge-base "$base" "$head") || { echo "check-workarounds: no common history with '$base'. Fetch with full history (fetch-depth 0) and run again." >&2; exit 2; }

wd=$(mktemp -d "${TMPDIR:-/tmp}/workarounds.XXXXXX") || { echo "check-workarounds: cannot create a temporary directory" >&2; exit 2; }
trap 'rm -rf "$wd"' EXIT

git -c core.quotepath=off diff -U0 --no-color --no-ext-diff --no-textconv --text -M --diff-filter=d --src-prefix=a/ --dst-prefix=b/ "$from" "$head" -- '*.py' '*.pyi' '*.ts' '*.tsx' '*.mts' '*.cts' '*.js' '*.jsx' '*.mjs' '*.cjs' > "$wd/added.diff" || { echo "check-workarounds: git diff failed" >&2; exit 2; }

# One awk pass over the diff: each added line is split into code and comment at its first comment sign and checked on its own.
cat > "$wd/scan.awk" <<'AWK'
function rep(m) {
  printf "%s:%d: %s\n", file, ln, m
  found = 1
}
# Reads s left to right with one open-quote state: only the matching quote closes a string and a backslash skips the next character.
# Sets C (code) and K (comment) at the first comment sign outside a string; js: // or /*, py: #.
function lex(s, js,   i, n, c, d, q) {
  C = s; K = ""; q = ""; n = length(s)
  for (i = 1; i <= n; i++) {
    c = substr(s, i, 1)
    if (q != "") { if (c == "\\") i++; else if (c == q) q = ""; continue }
    if (c == "\"" || c == "\047" || (js && c == "`")) { q = c; continue }
    if (js) {
      d = substr(s, i, 2)
      if (d == "//" || d == "/*") { C = substr(s, 1, i - 1); K = substr(s, i + 2); return }
    } else if (c == "#") { C = substr(s, 1, i - 1); K = substr(s, i + 1); return }
  }
}
function split_js(s) {
  if (s ~ /^[ \t]*([*]|\/[*]|\/\/)/) { C = ""; K = s; return }
  lex(s, 1)
}
function split_py(s) { lex(s, 0) }
function check_js(   kk, cs) {
  kk = tolower(K); gsub(/[ \t]+/, " ", kk)
  if (index(kk, "eslint-disable")) { if (file !~ /^eslint[.]config[.][A-Za-z]+$/) rep("eslint-disable"); return }
  if (index(kk, "@ts-ignore")) { rep("@ts-ignore"); return }
  if (index(kk, "@ts-expect-error")) { rep("@ts-expect-error"); return }
  if (index(kk, "@ts-nocheck")) { rep("@ts-nocheck"); return }
  if (kk ~ /istanbul ignore/) { rep("istanbul ignore"); return }
  if (kk ~ /v8 ignore/) { rep("v8 ignore"); return }
  if (kk ~ /c8 ignore/) { rep("c8 ignore"); return }
  if (kk ~ /node:coverage (ignore|disable)/) { rep("node:coverage ignore"); return }
  cs = C; gsub(/[ \t]+/, " ", cs)
  if (cs ~ /(^|[^A-Za-z0-9_$.])(it|test|describe|suite|bench)(\.[A-Za-z_$][A-Za-z0-9_$]*)*\.todo([^A-Za-z0-9_$]|$)/) { rep(".todo("); return }
  if (cs ~ /(^|[^A-Za-z0-9_$.])(it|test|describe|suite|bench)(\.[A-Za-z_$][A-Za-z0-9_$]*)*\.(skip|only|skipIf|runIf|fails)([^A-Za-z0-9_$]|$)/) { rep(".skip( / .skipIf( / .only( / .runIf( / .fails("); return }
  if (cs ~ /(^|[;{}]|=>|^ ) ?(xit|xdescribe|xtest)[ ]?\(/ || (TF && cs ~ /(^|[;{}]|=>|^ ) ?(fit|fdescribe)[ ]?\(/)) { rep("xit( / xdescribe( / xtest( / fit( / fdescribe("); return }
  if (cs ~ /[^A-Za-z0-9_$]as any([^A-Za-z0-9_]|$)/) { rep("as any"); return }
  if (cs ~ /(^|[^A-Za-z0-9_$>)\]])<any>[A-Za-z0-9_$"']/) { rep("<any> cast"); return }
}
function check_py(   kk, cs) {
  kk = tolower(K); gsub(/[ \t]+/, " ", kk); gsub(/ ?: ?/, ":", kk)
  if (kk ~ /(^|[^a-z0-9_])noqa([^a-z0-9_]|$)/) { rep("# noqa"); return }
  if (kk ~ /(^|[^a-z0-9_])type:ignore/ || kk ~ /(^|[^a-z0-9_])(pyre-ignore|pyre-fixme|pytype:disable)/) { rep("# type: ignore"); return }
  if (kk ~ /mypy:(ignore-errors|disable-error-code)/) { rep("# mypy: ignore-errors"); return }
  if (kk ~ /pyright:(ignore|basic|off)/) { rep("# pyright: ignore"); return }
  if (kk ~ /pylint:(disable|skip-file)/) { rep("# pylint: disable"); return }
  if (kk ~ /(^|[^a-z0-9_])nosec/) { rep("# nosec"); return }
  if (kk ~ /pragma:no ?(cover|branch)/) { rep("# pragma: no cover"); return }
  cs = C; gsub(/[ \t]+/, " ", cs)
  if (cs ~ /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_.]*[.])?mark[.](skip|skipif|xfail)([^A-Za-z0-9_]|$)/) { rep("@pytest.mark.skip / skipif / xfail"); return }
  if (cs ~ /(^|[^A-Za-z0-9_])pytest[.](skip|xfail)[ ]?\(/) { rep("pytest.skip( / pytest.xfail("); return }
  if (cs ~ /(^|[^A-Za-z0-9_.])(pytest[.])?importorskip[ ]?\(/) { rep("pytest.importorskip("); return }
  if (cs ~ /(^|[^A-Za-z0-9_])unittest[.](skip|skipIf|skipUnless|expectedFailure)([^A-Za-z0-9_]|$)/ || cs ~ /^ ?@ ?(skip|skipIf|skipUnless|expectedFailure)([^A-Za-z0-9_]|$)/ || cs ~ /[.]skipTest[ ]?\(/) { rep("unittest.skip / skipIf / skipUnless / skipTest"); return }
}
/^diff --git / { body = 0; next }
!body && /^[+][+][+] / {
  file = substr($0, 5); sub(/\t$/, "", file)
  if (file ~ /^"/) { print "BAD\t" file; bad = 1; file = ""; next }
  sub(/^b\//, "", file)
  py = (file ~ /[.](py|pyi)$/)
  TF = (file ~ /[.](test|spec)[.][^\/]*$/ || file ~ /e2e-spec/ || file ~ /(^|\/)(test|tests|__tests__|e2e)\//)
  next
}
/^@@ / { body = 1; s = $3; sub(/^[+]/, "", s); sub(/,.*$/, "", s); ln = s + 0; next }
body && file != "" && /^[+]/ {
  line = substr($0, 2)
  if (py) { split_py(line); check_py() } else { split_js(line); check_js() }
  ln++
}
END { exit bad ? 2 : (found ? 1 : 0) }
AWK

status=0
LC_ALL=C awk -f "$wd/scan.awk" "$wd/added.diff" > "$wd/markers.txt"
rc=$?
if [ "$rc" -eq 2 ]; then
  echo "check-workarounds: a changed file has a quoted path that cannot be read safely:" >&2
  grep '^BAD' "$wd/markers.txt" >&2
  exit 1
fi
if [ "$rc" -eq 1 ]; then
  cat "$wd/markers.txt"
  echo "check-workarounds: this change adds the markers listed above, each one silences a tool instead of fixing the cause." >&2
  echo "Fix the cause. If the rule is wrong for the whole project, change the rule in config (eslint.config, pyproject.toml, vitest or vite config) in its own reviewed change." >&2
  status=1
fi

# Sets stem and pat for a test file name and returns 0; returns 1 for any other name.
test_stem() {
  local name=${1##*/} ext
  case "$name" in
    *.test.* | *.spec.* | *.e2e-spec.*)
      case "$name" in *.ts | *.tsx | *.mts | *.cts | *.js | *.jsx | *.mjs | *.cjs) ;; *) return 1 ;; esac
      ext=${name##*.}
      stem=${name%.*}
      stem=${stem%.test}
      stem=${stem%.spec}
      stem=${stem%.e2e-spec}
      case "$ext" in
        ts | tsx | mts | cts) pat="/${stem}[.](ts|tsx|mts|cts)$" ;;
        *) pat="/${stem}[.](js|jsx|mjs|cjs)$" ;;
      esac
      ;;
    test_*.py)
      stem=${name#test_}
      stem=${stem%.py}
      pat="/${stem}[.]py$"
      ;;
    *_test.py)
      stem=${name%_test.py}
      pat="/${stem}[.]py$"
      ;;
    *) return 1 ;;
  esac
  return 0
}

git diff --name-only --no-color --diff-filter=D "$from" "$head" > "$wd/deleted.txt" || { echo "check-workarounds: git diff failed" >&2; exit 2; }
# A test renamed to a name no runner picks up counts as deleted: its rename source is read from the R rows.
while IFS=$'\t' read -r _ rold rnew; do
  if test_stem "$rold" && ! test_stem "$rnew"; then printf '%s\n' "$rold" >> "$wd/deleted.txt"; fi
done < <(git -c core.quotepath=off diff --name-status --no-color -M --diff-filter=R "$from" "$head")
git diff --name-only --no-color -M --diff-filter=AMR "$from" "$head" > "$wd/changed.txt" || { echo "check-workarounds: git diff failed" >&2; exit 2; }
: > "$wd/orphans.txt"
tree_read=0
while IFS= read -r f || [ -n "$f" ]; do
  test_stem "$f" || continue
  if [ "$tree_read" -eq 0 ]; then
    git -c core.quotepath=off ls-tree -r --name-only "$head" > "$wd/tree.txt" || { echo "check-workarounds: git ls-tree failed" >&2; exit 2; }
    tree_read=1
  fi
  src=$(LC_ALL=C awk -v pat="$pat" -v excl='(^|/)(test|tests|__tests__)/|[.](test|spec)[.]|/test_|_test[.]py$' '{ p = "/" $0 } p ~ pat && p !~ excl { print substr(p, 2); exit }' "$wd/tree.txt")
  [ -n "$src" ] && printf '%s (covers %s)\n' "$f" "$src" >> "$wd/orphans.txt"
done < "$wd/deleted.txt"
# A changed test file that keeps no test call is an emptied one.
while IFS= read -r f || [ -n "$f" ]; do
  test_stem "$f" || continue
  case "$f" in
    *.py) tpat='^[[:space:]]*(async[[:space:]]+)?def[[:space:]]+test' ;;
    *) tpat='(^|[^A-Za-z0-9_$.])(it|test)(\.[A-Za-z_$][A-Za-z0-9_$]*)*[[:space:]]*\(' ;;
  esac
  n=$(git show "$head:$f" 2> /dev/null | LC_ALL=C grep -Ec "$tpat")
  [ "${n:-0}" -gt 0 ] || printf '%s (no test call left in the file)\n' "$f" >> "$wd/orphans.txt"
done < "$wd/changed.txt"
if [ -s "$wd/orphans.txt" ]; then
  while IFS= read -r l; do printf 'removed test: %s\n' "$l"; done < "$wd/orphans.txt"
  echo "check-workarounds: this change deletes or empties the test files listed above while the source they cover is still in the tree." >&2
  echo "Restore the test file, or remove the source it covers in the same change." >&2
  status=1
fi

if [ "$status" -eq 0 ]; then echo "check-workarounds: no suppression markers added and no covering tests removed"; fi
exit "$status"
