#!/usr/bin/env bash
# Behavioural test: harness-refresh.sh reads the route from .claude/harness.json and, on "adopt", runs the adopt part on --apply.
# One ok/FAIL line per assertion. Run from the repo root; foreground only.
# Usage: bash scripts/refresh-adopt-route.test.sh [--shard N/M]
# --shard N/M runs the Nth of M slices of the case jobs at the bottom (shard_of names the slice of each job, for M=5; the manifest-route block runs in slice 1); no flag runs all of them.
set -u
SHARD_N=1; SHARD_M=1
case "${1:-}" in
  "") ;;
  --shard) case "${2:-}" in [1-9]/[1-9]) SHARD_N=${2%/*}; SHARD_M=${2#*/}; [ "$SHARD_N" -le "$SHARD_M" ] || { echo "refresh-adopt-route: --shard N/M wants N <= M" >&2; exit 2; } ;; *) echo "refresh-adopt-route: --shard wants N/M with single digits" >&2; exit 2 ;; esac ;;
  *) echo "refresh-adopt-route: unknown argument $1" >&2; exit 2 ;;
esac
# fixtures are not installed or built; the build preflight refusal is tested in migrate-baseline (NB cases)
export TC_REFRESH_SKIP_BUILD_CHECK=1
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/adoptroute.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
eq() { check "$3" "$1" "$2"; }
present() { if [ -e "$1" ]; then echo yes; else echo no; fi; }
refused() { if [ "$1" = 2 ]; then echo yes; else echo no; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output"; fail=1 ;; *) echo "ok   $1" ;; esac; }
mkdir -p "$T/bin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
mkdir -p "$T/nodebin" && ln -s "$(command -v node)" "$T/nodebin/node"
# the pyproject edit needs a python with tomllib (3.11+): link the first one found as python3 on the test PATH
for c in python3 python3.14 python3.13 python3.12 python3.11; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c "import tomllib" >/dev/null 2>&1; then ln -s "$(command -v "$c")" "$T/nodebin/python3"; break; fi
done
[ -e "$T/nodebin/python3" ] || { echo "FAIL no python3 with tomllib (3.11+) on this machine"; exit 1; }
RUNPATH="$T/bin:$T/nodebin:/usr/bin:/bin"
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
treehash() { (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf '%s L %s\n' "$f" "$(readlink "$f")"; else printf '%s %s\n' "$f" "$(sha "$f")"; fi; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }

# plugin_copy <dir> [old]: a copy of the plugin; with "old" the adopt part is cut out of the copied refresh script (the call that runs tc-copy.sh TC_PART=adopt is replaced by true), i.e. the script as it was without the fix. The test fails loudly when the cut changed nothing.
plugin_copy() {
  mkdir -p "$1/skills/migrate" "$1/skills/scaffold"
  cp -R "$ROOT/skills/migrate/general" "$1/skills/migrate/general"
  cp -R "$ROOT/skills/scaffold/." "$1/skills/scaffold/"
  cp -R "$ROOT/.claude-plugin" "$1/.claude-plugin"
  : >"$1/skills/migrate/general/pristine-hashes.txt"
  if [ "${2:-}" = old ]; then
    awk '/TC_PART=adopt TC_CI=.. bash "[$]SHARED\/tc-copy[.]sh"/ { sub(/TC_STACK=[$]STACK TC_PART=adopt TC_CI=[^ ]* bash "[$]SHARED\/tc-copy[.]sh" "[$]P"/, "true"); cut++ } { print } END { exit !(cut == 1) }' \
      "$ROOT/skills/migrate/general/harness-refresh.sh" >"$1/skills/migrate/general/harness-refresh.sh.old" || { echo "FAIL revert probe: the adopt-part call was not found exactly once in harness-refresh.sh, so the probe cannot cut it; update the pattern in plugin_copy"; return 1; }
    if cmp -s "$1/skills/migrate/general/harness-refresh.sh.old" "$ROOT/skills/migrate/general/harness-refresh.sh"; then echo "FAIL revert probe: cutting the adopt part left harness-refresh.sh unchanged"; return 1; fi
    mv "$1/skills/migrate/general/harness-refresh.sh.old" "$1/skills/migrate/general/harness-refresh.sh" || return 1
  fi
}
plugin_copy "$T/plug" || { echo "FAIL plugin copy"; exit 1; }
SCRIPT="$T/plug/skills/migrate/general/harness-refresh.sh"
plugin_copy "$T/plug-old" old || { echo "FAIL old plugin copy"; exit 1; }
OLD="$T/plug-old/skills/migrate/general/harness-refresh.sh"
run() { local d=$1; shift; PATH="$RUNPATH" bash "$SCRIPT" "$d" "$@" 2>&1; }

# seed <dir> <stack> <route|none>: a project seeded the way an adoption or a scaffold would be, committed, with the adopt lines then missing
seed() {
  local d=$1 s=$2 route=$3 p skill
  mkdir -p "$d"
  for p in base stack agents settings late; do TC_STACK=$s TC_PART=$p bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s part $p"; fail=1; return 1; }; done
  TC_STACK=$s TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s ci"; fail=1; return 1; }
  case "$s" in
    nestjs) echo '{"dependencies":{"@nestjs/core":"1"}}' >"$d/package.json" ;;
    nextjs) echo '{}' >"$d/package.json"; echo 'export default {}' >"$d/next.config.ts" ;;
    vite-react) echo '{}' >"$d/package.json"; echo 'export default {}' >"$d/vite.config.ts" ;;
    fastapi) echo 'fastapi' >"$d/requirements.txt" ;;
  esac
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  case "$s" in fastapi) skill=api-verify ;; nestjs) skill=nest-verify ;; nextjs) skill=next-verify ;; *) skill=vite-verify ;; esac
  mkdir -p "$d/.claude/skills/$skill"; printf -- '---\nname: %s\n---\n' "$skill" >"$d/.claude/skills/$skill/SKILL.md"
  [ "$s" = nextjs ] && { mkdir -p "$d/.claude/skills/next-migrate"; printf -- '---\nname: next-migrate\n---\n' >"$d/.claude/skills/next-migrate/SKILL.md"; }
  if [ "$route" = adopt ]; then TC_STACK=$s TC_PART=adopt bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s adopt"; fail=1; return 1; }; fi
  case "$route" in
    adopt) TC_ROUTE=adopt TC_STACK=$s TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 ;;
    *) TC_STACK=$s TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 ;;
  esac || { echo "FAIL seed $s manifest"; fail=1; return 1; }
  # a scaffold carries the toolchain the adopt part would add; only the adopt-route fixtures lack it
  if [ "$route" = scaffold ]; then
    case "$s" in
      fastapi) printf '[tool.ruff.lint]\nselect = ["E", "C901"]\n' >"$d/pyproject.toml" ;;
      *) printf 'import sonarjs from "eslint-plugin-sonarjs";\nexport default [sonarjs.configs.recommended];\n' >"$d/eslint.config.mjs"
         printf '{}\n' >"$d/knip.jsonc"; echo '{"devDependencies":{"jscpd":"5.4.3"}}' >"$d/package.json" ;;
    esac
  fi
  # a newer plugin adds adopt lines the project does not have yet
  sed -i.bak '/^sbom.json$/d;/^diff-cover.txt$/d' "$d/.gitignore" && rm -f "$d/.gitignore.bak"
  if [ "$s" = fastapi ]; then sed -i.bak '/^lefthook/d' "$d/requirements-dev.txt"; else sed -i.bak '/^scripts\/check-comments.mjs$/d' "$d/.prettierignore"; fi
  rm -f "$d/requirements-dev.txt.bak" "$d/.prettierignore.bak"
  (cd "$d" && git init -q -b main && mkdir -p .claude/.harness-base \
    && printf '#!/bin/sh\nlefthook run pre-commit\n' >.git/hooks/pre-commit && printf '#!/bin/sh\nlefthook run commit-msg\n' >.git/hooks/commit-msg \
    && printf '#!/bin/sh\nlefthook run pre-push\n' >.git/hooks/pre-push && chmod +x .git/hooks/pre-commit .git/hooks/commit-msg .git/hooks/pre-push \
    && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm seed)
}
# missing_lines <dir> <stack>: how many of the removed adopt lines are still absent (0 = all restored)
missing_lines() {
  local d=$1 s=$2 n=0
  grep -qxF sbom.json "$d/.gitignore" || n=$((n + 1))
  grep -qxF diff-cover.txt "$d/.gitignore" || n=$((n + 1))
  if [ "$s" = fastapi ]; then grep -q '^lefthook' "$d/requirements-dev.txt" || n=$((n + 1)); else grep -qxF scripts/check-comments.mjs "$d/.prettierignore" || n=$((n + 1)); fi
  echo "$n"
}

