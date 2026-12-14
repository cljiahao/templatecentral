#!/usr/bin/env bash
# Self-test for scripts/parallel-cases.sh (run as a case of scripts/check-versions.test.sh) with small synthetic pools: output order, exit codes, input checks, and
# that an interrupted run leaves no scratch folders and no live workers.
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
W=$(mktemp -d "${TMPDIR:-/tmp}/pctest.XXXXXX") || exit 1
export TMPDIR="$W/tmp"; mkdir -p "$TMPDIR"
# shellcheck disable=SC2317,SC2329  # runs only through the EXIT trap, which shellcheck does not follow
cleanup() { local f; for f in "$W"/pids/*; do [ -e "$f" ] && kill -KILL "$(cat "$f")" 2>/dev/null; done; rm -rf "$W"; }
trap cleanup EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
alive() { local f n=0; for f in "$W"/pids/*; do [ -e "$f" ] && kill -0 "$(cat "$f")" 2>/dev/null && n=$((n + 1)); done; echo "$n"; }
left() { find "$TMPDIR" -maxdepth 1 \( -name 'pc.*' -o -name 'pcc.*' -o -name 'drvtmp.*' \) | wc -l | tr -d ' '; }
waitfor() { local i=0; while [ "$i" -lt 100 ]; do [ "$(find "$W/pids" -type f 2>/dev/null | wc -l | tr -d ' ')" -ge "$1" ] && return 0; sleep 0.1; i=$((i + 1)); done; return 1; }
reset() { rm -rf "$W/pids"; mkdir -p "$W/pids"; rm -f "$W/exit-trap"; }

# worker: records its pid and the pid of a grandchild it starts, then sleeps; killing only the worker would leave the grandchild
cat >"$W/worker.sh" <<'WEOF'
sleep 40 & echo $! >"$1/pids/$2.child"
echo $$ >"$1/pids/$2.self"
wait
WEOF

# stubborn worker: ignores TERM and starts a child that ignores it too; only KILL stops the group
cat >"$W/stubborn.sh" <<'WEOF'
bash -c 'trap "" TERM; sleep 41 & echo $! >"$1/pids/$2.child"; echo $$ >"$1/pids/$2.self"; while :; do sleep 1; done' _ "$1" "$2"
WEOF

# 1. pool: every case runs, output keeps start order, a failing case fails the run and is named
cat >"$W/pool.sh" <<'EOF2'
source "$1/scripts/parallel-cases.sh"
pc_init || exit 2
pc_run slow bash -c 'sleep 0.5; echo out-slow'
pc_run fast bash -c 'echo out-fast'
pc_run bad bash -c 'echo out-bad; exit 3'
pc_finish
echo "total=$PC_TOTAL failed=$PC_FAILED"
[[ $PC_FAILED -eq 0 ]]
EOF2
out=$(PC_JOBS=3 bash "$W/pool.sh" "$HERE/.."); rc=$?
check "pool: a failing case fails the run" 1 "$rc"
check "pool: output follows start order and every case ran" "out-slow|out-fast|out-bad|case failed (exit 3): bad|total=3 failed=1" "$(echo "$out" | tr '\n' '|' | sed 's/|$//')"
out=$(PC_JOBS=1 bash "$W/pool.sh" "$HERE/.."); check "pool: one job gives the same output" "out-slow|out-fast|out-bad|case failed (exit 3): bad|total=3 failed=1" "$(echo "$out" | tr '\n' '|' | sed 's/|$//')"
check "pool: a finished run leaves no scratch folder" 0 "$(left)"

# 2. input checks
for v in 0 abc -1; do
  out=$(PC_JOBS="$v" bash "$W/pool.sh" "$HERE/.." 2>&1); rc=$?
  check "PC_JOBS='$v' is refused with exit 2" 2 "$rc"
  case "$out" in *"PC_JOBS must be a whole number"*) echo "ok   PC_JOBS='$v' names the problem" ;; *) echo "FAIL PC_JOBS='$v' gave no message: $out"; fail=1 ;; esac
done
cat >"$W/empty.sh" <<'EOF2'
source "$1/scripts/parallel-cases.sh"
pc_init || exit 2
pc_finish
[[ $PC_FAILED -eq 0 ]]
EOF2
bash "$W/empty.sh" "$HERE/.." >/dev/null 2>&1; check "a run with no case fails" 1 $?

# 3. interrupt a pool: no worker, no grandchild, no scratch folder, non-zero exit, and the caller's own EXIT trap still ran
interrupt_pool() { # <signal> [worker script, default worker.sh] [label suffix]
  local wk=${2:-worker.sh} lab="${3:-}" nproc=6
  [ "$wk" = worker.sh ] || nproc=2
  reset
  cat >"$W/int.sh" <<'EOF2'
source "$1/scripts/parallel-cases.sh"
D=$(mktemp -d "$TMPDIR/drvtmp.XXXXXX"); MARK="$2/exit-trap"; trap 'rm -rf "$D"; : >"$MARK"; echo '"'"'quoted'"'"' >/dev/null' EXIT
pc_init || exit 2
for i in $(seq 1 "$3"); do pc_run "case $i" bash "$2/$4" "$2" "$i"; done
pc_finish
EOF2
  set -m # the driver keeps the default INT (a job started with & otherwise ignores it), as a foreground Ctrl-C would
  PC_JOBS=3 bash "$W/int.sh" "$HERE/.." "$W" "$nproc" "$wk" >/dev/null 2>&1 &
  local pid=$!
  set +m
  waitfor $(( (nproc < 3 ? nproc : 3) * 2 )) || echo "(workers slow to start)"
  kill -"$1" "$pid"; wait "$pid"; local rc=$?
  sleep 0.3
  if [ "$rc" -ne 0 ]; then echo "ok   $1 on a pool$lab: exits non-zero ($rc)"; else echo "FAIL $1 on a pool$lab: exit $rc"; fail=1; fi
  check "$1 on a pool$lab: no worker or grandchild alive" 0 "$(alive)"
  check "$1 on a pool$lab: no scratch folder left" 0 "$(left)"
  check "$1 on a pool$lab: the caller's EXIT trap still ran" yes "$([ -e "$W/exit-trap" ] && echo yes || echo no)"
}
interrupt_pool TERM
interrupt_pool HUP
interrupt_pool INT
interrupt_pool TERM stubborn.sh " (workers ignoring TERM)"

# 4. interrupt a chunked script
interrupt_chunked() { # <worker script> <label suffix> <pids expected>
  reset
  cat >"$W/chunked.sh" <<EOF2
#!/usr/bin/env bash
HERE=\${PC_SCRIPT_DIR:-\$(cd "\$(dirname "\$0")" && pwd)}
source "\$REPO/scripts/parallel-cases.sh"
pc_chunked
T=\$(mktemp -d "\$TMPDIR/drvtmp.XXXXXX"); trap 'rm -rf "\$T"' EXIT
#@pc-preamble-end
bash "\$W/$1" "\$W" a
#@pc-chunk
bash "\$W/$1" "\$W" b
#@pc-chunk
bash "\$W/$1" "\$W" c
#@pc-footer
exit 0
EOF2
  export REPO="$HERE/.." W
  set -m
  PC_JOBS=3 bash "$W/chunked.sh" >/dev/null 2>&1 &
  local pid=$!
  set +m
  waitfor "$3" || echo "(workers slow to start)"
  kill -TERM "$pid"; wait "$pid"; local rc=$?
  sleep 0.3
  if [ "$rc" -ne 0 ]; then echo "ok   TERM on a chunked script$2: exits non-zero ($rc)"; else echo "FAIL TERM on a chunked script$2: exit $rc"; fail=1; fi
  check "TERM on a chunked script$2: no worker or grandchild alive" 0 "$(alive)"
  check "TERM on a chunked script$2: no scratch folder left (pc, pcc, the pieces' own temp dirs)" 0 "$(left)"
}
interrupt_chunked worker.sh "" 6
interrupt_chunked stubborn.sh " (workers ignoring TERM)" 6

exit $fail
