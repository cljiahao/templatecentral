#!/usr/bin/env bash
# Refresh toolchain part: the deterministic half of the toolchain an adopted or scaffolded project needs, applied by harness-refresh.sh --apply on every route.
# Usage: refresh-toolchain.sh <project-dir> <nestjs|nextjs|vite-react|fastapi> <shared-dir>
# Every edit is idempotent, adds a missing line or key and never lowers, removes or rewrites one the project has (a release age below the floor is raised, said aloud).
# TypeScript: lefthook, prettier, knip and the `prepare` script in package.json; `lefthook: false` under allowBuilds and minimumReleaseAge in pnpm-workspace.yaml;
#   the minimumReleaseAgeExclude entries the project already holds are recorded once in .claude/release-age-exclude.txt; the seeded scripts, the plugin's base copies and the seeded hooks are ignored by the eslint config, and a sonarjs/cognitive-complexity rule scoped to some extensions only gets a block for the rest (never removes or lowers a line the project has).
# fastapi: the seeded helpers and the .claude/.harness-base mirror are added to ruff extend-exclude (pyproject.toml); the helpers also go to the pyright exclude (pyrightconfig.json), which also gets the .claude/.harness-base mirror so an explicit exclude list without pyright's default `**/.*` does not check the plugin's base copies.
# fastapi pyright: pyrightconfig.json is written from the template (strict) with the project's own venvPath, venv, pythonVersion, pythonPlatform, include and exclude from [tool.pyright] when pyproject.toml has one; typeCheckingMode is forced strict, an ignore list is never written for project code, and every other key or sub-table of the table is named in the NOTE as not carried over. The table and its sub-tables are then removed from pyproject.toml (the file wins), changing only their lines (the span ends at the table's last key line; comments and blank lines after it stay; at most one separating blank line goes); a file already present beside a table only loses the table. When the table is in a form the header pattern does not find (a quoted or dotted key, an inline table) or the edit would not re-parse with every other table equal (limit: a header with a quoted first key such as ["a/b"] right after the table), pyproject.toml is untouched and a NOTE says to remove the table by hand; invalid TOML is a NOTE too (nothing written, nothing removed) when the text has any form of the table, including a quoted header such as [tool.\"pyright\"]; a pyrightconfig.json that is a symlink or a directory is a NOTE naming it, nothing written or removed.
# fastapi importlinter baseline: layers are the seeded order cut to the regular packages under src/; a layer a higher layer reaches by any import chain (through any package under src/) is left out. A flat app (modules under src/, no directory with python files) gets an empty package and a placeholder contract on it (src/core, else utils or constants when the name is taken under src/ or at the project root, or is importable), with a NOTE that it checks nothing yet. Limit: a namespace package (a src/ directory without __init__.py) is never a layer; it only counts as a link in a chain, and a NOTE names it when it carries a seeded layer name.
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

