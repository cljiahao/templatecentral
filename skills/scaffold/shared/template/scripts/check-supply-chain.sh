#!/usr/bin/env bash
# Supply-chain gate. Runs in CI only (bash .claude/ci-gates.sh supplychain); no lefthook stage runs it.
# Reads config and lockfiles only: no network, no .env. Usage: bash scripts/check-supply-chain.sh
# Standard: lockfile packages come from the public registry (or a host in .claude/registry-hosts.txt); pnpm minimumReleaseAge is set to at least a day;
# minimumReleaseAgeExclude is an allow-list of plain package names that .claude/release-age-exclude.txt lists; install scripts stay off unless allowBuilds lists the package;
# CI installs are frozen; requirements.txt is pinned and hashed; a uv.lock lists what pyproject.toml declares; every Dependabot entry has a cooldown of at least 7 days.
# Install commands checked: pnpm install, pip/uv pip install -r requirements.txt, uv sync. npm and yarn installs are not checked; the project uses pnpm.
# Fails closed with one line on a CRLF pnpm-workspace.yaml, an exclude list or deprecated: value it cannot read, and any lockfile line naming another host. It reads the forms pnpm writes and a formatter keeps: plain or quoted top-level keys, no YAML escapes, complex keys or merge keys.
# Will not catch: an install in a script file, Makefile or shell wrapper that a CI file only calls; npm and yarn installs (the project uses pnpm).
set -uo pipefail

bad_count=0
bad() {
  printf 'check-supply-chain: %s\n' "$1" >&2
  bad_count=$((bad_count + 1))
}

cooldown_floor=7
cr=$(printf '\r')
tab=$(printf '\t')
NL='
'
q="[\"']?"

# File lines with quotes around a top-level key removed, so a quoted key (which pnpm honours) reads like a plain one.
ws_lines() {
  sed -E "s/^[\"']([A-Za-z]+)[\"'][[:space:]]*:/\1:/" "$1"
}

# Top-level scalar of a flat YAML file: prints the value, nothing when the key is absent. The awk reads to the end, so the writer is never cut off by a reader that quits early.
yaml_value() {
  ws_lines "$1" | awk -v key="$2" -v sq="'" '
    !done && index($0, key ":") == 1 {
      sub(/^[^:]*:[[:space:]]*/, "")
      sub(/[[:space:]]+#.*$/, "")
      sub("^[\"" sq "]", "")
      sub("[\"" sq "]$", "")
      print
      done = 1
    }'
}

ci_files=""
for f in .github/workflows/*.yml .github/workflows/*.yaml azure-pipelines.yml azure-pipelines/*.yml Dockerfile; do
  if [ -f "$f" ]; then ci_files="$ci_files $f"; fi
done

subdir_note() {
  local found
  if [ -f package.json ]; then return 0; fi
  found=$(find . -mindepth 2 -maxdepth 3 -name node_modules -prune -o -name package.json -print 2> /dev/null | sed 's|^\./||' | sort | awk 'NR <= 3 { printf "%s ", $0 }')
  if [ -n "$found" ]; then
    echo "check-supply-chain: NOTE no package.json at the project root, so the pnpm checks did not run. Found: ${found}Run this script from that directory too."
  fi
}

# The one exact-name shape an exclude entry or an allow-list line may have: a name, a scoped name, or either with @MAJOR.MINOR.PATCH. No wildcard, range or tag.
exact_name_re='^(@[A-Za-z0-9][A-Za-z0-9._~-]*/)?[A-Za-z0-9][A-Za-z0-9._~-]*(@[0-9]+[.][0-9]+[.][0-9]+([-+][A-Za-z0-9.+-]+)?)?$'

