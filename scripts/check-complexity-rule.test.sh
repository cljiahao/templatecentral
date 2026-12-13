#!/usr/bin/env bash
# Behavioural test for skills/migrate/general/check-complexity-rule.sh and the way an adopted project keeps legacy complexity findings.
# Offline: eslint and ruff are stubs that read marker lines from the fixture config. The real eslint and ruff run against each stack's scaffolded config in the real-tool test next to this file.
# Every refusal has a clean control, and one mutated copy of the script proves the test notices a check that stops judging.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/skills/migrate/general/check-complexity-rule.sh"
GB="$ROOT/skills/scaffold/shared/template/scripts/gate-baseline.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/cxtest.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "${T:?}"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in: $3"; fail=1 ;; esac; }
gitc() { git -C "$1" -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t "${@:2}"; }

mkdir -p "$T/bin"
# Stub ruff: --show-files lists the given files minus a EXCLUDE: marker; a stdin run reports C901 when the probe is over the configured limit.
cat >"$T/bin/ruff" <<'STUB'
#!/usr/bin/env bash
cfg=pyproject.toml
case " $* " in
  *" --show-files "*)
    for a in "$@"; do case "$a" in -*|check) continue ;; esac
      ex=$(sed -n 's/^# EXCLUDE://p' "$cfg"); if [ -n "$ex" ] && { [ "${a#"$ex"/}" != "$a" ] || [ "${a##*/}" = "$ex" ]; }; then continue; fi
      echo "$PWD/$a"; done
    exit 0 ;;
esac
text=$(cat); n=$(printf '%s\n' "$text" | grep -c 'if a == ')
rows=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
grep -q '^# SELECT C901' "$cfg" || exit 1
lim=$(sed -n 's/^max-complexity = //p' "$cfg"); lim=${lim:-10}
ign=$(sed -n 's/^# IGNOREDIR://p' "$cfg"); f=""; prev=""; for a in "$@"; do [ "$prev" = --stdin-filename ] && f=$a; prev=$a; done
if [ -n "$ign" ] && [ "${f#"$ign"/}" != "$f" ]; then echo '[]'; exit 0; fi
if [ $((n + 1)) -gt "$lim" ]; then printf '[{"code":"C901","location":{"row":%s}}]\n' "$rows"; exit 1; fi
echo '[]'
STUB
chmod +x "$T/bin/ruff"

