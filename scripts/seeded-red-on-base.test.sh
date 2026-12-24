#!/usr/bin/env bash
# scripts/seeded-red-on-base.test.sh — probes P1-P10 of the seeded scripts/check-red-on-base.sh, for ts and py.
# Threat model: a bug fix pushed with a test that passes without the fix. Closed scope: the trigger is a fixed changelog fragment; the verdict is whether a test file fails at the merge base. Not hostile-agent hardening.
# The runners are stubs (a node_modules/.bin/vitest stub that runs each test file with node, and a pnpm trap that relinks node_modules the way pnpm 12 does, so any use of pnpm by the gate fails probe N1; a stub pytest module in a real venv) so the probes are offline and fast; each test file reads src/value.txt, which is "bug" at the base and "fixed" after the fix. The real runners are proved by the real scaffold runs (the real hook-speed run, named in the PR body).
# Usage: bash scripts/seeded-red-on-base.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
GATE="$SH/template/scripts/check-red-on-base.sh"
LIB="$SH/template/scripts/lib.sh"
PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-red-on-base.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check > /dev/null || { echo "seeded-red-on-base.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-rob.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
BASH_BIN=$(command -v bash)
REALPATH=$PATH

# vitest stub (the gate runs node_modules/.bin/vitest directly): "vitest run [--flags] files": runs each file with node (node's stderr is appended to $NODE_ERR_LOG, because the gate shows no runner output on a red or refused run); any failure is exit 1; no file is "No test files found". It also writes a cache file under node_modules, as vitest does.
cat > "$T/vitest.stub" << 'SH'
#!/usr/bin/env bash
[ "${SHIM_DIE:-}" = 1 ] && exit 7
[ "${STUB_NOOUT:-}" = 1 ] && exit 1
mkdir -p node_modules/.vite node_modules/.vite-temp node_modules/.tmp && : > node_modules/.vite/results.json && : > node_modules/.vite-temp/y && : > node_modules/.tmp/y
shift 1
n=0; rc=0
for a in "$@"; do case "$a" in --*) ;; *) n=$((n + 1)); node "$a" > /dev/null 2>> "${NODE_ERR_LOG:-/dev/null}" || rc=1 ;; esac; done
[ "$n" -gt 0 ] || { echo "No test files found"; exit 1; }
[ "$rc" -eq 0 ] || echo " Test Files  1 failed (1)"
exit $rc
SH
chmod +x "$T/vitest.stub"
# pnpm trap: pnpm 12 relinks the top-level node_modules entries of the folder it runs in, through a symlinked node_modules into the project. The trap does the same and then fails the run, so a gate that calls pnpm cannot pass N1.
mkdir -p "$T/shim"
cat > "$T/shim/pnpm" << 'SH'
#!/usr/bin/env bash
for l in node_modules/*; do [ -L "$l" ] && ln -sfn "$PWD/gone-$(basename "$l")" "$l"; done
exit 3
SH
chmod +x "$T/shim/pnpm"
# git shim: with GIT_DUP=1 the "ls-remote ... HEAD" answer is printed twice (two default-branch lines).
REALGIT=$(command -v git)
mkdir -p "$T/gitshim"
cat > "$T/gitshim/git" << SH
#!/usr/bin/env bash
if [ "\${GIT_DUP:-}" = 1 ] && [ "\${1:-}" = ls-remote ] && [ "\${*: -1}" = HEAD ]; then
  out=\$("$REALGIT" "\$@") || exit \$?
  printf '%s\n%s\n' "\$out" "\$out"
  exit 0
fi
exec "$REALGIT" "\$@"
SH
chmod +x "$T/gitshim/git"
# Real venv with a stub pytest: runs each .py argument; an exception or non-zero exit is exit 1.
python3 -m venv --without-pip "$T/venv" > /dev/null 2>&1 || { echo "seeded-red-on-base.test.sh: python3 -m venv failed" >&2; exit 2; }
python3 -m venv --without-pip "$T/venv-nopytest" > /dev/null 2>&1 || exit 2
sp=$("$T/venv/bin/python" -c 'import sysconfig; print(sysconfig.get_paths()["purelib"])')
mkdir -p "$sp/pytest"
: > "$sp/pytest/__init__.py"
cat > "$sp/pytest/__main__.py" << 'PY'
import os, runpy, sys
if "--version" in sys.argv:
    print("pytest stub"); sys.exit(0)
if os.environ.get("STUB_DIE") == "1":
    sys.exit(7)
if os.environ.get("STUB_NOOUT") == "1":
    sys.exit(1)
fs = [a for a in sys.argv[1:] if a.endswith(".py")]
if not fs:
    sys.exit(5)
rc = 0
for f in fs:
    try:
        runpy.run_path(f)
    except BaseException:
        rc = 1
if rc:
    print("1 failed in 0.01s")
sys.exit(rc)
PY

# ORIGIN: bare remote with main. fresh <stack>: clone into W with the gate, lib.sh and a base commit; sets W, TM.
fresh() {
  local stack=$1 id=$((++N))
  rm -rf "$T/origin.git"
  git init -q --bare -b main "$T/origin.git"
  W="$T/w$id"
  git clone -q "$T/origin.git" "$W" 2> /dev/null
  mkdir -p "$W/scripts" "$W/src" "$W/changelog.d"
  cp "$GATE" "$LIB" "$W/scripts/"
  printf 'bug\n' > "$W/src/value.txt"
  printf 'node_modules\n' > "$W/.gitignore"
  if [ "$stack" = ts ]; then
    mkdir -p "$W/node_modules/.bin" "$W/node_modules/.pnpm/typescript@1/node_modules/typescript" "$W/test"
    ln -s .pnpm/typescript@1/node_modules/typescript "$W/node_modules/typescript"
    cp "$T/vitest.stub" "$W/node_modules/.bin/vitest"
    mkdir -p "$W/node_modules/.vite-temp" "$W/node_modules/.tmp"; : > "$W/node_modules/.vite-temp/x"; : > "$W/node_modules/.tmp/x"
    printf "const fs = require('fs');\nif (fs.readFileSync('src/value.txt', 'utf8').trim() !== 'bug') process.exit(1);\n" > "$W/test/old.test.ts"
  else
    mkdir -p "$W/tests"
    printf "assert open('src/value.txt').read().strip() == 'bug'\n" > "$W/tests/test_old.py"
  fi
  git -C "$W" add -A
  git -C "$W" commit -q -m base
  git -C "$W" push -q origin HEAD:main 2> /dev/null
  git -C "$W" remote set-head origin -a > /dev/null 2>&1
  git -C "$W" checkout -q -b fix
  TM="$T/tmp$id"
  mkdir -p "$TM"
}
# Test file contents: red = fails at base (wants fixed); green = passes at base and after.
tf() { # tf <stack> <red|green> <path>
  mkdir -p "$W/$(dirname "$3")"
  if [ "$1" = ts ]; then
    if [ "$2" = red ]; then printf "const fs = require('fs');\nif (fs.readFileSync('src/value.txt', 'utf8').trim() !== 'fixed') process.exit(1);\n" > "$W/$3"
    else printf "const fs = require('fs');\nfs.readFileSync('src/value.txt', 'utf8');\n" > "$W/$3"; fi
  else
    if [ "$2" = red ]; then printf "assert open('src/value.txt').read().strip() == 'fixed'\n" > "$W/$3"
    else printf "open('src/value.txt').read()\n" > "$W/$3"; fi
  fi
}
fixsrc() { printf 'fixed\n' > "$W/src/value.txt"; }
frag() { printf -- '- Fixed the bug.\n' > "$W/changelog.d/$1"; }
commit() { git -C "$W" add -A; git -C "$W" commit -q -m "$1"; }
# run <stack> [env...]: sets OUT and EC.
run() {
  local stack=$1
  shift
  OUT=$(cd "$W" && env TMPDIR="$TM" PATH="$T/shim:$REALPATH" VIRTUAL_ENV="$T/venv" "$@" "$BASH_BIN" scripts/check-red-on-base.sh "$stack" 2>&1)
  EC=$?
}
clean() { # clean <label>: P9, the temp worktree is gone and no temp folder is left
  local wl left
  wl=$(git -C "$W" worktree list | wc -l | tr -d ' ')
  left=$(find "$TM" -mindepth 1 -maxdepth 1 | wc -l | tr -d ' ')
  check "1 0" "$wl $left" "P9 ($1): worktree removed and temp folder gone"
}

N=0
for S in ts py; do
  if [ "$S" = ts ]; then TP=test/new.test.ts; OLD=test/old.test.ts; else TP=tests/test_new.py; OLD=tests/test_old.py; fi

  fresh $S; fixsrc; commit src
  run $S; check 0 "$EC" "P1 ($S): no fragment exits 0 ($OUT)"; has "nothing to check" "$OUT" "P1 ($S): its own line"
  fresh $S; fixsrc; frag cleanup.changed.md; tf $S red $TP; commit x
  run $S; check 0 "$EC" "P1b ($S): a changed fragment is not a fix ($OUT)"; has "nothing to check" "$OUT" "P1b ($S): its own line"

  fresh $S; fixsrc; frag bug.fixed.md; commit nofix
  run $S; check 1 "$EC" "P2 ($S): fixed fragment and no test change exits 1"; has "a fix needs a test that fails without it" "$OUT" "P2 ($S): message"
  fresh $S; fixsrc; frag bug.fixed.md; printf 'x\n' > "$W/README.md"; commit docs
  run $S; check 1 "$EC" "P2b ($S): a non-test file change is not a test"

  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix
  run $S; check 0 "$EC" "P3 ($S): new test red at base exits 0 ($OUT)"; clean "$S P3"
  has "ok" "$OUT" "P3 ($S): ok line"

  fresh $S; fixsrc; frag bug.fixed.md; tf $S green $TP; commit fix
  run $S; check 1 "$EC" "P4 ($S): new test green at base exits 1 ($OUT)"; has "$TP" "$OUT" "P4 ($S): names the file"; clean "$S P4"

  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $OLD; commit fix
  run $S; check 0 "$EC" "P5 ($S): changed existing test red at base exits 0 ($OUT)"

  fresh $S; fixsrc; frag bug.fixed.md; commit fix
  git -C "$W" remote set-url origin "$T/does-not-exist.git"; tf $S red $TP; commit t
  run $S; check 2 "$EC" "P6 ($S): origin that cannot be read exits 2 ($OUT)"
  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix
  OUT=$(cd "$W" && env TMPDIR="$TM" PATH="$T/shim:$REALPATH" VIRTUAL_ENV="$T/venv" "$BASH_BIN" scripts/check-red-on-base.sh $S nosuchbranch 2>&1); EC=$?
  check 2 "$EC" "P6b ($S): a CI base branch that does not exist exits 2 ($OUT)"

  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix
  if [ "$S" = ts ]; then
    rm -f "$W/node_modules/.bin/vitest"; run ts
    check 2 "$EC" "P7 (ts): no vitest binary exits 2 ($OUT)"
    rm -rf "$W/node_modules"; run ts; check 2 "$EC" "P7b (ts): no node_modules exits 2 ($OUT)"
  else
    OUT=$(cd "$W" && env TMPDIR="$TM" VIRTUAL_ENV="$T/venv-nopytest" "$BASH_BIN" scripts/check-red-on-base.sh py 2>&1); EC=$?
    check 2 "$EC" "P7 (py): no pytest exits 2 ($OUT)"
  fi
  has "check-red-on-base" "$OUT" "P7 ($S): message names the gate"
  if [ "$S" = ts ]; then mkdir -p "$W/node_modules/.bin"; cp "$T/vitest.stub" "$W/node_modules/.bin/vitest"; fi
  run $S SHIM_DIE=1 STUB_DIE=1; check 2 "$EC" "P10 ($S): a runner that dies exits 2 ($OUT)"; has "ended with exit 7" "$OUT" "P10 ($S): the exit-code path ran"; clean "$S P10"
  run $S STUB_NOOUT=1; check 2 "$EC" "M2 ($S): a runner that exits 1 with no result exits 2 ($OUT)"; has "printed no test result" "$OUT" "M2 ($S): the marker path ran"; clean "$S M2"

  # M3: no fixed fragment, origin unreachable or without HEAD: no network needed, exit 0.
  fresh $S; fixsrc; commit src; git -C "$W" remote set-url origin "$T/does-not-exist.git"
  run $S; check 0 "$EC" "M3 ($S): no fragment and unreachable origin exits 0 ($OUT)"; has "nothing to check" "$OUT" "M3 ($S): its own line"
  fresh $S; fixsrc; commit src; git -C "$W" update-ref -d refs/remotes/origin/HEAD; git -C "$W" update-ref -d refs/remotes/origin/main; git -C "$W" remote set-url origin "$T/does-not-exist.git"
  run $S; check 0 "$EC" "M3b ($S): no fragment, no local remote ref, unreachable origin exits 0 ($OUT)"
  # A remote that lists refs/remotes/origin/HEAD too answers ls-remote HEAD with two lines; the HEAD line is still found.
  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix; git -C "$W" push -q origin "$(git -C "$W" rev-parse HEAD):refs/remotes/origin/HEAD" 2> /dev/null
  run $S; check 0 "$EC" "M3c ($S): a remote with a refs/remotes/origin/HEAD ref still resolves ($OUT)"
  # M3d: two real default-branch lines (git shim) cannot name one base: exit 2 with the message.
  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix
  run $S GIT_DUP=1 PATH="$T/gitshim:$T/shim:$REALPATH"; check 2 "$EC" "M3d ($S): two default-branch lines exit 2 ($OUT)"; has "more than one default-branch line" "$OUT" "M3d ($S): message"

  # Trigger negatives: each is not a fix, so exit 0 and nothing runs.
  fresh $S; fixsrc; printf '\n  \n' > "$W/changelog.d/bug.fixed.md"; tf $S green $TP; commit x
  run $S; check 0 "$EC" "N1 ($S): a blank-body fragment is no trigger ($OUT)"
  fresh $S; fixsrc; frag Bug.fixed.md; tf $S green $TP; commit x
  run $S; check 0 "$EC" "N2 ($S): an uppercase fragment name is no trigger ($OUT)"
  fresh $S; fixsrc; mkdir -p "$W/changelog.d/sub"; frag sub/bug.fixed.md; tf $S green $TP; commit x
  run $S; check 0 "$EC" "N3 ($S): a nested fragment is no trigger ($OUT)"
  fresh $S; fixsrc; frag bug.fixed.md; commit pre; git -C "$W" push -q origin HEAD:main 2> /dev/null; git -C "$W" fetch -q origin; printf -- '- More.\n' >> "$W/changelog.d/bug.fixed.md"; tf $S green $TP; commit x
  run $S; check 0 "$EC" "N4 ($S): a modified, not added, fragment is no trigger ($OUT)"
  fresh $S; fixsrc; ln -s /dev/null "$W/changelog.d/bug.fixed.md"; tf $S green $TP; commit x
  run $S; check 0 "$EC" "N5 ($S): a symlinked fragment is no trigger ($OUT)"
  fresh $S; fixsrc; frag bug.fixed.md; mkdir -p "$W/$(dirname "$TP")"; ln -s /dev/null "$W/$TP"; commit x
  run $S; check 1 "$EC" "N6 ($S): a symlinked test file is no test file, so a fix without a test exits 1 ($OUT)"

  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; tf $S green "${TP%.*}2.${TP##*.}"; commit fix
  run $S; check 0 "$EC" "P8 ($S): one red and one green file exits 0 ($OUT)"

  if [ "$S" = ts ]; then
    # N1: the gate never writes to the project's node_modules (link targets, entries, files), after a pass and after a refusal.
    nm_snap() { (cd "$W/node_modules" && find . -print | LC_ALL=C sort | while IFS= read -r p; do if [ -L "$p" ]; then printf '%s -> %s\n' "$p" "$(readlink "$p")"; else printf '%s\n' "$p"; fi; done); }
    fresh ts; fixsrc; frag bug.fixed.md; tf ts red "$TP"; commit fix
    before=$(nm_snap); run ts; after=$(nm_snap)
    check 0 "$EC" "N1a (ts): a passing run exits 0 ($OUT)"
    check "$before" "$after" "N1a (ts): a passing run leaves node_modules unchanged"
    if [ -e "$W/node_modules/typescript/." ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: N1a (ts): node_modules/typescript does not resolve"; fi
    # N1d: the vitest stub writes into node_modules/.vite-temp and node_modules/.tmp (seeded with x in the project); the project snapshot stays unchanged, so those dot dirs are not linked.
    fresh ts; fixsrc; frag bug.fixed.md; tf ts red "$TP"; commit fix
    before=$(nm_snap); run ts; after=$(nm_snap)
    check 0 "$EC" "N1d (ts): a run that writes .vite-temp and .tmp exits 0 ($OUT)"
    check "$before" "$after" "N1d (ts): .vite-temp and .tmp of the project are unchanged"
    # N1c: a test that spawns a project bin by name (as pnpm exec allowed) passes at the base when the base has the fix, so the gate refuses (exit 1). Without node_modules/.bin on PATH the spawn fails and the gate would count it red (exit 0).
    NODE_ERR_LOG="$T/node-stderr.log"; export NODE_ERR_LOG; : > "$NODE_ERR_LOG"
    fresh ts; fixsrc; frag bug.fixed.md; printf '#!/bin/sh\nexit 0\n' > "$W/node_modules/.bin/mybin"; chmod +x "$W/node_modules/.bin/mybin"
    mkdir -p "$W/test"; printf "const r = require('child_process').spawnSync('mybin');\nif (r.status !== 0) process.exit(1);\n" > "$W/$TP"; commit fix
    run ts; check 1 "$EC" "N1c (ts): a test that spawns a node_modules/.bin tool finds it on PATH ($OUT)"
    case "$(cat "$NODE_ERR_LOG" 2> /dev/null)" in *"require is not defined"*) FAIL=$((FAIL + 1)); echo "FAIL: N1c (ts): the probe test failed on require ($(cat "$NODE_ERR_LOG"))" ;; *) PASS=$((PASS + 1)) ;; esac
    fresh ts; fixsrc; frag bug.fixed.md; tf ts green "$TP"; commit fix
    before=$(nm_snap); run ts; after=$(nm_snap)
    check 1 "$EC" "N1b (ts): a refused run exits 1 ($OUT)"
    check "$before" "$after" "N1b (ts): a refused run leaves node_modules unchanged"
    if [ -e "$W/node_modules/typescript/." ]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: N1b (ts): node_modules/typescript does not resolve"; fi
  fi

  # B1-B3: the local pre-check takes its base from resolve_base. Origin is unreachable, so only a base that already holds the fragment ends the run offline.
  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix; git -C "$W" push -q origin HEAD:develop 2> /dev/null
  git -C "$W" config templatecentral.base origin/develop; git -C "$W" remote set-url origin "$T/does-not-exist.git"
  run $S; check 0 "$EC" "B1 ($S): base origin/develop via the key, fragment already there, exits 0 offline ($OUT)"; has "nothing to check" "$OUT" "B1 ($S): its own line"
  git -C "$W" config templatecentral.base origin/nosuchbranch
  run $S; check 2 "$EC" "B2 ($S): a key that names no usable base exits 2 ($OUT)"; has "names no usable base" "$OUT" "B2 ($S): message"
  fresh $S; fixsrc; frag bug.fixed.md; tf $S red $TP; commit fix; git -C "$W" push -q origin HEAD:master 2> /dev/null
  git -C "$W" update-ref -d refs/remotes/origin/HEAD; git -C "$W" update-ref -d refs/remotes/origin/main; git -C "$W" remote set-url origin "$T/does-not-exist.git"
  run $S; check 0 "$EC" "B3 ($S): only origin/master present, fragment already there, exits 0 offline ($OUT)"; has "nothing to check" "$OUT" "B3 ($S): its own line"
done

# An edited, older lib.sh has no base_key: a configured base key stops the gate, and with no key nothing changes.
for key in protostar templatecentral; do
  fresh py; echo 'unset -f base_key' >> "$W/scripts/lib.sh"; commit oldlib; git -C "$W" push -q origin HEAD:main 2> /dev/null
  run py; check 0 "$EC" "old lib.sh with no key passes as before ($OUT)"; has "nothing to check" "$OUT" "old lib.sh with no key: its own line"
  git -C "$W" config "$key.base" origin/main
  run py; check 2 "$EC" "old lib.sh with $key.base set stops ($OUT)"; has "has no base_key" "$OUT" "old lib.sh with $key.base: the message names the cause"
done

# F1: a py file that only looks like a test name (latest_x.py, a fixtures folder) is no test file, so a fix with only those exits 1.
fresh py; fixsrc; frag bug.fixed.md; tf py red tests/latest_data.py; tf py red tests/fixtures/test_fix.py; commit fix
run py; check 1 "$EC" "F1 (py): lookalike names and a fixtures folder are no test files ($OUT)"; has "a fix needs a test that fails without it" "$OUT" "F1 (py): message"

# A first push (origin lists no branch) has no base: exit 0 with a note.
fresh ts; rm -rf "$T/origin.git"; git init -q --bare "$T/origin.git"; fixsrc; frag bug.fixed.md; commit fix
run ts; check 0 "$EC" "first push: an empty origin exits 0 ($OUT)"; has "first push" "$OUT" "first push: its own line"

# ---- ci-gates.sh redonbase, py: the lazy dev environment. python and uv are shims, so it runs offline.
CIG="$SH/template/.claude/ci-gates.sh"
mkdir -p "$T/pyshim"
cat > "$T/pyshim/python" << 'SH'
#!/usr/bin/env bash
# "-m pytest --version": exit PY_HAS_PYTEST (default 1, pytest missing). "-I -m venv --without-pip DIR": makes DIR/bin/python.
case "$*" in
  *"-m pytest --version"*) exit "${PY_HAS_PYTEST:-1}" ;;
  *"-m venv"*) d=${!#}; mkdir -p "$d/bin" && : > "$d/bin/python"; exit $? ;;
esac
exit 9
SH
cat > "$T/pyshim/uv" << 'SH'
#!/usr/bin/env bash
# Logs each call; UV_FAIL=req or dev makes that install fail.
printf '%s\n' "$*" >> "$UV_LOG"
case "$*" in
  *requirements-dev.txt*) [ "${UV_FAIL:-}" != dev ] || exit 1 ;;
  *requirements.txt*) [ "${UV_FAIL:-}" != req ] || exit 1 ;;
esac
exit 0
SH
chmod +x "$T/pyshim/python" "$T/pyshim/uv"
rob_ci() { # rob_ci [env...]: py project with a fixed fragment added; sets OUT, EC, UVL (uv log), SEEN (what the gate script saw)
  fresh py; fixsrc; frag bug.fixed.md
  mkdir -p "$W/.claude"
  cp "$CIG" "$W/.claude/ci-gates.sh"
  printf 'redonbase|scripts/check-red-on-base.sh|ci-gates.sh redonbase\n' > "$W/.claude/gates.txt"
  printf '[project]\nname = "x"\n' > "$W/pyproject.toml"
  printf 'a==1 --hash=sha256:00\n' > "$W/requirements.txt"
  printf 'pytest==1\n' > "$W/requirements-dev.txt"
  # shellcheck disable=SC2016 # the stub script expands these when it runs, not here
  printf '#!/usr/bin/env bash\necho "ve=${VIRTUAL_ENV:-}" > "$SEEN_FILE"\nexit 0\n' > "$W/scripts/check-red-on-base.sh"
  commit fix
  UVL="$T/uv$N.log"; SEEN="$T/seen$N"; : > "$UVL"
  OUT=$(cd "$W" && env -u RUNNER_TEMP -u AGENT_TEMPDIRECTORY TMPDIR="$TM" PATH="$T/pyshim:$REALPATH" UV_LOG="$UVL" SEEN_FILE="$SEEN" "$@" "$BASH_BIN" .claude/ci-gates.sh redonbase main 2>&1)
  EC=$?
}
left_envs() { find "$TM" -maxdepth 1 -name 'rob-venv.*' | wc -l | tr -d ' '; }
nuv() { wc -l < "$UVL" | tr -d ' '; }
rob_ci
check 0 "$EC" "V1: pytest missing, installs run, gate script runs ($OUT)"
check 2 "$(nuv)" "V1: two uv installs"
has "requirements.txt" "$(sed -n 1p "$UVL")" "V1: requirements.txt first"
has "--require-hashes" "$(sed -n 1p "$UVL")" "V1: hashes required"
has "requirements-dev.txt" "$(sed -n 2p "$UVL")" "V1: requirements-dev.txt second"
has "rob-venv." "$(cat "$SEEN" 2> /dev/null)" "V1: gate script saw the temp environment"
check 0 "$(left_envs)" "V1: temp environment removed"
rob_ci UV_FAIL=dev
check 1 "$EC" "V2: failed dev install exits 1 ($OUT)"; has "requirements-dev.txt" "$OUT" "V2: message names the file"
check 2 "$(nuv)" "V2: both installs were tried"
check 0 "$([ -e "$SEEN" ] && echo 1 || echo 0)" "V2: gate script did not run"; check 0 "$(left_envs)" "V2: temp environment removed"
rob_ci UV_FAIL=req
check 1 "$EC" "V3: failed requirements install exits 1 ($OUT)"; check 1 "$(nuv)" "V3: dev install not tried"; check 0 "$(left_envs)" "V3: temp environment removed"
rob_ci PY_HAS_PYTEST=0
check 0 "$EC" "V4: pytest present, no install ($OUT)"; check 0 "$(nuv)" "V4: uv not called"

[ "$FAIL" -eq 0 ] && echo "seeded-red-on-base: all $PASS checks passed" && exit 0
echo "seeded-red-on-base: $FAIL failed, $PASS passed"
exit 1
