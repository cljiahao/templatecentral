#!/usr/bin/env bash
# Behavioural test for skills/migrate/general/quality-baseline.sh.
# Builds a fixture project in a temp dir and a fake `pnpm` that records its arguments.
set -u
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
ROOT=$(cd "$(dirname "$0")/.." && pwd)
SCRIPT="$ROOT/skills/migrate/general/quality-baseline.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/qbtest.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }
value() { printf '%s\n' "$2" | awk -F'|' -v k="$1" '{ m=$2; gsub(/^ +| +$/, "", m); if (m == k) { v=$3; gsub(/^ +| +$/, "", v); print v } }'; }

mkdir -p "$T/tmp" "$T/bin" "$T/p/src" "$T/p/test" "$T/p/node_modules"
export TMPDIR="$T/tmp"

# usage errors exit 2
bash "$SCRIPT" >/dev/null 2>&1; check "no arguments exits 2" 2 $?
bash "$SCRIPT" "$T/nope" >/dev/null 2>&1; check "missing directory exits 2" 2 $?
bash "$SCRIPT" "$T/p" --label sideways >/dev/null 2>&1; check "bad label exits 2" 2 $?
bash "$SCRIPT" "$T/p" --bogus >/dev/null 2>&1; check "unknown flag exits 2" 2 $?

# fixture: a lint script that would write a marker if anything ran it
cat >"$T/p/package.json" <<JSON
{"name":"fx","scripts":{"lint":"touch $T/MARKER --fix","test":"touch $T/MARKER"},"devDependencies":{"vitest":"1"}}
JSON
printf 'export default [];\n' >"$T/p/eslint.config.mjs"
printf '{}\n' >"$T/p/tsconfig.json"
printf 'a\nb\n\nc\n' >"$T/p/src/a.ts"
printf 'one\ntwo\n' >"$T/p/src/my file.ts"
printf 'test("x", () => {});\nit("y", () => {});\n' >"$T/p/test/a.test.ts"
printf 'node_modules\n' >"$T/p/.gitignore"
(cd "$T/p" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
printf 'untracked\n' >"$T/p/src/u.ts"
printf '// eslint-disable-next-line\nx\n' >"$T/p/src/s.ts"

# fake pnpm: log the arguments, then fail
cat >"$T/bin/pnpm" <<SH
#!/usr/bin/env bash
echo "\$*" >>"$T/pnpm.log"
exit 1
SH
chmod +x "$T/bin/pnpm"

# --static (the default) runs nothing
outs=$(PATH="$T/bin:$PATH" bash "$SCRIPT" "$T/p" --static); check "static run exits 0" 0 $?
pl=absent; [ -e "$T/pnpm.log" ] && pl=present
check "static invokes no tool" absent "$pl"
contains "static says nothing was run" "static mode" "$(value 'lint findings' "$outs")"
check "static counts source LOC" 9 "$(value 'source LOC' "$outs")"

out=$(PATH="$T/bin:$PATH" bash "$SCRIPT" "$T/p" --full --label before); check "run 1 exits 0" 0 $?
check "source LOC counts spaces in names and untracked files" 9 "$(value 'source LOC' "$out")"
check "test LOC" 2 "$(value 'test LOC' "$out")"
check "static test cases" 2 "$(value 'test cases (static count; a parametrized case counts once)' "$out")"
check "suppressions in code files" 1 "$(value 'suppression lines matching (code files)' "$out")"
contains "label is the column header" "| Metric | before |" "$out"
check "tree unchanged" unchanged "$(value 'project tree after the run' "$out")"
contains "failed lint tool is n/a" "n/a (failed: eslint failed" "$(value 'lint findings' "$out")"
marker=absent; [ -e "$T/MARKER" ] && marker=present
check "no project script ran" absent "$marker"
if grep -qE '^run( |$)' "$T/pnpm.log"; then echo "FAIL pnpm run was called"; fail=1; else echo "ok   pnpm run never called"; fi
contains "eslint called directly" "exec eslint" "$(cat "$T/pnpm.log")"
check "scratch directory removed" 0 "$(find "$T/tmp" -maxdepth 1 -name 'qbaseline.*' | wc -l | tr -d ' ')"

# a file deleted between runs lowers the count
rm "$T/p/src/my file.ts"
out2=$(PATH="$T/bin:$PATH" bash "$SCRIPT" "$T/p" --full --label after); check "run 2 exits 0" 0 $?
check "deleted file no longer counted" 7 "$(value 'source LOC' "$out2")"
contains "after label" "| Metric | after |" "$out2"

# no pnpm and no node_modules: every tool metric is n/a, static counts still work
rm -rf "$T/p/node_modules"
out3=$(PATH="/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full); check "run 3 exits 0" 0 $?
contains "missing tools give n/a" "n/a (" "$(value 'line coverage' "$out3")"
check "static counts survive missing tools" 7 "$(value 'source LOC' "$out3")"

# --- Python fixture with fake tools: they log their arguments, so the test can see what ran
mkdir -p "$T/py/src" "$T/py/tests" "$T/fbin"
printf '[tool.pyright]\n' >"$T/py/pyproject.toml"
printf 'def f():\n    return 1\n' >"$T/py/src/a.py"
printf 'def test_f():\n    assert 1\n' >"$T/py/tests/test_a.py"
printf 'SECRET=1\n' >"$T/py/.env"; printf '//reg\n' >"$T/py/.npmrc"; printf 'k\n' >"$T/py/key.pem"
(cd "$T/py" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
cat >"$T/fbin/ruff" <<SH
#!/usr/bin/env bash
echo "ruff \$*" >>"$T/tools.log"
case "\$1" in --version) echo "ruff 0.0.0"; exit 0 ;; esac
case " \$* " in *" --isolated "*) ls -A >"$T/cc.list"; echo '[]' >"$T/c901.out"; exit 0 ;; esac
case " \$* " in *" --show-settings "*) printf 'linter.rules.enabled = [\n\tunused-import (F401),\n\tassert (S101),\n]\nlinter.rules.should_fix = [\n\tignored (X999),\n]\n'; exit 0 ;; esac
[ -n "\${FAKE_WRITE:-}" ] && echo x >stray.txt
[ -n "\${FAKE_EDIT:-}" ] && echo '# edited' >>src/a.py
[ -n "\${FAKE_IGN:-}" ] && echo x >ignored.log
if [ -n "\${FAKE_SLEEP:-}" ]; then echo \$\$ >"$T/ruff.pid"; sleep 30 & echo \$! >"$T/sleep.pid"; wait; fi
out=; while [ \$# -gt 0 ]; do [ "\$1" = -o ] && out=\$2; shift; done
[ -n "\$out" ] && printf '%s\n' "\${FAKE_RUFFJSON:-[]}" >"\$out"
exit 0
SH
cat >"$T/fbin/pyright" <<SH
#!/usr/bin/env bash
echo "pyright \$*" >>"$T/tools.log"
echo "warning on stderr" >&2
echo '{"summary":{"errorCount":0}}'
SH
cat >"$T/fbin/python" <<SH
#!/usr/bin/env bash
case "\$1" in
  -c) [ -n "\${FAKE_NOCOV:-}" ] && case "\$2" in *pytest_cov*) exit 1 ;; esac; exit 0 ;;
  -m) echo "python \$*" >>"$T/tools.log"; exit 0 ;;
esac
SH
chmod +x "$T/fbin/ruff" "$T/fbin/pyright" "$T/fbin/python"
PYPATH="$T/fbin:/usr/bin:/bin"

: >"$T/tools.log"
PATH="$PYPATH" bash "$SCRIPT" "$T/py" --static >/dev/null
check "static python run invokes no tool" 0 "$(wc -l <"$T/tools.log" | tr -d ' ')"

outp=$(PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full); check "python full run exits 0" 0 $?
contains "pytest gets --cov with its report" "--cov=src --cov-report=xml:" "$(grep 'python -m pytest' "$T/tools.log")"
contains "ruff runs without a cache" "check --no-cache" "$(grep '^ruff check --no-cache' "$T/tools.log" | head -1)"
check "pyright stderr stays out of the json report" 0 "$(value 'type errors' "$outp")"
check "python tree unchanged" unchanged "$(value 'project tree after the run' "$outp")"
check "scratch copy holds only code, no secrets or config" "src tests" "$(tr '\n' ' ' <"$T/cc.list" | sed 's/ $//')"

# ruff's enabled rules and findings per rule are recorded, for compare
rj='[{"filename":"src/a.py","code":"S101"},{"filename":"src/a.py","code":"S101"},{"filename":"src/a.py","code":"invalid-syntax"}]'
outr=$(FAKE_RUFFJSON="$rj" PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full)
check "enabled ruff rules recorded" "F401 S101" "$(value 'lint rules enabled' "$outr")"
check "findings per rule recorded, uncoded ones left out" "S101:2" "$(value 'lint findings by rule' "$outr")"
check "lint total keeps the uncoded finding" 3 "$(value 'lint findings' "$outr")"
mkdir -p "$T/py/src/sub"; printf '[tool.ruff]\n' >"$T/py/src/sub/pyproject.toml"
outr=$(PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full)
check "a nested ruff config records no rule set" "" "$(value 'lint rules enabled' "$outr")"
rm -rf "$T/py/src/sub"

: >"$T/tools.log"
FAKE_NOCOV=1 PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full >/dev/null
if grep 'python -m pytest' "$T/tools.log" | grep -q -- '--cov'; then echo "FAIL --cov-report or --cov passed without pytest-cov"; fail=1; else echo "ok   no --cov flags without pytest-cov"; fi

# a tool that writes into the project is reported
outw=$(FAKE_WRITE=1 PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full)
contains "a written file makes the tree check say CHANGED" "CHANGED" "$(value 'project tree after the run' "$outw")"
contains "the written file is named" "stray.txt" "$(value 'project tree after the run' "$outw")"
rm -f "$T/py/stray.txt" "$T/ng/stray.txt"

# timeout path
outt=$(FAKE_SLEEP=1 QB_RUN_LIMIT=1 PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full)
contains "a timed-out tool reports exit 124" "124" "$(value 'lint findings' "$outt")"

# a tracked file edited by a tool is detected, an ignored file is classified apart
oute=$(FAKE_EDIT=1 PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full)
contains "an edited tracked file makes the tree CHANGED" "CHANGED" "$(value 'project tree after the run' "$oute")"
contains "the edited tracked file is named" "src/a.py" "$(value 'project tree after the run' "$oute")"
(cd "$T/py" && git checkout -q -- src/a.py)
printf 'ignored.log\n' >"$T/py/.gitignore"
outi=$(FAKE_IGN=1 PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full)
contains "an ignored file is reported apart" "unchanged in git; the run wrote ignored files: ignored.log" "$(value 'project tree after the run' "$outi")"
rm -f "$T/py/ignored.log" "$T/py/.gitignore"

# INT and TERM: the tool's whole process group dies and the scratch directory goes
rm -f "$T/ruff.pid" "$T/sleep.pid"
FAKE_SLEEP=1 PATH="$PYPATH" bash "$SCRIPT" "$T/py" --full >/dev/null 2>&1 &
spid=$!
n=0; while [ ! -s "$T/sleep.pid" ] && [ "$n" -lt 100 ]; do sleep 0.1; n=$((n + 1)); done
kill -TERM "$spid"; wait "$spid" 2>/dev/null; check "TERM exits 143" 143 $?
alive() { if kill -0 "$(cat "$1")" 2>/dev/null; then echo alive; else echo dead; fi; }
n=0; while [ "$(alive "$T/sleep.pid")" = alive ] && [ "$n" -lt 50 ]; do sleep 0.1; n=$((n + 1)); done
check "TERM kills the tool" dead "$(alive "$T/ruff.pid")"
check "TERM kills the tool's child" dead "$(alive "$T/sleep.pid")"
check "TERM removes the scratch directory" 0 "$(find "$T/tmp" -maxdepth 1 -name 'qbaseline.*' | wc -l | tr -d ' ')"

# a project that is not a git repository
cp -R "$T/py" "$T/ng" && rm -rf "$T/ng/.git"
outn=$(PATH="$PYPATH" bash "$SCRIPT" "$T/ng" --static); check "non-git static exits 0" 0 $?
check "non-git source LOC" 2 "$(value 'source LOC' "$outn")"
check "non-git tree unchanged" unchanged "$(value 'project tree after the run' "$outn")"
outn=$(FAKE_WRITE=1 PATH="$PYPATH" bash "$SCRIPT" "$T/ng" --full)
contains "non-git full run is checked too" "CHANGED" "$(value 'project tree after the run' "$outn")"

