#!/usr/bin/env bash
# Harness merge: the safe "take the template" for one <path>.protostar-new (or older <path>.templatecentral-new) file that harness-refresh.sh --apply wrote beside an edited file.
# Usage: harness-merge.sh <project-dir> <path>      (<path> is one of the three below, relative to the project)
# Copying the new version over the project's file (mv, cp) loses the project's own content. This script is the only supported way to take it, and it handles three files:
#   .claude/settings.json    merged: every seeded deny rule, ask rule and hook is always present (a project variant of a seeded hook, or an older seeded entry, is replaced by the template's and named);
#                            the project's own deny, ask, allow rules, hooks and the closed list of top-level keys below are kept;
#                            refused when a project allow rule covers a seeded deny rule, when defaultMode is not default, plan or acceptEdits, or when a key is off the list
#                            a project hook entry whose executed script (the command, or the script right after an interpreter) is a file retired in superseded-seeded.txt is dropped when the file is gone, byte-identical to a shipped body, or equal to the origin_hash .claude/harness.json records for it (a file with other content stays wired, with a note)
#   CHANGELOG.md             refused when the project has one: its history is never replaced by the template
#   .claude/verify-harness.sh  replaced when it is an unedited older release (its sha256 is on pristine-hashes.txt or superseded-seeded.txt for this path),
#                            or equals the origin_hash .claude/harness.json records for it (the dropped lines are listed),
#                            or when the project's lines are all in the new version, in the same order and no more often; otherwise refused, naming each line
#                            (a CRLF file is refused with that cause named: convert it to LF first)
#                            when the replacement drops a NAME=value line (guard=...), each tracked file outside .claude/ that reads that name is named in a WARN, with the supported replacement; project code is never edited
# .claude/hooks/stop-checks.sh and lefthook.yml have no merge: the refusal names the one supported step (take the template whole, after a diff)
# Any other path is taken whole when .claude/harness.json records it as seeded and the project's file is that recorded copy (or a shipped release body): the project never edited it, so the template replaces it,
# the manifest row gets the new hash (and the .claude/.harness-base copy follows; a merged settings.json or verify-harness.sh refreshes its base copy too), so the file stays a seeded file: the comment-shape and test-budget skips and verify-harness.sh read it as seeded again.
# A path the template seeds (a file in a scaffold template tree, under scripts/, .lefthook/ or .claude/) but .claude/harness.json does not record (a project adopted or seeded before the manifest) is handled the same way for every such file: byte-identical to the template, or a shipped release body, it is taken and recorded;
# one that holds project edits is refused with the exact diff and take commands, and `harness-merge.sh <project> <path> --take-seeded` replaces it with the template (the edits are gone) and adds the manifest row. The flag is never implied.
# A file that differs from the recorded copy holds the project's edits and is refused: merge it by hand. A template with a __TC_ placeholder is refused too (the refresh fills those). A refusal writes nothing and removes nothing (the new-version file stays). A merge writes through a temp file and one rename, then removes the new-version file.
# The kept top-level settings keys can act: "env" sets environment variables for the tools Claude Code starts, and "statusLine" names a command Claude Code runs. They stay on the closed list
# because they are the project's own settings, not a guard; the merge copies them as the project wrote them, so review them in the diff.
# A broad project allow rule (Bash(*), a bare Read) covers a seeded deny rule, so the settings merge refuses until a human removes or narrows it; the merge never edits it.
# It never edits .claude/harness.json: the merged file differs from its recorded hash until a human runs .claude/regen-harness.sh, which is the human check of the merge.
# The take-the-template path for any other path reads the recorded hash with python3; without python3 it finds none and refuses (fail-safe: merge by hand).
# Exit 0 merged, 1 refused, 2 usage error. Needs bash 3.2+, cmp, awk, mv, and python3 for settings.json. No secret or .env file is read.
set -u

NEWSUF=.protostar-new
# The name an older release wrote: still read, never written.
OLDSUF=.templatecentral-new
die() { echo "harness-merge: $1" >&2; exit 2; }
refuse() { echo "harness-merge: refused: $1" >&2; echo "harness-merge: nothing was written or removed." >&2; exit 1; }

