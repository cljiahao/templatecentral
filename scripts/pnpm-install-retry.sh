#!/usr/bin/env bash
# scripts/pnpm-install-retry.sh — `pnpm install` that waits out a release-age publish race. Sourced, never run.
# Usage: source "$ROOT/scripts/pnpm-install-retry.sh"; pnpm_install_retry [pnpm install arguments]
# Why: seeded JS stacks set minimumReleaseAge (7 days) and ship no lockfile. A release that publishes a parent and
# its exact-pinned children minutes apart leaves a window, 7 days later, where the parent is mature and a child is
# not. pnpm does not backtrack, so the install fails with ERR_PNPM_NO_MATURE_MATCHING_VERSION until the child ages in.
# Behaviour: run `pnpm install`; its output (stdout and stderr) goes to this function's stdout. Only when the output
# holds that one error code does it wait and retry, up to PNPM_RETRY_MAX more attempts (default 5). The wait grows by
# PNPM_RETRY_DELAY seconds (default 75) per attempt and stops growing at three times it: 75, 150, 225, 225, 225,
# 900 s in all. A release train of exact-pinned packages straddles the age line for as long as it took to publish
# (12 to 15 minutes observed), and a shorter budget fails a job that would have passed minutes later. The budget fits
# inside the CI job limits of the callers (25 and 30 minutes). Any other failure returns at once with its own output
# and exit code. After the last attempt the original error and exit code are returned. The guard itself is never
# relaxed, and there is no lockfile to fall back to.
# Injectable for tests: PNPM_RETRY_SLEEP names the sleep command (default sleep).
# Named without a test- prefix: check-tests-wired.sh treats every scripts/test-*.sh as a test.
pnpm_install_retry() {
  local max="${PNPM_RETRY_MAX:-5}" delay="${PNPM_RETRY_DELAY:-75}" snooze="${PNPM_RETRY_SLEEP:-sleep}"
  # Body runs in a subshell: its traps and `set +e` never touch the caller, and its EXIT trap removes the temp file
  # on every path (return, interrupt or terminate during the sleep). Output streams live through tee.
  (
    set +e
    out=$(mktemp "${TMPDIR:-/tmp}/pnpm-retry.XXXXXX") || exit 1
    trap 'rm -f "$out"' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
    attempt=0
    while :; do
      pnpm install "$@" 2>&1 | tee "$out"
      rc=${PIPESTATUS[0]}
      if [[ "$rc" -eq 0 ]] || ! grep -q 'ERR_PNPM_NO_MATURE_MATCHING_VERSION' "$out" || [[ "$attempt" -ge "$max" ]]; then
        exit "$rc"
      fi
      attempt=$((attempt + 1))
      wait_s=$((delay * (attempt < 3 ? attempt : 3)))
      echo "pnpm-install-retry: release-age publish race (ERR_PNPM_NO_MATURE_MATCHING_VERSION); retry $attempt of $max in ${wait_s}s" >&2
      "$snooze" "$wait_s"
    done
  )
}
