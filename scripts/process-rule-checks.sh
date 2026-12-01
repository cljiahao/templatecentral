#!/usr/bin/env bash
# scripts/process-rule-checks.sh — cheap checks for the repo's own process rules (the contributing guide,
# "Process rules" and "Candidates for enforcement").
#
# Usage: bash scripts/process-rule-checks.sh <size|sections|timeouts|all> BASE_REF
#   Each subcommand compares the merge base of BASE_REF and HEAD with HEAD (committed state, the same way
#   the frozen-allowance checks do). `all` runs the three in order and exits with the highest code.
#
#   size      "About 400 changed lines". Sums added plus deleted lines (git diff --numstat) over the changed
#             paths that are not under tests/ and not *.test.sh, and prints a WARNING above 400. A guideline,
#             so it exits 0. A binary file counts 0 (no line count exists).
#   sections  "Threat model, allow-list design and probe list in the PR description". When the diff touches
#             a gate path (the closed list below), the PR description must hold the three headings
#             "## Threat model", "## Allow-list design" and "## Probe list", each with at least 20
#             characters of text once HTML comments and blanks are removed. The description comes from the
#             PR_BODY variable (CI) or the file named by PR_BODY_FILE (local runs). Neither set is exit 2;
#             an empty description is a refusal, not a pass.
#   timeouts  "Every job has a limit; no limit raised". Reads every .github/workflows/*.yml and *.yaml at
#             HEAD. Every job needs one job-level `timeout-minutes: <whole number above 0>` line. A job that
#             exists in the same file at the merge base may not exceed its base value; a job that is new
#             (new id or new file) may not exceed the highest value found in any workflow at the merge base.
#
# Gate paths for `sections` (closed list; anything else is not a gate): scripts/*.sh and scripts/*.py that
#   are not *.test.sh, scripts/run-gates.map, and any file under .github/workflows/. A deleted gate path
#   counts as touched.
# Exit 0 ok (a size warning is still 0), 1 a rule is broken, 2 cannot run (no BASE_REF, unknown ref, no merge
#   base, git error, unreadable file or workflow this reader cannot parse, no description for `sections`).
# Not caught: filler text under a heading (a reviewer reads it); a gate that lives outside the closed list
#   above (a seeded hook under skills/ is out); a job id renamed or a job moved to a new file with a limit
#   up to the highest base value (it is a "new job" to this check); a deleted job or workflow file; a limit
#   written in a form this reader refuses (an expression, a quoted key) — those are refused, not skipped; a
#   push without a PR; a change to this script itself (CI runs the change's own copy, so review covers it).
set -uo pipefail
export LC_ALL=C

cmd="${1:-}"
base="${2:-}"
case "$cmd" in
  size | sections | timeouts | all) ;;
  *)
    echo "process-rule-checks: usage: bash scripts/process-rule-checks.sh <size|sections|timeouts|all> BASE_REF" >&2
    exit 2
    ;;
esac
if [[ -z "$base" ]]; then
  echo "process-rule-checks: no BASE_REF, so the change cannot be measured; CI must fetch the base branch" >&2
  exit 2
fi
if ! git rev-parse --verify -q "$base^{commit}" > /dev/null; then
  echo "process-rule-checks: unknown ref $base; fetch the base branch with full history" >&2
  exit 2
fi
if ! mb=$(git merge-base "$base" HEAD 2> /dev/null); then
  echo "process-rule-checks: no merge base between $base and HEAD; fetch the base branch with full history" >&2
  exit 2
fi

