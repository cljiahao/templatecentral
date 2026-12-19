#!/usr/bin/env bash
# scripts/seeded-change-size.test.sh — the seeded check-change-size gate: it fails over the line or file budget, ignores the lockfiles in its exclude file and files marked linguist-generated, weighs binaries by size,
# and fails closed without a base ref. Fixtures are throwaway git repositories; a real run uses a freshly scaffolded nextjs project.
# Usage: bash scripts/seeded-change-size.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
GATE="${SEEDED_CHANGE_SIZE_GATE:-$SH/template/scripts/check-change-size.sh}"
EXCLUDE="$SH/template/.claude/change-size-exclude.txt"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-change-size.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "seeded-change-size.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <needle> <haystack> <description>
  if [[ "$2" == *"$1"* ]]; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] not in [$2]"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-cs.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

BASH_BIN=$(command -v bash)
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

# run <dir> [args]: sets OUT and EC from running the gate inside a fixture repository; extra env comes from the caller.
run() {
  local d=$1
  shift
  OUT=$(cd "$d" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u BASE_REF -u CHANGE_SIZE_MAX_LINES -u CHANGE_SIZE_MAX_FILES -u CHANGE_SIZE_EXCLUDE_FILE "$@" "$BASH_BIN" "$GATE" 2>&1)
  EC=$?
}
# rand_bin <n>: writes n bytes that git sees as binary (NUL bytes) and that hold no newline, so the size weight alone decides.
rand_bin() { head -c "$1" /dev/zero; }
# lines <n> <file>: writes n lines.
lines() { seq 1 "$1" > "$2"; }

# repo <name>: a repository with a base commit on main and a work branch checked out; sets D.
repo() {
  D="$T/$1"
  mkdir -p "$D"
  mkdir -p "$D/.claude"
  cp "$EXCLUDE" "$D/.claude/change-size-exclude.txt"
  (cd "$D" && git init -q -b main . && echo base > README.md && git add -A && git commit -q -m base && git checkout -q -b work)
}
commit_all() { (cd "$D" && git add -A && git commit -q -m change); }
# base_commit: puts what is in the working tree onto main as a second base commit and moves the work branch onto it, so the merge base has it.
base_commit() { (cd "$D" && git checkout -q main && git add -A -- "${@:-.}" && git commit -q -m base2 && git checkout -q work && git rebase -q main); }

repo control
lines 10 "$D/a.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: a small change passes ($OUT)"
has "ok (10 lines in 1 files" "$OUT" "control reports the counts"

repo big
lines 900 "$D/big.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "900 changed lines fail the default 800 budget"
has "900 changed lines (budget 800)" "$OUT" "message gives the line count and budget"
has "big.txt" "$OUT" "message names the biggest file"
has "split the change" "$OUT" "message says to split the change"

repo many
for i in $(seq 1 41); do echo x > "$D/f$i.txt"; done
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "41 changed files fail the default 40 budget"
has "in 41 files (budget 40)" "$OUT" "message gives the file count and budget"

repo edge
lines 761 "$D/edge.txt"
for i in $(seq 1 39); do echo x > "$D/f$i.txt"; done
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "exactly at both budgets passes ($OUT)"

repo deleted
lines 600 "$D/a.txt"
commit_all
git -C "$D" checkout -q main
git -C "$D" checkout -q -b work2
git -C "$D" checkout -q work -- a.txt
git -C "$D" commit -q -m add
git -C "$D" rm -q a.txt
lines 500 "$D/b.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "a file added then deleted on the branch counts nothing ($OUT)"

repo excluded
lines 5000 "$D/pnpm-lock.yaml"
lines 5000 "$D/uv.lock"
lines 5000 "$D/requirements.txt"
mkdir -p "$D/web"
lines 5000 "$D/web/package-lock.json"
lines 5000 "$D/npm-shrinkwrap.json"
lines 5000 "$D/Pipfile.lock"
lines 5000 "$D/web/pdm.lock"
lines 20 "$D/real.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "the lockfiles in the exclude file are not counted ($OUT)"
has "ok (20 lines in 1 files" "$OUT" "only the real file is counted"

# Names that look generated are counted, unless .gitattributes marks the file.
repo lookalike
mkdir -p "$D/src/generated"
lines 900 "$D/src/api.generated.ts"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a *.generated.* name alone does not exclude a file"
repo lookalike2
mkdir -p "$D/src/generated"
lines 900 "$D/src/generated/types.ts"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a generated/ folder name alone does not exclude a file"
repo lookalike3
lines 900 "$D/app.min.js"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a *.min.js name alone does not exclude a file"
repo lookalike4
lines 900 "$D/app.js.map"
lines 900 "$D/a.snap"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "*.map and *.snap names alone do not exclude a file"

# attrs_repo <name> <.gitattributes text>: a repository whose merge base already carries the attributes.
attrs_repo() {
  repo "$1"
  printf '%s' "$2" > "$D/.gitattributes"
  base_commit
}
generated_files() {
  mkdir -p "$D/src/generated"
  lines 5000 "$D/src/generated/types.ts"
  lines 5000 "$D/src/api.generated.ts"
  lines 5000 "$D/other.ts"
  lines 20 "$D/real.txt"
}
attrs_repo marked 'src/generated/* linguist-generated
*.generated.ts linguist-generated=true
'
generated_files
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "files marked linguist-generated at the merge base are dropped but an unmarked big file still counts"
has "5020 changed lines" "$OUT" "5000 + 20, no generated lines"
attrs_repo marked-all 'src/generated/* linguist-generated
*.generated.ts linguist-generated=true
other.ts linguist-generated
'
generated_files
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "marking the third file too brings the change within budget ($OUT)"
attrs_repo marked-unset 'src/generated/* -linguist-generated
'
generated_files
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "-linguist-generated (unset) does not exclude"