[ $# -eq 2 ] || { [ $# -eq 3 ] && [ "$3" = --take-seeded ]; } || die "usage: harness-merge.sh <project-dir> <path> [--take-seeded]"
PROJ=$1
REL=$2
TAKE_SEEDED=0
[ "${3:-}" != --take-seeded ] || TAKE_SEEDED=1
[ -d "$PROJ" ] || die "no such project directory: $PROJ"
if ! P=$(cd -P -- "$PROJ" 2>/dev/null && pwd -P); then die "cannot enter $PROJ"; fi
NL='
'
TAKE=0
case "$REL" in *"$NL"*|/*|..|../*|*/..|*/../*|'') die "bad path: $REL" ;; esac
[ "$P" != / ] || die "the project directory is the filesystem root"
# Two new versions for one path: which one is meant is the person's call, so neither is read, overwritten or removed.
SUF=$NEWSUF
if [ -e "$P/$REL$OLDSUF" ] || [ -L "$P/$REL$OLDSUF" ]; then
  if [ -e "$P/$REL$NEWSUF" ] || [ -L "$P/$REL$NEWSUF" ]; then refuse "both $REL$OLDSUF and $REL$NEWSUF wait: compare them, delete the one you do not want, then run this again"; fi
  SUF=$OLDSUF
fi
case "$REL" in
  .claude/settings.json|CHANGELOG.md|.claude/verify-harness.sh) ;;
  .claude/hooks/stop-checks.sh|lefthook.yml)
    refuse "$REL has no line merge: a merge would keep your lines the template dropped. Run: diff $REL $REL$SUF; then take the template whole with: mv -f $REL$SUF $REL (your own content in $REL is replaced, so first keep it: cp $REL $REL.mine, and after the mv copy your own jobs or steps from $REL.mine into the new file; for stop-checks.sh put project steps in .claude/hooks/local/), then run: bash .claude/regen-harness.sh. Until regen-harness.sh has run, verify-harness.sh can print MISSING for a retired hook: that is the stale record, not a lost file" ;;
  *)
    # Any other path is taken whole only when it is a seeded file the manifest records and the project never changed it (checked below, once the files are read).
    case "$REL" in *\"*|*\\*|*"	"*) refuse "$REL has no safe merge here; merge $REL$SUF into it by hand and delete the $SUF file" ;; esac
    TAKE=1 ;;
esac
SC=$REL$SUF

# The changelog refusal comes first, so no unrelated message (a symlink, a missing sidecar) hides the real reason.
if [ "$REL" = CHANGELOG.md ] && { [ -e "$P/$REL" ] || [ -L "$P/$REL" ]; }; then
  refuse "CHANGELOG.md holds your project's history; the template version is never taken over it. Keep your file and delete $SC. To use a line of the template, copy that line by hand."
fi

# Every parent of the target must be a real directory, and neither file may be a link.
if [ -L "$P/.claude" ]; then refuse ".claude is a symlink"; fi
for f in "$REL" "$SC"; do
  if [ -L "$P/$f" ]; then refuse "$f is a symlink"; fi
done
if [ "$TAKE" -eq 1 ]; then
  # The take path writes beside the target and into .claude: no parent directory of the target may be a link, so no write leaves the project.
  pd=$(dirname -- "$REL"); acc=
  if [ "$pd" != . ]; then
    oldifs=$IFS; IFS=/
    for comp in $pd; do
      acc=${acc:+$acc/}$comp
      case "$comp" in ''|.|..) IFS=$oldifs; refuse "$REL has a path part that is not a plain directory name" ;; esac
      if [ -L "$P/$acc" ]; then IFS=$oldifs; refuse "$acc is a symlink, so a write to $REL could leave the project"; fi
    done
    IFS=$oldifs
  fi
  [ ! -L "$P/.claude/.harness-base" ] || refuse ".claude/.harness-base is a symlink"
  # the base copy lives under .harness-base/<dir>: no folder on that path may be a link either
  if [ "$pd" != . ]; then
    acc=; oldifs=$IFS; IFS=/
    for comp in $pd; do
      acc=${acc:+$acc/}$comp
      if [ -L "$P/.claude/.harness-base/$acc" ]; then IFS=$oldifs; refuse ".claude/.harness-base/$acc is a symlink, so the base copy of $REL could leave the project"; fi
    done
    IFS=$oldifs
  fi
fi
[ -f "$P/$SC" ] || refuse "$SC does not exist: run harness-refresh.sh --apply first, it writes that file"
[ -f "$P/$REL" ] || refuse "$REL does not exist, so there is nothing to merge into; copy $SC to $REL by hand if you want the template as it is"

# Temp files live beside the target so the final rename never crosses a filesystem.
TMPF=
trap '[ -z "$TMPF" ] || rm -f -- "$TMPF"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
dir=$(dirname -- "$P/$REL")
TMPF=$(mktemp "$dir/.tc-merge.XXXXXX") || die "cannot create a temp file in $dir"

sha_of() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
mode_of() { if stat -f %Lp -- "$1" >/dev/null 2>&1; then stat -f %Lp -- "$1"; else stat -c %a -- "$1"; fi; }

# recorded_hash: the origin_hash that the project's .claude/harness.json records for $REL (empty when unreadable or absent).
recorded_hash() {
  local hj=$P/.claude/harness.json
  [ -f "$hj" ] && [ ! -L "$hj" ] || return 0
  if command -v python3 >/dev/null 2>&1; then
    python3 -I -c 'import json, sys
try:
    d = json.load(open(sys.argv[1], encoding="utf-8"))
    e = d["seeded_files"]
    r = e.get(sys.argv[2]) or next((v for v in (e.values() if isinstance(e, dict) else e) if isinstance(v, dict) and v.get("path") == sys.argv[2]), None)
    print(r["origin_hash"] if r else "")
except Exception:
    pass' "$hj" "$REL" 2>/dev/null
  else
    awk -v k="\"$REL\"" 'index($0, k) && /: *[{]/ { b = 1; next } b && /"origin_hash"/ { sub(/.*"origin_hash"[^"]*"/, ""); sub(/".*/, ""); print; exit } b && /[}]/ { exit }' "$hj"
  fi
}

