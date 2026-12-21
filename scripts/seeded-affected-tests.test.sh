#!/usr/bin/env bash
# scripts/seeded-affected-tests.test.sh — the seeded pre-push test run (check-affected-tests.sh). Fixtures are throwaway git repositories with a bare origin; pnpm and python are stubs on a private PATH that log what they were asked to run, so no test framework is installed and nothing touches the network.
# Every case asserts which command ran: a related run (test:ci --changed, or pytest on the changed test files) or the full suite. The clean control proves the related run is chosen when it should be; every probe proves a gate-weakening change still gets the full suite.
# Usage: bash scripts/seeded-affected-tests.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
GATE="${SEEDED_AFFECTED_TESTS_GATE:-$SH/template/scripts/check-affected-tests.sh}"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-affected-tests.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-affected-tests.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}
lacks() { # lacks <needle> <haystack> <description>
  if [[ "$2" != *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] found in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-at.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

SYS="$T/sys"
mkdir -p "$SYS" "$T/stubs"
for tool in git bash sh sed awk grep egrep head tail tr wc cat rm mkdir date dirname basename mktemp cut sort ls touch env readlink find mv ln tee sleep; do
  p=$(command -v "$tool" 2>/dev/null) || continue
  case "$p" in /*) ln -sf "$p" "$SYS/$tool" ;; esac
done

# The stubs log every call. A run with --changed (ts) or with test files (py) is the related run; FAKE_RELATED_RC sets its exit code. Any other run is the full suite; FAKE_FULL_RC sets its exit code.
cat > "$T/stubs/pnpm" <<'STUB'
#!/usr/bin/env bash
echo "pnpm $*" >> "$FAKE_LOG"
case "$*" in
  *--changed*)
    [ "${FAKE_RELATED_RC:-0}" -eq 0 ] || echo "FAIL src/lib/a.test.ts > breaks"
    exit "${FAKE_RELATED_RC:-0}"
    ;;
  *) exit "${FAKE_FULL_RC:-0}" ;;
esac
STUB
cat > "$T/stubs/python" <<'STUB'
#!/usr/bin/env bash
echo "python $*" >> "$FAKE_LOG"
case "$*" in
  *"import xdist"*) exit "${FAKE_XDIST_RC:-1}" ;;
  *"-n auto"*) exit "${FAKE_PAR_RC:-0}" ;;
  *"pytest test/ "*) exit "${FAKE_FULL_RC:-0}" ;;
  *)
    [ "${FAKE_RELATED_RC:-0}" -eq 0 ] || echo "FAILED test/test_a.py::test_a"
    exit "${FAKE_RELATED_RC:-0}"
    ;;
esac
STUB
# A git wrapper logs the two calls that reach the remote: their arguments, the prompt and ssh settings, and whether they were handed any stdin. The test feeds a line on stdin, so a call without </dev/null shows up as stdin-read. The fixture origin URL is a made-up https URL, so the wrapper (inside the test only, never in the script) swaps the word origin for the bare repository path in those two calls. FAKE_LS_EXTRA=1 adds a second line to the ls-remote answer.
cat > "$T/stubs/git" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  ls-remote | fetch)
    case " $* " in
      *" --get-url "*) exec "$REAL_GIT" "$@" ;;
    esac
    line="git $* prompt=${GIT_TERMINAL_PROMPT-unset} ssh=${GIT_SSH_COMMAND-unset}"
    if IFS= read -r -t 1 _l; then line="$line stdin-read"; fi
    echo "$line" >> "$FAKE_LOG"
    args=()
    for a in "$@"; do
      if [ "$a" = origin ]; then a=$BARE; fi
      args+=("$a")
    done
    "$REAL_GIT" "${args[@]}"
    rc=$?
    if [ "${1:-}" = ls-remote ] && [ -n "${FAKE_LS_EXTRA:-}" ]; then
      echo "0000000000000000000000000000000000000001	refs/heads/HEAD"
    fi
    exit $rc
    ;;
esac
exec "$REAL_GIT" "$@"
STUB
chmod +x "$T/stubs/pnpm" "$T/stubs/python" "$T/stubs/git"

# repo <name> <ts|py> [setup|tests]: a fixture on branch feature, cut from main; the bare repository whose default branch is main is origin's real store, reached through the git wrapper, while origin's URL is a made-up https URL. A ts fixture has no setup file in its test config unless the third argument is "setup"; a py fixture keeps its tests in tests/ instead of test/ when it is "tests", and in src/tests/ when it is "srctests". Sets D.
repo() {
  local name=$1 stack=$2 cfg=${3:-plain}
  D="$T/$name"
  rm -rf "$D" "$D.git"
  git init -q --bare -b main "$D.git"
  git init -q -b main "$D"
  (
    cd "$D" || exit 1
    mkdir -p scripts
    cp "$GATE" scripts/check-affected-tests.sh
    if [ "$stack" = ts ]; then
      mkdir -p src/lib src/test test
      echo "export const a = 1;" > src/lib/a.ts
      echo "import { a } from './a'; a;" > src/lib/a.test.ts
      echo "export const b = 1;" > src/lib/b.ts
      echo "// setup" > src/test/setup.ts
      if [ "$cfg" = setup ]; then
        printf '%s\n' "export default { test: { setupFiles: [" "  './src/test/a.ts'," "  './src/test/b.ts'," "  './src/test/c.ts'," "  './src/test/d.ts'," "  './src/init/boot.ts'," "] } };" > vite.config.ts
      else
        echo "export default { test: { globals: true } };" > vite.config.ts
      fi
      echo '{}' > package.json
      echo "lock" > pnpm-lock.yaml
      echo "doc" > README.md
      mkdir -p src/init
      echo "// boot" > src/init/boot.ts
    else
      mkdir -p src/pkg test
      cp "$SH/template-py/scripts/py-test-dirs.sh" scripts/py-test-dirs.sh
      echo "A = 1" > src/pkg/a.py
      echo "def test_a(): pass" > test/test_a.py
      echo "def test_b(): pass" > test/test_b.py
      echo "def test_c(): pass" > test/test_c.py
      echo "import test_b" > test/test_user.py
      echo "# fixtures" > test/conftest.py
      echo "[tool.coverage.report]" > pyproject.toml
      if [ "$cfg" = tests ]; then mv test tests; fi
      if [ "$cfg" = srctests ]; then mv test src/tests; fi
    fi
    git add -A
    git commit -q -m init
    git remote add origin "$D.git"
    git push -q origin main
    git remote set-url origin "https://example.test/$name.git"
    git checkout -q -b feature
  )
}

# run <ts|py> [VAR=value ...]: sets OUT, EC and LOG from running the script in the fixture D.
run() {
  local stack=$1
  shift
  LOGF="$T/log.$$"
  : > "$LOGF"
  OUT=$(cd "$D" && printf 'pushed\n' | env -i HOME="$T" TMPDIR="$T" PATH="$T/stubs:$SYS" REAL_GIT="$SYS/git" BARE="$D.git" FAKE_LOG="$LOGF" "$@" bash scripts/check-affected-tests.sh "$stack" ${XARG+"$XARG"} 2>&1)
  EC=$?
  LOG=$(cat "$LOGF")
}
commit() { (cd "$D" && git add -A && git commit -q -m change); }
# ran_full: 1 when the bare full-suite command was logged; ran_related: 1 when a --changed run was.
ran_full() { if grep -qx 'pnpm run test:ci' <<< "$LOG"; then echo 1; else echo 0; fi; }
ran_related() { if grep -q -e '--changed' <<< "$LOG"; then echo 1; else echo 0; fi; }

# Clean controls: a source file and a test file changed -> the related run, not the full one.
repo ctl ts
(cd "$D" && echo "// c" >> src/lib/a.ts && echo "// c" >> src/lib/a.test.ts) && commit
run ts
check 0 "$EC" "ts control: exit code"
has "pnpm run test:ci --changed " "$LOG" "ts control: related run uses test:ci --changed"
sha=$(cd "$D" && git rev-parse main)
has "--changed $sha" "$LOG" "ts control: the merge-base commit is the base"
check 1 "$(printf '%s\n' "$LOG" | grep -c 'pnpm')" "ts control: exactly one test command ran"
has "running the related tests" "$OUT" "ts control: says so"

repo ctl-test ts
(cd "$D" && echo "// c" >> src/lib/a.test.ts) && commit
run ts
check 1 "$(ran_related)" "ts: a test-only change gets the related run"

repo ctl-dirty ts
(cd "$D" && echo "// c" >> src/lib/b.ts)
run ts
check 1 "$(ran_related)" "ts: an uncommitted source change gets the related run"

# Probes: each of these must run the full suite, with its reason on the output.
probe_ts() { # probe_ts <name> <message needle> <shell snippet run in the fixture>
  repo "p-$1" ts
  (cd "$D" && eval "$3") > /dev/null 2>&1
  commit
  run ts
  check 1 "$(ran_full)" "ts probe $1: the full suite runs"
  check 0 "$(ran_related)" "ts probe $1: no related run"
  has "running the full suite" "$OUT" "ts probe $1: reason printed"
  [ -z "$2" ] || has "$2" "$OUT" "ts probe $1: names the file"
}
probe_ts config vite.config.ts 'echo "// c" >> vite.config.ts; echo "// c" >> src/lib/a.ts'
probe_ts thresholds vite.config.ts 'echo "export default { test: { coverage: { thresholds: { lines: 0 } } } };" > vite.config.ts; echo "// c" >> src/lib/a.ts'
probe_ts pkg package.json 'echo "{\"a\":1}" > package.json'
probe_ts lock pnpm-lock.yaml 'echo more >> pnpm-lock.yaml; echo "// c" >> src/lib/a.ts'
probe_ts setup src/test/setup.ts 'echo "// c" >> src/test/setup.ts'
probe_ts testdir src/test/utils.ts 'echo "export const u = 1;" > src/test/utils.ts'
probe_ts setupname src/lib/setupx.ts 'echo "export const s = 1;" > src/lib/setupx.ts'
probe_ts dts src/lib/types.d.ts 'echo "declare const x: number;" > src/lib/types.d.ts'
probe_ts helper test/helpers.ts 'echo "export const h = 1;" > test/helpers.ts'
probe_ts mocks src/__mocks__/m.ts 'mkdir -p src/__mocks__; echo "export const m = 1;" > src/__mocks__/m.ts'
probe_ts doc README.md 'echo more >> README.md'
probe_ts script scripts/other.sh 'echo "echo hi" > scripts/other.sh'
probe_ts css src/lib/a.css 'echo "a{}" > src/lib/a.css'
probe_ts delete src/lib/b.ts 'git rm -q src/lib/b.ts'
probe_ts rename src/lib/b.ts 'git mv src/lib/b.ts src/lib/c.ts'
probe_ts space "src/lib/x y.ts" 'echo "export const x = 1;" > "src/lib/x y.ts"'
probe_ts newline "src/lib/x" 'printf "export const x = 1;" > "src/lib/x
y.ts"'
probe_ts symlink src/lib/ln.ts 'ln -s b.ts src/lib/ln.ts'
probe_ts untracked scripts/untracked.sh 'echo "echo hi" > scripts/untracked.sh; git reset -q'
probe_ts script-itself scripts/check-affected-tests.sh 'echo "# weakened" >> scripts/check-affected-tests.sh'

# A test config that names setupFiles: any non-test source change runs the full suite, however many entries the list has and whatever the setup file imports.
probe_setup() { # probe_setup <name> <shell snippet>
  repo "ps-$1" ts setup
  (cd "$D" && eval "$2") > /dev/null 2>&1
  commit
  run ts
  check 1 "$(ran_full)" "ts setup probe $1: the full suite runs"
  check 0 "$(ran_related)" "ts setup probe $1: no related run"
}
probe_setup boot 'echo "// c" >> src/init/boot.ts'
probe_setup fifth 'echo "// c" >> src/lib/b.ts'
probe_setup imported 'mkdir -p src/mocks; echo "export const m = 1;" > src/mocks/data.ts'
repo ps-ctl ts setup
(cd "$D" && echo "// c" >> src/lib/a.test.ts) && commit
run ts
check 1 "$(ran_related)" "ts setup control: a test-only change still gets the related run"
repo ps-jest ts
(cd "$D" && rm vite.config.ts && echo "module.exports = { setupFilesAfterEnv: ['./x.ts'] };" > jest.config.js && git add -A && git commit -q -m jest && echo "// c" >> src/lib/b.ts) && commit
run ts
check 1 "$(ran_full)" "ts jest setupFilesAfterEnv: a source change runs the full suite"
repo ps-plain ts
(cd "$D" && echo "// c" >> src/lib/b.ts) && commit
run ts
check 1 "$(ran_related)" "ts plain config: a source change gets the related run"

# An untracked source file still gets the related run; an untracked config file does not (above).
repo untracked-src ts
(cd "$D" && echo "export const n = 1;" > src/lib/n.ts)
run ts
check 1 "$(ran_related)" "ts: an untracked source file gets the related run"

# The two calls that reach the remote: no stdin, no prompt, -- before the remote name. A fetch only happens when the remote commit is not local.
repo net-ctl ts
(cd "$D" && echo "// c" >> src/lib/a.ts) && commit
run ts
has "git ls-remote -- origin HEAD" "$LOG" "net: ls-remote puts -- before the remote name"
has "prompt=0" "$(printf '%s\n' "$LOG" | grep 'ls-remote')" "net: ls-remote never prompts"
has "BatchMode=yes" "$(printf '%s\n' "$LOG" | grep 'ls-remote')" "net: ls-remote runs ssh in batch mode"
lacks "stdin-read" "$LOG" "net: ls-remote reads no stdin"
lacks "git fetch" "$LOG" "net: no fetch when the remote commit is local"
repo net-fetch ts
(
  cd "$D" && echo "// c" >> src/lib/a.ts && git add -A && git commit -q -m change
  git clone -q "$D.git" "$D.other" && cd "$D.other" && git checkout -q main && echo x > other.txt && git add -A && git commit -q -m other && git push -q origin main
)
rsha=$(git -C "$D.git" rev-parse main)
run ts
has "git fetch -q --no-tags -- origin $rsha" "$LOG" "net: fetch puts -- before the remote name and asks for the remote commit"
has "prompt=0" "$(printf '%s\n' "$LOG" | grep 'git fetch')" "net: fetch never prompts"
lacks "stdin-read" "$LOG" "net: neither call reads stdin"
check 1 "$(ran_related)" "net: a fetched remote commit still gives the related run"
rm -rf "$D.other"

# A push to a remote other than origin, or a remote that is not named origin, runs the full suite.
repo rem-ctl ts
(cd "$D" && echo "// c" >> src/lib/a.ts) && commit
XARG=origin run ts
check 1 "$(ran_related)" "remote: a push to origin gets the related run"
for other in upstream fork '{1}' ''; do
  XARG=$other run ts
  check 1 "$(ran_full)" "remote: a push to [$other] runs the full suite"
  check 0 "$(ran_related)" "remote: no related run for a push to [$other]"
  has "the base is read from origin only" "$OUT" "remote: reason printed for [$other]"
done
unset XARG
repo rem-renamed ts
(cd "$D" && git remote rename origin up > /dev/null 2>&1; echo "// c" >> src/lib/a.ts) && commit
run ts
check 1 "$(ran_full)" "remote: a remote not named origin runs the full suite"
check 0 "$(ran_related)" "remote: no related run when origin does not exist"

# The base comes from the remote itself. A weakening commit followed by a source commit must not narrow the run, whatever the local branch settings say.
repo forge-ctl ts
(cd "$D" && echo "// c" >> src/lib/a.ts) && commit
run ts
check 1 "$(ran_related)" "ts base control: an honest source change gets the related run"
repo forge-up ts
(cd "$D" && echo "// weakened" >> vite.config.ts) && commit
(cd "$D" && git branch fake HEAD && git branch -q -u fake && echo "// c" >> src/lib/a.ts) && commit
run ts
check 1 "$(ran_full)" "ts base: a local branch as upstream cannot hide a config change"
check 0 "$(ran_related)" "ts base: no related run with a forged upstream"
repo forge-ref ts
(cd "$D" && echo "// weakened" >> vite.config.ts) && commit
(cd "$D" && git update-ref refs/remotes/origin/main HEAD && git branch -q -u origin/main 2> /dev/null; echo "// c" >> src/lib/a.ts) && commit
run ts
check 1 "$(ran_full)" "ts base: a forged remote-tracking ref cannot hide a config change"
check 0 "$(ran_related)" "ts base: no related run with a forged remote-tracking ref"
repo forge-head ts
(cd "$D" && echo "// weakened" >> vite.config.ts) && commit
(cd "$D" && git update-ref refs/remotes/origin/HEAD HEAD 2> /dev/null; git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main 2> /dev/null; git update-ref refs/remotes/origin/main HEAD; echo "// c" >> src/lib/a.ts) && commit
run ts
check 1 "$(ran_full)" "ts base: a forged origin/HEAD cannot hide a config change"

# The origin URL is local git config, so it is part of the base. The related run needs one plain https, ssh or user@host:path URL that no other setting redirects. urlcase <label> <git config args...> sets that config on a fixture with a source change and expects the full suite.
urlcase() {
  local label=$1
  shift
  repo "url-$label" ts
  (cd "$D" && echo "// c" >> src/lib/a.ts) && commit
  git -C "$D" "$@"
  run ts
  check 1 "$(ran_full)" "url [$label]: the full suite runs"
  check 0 "$(ran_related)" "url [$label]: no related run"
  has "running the full suite" "$OUT" "url [$label]: reason printed"
}
okcase() { # okcase <label> <origin url>: a plain network URL keeps the related run
  repo "urlok-$1" ts
  (cd "$D" && echo "// c" >> src/lib/a.ts && git remote set-url origin "$2") && commit
  run ts
  check 1 "$(ran_related)" "url control [$1]: the related run is chosen"
}
okcase https "https://example.test/o/r.git"
okcase https-user "https://user@example.test:8443/o/r.git"
okcase ssh-url "ssh://git@example.test/o/r.git"
okcase scp "git@example.test:org/repo.git"
repo urlok-unrelated-rewrite ts
(cd "$D" && echo "// c" >> src/lib/a.ts && git config url.git@other.test:.insteadOf https://unrelated.test/) && commit
run ts
check 1 "$(ran_related)" "url control [rewrite of another host]: the related run is chosen"
urlcase pushurl config remote.origin.pushurl https://example.test/p.git
urlcase second-url config --add remote.origin.url https://example.test/second.git
urlcase insteadof config url.https://other.test/.insteadOf https://example.test/
urlcase pushinsteadof config url.https://other.test/.pushInsteadOf https://example.test/
urlcase file-url config remote.origin.url "file://$T/x.git"
has "is a local path" "$OUT" "url [file-url]: named as a local path"
urlcase local-path config remote.origin.url "$T/x.git"
has "is a local path" "$OUT" "url [local-path]: named as a local path"
urlcase relative-path config remote.origin.url "../x.git"
has "is a local path" "$OUT" "url [relative-path]: named as a local path"
urlcase insteadof-space config "url.https://x y/.insteadOf" https://example.test/
urlcase http config remote.origin.url http://example.test/x.git
has "not a plain https, ssh or user@host:path URL" "$OUT" "url [http]: other URLs keep the general reason"
urlcase git-proto config remote.origin.url git://example.test/x.git
urlcase ext config remote.origin.url "ext::sh -c true"
urlcase localhost config remote.origin.url https://localhost/x.git
urlcase loopback config remote.origin.url https://127.0.0.1/x.git
urlcase loopback-scp config remote.origin.url git@127.0.0.1:x.git
urlcase dash-host config remote.origin.url "ssh://-oProxyCommand=x/y"
urlcase space config remote.origin.url "https://example.test/a b.git"
# A probe: commit a config change, point origin at a local bare clone whose HEAD is the current HEAD, then edit a source file. The committed config change must not be hidden.
repo url-local-clone ts
(cd "$D" && echo "// weakened" >> vite.config.ts) && commit
git clone -q --bare "$D" "$D.clone.git"
git -C "$D" config remote.origin.url "$D.clone.git"
(cd "$D" && echo "// c" >> src/lib/a.ts)
run ts
check 1 "$(ran_full)" "url probe: a local bare clone as origin cannot hide a config change"
check 0 "$(ran_related)" "url probe: no related run with a local bare clone as origin"
rm -rf "$D.clone.git"

# A ssh command the user already set is kept and only made non-interactive. A remote that answers with more than one default-branch line runs the full suite.
repo ssh-env ts
(cd "$D" && echo "// c" >> src/lib/a.ts) && commit
run ts GIT_SSH_COMMAND="ssh -i /k -p 22"
has "ssh=ssh -i /k -p 22 -o BatchMode=yes" "$LOG" "ssh: GIT_SSH_COMMAND is kept and BatchMode is appended"
check 1 "$(ran_related)" "ssh: a user ssh command still gets the related run"
repo ssh-cfg ts
(cd "$D" && echo "// c" >> src/lib/a.ts && git config core.sshCommand "ssh -F /cfg") && commit
run ts
has "ssh=ssh -F /cfg -o BatchMode=yes" "$LOG" "ssh: core.sshCommand is kept and BatchMode is appended"
repo ls-many ts
(cd "$D" && echo "// c" >> src/lib/a.ts) && commit
run ts FAKE_LS_EXTRA=1
check 1 "$(ran_full)" "ls-remote: two lines run the full suite"
check 0 "$(ran_related)" "ls-remote: no related run for two lines"
has "more than one default-branch line" "$OUT" "ls-remote: reason printed"

# Python test folders come from scripts/py-test-dirs.sh, as for the lint step and CI: tests/ works like test/, and a project with no test folder fails closed.
repo pytests-ctl py tests
(cd "$D" && echo "def test_a(): assert 1" > tests/test_a.py) && commit
run py
check 1 "$(printf '%s\n' "$LOG" | grep -c 'python -m pytest tests/test_a.py --cov=src -q')" "py tests/: a changed test file gets the related run"
repo pytests-src py tests
(cd "$D" && echo "A = 2" > src/pkg/a.py) && commit
run py
has "python -m pytest tests/ --cov=src -q" "$LOG" "py tests/: a source change runs the full suite on tests/"
repo pytests-mention py tests
(cd "$D" && echo "def test_b(): assert 1" > tests/test_b.py) && commit
run py
has "python -m pytest tests/ --cov=src -q" "$LOG" "py tests/: a test file another test mentions runs the full suite"
repo pytests-both py
(cd "$D" && mkdir tests && echo "def test_x(): assert 1" > tests/test_x.py && echo "def test_y(): assert 1" > tests/test_y.py && git add -A && git commit -q -m both && git push -q origin feature 2> /dev/null; echo "def test_x(): assert 2" > tests/test_x.py) && commit
run py
has "python -m pytest tests/test_x.py tests/test_y.py --cov=src -q" "$LOG" "py test/ and tests/: a changed test file gets the related run"
repo pytests-both-full py
(cd "$D" && mkdir tests && echo "def test_x(): assert 1" > tests/test_x.py && echo "A = 2" > src/pkg/a.py) && commit
run py
has "python -m pytest test/ tests/ --cov=src -q" "$LOG" "py test/ and tests/: the full suite runs on both folders"
# pytest-xdist: the full py run goes parallel only when xdist imports and the suite has 200 test functions or more; a failed parallel run is repeated serially and that result decides.
big_suite() { (cd "$D" && for i in $(seq 1 210); do echo "def test_n$i(): pass"; done > test/test_many.py && echo "A = 2" > src/pkg/a.py) && commit; }
repo xdist-big py
big_suite
run py FAKE_XDIST_RC=0
has "python -m pytest test/ --cov=src -q -n auto" "$LOG" "py xdist: a big suite with xdist installed runs parallel"
check 1 "$(printf '%s\n' "$LOG" | grep -c 'pytest')" "py xdist: a passing parallel run is not repeated"
check 0 "$EC" "py xdist: exit code of a passing parallel run"
repo xdist-big-fail py
big_suite
run py FAKE_XDIST_RC=0 FAKE_PAR_RC=1 FAKE_FULL_RC=0
has "python -m pytest test/ --cov=src -q -n auto" "$LOG" "py xdist: failed parallel run was tried"
has "the serial run decides" "$OUT" "py xdist: failed parallel run says the serial run decides"
check 1 "$(printf '%s\n' "$LOG" | grep -c -x 'python -m pytest test/ --cov=src -q')" "py xdist: failed parallel run is followed by one serial run"
check 0 "$EC" "py xdist: the serial result decides (pass)"
run py FAKE_XDIST_RC=0 FAKE_PAR_RC=1 FAKE_FULL_RC=1
check 1 "$EC" "py xdist: serial failure after a failed parallel run fails the push"
repo xdist-big-none py
big_suite
run py
lacks "-n auto" "$LOG" "py xdist: not installed runs serial"
repo xdist-small py
(cd "$D" && echo "A = 2" > src/pkg/a.py) && commit
run py FAKE_XDIST_RC=0
lacks "-n auto" "$LOG" "py xdist: a small suite stays serial"
repo pytests-both-mention py
(cd "$D" && mkdir tests && echo "def test_x(): assert 1" > tests/test_x.py && echo "import test_x" > test/test_z.py) && commit
run py
has "python -m pytest test/ tests/ --cov=src -q" "$LOG" "py test/ and tests/: a test file mentioned from the other folder runs the full suite"
repo pytests-none py
(cd "$D" && git rm -q -r test && echo "A = 2" > src/pkg/a.py) && commit
run py
check 1 "$EC" "py: no test folder fails the push, never passes"
lacks "pytest test" "$LOG" "py: no pytest run without a test folder"

# src/tests/ is on the py-test-dirs.sh list, so it works like test/ and tests/; any other layout still runs the full suite.
repo srctests-ctl py srctests
(cd "$D" && echo "def test_a(): assert 1" > src/tests/test_a.py) && commit
run py
check 0 "$EC" "py src/tests/: exit code"
check 1 "$(printf '%s\n' "$LOG" | grep -c 'python -m pytest src/tests/test_a.py --cov=src -q')" "py src/tests/: a changed test file gets the related run"
repo srctests-src py srctests
(cd "$D" && echo "A = 2" > src/pkg/a.py) && commit
run py
has "python -m pytest src/tests/ --cov=src -q" "$LOG" "py src/tests/: a source change runs the full suite on src/tests/"
repo srctests-mention py srctests
(cd "$D" && echo "def test_b(): assert 1" > src/tests/test_b.py) && commit
run py
has "python -m pytest src/tests/ --cov=src -q" "$LOG" "py src/tests/: a test file another test mentions runs the full suite"
repo srctests-conftest py srctests
(cd "$D" && echo "# c" >> src/tests/conftest.py) && commit
run py
has "python -m pytest src/tests/ --cov=src -q" "$LOG" "py src/tests/: a conftest change runs the full suite"
repo srctests-deeper py srctests
(cd "$D" && mkdir -p src/pkg/tests && echo "def test_d(): assert 1" > src/pkg/tests/test_d.py) && commit
run py
has "python -m pytest src/tests/ --cov=src -q" "$LOG" "py unknown layout src/pkg/tests/: the full suite runs"
lacks "src/pkg/tests/test_d.py --cov" "$LOG" "py unknown layout src/pkg/tests/: no related run"

# Fail-closed: the remote cannot be read, no change.
repo noupstream ts
(cd "$D" && git remote remove origin && echo "// c" >> src/lib/a.ts) && commit
run ts
check 1 "$(ran_full)" "ts: no remote runs the full suite"
has "could not be read" "$OUT" "ts: no remote reason"

repo nochange ts
run ts
check 1 "$(ran_full)" "ts: no changed file runs the full suite"
has "no changed file" "$OUT" "ts: no change reason"

repo notgit ts
rm -rf "$D/.git"
run ts
check 1 "$(ran_full)" "ts: not a git repository runs the full suite"

# Exit codes: a failed related run is followed by the full suite, whose result is the result.
repo fail1 ts
(cd "$D" && echo "// c" >> src/lib/a.ts) && commit
run ts FAKE_RELATED_RC=1 FAKE_FULL_RC=0
has "  FAIL src/lib/a.test.ts" "$OUT" "ts: the failing related test is named before the full run"
check 0 "$EC" "ts: related fails, full passes -> pass"
check 1 "$(ran_full)" "ts: the full suite ran after the related failure"
has "the full suite decides" "$OUT" "ts: failure reason"
run ts FAKE_RELATED_RC=1 FAKE_FULL_RC=3
check 3 "$EC" "ts: related fails, full fails -> the full exit code"
run ts FAKE_RELATED_RC=0 FAKE_FULL_RC=9
check 0 "$EC" "ts: related passes -> pass without a full run"
check 0 "$(ran_full)" "ts: no full run after a related pass"
repo fail2 ts
(cd "$D" && echo "// c" >> vite.config.ts) && commit
run ts FAKE_FULL_RC=4
check 4 "$EC" "ts: a forced full run returns its own exit code"

# py: only changed test files get the related run.
repo pyctl py
(cd "$D" && echo "# c" >> test/test_a.py) && commit
run py
check 0 "$EC" "py control: exit code"
has "python -m pytest test/test_a.py --cov=src -q" "$LOG" "py control: pytest on the changed test file with --cov"
lacks "pytest test/ " "$LOG" "py control: no full run"

repo pytwo py
(cd "$D" && echo "# c" >> test/test_a.py && echo "# c" >> test/test_c.py) && commit
run py
has "test/test_a.py test/test_c.py" "$LOG" "py: two changed test files"

probe_py() { # probe_py <name> <shell snippet>
  repo "py-$1" py
  (cd "$D" && eval "$2") > /dev/null 2>&1
  commit
  run py
  has "pytest test/ --cov=src -q" "$LOG" "py probe $1: the full suite runs"
  has "running the full suite" "$OUT" "py probe $1: reason printed"
}
probe_py src 'echo "A = 2" >> src/pkg/a.py'
probe_py srcandtest 'echo "A = 2" >> src/pkg/a.py; echo "# c" >> test/test_a.py'
probe_py conftest 'echo "# c" >> test/conftest.py'
probe_py pyproject 'echo "# c" >> pyproject.toml; echo "# c" >> test/test_a.py'
probe_py deltest 'git rm -q test/test_b.py'
probe_py helper 'echo "x = 1" > test/helper.py'
probe_py imported 'echo "# c" >> test/test_b.py'

repo pyfail py
(cd "$D" && echo "# c" >> test/test_a.py) && commit
run py FAKE_RELATED_RC=1 FAKE_FULL_RC=0
has "  FAILED test/test_a.py::test_a" "$OUT" "py: the failing related test is named before the full run"
check 0 "$EC" "py: related fails, full passes -> pass"
has "pytest test/ --cov=src -q" "$LOG" "py: the full suite ran after the related failure"
run py FAKE_RELATED_RC=1 FAKE_FULL_RC=5
check 5 "$EC" "py: related fails, full fails -> the full exit code"

# usage
OUT=$(bash "$GATE" 2>&1)
check 1 "$?" "no argument fails"
has "usage" "$OUT" "no argument prints usage"
OUT=$(bash "$GATE" java 2>&1)
check 1 "$?" "an unknown stack fails"

# Wiring: both lefthook files call the script and never the bare test command; the script is seeded and listed.
LHTS=$(cat "$SH/template-ts/lefthook.yml")
LHPY=$(cat "$SH/template-py/lefthook.yml")
has "run: bash scripts/run-verify.sh ts {1} && bash scripts/check-shared-gates.sh coverage" "$LHTS" "ts lefthook verify runs the checks and tests through run-verify.sh, then the coverage check"
has "bash scripts/run-verify.sh py {1} && bash scripts/check-shared-gates.sh coverage'" "$LHPY" "py lefthook verify runs the checks and tests through run-verify.sh, then the coverage check"
lacks "pnpm run test:ci" "$(grep -v '^ *#' "$SH/template-ts/lefthook.yml")" "ts lefthook has no direct full test command"
lacks "pytest test/" "$(grep -v '^ *#' "$SH/template-py/lefthook.yml")" "py lefthook has no direct full test command"
has "template/scripts/check-affected-tests.sh 755" "$(cat "$SH/template.manifest")" "manifest lists the script"
has "scripts/check-affected-tests.sh" "$(grep -n 'check-shared-gates.sh' "$SH/tc-copy.sh")" "tc-copy lists the script"
has "scripts/check-affected-tests.sh" "$(cat "$SH/template/scripts/remove-harness.sh")" "remove-harness knows the script"
# CI keeps the full suite: no seeded CI file runs the related script or --changed.
ci_hits=$(grep -rl -e 'check-affected-tests' -e '--changed' "$SH"/template-ci 2> /dev/null | wc -l | tr -d ' ')
check 0 "$ci_hits" "no seeded CI file uses the related run"

# Stop hook (seeded Python stop-checks.sh) on the src/tests layout. A changed test file under test/, tests/ or src/tests/ runs just that file; any other change runs the full suite on the folders py-test-dirs.sh prints; an unknown layout still runs the full suite. python is the stub above.
# stop_repo <name> <dir>: a committed fixture whose tests live in <dir> (test, tests, src/tests, or src/pkg/tests for an unknown layout). Sets D.
stop_repo() {
  D="$T/$1"
  rm -rf "$D"
  mkdir -p "$D"
  (
    cd "$D" || exit 1
    git init -q -b main
    mkdir -p scripts .claude/hooks "$2" src/pkg
    cp "$SH/template-py/scripts/py-test-dirs.sh" scripts/py-test-dirs.sh
    bash "$SH/strip-stack-blocks.sh" fastapi "$SH/template/.claude/hooks/stop-checks.sh" > .claude/hooks/stop-checks.sh
    bash "$SH/strip-stack-blocks.sh" fastapi "$SH/template/.claude/hooks/lib-json.sh" > .claude/hooks/lib-json.sh
    cp "$SH/template/.claude/hooks/lib-stdin.sh" .claude/hooks/
    echo "A = 1" > src/pkg/a.py
    echo "def test_a(): pass" > "$2/test_a.py"
    echo "def test_b(): pass" > "$2/test_b.py"
    git add -A
    git commit -q -m init
  )
}
# stop_run: sets EC and LOG from running the stop hook in D.
stop_run() {
  LOGF="$T/stoplog.$$"
  : > "$LOGF"
  (cd "$D" && printf '{}' | env -i HOME="$T" TMPDIR="$T" PATH="$T/stubs:$SYS" REAL_GIT="$SYS/git" CLAUDE_PROJECT_DIR="$D" FAKE_LOG="$LOGF" bash .claude/hooks/stop-checks.sh > /dev/null 2>&1)
  EC=$?
  LOG=$(cat "$LOGF")
}

# A changed test file runs just that file, in each known layout.
for dir in test tests src/tests; do
  stop_repo "one-${dir//\//-}" "$dir"
  (cd "$D" && echo "# c" >> "$dir/test_a.py")
  stop_run
  check 0 "$EC" "$dir: changed test file: exit code"
  has "python -m pytest -q ./$dir/test_a.py" "$LOG" "$dir: changed test file: only that file runs"
  lacks "pyright" "$LOG" "$dir: changed test file: no typecheck"
  lacks "test_b.py" "$LOG" "$dir: changed test file: the other test does not run"
done

# A source change runs the full suite on the folders py-test-dirs.sh prints.
stop_repo full-src src/tests
(cd "$D" && echo "A = 2" > src/pkg/a.py)
stop_run
check 0 "$EC" "src/tests: source change: exit code"
has "python -m pytest -q src/tests/" "$LOG" "src/tests: source change: full run on src/tests/"
has "pyright" "$LOG" "src/tests: source change: typecheck runs"

# A conftest.py in src/tests is not a test file: full run.
stop_repo full-conftest src/tests
(cd "$D" && echo "# c" > src/tests/conftest.py)
stop_run
has "python -m pytest -q src/tests/" "$LOG" "src/tests: conftest change: full run"

# A deleted test file may be a helper: full run.
stop_repo full-del src/tests
(cd "$D" && git rm -q src/tests/test_b.py)
stop_run
has "python -m pytest -q src/tests/" "$LOG" "src/tests: deleted test: full run"

# Unknown layout: a test file under src/pkg/tests/ is not selected; the full run starts and no related-only run happens.
stop_repo unknown src/pkg/tests
(cd "$D" && echo "# c" >> src/pkg/tests/test_a.py)
stop_run
check 0 "$EC" "unknown layout: exit code"
lacks "python -m pytest -q ./src/pkg/tests/test_a.py" "$LOG" "unknown layout: no related-only run"
has "pyright" "$LOG" "unknown layout: full run typechecks"
has "python -m pytest -q" "$LOG" "unknown layout: full run starts"
# With no folder py-test-dirs.sh accepts, the full run passes no folder, so pytest uses its testpaths.
check 1 "$(printf '%s\n' "$LOG" | grep -c -x 'python -m pytest -q')" "unknown layout: full run names no folder"

# Both test/ and src/tests/: the full run lists both.
stop_repo both test
(cd "$D" && mkdir -p src/tests && echo "def test_s(): pass" > src/tests/test_s.py && git add -A && git commit -q -m s && echo "A = 2" > src/pkg/a.py)
stop_run
has "python -m pytest -q test/ src/tests/" "$LOG" "test/ and src/tests/: full run lists both"


# Without py-test-dirs.sh the hook checks the same closed list itself: the full run still names src/tests/.
stop_repo nohelper src/tests
(cd "$D" && git rm -q scripts/py-test-dirs.sh && echo "A = 2" > src/pkg/a.py)
stop_run
has "python -m pytest -q src/tests" "$LOG" "no py-test-dirs.sh: full run names src/tests"

echo "seeded-affected-tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