# --- TypeScript success path: a fake pnpm that answers eslint, tsc, vitest, jscpd and the scratch install
mkdir -p "$T/bin2" "$T/p/node_modules"
cat >"$T/bin2/pnpm" <<SH
#!/usr/bin/env bash
echo "pnpm \$* ENV=\${FAKE_ENV_MARK:-} VDBR=\${pnpm_config_verify_deps_before_run:-unset}" >>"$T/pnpm2.log"
[ "\$1" = add ] && exit 0
case " \$* " in *" --showConfig "*) echo '{"compilerOptions":{"composite": true}}'; exit 0 ;; esac
case " \$* " in *" tsc --noEmit "*) if [ -n "\${TSC_OUT:-}" ]; then printf '%s\n' "\$TSC_OUT"; exit 2; fi ;; esac
out=; od=; rd=; while [ \$# -gt 0 ]; do
  case "\$1" in -o) out=\$2 ;; --outputFile=*) out=\${1#*=} ;; --output) od=\$2 ;; --coverage.reportsDirectory=*) rd=\${1#*=} ;; esac
  shift
done
case " \$* \$out" in *vitest*) :;; esac
if [ -n "\$rd" ]; then mkdir -p "\$rd"; echo '<coverage line-rate="0.85"></coverage>' >"\$rd/cobertura-coverage.xml"; fi
if [ -n "\$od" ]; then mkdir -p "\$od"; echo '{"statistics":{"total":{"percentage":1.5}}}' >"\$od/jscpd-report.json"; fi
if [ -n "\$out" ]; then
  case "\$out" in *vitest.json) echo '{"numFailedTests":0,"numTotalTests":3}' >"\$out" ;; *) echo '[]' >"\$out" ;; esac
fi
exit 0
SH
chmod +x "$T/bin2/pnpm"
mkdir -p "$T/keep" "$T/p/node_modules/@vitest/coverage-v8"
outs=$(FAKE_ENV_MARK=passed PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/keep/cov"); check "ts success run exits 0" 0 $?
check "ts lint findings" 0 "$(value 'lint findings' "$outs")"
check "ts type errors" 0 "$(value 'type errors' "$outs")"
check "ts tests" "0 failed of 3" "$(value 'tests failed' "$outs")"
check "ts coverage" "85.0%" "$(value 'line coverage' "$outs")"
check "ts complexity" 0 "$(value 'complexity over 15' "$outs")"
check "ts duplication" "1.5%" "$(value 'duplication' "$outs")"
check "ts tree unchanged" unchanged "$(value 'project tree after the run' "$outs")"
contains "composite tsconfig points build info into scratch" "--tsBuildInfoFile" "$(grep 'exec tsc --noEmit' "$T/pnpm2.log")"
# pnpm 12 installs before exec/run unless verifyDepsBeforeRun is off, which wrote pnpm-lock.yaml and rewrote node_modules in the project.
contains "pnpm pre-run install is off for exec" "VDBR=false" "$(grep 'exec eslint' "$T/pnpm2.log" | head -1)"
contains "environment reaches the tool" "ENV=passed" "$(grep 'exec eslint' "$T/pnpm2.log" | head -1)"
check "kept coverage xml exists" yes "$(if [ -f "$T/keep/cov/cobertura.xml" ]; then echo yes; else echo no; fi)"
check "kept coverage row" "$(cd "$T/keep" && pwd -P)/cov/cobertura.xml" "$(value 'coverage xml kept' "$outs")"

# vitest with no coverage provider installed: tests are still measured, coverage is an absent tool
rm -rf "$T/p/node_modules/@vitest"
: >"$T/pnpm2.log"
outv=$(PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label before); check "no coverage provider run exits 0" 0 $?
check "no provider: tests are still measured" "0 failed of 3" "$(value 'tests failed' "$outv")"
check "no provider: coverage is an absent tool" "n/a (no vitest coverage provider installed)" "$(value 'line coverage' "$outv")"
case "$(grep 'exec vitest' "$T/pnpm2.log")" in *--coverage*) echo "FAIL no provider: vitest was asked for coverage"; fail=1 ;; *) echo "ok   no provider: vitest runs without --coverage" ;; esac
printf '%s\n' "$outv" >"$T/nov-before.md"
outv2=$(PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label after)
printf '%s\n' "$outv2" >"$T/nov-after.md"
QB_REPO="$T/p" bash "$SCRIPT" --compare "$T/nov-before.md" "$T/nov-after.md" >/dev/null 2>&1; rcv=$?
check "no provider: --compare completes under the absent-tool rule" 0 "$rcv"

# lint scope: the same files the gate wrapper lints; pristine copies under .claude/.harness-base never count
cp "$T/p/package.json" "$T/p/package.json.keep"
cat >"$T/p/package.json" <<'JSON'
{"name":"fx","scripts":{"check":"prettier --check . && bash scripts/gate-baselined.sh lint -- eslint \"{src,test}/**/*.{ts,mjs}\" && bash scripts/gate-baselined.sh types -- tsc --noEmit"},"devDependencies":{"vitest":"1"}}
JSON
mkdir -p "$T/bin3"; RP=$(cd "$T/p" && pwd -P)
cat >"$T/bin3/pnpm" <<SH
#!/usr/bin/env bash
echo "pnpm \$*" >>"$T/pnpm3.log"
out=; while [ \$# -gt 0 ]; do case "\$1" in -o) out=\$2 ;; --outputFile=*) out=\${1#*=} ;; esac; shift; done
case "\$out" in
  *eslint.json) printf '[{"filePath":"$RP/src/a.ts","messages":[{"ruleId":"x"}]},{"filePath":"$RP/.claude/.harness-base/hooks/h.js","messages":[{"ruleId":"x"},{"ruleId":"y"}]}]' >"\$out" ;;
  *vitest.json) echo '{"numFailedTests":0,"numTotalTests":3}' >"\$out" ;;
  ?*) echo '[]' >"\$out" ;;
