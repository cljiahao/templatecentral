#!/usr/bin/env bash
# Usage: bash scripts/set-coverage-floor.sh [--check]
# Run once at adoption. Runs the project's tests once with coverage, computes F = min(80, floor(measured line coverage)) and writes F into the project's own coverage config, where gate-ratchet.sh already reads it as a floor that may only rise:
#   vitest or vite config: coverage.thresholds.lines          jest.config.*: coverageThreshold.global.lines
#   Python: fail_under under [report] in .coveragerc when one exists, else under [tool.coverage.report] in pyproject.toml
# An existing floor at or above F is kept (a value above 80 stays); a lower one is raised to F; nothing is ever lowered. It prints "Coverage floor set at adoption (review): F, measured L" for the adoption PR.
# Exit 2 with a message, and nothing written, when it cannot measure or cannot find exactly one place to write. The agent never picks the number.
# --check reads no tests: it exits 0 when the config holds a line floor above 0, 1 when it holds none, 2 when the config cannot be read. Comments and strings never count as a floor, and only the key at its exact depth does. check-shared-gates.sh calls it before the pre-push coverage check.
set -uo pipefail

mode=run
case "${1:-}" in
  '') ;;
  --check) mode=check ;;
  *) echo "usage: set-coverage-floor.sh [--check]" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || { echo "usage: set-coverage-floor.sh [--check]" >&2; exit 2; }

TARGET=80
tmp=""
cleanup() {
  [ -z "$tmp" ] || rm -rf "$tmp"
}
trap cleanup EXIT

stop() { # stop <exit code> <message>
  echo "set-coverage-floor: $2" >&2
  exit "$1"
}
refuse() { stop 2 "$1"; }

tmp=$(mktemp -d "${TMPDIR:-/tmp}/set-coverage-floor.XXXXXX") || refuse "cannot create a temporary folder"

# Reads the floor of a vitest, vite or jest config. Comments are blanked and string contents neutralised (same length, so offsets hold), then the keys of CHAIN are followed one object level at a time: a floor in a comment or a string, or one nested deeper (perFile: { lines: 5 }), is never the floor.
# Prints "none" (first key absent), "partial" (first key present, a later key absent), "bad" (a key twice, or a value that is not an object where one is needed) or "ok <value>". With -v mode=edit -v F=<n> it prints the file with the value replaced instead.
cat > "$tmp/reader.awk" <<'AWK'
function isid(ch) { return ch ~ /[A-Za-z0-9_$.]/ }
function clean(s,   n, i, out, ch, two, q, c2) {
  n = length(s); out = ""; i = 1
  while (i <= n) {
    ch = substr(s, i, 1); two = substr(s, i, 2)
    if (two == "//") {
      while (i <= n && substr(s, i, 1) != "\n") { out = out " "; i++ }
    } else if (two == "/*") {
      out = out "  "; i += 2
      while (i <= n && substr(s, i, 2) != "*/") { c2 = substr(s, i, 1); out = out (c2 == "\n" ? "\n" : " "); i++ }
      if (i <= n) { out = out "  "; i += 2 }
    } else if (ch == "\"" || ch == "'" || ch == "`") {
      q = ch; out = out ch; i++
      while (i <= n) {
        c2 = substr(s, i, 1)
        if (c2 == "\\") { out = out "__"; i += 2; continue }
        if (c2 == q) break
        if (c2 == "\n" && q != "`") break
        out = out (index("{}()[],:;/", c2) > 0 ? "_" : c2)
        i++
      }
      if (i <= n && substr(s, i, 1) == q) { out = out q; i++ }
    } else { out = out ch; i++ }
  }
  return out
}
function keyat(C, p, key,   rest) {
  if (p > 1 && isid(substr(C, p - 1, 1))) return 0
  rest = substr(C, p, 400)
  if (match(rest, "^[\"']?" key "[\"']?[ \t\r\n]*:[ \t\r\n]*")) return RLENGTH
  return 0
}
function objend(C, p,   d, i, n, ch) {
  n = length(C); d = 0
  for (i = p; i <= n; i++) {
    ch = substr(C, i, 1)
    if (index("{[(", ch) > 0) d++
    else if (index("}])", ch) > 0) { d--; if (d == 0) return i }
  }
  return 0
}
function find1(C, s, e, key,   i, d, ch, l) {
  CNT = 0; VP = 0; d = 0
  for (i = s; i <= e; i++) {
    ch = substr(C, i, 1)
    if (d == 0 && (ch == substr(key, 1, 1) || ch == "\"" || ch == "'")) {
      l = keyat(C, i, key)
      if (l) { CNT++; if (CNT == 1) VP = i + l; i += l - 1; continue }
    }
    if (index("{[(", ch) > 0) d++
    else if (index("}])", ch) > 0) d--
  }
}
{ T = T $0 "\n" }
END {
  C = clean(T)
  if (length(C) != length(T)) { print "bad"; exit }
  if (mode == "clean") { printf "%s", C; exit }
  m = split(chain, KEYS, ",")
  n = length(C); k1 = KEYS[1]; c1 = 0; p = 0
  for (i = 1; i <= n; i++) {
    ch = substr(C, i, 1)
    if (ch == substr(k1, 1, 1) || ch == "\"" || ch == "'") {
      l = keyat(C, i, k1)
      if (l) { c1++; if (c1 == 1) p = i + l; i += l - 1 }
    }
  }
  if (c1 == 0) { print "none"; exit }
  if (c1 > 1) { print "bad"; exit }
  for (j = 2; j <= m; j++) {
    if (substr(C, p, 1) != "{") { print "bad"; exit }
    e = objend(C, p)
    if (!e) { print "bad"; exit }
    find1(C, p + 1, e - 1, KEYS[j])
    if (CNT == 0) { print "partial"; exit }
    if (CNT > 1) { print "bad"; exit }
    p = VP
  }
  i = p
  while (i <= n && index(",}\n", substr(C, i, 1)) == 0) i++
  raw = substr(C, p, i - p); sub(/[ \t\r]+$/, "", raw)
  if (mode == "edit") { printf "%s", substr(T, 1, p - 1) F substr(T, p + length(raw)); exit }
  print "ok " raw
}
AWK