# A change cannot switch off its own gate: attributes and the exclude list come from the merge base.
repo selfattr
(cd "$D" && seq 50000 > big.txt && echo '* linguist-generated' > .gitattributes)
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a .gitattributes added by the change does not exclude the change"
has "changed lines (budget 800)" "$OUT" "message gives the budget"
repo selfattr-uncommitted
(cd "$D" && seq 50000 > big.txt && echo '* linguist-generated' > .gitattributes)
run "$D" BASE_REF=main
check 1 "$EC" "an uncommitted .gitattributes does not exclude the change"
repo selfexclude
(cd "$D" && seq 50000 > big.txt && echo '*' >> .claude/change-size-exclude.txt)
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a catch-all added to the exclude list by the change does not exclude the change"
has "changed lines (budget 800)" "$OUT" "message gives the budget for the exclude repro"
repo selfexclude-uncommitted
(cd "$D" && seq 50000 > big.txt && echo '*' >> .claude/change-size-exclude.txt)
run "$D" BASE_REF=main
check 1 "$EC" "an uncommitted catch-all in the exclude list does not exclude the change"
repo baseexclude
printf 'big.txt\n' >> "$D/.claude/change-size-exclude.txt"
base_commit
(cd "$D" && seq 50000 > big.txt)
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: an exclusion already at the merge base is honoured ($OUT)"
repo baseattr
printf 'big.txt linguist-generated\n' > "$D/.gitattributes"
base_commit
(cd "$D" && seq 50000 > big.txt)
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: an attribute already at the merge base is honoured ($OUT)"

# Without git check-attr --source the attributes cannot be read at the merge base: fail closed, never read the working tree.
repo nosource
lines 10 "$D/a.txt"
commit_all
mkdir -p "$D/shim"
REAL_GIT=$(command -v git)
cat > "$D/shim/git" << EOS
#!/bin/sh
case "\$*" in
  *check-attr*--source*) echo "error: unknown option 'source'" >&2; exit 129 ;;
esac
exec "$REAL_GIT" "\$@"
EOS
chmod +x "$D/shim/git"
run "$D" BASE_REF=main PATH="$D/shim:$PATH"
check 2 "$EC" "a git without check-attr --source fails closed"
has "needs git 2.40 or newer" "$OUT" "message states the minimum git version"
run "$D" BASE_REF=main
check 0 "$EC" "control: the same repository passes with the real git ($OUT)"

# The exclude file is data: a line there is honoured when it is at the merge base.
repo custom
lines 5000 "$D/vendor-data.txt"
printf 'vendor-data.txt\n' >> "$D/.claude/change-size-exclude.txt"
base_commit .claude/change-size-exclude.txt
lines 20 "$D/real.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "a line in the exclude file at the merge base is honoured ($OUT)"
printf '# only comments\n' > "$D/other-exclude.txt"
run "$D" BASE_REF=main CHANGE_SIZE_EXCLUDE_FILE=other-exclude.txt
check 1 "$EC" "CHANGE_SIZE_EXCLUDE_FILE points the gate at another list"
# With no list at the merge base nothing is excluded, and the working-tree list is never read.
repo noexclude
rm "$D/.claude/change-size-exclude.txt"
base_commit
lines 10 "$D/a.txt"
lines 5000 "$D/pnpm-lock.yaml"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "with no list at the merge base a lockfile counts"
has "Exclusions apply once the file is on the base branch" "$OUT" "message says exclusions apply once the file is on the base branch"
repo noexclude-self
rm "$D/.claude/change-size-exclude.txt"
base_commit
mkdir -p "$D/.claude"
echo '*' > "$D/.claude/change-size-exclude.txt"
seq 50000 > "$D/big.txt"
run "$D" BASE_REF=main
check 1 "$EC" "a catch-all list added by the change is not read when the base has none"
has "changed lines (budget 800)" "$OUT" "message gives the budget"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "the same catch-all list, committed, is not read either"
repo withexclude
lines 5000 "$D/pnpm-lock.yaml"
lines 10 "$D/a.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: the same lockfile with the list at the merge base passes ($OUT)"
hasnt_msg() { if [[ "$2" == *"$1"* ]]; then FAIL=$((FAIL + 1)); echo "FAIL: $3 — [$1] in [$2]"; else PASS=$((PASS + 1)); fi; }
hasnt_msg "Exclusions apply once" "$OUT" "control prints no missing-list line"

# Overrides that can widen the gate are refused in CI.
repo ci
lines 900 "$D/big.txt"
commit_all
printf 'big.txt\n' > "$D/ex.txt"
for ci in GITHUB_ACTIONS=true TF_BUILD=True; do
  run "$D" BASE_REF=main "$ci" CHANGE_SIZE_MAX_LINES=5000
  check 2 "$EC" "CHANGE_SIZE_MAX_LINES is refused with $ci"
  has "not allowed in CI" "$OUT" "line-budget refusal under $ci says why"
  run "$D" BASE_REF=main "$ci" CHANGE_SIZE_MAX_FILES=500
  check 2 "$EC" "CHANGE_SIZE_MAX_FILES is refused with $ci"
  run "$D" BASE_REF=main "$ci" CHANGE_SIZE_EXCLUDE_FILE=ex.txt
  check 2 "$EC" "CHANGE_SIZE_EXCLUDE_FILE is refused with $ci"
done
run "$D" BASE_REF=main CHANGE_SIZE_MAX_LINES=5000
check 0 "$EC" "CHANGE_SIZE_MAX_LINES is allowed outside CI ($OUT)"
run "$D" BASE_REF=main CHANGE_SIZE_EXCLUDE_FILE=ex.txt
check 0 "$EC" "CHANGE_SIZE_EXCLUDE_FILE is allowed outside CI ($OUT)"
run "$D" BASE_REF=main GITHUB_ACTIONS=true
check 1 "$EC" "CI without overrides still measures"

repo notexcluded
lines 5000 "$D/package-lock.json.bak"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a file that only looks like a lockfile is counted"

repo notexcluded2
mkdir -p "$D/src"
lines 5000 "$D/src/yarn.lock.ts"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "src/yarn.lock.ts is counted"

repo binary
rand_bin 2000 > "$D/image.bin"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "a small binary counts one line ($OUT)"
has "ok (1 lines in 1 files" "$OUT" "2000 bytes weigh one line"

repo bigbinary
rand_bin 5000000 > "$D/video.bin"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a 5 MB committed binary fails the line budget"
has "1221 changed lines" "$OUT" "5000000 bytes weigh 1221 lines (4 KB each, rounded up)"

repo binuntracked
rand_bin 5000000 > "$D/video.bin"
run "$D" BASE_REF=main
check 1 "$EC" "a 5 MB untracked binary fails the line budget"
has "1221 changed lines" "$OUT" "an untracked binary weighs the same"

