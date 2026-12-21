#!/usr/bin/env bash
# Assertion check (file name kept for adopted projects; gate name duplicate-tests): check-duplicate-tests.sh [project-dir]. Offline and read-only; nothing installed, no network.
# Standard enforced: every test asserts something. Reads every test file of the project (Vitest/Jest-style TS/JS, pytest and unittest)
#   with a real parser (typescript from the project's own node_modules for TS/JS, python ast for Python).
# TS/JS (fails): every Vitest/Jest-style test with a body needs an expect(...), assert or should call: a call whose chain starts at
#   expect, assert, expectTypeOf, assertType or fail, holds assert, expect or should, or ends in a name starting expect or assert (expectValid,
#   assertOk, supertest .expect); expect.assertions counts. A call to a function of the same file holding such a call counts, one level deep;
#   an imported helper counts only by that name rule. it.todo and tests without a body are skipped; skipped tests with a body are checked.
# Python (fails): every pytest or unittest test needs accepted assertion evidence in its body. Tests are: a def or
#   async def named test*, at module level, in a Test* class or in a class with a base named *TestCase (a same-file class that has
#   one counts), also under if, try, with, for, while or match blocks; a test* name bound by a lambda, a call or another name, or
#   imported, is refused as unverifiable. Fix: assert on the result. The closed list of evidence: an assert statement that is not
#   constant (assert True, 1, a literal, a tuple, x or True, 1 == 1 or f() are not evidence); a with block on pytest.raises,
#   pytest.warns or pytest.deprecated_call; a call to pytest.fail or self.fail; self.assert* with a non-constant argument
#   (assertTrue and assertFalse: a first argument that is no tautology); a mock assert_called*, assert_any_call, assert_has_calls,
#   assert_not_called or assert_awaited* style call from the closed mock list; numpy or pandas testing.assert_*, also a name from
#   numpy.testing or pandas.testing; expect(...).to_* or not_to_* with expect from playwright; a call to a function of the same
#   file or of a conftest.py above it, or self.<method> of the same class or a same-file base, whose own body holds such evidence
#   (one level; a helper of a helper is not credited, and a helper name the test rebinds or takes as a parameter gets no credit).
#   Not evidence: print, pass, a bare call, an assert in a nested function or lambda, an imported helper, a self.assert_* method
#   with no evidence, an assert under if False or if TYPE_CHECKING, after return, raise, break, continue, pytest.skip, xfail, exit,
#   sys.exit, exit() or quit(), inside a try body whose handler is bare or catches Exception, BaseException or AssertionError
#   without a raise, or inside a with on suppress. Unsupported on purpose: r.raise_for_status(), the callable form
#   pytest.raises(E, f), a helper defined inside the test, raise AssertionError. Skipped and xfail tests are checked too. No
#   inline ignore, no config key and no exclude list; an unparsable file is exit 2. The strength of an assertion is not judged:
#   assert x == x passes.
# Will not catch: duplicate or near-duplicate tests (test bodies are no longer compared); a weak assertion; an assertion two helper calls deep.
# A case that passes a named handler the same file does not define (it('a', handler)) is counted and gets a NOTE.
# Known limit: test files inside a nested git repository or submodule are not checked; a NOTE names each outermost such folder.
# Files: in a git work tree, what git tracks plus what it does not ignore; elsewhere everything but node_modules and virtual
#   environments, with a NOTE that build output was not filtered.
# Exit 0 clean (or an empty project that declares no tests), 1 findings, 2 cannot run (missing node, python3 or
#   typescript, unparsable file, a file name with a tab or newline, a declared test script or config with no test file found,
#   TS/JS or Python test files that hold no recognised test case).
# There is no inline ignore and no environment switch; the only way to stop the check is to not run it.
# Not caught: a developer editing outside git or hooks on their own machine and never opening a pull request; git commit --no-verify locally; a hand-made push to a host with no CI; test files in a language this gate does not read.
set -uo pipefail
export LC_ALL=C