# dropped_refs <lines>: for each column-0 NAME= key among the dropped lines, the tracked files outside .claude/ that mention NAME=, as "  file:line: text" (at most 10 per key; none when the project is not a git checkout).
dropped_refs() {
  local key
  command -v git >/dev/null 2>&1 && git -C "$P" rev-parse --is-inside-work-tree >/dev/null 2>&1 || return 0
  printf '%s\n' "$1" | sed -n 's/^\([A-Za-z_][A-Za-z0-9_]*\)=.*/\1/p' | sort -u | while IFS= read -r key; do
    (cd "$P" && git ls-files -z -- . ':(exclude).claude' | xargs -0 grep -HnIE -- "(^|[^A-Za-z0-9_])$key=" 2>/dev/null) | head -n 10 | cut -c1-160 |
      awk -v k="$key" '{ printf "  %s  (reads %s=)\n", $0, k }'
  done
}

finish() {
  # <msg>: the temp file holds the merged content; give it the target's mode, rename it into place, remove the sidecar.
  local m same=0
  if [ "$REL" = .claude/settings.json ] && cmp -s -- "$TMPF" "$P/$REL"; then same=1; fi
  m=$(mode_of "$P/$REL") || m=644
  chmod -- "$m" "$TMPF" || refuse "cannot set the mode of the merged file"
  mv -f -- "$TMPF" "$P/$REL" || refuse "cannot write $REL"
  TMPF=
  # The base copy is what the next refresh merges from, so it follows the template just merged in. A link on its path is not written through: it could leave the project.
  basef=$P/.claude/.harness-base/$REL
  if [ -f "$basef" ] && [ ! -L "$basef" ] && [ ! -L "$P/.claude/.harness-base" ] && [ ! -L "$P/.claude/.harness-base/.claude" ]; then cp -- "$P/$SC" "$basef" || echo "harness-merge: WARNING: could not update $basef; run bash scripts/check-harness-base.sh" >&2; fi
  if rm -f -- "$P/$SC" && [ ! -e "$P/$SC" ]; then
    echo "$1 Replaced $REL and removed $SC."
  else
    echo "$1 Replaced $REL."
    echo "harness-merge: WARNING: could not remove $SC; delete it yourself." >&2
  fi
  # No byte changed, so the next refresh sees no review and reports MODIFIED again; --keep records the decision.
  if [ "$same" -eq 1 ]; then
    printf 'No byte of %s changed, so the next refresh would report it MODIFIED again. To settle it, run: bash %q %q --keep %s (then run --apply again)\n' "$REL" "$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/harness-refresh.sh" "$PROJ" "$REL"
  fi
}

case "$REL" in
  CHANGELOG.md)
    refuse "CHANGELOG.md does not exist, so there is nothing to merge into; copy $SC to $REL by hand if you want the template as it is" ;;

  .claude/verify-harness.sh)
    # A CR in either file means CRLF endings: every line would differ from the other file, so name the cause instead of listing every line.
    cr=$(printf '\r')
    for f in "$REL" "$SC"; do
      if grep -q -- "$cr" "$P/$f"; then refuse "$f has CRLF line endings, so every line would differ; convert it to LF (tr -d '\\r' < $f > $f.lf && mv $f.lf $f), then run this again"; fi
    done
    # An unedited older seeded copy is the template with nothing of the project's in it: its sha256 is on the released list (or the superseded list) for this path.
    # It is replaced without the line check, because an older release may hold lines the new version dropped.
    GEN=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    have_sha=$(sha_of "$P/$REL") || have_sha=
    rel_how=
    if [ -n "$have_sha" ] && awk -F '\t' -v h="$have_sha" -v p="$REL" '
        FILENAME ~ /pristine-hashes[.]txt$/ && $1 == h && $3 == p && $4 != "masked" { f = 1 }
        FILENAME ~ /superseded-seeded[.]txt$/ && $1 == h && $2 == p { f = 1 }
        END { exit !f }' "$GEN/pristine-hashes.txt" "$GEN/superseded-seeded.txt" 2>/dev/null; then
      rel_how="your file is an unedited older release of it"
    elif [ -n "$have_sha" ] && [ "$(recorded_hash)" = "$have_sha" ]; then
      # The project's own .claude/harness.json records this exact file as its seeded copy (the file is what was seeded or re-baselined with regen-harness.sh), so the template replaces it.
      # A re-baseline (regen-harness.sh) overwrites origin_hash with the file's current hash, so an edit that was re-baselined reads as the seeded copy.
      # This is correct: regen-harness.sh is human-run, accepting the file as seeded is that human's decision, and the original hash is not kept anywhere to compare with.
      # The dropped lines below are the safeguard: its lines that the template lacks are named, never dropped silently.
      rel_how="your file is the copy .claude/harness.json records as seeded"
    fi
    if [ -n "$rel_how" ]; then
      lost=$(awk 'NR == FNR { seen[$0] = 1; next } !($0 in seen) && $0 !~ /^[[:space:]]*$/ { print }' "$P/$SC" "$P/$REL")
      cp -- "$P/$SC" "$TMPF" || refuse "cannot copy $SC"
      msg="replaced $REL: $rel_how."
      if [ -n "$lost" ]; then
        nlost=$(printf '%s\n' "$lost" | wc -l | tr -d ' ')
        msg="$msg The template does not hold these $nlost line(s) of the old file, so they are gone; put one back by hand if the project needs it:
