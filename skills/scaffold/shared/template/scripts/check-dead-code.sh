#!/usr/bin/env bash
# Dead-code gate: knip on every TypeScript app, vulture on every fastapi app, so an unused file, export, dependency or Python function fails before it merges.
# An app is found by its tracked files, in any folder: a package.json that names next, vite or @nestjs/core, or has a knip config; a requirements*.txt, requirements.in or pyproject.toml that names fastapi.
# A TypeScript app needs knip.json or knip.jsonc and knip in node_modules (pnpm exec knip). A fastapi app needs [tool.vulture] in pyproject.toml and vulture in .venv/bin or on the PATH.
# Findings print one per line as "path:line: message" so scripts/gate-baselined.sh deadcode can forgive the ones recorded at adoption. Allowed leftovers are config entries only: ignoreIssues, ignoreDependencies, ignoreUnresolved and entry in knip.jsonc, ignore_names, ignore_decorators and exclude in [tool.vulture], each with a comment saying why. The "check-dead-code: Fix (...)" lines after the findings are not findings: they never start with "path:line:", so the baseline reader skips them.
# A build that emits .js beside the .ts sources never changes the result: those gitignored build outputs are hidden from knip while it runs.
# Fails closed: an app with no config, a missing tool (one line, never a skip), a tool that crashed or printed nothing readable.
# Nothing checked (exit 0, own line): no TypeScript or fastapi app in the tracked files.
# Exit: 0 clean or nothing checked, 1 a finding or a missing rule, 2 it could not run (no git, unreadable input).
# Not caught: two runs at once in one checkout (one run can restore the build outputs the other hid; the result then fails closed on the .ts files knip reports, or is the plain run); a developer who edits files outside git and the hooks on their own machine and never opens a PR; git commit --no-verify locally (CI still runs the gate); a host with no CI; code reached only by a dynamic import or a name built at runtime (add an entry to the config with a reason); an ignore entry that is too wide.
# Usage: bash scripts/check-dead-code.sh
set -uo pipefail
export LC_ALL=C
export GIT_LITERAL_PATHSPECS=1

die() {
  printf 'check-dead-code: %s\n' "$1" >&2
  exit 2
}

. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-dead-code: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F count_in > /dev/null || { echo "check-dead-code: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

failed=0
checked=0
ts_found=0
py_found=0
# Prints a failure line and marks the run failed, so every broken app shows in one run.
fail() {
  printf 'check-dead-code: FAIL: %s\n' "$1" >&2
  failed=1
}

command -v git > /dev/null 2>&1 || die "git is not installed"
top=$(git rev-parse --show-toplevel 2> /dev/null) || die "not a git repository"
cd "$top" || die "cannot enter $top"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-dead-code.XXXXXX") || die "cannot create a temporary folder in ${TMPDIR:-/tmp}"
# Build outputs hidden from knip (see hide_strays) go back on exit, on every path.
restore_strays() {
  local h
  [ -s "$tmp/hidden.txt" ] || return 0
  while IFS= read -r -d '' h; do
    # never overwrite a file re-created under the original name while it was hidden: the hidden copy stays and is named
    if [ -e "$h.tc-hidden" ]; then
      if [ -e "$h" ] || [ -L "$h" ]; then printf 'check-dead-code: NOTE: %s was re-created during the run; the hidden build output stays at %s.tc-hidden\n' "$h" "$h" >&2
      else mv -n -- "$h.tc-hidden" "$h"; fi
    fi
  done < "$tmp/hidden.txt"
  : > "$tmp/hidden.txt"
}
# A run killed with SIGKILL never reaches the trap, so its <name>.tc-hidden files stay behind. Put each back when the original is absent (an original that exists again is left alone).
restore_stale() {
  local h
  while IFS= read -r -d '' h; do
    [ -f "$h" ] && [ ! -L "$h" ] && [ ! -e "${h%.tc-hidden}" ] && [ ! -L "${h%.tc-hidden}" ] && mv -n -- "$h" "${h%.tc-hidden}"
  done < <(find . \( -name node_modules -o -name .git -o -name .venv -o -name venv -o -name dist -o -name build -o -name .next -o -name coverage \) -prune -o -type f \( -name '*.js.tc-hidden' -o -name '*.jsx.tc-hidden' -o -name '*.mjs.tc-hidden' -o -name '*.cjs.tc-hidden' \) -print0 2> /dev/null)
  return 0
}
trap 'restore_strays; rm -rf "$tmp"' EXIT
trap 'exit 130' INT TERM HUP

restore_stale
git -c core.quotepath=false ls-files -z --cached --others --exclude-standard > "$tmp/all.z" 2> "$tmp/err.txt" || die "git ls-files failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"

: > "$tmp/ts.txt"
: > "$tmp/py.txt"
while IFS= read -r -d '' p; do
  case "$p" in *$'\n'*) die "a file name holds a line break: refusing to read it" ;; esac
  [ -f "$p" ] || continue
  case "${p##*/}" in
    package.json)
      if [ "$(count_in "$p" '"(next|vite|@nestjs/core|knip)"')" -gt 0 ]; then dirname "$p" >> "$tmp/ts.txt"; fi
      ;;
    requirements*.txt | requirements.in)
      if [ "$(count_in "$p" '(^|[^A-Za-z0-9_-])fastapi([^A-Za-z0-9_-]|$)')" -gt 0 ]; then dirname "$p" >> "$tmp/py.txt"; fi
      ;;
    pyproject.toml)
      if [ "$(count_in "$p" '^[[:space:]]*\[tool\.vulture\]|(^|[^A-Za-z0-9_-])fastapi([^A-Za-z0-9_-]|$)')" -gt 0 ]; then dirname "$p" >> "$tmp/py.txt"; fi
      ;;
  esac
