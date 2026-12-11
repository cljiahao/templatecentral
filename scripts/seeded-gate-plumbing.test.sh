#!/usr/bin/env bash
# scripts/seeded-gate-plumbing.test.sh — tests for the plumbing of the seeded scripts/check-duplicate-tests.sh (the assertless gate):
# fail-closed paths, git file lists, nested repositories, awk failures, helper presence and run time.
# The assertion rule has its own test file. Here a "dirty" test is one with no assertion and a "clean" one asserts.
# The TS/JS side needs typescript. TC_TEST_TYPESCRIPT_DIR names a typescript folder; otherwise the exact version pinned
# in skills/scaffold/shared/versions.txt is installed once into $TMPDIR/tc-test-typescript-<version> and reused.
# Usage: bash scripts/seeded-gate-plumbing.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRIPTS="$REPO_ROOT/skills/scaffold/shared/template/scripts"
VERSIONS="$REPO_ROOT/skills/scaffold/shared/versions.txt"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-gate-plumbing.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-gate-plumbing.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/plumbing.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
# The helpers live in the per-stack trees: a union folder holds every reader, so a probe can remove one from a copy.
UNION="$T/scripts-union"; mkdir -p "$UNION"; cp "$SCRIPTS"/* "$REPO_ROOT/skills/scaffold/shared/template-ts/scripts/"* "$REPO_ROOT/skills/scaffold/shared/template-py/scripts/"* "$UNION/" || exit 2
SCRIPTS=$UNION
CHECK="$SCRIPTS/check-duplicate-tests.sh"

find_typescript() {
  local want cache
  if [ -n "${TC_TEST_TYPESCRIPT_DIR:-}" ]; then
    [ -f "$TC_TEST_TYPESCRIPT_DIR/package.json" ] || return 1
    printf '%s\n' "$TC_TEST_TYPESCRIPT_DIR"
    return 0
  fi
  want=$(awk '$1 == "npm" && $2 == "typescript" { v = $3; sub(/^[^0-9]*/, "", v); print v; exit }' "$VERSIONS")
  [ -n "$want" ] || return 1
  cache="${TMPDIR:-/tmp}/tc-test-typescript-$want"
  if ! grep -q "\"version\": \"$want\"" "$cache/node_modules/typescript/package.json" 2> /dev/null; then
    command -v npm > /dev/null 2>&1 || return 1
    mkdir -p "$cache"
    printf '{"name":"tc-test-typescript","private":true}\n' > "$cache/package.json"
    (cd "$cache" && npm install --no-audit --no-fund --silent --cache "$cache/npmcache" "typescript@$want" > /dev/null 2>&1) || return 1
    grep -q "\"version\": \"$want\"" "$cache/node_modules/typescript/package.json" 2> /dev/null || return 1
  fi
  printf '%s\n' "$cache/node_modules/typescript"
}
TSDIR=$(find_typescript) || {
  echo "FAIL: no typescript package: set TC_TEST_TYPESCRIPT_DIR to a typescript folder, or allow the pinned npm install"
  exit 1
}

newp() { # newp — empty git project with typescript installed; sets P.
  P=$(mktemp -d "$T/p.XXXXXX")
  git init -q "$P"
  mkdir -p "$P/node_modules"
  ln -s "$TSDIR" "$P/node_modules/typescript"
}
ts_ok() { # ts_ok <file> — a TS test that asserts
  mkdir -p "${1%/*}"
  printf "import { expect, it } from 'vitest';\nimport { f } from './f';\nit('x', () => {\n  const r = f(1);\n  expect(r.a).toBe(2);\n});\n" > "$1"
}
ts_bad() { # ts_bad <file> — a TS test with no assertion
  mkdir -p "${1%/*}"
  printf "import { it } from 'vitest';\nimport { f } from './f';\nit('x', () => {\n  const r = f(1);\n});\n" > "$1"
}
py_ok() { # py_ok <file> — a Python test that asserts
  mkdir -p "${1%/*}"
  printf "from f import f\n\n\ndef test_x():\n    r = f(1)\n    assert r.a == 2\n" > "$1"
}
py_bad() { # py_bad <file> — a Python test with no assertion
  mkdir -p "${1%/*}"
  printf "from f import f\n\n\ndef test_x():\n    r = f(1)\n" > "$1"
}
verdict() { # verdict <want-exit> <description> — runs the check on $P; sets OUT and EC
  OUT=$(bash "$CHECK" "$P" 2>&1)
  EC=$?
  check "$1" "$EC" "$2: exit"
}