repo bindeleted
rand_bin 5000000 > "$D/video.bin"
commit_all
git -C "$D" checkout -q main
git -C "$D" checkout -q -b work4
git -C "$D" checkout -q work -- video.bin
git -C "$D" commit -q -m addbin
git -C "$D" checkout -q -b work5
git -C "$D" rm -q video.bin
git -C "$D" commit -q -m rmbin
git -C "$D" checkout -q work4
git -C "$D" reset -q --hard main
git -C "$D" checkout -q work -- video.bin
git -C "$D" commit -q -m addbin2
git -C "$D" rm -q video.bin
run "$D" BASE_REF=main
check 0 "$EC" "a binary added and removed again counts nothing ($OUT)"

repo uncommitted
lines 900 "$D/tracked.txt"
commit_all
git -C "$D" checkout -q main
git -C "$D" checkout -q -b work3
echo base2 >> "$D/README.md"
lines 900 "$D/README.md"
run "$D" BASE_REF=main
check 1 "$EC" "uncommitted edits to tracked files count"

attrs_repo quoted 'web/café?x.lock linguist-generated
'
mkdir -p "$D/sp ace" "$D/web"
lines 5000 "$D/web/café x.lock"
lines 5000 "$D/bun.lock"
printf 'x' > "$D/bun.lockb"
lines 7 "$D/sp ace/naïve file.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "paths with spaces and non-ASCII names under excluded rules are handled ($OUT)"
has "ok (7 lines in 1 files" "$OUT" "bun.lock, bun.lockb and the marked file are excluded; the spaced path counts"
lines 900 "$D/sp ace/naïve file.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a spaced non-ASCII path is counted in full"
has "naïve file.txt" "$OUT" "message prints the path unquoted"

repo untracked
lines 900 "$D/new.txt"
run "$D" BASE_REF=main
check 1 "$EC" "an untracked file counts toward the budget"
has "900 changed lines (budget 800)" "$OUT" "message counts the untracked lines"
has "new.txt" "$OUT" "message names the untracked file"
has "untracked files and binaries" "$OUT" "message says untracked files are counted"
printf 'new.txt\n' > "$D/.gitignore"
run "$D" BASE_REF=main
check 0 "$EC" "an ignored file does not count ($OUT)"
lines 5000 "$D/pnpm-lock.yaml"
run "$D" BASE_REF=main
check 0 "$EC" "an untracked lockfile does not count ($OUT)"

repo override
lines 900 "$D/big.txt"
commit_all
run "$D" BASE_REF=main CHANGE_SIZE_MAX_LINES=1000
check 0 "$EC" "CHANGE_SIZE_MAX_LINES raises the line budget ($OUT)"
run "$D" BASE_REF=main CHANGE_SIZE_MAX_LINES=100
check 1 "$EC" "CHANGE_SIZE_MAX_LINES lowers the line budget"
has "budget 100" "$OUT" "message shows the overridden budget"
run "$D" BASE_REF=main CHANGE_SIZE_MAX_FILES=0
check 1 "$EC" "CHANGE_SIZE_MAX_FILES lowers the file budget"
run "$D" BASE_REF=main CHANGE_SIZE_MAX_LINES=lots
check 2 "$EC" "a non-numeric budget fails closed"
has "budgets must be whole numbers" "$OUT" "message names the bad budget"

repo base
lines 10 "$D/a.txt"
commit_all
run "$D" BASE_REF=nonexistent
check 2 "$EC" "a missing base ref fails closed"
has "base ref 'nonexistent' not found" "$OUT" "message names the missing ref"
has "git push -u origin HEAD:main" "$OUT" "message says how to fix it"
run "$D"
check 0 "$EC" "a first push (no remote-tracking ref, upstream, shallow clone or CI) has no base to size against, so it is a note ($OUT)"
has "first push" "$OUT" "the note says it is a first push"
run "$D" CI=true
check 2 "$EC" "CI with no default base fails closed"
has "base ref 'origin/main' not found" "$OUT" "default base is origin/main"
run "$D" GITHUB_ACTIONS=true
check 2 "$EC" "GitHub Actions with no default base fails closed"
run "$D" BASE_REF=origin/main
check 2 "$EC" "a named origin/main that is missing fails closed"
git -C "$D" update-ref refs/remotes/origin/other HEAD
run "$D"
check 2 "$EC" "a remote-tracking ref without origin/main fails closed"
git -C "$D" update-ref -d refs/remotes/origin/other
git -C "$D" config branch.work.remote origin
git -C "$D" config branch.work.merge refs/heads/work
git -C "$D" symbolic-ref HEAD refs/heads/work 2> /dev/null
run "$D"
check 2 "$EC" "a branch with an upstream and no origin/main fails closed"
git -C "$D" config --unset branch.work.remote
git -C "$D" config --unset branch.work.merge
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD "$BASH_BIN" "$GATE" main 2>&1)
check 0 $? "a base ref given as an argument works ($OUT)"

# ---- first push: each signal of an earlier remote is its own condition, with a revert proof ----
REAL_GIT=$(command -v git)
SHIM="$T/shim"
mkdir -p "$SHIM"
cat > "$SHIM/git" <<SHIMEND
#!/bin/sh
# A git that fails for the call named in SHIM_FAIL.
case " \$* " in *"\$SHIM_FAIL"*) echo "shim: git \$* failed" >&2; exit 128 ;; esac
exec "$REAL_GIT" "\$@"
SHIMEND
chmod +x "$SHIM/git"
# fpr <name>: a repository on branch work with one change, no remote; sets D.
fpr() { repo "$1"; lines 10 "$D/a.txt"; commit_all; }
# fpbare <name>: a bare remote holding one commit on main; sets BARE.
fpbare() {
  BARE="$T/$1.git"
  git init -q --bare -b main "$BARE"
  (cd "$T" && rm -rf "$1-src" && git init -q -b main "$1-src" && cd "$1-src" && echo x > x.txt && git add -A && git commit -q -m x && git push -q "$BARE" main)
}
# mutate <out> <old> <new>: a copy of the gate with one text replaced; the replaced text must exist once.
mutate() {
  python3 - "${GATE_LIB_SRC:-$GATE}" "$1" "$2" "$3" <<'MUTPY'
import sys
s = open(sys.argv[1]).read()
o = sys.argv[3]
if s.count(o) != 1:
    sys.exit("mutation target not found once: " + o)
open(sys.argv[2], "w").write(s.replace(o, sys.argv[4], 1))
MUTPY
}

