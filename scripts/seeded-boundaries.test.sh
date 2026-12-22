#!/usr/bin/env bash
# scripts/seeded-boundaries.test.sh — tests for the seeded layer rules, accessibility lint and strict TypeScript flags, on a real tc-copy.sh scaffold of each stack.
# Each stack: a clean control passes; every probe fails with the expected message; the same probe passes once its rule is reverted; the workaround detector refuses a weakened rule.
# Packages come from the public npm and PyPI registries (no login), installed once per package.json or requirements file into a cache under TMPDIR.
# TC_TEST_BOUNDARIES_OFFLINE=1 skips every stack that needs an install and says so; without it a failed install exits 2.
# CI runs one job per stack. Every stack runs once in the job that names it: the test below reads the workflow and fails when a stack has no job or two.
# Usage: bash scripts/seeded-boundaries.test.sh [--stack nextjs|vite-react|nestjs|fastapi]   (no argument runs every stack)
set -uo pipefail

STACKS="nextjs vite-react nestjs fastapi"
ONLY_STACK=""
if [[ $# -gt 0 ]]; then
  known=0
  if [[ $# -eq 2 && "$1" == "--stack" ]]; then
    for s in $STACKS; do [[ "$2" == "$s" ]] && known=1; done # whole-word match: a value holding two names must not pass
  fi
  if [[ "$known" -ne 1 ]]; then
    echo "usage: bash scripts/seeded-boundaries.test.sh [--stack nextjs|vite-react|nestjs|fastapi]" >&2
    exit 2
  fi
  ONLY_STACK=$2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-boundaries.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-boundaries.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
has_not() { # has_not <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] still in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/sb.XXXXXX") || exit 2
CHILD_PIDS=""
kill_tree() { # kill_tree <pid>: stops a process and everything below it
  local c
  for c in $(pgrep -P "$1" 2> /dev/null); do kill_tree "$c"; done
  if kill -0 "$1" 2> /dev/null; then kill "$1" 2> /dev/null; fi
}
cleanup() { # runs on exit, INT and TERM: the stack subshells must not outlive the scratch folder they write to
  local c
  for c in $CHILD_PIDS; do kill_tree "$c"; done
  rm -rf "$T"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
CACHE=${TMPDIR:-/tmp}
GIT=(git -c user.name=t -c user.email=t@example.invalid -c commit.gpgsign=false)
T0=$SECONDS
exec 3>&1
section() { # section <name>: names the case about to run, with the seconds so far, on the live stream (fd 3), so a stall names itself in the log while the stacks run side by side
  echo "[sb${STACK:+:$STACK} +$((SECONDS - T0))s] $*" >&3
}
bounded() { # bounded <cpu seconds> <command...>: runs the command under a CPU limit that holds on Linux and macOS; stdin is the caller's to set
  ( ulimit -t "$1" 2> /dev/null; shift; exec "$@" )
}
scaffold() { # scaffold <stack> <dir>: the same parts day-one.test.sh copies, committed on a base branch
  local st=$1 dir=$2 part
  mkdir -p "$dir"
  for part in stack base agents settings late; do
    TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$dir" > /dev/null 2>&1 || { echo "seeded-boundaries.test: tc-copy part $part failed for $st" >&2; exit 2; }
  done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$dir" > /dev/null 2>&1 || exit 2
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$dir" > /dev/null 2>&1 || exit 2
  git -C "$dir" init -q -b main
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m base
  git -C "$dir" checkout -q -b work
}

want_install() { # want_install <stack>: 0 to go on, 1 after a loud skip
  if [[ "${TC_TEST_BOUNDARIES_OFFLINE:-}" == 1 ]]; then
    echo "SKIPPED: $1 — TC_TEST_BOUNDARIES_OFFLINE=1, so its packages were NOT installed and none of its boundary, accessibility or type cases ran."
    echo "$1" >> "$T/skipped.list"
    return 1
  fi
  return 0
}

install_node() { # install_node <dir>: npm install into a cache keyed by the package.json hash, then link it in
  local dir=$1 key cache
  key=$(shasum "$dir/package.json" | cut -c1-12)
  cache="$CACHE/tc-seeded-boundaries-$(basename "$dir")-$key"
  if [[ ! -d "$cache/node_modules/.bin" ]]; then
    command -v npm > /dev/null 2>&1 || { echo "seeded-boundaries.test: npm is missing. Fix: install Node.js, or set TC_TEST_BOUNDARIES_OFFLINE=1 to skip." >&2; exit 2; }
    rm -rf "$cache.stage"
    mkdir -p "$cache.stage"
    node -e "const p=require('$dir/package.json');delete p.packageManager;require('fs').writeFileSync('$cache.stage/package.json',JSON.stringify(p))"
    if ! (cd "$cache.stage" && npm install --legacy-peer-deps --ignore-scripts --no-audit --no-fund --loglevel=error --cache "$cache.npm" > "$cache.log" 2>&1); then
      echo "seeded-boundaries.test: npm install for $(basename "$dir") failed: $(tail -n 1 "$cache.log"). Fix: check network access to the public npm registry, or set TC_TEST_BOUNDARIES_OFFLINE=1 to skip." >&2
      rm -rf "$cache.stage"
      exit 2
    fi
    rm -rf "$cache"
    mv "$cache.stage" "$cache"
  fi
  ln -s "$cache/node_modules" "$dir/node_modules"
}

ESLINT_REVERT='import base from "./eslint.config.mjs";
const all = [base].flat(Infinity);
const mode = process.env.REVERT;
export default all.map((e) => {
  if (!e.rules) return e;
  const text = JSON.stringify(e.rules);
  if (mode === "layers" && text.includes("Layer rule")) return { ...e, rules: {} };
  if (mode === "plain" && text.includes("Write source and tests in TypeScript")) return { ...e, rules: {} };
  if (mode === "a11y") return { ...e, rules: Object.fromEntries(Object.entries(e.rules).filter(([k]) => !k.startsWith("jsx-a11y/"))) };
  return e;
});'

lint_probe() { # lint_probe <dir> <name> <file> <content> <want> <revert>: fails with <want>, passes with <revert> applied
  local dir=$1 name=$2 file=$3 content=$4 want=$5 revert=$6 out rc
  section "lint_probe: $name"
  mkdir -p "$(dirname "$dir/$file")"
  printf '%s\n' "$content" > "$dir/$file"
  out=$(cd "$dir" && bounded 300 node_modules/.bin/eslint "$file" < /dev/null 2>&1)
  rc=$?
  check 1 "$rc" "$name fails lint"
  has "$want" "$out" "$name message"
  printf '%s\n' "$ESLINT_REVERT" > "$dir/eslint.revert.mjs"
  out=$(cd "$dir" && REVERT=$revert bounded 300 node_modules/.bin/eslint -c eslint.revert.mjs "$file" 2>&1 < /dev/null)
  rc=$?
  check 0 "$rc" "$name passes once the rule is reverted [$out]"
  rm -f "$dir/$file" "$dir/eslint.revert.mjs"
}

tsc_probe() { # tsc_probe <dir> <name> <content> <want-code> <flag>: fails with <want-code> in the probe file, passes with --<flag> false
  local dir=$1 name=$2 content=$3 want=$4 flag=$5 out all rc
  section "tsc_probe: $name"
  printf '%s\n' "$content" > "$dir/src/probe-types.ts"
  all=$(tsc_in "$dir")
  rc=$?
  tsc_ran "$name" "$rc" "$all"
  out=$(printf '%s\n' "$all" | grep 'probe-types' || true)
  has "$want" "$out" "$name fails typecheck"
  all=$(tsc_in "$dir" "--$flag" false)
  rc=$?
  tsc_ran "$name with --$flag false" "$rc" "$all"
  out=$(printf '%s\n' "$all" | grep 'probe-types' || true)
  check "" "$out" "$name passes once --$flag is false"
  rm -f "$dir/src/probe-types.ts"
}

tsc_ran() { # tsc_ran <name> <status> <output>: a non-zero tsc status without any error line means it crashed, so nothing was checked
  case $3 in
    *"error TS"*) ;;
    *) check 0 "$2" "$1 typecheck ran [$3]" ;;
  esac
}

tsc_in() { # tsc_in <dir> [tsc flags]: the project typecheck output, stderr included
  local dir=$1
  shift
  cd "$dir" || return 1
  bounded 600 node_modules/.bin/tsc --noEmit -p tsconfig.json "$@" 2>&1 < /dev/null
}

control() { # control <dir> <name>: lint of the whole project and typecheck, apart from files shadcn generates, pass
  local dir=$1 name=$2 out rc
  out=$(cd "$dir" && bounded 300 node_modules/.bin/eslint "${3:-.}" 2>&1 < /dev/null)
  check 0 "$?" "$name clean control passes lint [$(echo "$out" | tail -n 3)]"
  out=$(tsc_in "$dir")
  rc=$?
  tsc_ran "$name" "$rc" "$out"
  out=$(printf '%s\n' "$out" | grep 'error TS' | grep -v "TS2307.*components/ui" || true)
  check "" "$out" "$name clean control passes typecheck"
}

workaround_probe() { # workaround_probe <dir> <name> <file> <content>: an inline disable of a new rule is flagged
  local dir=$1 name=$2 file=$3 content=$4 out rc
  section "workaround_probe: $name"
  git -C "$dir" reset -q --hard main
  printf '%s\n' "$content" > "$dir/$file"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  git -C "$dir" update-ref refs/remotes/origin/main main
  out=$(cd "$dir" && bash scripts/check-workarounds.sh origin/main 2>&1)
  rc=$?
  check 1 "$rc" "workaround detector flags: $name"
  has "$file:1" "$out" "workaround detector names the line: $name"
  git -C "$dir" reset -q --hard main
}

# nextjs
stack_nextjs() {
  local st=nextjs D req key venv pins py cand out
  if want_install $st; then
    D="$T/$st"
    scaffold $st "$D"
    install_node "$D"
    control "$D" $st .
    lint_probe "$D" "$st src mts file" src/lib/probe-ext.mts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src cts file" src/lib/probe-ext.cts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src jsx file" src/lib/probe-ext.jsx "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src mjs file" src/lib/probe-ext.mjs "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src cjs file" src/lib/probe-ext.cjs "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src js file" src/lib/probe-ext.js "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st test js file" test/probe-ext.js "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st test mts file" test/probe-ext.mts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st lib imports a component" src/lib/probe-layer.ts "import { x } from '@/components/ui/button';
export const y = x;" "lib may import only @/lib" layers
    lint_probe "$D" "$st deep relative climb" src/components/layout/probe-climb.tsx "import { y } from '../../lib/utils';
export const z = y;" "may not leave its components folder" layers
    lint_probe "$D" "$st deep feature import" src/app/probe-deep.ts "import { z } from '@/features/auth/internal/store';
export const y = z;" "app may import only" layers
    lint_probe "$D" "$st dynamic import" src/lib/probe-dyn.ts "export const load = () => import('@/features/auth');" "lib may import only" layers
    lint_probe "$D" "$st wrong-layer re-export" src/lib/probe-barrel.ts "export * from '@/app/layout';" "lib may import only" layers
    lint_probe "$D" "$st img without alt" src/components/layout/probe-a11y.tsx "export const A = () => <img src=\"/a.png\" />;" "jsx-a11y/alt-text" a11y
    tsc_probe "$D" "$st unchecked index" "export const first = (xs: string[]): number => xs[0].length;" "probe-types.ts" noUncheckedIndexedAccess
    tsc_probe "$D" "$st missing override" "class Base { run(): void {} }
export class Sub extends Base { run(): void {} }" "TS4114" noImplicitOverride
    workaround_probe "$D" "$st inline a11y disable" src/probe-disable.tsx "export const A = () => <img src=\"/a.png\" />; // eslint-disable-line jsx-a11y/alt-text"
  fi
}

# vite-react
stack_vite_react() {
  local st=vite-react D req key venv pins py cand out
  if want_install $st; then
    D="$T/$st"
    scaffold $st "$D"
    install_node "$D"
    control "$D" $st .
    lint_probe "$D" "$st src mts file" src/lib/probe-ext.mts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src cts file" src/lib/probe-ext.cts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src jsx file" src/lib/probe-ext.jsx "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src mjs file" src/lib/probe-ext.mjs "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src cjs file" src/lib/probe-ext.cjs "const x = 1; void x;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src js file" src/lib/probe-ext.js "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st test js file" test/probe-ext.js "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st test mts file" test/probe-ext.mts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st lib imports a feature" src/lib/probe-layer.ts "import { x } from '@/features/auth';
export const y = x;" "lib may import only @/lib" layers
    lint_probe "$D" "$st deep relative climb" src/features/auth/probe-climb.ts "import { y } from '../../pages/home';
export const z = y;" "may not leave its feature folder" layers
    lint_probe "$D" "$st deep feature import" src/pages/probe-deep.ts "import { z } from '@/features/auth/internal/store';
export const y = z;" "pages may import only" layers
    lint_probe "$D" "$st dynamic import" src/lib/probe-dyn.ts "export const load = () => import('@/pages/home');" "lib may import only" layers
    lint_probe "$D" "$st wrong-layer re-export" src/lib/probe-barrel.ts "export * from '@/pages/home';" "lib may import only" layers
    lint_probe "$D" "$st img without alt" src/components/layout/probe-a11y.tsx "export const A = () => <img src=\"/a.png\" />;" "jsx-a11y/alt-text" a11y
    tsc_probe "$D" "$st unchecked index" "export const first = (xs: string[]): number => xs[0].length;" "probe-types.ts" noUncheckedIndexedAccess
    tsc_probe "$D" "$st missing override" "class Base { run(): void {} }
export class Sub extends Base { run(): void {} }" "TS4114" noImplicitOverride
    workaround_probe "$D" "$st inline a11y disable" src/probe-disable.tsx "export const A = () => <img src=\"/a.png\" />; // eslint-disable-line jsx-a11y/alt-text"
  fi
}

# nestjs
stack_nestjs() {
  local st=nestjs D req key venv pins py cand out
  if want_install $st; then
    D="$T/$st"
    scaffold $st "$D"
    install_node "$D"
    control "$D" $st "{src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js}"
    lint_probe "$D" "$st common imports a module" src/common/probe-layer.ts "import '../modules/example/example.service';" "common may import nothing outside src/common" layers
    lint_probe "$D" "$st module imports a sibling repository" src/modules/base/probe-sibling.ts "import { ExampleRepository } from '../example/example.repository';
export const y = ExampleRepository;" "module may import only common, config" layers
    lint_probe "$D" "$st deep relative climb" src/modules/example/probe-climb.ts "import '../../../package.json';" "module may import only common, config" layers
    lint_probe "$D" "$st dynamic import" src/config/probe-dyn.ts "export const load = () => import('../modules/example/example.service');" "config may import nothing outside src/config" layers
    lint_probe "$D" "$st wrong-layer re-export" src/config/probe-barrel.ts "export * from '../modules';" "config may import nothing outside src/config" layers
    lint_probe "$D" "$st plain script under src" src/modules/example/probe-plain.mjs "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st plain script under test" test/probe-plain.cjs "module.exports = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src mts file" src/modules/example/probe-ext.mts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src cts file" src/modules/example/probe-ext.cts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st src tsx file" src/modules/example/probe-ext.tsx "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st test mts file" test/probe-ext.mts "export const x = 1;" "Write source and tests in TypeScript" plain
    lint_probe "$D" "$st test tsx file" test/probe-ext.tsx "export const x = 1;" "Write source and tests in TypeScript" plain
    mkdir -p "$D/src/modules/example"
    printf 'export const x = 1;\n' > "$D/src/modules/example/probe-ext.jsx"
    (cd "$D" && node_modules/.bin/eslint src/modules/example/probe-ext.jsx > /dev/null 2>&1)
    check 1 "$?" "$st src jsx file fails lint (a parse failure, not the plain-script message)"
    rm -f "$D/src/modules/example/probe-ext.jsx"
    tsc_probe "$D" "$st unchecked index" "export const first = (xs: string[]): number => xs[0].length;" "probe-types.ts" noUncheckedIndexedAccess
    tsc_probe "$D" "$st missing override" "class Base { run(): void {} }
export class Sub extends Base { run(): void {} }" "TS4114" noImplicitOverride
    tsc_probe "$D" "$st index-signature dot access" "const m: Record<string, string> = {};
export const v = m.key;" "TS4111" noPropertyAccessFromIndexSignature
    workaround_probe "$D" "$st inline layer-rule disable" src/probe-disable.ts "import { x } from './modules/example/example.service'; // eslint-disable-line no-restricted-imports"
  fi
}

# venv_ok <venv>: both tools are there and every file their packages recorded is still on disk.
venv_ok() {
  [[ -x "$1/bin/lint-imports" && -x "$1/bin/ruff" ]] && "$1/bin/python" - 2> /dev/null <<'PY'
import importlib.metadata as md, sys
import importlinter.cli  # noqa: F401
sys.exit(any(not f.locate().exists() for d in md.distributions() for f in d.files or [] if f.suffix != ".pyc"))
PY
}

# install_venv <venv> <pins>: a fresh venv with the pinned tools, output in <venv>.log.
install_venv() {
  local venv=$1 pins=$2 py cand
  if command -v uv > /dev/null 2>&1; then
    # shellcheck disable=SC2086
    { UV_CACHE_DIR="$CACHE/tc-seeded-boundaries-uv" uv venv -q --python ">=3.10" "$venv" && UV_CACHE_DIR="$CACHE/tc-seeded-boundaries-uv" uv pip install -q --python "$venv/bin/python" $pins; } > "$venv.log" 2>&1
  else
    py=""
    for cand in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
      if command -v "$cand" > /dev/null 2>&1 && "$cand" -c 'import sys; sys.exit(sys.version_info < (3, 10))' 2> /dev/null; then py=$cand; break; fi
    done
    [[ -n "$py" ]] || { echo "seeded-boundaries.test: no Python 3.10 or newer found (import-linter needs it). Fix: install one, or set TC_TEST_BOUNDARIES_OFFLINE=1 to skip." >&2; exit 2; }
    # shellcheck disable=SC2086
    { "$py" -m venv "$venv" && "$venv/bin/python" -m pip install -q --disable-pip-version-check $pins; } > "$venv.log" 2>&1
  fi
}

# fastapi
stack_fastapi() {
  local st=fastapi D req key venv pins out
  if want_install $st; then
    D="$T/$st"
    scaffold $st "$D"
    req="$D/requirements-dev.txt"
    key=$(shasum "$req" "$D/pyproject.toml" | shasum | cut -c1-12)
    venv="$CACHE/tc-seeded-boundaries-fastapi-$key"
    if ! venv_ok "$venv"; then
      rm -rf "$venv"
      pins=$(grep -E '^(import-linter|ruff)' "$req" | tr '\n' ' ')
      install_venv "$venv" "$pins"
      if ! venv_ok "$venv"; then
        # A cache with missing files (a temp-folder purge, an interrupted run) fails every later run: wipe it once.
        echo "seeded-boundaries.test: install failed, wiping the uv cache and retrying once" >&2
        rm -rf "$venv" "$CACHE/tc-seeded-boundaries-uv"
        install_venv "$venv" "$pins"
      fi
      if ! venv_ok "$venv"; then
        echo "seeded-boundaries.test: installing $pins failed: $(tail -n 1 "$venv.log"). Fix: check network access to PyPI, or set TC_TEST_BOUNDARIES_OFFLINE=1 to skip." >&2
        rm -rf "$venv"
        exit 2
      fi
    fi
    RUFF="$venv/bin/ruff"
    LI="$venv/bin/lint-imports"
    li() { (cd "$D" && PYTHONPATH=src "$LI" --config "${1:-pyproject.toml}" 2>&1); }
    out=$(cd "$D" && "$RUFF" check src test 2>&1)
    check 0 "$?" "$st clean control passes ruff [$out]"
    out=$(li)
    check 0 "$?" "$st clean control passes import-linter [$(echo "$out" | tail -n 2)]"
    printf 'from api.routes import router\n' > "$D/src/core/probe_layer.py"
    out=$(li)
    check 1 "$?" "$st core imports api fails import-linter"
    has "core is not allowed to import api" "$out" "$st layer message"
    has "Layer rule (docs/architecture.md)" "$out" "$st contract names the layer rule"
    sed 's/^layers = .*/layers = ["api"]/' "$D/pyproject.toml" > "$D/pyproject.revert.toml"
    out=$(li pyproject.revert.toml)
    check 0 "$?" "$st core-imports-api passes once the contract is reverted [$(echo "$out" | tail -n 2)]"
    rm -f "$D/src/core/probe_layer.py" "$D/pyproject.revert.toml"
    printf 'from ..api import tags\n' > "$D/src/models/probe_relative.py"
    out=$(cd "$D" && "$RUFF" check src/models/probe_relative.py 2>&1)
    check 1 "$?" "$st parent-relative import fails ruff"
    has "TID252" "$out" "$st relative-import message"
    out=$(cd "$D" && "$RUFF" check --ignore TID252 src/models/probe_relative.py 2>&1)
    has_not "TID252" "$out" "$st relative import is clean of TID252 once ignored"
    rm -f "$D/src/models/probe_relative.py"
    printf 'import importlib\nmod = importlib.import_module("api.routes")\n' > "$D/src/utils/probe_dynamic.py"
    out=$(cd "$D" && "$RUFF" check src/utils/probe_dynamic.py 2>&1)
    check 1 "$?" "$st importlib fails ruff"
    has "Layer rule (docs/architecture.md)" "$out" "$st importlib message names the layer rule"
    out=$(cd "$D" && "$RUFF" check --ignore TID251 src/utils/probe_dynamic.py 2>&1)
    has_not "TID251" "$out" "$st importlib is clean of TID251 once ignored"
    rm -f "$D/src/utils/probe_dynamic.py"
    workaround_probe "$D" "$st inline layer-rule noqa" src/probe_noqa.py "import importlib  # noqa: TID251"
  fi
}

fork_one() { # fork_one <name> <function> <dir>: the body of one background subshell: its own counters, output file and count file; a non-zero exit status or no passed case (unless the stack was skipped) counts as a failure
  local rc
  STACK=$1
  PASS=0
  FAIL=0
  "$2" < /dev/null > "$3/$1.out" 2>&1
  rc=$?
  if [[ "$rc" != 0 ]]; then
    FAIL=$((FAIL + 1))
    echo "FAIL: the $1 stack ended with exit status $rc, so a missing function or an early return hid cases" >> "$3/$1.out"
  fi
  if [[ "$PASS" == 0 ]] && ! grep -qx "$1" "$T/skipped.list" 2> /dev/null; then
    FAIL=$((FAIL + 1))
    echo "FAIL: the $1 stack passed no case and was not skipped" >> "$3/$1.out"
  fi
  echo "$PASS $FAIL" > "$3/$1.count"
}

fork_group() { # fork_group <function prefix> <name...>: runs <prefix><name> for each name in its own background subshell, each with its own output and count file, then prints each output in the order given and sets G_PASS and G_FAIL; a subshell that dies before it writes its count counts as a failure
  local prefix=$1 name fn gd i rc p f x
  local -a names=() pids=()
  shift
  G_PASS=0
  G_FAIL=0
  gd=$(mktemp -d "$T/g.XXXXXX") || exit 2
  for name in "$@"; do
    fn=$prefix${name//-/_}
    fork_one "$name" "$fn" "$gd" &
    names+=("$name")
    pids+=($!)
    CHILD_PIDS+=" $!"
  done
  for ((i = 0; i < ${#names[@]}; i++)); do
    name=${names[i]}
    wait "${pids[i]}"
    rc=$?
    cat "$gd/$name.out"
    p=""
    f=""
    x=""
    if [[ ! -f "$gd/$name.count" ]]; then
      G_FAIL=$((G_FAIL + 1))
      echo "FAIL: the $name subshell died (exit $rc) before it finished, so its cases did not all run"
    elif read -r p f x < "$gd/$name.count" && [[ "$p" =~ ^[0-9]+$ && "$f" =~ ^[0-9]+$ && -z "$x" ]]; then
      G_PASS=$((G_PASS + p))
      G_FAIL=$((G_FAIL + f))
    else
      G_FAIL=$((G_FAIL + 1))
      echo "FAIL: the $name subshell wrote a count that is not two numbers (exit $rc)"
    fi
  done
}

stack_selftest_ok() { check 1 1 "selftest control"; }
stack_selftest_fail() { check 1 1 "selftest passing case"; check 1 2 "selftest deliberate failure"; }
stack_selftest_die() { check 1 1 "selftest before dying"; exit 2; }
fork_group stack_ selftest_ok > "$T/join1.out"
check "0 1" "$G_FAIL $G_PASS" "join: a clean stack adds its count and no failure"
stack_selftest_exit0() { check 1 1 "selftest before a silent exit"; exit 0; }
stack_selftest_signal() { check 1 1 "selftest before a signal"; sh -c 'kill -9 $PPID'; }
stack_selftest_rc() { check 1 1 "selftest before a bad return"; return 3; }
stack_selftest_nopass() { :; }
stack_selftest_skipped() { echo selftest_skipped >> "$T/skipped.list"; }
fork_group stack_ selftest_fail selftest_die selftest_ok > "$T/join2.out"
check "2 2" "$G_FAIL $G_PASS" "join: a failing stack and a stack that dies each fail the run, a clean one still counts"
has "FAIL: selftest deliberate failure" "$(cat "$T/join2.out")" "join: a failing stack prints its own failure"
has "the selftest_die subshell died (exit 2)" "$(cat "$T/join2.out")" "join: a dead stack is named with its exit status"
if [[ "$(grep -n 'selftest deliberate' "$T/join2.out" | cut -d: -f1)" -lt "$(grep -n 'selftest_die subshell' "$T/join2.out" | cut -d: -f1)" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: join: outputs are not printed in the order given"; fi
fork_group stack_ selftest_exit0 selftest_signal selftest_rc selftest_nopass selftest_missing selftest_skipped selftest_ok > "$T/join3.out"
check "6 2" "$G_FAIL $G_PASS" "join: a silent exit, a signal, a bad return, no passed case and a missing function each fail the run, a skipped stack and a clean one do not"
has "the selftest_exit0 subshell died (exit 0)" "$(cat "$T/join3.out")" "join: a subshell that exits 0 without a count is a failure"
has "the selftest_signal subshell died (exit 137)" "$(cat "$T/join3.out")" "join: a killed subshell is named with the signal status"
has "ended with exit status 3" "$(cat "$T/join3.out")" "join: a stack function that returns non-zero fails"
has "ended with exit status 127" "$(cat "$T/join3.out")" "join: a missing stack function fails"
has "the selftest_nopass stack passed no case" "$(cat "$T/join3.out")" "join: a stack with no passed case fails"
stack_selftest_badcount() { check 1 1 "selftest before a count that is not a number"; PASS=x; }
stack_selftest_longcount() { check 1 1 "selftest before a count with three fields"; FAIL="0 7"; }
fork_group stack_ selftest_badcount selftest_longcount selftest_ok > "$T/join4.out"
check "2 1" "$G_FAIL $G_PASS" "join: a count that is not two whole numbers fails the run, a clean stack still counts"
has "wrote a count that is not two numbers" "$(cat "$T/join4.out")" "join: a bad count is named"

stacks_wired() { # stacks_wired <workflow file>: yes when each stack has exactly one step that runs it by --stack, in a job that all-checks waits for and that has no continue-on-error and no if except the exact docs-only skip; no otherwise
  local py="" cand
  for cand in python3 /usr/bin/python3; do
    if "$cand" -c 'import yaml' > /dev/null 2>&1; then py=$cand; break; fi
  done
  if [[ -z "$py" ]]; then echo "seeded-boundaries.test: no python3 with the PyYAML module (python3 or /usr/bin/python3); install python3-yaml" >&2; echo no; return; fi
  "$py" - "$1" "$STACKS" 2> /dev/null <<'PY' || echo no
import sys
import yaml

try:
    with open(sys.argv[1], encoding="utf-8") as f:
        jobs = yaml.safe_load(f)["jobs"]
    needs = jobs["all-checks"]["needs"]
    needs = [needs] if isinstance(needs, str) else needs
    for stack in sys.argv[2].split():
        want = "bash scripts/seeded-boundaries.test.sh --stack " + stack
        steps = [(jid, st) for jid, job in jobs.items() for st in (job.get("steps") or []) if str(st.get("run", "")).strip() == want]
        if len(steps) != 1:
            print("no"); sys.exit(0)
        jid, st = steps[0]
        job = jobs[jid]
        off = (False, "false", "False")
        docs_if = "needs.changes.outputs.mode != 'docs-only'"
        job_needs = job.get("needs", [])
        job_needs = [job_needs] if isinstance(job_needs, str) else job_needs
        if "if" in job and (job["if"] != docs_if or "changes" not in job_needs or "changes" not in needs):
            print("no"); sys.exit(0)
        if jid not in needs or "if" in st or job.get("continue-on-error", False) not in off or st.get("continue-on-error", False) not in off:
            print("no"); sys.exit(0)
    print("yes")
except Exception:
    print("no")
PY
}
WF="$REPO_ROOT/.github/workflows/validate-skills.yml"
check "yes" "$(stacks_wired "$WF")" "every stack has exactly one workflow step that runs it"
grep -vF -- "--stack fastapi" "$WF" > "$T/wf-dropped.yml"
check "no" "$(stacks_wired "$T/wf-dropped.yml")" "revert probe: a stack with no workflow step fails the wiring check"
awk '{ print } /^        run: bash scripts\/seeded-boundaries.test.sh --stack nextjs$/ { print "      - run: bash scripts/seeded-boundaries.test.sh --stack nextjs" }' "$WF" > "$T/wf-doubled.yml"
check "no" "$(stacks_wired "$T/wf-doubled.yml")" "revert probe: a stack run by two steps fails the wiring check"
check "no" "$(stacks_wired "$T/missing.yml")" "revert probe: an unreadable workflow fails the wiring check"
grep -vxF '      - seeded-boundaries-nestjs' "$WF" > "$T/wf-noneeds.yml"
check "no" "$(stacks_wired "$T/wf-noneeds.yml")" "revert probe: a job all-checks does not wait for fails the wiring check"
awk '/^  seeded-boundaries-nestjs:$/ { inj = 1 } inj && /^    if: / { print "    if: false"; inj = 0; next } { print }' "$WF" > "$T/wf-jobif.yml"
check "no" "$(stacks_wired "$T/wf-jobif.yml")" "revert probe: a job with an if fails the wiring check"
awk '{ print } /^  seeded-boundaries-vite-react:$/ { print "    continue-on-error: true" }' "$WF" > "$T/wf-jobcoe.yml"
check "no" "$(stacks_wired "$T/wf-jobcoe.yml")" "revert probe: a job with continue-on-error fails the wiring check"
awk '{ print } /^        run: bash scripts\/seeded-boundaries.test.sh --stack fastapi$/ { print "        continue-on-error: true" }' "$WF" > "$T/wf-stepcoe.yml"
check "no" "$(stacks_wired "$T/wf-stepcoe.yml")" "revert probe: a step with continue-on-error fails the wiring check"
awk '{ print } /^        run: bash scripts\/seeded-boundaries.test.sh --stack fastapi$/ { print "        if: false" }' "$WF" > "$T/wf-stepif.yml"
check "no" "$(stacks_wired "$T/wf-stepif.yml")" "revert probe: a step with an if fails the wiring check"
awk '/^  seeded-boundaries-nestjs:$/ { inj = 1 } inj && /^    if: / { print "    if: needs.changes.outputs.mode == '"'"'docs-only'"'"'"; inj = 0; next } { print }' "$WF" > "$T/wf-eqif.yml"
check "no" "$(stacks_wired "$T/wf-eqif.yml")" "revert probe: a job with the inverted docs-only if fails the wiring check"
grep -vxF '    needs: changes' "$WF" > "$T/wf-noneedchanges.yml"
check "no" "$(stacks_wired "$T/wf-noneedchanges.yml")" "revert probe: a gated job that does not need changes fails the wiring check"
awk '{ print } /^        run: bash scripts\/seeded-boundaries.test.sh --stack fastapi$/ { print "        continue-on-error: false" }' "$WF" > "$T/wf-control.yml"
check "yes" "$(stacks_wired "$T/wf-control.yml")" "control: continue-on-error false is not a skip, so the wiring check still passes"

out=$(bash "${BASH_SOURCE[0]}" --stack "nextjs vite-react" 2>&1; echo "rc=$?")
has "rc=2" "$out" "--stack with two names in one value exits 2"
out=$(bash "${BASH_SOURCE[0]}" --stack nope 2>&1; echo "rc=$?")
has "rc=2" "$out" "--stack with an unknown name exits 2"

read -r -a run_stacks <<< "${ONLY_STACK:-$STACKS}"
fork_group stack_ "${run_stacks[@]}"
PASS=$((PASS + G_PASS))
FAIL=$((FAIL + G_FAIL))
if [[ -s "$T/skipped.list" ]]; then echo "seeded-boundaries.test: SKIPPED stacks: $(tr '\n' ' ' < "$T/skipped.list")"; fi
echo "seeded-boundaries.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
