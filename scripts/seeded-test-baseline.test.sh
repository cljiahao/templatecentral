#!/usr/bin/env bash
# scripts/seeded-test-baseline.test.sh — the committed .claude/test-count.txt of each stack equals the number of tests its real scaffold runs.
# Why: check-test-count.sh lets a count above the baseline pass, so a baseline below the real count lets tests be deleted down to it without the ratchet firing (nextjs 38 against 61, vite-react 17 against 23).
# It then runs remove-example and requires the same equality again, so the test counts in its manifests cannot go stale.
# Each stack: scaffold with tc-copy.sh (stack, base and agents parts), install from the public registries (no key), run the seeded check-test-count.sh --no-write once and require "ok, N tests ran, baseline N." with the two numbers equal.
# shadcn components come from `shadcn add` at scaffold time, so the TS suites that import them cannot load without them: tiny stand-ins (the same stand-ins the bundle-size gate test writes) let every file load, and the gate counts passed plus failed tests, so a stand-in that fails a render does not change the count.
# A stack whose tool is missing fails the test; ALLOW_SKIP_REAL=1 skips it with a SKIPPED: line. Stacks run side by side.
# Fix a failure by setting min_tests in skills/scaffold/<stack>/template/.claude/test-count.txt (shared/template for nestjs) to the number printed, in the same change that adds or removes a seeded test.
# Usage: bash scripts/seeded-test-baseline.test.sh
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=scripts/pnpm-install-retry.sh
source "$REPO_ROOT/scripts/pnpm-install-retry.sh" || { echo "seeded-test-baseline.test.sh: scripts/pnpm-install-retry.sh missing" >&2; exit 2; }
SHARED="$REPO_ROOT/skills/scaffold/shared"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "seeded-test-baseline.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
declare -F check > /dev/null || { echo "seeded-test-baseline.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }

T=$(mktemp -d "${TMPDIR:-/tmp}/seeded-tb.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# verdict <gate output>: prints "equal" when the gate says N tests ran against a baseline of the same N, else "differs N B" or "unmeasured".
verdict() {
  local line n b
  line=$(printf '%s\n' "$1" | grep -E '^check-test-count: ok, [0-9]+ tests ran, baseline [0-9]+' | head -n 1)
  [[ -n "$line" ]] || { echo unmeasured; return; }
  n=$(printf '%s\n' "$line" | sed -E 's/^check-test-count: ok, ([0-9]+) tests ran, baseline ([0-9]+).*$/\1/')
  b=$(printf '%s\n' "$line" | sed -E 's/^check-test-count: ok, ([0-9]+) tests ran, baseline ([0-9]+).*$/\2/')
  if [[ "$n" == "$b" && "$line" == *"baseline $b." ]]; then echo equal; else echo "differs $n $b"; fi
}

# Fixture lines of the gate: the old stale baselines must read as a difference, a matching one as equal, anything else as unmeasured.
check "differs 61 38" "$(verdict 'check-test-count: ok, 61 tests ran, baseline 38 in .claude/test-count.txt (a local run raises it).')" "control: nextjs 61 against a baseline of 38 differs"
check "differs 23 17" "$(verdict 'check-test-count: ok, 23 tests ran, baseline 17 in .claude/test-count.txt (a local run raises it).')" "control: vite-react 23 against a baseline of 17 differs"
check "equal" "$(verdict 'check-test-count: ok, 61 tests ran, baseline 61.')" "control: equal numbers read as equal"
check "unmeasured" "$(verdict 'check-test-count: 3 tests ran, baseline 5 in .claude/test-count.txt: 2 fewer.')" "control: a failing count is unmeasured here"
check "unmeasured" "$(verdict '')" "control: no output is unmeasured"

# stub_ui <dir>: the template leaves shadcn components to `shadcn add`; write minimal stand-ins for the ones the source imports.
stub_ui() {
  python3 -I - "$1" << 'PYEOF'
import glob, os, re, sys
root = sys.argv[1]
names = {}
for f in glob.glob(os.path.join(root, "src", "**", "*.ts*"), recursive=True):
    text = open(f, encoding="utf-8").read()
    for m in re.finditer(r"import\s+(?:type\s+)?\{([^}]*)\}\s+from\s+'@/components/ui/([a-z-]+)'", text):
        for n in m.group(1).split(","):
            n = n.replace("type ", "").split(" as ")[0].strip()
            if n:
                names.setdefault(m.group(2), set()).add(n)
out = os.path.join(root, "src", "components", "ui")
os.makedirs(out, exist_ok=True)
for mod, ns in names.items():
    body = "/* eslint-disable */\nconst C = (p: Record<string, any>) => <div {...(p as object)} />;\n"
    for n in sorted(ns):
        body += "export const %s = C;\n" % n
    open(os.path.join(out, mod + ".tsx"), "w", encoding="utf-8").write(body)
PYEOF
}

# after_removal <stack> <dir>: remove the example and run the gate again: the baseline the script lowered must equal what still runs.
after_removal() {
  local st=$1 d=$2
  bash "$REPO_ROOT/skills/cleanup/remove-example/remove-example.sh" "$d" --apply > "$T/$st-remove.log" 2>&1 || { echo "remove-example failed: $(tail -n 3 "$T/$st-remove.log" | tr '\n' ' ')"; return; }
  (cd "$d" && PATH="$d/.venv/bin:$PATH" bash scripts/check-test-count.sh --no-write 2>&1)
}

# one_stack <stack>: scaffold, install, run the gate, remove the example, run it again; prints "STEP <what>" for the step that failed, or "GATE", the first output, "AFTER", the second.
one_stack() {
  local st=$1 d="$T/$1" part cand
  mkdir -p "$d/.claude"
  for part in stack base agents; do
    TC_STACK=$st TC_PART=$part bash "$SHARED/tc-copy.sh" "$d" > /dev/null 2>&1 || { echo "STEP tc-copy part $part"; return; }
  done
  printf '{\n  "stack": "%s"\n}\n' "$st" > "$d/.claude/harness.json"
  if [[ "$st" == fastapi ]]; then
    local py=""
    for cand in python3.14 python3.15 python3; do
      if command -v "$cand" > /dev/null 2>&1 && "$cand" -c 'import sys; sys.exit(sys.version_info < (3, 12))' 2> /dev/null; then py=$cand; break; fi
    done
    [[ -n "$py" ]] || { echo "STEP no Python 3.12 or newer found"; return; }
    "$py" -m venv "$d/.venv" > "$T/$st-install.log" 2>&1 || { echo "STEP python venv: $(tail -n 3 "$T/$st-install.log" | tr '\n' ' ')"; return; }
    "$d/.venv/bin/python" -m pip install -q --disable-pip-version-check 'fastapi>=0.162.5' 'uvicorn[standard]' 'pydantic>=2.14.3' pydantic-settings python-dotenv 'python-multipart>=0.0.33' 'structlog>=26.1.0' 'starlette>=1.10.0' 'pytest>=9.2.0' 'pytest-asyncio>=1.4.1' 'httpx2>=2.16.0' >> "$T/$st-install.log" 2>&1 || { echo "STEP pip install: $(tail -n 3 "$T/$st-install.log" | tr '\n' ' ')"; return; }
    (cd "$d" && PATH="$d/.venv/bin:$PATH" bash scripts/check-test-count.sh --no-write > "$T/$st-gate.log" 2>&1)
  else
    (cd "$d" && pnpm_install_retry --ignore-scripts > "$T/$st-install.log" 2>&1) || { rc=$?; echo "STEP pnpm install (exit $rc): $(tail -n 3 "$T/$st-install.log" | tr '\n' ' ')"; return; }
    [[ "$st" == nestjs ]] || stub_ui "$d" || { echo "STEP shadcn stand-ins"; return; }
    (cd "$d" && bash scripts/check-test-count.sh --no-write > "$T/$st-gate.log" 2>&1)
  fi
  echo GATE
  cat "$T/$st-gate.log"
  echo AFTER
  after_removal "$st" "$d"
}

# judge <stack> <when> <gate output> <where the number lives>
judge() {
  local got ran base
  got=$(verdict "$3")
  case "$got" in
    equal) PASS=$((PASS + 1)) ;;
    differs*)
      read -r _ ran base <<< "$got"
      FAIL=$((FAIL + 1))
      echo "FAIL: $1 $2: the baseline is $base but the project runs $ran tests. Fix $4."
      ;;
    *)
      FAIL=$((FAIL + 1))
      echo "FAIL: $1 $2: the gate did not report a count: $(printf '%s\n' "$3" | tail -n 4 | tr '\n' ' ')"
      ;;
  esac
}

