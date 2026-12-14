#!/usr/bin/env bash
# Usage: bash scripts/set-coverage-floor.sh [--check]
# Run once at adoption. Runs the project's tests once with coverage, computes F = min(80, floor(measured line coverage)) and writes F into the project's own coverage config, where gate-ratchet.sh already reads it as a floor that may only rise:
#   vitest or vite config: coverage.thresholds.lines          jest.config.*: coverageThreshold.global.lines
#   Python: fail_under under [report] in .coveragerc when one exists, else under [tool.coverage.report] in pyproject.toml
# An existing floor at or above F is kept (a value above 80 stays); a lower one is raised to F; nothing is ever lowered. It prints "Coverage floor set at adoption (review): F, measured L" for the adoption PR.
# Exit 2 with a message, and nothing written, when it cannot measure or cannot find exactly one place to write. The agent never picks the number.
# --check reads no tests: it exits 0 when the config holds a line floor above 0, 1 when it holds none, 2 when the config cannot be read. check-shared-gates.sh calls it before the pre-push coverage check.
# Will not catch (documented limits, one per line):
# - a floor written in a comment or a string: the first lines value after the thresholds key is read, line by line; a second lines key in that block, or a second fail_under in the report section, exits 2
# - a config that is not one plain vitest, vite or jest file, or one pyproject.toml or .coveragerc: it refuses and the floor is set by hand
# - the pythonpath setting is read only from [tool.pytest.ini_options] in pyproject.toml, as plain strings (see py_pythonpath below); it is exported as PYTHONPATH for the coverage run
# - a vitest.workspace file, a setup.cfg or tox.ini [coverage:] section, or a jest key in package.json: these are not read
set -uo pipefail

mode=run
case "${1:-}" in
  '') ;;
  --check) mode=check ;;
  *) echo "usage: set-coverage-floor.sh [--check]" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || { echo "usage: set-coverage-floor.sh [--check]" >&2; exit 2; }

TARGET=80
tmp=$(mktemp -d "${TMPDIR:-/tmp}/set-coverage-floor.XXXXXX") || { echo "set-coverage-floor: cannot create a temporary folder" >&2; exit 2; }
trap 'rm -rf "$tmp"' EXIT

stop() { echo "set-coverage-floor: $2" >&2; exit "$1"; }
refuse() { stop 2 "$1"; }

plain_num() { case "$1" in '' | *[!0-9.]* | .* | *. | *.*.*) return 1 ;; esac; }
positive() { [ "$(awk -v v="$1" 'BEGIN { print (v + 0 > 0) ? 1 : 0 }')" -eq 1 ]; }

