#!/usr/bin/env bash
# Harness integrity sensor: read-only; exits 1 on hash drift, 2 on a bad manifest. Bless changes with regen-harness.sh.
set -euo pipefail
# Paths below are project-relative: run from the project root, whatever directory the caller is in.
here=$(cd "$(dirname "$0")" && pwd)
[ "$(basename "$here")" = .claude ] && cd "$here/.."

# --base <ref|auto>: judge the committed enforcement layer against a trusted earlier commit, not against its own manifest.
# The checks below read the file list, the hashes and this script from the commit under test, so a commit that replaces this script, deletes a hook or drops a manifest entry still passes them. This mode takes the baseline from the base instead:
#   - CI passes origin/<base branch> and runs the base branch's copy of this script; the base's lib.sh and gate-ratchet.sh are read from the base too, never from HEAD.
#   - auto (pre-push) takes the remote default branch: origin/HEAD, else origin/main, else origin/master. It never takes the branch's own upstream, so an earlier push of the branch cannot become its own baseline. With none of them and a genuine first push, the base is the commit that first added .claude/harness.json: the scaffold-time hashes.
# Every file gate-ratchet.sh --list-guarded names at the merge base must be at HEAD byte for byte (content and mode), and every base manifest entry of such a file must be at HEAD with the same hash. A harness refresh is the one sanctioned change: lib.sh adoption_bootstrap (the base's copy) grants it when HEAD's manifest records a strictly newer version on the same route and every seeded file matches its manifest hash.
# Two allow-list entries. (1) .claude/test-count.txt, the min_tests baseline that the test-count check raises and tells the agent to commit. A guarded raise-only ratchet file may differ from the base only when the base copy and the HEAD copy are both plain files (mode 100644) read as the test-count check reads them (LF only, exactly one min_tests line, other lines comments, a whole number above 0 of 7 digits at most) AND the HEAD value is at or above the base value. A lowered value, a deleted file, a garbled or unreadable value on either side, a symlink or a mode change stays drift. The direction is also judged by gate-ratchet.sh check (b) (floor: min_tests), which runs on its own; this mode repeats the read so it never depends on that run. No other guarded file is exempt: the coverage floors live in vitest, jest and pyproject configs the guarded list does not name, and bundle-budget.txt is a limit, not a floor; both stay with gate-ratchet.sh.
# (2) .claude/gate-baseline.txt, when it only shrank (gate-baseline.sh prune): both copies are plain files (mode 100644) that pass the base copy of gate-baseline.sh validate, and every HEAD row is a base row (same gate and file) with the same number of fields and a count, and a budget source count, at or below the base ones. Removed rows and lowered numbers are the only accepted forms. A new row, a raised number, a deleted or unreadable file, a symlink or a mode change stays drift. gate-ratchet.sh check (d) judges growth too; this mode repeats the read so it never depends on that run.
# Will not catch: a raise followed by deleting tests in a later commit. the test-count check (the count of tests that ran against the baseline) catches that, not this mode.
# Will not catch (upgrade): the first raise or prune after upgrading from a base that lacks an allow-list entry, because the merge-base copy of this script judges it and still refuses. Land the harness refresh or upgrade commit first, then change the file in a later commit.
# --base auto resolves the base with the working tree's scripts/lib.sh, so a tampered lib.sh only changes which base is picked, and that change is caught on the next run.
# Exit 0 clean, 1 drift, 2 a base that cannot be read (fail closed). A base with no harness, or one that predates lib.sh and gate-ratchet.sh, has nothing to compare with: it prints why and exits 0.
if [ "${1:-}" = --base ]; then
  # lefthook feeds this script on stdin (git show <base>:.claude/verify-harness.sh | bash -s -- --base auto): no child may read the rest of it.
  exec 0</dev/null
  hb_die() { echo "verify-harness --base: $1" >&2; exit 2; }
  hb_arg=${2:-}
  [ -n "$hb_arg" ] || hb_die "usage: verify-harness.sh --base <base-ref|auto>"
  git rev-parse --verify -q HEAD >/dev/null 2>&1 || hb_die "this repository has no commit"
  hb_tmp=$(mktemp -d "${TMPDIR:-/tmp}/verify-harness-base.XXXXXX") || hb_die "cannot create a temporary folder"
  trap 'rm -rf "$hb_tmp"' EXIT
  hb_ref=$hb_arg
  hb_mb=""
  if [ "$hb_arg" = auto ]; then
    [ -f scripts/lib.sh ] || hb_die "scripts/lib.sh is missing, so the base branch cannot be found"
    # An edited, older lib.sh has no base_key: resolve_base may then drop a configured base. A rewritten base_key is not caught.
    if ! ( set +eu; . scripts/lib.sh 2>/dev/null; declare -F base_key ) >/dev/null 2>&1 && { git config --local --get protostar.base || git config --local --get templatecentral.base; } > /dev/null 2>&1; then
      hb_die "scripts/lib.sh has no base_key, so the base set in git config (protostar.base or templatecentral.base) may be ignored: take the current scripts/lib.sh (protostar:migrate)"
    fi
    hb_ref=$( set +eu; . scripts/lib.sh 2>/dev/null && resolve_base refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master 2>"$hb_tmp/why" ) || hb_ref=""
    if [ -z "$hb_ref" ]; then
      # resolve_base says why only for a git key it cannot use; that cause is shown instead of a guess about a missing branch.
      hb_why=$(cat "$hb_tmp/why" 2>/dev/null) || hb_why=""
      hb_fp=0
      ( set +eu; . scripts/lib.sh 2>/dev/null; first_push ) >/dev/null 2>&1 || hb_fp=$?
      [ "$hb_fp" -eq 0 ] || [ -z "$hb_why" ] || hb_die "$hb_why"
      [ -z "$hb_why" ] || printf 'verify-harness --base: %s\n' "$hb_why" >&2
      [ "$hb_fp" -eq 0 ] || hb_die "no base branch found, and this is not a genuine first push (a remote-tracking ref, upstream, shallow clone or CI run means a base should exist). Fix: fetch it (git fetch origin), or create main on the remote from the branch already pushed, then push again."
      hb_mb=$(git log --diff-filter=A --format=%H --reverse -- .claude/harness.json 2>/dev/null) || hb_mb=""
      hb_mb=${hb_mb%%$'\n'*}
      if [ -z "$hb_mb" ]; then echo "verify-harness --base: first push, and no commit holds .claude/harness.json yet: nothing to compare with"; exit 0; fi
    fi
  fi
  if [ -z "$hb_mb" ]; then
    case "$hb_ref" in origin/?*) hb_cand="refs/remotes/$hb_ref" ;; *) hb_cand=$hb_ref ;; esac
    hb_sha=$(git rev-parse --verify -q "$hb_cand^{commit}") || hb_die "the base $hb_ref was not found; fetch it (git fetch origin) and check out with full history"
    hb_mb=$(git merge-base "$hb_sha" HEAD 2>/dev/null) || hb_die "no merge base between $hb_ref and HEAD; check out with full history"
  fi
  if ! git cat-file -e "$hb_mb:.claude/harness.json" 2>/dev/null; then echo "verify-harness --base: the base commit has no .claude/harness.json: nothing to compare with (an adoption is judged by the gate ratchet)"; exit 0; fi
  for hb_f in lib.sh gate-ratchet.sh; do
    if ! git show "$hb_mb:scripts/$hb_f" > "$hb_tmp/$hb_f" 2>/dev/null; then echo "verify-harness --base: SKIPPED: the base commit has no scripts/$hb_f, so it predates this check; a harness refresh adds it"; exit 0; fi
  done
  hb_tag() { awk -v t="$1" '{ printf "%s\t%s\n", t, $0 }'; }
  hb_pairs() {
    if command -v jq >/dev/null 2>&1; then jq -er '.seeded_files | to_entries[] | "\(.value.path)\t\(.value.origin_hash)"' "$1"
    elif command -v node >/dev/null 2>&1; then node -e 'const m=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));for(const v of Object.values(m.seeded_files))console.log(v.path+"\t"+v.origin_hash)' "$1"
    elif command -v python3 >/dev/null 2>&1; then python3 -I -c 'import json,sys;m=json.load(open(sys.argv[1]));[print(str(v["path"])+"\t"+str(v["origin_hash"])) for v in m["seeded_files"].values()]' "$1"
    else echo "verify-harness: need jq, node, or python3" >&2; return 3; fi
  }
  git show "$hb_mb:.claude/harness.json" > "$hb_tmp/base.json" 2>/dev/null || hb_die "cannot read .claude/harness.json at the base commit"
  hb_base_pairs=$(hb_pairs "$hb_tmp/base.json" 2>/dev/null) || hb_die "the base commit's .claude/harness.json cannot be parsed, so the baseline is unknown; restore it from git history (git checkout <good-commit> -- .claude/harness.json)"
  [ -n "$hb_base_pairs" ] || hb_die "the base commit's .claude/harness.json lists no seeded file, so the baseline is unknown"
  hb_list=$(bash "$hb_tmp/gate-ratchet.sh" --list-guarded "$hb_mb" 2>/dev/null) || hb_list=""
  hb_guarded=$(printf '%s\n' "$hb_list" | awk -F'\t' 'NF >= 3 && $3 == 1 { print $2 }')
  [ -n "$hb_guarded" ] || hb_die "the base commit's gate-ratchet.sh --list-guarded listed no enforcement file, so the baseline is unknown"
  if ( set +eu; . "$hb_tmp/lib.sh" && adoption_bootstrap "$hb_mb" . ) >/dev/null 2>&1; then
    echo "✓ harness refresh recorded in .claude/harness.json (a newer version on the same route, every seeded file at its manifest hash): the enforcement files may differ from the base"
    exit 0
  fi
  # hb_ratchet_value <ref> <path>: the min_tests number of a test-count file, read as the test-count check reads it. Returns 1 for anything else: not a plain file (mode 100644), a carriage return, not exactly one min_tests line, a line that is neither a comment nor that line, a value that is not a whole number of 1-7 digits above 0 with no leading zero.
  hb_ratchet_value() {
    local mode
    mode=$(git -c core.quotepath=false ls-tree "$1" -- "$2" 2>/dev/null | awk -F'[ \t]' 'NR == 1 { print $1 }')
    [ "$mode" = 100644 ] || return 1
    git show "$1:$2" > "$hb_tmp/ratchet.txt" 2>/dev/null || return 1
    if grep -q "$(printf '\r')" "$hb_tmp/ratchet.txt"; then return 1; fi
    [ "$(awk '$1 == "min_tests" { n++ } END { print n + 0 }' "$hb_tmp/ratchet.txt")" -eq 1 ] || return 1
    awk '/^[[:space:]]*$/ || /^[[:space:]]*#/ || $1 == "min_tests" { next } { bad = 1 } END { exit bad ? 1 : 0 }' "$hb_tmp/ratchet.txt" || return 1
    hb_val=$(awk '$1 == "min_tests" { $1 = ""; sub(/#.*$/, ""); gsub(/^[[:space:]]+|[[:space:]]+$/, ""); print; exit }' "$hb_tmp/ratchet.txt") || return 1
    case "$hb_val" in '' | *[!0-9]* | 0* | [0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]*) return 1 ;; esac
    return 0
  }
  # hb_ratchet_raised <path>: 0 when the file is readable at the base and at HEAD and the HEAD value is at or above the base value. Sets hb_rb and hb_rh.
  hb_ratchet_raised() {
    hb_ratchet_value "$hb_mb" "$1" || return 1
    hb_rb=$hb_val
    hb_ratchet_value HEAD "$1" || return 1
    hb_rh=$hb_val
    [ "$hb_rh" -ge "$hb_rb" ]
  }
  # hb_baseline_shrunk <path>: 0 when the gate baseline at HEAD only removes rows or lowers numbers of the one at the base. Otherwise 1, with what grew or could not be read in $hb_tmp/shrink.txt.
  hb_baseline_shrunk() {
    local side ref mode
    : > "$hb_tmp/shrink.txt"
    git show "$hb_mb:scripts/gate-baseline.sh" > "$hb_tmp/gate-baseline.sh" 2>/dev/null || { echo "the base commit has no scripts/gate-baseline.sh to read the baseline with" > "$hb_tmp/shrink.txt"; return 1; }
    for side in base head; do
      ref=$hb_mb; [ "$side" = base ] || ref=HEAD
      mode=$(git -c core.quotepath=false ls-tree "$ref" -- "$1" 2>/dev/null | awk -F'[ \t]' 'NR == 1 { print $1 }')
      if [ "$mode" != 100644 ] || ! git show "$ref:$1" > "$hb_tmp/baseline.$side" 2>/dev/null; then echo "$1 at the $side commit is not a plain file" > "$hb_tmp/shrink.txt"; return 1; fi
      bash "$hb_tmp/gate-baseline.sh" -C . -f "$hb_tmp/baseline.$side" validate > /dev/null 2>&1 || { echo "$1 at the $side commit is not a readable gate baseline" > "$hb_tmp/shrink.txt"; return 1; }
    done
    awk -F'\t' '
      FNR == 1 { next }
      FILENAME == base { k = $1 FS $2; n[k] = $3; s[k] = $4; nf[k] = NF; next }
      { k = $1 FS $2 }
      !(k in n) { print "new entry " $1 " " $2; bad = 1; next }
      NF != nf[k] { print "changed row shape " $1 " " $2; bad = 1; next }
      $3 + 0 > n[k] + 0 { print $1 " " $2 ": " n[k] " -> " $3; bad = 1 }
      NF == 4 && $4 + 0 > s[k] + 0 { print $1 " " $2 " source count: " s[k] " -> " $4; bad = 1 }
      END { exit bad ? 1 : 0 }' base="$hb_tmp/baseline.base" "$hb_tmp/baseline.base" "$hb_tmp/baseline.head" > "$hb_tmp/shrink.txt"
  }
  hb_tree_base=$(git -c core.quotepath=false ls-tree -r "$hb_mb") || hb_die "cannot list the base commit"
  hb_tree_head=$(git -c core.quotepath=false ls-tree -r HEAD) || hb_die "cannot list HEAD"
  hb_found=$({
    printf '%s\n' "$hb_guarded" | hb_tag G
    printf '%s\n' "$hb_tree_head" | hb_tag H
    printf '%s\n' "$hb_tree_base" | hb_tag B
  } | awk -F'\t' '
    $1 == "G" { g[$2] = 1; next }
    $1 == "H" { split($2, a, " "); h[$3] = a[1] " " a[3]; next }
    $1 == "B" { split($2, a, " "); if ($3 in g) { n++; v = a[1] " " a[3]; if (!($3 in h)) print "DELETED vs base: " $3; else if (h[$3] != v) print "CHANGED vs base: " $3 } }
    END { print "COUNT " n + 0 }') || hb_die "awk failed comparing the trees"
  hb_count=${hb_found##*COUNT }
  hb_drift=$(printf '%s\n' "$hb_found" | grep -v '^COUNT ') || hb_drift=""
  # The allow-list: a raise-only ratchet file whose value only rose, and a gate baseline that only shrank (see the header of this mode).
  hb_kept=""
  hb_note=""
  printf '%s\n' "$hb_drift" > "$hb_tmp/drift.txt"
  while IFS= read -r hb_line; do
    [ -n "$hb_line" ] || continue
    case "$hb_line" in
      "CHANGED vs base: .claude/test-count.txt")
        hb_p=${hb_line#CHANGED vs base: }
        if hb_ratchet_raised "$hb_p"; then hb_note="$hb_note${hb_note:+$'\n'}✓ $hb_p: min_tests $hb_rb -> $hb_rh, a raise-only ratchet that only rose (gate-ratchet.sh still judges it)"; continue; fi ;;
      "CHANGED vs base: .claude/gate-baseline.txt")
        hb_p=${hb_line#CHANGED vs base: }
        if hb_baseline_shrunk "$hb_p"; then hb_note="$hb_note${hb_note:+$'\n'}✓ $hb_p: a baseline that only shrank (entries removed or numbers lowered)"; continue; fi
        hb_line="$hb_line$(awk '{ printf "\n  %s", $0 }' "$hb_tmp/shrink.txt")" ;;
    esac
    hb_kept="$hb_kept${hb_kept:+$'\n'}$hb_line"
  done < "$hb_tmp/drift.txt"
  hb_drift=$hb_kept
  [ -z "$hb_note" ] || printf '%s\n' "$hb_note"
  if git show HEAD:.claude/harness.json > "$hb_tmp/head.json" 2>/dev/null; then
    if hb_head_pairs=$(hb_pairs "$hb_tmp/head.json" 2>/dev/null); then
      hb_mdrift=$({
        printf '%s\n' "$hb_guarded" | hb_tag G
        printf '%s\n' "$hb_head_pairs" | hb_tag H
        printf '%s\n' "$hb_base_pairs" | hb_tag B
      } | awk -F'\t' '
        $1 == "G" { g[$2] = 1; next }
        $1 == "H" { h[$2] = $3; next }
        $1 == "B" && ($2 in g) { if (!($2 in h)) print "MANIFEST ENTRY DROPPED vs base: " $2; else if (h[$2] != $3) print "MANIFEST HASH CHANGED vs base: " $2 }') || hb_die "awk failed comparing the manifests"
      [ -z "$hb_mdrift" ] || hb_drift="$hb_drift${hb_drift:+$'\n'}$hb_mdrift"
    else hb_drift="$hb_drift${hb_drift:+$'\n'}.claude/harness.json at HEAD cannot be parsed"; fi
  else hb_drift="$hb_drift${hb_drift:+$'\n'}.claude/harness.json is missing at HEAD"; fi
  if [ -n "$hb_drift" ]; then
    printf '%s\n' "$hb_drift" >&2
    echo "❌ the enforcement files differ from the base commit ${hb_mb:0:12}. Restore each file from the base (git checkout ${hb_mb:0:12} -- <file>). A real harness upgrade runs through the harness refresh; a change the owner approved lands by an owner review of this change." >&2
    exit 1
  fi
  echo "✓ harness matches the base commit ${hb_mb:0:12} ($hb_count enforcement files)"
  exit 0
fi

manifest=".claude/harness.json"
[ -f "$manifest" ] || { echo "verify-harness: $manifest missing" >&2; exit 2; }

# Enforcement layer only — AGENTS.md / CLAUDE.md / *-verify skills legitimately evolve.
# Enforcement layer: the files gate-ratchet.sh --list-guarded marks enforced; no list is kept here.
# The list is read from a snapshot of the working tree, not from HEAD: before the adoption commit HEAD holds none of the seeded files, so HEAD would give an empty or a short list.
# The snapshot is a commit built with a temporary index and a temporary object folder, so the project's index, refs and objects are not touched.
nl_=$'\n'
snap_ref=HEAD
snap_dir=""
if [ -n "$(git status --porcelain --untracked-files=all 2>/dev/null)" ]; then
  snap_dir=$(mktemp -d "${TMPDIR:-/tmp}/verify-harness.XXXXXX") || { echo "verify-harness: cannot create a temporary folder" >&2; exit 2; }
  trap 'rm -rf "$snap_dir"' EXIT
  real_objs=$(git rev-parse --git-path objects) || { echo "verify-harness: not a git repository" >&2; exit 2; }
  real_objs=$(cd "$real_objs" && pwd)
  mkdir "$snap_dir/objects" || exit 2
  snap_git() {
    env GIT_INDEX_FILE="$snap_dir/index" GIT_OBJECT_DIRECTORY="$snap_dir/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$real_objs" \
      GIT_AUTHOR_NAME=snapshot GIT_AUTHOR_EMAIL=snapshot@localhost GIT_COMMITTER_NAME=snapshot GIT_COMMITTER_EMAIL=snapshot@localhost git "$@"
  }
  snap_parent=()
  if git rev-parse --verify -q HEAD >/dev/null 2>&1; then snap_parent=(-p "$(git rev-parse HEAD)"); snap_git read-tree HEAD || snap_parent=(fail); else snap_git read-tree --empty || snap_parent=(fail); fi
  snap_tree=""
  if [ "${snap_parent[0]:-}" != fail ] && snap_git add -A >/dev/null; then snap_tree=$(snap_git write-tree) || snap_tree=""; fi
  snap_ref=""
  [ -z "$snap_tree" ] || snap_ref=$(snap_git commit-tree "$snap_tree" ${snap_parent[@]+"${snap_parent[@]}"} -m snapshot </dev/null) || snap_ref=""
  if [ -z "$snap_ref" ]; then
    # An unreadable working-tree file stops the snapshot: read the list from HEAD instead; the per-file checks below still name that file, and an empty HEAD list still exits 2.
    echo "verify-harness: cannot snapshot the working tree; reading the enforcement layer from HEAD" >&2
    snap_ref=HEAD
  else
    export GIT_OBJECT_DIRECTORY="$snap_dir/objects" GIT_ALTERNATE_OBJECT_DIRECTORIES="$real_objs"
  fi
fi
listing=$(bash scripts/gate-ratchet.sh --list-guarded "$snap_ref" 2>/dev/null) || listing=""
# A working-tree file the ratchet cannot read (a NUL byte, say) fails the snapshot listing: the HEAD listing below then stands alone, as before, so the blank-file check still fires.
# The HEAD list is always added: a seeded file deleted from the working tree is not in the snapshot, and must still be guarded so the check reports it MISSING.
if [ "$snap_ref" != HEAD ] || [ -z "$listing" ]; then
  head_listing=$(bash scripts/gate-ratchet.sh --list-guarded HEAD 2>/dev/null) || head_listing=""
  if [ -n "$head_listing" ]; then listing="$listing${listing:+$nl_}$head_listing"; fi
fi
if [ -z "$listing" ]; then
  echo "verify-harness: cannot derive the enforcement layer (scripts/gate-ratchet.sh --list-guarded failed); run it in a git project that has scripts/gate-ratchet.sh" >&2
  exit 2
fi
guarded=$(printf '%s\n' "$listing" | awk -F'\t' '$3 == 1 { print $2 }')

# Same behavior as read_manifest in scripts/remove-harness.sh (kept standalone: this file reads no sibling script): an entry with a control character fails the read.
read_manifest() {
  if command -v jq > /dev/null 2>&1; then
    jq -er '.seeded_files | to_entries[] | if ((.value.path | tostring | explode | any(. < 32)) or (.value.origin_hash | tostring | explode | any(. < 32))) then error("control character in an entry") else "\(.value.path)\t\(.value.origin_hash)" end' "$manifest"
  elif command -v node > /dev/null 2>&1; then
    node -e 'const m=JSON.parse(require("fs").readFileSync(".claude/harness.json","utf8"));for(const v of Object.values(m.seeded_files)){const a=String(v.path),b=String(v.origin_hash);if(/[\x00-\x1f]/.test(a+b))throw new Error("control character");console.log(a+"\t"+b)}'
  elif command -v python3 > /dev/null 2>&1; then
    python3 -I -c 'import json;m=json.load(open(".claude/harness.json"));[print(str(v["path"])+"\t"+str(v["origin_hash"])) if not any(ord(c)<32 for c in str(v["path"])+str(v["origin_hash"])) else (_ for _ in ()).throw(ValueError("control character")) for v in m["seeded_files"].values()]'
  else
    echo "verify-harness: need jq, node, or python3" >&2
    return 3
  fi
}

# Capture first: a parse failure must fail the run, not silently yield zero entries.
entries=$(read_manifest) || { echo "verify-harness: cannot parse $manifest" >&2; exit 2; }

# The stack this project was seeded for. Once HEAD, or any commit before it, held a seeded harness file, HEAD's manifest is the only source (as gate-ratchet.sh reads it): the working tree is unhashed and seedmf-exempt, so neither an edit there nor a committed deletion of the manifest may narrow the need lists. A project with no HEAD, or whose history never held a seeded harness file (before the adoption commit; a commit that deletes every seeded file is not before it), has nothing committed to trust, so the working-tree copy stands in. With seeded files at HEAD but no manifest, or no "stack" key, the value is "unknown" and the project's own files decide (below). A key that is repeated, not a string or not an allowed stack is "invalid": the run fails closed and never detects. The key is read from the flattened text, so a minified manifest reads like a pretty one.
read_stack() {
  local s="" text="" n=0 have_head=0
  if command -v git >/dev/null 2>&1 && git rev-parse --verify -q HEAD >/dev/null 2>&1; then have_head=1; fi
  if [ "$have_head" = 1 ] && git cat-file -e "HEAD:$manifest" 2>/dev/null; then
    text=$(git show "HEAD:$manifest" 2>/dev/null) || text=""
  elif [ "$have_head" = 1 ] && git log -m --no-renames --name-only --format= HEAD -- '*.claude/*' '*gate-ratchet.sh' 2>/dev/null | grep -E '^(.*/)?([.]claude/(gates[.]txt|seeded-paths[.]txt|harness[.]json|verify-harness[.]sh|hooks/)|scripts/gate-ratchet[.]sh)' >/dev/null; then
    text=""
  elif [ -r "$manifest" ]; then
    text=$(cat "$manifest" 2>/dev/null) || text=""
  fi
  # Any JSON layout reads: the text is flattened, so a one-line manifest and a pretty one give the same answer. No key at all is "unknown" (detection may run); a key that is repeated, not a string or not an allowed stack is "invalid" (the run fails closed, no detection).
  flat_text=$(printf '%s' "$text" | tr -d '\r\n')
  n=$(printf '%s\n' "$flat_text" | grep -o '"stack"[[:space:]]*:' | wc -l | tr -d '[:space:]') || n=0
  if [ "$n" = 0 ]; then printf '%s\n' unknown; return; fi
  if [ "$n" = 1 ]; then
    s=$(printf '%s\n' "$flat_text" | sed -n 's/.*"stack"[[:space:]]*:[[:space:]]*"\([a-z-]*\)".*/\1/p') || true
  fi
  case "$s" in
    nestjs | nextjs | vite-react | fastapi) printf '%s\n' "$s" ;;
    *)
      # invalid:<what the manifest holds>, printable and at most 40 characters, so the refusal can show it.
      if [ "$n" = 1 ]; then raw=$(printf '%s\n' "$flat_text" | sed -n 's/.*"stack"[[:space:]]*:[[:space:]]*\([^,}]*\).*/\1/p' | tr -cd '[:print:]' | cut -c1-40) || raw=""; else raw="the key appears $n times"; fi
      printf 'invalid:%s\n' "$raw" ;;
  esac
}
stack=$(read_stack)
bad_stack=""
case "$stack" in invalid:*) bad_stack=${stack#invalid:}; stack=invalid ;; esac

# A manifest that records no stack (an adopted project) falls back to the project's own files: the root, then backend/ and frontend/ (the folders AGENTS.md names for a split project). One stack must match; none, or two, fails and names what was looked for.
detect_stack() {
  local d f found=""
  for d in . backend frontend; do
    [ -d "$d" ] || continue
    for f in "$d"/next.config.*; do [ -e "$f" ] && found="$found nextjs"; done
    if [ -f "$d/nest-cli.json" ] || { [ -f "$d/package.json" ] && grep -q '"@nestjs/core"' "$d/package.json"; }; then found="$found nestjs"; fi
    if [ -f "$d/package.json" ] && grep -q '"react"' "$d/package.json"; then
      for f in "$d"/vite.config.*; do [ -e "$f" ] && found="$found vite-react"; done
    fi
    if [ -f "$d/requirements.txt" ] && grep -qi 'fastapi' "$d/requirements.txt"; then found="$found fastapi"; fi
  done
  printf '%s\n' "$found" | tr ' ' '\n' | awk 'NF && !seen[$0]++' | tr '\n' ' ' | sed 's/ $//'
}
if [ "$stack" = invalid ]; then
  echo "verify-harness: $manifest has a \"stack\" key that is repeated, not a string or not one of nestjs, nextjs, vite-react, fastapi (found: $bad_stack). Fix the key; the stack is not guessed from the files when one is recorded." >&2; exit 1
fi
if [ "$stack" = unknown ]; then
  detected=$(detect_stack)
  case "$detected" in
    "") echo "verify-harness: the stack is unknown: $manifest records no \"stack\", and none of next.config.*, vite.config.* with react in package.json, requirements.txt with fastapi, nest-cli.json or @nestjs/core in package.json was found in ./, backend/ or frontend/. Add a \"stack\" line to $manifest or fix the project layout." >&2; exit 1 ;;
    *" "*) echo "verify-harness: two stacks found ($detected): $manifest records no \"stack\" to choose between them. Record the stack in $manifest." >&2; exit 1 ;;
    *) stack=$detected ;;
  esac
