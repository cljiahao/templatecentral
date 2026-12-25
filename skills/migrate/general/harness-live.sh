#!/usr/bin/env bash
# Harness live check: prove the seeded harness is wired and fires in a project, not only present. It never writes to the project.
# Usage: harness-live.sh <project-dir> [--first-apply]
# Prints PASS or FAIL per item; exits 1 when any item fails, 2 on a usage error. It reads no environment or key file.
# Needs bash 3.2+, git, and python3 or node to read .claude/settings.json.
# CI external: a project whose CI runs outside the repo (a central pipeline) records "ci": "external" at the top level of .claude/harness.json. Only when the repo has no workflow file does harness-live then print a NOTE (naming the key and the file) instead of a FAIL for the missing CI file. Allow-list: the only accepted form is a top-level "ci" whose value is exactly the string "external"; any other value, a malformed or unreadable harness.json, a symlinked harness.json or a duplicate top-level key is a FAIL that names the allowed value, and a "ci" key below the top level is not read. A workflow file that exists is checked for ci-gates.sh and verify-harness.sh as before; the key never skips a check on a file that is present.
# Documented limits (not caught): whether the external pipeline really runs the gates; a person adding the key in their own reviewed commit.
set -u

# --first-apply (passed only by harness-refresh.sh on the first --apply of a project): a FAIL for a step that harness-refresh.md orders after that run prints as a NOTE with the next command, so the run is not refused for work that is not due yet. The allow-list is closed: lefthook binary, a git hook not installed, prettier binary, a hook not registered while .claude/settings.json.protostar-new (or the older .templatecentral-new) waits, and verify-harness.sh while any such file waits. Every other item keeps its FAIL, and so does every item on a later run (no flag).
# Documented limit: the flag is a claim by the caller, not proof; it only turns the named items into NOTEs and the pre-push, pre-commit and CI gates check them again.
FIRSTAPPLY=0
if [ $# -eq 2 ] && [ "$2" = "--first-apply" ]; then FIRSTAPPLY=1; set -- "$1"; fi
if ! { [ $# -eq 1 ] && [ -d "$1" ]; }; then echo "usage: harness-live.sh <project-dir> [--first-apply]" >&2; exit 2; fi
P=$(cd "$1" && pwd -P) || exit 2

FAILS=0
pass() { echo "PASS $1"; }
# fail <item> <what is wrong> [<fix>]: every FAIL line states a fix; the fallback points to the guide that defines the item.
fail() { echo "FAIL $1: $2. Fix: ${3:-see skills/scaffold/shared/harness-kit-enforcement.md for this item}"; FAILS=$((FAILS + 1)); }
# later <item> <what is wrong> <fix>: a step the guide orders after the first apply. A NOTE with the next command on a first apply, a FAIL on any later run.
later() { if [ "$FIRSTAPPLY" -eq 1 ]; then echo "NOTE $1: $2. Next: $3 (a later step of harness-refresh.md; this is a FAIL on the next run until it is done)"; else fail "$1" "$2" "$3"; fi; }
have() { command -v "$1" >/dev/null 2>&1; }

# Resolve a tool from the project first, then PATH.
resolve() {
  local d
  for d in node_modules/.bin .venv/bin; do
    [ -x "$P/$d/$1" ] && { echo "$P/$d/$1"; return 0; }
  done
  command -v "$1"
}

# settings_hooks: a "__disable__ <true|false>" line, then one "<event> <command> <first-arg>" line per registered hook; command is ARRAY when not a string.
settings_hooks() {
  if have python3; then
    python3 - "${1:-$P/.claude/settings.json}" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
print("__disable__", str(d.get("disableAllHooks", False)).lower(), "")
for ev, groups in d.get("hooks", {}).items():
    for g in groups:
        for h in g.get("hooks", []):
            c = h.get("command"); a = h.get("args") or [""]
            print(ev, c if isinstance(c, str) else "ARRAY", a[0])
PY
  elif have node; then
    node - "${1:-$P/.claude/settings.json}" <<'JS'
const d = JSON.parse(require("fs").readFileSync(process.argv[2], "utf8"));
console.log("__disable__", String(d.disableAllHooks === true), "");
for (const [ev, groups] of Object.entries(d.hooks || {}))
  for (const g of groups) for (const h of g.hooks || []) {
    const a = h.args && h.args.length ? h.args[0] : "";
    console.log(ev, typeof h.command === "string" ? h.command : "ARRAY", a);
  }
JS
  else return 3; fi
}

# ci_marker <harness.json>: prints external, absent or "bad <reason>". The allow-list is a top-level "ci" whose value is exactly the string "external"; the file is read with a strict parse (python3 else node) that refuses a duplicate top-level key. No parser, a symlink or an unreadable file is bad.
ci_marker() {
  local f=$1
  [ -e "$f" ] || { echo absent; return 0; }
  { [ -L "$f" ] || [ ! -f "$f" ]; } && { echo "bad .claude/harness.json is not a regular file"; return 0; }
  if have python3; then
    python3 -I - "$f" <<'PY'
import json, sys
def pairs(p):
    d = {}
    for k, v in p:
        if k in d: raise ValueError("duplicate key " + k)
        d[k] = v
    return d
def refuse(c): raise ValueError("not JSON: " + c)
try:
    m = json.load(open(sys.argv[1], encoding="utf-8"), object_pairs_hook=pairs, parse_constant=refuse)
except Exception as e:
    print("bad .claude/harness.json is not valid JSON or repeats a key (" + str(e).replace("\n", " ")[:60] + ")"); sys.exit(0)
if not isinstance(m, dict): print("bad the top level of .claude/harness.json is not an object")
elif "ci" not in m: print("absent")
elif type(m["ci"]) is str and m["ci"] == "external": print("external")
else: print("bad the value is " + json.dumps(m["ci"])[:40])
PY
  elif have node; then
    node - "$f" <<'JS'
const fs = require("fs"); const out = (s) => { console.log(s); process.exit(0); };
let s, m;
try { s = fs.readFileSync(process.argv[2], "utf8"); m = JSON.parse(s); } catch (e) { out("bad .claude/harness.json is not valid JSON"); }
if (m === null || typeof m !== "object" || Array.isArray(m)) out("bad the top level of .claude/harness.json is not an object");
// JSON.parse keeps the last of a repeated key, so scan the top-level keys of the text itself.
let depth = 0; const seen = new Set();
for (let i = 0; i < s.length; i++) {
  const c = s[i];
  if (c === '"') {
    let j = i + 1; while (s[j] !== '"') { if (s[j] === "\\") j++; j++; }
    if (depth === 1) { let k = j + 1; while (/\s/.test(s[k])) k++; if (s[k] === ":") { const key = JSON.parse(s.slice(i, j + 1)); if (seen.has(key)) out("bad .claude/harness.json repeats the key " + key); seen.add(key); } }
    i = j;
  } else if (c === "{" || c === "[") depth++; else if (c === "}" || c === "]") depth--;
}
if (!("ci" in m)) out("absent");
if (m.ci === "external") out("external");
out("bad the value is " + JSON.stringify(m.ci).slice(0, 40));
JS
  else echo "bad neither python3 nor node is here to read .claude/harness.json"; fi
}

# section_lines <file> <key>: the non-comment lines of one top-level section of a YAML file.
section_lines() { awk -v k="$2" '/^[^[:space:]#]/ { on = ($0 ~ "^" k ":") } on && !/^[[:space:]]*#/' "$1"; }

# gitleaks_state <file>: ok, mixed, multi, key:<name>, arg:<text>, form, dup, duphook, overlay, skip or none for the pre-commit section. A command counts as ok only when all of these hold.
# The run value (a plain scalar continues on every following blank or deeper-indented line, joined with one space, as YAML folds it; a trailing lone backslash is refused) has a trailing shell comment removed per line and is exactly one simple command, or the single non-blank, non-comment line of a run: | block, or the seeded guard `if command -v gitleaks ...; then <command>; fi`.
# The command is the bare gitleaks binary, npx/pnpx/bunx gitleaks, pnpm/yarn/npm/bun exec|dlx gitleaks (not run, which starts a package script, and not a path before gitleaks), or docker run (--rm, -i, -t, -v/--volume, -w/--workdir) <image>; no env prefix.
# Its subcommand is git, protect, detect or dir, and its arguments are only --pre-commit, --staged, --redact [N], -v, --verbose, --no-banner, --no-color, --log-level <v>, -c/--config <one relative path of [A-Za-z0-9._/-] with no .. or empty segment, to an existing non-empty regular file inside the project>, and in the docker form a positional path.
# The command has one run: key and only the keys run, name, tags, stage_fixed, fail_text, priority, root and skip: false; pre-commit has only commands, jobs, scripts, parallel, piped, follow, fail_on_changes and skip: false; any other key is key:<name>, and top-level exclude_tags is refused. A line that is not a plain bare key: value (quoted or explicit key, space before the colon, merge key, alias, anchor, flow mapping) is form. A repeated command name under commands: is dup (jobs: compare the name: value), a repeated pre-commit: or a repeated key directly under it is duphook, a backslash in the run value is form, and top-level extends:/remotes: or any Lefthook config name other than lefthook.yml (see lefthook_other_config) gives overlay, never ok. A trailing CR is stripped, so CRLF reads as LF. mixed: gitleaks appears next to an unquoted | & ; ( ) backtick, $( or another line, or a line ends in a backslash. multi: a command with gitleaks has more than one run: key.
gitleaks_state() {
  local r out d root pd p plain=0 valid=0 firstbad=""
  out=$(awk '
    BEGIN {
      guard = "^if[ \t]+command[ \t]+-v[ \t]+gitleaks([^;&|()`]|2>&1)*;[ \t]*then[ \t]+[^;&|()<>`]*;([ \t]*else[ \t]+echo[ \t]+\"[^\"$`\\\\;&|()<>]*\";)?[ \t]*fi$"
      run = "((npx|pnpx|bunx)[ \t]+(-[-A-Za-z]+[ \t]+)*|(pnpm|yarn|npm|bun)[ \t]+(exec|dlx)[ \t]+(--[ \t]+)?)?"
      sub_ = "[ \t]+(git|detect|protect|dir|stdin)([ \t]|$)"
      loose = "(^|[;&|(]|then|do|else)[ \t]*([A-Za-z_][A-Za-z0-9_]*=[^ \t]+[ \t]+)*"
      looseany = loose run "([^ \t]*/)?gitleaks" sub_ "|" loose "docker[ \t]+run[ \t]+.*gitleaks[^ \t]*" sub_
    }
    function indent(l) { match(l, /[^ \t]/); return RSTART - 1 }
    function lone(l) { sub(/[ \t]+$/, "", l); return l ~ /(^|[^\\])(\\\\)*\\$/ }
    function uncomment(v,   i, c, q, o, n) {
      q = ""; o = ""; n = length(v)
      for (i = 1; i <= n; i++) {
        c = substr(v, i, 1)
        if (c == "\\" && q != "\047") { o = o c substr(v, i + 1, 1); i++; continue }
        if (q == "") { if (c == "#" && (i == 1 || substr(v, i - 1, 1) ~ /[ \t]/)) break; if (c == "\047" || c == "\"") q = c }
        else if (c == q) q = ""
        o = o c
      }
      sub(/^[ \t]+/, "", o); sub(/[ \t]+$/, "", o)
      return o
    }
    function strip(v,   i, c, q, o, n, f) {
      ops = 0; q = ""; o = ""; n = length(v); f = substr(v, 1, 1)
      if ((f == "\"" || f == "\047") && n > 1 && substr(v, n, 1) == f) { v = substr(v, 2, n - 2); n -= 2 }
      for (i = 1; i <= n; i++) {
        c = substr(v, i, 1)
        if (c == "\\" && q != "\047") { o = o c substr(v, i + 1, 1); i++; continue }
        if (q == "") {
          if (c == "#" && (i == 1 || substr(v, i - 1, 1) ~ /[ \t]/)) break
          if (c == "\047" || c == "\"") q = c
          else if (c ~ /[|&;()`]/) ops = 1
          else if (c == "$" && substr(v, i + 1, 1) == "(") ops = 1
        } else if (c == q) q = ""
        o = o c
      }
      sub(/^[ \t]+/, "", o); sub(/[ \t]+$/, "", o)
      return o
    }
    function tok(s,   i, n, c, q, w, inw) {
      NW = 0; w = ""; inw = 0; q = ""; n = length(s)
      for (i = 1; i <= n; i++) {
        c = substr(s, i, 1)
        if (q == "") {
          if (c ~ /[ \t]/) { if (inw) { W[++NW] = w; w = ""; inw = 0 } continue }
          if (c == "\\") { i++; w = w substr(s, i, 1); inw = 1; continue }
          if (c == "\047" || c == "\"") { q = c; inw = 1; continue }
          w = w c; inw = 1
        } else if (c == q) q = ""
        else if (c == "\\" && q == "\"") { i++; w = w substr(s, i, 1) }
        else w = w c
      }
      if (inw) W[++NW] = w
    }
    function badcfg(v,   k, n, sg) {
      if (v == "" || v !~ /^[A-Za-z0-9._\/-]+$/ || v ~ /^[\/-]/ || v ~ /\/$/) return 1
      n = split(v, sg, "/")
      for (k = 1; k <= n; k++) if (sg[k] == ".." || sg[k] == "") return 1
      if (CFGV != "") return 1
      CFGV = v
      return 0 }
    function gl(w) { return w ~ /(^|\/)gitleaks(:[^\/]*)?$/ }
    function classify(s,   i, envw, dock, f, badf, a, v) {
      tok(s); i = 1; envw = ""; dock = 0; badf = ""; CFGV = ""
      while (i <= NW && W[i] ~ /^[A-Za-z_][A-Za-z0-9_]*=/) { if (envw == "") { envw = W[i]; sub(/=.*$/, "", envw) } i++ }
      if (W[i] ~ /^(npx|pnpx|bunx)$/) { i++; while (i <= NW && W[i] ~ /^-[-A-Za-z]+$/) i++ }
      else if (W[i] ~ /^(pnpm|yarn|npm|bun)$/ && W[i + 1] ~ /^(exec|dlx)$/) { i += 2; if (W[i] == "--") i++ }
      else if (W[i] ~ /^(pnpm|yarn|npm|bun)$/ && W[i + 1] == "run") {
        for (f = i + 2; f <= NW; f++) if (W[f] ~ /gitleaks/) return "arg:" W[i] " run"
        return "" }
      else if (W[i] == "docker" && W[i + 1] == "run") {
        i += 2; dock = 1
        while (i <= NW && W[i] ~ /^-/) {
          f = W[i]
          if (f ~ /^(--rm|-i|-t|-it|-ti)$/) i++
          else if (f ~ /^(-v|--volume|-w|--workdir)$/) i += 2
          else if (f ~ /^(--volume|--workdir)=/) i++
          else { if (badf == "") badf = f; if (W[i + 1] !~ /^-/ && !gl(W[i + 1])) i += 2; else i++ }
        }
        if (i <= NW && !gl(W[i])) i++
      }
      if (dock) { if (!gl(W[i])) return "" }
      else if (W[i] != "gitleaks") { if (W[i] ~ /gitleaks/) return "arg:" W[i]; return "" }
      i++
      if (W[i] !~ /^(git|protect|detect|dir)$/) return ""
      i++
      if (envw != "") return "arg:" envw "= (an env prefix)"
      if (badf != "") return "arg:" badf
      while (i <= NW) {
        a = W[i]
        if (a ~ /^(--pre-commit|--staged|-v|--verbose|--no-banner|--no-color)$/) { i++; continue }
        if (a == "--redact") { i++; if (W[i] ~ /^[0-9]+$/) i++; continue }
        if (a ~ /^--redact=[0-9]*$/) { i++; continue }
        if (a == "--log-level") { if (i + 1 > NW) return "arg:" a; i += 2; continue }
        if (a ~ /^--log-level=/) { i++; continue }
        if (a == "-c" || a == "--config") { v = W[i + 1]; if (i + 1 > NW || badcfg(v)) return "arg:" a " " v; i += 2; continue }
        if (a ~ /^--config=/) { v = substr(a, 10); if (badcfg(v)) return "arg:" a; i++; continue }
        if (dock && a !~ /^-/) { i++; continue }
        return "arg:" a
      }
      return "ok"
    }
    function ev(v,   s) {
      s = strip(v)
      if (s ~ guard) { sub(/^if[ \t]+command[ \t]+-v[ \t]+gitleaks([^;\&|()`]|2>\&1)*;[ \t]*then[ \t]+/, "", s); sub(/;([ \t]*else[ \t]+echo[ \t]+"[^"]*";)?[ \t]*fi$/, "", s); s = strip(s) }
      if (s !~ /gitleaks/) return ""
      if (ops) return (s ~ looseany) ? "mixed" : ""
      return classify(s)
    }
    function plain_add(l) { if (lone(l)) bs = 1; l = uncomment(l); if (l == "") return; if (l ~ /\\/) hasbs = 1; pv = (pv == "" ? l : pv " " l) }
    function block_add(l) { if (l ~ /^[ \t]*#/ || l !~ /[^ \t]/) return; if (lone(l)) bs = 1; if (uncomment(l) ~ /\\/) hasbs = 1; bl[++nb] = l }
    function run_start(v) {
      nrun++; inrun = 1; bs = 0; hasbs = 0; nb = 0; pv = ""
      if (v ~ /^[|>][-+]?[ \t]*$/) { mode = "block"; return }
      mode = "plain"; plain_add(v)
    }
    function run_end(   i, st) {
      if (!inrun) return
      inrun = 0; st = ""
      if (mode == "plain") { if (pv ~ /gitleaks/) { anygl = 1; CFGV = ""; st = bs ? "mixed" : hasbs ? "form" : ev(pv); if (st == "ok") curcfg = CFGV } }
      else if (nb == 1) { if (bl[1] ~ /gitleaks/) { anygl = 1; CFGV = ""; st = bs ? "mixed" : hasbs ? "form" : ev(bl[1]); if (st == "ok") curcfg = CFGV } }
      else for (i = 1; i <= nb; i++) if (bl[i] ~ /gitleaks/) { anygl = 1; st = "mixed" }
      if (st != "" && res == "") res = st
    }
    function note(r) { if (bad == "") bad = r }
    function gnote(r) { if (gbad == "") gbad = r }
    function endcmd() {
      run_end()
      if (cmd != "") {
        nm[cmdname]++
        if (anygl) glc[cmdname] = 1
        if (nrun > 1 && anygl) note("multi")
        else if (res == "ok") { if (cmdform) note("form"); else if (kbad == "skip") skipped = 1; else if (kbad != "") note(kbad); else { okn++; if (curcfg == "") okplain++; else cfgs[++ncfg] = curcfg } }
        else if (res != "") note(res)
      }
      cmd = ""; cmdname = ""; nrun = 0; anygl = 0; res = ""; kbad = ""; cmdform = 0; curcfg = ""
    }
    function field(l,   key, val) {
      if (cmd == "") return
      if (l !~ /^      [A-Za-z_][A-Za-z0-9_-]*:([ \t]|$)/) { cmdform = 1; return }
      key = l; sub(/^      /, "", key); sub(/:.*$/, "", key)
      val = l; sub(/^      [^:]*:/, "", val); val = uncomment(val)
      if (val ~ /^[*&!]/) cmdform = 1
      if (key == "run") run_start(val)
      else if (key == "skip") { if (val != "false" && kbad == "") kbad = (val == "true") ? "skip" : "key:skip" }
      else if (key ~ /^(name|tags|stage_fixed|fail_text|priority|root)$/) { if (key == "name" && hk == "jobs") cmdname = val }
      else if (kbad == "") kbad = "key:" key
    }
    { sub(/\r$/, "") }
    /^[ \t]*#/ { next }
    /^[^ \t]/ {
      run_end(); endcmd(); on = 0; hk = ""
      if ($0 ~ /^pre-commit[ \t]*:/) { npc++; on = 1; v = $0; sub(/^[^:]*:/, "", v); if (uncomment(v) != "") gnote("form") }
      else if ($0 ~ /^(extends|remotes)[ \t]*:/) overlay = 1
      else if ($0 ~ /^exclude_tags[ \t]*:/) gnote("key:exclude_tags")
      next }
    !on { next }
    inrun && ($0 !~ /[^ \t]/ || indent($0) > 6) { if (mode == "plain") plain_add($0); else block_add($0); next }
    { run_end() }
    $0 !~ /[^ \t]/ { next }
    { ind = indent($0) }
    ind == 2 {
      endcmd(); hk = ""
      if ($0 !~ /^  [A-Za-z_][A-Za-z0-9_-]*:([ \t]|$)/) { gnote("form"); next }
      key = $0; sub(/^  /, "", key); sub(/:.*$/, "", key)
      if (hkn[key]++ > 0) gnote("duphook")
      val = $0; sub(/^  [^:]*:/, "", val); val = uncomment(val)
      if (val ~ /^[*&!]/) { gnote("form"); next }
      if (key == "skip") { if (val == "true") hookskip = 1; else if (val != "false") gnote("key:skip") }
      else if (key ~ /^(commands|jobs)$/) { if (val != "") gnote("form"); hk = key }
      else if (key !~ /^(scripts|parallel|piped|follow|fail_on_changes)$/) gnote("key:" key)
      next }
    hk !~ /^(commands|jobs)$/ { next }
    ind == 4 {
      h = $0; sub(/[ \t]+#.*$/, "", h)
      if (hk == "jobs" && h ~ /^    -([ \t]|$)/) { endcmd(); cmd = "job" NR; cmdname = ""; l = $0; sub(/^    -[ \t]*/, "      ", l); field(l) }
      else if (hk == "commands" && h ~ /^    [A-Za-z0-9_-]+:[ \t]*$/) { endcmd(); cmd = h; sub(/^[ \t]+/, "", cmd); sub(/:[ \t]*$/, "", cmd); cmdname = cmd; if (cmdhdr[cmd]++ > 0) gnote("dup") }
      else { endcmd(); gnote("form") }
      next }
    ind == 6 { field($0); next }
    { if (cmd != "") cmdform = 1 }
    END {
      endcmd()
      if (npc > 1) gnote("duphook")
      for (n in glc) if (n != "" && nm[n] > 1) gnote("dup")
      if (gbad != "") r = gbad
      else if (okn > 0 && !hookskip) r = overlay ? "overlay" : "ok"
      else if (bad != "") r = bad
      else if (skipped || okn > 0 || hookskip) r = "skip"
      else r = "none"
      print r
      if (r == "ok" || r == "overlay") { if (okplain > 0) print "P"; for (n = 1; n <= ncfg; n++) print "C " cfgs[n] } }' "$1")
  r=${out%%$'\n'*}
  if [ "$r" = ok ] || [ "$r" = overlay ]; then
    d=$(dirname "$1"); root=$(cd "$d" && pwd -P)
    while IFS= read -r p; do
      case "$p" in
        P) plain=1 ;;
        "C "*) p=${p#C }
          pd=$(cd "$d/$(dirname "$p")" 2>/dev/null && pwd -P)
          if [ -f "$d/$p" ] && [ -s "$d/$p" ] && [ ! -L "$d/$p" ] && [ -n "$pd" ] && case "$pd/" in "$root"/*) true ;; *) false ;; esac; then valid=1
          elif [ -z "$firstbad" ]; then firstbad=$p; fi ;;
      esac
    done <<EOF
${out#*$'\n'}
EOF
    if [ "$plain" = 0 ] && [ "$valid" = 0 ] && [ -n "$firstbad" ]; then r="arg:--config $firstbad"; fi
  fi
  if [ "$r" = ok ] && lefthook_other_config "$(dirname "$1")"; then r=overlay; fi
  printf '%s\n' "$r"
}

# lefthook_other_config <dir>: succeeds when <dir> or <dir>/.config holds any Lefthook config name other than the one judged, lefthook.yml. Allow-list: only lefthook.yml is read; every entry named lefthook or .lefthook with a dash, dot or underscore suffix (lefthook.yaml/.json/.jsonc/.toml, .lefthook.*, lefthook-local.* and .lefthook-local.* in any extension) is a config Lefthook may load and merge, so it gives overlay, never ok. The match ignores case, and Lefthook.YML counts as another name. A folder named .lefthook (the seeded hook scripts) is not a config and is skipped. The one other exception is a regular file, not a symlink, spelled exactly lefthook.yml.protostar-new or lefthook.yml.templatecentral-new in <dir>: the refresh's waiting merge copy, whose content is judged once it is merged. Documented limit: a config loaded from outside the repository (the global config in the home folder, the LEFTHOOK_CONFIG environment variable, a remote) is not seen.
lefthook_other_config() {
  local d=$1 sub f n
  for sub in "$d" "$d/.config"; do
    [ -d "$sub" ] || continue
    for f in "$sub"/* "$sub"/.[!.]* "$sub"/..?*; do
      [ -e "$f" ] || [ -L "$f" ] || continue
      # The refresh's own waiting merge copy: Lefthook does not load this name.
      [ "$sub" = "$d" ] && { [ "${f##*/}" = lefthook.yml.protostar-new ] || [ "${f##*/}" = lefthook.yml.templatecentral-new ]; } && [ -f "$f" ] && [ ! -L "$f" ] && continue
      n=$(printf '%s' "${f##*/}" | tr '[:upper:]' '[:lower:]')
      case "$n" in
        .lefthook) [ -d "$f" ] && [ ! -L "$f" ] && continue ;;
      esac
      case "$n" in
        lefthook.yml) [ "${f##*/}" = lefthook.yml ] && [ "$sub" = "$d" ] && continue; return 0 ;;
        lefthook | .lefthook | lefthook[-._]* | .lefthook[-._]*) return 0 ;;
      esac
    done
  done
  return 1
}

# hook_runs_lefthook <file>: proves the hook file calls lefthook at top level or through the generated call_lefthook function with no top-level exit before it; it does not prove a deliberately obfuscated hook is live.
hook_runs_lefthook() {
  sed -E 's/[[:space:]]#.*$//' "$1" | awk '
    /^[ \t]*(#|echo|printf|:)/ { next }
    {
      l = $0; tmp = l; o = gsub(/(^|[^A-Za-z0-9_])(if|case|while|for|until)[ \t]/, "&", tmp)
      tmp = l; cl = gsub(/(^|[^A-Za-z0-9_])(fi|esac|done)([^A-Za-z0-9_]|$)/, "&", tmp)
      if (l ~ /^[ \t]*\{[ \t]*$/ || l ~ /\)[ \t]*\{[ \t]*$/) o++
      if (l ~ /^[ \t]*\}[ \t]*$/) cl++
      if (d == 0 && l ~ /^[ \t]*exit([ \t]+[0-9]+)?[ \t]*(;.*)?$/) exited = 1
      if (!exited && l ~ /(lefthook|LEFTHOOK_BIN"?|call_lefthook)[ \t]+(run|hook)/) ok = 1
      d += o - cl
    }
    END { exit !ok }'
}

# 1. lefthook binary, config and wired git hooks
lh=$(resolve lefthook)
if [ -n "$lh" ]; then pass "lefthook binary ($lh)"; else later "lefthook binary" "not in node_modules/.bin, .venv/bin or PATH" "install lefthook as a dev dependency (pnpm add -D lefthook, or pip install lefthook in the project environment) or put the binary on PATH, then run lefthook install"; fi
# The installed binary must meet min_version of the project's lefthook.yml: an older one refuses every commit ("required lefthook version ... is higher than current"). An unreadable version (a stub binary) or a min_version that is not x.y.z is not judged.
if [ -n "$lh" ] && [ -f "$P/lefthook.yml" ]; then
  lh_min=$(sed -n 's/^min_version:[[:space:]]*\([0-9][0-9]*\(\.[0-9][0-9]*\)*\)[[:space:]]*\(#.*\)\{0,1\}$/\1/p' "$P/lefthook.yml" | head -n 1)
  if [ -z "$lh_min" ] && grep -q '^min_version:' "$P/lefthook.yml"; then echo "NOTE lefthook min_version: the min_version line of lefthook.yml is not a plain X.Y.Z version the check can read, so the installed lefthook is not judged against it"; fi
  lh_have=$("$lh" version 2>/dev/null | head -n 1 | sed -n 's/^[^0-9]*\([0-9][0-9]*\(\.[0-9][0-9]*\)*\).*/\1/p')
  if [ -n "$lh_min" ] && [ -n "$lh_have" ]; then
    lh_old=$(awk -v a="$lh_have" -v b="$lh_min" 'BEGIN { n = split(a, x, "."); m = split(b, y, "."); for (i = 1; i <= (n > m ? n : m); i++) { p = x[i] + 0; q = y[i] + 0; if (p != q) { print (p < q); exit } } print 0 }')
    if [ "$lh_old" = 1 ]; then later "lefthook version" "the installed lefthook is $lh_have but lefthook.yml sets min_version $lh_min, so every commit is refused with required lefthook version $lh_min is higher than current" "upgrade lefthook to $lh_min or newer: pnpm install (pnpm update lefthook when package.json still allows only $lh_have) for node_modules, or pip install -U lefthook for .venv, or update the binary on PATH"
    else pass "lefthook version $lh_have meets min_version $lh_min"; fi
  fi
fi
if [ -f "$P/lefthook.yml" ]; then
  for h in pre-commit pre-push; do
    if { section_lines "$P/lefthook.yml" "$h" | grep -Eq '^[[:space:]]+commands:' && section_lines "$P/lefthook.yml" "$h" | grep -Eq '^[[:space:]]{4}[A-Za-z0-9_-]+:'; } \
      || { section_lines "$P/lefthook.yml" "$h" | grep -Eq '^[[:space:]]+jobs:' && section_lines "$P/lefthook.yml" "$h" | grep -Eq '^[[:space:]]{4}-[[:space:]]'; }; then pass "lefthook.yml $h defines commands"
    else fail "lefthook.yml $h" "no $h section with a non-empty commands or jobs block" "add a $h section with at least one command to lefthook.yml; skills/scaffold/shared/template-ts/lefthook.yml is the model"; fi
  done
  # The seeded pre-push runs the base check as the jobs: entry named harness-base. An adopted project keeps an older lefthook.yml until the user takes the template, so a missing entry is a NOTE here; this script never rewrites lefthook.yml, and project-owned jobs are not read.
  if section_lines "$P/lefthook.yml" pre-push | grep -Eq '^[[:space:]]*[A-Za-z]' && ! section_lines "$P/lefthook.yml" pre-push | grep -Eq '^[[:space:]]{4}-[[:space:]]+name:[[:space:]]+harness-base[[:space:]]*$'; then
    echo "NOTE: lefthook.yml pre-push has no jobs: entry named harness-base (an older shape, for example a scripts: key): the seeded base check does not run before a push. Merge the new version of lefthook.yml (lefthook.yml.protostar-new, or the older lefthook.yml.templatecentral-new) when it waits, or take the pre-push jobs entry from the stack template lefthook.yml, then run bash scripts/check-harness-base.sh once by hand. This script does not rewrite lefthook.yml."
  fi
  gls=$(gitleaks_state "$P/lefthook.yml")
  case "$gls" in
    ok) pass "lefthook.yml pre-commit runs gitleaks" ;;
    mixed) fail "lefthook.yml gitleaks" "the gitleaks command must be the only command in the run line; a trailing || true, a pipe, a second command, a background marker or a trailing backslash keeps it from blocking; in the docker form use \"\$PWD\" and not \$(pwd)" "make the pre-commit gitleaks run line one plain gitleaks command" ;;
    multi) fail "lefthook.yml gitleaks" "the command that runs gitleaks has more than one run: key; keep exactly one" "keep one run: key on the gitleaks command" ;;
    key:*) fail "lefthook.yml gitleaks" "${gls#key:}: is not an accepted key here and can switch the scan off or narrow it; the check accepts only commands, jobs, scripts, parallel, piped, follow, fail_on_changes and skip: false in pre-commit, and run, name, tags, stage_fixed, fail_text, priority, root and skip: false on the gitleaks command; exclude_tags is refused at the top level" "remove the extra key from the pre-commit hook or the gitleaks command" ;;
    arg:*) fail "lefthook.yml gitleaks" "argument ${gls#arg:} is not accepted; the scan may use only git, protect, detect or dir with --pre-commit, --staged, --redact, -v, --verbose, --no-banner, --no-color, --log-level and a --config value that is a relative path of letters, digits, dot, dash, underscore and slash, with no .. segment, to an existing non-empty regular file inside the project; npm, pnpm, yarn or bun run and a path to gitleaks are not accepted, use the bare gitleaks binary, npx, pnpx, bunx or pnpm, yarn, npm or bun exec or dlx; a positional path is accepted only in the docker form" "change the gitleaks arguments to the accepted ones" ;;
    form) fail "lefthook.yml gitleaks" "lefthook.yml uses a YAML form the check cannot read (a quoted or explicit key, a space before the colon, a merge key, an alias or anchor, a flow mapping, or a list under a command key); write the gitleaks command plainly" "rewrite the pre-commit hook in plain two-space YAML" ;;
    dup) fail "lefthook.yml gitleaks" "a command name under commands: is repeated; the later entry can replace the gitleaks one" "rename or remove the repeated command name" ;;
    duphook) fail "lefthook.yml gitleaks" "pre-commit: or a key under it appears more than once; the later one can replace the earlier; keep one" "keep one pre-commit: block" ;;
    overlay) fail "lefthook.yml gitleaks" "another Lefthook config file (any lefthook or .lefthook name but lefthook.yml: lefthook-local.*, .lefthook-local.*, lefthook.yaml, .json, .jsonc, .toml, also under .config/), extends: or remotes: can change the pre-commit hook; check it by hand or remove it" "remove every Lefthook config file but lefthook.yml, and extends: and remotes:, or check them by hand" ;;
    skip) fail "lefthook.yml gitleaks" "the gitleaks command or the pre-commit hook sets skip: true" "remove skip: true from the hook and the gitleaks command" ;;
    *) fail "lefthook.yml gitleaks" "no run line in pre-commit invokes gitleaks (git, detect, protect or dir) outside a comment; the check reads only two-space indentation (commands: at 2 spaces, command names at 4, fields at 6), not 4-space indentation or flow mappings, and a bare gitleaks dir . is not accepted" "add a gitleaks command to the pre-commit section of lefthook.yml; skills/scaffold/shared/template-ts/lefthook.yml is the model" ;;
  esac
  if git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    hooks_dir=$(git -C "$P" rev-parse --path-format=absolute --git-path hooks 2>/dev/null)
    for h in pre-commit commit-msg pre-push; do
      grep -Eq "^$h:" "$P/lefthook.yml" || continue
      if [ -f "$hooks_dir/$h" ] && [ -x "$hooks_dir/$h" ] && hook_runs_lefthook "$hooks_dir/$h"; then pass "git hook $h executable and calls lefthook"
      else
        # Only a missing hook file is a step that is not due yet; a file that exists and does not run lefthook (or is not executable) is a changed hook and stays a FAIL.
        if [ ! -e "$hooks_dir/$h" ]; then hookfn=later; else hookfn=fail; fi
        $hookfn "git hook $h" "lefthook.yml defines it but $hooks_dir/$h is missing, not executable, or does not run lefthook before any top-level exit" "install lefthook first (the lefthook binary item above), then run lefthook install in the project"
      fi
    done
  else fail "git hooks" "not a git repository" "run git init, then install lefthook and run lefthook install"; fi
