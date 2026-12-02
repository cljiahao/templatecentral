#!/usr/bin/env bash
# PreToolUse(Edit|Write|NotebookEdit): block secrets and certs, ask before CI and governance edits; fails closed.
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || { echo "BLOCKED: protect-files.sh cannot cd to the project root — refusing the write." >&2; exit 2; }
# Bounded stdin: read in 64 KiB chunks, each waiting at most 5 s, so a hook started without a writer exits instead of hanging and a big payload is not cut by a slow pipe.
# A timed-out read returns above 128 on bash 4 and later; bash 3.2 returns 1, so the elapsed time decides there.
# A chunk read that returns status 0 but short means a raw NUL byte ended it, so the payload is incomplete. The C locale makes -n and ${#} count bytes on every bash.
# The whole read is capped at 60 s; TC_HOOK_INPUT_CAP_S (1 to 59) lowers the cap for tests and nothing raises it. Bash 3.2 (macOS) reads a few MiB per second,
# so a payload too big to arrive within the cap is blocked, never passed; the bash 3.2 path is tested on macOS only.
_cap=60; case "${TC_HOOK_INPUT_CAP_S-}" in [1-9] | [1-5][0-9]) _cap=$TC_HOOK_INPUT_CAP_S ;; esac
_lcs=${LC_ALL+x}; _lcv=${LC_ALL-}; LC_ALL=C; input=''; _t0=$SECONDS
while :; do
  _c0=$SECONDS; IFS= read -r -d '' -t 5 -n 65536 _chunk; _rc=$?; input+=$_chunk
  if [ "$_rc" -ne 0 ]; then { [ "$_rc" -gt 128 ] || [ $((SECONDS - _c0)) -ge 5 ]; } && { echo "BLOCKED: protect-files.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $_cap s) — refusing." >&2; exit 2; }; break; fi
  [ ${#_chunk} -lt 65536 ] && { echo "BLOCKED: protect-files.sh got a NUL byte in its input — refusing." >&2; exit 2; }
  [ $((SECONDS - _t0)) -ge "$_cap" ] && { echo "BLOCKED: protect-files.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $_cap s) — refusing." >&2; exit 2; }
done
if [ -n "$_lcs" ]; then LC_ALL=$_lcv; else unset LC_ALL; fi
# Empty input (no payload at all) is allowed as before, without the parser, so a missing parser cannot turn it into a block.
[ -z "$input" ] && exit 0
file=$(printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{try{const ti=(JSON.parse(b.trim()||'{}').tool_input)||{};process.stdout.write(ti.file_path||ti.notebook_path||ti.path||'')}catch(e){process.exitCode=3}})" 2>/dev/null)
_prc=$?
# Any nonzero status is refused, not waved through: a payload that does not parse (3), and a parser that is missing or crashed (127 and others).
[ "$_prc" -ne 0 ] && { echo "BLOCKED: protect-files.sh could not read its input (it does not parse, or the parser is missing or failed) — refusing the write." >&2; exit 2; }
[ -z "$file" ] && exit 0
# shortp <path> <bytes>: path cut to <bytes> on a UTF-8 boundary with a trailing …, so a hostile long path cannot bloat a block message.
shortp() { S=$1 LC_ALL=C awk -v n="$2" 'function ucut(s, n) { if (length(s) <= n) return s; s = substr(s, 1, n); sub(/[\300-\337]$/, "", s); sub(/[\340-\357][\200-\277]?$/, "", s); sub(/[\360-\367]([\200-\277]([\200-\277])?)?$/, "", s); return s } BEGIN { s = ENVIRON["S"]; t = ucut(s, n); printf "%s%s", t, (t == s ? "" : "…") }' || printf '%s' "$1"; }
# Case-insensitive: macOS treats .ENV and .env as one file.
shopt -s nocasematch
while [[ "$file" == ./* ]]; do file="${file#./}"; done
base="${file##*/}"

# Hard block: .env* except the committed templates
if [[ "$base" == .env* && "$base" != ".env.example" && "$base" != ".env.default" ]]; then
  echo "BLOCKED: writing $(shortp "$base" 80) is not allowed. Add placeholders to .env.example; keep real secrets out of the repo." >&2
  exit 2
fi

# Canonicalise: physical root, symlinked parents and ./.. folded, so no path can disguise the target.
root=$(pwd -P)
case "$file" in /*) abs="$file" ;; *) abs="$root/$file" ;; esac
canon() {
  local d="${1%/*}" r="" n="" s p
  while [ -n "$d" ] && [ ! -d "$d" ]; do r="/${d##*/}$r"; d="${d%/*}"; done
  p=$(cd "${d:-/}" 2>/dev/null && pwd -P) && d="$p"
  r="${r#/}"
  while [ -n "$r" ]; do
    s="${r%%/*}"; case "$r" in */*) r="${r#*/}" ;; *) r="" ;; esac
    case "$s" in ""|.) ;; ..) if [ -n "$n" ]; then n="${n%/*}"; else d="${d%/*}"; fi ;; *) n="$n/$s" ;; esac
  done
  printf '%s' "${d%/}$n/${1##*/}"
}
# Second pass: the folded path may now cross a symlinked dir.
abs=$(canon "$abs"); abs=$(canon "$abs")
rel="${abs#"$root"/}"