# newts <name> <marker lines>: a TypeScript project whose eslint is a stub that reads the markers of eslint.config.mjs.
newts() {
  local d=$T/$1; mkdir -p "$d/src/lib" "$d/test" "$d/node_modules/eslint"
  printf '{"name":"fx"}\n' >"$d/package.json"
  printf 'export const a = 1;\n' >"$d/src/lib/a.ts"; printf 'export const b = 1;\n' >"$d/test/b.ts"
  printf '%s\nexport default [];\n' "$2" >"$d/eslint.config.mjs"
  cat >"$d/node_modules/eslint/index.js" <<'STUB'
const fs = require("fs"), path = require("path");
const cfg = (cwd) => fs.readFileSync(path.join(cwd, "eslint.config.mjs"), "utf8");
class ESLint {
  constructor(o) { this.cwd = o.cwd; }
  async isPathIgnored(f) { const c = cfg(this.cwd); if (f.includes("/node_modules/") || c.includes("IGNOREALL")) return true; if ((c.match(/IGNOREFILE:(\S+)/g) || []).some((m) => f.endsWith("/" + m.slice(11)))) return true; return (c.match(/IGNORE:(\S+)/g) || []).some((m) => f.includes("/" + m.slice(7) + "/")); }
  async calculateConfigForFile(f) { const c = cfg(this.cwd), off = (c.match(/OFFDIR:(\S+)/) || [])[1], offf = (c.match(/OFFFILE:(\S+)/) || [])[1]; return { languageOptions: { parser: { parse(t) { if (t.includes("SYNTAXERR")) throw new Error("Identifier expected."); return {}; } } }, rules: { rule: (c.match(/RULE (error|warn|off) (\d+)/) || []).slice(1), off: !!(off && f.includes("/" + off + "/")) || !!(offf && f.split("/").pop().startsWith(offf)) } }; }
  async lintText(text, o) {
    const c = cfg(this.cwd), r = c.match(/RULE (error|warn|off) (\d+)/), off = (c.match(/OFFDIR:(\S+)/) || [])[1], offf = (c.match(/OFFFILE:(\S+)/) || [])[1];
    if (text.includes("eslint-disable")) return [{ messages: [] }];
    const ifs = (text.match(/if \(a ===/g) || []).length, msgs = [];
    if (r && r[1] !== "off" && !(off && o.filePath.includes("/" + off + "/")) && !(offf && o.filePath.split("/").pop().startsWith(offf)) && ifs > Number(r[2]))
      msgs.push({ ruleId: "sonarjs/cognitive-complexity", severity: r[1] === "error" ? 2 : 1, line: text.split("\n").length - 1 });
    return [{ messages: msgs }];
  }
}
module.exports = { ESLint };
STUB
  printf 'node_modules\n' >"$d/.gitignore"
  gitc "$d" init -q . && gitc "$d" add -A
  echo "$d"
}
# newpy <name> <config text>
newpy() {
  local d=$T/$1; mkdir -p "$d/src/api" "$d/test"
  printf '%s\n' "$2" >"$d/pyproject.toml"; printf 'x\n' >"$d/requirements.txt"
  printf 'x = 1\n' >"$d/src/api/a.py"; printf 'y = 1\n' >"$d/test/b.py"
  gitc "$d" init -q . && gitc "$d" add -A
  echo "$d"
}
# seedfile <dir> <path in the project> <source under skills/scaffold/shared>: a seeded harness helper recorded in .claude/harness.json and .claude/seeded-paths.txt, as the scaffold writes them.
seedfile() {
  local d=$1 p=$2 src=$ROOT/skills/scaffold/shared/$3 h
  mkdir -p "$d/$(dirname "$p")" "$d/.claude"; cp "$src" "$d/$p"
  h=$(shasum -a 256 "$d/$p" | cut -d' ' -f1)
  printf '{\n  "seeded_files": {\n    "%s": { "origin_hash": "%s", "path": "%s" }\n  }\n}\n' "$p" "$h" "$p" >"$d/.claude/harness.json"
  printf '%s\n' "$p" >"$d/.claude/seeded-paths.txt"
  gitc "$d" add -A
}
run() { out=$(PATH="$T/bin:$PATH" bash "${3:-$SCRIPT}" "$2" 2>&1); rc=$?; check "$1 exit" "$4" "$rc"; }

echo "# usage"
bash "$SCRIPT" >/dev/null 2>&1; check "no argument exits 2" 2 $?
bash "$SCRIPT" "$T/nope" >/dev/null 2>&1; check "missing directory exits 2" 2 $?

echo "# TypeScript: control and refusals"
run "ts rule error 15 (fresh scaffold shape)" "$(newts ts-ok 'RULE error 15')" "" 0; contains "ts control passes" "PASS complexity rule (eslint" "$out"
run "ts rule stricter (10) stays" "$(newts ts-10 'RULE error 10')" "" 0
run "ts rule missing (the old adopt result)" "$(newts ts-none '// nothing')" "" 1; contains "ts missing is named" "not refused in: test/b.ts, src/lib/a.ts" "$out"
run "ts limit 25" "$(newts ts-25 'RULE error 25')" "" 1
run "ts limit 16" "$(newts ts-16 'RULE error 16')" "" 1
run "ts rule warn" "$(newts ts-warn 'RULE warn 15')" "" 1; contains "ts warn is named" "(warn)" "$out"
run "ts rule off" "$(newts ts-off 'RULE off 15')" "" 1
run "ts override exempts test/" "$(newts ts-ovr 'RULE error 15
OFFDIR:test')" "" 1; contains "ts override names the file" "not refused in: test/b.ts" "$out"
run "ts ignore of project code (test/) is refused" "$(newts ts-ign 'RULE error 15
IGNORE:test')" "" 1; contains "ts ignore names the directory" "ignores project code in: test" "$out"
d=$(newts ts-gen 'RULE error 15
IGNORE:dist'); mkdir "$d/dist"; echo 'export const g = 1;' >"$d/dist/g.ts"; gitc "$d" add -A
run "ts ignore of an allow-listed generated dir passes" "$d" "" 0; contains "ts skipped dir is named" "ignored as generated, third-party or seeded: dist" "$out"
d=$(newts ts-nameovr 'RULE error 15
OFFFILE:legacy-'); echo 'export const l = 1;' >"$d/src/lib/legacy-x.ts"; gitc "$d" add -A
run "ts name-scoped override exempting legacy-* is refused" "$d" "" 1; contains "ts name-scoped override names the file" "src/lib/legacy-x.ts" "$out"
d=$(newts ts-nameok 'RULE error 15'); echo 'export const l = 1;' >"$d/src/lib/legacy-x.ts"; gitc "$d" add -A
run "control: same files without the override pass" "$d" "" 0
d=$(newts ts-nameovr2 'RULE error 15
OFFFILE:legacy'); echo 'export const l = 1;' >"$d/src/lib/legacy.ts"; gitc "$d" add -A
run "ts override for one non-first file (legacy.ts) is refused" "$d" "" 1; contains "ts one-file override names it" "src/lib/legacy.ts" "$out"
d=$(newts ts-syntax 'RULE error 15'); printf 'export const l = SYNTAXERR (;\n' >"$d/src/lib/zz.ts"; gitc "$d" add -A
run "ts member file that does not parse is refused" "$d" "" 1; contains "ts parse failure names the file" "could not parse src/lib/zz.ts" "$out"
d=$(newts ts-disable 'RULE error 15'); printf '/* eslint-disable */\nexport const l = 1;\n' >"$d/src/lib/zz.ts"; gitc "$d" add -A
run "ts inline eslint-disable in a non-first file is refused" "$d" "" 1; contains "ts inline disable names the file" "src/lib/zz.ts" "$out"
d=$(newts ts-ignfile 'RULE error 15
IGNOREFILE:b.ts'); run "ts single-file ignore of project code is refused" "$d" "" 1; contains "ts single-file ignore named" "ignores project code in: test/b.ts" "$out"
d=$(newts ts-nested 'RULE error 15
IGNORE:build'); mkdir -p "$d/src/build"; echo 'export const g = 1;' >"$d/src/build/g.ts"; gitc "$d" add -A
run "ts ignoring a nested src/build is refused (allow-list is root-anchored)" "$d" "" 1; contains "ts nested build named" "src/build/g.ts" "$out"
d=$(newts ts-rootcfg 'RULE error 15
IGNOREFILE:eslint.config.mjs'); run "control: ignoring the root eslint.config.mjs passes" "$d" "" 0
d=$(newts ts-rootcfg2 'RULE error 15
OFFFILE:postcss'); echo 'export default {};' >"$d/postcss.config.mjs"; gitc "$d" add -A
run "control: a root postcss.config.mjs the rule does not cover passes" "$d" "" 0
d=$(newts ts-srccfg 'RULE error 15
OFFFILE:postcss'); echo 'export default {};' >"$d/src/lib/postcss.config.mjs"; gitc "$d" add -A
run "the same config file under src/ is refused (root-anchored)" "$d" "" 1
d=$(newts ts-unicode 'RULE error 15'); echo 'export const u = 1;' >"$d/src/lib/café.ts"; gitc "$d" add -A
run "ts non-ASCII file name is probed" "$d" "" 0
d=$(newts ts-seeded 'RULE error 15
IGNORE:scripts'); seedfile "$d" scripts/check-comments.mjs template-ts/scripts/check-comments.mjs
run "ts seeded helper ignored by the config passes (the template config shape)" "$d" "" 0; contains "ts seeded helper is named" "scripts/check-comments.mjs" "$out"
d=$(newts ts-seeded-edit 'RULE error 15
IGNORE:scripts'); seedfile "$d" scripts/check-comments.mjs template-ts/scripts/check-comments.mjs; echo '// edited' >>"$d/scripts/check-comments.mjs"; gitc "$d" add -A
run "ts seeded helper edited after seeding is refused" "$d" "" 1; contains "ts edited helper named" "scripts/check-comments.mjs" "$out"
d=$(newts ts-unseeded 'RULE error 15
IGNORE:scripts'); mkdir "$d/scripts"; cp "$ROOT/skills/scaffold/shared/template-ts/scripts/check-comments.mjs" "$d/scripts/"; gitc "$d" add -A
run "ts helper that is not recorded as seeded is refused" "$d" "" 1
d=$(newts ts-otherseed 'RULE error 15
IGNORE:scripts'); seedfile "$d" scripts/check-comments.mjs template-ts/scripts/check-comments.mjs; echo 'export const x = 1;' >"$d/scripts/other.mjs"; gitc "$d" add -A
run "ts a second, unrecorded file next to a seeded helper is refused" "$d" "" 1; contains "ts only the extra file is named" "ignores project code in: scripts/other.mjs" "$out"
d=$(newts ts-mirror 'RULE error 15'); seedfile "$d" scripts/check-comments.py template/scripts/check-comments.py
mkdir -p "$d/.claude/.harness-base/scripts"; cp "$d/scripts/check-comments.py" "$d/.claude/.harness-base/scripts/"; gitc "$d" add -A
run "ts seeded .py helper plus its .harness-base mirror does not run the Python check" "$d" "" 0; case "$out" in *ruff*) echo "FAIL ts mirror triggers ruff"; fail=1 ;; *) echo "ok   ts mirror does not trigger ruff" ;; esac
d=$(newts ts-mirror-edit 'RULE error 15'); seedfile "$d" scripts/check-comments.py template/scripts/check-comments.py
mkdir -p "$d/.claude/.harness-base/scripts"; echo '# changed' >"$d/.claude/.harness-base/scripts/check-comments.py"; gitc "$d" add -A
run "control: a .harness-base copy that no longer matches the record is project code (ruff needed)" "$d" "" 1; contains "ts changed mirror needs ruff" "ruff" "$out"
d=$(newts ts-seedpy 'RULE error 15'); seedfile "$d" scripts/check-comments.py template/scripts/check-comments.py
run "ts project with only a seeded .py helper does not run the Python check" "$d" "" 0; case "$out" in *ruff*) echo "FAIL ts seeded .py triggers ruff"; fail=1 ;; *) echo "ok   ts seeded .py does not trigger ruff" ;; esac
d=$(newts ts-allign 'RULE error 15
IGNOREALL'); run "ts every directory ignored" "$d" "" 1; contains "ts all-ignored named" "every tracked source directory is ignored" "$out"
d=$(newts ts-noeslint 'RULE error 15'); rm -rf "$d/node_modules"; run "ts eslint not installed fails closed" "$d" "" 1; contains "ts missing eslint named" "eslint is not installed" "$out"
d=$(newts ts-nocfg 'RULE error 15'); rm "$d/eslint.config.mjs"; run "ts no flat config" "$d" "" 1; contains "ts no config named" "no flat eslint.config" "$out"
d=$(newts ts-untracked 'RULE error 15'); gitc "$d" rm -rq --cached . && gitc "$d" add package.json
run "ts sources exist but none tracked" "$d" "" 1; contains "ts untracked named" "none is tracked by git" "$out"
d=$(newts ts-nosrc 'RULE error 15'); gitc "$d" rm -rq --cached . && gitc "$d" add package.json; rm -rf "$d/src" "$d/test" "$d/eslint.config.mjs"
run "ts no source at all" "$d" "" 0; contains "ts no source note" "nothing to check" "$out"
d=$(newts ts-nogit 'RULE error 15'); rm -rf "$d/.git"
run "ts not a git work tree is refused" "$d" "" 1; contains "ts non-git named" "not inside a git work tree" "$out"
sed 's/^MAXPROBES=2000/MAXPROBES=1/' "$SCRIPT" >"$T/mut-cap.sh"
run "ts more probe targets than the cap fails" "$(newts ts-cap 'RULE error 15')" "$T/mut-cap.sh" 1; contains "ts cap names the unprobed count" "2 more probe targets than the cap of 1" "$out"

echo "# Python: control and refusals"
run "py select C901, limit 15 (fresh scaffold shape)" "$(newpy py-ok '# SELECT C901
max-complexity = 15')" "" 0; contains "py control passes" "PASS complexity rule (ruff C901)" "$out"
run "py stricter limit 10" "$(newpy py-10 '# SELECT C901
max-complexity = 10')" "" 0
run "py C901 not selected (the old adopt result)" "$(newpy py-none 'line-length = 88')" "" 1; contains "py missing is named" "not refused in: src/api/a.py test/b.py" "$out"
run "py limit 25" "$(newpy py-25 '# SELECT C901
max-complexity = 25')" "" 1
run "py limit 16" "$(newpy py-16 '# SELECT C901
max-complexity = 16')" "" 1
run "py per-file ignore of test/" "$(newpy py-ign '# SELECT C901
max-complexity = 15
# IGNOREDIR:test')" "" 1; contains "py ignore names the directory" "not refused in: test" "$out"
run "py excluded project dir (test/) is refused" "$(newpy py-excl '# SELECT C901
max-complexity = 15
# EXCLUDE:test')" "" 1; contains "py exclude names the directory" "excludes project code in: test" "$out"
d=$(newpy py-gen '# SELECT C901
max-complexity = 15
# EXCLUDE:build'); mkdir "$d/build"; echo 'z = 1' >"$d/build/c.py"; gitc "$d" add -A
run "py excluded allow-listed dir passes" "$d" "" 0; contains "py skipped dir is named" "excluded as generated, third-party or seeded: build" "$out"
d=$(newpy py-sp '# SELECT C901
max-complexity = 15'); mkdir "$d/my dir"; echo 'z = 1' >"$d/my dir/it's a.py"; gitc "$d" add -A
run "py file names with spaces and a quote are probed" "$d" "" 0
d=$(newpy py-uni '# SELECT C901
max-complexity = 15'); echo 'z = 1' >"$d/src/api/café.py"; gitc "$d" add -A
run "py non-ASCII file name is probed" "$d" "" 0
d=$(newpy py-nested '# SELECT C901
max-complexity = 15
# EXCLUDE:src/build'); mkdir "$d/src/build"; echo 'z = 1' >"$d/src/build/c.py"; gitc "$d" add -A
run "py excluded nested src/build is refused (allow-list is root-anchored)" "$d" "" 1; contains "py nested build named" "src/build/c.py" "$out"
d=$(newpy py-seeded '# SELECT C901
max-complexity = 15
# EXCLUDE:scripts'); seedfile "$d" scripts/check-comments.py template/scripts/check-comments.py
run "py seeded helper excluded by ruff passes (the template config shape)" "$d" "" 0; contains "py seeded helper is named" "scripts/check-comments.py" "$out"
d=$(newpy py-seeded-edit '# SELECT C901
max-complexity = 15
# EXCLUDE:scripts'); seedfile "$d" scripts/check-comments.py template/scripts/check-comments.py; echo '# edited' >>"$d/scripts/check-comments.py"; gitc "$d" add -A
run "py seeded helper edited after seeding is refused" "$d" "" 1
d=$(newpy py-noconf 'x = 1'); rm "$d/requirements.txt" "$d/pyproject.toml"; gitc "$d" add -A
run "py tracked .py with none of the known project files is still checked (refused, no C901)" "$d" "" 1; contains "py no-marker check ran" "complexity rule (ruff C901)" "$out"
d=$(newpy py-untr '# SELECT C901'); gitc "$d" rm -rq --cached .; run "py sources exist but none tracked" "$d" "" 1
d=$(newpy py-nogit '# SELECT C901'); rm -rf "$d/.git"; run "py not a git work tree is refused" "$d" "" 1; contains "py non-git named" "not inside a git work tree" "$out"
sed 's/^MAXPROBES=2000/MAXPROBES=1/' "$SCRIPT" >"$T/mut-capy.sh"
run "py more probe targets than the cap fails" "$(newpy py-cap '# SELECT C901
max-complexity = 15')" "$T/mut-capy.sh" 1; contains "py cap names the unprobed count" "1 more probe targets than the cap of 1" "$out"
mkdir "$T/nopy"; for t in bash env git grep sed tr xargs wc cat ls sort cut; do ln -s "$(command -v "$t")" "$T/nopy/$t"; done; ln -s "$T/bin/ruff" "$T/nopy/ruff"
d=$(newpy py-nopy '# SELECT C901
max-complexity = 15'); out=$(PATH="$T/nopy" bash "$SCRIPT" "$d" 2>&1); rc=$?; check "py python3 missing fails closed exit" 1 "$rc"; contains "py missing python3 named" "python3 is not installed" "$out"
d=$(newpy py-noruff '# SELECT C901'); out=$(PATH="/usr/bin:/bin" bash "$SCRIPT" "$d" 2>&1); rc=$?; check "py ruff missing fails closed exit" 1 "$rc"; contains "py missing ruff named" "ruff is not installed" "$out"

echo "# mutated copy: a check that stops judging severity or limit must be noticed"
sed 's/hits.some((m) => m.severity === 2)/hits.length > 0/' "$SCRIPT" >"$T/mut-sev.sh"
check "mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-sev.sh"; echo $?)"
run "mutant accepts warn (so the warn case above is a real probe)" "$(newts ts-warn2 'RULE warn 15')" "$T/mut-sev.sh" 0
sed 's/hits.some((m) => m.severity === 2)/true/' "$SCRIPT" >"$T/mut-all.sh"
run "mutant that never judges accepts a missing rule (revert proof)" "$(newts ts-none2 '// nothing')" "$T/mut-all.sh" 0
# shellcheck disable=SC2016
sed 's/^SEEDED=$(seeded_exempt)/SEEDED=/' "$SCRIPT" >"$T/mut-seed.sh"
check "seed mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-seed.sh"; echo $?)"
d=$(newts ts-seeded2 'RULE error 15
IGNORE:scripts'); seedfile "$d" scripts/check-comments.mjs template-ts/scripts/check-comments.mjs
run "revert proof: without the seeded exemption the seeded helper is refused " "$d" "$T/mut-seed.sh" 1
sed 's|(f.includes("/") && allow.has(f.split("/")\[0\]))|f.split("/").some((x) => allow.has(x))|' "$SCRIPT" >"$T/mut-anchor.sh"
check "anchor mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-anchor.sh"; echo $?)"
d=$(newts ts-nested2 'RULE error 15
IGNORE:build'); mkdir -p "$d/src/build"; echo 'export const g = 1;' >"$d/src/build/g.ts"; gitc "$d" add -A
run "revert proof: matching any path segment accepts src/build " "$d" "$T/mut-anchor.sh" 0

# the generated-code and root-config exemptions are closed lists, not name patterns
d=$(newts ts-gen 'RULE error 15
IGNOREFILE:app.gen.ts'); echo 'export const g = 1;' >"$d/src/lib/app.gen.ts"; gitc "$d" add -A
run "ts: an ignored app.gen.ts is project code and is refused" "$d" "" 1; contains "ts: app.gen.ts named" "app.gen.ts" "$out"
d=$(newts ts-gen2 'RULE error 15
IGNOREFILE:api.generated.ts'); echo 'export const g = 1;' >"$d/src/lib/api.generated.ts"; gitc "$d" add -A
run "ts: an ignored api.generated.ts is project code and is refused" "$d" "" 1
d=$(newts ts-evilcfg 'RULE error 15
OFFFILE:evil'); echo 'export default {};' >"$d/evil.config.mjs"; gitc "$d" add -A
run "ts: a root evil.config.mjs the rule does not cover is refused" "$d" "" 1
d=$(newts ts-cjscfg 'RULE error 15
OFFFILE:postcss'); echo 'module.exports = {};' >"$d/postcss.config.cjs"; gitc "$d" add -A
run "control: a root postcss.config.cjs the rule does not cover passes" "$d" "" 0
for cf in jest.config.js jest.config.cjs jest.config.mjs jest.config.ts playwright.config.ts playwright.config.mjs prettier.config.js prettier.config.cjs prettier.config.mjs babel.config.js babel.config.cjs babel.config.mjs tsup.config.ts tsup.config.mjs tsup.config.cts .prettierrc.js .prettierrc.cjs .babelrc.js; do
  base=${cf%%.config.*}; [ "$base" != "$cf" ] || base=${cf%%.*}
  d=$(newts "ts-cfg-$cf" "RULE error 15
OFFFILE:$base"); echo 'module.exports = {};' >"$d/$cf"; gitc "$d" add -A
  run "control: a root $cf the rule does not cover passes" "$d" "" 0
done
for cf in jest.config.evil.js jest.config.evil.ts jest.evil.config.js playwright.config.ts.js prettier.config.json2.ts evil.config.js; do
  base=${cf%%.*}
  d=$(newts "ts-lookalike-$cf" "RULE error 15
OFFFILE:$base"); echo 'export default {};' >"$d/$cf"; gitc "$d" add -A
  run "a lookalike root $cf is refused (explicit allow-list)" "$d" "" 1
done
d=$(newts ts-cfg-sub 'RULE error 15
OFFFILE:jest'); echo 'module.exports = {};' >"$d/src/lib/jest.config.js"; gitc "$d" add -A
run "a jest.config.js under src/ is refused (root-anchored)" "$d" "" 1
d=$(newpy py-pb2 '# SELECT C901
max-complexity = 15
# EXCLUDE:core_pb2_utils.py'); echo 'z = 1' >"$d/src/api/core_pb2_utils.py"; gitc "$d" add -A
run "py: an excluded core_pb2_utils.py is project code and is refused" "$d" "" 1; contains "py: core_pb2_utils.py named" "core_pb2_utils.py" "$out"
d=$(newpy py-pb2ok '# SELECT C901
max-complexity = 15
# EXCLUDE:core_pb2.py'); echo 'z = 1' >"$d/src/api/core_pb2.py"; gitc "$d" add -A
run "control: an excluded protobuf core_pb2.py passes" "$d" "" 0
d=$(newpy py-pb2grpc '# SELECT C901
max-complexity = 15
# EXCLUDE:core_pb2_grpc.pyi'); echo 'z = 1' >"$d/src/api/core_pb2_grpc.pyi"; gitc "$d" add -A
run "control: an excluded protobuf core_pb2_grpc.pyi passes" "$d" "" 0
# revert proofs: the old name patterns accept the files above
sed "s/^  case .\$b. in \\*_pb2\\.py .*/  case \"\\\$b\" in *.generated.* | *.gen.* | *_pb2*) return 0 ;; esac/" "$SCRIPT" >"$T/mut-pb2.sh"
check "pb2 mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-pb2.sh"; echo $?)"
d=$(newpy py-pb2b '# SELECT C901
max-complexity = 15
# EXCLUDE:core_pb2_utils.py'); echo 'z = 1' >"$d/src/api/core_pb2_utils.py"; gitc "$d" add -A
run "revert proof: the old _pb2 pattern accepts core_pb2_utils.py " "$d" "$T/mut-pb2.sh" 0
sed 's#|| exempt.has(f) || rootCfg(f);#|| /\\.(gen|generated)\\./.test(f) || exempt.has(f) || rootCfg(f);#' "$SCRIPT" >"$T/mut-gen.sh"
check "gen mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-gen.sh"; echo $?)"
d=$(newts ts-gen3 'RULE error 15
IGNOREFILE:app.gen.ts'); echo 'export const g = 1;' >"$d/src/lib/app.gen.ts"; gitc "$d" add -A
run "revert proof: the old .gen. pattern accepts app.gen.ts" "$d" "$T/mut-gen.sh" 0
sed 's|^const rootCfg = .*|const rootCfg = (f) => !f.includes("/") \&\& /\\.config(\\.[a-z0-9]+)?\\.[cm]?[jt]s$/.test(f);|' "$SCRIPT" >"$T/mut-cfg.sh"
check "root config mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-cfg.sh"; echo $?)"
d=$(newts ts-evilcfg2 'RULE error 15
OFFFILE:evil'); echo 'export default {};' >"$d/evil.config.mjs"; gitc "$d" add -A
run "revert proof: the old *.config.* pattern accepts evil.config.mjs" "$d" "$T/mut-cfg.sh" 0

echo "# legacy findings: the gate baseline forgives recorded ones only"
bl=$T/bl; mkdir -p "$bl/.claude"
LEG_TS='src/old.ts:10:8: Refactor this function to reduce its Cognitive Complexity from 22 to the 15 allowed. [sonarjs/cognitive-complexity]'
BT='`'
LEG_PY="src/old.py:3:5: C901 ${BT}legacy${BT} is too complex (22 > 15)"
printf '%s\n' "$LEG_TS" | bash "$GB" -C "$bl" record lint colon >/dev/null 2>&1; check "record legacy ts finding" 0 $?
printf '%s\n' "$LEG_TS" | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "control: the recorded legacy finding passes" 0 $?
printf '%s\n' "$LEG_TS" | sed 's/:10:8:/:42:8:/' | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "legacy function moved to another line still passes" 0 $?
printf '%s\n%s\n' "$LEG_TS" 'src/new.ts:5:8: Refactor this function to reduce its Cognitive Complexity from 22 to the 15 allowed. [sonarjs/cognitive-complexity]' | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "new over-limit function in another file is refused" 1 $?
printf '%s\n%s\n' "$LEG_TS" 'src/old.ts:90:8: Refactor this function to reduce its Cognitive Complexity from 22 to the 15 allowed. [sonarjs/cognitive-complexity]' | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "second identical function in the same file is refused" 1 $?
printf '%s\n%s\n' "$LEG_TS" 'src/old.ts:90:8: Refactor this function to reduce its Cognitive Complexity from 25 to the 15 allowed. [sonarjs/cognitive-complexity]' | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "a second over-limit function in a legacy file is refused" 1 $?
rm -f "$bl/.claude/gate-baseline.txt"
printf '%s\n' "$LEG_PY" | bash "$GB" -C "$bl" record lint colon >/dev/null 2>&1; check "record legacy py finding" 0 $?
printf '%s\n' "$LEG_PY" | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "control: the recorded legacy C901 passes" 0 $?
printf '%s\n%s\n' "$LEG_PY" "src/new.py:7:5: C901 ${BT}fresh${BT} is too complex (20 > 15)" | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "new C901 finding is refused" 1 $?
printf '%s\n%s\n' "$LEG_PY" "src/old.py:60:5: C901 ${BT}extra${BT} is too complex (25 > 15)" | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "a second C901 in a legacy file is refused" 1 $?

echo "# wiring: the check runs inside harness-live.sh and the adopt route names it"
grep -q 'check-complexity-rule.sh' "$ROOT/skills/migrate/general/harness-live.sh"; check "harness-live runs the check" 0 $?
grep -q 'check-complexity-rule.sh' "$ROOT/skills/migrate/general/adopt-install.md"; check "adopt-install names the check" 0 $?
grep -q "cognitive-complexity': \['error', 15\]" "$ROOT/skills/migrate/general/adopt-install.md"; check "adopt-install states the TypeScript rule" 0 $?
grep -q 'max-complexity = 15' "$ROOT/skills/migrate/general/adopt-install.md"; check "adopt-install states the Python rule" 0 $?

if [ "$fail" -eq 0 ]; then echo "ALL OK"; else echo "FAILED"; exit 1; fi
