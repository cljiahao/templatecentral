#!/usr/bin/env bash
# Complexity rule check: prove the project's own lint config refuses a new function of complexity 16, in every directory that holds linted source. It never writes to the project.
# Usage: check-complexity-rule.sh <project-dir>
#        check-complexity-rule.sh --refused-allow <project-dir>   prints each .claude/complexity-ignore-allow.txt entry this check would refuse as project source (tracked or not), one per line; judges nothing else and never writes. harness-refresh.sh filters what it records through it.
# It lints a copy of every tracked source file (up to MAXPROBES) with a 16-branch probe function appended, through the project's own eslint (sonarjs/cognitive-complexity) or ruff (C901), so the config is judged as the tool reads it: rule missing or off, limit above 15, warn instead of error, an override or ignore that exempts a directory, a file or a file-name pattern, an inline disable comment, and a plugin that is not installed all fail.
# Fail closed: the project must be a git work tree; a project whose source files are all untracked fails; a file the config ignores or excludes fails unless it is (a) under a top-level directory of the project root on a closed allow-list (node_modules, dist, build, out, coverage, .next, .turbo, .cache, .output, storybook-static, vendor, .venv, venv, __pycache__, .tox, site-packages) or a protobuf output named *_pb2.py, *_pb2.pyi, *_pb2_grpc.py or *_pb2_grpc.pyi, (b) a seeded harness helper: a path that the plugin's seeded-files.sh lists for the project (recorded hash matches) and the plugin itself ships with the same sha256, or (c) a root-level tooling config file named exactly (eslint|vite|vitest|next|postcss|tailwind|layers).config[.e2e].(js|cjs|mjs|ts|cts|mts), whether the config ignores it or simply does not lint it; each skipped path is named. More than MAXPROBES probe targets also fails, with the unprobed count. A project with no source file of the stack passes with a NOTE.
# Allow-list of ignores (the only ones accepted): seeded paths (see (b)), anything under .claude/.harness-base/ (the plugin's base copies for the three-way merge), build outputs and generated code (the closed list in (a)), and vendored or static asset directories only when each is named in .claude/complexity-ignore-allow.txt, a git-tracked file the user commits (one project-relative directory per line, # comments; a directory is a plain path, never a glob, ., .. or an absolute path; a bad line fails the check). Harness-owned paths: everything under .claude/ (hooks, scripts, base copies) is harness territory, not project source, so an ignore that covers only .claude/** or .claude/hooks/** passes; the files under it are listed as skipped. An ignore of anything else that holds project code still fails.
# Catches: (1) a tracked source file of any JS or TS extension (js jsx mjs cjs ts tsx mts cts) that the rule does not reach, (2) an ignore that covers project-authored code, (3) a rule severity off or warn, or a threshold above 15.
# Will not catch: code outside the lint config's file set entirely, such as a separate package that has its own eslint or ruff config, and code that no config of this project's root reads at all.
# Prints PASS or FAIL per item with a fix; exits 1 when any item fails, 2 on a usage error. Needs bash 3.2+, git, and node (TypeScript stacks) or ruff and python3 (Python, python3 reads ruff's JSON). It reads no environment or key file and makes no network call.
set -u

