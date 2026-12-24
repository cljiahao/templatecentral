#!/usr/bin/env bash
# scripts/adoption-bootstrap.test.sh — the first push of a harness ADOPTION branch: lib.sh adoption_bootstrap, check-change-size.sh (.harness-base mirror copies), gate-ratchet.sh check (d) (new gate-baseline.txt) and check-workarounds.sh (first-push base).
# Usage: bash scripts/adoption-bootstrap.test.sh
# Threat model: a normal PR or careless agent self-exempting from change-size, forging a baseline that forgives new debt, hiding code under .claude/.harness-base/, or faking a bootstrap marker. Hostile local git/reflog rewriting is out of scope (CI is the final gate).
# Each numbered probe below is one case of the probe list in the PR body; fixtures are throwaway git repositories that hold the real seeded scripts.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SEED="$REPO_ROOT/skills/scaffold/shared/template/scripts"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "adoption-bootstrap.test.sh: scripts/assert-lib.sh missing" >&2; exit 2; }
declare -F check > /dev/null || { echo "adoption-bootstrap.test.sh: scripts/assert-lib.sh incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/adoption-bootstrap.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
SEEDED="lib.sh gate-ratchet.sh gate-baseline.sh check-change-size.sh seeded-diff.sh check-workarounds.sh"
HDR='# templatecentral gate baseline v3'
sha() { if command -v shasum > /dev/null 2>&1; then shasum -a 256 -- "$1" | cut -d' ' -f1; else sha256sum -- "$1" | cut -d' ' -f1; fi; }

# put_seeded <dir>: the seeded scripts, the manifest, the path list and the .harness-base mirror, all pristine. PS_VER (default 9.9.9) and PS_ROUTE (default adopt) set the manifest; PS_EXTRA is one comment line appended to check-workarounds.sh (script, mirror and hash), so a refresh changes a seeded file.
put_seeded() {
  local d=$1 f h first=1
  mkdir -p "$d/scripts" "$d/.claude/.harness-base/scripts"
  : > "$d/.claude/seeded-paths.txt"
  printf '{\n  "templatecentral_version": "%s",\n  "stack": "nextjs",\n  "route": "%s",\n  "seeded_files": {\n' "${PS_VER:-9.9.9}" "${PS_ROUTE:-adopt}" > "$d/.claude/harness.json"
  for f in $SEEDED; do
    cp "$SEED/$f" "$d/scripts/$f"
    cp "$SEED/$f" "$d/.claude/.harness-base/scripts/$f"
    if [ "$f" = check-workarounds.sh ] && [ -n "${PS_EXTRA:-}" ]; then
      printf '%s\n' "$PS_EXTRA" | tee -a "$d/scripts/$f" >> "$d/.claude/.harness-base/scripts/$f"
    fi
    h=$(sha "$d/scripts/$f")
    printf 'scripts/%s\n' "$f" >> "$d/.claude/seeded-paths.txt"
    [ "$first" -eq 1 ] || printf ',\n' >> "$d/.claude/harness.json"
    first=0
    printf '    "scripts/%s": { "origin_hash": "%s", "path": "scripts/%s" }' "$f" "$h" "$f" >> "$d/.claude/harness.json"
  done
  printf '\n  }\n}\n' >> "$d/.claude/harness.json"
}
commit_all() { (cd "$1" && git add -A && git commit -q -m "${2:-c}"); }
lines() { seq 1 "$1" > "$2"; }

# adopt <name> [harness]: a repository whose origin/main holds only a README (or, with "harness", already holds the seeded harness) and whose branch "work" holds the adoption: seeded files plus 50 project lines. Sets D.
adopt() {
  D="$T/$1"
  mkdir -p "$D"
  (cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base)
  if [ -n "${BASE_EXTRA:-}" ]; then (cd "$D" && eval "$BASE_EXTRA" && git add -A && git commit -q -m extra); fi
  if [ "${2:-}" = harness ]; then put_seeded "$D"; commit_all "$D" harness; fi
  (cd "$D" && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
  if [ "${2:-}" != harness ]; then put_seeded "$D"; fi
  mkdir -p "$D/src"
  lines 50 "$D/src/app.ts"
}
cs() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u BASE_REF bash scripts/check-change-size.sh origin/main 2>&1); EC=$?; }
rat() { OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh origin/main 2>&1); EC=$?; }
# shellcheck disable=SC2059 # the callers pass a printf format
baseline() { { printf '%s\n' "$HDR"; printf "$@"; } > "$D/.claude/gate-baseline.txt"; }

# 1 adopt onto a harness-less base, pristine seeded files, in-budget project diff: both gates pass.
adopt p1
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
cs; check 0 "$EC" "probe 1: pristine adoption passes change-size ($OUT)"
has "adoption bootstrap" "$OUT" "probe 1: the mirror exemption is reported"
rat; check 0 "$EC" "probe 1: the new baseline passes the ratchet ($OUT)"

# 1b the adoption baseline may hold a duplication row (the eleventh gate).
adopt p1b
baseline 'duplication\tsrc/app.ts\t4\n'
commit_all "$D"
rat; check 0 "$EC" "probe 1b: a duplication row in the adoption baseline passes the ratchet ($OUT)"

# 1b2 the adoption baseline may hold the bundle-size and licences rows; a row for a gate the harness does not know is still refused.
adopt p1b2
baseline 'bundle-size\t.\t876544\nlicences\ts3transfer MIT\t1\n'
commit_all "$D"
rat; check 0 "$EC" "probe 1b2: bundle-size and licences rows in the adoption baseline pass the ratchet ($OUT)"
adopt p1b3
baseline 'bundle-size\t.\t876544\nfrobnicate\tx\t1\n'
commit_all "$D"
rat; check 1 "$EC" "probe 1b3: a row for an unknown gate is still refused ($OUT)"
has "new baseline file" "$OUT" "probe 1b3: the baseline is reported as a new file"

# 1b4 every gate gate-baseline.sh records is a gate the ratchet accepts: one row per gate, comments included.
adopt p1b4
baseline 'comments\tsrc/app.ts\t2\n'
commit_all "$D"
rat; check 0 "$EC" "probe 1b4: a comments row in the adoption baseline passes the ratchet ($OUT)"
# The recorder's gate list and its run arms, read from the two scripts, so a new arm cannot be recorded but rejected.
GB="$SEED/gate-baseline.sh"
arms=$(awk '/^gate_run\(\)/ { on = 1 } on && /^cmd_run\(\)/ { exit } on && /^    [a-z][a-z|-]*\)/ { sub(/\).*/, ""); gsub(/ /, ""); n = split($0, a, "|"); for (i = 1; i <= n; i++) print a[i] }' "$GB" | LC_ALL=C sort -u)
gates=$(sed -n 's/^BASELINE_GATES="\(.*\)"$/\1/p' "$SEED/lib.sh" | tr ' ' '\n' | LC_ALL=C sort -u)
check "$gates" "$arms" "probe 1b5: the gate_run arms are exactly BASELINE_GATES"
has "GATES=\$BASELINE_GATES" "$(cat "$GB")" "probe 1b5: gate-baseline.sh takes its gate list from lib.sh"
adopt p1b6
printf '%s\n' "$HDR" > "$D/.claude/gate-baseline.txt"
for g in $gates; do printf '%s\tsrc/app.ts\t1\n' "$g"; done >> "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 0 "$EC" "probe 1b6: a row for every recordable gate passes the ratchet ($OUT)"