fi

# harness-refresh.sh records "refresh": "partial" when files still wait or were not written: the version stamp then proves nothing, so say so (report only: a file the project keeps edited holds the record open until it is merged).
flat=$(tr -d '\r\n' < "$manifest")
if [[ $flat =~ \"refresh\"[[:space:]]*:[[:space:]]*\"partial\" ]]; then
  echo "verify-harness: WARNING: the harness is only partly updated: $manifest records \"refresh\": \"partial\", so its version stamp does not mean every gate is present. Run the refresh dry run (harness-refresh.sh <project>) to list the files that are missing or wait for a merge." >&2
fi

drift=0; checked=0; unfilled=0
# Exact line match over a newline-delimited list, in the shell: no fork, no here-string, no pipe.
nl=$'\n'
guarded_nl="$nl$guarded$nl"
entries_paths_nl="$nl$(printf '%s\n' "$entries" | awk -F'\t' '{ print $1 }')$nl" || { echo "verify-harness: awk failed listing the manifest paths" >&2; exit 2; }
in_list() { case "$1" in *"$nl$2$nl"*) return 0 ;; esac; return 1; }
hash_paths=(); hash_origins=()
# A seeded hook or hook-manager file must be in the guarded list: a list that came out short would otherwise leave it unchecked.
while IFS= read -r mp; do
  case "$mp" in */hooks/*|lefthook.yml|*/settings.json) ;; *) continue ;; esac
  [ -f "$mp" ] || continue
  in_list "$guarded_nl" "$mp" || { echo "GUARD LIST SHORT: $mp is a seeded enforcement file but gate-ratchet.sh --list-guarded does not list it; the list is out of step with the harness" >&2; drift=1; }
