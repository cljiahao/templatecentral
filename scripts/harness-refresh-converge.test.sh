#!/usr/bin/env bash
# Behavioural test: harness-refresh.sh --apply converges on an adopted project in at most two runs, infers the route when the evidence is clear, and a settled file stays settled.
# Builds its own fixtures from the plugin's templates; no release tags are needed. One ok/FAIL line per assertion. Run from the repo root; foreground only.
set -u
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
# fixtures are not installed or built; the build preflight refusal is tested in migrate-baseline (NB cases)
export TC_REFRESH_SKIP_BUILD_CHECK=1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/refreshconv.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output"; fail=1 ;; *) echo "ok   $1" ;; esac; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
treehash() { (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf '%s L %s\n' "$f" "$(readlink "$f")"; else printf '%s %s\n' "$f" "$(sha "$f")"; fi; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }
mkdir -p "$T/bin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
mkdir -p "$T/nodebin" && ln -s "$(command -v node)" "$T/nodebin/node"
RUNPATH="$T/bin:$T/nodebin:/usr/bin:/bin"

# The plugin copy: the live check needs an installed project (node_modules, lefthook hooks), which a fixture has not, so it is stubbed to pass; the released-hash list starts empty and each case adds what it needs.
mkdir -p "$T/plug/skills/migrate" "$T/plug/skills/scaffold"
cp -R "$ROOT/skills/migrate/general" "$T/plug/skills/migrate/general"
cp -R "$ROOT/skills/scaffold/." "$T/plug/skills/scaffold/"
cp -R "$ROOT/.claude-plugin" "$T/plug/.claude-plugin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/plug/skills/migrate/general/harness-live.sh"
GEN="$T/plug/skills/migrate/general"
: >"$GEN/pristine-hashes.txt"
run() { local d=$1; shift; PATH="$RUNPATH" bash "$GEN/harness-refresh.sh" "$d" "$@" 2>&1; }
PLUGVER=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' "$ROOT/.claude-plugin/plugin.json" | head -1)
recorded() { sed -n 's/.*"templatecentral_version": *"\([^"]*\)".*/\1/p' "$1/.claude/harness.json" | head -1; }
commit() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2" >/dev/null 2>&1; true); }

# seed <dir>: a nestjs project adopted at route adopt, committed, the project title filled in and the recorded version old
seed() {
  local d=$1 p
  mkdir -p "$d"
  for p in base stack agents settings late; do TC_STACK=nestjs TC_PART=$p bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed part $p"; fail=1; return 1; }; done
  TC_STACK=nestjs TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed ci"; fail=1; return 1; }
  TC_STACK=nestjs TC_PART=adopt bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed adopt"; fail=1; return 1; }
  echo '{"dependencies":{"@nestjs/core":"1"}}' >"$d/package.json"
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  mkdir -p "$d/.claude/skills/nest-verify"; printf -- '---\nname: nest-verify\n---\n' >"$d/.claude/skills/nest-verify/SKILL.md"
  TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed manifest"; fail=1; return 1; }
  sed -i.bak 's/__TC_PROJECT_TITLE__/Demo App/' "$d/docs/CONSTITUTION.md" && rm -f "$d/docs/CONSTITUTION.md.bak"
  (cd "$d" && git init -q -b main && mkdir -p .claude/.harness-base)
  commit "$d" seed
}
# old_constitution <dir>: the project's CONSTITUTION.md as an earlier release wrote it (one line fewer, the title filled in), and that release's masked hash added to the plugin copy's released list
old_constitution() {
  local d=$1 h
  sed '$d' "$d/docs/CONSTITUTION.md" >"$d/docs/CONSTITUTION.md.old" && mv "$d/docs/CONSTITUTION.md.old" "$d/docs/CONSTITUTION.md"
  h=$(awk 'NR != 5' "$d/docs/CONSTITUTION.md" | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)
  printf '%s\t%s\t%s\t%s\n' "$h" 0.0.9 docs/CONSTITUTION.md masked >>"$GEN/pristine-hashes.txt"
}
set_old_version() { sed -i.bak 's/"templatecentral_version": *"[^"]*"/"templatecentral_version": "0.0.9"/' "$1/.claude/harness.json" && rm -f "$1/.claude/harness.json.bak"; }

echo "== H1 an unedited adopted project converges in two runs"
seed "$T/h1" || exit 1
old_constitution "$T/h1"; set_old_version "$T/h1"; commit "$T/h1" old
out=$(run "$T/h1" --apply); rc=$?
check "H1 first run exits 0" 0 "$rc"
contains "H1 first run: the older release text is replaced" "unedited release text of 0.0.9" "$out"
contains "H1 first run: state current" "state: current" "$out"
check "H1 first run: version stamped" "$PLUGVER" "$(recorded "$T/h1")"
check "H1 your placeholder value is kept" 1 "$(grep -c 'invariants for \*\*Demo App\*\*' "$T/h1/docs/CONSTITUTION.md")"
check "H1 the file is the current template text" "$(wc -l <"$ROOT/skills/scaffold/shared/template-late/docs/CONSTITUTION.md" | tr -d ' ')" "$(wc -l <"$T/h1/docs/CONSTITUTION.md" | tr -d ' ')"
commit "$T/h1" refreshed; th=$(treehash "$T/h1")
out=$(run "$T/h1" --apply); rc=$?
check "H1 second run exits 0" 0 "$rc"
check "H1 second run changes no byte" "$th" "$(treehash "$T/h1")"
absent "H1 second run writes no sidecar" "templatecentral-new" "$out"

echo "== H2 a file you edited gets a sidecar; settled by you, the next run is done"
seed "$T/h2" || exit 1
old_constitution "$T/h2"; printf 'Our own rule: every change has a ticket.\n' >>"$T/h2/docs/CONSTITUTION.md"; set_old_version "$T/h2"; commit "$T/h2" edited
out=$(run "$T/h2" --apply); rc=$?
check "H2 first run exits 1" 1 "$rc"
check "H2 sidecar written" yes "$([ -f "$T/h2/docs/CONSTITUTION.md.templatecentral-new" ] && echo yes || echo no)"
contains "H2 first run: state partial" "state: partial" "$out"
check "H2 version not stamped" 0.0.9 "$(recorded "$T/h2")"
check "H2 your edit is untouched" 1 "$(grep -c 'every change has a ticket' "$T/h2/docs/CONSTITUTION.md")"
commit "$T/h2" sidecar
out=$(run "$T/h2" --apply); rc=$?
check "H2 a rerun with the sidecar still pending exits 1" 1 "$rc"
contains "H2 the pending sidecar is named, not rewritten" "pending" "$out"
# deleting the sidecar without touching the file is not a review: the notice stays
cp -R "$T/h2" "$T/h2x"; rm -f "$T/h2x/docs/CONSTITUTION.md.templatecentral-new"; commit "$T/h2x" "deleted unreviewed"
out=$(run "$T/h2x" --apply); rc=$?
check "H2 sidecar deleted unreviewed: exits 1 (notice shown)" 1 "$rc"
contains "H2 sidecar deleted unreviewed: sidecar written again" "wrote    docs/CONSTITUTION.md.templatecentral-new" "$out"
# a merge made while the sidecar is still pending, then a rerun, then the delete: still a review
printf 'Merged line.\n' >>"$T/h2/docs/CONSTITUTION.md"; commit "$T/h2" merged-pending
out=$(run "$T/h2" --apply); contains "H2 merged while pending: still pending" "pending" "$out"
rm -f "$T/h2/docs/CONSTITUTION.md.templatecentral-new"; commit "$T/h2" settled
out=$(run "$T/h2" --apply); rc=$?
check "H2 after you settle it: exits 0" 0 "$rc"
contains "H2 after you settle it: state current" "state: current" "$out"
check "H2 after you settle it: version stamped" "$PLUGVER" "$(recorded "$T/h2")"
check "H2 your edit still there" 1 "$(grep -c 'every change has a ticket' "$T/h2/docs/CONSTITUTION.md")"
commit "$T/h2" "done"; th=$(treehash "$T/h2")
out=$(run "$T/h2" --apply); rc=$?
check "H2 the run after that exits 0" 0 "$rc"
check "H2 the run after that changes no byte" "$th" "$(treehash "$T/h2")"
# a newer release re-opens the settled file
printf '\nA line the next release adds.\n' >>"$GEN/../../scaffold/shared/template-late/docs/CONSTITUTION.md"
out=$(run "$T/h2" --apply); rc=$?
check "H2 a newer template re-opens the settled file" 1 "$rc"
contains "H2 a newer template: sidecar written again" "wrote    docs/CONSTITUTION.md.templatecentral-new" "$out"
cp "$ROOT/skills/scaffold/shared/template-late/docs/CONSTITUTION.md" "$GEN/../../scaffold/shared/template-late/docs/CONSTITUTION.md"

echo "== H3 settings.json with the project's own allow entries merges and converges"
seed "$T/h3" || exit 1
python3 -I - "$T/h3/.claude/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["permissions"].setdefault("allow", []).append("Bash(make test)")
json.dump(d, open(p, "w"), indent=2)
PY
commit "$T/h3" own-allow
out=$(run "$T/h3" --apply); rc=$?
check "H3 first run exits 1" 1 "$rc"
check "H3 settings sidecar written" yes "$([ -f "$T/h3/.claude/settings.json.templatecentral-new" ] && echo yes || echo no)"
PATH="$RUNPATH" bash "$GEN/harness-merge.sh" "$T/h3" .claude/settings.json >/dev/null 2>&1; check "H3 harness-merge merges it" 0 $?
check "H3 your allow entry is kept" 1 "$(grep -c 'Bash(make test)' "$T/h3/.claude/settings.json")"
commit "$T/h3" merged
out=$(run "$T/h3" --apply); rc=$?
check "H3 after the merge: exits 0" 0 "$rc"
contains "H3 after the merge: state current" "state: current" "$out"
commit "$T/h3" "done"; th=$(treehash "$T/h3")
out=$(run "$T/h3" --apply); rc=$?
check "H3 the next run exits 0" 0 "$rc"
check "H3 the next run changes no byte" "$th" "$(treehash "$T/h3")"

echo "== H4 a manifest without a route"
noroute() { sed -i.bak '/"route"/d' "$1/.claude/harness.json" && rm -f "$1/.claude/harness.json.bak"; commit "$1" noroute; }
seed "$T/h4a" || exit 1; noroute "$T/h4a"
mkdir -p "$T/h4a/.claude/rules"; echo '# rules' >"$T/h4a/.claude/rules/nestjs.md"; commit "$T/h4a" evidence
out=$(run "$T/h4a"); rc=$?
check "H4 stack guide copy only: dry run exits 1 (never scaffold)" 1 "$rc"
absent "H4 stack guide copy only: scaffold not inferred" "route scaffold inferred" "$out"
contains "H4 stack guide copy only: both commands printed" "--route scaffold" "$out"
out=$(run "$T/h4a" --apply); rc=$?
check "H4 stack guide copy only: --apply exits 2" 2 "$rc"
absent "H4 stack guide copy only: route not recorded" '"route"' "$(cat "$T/h4a/.claude/harness.json")"
out=$(run "$T/h4a" --route scaffold); rc=$?
check "H4 explicit --route scaffold is honoured" 0 "$rc"
mkdir -p "$T/h4e" && cp -R "$T/h4a/." "$T/h4e/" && mkdir -p "$T/h4e/docs" && echo '# baseline' >"$T/h4e/docs/quality-baseline.md"
(cd "$T/h4e" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm adopted-with-copy)
out=$(run "$T/h4e"); rc=$?
check "H4 adopted project with a copied stack guide and a record: not inferred scaffold" 1 "$rc"
absent "H4 adopted project with a copied stack guide: no scaffold inference" "route scaffold inferred" "$out"
# an adoption does not seed the stack guide (.claude/rules/<stack>.md); a scaffold does
seed "$T/h4b" || exit 1; rm -f "$T/h4b/.claude/rules/nestjs.md"; noroute "$T/h4b"
mkdir -p "$T/h4b/docs"; echo '# baseline' >"$T/h4b/docs/quality-baseline.md"; commit "$T/h4b" evidence
out=$(run "$T/h4b"); rc=$?
check "H4 adoption evidence: dry run exits 0" 0 "$rc"
contains "H4 adoption evidence: route inferred" "route adopt inferred" "$out"
seed "$T/h4c" || exit 1; rm -f "$T/h4c/.claude/rules/nestjs.md"; noroute "$T/h4c"
out=$(run "$T/h4c"); rc=$?
check "H4 no evidence: dry run exits 1" 1 "$rc"
contains "H4 no evidence: the adopt command is printed" "/h4c\" --route adopt " "$out"
contains "H4 no evidence: the scaffold command is printed" "/h4c\" --route scaffold;" "$out"
seed "$T/h4d" || exit 1; noroute "$T/h4d"
mkdir -p "$T/h4d/.claude/rules" "$T/h4d/docs"; echo '# rules' >"$T/h4d/.claude/rules/nestjs.md"; echo '# baseline' >"$T/h4d/docs/quality-baseline.md"; commit "$T/h4d" both
out=$(run "$T/h4d"); rc=$?
check "H4 both kinds of evidence: dry run exits 1" 1 "$rc"
contains "H4 both kinds of evidence: both commands printed" "--route scaffold" "$out"

echo "== H5 --keep: keep my file as it is against this template"
seed "$T/h5" || exit 1
old_constitution "$T/h5"; printf 'Our own rule: every change has a ticket.\n' >>"$T/h5/docs/CONSTITUTION.md"; set_old_version "$T/h5"; commit "$T/h5" edited
out=$(run "$T/h5" --apply); commit "$T/h5" sidecar
out=$(run "$T/h5" --keep docs/CONSTITUTION.md); rc=$?
absent "H5 --keep refusal: no unbound variable" "unbound variable" "$out"
check "H5 --keep with the sidecar still there is refused" 1 "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
check "H5 --keep refusal writes no row" no "$(grep -q 'keep' "$T/h5/.claude/harness-reviewed.txt" 2>/dev/null && echo yes || echo no)"
out=$(run "$T/h5" --keep docs/CONSTITUTION.md.nope); rc=$?
check "H5 --keep of a file that is not MODIFIED is refused" 1 "$([ "$rc" -ne 0 ] && echo 1 || echo 0)"
rm -f "$T/h5/docs/CONSTITUTION.md.templatecentral-new"; commit "$T/h5" deleted
out=$(run "$T/h5" --keep docs/CONSTITUTION.md); rc=$?
check "H5 --keep exits 0" 0 "$rc"
absent "H5 --keep: no unbound variable from the exit trap" "unbound variable" "$out"
contains "H5 --keep row is keep" "keep" "$(cat "$T/h5/.claude/harness-reviewed.txt")"
check "H5 --keep row has three columns" 1 "$(awk -F '\t' '$2 == "docs/CONSTITUTION.md" && NF == 3 && $3 == "keep"' "$T/h5/.claude/harness-reviewed.txt" | wc -l | tr -d ' ')"
commit "$T/h5" keep
out=$(run "$T/h5" --apply); rc=$?
check "H5 keep row hides the notice: exits 0" 0 "$rc"
contains "H5 keep row: state current" "state: current" "$out"
absent "H5 keep row: no sidecar written" "templatecentral-new" "$out"
check "H5 your file is untouched" 1 "$(grep -c 'every change has a ticket' "$T/h5/docs/CONSTITUTION.md")"
commit "$T/h5" kept; th=$(treehash "$T/h5")
out=$(run "$T/h5" --apply); check "H5 next run changes no byte" "$th" "$(treehash "$T/h5")"
# malformed keep rows settle nothing
rv="$T/h5/.claude/harness-reviewed.txt"; good=$(cat "$rv")
for bad in keepp KEEP "keep	x" "abc123"; do
  printf '%s\n' "$good" | awk -F '\t' -v b="$bad" 'BEGIN { OFS = "\t" } { $3 = b; print }' >"$rv"; commit "$T/h5" malformed
  out=$(run "$T/h5" --apply); rc=$?
  check "H5 malformed keep row [$bad] is not settled" 1 "$rc"
  contains "H5 malformed keep row [$bad]: sidecar written again" "wrote    docs/CONSTITUTION.md.templatecentral-new" "$out"
  rm -f "$T/h5/docs/CONSTITUTION.md.templatecentral-new"; commit "$T/h5" reset
done
printf '%s\n' "$good" >"$rv"; commit "$T/h5" restored
out=$(run "$T/h5" --apply); check "H5 restored keep row settles again" 0 "$?"
# a newer template reopens the kept file
commit "$T/h5" "done"
printf '\nA line the next release adds.\n' >>"$GEN/../../scaffold/shared/template-late/docs/CONSTITUTION.md"
out=$(run "$T/h5" --apply); rc=$?
check "H5 a newer template reopens a kept file" 1 "$rc"
contains "H5 a newer template: sidecar written again" "wrote    docs/CONSTITUTION.md.templatecentral-new" "$out"
cp "$ROOT/skills/scaffold/shared/template-late/docs/CONSTITUTION.md" "$GEN/../../scaffold/shared/template-late/docs/CONSTITUTION.md"

echo "== H6 a refresh run twice in a row with no change of yours is a no-op; the documented keep path converges"
seed "$T/h6" || exit 1
# an older-seed project: the release-age exemptions it already holds, an edited seeded file, an old recorded version
printf 'packages:\n  - "."\n\nminimumReleaseAge: 1440\nminimumReleaseAgeExclude:\n  - some-pkg\n  - "@scope/other@1.2.3"\n' >"$T/h6/pnpm-workspace.yaml"
# a reworded template line is an edit; lines the project only adds or fills in are not (section K)
sed -i.bak 's/^## 1. Purpose/## 1. Our purpose/' "$T/h6/docs/CONSTITUTION.md" && rm -f "$T/h6/docs/CONSTITUTION.md.bak"
set_old_version "$T/h6"; commit "$T/h6" older-seed
out=$(run "$T/h6" --apply); rc=$?
check "H6 first run exits 1 (project files wait)" 1 "$rc"
contains "H6 first run: the exemptions are recorded" "Release-age exemption" "$out"
absent "H6 the file the refresh wrote is not a project edit" "waits for merge  .claude/release-age-exclude.txt" "$out"
absent "H6 no sidecar for the release-age allow-list" "release-age-exclude.txt.templatecentral-new" "$out"
check "H6 the recorded entries are in the allow-list" 2 "$(grep -cE '^(some-pkg|@scope/other@1.2.3)$' "$T/h6/.claude/release-age-exclude.txt")"
commit "$T/h6" first-apply; th=$(treehash "$T/h6")
out=$(run "$T/h6" --apply); rc=$?
check "H6 the second run, nothing changed by you, exits like the first" 1 "$rc"
check "H6 the second run changes no byte" "$th" "$(treehash "$T/h6")"
absent "H6 the second run writes nothing new" "wrote    " "$out"
# the documented path: for each file you keep, delete its sidecar, then --keep <path>
waiting=$(printf '%s\n' "$out" | sed -n 's/^  waits for merge  //p')
check "H6 the open files are named" yes "$([ -n "$waiting" ] && echo yes || echo no)"
for f in $waiting; do rm -f "$T/h6/$f.templatecentral-new"; done
commit "$T/h6" "sidecars deleted"
for f in $waiting; do out=$(run "$T/h6" --keep "$f"); check "H6 --keep $f exits 0" 0 "$?"; done
commit "$T/h6" kept
out=$(run "$T/h6" --apply); rc=$?
check "H6 after the documented keep steps: exits 0" 0 "$rc"
contains "H6 after the documented keep steps: state current" "state: current" "$out"
check "H6 after the documented keep steps: version stamped" "$PLUGVER" "$(recorded "$T/h6")"
absent "H6 no sidecar written again" "wrote    " "$out"
commit "$T/h6" finished; th=$(treehash "$T/h6")
out=$(run "$T/h6" --apply); rc=$?
check "H6 the run after that exits 0" 0 "$rc"
check "H6 the run after that changes no byte" "$th" "$(treehash "$T/h6")"
check "H6 your edit is untouched" 1 "$(grep -c '^## 1. Our purpose' "$T/h6/docs/CONSTITUTION.md")"

echo "== J1 external CI: no CI template is re-added and no record is left to go missing"
seed "$T/j1" || exit 1
(cd "$T/j1" && rm -rf .github && sed -i.bak 's/^{$/{\n  "ci": "external",/' .claude/harness.json && rm -f .claude/harness.json.bak)
commit "$T/j1" external
out=$(run "$T/j1"); contains "J1 dry-run header names external CI" "ci external" "$out"
out=$(run "$T/j1" --apply); rc=$?
check "J1 apply exits 0" 0 "$rc"
check "J1 no workflow file is re-added" no "$([ -e "$T/j1/.github/workflows/ci.yml" ] && echo yes || echo no)"
check "J1 no CI record is left in harness.json" 0 "$(grep -c '\.github/' "$T/j1/.claude/harness.json")"
check "J1 harness.json still records external" 1 "$(grep -c '"ci": "external"' "$T/j1/.claude/harness.json")"
check "J1 check-workflows passes with a NOTE" 0 "$(cd "$T/j1" && bash scripts/check-workflows.sh >/dev/null 2>&1; echo $?)"
(cd "$T/j1" && sed -i.bak '/"ci": "external"/d' .claude/harness.json && rm -f .claude/harness.json.bak)
check "J1 check-workflows still fails once the marker is gone" 1 "$(cd "$T/j1" && bash scripts/check-workflows.sh >/dev/null 2>&1; echo $?)"
# A nested "ci": "external" is not the declaration: neither script treats it as external.
seed "$T/j1n" || exit 1
(cd "$T/j1n" && rm -rf .github && sed -i.bak 's/^{$/{\n  "extra": {\n    "ci": "external"\n  },/' .claude/harness.json && rm -f .claude/harness.json.bak)
commit "$T/j1n" nested
out=$(run "$T/j1n"); absent "J1 nested ci external: refresh does not treat it as external" "ci external" "$out"
check "J1 nested ci external: check-workflows still fails" 1 "$(cd "$T/j1n" && bash scripts/check-workflows.sh >/dev/null 2>&1; echo $?)"

echo "== J2 a complete refresh sets the AGENTS.md schema marker; the changelog and vite.config.ts are the project's"
seed "$T/j2" || exit 1
sed -i.bak "1s/@[0-9][0-9.]* -->/@0.0.9 -->/" "$T/j2/AGENTS.md" && rm -f "$T/j2/AGENTS.md.bak"
CL=CHANGELOG; CL=$CL.md
printf '\n## 1.2.3\n- our own entry\n' >>"$T/j2/$CL"
sed -i.bak 's/^\(  "seeded_files": {\)$/\1\n    "vite.config.ts": { "origin_hash": "0000000000000000000000000000000000000000000000000000000000000000", "path": "vite.config.ts" },/' "$T/j2/.claude/harness.json" && rm -f "$T/j2/.claude/harness.json.bak"
set_old_version "$T/j2"; commit "$T/j2" edited
out=$(run "$T/j2")
check "J2 dry-run: vite.config.ts is not GONE" 0 "$(printf '%s\n' "$out" | grep -cE '^GONE +vite\.config\.ts')"
check "J2 dry-run: the changelog is not MODIFIED" 0 "$(printf '%s\n' "$out" | grep -cE "^MODIFIED +$CL")"
out=$(run "$T/j2" --apply); rc=$?
check "J2 apply exits 0" 0 "$rc"
check "J2 line-1 marker is set to the schema floor the templates ship" "$(head -n 1 "$ROOT/skills/scaffold/nestjs/template-agents/AGENTS.md")" "$(head -n 1 "$T/j2/AGENTS.md")"
check "J2 the rest of AGENTS.md is untouched" 1 "$(grep -c '^## Commands' "$T/j2/AGENTS.md")"
check "J2 your changelog entry is kept" 1 "$(grep -c 'our own entry' "$T/j2/$CL")"
contains "J2 apply ends with the gate-baseline next step" "--gate-baseline" "$out"
contains "J2 apply names the step before the first push" "NEXT before the first push" "$out"
commit "$T/j2" refreshed; th=$(treehash "$T/j2")
out=$(run "$T/j2" --apply); rc=$?
check "J2 second run exits 0" 0 "$rc"
check "J2 second run changes no byte" "$th" "$(treehash "$T/j2")"
# A project marker newer than the template's is never downgraded.
seed "$T/j2n" || exit 1
sed -i.bak "1s/@[0-9][0-9.]* -->/@99.0.0 -->/" "$T/j2n/AGENTS.md" && rm -f "$T/j2n/AGENTS.md.bak"
set_old_version "$T/j2n"; commit "$T/j2n" newer
out=$(run "$T/j2n" --apply)
contains "J2 newer marker stays" "@99.0.0 -->" "$(head -n 1 "$T/j2n/AGENTS.md")"
absent "J2 newer marker is not reported as written" "line-1 schema marker" "$out"

echo "== J3 the scaffold route also appends the env names the code reads"
seed "$T/j3" || exit 1
sed -i.bak 's/"route": *"adopt"/"route": "scaffold"/' "$T/j3/.claude/harness.json" && rm -f "$T/j3/.claude/harness.json.bak"
mkdir -p "$T/j3/src"; printf 'export const x = process.env.TC_J3_NAME;\n' >"$T/j3/src/j3.ts"
[ -f "$T/j3/.env.example" ] || printf '# example\n' >"$T/j3/.env.example"
set_old_version "$T/j3"; commit "$T/j3" env
out=$(run "$T/j3" --apply)
contains "J3 the env name is appended on the scaffold route" "# TC_J3_NAME=" "$(cat "$T/j3/.env.example")"

echo "== J4 first apply of the adopt part prints no knip.jsonc open error"
mkdir -p "$T/j4"; for p in base stack agents settings late; do TC_STACK=nestjs TC_PART=$p bash "$COPY" "$T/j4" >/dev/null 2>&1; done
out=$(TC_STACK=nestjs TC_PART=adopt bash "$COPY" "$T/j4" 2>&1)
absent "J4 no open error for knip.jsonc" "No such file" "$out"
check "J4 knip.jsonc is in prettier's shape (trailing comma kept)" 1 "$(grep -c '^  "ignore": \[.*\],$' "$T/j4/knip.jsonc")"

echo "== K a fresh scaffold needs no refresh: the stack's own files are not GONE, a filled CONSTITUTION is kept, the toolchain part writes nothing"
for ks in nestjs fastapi vite-react; do
  kd="$T/k-$ks"; mkdir -p "$kd"
  for p in base stack agents settings late; do TC_STACK=$ks TC_PART=$p bash "$COPY" "$kd" >/dev/null 2>&1 || { echo "FAIL K seed $ks part $p"; fail=1; }; done
  TC_STACK=$ks TC_PART=ci TC_CI=github bash "$COPY" "$kd" >/dev/null 2>&1 || { echo "FAIL K seed $ks ci"; fail=1; }
  TC_ROUTE=scaffold TC_STACK=$ks TC_PART=manifest bash "$COPY" "$kd" >/dev/null 2>&1 || { echo "FAIL K seed $ks manifest"; fail=1; }
  sed -i.bak 's/__TC_PROJECT_TITLE__/Demo App/; s/^\[Fill in: [^]]*\]$/Filled in by the project./; s/\[Fill in: [^]]*\]/filled/' "$kd/docs/CONSTITUTION.md" && rm -f "$kd/docs/CONSTITUTION.md.bak"
  (cd "$kd" && git init -q -b main) && commit "$kd" seed
  before=$(sha "$kd/pyrightconfig.json" 2>/dev/null; sha "$kd/eslint.config.mjs" 2>/dev/null)
  out=$(run "$kd" --stack "$ks")
  absent "K $ks dry run: scripts/export-openapi is not GONE" "GONE      scripts/export-openapi" "$out"
  absent "K $ks dry run: a filled CONSTITUTION needs no --keep" "MODIFIED  docs/CONSTITUTION.md" "$out"
  out=$(run "$kd" --stack "$ks" --apply)
  absent "K $ks apply: the toolchain part changes no config" "Added the" "$out"
  check "K $ks apply: eslint and pyright configs keep their bytes" "$before" "$(sha "$kd/pyrightconfig.json" 2>/dev/null; sha "$kd/eslint.config.mjs" 2>/dev/null)"
done

exit "$fail"