# 1b7 the wrapper takes its gate list from lib.sh: every gate but the four their own scripts compare runs through it.
mkdir -p "$T/w/scripts"; cp "$SEED/gate-baselined.sh" "$SEED/lib.sh" "$T/w/scripts/"
wrap() { OUT=$(bash "$T/w/scripts/gate-baselined.sh" "$1" -- echo eslint 2>&1); EC=$?; }
for g in $gates; do
  want=0; case "$g" in duplication|bundle-size|licences|comments) want=2 ;; esac
  wrap "$g"; check "$want" "$EC" "probe 1b7: the wrapper's answer for $g ($OUT)"
done
for g in nosuch 'lint types' ''; do wrap "$g"; check 2 "$EC" "probe 1b7: the wrapper refuses [$g] ($OUT)"; done
rm "$T/w/scripts/lib.sh"; wrap lint; check 2 "$EC" "probe 1b7: the wrapper without lib.sh fails closed ($OUT)"
has "lib.sh is missing" "$OUT" "probe 1b7: the missing lib.sh is named"

# 1c the grant must vouch for the helpers that judge the baseline: a manifest without a row for lib.sh (others valid) is no baseline grant.
adopt p1c
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.b '/"scripts\/lib.sh": {/d' "$D/.claude/harness.json"; rm -f "$D/.claude/harness.json.b"
commit_all "$D"
rat; check 1 "$EC" "probe 1c: a manifest with no lib.sh row does not grant the adoption baseline ($OUT)"
has "new baseline file" "$OUT" "probe 1c: the baseline is reported as a new file"

# 1d the helpers need a vouch row of exactly hash<TAB>path. A missing gate-baseline.sh row is no baseline grant.
adopt p1d
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.b '/"scripts\/gate-baseline.sh": {/d' "$D/.claude/harness.json"; rm -f "$D/.claude/harness.json.b"
commit_all "$D"
rat; check 1 "$EC" "probe 1d: a manifest with no gate-baseline.sh row does not grant the adoption baseline ($OUT)"
has "new baseline file" "$OUT" "probe 1d: the baseline is reported as a new file"

# 1e tabdup: a modified helper, its real row dropped, and a byte-identical copy of the modified file at a tab-named path listed with its hash. The tab-named row must not vouch for the real path.
for tf in gate-baseline.sh lib.sh; do
  adopt "p1e_$tf"
  baseline 'lint\tsrc/app.ts\t3\n'
  tn=$(printf 'scripts/%s\tx' "$tf")
  echo '# tampered' >> "$D/scripts/$tf"
  cp "$D/scripts/$tf" "$D/$tn"; oh=$(sha "$D/$tn")
  printf '%s\n' "$tn" >> "$D/.claude/seeded-paths.txt"
  sed -i.b "/\"scripts\/$tf\": {/d" "$D/.claude/harness.json"; rm -f "$D/.claude/harness.json.b"
  python3 - "$D/.claude/harness.json" "$tn" "$oh" <<'PY'
import sys
p, tn, oh = sys.argv[1:4]
s = open(p).read()
row = '    "%s": { "origin_hash": "%s", "path": "%s" },\n' % (tn, oh, tn)
i = s.index('"seeded_files": {\n') + len('"seeded_files": {\n')
open(p, 'w').write(s[:i] + row + s[i:])
PY
  commit_all "$D"
  rat; check 1 "$EC" "probe 1e: a tab-named copy of $tf does not vouch for the tampered $tf ($OUT)"
done

# 2 the same with 900 project lines: change-size fails, budgets unchanged.
adopt p2
lines 900 "$D/src/big.ts"
commit_all "$D"
cs; check 1 "$EC" "probe 2: 900 project lines fail change-size ($OUT)"

# 3 a normal PR on a harness base adds a baseline file: WEAKENED.
adopt p3 harness
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "probe 3: a new baseline on a harness base is refused ($OUT)"
has "WEAKENED" "$OUT" "probe 3: WEAKENED"

# 4 bootstrap, a .harness-base copy differs from its manifest hash: counted.
adopt p4
lines 900 "$D/.claude/.harness-base/scripts/lib.sh"
commit_all "$D"
cs; check 1 "$EC" "probe 4: a differing mirror copy is counted ($OUT)"

# 5 bootstrap, a seeded script edited: no bootstrap, the mirror copies and the new baseline are judged normally.
adopt p5
baseline 'lint\tsrc/app.ts\t3\n'
printf '# edited\n' >> "$D/scripts/check-workarounds.sh"
commit_all "$D"
cs; check 1 "$EC" "probe 5: an edited seeded script ends the bootstrap, so the mirror counts ($OUT)"
rat; check 1 "$EC" "probe 5: the new baseline is refused ($OUT)"
has "new baseline file" "$OUT" "probe 5: reported as a new baseline file"

# 6 a forged adopt route on a base that already has gate-ratchet.sh: normal rules.
adopt p6 harness
baseline 'lint\tsrc/app.ts\t3\n'
lines 900 "$D/.claude/.harness-base/scripts/lib.sh"
commit_all "$D"
rat; check 1 "$EC" "probe 6: a forged adopt route on a harness base gets the normal ratchet ($OUT)"
cs; check 1 "$EC" "probe 6: and the mirror is counted ($OUT)"

# 7 harness-less base, a baseline with an unknown gate row or a bad count: refused.
adopt p7a
baseline 'madeup\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "probe 7: an unknown gate row is refused ($OUT)"
adopt p7b
baseline 'lint\tsrc/app.ts\t0\n'
commit_all "$D"
rat; check 1 "$EC" "probe 7: a zero count is refused ($OUT)"
adopt p7c
baseline 'lint\tsrc/app.ts\tmany\n'
commit_all "$D"
rat; check 1 "$EC" "probe 7: a non-numeric count is refused ($OUT)"

# 7d a header-only baseline (a clean project, zero recorded debt) inside a granted bootstrap: ok.
adopt p7d
printf '%s\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 0 "$EC" "probe 7d: a header-only baseline in a granted bootstrap passes ($OUT)"
# 7e the same file with no bootstrap (base has the harness): refused as a new baseline file.
adopt p7e harness
printf '%s\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "probe 7e: a header-only baseline with no bootstrap is refused ($OUT)"
has "new baseline file" "$OUT" "probe 7e: reported as a new baseline file"
# 7f header plus a blank line, and a header with no final newline: refused.
adopt p7f
printf '%s\n\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "probe 7f: header and a blank line is refused ($OUT)"
adopt p7g
printf '%s' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "probe 7g: a header with no final newline is refused ($OUT)"
# 7h an empty file and an altered header-only file: unusable (exit 2).
adopt p7h
: > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 2 "$EC" "probe 7h: an empty baseline exits 2 ($OUT)"
adopt p7i
printf '# templatecentral gate baseline v2\n' > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 2 "$EC" "probe 7i: an altered header-only baseline exits 2 ($OUT)"
# 7j header-only, but a helper the manifest does not vouch for (no lib.sh row): no grant, refused.
adopt p7j
printf '%s\n' "$HDR" > "$D/.claude/gate-baseline.txt"
sed -i.b '/"scripts\/lib.sh": {/d' "$D/.claude/harness.json"; rm -f "$D/.claude/harness.json.b"
commit_all "$D"
rat; check 1 "$EC" "probe 7j: header-only with no lib.sh vouch is refused ($OUT)"

