#!/usr/bin/env bash
# .env.example drift check: the variable names the code reads must match the keys in .env.example.
# Exit: 0 in sync; 1 a drift; 2 setup error (scan incomplete).
# Reads source files and .env.example only, never a real .env. Usage: bash scripts/check-env-example.sh
set -uo pipefail

tmp=$(mktemp -d "${TMPDIR:-/tmp}/env-example.XXXXXX") || exit 2
trap 'rm -rf "$tmp"' EXIT
export LC_ALL=C

# Names a runtime, package manager or build tool sets itself: not configuration the project owns, so a read of one needs no .env.example entry.
# Closed list: a name is exempt only when it is listed here, whole and exact. One line per name: the name, then why.
builtin_table='
NODE_ENV the Node runtime and every bundler set the build mode
CI every CI service sets it
TZ the operating system sets the time zone
HOME the operating system sets the home directory
PATH the operating system sets the executable search path
PWD the shell sets the working directory
DEV Vite sets it to true in development
PROD Vite sets it to true in a production build
MODE Vite sets the mode name
BASE_URL Vite sets the public base path
SSR Vite sets it while rendering on the server
NODE_OPTIONS the Node runtime reads it from the launching shell
NODE_TLS_REJECT_UNAUTHORIZED the Node runtime reads it from the launching shell
NEXT_RUNTIME Next.js sets which runtime runs the code
NEXT_OUTPUT Next.js build output mode set by the build
NEXT_TELEMETRY_DISABLED the Next.js command line reads it from the launching shell
'
# Names a platform or tool provides at run time. A project may still read one as its own setting, so a read still needs a .env.example entry; a key listed for them is never stale.
platform_table='
PORT the container runtime and the hosting platform assign the listening port
HOSTNAME the container runtime and the operating system set the host name
TMPDIR the operating system sets the temporary directory
PYTHONPATH the Python interpreter reads the module search path from the launching shell
VIRTUAL_ENV a Python virtual environment sets its own location when activated
NEXT_PHASE Next.js sets the current build or server phase
npm_package_version the package manager sets it for every script it runs
npm_lifecycle_event the package manager sets the running script name
VERCEL the Vercel platform sets it on its builds and functions
VERCEL_ENV the Vercel platform sets the deployment environment
VERCEL_URL the Vercel platform sets the deployment host name
'
builtin="^($(printf '%s\n' "$builtin_table" | awk 'NF { printf "%s%s", sep, $1; sep = "|" }'))\$"
provided="^($(printf '%s\n%s\n' "$builtin_table" "$platform_table" | awk 'NF { printf "%s%s", sep, $1; sep = "|" }'))\$"

die() {
  echo "check-env-example: scan incomplete: $1 Fix the cause and run it again." >&2
  exit 2
}

fail=0
sources=()
gen=()

collect_sources() {
  # Sets sources to the source directories and config files of the project roots given, each path relative to the working directory.
  sources=()
  local r p d f
  for r in "$@"; do
    p=""
    if [ "$r" != . ]; then p="$r/"; fi
    for d in src app lib; do
      if [ -d "$p$d" ]; then sources+=("$p$d"); fi
    done
    for f in "$p"next.config.* "$p"vite.config.*; do
      if [ -f "$f" ]; then sources+=("$f"); fi
    done
  done
}

collect_generated() {
  # Sets gen to find tests for generated output under the source directories: a tool-owned directory name, and a coverage directory only when it holds a coverage report, so a project module that is named coverage is still scanned.
  gen=(-o -name .next -o -name .turbo -o -name .nyc_output -o -name .output -o -name storybook-static)
  [ "${#sources[@]}" -gt 0 ] || return 0
  local c
  while IFS= read -r c; do
    if [ -e "$c/lcov.info" ] || [ -e "$c/lcov-report" ] || [ -e "$c/coverage-final.json" ] || [ -e "$c/coverage-summary.json" ] || [ -e "$c/clover.xml" ]; then gen+=(-o -path "$c"); fi
  done < <(find "${sources[@]}" -name node_modules -prune -o -type d -name coverage -print 2> /dev/null)
}

