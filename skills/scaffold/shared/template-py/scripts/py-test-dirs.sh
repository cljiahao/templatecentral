#!/usr/bin/env bash
# Prints the Python test folders of the project, for the lint and test steps of the verify gate: py-test-dirs.sh
# The folders come from the closed list test/, tests/ and src/tests/, never from input. Each one that exists must be a real folder
# (not a symlink, not a file) holding at least one test_*.py or *_test.py file that is a regular file. When several exist,
# all are printed (src/tests/ last). A folder deeper in src/, such as src/app/tests/, is not on the list. With neither, or a folder with no test file, nothing is printed and the exit status is 1 with one line
# naming the fix, so a gate cannot pass by running no tests.
set -uo pipefail
export LC_ALL=C

out=
for d in test tests src/tests; do
  if [ "${d#src/}" != "$d" ] && [ -L src ]; then
    echo "py-test-dirs: src is a symlink; replace it with a real folder." >&2
    exit 1
  fi
  if [ -L "$d" ]; then
    echo "py-test-dirs: $d is a symlink; replace it with a real folder of tests." >&2
    exit 1
  fi
  if [ ! -e "$d" ]; then continue; fi
  if [ ! -d "$d" ]; then
    echo "py-test-dirs: $d is not a folder; rename it and keep the tests in test/, tests/ or src/tests/." >&2
    exit 1
  fi
  found=$(find "$d" -type f \( -name 'test_*.py' -o -name '*_test.py' \) -print 2>/dev/null) || found=
  if [ -z "$found" ]; then
    echo "py-test-dirs: $d/ holds no test_*.py or *_test.py file; add tests there or remove the empty folder." >&2
    exit 1
  fi
  out="$out $d/"
done
if [ -z "$out" ]; then
  echo "py-test-dirs: no test/, tests/ or src/tests/ folder; create one with test_*.py files." >&2
  exit 1
fi
printf '%s\n' "${out# }"