REFUSED_ONLY=0
if [ "${1:-}" = --refused-allow ]; then REFUSED_ONLY=1; shift; fi
if ! { [ $# -eq 1 ] && [ -d "$1" ]; }; then echo "usage: check-complexity-rule.sh [--refused-allow] <project-dir>" >&2; exit 2; fi
P=$(cd "$1" && pwd -P) || exit 2
FAILS=0
MAXPROBES=2000
ALLOW="node_modules dist build out coverage .next .turbo .cache .output storybook-static vendor .venv venv __pycache__ .tox site-packages"
NL='
'
pass() { echo "PASS $1"; }
fail() { echo "FAIL $1: $2. Fix: $3"; FAILS=$((FAILS + 1)); }
plural() { if [ "$1" = 1 ]; then echo "$2"; else echo "$3"; fi; }
HERE=$(cd "$(dirname "$0")" && pwd -P)
SHARED=$HERE/../../scaffold/shared
tracked() { git -C "$P" -c core.quotePath=false ls-files 2>/dev/null; }
untracked() { git -C "$P" -c core.quotePath=false ls-files --others --exclude-standard 2>/dev/null; }
# seeded_exempt: the project's seeded harness helpers (seeded-files.sh list, hash-checked by that script) that the plugin ships byte for byte. Any failure exempts nothing.
seeded_exempt() {
  local seeder=$SHARED/template/scripts/seeded-files.sh list mirror m base pairs paths hashes
  if [ ! -f "$seeder" ]; then return 0; fi
  list=$(bash "$seeder" list "$P" 2>/dev/null) || return 0
  if [ -z "$list" ]; then return 0; fi
  mirror=$(bash "$seeder" mirror "$P" 2>/dev/null) || mirror=
  pairs=
  for m in "$SHARED/template.manifest" "$SHARED"/../*/template.manifest; do
    if [ ! -f "$m" ]; then continue; fi
    base=$(dirname "$m")
    pairs=$pairs$(W=$list awk -v base="$base" 'BEGIN { n = split(ENVIRON["W"], a, "\n"); for (i = 1; i <= n; i++) want[a[i]] = 1 }
      /^#/ || NF == 0 { next }
      { d = $1; sub(/^[^\/]*\//, "", d); if ($1 ~ /^template-ci\//) sub(/^[^\/]*\//, "", d); sub(/\.tmpl$/, "", d); if ((d in want) && !(d in seen)) { seen[d] = 1; print d "\t" base "/" $1 } }' "$m")$NL
  done
  if [ -z "$pairs" ]; then return 0; fi
  paths=$(PAIRS=$pairs PROOT=$P awk 'BEGIN { n = split(ENVIRON["PAIRS"], pr, "\n"); for (i = 1; i <= n; i++) { if (pr[i] == "") continue; split(pr[i], q, "\t"); print ENVIRON["PROOT"] "/" q[1]; print q[2] } }')
  if command -v shasum >/dev/null 2>&1; then
    hashes=$(printf '%s\n' "$paths" | tr '\n' '\0' | xargs -0 shasum -a 256 -- 2>/dev/null)
  else
    hashes=$(printf '%s\n' "$paths" | tr '\n' '\0' | xargs -0 sha256sum -- 2>/dev/null)
  fi
  printf '%s\n' "$hashes" | PAIRS=$pairs MIRROR=$mirror PROOT=$P awk 'BEGIN { n = split(ENVIRON["PAIRS"], pr, "\n"); m = split(ENVIRON["MIRROR"], mr, "\n"); for (i = 1; i <= m; i++) inm[mr[i]] = 1 }
    { hs[substr($0, 67)] = substr($0, 1, 64) }
    END { for (i = 1; i <= n; i++) { if (pr[i] == "") continue; split(pr[i], q, "\t"); d = q[1]; hp = hs[ENVIRON["PROOT"] "/" d]
      if (hp != "" && hp == hs[q[2]] && !(d in done)) { done[d] = 1; print d; if ((".claude/.harness-base/" d) in inm) print ".claude/.harness-base/" d } } }'
}
# allowed <path>: generated or third-party code on the closed allow-list, anchored at the project root (src/build/ is not build/).
allowed() {
  local top=${1%%/*} b=${1##*/}
  if [ "$top" != "$1" ]; then case " $ALLOW " in *" $top "*) return 0 ;; esac; fi
  case "$b" in *_pb2.py | *_pb2.pyi | *_pb2_grpc.py | *_pb2_grpc.pyi) return 0 ;; esac
  case "$1" in .claude/*) return 0 ;; esac
  while IFS= read -r top; do
    if [ -n "$top" ] && [ "${1#"$top"/}" != "$1" ]; then return 0; fi
  done <<ALLOWED_DIRS
$UALLOW
ALLOWED_DIRS
  return 1
}
# srcroots: the directories that hold the project's own source, one per line: the stack's standard roots, the literal leading directories of every include and rootDir of the root tsconfig*.json files, and the top-level Python packages (a directory with an __init__.py whose parent is the project root or src). An allow-list entry may not be, sit inside, or contain one of them.
srcroots() {
  local f d js
  printf '%s\n' src app pages lib test tests e2e
  IFS= read -r -d '' js <<'JS' || true
        let t = require("fs").readFileSync(process.argv[1], "utf8"), j;
        t = t.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"\\])\/\/.*$/gm, "$1").replace(/,(\s*[}\]])/g, "$1");
        try { j = JSON.parse(t); } catch (e) { process.exit(0); }
        const o = j.compilerOptions || {}, v = [].concat(j.include || [], o.rootDir || [], o.rootDirs || []);
        for (const x of v) {
          if (typeof x !== "string") continue;
          const segs = []; for (const g of x.replace(/^(\.\/)+/, "").split("/")) { if (/[*?[{]/.test(g) || g === "" || g === "." || g === "..") break; segs.push(g); }
          let d = segs.join("/");
          if (/\.[A-Za-z0-9]+$/.test(segs[segs.length - 1] || "")) d = segs.slice(0, -1).join("/");
          if (d && /^[A-Za-z0-9._@-]+(\/[A-Za-z0-9._@-]+)*$/.test(d)) console.log(d);
        }
JS
  if command -v node >/dev/null 2>&1; then
    for f in "$P"/tsconfig*.json; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      node -e "$js" "$f" 2>/dev/null
    done
  fi
  tracked | grep -E '(^|/)__init__\.py$' | while IFS= read -r f; do
    d=${f%/__init__.py}; [ "$d" != "$f" ] || continue
    case "$d" in */*/*) ;; src/*) printf '%s\n' "$d" ;; */*) ;; *) printf '%s\n' "$d" ;; esac
  done
}
# allow_verdict <entry> <roots>: the ONE accept/refuse predicate for an allow-list entry, shared by the gate (userallow) and
# the refresh route (refused_allow). Strips a trailing /** and /, then prints "plain" (accepted), "root:<r>" (is, sits inside
# or contains the project source root <r>) or "notplain" (not a plain relative directory). It never checks git: the "not
# tracked by git" test lives only in userallow (the gate path); the refresh runs before the user commits the file, so it skips it.
allow_verdict() {
  local l=$1 roots=$2 r
  l=${l%/\*\*}; l=${l%/}
  if printf '%s' "$l" | grep -Eq '^[A-Za-z0-9._@-]+(/[A-Za-z0-9._@-]+)*$' && ! printf '%s' "$l" | grep -Eq '(^|/)\.\.?(/|$)'; then
    r=$(printf '%s\n' "$roots" | awk -v e="$l" '$0 == e || index(e, $0 "/") == 1 || index($0, e "/") == 1 { print; exit }')
    if [ -n "$r" ]; then printf 'root:%s\n' "$r"; else printf 'plain\n'; fi
  else printf 'notplain\n'; fi
}
# userallow: the project's own allow-list of vendored or static asset directories (.claude/complexity-ignore-allow.txt).
userallow() {
  local f=.claude/complexity-ignore-allow.txt l e v roots
  if [ ! -f "$P/$f" ] || [ -L "$P/$f" ]; then return 0; fi
  if ! git -C "$P" ls-files --error-unmatch -- "$f" >/dev/null 2>&1; then echo "BAD:$f is not tracked by git (git add it, the user commits it)"; return 0; fi
  roots=$(srcroots | sort -u)
  while IFS= read -r l || [ -n "$l" ]; do
    l=${l%$'\r'}
    case "$l" in '' | '#'*) continue ;; esac
    e=${l%/\*\*}; e=${e%/}
    v=$(allow_verdict "$l" "$roots")
    case "$v" in
      plain) printf '%s\n' "$e" ;;
      root:*) echo "BAD:entry '$e' is, sits inside or contains the project source root '${v#root:}'; the allow-list is for vendored or static asset directories, never project source" ;;
      *) echo "BAD:entry '$e' is not a plain relative directory" ;;
    esac
  done <"$P/$f"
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
  if [ -n "$UABAD" ]; then fail "$item" "$UABAD" "fix .claude/complexity-ignore-allow.txt: one plain project-relative directory per line (vendored or static asset code only), committed to git"; return; fi
  out=$(node - "$P" "$MAXPROBES" "$ALLOW" "$SEEDED" "$UALLOW" <<'JS' 2>&1
const fs = require("fs"), path = require("path"), { createRequire } = require("module");
const [root, cap, allow, exempt, userDirs] = [process.argv[2], Number(process.argv[3]), new Set(process.argv[4].split(" ")), new Set(process.argv[5].split("\n").filter(Boolean)), process.argv[6].split("\n").filter(Boolean)];
const BASE = ".claude/.harness-base/";
const userDir = (f) => userDirs.find((d) => f.startsWith(d + "/"));
const say = (s) => console.log(s);
const rootCfg = (f) => /^(eslint|vite|vitest|next|postcss|tailwind|layers|jest|playwright|prettier|babel|tsup)\.config(\.e2e)?\.(js|cjs|mjs|ts|cts|mts)$/.test(f) || /^\.(prettierrc|babelrc)\.(js|cjs|mjs)$/.test(f);
const skipName = (f) => { const top = f.split("/")[0]; return f.includes("/") && allow.has(top) ? top : f.startsWith(BASE) ? BASE + "**" : f.startsWith(".claude/") ? ".claude/**" : userDir(f) || f; };
const allowedFile = (f) => (f.includes("/") && allow.has(f.split("/")[0])) || f.startsWith(BASE) || f.startsWith(".claude/") || !!userDir(f) || exempt.has(f) || rootCfg(f);
(async () => {
  let ESLint;
  try { ({ ESLint } = createRequire(path.join(root, "package.json"))("eslint")); } catch { say("ERR eslint is not installed in the project"); return; }
  const files = require("child_process").execFileSync("git", ["-C", root, "ls-files", "-z"], { encoding: "utf8", maxBuffer: 1 << 28 }).split("\0").filter((f) => /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts)$/.test(f) && !/\.d\.[cm]?ts$/.test(f));
  if (!files.some((f) => !(exempt.has(f) || rootCfg(f) || f.startsWith(BASE)))) { say("NOSRC"); return; }
  const eslint = new ESLint({ cwd: root });
  const depth = (f) => f.split("/").length;
  const sorted = files.slice().sort((a, b) => depth(a) - depth(b) || (a < b ? -1 : a > b ? 1 : 0));
  const probes = [], skipped = new Set(), ignoredBad = new Set();
  for (const f of sorted) {
    if (await eslint.isPathIgnored(path.join(root, f))) { if (allowedFile(f)) skipped.add(skipName(f)); else ignoredBad.add(f); continue; }
    probes.push(f);
  }
  if (!probes.length) { say("ALLIGNORED"); return; }
  const over = Math.max(0, probes.length - cap);
  const probe = "\nfunction tcComplexityProbe(a) {\n" + Array.from({ length: 16 }, (_, i) => `  if (a === ${i}) { return ${i}; }\n`).join("") + "  return -1;\n}\n";
  const bad = [];
  // Files that eslint resolves to the same config (same extension, same merged rules, languageOptions and settings) judge a probe alike, so one probe per group proves the group. A group whose probe is refused is done; any other group is probed file by file, as every file once was. A file holding an eslint directive comment is always probed whole, because the directive can exempt the probe.
  const sig = async (f) => JSON.stringify([path.extname(f), await eslint.calculateConfigForFile(path.join(root, f))], (k, v) => (typeof v === "function" ? "fn" : v && typeof v === "object" && !Array.isArray(v) && k === "plugins" ? Object.keys(v) : v));
  const groups = new Map(), singles = [];
  for (const f of probes.slice(0, cap)) {
    if (fs.readFileSync(path.join(root, f), "utf8").includes("eslint")) { singles.push(f); continue; }
    let key; try { key = await sig(f); } catch { singles.push(f); continue; }
    if (!groups.has(key)) groups.set(key, []);
    groups.get(key).push(f);
  }
  const parserFor = async (f) => {
    try {
      const lo = (await eslint.calculateConfigForFile(path.join(root, f))).languageOptions || {};
      const po = { ...(lo.parserOptions || {}), ecmaVersion: lo.ecmaVersion, sourceType: lo.sourceType };
      delete po.project; delete po.projectService;
      let parser = lo.parser;
      if (!parser) parser = createRequire(require.resolve("eslint", { paths: [root] }))("espree");
      const fn = parser.parseForESLint || parser.parse;
      if (typeof fn !== "function") return null;
      return (text, file) => fn.call(parser, text, { ...po, filePath: file, loc: true, range: true });
    } catch { return null; }
  };
  const lintOne = async (f, whole) => {
    const text = whole ? fs.readFileSync(path.join(root, f), "utf8") : "", start = text.split("\n").length;
    let res;
    try { [res] = await eslint.lintText(text + probe, { filePath: path.join(root, f) }); } catch (e) { say("ERR eslint could not run on " + f + ": " + String(e.message).split("\n")[0]); return null; }
    const hits = res.messages.filter((m) => m.ruleId === "sonarjs/cognitive-complexity" && m.line > start);
    if (hits.some((m) => m.severity === 2)) return "ok";
    if (hits.length) bad.push(f + " (warn)");
    else if (res.messages.some((m) => m.fatal)) { say("ERR eslint could not parse " + f + ": " + res.messages.find((m) => m.fatal).message); return null; }
    else if (exempt.has(f) || rootCfg(f)) skipped.add(f);
    else bad.push(f);
    return "bad";
  };
  for (const f of singles) if ((await lintOne(f, true)) === null) return;
  for (const members of groups.values()) {
    const before = bad.length;
    const r = await lintOne(members[0], false);
    if (r === null) return;
    if (r === "ok") {
      // The grouped probe proves the rule; each other member must still parse as the old whole-file probe required, so parse its own text with the group parser (syntax only, no rules, no type check); where no parser can be reached the member is linted whole.
      const parse = await parserFor(members[0]);
      for (const f of members.slice(1)) {
        const text = fs.readFileSync(path.join(root, f), "utf8");
        if (!parse) { const r2 = await lintOne(f, true); if (r2 === null) return; continue; }
        try { parse(text, path.join(root, f)); } catch (e) { say("ERR eslint could not parse " + f + ": " + String(e.message).split("\n")[0]); return; }
      }
      continue;
    }
    bad.length = before; // the group was not proven: undo the first probe finding and probe every member alone
    for (const f of members) if ((await lintOne(f, false)) === null) return;
  }
  const cut = (a) => a.slice(0, 5).join(", ") + (a.length > 5 ? ` and ${a.length - 5} more` : "");
  say(["RES", Math.min(probes.length, cap), cut([...skipped]), cut([...ignoredBad]), cut(bad), over].join("|"));
})();
JS
  )
  rc=$?
  case "$out" in
    NOSRC) pass "$item: no TypeScript or JavaScript project source tracked (seeded helpers and tooling config do not count), nothing to check" ;;
    ALLIGNORED) fail "$item" "every tracked source directory is ignored by the eslint config, so new code is never linted" "remove the ignores for project code; keep one only for generated or third-party code" ;;
    ERR*) fail "$item" "${out#ERR }" "pnpm install, then fix the eslint config so it loads; the plugin eslint-plugin-sonarjs must be installed" ;;
    RES\|*)
      IFS='|' read -r _ np skipn igb bad over <<EOF
