#!/usr/bin/env bash
# Git-hook install and shim check for the Python stack.
# Why: `lefthook install` writes hook files that name this virtual environment by absolute path. When the folder moves or the environment is recreated, that path points nowhere, and the stock shim then prints "Can't find lefthook in PATH" and exits 0, so commits and pushes pass with no gate. This script changes that last fallback to refuse with a repair message.
# Usage: bash scripts/hook-shim.sh install   run lefthook install from .venv (or PATH), then make every hook refuse when its runner is missing
#        bash scripts/hook-shim.sh check     list hooks that are missing or unsafe; re-apply the refusal when a plain lefthook install replaced it. A refusal an older release wrote is left as it is. Exit 1 on a missing hook, an unknown shim shape or a hook that is not executable.
# check runs first in pre-commit and pre-push, and from the session-start hook, which only prints the result.
# Limits: a hook that never runs (the .git/hooks file deleted, core.hooksPath changed, git commit --no-verify) cannot run this check; the session-start line, block-no-verify.sh and CI cover those.
set -uo pipefail

REPAIR="bash scripts/hook-shim.sh install"
MARK='protostar: lefthook not found, hook refused'
# The line an older release wrote. It refuses just as well, so check leaves it: all branches of a clone share the git hooks, and a branch with the older script does not know the new line. install writes the new line.
OLD_MARK='templatecentral: lefthook not found, hook refused'

cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "hook-shim: cannot enter the project folder." >&2; exit 1; }
git rev-parse --show-toplevel > /dev/null 2>&1 || { echo "hook-shim: not a git repository; run git init, then: $REPAIR" >&2; exit 1; }
hooks_dir=$(git rev-parse --path-format=absolute --git-path hooks 2> /dev/null) || { echo "hook-shim: git cannot name the hooks folder." >&2; exit 1; }

# Hooks the project's lefthook.yml defines at the top level.
wanted_hooks() {
  [ -f lefthook.yml ] || return 0
  awk '/^(pre-commit|commit-msg|pre-push):/ { sub(/:.*/, ""); print }' lefthook.yml
}

# shim_state <file>: prints ok, old, stock or bad.
#   ok    no stock fail-open fallback line, and the refusal is in the fallback position: an `else` line, then the echo of the marker to stderr, then `exit 1`, then `fi`. The marker anywhere else (a comment, dead code) does not count.
#   old   as ok, with the older marker
#   stock the stock fallback line (echo "Can't find lefthook in PATH") is present, whatever else the file holds
#   bad   anything else, including a file that cannot be read
shim_state() {
  awk -v want="echo \"$MARK; run: $REPAIR\" >&2" -v was="echo \"$OLD_MARK; run: $REPAIR\" >&2" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s); return s }
    { t[NR] = trim($0) }
    END {
      for (i = 1; i <= NR; i++) if (t[i] == "echo \"Can\047t find lefthook in PATH\"") stock++
      for (i = 2; i + 2 <= NR; i++) if ((t[i] == want || t[i] == was) && t[i - 1] == "else" && t[i + 1] == "exit 1" && t[i + 2] == "fi") { good++; if (t[i] == was) older++ }
      print (stock > 0 ? "stock" : (older > 0 ? "old" : (good > 0 ? "ok" : "bad")))
    }' "$1" 2> /dev/null || printf 'bad\n'
}

# patch <file>: 0 = the refusal is in place (already, or now), 1 = not recognised or not writable. Replaces only the stock fallback line or the older refusal line, by exact match, through a temp file in the hook folder and a rename.
patch() {
  local f=$1 tmp st
  st=$(shim_state "$f")
  if [ "$st" = ok ]; then return 0; fi
  [ "$st" = stock ] || [ "$st" = old ] || return 1
  tmp=$(mktemp "$f.XXXXXX") || return 1
  if ! cp -p "$f" "$tmp" || ! awk -v mark="$MARK" -v repair="$REPAIR" -v was="echo \"$OLD_MARK; run: $REPAIR\" >&2" '
    { s = $0; sub(/^[ \t]+/, "", s); sub(/[ \t\r]+$/, "", s) }
    s == was { match($0, /^[ \t]*/); print substr($0, 1, RLENGTH) "echo \"" mark "; run: " repair "\" >&2"; next }
    /^[ \t]*echo "Can.t find lefthook in PATH"[ \t]*$/ {
      match($0, /^[ \t]*/); ind = substr($0, 1, RLENGTH)
      print ind "echo \"" mark "; run: " repair "\" >&2"
      print ind "exit 1"
      next }
    { print }' "$f" > "$tmp"; then
    rm -f "$tmp"; return 1
  fi
  if ! mv -f "$tmp" "$f"; then rm -f "$tmp"; return 1; fi
  [ "$(shim_state "$f")" = ok ]
}

find_lefthook() {
  if [ -x .venv/bin/lefthook ]; then printf '%s\n' "$PWD/.venv/bin/lefthook"; return 0; fi
  command -v lefthook 2> /dev/null
}

mode=${1:-}
case "$mode" in
  install)
    lh=$(find_lefthook) || { echo "hook-shim: lefthook not found; create the environment (python3 -m venv .venv, then .venv/bin/pip install -r requirements-dev.txt), then run: $REPAIR" >&2; exit 1; }
    "$lh" install || { echo "hook-shim: lefthook install failed; fix the error above, then run: $REPAIR" >&2; exit 1; }
    rc=0
    for h in $(wanted_hooks); do
      if [ ! -f "$hooks_dir/$h" ]; then echo "hook-shim: $hooks_dir/$h was not written; run: $REPAIR" >&2; rc=1; continue; fi
      patch "$hooks_dir/$h" || { echo "hook-shim: $h has a shape this script does not know (lefthook changed its hook file); update scripts/hook-shim.sh" >&2; rc=1; }
    done
    [ "$rc" -eq 0 ] && echo "hook-shim: hooks installed; a missing lefthook now refuses the commit or push."
    exit "$rc"
    ;;
  check)
    rc=0
    for h in $(wanted_hooks); do
      if [ ! -f "$hooks_dir/$h" ]; then echo "hook-shim: git hook $h is missing, so commits and pushes run no gate; run: $REPAIR" >&2; rc=1; continue; fi
      st=$(shim_state "$hooks_dir/$h")
      if [ "$st" != ok ] && [ "$st" != old ]; then
        patch "$hooks_dir/$h" || { echo "hook-shim: git hook $h has a shape this script does not know; run: $REPAIR" >&2; rc=1; continue; }
        echo "hook-shim: re-applied the refusal to git hook $h (lefthook install had replaced it)." >&2
      fi
      [ -x "$hooks_dir/$h" ] || { echo "hook-shim: git hook $h is not executable; run: $REPAIR" >&2; rc=1; }
    done
    exit "$rc"
    ;;
  *)
    echo "usage: bash scripts/hook-shim.sh install|check" >&2
    exit 2
    ;;
esac
