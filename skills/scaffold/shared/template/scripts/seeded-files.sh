#!/usr/bin/env bash
# Lists the seeded harness files that the project's own lint and the test budget skip; a file counts only while its bytes match the hash in .claude/harness.json.
# Usage: seeded-files.sh list [dir] | mirror [dir] | filter [file...] | run <command...> -- [file...]
# mirror prints the copies under .claude/.harness-base/ that still match the recorded hash of a listed seeded path, one path per line; list prints one path per line; filter prints the arguments that are not seeded; run starts the command on the files that are not seeded; it refuses with exit 2 when no path follows the double dash, and exits 0 only when every path given is a hash-verified seeded file.
# A path is exempt only if the manifest hash matches AND it is in .claude/seeded-paths.txt, the exact paths the plugin ships, written at seed time and frozen by the ratchet: an entry the project author adds for any other path is never exempt.
# A path outside scripts/<name>, .lefthook/ and .claude/ is never exempt either. A missing manifest or path list exempts nothing; an unreadable manifest, a duplicate manifest path or an unreadable list exits 2.
set -euo pipefail
export LC_ALL=C
NL='
'

die() {
  printf 'seeded-files: %s\n' "$1" >&2
  exit 2
}

# Prints the exempt paths of the manifest in the folder $1, one per line; with a prefix $2 the file read and printed is that prefix plus the path.
seeded_list() {
  local dir=$1 pre=${2:-} mf flat entries h p i=0 n hashes line pl allow dups
  local paths=() files=() wants=()
  mf="$dir/.claude/harness.json"
  pl="$dir/.claude/seeded-paths.txt"
  if [ ! -e "$mf" ] && [ ! -L "$mf" ]; then return 0; fi
  if [ ! -f "$mf" ] || [ -L "$mf" ]; then die "$mf is not a regular file"; fi
  # Any JSON layout is read: the file is flattened to one line, then origin_hash and path are read from each innermost object, in either key order and never across a brace; an older manifest is often pretty-printed.
  flat=$(tr -d '\r\n' < "$mf") || die "cannot read $mf"
  entries=$(printf '%s' "$flat" | grep -o '{[^{}]*}' | sed -n 's/.*"origin_hash"[[:space:]]*:[[:space:]]*"\([0-9a-f]*\)".*/\1 &/p' | sed -n 's/^\([0-9a-f]*\) .*"path"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1 \2/p' || true)
  [ -n "$entries" ] || die "$mf lists no seeded file (an entry is a path with its origin_hash)"
  dups=$(printf '%s\n' "$entries" | cut -d' ' -f2- | sort | uniq -d) || die "cannot check $mf for duplicate paths"
  [ -z "$dups" ] || die "$mf lists ${dups%%"$NL"*} twice"
  if [ ! -e "$pl" ] && [ ! -L "$pl" ]; then return 0; fi
  if [ ! -f "$pl" ] || [ -L "$pl" ]; then die "$pl is not a regular file"; fi
  allow=$(tr -d '\r' < "$pl") || die "cannot read $pl"
  allow="$NL$allow$NL"
  while IFS=' ' read -r h p; do
    case "$p" in
      /* | *..* | *"$NL"*) continue ;;
      scripts/*/*) continue ;;
      scripts/* | .lefthook/* | .claude/*) ;;
      *) continue ;;
    esac
    case "$allow" in *"$NL$p$NL"*) ;; *) continue ;; esac
    if [ ! -f "$dir/$pre$p" ] || [ -L "$dir/$pre$p" ]; then continue; fi
    paths+=("$pre$p")
    files+=("$pre$p")
    wants+=("$h")
  done <<SEEDED_LIST
$entries
SEEDED_LIST
  n=${#paths[@]}
  if [ "$n" -eq 0 ]; then return 0; fi
  if command -v shasum > /dev/null 2>&1; then
    hashes=$(cd "$dir" && shasum -a 256 -- "${files[@]}") || die "cannot hash the seeded files in $dir"
  else
    hashes=$(cd "$dir" && sha256sum -- "${files[@]}") || die "cannot hash the seeded files in $dir"
  fi
  while IFS= read -r line; do
    h=${line%% *}
    h=${h#\\}
    if [ "$i" -lt "$n" ] && [ "$h" = "${wants[$i]}" ]; then printf '%s\n' "${paths[$i]}"; fi
    i=$((i + 1))
  done <<SEEDED_HASHES
$hashes
SEEDED_HASHES
  [ "$i" -eq "$n" ] || die "the hasher returned $i lines for $n files"
}

# Prints the arguments that are not seeded files, one per line, comparing without a leading ./.
unseeded() {
  local list seeded a b
  list=$(seeded_list .) || exit 2
  seeded="$NL$list$NL"
  for a in "$@"; do
    b=${a#./}
    case "$seeded" in *"$NL$b$NL"*) continue ;; esac
    printf '%s\n' "$a"
  done
}

cmd=${1:-}
[ $# -eq 0 ] || shift
case "$cmd" in
  list) seeded_list "${1:-.}" ;;
  mirror) seeded_list "${1:-.}" .claude/.harness-base/ ;;
  filter) unseeded "$@" ;;
  run)
    cmdv=()
    while [ $# -gt 0 ] && [ "$1" != "--" ]; do
      cmdv+=("$1")
      shift
    done
    [ $# -gt 0 ] || die "run wants a -- between the command and the files"
    shift
    [ "${#cmdv[@]}" -gt 0 ] || die "run wants a command before --"
    [ $# -gt 0 ] || die "run wants at least one path after --; no path would run nothing and pass the gate"
    left=()
    list=$(seeded_list .) || exit 2
    seeded="$NL$list$NL"
    for a in "$@"; do
      b=${a#./}
      case "$seeded" in *"$NL$b$NL"*) continue ;; esac
      left+=("$a")
    done
    [ "${#left[@]}" -gt 0 ] || exit 0
    exec "${cmdv[@]}" "${left[@]}"
    ;;
  *) die "usage: seeded-files.sh list [dir] | mirror [dir] | filter [file...] | run <command...> -- [file...]" ;;
esac