esac
exit 0
SH
chmod +x "$T/bin3/pnpm"
: >"$T/pnpm3.log"
outl=$(PATH="$T/bin3:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label before)
contains "lint scope: eslint gets the gate wrapper's glob" 'exec eslint {src,test}/**/*.{ts,mjs} -f json' "$(cat "$T/pnpm3.log")"
check "lint scope: .claude/.harness-base findings are not counted" 1 "$(value 'lint findings' "$outl")"
cp "$T/p/package.json.keep" "$T/p/package.json"; rm -f "$T/p/package.json.keep"
: >"$T/pnpm3.log"
outl=$(PATH="$T/bin3:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label before)
contains "lint scope: no gate wrapper in the project lints the root" 'exec eslint . -f json' "$(cat "$T/pnpm3.log")"
# TypeScript: the rules on for a linted file and the findings per rule are recorded, so compare can excuse newly enabled rules
mkdir -p "$T/nodebin" "$T/p/node_modules/eslint"; ln -sf "$(command -v node)" "$T/nodebin/node"
printf '{"name":"eslint","main":"index.js"}\n' >"$T/p/node_modules/eslint/package.json"
cat >"$T/p/node_modules/eslint/index.js" <<'JS'
exports.ESLint = class {
  async calculateConfigForFile() {
    return { rules: { x: [2], '@scope/plugin/on': 'warn', 'off-word': 'off', 'off-number': [0] } };
  }
};
JS
outr=$(PATH="$T/bin3:$T/nodebin:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label before)
check "ts rules: only the rules that are on are listed" "@scope/plugin/on x" "$(value 'lint rules enabled' "$outr")"
check "ts rules: findings are counted per rule, pristine copies left out" "x:1" "$(value 'lint findings by rule' "$outr")"
printf 'throw new Error("broken config");\n' >"$T/p/node_modules/eslint/index.js"
outr=$(PATH="$T/bin3:$T/nodebin:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label before)
check "ts rules: an eslint that cannot be loaded records no rule row" "" "$(value 'lint rules enabled' "$outr")"
check "ts rules: the findings are still counted" 1 "$(value 'lint findings' "$outr")"
rm -rf "$T/p/node_modules/eslint"
# a complexity finding is counted once: out of lint when the complexity row is measured, kept in lint when that row is n/a
mkdir -p "$T/bin4"
for variant in measured na; do
  cat >"$T/bin4/pnpm" <<SH
#!/usr/bin/env bash
out=; while [ \$# -gt 0 ]; do case "\$1" in -o) out=\$2 ;; --outputFile=*) out=\${1#*=} ;; esac; shift; done
[ -f cc.eslint.config.mjs ] && cp cc.eslint.config.mjs "$T/cc.config"
case "\$out" in
  *eslint.json) printf '[{"filePath":"$RP/src/a.ts","messages":[{"ruleId":"x"},{"ruleId":"sonarjs/cognitive-complexity"}]}]' >"\$out" ;;
  *cc.json) [ "$variant" = measured ] && printf '[{"filePath":"$RP/src/a.ts","messages":[{"ruleId":"sonarjs/cognitive-complexity"}]}]' >"\$out" ;;
  *vitest.json) echo '{"numFailedTests":0,"numTotalTests":3}' >"\$out" ;;
  ?*) echo '[]' >"\$out" ;;
esac
exit 0
SH
  chmod +x "$T/bin4/pnpm"
  outx=$(PATH="$T/bin4:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label before)
  if [ "$variant" = measured ]; then
    check "complexity measured: the finding is in the complexity row only" "1|1" "$(value 'lint findings' "$outx")|$(value 'complexity over 15' "$outx")"
  else
    check "complexity row n/a: the finding stays in lint" 2 "$(value 'lint findings' "$outx")"
  fi
done
# the dropped complexity findings must not also be excused as a newly enabled rule
mkdir -p "$T/bin5" "$T/p/node_modules/eslint"
printf '{"name":"eslint","main":"index.js"}\n' >"$T/p/node_modules/eslint/package.json"
cx_table() { # cx_table <label> <x findings> <complexity findings> <rules object>
  printf 'exports.ESLint = class { async calculateConfigForFile() { return { rules: %s }; } };\n' "$4" >"$T/p/node_modules/eslint/index.js"
  node -e 'const [f, x, c] = process.argv.slice(1); const m = (ruleId, n) => Array.from({ length: +n }, () => ({ ruleId })); console.log(JSON.stringify([{ filePath: f, messages: [...m("x", x), ...m("sonarjs/cognitive-complexity", c)] }]))' "$RP/src/a.ts" "$2" "$3" >"$T/bin5/eslint.json"
  node -e 'const [f, c] = process.argv.slice(1); console.log(JSON.stringify([{ filePath: f, messages: Array.from({ length: +c }, () => ({ ruleId: "sonarjs/cognitive-complexity" })) }]))' "$RP/src/a.ts" "$3" >"$T/bin5/cc.json"
  sed -e "s#^  \*eslint.json).*#  *eslint.json) cat '$T/bin5/eslint.json' >\"\$out\" ;;#" -e "s#^  \*cc.json).*#  *cc.json) cat '$T/bin5/cc.json' >\"\$out\" ;;#" "$T/bin4/pnpm" >"$T/bin5/pnpm"
  chmod +x "$T/bin5/pnpm"
  PATH="$T/bin5:$T/nodebin:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label "$1" >"$T/cx-$1.raw"
  # The fake pnpm gives jscpd no report, and compare refuses a failed row in the before table.
  sed 's/^| duplication |.*/| duplication | 1.0% |/' "$T/cx-$1.raw" >"$T/cx-$1.md"
}
cx_table before 10 0 '{ x: 2 }'
cx_table after 13 4 '{ x: 2, "sonarjs/cognitive-complexity": 2 }'
check "complexity measured: the per-rule row drops the complexity rule" "x:13" "$(value 'lint findings by rule' "$(cat "$T/cx-after.md")")"
outc=$(QB_REPO="$T/p" bash "$SCRIPT" --compare "$T/cx-before.md" "$T/cx-after.md"); check "three new old-rule findings beside four complexity ones exit 1" 1 $?
contains "they are marked WORSE, none excused" "| lint findings | 10 | 13 | WORSE |" "$outc"
cx_table before 0 0 '{ x: 2 }'
check "a run with no findings still records the rules enabled" "none|x" "$(value 'lint findings by rule' "$(cat "$T/cx-before.md")")|$(value 'lint rules enabled' "$(cat "$T/cx-before.md")")"
rm -rf "$T/p/node_modules/eslint"
contains "complexity config skips every declaration file extension" "'**/*.d.ts', '**/*.d.mts', '**/*.d.cts'" "$(cat "$T/cc.config")"
contains "complexity config covers every TypeScript extension the lint run can report" "files: ['**/*.{ts,tsx,mts,cts,js,jsx,mjs,cjs}']" "$(cat "$T/cc.config")"
# a real test failure with no provider still reads as failed
mkdir -p "$T/bin3"
sed 's/"numFailedTests":0/"numFailedTests":2/' "$T/bin2/pnpm" >"$T/bin3/pnpm"; chmod +x "$T/bin3/pnpm"
outf=$(PATH="$T/bin3:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --label after)
check "no provider: a failing test still reads as failed" "2 failed of 3" "$(value 'tests failed' "$outf")"
printf '%s\n' "$outf" >"$T/nov-fail.md"
QB_REPO="$T/p" bash "$SCRIPT" --compare "$T/nov-before.md" "$T/nov-fail.md" >/dev/null 2>&1; check "no provider: more failing tests still exit 1" 1 $?
# provider detection: found the way node resolves it, and a doubtful case still asks for coverage
asks_cov() { # asks_cov <label> <expected yes|no> <project dir>
  : >"$T/pnpm2.log"
  PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$3" --full --label after >/dev/null 2>&1
  case "$(grep 'exec vitest' "$T/pnpm2.log")" in *--coverage*) got=yes ;; *) got=no ;; esac
  check "provider detection: $1" "$2" "$got"
}
mkproj() { rm -rf "${T:?}/$1"; mkdir -p "$T/$1"; cp -R "$T/p/." "$T/$1/"; rm -rf "${T:?}/$1/node_modules"; mkdir -p "$T/$1/node_modules"; }
mkproj pv1; mkdir -p "$T/pv1/node_modules/.pnpm/@vitest+coverage-v8@2/node_modules/@vitest/coverage-v8" "$T/pv1/node_modules/@vitest"
ln -s "$T/pv1/node_modules/.pnpm/@vitest+coverage-v8@2/node_modules/@vitest/coverage-v8" "$T/pv1/node_modules/@vitest/coverage-v8"
asks_cov "control, also true on old code: a symlinked provider as pnpm creates it is present" yes "$T/pv1"
mkproj pv2; mkdir -p "$T/pv2/node_modules/@vitest"; ln -s "$T/pv2/gone" "$T/pv2/node_modules/@vitest/coverage-v8"
asks_cov "a broken provider symlink still asks for coverage" yes "$T/pv2"
mkproj pv3; mkdir -p "$T/pv3/node_modules/@vitest/coverage-istanbul"
asks_cov "control, also true on old code: an empty provider folder still asks for coverage" yes "$T/pv3"
rm -rf "$T/pv4"; mkdir -p "$T/pv4/node_modules/@vitest/coverage-v8" "$T/pv4/packages/app"
cp -R "$T/p/." "$T/pv4/packages/app/"; rm -rf "$T/pv4/packages/app/node_modules" "$T/pv4/packages/app/.git"; mkdir -p "$T/pv4/packages/app/node_modules" "$T/pv4/.git"
asks_cov "a provider hoisted to a workspace root is present" yes "$T/pv4/packages/app"
mkproj pv5; printf 'export default { test: { coverage: { provider: "custom", customProviderModule: "./my.ts" } } };\n' >"$T/pv5/vitest.config.ts"
asks_cov "a provider named in the vitest config counts as present" yes "$T/pv5"
mkproj pv6; mkdir -p "$T/pv6/.git"
asks_cov "control: no provider anywhere runs without --coverage" no "$T/pv6"

mkdir -p "$T/p/node_modules/@vitest/coverage-v8"

# --keep-coverage validation
bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/p/cov" >/dev/null 2>&1; check "keep dir inside project exits 2" 2 $?
bash "$SCRIPT" "$T/p" --static --keep-coverage "$T/keep/x" >/dev/null 2>&1; check "keep without --full exits 2" 2 $?
bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/missing/x" >/dev/null 2>&1; check "keep with missing parent exits 2" 2 $?
check "nothing created inside the project" no "$(if [ -e "$T/p/cov" ]; then echo yes; else echo no; fi)"
ln -s "$T/p" "$T/lnk"
bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/lnk" >/dev/null 2>&1; check "keep symlink to the project exits 2" 2 $?
bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/lnk/cov" >/dev/null 2>&1; check "keep under a symlink into the project exits 2" 2 $?
if [ -d "$T/P" ]; then
  bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/P/cov" >/dev/null 2>&1; check "keep with a case-variant project path exits 2" 2 $?
  bash "$SCRIPT" "$T/P" --full --keep-coverage "$T/p/cov" >/dev/null 2>&1; check "case-variant project with keep inside exits 2" 2 $?
else echo "skip case-variant keep-coverage tests: the filesystem is case-sensitive"; fi
mkdir -p "$T/keep2"; echo victim >"$T/victim"; ln -s "$T/victim" "$T/keep2/cobertura.xml"
outl=$(PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/keep2")
contains "a symlinked cobertura.xml is not written through" "is a symlink" "$(value 'coverage xml kept' "$outl")"
check "the symlink target is untouched" victim "$(cat "$T/victim")"
check "a refused write leaves no temporary file" 0 "$(find "$T/keep2" -name '.cobertura.*' | wc -l | tr -d ' ')"
outk=$(PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$T/p" --full --keep-coverage "$T/keep")
check "a rerun overwrites the kept file" "$(cd "$T/keep" && pwd -P)/cobertura.xml" "$(value 'coverage xml kept' "$outk")"
check "a successful write leaves no temporary file" 0 "$(find "$T/keep" -name '.cobertura.*' | wc -l | tr -d ' ')"

# --- --compare: a verdict table, exit 1 when any measured number got worse, 2 on a table it cannot trust
mkdir -p "$T/g" && (cd "$T/g" && git init -q && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m one && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m two)
H1=$(git -C "$T/g" rev-parse HEAD~1); H2=$(git -C "$T/g" rev-parse HEAD)
export QB_REPO="$T/g"
TBL_MODE=full TBL_HEAD=$H1 TBL_TREE=clean TBL_TESTS='0 failed of 3' TBL_THR=1 TBL_GATE='| gate config files | 0 |\n'
tbl() { # tbl <label> <lint> <types> <cov> <cplx> <dup> <supp> <excl>
  printf '| Metric | %s |\n|---|---|\n| lint findings | %s |\n| type errors | %s |\n| tests failed | '"$TBL_TESTS"' |\n| line coverage | %s |\n| complexity over 15 | %s |\n| duplication | %s |\n| suppression lines matching (code files) | %s |\n| coverage, lint and Sonar exclusions | %s |\n| coverage thresholds configured | '"$TBL_THR"' |\n'"$TBL_GATE"'| mode | %s |\n| git head | %s |\n| git tree | %s |\n' "$@" "$TBL_MODE" "$TBL_HEAD" "$TBL_TREE"
}
tbl before 4 2 80.0% 3 1.5% 2 1 >"$T/b.md"
TBL_TREE=dirty tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/same.md"
TBL_TREE=dirty tbl after 1 0 90.5% "2 (cyclomatic proxy)" 1.0% 0 0 >"$T/better.md"
outc=$(bash "$SCRIPT" --compare "$T/b.md" "$T/same.md"); check "compare equal exits 0" 0 $?
contains "compare equal says OK" "OK: no measured number got worse" "$outc"
contains "compare prints both commits" "commits: before ${H1:0:9} (clean), after ${H1:0:9} (dirty)" "$outc"
outc=$(bash "$SCRIPT" --compare "$T/b.md" "$T/better.md"); check "compare improved exits 0" 0 $?
contains "compare names an improvement" "improved" "$outc"
regress() { # regress <name> <lint> <types> <cov> <cplx> <dup> <supp> <excl>
  local n=$1; shift
  TBL_TREE=dirty tbl after "$@" >"$T/r.md"
  outc=$(bash "$SCRIPT" --compare "$T/b.md" "$T/r.md"); check "compare fails on worse $n" 1 $?
  contains "compare table marks $n WORSE" "WORSE" "$outc"
}
regress "lint findings" 5 2 80.0% 3 1.5% 2 1
regress "type errors" 4 3 80.0% 3 1.5% 2 1
regress "coverage" 4 2 79.9% 3 1.5% 2 1
regress "complexity" 4 2 80.0% 4 1.5% 2 1
regress "duplication" 4 2 80.0% 3 1.6% 2 1
regress "suppressions" 4 2 80.0% 3 1.5% 3 1
regress "exclusions" 4 2 80.0% 3 1.5% 2 2
TBL_TREE=dirty tbl after 4 2 "n/a (failed: no coverage report)" 3 1.5% 2 1 >"$T/r.md"
outc=$(bash "$SCRIPT" --compare "$T/b.md" "$T/r.md"); check "a number no longer measured fails" 1 $?
contains "not measured after is named" "not measured after" "$outc"
# a tool absent before and present after is newly measured, not silently skipped
tbl before "n/a (no eslint.config.*)" "n/a (no tsconfig.json)" "n/a (no vitest or jest in package.json)" "n/a (ruff not installed)" "n/a (no pnpm or npx)" 2 1 >"$T/nb.md"
outc=$(bash "$SCRIPT" --compare "$T/nb.md" "$T/better.md"); check "numbers absent before are allowed" 0 $?
contains "newly measured rows carry the value" "newly measured (90.5%)" "$outc"
# n/a before for any other reason is not a baseline
for failed in "n/a (failed: eslint failed, exit 2)" "n/a (eslint failed, exit 2)" "n/a (no test report, exit 1)" "n/a (no coverage report; is a coverage provider installed?)" "n/a (timeout)" "n/a (static mode: nothing was run)" "n/a (not installed anywhere)"; do
  tbl before 4 2 "$failed" 3 1.5% 2 1 >"$T/failed.md"
  bash "$SCRIPT" --compare "$T/failed.md" "$T/better.md" >/dev/null 2>&1; check "a failure string before is not an absent tool: $failed" 2 $?
done
for absent in "n/a (no pnpm)" "n/a (dependencies not installed: no node_modules)" "n/a (no eslint.config.*)" "n/a (no tsconfig.json)" "n/a (no vitest or jest in package.json)" "n/a (ruff not installed)" "n/a (no configured type checker on PATH or in .venv)" "n/a (no python)" "n/a (pytest not installed)" "n/a (pytest-cov not installed)" "n/a (no vitest coverage provider installed)" "n/a (no src, app or lib directory)" "n/a (no pnpm or npx)" "n/a (no package.json, pyproject.toml or requirements file)"; do
  tbl before 4 2 "$absent" 3 1.5% 2 1 >"$T/absent.md"
  bash "$SCRIPT" --compare "$T/absent.md" "$T/better.md" >/dev/null 2>&1; check "an absent tool before is accepted: $absent" 0 $?
done
check "no failure string in the script reads like an absent tool" 0 "$(grep -v 'KEPT=' "$SCRIPT" | grep -cE 'n/a \((no test report|no coverage report|eslint failed|tsc failed|timeout|jscpd failed|pyright failed|complexity run failed)')"
# a static before table cannot be a baseline
TBL_MODE=static tbl before "n/a (static mode: nothing was run)" "n/a (static mode: nothing was run)" "n/a (static mode: nothing was run)" "n/a (static mode: nothing was run)" "n/a (static mode: nothing was run)" 2 1 >"$T/static.md"
TBL_TREE=dirty tbl after 99 99 1.0% 99 50% 9 9 >"$T/bad.md"
bash "$SCRIPT" --compare "$T/static.md" "$T/bad.md" >/dev/null 2>&1; check "a static before table exits 2, not 0" 2 $?
TBL_MODE=static TBL_TREE=dirty tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/staticafter.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/staticafter.md" >/dev/null 2>&1; check "a static after table exits 2" 2 $?
# malformed numbers are not a pass
for bad in "1.5e0%" "1.5.2%" ".5%" "NaN" "-1"; do
  TBL_TREE=dirty tbl after 4 2 80.0% 3 "$bad" 2 1 >"$T/r.md"
  bash "$SCRIPT" --compare "$T/b.md" "$T/r.md" >/dev/null 2>&1; check "malformed duplication [$bad] exits 2" 2 $?
done
# duplicate metric rows are not a way to pick a number
{ cat "$T/same.md"; printf '| lint findings | 0 |\n'; } >"$T/dupafter.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/dupafter.md" >/dev/null 2>&1; check "a duplicate metric row after exits 2" 2 $?
{ cat "$T/b.md"; printf '| lint findings | 99 |\n'; } >"$T/dupbefore.md"
bash "$SCRIPT" --compare "$T/dupbefore.md" "$T/same.md" >/dev/null 2>&1; check "a duplicate metric row before exits 2" 2 $?
# ruff rules that only the after run enables are not a regression; a finding of a rule enabled before still is
ruled() { tbl "$1" "$2" 2 80.0% 3 1.5% 2 1; printf '| lint findings by rule | %s |\n| lint rules enabled | %s |\n' "$3" "$4"; }
ruled before 1 F401:1 "F401 I001" >"$T/rb.md"
TBL_TREE=dirty ruled after 30 "F401:1 S101:29" "F401 I001 S101" >"$T/ra.md"
outc=$(bash "$SCRIPT" --compare "$T/rb.md" "$T/ra.md"); check "findings of newly enabled rules exit 0" 0 $?
contains "newly enabled rules are said to be left out" "| lint findings | 1 | 30 | same (29 from rules not enabled before, not counted) |" "$outc"
contains "newly enabled rules are listed with counts" "not counted as worse: S101:29" "$outc"
TBL_TREE=dirty ruled after 31 "F401:2 S101:29" "F401 I001 S101" >"$T/ra.md"
outc=$(bash "$SCRIPT" --compare "$T/rb.md" "$T/ra.md"); check "a new finding of an old rule still exits 1" 1 $?
contains "the old-rule finding is marked WORSE" "| lint findings | 1 | 31 | WORSE (29 from" "$outc"
TBL_TREE=dirty ruled after 30 "F401:1 S101:28" "F401 I001 S101" >"$T/ra.md"
bash "$SCRIPT" --compare "$T/rb.md" "$T/ra.md" >/dev/null 2>&1; check "an uncoded new finding still exits 1" 1 $?
TBL_TREE=dirty tbl after 30 2 80.0% 3 1.5% 2 1 >"$T/ra.md"
bash "$SCRIPT" --compare "$T/rb.md" "$T/ra.md" >/dev/null 2>&1; check "an after table without rule rows counts every finding" 1 $?
TBL_TREE=dirty ruled after 30 "F401:1 S101:29" "F401 I001 S101" >"$T/ra.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/ra.md" >/dev/null 2>&1; check "a before table without rule rows counts every finding" 1 $?

# eslint rule names (slashes and @) are excused the same way
ruled before 1 x:1 "x" >"$T/rb.md"
TBL_TREE=dirty ruled after 4 "x:1 @scope/eslint-plugin/no-thing:2 no-inline-comments:1" "x @scope/eslint-plugin/no-thing no-inline-comments" >"$T/ra.md"
outc=$(bash "$SCRIPT" --compare "$T/rb.md" "$T/ra.md"); check "findings of newly enabled eslint rules exit 0" 0 $?
contains "newly enabled eslint rules are listed" "@scope/eslint-plugin/no-thing:2 no-inline-comments:1" "$outc"

# the test total may not fall, and a rise in failures or a fall in thresholds is worse
TBL_TESTS='0 failed of 10' tbl before 4 2 80.0% 3 1.5% 2 1 >"$T/t10.md"
TBL_TREE=dirty TBL_TESTS='0 failed of 0' tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/t0.md"
outc=$(bash "$SCRIPT" --compare "$T/t10.md" "$T/t0.md"); check "a fallen test total exits 1" 1 $?
contains "a fallen test total prints both totals" "test total fell 10 to 0" "$outc"
contains "a fallen test total names who records a consolidation" "retaking the baseline" "$outc"
TBL_TREE=dirty TBL_TESTS='0 failed of 12' tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/t12.md"
bash "$SCRIPT" --compare "$T/t10.md" "$T/t12.md" >/dev/null 2>&1; check "a larger test total passes" 0 $?
TBL_TREE=dirty TBL_TESTS='1 failed of 3' tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/tf.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/tf.md" >/dev/null 2>&1; check "a rise in failed tests exits 1" 1 $?
TBL_TREE=dirty TBL_THR=0 tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/thr.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/thr.md" >/dev/null 2>&1; check "a fall in configured thresholds exits 1" 1 $?
# the tie to a commit
TBL_TREE=clean tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/r.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/r.md" >/dev/null 2>&1; check "one commit, both trees clean exits 2" 2 $?
TBL_HEAD=$H2 TBL_TREE=clean tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/r.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/r.md" >/dev/null 2>&1; check "a later commit is accepted" 0 $?
TBL_HEAD=$H2 TBL_TREE=clean tbl before 4 2 80.0% 3 1.5% 2 1 >"$T/b2.md"
TBL_HEAD=$H1 TBL_TREE=clean tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/r.md"
bash "$SCRIPT" --compare "$T/b2.md" "$T/r.md" >/dev/null 2>&1; check "a before commit that is not an ancestor exits 2" 2 $?
TBL_HEAD="no git" TBL_TREE="no git" tbl before 4 2 80.0% 3 1.5% 2 1 >"$T/ng.md"
TBL_HEAD="no git" TBL_TREE="no git" tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/ng2.md"
mkdir -p "$T/nogit"
outc=$(QB_REPO="$T/nogit" bash "$SCRIPT" --compare "$T/ng.md" "$T/ng2.md"); check "outside a repository the comparison still runs" 0 $?
contains "outside a repository is stated" "no git" "$outc"
bash "$SCRIPT" --compare "$T/ng.md" "$T/ng2.md" >/dev/null 2>&1; check "a no git table inside a repository exits 2" 2 $?
bash "$SCRIPT" --compare "$T/b.md" "$T/ng2.md" >/dev/null 2>&1; check "one no git table inside a repository exits 2" 2 $?
TBL_HEAD=0123456789012345678901234567890123456789 TBL_TREE=clean tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/unk.md"
unkout=$(bash "$SCRIPT" --compare "$T/b.md" "$T/unk.md" 2>&1 >/dev/null); check "an unresolvable after commit exits 2" 2 $?
contains "an unresolvable commit is named" "is not in" "$unkout"
TBL_TREE=dirty
printf '| Metric | before |\n|---|---|\n| lint findings | n/a (no eslint.config.*) |\n| mode | full |\n| git head | no git |\n| git tree | no git |\n' >"$T/none.md"
QB_REPO="$T/nogit" bash "$SCRIPT" --compare "$T/none.md" "$T/none.md" >/dev/null 2>&1; check "a table missing its metric rows exits 2" 2 $?
bash "$SCRIPT" --compare "$T/b.md" >/dev/null 2>&1; check "one single-column file exits 2" 2 $?
outc=$(bash "$SCRIPT" --compare "$T/b.md" "$T/better.md")
printf '%s\n' "$outc" | sed '/^$/,$d' >"$T/rec.md"
bash "$SCRIPT" --compare "$T/rec.md" >/dev/null 2>&1; check "a saved compare table re-compares before with after, ignoring the verdict column" 0 $?
bash "$SCRIPT" --compare "$T/b.md" "$T/nope.md" >/dev/null 2>&1; check "compare with a missing file exits 2" 2 $?
bash "$SCRIPT" --compare >/dev/null 2>&1; check "compare without files exits 2" 2 $?

# the table records the commit and tree state, and the wider suppression and exclusion forms are counted
gp="$T/gp"; mkdir -p "$gp/src"; printf 'const a = 1;\n' >"$gp/src/a.ts"; printf '{}\n' >"$gp/tsconfig.json"; printf '{"name":"g"}\n' >"$gp/package.json"
(cd "$gp" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
outc=$(bash "$SCRIPT" "$gp" --static)
check "table records the head" "$(git -C "$gp" rev-parse HEAD)" "$(value "git head" "$outc")"
check "table records a clean tree" "clean" "$(value "git tree" "$outc")"
printf 'x\n' >"$gp/src/u.ts"
outc=$(bash "$SCRIPT" "$gp" --static); check "table records a dirty tree" "dirty" "$(value "git tree" "$outc")"
rm -f "$gp/src/u.ts"
base_supp=$(value "suppression lines matching (code files)" "$(bash "$SCRIPT" "$gp" --static)")
for form in '# pylint: disable=x' '// biome-ignore lint: x' '# nosec' '# pragma: no cover' '# pragma: no branch' '/* v8 ignore next */' '/* istanbul ignore next */' '// @ts-expect-error' '// @ts-nocheck' '# type: ignore' '# noqa' '@SuppressWarnings("x")' '# type:ignore' '# NOQA' '/* istanbul  ignore next */'; do
  printf 'x = 1 %s\n' "$form" >"$gp/src/s.ts"
  now=$(value "suppression lines matching (code files)" "$(bash "$SCRIPT" "$gp" --static)")
  check "suppression form counted: $form" "$((base_supp + 1))" "$now"
done
printf 'x = 1  # noqa  # type: ignore\n' >"$gp/src/s.ts"
check "two suppressions on one line count twice" "$((base_supp + 2))" "$(value "suppression lines matching (code files)" "$(bash "$SCRIPT" "$gp" --static)")"
rm -f "$gp/src/s.ts"; mkdir -p "$gp/vendor"; printf 'x = 1  # noqa\n' >"$gp/vendor/v.ts"
check "a vendor directory is not counted" "$base_supp" "$(value "suppression lines matching (code files)" "$(bash "$SCRIPT" "$gp" --static)")"
rm -rf "$gp/vendor"
base_excl=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
excl_form() { # excl_form <file> <line>
  printf '%s\n' "$2" >"$gp/$1"
  now=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
  check "exclusion form counted: $1 $2" "$((base_excl + 1))" "$now"
  rm -f "$gp/$1"
}
excl_form sonar-project.properties 'sonar.exclusions=src/**'
excl_form sonar-project.properties 'sonar.coverage.exclusions=src/**'
excl_form vitest.config.ts '    exclude: ["src/**"],'
excl_form .coveragerc 'omit = src/*'
excl_form .eslintignore 'src/legacy'
excl_form eslint.config.mjs 'ignorePatterns: ["src"]'
excl_form .jscpd.json '"ignore": ["src"]'
excl_form ruff.toml 'extend-exclude = ["src"]'
excl_form vitest.config.ts 'export default { test: { coverage: { exclude: ["src"] } } };'
excl_form eslint.config.mjs 'export default [{ ignores: ["src"] }];'
excl_form ruff.toml 'ignore = ["E501"]'
excl_form pyproject.toml 'ignore_errors = true'
excl_form pytest.ini 'addopts = --ignore=tests/slow'
excl_form sonar-project.properties 'sonar.issue.ignore.multicriteria=e1'
excl_form eslint.config.mjs "export default [{ rules: { 'no-undef': 'off' } }];"
excl_form eslint.config.mjs "export default [{ rules: { 'no-undef': 0 } }];"

# exclusions count entries: a new entry in an existing list rises the count, and compare exits 1
excl_pair() { # excl_pair <name> <file> <before content> <after content> <before count> <after count>
  printf '%s\n' "$3" >"$gp/$2"; e1=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
  printf '%s\n' "$4" >"$gp/$2"; e2=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
  rm -f "$gp/$2"
  check "$1: count before" "$((base_excl + $5))" "$e1"
  check "$1: count after" "$((base_excl + $6))" "$e2"
  tbl before 4 2 80.0% 3 1.5% 2 "$e1" >"$T/xb.md"; TBL_TREE=dirty tbl after 4 2 80.0% 3 1.5% 2 "$e2" >"$T/xa.md"
  bash "$SCRIPT" --compare "$T/xb.md" "$T/xa.md" >/dev/null 2>&1; check "$1: compare exits 1" 1 $?
}
excl_pair "ruff ignore list grows" ruff.toml 'ignore = ["E501"]' 'ignore = ["E501","E402"]' 1 2
excl_pair "a second rule off on one line" eslint.config.mjs "export default [{ rules: { 'a': 'off' } }];" "export default [{ rules: { 'a': 'off', 'b': 'off' } }];" 1 2
excl_pair "a multi-line exclude list grows" vitest.config.ts 'export default { test: { coverage: {
  exclude: [
    "src/a",
  ] } } };' 'export default { test: { coverage: {
  exclude: [
    "src/a",
    "src/b",
  ] } } };' 1 2
excl_delta() { # excl_delta <file> <content> <delta>
  printf '%s\n' "$2" >"$gp/$1"
  check "exclusion delta $3: $1 $2" "$((base_excl + $3))" "$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")"
  rm -f "$gp/$1"
}
# the harness's own seeded entries (the seeded .jscpd.json ignore list, the ignores tc-copy.sh adds to eslint.config.*) are not project-added exclusions
seed_jscpd='{ "ignore": ["**/*.{test,spec}.{ts,tsx}", "**/*.d.ts", "node_modules/**", "dist/**", "build/**", ".next/**", "coverage/**"] }'
excl_delta .jscpd.json "$seed_jscpd" 0
excl_delta .jscpd.json '{ "ignore": [
  "**/*.d.ts",
  "node_modules/**",
  "coverage/**"
] }' 0
excl_delta .jscpd.json '{ "ignore": ["node_modules/**", "src/legacy/**"] }' 1
excl_delta .jscpd.json '{ "ignore": ["src/legacy/**", "node_modules/**"] }' 1
excl_delta .jscpd.json "{ \"ignore\": [\"**/tests/**\"] }" 1
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**'] }, { ignores: ['.claude/.harness-base/**', 'scripts/{check-comments,duplicate-tests-ts,check-route-logging}.mjs'] }];" 0
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**', 'src/legacy/**'] }];" 1
excl_delta eslint.config.mjs "export default [{ ignores: ['src/legacy/**', 'coverage/**'] }];" 1
# a seeded token written a second time by the person is theirs and still counts, in another block or the same list
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**'] }, { ignores: ['coverage/**'] }];" 1
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**', 'coverage/**'] }];" 1
excl_delta .jscpd.json '{ "ignore": ["**/*.d.ts", "node_modules/**", "node_modules/**"] }' 1
# gennext adopt: the seeded hook files recorded in the project's .claude/seeded-paths.txt are ignored by refresh-toolchain.sh, so they are the harness's; a hook the project owns still counts
mkdir -p "$gp/.claude"; printf '.claude/hooks/user-prompt-guard.cjs\n.claude/evil.js\nscripts/check-comments.mjs\n' >"$gp/.claude/seeded-paths.txt"
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**', '.claude/hooks/user-prompt-guard.cjs'] }];" 0
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**', '.claude/hooks/user-prompt-guard.cjs', '.claude/hooks/my-own.cjs'] }];" 1
# a project-owned path listed in seeded-paths.txt is not a path the plugin ships, so it still counts
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**', '.claude/evil.js'] }];" 1
rm -rf "$gp/.claude"
excl_delta eslint.config.mjs "export default [{ ignores: ['coverage/**', '.claude/hooks/user-prompt-guard.cjs'] }];" 1
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: ["coverage/**"] } } };' 1
# fresh adoption: the harness writes those lines after the baseline; compare right after reports no WORSE row, and exits 0
excl_pair_same() { # excl_pair_same <name> <file> <after content>: the project had no such file before the adoption wrote it
  e1=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
  printf '%s\n' "$3" >"$gp/$2"; e2=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
  rm -f "$gp/$2"
  check "$1: count unchanged" "$e1" "$e2"
  tbl before 4 2 80.0% 3 1.5% 2 "$e1" >"$T/xb.md"; TBL_TREE=dirty tbl after 4 2 80.0% 3 1.5% 2 "$e2" >"$T/xa.md"
  bash "$SCRIPT" --compare "$T/xb.md" "$T/xa.md" >"$T/xo.txt" 2>&1; rc=$?
  check "$1: compare has no WORSE row" 0 "$(grep -c WORSE "$T/xo.txt")"
  check "$1: compare does not exit 1" 0 "$([ "$rc" = 1 ] && echo 1 || echo 0)"
}
excl_pair_same "fresh adoption seeds .jscpd.json" .jscpd.json "$seed_jscpd"
# fastapi: the ruff extend-exclude and per-file-ignores entries the adopt writes into pyproject.toml are the harness's; a project's own entry still counts
# the adopt route writes the ruff entries only, not the template's coverage omit, so the simulated adoption leaves that line out
seed_py=$(grep -v '^omit = ' "$(dirname "$SCRIPT")/../../scaffold/fastapi/template/pyproject.toml")
excl_delta pyproject.toml "$seed_py" 0
excl_pair_same "fresh fastapi adoption seeds the ruff entries in pyproject.toml" pyproject.toml "$seed_py"
excl_delta pyproject.toml "$seed_py
[tool.ruff.lint.isort]
extend-exclude = [\"src/legacy\"]" 1
excl_delta pyproject.toml "$seed_py
[tool.ruff.lint.per-file-ignores.x]
\"legacy/**/*.py\" = [\"E501\"]" 1
# a seeded line the person changed is theirs whole: its three codes count
excl_delta pyproject.toml "$(printf '%s\n' "$seed_py" | sed 's|^"tests/\*\*/\*\.py" = \["S101", "S105"\]|"tests/**/*.py" = ["S101", "S105", "S106"]|')" 3
# the exemption is read from the plugin's own files at run time: a changed template entry is followed, a missing or unparseable one exempts nothing
mkdir -p "$T/pg/skills/migrate/general" "$T/pg/skills/scaffold/shared/template-ts"
cp "$SCRIPT" "$T/pg/skills/migrate/general/quality-baseline.sh"
mkdir -p "$T/pg/skills/scaffold/shared/template/scripts"
cp "$(dirname "$SCRIPT")/../../scaffold/shared/template/scripts/seeded-files.sh" "$T/pg/skills/scaffold/shared/template/scripts/seeded-files.sh"
cp "$(dirname "$SCRIPT")/../../scaffold/shared/template.manifest" "$T/pg/skills/scaffold/shared/template.manifest"
cp "$(dirname "$SCRIPT")/../../scaffold/shared/seeded-ignores.txt" "$T/pg/skills/scaffold/shared/seeded-ignores.txt"
printf '%s\n' '{ "ignore": ["only/this/**"] }' >"$T/pg/skills/scaffold/shared/template-ts/.jscpd.json"
pg_excl() { printf '%s\n' "$1" >"$gp/$2"; value "coverage, lint and Sonar exclusions" "$(bash "$T/pg/skills/migrate/general/quality-baseline.sh" "$gp" --static)"; rm -f "$gp/$2"; }
check "template entry changed: the new entry is exempt" "$base_excl" "$(pg_excl '{ "ignore": ["only/this/**"] }' .jscpd.json)"
check "template entry changed: the old default entry is no longer exempt" "$((base_excl + 1))" "$(pg_excl '{ "ignore": ["node_modules/**"] }' .jscpd.json)"
printf '%s\n' 'not json' >"$T/pg/skills/scaffold/shared/template-ts/.jscpd.json"
check "template unparseable: nothing is exempt" "$((base_excl + 1))" "$(pg_excl '{ "ignore": ["only/this/**"] }' .jscpd.json)"
rm -f "$T/pg/skills/scaffold/shared/template-ts/.jscpd.json"
check "template missing: nothing is exempt" "$((base_excl + 1))" "$(pg_excl '{ "ignore": ["only/this/**"] }' .jscpd.json)"
sed -i.bak 's|^coverage-ignore=.*|coverage-ignore=other/**|' "$T/pg/skills/scaffold/shared/seeded-ignores.txt"
check "seeded-ignores.txt changed: the new eslint entry is exempt" "$base_excl" "$(pg_excl "export default [{ ignores: ['other/**'] }];" eslint.config.mjs)"
check "seeded-ignores.txt changed: the old eslint entry is no longer exempt" "$((base_excl + 1))" "$(pg_excl "export default [{ ignores: ['coverage/**'] }];" eslint.config.mjs)"
rm -f "$T/pg/skills/scaffold/shared/seeded-ignores.txt"
check "seeded-ignores.txt missing: nothing is exempt" "$((base_excl + 1))" "$(pg_excl "export default [{ ignores: ['other/**'] }];" eslint.config.mjs)"
mkdir -p "$T/pg/skills/scaffold/fastapi/template"
check "template pyproject missing: nothing is exempt" "$((base_excl + 10))" "$(pg_excl "$seed_py" pyproject.toml)"
cp "$(dirname "$SCRIPT")/../../scaffold/fastapi/template/pyproject.toml" "$T/pg/skills/scaffold/fastapi/template/pyproject.toml"
check "template pyproject present: the seeded ruff entries are exempt" "$base_excl" "$(pg_excl "$seed_py" pyproject.toml)"
printf '%s\n' "$seed_jscpd" >"$gp/.jscpd.json"
e1=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)")
printf '%s\n' '{ "ignore": ["**/*.d.ts", "src/legacy/**"] }' >"$gp/.jscpd.json"
e2=$(value "coverage, lint and Sonar exclusions" "$(bash "$SCRIPT" "$gp" --static)"); rm -f "$gp/.jscpd.json"
tbl before 4 2 80.0% 3 1.5% 2 "$e1" >"$T/xb.md"; TBL_TREE=dirty tbl after 4 2 80.0% 3 1.5% 2 "$e2" >"$T/xa.md"
bash "$SCRIPT" --compare "$T/xb.md" "$T/xa.md" >"$T/xo.txt" 2>&1; check "a person's exclusion added after adoption: compare exits 1" 1 $?
contains "a person's exclusion added after adoption: WORSE row" WORSE "$(cat "$T/xo.txt")"

excl_delta eslint.config.mjs "export default [{ rules: { 'complexity': ['error', { max: 0 }] } }];" 0
excl_delta eslint.config.mjs "export default [{ rules: { 'max-depth': ['error', { max: 0 }], 'curly': 'error' } }];" 0
excl_delta eslint.config.mjs "export default [{ rules: { 'x': ['off'] } }];" 1
excl_delta eslint.config.mjs "export default [{ rules: { 'x': [0, { a: 1 }] } }];" 1
excl_delta eslint.config.mjs "export default [{ rules: { ...base, 'x': 0, 'y': \"off\", eqeqeq: 0 } }];" 3
excl_delta .eslintrc.json '{ "rules": { "no-undef": "off", "max": ["error", { "max": 0 }] } }' 1
excl_delta eslint.config.mjs "export default [{ rules: { 'x': 'off10' } }];" 0
excl_delta eslint.config.mjs "export default [{ rules: { 'x': 0.5, 'y': 01 } }];" 0
excl_delta vitest.config.ts 'export default { test: { coverage: { include: ["src/a", "src/b"] } } };' 0
excl_delta .coveragerc '[run]
omit =
    a/*
    b/*
    c/*' 3
excl_delta sonar-project.properties 'sonar.exclusions=a,b,c' 3
excl_delta pytest.ini '[pytest]
addopts = --ignore=t/a --ignore=t/b' 2

# every row, rule, comma item, YAML item and JSON entry counts, and compare exits 1 on a rise
excl_pair "ruff lint per-file-ignores gets a row" pyproject.toml '[tool.ruff.lint.per-file-ignores]
"tests/*" = ["S101"]' '[tool.ruff.lint.per-file-ignores]
"tests/*" = ["S101"]
"scripts/*" = ["T201"]' 1 2
excl_pair "ruff lint per-file-ignores gets a rule" pyproject.toml '[tool.ruff.lint.per-file-ignores]
"tests/*" = ["S101"]' '[tool.ruff.lint.per-file-ignores]
"tests/*" = ["S101","E402"]' 1 2
excl_pair "ruff per-file-ignores table gets a rule" pyproject.toml '[tool.ruff.per-file-ignores]
"tests/*" = ["S101"]' '[tool.ruff.per-file-ignores]
"tests/*" = ["S101","E402"]' 1 2
excl_pair "ruff.toml per-file-ignores gets a rule" ruff.toml '[lint.per-file-ignores]
"tests/*" = ["S101"]' '[lint.per-file-ignores]
"tests/*" = ["S101","E402"]' 1 2
excl_pair ".coveragerc omit comma list grows" .coveragerc '[run]
omit = a/*' '[run]
omit = a/*,b/*,c/*' 1 3
excl_pair "setup.cfg exclude comma list grows" setup.cfg '[flake8]
exclude = a' '[flake8]
exclude = a,b' 1 2
excl_pair "tox.ini ignore comma list grows" tox.ini '[flake8]
ignore = E501' '[flake8]
ignore = E501,E402' 1 2
excl_pair "setup.cfg per-file-ignores grows" setup.cfg '[flake8]
per-file-ignores =
    tests/*: S101' '[flake8]
per-file-ignores =
    tests/*: S101
    docs/*: E501' 1 2
excl_pair ".pylintrc ignore list grows" .pylintrc '[MASTER]
ignore=a' '[MASTER]
ignore=a,b' 1 2
excl_pair ".pylintrc disable list grows" .pylintrc '[MESSAGES CONTROL]
disable=C0114' '[MESSAGES CONTROL]
disable=C0114,C0115' 1 2
excl_pair ".eslintrc.yml ignorePatterns gets an item" .eslintrc.yml 'ignorePatterns:
  - a' 'ignorePatterns:
  - a
  - b' 1 2
excl_pair ".eslintrc.yaml inline ignorePatterns grows" .eslintrc.yaml 'ignorePatterns: [a]' 'ignorePatterns: [a, b]' 1 2
excl_pair ".eslintrc.yml gets a rule set to off" .eslintrc.yml 'rules:
  a: off' 'rules:
  a: off
  b: off' 1 2
excl_pair ".eslintrc.yml gets a rule set to 0" .eslintrc.yml 'rules:
  a: off' 'rules:
  a: off
  b: 0' 1 2
excl_pair ".eslintrc.yml gets a rule set to [off]" .eslintrc.yml 'rules:
  a: off' 'rules:
  a: off
  b: [off, x]' 1 2
excl_pair ".nycrc exclude list grows" .nycrc '{ "exclude": ["a"] }' '{ "exclude": ["a", "b"] }' 1 2
excl_pair ".nycrc.json exclude list grows" .nycrc.json '{
  "exclude": [
    "a"
  ]
}' '{
  "exclude": [
    "a",
    "b"
  ]
}' 1 2
excl_pair "package.json nyc exclude grows" package.json '{ "nyc": { "exclude": ["a"] } }' '{ "nyc": { "exclude": ["a", "b"] } }' 1 2
excl_pair "package.json jest ignore patterns grow" package.json '{ "jest": { "coveragePathIgnorePatterns": ["a"] } }' '{ "jest": { "coveragePathIgnorePatterns": ["a", "b"] } }' 1 2
excl_pair "package.json eslintConfig ignorePatterns grow" package.json '{ "eslintConfig": { "ignorePatterns": ["a"] } }' '{ "eslintConfig": { "ignorePatterns": ["a", "b"] } }' 1 2
excl_pair "tsconfig exclude grows" tsconfig.json '{ "exclude": ["a"] }' '{ "exclude": ["a", "b"] }' 1 2
excl_pair "tsconfig.build.json exclude grows" tsconfig.build.json '{ "exclude": ["a"] }' '{ "exclude": ["a", "b"] }' 1 2
excl_pair ".eslintrc.json ignorePatterns grow" .eslintrc.json '{ "ignorePatterns": ["a"] }' '{ "ignorePatterns": ["a", "b"] }' 1 2
excl_pair "biome rule set to off" biome.json '{ "linter": { "rules": { "style": { "a": "off" } } } }' '{ "linter": { "rules": { "style": { "a": "off", "b": "off" } } } }' 1 2
excl_pair "biome.jsonc files ignore grows" biome.jsonc '{ "files": { "ignore": ["a"] } }' '{ "files": { "ignore": ["a", "b"] } }' 1 2
excl_pair "biome linter ignore grows" biome.json '{ "linter": { "ignore": ["a"] } }' '{ "linter": { "ignore": ["a", "b"] } }' 1 2
excl_delta package.json '{ "dependencies": { "ignore": "^5.0.0" } }' 0
excl_pair "pytest.ini addopts continuation line gets an ignore" pytest.ini '[pytest]
addopts =
    --ignore=a' '[pytest]
addopts =
    --ignore=a
    --ignore=b' 1 2
excl_pair "biome includes gets a negation" biome.json '{ "files": { "includes": ["**", "!a"] } }' '{ "files": { "includes": ["**", "!a", "!b"] } }' 1 2
excl_delta biome.json '{ "files": { "includes": ["**", "src"] } }' 0
excl_delta biome.json '{ "formatter": { "x": "off" } }' 0
excl_delta .eslintrc.yml 'rules:
  a: error
  b: warn' 0

# jest ignore patterns, globalIgnores and ruff dotted keys count
excl_pair "jest testPathIgnorePatterns in package.json grows" package.json '{ "jest": { "testPathIgnorePatterns": ["a"] } }' '{ "jest": { "testPathIgnorePatterns": ["a", "b"] } }' 1 2
excl_pair "jest modulePathIgnorePatterns in package.json grows" package.json '{ "jest": { "modulePathIgnorePatterns": ["a"] } }' '{ "jest": { "modulePathIgnorePatterns": ["a", "b"] } }' 1 2
excl_pair "jest.config testPathIgnorePatterns grows" jest.config.js 'module.exports = { testPathIgnorePatterns: ["a"] };' 'module.exports = { testPathIgnorePatterns: ["a", "b"] };' 1 2
excl_pair "globalIgnores call grows" eslint.config.mjs 'export default [globalIgnores(["a/**"])];' 'export default [globalIgnores(["a/**", "b/**"])];' 1 2
excl_pair "ruff.toml lint.ignore grows" ruff.toml 'lint.ignore = ["E501"]' 'lint.ignore = ["E501","F401"]' 1 2
excl_pair "ruff.toml lint.extend-ignore grows" ruff.toml 'lint.extend-ignore = ["E501"]' 'lint.extend-ignore = ["E501","F401"]' 1 2
excl_pair "pyproject tool.ruff lint.ignore grows" pyproject.toml '[tool.ruff]
lint.ignore = ["E501"]' '[tool.ruff]
lint.ignore = ["E501","F401"]' 1 2
# comments are removed from the text before entries are counted
excl_pair "an entry after a leading block comment counts" jest.config.cjs "module.exports = {
  testPathIgnorePatterns: ['/x/',
 /* c */ '/y/'],
};" "module.exports = {
  testPathIgnorePatterns: ['/x/',
 /* c */ '/y/', '/z/'],
};" 2 3
excl_pair "a block comment spanning lines inside the array" jest.config.cjs "module.exports = { testPathIgnorePatterns: [
  '/a/',
  /* one
     two '/q/' */
  '/b/' ] };" "module.exports = { testPathIgnorePatterns: [
  '/a/',
  /* one
     two '/q/' */
  '/b/', '/c/' ] };" 2 3
