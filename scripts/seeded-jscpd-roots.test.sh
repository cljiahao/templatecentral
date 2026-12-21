#!/usr/bin/env bash
# scripts/seeded-jscpd-roots.test.sh — the seeded duplication gate on a TypeScript project whose source is not under src/ (stock create-next-app without --src-dir: root app/, components/, lib/).
# The seeded .jscpd.json names the one path "src"; jscpd exits 1 with "path does not exist" when it is missing. Fixtures are plain folders; jscpd is a fake that models what the gate depends on: it reads
# "path" from .jscpd.json unless paths are given on its command line, fails on a path that does not exist, and reports a clone for each 3-line block that appears twice in the files it scans.
# Probes: (1) root app/, no src/: the plain gate and the baseline record pass when clean; (2) a duplicated block in app/ is refused, plain and baselined; (3) a project with src/ runs jscpd with the arguments it always
# had; (4) none of the allowed source folders: a clear refusal, never jscpd's raw path error; (5) a jscpd failure that is not a findings exit still fails closed; (6) a Python project (no package.json) with a root app/ is scanned on app only, and the Python CI step sources the same lib.sh list; (7) a symlinked app is skipped and, with no other real root, the gate refuses.
# Usage: bash scripts/seeded-jscpd-roots.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-jscpd-roots.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check > /dev/null || { echo "seeded-jscpd-roots.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }
hasnt() { if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] is in [$2]"; fi; }
command -v node > /dev/null 2>&1 || { echo "seeded-jscpd-roots.test.sh: node is required" >&2; exit 2; }

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-jr.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

mkdir -p "$T/bin"
cat > "$T/bin/pnpm" << 'STUB'
#!/usr/bin/env bash
[ "${1:-}" = exec ] || exit 2
shift
exec "node_modules/.bin/$1" "${@:2}"
STUB
cat > "$T/bin/fakejscpd" << 'STUB'
#!/usr/bin/env node
const fs = require("fs"), path = require("path");
const a = process.argv.slice(2);
let out = "", paths = [];
for (let i = 0; i < a.length; i++) {
  if (a[i] === "--output") out = a[++i];
  else if (a[i] === "--reporters" || a[i] === "--threshold") i++;
  else if (!a[i].startsWith("-")) paths.push(a[i]);
}
fs.appendFileSync(process.env.FAKE_LOG || "/dev/null", "args:" + a.map((x) => (x.startsWith("/") ? "<abs>" : x)).join(" ") + "\n");
if (process.env.FAKE_JSCPD_RC) { console.error("jscpd crashed"); process.exit(Number(process.env.FAKE_JSCPD_RC)); }
if (!paths.length) paths = JSON.parse(fs.readFileSync(".jscpd.json", "utf8")).path;
const files = [];
const walk = (p) => {
  if (fs.statSync(p).isDirectory()) fs.readdirSync(p).sort().forEach((n) => walk(path.join(p, n)));
  else if (/\.tsx?$/.test(p) && !/\.(test|spec)\./.test(p)) files.push(p);
};
for (const p of paths) {
  if (!fs.existsSync(p)) { console.log("Error: path does not exist: " + path.resolve(p)); process.exit(1); }
  walk(p);
}
const seen = new Map(), dups = [];
for (const f of files) {
  const l = fs.readFileSync(f, "utf8").split("\n");
  for (let i = 0; i + 3 <= l.length; i++) {
    const k = l.slice(i, i + 3).join("\n");
    if (!k.trim()) continue;
    if (seen.has(k) && seen.get(k).f !== f) dups.push({ firstFile: { name: path.resolve(seen.get(k).f), start: seen.get(k).i + 1 }, secondFile: { name: path.resolve(f), start: i + 1 } });
    else if (!seen.has(k)) seen.set(k, { f, i });
  }
}
console.log("jscpd-ran");
if (out) {
  fs.mkdirSync(out, { recursive: true });
  fs.writeFileSync(path.join(out, "jscpd-report.json"), JSON.stringify({ statistics: { total: {} }, duplicates: dups }));
  process.exit(0);
}
process.exit(dups.length ? 1 : 0);
STUB
chmod +x "$T/bin/pnpm" "$T/bin/fakejscpd"

