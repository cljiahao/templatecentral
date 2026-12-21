#!/usr/bin/env bash
# Stop — typecheck + tests; exit 2 (stderr to Claude) forces a fix.
# Block budget: a failing check blocks up to 3 times (a count kept as "<session_id> <n>" in <git-dir>/tc-stop-count, never in the worktree).
# A count from another session, or content that is not 1 to 6 digits, resets to 0; a directory at that path counts as missing and is removed.
# Limit: the file holds one session's count, so two sessions that fail alternately in one repository reset each other's count (each still gets its blocks). An old tc-stop-budget directory is never read and is removed on a pass.
# After the 3rd block the hook exits 0 but prints a line starting UNVERIFIED: on stderr naming the failing check; it never passes silently.
# A passing run (or nothing to check) clears the count. A count that cannot be stored (no git dir, unwritable)
# falls back to stop_hook_active: the first stop blocks, the next stop exits 0 with UNVERIFIED:. Checks always run; the counter never skips them.
# Not caught: any check this hook does not run (pre-push and CI remain the backstop).
# tc-only: nestjs nextjs vite-react
# Code files in the diff run `vitest related` (it follows the module graph); any other file in the diff (config, setup,
# lockfile, data, snapshot, deletion, rename) or more than 50 changed files runs `pnpm test`.
# tc-end
# tc-only: fastapi
# Selection is sound or it is the full suite: when every changed file is a test file, run just those files;
# any other changed file (source, config, fixture, data, deletion, rename) or more than 50 changed files runs all tests.
# tc-end
# Only changes inside the project directory count, even when it is a subdirectory of the repository.
# Inert (nothing runs): root *.md, root LICENSE*/CHANGELOG*, and .md, .png, .jpg, .jpeg, .gif or .ico files under the top-level docs/ directory.
# Fails closed: a missing tool or a run past STOP_GATE_LIMIT seconds (default 270, under the 300 s hook timeout) exits 2 with a message.
# Change detection never fails open: a missing project dir, a missing git, a broken repository or an unreadable index exits 2, not 0.
# Only positive evidence (no .git entry here or in any parent, git itself working) lets the hook exit 0 as "not a repository".
# A GIT_DIR, GIT_WORK_TREE or GIT_INDEX_FILE inherited from the hook environment must not redirect change detection.
_hd=${BASH_SOURCE[0]%/*}; [ "$_hd" = "${BASH_SOURCE[0]}" ] && _hd=.; _hd=$(cd "$_hd" 2>/dev/null && pwd)
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE
active=false; raw=
# The project dir as an absolute path, taken before any cd: the count lives in its git dir whatever the hook's own cwd is.
_proj=${CLAUDE_PROJECT_DIR:-.}; case "$_proj" in /*) ;; *) _proj=$PWD/$_proj ;; esac
# block <label>: a check failed (stderr already says why). Exit 2 while the budget lasts, else exit 0 with UNVERIFIED:.
# The count file holds "<session_id> <n>"; another session's id, a missing file, or anything that is not 1 to 6 digits counts as 0.
block() {
  local label=$1 N=3 gd f sid="" c=0 id=""
  gd=$(git -C "$_proj" rev-parse --absolute-git-dir 2>/dev/null) || gd=
  if [ -n "$gd" ]; then
    f="$gd/tc-stop-count"
    sid=$(tc_session_id 2>/dev/null) || sid=
    sid=${sid:--}
    [ -d "$f" ] && rm -rf "$f" 2>/dev/null
    [ -f "$f" ] && [ -r "$f" ] && read -r id c <"$f"
    [ "$id" = "$sid" ] || c=0
    case "$c" in '' | *[!0-9]* | ???????*) c=0 ;; esac
    c=$((10#$c))
    if [ "$c" -ge "$N" ]; then
      echo "UNVERIFIED: the Stop gate still fails ($label) after $N blocks; this turn ends without a passing check. Pre-push and CI still gate this change." >&2
      exit 0
    fi
    if printf '%s %s\n' "$sid" $((c + 1)) >"$f.tmp" 2>/dev/null && mv -f "$f.tmp" "$f" 2>/dev/null; then
      exit 2
    fi
    rm -f "$f.tmp" 2>/dev/null
  fi
  if [ "$active" = true ]; then
    echo "UNVERIFIED: the Stop gate still fails ($label) and its block count cannot be stored; this turn ends without a passing check. Pre-push and CI still gate this change." >&2
    exit 0
  fi
  exit 2
}
# pass: nothing failed; clear the count (and the directory an older release left at tc-stop-budget) and exit 0.
pass() {
  local gd
  if gd=$(git -C "$_proj" rev-parse --absolute-git-dir 2>/dev/null); then rm -rf "$gd/tc-stop-count" "$gd/tc-stop-budget" 2>/dev/null; fi
  exit 0
}
gate_git_fail() { echo "Stop gate: cannot read changed files ($1); repair the repository or run the checks manually." >&2; block "change detection"; }
PROJ="${CLAUDE_PROJECT_DIR:-.}"
if ! { . "$_hd/lib-stdin.sh" 2>/dev/null && . "$_hd/lib-json.sh" 2>/dev/null && type tc_read_stdin >/dev/null 2>&1 && type tc_tool_field >/dev/null 2>&1 && type tc_hook_meta >/dev/null 2>&1; }; then IFS= read -r -t 5 -n 65536 raw; case "$raw" in *'"stop_hook_active":true'* | *'"stop_hook_active": true'*) active=true ;; esac; echo "stop-checks.sh cannot load its helper libs (lib-stdin.sh, lib-json.sh); repair .claude/hooks or run the checks manually." >&2; block "helper libs"; fi
tc_read_stdin || exit 0
meta=$(tc_hook_meta); active=${meta%% *}
if ! cd "$PROJ" 2>/dev/null; then
  [ -n "${CLAUDE_PROJECT_DIR:-}" ] && gate_git_fail "cannot enter project directory $PROJ"
  exit 0
fi
command -v git >/dev/null 2>&1 || gate_git_fail "git is not on PATH"
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  d=$PWD
  while :; do
    [ -e "$d/.git" ] && gate_git_fail "git rev-parse failed inside a repository"
    [ "$d" = / ] && break
    d=${d%/*}; [ -n "$d" ] || d=/
  done
  exit 0
fi
# Paths relative to the project dir, untracked included; without a HEAD commit, every file.
git rev-parse --verify -q HEAD >/dev/null 2>&1; head_rc=$?
if [ "$head_rc" -eq 0 ]; then
  diff_out=$(git -c core.quotePath=false diff --relative --name-only --no-renames HEAD 2>/dev/null) || gate_git_fail "git diff failed"
  new_out=$(git -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null) || gate_git_fail "git ls-files failed"
  files=$(printf '%s\n%s\n' "$diff_out" "$new_out" | sort -u)
elif [ "$head_rc" -eq 1 ]; then
  all_out=$(git -c core.quotePath=false ls-files --cached --others --exclude-standard 2>/dev/null) || gate_git_fail "git ls-files failed"
  files=$(printf '%s\n' "$all_out" | sort -u)
else
  gate_git_fail "git rev-parse HEAD failed"
fi
[ -n "$files" ] || pass
# tc-only: nestjs nextjs vite-react
# Files named in a vitest config's setupFiles are setup code: changing one can change every test.
setup_files=$(cat vitest.config.* vite.config.* vitest.workspace.* 2>/dev/null | grep -A4 'setupFiles' | grep -oE "['\"][^'\"]+['\"]" | tr -d "'\"" | sed 's|^\./||')
set --
n=0; any=""; cfg=""
# tc-end
# tc-only: fastapi
n=0; src_changed=""; full=""; tests=""
# tc-end
while IFS= read -r f; do
  [ -n "$f" ] || continue
  n=$((n + 1))
  case "$f" in
    */*) case "$f" in docs/*.md|docs/*.png|docs/*.jpg|docs/*.jpeg|docs/*.gif|docs/*.ico) continue ;; esac ;;
    *) case "$f" in *.md|LICENSE*|CHANGELOG*) continue ;; esac ;;
  esac
# tc-only: nestjs nextjs vite-react
  any=1
  case "$f" in
    *.ts|*.tsx|*.mts|*.cts|*.js|*.jsx|*.mjs|*.cjs) ;;
    *) cfg=1; continue ;;
  esac
  case "${f##*/}" in
    vitest.*|vite.config.*) cfg=1; continue ;;
  esac
  case "$f" in
    test/setup.*|*/test/setup.*) cfg=1; continue ;;
    # Any root-level *.config.* file (next, playwright, eslint, postcss, ...) can change how every test builds or runs.
    */*) ;;
    *.config.*) cfg=1; continue ;;
  esac
  if [ -n "$setup_files" ] && printf '%s\n' "$setup_files" | grep -qxF "$f"; then cfg=1; continue; fi
  # A deleted code file has nothing to relate to: run everything.
  # "./" keeps a name that starts with "-" from being read as an option.
  if [ -f "$f" ]; then set -- "$@" "./$f"; else cfg=1; fi
# tc-end
# tc-only: fastapi
  case "$f" in
    test/*|tests/*|src/tests/*)
      case "${f##*/}" in
        # A deleted test-pattern file may be a helper other tests import: run everything.
        test_*.py|*_test.py) if [ -f "$f" ]; then tests="$tests