excl_pair "a // comment between entries" jest.config.cjs "module.exports = { testPathIgnorePatterns: [
  '/a/', // keep '/q/' out
  '/b/' ] };" "module.exports = { testPathIgnorePatterns: [
  '/a/', // keep '/q/' out
  '/b/', '/c/' ] };" 2 3
excl_pair "strings containing // and /* are one entry each" jest.config.cjs "module.exports = { testPathIgnorePatterns: ['/a//x/', '/b/*/c/*'] };" "module.exports = { testPathIgnorePatterns: ['/a//x/', '/b/*/c/*', 'http://h'] };" 2 3
excl_pair "a // comment after the key, the array on the next line" jest.config.cjs "module.exports = { testPathIgnorePatterns: // the list
  ['/a/', '/b/'] };" "module.exports = { testPathIgnorePatterns: // the list
  ['/a/', '/b/', '/c/'] };" 2 3
excl_pair "the array on the line after the key" jest.config.cjs "module.exports = { testPathIgnorePatterns:
  ['/a/', '/b/'] };" "module.exports = { testPathIgnorePatterns:
  ['/a/', '/b/', '/c/'] };" 2 3
excl_pair "globalIgnores with the array on the next line" eslint.config.mjs 'export default [globalIgnores(
  ["a/**", "b/**"]
)];' 'export default [globalIgnores(
  ["a/**", "b/**", "c/**"]
)];' 2 3
excl_pair "playwright testIgnore grows" playwright.config.ts "export default { testIgnore: ['**/a/**'] };" "export default { testIgnore: ['**/a/**', '**/b/**'] };" 1 2
excl_pair "a toml # comment between entries" pyproject.toml '[tool.coverage.run]
omit = [
  "a/*", # keep "q/*" out
  "b/*",
]' '[tool.coverage.run]
omit = [
  "a/*", # keep "q/*" out
  "b/*",
  "c/*",
]' 2 3
excl_delta jest.config.js 'module.exports = { watchPathIgnorePatterns: ["a"], transformIgnorePatterns: ["b"] };' 0