T=$(mktemp -d "${TMPDIR:-/tmp}/process-rule-checks.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

# changed_paths: NUL-separated paths changed since the merge base, renames split into delete plus add.
changed_paths() {
  git diff --no-renames --name-only -z "$mb" HEAD
}

check_size() {
  local out
  if ! out=$(git diff --no-renames --numstat -z "$mb" HEAD | tr '\0' '\n'); then
    echo "process-rule-checks: size: git diff failed" >&2
    return 2
  fi
  local total
  total=$(printf '%s\n' "$out" | awk -F'\t' '
    NF >= 3 {
      p = $3
      if (p ~ /^tests\// || p ~ /\.test\.sh$/) next
      if ($1 ~ /^[0-9]+$/) n += $1
      if ($2 ~ /^[0-9]+$/) n += $2
    }
    END { print n + 0 }')
  if [[ ! "$total" =~ ^[0-9]+$ ]]; then
    echo "process-rule-checks: size: cannot read the line count" >&2
    return 2
  fi
  if ((total > 400)); then
    echo "process-rule-checks: WARNING size: $total changed lines outside tests/ and *.test.sh, over the 400-line guideline; split the PR by concern if it holds more than one"
  else
    echo "process-rule-checks: size: $total changed lines outside tests (guideline 400)"
  fi
  return 0
}

is_gate_path() {
  case "$1" in
    scripts/*.test.sh) return 1 ;;
    scripts/*/*) return 1 ;;
    scripts/*.sh | scripts/*.py | scripts/run-gates.map) return 0 ;;
    .github/workflows/*) return 0 ;;
  esac
  return 1
}

check_sections() {
  local touched="" p
  # Read the paths into a file first: a failed diff must not read as "no gate path touched".
  if ! changed_paths > "$T/paths"; then
    echo "process-rule-checks: sections: git diff failed" >&2
    return 2
  fi
  while IFS= read -r -d '' p; do
    if is_gate_path "$p"; then
      touched="$p"
      break
    fi
  done < "$T/paths"
  if [[ -z "$touched" ]]; then
    echo "process-rule-checks: sections: no gate path touched, no description sections required"
    return 0
  fi
  local body
  if [[ -n "${PR_BODY_FILE:-}" ]]; then
    if ! body=$(cat "$PR_BODY_FILE" 2> /dev/null); then
      echo "process-rule-checks: sections: cannot read PR_BODY_FILE $PR_BODY_FILE" >&2
      return 2
    fi
  elif [[ -n "${PR_BODY+x}" ]]; then
    body="$PR_BODY"
  else
    echo "process-rule-checks: sections: $touched is a gate path and no description was given; set PR_BODY (CI) or PR_BODY_FILE to a file holding the PR description" >&2
    return 2
  fi
  local missing
  missing=$(printf '%s\n' "$body" | tr -d '\r' | awk '
    BEGIN { split("Threat model|Allow-list design|Probe list", want, "|"); for (i = 1; i <= 3; i++) len[want[i]] = -1 }
    {
      line = $0
      # drop HTML comments, also across lines
      out = ""
      while (line != "") {
        if (incomment) {
          e = index(line, "-->")
          if (e == 0) { line = ""; break }
          line = substr(line, e + 3); incomment = 0
        } else {
          s = index(line, "<!--")
          if (s == 0) { out = out line; line = ""; break }
          out = out substr(line, 1, s - 1); line = substr(line, s + 4); incomment = 1
        }
      }
      line = out
      if (line ~ /^## /) {
        h = line; sub(/^## /, "", h); sub(/[ \t]+$/, "", h)
        cur = (h in len) ? h : ""
        if (cur != "" && len[cur] < 0) len[cur] = 0
        next
      }
      if (line ~ /^#/) { cur = ""; next }
      if (cur != "") { t = line; gsub(/[ \t]/, "", t); len[cur] += length(t) }
    }
    END {
      for (i = 1; i <= 3; i++) {
        h = want[i]
        if (len[h] < 0) print "missing heading \"## " h "\""
        else if (len[h] < 20) print "\"## " h "\" has under 20 characters of text"
      }
    }')
  if [[ -n "$missing" ]]; then
    printf '%s\n' "$missing" | sed 's/^/process-rule-checks: sections: /'
    echo "process-rule-checks: sections: $touched is a gate path; add the three sections to the PR description (threat model, closed allow-list design, probe list) and write text under each" >&2
    return 1
  fi
  echo "process-rule-checks: sections: description holds the three sections"
  return 0
}

# job_limits <file>: print "<job id> <minutes>" per job, or "<job id> -" for a job without a limit.
# Exit 1 with the reason on stderr when the file has a shape this reader refuses.
job_limits() {
  awk '
    function flush() { if (id != "") print id, (have ? mins : "-"); id = ""; have = 0 }
    /^jobs:[[:space:]]*(#.*)?$/ { on = 1; seen = 1; next }
    on && /^[^ #]/ { flush(); on = 0 }
    !on { next }
    /^[[:space:]]*(#.*)?$/ { next }
    /^  [^ #]/ {
      flush()
      if ($0 ~ /^  [A-Za-z0-9_-]+:[[:space:]]*(#.*)?$/) { id = $0; sub(/^  /, "", id); sub(/:.*/, "", id) }
      else { print "unreadable job line: " $0 > "/dev/stderr"; bad = 1 }
      next
    }
    /^    [^ #]/ {
      if ($0 ~ /^    "?timeout-minutes"?[[:space:]]*:/ || $0 ~ /^    '"'"'timeout-minutes'"'"'[[:space:]]*:/) {
        if ($0 ~ /^    timeout-minutes:[[:space:]]*[1-9][0-9]*[[:space:]]*(#.*)?$/ && !have) {
          v = $0; sub(/^    timeout-minutes:[[:space:]]*/, "", v); sub(/[^0-9].*$/, "", v); mins = v + 0; have = 1
        } else { print "job " id ": timeout-minutes is not one plain whole number: " $0 > "/dev/stderr"; bad = 1 }
      }
      next
    }
    END {
      flush()
      if (!seen) { print "no jobs: key" > "/dev/stderr"; bad = 1 }
      exit bad
    }' "$1"
}

