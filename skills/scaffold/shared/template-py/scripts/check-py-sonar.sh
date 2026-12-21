#!/usr/bin/env bash
# Sonar parity checks that ruff cannot make for Python: cognitive complexity (python:S3776, limit 15, by complexipy) and duplicated string literals (python:S1192, 3 or more uses of a literal of 5 or more characters, by scripts/check-dup-literals.py).
# Usage: bash scripts/check-py-sonar.sh (the pre-push runs it through scripts/gate-baselined.sh py-sonar, so an adopted project's recorded findings are forgiven and only new ones fail)
# Scope: src/ and the test folders from scripts/py-test-dirs.sh for complexity; src/ without test code for literals. Findings print one per line as "path:line: message" with the fix; exit 0 clean, 1 a finding, 2 it could not run or the ruff config below is wrong.
# The limits are fixed in this file and complexipy reads no config (--isolated) and honours no inline ignore comment (--no-ignore), so a project cannot loosen them from pyproject.toml or a comment; the ratchet gate and the protect-files hook guard this file.
# Fails closed: a missing complexipy or python3 is an error with the install command, never a skip.
# The ruff rules this gate relies on (C901, FIX001, FIX002, BLE, ASYNC, A) must stay in the lint select or extend-select array of the ruff config, and no ignore, extend-ignore, per-file-ignores, extend-per-file-ignores, external or unfixable entry may cover them (a per-file-ignores KEY that is a plain glob under .claude/, with no "..", is the harness's own files and is allowed). The config is parsed with tomllib (python3, stdlib) and the parsed tree is judged, so no TOML spelling hides a switch-off. The first of .ruff.toml, ruff.toml and pyproject.toml found is the file read; an "extend" key, a lint key the gate does not know, a file that does not parse and a python3 without tomllib all fail. Every one of these is a config failure that exits 2, never 1, so a gate baseline (which forgives only exit 1 findings) can never forgive a dropped rule.
# The nested-config walk skips .git, .venv, venv, node_modules, __pycache__, .tox, site-packages and the tool cache folders only outside src/; under src/ every folder is walked, so a config inside src/venv is refused even though ruff's default exclude would skip that folder (fail closed).
# Will not catch: findings recorded in the gate baseline at adoption until they grow (a count is per file, so a fixed finding swapped for a new one in the same file passes), a regular expression that backtracks badly (Sonar python:S5852 is a security hotspot reviewed by a person, not a gate), a literal repeated across files, a literal built by concatenation, complexity of code outside src/ and the test folders, git commit --no-verify locally (CI still runs it when wired).
set -uo pipefail
export LC_ALL=C

MAX_COMPLEXITY=15

cd "$(dirname "${BASH_SOURCE[0]}")/.." || { echo "check-py-sonar: cannot enter the project root" >&2; exit 2; }
[ -f .venv/bin/activate ] && . .venv/bin/activate
command -v python3 > /dev/null 2>&1 || { echo "check-py-sonar: python3 is not installed" >&2; exit 2; }
command -v complexipy > /dev/null 2>&1 || { echo "check-py-sonar: complexipy is not installed. Install it with: pip install -r requirements-dev.txt" >&2; exit 2; }
[ -d src ] || { echo "check-py-sonar: no src/ folder. Fix: run it from the project root, where src/ and pyproject.toml sit." >&2; exit 2; }

[ -f pyproject.toml ] || { echo "check-py-sonar: no pyproject.toml. Fix: run it from the project root, where src/ and pyproject.toml sit." >&2; exit 2; }
tests=$(bash scripts/py-test-dirs.sh) || exit 2
tmp=$(mktemp -d "${TMPDIR:-/tmp}/check-py-sonar.XXXXXX") || { echo "check-py-sonar: cannot create a temporary folder" >&2; exit 2; }
trap 'rm -rf "$tmp"' EXIT

fail=0
cfg=0
# ruff reads .ruff.toml, then ruff.toml, then pyproject.toml, and the first one found is the whole config, so that is the file judged here.
cfgfile=pyproject.toml
isrt=0
for f in ruff.toml .ruff.toml; do
  [ -f "$f" ] && { cfgfile=$f; isrt=1; }