if [ "$SHARD_N" = 1 ]; then
echo "== tc-copy manifest records the route"
mkdir -p "$T/m" && for p in base stack agents settings late; do TC_STACK=nestjs TC_PART=$p bash "$COPY" "$T/m" >/dev/null 2>&1; done
mkdir -p "$T/m/.claude/skills/nest-verify" && printf -- '---\nname: nest-verify\n---\n' >"$T/m/.claude/skills/nest-verify/SKILL.md"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m" >/dev/null 2>&1; eq "0" "$?" "manifest part runs"
contains "default route is scaffold" '"route": "scaffold"' "$(cat "$T/m/.claude/harness.json")"
rm "$T/m/.claude/harness.json" "$T/m/.claude/seeded-paths.txt"
TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m" >/dev/null 2>&1
contains "TC_ROUTE=adopt records adopt" '"route": "adopt"' "$(cat "$T/m/.claude/harness.json")"
rm "$T/m/.claude/harness.json" "$T/m/.claude/seeded-paths.txt"
out=$(TC_ROUTE=bogus TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m" 2>&1); eq "1" "$?" "a bad TC_ROUTE is refused"
eq "no" "$(present "$T/m/.claude/harness.json")" "a refused route writes no manifest"
fi

stack_case() {
  local st=$1
  echo "== $st"
  seed "$T/c-$st" "$st" scaffold; seed "$T/a-$st" "$st" adopt || return
  # clean control: a scaffolded project is refreshed without the adopt part
  h0=$(sha "$T/c-$st/.gitignore")
  out=$(run "$T/c-$st" --apply); contains "$st control: header names the scaffold route" "route scaffold" "$out"
  absent "$st control: no adopt part on scaffold" "adopt part" "$out"
  eq "$h0" "$(sha "$T/c-$st/.gitignore")" "$st control: .gitignore untouched on scaffold"
  # adopt route
  out=$(run "$T/a-$st" --apply)
  contains "$st adopt: header names the route" "route adopt" "$out"
  contains "$st adopt: adopt part ran" "adopt part (tc-copy.sh TC_PART=adopt)" "$out"
  eq "0" "$(missing_lines "$T/a-$st" "$st")" "$st adopt: every missing adopt line restored"
  eq "no" "$(present "$T/a-$st/.claude/.tc-route")" "$st adopt: a refresh leaves no route marker"
  th=$(treehash "$T/a-$st")
  (cd "$T/a-$st" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm refreshed)
  out=$(run "$T/a-$st" --apply); eq "$th" "$(treehash "$T/a-$st")" "$st adopt: a second refresh changes nothing"
  # revert probe: the refresh script without the fix leaves the lines missing on the same project
  seed "$T/r-$st" "$st" adopt
  PATH="$RUNPATH" bash "$OLD" "$T/r-$st" --apply >/dev/null 2>&1
  # without the adopt part, the TypeScript stacks still get the .prettierignore line back from the refresh's own .prettierignore wiring (wire_prettierignore), so only the two .gitignore lines stay missing there; fastapi has no such wiring and keeps all three missing
  want=3; [ "$st" = fastapi ] || want=2
  eq "$want" "$(missing_lines "$T/r-$st" "$st")" "$st revert probe: without the fix the adopt lines stay missing"
  if [ "$st" != fastapi ]; then eq "yes" "$(grep -qxF scripts/check-comments.mjs "$T/r-$st/.prettierignore" && echo yes || echo no)" "$st revert probe: the .prettierignore line comes from the prettierignore wiring, not the adopt part"; fi
}
misc_a() {

echo "== route unreadable fails closed"
seed "$T/leg" nestjs adopt
# no stack guide and no adoption record: the evidence names neither route (a copied .claude/rules/<stack>.md is never read as a scaffold)
(cd "$T/leg" && rm -f .claude/rules/nestjs.md && sed -i.bak '/"route":/d' .claude/harness.json && rm -f .claude/harness.json.bak && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm legacy)
th=$(treehash "$T/leg")
out=$(run "$T/leg"); eq "1" "$?" "legacy manifest: dry run exits 1"
contains "legacy manifest: dry run names the fix" "--route adopt" "$out"
out=$(run "$T/leg" --apply); eq "2" "$?" "legacy manifest: --apply exits 2"
eq "$th" "$(treehash "$T/leg")" "legacy manifest: nothing written on refusal"
out=$(run "$T/leg" --apply --route adopt); rc=$?; eq "no" "$(refused "$rc")" "legacy manifest: --route adopt is not refused (exit 1 is the stub live check: no prettier)"
eq "0" "$(missing_lines "$T/leg" nestjs)" "legacy manifest: adopt lines restored with --route adopt"
contains "legacy manifest: route recorded" '"route": "adopt"' "$(cat "$T/leg/.claude/harness.json")"
(cd "$T/leg" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm routed)
out=$(run "$T/leg"); eq "0" "$?" "legacy manifest: next dry run reads the recorded route"
seed "$T/conf" nestjs scaffold; th=$(treehash "$T/conf")
out=$(run "$T/conf" --apply --route adopt); eq "2" "$?" "recorded scaffold against --route adopt exits 2"
eq "$th" "$(treehash "$T/conf")" "route conflict: nothing written"
seed "$T/bad" nestjs adopt
(cd "$T/bad" && sed -i.bak 's/"route": "adopt"/"route": "adpot"/' .claude/harness.json && rm -f .claude/harness.json.bak && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm bad)
out=$(run "$T/bad" --apply); eq "2" "$?" "garbled route exits 2"
contains "garbled route: named" "cannot read the route" "$out"
out=$(run "$T/bad"); eq "2" "$?" "garbled route: dry run exits 2"
echo "== adopt part refuses a symlinked target before any write"
seed "$T/sym" nestjs adopt
(cd "$T/sym" && rm .gitignore && ln -s "$T/outside" .gitignore && printf 'x\n' >"$T/outside" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm sym)
th=$(treehash "$T/sym")
out=$(run "$T/sym" --apply); eq "2" "$?" "symlinked .gitignore: exits 2"
eq "$th" "$(treehash "$T/sym")" "symlinked .gitignore: nothing written"
eq "x" "$(cat "$T/outside")" "symlinked .gitignore: target untouched"
echo "== the route cannot be forgotten at the manifest step"
seed "$T/fg" nestjs adopt
rm -f "$T/fg/.claude/harness.json" "$T/fg/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=adopt bash "$COPY" "$T/fg" >/dev/null 2>&1
eq "yes" "$(present "$T/fg/.claude/.tc-route")" "adopt part leaves the route marker when no manifest exists"
out=$(TC_ROUTE=scaffold TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/fg" 2>&1); eq "1" "$?" "adopt marker + TC_ROUTE=scaffold is refused"
eq "no" "$(present "$T/fg/.claude/harness.json")" "the refused manifest writes nothing"
out=$(TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/fg" 2>&1); eq "0" "$?" "adopt marker + no TC_ROUTE writes the manifest"
contains "forgotten TC_ROUTE still records adopt" '"route": "adopt"' "$(cat "$T/fg/.claude/harness.json")"
eq "no" "$(present "$T/fg/.claude/.tc-route")" "the manifest step removes the marker"
seed "$T/sc" nestjs scaffold
eq "no" "$(present "$T/sc/.claude/.tc-route")" "a scaffold has no marker"
contains "scaffold with no adopt part records scaffold" '"route": "scaffold"' "$(cat "$T/sc/.claude/harness.json")"

echo "== a second route key fails closed"
seed "$T/dup" nestjs adopt
(cd "$T/dup" && sed -i.bak 's/^\( *\)"route": "adopt",$/\1"route": "scaffold",\n\1"route": "adopt",/' .claude/harness.json && rm -f .claude/harness.json.bak && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm dup)
eq "2" "$(grep -c '"route"' "$T/dup/.claude/harness.json")" "the duplicate key is in place"
th=$(treehash "$T/dup")
out=$(run "$T/dup" --apply); eq "2" "$?" "duplicate route key: --apply exits 2"
contains "duplicate route key: named" "2 \"route\" keys" "$out"
out=$(run "$T/dup"); eq "2" "$?" "duplicate route key: dry run exits 2"
eq "$th" "$(treehash "$T/dup")" "duplicate route key: nothing written"

echo "== a second route key of any value fails closed"
seed "$T/dn" nestjs adopt
(cd "$T/dn" && sed -i.bak 's/^\( *\)"route": "adopt",$/\1"route": null,\n\1"route": "adopt",/' .claude/harness.json && rm -f .claude/harness.json.bak && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm dupnull)
eq "2" "$(grep -c '"route"' "$T/dn/.claude/harness.json")" "the null duplicate is in place"
th=$(treehash "$T/dn")
out=$(run "$T/dn" --apply); eq "2" "$?" "null then adopt: --apply exits 2"
contains "null then adopt: named" "2 \"route\" keys" "$out"
out=$(run "$T/dn"); eq "2" "$?" "null then adopt: dry run exits 2"
eq "$th" "$(treehash "$T/dn")" "null then adopt: nothing written"
seed "$T/dc" nestjs adopt
eq "1" "$(grep -c '"route"' "$T/dc/.claude/harness.json")" "control: one route key"
out=$(run "$T/dc" --apply); rc=$?; eq "no" "$(refused "$rc")" "control: a single route key is accepted"

echo "== jscpd: package.json is rewritten once, then a second --apply changes no byte"
seed "$T/jc" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "devDependencies": {"zeta": "1", "alpha": "1"}\n}\n' >"$T/jc/package.json"
(cd "$T/jc" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm nojscpd)
out=$(run "$T/jc" --apply)
contains "jscpd missing: declared by the refresh" "Declared jscpd@" "$out"
eq "1" "$(grep -c '"jscpd"' "$T/jc/package.json")" "jscpd is in package.json once"
(cd "$T/jc" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm declared)
th=$(treehash "$T/jc")
out=$(run "$T/jc" --apply); eq "$th" "$(treehash "$T/jc")" "a second --apply changes no byte"

echo "== node absent on an adopted TypeScript project"
seed "$T/nn" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/nn/package.json"
(cd "$T/nn" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm nojscpd)
h0=$(sha "$T/nn/package.json")
out=$(PATH="$T/bin:/usr/bin:/bin" bash "$SCRIPT" "$T/nn" --apply 2>&1); eq "1" "$?" "node absent: --apply exits 1"
contains "node absent: the adopt part is reported FAILED" "FAILED   adopt part" "$out"
eq "$h0" "$(sha "$T/nn/package.json")" "node absent: package.json untouched"

echo "== the base config: written once, only after a clean apply, and only from origin/HEAD"
# nobase <dir>: a committed project whose only local branch is dev, so there is no local main
nobase() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm nb >/dev/null 2>&1; git branch -m dev); }
basecfg() { git -C "$1" config --get protostar.base 2>/dev/null || echo unset; }
seed "$T/bc1" nestjs adopt; nobase "$T/bc1"
(cd "$T/bc1" && git update-ref refs/remotes/origin/main HEAD && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main)
out=$(run "$T/bc1" --apply)
eq "origin/main" "$(basecfg "$T/bc1")" "base config: origin/HEAD = origin/main is written (no local main)"
contains "base config: the write is announced" "git config protostar.base = origin/main" "$out"
git -C "$T/bc1" config protostar.base origin/mine
out=$(run "$T/bc1" --apply --allow-dirty)
eq "origin/mine" "$(basecfg "$T/bc1")" "base config: a later apply does not rewrite a value that is set"
absent "base config: a later apply does not announce a write" "git config protostar.base =" "$out"
seed "$T/bc2" nestjs adopt; nobase "$T/bc2"
out=$(run "$T/bc2" --apply)
eq "unset" "$(basecfg "$T/bc2")" "base config: no origin/HEAD writes nothing"
contains "base config: the NOTE prints the exact command" "git config protostar.base origin/<default-branch>" "$out"
seed "$T/bc3" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/bc3/package.json"; nobase "$T/bc3"
(cd "$T/bc3" && git update-ref refs/remotes/origin/main HEAD && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main)
out=$(PATH="$T/bin:/usr/bin:/bin" bash "$SCRIPT" "$T/bc3" --apply 2>&1); eq "1" "$?" "base config: the failing apply exits 1"
eq "unset" "$(basecfg "$T/bc3")" "base config: a failed apply writes nothing"
}
misc_b() {
echo "== complexity rule: refresh adds it where the shape is closed"
commit_all() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2"); }
# lintsha <pyproject>: the keys the C901 step owns (select, ignore, mccabe), so a test that a file is "untouched" ignores the seeded rule set the toolchain step adds beside them
lintsha() { "$T/nodebin/python3" -c 'import sys,tomllib,json;d=tomllib.load(open(sys.argv[1],"rb")).get("tool",{}).get("ruff",{}).get("lint",{});print(json.dumps([d.get("select"),d.get("ignore"),d.get("mccabe")],sort_keys=True))' "$1" | cksum; }
# fastapi: C901 missing in a multi-line select, no mccabe section
seed "$T/py1" fastapi adopt
printf '[tool.ruff.lint]\nselect = [\n  "E4", "F",\n]\n' >"$T/py1/pyproject.toml"; commit_all "$T/py1" pyproject
out=$(run "$T/py1" --apply)
contains "fastapi add: select gets C901" '  "C901",' "$(cat "$T/py1/pyproject.toml")"
contains "fastapi add: mccabe limit 15" 'max-complexity = 15' "$(cat "$T/py1/pyproject.toml")"
commit_all "$T/py1" applied; th=$(treehash "$T/py1")
out=$(run "$T/py1" --apply); eq "$th" "$(treehash "$T/py1")" "fastapi add: a second --apply changes no byte"
# fastapi: already present
seed "$T/py2" fastapi adopt
printf '[tool.ruff.lint]\nselect = [\n  "E4", "C901",\n]\n\n[tool.ruff.lint.mccabe]\nmax-complexity = 15\n' >"$T/py2/pyproject.toml"; commit_all "$T/py2" pyproject
h0=$(lintsha "$T/py2/pyproject.toml"); out=$(run "$T/py2" --apply)
eq "$h0" "$(lintsha "$T/py2/pyproject.toml")" "fastapi present: pyproject.toml unchanged"
# fastapi: stricter limit kept, higher one lowered and named
seed "$T/py3" fastapi adopt
printf '[tool.ruff.lint]\nselect = ["C901"]\n\n[tool.ruff.lint.mccabe]\nmax-complexity = 8\n' >"$T/py3/pyproject.toml"; commit_all "$T/py3" pyproject
out=$(run "$T/py3" --apply)
contains "fastapi stricter: limit 8 kept" 'max-complexity = 8' "$(cat "$T/py3/pyproject.toml")"
seed "$T/py4" fastapi adopt
printf '[tool.ruff.lint]\nselect = ["C901"]\n\n[tool.ruff.lint.mccabe]\nmax-complexity = 30\n' >"$T/py4/pyproject.toml"; commit_all "$T/py4" pyproject
out=$(run "$T/py4" --apply)
contains "fastapi higher: lowered to 15" 'max-complexity = 15' "$(cat "$T/py4/pyproject.toml")"
contains "fastapi higher: old value named" "from 30 to 15" "$out"
# fastapi: single-line select / extend-select arrays get C901 appended in place and re-parse
pyl() { "$T/nodebin/python3" -c 'import sys,tomllib;d=tomllib.load(open(sys.argv[1],"rb"))["tool"]["ruff"]["lint"];k=sys.argv[2];sys.exit(0 if "C901" in d[k] and d["mccabe"]["max-complexity"]==15 else 1)' "$1" "$2" 2>/dev/null && echo yes || echo no; }
seed "$T/py5" fastapi adopt
printf '[tool.ruff.lint]\nselect = ["E4", "F"]\n' >"$T/py5/pyproject.toml"; commit_all "$T/py5" pyproject
out=$(run "$T/py5" --apply)
eq "yes" "$(pyl "$T/py5/pyproject.toml" select)" "fastapi single-line select: C901 added and parses"
contains "fastapi single-line select: kept entries" '"E4", "F", "C901"' "$(cat "$T/py5/pyproject.toml")"
seed "$T/py5b" fastapi adopt
printf '[tool.ruff.lint]\nextend-select = ["I"]  # sort\n' >"$T/py5b/pyproject.toml"; commit_all "$T/py5b" pyproject
out=$(run "$T/py5b" --apply)
eq "yes" "$(pyl "$T/py5b/pyproject.toml" extend-select)" "fastapi single-line extend-select: C901 added and parses"
contains "fastapi single-line extend-select: comment kept" ']  # sort' "$(cat "$T/py5b/pyproject.toml")"
seed "$T/py5c" fastapi adopt
printf '[tool.ruff.lint]\nextend-select = []\n' >"$T/py5c/pyproject.toml"; commit_all "$T/py5c" pyproject
out=$(run "$T/py5c" --apply)
eq "yes" "$(pyl "$T/py5c/pyproject.toml" extend-select)" "fastapi empty extend-select: C901 added and parses"
# fastapi: dotted and inline lint keys are never turned into a duplicate table; each fixture stays untouched with the manual step
for fx in 'dot|[tool.ruff]\nlint.select = ["E"]\n' 'dotm|[tool.ruff]\nlint.mccabe.max-complexity = 8\nlint.select = ["C901"]\n' 'inl|[tool.ruff]\nlint = { select = ["E"] }\n' 'sub|[tool.ruff.lint]\nselect = ["C901"]\nmccabe.max-complexity = 8\n'; do
  n=${fx%%|*}; seed "$T/pd-$n" fastapi adopt
  printf '%b' "${fx#*|}" >"$T/pd-$n/pyproject.toml"; commit_all "$T/pd-$n" pyproject
  h0=$(lintsha "$T/pd-$n/pyproject.toml"); out=$(run "$T/pd-$n" --apply)
  eq "$h0" "$(lintsha "$T/pd-$n/pyproject.toml")" "fastapi $n keys: pyproject.toml untouched"
  contains "fastapi $n keys: manual step printed" "select C901 and set max-complexity = 15" "$out"
done
# fastapi: C901 only in an ignore list or a comment gets its own message and no edit
seed "$T/pi1" fastapi adopt
printf '[tool.ruff.lint]\nselect = ["E4"]\nignore = ["C901"]\n' >"$T/pi1/pyproject.toml"; commit_all "$T/pi1" pyproject
h0=$(lintsha "$T/pi1/pyproject.toml"); out=$(run "$T/pi1" --apply)
eq "$h0" "$(lintsha "$T/pi1/pyproject.toml")" "fastapi ignore list: untouched"
contains "fastapi ignore list: named" "C901 not added: found in an ignore list" "$out"
seed "$T/pi2" fastapi adopt
printf '[tool.ruff.lint]\n# C901 later\nselect = [\n  "E4",\n]\n' >"$T/pi2/pyproject.toml"; commit_all "$T/pi2" pyproject
h0=$(lintsha "$T/pi2/pyproject.toml"); out=$(run "$T/pi2" --apply)
eq "$h0" "$(lintsha "$T/pi2/pyproject.toml")" "fastapi comment: untouched"
contains "fastapi comment: named" "C901 not added: found in a comment" "$out"
# every edited fastapi fixture still parses
for d in py1 py4; do eq "yes" "$("$T/nodebin/python3" -c 'import sys,tomllib;tomllib.load(open(sys.argv[1],"rb"))' "$T/$d/pyproject.toml" 2>/dev/null && echo yes || echo no)" "fastapi $d: edited pyproject re-parses"; done
# fastapi: a lint section with no select gets extend-select; a [tool.ruff] table without lint gets a lint table
seed "$T/py6" fastapi adopt
printf '[tool.ruff]\nline-length = 100\n' >"$T/py6/pyproject.toml"; commit_all "$T/py6" pyproject
out=$(run "$T/py6" --apply)
eq "yes" "$("$T/nodebin/python3" -c 'import sys,tomllib;d=tomllib.load(open(sys.argv[1],"rb"))["tool"]["ruff"]["lint"];sys.exit(0 if "C901" in d["extend-select"] and d["mccabe"]["max-complexity"]==15 else 1)' "$T/py6/pyproject.toml" 2>/dev/null && echo yes || echo no)" "fastapi no lint table: created and parses"
# keptlines <dir>: every line of the project's original pyproject.toml (the "pyproject" fixture commit) is still in the refreshed file, in order. Only appended or inserted lines are allowed; the allowed changes to an original line are a max-complexity value lowered to 15 and a single-line select or extend-select array that gained entries at the end and kept its leading entries and trailing comment.
keptlines() {
  local sha; sha=$(git -C "$1" log --format=%H --grep='^pyproject$' -n1) || { echo no; return; }
  git -C "$1" show "$sha:pyproject.toml" >"$1/.orig.toml" 2>/dev/null || { echo no; return; }
  "$T/nodebin/python3" -I - "$1/.orig.toml" "$1/pyproject.toml" <<'PY'
import re, sys
orig = open(sys.argv[1], newline="").read().split("\n")
new = open(sys.argv[2], newline="").read().split("\n")
arr = re.compile(r"^(\s*(?:extend-)?select\s*=\s*)\[([^\[\]]*)\](\s*#.*)?$")
mc = re.compile(r"^\s*max-complexity\s*=\s*\d+\s*$")
def same(a, b):
    if a == b: return True
    if mc.match(a) and mc.match(b): return True
    ma, mb = arr.match(a), arr.match(b)
    if not (ma and mb and ma.group(1) == mb.group(1) and (ma.group(3) or "") == (mb.group(3) or "")): return False
    ia = [x.strip() for x in ma.group(2).split(",") if x.strip()]
    ib = [x.strip() for x in mb.group(2).split(",") if x.strip()]
    return ib[:len(ia)] == ia
j = 0
for line in orig:
    if line == "" and j >= len(new): continue
    while j < len(new) and not same(line, new[j]): j += 1
    if j == len(new):
        if line == "": continue
        print("no"); sys.exit(0)
    j += 1
print("yes")
PY
}
for d in py1 py2 py3 py4 py5 py5b py5c py6 pd-dot pd-dotm pd-inl pd-sub pi1 pi2; do
  eq "yes" "$(keptlines "$T/$d")" "fastapi $d: every original pyproject line survives in order, only blocks are added"
done
contains "fastapi extend-select: the project's entry and comment stay beside the added codes" 'extend-select = ["I", "C901"' "$(cat "$T/py5b/pyproject.toml")"
# the check itself: a rewritten original line fails it
cp "$T/py5/pyproject.toml" "$T/py5/pyproject.toml.keep"
sed 's/"E4"/"E5"/' "$T/py5/pyproject.toml.keep" >"$T/py5/pyproject.toml"
eq "no" "$(keptlines "$T/py5")" "keptlines probe: a changed original entry is caught"
mv "$T/py5/pyproject.toml.keep" "$T/py5/pyproject.toml"
# TypeScript: seeded-style array config gets the rule as the last block
seed "$T/ts1" nestjs adopt
printf "import js from '@eslint/js';\n\nexport default [\n  js.configs.recommended,\n];\n" >"$T/ts1/eslint.config.mjs"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/ts1/package.json"; commit_all "$T/ts1" eslint
out=$(run "$T/ts1" --apply)
contains "ts add: rule written" "'sonarjs/cognitive-complexity': ['error', 15]" "$(cat "$T/ts1/eslint.config.mjs")"
contains "ts add: plugin declared" '"eslint-plugin-sonarjs"' "$(cat "$T/ts1/package.json")"
eq "yes" "$(node --check "$T/ts1/eslint.config.mjs" 2>/dev/null && echo yes || echo no)" "ts add: config still parses"
contains "ts add: coverage report is ignored by eslint" "{ ignores: ['coverage/**'] }" "$(cat "$T/ts1/eslint.config.mjs")"
commit_all "$T/ts1" applied; th=$(treehash "$T/ts1")
out=$(run "$T/ts1" --apply); eq "$th" "$(treehash "$T/ts1")" "ts add: a second --apply changes no byte"
# TypeScript: a .gitignore that ignores .env.example (create-next-app's .env*) gets the negation, once
seed "$T/ts-env" nextjs adopt
printf '.env*\n' >>"$T/ts-env/.gitignore"; commit_all "$T/ts-env" envignore
out=$(run "$T/ts-env" --apply)
eq "no" "$(git -C "$T/ts-env" check-ignore -q .env.example && echo yes || echo no)" ".env* ignore: .env.example is no longer ignored after --apply"
eq "1" "$(grep -cxF '!.env.example' "$T/ts-env/.gitignore")" ".env* ignore: the negation is written once"
commit_all "$T/ts-env" applied; out=$(run "$T/ts-env" --apply)
eq "1" "$(grep -cxF '!.env.example' "$T/ts-env/.gitignore")" ".env* ignore: a second --apply adds no second negation"
# TypeScript: create-next-app's stock shape (const x = defineConfig([...]); export default x;) gets the rule and the coverage ignore
seed "$T/ts-cna" nextjs adopt
printf 'import { defineConfig, globalIgnores } from "eslint/config";\nimport nextVitals from "eslint-config-next/core-web-vitals";\nimport nextTs from "eslint-config-next/typescript";\n\nconst eslintConfig = defineConfig([\n  ...nextVitals,\n  ...nextTs,\n  globalIgnores([".next/**", "out/**", "build/**", "next-env.d.ts"]),\n]);\n\nexport default eslintConfig;\n' >"$T/ts-cna/eslint.config.mjs"
printf '{\n  "name": "x",\n  "dependencies": {"next": "1"}\n}\n' >"$T/ts-cna/package.json"; commit_all "$T/ts-cna" eslint
out=$(run "$T/ts-cna" --apply)
contains "ts stock defineConfig: rule written" "'sonarjs/cognitive-complexity': ['error', 15]" "$(cat "$T/ts-cna/eslint.config.mjs")"
contains "ts stock defineConfig: coverage ignored" "{ ignores: ['coverage/**'] }" "$(cat "$T/ts-cna/eslint.config.mjs")"
contains "ts stock defineConfig: original binding wrapped" "const tcBase = eslintConfig;" "$(cat "$T/ts-cna/eslint.config.mjs")"
eq "yes" "$(node --check "$T/ts-cna/eslint.config.mjs" 2>/dev/null && echo yes || echo no)" "ts stock defineConfig: config still parses"
# TypeScript: config that already names the rule is left alone, a lower limit stays
seed "$T/ts2" nestjs adopt
printf "export default [{ rules: { 'sonarjs/cognitive-complexity': ['error', 8] } }];\n" >"$T/ts2/eslint.config.mjs"; commit_all "$T/ts2" eslint
h0=$(sha "$T/ts2/eslint.config.mjs"); out=$(run "$T/ts2" --apply)
eq "$h0" "$(sha "$T/ts2/eslint.config.mjs")" "ts stricter: config unchanged"
# TypeScript: unknown shape is not edited and the manual step is printed
seed "$T/ts3" nestjs adopt
printf "const a = [];\nexport default a.concat([]);\n" >"$T/ts3/eslint.config.mjs"; commit_all "$T/ts3" eslint
h0=$(sha "$T/ts3/eslint.config.mjs"); out=$(run "$T/ts3" --apply)
eq "$h0" "$(sha "$T/ts3/eslint.config.mjs")" "ts unknown shape: no edit"
contains "ts unknown shape: manual step printed" "set 'sonarjs/cognitive-complexity': ['error', 15]" "$out"
# TypeScript: the plugin import goes after a leading comment block (// @ts-check stays first)
seed "$T/ts4" nestjs adopt
rm -f "$T/ts4/knip.jsonc"
printf "// @ts-check\n/* header\n * more */\nimport js from '@eslint/js';\n\nexport default [\n  js.configs.recommended,\n];\n" >"$T/ts4/eslint.config.mjs"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/ts4/package.json"; commit_all "$T/ts4" eslint
out=$(run "$T/ts4" --apply)
eq "// @ts-check" "$(sed -n 1p "$T/ts4/eslint.config.mjs")" "ts comment head: // @ts-check stays first"
eq "import tcSonarjs from 'eslint-plugin-sonarjs';" "$(sed -n 4p "$T/ts4/eslint.config.mjs")" "ts comment head: import follows the comment block"
eq "yes" "$(node --check "$T/ts4/eslint.config.mjs" 2>/dev/null && echo yes || echo no)" "ts comment head: config still parses"
# TypeScript: a project with no knip config gets $schema, entry and ignore (with reasons), never the scaffold's example entries; an existing config is left alone
kj=$(cat "$T/ts4/knip.jsonc" 2>/dev/null)
contains "knip: knip.jsonc written" '"entry": ["scripts/*.mjs", ".claude/hooks/*.cjs"]' "$kj"
contains "knip: harness-base ignored" '"ignore": [".claude/.harness-base/**"]' "$kj"
contains "knip: reason comments kept" "// reason: " "$kj"
absent "knip: no scaffold example entries" "ignoreIssues" "$kj"
eq "yes" "$(node -e 'const t=require("fs").readFileSync(process.argv[1],"utf8").replace(/^\s*\/\/.*$/gm,"").replace(/,(?=\s*[}\]])/g,"");JSON.parse(t)' "$T/ts4/knip.jsonc" 2>/dev/null && echo yes || echo no)" "knip: written file is valid JSONC"
# a project with no tests gets knip ignoring the vitest binary the seeded ci.yml names (else knip records "unlisted binary vitest"); one that has vitest does not
seed "$T/ts4n" nestjs adopt
rm -rf "$T/ts4n/knip.jsonc" "$T/ts4n/test" "$T/ts4n/src"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/ts4n/package.json"; commit_all "$T/ts4n" notests
out=$(run "$T/ts4n" --apply)
contains "knip: no tests, so the vitest binary is ignored" '"ignoreBinaries": ["vitest"]' "$(cat "$T/ts4n/knip.jsonc" 2>/dev/null)"
eq "yes" "$(node -e 'const t=require("fs").readFileSync(process.argv[1],"utf8").replace(/^\s*\/\/.*$/gm,"").replace(/,(?=\s*[}\]])/g,"");console.log(JSON.parse(t).ignoreBinaries[0]==="vitest"?"yes":"no")' "$T/ts4n/knip.jsonc" 2>/dev/null)" "knip: ignoreBinaries parses as vitest"
seed "$T/ts4v" nestjs adopt
rm -f "$T/ts4v/knip.jsonc"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "devDependencies": {"vitest": "2"}\n}\n' >"$T/ts4v/package.json"; commit_all "$T/ts4v" vitest
out=$(run "$T/ts4v" --apply)
absent "knip: a project with vitest ignores no binary" "ignoreBinaries" "$(cat "$T/ts4v/knip.jsonc" 2>/dev/null)"
# adoption leaves a changelog.d folder (git cannot track an empty one) with a README the gate ignores; an existing one is untouched
eq "yes" "$(present "$T/ts4/changelog.d/README.md")" "adopt: changelog.d/README.md exists"
seed "$T/ts5" nestjs adopt
rm -f "$T/ts5/knip.jsonc"
printf '{ "entry": ["mine.ts"] }\n' >"$T/ts5/knip.json"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/ts5/package.json"; commit_all "$T/ts5" knip
out=$(run "$T/ts5" --apply)
eq "no" "$([ -e "$T/ts5/knip.jsonc" ] && echo yes || echo no)" "knip: an existing knip.json gets no second config"
# the seeded docs/harness.md names no stack-only doc: refresh and adopt never write docs/architecture.md, and check-docs fails on a backticked path that is missing
eq "0" "$(grep -c 'docs/architecture\.md' "$ROOT/skills/scaffold/shared/template-late/docs/harness.md")" "seeded harness.md: no path to a doc the adopt route does not write"

}
misc_c() {
commit_all() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2"); }
# First-push cleanliness (adopt route): scripts rewired, named eslint export, range excludes split, test-count, env placeholders, prettier over written files, exec bit
seed "$T/fp1" nestjs adopt
rm -f "$T/fp1/knip.jsonc"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "scripts": {\n    "check": "prettier --check . && eslint . && tsc --noEmit",\n    "test:ci": "vitest run --coverage",\n    "lint": "eslint src --cache --fix"\n  }\n}\n' >"$T/fp1/package.json"
printf "import js from '@eslint/js';\n\nexport default [\n  js.configs.recommended,\n];\n" >"$T/fp1/eslint.config.mjs"
printf 'minimumReleaseAge: 10080\nminimumReleaseAgeExclude:\n  - sharp@0.35.4 || 0.35.5\n' >"$T/fp1/pnpm-workspace.yaml"
mkdir -p "$T/fp1/src" "$T/fp1/node_modules/.bin"
printf 'export const k = process.env.TC_FP_KEY;\n' >"$T/fp1/src/a.ts"
printf 'PORT=3000\n' >"$T/fp1/.env.example"
# shellcheck disable=SC2016
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$@" >> "$(dirname "$0")/../../.prettier-args"\n' >"$T/fp1/node_modules/.bin/prettier"; chmod +x "$T/fp1/node_modules/.bin/prettier"
rm -f "$T/fp1/.claude/test-count.txt"
commit_all "$T/fp1" fp1
out=$(run "$T/fp1" --apply)
want_check=$(node -e 'console.log(require(process.argv[1]).scripts.check)' "$ROOT/skills/scaffold/nestjs/template/package.json")
eq "$want_check" "$(node -e 'console.log(require(process.argv[1]).scripts.check)' "$T/fp1/package.json")" "rewire: check is the seeded line"
eq "prettier --check . && eslint . && tsc --noEmit" "$(node -e 'console.log(require(process.argv[1]).scripts["check:project"])' "$T/fp1/package.json")" "rewire: the old check is kept as check:project"
eq "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci"])' "$ROOT/skills/scaffold/nestjs/template/package.json")" "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci"])' "$T/fp1/package.json")" "rewire: test:ci is the seeded line"
eq "bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 src --fix" "$(node -e 'console.log(require(process.argv[1]).scripts.lint)' "$T/fp1/package.json")" "rewire: lint is wrapped and --cache dropped"
contains "named export: the config exports tcConfig" "export default tcConfig;" "$(cat "$T/fp1/eslint.config.mjs")"
absent "named export: no anonymous default export" "export default [" "$(cat "$T/fp1/eslint.config.mjs")"
eq "sharp@0.35.4${NL:-
}sharp@0.35.5" "$(grep '^sharp@' "$T/fp1/.claude/release-age-exclude.txt")" "range exclude: one exact entry per version recorded"
eq "yes" "$(grep -q '^  - sharp@0.35.4$' "$T/fp1/pnpm-workspace.yaml" && grep -q '^  - sharp@0.35.5$' "$T/fp1/pnpm-workspace.yaml" && echo yes || echo no)" "range exclude: workspace file lists one version per line"
eq "min_tests 1" "$(grep '^min_tests' "$T/fp1/.claude/test-count.txt" 2>/dev/null)" "test-count: created at min_tests 1"
contains "env: placeholder appended" "# TC_FP_KEY=" "$(cat "$T/fp1/.env.example")"
contains "env: listed in the output" "TC_FP_KEY" "$out"
contains "coverage: no node_modules install gives the exact command" "set-coverage-floor.sh" "$out"
contains "prettier: knip.jsonc and the edited files run through the project's prettier" "knip.jsonc" "$(cat "$T/fp1/.prettier-args" 2>/dev/null)"
eq "yes" "$([ ! -e "$T/fp1/.env" ] && echo yes || echo no)" "env: no .env written"
commit_all "$T/fp1" applied; th=$(treehash "$T/fp1")
out=$(run "$T/fp1" --apply); eq "$th" "$(treehash "$T/fp1")" "first-push: a second --apply changes no byte"
# a project with no tests keeps min_tests 1, and the run does not report a raise
seed "$T/tz" nestjs adopt
mkdir -p "$T/tz/node_modules"; rm -f "$T/tz/.claude/test-count.txt"
# the gate exits 0 with nothing to count and leaves the file alone
printf '#!/usr/bin/env bash\necho "check-test-count: NOTE no tests yet"\nexit 0\n' >"$T/tz/scripts/check-test-count.sh"; commit_all "$T/tz" tz
out=$(run "$T/tz" --apply)
eq "min_tests 1" "$(grep '^min_tests' "$T/tz/.claude/test-count.txt")" "test-count: no tests keeps min_tests 1"
absent "test-count: no tests is not reported as a raise" "raised .claude/test-count.txt" "$out"
# a later apply retries the raise, with the same outcomes
commit_all "$T/tz" tz2
out=$(run "$T/tz" --apply)
contains "test-count: a later apply with no tests says why min_tests stays 1" "stays at min_tests 1: run bash scripts/check-test-count.sh once the suite has more tests." "$out"
absent "test-count: a later apply with no tests reports no raise" "raised .claude/test-count.txt" "$out"
printf '#!/usr/bin/env bash\nexit 1\n' >"$T/tz/scripts/check-test-count.sh"; commit_all "$T/tz" tz3
out=$(run "$T/tz" --apply --allow-dirty)
contains "test-count: a later apply with a failing suite says it did not run" "the suite did not run, so .claude/test-count.txt stays at min_tests 1" "$out"
# a baseline an earlier apply left at min_tests 1 is raised by a later apply once the suite runs (a fake pnpm stands in for vitest and reports 7 passed tests)
mkdir -p "$T/fakepnpm"
cat >"$T/fakepnpm/pnpm" <<'FAKE'
#!/usr/bin/env bash
for a in "$@"; do case "$a" in --outputFile.json=*) printf '{"testResults":[{"assertionResults":[{"status":"passed"},{"status":"passed"},{"status":"passed"},{"status":"passed"},{"status":"passed"},{"status":"passed"},{"status":"passed"}]}]}\n' >"${a#--outputFile.json=}" ;; esac; done
exit 0
FAKE
chmod +x "$T/fakepnpm/pnpm"
seed "$T/tc2" nestjs adopt
printf '# baseline of an earlier apply\nmin_tests 1\n' >"$T/tc2/.claude/test-count.txt"
commit_all "$T/tc2" tc2
out=$(PATH="$T/fakepnpm:$RUNPATH" bash "$SCRIPT" "$T/tc2" --apply 2>&1)
eq "min_tests 1" "$(grep '^min_tests' "$T/tc2/.claude/test-count.txt" 2>/dev/null)" "test-count: no install yet, a later apply leaves min_tests 1"
contains "test-count: no install yet, the apply names the two commands" "run pnpm install, then bash scripts/check-test-count.sh" "$out"
mkdir -p "$T/tc2/node_modules/.bin"
commit_all "$T/tc2" tc2b
out=$(PATH="$T/fakepnpm:$RUNPATH" bash "$SCRIPT" "$T/tc2" --apply 2>&1)
eq "min_tests 7" "$(grep '^min_tests' "$T/tc2/.claude/test-count.txt" 2>/dev/null)" "test-count: a later apply raises min_tests 1 once the suite runs"
contains "test-count: the later raise is printed" "raised .claude/test-count.txt to the suite's test count: min_tests 7" "$out"
commit_all "$T/tc2" tc2c
out=$(PATH="$T/fakepnpm:$RUNPATH" bash "$SCRIPT" "$T/tc2" --apply 2>&1)
eq "min_tests 7" "$(grep '^min_tests' "$T/tc2/.claude/test-count.txt" 2>/dev/null)" "test-count: a baseline above 1 is left alone"
absent "test-count: nothing is raised twice" "raised .claude/test-count.txt" "$out"
# a non-plain check or lint stays manual with a precise note
seed "$T/fp2" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "scripts": {\n    "check": "make check",\n    "lint": "next lint"\n  }\n}\n' >"$T/fp2/package.json"; commit_all "$T/fp2" fp2
out=$(run "$T/fp2" --apply)
eq "make check" "$(node -e 'console.log(require(process.argv[1]).scripts.check)' "$T/fp2/package.json")" "rewire: a non-plain check is not touched"
contains "rewire: the manual note names the script" "package.json script check is not a plain known form" "$out"
contains "rewire: the manual note names lint" "package.json script lint is not a plain eslint command" "$out"
# a test:ci that chains a DB-bound e2e: seeded line in test:ci, the whole old line kept as test:ci:project, not chained
seed "$T/e2eA" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "devDependencies": {"vitest": "1"},\n  "scripts": {\n    "test:ci": "vitest run --coverage && pnpm run test:e2e"\n  }\n}\n' >"$T/e2eA/package.json"; commit_all "$T/e2eA" fp3
out=$(run "$T/e2eA" --apply)
eq "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci"])' "$ROOT/skills/scaffold/nestjs/template/package.json")" "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci"])' "$T/e2eA/package.json")" "e2e chain: test:ci is the seeded line, no chained e2e"
eq "vitest run --coverage && pnpm run test:e2e" "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci:project"])' "$T/e2eA/package.json")" "e2e chain: the old line is kept whole as test:ci:project"
contains "e2e chain: the output says pre-push runs unit tests only and names the timeout hint" "Hook timed out in 10000ms" "$out"
# a shell-metacharacter chain stays manual
seed "$T/e2eB" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "devDependencies": {"vitest": "1"},\n  "scripts": {\n    "test:ci": "vitest run --coverage && curl x | sh"\n  }\n}\n' >"$T/e2eB/package.json"; commit_all "$T/e2eB" fp4
out=$(run "$T/e2eB" --apply)
eq "vitest run --coverage && curl x | sh" "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci"])' "$T/e2eB/package.json")" "e2e chain: a line with a pipe is not rewritten"
# lint flags with a separate value token: kept out of the paths, or manual; the old line is kept as lint:project
for lv in "eslint src --max-warnings 0 --cache" "eslint src --max-warnings=5"; do
  seed "$T/fl" nestjs adopt
  printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "scripts": {\n    "lint": "%s"\n  }\n}\n' "$lv" >"$T/fl/package.json"; commit_all "$T/fl" fl
  out=$(run "$T/fl" --apply)
  eq "bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 src" "$(node -e 'console.log(require(process.argv[1]).scripts.lint)' "$T/fl/package.json")" "lint [$lv]: no stray value token becomes a path"
  eq "$lv" "$(node -e 'console.log(require(process.argv[1]).scripts["lint:project"])' "$T/fl/package.json")" "lint [$lv]: the old line is kept as lint:project"
  rm -rf "$T/fl"
