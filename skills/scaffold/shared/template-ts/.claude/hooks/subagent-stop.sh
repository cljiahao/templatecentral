#!/usr/bin/env bash
# SubagentStop — type-gate a subagent's uncommitted TS changes so it can't hand back broken code.
cd "${CLAUDE_PROJECT_DIR:-.}" 2>/dev/null || exit 0
# Bounded stdin: read in 64 KiB chunks, each waiting at most 5 s, so a hook started without a writer exits instead of hanging and a big payload is not cut by a slow pipe.
# A timed-out read returns above 128 on bash 4 and later; bash 3.2 returns 1, so the elapsed time decides there.
# A chunk read that returns status 0 but short means a raw NUL byte ended it, so the payload is incomplete. The C locale makes -n and ${#} count bytes on every bash.
_lcs=${LC_ALL+x}; _lcv=${LC_ALL-}; LC_ALL=C; input=''; _t0=$SECONDS
while :; do
  _c0=$SECONDS; IFS= read -r -d '' -t 5 -n 65536 _chunk; _rc=$?; input+=$_chunk
  if [ "$_rc" -ne 0 ]; then { [ "$_rc" -gt 128 ] || [ $((SECONDS - _c0)) -ge 5 ]; } && exit 0; break; fi
  [ ${#_chunk} -lt 65536 ] && exit 0
  [ $((SECONDS - _t0)) -ge 60 ] && exit 0
done
if [ -n "$_lcs" ]; then LC_ALL=$_lcv; else unset LC_ALL; fi
meta=$(printf '%s' "$input" | node -e "let b='';process.stdin.on('data',c=>b+=c);process.stdin.on('end',()=>{try{const d=JSON.parse(b||'{}');process.stdout.write((d.stop_hook_active===true?'true':'false')+' '+String(d.agent_type||''))}catch(e){process.stdout.write('false ')}})" 2>/dev/null)
# Already re-running after a block: do not loop.
[ "${meta%% *}" = "true" ] && exit 0
# Read-only built-in agents never edit.
case "${meta#* }" in Explore|Plan) exit 0 ;; esac
command -v pnpm >/dev/null 2>&1 || exit 0
git rev-parse --is-inside-work-tree >/dev/null 2>&1 || exit 0
changed=$( { git diff --name-only HEAD; git diff --cached --name-only; git ls-files --others --exclude-standard; } 2>/dev/null | grep -E '\.(ts|tsx|mts|cts)$' | head -1)
[ -n "$changed" ] || exit 0
pnpm exec tsc --version >/dev/null 2>&1 || exit 0
OUTPUT=$(pnpm exec tsc --noEmit --incremental 2>&1); EC=$?
# cap <chars>: lines cut to 200 chars; over budget keeps the first lines and the last ones (a runner's summary), with the dropped count between.
cap() { LC_ALL=C awk -v cap="$1" 'function ucut(s, n) { if (length(s) <= n) return s; s = substr(s, 1, n); sub(/[\300-\337]$/, "", s); sub(/[\340-\357][\200-\277]?$/, "", s); sub(/[\360-\367]([\200-\277]([\200-\277])?)?$/, "", s); return s } { L[NR] = ucut($0, 200); T += length(L[NR]) + 1 } END { if (T <= cap) { for (i = 1; i <= NR; i++) print L[i]; exit } room = cap - 40; hb = int(room / 2); for (h = 0; h < NR && hl + length(L[h + 1]) + 1 <= hb; h++) hl += length(L[h + 1]) + 1; for (t = 0; NR - t > h && tl + length(L[NR - t]) + 1 <= room - hl; t++) tl += length(L[NR - t]) + 1; for (i = 1; i <= h; i++) print L[i]; printf "... %d more lines not shown\n", NR - h - t; for (i = NR - t + 1; i <= NR; i++) print L[i] }'; }
if [ "$EC" -ne 0 ]; then printf '%s\n' "$OUTPUT" | cap 1900 >&2; exit 2; fi
exit 0
