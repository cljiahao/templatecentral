# shellcheck shell=bash
# Sourced by the seeded hooks (not run on its own): reads fields of the JSON payload in $input with the stack's JSON runtime (node or python3).
# tc_tool_field <key>...: prints the first non-empty tool_input value among the keys. Returns 3 when the payload does not parse or is not an object or has a tool_input that is not one, and any other
# non-zero status when the runtime is missing or crashed. An empty payload is an empty object.
input=${input-}
tc_tool_field() {
# tc-only: nestjs nextjs vite-react
  printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{try{const o=JSON.parse(b.trim()||'{}');if(!o||typeof o!=='object'||Array.isArray(o)){process.exitCode=3;return}if(o.tool_input&&typeof o.tool_input!=='object'){process.exitCode=3;return}const t=o.tool_input||{};for(const k of process.argv.slice(1))if(t[k]){process.stdout.write(String(t[k]));return}}catch(e){process.exitCode=3}})" "$@" 2>/dev/null
# tc-end
# tc-only: fastapi
  printf '%s' "$input" | python3 -I -c "import json,sys
try:
    s=sys.stdin.read(); o=json.loads(s) if s.strip() else {}
except Exception:
    sys.exit(3)
if not isinstance(o,dict): sys.exit(3)
t=o.get('tool_input') or {}
if not isinstance(t,dict): sys.exit(3)
for k in sys.argv[1:]:
    if t.get(k):
        sys.stdout.write(str(t[k])); break" "$@" 2>/dev/null
# tc-end
}
# tc_hook_meta: prints "<true|false> <agent_type>" (stop_hook_active is true only for the JSON value true); "false " when the payload does not parse or the runtime is missing.
tc_hook_meta() {
# tc-only: nestjs nextjs vite-react
  printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{try{const d=JSON.parse(b||'{}');process.stdout.write((d.stop_hook_active===true?'true':'false')+' '+String(d.agent_type||''))}catch(e){process.stdout.write('false ')}})" 2>/dev/null
# tc-end
# tc-only: fastapi
  printf '%s' "$input" | python3 -I -c "import json,sys
try:
    d=json.loads(sys.stdin.read() or '{}'); print(('true' if d.get('stop_hook_active') is True else 'false')+' '+str(d.get('agent_type') or ''))
except Exception: print('false ')" 2>/dev/null
# tc-end
}
# tc_session_id: prints the payload's session_id reduced to letters, digits, _ and - (at most 64 characters); empty when absent or the payload does not parse.
tc_session_id() {
# tc-only: nestjs nextjs vite-react
  printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{try{const d=JSON.parse(b||'{}');process.stdout.write(String(d.session_id||'').replace(/[^A-Za-z0-9_-]/g,'').slice(0,64))}catch(e){}})" 2>/dev/null
# tc-end
# tc-only: fastapi
  printf '%s' "$input" | python3 -I -c "import json,re,sys
try:
    d=json.loads(sys.stdin.read() or '{}'); sys.stdout.write(re.sub(r'[^A-Za-z0-9_-]','',str(d.get('session_id') or ''))[:64])
except Exception: pass" 2>/dev/null
# tc-end
}
