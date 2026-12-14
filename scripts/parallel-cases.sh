#!/usr/bin/env bash
# scripts/parallel-cases.sh — run independent test cases side by side. Source it; do not run it.
#
#   pc_init                 create the scratch folder for the cases' output (call once, before pc_run)
#   pc_run <name> <cmd...>  start <cmd...> in the background, output and exit code kept per case;
#                           waits first while PC_JOBS cases are already running
#   pc_finish               wait for every case, print each case's output in the order the cases were
#                           started, set PC_TOTAL and PC_FAILED (a case fails on any non-zero exit)
#
# Every case runs; none is skipped on another's failure. The caller owns the exit code:
#   pc_finish; [[ $PC_FAILED -eq 0 ]]
#
# For a long script of top-level steps that share no state across a marked boundary, split it instead:
#   pc_chunked              first line after sourcing this file; in the driver it cuts the calling script at
#                           its markers, runs each piece as its own bash process and exits with the result
#   #@pc-preamble-end       last line every piece shares (the fixtures and helper functions)
#   #@pc-chunk              start of one independent piece; the first piece starts after the preamble
#   #@pc-chunk-serial       like #@pc-chunk, but the piece runs alone after the others end (timing-sensitive cases);
#                           its output follows the pooled pieces'
#   #@pc-footer             first line of the closing lines every piece ends with (see pc_child_end)
#   pc_child_end <label> <pass> <fail>   closing line of a piece: reports its counts, exits 1 on a failure
# A piece gets its own fixtures and its own temp dir, so it must not read what another piece built.
# The pieces' output joins in file order, and the counts are summed into one `<label>: P passed, F failed` line.
# A script that prints `ok`/`FAIL` lines and no counts sets PC_COUNT_LABEL=<name> before pc_chunked: those lines are counted.
# PC_SCRIPT_DIR is the original script's folder: use it where the script finds its own path.
#
# PC_JOBS defaults to the CPU count (the 4-vCPU runner gives 4); PC_JOBS=1 runs the cases one at a
# time in the same order, which is the serial baseline. A value that is not a whole number of 1 or more is refused (exit 2).
# Portable to bash 3.2 (no `wait -n`).
#
# Interrupts: the first pc_init (or pc_chunked) installs traps. Each worker runs in its own process group; on INT, TERM,
# HUP or any exit the helper sends TERM to every running group (KILL after a short grace), waits, and removes its scratch
# folders. The caller's own EXIT trap is kept and runs after the helper's, so the caller's temp dir is still removed.
# The helper records each worker's group id at launch and, after the grace, sends KILL to every group still answering, so a
# worker that ignores TERM (and its children) is stopped too. A caller that sets its EXIT trap after pc_init replaces the helper's
# EXIT hook; the INT/TERM/HUP hooks stay.
# Will not catch: SIGKILL of the driver itself; a driver started with SIGINT ignored (a shell backgrounded with `&`), where the
# INT hook is inert (a foreground Ctrl-C, and a CI cancel, which sends TERM or HUP, are caught); a worker that moves itself into
# another process group (setsid) before the interrupt.
# A run that finishes with no case run at all fails: an empty pool is a broken script, not a pass.

PC_JOBS="${PC_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
PC_DIR=""; PC_CHUNK_DIR=""; PC_SEQ=0; PC_TOTAL=0; PC_RAN=0; PC_EMPTY_OK=""; PC_FAILED=0; PC_PASS_SUM=0; PC_FAIL_SUM=0; PC_LABEL=""; PC_TRAPPED=""; PC_PGIDS=""

pc_check_jobs() {
  case "$PC_JOBS" in
    ''|*[!0-9]*|0) echo "parallel-cases: PC_JOBS must be a whole number of 1 or more, got '$PC_JOBS'" >&2; exit 2 ;;
  esac
}

pc_prune() { # forget the process groups that have no member left, so a reused group id is never signalled
  local g keep=""
  for g in $PC_PGIDS; do kill -0 -- "-$g" 2>/dev/null && keep="$keep $g"; done
  PC_PGIDS=$keep
}

pc_cleanup() { # stop every worker group still answering, TERM first and KILL after a grace, then remove the scratch folders; safe to call twice
  local g t=0
  for g in $PC_PGIDS; do kill -TERM -- "-$g" 2>/dev/null; done
  while [[ $t -lt 30 ]]; do # a group outlives its leader, so ask the group itself, not the job table
    pc_prune
    [[ -z "$PC_PGIDS" ]] && break
    sleep 0.1; t=$((t + 1))
  done
  for g in $PC_PGIDS; do kill -KILL -- "-$g" 2>/dev/null; done
  PC_PGIDS=""
  wait 2>/dev/null
  [[ -n "$PC_DIR" ]] && rm -rf "$PC_DIR"
  [[ -n "$PC_CHUNK_DIR" ]] && rm -rf "$PC_CHUNK_DIR"
  PC_DIR=""; PC_CHUNK_DIR=""
  return 0
}