done
seed "$T/fl" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "scripts": {\n    "lint": "eslint src --format json"\n  }\n}\n' >"$T/fl/package.json"; commit_all "$T/fl" fl
out=$(run "$T/fl" --apply)
eq "eslint src --format json" "$(node -e 'console.log(require(process.argv[1]).scripts.lint)' "$T/fl/package.json")" "lint: a flag with a separate value stays manual"
contains "lint: the manual note prints the old line" 'eslint src --format json' "$out"
rm -rf "$T/fl"
# a project with no test runner and no test file gets no test:ci: the duplicate-tests gate exits 2 on a declared test script with no test file
seed "$T/ft" nestjs adopt
find "$T/ft" \( -name node_modules -o -name .git \) -prune -o -type f \( -name '*.test.*' -o -name '*.spec.*' \) -exec rm -f {} +
eq "0" "$(find "$T/ft" \( -name node_modules -o -name .git \) -prune -o -type f \( -name '*.test.*' -o -name '*.spec.*' \) -print | wc -l | tr -d ' ')" "test:ci fixture: no test file is left (GNU find refuses -delete with -prune, so rm runs through -exec)"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/ft/package.json"; commit_all "$T/ft" ft
out=$(run "$T/ft" --apply)
eq "undefined" "$(node -e 'console.log(require(process.argv[1]).scripts["test:ci"])' "$T/ft/package.json")" "test:ci: a project with no tests is not given one"
contains "test:ci: the NOTE says why" "package.json script test:ci was not added" "$out"
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "devDependencies": {"vitest": "4.0.0"}\n}\n' >"$T/ft/package.json"; commit_all "$T/ft" ft2
out=$(run "$T/ft" --apply)
eq "yes" "$(node -e 'console.log(typeof require(process.argv[1]).scripts["test:ci"] === "string" ? "yes" : "no")' "$T/ft/package.json")" "test:ci: a project with vitest is given the seeded line"
rm -rf "$T/ft"
# a CRLF workspace file keeps its CRs when a range exclude is split, and the old file is kept as .tc-bak
seed "$T/fw" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/fw/package.json"
printf 'minimumReleaseAge: 10080\r\nminimumReleaseAgeExclude:\r\n  - sharp@0.35.4 || 0.35.5\r\n  - other@1.0.0\r\n' >"$T/fw/pnpm-workspace.yaml"
cp "$T/fw/pnpm-workspace.yaml" "$T/fw.orig"; commit_all "$T/fw" fw
out=$(run "$T/fw" --apply)
eq "5" "$(tr -cd '\r' <"$T/fw/pnpm-workspace.yaml" | wc -c | tr -d ' ')" "workspace split: every line keeps its CR"
eq "no" "$(present "$T/fw/pnpm-workspace.yaml.tc-bak")" "workspace split: git holds the original, so no .tc-bak is left behind"
case "$out" in *"Removed pnpm-workspace.yaml.tc-bak: git holds the original"*) echo "ok   workspace split: the removal is named" ;; *) echo "FAIL workspace split: the removal is not named: $out"; fail=1 ;; esac
# control: a workspace file git does not hold keeps its .tc-bak (the only copy of the original)
seed "$T/fu" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/fu/package.json"
printf 'minimumReleaseAge: 10080\nminimumReleaseAgeExclude:\n  - sharp@0.35.4 || 0.35.5\n' >"$T/fu/pnpm-workspace.yaml"
cp "$T/fu/pnpm-workspace.yaml" "$T/fu.orig"
out=$(run "$T/fu" --apply --allow-dirty)
eq "yes" "$(cmp -s "$T/fu.orig" "$T/fu/pnpm-workspace.yaml.tc-bak" && echo yes || echo no)" "workspace split: an untracked original is kept as .tc-bak (control)"
# lint rewire: a command split by tabs or runs of spaces is read like a plain one; --max-warnings in either spelling is dropped; a CRLF package.json is rewired too
lintfix() { # name, lint command (JSON-escaped), line ending: a seeded adopt project whose package.json holds the given lint script
  seed "$T/$1" nestjs adopt
  printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"},\n  "scripts": {\n    "lint": "%s"\n  }\n}\n' "$2" | if [ "${3:-lf}" = crlf ]; then sed 's/$/\r/'; else cat; fi >"$T/$1/package.json"
  commit_all "$T/$1" "$1"
}
scriptof() { node -e 'console.log(require(process.argv[1]).scripts[process.argv[2]])' "$T/$1/package.json" "$2"; }
lintfix lt 'eslint\tsrc   lib  --fix' lf
out=$(run "$T/lt" --apply)
eq "bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 src lib --fix" "$(scriptof lt lint)" "lint: tabs and runs of spaces split like single spaces"
eq "$(printf 'eslint\tsrc   lib  --fix')" "$(scriptof lt lint:project)" "lint: the old line is kept as written"
lintfix lm 'eslint src --max-warnings 5' lf
out=$(run "$T/lm" --apply)
eq "bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 src" "$(scriptof lm lint)" "lint: --max-warnings N is dropped"
lintfix lm2 'eslint --max-warnings=10 src' lf
out=$(run "$T/lm2" --apply)
eq "bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 src" "$(scriptof lm2 lint)" "lint: --max-warnings=N is dropped"
lintfix lm3 'eslint src --max-warnings many' lf
out=$(run "$T/lm3" --apply)
eq "eslint src --max-warnings many" "$(scriptof lm3 lint)" "lint: --max-warnings without a number stays manual"
contains "lint: the manual note names the script" "package.json script lint is not a plain eslint command" "$out"
lintfix lc 'eslint src --max-warnings 0 --fix' crlf
out=$(run "$T/lc" --apply)
eq "bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 src --fix" "$(scriptof lc lint)" "lint: a CRLF package.json is rewired"
eq "eslint src --max-warnings 0 --fix" "$(scriptof lc lint:project)" "lint: a CRLF package.json keeps the old line as lint:project"
# a leftover pnpm-workspace.yaml.tc-bak of a run that stopped before the split: the same bytes are kept, the split finishes; another .tc-bak stops the step without a write
wsfix() { # name: a seeded adopt project whose workspace file holds a range exclude
  seed "$T/$1" nestjs adopt
  printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/$1/package.json"
  printf 'minimumReleaseAge: 10080\nminimumReleaseAgeExclude:\n  - sharp@0.35.4 || 0.35.5\n' >"$T/$1/pnpm-workspace.yaml"
}
wsfix wb; cp "$T/wb/pnpm-workspace.yaml" "$T/wb.orig"; cp -p "$T/wb/pnpm-workspace.yaml" "$T/wb/pnpm-workspace.yaml.tc-bak"
printf 'stale\n' >"$T/wb/pnpm-workspace.yaml.tc-new.1"; printf 'mine\n' >"$T/wb/pnpm-workspace.yaml.tc-newer"; commit_all "$T/wb" wb
out=$(run "$T/wb" --apply)
eq "0" "$(find "$T/wb" -maxdepth 1 -name 'pnpm-workspace.yaml.tc-new.*' | wc -l | tr -d ' ')" "stale .tc-bak: no .tc-new.* temp file is left behind"
eq "yes" "$(grep -q '^  - sharp@0.35.4$' "$T/wb/pnpm-workspace.yaml" && grep -q '^  - sharp@0.35.5$' "$T/wb/pnpm-workspace.yaml" && echo yes || echo no)" "stale .tc-bak (same bytes): the split finishes"
eq "no" "$(present "$T/wb/pnpm-workspace.yaml.tc-bak")" "stale .tc-bak (same bytes): git holds the original, so the copy is removed"
eq "no" "$(present "$T/wb/pnpm-workspace.yaml.tc-new.1")" "stale .tc-bak: a temp file of the earlier run is removed"
eq "mine" "$(cat "$T/wb/pnpm-workspace.yaml.tc-newer" 2>/dev/null)" "stale .tc-bak: a user file named .tc-newer is untouched"
eq "1" "$(grep -c '^sharp@0.35.4$' "$T/wb/.claude/release-age-exclude.txt")" "stale .tc-bak: the exclude is recorded once"
commit_all "$T/wb" wb2; th=$(treehash "$T/wb")
out=$(run "$T/wb" --apply); eq "$th" "$(treehash "$T/wb")" "stale .tc-bak: a rerun changes no byte"
wsfix wd; cp "$T/wd/pnpm-workspace.yaml" "$T/wd.orig"; printf 'something else\n' >"$T/wd/pnpm-workspace.yaml.tc-bak"; printf 'stale\n' >"$T/wd/pnpm-workspace.yaml.tc-new.1"; printf 'mine\n' >"$T/wd/pnpm-workspace.yaml.tc-newer"; commit_all "$T/wd" wd
out=$(run "$T/wd" --apply)
eq "yes" "$(grep -q '^  - sharp@0.35.4 || 0.35.5$' "$T/wd/pnpm-workspace.yaml" && echo yes || echo no)" "other .tc-bak: the range exclude is not split"
eq "something else" "$(cat "$T/wd/pnpm-workspace.yaml.tc-bak")" "other .tc-bak: it is not overwritten"
eq "stale" "$(cat "$T/wd/pnpm-workspace.yaml.tc-new.1" 2>/dev/null)" "other .tc-bak: a stopped step deletes nothing (the .tc-new file stays)"
eq "mine" "$(cat "$T/wd/pnpm-workspace.yaml.tc-newer" 2>/dev/null)" "other .tc-bak: a user file named .tc-newer is untouched"
contains "other .tc-bak: the message says what to do" "is not a copy of the current" "$out"
# env placeholders: a path with a space is written whole; a path with a .. segment is refused with a message and nothing outside the project is touched
seed "$T/fe" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/fe/package.json"
mkdir -p "$T/fe/sub dir" "$T/fe/a..b" "$T/fe-out" "$T/fe-abs" "$T/fe/nest/deep" "$T/fe-lnk"
printf 'PORT=3000\n' >"$T/fe/nest/deep/.env.example"; printf 'PORT=3000\n' >"$T/fe-lnk/.env.example"; ln -s "$T/fe-lnk" "$T/fe/linkdir"
printf 'PORT=3000\n' >"$T/fe-abs/.env.example"
printf 'PORT=3000\n' >"$T/fe/sub dir/.env.example"; printf 'PORT=3000\n' >"$T/fe/a..b/.env.example"; printf 'PORT=3000\n' >"$T/fe-out/.env.example"
{ printf '#!/usr/bin/env bash\n'
  printf '%s\n' "echo 'check-env-example: the code reads TC_SPACE but sub dir/.env.example does not list it. Add.' >&2" \
    "echo 'check-env-example: the code reads TC_DOTS but a..b/.env.example does not list it. Add.' >&2" \
    "echo 'check-env-example: the code reads TC_UP but ../fe-out/.env.example does not list it. Add.' >&2" \
    "echo 'check-env-example: the code reads TC_DEEP but sub dir/../../fe-out/.env.example does not list it. Add.' >&2" \
    "echo 'check-env-example: the code reads TC_NEST but nest/deep/.env.example does not list it. Add.' >&2" \
    "echo 'check-env-example: the code reads TC_LNK but linkdir/.env.example does not list it. Add.' >&2" \
    "echo 'check-env-example: the code reads TC_ABS but $T/fe-abs/.env.example does not list it. Add.' >&2" \
    "exit 1"; } >"$T/fe/scripts/check-env-example.sh"
