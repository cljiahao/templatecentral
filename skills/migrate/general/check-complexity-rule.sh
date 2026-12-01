#!/usr/bin/env bash
# Complexity rule check: prove the project's own lint config refuses a new function of complexity 16, in every directory that holds linted source. It never writes to the project.
# Usage: check-complexity-rule.sh <project-dir>
# It lints a copy of one tracked file per directory and per file-name shape (extension suffix, and a name prefix up to the first - or _) with a 16-branch probe function appended, through the project's own eslint (sonarjs/cognitive-complexity) or ruff (C901), so the config is judged as the tool reads it: rule missing or off, limit above 15, warn instead of error, an override or ignore that exempts a directory or a file-name pattern, and a plugin that is not installed all fail.
# Fail closed: the project must be a git work tree; a project whose source files are all untracked fails; a directory or file the config ignores fails unless it is generated or third-party code on a closed allow-list (node_modules, dist, build, out, coverage, .next, .turbo, .cache, .output, storybook-static, vendor, .venv, venv, __pycache__, .tox, site-packages, and *.generated.* *.gen.* *_pb2* files), and each skipped one is named. More than MAXPROBES probe targets also fails, with the unprobed count. A project with no source file of the stack passes with a NOTE.
# Prints PASS or FAIL per item with a fix; exits 1 when any item fails, 2 on a usage error. Needs bash 3.2+, git, and node (TypeScript stacks) or ruff and python3 (Python, python3 reads ruff's JSON). It reads no environment or key file and makes no network call.
set -u

