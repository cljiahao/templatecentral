#!/usr/bin/env bash
# Behavioural test: a harness refresh recognises a seeded file whose bytes match ANY released version (pristine-hashes.txt, superseded-seeded.txt), not only the newest.
# Three effects, each with a body an older release shipped (tests/fixtures/pristine-history/, taken from the release tag) and the plugin's real lists:
#   1. harness-merge.sh replaces an unedited verify-harness.sh of release 5.7.0, and harness-refresh.sh replaces an unedited session-context.sh of release 6.0.0
#   2. a retired hook (post-edit-typecheck.sh 5.0.1, post-tool-failure.sh 5.7.0) is removed with its record in one apply
#   3. the base copy of the removed file goes with it
# One ok/FAIL line per assertion. Run from the repo root; foreground only.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
FIX="$ROOT/tests/fixtures/pristine-history"
TPL_VH="$ROOT/skills/scaffold/shared/template/.claude/verify-harness.sh"
T=$(mktemp -d "${TMPDIR:-/tmp}/pristhist.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output"; fail=1 ;; *) echo "ok   $1" ;; esac; }
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
mkdir -p "$T/bin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
mkdir -p "$T/nodebin" && ln -s "$(command -v node)" "$T/nodebin/node"
RUNPATH="$T/bin:$T/nodebin:/usr/bin:/bin"

# The plugin copy keeps the real lists; only the live check is stubbed, because a fixture has no installed toolchain.
mkdir -p "$T/plug/skills/migrate" "$T/plug/skills/scaffold"
cp -R "$ROOT/skills/migrate/general" "$T/plug/skills/migrate/general"
cp -R "$ROOT/skills/scaffold/." "$T/plug/skills/scaffold/"
cp -R "$ROOT/.claude-plugin" "$T/plug/.claude-plugin"
printf '#!/usr/bin/env bash\nexit 0\n' >"$T/plug/skills/migrate/general/harness-live.sh"
GEN="$T/plug/skills/migrate/general"
run() { local d=$1; shift; PATH="$RUNPATH" bash "$GEN/harness-refresh.sh" "$d" "$@" 2>&1; }
commit() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2" >/dev/null 2>&1; true); }
mkdir -p "$T/py"
cat >"$T/py/oneline.py" <<'PYMOD'
import json
def dump(j, path):
    ents = ",\n".join('    "%s": { "origin_hash": "%s", "path": "%s" }' % (k, v["origin_hash"], v["path"]) for k, v in j["seeded_files"].items())
    head = "".join('  %s: %s,\n' % (json.dumps(k), json.dumps(v)) for k, v in j.items() if k != "seeded_files")
    open(path, "w").write('{\n%s  "seeded_files": {\n%s\n  }\n}\n' % (head, ents))
PYMOD
export PYTHONPATH="$T/py"

