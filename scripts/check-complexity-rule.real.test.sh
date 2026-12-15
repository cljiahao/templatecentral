#!/usr/bin/env bash
# Real-tool test for skills/migrate/general/check-complexity-rule.sh: scaffolds each stack, installs its real eslint or ruff, and runs the check against the scaffolded config.
# The offline stub test cannot show that the seeded config itself passes the check (it ignores seeded helpers) or that real eslint and ruff refuse the probe.
# Per stack: pristine scaffold passes (exit 0), and the same scaffold with the limit raised to 25 is refused (exit 1).
# Without network or tools a stack prints SKIPPED:; under CI (CI set or --require) a skip is a failure.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=scripts/pnpm-install-retry.sh
source "$ROOT/scripts/pnpm-install-retry.sh" || { echo "check-complexity-rule.real.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }
SHARED="$ROOT/skills/scaffold/shared"
CHECK="$ROOT/skills/migrate/general/check-complexity-rule.sh"
REQUIRE=0
[ "${1-}" = "--require" ] && REQUIRE=1
[ -n "${CI-}" ] && REQUIRE=1
STACKS="nextjs nestjs vite-react fastapi"
[ -n "${CX_REAL_STACKS-}" ] && STACKS=$CX_REAL_STACKS
T=$(mktemp -d "${TMPDIR:-/tmp}/cxreal.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "${T:?}"' EXIT
fail=0
ok() { echo "ok   $1"; }
bad() { echo "FAIL $1"; fail=1; }
skip() { # skip <stack> <why>: a failure when a skip is not allowed
  if [ "$REQUIRE" = 1 ]; then bad "$1: $2 (a skip is a failure under CI)"; else echo "SKIPPED: $1: $2"; fi
}
gitc() { git -C "$1" -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t "${@:2}"; }
scaffold() { # scaffold <stack> <dir>
  local st=$1 p=$2 part
  mkdir -p "$p"
  for part in stack base agents settings late; do TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$p" >/dev/null 2>&1 || return 1; done
  TC_STACK=$st TC_PART=ci TC_CI=github bash "$SHARED/tc-copy.sh" "$p" >/dev/null 2>&1 || return 1
  TC_STACK=$st TC_PART=manifest bash "$SHARED/tc-copy.sh" "$p" >/dev/null 2>&1 || return 1
  git -C "$p" init -q && gitc "$p" add -A && gitc "$p" commit -q -m scaffold
}
runcheck() { # runcheck <dir>: sets out and rc
  out=$(bash "$CHECK" "$1" 2>&1); rc=$?
}
# The sed patterns match the exact seeded formatting ("'error', 15]" and "max-complexity = 15"). A reformatted config leaves the file unchanged, the weakened run then still passes the check, and the revert-proof case below fails: update the pattern with the config.
weaken() { # weaken <stack> <dir>: raises the limit to 25 in the stack's own config
  case "$1" in
    fastapi) sed -i.bak 's/^max-complexity = 15$/max-complexity = 25/' "$2/pyproject.toml" && rm -f "$2/pyproject.toml.bak" ;;
    *) sed -i.bak "s/'sonarjs\/cognitive-complexity': \['error', 15\]/'sonarjs\/cognitive-complexity': ['error', 25]/" "$2/eslint.config.mjs" && rm -f "$2/eslint.config.mjs.bak" ;;
  esac
}
for st in $STACKS; do
  echo "# $st"
  d="$T/$st"
  if ! scaffold "$st" "$d"; then bad "$st: scaffold failed"; continue; fi
  if [ "$st" = fastapi ]; then
    command -v python3 >/dev/null 2>&1 || { skip "$st" "python3 missing"; continue; }
    if ! { python3 -m venv "$d/.venv" && "$d/.venv/bin/pip" install -q "$(grep -m1 '^ruff' "$d/requirements-dev.txt")"; } >"$T/$st.log" 2>&1; then skip "$st" "ruff install failed ($(tail -1 "$T/$st.log"))"; continue; fi
  else
    command -v pnpm >/dev/null 2>&1 || { skip "$st" "pnpm missing"; continue; }
    if ! (cd "$d" && pnpm_install_retry --ignore-scripts --store-dir "$T/pnpm-store" >"$T/$st.log" 2>&1); then skip "$st" "pnpm install failed ($(grep -v "^\s*$" "$T/$st.log" | tail -3 | tr "\n" " "))"; continue; fi
  fi
  runcheck "$d"
  if [ "$rc" = 0 ]; then ok "$st: pristine scaffold passes the real check"; else bad "$st: pristine scaffold refused (exit $rc): $out"; fi
  case "$out" in *"refused"*) ok "$st: verdict says the probe was refused" ;; *) bad "$st: no refusal in the verdict: $out" ;; esac
  if [ "$st" != fastapi ]; then
    # a tracked root CommonJS config: the probe must parse under the commonjs sourceType, and the real eslint decides
    printf 'module.exports = { plugins: {} };\n' >"$d/postcss.config.cjs"; gitc "$d" add -A
    runcheck "$d"
    if [ "$rc" = 0 ]; then ok "$st: a clean project with a root postcss.config.cjs passes"; else bad "$st: root .cjs config refused (exit $rc): $out"; fi
    # revert proof, vite-react only (its eslint config lints .cjs as commonjs; the other stacks parse export in any file): a probe that starts with export cannot be parsed in a .cjs file
    sed 's/\\nfunction tcComplexityProbe/\\nexport function tcComplexityProbe/' "$CHECK" >"$T/mut-export.sh"
    if [ "$st" != vite-react ]; then :; elif cmp -s "$CHECK" "$T/mut-export.sh"; then bad "$st: export mutant equals the script"; else
      out=$(bash "$T/mut-export.sh" "$d" 2>&1); rc=$?
      case "$out" in *"could not parse postcss.config.cjs"*) ok "$st: revert proof: an export probe cannot be parsed in the .cjs config" ;; *) bad "$st: export probe was not rejected as a parse error (exit $rc): $out" ;; esac
    fi
    gitc "$d" rm -q -f postcss.config.cjs
  fi
  weaken "$st" "$d"; gitc "$d" add -A
  runcheck "$d"
  if [ "$rc" = 1 ]; then ok "$st: limit 25 is refused by the real tool"; else bad "$st: limit 25 not refused (exit $rc): $out"; fi
done
if [ "$fail" = 0 ]; then echo "ALL OK"; else echo "FAILED"; fi
exit "$fail"
