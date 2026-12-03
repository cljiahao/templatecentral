#!/usr/bin/env bash
# PreToolUse(Bash) — block the accidental ways an agent weakens the git-hook layer. Exit 2 = block.
# Blocked in a Bash command: git commit/push with --no-verify, git commit with -n (also in a cluster such as -an), git -c core.hooksPath=… or
# git config core.hooksPath, and LEFTHOOK=0 / LEFTHOOK_SKIP= / LEFTHOOK_EXCLUDE= as an env prefix (also after env or export).
# Documented limits, deliberately not caught: quoted text is dropped before the check (so a quoted flag or core.hooksPath passes, and so does a commit message that
# mentions --no-verify); obfuscation, variables, aliases, eval, sh -c and subshells; any other tool or an edit made outside the agent.
# Not parsed: a heredoc body or a trailing # comment that mentions --no-verify or -n (unquoted) may be refused falsely.
# Also blocked by design: any git command that names core.hooksPath, even a read; echo LEFTHOOK=0 passes.
# Bad JSON on stdin passes; a missing interpreter blocks.
# Bounded stdin: read in 64 KiB chunks, each waiting at most 5 s, so a hook started without a writer exits instead of hanging and a big payload is not cut by a slow pipe.
# A timed-out read returns above 128 on bash 4 and later; bash 3.2 returns 1, so the elapsed time decides there.
# A chunk read that returns status 0 but short means a raw NUL byte ended it, so the payload is incomplete. The C locale makes -n and ${#} count bytes on every bash.
# The whole read is capped at 60 s; TC_HOOK_INPUT_CAP_S (1 to 59) lowers the cap for tests and nothing raises it. Bash 3.2 (macOS) reads a few MiB per second,
# so a payload too big to arrive within the cap is blocked, never passed; the bash 3.2 path is tested on macOS only.
_cap=60; case "${TC_HOOK_INPUT_CAP_S-}" in [1-9] | [1-5][0-9]) _cap=$TC_HOOK_INPUT_CAP_S ;; esac
_lcs=${LC_ALL+x}; _lcv=${LC_ALL-}; LC_ALL=C; input=''; _t0=$SECONDS
while :; do
  _c0=$SECONDS; IFS= read -r -d '' -t 5 -n 65536 _chunk; _rc=$?; input+=$_chunk
  if [ "$_rc" -ne 0 ]; then { [ "$_rc" -gt 128 ] || [ $((SECONDS - _c0)) -ge 5 ]; } && { echo "BLOCKED: block-no-verify.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $_cap s) — refusing." >&2; exit 2; }; break; fi
  [ ${#_chunk} -lt 65536 ] && { echo "BLOCKED: block-no-verify.sh got a NUL byte in its input — refusing." >&2; exit 2; }
  [ $((SECONDS - _t0)) -ge "$_cap" ] && { echo "BLOCKED: block-no-verify.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $_cap s) — refusing." >&2; exit 2; }
done
if [ -n "$_lcs" ]; then LC_ALL=$_lcv; else unset LC_ALL; fi
cmd=$(printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{let o={};try{o=JSON.parse(b||'{}')}catch(e){}if(!o||typeof o!=='object')o={};const t=o.tool_input&&typeof o.tool_input==='object'?o.tool_input:{};process.stdout.write(String(t.command||''))})" 2>/dev/null) || { echo "BLOCKED: block-no-verify.sh needs node to read the hook input and node is missing or failed — refusing the command." >&2; exit 2; }
[ -z "$cmd" ] && exit 0
c=$(printf '%s' "$cmd" | tr '\n' ' ' | sed -E "s/\"[^\"]*\"//g; s/'[^']*'//g")
g='(^|[^[:alnum:]_.-])git[[:space:]]([^;&|]*[[:space:]])?'
a='([[:space:]][^;&|]*)?[[:space:]]'
deny() { echo "BLOCKED: $1 Fix the failure instead." >&2; exit 2; }
re="${g}(commit|push)${a}--no-verify(\$|[^[:alnum:]-])"; [[ $c =~ $re ]] && deny "--no-verify on git commit/push bypasses the git hooks."
re="${g}commit${a}-[a-zA-Z]*n[a-zA-Z]*(\$|[[:space:]])"; [[ $c =~ $re ]] && deny "-n (--no-verify) on git commit bypasses the pre-commit hooks."
re="${g}[^;&|]*core\\.[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]"; [[ $c =~ $re ]] && deny "core.hooksPath re-points or disables the git-hook layer."
re='(^|[;&|(])[[:space:]]*((env|export)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(LEFTHOOK=0|LEFTHOOK_SKIP=|LEFTHOOK_EXCLUDE=)'; [[ $c =~ $re ]] && deny "LEFTHOOK=0 / LEFTHOOK_SKIP / LEFTHOOK_EXCLUDE disables the git-hook layer."
exit 0