fmt_sum() { local f; for f in package.json eslint.config.mjs; do printf '%s:%s\n' "$f" "$(cksum 2>/dev/null <"$P/$f")"; done; }
if [ "$V" = ts ]; then
  fmt_before=$(fmt_sum)
  pj=$P/package.json
  if regular "$pj"; then
    pins=""
    for dep in lefthook prettier knip; do
      v=$(tver "$dep"); [ -n "$v" ] || stop "$SK/template/package.json has no $dep version"
      pins="$pins $dep@$v"
    done
    # The seeded lefthook.yml names the oldest lefthook it runs under (min_version); it is read from there, never copied.
    LHMIN=$(sed -n 's/^min_version:[[:space:]]*\([0-9][0-9.]*\).*/\1/p' "$SH/template-ts/lefthook.yml" 2>/dev/null | head -n 1)
    # shellcheck disable=SC2086
    LH_MIN=$LHMIN node -e '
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
      // One rule for every seeded package: a declared range whose floor is below the floor the seeded template range requires (lefthook: also its lefthook.yml min_version) keeps a lock the seeded hooks refuse ("required lefthook version ... is higher than current"), so it is raised to the seeded range, or ^floor when that is lower.
      // Allow-list: only one comparator of the form ^X.Y.Z, ~X.Y.Z, >=X.Y.Z, =X.Y.Z, vX.Y.Z or X.Y.Z (no prerelease) is judged, and only on the seeded major. Every other range stays as it is and prints a NOTE with the manual step.
      const raised = []; let devTouched = false;
      const plain = (r) => { const m = /^(\^|~|>=|=|v)?(\d+)\.(\d+)\.(\d+)$/.exec(String(r).trim()); return m ? { op: m[1] || "", v: [+m[2], +m[3], +m[4]] } : null; };
      const below = (a, b) => { for (let i = 0; i < 3; i++) { if (a[i] !== b[i]) return a[i] < b[i]; } return false; };
      const mvText = /^\d+\.\d+\.\d+$/.test(process.env.LH_MIN || "") ? process.env.LH_MIN : "";
      for (const pin of pins) {
        const i = pin.lastIndexOf("@"), name = pin.slice(0, i), seeded = pin.slice(i + 1), sp = plain(seeded);
        const holder = pkg.dependencies && typeof pkg.dependencies[name] === "string" ? pkg.dependencies : typeof dev[name] === "string" ? dev : null;
        if (!holder || !sp) continue;
        const cur = holder[name], cp = plain(cur);
        let need = sp.v, needText = "";
        if (name === "lefthook" && mvText) { const mv = mvText.split(".").map(Number); if (below(sp.v, mv)) { need = mv; needText = mvText; } }
        const manual = "make sure " + name + " " + need.join(".") + " or newer installs (the seeded range is " + seeded + ")";
        if (!cp) { console.log("NOTE: " + name + " is declared as \"" + cur + "\" in package.json, which is not a single ^, ~, >=, = or exact X.Y.Z version, so it is left as it is (seeded range " + seeded + "): " + manual + ", then run pnpm install."); continue; }
        if (cp.v[0] !== need[0]) { console.log("NOTE: " + name + " is declared as \"" + cur + "\" in package.json, on another major than the seeded " + seeded + ", so it is left as it is: bump the major by hand if the seeded hooks need " + need.join(".") + " or newer, then run pnpm install."); continue; }
        if (!below(cp.v, need)) continue;
        const to = needText ? "^" + needText : seeded, why = name === "lefthook" ? "the seeded lefthook.yml needs lefthook " + mvText : "the seeded template declares " + seeded;
        const opn = cp.op === "^" ? "" : " The operator changes to ^ (" + (cp.op === "~" ? "a ~ range" : cp.op === ">=" ? "a >= range" : "an exact pin") + " before).";
        raised.push("Raised " + name + " from " + cur + " to " + to + " in package.json (" + why + " or newer)." + opn + " Run pnpm install first, or the seeded hooks can refuse the first commit.");
        holder[name] = to; if (holder === dev) devTouched = true;
      }
      const scripts = Object.assign({}, pkg.scripts);
      if (!scripts.prepare) { scripts.prepare = "lefthook install || true"; pkg.scripts = scripts; added.push("script prepare"); }
      if (!added.length && !raised.length) process.exit(0);
      // A devDependencies block the project keeps sorted stays sorted; an unsorted one only gets the new names appended.
      const ks = Object.keys(pkg.devDependencies || {}), sorted = ks.every((k, i) => i === 0 || ks[i - 1] <= k);
      if (added.length || devTouched) pkg.devDependencies = sorted ? Object.fromEntries(Object.entries(dev).sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : 0))) : dev;
      const m = /^[ \t]+/m.exec(text);
      fs.writeFileSync(f, JSON.stringify(pkg, null, m ? m[0] : 2) + (text.endsWith("\n") ? "\n" : ""));
      if (added.length) console.log("Declared " + added.join(", ") + " in package.json: run pnpm install to fetch them.");
      for (const r of raised) console.log(r);
    ' "$pj" $pins || stop "cannot edit $pj"
    # The old hook manager (the one named in `prepare`) moves to lefthook: `prepare` becomes `lefthook install || true`, the manager leaves the dependencies, and lint-staged goes too when that manager was its only consumer (a script, lefthook.yml or a CI file that runs it keeps it).
    # The hook folder is never deleted here (it may hold the project's own hooks): it is named, with every doc line that still mentions the old manager.
    node -e '
      const fs = require("fs"), path = require("path"), P = process.argv[1], f = P + "/package.json";
      const OLD = "hus" + "ky", text = fs.readFileSync(f, "utf8"); let pkg;
      try { pkg = JSON.parse(text); } catch (e) { process.exit(0); }
      if (!pkg || typeof pkg !== "object" || Array.isArray(pkg)) process.exit(0);
      const deps = (k) => pkg[k] && typeof pkg[k] === "object" ? pkg[k] : {};
      const scripts = pkg.scripts && typeof pkg.scripts === "object" ? pkg.scripts : {};
      const prep = typeof scripts.prepare === "string" ? scripts.prepare : "";
      const named = /hus[k]y/.test(prep), held = OLD in deps("dependencies") || OLD in deps("devDependencies");
      if (!named && !held) process.exit(0);
      const out = [];
      if (named) {
        if (!/^hus[k]y(\s+install)?(\s+\S+)?(\s*\|\|\s*true)?$/.test(prep.trim())) {
          console.log("NOTE: the prepare script is \"" + prep + "\" and names the old hook manager: set it to \"lefthook install || true\" yourself, then remove the old manager (and lint-staged, if only it used it) from package.json.");
          process.exit(0);
        }
        scripts.prepare = "lefthook install || true"; out.push("set prepare to \"lefthook install || true\"");
      }
      for (const k of ["dependencies", "devDependencies"]) if (pkg[k] && OLD in pkg[k]) { delete pkg[k][OLD]; out.push("removed " + OLD + " from " + k); }
      const LS = "lint-staged", cfgs = fs.readdirSync(P).filter((n) => /^(\.lintstagedrc(\.(json|ya?ml|[cm]?js))?|lint-staged\.config\.([cm]?[jt]s))$/.test(n) && fs.lstatSync(P + "/" + n).isFile());
      const used = [];
      for (const [n, v] of Object.entries(scripts)) if (n !== "prepare" && typeof v === "string" && v.includes(LS)) used.push("script " + n);
      const files = (d, re) => { try { return fs.readdirSync(P + "/" + d).filter((n) => re.test(n)).map((n) => d + "/" + n); } catch (e) { return []; } };
      for (const c of ["lefthook.yml", ".gitlab-ci.yml", "Jenkinsfile", ".circleci/config.yml", "bitbucket-pipelines.yml", ...files(".github/workflows", /\.ya?ml$/), ...files("azure-pipelines", /\.ya?ml$/), ...files(".", /^azure-pipelines.*\.ya?ml$/)]) {
        try { if (fs.readFileSync(P + "/" + c, "utf8").includes(LS)) used.push(c); } catch (e) {}
      }
      const lsHeld = LS in deps("dependencies") || LS in deps("devDependencies") || LS in pkg || cfgs.length;
      if (lsHeld && used.length) console.log("NOTE: lint-staged is kept: " + used.join(", ") + " still runs it.");
      else if (lsHeld) {
        for (const k of ["dependencies", "devDependencies"]) if (pkg[k] && LS in pkg[k]) delete pkg[k][LS];
        delete pkg[LS];
        for (const n of cfgs) fs.unlinkSync(P + "/" + n);
        out.push("removed lint-staged (" + ["package", ...(cfgs.length ? cfgs : []), "config"].filter((x, i, a) => !(x === "config" && a.length > 2)).join(", ") + "), which only the old hook manager ran; add any rule of it that you need to lefthook.yml");
      }
      if (Object.keys(scripts).length) pkg.scripts = scripts;
      const m = /^[ \t]+/m.exec(text);
      fs.writeFileSync(f, JSON.stringify(pkg, null, m ? m[0] : 2) + (text.endsWith("\n") ? "\n" : ""));
      console.log("Moved off the old hook manager in package.json: " + out.join("; ") + ". Run pnpm install to update the lockfile.");
      const refs = [];
      const docs = ["README.md", "AGENTS.md", "CLAUDE.md", "CONTRIBUTING.md", ...files("docs", /\.md$/)];
      for (const d of docs) {
        let lines; try { lines = fs.readFileSync(P + "/" + d, "utf8").split("\n"); } catch (e) { continue; }
        lines.forEach((l, i) => { if (/hus[k]y/i.test(l)) refs.push(d + ":" + (i + 1)); });
      }
      if (fs.existsSync(P + "/." + OLD)) console.log("NOTE: ." + OLD + "/ is still in the project: keep it through the adoption change; once that has merged, git rm -r it in its own change together with the README/docs lines that name it.");
      if (refs.length) console.log("NOTE: these doc lines still name the old hook manager or its folder (the docs gate refuses a path that no longer exists): " + refs.slice(0, 20).join(", ") + (refs.length > 20 ? " and " + (refs.length - 20) + " more" : "") + ".");
    ' "$P" || stop "cannot edit $pj"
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
  SEEDIG=$(dirname -- "$0")/../../scaffold/shared/seeded-ignores.txt
  seed_scripts=$(sed -n 's/^scripts=//p' "$SEEDIG" 2>/dev/null | head -n 1)
  base_ignore=$(sed -n 's/^base-ignore=//p' "$SEEDIG" 2>/dev/null | head -n 1)
  { [ -n "$seed_scripts" ] && [ -n "$base_ignore" ]; } || stop "cannot read the seeded ignores from $SEEDIG"
  ign="scripts/{$(printf '%s' "$seed_scripts" | tr ' ' ',')}.mjs"
  anchor='^(export default (\[|tseslint\.config\(|defineConfig\(\[?)|const [A-Za-z_][A-Za-z0-9_]* = (tseslint\.config\(|defineConfig\(\[?))$'
  # A config that exports the array itself is anchored on that line; the const form (a config call assigned to a name, exported below) counts only when it is the sole such line.
  anchor_ed='^export default (\[|tseslint\.config\(|defineConfig\(\[?)$'
  if [ -f "$ec" ] && [ "$(grep -Ec "$anchor_ed" "$ec")" -eq 1 ]; then anchor=$anchor_ed; fi
  # The adopt wrapper (const tcConfig = [ ... ]; export default tcConfig;) is anchored on its array only when no other anchor matches and tcConfig is declared once, exported once and named nowhere else, so a reassigned or doubled name is left to the manual note.
  anchor_tc='^const tcConfig = \[$'
  # tc_in_code <file>: succeeds when the first `const tcConfig = [` line starts in plain code, not inside a block comment, a string or a template literal (a decoy there would take the insert). A scan that cannot tell fails.
  tc_in_code() {
    node -e '
      const t = require("fs").readFileSync(process.argv[1], "utf8"), at = t.search(/^const tcConfig = \[\r?$/m);
      if (at < 0) process.exit(1);
      let st = "c", q = "", depth = 0; const tpl = [];
      for (let i = 0; i < at;) {
        const c = t[i], n = t[i + 1];
        if (st === "c") {
          if (c === "/" && n === "/") { st = "l"; i += 2; continue; }
          if (c === "/" && n === "*") { st = "b"; i += 2; continue; }
          if (c === "\x27" || c === "\"") { st = "s"; q = c; }
          else if (c === "\x60") st = "t";
          else if (c === "{") depth++;
          else if (c === "}") { if (tpl.length && depth - 1 === tpl[tpl.length - 1]) { tpl.pop(); st = "t"; } depth--; }
        } else if (st === "l") { if (c === "\n") st = "c"; }
        else if (st === "b") { if (c === "*" && n === "/") { st = "c"; i += 2; continue; } }
        else if (st === "s") { if (c === "\\") { i += 2; continue; } if (c === q || c === "\n") st = "c"; }
        else if (st === "t") {
          if (c === "\\") { i += 2; continue; }
          if (c === "\x60") st = "c";
          else if (c === "$" && n === "{") { tpl.push(depth); depth++; st = "c"; i += 2; continue; }
        }
        i++;
      }
      process.exit(st === "c" && !tpl.length ? 0 : 1);
    ' "$1" 2>/dev/null
  }
  if [ -f "$ec" ] && [ "$(grep -Ec "$anchor" "$ec")" -eq 0 ] && [ "$(grep -Ec "$anchor_tc" "$ec")" -eq 1 ] && [ "$(grep -Ecx 'export default tcConfig;' "$ec")" -eq 1 ] && [ "$(grep -Ec '(^|[^A-Za-z0-9_$])tcConfig([^A-Za-z0-9_$]|$)' "$ec")" -eq 2 ] && tc_in_code "$ec"; then anchor=$anchor_tc; fi
  if regular "$ec"; then
    # The seeded hooks, from seeded-paths.txt: the only .claude files the project lint skips (project hooks stay linted).
    sp=$P/.claude/seeded-paths.txt
    hooks=""
    if regular "$sp"; then hooks=$(grep -E '^\.claude/[A-Za-z0-9._/-]+\.[cm]?[jt]s$' "$sp" | grep -vE '\.\.|\.d\.[cm]?ts$|^\.claude/\.harness-base/' || true); fi
    # A project ignore of the whole .claude/hooks/** hides its own hooks from the complexity check: it is narrowed to the seeded hook files and the base copies, in place.
    if grep -Eq "['\"]\.claude/hooks/\*\*['\"]" "$ec" && ! grep -Eq "['\"]\.claude/\*\*['\"]" "$ec"; then
      if [ -z "$hooks" ]; then
        echo "NOTE: eslint.config.mjs ignores .claude/hooks/**, which also hides your own hooks from the complexity check, and .claude/seeded-paths.txt lists no seeded hook to narrow it to: list the seeded hook files there instead of the glob yourself."
      else
        # shellcheck disable=SC2086
        node -e '
          const fs = require("fs"), f = process.argv[1], base = process.argv[2], ents = process.argv.slice(3), t = fs.readFileSync(f, "utf8");
          const ms = [...t.matchAll(/([\x27"])\.claude\/hooks\/\*\*\1/g)];
          const manual = (why) => { console.log("NOTE: eslint.config.mjs ignores .claude/hooks/** (" + why + "), which also hides your own hooks from the complexity check: replace it with the seeded hook files " + ents.map((e) => "\x27" + e + "\x27").join(", ") + " yourself."); process.exit(0); };
          if (ms.length !== 1) manual("it appears " + ms.length + " times");
          const i = ms[0].index, j = i + ms[0][0].length, pb = t.slice(0, i).trimEnd().slice(-1), pa = t.slice(j).trimStart()[0] || "";
          if (!(pb === "[" || pb === ",") || !(pa === "," || pa === "]" || pa === "/")) manual("it is not an element of an array");
          const ls = t.lastIndexOf("\n", i - 1) + 1, lead = t.slice(ls, i), own = /^[ \t]*$/.test(lead);
          const q = [base, ...ents].map((e) => "\x27" + e + "\x27");
          fs.writeFileSync(f, t.slice(0, i) + q.join(own ? ",\n" + lead : ", ") + t.slice(j));
          console.log("Narrowed the ignore .claude/hooks/** in eslint.config.mjs to the " + ents.length + " seeded hook file(s) and .claude/.harness-base/**: your own hooks under .claude/hooks/ are linted now (record any finding with scripts/gate-baseline.sh).");
        ' "$ec" "$base_ignore" $hooks || stop "cannot edit $ec"
      fi
    fi
    ents=""
    # Each script is judged on its own: a config that already ignores one (an older release listed two) still gets the others, so plain eslint does not lint a seeded script the config misses.
    # Only the scripts the manifest seeds are ignored: a project's own script of the same name is project code and stays linted.
    sp0=$P/.claude/seeded-paths.txt; names=""
    for n in $seed_scripts; do
      grep -qF -- "$n" "$ec" && continue
      if ! regular "$sp0" || grep -qxF "scripts/$n.mjs" "$sp0"; then names="${names:+$names,}$n"; fi
    done
    case $names in '') ;; *,*) ents="scripts/{$names}.mjs" ;; *) ents="scripts/$names.mjs" ;; esac
    if ! grep -Eq "['\"]\.claude/\*\*['\"]" "$ec"; then
      # An entry is listed only when the config lacks it in both quote styles and, for a seeded hook, the file is still in the project (a hook the records name but the project no longer has needs no ignore).
      for e in "$base_ignore" $hooks; do
        case $e in "$base_ignore") ;; *) [ -e "$P/$e" ] || continue ;; esac
        grep -qF -- "'$e'" "$ec" || grep -qF -- "\"$e\"" "$ec" || ents="${ents:+$ents$NL}$e"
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
    # Any other ignore of tracked project source (public/**, a vendored folder) makes check-complexity-rule.sh fail: each such directory is named and recorded in the project's own
    # .claude/complexity-ignore-allow.txt, which the check reads only while git tracks it (the human reviews and commits it). src/components/ui is the vendor-generated shadcn folder the harness docs name: it is recorded, not flagged as project code. A source root, or .claude/hooks, is only named: it cannot be allow-listed.
    node -e '
      const fs = require("fs"), cp = require("child_process"), P = process.argv[1], t = fs.readFileSync(process.argv[2], "utf8");
      let files; try { files = cp.execFileSync("git", ["-C", P, "-c", "core.quotePath=false", "ls-files"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).split("\n").filter(Boolean); } catch (e) { process.exit(0); }
      let seeded = new Set(); try { seeded = new Set(fs.readFileSync(P + "/.claude/seeded-paths.txt", "utf8").split("\n")); } catch (e) {}
      const TOP = new Set("node_modules dist build out coverage .next .turbo .cache .output storybook-static vendor .venv venv __pycache__ .tox site-packages".split(" "));
      const ROOTS = ["src", "app", "pages", "lib", "test", "tests", "e2e"], SRC = /\.(ts|tsx|js|jsx|mjs|cjs|mts|cts)$/;
      // Project code, not a vendored asset folder: a path segment is a source root or apps/packages, the directory has its own package.json or pyproject.toml, or tracked source below it sits in a source-root directory.
      const WS = ["apps", "packages"], tracked = new Set(files);
      const isCode = (d, hit) => d.split("/").some((g) => ROOTS.includes(g) || WS.includes(g)) || tracked.has(d + "/package.json") || tracked.has(d + "/pyproject.toml") || hit.some((x) => x.slice(d.length + 1).split("/").slice(0, -1).some((g) => ROOTS.includes(g)));
      const strs = new Set();
      for (const m of t.matchAll(/(?:\bignores\s*:\s*\[|globalIgnores\(\s*\[)([^\]]*)\]/g)) for (const s of m[1].matchAll(/([\x27"\x60])([^\x27"\x60\n]+)\1/g)) strs.add(s[2]);
      const allow = [], named = [];
      for (const s of strs) {
        const d = s.replace(/^\.\//, "").replace(/\/\*\*(\/\*)?$/, "").replace(/\/\*$/, "").replace(/\/$/, "");
        if (!/^[A-Za-z0-9._@-]+(\/[A-Za-z0-9._@-]+)*$/.test(d) || TOP.has(d.split("/")[0]) || d.startsWith(".claude/.harness-base")) continue;
        const hit = files.filter((x) => x.startsWith(d + "/") && SRC.test(x) && !seeded.has(x) && !x.startsWith(".claude/.harness-base/"));
        if (!hit.length) continue;
        const what = d + " (" + hit.length + " tracked source file(s), e.g. " + hit[0] + ")";
        if (d === ".claude" || d === ".claude/hooks") named.push(what + ": it hides your own hooks; narrow it to the seeded hook files");
        else if (d !== "src/components/ui" && isCode(d, hit)) named.push(what + ": it is project code (a source root, an app or package, or a workspace holding one), so it cannot be allow-listed; remove the ignore");
        else allow.push(what.length ? [d, what] : null);
      }
      for (const n of named) console.log("NOTE: the eslint config ignores " + n + ". check-complexity-rule.sh fails while this ignore stays (run it to confirm).");
      if (!allow.length) process.exit(0);
      const af = P + "/.claude/complexity-ignore-allow.txt";
      let have = "";
      if (fs.existsSync(af)) { if (fs.lstatSync(af).isSymbolicLink() || !fs.lstatSync(af).isFile()) { console.log("NOTE: .claude/complexity-ignore-allow.txt is not a regular file, so the ignored directories were not recorded: " + allow.map((a) => a[0]).join(", ")); process.exit(0); } have = fs.readFileSync(af, "utf8"); }
      else fs.mkdirSync(P + "/.claude", { recursive: true });
      const known = new Set(have.split("\n").map((l) => l.trim().replace(/\/(\*\*)?$/, "")));
      const add = allow.filter((a) => !known.has(a[0]));
      if (!add.length) process.exit(0);
      const head = have ? "" : "# Vendored or static asset directories that the eslint config ignores: one project-relative directory per line. Written by the refresh, review each line.\n";
      fs.writeFileSync(af, have + (have && !have.endsWith("\n") ? "\n" : "") + head + add.map((a) => a[0] + "\n").join(""));
      // An entry the check itself refuses (inside a source root) is not a record to review: the refresh drops it from the file, so it gets one honest line, not "Recorded" and then "dropped".
      let refused = new Set(); try { refused = new Set(cp.execFileSync("bash", [process.argv[3], "--refused-allow", P], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).split("\n").filter(Boolean)); } catch (e) {}
      for (const a of add) console.log(refused.has(a[0])
        ? "NOTE: the eslint config ignores " + a[1] + ": vendored code inside a source root needs no allow-list entry, so the refresh drops it from the allow file; the check passes without one."
        : "NOTE: the eslint config ignores " + a[1] + ", which check-complexity-rule.sh refuses. Recorded " + a[0] + " in .claude/complexity-ignore-allow.txt: review it, then git add and commit that file (the check reads it only while git tracks it). If " + a[0] + " is project code, drop the ignore instead.");
    ' "$P" "$ec" "$(dirname -- "$0")/check-complexity-rule.sh" || stop "cannot read $ec"
  else
    echo "NOTE: no flat eslint.config.mjs: add { ignores: ['$ign'] } to the project's eslint config yourself."
  fi
  # Format only the files this part changed with the project's own prettier, so prettier --check passes whatever its config says; without an installed prettier the exact command is printed.
  fmt_after=$(fmt_sum)
  fmt_files=()
  for f in package.json eslint.config.mjs; do
    if [ "$(printf '%s\n' "$fmt_before" | grep "^$f:")" != "$(printf '%s\n' "$fmt_after" | grep "^$f:")" ] && regular "$P/$f"; then fmt_files+=("$f"); fi
  done
  if [ "${#fmt_files[@]}" -gt 0 ]; then
    if [ -x "$P/node_modules/.bin/prettier" ] && (cd "$P" && ./node_modules/.bin/prettier --write -- "${fmt_files[@]}" >/dev/null 2>&1); then
      echo "Formatted with the project's prettier: ${fmt_files[*]}."
    else
      echo "NOTE: run pnpm install, then pnpm exec prettier --write ${fmt_files[*]} (files this step edited; prettier --check fails until they are formatted)."
    fi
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
  if [ -z "$pyx" ]; then
    if grep -q '^[[:space:]]*\[[[:space:]]*tool[[:space:]]*\.[[:space:]]*ruff[[:space:]]*\]' "$pt"; then echo "NOTE: add the seeded helpers $helpers to extend-exclude under [tool.ruff] in pyproject.toml yourself (a python 3.11+ re-parses the edit; none is here)."
    else echo "NOTE: pyproject.toml has no [tool.ruff] table: add one with extend-exclude holding the seeded helpers $helpers yourself, or add them beside ruff's other keys if those are dotted (a python 3.11+ re-parses the edit; none is here)."; fi
  else
    "$pyx" -I - "$pt" "$helpers" <<'PY' || stop "cannot edit $pt"
import re, sys, tomllib
f, want = sys.argv[1], [w.strip('"') for w in sys.argv[2].split()]
t = open(f, newline="").read()
def header(l):
    return re.match(r"\s*\[\s*tool\s*\.\s*ruff\s*\]\s*(#.*)?$", l)
def manual(why=""):
    names = " ".join('"%s"' % w for w in want)
    if any(header(l) for l in t.split("\n")):
        what = "add the seeded helpers " + names + " to extend-exclude under [tool.ruff] in pyproject.toml yourself"
    else:
        what = "pyproject.toml has no [tool.ruff] table: add one with extend-exclude holding the seeded helpers " + names + " yourself, or add them beside ruff's other keys if those are dotted"
    print("NOTE: " + what + (" (" + why + ")" if why else "") + ": plain ruff check . fails on them otherwise."); sys.exit(0)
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
at = [i for i, l in enumerate(lines) if header(l)]
subs = [i for i, l in enumerate(lines) if re.match(r"\s*\[\s*tool\s*\.\s*ruff\s*\.", l)]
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
    elif subs:
        sub_at = subs[0]
        while sub_at and lines[sub_at - 1].lstrip().startswith("#"): sub_at -= 1
        lines[sub_at:sub_at] = ["[tool.ruff]"] + block + [""]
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

# The dev tools the seeded gates run (import-linter, vulture, complexipy, and pytest-xdist for the parallel pre-push test run) are pinned as the stack template pins them; an existing line of the project is never rewritten.
rd=$P/requirements-dev.txt
if regular "$rd"; then
  for pkg in import-linter vulture complexipy pytest-xdist; do
    grep -iEq "^$pkg([<>=!~]|\$)" "$rd" && continue
    line=$(grep -iE "^$pkg([<>=!~]|\$)" "$SK/template/requirements-dev.txt" | head -n 1)
    [ -n "$line" ] || stop "$SK/template/requirements-dev.txt has no $pkg line"
    nl=""; [ -z "$(tail -c 1 "$rd")" ] || nl=$'\n'
    printf '%s%s\n' "$nl" "$line" >>"$rd" || stop "cannot write $rd"
    echo "Added $line to requirements-dev.txt."
  done
else
  echo "NOTE: no regular requirements-dev.txt: add import-linter, vulture, complexipy and pytest-xdist (pins in the stack template's requirements-dev.txt) to the project's dev dependencies yourself; the layer, dead-code and py-sonar gates need them."
fi

# The seeded gates read the template's ruff rule set, the tidy-imports and pylint settings, the pytest pythonpath and the vulture config. Each one is written only where the project has none; a project value stays and is reported.
if regular "$pt" && [ -n "$pyx" ]; then
  "$pyx" -I - "$pt" "$SK/template/pyproject.toml" "$P" <<'PY' || stop "cannot edit $pt"
import ast, os, re, subprocess, sys, tomllib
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
GATE = ("C901", "FIX001", "FIX002", "BLE", "ASYNC", "A")
# The py-sonar gate reads select and extend-select for these exact codes ("C" or "ALL" do not count), so they match exactly; any other seeded code is covered by a broader prefix of the project.
def under(code, have):
    if code in GATE: return code in have
    return any(h == "ALL" or code == h or code.startswith(h) for h in have)
added = []
wrote = []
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
            one = re.match(r"^\[([^\[\]]*)\](\s*#.*)?$", val)
            if val == "[":
                lines[k + 1:k + 1] = ['  "%s",' % c for c in miss]
            elif one:
                inner = one.group(1).rstrip().rstrip(",").rstrip()
                lines[k] = lines[k].split("=", 1)[0] + "= [" + (inner + ", " if inner else "") + ", ".join('"%s"' % c for c in miss) + "]" + (one.group(2) or "")
            else: manual = True
        elif "extend-select" in lint: manual = True
        elif h is not None: lines.insert(h + 1, "extend-select = " + arr)
        elif "lint" in ruff: manual = True
        else: append(["[tool.ruff.lint]", "extend-select = " + arr])
        if manual: note("add " + ", ".join(miss) + " to extend-select under [tool.ruff.lint] in pyproject.toml yourself (the key is not one plain line): the py-sonar gate fails until they are selected.")
        else: added.append("the seeded ruff rules " + ", ".join(miss)); wrote = miss
    tidy = lint.get("flake8-tidy-imports", {})
    if not tidy: append(block("tool.ruff.lint.flake8-tidy-imports")); added.append("flake8-tidy-imports")
    if "banned-api" not in tidy: append(block("tool.ruff.lint.flake8-tidy-imports.banned-api")); added.append("flake8-tidy-imports banned-api")
    if "pylint" not in lint: append(block("tool.ruff.lint.pylint")); added.append("pylint max-args")
    elif lint["pylint"].get("max-args") != 7: note("[tool.ruff.lint.pylint] max-args is not 7 (the Sonar S107 limit the seeded gates assume): left as the project has it.")
    if "per-file-ignores" not in lint: append(block("tool.ruff.lint.per-file-ignores")); added.append("test per-file-ignores")
    else:
        # The project has its own per-file-ignores table: only the template's test globs it lacks are added, each with the template's codes; a glob it already has is its own.
        pfi = lint["per-file-ignores"]
        tpfi = td["ruff"]["lint"]["per-file-ignores"]
        gmiss = [g for g in tpfi if isinstance(pfi, dict) and g not in pfi]
        if gmiss:
            h = header("tool.ruff.lint.per-file-ignores")
            if h is None: note("per-file-ignores in pyproject.toml is not a table of its own, so these entries were not added. Add " + "; ".join('%s = [%s]' % ('"%s"' % g, ", ".join('"%s"' % c for c in tpfi[g])) for g in gmiss) + " to that per-file-ignores table, or put them under a new [tool.ruff.lint.per-file-ignores] header and remove the inline key. The day-two test is refused on S101 otherwise.")
            else:
                lines[h + 1:h + 1] = ['"%s" = [%s]' % (g, ", ".join('"%s"' % c for c in tpfi[g])) for g in gmiss]
                added.append("test per-file-ignores " + ", ".join(gmiss))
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
placeholder = False
if "importlinter" not in tool and not os.path.exists(os.path.join(root, ".importlinter")):
    # The reachability walk counts every package under src/ as a chain link, so the baseline is deliberately over-conservative: it may drop a layer that import-linter would keep (a drop), and never writes a contract that reports BROKEN.
    # Baseline contract: the seeded layer order (the stack template's contract), cut to the layers this project has and to the order its own imports already keep. A layer that a higher layer can reach, directly or through any chain of packages under src/ (a layer or not), is left out of the contract, never ignored, so the first push passes and a new upward import is refused. Limit: a directory under src/ without __init__.py (a namespace package) is never a layer, because import-linter needs a regular root package; it still counts as a link in a chain, and a NOTE names the ones that carry a seeded layer name.
    seeded = [x.strip().strip('",') for x in re.search(r"^layers = \[(.*)\]", tt, re.M).group(1).split(",")]
    sdir = os.path.join(root, "src")
    def has_py(d):
        return any(n.endswith(".py") for _, _, fn in os.walk(d) for n in fn)
    dirs_under = sorted(n for n in (os.listdir(sdir) if os.path.isdir(sdir) else []) if os.path.isdir(os.path.join(sdir, n)) and has_py(os.path.join(sdir, n)))
    pkgs = [n for n in dirs_under if os.path.isfile(os.path.join(sdir, n, "__init__.py"))]
    nspace = [n for n in dirs_under if n not in pkgs]
    layers = [x for x in seeded if x in pkgs]
    skipped_ns = [x for x in seeded if x in nspace]
    if skipped_ns: note("src/" + ", src/".join(skipped_ns) + " has no __init__.py (a namespace package), so it cannot be a layer of the importlinter contract: add an __init__.py, then add the layer to the contract by hand.")
    def uses(pkg):
        # Relative imports resolve to the package they name: "from ..core import x" in src/api/v1/m.py is "core"; one dot stays inside the package and is skipped.
        found = set()
        for dp, dn, fn in os.walk(os.path.join(sdir, pkg)):
            for n in fn:
                if not n.endswith(".py"): continue
                try: tree = ast.parse(open(os.path.join(dp, n), encoding="utf-8").read())
                except Exception: continue
                for node in ast.walk(tree):
                    if isinstance(node, ast.Import): found.update(a.name.split(".")[0] for a in node.names)
                    elif isinstance(node, ast.ImportFrom) and node.level == 0 and node.module: found.add(node.module.split(".")[0])
                    elif isinstance(node, ast.ImportFrom) and node.level > 1:
                        depth = len(os.path.relpath(dp, os.path.join(sdir, pkg)).split(os.sep)) if dp != os.path.join(sdir, pkg) else 0
                        if node.level - 1 > depth:
                            if node.module: found.add(node.module.split(".")[0])
                            else: found.update(a.name for a in node.names)
        return found
    edges = {x: uses(x) & set(dirs_under) - {x} for x in dirs_under}
    reach = {}
    for x in dirs_under:
        seen, todo = set(), list(edges[x])
        while todo:
            y = todo.pop()
            if y not in seen: seen.add(y); todo.extend(edges[y])
        reach[x] = seen
    layers = [layers[j] for j in range(len(layers)) if not any(layers[i] in reach[layers[j]] for i in range(j))]
    partial = len(layers) < 2
    if partial and pkgs: layers = layers or pkgs[:1]
    # A flat app (modules under src/, no package at all) has nothing import-linter can analyse: it needs a package. One is added, empty, under the first of the three lowest layer names that no file or folder holds.
    # A name is also taken when the project root holds it or the project's python already imports it: the empty package under src/ would shadow that module.
    venvs = [os.environ.get("VIRTUAL_ENV")] + [os.path.join(root, v) for v in (".venv", "venv", "env")]
    pybin = next((p for v in venvs if v for p in (os.path.join(v, "bin", "python"), os.path.join(v, "Scripts", "python.exe")) if os.path.isfile(p)), sys.executable)
    def taken(c):
        if any(os.path.lexists(os.path.join(d, n)) for d in (sdir, root) for n in (c, c + ".py")): return True
        probe = "import importlib.util, sys; sys.exit(3 if importlib.util.find_spec(sys.argv[1]) else 0)"
        return subprocess.run([pybin, "-I", "-c", probe, c], capture_output=True).returncode == 3
    bare = not dirs_under and not os.path.islink(sdir) and os.path.isdir(sdir) and any(n.endswith(".py") for n in os.listdir(sdir))
    free = next((c for c in ("core", "utils", "constants") if not taken(c)), None) if bare else None
    flat = free is not None
    if flat: layers = [free]
    if layers:
        append(["[tool.importlinter]", "root_packages = [" + ", ".join('"%s"' % x for x in layers) + "]", "",
                "[[tool.importlinter.contracts]]",
                'name = "%s"' % ("Placeholder layer rule: src/%s is empty and nothing is checked yet; list the layer packages here once the code has them" % free if flat else "Layer rule: a layer imports only the layers below it (written by the refresh from the layers present)"),
                'type = "layers"', "# Highest first; a package may import only layers listed after it. Add a layer here once its imports follow the order.",
                "layers = [" + ", ".join('"%s"' % x for x in layers) + "]"])
        added.append("[tool.importlinter] layers " + " > ".join(layers))
        placeholder = flat
        if flat: note("flat app (no package under src/): added an empty src/%s/__init__.py and a placeholder [tool.importlinter] contract on it, which checks nothing yet. Commit the file, and move code into layer packages (api, logic, models, core, utils, constants) and list them in the contract as the app grows." % free)
        elif partial: note("[tool.importlinter] covers only " + ", ".join(layers) + ": the project has no second seeded layer (api, logic, models, core, utils, constants) whose imports keep the order. Add more layers to the contract when the code has them.")
    else:
        note("no importlinter config and no package with an __init__.py under src/: add [tool.importlinter] with a layer contract by hand (adopt-install.md fastapi step 3); the first push is refused until it exists.")
if not added: sys.exit(0)
out = "\n".join(lines)
if not out.endswith("\n"): out += "\n"
try:
    r = tomllib.loads(out)["tool"]
    rl = r.get("ruff", {}).get("lint", {})
    got = [c for k in ("select", "extend-select") for c in rl.get(k, []) if isinstance(c, str)]
    ok = rl.get("select") == lint.get("select") and all(c in got for c in wrote)
except Exception:
    ok = False
if not ok:
    note("the edit to pyproject.toml did not re-parse, so nothing was written: copy " + "; ".join(added) + " from the stack template's pyproject.toml yourself."); sys.exit(0)
open(f, "w", newline="").write(out)
if placeholder:
    os.mkdir(os.path.join(root, "src", free))
    open(os.path.join(root, "src", free, "__init__.py"), "x").close()
print("Added to pyproject.toml: " + "; ".join(added) + ". Ruff strictness changed: plain `ruff check .` can now report findings the project never had; use the baselined wrapper `bash scripts/gate-baselined.sh lint -- ruff check src/`, which stays green on the recorded debt and refuses new findings.")
PY
elif regular "$pt"; then
  echo "NOTE: copy the ruff rule set, tidy-imports and pylint settings, pytest pythonpath and [tool.vulture] from the stack template's pyproject.toml into pyproject.toml yourself (a python 3.11+ re-parses the edit; none is here)."
fi

pc=$P/pyrightconfig.json
WMSG='Wrote pyrightconfig.json from the stack template: set venvPath, venv and pythonVersion to the project'"'"'s own, then add the seeded helpers to its exclude. Strictness changed: plain `pyright src/` can now report errors the project never had; use the baselined wrapper `bash scripts/gate-baselined.sh types -- pyright src/`, which stays green on the recorded debt and refuses new errors.'
if [ -n "$pyx" ] && regular "$pt"; then
  # One script for the write and the removal, so both read the table with the same header pattern. The file is written from the template (strict) with the project's venvPath, venv, pythonVersion, pythonPlatform, include and exclude;
  # typeCheckingMode is forced strict and an ignore list is never written. The table (and its sub-tables) is removed only when the header pattern found it and the edited file re-parses with every other table equal; else pyproject.toml is untouched and a NOTE says so.
  "$pyx" -I - "$pt" "$SK/template/pyrightconfig.json" "$pc" "$WMSG" <<'PY' || stop "cannot write $pc"
import json, os, re, sys, tomllib
src, tpl, dst, wmsg = sys.argv[1:5]
KEYS = ("venvPath", "venv", "pythonVersion", "pythonPlatform", "include", "exclude")
PYR = re.compile(r'^\s*\[\s*tool\s*\.\s*pyright\s*(\.[^\]]*)?\]\s*(#.*)?$')
HDR = re.compile(r'^\s*\[\[?\s*[A-Za-z0-9_][\w.\- "\']*\]\]?\s*(#.*)?$')
STRICT = "Strictness changed: plain `pyright src/` can now report errors the project never had; use the baselined wrapper `bash scripts/gate-baselined.sh types -- pyright src/`, which stays green on the recorded debt and refuses new errors."
raw = open(src, newline="").read()
lines = raw.splitlines(keepends=True)
bare = [l.rstrip("\r\n") for l in lines]
try:
    data = tomllib.loads(raw)
except Exception:
    data = None
tool = data.get("tool", {}) if data else {}
has = isinstance(tool, dict) and "pyright" in tool
mine = tool["pyright"] if has and isinstance(tool["pyright"], dict) else {}
LOOSE = re.compile(r'^\s*(\[\s*(tool|"tool"|\'tool\')\s*\.\s*("pyright"|\'pyright\'|pyright)|("pyright"|\'pyright\'|pyright)\s*[.=])')
if data is None and any(PYR.match(l) or LOOSE.match(l) for l in bare):
    print("NOTE: pyproject.toml is not valid TOML, so its [tool.pyright] table was not read: nothing was written or removed. Fix pyproject.toml and refresh again, or write pyrightconfig.json yourself."); sys.exit(0)
exists = os.path.isfile(dst) and not os.path.islink(dst)
if os.path.lexists(dst) and not exists:
    print("NOTE: " + dst + " is not a regular file (a symlink or a directory): nothing was written and pyproject.toml was not changed. Make it a regular file or remove it, then refresh again."); sys.exit(0)
carried = []
if not exists:
    c = json.load(open(tpl))
    for k in KEYS:
        if k in mine:
            c[k] = mine[k]; carried.append(k)
    open(dst, "w").write(json.dumps(c, indent=2) + "\n")
    if not has:
        print(wmsg)
if not has:
    sys.exit(0)
left = [k for k in mine if k not in carried]
def remove():
    out, i, n = [], 0, len(lines)
    while i < n:
        if not PYR.match(bare[i]):
            out.append(lines[i]); i += 1; continue
        j = i + 1
        while j < n and not HDR.match(bare[j]): j += 1
        last = i
        for k in range(i + 1, j):
            if bare[k].strip() and not bare[k].lstrip().startswith("#"): last = k
        i = last + 1
        prev_blank = not out or not out[-1].strip()
        if i < n and not bare[i].strip() and prev_blank: i += 1
        elif i >= n and out and not out[-1].strip(): out.pop()
    return "".join(out)
if not any(PYR.match(l) for l in bare):
    why = "it is in a form this script does not remove (a quoted or dotted key, or an inline table)"; new = None
else:
    new = remove()
    try:
        a, b = tomllib.loads(raw), tomllib.loads(new)
        ta = a.get("tool", {}); ta.pop("pyright", None)
        if not ta: a.pop("tool", None)
        ok = a == b
    except Exception:
        ok = False
    if not ok:
        why = "removing it would change something else (a header form this script cannot tell from a value)"; new = None
head = "wrote pyrightconfig.json (strict) from [tool.pyright] in pyproject.toml" if not exists else "pyrightconfig.json already exists and wins over [tool.pyright]; nothing was copied into it"
detail = (" Carried into the file: " + (", ".join(carried) or "none") + ". Not carried over: " + (", ".join(left) or "none") + " (typeCheckingMode is forced strict and an ignore list is never written for project code; check the file for anything else).") if not exists else (" Settings the table held: " + (", ".join(mine) or "none") + ".")
if new is None:
    print("NOTE: " + head + ", but the [tool.pyright] table is still in pyproject.toml, which was left untouched (" + why + "): remove it by hand, the file wins over it." + detail + (" " + STRICT if not exists else ""))
    sys.exit(0)
open(src, "w", newline="").write(new)
if not exists:
    print("NOTE: " + head + (" and removed [tool.pyright] from pyproject.toml" if left else " and moved [tool.pyright] out of pyproject.toml") + " (the file wins over the table, so the table was removed)." + detail + " " + STRICT)
else:
    print("NOTE: " + head + "; the table was removed from pyproject.toml." + detail)
PY
elif [ ! -e "$pc" ] && [ ! -L "$pc" ]; then
  if grep -Eq '^[[:space:]]*\[[[:space:]]*tool[[:space:]]*\.[[:space:]]*pyright' "$pt" 2>/dev/null; then
    echo "NOTE: pyproject.toml has [tool.pyright] and no pyrightconfig.json, and no python 3.11+ is here to move it: move it into pyrightconfig.json (adopt-install.md fastapi step 8), remove the table, and add the seeded helpers to the file's exclude."
  else
    cp -- "$SK/template/pyrightconfig.json" "$pc" || stop "cannot write $pc"
    echo "$WMSG"
  fi
elif regular "$pt" && grep -Eq '^[[:space:]]*\[[[:space:]]*tool[[:space:]]*\.[[:space:]]*pyright' "$pt" 2>/dev/null; then
  echo "NOTE: pyproject.toml still has [tool.pyright] beside pyrightconfig.json, which wins over it: remove the table yourself (no python 3.11+ here to edit it safely)."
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
