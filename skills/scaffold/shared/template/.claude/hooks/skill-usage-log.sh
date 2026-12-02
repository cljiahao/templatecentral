#!/usr/bin/env bash
# PostToolUse(Skill): silent, non-blocking skill-usage logger for /skill-audit; log is per-developer (gitignored).
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
# Bounded stdin: wait at most 5 s for the whole payload, so a hook started without a writer exits instead of hanging.
# Status 0 means a raw NUL byte ended the read before EOF, so the payload is incomplete.
_t0=$SECONDS; IFS= read -r -d '' -t 5 input; _rc=$?
[ $((SECONDS - _t0)) -ge 5 ] && exit 0
[ "$_rc" -eq 0 ] && exit 0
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
