#!/usr/bin/env bash
# scripts/process-rule-checks.test.sh — tests for scripts/process-rule-checks.sh.
# Usage: bash scripts/process-rule-checks.test.sh
# Every check has a clean control (passes), a refusal case and the bypass probes of its threat model:
#   size      the guideline only warns; probes: lines hidden under tests/ names, a binary file, no base.
#   sections  an agent edits a gate script and ships an empty, template-only, comment-hidden, misleveled or
#             short description; probes: heading inside an HTML comment, text under another heading, a
#             deleted gate script, an empty PR_BODY, no PR_BODY, an unreadable PR_BODY_FILE.
#   timeouts  an agent raises, removes or hides a limit; probes: raise, remove, step-level limit standing in
#             for the job limit, expression, quoted key, duplicate key, new job over the base maximum, a job
#             moved to a new file, a limit that only sits in a comment, a re-indented workflow, a file whose
#             jobs: holds no job, a reusable-workflow call job (exempt) with a limit, steps, runs-on or a
#             remote or missing target, the boundary at the base maximum.
#   sections also: headings inside code fences (indented too), closed or double-space headings,, punctuation, entity or tag filler, a repeated heading.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PRC="$REPO_ROOT/scripts/process-rule-checks.sh"

PASS=0
FAIL=0
# shellcheck source=scripts/assert-lib.sh
source "$(dirname "${BASH_SOURCE[0]}")/assert-lib.sh" || { echo "process-rule-checks.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; } # shared check() helper
declare -F check >/dev/null || { echo "process-rule-checks.test.sh: scripts/assert-lib.sh missing or incomplete" >&2; exit 2; }
has() { # has <description> <text> : the last output holds the text
  if grep -qF -- "$2" "$T/out"; then PASS=$((PASS + 1)); else FAIL=$((FAIL + 1)); echo "FAIL: $1 — output lacks [$2]: $(tr '\n' '|' < "$T/out")"; fi
}

T=$(mktemp -d "${TMPDIR:-/tmp}/process-rule-checks-test.XXXXXX") || exit 2
trap 'rm -rf "$T"' EXIT

git init -q "$T/r" || exit 2
cd "$T/r" || exit 2
git config user.email t@example.com && git config user.name t
mkdir -p scripts tests .github/workflows
echo x > README
printf '#!/usr/bin/env bash\necho gate\n' > scripts/gate.sh
printf '#!/usr/bin/env bash\necho t\n' > scripts/gate.test.sh
cat > .github/workflows/ci.yml <<'YML'
name: ci
on: pull_request
jobs:
  a:
    runs-on: ubuntu-24.04
    timeout-minutes: 10
    steps:
      - run: echo a
        timeout-minutes: 3
  b:
    runs-on: ubuntu-24.04
    timeout-minutes: 30  # slow
    steps:
      - run: echo b
YML
git add -A && git commit -qm base && git branch -q -M main

reset_branch() { git checkout -q -B work main; }
commit_all() { git add -A && git commit -qm "$1"; }
run() { bash "$PRC" "$@" > "$T/out" 2>&1; echo $?; }
BODY_OK=$'## Threat model\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n'

# ---- usage, base errors
check 2 "$(run)" "no_args_exits_2"
check 2 "$(run size)" "no_base_exits_2"
has "no_base_says_why" "no BASE_REF"
check 2 "$(run size no-such-ref)" "unknown_ref_exits_2"
check 2 "$(run bogus main)" "unknown_subcommand_exits_2"

# ---- size
reset_branch
echo y > README; commit_all small
check 0 "$(run size main)" "size_control_small_change_exits_0"
has "size_control_no_warning" "size: 2 changed lines"
reset_branch
seq 1 401 > scripts/big.sh; commit_all big
check 0 "$(run size main)" "size_over_400_still_exits_0"
has "size_over_400_warns" "WARNING size: 401 changed lines"
reset_branch
seq 1 500 > scripts/big.test.sh; seq 1 500 > tests/data.txt; commit_all tests-only
check 0 "$(run size main)" "size_tests_only_exits_0"
has "size_tests_not_counted" "size: 0 changed lines"
reset_branch
head -c 4000 /dev/urandom > scripts/blob.bin; commit_all binary
check 0 "$(run size main)" "size_binary_exits_0"
has "size_binary_counts_zero" "size: 0 changed lines"
reset_branch
seq 1 300 > scripts/a.sh; seq 1 101 > scripts/b.sh; commit_all split
check 0 "$(run size main)" "size_two_files_sum_exits_0"
has "size_two_files_sum_warns" "WARNING size: 401"

# ---- sections: clean controls
reset_branch
echo y > README; commit_all docs
check 0 "$(run sections main)" "sections_control_no_gate_touched_without_body"
has "sections_no_gate_says_so" "no gate path touched"
reset_branch
echo '# t' >> scripts/gate.test.sh; commit_all test-only
check 0 "$(run sections main)" "sections_test_file_is_not_a_gate_path"
reset_branch
echo '# g' >> scripts/gate.sh; commit_all gate
check 0 "$(PR_BODY="$BODY_OK" run sections main)" "sections_control_gate_with_three_sections"
printf '%s' "$BODY_OK" | tr '\n' '\r' | sed 's/\r/\r\n/g' > "$T/crlf.md"
check 0 "$(PR_BODY_FILE="$T/crlf.md" run sections main)" "sections_control_body_file_crlf"
printf '%s' "$BODY_OK" > "$T/body.md"
check 0 "$(PR_BODY_FILE="$T/body.md" run sections main)" "sections_control_body_file"

# ---- sections: refusals and probes
check 2 "$(run sections main)" "sections_gate_without_body_exits_2"
has "sections_no_body_names_fix" "set PR_BODY (CI) or PR_BODY_FILE"
check 1 "$(PR_BODY='' run sections main)" "sections_empty_body_refused"
has "sections_empty_body_names_heading" 'missing heading "## Threat model"'
check 2 "$(PR_BODY_FILE="$T/nope.md" run sections main)" "sections_unreadable_body_file_exits_2"
check 1 "$(PR_BODY=$'## Threat model\nAn agent edits the gate and the offender in one change.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_missing_heading_refused"
has "sections_missing_heading_named" 'missing heading "## Allow-list design"'
check 1 "$(PR_BODY=$'## Threat model\n<!-- Describe the threat model here, in a few lines of text. -->\n## Allow-list design\n<!-- Describe the closed allow-list design here as well. -->\n## Probe list\n<!-- List each probe here with its refusal, one per line. -->\n' run sections main)" "sections_template_comments_only_refused"
check 1 "$(PR_BODY=$'## Threat model\nshort\n## Allow-list design\nAn allow-list of exactly the listed paths and nothing else.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_short_text_refused"
has "sections_short_text_named" 'has under 20 letters or digits'
check 1 "$(PR_BODY=$'### Threat model\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_level3_heading_does_not_count"
check 1 "$(PR_BODY=$'<!--\n## Threat model\nAn agent edits the gate and the offender in one change.\n-->\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_heading_inside_comment_does_not_count"
check 1 "$(PR_BODY=$'## Threat model\n<!--\nAn agent edits the gate and the offender in one change.\n-->\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_text_inside_multiline_comment_does_not_count"
check 1 "$(PR_BODY=$'## Threat model\n## Allow-list design\nOnly the listed paths pass; all else is refused, and the probe list follows here.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_text_under_next_heading_does_not_count_for_previous"
check 1 "$(PR_BODY=$'## Threat model\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Notes\nEdit-and-offender, empty file, deleted gate.\n## Probe list\n' run sections main)" "sections_text_under_other_heading_does_not_fill_probe_list"
check 1 "$(PR_BODY=$'Threat model\nAllow-list design\nProbe list\n' run sections main)" "sections_plain_words_without_hashes_refused"
reset_branch
echo '# g' >> scripts/gate.sh; commit_all gate-for-fence-probes
# ---- sections: fences, filler, duplicates
check 1 "$(PR_BODY=$'```\n## Threat model\nAn agent edits the gate and the offender in one change.\n```\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_heading_inside_backtick_fence_does_not_count"
has "sections_fenced_heading_named_missing" 'missing heading "## Threat model"'
check 1 "$(PR_BODY=$'~~~\n## Threat model\nAn agent edits the gate and the offender in one change.\n~~~\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_heading_inside_tilde_fence_does_not_count"
check 0 "$(PR_BODY=$'## Threat model\n```\n## not a heading\nAn agent edits the gate and the offender in one change.\n```\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_control_fenced_code_under_a_heading_counts_as_text"
check 0 "$(PR_BODY=$'   ## Threat model\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_control_heading_with_three_leading_spaces_passes"
check 1 "$(PR_BODY=$'    ## Threat model\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_heading_with_four_leading_spaces_is_code_and_refused"
check 1 "$(PR_BODY=$'## Threat model\n--------------------\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_punctuation_only_refused"
check 1 "$(PR_BODY=$'## Threat model\n&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;&nbsp;\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_entity_only_refused"
check 1 "$(PR_BODY=$'## Threat model\n<br><br><br><br><br><br><br><br><br><br>\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_tags_only_refused"
check 1 "$(PR_BODY=$'## Threat model\nAn agent edits the gate and the offender in one change.\n## Threat model\nA second copy of the heading, kept to hide the first.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_duplicate_heading_refused"
has "sections_duplicate_named" 'appears more than once'

# ---- sections: heading spelling message, indented fences
check 1 "$(PR_BODY=$'## Threat model ##\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_closed_atx_heading_refused"
has "sections_closed_atx_message_names_exact_form" "write it exactly as \`## Threat model\`"
check 1 "$(PR_BODY=$'##  Threat model\nAn agent edits the gate and the offender in one change.\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_double_space_heading_refused"
has "sections_double_space_message" "write it exactly as \`## Threat model\`"
check 1 "$(PR_BODY=$'## Threat model\nAn agent edits the gate and the offender in one change.\n##\tAllow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_tab_after_hashes_refused"
has "sections_tab_message_names_other_heading" "write it exactly as \`## Allow-list design\`"
check 1 "$(PR_BODY=$'- item\n    ```\n## Threat model\nAn agent edits the gate and the offender in one change.\n    ```\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_heading_inside_indented_fence_does_not_count"
check 0 "$(PR_BODY=$'## Threat model\n- item\n    ```\n## not a heading\nAn agent edits the gate and the offender in one change.\n    ```\n## Allow-list design\nOnly the listed paths pass; all else is refused.\n## Probe list\nEdit-and-offender, empty file, deleted gate.\n' run sections main)" "sections_control_indented_fence_under_a_heading_counts_as_text"

reset_branch
git rm -q scripts/gate.sh; commit_all delete-gate
check 1 "$(PR_BODY='' run sections main)" "sections_deleted_gate_counts_as_touched"
reset_branch
echo '# w' >> .github/workflows/ci.yml; commit_all workflow
check 1 "$(PR_BODY='' run sections main)" "sections_workflow_change_counts_as_gate"
check 0 "$(PR_BODY="$BODY_OK" run sections main)" "sections_workflow_change_with_sections_passes"
reset_branch
echo '# g' >> scripts/gate.sh; echo '# t' >> scripts/gate.test.sh; commit_all both
check 1 "$(PR_BODY='' run sections main)" "sections_edit_gate_and_test_together_still_refused"

# ---- timeouts: clean controls
reset_branch
echo y > README; commit_all docs
check 0 "$(run timeouts main)" "timeouts_control_unchanged"
has "timeouts_control_counts_jobs" "2 jobs, each with a limit"
reset_branch
sed -i.bak 's/timeout-minutes: 10$/timeout-minutes: 8/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all lower
check 0 "$(run timeouts main)" "timeouts_lowered_limit_passes"
reset_branch
cat >> .github/workflows/ci.yml <<'YML'
  c:
    runs-on: ubuntu-24.04
    timeout-minutes: 30
    steps:
      - run: echo c
YML
commit_all new-job-at-base-max
check 0 "$(run timeouts main)" "timeouts_new_job_equal_to_base_maximum_passes"
reset_branch
cat >> .github/workflows/ci.yml <<'YML'
  c:
    runs-on: ubuntu-24.04
    timeout-minutes: 31
    steps:
      - run: echo c
YML
commit_all new-job-above-base-max
check 1 "$(run timeouts main)" "timeouts_new_job_one_above_base_maximum_refused"
has "timeouts_boundary_names_max" "above the highest limit at the base (30)"
reset_branch
cat > .github/workflows/other.yaml <<'YML'
name: other
on: pull_request
jobs:
  z:
    timeout-minutes: 5
    steps:
      - run: echo z
YML
commit_all new-file
check 0 "$(run timeouts main)" "timeouts_new_workflow_file_within_maximum_passes"

# ---- timeouts: refusals and probes
reset_branch
sed -i.bak 's/timeout-minutes: 10$/timeout-minutes: 11/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all raise
check 1 "$(run timeouts main)" "timeouts_raised_limit_refused"
has "timeouts_raised_names_fix" "raised from 10 to 11"
reset_branch
sed -i.bak 's/timeout-minutes: 30  # slow$/timeout-minutes: 31/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all raise-commented
check 1 "$(run timeouts main)" "timeouts_raise_on_commented_line_refused"
reset_branch
sed -i.bak '/^    timeout-minutes: 10$/d' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all remove
check 1 "$(run timeouts main)" "timeouts_removed_limit_refused"
has "timeouts_removed_names_job" "job a has no timeout-minutes"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    # timeout-minutes: 10/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all comment-out
check 1 "$(run timeouts main)" "timeouts_limit_only_in_comment_refused"
reset_branch
sed -i.bak '/^    timeout-minutes: 10$/d' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all step-level-only
check 1 "$(run timeouts main)" "timeouts_step_level_limit_is_not_a_job_limit"
reset_branch
# shellcheck disable=SC2016 # the ${{ }} is the literal workflow expression the sed writes into the fixture
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: ${{ vars.T }}/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all expression
check 2 "$(run timeouts main)" "timeouts_expression_unreadable_exits_2"
has "timeouts_expression_names_fix" "plain \`timeout-minutes: N\` line"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    "timeout-minutes": 10/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all quoted
check 2 "$(run timeouts main)" "timeouts_quoted_key_unreadable_exits_2"
reset_branch
awk '{ print } /^    timeout-minutes: 10$/ { print "    timeout-minutes: 99" }' .github/workflows/ci.yml > "$T/dup.yml" && cp "$T/dup.yml" .github/workflows/ci.yml; commit_all duplicate
check 2 "$(run timeouts main)" "timeouts_duplicate_key_unreadable_exits_2"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: 0/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all zero
check 2 "$(run timeouts main)" "timeouts_zero_unreadable_exits_2"
reset_branch
cat >> .github/workflows/ci.yml <<'YML'
  c:
    runs-on: ubuntu-24.04
    timeout-minutes: 99
    steps:
      - run: echo c
YML
commit_all new-job-big
check 1 "$(run timeouts main)" "timeouts_new_job_over_base_maximum_refused"
has "timeouts_new_job_names_fix" "new job c has limit 99"
reset_branch
git mv .github/workflows/ci.yml .github/workflows/moved.yml
sed -i.bak 's/timeout-minutes: 30  # slow$/timeout-minutes: 90/' .github/workflows/moved.yml && rm .github/workflows/moved.yml.bak; commit_all move-and-raise
check 1 "$(run timeouts main)" "timeouts_job_moved_to_new_file_with_raise_refused"
reset_branch
printf '  "quoted": 1\n' >> .github/workflows/ci.yml; commit_all bad-job-line
check 2 "$(run timeouts main)" "timeouts_unreadable_job_line_exits_2"
reset_branch
git rm -q .github/workflows/ci.yml; commit_all no-workflows
check 2 "$(run timeouts main)" "timeouts_no_workflow_at_head_exits_2"
reset_branch
printf 'name: x\non: push\n' > .github/workflows/nojobs.yml; commit_all no-jobs-key
check 2 "$(run timeouts main)" "timeouts_workflow_without_jobs_exits_2"

# ---- timeouts: workflow shape (indent, zero jobs) and reusable-workflow call jobs
reset_branch
printf 'name: x\non: push\njobs:\n    a:\n        runs-on: x\n' > .github/workflows/deep.yml; commit_all deep-no-timeout
check 2 "$(run timeouts main)" "timeouts_non_two_space_job_indent_without_limit_refused"
has "timeouts_indent_names_fix" "indent them 2 spaces"
reset_branch
printf 'name: x\non: push\njobs:\n    a:\n        runs-on: x\n        timeout-minutes: 99999\n' > .github/workflows/deep.yml; commit_all deep-huge
check 2 "$(run timeouts main)" "timeouts_non_two_space_job_indent_with_huge_limit_refused"
reset_branch
awk '/^jobs:/ { j = 1; print; next } j && /^  [^ ]/ { print "  " $0; next } j && /^    / { print "      " $0; next } { print }' .github/workflows/ci.yml | sed 's/timeout-minutes: 30  # slow$/timeout-minutes: 90/' > "$T/re.yml" && cp "$T/re.yml" .github/workflows/ci.yml; commit_all reindent-and-raise
check 2 "$(run timeouts main)" "timeouts_reindent_of_whole_workflow_with_raise_refused"
reset_branch
awk '/^jobs:/ { j = 1; print; next } j && /^  [^ ]/ { print "  " $0; next } j && /^    / { print "  " $0; next } { print }' .github/workflows/ci.yml > "$T/re.yml" && cp "$T/re.yml" .github/workflows/ci.yml; commit_all reindent-consistent-4
check 0 "$(run timeouts main)" "timeouts_control_consistent_four_space_workflow_with_same_limits_passes"
has "timeouts_four_space_counts_both_jobs" "2 jobs"
reset_branch
awk '/^jobs:/ { j = 1; print; next } j && /^  [^ ]/ { print "  " $0; next } j && /^    / { print "  " $0; next } { print }' .github/workflows/ci.yml | sed 's/timeout-minutes: 30  # slow$/timeout-minutes: 90/' > "$T/re.yml" && cp "$T/re.yml" .github/workflows/ci.yml; commit_all reindent-consistent-raise
check 1 "$(run timeouts main)" "timeouts_consistent_four_space_workflow_with_raise_refused"
reset_branch
printf 'name: x\non: push\njobs:\n' > .github/workflows/empty.yml; commit_all zero-jobs
check 2 "$(run timeouts main)" "timeouts_file_with_jobs_key_and_no_job_refused"
has "timeouts_zero_jobs_named" "holds no readable job"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/ci.yml\n' > .github/workflows/caller.yml; commit_all call-job
check 0 "$(run timeouts main)" "timeouts_control_local_reusable_call_job_without_limit_passes"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/ci.yml\n    with:\n      k: v\n' > .github/workflows/caller.yml; commit_all call-job-with
check 0 "$(run timeouts main)" "timeouts_control_call_job_with_inputs_passes"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/ci.yml\n    timeout-minutes: 5\n' > .github/workflows/caller.yml; commit_all call-job-limit
check 2 "$(run timeouts main)" "timeouts_call_job_with_timeout_refused"
has "timeouts_call_limit_named" "uses: and timeout-minutes together"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/ci.yml\n    steps:\n      - run: echo hi\n' > .github/workflows/caller.yml; commit_all call-job-steps
check 2 "$(run timeouts main)" "timeouts_call_job_with_steps_refused"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/ci.yml\n    runs-on: ubuntu-24.04\n' > .github/workflows/caller.yml; commit_all call-job-runs-on
check 2 "$(run timeouts main)" "timeouts_call_job_with_runs_on_refused"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: octo/repo/.github/workflows/x.yml@v1\n' > .github/workflows/caller.yml; commit_all call-remote
check 2 "$(run timeouts main)" "timeouts_remote_reusable_call_refused"
has "timeouts_remote_named" "must name a local workflow"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/gone.yml\n' > .github/workflows/caller.yml; commit_all call-missing
check 1 "$(run timeouts main)" "timeouts_call_to_missing_workflow_refused"
reset_branch
printf 'name: x\non: push\njobs:\n  call:\n    uses: ./.github/workflows/../../scripts/gate.sh\n' > .github/workflows/caller.yml; commit_all call-dotdot
check 1 "$(run timeouts main)" "timeouts_call_with_dotdot_path_refused"

# ---- timeouts: carriage returns, section end, digit shapes, self call
JOBS_CR=$'on: push\njobs:\n  one:\n    runs-on: x\n    timeout-minutes: 10\n    steps:\n      - run: echo\n\r\n  two:\n    runs-on: x\n    steps:\n      - run: echo\n'
reset_branch
printf '%s' "$JOBS_CR" > .github/workflows/a.yml; commit_all cr-line
check 2 "$(run timeouts main)" "timeouts_cr_only_line_hides_a_job_refused"
has "timeouts_cr_names_fix" "carriage return"
reset_branch
awk '{ printf "%s\r\n", $0 }' .github/workflows/ci.yml > "$T/crlf.yml" && cp "$T/crlf.yml" .github/workflows/ci.yml; commit_all crlf-file
check 2 "$(run timeouts main)" "timeouts_mixed_crlf_file_refused"
reset_branch
printf '%s' "$JOBS_CR" | tr -d '\r' > .github/workflows/a.yml; commit_all lf-two-without-limit
check 1 "$(run timeouts main)" "timeouts_control_lf_file_second_job_without_limit_refused"
has "timeouts_lf_control_names_job" "job two has no timeout-minutes"
reset_branch
printf 'on: push\njobs:\n  one:\n    runs-on: x\n    timeout-minutes: 10\n    steps:\n      - run: echo\n\n  two:\n    runs-on: x\n    timeout-minutes: 10\n    steps:\n      - run: echo\n' > .github/workflows/a.yml
check 0 "$(run timeouts main)" "timeouts_control_lf_file_both_jobs_limited_passes"
reset_branch
printf 'on: push\njobs:\n  one:\n    runs-on: x\n    timeout-minutes: 10\n!tag: 1\n  two:\n    runs-on: x\n' > .github/workflows/a.yml; commit_all odd-column-zero
check 2 "$(run timeouts main)" "timeouts_odd_column_zero_line_inside_jobs_refused"
has "timeouts_odd_column_zero_named" "no top-level key starts with"
reset_branch
printf 'on: push\njobs:\n  one:\n    runs-on: x\n    timeout-minutes: 10\nenv:\n  A: 1\n' > .github/workflows/a.yml; commit_all key-after-jobs
check 0 "$(run timeouts main)" "timeouts_control_top_level_key_after_jobs_passes"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: 18446744073709551616/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all two-pow-64
check 2 "$(run timeouts main)" "timeouts_two_pow_64_refused"
has "timeouts_digits_named" "1 to 6 digits"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: 1000000/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all seven-digits
check 2 "$(run timeouts main)" "timeouts_seven_digit_value_refused"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: 999999/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all six-digits-raise
check 1 "$(run timeouts main)" "timeouts_six_digit_raise_refused_as_raise"
has "timeouts_six_digit_raise_named" "raised from 10 to 999999"
reset_branch
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: +10/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all plus-sign
check 2 "$(run timeouts main)" "timeouts_signed_value_refused"
reset_branch
cat >> .github/workflows/ci.yml <<'YML'
  c:
    runs-on: ubuntu-24.04
    timeout-minutes: 18446744073709551616
YML
commit_all new-job-huge
check 2 "$(run timeouts main)" "timeouts_new_job_with_huge_value_refused"
git checkout -q -B base6 main
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: 100000/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all base-six-digits
git checkout -q -B work6 base6
echo y > README; commit_all docs6
check 0 "$(run timeouts base6)" "timeouts_control_six_digit_equal_value_passes"
sed -i.bak 's/^    timeout-minutes: 100000$/    timeout-minutes: 100001/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all six-digit-plus-one
check 1 "$(run timeouts base6)" "timeouts_six_digit_value_plus_one_refused"
git checkout -q -B base7 main
sed -i.bak 's/^    timeout-minutes: 10$/    timeout-minutes: 1000000/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all base-seven-digits
git checkout -q -B work7 base7
echo y > README; commit_all docs7
check 2 "$(run timeouts base7)" "timeouts_seven_digit_value_on_the_base_side_refused"
reset_branch
printf 'name: x\non: push\njobs:\n  self:\n    uses: ./.github/workflows/caller.yml\n' > .github/workflows/caller.yml; commit_all self-call
check 1 "$(run timeouts main)" "timeouts_call_job_targeting_its_own_file_refused"
has "timeouts_self_call_named" "may not call itself"

# ---- all: highest code wins; a size warning alone is 0
reset_branch
echo y > README; commit_all docs
check 0 "$(run all main)" "all_control_exits_0"
reset_branch
echo '# g' >> scripts/gate.sh; commit_all gate
check 2 "$(run all main)" "all_gate_without_body_exits_2"
check 0 "$(PR_BODY="$BODY_OK" run all main)" "all_gate_with_body_exits_0"
check 1 "$(PR_BODY='' run all main)" "all_gate_empty_body_exits_1"
reset_branch
sed -i.bak 's/timeout-minutes: 10$/timeout-minutes: 11/' .github/workflows/ci.yml && rm .github/workflows/ci.yml.bak; commit_all raise
check 1 "$(PR_BODY="$BODY_OK" run all main)" "all_raised_limit_exits_1"

echo "process-rule-checks.test: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
