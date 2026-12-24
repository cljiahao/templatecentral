#!/usr/bin/env bash
# scripts/seeded-comments.test.sh — tests for the seeded scripts/check-comments.sh (and its node and python readers).
# Usage: bash scripts/seeded-comments.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SHARED="$REPO_ROOT/skills/scaffold/shared"
GATE="$SHARED/template/scripts/check-comments.sh"
FIX="$REPO_ROOT/tests/fixtures/seeded-comments"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-comments.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-comments.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/sc.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT


# The Python reader lives under template/ since it ships on every stack; the template-py/ fallback lets this suite also run against the older layout.
PYREADER="$SHARED/template/scripts/check-comments.py"
# The gate reads its language readers from its own folder: the run copy holds the gate with both per-stack readers beside it, as a project does.
RUN_GATE="$T/run/scripts/check-comments.sh"
mkdir -p "$T/run/scripts"
cp "$SHARED/template/scripts/check-comments.sh" "$SHARED/template/scripts/lib.sh" "$SHARED/template/scripts/seeded-diff.sh" "$SHARED/template/scripts/check-comments.mjs" "$PYREADER" "$T/run/scripts/"
# The characterisation driver runs every seeded helper of all three folders: one union folder, so each helper and its readers sit together.
CHAR_SRC="$T/char-src"
mkdir -p "$CHAR_SRC"
cp "$SHARED/template/scripts"/* "$SHARED/template-ts/scripts"/* "$SHARED/template-py/scripts"/* "$CHAR_SRC/"
CLEAN_ENV=(env -u CI -u GITHUB_ACTIONS -u GITHUB_EVENT_PATH -u TF_BUILD -u BUILD_BUILDID -u BASE_REF -u GITHUB_BASE_REF -u SYSTEM_PULLREQUEST_TARGETBRANCH -u SYSTEM_PULLREQUEST_TARGETBRANCHNAME -u NODE_PATH)

# gate <dir> [args...] — runs the gate with no CI markers over a folder in --all mode; sets OUT and EC.
gate_all() {
  local d=$1
  shift
  OUT=$("${CLEAN_ENV[@]}" bash "$RUN_GATE" --root "$d" "$@" --all . 2>&1)
  EC=$?
}

# one_file <fixture> — copies one fixture into its own folder and judges it.
one_file() {
  local d
  d=$(mktemp -d "$T/one.XXXXXX")
  cp "$FIX/$1" "$d/"
  gate_all "$d" --full
}

# expect_rule <fixture> <rule> <line> — the bad fixture yields exactly that one finding.
expect_rule() {
  one_file "$1"
  local base=${1##*/}
  check 1 "$EC" "$1: exits 1"
  check 1 "$(printf '%s\n' "$OUT" | grep -c ': comments/')" "$1: one finding ($OUT)"
  has "$base:$3: comments/$2:" "$OUT" "$1: names file, line and rule"
  has "Fix:" "$OUT" "$1: names the fix"
}

expect_clean() {
  one_file "$1"
  check 0 "$EC" "$1: clean control exits 0 ($OUT)"
  has "check-comments: ok" "$OUT" "$1: ok line"
}

for lang in ts py; do
  ext=$lang
  expect_rule "$lang/trailing.bad.$ext" trailing 1
  expect_clean "$lang/trailing.ok.$ext"
  expect_rule "$lang/body.bad.$ext" placement 2
  expect_clean "$lang/body.ok.$ext"
  expect_rule "$lang/length.bad.$ext" length 1
  expect_clean "$lang/length.ok.$ext"
  expect_rule "$lang/aside.bad.$ext" aside 1
  expect_clean "$lang/aside.ok.$ext"
  expect_rule "$lang/bracketed.bad.$ext" bracketed 1
  expect_clean "$lang/bracketed.ok.$ext"
  expect_clean "$lang/strings.ok.$ext"
  expect_clean "$lang/directives.ok.$ext"
done
expect_clean ts/jsx.ok.tsx
expect_rule ts/jsx.bad.tsx trailing 2
expect_clean ts/config.ok.ts
expect_rule ts/list.bad.ts placement 3
expect_clean ts/list.ok.ts
expect_rule ts/arrow.bad.ts placement 2
expect_rule ts/nested.bad.ts placement 3
expect_clean ts/jsdoc.ok.ts
expect_rule ts/jsdoc.bad.ts length 1
expect_clean ts/coderef.ok.ts
expect_clean py/config.ok.py
expect_rule py/list.bad.py placement 3
expect_clean py/list.ok.py
expect_clean py/stub.ok.pyi
expect_rule py/stub.bad.pyi trailing 1
expect_rule py/nested.bad.py placement 3
expect_clean py/docstring.ok.py
expect_rule py/docstring.bad.py length 2
expect_clean py/coderef.ok.py

# inline <file> <content> — writes a one-file project (content goes through printf %b) and judges it; sets OUT and EC.
inline() {
  local d
  d=$(mktemp -d "$T/inl.XXXXXX")
  printf '%b' "$2" > "$d/$1"
  gate_all "$d" --full
}
# inline_rule <file> <rule> <line> <content> — exactly one finding of that rule at that line.
inline_rule() {
  inline "$1" "$4"
  check 1 "$EC" "$1 [$2]: exits 1 ($OUT)"
  check 1 "$(printf '%s\n' "$OUT" | grep -c ': comments/')" "$1 [$2]: one finding ($OUT)"
  has "$1:$3: comments/$2:" "$OUT" "$1 [$2]: names file, line and rule"
}
inline_clean() {
  inline "$1" "$2"
  check 0 "$EC" "$1: clean control exits 0 ($OUT)"
}

# diff_probe <file> <range> <rule> <content> — the reader alone, judging only <range>; sets OUT and EC.
# Inline rows run --full, so only this sees a changed line below an untouched one.
diff_probe() {
  local d
  d=$(mktemp -d "$T/dif.XXXXXX")
  printf '%b' "$4" > "$d/$1"
  if [[ "$1" == *.py ]]; then
    OUT=$(cd "$d" && printf '%s\t%s\n' "$1" "$2" | "${CLEAN_ENV[@]}" python3 -I "$T/run/scripts/check-comments.py" --max 3 --max-line 120 --max-reason 60 2>&1)
  else
    OUT=$(printf '%s\t%s\n' "$1" "$2" | "${CLEAN_ENV[@]}" node "$T/run/scripts/check-comments.mjs" --max 3 --max-line 120 --max-reason 60 --max-tags 10 --root "$d" 2>&1)
  fi
  EC=$?
}
# a changed reason: line below an untouched one is still judged, and the finding names the first line of the chain
diff_probe a.ts 3-3 placement 'export function h() {\n  // reason: old note kept\n  // reason: added new note\n  return 1;\n}\n'
check 1 "$EC" "diff probe a.ts: exits 1 ($OUT)"
has "a.ts:2: comments/placement:" "$OUT" "diff probe a.ts: names the first line of the chain"
diff_probe a.py 3-3 placement 'def h():\n    # reason: old note kept\n    # reason: added new note\n    return 1\n'
check 1 "$EC" "diff probe a.py: exits 1 ($OUT)"
has "comments/placement:" "$OUT" "diff probe a.py: names the placement rule"

# an ambient declare const, let or var is a top-level declaration
inline_clean a.ts '// The ambient version string.\ndeclare const VERSION: string;\n'
inline_clean a.ts '// The ambient counter.\ndeclare let counter: number;\n'
# shared probe rows: the reason: directive is judged as placed prose in both readers
inline_rule a.ts placement 3 'export function f() {\n  const v = 1;\n  // reason: keep the value stable\n  return v;\n}\n'
inline_clean a.ts '// reason: keep the value stable\nexport const v = 1;\n'
inline_rule a.py placement 3 'def f():\n    v = 1\n    # reason: keep the value stable\n    return v\n'
inline_clean a.py '# reason: keep the value stable\nA = 1\n'
inline_rule a.ts placement 2 'const a = 1;\n// not a declaration target\nb();\n'
inline_rule a.ts placement 2 'const a = 1;\n// not a declaration target\nletters.push(x);\n'
inline_rule a.ts placement 2 'const a = 1;\n// not a declaration target\nvariants();\n'
inline_rule a.ts placement 2 'const a = 1;\n// not a declaration target\nconstants.init();\n'
inline_rule a.ts placement 2 'const a = 1;\n// not a declaration target\nvarName = 1;\n'
inline_clean a.ts '// reason: the unexported limit\nconst MAX = 10;\n'
inline_clean a.ts '// reason: the mutable counter\nlet count = 0;\nexport const c = count;\n'
# directive lookalikes are prose and stay judged
inline_rule a.ts aside 1 '// This explains the thing @ts-ignore (aside here)\nexport const a = 1;\n'
inline_rule a.ts aside 1 '// pragma is the thing (aside)\nexport const a = 1;\n'
inline_rule a.py directive 1 'x = 1  # noqa: this is an essay\n'
rlong=$(printf 'ab%02d ' $(seq 1 16))
rlong=${rlong% }
rok=$(printf 'ab%02d ' $(seq 1 12))
rok=${rok% }
inline_clean a.ts "// @ts-ignore $rok\nexport const a: number = 'x';\n"
inline_clean a.ts '// eslint-disable-next-line no-console -- logs the boot banner\nexport const a = 1;\n'
inline_clean a.py 'import os  # noqa: F401 -- kept for the plugin\n'
inline_clean a.ts 'export const a = 1; // eslint-disable-line no-console, no-undef -- logs once at boot\n'

# a suppressing directive carries a reason, in the form the message states
inline_rule a.py directive 1 'x = 1  # noqa\n'
inline_rule a.py directive 1 'x = 1  # noqa: E501\n'
inline_rule a.py directive 1 'x: int = "a"  # type: ignore\n'
inline_rule a.py directive 1 'x: int = "a"  # type: ignore[assignment]\n'
inline_rule a.py directive 1 'x: int = "a"  # pyright: ignore[reportAssignmentType]\n'
inline_rule a.py directive 2 'def f():\n    return 1  # pragma: no cover\n'
inline_rule a.py directive 1 'x = 1  # nosec B101\n'
inline_rule a.py directive 1 'key = "k"  # gitleaks:allow\n'
inline_rule a.ts directive 1 '// @ts-ignore\nexport const a: number = "x";\n'
inline_rule a.ts directive 1 '// @ts-expect-error\nexport const a: number = "x";\n'
inline_rule a.ts directive 1 '// @ts-nocheck\nexport const a = 1;\n'
inline_rule a.ts directive 1 'export const a = 1; // eslint-disable-line no-console\n'
inline_rule a.ts directive 1 '// eslint-disable-next-line\nexport const a = 1;\n'
inline_rule a.ts directive 1 '/* istanbul ignore next */\nexport const h = 1;\n'
inline_rule a.ts directive 1 '// c8 ignore next\nexport const h = 1;\n'
inline_rule a.ts directive 1 "export const k = 'k'; // gitleaks:allow\n"
# NOSONAR is no longer a directive: with or without a reason it is judged as an ordinary comment
inline_rule a.ts trailing 1 'export const a = 1; // NOSONAR\n'
inline_rule a.ts trailing 1 'export const a = 1; // NOSONAR -- reviewed by the owner\n'
inline_rule a.py trailing 1 'x = 1  # NOSONAR -- reviewed by the owner\n'
inline_rule a.ts directive 1 '// biome-ignore lint/suspicious/noExplicitAny\nexport const a = 1;\n'
inline_clean a.py 'x: int = "a"  # type: ignore[assignment]  # legacy shape of the data\n'
inline_clean a.py 'x: int = "a"  # pyright: ignore[reportAssignmentType]  # legacy shape of the data\n'
inline_clean a.py 'def f():\n    return 1  # pragma: no cover -- exercised by the e2e run\n'
inline_clean a.ts '// @ts-nocheck legacy file from the vendor\nexport const a = 1;\n'
inline_clean a.ts '/* istanbul ignore next -- guarded by the caller */\nexport const h = 1;\n'
inline_clean a.ts '/* eslint-enable no-console */\n// prettier-ignore\nexport const m = [1, 0, 0, 1];\n'
inline_clean a.py 'x = 1  # fmt: skip\n'

