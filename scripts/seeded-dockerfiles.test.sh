#!/usr/bin/env bash
# scripts/seeded-dockerfiles.test.sh — every seeded stack Dockerfile passes its own seeded `dockerfile` gate with real hadolint.
# hadolint comes from PATH, or from the pinned per-platform download inside the seeded ci-gates.sh dockerfile gate (checksum verified there; this test holds no pins of its own).
# Without hadolint the test prints a loud SKIP and exits 0 on a laptop, and fails when CI is set: CI must run it for real.
# Usage: bash scripts/seeded-dockerfiles.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
GATE="$SH/template/scripts/check-dockerfile.sh"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-dockerfiles.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-dockerfiles.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-df.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# obtain_hadolint: PATH first, else the seeded ci-gates.sh dockerfile gate fetches and verifies it and a shim keeps a copy; sets HL_FETCH_OUT on failure.
obtain_hadolint() {
  command -v hadolint > /dev/null 2>&1 && return 0
  local fr="$T/fetch-repo"
  mkdir -p "$fr/.claude" "$fr/scripts" "$T/hl"
  git -C "$fr" init -q -b main > /dev/null 2>&1
  cp "$SH/template/.claude/ci-gates.sh" "$SH/template/.claude/gates.txt" "$SH/template/.claude/gate-budget.sh" "$SH/template/.claude/gate-budget.conf" "$fr/.claude/"
  cp "$SH/template/scripts/gate-baselined.sh" "$SH/template/scripts/gate-baseline.sh" "$fr/scripts/"; cp "$SH/template/scripts/lib.sh" "$fr/scripts/"
  cat > "$fr/scripts/check-dockerfile.sh" << 'EOS'
#!/usr/bin/env bash
cp "$(command -v hadolint)" "$HL_KEEP"
command -v hadolint > "$HL_KEEP.src"
EOS
  HL_FETCH_OUT=$(cd "$fr" && env HL_KEEP="$T/hl/hadolint" bash .claude/ci-gates.sh dockerfile 2>&1) || return 1
  [ -x "$T/hl/hadolint" ] || { HL_FETCH_OUT="the gate passed but kept no hadolint binary"; return 1; }
  if ! cmp -s "$T/hl/hadolint" "$(cat "$T/hl/hadolint.src")"; then
    HL_FETCH_OUT="the kept hadolint differs from the one the gate verified"
    return 1
  fi
  PATH="$T/hl:$PATH"
}

in_ci=0
for v in "${CI:-}" "${TF_BUILD:-}" "${GITHUB_ACTIONS:-}"; do
  case "$(printf '%s' "$v" | tr '[:upper:]' '[:lower:]')" in "" | false | 0 | no) ;; *) in_ci=1 ;; esac
done

if ! obtain_hadolint; then
  if [ "$in_ci" -eq 1 ]; then
    echo "seeded-dockerfiles.test: FAIL hadolint is not available in CI. The seeded Dockerfiles were not linted. ${HL_FETCH_OUT:-}" >&2
    exit 1
  fi
  [ -z "${HL_FETCH_OUT:-}" ] || echo "seeded-dockerfiles.test: the pinned fetch said: $HL_FETCH_OUT" >&2
  echo "SKIPPED: hadolint is not installed and could not be downloaded here, so the seeded Dockerfiles were NOT linted and the gate was NOT proven. Install hadolint and run again; CI runs this for real."
  exit 0
fi

for d in "$REPO_ROOT"/skills/scaffold/*/template; do
  [ -f "$d/Dockerfile" ] || continue
  s=${d%/template}; s=${s##*/}
  out=$(cd "$d" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash "$GATE" Dockerfile 2>&1)
  check 0 $? "$s Dockerfile passes the seeded dockerfile gate: $out"
done

# run_gate <dir>: run the seeded gate on <dir>/Dockerfile; sets GATE_RC and GATE_OUT.
run_gate() {
  GATE_OUT=$(cd "$1" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash "$GATE" Dockerfile 2>&1)
  GATE_RC=$?
}
# fixture <dir> <extra Dockerfile lines>: an otherwise clean Dockerfile, so a failure comes from the extra lines alone.
fixture() {
  mkdir -p "$1"
  printf 'FROM python:3.14.0-slim@sha256:%064d\nHEALTHCHECK CMD ["true"]\n%sUSER 1000\n' 0 "$2" > "$1/Dockerfile"
}
# expect_finding <name> <extra lines, newline-ended> <rule> [rule a project .hadolint.yaml ignores]: the clean control passes, the same fixture plus the extra lines fails with <rule> in the output.
expect_finding() {
  fixture "$T/$1-ok" ""
  run_gate "$T/$1-ok"
  check 0 "$GATE_RC" "$1 control (same Dockerfile without the finding) passes the gate: $GATE_OUT"
  fixture "$T/$1-bad" "$2"
  if [ -n "${4:-}" ]; then printf 'ignored:\n  - %s\n' "$4" > "$T/$1-bad/.hadolint.yaml"; fi
  run_gate "$T/$1-bad"
  check 1 "$GATE_RC" "$1 fails the gate"
  case "$GATE_OUT" in *"$3"*) check yes yes "$1 reports $3" ;; *) check yes no "$1 reports $3 (output: $GATE_OUT)" ;; esac
}

# The gate still fails a real finding, and a project .hadolint.yaml cannot silence it.
expect_finding pip $'RUN pip install flask\n' DL3013 DL3013
for form in ENV ARG; do
  expect_finding "sec-$form" "$form DB_PASSWORD=hunter2"$'\n' DL3064
done

echo "seeded-dockerfiles.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