# Folders never read at any depth, plus any folder holding a pyvenv.cfg. In a git work tree git ignore rules drop build output too.
SKIP_ANY='node_modules .git .venv venv __pycache__ site-packages .mypy_cache .pytest_cache .ruff_cache'

die() {
  printf 'check-duplicate-tests: %s\n' "$1" >&2
  exit 2
}
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-duplicate-tests: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-duplicate-tests: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

# 0 when the file has a line matching the pattern, 1 when none does, and a read error stops the run.
file_has() {
  local frc=0
  grep -E "$1" "$2" > /dev/null || frc=$?
  [ "$frc" -le 1 ] || die "cannot read $2"
  return "$frc"
}

[ "$#" -le 1 ] || die "one project folder at most"
HERE=$(cd "$(dirname "$0")" 2> /dev/null && pwd) || die "cannot find the script folder"
TARGET=${1:-$HERE/..}
[ -d "$TARGET" ] || die "not a folder: $TARGET"
root=$(cd "$TARGET" 2> /dev/null && pwd -P) || die "cannot enter $TARGET"

for tool in awk find mktemp rm sort; do
  command -v "$tool" > /dev/null 2>&1 || die "missing tool: $tool"
done

wd=
trap '[ -z "$wd" ] || rm -rf "$wd"' EXIT
wd=$(mktemp -d "${TMPDIR:-/tmp}/duplicate-tests.XXXXXX") || die "cannot create a temporary folder (mktemp failed)"
[ -d "$wd" ] || die "cannot create a temporary folder (mktemp returned no folder)"

prune_args=()
first=1
for d in $SKIP_ANY; do
  if [ "$first" -eq 1 ]; then first=0; else prune_args+=(-o); fi
  prune_args+=(-name "$d")
done

find "$root" \( -name node_modules -o -name .git \) -prune -o -name pyvenv.cfg -type f -print > "$wd/venvs" 2> /dev/null || die "cannot walk $root"
root_real=$(cd "$root" && pwd -P) || die "cannot resolve $root"

# Test files (regular files and symlinks), NUL-separated: two lists, one per language.
find "$root" \( "${prune_args[@]}" \) -prune -o \( -type f -o -type l \) \( \
  -name '*.test.ts' -o -name '*.test.tsx' -o -name '*.test.js' -o -name '*.test.jsx' -o -name '*.test.mjs' -o -name '*.test.cjs' -o -name '*.test.mts' -o -name '*.test.cts' \
  -o -name '*.spec.ts' -o -name '*.spec.tsx' -o -name '*.spec.js' -o -name '*.spec.jsx' -o -name '*.spec.mjs' -o -name '*.spec.cjs' -o -name '*.spec.mts' -o -name '*.spec.cts' \
  -o -name '*-test.ts' -o -name '*-test.tsx' -o -name '*-test.js' -o -name '*-test.jsx' -o -name '*-test.mjs' -o -name '*-test.cjs' -o -name '*-test.mts' -o -name '*-test.cts' \
  -o -name '*-spec.ts' -o -name '*-spec.tsx' -o -name '*-spec.js' -o -name '*-spec.jsx' -o -name '*-spec.mjs' -o -name '*-spec.cjs' -o -name '*-spec.mts' -o -name '*-spec.cts' \
  -o -name '*.cy.ts' -o -name '*.cy.tsx' -o -name '*.cy.js' -o -name '*.cy.jsx' -o -name '*.cy.mjs' -o -name '*.test-d.ts' -o -name '*.test-d.tsx' \
  -o -path '*/__tests__/*.ts' -o -path '*/__tests__/*.tsx' -o -path '*/__tests__/*.js' -o -path '*/__tests__/*.jsx' -o -path '*/__tests__/*.mjs' -o -path '*/__tests__/*.cjs' -o -path '*/__tests__/*.mts' -o -path '*/__tests__/*.cts' \
  \) -print0 2> /dev/null | sort -z > "$wd/ts.raw" || die "cannot walk $root"
find "$root" \( "${prune_args[@]}" \) -prune -o \( -type f -o -type l \) \( -name 'test*.py' -o -name '*_test.py' \) -print0 2> /dev/null | sort -z > "$wd/py.raw" || die "cannot walk $root"