else fail "lefthook.yml" "missing" "run harness-refresh.sh <project> --apply to add it, or copy it from the stack template"; fi

# 1b. stack tools the seeded hooks call. A TS project whose lefthook.yml runs prettier needs it installed; a FastAPI project needs a hashed requirements.txt for the licences, sbom and supplychain gates.
if [ -f "$P/package.json" ] && [ -f "$P/lefthook.yml" ] && grep -v '^[[:space:]]*#' "$P/lefthook.yml" | sed 's/[[:space:]]#.*$//' | grep -q 'prettier'; then
  # The seeded format step runs pnpm exec prettier, which reads node_modules/.bin only, so a binary on PATH does not count.
  if [ -x "$P/node_modules/.bin/prettier" ]; then pass "prettier binary ($P/node_modules/.bin/prettier)"; else later "prettier binary" "lefthook.yml runs prettier but it is not in node_modules/.bin, so the format step (pnpm exec prettier) fails with command not found" "pnpm add -D prettier (the seeded format check calls pnpm exec prettier)"; fi
fi
# pkg_script_state <package.json> <check|test:ci>: ok, missing, noop, weak, hooked, chain or unreadable for one script the seeded verify command runs. Closed allow-list: the script is split on " && " only and each part must equal, token for token, an entry of a fixed per-stack table taken from the stack templates' package.json (tests/harness-live.test.sh proves the table equals them). The only variations: tsc -p/--project <tsconfig*.json, a regular file, no symlink>, vitest --config <vitest.config.* or vite.config.* with an extension the ratchet parses, a regular file at the project root, no symlink>, a jest line (no --config: the ratchet guards no jest threshold), and a last part "pnpm run check:project" / "pnpm run test:ci:project" when that script exists. Any other token, and any "#", "$", backslash, backtick, ";", "|", ">", "<", "(", ")", newline or lone "&", is refused. precheck, postcheck, pretest:ci and posttest:ci are refused (hooked).
pkg_script_state() {
  node - "$1" "$2" <<'JS'
const fs = require("fs");
const path = require("path");
const TABLE = {
  nextjs: {
    check: { prettier: ['prettier --check .'], lint: ['bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 .'], types: ['bash scripts/gate-baselined.sh types -- tsc --noEmit'], extra: ['bash scripts/gate-baselined.sh route-logging -- node scripts/check-route-logging.mjs'] },
    vitest: ['vitest run --coverage'],
  },
  "vite-react": {
    check: { prettier: ['prettier --check .'], lint: ['bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 .'], types: ['bash scripts/gate-baselined.sh types -- tsc --noEmit'], extra: [] },
    vitest: ['vitest --run --coverage --reporter=dot'],
  },
  nestjs: {
    check: { prettier: ['prettier --check "src/**/*.ts" "test/**/*.ts"'], lint: ['bash scripts/gate-baselined.sh lint -- eslint --max-warnings=0 "{src,test}/**/*.{ts,mts,cts,tsx,jsx,mjs,cjs,js}"'], types: ['bash scripts/gate-baselined.sh types -- tsc --noEmit'], extra: [] },
    vitest: ['vitest --run --coverage'],
  },
};
// Config names the ratchet reads for a coverage floor (gate-ratchet.sh rules_for vitest.config.* and vite.config.*); the test ties the families to gate-ratchet.sh.
const CONFIG = { families: ["vitest", "vite"], exts: ["js", "mjs", "cjs", "ts", "mts", "cts", "json"] };
const JEST = ["jest --coverage", "jest --ci --coverage", "jest --coverage --runInBand", "jest --ci --coverage --runInBand"];
if (process.argv[2] === "--table") { console.log(JSON.stringify({ TABLE, JEST, CONFIG })); process.exit(0); }
let pkg;
try { pkg = JSON.parse(fs.readFileSync(process.argv[2], "utf8").replace(/^﻿/, "")); } catch (e) { console.log("unreadable"); process.exit(0); }
if (pkg === null || typeof pkg !== "object") { console.log("unreadable"); process.exit(0); }
const dir = path.dirname(process.argv[2]);
const name = process.argv[3];
const scripts = pkg.scripts && typeof pkg.scripts === "object" ? pkg.scripts : {};
const v = scripts[name];
if (typeof v !== "string" || v.trim() === "") { console.log("missing"); process.exit(0); }
if (["pre", "post"].some((x) => typeof scripts[x + name] === "string")) { console.log("hooked"); process.exit(0); }
const AND = " && ";
if (/[#$\\`;|<>()\n\r]/.test(v) || v.split(AND).join("").includes("&")) { console.log("noop"); process.exit(0); }
const deps = Object.assign({}, pkg.dependencies, pkg.devDependencies);
const has = (rx) => fs.readdirSync(dir).some((f) => rx.test(f));
const isNext = !!deps["next"] || has(/^next\.config\./);
const isNest = !!deps["@nestjs/core"] || fs.existsSync(path.join(dir, "nest-cli.json"));
const isVite = !!deps["vite"] || has(/^vite\.config\./);
const found = [isNext && "nextjs", isNest && "nestjs", !isNext && !isNest && isVite && "vite-react"].filter(Boolean);
if (found.length !== 1) { console.log("nostack"); process.exit(0); }
const stacks = found;
let parts = v.split(AND);
let chained = false;
const chainName = name + ":project";
if (parts[parts.length - 1] === "pnpm run " + chainName) {
  if (typeof scripts[chainName] !== "string" || scripts[chainName].trim() === "") { console.log("chain"); process.exit(0); }
  parts = parts.slice(0, -1); chained = true;
}
if (parts.length === 0) { console.log("weak"); process.exit(0); }
const isFile = (f, rx) => { if (f.includes("/") || !rx.test(f)) return false; try { return fs.lstatSync(path.join(dir, f)).isFile(); } catch (e) { return false; } };
const TSC = /^tsconfig[A-Za-z0-9._-]*\.json$/;
function typesOk(part, base) {
  if (part === base) return true;
  const m = part.startsWith(base) && /^[ \t]/.test(part.slice(base.length)) ? part.slice(base.length).replace(/^[ \t]+|[ \t]+$/g, "").split(/[ \t]+/) : null;
  return !!m && m.length === 2 && (m[0] === "-p" || m[0] === "--project") && isFile(m[1], TSC);
}
const CFG = new RegExp("^(" + CONFIG.families.join("|") + ")\\.config\\.(" + CONFIG.exts.join("|") + ")$");
function withConfig(part, lines) {
  if (lines.includes(part)) return true;
  const i = part.lastIndexOf(" --config ");
  if (i < 0) return false;
  const f = part.slice(i + 10);
  return lines.includes(part.slice(0, i)) && isFile(f, CFG);
}
if (name === "check") {
  const ok = stacks.some((st) => {
    const t = TABLE[st].check;
    const seen = { prettier: 0, lint: 0, types: 0, extra: 0 };
    for (const p of parts) {
      let k = null;
      for (const key of ["prettier", "lint", "extra"]) if (t[key].includes(p)) k = key;
      if (!k && t.types.some((b) => typesOk(p, b))) k = "types";
      if (!k) return false;
      seen[k]++;
    }
    return seen.prettier === 1 && seen.lint === 1 && seen.types === 1 && seen.extra === t.extra.length;
  });
  console.log(ok ? "ok" : "weak");
} else {
  if (parts.length !== 1) { console.log("weak"); process.exit(0); }
  const p = parts[0];
  console.log(stacks.some((st) => withConfig(p, TABLE[st].vitest)) || JEST.includes(p) ? "ok" : "weak");
}
JS
}

# 1c. scripts the seeded pre-push verify runs. A TS project whose lefthook.yml runs pnpm run check or pnpm run test:ci fails on the first push when package.json lacks the script, defines a no-op, or drops the coverage run.
if [ -f "$P/package.json" ] && [ -f "$P/lefthook.yml" ]; then
  lh_live=$(grep -v '^[[:space:]]*#' "$P/lefthook.yml" | sed 's/[[:space:]]#.*$//')
  for sc in check test:ci; do
    case "$sc" in check) rx='(pnpm run check|run-verify\.sh ts)([[:space:]]|$)' ;; *) rx='(pnpm run test:ci|check-affected-tests\.sh ts|run-verify\.sh ts)([[:space:]]|$)' ;; esac
    printf '%s\n' "$lh_live" | grep -Eq "$rx" || continue
    if ! have node; then fail "package.json script $sc" "node is not available to read package.json" "install node, then rerun"; continue; fi
    st=$(pkg_script_state "$P/package.json" "$sc")
    # shellcheck disable=SC1091 # the project's own scripts/lib.sh, read at run time
    case "$st" in
      ok) pass "package.json script $sc" ;;
      missing) if [ "$sc" = test:ci ] && have node && (. "$P/scripts/lib.sh" 2>/dev/null && declare -F ts_no_tests >/dev/null && ts_no_tests "$P"); then
          echo "NOTE package.json script test:ci: not added, the project has no vitest or jest dependency and no test file; the first push skips the tests until it has some. Add the tests, then the test:ci line of skills/scaffold/<stack>/template/package.json (migrate/general/adopt-install.md step 7)"
        else
          fail "package.json script $sc" "lefthook.yml verify runs pnpm run $sc but package.json has no such script, so the first push stops with Missing script: $sc" "add the $sc script of skills/scaffold/<stack>/template/package.json (migrate/general/adopt-install.md step 7); if the project already has a different one, ask the user before replacing it"
        fi ;;
      noop) fail "package.json script $sc" "the $sc script contains a character outside the seeded script (# \$ \\ backtick ; | > < ( ) a lone &, a newline or a carriage return), so a failing step can pass or be skipped" "restore the $sc script of skills/scaffold/<stack>/template/package.json, one && -joined chain with no shell syntax" ;;
      nostack) fail "package.json script $sc" "no single stack is detected for $sc (the rule of harness-refresh.sh: next or next.config.* is nextjs, @nestjs/core or nest-cli.json is nestjs, vite or vite.config.* is vite-react; none or both of next and nest is refused), so the seeded line to compare with cannot be chosen" "add the stack's dependency to package.json, or run harness-refresh.sh <project> --stack <stack> after fixing the project layout" ;;
      hooked) case "$sc" in
          check) hk_fix="remove precheck and postcheck (chain the work as check:project instead, see migrate/general/adopt-install.md step 7)" ;;
          *) hk_fix="remove pretest:ci and posttest:ci (move the project's test:ci work to test:ci:project, unchained by default (chain it with && pnpm run test:ci:project only for a tool the seeded test:ci does not run, such as jest or mocha): only the project's own pipeline runs it, the seeded pre-push and CI run test:ci only, see migrate/general/adopt-install.md step 7)" ;;
        esac
        fail "package.json script $sc" "package.json defines pre$sc or post$sc; npm and yarn always run them, and pnpm runs them when enable-pre-post-scripts is set, so they can change what $sc runs" "$hk_fix" ;;
      chain) fail "package.json script $sc" "the $sc script ends in pnpm run ${sc}:project but package.json has no non-empty ${sc}:project script" "add the ${sc}:project script, or drop the chained part (migrate/general/adopt-install.md step 7)" ;;
      weak) case "$sc" in
          check) need='it must equal the seeded chain of prettier --check, eslint and tsc --noEmit (tsc may add -p or --project tsconfig*.json that exists), optionally followed by && pnpm run check:project' ;;
          *) need='it must be the seeded vitest --coverage line (or a jest --coverage line), optionally with --config vitest.config.* or vite.config.* (a regular file at the project root; a coverage config under another name must be renamed or merged first), optionally followed by && pnpm run test:ci:project; any other runner (mocha, node --test) cannot be the primary runner because the coverage gate reads only vitest or jest coverage, so keep the seeded vitest line as test:ci and keep the project runner as test:ci:project, which only the project'\''s own pipeline runs (the seeded pre-push and CI run test:ci only)' ;;
        esac
        case "$sc" in
          check) keep="move it to check:project and chain it" ;;
          *) keep="move it to test:ci:project, unchained: the project's own pipeline runs it" ;;
        esac
        fail "package.json script $sc" "the $sc script is not equal in strength to the seeded one: $need" "use the $sc script of skills/scaffold/<stack>/template/package.json; to keep a project script, $keep (migrate/general/adopt-install.md step 7)" ;;
      *) fail "package.json script $sc" "package.json is not readable JSON" "make package.json valid JSON" ;;
    esac
  done
  if printf '%s\n' "$lh_live" | grep -Eq '(pnpm run test:ci|check-affected-tests\.sh ts|run-verify\.sh ts)([[:space:]]|$)' && have node \
     && [ "$(pkg_script_state "$P/package.json" test:ci)" = ok ] \
     && node -e 'const p=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").replace(/^\uFEFF/,""));const s=p.scripts["test:ci"].trim();process.exit(s.startsWith("vitest")&&!((p.devDependencies||{})["@vitest/coverage-v8"]||(p.dependencies||{})["@vitest/coverage-v8"]||(p.optionalDependencies||{})["@vitest/coverage-v8"])?0:1)' "$P/package.json"; then
    fail "coverage provider" "test:ci runs vitest --coverage but @vitest/coverage-v8 is not declared in dependencies, devDependencies or optionalDependencies, so the first push stops" "pnpm add -D @vitest/coverage-v8 at the installed vitest version"
  fi
  # A jest test:ci line passes the script check above, but gate-ratchet.sh reads a coverage floor only from a jest.config.* file, so a project without one has no floor to hold.
  if printf '%s\n' "$lh_live" | grep -Eq '(pnpm run test:ci|check-affected-tests\.sh ts|run-verify\.sh ts)([[:space:]]|$)' && have node \
     && [ "$(pkg_script_state "$P/package.json" test:ci)" = ok ] \
     && node -e 'const p=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8").replace(/^\uFEFF/,""));process.exit(p.scripts["test:ci"].trim().startsWith("jest")?0:1)' "$P/package.json"; then
    jest_floor=0
    for jc in "$P"/jest.config.*; do
      # Limits of the reader: a floor written inside a template literal is dropped, which fails closed.
      # A regex literal that holds a quote opens a fake string, so a commented-out floor later on that same line counts.
      # Comments are removed by a scanner that tracks quotes, so a "/*" or "//" inside a string is code; a backtick template literal runs across newlines, a quoted string ends at one; an unterminated block comment hides the rest of the file, and a template literal still open at the end of the file (a stray backtick, as in a regex literal) leaves nothing to read: both fail closed. The body of a template literal is blanked, never read as code: a regex literal holding a backtick (two of them in a file pair up as a fake template) would otherwise hide a comment inside the pair and let a commented-out floor count; a real floor inside that span is lost too, which fails closed.
      if [ -f "$jc" ] && node -e 'const s=require("fs").readFileSync(process.argv[1],"utf8");let o="",i=0,q="";while(i<s.length){const c=s[i],n=s[i+1];if(q){const t=q==="\x60";if(!t)o+=c;if(c==="\\"&&i+1<s.length){if(!t)o+=n;i+=2;continue}if(c===q||(c==="\n"&&q!=="\x60"))q="";i++;continue}if(c==="\""||c==="\x27"||c==="\x60"){q=c;o+=(c==="\x60"?" ":c);i++;continue}if(c==="/"&&n==="/"){while(i<s.length&&s[i]!=="\n")i++;continue}if(c==="/"&&n==="*"){const e=s.indexOf("*/",i+2);i=e<0?s.length:e+2;o+=" ";continue}o+=c;i++}if(q!=="\x60")process.stdout.write(o)' "$jc" | grep -q 'coverageThreshold'; then jest_floor=1; fi
    done
    if [ "$jest_floor" -eq 0 ]; then
      fail "jest coverage floor" "test:ci runs jest --coverage but no jest.config.* file at the project root sets coverageThreshold, and gate-ratchet.sh reads a jest floor only from there (not from a jest key in package.json), so the coverage ratchet has no floor to hold" "add a jest.config.* with coverageThreshold.global.lines (bash scripts/set-coverage-floor.sh writes it once a jest.config.* exists)"
    fi
  fi