# Projects with no tests, skipped folders and virtual environments.
P=$(mktemp -d "$T/p.XXXXXX")
mkdir -p "$P/src"
printf 'export const a = 1;\n' > "$P/src/a.ts"
verdict 0 "empty project"
has "nothing to check" "$OUT" "empty project: says so"
newp
printf 'dist\n.claude\n' > "$P/.gitignore"
ts_ok "$P/a.test.ts"
mkdir -p "$P/node_modules/dep" "$P/dist" "$P/.venv" "$P/venv2/lib" "$P/.claude/.harness-base"
cp "$P/a.test.ts" "$P/node_modules/dep/x.test.ts"
ts_bad "$P/dist/y.test.ts"
ts_bad "$P/.claude/.harness-base/z.test.ts"
ts_bad "$P/node_modules/dep/w.test.ts"
printf 'home = /usr/bin\n' > "$P/venv2/pyvenv.cfg"
py_bad "$P/venv2/lib/test_a.py"
py_bad "$P/.venv/test_b.py"
verdict 0 "skipped folders"
lacks "FAIL" "$OUT" "skipped folders: no dirty file under node_modules, build output, virtual environments or harness copies is read"

# Fail closed: missing runtime, missing typescript, unparsable file, bad input.
BIN="$T/nobin"
mkdir -p "$BIN"
for tool in awk find mktemp rm sort dirname bash cat sed readlink grep tr; do
  ln -s "$(command -v "$tool")" "$BIN/$tool"
done
newp; ts_ok "$P/a.test.ts"
OUT=$(PATH="$BIN" "$(command -v bash)" "$CHECK" "$P" 2>&1)
check 2 "$?" "missing node: exit"
has "node is missing" "$OUT" "missing node: names the fix"
newp; py_ok "$P/test_a.py"
OUT=$(PATH="$BIN" "$(command -v bash)" "$CHECK" "$P" 2>&1)
check 2 "$?" "missing python3: exit"
has "python3 is missing" "$OUT" "missing python3: names the fix"
P=$(mktemp -d "$T/p.XXXXXX")
ts_ok "$P/a.test.ts"
verdict 2 "typescript not installed"
has "pnpm install" "$OUT" "typescript not installed: names the fix"
newp; ts_ok "$P/a.test.ts"
printf 'it("x", () => { const = ;\n' > "$P/broken.test.ts"
verdict 2 "unparsable TS file"
has "broken.test.ts:1: does not parse" "$OUT" "unparsable TS file: names the file"
newp; py_ok "$P/test_a.py"
printf 'def test_x(:\n' > "$P/test_broken.py"
verdict 2 "unparsable py file"
has "test_broken.py: does not parse" "$OUT" "unparsable py file: names the file"
OUT=$(bash "$CHECK" "$T/does-not-exist" 2>&1)
check 2 "$?" "missing folder: exit"

# No switch from inside the project: ignore comments and environment variables change nothing.
newp
printf "import { it } from 'vitest';\n// check-duplicate-tests-disable\n// eslint-disable-next-line\nit.skip('x', () => {\n  f(1);\n});\n" > "$P/a.test.ts"
OUT=$(SKIP_DUPLICATE_TESTS=1 DUPLICATE_TESTS_SKIP=1 CHECK_DUPLICATE_TESTS=0 bash "$CHECK" "$P" 2>&1)
check 1 "$?" "inline comment and environment variables do not switch the check off"

# Typescript resolution is bounded and checked.
P=$(mktemp -d "$T/p.XXXXXX")
mkdir -p "$P/parent/node_modules" "$P/parent/proj"
ln -s "$TSDIR" "$P/parent/node_modules/typescript"
ts_ok "$P/parent/proj/a.test.ts"
OUT=$(NODE_PATH="$P/parent/node_modules" bash "$CHECK" "$P/parent/proj" 2>&1)
check 2 "$?" "typescript only in a parent folder and NODE_PATH is not used: exit"
has "typescript not found under" "$OUT" "typescript only in a parent folder: names the fix"
newp; ts_ok "$P/a.test.ts"
rm "$P/node_modules/typescript"
mkdir -p "$P/node_modules/typescript"
printf '{"name":"typescript","version":"7.0.0"}\n' > "$P/node_modules/typescript/package.json"
printf 'module.exports = {};\n' > "$P/node_modules/typescript/index.js"
verdict 2 "unsupported typescript 7"
has "typescript 7.0.0" "$OUT" "unsupported typescript: names the version found"
has "5.x to 6.x" "$OUT" "unsupported typescript: names the supported range"
lacks "    at " "$OUT" "unsupported typescript: no stack trace"
lacks "TypeError" "$OUT" "unsupported typescript: no TypeError"
newp; ts_ok "$P/a.test.ts"
verdict 0 "pinned typescript works from a project node_modules"
OUT=$(CI=true GITHUB_ACTIONS=true bash "$CHECK" "$P" 2>&1)
check 0 "$?" "check ignores CI markers: exit"

