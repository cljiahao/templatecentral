#!/usr/bin/env bash
# Refresh toolchain part: the deterministic half of the toolchain an adopted or scaffolded project needs, applied by harness-refresh.sh --apply on every route.
# Usage: refresh-toolchain.sh <project-dir> <nestjs|nextjs|vite-react|fastapi> <shared-dir>
# Every edit is idempotent, adds a missing line or key and never lowers, removes or rewrites one the project has (a release age below the floor is raised, said aloud).
# TypeScript: lefthook, prettier, knip and the `prepare` script in package.json; `lefthook: false` under allowBuilds and minimumReleaseAge in pnpm-workspace.yaml;
#   the minimumReleaseAgeExclude entries the project already holds are recorded once in .claude/release-age-exclude.txt; the seeded scripts are ignored by the eslint config.
# fastapi: the seeded helpers are added to ruff extend-exclude (pyproject.toml) and to the pyright exclude (pyrightconfig.json).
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
      const text = fs.readFileSync(f, "utf8"), pkg = JSON.parse(text);
      const dev = Object.assign({}, pkg.devDependencies), added = [];
      for (const pin of pins) {
        const i = pin.lastIndexOf("@"), name = pin.slice(0, i);
        if ((pkg.dependencies && pkg.dependencies[name]) || dev[name]) continue;
        dev[name] = pin.slice(i + 1); added.push(pin);
      }
      const scripts = Object.assign({}, pkg.scripts);
      if (!scripts.prepare) { scripts.prepare = "lefthook install || true"; pkg.scripts = scripts; added.push("script prepare"); }
      if (!added.length) process.exit(0);
      pkg.devDependencies = Object.fromEntries(Object.entries(dev).sort(([a], [b]) => (a < b ? -1 : 1)));
      const m = /^[ \t]+/m.exec(text);
      fs.writeFileSync(f, JSON.stringify(pkg, null, m ? m[0] : 2) + (text.endsWith("\n") ? "\n" : ""));
      console.log("Declared " + added.join(", ") + " in package.json: run pnpm install to fetch them.");
    ' "$pj" $pins || stop "cannot edit $pj (is it valid JSON?)"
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
          { [ -z "$(tail -c 1 "$rl")" ] || printf '\n'; printf '%s\n' "$e"; } >>"$rl" || exit 1
          echo "Release-age exemption recorded in .claude/release-age-exclude.txt (review each): $e"
        done || stop "cannot write $rl"
      fi
    else
      echo "NOTE: minimumReleaseAgeExclude could not be read as exact package names, so no entry was recorded and check-supply-chain refuses it. Use one exact name per entry (also move any from package.json or .npmrc into pnpm-workspace.yaml), then run the refresh again."
    fi
  else
    echo "NOTE: no regular pnpm-workspace.yaml: create it from the stack's template/pnpm-workspace.yaml (minimumReleaseAge, allowBuilds with lefthook: false) before pnpm install."
  fi

  # The seeded scripts are guarded harness files nobody edits; they are not the project's code, so the project lint ignores them as the template config does.
  ec=$P/eslint.config.mjs
  ign="scripts/{check-comments,duplicate-tests-ts,check-route-logging}.mjs"
  if regular "$ec"; then
    if grep -q 'check-comments' "$ec"; then :
    elif grep -q "$(printf '\r')" "$ec" || ! grep -Eq '^export default (\[|tseslint\.config\(|defineConfig\()$' "$ec" || [ "$(grep -c '^export default ' "$ec")" -ne 1 ]; then
      echo "NOTE: add { ignores: ['$ign'] } to the flat eslint config yourself: without it plain eslint lints the seeded scripts and fails."
    else
      tmp=$ec.tc-new.$$
      awk -v ign="$ign" '{ print } /^export default (\[|tseslint\.config\(|defineConfig\()$/ && !d { print "  { ignores: [\x27" ign "\x27] },"; d = 1 }' "$ec" >"$tmp" || { rm -f -- "$tmp"; stop "cannot write $tmp"; }
      swap "$tmp" "$ec" || stop "cannot write $ec"
      echo "Added the ignore for the seeded scripts ($ign) to eslint.config.mjs."
    fi
  else
    echo "NOTE: no flat eslint.config.mjs: add { ignores: ['$ign'] } to the project's eslint config yourself."
  fi
  exit 0
fi

# fastapi
helpers='"scripts/check-comments.py" "scripts/assertless_tests_py.py" "scripts/py-env.py"'
pt=$P/pyproject.toml
if regular "$pt" && [ ! -e "$P/ruff.toml" ] && [ ! -e "$P/.ruff.toml" ]; then
  pyx=""
  for c in python3 python3.14 python3.13 python3.12 python3.11; do
    if command -v "$c" >/dev/null 2>&1 && "$c" -c "import tomllib" >/dev/null 2>&1; then pyx=$c; break; fi
  done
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

pc=$P/pyrightconfig.json
if [ ! -e "$pc" ] && [ ! -L "$pc" ]; then
  if grep -q '^\[tool\.pyright\]' "$pt" 2>/dev/null; then
    echo "NOTE: pyproject.toml has [tool.pyright] and no pyrightconfig.json: move it into pyrightconfig.json (adopt-install.md fastapi step 8) and add the seeded helpers to its exclude."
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
  ' "$pc" scripts/check-comments.py scripts/assertless_tests_py.py scripts/py-env.py || stop "cannot edit $pc"
fi
exit 0