# Entries of the top-level minimumReleaseAgeExclude list of pnpm-workspace.yaml, on stdin. Prints "E<TAB>entry" for an entry that is one exact name and "X<TAB>reason" for anything else: a wildcard, a version range, or a value or list line it cannot read. The awk reads to the end.
exclude_scan() {
  awk -v re="$exact_name_re" '
    function trim(s) { sub(/^[ \t]+/, "", s); sub(/[ \t]+$/, "", s); return s }
    function unq(s,   a, b) {
      a = substr(s, 1, 1); b = substr(s, length(s), 1)
      if (length(s) >= 2 && (a == "\"" || a == "\047") && a == b && index(substr(s, 2, length(s) - 2), a) == 0) return substr(s, 2, length(s) - 2)
      return s
    }
    function entry(e) {
      e = unq(trim(e))
      if (e ~ /[*?]/) { print "X\tthe entry \"" e "\" is a wildcard or pattern, which switches the cooldown off broadly"; return }
      if (e !~ re) { print "X\tthe entry \"" e "\" is not one exact package name (a scoped name or name@<exact version>, no range)"; return }
      print "E\t" e
    }
    { sub(/\r$/, "") }
    /^[ \t]*(#.*)?$/ { next }
    {
      line = $0; sub(/[ \t]+#.*$/, "", line)
      if (line ~ /^minimumReleaseAgeExclude:/) {
        inlist = 0
        v = line; sub(/^[^:]*:[ \t]*/, "", v); v = trim(v)
        if (v == "") { inlist = 1; pending = 1; next }
        if (v ~ /^\[.*\]$/) {
          v = trim(substr(v, 2, length(v) - 2))
          if (v == "") next
          m = split(v, parts, ",")
          for (i = 1; i <= m; i++) entry(parts[i])
          next
        }
        print "X\tthe value of minimumReleaseAgeExclude is not a list the check can read (use a block list or one-line [a, b])"; next
      }
      if (inlist) {
        if (line ~ /^[ \t]*-[ \t]+/) { sub(/^[ \t]*-[ \t]+/, "", line); pending = 0; entry(line); next }
        if (line ~ /^[^ \t]/) { inlist = 0; if (pending) { pending = 0; print "X\tminimumReleaseAgeExclude has no entries (write [] or remove the key)" } }
        else { print "X\tthe line \"" trim(line) "\" inside minimumReleaseAgeExclude is not a plain list entry"; next }
      }
    }
    END { if (pending) print "X\tminimumReleaseAgeExclude has no entries (write [] or remove the key)" }
  '
}

# The names .claude/release-age-exclude.txt lists, one per line. When a line is not one exact name (so a wildcard or range listed there is refused too) it prints "BAD<TAB>line number" and nothing else.
release_age_list() {
  local f=.claude/release-age-exclude.txt
  if [ ! -f "$f" ]; then return 0; fi
  awk -v re="$exact_name_re" -v tab="$tab" '
    { sub(/\r$/, ""); l = $0; sub(/^[ \t]+/, "", l); sub(/[ \t]+$/, "", l) }
    l == "" || l ~ /^#/ { next }
    l !~ re { badline = NR; next }
    { names = names l "\n" }
    END { if (badline) print "BAD" tab badline; else printf "%s", names }
  ' "$f"
}

# Prints "package.json" or ".npmrc" for each of the two other files pnpm reads the exclude key from, when one sets it. The key there cannot be held to the allow-list.
exclude_elsewhere() {
  if [ -f package.json ] && grep -qiE 'minimum-?release-?age-?exclude' package.json; then echo package.json; fi
  if [ -f .npmrc ] && awk '$0 !~ /^[ \t]*[#;]/ && tolower($0) ~ /minimum[-_]?release[-_]?age[-_]?exclude/ { hit = 1 } END { exit !hit }' .npmrc; then echo .npmrc; fi
}

# minimumReleaseAgeExclude skips the cooldown for the listed packages. Every entry in pnpm-workspace.yaml must be one exact name that .claude/release-age-exclude.txt lists. A fresh scaffold lists none, so any entry is refused there; the adopt step records the entries a project already had.
release_age_exclude() {
  local ws=$1 list=.claude/release-age-exclude.txt scan allowed kind val where
  for where in $(exclude_elsewhere); do
    bad "$where sets minimumReleaseAgeExclude, which the check cannot hold to $list. Move the entries to $ws and run the adopt step again, or remove them."
  done
  scan=$(ws_lines "$ws" | exclude_scan)
  allowed=$(release_age_list)
  case "$allowed" in
    "BAD$tab"*)
      bad "$list line ${allowed#BAD"$tab"} is not one exact package name (a scoped name or name@<exact version>); no wildcard, pattern or version range is allowed there. Remove the line."
      allowed=""
      ;;
  esac
  while IFS="$tab" read -r kind val; do
    case "$kind" in
      X) bad "$ws: $val. Use one exact package name per entry, or remove the setting and wait out the release age." ;;
      E)
        if [ ! -f "$list" ]; then
          bad "$ws lists '$val' in minimumReleaseAgeExclude but $list is missing. Restore it from the scaffold; an entry runs only when that file lists it."
        elif [ "$(printf '%s\n' "$allowed" | grep -cxF -- "$val")" -eq 0 ]; then
          bad "$ws lists '$val' in minimumReleaseAgeExclude, which skips the release-age wait for it and is not in $list. Remove the entry and wait out the release age, or pin an older release."
        fi
        ;;
    esac
  done <<EOF
