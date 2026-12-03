# shellcheck shell=bash
# Sourced by the seeded hooks (not run on its own): tc_read_stdin reads the hook payload into $input.
# Bounded: 64 KiB chunks, each waiting at most 5 s, so a hook started without a writer returns instead of hanging and a big payload is not cut by a slow pipe.
# A timed-out read returns above 128 on bash 4 and later; bash 3.2 returns 1, so the elapsed time decides there.
# A chunk read that returns status 0 but short means a raw NUL byte ended it, so the payload is incomplete. The C locale makes -n and ${#} count bytes on every bash.
# The whole read is capped at 60 s; TC_HOOK_INPUT_CAP_S (1 to 59) lowers the cap for tests and nothing raises it. Bash 3.2 (macOS) reads a few MiB per second,
# so a payload too big to arrive within the cap is reported incomplete, never passed on.
# Returns 0 with the whole payload in $input; returns 1 with TC_STDIN_ERR=incomplete (late, cut or over the cap) or TC_STDIN_ERR=nul. TC_STDIN_CAP holds the cap in seconds.
tc_read_stdin() {
  local _lcs=${LC_ALL+x} _lcv=${LC_ALL-} _t0=$SECONDS _c0 _rc _chunk
  TC_STDIN_CAP=60; TC_STDIN_ERR=''
  case "${TC_HOOK_INPUT_CAP_S-}" in [1-9] | [1-5][0-9]) TC_STDIN_CAP=$TC_HOOK_INPUT_CAP_S ;; esac
  LC_ALL=C; input=''
  while :; do
    _c0=$SECONDS; IFS= read -r -d '' -t 5 -n 65536 _chunk; _rc=$?; input+=$_chunk
    if [ "$_rc" -ne 0 ]; then { [ "$_rc" -gt 128 ] || [ $((SECONDS - _c0)) -ge 5 ]; } && TC_STDIN_ERR=incomplete; break; fi
    if [ ${#_chunk} -lt 65536 ]; then TC_STDIN_ERR=nul; break; fi
    if [ $((SECONDS - _t0)) -ge "$TC_STDIN_CAP" ]; then TC_STDIN_ERR=incomplete; break; fi
  done
  if [ -n "$_lcs" ]; then LC_ALL=$_lcv; else unset LC_ALL; fi
  [ -z "$TC_STDIN_ERR" ]
}