done < <(printf '%s\n' "$entries" | awk -F'\t' '{ print $1 }')
while IFS=$'\t' read -r path origin; do
  [ -n "$path" ] || continue
  case "$origin" in ""|null|undefined|None|"<"*) echo "UNFILLED: $path (origin_hash is a placeholder)" >&2; unfilled=1; continue ;; esac
  in_list "$guarded_nl" "$path" || continue
  checked=$((checked + 1))
  if [ ! -f "$path" ]; then echo "MISSING:  $path" >&2; drift=1; continue; fi
  # A file the manifest lists but this user cannot read stays exit 2 (stricter than MODIFIED); the reason names the file.
  if [ ! -r "$path" ]; then echo "UNREADABLE: $path (cannot be read, so its hash cannot be checked; fix its permissions)" >&2; exit 2; fi
  hash_paths+=("./$path"); hash_origins+=("$origin")
done < <(printf '%s\n' "$entries")
# One hash call for every file: the hasher is a script, so a start per file is the cost.
if [ "${#hash_paths[@]}" -gt 0 ]; then
  if command -v shasum >/dev/null 2>&1; then hashes=$(shasum -a 256 -- "${hash_paths[@]}") || { echo "verify-harness: cannot hash the enforcement files" >&2; exit 2; }
  else hashes=$(sha256sum -- "${hash_paths[@]}") || { echo "verify-harness: cannot hash the enforcement files" >&2; exit 2; }; fi
  hi=0
  while IFS= read -r hline; do
    # shasum prefixes a backslash to the hash when the path holds one; strip that one marker before comparing.
    htok=${hline%% *}; htok=${htok#\\}
    if [ "$hi" -ge "${#hash_paths[@]}" ] || [ "$htok" != "${hash_origins[$hi]}" ]; then echo "MODIFIED: ${hash_paths[$hi]#./}" >&2; drift=1; fi
    hi=$((hi + 1))
  done < <(printf '%s\n' "$hashes")
  [ "$hi" -eq "${#hash_paths[@]}" ] || { echo "verify-harness: the hasher returned $hi lines for ${#hash_paths[@]} files" >&2; exit 2; }
fi

# Gate manifest: every gate in .claude/gates.txt must be run by lefthook (when it names a command) and by each CI host's files.
gates=".claude/gates.txt"
[ -f "$gates" ] || { echo "verify-harness: $gates missing" >&2; exit 2; }
code_of() { for f in "$@"; do if [ -f "$f" ]; then grep -vE '^[[:space:]]*#' < "$f" || true; fi; done; }
has() { case "$1" in *"$2"*) return 0 ;; esac; return 1; }
# Every gate id this harness ships. A deleted gates.txt row cannot drop a gate, and test-harness-kit pins this list to the seeded gates.txt.
required_gates="harness harnessbase docs testbudget secrets deps changelog comments duptests exclusions deadcode contract importlinter pysonar ratchet supplychain workflows envexample dockerfile workarounds licences sbom changesize bundle testcount redonbase diffcover duplication smoke"
# One grep names every manifest script that holds a printable ASCII byte: such a file is not blank, so the per-file count below runs only for the files this list does not prove (a start per file is the cost). A grep that fails leaves the list empty and every file takes the count.
nonblank=""
blank_cands=()
old_ifs=$IFS; IFS=$nl; set -f
for bp in $entries_paths_nl; do
  case "$bp" in *.sh | *.mjs | *.py | *.awk) if [ -f "$bp" ] && [ ! -L "$bp" ] && [ -r "$bp" ]; then blank_cands+=("$bp"); fi ;; esac
