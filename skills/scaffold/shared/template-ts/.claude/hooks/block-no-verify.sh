#!/usr/bin/env bash
# PreToolUse(Bash) — block the accidental ways an agent weakens the git-hook layer. Exit 2 = block.
# Blocked in a Bash command: git commit/push with --no-verify, git commit with -n (also in a cluster such as -an), git -c core.hooksPath=… or
# git config core.hooksPath, and LEFTHOOK=0 / LEFTHOOK_SKIP= / LEFTHOOK_EXCLUDE= as an env prefix (also after env or export).
# Documented limits, deliberately not caught: quoted text is dropped before the check (so a quoted flag or core.hooksPath passes, and so does a commit message that
# mentions --no-verify); obfuscation, variables, aliases, eval, sh -c, subshells and heredocs; any other tool or an edit made outside the agent.
# Also blocked by design: any git command that names core.hooksPath, even a read; echo LEFTHOOK=0 passes.
# Bad JSON on stdin passes; a missing node blocks. Stdin is one read, cut at 1 MiB (a longer payload is bad JSON, so it passes).
input=$(head -c 1048576)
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