fpr fp0
run "$D"
check 0 "$EC" "first push: a repository that never had a remote is a note ($OUT)"
fpbare fpe
fpr fp1; git -C "$D" remote add origin "$BARE"
run "$D"
check 0 "$EC" "first push: a newly added empty remote is still a first push ($OUT)"
rm -rf "$T/fpempty.git"; git init -q --bare -b main "$T/fpempty.git"
fpr fp2; git -C "$D" remote add origin "$T/fpempty.git"; git -C "$D" fetch -q origin
run "$D"
check 0 "$EC" "first push: fetching a newly added empty remote leaves nothing behind ($OUT)"
for v in GITHUB_ACTIONS TF_BUILD CI; do
  run "$D" "$v=true"
  check 2 "$EC" "first push: $v set fails closed"
done
run "$D" CI=false
check 0 "$EC" "first push: CI=false is not a CI run ($OUT)"
# detached HEAD
fpr fp3; git -C "$D" checkout -q --detach
run "$D"
check 2 "$EC" "first push: a detached HEAD is refused ($OUT)"
# shallow clone
fpr fp4; git -C "$D" rev-parse HEAD > "$D/.git/shallow"
run "$D"
check 2 "$EC" "first push: a shallow repository is refused ($OUT)"
# a remote-tracking ref
fpr fp5; git -C "$D" update-ref refs/remotes/origin/other HEAD
run "$D"
check 2 "$EC" "first push: a remote-tracking ref is refused ($OUT)"
# an upstream on another branch
fpr fp6; git -C "$D" config branch.other.remote origin; git -C "$D" config branch.other.merge refs/heads/other
run "$D"
check 2 "$EC" "first push: an upstream on any branch is refused ($OUT)"
# the same repository after a real fetch, with the remote, refs and upstream deleted: FETCH_HEAD stays
fpbare fpf
fpr fp7; git -C "$D" remote add origin "$BARE"; git -C "$D" fetch -q origin
git -C "$D" remote remove origin; git -C "$D" for-each-ref --format='%(refname)' refs/remotes | while read -r r; do git -C "$D" update-ref -d "$r"; done
run "$D"
check 2 "$EC" "first push: a fetched FETCH_HEAD survives a deleted remote and refs ($OUT)"
# a clone: the HEAD reflog says clone
fpbare fpc
rm -rf "$T/fp8"; git clone -q "$BARE" "$T/fp8"; D="$T/fp8"
git -C "$D" remote remove origin; rm -f "$D/.git/FETCH_HEAD"; git -C "$D" for-each-ref --format='%(refname)' refs/remotes | while read -r r; do git -C "$D" update-ref -d "$r"; done
git -C "$D" config --unset-all branch.main.merge 2> /dev/null; git -C "$D" config --remove-section branch.main 2> /dev/null; git -C "$D" checkout -q -b work
run "$D"
check 2 "$EC" "first push: a clone in the HEAD reflog survives a deleted remote ($OUT)"
has "a cloned project whose remote was removed" "$OUT" "first push: the clone failure names the base ref argument route"
has "base ref as the first argument" "$OUT" "first push: the clone failure says to pass the base ref"
OUT=$(cd "$D" && env -u CI -u GITHUB_ACTIONS -u TF_BUILD "$BASH_BIN" "$GATE" main 2>&1); EC=$?
check 0 "$EC" "first push: the named base ref is the working route for a cloned project without origin ($OUT)"
# pull, fetch and merge origin in the HEAD reflog
n9=0
for m in "pull: Fast-forward" "fetch origin: x" "merge origin/main: Merge made"; do
  n9=$((n9 + 1)); fpr "fp9$n9"
  git -C "$D" update-ref -m "$m" HEAD "$(git -C "$D" commit-tree -p HEAD -m r 'HEAD^{tree}')"
  run "$D"
  check 2 "$EC" "first push: a HEAD reflog entry '$m' is refused ($OUT)"
done
# residual: a history that only pushed leaves nothing once the remote, refs and upstream are deleted
fpbare fpp
fpr fp10; git -C "$D" remote add origin "$BARE"; git -C "$D" push -q -u origin work
git -C "$D" remote remove origin; git -C "$D" update-ref -d refs/remotes/origin/work 2> /dev/null; git -C "$D" config --remove-section branch.work 2> /dev/null
run "$D"
check 0 "$EC" "first push residual: push-only history with the remote, refs and upstream deleted is not detected ($OUT)"
# a git call that fails is not a first push
fpr fp11
for f in "for-each-ref" "--git-path shallow" "symbolic-ref" "config --get-regexp" "--git-path FETCH_HEAD" "reflog show" "rev-parse --verify --quiet HEAD^{commit}"; do
  run "$D" "PATH=$SHIM:$PATH" "SHIM_FAIL=$f"
  check 2 "$EC" "first push: a failing git call '$f' fails closed ($OUT)"
  has "base ref 'origin/main' not found" "$OUT" "first push: a failing git call '$f' ends at the missing base"