# 8 a malformed baseline header is an unusable file: exit 2.
adopt p8
printf '# not the header\nlint\tsrc/app.ts\t3\n' > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 2 "$EC" "probe 8: a malformed header exits 2 ($OUT)"

# 9 a lockfile in the diff, no exclude file and no bootstrap grant (the base has the harness): counted. (Inside a grant the lockfile is not counted: probes E2, E5.)
adopt p9 harness
lines 900 "$D/package-lock.json"
commit_all "$D"
cs; check 1 "$EC" "probe 9: a lockfile with no exclude file and no grant is counted ($OUT)"

# 10 first push: no remote at all, workarounds exits 0 and agrees with the ratchet; a remote with no base fails closed.
D="$T/p10"
mkdir -p "$D/scripts"
(cd "$D" && git init -q -b work . && cp "$SEED/lib.sh" "$SEED/gate-ratchet.sh" "$SEED/check-workarounds.sh" scripts/ && echo 'export const a = 1;' > a.ts && git add -A && git commit -q -m first)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-workarounds.sh 2>&1); EC=$?
check 0 "$EC" "probe 10: workarounds on a first push exits 0 ($OUT)"
has "first push" "$OUT" "probe 10: workarounds says first push"
ROUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh auto 2>&1); REC=$?
check 0 "$REC" "probe 10: the ratchet agrees ($ROUT)"
(cd "$D" && git update-ref refs/remotes/origin/other HEAD && git remote add origin https://example.invalid/x.git)
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/check-workarounds.sh 2>&1); EC=$?
check 2 "$EC" "probe 10: origin present but no base fails closed ($OUT)"
ROUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS bash scripts/gate-ratchet.sh auto 2>&1); REC=$?
check 2 "$REC" "probe 10: the ratchet fails closed too ($ROUT)"

# 11 extra code hidden in a .harness-base file under a seeded name: counted.
adopt p11
lines 900 "$D/extra.tmp"
cat "$D/extra.tmp" >> "$D/.claude/.harness-base/scripts/gate-baseline.sh"
rm "$D/extra.tmp"
commit_all "$D"
cs; check 1 "$EC" "probe 11: code appended to a mirror copy is counted ($OUT)"

# 12 a normal PR adds a .harness-base file on a harness base: counted.
adopt p12 harness
lines 900 "$D/.claude/.harness-base/scripts/new-copy.sh"
commit_all "$D"
cs; check 1 "$EC" "probe 12: a new .harness-base file is counted on a normal PR ($OUT)"

# Legitimate route: day two on an adopted project is unchanged.
adopt d2 harness
printf '%s\nlint\tsrc/app.ts\t3\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D" bl
(cd "$D" && git update-ref refs/remotes/origin/main HEAD)
printf '%s\nlint\tsrc/app.ts\t2\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 0 "$EC" "day two: a shrinking baseline passes ($OUT)"
cs; check 0 "$EC" "day two: a small change passes ($OUT)"
printf '%s\nlint\tsrc/app.ts\t9\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "day two: a growing baseline is still refused ($OUT)"

# ---- refresh route: the base already has an older harness (lib.sh adoption_bootstrap, refresh branch) ----
# refresh <name> <base-version> <head-version> [base-route] [head-route]: origin/main holds the harness at the base version; branch "work" holds the refreshed one (one seeded file changed, manifest re-stamped) plus 50 project lines. Sets D.
refresh() {
  D="$T/$1"
  mkdir -p "$D"
  (cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base)
  PS_VER=$2 PS_ROUTE=${4:-adopt} put_seeded "$D"
  if [ -n "${BASE_SED:-}" ]; then sed -i.bak "$BASE_SED" "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"; fi
  if [ -n "${BASE_MANY:-}" ]; then mkdir -p "$D/many"; (cd "$D/many" && seq 1 "$BASE_MANY" | sed 's/^/a-long-file-name-that-pads-the-tree-listing-/; s/$/.txt/' | xargs touch); fi
  commit_all "$D" harness
  (cd "$D" && git update-ref refs/remotes/origin/main HEAD && git checkout -q -b work)
  PS_VER=$3 PS_ROUTE=${5:-${4:-adopt}} PS_EXTRA='# refreshed' put_seeded "$D"
  mkdir -p "$D/src"
  lines 50 "$D/src/app.ts"
}
NOTGRANTED='not granted'

# R1 a valid refresh (newer version, same route, pristine seeded files): the lockfile is not counted, the new baseline passes the ratchet.
refresh r1 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
lines 2000 "$D/pnpm-lock.yaml"
commit_all "$D"
cs; check 0 "$EC" "R1: a valid refresh passes change-size with a 2000-line lockfile ($OUT)"
has "lockfile" "$OUT" "R1: the lockfile exemption is reported"
rat; check 0 "$EC" "R1: the refresh baseline passes the ratchet ($OUT)"

# R1b the scaffold route refreshes the same way.
refresh r1b 9.9.8 9.9.9 scaffold
baseline 'lint\tsrc/app.ts\t3\n'
lines 2000 "$D/uv.lock"
commit_all "$D"
cs; check 0 "$EC" "R1b: a scaffold-route refresh passes change-size ($OUT)"
rat; check 0 "$EC" "R1b: a scaffold-route refresh passes the ratchet ($OUT)"

# R1c a minor/major bump compares numerically (9.10.0 is newer than 9.9.9).
refresh r1c 9.9.9 9.10.0
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 0 "$EC" "R1c: 9.10.0 is newer than 9.9.9 ($OUT)"

# (a) same version: no grant, reason printed, baseline refused, lockfile counted.
refresh r2 9.9.9 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
lines 2000 "$D/package-lock.json"
commit_all "$D"
cs; check 1 "$EC" "R2: same version is not a refresh, the lockfile counts ($OUT)"
has "$NOTGRANTED" "$OUT" "R2: change-size names the refusal"
rat; check 1 "$EC" "R2: same version gets the normal ratchet ($OUT)"
has "$NOTGRANTED" "$OUT" "R2: the ratchet names the refusal"

# (a) older version than the base.
refresh r3 9.9.9 9.9.8
baseline 'lint\tsrc/app.ts\t3\n'
lines 2000 "$D/package-lock.json"
commit_all "$D"
cs; check 1 "$EC" "R3: an older version is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "R3: reason printed"
rat; check 1 "$EC" "R3: ratchet refuses ($OUT)"