# a Python docstring cannot hide prose behind a section header
inline_clean a.py 'def f(a, b, c, d):\n    """Summary.\n\n    Args:\n        a: one\n        b (int): two\n            wraps here\n        c: three\n        d: four\n    Returns:\n        The sum.\n    """\n    return 1\n'


inline_clean a.py 'x = 1  # noqa: E501 -- TODO fix the long line\n'
inline_clean a.ts '// @ts-ignore stale vendor typings\nexport const a: number = "x";\n'
r79=$rlong
r59=$rok
inline_rule a.py length 2 "def f():\n    return 1  # pragma: no cover -- $r79\n"
inline_clean a.py "def f():\n    return 1  # pragma: no cover -- $r59\n"

# stubs are judged like other Python
inline_rule a.pyi trailing 1 'a: int  # the value\n'
inline_clean a.pyi 'a: int\n'

# JSDoc tag lines are capped
tags10=''
tags11=''
for n in 1 2 3 4 5 6 7 8 9 10; do tags10="$tags10 * @param p$n value\n"; done
tags11="$tags10 * @param p11 value\n"
inline_clean a.ts "/**\n * Summary.\n$tags10 */\nexport function f(p1: number) {\n  return p1;\n}\n"
inline_rule a.ts length 1 "/**\n * Summary.\n$tags11 */\nexport function f(p1: number) {\n  return p1;\n}\n"

# comments before the first token total at most one chain, except a licence header
inline_rule a.ts length 1 '// one\n\n// two\n\n// three\n\n// four\nexport const a = 1;\n'
inline_rule a.py length 1 '# one\n\n# two\n\n# three\n\n# four\nA = 1\n'


inline_rule a.ts placement 2 'export const z = 0;\n// Not a declaration.\nMAX();\n'
inline_rule a.ts placement 3 'export const v = {\n  a: 1,\n  // property\n  b: 2,\n};\n'
inline_rule a.ts placement 3 'export const v = [\n  1,\n  // element\n  2,\n];\n'
inline_rule a.ts placement 3 'export class C {\n  a = 1;\n  // method\n  m() {\n    return 1;\n  }\n}\n'
inline_rule a.ts placement 3 'export class C {\n  a = 1;\n  // field\n  b = 2;\n}\n'
inline_rule a.ts placement 3 'export interface I {\n  a: number;\n  // member\n  b: number;\n}\n'
inline_rule a.ts placement 3 'export type T = {\n  a: number;\n  // member\n  b: number;\n};\n'
inline_rule a.ts placement 3 'export function f() {\n  const v = 1;\n  // inside\n  return v;\n}\n'
inline_rule a.ts trailing 2 'export const z = 0;\nexport const a = 1; // trailing\n'
inline_rule a.ts placement 2 'export const z = 0;\n// Above an import.\nimport { x } from "y";\n'
inline_rule a.ts placement 3 'export const z = 0;\ndeclare function main(): void;\n// Above a call.\nmain();\n'
inline_rule a.tsx trailing 3 'export function F() {\n  return (\n    <div>{/* jsx note */}</div>\n  );\n}\n'
inline_rule a.ts placement 4 'declare function k(...a: number[]): void;\nexport function f() {\n  k(\n    // argument\n    1,\n  );\n}\n'
inline_rule a.ts placement 3 'export function f(\n  a: number,\n  // second\n  b: number,\n) {\n  return a + b;\n}\n'
inline_rule a.ts placement 2 'export const z = 0;\n// Note.\n\nexport const a = 1;\n'
inline_clean a.ts 'export function f() {\n  // eslint-disable-next-line no-console -- needed for CLI output\n  console.log(1);\n}\n'
inline_clean a.ts 'export const v = {\n  // prettier-ignore\n  a:   1,\n};\n'
inline_rule a.ts length 1 '// one\n// two\n// three\n// four\nexport function f() {\n  return 1;\n}\n'
inline_clean a.ts 'export const z = 0;\n// Registers the class.\n@dec\nexport class C {}\n'
inline_clean a.py '# Top block note.\n# Second line.\n"""Module docstring."""\nA = 1\n'
inline_clean a.py 'A = 1\n# Adds one.\ndef f():\n    return 1\n# Adds two.\nasync def g():\n    return 2\n# A class.\nclass C:\n    pass\n# Decorated.\n@dec\ndef h():\n    return 3\n'
inline_clean a.py 'def f():\n    """Adds one."""\n    return 1\n\n\nclass C:\n    """A class."""\n'
inline_rule a.py placement 4 'class C:\n    """A class."""\n    def m(self):\n        """Method docstring."""\n        return 1\n'
inline_rule a.py placement 3 'class C:\n    """A class."""\n    # method note\n    def m(self):\n        return 1\n'
inline_rule a.py placement 2 'A = 1\n# Not a def.\nMAX = 10\n'
inline_rule a.py placement 3 'D = {\n    "a": 1,\n    # entry\n    "b": 2,\n}\n'
inline_rule a.py placement 3 'L = [\n    1,\n    # element\n    2,\n]\n'
inline_rule a.py placement 3 'T = (\n    1,\n    # element\n    2,\n)\n'
inline_rule a.py placement 3 'print(\n    1,\n    # argument\n    2,\n)\n'
inline_rule a.py placement 2 'import sys\n# Above a guard.\nif sys.argv:\n    pass\n'
inline_clean a.py 'MAX = 1  # noqa: E501 -- long URL in a constant\n'
inline_clean a.py 'x: int = "a"  # type: ignore[attr-defined]  # stub lacks the attribute\n'
inline_rule a.py placement 2 'A = 1\n# Above an expression.\nprint(A)\n'

# a comment line is capped
long130=$(printf '%0130d' 0)
inline_rule a.ts length 1 "// $long130\nexport const a = 1;\n"
inline_rule a.py length 1 "# $long130\nA = 1\n"
long120=$(printf '%0120d' 0)
inline_clean a.ts "// $long120\nexport const a = 1;\n"

# placement: one rule for both languages
inline_rule a.ts placement 2 'export const z = 0;\n// above a closing brace\n'
OUT_P31=$OUT
has 'top-level declaration' "$OUT_P31" 'P31: unplaceable position is named'
inline_clean a.ts 'export const z = 0;\n// Above a declaration.\nexport const y = 1;\n'

# BOM and CRLF are read like plain files
inline_clean a.ts '\xef\xbb\xbf// Note.\r\nexport const a = 1;\r\n'
inline_clean a.py '\xef\xbb\xbf# Note.\r\nA = 1\r\n'
inline_rule a.ts trailing 2 '\xef\xbb\xbf// Note.\r\nexport const a = 1; // bad\r\n'
inline_rule a.py trailing 2 '\xef\xbb\xbf# Note.\r\nA = 1  # bad\r\n'

# a parse failure names the interpreter or the typescript version
inline a.py 'def (:\n'
has "comments/parse" "$OUT" "parse failure in py is reported"
has "Python 3." "$OUT" "parse failure names the Python version"

# a comment above a blank line is not directly above its declaration
d=$T/blank
mkdir -p "$d"
printf 'export const z = 0;\n// Note.\n\nexport const a = 1;\n// Second.\nexport const b = 2;\n' > "$d/a.ts"
gate_all "$d" --full
check 1 "$EC" "blank line before the declaration: exits 1"
has "a.ts:2: comments/placement" "$OUT" "blank line before the declaration: line 2 flagged"
lacks "a.ts:5:" "$OUT" "comment directly above the declaration stays clean"


# skipped paths never produce findings
d=$T/skip
mkdir -p "$d/node_modules/x" "$d/src/components/ui" "$d/migrations" "$d/dist" "$d/src"
printf 'export const a = 1; // bad\n' | tee "$d/node_modules/x/index.js" "$d/src/components/ui/button.tsx" "$d/dist/a.js" > /dev/null
printf 'A = 1  # bad\n' > "$d/migrations/001.py"
gate_all "$d"
check 0 "$EC" "skip list: generated and vendored paths ignored ($OUT)"
printf 'export const a = 1; // bad\n' > "$d/src/a.ts"
gate_all "$d"
check 1 "$EC" "skip list control: a normal source path is judged"

# build and dist folders are skipped at the project root only
d=$T/anchor
mkdir -p "$d/src/build" "$d/src/dist"
printf 'export const a = 1; // bad\n' | tee "$d/src/build/x.ts" "$d/src/dist/y.ts" > /dev/null
gate_all "$d" --full
check 1 "$EC" "skip list: nested build and dist folders are judged"
has "src/build/x.ts:1" "$OUT" "skip list: src/build judged"
has "src/dist/y.ts:1" "$OUT" "skip list: src/dist judged"
d=$T/anchor-root
mkdir -p "$d/build" "$d/dist"
printf 'export const a = 1; // bad\n' | tee "$d/build/x.ts" "$d/dist/y.ts" > /dev/null
gate_all "$d"
check 0 "$EC" "skip list control: root build and dist folders are skipped ($OUT)"
check 0 "$(grep -c '/dev/stderr' "$GATE")" "the shell script holds no /dev/stderr write"