# Python interpreter: a planted project .venv/bin/python3 is never run, and the version is named in parse errors.
newp; py_ok "$P/test_a.py"
mkdir -p "$P/.venv/bin"
printf '#!/bin/sh\ntouch "%s/used-venv-python"\nprintf "FAKE\\n"\nexit 0\n' "$T" > "$P/.venv/bin/python3"
chmod +x "$P/.venv/bin/python3"
verdict 0 "planted .venv python"
if [ -f "$T/used-venv-python" ]; then used=yes; else used=no; fi
check no "$used" "planted .venv/bin/python3 is never run"
newp; py_ok "$P/test_a.py"; printf 'def test_x(:\n' > "$P/test_broken.py"
PARSE_MSG=$(bash "$CHECK" "$P" 2>&1)
has "under Python 3" "$PARSE_MSG" "py parse error names the interpreter version"
has "put a newer python3 first on the path" "$PARSE_MSG" "py parse error: the fix names the python3 the gate resolves from the path"
lacks ".venv" "$PARSE_MSG" "py parse error: no project venv is named, the gate never uses one"

# Odd file names, symlinks, unreadable files, NUL bytes.
newp; ts_ok "$P/a.test.ts"
ts_ok "$P/a$(printf '\t')b.test.ts"
verdict 2 "tab in a test file name"
has "tab or newline" "$OUT" "tab in a test file name: names the problem"
newp; ts_ok "$P/a.test.ts"
ts_ok "$P/a
b.test.ts"
verdict 2 "newline in a test file name"
newp; ts_ok "$P/a.test.ts"
ln -s a.test.ts "$P/link.test.ts"
verdict 0 "symlink to a test file already read is not read twice"
newp; ts_ok "$P/a.test.ts"
ts_bad "$P/src/shared.ts"
ln -s src/shared.ts "$P/alias.test.ts"
verdict 1 "symlinked test file with an in-project target is followed"
has "alias.test.ts" "$OUT" "symlinked test file: reported under the link name"
newp; ts_ok "$P/a.test.ts"
ts_bad "$T/outside/o.ts"
ln -sf "$T/outside/o.ts" "$P/out.test.ts"
ln -s missing.ts "$P/dangling.test.ts"
verdict 2 "symlinks to outside the project or to nothing"
has "is a symlink to a file outside the project or to nothing, so its tests cannot be read" "$OUT" "symlink outside the project or dangling: names the file and the fix"
if [ "$(id -u)" -ne 0 ]; then
  newp; ts_ok "$P/a.test.ts"
  chmod 000 "$P/a.test.ts"
  verdict 2 "unreadable TS test file"
  has "cannot read a.test.ts" "$OUT" "unreadable TS test file: names the file"
  newp; py_ok "$P/test_a.py"
  chmod 000 "$P/test_a.py"
  verdict 2 "unreadable py test file"
  has "cannot read test_a.py" "$OUT" "unreadable py test file: names the file"
fi
newp; py_ok "$P/test_a.py"
printf 'def test_nul():\n    a = 1\0\n' > "$P/test_nul.py"
verdict 2 "NUL byte in a py file"
has "test_nul.py: does not parse" "$OUT" "NUL byte: names the file"
lacks "Traceback" "$OUT" "NUL byte: no traceback"

# Line splitting: only \n ends a line. Vertical tab, form feed and U+2028 inside strings must not shift the reported line.
newp
python3 - "$P" <<'PYEOF'
import sys
open(sys.argv[1] + "/test_a.py", "w", encoding="utf-8").write("from lib import compute\n\n\ndef test_one():\n    s = 'é\x0b\x0c  é'\n    compute(s, 'ü')\n")
PYEOF
verdict 1 "py odd line separators and non-ASCII text"
has "test_a.py:4: test test_one has no assertion on a result" "$OUT" "py odd line separators: the finding sits on the right line"

