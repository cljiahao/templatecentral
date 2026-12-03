#!/usr/bin/env bash
# Workaround detector: check-workarounds.sh [base-ref]. Looks only at what this change adds or removes, never at code that was already there.
# 1. Added lines that silence a tool (lint, type, coverage, sonar markers, skipped tests, "as any"). Each changed file is read whole and lexed, so strings never count as comments or code and comments never count as code.
# 2. Test files this change deletes, renames to a name no runner picks up, or empties, while the source they cover is still in the tree.
# The root eslint.config is judged by the ratchet, so only its eslint-disable markers are skipped here.
# Empty error handlers are left to the seeded lint: ruff S110 and SIM105 for Python, ESLint no-empty (eslint:recommended) for NestJS and Vite; Next.js relies on eslint-config-next, which could not be read offline.
# No waiver file and no allow comment exist: fix the cause, or change the rule in config in its own reviewed change.
# It stays bash, git and awk like every other gate script: a tokeniser from the project's own toolchain would need node_modules or python3 on every machine that runs the gate.
set -uo pipefail
. "$(dirname "$0")/lib.sh" 2> /dev/null || { echo "check-workarounds: scripts/lib.sh is missing or unreadable, so this gate cannot run; restore it with templatecentral:migrate" >&2; exit 2; }
declare -F tc_lib_loaded > /dev/null || { echo "check-workarounds: scripts/lib.sh is empty or incomplete" >&2; exit 2; }

