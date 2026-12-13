#!/usr/bin/env bash
# Tests for the seeded gate scripts/check-exclude-reasons.sh and the migrate audit that runs it. Fixtures are built here, one folder each.
# Usage: bash scripts/seeded-exclude-reasons.test.sh        Needs bash, sh, awk, find.
set -uo pipefail
export LC_ALL=C
root=$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd) || exit 2
GATE=$root/skills/scaffold/shared/template/scripts/check-exclude-reasons.sh
WORK=$(mktemp -d "${TMPDIR:-/tmp}/exclreasons.XXXXXX") || exit 2
trap 'rm -rf "$WORK"' EXIT
pass=0 failed=0 n=0 OUT='' RC=0
# run <name> <file> <content>...: a fresh project with the given files (name then content pairs), then the gate.
proj() { n=$((n + 1)); D=$WORK/p$n; mkdir -p "$D/src"; while [ "$#" -ge 2 ]; do mkdir -p "$D/$(dirname "$1")"; printf '%b' "$2" > "$D/$1"; shift 2; done; }
run() { OUT=$(sh "$GATE" "$D" 2>&1); RC=$?; }
expect() { # expect <label> <rc> [text the output must hold]
  if [ "$RC" -eq "$2" ] && { [ -z "${3:-}" ] || printf '%s' "$OUT" | grep -qF -- "$3"; }; then pass=$((pass + 1)); echo "ok - $1"; else failed=$((failed + 1)); echo "not ok - $1 (rc $RC)"; printf '%s\n' "$OUT" | head -n 5 | sed 's/^/    /'; fi
}
VT_BAD="export default { test: { coverage: {\n  exclude: [\n    'src/gen/**',\n  ] } } }\n"
VT_OK="export default { test: { coverage: {\n  exclude: [\n    // reason: generated client, not hand written\n    'src/gen/**',\n  ] } } }\n"

proj vitest.config.ts "$VT_BAD"; run; expect "js exclude without reason fails" 1 'vitest.config.ts:3'
proj vitest.config.ts "$VT_OK"; run; expect "js exclude with reason above passes" 0 OK
proj vitest.config.ts "export default { exclude: ['src/gen/**'] } // reason: generated\n"; run; expect "reason on the same line passes" 0
proj vitest.config.ts "export default { test: { coverage: {\n  // reason: generated code\n  exclude: ['src/a/**', 'src/b/**'],\n} } }\n"; run; expect "reason above the key covers the list" 0
proj vitest.config.ts "export default { test: { coverage: {\n  exclude: [\n    // reason:\n    'src/gen/**',\n  ] } } }\n"; run; expect "empty reason text fails" 1
proj vitest.config.ts "export default { exclude: [\n    '**/*.d.ts',\n    '**/*.{test,spec}.{ts,tsx}',\n    'node_modules/**',\n] }\n"; run; expect "framework defaults need no reason" 0
proj vitest.config.ts "export default { exclude: [\n    // reason: this is everything\n    'src/**',\n] }\n"; run; expect "a whole source root fails whatever the reason" 1 'whole source root'
proj vitest.config.ts "export default { exclude: [\n    // reason: all typescript\n    '**/*.ts',\n] }\n"; run; expect "a whole file type fails whatever the reason" 1 'whole source root'
proj pyproject.toml '[tool.coverage.run]\nomit = [\n  "a/*",\n]\n'; run; expect "toml omit without reason fails" 1 'pyproject.toml:3'
proj pyproject.toml '[tool.coverage.run]\nomit = [\n  # reason: vendored code\n  "a/*",\n]\n'; run; expect "toml omit with reason passes" 0
proj pyproject.toml '[tool.coverage.report]\nexclude_also = ["raise NotImplementedError"]\n'; run; expect "toml one-line list without reason fails" 1
proj .coveragerc '[run]\nomit =\n  a/*\n  b/*\n'; run; expect "ini omit without reason fails" 1 '.coveragerc:3'
proj .coveragerc '[run]\n# reason: vendored code\nomit =\n  a/*\n  b/*\n'; run; expect "ini reason above the key passes" 0
proj sonar-project.properties 'sonar.exclusions=gen/**,\\\n  vendor/**\n'; run; expect "sonar exclusions without reason fail" 1 'sonar-project.properties:1'
proj sonar-project.properties '# reason: generated and vendored code\nsonar.exclusions=gen/**,\\\n  vendor/**\n'; run; expect "sonar reason above the key passes" 0
proj .jscpd.json '{"ignore": ["src/gen/**"]}\n'; run; expect "jscpd ignore cannot carry a reason and fails" 1
proj src/a.ts '// eslint-disable-next-line no-console\nconsole.log(1)\n'; run; expect "eslint-disable without reason fails" 1 'src/a.ts:1'
proj src/a.ts '// eslint-disable-next-line no-console -- reason: cli output\nconsole.log(1)\n'; run; expect "eslint-disable with reason passes" 0
proj src/a.ts '// reason: the type is unknown here\n// @ts-expect-error\nx()\n'; run; expect "ts directive with reason above passes" 0
proj src/a.ts '/* istanbul ignore next */\nx()\n'; run; expect "istanbul ignore without reason fails" 1
proj src/a.py 'x = 1  # pragma: no cover\n'; run; expect "pragma no cover without reason fails" 1
proj src/a.py 'x = f()  # noqa: E501\n'; run; expect "noqa without reason fails" 1
proj src/a.py 'x = f()  # type: ignore  # reason: stubs are missing\n'; run; expect "type ignore with reason passes" 0
proj src/a.ts 'const m = "// eslint-disable in a string"\nconst r = /^@ts-ignore/\n'; run; expect "marker text outside a comment is not an exclusion" 0
proj src/a.ts '/* eslint-enable */\n// c8 ignore stop\n'; run; expect "closing markers need no reason" 0
proj src/a.ts 'export const a = 1\n'; run; expect "a clean project passes" 0
D=$WORK/empty; mkdir -p "$D"; run; expect "an empty project has nothing to check" 0 'nothing to check'
D=$WORK/nodir; OUT=$(sh "$GATE" "$D" 2>&1); RC=$?; expect "a missing folder exits 2" 2
D=$WORK/readme-only; mkdir -p "$D"; printf 'hi\n' > "$D/readme.txt"; ERR=$(sh "$GATE" "$D" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 0 ] && ! printf '%s' "$ERR" | grep -q 'awk:'; then pass=$((pass + 1)); echo "ok - a project with no candidate file prints no awk error"; else failed=$((failed + 1)); echo "not ok - empty candidate list: rc=$RC stderr=[$ERR]"; fi

# The migrate audit runs the same gate and lists every entry.
proj vitest.config.ts "export default { exclude: [\n  '**/*.d.ts',\n  // reason: generated\n  'src/gen/**',\n  'src/bad/**',\n] }\n"
OUT=$(bash "$root/skills/migrate/general/defect-report.sh" "$D" 2>&1); RC=$?
if printf '%s' "$OUT" | grep -q 'vitest.config.ts:5 exclude entry "src/bad/\*\*" has no reason' && printf '%s' "$OUT" | grep -q 'vitest.config.ts:4 has reason src/gen' && printf '%s' "$OUT" | grep -q 'vitest.config.ts:2 framework default'; then pass=$((pass + 1)); echo "ok - audit lists the finding, the reason and the default"; else failed=$((failed + 1)); echo "not ok - audit lines"; printf '%s\n' "$OUT" | head -n 8; fi

echo "seeded-exclude-reasons.test: $pass passed, $failed failed"
[ "$failed" -eq 0 ]
