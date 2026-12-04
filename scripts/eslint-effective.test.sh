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
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "eslint-effective.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "eslint-effective.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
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
differ "objects whose prototypes hold other data" "Object.create({ a: 1 })" "Object.create({ a: 2 })"
differ "objects whose prototypes hold other data further up the chain" "Object.create(Object.create({ a: 1 }))" "Object.create(Object.create({ a: 2 }))"
differ "instances of one class whose prototype data is error and off" "(() => { class K {} K.prototype.l = 'error'; return new K(); })()" "(() => { class K {} K.prototype.l = 'off'; return new K(); })()"
differ "two array buffers with other bytes" "new Uint8Array([1, 2]).buffer" "new Uint8Array([1, 3]).buffer"
differ "two array buffers of other sizes" "new ArrayBuffer(2)" "new ArrayBuffer(3)"
differ "two growable shared buffers with other maximum lengths" "new SharedArrayBuffer(4, { maxByteLength: 8 })" "new SharedArrayBuffer(4, { maxByteLength: 16 })"
differ "a growable and a fixed shared buffer of one length" "new SharedArrayBuffer(4, { maxByteLength: 4 })" "new SharedArrayBuffer(4)"
same "control: two equal growable shared buffers" "new SharedArrayBuffer(4, { maxByteLength: 8 })" "new SharedArrayBuffer(4, { maxByteLength: 8 })"
differ "two shared array buffers of other sizes" "new SharedArrayBuffer(1)" "new SharedArrayBuffer(2)"
differ "two typed arrays with other elements" "new Uint8Array([1, 2])" "new Uint8Array([1, 3])"
differ "two typed arrays of other kinds" "new Uint8Array([1])" "new Int8Array([1])"
differ "a typed array and an empty object" "new Uint8Array([1])" "{}"
differ "two data views over other bytes" "new DataView(new Uint8Array([1, 2]).buffer)" "new DataView(new Uint8Array([1, 3]).buffer)"
differ "two urls" "new URL('http://a.test/x')" "new URL('http://a.test/y')"
differ "a url and an empty object" "new URL('http://a.test/x')" "{}"
differ "two url search params" "new URLSearchParams('a=1')" "new URLSearchParams('a=2')"
differ "two errors with other messages" "new Error('a')" "new Error('b')"
differ "two errors with other names" "Object.assign(new Error('a'), { name: 'X' })" "Object.assign(new Error('a'), { name: 'Y' })"
differ "two errors with other causes" "new Error('a', { cause: 1 })" "new Error('a', { cause: 2 })"
same "control: two equal prototype data" "Object.create({ a: 1 })" "Object.create({ a: 1 })"
same "control: two equal typed arrays" "new Uint8Array([1, 2])" "new Uint8Array([1, 2])"
differ "two resizable array buffers with other maximum lengths" "new ArrayBuffer(8, { maxByteLength: 16 })" "new ArrayBuffer(8, { maxByteLength: 32 })"
differ "a resizable and a fixed array buffer of one length" "new ArrayBuffer(8, { maxByteLength: 8 })" "new ArrayBuffer(8)"
same "control: two equal resizable array buffers" "new ArrayBuffer(8, { maxByteLength: 16 })" "new ArrayBuffer(8, { maxByteLength: 16 })"
same "control: two equal array buffers" "new ArrayBuffer(2)" "new ArrayBuffer(2)"
same "control: two equal urls" "new URL('http://a.test/x')" "new URL('http://a.test/x')"
same "control: two equal errors" "new Error('a')" "new Error('a')"

# A BigInt must read and no raw error may leak.
run_helper "$P" "10n"
check 0 "$H_RC" "a bigint option reads [$H_ERR]"

# An object the reader has no branch for fails closed instead of reading as an empty object.
closed() { # closed <name> <expression>
  run_helper "$P" "$2"
  check 2 "$H_RC" "$1 fails closed"
  has "cannot be compared" "$H_ERR" "$1 is named"
}
closed "a promise" "Promise.resolve(1)"
closed "a weak map" "new WeakMap()"
closed "a weak set" "new WeakSet()"
closed "a generator object" "(function* () {})()"
closed "an object with another string tag" "{ [Symbol.toStringTag]: 'Other' }"
closed "an object that only has the date prototype" "Object.create(Date.prototype)"
has "parserOptions" "$H_ERR" "the date-prototype object is named with its path"
closed "an object that only has the map prototype" "Object.create(Map.prototype)"
run_helper "$P" "{ a: 1 }"
check 0 "$H_RC" "control: a plain object still reads [$H_ERR]"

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

