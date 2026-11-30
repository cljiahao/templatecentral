#!/usr/bin/env bash
# scripts/eslint-effective.test.sh — tests for the value reader and the wall bound of the seeded eslint-effective.mjs, with a stub eslint so no install is needed.
# Each case runs the real helper in a scratch project whose stub eslint returns a crafted effective config; two different values must read differently and equal ones must read alike.
# Limits are CPU limits read back from the child (a wall clock would flake on a busy runner); the one wall bound under test is the helper's own.
# Usage: bash scripts/eslint-effective.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HELPER="$REPO_ROOT/skills/scaffold/shared/template-ts/scripts/eslint-effective.mjs"

PASS=0
FAIL=0
check() { # check <want> <got> <description>
  if [[ "$1" == "$2" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — expected [$1], got [$2]"; fi
}
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
if ! command -v node > /dev/null 2>&1 || ! command -v python3 > /dev/null 2>&1; then
  echo "eslint-effective.test: node and python3 are needed. Fix: install them." >&2
  exit 2
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/ee.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

project() { # project <dir> <helper>: a scratch project with a stub eslint that returns what cfg.cjs builds
  mkdir -p "$1/node_modules/eslint" "$1/scripts"
  cp "$2" "$1/scripts/eslint-effective.mjs"
  printf 'export default [];\n' > "$1/eslint.config.mjs"
  printf '{}\n' > "$1/package.json"
  cat > "$1/node_modules/eslint/index.js" <<'STUB'
exports.ESLint = class {
  async calculateConfigForFile() {
    return require('../../cfg.cjs')();
  }
};
STUB
}

run_helper() { # run_helper <dir> <js expression for parserOptions.v> [cpu seconds]: sets H_OUT, H_ERR, H_RC and H_CPU (centiseconds of CPU, all children included)
  local dir=$1 res
  printf 'module.exports = () => ({ languageOptions: { parserOptions: { v: %s } } });\n' "$2" > "$dir/cfg.cjs"
  res=$(cd "$dir" && H_CAP="${3:-30}" python3 -I - <<'PY'
import os, resource, subprocess
cap = int(os.environ["H_CAP"])
p = subprocess.run(["node", "scripts/eslint-effective.mjs", "."], input=b"tools/a.js\n", capture_output=True, preexec_fn=lambda: resource.setrlimit(resource.RLIMIT_CPU, (cap, cap)))
open("helper.out", "wb").write(p.stdout)
open("helper.err", "wb").write(p.stderr)
r = resource.getrusage(resource.RUSAGE_CHILDREN)
print(int((r.ru_utime + r.ru_stime) * 100), p.returncode)
PY
  )
  H_RC=${res#* }
  H_CPU=${res% *}
  H_OUT=$(cat "$dir/helper.out")
  H_ERR=$(cat "$dir/helper.err")
  rm -f "$dir/helper.out" "$dir/helper.err"
}

options_of() { # options_of <output>: the #parserOptions field
  printf '%s\n' "$1" | tr '\t' '\n' | sed -n 's/^#parserOptions=//p'
}

reading() { # reading <dir> <expression>: the parserOptions text of an expression, empty when the helper fails
  run_helper "$1" "$2"
  if [[ "$H_RC" != 0 ]]; then
    echo "helper failed for [$2]: rc $H_RC $H_ERR" >&2
    return 1
  fi
  options_of "$H_OUT"
}

P="$T/p"
project "$P" "$HELPER"

# Pairs that must read differently.
differ() { # differ <name> <expression a> <expression b>
  local a b
  a=$(reading "$P" "$2") || { FAIL=$((FAIL + 1)); echo "FAIL: $1 — the first expression did not read"; return; }
  b=$(reading "$P" "$3") || { FAIL=$((FAIL + 1)); echo "FAIL: $1 — the second expression did not read"; return; }
  if [[ -n "$a" && "$a" != "$b" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $1 — both read as [$a]"; fi
}
same() { # same <name> <expression a> <expression b>: the control, two equal values read alike
  local a b
  a=$(reading "$P" "$2") || { FAIL=$((FAIL + 1)); echo "FAIL: $1 — the first expression did not read"; return; }
  b=$(reading "$P" "$3") || { FAIL=$((FAIL + 1)); echo "FAIL: $1 — the second expression did not read"; return; }
  if [[ -n "$a" && "$a" == "$b" ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $1 — [$a] against [$b]"; fi
}

same "control: two equal sets" "new Set([1, 2])" "new Set([1, 2])"
same "control: two equal maps" "new Map([[1, 2]])" "new Map([[1, 2]])"
same "control: two equal dates" "new Date(5)" "new Date(5)"
same "control: two equal plain objects" "{ a: [1, { b: 2 }] }" "{ a: [1, { b: 2 }] }"
differ "a Set and a Map" "new Set([1])" "new Map([[1, 1]])"
differ "a Set and an empty object" "new Set([1])" "{}"
differ "two sets with other members" "new Set([1])" "new Set([2])"
differ "two maps with other values" "new Map([[1, 1]])" "new Map([[1, 2]])"
differ "two dates" "new Date(0)" "new Date(1)"
differ "a date and an empty object" "new Date(0)" "{}"
differ "Infinity and null" "Infinity" "null"
differ "NaN and null" "NaN" "null"
differ "Infinity and -Infinity" "Infinity" "-Infinity"
differ "Infinity and NaN" "Infinity" "NaN"
differ "undefined and null" "undefined" "null"
differ "-0 and 0" "-0" "0"
differ "a sparse array slot and null" "[, 1]" "[null, 1]"
differ "a sparse array slot and undefined" "[, 1]" "[undefined, 1]"
differ "an instance of a class and a plain object" "new (class Foo { a() {} })()" "{}"
differ "instances of two classes" "new (class Foo { a() {} })()" "new (class Bar { a() {} })()"
differ "an object without a prototype and a plain object" "Object.create(null)" "{}"
differ "a boxed number and a number" "new Number(1)" "1"
differ "two boxed numbers" "new Number(1)" "new Number(2)"
differ "a boxed string and a string" "new String('a')" "'a'"
differ "a boxed boolean and a boolean" "new Boolean(true)" "true"
differ "a symbol and an empty object" "Symbol('x')" "{}"
differ "a symbol and a registered symbol" "Symbol('x')" "Symbol.for('x')"
differ "a symbol and a string" "Symbol('x')" "'Symbol(x)'"
differ "a bigint and a number" "10n" "10"
differ "a bigint and a string" "10n" "'10'"
differ "two bigints" "10n" "11n"
differ "an object shaped like a regexp tag and a regexp" "{ \$regexp: '/a/g' }" "/a/g"
differ "an object shaped like an undefined tag and undefined" "{ \$undefined: true }" "undefined"
differ "an object shaped like a set tag and a set" "{ \$set: [] }" "new Set()"
differ "a key with a leading dollar sign and the same key with a backslash" "{ \$a: 1 }" "{ '\\\\\$a': 1 }"
differ "two regexps with other flags" "/a/g" "/a/i"

# A BigInt must read and no raw error may leak.
run_helper "$P" "10n"
check 0 "$H_RC" "a bigint option reads [$H_ERR]"

# A cycle ends with a named failure.
run_helper "$P" "(() => { const a = {}; a.a = a; return a; })()"
check 2 "$H_RC" "a cycle fails closed"
has "refers to itself" "$H_ERR" "a cycle is named"

# A diamond of 40 levels ends fast and names the size limit; the CPU read back is the measure.
DIAMOND="(() => { let o = { leaf: 1 }; for (let i = 0; i < 40; i++) o = { l: o, r: o }; return o; })()"
run_helper "$P" "$DIAMOND" 20
check 2 "$H_RC" "a 40 level diamond fails closed [cpu $H_CPU cs]"
has "cannot be compared" "$H_ERR" "a 40 level diamond names the limit"
check 1 "$(if [[ $H_CPU -lt 1000 ]]; then echo 1; else echo 0; fi)" "a 40 level diamond ends in under 10 CPU seconds (read ${H_CPU} cs)"
# A shared object that stays small reads fine, so the limit is not just a refusal of sharing.
run_helper "$P" "(() => { const s = { k: 1 }; return { a: s, b: s }; })()"
check 0 "$H_RC" "a small shared object reads [$H_ERR]"

# Absolute paths in a regexp and in the source of a function read alike from another folder.
Q="$T/q"
project "$Q" "$HELPER"
path_expr() { # path_expr <dir> <suffix>: a regexp and a getter whose source holds the folder
  printf "{ r: new RegExp('%s/%s'), o: Object.defineProperty({}, 'x', { enumerable: true, get: new Function(\"return '%s/%s'\") }) }" "$1" "$2" "$1" "$2"
}
run_helper "$P" "$(path_expr "$(cd "$P" && pwd -P)" a)"
OUT_P=$(options_of "$H_OUT")
check 0 "$H_RC" "a path in a regexp and a getter reads [$H_ERR]"
run_helper "$Q" "$(path_expr "$(cd "$Q" && pwd -P)" a)"
OUT_Q=$(options_of "$H_OUT")
check "$OUT_P" "$OUT_Q" "the same regexp and getter in another folder read alike"
run_helper "$Q" "$(path_expr "$(cd "$Q" && pwd -P)" b)"
OUT_B=$(options_of "$H_OUT")
check 1 "$(if [[ -n "$OUT_P" && "$OUT_P" != "$OUT_B" ]]; then echo 1; else echo 0; fi)" "control: another path below the folder reads differently"

# Wall bound: a config that sleeps is stopped with a named failure while its CPU stays low.
export TC_ESLINT_EFFECTIVE_WALL_MS=1500
run_helper "$P" "(() => { Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, 120000); return 1; })()"
check 2 "$H_RC" "a config that blocks in a sleep is stopped [cpu $H_CPU cs]"
has "wall-clock seconds" "$H_ERR" "a blocked config names the wall bound"
check 1 "$(if [[ $H_CPU -lt 500 ]]; then echo 1; else echo 0; fi)" "a blocked config used under 5 CPU seconds (read ${H_CPU} cs)"
printf 'module.exports = async () => { await new Promise((r) => setTimeout(r, 120000)); return {}; };\n' > "$P/cfg.cjs"
res=$(cd "$P" && python3 -I - <<'PY'
import subprocess
p = subprocess.run(["node", "scripts/eslint-effective.mjs", "."], input=b"tools/a.js\n", capture_output=True)
print(p.returncode, p.stderr.decode().strip())
PY
)
check 2 "${res%% *}" "a config that waits on a timer is stopped"
has "wall-clock seconds" "$res" "a waiting config names the wall bound"
run_helper "$P" "1"
check 0 "$H_RC" "control: the same bound lets a quick config through [$H_ERR]"
unset TC_ESLINT_EFFECTIVE_WALL_MS

# The tests must fail when the fix is reverted: each mutation of a copy of the helper has to turn one of the cases above.
M="$T/m"
project "$M" "$HELPER"
sed -i.bak 's/set: \[\.\.\.value\]\.map((v) => child(v))/set: 0/' "$M/scripts/eslint-effective.mjs" && rm "$M/scripts/eslint-effective.mjs.bak"
run_helper "$M" "new Set([1])"
SET_A=$(options_of "$H_OUT")
run_helper "$M" "new Set([2])"
SET_B=$(options_of "$H_OUT")
check "$SET_A" "$SET_B" "revert check: with the set members dropped two different sets read alike, so the set cases can fail"
sed -i.bak 's/^const MAX_NODES = [0-9]*;/const MAX_NODES = 1e15;/' "$M/scripts/eslint-effective.mjs" && rm "$M/scripts/eslint-effective.mjs.bak"
run_helper "$M" "$DIAMOND" 4
check 1 "$(if [[ "$H_RC" != 2 ]]; then echo 1; else echo 0; fi)" "revert check: without the size limit the diamond is not refused (rc $H_RC)"

echo "eslint-effective.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
