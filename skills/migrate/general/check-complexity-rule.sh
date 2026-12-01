#!/usr/bin/env bash
# Complexity rule check: prove the project's own lint config refuses a new function of complexity 16, in every directory that holds linted source. It never writes to the project.
# Usage: check-complexity-rule.sh <project-dir>
# It lints a copy of one tracked file per directory with a 16-branch probe function appended, through the project's own eslint (sonarjs/cognitive-complexity) or ruff (C901), so the config is judged as the tool reads it: rule missing or off, limit above 15, warn instead of error, an override or ignore that exempts a directory, and a plugin that is not installed all fail.
# A directory the config ignores or excludes is skipped and counted in one NOTE line. A project with no tracked source file of the stack passes with a NOTE.
# Prints PASS or FAIL per item with a fix; exits 1 when any item fails, 2 on a usage error. Needs bash 3.2+, git, and node (TypeScript stacks) or ruff (Python). It reads no environment or key file and makes no network call.
set -u

if ! { [ $# -eq 1 ] && [ -d "$1" ]; }; then echo "usage: check-complexity-rule.sh <project-dir>" >&2; exit 2; fi
P=$(cd "$1" && pwd -P) || exit 2
FAILS=0
MAXDIRS=100
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2. Fix: $3"; FAILS=$((FAILS + 1)); }
tracked() { git -C "$P" ls-files -z 2>/dev/null | tr '\0' '\n'; }

check_typescript() {
  local item="complexity rule (eslint sonarjs/cognitive-complexity)" cfg="" n out rc nd ni
  if ! tracked | grep -Eq '\.(ts|tsx|js|jsx|mjs|cjs|mts|cts)$'; then pass "$item: no TypeScript or JavaScript source tracked, nothing to check"; return; fi
  for n in eslint.config.mjs eslint.config.js eslint.config.cjs eslint.config.ts eslint.config.mts eslint.config.cts; do
    [ -f "$P/$n" ] && cfg=$n && break
  done
  if [ -z "$cfg" ]; then
    fail "$item" "no flat eslint.config.* file in the project" "create eslint.config.mjs from the stack's template/eslint.config.mjs and set 'sonarjs/cognitive-complexity': ['error', 15]"
    return
  fi
  if ! command -v node >/dev/null 2>&1; then fail "$item" "node is not installed, so the config cannot be read" "install node, then pnpm install"; return; fi
  out=$(node - "$P" "$MAXDIRS" <<'JS' 2>&1
const fs = require("fs"), path = require("path"), { createRequire } = require("module");
const [root, cap] = [process.argv[2], Number(process.argv[3])];
const say = (s) => console.log(s);
(async () => {
  let ESLint;
  try { ({ ESLint } = createRequire(path.join(root, "package.json"))("eslint")); } catch { say("ERR eslint is not installed in the project"); return; }
  const files = require("child_process").execFileSync("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8", maxBuffer: 1 << 28 }).split("\0").filter((f) => /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts)$/.test(f) && !/\.d\.[cm]?ts$/.test(f));
  if (!files.length) { say("NOSRC"); return; }
  const eslint = new ESLint({ cwd: root });
  const dirs = new Map(), skipped = new Set();
  for (const f of files) {
    const d = path.dirname(f);
    if (dirs.has(d) || skipped.has(d)) continue;
    if (await eslint.isPathIgnored(path.join(root, f))) continue;
    dirs.set(d, f);
  }
  for (const f of files) { const d = path.dirname(f); if (!dirs.has(d)) skipped.add(d); }
  const order = [...dirs.keys()].sort((a, b) => a.split("/").length - b.split("/").length || (a < b ? -1 : 1)).slice(0, cap);
  if (!order.length) { say("ALLIGNORED"); return; }
  const probe = "\nexport function tcComplexityProbe(a) {\n" + Array.from({ length: 16 }, (_, i) => `  if (a === ${i}) { return ${i}; }\n`).join("") + "  return -1;\n}\n";
  const bad = [];
  for (const d of order) {
    const f = dirs.get(d), text = fs.readFileSync(path.join(root, f), "utf8"), start = text.split("\n").length;
    let res;
    try { [res] = await eslint.lintText(text + probe, { filePath: path.join(root, f) }); } catch (e) { say("ERR eslint could not run on " + f + ": " + String(e.message).split("\n")[0]); return; }
    const hits = res.messages.filter((m) => m.ruleId === "sonarjs/cognitive-complexity" && m.line > start);
    if (hits.some((m) => m.severity === 2)) continue;
    if (hits.length) bad.push(d + " (warn)");
    else if (res.messages.some((m) => m.fatal)) { say("ERR eslint could not parse " + f + ": " + res.messages.find((m) => m.fatal).message); return; }
    else bad.push(d);
  }
  if (bad.length) say("BAD " + bad.slice(0, 5).join(", ") + (bad.length > 5 ? ` and ${bad.length - 5} more` : ""));
  else say("OK " + order.length + " " + skipped.size);
})();
JS
  )
  rc=$?
  case "$out" in
    NOSRC) pass "$item: no TypeScript or JavaScript source tracked, nothing to check" ;;
    ALLIGNORED) fail "$item" "every tracked source directory is ignored by the eslint config, so new code is never linted" "remove the ignores for project code; keep one only for generated or third-party code" ;;
    ERR*) fail "$item" "${out#ERR }" "pnpm install, then fix the eslint config so it loads; the plugin eslint-plugin-sonarjs must be installed" ;;
    BAD*) fail "$item" "a new function of complexity 16 is not refused in: ${out#BAD } (rule missing or off, limit above 15, warn instead of error, or an override)" "set 'sonarjs/cognitive-complexity': ['error', 15] and remove any override that turns it off or relaxes it; a looser limit the project had is raised to 15 and the user is told the old value" ;;
    OK*) nd=${out#OK }; ni=${nd#* }; nd=${nd% *}; pass "$item: a complexity-16 probe is refused as an error in $nd source director$( [ "$nd" = 1 ] && echo y || echo ies ) ($ni ignored by the config)" ;;
    *) fail "$item" "the probe gave no answer (exit $rc): $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)" "run pnpm install and retry" ;;
  esac
}