./$f"; else full=1; fi; continue ;;
      esac ;;
  esac
  src_changed=1; full=1
# tc-end
done <<EOF2
$files
EOF2
# tc-only: nestjs nextjs vite-react
[ "$n" -gt 50 ] && { any=1; cfg=1; }
[ -n "$any" ] || pass
# tc-end
# tc-only: fastapi
[ "$n" -gt 50 ] && { src_changed=1; full=1; }
[ -n "$tests$full" ] || pass
[ -f .venv/bin/activate ] && . .venv/bin/activate
# tc-end
LIMIT=${STOP_GATE_LIMIT:-270}
DEADLINE=$(( $(date +%s) + LIMIT ))
OUT=$(mktemp "${TMPDIR:-/tmp}/stopgate.XXXXXX") || { echo "Stop gate: cannot create a temporary file" >&2; block "temporary file"; }
CHILD=; WATCH=; p=
trap 'for p in $CHILD $WATCH; do kill -KILL -- "-$p" 2>/dev/null; done; rm -f "$OUT" "$OUT.timeout"' EXIT
trap 'exit 143' TERM
trap 'exit 130' INT
# run <cmd...>: stdin closed, own process group, killed when the shared deadline passes. Sets EC (124 = timeout) and OUTPUT.
run() {
  local left=$(( DEADLINE - $(date +%s) ))
  rm -f "$OUT.timeout"
  if [ "$left" -le 0 ]; then EC=124; OUTPUT=""; return 0; fi
  set -m
  { "$@" </dev/null >"$OUT" 2>&1 & CHILD=$!; } 2>/dev/null
  { ( sleep "$left"; : >"$OUT.timeout"; kill -TERM -- "-$CHILD"; sleep 2; kill -KILL -- "-$CHILD" ) >/dev/null 2>&1 & WATCH=$!; } 2>/dev/null
  set +m
  { wait "$CHILD"; EC=$?; } 2>/dev/null
  kill -KILL -- "-$WATCH" 2>/dev/null; wait "$WATCH" 2>/dev/null
  kill -KILL -- "-$CHILD" 2>/dev/null
  CHILD=; WATCH=
  if [ -f "$OUT.timeout" ]; then EC=124; fi
  OUTPUT=$(cat "$OUT" 2>/dev/null)
  return 0
}
# cap <chars>: lines cut to 200 chars; over budget keeps the first lines and the last ones (a runner's summary), with the dropped count between.
cap() { LC_ALL=C awk -v cap="$1" 'function ucut(s, n) { if (length(s) <= n) return s; s = substr(s, 1, n); sub(/[\300-\337]$/, "", s); sub(/[\340-\357][\200-\277]?$/, "", s); sub(/[\360-\367]([\200-\277]([\200-\277])?)?$/, "", s); return s } { L[NR] = ucut($0, 200); T += length(L[NR]) + 1 } END { if (T <= cap) { for (i = 1; i <= NR; i++) print L[i]; exit } room = cap - 40; hb = int(room / 2); for (h = 0; h < NR && hl + length(L[h + 1]) + 1 <= hb; h++) hl += length(L[h + 1]) + 1; for (t = 0; NR - t > h && tl + length(L[NR - t]) + 1 <= room - hl; t++) tl += length(L[NR - t]) + 1; for (i = 1; i <= h; i++) print L[i]; printf "... %d more lines not shown\n", NR - h - t; for (i = NR - t + 1; i <= NR; i++) print L[i] }'; }
# fail <label>: report a failed or timed-out step and block.
fail() {
  if [ "$EC" -eq 124 ]; then echo "Stop gate timed out after ${LIMIT}s while running $1; run it manually (pre-push and CI still gate this change)." >&2
  else printf '%s\n' "$OUTPUT" | cap 1900 >&2; fi
  block "$1"
}
# probe <label> <message> <cmd...>: version probe under the shared deadline; a timeout reports like any step, a failure prints the message.
probe() {
  local label=$1 msg=$2
  shift 2
  run "$@"
  [ "$EC" -eq 124 ] && fail "$label"
  [ "$EC" -eq 0 ] || { echo "$msg" >&2; block "$label"; }
}
# tc-only: nestjs nextjs vite-react
command -v pnpm >/dev/null 2>&1 || { echo "Stop gate cannot run: pnpm is unavailable; install it (corepack enable)." >&2; block pnpm; }
probe "tsc --version" "Stop gate cannot run: tsc is unavailable (pnpm exec tsc); run pnpm install." pnpm exec tsc --version
run pnpm exec tsc --noEmit --incremental
[ "$EC" -eq 0 ] || fail tsc
if [ -z "$cfg" ]; then
  probe "vitest --version" "Stop gate cannot run: vitest is unavailable (pnpm exec vitest); run pnpm install." pnpm exec vitest --version
  run pnpm exec vitest related --run "$@"
  # A related run that selects no test never passes silently: fall back to the full suite.
  if [ "$EC" -ne 0 ] && printf '%s' "$OUTPUT" | grep -qi "no test files found"; then cfg=1; fi