done
# revert proofs: dropping one condition lets its own probe through
GATE_REAL=$GATE
LIB_REAL="$(dirname "$GATE_REAL")/lib.sh"
proof() { # proof <name> <probe setup function> <old> <new>: the first_push condition lives in lib.sh, so the mutated copy of lib.sh sits beside the gate copy
  mkdir -p "$T/p-$1"
  cp "$GATE_REAL" "$T/p-$1/check-change-size.sh"
  GATE_LIB_SRC="$LIB_REAL" mutate "$T/p-$1/lib.sh" "$3" "$4" || { FAIL=$((FAIL + 1)); echo "FAIL: revert proof $1: mutation not applied"; return; }
  GATE="$T/p-$1/check-change-size.sh"; "$2"; run "$D"
  check 0 "$EC" "revert proof: without the $1 condition its probe passes through ($OUT)"
  GATE=$GATE_REAL
}
p_detached() { fpr pd; git -C "$D" checkout -q --detach; }
p_shallow() { fpr ps; git -C "$D" rev-parse HEAD > "$D/.git/shallow"; }
p_refs() { fpr pr; git -C "$D" update-ref refs/remotes/origin/other HEAD; }
p_upstream() { fpr pu; git -C "$D" config branch.other.remote origin; git -C "$D" config branch.other.merge refs/heads/other; }
p_fetchhead() { fpbare pfh; fpr pf; git -C "$D" remote add origin "$BARE"; git -C "$D" fetch -q origin; git -C "$D" remote remove origin; git -C "$D" for-each-ref --format='%(refname)' refs/remotes | while read -r r; do git -C "$D" update-ref -d "$r"; done; }
p_reflog() { n9=$((n9 + 1)); fpr "pl$n9"; git -C "$D" update-ref -m "$RLMSG" HEAD "$(git -C "$D" commit-tree -p HEAD -m r 'HEAD^{tree}')"; }
dl='$'
proof detached p_detached "  { [ \"${dl}rc\" -eq 0 ] && [ -n \"${dl}cur\" ]; } || return 2" '  true'
proof shallow p_shallow "  [ ! -e \"${dl}shallow_file\" ] || return 2" '  true'
proof remote-refs p_refs "  [ -z \"${dl}remotes\" ] || return 2" '  true'
proof upstream p_upstream "  [ \"${dl}rc\" -eq 1 ] || return 2" '  true'
proof fetch-head p_fetchhead "  [ ! -s \"${dl}fh\" ] || return 2" '  true'
for w in clone pull fetch "merge origin"; do
  case $w in clone) RLMSG="clone: from x" ;; pull) RLMSG="pull: ff" ;; fetch) RLMSG="fetch origin: x" ;; *) RLMSG="merge origin/main: m" ;; esac
  proof "reflog-$w" p_reflog "
$w\"*" "
zzz\"*"
done

D="$T/notgit"
mkdir -p "$D"
run "$D" BASE_REF=main
check 2 "$EC" "outside a git repository it fails closed"
has "not a git repository" "$OUT" "message says not a git repository"

# Attributes added by the change must not make a text file look binary (a binary weighs one line per 4 KB, text one per line).
# attr_change <name> <attributes text> <path>: three 20000-line files under src/ plus the attributes file at <path>, all in the change.
attr_change() {
  repo "$1"
  mkdir -p "$D/src" "$D/sub"
  for i in 1 2 3; do seq 1 20000 > "$D/src/f$i.txt"; done
  if [ -n "$2" ]; then printf '%s\n' "$2" > "$D/$3"; fi
  commit_all
  run "$D" BASE_REF=main
}
attr_change attrclean "" ""
check 1 "$EC" "control: three 20000-line text files fail the budget"
has "60000 changed lines" "$OUT" "control counts every line"
attr_change attrdiff 'src/** -diff' .gitattributes
check 1 "$EC" "a -diff attribute added by the change does not hide the lines"
has "60001 changed lines" "$OUT" "-diff attribute: every line still counted"
attr_change attrbinary 'src/** binary' .gitattributes
check 1 "$EC" "a binary attribute added by the change does not hide the lines"
has "60001 changed lines" "$OUT" "binary attribute: every line still counted"
attr_change attrsub '* -diff' sub/.gitattributes
check 1 "$EC" "a -diff attribute in a subfolder does not hide the lines"
attr_change attrsub2 '* -diff' src/.gitattributes
check 1 "$EC" "a -diff attribute in the changed folder does not hide the lines"
has "60001 changed lines" "$OUT" "folder attribute: every line still counted"
repo attrbase
printf 'src/** -diff\n' > "$D/.gitattributes"
base_commit
mkdir -p "$D/src"
for i in 1 2 3; do seq 1 20000 > "$D/src/f$i.txt"; done
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a -diff attribute, even one already on the base branch, cannot lower the count"
has "60000 changed lines" "$OUT" "-diff at the base: every line still counted"
repo attrbin
mkdir -p "$D/src"
rand_bin 5000000 > "$D/src/video.bin"
printf 'src/** -diff\n' > "$D/.gitattributes"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a real binary is still weighed by size under a -diff attribute"
has "1222 changed lines" "$OUT" "5000000 bytes plus the attributes line"

# A content trick must not make a file weigh less than its lines: one leading NUL byte makes git call a text file binary (numstat "- -").
nul_lead() { # nul_lead <n> <file>: n text lines behind one NUL byte
  { printf '\0'; seq 1 "$1"; } > "$2"
}
repo nulled
nul_lead 20000 "$D/big.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a committed 20000-line text file led by a NUL byte fails the budget"
has "20000 changed lines" "$OUT" "the NUL-led file weighs its newline count"

repo nulleduntracked
nul_lead 20000 "$D/big.txt"
run "$D" BASE_REF=main
check 1 "$EC" "the same NUL-led file, untracked, fails the budget"
has "20000 changed lines" "$OUT" "the untracked NUL-led file weighs its newline count"

repo nulledcontrol
seq 1 20000 > "$D/big.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "control: the same 20000 lines without the NUL byte fail the same way"
has "20000 changed lines" "$OUT" "the clean text file weighs its lines"

repo nulledsmall
nul_lead 100 "$D/small.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: a small NUL-led file still passes ($OUT)"

repo nulledmod
seq 1 20000 > "$D/big.txt"
base_commit big.txt
nul_lead 20000 "$D/big.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a base text file turned binary by a NUL byte weighs the old and new newline counts"
has "40000 changed lines" "$OUT" "old plus new newlines"

# Attributes in .git/info/attributes (the author's own file, never part of the change) cannot lower a count either.
repo infoattr
lines 2000 "$D/a.txt"
printf 'a.txt -diff\n' >> "$D/.git/info/attributes"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a -diff line in .git/info/attributes does not hide 2000 lines"
has "2000 changed lines" "$OUT" "info/attributes -diff: every line counted"

repo infogen
lines 2000 "$D/a.txt"
printf 'a.txt linguist-generated\n' >> "$D/.git/info/attributes"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "linguist-generated in .git/info/attributes does not drop the file"
has "2000 changed lines" "$OUT" "info/attributes linguist-generated: every line counted"