# git helpers
GIT=(git -c user.name=t -c user.email=t@t -c commit.gpgsign=false -c core.hooksPath=/dev/null -c init.defaultBranch=main)
# repo <dir> — a project with a symlinked typescript, a bare origin and one base commit; files are added by the caller.
repo() {
  mkdir -p "$1/node_modules"
  printf 'node_modules\n' > "$1/.gitignore"
  mkdir -p "$1/scripts"
  cp "$SHARED/template/scripts/check-comments."* "$1/scripts/"
  # Both readers are copied so each gate case can name its own reader; a stack-specific project is set up by its test.
  cp "$SHARED/template/scripts/seeded-diff.sh" "$1/scripts/"
  cp "$SHARED/template/scripts/lib.sh" "$PYREADER" "$1/scripts/"
  mkdir -p "$1/.claude"
  seed_manifest "$1" "${2:-nextjs}"
}
# seed_manifest <dir> <stack>: the manifest a scaffold writes, for every script now in <dir>/scripts, so each counts as seeded until its bytes change.
seed_manifest() {
  local sf sh_ body=""
  for sf in "$1"/scripts/*; do
    sh_=$(shasum -a 256 "$sf" | cut -d' ' -f1)
    body="$body    \"k$RANDOM\": { \"origin_hash\": \"$sh_\", \"path\": \"scripts/$(basename "$sf")\" },"$'\n'
  done
  printf '{\n  "stack": "%s",\n  "files": {\n%s    "z": { "origin_hash": "0", "path": "scripts/none.sh" }\n  }\n}\n' "$2" "$body" > "$1/.claude/harness.json"
}
commit_all() { (cd "$1" && "${GIT[@]}" add -A && "${GIT[@]}" commit -q -m "$2"); }
# gate_diff <dir> [args...] — runs the seeded copy with no CI markers; sets OUT and EC.
gate_diff() {
  local d=$1
  shift
  # A local branch or HEAD is never a base: the old "main" and "HEAD" arguments become a remote-tracking origin/main set at that revision.
  case "${1:-}" in
    main | HEAD)
      (cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main "$1") || return 1
      set -- origin/main "${@:2}"
      ;;
  esac
  OUT=$(cd "$d" && "${CLEAN_ENV[@]}" bash scripts/check-comments.sh "$@" 2>&1)
  EC=$?
}

# diff scope: old violations are not flagged, new and changed lines are
# First push: no remote base, so the whole tracked content is judged, never nothing; a base that may exist but is not here still exits 2.
fpush() { # fpush <dir> [env assignments...] — runs with the CI markers cleared
  local fd=$1
  shift
  OUT=$(cd "$fd" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BASE_REF "$@" bash scripts/check-comments.sh 2>&1)
  EC=$?
}
d=$T/fp-bad
repo "$d"
mkdir -p "$d/src"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
cp "$FIX/ts/trailing.bad.ts" "$d/src/a.ts"
commit_all "$d" first
fpush "$d"
check 1 "$EC" "first push: content that breaks the rules is refused ($OUT)"
has "first push, no base branch" "$OUT" "first push: the report names the route"
d=$T/fp-ok
repo "$d"
mkdir -p "$d/src"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'export const a = 1;\n' > "$d/src/a.ts"
commit_all "$d" first
fpush "$d"
check 0 "$EC" "first push: clean content passes (control) ($OUT)"
has "ok (" "$OUT" "first push: the clean file was judged"
# Seeded files on a first push: a Python-only project (no typescript package) holds the seeded .mjs helpers and passes; an edited seeded file, a file under another path and a planted violation are judged.
pyonly() { # pyonly <dir>: a fastapi-stack first-push project with no typescript package
  repo "$1" fastapi
  rm -f "$1/scripts/check-comments.mjs"
  mkdir -p "$1/src"
  (cd "$1" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
  printf 'APP = 1\n' > "$1/src/app.py"
}
d=$T/fp-pyonly
pyonly "$d"
commit_all "$d" first
fpush "$d"
check 0 "$EC" "first push: a Python-only project (no typescript package, no .mjs reader) passes ($OUT)"
has "equal their seeded copy and are left out" "$OUT" "first push: the left-out count is printed"
has "source files are judged" "$OUT" "first push: the judged count is printed"
lacks "typescript package is missing" "$OUT" "first push: the seeded helpers need no typescript"
d=$T/fp-pyedit
pyonly "$d"
cp "$SHARED/template/scripts/check-comments.mjs" "$d/scripts/"
printf 'export const x = 1; // note\n' >> "$d/scripts/check-comments.mjs"
commit_all "$d" first
fpush "$d"
check 1 "$EC" "first push: an edited seeded helper is judged ($OUT)"
has "check-comments.mjs:" "$OUT" "first push: the edited helper is named"
d=$T/fp-pycopy
pyonly "$d"
cp "$SHARED/template/scripts/check-comments.mjs" "$d/scripts/"
cp "$d/scripts/check-comments.mjs" "$d/src/copy.mjs"
printf 'export const x = 1; // note\n' >> "$d/src/copy.mjs"
commit_all "$d" first
fpush "$d"
check 1 "$EC" "first push: a seeded file edited and under another path is judged ($OUT)"
d=$T/fp-pybad
pyonly "$d"
printf 'def f():\n    return 1  # trailing note\n' > "$d/src/bad.py"
commit_all "$d" first
fpush "$d"
check 1 "$EC" "first push: a planted violation in a file that is not seeded fails ($OUT)"
d=$T/fp-notable
pyonly "$d"
printf 'garbage\n' > "$d/.claude/harness.json"
commit_all "$d" first
fpush "$d"
check 2 "$EC" "first push: an unreadable manifest fails closed ($OUT)"
has "seeded file list" "$OUT" "first push: the unreadable list is named"
d=$T/fp-localbranch
pyonly "$d"
commit_all "$d" first
(cd "$d" && "${GIT[@]}" update-ref refs/heads/origin/main HEAD)
fpush "$d"
check 0 "$EC" "a local branch named origin/main is not taken for the base ($OUT)"
has "first push, no base branch" "$OUT" "a local branch named origin/main still reads as a first push"
# A deleted remote-tracking ref after a first push is no first push: an upstream is still configured, so the gate exits 2 instead of judging nothing.
d=$T/fp-deleted
repo "$d"
mkdir -p "$d/src" "$T/fp-origin.git"
git -c init.defaultBranch=main init -q --bare "$T/fp-origin.git"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
cp "$FIX/ts/trailing.bad.ts" "$d/src/a.ts"
commit_all "$d" first
(cd "$d" && "${GIT[@]}" remote add origin "$T/fp-origin.git" && "${GIT[@]}" push -q -u origin main 2> /dev/null)
(cd "$d" && "${GIT[@]}" update-ref -d refs/remotes/origin/main)
fpush "$d"
check 2 "$EC" "a ref deleted after a first push exits 2, it is not a first push ($OUT)"
# An edited, older lib.sh has no base_key: a configured base key stops the gate, and with no key nothing changes.
for key in protostar templatecentral; do
  d=$T/oldlib-$key
  repo "$d"
  (cd "$d" && "${GIT[@]}" init -q)
  commit_all "$d" base
  (cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD && "${GIT[@]}" checkout -q -b work && echo 'unset -f base_key' >> scripts/lib.sh)
  commit_all "$d" oldlib
  fpush "$d"
  before=$EC
  lacks "has no base_key" "$OUT" "old lib.sh with no key: no stop from this check"
  check 0 "$before" "old lib.sh with no key passes as before ($OUT)"
  git -C "$d" config "$key.base" origin/main
  fpush "$d"
  check 2 "$EC" "old lib.sh with $key.base set stops ($OUT)"
  has "has no base_key" "$OUT" "old lib.sh with $key.base: the message names the cause"
done

# BASE_REF at HEAD cannot empty the diff of a first push: the environment base is refused there.
d=$T/fp-bad
fpush "$d" BASE_REF=main
check 2 "$EC" "first push: BASE_REF at HEAD is refused ($OUT)"
has "refused on a first push" "$OUT" "first push: the refusal says why"
for lang in ts py; do
  d=$T/diff-$lang
  repo "$d"
  mkdir -p "$d/src"
  cp "$FIX/diff/base.$lang" "$d/src/mod.$lang"
  (cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
  commit_all "$d" base
  (cd "$d" && "${GIT[@]}" checkout -q -b topic && "${GIT[@]}" commit -q --allow-empty -m topic-start)
  gate_diff "$d" main
  check 0 "$EC" "diff[$lang]: untouched old violations pass ($OUT)"
  cp "$FIX/diff/new.$lang" "$d/src/mod.$lang"
  gate_diff "$d" main
  check 1 "$EC" "diff[$lang]: new violations fail"
  check 2 "$(printf '%s\n' "$OUT" | grep -c ': comments/')" "diff[$lang]: exactly the two new findings ($OUT)"
  lacks "mod.$lang:1:" "$OUT" "diff[$lang]: old line 1 not flagged"
  has "diff base: base ref taken from the command-line argument" "$OUT" "diff[$lang]: report states how the base was chosen"
  commit_all "$d" topic
  gate_diff "$d" main
  check 1 "$EC" "diff[$lang]: committed new violations still fail against the base"
  (cd "$d" && "${GIT[@]}" commit -q --allow-empty -m next && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD~1)
  gate_diff "$d" origin/main
  check 0 "$EC" "diff[$lang]: nothing changed against the base passes ($OUT)"
  cp "$FIX/$lang/trailing.bad.$lang" "$d/src/untracked.$lang"
  gate_diff "$d" origin/main
  check 1 "$EC" "diff[$lang]: an untracked file is judged whole"
  has "untracked.$lang:1: comments/trailing" "$OUT" "diff[$lang]: untracked finding named"
done

# .gitattributes tricks must not hide a changed file from the diff scope (clean control: the loop above, same files without attributes)
for attr in '*.py -diff' '*.ts -diff' '* -diff' '* binary' '* linguist-generated=true' '* diff=nothing'; do
  for lang in ts py; do
    d=$T/attr-$lang
    rm -rf "$d"
    repo "$d"
    mkdir -p "$d/src"
    cp "$FIX/diff/base.$lang" "$d/src/mod.$lang"
    (cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
    commit_all "$d" base
    (cd "$d" && "${GIT[@]}" checkout -q -b topic && "${GIT[@]}" commit -q --allow-empty -m topic-start)
    printf '%s\n' "$attr" > "$d/.gitattributes"
    cp "$FIX/diff/new.$lang" "$d/src/mod.$lang"
    gate_diff "$d" main
    check 1 "$EC" "gitattributes [$attr] $lang: the changed file is still judged ($OUT)"
    check 2 "$(printf '%s\n' "$OUT" | grep -c ': comments/')" "gitattributes [$attr] $lang: both new findings reported"
  done
done

# editing an old comment line makes it a changed line
d=$T/edit
repo "$d"
mkdir -p "$d/src"
printf '// Old note.\nexport const keep = 1;\n' > "$d/src/a.ts"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
printf '// Old note (reworded).\nexport const keep = 1;\n' > "$d/src/a.ts"
gate_diff "$d" main
has "a.ts:1: comments/aside" "$OUT" "edited comment line is judged"

# missing runtime or package fails closed with the fix named
d=$T/norun
mkdir -p "$d/bin"
for tool in bash git awk sort mktemp rm find dirname wc tr head tail cat sed grep; do
  ln -s "$(command -v "$tool")" "$d/bin/$tool"
done
mkdir -p "$d/tsproj" "$d/pyproj"
cp "$FIX/ts/trailing.bad.ts" "$d/tsproj/"
cp "$FIX/py/trailing.bad.py" "$d/pyproj/"
OUT=$(env PATH="$d/bin" /bin/bash "$RUN_GATE" --root "$d/tsproj" --all . 2>&1)
check 2 "$?" "no node: exits 2"
has "node is missing" "$OUT" "no node: message names the cause"
has "Fix:" "$OUT" "no node: message names the fix"
ln -s "$(command -v node)" "$d/bin/node"
OUT=$(env PATH="$d/bin" /bin/bash "$RUN_GATE" --root "$d/pyproj" --all . 2>&1)
check 2 "$?" "no python3: exits 2"
has "python3 is missing" "$OUT" "no python3: message names the cause"
OUT=$(env PATH="$d/bin" /bin/bash "$RUN_GATE" --root "$d/pyproj" --all nonexistent 2>&1)
check 2 "$?" "a path that does not exist fails closed ($OUT)"
has "path does not exist: nonexistent" "$OUT" "missing path: message names the path"
OUT=$(env PATH="$d/bin" /bin/bash "$RUN_GATE" --root "$d/pyproj" --all . nonexistent 2>&1)
check 2 "$?" "a missing path after a valid one still fails closed"
mkdir -p "$d/pyproj/docs-only"
OUT=$(env PATH="$d/bin" /bin/bash "$RUN_GATE" --root "$d/pyproj/docs-only" --all . 2>&1)
check 2 "$?" "a folder with no source files fails closed ($OUT)"
has "no source file under the given paths" "$OUT" "no source files: names the cause"
lacks "check-comments: ok" "$OUT" "no source files: no green ok line"
mkdir -p "$d/empty"
OUT=$("${CLEAN_ENV[@]}" /bin/bash "$RUN_GATE" --root "$d/empty" 2>&1)
check 2 "$?" "outside a git work tree: exits 2"
has "not a git work tree" "$OUT" "outside a git work tree: message names the cause"


# CI refuses a BASE_REF override that is not the pipeline target branch
d=$T/ci
repo "$d"
mkdir -p "$d/src" "$T/origin.git"
git -c init.defaultBranch=main init -q --bare "$T/origin.git"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'export const a = 1;\n' > "$d/src/a.ts"
commit_all "$d" base
(cd "$d" && "${GIT[@]}" remote add origin "$T/origin.git" && "${GIT[@]}" push -q origin main 2> /dev/null && "${GIT[@]}" fetch -q origin)
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
cp "$FIX/ts/trailing.bad.ts" "$d/src/b.ts"
ci() { # ci <env assignments...> -- <gate args...> — runs with CI markers set.
  local envs=()
  while [[ "$1" != "--" ]]; do
    envs+=("$1")
    shift
  done
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BASE_REF -u GITHUB_BASE_REF -u SYSTEM_PULLREQUEST_TARGETBRANCH -u SYSTEM_PULLREQUEST_TARGETBRANCHNAME "${envs[@]}" bash scripts/check-comments.sh "$@" 2>&1)
  EC=$?
}
ci CI=true GITHUB_ACTIONS=true BASE_REF=HEAD~5 --
check 2 "$EC" "ci: BASE_REF with no pipeline target is refused"
has "refused in CI" "$OUT" "ci: refusal message"
ci CI=true GITHUB_ACTIONS=true BASE_REF=topic GITHUB_BASE_REF=main --
check 2 "$EC" "ci: BASE_REF that is not the target branch is refused"
has "not the pipeline target branch (main)" "$OUT" "ci: message names the target"
ci CI=true GITHUB_ACTIONS=true BASE_REF=origin/main GITHUB_BASE_REF=main --
check 1 "$EC" "ci: BASE_REF equal to origin/<target> is accepted and judges the diff"
has "accepted because it names the pipeline target branch (main)" "$OUT" "ci: report states the decision"
ci TF_BUILD=True BASE_REF=main SYSTEM_PULLREQUEST_TARGETBRANCH=refs/heads/main --
check 1 "$EC" "ci: Azure target branch variable accepted"
ci TF_BUILD=True BASE_REF=topic SYSTEM_PULLREQUEST_TARGETBRANCHNAME=main --
check 2 "$EC" "ci: Azure override that is not the target is refused"
ci CI=true GITHUB_BASE_REF=main --
check 1 "$EC" "ci: no override uses the pipeline target branch"
has "pipeline target branch (main)" "$OUT" "ci: report states the target decision"
ci CI=true GITHUB_ACTIONS=true BASE_REF=topic -- origin/main
check 1 "$EC" "ci: an explicit argument in the pipeline step is accepted"
has "command-line argument" "$OUT" "ci: report states the argument decision"
(cd "$d" && "${GIT[@]}" commit -q --allow-empty -m ci-false-next && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD~1)
ci CI=false BASE_REF=origin/main --
check 1 "$EC" "ci: CI=false is not CI, so a BASE_REF override works"
has "BASE_REF from the environment (not CI)" "$OUT" "ci: report states the non-CI decision"
ci CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=gone --
check 2 "$EC" "ci: target branch missing from the clone fails closed"
has "base ref not found" "$OUT" "ci: missing base message"

# CI push to the target branch: nothing to compare, said out loud
rm -rf "$T/push"
git clone -q --branch main "$T/origin.git" "$T/push" 2> /dev/null
run_push() { # run_push <env assignments...> — the gate over a clean clone whose HEAD is the base.
  OUT=$(env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BASE_REF -u GITHUB_BASE_REF -u SYSTEM_PULLREQUEST_TARGETBRANCH -u SYSTEM_PULLREQUEST_TARGETBRANCHNAME "$@" bash "$RUN_GATE" --root "$T/push" 2>&1)
  EC=$?
}
run_push CI=true GITHUB_ACTIONS=true
check 2 "$EC" "ci, no target variable and no argument: fails closed ($OUT)"
has "never guessed" "$OUT" "ci, no target: says the base is not guessed"
has "GITHUB_BASE_REF" "$OUT" "ci, no target: names the missing variable"
run_push CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=main
check 0 "$EC" "ci push: exits 0 ($OUT)"
has "nothing to compare" "$OUT" "ci push: says there is nothing to compare"
has "judges pull requests" "$OUT" "ci push: says the gate judges pull requests"
has "nothing checked" "$OUT" "ci push: final line says nothing was checked"
lacks "check-comments: ok" "$OUT" "ci push: no green ok line"
run_push A=1
# Remote-tracking base at HEAD: it cannot be told from a ref written by hand, so the whole content is judged (this clone has no harness.json, so every file is judged).
check 0 "$EC" "non-ci, the only base stands at HEAD: judged whole, nothing left out without a harness.json ($OUT)"
has "0 project files equal their seeded copy" "$OUT" "non-ci, the only base stands at HEAD: nothing is left out"
lacks "nothing checked: HEAD is the base" "$OUT" "non-ci, the only base stands at HEAD: never reports nothing checked"
ci CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=main --
lacks "nothing to compare" "$OUT" "ci pull request with changes: no push message"
check 1 "$EC" "ci pull request with changes: still judged"

# a project in a git subfolder judges its own changed and new files, with paths relative to the project
d=$T/nest
mkdir -p "$d"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
repo "$d/backend"
mkdir -p "$d/backend/src" "$d/other"
printf 'export const old = 1;\n' > "$d/backend/src/old.ts"
printf 'export const x = 1;\n' > "$d/other/x.ts"
printf 'node_modules\n' > "$d/.gitignore"
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
printf 'export const old = 1;\nexport const more = 2; // bad\n' > "$d/backend/src/old.ts"
printf 'export const n = 1; // bad\n' > "$d/backend/src/new.ts"
printf 'export const x = 1; // bad\n' > "$d/other/x.ts"
gate_diff "$d/backend" main
check 1 "$EC" "subfolder project: judged, not a runtime error ($OUT)"
has "src/old.ts:2: comments/trailing" "$OUT" "subfolder project: changed file named relative to the project"
has "src/new.ts:1: comments/trailing" "$OUT" "subfolder project: untracked file named relative to the project"
lacks "other/" "$OUT" "subfolder project: a file outside the project is not judged"
commit_all "$d" topic
gate_diff "$d/backend" main
check 1 "$EC" "subfolder project: committed changes judged ($OUT)"
check 2 "$(printf '%s\n' "$OUT" | grep -c ': comments/')" "subfolder project: exactly the two project findings"

# rename-only changes are not re-judged, a reindented line counts as changed
d=$T/rename
repo "$d"
mkdir -p "$d/src"
printf 'export const a = 1; // old\n' > "$d/src/a.ts"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic && "${GIT[@]}" mv src/a.ts src/b.ts)
commit_all "$d" rename
gate_diff "$d" main
check 0 "$EC" "rename only: the old violation is not re-judged ($OUT)"
printf '  export const a = 1; // old\n' > "$d/src/b.ts"
gate_diff "$d" main
check 1 "$EC" "whitespace-only edit: the reindented line counts as changed"
has "src/b.ts:1: comments/trailing" "$OUT" "whitespace-only edit: finding named"

# deleted and binary files are not judged
d=$T/delbin
repo "$d"
mkdir -p "$d/src"
printf 'export const a = 1; // old\n' > "$d/src/gone.ts"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic && "${GIT[@]}" rm -q src/gone.ts)
printf '\x89PNG\r\n\x1a\n\0\0\0' > "$d/logo.png"
commit_all "$d" "delete and binary"
gate_diff "$d" main
check 0 "$EC" "deleted and binary files: clean ($OUT)"
has "nothing checked: no source file was added, changed or renamed" "$OUT" "deleted and binary files: says nothing was checked"

# only skipped source files changed, so the message names them
d=$T/skiponly
repo "$d"
mkdir -p "$d/dist"
printf 'export const a = 1;\n' > "$d/dist/old.js"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
printf 'export const a = 1; // bad\n' > "$d/dist/new.js"
printf 'A = 1  # bad\n' > "$d/dist/new.py"
commit_all "$d" "skipped only"
gate_diff "$d" main
check 0 "$EC" "skipped-only change: exits 0 ($OUT)"
has "every changed source file is on a skipped generated or vendored path" "$OUT" "skipped-only change: says why nothing was checked"
has "dist/new.js" "$OUT" "skipped-only change: lists a skipped file"
has "dist/new.py" "$OUT" "skipped-only change: lists the other skipped file"
lacks "no source file was added" "$OUT" "skipped-only change: not the misleading no-source message"

# a folder holding only a symlink to a source file is named, not followed
d=$T/linkonly
mkdir -p "$d" "$T/linktarget"
printf 'export const a = 1;\n' > "$T/linktarget/a.ts"
ln -s "$T/linktarget/a.ts" "$d/link.ts"
gate_all "$d"
check 2 "$EC" "symlink only: exits 2 ($OUT)"
has "only source files are symlinks" "$OUT" "symlink only: names the symlink case"
has "link.ts" "$OUT" "symlink only: names the link"
lacks "check-comments: ok" "$OUT" "deleted and binary files: no green ok line"

# UTF-8 locale: awk must not fail on a byte that is not valid UTF-8 (a latin-1 line, a binary file in the diff)
# or on a multibyte comment, in either seeded gate. The control runs the same repo under the C locale.
d=$T/utf8loc
repo "$d"
cp "$SHARED/template/scripts/check-workarounds.sh" "$d/scripts/"
cp "$SHARED/template/scripts/lib.sh" "$d/scripts/"
mkdir -p "$d/src"
printf 'export const a = 1;\n' > "$d/src/a.ts"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
printf '// caf\xc3\xa9 \xe2\x80\x94 d\xc3\xa9j\xc3\xa0 vu\nexport const b = 2;\nexport const c = "\xff\xfe latin-1";\n' > "$d/src/a.ts"
printf '\x89PNG\r\n\x1a\n\0\0\0' > "$d/logo.png"
commit_all "$d" "multibyte and invalid utf-8"
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main main)
for loc in C en_US.UTF-8; do
  LOUT=$(cd "$d" && "${CLEAN_ENV[@]}" LC_ALL=$loc bash scripts/check-comments.sh origin/main 2>&1)
  LEC=$?
  check 0 "$LEC" "$loc locale, check-comments: no awk multibyte failure ($LOUT)"
  lacks "towc" "$LOUT" "$loc locale, check-comments: no towc error"
  LOUT=$(cd "$d" && "${CLEAN_ENV[@]}" LC_ALL=$loc bash scripts/check-workarounds.sh origin/main 2>&1)
  LEC=$?
  check 0 "$LEC" "$loc locale, check-workarounds: no awk multibyte failure ($LOUT)"
  has "no suppression markers added" "$LOUT" "$loc locale, check-workarounds: reads the diff to the end"
done

# Suppression markers beside multibyte text are still found in both locales, and a long line is cut on a character boundary.
d=$T/utf8hit
repo "$d"
cp "$SHARED/template/scripts/check-workarounds.sh" "$d/scripts/"
cp "$SHARED/template/scripts/lib.sh" "$d/scripts/"
mkdir -p "$d/src"
printf 'export const a = 1;\n' > "$d/src/b.ts"
printf 'a = 1\n' > "$d/src/b.py"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
LONG=$(python3 -c 'print("export const t = \"" + "\u65e5" * 40 + "\" as any;")')
printf '// \xc3\xa9t\xc3\xa9 @ts-ignore\nexport const j = "\xe6\x97\xa5\xe6\x9c\xac" as any;\n%s\n' "$LONG" > "$d/src/b.ts"
printf '# \xc3\xa9t\xc3\xa9 noqa\nb = "\xe6\x97\xa5\xe6\x9c\xac"  # type: ignore\n' > "$d/src/b.py"
commit_all "$d" "markers beside multibyte text"
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main main)
for loc in C en_US.UTF-8; do
  LOUT=$(cd "$d" && "${CLEAN_ENV[@]}" LC_ALL=$loc bash scripts/check-workarounds.sh origin/main 2>&1)
  LEC=$?
  check 1 "$LEC" "$loc locale: markers beside multibyte text are found ($LOUT)"
  has "src/b.ts:1:" "$LOUT" "$loc locale: the @ts-ignore after multibyte text is reported"
  has "src/b.ts:2:" "$LOUT" "$loc locale: the as any after multibyte text is reported"
  has "src/b.py:1:" "$LOUT" "$loc locale: the noqa after multibyte text is reported"
  has "src/b.py:2:" "$LOUT" "$loc locale: the type: ignore after multibyte text is reported"
  lacks "towc" "$LOUT" "$loc locale: no towc error"
  check 0 "$(printf '%s' "$LOUT" | python3 -c 'import sys; sys.stdin.buffer.read().decode("utf-8")' 2>/dev/null; echo $?)" "$loc locale: the report is valid UTF-8, no character cut in half"
done

# the symlink note on the ok path, and no doubled period in the message
has "given paths (.)" "$OUT" "symlink only: the path list closes cleanly"
lacks "paths: .." "$OUT" "symlink only: no doubled period"

# A base that stands at the tip: check-comments names it whole content, never a first push, and its exit code does not change.
d=$T/attip-comments
repo "$d"
mkdir -p "$d/src" "$d/.claude"
printf 'a = 1\n' > "$d/src/a.py"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD)
OUT=$(cd "$d" && "${CLEAN_ENV[@]}" bash scripts/check-comments.sh origin/main 2>&1)
EC=$?
check 0 "$EC" "comments, base at HEAD: exit code stays 0 ($OUT)"
has "stands at HEAD" "$OUT" "comments, base at HEAD: the at-HEAD message is printed"
has "whole content:" "$OUT" "comments, base at HEAD: the report line says whole content"
lacks "first push" "$OUT" "comments, base at HEAD: no first push line"
d=$T/linkmixed
mkdir -p "$d"
printf 'export const a = 1;\n' > "$d/real.ts"
ln -s "$T/linktarget/a.ts" "$d/link.ts"
gate_all "$d"
check 0 "$EC" "real file plus a symlink: exits 0 ($OUT)"
has "check-comments: ok (1 file(s) checked)" "$OUT" "real file plus a symlink: ok line"
has "symlinked source files were not followed" "$OUT" "real file plus a symlink: the skipped link is noted"
has "link.ts" "$OUT" "real file plus a symlink: the note names the link"


# a path with a space is read whole
d=$T/space
repo "$d"
mkdir -p "$d/src"
printf 'export const a = 1;\n' > "$d/src/a.ts"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
printf 'export const a = 1;\nexport const b = 2; // bad\n' > "$d/src/a.ts"
cp "$d/src/a.ts" "$d/src/my file.ts"
commit_all "$d" "spaces"
gate_diff "$d" main
has "src/my file.ts:2: comments/trailing" "$OUT" "path with a space: judged and named"

# an extra positional argument is refused
gate_diff "$d" main extra
check 2 "$EC" "extra argument: exits 2"
has "unexpected extra argument" "$OUT" "extra argument: message names the cause"

# a shallow clone with no merge base fails closed
d=$T/hist
mkdir -p "$d"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'export const a = 1;\n' > "$d/a.ts"
commit_all "$d" one
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
printf 'export const b = 1;\n' > "$d/b.ts"
commit_all "$d" two
printf 'export const c = 1;\n' > "$d/c.ts"
commit_all "$d" three
(cd "$d" && "${GIT[@]}" checkout -q main)
printf 'export const m = 1;\n' > "$d/m.ts"
commit_all "$d" four
printf 'export const n = 1;\n' > "$d/n.ts"
commit_all "$d" five
git -c init.defaultBranch=main init -q --bare "$T/hist-origin.git"
(cd "$d" && "${GIT[@]}" push -q "$T/hist-origin.git" main topic 2> /dev/null)
git clone -q --depth 1 --branch topic "file://$T/hist-origin.git" "$T/shallow" 2> /dev/null
git -C "$T/shallow" fetch -q --depth 1 origin main:refs/remotes/origin/main 2> /dev/null
OUT=$("${CLEAN_ENV[@]}" bash "$RUN_GATE" --root "$T/shallow" origin/main 2>&1)
check 2 "$?" "shallow clone: no merge base exits 2 ($OUT)"
has "no merge base" "$OUT" "shallow clone: message names the cause"
has "fetch-depth: 0" "$OUT" "shallow clone: message names the fix"
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main main~1)
mkdir -p "$d/node_modules"
OUT=$("${CLEAN_ENV[@]}" bash "$RUN_GATE" --root "$d" origin/main 2>&1)
check 0 "$?" "full history control: the same refs run ($OUT)"

# a non-CI BASE_REF other than main is honoured
d=$T/branches
repo "$d"
mkdir -p "$d/src"
printf 'export const a = 1;\n' > "$d/src/a.ts"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
commit_all "$d" base
(cd "$d" && "${GIT[@]}" checkout -q -b develop)
printf 'export const dev = 1; // bad\n' > "$d/src/dev.ts"
commit_all "$d" develop
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/develop develop)
(cd "$d" && "${GIT[@]}" checkout -q -b topic)
printf 'export const top = 1; // bad\n' > "$d/src/top.ts"
commit_all "$d" topic
OUT=$(cd "$d" && "${CLEAN_ENV[@]}" env BASE_REF=origin/develop bash scripts/check-comments.sh 2>&1)
check 1 "$?" "BASE_REF=develop: judged"
has "src/top.ts:1" "$OUT" "BASE_REF=develop: the topic change is judged"
lacks "src/dev.ts" "$OUT" "BASE_REF=develop: the develop change is not"
has "BASE_REF from the environment (not CI)" "$OUT" "BASE_REF=develop: report states the decision"
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main main)
gate_diff "$d"
has "src/dev.ts:1" "$OUT" "default base (main): the develop change is judged too"

# a planted project .venv interpreter is never run
d=$T/venv
mkdir -p "$d/.venv/bin"
printf '#!/bin/sh\ntouch "%s/venv-used"\nexit 0\n' "$d" > "$d/.venv/bin/python3"
chmod +x "$d/.venv/bin/python3"
printf 'A = 1  # bad\n' > "$d/a.py"
gate_all "$d"
check 1 "$EC" "venv: the gate still judges ($OUT)"
check no "$(if [[ -f "$d/venv-used" ]]; then echo yes; else echo no; fi)" "venv: the planted project interpreter never runs"

# real scaffolds parse: every stack reads through both tokenizers with no parse failure or crash
scaffold() { # scaffold <stack> <dir>
  mkdir -p "$2"
  local part
  for part in stack base agents settings late; do
    TC_STACK=$1 TC_PART=$part bash "$SHARED/tc-copy.sh" "$2" > /dev/null 2>&1
  done
}
for stack in nextjs nestjs vite-react fastapi; do
  d=$T/scaffold-$stack
  scaffold "$stack" "$d"
  gate_all "$d" --full
  if [[ "$EC" -le 1 ]]; then got=judged; else got="exit $EC"; fi
  check judged "$got" "scaffold[$stack]: reads every file without a runtime error ($OUT)"
  lacks "comments/parse" "$OUT" "scaffold[$stack]: no parse failure"
done

# characterisation: the four seeded Python helpers answer every stored case as they did before the complexity split
CHAR=$REPO_ROOT/tests/fixtures/py-helpers-characterisation
CHAR_CASES=194
CHAR_TMP=$T/char-tmp
mkdir -p "$CHAR_TMP"
char_run() { # char_run <helper dir> <expected file> <seconds per case> [driver options]; sets OUT and EC
  OUT=$(CHAR_CASE_SECONDS=$3 TMPDIR=$CHAR_TMP python3 -I "$CHAR/characterise.py" "${@:4}" check "$1" "$2" 2>&1 < /dev/null)
  EC=$?
}
char_left() { # prints how many entries the driver left in its scratch location
  find "$CHAR_TMP" -mindepth 1 -maxdepth 1 | grep -c . || true
}
if [[ -f "$CHAR/characterise.py" && -f "$CHAR/expected.json" ]]; then
  char_run "$CHAR_SRC" "$CHAR/expected.json" 30
  [[ "$EC" -eq 0 ]] || printf '%s\n' "$OUT"
  check 0 "$EC" "characterisation: the driver exits clean"
  RAN=$(printf '%s\n' "$OUT" | sed -n 's/^ran \([0-9]*\), skipped [0-9]* for root$/\1/p')
  SKIP=$(printf '%s\n' "$OUT" | sed -n 's/^ran [0-9]*, skipped \([0-9]*\) for root$/\1/p')
  check "$CHAR_CASES" "$((${RAN:-0} + ${SKIP:-0}))" "characterisation: cases run plus cases skipped is the stored total"
  check "${RAN:-0} cases, 0 differ" "$(printf '%s\n' "$OUT" | tail -n 1)" "characterisation: every case that ran matches the stored one"
  UNREAD=$(sed -n 's/^ "\(.*unread.*\)": {$/\1/p' "$CHAR/expected.json" | sort)
  check 2 "$(printf '%s\n' "$UNREAD" | grep -c .)" "characterisation: the stored corpus names two unread cases"
  GOT_SKIPPED=$(printf '%s\n' "$OUT" | sed -n 's/^skipped //p' | sort)
  if [[ "$(id -u)" -eq 0 ]]; then
    check "$UNREAD" "$GOT_SKIPPED" "characterisation: as root only the unread cases are skipped"
  else
    check "" "$GOT_SKIPPED" "characterisation: as a normal user no case is skipped"
  fi
  check 0 "$(char_left)" "characterisation: the driver leaves no scratch folder behind"
  # a helper that prints before the same crash must now differ, since stdout is compared whole
  mkdir -p "$T/char-out"
  cp "$CHAR_SRC"/* "$T/char-out/"
  awk '{ print } /^def cmd_sbom\(req, out\):$/ { print "    print(\"extra\")" }' "$SHARED/template-py/scripts/py-env.py" > "$T/char-out/py-env.py"
  has 'print("extra")' "$(cat "$T/char-out/py-env.py")" "characterisation: the stdout mutant is planted"
  char_run "$T/char-out" "$CHAR/expected.json" 30
  check 1 "$EC" "characterisation: extra stdout before a crash fails the driver"
  has "DIFF py-env.py|block|('sbom'" "$OUT" "characterisation: the stdout mutant is named"
  # the cases below run one named case, so they do not depend on how fast the other cases run
  ONE="py-env.py|block|('check', 'empty')"
  mutant() { # mutant <name> <source text>; copies the helpers to a scratch folder with the py-env helper replaced
    mkdir -p "$T/$1"
    cp "$CHAR_SRC"/* "$T/$1/"
    printf '%b' "$2" > "$T/$1/py-env.py"
  }
  # a helper that never returns fails within the per-case bound
  mutant char-loop 'while True:\n    pass\n'
  char_run "$T/char-loop" "$CHAR/expected.json" 0.05 --only "$ONE"
  check 1 "$EC" "characterisation: a looping helper fails the driver instead of hanging it"
  has "'err': 'TIMEOUT'" "$OUT" "characterisation: a timed-out case is reported as TIMEOUT"
  has "DIFF $ONE" "$OUT" "characterisation: the timed-out case is named"
  check "1 cases, 1 differ" "$(printf '%s\n' "$OUT" | tail -n 1)" "characterisation: only the named case ran"
  check 0 "$(char_left)" "characterisation: a timed-out run leaves no scratch folder behind"
  # a helper that swallows the timeout in a loop stops the whole run with a named TIMEOUT line
  mutant char-swallow 'while True:\n    try:\n        while True:\n            pass\n    except BaseException:\n        pass\n'
  char_run "$T/char-swallow" "$CHAR/expected.json" 0.05 --only "$ONE"
  check 3 "$EC" "characterisation: a helper that swallows the timeout stops the driver with exit 3"
  has "TIMEOUT $ONE" "$OUT" "characterisation: the swallowing case is named"
  check 1 "$(printf '%s\n' "$OUT" | grep -c '^TIMEOUT ')" "characterisation: the swallowing case is reported once"
  check 0 "$(char_left)" "characterisation: a swallowed-timeout run leaves no scratch folder behind"
  # a timeout that fires while the driver formats a helper's exit is still a TIMEOUT, not a crash
  mutant char-exit 'class S:\n    def __str__(self):\n        while True:\n            pass\n\n\nraise SystemExit(S())\n'
  char_run "$T/char-exit" "$CHAR/expected.json" 0.05 --only "$ONE"
  check 1 "$EC" "characterisation: a timeout inside the exit handling fails the driver cleanly"
  has "'err': 'TIMEOUT'" "$OUT" "characterisation: a timeout inside the exit handling is reported as TIMEOUT"
  check "1 cases, 1 differ" "$(printf '%s\n' "$OUT" | tail -n 1)" "characterisation: a timeout inside the exit handling ends the one case"
  # SIGTERM in subprocess mode kills the running child as well as removing the scratch folder
  mutant char-term "import os\nwith open(os.environ['CHAR_MARK'], 'w') as f:\n    f.write(str(os.getpid()))\nwhile True:\n    pass\n"
  rm -f "$T/char-mark"
  CHAR_MARK=$T/char-mark CHAR_CASE_SECONDS=120 TMPDIR=$CHAR_TMP python3 -I "$CHAR/characterise.py" --subprocess --only "$ONE" check "$T/char-term" "$CHAR/expected.json" > /dev/null 2>&1 < /dev/null &
  TERM_PID=$!
  TERM_TRIES=0
  while [[ ! -s "$T/char-mark" && "$TERM_TRIES" -lt 150 ]]; do sleep 0.2; TERM_TRIES=$((TERM_TRIES + 1)); done
  CHILD_PID=$(cat "$T/char-mark" 2> /dev/null || true)
  kill -TERM "$TERM_PID"
  wait "$TERM_PID"
  check 143 "$?" "characterisation: SIGTERM ends the subprocess-mode driver with exit 143"
  CHILD_STATE=missing
  if [[ "$CHILD_PID" =~ ^[0-9]+$ ]]; then
    CHILD_STATE=alive
    TERM_TRIES=0
    while [[ "$CHILD_STATE" == alive && "$TERM_TRIES" -lt 25 ]]; do
      if kill -0 "$CHILD_PID" 2> /dev/null; then sleep 0.2; else CHILD_STATE=gone; fi
      TERM_TRIES=$((TERM_TRIES + 1))
    done
    if [[ "$CHILD_STATE" == alive ]]; then kill -9 "$CHILD_PID" 2> /dev/null || true; fi
  fi
  check gone "$CHILD_STATE" "characterisation: SIGTERM leaves the subprocess-mode child process gone"
  check 0 "$(char_left)" "characterisation: a terminated run leaves no scratch folder behind"
  # the driver refuses a dangling or unknown --only instead of running nothing and passing
  OUT=$(TMPDIR=$CHAR_TMP python3 -I "$CHAR/characterise.py" check "$CHAR_SRC" "$CHAR/expected.json" --only 2>&1 < /dev/null)
  EC=$?
  check 1 "$EC" "characterisation: --only without a key exits non-zero"
  has "--only needs a case key" "$OUT" "characterisation: --only without a key says so"
  char_run "$CHAR_SRC" "$CHAR/expected.json" 30 --only "no such helper|block|nothing"
  check 1 "$EC" "characterisation: --only naming no case exits non-zero"
  has "--only names no case: no such helper|block|nothing" "$OUT" "characterisation: --only naming no case names the key"
  # the alarm handler present before a case is the one present after it
  cat > "$T/alarm-probe.py" << 'PROBE'
import runpy
import signal
import sys


def sentinel(*_):
    pass


signal.signal(signal.SIGALRM, sentinel)
driver, key, helpers, stored = sys.argv[1:5]
sys.argv = [driver, "--only", key, "check", helpers, stored]
try:
    runpy.run_path(driver, run_name="__main__")
except SystemExit:
    pass
print("restored" if signal.getsignal(signal.SIGALRM) is sentinel else "changed")
PROBE
  PROBE_OUT=$(TMPDIR=$CHAR_TMP python3 -I "$T/alarm-probe.py" "$CHAR/characterise.py" "$ONE" "$CHAR_SRC" "$CHAR/expected.json" 2>&1 < /dev/null | tail -n 1)
  check restored "$PROBE_OUT" "characterisation: the alarm handler after a case is the one from before it"
  # the scratch folder, which holds unreadable files, is removed when the run crashes
  printf '{bad\n' > "$T/char-bad.json"
  char_run "$CHAR_SRC" "$T/char-bad.json" 30
  check 1 "$EC" "characterisation: an unreadable stored file fails the driver"
  check 0 "$(char_left)" "characterisation: a crashed run leaves no scratch folder behind"
else
  check present missing "characterisation: driver and stored corpus exist in $CHAR"
fi

# A tag named origin/main must not stand in for the remote-tracking branch: with a real base present the change after it is still judged.
d=$T/tagbase
repo "$d" fastapi
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'A = 1\n' > "$d/a.py"
commit_all "$d" base
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD && "${GIT[@]}" checkout -q -b topic)
printf 'B = 1  # bad\n' > "$d/b.py"
commit_all "$d" topic
(cd "$d" && "${GIT[@]}" tag origin/main HEAD)
gate_diff "$d"
check 1 "$EC" "a tag named origin/main is not the base: the topic change is judged ($OUT)"
has "b.py:1" "$OUT" "a tag named origin/main: the violation is reported"
gate_diff "$d" origin/main
check 1 "$EC" "a tag named origin/main as the base argument: the topic change is judged ($OUT)"
# A local branch named main or master is never a base: with only a non-default remote-tracking ref present, the gate refuses to guess (exit 2) and never passes against a forged local main.
d=$T/localbase
repo "$d" fastapi
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'Z = 1\n' > "$d/z.py"
commit_all "$d" root
printf 'B = 1  # bad\n' > "$d/b.py"
commit_all "$d" bad
printf 'A = 1\n' > "$d/a.py"
commit_all "$d" clean
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/develop HEAD && "${GIT[@]}" branch -q -f master HEAD~1 && "${GIT[@]}" checkout -q -b topic)
printf 'C = 1\n' > "$d/c.py"
commit_all "$d" topic
(cd "$d" && "${GIT[@]}" remote add origin "$d" && "${GIT[@]}" branch -q -f main HEAD && "${GIT[@]}" branch -q --set-upstream-to=origin/develop topic)
gate_diff "$d"
check 2 "$EC" "a forged local main and master with only an origin/develop upstream is not a base: exit 2 ($OUT)"
has "no default branch" "$OUT" "a forged local main: the gate says no default branch was found"
lacks "nothing to check" "$OUT" "a forged local main: no pass message"
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main "$("${GIT[@]}" rev-list --max-parents=0 HEAD)")
gate_diff "$d"
check 1 "$EC" "control: a real remote-tracking origin/main is the base and the old violation is judged ($OUT)"
# The git config key templatecentral.base is the base here as in every other gate (resolve_base in lib.sh): a repository with no origin/HEAD whose base branch is not main or master.
d=$T/cfgbase
repo "$d" fastapi
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'B = 1  # old violation\n' > "$d/b.py"
commit_all "$d" base
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/chore/x HEAD && "${GIT[@]}" checkout -q -b topic)
printf 'C = 1\n' > "$d/c.py"
commit_all "$d" topic
gate_diff "$d"
check 2 "$EC" "no key, no origin/HEAD, base chore/x: fails closed ($OUT)"
has "no remote base branch is readable" "$OUT" "no key: the refusal says no base branch is readable"
has "git config protostar.base origin/<branch>" "$OUT" "no key: the refusal keeps the hint"
(cd "$d" && "${GIT[@]}" config templatecentral.base origin/chore/x)
gate_diff "$d"
check 0 "$EC" "templatecentral.base=origin/chore/x: the gate passes against it, the old violation is not judged ($OUT)"
(cd "$d" && "${GIT[@]}" config templatecentral.base refs/remotes/origin/chore/x)
gate_diff "$d"
check 0 "$EC" "templatecentral.base=refs/remotes/origin/chore/x: the long form passes ($OUT)"
printf 'D = 1  # bad\n' > "$d/d.py"
commit_all "$d" bad
gate_diff "$d"
check 1 "$EC" "templatecentral.base set: a new violation after the base is judged ($OUT)"
has "d.py:1" "$OUT" "templatecentral.base set: the violation is reported"
(cd "$d" && "${GIT[@]}" config templatecentral.base origin/nope)
gate_diff "$d"
check 2 "$EC" "templatecentral.base names a missing ref: exit 2, no fall through ($OUT)"
has "names no usable base" "$OUT" "templatecentral.base missing ref: the refusal names the key"
(cd "$d" && "${GIT[@]}" config templatecentral.base main)
gate_diff "$d"
check 2 "$EC" "templatecentral.base that is not origin/<branch>: exit 2 ($OUT)"
# origin/HEAD still works as before, and the key wins over it.
(cd "$d" && "${GIT[@]}" config --unset templatecentral.base && "${GIT[@]}" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/chore/x)
gate_diff "$d"
check 1 "$EC" "origin/HEAD without a key: still the base, the new violation is judged ($OUT)"
has "d.py:1" "$OUT" "origin/HEAD: the violation is reported"
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/other HEAD~1 && "${GIT[@]}" config templatecentral.base origin/other)
gate_diff "$d"
check 1 "$EC" "the key wins over origin/HEAD: the diff starts at origin/other ($OUT)"
has "origin/other" "$OUT" "the key wins over origin/HEAD: the report names origin/other as the base"
# A symlink at a seeded path is not a regular file, so it is judged, never left out.
d=$T/fp-pylink
pyonly "$d"
cp "$SHARED/template/scripts/check-comments.mjs" "$d/src/real.mjs"
ln -s ../src/real.mjs "$d/scripts/check-comments.mjs"
commit_all "$d" first
fpush "$d"
check 2 "$EC" "first push: a symlink at a seeded path is judged ($OUT)"
has "is a symlink" "$OUT" "first push: the symlinked helper is refused, not left out"

# Real scaffolds of the four stacks, committed with no origin: the review, comments and contract gates pass a first push against the real seeded table.
real_scaffold() { # real_scaffold <stack> <dir>
  local rs_stack=$1 rs_dir=$2 rs_part rs_f
  mkdir -p "$rs_dir"
  for rs_part in stack base agents settings; do TC_STACK=$rs_stack TC_PART=$rs_part bash "$SHARED/tc-copy.sh" "$rs_dir" > /dev/null 2>&1; done
  TC_STACK=$rs_stack TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$rs_dir" > /dev/null 2>&1
  for rs_part in late manifest tail; do TC_STACK=$rs_stack TC_PART=$rs_part bash "$SHARED/tc-copy.sh" "$rs_dir" > /dev/null 2>&1; done
  for rs_f in docs/CONSTITUTION.md docs/harness.md; do
    if [[ -f "$rs_dir/$rs_f" ]]; then
      grep -v '\[Fill in' "$rs_dir/$rs_f" | sed 's/__TC_PROJECT_TITLE__/Probe/g' > "$rs_dir/$rs_f.new"
      mv "$rs_dir/$rs_f.new" "$rs_dir/$rs_f"
    fi
  done
  TC_STACK=$rs_stack TC_PART=finish bash "$SHARED/tc-copy.sh" "$rs_dir" > /dev/null 2>&1
  (cd "$rs_dir" && "${GIT[@]}" init -q -b main . && "${GIT[@]}" add -A && "${GIT[@]}" commit -q -m scaffold)
}
for stack in nextjs nestjs vite-react fastapi; do
  d=$T/real-$stack
  echo "progress: real $stack scaffold"
  real_scaffold "$stack" "$d"
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BASE_REF bash scripts/check-comments.sh 2>&1)
  check 0 "$?" "real $stack scaffold, first push: the comments gate passes ($OUT)"
  has "first push: " "$OUT" "real $stack scaffold: the comments gate names the first-push route"
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u GATE_BASE bash scripts/check-contract.sh 2>&1)
  ec=$?
  [[ "$ec" -le 1 ]] && got=ran || got="exit $ec"
  check ran "$got" "real $stack scaffold, first push: the contract gate reaches its own judgement ($OUT)"
  lacks "first push, no base branch" "$OUT" "real $stack scaffold: the contract gate prints no first-push note"
done

# A FastAPI root with a TypeScript frontend folder: the TS reader is seeded too, so a frontend change is judged, not exit 2.
echo "progress: fastapi root with a TypeScript frontend"
d=$T/fp-fsfront
cp -R "$T/real-fastapi" "$d"
mkdir -p "$d/frontend/src"
printf 'export const App = () => 1;\n' > "$d/frontend/src/App.tsx"
"${GIT[@]}" init -q --bare "$d.origin"
(cd "$d" && "${GIT[@]}" add -A && "${GIT[@]}" commit -q -m frontend && "${GIT[@]}" remote add origin "$d.origin" && "${GIT[@]}" push -q origin main && "${GIT[@]}" checkout -q -b change)
printf 'export const App = () => 2; // two\n' > "$d/frontend/src/App.tsx"
(cd "$d" && "${GIT[@]}" add -A && "${GIT[@]}" commit -q -m edit)
front() { OUT=$(cd "$d" && "${CLEAN_ENV[@]}" bash .claude/ci-gates.sh comments main 2>&1); EC=$?; }
front
check 1 "$EC" "fastapi + frontend: the comments gate judges the TypeScript change, not rc 2 ($OUT)"
has "frontend/src/App.tsx:1" "$OUT" "fastapi + frontend: the trailing comment is reported"
printf 'export const App = () => 3;\n' > "$d/frontend/src/App.tsx"
front
check 0 "$EC" "fastapi + frontend: a clean TypeScript change passes ($OUT)"

# --seeded-paths lists the seeded files that still match the manifest hash and drops one that was edited.
d=$T/real-nextjs
echo "progress: seeded-paths manifest check"
n_head=$(cd "$d" && bash scripts/seeded-diff.sh --seeded-paths 2> /dev/null | wc -l | tr -d ' ')
[[ "$n_head" -gt 10 ]] && got=many || got="$n_head"
check many "$got" "seeded-paths on a clean scaffold lists the seeded files ($n_head)"
printf '# edit\n' >> "$d/scripts/lib.sh"
n_edit=$(cd "$d" && bash scripts/seeded-diff.sh --seeded-paths 2> /dev/null | wc -l | tr -d ' ')
check "$((n_head - 1))" "$n_edit" "seeded-paths drops a seeded file whose bytes changed"
(cd "$d" && "${GIT[@]}" checkout -q -- scripts/lib.sh)

# ---- one closed allow-list of bases. A base counts only as a fully qualified refs/remotes/origin/<branch> ref: a local branch, a tag, HEAD or a ref under refs/heads is never one.
echo "progress: bases (env, argument, non-main target, forged ref at HEAD)"
r4repo() { # r4repo <name> <violation|clean>: origin/main stands at the base commit, topic adds one file
  d=$T/$1
  rm -rf "$d"
  repo "$d"
  mkdir -p "$d/src"
  printf 'export const a = 1;\n' > "$d/src/a.ts"
  (cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
  commit_all "$d" base
  (cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main main && "${GIT[@]}" checkout -q -b topic)
  if [[ "$2" == violation ]]; then printf 'export const b = 2; // bad\n' > "$d/src/b.ts"; else printf 'export const b = 2;\n' > "$d/src/b.ts"; fi
  commit_all "$d" topic
}
r4run() { # r4run <env assignments...> -- <gate args...>
  local envs=()
  while [[ "$1" != "--" ]]; do
    envs+=("$1")
    shift
  done
  shift
  OUT=$(cd "$d" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD -u BASE_REF -u GITHUB_BASE_REF -u SYSTEM_PULLREQUEST_TARGETBRANCH -u SYSTEM_PULLREQUEST_TARGETBRANCHNAME ${envs[@]+"${envs[@]}"} bash scripts/check-comments.sh "$@" 2>&1)
  EC=$?
}
# BASE_REF from the environment outside CI
r4repo r4-env-bad violation
r4run BASE_REF=origin/main --
check 1 "$EC" "r4 BASE_REF control: a real remote-tracking base judges the diff ($OUT)"
r4run BASE_REF=HEAD --
check 2 "$EC" "r4 BASE_REF=HEAD is refused, not an empty diff ($OUT)"
has "BASE_REF=HEAD is refused" "$OUT" "r4 BASE_REF=HEAD: message names the cause"
r4run BASE_REF=main --
check 2 "$EC" "r4 BASE_REF=main (a local branch) is refused ($OUT)"
(cd "$d" && "${GIT[@]}" tag origin/main HEAD)
r4run BASE_REF=origin/main --
check 1 "$EC" "r4 BASE_REF=origin/main with a tag of that name at HEAD still judges the real base ($OUT)"
r4repo r4-env-ok clean
r4run BASE_REF=origin/main --
check 0 "$EC" "r4 BASE_REF clean control: a clean change passes ($OUT)"
# an argument base
r4repo r4-arg-bad violation
r4run -- origin/main
check 1 "$EC" "r4 argument control: origin/main judges the diff ($OUT)"
(cd "$d" && "${GIT[@]}" branch origin/main HEAD)
r4run -- refs/heads/origin/main
check 2 "$EC" "r4 argument refs/heads/origin/main is refused ($OUT)"
r4run -- main
check 2 "$EC" "r4 argument main (a local branch) is refused ($OUT)"
r4run -- HEAD
check 2 "$EC" "r4 argument HEAD is refused ($OUT)"
r4run -- "$(cd "$d" && git rev-parse main)"
check 2 "$EC" "r4 argument bare sha is refused ($OUT)"
r4run -- origin/main
check 1 "$EC" "r4 argument origin/main with a local branch of that name still judges the real base ($OUT)"
r4repo r4-arg-ok clean
r4run -- origin/main
check 0 "$EC" "r4 argument clean control: a clean change passes ($OUT)"
# a non-main target with a tag of the same name at HEAD
r4repo r4-dev-bad violation
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/develop main && "${GIT[@]}" tag origin/develop HEAD)
r4run CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=develop --
check 1 "$EC" "r4 CI target develop: the tag origin/develop at HEAD does not empty the diff ($OUT)"
r4run CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=develop -- origin/develop
check 1 "$EC" "r4 CI argument origin/develop: the tag at HEAD does not empty the diff ($OUT)"
r4run CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=develop BASE_REF=develop --
check 1 "$EC" "r4 CI BASE_REF equal to the target develop judges the real base ($OUT)"
r4repo r4-dev-ok clean
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/develop main && "${GIT[@]}" tag origin/develop HEAD)
r4run CI=true GITHUB_ACTIONS=true GITHUB_BASE_REF=develop --
check 0 "$EC" "r4 CI target develop clean control: a clean change passes ($OUT)"
# a remote-tracking ref written by hand at HEAD
d=$T/r4-forged
repo "$d"
mkdir -p "$d/src"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
cp "$FIX/ts/trailing.bad.ts" "$d/src/a.ts"
commit_all "$d" first
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD)
r4run --
check 1 "$EC" "r4 a ref written at HEAD does not empty the diff: the whole content is judged ($OUT)"
has "judged as new" "$OUT" "r4 a ref written at HEAD: the report says the whole content is judged"
d=$T/r4-forged-ok
repo "$d"
mkdir -p "$d/src"
(cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
printf 'export const a = 1;\n' > "$d/src/a.ts"
commit_all "$d" first
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD)
r4run --
check 0 "$EC" "r4 a ref written at HEAD, clean content: passes (control) ($OUT)"

# ---- an explicit base at HEAD, outside CI, is judged as the whole content (fail closed).
echo "progress: explicit base at HEAD"
r5head() { # r5head <name> <bad|ok>: one commit on main, origin/main written at HEAD
  d=$T/$1
  repo "$d"
  mkdir -p "$d/src"
  (cd "$d" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
  if [ "$2" = bad ]; then cp "$FIX/ts/trailing.bad.ts" "$d/src/a.ts"; else printf 'export const a = 1;\n' > "$d/src/a.ts"; fi
  commit_all "$d" first
  (cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD)
}
r5head r5-env-bad bad
r4run BASE_REF=origin/main --
check 1 "$EC" "r5 BASE_REF=origin/main at HEAD: the whole content is judged, not an empty diff ($OUT)"
has "stands at HEAD" "$OUT" "r5 BASE_REF at HEAD: the report names the cause"
r5head r5-env-ok ok
r4run BASE_REF=origin/main --
check 0 "$EC" "r5 BASE_REF at HEAD, clean content: passes (control) ($OUT)"
r5head r5-arg-bad bad
r4run -- origin/main
check 1 "$EC" "r5 argument origin/main at HEAD: the whole content is judged, not an empty diff ($OUT)"
has "stands at HEAD" "$OUT" "r5 argument at HEAD: the report names the cause"
r5head r5-arg-ok ok
r4run -- origin/main
check 0 "$EC" "r5 argument at HEAD, clean content: passes (control) ($OUT)"
has "check-comments: whole content: " "$OUT" "r5 argument at HEAD: the report line says whole content"
lacks "first push:" "$OUT" "r5 argument at HEAD: the report line does not call it a first push"
r5head r5-arg-real bad
(cd "$d" && "${GIT[@]}" update-ref -d refs/remotes/origin/main && printf 'export const b = 1;\n' > src/b.ts)
commit_all "$d" second
(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD~1)
r4run -- origin/main
check 0 "$EC" "r5 control: an argument at a real older base judges only the new commit ($OUT)"

# Helper probes: a reader is needed only when the --all paths or the diff hold a file of its language; a missing, empty or linked reader that a scan needs exits 2.
cc_tree() { CPT="$T/probe-$1"; rm -rf "$CPT"; mkdir -p "$CPT/scripts" "$CPT/proj"; cp "$SHARED/template/scripts/check-comments."* "$CPT/scripts/"; cp "$SHARED/template/scripts/lib.sh" "$PYREADER" "$CPT/scripts/"; }
cc_run() { COUT=$(cd "$CPT/proj" && bash "$CPT/scripts/check-comments.sh" --root "$CPT/proj" --all "$@" 2>&1); CEC=$?; }
cc_proj() { rm -rf "$CPT/proj"; mkdir -p "$CPT/proj"; }
# a: a Python-only scan passes without the TypeScript reader.
cc_tree a; cc_proj; printf 'A = 1\n' > "$CPT/proj/a.py"; rm -f "$CPT/scripts/check-comments.mjs"; cc_run a.py
check 0 "$CEC" "probe a: Python-only scan passes with check-comments.mjs removed ($COUT)"
# b: a TypeScript-only scan passes without the Python reader.
cc_tree b; cc_proj; printf 'export const a = 1;\n' > "$CPT/proj/a.ts"; rm -f "$CPT/scripts/check-comments.py"; cc_run a.ts
check 0 "$CEC" "probe b: TypeScript-only scan passes with check-comments.py removed ($COUT)"
# c: a TypeScript scan with its reader missing, empty or linked exits 2 and names it.
cc_tree c; cc_proj; printf 'export const a = 1;\n' > "$CPT/proj/a.ts"; rm -f "$CPT/scripts/check-comments.mjs"; cc_run a.ts
check 2 "$CEC" "probe c: TypeScript scan with check-comments.mjs missing exits 2 ($COUT)"; has "check-comments.mjs is missing" "$COUT" "probe c: the message names the missing reader"
cc_tree c2; cc_proj; printf 'export const a = 1;\n' > "$CPT/proj/a.ts"; : > "$CPT/scripts/check-comments.mjs"; cc_run a.ts
check 2 "$CEC" "probe c2: TypeScript scan with an empty check-comments.mjs exits 2 ($COUT)"; has "holds no content" "$COUT" "probe c2: the message names the empty reader"
# d: a Python scan with its reader missing exits 2 and names it.
cc_tree d; cc_proj; printf 'A = 1\n' > "$CPT/proj/a.py"; rm -f "$CPT/scripts/check-comments.py"; cc_run a.py
check 2 "$CEC" "probe d: Python scan with check-comments.py missing exits 2 ($COUT)"; has "check-comments.py is missing" "$COUT" "probe d: the message names the missing reader"
# e: a mixed scan with either reader missing exits 2.
cc_tree e; cc_proj; printf 'export const a = 1;\n' > "$CPT/proj/a.ts"; printf 'A = 1\n' > "$CPT/proj/a.py"; rm -f "$CPT/scripts/check-comments.mjs"; cc_run a.ts a.py
check 2 "$CEC" "probe e: mixed scan with check-comments.mjs missing exits 2 ($COUT)"
cc_tree e2; cc_proj; printf 'export const a = 1;\n' > "$CPT/proj/a.ts"; printf 'A = 1\n' > "$CPT/proj/a.py"; rm -f "$CPT/scripts/check-comments.py"; cc_run a.ts a.py
check 2 "$CEC" "probe e2: mixed scan with check-comments.py missing exits 2 ($COUT)"
# f: a TypeScript scan with one Python file in a nested folder and the Python reader missing exits 2.
cc_tree f; cc_proj; printf 'export const a = 1;\n' > "$CPT/proj/a.ts"; mkdir -p "$CPT/proj/pkg/tool"; printf 'A = 1\n' > "$CPT/proj/pkg/tool/b.py"; rm -f "$CPT/scripts/check-comments.py"; cc_run a.ts pkg/tool/b.py
check 2 "$CEC" "probe f: TypeScript scan with a nested Python file and check-comments.py missing exits 2 ($COUT)"; has "check-comments.py is missing" "$COUT" "probe f: the message names the missing reader"

# Base-diff probes: the Python reader ships on every stack, and a seeded file equal to its table row is left out of a base diff.
bd_repo() { # bd_repo <dir> <stack> — a base commit with only .gitignore, then the seeded scripts on top
  repo "$1" "$2"
  cp "$PYREADER" "$1/scripts/"
  mkdir -p "$1/src"
  (cd "$1" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main && "${GIT[@]}" add .gitignore && "${GIT[@]}" commit -q -m base && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD)
}
for st in nextjs vite-react nestjs; do
  d=$T/bd-c1-$st
  bd_repo "$d" "$st"
  printf 'A = 1\n' > "$d/scripts/tool.py"
  commit_all "$d" head
  gate_diff "$d" origin/main
  check 0 "$EC" "c1/c2 $st: a pristine seeded Python script and a clean project script pass ($OUT)"
  lacks "is missing" "$OUT" "c1/c2 $st: no missing-reader message"
  lacks "scripts/check-comments.py" "$OUT" "c1/c2 $st: the pristine seeded script is not judged"
done
d=$T/bd-c3
bd_repo "$d" fastapi
printf 'def f():\n    return 1  # trailing note\n' > "$d/src/bad.py"
commit_all "$d" head
gate_diff "$d" origin/main
check 1 "$EC" "c3 fastapi base diff: a bad project file fails ($OUT)"
has "src/bad.py" "$OUT" "c3: the project file is named"
lacks "scripts/check-comments.py" "$OUT" "c3: the pristine seeded script is not judged"
d=$T/bd-c4
bd_repo "$d" fastapi
printf 'x = 1  # trailing note\n' >> "$d/scripts/check-comments.py"
commit_all "$d" head
gate_diff "$d" origin/main
check 1 "$EC" "c4: a seeded script edited by one line fails ($OUT)"
has "scripts/check-comments.py:" "$OUT" "c4: the edited seeded script is judged in full"
d=$T/bd-c5
bd_repo "$d" nextjs
printf 'A = 1\n' > "$d/scripts/tool.py"
rm -f "$d/scripts/check-comments.py"
commit_all "$d" head
gate_diff "$d" origin/main
check 2 "$EC" "c5 nextjs: Python file in the diff and the reader deleted exits 2 ($OUT)"
has "check-comments.py is missing" "$OUT" "c5: the message names the missing reader"

# Comments baseline at adopt: whole content fails only beyond the recorded per-file counts. Probe numbers follow the threat model of the change that added it.
cb_repo() { # cb_repo <dir>: a committed stock create-next-app config pair plus the baseline scripts, no remote base
  repo "$1"
  cp "$SHARED/template/scripts/gate-baseline.sh" "$1/scripts/"
  seed_manifest "$1" nextjs
  mkdir -p "$1/src"
  printf 'import { defineConfig, globalIgnores } from "eslint/config";\n\nconst eslintConfig = defineConfig([\n  // Override default ignores of eslint-config-next.\n  globalIgnores([\n    // Default ignores of eslint-config-next:\n    ".next/**",\n  ]),\n]);\n\nexport default eslintConfig;\n' > "$1/eslint.config.mjs"
  printf 'import type { NextConfig } from "next";\n\nconst nextConfig: NextConfig = {\n  /* config options here */\n};\n\nexport default nextConfig;\n' > "$1/next.config.ts"
  printf 'export const a = 1;\n' > "$1/src/clean.ts"
  (cd "$1" && "${GIT[@]}" init -q . && "${GIT[@]}" checkout -q -b main)
  commit_all "$1" first
}
cb() { OUT=$(cd "$1" && "${CLEAN_ENV[@]}" bash scripts/gate-baseline.sh "${@:2}" 2>&1); EC=$?; }
CBL=.claude/gate-baseline.txt
BAD='export const z = 1; // bad trailing'