scan_stripped() {
  # One awk reads every source file once. It writes the lines that are code to "stripped" and each file joined onto one line to "joined", so the check starts no process per source file.
  # A whole-line comment is dropped (// and block comments in JavaScript and TypeScript, # in Python); code that follows a block comment on the same line is kept, and so is every string, trailing comment and Python docstring, because a read can sit there.
  # Names stay NUL-separated and every stage's status is checked, so an unreadable file stops the check instead of hiding the files after it.
  : > "$tmp/stripped"
  : > "$tmp/joined"
  find "${sources[@]}" \( -name node_modules -o -name __pycache__ -o -name __tests__ -o -name __mocks__ "${gen[@]}" \) -prune -o -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.js' -o -name '*.mjs' -o -name '*.cjs' -o -name '*.py' \) \
    -not -name '*.test.*' -not -name '*.spec.*' -not -name '*.d.ts' -not -name 'test_*.py' -not -name '*_test.py' -not -name conftest.py -print0 > "$tmp/src.list" || die "find could not list every source file."
  if [ -s "$tmp/src.list" ]; then
    # The strip program lives in a file so xargs can run it as it is (a quoted heredoc: nothing in it is shell-expanded).
    cat > "$tmp/strip.awk" <<'AWK' || die "cannot write the strip program."
      FNR == 1 { if (NR > 1) printf "\n" >> j; inblock = 0; py = (FILENAME ~ /[.]py$/) }
      {
        line = $0
        t = line
        sub(/^[ \t]+/, "", t)
        if (inblock) {
          i = index(line, "*/")
          if (i == 0) next
          inblock = 0
          line = substr(line, i + 2)
          t = line
          sub(/^[ \t]+/, "", t)
          if (t == "") next
        } else if (py) {
          if (substr(t, 1, 1) == "#") next
        } else if (substr(t, 1, 2) == "//") {
          next
        } else if (substr(t, 1, 2) == "/*") {
          rest = substr(t, 3)
          i = index(rest, "*/")
          if (i == 0) { inblock = 1; next }
          line = substr(rest, i + 2)
          t = line
          sub(/^[ \t]+/, "", t)
          if (t == "") next
        }
        print line >> s
        printf "%s ", line >> j
      }
      END { printf "\n" >> j }
AWK
    xargs -0 awk -v s="$tmp/stripped" -v j="$tmp/joined" -f "$tmp/strip.awk" < "$tmp/src.list" || die "a source file could not be read."
  fi
}

scan_destructured() {
  grep -oE '[{][^{}]*[}][[:space:]]*=[[:space:]]*process[.]env([^A-Za-z0-9_.]|$)' "$tmp/joined" > "$tmp/destructured"
  [ "$?" -le 1 ] || die "the destructuring search failed."
  sed -E 's/^[{]//; s/[}].*$//' < "$tmp/destructured" | tr ',' '\n' | sed -E 's/^[[:space:]]+//; s/[[:space:]]*[:=].*$//; s/[[:space:]]+$//'
}

scan_sources() {
  scan_stripped
  scan_destructured
  grep -hoE \
    "process[.]env[?]?[.][A-Za-z_][A-Za-z0-9_]*|process[.]env[?]?\\[[[:space:]]*[\"'][A-Za-z_][A-Za-z0-9_]*|import[.]meta[.]env[?]?[.][A-Za-z_][A-Za-z0-9_]*|os[.]environ[.]get\\([[:space:]]*[\"'][A-Za-z_][A-Za-z0-9_]*|os[.]getenv\\([[:space:]]*[\"'][A-Za-z_][A-Za-z0-9_]*|os[.]environ\\[[[:space:]]*[\"'][A-Za-z_][A-Za-z0-9_]*" \
    "$tmp/stripped" 2> /dev/null | sed -E "s/^.*[.\\[(][[:space:]]*[\"']?//"
  scan_settings
  cat "$tmp/settings.names"
}