$scan
EOF
}

pnpm_settings() {
  local ws=pnpm-workspace.yaml v wsl
  if [ ! -f package.json ]; then
    subdir_note
    return 0
  fi
  if [ ! -f "$ws" ]; then
    bad "$ws is missing. Restore it from the scaffold: it holds the install-script allow-list and the release-age cooldown."
    return 0
  fi
  if grep -q "$cr" "$ws"; then
    bad "$ws has CRLF line endings, which the checks cannot read. Convert it to LF (dos2unix $ws) and commit the converted file."
    return 0
  fi
  wsl=$(ws_lines "$ws")
  v=$(yaml_value "$ws" minimumReleaseAge)
  case "$v" in
    '' | *[!0-9]*) bad "$ws needs 'minimumReleaseAge: <minutes>' (a number). Add 'minimumReleaseAge: 10080' to wait 7 days before installing a new release." ;;
    *) if [ "$v" -lt 1440 ]; then bad "$ws sets minimumReleaseAge to $v minutes; the floor is 1440 (1 day). Restore 'minimumReleaseAge: 10080'."; fi ;;
  esac
  release_age_exclude "$ws"
  if ! printf '%s\n' "$wsl" | grep -E '^allowBuilds:' >/dev/null; then
    bad "$ws has no 'allowBuilds:' map. Dependency install scripts stay off unless a package is listed there with true; add 'allowBuilds:' and list only the packages that need a build."
  fi
  if printf '%s\n' "$wsl" | grep -E "^dangerouslyAllowAllBuilds:[[:space:]]*${q}[Tt][Rr][Uu][Ee]" >/dev/null; then
    bad "$ws sets dangerouslyAllowAllBuilds: true, which runs every dependency's install script. Remove it and list only the needed packages under allowBuilds."
  fi
  if printf '%s\n' "$wsl" | grep -E "^strictDepBuilds:[[:space:]]*${q}[Ff][Aa][Ll][Ss][Ee]" >/dev/null; then
    bad "$ws sets strictDepBuilds: false, which hides unreviewed install scripts. Remove it so an unlisted build script fails the install."
  fi
  if printf '%s\n' "$wsl" | grep -E "^ignoreScripts:[[:space:]]*${q}[Ff][Aa][Ll][Ss][Ee]" >/dev/null; then
    bad "$ws sets ignoreScripts: false. Remove it; the allowBuilds map is the only place to allow a build."
  fi
  if [ -f .npmrc ] && grep -qiE '^[[:space:]]*(ignore-scripts[[:space:]]*=[[:space:]]*false|dangerously-allow-all-builds[[:space:]]*=[[:space:]]*true)' .npmrc; then
    bad ".npmrc re-enables dependency install scripts. Remove the line and use allowBuilds in $ws."
  fi
}

