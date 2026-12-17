#!/usr/bin/env bash
# Licence gate: every installed dependency must carry a licence listed in .claude/allowed-licences.txt, or an exception for that package in .claude/licence-exceptions.txt.
# Reads the installed packages only (pnpm licenses list for package.json, the project's own Python environment for requirements.txt or pyproject.toml): no account, no key, no hosted service.
# A project with both manifests is checked for both. Dependencies must be installed first: a missing node_modules or Python environment fails, it never passes.
# Python needs the project environment (VIRTUAL_ENV, else .venv) and every package named in requirements.txt must be installed in it.
# pnpm projects always check every dependency group, because a bundler (next, vite) ships a package from devDependencies when the code imports it, and nothing the change can edit proves otherwise. Dev tooling that needs a licence outside the list is named in licence-exceptions.txt, one package at a time.
# LICENCES_SCOPE=prod|all applies to Python only and defaults to prod: Python checks only the packages named in the hashed requirements.txt (the environment may also hold dev tools), because that file is what the deploy installs. all checks everything installed.
# The Python reading lives in scripts/py-env.py next to this script, shared with generate-sbom.sh. In GitHub Actions and Azure Pipelines the list-path overrides are refused.
# Strict by design: several Python licence classifiers on one package are joined with AND, so a dual-licensed package that lists two classifiers needs both allowed.
# Adoption baseline: gate-baseline.sh records the not-allowed licences found at adoption (entries "licences", "<package name> <licence>"); those pairs pass, anything else fails. 'Apache License 2.0' is read as Apache-2.0.
# Exit: 0 ok, 1 a licence is not allowed, 2 the check could not run.
# Usage: bash scripts/check-licences.sh        Env: ALLOWED_LICENCES_FILE, LICENCE_EXCEPTIONS_FILE override the list paths.
set -uo pipefail

allow=${ALLOWED_LICENCES_FILE:-.claude/allowed-licences.txt}
exc=${LICENCE_EXCEPTIONS_FILE:-.claude/licence-exceptions.txt}
scope=${LICENCES_SCOPE:-prod}
helper=$(dirname "${BASH_SOURCE[0]}")/py-env.py

# lock_fix <message>: the exact command that repairs a refused hashed lock. Empty for any other message, for one that
# already names the command or a Fix, and for a file that cannot be opened (py-env says it must be a readable requirements.txt), where recompiling would not help.
# has_dockerfile: a Dockerfile or Dockerfile.* within five folders of the project root (not under node_modules, .venv or .git), so the Dockerfile step is printed only for a project that builds an image.
has_dockerfile() { [ -n "$(find . -maxdepth 5 \( -name node_modules -o -name .venv -o -name .git \) -prune -o -type f \( -name Dockerfile -o -name 'Dockerfile.*' \) -print -quit 2>/dev/null)" ]; }
lock_fix() { case "$1" in *"--universal --generate-hashes"* | *"Fix:"* | *"must be a readable requirements.txt"*) return 0 ;; *"hashed lock"*) printf ' Fix: if requirements.in is missing, first run: grep -vE '"'"'^[[:space:]]*(#|-|$)'"'"' requirements.txt | sed -E '"'"'s/[[:space:]]*\\\\$//'"'"' > requirements.in (the same command harness-live.sh prints; it drops every option line, so re-add any -e editable, -r include or --index-url line to requirements.in by hand). Then run: uv pip compile requirements.in --universal --generate-hashes -o requirements.txt.'; has_dockerfile && printf '%s' ' Install it in the Dockerfile with pip install --require-hashes -r requirements.txt.' ;; esac; }
die() {
  printf 'check-licences: %s%s\n' "$1" "$(lock_fix "$1")" >&2
  exit 2
}
# The Python reader is needed only when requirements.txt or pyproject.toml is present (the same test that starts the Python pass); a link or an empty reader passes nothing.
need_helper() {
  [ ! -L "$1" ] || die "$1 is a symlink; restore the file itself"
  [ -f "$1" ] || die "$1 is missing, but a pyproject.toml or requirements.txt was found and needs it to read the Python dependencies. Remove pyproject.toml or requirements.txt if it is stray, or restore $1 from the scaffold."
  grep '[^[:space:]]' "$1" > /dev/null || die "$1 holds no content or cannot be read"
}
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-licences: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-licences: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

# Refuses an environment override that could widen the gate when the run is in CI.
refuse_in_ci() {
  case "${GITHUB_ACTIONS:-}" in
    [Tt][Rr][Uu][Ee]) die "$1 is set, which can widen the gate. It is not allowed in CI: use the files in .claude/ and review the change." ;;
  esac
  case "${TF_BUILD:-}" in
    [Tt][Rr][Uu][Ee]) die "$1 is set, which can widen the gate. It is not allowed in CI: use the files in .claude/ and review the change." ;;
  esac
}
if [ -n "${ALLOWED_LICENCES_FILE:-}" ]; then refuse_in_ci ALLOWED_LICENCES_FILE; fi
if [ -n "${LICENCE_EXCEPTIONS_FILE:-}" ]; then refuse_in_ci LICENCE_EXCEPTIONS_FILE; fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-licences.XXXXXX") || die "cannot create a temporary folder"
trap 'rm -rf "$tmp"' EXIT


