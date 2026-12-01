#!/usr/bin/env bash
# SessionStart(startup|resume|clear|compact): AGENTS.md is already loaded, so print only what it cannot know.
# Every source: a hook-shim line when a git hook is missing (Python stack only), a line when the checkout sits on a protected branch, and the gate-time note once per session when the gates are over budget (a line says so when gate-budget.sh is missing or crashes). Compact: three invariant lines.
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
input=$(cat)
branch=$(git symbolic-ref --short -q HEAD 2>/dev/null)
case "$branch" in
  main|uat|develop) echo "On protected branch $branch: commits here are blocked; branch off a fresh main before editing." ;;
esac
if printf '%s' "$input" | grep -Eq '"source"[[:space:]]*:[[:space:]]*"compact"'; then
  echo "Never read or write secrets (.env*, secrets/); never commit to main/uat/develop."
  echo "Run the quality gate before declaring a task done."
  echo "Binding invariants and the protected-file list: docs/CONSTITUTION.md."
fi
if [ -f scripts/hook-shim.sh ]; then
  bash scripts/hook-shim.sh check 2>&1 | head -n 3
fi
if [ ! -f .claude/gate-budget.sh ]; then
  echo "gate-budget: .claude/gate-budget.sh is missing; the gate-time note is off. Restore it from version control."
else
  printf '%s' "$input" | bash .claude/gate-budget.sh hook 2>/dev/null
  hook_rc=${PIPESTATUS[1]}
  if [ "$hook_rc" -ne 0 ]; then echo "gate-budget: the gate-time hook exited with status $hook_rc; run bash .claude/gate-budget.sh check."; fi
fi
exit 0