check_timeouts() {
  local f rc=0 line id mins
  : > "$T/base.lim"
  local basefiles headfiles
  if ! basefiles=$(git ls-tree -r --name-only "$mb" -- .github/workflows); then
    echo "process-rule-checks: timeouts: git ls-tree failed on $mb" >&2
    return 2
  fi
  if ! headfiles=$(git ls-tree -r --name-only HEAD -- .github/workflows); then
    echo "process-rule-checks: timeouts: git ls-tree failed on HEAD" >&2
    return 2
  fi
  if [[ -z "$headfiles" ]]; then
    echo "process-rule-checks: timeouts: HEAD holds no workflow file" >&2
    return 2
  fi
  local n=0
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    case "$f" in *.yml | *.yaml) ;; *) continue ;; esac
    if ! git show "$mb:$f" > "$T/f.yml" 2> /dev/null; then
      echo "process-rule-checks: timeouts: cannot read $f at $mb" >&2
      return 2
    fi
    if ! job_limits "$T/f.yml" > "$T/f.lim" 2> "$T/f.err"; then
      echo "process-rule-checks: timeouts: cannot read $f at the merge base: $(head -n 1 "$T/f.err")" >&2
      return 2
    fi
    while read -r id mins; do
      printf '%s\t%s\t%s\n' "$f" "$id" "$mins" >> "$T/base.lim"
    done < "$T/f.lim"
  done <<< "$basefiles"
  local basemax
  basemax=$(awk -F'\t' '$3 ~ /^[0-9]+$/ && $3 + 0 > m { m = $3 + 0 } END { print m + 0 }' "$T/base.lim")
  while IFS= read -r f; do
    [[ -n "$f" ]] || continue
    case "$f" in *.yml | *.yaml) ;; *) continue ;; esac
    if ! git show "HEAD:$f" > "$T/f.yml" 2> /dev/null; then
      echo "process-rule-checks: timeouts: cannot read $f at HEAD" >&2
      return 2
    fi
    if ! job_limits "$T/f.yml" > "$T/f.lim" 2> "$T/f.err"; then
      echo "process-rule-checks: timeouts: cannot read $f: $(head -n 1 "$T/f.err"); write the limit as one plain \`timeout-minutes: N\` line" >&2
      return 2
    fi
    while read -r id mins; do
      n=$((n + 1))
      if [[ "$mins" == "-" ]]; then
        echo "process-rule-checks: timeouts: $f job $id has no timeout-minutes; add one (shard the job if it is slow)"
        rc=1
        continue
      fi
      line=$(awk -F'\t' -v f="$f" -v i="$id" '$1 == f && $2 == i { print $3; exit }' "$T/base.lim")
      if [[ -n "$line" && "$line" != "-" ]]; then
        if ((mins > line)); then
          echo "process-rule-checks: timeouts: $f job $id limit raised from $line to $mins; never raise a limit, shard or cache the job"
          rc=1
        fi
      elif ((mins > basemax)); then
        echo "process-rule-checks: timeouts: $f new job $id has limit $mins, above the highest limit at the base ($basemax); shard the job"
        rc=1
      fi
    done < "$T/f.lim"
  done <<< "$headfiles"
  if ((n == 0)); then
    echo "process-rule-checks: timeouts: no job found in any workflow" >&2
    return 2
  fi
  if ((rc == 0)); then
    echo "process-rule-checks: timeouts: $n jobs, each with a limit, none raised against $base"
  fi
  return "$rc"
}

worst=0
note() { if (($1 > worst)); then worst=$1; fi; }
case "$cmd" in
  size)
    check_size
    note $?
    ;;
  sections)
    check_sections
    note $?
    ;;
  timeouts)
    check_timeouts
    note $?
    ;;
  all)
    check_size
    note $?
    check_sections
    note $?
    check_timeouts
    note $?
    ;;
esac
exit "$worst"