repo infocontrol
lines 2000 "$D/a.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "control: the same 2000 lines with no attributes fail"
has "2000 changed lines" "$OUT" "control counts 2000 lines"

repo infobase
lines 2000 "$D/a.txt"
printf 'a.txt linguist-generated\n' > "$D/.gitattributes"
base_commit a.txt .gitattributes
lines 2100 "$D/a.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: linguist-generated at the merge base is still honoured ($OUT)"

# A tracked text file weighs the bytes on its changed lines too: one huge line, CR-only line ends, a huge deleted file and a huge added line all weigh their size, and a one-line edit to a large file stays small.
# oneline <bytes> <file>: writes one line of that many bytes with a trailing newline.
oneline() { { head -c "$1" /dev/zero | tr '\0' x; echo; } > "$2"; }
# crlines <n> <file>: writes n ten-byte records separated by CR only, with no newline at all.
crlines() { yes recordNNN | head -n "$1" | tr '\n' '\r' > "$2"; }

repo tcontrol
lines 3 "$D/t.txt"
base_commit t.txt
echo changed > "$D/t.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: a small edit to a tracked text file passes ($OUT)"

repo tbig
lines 3 "$D/t.txt"
base_commit t.txt
oneline 5000000 "$D/t.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a tracked text file replaced by one 5 MB line fails"
has "t.txt" "$OUT" "the 5 MB line message names the file"
has "1221 lines  t.txt" "$OUT" "the 5 MB line weighs one line per 4 KB"

repo tgrow
lines 10 "$D/t.txt"
base_commit t.txt
oneline 5000000 "$D/extra.txt"
{ cat "$D/extra.txt"; } >> "$D/t.txt"
rm "$D/extra.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a modified tracked file that grows by one 5 MB line fails"

repo tcr
lines 3 "$D/t.txt"
base_commit t.txt
crlines 400000 "$D/t.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a tracked file of 400000 CR-only records (4 MB, no newline) fails"

repo tcrcontrol
lines 3 "$D/t.txt"
base_commit t.txt
crlines 4000 "$D/t.txt"
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "control: a small CR-only tracked file passes ($OUT)"

repo tmix
lines 3 "$D/a.txt"
lines 3 "$D/b.txt"
base_commit a.txt b.txt
oneline 3000000 "$D/a.txt"
crlines 200000 "$D/b.txt"
commit_all
run "$D" BASE_REF=main
check 1 "$EC" "a 3 MB one-line file and a 2 MB CR-only file together exceed the budget"

repo tdel
oneline 5000000 "$D/huge.txt"
base_commit huge.txt
(cd "$D" && git rm -q huge.txt && git commit -qm del)
run "$D" BASE_REF=main
check 1 "$EC" "deleting a tracked 5 MB one-line file fails"

repo tdelcontrol
lines 3 "$D/small.txt"
base_commit small.txt
(cd "$D" && git rm -q small.txt && git commit -qm del)
run "$D" BASE_REF=main
check 0 "$EC" "control: deleting a small tracked file passes ($OUT)"

repo tedit
seq 1 50000 > "$D/large.txt"
base_commit large.txt
(cd "$D" && awk 'NR == 25000 { print "edited"; next } { print }' large.txt > l2 && mv l2 large.txt)
commit_all
run "$D" BASE_REF=main
check 0 "$EC" "a one-line edit to a large tracked file stays small ($OUT)"
has "ok (2 lines in 1 files" "$OUT" "the one-line edit weighs what git reports"

repo dashpath
lines 10 "$D/-dash.txt"
run "$D" BASE_REF=main
check 0 "$EC" "an untracked path that starts with a dash is read as a file ($OUT)"
has "ok (10 lines in 1 files" "$OUT" "the dash path weighs its lines"

repo dashbin
{ rand_bin 5000000; } > "$D/-bin.dat"
run "$D" BASE_REF=main
check 1 "$EC" "a 5 MB untracked dash-named binary fails on size, not on a read error"

# A changed file's name is data, not a pathspec: names that look like pathspec magic weigh like any other file, and git is never asked to read them as magic.
# magic_case <label> <file name>: a tracked 3-line file of that name replaced by one 5 MB line fails the gate (a clean control with a small edit passes).
magic_case() {
  repo "mg-$1-control"
  lines 3 "$D/$2"
  base_commit
  echo changed > "$D/$2"
  commit_all
  run "$D" BASE_REF=main
  check 0 "$EC" "control: a small edit to a tracked file named $2 passes ($OUT)"
  repo "mg-$1"
  lines 3 "$D/$2"
  base_commit
  oneline 5000000 "$D/$2"
  commit_all
  run "$D" BASE_REF=main
  check 1 "$EC" "a tracked 5 MB one-line file named $2 goes over budget ($OUT)"
  has "1221 lines" "$OUT" "the file named $2 weighs one line per 4 KB"
}
magic_case plain ":name"
magic_case glob ":(glob)x"
magic_case top ":(top)zz"
magic_case icase ":(icase)ZZ"
magic_case attr ":(attr:foo)bar"
magic_case bad ":(bad)x"

# Fail closed: when git counts lines for a path but its own per-file diff holds no hunk, the gate stops with exit 2 instead of weighing the file at its line count.
repo nohunk
lines 3 "$D/t.txt"
base_commit
oneline 5000000 "$D/t.txt"
commit_all
mkdir -p "$T/nohunk-shim"
cat > "$T/nohunk-shim/git" << EOS
#!/bin/sh
case "\$*" in
  *" -U0 "*) exit 0 ;;
esac
exec "$(command -v git)" "\$@"
EOS
chmod +x "$T/nohunk-shim/git"
run "$D" BASE_REF=main
check 1 "$EC" "control: the real git weighs the 5 MB line ($OUT)"
run "$D" BASE_REF=main PATH="$T/nohunk-shim:$PATH"
check 2 "$EC" "a per-file diff with no hunk fails closed ($OUT)"
has "has no hunk" "$OUT" "the no-hunk message says why"

