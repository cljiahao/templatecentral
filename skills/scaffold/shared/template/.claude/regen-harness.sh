#!/usr/bin/env bash
# Human-run only: rewrites origin_hash in .claude/harness.json. An agent run would mask the drift the verifier catches.
# It changes only the hash inside each one-line entry, so the file keeps the shape tc-copy.sh wrote and that seeded-files.sh and gate-ratchet.sh read.
set -euo pipefail
export LC_ALL=C
mf=.claude/harness.json
# Exit 3 for a failure of the run, 2 for a manifest that is malformed (the status verify-harness.sh gives a bad manifest).
fail() {
  printf 'regen-harness: %s\n' "$1" >&2
  exit "${2:-3}"
}
[ -f "$mf" ] && [ ! -L "$mf" ] || fail "$mf is missing or not a regular file"
cr=$(printf '\r')
crc=0
grep -q "$cr" -- "$mf" || crc=$?
[ "$crc" -le 1 ] || fail "cannot read $mf"
[ "$crc" -ne 0 ] || fail "$mf has CRLF line endings (a Windows checkout); rewrite it with LF endings, then run this again: tr -d '\\r' < $mf > $mf.lf && mv $mf.lf $mf" 2
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$mf") || fail "cannot read $mf"
[ -n "$paths" ] || fail "$mf lists no seeded file in the one-line entry shape"
want=$(grep -o '"path":' "$mf" | wc -l) || true
have=$(printf '%s\n' "$paths" | wc -l)
[ "$((want))" -eq "$((have))" ] || fail "$mf holds $((want)) \"path\" keys but $((have)) entries in the one-line shape"
dir=$(dirname -- "$mf")
mapf=$(mktemp "$dir/harness.json.map.XXXXXX") || fail "cannot create a temporary file in $dir"
tmp=$(mktemp "$dir/harness.json.tmp.XXXXXX") || { rm -f -- "$mapf"; fail "cannot create a temporary file in $dir"; }
trap 'rm -f -- "$mapf" "$tmp"' EXIT
n=0
while IFS= read -r p; do
  case "/$p/" in
    //* | */../*) fail "the path $p in $mf is absolute or holds a .. segment" ;;
  esac
  [ -f "$p" ] && [ ! -L "$p" ] || continue
  printf '%s\t%s\n' "$p" "$(sha "$p")" >> "$mapf"
  n=$((n + 1))
done <<EOF_PATHS
$paths
EOF_PATHS
[ "$n" -gt 0 ] || fail "none of the files $mf lists exists here"
cp -p -- "$mf" "$tmp"
awk -F'\t' 'FILENAME == ARGV[1] { h[$1] = $2; next }
  match($0, /"origin_hash": "[0-9a-f]*", "path": "/) {
    rest = substr($0, RSTART + RLENGTH); p = substr(rest, 1, index(rest, "\"") - 1)
    if (p in h) $0 = substr($0, 1, RSTART - 1) "\"origin_hash\": \"" h[p] "\", \"path\": \"" p substr(rest, length(p) + 1)
  } { print }' "$mapf" "$mf" > "$tmp" || fail "re-hashing $mf failed"
[ -s "$tmp" ] && [ "$(wc -l < "$tmp")" -eq "$(wc -l < "$mf")" ] || fail "the re-hashed $mf does not have the lines of the original; $mf is unchanged"
mv -- "$tmp" "$mf"
echo "harness baseline regenerated"