# resolve_link <path>: prints the final target of a symlink chain, or nothing when it dangles.
resolve_link() {
  local p=$1 t n=0
  while [ -L "$p" ]; do
    n=$((n + 1))
    [ "$n" -le 20 ] || return 0
    t=$(readlink "$p") || return 0
    case "$t" in /*) p=$t ;; *) p=${p%/*}/$t ;; esac
  done
  [ -f "$p" ] || return 0
  printf '%s/%s\n' "$(cd "${p%/*}" 2> /dev/null && pwd -P)" "${p##*/}"
}

# filter_list <raw> <out>: drops files under a virtual environment and, in a git work tree, files git does not list
# (ignored build output), in one pass over both lists with no process per file. Adds the count git dropped to ndropped.
# A name with a tab or newline would break the tab-separated records: that stops the run.
filter_list() {
  local f dir skip v before after nn nsum=0
  while IFS= read -r -d '' f; do
    case "$f" in
      *$'\t'* | *$'\n'*) die "a test file name holds a tab or newline: rename it ($(printf '%s' "$f" | tr '\t\n' '??'))" ;;
    esac
    skip=0
    while IFS= read -r v; do
      dir=${v%/*}
      case "$f" in "$dir"/*) skip=1 ;; esac
    done < "$wd/venvs"
    [ "$skip" -eq 1 ] || printf '%s\n' "$f"
  done < "$1" > "$wd/cand"
  if [ "$in_git" -eq 1 ]; then
    while IFS= read -r v; do
      dir=${v%/.git}
      if ! nn=$(TC_PREFIX="$dir/" awk 'BEGIN { p = ENVIRON["TC_PREFIX"]; n = length(p) } substr($0, 1, n) == p { c++ } END { print c + 0 }' "$wd/cand"); then die "awk failed counting the test files under a nested git repository, so nothing was checked"; fi
      nsum=$((nsum + nn))
      [ "$nn" -eq 0 ] || printf '%s\t%s\n' "${dir#"$root"/}" "$nn" >> "$wd/nested.cnt"
    done < "$wd/nested.dirs"
    if ! before=$(awk 'END { print NR }' "$wd/cand"); then die "awk failed counting the candidate test files, so nothing was checked"; fi
    TC_ROOT_PREFIX="$root/" awk 'BEGIN { pre = ENVIRON["TC_ROOT_PREFIX"]; n = length(pre) }
      NR == FNR { g[$0] = 1; next }
      substr($0, 1, n) == pre && (substr($0, n + 1) in g) { print }' "$wd/gitlist" "$wd/cand" > "$wd/cand.git" || die "cannot compare the file list with git's"
    if ! after=$(awk 'END { print NR }' "$wd/cand.git"); then die "awk failed counting the git-listed test files, so nothing was checked"; fi
    ndropped=$((ndropped + before - after - nsum))
    tr '\n' '\0' < "$wd/cand.git" > "$2"
  else
    tr '\n' '\0' < "$wd/cand" > "$2"
  fi
}

# drop_links <filtered> <out>: drops unusable symlinks and links to a file already listed, writes root-relative NUL-separated names.
drop_links() {
  local f target
  : > "$2"
  while IFS= read -r -d '' f; do
    if [ -L "$f" ]; then
      target=$(resolve_link "$f")
      case "$target" in
        "$root_real"/*) ;;
        *)
          die "${f#"$root"/} is a symlink to a file outside the project or to nothing, so its tests cannot be read. Fix: replace it with the file itself or remove it."
          ;;
      esac
      if grep -Fxq -- "$target" "$wd/real"; then continue; fi
    fi
    printf '%s\0' "${f#"$root"/}" >> "$2"
  done < "$1"
}

# declared_tests: prints what declares tests (a package.json test script, a vitest or jest config, a pytest config), or nothing.
declared_tests() {
  local f found=
  while IFS= read -r f; do
    case "${f##*/}" in
      package.json) file_has '"test(:[^"]*)?"[[:space:]]*:' "$f" && found="$found ${f#"$root"/}" ;;
      pyproject.toml) file_has '^\[tool\.pytest' "$f" && found="$found ${f#"$root"/}" ;;
      setup.cfg | tox.ini) file_has '^\[(tool:)?pytest\]' "$f" && found="$found ${f#"$root"/}" ;;
      *) found="$found ${f#"$root"/}" ;;
    esac
  done < <(find "$root" \( "${prune_args[@]}" \) -prune -o -type f \( -name package.json -o -name 'vitest.config.*' -o -name 'jest.config.*' -o -name pytest.ini -o -name pyproject.toml -o -name setup.cfg -o -name tox.ini \) -print 2> /dev/null | sort)
  printf '%s' "${found# }"
}