check_python() {
  local item="complexity rule (ruff C901)" ruff="" probe n listed f dir text start out bad="" checked=0 total=0 skipped
  local files; files=$(tracked | grep '\.py$' || true)
  if [ -z "$files" ]; then pass "$item: no Python source tracked, nothing to check"; return; fi
  if [ -x "$P/.venv/bin/ruff" ]; then ruff="$P/.venv/bin/ruff"; else ruff=$(command -v ruff || true); fi
  if [ -z "$ruff" ]; then fail "$item" "ruff is not installed, so the config cannot be read" "install the project's dev dependencies (ruff)"; return; fi
  listed=$(cd "$P" && printf '%s\n' "$files" | xargs "$ruff" check --no-cache --force-exclude --show-files 2>/dev/null) || { fail "$item" "ruff could not list the files it lints" "fix the ruff config so 'ruff check' runs"; return; }
  [ -n "$listed" ] || { fail "$item" "every tracked Python file is excluded from ruff, so new code is never linted" "remove the excludes for project code; keep one only for generated or third-party code"; return; }
  probe=$(printf '\ndef tc_complexity_probe(a):\n'; n=0; while [ $n -lt 15 ]; do printf '    if a == %s:\n        return %s\n' "$n" "$n"; n=$((n + 1)); done; printf '    return -1\n')
  local seen=" "
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    f=${f#"$P"/}
    dir=$(dirname "$f")
    case "$seen" in *" $dir "*) continue ;; esac
    seen="$seen$dir "; total=$((total + 1))
    [ "$checked" -lt "$MAXDIRS" ] || continue
    checked=$((checked + 1))
    text=$(cat "$P/$f"); start=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
    out=$(cd "$P" && { printf '%s\n' "$text"; printf '%s\n' "$probe"; } | "$ruff" check --no-cache --stdin-filename "$f" --output-format json - 2>/dev/null)
    if ! printf '%s' "$out" | grep -q '"code": *"C901"'; then bad="$bad $dir"; continue; fi
    printf '%s' "$out" | python3 -c 'import json,sys; s=int(sys.argv[1]); sys.exit(0 if any(m.get("code")=="C901" and m["location"]["row"]>s for m in json.load(sys.stdin)) else 1)' "$start" 2>/dev/null || bad="$bad $dir"
  done <<EOF
$listed
EOF
  skipped=$(printf '%s\n' "$files" | xargs -n1 dirname | sort -u | wc -l | tr -d ' ')
  if [ -n "$bad" ]; then
    fail "$item" "a new function of complexity 16 is not refused in:${bad} (C901 not selected, limit above 15, or a per-file ignore)" "select C901 and set [tool.ruff.lint.mccabe] max-complexity = 15 (or the same keys in ruff.toml), and remove any per-file ignore of C901; a looser limit the project had is raised to 15 and the user is told the old value"
  else
    pass "$item: a complexity-16 probe is refused in $checked director$( [ "$checked" = 1 ] && echo y || echo ies ) ($skipped hold tracked Python)"
  fi
}

ran=0
if [ -f "$P/package.json" ]; then ran=1; check_typescript; fi
if [ -f "$P/pyproject.toml" ] || [ -f "$P/ruff.toml" ] || [ -f "$P/.ruff.toml" ] || ls "$P"/requirements*.txt >/dev/null 2>&1; then
  if [ ! -f "$P/package.json" ] || tracked | grep -q '\.py$'; then ran=1; check_python; fi
fi
[ "$ran" -eq 1 ] || echo "NOTE: no package.json or Python project files; the complexity rule was not checked."
if [ "$FAILS" -gt 0 ]; then echo "FAIL: $FAILS complexity item(s)."; exit 1; fi
exit 0