# (g) a downgrade disguised as refresh: a lower numeric component behind a longer string.
refresh r3b 9.10.0 9.9.99
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "R3b: 9.9.99 is older than 9.10.0, a string compare would grant it ($OUT)"
has "$NOTGRANTED" "$OUT" "R3b: reason printed"

# (b) a seeded file whose bytes differ from the manifest hash.
refresh r4 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
lines 2000 "$D/package-lock.json"
printf '# local edit\n' >> "$D/scripts/check-workarounds.sh"
commit_all "$D"
cs; check 1 "$EC" "R4: an edited seeded file ends the bootstrap ($OUT)"
has "differs from its seeded hash" "$OUT" "R4: reason names the hash mismatch"
rat; check 1 "$EC" "R4: ratchet refuses the new baseline ($OUT)"

# (d) a gate script edited relative to the shipped version.
refresh r5 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
printf 'exit 0\n' >> "$D/scripts/gate-baseline.sh"
commit_all "$D"
rat; check 1 "$EC" "R5: an edited gate script ends the bootstrap ($OUT)"
has "differs from its seeded hash" "$OUT" "R5: reason names the hash mismatch"

# (f) route missing, unknown, doubled, or changed.
refresh r6a 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.bak '/"route"/d' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "R6a: a missing route is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "R6a: reason printed"
refresh r6b 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.bak 's/"route": "adopt"/"route": "refresh"/' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "R6b: an unknown route value is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "R6b: reason printed"
refresh r6c 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.bak 's/^  "route": "adopt",$/  "route": "adopt",\n  "route": "adopt",/' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "R6c: a doubled route key is refused ($OUT)"
refresh r6d 9.9.8 9.9.9 adopt scaffold
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "R6d: a route that changed since the base is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "R6d: reason printed"

# the base route must read cleanly: missing, malformed or doubled at the merge base refuses.
refresh_base_route() { # <name> <sed-expr applied to the base manifest only>
  BASE_SED=$2 refresh "$1" 9.9.8 9.9.9
  baseline 'lint\tsrc/app.ts\t3\n'
  commit_all "$D"
}
# R8a (changed by the legacy rule): a base with no route key at 9.9.8 is NOT a legacy harness, because 9.9.8 is not older than the route-introducing version, so it stays refused, now for the version.
refresh_base_route r8a '/"route"/d'
rat; check 1 "$EC" "R8a: a base without a route at a version that already records one is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "R8a: reason printed"
has "first version that records one" "$OUT" "R8a: reason names the version condition"
refresh_base_route r8b 's/"route": "adopt"/"route": 7/'
rat; check 1 "$EC" "R8b: a base with a malformed route is refused ($OUT)"
refresh_base_route r8c 's/^  "route": "adopt",$/  "route": "adopt",\n  "route": "adopt",/'
rat; check 1 "$EC" "R8c: a base with a doubled route is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "R8c: reason printed"

# L: a legacy base (seeded before manifests carried a route) refreshes; the route key is absent at the base only.
legacy() { # <name> <base version> <head version> <head route>
  BASE_SED='/"route"/d' refresh "$1" "$2" "$3" adopt "$4"
  baseline 'lint\tsrc/app.ts\t3\n'
  commit_all "$D"
}
legacy l1 5.7.0 9.9.9 adopt
rat; check 0 "$EC" "L1: a legacy base refreshed with route adopt is granted ($OUT)"
legacy l1b 6.0.3 9.9.9 scaffold
rat; check 0 "$EC" "L1b: a legacy base refreshed with route scaffold is granted ($OUT)"
legacy l1c 7.2.2 8.0.0 adopt
rat; check 0 "$EC" "L1c: the newest released legacy base (7.2.2) is granted ($OUT)"
legacy l2 6.0.3 6.0.3 adopt
rat; check 1 "$EC" "L2: a legacy base at the same version is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "L2: reason printed"
legacy l3 5.7.0 9.9.9 adopt
printf '# local edit\n' >> "$D/scripts/check-workarounds.sh"
commit_all "$D"
rat; check 1 "$EC" "L3: a legacy base with a hash-mismatched seeded file is refused ($OUT)"
has "differs from its seeded hash" "$OUT" "L3: reason names the hash mismatch"
legacy l3b 5.7.0 9.9.9 adopt
sed -i.bak 's/^  "templatecentral_version": "9.9.9",$/  "templatecentral_version": "9.9.9",\n  "refresh": "partial",/' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "L3b: a legacy base with a partial mark is refused ($OUT)"
legacy l3c 5.7.0 9.9.9 refresh
rat; check 1 "$EC" "L3c: a legacy base with an unknown HEAD route is refused ($OUT)"
legacy l3d 5.7.0 9.9.9 adopt
sed -i.bak '/"route"/d' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "L3d: a legacy base with no HEAD route is refused ($OUT)"
legacy l3e 5.7.0 5.7.0 adopt
rat; check 1 "$EC" "L3e: a legacy base with an older-or-equal HEAD version is refused ($OUT)"
# R8b/R8c again on a legacy-aged base: a present-but-bad route key does not take the legacy path.
BASE_SED='s/"route": "adopt"/"route": 7/' refresh l3f 5.7.0 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "L3f: a malformed base route on an old base is still refused ($OUT)"
BASE_SED='s/^  "route": "adopt",$/  "route": "adopt",\n  "route": "adopt",/' refresh l3g 5.7.0 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "L3g: a doubled base route on an old base is still refused ($OUT)"
BASE_SED='s/"route": "adopt"/"route": "refresh"/' refresh l3h 5.7.0 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "L3h: an unknown base route value on an old base is still refused ($OUT)"
BASE_SED='s/"route": "adopt"/"route": "scaffold"/' refresh l3i 5.7.0 9.9.9 adopt adopt
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "L3i: a base route that differs from HEAD's on an old base is still refused ($OUT)"
# L4: no route key at a version that already records one is not legacy.
legacy l4 8.0.0 9.9.9 adopt
rat; check 1 "$EC" "L4: a route-less base at the route-introducing version is refused ($OUT)"
has "$NOTGRANTED" "$OUT" "L4: reason printed"