d=$T/cb-4
cb_repo "$d"
fpush "$d"
check 1 "$EC" "probe4: no baseline file plus findings fails ($OUT)"
has "eslint.config.mjs:" "$OUT" "probe4: the stock eslint config has findings"
has "next.config.ts:" "$OUT" "probe4: the stock next config has findings"

d=$T/cb-1
cb_repo "$d"
cb "$d" run record comments
check 0 "$EC" "probe1: adoption records the comments gate ($OUT)"
has "comments recorded" "$OUT" "probe1: the record line"
has "comments	eslint.config.mjs	2" "$(cat "$d/$CBL")" "probe1: eslint config count"
has "comments	next.config.ts	1" "$(cat "$d/$CBL")" "probe1: next config count"
commit_all "$d" adopt
fpush "$d"
check 0 "$EC" "probe1: recorded findings pass the first push ($OUT)"
has "within the recorded baseline" "$OUT" "probe1: the pass says why"
cp "$d/$CBL" "$T/cb.base"
printf '%s\n' "$BAD" >> "$d/next.config.ts"
fpush "$d"
check 1 "$EC" "probe2: one new comment in a recorded file fails ($OUT)"
has "NEW comments: next.config.ts: 2 finding(s), baseline 1" "$OUT" "probe2: the file and counts are named"
cb "$d" run record comments
check 1 "$EC" "probe8: record on a higher count is refused ($OUT)"
check "$(cat "$T/cb.base")" "$(cat "$d/$CBL")" "probe8: the file is unchanged"
(cd "$d" && "${GIT[@]}" checkout -q -- next.config.ts)
printf '%s\n' "$BAD" > "$d/src/new.ts"
fpush "$d"
check 1 "$EC" "probe3: a new comment in an unrecorded file fails ($OUT)"
has "NEW comments: src/new.ts: 1 finding(s), baseline 0" "$OUT" "probe3: the file is named"
printf 'src/new.ts\n' > "$T/cb.seed"
fpush "$d" GB_SEEDED="$T/cb.seed"
check 1 "$EC" "probe11: an inherited GB_SEEDED does not cover a new comment ($OUT)"
rm "$d/src/new.ts"