# Pre-push route: check-workarounds.sh --pre-push <remote> [<push url>], with the hook's stdin passed through (lefthook use_stdin). git writes one line per pushed ref: <local ref> <local sha> <remote ref> <remote sha>. The remote sha comes from the remote during the push, so no local ref move can change it. It is the only proof of "nothing to judge": a local ref, its reflog and packed-refs are all writable by the agent and prove nothing. Each pushed ref is judged by one run of this script with an explicit base and tip; anything unverifiable fails closed.
if [ "${1:-}" = "--pre-push" ]; then
  remote=${2:-}
  purl=${3:-}
  if [ -z "$remote" ]; then echo "check-workarounds: --pre-push needs the remote name. The hook runs: bash scripts/check-workarounds.sh --pre-push {1} with use_stdin: true. To check by hand, pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1; fi
  # The URL the push goes to (pushurl and pushInsteadOf applied) is the second argument git gives the hook; the fetch URL can differ from it, so ls-remote must ask the push URL.
  if [ -z "$purl" ]; then purl=$(git remote get-url --push "$remote" 2> /dev/null) || purl=""; fi
  if [ -z "$purl" ]; then echo "check-workarounds: cannot resolve the push URL of remote '$remote'. The hook runs: bash scripts/check-workarounds.sh --pre-push {1} {2}. To check by hand, pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1; fi
  if [ -t 0 ]; then echo "check-workarounds: --pre-push reads the push list from stdin, which is a terminal. Let the pre-push hook run it, or pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1; fi
  pp_status=0
  pp_seen=0
  while read -r lref lsha rref rsha _ || [ -n "$lref" ]; do
    [ -n "$lref" ] || continue
    pp_seen=1
    case "${#lsha}:${#rsha}" in 40:40 | 64:64) ;; *) echo "check-workarounds: unreadable push list line for '$lref'. Run the push again, or pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1 ;; esac
    case "$lsha$rsha" in *[!0-9a-f]*) echo "check-workarounds: unreadable push list line for '$lref'. Run the push again, or pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1 ;; esac
    case "$lsha" in *[!0]*) ;; *) continue ;; esac
    tip=$(git rev-parse --verify -q "$lsha^{commit}") || { echo "check-workarounds: pushed commit $lsha of '$lref' is not in this repository. Run the push again from the clone that holds it." >&2; exit 1; }
    pbase=""
    rzero=1
    case "$rsha" in *[!0]*) rzero=0 ;; esac
    if [ "$rzero" -eq 1 ]; then
      # A new remote ref: ask the remote which commits it already has.
      lsr=$(git ls-remote -- "$purl" < /dev/null 2> /dev/null) || { echo "check-workarounds: cannot read the refs of remote '$remote' to find a base for the new ref '$rref'. Check the network and the login of the remote, or pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1; }
      if printf '%s\n' "$lsr" | LC_ALL=C awk -v t="$tip" '$1 == t { f = 1 } END { exit f ? 0 : 1 }'; then continue; fi
      if [ -z "$lsr" ]; then
        pbase="--root"
      else
        pbase=$(printf '%s\n' "$lsr" | LC_ALL=C awk '$2 == "HEAD" { h = $1 } $2 == "refs/heads/main" { m = $1 } $2 == "refs/heads/master" { s = $1 } END { print (h != "" ? h : (m != "" ? m : s)) }')
        if [ -z "$pbase" ]; then echo "check-workarounds: remote '$remote' has no HEAD, main or master to compare the new ref '$rref' with. Pass a base: bash scripts/check-workarounds.sh <base-ref> $tip." >&2; exit 1; fi
      fi
    else
      if [ "$rsha" = "$tip" ]; then continue; fi
      pbase=$rsha
    fi
    if [ "$pbase" != "--root" ] && ! git rev-parse --verify -q "$pbase^{commit}" > /dev/null; then
      echo "check-workarounds: the remote's commit $pbase for '$rref' is not in this repository. Run 'git fetch $remote' and push again." >&2
      exit 1
    fi
    TC_WA_CHILD=$$ bash "$0" "$pbase" "$tip" || pp_status=1
  done
  if [ "$pp_seen" -eq 0 ]; then echo "check-workarounds: the push list on stdin is empty. git sends an empty list when there is nothing to push ('Everything up-to-date'), so that push changes nothing on the remote; otherwise the pre-push hook must pass the list (lefthook use_stdin: true). To check by hand, pass a base: bash scripts/check-workarounds.sh <base-ref>." >&2; exit 1; fi
  if [ "$pp_status" -eq 0 ]; then echo "check-workarounds: pre-push judged every pushed ref against the remote's own commit"; fi
  exit "$pp_status"
fi

arg=${1:-}
tipname=${2:-HEAD}
head=$(git rev-parse --verify -q "$tipname^{commit}") || { echo "check-workarounds: no commit yet; nothing to compare. Commit first, then push."; exit 0; }

base=""
if [ "$arg" = "--root" ]; then
  : # first push to an empty remote: every file is new, the whole tree is judged
elif [ -n "$arg" ]; then
  # Only a remote-tracking ref is a base: origin/<branch> and refs/remotes/origin/<branch> map to refs/remotes/origin/<branch>, so a tag or local branch of that name cannot win. A bare sha is taken only from the --pre-push route itself (it sets TC_WA_CHILD to its own process id and hands over the remote sha it was given with the tip).
  case "$arg" in
    '' | -* | *..* | *[!A-Za-z0-9._/-]*) echo "check-workarounds: base '$arg' is refused: only a remote-tracking base (origin/<branch>) counts, never a local branch, a tag or HEAD. Fetch it (git fetch origin) and pass origin/<branch>." >&2; exit 1 ;;
    refs/remotes/origin/?*) ;;
    origin/?*) arg=refs/remotes/$arg ;;
    *)
      sha_ok=0
      case "$arg" in *[!0-9a-f]*) ;; *) if [ "${TC_WA_CHILD:-}" = "$PPID" ] && [ -n "${2:-}" ] && { [ "${#arg}" -eq 40 ] || [ "${#arg}" -eq 64 ]; }; then sha_ok=1; fi ;; esac
      if [ "$sha_ok" = 0 ]; then
        echo "check-workarounds: base '$arg' is refused: only a remote-tracking base (origin/<branch>) counts, never a local branch, a tag or HEAD. Fetch it (git fetch origin) and pass origin/<branch>." >&2
        exit 1
      fi
      ;;
  esac
  git rev-parse --verify -q "$arg^{commit}" > /dev/null || { echo "check-workarounds: base '$arg' not found. Fetch with full history (fetch-depth 0) and run again." >&2; exit 1; }
  base=$arg
  # A base that stands at the tip cannot be told from a ref written by hand to empty the diff: the whole content is judged. This is the local and pre-push path only: in CI the base comes from the pipeline, and a push to the target branch has the base at the tip.
  # A pipeline counts only by a pair a local shell does not set by accident: GITHUB_ACTIONS=true with GITHUB_EVENT_PATH naming a readable file, or TF_BUILD=True with a numeric BUILD_BUILDID. A bare CI, which any shell can export and some tools set, no longer counts.
  in_ci=0
  if [ "${GITHUB_ACTIONS:-}" = true ] && [ -n "${GITHUB_EVENT_PATH:-}" ] && [ -f "$GITHUB_EVENT_PATH" ] && [ -r "$GITHUB_EVENT_PATH" ]; then in_ci=1; fi
  case "${TF_BUILD:-}:${BUILD_BUILDID:-}" in True:* | true:* | TRUE:*) case "${BUILD_BUILDID:-}" in '' | *[!0-9]*) ;; *) in_ci=1 ;; esac ;; esac
  if [ "$in_ci" = 0 ] && [ "$(git rev-parse --verify -q "$arg^{commit}")" = "$head" ]; then
    echo "check-workarounds: the base '$arg' stands at the pushed commit, so it cannot be told from a ref written by hand: the whole content is judged"
    base=""
  fi
