#!/usr/bin/env bash
# scripts/seeded-format.test.sh — every seeded .mjs, .cjs, .js, .json and .md file that a TypeScript scaffold's `prettier --check` can see is already clean under that stack's own prettier config.
# A file that is not clean makes `prettier --check .` fail in a new project, or makes `prettier --write` rewrite a hash-guarded harness file that the integrity check then reports as modified.
# The scaffold's own .prettierignore lists the gate helpers, but an adopted project keeps its own ignore file, so this test drops that "Seeded gate helpers" block and still requires those files to be clean.
# Files the ignore file keeps out for another reason (governance markdown, .claude/, lefthook.yml) stay out, as in a real scaffold. The seeded set is read from template.manifest.
# Needs node and npm and the public registry (prettier at the versions in versions.txt); no key. A missing tool fails the test; ALLOW_SKIP_REAL=1 skips it with a SKIPPED: line.
# Usage: bash scripts/seeded-format.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
COPY="$SH/tc-copy.sh"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-format.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-format.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

for tool in node npm; do
  if ! command -v "$tool" > /dev/null 2>&1; then
    if [[ "${ALLOW_SKIP_REAL:-}" == "1" ]]; then
      echo "SKIPPED: $tool is not installed, so the seeded files were NOT checked with prettier (ALLOW_SKIP_REAL=1)."
      exit 0
    fi
    echo "FAIL: $tool is not installed, so prettier cannot run. Install it, or set ALLOW_SKIP_REAL=1 to skip on purpose."
    exit 1
  fi
done

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-fmt.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# The pinned versions come from versions.txt, so the test follows the scaffold.
ver() { awk -v n="$1" '$1 == "npm" && $2 == n { print $3 }' "$SH/versions.txt"; }
mkdir -p "$T/tools"
printf '{"name":"tools","private":true}\n' > "$T/tools/package.json"
if ! (cd "$T/tools" && npm install --no-audit --no-fund --ignore-scripts --cache "$T/npm-cache" \
  "prettier@$(ver prettier)" "prettier-plugin-organize-imports@$(ver prettier-plugin-organize-imports)" \
  "prettier-plugin-tailwindcss@$(ver prettier-plugin-tailwindcss)" typescript > "$T/install.log" 2>&1); then
  echo "FAIL: could not install prettier ($(tail -n 3 "$T/install.log" | tr '\n' ' '))"
  exit 1
fi
PRETTIER="$T/tools/node_modules/.bin/prettier"

# seeded_paths: the project paths of the seeded files of the checked kinds, from the manifest. A file that carries a __TC_ placeholder is filled in and formatted by the scaffold itself, so it is left out.
seeded_paths() {
  awk '!/^#/ && NF && $3 == "-" { print $1 }' "$SH/template.manifest" \
    | grep -E '^(template|template-ts|template-settings-ts|template-late)/' \
    | sed -e 's|^[^/]*/||' -e 's|\.tmpl$||' \
    | grep -E '\.(mjs|cjs|js|json|md)$'
}
# scaffold <stack> <dir>: the real copy route, then the stack's own prettier files.
scaffold() {
  mkdir -p "$2"
  for part in base stack agents; do
    TC_STACK="$1" TC_PART="$part" bash "$COPY" "$2" > /dev/null 2>&1 || return 1
  done
  [[ -f "$2/AGENTS.md" ]] || printf '# AGENTS\n' > "$2/AGENTS.md"
  for part in settings late; do
    TC_STACK="$1" TC_PART="$part" bash "$COPY" "$2" > /dev/null 2>&1 || return 1
  done
}

PATHS=$(seeded_paths)
has "scripts/check-comments.mjs" "$PATHS" "the seeded set holds the gate helpers"
has "docs/harness.md" "$PATHS" "the seeded set holds docs/harness.md"

for stack in nestjs nextjs vite-react; do
  D="$T/$stack"
  if ! scaffold "$stack" "$D"; then
    FAIL=$((FAIL + 1))
    echo "FAIL: $stack scaffold copy failed"
    continue
  fi
  ln -s "$T/tools/node_modules" "$D/node_modules"
  # the adopted-project view: the stack's ignore file without the block that hides the seeded gate helpers
  awk '/^# Seeded gate helpers/ { skip = 1; next } skip && /^[^#[:space:]]/ { next } { skip = 0; print }' "$D/.prettierignore" > "$D/.prettierignore.adopted"
  for helper in check-comments.mjs eslint-effective.mjs check-exclude-reasons.mjs duplicate-tests-ts.mjs; do
    if grep -qx "scripts/$helper" "$D/.prettierignore.adopted"; then FAIL=$((FAIL + 1)); echo "FAIL: $stack ignore view still hides scripts/$helper"; fi
  done
  files=()
  while IFS= read -r p; do
    [[ -f "$D/$p" ]] && files+=("$p")
  done <<< "$PATHS"
  out=$(cd "$D" && "$PRETTIER" --ignore-path .prettierignore.adopted --check "${files[@]}" 2>&1)
  rc=$?
  # on a failure show prettier's own output (both streams) and the list of files it would change, so a run that broke names its cause
  if [[ "$rc" -ne 0 ]]; then
    named=$(printf '%s\n' "$out" | head -40 | tr '\n' '|')
    listed=$(cd "$D" && "$PRETTIER" --ignore-path .prettierignore.adopted --list-different "${files[@]}" 2>&1 | head -20 | tr '\n' ' ')
  else
    named=""
    listed=""
  fi
  check 0 "$rc" "$stack: every seeded .mjs .cjs .js .json .md file the scaffold's prettier sees is clean (prettier output: ${named:-none}; files it would change: ${listed:-none}; exit $rc)"
  # control: the same run does fail on a file that is not clean, and sees the helper through the ignore view
  cp "$D/scripts/check-comments.mjs" "$T/$stack.keep"
  printf 'const   x  =  "a" ;\n' >> "$D/scripts/check-comments.mjs"
  out=$(cd "$D" && "$PRETTIER" --ignore-path .prettierignore.adopted --check scripts/check-comments.mjs 2>&1)
  rc=$?
  check 1 "$rc" "control: $stack check fails for a helper made unclean"
  cp "$T/$stack.keep" "$D/scripts/check-comments.mjs"
  printf 'const   x  =  "a" ;\n' >> "$D/scripts/check-comments.mjs"
  out=$(cd "$D" && "$PRETTIER" --ignore-path .prettierignore --list-different scripts/check-comments.mjs 2>&1)
  check "" "$out" "control: $stack own ignore file hides an unclean helper, so only the adopted-project view proves it"
  cp "$T/$stack.keep" "$D/scripts/check-comments.mjs"
done

echo "seeded-format.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