# Build-output and tool folder names are read like any folder when git lists them (and when it does not ignore them).
for d in env out build dist coverage; do
  newp
  ts_bad "$P/src/$d/a.test.ts"
  verdict 1 "ts dirty test under src/$d"
  has "src/$d/a.test.ts:3" "$OUT" "ts dirty test under src/$d: flagged"
  ts_ok "$P/src/$d/a.test.ts"
  verdict 0 "ts clean control under src/$d"
  newp
  py_bad "$P/src/$d/test_a.py"
  verdict 1 "py dirty test under src/$d"
  has "src/$d/test_a.py:4" "$OUT" "py dirty test under src/$d: flagged"
  py_ok "$P/src/$d/test_a.py"
  verdict 0 "py clean control under src/$d"
done
newp
printf 'env\ncoverage\n' > "$P/.gitignore"
ts_bad "$P/env/a.test.ts"
ts_bad "$P/coverage/a.test.ts"
ts_ok "$P/src/c.test.ts"
verdict 0 "env and coverage that git ignores are not read"
lacks "FAIL" "$OUT" "env and coverage that git ignores: nothing read"
newp
ts_bad "$P/src/vendor/node_modules/pkg/a.test.ts"
ts_ok "$P/src/c.test.ts"
verdict 0 "node_modules is skipped at any depth"
lacks "FAIL" "$OUT" "node_modules at depth: nothing read"

# Inside a git work tree the file list is what git tracks plus what it does not ignore.
newp
printf '{}\n' > "$P/src.json"
ts_bad "$P/src/build/a.test.ts"
git -C "$P" add -A
verdict 1 "ts tracked tests under src/build"
has "src/build/a.test.ts:3" "$OUT" "ts tracked tests: read"
lacks "not a git repository" "$OUT" "git work tree: no build-output note"
newp
printf '{}\n' > "$P/package.json"
printf 'dist\n' > "$P/.gitignore"
ts_bad "$P/dist/a.test.ts"
ts_ok "$P/src/c.test.ts"
verdict 0 "ts ignored dist copy of a dirty test"
lacks "FAIL" "$OUT" "ts ignored dist copy: only the source is read"
newp
printf '[project]\nname = "p"\n' > "$P/pyproject.toml"
printf 'build\n' > "$P/.gitignore"
py_bad "$P/build/test_a.py"
py_ok "$P/test_c.py"
verdict 0 "py ignored build copy of a dirty test"
lacks "FAIL" "$OUT" "py ignored build copy: only the source is read"
newp
rm -rf "$P/.git"
ts_ok "$P/a.test.ts"
verdict 0 "outside a git work tree"
has "NOTE build output was not filtered because the project is not a git repository" "$OUT" "outside a git work tree: names the gap"
newp
rm -rf "$P/.git"
printf '{}\n' > "$P/package.json"
ts_bad "$P/dist/a.test.ts"
verdict 1 "outside a git work tree, build output is read"

# A symlink to a test file that git ignores still counts once.
newp
printf 'dist\n' > "$P/.gitignore"
ts_bad "$P/dist/a.test.ts"
mkdir -p "$P/src"
ln -s ../dist/a.test.ts "$P/src/l.test.ts"
verdict 1 "symlink to an ignored dirty test file"
has "src/l.test.ts:3" "$OUT" "symlink to an ignored test file: the link is read"

# Test files inside a nested git repository are not checked, and the run says so.
newp
ts_ok "$P/a.test.ts"
ts_bad "$P/vendor/lib/b.test.ts"
ts_bad "$P/vendor/lib/c.test.ts"
git init -q "$P/vendor/lib"
verdict 0 "nested git repository holds dirty tests"
has "NOTE vendor/lib: nested git repository, 2 test files under it were not checked" "$OUT" "nested git repository: NOTE names the folder and the count"
rm -rf "$P/vendor/lib/.git"
verdict 1 "clean control: without the nested repository the dirty tests are found"
lacks "nested git repository" "$OUT" "no nested repository: no NOTE"
newp
ts_bad "$P/vendor/lib/b.test.ts"
git init -q "$P/vendor/lib"
verdict 0 "every test file in a nested repository"
has "nested git repository, 1 test files under it" "$OUT" "every test file in a nested repository: NOTE, not an ignore-rule failure"