fi
[ -z "$cfg" ] || run pnpm test
[ "$EC" -eq 0 ] || fail tests
# tc-end
# tc-only: fastapi
probe "pytest --version" "Stop gate cannot run: pytest is unavailable (python -m pytest); install the dev dependencies." python -m pytest --version
if [ -n "$src_changed" ]; then
  probe "pyright --version" "Stop gate cannot run: pyright is unavailable (python -m pyright); install the dev dependencies." python -I -m pyright --version
  run python -I -m pyright src/
  [ "$EC" -eq 0 ] || fail pyright
fi
if [ -n "$full" ]; then
  # The folders come from py-test-dirs.sh (test/, tests/, src/tests/), the list the lint step and CI use. Without the helper, or when it refuses, the same closed list is checked here and pytest takes the folders that exist.
  tdirs=$(bash scripts/py-test-dirs.sh 2>/dev/null) || {
    tdirs=""
    for d in test tests src/tests; do [ -d "$d" ] && tdirs="$tdirs $d"; done
    tdirs=${tdirs# }
  }
  # shellcheck disable=SC2086
  run python -m pytest -q $tdirs
  # With no test/, tests/ or src/tests/ directory pytest uses the configured testpaths; collecting nothing there is a failure, not a pass.
  if [ "$EC" -eq 5 ]; then echo "Stop gate: pytest collected no tests (no test/, tests/ or src/tests/ directory and no testpaths); add tests or configure testpaths." >&2; block pytest; fi
else
  set --
  while IFS= read -r t; do [ -n "$t" ] && set -- "$@" "$t"; done <<EOF2
$(printf '%s\n' "$tests" | sort -u)
EOF2
  run python -m pytest -q "$@"
  # 5 = nothing collected; fine for a test-files-only run, never for the full suite.
  [ "$EC" -eq 5 ] && EC=0
fi
[ "$EC" -eq 0 ] || fail pytest
# tc-end
pass