stacks=""
for st in nextjs vite-react nestjs fastapi; do
  need="pnpm node python3"
  [[ "$st" == fastapi ]] && need="python3"
  missing=""
  for tool in $need; do command -v "$tool" > /dev/null 2>&1 || missing="$missing $tool"; done
  if [[ -n "$missing" ]]; then
    if [[ "${ALLOW_SKIP_REAL:-}" == 1 ]]; then
      echo "SKIPPED: $st needs$missing, so its baseline was NOT compared with a real scaffold (ALLOW_SKIP_REAL=1)."
    else
      FAIL=$((FAIL + 1))
      echo "FAIL: $st needs$missing. Install it, or set ALLOW_SKIP_REAL=1 to skip."
    fi
    continue
  fi
  stacks="$stacks $st"
  one_stack "$st" > "$T/$st.out" 2>&1 &
done
wait

for st in $stacks; do
  out=$(cat "$T/$st.out")
  if [[ "$out" != GATE* ]]; then
    FAIL=$((FAIL + 1))
    echo "FAIL: $st did not reach the gate: $(printf '%s\n' "$out" | head -n 3 | tr '\n' ' ')"
    continue
  fi
  gate=${out#GATE}
  judge "$st" "as seeded" "${gate%%AFTER*}" "skills/scaffold/$st/template/.claude/test-count.txt"
  judge "$st" "after remove-example" "${gate#*AFTER}" "the tests rows of skills/cleanup/remove-example/$st.manifest"
done

echo "seeded-test-baseline.test: $PASS passed, $FAIL failed"
[[ "$FAIL" -eq 0 ]]