BLOCK='export function same(a: number, b: number) {
  const total = a + b;
  return total * 2;
}'

# project <name> <folder...>: a TypeScript project with the real gate scripts and one clean file in each folder; sets D.
project() {
  D="$T/$1"
  shift
  mkdir -p "$D/.claude" "$D/scripts" "$D/node_modules/.bin"
  cp "$SH/template/.claude/ci-gates.sh" "$D/.claude/"
  cp "$SH/template-ts/.jscpd.json" "$D/.jscpd.json"
  cp "$SH/template/scripts/check-shared-gates.sh" "$SH/template/scripts/gate-baseline.sh" "$SH/template/scripts/lib.sh" "$D/scripts/"
  echo '{ "devDependencies": { "jscpd": "5.4.3" } }' > "$D/package.json"
  git init -q "$D"
  cp "$T/bin/fakejscpd" "$D/node_modules/.bin/jscpd"
  local f n=0
  for f in "$@"; do
    n=$((n + 1))
    mkdir -p "$D/$f"
    printf 'export const v%s = %s;\nexport const w%s = "%s";\n' "$n" "$n" "$n" "$f" > "$D/$f/index.ts"
  done
}
# dup: puts the same block in two files under the first folder.
dup() {
  printf '%s\n' "$BLOCK" > "$D/$1/one.ts"
  printf 'export const other = 1;\n%s\n' "$BLOCK" > "$D/$1/two.ts"
}
# gate <mode>: runs the seeded gate; sets OUT and EC.
gate() {
  : > "$D/.fake.log"
  OUT=$(cd "$D" && env HOME="$T" TMPDIR="$T" PATH="$T/bin:$PATH" FAKE_LOG="$D/.fake.log" "${@:2}" bash scripts/check-shared-gates.sh "$1" 2>&1)
  EC=$?
}
# gb <args>: runs gate-baseline.sh; sets OUT and EC.
gb() {
  : > "$D/.fake.log"
  # shellcheck disable=SC2086
  OUT=$(cd "$D" && env HOME="$T" TMPDIR="$T" PATH="$T/bin:$PATH" FAKE_LOG="$D/.fake.log" bash scripts/gate-baseline.sh $1 2>&1)
  EC=$?
}

# ---- (1) root app/, no src/, clean ----
project rootapp app components lib
gate duplication
check 0 "$EC" "P1: a clean root-app project passes the plain duplication gate ($OUT)"
gb "run record duplication"
check 0 "$EC" "P1: the baseline record runs on a root-app project ($OUT)"
has "silent app " "$(cat "$D/.fake.log")" "P1: jscpd is given the app/ folder"
has "components" "$(cat "$D/.fake.log")" "P1: jscpd is given the components/ folder too"
hasnt "does not exist" "$OUT" "P1: no raw path error"

# ---- (2) a duplicated block in app/ ----
dup app
gate duplication
check 1 "$EC" "P2: the plain gate refuses a clone added under app/ ($OUT)"
project rootapp-bl app
dup app
gb "run record duplication"
check 0 "$EC" "P2: record the clones a root-app project already has ($OUT)"
gate duplication
check 0 "$EC" "P2: the recorded clones pass ($OUT)"
printf '%s\n' "$BLOCK" > "$D/app/three.ts"
gate duplication
check 1 "$EC" "P2: a new clone under app/ after the record is refused ($OUT)"
has "app/three.ts" "$OUT" "P2: the new file is named"