for bad in 'not a baseline' '# templatecentral gate baseline v2'; do
  printf '%s\ncomments\tnext.config.ts\t1\n' "$bad" > "$d/$CBL"
  fpush "$d"
  check 2 "$EC" "probe5: a corrupt or non-v3 baseline exits 2 ($bad: $OUT)"
done
cp "$T/cb.base" "$d/$CBL"
mv "$d/scripts/gate-baseline.sh" "$T/cb.gb"
fpush "$d"
check 2 "$EC" "probe5: a baseline with no gate-baseline.sh exits 2 ($OUT)"
printf 'exit 127\n' > "$d/scripts/gate-baseline.sh"
fpush "$d"
check 2 "$EC" "probe6: a crashed gate-baseline.sh exits 2 ($OUT)"
: > "$d/scripts/gate-baseline.sh"
fpush "$d"
check 2 "$EC" "probe12: a gate-baseline.sh that exits 0 silently exits 2 ($OUT)"
has "without its verdict line" "$OUT" "probe12: the report says why"
cp "$T/cb.gb" "$d/scripts/gate-baseline.sh"

cp "$d/scripts/check-comments.mjs" "$T/cb.mjs"
printf 'process.exit(2);\n' > "$d/scripts/check-comments.mjs"
fpush "$d"
check 2 "$EC" "probe6: a crashed reader exits 2 despite the baseline ($OUT)"
cp "$T/cb.mjs" "$d/scripts/check-comments.mjs"
cp "$d/scripts/check-comments.sh" "$T/cb.sh"
printf 'exit 2\n' > "$d/scripts/check-comments.sh"
cb "$d" run record comments
check 1 "$EC" "probe6: recording with a crashed check-comments.sh fails ($OUT)"
has "comments: the script command exited 2" "$OUT" "probe6: the exit code is named"
check "$(cat "$T/cb.base")" "$(cat "$d/$CBL")" "probe6: nothing is written"
printf 'exit 1\n' > "$d/scripts/check-comments.sh"
cb "$d" run record comments
check 1 "$EC" "probe6: an exit 1 with no finding line fails ($OUT)"
cp "$T/cb.sh" "$d/scripts/check-comments.sh"

