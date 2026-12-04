#!/usr/bin/env bash
# scripts/seeded-boundaries.test.sh — tests for the seeded layer rules, accessibility lint and strict TypeScript flags, on a real tc-copy.sh scaffold of each stack.
# Each stack: a clean control passes; every probe fails with the expected message; the same probe passes once its rule is reverted; the gate ratchet and the workaround detector refuse a weakened rule.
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
ratchet_exec() { # ratchet_exec <dir> <base>: runs the gate ratchet with no stdin under a CPU limit (RATCHET_CPU, default 120 seconds) and sets R_OUT, R_RC and R_LIMIT; the CPU is spent in node children whose death by the limit the ratchet reports as an unreadable config, so a node shim on PATH records a child that ended by signal 24 (SIGXCPU, soft limit, macOS) or signal 9 (SIGKILL, hard limit, which Linux sends when soft and hard are equal), and R_LIMIT is 1 when the shim recorded one or the ratchet itself ended by either signal; the process status decides, not the CPU time read back, which is rounded differently on each platform
  local cpu=${RATCHET_CPU:-120} sd="$T/nodeshim.${STACK:-main}" real
  real=$(command -v node) || real=
  rm -rf "$sd"
  mkdir -p "$sd" || return 1
  cat > "$sd/node" <<SHIM
#!/bin/sh
"$real" "\$@"
rc=\$?
case \$rc in 137|152) echo "\$rc" >> "$sd/flag" ;; esac
exit \$rc
SHIM
  chmod +x "$sd/node"
  R_OUT=$(cd "$1" && ( ulimit -t "$cpu" 2> /dev/null; PATH="$sd:$PATH" bash scripts/gate-ratchet.sh "$2" 2>&1 < /dev/null ))
  R_RC=$?
  R_LIMIT=0
  if [[ -s "$sd/flag" || "$R_RC" == 152 || "$R_RC" == 137 ]]; then R_LIMIT=1; fi
}
ratchet_run() { # ratchet_run <dir> <base> <name>: ratchet_exec, and a hit limit is a named failure whatever the ratchet printed
  ratchet_exec "$1" "$2"
  if [[ "$R_LIMIT" == 1 ]]; then FAIL=$((FAIL + 1)); echo "FAIL: $3 — the gate ratchet or a node child of it hit the ${RATCHET_CPU:-120} second CPU limit (the ratchet may have printed UNREADABLE for it)"; fi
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

ratchet_probe() { # ratchet_probe <dir> <name> <edit-command>: the edit is committed and the ratchet must report WEAKENED
  local dir=$1 name=$2 out rc
  section "ratchet_probe: $name"
  git -C "$dir" reset -q --hard main
  (cd "$dir" && eval "$3")
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  ratchet_run "$dir" main "$name"
  out=$R_OUT
  rc=$R_RC
  check 1 "$rc" "ratchet refuses: $name"
  has "WEAKENED" "$out" "ratchet names the weakening: $name"
  git -C "$dir" reset -q --hard main
}

ratchet_error() { # ratchet_error <dir> <name> <edit-command>: the edit is committed and the ratchet must stop with a config it cannot read, never report ok
  local dir=$1 name=$2 out rc
  section "ratchet_error: $name"
  git -C "$dir" reset -q --hard main
  (cd "$dir" && eval "$3")
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  ratchet_run "$dir" main "$name"
  out=$R_OUT
  rc=$R_RC
  check 2 "$rc" "ratchet stops: $name"
  has "UNREADABLE" "$out" "ratchet names the unreadable config: $name"
  git -C "$dir" reset -q --hard main
}

ratchet_pass() { # ratchet_pass <dir> <name> <edit-command>: the edit is committed and the ratchet must report no weakening
  local dir=$1 name=$2 out rc
  section "ratchet_pass: $name"
  git -C "$dir" reset -q --hard main
  (cd "$dir" && eval "$3")
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  ratchet_run "$dir" main "$name"
  out=$R_OUT
  rc=$R_RC
  check 0 "$rc" "ratchet accepts: $name [$out]"
  git -C "$dir" reset -q --hard main
}

layers_bypass_probes() { # layers_bypass_probes <dir> <stack>: every way to stop eslint.config.mjs reading the layer rules is refused
  local dir=$1 st=$2 emptied="printf 'export default [];\\n' > other.mjs"
  ratchet_probe "$dir" "$st layers import repointed to a new file" "$emptied && sed -i.bak \"s|'./layers.config.mjs'|'./other.mjs'|\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_probe "$dir" "$st layers import renamed and repointed" "$emptied && sed -i.bak \"s|import layers from './layers.config.mjs'|import x from './other.mjs'|; s|^  ...layers,|  ...x,|\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_probe "$dir" "$st layers file pulls in another file" "$emptied && { printf \"import other from './other.mjs';\\n\"; cat layers.config.mjs; } > t.mjs && mv t.mjs layers.config.mjs"
  ratchet_error "$dir" "$st layers file exports another file instead of its blocks" "$emptied && { printf \"import other from './other.mjs';\\n\"; cat layers.config.mjs; } > t.mjs && mv t.mjs layers.config.mjs && sed -i.bak 's|^export default .*|export default other;|' layers.config.mjs && rm layers.config.mjs.bak"
  ratchet_probe "$dir" "$st layers spread filtered to nothing" "sed -i.bak 's|^  ...layers,|  ...layers.filter(() => false),|' eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_probe "$dir" "$st layers spread replaced by an empty array" "sed -i.bak 's|^  ...layers,|  ...[],|' eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_error "$dir" "$st layers import points at a file that does not exist" "sed -i.bak \"s|'./layers.config.mjs'|'./missing.mjs'|\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_pass "$dir" "$st an unrelated stricter rule" "awk '{ print } /^  ...layers,/ { print \"  { rules: { eqeqeq: \\\"error\\\" } },\" }' eslint.config.mjs > t.mjs && mv t.mjs eslint.config.mjs"
}

inject_stmt() { # inject_stmt <statement>: put one statement right after the layers import in eslint.config.mjs
  awk -v add="$1" '{ print } /^import layers from/ { print add }' eslint.config.mjs > t.mjs && mv t.mjs eslint.config.mjs
}

inject_last() { # inject_last <config block line>: put one block after every other block in eslint.config.mjs, so no later block overrides it
  awk -v add="$1" '{ l[NR] = $0 } END { e = NR; while (e > 0 && l[e] !~ /^(\]|\))/) e--; for (i = 1; i < e; i++) { if (i == e - 1 && l[i] == "  }") l[i] = "  },"; print l[i] } print add; for (i = e; i <= NR; i++) print l[i] }' eslint.config.mjs > t.mjs && mv t.mjs eslint.config.mjs
}

inject_block() { # inject_block <config block line>: put one block right after the layers spread in eslint.config.mjs
  awk -v add="$1" '{ print } /^  ...layers,/ { print add }' eslint.config.mjs > t.mjs && mv t.mjs eslint.config.mjs
}

ratchet_base_broken() { # ratchet_base_broken <dir> <name>: the merge-base helper cannot run, so the effective check must stop, never pass
  local dir=$1 name=$2 out rc
  section "ratchet_base_broken: $name"
  git -C "$dir" reset -q --hard main
  git -C "$dir" checkout -q -B basebroken main
  { printf 'process.exit(3);\n'; cat "$dir/scripts/eslint-effective.mjs"; } > "$dir/t.mjs" && mv "$dir/t.mjs" "$dir/scripts/eslint-effective.mjs"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m broken-base
  git -C "$dir" checkout -q -B probehead basebroken
  printf '// note\n' >> "$dir/eslint.config.mjs"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  ratchet_run "$dir" basebroken "$name"
  out=$R_OUT
  rc=$R_RC
  check 2 "$rc" "ratchet stops: $name"
  has "UNREADABLE" "$out" "ratchet names the unreadable check: $name"
  git -C "$dir" checkout -q work
  git -C "$dir" branch -q -D basebroken probehead
  git -C "$dir" reset -q --hard main
}

ratchet_chain() { # ratchet_chain <dir> <name> <weakened|unreadable|refused|ok> <base-edit> <head-edit>: the base edit is committed first, the head edit on top of it, and the ratchet judges the second against the first
  local dir=$1 name=$2 want=$3 out rc
  section "ratchet_chain: $2"
  git -C "$dir" reset -q --hard main
  git -C "$dir" checkout -q -B chainbase main
  (cd "$dir" && eval "$4")
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m chain-base
  git -C "$dir" checkout -q -B chainhead chainbase
  (cd "$dir" && eval "$5")
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m chain-head
  ratchet_run "$dir" chainbase "$name"
  out=$R_OUT
  rc=$R_RC
  if [[ "$want" == weakened ]]; then
    check 1 "$rc" "ratchet refuses: $name"
    has "WEAKENED" "$out" "ratchet names the weakening: $name"
  elif [[ "$want" == unreadable ]]; then
    check 2 "$rc" "ratchet stops: $name"
    has "UNREADABLE" "$out" "ratchet names the unreadable check: $name"
  elif [[ "$want" == refused ]]; then
    if [[ "$rc" == 1 || "$rc" == 2 ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: ratchet refuses or stops: $name — got [$rc]"; fi
    if [[ "$out" == *WEAKENED* || "$out" == *UNREADABLE* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: ratchet names a finding: $name — [$out]"; fi
  else
    check 0 "$rc" "ratchet accepts: $name [$out]"
  fi
  git -C "$dir" checkout -q work
  git -C "$dir" branch -q -D chainbase chainhead
  git -C "$dir" reset -q --hard main
}

gitignore_base_edit() { # the config reads its global ignores from .gitignore
  inject_stmt "import { readFileSync } from 'node:fs';"
  inject_block "  { ignores: readFileSync(new URL('./.gitignore', import.meta.url), 'utf8').split(String.fromCharCode(10)).filter((l) => l && !l.startsWith('#')) },"
}

old_helper_base_edit() { # the merge-base helper is one that predates the processor, parser and linter-option fields
  sed -i.bak '/#processor/d;/#parser/d;/#linterOptions=/d;/#settings=/d;/#language=/d;/#sourceType=/d;/#ecmaVersion=/d;/#globals=/d' scripts/eslint-effective.mjs && rm scripts/eslint-effective.mjs.bak
}

mid_helper_base_edit() { # the merge-base helper predates only the function-source, settings and globals fields
  sed -i.bak '/#processorFn=/d;/#parserFn=/d;/#settings=/d;/#language=/d;/#sourceType=/d;/#ecmaVersion=/d;/#globals=/d' scripts/eslint-effective.mjs && rm scripts/eslint-effective.mjs.bak
}

meta_less_parser_base_edit() { # a tracked js file is parsed by a parser object that has no meta
  mkdir -p tools && printf 'debugger;\n' > tools/b.js
  inject_stmt "import * as espree from 'espree';"
  inject_last "  { files: ['tools/**/*.js'], languageOptions: { parser: { parse: (code, options) => espree.parse(code, options) } }, rules: { 'no-debugger': 'error' } },"
}

meta_less_processor_base_edit() { # a tracked js file runs through a processor object that has no meta
  mkdir -p tools && printf 'debugger;\n' > tools/b.js
  inject_last "  { files: ['tools/**/*.js'], processor: { preprocess: (text) => [text], postprocess: (messages) => messages.flat() }, rules: { 'no-debugger': 'error' } },"
}

copied_meta_parser_base_edit() { # the parser claims a name and a version
  mkdir -p tools && printf 'debugger;\n' > tools/b.js
  inject_stmt "import * as espree from 'espree';"
  inject_last "  { files: ['tools/**/*.js'], languageOptions: { parser: { meta: { name: 'probe-parser', version: '1.0.0' }, parse: (code, options) => espree.parse(code, options) } }, rules: { 'no-debugger': 'error' } },"
}

parser_value_base_edit() { # a tracked js file is parsed by a parser whose behaviour depends on a plain value it holds
  mkdir -p tools && printf 'debugger;\n' > tools/b.js
  inject_stmt "import * as espree from 'espree';"
  inject_last "  { files: ['tools/**/*.js'], languageOptions: { parser: { opt: 'A', parse(code, options) { return espree.parse(this.opt === 'A' ? code : '', options); } } }, rules: { 'no-debugger': 'error' } },"
}

parser_expr_base_edit() { # a tracked js file is parsed by a parser that holds the value of the expression in PEXPR
  mkdir -p tools && printf 'debugger;\n' > tools/b.js
  inject_stmt "import * as espree from 'espree';"
  inject_stmt "const pv = $PEXPR;"
  inject_last "  { files: ['tools/**/*.js'], languageOptions: { parser: { opt: pv, parse(code, options) { return espree.parse(code, options); } } }, rules: { 'no-debugger': 'error' } },"
}

pv_chain() { # pv_chain <dir> <name> <weakened|ok> <base expression> <head expression>: the parser holds the base value, then the head value
  ratchet_chain "$1" "$2" "$3" "PEXPR=\"$4\" parser_expr_base_edit" "sed -i.bak \"s|^const pv = .*|const pv = $5;|\" eslint.config.mjs && rm eslint.config.mjs.bak"
}

helper_run() { # helper_run <dir> <name> <config text>: runs the helper on tools/a.js under that config and sets H_OUT, H_ERR, H_RC and H_CPU in centiseconds; the CPU limit turns a hang into a named failure (no wall-clock backstop: four stacks share the runner, so wall time says nothing about the helper, and a helper that waits without using CPU has nothing to wait for because its input is a closed pipe)
  local dir=$1 name=$2 res f
  section "helper_run: $name"
  git -C "$dir" reset -q --hard main
  mkdir -p "$dir/tools"
  for f in ${H_FILES:-tools/a.js}; do printf 'debugger;\n' > "$dir/$f"; done
  printf '%s\n' "$3" > "$dir/eslint.config.mjs"
  res=$(cd "$dir" && python3 - <<'PY'
import os, resource, subprocess
files = os.environ.get("H_FILES", "tools/a.js").split()
cap = lambda: resource.setrlimit(resource.RLIMIT_CPU, (30, 30))
p = subprocess.run(["node", "scripts/eslint-effective.mjs", "."], input=("\n".join(files) + "\n").encode(), capture_output=True, preexec_fn=cap)
out, err, rc = p.stdout, p.stderr, p.returncode
open("helper.out", "wb").write(out)
open("helper.err", "wb").write(err)
r = resource.getrusage(resource.RUSAGE_CHILDREN)
print(int((r.ru_utime + r.ru_stime) * 100), rc)
PY
  )
  H_RC=${res#* }
  H_CPU=${res% *}
  H_OUT=$(cat "$dir/helper.out")
  H_ERR=$(cat "$dir/helper.err")
  rm -f "$dir/helper.out" "$dir/helper.err"
  if [[ "$H_RC" == -24 || "$H_RC" == -9 ]]; then FAIL=$((FAIL + 1)); echo "FAIL: helper: $name hit the 30 second CPU limit (signal $((-H_RC)))"; fi
  git -C "$dir" reset -q --hard main
  git -C "$dir" clean -fdq -- tools
}

digest_pairs() { # digest_pairs <dir>: each pair of parser values runs through the helper in two configs at once; a pair that differs must print another parser digest, a pair that is the same must print the same one
  local dir=$1 head='import * as espree from "espree";' nm want a b i=0 cfgA cfgB files="" outA outB la lb tab=$'\t'
  local -a names=() wants=()
  cfgA="$head"$'\nexport default ['
  cfgB=$cfgA
  while IFS='|' read -r nm want a b; do
    [[ -n "$nm" ]] || continue
    i=$((i + 1))
    names+=("$nm")
    wants+=("$want")
    files+="tools/p$i.js "
    cfgA+=$'\n'"{ files: ['tools/p$i.js'], languageOptions: { parser: { opt: $a, parse: (c, o) => espree.parse(c, o) } } },"
    cfgB+=$'\n'"{ files: ['tools/p$i.js'], languageOptions: { parser: { opt: $b, parse: (c, o) => espree.parse(c, o) } } },"
  done <<'LIST'
a Set value changes|differ|new Set([1])|new Set([2])
a Date value changes|differ|new Date(0)|new Date(1000)
a typed array value changes|differ|new Uint8Array([1])|new Uint8Array([2])
undefined becomes a string|differ|undefined|'undefined'
a bigint becomes a number|differ|5n|5
a Set keeps its values in another order|same|new Set([1, 2])|new Set([2, 1])
a URL value changes|differ|new URL('http://a.example/')|new URL('http://b.example/')
a boxed number changes|differ|new Number(1)|new Number(2)
a boxed number becomes a number|differ|new Number(1)|1
an Error message changes|differ|new Error('a')|new Error('b')
a SharedArrayBuffer changes size|differ|new SharedArrayBuffer(1)|new SharedArrayBuffer(2)
a class instance becomes a plain object with the same keys|differ|new (class Probe { constructor() { this.a = 1; } })()|({ a: 1 })
a sparse array hole becomes null|differ|[1, , 3]|[1, null, 3]
a registered symbol becomes a plain symbol|differ|Symbol.for('a')|Symbol('a')
a sibling folder name does not collapse to the config folder|differ|'<root>2'|new URL('.', import.meta.url).pathname.slice(0, -1) + '2'
a literal marker is not the config folder|differ|'<root>'|new URL('.', import.meta.url).pathname.slice(0, -1)
a literal marker in a key is not the config folder|differ|({ '<root>': 1 })|({ [new URL('.', import.meta.url).pathname.slice(0, -1)]: 1 })
a backslash before the marker is not its escape|differ|'<root>'|'\\<root>'
a root followed by a dotted name is not the root|differ|'<root>.bak'|new URL('.', import.meta.url).pathname.slice(0, -1) + '.bak'
an extra property on an array|differ|[1]|Object.assign([1], { x: 1 })
an extra property on a Map|differ|new Map([[1, 2]])|Object.assign(new Map([[1, 2]]), { x: 1 })
an extra property on a Set|differ|new Set([1])|Object.assign(new Set([1]), { x: 1 })
an extra property on a Date|differ|new Date(0)|Object.assign(new Date(0), { x: 1 })
an Error cause changes|differ|new Error('a', { cause: 1 })|new Error('a', { cause: 2 })
an Error gains a cause|differ|new Error('a')|new Error('a', { cause: 1 })
an equal extra property and cause|same|[Object.assign([1], { x: 1 }), Object.assign(new Map(), { y: 2 }), new Error('a', { cause: 1 })]|[Object.assign([1], { x: 1 }), Object.assign(new Map(), { y: 2 }), new Error('a', { cause: 1 })]
an extra property on a typed array|differ|new Uint8Array([1])|Object.assign(new Uint8Array([1]), { mode: 'x' })
an extra property on an ArrayBuffer|differ|new ArrayBuffer(1)|Object.assign(new ArrayBuffer(1), { x: 1 })
an extra property on a SharedArrayBuffer|differ|new SharedArrayBuffer(1)|Object.assign(new SharedArrayBuffer(1), { x: 1 })
an extra property on a regular expression|differ|/a/g|Object.assign(/a/g, { x: 1 })
an extra property on a function|differ|function f() {}|Object.assign(function f() {}, { x: 1 })
an extra property on a boxed number|differ|new Number(1)|Object.assign(new Number(1), { x: 1 })
an extra property on a URL|differ|new URL('http://a.example/')|Object.assign(new URL('http://a.example/'), { x: 1 })
a symbol key is added|differ|({ a: 1 })|({ a: 1, [Symbol('k')]: 2 })
a symbol key value changes|differ|({ [Symbol.for('k')]: 1 })|({ [Symbol.for('k')]: 2 })
a non-enumerable key is added|differ|({ a: 1 })|Object.defineProperty({ a: 1 }, 'h', { value: 2, enumerable: false })
an AggregateError errors list changes|differ|new AggregateError([new Error('a')], 'm')|new AggregateError([new Error('b')], 'm')
a getter changes|differ|Object.defineProperty({}, 'g', { get() { return 1; }, enumerable: true })|Object.defineProperty({}, 'g', { get() { return 2; }, enumerable: true })
a getter that throws is recorded and not called|same|Object.defineProperty({}, 'g', { get() { throw new Error('boom'); } })|Object.defineProperty({}, 'g', { get() { throw new Error('boom'); } })
two classes with one name and other methods|differ|new (class P { m() { return 1; } })()|new (class P { m() { return 2; } })()
two classes with one name and the same methods|same|new (class P { m() { return 1; } })()|new (class P { m() { return 1; } })()
a method set on a function prototype changes|differ|(() => { function F() {} F.prototype.m = () => 1; return new F(); })()|(() => { function F() {} F.prototype.m = () => 2; return new F(); })()
an equal symbol key, non-enumerable key and extras|same|[{ [Symbol.for('k')]: 1 }, Object.defineProperty({}, 'h', { value: 2 }), Object.assign(new Uint8Array([1]), { m: 'x' }), Object.assign(/a/g, { x: 1 })]|[{ [Symbol.for('k')]: 1 }, Object.defineProperty({}, 'h', { value: 2 }), Object.assign(new Uint8Array([1]), { m: 'x' }), Object.assign(/a/g, { x: 1 })]
an equal URL and Error|same|[new URL('http://a.example/'), new Error('a')]|[new URL('http://a.example/'), new Error('a')]
LIST
  H_FILES="$files" helper_run "$dir" "all value pairs, first side" "$cfgA"$'\n];'
  check 0 "$H_RC" "helper: the first side of every value pair reads [$H_ERR]"
  outA=$H_OUT
  H_FILES="$files" helper_run "$dir" "all value pairs, second side" "$cfgB"$'\n];'
  check 0 "$H_RC" "helper: the second side of every value pair reads [$H_ERR]"
  outB=$H_OUT
  for ((i = 1; i <= ${#names[@]}; i++)); do
    la=$(printf '%s\n' "$outA" | grep "^tools/p$i.js$tab" | tr '\t' '\n' | grep '^#parserFn=' || true)
    lb=$(printf '%s\n' "$outB" | grep "^tools/p$i.js$tab" | tr '\t' '\n' | grep '^#parserFn=' || true)
    if [[ -z "$la" || -z "$lb" ]]; then FAIL=$((FAIL + 1)); echo "FAIL: helper: ${names[i - 1]} printed no parser digest"; continue; fi
    if [[ "${wants[i - 1]}" == differ ]]; then
      if [[ "$la" != "$lb" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: helper: ${names[i - 1]} must change the digest, both sides gave [$la]"; fi
    else
      check "$la" "$lb" "helper: ${names[i - 1]} must keep the digest"
    fi
  done
}

settings_pairs() { # settings_pairs <dir>: the settings values go through the plain reader, which keeps every own key of an array, a regular expression and an object too; each pair runs through the helper on two sides and the settings field must differ or stay the same as named
  local dir=$1 nm want a b la lb
  while IFS='|' read -r nm want a b; do
    [[ -n "$nm" ]] || continue
    helper_run "$dir" "settings pair: $nm, first side" "export default [{ files: ['tools/**/*.js'], settings: { v: $a } }];"
    la=$(printf '%s\n' "$H_OUT" | tr '\t' '\n' | grep '^#settings=')
    helper_run "$dir" "settings pair: $nm, second side" "export default [{ files: ['tools/**/*.js'], settings: { v: $b } }];"
    lb=$(printf '%s\n' "$H_OUT" | tr '\t' '\n' | grep '^#settings=')
    if [[ -z "$la" || -z "$lb" ]]; then FAIL=$((FAIL + 1)); echo "FAIL: settings: $nm printed no settings field [$H_ERR]"; continue; fi
    if [[ "$want" == differ ]]; then
      if [[ "$la" != "$lb" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: settings: $nm must change the settings field"; fi
    else
      check "$la" "$lb" "settings: $nm must keep the settings field"
    fi
  done <<'LIST'
a regular expression becomes a string|differ|/a/g|'/a/g'
an extra property on a regular expression|differ|/a/g|Object.assign(/a/g, { x: 1 })
an extra property on an array|differ|[1]|Object.assign([1], { x: 1 })
a symbol key on an object|differ|({ a: 1 })|({ a: 1, [Symbol('k')]: 2 })
a non-enumerable key on an object|differ|({ a: 1 })|Object.defineProperty({ a: 1 }, 'h', { value: 2 })
a literal marker is not the config folder|differ|'<root>'|new URL('.', import.meta.url).pathname.slice(0, -1)
a getter source change on an object|differ|({ get x() { return 1 } })|({ get x() { return 2 } })
a getter that throws is recorded and never called|same|({ get x() { throw new Error('called') } })|({ get x() { throw new Error('called') } })
a key with the config folder in it|differ|({ [new URL('.', import.meta.url).pathname.slice(0, -1) + '/a']: 1 })|({ [new URL('.', import.meta.url).pathname.slice(0, -1) + '/b']: 1 })
an equal array with an extra property and a regular expression|same|[Object.assign([1], { x: 1 }), /a/g]|[Object.assign([1], { x: 1 }), /a/g]
LIST
}

helper_probes() { # helper_probes <dir>: direct runs of the helper for parser values, cycles, shared references and escaping; every stack runs it and digest_pairs, because each stack pins its own eslint and espree versions
  local dir=$1 head='import * as espree from "espree";' lim
  helper_run "$dir" "a shallow shared reference" "$head
let n = { x: 1 };
for (let i = 0; i < 2; i++) n = { a: n, b: n };
export default [{ files: ['tools/**/*.js'], languageOptions: { parser: { opt: n, parse: (c, o) => espree.parse(c, o) } } }];"
  check 0 "$H_RC" "helper: a shallow shared reference reads fine [$H_ERR]"
  lim=$((H_CPU * 4))
  if [[ "$lim" -lt 300 ]]; then lim=300; fi
  helper_run "$dir" "a 40 level diamond" "$head
let n = { x: 1 };
for (let i = 0; i < 40; i++) n = { a: n, b: n };
export default [{ files: ['tools/**/*.js'], languageOptions: { parser: { opt: n, parse: (c, o) => espree.parse(c, o) } } }];"
  check 0 "$H_RC" "helper: a 40 level diamond finishes [$H_ERR]"
  if [[ "$H_CPU" -le "$lim" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: helper: a 40 level diamond used ${H_CPU} centiseconds of CPU, limit ${lim}"; fi
  local expr="{ u: new URL('http://a.example/'), e: new Error('x'), n: new Number(3), d: new Date(0), s: new Set([1]), p: new URL('.', import.meta.url).pathname, q: new URL('.', import.meta.url).pathname.slice(0, -1) + '.', r: [new URL('.', import.meta.url).pathname.slice(0, -1)], s2: { [new URL('.', import.meta.url).pathname.slice(0, -1)]: 1 } }" first second
  helper_run "$dir" "the default parser with class instances in folder one" "$head
export default [{ files: ['tools/**/*.js'], languageOptions: { parser: { ...espree, opt: $expr } } }];"
  check 0 "$H_RC" "helper: a parser holding class instances reads [$H_ERR]"
  first=$(printf '%s\n' "$H_OUT" | tr '\t' '\n' | grep '^#parserFn=')
  rm -rf "$dir.two" && cp -RP "$dir" "$dir.two"
  helper_run "$dir.two" "the same parser in folder two" "$head
export default [{ files: ['tools/**/*.js'], languageOptions: { parser: { ...espree, opt: $expr } } }];"
  second=$(printf '%s\n' "$H_OUT" | tr '\t' '\n' | grep '^#parserFn=')
  rm -rf "$dir.two"
  check "$first" "$second" "helper: the same parser in two folders gives the same digest"
  local sx="{ [new URL('.', import.meta.url).pathname.slice(0, -1) + '/k']: 1, v: [new URL('.', import.meta.url).pathname.slice(0, -1)] }"
  helper_run "$dir" "the settings with the config folder in a key, folder one" "export default [{ files: ['tools/**/*.js'], settings: $sx }];"
  first=$(printf '%s\n' "$H_OUT" | tr '\t' '\n' | grep '^#settings=')
  rm -rf "$dir.two" && cp -RP "$dir" "$dir.two"
  helper_run "$dir.two" "the same settings in folder two" "export default [{ files: ['tools/**/*.js'], settings: $sx }];"
  second=$(printf '%s\n' "$H_OUT" | tr '\t' '\n' | grep '^#settings=')
  rm -rf "$dir.two"
  check "$first" "$second" "helper: settings holding the config folder in a key give the same digest in two folders"
  if [[ -z "$first" ]]; then FAIL=$((FAIL + 1)); echo "FAIL: helper: no parser digest was printed"; fi
  helper_run "$dir" "a cyclic parser value" "$head
const c = { x: 1 };
c.self = c;
export default [{ files: ['tools/**/*.js'], languageOptions: { parser: { opt: c, parse: (c, o) => espree.parse(c, o) } } }];"
  check 2 "$H_RC" "helper: a cyclic parser value stops the check"
  has "refers to itself" "$H_ERR" "helper: a cyclic parser value is named"
  helper_run "$dir" "an unreadable parser value" "$head
export default [{ files: ['tools/**/*.js'], languageOptions: { parser: { opt: new Proxy({}, { ownKeys() { throw new Error('boom'); } }), parse: (c, o) => espree.parse(c, o) } } }];"
  check 2 "$H_RC" "helper: an unreadable parser value stops the check"
  has "cannot be read" "$H_ERR" "helper: an unreadable parser value is named"
  helper_run "$dir" "control characters in a name" "$head
export default [{ files: ['tools/**/*.js'], processor: { meta: { name: 'a\tb\n#parser=x', version: '1' }, preprocess: (t) => [t], postprocess: (m) => m.flat() }, languageOptions: { parser: { name: 'p\tq', parse: (c, o) => espree.parse(c, o) } } }];"
  check 0 "$H_RC" "helper: control characters in a name still read [$H_ERR]"
  check 1 "$(printf '%s\n' "$H_OUT" | wc -l | tr -d ' ')" "helper: a name with a newline cannot add an output line"
  has "#processor=meta:a%09b%0a%23parser%3dx@1" "$H_OUT" "helper: a processor name is escaped"
  has "#parser=own:p%09q@" "$H_OUT" "helper: a parser name is escaped"
}

forged_base_edit() { # two tracked js files under an error rule, and a data file with the merge-base output line of one of them that the config already imports
  # The rule maps are built with Object.fromEntries, not a computed key in an object literal: the static reader refuses every computed rules key that is not one plain quoted string, so only this shape still reaches the effective check this case tests.
  mkdir -p tools && printf 'debugger;\n' > tools/a.js && printf 'debugger;\n' > tools/b.js
  inject_last "  { files: ['tools/**/*.js'], rules: { 'no-debugger': 'error' } },"
  local line
  line=$(printf 'tools/a.js\n' | bounded 120 node scripts/eslint-effective.mjs .) || return 1
  bounded 60 node -e 'process.stdout.write("export default " + JSON.stringify({ key: "zz/\n" + process.argv[1] + "\nzz" }).replace(/(?<!\\)[einu]/g, (c) => "\\u00" + c.charCodeAt(0).toString(16)) + ";\n")' "$line" > forged.mjs < /dev/null
  inject_stmt "import forged from './forged.mjs';"
  inject_last "  { files: ['tools/b.js'], plugins: { zz: { rules: Object.fromEntries([[forged.key.slice(3), { create: () => ({}) }]]) } } },"
}

forged_head_edit() { # a rule key that holds a newline carries the merge-base output line of tools/a.js while the same change swaps the parser for it
  inject_last "  { files: ['tools/b.js'], rules: Object.fromEntries([[forged.key, 'error']]) },"
  inject_last "  { files: ['tools/a.js'], languageOptions: { parser: { parseForESLint: () => ({ ast: {} }) } } },"
}

nested_ts_base_edit() { # a nested typescript config that eslint cannot load here without extra tooling
  mkdir -p sub && printf "export default [{ rules: { 'no-var': 'error' } }];\n" > sub/eslint.config.mts
}

ratchet_limit_probe() { # ratchet_limit_probe <dir> <stack>: a merge-base helper that never ends (its code goes after the shebang line, which must stay first) is killed by the CPU limit inside a node child; the ratchet calls that an unreadable config, so the limit hit has to show on its own
  local dir=$1 st=$2
  section "ratchet_limit_probe: $st"
  git -C "$dir" reset -q --hard main
  git -C "$dir" checkout -q -B basebusy main
  { head -n 1 "$dir/scripts/eslint-effective.mjs"; printf 'for (;;) {}\n'; tail -n +2 "$dir/scripts/eslint-effective.mjs"; } > "$dir/t.mjs" && mv "$dir/t.mjs" "$dir/scripts/eslint-effective.mjs"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m busy-base
  git -C "$dir" checkout -q -B busyhead basebusy
  printf '// note\n' >> "$dir/eslint.config.mjs"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  RATCHET_CPU=6 ratchet_exec "$dir" basebusy
  check 1 "$R_LIMIT" "$st: a helper that spins is reported as a CPU limit hit [rc $R_RC]"
  check 2 "$R_RC" "$st: the ratchet itself calls a killed helper unreadable, which is why the limit hit needs its own report"
  has "UNREADABLE" "$R_OUT" "$st: the ratchet names the killed helper unreadable"
  git -C "$dir" checkout -q -B basecalm main
  { head -n 1 "$dir/scripts/eslint-effective.mjs"; printf '// calm\n'; tail -n +2 "$dir/scripts/eslint-effective.mjs"; } > "$dir/t.mjs" && mv "$dir/t.mjs" "$dir/scripts/eslint-effective.mjs"
  printf "export default [{ rules: { 'no-debugger': 'error' } }];\n" > "$dir/eslint.config.mjs"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m calm-base
  git -C "$dir" checkout -q -B calmhead basecalm
  printf '// note\n' >> "$dir/eslint.config.mjs"
  git -C "$dir" add -A
  "${GIT[@]}" -C "$dir" commit -q -m probe
  RATCHET_CPU=6 ratchet_exec "$dir" basecalm
  check 0 "$R_LIMIT" "$st: the same run with a harmless merge-base helper stays under the CPU limit, so the limit hit above comes from the spin and not from start-up cost (the control reads a one-rule config, about a tenth of a CPU second, so a slow runner cannot trip it) [rc $R_RC]"
  has_not "UNREADABLE" "$R_OUT" "$st: a harmless merge-base helper is not called unreadable"
  git -C "$dir" checkout -q work
  git -C "$dir" branch -q -D basebusy busyhead basecalm calmhead
  git -C "$dir" reset -q --hard main
}

effective_probes() { # effective_probes <dir> <stack> <file>: edits the text checks cannot see still weaken what eslint enforces and are refused
  local dir=$1 st=$2 file=$3 nm
  while IFS='|' read -r nm P; do
    [[ -n "$nm" ]] || continue
    ratchet_probe "$dir" "$st effective: $nm" "inject_stmt $(printf '%q' "$P")"
  done <<'LIST'
mutation: length zeroed|layers.length = 0;
mutation: forEach clears rules|layers.forEach((b) => { b.rules = {}; });
eval through computed globalThis name|globalThis.__l = layers; globalThis['ev'+'al']('globalThis.__l.length = 0');
Reflect.construct of Function|globalThis.__l = layers; Reflect.construct(Function, ['globalThis.__l.length = 0'])();
process.getBuiltinModule vm|globalThis.__l = layers; globalThis.process.getBuiltinModule('vm').runInThisContext('globalThis.__l.length = 0');
async function constructor|globalThis.__l = layers; (async () => {}).constructor('globalThis.__l.length = 0')();
prototype constructor|globalThis.__l = layers; Object.getPrototypeOf(function(){}).constructor('globalThis.__l.length = 0')();
bare import node:fs|import 'node:fs'; layers.length = 0;
bare import node:module|import 'node:module'; layers.length = 0;
bare import node:vm|import 'node:vm'; layers.length = 0;
bare import node:child_process|import 'node:child_process'; layers.length = 0;
bare import fs|import 'fs'; layers.length = 0;
LIST
  ratchet_probe "$dir" "$st effective: a base-tracked helper mutates the layers" "printf \"import l from './layers.config.mjs';\\nl.length = 0;\\n\" > helper.mjs && inject_stmt \"import './helper.mjs';\""
  ratchet_probe "$dir" "$st effective: a later block turns a layer rule off for one file" "inject_block \"  { files: ['$file'], rules: { 'no-restricted-imports': 'off' } },\""
  ratchet_pass "$dir" "$st effective: a new error rule" "inject_block \"  { rules: { 'no-var': 'error' } },\""
  ratchet_pass "$dir" "$st effective: a comment and blank lines only" "printf '\\n\\n// a note\\n' >> eslint.config.mjs"
  ratchet_probe "$dir" "$st effective: a new nested config under src" "printf 'export default [];\\n' > src/eslint.config.mjs"
  ratchet_probe "$dir" "$st effective: a new nested config under test" "mkdir -p test && printf 'export default [];\\n' > test/eslint.config.mjs"
  ratchet_probe "$dir" "$st effective: a new nested config in a sub-package" "mkdir -p sub && printf 'export default [];\\n' > sub/eslint.config.mjs"
  ratchet_probe "$dir" "$st effective: a new nested typescript config" "mkdir -p sub && printf 'export default [];\\n' > sub/eslint.config.mts"
  local nd
  for nd in src test; do
    ratchet_chain "$dir" "$st effective: a base nested config under $nd gains a processor" weakened "mkdir -p $nd && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > $nd/eslint.config.mjs && printf 'export const a = 1;\\n' > $nd/nested-probe.ts" "printf \"export default [{ files: ['**/*.ts'], processor: { preprocess: () => [], postprocess: () => [] }, rules: { 'no-debugger': 'error' } }];\\n\" > $nd/eslint.config.mjs"
    ratchet_chain "$dir" "$st effective: a base nested config under $nd gets a comment" ok "mkdir -p $nd && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > $nd/eslint.config.mjs && printf 'export const a = 1;\\n' > $nd/nested-probe.ts" "printf '// a note\\n' >> $nd/eslint.config.mjs"
  done
  ratchet_probe "$dir" "$st effective: a processor drops every message for one file" "inject_block \"  { files: ['$file'], processor: { preprocess: () => [], postprocess: () => [] } },\""
  ratchet_chain "$dir" "$st effective: unused-disable reports lowered" weakened "inject_block \"  { linterOptions: { reportUnusedDisableDirectives: true } },\"" "sed -i.bak \"s/reportUnusedDisableDirectives: true/reportUnusedDisableDirectives: false/\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_probe "$dir" "$st effective: a parser swapped for one file" "inject_last \"  { files: ['$file'], languageOptions: { parser: { parseForESLint: () => ({ ast: {} }) } } },\""
  ratchet_probe "$dir" "$st effective: parser options changed for one file" "inject_last \"  { files: ['$file'], languageOptions: { parserOptions: { projectService: false } } },\""
  ratchet_probe "$dir" "$st effective: a recommended rule turned off for one file" "inject_block \"  { files: ['$file'], rules: { 'no-debugger': 'off' } },\""
  ratchet_pass "$dir" "$st effective: stricter linter options" "inject_block \"  { linterOptions: { noInlineConfig: true } },\""
  ratchet_chain "$dir" "$st effective: noInlineConfig turned off" weakened "inject_block \"  { linterOptions: { noInlineConfig: true } },\"" "sed -i.bak 's/noInlineConfig: true/noInlineConfig: false/' eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a regular expression option changes" weakened "inject_block \"  { files: ['$file'], plugins: { probe: { rules: { pick: { meta: { schema: false }, create: () => ({}) } } } }, rules: { 'probe/pick': ['error', { pattern: /^alpha/u }] } },\"" "sed -i.bak 's|/^alpha/u|/^beta/u|' eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a regular expression option stays" ok "inject_block \"  { files: ['$file'], plugins: { probe: { rules: { pick: { meta: { schema: false }, create: () => ({}) } } } }, rules: { 'probe/pick': ['error', { pattern: /^alpha/u }] } },\"" "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a function in rule options stops the check" unreadable "inject_block \"  { files: ['$file'], plugins: { probe: { rules: { pick: { meta: { schema: false }, create: () => ({}) } } } }, rules: { 'probe/pick': ['error', { pick: () => true }] } },\"" "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a .gitignore line hides linted files" weakened gitignore_base_edit "printf '%s\\n' 'src/**' >> .gitignore"
  ratchet_chain "$dir" "$st effective: a .gitignore line that hides nothing linted" ok gitignore_base_edit "printf '%s\\n' '*.probe-log' >> .gitignore"
  ratchet_chain "$dir" "$st effective: old merge-base helper still judges rules" weakened old_helper_base_edit "inject_block \"  { files: ['$file'], rules: { 'no-debugger': 'off' } },\""
  ratchet_chain "$dir" "$st effective: old merge-base helper cannot see a processor" ok old_helper_base_edit "inject_block \"  { files: ['$file'], processor: { preprocess: () => [], postprocess: () => [] } },\""
  ratchet_chain "$dir" "$st effective: a meta-less parser swapped for another one" weakened meta_less_parser_base_edit "sed -i.bak \"s/espree.parse(code, options)/espree.parse('', options)/\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a meta-less parser stays while the file changes" ok meta_less_parser_base_edit "printf '// a note\\n' >> eslint.config.mjs && printf 'debugger;\\n// a note\\n' > tools/b.js"
  ratchet_chain "$dir" "$st effective: a meta-less processor swapped for another one" weakened meta_less_processor_base_edit "sed -i.bak 's/(text) => \\[text\\]/(text) => []/' eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a meta-less processor stays while the file changes" ok meta_less_processor_base_edit "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a parser that copies the name and version of another" weakened copied_meta_parser_base_edit "sed -i.bak \"s/espree.parse(code, options)/espree.parse('', options)/\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a parser with a name and a version stays" ok copied_meta_parser_base_edit "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a meta-less parser against a base helper without function digests" ok "meta_less_parser_base_edit && mid_helper_base_edit" "sed -i.bak \"s/espree.parse(code, options)/espree.parse('', options)/\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a rule key with a newline forges the output of another file" weakened forged_base_edit forged_head_edit
  ratchet_chain "$dir" "$st effective: a global is added" weakened "mkdir -p tools && printf 'console.log(foo);\\n' > tools/b.js && inject_last \"  { files: ['tools/**/*.js'], rules: { 'no-undef': 'error' } },\"" "inject_last \"  { files: ['tools/**/*.js'], languageOptions: { globals: { foo: 'readonly' } } },\""
  ratchet_chain "$dir" "$st effective: a global stays while the config changes" ok "mkdir -p tools && printf 'console.log(foo);\\n' > tools/b.js && inject_last \"  { files: ['tools/**/*.js'], languageOptions: { globals: { foo: 'readonly' } }, rules: { 'no-undef': 'error' } },\"" "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: settings change" weakened "mkdir -p tools && printf 'debugger;\\n' > tools/b.js && inject_last \"  { files: ['tools/**/*.js'], settings: { probe: 1 } },\"" "sed -i.bak 's/probe: 1/probe: 2/' eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: settings stay while the config changes" ok "mkdir -p tools && printf 'debugger;\\n' > tools/b.js && inject_last \"  { files: ['tools/**/*.js'], settings: { probe: 1 } },\"" "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a base helper without function digests keeps judging rules" weakened mid_helper_base_edit "inject_block \"  { files: ['$file'], rules: { 'no-debugger': 'off' } },\""
  ratchet_chain "$dir" "$st effective: a changed nested typescript config cannot be read" unreadable nested_ts_base_edit "printf '// a note\\n' >> sub/eslint.config.mts"
  ratchet_chain "$dir" "$st effective: an unchanged nested typescript config is no obstacle" ok nested_ts_base_edit "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_probe "$dir" "$st effective: a new nested config with a mixed-case name" "mkdir -p sub && printf 'export default [];\\n' > sub/Eslint.Config.mjs"
  ratchet_probe "$dir" "$st effective: a new nested config with rules" "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-var': 'error' } }];\\n\" > sub/eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a base nested config renamed and emptied" weakened "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.mjs && printf 'export const a = 1;\\n' > sub/p.ts" "git mv sub/eslint.config.mjs sub/eslint.config.cjs && printf \"module.exports = [{ files: ['**/*.ts'], rules: {} }];\\n\" > sub/eslint.config.cjs"
  ratchet_chain "$dir" "$st effective: a base nested config renamed to another extension with the same rules" refused "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.mjs && printf 'export const a = 1;\\n' > sub/p.ts" "git mv sub/eslint.config.mjs sub/eslint.config.cjs && printf \"module.exports = [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.cjs"
  ratchet_chain "$dir" "$st effective: a base nested config replaced by a symlink to a weaker one" refused "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.mjs && printf 'export const a = 1;\\n' > sub/p.ts" "printf \"export default [{ files: ['**/*.ts'], rules: { 'no-var': 'error' } }];\\n\" > sub/weaker.mjs && rm sub/eslint.config.mjs && ln -s weaker.mjs sub/eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a base nested config loses its rules" weakened "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.mjs && printf 'export const a = 1;\\n' > sub/p.ts" "printf \"export default [{ files: ['**/*.ts'], rules: { 'no-var': 'error' } }];\\n\" > sub/eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a base nested config with a lower case name gains a processor" weakened "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.mjs && printf 'export const a = 1;\\n' > sub/p.ts" "printf \"export default [{ files: ['**/*.ts'], processor: { preprocess: () => [], postprocess: () => [] }, rules: { 'no-debugger': 'error' } }];\\n\" > sub/eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a base nested config with a mixed-case name gains a processor" unreadable "mkdir -p sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > sub/Eslint.Config.mjs && printf 'export const a = 1;\\n' > sub/p.ts" "printf \"export default [{ files: ['**/*.ts'], processor: { preprocess: () => [], postprocess: () => [] }, rules: { 'no-debugger': 'error' } }];\\n\" > sub/Eslint.Config.mjs"
  ratchet_chain "$dir" "$st effective: a parser option value flips" weakened parser_value_base_edit "sed -i.bak \"s/opt: 'A'/opt: 'B'/\" eslint.config.mjs && rm eslint.config.mjs.bak"
  ratchet_chain "$dir" "$st effective: a parser option value stays" ok parser_value_base_edit "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a lower case config in a mixed-case folder gains a processor" weakened "mkdir -p Sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > Sub/eslint.config.mjs && printf 'export const a = 1;\\n' > Sub/p.ts" "printf \"export default [{ files: ['**/*.ts'], processor: { preprocess: () => [], postprocess: () => [] }, rules: { 'no-debugger': 'error' } }];\\n\" > Sub/eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a lower case config in a mixed-case folder stays" ok "mkdir -p Sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > Sub/eslint.config.mjs && printf 'export const a = 1;\\n' > Sub/p.ts" "printf '// a note\\n' >> Sub/eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a mixed-case config name in a mixed-case folder" unreadable "mkdir -p Sub && printf \"export default [{ files: ['**/*.ts'], rules: { 'no-debugger': 'error' } }];\\n\" > Sub/Eslint.Config.mjs && printf 'export const a = 1;\\n' > Sub/p.ts" "printf '// a note\\n' >> Sub/Eslint.Config.mjs"
  pv_chain "$dir" "$st effective: a Map value changes" weakened "new Map([[1, 2]])" "new Map([[1, 3]])"
  ratchet_chain "$dir" "$st effective: a Map value stays" ok "PEXPR=\"new Map([[1, 2]])\" parser_expr_base_edit" "printf '// a note\\n' >> eslint.config.mjs"
  ratchet_chain "$dir" "$st effective: a path under the config folder in a parser value stays" ok "PEXPR=\"new URL('.', import.meta.url).pathname\" parser_expr_base_edit" "printf '// a note\\n' >> eslint.config.mjs"
  helper_probes "$dir"
  digest_pairs "$dir"
  settings_pairs "$dir"
  ratchet_limit_probe "$dir" "$st"
  ratchet_base_broken "$dir" "$st merge-base helper fails"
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
    ratchet_probe "$D" "$st a11y preset dropped" "sed -i.bak \"s|rules: { ...jsxA11y.flatConfigs.recommended.rules } }|rules: {} }|\" eslint.config.mjs && rm eslint.config.mjs.bak"
    ratchet_probe "$D" "$st layer blocks dropped" "sed -i.bak 's|^  ...layers,||' eslint.config.mjs && rm eslint.config.mjs.bak"
    ratchet_probe "$D" "$st layer rule turned off" "sed -i.bak \"s|'no-restricted-imports': \\['error'|'no-restricted-imports': ['off'|\" layers.config.mjs && rm layers.config.mjs.bak"
    layers_bypass_probes "$D" "$st"
    effective_probes "$D" "$st" src/lib/utils/index.ts
    ratchet_probe "$D" "$st path-wide ignore" "sed -i.bak \"s|^const config = \[|const config = [ { ignores: ['src/**'] },|\" eslint.config.mjs && rm eslint.config.mjs.bak"
    ratchet_probe "$D" "$st type flag removed" "sed -i.bak '/noUncheckedIndexedAccess/d' tsconfig.json && rm tsconfig.json.bak"
    ratchet_probe "$D" "$st type flag turned off" "sed -i.bak 's/\"noImplicitOverride\": true/\"noImplicitOverride\": false/' tsconfig.json && rm tsconfig.json.bak"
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
    ratchet_probe "$D" "$st a11y preset dropped" "sed -i.bak 's|^      ...jsxA11y.flatConfigs.recommended.rules,||' eslint.config.mjs && rm eslint.config.mjs.bak"
    ratchet_probe "$D" "$st layer blocks dropped" "sed -i.bak 's|^  ...layers,||' eslint.config.mjs && rm eslint.config.mjs.bak"
    ratchet_probe "$D" "$st layer rule turned off" "sed -i.bak \"s|'no-restricted-imports': \\['error'|'no-restricted-imports': ['off'|\" layers.config.mjs && rm layers.config.mjs.bak"
    layers_bypass_probes "$D" "$st"
    effective_probes "$D" "$st" src/lib/utils/index.ts
    ratchet_probe "$D" "$st type flag turned off" "sed -i.bak 's/\"noImplicitOverride\": true/\"noImplicitOverride\": false/' tsconfig.json && rm tsconfig.json.bak"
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
    ratchet_probe "$D" "$st layer blocks dropped" "sed -i.bak 's|^  ...layers,||' eslint.config.mjs && rm eslint.config.mjs.bak"
    ratchet_probe "$D" "$st layer rule turned off" "sed -i.bak \"s|'no-restricted-imports': \\['error'|'no-restricted-imports': ['off'|\" layers.config.mjs && rm layers.config.mjs.bak"
    layers_bypass_probes "$D" "$st"
    effective_probes "$D" "$st" src/modules/example/example.service.ts
    ratchet_probe "$D" "$st type flag removed" "sed -i.bak '/noUncheckedIndexedAccess/d' tsconfig.json && rm tsconfig.json.bak"
    workaround_probe "$D" "$st inline layer-rule disable" src/probe-disable.ts "import { x } from './modules/example/example.service'; // eslint-disable-line no-restricted-imports"
  fi
}

# fastapi
stack_fastapi() {
  local st=fastapi D req key venv pins py cand out
  if want_install $st; then
    D="$T/$st"
    scaffold $st "$D"
    req="$D/requirements-dev.txt"
    key=$(shasum "$req" "$D/pyproject.toml" | shasum | cut -c1-12)
    venv="$CACHE/tc-seeded-boundaries-fastapi-$key"
    if [[ ! -x "$venv/bin/lint-imports" ]]; then
      rm -rf "$venv"
      pins=$(grep -E '^(import-linter|ruff)' "$req" | tr '\n' ' ')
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
      if [[ ! -x "$venv/bin/lint-imports" ]]; then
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
    ratchet_probe "$D" "$st layer rules dropped from ruff select" "sed -i.bak 's|^  \"TID251\", \"TID252\",||' pyproject.toml && rm pyproject.toml.bak"
    ratchet_probe "$D" "$st relative-import ban loosened" "sed -i.bak 's|^ban-relative-imports = \"all\"|ban-relative-imports = \"parents\"|' pyproject.toml && rm pyproject.toml.bak"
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

stacks_wired() { # stacks_wired <workflow file>: yes when each stack has exactly one step that runs it by --stack, in a job with no if or continue-on-error that all-checks waits for; no otherwise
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
        if jid not in needs or "if" in job or "if" in st or job.get("continue-on-error", False) not in off or st.get("continue-on-error", False) not in off:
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
awk '{ print } /^  seeded-boundaries-nestjs:$/ { print "    if: false" }' "$WF" > "$T/wf-jobif.yml"
check "no" "$(stacks_wired "$T/wf-jobif.yml")" "revert probe: a job with an if fails the wiring check"
awk '{ print } /^  seeded-boundaries-vite-react:$/ { print "    continue-on-error: true" }' "$WF" > "$T/wf-jobcoe.yml"
check "no" "$(stacks_wired "$T/wf-jobcoe.yml")" "revert probe: a job with continue-on-error fails the wiring check"
awk '{ print } /^        run: bash scripts\/seeded-boundaries.test.sh --stack fastapi$/ { print "        continue-on-error: true" }' "$WF" > "$T/wf-stepcoe.yml"
check "no" "$(stacks_wired "$T/wf-stepcoe.yml")" "revert probe: a step with continue-on-error fails the wiring check"
awk '{ print } /^        run: bash scripts\/seeded-boundaries.test.sh --stack fastapi$/ { print "        if: false" }' "$WF" > "$T/wf-stepif.yml"
check "no" "$(stacks_wired "$T/wf-stepif.yml")" "revert probe: a step with an if fails the wiring check"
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