# ---- (3) a project with src/ runs jscpd as it always did ----
project withsrc src
gate duplication
check 0 "$EC" "P3: a clean src project passes ($OUT)"
check "args:" "$(grep '^args:' "$D/.fake.log" | head -1)" "P3: the plain run passes jscpd no path"
check "jscpd-ran" "$OUT" "P3: the plain run output is jscpd's own, unchanged"
gb "run record duplication"
check "args:--reporters json --output <abs> --threshold 100 --absolute --silent" "$(grep '^args:' "$D/.fake.log" | head -1)" "P3: the baseline run keeps its arguments, no path added"
mkdir -p "$D/app"
printf 'export const x = 1;\n' > "$D/app/index.ts"
gate duplication
check "args:" "$(grep '^args:' "$D/.fake.log" | head -1)" "P3: src/ beside an app/ folder still means the configured path only"

# ---- (4) none of the allowed folders ----
project nosrc server
gate duplication
check 1 "$EC" "P4: no allowed source folder is refused ($OUT)"
has "no source folder" "$OUT" "P4: the message says why"
has "app" "$OUT" "P4: the message names the allowed folders"
hasnt "does not exist" "$OUT" "P4: not the raw jscpd path error"
gb "run record duplication"
check 0 "$([ "$EC" -ne 0 ] && echo 0 || echo "$EC")" "P4: the baseline record does not pass ($OUT)"
has "no source folder" "$OUT" "P4: the baseline run gives the same message"

# ---- (5) a jscpd failure that is not a findings exit ----
project crash app
gate duplication FAKE_JSCPD_RC=3
check 0 "$([ "$EC" -ne 0 ] && echo 0 || echo "$EC")" "P5: a crashed jscpd fails the plain gate ($OUT)"
gb "run record duplication"
check 0 "$([ "$EC" -ne 0 ] && echo 0 || echo "$EC")" "P5: a crashed jscpd is never recorded as clean ($OUT)"

# ---- (6) Python project: root app/, no src/, no package.json ----
project pyapp app components
rm -f "$D/package.json"
rm -rf "$D/node_modules"
mkdir -p "$T/pybin"
cat > "$T/pybin/npx" << 'STUB'
#!/usr/bin/env bash
echo "args:$*" >> "$FAKE_LOG"
STUB
chmod +x "$T/pybin/npx"
mkdir -p "$D/.github/workflows"
printf 'env:\n  JSCPD_VERSION: "5.4.3"\n' > "$D/.github/workflows/ci.yml"
: > "$D/.fake.log"
OUT=$(cd "$D" && env HOME="$T" TMPDIR="$T" PATH="$T/pybin:$PATH" FAKE_LOG="$D/.fake.log" bash scripts/check-shared-gates.sh duplication 2>&1)
EC=$?
check 0 "$EC" "P6: a Python root-app project passes the plain gate ($OUT)"
has "app" "$(cat "$D/.fake.log")" "P6: jscpd is given app/"
hasnt "components" "$(cat "$D/.fake.log")" "P6: a Python project does not scan components/ (TypeScript-only root)"
project pynoapp lib
rm -f "$D/package.json"
OUT=$(cd "$D" && bash -c '. scripts/lib.sh; jscpd_roots .' 2>&1)
EC=$?
check 0 "$([ "$EC" -ne 0 ] && echo 0 || echo "$EC")" "P6: a Python project with only lib/ is refused ($OUT)"
has "no source folder" "$OUT" "P6: the message says why"
for ci in github-py/.github/workflows/ci.yml azure-py/azure-pipelines.yml azure/azure-pipelines/templatecentral-code-gates.yml; do
  has "jscpd_roots" "$(cat "$SH/template-ci/$ci")" "P6: the Python CI duplication step uses jscpd_roots ($ci)"
done

# ---- (7) a symlinked app is not a root ----
project linkapp
mkdir -p "$T/elsewhere"
printf 'export const x = 1;\n' > "$T/elsewhere/index.ts"
ln -s "$T/elsewhere" "$D/app"
gate duplication
check 0 "$([ "$EC" -ne 0 ] && echo 0 || echo "$EC")" "P7: a symlinked app is refused when no other root exists ($OUT)"
has "no source folder" "$OUT" "P7: the message says why"
hasnt "jscpd-ran" "$OUT" "P7: jscpd never scanned the link"

echo "seeded-jscpd-roots: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