scan_settings() {
  # Settings modules: zod schema keys (env*.ts, env*.js) and pydantic settings fields (config*.py, settings*.py). One find lists the files and one awk reads them all, so the check starts no process per file or per kind.
  # A list or dict field defaulting to an empty literal is computed after load, and a ClassVar is a constant: neither is read from the environment.
  # Upper-case names go to "settings.names" (read by the code), lower-case annotated names to "pyfields": pydantic reads them from the environment under any case, so database_url reads DATABASE_URL.
  : > "$tmp/settings.names"
  : > "$tmp/pyfields"
  find "${sources[@]}" \( -name node_modules -o -name __pycache__ -o -name __tests__ -o -name __mocks__ "${gen[@]}" \) -prune -o -type f \( -name 'env*.ts' -o -name 'env*.js' -o -name 'config*.py' -o -name 'settings*.py' \) -print0 > "$tmp/settings.list" 2> /dev/null
  [ -s "$tmp/settings.list" ] || return 0
  xargs -0 awk -v names="$tmp/settings.names" -v fields="$tmp/pyfields" '
    FNR == 1 {
      base = FILENAME
      sub(/^.*\//, "", base)
      kind = ""
      if (base ~ /^env.*[.](ts|js)$/ && base !~ /[.]test[.]/) kind = "zod"
      else if (base ~ /^(config|settings).*[.]py$/ && base !~ /^test_/) kind = "py"
    }
    kind == "zod" && /^[[:space:]]+[A-Z][A-Z0-9_]*:[[:space:]]*z([.]|$)/ {
      n = $0; sub(/^[[:space:]]+/, "", n); sub(/:.*$/, "", n); print n >> names
    }
    kind == "py" {
      if ($0 ~ /^[[:space:]]+[A-Z][A-Z0-9_]*[[:space:]]*:[^=]*=/) {
        if ($0 !~ /^[[:space:]]+[A-Z][A-Z0-9_]*[[:space:]]*:[[:space:]]*(typing[.])?ClassVar([[]|[[:space:]]|=|$)/ && $0 !~ /=[[:space:]]*(\[\]|\{\})[[:space:]]*$/) {
          n = $0; sub(/^[[:space:]]+/, "", n); sub(/[[:space:]]*:.*$/, "", n); print n >> names
        }
      }
      if ($0 ~ /^[[:space:]]+[a-z_][a-z0-9_]*[[:space:]]*:[[:space:]]*[A-Za-z_]/ && $0 !~ /:[[:space:]]*(typing[.])?ClassVar([[]|[[:space:]]|=|$)/) {
        n = $0; sub(/^[[:space:]]+/, "", n); sub(/[[:space:]]*:.*$/, "", n); print n >> fields
      }
    }' < "$tmp/settings.list" 2> /dev/null || true
}

check_project() {
  # check_project <example path> <root>...: compares the names the roots' code reads with the keys of one .env.example.
  local example="$1" names fix pat
  shift
  local before="$fail"
  collect_sources "$@"
  collect_generated
  : > "$tmp/code.raw"
  : > "$tmp/stripped"
  : > "$tmp/pyfields"
  if [ "${#sources[@]}" -gt 0 ]; then
    scan_sources > "$tmp/code.raw"
    echo "check-env-example: scanned ${sources[*]}"
  else
    echo "check-env-example: no src, app or lib directory found, so no source was scanned."
  fi
  grep -vE "$builtin" "$tmp/code.raw" | grep -E '^[A-Za-z_][A-Za-z0-9_]*$' | sort -u > "$tmp/code"

  if [ ! -f "$example" ]; then
    names=$(tr '\n' ' ' < "$tmp/code" | sed -E 's/ +$//')
    if [ -n "$names" ]; then
      fix="printf '%s=\\n' $names > $example"
    else
      fix=": > $example"
    fi
    echo "check-env-example: $example is missing. Create it with: $fix  Then add '# NAME=' for an optional variable. Put a real value only in a .env that stays out of git." >&2
    fail=$((fail + 1))
    return
  fi

  grep -oE '^[[:space:]]*(export[[:space:]]+)?[A-Za-z_][A-Za-z0-9_]*[[:space:]]*=' "$example" | sed -E 's/^[[:space:]]*(export[[:space:]]+)?//; s/[[:space:]]*=$//' | sort -u > "$tmp/active"
  grep -oE '^#[[:space:]]*(export[[:space:]]+)?[A-Z][A-Z0-9_]*[[:space:]]*=' "$example" | sed -E 's/^#[[:space:]]*(export[[:space:]]+)?//; s/[[:space:]]*=$//' | sort -u > "$tmp/commented"
  sort -u "$tmp/active" "$tmp/commented" > "$tmp/documented"

  comm -23 "$tmp/code" "$tmp/documented" > "$tmp/missing"
  while IFS= read -r names; do
    [ -n "$names" ] || continue
    echo "check-env-example: the code reads $names but $example does not list it. Add '$names=' (or '# $names=' when it is optional)." >&2
    fail=$((fail + 1))
  done < "$tmp/missing"
  # One paste-ready block for every missing key, so drift that predates adoption is fixed in one edit. Message only: the refusal above is unchanged.
  if [ -s "$tmp/missing" ]; then
    echo "check-env-example: paste these lines into $example (write '# NAME=' instead of 'NAME=' for an optional variable):" >&2
    sed 's/$/=/' "$tmp/missing" >&2
  fi

  # A key is stale only when its exact spelling appears nowhere in the code (comments aside) and no pydantic settings field of that name in any case exists: a schema or ConfigService.get("NAME") reads it without a literal process.env access.
  # A platform-provided name may be listed for documentation, so a listed one is never stale.
  grep -vE "$provided" "$tmp/active" | comm -23 - "$tmp/code" > "$tmp/stale0"
  : > "$tmp/mentioned"
  if [ -s "$tmp/stale0" ] && [ -s "$tmp/stripped" ]; then
    pat=$(paste -sd '|' - < "$tmp/stale0")
    grep -oEw "($pat)" "$tmp/stripped" | sort -u > "$tmp/mentioned"
    [ "${PIPESTATUS[0]}" -le 1 ] || die "the key search failed."
    grep -ixFf "$tmp/pyfields" "$tmp/stale0" >> "$tmp/mentioned"
  fi
  while IFS= read -r names; do
    [ -n "$names" ] || continue
    echo "check-env-example: $example sets $names but no code reads it. Remove the line, or read it in the settings module." >&2
    fail=$((fail + 1))
  done < <(grep -vxFf "$tmp/mentioned" "$tmp/stale0")

  if [ "$fail" -eq "$before" ]; then
    if [ "$example" = .env.example ]; then
      echo "check-env-example: ok ($(wc -l < "$tmp/code" | tr -d ' ') variables)"
    else
      echo "check-env-example: ok ($(wc -l < "$tmp/code" | tr -d ' ') variables in $example)"
    fi
  fi
}

# Monorepo layout: backend/ and frontend/ are projects of their own when they hold src, app or lib.
# One with its own .env.example is checked against it; one without rolls up into the root .env.example.
own=()
shared=(.)
for r in backend frontend; do
  collect_sources "$r"
  if [ "${#sources[@]}" -gt 0 ]; then
    if [ -f "$r/.env.example" ]; then own+=("$r"); else shared+=("$r"); fi
  fi
done
collect_sources .
if [ "${#sources[@]}" -gt 0 ] || [ "${#shared[@]}" -gt 1 ] || [ -f .env.example ] || [ "${#own[@]}" -eq 0 ]; then
  check_project .env.example "${shared[@]}"
fi
for r in ${own[@]+"${own[@]}"}; do
  check_project "$r/.env.example" "$r"
done

covered=" src app lib ${own[*]-} ${shared[*]:1} "
outside=$(find . -mindepth 1 -maxdepth 3 \( -name node_modules -o -name .git -o -name .venv -o -name __pycache__ -o -name dist -o -name build -o -name coverage -o -name .next -o -name .claude -o -name test -o -name tests -o -name docs -o -name scripts \) -prune -o -type f \( -name '*.ts' -o -name '*.tsx' -o -name '*.js' -o -name '*.py' \) -print 2> /dev/null \
  | sed -E 's|^\./||' | grep / | awk -F/ -v covered="$covered" '
      { top = $1; if (index(" src app lib ", " " top " ")) next
        if (index(covered, " " top " ") && NF >= 3 && index(" src app lib ", " " $2 " ")) next
        print top }' | sort -u || true)
if [ -n "$outside" ]; then
  echo "WARNING check-env-example: source exists outside the scanned directories (${outside//$'\n'/, }). Variables read there are not checked; run the check from that project's root." >&2
fi

if [ "$fail" -ne 0 ]; then exit 1; fi
