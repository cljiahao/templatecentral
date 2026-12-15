#!/usr/bin/env bash
# Refresh toolchain part: the deterministic half of the toolchain an adopted or scaffolded project needs, applied by harness-refresh.sh --apply on every route.
# Usage: refresh-toolchain.sh <project-dir> <nestjs|nextjs|vite-react|fastapi> <shared-dir>
# Every edit is idempotent, adds a missing line or key and never lowers, removes or rewrites one the project has (a release age below the floor is raised, said aloud).
# TypeScript: lefthook, prettier, knip and the `prepare` script in package.json; `lefthook: false` under allowBuilds and minimumReleaseAge in pnpm-workspace.yaml;
#   the minimumReleaseAgeExclude entries the project already holds are recorded once in .claude/release-age-exclude.txt; the seeded scripts, the plugin's base copies and the seeded hooks are ignored by the eslint config, and a sonarjs/cognitive-complexity rule scoped to some extensions only gets a block for the rest (never removes or lowers a line the project has).
# fastapi: the seeded helpers and the .claude/.harness-base mirror are added to ruff extend-exclude (pyproject.toml); the helpers also go to the pyright exclude (pyrightconfig.json), which also gets the .claude/.harness-base mirror so an explicit exclude list without pyright's default `**/.*` does not check the plugin's base copies.
# A shape it cannot edit safely prints a NOTE with the manual step and changes nothing. Installing the packages stays the user's `pnpm install` / `pip install`.
# Exit 0 (notes are not failures), 2 on a usage error or a write that failed.
set -u
if [ $# -ne 3 ] || [ ! -d "$1" ] || [ ! -d "$3" ]; then echo "usage: refresh-toolchain.sh <project-dir> <stack> <shared-dir>" >&2; exit 2; fi
P=$(cd -P -- "$1" && pwd -P) || exit 2
STACK=$2
SH=$3
NL='
'
stop() { echo "refresh-toolchain: $1" >&2; exit 2; }
case "$STACK" in
  nestjs | nextjs | vite-react) V=ts; SK=$SH/../$STACK ;;
  fastapi) V=py; SK=$SH/../$STACK ;;
  *) stop "unsupported stack '$STACK'" ;;
esac
[ -d "$SK/template" ] || stop "$SK/template not found"
regular() { [ -f "$1" ] && [ ! -L "$1" ]; }
# add_release_age_exclude <entry>: appends one entry line to $rl, first ending an unterminated last line.
add_release_age_exclude() {
  local nl=
  [ -z "$(tail -c 1 "$rl")" ] || nl=$'\n'
  printf '%s%s\n' "$nl" "$1" >>"$rl"
}
# swap <tmp> <dest>: the temp file replaces the destination with its mode kept.
swap() { cp -p -- "$2" "$1.mode" 2>/dev/null && cat "$1" >"$1.mode" && mv -- "$1.mode" "$2" && rm -f -- "$1"; }
tver() { sed -n "s/^[[:space:]]*\"$1\":[[:space:]]*\"\\([^\"]*\\)\".*/\\1/p" "$SK/template/package.json" | head -n 1; }