done < "$tmp/all.z"
sort -u "$tmp/ts.txt" > "$tmp/ts.sorted" || die "cannot sort the app folders"
sort -u "$tmp/py.txt" > "$tmp/py.sorted" || die "cannot sort the app folders"

# Prints the knip JSON report as "path:line: message" lines; exit 3 when the report cannot be read.
knip_lines() {
  node -e '
    var fs = require("fs"), d, o = [], i, k, j, it, v, kinds = {
      files: "unused file", dependencies: "unused dependency", devDependencies: "unused devDependency",
      optionalPeerDependencies: "unused optional peer dependency", unlisted: "unlisted dependency", binaries: "unlisted binary",
      unresolved: "unresolved import", exports: "unused export", types: "unused exported type", enumMembers: "unused enum member",
      namespaceMembers: "unused namespace member", duplicates: "duplicate export"
    };
    function bad() { console.log("check-dead-code: the knip JSON report cannot be read"); process.exit(3); }
    try { d = JSON.parse(fs.readFileSync(process.argv[1], "utf8")); } catch (e) { bad(); }
    if (!d || !Array.isArray(d.issues)) bad();
    for (i = 0; i < d.issues.length; i++) {
      it = d.issues[i];
      if (!it || typeof it.file !== "string") bad();
      for (k in kinds) {
        if (!Array.isArray(it[k])) continue;
        for (j = 0; j < it[k].length; j++) {
          v = it[k][j];
          var nm = v && (v.name || (Array.isArray(v.symbols) && v.symbols.map(function (s) { return s.symbol; }).join(", ")) || "");
          o.push(it.file.replace(/[\r\n]+/g, " ").replace(/:(?=[0-9])/g, "%3A") + ":" + ((v && v.line) || 1) + ": " + kinds[k] + (nm && k !== "files" ? " " + String(nm).replace(/[\r\n]+/g, " ") : ""));
        }
      }
    }
    if (o.length) console.log(o.join("\n"));
  ' "$1"
}

# knip resolves an extensionless import to a .js file before the .ts file beside it, so a build that emits .js next to the .ts sources (tsc without an outDir) would make knip report the .ts file as unused. Hides each gitignored, untracked .js/.mjs/.cjs/.jsx file that has a same-name TypeScript source in the working tree (renamed to <name>.tc-hidden until the run ends). A .js with no .ts beside it, and any tracked .js, stay as they are.
: > "$tmp/hidden.txt"
hide_strays() {
  local dir=$1 p stem ext src found
  git -c core.quotepath=false ls-files -z --others --ignored --exclude-standard --directory -- "$dir" > "$tmp/ign.z" 2> "$tmp/err.txt" || die "git ls-files failed: $(head -n 2 "$tmp/err.txt" | tr '\n' ' ')"
  while IFS= read -r -d '' p; do
    case "$p" in
      */) continue ;;
      *.js) stem=${p%.js} ext='ts tsx' ;;
      *.jsx) stem=${p%.jsx} ext='tsx' ;;
      *.mjs) stem=${p%.mjs} ext='mts' ;;
      *.cjs) stem=${p%.cjs} ext='cts' ;;
      *) continue ;;
    esac
    [ -f "$p" ] && [ ! -L "$p" ] || continue
    found=0
    for src in $ext; do
      if [ -f "$stem.$src" ] && grep -a -z -F -x -q -e "$stem.$src" "$tmp/all.z"; then found=1; fi
    done
    [ "$found" -eq 1 ] || continue
    if [ -e "$p.tc-hidden" ]; then printf 'check-dead-code: NOTE: %s and %s.tc-hidden both exist, so %s is not hidden from knip; delete the stale %s.tc-hidden\n' "$p" "$p" "$p" "$p" >&2; continue; fi
    mv -- "$p" "$p.tc-hidden" || die "cannot hide the build output $p"
    printf '%s\0' "$p" >> "$tmp/hidden.txt"
  done < "$tmp/ign.z"
}

