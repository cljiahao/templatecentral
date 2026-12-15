#!/usr/bin/env bash
# scripts/change-size-deletions.test.sh — check-change-size.sh counts DELETED frame and header lines of .claude/harness.json during a granted bootstrap, unless an added line of the same key replaces them.
# Usage: bash scripts/change-size-deletions.test.sh        Env: CS_DIR=<dir with an older seeded scripts/ copy> runs that gate instead (used to show a probe fails on the old script).
# Threat: a change shrinks its counted size by hiding real edits as deletions of the manifest's frame lines (braces, the seeded_files opener) or header keys, which the bootstrap exemption skipped for both signs.
# Allow-list: a deleted frame or header line is free only when an added line of the same key (header name, or the frame text without its comma) is in the same diff, i.e. the replaced version or reordered frame of an honest refresh. Everything else counts; a manifest that does not parse counts every line.
# Will not catch: a header or frame line deleted and re-added with another value of the same shape (bounded: the six header keys, each once per replaced pair); deletions of rows, which already count.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SEED="$REPO_ROOT/skills/scaffold/shared/template/scripts"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "change-size-deletions.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
declare -F check > /dev/null || { echo "change-size-deletions.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/change-size-deletions.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
SEEDED="lib.sh gate-ratchet.sh gate-baseline.sh check-change-size.sh seeded-diff.sh check-workarounds.sh"
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }

# put_seeded <dir>: seeded scripts, manifest, path list and .harness-base mirror. PS_VER sets the version, PS_EXTRA one comment line on check-workarounds.sh (so its row hash changes).
put_seeded() {
  local d=$1 f h first=1
  mkdir -p "$d/scripts" "$d/.claude/.harness-base/scripts"
  : > "$d/.claude/seeded-paths.txt"
  printf '{\n  "templatecentral_version": "%s",\n  "stack": "nextjs",\n  "route": "adopt",\n  "seeded_files": {\n' "${PS_VER:-9.9.9}" > "$d/.claude/harness.json"
  for f in $SEEDED; do
    cp "$SEED/$f" "$d/scripts/$f"
    cp "$SEED/$f" "$d/.claude/.harness-base/scripts/$f"
    if [ "$f" = check-workarounds.sh ] && [ -n "${PS_EXTRA:-}" ]; then printf '%s\n' "$PS_EXTRA" | tee -a "$d/scripts/$f" >> "$d/.claude/.harness-base/scripts/$f"; fi
    h=$(sha "$d/scripts/$f")
    printf 'scripts/%s\n' "$f" >> "$d/.claude/seeded-paths.txt"
    [ "$first" -eq 1 ] || printf ',\n' >> "$d/.claude/harness.json"
    first=0
    printf '    "scripts/%s": { "origin_hash": "%s", "path": "scripts/%s" }' "$f" "$h" "$f" >> "$d/.claude/harness.json"
  done
  printf '\n  }\n}\n' >> "$d/.claude/harness.json"
}
commit_all() { (cd "$1" && git add -A && git commit -q -m "${2:-c}"); }
# refresh <name> [base-sed]: origin/main holds a harness 9.9.8 (its manifest edited by base-sed), branch "work" refreshes it to 9.9.9 plus 50 project lines. Sets D.
refresh() {
  D="$T/$1"
  mkdir -p "$D"
  (cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base)
  PS_VER=9.9.8 put_seeded "$D"
  if [ -n "${2:-}" ]; then sed -i.bak "$2" "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"; fi
  commit_all "$D" harness
  (cd "$D" && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
  PS_VER=9.9.9 PS_EXTRA='# refreshed' put_seeded "$D"
  mkdir -p "$D/src"
  seq 1 50 > "$D/src/app.ts"
}
cs() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u BASE_REF bash "${CS_DIR:-$D/scripts}/check-change-size.sh" origin/main 2>&1); EC=$?; }
cnt() { printf '%s' "$1" | sed -n -E 's/.*\(([0-9]+) lines in.*/\1/p; s/.*check-change-size: ([0-9]+) changed lines.*/\1/p' | head -n 1; }
# exactly <n> <description>: the gate reports n changed lines.
exactly() { check "$1" "$(cnt "$OUT")" "$2 ($OUT)"; }
mf() { sed -i.bak "$1" "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"; }

# D1 honest refresh: version line replaced, one row replaced. Stays exempt: 50 project lines plus the one replaced old row.
refresh d1
commit_all "$D"
cs; check 0 "$EC" "D1: an honest refresh passes ($OUT)"
exactly 51 "D1: only the project lines and the replaced old row count"

# D2 base manifest carries 30 extra header lines; the change deletes them all. Counts 30 more.
many=$(printf 'p;%.0s' $(seq 1 30))
refresh d2 "/\"stack\"/{${many}}"
commit_all "$D"
cs; exactly 81 "D2: 30 deleted header lines count (50 project + 1 old row + 30)"

# D3 the same 30 lines deleted from the manifest frame (the seeded_files opener).
refresh d3 "/\"seeded_files\"/{${many}}"
commit_all "$D"
cs; exactly 81 "D3: 30 deleted frame lines count (50 project + 1 old row + 30)"

# D4 one header key deleted from the new manifest: each counts.
refresh d4
mf '/"stack"/d'
commit_all "$D"
cs; exactly 52 "D4: a deleted header line counts"

# D5 control: a deleted seeded row counts.
refresh d6
mf '/"scripts\/lib.sh": {/d'
commit_all "$D"
cs; if [ "$(cnt "$OUT")" -ge 52 ] || [ "$EC" = 2 ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: D6: a deleted row counts ($OUT)"; fi

if [ "$FAIL" -ne 0 ]; then echo "change-size-deletions.test.sh: $FAIL failed, $PASS passed"; exit 1; fi
echo "change-size-deletions.test.sh: $PASS passed"