# Prints "name@version<TAB>licence" for each installed package of a pnpm project.
list_pnpm() {
  command -v pnpm > /dev/null 2>&1 || die "pnpm is not installed. Install it (corepack enable) and run pnpm install first."
  command -v node > /dev/null 2>&1 || die "node is not installed. Install Node.js, then run this again."
  pnpm licenses list --json > "$tmp/pnpm.json" 2> "$tmp/pnpm.err" || die "pnpm licenses list failed: $(head -n 3 "$tmp/pnpm.err" | tr '\n' ' ')Run pnpm install first."
  node -e '
    let s = "";
    process.stdin.on("data", (d) => { s += d; }).on("end", () => {
      const j = JSON.parse(s || "{}");
      for (const [lic, pkgs] of Object.entries(j)) {
        for (const p of pkgs) console.log(p.name + "@" + (p.versions || []).join(",") + "\t" + lic.replace(/\s+/g, " ").trim());
      }
    });
  ' < "$tmp/pnpm.json" || die "cannot read the pnpm licence report"
}


# Prints "name@version<TAB>licence" for each package installed in the project's Python environment.
list_python() {
  local py='' req=''
  select_project_python
  if [ -f requirements.txt ]; then req=requirements.txt; fi
  "$py" -I "$helper" licences "$req" "$scope" 2> "$tmp/py.err" || die "cannot read the installed Python packages: $(head -n 3 "$tmp/py.err" | tr '\n' ' ')"
}