# seed <dir>: a nestjs project adopted at route adopt, committed, the recorded version old
seed() {
  local d=$1 p
  mkdir -p "$d"
  for p in base stack agents settings late; do TC_STACK=nestjs TC_PART=$p bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed part $p"; fail=1; return 1; }; done
  TC_STACK=nestjs TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed ci"; fail=1; return 1; }
  TC_STACK=nestjs TC_PART=adopt bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed adopt"; fail=1; return 1; }
  echo '{"dependencies":{"@nestjs/core":"1"}}' >"$d/package.json"
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  mkdir -p "$d/.claude/skills/nest-verify"; printf -- '---\nname: nest-verify\n---\n' >"$d/.claude/skills/nest-verify/SKILL.md"
  TC_ROUTE=adopt TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed manifest"; fail=1; return 1; }
  sed -i.bak 's/__TC_PROJECT_TITLE__/Demo App/' "$d/docs/CONSTITUTION.md" && rm -f "$d/docs/CONSTITUTION.md.bak"
  sed -i.bak 's/"templatecentral_version": *"[^"]*"/"templatecentral_version": "0.0.9"/' "$d/.claude/harness.json" && rm -f "$d/.claude/harness.json.bak"
  (cd "$d" && git init -q -b main && mkdir -p .claude/.harness-base)
}
# record <dir> <path> <body file>: the file as an older release seeded it: on disk, in the base snapshot, in the manifest and in seeded-paths.txt
record() {
  local d=$1 path=$2 body=$3
  mkdir -p "$d/$(dirname "$path")" "$d/.claude/.harness-base/$(dirname "$path")"
  cp "$body" "$d/$path"; chmod +x "$d/$path"; cp "$body" "$d/.claude/.harness-base/$path"
  (cd "$d" && python3 - "$path" "$(sha "$body")" <<'PY'
import json, sys
import oneline
j = json.load(open(".claude/harness.json"))
j["seeded_files"][sys.argv[1]] = {"origin_hash": sys.argv[2], "path": sys.argv[1]}
oneline.dump(j, ".claude/harness.json")
PY
  )
  printf '%s\n' "$path" >>"$d/.claude/seeded-paths.txt"
}
exists() { [ -e "$1" ] && echo yes || echo no; }

echo "== 1a harness-merge replaces an unedited verify-harness.sh of release 5.7.0"
mkdir -p "$T/m/.claude"; cp "$FIX/verify-harness.v5.7.0.body" "$T/m/.claude/verify-harness.sh"; cp "$TPL_VH" "$T/m/.claude/verify-harness.sh.templatecentral-new"
out=$(bash "$GEN/harness-merge.sh" "$T/m" .claude/verify-harness.sh 2>&1); rc=$?
check "1a merge exits 0" 0 "$rc"
contains "1a merge names the older release" "unedited older release" "$out"
check "1a the file is the new version" "$(sha "$TPL_VH")" "$(sha "$T/m/.claude/verify-harness.sh")"
check "1a the sidecar is gone" no "$(exists "$T/m/.claude/verify-harness.sh.templatecentral-new")"
# control: one edited line keeps the refusal
{ cat "$FIX/verify-harness.v5.7.0.body"; echo 'echo "guard=project-extra"'; } >"$T/m/.claude/verify-harness.sh"; cp "$TPL_VH" "$T/m/.claude/verify-harness.sh.templatecentral-new"
bash "$GEN/harness-merge.sh" "$T/m" .claude/verify-harness.sh >/dev/null 2>&1; check "1a control: an edited copy is refused" 1 $?

echo "== 1b harness-refresh replaces an unedited session-context.sh of release 6.0.0"
seed "$T/r1" || exit 1
record "$T/r1" .claude/hooks/session-context.sh "$FIX/session-context.v6.0.0.body"; commit "$T/r1" seed
out=$(run "$T/r1")
contains "1b the plan replaces the old hook" "REPLACE" "$(printf '%s\n' "$out" | grep 'session-context.sh')"
absent "1b the old hook is not held as modified" "MODIFIED .claude/hooks/session-context.sh" "$out"
run "$T/r1" --apply >/dev/null
check "1b apply leaves no sidecar" no "$(exists "$T/r1/.claude/hooks/session-context.sh.templatecentral-new")"
check "1b the hook is the current template" "$(sha "$ROOT/skills/scaffold/shared/template/.claude/hooks/session-context.sh")" "$(sha "$T/r1/.claude/hooks/session-context.sh")"

