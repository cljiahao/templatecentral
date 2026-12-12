#!/usr/bin/env bash
# scripts/regen-golden.sh — regenerate the per-path store tests/golden/files/, and with --fences the fence snapshots.
#
# Usage: bash scripts/regen-golden.sh [--write] [--fences] [COMBO ...]
#   COMBO is <stack>-<ci> as for check-golden.sh; default all 8.
#   Default: print which golden files would change and change nothing (exit 0 either way).
#   --write  write the changed files, create new ones and delete the ones no output path needs any more
#            (tests/golden/files/<path>.sha256 holds one `<combo> <sha256>` line per combo; see golden-store.py).
#   --fences also cover tests/golden/fences/*.tsv. Without it the snapshots are never read or written.
#            A snapshot change is a deliberate decision (see check-fences-frozen.sh); check-fences.py
#            refuses once moved.d or deleted.d holds a row, and that refusal is passed on (exit 2).
# It always acts on its own repo root (the folder above scripts/), never on the caller's folder. With --write every
# result is computed first and nothing under tests/golden/ changes unless every step succeeded.
# A failed replace stops the run at once, names the files already replaced, and removes the staging files left.
# A file whose content did not change is never touched, so a PR that changes one seeded file changes only its store file.
# Hashes come from `check-golden.sh --emit-hashes`, the code path the check compares with. Store files
# hold no comments; the provenance note lives in tests/golden/README.md, which this script never edits. Exit 0 ok, 1 when a golden or snapshot could not be built, 2 on a usage error or a refusal.
set -uo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
GOLDEN="$REPO_ROOT/tests/golden"
WRITE=0
FENCES=0
COMBOS=()
for a in "$@"; do
  case "$a" in
    --write) WRITE=1 ;;
    --fences) FENCES=1 ;;
    -h | --help) sed -n '2,15p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
    -*) echo "regen-golden: unknown option $a (want --write, --fences)" >&2; exit 2 ;;
    *) COMBOS+=("$a") ;;
  esac
done

T=$(mktemp -d "${TMPDIR:-/tmp}/regen-golden.XXXXXX") || exit 2
# EXIT removes the scratch folder and any staging file this run left under tests/golden/.
trap 'rm -rf "$T"; find "$GOLDEN" -type f -name "*.regen.$$" -exec rm -f {} + 2> /dev/null' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

fail=0
STAGED_NEW=()  # a staged file, or "-" to delete the destination
STAGED_DEST=()
replaced=()

# stage <new> <dest> — queues a file that differs from its regenerated form; nothing is written here.
stage() {
  local new=$1 dest=$2
  if [[ "$new" != - && -f "$dest" && ! -L "$dest" ]] && cmp -s "$new" "$dest"; then return 0; fi
  STAGED_NEW[${#STAGED_NEW[@]}]=$new
  STAGED_DEST[${#STAGED_DEST[@]}]=$dest
}

mkdir -p "$T/hashes"
if ! bash "$REPO_ROOT/scripts/check-golden.sh" --golden-dir "$GOLDEN" --emit-hashes "$T/hashes" ${COMBOS[@]+"${COMBOS[@]}"} > "$T/emit.out" 2>&1; then
  cat "$T/emit.out" >&2
  echo "regen-golden: check-golden.sh could not build the hashes; nothing changed" >&2
  exit 1
fi

# The store as it must become: every combo regenerated here replaces its lines, the others are kept.
combos=(${COMBOS[@]+"${COMBOS[@]}"})
[[ ${#combos[@]} -gt 0 ]] || combos=(nextjs-github nextjs-azure vite-react-github vite-react-azure fastapi-github fastapi-azure nestjs-github nestjs-azure)
mkdir -p "$T/plan"
if ! python3 "$REPO_ROOT/scripts/golden-store.py" plan "$GOLDEN" "$T/hashes" "$T/plan" "${combos[@]}"; then
  echo "regen-golden: the golden store could not be planned; nothing changed" >&2
  exit 1
fi
while IFS= read -r f; do
  rel=${f#"$T/plan/"}
  stage "$f" "$REPO_ROOT/tests/golden/$rel"
done < <(find "$T/plan/files" -type f | LC_ALL=C sort)
if [[ -d "$GOLDEN/files" ]]; then
  while IFS= read -r f; do
    rel=${f#"$GOLDEN/"}
    [[ -f "$T/plan/$rel" ]] || stage - "$f"
  done < <(find "$GOLDEN/files" \( -type f -o -type l \) | LC_ALL=C sort)
fi

if [[ $FENCES -eq 1 ]]; then
  root="$T/fence-root"
  mkdir -p "$root/skills" "$root/tests/golden"
  for s in add migrate standards; do cp -R "$REPO_ROOT/skills/$s" "$root/skills/$s"; done
  cp -R "$GOLDEN/fences" "$root/tests/golden/fences"
  python3 "$REPO_ROOT/scripts/check-fences.py" --root "$root" --snapshot > "$T/fence.out" 2>&1
  rc=$?
  if [[ $rc -ne 0 ]]; then
    cat "$T/fence.out" >&2
    echo "regen-golden: fence snapshot not regenerated" >&2
    exit "$rc"
  fi
  for f in "$root"/tests/golden/fences/*.tsv; do
    stage "$f" "$GOLDEN/fences/$(basename "$f")"
  done
fi

changed=${#STAGED_NEW[@]}
i=0
while [[ $i -lt $changed ]]; do
  name=${STAGED_DEST[i]#"$REPO_ROOT"/}
  if [[ $WRITE -eq 1 ]]; then
    if [[ ${STAGED_NEW[i]} != - ]]; then
      if ! { mkdir -p "$(dirname "${STAGED_DEST[i]}")" && cp "${STAGED_NEW[i]}" "${STAGED_DEST[i]}.regen.$$"; }; then
        echo "regen-golden: cannot write $name; nothing changed" >&2; fail=1; break
      fi
    fi
  elif [[ ${STAGED_NEW[i]} == - ]]; then
    echo "would delete $name"
  else
    echo "would change $name"
  fi
  i=$((i + 1))
done

if [[ $WRITE -eq 1 ]]; then
  [[ $fail -eq 0 ]] || exit 1
  i=0
  while [[ $i -lt $changed ]]; do
    if [[ ${STAGED_NEW[i]} == - ]]; then
      step=deleted
      rm -f "${STAGED_DEST[i]}"
    else
      step=wrote
      mv -f "${STAGED_DEST[i]}.regen.$$" "${STAGED_DEST[i]}"
    fi
    # shellcheck disable=SC2181
    if [[ $? -ne 0 ]]; then
      echo "regen-golden: cannot replace ${STAGED_DEST[i]#"$REPO_ROOT"/}; stopped" >&2
      echo "regen-golden: already replaced: $(printf '%s ' "${replaced[@]+"${replaced[@]}"}")" >&2
      exit 1
    fi
    replaced[${#replaced[@]}]=${STAGED_DEST[i]#"$REPO_ROOT"/}
    echo "$step ${STAGED_DEST[i]#"$REPO_ROOT"/}"
    i=$((i + 1))
  done
fi

[[ $WRITE -eq 0 || ! -d "$GOLDEN/files" ]] || find "$GOLDEN/files" -mindepth 1 -depth -type d -empty -exec rmdir {} + 2> /dev/null
[[ $changed -gt 0 || $WRITE -eq 1 ]] || echo "regen-golden: no golden file would change"
exit $fail