# P1 (scaffold route, so a misjudged adoption is refused rather than granted): a base tree far larger than a pipe buffer (20000 names, about 1 MB of listing; 4000 is too few to make git hit SIGPIPE), the harness path sorting first, under pipefail: the lookup must not read an early-exiting grep as "no harness".
BASE_MANY=20000 refresh pf1 9.9.8 9.9.9 scaffold
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 0 "$EC" "P1: a refresh on a base with a 20000-file tree is granted under pipefail ($OUT)"
# P2: a merge base whose tree cannot be read: refused.
refresh pf2 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
BT=$(cd "$D" && git rev-parse "origin/main^{tree}")
rm -f "$D/.git/objects/${BT%"${BT#??}"}/${BT#??}"
# shellcheck source=/dev/null
OUT=$(cd "$D" && set -o pipefail && . scripts/lib.sh && adoption_bootstrap "$(git rev-parse origin/main)" . 2>&1 >/dev/null); EC=$?
check 1 "$EC" "P2: adoption_bootstrap refuses an unreadable merge base tree ($OUT)"
has "cannot read the merge base tree" "$OUT" "P2: reason printed"
rat; check 2 "$EC" "P2: the ratchet fails closed on it too ($OUT)"

# (f) version missing, not numeric, or doubled at HEAD.
refresh r6e 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.bak '/"templatecentral_version"/d' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "R6e: a missing version is refused ($OUT)"
refresh r6f 9.9.8 latest
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
rat; check 1 "$EC" "R6f: a non-numeric version is refused ($OUT)"
refresh r6g 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.bak 's/^  "stack"/  "templatecentral_version": "0.0.1",\n  "stack"/' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "R6g: a doubled version key is refused ($OUT)"

# a partial refresh record is not a refresh.
refresh r6h 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
sed -i.bak 's/^  "route"/  "refresh": "partial",\n  "route"/' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
rat; check 1 "$EC" "R6h: a partial refresh record is refused ($OUT)"

# (c) project source is counted normally in a granted refresh push.
refresh r7 9.9.8 9.9.9
lines 900 "$D/src/big.ts"
lines 2000 "$D/pnpm-lock.yaml"
commit_all "$D"
cs; check 1 "$EC" "R7: 900 project lines still fail change-size in a granted refresh ($OUT)"

# (e) the lockfile exemption is for a granted bootstrap only; the list is closed.
adopt e1 harness
lines 2000 "$D/package-lock.json"
commit_all "$D"
cs; check 1 "$EC" "E1: a normal PR on a harness base counts a lockfile ($OUT)"
adopt e2
lines 2000 "$D/pnpm-lock.yaml"
commit_all "$D"
cs; check 0 "$EC" "E2: a granted adopt push does not count the root pnpm-lock.yaml ($OUT)"
adopt e3
lines 2000 "$D/pnpm-lock.yaml"
printf '# edit\n' >> "$D/scripts/check-workarounds.sh"
commit_all "$D"
cs; check 1 "$EC" "E3: no grant (seeded file edited), the lockfile counts ($OUT)"
adopt e4
mkdir -p "$D/frontend"
lines 2000 "$D/package-lock.json.bak"
lines 2000 "$D/src/yarn.lock.ts"
commit_all "$D"
cs; check 1 "$EC" "E4: package-lock.json.bak and src/yarn.lock.ts are counted even when granted ($OUT)"
adopt e5
mkdir -p "$D/frontend"
lines 2000 "$D/frontend/package-lock.json"
commit_all "$D"
cs; check 1 "$EC" "E5: a nested package-lock.json is counted under a grant ($OUT)"
adopt e5b
lines 2000 "$D/src/app.ts"
commit_all "$D"
cs; check 1 "$EC" "E5b: a normal source file is counted under a grant ($OUT)"
for lk in package-lock.json npm-shrinkwrap.json yarn.lock bun.lock bun.lockb poetry.lock Pipfile.lock pdm.lock; do
  adopt "e5c-$lk"
  lines 2000 "$D/$lk"
  commit_all "$D"
  cs; check 0 "$EC" "E5c: a root $lk is not counted under a grant ($OUT)"
  has "lockfile" "$OUT" "E5c: the $lk exemption is reported"
done
adopt e5c2
mkdir -p "$D/web"
lines 2000 "$D/web/yarn.lock"
commit_all "$D"
cs; check 1 "$EC" "E5c2: a nested yarn.lock is counted under a grant ($OUT)"
adopt e5d
mkdir -p "$D/web"
lines 2000 "$D/web/pnpm-lock.yaml"
commit_all "$D"
cs; check 1 "$EC" "E5d: a nested pnpm-lock.yaml is counted under a grant ($OUT)"
adopt e5e
lines 1500 "$D/uv.lock"
commit_all "$D"
cs; check 0 "$EC" "E5e: the root uv.lock is not counted under a grant ($OUT)"
adopt e5f
lines 2000 "$D/pnpm-lock.yaml"
commit_all "$D"
cs; check 0 "$EC" "E5f: the root pnpm-lock.yaml is not counted under a grant ($OUT)"
has "lockfile" "$OUT" "E5f: the lockfile exemption is reported"
adopt e5g
(cd "$D" && ln -s src/app.ts uv.lock)
commit_all "$D"
cs; check 0 "$EC" "E5g: a root uv.lock that is a symlink weighs one line ($OUT)"
case "$OUT" in *"lockfile(s) are not counted"*) FAIL=$((FAIL + 1)); echo "FAIL: E5g: a symlinked uv.lock must not be exempted ($OUT)" ;; *) PASS=$((PASS + 1)) ;; esac
adopt e5h
mkdir -p "$D/sub"
lines 2000 "$D/sub/uv.lock"
commit_all "$D"
cs; check 1 "$EC" "E5h: a nested sub/uv.lock is counted under a grant ($OUT)"
refresh e6 9.9.8 9.9.9
lines 2000 "$D/pnpm-lock.yaml"
commit_all "$D"
(cd "$D" && rm pnpm-lock.yaml && ln -s src/app.ts pnpm-lock.yaml)
commit_all "$D"
cs; check 0 "$EC" "E6: a lockfile that became a link weighs one line ($OUT)"

# Day two after a refresh bootstrap: the push has landed, the normal rules apply again.
refresh d3 9.9.8 9.9.9
baseline 'lint\tsrc/app.ts\t3\n'
commit_all "$D"
(cd "$D" && git update-ref refs/remotes/origin/main HEAD)
lines 2000 "$D/pnpm-lock.yaml"
commit_all "$D"
cs; check 1 "$EC" "day two after refresh: a lockfile counts again ($OUT)"
printf '%s\nlint\tsrc/app.ts\t9\n' "$HDR" > "$D/.claude/gate-baseline.txt"
commit_all "$D"
rat; check 1 "$EC" "day two after refresh: a growing baseline is refused ($OUT)"

# ---- Harness-owned files in a granted bootstrap (change-size) and ignores already present at the base (ratchet) ----
# add_root <dir> <path>...: each path becomes a 200-line harness-owned file with a manifest row and a .harness-base copy (a file that exists already keeps its bytes). This is the shape of a root-level seeded file (azure-pipelines.yml, ci.yml, docs/harness.md, lefthook.yml, .claude/seeded-paths.txt).
add_root() {
  local d=$1 p h rows mf="$1/.claude/harness.json"
  shift
  rows=$(sed -n 's/^\( *"[^"]*": { "origin_hash".*}\),\{0,1\}$/\1/p' "$mf")
  for p in "$@"; do
    mkdir -p "$d/$(dirname "$p")" "$d/.claude/.harness-base/$(dirname "$p")"
    [ -f "$d/$p" ] || seq 1 200 | sed "s#^#$p #" > "$d/$p"
    cp "$d/$p" "$d/.claude/.harness-base/$p"
    h=$(sha "$d/$p")
    rows="$rows"$'\n'"    \"$p\": { \"origin_hash\": \"$h\", \"path\": \"$p\" }"
  done
  { sed -n '1,/"seeded_files": {/p' "$mf"; printf '%s\n' "$rows" | sed '$!s/$/,/'; printf '  }\n}\n'; } > "$mf.new" && mv "$mf.new" "$mf"
}
ROOTS=(azure-pipelines.yml .github/workflows/ci.yml docs/harness.md lefthook.yml .claude/seeded-paths.txt)
# hashed_reqs <file> <n>: a pip-compile style file, n pinned packages each with a continuation and a hash line.
hashed_reqs() {
  local i hx
  hx=$(printf '%064d' 0 | tr 0 a)
  { echo '# This file is autogenerated by pip-compile'; i=1; while [ "$i" -le "$2" ]; do printf 'pkg%s==1.0.%s \\\n    --hash=sha256:%s\n' "$i" "$i" "$hx"; i=$((i + 1)); done; } > "$1"
}

