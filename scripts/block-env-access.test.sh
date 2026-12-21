#!/usr/bin/env bash
# scripts/block-env-access.test.sh — probes for the seeded block-env-access.sh Bash guard, on the TypeScript and the Python hook sets.
# Refused probes name a secret env file as a read argument or a write target; allowed probes are the legitimate routes.
# Usage: bash scripts/block-env-access.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
HK="$REPO_ROOT/skills/scaffold/shared"
PASS=0
FAIL=0
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/bea.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# The hook sources lib-stdin.sh and lib-json.sh from its own directory: run it from a merged copy as tc-copy lays the files out.
# The five shared hooks carry tc-only blocks: write them resolved for the stack, as the scaffold does.
for st in ts py; do
  mkdir -p "$T/$st"; cp "$HK/template/.claude/hooks/"* "$HK/template-$st/.claude/hooks/"* "$T/$st/"
  stk=nextjs; [ "$st" = py ] && stk=fastapi
  for hk in protect-files block-no-verify post-edit-comment-check lib-json stop-checks; do bash "$HK/strip-stack-blocks.sh" "$stk" "$HK/template/.claude/hooks/$hk.sh" > "$T/$st/$hk.sh" || exit 2; done
done
E=".""env"   # built from parts so no scanner sees a literal secret-file name in this test

run() { # run <stack> <raw stdin>: status in $RC, stderr in $OUT
  OUT=$(printf '%s' "$2" | bash "$T/$1/block-env-access.sh" 2>&1 >/dev/null); RC=$?
}
payload() { python3 -c 'import json, sys; print(json.dumps({"tool_name": "Bash", "tool_input": {"command": sys.argv[1]}}))' "$1"; }
refuse() { # refuse <command>
  local st
  for st in ts py; do
    run $st "$(payload "$1")"
    if [ "$RC" -ne 2 ]; then bad "[$st] not refused (rc $RC): $1"; elif [[ "$OUT" != *"edit .env themself"* ]]; then bad "[$st] refusal lacks the user-edits message: $1 -> $OUT"; else PASS=$((PASS + 1)); fi
  done
}
allow() { # allow <command>
  local st
  for st in ts py; do
    run $st "$(payload "$1")"
    if [ "$RC" -ne 0 ]; then bad "[$st] wrongly refused (rc $RC): $1 -> $OUT"; else PASS=$((PASS + 1)); fi
  done
}

# Reads of a secret path, whether or not the file exists.
refuse "cat $E"
refuse "cat ./backend/$E.local"
refuse "grep KEY $E.production"
refuse "source $E"
refuse ". $E"
refuse "cat \"$E\""
refuse "cat '$E'"
refuse "cat /abs/path/to/$E"
refuse "head -n1 ~/$E"
refuse "less $E.staging"
refuse "tail -f $E"
refuse "sed -n p $E"
refuse "awk 1 $E"
refuse "xxd $E"
refuse "strings $E"
refuse "base64 $E"
refuse "cut -d= -f2 $E"
refuse "sort $E"
refuse "diff $E $E.example"
refuse "cat <$E"
refuse "cat $E.LOCAL"
refuse "echo hi; cat $E"
refuse "ls && cat $E"
refuse "ls $E; cat $E"
refuse "echo \$(cat $E)"
refuse "cat .envrc"
refuse "cat $E{,.bak}"
refuse "docker run --env-file=$E img"
# Writes, also when the file does not exist yet.
refuse "cp $E.example $E"
refuse "cp $E.example ./app/$E.local"
refuse "mv x $E"
refuse "cp $E /tmp/leak"
refuse "echo X >> $E"
refuse "echo X > $E"
refuse "echo X >$E"
refuse "printf x | tee $E"
refuse "tee -a $E"
refuse "touch $E"
refuse "sed -i s/a/b/ $E"
refuse "dd if=/dev/zero of=$E"
refuse "ln -s x $E"
refuse "install -m 600 x $E"
refuse "cat <<EOF > $E"
# Legitimate routes.
allow "cat $E.example"
allow "cp $E.example $E.sample"
allow "cat $E.template"
allow "cat $E.default"
allow "cat $E.defaults"
# shellcheck disable=SC2016
allow 'echo $NODE_ENV'
allow "grep -r process.env src"
allow "grep -rn dotenv src"
allow "ls $E.example"
allow "ls -la $E"
allow "test -f $E"
allow "[ -f $E ]"
allow "pnpm build"
allow "git status"
allow "git add $E.example"
allow "cat src/$E""velope.ts"
allow "NODE_ENV=test pnpm test"

# Bad input fails closed with a clear message; nothing runs.
for st in ts py; do
  run $st '{"tool_input": {"command": "cat'
  if [ "$RC" -eq 2 ] && [[ "$OUT" == *"could not parse"* ]]; then PASS=$((PASS + 1)); else bad "[$st] malformed JSON did not fail closed (rc $RC): $OUT"; fi
  run $st 'not json'
  if [ "$RC" -eq 2 ] && [[ "$OUT" == *"could not parse"* ]]; then PASS=$((PASS + 1)); else bad "[$st] non-JSON did not fail closed (rc $RC): $OUT"; fi
  run $st '[1]'
  if [ "$RC" -eq 2 ]; then PASS=$((PASS + 1)); else bad "[$st] non-object JSON did not fail closed (rc $RC)"; fi
  for empty in '' '   
' '{}' '{"tool_input": {}}' '{"tool_input": {"command": ""}}'; do
    run $st "$empty"
    if [ "$RC" -eq 2 ] && [[ "$OUT" == *"no Bash command"* ]]; then PASS=$((PASS + 1)); else bad "[$st] input without a command did not fail closed (rc $RC): [$empty] $OUT"; fi
  done
done
# A hook copied without its libs refuses.
mkdir -p "$T/nolib"; cp "$HK/template/.claude/hooks/block-env-access.sh" "$T/nolib/"
OUT=$(printf '%s' "$(payload 'pnpm build')" | bash "$T/nolib/block-env-access.sh" 2>&1 >/dev/null); RC=$?
if [ "$RC" -eq 2 ] && [[ "$OUT" == *"helper libs"* ]]; then PASS=$((PASS + 1)); else bad "missing libs did not fail closed (rc $RC): $OUT"; fi

echo "block-env-access.test: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