$(printf '%s\n' "$lost" | cut -c1-160 | head -n 20 | awk '{ printf "  %s\n", $0 }')"
        if [ "$nlost" -gt 20 ]; then msg="$msg
  ... and $((nlost - 20)) more line(s) not shown"; fi
      fi
      # Any other dropped NAME=value line can be read by project code too: name each reader.
      refs=$(dropped_refs "$lost")
      if [ -n "$refs" ]; then
        msg="$msg
WARN: project files outside .claude/ read a line that the new $REL no longer holds, so they will fail until changed (this merge never edits project code):
$refs
  Replacement: the guarded files are listed by: bash scripts/gate-ratchet.sh --list-guarded HEAD"
      fi
      finish "$msg
Next, a human runs: bash .claude/regen-harness.sh && bash .claude/verify-harness.sh."
    else
    # Every line of the project's file must be a line of the new version, in the same order and no more often (an ordered subsequence): a line that
    # exists in the new version but sits elsewhere, or is repeated, is the project's own change and is refused too. The new version is read in full first.
    only=$(awk '
      NR == FNR { n++; t[n] = $0; seen[$0] = 1; next }
      { if (!($0 in seen)) { print "absent from the new version: " $0; next }
        j = pos + 1
        while (j <= n && t[j] != $0) j++
        if (j > n) { print "out of place or repeated: " $0; next }
        pos = j }
    ' "$P/$SC" "$P/$REL") || refuse "cannot compare the two files"
    if [ -n "$only" ]; then
      n=$(printf '%s\n' "$only" | wc -l | tr -d ' ')
      echo "harness-merge: refused: $REL holds $n line(s) that taking the template would drop or move:" >&2
      printf '%s\n' "$only" | awk '{ printf "  %s\n", $0 }' >&2
      echo "harness-merge: nothing was written or removed. Add those lines to $SC where they belong (or drop the ones you no longer need from $REL), then run this again." >&2
      exit 1
    fi
    cp -- "$P/$SC" "$TMPF" || refuse "cannot copy $SC"
    finish "merged $REL: every line of your file is in the new version, in order. Next, a human runs: bash .claude/regen-harness.sh && bash .claude/verify-harness.sh."
    fi ;;

  .claude/settings.json)
    command -v python3 >/dev/null 2>&1 || refuse "python3 is not installed; the settings merge needs it. Install python3, or merge $SC into $REL by hand."
    out=$(python3 -I - "$P/$SC" "$P/$REL" "$TMPF" "$P" "$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)/superseded-seeded.txt" <<'PY'
import hashlib, json, os, re, shlex, sys

tpl_path, proj_path, out_path, proj_dir, superseded_path = sys.argv[1:6]
KEEP = {"$schema", "env", "model", "statusLine", "outputStyle", "attribution", "includeCoAuthoredBy",
        "enabledPlugins", "extraKnownMarketplaces", "cleanupPeriodDays"}
PERM_KEYS = {"deny", "ask", "allow", "defaultMode"}
MODES = {"default", "plan", "acceptEdits"}
notes = []


class Refuse(Exception):
    pass


def load(path, what):
    def pairs(items):
        d = {}
        for k, v in items:
            if k in d:
                raise Refuse("%s repeats the key %r; remove the duplicate first" % (what, k))
            d[k] = v
        return d
    try:
        with open(path, encoding="utf-8") as f:
            data = json.load(f, object_pairs_hook=pairs)
    except Refuse:
        raise
    except Exception as e:
        raise Refuse("%s is not valid JSON (%s)" % (what, e))
    if not isinstance(data, dict):
        raise Refuse("%s is not a JSON object" % what)
    return data


def rule_list(obj, key, what):
    v = obj.get(key, [])
    if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
        raise Refuse("%s: permissions.%s must be a list of strings" % (what, key))
    return v


def split(rule):
    m = re.fullmatch(r"([A-Za-z_][\w.:-]*)(?:\((.*)\))?", rule, re.S)
    if not m:
        return rule, None
    return m.group(1), m.group(2)


def norm(spec):
    spec = spec.replace(":*", " *")
    if spec.startswith("./"):
        spec = spec[2:]
    return spec


def glob_re(spec):
    out = ""
    i = 0
    while i < len(spec):
        c = spec[i]
        if c == "*":
            while i < len(spec) and spec[i] == "*":
                i += 1
            out += ".*"
            continue
        out += re.escape(c)
        i += 1
    return re.compile(out, re.S)


def covers(allow, deny):
    """An allow rule covers a deny rule when it names the same tool and its pattern matches the deny pattern as text, or is bare."""
    at, asp = split(allow)
    dt, dsp = split(deny)
    if at != dt:
        return False
    if asp is None or asp.strip() == "":
        return True
    if dsp is None:
        return False
    a, d = norm(asp), norm(dsp)
    forms = {d}
    if d.startswith("**/"):
        forms.add(d[3:])
    cand = [a] + ([a[3:]] if a.startswith("**/") else [])
    return any(glob_re(x).fullmatch(f) for x in cand for f in forms)


def hook_entries(group):
    hs = group.get("hooks", []) if isinstance(group, dict) else []
    return hs if isinstance(hs, list) else []


def seeded_script_names(tpl_hooks):
    names = set()
    for groups in tpl_hooks.values():
        for g in groups:
            for h in hook_entries(g):
                for s in [h.get("command", "")] + list(h.get("args", []) or []):
                    m = re.search(r"\.claude/hooks/([^/\s\"']+)", str(s))
                    if m:
                        names.add(m.group(1))
    return names


def refs_seeded(h, names):
    for s in [h.get("command", "")] + list(h.get("args", []) or []):
        m = re.search(r"\.claude/hooks/([^/\s\"']+)", str(s))
        if m and m.group(1) in names:
            return m.group(1)
    return None


def retired_rows():
    """superseded-seeded.txt: project path -> sha256 set of the shipped bodies of every file a release no longer seeds under that name."""
    rows = {}
    try:
        with open(superseded_path, encoding="utf-8") as f:
            for line in f:
                c = line.rstrip("\n").split("\t")
                if len(c) >= 2 and not line.startswith("#") and c[1].startswith(".claude/hooks/"):
                    rows.setdefault(c[1], set()).add(c[0])
    except OSError:
        pass
    return rows


INTERPRETERS = {"bash", "sh", "zsh", "dash", "python", "python3", "node", "deno", "bun", "ruby", "perl"}


def executed_hook(h):
    """Name of the .claude/hooks/<name> file a hook entry executes, or None. Only the executed script counts: argv[0] itself, or the first non-option word after an interpreter (the seeded form is command "bash" plus args [path]; a one-string "bash path" is read the same way). A path that appears anywhere else (an option value, a later argument of a project tool) is not the executed script, so that entry is never dropped. Does not catch: a project wrapper script that itself calls the retired hook; its entry stays wired."""
    cmd = h.get("command", "")
    args = h.get("args", []) or []
    if not isinstance(cmd, str) or not isinstance(args, list):
        return None
    try:
        argv = shlex.split(cmd)
    except ValueError:
        argv = cmd.split()
    argv += [str(a) for a in args]
    if not argv:
        return None
    target = argv[0]
    if os.path.basename(target) in INTERPRETERS:
        target = None
        for a in argv[1:]:
            if a.startswith("-"):
                if a in ("-c", "-e", "-p", "--eval", "--print"):
                    return None
                continue
            target = a
            break
    if not target:
        return None
    m = re.fullmatch(r"(?:.*/)?\.claude/hooks/([^/\s]+)", target)
    return m.group(1) if m else None


def recorded_hash(rel):
    """The origin_hash the project's .claude/harness.json records for rel (the copy it was seeded or re-baselined with), or None."""
    hj = os.path.join(proj_dir, ".claude", "harness.json")
    try:
        if os.path.islink(hj):
            return None
        with open(hj, encoding="utf-8") as f:
            ent = json.load(f)["seeded_files"]
        rec = ent.get(rel) if isinstance(ent, dict) else None
        if rec is None:
            rec = next((v for v in (ent.values() if isinstance(ent, dict) else ent) if isinstance(v, dict) and v.get("path") == rel), None)
        return rec.get("origin_hash") if isinstance(rec, dict) else None
    except Exception:
        return None


def retired_hit(h, rows, seeded):
    """The retired hook script a project hook entry runs, when dropping the entry is safe: the file is gone, is byte-identical to a shipped body (refresh then removes it), or is byte-identical to the copy .claude/harness.json records as seeded (the project never changed it). A file with other content is the project's own and stays wired."""
    for name in [executed_hook(h)]:
        if not name or name in seeded:
            continue
        rel = ".claude/hooks/" + name
        if rel not in rows:
            continue
        fp = os.path.join(proj_dir, rel)
        if os.path.islink(fp):
            return None
        if not os.path.exists(fp):
            return rel
        try:
            with open(fp, "rb") as f:
                have = hashlib.sha256(f.read()).hexdigest()
        except OSError:
            return None
        if have in rows[rel] or have == recorded_hash(rel):
            return rel
        notes.append("kept your hook entry for %s: a release retired that file, but it differs from every shipped body and from the copy .claude/harness.json records, so it holds your own changes. Move them into a .claude/hooks/local/ script, then delete this entry and the file" % rel)
        return None
    return None


def entry_keys(data):
    """Each hook entry of a settings object with its event and matcher."""
    hooks = data.get("hooks") if isinstance(data, dict) else None
    out = []
    for ev, groups in (hooks.items() if isinstance(hooks, dict) else []):
        for g in groups if isinstance(groups, list) else []:
            out += [(ev, g.get("matcher"), h) for h in hook_entries(g)]
    return out


def released_entries():
    """Hook entries an older release seeded here: those of the project's settings.json or its .claude/.harness-base copy, each read only when its sha256 is a released one on pristine-hashes.txt. Anything unproven gives no entry, so the note keeps calling it the project's variant."""
    released = set()
    try:
        with open(os.path.join(os.path.dirname(superseded_path), "pristine-hashes.txt"), encoding="utf-8") as f:
            for line in f:
                c = line.rstrip("\n").split("\t")
                if len(c) == 3 and c[2] == ".claude/settings.json":
                    released.add(c[0])
    except OSError:
        return []
    out = []
    for fp in (proj_path, os.path.join(proj_dir, ".claude", ".harness-base", ".claude", "settings.json")):
        try:
            with open(fp, "rb") as f:
                raw = f.read()
            if hashlib.sha256(raw).hexdigest() in released:
                out += entry_keys(json.loads(raw.decode("utf-8")))
        except (OSError, ValueError):
            continue
    return out


def merge(tpl, proj):
    res = {}
    # permissions
    tperm = tpl.get("permissions", {})
    pperm = proj.get("permissions", {})
    if not isinstance(pperm, dict):
        raise Refuse("your settings.json: permissions is not an object")
    for k in pperm:
        if k not in PERM_KEYS:
            raise Refuse("your settings.json has permissions.%s, which this merge does not know; merge it by hand" % k)
    deny = list(rule_list(tperm, "deny", "the template"))
    for r in rule_list(pperm, "deny", "your settings.json"):
        if r not in deny:
            deny.append(r)
    ask = list(rule_list(tperm, "ask", "the template"))
    for r in rule_list(pperm, "ask", "your settings.json"):
        if r not in ask:
            ask.append(r)
    allow = list(rule_list(tperm, "allow", "the template"))
    tdeny = rule_list(tperm, "deny", "the template")
    for r in rule_list(pperm, "allow", "your settings.json"):
        bad = [d for d in tdeny if covers(r, d)]
        if bad:
            raise Refuse("your allow rule %r would weaken the seeded deny rule %r; remove that allow rule from .claude/settings.json" % (r, bad[0]))
        if r not in allow:
            allow.append(r)
    perms = {}
    if deny:
        perms["deny"] = deny
    if ask:
        perms["ask"] = ask
    if allow:
        perms["allow"] = allow
    if "defaultMode" in tperm:
        perms["defaultMode"] = tperm["defaultMode"]
    elif "defaultMode" in pperm:
        if pperm["defaultMode"] not in MODES:
            raise Refuse("your permissions.defaultMode %r is not one of default, plan, acceptEdits; it would weaken the guards" % (pperm["defaultMode"],))
        perms["defaultMode"] = pperm["defaultMode"]
    res["permissions"] = perms

    # hooks: the template's groups first and whole; the project's own hooks after them
    thooks = tpl.get("hooks", {})
    phooks = proj.get("hooks", {})
    if not isinstance(thooks, dict) or not isinstance(phooks, dict):
        raise Refuse("hooks is not an object in the template or in your settings.json")
    names = seeded_script_names(thooks)
    retired = retired_rows()
    current = entry_keys(tpl)
    older = released_entries()
    hooks = {ev: list(groups) for ev, groups in thooks.items()}
    for ev, groups in phooks.items():
        if not isinstance(groups, list):
            raise Refuse("your settings.json: hooks.%s is not a list" % ev)
        for g in groups:
            if not isinstance(g, dict) or not isinstance(g.get("hooks", []), list):
                raise Refuse("your settings.json: a group under hooks.%s is not an object with a hooks list" % ev)
            if g in hooks.get(ev, []):
                continue
            kept = []
            for h in hook_entries(g):
                if not isinstance(h, dict):
                    raise Refuse("your settings.json: a hook under hooks.%s is not an object" % ev)
                gone = retired_hit(h, retired, names)
                if gone:
                    notes.append("dropped your hook entry (%s) for %s: a release retired that file and you did not change it; delete the file (git rm) if the refresh keeps it" % (ev, gone))
                    continue
                hit = refs_seeded(h, names)
                if hit:
                    key = (ev, g.get("matcher"), h)
                    if key in older and key not in current:
                        notes.append("the older seeded entry of the hook %s (%s) was replaced by the template's" % (hit, ev))
                    elif key not in current:
                        notes.append("your variant of the seeded hook %s (%s) was replaced by the template's" % (hit, ev))
                else:
                    kept.append(h)
            if kept:
                ng = dict(g)
                ng["hooks"] = kept
                if ng in hooks.get(ev, []):
                    continue
                hooks.setdefault(ev, []).append(ng)
    if hooks:
        res["hooks"] = hooks

    # every other top-level key
    for k, v in tpl.items():
        if k not in ("permissions", "hooks"):
            if k in proj and proj[k] != v:
                notes.append("top-level key %s: the template's value replaced yours" % k)
            res[k] = v
    for k, v in proj.items():
        if k in ("permissions", "hooks") or k in tpl:
            continue
        if k not in KEEP:
            raise Refuse("your settings.json has the top-level key %r, which this merge does not know (it could switch a guard off); merge it by hand" % k)
        res[k] = v
    return res


def verify(tpl, res):
    """The merged file must hold every seeded rule and hook; a failure here is a bug, and nothing is written."""
    tperm = tpl.get("permissions", {})
    for key in ("deny", "ask"):
        for r in tperm.get(key, []):
            if r not in res.get("permissions", {}).get(key, []):
                raise Refuse("internal check: seeded %s rule %r missing from the merge" % (key, r))
    for ev, groups in tpl.get("hooks", {}).items():
        for g in groups:
            if g not in res.get("hooks", {}).get(ev, []):
                raise Refuse("internal check: a seeded %s hook is missing from the merge" % ev)
    if res.get("disableAllHooks") is True:
        raise Refuse("internal check: disableAllHooks is on")


try:
    tpl = load(tpl_path, "the new template settings.json")
    proj = load(proj_path, "your settings.json")
    res = merge(tpl, proj)
    verify(tpl, res)
    text = json.dumps(res, indent=2, ensure_ascii=False) + "\n"
    json.loads(text)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write(text)
except Refuse as e:
    print("REFUSED " + str(e))
    sys.exit(1)
perms = res.get("permissions", {})
pp = proj.get("permissions", {})
print("kept %d project deny, %d ask, %d allow rule(s); seeded deny %d, ask %d" % (
    len([r for r in pp.get("deny", []) if r not in tpl.get("permissions", {}).get("deny", [])]),
    len([r for r in pp.get("ask", []) if r not in tpl.get("permissions", {}).get("ask", [])]),
    len(pp.get("allow", [])),
    len(tpl.get("permissions", {}).get("deny", [])), len(tpl.get("permissions", {}).get("ask", []))))
for n in notes:
    print("note: " + n)
PY
    )
    rc=$?
    case "$out" in
      REFUSED*) refuse "${out#REFUSED }" ;;
    esac
    [ "$rc" -eq 0 ] || refuse "the settings merge failed; merge $SC into $REL by hand"
    [ -s "$TMPF" ] || refuse "the settings merge produced nothing"
    finish "merged $REL: $out