# the gate configuration section and exit 3
gate_tbl() { # gate_tbl <label> <lint> <gate rows...>: a table whose gate rows are the remaining arguments as "path=hash"
  local label=$1 lint=$2 rows="" n=0 a; shift 2
  for a in "$@"; do rows="${rows}| gate config: ${a%%=*} | ${a#*=} |\n"; n=$((n + 1)); done
  TBL_GATE="| gate config files | $n |\n$rows" tbl "$label" "$lint" 2 80.0% 3 1.5% 2 1
}
gate_run() { # gate_run <before lint> <after lint> <before rows> <after rows>: compare, output in $outg and status in $rcg
  # shellcheck disable=SC2086  # the row lists are space-separated words
  gate_tbl before "$1" $3 >"$T/gb.md"
  # shellcheck disable=SC2086
  TBL_TREE=dirty gate_tbl after "$2" $4 >"$T/ga.md"
  outg=$(bash "$SCRIPT" --compare "$T/gb.md" "$T/ga.md" 2>&1); rcg=$?
}
gate_run 4 4 "pyproject.toml=aaaa111122223333" "pyproject.toml=bbbb111122223333"
check "a changed gate file with equal counts exits 3" 3 $rcg
contains "the changed file is named" "changed: pyproject.toml" "$outg"
contains "the review line is printed" "REVIEW: 1 gate configuration file(s) changed; show this list to the user before reporting the migration as done." "$outg"
contains "the section heading is printed" "Gate configuration changed (1):" "$outg"
gate_run 4 4 "tsconfig.json=aaaa111122223333 package.json=cccc111122223333" "tsconfig.json=dddd111122223333 package.json=cccc111122223333"
check "a narrowed tsconfig include exits 3" 3 $rcg
contains "tsconfig.json is listed" "changed: tsconfig.json" "$outg"
case "$outg" in *"changed: package.json"*) echo "FAIL an unchanged file is listed"; fail=1 ;; *) echo "ok   an unchanged file is not listed" ;; esac
gate_run 4 4 "" "mypy.ini=eeee111122223333"
check "an added mypy.ini exits 3" 3 $rcg
contains "mypy.ini shows as added" "added: mypy.ini" "$outg"
gate_run 4 4 "mypy.ini=eeee111122223333" ""
check "a removed gate file exits 3" 3 $rcg
contains "a removed file shows as removed" "removed: mypy.ini" "$outg"
gate_run 4 5 "pyproject.toml=aaaa111122223333" "pyproject.toml=bbbb111122223333"
check "a worse number with a config change exits 1" 1 $rcg
contains "exit 1 still prints the section" "changed: pyproject.toml" "$outg"
case "$outg" in *"REVIEW:"*) echo "FAIL exit 1 prints the review line"; fail=1 ;; *) echo "ok   exit 1 prints no review line" ;; esac
gate_run 4 4 "pyproject.toml=aaaa111122223333" "pyproject.toml=aaaa111122223333"
check "no config change and nothing worse exits 0" 0 $rcg
case "$outg" in *"Gate configuration changed"*) echo "FAIL an equal hash lists the section"; fail=1 ;; *) echo "ok   an equal hash lists no section" ;; esac
printf '| Metric | before |\n|---|---|\n| lint findings | 4 |\n| mode | full |\n' >/dev/null
TBL_GATE='' tbl before 4 2 80.0% 3 1.5% 2 1 >"$T/gold.md"
TBL_TREE=dirty gate_tbl after 4 >"$T/ga.md"
bash "$SCRIPT" --compare "$T/gold.md" "$T/ga.md" >/dev/null 2>&1; check "a before table without the gate section exits 2" 2 $?
outg=$(bash "$SCRIPT" --compare "$T/gold.md" "$T/ga.md" 2>&1); contains "the old table message asks for a retake" "retake the baseline" "$outg"
gate_tbl before 4 >"$T/gb.md"; TBL_GATE='' TBL_TREE=dirty tbl after 4 2 80.0% 3 1.5% 2 1 >"$T/gold.md"
bash "$SCRIPT" --compare "$T/gb.md" "$T/gold.md" >/dev/null 2>&1; check "an after table without the gate section exits 2" 2 $?
# a worse suppression row prints the retake rule
TBL_TREE=dirty gate_tbl after 4 >"$T/ga.md"; gate_tbl before 4 >"$T/gb.md"
regress_out=$(TBL_TREE=dirty TBL_GATE='| gate config files | 0 |\n' tbl after 4 2 80.0% 3 1.5% 3 1 >"$T/r.md"; bash "$SCRIPT" --compare "$T/gb.md" "$T/r.md" 2>&1)
contains "a worse suppression row prints the retake rule" "the agent never retakes it" "$regress_out"