# py_pythonpath: the folders of [tool.pytest.ini_options] pythonpath in pyproject.toml, as absolute paths joined with ":". Prints nothing when the project declares none. pytest reads the same key itself; the scripts also export it as PYTHONPATH so the tests, the coverage run and the pytest versions below 7 all resolve imports the same way, whatever folder the script runs from. Exit 1 with a message when an entry is not a plain relative folder (absolute path, "..", symlink); an entry that is not a folder yet is skipped, as pytest does.
# Will not catch: a pythonpath key that is not a plain string or array of plain strings on its own lines, a comment inside the array that holds a quote, or a setting kept in pytest.ini, tox.ini or setup.cfg (set it in pyproject.toml).
py_pythonpath() {
  [ -f pyproject.toml ] || return 0
  local entries e out=
  entries=$(awk '
    /^[ \t]*\[/ && !inarr { insec = ($0 ~ /^\[tool\.pytest\.ini_options\][ \t]*(#.*)?$/) ? 1 : 0; next }
    insec && !inarr && /^pythonpath[ \t]*=/ { inarr = 1; sub(/^pythonpath[ \t]*=[ \t]*/, "") }
    inarr {
      line = $0; sub(/[ \t]#.*$/, "", line)
      buf = buf " " line
      if (buf ~ /^[ \t]*\[/) { if (buf ~ /\]/) { inarr = 0; done = 1 } } else { inarr = 0; done = 1 }
    }
    done { exit }
    END {
      while (match(buf, /"[^"]*"|'"'"'[^'"'"']*'"'"'/)) { print substr(buf, RSTART + 1, RLENGTH - 2); buf = substr(buf, RSTART + RLENGTH) }
    }
  ' pyproject.toml) || return 1
  while IFS= read -r e; do
    [ -n "$e" ] || continue
    case "$e" in
      /* | .. | ../* | */.. | */../* | -* | *:*) echo "pythonpath entry '$e' in pyproject.toml must be a relative folder inside the project, without '..' or ':'" >&2; return 1 ;;
    esac
    if [ -L "$e" ]; then echo "pythonpath entry '$e' in pyproject.toml is a symlink; use a real folder of the project" >&2; return 1; fi
    [ -d "$e" ] || continue
    out="$out${out:+:}$PWD/${e#./}"
  done < <(printf '%s\n' "$entries")
  printf '%s\n' "$out"
}

# ts_floor <file> <anchor> [new]: the first "lines: N" after the anchor key (thresholds, coverageThreshold) on a line that is not a comment. Prints the value, or with a new value prints the edited file. Prints nothing when there is none.
ts_floor() {
  awk -v anchor="$2" -v F="${3:-}" '
    { line = $0; t = line; sub(/^[ \t]+/, "", t) }
    t ~ /^(\/\/|\/\*|\*)/ { if (F != "") print line; next }
    index(line, anchor) { seen = 1 }
    seen && !done && match(line, /lines["'"'"']?[ \t]*:[ \t]*[0-9.]+/) {
      m = substr(line, RSTART, RLENGTH); v = m; sub(/^lines[^:]*:[ \t]*/, "", v)
      done = 1
      if (F != "") { sub(/[0-9.]+$/, F, m); line = substr(line, 1, RSTART - 1) m substr(line, RSTART + RLENGTH) } else { print v; exit }
    }
    F != "" { print line }
  ' "$1"
}

# py_floor <file> <toml|rc>: the fail_under value of the coverage report section, nothing when there is none.
py_floor() {
  awk -v which="$2" '
    /^[ \t]*\[/ { insec = (which == "toml" ? ($0 ~ /^\[tool\.coverage\.report\][ \t]*([#;].*)?$/) : ($0 ~ /^\[report\][ \t]*([#;].*)?$/)) ? 1 : 0; next }
    insec && /^fail_under[ \t]*[=:]/ { v = $0; sub(/^fail_under[ \t]*[=:][ \t]*/, "", v); sub(/[ \t]*[#;].*$/, "", v); print v; exit }
  ' "$1"
}

# ts_count <file> <anchor>: how many lines keys the thresholds block holds, from the anchor line to the brace that closes it.
ts_count() {
  awk -v anchor="$2" '
    { t = $0; sub(/^[ \t]+/, "", t) }
    t ~ /^(\/\/|\/\*|\*)/ { next }
    !seen && index($0, anchor) { seen = 1 }
    seen {
      c = $0; n += gsub(/lines["\047]?[ \t]*:/, "", c)
      o = $0; opens = gsub(/\{/, "", o); o = $0; closes = gsub(/\}/, "", o)
      if (opens > 0) started = 1
      depth += opens - closes
      if (started && depth <= 0) exit
    }
    END { print n + 0 }
  ' "$1"
}

# py_count <file> <toml|rc>: how many fail_under keys the coverage report section holds.
py_count() {
  awk -v which="$2" '
    /^[ \t]*\[/ { insec = (which == "toml" ? ($0 ~ /^\[tool\.coverage\.report\][ \t]*([#;].*)?$/) : ($0 ~ /^\[report\][ \t]*([#;].*)?$/)) ? 1 : 0; next }
    insec && /^fail_under[ \t]*[=:]/ { n++ }
    END { print n + 0 }
  ' "$1"
}

# ---- find the one config ----
cfgs=""
n=0
for base in vitest.config vite.config jest.config; do
  for ext in js mjs cjs ts mts cts json; do
    if [ -f "$base.$ext" ]; then cfgs="$cfgs $base.$ext"; n=$((n + 1)); fi
  done
done
cfgs=${cfgs# }
KIND=""
if [ "$n" -gt 1 ]; then refuse "more than one vitest, vite or jest config file ($cfgs); keep one before a floor is recorded"; fi
if [ "$n" -eq 1 ]; then
  CFG=$cfgs
  case "$CFG" in
    jest.config.*) KIND=jest; ANCHOR=coverageThreshold; CHAINKEY="coverageThreshold.global.lines" ;;
    *) KIND=ts; ANCHOR=thresholds; CHAINKEY="coverage.thresholds.lines" ;;
  esac
  if [ -f .coveragerc ] || [ -f pyproject.toml ]; then refuse "this folder holds both a JS config and a Python coverage config; run it from the project root of one stack"; fi
elif [ -f .coveragerc ]; then
  KIND=py; CFG=.coveragerc; PYK=rc
elif [ -f pyproject.toml ]; then
  KIND=py; CFG=pyproject.toml; PYK=toml
fi
if [ -z "$KIND" ]; then
  nrc=2
  if [ "$mode" = check ]; then nrc=1; fi
  stop "$nrc" "no vitest.config.*, vite.config.*, jest.config.* (a jest key in package.json is not read), .coveragerc or pyproject.toml in $(pwd); run it from the project root"
fi

# ---- check mode ----
if [ "$mode" = check ]; then
  if [ "$KIND" = py ]; then
    [ "$(py_count "$CFG" "$PYK")" -le 1 ] || stop 2 "$CFG holds fail_under more than once under the coverage report section; keep one"
    v=$(py_floor "$CFG" "$PYK")
    plain_num "$v" || stop 1 "$CFG holds no fail_under under the coverage report section; run: bash scripts/set-coverage-floor.sh"
  else
    [ "$(ts_count "$CFG" "$ANCHOR")" -le 1 ] || stop 2 "$CFG holds $CHAINKEY more than once; keep one"
    v=$(ts_floor "$CFG" "$ANCHOR")
    plain_num "$v" || stop 1 "$CFG holds no line coverage floor ($CHAINKEY); run: bash scripts/set-coverage-floor.sh"
  fi
  positive "$v" || stop 1 "$CFG holds a line coverage floor of 0; run: bash scripts/set-coverage-floor.sh"
  exit 0
fi

# ---- run mode: find the one place to write before running anything slow ----
if [ "$KIND" = py ]; then
  if [ "$PYK" = toml ]; then secre='^\[tool\.coverage\.report\][[:space:]]*\([#;].*\)\{0,1\}$'; else secre='^\[report\][[:space:]]*\([#;].*\)\{0,1\}$'; fi
  nsec=$(grep -c "$secre" "$CFG")
  nfu=$(grep -v '^[[:space:]]*[#;]' "$CFG" | grep -c 'fail_under')
  [ "$nsec" -le 1 ] || refuse "$CFG has $nsec coverage report sections"
  [ "$(py_count "$CFG" "$PYK")" -le 1 ] || refuse "$CFG holds fail_under more than once under the coverage report section; keep one"
  cur=$(py_floor "$CFG" "$PYK")
  if [ "$nsec" -eq 0 ]; then
    [ "$nfu" -eq 0 ] || refuse "$CFG mentions fail_under outside a coverage report section, so there is no single place for the floor"
    PLACE=append
  elif [ -n "$cur" ]; then
    { plain_num "$cur" && [ "$nfu" -eq 1 ]; } || refuse "$CFG has a fail_under that is not one plain number under the coverage report section; set it by hand and run again"
    PLACE=replace
  else
    [ "$nfu" -eq 0 ] || refuse "$CFG mentions fail_under outside the coverage report section, so there is no single place for the floor"
    PLACE=in-section
  fi
else
  case "$CFG" in
    *.json) refuse "$CFG is never edited, because this script edits only JS and TS configs; set $CHAINKEY by hand" ;;
  esac
  [ "$(ts_count "$CFG" "$ANCHOR")" -le 1 ] || refuse "$CFG holds $CHAINKEY more than once; keep one"
  cur=$(ts_floor "$CFG" "$ANCHOR")
  if [ -n "$cur" ]; then
    plain_num "$cur" || refuse "$CFG holds $CHAINKEY as '$cur', which is not a plain number; set it by hand and run again"
    PLACE=replace
  elif [ "$KIND" = jest ]; then
    [ "$(grep -c -E '^[[:space:]]*(module\.exports[[:space:]]*=|export[[:space:]]+default|(const|let|var)[[:space:]]+[A-Za-z_]+(:[^=]*)?[[:space:]]*=)[[:space:]]*\{[[:space:]]*$' "$CFG")" -eq 1 ] || refuse "$CFG has no single 'module.exports = {' or 'export default {' line to add coverageThreshold to; set $CHAINKEY by hand"
    PLACE=in-jest
  else
    if [ "$(grep -c '^[[:space:]]*coverage[[:space:]]*:[[:space:]]*{[[:space:]]*$' "$CFG")" -eq 1 ]; then
      PLACE=in-coverage
    else
      [ "$(grep -c '^[[:space:]]*coverage[[:space:]]*:' "$CFG")" -eq 0 ] && [ "$(grep -c '^[[:space:]]*test[[:space:]]*:[[:space:]]*{[[:space:]]*$' "$CFG")" -eq 1 ] || refuse "$CFG has no single 'coverage: {' or 'test: {' line to add the floor to; set $CHAINKEY by hand"
      PLACE=in-test
    fi
  fi
fi

# ---- measure ----
log="$tmp/run.log"
measured=""
if [ "$KIND" != py ]; then
  command -v pnpm > /dev/null 2>&1 || refuse "pnpm is not installed, so the tests cannot run with coverage"
  rc=0
  if [ "$KIND" = ts ]; then
    pnpm exec vitest --run --coverage --coverage.reporter=json-summary "--coverage.reportsDirectory=$tmp/cov" --coverage.thresholds.lines=0 --coverage.thresholds.branches=0 > "$log" 2>&1 || rc=$?
  else
    pnpm exec jest --coverage --coverageReporters=json-summary "--coverageDirectory=$tmp/cov" '--coverageThreshold={}' > "$log" 2>&1 || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    tail -n 20 "$log" >&2
    refuse "the tests failed or did not run with coverage (exit $rc, tail above); fix them and run again. Install @vitest/coverage-v8 at the installed vitest version when it is missing"
  fi
  [ -f "$tmp/cov/coverage-summary.json" ] || refuse "the test run wrote no coverage-summary.json, so the line coverage cannot be read"
  command -v node > /dev/null 2>&1 || refuse "node is not installed, so the coverage summary cannot be read"
  measured=$(node -e 'try { const p = JSON.parse(require("fs").readFileSync(process.argv[1], "utf8")).total.lines.pct; if (typeof p === "number" && Number.isFinite(p) && p >= 0) console.log(String(p)); } catch (e) {}' "$tmp/cov/coverage-summary.json")
else
  if [ -f .venv/bin/activate ]; then
    set +u
    . .venv/bin/activate
    set -u
  fi
  pp=$(py_pythonpath) || refuse "fix the pythonpath setting in pyproject.toml (message above)"
  if [ -n "$pp" ]; then export PYTHONPATH="$pp${PYTHONPATH:+:$PYTHONPATH}"; fi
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
    if grep -q "No module named" "$log"; then echo "set-coverage-floor: a module could not be imported. When the project imports from a subfolder (tests run as 'cd src && pytest'), declare it once in pyproject.toml: [tool.pytest.ini_options] pythonpath = [\"src\"]" >&2; fi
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
if [ -n "$cur" ] && [ "$(awk -v c="$cur" -v f="$floor_new" 'BEGIN { print (c + 0 >= f + 0) ? 1 : 0 }')" -eq 1 ]; then
  echo "Coverage floor unchanged: the existing $cur is at or above $floor_new (measured $measured)"
  exit 0
fi

out="$tmp/new.cfg"
case "$KIND:$PLACE" in
  ts:replace | jest:replace) ts_floor "$CFG" "$ANCHOR" "$floor_new" > "$out" ;;
  jest:in-jest)
    awk -v f="$floor_new" '{ print } !done && /^[ \t]*(module\.exports[ \t]*=|export[ \t]+default|(const|let|var)[ \t]+[A-Za-z_]+(:[^=]*)?[ \t]*=)[ \t]*\{[ \t]*$/ { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  coverageThreshold: { global: { lines: " f " } },"; done = 1 }' "$CFG" > "$out"
    ;;
  ts:in-coverage)
    awk -v f="$floor_new" '{ print } !done && /^[ \t]*coverage[ \t]*:[ \t]*\{[ \t]*$/ { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  thresholds: { lines: " f " },"; done = 1 }' "$CFG" > "$out"
    ;;
  ts:in-test)
    awk -v f="$floor_new" '{ print } !done && /^[ \t]*test[ \t]*:[ \t]*\{[ \t]*$/ { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  coverage: {"; print ind "    thresholds: { lines: " f " },"; print ind "  },"; done = 1 }' "$CFG" > "$out"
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
if [ "$KIND" = py ]; then back=$(py_floor "$out" "$PYK"); else back=$(ts_floor "$out" "$ANCHOR"); fi
[ "$back" = "$floor_new" ] || refuse "the edit of $CFG did not read back as a floor of $floor_new (got '$back'), so nothing was written; set the floor by hand"
cp -- "$out" "$CFG" || refuse "cannot write $CFG"
echo "Coverage floor set at adoption (review): $floor_new, measured $measured"
echo "  written to $CFG; 80 is the target, the floor starts at the measured coverage and may only rise. Commit it with the adoption."
