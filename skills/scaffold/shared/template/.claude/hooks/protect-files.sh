#!/usr/bin/env bash
# PreToolUse(Edit|Write|NotebookEdit): block secrets and certs, ask before CI and governance edits; fails closed.
# Threat model: an agent editing a protected file by accident, not a person working around the guard. The path is matched as written,
# with doubled slashes, a leading ./ and the project root cut off. Not caught: a path that reaches a protected file around its name (src/../secrets/k.txt,
# src/../.github/workflows/x.yml, or a symlinked parent directory); a basename match (.env, *.pem) still holds for those.
_hd=${BASH_SOURCE[0]%/*}; [ "$_hd" = "${BASH_SOURCE[0]}" ] && _hd=.; _hd=$(cd "$_hd" 2>/dev/null && pwd)
if ! { . "$_hd/lib-stdin.sh" 2>/dev/null && . "$_hd/lib-json.sh" 2>/dev/null && type tc_read_stdin >/dev/null 2>&1 && type tc_tool_field >/dev/null 2>&1 && type tc_hook_meta >/dev/null 2>&1; }; then echo "BLOCKED: protect-files.sh cannot load its helper libs (lib-stdin.sh, lib-json.sh) — refusing the write." >&2; exit 2; fi
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || { echo "BLOCKED: protect-files.sh cannot cd to the project root — refusing the write." >&2; exit 2; }
# Bounded read (lib-stdin.sh): a payload that is late, cut short or holds a NUL byte is refused.
tc_read_stdin || { echo "BLOCKED: protect-files.sh did not receive its complete input (each chunk within 5 s, all of it within the cap of $TC_STDIN_CAP s) — refusing the write." >&2; exit 2; }
# Empty input (no payload at all) is allowed, without the parser, so a missing parser cannot turn it into a block.
[ -z "$input" ] && exit 0
file=$(tc_tool_field file_path notebook_path path); _prc=$?
[ "$_prc" -ne 0 ] && { echo "BLOCKED: protect-files.sh could not read its input (it does not parse, or the parser is missing or failed) — refusing the write." >&2; exit 2; }
[ -z "$file" ] && exit 0
# Case-insensitive: macOS treats .ENV and .env as one file.
shopt -s nocasematch
sl=/ # replacement in a variable: bash 3.2 keeps the backslash in a literal \/
root=$(pwd -P)
rel=$file
while [[ "$rel" == *//* ]]; do rel="${rel//\/\//$sl}"; done
while [[ "$rel" == ./* ]]; do rel="${rel#./}"; done
pwdl=$PWD
while [[ "$root" == *//* ]]; do root="${root//\/\//$sl}"; done
while [[ "$pwdl" == *//* ]]; do pwdl="${pwdl//\/\//$sl}"; done
rel="${rel#"$root"/}"; rel="${rel#"$pwdl"/}"
case "$rel" in /*) abs="$rel" ;; *) abs="$root/$rel" ;; esac
base="${rel##*/}"

# Hard block: .env* except the committed templates
if [[ "$base" == .env* && "$base" != ".env.example" && "$base" != ".env.default" ]]; then
  echo "BLOCKED: writing ${base:0:80} is not allowed. Add placeholders to .env.example; keep real secrets out of the repo." >&2
  exit 2
fi
if [[ "$rel" == secrets/* || "$rel" == .secrets/* ]]; then
  echo "BLOCKED: ${rel:0:80} is inside a secrets directory — must never be written by the agent." >&2
  exit 2
elif [[ "$base" =~ \.(pem|key|p12|pfx|secret)$ ]] || [[ "$base" == "credentials.json" || "$base" == ".netrc" || "$base" == ".secrets" ]]; then
  echo "BLOCKED: ${rel:0:80} is a certificate or credential file — must never be committed." >&2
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
  .claude/harness.json|*/.claude/harness.json|.claude/verify-harness.sh|*/.claude/verify-harness.sh|.claude/regen-harness.sh|*/.claude/regen-harness.sh|.claude/ci-gates.sh|*/.claude/ci-gates.sh|.claude/gates.txt|*/.claude/gates.txt) reason="harness integrity or CI gate script — an edit can defeat drift detection" ;;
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
# tc-only: nestjs nextjs vite-react
  node -e 'const cp=s=>Array.from(s),head="PROTECTED FILE: ",tail=" — "+process.argv[2]+". Human approval needed.";let a=cp(process.argv[1]);const room=Math.max(0,200-cp(head).length-cp(tail).length);if(a.length>room){const k=Math.max(0,room-1),h=Math.ceil(k/2);a=a.slice(0,h).concat(["…"],a.slice(a.length-(k-h)))}process.stdout.write(JSON.stringify({hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"ask",permissionDecisionReason:cp(head+a.join("")+tail).slice(0,200).join("")}})+"\n")' "$rel" "$reason" \
    || { echo "BLOCKED: ${rel:0:80} is protected ($reason) and the approval prompt could not be built." >&2; exit 2; }
# tc-end
# tc-only: fastapi
  python3 -I -c 'import json,sys,os; d=lambda s: os.fsencode(s).decode("utf-8","replace"); head="PROTECTED FILE: "; tail=" — "+d(sys.argv[2])+". Human approval needed."; a=d(sys.argv[1]); room=max(0,200-len(head)-len(tail)); k=max(0,room-1); h=-(-k//2); a=a if len(a)<=room else a[:h]+"…"+(a[len(a)-(k-h):] if k>h else ""); print(json.dumps({"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"ask","permissionDecisionReason":(head+a+tail)[:200]}}))' "$rel" "$reason" \
    || { echo "BLOCKED: ${rel:0:80} is protected ($reason) and the approval prompt could not be built." >&2; exit 2; }
# tc-end
  exit 0
fi
exit 0
