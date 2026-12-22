#!/usr/bin/env bash
# scripts/pnpm-install-retry.test.sh — pnpm_install_retry waits out the release-age publish race and nothing else.
# A stub pnpm on a private PATH answers from a script of exit codes; the sleep is a stub that logs, so the test is fast
# and never touches the network. Cases: race then success (retried, rc 0), race every time (cap, original message),
# another error (no retry, same rc), success first time (no sleep), and the argument pass-through. Also: output printed
# once, a caller under `set -e` gets the rc back, and no temp file survives success, the cap, another error or a TERM.
# Usage: bash scripts/pnpm-install-retry.test.sh
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
T=$(mktemp -d "${TMPDIR:-/tmp}/pnpm-retry-test.XXXXXX") || exit 1
trap 'rm -rf "${T:?}"' EXIT
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$ROOT/scripts/assert-lib.sh" || { echo "pnpm-install-retry.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; } # shared check() helper
declare -F check > /dev/null || { echo "pnpm-install-retry.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }
# shellcheck source=scripts/pnpm-install-retry.sh
source "$ROOT/scripts/pnpm-install-retry.sh" || { echo "pnpm-install-retry.test.sh: helper missing" >&2; exit 2; }
declare -F pnpm_install_retry > /dev/null || { echo "pnpm-install-retry.test.sh: helper incomplete" >&2; exit 2; }

mkdir -p "$T/bin"
# Stub pnpm: attempt N prints and exits as line N of $STUB_PLAN ("rc:text"); past the end it repeats the last line.
cat > "$T/bin/pnpm" <<'STUB'
#!/usr/bin/env bash
n=$(( $(cat "$STUB_DIR/count" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$STUB_DIR/count"
echo "$*" > "$STUB_DIR/args"
line=$(sed -n "${n}p" "$STUB_DIR/plan"); [[ -n "$line" ]] || line=$(tail -n 1 "$STUB_DIR/plan")
echo "${line#*:}"
exit "${line%%:*}"
STUB
cat > "$T/bin/fake-sleep" <<'STUB'
#!/usr/bin/env bash
echo "$1" >> "$STUB_DIR/sleeps"
STUB
chmod +x "$T/bin/pnpm" "$T/bin/fake-sleep"
PATH="$T/bin:$PATH"

RACE='ERR_PNPM_NO_MATURE_MATCHING_VERSION No matching version found for lefthook-linux-x64@2.3.2 published by a date'
OTHER='ERR_PNPM_FETCH_404 not found'

# run_case <name> <plan lines...>: sets OUT, EC, SLEEPS (count of sleeps), TRIES (count of pnpm runs).
run_case() {
  export STUB_DIR="$T/$1"; shift
  rm -rf "$STUB_DIR"; mkdir -p "$STUB_DIR"
  printf '%s\n' "$@" > "$STUB_DIR/plan"
  OUT=$(PNPM_RETRY_SLEEP="$T/bin/fake-sleep" pnpm_install_retry --ignore-scripts 2>&1)
  EC=$?
  SLEEPS=0; [[ -f "$STUB_DIR/sleeps" ]] && SLEEPS=$(wc -l < "$STUB_DIR/sleeps" | tr -d ' ')
  TRIES=$(cat "$STUB_DIR/count")
}

run_case race-then-ok "1:$RACE" "1:$RACE" "0:done"
check 0 "$EC" "race then success: rc 0"
check 3 "$TRIES" "race then success: pnpm ran 3 times"
check 2 "$SLEEPS" "race then success: waited twice"
check "75 150" "$(paste -sd ' ' "$STUB_DIR/sleeps")" "race then success: waits grow from 75 s"
check 1 "$(grep -c '^done$' <<< "$OUT")" "race then success: final output kept"
check "--ignore-scripts" "$(sed 's/^install //' "$STUB_DIR/args")" "arguments pass through to pnpm install"

run_case race-always "1:$RACE"
check 1 "$EC" "race every time: original rc"
check 6 "$TRIES" "race every time: 1 attempt + 5 retries, then stop"
check 5 "$SLEEPS" "race every time: waited 5 times, not after the last attempt"
check "75 150 225 225 225" "$(paste -sd ' ' "$STUB_DIR/sleeps")" "race every time: bounded backoff"
check 900 "$(awk '{ s += $1 } END { print s }' "$STUB_DIR/sleeps")" "race every time: 900 s in all, past a 15 minute release train"
check 1 "$([[ "$OUT" == *"No matching version found for lefthook-linux-x64@2.3.2"* ]] && echo 1 || echo 0)" "race every time: original message kept"

run_case other-error "7:$OTHER"
check 7 "$EC" "other error: same rc"
check 1 "$TRIES" "other error: no retry"
check 0 "$SLEEPS" "other error: no sleep"
check 1 "$([[ "$OUT" == *"$OTHER"* ]] && echo 1 || echo 0)" "other error: original message kept"

run_case ok-first "0:fine"
check 0 "$EC" "success first time: rc 0"
check 1 "$TRIES" "success first time: one run"
check 0 "$SLEEPS" "success first time: no sleep"

run_case race-then-other "1:$RACE" "9:$OTHER"
check 9 "$EC" "race then another error: that error's rc"
check 2 "$TRIES" "race then another error: stops at the other error"

# Output appears once (live stream, no second cat).
run_case once "0:only-once"
check 1 "$(grep -c '^only-once$' <<< "$OUT")" "output appears exactly once"

# Caller under set -e: rc comes back, caller not aborted.
export STUB_DIR="$T/errexit"; rm -rf "$STUB_DIR"; mkdir -p "$STUB_DIR"; printf '%s\n' "7:$OTHER" > "$STUB_DIR/plan"
EE=$(set -e; export PNPM_RETRY_SLEEP="$T/bin/fake-sleep"; rc=0; pnpm_install_retry >/dev/null 2>&1 || rc=$?; echo "survived rc=$rc")
check "survived rc=7" "$EE" "caller under set -e: not aborted, rc returned"

# Temp files: private TMPDIR, must be empty after every exit path.
leaks() { find "$T/tmp" -name 'pnpm-retry.*' | wc -l | tr -d ' '; }
mkdir -p "$T/tmp"
export TMPDIR="$T/tmp"
run_case leak-ok "0:fine";             check 0 "$(leaks)" "no temp file after success"
run_case leak-cap "1:$RACE";           check 0 "$(leaks)" "no temp file after the retry cap"
run_case leak-other "7:$OTHER";        check 0 "$(leaks)" "no temp file after another error"
# Interrupt during the sleep: the sleep stub TERMs its parent (the function's subshell).
cat > "$T/bin/term-sleep" <<'STUB'
#!/usr/bin/env bash
kill -TERM "$PPID"
STUB
chmod +x "$T/bin/term-sleep"
export STUB_DIR="$T/leak-term"; rm -rf "$STUB_DIR"; mkdir -p "$STUB_DIR"; printf '%s\n' "1:$RACE" > "$STUB_DIR/plan"
PNPM_RETRY_SLEEP="$T/bin/term-sleep" pnpm_install_retry >/dev/null 2>&1
check 143 "$?" "TERM during sleep: rc 143"
check 0 "$(leaks)" "no temp file after TERM during sleep"
# The function leaks no trap into the caller.
check "" "$(trap -p EXIT INT TERM | grep -v 'rm -rf' || true)" "no trap leaked into the caller"

echo "pnpm-install-retry.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