if ! { [ $# -eq 1 ] && [ -d "$1" ]; }; then echo "usage: check-complexity-rule.sh <project-dir>" >&2; exit 2; fi
P=$(cd "$1" && pwd -P) || exit 2
FAILS=0
MAXPROBES=400
ALLOW="node_modules dist build out coverage .next .turbo .cache .output storybook-static vendor .venv venv __pycache__ .tox site-packages"
NL='
'
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2. Fix: $3"; FAILS=$((FAILS + 1)); }
plural() { if [ "$1" = 1 ]; then echo "$2"; else echo "$3"; fi; }
tracked() { git -C "$P" ls-files 2>/dev/null; }
untracked() { git -C "$P" ls-files --others --exclude-standard 2>/dev/null; }
# allowed <path>: generated or third-party code on the closed allow-list.
allowed() {
  local seg b=${1##*/} IFS=/
  for seg in $1; do case " $ALLOW " in *" $seg "*) return 0 ;; esac; done
  case "$b" in *.generated.* | *.gen.* | *_pb2*) return 0 ;; esac
  return 1
}
# key_of <file>: directory, name prefix up to the first - or _, extension suffix: one probe per distinct shape.
key_of() {
  local f=$1 b=${1##*/} d pre="" suf=""
  d=${f%/*}; if [ "$d" = "$f" ]; then d=.; fi
  case "$b" in *.*) suf=${b#*.} ;; esac
  case "$b" in *[-_]*) pre=${b%%[-_]*}; case "$pre" in *.*) pre="" ;; esac ;; esac
  printf '%s|%s|%s' "$d" "$pre" "$suf"
}

check_typescript() {
  local item="complexity rule (eslint sonarjs/cognitive-complexity)" cfg="" n out rc np skipn igb bad over msg="" re='\.(ts|tsx|js|jsx|mjs|cjs|mts|cts)$'
  if ! tracked | grep -Eq "$re"; then
    if untracked | grep -Eq "$re"; then fail "$item" "source files exist but none is tracked by git, so none can be probed" "git add the source files, then run again"; return; fi
    pass "$item: no TypeScript or JavaScript source tracked, nothing to check"; return
  fi
  for n in eslint.config.mjs eslint.config.js eslint.config.cjs eslint.config.ts eslint.config.mts eslint.config.cts; do
    if [ -f "$P/$n" ]; then cfg=$n; break; fi
  done
  if [ -z "$cfg" ]; then
    fail "$item" "no flat eslint.config.* file in the project" "create eslint.config.mjs from the stack's template/eslint.config.mjs and set 'sonarjs/cognitive-complexity': ['error', 15]"
    return
  fi
  if ! command -v node >/dev/null 2>&1; then fail "$item" "node is not installed, so the config cannot be read" "install node, then pnpm install"; return; fi
  out=$(node - "$P" "$MAXPROBES" "$ALLOW" <<'JS' 2>&1
const fs = require("fs"), path = require("path"), { createRequire } = require("module");
const [root, cap, allow] = [process.argv[2], Number(process.argv[3]), new Set(process.argv[4].split(" "))];
const say = (s) => console.log(s);
const allowed = (f) => f.split("/").some((s) => allow.has(s)) || /\.(generated|gen)\.|_pb2/.test(path.basename(f));
const keyOf = (f) => { const b = path.basename(f), i = b.indexOf("."), m = b.match(/^[^.\-_]+[-_]/); return path.dirname(f) + "|" + (m ? m[0] : "") + "|" + (i < 0 ? "" : b.slice(i)); };
(async () => {
  let ESLint;
  try { ({ ESLint } = createRequire(path.join(root, "package.json"))("eslint")); } catch { say("ERR eslint is not installed in the project"); return; }
  const files = require("child_process").execFileSync("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8", maxBuffer: 1 << 28 }).split("\0").filter((f) => /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts)$/.test(f) && !/\.d\.[cm]?ts$/.test(f));
  if (!files.length) { say("NOSRC"); return; }
  const eslint = new ESLint({ cwd: root });
  const first = new Map();
  for (const f of files) { const k = keyOf(f); if (!first.has(k)) first.set(k, f); }
  const depth = (f) => path.dirname(f).split("/").length;
  const cands = [...first.values()].sort((a, b) => depth(a) - depth(b) || (a < b ? -1 : a > b ? 1 : 0));
  const probes = [], skipped = new Set(), ignoredBad = new Set();
  for (const f of cands) {
    if (await eslint.isPathIgnored(path.join(root, f))) { (allowed(f) ? skipped : ignoredBad).add(path.dirname(f)); continue; }
    probes.push(f);
  }
  if (!probes.length) { say("ALLIGNORED"); return; }
  const over = Math.max(0, probes.length - cap);
  const probe = "\nexport function tcComplexityProbe(a) {\n" + Array.from({ length: 16 }, (_, i) => `  if (a === ${i}) { return ${i}; }\n`).join("") + "  return -1;\n}\n";
  const bad = [];
  for (const f of probes.slice(0, cap)) {
    const text = fs.readFileSync(path.join(root, f), "utf8"), start = text.split("\n").length;
    let res;
    try { [res] = await eslint.lintText(text + probe, { filePath: path.join(root, f) }); } catch (e) { say("ERR eslint could not run on " + f + ": " + String(e.message).split("\n")[0]); return; }
    const hits = res.messages.filter((m) => m.ruleId === "sonarjs/cognitive-complexity" && m.line > start);
    if (hits.some((m) => m.severity === 2)) continue;
    if (hits.length) bad.push(f + " (warn)");
    else if (res.messages.some((m) => m.fatal)) { say("ERR eslint could not parse " + f + ": " + res.messages.find((m) => m.fatal).message); return; }
    else bad.push(f);
  }
  const cut = (a) => a.slice(0, 5).join(", ") + (a.length > 5 ? ` and ${a.length - 5} more` : "");
  say(["RES", Math.min(probes.length, cap), cut([...skipped]), cut([...ignoredBad]), cut(bad), over].join("|"));
})();
JS
  )
  rc=$?
  case "$out" in
    NOSRC) pass "$item: no TypeScript or JavaScript source tracked, nothing to check" ;;
    ALLIGNORED) fail "$item" "every tracked source directory is ignored by the eslint config, so new code is never linted" "remove the ignores for project code; keep one only for generated or third-party code" ;;
    ERR*) fail "$item" "${out#ERR }" "pnpm install, then fix the eslint config so it loads; the plugin eslint-plugin-sonarjs must be installed" ;;
    RES\|*)
      IFS='|' read -r _ np skipn igb bad over <<EOF
$out
EOF
      if [ -n "$bad" ]; then msg="a new function of complexity 16 is not refused in: ${bad} (rule missing or off, limit above 15, warn instead of error, or an override)"; fi
      if [ -n "$igb" ]; then msg="${msg:+$msg; }the config ignores project code in: ${igb}"; fi
      if [ "${over:-0}" -gt 0 ]; then msg="${msg:+$msg; }${over} more probe targets than the cap of ${MAXPROBES} were not probed"; fi
      if [ -n "$msg" ]; then
        fail "$item" "$msg" "set 'sonarjs/cognitive-complexity': ['error', 15] and remove any override or ignore that turns it off or relaxes it (an ignore is allowed only for generated or third-party code); a looser limit the project had is raised to 15 and the user is told the old value"
      else
        n=""; if [ -n "$skipn" ]; then n=" (ignored as generated or third-party: $skipn)"; fi
        pass "$item: a complexity-16 probe is refused as an error for $np file $(plural "$np" shape shapes)$n"
      fi ;;
    *) fail "$item" "the probe gave no answer (exit $rc): $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)" "run pnpm install and retry" ;;
  esac
}

check_python() {
  local item="complexity rule (ruff C901)" ruff="" probe n listed f key out bad="" xbad="" xskip="" checked=0 over=0 text start msg="" seen="$NL" dirs
  local files; files=$(tracked | grep '\.py$' || true)
  if [ -z "$files" ]; then
    if untracked | grep -q '\.py$'; then fail "$item" "Python files exist but none is tracked by git, so none can be probed" "git add the source files, then run again"; return; fi
    pass "$item: no Python source tracked, nothing to check"; return
  fi
  if [ -x "$P/.venv/bin/ruff" ]; then ruff="$P/.venv/bin/ruff"; else ruff=$(command -v ruff || true); fi
  if [ -z "$ruff" ]; then fail "$item" "ruff is not installed, so the config cannot be read" "install the project's dev dependencies (ruff)"; return; fi
  if ! command -v python3 >/dev/null 2>&1; then fail "$item" "python3 is not installed, so ruff's JSON output cannot be read" "install python3"; return; fi
  listed=$(cd "$P" && git ls-files -z -- '*.py' | xargs -0 "$ruff" check --no-cache --force-exclude --show-files 2>/dev/null) || { fail "$item" "ruff could not list the files it lints" "fix the ruff config so 'ruff check' runs"; return; }
  listed=$(printf '%s\n' "$listed" | sed "s|^$P/||")
  if [ -z "$listed" ]; then fail "$item" "every tracked Python file is excluded from ruff, so new code is never linted" "remove the excludes for project code; keep one only for generated or third-party code"; return; fi
  probe=$(printf '\ndef tc_complexity_probe(a):\n'; n=0; while [ $n -lt 15 ]; do printf '    if a == %s:\n        return %s\n' "$n" "$n"; n=$((n + 1)); done; printf '    return -1\n')
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    case "$NL$listed$NL" in
      *"$NL$f$NL"*) key="$(key_of "$f")|in" ;;
      *) key="$(key_of "$f")|out" ;;
    esac
    case "$seen" in *"$NL$key$NL"*) continue ;; esac
    seen="$seen$key$NL"
    dirs=${f%/*}; if [ "$dirs" = "$f" ]; then dirs=.; fi
    case "$key" in
      *"|out")
        if allowed "$f"; then xskip="$xskip $dirs"; else xbad="$xbad $dirs"; fi
        continue ;;
    esac
    if [ "$checked" -ge "$MAXPROBES" ]; then over=$((over + 1)); continue; fi
    checked=$((checked + 1))
    text=$(cat "$P/$f"); start=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
    out=$(cd "$P" && { printf '%s\n' "$text"; printf '%s\n' "$probe"; } | "$ruff" check --no-cache --stdin-filename "$f" --output-format json - 2>/dev/null)
    if ! printf '%s' "$out" | grep -q '"code": *"C901"'; then bad="$bad $f"; continue; fi
    if ! printf '%s' "$out" | python3 -c 'import json,sys; s=int(sys.argv[1]); sys.exit(0 if any(m.get("code")=="C901" and m["location"]["row"]>s for m in json.load(sys.stdin)) else 1)' "$start" 2>/dev/null; then bad="$bad $f"; fi
  done <<EOF
$files
EOF
  if [ -n "$bad" ]; then msg="a new function of complexity 16 is not refused in:${bad} (C901 not selected, limit above 15, or a per-file ignore)"; fi
  if [ -n "$xbad" ]; then msg="${msg:+$msg; }ruff excludes project code in:${xbad}"; fi
  if [ "$over" -gt 0 ]; then msg="${msg:+$msg; }${over} more probe targets than the cap of ${MAXPROBES} were not probed"; fi
  if [ -n "$msg" ]; then
    fail "$item" "$msg" "select C901 and set [tool.ruff.lint.mccabe] max-complexity = 15 (or the same keys in ruff.toml), and remove any per-file ignore of C901 or exclude of project code (an exclude is allowed only for generated or third-party code); a looser limit the project had is raised to 15 and the user is told the old value"
  else
    n=""; if [ -n "$xskip" ]; then n=" (excluded as generated or third-party:$xskip)"; fi
    pass "$item: a complexity-16 probe is refused for $checked file $(plural "$checked" shape shapes)$n"
  fi
}

haspy=0
if [ -f "$P/pyproject.toml" ] || [ -f "$P/ruff.toml" ] || [ -f "$P/.ruff.toml" ] || ls "$P"/requirements*.txt >/dev/null 2>&1; then haspy=1; fi
if [ -f "$P/package.json" ] || [ "$haspy" -eq 1 ]; then
  if ! git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    fail "complexity rule" "the project is not inside a git work tree, so no tracked source can be probed" "run git init, git add the source files and commit, then run again"
    echo "FAIL: $FAILS complexity item(s)."; exit 1
  fi
fi
ran=0
if [ -f "$P/package.json" ]; then ran=1; check_typescript; fi
if [ "$haspy" -eq 1 ]; then
  if [ ! -f "$P/package.json" ] || tracked | grep -q '\.py$'; then ran=1; check_python; fi
fi
if [ "$ran" -ne 1 ]; then echo "NOTE: no package.json or Python project files; the complexity rule was not checked."; fi
if [ "$FAILS" -gt 0 ]; then echo "FAIL: $FAILS complexity item(s)."; exit 1; fi
exit 0
