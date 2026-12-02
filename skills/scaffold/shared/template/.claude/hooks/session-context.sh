#!/usr/bin/env bash
# SessionStart(startup|resume|clear|compact): AGENTS.md is already loaded, so print only what it cannot know.
# Every source: one line that joins the protected-branch warning and the first hook-shim problem (Python stack only), and the gate-time note once per session when the gates are over budget (a line says so when gate-budget.sh is missing or crashes). Compact: three invariant lines.
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
# Bounded stdin: read in 64 KiB chunks, each waiting at most 5 s, so a hook started without a writer exits instead of hanging and a big payload is not cut by a slow pipe.
# A timed-out read returns above 128 on bash 4 and later; bash 3.2 returns 1, so the elapsed time decides there.
# A chunk read that returns status 0 but short means a raw NUL byte ended it, so the payload is incomplete. The C locale makes -n and ${#} count bytes on every bash.
_lcs=${LC_ALL+x}; _lcv=${LC_ALL-}; LC_ALL=C; input=''; _t0=$SECONDS
while :; do
  _c0=$SECONDS; IFS= read -r -d '' -t 5 -n 65536 _chunk; _rc=$?; input+=$_chunk
  if [ "$_rc" -ne 0 ]; then { [ "$_rc" -gt 128 ] || [ $((SECONDS - _c0)) -ge 5 ]; } && exit 0; break; fi
  [ ${#_chunk} -lt 65536 ] && exit 0
  [ $((SECONDS - _t0)) -ge 60 ] && exit 0
done
if [ -n "$_lcs" ]; then LC_ALL=$_lcv; else unset LC_ALL; fi
branch=$(git symbolic-ref --short -q HEAD 2>/dev/null)
line=""
case "$branch" in
  main|uat|develop) line="On protected branch $branch: commits here are blocked; branch off a fresh main before editing." ;;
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
if [ ! -f .claude/gate-budget.sh ]; then
  echo "gate-budget: .claude/gate-budget.sh is missing; the gate-time note is off. Restore it from version control."
else
  printf '%s' "$input" | bash .claude/gate-budget.sh hook 2>/dev/null
  hook_rc=${PIPESTATUS[1]}
  if [ "$hook_rc" -ne 0 ]; then echo "gate-budget: the gate-time hook exited with status $hook_rc; run bash .claude/gate-budget.sh check."; fi
fi
exit 0