fi
if [ -f "$P/requirements.txt" ] && ! [ -f "$P/package.json" ]; then
  # Every requirement (continuation lines joined; comments, trailing comments, blank lines and option lines skipped) must carry a --hash=<alg>:<hex>, any algorithm.
  hs=$(awk '
    function chk(b,  t) { t = b; sub(/^[ \t]+/, "", t); if (t ~ /^-/) return; n++; if (b !~ /--hash=[a-z0-9]+:[0-9a-fA-F]+/) bad++ }
    /^[ \t]*(#|$)/ { next }
    { l = $0; sub(/\r$/, "", l); sub(/[ \t]#.*$/, "", l); buf = buf " " l; if (l ~ /\\[ \t]*$/) next; chk(buf); buf = "" }
    END { if (buf != "") chk(buf); print (n > 0 && bad == 0) ? "ok" : "bad" }' "$P/requirements.txt")
  if [ "$hs" = ok ]; then pass "requirements.txt carries hashes"
  else
    # Steps in order: 1 requirements.in (only when absent), 2 compile, 3 Dockerfile. The grep in step 1 keeps requirement lines and drops comments, blank lines and every option line (-e editable installs, -r includes, --index-url and the like): re-add each of them to requirements.in by hand if the project needs it.
    lockfix="if requirements.in is missing, create it from the current requirements first: grep -vE '^[[:space:]]*(#|-|\$)' requirements.txt | sed -E '/:\/\//!s/[[:space:]]+#.*\$//; s/[[:space:]]*\\\\\$//' > requirements.in (this drops comments, blank lines and option lines; an inline comment on a URL or VCS line stays: re-add any -e, -r or --index-url line by hand). Then run: uv pip compile requirements.in --universal --generate-hashes -o requirements.txt"
    if ls "$P"/Dockerfile* >/dev/null 2>&1 && grep -qi 'requirements' "$P"/Dockerfile* 2>/dev/null; then lockfix="$lockfix. Then make the Dockerfile install with hashes: pip install --require-hashes -r requirements.txt (check-supply-chain.sh refuses a requirements.txt install without --require-hashes)"; fi
    fail "requirements.txt hashes" "a requirement has no --hash=<alg>:<hex> entry (or the file lists none), and the licences, sbom and supplychain gates need a fully hashed lock" "$lockfix"
  fi
  # The coverage floor of a fresh fastapi scaffold is in pyproject.toml; a project moved by the refresh route may hold none. The refresh never measures coverage itself (it needs the project's tests to pass), so a missing floor is a required step that every rerun reports until it is set. The pre-push check runs the same --check.
  if [ -f "$P/scripts/set-coverage-floor.sh" ] && { [ -f "$P/pyproject.toml" ] || [ -f "$P/.coveragerc" ]; }; then
    if fl=$(cd "$P" && bash scripts/set-coverage-floor.sh --check 2>&1); then pass "coverage floor recorded"
    else fail "coverage floor" "$(printf '%s' "$fl" | tr '\n' ' ' | cut -c1-200)" "once the project's tests pass, run: bash scripts/set-coverage-floor.sh (it records min(80, measured line coverage); never type a number), and put its printed line in the pull request"; fi
  fi
fi

# 2. gitleaks and its config
gl=$(resolve gitleaks)
if [ -n "$gl" ]; then pass "gitleaks binary ($gl)"; else fail "gitleaks binary" "not resolvable" "install gitleaks (a package manager or a release binary) or put it on PATH"; fi
if [ -f "$P/.gitleaks.toml" ]; then pass ".gitleaks.toml present"; else fail ".gitleaks.toml" "missing" "run harness-refresh.sh <project> --apply to add it, or copy .gitleaks.toml from the template"; fi

# hook_file <name>: the real hook script, never a sidecar or backup; empty when there is none.
hook_file() {
  local e
  for e in sh py js mjs cjs ts; do
    if [ -f "$P/.claude/hooks/$1.$e" ]; then echo "$P/.claude/hooks/$1.$e"; return 0; fi
  done
  return 0
}

# 3. agent hooks: seeded, executable when run as scripts, registered under the right event in settings.json in exec form
# fire <hook-file> <payload>: run a guard in the project on a synthetic payload; prints "<exit status> <stderr>". The guards only read.
fire() {
  local out rc
  case "$1" in
    *.sh) out=$(cd "$P" && printf '%s' "$2" | CLAUDE_PROJECT_DIR="$P" bash "$1" 2>&1 >/dev/null); rc=$? ;;
    *.py) out=$(cd "$P" && printf '%s' "$2" | CLAUDE_PROJECT_DIR="$P" python3 "$1" 2>&1 >/dev/null); rc=$? ;;
    *) out=$(cd "$P" && printf '%s' "$2" | CLAUDE_PROJECT_DIR="$P" node "$1" 2>&1 >/dev/null); rc=$? ;;
  esac
  echo "$rc $out"
}
if [ -f "$P/.claude/settings.json" ]; then
  reg=$(settings_hooks) || reg=FAILED
  if [ "$reg" = FAILED ]; then fail ".claude/settings.json" "unreadable, or neither python3 nor node is available" "make .claude/settings.json valid JSON and install python3 or node"; reg=; fi
  if printf '%s\n' "$reg" | grep -q '^__disable__ true'; then fail "settings.json disableAllHooks" "true turns every hook off" "remove disableAllHooks from .claude/settings.json"; fi
  if printf '%s\n' "$reg" | grep -q ' ARRAY '; then fail "settings.json hooks" "an array-valued command never runs" "write each hook in exec form: command plus args"; fi
  for pair in protect-files:PreToolUse block-no-verify:PreToolUse block-env-access:PreToolUse user-prompt-guard:UserPromptSubmit post-edit-comment-check:PostToolUse stop-checks:Stop session-context:SessionStart skill-usage-log:PostToolUse; do
    name=${pair%%:*}; event=${pair#*:}
    file=$(hook_file "$name")
    if [ -z "$file" ]; then fail "hook $name" "script missing under .claude/hooks" "run harness-refresh.sh <project> --apply to add it"; continue; fi
    case "$file" in
      *.sh) [ -x "$file" ] || { fail "hook $name" "$(basename "$file") is not executable" "chmod +x .claude/hooks/$(basename "$file")"; continue; } ;;
    esac
    want="/.claude/hooks/$(basename "$file")"
    if printf '%s\n' "$reg" | awk -v w="$want" -v e="$event" '$1 == e { n = length($NF) - length(w) + 1; if (n > 0 && substr($NF, n) == w) f = 1 } END { exit !f }'; then pass "hook $name executable and registered under $event"
    else
      # A pending settings merge (the sidecar waits) is the documented step that registers it; with no sidecar it is real drift.
      if [ -e "$P/.claude/settings.json.protostar-new" ] || [ -e "$P/.claude/settings.json.templatecentral-new" ]; then regfn=later; else regfn=fail; fi
      $regfn "hook $name" "not registered under $event in .claude/settings.json" "register it under $event in .claude/settings.json; when a .protostar-new or .templatecentral-new file waits next to it, merge that file first"; fi
  done
else fail ".claude/settings.json" "missing" "run harness-refresh.sh <project> --apply to add it"; fi
if [ -f "$P/.claude/settings.local.json" ]; then
  if ! loc=$(settings_hooks "$P/.claude/settings.local.json" 2>/dev/null); then fail "settings.local.json" "unreadable or not valid JSON" "make .claude/settings.local.json valid JSON or delete it"
  elif printf '%s\n' "$loc" | grep -q '^__disable__ true'; then fail "settings.local.json disableAllHooks" "true turns every hook off" "remove disableAllHooks from .claude/settings.local.json"
  else pass "settings.local.json does not disable hooks"; fi
fi

# 3b. fire the two blocking guards on a synthetic payload; a no-op script passes the checks above but not this
guard_file() { hook_file "$1"; }
gf=$(guard_file protect-files)
if [ -n "$gf" ]; then
  r=$(fire "$gf" '{"tool_name":"Write","tool_input":{"file_path":".env","content":"x"}}') # PAYLOAD: synthetic, never read
  if [ "${r%% *}" = 2 ] && [[ "$r" == *BLOCKED* ]]; then pass "protect-files blocks a write to an environment file"; else fail "protect-files guard" "a synthetic secret write was not blocked (exit ${r%% *})" "restore .claude/hooks/protect-files.* from the template, or merge the new version from its .protostar-new or .templatecentral-new file"; fi
fi
gf=$(guard_file block-no-verify)
if [ -n "$gf" ]; then
  r=$(fire "$gf" '{"tool_name":"Bash","tool_input":{"command":"git commit --no-verify -m x"}}')
  if [ "${r%% *}" = 2 ] && [[ "$r" == *BLOCKED* ]]; then pass "block-no-verify blocks git commit --no-verify"; else fail "block-no-verify guard" "a synthetic --no-verify commit was not blocked (exit ${r%% *})" "restore .claude/hooks/block-no-verify.* from the template, or merge the new version from its .protostar-new or .templatecentral-new file"; fi
fi

# 3b2. each guard also lets a benign payload through, so a hook that always blocks does not pass
gf=$(guard_file protect-files)
if [ -n "$gf" ]; then
  r=$(fire "$gf" '{"tool_name":"Write","tool_input":{"file_path":"src/x.txt","content":"x"}}')
  if [ "${r%% *}" = 0 ]; then pass "protect-files allows an ordinary write"; else fail "protect-files guard" "an ordinary write was blocked (exit ${r%% *})" "restore .claude/hooks/protect-files.* from the template; a guard that blocks everything is not a guard"; fi
fi
gf=$(guard_file block-no-verify)
if [ -n "$gf" ]; then
  r=$(fire "$gf" '{"tool_name":"Bash","tool_input":{"command":"git status"}}')
  if [ "${r%% *}" = 0 ]; then pass "block-no-verify allows git status"; else fail "block-no-verify guard" "git status was blocked (exit ${r%% *})" "restore .claude/hooks/block-no-verify.* from the template; a guard that blocks everything is not a guard"; fi
fi
echo "NOTE: the other hooks are not fired; their content is covered by the .claude/verify-harness.sh hash check below."

# 3c. integrity: seeded guard files still hash to their origin, which also catches a hook replaced by a no-op
if [ -f "$P/.claude/verify-harness.sh" ]; then
  if vout=$(cd "$P" && bash .claude/verify-harness.sh 2>&1); then pass "verify-harness.sh: enforcement files match their origin hashes"
  else
    # With a merge still pending (any .protostar-new or .templatecentral-new file waits in .claude, scripts, .lefthook or next to lefthook.yml) the documented next step is that merge, so a first apply says NOTE; with none waiting the mismatch is real.
    pending=$(find "$P/.claude" "$P/scripts" "$P/.lefthook" \( -name '*.protostar-new' -o -name '*.templatecentral-new' \) -print -quit 2>/dev/null)
    if [ -z "$pending" ] && { [ -e "$P/lefthook.yml.protostar-new" ] || [ -e "$P/lefthook.yml.templatecentral-new" ]; }; then pending=1; fi
    if [ -n "$pending" ]; then vfn=later; vnext="merge every .protostar-new and .templatecentral-new file (start with .claude/settings.json), delete it, then run bash .claude/verify-harness.sh; after a person's own edit to a guarded file, run the re-baseline step by hand"
    else vfn=fail; vnext="no merge is waiting: restore each file the check names from git; if the change is intended (such as your finished merge), a person runs bash .claude/regen-harness.sh, then bash .claude/verify-harness.sh"; fi
    # Whole lines only, so a repair command is never cut in half; the last line holds the command and is always shown.
    vshort=$(printf '%s\n' "$vout" | awk '{ L[NR] = $0 } END { for (i = 1; i < NR; i++) { if (i > 1 && n + length(L[i]) > 800) { more = 1; break } n += length(L[i]) + 1; printf "%s ", L[i] } if (more) printf "... (run bash .claude/verify-harness.sh for the rest) "; printf "%s", L[NR] }')
    $vfn "verify-harness.sh" "$vshort" "$vnext"; fi
else fail ".claude/verify-harness.sh" "missing" "run harness-refresh.sh <project> --apply to add it"; fi

# 4. CI workflow runs the gates
ci=()
for f in "$P"/.github/workflows/*.yml "$P"/.github/workflows/*.yaml "$P"/azure-pipelines.yml "$P"/azure-pipelines/*.yml; do
  [ -f "$f" ] && ci+=("$f")
done
if [ "${#ci[@]}" -eq 0 ]; then
  cim=$(ci_marker "$P/.claude/harness.json")
  case "$cim" in
    external) echo "NOTE: CI runs outside this repo: .claude/harness.json records \"ci\": \"external\", so the missing workflow file is not a FAIL. This script cannot check that the external pipeline runs .claude/ci-gates.sh and .claude/verify-harness.sh; a reviewer must." ;;
    bad\ *) fail "CI marker" "no workflow file, and \"ci\" in .claude/harness.json is not accepted (${cim#bad }); the only allowed value is the string \"external\" at the top level" "set \"ci\": \"external\" at the top level of .claude/harness.json, or remove the key and add a CI workflow" ;;
    *) fail "CI workflow" "no .github/workflows or azure-pipelines file" "add a CI workflow that runs bash .claude/ci-gates.sh and bash .claude/verify-harness.sh; create .github/workflows/ci.yml (or azure-pipelines.yml) from the stack template. If the pipeline lives outside this repository, add the line  \"ci\": \"external\",  as a top-level key of .claude/harness.json instead (two-space indent, a string) and run this again" ;;
  esac
else
  if grep -hv '^[[:space:]]*#' "${ci[@]}" | grep -q 'ci-gates.sh'; then pass "CI runs .claude/ci-gates.sh"; else fail "CI gates" "no workflow line outside a comment runs .claude/ci-gates.sh" "add a CI step that runs bash .claude/ci-gates.sh"; fi
  if grep -hv '^[[:space:]]*#' "${ci[@]}" | grep -q 'verify-harness.sh'; then pass "CI runs .claude/verify-harness.sh"; else fail "CI harness check" "no workflow line outside a comment runs .claude/verify-harness.sh" "add a CI step that runs bash .claude/verify-harness.sh"; fi
fi
[ -f "$P/.claude/ci-gates.sh" ] || fail ".claude/ci-gates.sh" "missing" "run harness-refresh.sh <project> --apply to seed .claude/ci-gates.sh"

# 5. the project's own lint config refuses a new function of complexity 16 (probe through the project's eslint or ruff; writes nothing)
cr=$(bash "$(dirname "${BASH_SOURCE[0]}")/check-complexity-rule.sh" "$P" 2>&1)
while IFS= read -r line; do
  case "$line" in
    FAIL:*|'') ;;
    FAIL*) echo "$line"; FAILS=$((FAILS + 1)) ;;
    *) echo "$line" ;;
  esac
done <<EOF
$cr
EOF

if [ "$FAILS" -gt 0 ]; then echo "FAIL: $FAILS item(s) not live."; exit 1; fi
echo "OK: harness is live."
