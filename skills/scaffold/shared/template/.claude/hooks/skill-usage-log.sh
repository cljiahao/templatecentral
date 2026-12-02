#!/usr/bin/env bash
# PostToolUse(Skill): silent, non-blocking skill-usage logger for /skill-audit; log is per-developer (gitignored).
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
# Real JSON parse (a regex misreads values containing `}`): node on TS stacks, python3 on FastAPI.
if command -v node >/dev/null 2>&1; then
  name=$(printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{try{const s=((JSON.parse(b||'{}')||{}).tool_input||{}).skill;if(typeof s==='string')process.stdout.write(s)}catch(e){}})" 2>/dev/null)
elif command -v python3 >/dev/null 2>&1; then
  name=$(printf '%s' "$input" | python3 -I -c "import json,sys
try:
    s=(json.load(sys.stdin).get('tool_input') or {}).get('skill')
except Exception:
    s=None
sys.stdout.write(s if isinstance(s, str) else '')" 2>/dev/null)
else
  exit 0
fi
name=$(printf '%s' "$name" | head -1 | tr -d '\t\r')
[ -z "$name" ] && exit 0
[ -d .claude ] || exit 0
printf '%s\t%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$name" >> .claude/skill-usage.log 2>/dev/null
exit 0
