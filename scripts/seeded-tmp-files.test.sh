#!/usr/bin/env bash
# scripts/seeded-tmp-files.test.sh — no seeded script creates a temporary file in the current folder, and the seeded prettier ignore list skips the temp file pnpm itself writes.
# Why: the parallel pre-push jobs share the project root. A temp file in the root is seen by a parallel `prettier --check .`, which fails with ENOENT when the file is gone before it is read. pnpm audit and pnpm licenses write such a file (_tmp_<pid>_<hex>) that no script can move, so the ignore entry covers that one.
# The scan reads the text of every seeded shell, JavaScript and Python file: a mktemp with a template that is not anchored at a variable or an absolute path creates the file in the current folder.
# Will not catch: a file made some other way (a redirect to a relative name). Those are rare and show up as a flaky pre-push, which the live scaffold proofs run.
# Usage: bash scripts/seeded-tmp-files.test.sh
set -uo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SC="$REPO_ROOT/skills/scaffold"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-tmp-files.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check > /dev/null || { echo "seeded-tmp-files.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-tmp.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# scan <file...>: prints file:line for each mktemp whose template is a bare relative name (a letter, dot or underscore first), so the file lands in the current folder.
scan() {
  python3 -I - "$@" << 'PY'
import re, sys
pat = re.compile(r"""\bmktemp\s+(?:-[A-Za-z-]+\s+)*(["']?)([A-Za-z._][^\s"')`;|&]*X{3,}[^\s"')`;|&]*)""")
for f in sys.argv[1:]:
    for n, line in enumerate(open(f, errors="replace"), 1):
        if line.lstrip().startswith("#"):
            continue
        if pat.search(line):
            print(f"{f}:{n}: {line.strip()[:120]}")
PY
}

# Negative control: the scan finds a relative template and passes an anchored one.
# shellcheck disable=SC2016
printf 'x=$(mktemp work.XXXXXX)\ny=$(mktemp -d "${TMPDIR:-/tmp}/ok.XXXXXX")\nz=$(mktemp "$dir/ok.XXXXXX")\nw=$(mktemp -d ./rel.XXXXXX)\n' > "$T/probe.sh"
GOT=$(scan "$T/probe.sh")
check "1" "$(printf '%s\n' "$GOT" | grep -c 'work.XXXXXX')" "control: a bare relative template is flagged"
check "0" "$(printf '%s\n' "$GOT" | grep -c 'ok.XXXXXX')" "control: a TMPDIR or variable template is not flagged"

FILES=()
while IFS= read -r f; do FILES+=("$f"); done < <(find "$SC" -type f \( -name '*.sh' -o -name '*.mjs' -o -name '*.cjs' -o -name '*.py' \) -not -path '*/node_modules/*')
BAD=$(scan "${FILES[@]}")
check "" "$BAD" "no seeded file makes a temp file in the current folder"

# The pnpm temp file: every stack that runs prettier ignores it.
for s in nextjs nestjs vite-react; do
  grep -qx '_tmp_\*' "$SC/$s/template/.prettierignore"; check 0 "$?" "$s .prettierignore ignores pnpm's _tmp_* temp file"
done

echo "seeded-tmp-files.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
