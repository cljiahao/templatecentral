#!/usr/bin/env bash
# PreToolUse(Bash) — block the accidental ways an agent weakens the git-hook layer. Exit 2 = block.
# Blocked in a Bash command: git commit/push with --no-verify, git commit with -n (also in a cluster such as -an), git -c core.hooksPath=… or
# git config core.hooksPath, and LEFTHOOK=0 / LEFTHOOK_SKIP= / LEFTHOOK_EXCLUDE= / GIT_CONFIG_COUNT= / GIT_CONFIG_PARAMETERS= as an env prefix (also after env or export).
# Documented limits, deliberately not caught: quoted text is dropped before the check (so a quoted flag or core.hooksPath passes, and so does a commit message that
# mentions --no-verify); obfuscation, variables, aliases, eval, sh -c and subshells; any other tool or an edit made outside the agent.
# Not parsed: a heredoc body or a trailing # comment that mentions --no-verify or -n (unquoted) may be refused falsely.
# Also blocked by design: any git command that names core.hooksPath, even a read; echo LEFTHOOK=0 passes.
# Also blocked: git push that force-updates or deletes main, uat or develop. Force = --force, --force-with-lease, a short flag cluster holding f, a +<ref> refspec (--force-if-includes alone is only a safety check on a lease, not a force);
# delete = --delete, a cluster holding d, a :<ref> refspec; --mirror always. A short cluster ends at -o, whose value is the rest of the cluster or the next word (-ofoo and -o foo hold no f or d). Refs are matched after refs/heads/ and after src: (HEAD:main, +HEAD:main, refs/heads/main), with or without a remote name.
# A force or delete push with no ref (git push -f, git push -f origin, HEAD) targets the checked-out branch of $CLAUDE_PROJECT_DIR, and blocks when that directory is not a git repo (fail closed); --all with force blocks; a force push whose ref holds $ ` * ( cannot be verified and blocks.
# Allowed: a plain git push, a push of any other branch or tag, a force-push of a feature branch, git commit on main.
# Not caught (agent accident is the threat, not a hostile agent): a quoted ref (quoted text is dropped), a ref set by alias, variable or script, push.default or remote-side config, a force push of a detached HEAD, other tools.
# Bad JSON on stdin passes; a missing interpreter blocks.
# Stdin is read by lib-stdin.sh (bounded: 64 KiB chunks, 5 s each, 60 s in all; see there) and parsed by lib-json.sh; a payload that does not arrive complete, a NUL byte or a missing lib blocks.
_hd=${BASH_SOURCE[0]%/*}; [ "$_hd" = "${BASH_SOURCE[0]}" ] && _hd=.; _hd=$(cd "$_hd" 2>/dev/null && pwd)
if ! { . "$_hd/lib-stdin.sh" 2>/dev/null && . "$_hd/lib-json.sh" 2>/dev/null && type tc_read_stdin >/dev/null 2>&1 && type tc_tool_field >/dev/null 2>&1 && type tc_hook_meta >/dev/null 2>&1; }; then echo "BLOCKED: block-no-verify.sh cannot load its helper libs (lib-stdin.sh, lib-json.sh) — refusing." >&2; exit 2; fi
tc_read_stdin || { if [ "$TC_STDIN_ERR" = nul ]; then echo "BLOCKED: block-no-verify.sh got a NUL byte in its input — refusing." >&2; else echo "BLOCKED: block-no-verify.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $TC_STDIN_CAP s) — refusing." >&2; fi; exit 2; }
cmd=$(tc_tool_field command); _prc=$?
[ "$_prc" -eq 3 ] && exit 0
# tc-only: nestjs nextjs vite-react
[ "$_prc" -ne 0 ] && { echo "BLOCKED: block-no-verify.sh needs node to read the hook input and node is missing or failed — refusing the command." >&2; exit 2; }
# tc-end
# tc-only: fastapi
[ "$_prc" -ne 0 ] && { echo "BLOCKED: block-no-verify.sh needs python3 to read the hook input and python3 is missing or failed — refusing the command." >&2; exit 2; }
# tc-end
[ -z "$cmd" ] && exit 0
c=$(printf '%s' "$cmd" | tr '\n' ' ' | sed -E "s/\"[^\"]*\"//g; s/'[^']*'//g")
g='(^|[^[:alnum:]_.-])git[[:space:]]([^;&|]*[[:space:]])?'
a='([[:space:]][^;&|]*)?[[:space:]]'
deny() { echo "BLOCKED: $1 Fix the failure instead." >&2; exit 2; }
re="${g}(commit|push)${a}--no-verify(\$|[^[:alnum:]-])"; [[ $c =~ $re ]] && deny "--no-verify on git commit/push bypasses the git hooks."
re="${g}commit${a}-[a-zA-Z]*n[a-zA-Z]*(\$|[[:space:]])"; [[ $c =~ $re ]] && deny "-n (--no-verify) on git commit bypasses the pre-commit hooks."
re="${g}[^;&|]*core\\.[Hh][Oo][Oo][Kk][Ss][Pp][Aa][Tt][Hh]"; [[ $c =~ $re ]] && deny "core.hooksPath re-points or disables the git-hook layer."
re='(^|[;&|(])[[:space:]]*((env|export)[[:space:]]+)?([A-Za-z_][A-Za-z0-9_]*=[^[:space:]]*[[:space:]]+)*(LEFTHOOK=0|LEFTHOOK_SKIP=|LEFTHOOK_EXCLUDE=|GIT_CONFIG_COUNT=|GIT_CONFIG_PARAMETERS=)'; [[ $c =~ $re ]] && deny "LEFTHOOK=0 / LEFTHOOK_SKIP / LEFTHOOK_EXCLUDE / GIT_CONFIG_COUNT / GIT_CONFIG_PARAMETERS disables or re-points the git-hook layer."
push_check() {
  local t force=0 del=0 all=0 skip=0 repo=0 pos=() refs r d plus cur i
  set -f
  for t in $1; do
    if [ $skip = 1 ]; then skip=0; continue; fi
    case $t in
      --repo=*) repo=1 ;; --repo) repo=1; skip=1 ;; -o|--push-option|--receive-pack|--exec) skip=1 ;;
      --mirror) deny "force-push/delete on a protected branch: git push --mirror." ;;
      --force|--force-with-lease|--force-with-lease=*) force=1 ;;
      --delete) del=1 ;; --all|--branches) all=1 ;; --*) ;;
      -*) i=1; while [ "$i" -lt "${#t}" ]; do
            case ${t:i:1} in f) force=1 ;; d) del=1 ;; o) [ $((i+1)) -eq "${#t}" ] && skip=1; break ;; esac
            i=$((i+1))
          done ;;
      *) pos+=("$t") ;;
    esac
  done
  set +f
  [ "$all$force" = 11 ] && deny "force-push/delete on a protected branch: --all with a force flag."
  refs=("${pos[@]}"); [ "$repo" = 0 ] && refs=("${pos[@]:1}")
  cur=$(git -C "${CLAUDE_PROJECT_DIR:-.}" symbolic-ref -q --short HEAD 2>/dev/null)
  [ "${#refs[@]}" -eq 0 ] && [ "$force$del" != 00 ] && refs=(HEAD)
  for r in "${refs[@]}"; do
    plus=0; [[ $r == +* ]] && { plus=1; r=${r#+}; }
    [ "$force$del$plus" = 000 ] && [[ $r != :* ]] && continue
    [[ $r == *[\$\`*\(]* ]] && deny "force-push/delete on a protected branch: cannot verify the ref '$r'."
    d=${r##*:}; d=${d#refs/heads/}
    if [ "$d" = HEAD ] || [ "$d" = @ ]; then
      git -C "${CLAUDE_PROJECT_DIR:-.}" rev-parse --git-dir >/dev/null 2>&1 || deny "force-push/delete with no named branch: $CLAUDE_PROJECT_DIR is not a git repo, so the checked-out branch cannot be read."
      d=$cur
    fi
    case $d in main|uat|develop) deny "force-push/delete on a protected branch ($d)." ;; esac
  done
}
rest=$c; re="${g}push(\$|[[:space:]][^;&|]*)"
while [[ $rest =~ $re ]]; do
  push_check "${BASH_REMATCH[3]}"
  rest=${rest#*"${BASH_REMATCH[0]}"}
done
exit 0
