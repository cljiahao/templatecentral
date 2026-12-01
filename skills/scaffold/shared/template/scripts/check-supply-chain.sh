#!/usr/bin/env bash
# Supply-chain gate: install hardening, lockfile registry hosts, hashed Python lockfile, Dependabot cooldown.
# Reads config and lockfiles only: no network, no .env. Usage: bash scripts/check-supply-chain.sh
# Install commands checked: pnpm install, pip/uv pip install -r requirements.txt, uv sync. npm and yarn installs are not checked; the project uses pnpm.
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

# File lines with quotes around a top-level key removed, so a quoted key reads like a plain one.
ws_lines() {
  sed -E "s/^[\"']([A-Za-z]+)[\"'][[:space:]]*:/\1:/" "$1"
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

# Top-level lines of pnpm-workspace.yaml (quote-normalised, on stdin) that are not one plain "Key:" line. A key written with a YAML escape, a complex "? " key, a "<<:" merge key, a second document or any other top-level shape the checks cannot read as a plain key could hide minimumReleaseAgeExclude from them, so each is printed as "N<TAB>line" and refused. Comments, blank lines, indented lines, a "- " list item and one leading "---" are normal. The awk reads to the end.
top_key_scan() {
  awk '
    { sub(/\r$/, "") }
    /^[ \t]*(#.*)?$/ { next }
    /^[ \t]/ { seen = 1; next }
    /^---[ \t]*$/ && !seen { seen = 1; next }
    /^-([ \t]|$)/ { seen = 1; next }
    /^[A-Za-z]+:([ \t]|$)/ { seen = 1; next }
    { seen = 1; print NR "\t" $0 }
  '
}

# The one exact-name shape an exclude entry or an allow-list line may have: a name, a scoped name, or either with @MAJOR.MINOR.PATCH. No wildcard, range or tag.
exact_name_re='^(@[A-Za-z0-9][A-Za-z0-9._~-]*/)?[A-Za-z0-9][A-Za-z0-9._~-]*(@[0-9]+[.][0-9]+[.][0-9]+([-+][A-Za-z0-9.+-]+)?)?$'

# Entries of the top-level minimumReleaseAgeExclude list of pnpm-workspace.yaml, from the quote-normalised lines on stdin. Prints "E<TAB>entry" for an entry that is one exact name and "X<TAB>reason" for anything else: a wildcard, a version range, a value form it cannot read, or a mention of the key outside the one top-level key. The awk reads to the end.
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
      tmp = line; occ += gsub(/[Mm]inimum-?[Rr]elease-?[Aa]ge-?[Ee]xclude/, "", tmp)
      if (line ~ /^minimumReleaseAgeExclude:/) {
        inlist = 0; keys++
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
    END {
      if (pending) print "X\tminimumReleaseAgeExclude has no entries (write [] or remove the key)"
      if (keys > 1) print "X\tminimumReleaseAgeExclude is set more than once"
      if (occ != keys) print "X\tminimumReleaseAgeExclude appears outside one top-level key, in a form the check cannot read"
    }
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

# minimumReleaseAgeExclude skips the cooldown for the listed packages. Every entry in pnpm-workspace.yaml must be one exact name that .claude/release-age-exclude.txt lists. A fresh scaffold lists none, so any entry is refused there; the adopt step records the entries a project already had. The key in package.json or .npmrc is refused: move it to the workspace file.
release_age_exclude() {
  local ws=$1 wsl=$2 list=.claude/release-age-exclude.txt scan allowed kind val
  if [ -f package.json ] && grep -qiE 'minimum-?release-?age-?exclude' package.json; then
    bad "package.json sets minimumReleaseAgeExclude, which the check cannot hold to $list. Move the entries to $ws and run the adopt step again, or remove them."
  fi
  if [ -f .npmrc ] && awk '$0 !~ /^[ \t]*[#;]/ && tolower($0) ~ /minimum[-_]?release[-_]?age[-_]?exclude/ { hit = 1 } END { exit !hit }' .npmrc; then
    bad ".npmrc sets minimum-release-age-exclude, which the check cannot hold to $list. Move the entries to $ws and run the adopt step again, or remove them."
  fi
  scan=$(printf '%s\n' "$wsl" | exclude_scan)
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
  local ws=pnpm-workspace.yaml v wsl tk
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
  wsl=$(ws_lines "$ws") || {
    bad "$ws cannot be read."
    return 0
  }
  tk=$(printf '%s\n' "$wsl" | top_key_scan)
  if [ -n "$tk" ]; then
    tk=${tk%%"$NL"*}
    bad "$ws line ${tk%%"$tab"*}: the top-level key \"${tk#*"$tab"}\" is refused. Only plain letter keys (A-Z, a-z) followed directly by a colon are accepted at the top level, because an escaped, complex '? ', merge '<<:' or second-document key can hide minimumReleaseAgeExclude from this check. Write the key as plain letters."
  fi
  v=$(yaml_value "$ws" minimumReleaseAge)
  v=${v%\"}
  v=${v#\"}
  case "$v" in
    '' | *[!0-9]*) bad "$ws needs 'minimumReleaseAge: <minutes>' (a number). Add 'minimumReleaseAge: 10080' to wait 7 days before installing a new release." ;;
    *) if [ "$v" -lt 1440 ]; then bad "$ws sets minimumReleaseAge to $v minutes; the floor is 1440 (1 day). Restore 'minimumReleaseAge: 10080'."; fi ;;
  esac
  release_age_exclude "$ws" "$wsl"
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

# pnpm lockfile scan. Mode lines prints every line that can name a host; mode bad prints "LINE: clause" for each line it cannot classify.
# Only the value of a deprecated: key at exactly 4 spaces inside the one top-level packages: section, and only a plain, quoted or block scalar, is prose and skipped. Every other line is scanned, so an anchor or alias is scanned where it is defined.
# A scanned line that ends inside a flow collection or a quote could swallow the next lines, and a backslash escape can hide a :// from the host scan, so the file is refused and nothing after it is skipped.
lock_scan() {
  awk -v mode="$1" '
    function indent(s,   n) { n = match(s, /[^ ]/); return n ? n - 1 : length(s) }
    function quoted(v, q,   i, n, ch, rest) {
      n = length(v); i = 2
      while (i <= n) {
        ch = substr(v, i, 1)
        if (q == "\"" && ch == "\\") { i += 2; continue }
        if (ch == q) {
          if (q == "\047" && substr(v, i + 1, 1) == q) { i += 2; continue }
          break
        }
        i++
      }
      if (i > n) return "an unterminated quoted string"
      rest = substr(v, i + 1)
      if (rest ~ /^[ \t]*(#.*)?$/) return ""
      return "text after the closing quote"
    }
    function classify(v,   c) {
      if (v == "") return "an empty value, so a nested mapping"
      c = substr(v, 1, 1)
      if (c == "\"" || c == "\047") return quoted(v, c)
      if (c == "|" || c == ">") {
        if (v ~ /^[|>][-+0-9]*[ \t]*(#.*)?$/) { inblock = 1; return "" }
        return "an unreadable block scalar header"
      }
      if (v ~ /^[&*!%@`{}\[\]?,#]/ || v ~ /^<</ || v ~ /^- /) return "an anchor, alias, tag, merge key or flow collection"
      if (v ~ /:([ \t]|$)/) return "a mapping"
      return ""
    }
    # True when the line ends inside a flow collection, inside a quote, or on a backslash.
    function openend(s,   i, n, ch, prev, q, depth) {
      n = length(s); q = ""; depth = 0; prev = " "
      for (i = 1; i <= n; i++) {
        ch = substr(s, i, 1)
        if (q != "") {
          if (q == "\"" && ch == "\\") { i++; prev = "x"; continue }
          if (ch == q) {
            if (q == "\047" && substr(s, i + 1, 1) == q) { i++; prev = "x"; continue }
            q = ""
          }
        } else if (ch == "#" && (prev == " " || prev == "\t")) {
          break
        } else if ((ch == "\"" || ch == "\047") && prev ~ /[ \t{\[,:]/) {
          q = ch
        } else if (ch == "{" || ch == "[") {
          depth++
        } else if ((ch == "}" || ch == "]") && depth > 0) {
          depth--
        }
        prev = ch
      }
      return q != "" || depth > 0 || s ~ /\\[ \t]*$/
    }
    NR == 1 { sub(/^\357\273\277/, "") }
    { sub(/\r$/, "") }
    !noskip && inblock { if ($0 ~ /^[ \t]*$/ || indent($0) > 4) next; inblock = 0 }
    !noskip && /^[ \t]*#/ { next }
    # Document layout. pnpm writes the lockfile as two YAML documents: a leading --- line, the packageManagerDependencies document, one more --- line, then the project lockfile. Both are scanned by every rule here. Only that layout is accepted: a leading --- and at most one more. Any other --- or ... line at column 0, or a third document, is refused. An indented --- is ordinary text, not a marker.
    !noskip && /^(---|\.\.\.)/ {
      if ($0 == "---" && !started) { lead = 1; docs = 1; started = 1; next }
      if ($0 == "---" && lead && docs == 1) { docs = 2; sec = "o"; seen = 0; inblock = 0; next }
      noskip = 1
      if (mode == "bad") print NR ": a document layout the check cannot read (only a leading --- and one more --- line, as pnpm writes, are accepted)"
      next
    }
    $0 !~ /^[ \t]*$/ { started = 1 }
    /^[^ \t]/ {
      sec = ($0 ~ /^packages:[ \t]*$/) ? "p" : "o"
      if (sec == "p" && ++seen > 1) {
        noskip = 1
        if (mode == "bad") print NR ": a second top-level packages: key"
      }
    }
    !noskip && sec == "p" && $0 ~ /^    ["\047]?deprecated["\047]?[ ]*:/ {
      v = $0
      sub(/^    ["\047]?deprecated["\047]?[ ]*:/, "", v)
      sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v)
      why = classify(v)
      if (why == "") { next }
      inblock = 0
      if (mode == "bad") print NR ": a deprecated: value that is " why
    }
    openend($0) || $0 ~ /\\/ {
      noskip = 1
      if (mode == "bad") print NR ": a line with an open flow collection, an open quote or a backslash"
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
  local allow=.claude/registry-hosts.txt f host hosts line unclassified allow_hosts=""
  if [ -f "$allow" ]; then allow_hosts=$(grep -vE '^[[:space:]]*(#|$)' "$allow" | tr '[:upper:]' '[:lower:]'); fi
  for f in pnpm-lock.yaml uv.lock requirements*.txt; do
    if [ ! -f "$f" ]; then continue; fi
    if [ "$f" = pnpm-lock.yaml ]; then
      unclassified=$(lock_scan bad "$f")
      while IFS= read -r line; do
        if [ -z "$line" ]; then continue; fi
        case "${line#*: }" in
          "a document layout"*) bad "$f:${line%%:*} has ${line#*: }, so a package entry could hide from the scan and the lockfile is refused. Regenerate it with the pinned pnpm (pnpm install) instead of editing it by hand." ;;
          *) bad "$f:${line%%:*} has ${line#*: }, which the check cannot read as a deprecation message, so a registry host could hide in it and the lockfile is refused. A plain, quoted or block-scalar deprecated: message is fine." ;;
        esac
      done <<EOF
$unclassified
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

# --list-excludes: prints each minimumReleaseAgeExclude entry of pnpm-workspace.yaml, one per line, for the adopt step to record. Exits 1 and prints nothing to record when an entry or a placement cannot be held to the allow-list.
list_excludes() {
  local ws=pnpm-workspace.yaml scan tk kind val rc=0 out=""
  if [ -f package.json ] && grep -qiE 'minimum-?release-?age-?exclude' package.json; then
    echo "check-supply-chain: package.json sets minimumReleaseAgeExclude; move the entries to $ws first" >&2
    rc=1
  fi
  if [ -f .npmrc ] && awk '$0 !~ /^[ \t]*[#;]/ && tolower($0) ~ /minimum[-_]?release[-_]?age[-_]?exclude/ { hit = 1 } END { exit !hit }' .npmrc; then
    echo "check-supply-chain: .npmrc sets minimum-release-age-exclude; move the entries to $ws first" >&2
    rc=1
  fi
  if [ -f "$ws" ] && grep -q "$cr" "$ws"; then
    echo "check-supply-chain: $ws has CRLF line endings, which the checks cannot read. Convert it to LF (dos2unix $ws) first" >&2
    rc=1
  elif [ -f "$ws" ]; then
    tk=$(ws_lines "$ws" | top_key_scan)
    if [ -n "$tk" ]; then
      tk=${tk%%"$NL"*}
      echo "check-supply-chain: $ws line ${tk%%"$tab"*}: the top-level key \"${tk#*"$tab"}\" is refused; only plain letter keys followed directly by a colon are accepted, so its exclude entries cannot be read" >&2
      rc=1
    fi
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
python_hashes
frozen_installs
dependabot_cooldown

if [ "$bad_count" -ne 0 ]; then exit 1; fi
echo "check-supply-chain: ok"