done
IFS=$old_ifs; set +f
if [ "${#blank_cands[@]}" -gt 0 ]; then
  blank_rc=0
  nonblank=$(LC_ALL=C grep -l '[!-~]' -- "${blank_cands[@]}") || blank_rc=$?
  if [ "$blank_rc" -gt 1 ]; then nonblank=""; fi
fi
nonblank_nl="$nl$nonblank$nl"
# A gate script a hook or CI step runs must be a regular file, not a link, and hold content: an empty script exits 0 and passes.
gate_file_ok() {
  local gf=$1 gid=$2 gn
  if [ -L "$gf" ]; then echo "GATE FILE SYMLINK: $gid reads $gf, which is a symlink; replace it with the file itself (git checkout <merge-base> -- $gf)" >&2; return 1; fi
  if [ ! -f "$gf" ]; then echo "GATE FILE MISSING: $gid reads $gf, which is not a file; restore it from git (git checkout <merge-base> -- $gf)" >&2; return 1; fi
  case "$gf" in *.sh|*.mjs|*.py|*.awk) ;; *) return 0 ;; esac
  [ -r "$gf" ] || { echo "verify-harness: cannot read $gf" >&2; exit 2; }
  if in_list "$nonblank_nl" "$gf"; then return 0; fi
  # Count bytes that are neither whitespace nor NUL: a script of only whitespace and NULs does nothing (bash drops the NULs) yet exits 0, so it is blank.
  gn=$(LC_ALL=C tr -d '[:space:]\000' < "$gf" | wc -c) || { echo "verify-harness: cannot count the content of $gf" >&2; exit 2; }
  if [ "$gn" -eq 0 ]; then echo "GATE FILE BLANK: $gid reads $gf, which holds no content; restore it from git (git checkout <merge-base> -- $gf)" >&2; return 1; fi
}
hook_text=$(code_of lefthook.yml)
gh_text=$(code_of .github/workflows/ci.yml)
# With an azure-pipelines.yml, a file's text counts only when an active template: line in an entry point, or in a file it includes, names that file. The entry points are azure-pipelines.yml and any other tracked YAML file of the project whose template: line names a gate file. Paths resolve as Azure does: from the including file's folder, or from the repository root with a leading /.
# Not caught: an include under a false condition or in a disabled job; includes in another repository or in files outside the project folder; a pipeline file the server never runs; script text whose block indicator is on the next line, has an anchor or tag, or is a multi-line quoted string is read as pipeline text; flow-style or quoted template keys and a value on the next line are not read as includes. With no azure-pipelines.yml the three gate files count as they are.
az_gate_files=(azure-pipelines/protostar-gates.yml azure-pipelines/protostar-code-gates.yml azure-pipelines/protostar-test-gates.yml)
# The value of each active template: line; comments and the bodies of block scalars (script text) are skipped.
az_includes() {
  LC_ALL=C awk '
    { sub(/\r$/, ""); if (NR == 1) sub(/^\357\273\277/, "") }
    block { match($0, /^ */); if ($0 ~ /^[ \t]*$/ || RLENGTH > col) next; block = 0 }
    /^[ \t]*#/ { next }
    /(:|-)[ \t]+[|>][0-9+-]*[ \t]*(#.*)?$/ { match($0, /^[ -]*/); col = RLENGTH; block = 1; next }
    /^[ \t]*(-[ \t]+)?template[ \t]*:[ \t]/ {
      sub(/^[ \t]*(-[ \t]+)?template[ \t]*:[ \t]+/, ""); sub(/[ \t]+#.*$/, ""); sub(/[ \t]+$/, "")
      if ($0 ~ /^".*"$/ || $0 ~ /^\047.*\047$/) $0 = substr($0, 2, length($0) - 2)
      print
    }
  ' < "$1"
}
# git as it is in this folder: a hook of a linked worktree exports GIT_DIR, which moves the top of the tree here, and pathspec variables change what a pattern matches.
az_git() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_CEILING_DIRECTORIES -u GIT_LITERAL_PATHSPECS -u GIT_GLOB_PATHSPECS -u GIT_NOGLOB_PATHSPECS -u GIT_ICASE_PATHSPECS git "$@"; }
# az_resolve <including file> <value>: sets az_path to the project path of a regular file that is not reached through a symlink, or to nothing (another repository, a variable, outside the project). The walk is in repository coordinates: az_prefix is the project's folder in the repository ("app/") and az_up leads from the project to the repository root ("../").
az_resolve() {
  local v=$2 p part out="" IFS=/
  az_path=""
  case "$v" in *@self) v=${v%@self} ;; *@* | *'$'*) return 0 ;; esac
  case "$v" in
    /*) p=${v#/} ;;
    *) case "$1" in */*) p=$az_prefix${1%/*}/$v ;; *) p=$az_prefix$v ;; esac ;;
  esac
  set -f
  for part in $p; do
    case "$part" in
      "" | .) ;;
      ..)
        if [ -z "$out" ]; then set +f; return 0; fi
        case "$out" in */*) out=${out%/*} ;; *) out="" ;; esac ;;
      *)
        out=${out:+$out/}$part
        if [ -L "$az_up$out" ]; then set +f; return 0; fi ;;
    esac
  done
  set +f
  case "$out" in "$az_prefix"*) out=${out#"$az_prefix"} ;; *) return 0 ;; esac
  if [ -f "$out" ]; then az_path=$out; fi
}
# az_add <file>: counts a file's text once.
az_add() {
  if ! in_list "$az_seen" "$1"; then az_seen="$az_seen$1$nl"; az_files+=("$1"); fi
}
az_seen=$nl; az_on=""; az_prefix=""; az_up=""
if [ -f azure-pipelines.yml ]; then
  az_on=1; az_files=(); ai=0
  az_prefix=$(az_git rev-parse --show-prefix 2>/dev/null) || az_prefix=""
  az_up=$(az_git rev-parse --show-cdup 2>/dev/null) || az_up=""
  az_add azure-pipelines.yml
  # A second pipeline: a tracked YAML file with an include that resolves to a gate file. One git grep finds the candidates; .claude/ holds the base snapshot, not pipelines.
  gate_nl="$nl$(printf '%s\n' "${az_gate_files[@]}")$nl"
  while IFS= read -r -d '' af; do
    if in_list "$gate_nl" "$af" || [ -L "$af" ] || [ ! -f "$af" ]; then continue; fi
    while IFS= read -r av; do
      az_resolve "$af" "$av"
      if [ -n "$az_path" ] && in_list "$gate_nl" "$az_path"; then az_add "$af"; break; fi
    done < <(az_includes "$af")
  done < <(az_git grep -z -l -F --no-color --no-full-name --no-recurse-submodules -e protostar-gates.yml -e protostar-code-gates.yml -e protostar-test-gates.yml -- '*.yml' '*.yaml' ':(exclude).claude' 2>/dev/null)
  while [ "$ai" -lt "${#az_files[@]}" ]; do
    af=${az_files[$ai]}; ai=$((ai + 1))
    while IFS= read -r av; do
      az_resolve "$af" "$av"
      if [ -n "$az_path" ]; then az_add "$az_path"; fi
    done < <(az_includes "$af")
  done
  az_text=$(code_of "${az_files[@]}")
else
  az_text=$(code_of "${az_gate_files[@]}")
  if [ -n "$az_text" ]; then az_on=1; fi
fi
listed=0
# The language helpers a stack ships are fixed by its stack (the same HEAD-read value as above): fastapi ships the Python readers, the TypeScript stacks ship the TypeScript ones.
case "$stack" in
  fastapi) lang_py=py; lang_ts= ;;
  nestjs|nextjs|vite-react) lang_py=; lang_ts=ts ;;
  # A missing or unknown stack requires every reader, as before the per-stack split: the stricter list is never narrowed by a bad value.
  *) lang_py=py; lang_ts=ts ;;
esac
# One awk reads the gate ids once; a start per gate id is the cost. The ids list also answers the GATE UNLISTED check below.
gate_ids_rc=0
gate_ids=$(awk -F'|' '{ print $1 }' "$gates") || gate_ids_rc=$?
[ "$gate_ids_rc" -le 1 ] || { echo "verify-harness: awk failed reading $gates (exit $gate_ids_rc)" >&2; exit 2; }
gate_ids_nl="$nl$gate_ids$nl"
for rg in $required_gates; do
  if ! in_list "$gate_ids_nl" "$rg"; then echo "GATE ROW MISSING: $rg is a required gate but $gates has no row for it; restore the row" >&2; drift=1; fi
done
while IFS='|' read -r gid lh ci || [ -n "$gid" ]; do
  case "$gid" in ""|"#"*) continue ;; esac
  if [ -z "$lh" ] || [ -z "$ci" ]; then echo "verify-harness: $gates line for '$gid' needs three | separated fields" >&2; exit 2; fi
  listed=$((listed + 1))
  # A gate whose lefthook needle is a seeded path, and the config files its script reads, must be hashed entries of harness.json, so removing an entry cannot hide the file.
  need=''
  case "$lh" in scripts/*|.claude/*) need=${lh%% *} ;; esac
  # Every scripts/ gate sources scripts/lib.sh, so it must be a hashed entry too: a deleted lib.sh then fails here, not only in the gate.
  case "$need" in scripts/*) need="$need scripts/lib.sh" ;; esac
  case "$gid" in
    licences) need="$need .claude/allowed-licences.txt .claude/licence-exceptions.txt"; [ -z "$lang_py" ] || need="$need scripts/py-env.py" ;;
    sbom) [ -z "$lang_py" ] || need="$need scripts/py-env.py" ;;
    bundle) need="$need .claude/bundle-budget.txt" ;;
    duptests)
      [ -z "$lang_ts" ] || need="$need scripts/duplicate-tests-ts.mjs"
      [ -z "$lang_py" ] || need="$need scripts/assertless_tests_py.py" ;;
    exclusions)
      : ;; # the exclusion gate is one script and needs no helper
    contract)
      # The contract gate runs on nestjs and fastapi only: nextjs and vite-react carry its gates.txt row as `-`, so they need no export helper. An unknown stack keeps the helper in the list.
      case "$stack" in nextjs | vite-react) ;; *) need="$need $(printf '%s\n' "$guarded" | awk 'index($0, "scripts/export-openapi.") == 1')" ;; esac ;;
    comments)
      [ -z "$lang_ts" ] || need="$need scripts/check-comments.mjs"
      [ -z "$lang_py" ] || need="$need scripts/check-comments.py" ;;
    changesize) need="$need .claude/change-size-exclude.txt" ;;
  esac
  for nf in $need; do
    if ! in_list "$entries_paths_nl" "$nf"; then echo "GATE FILE UNREGISTERED: $gid reads $nf, which $manifest does not list as a seeded file; restore the entry with regen-harness.sh" >&2; drift=1; fi
    gate_file_ok "$nf" "$gid" || drift=1
  done
  if [ "$lh" != "-" ] && [ -n "$hook_text" ] && ! has "$hook_text" "$lh"; then echo "GATE MISSING: $gid is not run by lefthook.yml (expects '$lh')" >&2; drift=1; fi
  if [ "$ci" != "-" ] && [ -n "$gh_text" ] && ! has "$gh_text" "$ci"; then echo "GATE MISSING: $gid is not run by .github/workflows/ci.yml (expects '$ci')" >&2; drift=1; fi
  if [ "$ci" != "-" ] && [ -n "$az_on" ] && ! has "$az_text" "$ci"; then
    hint=""
    for gf in "${az_gate_files[@]}"; do
      if ! in_list "$az_seen" "$gf" && has "$(code_of "$gf")" "$ci"; then hint="; $gf runs it but no pipeline includes that file: add '- template: /$az_prefix$gf' to the pipeline that runs your checks"; break; fi
    done
    echo "GATE MISSING: $gid is not run by the Azure pipeline files (expects '$ci')$hint" >&2; drift=1
  fi
done < "$gates"
# Every gate a CI file invokes by id must still be listed, so deleting a manifest row cannot silently drop a gate.
used_rc=0
used=$(printf '%s\n%s\n' "$gh_text" "$az_text" | grep -ohE 'bash \.claude/ci-gates\.sh [a-z]+') || used_rc=$?
[ "$used_rc" -le 1 ] || { echo "verify-harness: grep failed reading the CI files (exit $used_rc)" >&2; exit 2; }
while read -r _ _ uid; do
  [ -n "$uid" ] || continue
  if ! in_list "$gate_ids_nl" "$uid"; then echo "GATE UNLISTED: CI runs gate '$uid' but $gates has no row for it; restore the row" >&2; drift=1; fi
done < <(printf '%s\n' "$used")
# Agent permission baseline: a blessed hash must not hide a deleted deny or ask rule.
settings=".claude/settings.json"
# One awk reads the file once and prints "list<TAB>rule" for each checked rule it finds inside that list's array (a start per rule is the cost). A list opens on a line with its quoted name, a colon and an opening bracket, and closes on the next line that holds a closing bracket; the opening and closing lines are not searched.
tab=$'\t'
rule_hits=""
rule_in_list() { case "$nl$rule_hits$nl" in *"$nl$2$tab$3$nl"*) return 0 ;; esac; return 1; }
if [ -f "$settings" ]; then
  printf -v rule_checks 'deny\t%s\n' 'Read(**/.env)' 'Read(**/.env.local)' 'Read(**/*.pem)' 'Read(**/*.key)' 'Read(./secrets/**)' 'Bash(sh)' 'Bash(bash)' 'Bash(bash -s *)' 'Bash(sh -s *)' 'Bash(eval *)'
  printf -v rule_checks_more 'ask\t%s\n' 'Bash(curl *)' 'Bash(wget *)'
  rule_checks="$rule_checks$rule_checks_more"
  printf -v rule_checks_more 'allow\t%s\n' 'Bash(curl *)' 'Bash(wget *)'
  rule_checks="$rule_checks$rule_checks_more"
  # A failed awk leaves no hits, so every deny and ask rule reads as missing, as a failed check of one rule did.
  rule_hits=$(CHECKS="$rule_checks" awk '
    BEGIN {
      n = split(ENVIRON["CHECKS"], C, "\n")
      for (i = 1; i <= n; i++) { t = index(C[i], "\t"); L[i] = substr(C[i], 1, t - 1); R[i] = substr(C[i], t + 1) }
      N[1] = "deny"; N[2] = "ask"; N[3] = "allow"
    }
    {
      for (k = 1; k <= 3; k++) {
        name = N[k]
        if ($0 ~ "\"" name "\"[[:space:]]*:[[:space:]]*\\[") { on[name] = 1; continue }
        if (on[name] && $0 ~ /\]/) on[name] = 0
        if (on[name]) for (i = 1; i <= n; i++) if (L[i] == name && index($0, "\"" R[i] "\"")) found[i] = 1
      }
    }
    END { for (i = 1; i <= n; i++) if (found[i]) print L[i] "\t" R[i] }
  ' "$settings") || rule_hits=""
  for rule in 'Read(**/.env)' 'Read(**/.env.local)' 'Read(**/*.pem)' 'Read(**/*.key)' 'Read(./secrets/**)' 'Bash(sh)' 'Bash(bash)' 'Bash(bash -s *)' 'Bash(sh -s *)' 'Bash(eval *)'; do
    if ! rule_in_list "$settings" deny "$rule"; then echo "DENY RULE MISSING: $rule is not in $settings permissions.deny; restore it from the scaffold" >&2; drift=1; fi
  done
  for rule in 'Bash(curl *)' 'Bash(wget *)'; do
    if ! rule_in_list "$settings" ask "$rule"; then echo "ASK RULE MISSING: $rule is not in $settings permissions.ask; restore it from the scaffold" >&2; drift=1; fi
  done
  for rule in 'Bash(curl *)' 'Bash(wget *)'; do
    if rule_in_list "$settings" allow "$rule"; then echo "ASK RULE WEAKENED: $rule is in $settings permissions.allow; remove it so the agent asks first" >&2; drift=1; fi
  done
fi
[ "$listed" -gt 0 ] || { echo "verify-harness: $gates lists no gate" >&2; exit 2; }

[ "$unfilled" -eq 0 ] || { echo "❌ $manifest still has unfilled origin_hash placeholders — finish Step E" >&2; exit 2; }
[ "$checked" -gt 0 ] || { echo "❌ verify-harness checked zero enforcement-layer entries — manifest empty or malformed" >&2; exit 2; }
if [ "$drift" -ne 0 ]; then
  echo "❌ harness integrity drift. Restore each file listed above from git (git checkout <merge-base> -- <file>). If the change is intentional, a human runs: bash .claude/regen-harness.sh" >&2
  exit 1
fi
echo "✓ harness integrity OK ($checked enforcement files)"