# Nested repositories are counted once each, the outermost only.
newp
ts_ok "$P/a.test.ts"
ts_bad "$P/vendor/lib/b.test.ts"
ts_bad "$P/vendor/lib/inner/c.test.ts"
git init -q "$P/vendor/lib"
git init -q "$P/vendor/lib/inner"
verdict 0 "repository inside a nested repository"
has "NOTE vendor/lib: nested git repository, 2 test files under it were not checked" "$OUT" "nested in nested: counted once, under the outer one"
lacks "vendor/lib/inner:" "$OUT" "nested in nested: the inner repository has no NOTE of its own"

# A .git entry git cannot open stops the run; a plain folder is still read.
newp
ts_bad "$P/a.test.ts"
printf 'garbage\n' > "$P/.git/HEAD"
verdict 2 "corrupt .git/HEAD"
has "git cannot open it" "$OUT" "corrupt .git/HEAD: names the cause"
printf 'ref: refs/heads/main\n' > "$P/.git/HEAD"
verdict 1 "clean control: a repaired HEAD reads the files again"

# An awk that fails in a command substitution must stop the run (exit 2 with a message), never read as "nothing to check".
# The stub runs the real awk unless a call holds TC_FAIL_SUB in an argument and its last argument ends with TC_FAIL_SUFFIX.
STUB=$T/awkstub
mkdir -p "$STUB"
REAL_AWK=$(command -v awk)
printf '%s\n' "$REAL_AWK" > "$STUB/real"
cat > "$STUB/awk" << 'STUB'
#!/bin/sh
if [ -n "${TC_FAIL_SUB:-}" ]; then
  hit=0
  last=''
  for a in "$@"; do case "$a" in *"$TC_FAIL_SUB"*) hit=1 ;; esac; last=$a; done
  case "$last" in *"$TC_FAIL_SUFFIX") [ "$hit" -eq 0 ] || { echo "stub awk: forced failure" >&2; exit 3; } ;; esac
fi
real=$(cat "$(dirname "$0")/real")
exec "$real" "$@"
STUB
chmod +x "$STUB/awk"
stub_run() { # stub_run <sub> <suffix> — the check on $P with the stub awk first on PATH
  OUT=$(PATH="$STUB:$PATH" TC_FAIL_SUB="$1" TC_FAIL_SUFFIX="$2" bash "$CHECK" "$P" 2>&1)
  EC=$?
}
newp
ts_ok "$P/a.test.ts"
stub_run "" ""
check 0 "$EC" "stub awk armed with nothing: clean control passes"
stub_run "print NR" "/cand"
check 2 "$EC" "awk failing on the candidate count: exit 2"
has "awk failed counting the candidate test files" "$OUT" "awk failing on the candidate count: message"
stub_run "print NR" "/cand.git"
check 2 "$EC" "awk failing on the git-listed count: exit 2"
has "awk failed counting the git-listed test files" "$OUT" "awk failing on the git-listed count: message"
stub_run "print NR" "/records"
check 2 "$EC" "awk failing on the test case count: exit 2"
has "awk failed counting the test cases" "$OUT" "awk failing on the test case count: message"
newp
py_ok "$P/test_a.py"
stub_run "print \$1 + 0" "/py.cases"
check 2 "$EC" "awk failing on the Python case count: exit 2"
has "awk failed counting the Python test cases" "$OUT" "awk failing on the Python case count: message"
newp
ts_ok "$P/a.test.ts"
ts_bad "$P/vendor/lib/b.test.ts"
git init -q "$P/vendor/lib"
stub_run "" ""
check 0 "$EC" "stub awk, nested repository: clean control passes"
stub_run "TC_PREFIX" "/cand"
check 2 "$EC" "awk failing on the nested repository count: exit 2"
has "awk failed counting the test files under a nested git repository" "$OUT" "awk failing on the nested repository count: message"

# A corrupt index stops the run instead of reading nothing.
newp
ts_bad "$P/a.test.ts"
git -C "$P" add -A
printf 'junk' > "$P/.git/index"
verdict 2 "corrupt .git/index"
has "cannot list the files of the git work tree" "$OUT" "corrupt .git/index: names the cause"
rm -f "$P/.git/index"
verdict 1 "clean control: without the index the files are listed and the dirty test found"

# git failing for another reason than "not a git repository" stops the run.
newp
ts_bad "$P/a.test.ts"
OUT=$(GIT_DIR="$T/no-such-git-dir" bash "$CHECK" "$P" 2>&1)
check 2 "$?" "broken GIT_DIR: exit"
has "git could not tell whether" "$OUT" "broken GIT_DIR: names the cause"
rm -rf "$P/.git"
verdict 1 "clean control: a plain folder without git is still read"