else
  # Only remote-tracking candidates: a local branch named main or master is writable by the agent and proves nothing. With none found the whole content is judged.
  for cand in '@{upstream}' refs/remotes/origin/HEAD refs/remotes/origin/main refs/remotes/origin/master; do
    rev=$(git rev-parse --verify -q "$cand^{commit}" 2> /dev/null) || continue
    # The upstream counts only when it is a remote-tracking ref of origin: branch.<x>.remote can be "." and name a local branch.
    full=$(git rev-parse --symbolic-full-name "$cand" 2> /dev/null) || continue
    case "$full" in refs/remotes/origin/?*) ;; *) continue ;; esac
    if [ "$rev" != "$head" ]; then base=$cand; break; fi
  done
fi
if [ -n "$base" ]; then
  from=$(git merge-base "$base" "$head") || { echo "check-workarounds: no common history with '$base'. Fetch with full history (fetch-depth 0) and run again." >&2; exit 1; }
else
  from=$(git hash-object -t tree /dev/null)
fi

wd=$(mktemp -d "${TMPDIR:-/tmp}/workarounds.XXXXXX") || { echo "check-workarounds: cannot create a temporary directory" >&2; exit 1; }
trap 'rm -rf "$wd"' EXIT

git -c core.quotepath=off diff -U0 --no-color --no-ext-diff --no-textconv --text -M --diff-filter=d --src-prefix=a/ --dst-prefix=b/ "$from" "$head" -- '*.py' '*.pyi' '*.ts' '*.tsx' '*.mts' '*.cts' '*.js' '*.jsx' '*.mjs' '*.cjs' > "$wd/added.diff" || { echo "check-workarounds: git diff failed" >&2; exit 1; }

