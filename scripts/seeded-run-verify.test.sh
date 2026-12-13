#!/usr/bin/env bash
# scripts/seeded-run-verify.test.sh — the seeded pre-push verify (run-verify.sh) runs the static checks and the tests at the same time, fails when either fails, and stops the other part at once.
# Fixtures are throwaway folders with stub "pnpm" and check-affected-tests.sh scripts that sleep, print and exit with a chosen code.
# Usage: bash scripts/seeded-run-verify.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RV="$REPO_ROOT/skills/scaffold/shared/template/scripts/run-verify.sh"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-run-verify.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check >/dev/null || { echo "seeded-run-verify.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }
lacks() { if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-run-verify.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/scripts" "$T/bin"
cp "$RV" "$T/scripts/run-verify.sh"
# Stub tests: sleeps TSLEEP seconds, prints "tests-ran <stack> <remote>", exits TRC.
cat > "$T/scripts/check-affected-tests.sh" <<'STUB'
#!/usr/bin/env bash
sleep "${TSLEEP:-1}"
echo "tests-ran $1 $2"
[ -z "${TMARK:-}" ] || echo done > "$TMARK"
exit "${TRC:-0}"
STUB
# Stub pnpm: sleeps SSLEEP seconds, prints "static-ran", exits SRC.
cat > "$T/bin/pnpm" <<'STUB'
#!/usr/bin/env bash
sleep "${SSLEEP:-1}"
echo "static-ran $*"
exit "${SRC:-0}"
STUB
chmod +x "$T/bin/pnpm"
run() { OUT=$(cd "$T" && PATH="$T/bin:$PATH" bash scripts/run-verify.sh "$@" 2>&1); EC=$?; }
now() { python3 -c 'import time; print(time.time())'; }

# usage
run; check 1 "$EC" "no stack argument exits 1"
run java; check 1 "$EC" "an unknown stack exits 1"

# control: both parts pass, both run, the remote name reaches the tests
run ts origin; check 0 "$EC" "both parts pass: exit 0 ($OUT)"
has "static-ran run check" "$OUT" "control: the static part runs pnpm run check"
has "tests-ran ts origin" "$OUT" "control: the tests part runs with the stack and the remote"

# each part failing fails the run and the failed part's log is shown
SRC=1 run ts origin; check 1 "$EC" "a failing static part exits 1"
has "static checks FAILED" "$OUT" "a failing static part is named"
TRC=1 run ts origin; check 1 "$EC" "a failing tests part exits 1"
has "tests FAILED" "$OUT" "a failing tests part is named"
SRC=1 TRC=1 run ts origin; check 1 "$EC" "both parts failing exits 1"

# the parts overlap: two 3 s parts take about 3 s, not 6 s
s=$(now); SSLEEP=3 TSLEEP=3 run ts origin; e=$(now)
check 0 "$EC" "overlap control passes"
check 1 "$(python3 -c "print(1 if $e - $s < 5.5 else 0)")" "two 3 s parts finish in under 5.5 s, so they ran at the same time"

# fail fast: a failing static part stops a long test part, whose marker is never written
rm -f "$T/mark"; s=$(now); SRC=2 SSLEEP=1 TSLEEP=30 TMARK="$T/mark" run ts origin; e=$(now)
check 1 "$EC" "fail fast: a failing static part exits 1"
check 1 "$(python3 -c "print(1 if $e - $s < 15 else 0)")" "fail fast: the run ends long before the 30 s test part would"
check 0 "$([ -e "$T/mark" ] && echo 1 || echo 0)" "fail fast: the stopped test part never finished"
rm -f "$T/mark"; s=$(now); TRC=2 TSLEEP=1 SSLEEP=30 run ts origin; e=$(now)
check 1 "$EC" "fail fast: failing tests exit 1"
check 1 "$(python3 -c "print(1 if $e - $s < 15 else 0)")" "fail fast: failing tests stop the long static part"

# py: the test folders are resolved first and a folder list that cannot be resolved fails the run
printf '#!/usr/bin/env bash\nexit 1\n' > "$T/scripts/py-test-dirs.sh"
run py origin; check 1 "$EC" "py: an unresolvable test folder list exits 1"
lacks "tests-ran" "$OUT" "py: nothing runs when the folders cannot be resolved"

# py: imports that resolve only from a subfolder are declared once in pyproject.toml (pythonpath), and both parts get it as PYTHONPATH
printf '#!/usr/bin/env bash\necho "test/"\n' > "$T/scripts/py-test-dirs.sh"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\necho "static-ran $PYTHONPATH"\nexit 0\n' > "$T/scripts/gate-baselined.sh"
cat > "$T/scripts/check-affected-tests.sh" <<'STUB'
#!/usr/bin/env bash
IFS=: read -r -a pp <<< "${PYTHONPATH:-}"
for e in ${pp[@]+"${pp[@]}"}; do [ -d "$e/app" ] && { echo "tests-ran pythonpath $PYTHONPATH"; exit 0; }; done
[ -d app ] && { echo "tests-ran in the repo root"; exit 0; }
echo "ModuleNotFoundError: No module named 'app'"
exit 1
STUB
mkdir -p "$T/src/app"
run py origin; check 1 "$EC" "py without a declaration and imports only from src exits 1"
has "No module named 'app'" "$OUT" "the import error is shown"
has 'pythonpath = ["src"]' "$OUT" "the message names the setting"
printf '[tool.pytest.ini_options]\npythonpath = ["src"]\n' > "$T/pyproject.toml"
run py origin; check 0 "$EC" "py with pythonpath src declared passes ($OUT)"
has "tests-ran pythonpath $T/src" "$OUT" "the tests part gets the declared folder"
has "static-ran $T/src" "$OUT" "the static part gets the declared folder"
printf '[tool.pytest.ini_options]\npythonpath = ["../x"]\n' > "$T/pyproject.toml"
run py origin; check 1 "$EC" "a pythonpath entry with .. exits 1"
has "pythonpath entry '../x'" "$OUT" "the bad entry is named"
rm -rf "$T/src" "$T/pyproject.toml"
mkdir -p "$T/app"
run py origin; check 0 "$EC" "scaffold layout (no pythonpath, nothing under src) is unchanged"
has "tests-ran in the repo root" "$OUT" "tests run from the repo root as before"

echo "seeded-run-verify: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