done
# The ruff config is parsed with tomllib, so every TOML spelling of a header, key or string (spaced or quoted headers, dotted keys, inline tables, escapes) reads the same as the plain form, and the resulting tree is judged: the gated rules stay in select or extend-select, no ignore, extend-ignore, per-file-ignores, extend-per-file-ignores, external or unfixable entry covers one (a per-file-ignores KEY that is a plain glob under .claude/, with no ".." segment, is the harness's own files and is skipped with its value), no "extend" key points at a file this gate cannot see, and no key it does not know sits in the lint table. A file that does not parse, or a python3 without tomllib, exits 2.
cfgout=$(python3 -I - "$cfgfile" "$isrt" 2>&1 << 'PY'
import re, sys
f, isrt = sys.argv[1], sys.argv[2] == "1"
try:
    import tomllib
except ImportError:
    print("check-py-sonar: python3 has no tomllib, so the ruff config cannot be read. Fix: use the project .venv python3 (tomllib is in its standard library)")
    sys.exit(2)
try:
    with open(f, "rb") as h:
        d = tomllib.load(h)
except Exception as e:
    print("%s: does not parse as TOML (%s: %s). Fix: make it valid TOML" % (f, type(e).__name__, e))
    sys.exit(2)
out = []
def bad(m): out.append("%s: %s" % (f, m))
GATE = ["C901", "FIX001", "FIX002", "BLE", "ASYNC", "A"]
def hits(tok):
    # True when ignoring this selector switches off a gated rule: ALL, a prefix of the code, or the code with its digits.
    return tok == "ALL" or any(g.startswith(tok) and tok != "" or re.fullmatch(re.escape(g) + r"[0-9]*", tok) for g in GATE)
def strs(v):
    if isinstance(v, str): return [v]
    if isinstance(v, list): return [x for i in v for x in strs(i)]
    return []
def tbl(v, name):
    if isinstance(v, dict): return v
    bad("%s is not a table. Fix: write it as a TOML table" % name)
    return {}
if isrt: ruff = d
else:
    tool = tbl(d.get("tool", {}), "[tool]")
    ruff = tbl(tool.get("ruff", {}), "[tool.ruff]")
lint = tbl(ruff.get("lint", {}), "the lint table")
if "extend" in ruff or "extend" in lint:
    bad("\"extend\" is set, so another ruff config file is merged in that this gate cannot read. Fix: remove \"extend\" and keep the whole ruff config in one file")
KNOWN = {"select", "extend-select", "ignore", "extend-ignore", "per-file-ignores", "extend-per-file-ignores", "external", "unfixable", "fixable", "extend-fixable", "exclude", "future-annotations", "preview", "explicit-preview-rules", "task-tags", "typing-modules", "dummy-variable-rgx", "logger-objects", "allowed-confusables", "ignore-init-module-imports", "extend-safe-fixes", "extend-unsafe-fixes"}
PREF = ("flake8-", "pylint", "mccabe", "isort", "pydocstyle", "pycodestyle", "pyupgrade", "pep8-naming", "pyflakes", "pandas-vet", "ruff")
for k in lint:
    if k not in KNOWN and not k.startswith(PREF):
        bad("the lint table has the key \"%s\", which this gate does not know and which could carry rule codes. Fix: remove it or move it to a key ruff documents" % k)
sel = set()
for k in ("select", "extend-select"):
    # ruff uses the lint table value when it is set and ignores the legacy top-level one, so judge only the effective array.
    sel.update(strs(lint[k] if k in lint else ruff.get(k)))
for code in GATE:
    if code not in sel:
        bad("ruff rule %s is not in the lint select or extend-select array. Fix: add \"%s\" back to select (or extend-select), this gate needs it" % (code, code))
OKKEY = re.compile(r"^\.claude/[A-Za-z0-9_.*/-]*$")
def ign(tok, where):
    if hits(tok):
        bad("a ruff ignore names a rule this gate needs: \"%s\" (in %s). Fix: remove the code from the ignore list and fix the finding instead" % (tok, where))
for lvl in (ruff, lint):
    for k in ("ignore", "extend-ignore", "external", "unfixable"):
        for t in strs(lvl.get(k)): ign(t, k)
    for k in ("per-file-ignores", "extend-per-file-ignores"):
        pf = lvl.get(k, {})
        if not isinstance(pf, dict):
            bad("%s is not a table of glob = [codes]" % k); continue
        for glob, v in pf.items():
            if glob.startswith(".claude/"):
                if OKKEY.match(glob) and ".." not in glob: continue
                bad("the per-file-ignores key \"%s\" is not a plain .claude/ glob. Fix: use a glob of letters, digits, _ . * / - under .claude/ with no \"..\" segment, or remove the entry" % glob)
            for t in strs(v): ign(t, k)
ALLOWX = {".claude/.harness-base", "scripts/check-comments.py", "scripts/assertless_tests_py.py", "scripts/py-env.py", ".venv", "venv", "node_modules", ".git", "build", "dist", "__pycache__", ".tox", ".mypy_cache", ".ruff_cache", ".pytest_cache", "site-packages"}
for lvl in (ruff, lint):
    for k in ("exclude", "extend-exclude", "force-exclude"):
        if k not in lvl: continue
        v = lvl[k]
        if isinstance(v, bool) and k == "force-exclude": continue
        if not isinstance(v, list) or not all(isinstance(x, str) for x in v):
            bad("%s is not an array of paths. Fix: write it as an array of plain paths" % k); continue
        for e in v:
            if e.rstrip("/") not in ALLOWX:
                bad("%s lists \"%s\", which takes project code out of the gate. Fix: remove it; only the seeded harness files and build or vendor folders (.venv, node_modules, build, dist) may be excluded" % (k, e))
    for k in ("include", "extend-include"):
        if k in lvl:
            bad("%s is set, which can narrow the files ruff lints. Fix: remove it" % k)
SAFELINT = {"mccabe": {"max-complexity"}, "flake8-builtins": {"builtins-ignorelist", "builtins-allowed-modules", "builtins-strict-checking"}, "flake8-async": set(), "flake8-blind-except": set(), "flake8-fixme": set(), "flake8-todos": set()}
for lvl in (ruff, lint):
    for fam, allowed in SAFELINT.items():
        if fam not in lvl: continue
        t = tbl(lvl[fam], fam)
        for k, v in t.items():
            if k not in allowed:
                bad("the %s table has the key \"%s\", which this gate does not know and which could switch off a gated rule. Fix: remove it" % (fam, k))
            elif k == "max-complexity":
                if isinstance(v, bool) or not isinstance(v, int) or v > 15:
                    bad("mccabe max-complexity %r is above the limit 15 this gate needs. Fix: set max-complexity to 15 or lower" % (v,))
            elif k in ("builtins-ignorelist", "builtins-allowed-modules") and v != []:
                bad("%s.%s is not empty, which switches off the A rules for those names. Fix: remove it" % (fam, k))
import os
SKIP = {".git", ".venv", "venv", "node_modules", "__pycache__", ".tox", "site-packages", ".mypy_cache", ".ruff_cache", ".pytest_cache"}
for root, dirs, files in os.walk("."):
    # Under src/ nothing is skipped by name: a project that sets exclude = [] makes ruff lint src/venv, src/node_modules and the like and apply a config found there. Outside src/ the vendor and cache names stay skipped.
    insrc = root == "./src" or root.startswith("./src/")
    dirs[:] = sorted(x for x in dirs if (insrc or x not in SKIP) and os.path.join(root, x) != "./.claude/.harness-base" and not os.path.islink(os.path.join(root, x)))
    if root == ".": continue
    for fn in files:
        path = os.path.join(root, fn)[2:]
        if fn in ("ruff.toml", ".ruff.toml"): nested = True
        elif fn == "pyproject.toml":
            try:
                with open(path, "rb") as h: nested = "ruff" in tomllib.load(h).get("tool", {})
            except Exception:
                nested = True
        else: continue
        if nested:
            bad("%s is a nested ruff config, and ruff applies the nearest config to each file, so it can switch off a gated rule under its folder. Fix: remove it and keep the ruff config at the project root" % path)
print("\n".join(out))
sys.exit(0)
PY
)
prc=$?
if [ "$prc" -ne 0 ]; then
  echo "$cfgout"
  exit 2