cat > "$wd/ranges.awk" <<'AWK'
/^diff --git / { st = 1; file = ""; next }
st == 1 && /^--- / { st = 2; next }
st == 2 && /^[+][+][+] / {
  file = substr($0, 5)
  sub(/\t$/, "", file)
  if (file ~ /^"/) { print "BAD\t" file; bad = 1; st = 0; next }
  sub(/^b\//, "", file)
  if (!(file in SEEN)) { SEEN[file] = 1; ORD[++no] = file }
  st = 3
  next
}
st == 3 && /^@@ / {
  s = $3
  sub(/^[+]/, "", s)
  c = 1
  if (index(s, ",")) { c = s; sub(/^[^,]*,/, "", c); sub(/,.*$/, "", s) }
  if (c + 0 > 0) R[file] = R[file] " " s "+" c
  next
}
END {
  for (i = 1; i <= no; i++) if (R[ORD[i]] != "") printf "%s\t%s\n", ORD[i], R[ORD[i]]
  exit bad ? 1 : 0
}
AWK

cat > "$wd/lex.awk" <<'AWK'
function blank(k,   s) { s = ""; while (k-- > 0) s = s " "; return s }
function rep(m,   t) {
  t = $0
  sub(/^[ \t]+/, "", t)
  if (length(t) > 100) {
    # LC_ALL=C counts bytes, so cut where the next byte starts a character, never inside a multibyte one (display only).
    if (!cinit) { for (k = 128; k < 192; k++) cont[sprintf("%c", k)] = 1; cinit = 1 }
    n = 100
    while (n > 0 && (substr(t, n + 1, 1) in cont)) n--
    t = substr(t, 1, n) "..."
  }
  printf "%s:%d: %s: %s\n", file, LN, m, t
  found = 1
}

# JavaScript and TypeScript line lexer: C gets the line with string, template and regex text blanked and comments removed; K gets the comment text. State carries across lines.
function lex_js(s,   i, n, c, c2, o, cm, j, ch, e, cls, keep) {
  n = length(s); o = ""; cm = ""; i = 1
  while (i <= n) {
    if (BLK) {
      e = index(substr(s, i), "*/")
      if (!e) { cm = cm substr(s, i); o = o blank(n - i + 1); i = n + 1; break }
      cm = cm substr(s, i, e - 1) " "; o = o blank(e + 1); i += e + 1; BLK = 0; continue
    }
    c = substr(s, i, 1)
    if (TXT) {
      if (c == "\\") { o = o "  "; i += 2; continue }
      if (c == "`") { TXT = 0; o = o "`"; PV = "x"; i++; continue }
      if (c == "$" && substr(s, i + 1, 1) == "{") { NT++; TB[NT] = BD; BD++; TXT = 0; o = o "${"; PV = "{"; i += 2; continue }
      o = o " "; i++; continue
    }
    c2 = substr(s, i, 2)
    if (c == " " || c == "\t") { o = o c; i++; continue }
    if (c2 == "//") { cm = cm substr(s, i + 2); i = n + 1; break }
    if (c2 == "/*") { BLK = 1; o = o "  "; i += 2; continue }
    if (c == "'" || c == "\"") {
      j = i + 1
      while (j <= n) { ch = substr(s, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      if (j > n) { o = o c blank(n - i); i = n + 1; PV = "x"; break }
      keep = (PV == "[" && substr(s, j + 1) ~ /^[ \t]*[]]/)
      if (keep) o = o substr(s, i, j - i + 1)
      else o = o c blank(j - i - 1) c
      i = j + 1; PV = "x"; continue
    }
    if (c == "`") { TXT = 1; o = o "`"; i++; continue }
    if (c == "/" && (PV == "" || PV ~ /^[][(,=:!&|?{;+*%<>~^-]$/)) {
      j = i + 1; cls = 0
      while (j <= n) {
        ch = substr(s, j, 1)
        if (ch == "\\") { j += 2; continue }
        if (ch == "[") cls = 1
        else if (ch == "]") cls = 0
        else if (ch == "/" && !cls) break
        j++
      }
      if (j <= n) {
        o = o "/" blank(j - i - 1) "/"; i = j + 1
        while (substr(s, i, 1) ~ /^[A-Za-z]$/) { o = o " "; i++ }
        PV = "x"; continue
      }
    }
    if (c == "{") BD++
    else if (c == "}") {
      BD--
      if (NT > 0 && BD == TB[NT]) { NT--; TXT = 1; o = o "}"; i++; continue }
    }
    o = o c; PV = (c ~ /^[A-Za-z0-9_$]$/) ? "x" : c; i++
  }
  C = o; K = cm
}

# Python line lexer: C gets the line with string text blanked and the comment removed; K gets the comment text. Triple-quoted strings carry across lines.
function lex_py(s,   i, n, c, c3, o, cm, j, ch, found) {
  n = length(s); o = ""; cm = ""; i = 1
  while (i <= n) {
    if (TQ != "") {
      j = i; found = 0
      while (j <= n) {
        ch = substr(s, j, 1)
        if (ch == "\\") { j += 2; continue }
        if (substr(s, j, 3) == TQ) { found = 1; break }
        j++
      }
      if (!found) { o = o blank(n - i + 1); i = n + 1; break }
      o = o blank(j - i) TQ; i = j + 3; TQ = ""; continue
    }
    c = substr(s, i, 1); c3 = substr(s, i, 3)
    if (c == "#") { cm = substr(s, i + 1); i = n + 1; break }
    if (c3 == "\"\"\"" || c3 == "'''") { TQ = c3; o = o c3; i += 3; continue }
    if (c == "\"" || c == "'") {
      j = i + 1
      while (j <= n) { ch = substr(s, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      if (j > n) { o = o c blank(n - i); i = n + 1; break }
      o = o c blank(j - i - 1) c; i = j + 1; continue
    }
    o = o c; i++
  }
  C = o; K = cm
}

# One report per added line: comment tokens first, then code.
function check_js(   kk, cs, cd) {
  kk = tolower(K); gsub(/[ \t]+/, " ", kk)
  if (kk ~ /nosonar/) { rep("NOSONAR"); return }
  if (index(kk, "eslint-disable")) { if (file !~ /^eslint[.]config[.][A-Za-z]+$/) rep("eslint-disable"); return }
  if (index(kk, "@ts-ignore")) { rep("@ts-ignore"); return }
  if (index(kk, "@ts-expect-error")) { rep("@ts-expect-error"); return }
  if (index(kk, "@ts-nocheck")) { rep("@ts-nocheck"); return }
  if (kk ~ /istanbul ignore/) { rep("istanbul ignore"); return }
  if (kk ~ /v8 ignore/) { rep("v8 ignore"); return }
  if (kk ~ /c8 ignore/) { rep("c8 ignore"); return }
  if (kk ~ /node:coverage (ignore|disable)/) { rep("node:coverage ignore"); return }
  cs = C
  if (C ~ /^[ \t]*[?]?[.]/) cs = LASTC " " C
  gsub(/[ \t]+/, " ", cs)
  cd = cs; gsub(/ ?[?]?[.] ?/, ".", cd)
  if (cd ~ /(^|[^A-Za-z0-9_$.])(it|test|describe|suite|bench)(\.[A-Za-z_$][A-Za-z0-9_$]*)*\.todo([^A-Za-z0-9_$]|$)/) { rep(".todo("); return }
  if (cd ~ /(^|[^A-Za-z0-9_$.])(it|test|describe|suite|bench)(\.[A-Za-z_$][A-Za-z0-9_$]*)*\.(skip|only|skipIf|runIf|fails)([^A-Za-z0-9_$]|$)/) { rep(".skip( / .skipIf( / .only( / .runIf( / .fails("); return }
  if (cd ~ /(^|[^A-Za-z0-9_$.])(it|test|describe|suite|bench)(\.[A-Za-z_$][A-Za-z0-9_$]*)*[ ]?\[/) { rep(".skip( / .skipIf( / .only( / .runIf( / .fails( (computed access on a test function)"); return }
  if (cs ~ /(^|[;{}]|=>) ?(xit|xdescribe|xtest)[ ]?\(/ || (TF && cs ~ /(^|[;{}]|=>) ?(fit|fdescribe)[ ]?\(/)) { rep("xit( / xdescribe( / xtest( / fit( / fdescribe("); return }
  if (cs ~ /[^A-Za-z0-9_$]as any([^A-Za-z0-9_]|$)/ || (cs ~ /^ ?any([^A-Za-z0-9_$]|$)/ && LASTC ~ /(^|[^A-Za-z0-9_$])as[ \t]*$/)) { rep("as any"); return }
  if (cs ~ /(^|[^A-Za-z0-9_$>)\]])<any>[A-Za-z0-9_$"']/) { rep("<any> cast"); return }
}

function check_py(   kk, cs) {
  kk = tolower(K); gsub(/[ \t]+/, " ", kk); gsub(/ ?: ?/, ":", kk)
  if (kk ~ /nosonar/) { rep("NOSONAR"); return }
  if (kk ~ /(^|[^a-z0-9_])noqa([^a-z0-9_]|$)/) { rep("# noqa"); return }
  if (kk ~ /(^|[^a-z0-9_])type:ignore/ || kk ~ /(^|[^a-z0-9_])(pyre-ignore|pyre-fixme|pytype:disable)/) { rep("# type: ignore"); return }
  if (kk ~ /mypy:(ignore-errors|disable-error-code)/) { rep("# mypy: ignore-errors"); return }
  if (kk ~ /pyright:(ignore|basic|off)/) { rep("# pyright: ignore"); return }
  if (kk ~ /pylint:(disable|skip-file)/) { rep("# pylint: disable"); return }
  if (kk ~ /(^|[^a-z0-9_])nosec/) { rep("# nosec"); return }
  if (kk ~ /pragma:no ?(cover|branch)/) { rep("# pragma: no cover"); return }
  cs = C; gsub(/[ \t]+/, " ", cs)
  if (cs ~ /(^|[^A-Za-z0-9_.])([A-Za-z_][A-Za-z0-9_.]*[.])?mark[.](skip|skipif|xfail)([^A-Za-z0-9_]|$)/) { rep("@pytest.mark.skip / skipif / xfail"); return }
  if (cs ~ /(^|[^A-Za-z0-9_])pytest[.](skip|xfail)[ ]?\(/) { rep("pytest.skip( / pytest.xfail("); return }
  if (cs ~ /(^|[^A-Za-z0-9_.])(pytest[.])?importorskip[ ]?\(/) { rep("pytest.importorskip("); return }
  if (cs ~ /(^|[^A-Za-z0-9_])unittest[.](skip|skipIf|skipUnless|expectedFailure)([^A-Za-z0-9_]|$)/ || cs ~ /^ ?@ ?(skip|skipIf|skipUnless|expectedFailure)([^A-Za-z0-9_]|$)/ || cs ~ /[.]skipTest[ ]?\(/) { rep("unittest.skip / skipIf / skipUnless / skipTest"); return }
}

function count_line(   cs, cd) {
  if (py) { if (C ~ /^[ \t]*(async[ \t]+)?def[ \t]+test/) NTEST++; return }
  cs = C; gsub(/[ \t]+/, " ", cs)
  cd = cs; gsub(/ ?[?]?[.] ?/, ".", cd)
  if (cd ~ /(^|[^A-Za-z0-9_$.])(it|test)(\.[A-Za-z_$][A-Za-z0-9_$]*)*[ ]?\(/) NTEST++
}

# Clears all lexer state, so one awk run can read many files and every file starts as if awk had been started for it alone.
function start_file(f, r,   n, k, l) {
  file = f; ranges = r
  BLK = 0; TXT = 0; NT = 0; BD = 0; PV = ""; TQ = ""; LASTC = ""; C = ""; K = ""; NTEST = 0; LN = 0
  split("", ADDED); split("", TB)
  n = split(r, RR, " ")
  for (k = 1; k <= n; k++) {
    split(RR[k], rc, "+")
    for (l = rc[1] + 0; l < rc[1] + rc[2]; l++) ADDED[l] = 1
  }
  TF = (file ~ /[.](test|spec)[.][^\/]*$/ || file ~ /e2e-spec/ || file ~ /(^|\/)(test|tests|__tests__|e2e)\//)
}

function process_line() {
  if (py) lex_py($0); else lex_js($0)
  if (mode == "count") count_line()
  else if (LN in ADDED) { if (py) check_py(); else check_js() }
  if (C ~ /[^ \t]/) LASTC = C
}

function finish_file() {
  if (mode == "count") printf "%s\t%d\n", file, NTEST + 0
}

# One file per run (batch off): the line number is awk's own record number.
BEGIN { if (!batch) start_file(file, ranges) }
!batch { LN = NR; process_line() }

# Batch on: the input is the output of git cat-file --batch for the paths listed, in order, in the file named by meta (path, a tab, the added ranges). Each blob is a header "oid blob size", exactly size bytes and one newline. Anything that does not fit this shape exits 3 and the caller reads the files one by one instead.
BEGIN {
  if (batch) {
    while ((getline ml < meta) > 0) {
      i = index(ml, "\t")
      if (i == 0) continue
      MP[++nmeta] = substr(ml, 1, i - 1)
      MR[nmeta] = substr(ml, i + 1)
    }
  }
}
batch && st == 0 {
  if (NF != 3 || $2 != "blob" || $1 !~ /^[0-9a-f]+$/ || $3 !~ /^[0-9]+$/ || nfile >= nmeta) { bad = 1; exit }
  nfile++
  remain = $3 + 0
  start_file(MP[nfile], MR[nfile])
  py = (mode == "count") ? (file ~ /[.]py$/) : (file ~ /[.](py|pyi)$/)
  st = (remain == 0) ? 2 : 1
  next
}
batch && st == 1 {
  LN++
  process_line()
  remain -= length($0) + 1
  if (remain == 0) st = 2
  else if (remain < 0) {
    if (remain != -1) { bad = 1; exit }
    finish_file(); st = 0
  }
  next
}
batch && st == 2 {
  if ($0 != "") { bad = 1; exit }
  finish_file(); st = 0
  next
}
END {
  if (batch) {
    if (bad || st != 0 || nfile != nmeta) exit 3
    exit found ? 1 : 0
  }
  if (mode == "count") { print NTEST + 0; exit 0 }
  exit found ? 1 : 0
}
AWK

# Every awk call below runs with LC_ALL=C: a UTF-8 locale makes awk fail on a byte that is not valid UTF-8 (a binary file in a diff), and the lexer only needs bytes.
if ! LC_ALL=C awk -f "$wd/ranges.awk" "$wd/added.diff" > "$wd/ranges.txt"; then
  echo "check-workarounds: a changed file has a quoted path that cannot be read safely:" >&2
  grep '^BAD' "$wd/ranges.txt" >&2
  exit 1
fi

nl=$'\n'
tab=$'\t'

# Reads every blob listed in req.txt with one git cat-file call and lexes them all in one awk run (the lexer's batch mode), writing awk's output to $1. Returns awk's 0 or 1, like the one-run-per-file path below, and 99 when anything about the batch is off (git failed, a blob is missing or is not a blob, a NUL byte, a size that does not add up): the caller then reads the files one by one, as before.
batch_lex() {
  local rc
  git cat-file --batch < "$wd/req.txt" > "$wd/blobs.out" 2> /dev/null || return 99
  LC_ALL=C tr -d '\000' < "$wd/blobs.out" > "$wd/blobs.nonul" || return 99
  cmp -s "$wd/blobs.out" "$wd/blobs.nonul" || return 99
  LC_ALL=C awk -v mode="$2" -v batch=1 -v meta="$wd/meta.txt" -f "$wd/lex.awk" "$wd/blobs.out" > "$1"
  rc=$?
  case $rc in 0 | 1) return "$rc" ;; esac
  return 99
}

status=0
: > "$wd/markers.txt"
: > "$wd/req.txt"
: > "$wd/meta.txt"
while IFS=$'\t' read -r f r || [ -n "$f" ]; do
  [ -n "$f" ] || continue
  printf '%s:%s\n' "$head" "$f" >> "$wd/req.txt"
  printf '%s\t%s\n' "$f" "$r" >> "$wd/meta.txt"
done < "$wd/ranges.txt"
scan_rc=0
if [ -s "$wd/req.txt" ]; then
  batch_lex "$wd/markers.batch" scan
  scan_rc=$?
fi
if [ "$scan_rc" -eq 0 ] || [ "$scan_rc" -eq 1 ]; then
  if [ -s "$wd/req.txt" ]; then cat "$wd/markers.batch" >> "$wd/markers.txt"; fi
  if [ "$scan_rc" -eq 1 ]; then status=1; fi
else
  while IFS=$'\t' read -r f r || [ -n "$f" ]; do
    [ -n "$f" ] || continue
    git show "$head:$f" > "$wd/cur" 2> /dev/null || { echo "check-workarounds: cannot read $f at HEAD" >&2; exit 1; }
    py=0
    case "$f" in *.py | *.pyi) py=1 ;; esac
    LC_ALL=C awk -v file="$f" -v ranges="$r" -v py="$py" -v mode=scan -f "$wd/lex.awk" "$wd/cur" >> "$wd/markers.txt" || status=1
  done < "$wd/ranges.txt"
fi
if [ -s "$wd/markers.txt" ]; then
  cat "$wd/markers.txt"
  echo "check-workarounds: this change adds the markers listed above, each one silences a tool instead of fixing the cause." >&2
  echo "Fix the cause. If the rule is wrong for the whole project, change the rule in config (eslint.config, pyproject.toml, vitest or vite config) in its own reviewed change." >&2
  status=1
fi

# Sets stem, ext and pat for a test file name and returns 0; returns 1 for any other name.
test_stem() {
  local name=${1##*/} base
  case "$name" in
    *.test.ts | *.test.tsx | *.test.mts | *.test.cts | *.test.js | *.test.jsx | *.test.mjs | *.test.cjs | *.spec.ts | *.spec.tsx | *.spec.mts | *.spec.cts | *.spec.js | *.spec.jsx | *.spec.mjs | *.spec.cjs | *.e2e-spec.ts | *.e2e-spec.js)
      base=${name%.*}
      stem=${base%.test}
      stem=${stem%.spec}
      stem=${stem%.e2e-spec}
      ext=${name##*.}
      ;;
    test_*.py)
      stem=${name#test_}
      stem=${stem%.py}
      ext=py
      ;;
    *_test.py)
      stem=${name%_test.py}
      ext=py
      ;;
    *) return 1 ;;
  esac
  case "$ext" in
    ts | tsx | mts | cts) pat="/${stem}[.](ts|tsx|mts|cts)$" ;;
    js | jsx | mjs | cjs) pat="/${stem}[.](js|jsx|mjs|cjs)$" ;;
    *) pat="/${stem}[.]py$" ;;
  esac
  return 0
}

# Prints the source file a test file covers, when one is still in the tree.
covered_source() {
  local s
  test_stem "$1" || return 1
  s=$(LC_ALL=C awk -v pat="$pat" -v excl='(^|/)(test|tests|__tests__)/|[.](test|spec)[.]|/test_|_test[.]py$' '{ p = "/" $0 } !done && p ~ pat && p !~ excl { print p; done = 1 }' "$wd/tree.txt")
  [ -n "$s" ] || return 1
  printf '%s\n' "${s#/}"
}

git diff --name-only --no-color -M --diff-filter=D "$from" "$head" > "$wd/deleted.txt" || { echo "check-workarounds: git diff failed" >&2; exit 1; }
git diff --name-status --no-color -M --diff-filter=AMR "$from" "$head" > "$wd/changed.txt" || { echo "check-workarounds: git diff failed" >&2; exit 1; }
git -c core.quotepath=off ls-tree -r --name-only "$head" > "$wd/tree.txt" || { echo "check-workarounds: git ls-tree failed" >&2; exit 1; }
: > "$wd/orphans.txt"
while IFS= read -r f || [ -n "$f" ]; do
  src=$(covered_source "$f") || continue
  printf '%s (covers %s)\n' "$f" "$src" >> "$wd/orphans.txt"
done < "$wd/deleted.txt"
# Test files that stay in the tree are counted in one batch too; a file missing from the answer is read on its own below.
: > "$wd/req.txt"
: > "$wd/meta.txt"
while IFS=$'\t' read -r st p1 p2 || [ -n "$st" ]; do
  [ -n "$st" ] || continue
  cur=$p1
  case "$st" in R*) cur=$p2 ;; esac
  test_stem "$cur" || continue
  printf '%s:%s\n' "$head" "$cur" >> "$wd/req.txt"
  printf '%s\t\n' "$cur" >> "$wd/meta.txt"
done < "$wd/changed.txt"
counts=""
if [ -s "$wd/req.txt" ]; then
  if batch_lex "$wd/counts.txt" count; then counts="$nl$(< "$wd/counts.txt")$nl"; fi
fi
while IFS=$'\t' read -r st p1 p2 || [ -n "$st" ]; do
  [ -n "$st" ] || continue
  cur=$p1
  case "$st" in
    R*)
      cur=$p2
      if test_stem "$p1" && ! test_stem "$p2" && src=$(covered_source "$p1"); then
        printf '%s (renamed to %s, a name no test runner picks up; covers %s)\n' "$p1" "$p2" "$src" >> "$wd/orphans.txt"
      fi
      ;;
  esac
  test_stem "$cur" || continue
  case "$counts" in
    *"$nl$cur$tab"*)
      n=${counts#*"$nl$cur$tab"}
      n=${n%%"$nl"*}
      ;;
    *)
      git show "$head:$cur" > "$wd/cur" 2> /dev/null || continue
      py=0
      case "$cur" in *.py) py=1 ;; esac
      n=$(LC_ALL=C awk -v file="$cur" -v ranges="" -v py="$py" -v mode=count -f "$wd/lex.awk" "$wd/cur") || n=0
      ;;
  esac
  if [ "$n" -eq 0 ]; then printf '%s (no test call left in the file)\n' "$cur" >> "$wd/orphans.txt"; fi
done < "$wd/changed.txt"
if [ -s "$wd/orphans.txt" ]; then
  while IFS= read -r l; do printf 'removed test: %s\n' "$l"; done < "$wd/orphans.txt"
  echo "check-workarounds: this change deletes, renames away or empties the test files listed above while the source they cover is still in the tree." >&2
  echo "Restore the test file, or remove the source it covers in the same change." >&2
  status=1
fi

if [ "$status" -eq 0 ]; then echo "check-workarounds: no suppression markers added and no covering tests removed"; fi
exit "$status"