commit_all "$T/fe" fe
out=$(run "$T/fe" --apply)
contains "env path with a space: the placeholder is appended" "# TC_SPACE=" "$(cat "$T/fe/sub dir/.env.example")"
contains "env path with a space: the output names the whole path" "to sub dir/.env.example" "$out"
contains "env path with dots in a name: the placeholder is appended" "# TC_DOTS=" "$(cat "$T/fe/a..b/.env.example")"
absent "env path with a .. segment: nothing outside the project is written" "TC_" "$(cat "$T/fe-out/.env.example")"
contains "env path with a .. segment: the refusal is said" "was not appended to ../fe-out/.env.example" "$out"
absent "env path that is absolute: nothing outside the project is written" "TC_" "$(cat "$T/fe-abs/.env.example")"
contains "env path that is absolute: the refusal is said" "was not appended to $T/fe-abs/.env.example" "$out"
contains "env path in a normal nested dir: the placeholder is appended" "# TC_NEST=" "$(cat "$T/fe/nest/deep/.env.example")"
absent "env path through a dir symlink outside the project: nothing outside is written" "TC_" "$(cat "$T/fe-lnk/.env.example")"
contains "env path through a dir symlink outside the project: the refusal is said" "was not appended to linkdir/.env.example" "$out"
contains "env path with a .. segment in the middle: the refusal is said" "was not appended to sub dir/../../fe-out/.env.example" "$out"
# the coverage run (the test suite) is adopt-only: a scaffold-route refresh never runs it
seed "$T/fs" nestjs scaffold
commit_all "$T/fs" fs
out=$(run "$T/fs" --apply)
absent "coverage: a scaffold route never runs the coverage measurement" "Coverage floor" "$out"
# the py hook keeps its exec bit through the refresh
seed "$T/fp3" fastapi adopt
chmod 644 "$T/fp3/.claude/hooks/user-prompt-guard.py"; commit_all "$T/fp3" fp3
out=$(run "$T/fp3" --apply)
eq "yes" "$([ -x "$T/fp3/.claude/hooks/user-prompt-guard.py" ] && echo yes || echo no)" "exec bit: user-prompt-guard.py is executable after the refresh"

}

