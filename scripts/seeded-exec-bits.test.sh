#!/usr/bin/env bash
# scripts/seeded-exec-bits.test.sh — a seeded file that is executable in the template is executable after the scaffold copy, and one that is not stays not executable.
# The scaffold route runs the real tc-copy.sh for every part on all four stacks and compares each file's mode with template.manifest (and the stack's own manifest).
# The refresh route (the new version beside an edited file) is covered by the refresh test.
# Usage: bash scripts/seeded-exec-bits.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
COPY="$SH/tc-copy.sh"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-exec-bits.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-exec-bits.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-exec.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

for stack in nestjs nextjs vite-react fastapi; do
  case "$stack" in fastapi) V=py ;; *) V=ts ;; esac
  D="$T/$stack"
  mkdir -p "$D"
  ok=1
  for part in base stack agents; do
    TC_STACK="$stack" TC_PART="$part" bash "$COPY" "$D" > /dev/null 2>&1 || ok=0
  done
  [[ -f "$D/AGENTS.md" ]] || printf '# AGENTS\n' > "$D/AGENTS.md"
  for part in settings late; do
    TC_STACK="$stack" TC_PART="$part" bash "$COPY" "$D" > /dev/null 2>&1 || ok=0
  done
  TC_STACK="$stack" TC_PART=ci TC_CI=github bash "$COPY" "$D" > /dev/null 2>&1 || ok=0
  check 1 "$ok" "$stack: every copy part succeeds"
  wrong=""
  nexec=0
  nplain=0
  while read -r path mode _; do
    case "$path" in
      template/* | template-"$V"/* | template-settings-"$V"/* | template-late/* | template-ci/github-"$V"/*) ;;
      *) continue ;;
    esac
    p=${path#*/}
    p=${p%.tmpl}
    [[ -f "$D/$p" ]] || continue
    if [[ "$mode" == 755 ]]; then
      nexec=$((nexec + 1))
      [[ -x "$D/$p" ]] || wrong="$wrong $p(lost x)"
    else
      nplain=$((nplain + 1))
      [[ ! -x "$D/$p" ]] || wrong="$wrong $p(gained x)"
    fi
  done < <(awk '!/^#/ && NF { print $1, $2 }' "$SH/template.manifest")
  check "" "$wrong" "$stack: every seeded file has its template mode"
  check 1 "$((nexec > 20))" "control: $stack has executable seeded files to check ($nexec)"
  check 1 "$((nplain > 20))" "control: $stack has non-executable seeded files to check ($nplain)"
done

echo "seeded-exec-bits.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