# Inside a git work tree the file list is what git tracks plus what it does not ignore, so build output drops out.
: > "$wd/notes"
in_git=0
ndropped=0
: > "$wd/nested.dirs"
: > "$wd/nested.cnt"
gitrc=1
gitout=
if command -v git > /dev/null 2>&1; then
  gitout=$(git -C "$root" rev-parse --is-inside-work-tree 2> "$wd/git.err")
  gitrc=$?
  # Only "not a git repository" with no GIT_DIR set means a plain folder; any other failure (a broken GIT_DIR, unsafe
  # ownership, a corrupt repository) stops the run instead of falling back to reading everything.
  if [ "$gitrc" -ne 0 ] && { [ -n "${GIT_DIR:-}" ] || ! grep -q 'not a git repository' "$wd/git.err"; }; then
    die "git could not tell whether $root is a work tree ($(head -n 1 "$wd/git.err")): fix the git setup or unset GIT_DIR, then run again"
  fi
  # A .git entry that git cannot open (a corrupt HEAD) reads as "not a git repository", so look for one on the way up.
  if [ "$gitrc" -ne 0 ]; then
    up=$root
    while :; do
      if [ -e "$up/.git" ]; then
        die "$up/.git exists but git cannot open it ($(head -n 1 "$wd/git.err")): repair the repository, then run again"
      fi
      [ "$up" != / ] || break
      up=${up%/*}
      [ -n "$up" ] || up=/
    done
  fi
fi
if [ "$gitrc" -eq 0 ] && [ "$gitout" = true ]; then
  in_git=1
  # Only the outermost nested repository counts: one inside another is already under it.
  find "$root" -mindepth 2 -name node_modules -prune -o -name .git -print 2> /dev/null | sort \
    | awk '{ d[NR] = $0 } END { for (i = 1; i <= NR; i++) { keep = 1; for (j = 1; j <= NR; j++) if (j != i) { p = substr(d[j], 1, length(d[j]) - 4); if (substr(d[i], 1, length(p)) == p) keep = 0 } if (keep) print d[i] } }' > "$wd/nested.dirs" || die "cannot walk $root"
  git -C "$root" ls-files -z -co --exclude-standard > "$wd/gitlist.z" || die "cannot list the files of the git work tree $root (git ls-files failed, see the message above)"
  tr '\0' '\n' < "$wd/gitlist.z" > "$wd/gitlist" || die "cannot read the file list of the git work tree $root"
else
  printf 'NOTE build output was not filtered because the project is not a git repository: compiled copies of tests are read too.\n' >> "$wd/notes"
fi
filter_list "$wd/ts.raw" "$wd/ts.kept"
filter_list "$wd/py.raw" "$wd/py.kept"
awk -F '\t' '{ c[$1] += $2; if (!($1 in o)) { o[$1] = ++n; k[n] = $1 } } END { for (i = 1; i <= n; i++) printf "NOTE %s: nested git repository, %d test files under it were not checked (git lists only the outer repository); run the check inside it.\n", k[i], c[k[i]] }' "$wd/nested.cnt" >> "$wd/notes"
# Paths of the regular test files first, so a symlink to one of them is skipped, not compared with itself.
: > "$wd/real"
for kept in "$wd/ts.kept" "$wd/py.kept"; do
  while IFS= read -r -d '' f; do
    [ ! -L "$f" ] || continue
    printf '%s/%s\n' "$(cd "${f%/*}" 2> /dev/null && pwd -P)" "${f##*/}" >> "$wd/real"
  done < "$kept"