pc_install_traps() {
  [[ -n "$PC_TRAPPED" ]] && return 0
  PC_TRAPPED=1
  local f old
  f=$(mktemp "${TMPDIR:-/tmp}/pct.XXXXXX") || return 1
  trap -p EXIT >"$f"
  old=$(cat "$f"); rm -f "$f"
  # `trap -p` prints: trap -- '<command>' EXIT, with each ' in the command written as '\''
  old=${old#"trap -- '"}; old=${old%"' EXIT"}; old=${old//"'\\''"/"'"}
  # shellcheck disable=SC2064
  trap "pc_cleanup${old:+; $old}" EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
}

pc_init() { pc_check_jobs; pc_install_traps; PC_DIR=$(mktemp -d "${TMPDIR:-/tmp}/pc.XXXXXX") || return 1; PC_SEQ=0; }

pc_running() { local n=0 p; for p in $(jobs -rp); do n=$((n + 1)); done; echo "$n"; }

pc_run() { # pc_run <name> <cmd...>
  local name=$1; shift
  while [[ $(pc_running) -ge $PC_JOBS ]]; do sleep 0.05; done
  pc_prune
  PC_SEQ=$((PC_SEQ + 1))
  local id; id=$(printf '%05d' "$PC_SEQ")
  printf '%s\n' "$name" >"$PC_DIR/$id.name"
  set -m # job control only for this launch: the worker becomes its own process group, so one kill reaches its whole tree
  ( "$@" >"$PC_DIR/$id.out" 2>&1; echo $? >"$PC_DIR/$id.rc" ) &
  PC_PGIDS="$PC_PGIDS $!" # with job control the new job leads its own group: its pid is the group id
  set +m
}

pc_finish() {
  wait
  local f id rc
  PC_TOTAL=0; PC_FAILED=0
  for f in "$PC_DIR"/*.name; do
    [[ -e "$f" ]] || break
    id=$(basename "$f" .name)
    grep -v '^PC_COUNTS ' "$PC_DIR/$id.out"
    while read -r _ lab p fl; do PC_LABEL=$lab; PC_PASS_SUM=$((PC_PASS_SUM + p)); PC_FAIL_SUM=$((PC_FAIL_SUM + fl)); done < <(grep '^PC_COUNTS ' "$PC_DIR/$id.out")
    if [[ -n "${PC_COUNT_LABEL:-}" ]]; then # a script that reports no counts of its own: its `ok` and `FAIL` lines are the cases
      PC_LABEL=$PC_COUNT_LABEL
      PC_PASS_SUM=$((PC_PASS_SUM + $(grep -c '^ok ' "$PC_DIR/$id.out")))
      PC_FAIL_SUM=$((PC_FAIL_SUM + $(grep -c '^FAIL' "$PC_DIR/$id.out")))
    fi
    rc=$(cat "$PC_DIR/$id.rc" 2>/dev/null || echo 1)
    PC_TOTAL=$((PC_TOTAL + 1))
    [[ "$rc" == 0 ]] || { PC_FAILED=$((PC_FAILED + 1)); echo "case failed (exit $rc): $(cat "$f")"; }
  done
  pc_prune
  PC_RAN=$((PC_RAN + PC_TOTAL))
  if [[ $PC_TOTAL -eq 0 && -z "$PC_EMPTY_OK" ]]; then echo "parallel-cases: no case ran" >&2; PC_FAILED=1; fi
  rm -rf "$PC_DIR"; PC_DIR=""
}

pc_child_end() { # pc_child_end <label> <pass> <fail>
  echo "PC_COUNTS $1 $2 $3"
  [[ $3 -eq 0 ]]
}

pc_chunked() {
  [[ -n "${PC_CHILD:-}" ]] && return 0
  local self=${BASH_SOURCE[1]} dir n i
  PC_SCRIPT_DIR=$(cd "$(dirname "$self")" && pwd); export PC_SCRIPT_DIR
  pc_check_jobs; pc_install_traps
  dir=$(mktemp -d "${TMPDIR:-/tmp}/pcc.XXXXXX") || exit 2
  PC_CHUNK_DIR=$dir
  n=$(awk -v d="$dir" '
    /^#@pc-footer/ { mode = "f" }
    mode == "f" { print > (d "/footer"); next }
    mode == "" { print > (d "/pre") }
    /^#@pc-preamble-end/ { mode = "c"; k = 1; next }
    /^#@pc-chunk-serial/ { k++; print k >> (d "/serial"); next }
    /^#@pc-chunk/ { k++; next }
    mode == "c" { print > (d "/chunk." k) }
    END { print k }' "$self")
  : >>"$dir/serial"
  local failed=0 jobs0=$PC_JOBS
  for ((i = 1; i <= n; i++)); do # each piece turns a TERM into a normal exit, so its own EXIT trap removes its temp dir
    { echo "trap 'exit 143' TERM; trap 'exit 130' INT; trap 'exit 129' HUP"; cat "$dir/pre" "$dir/chunk.$i" "$dir/footer"; } >"$dir/run.$i.sh"
  done
  PC_EMPTY_OK=1
  pc_init || exit 2
  for ((i = 1; i <= n; i++)); do
    grep -qx "$i" "$dir/serial" && continue
    PC_CHILD=1 pc_run "chunk $i" bash "$dir/run.$i.sh"
  done
  pc_finish; failed=$PC_FAILED
  if [[ -s "$dir/serial" ]]; then # timed pieces run alone, once the pool is idle, so load cannot trip their bounds
    PC_JOBS=1; pc_init || exit 2
    for ((i = 1; i <= n; i++)); do
      grep -qx "$i" "$dir/serial" && PC_CHILD=1 pc_run "chunk $i (alone)" bash "$dir/run.$i.sh"
    done
    pc_finish; failed=$((failed + PC_FAILED)); PC_JOBS=$jobs0
  fi
  PC_FAILED=$failed
  if [[ $PC_RAN -eq 0 ]]; then echo "parallel-cases: no case ran" >&2; PC_FAILED=1; fi
  rm -rf "$dir"; PC_CHUNK_DIR=""
  [[ -n "$PC_LABEL" ]] && echo "$PC_LABEL: $PC_PASS_SUM passed, $PC_FAIL_SUM failed"
  exit $((PC_FAILED > 0))
}