# H1 nextjs shape: a refresh whose root-level base copies and harness.json change. Nothing counts but the project lines.
refresh h1 9.9.8 9.9.9
add_root "$D" "${ROOTS[@]}"
commit_all "$D"
cs; check 0 "$EC" "H1: root-level .harness-base copies and the manifest are not counted ($OUT)"
# H4 the same push plus 900 project lines fails: budgets unchanged.
lines 900 "$D/src/big.ts"
commit_all "$D"
cs; check 1 "$EC" "H4: harness-owned files do not hide 900 project lines ($OUT)"

# H2 an adoption with a root azure-pipelines.yml copy and a new 300-row gate-baseline.txt.
adopt h2
add_root "$D" "${ROOTS[@]}"
{ printf '%s\n' "$HDR"; i=1; while [ "$i" -le 300 ]; do printf 'deadcode\tsrc/f%s.ts\t1\n' "$i"; i=$((i + 1)); done; } > "$D/.claude/gate-baseline.txt"
commit_all "$D"
cs; check 0 "$EC" "H2: root base copies and an adoption-created baseline are not counted ($OUT)"

# H3 a pip-compile requirements.txt at the project root (1000 lines) is a lockfile under a grant.
adopt h3
hashed_reqs "$D/requirements.txt" 500
commit_all "$D"
cs; check 0 "$EC" "H3: a root requirements.txt is not counted under a grant ($OUT)"
has "lockfile" "$OUT" "H3: reported as a lockfile"
adopt h3d
mkdir -p "$D/sub"
hashed_reqs "$D/sub/requirements.txt" 500
commit_all "$D"
cs; check 1 "$EC" "H3d: a nested requirements.txt counts ($OUT)"
adopt h3f
hashed_reqs "$D/requirements-dev.txt" 500
commit_all "$D"
cs; check 1 "$EC" "H3f: a root requirements-dev.txt is not a lockfile and counts ($OUT)"
adopt h3e harness
hashed_reqs "$D/requirements.txt" 500
commit_all "$D"
cs; check 1 "$EC" "H3e: no grant (base has the harness, same manifest): a hashed requirements.txt counts ($OUT)"

# H5 a root-level .harness-base copy that differs from its manifest hash is counted.
adopt h5
add_root "$D" "${ROOTS[@]}"
lines 900 "$D/.claude/.harness-base/.github/workflows/ci.yml"
commit_all "$D"
cs; check 1 "$EC" "H5: a differing ci.yml base copy is counted ($OUT)"
# H5b a base copy of a path the manifest does not list is counted.
adopt h5b
add_root "$D" "${ROOTS[@]}"
mkdir -p "$D/.claude/.harness-base/docs"
lines 900 "$D/.claude/.harness-base/docs/unlisted.md"
commit_all "$D"
cs; check 1 "$EC" "H5b: a base copy with no manifest row is counted ($OUT)"

# H6 a refresh that appends rows to an existing baseline: the baseline is not counted (gate-ratchet.sh judges its content).
h6() {
  refresh "$1" 9.9.8 9.9.9
  commit_all "$D" refreshed
  (cd "$D" && git checkout -q main && { printf '%s\n' "$HDR"; printf 'lint\tsrc/a.ts\t3\nlint\tsrc/b.ts\t2\n'; } > .claude/gate-baseline.txt && git add -A && git commit -q -m bl && git update-ref refs/remotes/origin/main HEAD && git checkout -q work && git merge -q main -m m)
  { printf '%s\n' "$HDR"; printf 'lint\tsrc/a.ts\t3\nlint\tsrc/b.ts\t2\n'; i=1; while [ "$i" -le 900 ]; do printf 'deadcode\tsrc/n%s.ts\t1\n' "$i"; i=$((i + 1)); done; } > "$D/.claude/gate-baseline.txt"
}
h6 h6a
commit_all "$D"
cs; check 0 "$EC" "H6a: an append-only baseline change is not counted ($OUT)"
# H7 a malformed manifest fails closed: no grant, so the copies count.
adopt h7
add_root "$D" "${ROOTS[@]}"
printf '{ not json\n' > "$D/.claude/harness.json"
commit_all "$D"
cs; check 1 "$([ "$EC" -ne 0 ] && echo 1 || echo 0)" "H7: a malformed manifest fails closed ($OUT)"
adopt h7b
add_root "$D" "${ROOTS[@]}"
sed -i.bak 's/"route": "adopt",/"route": "adopt",\n  "route": "adopt",/' "$D/.claude/harness.json" && rm "$D/.claude/harness.json.bak"
commit_all "$D"
cs; check 1 "$EC" "H7b: a doubled route key gives no grant ($OUT)"

# H8 a normal push (the base holds the harness, manifest unchanged) gets no exemption.
adopt h8 harness
add_root "$D" "${ROOTS[@]}"
commit_all "$D"
cs; check 1 "$EC" "H8: a non-bootstrap push counts root copies and the manifest ($OUT)"

# Ratchet: a complexity allow entry that records an ignore the base already has.
ESL_IGN='printf '"'"'export default [{ ignores: ["public/**", "dist"] }]\n'"'"' > eslint.config.mjs'
BASE_EXTRA=$ESL_IGN adopt h9
mkdir -p "$D/.claude"; printf 'public\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 0 "$EC" "H9: an allow entry for an ignore present at the base passes under a grant ($OUT)"
BASE_EXTRA=$ESL_IGN adopt h9b
mkdir -p "$D/.claude"; printf 'public/**\n# c\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 0 "$EC" "H9b: the glob spelling of the same entry passes ($OUT)"
BASE_EXTRA=$ESL_IGN adopt h10
mkdir -p "$D/.claude"; printf 'vendor\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 1 "$EC" "H10: an entry for a path the base does not ignore is WEAKENED ($OUT)"
has "complexity allow-list entry added: vendor" "$OUT" "H10: names the entry"
BASE_EXTRA=$ESL_IGN adopt h10b
mkdir -p "$D/.claude"; printf 'public\nvendor\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 1 "$EC" "H10b: one baselined and one new entry: the new one fails ($OUT)"
has "entry added: vendor" "$OUT" "H10b: names vendor"
BASE_EXTRA='printf "[tool.ruff]\nextend-exclude = [\"static\"]\n" > pyproject.toml' adopt h10c
mkdir -p "$D/.claude"; printf 'static\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 0 "$EC" "H10c: a ruff extend-exclude at the base counts as an ignore ($OUT)"
BASE_EXTRA='printf "export default [{ files: [\"public/**\"] }]\n" > eslint.config.mjs' adopt h10d
mkdir -p "$D/.claude"; printf 'public\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 1 "$EC" "H10d: a files glob that is not an ignore does not baseline an entry ($OUT)"
# H10e the ignore appears only at HEAD, not at the base: WEAKENED.
adopt h10e
printf 'export default [{ ignores: ["public/**"] }]\n' > "$D/eslint.config.mjs"
mkdir -p "$D/.claude"; printf 'public\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 1 "$EC" "H10e: an ignore added in the same push is not a baseline ($OUT)"