# Reads the data file; prints "name<TAB>licence" for each package whose licence is not allowed, then one sentinel line "__judged__<TAB>count".
# An expression passes verbatim, or as OR alternatives where one alternative has every AND part allowed.
# A mix of AND and OR inside parentheses only passes verbatim: it is not parsed.
# A package whose name matches a pattern in the exceptions file may also use that exception's licence.
judge() {
  awk -F '\t' -v allow_file="$allow" -v exc_file="$exc" -v data_file="$1" '
    function norm(s) { gsub(/^[[:space:]]+|[[:space:]]+$/, "", s); s = tolower(s); if (s == "apache license 2.0") s = "apache-2.0"; return s }
    function glob2re(g,   i, c, r) {
      r = "^"
      for (i = 1; i <= length(g); i++) {
        c = substr(g, i, 1)
        if (c == "*") r = r ".*"
        else if (index("\\.^$()[]{}|+?/", c) > 0) r = r "\\" c
        else r = r c
      }
      return r "$"
    }
    function part_ok(p) { return ((norm(p) in ok) || (norm(p) in extra)) }
    function alt_ok(alt,   n, i, parts) {
      gsub(/[()]/, "", alt)
      n = split(alt, parts, / [Aa][Nn][Dd] /)
      for (i = 1; i <= n; i++) if (!part_ok(parts[i])) return 0
      return 1
    }
    function expr_ok(e,   n, i, alts, flat) {
      if (part_ok(e)) return 1
      if (e ~ /\(/ && e ~ / [Aa][Nn][Dd] / && e ~ / [Oo][Rr] /) return 0
      flat = e
      gsub(/^[[:space:]]*\(|\)[[:space:]]*$/, "", flat)
      n = split(flat, alts, / [Oo][Rr] /)
      for (i = 1; i <= n; i++) if (alt_ok(alts[i])) return 1
      return 0
    }
    FILENAME == allow_file {
      line = $0
      sub(/[[:space:]]+#.*$/, "", line)
      sub(/^#.*$/, "", line)
      line = norm(line)
      if (line != "") ok[line] = 1
      next
    }
    FILENAME == exc_file {
      line = $0
      sub(/[[:space:]]+#.*$/, "", line)
      sub(/^[[:space:]]*#.*$/, "", line)
      pat = line
      sub(/^[[:space:]]+/, "", pat)
      sub(/[[:space:]].*$/, "", pat)
      elic = line
      sub(/^[[:space:]]*[^[:space:]]+[[:space:]]+/, "", elic)
      if (pat != "" && elic != line) { ne++; exre[ne] = glob2re(pat); exlic[ne] = norm(elic) }
      next
    }
    FILENAME == data_file {
      n++
      name = $1
      sub(/@[^@]*$/, "", name)
      split("", extra)
      for (i = 1; i <= ne; i++) if (name ~ exre[i]) extra[exlic[i]] = 1
      lic = $2
      if (lic == "" || tolower(lic) == "unknown" || tolower(lic) == "unlicensed" || tolower(lic) ~ /^see licen[cs]e in/ || !expr_ok(lic)) print $1 "\t" (lic == "" ? "Unknown" : lic)
    }
    END { print "__judged__\t" n + 0 }
  ' "$allow" "$exc" "$1"
}

case "$scope" in
  all | prod) ;;
  *) die "LICENCES_SCOPE must be prod or all (got '$scope')" ;;
esac
if [ ! -f "$allow" ]; then
  die "$allow is missing. Restore it from the scaffold: it lists the licences the project accepts, one per line."
fi
if ! grep -qvE '^[[:space:]]*(#|$)' "$allow"; then
  die "$allow lists no licence, so every dependency would fail. Restore it from the scaffold."
fi
if [ -f "$exc" ]; then
  cp "$exc" "$tmp/exc.txt" || die "cannot read $exc"
else
  : > "$tmp/exc.txt"
fi
exc=$tmp/exc.txt
# A package pattern needs a literal prefix of 3 characters before its first '*', so one line cannot cover most packages.
awk '
  { line = $0; sub(/#.*$/, "", line); sub(/^[[:space:]]+/, "", line); sub(/[[:space:]].*$/, "", line) }
  line != "" && index(line, "*") > 0 && index(line, "*") <= 3 { print line; exit 3 }
' "$exc" > "$tmp/badpat.txt"
case $? in
  0) ;;
  3) die "${LICENCE_EXCEPTIONS_FILE:-.claude/licence-exceptions.txt} has the package pattern '$(cat "$tmp/badpat.txt")', which covers too many packages. A pattern needs a literal prefix of at least 3 characters before the first '*' (a 2-character prefix such as 'pg*' is refused by design), for example '@img/sharp-*'. Name the package, for example 'certifi MPL-2.0'." ;;
  *) die "the licence check failed to run: cannot read the exceptions file" ;;
esac

: > "$tmp/all.tsv"
stacks=
if [ -f package.json ]; then
  stacks=pnpm
  list_pnpm >> "$tmp/all.tsv" || exit 2
fi
if [ -f requirements.txt ] || [ -f pyproject.toml ]; then
  need_helper "$helper"
  stacks="${stacks:+$stacks+}python"
  list_python >> "$tmp/all.tsv" || exit 2
fi
if [ -z "$stacks" ]; then
  die "no package.json, requirements.txt or pyproject.toml here. Run it from the project root."
fi

total=$(wc -l < "$tmp/all.tsv" | tr -d ' ')
if [ "$total" -eq 0 ]; then
  die "no installed packages found ($stacks). Install the dependencies first (pnpm install, or uv pip install --require-hashes -r requirements.txt)."
fi

judge "$tmp/all.tsv" > "$tmp/judged.txt" 2> "$tmp/judge.err" || die "the licence check failed to run: $(head -n 2 "$tmp/judge.err" | tr '\n' ' ')"
if [ "$(tail -n 1 "$tmp/judged.txt")" != "$(printf '__judged__\t%s' "$total")" ]; then
  die "the licence check did not look at all $total packages, so it cannot vouch for them."
fi
grep -v '^__judged__' "$tmp/judged.txt" > "$tmp/bad.tsv"
if [ "$?" -gt 1 ]; then die "cannot read the licence findings"; fi
bad_count=$(wc -l < "$tmp/bad.tsv" | tr -d ' ')
if [ "$bad_count" -gt 0 ]; then
  if ! sort -u "$tmp/bad.tsv" > "$tmp/bad.sorted" 2> /dev/null || [ ! -s "$tmp/bad.sorted" ]; then cp "$tmp/bad.tsv" "$tmp/bad.sorted" || die "cannot read the licence findings"; fi
  # Adoption baseline: "licences" entries in .claude/gate-baseline.txt, file = "<package name> <licence>" (version dropped). A listed pair passes; any other finding fails. TC_BASELINE_OFF=1 ignores the file.
  root=$PWD; bl_file=$root/.claude/gate-baseline.txt
  if [ -z "${TC_BASELINE_OFF:-}" ] && [ -f "$bl_file" ] && [ ! -L "$bl_file" ]; then
    awk -F '\t' 'FILENAME == ARGV[1] { if ($1 == "licences") ok[$2] = 1; next } { n = $1; sub(/@[^@\/]+$/, "", n); if (!((n " " $2) in ok)) print }' "$bl_file" "$tmp/bad.sorted" > "$tmp/bad.new" 2> /dev/null || die "cannot read $bl_file"
    base_n=$(($(wc -l < "$tmp/bad.sorted") - $(wc -l < "$tmp/bad.new")))
    cp "$tmp/bad.new" "$tmp/bad.sorted" || die "cannot read the licence findings"
    if [ ! -s "$tmp/bad.sorted" ]; then echo "check-licences: ok ($total packages, $stacks; $base_n not-allowed licence(s) are in the adoption baseline $bl_file)"; exit 0; fi
  fi
  while IFS="$(printf '\t')" read -r pkg lic; do
    printf 'check-licences: %s has licence %s, which is not in %s. Replace the package, or add the licence to the list (or one package to %s) after a human decision (legal review).\n' "$pkg" "$lic" "$allow" "${LICENCE_EXCEPTIONS_FILE:-.claude/licence-exceptions.txt}" >&2
  done < "$tmp/bad.sorted"
  exit 1
fi
echo "check-licences: ok ($total packages, $stacks)"