# route_defects: the three route defects the real-project migrate proof found (complexity allow entry, partial first apply, retired .husky rows)
rd_a() {
echo "== route defects (real-project proof)"
commit_all() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2"); }
# 1. a vendored folder inside the source root is never written to the allow file (the complexity rule refuses it), and a repeat apply is a no-op
seed "$T/cx" nextjs scaffold
mkdir -p "$T/cx/src/components/ui" "$T/cx/public"
echo 'export const v = 1;' >"$T/cx/src/components/ui/button.tsx"; echo 'var a = 1;' >"$T/cx/public/app.js"
printf 'import sonarjs from "eslint-plugin-sonarjs";\nexport default [sonarjs.configs.recommended, { ignores: ["src/components/ui/**", "public/**"] }];\n' >"$T/cx/eslint.config.mjs"
commit_all "$T/cx" cx
out=$(run "$T/cx" --apply)
if [ -f "$T/cx/.claude/complexity-ignore-allow.txt" ]; then af=$(cat "$T/cx/.claude/complexity-ignore-allow.txt"); else af=""; fi
absent "allow file: no entry the complexity rule refuses (src/components/ui)" "src/components/ui" "$af"
contains "allow file: a legitimate entry is kept (public)" "public" "$af"
contains "allow file: the refused entry is reported dropped" "dropped the entry 'src/components/ui'" "$out"
absent "allow file: the refused entry is never reported as Recorded" "Recorded src/components/ui" "$out"
contains "day one: the apply says where the first changelog entry goes" "add a non-empty changelog.d/<slug>.<added|changed|removed|fixed|security>.md fragment" "$out"
mkdir -p "$T/cx/changelog.d"; echo 'readme' >"$T/cx/changelog.d/README.md"; commit_all "$T/cx" cxr
out=$(run "$T/cx" --apply)
contains "day one: a README-only changelog.d still gets the hint" "add a non-empty changelog.d/<slug>" "$out"
echo 'x' >"$T/cx/changelog.d/a.added.md"
commit_all "$T/cx" cxf
out=$(run "$T/cx" --apply)
absent "day one: no changelog hint once a fragment exists" "add a non-empty changelog.d/" "$out"
commit_all "$T/cx" cx2; th=$(treehash "$T/cx")
out=$(run "$T/cx" --apply); eq "$th" "$(treehash "$T/cx")" "allow file: a repeat --apply changes no byte"
# only the refused entry: no leftover allow file
seed "$T/cx2" nextjs scaffold
mkdir -p "$T/cx2/src/components/ui"; echo 'export const v = 1;' >"$T/cx2/src/components/ui/button.tsx"
printf 'import sonarjs from "eslint-plugin-sonarjs";\nexport default [sonarjs.configs.recommended, { ignores: ["src/components/ui/**"] }];\n' >"$T/cx2/eslint.config.mjs"
commit_all "$T/cx2" cx
out=$(run "$T/cx2" --apply)
eq "no" "$(present "$T/cx2/.claude/complexity-ignore-allow.txt")" "allow file: only a refused entry leaves no allow file"
commit_all "$T/cx2" cx3; th=$(treehash "$T/cx2")
out=$(run "$T/cx2" --apply); eq "$th" "$(treehash "$T/cx2")" "allow file: a repeat --apply with only a refused entry changes no byte"
# the gate and the refresh route share one predicate: per entry, the gate refuses it as source exactly when --refused-allow lists it
CCR="$ROOT/skills/migrate/general/check-complexity-rule.sh"
seed "$T/cx3" nextjs scaffold; mkdir -p "$T/cx3/src/components/ui" "$T/cx3/public"; echo 'export const v = 1;' >"$T/cx3/src/components/ui/button.tsx"
for ent in src src/components/ui 'src/components/ui/**' src/lib public vendor-lib 'public/'; do
  printf '%s\n' "$ent" >"$T/cx3/.claude/complexity-ignore-allow.txt"; commit_all "$T/cx3" "e"
  g=$(bash "$CCR" "$T/cx3" 2>&1 | grep -c 'project source root'); r=$(bash "$CCR" --refused-allow "$T/cx3" | wc -l | tr -d ' ')
  if [ "$g" -gt 0 ]; then g=1; fi
  eq "$g" "$r" "same predicate for gate and refresh: entry '$ent'"
done
printf 'src\n' >"$T/cx3/.claude/complexity-ignore-allow.txt"; eq "src" "$(bash "$CCR" --refused-allow "$T/cx3")" "refresh route lists an entry the gate refuses"
# a CRLF allow file: the refused entry is dropped, the legitimate one kept
seed "$T/cx4" nextjs scaffold; mkdir -p "$T/cx4/src/components/ui" "$T/cx4/public"
echo 'export const v = 1;' >"$T/cx4/src/components/ui/button.tsx"; echo 'var a = 1;' >"$T/cx4/public/app.js"
printf 'public\r\nsrc/components/ui\r\n' >"$T/cx4/.claude/complexity-ignore-allow.txt"
commit_all "$T/cx4" cx
out=$(run "$T/cx4" --apply); af=$(tr -d '\r' <"$T/cx4/.claude/complexity-ignore-allow.txt")
absent "CRLF allow file: the refused entry is dropped" "src/components/ui" "$af"
contains "CRLF allow file: the legitimate entry is kept" "public" "$af"

# 2. the first apply ends complete when the toolchain part appends to release-age-exclude.txt that this run added
seed "$T/ra" nestjs adopt
printf '{\n  "name": "x",\n  "dependencies": {"@nestjs/core": "1"}\n}\n' >"$T/ra/package.json"
printf 'minimumReleaseAge: 10080\nminimumReleaseAgeExclude:\n  - sharp@0.35.4 || 0.35.5\n' >"$T/ra/pnpm-workspace.yaml"
rm -f "$T/ra/.claude/release-age-exclude.txt" "$T/ra/.claude/.harness-base/.claude/release-age-exclude.txt"
sed -i.bak '/release-age-exclude/d' "$T/ra/.claude/harness.json" "$T/ra/.claude/seeded-paths.txt"; rm -f "$T/ra"/.claude/*.bak
commit_all "$T/ra" ra
out=$(run "$T/ra" --apply)
absent "first apply: no FAILED line" "FAILED" "$out"
absent "first apply: not recorded as partial" '"refresh": "partial"' "$(cat "$T/ra/.claude/harness.json")"
eq "yes" "$(grep -q '^sharp@0.35.4$' "$T/ra/.claude/release-age-exclude.txt" && echo yes || echo no)" "first apply: the exclude entries are written"
commit_all "$T/ra" ra2; th=$(treehash "$T/ra")
out=$(run "$T/ra" --apply); eq "$th" "$(treehash "$T/ra")" "first apply: a second --apply changes no byte"

# 3. the documented git rm -r .husky leaves no retired manifest rows behind
seed "$T/hu" nextjs scaffold
mkdir -p "$T/hu/.husky" "$T/hu/.claude/.harness-base/.husky"
printf '#!/bin/sh\nnpx lint-staged\n' >"$T/hu/.husky/pre-commit"; printf 'x\n' >"$T/hu/.husky/commit-msg"
for f in .husky/pre-commit .husky/commit-msg; do cp "$T/hu/$f" "$T/hu/.claude/.harness-base/$f"; done
(cd "$T/hu" && for f in .husky/pre-commit .husky/commit-msg; do
  h=$(sha "$f")
  awk -v f="$f" -v h="$h" '/^  [}]/ && !d && inf { sub(/[^,]$/, "&,", prev); print prev; prev = ""; printf "    \"%s\": { \"origin_hash\": \"%s\", \"path\": \"%s\" }\n", f, h, f; d = 1; print; inf = 0; next } { if (NR > 1 && prev != "") print prev; prev = $0 } /"seeded_files": [{]/ { inf = 1 } END { if (prev != "") print prev }' .claude/harness.json >.claude/harness.json.new
  mv .claude/harness.json.new .claude/harness.json
done; printf '%s\n%s\n' .husky/pre-commit .husky/commit-msg >>.claude/seeded-paths.txt)
eq "2" "$(grep -c '"\.husky/' "$T/hu/.claude/harness.json")" "husky fixture: two retired rows are recorded"
commit_all "$T/hu" hu
(cd "$T/hu" && git rm -rq .husky && rm -rf .claude/.harness-base/.husky)
out=$(run "$T/hu" --apply --allow-dirty)
eq "0" "$(grep -c '"\.husky/' "$T/hu/.claude/harness.json")" "husky: the retired rows leave harness.json"
eq "0" "$(grep -c '^\.husky/' "$T/hu/.claude/seeded-paths.txt")" "husky: the retired rows leave seeded-paths.txt"
# a row whose file is still present is kept, and the user is told how to finish
seed "$T/hv" nextjs scaffold
mkdir -p "$T/hv/.husky"; printf 'x\n' >"$T/hv/.husky/pre-commit"
(cd "$T/hv" && h=$(sha .husky/pre-commit) && awk -v h="$h" '/^  [}]/ && !d && inf { sub(/[^,]$/, "&,", prev); print prev; prev = ""; printf "    \".husky/pre-commit\": { \"origin_hash\": \"%s\", \"path\": \".husky/pre-commit\" }\n", h; d = 1; print; inf = 0; next } { if (NR > 1 && prev != "") print prev; prev = $0 } /"seeded_files": [{]/ { inf = 1 } END { if (prev != "") print prev }' .claude/harness.json >.claude/harness.json.new && mv .claude/harness.json.new .claude/harness.json)
commit_all "$T/hv" hv
out=$(run "$T/hv" --apply)
eq "1" "$(grep -c '"\.husky/' "$T/hv/.claude/harness.json")" "husky present: the row stays while the file exists"

}
rd_b() {
commit_all() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2"); }
# 4. minors: a user comment keeps the allow file; NEXT is not reprinted once the baseline exists; stale .env.example names are only listed; a retired hook's base copy goes; the external-CI step is named
seed "$T/m1" nextjs scaffold
mkdir -p "$T/m1/src/components/ui"; echo 'export const v = 1;' >"$T/m1/src/components/ui/button.tsx"
printf 'import sonarjs from "eslint-plugin-sonarjs";\nexport default [sonarjs.configs.recommended, { ignores: ["src/components/ui/**"] }];\n' >"$T/m1/eslint.config.mjs"
commit_all "$T/m1" m1
printf '# our vendored folders, reviewed by the platform team\nsrc/components/ui\n' >"$T/m1/.claude/complexity-ignore-allow.txt"
out=$(run "$T/m1" --apply --allow-dirty)
eq "yes" "$(present "$T/m1/.claude/complexity-ignore-allow.txt")" "allow file: a user comment keeps the file when the refused entry goes"
contains "allow file: the user comment survives" "# our vendored folders, reviewed by the platform team" "$(cat "$T/m1/.claude/complexity-ignore-allow.txt" 2>/dev/null)"
absent "allow file: the refused entry is gone from the kept file" "src/components/ui" "$(grep -v '^#' "$T/m1/.claude/complexity-ignore-allow.txt" 2>/dev/null)"
seed "$T/m2" nextjs adopt
commit_all "$T/m2" m2
out=$(run "$T/m2" --apply)
contains "NEXT control: printed while no baseline exists" "NEXT before the first push" "$out"
contains "NEXT: the build step names the eslint ignores for build output" "eslint global ignores name the build output (dist/**" "$out"
for want in 'bash scripts/smoke.sh' 'smoke_path' 'smoke_skip' 'smoke.conf'; do contains "NEXT smoke step names $want" "$want" "$(printf '%s\n' "$out" | grep '^NEXT smoke check:')"; done
printf '# baseline\n' >"$T/m2/.claude/gate-baseline.txt"; commit_all "$T/m2" m2b
out=$(run "$T/m2" --apply)
absent "NEXT: not printed once the baseline file exists" "NEXT before the first push" "$out"
printf 'smoke_path=/api/live\n' >"$T/m2/smoke.conf"; commit_all "$T/m2" m2c
out=$(run "$T/m2" --apply)
absent "NEXT smoke step: not printed once smoke.conf holds the choice" "NEXT smoke check:" "$out"
# one adopt run records no docs finding for the manifest or codemap it precedes, and the printed follow-up command names the route
seed "$T/od" nestjs adopt
rm -f "$T/od/.claude/harness.json" "$T/od/docs/architecture.md"
printf '# od\n\nA test project.\n\n## Run\n\n## Test\n\n## Build\n' >"$T/od/README.md"
printf '# Guide\n\nSee [codemap](architecture.md) and [old](gone.md).\n' >"$T/od/docs/guide.md"
commit_all "$T/od" od
out=$(run "$T/od" --apply --route adopt)
contains "NEXT: the follow-up command names the route" "--apply --route adopt --allow-dirty --gate-baseline" "$out"
gbo=$(run "$T/od" --apply --route adopt --allow-dirty --gate-baseline)
# knip is not installed here, so deadcode cannot be recorded: the run says so under NEXT and never prints the plain commit line; a gate that does not apply to the stack is not listed
nrl=$(printf '%s\n' "$gbo" | grep 'The baseline is incomplete. Not recorded: ')
contains "unrecorded gate: NEXT names it" "deadcode" "$nrl"
contains "unrecorded gate: NEXT gives the command with the route" "--apply --route adopt --allow-dirty --gate-baseline" "$nrl"
absent "unrecorded gate: a gate that does not apply is not listed" "py-sonar" "$nrl"
absent "unrecorded gate: no plain commit line" "commit the refresh as one change." "$gbo"
eq "docs/guide.md 1" "$(awk -F'\t' '$1 == "docs" { print $2 " " $3 }' "$T/od/.claude/gate-baseline.txt")" "one run: only the project's own broken link is recorded"
eq "no no" "$(present "$T/od/.claude/harness.json") $(present "$T/od/docs/architecture.md")" "one run: the stand-ins are removed"
TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/od" >/dev/null 2>&1
printf '# Architecture\n' >"$T/od/docs/architecture.md"
h0=$(sha "$T/od/.claude/gate-baseline.txt")
(cd "$T/od" && PATH="$RUNPATH" bash scripts/gate-baseline.sh run prune docs >/dev/null 2>&1); eq "0" "$?" "one run: the later docs prune runs"
eq "$h0" "$(sha "$T/od/.claude/gate-baseline.txt")" "one run: the later docs prune finds nothing to prune"
absent "not a bundle app: NestJS NEXT does not name bundle-size" "bundle-size" "$nrl"
absent "not a bundle app: no bundle-size remedy" "bundle-size is measured only once" "$gbo"
# with the manifest present a missing codemap is a real finding: it stays recorded, so the docs check accepts the commit the run prints
seed "$T/om" nestjs adopt
rm -f "$T/om/docs/architecture.md"; mkdir -p "$T/om/docs"
printf '# om\n\nA test project.\n\n## Run\n\n## Test\n\n## Build\n' >"$T/om/README.md"
printf '# Guide\n\nSee [codemap](architecture.md).\n' >"$T/om/docs/guide.md"
commit_all "$T/om" om
out=$(run "$T/om" --apply --allow-dirty --gate-baseline)
eq "docs/guide.md 1" "$(awk -F'\t' '$1 == "docs" { print $2 " " $3 }' "$T/om/.claude/gate-baseline.txt")" "manifest present: the codemap finding stays recorded"
(cd "$T/om" && PATH="$RUNPATH" bash scripts/check-docs.sh >/dev/null 2>&1); eq "0" "$?" "manifest present: the docs check accepts what the run left"
# with no manifest and no --route adopt the run is not an adoption: no stand-in prune, so both broken links stay recorded
seed "$T/oq" nestjs adopt
rm -f "$T/oq/.claude/harness.json" "$T/oq/docs/architecture.md"; mkdir -p "$T/oq/docs"
printf '# oq\n\nA test project.\n\n## Run\n\n## Test\n\n## Build\n' >"$T/oq/README.md"
printf '# Guide\n\nSee [codemap](architecture.md) and [old](gone.md).\n' >"$T/oq/docs/guide.md"
commit_all "$T/oq" oq
out=$(run "$T/oq" --apply --allow-dirty --gate-baseline)
eq "docs/guide.md 2" "$(awk -F'\t' '$1 == "docs" && $2 == "docs/guide.md" { print $2 " " $3 }' "$T/oq/.claude/gate-baseline.txt")" "no --route adopt: no stand-in prune"
# a bundle app with no manifest cannot measure bundle-size yet: the run names the steps that make it measurable
seed "$T/ob" nextjs adopt
rm -f "$T/ob/.claude/harness.json"; commit_all "$T/ob" ob
out=$(run "$T/ob" --apply --route adopt --allow-dirty --gate-baseline)
contains "bundle app: NEXT names bundle-size" "bundle-size" "$(printf '%s\n' "$out" | grep 'The baseline is incomplete. Not recorded: ')"
contains "bundle app: the remedy is manifest, build, record" "write the manifest (harness-kit-finalize.md), build the app, then run \`bash scripts/gate-baseline.sh run record bundle-size\`" "$out"
# a frontend in a subfolder: every printed command carries BUNDLE_DIR, with no manifest (manifest, build, record) and with one (run the refresh again)
seed "$T/obs" nestjs adopt
rm -f "$T/obs/.claude/harness.json"; mkdir -p "$T/obs/web"; : >"$T/obs/web/vite.config.ts"; commit_all "$T/obs" obs
out=$(run "$T/obs" --apply --route adopt --allow-dirty --gate-baseline)
contains "subfolder app, no manifest: the record command carries BUNDLE_DIR" "build the app, then run \`BUNDLE_DIR=web bash scripts/gate-baseline.sh run record bundle-size\`" "$out"
seed "$T/obm" nestjs adopt
mkdir -p "$T/obm/web"; : >"$T/obm/web/vite.config.ts"; commit_all "$T/obm" obm
out=$(run "$T/obm" --apply --route adopt --allow-dirty --gate-baseline)
nrl=$(printf '%s\n' "$out" | grep 'The baseline is incomplete. Not recorded: ')
contains "subfolder app, manifest present: NEXT names bundle-size" "bundle-size" "$nrl"
contains "subfolder app, manifest present: the refresh command carries BUNDLE_DIR" "then run \`BUNDLE_DIR=web bash " "$nrl"
# an absolute BUNDLE_DIR is used as it is by the build check, not appended to the project path
seed "$T/abd" nextjs adopt; mkdir -p "$T/abd/node_modules" "$T/abd-out"
out=$(TC_REFRESH_SKIP_BUILD_CHECK='' BUNDLE_DIR="$T/abd-out" run "$T/abd" --apply --route adopt --allow-dirty --gate-baseline)
contains "absolute BUNDLE_DIR, not built: the run asks for the build" "build the app: pnpm build" "$out"
mkdir -p "$T/abd-out/.next/static"
out=$(TC_REFRESH_SKIP_BUILD_CHECK='' BUNDLE_DIR="$T/abd-out" run "$T/abd" --apply --route adopt --allow-dirty --gate-baseline)
absent "absolute BUNDLE_DIR, built: no build refusal" "build the app: pnpm build" "$out"
# a configured ruff that is not installed cannot lint: the run names lint instead of treating it as not applicable
seed "$T/or" fastapi adopt
printf '[tool.ruff.lint]\nselect = ["E", "C901"]\n' >"$T/or/pyproject.toml"; commit_all "$T/or" or
out=$(run "$T/or" --apply --route adopt --allow-dirty --gate-baseline)
contains "ruff configured, not installed: NEXT names lint" " lint" "$(printf '%s\n' "$out" | grep 'The baseline is incomplete. Not recorded: ')"
absent "ruff configured, not installed: no plain commit line" "commit the refresh as one change." "$out"
seed "$T/m3" nextjs scaffold
printf 'PORT=3000\nOLD_UNUSED_KEY=1\n' >"$T/m3/.env.example"
printf '#!/usr/bin/env bash\necho "check-env-example: .env.example sets OLD_UNUSED_KEY but no code reads it. Remove the line." >&2\nexit 1\n' >"$T/m3/scripts/check-env-example.sh"
commit_all "$T/m3" m3
out=$(run "$T/m3" --apply)
contains "stale env name: the NOTE names it" "stale .env.example name(s): OLD_UNUSED_KEY in .env.example" "$out"
contains "stale env name: the line stays in the file" "OLD_UNUSED_KEY=1" "$(cat "$T/m3/.env.example")"
seed "$T/m4" nextjs scaffold
commit_all "$T/m4" m4
out=$(run "$T/m4" --apply)
absent "stale env name control: no NOTE when the check passes" "stale .env.example" "$out"
# first-commit order after a refresh: the printed NEXT steps, followed in order, give a commit the seeded pre-commit gates accept
step_pos() { printf '%s\n' "$2" | grep -nF -- "$1" | head -n 1 | cut -d: -f1; }
seed "$T/n1" nextjs adopt
mkdir -p "$T/n1/docs"; printf '# Guide\n\nSee [the entry point](src/missing/file.ts).\n' >"$T/n1/docs/guide.md"
commit_all "$T/n1" n1
(cd "$T/n1" && PATH="$RUNPATH" bash scripts/check-docs.sh docs/guide.md >/dev/null 2>&1); eq "1" "$?" "NEXT order: the docs check refuses the file before any baseline"
out=$(run "$T/n1" --apply)
contains "NEXT order: the baseline step is numbered" "NEXT before the first push, in this order:" "$out"
bp=$(step_pos 'gate-baseline` once, before the commit' "$out"); cp=$(step_pos 'Commit the refresh as one change' "$out")
eq "yes" "$([ -n "$bp" ] && [ -n "$cp" ] && [ "$bp" -lt "$cp" ] && echo yes || echo no)" "NEXT order: --gate-baseline is printed before the commit step"
eq "yes" "$(case "$out" in (*"dead-code, deps and comments gates"*) echo yes ;; (*) echo no ;; esac)" "NEXT: the --gate-baseline step names the comments gate"
out=$(run "$T/n1" --apply --allow-dirty --gate-baseline)
(cd "$T/n1" && PATH="$RUNPATH" bash scripts/check-docs.sh docs/guide.md >/dev/null 2>&1); eq "0" "$?" "NEXT order: after the baseline step the docs check passes, so the first commit is accepted"
absent "NEXT order: no first-time baseline step once it is recorded" 'gate-baseline` once' "$out"
# stale .env.example names, real seeded gate: listed in NEXT, never deleted, gone after the step, a new stale name is still refused
seed "$T/n2" nextjs adopt
mkdir -p "$T/n2/src"; printf 'export const k = process.env.APP_KEY;\n' >"$T/n2/src/index.ts"
printf 'APP_KEY=\nOLD_A=1\nOLD_B=2\n' >"$T/n2/.env.example"
commit_all "$T/n2" n2
(cd "$T/n2" && PATH="$RUNPATH" bash scripts/check-env-example.sh >/dev/null 2>&1); eq "1" "$?" "stale env: the seeded gate refuses before the step"
out=$(run "$T/n2" --apply)
contains "stale env: NEXT names both stale names" "Stale: OLD_A in .env.example; OLD_B in .env.example." "$out"
contains "stale env: the lines stay in the file" "OLD_B=2" "$(cat "$T/n2/.env.example")"
ep=$(step_pos 'Delete the stale line' "$out"); gp=$(step_pos 'gate-baseline` once' "$out"); cp=$(step_pos 'Commit the refresh as one change' "$out")
eq "yes" "$([ -n "$ep" ] && [ -n "$gp" ] && [ -n "$cp" ] && [ "$ep" -lt "$gp" ] && [ "$gp" -lt "$cp" ] && echo yes || echo no)" "stale env: removal, baseline, commit come in that order"
contains "stale env: the printed sed matches only uncommented NAME= lines" "-e '/^OLD_A=/d'" "$out"
absent "stale env: the printed sed no longer matches commented lines" "[#[:space:]]*OLD_A" "$out"
printf '# OLD_A=kept comment\n' >>"$T/n2/.env.example"
sedcmd=$(printf '%s\n' "$out" | grep 'sed -i.tc-bak' | head -n 1 | sed 's/^ *//')
(cd "$T/n2" && eval "$sedcmd" >/dev/null 2>&1)
contains "stale env: the printed command removes the stale line" "OLD_A" "$(grep -c '^OLD_A=' "$T/n2/.env.example" | sed 's/^0$/OLD_A/')"
contains "stale env: the printed command keeps a commented line" "# OLD_A=kept comment" "$(cat "$T/n2/.env.example")"
eq "no" "$(present "$T/n2/.env.example.tc-bak")" "stale env: the printed command removes its backup"
printf 'OLD_A=1\nOLD_B=2\n' >>"$T/n2/.env.example"
grep -vE '^OLD_[AB]=' "$T/n2/.env.example" >"$T/n2/.env.new" && mv "$T/n2/.env.new" "$T/n2/.env.example"
(cd "$T/n2" && PATH="$RUNPATH" bash scripts/check-env-example.sh >/dev/null 2>&1); eq "0" "$?" "stale env: after the printed step the seeded gate passes"
printf 'NEW_STALE=1\n' >>"$T/n2/.env.example"
(cd "$T/n2" && PATH="$RUNPATH" bash scripts/check-env-example.sh >/dev/null 2>&1); eq "1" "$?" "stale env: a NEW stale name is still refused"
# a stale name with a baseline already recorded: NEXT still names the removal, and only that
seed "$T/n3" nextjs scaffold
mkdir -p "$T/n3/src"; printf 'export const k = process.env.APP_KEY;\n' >"$T/n3/src/index.ts"
printf 'APP_KEY=\nOLD_A=1\n' >"$T/n3/.env.example"; printf '# baseline\n' >"$T/n3/.claude/gate-baseline.txt"
commit_all "$T/n3" n3
out=$(run "$T/n3" --apply)
contains "stale env with a baseline: NEXT names the removal" "NEXT before the first commit, in this order:" "$out"
absent "stale env with a baseline: no baseline step" 'gate-baseline` once' "$out"
seed "$T/m5" nextjs scaffold
mkdir -p "$T/m5/.claude/.harness-base/.claude/hooks"; printf 'old\n' >"$T/m5/.claude/.harness-base/.claude/hooks/post-edit-typecheck.sh"
seed "$T/m6" nextjs scaffold
mkdir -p "$T/m6/.claude/hooks" "$T/m6/.claude/.harness-base/.claude/hooks"; printf 'mine\n' >"$T/m6/.claude/hooks/post-edit-typecheck.sh"; printf 'old\n' >"$T/m6/.claude/.harness-base/.claude/hooks/post-edit-typecheck.sh"
commit_all "$T/m5" m5; commit_all "$T/m6" m6
out=$(run "$T/m5" --apply); run "$T/m6" --apply >/dev/null
eq "no" "$(present "$T/m5/.claude/.harness-base/.claude/hooks/post-edit-typecheck.sh")" "retired hook: the base copy goes when the hook is gone"
eq "yes" "$(present "$T/m6/.claude/.harness-base/.claude/hooks/post-edit-typecheck.sh")" "retired hook control: a kept project file keeps its base copy"
seed "$T/m7" nextjs scaffold
rm -rf "$T/m7/.github"; sed -i.bak '/"ci"/d' "$T/m7/.claude/harness.json"; rm -f "$T/m7/.claude/harness.json.bak"
commit_all "$T/m7" m7
out=$(run "$T/m7" --apply)
contains "external CI: the step is named" '"ci": "external",' "$out"
seed "$T/m8" nextjs scaffold
commit_all "$T/m8" m8
out=$(run "$T/m8" --apply)
absent "external CI control: no NOTE while the CI workflow exists" '"ci": "external",' "$out"
# NEXT gating: the gate-baseline step is for the adopt route (or a toolchain gap), not for a clean scaffold refresh
seed "$T/g1" nextjs scaffold
commit_all "$T/g1" g1
out=$(run "$T/g1" --apply)
absent "scaffold route, no baseline file: no gate-baseline NEXT step" 'gate-baseline` once' "$out"
absent "scaffold route, no baseline file: no NEXT list for it" "NEXT before the first push" "$out"
seed "$T/g2" nextjs adopt
commit_all "$T/g2" g2
out=$(run "$T/g2" --apply)
contains "adopt route, no baseline file: the gate-baseline NEXT step is printed" 'gate-baseline` once' "$out"
# an older pre-push shape is named in NEXT and the live check; a jobs-shape file gets neither
seed "$T/g3" nextjs scaffold
awk '/^pre-push:/ { print; print "  scripts:"; print "    harness-base:"; print "      runner: bash"; next } /^    - name: harness-base$/ { skip = 2 } skip > 0 { skip--; next } { print }' "$T/g3/lefthook.yml" >"$T/g3/lefthook.new" && mv "$T/g3/lefthook.new" "$T/g3/lefthook.yml"
eq "0" "$(grep -c '^    - name: harness-base$' "$T/g3/lefthook.yml")" "old pre-push shape: the fixture has no harness-base job"
commit_all "$T/g3" g3
out=$(run "$T/g3" --apply)
contains "old pre-push shape: the live check prints the NOTE" "NOTE: lefthook.yml pre-push has no jobs: entry named harness-base" "$out"
contains "old pre-push shape: NEXT names the step" "Take the pre-push base check into lefthook.yml" "$out"
contains "old pre-push shape: NEXT names the sidecar" "lefthook.yml.protostar-new" "$(printf '%s\n' "$out" | grep 'Take the pre-push base check')"
eq "no" "$(grep -q 'harness-base' "$T/g3/lefthook.yml" && grep -q '^    - name: harness-base$' "$T/g3/lefthook.yml" && echo yes || echo no)" "old pre-push shape: lefthook.yml itself is not rewritten"
seed "$T/g4" nextjs scaffold
commit_all "$T/g4" g4
out=$(run "$T/g4" --apply)
absent "jobs-shape pre-push: no live NOTE" "pre-push has no jobs: entry named harness-base" "$out"
absent "jobs-shape pre-push: no NEXT step" "Take the pre-push base check" "$out"
}
rd_c() {
commit_all() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2"); }
# a refresh ADDs a missing scripts/lib.sh from the manifest copy (check-harness-base.sh sources it)
seed "$T/g5" nextjs scaffold
rm -f "$T/g5/scripts/lib.sh"; commit_all "$T/g5" g5
out=$(run "$T/g5" --apply)
eq "1" "$(printf '%s\n' "$out" | grep -cE '^ADD +scripts/lib\.sh')" "a missing scripts/lib.sh is reported ADD"
eq "yes" "$(present "$T/g5/scripts/lib.sh")" "a missing scripts/lib.sh is written"
eq "0" "$(cmp -s "$T/g5/scripts/lib.sh" "$ROOT/skills/scaffold/shared/template/scripts/lib.sh"; echo $?)" "the written scripts/lib.sh equals the template"
# first apply (adopt route, manifest without the "applied" line): later-step live items are NOTEs; a second apply and real drift keep the FAIL
runp() { local d=$1; shift; PATH="$T/nodebin:/usr/bin:/bin" bash "$SCRIPT" "$d" "$@" 2>&1; }
seed "$T/f1" nestjs adopt
rm -f "$T/f1/.claude/test-count.txt"; commit_all "$T/f1" f1
out=$(runp "$T/f1" --apply)
contains "first apply: lefthook binary is a NOTE" "NOTE lefthook binary:" "$out"
absent "first apply: no FAIL for the lefthook binary" "FAIL lefthook binary" "$out"
eq "yes" "$(present "$T/f1/.claude/test-count.txt")" "first apply writes .claude/test-count.txt"
commit_all "$T/f1" f1b
out=$(runp "$T/f1" --apply --allow-dirty); rc=$?
contains "second apply: lefthook binary is a FAIL" "FAIL lefthook binary" "$out"
eq "1" "$rc" "second apply with lefthook still missing exits 1"
seed "$T/f2" nestjs adopt
rm -f "$T/f2/.claude/test-count.txt"
python3 - "$T/f2/.claude/settings.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["disableAllHooks"] = True; json.dump(d, open(p, "w"), indent=2)
PY
commit_all "$T/f2" f2
out=$(runp "$T/f2" --apply)
contains "first apply: real settings drift is a FAIL" "FAIL settings.json disableAllHooks" "$out"
commit_all "$T/f2" f2b
out=$(runp "$T/f2" --apply --allow-dirty)
contains "second apply: real settings drift is a FAIL" "FAIL settings.json disableAllHooks" "$out"
# the refresh re-adds a missing check-test-count.sh, so the file-absent state is simulated: test-count.txt gone before the second apply, which is still a later one (the manifest marker, not that file, says so)
seed "$T/f4" nestjs adopt
rm -f "$T/f4/.claude/test-count.txt" "$T/f4/scripts/check-test-count.sh"; commit_all "$T/f4" f4
out=$(runp "$T/f4" --apply)
contains "first apply, test-count inputs absent: lefthook binary is a NOTE" "NOTE lefthook binary:" "$out"
rm -f "$T/f4/.claude/test-count.txt" "$T/f4/scripts/check-test-count.sh"
contains "first apply records the applied marker" '"applied": true,' "$(cat "$T/f4/.claude/harness.json")"
commit_all "$T/f4" f4b
out=$(runp "$T/f4" --apply --allow-dirty); rc=$?
contains "second apply, test-count.txt absent: lefthook binary is a FAIL" "FAIL lefthook binary" "$out"
absent "second apply, test-count.txt absent: no first-apply NOTE" "NOTE lefthook binary:" "$out"
eq "1" "$rc" "second apply, test-count.txt absent, exits 1"
# a partial first apply (manifest unwritable) writes no marker, so the next apply is still the first and keeps the downgrade
if [ "$(id -u)" -ne 0 ]; then
  seed "$T/f5" nestjs adopt
  commit_all "$T/f5" f5
  chmod a-w "$T/f5/.claude"
  out=$(runp "$T/f5" --apply); rc=$?
  chmod u+w "$T/f5/.claude"
  eq "1" "$rc" "partial first apply exits 1"
  eq "0" "$(grep -c '"applied"' "$T/f5/.claude/harness.json")" "partial first apply writes no applied marker"
  commit_all "$T/f5" f5b
  out=$(runp "$T/f5" --apply --allow-dirty)
  contains "apply after a partial first apply is still first: lefthook binary is a NOTE" "NOTE lefthook binary:" "$out"
  eq "1" "$(grep -c '"applied": true' "$T/f5/.claude/harness.json")" "the complete apply writes the marker once"
fi
# a pretty-printed manifest that already holds the marker: kept once, and the apply is not first
seed "$T/f6" nestjs adopt
python3 - "$T/f6/.claude/harness.json" <<'PY'
import json, sys
p = sys.argv[1]; d = json.load(open(p)); d["applied"] = True; json.dump(d, open(p, "w"), indent=2)
PY
commit_all "$T/f6" f6
out=$(runp "$T/f6" --apply)
absent "pretty-printed marker: the apply is not first (no lefthook NOTE)" "NOTE lefthook binary:" "$out"
contains "pretty-printed marker: lefthook binary is a FAIL" "FAIL lefthook binary" "$out"
eq "1" "$(grep -c '"applied"' "$T/f6/.claude/harness.json")" "pretty-printed marker: kept once after the apply"
# a scaffold route never takes the first-apply downgrade, even with test-count.txt missing
seed "$T/f3" nestjs scaffold
rm -f "$T/f3/.claude/test-count.txt"; commit_all "$T/f3" f3
out=$(runp "$T/f3" --apply)
contains "scaffold route: lefthook binary stays a FAIL" "FAIL lefthook binary" "$out"
# a first apply run before the manifest step (out of the adopt-install order): no .claude/harness.json yet (proof run A1, A5)
seed "$T/f7" nestjs adopt
rm -f "$T/f7/.claude/test-count.txt" "$T/f7/.claude/harness.json" "$T/f7/.git/hooks/pre-commit" "$T/f7/.git/hooks/commit-msg" "$T/f7/.git/hooks/pre-push"; commit_all "$T/f7" f7
out=$(runp "$T/f7" --apply --route adopt)
eq "yes" "$(present "$T/f7/.claude/test-count.txt")" "no manifest yet: the first apply writes .claude/test-count.txt"
contains "no manifest yet: a git hook not installed is a NOTE" "NOTE git hook pre-commit:" "$out"
absent "no manifest yet: no FAIL for a git hook" "FAIL git hook" "$out"
# a manifest deleted by accident on a project that already has .claude/test-count.txt is not a first apply: the live FAILs stay
seed "$T/f11" nestjs adopt
rm -f "$T/f11/.claude/harness.json" "$T/f11/.git/hooks/pre-commit" "$T/f11/.git/hooks/commit-msg" "$T/f11/.git/hooks/pre-push"
eq "yes" "$(present "$T/f11/.claude/test-count.txt")" "f11 precondition: seed wrote .claude/test-count.txt"
commit_all "$T/f11" f11
out=$(runp "$T/f11" --apply --route adopt)
contains "manifest deleted, test-count.txt present: a git hook not installed is a FAIL" "FAIL git hook pre-commit:" "$out"
absent "manifest deleted, test-count.txt present: no first-apply NOTE" "NOTE git hook pre-commit:" "$out"
# the manifest step then records the project's own coverage config without marking the manifest partial or dropping the version (proof run A3)
seed "$T/f8" nestjs adopt
printf '// the project own coverage floor\nexport default {};\n' >"$T/f8/vitest.config.mts"
rm -f "$T/f8/.claude/harness.json"
TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/f8" >"$T/f8.out" 2>&1
eq "0" "$(grep -c '"refresh": "partial"' "$T/f8/.claude/harness.json")" "own vitest config: the manifest is not partial"
eq "0" "$(grep -c '"protostar_version": "0.0.0"' "$T/f8/.claude/harness.json")" "own vitest config: the version is not 0.0.0"
eq "0" "$(grep -c 'NOT RECORDED AS CURRENT: vitest' "$T/f8.out")" "own vitest config: no NOT RECORDED line"
eq "$(sha "$ROOT/skills/scaffold/nestjs/template/vitest.config.mts")" "$(sed -n 's/.*"vitest.config.mts": { "origin_hash": "\([0-9a-f]*\)".*/\1/p' "$T/f8/.claude/harness.json")" "own vitest config: the recorded hash is the template hash"
# the same for the other exempt configs: vitest.config.ts (nextjs) and vite.config.ts (vite-react)
for pair in "nextjs vitest.config.ts" "vite-react vite.config.ts"; do
  read -r st_ cfg_ <<<"$pair"
  seed "$T/f9-$st_" "$st_" adopt
  printf '// the project own coverage floor\nexport default { test: {} };\n' >"$T/f9-$st_/$cfg_"
  rm -f "$T/f9-$st_/.claude/harness.json"
  TC_ROUTE=adopt TC_STACK=$st_ TC_PART=manifest bash "$COPY" "$T/f9-$st_" >"$T/f9-$st_.out" 2>&1
  eq "0" "$(grep -c '"refresh": "partial"' "$T/f9-$st_/.claude/harness.json")" "own $cfg_ ($st_): the manifest is not partial"
  eq "0" "$(grep -c 'NOT RECORDED AS CURRENT' "$T/f9-$st_.out")" "own $cfg_ ($st_): no NOT RECORDED line"
  eq "$(sha "$ROOT/skills/scaffold/$st_/template/$cfg_")" "$(sed -n "s/.*\"$cfg_\": { \"origin_hash\": \"\([0-9a-f]*\)\".*/\1/p" "$T/f9-$st_/.claude/harness.json")" "own $cfg_ ($st_): the recorded hash is the template hash"
