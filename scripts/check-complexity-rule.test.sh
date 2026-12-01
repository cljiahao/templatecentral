#!/usr/bin/env bash
# Behavioural test for skills/migrate/general/check-complexity-rule.sh and the way an adopted project keeps legacy complexity findings.
# Offline: eslint and ruff are stubs that read marker lines from the fixture config (the real tools were run by hand for the PR report).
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
      ex=$(sed -n 's/^# EXCLUDE://p' "$cfg"); if [ -n "$ex" ] && [ "${a#"$ex"/}" != "$a" ]; then continue; fi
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
  async isPathIgnored(f) { const c = cfg(this.cwd); if (f.includes("/node_modules/") || c.includes("IGNOREALL")) return true; return (c.match(/IGNORE:(\S+)/g) || []).some((m) => f.includes("/" + m.slice(7) + "/")); }
  async lintText(text, o) {
    const c = cfg(this.cwd), r = c.match(/RULE (error|warn|off) (\d+)/), off = (c.match(/OFFDIR:(\S+)/) || [])[1];
    const ifs = (text.match(/if \(a ===/g) || []).length, msgs = [];
    if (r && r[1] !== "off" && !(off && o.filePath.includes("/" + off + "/")) && ifs > Number(r[2]))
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
run() { out=$(PATH="$T/bin:$PATH" bash "${3:-$SCRIPT}" "$2" 2>&1); rc=$?; check "$1 exit" "$4" "$rc"; }

echo "# usage"
bash "$SCRIPT" >/dev/null 2>&1; check "no argument exits 2" 2 $?
bash "$SCRIPT" "$T/nope" >/dev/null 2>&1; check "missing directory exits 2" 2 $?

echo "# TypeScript: control and refusals"
run "ts rule error 15 (fresh scaffold shape)" "$(newts ts-ok 'RULE error 15')" "" 0; contains "ts control passes" "PASS complexity rule (eslint" "$out"
run "ts rule stricter (10) stays" "$(newts ts-10 'RULE error 10')" "" 0
run "ts rule missing (the old adopt result)" "$(newts ts-none '// nothing')" "" 1; contains "ts missing is named" "not refused in: ., test, src/lib" "$out"
run "ts limit 25" "$(newts ts-25 'RULE error 25')" "" 1
run "ts limit 16" "$(newts ts-16 'RULE error 16')" "" 1
run "ts rule warn" "$(newts ts-warn 'RULE warn 15')" "" 1; contains "ts warn is named" "(warn)" "$out"
run "ts rule off" "$(newts ts-off 'RULE off 15')" "" 1
run "ts override exempts test/" "$(newts ts-ovr 'RULE error 15
OFFDIR:test')" "" 1; contains "ts override names the directory" "not refused in: test " "$out"
run "ts ignore of generated dir is allowed" "$(newts ts-ign 'RULE error 15
IGNORE:test')" "" 0; contains "ts ignore is counted" "(1 ignored by the config)" "$out"
d=$(newts ts-allign 'RULE error 15
IGNOREALL'); run "ts every directory ignored" "$d" "" 1; contains "ts all-ignored named" "every tracked source directory is ignored" "$out"
d=$(newts ts-noeslint 'RULE error 15'); rm -rf "$d/node_modules"; run "ts eslint not installed fails closed" "$d" "" 1; contains "ts missing eslint named" "eslint is not installed" "$out"
d=$(newts ts-nocfg 'RULE error 15'); rm "$d/eslint.config.mjs"; run "ts no flat config" "$d" "" 1; contains "ts no config named" "no flat eslint.config" "$out"
d=$(newts ts-nosrc 'RULE error 15'); gitc "$d" rm -rq --cached . && gitc "$d" add package.json
run "ts no source tracked" "$d" "" 0; contains "ts no source note" "nothing to check" "$out"

echo "# Python: control and refusals"
run "py select C901, limit 15 (fresh scaffold shape)" "$(newpy py-ok '# SELECT C901
max-complexity = 15')" "" 0; contains "py control passes" "PASS complexity rule (ruff C901)" "$out"
run "py stricter limit 10" "$(newpy py-10 '# SELECT C901
max-complexity = 10')" "" 0
run "py C901 not selected (the old adopt result)" "$(newpy py-none 'line-length = 88')" "" 1; contains "py missing is named" "not refused in: src/api test" "$out"
run "py limit 25" "$(newpy py-25 '# SELECT C901
max-complexity = 25')" "" 1
run "py limit 16" "$(newpy py-16 '# SELECT C901
max-complexity = 16')" "" 1
run "py per-file ignore of test/" "$(newpy py-ign '# SELECT C901
max-complexity = 15
# IGNOREDIR:test')" "" 1; contains "py ignore names the directory" "not refused in: test" "$out"
run "py excluded dir is allowed" "$(newpy py-excl '# SELECT C901
max-complexity = 15
# EXCLUDE:test')" "" 0
d=$(newpy py-noruff '# SELECT C901'); out=$(PATH="/usr/bin:/bin" bash "$SCRIPT" "$d" 2>&1); rc=$?; check "py ruff missing fails closed exit" 1 "$rc"; contains "py missing ruff named" "ruff is not installed" "$out"

echo "# mutated copy: a check that stops judging severity or limit must be noticed"
sed 's/hits.some((m) => m.severity === 2)/hits.length > 0/' "$SCRIPT" >"$T/mut-sev.sh"
check "mutant differs from the script" 1 "$(cmp -s "$SCRIPT" "$T/mut-sev.sh"; echo $?)"
run "mutant accepts warn (so the warn case above is a real probe)" "$(newts ts-warn2 'RULE warn 15')" "$T/mut-sev.sh" 0
sed 's/hits.some((m) => m.severity === 2)/true/' "$SCRIPT" >"$T/mut-all.sh"
run "mutant that never judges accepts a missing rule (revert proof)" "$(newts ts-none2 '// nothing')" "$T/mut-all.sh" 0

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
printf '%s\n' "$LEG_TS" | sed 's/from 22/from 25/' | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "legacy function made worse is refused" 1 $?
rm -f "$bl/.claude/gate-baseline.txt"
printf '%s\n' "$LEG_PY" | bash "$GB" -C "$bl" record lint colon >/dev/null 2>&1; check "record legacy py finding" 0 $?
printf '%s\n' "$LEG_PY" | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "control: the recorded legacy C901 passes" 0 $?
printf '%s\n%s\n' "$LEG_PY" "src/new.py:7:5: C901 ${BT}fresh${BT} is too complex (20 > 15)" | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "new C901 finding is refused" 1 $?
printf '%s\n' "$LEG_PY" | sed 's/22 > 15/25 > 15/' | bash "$GB" -C "$bl" check lint colon --rc 1 >/dev/null 2>&1; check "legacy C901 made worse is refused" 1 $?

echo "# wiring: the check runs inside harness-live.sh and the adopt route names it"
grep -q 'check-complexity-rule.sh' "$ROOT/skills/migrate/general/harness-live.sh"; check "harness-live runs the check" 0 $?
grep -q 'check-complexity-rule.sh' "$ROOT/skills/migrate/general/adopt-install.md"; check "adopt-install names the check" 0 $?
grep -q "cognitive-complexity': \['error', 15\]" "$ROOT/skills/migrate/general/adopt-install.md"; check "adopt-install states the TypeScript rule" 0 $?
grep -q 'max-complexity = 15' "$ROOT/skills/migrate/general/adopt-install.md"; check "adopt-install states the Python rule" 0 $?

if [ "$fail" -eq 0 ]; then echo "ALL OK"; else echo "FAILED"; exit 1; fi