# The bound the helper sets, read through a stand-in for the second run: the variable may only lower it, and a caller-set marker does not skip it.
cat > "$T/spy.cjs" <<'SPY'
const cp = require('child_process');
const fs = require('fs');
cp.spawnSync = (cmd, args, o) => {
  fs.writeFileSync(process.env.SPY_OUT, JSON.stringify({ timeout: o.timeout, first: args[1] }));
  return { status: 0, stdout: Buffer.alloc(0), signal: null };
};
SPY
spied() { # spied <field> <env assignment...>: the field the helper passed to its second run, empty when it started none
  rm -f "$T/spy.out"
  (cd "$P" && env "${@:2}" SPY_OUT="$T/spy.out" NODE_OPTIONS="--require $T/spy.cjs" node scripts/eslint-effective.mjs . < /dev/null > /dev/null 2>&1)
  if [[ -f "$T/spy.out" ]]; then SPY_FIELD="$1" python3 -I -c 'import json, os; print(json.load(open(os.environ["SPY_OUT_FILE"]))[os.environ["SPY_FIELD"]])' 2> /dev/null; fi
}
export SPY_OUT_FILE="$T/spy.out"
check 120000 "$(spied timeout X=1)" "no variable keeps the 120 second bound"
check 1500 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=1500)" "a lower value is taken"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=120000)" "the ceiling itself is taken"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=120001)" "a value above the ceiling is clamped"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=99999999999999)" "a huge value is clamped"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=0)" "zero does not disable the bound"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=-5)" "a negative value does not disable the bound"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=abc)" "a non-number does not disable the bound"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=1.5)" "a fraction keeps the ceiling"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=Infinity)" "Infinity keeps the ceiling"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_WALL_MS=)" "an empty value keeps the ceiling"
check 120000 "$(spied timeout TC_ESLINT_EFFECTIVE_CHILD=1)" "a caller-set TC_ESLINT_EFFECTIVE_CHILD=1 does not skip the watcher"
check "--tc-child" "$(spied first X=1)" "the second run is marked by an argument"

# The tests must fail when the fix is reverted: each mutation of a copy of the helper has to turn one of the cases above.
M="$T/m"
project "$M" "$HELPER"
sed -i.bak 's/set: \[\.\.\.value\]\.map((v) => child(v))/set: 0/' "$M/scripts/eslint-effective.mjs" && rm "$M/scripts/eslint-effective.mjs.bak"
check changed "$(if cmp -s "$HELPER" "$M/scripts/eslint-effective.mjs"; then echo same; else echo changed; fi)" "the set mutation applies to the helper"
run_helper "$M" "new Set([1])"
SET_A=$(options_of "$H_OUT")
run_helper "$M" "new Set([2])"
SET_B=$(options_of "$H_OUT")
check "$SET_A" "$SET_B" "revert check: with the set members dropped two different sets read alike, so the set cases can fail"
sed -i.bak 's/^const MAX_NODES = [0-9]*;/const MAX_NODES = 1e15;/' "$M/scripts/eslint-effective.mjs" && rm "$M/scripts/eslint-effective.mjs.bak"
check 1 "$(grep -c '^const MAX_NODES = 1e15;' "$M/scripts/eslint-effective.mjs")" "the size-limit mutation applies to the helper"
run_helper "$M" "$DIAMOND" 4
check 1 "$(if [[ "$H_RC" != 2 ]]; then echo 1; else echo 0; fi)" "revert check: without the size limit the diamond is not refused (rc $H_RC)"