$out
EOF
      if [ -n "$bad" ]; then msg="a new function of complexity 16 is not refused in: ${bad} (rule missing or off, limit above 15, warn instead of error, or an override)"; fi
      if [ -n "$igb" ]; then msg="${msg:+$msg; }the config ignores project code in: ${igb}"; fi
      if [ "${over:-0}" -gt 0 ]; then msg="${msg:+$msg; }${over} more probe targets than the cap of ${MAXPROBES} were not probed"; fi
      # An edited seeded file (its base copy is still there) is project code again; the refresh's own ignore of it then reads as hiding project code.
      hint=""
      for f in ${igb//,/ }; do [ ! -f "$P/.claude/.harness-base/$f" ] || hint="$f is a seeded file that was edited: restore it from .claude/.harness-base/$f, or take it out of the ignores and lint it. Otherwise "; done
      if [ -n "$msg" ]; then
        fail "$item" "$msg" "${hint}set 'sonarjs/cognitive-complexity': ['error', 15] and remove any override or ignore that turns it off or relaxes it (an ignore is allowed only for generated code, .claude/.harness-base/**, seeded paths, and vendored or static asset directories named in the committed .claude/complexity-ignore-allow.txt; for a rule scoped to some extensions only, refresh-toolchain.sh adds the block for the rest, or add 'sonarjs/cognitive-complexity': ['error', 15] for **/*.{js,jsx,mjs,cjs,mts,cts}); a looser limit the project had is raised to 15 and the user is told the old value"
      else
        n=""; if [ -n "$skipn" ]; then n=" (ignored as generated, third-party or seeded: $skipn)"; fi
        pass "$item: a complexity-16 probe is refused as an error in $np $(plural "$np" file files)$n"
      fi ;;
    *) fail "$item" "the probe gave no answer (exit $rc): $(printf '%s' "$out" | tr '\n' ' ' | cut -c1-200)" "run pnpm install and retry" ;;
  esac
}