# A project path that is a symlink is followed.
newp
ts_bad "$P/a.test.ts"
ln -s "$P" "$T/linked-project"
OUT=$(bash "$CHECK" "$T/linked-project" 2>&1)
check 1 "$?" "symlinked project path: dirty test found"
has "has no assertion on a result" "$OUT" "symlinked project path: reads the tests"
verdict 1 "symlinked project path: real path gives the same answer"

# Test files that exist but are all ignored by git stop the run.
newp
ts_bad "$P/a.test.ts"
ts_bad "$P/b.test.ts"
printf '*.test.ts\n' > "$P/.git/info/exclude"
verdict 2 "every test file ignored by git"
has "2 test files were found but every one is ignored by git" "$OUT" "every test file ignored: names the cause and the count"
rm -f "$P/.git/info/exclude"
verdict 1 "clean control: nothing ignored, dirty tests found"
ts_ok "$P/c.test.ts"
printf 'a.test.ts\nb.test.ts\n' > "$P/.git/info/exclude"
verdict 0 "clean control: some test files ignored, one still read"

# The Python version message, through an interpreter that reports an old version.
newp
py_ok "$P/test_a.py"
mkdir -p "$T/oldpy"
cat > "$T/oldpy/python3" <<'STUB'
#!/bin/sh
if [ "$1" = -I ]; then shift; fi
exec "$TC_REAL_PY" -I -c 'import runpy, sys; sys.version_info = (3, 7, 0, "final", 0); sys.argv = sys.argv[1:]; runpy.run_path(sys.argv[0], run_name="__main__")' "$@"
STUB
chmod +x "$T/oldpy/python3"
OUT=$(TC_REAL_PY="$(command -v python3)" PATH="$T/oldpy:$PATH" bash "$CHECK" "$P" 2>&1)
check 2 "$?" "old python interpreter: exit"
has "is too old: this check needs python 3.8 or newer; install a newer Python 3 on the path" "$OUT" "old python interpreter: message says what to do"

# A PYTHONPATH module or sitecustomize must not change the result (clean control: same run without them).
newp
py_bad "$P/test_a.py"
verdict 1 "python env control: dirty test found"
mkdir -p "$T/pp"
printf 'import sys\nsys.exit(0)\n' > "$T/pp/sitecustomize.py"
printf 'import sys\nsys.exit(0)\n' > "$T/pp/ast.py"
OUT=$(PYTHONPATH="$T/pp" bash "$CHECK" "$P" 2>&1)
check 1 "$?" "planted PYTHONPATH sitecustomize and ast module do not change the verdict"
printf 'import sys\nsys.exit(0)\n' > "$T/pp/startup.py"
OUT=$(PYTHONSTARTUP="$T/pp/startup.py" bash "$CHECK" "$P" 2>&1)
check 1 "$?" "planted PYTHONSTARTUP does not change the verdict"

# A failing git ls-files fails the gate, never an empty list.
newp
ts_bad "$P/a.test.ts"
git -C "$P" add -A
verdict 1 "git ls-files control: dirty test found"
printf 'garbage' > "$P/.git/index"
verdict 2 "corrupted git index: the gate fails closed"

# Timing: CPU time (user + system), not wall time. 2000 cases over 40 files, then 5000 cases in one file per language.
cpu() { # cpu <dir> — prints "user sys", output of the check in $T/time.out
  local TIMEFORMAT='%U %S'
  { time bash "$CHECK" "$1" > "$T/time.out" 2>&1; } 2>&1
}
under() { # under <seconds> <"user sys">
  printf '%s\n' "$2" | awk -v max="$1" '{ print ($1 + $2 < max) ? "yes" : "no" }'
}
# The git file list is intersected in one pass. Structural assertion: the number of
# external commands the check starts must not grow with the number of test files (shims count every start).
shim_count() { # shim_count <files> — prints the number of shimmed commands started on a project of that many test files
  local n=$1 tool real
  newp
  mkdir -p "$P/src" "$T/shims"
  rm -f "$T/shims/"* "$T/shim.count"
  : > "$T/shim.count"
  for tool in grep awk tr sort find readlink git cat head sed cut wc; do
    real=$(command -v "$tool") || continue
    printf '#!/bin/sh\necho x >> "%s"\nexec "%s" "$@"\n' "$T/shim.count" "$real" > "$T/shims/$tool"
    chmod +x "$T/shims/$tool"
  done
  awk -v n="$n" 'BEGIN { for (i = 1; i <= n; i++) { out = sprintf("%s/src/t%d.test.ts", ARGV[1], i); printf "import { expect, it } from \"vitest\";\nit(\"c\", () => {\n  expect(f%d(1)).toBe(%d);\n});\n", i, i > out; close(out) } }' "$P"
  OUT=$(PATH="$T/shims:$PATH" bash "$CHECK" "$P" 2>&1)
  has "ok, every test asserts something" "$OUT" "$n files: all read"
  awk 'END { print NR }' "$T/shim.count"
}
SMALL=$(shim_count 50)
LARGE=$(shim_count 400)
check "$SMALL" "$LARGE" "external commands started: 50 files $SMALL, 400 files $LARGE (must not grow with the file count)"
case "$SMALL" in '' | 0) FAIL=$((FAIL + 1)); echo "FAIL: shims counted nothing" ;; *) PASS=$((PASS + 1)) ;; esac

