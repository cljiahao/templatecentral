# shellcheck shell=bash
# Sourced by the seeded hooks (not run on its own): reads fields of the JSON payload in $input with python3.
# tc_tool_field <key>...: prints the first non-empty tool_input value among the keys. Returns 3 when the payload does not parse or is not an object or has a tool_input that is not one, and any other
# non-zero status when python3 is missing or crashed. An empty payload is an empty object.
input=${input-}
tc_tool_field() {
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
}
# tc_hook_meta: prints "<true|false> <agent_type>" (stop_hook_active is true only for the JSON value true); "false " when the payload does not parse or python3 is missing.
tc_hook_meta() {
  printf '%s' "$input" | python3 -I -c "import json,sys
try:
    d=json.loads(sys.stdin.read() or '{}'); print(('true' if d.get('stop_hook_active') is True else 'false')+' '+str(d.get('agent_type') or ''))
except Exception: print('false ')" 2>/dev/null
}