# The same for the other fixes: each mutation must turn a case.
mutate() { # mutate <sed expression>: a fresh copy of the helper with one fix undone
  cp "$HELPER" "$M/scripts/eslint-effective.mjs"
  sed -i.bak "$1" "$M/scripts/eslint-effective.mjs" && rm "$M/scripts/eslint-effective.mjs.bak"
  check changed "$(if cmp -s "$HELPER" "$M/scripts/eslint-effective.mjs"; then echo same; else echo changed; fi)" "the mutation applies to the helper: $1"
}
mutate 's/name\.startsWith([^)]*)/false/'
run_helper "$M" "{ \$regexp: '/a/g' }"
KEY_A=$(options_of "$H_OUT")
run_helper "$M" "/a/g"
KEY_B=$(options_of "$H_OUT")
check 1 "$(if [[ -n "$KEY_A" && -n "$KEY_B" && "$KEY_A" != "$KEY_B" ]]; then echo 0; else echo 1; fi)" "revert check: without the key escape a regexp-shaped key reads like a regexp, so the escape cases can fail"
mutate 's/if (open\.has(value))/if (false)/'
run_helper "$M" "(() => { const a = {}; a.a = a; return a; })()" 20
check 0 "$(if [[ "$H_ERR" == *"refers to itself"* ]]; then echo 1; else echo 0; fi)" "revert check: without the cycle check the cycle is not named"
mutate 's/else if (tag !== .\[object Object\].)/else if (false)/'
run_helper "$M" "new WeakMap()"
check 1 "$(if [[ "$H_RC" == 0 ]]; then echo 1; else echo 0; fi)" "revert check: without the tag allow-list a weak map reads as an empty object (rc $H_RC)"
mutate 's/: walk(d\.value, [^[]*\[0\]/: typeof d.value/'
run_helper "$M" "Object.create({ a: 1 })"
PROTO_A=$(options_of "$H_OUT")
run_helper "$M" "Object.create({ a: 2 })"
PROTO_B=$(options_of "$H_OUT")
check "$PROTO_A" "$PROTO_B" "revert check: with prototype data dropped two other values read alike, so the prototype cases can fail"
mutate "/^ *\\\$maxByteLength: value\\.maxByteLength,\$/d"
run_helper "$M" "new ArrayBuffer(8, { maxByteLength: 16 })"
AB_A=$(options_of "$H_OUT")
run_helper "$M" "new ArrayBuffer(8, { maxByteLength: 32 })"
AB_B=$(options_of "$H_OUT")
check "$AB_A" "$AB_B" "revert check: without the maximum length two resizable buffers read alike, so the buffer cases can fail"
mutate "/^ *\\\$growable: value\\.growable,\$/d;/^ *\\\$maxByteLength: value\\.maxByteLength,\$/d"
run_helper "$M" "new SharedArrayBuffer(4, { maxByteLength: 8 })"
SAB_A=$(options_of "$H_OUT")
run_helper "$M" "new SharedArrayBuffer(4, { maxByteLength: 16 })"
SAB_B=$(options_of "$H_OUT")
check "$SAB_A" "$SAB_B" "revert check: without the maximum length two growable shared buffers read alike, so the shared buffer cases can fail"
mutate "/^ *return fail(\$/{N;/built-in/s/return fail(/throw new Error('raw'); void (/;}"
run_helper "$M" "Object.create(Date.prototype)"
check 1 "$(if [[ "$H_RC" != 2 || "$H_ERR" != *"cannot be compared"* ]]; then echo 1; else echo 0; fi)" "revert check: without the built-in guard the date-prototype object is not reported as uncomparable (rc $H_RC)"
mutate 's/Math\.min(asked, CEILING)/asked/'
check 1 "$(if [[ "$(cd "$P" && env TC_ESLINT_EFFECTIVE_WALL_MS=99999999 SPY_OUT="$T/spy.out" NODE_OPTIONS="--require $T/spy.cjs" node "$M/scripts/eslint-effective.mjs" "$P" < /dev/null > /dev/null 2>&1; python3 -I -c 'import json, os; print(json.load(open(os.environ["SPY_OUT_FILE"]))["timeout"])')" != 120000 ]]; then echo 1; else echo 0; fi)" "revert check: without the clamp a huge value raises the bound"
mutate 's/^if (!isChild) {/if (false) {/'
rm -f "$T/spy.out"
(cd "$P" && SPY_OUT="$T/spy.out" NODE_OPTIONS="--require $T/spy.cjs" node "$M/scripts/eslint-effective.mjs" "$P" < /dev/null > /dev/null 2>&1)
check 1 "$(if [[ ! -f "$T/spy.out" ]]; then echo 1; else echo 0; fi)" "revert check: without the watcher branch no second run starts"

echo "eslint-effective.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