(cd "$d" && "${GIT[@]}" update-ref refs/remotes/origin/main HEAD)
printf '%s\n' "$BAD" >> "$d/next.config.ts"
commit_all "$d" change
gate_diff "$d" origin/main
check 1 "$EC" "probe7: base-ref mode judges a changed line in a baselined file ($OUT)"
lacks "within the recorded baseline" "$OUT" "probe7: the baseline is not consulted"
printf 'comments\teslint.config.mjs\t2\ncomments\tnext.config.ts\t2\n' | { head -n 1 "$T/cb.base"; cat; } > "$d/$CBL"
commit_all "$d" raise
cb "$d" growth HEAD~1
check 1 "$EC" "probe9: growth flags a raised count ($OUT)"
has "comments next.config.ts (1 -> 2)" "$OUT" "probe9: the entry is named"

d=$T/cb-10
cb_repo "$d"
cb "$d" run record comments
printf 'export default {};\n' > "$d/next.config.ts"
commit_all "$d" fix
cb "$d" run prune comments
check 0 "$EC" "probe10: prune runs ($OUT)"
lacks "next.config.ts" "$(cat "$d/$CBL")" "probe10: the fixed file is dropped"
has "comments	eslint.config.mjs	2" "$(cat "$d/$CBL")" "probe10: the other count stays"

# More than the report cap: recording and judging read every finding, not the printed ones.
d=$T/cb-cap
cb_repo "$d"
for n in $(seq 1 40); do printf 'export const v%s = 1; // note %s\n' "$n" "$n"; done > "$d/src/many.ts"
commit_all "$d" many
cb "$d" run record comments
has "comments	src/many.ts	40" "$(cat "$d/$CBL")" "cap: every finding is recorded"
fpush "$d"
check 0 "$EC" "cap: more findings than the report cap still pass within the count ($OUT)"

echo "seeded-comments.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