# a globalIgnores argument that is not a literal array keeps the key count; a change is still reported as changed
excl_delta eslint.config.mjs 'export default [globalIgnores([...base])];' 1
excl_delta eslint.config.mjs 'export default [globalIgnores([...base, ...more])];' 2
gate_run 4 4 "eslint.config.mjs=aaaa111122223333" "eslint.config.mjs=bbbb111122223333"
check "a changed non-countable ignore list exits 3" 3 $rcg
contains "the non-countable file is reported as changed" "changed: eslint.config.mjs" "$outg"
# an n/a gate row has its own message
TBL_GATE='| gate config files | n/a (no shasum or sha256sum) |\n' tbl before 4 2 80.0% 3 1.5% 2 1 >"$T/gna.md"
gate_tbl after 4 >"$T/ga.md"
outn=$(TBL_TREE=dirty bash "$SCRIPT" --compare "$T/gna.md" "$T/ga.md" 2>&1); check "an n/a gate row before exits 2" 2 $?
contains "an n/a gate row names the missing hash tool" "were not hashed in the before table" "$outn"
case "$outn" in *"no gate configuration section"*) echo "FAIL an n/a gate row reports a missing section"; fail=1 ;; *) echo "ok   an n/a gate row is not reported as a missing section" ;; esac

# the real script hashes gate files, skips symlinks and secret-named files, and prints no contents
gs="$T/gs"; mkdir -p "$gs/secrets" "$gs/.github/workflows"
printf '{}\n' >"$gs/package.json"; printf 'name: ci\n' >"$gs/.github/workflows/ci.yml"
printf 'MARKER_ENV_7731\n' >"$gs/.env"; printf 'MARKER_KEY_7731\n' >"$gs/deploy.key"; printf 'MARKER_CRED_7731\n' >"$gs/credentials.json"
printf 'MARKER_DIR_7731\n' >"$gs/secrets/tsconfig.json"; printf 'MARKER_SECRET_7731\n' >"$gs/my-secret.toml"; printf 'MARKER_VT_7731\n' >"$gs/vitest.config.secret.ts"
mkdir -p "$gs/.husky" "$gs/.github/actions/x"; printf 'x\n' >"$gs/.husky/pre-commit"; printf 'x\n' >"$gs/.github/actions/x/action.yml"; printf 'x\n' >"$gs/.github/dependabot.yml"
printf 'x\n' >"$gs/playwright.config.ts"; printf 'x\n' >"$gs/knip.json"; printf 'x\n' >"$gs/.oxlintrc.json"; printf 'x\n' >"$gs/.stylelintrc.json"; printf 'x\n' >"$gs/.semgrepignore"
printf 'MARKER_ACT_7731\n' >"$gs/.github/actions/x/secret-action.yml"
ln -s .env "$gs/tsconfig.json"
mkdir -p "$gs/.claude/.harness-base/.github/workflows"; printf '{}\n' >"$gs/.claude/.harness-base/package.json"; printf 'name: ci\n' >"$gs/.claude/.harness-base/.github/workflows/ci.yml"
outs=$(bash "$SCRIPT" "$gs" --static)
contains "package.json is hashed" "| gate config: package.json | " "$outs"
contains "a CI workflow is hashed" "| gate config: .github/workflows/ci.yml | " "$outs"
for g in .husky/pre-commit .github/actions/x/action.yml .github/dependabot.yml playwright.config.ts knip.json .oxlintrc.json .stylelintrc.json .semgrepignore; do contains "gate fingerprint list covers $g" "| gate config: $g | " "$outs"; done
check "ten gate files are listed, no secret-named one" 10 "$(value "gate config files" "$outs")"
case "$outs" in *"gate config: .claude/.harness-base/"*) echo "FAIL a .harness-base copy is listed as a gate configuration file"; fail=1 ;; *) echo "ok   .harness-base copies are not listed" ;; esac
case "$outs" in *MARKER_*|*credentials*|*deploy.key*|*.env*|*my-secret*|*vitest.config.secret*|*secret-action*|*"secrets/"*) echo "FAIL a secret-named file or its content appears in the table"; fail=1 ;; *) echo "ok   secret-named files are never hashed or printed" ;; esac
case "$outs" in *"gate config: tsconfig.json"*) echo "FAIL a symlinked gate file is hashed"; fail=1 ;; *) echo "ok   a symlink is not hashed" ;; esac
h1=$(printf '%s\n' "$outs" | grep -F '| gate config: package.json |')
printf '{ "a": 1 }\n' >"$gs/package.json"
h2=$(bash "$SCRIPT" "$gs" --static | grep -F '| gate config: package.json |')
if [ "$h1" != "$h2" ]; then echo "ok   a content change changes the hash"; else echo "FAIL a content change keeps the hash"; fail=1; fi
h3=$(bash "$SCRIPT" "$gs" --static | grep -F '| gate config: package.json |')
check "an unchanged file keeps its hash" "$h2" "$h3"