check_python() {
  local item="complexity rule (ruff C901)" ruff="" probe n listed f out bad="" xbad="" xskip="" checked=0 over=0 text start msg="" ex
  local files; files=$(tracked | grep '\.py$' || true)
  if [ -z "$files" ]; then
    if untracked | grep -q '\.py$'; then fail "$item" "Python files exist but none is tracked by git, so none can be probed" "git add the source files, then run again"; return; fi
    pass "$item: no Python source tracked, nothing to check"; return
  fi
  if [ -n "$UABAD" ]; then fail "$item" "$UABAD" "fix .claude/complexity-ignore-allow.txt: one plain project-relative directory per line (vendored or static asset code only), committed to git"; return; fi
  if [ -x "$P/.venv/bin/ruff" ]; then ruff="$P/.venv/bin/ruff"; else ruff=$(command -v ruff || true); fi
  if [ -z "$ruff" ]; then fail "$item" "ruff is not installed, so the config cannot be read" "install the project's dev dependencies (ruff)"; return; fi
  if ! command -v python3 >/dev/null 2>&1; then fail "$item" "python3 is not installed, so ruff's JSON output cannot be read" "install python3"; return; fi
  listed=$(cd "$P" && git ls-files -z -- '*.py' | xargs -0 "$ruff" check --no-cache --force-exclude --show-files 2>/dev/null) || { fail "$item" "ruff could not list the files it lints" "fix the ruff config so 'ruff check' runs"; return; }
  listed=$(printf '%s\n' "$listed" | sed "s|^$P/||")
  if [ -z "$listed" ]; then fail "$item" "every tracked Python file is excluded from ruff, so new code is never linted" "remove the excludes for project code; keep one only for generated or third-party code"; return; fi
  ex="$NL$SEEDED$NL"
  probe=$(printf '\ndef tc_complexity_probe(a):\n'; n=0; while [ $n -lt 15 ]; do printf '    if a == %s:\n        return %s\n' "$n" "$n"; n=$((n + 1)); done; printf '    return -1\n')
  while IFS= read -r -d '' f; do
    case "$NL$listed$NL" in
      *"$NL$f$NL"*) ;;
      *)
        case "$ex" in
          *"$NL$f$NL"*) xskip="$xskip $f" ;;
          *) if allowed "$f"; then xskip="$xskip ${f%%/*}"; else xbad="$xbad $f"; fi ;;
        esac
        continue ;;
    esac
    if [ "$checked" -ge "$MAXPROBES" ]; then over=$((over + 1)); continue; fi
    checked=$((checked + 1))
    text=$(cat "$P/$f"); start=$(printf '%s\n' "$text" | wc -l | tr -d ' ')
    out=$(cd "$P" && { printf '%s\n' "$text"; printf '%s\n' "$probe"; } | "$ruff" check --no-cache --stdin-filename "$f" --output-format json - 2>/dev/null)
    if ! printf '%s' "$out" | grep -q '"code": *"C901"'; then bad="$bad $f"; continue; fi
    if ! printf '%s' "$out" | python3 -c 'import json,sys; s=int(sys.argv[1]); sys.exit(0 if any(m.get("code")=="C901" and m["location"]["row"]>s for m in json.load(sys.stdin)) else 1)' "$start" 2>/dev/null; then bad="$bad $f"; fi
  done < <(git -C "$P" ls-files -z -- '*.py')
  if [ -n "$bad" ]; then msg="a new function of complexity 16 is not refused in:${bad} (C901 not selected, limit above 15, or a per-file ignore)"; fi
  if [ -n "$xbad" ]; then msg="${msg:+$msg; }ruff excludes project code in:${xbad}"; fi
  if [ "$over" -gt 0 ]; then msg="${msg:+$msg; }${over} more probe targets than the cap of ${MAXPROBES} were not probed"; fi
  if [ -n "$msg" ]; then
    fail "$item" "$msg" "select C901 and set [tool.ruff.lint.mccabe] max-complexity = 15 (or the same keys in ruff.toml), and remove any per-file ignore of C901 or exclude of project code (an exclude is allowed only for generated or third-party code and the seeded helpers); a looser limit the project had is raised to 15 and the user is told the old value"
  else
    n=""; if [ -n "$xskip" ]; then n=" (excluded as generated, third-party or seeded:$xskip)"; fi
    pass "$item: a complexity-16 probe is refused in $checked $(plural "$checked" file files)$n"
  fi
}