# Checks the TypeScript app folder $1.
check_ts() {
  local dir=$1 label=$1 cfg='' out rc
  [ "$dir" = . ] && label='the repository root'
  if [ -f "$dir/knip.json" ] && [ ! -L "$dir/knip.json" ]; then cfg=knip.json; fi
  if [ -f "$dir/knip.jsonc" ] && [ ! -L "$dir/knip.jsonc" ]; then cfg=knip.jsonc; fi
  if [ -z "$cfg" ]; then
    fail "$label: no knip.json or knip.jsonc, so no dead-code rule is enforced. Restore it from git (git checkout <merge-base> -- $dir/knip.jsonc). If this app never had one, add $dir/knip.jsonc with \"\$schema\" and \"entry\" (files loaded by name, not by an import)."
    return
  fi
  if [ ! -x "$dir/node_modules/.bin/knip" ]; then
    fail "$label: knip is not installed, so dead code cannot be checked. Install it: pnpm install"
    return
  fi
  out=$tmp/knip.json
  hide_strays "$dir"
  (cd "$dir" && node_modules/.bin/knip --reporter json --no-progress) > "$out" 2> "$tmp/knip.err"
  rc=$?
  restore_strays
  checked=$((checked + 1))
  if [ "$rc" -gt 1 ]; then
    fail "$label: knip exited $rc. Output: $(head -n 3 "$tmp/knip.err" | tr '\n' ' ')"
    return
  fi
  if ! knip_lines "$out" > "$tmp/knip.lines" 2> "$tmp/knip.lines.err"; then
    fail "$label: knip printed a report that cannot be read. Output: $(head -n 3 "$tmp/knip.err" | tr '\n' ' ')"
    return
  fi
  if [ -s "$tmp/knip.lines" ]; then
    # Paths are relative to the app folder; prefix the folder so the finding names the file from the repository root.
    if [ "$dir" = . ]; then cat "$tmp/knip.lines" >&2; else sed "s#^#${dir#./}/#" "$tmp/knip.lines" >&2; fi
    failed=1
    ts_found=1
  fi
}

# Checks the fastapi app folder $1.
check_py() {
  local dir=$1 label=$1 pp vult out rc
  [ "$dir" = . ] && label='the repository root'
  pp=$dir/pyproject.toml
  if [ ! -f "$pp" ] || [ -L "$pp" ] || [ "$(count_in "$pp" '^[[:space:]]*\[tool\.vulture\]')" -eq 0 ]; then
    fail "$label: no [tool.vulture] in $pp, so no dead-code rule is enforced. Restore it from git (git checkout <merge-base> -- $pp)."
    return
  fi
  vult=
  if [ -x "$dir/.venv/bin/vulture" ]; then
    vult=$top/${dir#./}/.venv/bin/vulture
  elif command -v vulture > /dev/null 2>&1; then
    vult="vulture"
  fi
  if [ -z "$vult" ]; then
    fail "$label: vulture is not installed, so dead code cannot be checked. Install it: pip install -r requirements-dev.txt"
    return
  fi
  out=$tmp/vulture.txt
  (cd "$dir" && "$vult") > "$out" 2> "$tmp/vulture.err"
  rc=$?
  checked=$((checked + 1))
  # vulture exits 0 clean, 3 with findings; anything else is a crash or bad input.
  if [ "$rc" -ne 0 ] && [ "$rc" -ne 3 ]; then
    fail "$label: vulture exited $rc. Output: $(head -n 3 "$tmp/vulture.err" | tr '\n' ' ')"
    return
  fi
  if [ "$rc" -eq 3 ] && ! grep -q -E '^[^:]+:[0-9]+: ' "$out"; then
    fail "$label: vulture exited 3 with no finding line. Output: $(head -n 3 "$tmp/vulture.err" | tr '\n' ' ')"
    return
  fi
  if [ -s "$out" ]; then
    if [ "$dir" = . ]; then cat "$out" >&2; else sed "s#^#${dir#./}/#" "$out" >&2; fi
    failed=1
    py_found=1
  fi
}

while IFS= read -r dir; do
  [ -n "$dir" ] || continue
  check_ts "$dir"
done < "$tmp/ts.sorted"
while IFS= read -r dir; do
  [ -n "$dir" ] || continue
  check_py "$dir"
done < "$tmp/py.sorted"

# One fix line per finding kind, after all findings. It never starts with "path:line:", so the baseline reader skips it.
if [ "$ts_found" -eq 1 ]; then
  echo "check-dead-code: Fix (TypeScript): delete the unused file, export, type or dependency (pnpm remove <name> for a dependency), or import it where it belongs. A real false positive (a dynamic import, a framework entry) gets an entry in knip.jsonc (entry, ignoreIssues, ignoreDependencies or ignoreUnresolved) with a comment saying why." >&2
fi
if [ "$py_found" -eq 1 ]; then
  echo "check-dead-code: Fix (Python): delete the unused function, class, variable or import, or call it where it belongs. A real false positive (a name read by a framework) gets an entry in [tool.vulture] in pyproject.toml (ignore_names, ignore_decorators or exclude) with a reason comment." >&2
fi
if [ "$failed" -eq 1 ]; then
  exit 1
fi
if [ "$checked" -eq 0 ]; then
  echo "check-dead-code: nothing checked: no TypeScript or fastapi app found."
  exit 0
fi
echo "check-dead-code: ok ($checked app(s), no dead code)"
