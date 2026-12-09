#!/usr/bin/env bash
# Writes .claude/review/<HEAD sha>.record from the code-reviewer verdict. Offline: no model, no network.
# Usage: record-review.sh --prepare          writes .claude/review/current.diff for the reviewer to read
#        record-review.sh [file]             records the reviewer's reply from a file or stdin
# This record is an honesty aid inside one session, not a security boundary: the same session can write it.
# It stops a push without a review and a record reused for other content; it does not prove a review happened.
# Reply format: finding lines "<where> | <blocker|major|minor|nit> | <problem> | <fix>" (any prefix, any case), then
# "FINDINGS: none" when there are no finding lines, and as the last non-empty line "VERDICT: pass" or "VERDICT: fail".
# A pass needs no blocker or major line, and either a finding line or "FINDINGS: none". The diff the reviewer read
# (.claude/review/current.diff) must equal the diff of HEAD now.
# The reviewer also reads .claude/review/criteria.md, the task's acceptance criteria, one per line, written before the review.
# --prepare warns when it is missing or blank (whitespace only); a pass is refused until it exists (a fail verdict needs no criteria).
# --prepare on a branch with nothing beyond its base prints that, removes any old current.diff and exits 0: no review is owed.
# No record can follow, because recording refuses an empty diff, and the push gate also fails on one.
set -uo pipefail

dir=.claude/review
sev='\|[[:space:]]*(blocker|major|minor|nit)[[:space:]]*\|'

die() {
  printf 'record-review: %s\n' "$1" >&2
  exit 1
}

root=$(cd "$(dirname "$0")/.." && pwd) || die "cannot find the project root"
cd "$root" || die "cannot enter $root"
gate=scripts/check-review-record.sh
[ -f "$gate" ] || die "$gate is missing: restore it from the scaffold."

if ! git check-ignore -q "$dir/x"; then
  die "$dir is not gitignored. Add the line '.claude/review/' to .gitignore first, so records are never committed."
fi

emit=$(bash "$gate" --emit "${TC_REVIEW_BASE:-}")
ec=$?
if [ "$ec" -eq 3 ] && [ "${1:-}" = "--prepare" ]; then
  rm -f "$dir/current.diff" || die "cannot remove the old $dir/current.diff"
  printf 'record-review: nothing to review: this branch has no change beyond its base, so no review is needed and no record is written.\n'
  exit 0
fi
if [ "$ec" -ne 0 ]; then
  printf 'record-review: cannot compute the diff hash (see the message above).\n' >&2
  [ "$ec" -ne 3 ] || ec=1
  exit "$ec"
fi
base=$(printf '%s\n' "$emit" | sed -n 1p)
sha=$(printf '%s\n' "$emit" | sed -n 2p)
diff_hash=$(printf '%s\n' "$emit" | sed -n 3p)
merge_base=$(printf '%s\n' "$emit" | sed -n 4p)

# Refuses to go on when the values from the gate script are empty or malformed.
case "$sha" in *[!0-9a-f]* | '') die "the gate script returned a bad commit sha." ;; esac
case "$merge_base" in *[!0-9a-f]* | '') die "the gate script returned a bad merge base." ;; esac
case "$diff_hash" in *[!0-9a-f]* | '') die "the gate script returned a bad diff hash." ;; esac
[ "${#diff_hash}" -eq 64 ] || die "the gate script returned a bad diff hash."
case "$base" in '' | -* | *[!A-Za-z0-9._/-]*) die "the gate script returned a bad base ref." ;; esac

if [ "${1:-}" = "--prepare" ]; then
  mkdir -p "$dir" || die "cannot create $dir"
  bash "$gate" --print-diff "$base" > "$dir/current.diff" || die "cannot write the diff."
  printf 'record-review: wrote %s/current.diff (base %s, commit %s). Ask Claude to run the code-reviewer agent on it.\n' "$dir" "$base" "$sha"
  grep -q '[^[:space:]]' "$dir/criteria.md" 2> /dev/null || printf 'record-review: WARNING: %s/criteria.md is missing or blank. Write the task acceptance criteria there, one per line, before the review: a pass cannot be recorded without it.\n' "$dir"
  exit 0
fi

if [ -n "${1:-}" ]; then
  [ -f "$1" ] || die "no such file: $1"
  reply=$(tr -d '\r' < "$1")
else
  reply=$(tr -d '\r')
fi
[ -n "$reply" ] || die "empty reviewer reply: pass the code-reviewer output as a file or on stdin."

last=$(printf '%s\n' "$reply" | awk 'NF { l = $0 } END { print l }' | sed 's/[[:space:]]*$//')
case "$last" in
  "VERDICT: pass") verdict=pass ;;
  "VERDICT: fail") verdict=fail ;;
  *) die "the last non-empty line of the reply must be 'VERDICT: pass' or 'VERDICT: fail'." ;;
esac
verdict_lines=$(printf '%s\n' "$reply" | grep -cE '^[[:space:]]*VERDICT:')
[ "$verdict_lines" -eq 1 ] || die "the reply needs exactly one VERDICT line (found $verdict_lines)."

findings=$(printf '%s\n' "$reply" | grep -ciE "$sev")
blocking=$(printf '%s\n' "$reply" | grep -ciE '\|[[:space:]]*(blocker|major)[[:space:]]*\|')
none_lines=$(printf '%s\n' "$reply" | grep -cE '^FINDINGS: none[[:space:]]*$')
if [ "$none_lines" -gt 0 ] && [ "$findings" -gt 0 ]; then
  die "refused: the reply says 'FINDINGS: none' but also lists $findings finding line(s)."
fi
if [ "$verdict" = pass ] && [ "$blocking" -gt 0 ]; then
  die "refused: the verdict is pass but $blocking blocker or major finding(s) are listed. Fix them and review again, or record the reviewer's fail verdict."
fi
if [ "$verdict" = pass ] && [ "$findings" -eq 0 ] && [ "$none_lines" -eq 0 ]; then
  die "refused: a pass with no finding lines needs the line 'FINDINGS: none'. Ask the reviewer to state it."
fi

if [ "$verdict" = pass ] && ! grep -q '[^[:space:]]' "$dir/criteria.md" 2> /dev/null; then
  die "refused: no pass without the task criteria. Write the acceptance criteria, one per line, to $dir/criteria.md, then review again."
fi

[ -f "$dir/current.diff" ] || die "no $dir/current.diff: run 'bash scripts/record-review.sh --prepare', then the reviewer."
fresh=$(mktemp "${TMPDIR:-/tmp}/record-review.XXXXXX") || die "cannot create a temporary file"
trap 'rm -f "$fresh"' EXIT
bash "$gate" --print-diff "$base" > "$fresh" || die "cannot compute the diff of HEAD."
cmp -s "$fresh" "$dir/current.diff" || die "current.diff is stale: run 'bash scripts/record-review.sh --prepare' again, then the reviewer."

printf 'sha=%s\nbase=%s\ndiff_hash=%s\nmerge_base=%s\nverdict=%s\n' "$sha" "$base" "$diff_hash" "$merge_base" "$verdict" > "$dir/$sha.record" || die "cannot write the record."
printf 'record-review: wrote %s/%s.record (verdict %s, %s blocking finding(s)).\n' "$dir" "$sha" "$verdict" "$blocking"