# Run from a subfolder: paths resolve against the top of the repository, so the weight equals the top-level run.
repo subdir
mkdir -p "$D/pkg/inner"
echo one > "$D/pkg/inner/f.txt"
echo root > "$D/rootfile.txt"
base_commit
lines 30 "$D/pkg/inner/f.txt"
lines 20 "$D/rootfile.txt"
commit_all
run "$D" BASE_REF=main
top_out=$OUT
check 0 "$EC" "subfolder control: top-level run passes ($OUT)"
run "$D/pkg/inner" BASE_REF=main
check 0 "$EC" "a run from a subfolder passes ($OUT)"
check "$top_out" "$OUT" "a run from a subfolder weighs the same as the top-level run"
has "ok (52 lines in 2 files" "$OUT" "subfolder run counts the root and the subfolder change"
run "$D/pkg" BASE_REF=main CHANGE_SIZE_MAX_LINES=10
check 1 "$EC" "a subfolder run honours a budget override ($OUT)"

# git settings that rewrite diff output (color, external diff) must not change the count.
repo diffcfg
lines 10 "$D/a.txt"
base_commit
lines 14 "$D/a.txt"
commit_all
run "$D" BASE_REF=main
plain_out=$OUT
cat > "$T/extdiff.sh" << 'EOS'
#!/bin/sh
echo external
EOS
chmod +x "$T/extdiff.sh"
for cfg in color.diff=always color.ui=always "diff.external=$T/extdiff.sh"; do
  run "$D" BASE_REF=main GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0="${cfg%%=*}" GIT_CONFIG_VALUE_0="${cfg#*=}"
  check "$plain_out" "$OUT" "git setting ${cfg%%=*} does not change the weight"
done

# Real run: a freshly scaffolded nextjs project, committed as the base, then one real edit.
D="$T/real"
mkdir -p "$D"
TC_STACK=nextjs TC_PART=stack bash "$SH/tc-copy.sh" "$D" > /dev/null
check 0 $? "nextjs scaffold copies"
mkdir -p "$D/.claude"
cp "$EXCLUDE" "$D/.claude/change-size-exclude.txt"
(cd "$D" && git init -q -b main . && git add -A && git commit -q -m scaffold && git checkout -q -b feature && printf '\n// change\n' >> next.config.ts && git commit -qam change)
run "$D" BASE_REF=main
check 0 "$EC" "real nextjs scaffold with a small edit passes ($OUT)"
echo "real run small edit: $OUT"
(cd "$D" && lines 900 src/bulk.ts && git add -A && git commit -qm bulk)
run "$D" BASE_REF=main
check 1 "$EC" "real nextjs scaffold with a bulk edit fails"
echo "real run bulk edit:"
printf '%s\n' "$OUT"

# A tag named origin/main must not stand in for the remote-tracking branch: the budget is still measured against refs/remotes/origin/main.
repo tagbase
lines 900 "$D/big.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/main main && git tag origin/main HEAD)
run "$D"
check 1 "$EC" "a tag named origin/main is not the base: the 900 changed lines still fail ($OUT)"
has "900 changed lines (budget 800)" "$OUT" "a tag named origin/main: the count is measured"
run "$D" BASE_REF=origin/main
check 1 "$EC" "a tag named origin/main as BASE_REF: the 900 changed lines still fail ($OUT)"

# ---- adoption diff: a seeded file whose HEAD bytes equal its hash in .claude/harness.json is not counted (probes A1-A7) ----
SC="$SH/template/scripts"
# mf_entry <path> <file>: prints a one-line manifest entry for <file>'s bytes under <path>.
mf_entry() {
  printf '    "k%s": { "origin_hash": "%s", "path": "%s" }' "$RANDOM" "$(shasum -a 256 "$2" | cut -d' ' -f1)" "$1"
}
# adopt <name> <nfiles> <nlines>: main holds the project, the gate scripts and a manifest that lists nfiles seeded files; the work branch adds those files byte for byte (the adoption). Sets D.
adopt() {
  local i body=""
  repo "$1"
  mkdir -p "$D/scripts" "$D/.claude" "$T/src-$1"
  cp "$SC/check-change-size.sh" "$SC/seeded-diff.sh" "$SC/lib.sh" "$D/scripts/"
  for i in $(seq 1 "$2"); do
    seq 1 "$3" | sed "s/^/f$i /" > "$T/src-$1/seed$i.md"
    body="$body$(mf_entry "scripts/seed$i.md" "$T/src-$1/seed$i.md"),"$'\n'
  done
  printf '{\n  "stack": "nextjs",\n  "files": {\n%s    "z": { "origin_hash": "0", "path": "scripts/lib.sh" }\n  }\n}\n' "$body" > "$D/.claude/harness.json"
  (cd "$D" && git add -A && git commit -q -m "project and harness scripts" && git checkout -q main && git merge -q --ff-only work && git checkout -q work)
  for i in $(seq 1 "$2"); do cp "$T/src-$1/seed$i.md" "$D/scripts/seed$i.md"; done
}
# gate [env...]: runs the fixture's own copy of the gate; sets OUT and EC.
gate() {
  OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u BASE_REF "$@" "$BASH_BIN" scripts/check-change-size.sh 2>&1)
  EC=$?
}

adopt a1 37 1000
lines 50 "$D/src-app.txt"
commit_all
gate BASE_REF=main
check 0 "$EC" "A1: a pristine seeded file is skipped: 37000 seeded lines plus 50 project lines pass ($OUT)"
has "ok (50 lines in 1 files" "$OUT" "A1: only the project file is counted"
OUT=$(cd "$D" && env -u CI -u TF_BUILD -u GITHUB_ACTIONS -u BASE_REF "$BASH_BIN" scripts/seeded-diff.sh --seeded-head "$(git -C "$D" rev-parse main)" 2> /dev/null)
check 0 "$(printf '%s\n' "$OUT" | grep -c 'src-app.txt')" "A1: the seeded list holds no project file"
has "scripts/seed" "$OUT" "A1: the seeded list holds the seeded files"

adopt a2 4 900
lines 900 "$D/src-app.txt"
commit_all
gate BASE_REF=main
check 1 "$EC" "A2: seeded lines plus 900 project lines fail ($OUT)"
has "900 changed lines" "$OUT" "A2: the message counts only the project lines"

adopt a3 4 900
printf 'x\n' >> "$D/scripts/seed3.md"
commit_all
gate BASE_REF=main
check 1 "$EC" "A3: a seeded file whose hash differs from the manifest is judged ($OUT)"
has "901 changed lines (budget 800) in 1 files" "$OUT" "A3: the changed seeded file counts all of its lines"