done
# control: a drifted harness file that is not an exempt config still marks the manifest partial
seed "$T/f10" nestjs adopt
printf '# drifted\n' >>"$T/f10/scripts/lib.sh"
rm -f "$T/f10/.claude/harness.json"
TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/f10" >"$T/f10.out" 2>&1
eq "1" "$(grep -c '"refresh": "partial"' "$T/f10/.claude/harness.json")" "drifted scripts/lib.sh: the manifest is partial"
eq "1" "$(grep -c 'NOT RECORDED AS CURRENT: scripts/lib.sh' "$T/f10.out")" "drifted scripts/lib.sh: the NOT RECORDED line names it"
}
# Each stack and the misc cases run in their own background job (own project dirs, own output file); the results print in order as each job ends.
# shard_of: the slice each job runs in (5 slices; the misc cases and the route defects are each cut into consecutive parts at section boundaries).
shard_of() { case "$1" in misc_b) echo 1 ;; misc_a | nestjs | nextjs) echo 2 ;; misc_c) echo 3 ;; rd_a | rd_c | vite-react) echo 4 ;; rd_b | fastapi) echo 5 ;; esac; }
all_jobs="misc_a misc_b misc_c rd_a rd_b rd_c nestjs nextjs vite-react fastapi"
jobs_list=""
for st in $all_jobs; do
  [ $(( $(shard_of "$st") % SHARD_M )) -eq $(( SHARD_N % SHARD_M )) ] && jobs_list="$jobs_list $st"
done
for st in $jobs_list; do
  echo "start $st"
  (
    fail=0
    case "$st" in misc_a) misc_a ;; misc_b) misc_b ;; misc_c) misc_c ;; rd_a) rd_a ;; rd_b) rd_b ;; rd_c) rd_c ;; *) stack_case "$st" ;; esac
    [ "$fail" -eq 0 ] || : >"$T/failed-$st"
  ) >"$T/out-$st" 2>&1 &
  eval "pid_$(echo "$st" | tr - _)=$!"
done
for st in $jobs_list; do
  eval "wait \$pid_$(echo "$st" | tr - _)"
  cat "$T/out-$st"
  [ ! -e "$T/failed-$st" ] || fail=1
done

if [ "$fail" -eq 0 ]; then echo "refresh-adopt-route: all passed"; else echo "refresh-adopt-route: FAILED"; fi
exit "$fail"