if [ "$V" = ts ]; then
  pj=$P/package.json
  if regular "$pj"; then
    pins=""
    for dep in lefthook prettier knip; do
      v=$(tver "$dep"); [ -n "$v" ] || stop "$SK/template/package.json has no $dep version"
      pins="$pins $dep@$v"
    done
    # shellcheck disable=SC2086
    node -e '
      const fs = require("fs"), f = process.argv[1], pins = process.argv.slice(2);
      const text = fs.readFileSync(f, "utf8"); let pkg;
      try { pkg = JSON.parse(text); } catch (e) { pkg = null; }
      if (!pkg || typeof pkg !== "object" || Array.isArray(pkg)) {
        console.log("NOTE: package.json is not valid JSON, so it is left untouched: declare lefthook, prettier and knip (the ranges in the stack\x27s template/package.json) and the prepare script yourself.");
        process.exit(0);
      }
      const dev = Object.assign({}, pkg.devDependencies), added = [];
      for (const pin of pins) {
        const i = pin.lastIndexOf("@"), name = pin.slice(0, i);
        if ((pkg.dependencies && pkg.dependencies[name]) || dev[name]) continue;
        dev[name] = pin.slice(i + 1); added.push(pin);
      }
      const scripts = Object.assign({}, pkg.scripts);
      if (!scripts.prepare) { scripts.prepare = "lefthook install || true"; pkg.scripts = scripts; added.push("script prepare"); }
      if (!added.length) process.exit(0);
      pkg.devDependencies = dev;
      const m = /^[ \t]+/m.exec(text);
      fs.writeFileSync(f, JSON.stringify(pkg, null, m ? m[0] : 2) + (text.endsWith("\n") ? "\n" : ""));
      console.log("Declared " + added.join(", ") + " in package.json: run pnpm install to fetch them.");
    ' "$pj" $pins || stop "cannot edit $pj"
  else
    echo "NOTE: no regular package.json: declare lefthook, prettier and knip (the ranges in the stack's template/package.json) yourself."
  fi

  ws=$P/pnpm-workspace.yaml
  if regular "$ws"; then
    tmp=$ws.tc-new.$$
    want=$(sed -n 's/^minimumReleaseAge:[[:space:]]*\([0-9][0-9]*\)[[:space:]]*$/\1/p' "$SK/template/pnpm-workspace.yaml" | head -n 1)
    [ -n "$want" ] || stop "$SK/template/pnpm-workspace.yaml has no minimumReleaseAge"
    cur=$(sed -n 's/^minimumReleaseAge:[[:space:]]*\(.*[^[:space:]]\)[[:space:]]*$/\1/p' "$ws" | head -n 1)
    # Order matters: the key is set before any `pnpm install`, because pnpm applies the age to every resolve and check-supply-chain refuses a file without it.
    if grep -q "$(printf '\r')" "$ws"; then echo "NOTE: pnpm-workspace.yaml has CRLF line endings; set minimumReleaseAge: $want and lefthook: false under allowBuilds yourself."
    else
      awk -v want="$want" -v cur="$cur" '
        BEGIN { have = (cur != ""); fix = have && cur ~ /^[0-9]+$/ && cur + 0 < 1440 }
        NR == 1 && !have { print "minimumReleaseAge: " want; print "" }
        /^minimumReleaseAge:/ && fix { print "minimumReleaseAge: " want; next }
        { print }' "$ws" >"$tmp" || { rm -f -- "$tmp"; stop "cannot write $tmp"; }
      case "$cur" in
        '') echo "Set minimumReleaseAge: $want in pnpm-workspace.yaml." ;;
        *[!0-9]*) echo "NOTE: minimumReleaseAge in pnpm-workspace.yaml is '$cur', which the check cannot read: set a number of minutes, at least 1440 ($want in the template)." ;;
        *) if [ "$cur" -lt 1440 ]; then echo "Raised minimumReleaseAge from $cur to $want in pnpm-workspace.yaml."; fi ;;
      esac
      swap "$tmp" "$ws" || stop "cannot write $ws"
      if ! grep -Eq '^[[:space:]]+lefthook:' "$ws"; then
        if grep -Eq '^allowBuilds:[[:space:]]*$' "$ws"; then
          awk '{ print } /^allowBuilds:[[:space:]]*$/ && !d { print "  lefthook: false"; d = 1 }' "$ws" >"$tmp" || { rm -f -- "$tmp"; stop "cannot write $tmp"; }
          swap "$tmp" "$ws" || stop "cannot write $ws"
          echo "Added lefthook: false under allowBuilds in pnpm-workspace.yaml."
        elif ! grep -Eq '^allowBuilds:' "$ws"; then
          { cat "$ws"; [ -z "$(tail -c 1 "$ws")" ] || printf '\n'; printf 'allowBuilds:\n  lefthook: false\n'; } >"$tmp" || { rm -f -- "$tmp"; stop "cannot write $tmp"; }
          swap "$tmp" "$ws" || stop "cannot write $ws"
          echo "Added allowBuilds with lefthook: false to pnpm-workspace.yaml."
        else
          echo "NOTE: allowBuilds in pnpm-workspace.yaml is not a block; add 'lefthook: false' to it yourself (pnpm install fails with ERR_PNPM_IGNORED_BUILDS without it)."
        fi
      fi
    fi
    # The entries minimumReleaseAgeExclude already holds are recorded once, so check-supply-chain accepts exactly those. Each one is printed for a human to review; the step never adds one.
    rl=$P/.claude/release-age-exclude.txt
    if ex=$(cd "$P" && bash "$SH/template/scripts/check-supply-chain.sh" --list-excludes 2>/dev/null); then
      if [ -n "$ex" ]; then
        [ ! -L "$P/.claude" ] || stop "$P/.claude is a symlink"
        mkdir -p "$P/.claude" || stop "cannot create $P/.claude"
        if [ ! -e "$rl" ] && [ ! -L "$rl" ]; then cp -- "$SH/template/.claude/release-age-exclude.txt" "$rl" || stop "cannot write $rl"; fi
        regular "$rl" || stop "$rl is not a regular file"
        printf '%s\n' "$ex" | while IFS= read -r e; do
          [ -n "$e" ] || continue
          grep -qxF -- "$e" "$rl" && continue
          add_release_age_exclude "$e" || exit 1
          echo "Release-age exemption recorded in .claude/release-age-exclude.txt (review each): $e"
        done || stop "cannot write $rl"
      fi
    else
      echo "NOTE: minimumReleaseAgeExclude could not be read as exact package names, so no entry was recorded and check-supply-chain refuses it. Use one exact name per entry (also move any from package.json or .npmrc into pnpm-workspace.yaml), then run the refresh again."
    fi
  else
    echo "NOTE: no regular pnpm-workspace.yaml: create it from the stack's template/pnpm-workspace.yaml (minimumReleaseAge, allowBuilds with lefthook: false) before pnpm install."
  fi

  # The seeded scripts, the plugin's base copies and the seeded hooks are guarded harness files; they are not the project's code, so the project lint ignores exactly them (never a directory glob that would also hide a project hook), as the template config does. A rule that names sonarjs/cognitive-complexity for some extensions only gets a block for the rest, so the live check reaches every source file.
  ec=$P/eslint.config.mjs
  ign="scripts/{check-comments,duplicate-tests-ts,check-route-logging}.mjs"
  anchor='^(export default (\[|tseslint\.config\(|defineConfig\(\[?)|const [A-Za-z_][A-Za-z0-9_]* = (tseslint\.config\(|defineConfig\(\[?))$'
  # A config that exports the array itself is anchored on that line; the const form (a config call assigned to a name, exported below) counts only when it is the sole such line.
  anchor_ed='^export default (\[|tseslint\.config\(|defineConfig\(\[?)$'
  if [ -f "$ec" ] && [ "$(grep -Ec "$anchor_ed" "$ec")" -eq 1 ]; then anchor=$anchor_ed; fi
  if regular "$ec"; then
    ents=""
    if ! grep -q 'check-comments' "$ec"; then
      # Only the scripts the manifest seeds are ignored: a project's own script of the same name is project code and stays linted.
      sp0=$P/.claude/seeded-paths.txt; names=""
      for n in check-comments duplicate-tests-ts check-route-logging; do
        if ! regular "$sp0" || grep -qxF "scripts/$n.mjs" "$sp0"; then names="${names:+$names,}$n"; fi
      done
      case $names in '') ;; *,*) ents="scripts/{$names}.mjs" ;; *) ents="scripts/$names.mjs" ;; esac
    fi
    if ! grep -Eq "['\"]\.claude/\*\*['\"]" "$ec"; then
      sp=$P/.claude/seeded-paths.txt
      hooks=""
      if regular "$sp"; then hooks=$(grep -E '^\.claude/[A-Za-z0-9._/-]+\.[cm]?[jt]s$' "$sp" | grep -vE '\.\.|\.d\.[cm]?ts$|^\.claude/\.harness-base/' || true); fi
      for e in '.claude/.harness-base/**' $hooks; do
        grep -qF -- "'$e'" "$ec" || ents="${ents:+$ents$NL}$e"
      done
    fi
    cx=$(node -e '
      const fs = require("fs"), t = fs.readFileSync(process.argv[1], "utf8"), KEY = "sonarjs/cognitive-complexity";
      const ALL = ["js", "jsx", "mjs", "cjs", "ts", "tsx", "mts", "cts"];
      if (!t.includes(KEY)) { console.log("NONE"); process.exit(0); }
      const around = (i) => {
        let depth = 0, last = -1;
        for (let k = i - 1; k >= 0; k--) {
          const c = t[k];
          if ("}])".includes(c)) depth++;
          else if ("{([".includes(c)) { if (depth > 0) depth--; else if (c === "{") last = k; else return last; }
        }
        return -1;
      };
      const cov = new Set(); let unknown = false;
      for (let i = t.indexOf(KEY); i >= 0; i = t.indexOf(KEY, i + 1)) {
        const s = around(i); let d = 0, e = -1;
        if (s >= 0) for (let k = s; k < t.length; k++) { if ("{([".includes(t[k])) d++; else if ("})]".includes(t[k]) && --d === 0) { e = k; break; } }
        if (s < 0 || e < 0) { unknown = true; continue; }
        const obj = t.slice(s, e + 1), m = /\bfiles\s*:\s*\[([^\]]*)\]/.exec(obj);
        if (!m) { if (/\bfiles\s*:/.test(obj)) unknown = true; else ALL.forEach((x) => cov.add(x)); continue; }
        if (/\*\*\/\*[\x27"\x60]/.test(m[1]) || /[\x27"\x60]\*[\x27"\x60]/.test(m[1])) { ALL.forEach((x) => cov.add(x)); continue; }
        const tok = new Set(m[1].match(/[A-Za-z]+/g) || []);
        ALL.filter((x) => tok.has(x)).forEach((x) => cov.add(x));
      }
      const miss = ALL.filter((x) => !cov.has(x)), pl = /import\s+(?:\*\s+as\s+)?(\w+)\s+from\s+[\x27"]eslint-plugin-sonarjs[\x27"]/.exec(t);
      console.log(unknown ? "UNKNOWN" : miss.length ? "MISS|" + miss.join(",") + "|" + (pl ? pl[1] : "") : "OK");
    ' "$ec" 2>/dev/null) || cx=UNKNOWN
    ins=""
    if [ -n "$ents" ]; then
      n=$(printf '%s\n' "$ents" | grep -c .)
      if [ "$n" -eq 1 ]; then ins="  { ignores: ['$ents'] },$NL"
      else ins="  {$NL    ignores: [$NL$(printf '%s\n' "$ents" | sed "s/.*/      '&',/")$NL    ],$NL  },$NL"; fi
    fi
    blk=""; manual=""
    case "$cx" in
      MISS\|*)
        mx=${cx#MISS|}; mexts=${mx%%|*}; plug=${mx#*|}
        [ -n "$plug" ] || plug="sonarjs"
        blk="  {$NL    files: ['**/*.{$mexts}'],$NL    plugins: { $([ "$plug" = sonarjs ] && echo sonarjs || echo "sonarjs: $plug") },$NL    rules: { 'sonarjs/cognitive-complexity': ['error', 15] },$NL  },$NL"
        if [ "$plug" = sonarjs ] && ! grep -Eq "import[[:space:]]+(\*[[:space:]]+as[[:space:]]+)?sonarjs[[:space:]]+from[[:space:]]+['\"]eslint-plugin-sonarjs['\"]" "$ec"; then manual="$blk"; blk=""; fi ;;
      UNKNOWN) manual="  {$NL    files: ['**/*.{js,jsx,mjs,cjs,mts,cts}'],$NL    plugins: { sonarjs },$NL    rules: { 'sonarjs/cognitive-complexity': ['error', 15] },$NL  },$NL" ;;
    esac
    if [ -n "$manual" ]; then
      echo "NOTE: the config names sonarjs/cognitive-complexity but its scope could not be edited safely; add this block to the flat eslint config yourself (the plugin is the one it already loads) so every .js .jsx .mjs .cjs .mts .cts file is checked, then run the complexity check:"
      printf '%s' "$manual"
    fi
    if [ -n "$ins$blk" ]; then
      if grep -q "$(printf '\r')" "$ec" || [ "$(grep -Ec "$anchor" "$ec")" -ne 1 ] || [ "$(grep -c '^export default ' "$ec")" -ne 1 ]; then
        if [ -n "$ents" ]; then
          echo "NOTE: add { ignores: [$(printf '%s\n' "$ents" | sed "s/.*/'&'/" | paste -sd, - | sed 's/,/, /g')] } to the flat eslint config yourself: without it plain eslint lints the seeded harness files and fails."
        fi
        if [ -n "$blk" ]; then echo "NOTE: add this block to the flat eslint config yourself so the complexity rule reaches every source file:"; printf '%s' "$blk"; fi
      else
        tmp=$ec.tc-new.$$
        printf '%s%s' "$ins" "$blk" >"$tmp.ins" || stop "cannot write $tmp.ins"
        RE="$anchor" awk -v a="$tmp.ins" '{ print } $0 ~ ENVIRON["RE"] && !d { while ((getline l < a) > 0) print l; d = 1 }' "$ec" >"$tmp" || { rm -f -- "$tmp" "$tmp.ins"; stop "cannot write $tmp"; }
        rm -f -- "$tmp.ins"
        swap "$tmp" "$ec" || stop "cannot write $ec"
        if [ -n "$ents" ]; then echo "Added the ignores for the seeded harness files to eslint.config.mjs:"; printf '%s\n' "$ents" | sed 's/^/  /'; fi
        if [ -n "$blk" ]; then echo "Added the sonarjs/cognitive-complexity block (error, 15) for **/*.{$mexts} to eslint.config.mjs."; fi
      fi
    fi
  else
    echo "NOTE: no flat eslint.config.mjs: add { ignores: ['$ign'] } to the project's eslint config yourself."
  fi
  exit 0
fi

# fastapi
helpers='".claude/.harness-base" "scripts/check-comments.py" "scripts/assertless_tests_py.py" "scripts/py-env.py"'
pt=$P/pyproject.toml
pyx=""
for c in python3 python3.14 python3.13 python3.12 python3.11; do
  if command -v "$c" >/dev/null 2>&1 && "$c" -c "import tomllib" >/dev/null 2>&1; then pyx=$c; break; fi
done
if regular "$pt" && [ ! -e "$P/ruff.toml" ] && [ ! -e "$P/.ruff.toml" ]; then
  if [ -z "$pyx" ]; then echo "NOTE: add the seeded helpers $helpers to extend-exclude under [tool.ruff] in pyproject.toml yourself (a python 3.11+ re-parses the edit; none is here)."
  else
    "$pyx" -I - "$pt" "$helpers" <<'PY' || stop "cannot edit $pt"
import re, sys, tomllib
f, want = sys.argv[1], [w.strip('"') for w in sys.argv[2].split()]
t = open(f, newline="").read()
def manual(why=""):
    print("NOTE: add the seeded helpers " + " ".join('"%s"' % w for w in want) + " to extend-exclude under [tool.ruff] in pyproject.toml yourself" + (" (" + why + ")" if why else "") + ": plain ruff check . fails on them otherwise."); sys.exit(0)
try:
    d = tomllib.loads(t)
except Exception:
    manual("it does not parse")
if "\r" in t: manual("CRLF line endings")
ruff = d.get("tool", {}).get("ruff", {})
have = ruff.get("extend-exclude", [])
if not isinstance(have, list): manual("extend-exclude is not a list")
if "lint" in ruff and "extend-exclude" not in ruff and any(re.match(r"lint\s*(\.|=)", l) for l in t.split("\n")): manual("the lint keys are dotted or inline")
missing = [w for w in want if w not in have]
if not missing: sys.exit(0)
lines = t.split("\n")
at = [i for i, l in enumerate(lines) if l.strip() == "[tool.ruff]"]
if "extend-exclude" in ruff:
    if not at: manual("the key is not under a plain [tool.ruff] header")
    end = next((j for j in range(at[0] + 1, len(lines)) if lines[j].lstrip().startswith("[")), len(lines))
    k = [j for j in range(at[0] + 1, end) if re.match(r"extend-exclude\s*=", lines[j])]
    if len(k) != 1: manual("the key is not one plain line")
    k = k[0]
    val = lines[k].split("=", 1)[1].strip()
    one = re.match(r"^\[([^\[\]]*)\]\s*(#.*)?$", val)
    if val == "[":
        lines[k + 1:k + 1] = ['  "%s",' % w for w in missing]
    elif one:
        inner = one.group(1).rstrip().rstrip(",").rstrip()
        lines[k] = lines[k].split("=", 1)[0] + "= [" + (inner + ", " if inner else "") + ", ".join('"%s"' % w for w in missing) + "]" + (" " + one.group(2) if one.group(2) else "")
    else:
        manual("extend-exclude is not a plain array")
else:
    block = ["extend-exclude = ["] + ['  "%s",' % w for w in want] + ["]"]
    if at: lines[at[0] + 1:at[0] + 1] = block
    elif "ruff" in d.get("tool", {}): manual("the ruff table is not a plain [tool.ruff] header")
    else:
        while lines and lines[-1] == "": lines.pop()
        lines += ["", "[tool.ruff]"] + block + [""]
out = "\n".join(lines)
try:
    ok = all(w in tomllib.loads(out)["tool"]["ruff"]["extend-exclude"] for w in want)
except Exception:
    ok = False
if not ok: manual("the edit did not re-parse")
open(f, "w", newline="").write(out)
print("Added the seeded helpers to extend-exclude under [tool.ruff] in pyproject.toml.")
PY
  fi
else
  echo "NOTE: add the seeded helpers $helpers to extend-exclude in the config ruff reads (ruff.toml, .ruff.toml or pyproject.toml) yourself: plain ruff check . fails on them otherwise."
fi

# The dev tools the seeded gates run (import-linter, vulture, complexipy) are pinned as the stack template pins them; an existing line of the project is never rewritten.
rd=$P/requirements-dev.txt
if regular "$rd"; then
  for pkg in import-linter vulture complexipy; do
    grep -iEq "^$pkg([<>=!~]|\$)" "$rd" && continue
    line=$(grep -iE "^$pkg([<>=!~]|\$)" "$SK/template/requirements-dev.txt" | head -n 1)
    [ -n "$line" ] || stop "$SK/template/requirements-dev.txt has no $pkg line"
    nl=""; [ -z "$(tail -c 1 "$rd")" ] || nl=$'\n'
    printf '%s%s\n' "$nl" "$line" >>"$rd" || stop "cannot write $rd"
    echo "Added $line to requirements-dev.txt."
  done
else
  echo "NOTE: no regular requirements-dev.txt: add import-linter, vulture and complexipy (pins in the stack template's requirements-dev.txt) to the project's dev dependencies yourself; the layer, dead-code and py-sonar gates need them."
fi

# The seeded gates read the template's ruff rule set, the tidy-imports and pylint settings, the pytest pythonpath and the vulture config. Each one is written only where the project has none; a project value stays and is reported.
if regular "$pt" && [ -n "$pyx" ]; then
  "$pyx" -I - "$pt" "$SK/template/pyproject.toml" "$P" <<'PY' || stop "cannot edit $pt"
import os, re, sys, tomllib
f, tpl, root = sys.argv[1:4]
t = open(f, newline="").read()
tt = open(tpl).read()
td = tomllib.loads(tt)["tool"]
def note(m): print("NOTE: " + m)
try:
    d = tomllib.loads(t)
except Exception:
    note("pyproject.toml does not parse, so the seeded ruff, pytest and vulture settings were not added: copy them from the stack template's pyproject.toml yourself."); sys.exit(0)
if "\r" in t:
    note("pyproject.toml has CRLF line endings, so the seeded ruff, pytest and vulture settings were not added: copy them from the stack template's pyproject.toml yourself."); sys.exit(0)
tool = d.get("tool", {})
lines = t.split("\n")
def block(name):
    tl = tt.split("\n")
    i = next(k for k, l in enumerate(tl) if l.strip() == "[" + name + "]")
    j = next((k for k in range(i + 1, len(tl)) if tl[k].startswith("[")), len(tl))
    b = tl[i:j]
    while b and b[-1] == "": b.pop()
    return b
def header(name):
    return next((k for k, l in enumerate(lines) if l.strip() == "[" + name + "]"), None)
def append(b):
    while lines and lines[-1] == "": lines.pop()
    lines.extend([""] + b + [""])
def under(code, have): return any(h == "ALL" or code == h or code.startswith(h) for h in have)
added = []
ruff = tool.get("ruff", {})
lint = ruff.get("lint", {})
if os.path.exists(os.path.join(root, "ruff.toml")) or os.path.exists(os.path.join(root, ".ruff.toml")):
    note("a ruff.toml is the ruff config, so the seeded rule set, tidy-imports and pylint settings were not added: copy them from the stack template's pyproject.toml into it yourself (the py-sonar gate fails until the rules are selected).")
else:
    want = td["ruff"]["lint"]["select"]
    have = [c for k in ("select", "extend-select") for c in lint.get(k, []) if isinstance(c, str)]
    miss = [c for c in want if not under(c, have)]
    ign = [i for i in lint.get("ignore", []) if isinstance(i, str) and any(i.startswith(w) or w.startswith(i) for w in want)]
    if ign: note("ignore in [tool.ruff.lint] names " + ", ".join(ign) + ", which the seeded rule set selects: left as the project has it; review whether the seeded gates still pass.")
    manual = False
    if miss:
        arr = "[" + ", ".join('"%s"' % c for c in miss) + "]"
        h = header("tool.ruff.lint")
        k = None
        if "extend-select" in lint and h is not None:
            end = next((j for j in range(h + 1, len(lines)) if lines[j].lstrip().startswith("[")), len(lines))
            ks = [j for j in range(h + 1, end) if re.match(r"extend-select\s*=", lines[j])]
            k = ks[0] if len(ks) == 1 else None
            if k is None: manual = True
        if manual: pass
        elif k is not None:
            val = lines[k].split("=", 1)[1].strip()
            one = re.match(r"^\[([^\[\]]*)\]\s*(#.*)?$", val)
            if val == "[":
                lines[k + 1:k + 1] = ['  "%s",' % c for c in miss]
            elif one:
                inner = one.group(1).rstrip().rstrip(",").rstrip()
                lines[k] = lines[k].split("=", 1)[0] + "= [" + (inner + ", " if inner else "") + ", ".join('"%s"' % c for c in miss) + "]" + (" " + one.group(2) if one.group(2) else "")
            else: manual = True
        elif "extend-select" in lint: manual = True
        elif h is not None: lines.insert(h + 1, "extend-select = " + arr)
        elif "lint" in ruff: manual = True
        else: append(["[tool.ruff.lint]", "extend-select = " + arr])
        if manual: note("add " + ", ".join(miss) + " to extend-select under [tool.ruff.lint] in pyproject.toml yourself (the key is not one plain line): the py-sonar gate fails until they are selected.")
        else: added.append("the seeded ruff rules " + ", ".join(miss))
    tidy = lint.get("flake8-tidy-imports", {})
    if not tidy: append(block("tool.ruff.lint.flake8-tidy-imports")); added.append("flake8-tidy-imports")
    if "banned-api" not in tidy: append(block("tool.ruff.lint.flake8-tidy-imports.banned-api")); added.append("flake8-tidy-imports banned-api")
    if "pylint" not in lint: append(block("tool.ruff.lint.pylint")); added.append("pylint max-args")
    elif lint["pylint"].get("max-args") != 7: note("[tool.ruff.lint.pylint] max-args is not 7 (the Sonar S107 limit the seeded gates assume): left as the project has it.")
    if "per-file-ignores" not in lint: append(block("tool.ruff.lint.per-file-ignores")); added.append("test per-file-ignores")
dirs = [x for x in ("src", "test", "tests") if os.path.isdir(os.path.join(root, x))]
if any(os.path.exists(os.path.join(root, x)) for x in ("pytest.ini", "tox.ini", "setup.cfg")) and "pytest" not in tool:
    note("a pytest.ini, tox.ini or setup.cfg may hold the pytest config: make sure pythonpath there reaches " + ", ".join(dirs or ["src"]) + " so the tests import the code.")
elif dirs:
    ini = tool.get("pytest", {}).get("ini_options", {})
    if "pythonpath" not in ini:
        h = header("tool.pytest.ini_options")
        pp = "pythonpath = [" + ", ".join('"%s"' % x for x in dirs) + "]"
        if h is not None: lines.insert(h + 1, pp); added.append("pytest pythonpath")
        elif "pytest" in tool: note("add " + pp + " under [tool.pytest.ini_options] in pyproject.toml yourself.")
        else: append(["[tool.pytest.ini_options]", pp]); added.append("pytest pythonpath")
if "vulture" not in tool and dirs:
    ign_dec = td["vulture"]["ignore_decorators"]
    append(["[tool.vulture]", "# Dead-code gate (scripts/check-dead-code.sh). Reads the source and test directories, so a helper only a test calls still counts as used.",
            "paths = [" + ", ".join('"%s"' % x for x in dirs) + "]", "min_confidence = 60",
            "# reason: FastAPI and pydantic call these through decorators, so no import names them",
            "ignore_decorators = [" + ", ".join('"%s"' % x for x in ign_dec) + "]",
            "# reason: pydantic reads these attributes by name",
            'ignore_names = ["model_config", "cls"]'])
    added.append("[tool.vulture]")
elif "vulture" in tool: note("[tool.vulture] is the project's own: left as it is.")
if "importlinter" not in tool and not os.path.exists(os.path.join(root, ".importlinter")):
    note("no importlinter config: add [tool.importlinter] with a layer contract that matches the project's layers (the stack template's pyproject.toml and docs/architecture.md show the shape); a contract cannot be derived from code, and a wrong one fails the first push.")
if not added: sys.exit(0)
out = "\n".join(lines)
if not out.endswith("\n"): out += "\n"
try:
    r = tomllib.loads(out)["tool"]
    ok = r.get("ruff", {}).get("lint", {}).get("select") == lint.get("select")
except Exception:
    ok = False
if not ok:
    note("the edit to pyproject.toml did not re-parse, so nothing was written: copy " + "; ".join(added) + " from the stack template's pyproject.toml yourself."); sys.exit(0)
open(f, "w", newline="").write(out)
print("Added to pyproject.toml: " + "; ".join(added) + ".")
PY
elif regular "$pt"; then
  echo "NOTE: copy the ruff rule set, tidy-imports and pylint settings, pytest pythonpath and [tool.vulture] from the stack template's pyproject.toml into pyproject.toml yourself (a python 3.11+ re-parses the edit; none is here)."
fi

pc=$P/pyrightconfig.json
if [ ! -e "$pc" ] && [ ! -L "$pc" ]; then
  if grep -q '^\[tool\.pyright\]' "$pt" 2>/dev/null; then
    if [ -z "$pyx" ]; then
      echo "NOTE: pyproject.toml has [tool.pyright] and no pyrightconfig.json: move it into pyrightconfig.json (adopt-install.md fastapi step 8) and add the seeded helpers to its exclude."
    else
      "$pyx" -I - "$pt" "$SK/template/pyrightconfig.json" "$pc" <<'PY' || stop "cannot write $pc"
import json, sys, tomllib
src, tpl, dst = sys.argv[1:4]
c = json.load(open(tpl))
mine = tomllib.load(open(src, "rb")).get("tool", {}).get("pyright", {})
for k in ("venvPath", "venv", "pythonVersion", "pythonPlatform", "include", "exclude", "ignore"):
    if k in mine: c[k] = mine[k]
open(dst, "w").write(json.dumps(c, indent=2) + "\n")
print("NOTE: wrote pyrightconfig.json (strict) from [tool.pyright] in pyproject.toml; the file wins over the table, so remove [tool.pyright] from pyproject.toml.")
PY
    fi
  else
    cp -- "$SK/template/pyrightconfig.json" "$pc" || stop "cannot write $pc"
    echo "Wrote pyrightconfig.json from the stack template: set venvPath, venv and pythonVersion to the project's own, then add the seeded helpers to its exclude."
  fi
fi
if regular "$pc"; then
  node -e '
    const fs = require("fs"), f = process.argv[1], want = process.argv.slice(2);
    const text = fs.readFileSync(f, "utf8"); let c;
    try { c = JSON.parse(text); } catch (e) { console.log("NOTE: pyrightconfig.json has comments or is not strict JSON: add the seeded helpers " + want.join(", ") + " to its exclude yourself."); process.exit(0); }
    if (c.exclude !== undefined && !Array.isArray(c.exclude)) { console.log("NOTE: exclude in pyrightconfig.json is not a list: add the seeded helpers " + want.join(", ") + " yourself."); process.exit(0); }
    const ex = c.exclude || ["**/node_modules", "**/__pycache__", "**/.*"];
    const miss = want.filter((w) => !ex.includes(w));
    if (!miss.length) process.exit(0);
    c.exclude = ex.concat(miss);
    const m = /^[ \t]+/m.exec(text);
    fs.writeFileSync(f, JSON.stringify(c, null, m ? m[0] : 2) + "\n");
    console.log("Added the seeded helpers to the pyright exclude in pyrightconfig.json.");
  ' "$pc" scripts/check-comments.py scripts/assertless_tests_py.py scripts/py-env.py .claude/.harness-base || stop "cannot edit $pc"
fi
exit 0