# tables with commit hashes and no repository to check them in exit 2, no git tables from a real non-repository still pass
outr=$(cd "$T/nogit" && env -u QB_REPO bash "$SCRIPT" --compare "$T/b.md" "$T/same.md" 2>&1); check "commit hashes without a repository exit 2" 2 $?
contains "commit hashes without a repository say so" "is not a git repository" "$outr"
(cd "$T/nogit" && env -u QB_REPO bash "$SCRIPT" --compare "$T/ng.md" "$T/ng2.md" >/dev/null 2>&1); check "no git on both sides from a non-repository exits 0" 0 $?

# no OK line is printed on an exit 2 path
outd=$(bash "$SCRIPT" --compare "$T/b.md" "$T/dupafter.md" 2>&1); check "duplicate row exits 2" 2 $?
case "$outd" in *"OK:"*) echo "FAIL duplicate row prints an OK line"; fail=1 ;; *) echo "ok   duplicate row prints no OK line" ;; esac
outd=$(bash "$SCRIPT" --compare "$T/dupbefore.md" "$T/same.md" 2>&1); check "duplicate row before exits 2" 2 $?
case "$outd" in *"OK:"*) echo "FAIL duplicate row before prints an OK line"; fail=1 ;; *) echo "ok   duplicate row before prints no OK line" ;; esac

# a mypy run that fails without error lines is not zero findings
cp -R "$T/py" "$T/py2"; rm -rf "$T/py2/.git"; printf '[tool.mypy]\n' >"$T/py2/pyproject.toml"
(cd "$T/py2" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
mkdir -p "$T/fbin2"; for b in ruff python; do cp "$T/fbin/$b" "$T/fbin2/$b"; done
cat >"$T/fbin2/mypy" <<'SH'
#!/usr/bin/env bash
case "${MYPY_MODE:-}" in
  crash) echo "INTERNAL ERROR" >&2; exit 2 ;;
  errors) echo "a.py:1: error: bad"; exit 1 ;;
  quiet-fail) exit 1 ;;
  out) printf '%s\n' "$MYPY_OUT"; exit 1 ;;
esac
exit 0
SH
chmod +x "$T/fbin2/mypy"
PYPATH2="$T/fbin2:/usr/bin:/bin"
outm=$(MYPY_MODE=crash PATH="$PYPATH2" bash "$SCRIPT" "$T/py2" --full); contains "a mypy crash is a failure, not zero" "n/a (failed: mypy failed, exit 2)" "$(value 'type errors' "$outm")"
outm=$(MYPY_MODE=quiet-fail PATH="$PYPATH2" bash "$SCRIPT" "$T/py2" --full); contains "a non-zero mypy exit without error lines is a failure" "n/a (failed: mypy failed, exit 1)" "$(value 'type errors' "$outm")"
outm=$(MYPY_MODE=errors PATH="$PYPATH2" bash "$SCRIPT" "$T/py2" --full); check "mypy error lines are counted" 1 "$(value 'type errors' "$outm")"
outm=$(PATH="$PYPATH2" bash "$SCRIPT" "$T/py2" --full); check "a clean mypy run is zero" 0 "$(value 'type errors' "$outm")"

# a mypy crash in either table: after exits 1 (no longer measured), before exits 2 (input error)
tbl before 4 "n/a (failed: mypy failed, exit 2)" 80.0% 3 1.5% 2 1 >"$T/mb.md"
TBL_TREE=dirty tbl after 4 "n/a (failed: mypy failed, exit 2)" 80.0% 3 1.5% 2 1 >"$T/ma.md"
bash "$SCRIPT" --compare "$T/b.md" "$T/ma.md" >/dev/null 2>&1; check "a mypy crash in the after table exits 1" 1 $?
bash "$SCRIPT" --compare "$T/mb.md" "$T/same.md" >/dev/null 2>&1; check "a mypy crash in the before table exits 2" 2 $?

# the compare doc states the real crash exit codes
qbm="$(cd "$(dirname "$SCRIPT")" && pwd)/quality-baseline.md"
if grep -q 'exits 1 when it is in the after table and 2 when it is in the before table' "$qbm"; then echo "ok   quality-baseline.md states the mypy crash exit codes"; else echo "FAIL quality-baseline.md lacks the mypy crash exit codes"; fail=1; fi

# the quality pass defers to comments.md and keeps the compare gate
qp="$(cd "$(dirname "$SCRIPT")" && pwd)/quality-pass.md"
if grep -q 'no suppression, exclusion or threshold change is added' "$qp"; then echo "FAIL quality-pass.md still forbids every suppression"; fail=1; else echo "ok   quality-pass.md has no absolute suppression ban"; fi
if grep -q 'comments.md. allows, and .--compare. must still pass' "$qp"; then echo "ok   quality-pass.md defers to comments.md and compare"; else echo "FAIL quality-pass.md lacks the comments.md and compare wording"; fail=1; fi

excl_delta ruff.toml 'per-file-ignores = {}' 0

