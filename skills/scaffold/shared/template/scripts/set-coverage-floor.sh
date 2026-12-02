#!/usr/bin/env bash
# Usage: bash scripts/set-coverage-floor.sh [--check]
# Run once at adoption. Runs the project's tests once with coverage, computes F = min(80, floor(measured line coverage)) and writes F into the project's own coverage config, where gate-ratchet.sh already reads it as a floor that may only rise:
#   vitest or vite config: coverage.thresholds.lines          Python: fail_under under [tool.coverage.report] in pyproject.toml
# An existing floor at or above F is kept (a value above 80 stays); a lower one is raised to F; nothing is ever lowered. It prints "Coverage floor set at adoption (review): F, measured L" for the adoption PR.
# Exit 2 with a message, and nothing written, when it cannot measure or cannot find exactly one place to write. The agent never picks the number.
# --check reads no tests: it exits 0 when the config holds a line floor above 0, 1 when it holds none, 2 when the config cannot be read. check-shared-gates.sh calls it before the pre-push coverage check.
set -uo pipefail

mode=run
case "${1:-}" in
  '') ;;
  --check) mode=check ;;
  *) echo "usage: set-coverage-floor.sh [--check]" >&2; exit 2 ;;
esac
[ "$#" -le 1 ] || { echo "usage: set-coverage-floor.sh [--check]" >&2; exit 2; }

SOH=$(printf '\001')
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

# Prints the existing line floor of a vitest or vite config, nothing when there is none. The file is read as one line so a multi-line thresholds object counts.
ts_floor() { # ts_floor <file>
  tr '\n' "$SOH" < "$1" | sed -n "s/.*thresholds[^{]*{\\([^}]*[^A-Za-z_]\\)\\{0,1\\}['\"]\\{0,1\\}lines['\"]\\{0,1\\}[[:space:]]*:[[:space:]]*\\([0-9][0-9.]*\\).*/\\2/p"
}