# refused_allow: the entries of the allow file that allow_verdict refuses as project source (same predicate as userallow),
# whether or not git tracks the file yet (the tracked-by-git check is gate-only, see allow_verdict).
refused_allow() {
  local f=.claude/complexity-ignore-allow.txt l roots
  if [ ! -f "$P/$f" ] || [ -L "$P/$f" ]; then return 0; fi
  roots=$(srcroots | sort -u)
  while IFS= read -r l || [ -n "$l" ]; do
    l=${l%$'\r'}
    case "$l" in '' | '#'*) continue ;; esac
    case "$(allow_verdict "$l" "$roots")" in root:*) printf '%s\n' "$l" ;; esac
  done <"$P/$f"
}
if [ "$REFUSED_ONLY" -eq 1 ]; then refused_allow; exit 0; fi
SEEDED=$(seeded_exempt)
UALL=$(userallow)
UABAD=$(printf '%s\n' "$UALL" | sed -n 's/^BAD://p' | head -n 1)
UALLOW=$(printf '%s\n' "$UALL" | grep -v '^BAD:' || true)
# nonseeded_py: tracked Python files that are not seeded harness helpers (every stack seeds a few .py helpers).
nonseeded_py() {
  local f
  while IFS= read -r f; do
    case "$NL$SEEDED$NL" in *"$NL$f$NL"*) ;; *) printf '%s\n' "$f" ;; esac
  done <<EOF