if [[ "$rel" == secrets/* || "$rel" == .secrets/* ]]; then
  echo "BLOCKED: $(shortp "$rel" 80) is inside a secrets directory — must never be written by the agent." >&2
  exit 2
elif [[ "$base" =~ \.(pem|key|p12|pfx|secret)$ ]] || [[ "$base" == "credentials.json" || "$base" == ".netrc" || "$base" == ".secrets" ]]; then
  echo "BLOCKED: $(shortp "$rel" 80) is a certificate or credential file — must never be committed." >&2
  exit 2
fi

reason=""
case "$rel" in
  AGENTS.md|*/AGENTS.md|CLAUDE.md|*/CLAUDE.md) reason="agent instruction file — prompt-injection attack surface" ;;
  docs/CONSTITUTION.md|*/docs/CONSTITUTION.md) reason="binding invariants — changes affect every agent" ;;
  .claude/settings.json|*/.claude/settings.json|.claude/settings.local.json|*/.claude/settings.local.json) reason="harness config — an edit can silently disable hooks or add permissions" ;;
  .claude/hooks/*|*/.claude/hooks/*) reason="enforcement hook script — editing it can weaken or disable a guard" ;;
  .claude/agents/code-reviewer.md|*/.claude/agents/code-reviewer.md) reason="review gate reviewer definition — an edit can weaken the review the push gate relies on" ;;
  .claude/agents/*|*/.claude/agents/*) reason="agent definition — editing it can alter subagent tool access/behavior" ;;
  .mcp.json|*/.mcp.json) reason="MCP server config — editing it can register a malicious/exfiltrating server" ;;
  .claude/harness.json|*/.claude/harness.json|.claude/verify-harness.sh|*/.claude/verify-harness.sh|.claude/regen-harness.sh|*/.claude/regen-harness.sh|.claude/ci-gates.sh|*/.claude/ci-gates.sh|.claude/gate-budget.sh|*/.claude/gate-budget.sh|.claude/gates.txt|*/.claude/gates.txt) reason="harness integrity or CI gate script — an edit can defeat drift detection" ;;
  vitest.config.*|*/vitest.config.*|vite.config.*|*/vite.config.*|eslint.config.*|*/eslint.config.*|layers.config.mjs|*/layers.config.mjs|pyproject.toml|*/pyproject.toml|.jscpd.json|*/.jscpd.json|vitest.workspace.*|*/vitest.workspace.*|sonar-project.properties|*/sonar-project.properties) reason="coverage, lint, Sonar or duplication config — a lower threshold or a wider exclude hides untested or unchecked code; the ratchet gate reports it" ;;
  tsconfig.json|*/tsconfig.json|tsconfig.*.json|*/tsconfig.*.json|pyrightconfig.json|*/pyrightconfig.json) reason="type-check config — loosening strictness hides type errors; the ratchet gate reports it" ;;
  pnpm-workspace.yaml|*/pnpm-workspace.yaml|.npmrc|*/.npmrc|.github/dependabot.yml|*/.github/dependabot.yml|.hadolint.yaml|*/.hadolint.yaml|.hadolint.yml|*/.hadolint.yml) reason="supply-chain or lint config — an edit can shorten the release-age wait, allow install scripts, change the registry or silence a Dockerfile rule" ;;
  .claude/registry-hosts.txt|*/.claude/registry-hosts.txt) reason="registry host allow-list — adding a host lets a lockfile pull packages from it" ;;
  .claude/release-age-exclude.txt|*/.claude/release-age-exclude.txt) reason="release-age exclude allow-list — adding a line skips the release-age wait for that package" ;;
  .claude/dep-audit-allow.txt|*/.claude/dep-audit-allow.txt) reason="dependency-audit allowlist — an edit can suppress a known vulnerability" ;;
  .claude/gate-baseline.txt|*/.claude/gate-baseline.txt) reason="gate baseline — an edit can hide known findings from the lint and type gates" ;;
  scripts/gate-baseline.sh|*/scripts/gate-baseline.sh) reason="gate baseline helper — an edit can make the gates pass without checking" ;;
  scripts/gate-baselined.sh|*/scripts/gate-baselined.sh) reason="gate baseline wrapper — an edit can make the gates pass without checking" ;;
  .claude/allowed-licences.txt|*/.claude/allowed-licences.txt|.claude/licence-exceptions.txt|*/.claude/licence-exceptions.txt) reason="licence allow-list — adding a line lets a dependency with that licence ship" ;;
  .claude/change-size-exclude.txt|*/.claude/change-size-exclude.txt) reason="change-size exclude list — a line stops the matching files counting toward the review size budget" ;;
  .claude/bundle-budget.txt|*/.claude/bundle-budget.txt) reason="bundle-size budget — raising it lets the shipped bundle grow" ;;
  .claude/.harness-base/*|*/.claude/.harness-base/*) reason="merge base snapshot — editing it can poison harness re-sync merges" ;;
  Dockerfile|*/Dockerfile) reason="container image definition" ;;
  lefthook.yml|*/lefthook.yml|.gitleaks.toml|*/.gitleaks.toml) reason="git-hook enforcement config — editing it can weaken commit-time guards" ;;
  .claude/comment-hygiene-patterns.txt|*/.claude/comment-hygiene-patterns.txt) reason="comment-hygiene pattern list — an edit can weaken the CI gate" ;;
  .lefthook/*|*/.lefthook/*|.hus[k]y/*|*/.hus[k]y/*) reason="git-hook script — editing it can weaken commit-time guards" ;;
  .github/workflows/*|.github/actions/*|.azuredevops/*|azure-pipelines/*|*/azure-pipelines/*) reason="CI/CD pipeline definition — changes skip or weaken the merge gates" ;;
esac
# Gate scripts and runners are whatever gate-ratchet.sh --list-guarded derives from the tracked tree, run from the project folder or else the git top level; nothing is listed here.
if [[ -z "$reason" ]]; then
  case "$rel" in
    scripts/* | */scripts/* | .claude/* | */.claude/*)
      if git rev-parse --verify -q HEAD >/dev/null 2>&1; then
        gdir=$root
        if [ ! -f scripts/gate-ratchet.sh ]; then gdir=$(cd "$(git rev-parse --show-toplevel 2>/dev/null)" 2>/dev/null && pwd -P); fi
        if guarded=$(cd "$gdir" 2>/dev/null && bash scripts/gate-ratchet.sh --list-guarded HEAD 2>/dev/null) && [ -n "$guarded" ]; then
          if printf '%s\n' "$guarded" | awk -F'\t' -v p="${abs#"$gdir"/}" '$2 == p { hit = 1 } END { exit !hit }'; then reason="gate script or runner the ratchet guards — an edit can defeat a merge gate"; fi
        else
          reason="the guarded set cannot be derived (scripts/gate-ratchet.sh failed or is missing) — approve each edit here"
        fi
      fi
      ;;
  esac
fi
if [[ -z "$reason" && ( "$base" == azure-pipelines*.yml || "$base" == azure-pipelines*.yaml \
   || "$base" == ".gitlab-ci.yml" || "$base" == "Jenkinsfile" ) ]]; then
  reason="CI/CD pipeline definition — changes skip or weaken the merge gates"
fi
if [ -n "$reason" ]; then
  # Emit "ask": exit 1 on PreToolUse never blocks, and runtime-built JSON cannot be broken by a hostile path.
  node -e 'const cp=s=>Array.from(s),head="PROTECTED FILE: ",tail=" — "+process.argv[2]+". Human approval needed.";let a=cp(process.argv[1]);const room=Math.max(0,200-cp(head).length-cp(tail).length);if(a.length>room){const k=Math.max(0,room-1),h=Math.ceil(k/2);a=a.slice(0,h).concat(["…"],a.slice(a.length-(k-h)))}process.stdout.write(JSON.stringify({hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:cp(head+a.join("")+tail).slice(0,200).join("")}})+"\n")' "$rel" "$reason" \
    || { echo "BLOCKED: $(shortp "$rel" 80) is protected ($reason) and the approval prompt could not be built." >&2; exit 2; }
  exit 0
fi
exit 0