# H11 the same entry outside a granted bootstrap.
BASE_EXTRA=$ESL_IGN adopt h11 harness
mkdir -p "$D/.claude"; printf 'public\n' > "$D/.claude/complexity-ignore-allow.txt"
commit_all "$D"
rat; check 1 "$EC" "H11: an allow entry outside a bootstrap is WEAKENED ($OUT)"
has "complexity allow-list entry added: public" "$OUT" "H11: names the entry"


# ---- Review round 1: an exemption holds only for content the harness verifiably owns ----
# add_row <dir> <path> <hash>: one more manifest row, whatever the path.
add_row() {
  local d=$1 mf="$1/.claude/harness.json" rows
  rows=$(sed -n 's/^\( *"[^"]*": { "origin_hash".*}\),\{0,1\}$/\1/p' "$mf")
  rows="$rows"$'\n'"    \"$2\": { \"origin_hash\": \"$3\", \"path\": \"$2\" }"
  { sed -n '1,/"seeded_files": {/p' "$mf"; printf '%s\n' "$rows" | sed '$!s/$/,/'; printf '  }\n}\n'; } > "$mf.new" && mv "$mf.new" "$mf"
}

# R1 a manifest row for a path that is no harness file does not exempt its .harness-base copy.
adopt r1
add_root "$D" "${ROOTS[@]}"
mkdir -p "$D/.claude/.harness-base/payload"
lines 900 "$D/.claude/.harness-base/payload/x"
add_row "$D" payload/x "$(sha "$D/.claude/.harness-base/payload/x")"
commit_all "$D"
cs; check 1 "$EC" "R1: a forged row hides no base copy ($OUT)"
# R1b a row for a scripts/ path that seeded-paths.txt does not list, with the file at HEAD equal to the row.
adopt r1b
add_root "$D" "${ROOTS[@]}"
lines 900 "$D/scripts/extra.sh"
cp "$D/scripts/extra.sh" "$D/.claude/.harness-base/scripts/extra.sh"
add_row "$D" scripts/extra.sh "$(sha "$D/scripts/extra.sh")"
commit_all "$D"
cs; check 1 "$EC" "R1b: a row outside seeded-paths.txt hides its base copy ($OUT)"
# R1c a named root file whose HEAD content is not the row's hash: the base copy counts.
adopt r1c
add_root "$D" "${ROOTS[@]}"
lines 900 "$D/.claude/.harness-base/lefthook.yml"
add_row "$D" lefthook.yml "$(sha "$D/.claude/.harness-base/lefthook.yml")"
commit_all "$D"
cs; check 1 "$EC" "R1c: a base copy whose row hash is not what HEAD holds is counted ($OUT)"

# R1d a .claude hook row that seeded-paths.txt does not list (block-no-verify.sh): the live file equals its row and is not counted, so its byte-identical 900-line base copy is not counted either.
adopt r1d
add_root "$D" "${ROOTS[@]}"
mkdir -p "$D/.claude/hooks" "$D/.claude/.harness-base/.claude/hooks"
lines 900 "$D/.claude/hooks/block-no-verify.sh"
cp "$D/.claude/hooks/block-no-verify.sh" "$D/.claude/.harness-base/.claude/hooks/block-no-verify.sh"
add_row "$D" .claude/hooks/block-no-verify.sh "$(sha "$D/.claude/hooks/block-no-verify.sh")"
commit_all "$D"
cs; check 0 "$EC" "R1d: the base copy of an unlisted .claude hook is not counted ($OUT)"
# R1e the same with the live file edited after the row was written: the copy differs from the live file, so it counts.
adopt r1e
add_root "$D" "${ROOTS[@]}"
mkdir -p "$D/.claude/hooks" "$D/.claude/.harness-base/.claude/hooks"
lines 400 "$D/.claude/hooks/block-no-verify.sh"
cp "$D/.claude/hooks/block-no-verify.sh" "$D/.claude/.harness-base/.claude/hooks/block-no-verify.sh"
add_row "$D" .claude/hooks/block-no-verify.sh "$(sha "$D/.claude/hooks/block-no-verify.sh")"
echo edit >> "$D/.claude/hooks/block-no-verify.sh"
commit_all "$D"
cs; check 1 "$EC" "R1e: a base copy that is not the live file counts ($OUT)"
# R1f a real file under a folder merely named .harness-base outside .claude/ counts.
adopt r1f
add_root "$D" "${ROOTS[@]}"
mkdir -p "$D/docs/.harness-base"
lines 900 "$D/docs/.harness-base/x"
commit_all "$D"
cs; check 1 "$EC" "R1f: a .harness-base folder outside .claude/ is counted ($OUT)"

# R1g the accepted rows, read from adoption_manifest_entries itself: an unaccepted row and an accepted one can leave the same change size.
# entries: the paths the function accepts in $D. FAKE_SHA stands in for every blob hash, the only way harness.json can match a row that it holds itself.
entries() {
  (
    # shellcheck source=/dev/null
    . "$SEED/lib.sh" || exit 2
    # shellcheck disable=SC2329 # lib.sh calls it
    if [ -n "${FAKE_SHA:-}" ]; then shasum() { cat > /dev/null; printf '%s  -\n' "$FAKE_SHA"; }; fi
    adoption_manifest_entries "$D" | cut -d' ' -f2
  )
}
adopt r1g
add_root "$D" "${ROOTS[@]}"
mkdir -p "$D/.claude/hooks" "$D/.claude/.harness-base/.claude/.harness-base"
lines 900 "$D/.claude/.harness-base/x"
cp "$D/.claude/.harness-base/x" "$D/.claude/.harness-base/.claude/.harness-base/x"
lines 5 "$D/.claude/hooks/a.sh"
h=$(sha "$D/.claude/.harness-base/x")
for p in .claude/.harness-base/x .claude/./.harness-base/x .claude//.harness-base/x; do add_row "$D" "$p" "$h"; done
add_row "$D" .claude/hooks/a.sh "$(sha "$D/.claude/hooks/a.sh")"
# A folder row: cat-file gives no bytes for a tree, so the hash of empty input matches it. .gitignore sorts before every folder in .claude/, so the listing of .claude/. starts with a blob.
echo x > "$D/.claude/.gitignore"
for p in .claude/. .claude/hooks/; do add_row "$D" "$p" "$(sha /dev/null)"; done
commit_all "$D"
got=$'\n'$(entries)$'\n'
has $'\n.claude/hooks/a.sh\n' "$got" "R1g: an unlisted .claude row is accepted"
for p in .claude/.harness-base/x .claude/./.harness-base/x .claude//.harness-base/x .claude/. .claude/hooks/; do
  case "$got" in *$'\n'"$p"$'\n'*) n=1 ;; *) n=0 ;; esac
  check 0 "$n" "R1g: the row $p is not accepted"