# read_cfg <file>: sets ST (none, partial, bad, ok) and VAL (the text of the floor when ST is ok) for the key chain CHAIN.
read_cfg() {
  local out
  out=$(awk -v "chain=$CHAIN" -f "$tmp/reader.awk" "$1") || refuse "cannot read $1"
  ST=${out%% *}
  VAL=""
  case "$out" in *' '*) VAL=${out#* } ;; esac
}

# Prints the fail_under value of the coverage report section, nothing when there is none: [tool.coverage.report] of pyproject.toml, or [report] of .coveragerc.
py_floor() { # py_floor <file> <toml|rc>
  awk -v which="$2" '
    /^[ \t]*\[/ { insec = (which == "toml" ? ($0 ~ /^\[tool\.coverage\.report\][ \t]*([#;].*)?$/) : ($0 ~ /^\[report\][ \t]*([#;].*)?$/)) ? 1 : 0; next }
    insec && /^fail_under[ \t]*[=:]/ { v = $0; sub(/^fail_under[ \t]*[=:][ \t]*/, "", v); sub(/[ \t]*[#;].*$/, "", v); sub(/[ \t]+$/, "", v); print v; exit }
  ' "$1"
}

# Prints how many fail_under lines the coverage report section holds.
py_count() { # py_count <file> <toml|rc>
  awk -v which="$2" '
    /^[ \t]*\[/ { insec = (which == "toml" ? ($0 ~ /^\[tool\.coverage\.report\][ \t]*([#;].*)?$/) : ($0 ~ /^\[report\][ \t]*([#;].*)?$/)) ? 1 : 0; next }
    insec && /^fail_under[ \t]*[=:]/ { n++ }
    END { print n + 0 }
  ' "$1"
}

ts_configs() { # prints each vitest, vite or jest config file that exists in the current folder
  local base ext
  for base in vitest.config vite.config jest.config; do
    for ext in js mjs cjs ts mts cts json; do
      if [ -f "$base.$ext" ]; then echo "$base.$ext"; fi
    done
  done
}

# A jest section in package.json: the "jest" key holding an object. A "jest" devDependency alone is not a section.
has_jest_section() {
  [ -f package.json ] && grep -q '"jest"[[:space:]]*:[[:space:]]*{' package.json
}
has_jest_dep() {
  [ -f package.json ] && grep -q '"jest"[[:space:]]*:' package.json
}

plain_num() { # plain_num <text>: a plain decimal literal
  case "$1" in
    '' | *[!0-9.]* | .* | *. | *.*.*) return 1 ;;
  esac
  return 0
}

positive() { # positive <number>: true when above 0
  [ "$(awk -v v="$1" 'BEGIN { print (v + 0 > 0) ? 1 : 0 }')" -eq 1 ]
}

TS_CFGS=$(ts_configs)
n_ts=$(printf '%s' "$TS_CFGS" | awk 'NF { c++ } END { print c + 0 }')
KIND=""
CHAIN=""
CHAINKEY=""
if [ "$n_ts" -eq 1 ]; then
  case "$TS_CFGS" in
    jest.config.*) KIND=jest; CHAIN="coverageThreshold,global,lines"; CHAINKEY="coverageThreshold.global.lines" ;;
    *) KIND=ts; CHAIN="thresholds,lines"; CHAINKEY="coverage.thresholds.lines" ;;
  esac
fi
has_py=0
PYCFG=""
PYK=""
if [ -f .coveragerc ]; then
  has_py=1; PYCFG=.coveragerc; PYK=rc
elif [ -f pyproject.toml ]; then
  has_py=1; PYCFG=pyproject.toml; PYK=toml
  if grep -qs '^\[coverage:' setup.cfg tox.ini; then
    refuse "a setup.cfg or tox.ini [coverage:...] section overrides pyproject.toml and gate-ratchet.sh does not read it; move the settings into .coveragerc ([report] fail_under) or [tool.coverage.report] first"
  fi
fi

# ---- classification ----
if [ "$n_ts" -eq 0 ] && [ "$has_py" -eq 0 ]; then
  nrc=2
  if [ "$mode" = check ]; then nrc=1; fi
  if has_jest_section; then
    stop "$nrc" "package.json holds a jest section, whose jest.coverageThreshold.global.lines gate-ratchet.sh does not read there; move the jest settings into a jest.config.js (coverageThreshold: { global: { lines: N } }) and remove the jest key from package.json, then run this script again"
  fi
  if has_jest_dep; then
    stop "$nrc" "package.json lists jest but there is no jest.config.* file, and this script writes a floor only into a config file it finds; create a jest.config.js (module.exports = {}) and run this script again"
  fi
  stop "$nrc" "no vitest.config.*, vite.config.*, jest.config.*, .coveragerc or pyproject.toml in $(pwd); run it from the project root"
fi
if [ "$n_ts" -gt 0 ] && [ "$has_py" -eq 1 ] && [ "$mode" = run ]; then
  refuse "this folder holds both a vitest, vite or jest config and a Python coverage config; run it from the project root of one stack"
fi
if [ "$n_ts" -gt 1 ]; then
  refuse "more than one vitest, vite or jest config file ($(printf '%s' "$TS_CFGS" | tr '\n' ' ')); only one is read, so keep one before a floor is recorded"
fi
if [ -n "$(ls vitest.workspace.* 2> /dev/null)" ]; then
  refuse "a vitest.workspace.* file replaces the test projects and the floor cannot be placed; merge it into the vitest config first"
fi

# ---- check mode ----
if [ "$mode" = check ]; then
  if [ "$n_ts" -eq 1 ]; then
    read_cfg "$TS_CFGS"
    case "$ST" in
      ok) ;;
      none | partial) stop 1 "$TS_CFGS holds no line coverage floor ($CHAINKEY); run: bash scripts/set-coverage-floor.sh" ;;
      *) stop 2 "$TS_CFGS holds $CHAINKEY in a shape this script cannot read (a repeated key or a value that is not an object); fix it by hand" ;;
    esac
    plain_num "$VAL" || stop 2 "$TS_CFGS holds $CHAINKEY as '$VAL', which is not a plain number; fix it by hand"
    positive "$VAL" || stop 1 "$TS_CFGS holds a line coverage floor of 0 ($CHAINKEY); run: bash scripts/set-coverage-floor.sh"
  fi
  if [ "$has_py" -eq 1 ]; then
    v=$(py_floor "$PYCFG" "$PYK")
    plain_num "$v" || stop 1 "$PYCFG holds no fail_under under the coverage report section; run: bash scripts/set-coverage-floor.sh"
    [ "$(py_count "$PYCFG" "$PYK")" -eq 1 ] || stop 2 "$PYCFG holds fail_under more than once under the coverage report section; keep one"
    positive "$v" || stop 1 "$PYCFG holds a fail_under of 0; run: bash scripts/set-coverage-floor.sh"
  fi
  exit 0
fi

# ---- run mode: find the one place to write before running anything slow ----
if [ "$n_ts" -eq 1 ]; then
  CFG=$TS_CFGS
  case "$CFG" in
    *.json) refuse "$CFG is read by this script (--check works) but never edited, because it edits only JS and TS configs; convert it to a jest.config.js (module.exports = { ... }), delete the JSON file and run again, or set $CHAINKEY by hand" ;;
  esac
  read_cfg "$CFG"
  case "$ST" in
    bad) refuse "$CFG holds $CHAINKEY in a shape this script cannot edit (a repeated key or a value that is not an object); set it by hand and run again" ;;
    partial) refuse "$CFG has the object but no plain $CHAINKEY; set $CHAINKEY by hand and run again" ;;
    ok)
      plain_num "$VAL" || refuse "$CFG holds $CHAINKEY as '$VAL', which is not a plain number; set it by hand and run again"
      PLACE=replace
      ;;
    none)
      # Counts and the insertion line come from the comment-blanked copy (same lines), so a commented-out opener is never counted or written after.
      awk -v mode=clean -v chain="$CHAIN" -f "$tmp/reader.awk" "$CFG" > "$tmp/clean.cfg" || refuse "cannot read $CFG"
      if [ "$KIND" = jest ]; then
        nopen=$(grep -c -E '^[[:space:]]*(module\.exports[[:space:]]*=|export[[:space:]]+default|(const|let|var)[[:space:]]+[A-Za-z_]+(:[^=]*)?[[:space:]]*=)[[:space:]]*\{[[:space:]]*$' "$tmp/clean.cfg")
        [ "$nopen" -eq 1 ] || refuse "$CFG has no single 'module.exports = {' or 'export default {' line to add coverageThreshold to; add coverageThreshold: { global: { lines: N } } is not done by hand, so put the object opener on one line and run again ($CHAINKEY)"
        PLACE=in-jest
      else
        ncov=$(grep -c '^[[:space:]]*coverage[[:space:]]*:' "$tmp/clean.cfg")
        ntest=$(grep -c '^[[:space:]]*test[[:space:]]*:[[:space:]]*{[[:space:]]*$' "$tmp/clean.cfg")
        if [ "$ncov" -ge 1 ]; then
          ncovb=$(grep -c '^[[:space:]]*coverage[[:space:]]*:[[:space:]]*{[[:space:]]*$' "$tmp/clean.cfg")
          if [ "$ncov" -ne 1 ] || [ "$ncovb" -ne 1 ]; then refuse "$CFG has a coverage key that is not a single 'coverage: {' line, so there is no single place for the floor"; fi
          PLACE=in-coverage
        else
          [ "$ntest" -eq 1 ] || refuse "$CFG has no 'coverage: {' block and not exactly one 'test: {' line to add one to; add coverage: { provider: 'v8' } and run again"
          PLACE=in-test
        fi
      fi
      ;;
    *) refuse "internal error: unknown reader state $ST" ;;
  esac
else
  KIND=py
  CFG=$PYCFG
  if [ "$PYK" = toml ]; then secre='^\[tool\.coverage\.report\][[:space:]]*\([#;].*\)\{0,1\}$'; else secre='^\[report\][[:space:]]*\([#;].*\)\{0,1\}$'; fi
  nsec=$(grep -c "$secre" "$CFG")
  nfu=$(grep -v '^[[:space:]]*[#;]' "$CFG" | grep -c 'fail_under')
  if [ "$nsec" -gt 1 ]; then refuse "$CFG has $nsec coverage report sections"; fi
  if [ "$nsec" -eq 0 ]; then
    [ "$nfu" -eq 0 ] || refuse "$CFG mentions fail_under outside a coverage report section, so there is no single place for the floor"
    PLACE=append
  else
    cur=$(py_floor "$CFG" "$PYK")
    if [ -n "$cur" ]; then
      if ! plain_num "$cur" || [ "$nfu" -ne 1 ]; then refuse "$CFG has a fail_under that is not one plain number under the coverage report section; set it by hand and run again"; fi
      PLACE=replace
    else
      [ "$nfu" -eq 0 ] || refuse "$CFG mentions fail_under outside the coverage report section, so there is no single place for the floor"
      PLACE=in-section
    fi
  fi
fi

# ---- measure ----
log="$tmp/run.log"
measured=""
if [ "$KIND" = ts ] || [ "$KIND" = jest ]; then
  command -v pnpm > /dev/null 2>&1 || refuse "pnpm is not installed, so the tests cannot run with coverage"
  rc=0
  if [ "$KIND" = ts ]; then
    pnpm exec vitest --run --coverage --coverage.reporter=json-summary "--coverage.reportsDirectory=$tmp/cov" --coverage.thresholds.lines=0 > "$log" 2>&1 || rc=$?
  else
    pnpm exec jest --coverage --coverageReporters=json-summary "--coverageDirectory=$tmp/cov" '--coverageThreshold={}' > "$log" 2>&1 || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    tail -n 20 "$log" >&2
    refuse "the tests failed or did not run with coverage (exit $rc, tail above); fix them and run again. Install @vitest/coverage-v8 at the installed vitest version when it is missing"
  fi
  [ -f "$tmp/cov/coverage-summary.json" ] || refuse "the test run wrote no coverage-summary.json, so the line coverage cannot be read"
  command -v node > /dev/null 2>&1 || refuse "node is not installed, so the coverage summary cannot be read"
  measured=$(node -e 'try { const t = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).total; const p = t.lines.pct; if (typeof p === "number" && Number.isFinite(p) && p >= 0) console.log(String(p)); } catch (e) {}' "$tmp/cov/coverage-summary.json")
else
  if [ -f .venv/bin/activate ]; then
    set +u
    . .venv/bin/activate
    set -u
  fi
  [ -f scripts/py-test-dirs.sh ] || refuse "scripts/py-test-dirs.sh is missing, so the test folders cannot be resolved; restore it with templatecentral:migrate"
  dirs=$(bash scripts/py-test-dirs.sh) || refuse "scripts/py-test-dirs.sh found no test folder (message above)"
  darr=()
  while IFS= read -r w; do
    if [ -n "$w" ]; then darr+=("$w"); fi
  done < <(printf '%s\n' "$dirs" | tr ' ' '\n')
  [ "${#darr[@]}" -gt 0 ] || refuse "scripts/py-test-dirs.sh printed no test folder"
  rc=0
  python -m pytest "${darr[@]}" --cov=src "--cov-report=json:$tmp/cov.json" --cov-fail-under=0 -q > "$log" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    tail -n 20 "$log" >&2
    refuse "pytest failed or did not run with coverage (exit $rc, tail above); fix the tests and run again. pytest-cov must be installed"
  fi
  [ -f "$tmp/cov.json" ] || refuse "pytest wrote no coverage JSON, so the line coverage cannot be read"
  measured=$(python -I -c 'import json, sys
try:
    p = json.load(open(sys.argv[1]))["totals"]["percent_covered"]
    if isinstance(p, (int, float)) and not isinstance(p, bool) and p >= 0:
        print(repr(float(p)) if isinstance(p, float) else p)
except Exception:
    pass' "$tmp/cov.json")
fi
plain_num "$measured" || refuse "the measured coverage is not a plain number ($measured), so no floor is written"

floor_new=$(awk -v m="$measured" -v t="$TARGET" 'BEGIN { f = int(m + 0); if (f > t) f = t; print f }')
[ "$floor_new" -ge 1 ] || refuse "the measured line coverage is $measured%, below 1%, so no floor can be recorded; add tests and run again"

# ---- write: never lower an existing floor ----
if [ "$KIND" = py ]; then
  cur=$(py_floor "$CFG" "$PYK")
else
  read_cfg "$CFG"
  cur=""
  if [ "$ST" = ok ]; then cur=$VAL; fi
fi
if [ -n "$cur" ]; then
  if [ "$(awk -v c="$cur" -v f="$floor_new" 'BEGIN { print (c + 0 >= f + 0) ? 1 : 0 }')" -eq 1 ]; then
    echo "Coverage floor unchanged: the existing $cur is at or above $floor_new (measured $measured)"
    exit 0
  fi
fi

out="$tmp/new.cfg"
case "$KIND:$PLACE" in
  ts:replace | jest:replace)
    awk -v "chain=$CHAIN" -v mode=edit -v "F=$floor_new" -f "$tmp/reader.awk" "$CFG" > "$out" || refuse "cannot edit $CFG"
    ;;
  jest:in-jest)
    ln=$(awk '/^[ \t]*(module\.exports[ \t]*=|export[ \t]+default|(const|let|var)[ \t]+[A-Za-z_]+(:[^=]*)?[ \t]*=)[ \t]*\{[ \t]*$/ { print NR; exit }' "$tmp/clean.cfg")
    awk -v f="$floor_new" -v ln="$ln" '{ print } NR == ln { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  coverageThreshold: { global: { lines: " f " } }," }' "$CFG" > "$out"
    ;;
  ts:in-coverage)
    ln=$(awk '/^[ \t]*coverage[ \t]*:[ \t]*\{[ \t]*$/ { print NR; exit }' "$tmp/clean.cfg")
    awk -v f="$floor_new" -v ln="$ln" '{ print } NR == ln { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  thresholds: { lines: " f " }," }' "$CFG" > "$out"
    ;;
  ts:in-test)
    ln=$(awk '/^[ \t]*test[ \t]*:[ \t]*\{[ \t]*$/ { print NR; exit }' "$tmp/clean.cfg")
    awk -v f="$floor_new" -v ln="$ln" '{ print } NR == ln { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  coverage: {"; print ind "    thresholds: { lines: " f " },"; print ind "  },"; }' "$CFG" > "$out"
    ;;
  py:replace)
    awk -v f="$floor_new" -v which="$PYK" '/^[ \t]*\[/ { insec = (which == "toml" ? ($0 ~ /^\[tool\.coverage\.report\][ \t]*([#;].*)?$/) : ($0 ~ /^\[report\][ \t]*([#;].*)?$/)) ? 1 : 0 } insec && !done && /^fail_under[ \t]*[=:]/ { print "fail_under = " f; done = 1; next } { print }' "$CFG" > "$out"
    ;;
  py:in-section)
    awk -v f="$floor_new" -v which="$PYK" '{ print } !done && (which == "toml" ? ($0 ~ /^\[tool\.coverage\.report\][ \t]*([#;].*)?$/) : ($0 ~ /^\[report\][ \t]*([#;].*)?$/)) { print "fail_under = " f; done = 1 }' "$CFG" > "$out"
    ;;
  py:append)
    if [ "$PYK" = toml ]; then hdr='[tool.coverage.report]'; else hdr='[report]'; fi
    { cat "$CFG"; printf '\n%s\nfail_under = %s\n' "$hdr" "$floor_new"; } > "$out"
    ;;
  *) refuse "internal error: no write plan for $KIND:$PLACE" ;;
esac
# A write that does not read back as exactly F is dropped whole.
if [ "$KIND" = py ]; then
  back=$(py_floor "$out" "$PYK")
else
  back=$(awk -v "chain=$CHAIN" -f "$tmp/reader.awk" "$out") || back=""
  case "$back" in 'ok '*) back=${back#ok } ;; *) back="" ;; esac
fi
[ "$back" = "$floor_new" ] || refuse "the edit of $CFG did not read back as a floor of $floor_new (got '$back'), so nothing was written; set the floor by hand"
cp -- "$out" "$CFG" || refuse "cannot write $CFG"
echo "Coverage floor set at adoption (review): $floor_new, measured $measured"
echo "  written to $CFG; 80 is the target, the floor starts at the measured coverage and may only rise. Commit it with the adoption."