done
drop_links "$wd/ts.kept" "$wd/ts.list"
drop_links "$wd/py.kept" "$wd/py.list"

: > "$wd/records"
: > "$wd/assertless"
assert_rc=0
if [ ! -s "$wd/ts.list" ] && [ ! -s "$wd/py.list" ]; then
  cat "$wd/notes"
  if [ "$ndropped" -gt 0 ]; then
    die "$ndropped test files were found but every one is ignored by git (a .gitignore, .git/info/exclude or global core.excludesFile rule, such as *.test.ts, is the cause): the check would pass without reading anything; remove that ignore rule for the test files"
  fi
  declared=$(declared_tests)
  if [ -n "$declared" ]; then
    die "no test files found, but the project declares tests ($declared): searched $root for *.test.*, *.spec.*, *-test.*, *-spec.*, *.cy.ts(x), *.test-d.ts, __tests__/*, test*.py and *_test.py, skipping $SKIP_ANY (and, in a git work tree, files git ignores); move the tests under a searched name or fix the layout"
  fi
  printf 'check-duplicate-tests: nothing to check, no test files and no declared test script or config\n'
  exit 0
fi

if [ -s "$wd/ts.list" ]; then
  need_helper "$HERE/duplicate-tests-ts.mjs"
  command -v node > /dev/null 2>&1 || die "node is missing but the project has TS/JS test files: install Node.js (see .nvmrc or package.json engines) and run again"
  node "$HERE/duplicate-tests-ts.mjs" "$root" "$wd/ts.list" >> "$wd/records" || die "the TypeScript scan failed (see above); fix that first"
fi
if [ -s "$wd/py.list" ]; then
  need_helper "$HERE/assertless_tests_py.py"
  py=python3
  command -v "$py" > /dev/null 2>&1 || die "python3 is missing but the project has Python test files: install Python 3 and run again"
  # Exit 1 is findings, any other failure stops the run.
  "$py" -I "$HERE/assertless_tests_py.py" "$root" "$wd/py.list" "$wd/py.cases" > "$wd/assertless" || assert_rc=$?
  case "$assert_rc" in 0 | 1) ;; *) die "the Python assertion scan failed (see above); fix that first" ;; esac
  if ! npy=$(awk 'NR == 1 { print $1 + 0 }' "$wd/py.cases"); then die "awk failed counting the Python test cases, so nothing was checked"; fi
  if [ "${npy:-0}" -eq 0 ]; then
    die "Python test files exist but hold no test case the check recognises: the check would pass without reading anything"
  fi
fi

# Records (TS/JS) are: kind (C has a body and an assertion, A no assertion, U unresolved handler, T no body), file, line.
# Findings go to stdout, FAIL lines first.
nts=0
if [ -s "$wd/ts.list" ]; then
  if ! nts=$(awk 'END { print NR }' "$wd/records"); then die "awk failed counting the test cases, so nothing was checked"; fi
  if [ "$nts" -eq 0 ]; then
    die "test files exist but hold no test case the check recognises: the check would pass without reading anything"
  fi
fi
awk -F '\t' '
  $1 == "T" { next }
  $1 == "U" { printf "NOTE %s:%s: the case passes a named handler that is not defined in this file; counted, not read.\n", $2, $3; next }
  $1 == "A" {
    printf "FAIL %s:%s: test has no assertion on a result. Fix: assert on the result (expect(...), assert.*, expect.assertions), or call a same-file helper that does.\n", $2, $3
    fails++
  }
  END { exit fails > 0 ? 1 : 0 }
' "$wd/records" > "$wd/out"
rc=$?
case "$rc" in 0 | 1) ;; *) die "internal failure while reading the test cases" ;; esac
cat "$wd/notes" "$wd/out" | sort -s -k1,1
cat "$wd/assertless"
[ "$assert_rc" -eq 0 ] || rc=1
if [ "$rc" -eq 0 ]; then
  printf 'check-duplicate-tests: ok, every test asserts something\n'
fi
exit "$rc"