echo "== 2 retired hooks of older releases are removed with their record, and 3 their base copy goes too"
seed "$T/r2" || exit 1
record "$T/r2" .claude/hooks/post-edit-typecheck.sh "$FIX/post-edit-typecheck.v5.0.1.body"
record "$T/r2" .claude/hooks/post-tool-failure.sh "$FIX/post-tool-failure.v5.7.0.body"
commit "$T/r2" seed
out=$(run "$T/r2" --apply)
for h in post-edit-typecheck post-tool-failure; do
  contains "2 apply removes $h.sh" "removed  .claude/hooks/$h.sh" "$out"
  check "2 $h.sh is gone" no "$(exists "$T/r2/.claude/hooks/$h.sh")"
  check "2 $h.sh record is dropped" 0 "$(grep -c "\"path\": \".claude/hooks/$h.sh\"" "$T/r2/.claude/harness.json")"
  check "3 $h.sh base copy is gone" no "$(exists "$T/r2/.claude/.harness-base/.claude/hooks/$h.sh")"
  absent "2 $h.sh is not kept for you" "kept     .claude/hooks/$h.sh" "$out"
done
# control: an edited retired hook is project content and stays
seed "$T/r3" || exit 1
record "$T/r3" .claude/hooks/post-tool-failure.sh "$FIX/post-tool-failure.v5.7.0.body"
echo '# mine' >>"$T/r3/.claude/hooks/post-tool-failure.sh"; commit "$T/r3" seed
run "$T/r3" --apply >/dev/null
check "2 control: an edited retired hook stays" yes "$(exists "$T/r3/.claude/hooks/post-tool-failure.sh")"

echo "== 4 a hash released for one path proves nothing for another path"
seed "$T/r4" || exit 1
record "$T/r4" .claude/hooks/protect-files.sh "$FIX/session-context.v6.0.0.body"; commit "$T/r4" seed
out=$(run "$T/r4")
absent "4 the foreign body is not planned as a replacement" "REPLACE   .claude/hooks/protect-files.sh" "$out"
contains "4 the foreign body is held as modified" "MODIFIED" "$(printf '%s\n' "$out" | grep 'protect-files.sh')"
run "$T/r4" --apply >/dev/null
check "4 apply leaves the foreign body in place" "$(sha "$FIX/session-context.v6.0.0.body")" "$(sha "$T/r4/.claude/hooks/protect-files.sh")"

