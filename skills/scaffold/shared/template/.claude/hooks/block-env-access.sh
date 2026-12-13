#!/usr/bin/env bash
# PreToolUse(Bash) — best-effort tripwire that stops an agent reading or writing a secret env file from the shell. Exit 2 = block.
# Read deny rules gate only the Read tool; this covers a plain shell command. The user creates and edits `.env` themself.
# Blocked: any word of the command whose file name is `.env`, `.env.<anything>` or `.envrc` (any directory, quoted or not, also as the value of
# --flag=… or of=…, after a redirect, or as a cp/mv/ln/tee/touch target). Writes are refused even when the file does not exist yet, so `cp .env.example .env` is refused.
# Always allowed: .env.example, .env.sample, .env.template, .env.default, .env.defaults, and any name that only contains ".env" inside a longer name (process.env, dotenv, .envelope).
# Allowed verbs: a segment that starts with ls, stat, test, [ or [[ and has no redirect may name a secret file, since it does not read it.
# Documented limits, deliberately not caught: variable or glob indirection (f=.e"nv"; cat $f, cat .en?), eval or decoded commands, interpreters that open the file
# (python -c, node -e), tools that load .env themselves (dotenv, docker compose), a symlink with another name.
# Over-blocks by design: a command that only mentions a secret env file in text (an echo or a commit message) is refused too; rephrase it or use .env.example.
# Bad JSON, an empty or blank payload, a payload with no Bash command, a missing interpreter and a payload that does not arrive complete all block. Stdin is read by lib-stdin.sh and parsed by lib-json.sh.
_hd=${BASH_SOURCE[0]%/*}; [ "$_hd" = "${BASH_SOURCE[0]}" ] && _hd=.; _hd=$(cd "$_hd" 2>/dev/null && pwd)
# shellcheck source=/dev/null
. "$_hd/lib-stdin.sh" 2>/dev/null && . "$_hd/lib-json.sh" 2>/dev/null
_lrc=$?
if [ "$_lrc" -ne 0 ] || ! type tc_read_stdin >/dev/null 2>&1 || ! type tc_tool_field >/dev/null 2>&1; then echo "BLOCKED: block-env-access.sh cannot load its helper libs (lib-stdin.sh, lib-json.sh) — refusing." >&2; exit 2; fi
tc_read_stdin || { if [ "$TC_STDIN_ERR" = nul ]; then echo "BLOCKED: block-env-access.sh got a NUL byte in its input — refusing." >&2; else echo "BLOCKED: block-env-access.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $TC_STDIN_CAP s) — refusing." >&2; fi; exit 2; }
cmd=$(tc_tool_field command); _prc=$?
[ "$_prc" -eq 3 ] && { echo "BLOCKED: block-env-access.sh could not parse its hook input as JSON — refusing the command." >&2; exit 2; }
[ "$_prc" -ne 0 ] && { echo "BLOCKED: block-env-access.sh needs its JSON interpreter (node or python3) and it is missing or failed — refusing the command." >&2; exit 2; }
[ -z "$cmd" ] && { echo "BLOCKED: block-env-access.sh got no Bash command in its hook input (empty or incomplete payload) — refusing." >&2; exit 2; }
deny() { echo "BLOCKED: '${1:0:40}' is a secret env file; agents never read or write it. Ask the user to edit .env themself; use .env.example for placeholders." >&2; exit 2; }
segs=${cmd//[;|&()\`]/$'\n'}
# Segments split at ; | & ( ) ` and newlines; inside a segment quotes and backslashes are dropped and the shell punctuation < > = { } , becomes a space.
while IFS= read -r seg; do
  seg=${seg//[\"\'\\]/}
  redir=0; case "$seg" in *'<'* | *'>'*) redir=1 ;; esac
  seg=${seg//[<>=\{\},]/ }
  set -f
  # shellcheck disable=SC2086
  set -- $seg
  set +f
  verb=''
  for w in "$@"; do
    case "$w" in env | command | exec | sudo | nohup) continue ;; esac
    verb=$w; break
  done
  [ "$redir" -eq 0 ] && case "$verb" in ls | stat | test | '[' | '[[') continue ;; esac
  for w in "$@"; do
    b=${w##*/}
    b=$(printf '%s' "$b" | tr '[:upper:]' '[:lower:]')
    case "$b" in
      .env.example | .env.sample | .env.template | .env.default | .env.defaults) continue ;;
      .env | .env.* | .envrc | .envrc.*) deny "$w" ;;
    esac
  done
done <<EOT
$segs
EOT
exit 0