Check the diff (git diff $REL). Next, a human runs: bash .claude/regen-harness.sh && bash .claude/verify-harness.sh." ;;

  *)
    [ "$TAKE" -eq 1 ] || refuse "internal: no merge for $REL"
    HJF=$P/.claude/harness.json
    rec=$(recorded_hash)
    GEN=$(cd -P -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)
    have=$(sha_of "$P/$REL") || have=
    pristine=0
    if [ -n "$have" ] && awk -F '\t' -v h="$have" -v p="$REL" 'FILENAME ~ /pristine-hashes[.]txt$/ && $1 == h && $3 == p && $4 != "masked" { f = 1 } END { exit !f }' "$GEN/pristine-hashes.txt" 2>/dev/null; then pristine=1; fi
    INSERT=0
    if [ -z "$rec" ]; then
      # The template seeds this path (it wrote the sidecar) but the manifest has no row for it.
      INSERT=1
      # A sidecar proves nothing: the path must be one the templates seed (a file in a scaffold template tree, in the harness scope the refresh records: scripts/<name>, .lefthook/, .claude/).
      seeded_path=0
      case "$REL" in scripts/*/*) ;; scripts/*|.lefthook/*|.claude/*)
        for tdir in "$GEN"/../../scaffold/*/template*/; do
          if [ -f "$tdir$REL" ] && [ ! -L "$tdir$REL" ]; then seeded_path=1; break; fi
        done ;;
      esac
      [ "$seeded_path" -eq 1 ] || refuse "$REL is not a path the template seeds, so it is not taken or recorded (a $SC file does not make it one): merge it by hand, or keep your file and delete $SC"
      same_tpl=0; [ "$have" = "$(sha_of "$P/$SC")" ] && same_tpl=1
      if [ "$same_tpl" -eq 0 ] && [ "$pristine" -eq 0 ] && [ "$TAKE_SEEDED" -eq 0 ]; then
        refuse "$REL is a seeded path that .claude/harness.json does not record (the project predates the manifest, or adopted it), and it differs from the template, so it may hold your own changes. See them: diff $REL $SC. Keep your file with the refresh --keep step. To replace it with the template (your changes in $REL are lost) and record it: bash \"$GEN/harness-merge.sh\" \"$PROJ\" \"$REL\" --take-seeded"
      fi
    else
      [ "$TAKE_SEEDED" -eq 0 ] || refuse "$REL is recorded in .claude/harness.json, so --take-seeded does not apply: run the merge without it"
      if [ "$have" != "$rec" ] && [ "$pristine" -eq 0 ]; then
        refuse "$REL differs from the copy .claude/harness.json records as seeded, so it holds your own changes and taking the template would lose them: diff $REL $SC, merge the lines you need into $SC by hand, then take it with: mv -f $SC $REL and bash .claude/regen-harness.sh (a human step), or keep your file with the refresh --keep step"
      fi
    fi
    if grep -q '__TC_' "$P/$SC"; then refuse "$SC holds a __TC_ placeholder, which only the refresh fills; run harness-refresh.sh --apply, or merge by hand"; fi
    [ -f "$HJF" ] && [ ! -L "$HJF" ] || refuse ".claude/harness.json is missing or a symlink"
    newh=$(sha_of "$P/$SC") || refuse "cannot hash $SC"
    HJT=$(mktemp "$P/.claude/.tc-merge-hj.XXXXXX") || die "cannot create a temp file in $P/.claude"
    trap '[ -z "$TMPF" ] || rm -f -- "$TMPF"; [ -z "${HJT:-}" ] || rm -f -- "$HJT"' EXIT
    if [ "$INSERT" -eq 1 ]; then
      awk -v p="$REL" -v h="$newh" '
        { L[++m] = $0; if (index($0, "\"path\": \"" p "\"")) dup = 1 }
        END {
          if (dup) exit 3
          for (i = 1; i <= m; i++) { if (L[i] ~ /"seeded_files": [{]/) inf = 1; else if (inf && L[i] ~ /^  [}]/) { c = i; break } }
          if (!c) exit 3
          for (i = 1; i < c; i++) { line = L[i]; if (i == c - 1 && line !~ /,$/) line = line ","; print line }
          printf "    \"%s\": { \"origin_hash\": \"%s\", \"path\": \"%s\" }\n", p, h, p
          for (i = c; i <= m; i++) print L[i]
        }' "$HJF" >"$HJT" || refuse "cannot add the manifest row: .claude/harness.json has no seeded_files block in the one-line shape, or already has an entry for $REL (run bash .claude/regen-harness.sh by hand after taking the file)"
    else
      awk -v p="$REL" -v h="$newh" '
        { if (match($0, /"origin_hash": "[0-9a-f]*", "path": "/) && substr($0, RSTART + RLENGTH, length(p) + 1) == p "\"") {
            $0 = substr($0, 1, RSTART - 1) "\"origin_hash\": \"" h "\", \"path\": \"" substr($0, RSTART + RLENGTH); n++ }
          print }
        END { if (n != 1) exit 3 }' "$HJF" >"$HJT" || refuse "cannot record the new hash: .claude/harness.json has no single one-line entry for $REL (run bash .claude/regen-harness.sh by hand after taking the file)"
    fi
    cp -- "$P/$SC" "$TMPF" || refuse "cannot copy $SC"
    basef=$P/.claude/.harness-base/$REL
    if [ -L "$basef" ]; then refuse ".claude/.harness-base copy of $REL is a symlink"; fi
    chmod "$(mode_of "$HJF")" "$HJT" || refuse "cannot set the mode of the new .claude/harness.json"
    chmod -- "$(mode_of "$P/$REL")" "$TMPF" || refuse "cannot set the mode of the new $REL"
    # Manifest first, then the file; the old manifest is put back when the file cannot be replaced, so a failure leaves both as they were.
    HJB=$(mktemp "$P/.claude/.tc-merge-hb.XXXXXX") || die "cannot create a temp file in $P/.claude"
    trap '[ -z "$TMPF" ] || rm -f -- "$TMPF"; [ -z "${HJT:-}" ] || rm -f -- "$HJT"; [ -z "${HJB:-}" ] || rm -f -- "$HJB"' EXIT
    cp -p -- "$HJF" "$HJB" || refuse "cannot back up .claude/harness.json"
    mv -f -- "$HJT" "$HJF" || refuse "cannot write .claude/harness.json"
    HJT=
    if ! mv -f -- "$TMPF" "$P/$REL"; then
      mv -f -- "$HJB" "$HJF" && HJB= || echo "harness-merge: WARNING: could not restore .claude/harness.json from $HJB; run: bash .claude/regen-harness.sh (a human step)" >&2
      refuse "cannot write $REL (the manifest is as it was)"
    fi
    TMPF=
    rm -f -- "$HJB"; HJB=
    if [ -f "$basef" ]; then cp -- "$P/$SC" "$basef" || echo "harness-merge: WARNING: could not update $basef; run bash scripts/check-harness-base.sh" >&2; fi
    if rm -f -- "$P/$SC" && [ ! -e "$P/$SC" ]; then rmmsg="Replaced $REL and removed $SC."; else rmmsg="Replaced $REL."; echo "harness-merge: WARNING: could not remove $SC; delete it yourself." >&2; fi
    if [ "$INSERT" -eq 1 ]; then why="the manifest did not record it; it now has a row"; else why="your file matched the copy .claude/harness.json records as seeded (or a shipped release body), and the manifest row now holds the new hash"; fi
    echo "took the template for $REL: $why, so it stays a seeded file. $rmmsg Next: git add $REL .claude/harness.json (no regen-harness.sh step is needed for this file)."

esac
exit 0
