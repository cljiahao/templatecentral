#!/usr/bin/env bash
# SessionStart(startup|resume|clear|compact): AGENTS.md is already loaded, so print only what it cannot know.
# Every source: one line that joins the protected-branch warning and the first hook-shim problem (Python stack only). Compact: three invariant lines.
_hd=${BASH_SOURCE[0]%/*}; [ "$_hd" = "${BASH_SOURCE[0]}" ] && _hd=.; _hd=$(cd "$_hd" 2>/dev/null && pwd)
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
. "$_hd/lib-stdin.sh" 2>/dev/null || exit 0
input=""
tc_read_stdin || exit 0
branch=$(git symbolic-ref --short -q HEAD 2>/dev/null)
line=""
case "$branch" in
  main|uat|develop) line="On protected branch $branch: the hook blocks a force-push or delete here but not a commit; CI gates and the host's branch protection guard the rest; branch off a fresh main before editing." ;;
esac
if [ -f scripts/hook-shim.sh ]; then
  shim=$(bash scripts/hook-shim.sh check 2>&1)
  line="$line${line:+ }${shim%%$'\n'*}"
fi
if [ -n "$line" ]; then echo "$line"; fi
if printf '%s' "$input" | grep -Eq '"source"[[:space:]]*:[[:space:]]*"compact"'; then
  echo "Never read or write secrets (.env*, secrets/); never commit to main/uat/develop."
  echo "Run the quality gate before declaring a task done."
  echo "Binding invariants and the protected-file list: docs/CONSTITUTION.md."
fi
exit 0
