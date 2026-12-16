#!/usr/bin/env bash
# PreToolUse(Bash) — block the accidental ways an agent weakens the git-hook layer. Exit 2 = block.
# Blocked in a Bash command: git commit/push with --no-verify, git commit with -n (also in a cluster such as -an), git -c core.hooksPath=… or
# git config core.hooksPath, and LEFTHOOK=0 / LEFTHOOK_SKIP= / LEFTHOOK_EXCLUDE= / GIT_CONFIG_COUNT= / GIT_CONFIG_PARAMETERS= as an env prefix (also after env or export).
# Documented limits, deliberately not caught: quoted text is dropped before the check (so a quoted flag or core.hooksPath passes, and so does a commit message that
# mentions --no-verify); obfuscation, variables, aliases, eval, sh -c and subshells; any other tool or an edit made outside the agent.
# Not parsed: a heredoc body or a trailing # comment that mentions --no-verify or -n (unquoted) may be refused falsely.
# Also blocked by design: any git command that names core.hooksPath, even a read; echo LEFTHOOK=0 passes.
# Bad JSON on stdin passes; a missing interpreter blocks.
# Stdin is read by lib-stdin.sh (bounded: 64 KiB chunks, 5 s each, 60 s in all; see there) and parsed by lib-json.sh; a payload that does not arrive complete, a NUL byte or a missing lib blocks.
_hd=${BASH_SOURCE[0]%/*}; [ "$_hd" = "${BASH_SOURCE[0]}" ] && _hd=.; _hd=$(cd "$_hd" 2>/dev/null && pwd)
if ! { . "$_hd/lib-stdin.sh" 2>/dev/null && . "$_hd/lib-json.sh" 2>/dev/null && type tc_read_stdin >/dev/null 2>&1 && type tc_tool_field >/dev/null 2>&1 && type tc_hook_meta >/dev/null 2>&1; }; then echo "BLOCKED: block-no-verify.sh cannot load its helper libs (lib-stdin.sh, lib-json.sh) — refusing." >&2; exit 2; fi
tc_read_stdin || { if [ "$TC_STDIN_ERR" = nul ]; then echo "BLOCKED: block-no-verify.sh got a NUL byte in its input — refusing." >&2; else echo "BLOCKED: block-no-verify.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $TC_STDIN_CAP s) — refusing." >&2; fi; exit 2; }
cmd=$(tc_tool_field command); _prc=$?
[ "$_prc" -eq 3 ] && exit 0
[ "$_prc" -ne 0 ] && { echo "BLOCKED: block-no-verify.sh needs python3 to read the hook input and python3 is missing or failed — refusing the command." >&2; exit 2; }
[ -z "$cmd" ] && exit 0
c=$(printf '%s' "$cmd" | tr '\n' ' ' | sed -E "s/\"[^\"]*\"//g; s/'[^']*'//g")
g='(^|[^[:alnum:]_.-])git[[:space:]]([^;&|]*[[:space:]])?'
a='([[:space:]][^;&|]*)?[[:space:]]'
deny() { echo "BLOCKED: $1 Fix the failure instead." >&2; exit 2; }
re="${g}(commit|push)${a}--no-verify(\$|[^[:alnum:]-])"; [[ $c =~ $re ]] && deny "--no-verify on git commit/push bypasses the git hooks."
re="${g}commit${a}-[a-zA-Z]*n[a-zA-Z]*(\$|[[:space:]])"; [[ $c =~ $re ]] && deny "-n (--no-verify) on git commit bypasses the pre-commit hooks."
re="${g}[^;&|]*core\\.[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]"; [[ $c =~ $re ]] && deny "core.hooksPath re-points or disables the git-hook layer."
re='(^|[;&|(])[[:space:]]*((env|export)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(LEFTHOOK=0|LEFTHOOK_SKIP=|LEFTHOOK_EXCLUDE=|GIT_CONFIG_COUNT=|GIT_CONFIG_PARAMETERS=)'; [[ $c =~ $re ]] && deny "LEFTHOOK=0 / LEFTHOOK_SKIP / LEFTHOOK_EXCLUDE / GIT_CONFIG_COUNT / GIT_CONFIG_PARAMETERS disables or re-points the git-hook layer."
exit 0
