#!/usr/bin/env bash
# Human-run only: rewrites origin_hash in .claude/harness.json. An agent run would mask the drift the verifier catches.
# It changes only the hash inside each one-line entry, so the file keeps the shape tc-copy.sh wrote and that seeded-files.sh and gate-ratchet.sh read.
# A row for a retired seeded file (a name a release stopped seeding) whose file is gone is dropped, with its .claude/.harness-base copy and its .claude/seeded-paths.txt line, so verify-harness.sh does not report it MISSING. Any other missing file keeps its row: verify-harness.sh still reports it.
# A retired name whose file is present is never re-hashed or dropped here: it may be the user's own file, so it is not adopted as seeded.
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
# Retired seeded paths: the second column of skills/migrate/general/superseded-seeded.txt (test-harness-kit pins this list to it).
is_retired() {
  case "$1" in
    .claude/hooks/user-prompt-guard.js | .claude/hooks/post-edit-typecheck.sh | .claude/hooks/subagent-stop.sh | .claude/hooks/post-tool-failure.sh) return 0 ;;
  esac
  return 1
}
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$mf") || fail "cannot read $mf"
[ -n "$paths" ] || fail "$mf lists no seeded file in the one-line entry shape"
want=$(grep -o '"path":' "$mf" | wc -l) || true
have=$(printf '%s\n' "$paths" | wc -l)
[ "$((want))" -eq "$((have))" ] || fail "$mf holds $((want)) \"path\" keys but $((have)) entries in the one-line shape"
dir=$(dirname -- "$mf")
mapf=$(mktemp "$dir/harness.json.map.XXXXXX") || fail "cannot create a temporary file in $dir"
tmp=$(mktemp "$dir/harness.json.tmp.XXXXXX") || { rm -f -- "$mapf"; fail "cannot create a temporary file in $dir"; }
gone=$(mktemp "$dir/harness.json.gone.XXXXXX") || { rm -f -- "$mapf" "$tmp"; fail "cannot create a temporary file in $dir"; }
trap 'rm -f -- "$mapf" "$tmp" "$gone"' EXIT
# Compat guard= block (added by a migrate merge for a project test that reads the 7.x guard='<regex>' line): rewritten from verify-harness.sh --guard-line, which lists the guarded files once through gate-ratchet.sh. It runs before the re-hash, so the new bytes are blessed with the rest.
vh=.claude/verify-harness.sh
if [ -f "$vh" ] && [ ! -L "$vh" ] && grep -q '^# begin templatecentral compat guard=' "$vh"; then
  gl=$(bash "$vh" --guard-line) || fail "cannot derive the guard= line (bash $vh --guard-line failed, see above); $vh is unchanged"
  case "$gl" in "guard='"*"'") ;; *) fail "bash $vh --guard-line printed no guard= line; $vh is unchanged" ;; esac
  glt=$(mktemp "$dir/verify-harness.sh.tmp.XXXXXX") || fail "cannot create a temporary file in $dir"
  GL="$gl" awk 'index($0, "# begin templatecentral compat guard=") == 1 { print; print ENVIRON["GL"]; skip = 1; next } index($0, "# end templatecentral compat guard=") == 1 { skip = 0 } !skip { print }' "$vh" > "$glt" || { rm -f -- "$glt"; fail "rewriting the guard= block failed; $vh is unchanged"; }
  chmod --reference="$vh" "$glt" 2>/dev/null || chmod "$(stat -f %Lp "$vh" 2>/dev/null || stat -c %a "$vh")" "$glt" || { rm -f -- "$glt"; fail "cannot set the mode of the rewritten $vh"; }
  mv -- "$glt" "$vh"
fi
# Phase 1: rows of retired seeded files that are gone. They are dropped before the re-hash, because seeded-paths.txt is itself a hashed entry.
while IFS= read -r p; do
  case "/$p/" in
    //* | */../*) fail "the path $p in $mf is absolute or holds a .. segment" ;;
  esac
  if is_retired "$p" && [ ! -e "$p" ] && [ ! -L "$p" ]; then printf '%s\n' "$p" >> "$gone"; fi
done <<EOF_PATHS
$paths
EOF_PATHS
if [ -s "$gone" ]; then
  while IFS= read -r p; do
    [ ! -L ".claude/.harness-base/$p" ] || fail "the base copy .claude/.harness-base/$p is a symlink; remove it, then run this again"
    rm -f -- ".claude/.harness-base/$p" || fail "cannot remove .claude/.harness-base/$p"
  done < "$gone"
  cp -p -- "$mf" "$tmp"
  awk -F'\t' '
    FILENAME == ARGV[1] { d[$1] = 1; next }
    { L[++m] = $0; drop[m] = 0
      if (match($0, /"origin_hash": "[0-9a-f]*", "path": "/)) {
        rest = substr($0, RSTART + RLENGTH); q = substr(rest, 1, index(rest, "\"") - 1)
        if (q in d) drop[m] = 1
      } }
    END {
      for (i = 1; i <= m; i++) if (!drop[i]) K[++k] = L[i]
      for (i = 1; i <= k; i++) {
        line = K[i]
        if (i < k && line ~ /"origin_hash": "[0-9a-f]*", "path": "[^"]*" },$/ && K[i + 1] ~ /^  [}]/) sub(/,$/, "", line)
        print line
      }
    }' "$gone" "$mf" > "$tmp" || fail "dropping the retired rows from $mf failed"
  [ -s "$tmp" ] || fail "dropping the retired rows left $mf empty; $mf is unchanged"
  mv -- "$tmp" "$mf"
  sp=.claude/seeded-paths.txt
  if [ -f "$sp" ] && [ ! -L "$sp" ]; then
    cp -p -- "$sp" "$tmp"
    awk 'FILENAME == ARGV[1] { d[$0] = 1; next } !($0 in d)' "$gone" "$sp" > "$tmp" || fail "dropping the retired lines from $sp failed"
    mv -- "$tmp" "$sp"
  fi
  echo "dropped the rows of retired seeded files:$(tr '\n' ' ' < "$gone")"
  paths=$(sed -n 's/^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "\([^"]*\)" },\{0,1\}$/\1/p' "$mf") || fail "cannot read $mf"
  [ -n "$paths" ] || fail "$mf lists no seeded file in the one-line entry shape"
fi
n=0
while IFS= read -r p; do
  case "/$p/" in
    //* | */../*) fail "the path $p in $mf is absolute or holds a .. segment" ;;
  esac
  # A retired name that is present (or a link) is the user's own file: left as its row has it, never re-hashed.
  if is_retired "$p"; then continue; fi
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