# Prints the fail_under value of the [tool.coverage.report] section, nothing when there is none.
py_floor() { # py_floor <file>
  awk '
    /^\[/ { insec = ($0 ~ /^\[tool\.coverage\.report\][[:space:]]*(#.*)?$/) ? 1 : 0; next }
    insec && /^fail_under[[:space:]]*=/ { v = $0; sub(/^fail_under[[:space:]]*=[[:space:]]*/, "", v); sub(/[[:space:]]*(#.*)?$/, "", v); print v; exit }
  ' "$1"
}

ts_configs() { # prints each vitest or vite config file that exists in the current folder
  local base ext
  for base in vitest.config vite.config; do
    for ext in js mjs cjs ts mts cts json; do
      if [ -f "$base.$ext" ]; then echo "$base.$ext"; fi
    done
  done
}

has_jest() {
  local f
  for f in jest.config.*; do
    [ -e "$f" ] && return 0
  done
  [ -f package.json ] && grep -q '"jest"' package.json
}

plain_num() { # plain_num <text>: a plain decimal literal
  case "$1" in
    '' | *[!0-9.]* | .* | *. | *.*.*) return 1 ;;
  esac
  return 0
}

TS_CFGS=$(ts_configs)
n_ts=$(printf '%s' "$TS_CFGS" | awk 'NF { c++ } END { print c + 0 }')
has_py=0
[ -f pyproject.toml ] && has_py=1

# ---- classification ----
if [ "$n_ts" -eq 0 ] && [ "$has_py" -eq 0 ]; then
  nrc=2
  if [ "$mode" = check ]; then nrc=1; fi
  if has_jest; then
    stop "$nrc" "this project runs jest, whose coverage thresholds gate-ratchet.sh does not read, so a floor cannot be recorded or protected; move the tests to vitest with a vitest.config.* file (see the migrate adopt-install step for test:ci), then run this script again"
  fi
  stop "$nrc" "no vitest.config.*, vite.config.* or pyproject.toml in $(pwd); run it from the project root"
fi
if [ "$n_ts" -gt 0 ] && [ "$has_py" -eq 1 ] && [ "$mode" = run ]; then
  refuse "this folder holds both a vitest or vite config and a pyproject.toml; run it from the project root of one stack"
fi
if [ "$n_ts" -gt 1 ]; then
  refuse "more than one vitest or vite config file ($(printf '%s' "$TS_CFGS" | tr '\n' ' ')); only one is read, so keep one before a floor is recorded"
fi
if [ -n "$(ls vitest.workspace.* 2> /dev/null)" ]; then
  refuse "a vitest.workspace.* file replaces the test projects and the floor cannot be placed; merge it into the vitest config first"
fi

# ---- check mode ----
if [ "$mode" = check ]; then
  if [ "$n_ts" -eq 1 ]; then
    v=$(ts_floor "$TS_CFGS")
    plain_num "$v" || stop 1 "$TS_CFGS holds no line coverage floor (coverage.thresholds.lines); run: bash scripts/set-coverage-floor.sh"
    [ "$(awk -v v="$v" 'BEGIN { print (v + 0 > 0) ? 1 : 0 }')" -eq 1 ] || stop 1 "$TS_CFGS holds a line coverage floor of 0; run: bash scripts/set-coverage-floor.sh"
  fi
  if [ "$has_py" -eq 1 ]; then
    v=$(py_floor pyproject.toml)
    plain_num "$v" || stop 1 "pyproject.toml holds no fail_under under [tool.coverage.report]; run: bash scripts/set-coverage-floor.sh"
    [ "$(awk -v v="$v" 'BEGIN { print (v + 0 > 0) ? 1 : 0 }')" -eq 1 ] || stop 1 "pyproject.toml holds a fail_under of 0; run: bash scripts/set-coverage-floor.sh"
  fi
  exit 0
fi

# ---- run mode: find the one place to write before running anything slow ----
if [ "$n_ts" -eq 1 ]; then
  KIND=ts
  CFG=$TS_CFGS
  case "$CFG" in
    *.json) refuse "$CFG is JSON, which this script does not edit; put the coverage settings in a vitest.config.ts first" ;;
  esac
  nthr=$(tr '\n' "$SOH" < "$CFG" | grep -o 'thresholds' | awk 'END { print NR }')
  ncov=$(grep -c '^[[:space:]]*coverage[[:space:]]*:' "$CFG")
  ntest=$(grep -c '^[[:space:]]*test[[:space:]]*:[[:space:]]*{[[:space:]]*$' "$CFG")
  if [ "$nthr" -gt 1 ]; then refuse "$CFG has $nthr thresholds keys, so there is no single place for the floor"; fi
  if [ "$nthr" -eq 1 ]; then
    [ -n "$(ts_floor "$CFG")" ] || refuse "$CFG has a thresholds object without a plain lines number; set coverage.thresholds.lines by hand and run again"
    PLACE=replace
  elif [ "$ncov" -ge 1 ]; then
    ncovb=$(grep -c '^[[:space:]]*coverage[[:space:]]*:[[:space:]]*{[[:space:]]*$' "$CFG")
    if [ "$ncov" -ne 1 ] || [ "$ncovb" -ne 1 ]; then refuse "$CFG has a coverage key that is not a single 'coverage: {' line, so there is no single place for the floor"; fi
    PLACE=in-coverage
  else
    [ "$ntest" -eq 1 ] || refuse "$CFG has no 'coverage: {' block and not exactly one 'test: {' line to add one to; add coverage: { provider: 'v8' } and run again"
    PLACE=in-test
  fi
else
  KIND=py
  CFG=pyproject.toml
  if [ -f .coveragerc ] || grep -qs '^\[coverage:' setup.cfg tox.ini; then
    refuse "a .coveragerc, setup.cfg or tox.ini coverage section would override pyproject.toml, and the ratchet reads only pyproject.toml; move the settings into [tool.coverage.report] first"
  fi
  nsec=$(grep -c '^\[tool\.coverage\.report\][[:space:]]*\(#.*\)\{0,1\}$' "$CFG")
  nfu=$(grep -c 'fail_under' "$CFG")
  if [ "$nsec" -gt 1 ]; then refuse "$CFG has $nsec [tool.coverage.report] sections"; fi
  if [ "$nsec" -eq 0 ]; then
    [ "$nfu" -eq 0 ] || refuse "$CFG mentions fail_under outside a [tool.coverage.report] section, so there is no single place for the floor"
    PLACE=append
  else
    cur=$(py_floor "$CFG")
    if [ -n "$cur" ]; then
      if ! plain_num "$cur" || [ "$nfu" -ne 1 ]; then refuse "$CFG has a fail_under that is not one plain number under [tool.coverage.report]; set it by hand and run again"; fi
      PLACE=replace
    else
      [ "$nfu" -eq 0 ] || refuse "$CFG mentions fail_under outside the [tool.coverage.report] section, so there is no single place for the floor"
      PLACE=in-section
    fi
  fi
fi

# ---- measure ----
tmp=$(mktemp -d "${TMPDIR:-/tmp}/set-coverage-floor.XXXXXX") || refuse "cannot create a temporary folder"
log="$tmp/run.log"
measured=""
if [ "$KIND" = ts ]; then
  command -v pnpm > /dev/null 2>&1 || refuse "pnpm is not installed, so the tests cannot run with coverage"
  rc=0
  pnpm exec vitest --run --coverage --coverage.reporter=json-summary "--coverage.reportsDirectory=$tmp/cov" --coverage.thresholds.lines=0 > "$log" 2>&1 || rc=$?
  if [ "$rc" -ne 0 ]; then
    tail -n 20 "$log" >&2
    refuse "the tests failed or did not run with coverage (exit $rc, tail above); fix them and run again. Install @vitest/coverage-v8 at the installed vitest version when it is missing"
  fi
  [ -f "$tmp/cov/coverage-summary.json" ] || refuse "vitest wrote no coverage-summary.json, so the line coverage cannot be read"
  measured=$(sed -n 's/^{"total":{"lines":{"total":[0-9]*,"covered":[0-9]*,"skipped":[0-9]*,"pct":\([0-9.]*\)}.*/\1/p' "$tmp/cov/coverage-summary.json")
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
  measured=$(sed -n 's/.*"totals": *{[^}]*"percent_covered": *\([0-9.]*\).*/\1/p' "$tmp/cov.json")
fi
plain_num "$measured" || refuse "the measured coverage is not a plain number ($measured), so no floor is written"

floor_new=$(awk -v m="$measured" -v t="$TARGET" 'BEGIN { f = int(m + 0); if (f > t) f = t; print f }')
[ "$floor_new" -ge 1 ] || refuse "the measured line coverage is $measured%, below 1%, so no floor can be recorded; add tests and run again"

# ---- write: never lower an existing floor ----
if [ "$KIND" = ts ]; then cur=$(ts_floor "$CFG"); else cur=$(py_floor "$CFG"); fi
if [ -n "$cur" ]; then
  if [ "$(awk -v c="$cur" -v f="$floor_new" 'BEGIN { print (c + 0 >= f + 0) ? 1 : 0 }')" -eq 1 ]; then
    echo "Coverage floor unchanged: the existing $cur is at or above $floor_new (measured $measured)"
    exit 0
  fi
fi

out="$tmp/new.cfg"
case "$KIND:$PLACE" in
  ts:replace)
    tr '\n' "$SOH" < "$CFG" | sed "s/\\(thresholds[^{]*{\\([^}]*[^A-Za-z_]\\)\\{0,1\\}['\"]\\{0,1\\}lines['\"]\\{0,1\\}[[:space:]]*:[[:space:]]*\\)[0-9][0-9.]*/\\1$floor_new/" | tr "$SOH" '\n' > "$out"
    ;;
  ts:in-coverage)
    awk -v f="$floor_new" '{ print } !done && /^[ \t]*coverage[ \t]*:[ \t]*\{[ \t]*$/ { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  thresholds: { lines: " f " },"; done = 1 }' "$CFG" > "$out"
    ;;
  ts:in-test)
    awk -v f="$floor_new" '{ print } !done && /^[ \t]*test[ \t]*:[ \t]*\{[ \t]*$/ { ind = $0; sub(/[^ \t].*$/, "", ind); print ind "  coverage: {"; print ind "    thresholds: { lines: " f " },"; print ind "  },"; done = 1 }' "$CFG" > "$out"
    ;;
  py:replace)
    awk -v f="$floor_new" '/^\[/ { insec = ($0 ~ /^\[tool\.coverage\.report\][ \t]*(#.*)?$/) ? 1 : 0 } insec && !done && /^fail_under[ \t]*=/ { print "fail_under = " f; done = 1; next } { print }' "$CFG" > "$out"
    ;;
  py:in-section)
    awk -v f="$floor_new" '{ print } !done && /^\[tool\.coverage\.report\][ \t]*(#.*)?$/ { print "fail_under = " f; done = 1 }' "$CFG" > "$out"
    ;;
  py:append)
    { cat "$CFG"; printf '\n[tool.coverage.report]\nfail_under = %s\n' "$floor_new"; } > "$out"
    ;;
  *) refuse "internal error: no write plan for $KIND:$PLACE" ;;
esac
# A write that does not read back as exactly F is dropped whole.
if [ "$KIND" = ts ]; then back=$(ts_floor "$out"); else back=$(py_floor "$out"); fi
[ "$back" = "$floor_new" ] || refuse "the edit of $CFG did not read back as a floor of $floor_new (got '$back'), so nothing was written; set the floor by hand"
cp -- "$out" "$CFG" || refuse "cannot write $CFG"
echo "Coverage floor set at adoption (review): $floor_new, measured $measured"
echo "  written to $CFG; 80 is the target, the floor starts at the measured coverage and may only rise. Commit it with the adoption."