# count items, not lines; an empty inline array is 0, one item 1, two items 2
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [] } } };' 0
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: ["a"] } } };' 1
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: ["a","b"] } } };' 2
excl_delta eslint.config.mjs 'export default [globalIgnores([])];' 0
excl_delta eslint.config.mjs 'export default [globalIgnores(["a"])];' 1
excl_delta eslint.config.mjs 'export default [globalIgnores(["a","b"])];' 2
excl_delta ruff.toml 'extend-exclude = []' 0
excl_delta ruff.toml 'extend-exclude = ["a"]' 1
excl_delta ruff.toml 'extend-exclude = ["a","b"]' 2
excl_delta .eslintrc.yml 'ignorePatterns: []' 0
excl_delta .eslintrc.yml 'ignorePatterns: ["a"]' 1
excl_delta .eslintrc.yml 'ignorePatterns: ["a","b"]' 2
excl_delta .eslintrc.json '{ "ignorePatterns": [] }' 0
excl_delta .eslintrc.json '{ "ignorePatterns": ["a"] }' 1
excl_delta .eslintrc.json '{ "ignorePatterns": ["a","b"] }' 2
excl_delta pyproject.toml '[tool.coverage.run]
omit = []' 0
excl_delta pyproject.toml '[tool.coverage.run]
omit = ["a"]' 1
excl_delta pyproject.toml '[tool.coverage.run]
omit = ["a","b"]' 2
excl_delta pyproject.toml '[tool.coverage.run]
omit = [
  "a",
  "b",
]' 2
excl_delta pyproject.toml '[tool.coverage.run]
omit = [
]' 0
excl_delta setup.cfg '[coverage:run]
omit = a/*, b/*' 2
excl_pair "empty inline exclude gets its first entry" vitest.config.ts 'export default { test: { coverage: { exclude: [] } } };' 'export default { test: { coverage: { exclude: ["a"] } } };' 0 1
excl_pair "empty ruff list gets its first entry" ruff.toml 'extend-exclude = []' 'extend-exclude = ["a"]' 0 1

# an added exclusion always raises the count; arrays count one per top-level element, whatever it is
excl_pair "a spread gets a string added" vitest.config.ts 'export default { test: { coverage: { exclude: [...configDefaults.coverage.exclude] } } };' 'export default { test: { coverage: { exclude: [...configDefaults.coverage.exclude, "a"] } } };' 1 2
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [A] } } };' 1
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [A, B] } } };' 2
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: ["a", B, C] } } };' 3
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [/a/, /b/] } } };' 2
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [/a,b/, "c,d", f(1, 2), [3, 4]] } } };' 4
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [/[/]x/, "a"] } } };' 2
excl_pair "identifiers across lines" vitest.config.ts 'export default { test: { coverage: { exclude: [
  A,
  B,
] } } };' 'export default { test: { coverage: { exclude: [
  A,
  B,
  C,
] } } };' 2 3
excl_delta vitest.config.ts 'export default { test: { coverage: { exclude: [
  /a/,
  /b/,
] } } };' 2
excl_delta .eslintrc.yml 'ignore:
  - path: a
    reason: x
  - path: b
    reason: y' 2
excl_delta .eslintrc.yml 'exclude:
  paths:
    - a
    - b' 2
excl_delta pyproject.toml '[tool.mypy]
ignore_errors = false' 0
excl_delta pyproject.toml '[tool.ruff.per-file-ignores]
"tests/*" = ["S101", "S102"]' 2
excl_delta setup.cfg '[flake8]
ignore = E1, E2
    E3
      not-an-item: x' 3

# --- seeded files: the plugin's own files, listed in the manifest with a matching hash, are not project code
sh256() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1; else sha256sum "$1" | cut -d' ' -f1; fi; }
sg_new() { # sg_new <name>: a project with one source file, committed
  SP="$T/$1"; rm -rf "$SP"; mkdir -p "$SP/src" "$SP/scripts" "$SP/.claude"
  printf 'def a():\n    return 1\n' >"$SP/src/a.py"
  (cd "$SP" && git init -q && git add -A && git -c user.email=t@t -c user.name=t commit -qm init)
}
REALPE="$(dirname "$SCRIPT")/../../scaffold/shared/template-py/scripts/py-env.py"
sg_seed() { # sg_seed <yes|no|fake>: yes = the plugin's own py-env.py, recorded; no = a file with a suppression, not recorded; fake = that file, recorded with its own hash
  if [ "$1" = yes ]; then cp "$REALPE" "$SP/scripts/py-env.py"; else printf 'import os  # noqa\nx = 1\ny = 2\nz = 3\n' >"$SP/scripts/py-env.py"; fi
  if [ "$1" != no ]; then
    printf '{\n  "files": {\n    "scripts/py-env.py": { "origin_hash": "%s", "path": "scripts/py-env.py" }\n  }\n}\n' "$(sh256 "$SP/scripts/py-env.py")" >"$SP/.claude/harness.json"
    printf 'scripts/py-env.py\n' >"$SP/.claude/seeded-paths.txt"
  fi
}
sg_row() { bash "$SCRIPT" "$SP" --static | awk -F'|' -v k="$1" '{ m=$2; gsub(/^ +| +$/, "", m); if (m == k) { v=$3; gsub(/^ +| +$/, "", v); print v } }'; }

sg_new sgL; cp "$REALPE" "$SP/scripts/py-env.py"; PL=$(( $(sg_row 'source LOC') - 2 ))
sg_new sg0
check "seeded control: source LOC of a project with no seeded file" 2 "$(sg_row 'source LOC')"
sg_new sg1; sg_seed yes
check "seeded file is not counted in source LOC" 2 "$(sg_row 'source LOC')"
check "seeded file suppression is not counted" 0 "$(sg_row 'suppression lines matching (code files)')"
sg_new sg2; sg_seed no
check "a file under scripts/ that is not on the list is counted" 6 "$(sg_row 'source LOC')"
check "an unlisted file's suppression is counted" 1 "$(sg_row 'suppression lines matching (code files)')"
sg_new sg3; sg_seed yes; printf 'w = 4\n' >>"$SP/scripts/py-env.py"
check "an edited seeded file stops being exempt" $((PL + 3)) "$(sg_row 'source LOC')"
sg_new sg4; sg_seed yes; printf 'import os  # noqa\n' >>"$SP/src/a.py"
check "a project file next to a seeded one is still counted" 3 "$(sg_row 'source LOC')"
check "a worse project file raises the suppression count" 1 "$(sg_row 'suppression lines matching (code files)')"
sg_new sg5; sg_seed yes; printf 'scripts/py-env.py\n' >"$SP/.claude/seeded-paths.txt"; printf 'not a manifest\n' >"$SP/.claude/harness.json"
bash "$SCRIPT" "$SP" --static >/dev/null 2>&1; check "an unreadable manifest exits 2" 2 $?
sg_new sg6; sg_seed yes; mkdir -p "$SP/.claude/.harness-base/scripts"; cp "$SP/scripts/py-env.py" "$SP/.claude/.harness-base/scripts/py-env.py"
check "the mirror copy of a seeded file is not counted" 2 "$(sg_row 'source LOC')"
printf 'q = 5\n' >>"$SP/.claude/.harness-base/scripts/py-env.py"
check "an edited mirror copy is counted" $((PL + 3)) "$(sg_row 'source LOC')"

# an older manifest is pretty-printed (Protostar 6.0.3, one field per line); the refresh --baseline run reads it before anything rewrites it
sg_pretty() { printf '{\n  "templatecentral_version": "6.0.3",\n  "seeded_files": {\n    "scripts/py-env.py": {\n      "origin_hash": "%s",\n      "path": "scripts/py-env.py"\n    }\n  }\n}\n' "$(sh256 "$SP/scripts/py-env.py")" >"$SP/.claude/harness.json"; }
sg_new sgp; sg_seed yes; sg_pretty
check "pretty-printed manifest: the seeded file is not counted" 2 "$(sg_row 'source LOC')"
sg_new sgc; sg_seed yes; sg_pretty; sed -i.bak 's/$/\r/' "$SP/.claude/harness.json"; rm -f "$SP/.claude/harness.json.bak"
check "CRLF pretty-printed manifest: the seeded file is not counted" 2 "$(sg_row 'source LOC')"
# key order inside an entry does not matter, and another key may sit between the two
sg_new sgr; sg_seed yes
printf '{\n  "seeded_files": {\n    "scripts/py-env.py": {\n      "path": "scripts/py-env.py",\n      "note": "x",\n      "origin_hash": "%s"\n    }\n  }\n}\n' "$(sh256 "$SP/scripts/py-env.py")" >"$SP/.claude/harness.json"
check "path-first manifest with an extra key: the seeded file is not counted" 2 "$(sg_row 'source LOC')"
# a hash and a path in two different objects are never paired
sg_new sgx; sg_seed yes
printf '{ "seeded_files": { "a": { "origin_hash": "%s" }, "b": { "path": "scripts/py-env.py" } } }\n' "$(sh256 "$SP/scripts/py-env.py")" >"$SP/.claude/harness.json"
bash "$SCRIPT" "$SP" --static >/dev/null 2>&1; check "a hash and a path split across objects give no entry" 2 $?
for bad in '' '{}' '{\n  "seeded_files": {}\n}\n' '{\n  "seeded_files": {\n    "scripts/py-env.py": {\n      "origin_hash": "ab",\n'; do
  sg_new sgb; sg_seed yes; printf '%b' "$bad" >"$SP/.claude/harness.json"
  err=$(bash "$SCRIPT" "$SP" --static 2>&1 >/dev/null); check "an empty or broken manifest exits 2: [$bad]" 2 $?
  case "$err" in *"lists no seeded file"*) echo "ok   the reason is named" ;; *) echo "FAIL reason not named: $err"; fail=1 ;; esac
done

# --- only paths the plugin ships are exempt, whatever the project's manifest says
sg_new sg7; sg_seed yes
printf 'import os  # noqa\nm = 1\nn = 2\nk = 3\nj = 4\n' >"$SP/scripts/mine.py"
printf '{\n  "files": {\n    "scripts/py-env.py": { "origin_hash": "%s", "path": "scripts/py-env.py" },\n    "scripts/mine.py": { "origin_hash": "%s", "path": "scripts/mine.py" }\n  }\n}\n' "$(sh256 "$SP/scripts/py-env.py")" "$(sh256 "$SP/scripts/mine.py")" >"$SP/.claude/harness.json"
printf 'scripts/py-env.py\nscripts/mine.py\n' >"$SP/.claude/seeded-paths.txt"
check "a project path added to its own manifest is still counted" 7 "$(sg_row 'source LOC')"
check "its suppression is still counted" 1 "$(sg_row 'suppression lines matching (code files)')"
PLUG="$T/plug"; rm -rf "$PLUG"; mkdir -p "$PLUG/skills/migrate/general" "$PLUG/skills/scaffold/shared/template/scripts"
cp "$SCRIPT" "$PLUG/skills/migrate/general/quality-baseline.sh"
bash "$PLUG/skills/migrate/general/quality-baseline.sh" "$SP" --static >/dev/null 2>&1; check "a plugin without seeded-files.sh exits 2" 2 $?
cp "$(dirname "$SCRIPT")/../../scaffold/shared/template/scripts/seeded-files.sh" "$PLUG/skills/scaffold/shared/template/scripts/seeded-files.sh"
bash "$PLUG/skills/migrate/general/quality-baseline.sh" "$SP" --static >/dev/null 2>&1; check "a plugin without template.manifest exits 2" 2 $?
: >"$PLUG/skills/scaffold/shared/template.manifest"
bash "$PLUG/skills/migrate/general/quality-baseline.sh" "$SP" --static >/dev/null 2>&1; check "a plugin with an empty template.manifest exits 2" 2 $?
sg_new sg8; sg_seed yes; mkdir -p "$SP/.claude/.harness-base/scripts"; chmod 000 "$SP/.claude/.harness-base/scripts"
bash "$SCRIPT" "$SP" --static >/dev/null 2>&1; check "a find error under .harness-base exits 2" 2 $?
chmod 755 "$SP/.claude/.harness-base/scripts"

# --- code an agent writes to a shipped path is never exempt, even with its own hash recorded
sg_new sg9; sg_seed fake
check "a shipped path holding project code with its own recorded hash is counted" 6 "$(sg_row 'source LOC')"
check "its suppression is counted" 1 "$(sg_row 'suppression lines matching (code files)')"
sg_new sg10; sg_seed yes
check "control: the plugin's own file with its recorded hash is exempt" 2 "$(sg_row 'source LOC')"
sg_new sg11; sg_seed fake; mkdir -p "$SP/.claude/.harness-base/scripts"; cp "$SP/scripts/py-env.py" "$SP/.claude/.harness-base/scripts/py-env.py"
check "a mirror copy of agent code is counted too" 10 "$(sg_row 'source LOC')"
PLUG2="$T/plug2"; rm -rf "$PLUG2"; mkdir -p "$PLUG2/skills/migrate/general" "$PLUG2/skills/scaffold/shared/template/scripts"
cp "$SCRIPT" "$PLUG2/skills/migrate/general/quality-baseline.sh"
cp "$(dirname "$SCRIPT")/../../scaffold/shared/template/scripts/seeded-files.sh" "$PLUG2/skills/scaffold/shared/template/scripts/seeded-files.sh"
printf 'template-py/scripts/py-env.py 644 - -\n' >"$PLUG2/skills/scaffold/shared/template.manifest"
sg_new sg12; sg_seed yes
bash "$PLUG2/skills/migrate/general/quality-baseline.sh" "$SP" --static >/dev/null 2>&1; check "a shipped file the plugin cannot read exits 2" 2 $?
printf 'template-py/scripts/py-env.py 644 __TC_X__ -\n' >"$PLUG2/skills/scaffold/shared/template.manifest"
cp "$REALPE" "$PLUG2/skills/scaffold/shared/template-py/scripts/py-env.py"
check "an entry whose shipped file has placeholders exempts nothing" $((PL + 2)) "$(bash "$PLUG2/skills/migrate/general/quality-baseline.sh" "$SP" --static | awk -F'|' '{ m=$2; gsub(/^ +| +$/, "", m); if (m == "source LOC") { v=$3; gsub(/^ +| +$/, "", v); print v } }')"

# --- tsc and mypy lines
tsrow() { value 'type errors' "$(TSC_OUT="$1" PATH="$T/bin2:/usr/bin:/bin" bash "$SCRIPT" "$SP" --full)"; }
sg_new sgt; sg_seed yes; printf '{}\n' >"$SP/package.json"; printf '{}\n' >"$SP/tsconfig.json"; mkdir -p "$SP/node_modules"
check "a positionless tsc error is counted" 1 "$(tsrow "error TS2688: Cannot find type definition file for 'node'.")"
check "a tsc error with no project path is counted next to a seeded one" 1 "$(tsrow "$(printf "scripts/py-env.py(3,5): error TS2322: x\nerror TS5083: Cannot read file 'tsconfig.json'.")")"
check "control: a tsc error in a seeded file is not counted" 0 "$(tsrow 'scripts/py-env.py(3,5): error TS2322: Type is wrong.')"
check "a tsc error in a project file is counted" 1 "$(tsrow 'src/a.ts(1,1): error TS2322: Type is wrong.')"
check "a project file named like a seeded path plus a position is still counted" 1 "$(tsrow 'scripts/py-env.py(3,5): error TS2322: x.ts(1,1): error TS1: spoof')"
sg_new sgm; sg_seed yes; printf '[tool.mypy]\n' >"$SP/pyproject.toml"
mrow() { value 'type errors' "$(MYPY_MODE=out MYPY_OUT="$1" PATH="$PYPATH2" bash "$SCRIPT" "$SP" --full)"; }
check "a mypy error with no line number is counted" 1 "$(mrow 'src/b.py: error: Source file found twice')"
check "control: a mypy error in a seeded file is not counted" 0 "$(mrow 'scripts/py-env.py:3: error: y')"
check "a mypy error in a seeded file with a column is not counted" 0 "$(mrow 'scripts/py-env.py:3:5: error: y')"
check "a mypy error in a project file with a column is counted" 1 "$(mrow 'src/a.py:3:5: error: y')"
check "a mypy line with a second error after a seeded path is counted" 1 "$(mrow 'scripts/py-env.py:3: error: a.py:4: error: spoof')"
check "a mypy line with no path is counted" 1 "$(mrow ': error: weird')"

# --- the readers and the file list, run from the script's own functions
eval "$(sed -n '/^jval() {/,/^}$/p' "$SCRIPT")"
NL='
'
jx() { jval "$@"; }
num() { awk '{ printf "%.2f", $1 }'; }
JD="$T/jv"; rm -rf "$JD"; mkdir -p "$JD"; printf 'scripts/py-env.py\n' >"$JD/ex.txt"
printf '[{"filePath":"/proj/scripts/py-env.py","messages":[{},{}]},{"filePath":"/proj/src/a.ts","messages":[{}]}]' >"$JD/eslint.json"
printf '[{"filePath":"/proj/src/a.ts","messages":[{"ruleId":"sonarjs/cognitive-complexity"},{"ruleId":"x"}]}]' >"$JD/eslint-cx.json"
printf '[{"filename":"/proj/scripts/py-env.py"},{"filename":"/proj/src/a.py"}]' >"$JD/list.json"
cob() { # cob <source-lines> <class-file>: a Cobertura file with the given class plus two fully covered ones
  printf '<coverage line-rate="0.5"><sources>%s</sources><packages><package><classes>
<class name="x" filename="%s"><lines><line number="1" hits="0"/><line number="2" hits="0"/></lines></class>
<class name="ok" filename="ok.py"><lines><line number="1" hits="1"/><line number="2" hits="1"/></lines></class>
<class name="other" filename="other.py"><lines><line number="1" hits="1"/><line number="2" hits="1"/></lines></class>
</classes></package></packages></coverage>' "$1" "$2"
}
cob '<source>/proj/app</source>' scripts/py-env.py >"$JD/cov-other-src.xml"
cob '<source>/proj</source>' scripts/py-env.py >"$JD/cov-root-src.xml"
cob '' scripts/py-env.py >"$JD/cov-no-src.xml"
cob '<source>/proj/app</source><source>/proj</source>' scripts/py-env.py >"$JD/cov-two-src.xml"
for engine in python3 node; do
  have() { if [ "$1" = python3 ] && [ "$engine" = node ]; then return 1; fi; command -v "$1" >/dev/null 2>&1; }
  if ! have "$engine"; then echo "skip $engine readers: not installed"; continue; fi
  check "$engine eslint control: nothing exempt counts all messages" 3 "$(jx eslint "$JD/eslint.json")"
  check "$engine eslint leaves the exempt file out" 1 "$(jx eslint "$JD/eslint.json" "$JD/ex.txt" /proj)"
  check "$engine eslint keeps a file outside the root" 3 "$(jx eslint "$JD/eslint.json" "$JD/ex.txt" /elsewhere)"
  check "$engine eslint control: the complexity message counts" 2 "$(jx eslint "$JD/eslint-cx.json")"
  check "$engine eslint-nocx leaves the complexity rule to the complexity row" 1 "$(jx eslint-nocx "$JD/eslint-cx.json")"
  check "$engine list control: nothing exempt counts all entries" 2 "$(jx list "$JD/list.json")"
  check "$engine list leaves the exempt file out" 1 "$(jx list "$JD/list.json" "$JD/ex.txt" /proj)"
  check "$engine cobertura control: nothing exempt" 66.67 "$(jx cobertura "$JD/cov-root-src.xml" | num)"
  check "$engine cobertura drops the exempt class under the root source" 100.00 "$(jx cobertura "$JD/cov-root-src.xml" "$JD/ex.txt" /proj | num)"
  check "$engine cobertura drops the exempt class with no source" 100.00 "$(jx cobertura "$JD/cov-no-src.xml" "$JD/ex.txt" /proj | num)"
  check "$engine cobertura keeps a class whose joined path differs from the exempt one" 66.67 "$(jx cobertura "$JD/cov-other-src.xml" "$JD/ex.txt" /proj | num)"
  check "$engine cobertura with two sources drops the class that the root source matches" 100.00 "$(jx cobertura "$JD/cov-two-src.xml" "$JD/ex.txt" /proj | num)"
done
unset -f have
printf '%s\0%s\0' 'scripts/a.py
scripts/b.py' scripts/a.py >"$JD/files.raw"
{
  printf 'NL=%s\n' "'$NL'"
  sed -n '/^list_files() {/,/^}$/p' "$SCRIPT"
  printf 'S="%s"\n' "$JD"
  cat <<'LFBODY'
EXEMPT_NL="${NL}scripts/a.py${NL}scripts/b.py${NL}"
list_files
LFBODY
} >"$JD/lf.sh"
check "a file name with a newline is never exempt" 1 "$(bash "$JD/lf.sh" | tr -cd '\0' | wc -c | tr -d ' ')"

exit $fail