adopt a4 4 900
cp "$D/scripts/seed4.md" "$D/src-copy.md"
commit_all
gate BASE_REF=main
check 1 "$EC" "A4: a seeded file copied to another path counts ($OUT)"
has "900 changed lines" "$OUT" "A4: the copy is counted in full"

# A6: a missing manifest exempts nothing; a manifest with no readable entry exits 2.
adopt a6a 3 900
rm "$D/.claude/harness.json"
commit_all
gate BASE_REF=main
check 1 "$EC" "A6: a missing manifest leaves every file judged ($OUT)"
adopt a6b 3 100
printf 'garbage\n' > "$D/.claude/harness.json"
commit_all
gate BASE_REF=main
check 2 "$EC" "A6: an unreadable manifest exits 2 ($OUT)"

# A manifest entry that points outside the tree never exempts anything and does not crash the gate.
adopt a6d 3 100
printf 'x' > "$D/escape.md"
printf '%s,\n' "$(mf_entry ../escape.md "$D/escape.md")" > "$T/esc-entry"
sed -i.b "/\"files\": {/r $T/esc-entry" "$D/.claude/harness.json"
rm -f "$D/.claude/harness.json.b"
(cd "$D" && git add -A && git commit -q -m "entry outside the tree" && git checkout -q main && git merge -q --ff-only work && git checkout -q work)
printf 'xy' > "$D/escape.md"
commit_all
gate BASE_REF=main
check 0 "$EC" "A5: a manifest entry pointing outside the tree is ignored ($OUT)"

# A seeded path with an uncommitted edit counts the edit.
adopt a8 3 100
commit_all
printf 'more\n' >> "$D/scripts/seed2.md"
gate BASE_REF=main
check 0 "$EC" "dirty seeded file: a one-line edit is within budget ($OUT)"
has "ok (101 lines in 1 files" "$OUT" "dirty seeded file: the edited file counts in full"

# A7: git config templatecentral.base names the base the pre-push hook cannot take as an argument.
adopt a7 3 100
lines 10 "$D/src-app.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/develop main && git config --local templatecentral.base origin/develop)
gate
check 0 "$EC" "A7: templatecentral.base origin/develop is the base ($OUT)"
has "ok (10 lines in 1 files" "$OUT" "A7: the diff is measured against origin/develop"
(cd "$D" && git config --local templatecentral.base refs/remotes/origin/develop)
gate
check 0 "$EC" "A7: the full ref name is accepted ($OUT)"
(cd "$D" && git tag v1)
for bad in HEAD~1 refs/heads/main main origin/nope refs/tags/v1 -x 'origin/develop;x'; do
  (cd "$D" && git config --local templatecentral.base "$bad")
  gate
  check 2 "$EC" "A7: templatecentral.base '$bad' fails closed ($OUT)"
done
(cd "$D" && git config --local --unset templatecentral.base)

# Push-base probes. The gate never diffs against a bare 'main': with no key it takes origin/HEAD, then origin/main, then origin/master, and with none it fails closed.
# (a) a repository with only a develop branch and a remote default branch develop (no origin/main, no local main ref the gate may use): the base is origin/develop.
adopt pb1 3 100
lines 10 "$D/src-app.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/develop main && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/develop && git branch -q -m main trunk)
gate
check 0 "$EC" "push base (a): origin/HEAD naming develop is the base, no bad revision ($OUT)"
has "ok (10 lines in 1 files" "$OUT" "push base (a): the diff is measured against origin/develop"
# (a2) a remote main only: origin/main is the base, a local main is not needed.
adopt pb2 3 100
lines 10 "$D/src-app.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/main main && git branch -q -m main trunk)
gate
check 0 "$EC" "push base (a2): origin/main with no local main is the base ($OUT)"
# (b) the key wins over origin/HEAD.
(cd "$D" && git update-ref refs/remotes/origin/develop HEAD && git config --local templatecentral.base origin/develop)
gate
has "ok (0 lines" "$OUT" "push base (b): templatecentral.base is used over origin/main"
(cd "$D" && git config --local --unset templatecentral.base)
# (c) a remote that holds only a feature branch: no base resolves, the gate fails closed and names the fix. An empty diff is never read as nothing changed.
adopt pb3 3 100
lines 10 "$D/src-app.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/feature main && git branch -q -m main trunk)
gate
check 2 "$EC" "push base (c): no resolvable base fails closed ($OUT)"
has "git config templatecentral.base" "$OUT" "push base (c): the message names the fix"
has "none of the templatecentral.base key" "$OUT" "push base (c): the gate stops at the resolver, not at a guessed origin/main"
# (d) the key also wins when a caller passes its own candidate list, so every gate reads one base.
(cd "$D" && git update-ref refs/remotes/origin/develop HEAD && git update-ref refs/remotes/origin/main HEAD && git config --local templatecentral.base origin/develop)
# shellcheck disable=SC1091
OUT=$(cd "$D" && . scripts/lib.sh && resolve_base refs/remotes/origin/main 2>&1)
check "origin/develop" "$OUT" "push base (d): templatecentral.base wins over a caller's candidate list"
(cd "$D" && git config --local --unset templatecentral.base)
# shellcheck disable=SC1091
OUT=$(cd "$D" && . scripts/lib.sh && resolve_base refs/remotes/origin/main 2>&1)
check "origin/main" "$OUT" "push base (d): without the key the caller's candidate list is used"
# (e) a feature branch with an upstream and two pushes: the change is measured against main, never against the branch's own upstream.
adopt pb4 3 100
(cd "$D" && git update-ref refs/remotes/origin/main main && git symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main && git checkout -q -b feature)
lines 10 "$D/src-a.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/feature HEAD && git config branch.feature.remote origin && git config branch.feature.merge refs/heads/feature)
lines 10 "$D/src-b.txt"
commit_all
(cd "$D" && git update-ref refs/remotes/origin/feature HEAD)
lines 10 "$D/src-c.txt"
commit_all
gate
check 0 "$EC" "push base (e): a feature branch with an upstream passes ($OUT)"
has "ok (30 lines in 3 files" "$OUT" "push base (e): the change is measured against main, not the branch's upstream"

echo "seeded-change-size.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