# pnpm lockfile lines that can name a host. Skipped: blank and comment lines, and the message of a deprecated: key at exactly 4 spaces (a plain or quoted line, or a | or > block scalar), which is prose and may hold links. Mode "bad" instead prints "LINE: reason" for a deprecated: value the scan cannot read as a message (an anchor, alias, tag, flow collection or nested mapping): mode "lines" scans such a line, so a host on it is named too. A document break (---) is ordinary text, so the two-document file pnpm writes is scanned whole.
lock_scan() {
  awk -v mode="$1" '
    function indent(s,   n) { n = match(s, /[^ ]/); return n ? n - 1 : length(s) }
    NR == 1 { sub(/^\357\273\277/, "") }
    { sub(/\r$/, "") }
    inblock { if ($0 ~ /^[ \t]*$/ || indent($0) > 4) next; inblock = 0 }
    /^[ \t]*#/ { next }
    /^    deprecated:/ {
      v = $0; sub(/^    deprecated:[ \t]*/, "", v)
      if (v == "" || v ~ /^[&*!%@`{}\[\]?,#]/) {
        if (mode == "bad") print NR ": a deprecated: value that is an anchor, alias, tag, flow collection or nested mapping"
        else print
        next
      }
      if (v ~ /^[|>][-+0-9]*[ \t]*(#.*)?$/) inblock = 1
      next
    }
    mode == "lines" { print }
  ' "$2"
}

# Lines of a lockfile or requirements file that can name a host: no comments, and no deprecated: message text in a pnpm lockfile.
resolution_lines() {
  if [ "$1" = pnpm-lock.yaml ]; then lock_scan lines "$1"; else grep -vE '^[[:space:]]*#' "$1"; fi
}

# Lockfile and requirements lines that pull from a host other than the public default or .claude/registry-hosts.txt.
registry_hosts() {
  local allow=.claude/registry-hosts.txt f host hosts line unreadable allow_hosts=""
  if [ -f "$allow" ]; then allow_hosts=$(grep -vE '^[[:space:]]*(#|$)' "$allow" | tr '[:upper:]' '[:lower:]'); fi
  for f in pnpm-lock.yaml uv.lock requirements*.txt; do
    if [ ! -f "$f" ]; then continue; fi
    if [ "$f" = pnpm-lock.yaml ]; then
      unreadable=$(lock_scan bad "$f")
      while IFS= read -r line; do
        if [ -z "$line" ]; then continue; fi
        bad "$f:${line%%:*} has ${line#*: }, which the check cannot read as a deprecation message, so a registry host could hide in it and the lockfile is refused. A plain, quoted or block-scalar deprecated: message is fine."
      done <<EOF
$unreadable
EOF
    fi
    hosts=$(
      {
        resolution_lines "$f" | grep -oE '[A-Za-z][A-Za-z0-9+.-]*://[^/"'"'"' ,)>]+' | sed -E 's|^[^:]*://||; s|^[^@]*@||; s|:[0-9]+$||'
        resolution_lines "$f" | grep -oE 'git@[A-Za-z0-9.-]+:[A-Za-z~._-]' | sed -E 's|^git@||; s|:.$||'
      } | tr '[:upper:]' '[:lower:]' | sort -u
    )
    for host in $hosts; do
      case "$host" in registry.npmjs.org | pypi.org | files.pythonhosted.org) continue ;; esac
      if [ -n "$allow_hosts" ] && printf '%s\n' "$allow_hosts" | grep -xF -- "$host" >/dev/null; then continue; fi
      line=$(awk -v h="$host" 'index(tolower($0), tolower(h)) { print NR; exit }' "$f")
      bad "$f:${line:-1} resolves a package from $host, which is not the default public registry. Remove the dependency, or add '$host' to $allow after review."
    done
  done
}

# requirements.txt is the install lockfile: every entry pinned with == and carrying --hash=sha256 values.
python_hashes() {
  local f=requirements.txt out
  if [ ! -f "$f" ]; then
    if [ -f package.json ]; then return 0; fi
    echo "check-supply-chain: NOTE no $f at the project root, so the hashed-install check did not run. A Python project keeps one: list direct dependencies in requirements.in, then run uv pip compile requirements.in --universal --generate-hashes -o requirements.txt"
    return 0
  fi
  out=$(awk '
    function flush() { if (req != "" && (req !~ /==/ || req !~ /--hash=sha256:/)) print first ": " req; req = "" }
    /^[[:space:]]*(#|$)/ { next }
    req == "" && /^[[:space:]]*-/ { next }
    {
      line = $0
      sub(/\r$/, "", line)
      sub(/[[:space:]]+#.*$/, "", line)
      cont = (line ~ /\\[[:space:]]*$/)
      sub(/\\[[:space:]]*$/, "", line)
      if (req == "") first = NR
      req = req " " line
      if (!cont) flush()
    }
    END { flush() }
  ' "$f" | cut -c1-100)
  if [ -n "$out" ]; then
    printf '%s\n' "$out" | while IFS= read -r l; do printf 'check-supply-chain: %s line %s\n' "$f" "$l" >&2; done
    bad "$f has entries without == or --hash=sha256 values. List the direct dependencies in requirements.in (create it if missing), then regenerate: uv pip compile requirements.in --universal --generate-hashes -o requirements.txt"
  fi
}

# CI and Docker installs must be frozen: pnpm --frozen-lockfile, pip --require-hashes, uv --locked or --frozen.
# Each command is judged on its own, so 'A && B' with only B frozen still fails A.
frozen_installs() {
  local f out
  for f in $ci_files; do
    out=$(awk '
      function words(s,   n, i, r) { gsub(/["'"'"']/, "", s); return split(s, tok, /[[:space:]]+/) }
      function has(flag,   i) { for (i = 1; i <= nt; i++) if (tok[i] == flag || tok[i] == flag "=true") return 1; return 0 }
      function pnpm_install(   i) {
        for (i = 1; i <= nt; i++) if (tok[i] == "pnpm") break
        if (i > nt) return 0
        i++
        while (i <= nt && tok[i] ~ /^-/) {
          if (tok[i] == "--dir" || tok[i] == "-C" || tok[i] == "--filter" || tok[i] == "-F" || tok[i] == "--reporter") i++
          i++
        }
        return (tok[i] == "install" || tok[i] == "i")
      }
      function req_file(   i, v) {
        for (i = 1; i <= nt; i++) {
          v = ""
          if (tok[i] == "-r" || tok[i] == "--requirement") v = tok[i + 1]
          else if (tok[i] ~ /^--requirement=/) { v = tok[i]; sub(/^--requirement=/, "", v) }
          else if (tok[i] ~ /^-r./ && tok[i] !~ /^--/) { v = tok[i]; sub(/^-r/, "", v) }
          if (v != "") { sub(/^.*\//, "", v); if (v == "requirements.txt") return 1 }
        }
        return 0
      }
      function check(seg, ln) {
        nt = words(seg)
        if (nt == 0) return
        if (pnpm_install() && !has("--frozen-lockfile")) print ln ": pnpm install without --frozen-lockfile. Add --frozen-lockfile so CI fails when pnpm-lock.yaml is out of date."
        if (seg ~ /(^|[[:space:]\/])(pip[0-9.]*|uv[[:space:]]+pip)[[:space:]]+install/ && req_file() && !has("--require-hashes")) print ln ": installs requirements.txt without --require-hashes. Use pip install --require-hashes -r requirements.txt and install dev requirements in a second command."
        if (seg ~ /(^|[[:space:]\/])uv[[:space:]]+sync/ && !has("--frozen") && !has("--locked")) print ln ": uv sync without --frozen or --locked. Add --locked so CI fails when uv.lock is out of date."
      }
      {
        line = $0
        sub(/\r$/, "", line)
        if (joined == "") start = NR
        if (line ~ /^[[:space:]]*#/ && joined == "") next
        if (line ~ /\\[[:space:]]*$/) { sub(/\\[[:space:]]*$/, " ", line); joined = joined line; next }
        line = joined line; joined = ""
        n = split(line, segs, /&&|\|\||;|\|/)
        for (s = 1; s <= n; s++) check(segs[s], start)
      }
    ' "$f")
    if [ -n "$out" ]; then
      printf '%s\n' "$out" | while IFS= read -r l; do printf 'check-supply-chain: %s:%s\n' "$f" "$l" >&2; done
      bad_count=$((bad_count + $(printf '%s\n' "$out" | wc -l | tr -d ' ')))
    fi
  done
}

# Dependabot: every ecosystem entry carries a cooldown of at least the seeded 7 days, so a fresh release waits before it is proposed.
dependabot_cooldown() {
  local f=.github/dependabot.yml out
  if [ ! -f "$f" ]; then return 0; fi
  out=$(awk -v floor="$cooldown_floor" '
    function close_entry() {
      if (!inentry) return
      if (days < 0) print ent ": ecosystem entry has no cooldown default-days. Add cooldown: { default-days: " floor " }."
      else if (days + 0 < floor) print ent ": cooldown default-days is " days ", below the floor of " floor ". Set default-days: " floor " or higher."
      inentry = 0
    }
    { sub(/\r$/, "") }
    /^[[:space:]]*#/ { next }
    /^[[:space:]]*-[[:space:]]+package-ecosystem:/ { close_entry(); inentry = 1; ent = NR; days = -1 }
    inentry && match($0, /default-days:[[:space:]]*["'\'']?[0-9]+/) {
      v = substr($0, RSTART, RLENGTH); sub(/^[^:]*:[[:space:]]*["'\'']?/, "", v); days = v
    }
    END { close_entry() }
  ' "$f")
  if [ -n "$out" ]; then
    printf '%s\n' "$out" | while IFS= read -r l; do printf 'check-supply-chain: %s:%s\n' "$f" "$l" >&2; done
    bad_count=$((bad_count + $(printf '%s\n' "$out" | wc -l | tr -d ' ')))
  fi
}

# A uv.lock cut short, or written before a dependency was added, would audit only what is left. Accepted: a 0-byte lock (the deps gate reads requirements.txt), else every name a package entry depends on has its own entry (uv writes entries by name, so a cut keeps only the early ones) and, when pyproject.toml declares dependencies, the lock lists another package, with the project's own entry and its [package.metadata] when pyproject.toml has [project]. Root uv.lock only.
pyproject_declares_deps() {
  awk '
    { sub(/\r$/, ""); line = $0; sub(/^[ \t]+/, "", line) }
    line ~ /^#/ { next }
    open {
      if (line ~ /["\047]/) { found = 1; exit }
      if (line ~ /\]/) open = 0
      next
    }
    line ~ /^\[[^=]*\][ \t]*(#.*)?$/ { section = line; sub(/#.*$/, "", section); gsub(/[ \t]/, "", section); next }
    line == "" { next }
    {
      eq = index(line, "="); if (!eq) next
      key = substr(line, 1, eq - 1); gsub(/[ \t]/, "", key)
      val = substr(line, eq + 1); sub(/#[^"\047]*$/, "", val)
      wanted = (section == "[project]" && key ~ /^(dependencies|optional-dependencies)$/) ||
               (section == "" && key ~ /^project\.(dependencies|optional-dependencies)/) ||
               section ~ /^\[(project\.optional-dependencies|dependency-groups)\]$/ ||
               (section == "[tool.uv]" && key == "dev-dependencies")
      if (section == "[project]" && key == "dynamic" && val ~ /dependencies/) { found = 1; exit }
      if (!wanted) next
      if (val ~ /["\047]/) { found = 1; exit }
      if (val !~ /\]/) open = 1
    }
    END { exit found ? 0 : 1 }
  ' "$1"
}
uv_lock_complete() {
  local state others root rootmeta missing
  [ -s uv.lock ] || return 0
  state=$(awk '
    function close_pkg() { if (inpkg) { if (own) { root = 1; if (meta) rootmeta = 1 } else others++ } inpkg = 0; own = 0; meta = 0; inmeta = 0 }
    { sub(/\r$/, "") }
    /^\[\[package\]\]$/ { close_pkg(); inpkg = 1; next }
    /^\[\[?[a-z]/ && !/^\[package\./ { close_pkg(); next }
    !inpkg { next }
    /^\[package\./ { inmeta = /^\[package\.metadata[].]/; if (inmeta) meta = 1; next }
    inmeta { next }
    /^name = "[^"]*"$/ { split($0, part, "\""); listed[part[2]] = 1; next }
    /^source = \{ (virtual|editable) = "\." \}$/ { own = 1 }
    {
      rest = $0
      while (match(rest, /\{ name = "[^"]*"/)) {
        split(substr(rest, RSTART, RLENGTH), part, "\""); wanted[part[2]] = 1
        rest = substr(rest, RSTART + RLENGTH)
      }
    }
    END {
      close_pkg()
      first = ""
      for (n in wanted) if (!(n in listed) && (first == "" || n < first)) first = n
      print others + 0, root + 0, rootmeta + 0, first
    }
  ' uv.lock) || { bad "uv.lock: cannot be read. Run uv lock and commit it"; return 0; }
  # shellcheck disable=SC2086 # three numbers and at most one package name from the awk above
  set -- $state
  others=$1 root=$2 rootmeta=$3 missing=${4:-}
  if [ -n "$missing" ]; then
    bad "uv.lock: a package depends on \"$missing\" but the lock has no entry for it (cut short or edited). Run uv lock and commit it"
    return 0
  fi
  if [ ! -f pyproject.toml ]; then
    [ "$others" -gt 0 ] || bad "uv.lock: it lists no package and there is no pyproject.toml. Run uv lock in the project folder, or delete the stray uv.lock"
    return 0
  fi
  pyproject_declares_deps pyproject.toml || return 0
  # uv always writes the entry of a [project], so a lock without it, or without its metadata, was cut before it.
  if [ "$others" -gt 0 ] && { [ "$rootmeta" -eq 1 ] || { [ "$root" -eq 0 ] && ! grep -q '^[[:space:]]*\[[[:space:]]*project[[:space:]]*\]' pyproject.toml; }; }; then return 0; fi
  bad "uv.lock: pyproject.toml declares dependencies but the lock does not list them (cut short or out of date). Run uv lock and commit it"
}

# --list-excludes: prints each minimumReleaseAgeExclude entry of pnpm-workspace.yaml, one per line, for the adopt step to record. Exits 1 and prints nothing to record when an entry or a placement cannot be held to the allow-list.
list_excludes() {
  local ws=pnpm-workspace.yaml scan kind val where rc=0 out=""
  for where in $(exclude_elsewhere); do
    echo "check-supply-chain: $where sets minimumReleaseAgeExclude; move the entries to $ws first" >&2
    rc=1
  done
  if [ -f "$ws" ] && grep -q "$cr" "$ws"; then
    echo "check-supply-chain: $ws has CRLF line endings, which the checks cannot read. Convert it to LF (dos2unix $ws) first" >&2
    rc=1
  elif [ -f "$ws" ]; then
    scan=$(ws_lines "$ws" | exclude_scan)
    while IFS="$tab" read -r kind val; do
      case "$kind" in
        E) out="$out$val$NL" ;;
        X) echo "check-supply-chain: $ws: $val" >&2; rc=1 ;;
      esac
    done <<EOF
$scan
EOF
  fi
  if [ "$rc" -eq 0 ]; then printf '%s' "$out"; fi
  return "$rc"
}

if [ "${1-}" = --list-excludes ]; then
  list_excludes
  exit $?
fi

pnpm_settings
registry_hosts
uv_lock_complete
python_hashes
frozen_installs
dependabot_cooldown

if [ "$bad_count" -ne 0 ]; then exit 1; fi
echo "check-supply-chain: ok"