fi
if [ -n "$cfgout" ]; then
  echo "$cfgout"
  fail=1
  cfg=1
fi

# $tests is a space separated list of folders (never user input), split on purpose.
# shellcheck disable=SC2086
complexipy --isolated --no-ignore --plain --cache-dir "$tmp/cache" --max-complexity-allowed "$MAX_COMPLEXITY" src/ $tests > "$tmp/cx.txt" 2> "$tmp/cx.err"
rc=$?
# complexipy exits 1 for a function over the limit; any other non-zero status is a failure to run.
if [ "$rc" -gt 1 ] || { [ "$rc" -ne 0 ] && [ ! -s "$tmp/cx.txt" ]; }; then
  echo "check-py-sonar: complexipy failed (exit $rc): $(head -n 3 "$tmp/cx.err" | tr '\n' ' ')" >&2
  exit 2
fi

# Each line is "path:line function score".
while read -r loc fn score; do
  [ -n "${score:-}" ] || continue
  if [ "$score" -gt "$MAX_COMPLEXITY" ] 2> /dev/null; then
    echo "${loc}: function '${fn}' has cognitive complexity ${score} (limit ${MAX_COMPLEXITY}). Fix: split it into smaller functions, or return early to remove nesting"
    fail=1
  fi
done < "$tmp/cx.txt"

python3 -I scripts/check-dup-literals.py src/ > "$tmp/dup.txt" 2> "$tmp/dup.err"
lrc=$?
# Exit 1 with no finding on stdout is a crash (a traceback also exits 1), not a clean finding.
if [ "$lrc" -ge 2 ] || { [ "$lrc" -eq 1 ] && [ ! -s "$tmp/dup.txt" ]; }; then
  echo "check-py-sonar: check-dup-literals.py failed (exit $lrc): $(tail -n 3 "$tmp/dup.err" | tr '\n' ' ')" >&2
  exit 2
fi
cat "$tmp/dup.txt"
[ "$lrc" -eq 1 ] && fail=1

[ "$cfg" -eq 1 ] && exit 2
exit "$fail"