P=$(mktemp -d "$T/p.XXXXXX")
mkdir -p "$P/node_modules" "$P/pytests"
ln -s "$TSDIR" "$P/node_modules/typescript"
awk 'BEGIN {
  for (f = 1; f <= 20; f++) {
    out = sprintf("%s/f%02d.test.ts", ARGV[1], f)
    print "import { describe, expect, it } from \"vitest\";" > out
    print "describe(\"file " f "\", () => {" > out
    for (i = 1; i <= 50; i++) {
      printf "  it(\"case %d\", () => {\n    const r = compute%d_%d(%d, %d);\n    expect(r.total).toBe(%d);\n    expect(r.items.length).toBe(%d);\n  });\n", i, f, i, i, f, i + f, i * 3 > out
    }
    print "});" > out
    close(out)
  }
  for (f = 1; f <= 20; f++) {
    out = sprintf("%s/pytests/test_f%02d.py", ARGV[1], f)
    for (i = 1; i <= 50; i++) {
      printf "def test_case_%d():\n    r = compute_%d_%d(%d, %d)\n    assert r.total == %d\n    assert len(r.items) == %d\n\n\n", i, f, i, i, f, i + f, i * 3 > out
    }
    close(out)
  }
}' "$P"
check 1000 "$(grep -c 'it("case' "$P"/f*.test.ts | awk -F: '{ s += $2 } END { print s }')" "timing fixture: TS cases"
check 1000 "$(grep -c '^def test_' "$P"/pytests/*.py | awk -F: '{ s += $2 } END { print s }')" "timing fixture: py cases"
CPU=$(cpu "$P")
check 0 "$(grep -c FAIL "$T/time.out")" "timing fixture: clean"
has "ok, every test asserts something" "$(cat "$T/time.out")" "timing fixture: all cases read"
check yes "$(under 5 "$CPU")" "2000 cases in 40 files take under 5 seconds of CPU time (user+sys: $CPU)"
echo "2000 cases, 40 files, CPU time (user sys): $CPU"
P=$(mktemp -d "$T/p.XXXXXX")
mkdir -p "$P/node_modules"
ln -s "$TSDIR" "$P/node_modules/typescript"
awk 'BEGIN {
  out = ARGV[1] "/big.test.ts"
  print "import { describe, expect, it } from \"vitest\";" > out
  print "describe(\"big\", () => {" > out
  for (i = 1; i <= 5000; i++) printf "  it(\"case %d\", () => {\n    const r = compute_%d(%d);\n    expect(r.total).toBe(%d);\n    expect(r.items.length).toBe(%d);\n  });\n", i, i, i, i + 1, i * 3 > out
  print "});" > out
  close(out)
  out = ARGV[1] "/test_big.py"
  for (i = 1; i <= 5000; i++) printf "def test_case_%d():\n    r = compute_%d(%d)\n    assert r.total == %d\n    assert len(r.items) == %d\n\n\n", i, i, i, i + 1, i * 3 > out
  close(out)
}' "$P"
mv "$P/test_big.py" "$T/test_big.py"
CPU=$(cpu "$P")
has "ok, every test asserts something" "$(cat "$T/time.out")" "5000 TS cases in one file: all read"
check yes "$(under 10 "$CPU")" "5000 TS cases in one file take under 10 seconds of CPU time (user+sys: $CPU)"
echo "5000 TS cases, one file, CPU time (user sys): $CPU"
rm "$P/big.test.ts"
mv "$T/test_big.py" "$P/test_big.py"
CPU=$(cpu "$P")
has "ok, every test asserts something" "$(cat "$T/time.out")" "5000 py cases in one file: all read"
check yes "$(under 10 "$CPU")" "5000 py cases in one file take under 10 seconds of CPU time (user+sys: $CPU)"
echo "5000 py cases, one file, CPU time (user sys): $CPU"