$(tracked | grep '\.py$' || true)
EOF
}
haspy=0
if [ -f "$P/pyproject.toml" ] || [ -f "$P/ruff.toml" ] || [ -f "$P/.ruff.toml" ] || [ -f "$P/setup.py" ] || [ -f "$P/setup.cfg" ] || [ -f "$P/Pipfile" ] || ls "$P"/requirements*.txt >/dev/null 2>&1; then haspy=1; fi
if [ "$haspy" -eq 0 ] && [ -n "$(nonseeded_py)" ]; then haspy=1; fi
if [ "$haspy" -eq 0 ] && ! git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1 && [ -n "$(find "$P" -name '*.py' -not -path '*/node_modules/*' -not -path '*/.venv/*' -not -path '*/.git/*' -print -quit 2>/dev/null)" ]; then haspy=1; fi
if [ -f "$P/package.json" ] || [ "$haspy" -eq 1 ]; then
  if ! git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    fail "complexity rule" "the project is not inside a git work tree, so no tracked source can be probed" "run git init, git add the source files and commit, then run again"
    echo "FAIL: $FAILS complexity item(s)."; exit 1
  fi
fi
ran=0
if [ -f "$P/package.json" ]; then ran=1; check_typescript; fi
if [ "$haspy" -eq 1 ]; then
  if [ ! -f "$P/package.json" ] || [ -n "$(nonseeded_py)" ]; then ran=1; check_python; fi
fi
if [ "$ran" -ne 1 ]; then echo "NOTE: no package.json or Python project files; the complexity rule was not checked."; fi
if [ "$FAILS" -gt 0 ]; then echo "FAIL: $FAILS complexity item(s)."; exit 1; fi
exit 0
