#!/usr/bin/env bash
# scripts/check-lefthook-gates.test.sh: probes for check-lefthook-gates.py (unlisted command, neutralised gate, dead dockerfile needle, legitimate routes).
# Usage: bash scripts/check-lefthook-gates.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SH="$REPO_ROOT/skills/scaffold/shared"
LINT="$REPO_ROOT/scripts/check-lefthook-gates.py"
GATES="$SH/template/.claude/gates.txt"
TS="$SH/template-ts/lefthook.yml"
PY="$SH/template-py/lefthook.yml"
GH="$SH/template-ci/github-ts/.github/workflows/ci.yml"
GHPY="$SH/template-ci/github-py/.github/workflows/ci.yml"
AZ="$SH/template-ci/azure/azure-pipelines/templatecentral-gates.yml"
MT="$REPO_ROOT/skills/add/mutation-testing"

PASS=0
FAIL=0
ok() { PASS=$((PASS + 1)); }
bad() { FAIL=$((FAIL + 1)); echo "FAIL: $1"; }
T=$(mktemp -d "${TMPDIR:-/tmp}/clg.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# lint <expected rc> <expected text or -> <label> [lint args]
lint() {
  local want=$1 text=$2 label=$3 out rc
  shift 3
  out=$(python3 -I "$LINT" "$@" 2>&1)
  rc=$?
  if [ "$rc" -ne "$want" ]; then bad "$label: expected rc $want, got $rc ($out)"; return; fi
  if [ "$text" != "-" ] && [[ "$out" != *"$text"* ]]; then bad "$label: [$text] not in [$out]"; return; fi
  ok
}
# importlinter runs on fastapi only, so a probe config is read together with the py config and every CI file, as the repo default does.
base() { lint "$@" --gates "$GATES" --lefthook "$PY" --ci "$GH" --ci "$GHPY" --ci "$AZ"; }

# Legitimate routes.
lint 0 "every lefthook command is listed" "repo defaults pass"
base 0 - "seeded ts config passes" --lefthook "$TS"
base 0 - "seeded py config passes" --lefthook "$PY"
for lang in typescript python; do
  base 0 - "$lang mutation job merged in passes" --lefthook "$TS" --extra-job "$MT/$lang/template/mutation-wiring/lefthook-job.yml" --extra-row "$MT/$lang/template/mutation-wiring/gates-row.txt"
  base 1 "UNLISTED" "$lang mutation job without its row fails" --lefthook "$TS" --extra-job "$MT/$lang/template/mutation-wiring/lefthook-job.yml"
done

# Unlisted command.
cp "$TS" "$T/unlisted.yml"
printf '    brand-new:\n      run: bash scripts/check-brand-new.sh\n' >> "$T/unlisted.yml"
base 1 "UNLISTED: $T/unlisted.yml job 'brand-new'" "unlisted lefthook command fails" --lefthook "$T/unlisted.yml"
# Allow-list is by exact job name: a new job reusing no needle and no allowed name fails.
cp "$TS" "$T/near.yml"
printf '    verify-more:\n      run: bash scripts/other.sh\n' >> "$T/near.yml"
base 1 "job 'verify-more'" "a job name that only starts like an allowed one fails" --lefthook "$T/near.yml"
# A needle that is a prefix of a longer word does not count.
cp "$TS" "$T/prefix.yml"
printf '    sneaky:\n      run: bash scripts/check-docs.sh-evil\n' >> "$T/prefix.yml"
base 1 "job 'sneaky'" "needle followed by more word characters fails" --lefthook "$T/prefix.yml"

# Neutralised gate: every suffix, on a gate job and on an allow-listed job.
i=0
for suffix in ' || true' ' || :' '; true' ' || exit 0' ' ; true' ' ||true' ' || /bin/true'; do
  i=$((i + 1))
  sed "s#^\(      run: bash scripts/check-comments.sh\)\$#\1$suffix#" "$TS" > "$T/neut$i.yml"
  cmp -s "$TS" "$T/neut$i.yml" && bad "probe $i did not edit the config"
  base 1 "NEUTRALISED" "gate suffix [$suffix] fails" --lefthook "$T/neut$i.yml"
  sed "s#^\(      run: bash .lefthook/commit-msg.sh {1}\)\$#\1$suffix#" "$TS" > "$T/neutc$i.yml"
  base 1 "NEUTRALISED" "allow-listed job suffix [$suffix] fails" --lefthook "$T/neutc$i.yml"
done
# sub <src> <dst> <old text> <new text>: copy a config with one exact substring replaced (exit 1 when the text is not there).
sub() { python3 -I -c 'import sys; s = open(sys.argv[1]).read(); assert sys.argv[3] in s; open(sys.argv[2], "w").write(s.replace(sys.argv[3], sys.argv[4], 1))' "$@"; }
GATE_RUN='      run: bash scripts/check-comments.sh'

# Tail shapes: after the gate command a gate job may hold only '|| exit 1' or '&&'.
i=0
for suffix in ' || /usr/bin/true' ' || (true)' ' || bash -c true' ' ; true' ' || :' ' | cat' ' &' ' || echo skipped' ' || exit 0 # x'; do
  i=$((i + 1))
  sub "$TS" "$T/tail$i.yml" "$GATE_RUN"$'\n' "$GATE_RUN$suffix"$'\n' || bad "tail probe [$suffix] did not edit the config"
  base 1 "job 'comment-shape'" "gate tail [$suffix] fails" --lefthook "$T/tail$i.yml"
done
sub "$TS" "$T/quoted1.yml" "$GATE_RUN"$'\n' "      run: 'bash scripts/check-comments.sh || true'"$'\n'
base 1 "NEUTRALISED" "single-quoted || true fails" --lefthook "$T/quoted1.yml"
sub "$TS" "$T/quoted2.yml" "$GATE_RUN"$'\n' '      run: "bash scripts/check-comments.sh || true"'$'\n'
base 1 "NEUTRALISED" "double-quoted || true fails" --lefthook "$T/quoted2.yml"
sub "$TS" "$T/comment.yml" "$GATE_RUN"$'\n' "$GATE_RUN || true # fine"$'\n'
base 1 "NEUTRALISED" "|| true before a trailing comment fails" --lefthook "$T/comment.yml"
sub "$TS" "$T/exit1.yml" "$GATE_RUN"$'\n' "$GATE_RUN || exit 1 && echo done"$'\n'
base 0 - "|| exit 1 and && after a gate pass" --lefthook "$T/exit1.yml"

# The allow-list is by exact (job, command) pair.
sub "$TS" "$T/lock.yml" '      run: pnpm install --frozen-lockfile' '      run: bash scripts/evil.sh'
base 1 "job 'lockfile'" "lockfile with another command fails" --lefthook "$T/lock.yml"
sub "$TS" "$T/verify.yml" '      run: bash scripts/run-verify.sh ts {1} && bash scripts/check-shared-gates.sh coverage' '      run: bash scripts/evil.sh'
base 1 "job 'verify'" "verify with an arbitrary command fails" --lefthook "$T/verify.yml"
sub "$TS" "$T/verify2.yml" '      run: bash scripts/run-verify.sh ts {1} && bash scripts/check-shared-gates.sh coverage' '      run: true && bash scripts/check-shared-gates.sh coverage'
base 1 "job 'verify'" "verify that drops the test run but keeps the coverage gate fails" --lefthook "$T/verify2.yml"
sub "$TS" "$T/conv.yml" '      run: bash .lefthook/commit-msg.sh {1}' '      run: bash .lefthook/commit-msg.sh {1} && bash scripts/evil.sh'
base 1 "job 'conventional'" "an allowed job with an extra command fails" --lefthook "$T/conv.yml"
printf '    lockfile:\n      run: bash scripts/evil.sh\n' > "$T/frag-lock.yml"
lint 1 "job 'lockfile'" "an allowed name in an extra job file fails" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --extra-job "$T/frag-lock.yml" --ci "$GH" --ci "$GHPY" --ci "$AZ"

# Job keys: only the lefthook option list; skip and only fail under any job.
for key in 'skip: true' 'only: true' 'skip: [merge]' 'only: [ref: main]' 'enabled: false' 'group: x'; do
  k=${key%%:*}
  sub "$TS" "$T/key-$k.yml" "$GATE_RUN"$'\n' "$GATE_RUN"$'\n'"      $key"$'\n' || bad "key probe [$key] did not edit the config"
  base 1 "BAD KEY: $T/key-$k.yml job 'comment-shape' has key '$k'" "job key [$key] fails" --lefthook "$T/key-$k.yml"
done
sub "$TS" "$T/key-allowed-job.yml" '      run: pnpm install --frozen-lockfile' $'      run: pnpm install --frozen-lockfile\n      skip: true'
base 1 "BAD KEY" "skip under an allow-listed job fails" --lefthook "$T/key-allowed-job.yml"
# use_stdin: allowed only as "use_stdin: true" on the pre-push verify job (the seeded configs carry it there).
for cfg in "$TS" "$PY"; do grep -q '^      use_stdin: true$' "$cfg" || bad "$cfg lost use_stdin: true on verify"; done
for v in 'false' '"true"' 'yes' '1' ''; do
  sub "$TS" "$T/stdin-val.yml" $'      use_stdin: true\n' $'      use_stdin: '"$v"$'\n'
  base 1 "BAD KEY" "verify use_stdin value [$v] fails" --lefthook "$T/stdin-val.yml"
done
sub "$TS" "$T/stdin-other.yml" '      run: pnpm install --frozen-lockfile' $'      run: pnpm install --frozen-lockfile\n      use_stdin: true'
base 1 "job 'lockfile' has use_stdin: true" "use_stdin on another job fails" --lefthook "$T/stdin-other.yml"
sub "$TS" "$T/stdin-gate.yml" "$GATE_RUN"$'\n' "$GATE_RUN"$'\n      use_stdin: true\n'
base 1 "job 'comment-shape' has use_stdin" "use_stdin on a gate job fails" --lefthook "$T/stdin-gate.yml"
printf '    verify:\n      run: bash scripts/other.sh\n      use_stdin: true\n' > "$T/frag-stdin.yml"
lint 1 "has use_stdin" "use_stdin in an extra job fragment fails" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --extra-job "$T/frag-stdin.yml" --ci "$GH" --ci "$GHPY" --ci "$AZ"
sub "$TS" "$T/stdin-conv.yml" $'      run: bash .lefthook/commit-msg.sh {1}' $'      run: bash .lefthook/commit-msg.sh {1}\n      use_stdin: true'
base 1 "job 'conventional' has use_stdin" "use_stdin on a commit-msg job fails" --lefthook "$T/stdin-conv.yml"
sub "$TS" "$T/stdin-gone.yml" $'      use_stdin: true\n' '' 
base 0 - "verify without use_stdin still passes the lint (run-verify then sees no stdin and runs the full set)" --lefthook "$T/stdin-gone.yml"
printf 'pre-push:\n  skip: true\n  commands:\n    docs-check:\n      run: bash scripts/check-docs.sh\n' > "$T/hookskip.yml"
base 1 "BAD HOOK" "skip on a hook block fails" --lefthook "$T/hookskip.yml"
sub "$TS" "$T/par.yml" $'  piped: true\n' $'  parallel: true\n' || bad "parallel probe did not edit the config"
base 1 "pre-push must hold piped: true" "pre-push parallel: true instead of piped fails" --lefthook "$T/par.yml"
sub "$TS" "$T/nopipe.yml" $'  piped: true\n' '' || bad "piped probe did not edit the config"
base 1 "pre-push must hold piped: true" "pre-push with no piped key fails" --lefthook "$T/nopipe.yml"
sub "$TS" "$T/both.yml" $'  piped: true\n' $'  piped: true\n  parallel: true\n' || bad "both probe did not edit the config"
base 1 "pre-push must hold piped: true" "pre-push piped plus parallel fails" --lefthook "$T/both.yml"
sub "$TS" "$T/nopri.yml" $'    workarounds:\n      priority: 6\n' $'    workarounds:\n' || bad "priority probe did not edit the config"
base 1 "without a numeric priority" "pre-push command without priority fails" --lefthook "$T/nopri.yml"
sub "$TS" "$T/lowverify.yml" $'      priority: 100\n' $'      priority: 1\n' || bad "verify priority probe did not edit the config"
base 1 "verify must hold the highest priority" "pre-push verify not last by priority fails" --lefthook "$T/lowverify.yml"
printf 'pre-rebase:\n  commands:\n    docs-check:\n      run: bash scripts/check-docs.sh\n' > "$T/hookname.yml"
base 1 "BAD HOOK" "an unknown hook name fails" --lefthook "$T/hookname.yml"

# The jobs list: lefthook skips every pre-push command on a push that adds or changes no file but never skips a script job, so the one script job is the only way the harness base check sees a deletion-only push, and jobs run before commands in file order. Exactly one job, one runner, one hook is allowed.
JOB_BLOCK=$'    - name: harness-base\n      script: harness-base\n      runner: bash\n'
sub "$TS" "$T/scr-extra.yml" "$JOB_BLOCK" "$JOB_BLOCK"$'    - name: evil\n      script: ../../scripts/evil.sh\n      runner: bash\n'
base 1 "BAD SCRIPT: $T/scr-extra.yml pre-push script '../../scripts/evil.sh'" "a second script job fails" --lefthook "$T/scr-extra.yml"
sub "$TS" "$T/scr-run.yml" "$JOB_BLOCK" "$JOB_BLOCK"$'    - name: sneaky\n      run: bash scripts/evil.sh\n'
base 1 "UNREADABLE" "a run job in the jobs list fails" --lefthook "$T/scr-run.yml"
sub "$TS" "$T/scr-renamed.yml" '      script: harness-base' '      script: harness-base-evil'
base 1 "BAD SCRIPT" "a renamed script fails" --lefthook "$T/scr-renamed.yml"
sub "$TS" "$T/scr-name.yml" '    - name: harness-base' '    - name: something-else'
base 1 "BAD SCRIPT" "a job name that differs from its script fails" --lefthook "$T/scr-name.yml"
for runner in 'sh' '"bash -c true"' 'true' '"bash -n"'; do
  sub "$TS" "$T/scr-runner.yml" "      runner: bash" "      runner: $runner"
  base 1 "BAD SCRIPT" "script runner [$runner] fails" --lefthook "$T/scr-runner.yml"
done
for key in 'skip: true' 'only: true' 'env: {X: 1}' 'tags: x'; do
  sub "$TS" "$T/scr-key.yml" "      runner: bash" $'      runner: bash\n      '"$key"
  base 1 "BAD SCRIPT" "script key [$key] fails" --lefthook "$T/scr-key.yml"
done
sub "$TS" "$T/scr-flow.yml" $'  jobs:\n' $'  jobs: [{name: harness-base, script: harness-base, runner: "bash -c true"}]\n  x:\n' || bad "flow probe did not edit the config"
base 1 "jobs" "a flow-style jobs list fails" --lefthook "$T/scr-flow.yml"
sub "$TS" "$T/scr-entryflow.yml" "$JOB_BLOCK" $'    - {name: harness-base, script: harness-base, runner: "bash -c true"}\n'
base 1 "UNREADABLE" "a flow-style job entry fails" --lefthook "$T/scr-entryflow.yml"
python3 -I - "$TS" "$T/scr-removed.yml" <<'PYGONE'
import re, sys
s = open(sys.argv[1]).read()
s2 = re.sub(r"  jobs:\n(?:    [^\n]*\n|      [^\n]*\n)+", "", s, count=1)
assert s2 != s
open(sys.argv[2], "w").write(s2)
PYGONE
lint 1 "gate 'harnessbase' lefthook needle" "removing the script job leaves a dead needle" --gates "$GATES" --lefthook "$T/scr-removed.yml" --ci "$GH" --ci "$GHPY" --ci "$AZ"
python3 -I - "$TS" "$T/scr-commented.yml" <<'PYCOM'
import sys
s = open(sys.argv[1]).read()
s2 = s.replace('    - name: harness-base\n      script: harness-base\n      runner: bash\n', '    # - name: harness-base\n    #   script: harness-base\n    #   runner: bash\n', 1)
s2 = s2.replace("  jobs:\n", "  # jobs:\n", 1)
assert s2 != s
open(sys.argv[2], "w").write(s2)
PYCOM
lint 1 "gate 'harnessbase' lefthook needle" "commenting the script job out leaves a dead needle" --gates "$GATES" --lefthook "$T/scr-commented.yml" --ci "$GH" --ci "$GHPY" --ci "$AZ"
printf 'pre-commit:\n  jobs:\n    - name: harness-base\n      script: harness-base\n      runner: bash\n  commands:\n    docs-check:\n      run: bash scripts/check-docs.sh\n' > "$T/scr-hook.yml"
base 1 "BAD SCRIPT" "the script job under another hook fails" --lefthook "$T/scr-hook.yml"

# 'exit 1' and an ordinary 'true' word are not neutralisers.
sed 's#^\(      run: bash scripts/check-comments.sh\)$#\1 --note true-positive || exit 1#' "$TS" > "$T/okexit.yml"
base 0 - "|| exit 1 is not flagged" --lefthook "$T/okexit.yml"
# The package.json prepare script is the one allowed || true, and lefthook never reads it.
for pj in "$SH"/../nextjs/template/package.json "$SH"/../nestjs/template/package.json "$SH"/../vite-react/template/package.json; do
  if grep -q '"prepare": "lefthook install || true"' "$pj"; then ok; else bad "prepare script in $pj is not lefthook install || true"; fi
done
base 0 - "prepare is not read from package.json" --lefthook "$TS"

# Dockerfile row: the needle matches the CI line that runs the gate, and a renamed command is a dead needle.
if grep -q '^dockerfile|-|ci-gates.sh dockerfile$' "$GATES"; then ok; else bad "dockerfile row changed"; fi
base 0 - "dockerfile needle matches the real CI command" --lefthook "$TS"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerlint#' "$GH" > "$T/gh-renamed.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerlint#' "$AZ" > "$T/az-renamed.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerlint#' "$GHPY" > "$T/ghpy-renamed.yml"
lint 1 "gate 'dockerfile' CI needle" "renamed dockerfile CI command fails" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --ci "$T/gh-renamed.yml" --ci "$T/ghpy-renamed.yml" --ci "$T/az-renamed.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerfile-x#' "$GH" > "$T/gh-long.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerfile-x#' "$GHPY" > "$T/ghpy-long.yml"
sed 's#ci-gates.sh dockerfile#ci-gates.sh dockerfile-x#' "$AZ" > "$T/az-long.yml"
lint 1 "gate 'dockerfile' CI needle" "needle does not match a longer command name" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --ci "$T/gh-long.yml" --ci "$T/ghpy-long.yml" --ci "$T/az-long.yml"
# A lefthook needle that matches no command is dead.
sed 's#^envexample|scripts/check-env-example.sh|#envexample|scripts/check-env-renamed.sh|#' "$GATES" > "$T/gates-dead.txt"
lint 1 "lefthook needle 'scripts/check-env-renamed.sh'" "dead lefthook needle fails" --gates "$T/gates-dead.txt" --lefthook "$TS" --lefthook "$PY" --ci "$GH" --ci "$GHPY" --ci "$AZ"
# A run block cannot be read.
printf 'pre-push:\n  commands:\n    blocky:\n      run: |\n        bash scripts/check-docs.sh\n' > "$T/block.yml"
base 1 "UNREADABLE" "run block fails closed" --lefthook "$T/block.yml"
# The python pre-commit ruff autofix prints each fix, so a removed import is never silent.
if grep -q 'ruff check --fix --show-fixes ' "$PY"; then ok; else bad "template-py lefthook: ruff check --fix must carry --show-fixes"; fi
if python3 -I "$LINT" --gates "$GATES" --lefthook "$TS" --lefthook "$PY" --ci "$GH" --ci "$GHPY" --ci "$AZ" >/dev/null 2>&1; then ok; else bad "the show-fixes format-lint command is accepted by the gate lint"; fi

echo "check-lefthook-gates tests: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