done
FAKE_SHA=$(printf '%064d' 0)
add_row "$D" .claude/harness.json "$FAKE_SHA"
add_row "$D" .claude/hooks/a.sh "$FAKE_SHA"
commit_all "$D"
got=$'\n'$(entries)$'\n'
unset FAKE_SHA
has $'\n.claude/hooks/a.sh\n' "$got" "R1g: the stand-in hash reaches the accept step"
case "$got" in *$'\n.claude/harness.json\n'*) n=1 ;; *) n=0 ;; esac
check 0 "$n" "R1g: a harness.json row is not accepted"

# R2c the legitimate manifest of an adoption with the root files still passes.
adopt r2c
add_root "$D" "${ROOTS[@]}"
commit_all "$D"
cs; check 0 "$EC" "R2c: a manifest of header keys and verified rows is not counted ($OUT)"

# ---- harness.json is a harness record: a granted bootstrap does not count it ----
# cnt <output>: the changed-line count a gate run reports, ok or over budget.
cnt() { printf '%s' "$1" | sed -n -E 's/.*\(([0-9]+) lines in.*/\1/p; s/.*check-change-size: ([0-9]+) changed lines.*/\1/p' | head -n 1; }
# M0 a fresh bootstrap with its manifest rows, and an unrelated small change next to it, pass at their plain project size.
adopt m0
add_root "$D" "${ROOTS[@]}"
commit_all "$D"
cs; check 0 "$EC" "M0: a fresh bootstrap with the exact seeded rows once passes ($OUT)"
c0=$(cnt "$OUT"); check 50 "$c0" "M0: the exact seeded rows cost no lines"
adopt m0b
add_root "$D" "${ROOTS[@]}"
lines 30 "$D/src/more.ts"
commit_all "$D"
cs; check 0 "$EC" "M0b: an unrelated small change passes ($OUT)"
check 80 "$(cnt "$OUT")" "M0b: only the project lines count"
# M9 the legitimate refresh.
refresh m9 9.9.8 9.9.9
commit_all "$D"
cs; check 0 "$EC" "M9: a legitimate refresh passes ($OUT)"
check 50 "$(cnt "$OUT")" "M9: only the project lines count"

# R3 ratchet: ignores the complexity gate never read do not baseline an allow entry.
rb() { BASE_EXTRA=$1 adopt "$2"; mkdir -p "$D/.claude"; printf '%s\n' "$3" > "$D/.claude/complexity-ignore-allow.txt"; commit_all "$D"; rat; }
rb 'printf "[tool.mypy]\nexclude = [\"legacy\"]\n" > pyproject.toml' r3a legacy
check 1 "$EC" "R3a: a mypy exclude is not an ignore of the gate ($OUT)"
rb 'printf "[tool.coverage.report]\nexclude_lines = [\"secret\"]\n" > pyproject.toml' r3b secret
check 1 "$EC" "R3b: coverage exclude_lines is not an ignore of the gate ($OUT)"
rb 'printf "export default [{ files: [\"src/**\"], ignores: [\"gen\"] }]\n" > eslint.config.mjs' r3c gen
check 1 "$EC" "R3c: a file-scoped eslint ignores is not a global ignore ($OUT)"
rb 'printf "[tool.pytest.ini_options]\nextend-exclude = [\"tmpdir\"]\n" > pyproject.toml' r3d tmpdir
check 1 "$EC" "R3d: an extend-exclude outside the ruff tables is not an ignore ($OUT)"
rb 'printf "export default [\n  { name: \"x\", ignores: [\"gen\"] },\n  { rules: {} }\n]\n" > eslint.config.mjs' r3e gen
check 0 "$EC" "R3e: a global ignores object (name allowed) still baselines its entry ($OUT)"
rb 'printf "import { globalIgnores } from \"eslint/config\"\nexport default [globalIgnores([\"gen\"])]\n" > eslint.config.mjs' r3f gen
check 0 "$EC" "R3f: globalIgnores() still baselines its entry ($OUT)"
rb 'printf "[tool.ruff.lint]\nexclude = [\n  \"gen\", # why\n]\n" > pyproject.toml' r3g gen
check 0 "$EC" "R3g: a multi-line exclude in a ruff table still baselines its entry ($OUT)"

# manifest_field reads a key only at the top level of the object.
# mf <manifest-text> <key>: sets OUT and EC. Callers put the text in a variable first: bash 3.2 brace-expands a quoted command substitution that holds braces.
mf() { OUT=$(bash -c '. "$1/lib.sh" && manifest_field "$2" "$3"' _ "$SEED" "$1" "$2" 2>&1); EC=$?; }
for key in protostar_version templatecentral_version route; do
  mf "\"$key\": \"9.9.9\"," "$key"
  check 0 "$EC" "a bare $key line with no outer braces is still read ($OUT)"
  t=$(printf '{\n  "%s": "9.9.9",\n  "stack": "nextjs"\n}' "$key"); mf "$t" "$key"
  check 0 "$EC" "top-level $key is read"; check 9.9.9 "$OUT" "top-level $key value"
  t=$(printf '{\n  "note": "a } { [ \\" brace",\n  "list": [\n    "x"\n  ],\n  "files": {\n    "a": { "b": "c" }\n  },\n  "%s": "9.9.9"\n}' "$key"); mf "$t" "$key"
  check 0 "$EC" "top-level $key is read after nested values and braces in a string ($OUT)"
  t=$(printf '{\n  "files": {\n    "%s": "9.9.9"\n  }\n}' "$key"); mf "$t" "$key"
  check 1 "$EC" "a $key nested in an object is refused ($OUT)"
  t=$(printf '{\n  "files": [\n    {\n      "%s": "9.9.9"\n    }\n  ]\n}' "$key"); mf "$t" "$key"
  check 1 "$EC" "a $key nested in an array is refused ($OUT)"
  t=$(printf '{\n  "%s": "9.9.9",\n  "files": {\n    "%s": "9.9.9"\n  }\n}' "$key" "$key"); mf "$t" "$key"
  check 1 "$EC" "a $key both nested and at the top is refused ($OUT)"
done

if [ "$FAIL" -ne 0 ]; then echo "adoption-bootstrap.test.sh: $FAIL failed, $PASS passed"; exit 1; fi
echo "adoption-bootstrap.test.sh: $PASS passed"