echo "== 5 gen-pristine-hashes.sh keys each pre-7 hash by its own label (an empty block shifts nothing)"
GP="$T/gp"
mkdir -p "$GP/skills/migrate/general" "$GP/skills/scaffold/shared"
cp "$ROOT/skills/migrate/general/gen-pristine-hashes.sh" "$GP/skills/migrate/general/"
cp "$ROOT/skills/scaffold/shared/strip-stack-blocks.sh" "$GP/skills/scaffold/shared/"
# shellcheck disable=SC2016 # the backticks are literal kit-doc markup
printf '%s\n' '**`first.txt`**' '```' 'body first' '```' '' '**`empty.txt`**' '```' '```' '' '**`last.txt`**' '```' 'body last' '```' >"$GP/skills/scaffold/shared/harness-kit.md"
(cd "$GP" && git init -q -b main && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm kit && git tag v6.0.0)
out=$(bash "$GP/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); check "5 generator writes the list from a pre-7 tag with an empty block" 0 $?
PL="$GP/skills/migrate/general/pristine-hashes.txt"
body_sha() { printf '%s\n' "$1" | { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi; } | cut -d' ' -f1; }
check "5 first.txt row carries the hash of its own body" "$(body_sha 'body first')	6.0.0	first.txt" "$(grep 'first.txt$' "$PL")"
check "5 last.txt row (after the empty block) carries the hash of its own body" "$(body_sha 'body last')	6.0.0	last.txt" "$(grep 'last.txt$' "$PL")"
check "5 the empty block has no row" 0 "$(grep -c 'empty.txt' "$PL")"
check "5 a hash is never listed under another block's path" 0 "$(awk -F '\t' -v h="$(body_sha 'body first')" '$1 == h && $3 != "first.txt"' "$PL" | wc -l | tr -d ' ')"

echo "== 6 an unedited check-route-logging.mjs of release 8.0.0 is replaced; one changed byte keeps it"
RL=scripts/check-route-logging.mjs
git -C "$ROOT" show "v8.0.0:skills/scaffold/nextjs/template/$RL" >"$T/rl.v8" || { echo "FAIL 6 fetch the release tags"; exit 1; }
for d in n1 n2; do mkdir -p "$T/$d/scripts"; cp "$T/rl.v8" "$T/$d/$RL"; done
printf ' ' >>"$T/n2/$RL"
out=$(run "$T/n1" --stack nextjs --route scaffold)
contains "6 the released body is planned as a replacement" "REPLACE" "$(printf '%s\n' "$out" | grep "$RL")"
out=$(run "$T/n2" --stack nextjs --route scaffold)
contains "6 control: an edited body is held as modified" "MODIFIED" "$(printf '%s\n' "$out" | grep "$RL")"

echo "== 7 every path the refresh plans has a row for the body each release shipped, on every stack"
for st in nextjs nestjs vite-react fastapi; do
  mkdir -p "$T/plan-$st/.github/workflows"
  : >"$T/plan-$st/.github/workflows/ci.yml"; : >"$T/plan-$st/azure-pipelines.yml"
  bash "$ROOT/skills/migrate/general/harness-refresh.sh" "$T/plan-$st" --stack "$st" --route scaffold 2>/dev/null |
    awk -v st="$st" '$1 ~ /^(SAME|REPLACE|MODIFIED|ADD)$/ { print st "\t" $2 }' >>"$T/planned"
done
cat >"$T/class.py" <<'PYCLASS'
# For every planned path, every body a release tag shipped must have a row. It reads the tags on its own, so it shares no code
# with gen-pristine-hashes.sh. Arguments: repo root, file of "stack<TAB>path" lines. Exit 1 lists tag, stack and path.
import hashlib
import re
import subprocess
import sys
import tempfile

ROOT, PLANNED = sys.argv[1], sys.argv[2]
GEN = ROOT + "/skills/migrate/general/"
SHARED = "skills/scaffold/shared/"
VARIANT = {"nextjs": "ts", "nestjs": "ts", "vite-react": "ts", "fastapi": "py"}
LABEL = re.compile(r"^(?:\*\*|#+ )`([^` ]+)`")


def git(*args):
    return subprocess.run(["git", "-C", ROOT, *args], check=True, capture_output=True).stdout


def sha(data):
    return hashlib.sha256(data).hexdigest()


def stripped(body, stack):
    if not re.search(rb"^\s*#\s*tc-(only|end)", body, re.M):
        return body
    script = ROOT + "/" + SHARED + "strip-stack-blocks.sh"
    with tempfile.NamedTemporaryFile() as f:
        f.write(body)
        f.flush()
        return subprocess.run(["bash", script, stack, f.name], check=True, capture_output=True).stdout


def fenced_after_label(text):
    """path -> bodies: the first fenced block after each line that names a file."""
    found, label, block = {}, None, None
    for line in text.split(b"\n"):
        if block is not None:
            if line.startswith(b"```"):
                found.setdefault(label, []).append(b"".join(x + b"\n" for x in block))
                label, block = None, None
            else:
                block.append(line)
        elif line.startswith(b"```"):
            if label:
                block = []
        else:
            text_line = line.decode("utf-8", "replace")
            m = LABEL.match(text_line)
            if m:
                label = m.group(1)
            elif text_line.startswith("#"):
                label = None
    return found


rows = {}
for name in ("pristine-hashes.txt", "superseded-seeded.txt"):
    for line in open(GEN + name, encoding="utf-8"):
        if line.startswith("#") or not line.strip():
            continue
        f = line.rstrip("\n").split("\t")
        rows.setdefault(f[2] if name == "pristine-hashes.txt" else f[1], set()).add(f[0])

planned = [tuple(x.split("\t")) for x in open(PLANNED, encoding="utf-8").read().split("\n") if x]
tags = [t for t in git("tag", "--list", "v[0-9]*.[0-9]*.[0-9]*").decode().split()]
if not tags or len({s for s, _ in planned}) != len(VARIANT):
    sys.exit("no release tags, or a stack with an empty plan")

missing, checked = [], 0
blobs = {}
for tag in tags:
    tree = {}
    for line in git("ls-tree", "-r", tag, "--", "skills/scaffold").decode().split("\n"):
        if line:
            meta, path = line.split("\t", 1)
            tree[path] = meta.split()[2]

    def read(path):
        oid = tree[path]
        if oid not in blobs:
            blobs[oid] = git("cat-file", "blob", oid)
        return blobs[oid]

    manifest = {}
    if SHARED + "template.manifest" in tree:
        for line in read(SHARED + "template.manifest").decode().split("\n"):
            f = line.split()
            if f and not line.startswith("#") and len(f) >= 3:
                top = f[0].split("/")
                n = 2 if top[0] == "template-ci" else 1
                dest = "/".join(top[n:])
                manifest[("/".join(top[:n]), dest[:-5] if dest.endswith(".tmpl") else dest)] = (f[0], f[2])
    docs = {}
    if not manifest:
        for stack in VARIANT:
            for path in tree:
                if path.endswith(".md") and path.startswith(("skills/scaffold/shared/", "skills/scaffold/%s/" % stack)):
                    for label, bodies in fenced_after_label(read(path)).items():
                        docs.setdefault((stack, label), []).extend(bodies)

    for stack, path in planned:
        v = VARIANT[stack]
        want = []
        if manifest:
            trees = ["template", "template-" + v, "template-settings-" + v, "template-late",
                     "template-ci/github-" + v, "template-ci/azure", "template-ci/azure-" + v]
            for t in trees:
                if (t, path) in manifest:
                    src, ph = manifest[(t, path)]
                    if SHARED + src in tree:
                        body = read(SHARED + src)
                        if ph != "-":
                            body = b"".join(x for x in body.splitlines(True) if b"__TC_" not in x)
                        want.append(body)
            if not want:
                for suffix in ("", ".tmpl"):
                    src = "skills/scaffold/%s/template/%s%s" % (stack, path, suffix)
                    if src in tree:
                        want.append(read(src))
        else:
            want = docs.get((stack, path), [])
        for body in want:
            checked += 1
            if sha(stripped(body, stack)) not in rows.get(path, ()):
                missing.append("%s\t%s\t%s" % (tag, stack, path))

print("checked %d released bodies, %d without a row" % (checked, len(missing)))
for line in missing:
    print(line)
sys.exit(1 if missing or not checked else 0)
PYCLASS
out=$(python3 "$T/class.py" "$ROOT" "$T/planned" 2>&1); rc=$?
[ "$rc" -eq 0 ] || printf '%s\n' "$out" | head -n 40
check "7 no planned path lacks a released body" 0 "$rc"

echo "== 8 --check fails when the stack-owned file's rows are missing"
git clone -q --shared "$ROOT" "$T/clone" || { echo "FAIL 8 clone"; exit 1; }
cp "$ROOT"/skills/migrate/general/{gen-pristine-hashes.sh,pristine-hashes.txt,superseded-seeded.txt} "$T/clone/skills/migrate/general/"
cp "$ROOT/skills/scaffold/shared/"{strip-stack-blocks.sh,template.manifest} "$T/clone/skills/scaffold/shared/"
bash "$T/clone/skills/migrate/general/gen-pristine-hashes.sh" --check >/dev/null 2>&1; check "8 control: the committed list is current" 0 $?
grep -v "$RL\$" "$T/clone/skills/migrate/general/pristine-hashes.txt" >"$T/short" && cp "$T/short" "$T/clone/skills/migrate/general/pristine-hashes.txt"
bash "$T/clone/skills/migrate/general/gen-pristine-hashes.sh" --check >/dev/null 2>&1; check "8 --check refuses the short list" 1 $?

# doc_body <tag> <doc> <path> <out>: the first fenced block after the line naming <path>, as releases before 7.0.0 shipped a seeded file
doc_body() { git -C "$ROOT" show "$1:skills/scaffold/$2" | awk -v l="**\`$3\`**" 'index($0, l) == 1 { a = 1; next } a && /^```/ { if (inb) exit; inb = 1; next } inb' >"$4"; [ -s "$4" ]; }

echo "== 9 an unedited docs/CONSTITUTION.md of releases 4.5.0 to 5.0.1 is replaced; an edited one is kept"
CON=docs/CONSTITUTION.md
for spec in v4.5.0:nestjs/source-files.md v4.6.0:nestjs/source-files.md v5.0.1:shared/harness-kit.md; do
  tag=${spec%%:*}
  doc_body "$tag" "${spec#*:}" "$CON" "$T/con.$tag" || { echo "FAIL 9 fetch $tag"; fail=1; continue; }
  seed "$T/c-$tag" || exit 1
  record "$T/c-$tag" "$CON" "$T/con.$tag"; commit "$T/c-$tag" seed
  cp -R "$T/c-$tag" "$T/ce-$tag"; printf 'Our own rule: every change has a ticket.\n' >>"$T/ce-$tag/$CON"; commit "$T/ce-$tag" edited
  out=$(run "$T/c-$tag" --apply)
  contains "9 $tag: apply replaces the unedited file" "wrote    $CON" "$out"
  check "9 $tag: no token is left in the file" 0 "$(grep -c '__TC_' "$T/c-$tag/$CON")"
  check "9 $tag: the project's title text is kept" 1 "$(grep -c 'invariants for \*\*\[Project Name\]\*\*' "$T/c-$tag/$CON")"
  check "9 $tag: the file has the current template's line count" "$(wc -l <"$ROOT/skills/scaffold/shared/template-late/$CON")" "$(wc -l <"$T/c-$tag/$CON")"
  out=$(run "$T/ce-$tag" --apply)
  contains "9 $tag control: an edited copy is held as modified" "MODIFIED" "$(printf '%s\n' "$out" | grep "$CON")"
  check "9 $tag control: the edit stays" 1 "$(grep -c 'every change has a ticket' "$T/ce-$tag/$CON")"
done

# The project has no record of the hook, so only the released list can prove it: a matching record in harness.json removes it on its own.
echo "== 10 the retired hooks as release 4.5.0 shipped them are removed with no record to lean on"
for h in post-edit-typecheck subagent-stop; do
  for st in nestjs nextjs vite-react fastapi; do
    d="$T/h45-$h-$st"
    doc_body v4.5.0 "$st/source-files.md" ".claude/hooks/$h.sh" "$T/$h.$st" || { echo "FAIL 10 fetch $st $h"; fail=1; continue; }
    seed "$d" || exit 1
    cp "$T/$h.$st" "$d/.claude/hooks/$h.sh"; cp -R "$d" "$d-edited"; echo '# mine' >>"$d-edited/.claude/hooks/$h.sh"
    commit "$d" seed; commit "$d-edited" seed
    out=$(run "$d" --apply)
    contains "10 $st: apply removes the 4.5.0 $h.sh" "removed  .claude/hooks/$h.sh" "$out"
    check "10 $st: $h.sh is gone" no "$(exists "$d/.claude/hooks/$h.sh")"
    run "$d-edited" --apply >/dev/null
    check "10 $st control: an edited $h.sh stays" yes "$(exists "$d-edited/.claude/hooks/$h.sh")"
  done
done

echo "== the generated lists are current and cover the fixtures"
for f in verify-harness.v5.7.0 session-context.v6.0.0 post-edit-typecheck.v5.0.1 post-tool-failure.v5.7.0; do
  h=$(sha "$FIX/$f.body")
  check "fixture $f is on a released list" yes "$(cat "$ROOT/skills/migrate/general/pristine-hashes.txt" "$ROOT/skills/migrate/general/superseded-seeded.txt" | grep -q "$h" && echo yes || echo no)"
done
exit "$fail"
