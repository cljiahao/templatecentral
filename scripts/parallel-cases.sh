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
# PC_SCRIPT_DIR is the original script's folder: use it where the script finds its own path.
#
# PC_JOBS defaults to the CPU count (the 4-vCPU runner gives 4); PC_JOBS=1 runs the cases one at a
# time in the same order, which is the serial baseline. Portable to bash 3.2 (no `wait -n`).

PC_JOBS="${PC_JOBS:-$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 4)}"
PC_DIR=""; PC_SEQ=0; PC_TOTAL=0; PC_FAILED=0; PC_PASS_SUM=0; PC_FAIL_SUM=0; PC_LABEL=""

pc_init() { PC_DIR=$(mktemp -d "${TMPDIR:-/tmp}/pc.XXXXXX") || return 1; PC_SEQ=0; }

pc_running() { local n=0 p; for p in $(jobs -rp); do n=$((n + 1)); done; echo "$n"; }

pc_run() { # pc_run <name> <cmd...>
  local name=$1; shift
  while [[ $(pc_running) -ge $PC_JOBS ]]; do sleep 0.05; done
  PC_SEQ=$((PC_SEQ + 1))
  local id; id=$(printf '%05d' "$PC_SEQ")
  printf '%s\n' "$name" >"$PC_DIR/$id.name"
  ( "$@" >"$PC_DIR/$id.out" 2>&1; echo $? >"$PC_DIR/$id.rc" ) &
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
    rc=$(cat "$PC_DIR/$id.rc" 2>/dev/null || echo 1)
    PC_TOTAL=$((PC_TOTAL + 1))
    [[ "$rc" == 0 ]] || { PC_FAILED=$((PC_FAILED + 1)); echo "case failed (exit $rc): $(cat "$f")"; }
  done
  rm -rf "$PC_DIR"
}

pc_child_end() { # pc_child_end <label> <pass> <fail>
  echo "PC_COUNTS $1 $2 $3"
  [[ $3 -eq 0 ]]
}

pc_chunked() {
  [[ -n "${PC_CHILD:-}" ]] && return 0
  local self=${BASH_SOURCE[1]} dir n i
  PC_SCRIPT_DIR=$(cd "$(dirname "$self")" && pwd); export PC_SCRIPT_DIR
  dir=$(mktemp -d "${TMPDIR:-/tmp}/pcc.XXXXXX") || exit 2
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
  for ((i = 1; i <= n; i++)); do cat "$dir/pre" "$dir/chunk.$i" "$dir/footer" >"$dir/run.$i.sh"; done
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
  rm -rf "$dir"
  [[ -n "$PC_LABEL" ]] && echo "$PC_LABEL: $PC_PASS_SUM passed, $PC_FAIL_SUM failed"
  exit $((PC_FAILED > 0))
}
