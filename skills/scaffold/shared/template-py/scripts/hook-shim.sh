#!/usr/bin/env bash
# Git-hook install and shim check for the Python stack.
# Why: `lefthook install` writes hook files that name this virtual environment by absolute path. When the folder moves or the environment is recreated, that path points nowhere, and the stock shim then prints "Can't find lefthook in PATH" and exits 0, so commits and pushes pass with no gate. This script changes that last fallback to refuse with a repair message.
# Usage: bash scripts/hook-shim.sh install   run lefthook install from .venv (or PATH), then make every hook refuse when its runner is missing
#        bash scripts/hook-shim.sh check     list hooks that are missing or unsafe; re-apply the refusal when a plain lefthook install replaced it. Exit 1 on a missing hook or an unknown shim shape.
# check runs first in pre-commit and pre-push, and from the session-start hook, which only prints the result.
# Limits: a hook that never runs (the .git/hooks file deleted, core.hooksPath changed, git commit --no-verify) cannot run this check; the session-start line, block-no-verify.sh and CI cover those.
set -uo pipefail

REPAIR="bash scripts/hook-shim.sh install"
MARK='templatecentral: lefthook not found, hook refused'

cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "hook-shim: cannot enter the project folder." >&2; exit 1; }
git rev-parse --show-toplevel > /dev/null 2>&1 || { echo "hook-shim: not a git repository; run git init, then: $REPAIR" >&2; exit 1; }
hooks_dir=$(git rev-parse --path-format=absolute --git-path hooks 2> /dev/null) || { echo "hook-shim: git cannot name the hooks folder." >&2; exit 1; }

# Hooks the project's lefthook.yml defines at the top level.
wanted_hooks() {
  [ -f lefthook.yml ] || return 0
  awk '/^(pre-commit|commit-msg|pre-push):/ { sub(/:.*/, ""); print }' lefthook.yml
}

# patch <file>: 0 = refusal in place (already or now), 1 = shape not recognised. Replaces only the stock fallback line, by exact match.
patch() {
  local f=$1 tmp
  if grep -qF "$MARK" "$f"; then return 0; fi
  grep -qxF '      echo "Can'"'"'t find lefthook in PATH"' "$f" || grep -qxF '    echo "Can'"'"'t find lefthook in PATH"' "$f" || return 1
  tmp=$(mktemp "${TMPDIR:-/tmp}/hookshim.XXXXXX") || return 1
  if ! awk -v mark="$MARK" -v repair="$REPAIR" '
    /^[ \t]*echo "Can.t find lefthook in PATH"[ \t]*$/ {
      match($0, /^[ \t]*/); ind = substr($0, 1, RLENGTH)
      print ind "echo \"" mark "; run: " repair "\" >&2"
      print ind "exit 1"
      n++; next }
    { print }
    END { exit (n >= 1 ? 0 : 1) }' "$f" > "$tmp"; then
    rm -f "$tmp"; return 1
  fi
  cat "$tmp" > "$f"
  rm -f "$tmp"
  grep -qF "$MARK" "$f"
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
      if ! grep -qF "$MARK" "$hooks_dir/$h"; then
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