# Helper probes: each reader is needed only when the scan holds files of its language; a missing, empty or linked reader for a language that has files exits 2.
# probe_tree <name>: a copy of the real scripts folder that a probe may change; sets PT.
probe_tree() { PT="$T/probe-$1"; rm -rf "$PT"; mkdir -p "$PT"; cp -R "$SCRIPTS" "$PT/scripts"; }
# probe_run <project>: runs the copied gate on <project>; sets OUT and EC.
probe_run() { OUT=$(bash "$PT/scripts/check-duplicate-tests.sh" "$1" 2>&1); EC=$?; }
# a: a TypeScript-only project passes without the Python reader.
newp; ts_ok "$P/src/a.test.ts"; probe_tree a; rm -f "$PT/scripts/assertless_tests_py.py"
probe_run "$P"; check 0 "$EC" "probe a: TypeScript-only project passes with the Python reader removed ($OUT)"
# b: a Python-only project passes without the TypeScript reader.
newp; py_ok "$P/tests/test_a.py"; probe_tree b; rm -f "$PT/scripts/duplicate-tests-ts.mjs"
probe_run "$P"; check 0 "$EC" "probe b: Python-only project passes with duplicate-tests-ts.mjs removed ($OUT)"
# c: a TypeScript project with its reader missing, empty or linked exits 2 and says so.
newp; ts_ok "$P/src/a.test.ts"; probe_tree c; rm -f "$PT/scripts/duplicate-tests-ts.mjs"
probe_run "$P"; check 2 "$EC" "probe c: TypeScript project with duplicate-tests-ts.mjs missing exits 2 ($OUT)"; has "duplicate-tests-ts.mjs is missing" "$OUT" "probe c: the message names the missing reader"
probe_tree c2; : > "$PT/scripts/duplicate-tests-ts.mjs"
probe_run "$P"; check 2 "$EC" "probe c2: TypeScript project with an empty duplicate-tests-ts.mjs exits 2 ($OUT)"; has "holds no content" "$OUT" "probe c2: the message names the empty reader"
probe_tree c3; rm -f "$PT/scripts/duplicate-tests-ts.mjs"; ln -s "$SCRIPTS/duplicate-tests-ts.mjs" "$PT/scripts/duplicate-tests-ts.mjs"
probe_run "$P"; check 2 "$EC" "probe c3: TypeScript project with duplicate-tests-ts.mjs as a symlink exits 2 ($OUT)"; has "is a symlink" "$OUT" "probe c3: the message names the symlink"
# d: a Python project with the Python reader missing exits 2 and says so.
newp; py_ok "$P/tests/test_a.py"; probe_tree d; rm -f "$PT/scripts/assertless_tests_py.py"
probe_run "$P"; check 2 "$EC" "probe d: Python project with assertless_tests_py.py missing exits 2 ($OUT)"; has "assertless_tests_py.py is missing" "$OUT" "probe d: the message names the missing reader"
# e: a mixed project with either reader missing exits 2.
newp; ts_ok "$P/src/a.test.ts"; py_ok "$P/tests/test_a.py"; probe_tree e; rm -f "$PT/scripts/duplicate-tests-ts.mjs"
probe_run "$P"; check 2 "$EC" "probe e: mixed project with duplicate-tests-ts.mjs missing exits 2 ($OUT)"
probe_tree e2; rm -f "$PT/scripts/assertless_tests_py.py"
probe_run "$P"; check 2 "$EC" "probe e2: mixed project with assertless_tests_py.py missing exits 2 ($OUT)"
# f: a TypeScript-only project with one Python file in a nested folder and the Python reader missing exits 2.
newp; ts_ok "$P/src/a.test.ts"; py_ok "$P/packages/tool/tests/test_nested.py"; probe_tree f; rm -f "$PT/scripts/assertless_tests_py.py"
probe_run "$P"; check 2 "$EC" "probe f: TypeScript project with a nested Python test and assertless_tests_py.py missing exits 2 ($OUT)"; has "assertless_tests_py.py is missing" "$OUT" "probe f: the message names the missing reader"

echo "seeded-gate-plumbing: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
