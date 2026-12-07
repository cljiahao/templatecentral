#!/usr/bin/env bash
# strip-stack-blocks.sh — writes one template file for one stack, keeping the blocks that name the stack.
#
# Usage: bash strip-stack-blocks.sh <stack> <file>      (output on stdout)
#   A block opens with a line `# tc-only: <stack> [<stack> ...]` and closes with `# tc-end`.
#   Both forms are exact (leading whitespace allowed; one space after `#` and after the colon; no trailing text).
#   Blocks may not nest. The block's lines are kept when <stack> is named and dropped otherwise.
#   The marker lines themselves are never written. A file with no marker line passes through unchanged.
#   Any other line that starts with `#` then `tc-only` or `tc-end` (spacing variants, a missing colon,
#   trailing text) is rejected, never passed through. An unknown stack name, an unclosed block, a stray
#   `# tc-end`, a nested block, or a malformed marker exits 2 and writes a message to stderr; nothing is
#   written to stdout. The caller then writes nothing for that file.
# Used by tc-copy.sh; its precheck runs the same call before any file is written.
[ -n "${BASH_VERSION-}" ] || { echo "strip-stack-blocks.sh: run with bash" >&2; exit 1; }
[ $# -eq 2 ] || { echo "strip-stack-blocks.sh: want <stack> <file>" >&2; exit 2; }
stack=$1
file=$2
case "$stack" in nestjs | nextjs | vite-react | fastapi) ;; *) echo "strip-stack-blocks.sh: unknown stack '$stack'" >&2; exit 2 ;; esac
[ -f "$file" ] && [ -r "$file" ] || { echo "strip-stack-blocks.sh: cannot read $file" >&2; exit 2; }
awk -v stack="$stack" -v file="$file" '
  BEGIN { open = 0; keep = 1; bad = 0 }
  function fail(msg) { printf "strip-stack-blocks.sh: %s:%d: %s\n", file, NR, msg > "/dev/stderr"; bad = 1; exit 2 }
  /^[[:space:]]*#[[:space:]]*tc-(only|end)/ {
    if ($0 ~ /^[[:space:]]*# tc-only: [a-z-]+( [a-z-]+)*$/) {
      if (open) fail("a tc-only block opens inside another block")
      names = $0
      sub(/^[[:space:]]*# tc-only: /, "", names)
      n = split(names, arr, " ")
      want = 0
      for (i = 1; i <= n; i++) {
        if (arr[i] != "nestjs" && arr[i] != "nextjs" && arr[i] != "vite-react" && arr[i] != "fastapi") fail("tc-only names unknown stack '\''" arr[i] "'\''")
        if (arr[i] == stack) want = 1
      }
      open = 1; keep = want; next
    }
    if ($0 ~ /^[[:space:]]*# tc-end$/) {
      if (!open) fail("tc-end with no open tc-only block")
      open = 0; keep = 1; next
    }
    fail("malformed tc marker (want exactly # tc-only: <stack> ... or # tc-end)")
  }
  keep { out = out $0 "\n" }
  END {
    if (bad) exit 2
    if (open) { printf "strip-stack-blocks.sh: %s: a tc-only block is never closed with # tc-end\n", file > "/dev/stderr"; exit 2 }
    printf "%s", out
  }
' "$file"
