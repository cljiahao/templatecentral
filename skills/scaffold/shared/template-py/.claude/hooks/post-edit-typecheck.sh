#!/usr/bin/env bash
# PostToolUse(Edit|Write): fast type feedback, never blocks; errors reach Claude via additionalContext.
# A typecheck that cannot run (pyright missing or broken, a crash with no output) is reported the same way, never passed silently.
# This hook is only fast feedback: the pre-commit and CI type checks are the gate, and they fail when pyright cannot run.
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
file=$(printf '%s' "$input" | python3 -I -c "import json,sys
try:
    ti=json.load(sys.stdin).get('tool_input') or {}
    print(ti.get('file_path') or ti.get('path') or '')
except Exception:
    print('')" 2>/dev/null)
case "$file" in *.py|*.pyi) ;; *) exit 0 ;; esac
[ -f .venv/bin/activate ] && . .venv/bin/activate
# Own deadline (TYPECHECK_LIMIT seconds, default 45, under the 60 s settings timeout); a timeout is reported, never blocking.
LIMIT=${TYPECHECK_LIMIT:-45}
DEADLINE=$(( $(date +%s) + LIMIT ))
OUT=$(mktemp "${TMPDIR:-/tmp}/typecheck.XXXXXX") || exit 0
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
# notice <text>: tell the agent the typecheck gave no result and why, then exit without blocking.
notice() {
  python3 -I -c 'import json,sys; print(json.dumps({"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":("The type check did not run for this edit, so its result is unknown: "+sys.argv[1])[:2000]}}))' "$1" 2>/dev/null
  exit 0
}
# timed_out: tell the agent the typecheck produced no result, then exit without blocking.
timed_out() {
  python3 -I -c 'import json,sys; print(json.dumps({"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"pyright timed out after "+sys.argv[1]+"s: no type result for this edit; run it manually."}}))' "$LIMIT" 2>/dev/null
  exit 0
}
run python -I -m pyright --version
[ "$EC" -eq 124 ] && timed_out
[ "$EC" -eq 0 ] || notice "python -m pyright --version failed (exit $EC): $(printf '%s' "$OUTPUT" | head -n 1 | cut -c1-200). Install pyright in the project's environment (pip install -r requirements-dev.txt)."
run python -I -m pyright src/
[ "$EC" -eq 124 ] && timed_out
[ "$EC" -eq 0 ] && exit 0
out=$OUTPUT
[ -n "$out" ] || notice "pyright src/ exited $EC with no output; run it manually."
# cap <bytes>: keep leading lines (each cut to 200 bytes on a UTF-8 boundary) within the budget, then count the dropped ones.
cap() { LC_ALL=C awk -v cap="$1" 'function ucut(s, n) { if (length(s) <= n) return s; s = substr(s, 1, n); sub(/[\300-\337]$/, "", s); sub(/[\340-\357][\200-\277]?$/, "", s); sub(/[\360-\367]([\200-\277]([\200-\277])?)?$/, "", s); return s } { l = ucut($0, 200); if (len + length(l) + 1 > cap) { drop++; next } print l; len += length(l) + 1 } END { if (drop) printf "... %d more lines not shown\n", drop }'; }
errs=$(printf '%s\n' "$out" | grep -E ' - error' | cap 1700)
[ -n "$errs" ] || errs=$(printf '%s\n' "$out" | cap 1700)
[ -n "$errs" ] || notice "pyright src/ exited $EC with no readable output; run it manually."
python3 -I -c 'import json,sys,os; print(json.dumps({"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":("pyright reports type errors after this edit — fix them before moving on:\n"+os.fsencode(sys.argv[1]).decode("utf-8","replace"))[:2000]}}))' "$errs" 2>/dev/null
exit 0
