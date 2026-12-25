#!/usr/bin/env bash
# Behavioural test for skills/migrate/general/harness-refresh.sh.
# Seeds a fixture project with tc-copy.sh, ages or edits files, and checks each class, the dry run, --apply and the refusals.
# The script runs from a copy of the plugin in a temp dir, so its pristine-hashes.txt can list the "older released" files the cases make.
set -u
# No background maintenance or gc in any test repo: it adds and removes files in .git while cp -R copies the repo.
export GIT_CONFIG_COUNT=2 GIT_CONFIG_KEY_0=maintenance.auto GIT_CONFIG_VALUE_0=false GIT_CONFIG_KEY_1=gc.auto GIT_CONFIG_VALUE_1=0
ROOT=$(cd "$(dirname "$0")/.." && pwd)
COPY="$ROOT/skills/scaffold/shared/tc-copy.sh"
# Sharding. The cases below sit in groups, each wrapped in `if shard_run "<name>"; then` ... `fi # shard-end <name>`.
# `--shard 1/3`, `--shard 2/3` or `--shard 3/3` runs only the groups assigned to that shard in SHARD_OF; without the flag every group runs.
# Nothing may sit outside a group after the first one, so a case cannot run in no shard, and no exit may sit inside a group or
# between groups, so each group runs to its end and the only exit is the last line: `--check-shards` proves that layout
# and that SHARD_OF assigns each group to exactly one of the three shards; `--check-shards-selftest` proves the check refuses each breakage.
SHARD_OF="classify-apply=1 pristine-manifest=2 recovery=3"
SHARD_SEL=""
SHARD_RAN=""
shard_check() { # shard_check <script file>
  local f=$1 groups table g e n s1=0 s2=0 s3=0
  groups=$(awk '
    function bad(m) { print "FAIL shard layout, line " NR ": " m; err = 1 }
    # strip_line: keep only unquoted code, as the shell reads its words. An escaped letter or _ is kept without its backslash, since \exit and e\xit both run exit (a <<\EOF heredoc reads as <<EOF, the same delimiter).
    # Any other escaped character becomes x, an escaped digit too: \2 is a word, not a file descriptor, so exec \2>/dev/null runs a command named 2. Inside double quotes a backslash before a letter stays, so "e\xit" is not exit.
    # A quoted string made of letters, digits and _, and not only of digits, keeps its text, since a quoted exit, or exit with quotes around one letter, still runs exit. Any other quoted string becomes the placeholder word 9x,
    # so a quoted command or redirect target (exec "$@", exec 2>"/dev/null" bash) still counts as a word. 9x is no heredoc delimiter and no file descriptor, so it never starts a heredoc skip or passes as a redirect. An empty "" or '' joined to a word adds nothing to it; standing alone it is a word too (exec "").
    # A quoted string glued to a $name expansion gets a " mark before it, so $x"exit" reads as $x"exit and the name ends where the shell ends it; cmd_runs drops the mark.
    # A $ right before a double quote ($"...") sets ansi: the shell rewrites that string, so the check cannot read the line and refuses it.
    # A $\x27...\x27 string sets ansi only when it holds an escape that can produce letters: \x, \u, \U, \c or an octal \0-\7 ($\x27\\x65xit\x27 is exit). Any other $\x27...\x27 (\n, \t, \\, plain text) reads like a single-quoted string, with its $ dropped, so IFS=$\x27\t\x27 and nl=$\x27\n\x27 pass and $\x27exit\x27 is still exit.
    # Known limits, none of them read: env exit, return 1, trap \x27exit 1\x27 ERR, source and ., set -e, kill $PPID and pkill -f. A case that needs one of them stays outside a group or is rewritten.
    # An unquoted # starts a comment only at the start of a word: after a blank or one of ; & | ( ). A { or } is not a separator, so ${#x} and ${x}#y are code.
    function strip_line(l,  o, i, c, q, p, w, b, dq, n) {
      o = ""; q = ""; p = " "; w = ""; b = " "; ansi = 0; dq = 0
      for (i = 1; i <= length(l); i++) {
        c = substr(l, i, 1)
        if (q == "\x27" && dq && c == "\\") { n = substr(l, i + 1, 1); if (n ~ /[xuUc0-7]/) ansi = 1; w = w "-"; i++; p = "x"; continue }
        if (q == "\x27") { if (c == "\x27") { o = o quoted(w, b, substr(l, i + 1, 1), q); q = ""; dq = 0 } else w = w c; p = c; continue }
        if (c == "\\") { i++; c = substr(l, i, 1); if (q == "") o = o (c ~ /[A-Za-z_]/ ? c : "x"); else w = w "-"; p = "x"; continue }
        if (q == "\"") { if (c == "\"") { o = o quoted(w, b, substr(l, i + 1, 1), q); q = "" } else w = w c; p = c; continue }
        if (c == "\x27" || c == "\"") { dq = 0; if (p == "$") { if (c == "\"") ansi = 1; else { dq = 1; o = substr(o, 1, length(o) - 1) } } if (o ~ /\$([A-Za-z_][A-Za-z0-9_]*|[0-9#?@*$!-]|\{[^{}]*\})$/) o = o "\""; q = c; w = ""; b = p; p = c; continue }
        if (c == "#" && p ~ /[[:space:];&|()]/) break
        o = o c; p = c
      }
      return o
    }
    # quoted(w, b, a, qt): the code text for a string w quoted with qt, with b the character before its opening quote and a the one after its closing quote.
    # A double-quoted id of this shell ("$$", "${$}", "$BASHPID") keeps its text, so kill "$$" reads as kill $$.
    function quoted(w, b, a, qt) {
      if (w == "") return (b ~ /[[:space:];&|()<>]/ && (a == "" || a ~ /[[:space:];&|()<>]/)) ? "9x" : ""
      if (qt == "\"" && w ~ /^-?\$(\$|\{\$\}|BASHPID|\{BASHPID\})$/) return w
      return (w ~ /^[A-Za-z0-9_]+$/ && w !~ /^[0-9]+$/) ? w : "9x"
    }
    # cmd_runs: true when a simple command in s ends the run: its command word is exit, exec with a command, eval, or kill aimed at this shell.
    # The command word is found past what the shell reads before it: the keywords then do else elif if while until ! time, the wrappers command, builtin and nohup with their -options,
    # assignments (x="" , a[0]=1), redirects (2>/dev/null) and words made only of $ expansions, which may expand to nothing ($x exit). Glued expansions are dropped from a word, so ${x}exit and $x"exit" are exit.
    # eval is refused whatever follows, since its string is code the check cannot read. kill is refused when a target is $$, ${$}, $BASHPID (or the -group form of one) or 0, the whole process group.
    function cmd_runs(s,  S, W, ns, n, j, k, i, w, v, r, t) {
      while (match(s, /\$\{[^{}]*\}/)) { t = substr(s, RSTART + 2, RLENGTH - 3); gsub(/[][]/, "", t); s = substr(s, 1, RSTART) "[" t "]" substr(s, RSTART + RLENGTH) }
      gsub(/>&/, ">@", s); gsub(/<&/, "<@", s); gsub(/&>/, "@>", s)
      ns = split(s, S, /[;&|(){}`]/)
      for (j = 1; j <= ns; j++) {
        n = split(S[j], W, /[[:space:]]+/); k = (W[1] == "") ? 2 : 1
        while (k <= n && W[k] != "") {
          w = W[k]; v = w; gsub(/\$\[[^]]*\]|\$[A-Za-z_][A-Za-z0-9_]*|\$[0-9#?@*$!-]|"/, "", v)
          if (w ~ /^(then|do|else|elif|if|while|until|!|time|command|builtin|nohup|-[A-Za-z-]+)$/) { k++; continue }
          if (w == "eval") return 1
          if (w ~ /^[A-Za-z_][A-Za-z0-9_]*(\[[^]]*\])?\+?=/) { k++; continue }
          if (w ~ /^[0-9]*(@>>|@>|>>|>@|<@|<>|<<<|<<-?|<|>)/) { if (w ~ /[<>@-]$/) k++; k++; continue }
          if (v == "") { k++; continue }
          if (v == "exit") return 1
          if (v == "exec") { r = "exec"; for (i = k + 1; i <= n; i++) r = r " " W[i]; gsub(/@/, "\\&", r); return exec_runs(r) }
          if (v == "kill" && W[k + 1] == "-0") break
          if (v == "kill" && W[k + 1] == "-s" && W[k + 2] == "0") break
          if (v == "kill") for (i = k + 1; i <= n; i++) if (W[i] ~ /^-?\$(\$|\[\$\]|BASHPID|\[BASHPID\])$|^0$/) return 1
          break
        }
      }
      return 0
    }
    # exec_runs: true when an exec command word is followed by a command, after any redirects: that replaces the shell and ends the run. An exec with only redirects (exec 3>&1, exec 2>/dev/null) changes file descriptors and the run goes on.
    function exec_runs(s,  m, r) {
      while (match(s, /(^|[;&|{()!]|(^|[[:space:]])(then|do|else|elif))[[:space:]]*exec([[:space:];)&|]|$)/)) {
        m = substr(s, RSTART, RLENGTH); r = substr(s, RSTART + index(m, "exec") + 3); s = r
        sub(/^[[:space:]]+/, "", r)
        while (match(r, /^([0-9]+|\{[A-Za-z_][A-Za-z0-9_]*\})?(&>>|&>|>>|>\||>&|<&|<>|<<<|<|>)[[:space:]]*[^[:space:];&|()<>]*[[:space:]]*/)) r = substr(r, RLENGTH + 1)
        if (r != "" && r !~ /^[;&|)]/) return 1
      }
      return 0
    }
    # The only exit is the last line: anything after a top-level exit $fail is refused, so no group can be cut short.
    top_exit && !te_said { te_said = 1; bad("a line follows the exit $fail on line " top_exit ", so the groups after it never run: " $0) }
    # Inside a group, heredoc bodies are data: skip them up to the delimiter line.
    cur != "" && hd != "" { t = $0; if (hd_dash) sub(/^\t+/, "", t); if (t == hd) hd = ""; next }
    cur != "" {
      # An exit or exec command inside a group would stop the run before the later groups. Read the line left to right: a backslash escape, a quoted string and an unquoted comment are not code.
      code = strip_line($0)
      if (ansi) bad("a $\x27...\x27 or $\"...\" string inside group " cur " is rewritten by the shell, so the check cannot read it: " $0)
      else if (code ~ /(^|[;&|{()!]|(^|[[:space:]])(then|do|else|elif))[[:space:]]*exit([[:space:];)]|$)/ || exec_runs(code) || cmd_runs(code)) bad("an exit or exec inside group " cur " would skip the rest of the run: " $0)
      if (match(code, /<<-?[[:space:]]*\\?[A-Za-z_][A-Za-z0-9_]*/) && substr(code, RSTART + 2, 1) != "<") {
        h = substr(code, RSTART + 2, RLENGTH - 2); hd_dash = (h ~ /^-/); sub(/^-?[[:space:]]*\\?/, "", h); hd = h
      } else if (match($0, /<<-?[[:space:]]*\x27[A-Za-z_][A-Za-z0-9_]*\x27/) || match($0, /<<-?[[:space:]]*"[A-Za-z_][A-Za-z0-9_]*"/)) {
        h = substr($0, RSTART + 2, RLENGTH - 2); hd_dash = (h ~ /^-/); sub(/^-?[[:space:]]*/, "", h); hd = substr(h, 2, length(h) - 2)
      }
    }
    /^if shard_run "[a-z0-9-]+"; then$/ {
      n = $0; sub(/^if shard_run "/, "", n); sub(/"; then$/, "", n)
      if (cur != "") bad("group " n " starts inside group " cur)
      else if (n in seen) bad("group " n " appears twice")
      else { seen[n] = 1; cur = n; started = 1; order = order n " " }
      next
    }
    /^fi # shard-end [a-z0-9-]+$/ {
      n = $0; sub(/^fi # shard-end /, "", n)
      if (cur != n) bad("shard-end " n " does not close the open group [" cur "]")
      cur = ""; next
    }
    cur == "" && started && $0 == "exit $fail" { top_exit = NR }
    cur == "" && started && $0 != "" && $0 !~ /^#/ && $0 != "exit $fail" && $0 !~ /^echo "shard \$\{SHARD_SEL/ { bad("a line outside every group would run in every shard: " $0) }
    { last = $0 }
    END {
      if (cur != "") bad("group " cur " is never closed")
      if (!started) bad("no group found")
      if (last != "exit $fail") bad("the last line is not exit $fail")
      if (err) exit 1
      print order
    }' "$f") || { echo "$groups"; return 1; }
  table=$(sed -n 's/^SHARD_OF="\(.*\)"$/\1/p' "$f")
  for g in $groups; do
    n=0; for e in $table; do [ "${e%%=*}" = "$g" ] && { n=$((n + 1)); case "${e#*=}" in 1) s1=$((s1 + 1)) ;; 2) s2=$((s2 + 1)) ;; 3) s3=$((s3 + 1)) ;; *) echo "FAIL shard layout: group $g is assigned to shard [${e#*=}], not 1, 2 or 3"; return 1 ;; esac; }; done
    [ "$n" = 1 ] || { echo "FAIL shard layout: group $g has $n entries in SHARD_OF, want exactly 1"; return 1; }
  done
  for e in $table; do case " $groups" in *" ${e%%=*} "*) ;; *) echo "FAIL shard layout: SHARD_OF names ${e%%=*}, which is not a group"; return 1 ;; esac; done
  if [ "$s1" -eq 0 ] || [ "$s2" -eq 0 ] || [ "$s3" -eq 0 ]; then echo "FAIL shard layout: a shard has no group"; return 1; fi
  echo "ok   shard layout: groups [${groups% }] cover the file once; shard 1 holds $s1, shard 2 holds $s2, shard 3 holds $s3"
}
shard_selftest() { # each broken copy of this file must be refused; the unbroken copy must pass
  local d bad=0 name cmd
  d=$(mktemp -d "${TMPDIR:-/tmp}/shardself.XXXXXX") || return 1
  cp "$0" "$d/ok.sh"
  shard_check "$d/ok.sh" >/dev/null || { echo "FAIL selftest: the control layout was refused"; bad=1; }
  while IFS='|' read -r name cmd; do
    cmd=${cmd//\\n/\\$'\n'} # a \n in a mutation becomes a backslash-newline, which BSD and GNU sed both read as a new line
    sed -e "$cmd" "$0" >"$d/m.sh"
    if cmp -s "$0" "$d/m.sh"; then echo "FAIL selftest: [$name] changed nothing"; bad=1
    elif shard_check "$d/m.sh" >/dev/null; then echo "FAIL selftest: [$name] was not refused"; bad=1
    else echo "ok   selftest: [$name] refused"; fi
  done <<'MUT'
group never closed|/^fi # shard-end recovery$/d
stray case outside every group|s/^echo "shard .*$/check stray 1 1/
group name repeated|s/pristine-manifest/classify-apply/g
group missing from SHARD_OF|s/ recovery=3"$/"/
SHARD_OF names no group|s/^SHARD_OF="/SHARD_OF="ghost=1 /
group on shard 4|s/recovery=3/recovery=4/
shard 3 left empty|s/=3/=1/g
group nested in a group|s/^fi # shard-end classify-apply$/# gone/
last line not exit|s/^exit \$fail$/exit 0/
lone exit between groups|s/^fi # shard-end classify-apply$/&\nexit $fail/
exit as the last line of a group|s/^fi # shard-end recovery$/exit $fail\n&/
exit after && inside a group|s/^mkdir -p "\$T\/gitbin"$/& \&\& exit 0/
exit after then inside a group|s/^if shard_run "recovery"; then$/&\nif true; then exit 0; fi/
exit in a case arm inside a group|s/^if shard_run "recovery"; then$/&\ncase x in *) exit 0 ;; esac/
exec inside a group|s/^if shard_run "recovery"; then$/&\ntrue; exec bash/
exit after an escaped quote inside a group|s/^if shard_run "recovery"; then$/&\necho it\\'s; exit 0 # don't/
exit after a $# test inside a group|s/^if shard_run "recovery"; then$/&\n[ $# -ge 0 ] || exit 0/
exit after a ${#x} length inside a group|s/^if shard_run "recovery"; then$/&\nn=${#x}; exit 0/
exit after a ${#arr[@]} count inside a group|s/^if shard_run "recovery"; then$/&\necho ${#arr[@]} \&\& exit 0/
backslash-escaped exit inside a group|s/^if shard_run "recovery"; then$/&\n\\exit 0/
exit escaped mid-word inside a group|s/^if shard_run "recovery"; then$/&\ne\\xit 0/
double-quoted exit word inside a group|s/^if shard_run "recovery"; then$/&\n"exit" 0/
exit split by single quotes inside a group|s/^if shard_run "recovery"; then$/&\ne'x'it 0/
plain exec of a command inside a group|s/^if shard_run "recovery"; then$/&\nexec bash/
exec of a command after a redirect inside a group|s/^if shard_run "recovery"; then$/&\nexec 2>\/dev\/null bash/
exec of a double-quoted path inside a group|s/^if shard_run "recovery"; then$/&\nexec "\/bin\/bash"/
exec of the quoted arguments inside a group|s/^if shard_run "recovery"; then$/&\nexec "$@"/
exec of a single-quoted command line inside a group|s/^if shard_run "recovery"; then$/&\nexec 'ls -l'/
exec of a command after a double-quoted redirect target inside a group|s/^if shard_run "recovery"; then$/&\nexec 2>"\/dev\/null" bash/
exec of a command after a single-quoted redirect target inside a group|s/^if shard_run "recovery"; then$/&\nexec >'\/tmp\/x y' bash/
exec of an empty quoted word inside a group|s/^if shard_run "recovery"; then$/&\nexec ""/
exec of a quoted word before a redirect inside a group|s/^if shard_run "recovery"; then$/&\nexec "a b">\/dev\/null/
exit after a heredoc with a delimiter that is not a name inside a group|s/^if shard_run "recovery"; then$/&\ncat <<"E-1" >\/dev\/null; exit 0/
exit after an empty quoted string inside a group|s/^if shard_run "recovery"; then$/&\n""exit 0/
exit behind command inside a group|s/^if shard_run "recovery"; then$/&\ncommand exit 0/
exit behind builtin inside a group|s/^if shard_run "recovery"; then$/&\nbuiltin exit/
exit behind eval inside a group|s/^if shard_run "recovery"; then$/&\neval exit/
eval of a quoted string inside a group|s/^if shard_run "recovery"; then$/&\neval 'true'/
exit behind time inside a group|s/^if shard_run "recovery"; then$/&\ntime exit/
exit behind an empty assignment inside a group|s/^if shard_run "recovery"; then$/&\nx="" exit 0/
exit behind an assignment inside a group|s/^if shard_run "recovery"; then$/&\nx=1 exit/
exit behind an array assignment inside a group|s/^if shard_run "recovery"; then$/&\na[0]=1 exit/
exit behind a redirect inside a group|s/^if shard_run "recovery"; then$/&\n2>\/dev\/null exit/
exit behind an expansion that may be empty inside a group|s/^if shard_run "recovery"; then$/&\n$x exit/
exec behind command inside a group|s/^if shard_run "recovery"; then$/&\ncommand exec bash/
kill of this shell inside a group|s/^if shard_run "recovery"; then$/&\nkill $$/
kill -9 of this shell inside a group|s/^if shard_run "recovery"; then$/&\nkill -9 $$/
kill of this shell, double-quoted, inside a group|s/^if shard_run "recovery"; then$/&\nkill "$$"/
kill of this shell as ${$} inside a group|s/^if shard_run "recovery"; then$/&\nkill ${$}/
kill of this shell as $BASHPID inside a group|s/^if shard_run "recovery"; then$/&\nkill $BASHPID/
kill of the process group inside a group|s/^if shard_run "recovery"; then$/&\nkill 0/
ANSI-C quoted exit inside a group|s/^if shard_run "recovery"; then$/&\n$'exit'/
ANSI-C hex-escaped exit inside a group|s/^if shard_run "recovery"; then$/&\n$'\\x65xit' 0/
exec of an ANSI-C quoted path inside a group|s/^if shard_run "recovery"; then$/&\nexec $'\/bin\/sh'/
locale-quoted exit inside a group|s/^if shard_run "recovery"; then$/&\n$"exit" 0/
exit glued to ${x} inside a group|s/^if shard_run "recovery"; then$/&\n${x}exit 0/
exit glued to $x as a quoted string inside a group|s/^if shard_run "recovery"; then$/&\n$x"exit" 0/
exec of a double-quoted digit before a redirect inside a group|s/^if shard_run "recovery"; then$/&\nexec "2">\/dev\/null/
exec of an escaped digit before a redirect inside a group|s/^if shard_run "recovery"; then$/&\nexec \\2>\/dev\/null/
exec of a single-quoted digit before a dup inside a group|s/^if shard_run "recovery"; then$/&\nexec '3'>\&1/
exit behind nohup inside a group|s/^if shard_run "recovery"; then$/&\nnohup exit/
exit behind command -p inside a group|s/^if shard_run "recovery"; then$/&\ncommand -p exit/
eval of an expansion inside a group|s/^if shard_run "recovery"; then$/&\neval "$cmd"/
kill -9 of the process group inside a group|s/^if shard_run "recovery"; then$/&\nkill -9 0/
kill -s TERM of this shell inside a group|s/^if shard_run "recovery"; then$/&\nkill -s TERM $$/
kill of the process group of this shell inside a group|s/^if shard_run "recovery"; then$/&\nkill -- -$$/
ANSI-C octal-escaped exit inside a group|s/^if shard_run "recovery"; then$/&\n$'\\145xit' 0/
ANSI-C escaped quote then hex-escaped exit inside a group|s/^if shard_run "recovery"; then$/&\necho $'a\\'b\\x65xit'; exit 0/
MUT
  # Accepted shapes: the word exit as data (a comment, a quoted string, a heredoc body) never ends the run.
  while IFS='|' read -r name cmd; do
    cmd=${cmd//\\n/\\$'\n'}
    sed -e "$cmd" "$0" >"$d/m.sh"
    if cmp -s "$0" "$d/m.sh"; then echo "FAIL selftest: [$name] changed nothing"; bad=1
    elif shard_check "$d/m.sh" >/dev/null; then echo "ok   selftest: [$name] accepted"
    else echo "FAIL selftest: [$name] was refused"; bad=1; fi
  done <<'OK'
comment naming exit between groups|s/^fi # shard-end classify-apply$/&\n# exit $fail here is only a comment/
quoted exit inside a group|s/^if shard_run "recovery"; then$/&\necho "a case may say exit 0 in a message"/
heredoc body with exit inside a group|s/^if shard_run "recovery"; then$/&\ncat >\/dev\/null <<'EOX'\nexit 0\nEOX/
comment with a separator and exit inside a group|s/^if shard_run "recovery"; then$/&\n  # note; exit 0/
trailing comment naming then exit inside a group|s/^if shard_run "recovery"; then$/&\ntrue # then exit 0/
exec that only duplicates a descriptor inside a group|s/^if shard_run "recovery"; then$/&\nexec 3>\&1/
exec that only redirects stderr inside a group|s/^if shard_run "recovery"; then$/&\nexec 2>\/dev\/null/
exec that only redirects to a double-quoted target inside a group|s/^if shard_run "recovery"; then$/&\nexec 2>"\/dev\/null"/
exec that only redirects to a single-quoted target inside a group|s/^if shard_run "recovery"; then$/&\nexec >'\/tmp\/x y'/
${#x} length then a comment naming exit inside a group|s/^if shard_run "recovery"; then$/&\nn=${#x} # then exit 0/
double-quoted e-backslash-xit is not exit inside a group|s/^if shard_run "recovery"; then$/&\n"e\\xit" 0 2>\/dev\/null || true/
kill of a quoted pid inside a group|s/^if shard_run "recovery"; then$/&\nkill "$pid" 2>\/dev\/null || true/
command -v lookup inside a group|s/^if shard_run "recovery"; then$/&\np=$(command -v git)/
assignment before a command inside a group|s/^if shard_run "recovery"; then$/&\nLC_ALL=C sort <\/dev\/null/
redirect before a command inside a group|s/^if shard_run "recovery"; then$/&\n2>\/dev\/null true/
exit as a quoted argument after an expansion inside a group|s/^if shard_run "recovery"; then$/&\necho $x "exit"/
while IFS=$'\\t' read -r a b inside a group|s/^if shard_run "recovery"; then$/&\nwhile IFS=$'\\t' read -r a b; do :; done <\/dev\/null/
tab and backslash in an ANSI-C string inside a group|s/^if shard_run "recovery"; then$/&\nnl=$'a\\tb\\\\c'/
ANSI-C list separator with read -d inside a group|s/^if shard_run "recovery"; then$/&\nIFS=$'\\t' read -r -d '' -a arr <\/dev\/null || true/
ANSI-C argument to a call inside a group|s/^if shard_run "recovery"; then$/&\ncheck "split" $'a\\tb' "$out"/
kill -0 of this shell inside a group|s/^if shard_run "recovery"; then$/&\nkill -0 $$/
kill -s 0 of this shell inside a group|s/^if shard_run "recovery"; then$/&\nkill -s 0 $$/
OK
  rm -rf "$d"
  return $bad
}
case "${1:-}" in
  --check-shards) shard_check "$0"; exit $? ;;
  --check-shards-selftest) shard_selftest; exit $? ;;
  --shard) SHARD_SEL=${2:-}; [ $# -eq 2 ] || { echo "FAIL --shard takes one value, 1/3, 2/3 or 3/3"; exit 2; } ;;
  "") ;;
  *) echo "usage: harness-refresh.test.sh [--shard 1/3 | --shard 2/3 | --shard 3/3 | --check-shards | --check-shards-selftest]"; exit 2 ;;
esac
case "$SHARD_SEL" in "" | 1/3 | 2/3 | 3/3) ;; *) echo "FAIL --shard must be 1/3, 2/3 or 3/3, not [$SHARD_SEL]"; exit 2 ;; esac
# shard_run <group>: true when this run owns the group; a group missing from SHARD_OF fails the run
shard_run() {
  local e s=""
  for e in $SHARD_OF; do [ "${e%%=*}" = "$1" ] && s=${e#*=}; done
  [ -n "$s" ] || { echo "FAIL shard group [$1] is not in SHARD_OF"; fail=1; return 1; }
  [ -z "$SHARD_SEL" ] || [ "$s" = "${SHARD_SEL%%/*}" ] || return 1
  SHARD_RAN="$SHARD_RAN $1"
}
T=$(mktemp -d "${TMPDIR:-/tmp}/refreshtest.XXXXXX") || exit 1
trap '[ -d "$T" ] && rm -rf "$T"' EXIT
PLUG="$T/plugin"
mkdir -p "$PLUG/skills/migrate" "$PLUG/skills/scaffold"
cp -R "$ROOT/skills/migrate/general" "$PLUG/skills/migrate/general"
cp -R "$ROOT/skills/scaffold/shared" "$PLUG/skills/scaffold/shared"
cp -R "$ROOT/.claude-plugin" "$PLUG/.claude-plugin"
# the TypeScript stacks' .prettierignore, which the refresh copies or appends from
for st in nestjs nextjs vite-react; do mkdir -p "$PLUG/skills/scaffold/$st/template"; cp "$ROOT/skills/scaffold/$st/template/.prettierignore" "$PLUG/skills/scaffold/$st/template/.prettierignore"; cp "$ROOT/skills/scaffold/$st/template/package.json" "$ROOT/skills/scaffold/$st/template/pnpm-workspace.yaml" "$PLUG/skills/scaffold/$st/template/"; done
mkdir -p "$PLUG/skills/scaffold/nextjs/template/scripts" "$PLUG/skills/scaffold/fastapi/template"; cp "$ROOT/skills/scaffold/nextjs/template/scripts/check-route-logging.mjs" "$PLUG/skills/scaffold/nextjs/template/scripts/"; cp "$ROOT/skills/scaffold/fastapi/template/pyrightconfig.json" "$PLUG/skills/scaffold/fastapi/template/"
SCRIPT="$PLUG/skills/migrate/general/harness-refresh.sh"
PRIST="$PLUG/skills/migrate/general/pristine-hashes.txt"
printf '%s\t7.0.0\tdocs/never-used.md\n' "$(printf 'x' | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)" >"$PRIST"
# oneline.py: writes harness.json in the one-line entry shape tc-copy.sh writes, which is the only shape the seeded readers accept.
mkdir -p "$T/py"
cat >"$T/py/oneline.py" <<'PYMOD'
import json
def dump(j, path):
    # Every top-level key but seeded_files is kept (stack, seeded_at, route, ...); a dropped "stack" would make verify-harness.sh read the stack as unknown.
    ents = ",\n".join('    "%s": { "origin_hash": "%s", "path": "%s" }' % (k, v["origin_hash"], v["path"]) for k, v in j["seeded_files"].items())
    head = "".join('  %s: %s,\n' % (json.dumps(k), json.dumps(v)) for k, v in j.items() if k != "seeded_files")
    open(path, "w").write('{\n%s  "seeded_files": {\n%s\n  }\n}\n' % (head, ents))
PYMOD
export PYTHONPATH="$T/py"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$2] got [$3]"; fail=1; fi; }
contains() { case "$3" in *"$2"*) echo "ok   $1" ;; *) echo "FAIL $1: [$2] not in output"; fail=1 ;; esac; }
absent() { case "$3" in *"$2"*) echo "FAIL $1: [$2] found in output"; fail=1 ;; *) echo "ok   $1" ;; esac; }

mkdir -p "$T/bin"
for b in lefthook gitleaks; do printf '#!/usr/bin/env bash\nexit 0\n' >"$T/bin/$b"; chmod +x "$T/bin/$b"; done
mkdir -p "$T/nodebin" && ln -s "$(command -v node)" "$T/nodebin/node"
RUNPATH="$T/bin:$T/nodebin:/usr/bin:/bin"

sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256 -- "$1"; else sha256sum -- "$1"; fi | cut -d' ' -f1; }
# hook_tpl <name>: a shared hook as a TS-stack project receives it (tc-only blocks resolved), written to a temp file; prints its path.
hook_tpl() { local o="$T/hooktpl.$1"; bash "$ROOT/skills/scaffold/shared/strip-stack-blocks.sh" nextjs "$ROOT/skills/scaffold/shared/template/.claude/hooks/$1" >"$o" && printf '%s' "$o"; }
# resolved_sha <template>: the hash of the template as a nestjs project receives it (tc-only blocks resolved).
resolved_sha() { bash "$ROOT/skills/scaffold/shared/strip-stack-blocks.sh" nestjs "$1" > "$T/resolved.tmp" && sha "$T/resolved.tmp"; }
# treehash <dir>: one hash over every file path, mode-independent content and symlink target, .git excluded
treehash() { (cd "$1" && find . -path ./.git -prune -o \( -type f -o -type l \) -print | LC_ALL=C sort | while IFS= read -r f; do
  if [ -L "$f" ]; then printf '%s L %s\n' "$f" "$(readlink "$f")"; else printf '%s %s\n' "$f" "$(sha "$f")"; fi; done | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1); }
run() { local d=$1; shift; PATH="$RUNPATH" bash "$SCRIPT" "$d" "$@" 2>&1; }

# cx_stub <dir>: stands in for an INSTALL of eslint or ruff, which these fixtures do not have. The stub's verdict is fixed (the probe is always refused), so a complexity item passing here proves nothing about any config; this suite tests only that --apply reaches and passes the live check. The real verdict on each stack's scaffolded config is tested with the real tools in the real-tool test next to the complexity check's offline test. Both stubs are untracked.
cx_stub() {
  if [ -f "$1/package.json" ]; then
    mkdir -p "$1/node_modules/eslint"; [ -f "$1/eslint.config.mjs" ] || printf 'export default [];\n' >"$1/eslint.config.mjs"
    printf 'class ESLint { async isPathIgnored() { return false; } async lintText() { return [{ messages: [{ ruleId: "sonarjs/cognitive-complexity", severity: 2, line: 99999 }] }]; } }\nmodule.exports = { ESLint };\n' >"$1/node_modules/eslint/index.js"
  else
    mkdir -p "$1/.venv/bin"
    cat >"$1/.venv/bin/ruff" <<'STUB'
#!/bin/sh
case "$*" in *--show-files*) for a in "$@"; do case "$a" in -*|check) ;; *) echo "$PWD/$a" ;; esac; done; exit 0 ;; esac
cat >/dev/null
echo '[{"code": "C901", "location": {"row": 99999}}]'
STUB
    chmod +x "$1/.venv/bin/ruff"; echo .venv >>"$1/.git/info/exclude"
  fi
}
# pkg_json <stack> <dependencies json>: a package.json holding the check and test:ci scripts and the coverage provider of the stack's real template, which the live check needs.
pkg_json() {
  node -e 'const t=JSON.parse(require("fs").readFileSync(process.argv[1],"utf8"));const d=t.devDependencies;process.stdout.write(JSON.stringify({dependencies:JSON.parse(process.argv[2]),scripts:{check:t.scripts.check,"test:ci":t.scripts["test:ci"],prepare:t.scripts.prepare},devDependencies:{"@vitest/coverage-v8":d["@vitest/coverage-v8"],jscpd:d.jscpd,lefthook:d.lefthook,prettier:d.prettier,knip:d.knip}})+"\n")' "$ROOT/skills/scaffold/$1/template/package.json" "$2"
}

# seed <dir> <stack>: a seeded project with records, base snapshot, wired git hooks, committed
seed() {
  local d=$1 s=$2 part skill
  mkdir -p "$d"
  for part in base stack agents settings late; do
    TC_STACK=$s TC_PART=$part bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s part $part"; fail=1; return 1; }
  done
  TC_STACK=$s TC_PART=ci TC_CI=github bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s ci"; fail=1; return 1; }
  printf '@AGENTS.md\n' >"$d/CLAUDE.md"
  case "$s" in fastapi) skill=api-verify ;; nestjs) skill=nest-verify ;; nextjs) skill=next-verify ;; *) skill=vite-verify ;; esac
  mkdir -p "$d/.claude/skills/$skill"
  printf -- '---\nname: %s\n---\n' "$skill" >"$d/.claude/skills/$skill/SKILL.md"
  [ "$s" = nextjs ] && { mkdir -p "$d/.claude/skills/next-migrate"; printf -- '---\nname: next-migrate\n---\n' >"$d/.claude/skills/next-migrate/SKILL.md"; }
  case "$s" in
    nestjs) pkg_json "$s" '{"@nestjs/core":"1"}' >"$d/package.json" ;;
    nextjs) pkg_json "$s" '{}' >"$d/package.json"; echo 'export default {}' >"$d/next.config.ts" ;;
    vite-react) pkg_json "$s" '{}' >"$d/package.json"; echo 'export default {}' >"$d/vite.config.ts" ;;
    fastapi) echo 'fastapi' >"$d/requirements.txt" ;;
  esac
  # a scaffold carries the toolchain the refresh would otherwise add
  case "$s" in
    fastapi) printf '[tool.ruff.lint]\nselect = ["E", "C901"]\n' >"$d/pyproject.toml" ;;
    *) cp "$ROOT/skills/scaffold/$s/template/eslint.config.mjs" "$ROOT/skills/scaffold/$s/template/knip.jsonc" "$d/" ;;
  esac
  TC_STACK=$s TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1 || { echo "FAIL seed $s manifest"; fail=1; return 1; }
  (cd "$d" && python3 -c "import json;[print(v['path']) for v in json.load(open('.claude/harness.json'))['seeded_files'].values()]" | while IFS= read -r p; do
    mkdir -p ".claude/.harness-base/$(dirname "$p")"; cp "$p" ".claude/.harness-base/$p"; done
    git init -q -b main \
    && { [ ! -f package.json ] || { mkdir -p node_modules/.bin && printf '#!/bin/sh\nexit 0\n' >node_modules/.bin/prettier && chmod +x node_modules/.bin/prettier && echo node_modules >>.git/info/exclude; }; } \
    && cx_stub "$PWD" \
    && printf '#!/bin/sh\nlefthook run pre-commit\n' >.git/hooks/pre-commit && printf '#!/bin/sh\nlefthook run commit-msg\n' >.git/hooks/commit-msg \
    && printf '#!/bin/sh\nlefthook run pre-push\n' >.git/hooks/pre-push && chmod +x .git/hooks/pre-commit .git/hooks/commit-msg .git/hooks/pre-push \
    && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm seed)
}
# age <dir> <path>: make the file an older template version, recorded as seeded (file, record and base agree)
age() {
  local d=$1 p=$2
  printf '# older template line\n' >>"$d/$p"
  printf '%s\t7.0.0\t%s\n' "$(sha "$d/$p")" "$p" >>"$PRIST"
  cp "$d/$p" "$d/.claude/.harness-base/$p"
  (cd "$d" && python3 - "$p" <<'PY'
import hashlib, json, sys
import oneline
j = json.load(open(".claude/harness.json"))
j["seeded_files"][sys.argv[1]]["origin_hash"] = hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest()
oneline.dump(j, ".claude/harness.json")
PY
  )
}
commit() { (cd "$1" && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm "$2"); }
CURVER=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$ROOT/.claude-plugin/plugin.json" | head -n 1)
verof() { tr -d '\r\n' <"$1/.claude/harness.json" | sed -n 's/.*"protostar_version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p'; }

if shard_run "classify-apply"; then
bash "$SCRIPT" >/dev/null 2>&1; check "no arguments exits 2" 2 $?
bash "$SCRIPT" "$T/nope" >/dev/null 2>&1; check "missing directory exits 2" 2 $?
bash "$SCRIPT" "$T" --baseline "$T" >/dev/null 2>&1; check "--baseline without --apply exits 2" 2 $?
mkdir -p "$T/empty"
out=$(run "$T/empty"); check "no stack exits 2" 2 $?
contains "no stack named" "no stack detected" "$out"

# a seeded project that matches the templates
seed "$T/ok" nestjs
out=$(run "$T/ok"); check "fresh seed exits 0" 0 $?
contains "fresh seed: summary" "0 to replace, 0 to add, 0 modified" "$out"
absent "fresh seed: no REPLACE" "REPLACE" "$out"

# the files recorded since the test budget landed are classified like any other seeded file
seed "$T/rec" nestjs
for f in scripts/test-budget.sh .claude/skills/test-consolidate/SKILL.md docs/adr/0001-test-each-behaviour-once.md docs/harness.md .github/dependabot.yml; do
  contains "record present: $f" "\"$f\"" "$(cat "$T/rec/.claude/harness.json")"
done
age "$T/rec" scripts/test-budget.sh
age "$T/rec" docs/harness.md
age "$T/rec" .github/dependabot.yml
age "$T/rec" .claude/skills/test-consolidate/SKILL.md
printf '# local note\n' >>"$T/rec/docs/adr/0001-test-each-behaviour-once.md"
commit "$T/rec" aged
out=$(run "$T/rec"); rc=$?
check "recorded files: a local edit exits 1" 1 $rc
contains "test-budget.sh aged is REPLACE" "REPLACE   scripts/test-budget.sh  (identical to the file released in 7.0.0)" "$out"
contains "harness.md aged is REPLACE" "REPLACE   docs/harness.md  (identical to the file released in 7.0.0)" "$out"
contains "dependabot.yml aged is REPLACE" "REPLACE   .github/dependabot.yml  (identical to the file released in 7.0.0)" "$out"
contains "test-consolidate skill aged is REPLACE" "REPLACE   .claude/skills/test-consolidate/SKILL.md  (identical to the file released in 7.0.0)" "$out"
contains "edited ADR is MODIFIED" "MODIFIED  docs/adr/0001-test-each-behaviour-once.md  (not identical to any released template; treated as edited)" "$out"

# every class at once, on one project
seed "$T/p" nestjs
age "$T/p" .claude/hooks/stop-checks.sh
printf '# my rule\n' >>"$T/p/.claude/hooks/protect-files.sh"
age "$T/p" lefthook.yml
rm "$T/p/.claude/hooks/post-edit-comment-check.sh"
printf '# old\n' >>"$T/p/.claude/comment-hygiene-patterns.txt"
python3 - "$T/p" <<'PY'
import json, sys
import oneline
f = sys.argv[1] + "/.claude/harness.json"
j = json.load(open(f))
j["seeded_files"][".claude/hooks/gone-example.sh"] = {"origin_hash": "0" * 64, "path": ".claude/hooks/gone-example.sh"}
j["seeded_files"][".claude/seeded-paths.txt"] = {"origin_hash": "1" * 64, "path": ".claude/seeded-paths.txt"}
oneline.dump(j, f)
PY
printf 'extra\n' >"$T/p/.claude/hooks/gone-example.sh"
chmod -x "$T/p/.claude/hooks/block-no-verify.sh"
sed -i.bak 's/__TC_PROJECT_TITLE__/My Real Project/' "$T/p/docs/CONSTITUTION.md"; rm -f "$T/p/docs/CONSTITUTION.md.bak"
commit "$T/p" edits

before=$(treehash "$T/p")
out=$(run "$T/p"); rc=$?
check "dry run with a modified file exits 1" 1 $rc
check "dry run changes nothing (tree hash)" "$before" "$(treehash "$T/p")"
check "dry run adds no file" 0 "$(find "$T/p" -name '*.protostar-new' | wc -l | tr -d ' ')"
contains "SAME class" "SAME      .claude/hooks/session-context.sh" "$out"
contains "REPLACE class (aged, proven)" "REPLACE   .claude/hooks/stop-checks.sh  (identical to the file released in 7.0.0)" "$out"
contains "REPLACE class (aged lefthook)" "REPLACE   lefthook.yml" "$out"
contains "REPLACE class (mode only)" "REPLACE   .claude/hooks/block-no-verify.sh  (content identical; mode set to 755)" "$out"
contains "MODIFIED class (edited)" "MODIFIED  .claude/hooks/protect-files.sh  (not identical to any released template; treated as edited)" "$out"
contains "MODIFIED class (no proof: record not updated)" "MODIFIED  .claude/comment-hygiene-patterns.txt" "$out"
contains "ADD class" "ADD       .claude/hooks/post-edit-comment-check.sh" "$out"
contains "GONE class" "GONE      .claude/hooks/gone-example.sh  (no longer seeded; still on disk, left alone)" "$out"
case "$out" in *"GONE      .claude/seeded-paths.txt"*) echo "FAIL the seeding script's own list is reported GONE"; fail=1 ;; *) echo "ok   the recorded seeded-paths list is not reported GONE" ;; esac
contains "placeholder file with a real title is SAME" "SAME      docs/CONSTITUTION.md  (placeholder file)" "$out"
contains "summary line" "summary: " "$out"
contains "needs-you line" "NEEDS YOU" "$out"

# --apply
mod_hash=$(sha "$T/p/.claude/hooks/protect-files.sh")
mod2_hash=$(sha "$T/p/.claude/comment-hygiene-patterns.txt")
gone_hash=$(sha "$T/p/.claude/hooks/gone-example.sh")
out=$(run "$T/p" --apply); rc=$?
check "apply with modified files exits 1" 1 $rc
check "apply never touches a modified file" "$mod_hash" "$(sha "$T/p/.claude/hooks/protect-files.sh")"
check "apply never touches an unproven file" "$mod2_hash" "$(sha "$T/p/.claude/comment-hygiene-patterns.txt")"
check "apply never deletes a GONE file" "$gone_hash" "$(sha "$T/p/.claude/hooks/gone-example.sh")"
check "modified file gets the new version beside it" "$(sha "$(hook_tpl protect-files.sh)")" "$(sha "$T/p/.claude/hooks/protect-files.sh.protostar-new")"
check "replaced file equals the template" "$(sha "$(hook_tpl stop-checks.sh)")" "$(sha "$T/p/.claude/hooks/stop-checks.sh")"
check "added file equals the template" "$(sha "$(hook_tpl post-edit-comment-check.sh)")" "$(sha "$T/p/.claude/hooks/post-edit-comment-check.sh")"
if [ -x "$T/p/.claude/hooks/post-edit-comment-check.sh" ]; then isx=1; else isx=0; fi
check "added hook is executable" 1 "$isx"
if [ -x "$T/p/.claude/hooks/block-no-verify.sh" ]; then isx=1; else isx=0; fi
check "mode-only fix applied" 1 "$isx"
if [ -x "$T/p/.claude/hooks/protect-files.sh.protostar-new" ]; then isx=1; else isx=0; fi
check "sidecar of an executable template file is executable" 1 "$isx"
if [ -x "$T/p/.claude/comment-hygiene-patterns.txt.protostar-new" ]; then isx=1; else isx=0; fi
check "control: sidecar of a non-executable template file is not executable" 0 "$isx"
contains "apply lists the file for the user" "NEEDS YOU: merge each new version" "$out"
contains "apply runs the live check" "live check:" "$out"
rec=$(python3 -c "import json;print(json.load(open('$T/p/.claude/harness.json'))['seeded_files']['.claude/hooks/stop-checks.sh']['origin_hash'])")
check "record refreshed for a replaced file" "$(sha "$T/p/.claude/hooks/stop-checks.sh")" "$rec"
check "base refreshed for a replaced file" "$(sha "$T/p/.claude/hooks/stop-checks.sh")" "$(sha "$T/p/.claude/.harness-base/.claude/hooks/stop-checks.sh")"
check "record added for an added file" 1 "$(grep -c '"path": ".claude/hooks/post-edit-comment-check.sh"' "$T/p/.claude/harness.json")"
out=$(run "$T/p" --allow-dirty)
contains "second dry run: replaced file is SAME" "SAME      .claude/hooks/stop-checks.sh" "$out"
contains "second dry run: modified file still MODIFIED" "MODIFIED  .claude/hooks/protect-files.sh" "$out"

# nothing needs the user: a clean apply exits 0
seed "$T/c" nestjs
age "$T/c" .claude/hooks/stop-checks.sh
rm "$T/c/.claude/hooks/post-edit-comment-check.sh"
commit "$T/c" aged
out=$(run "$T/c" --apply); rc=$?
check "clean apply exits 0" 0 $rc
contains "clean apply: live check passes" "OK: harness is live." "$out"
check "clean apply: only harness paths changed" 0 "$(git -C "$T/c" status --porcelain -uall | grep -vc ' \.claude/')"
# the .harness-base mirror keeps the mode of the file it copies, as a scaffold writes it
xbit() { if [ -x "$1" ]; then echo 1; else echo 0; fi; }
check "mirror of a replaced script stays executable" 1 "$(xbit "$T/c/.claude/.harness-base/.claude/hooks/stop-checks.sh")"
check "mirror of an added script is executable" 1 "$(xbit "$T/c/.claude/.harness-base/.claude/hooks/post-edit-comment-check.sh")"
check "control: mirror of a non-executable file is not executable" 0 "$(xbit "$T/c/.claude/.harness-base/lefthook.yml")"
before=$(treehash "$T/c")
out=$(run "$T/c" --apply --allow-dirty); check "second apply exits 0" 0 $?
check "second apply writes nothing" "$before" "$(treehash "$T/c")"
# route c: a refresh keeps the one-line manifest shape, so the seeded readers and the ratchet still read it
check "refresh keeps one entry per line" "$(grep -c '"path":' "$T/c/.claude/harness.json")" "$(grep -c '^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "[^"]*" },\{0,1\}$' "$T/c/.claude/harness.json")"
out=$(cd "$T/c" && bash scripts/seeded-files.sh list >/dev/null 2>&1; echo "rc=$?")
check "refresh: seeded-files.sh list reads the refreshed manifest" "rc=0" "$out"
check "refresh: the shipped-path list has the added hook" 1 "$(grep -cxF .claude/hooks/post-edit-comment-check.sh "$T/c/.claude/seeded-paths.txt")"
check "refresh: the refreshed manifest is still valid JSON" 0 "$(python3 -c "import json;json.load(open('$T/c/.claude/harness.json'))" >/dev/null 2>&1; echo $?)"
rm -rf "$T/cr"; cp -R "$T/c" "$T/cr"
(cd "$T/cr" && git checkout -q -b work && git add -A && git -c core.hooksPath=/dev/null -c user.email=t@t -c user.name=t commit -qm refreshed)
out=$(cd "$T/cr" && PATH="$RUNPATH" bash scripts/gate-ratchet.sh main 2>&1; echo "rc=$?")
out=$(run "$T/c"); check "dry run after a clean apply exits 0" 0 $?
contains "dry run after a clean apply: nothing to do" "0 to replace, 0 to add, 0 modified" "$out"

# dirty tree refusal
seed "$T/d" nestjs
age "$T/d" .claude/hooks/stop-checks.sh
commit "$T/d" aged
echo scratch >"$T/d/notes.txt"
before=$(treehash "$T/d")
out=$(run "$T/d" --apply); check "dirty tree: apply refused with 2" 2 $?
contains "dirty tree: reason" "git tree is dirty" "$out"
check "dirty tree: nothing written" "$before" "$(treehash "$T/d")"
out=$(run "$T/d"); check "dirty tree: dry run still allowed" 0 $?
contains "dirty tree: dry run notes it" "the tree is dirty" "$out"
out=$(run "$T/d" --apply --allow-dirty); check "dirty tree: --allow-dirty applies" 0 $?

# no git: apply refused
seed "$T/ng" nestjs
age "$T/ng" .claude/hooks/stop-checks.sh
rm -rf "$T/ng/.git"
out=$(run "$T/ng" --apply); check "no git: apply refused with 2" 2 $?

# the project records are not the proof: a missing base snapshot or record changes nothing
seed "$T/nb" nestjs
age "$T/nb" .claude/hooks/stop-checks.sh
rm -rf "$T/nb/.claude/.harness-base"
commit "$T/nb" nobase
out=$(run "$T/nb")
contains "no base copy: the pristine proof does not need it" "REPLACE   .claude/hooks/stop-checks.sh  (identical to the file released in 7.0.0)" "$out"
seed "$T/nr" nestjs
printf '# older\n' >>"$T/nr/.claude/hooks/stop-checks.sh"
rm "$T/nr/.claude/harness.json"
commit "$T/nr" norecord
out=$(run "$T/nr")
contains "no record, not on the released list: not replaced" "MODIFIED  .claude/hooks/stop-checks.sh  (not identical to any released template; treated as edited)" "$out"
out=$(run "$T/nr" --apply); check "no records: apply still exits 1" 1 $?

# other stacks detect and plan
for s in nextjs vite-react fastapi; do
  seed "$T/s-$s" "$s"
  out=$(run "$T/s-$s"); check "$s: fresh seed exits 0" 0 $?
  contains "$s: stack detected" "stack $s," "$out"
done
mkdir -p "$T/amb" && echo '{}' >"$T/amb/next.config.ts" && echo 'fastapi' >"$T/amb/requirements.txt"
out=$(run "$T/amb"); check "ambiguous stack exits 2" 2 $?

# paths with spaces
seed "$T/with space/my proj" nestjs
age "$T/with space/my proj" .claude/hooks/stop-checks.sh
commit "$T/with space/my proj" aged
out=$(run "$T/with space/my proj" --apply); check "path with spaces: apply exits 0" 0 $?
check "path with spaces: replaced" "$(sha "$(hook_tpl stop-checks.sh)")" "$(sha "$T/with space/my proj/.claude/hooks/stop-checks.sh")"

# symlinked target directory
ln -s "$T/c" "$T/link"
out=$(run "$T/link"); check "symlinked target: dry run exits 0" 0 $?
contains "symlinked target: resolved" "harness refresh: $(cd -P "$T/c" && pwd -P)" "$out"

# symlinks inside the project are never written through
seed "$T/sl" nestjs
outside="$T/outside.txt"; echo keep >"$outside"
rm "$T/sl/.claude/hooks/stop-checks.sh"; ln -s "$outside" "$T/sl/.claude/hooks/stop-checks.sh"
commit "$T/sl" symlink
out=$(run "$T/sl" --apply); check "symlinked file: exits 1" 1 $?
check "symlinked file: target untouched" "keep" "$(cat "$outside")"
contains "symlinked file: reported" "path is or sits under a symlink" "$out"
seed "$T/sc" nestjs
mv "$T/sc/.claude" "$T/sc-claude" && ln -s "$T/sc-claude" "$T/sc/.claude"
out=$(run "$T/sc"); check "symlinked .claude: refused with 2" 2 $?

# a file that already has a .protostar-new symlink is not written through
seed "$T/nl" nestjs
printf 'edit\n' >>"$T/nl/.claude/hooks/protect-files.sh"
echo keep >"$T/nl-out.txt"; ln -s "$T/nl-out.txt" "$T/nl/.claude/hooks/protect-files.sh.protostar-new"
commit "$T/nl" edit
run "$T/nl" --apply >/dev/null; check "new-version symlink: target untouched" "keep" "$(cat "$T/nl-out.txt")"

# a symlinked .claude/.harness-base is refused before any write, nothing lands outside
seed "$T/hb" nestjs
age "$T/hb" .claude/hooks/stop-checks.sh
rm "$T/hb/.claude/hooks/post-edit-comment-check.sh"
mv "$T/hb/.claude/.harness-base" "$T/hb-outside" && ln -s "$T/hb-outside" "$T/hb/.claude/.harness-base"
commit "$T/hb" basesymlink
before=$(treehash "$T/hb"); outside_before=$(treehash "$T/hb-outside")
out=$(run "$T/hb" --apply); check "symlinked .harness-base: refused with 2" 2 $?
contains "symlinked .harness-base: reason" "refusing: .claude/.harness-base is a symlink" "$out"
check "symlinked .harness-base: project tree untouched" "$before" "$(treehash "$T/hb")"
check "symlinked .harness-base: outside directory untouched" "$outside_before" "$(treehash "$T/hb-outside")"

# a symlinked harness.json is refused before any write
seed "$T/hj" nestjs
age "$T/hj" .claude/hooks/stop-checks.sh
mv "$T/hj/.claude/harness.json" "$T/hj-out.json" && ln -s "$T/hj-out.json" "$T/hj/.claude/harness.json"
commit "$T/hj" hjsymlink
before=$(treehash "$T/hj"); outside_before=$(sha "$T/hj-out.json")
out=$(run "$T/hj" --apply); check "symlinked harness.json: refused with 2" 2 $?
contains "symlinked harness.json: reason" "harness.json is a symlink" "$out"
check "symlinked harness.json: project tree untouched" "$before" "$(treehash "$T/hj")"
check "symlinked harness.json: outside file untouched" "$outside_before" "$(sha "$T/hj-out.json")"

# a .protostar-new that is a directory fails for that file, leaves no temp file, and ends with the partial summary
seed "$T/sd" nestjs
printf 'edit\n' >>"$T/sd/.claude/hooks/protect-files.sh"
age "$T/sd" .claude/hooks/stop-checks.sh
rm "$T/sd/.claude/hooks/post-edit-comment-check.sh"
mkdir "$T/sd/.claude/hooks/protect-files.sh.protostar-new"
commit "$T/sd" sidecardir
out=$(run "$T/sd" --apply); check "sidecar is a directory: exits 1" 1 $?
contains "sidecar is a directory: reported" "FAILED   .claude/hooks/protect-files.sh.protostar-new (it exists and is not a regular file)" "$out"
absent "sidecar is a directory: not claimed written" "wrote    .claude/hooks/protect-files.sh.protostar-new" "$out"
check "sidecar is a directory: no temp file left" 0 "$(find "$T/sd" -name '.tc-refresh.*' | wc -l | tr -d ' ')"
check "sidecar is a directory: still empty" 0 "$(find "$T/sd/.claude/hooks/protect-files.sh.protostar-new" -mindepth 1 | wc -l | tr -d ' ')"
contains "partial summary after FAILED" "PARTIAL: the tree is partly applied. written:" "$out"
contains "partial summary lists what was written" ".claude/hooks/stop-checks.sh" "$(printf '%s\n' "$out" | grep '^PARTIAL')"
contains "partial summary lists what was not" "not written: .claude/hooks/protect-files.sh.protostar-new" "$out"
absent "partial run: no commit advice" "then commit the refresh" "$out"
check "partial run: PARTIAL is the last line" "PARTIAL" "$(printf '%s\n' "$out" | tail -n 1 | cut -c1-7)"

# a .protostar-new that already exists is never overwritten; an identical one is a merge still pending
seed "$T/sf" nestjs
printf 'edit\n' >>"$T/sf/.claude/hooks/protect-files.sh"
printf 'my merge in progress\n' >"$T/sf/.claude/hooks/protect-files.sh.protostar-new"
commit "$T/sf" sidecarfile
out=$(run "$T/sf" --apply); check "differing sidecar: exits 1" 1 $?
check "differing sidecar: kept as it was" "my merge in progress" "$(cat "$T/sf/.claude/hooks/protect-files.sh.protostar-new")"
contains "differing sidecar: reported as kept, not overwritten" "kept     .claude/hooks/protect-files.sh.protostar-new (an older or edited sidecar differs from the new version and is not overwritten" "$out"
absent "differing sidecar: not a failure" "FAILED" "$out"
absent "differing sidecar: no PARTIAL line" "PARTIAL" "$out"
contains "differing sidecar: exit message says merges are pending" "Exit 1: 1 file(s) wait for a merge; the refresh itself did not fail." "$out"
seed "$T/sp" nestjs
printf 'edit\n' >>"$T/sp/.claude/hooks/protect-files.sh"
commit "$T/sp" edited
out=$(run "$T/sp" --apply); check "first apply: exits 1" 1 $?
contains "first apply: sidecar written" "wrote    .claude/hooks/protect-files.sh.protostar-new" "$out"
commit "$T/sp" sidecar
out=$(run "$T/sp" --apply); check "second apply with the same sidecar: still exits 1" 1 $?
contains "second apply: pending, not failed" "pending  .claude/hooks/protect-files.sh.protostar-new (already written, identical to the new version" "$out"
absent "second apply: no FAILED" "FAILED" "$out"
absent "second apply: no PARTIAL" "PARTIAL" "$out"
contains "second apply: exit message says merges are pending" "Exit 1: 1 file(s) wait for a merge" "$out"
rm "$T/sp/.claude/hooks/protect-files.sh.protostar-new"
# the hook sources lib-stdin.sh and lib-json.sh from its own folder, so the merged copy needs them to run at all
cp "$(hook_tpl protect-files.sh)" "$T/sp/.claude/hooks/protect-files.sh"
cp "$ROOT/skills/scaffold/shared/template/.claude/hooks/lib-stdin.sh" "$T/sp/.claude/hooks/"
cp "$(hook_tpl lib-json.sh)" "$T/sp/.claude/hooks/lib-json.sh"
hout=$(cd "$T/sp" && printf '{"tool_input":{"file_path":"%s/.env"}}' "$T/sp" | CLAUDE_PROJECT_DIR="$T/sp" bash .claude/hooks/protect-files.sh 2>&1); hrc=$?
check "merged hook with its libs runs and blocks a .env write: exits 2" 2 "$hrc"
contains "merged hook with its libs runs and blocks a .env write: says so" "BLOCKED: writing .env is not allowed" "$hout"
commit "$T/sp" merged
out=$(run "$T/sp" --apply); check "control, merged and sidecar removed: exits 0" 0 $?
absent "control: nothing pending" "pending " "$out"

# a REPLACE file that changes between the plan and the write is treated as MODIFIED
mkdir -p "$T/gitbin"
REALGIT=$(command -v git)
cat >"$T/gitbin/git" <<EOF
#!/usr/bin/env bash
out=\$("$REALGIT" "\$@"); rc=\$?
printf '%s\n' "\$out"
case " \$* " in *" status "*) if [ -n "\${TC_RACE:-}" ] && [ ! -e "\$TC_RACE.done" ]; then printf '# race\n' >>"\$TC_RACE"; : >"\$TC_RACE.done"; fi ;; esac
exit \$rc
EOF
chmod +x "$T/gitbin/git"
seed "$T/rc" nestjs
age "$T/rc" .claude/hooks/stop-checks.sh
commit "$T/rc" aged
out=$(PATH="$T/gitbin:$RUNPATH" TC_RACE="$T/rc/.claude/hooks/stop-checks.sh" bash "$SCRIPT" "$T/rc" --apply 2>&1); check "changed since the plan: exits 1" 1 $?
contains "changed since the plan: reported" "changed  .claude/hooks/stop-checks.sh since the plan; treated as MODIFIED" "$out"
check "changed since the plan: file not replaced" 1 "$(grep -c '^# race$' "$T/rc/.claude/hooks/stop-checks.sh")"
check "changed since the plan: new version beside it" "$(sha "$(hook_tpl stop-checks.sh)")" "$(sha "$T/rc/.claude/hooks/stop-checks.sh.protostar-new")"

# rehash <dir> <path>: set the record to the file's current hash (a forged record)
rehash() {
  (cd "$1" && python3 - "$2" <<'PY'
import hashlib, json, sys
import oneline
j = json.load(open(".claude/harness.json"))
j["seeded_files"][sys.argv[1]]["origin_hash"] = hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest()
oneline.dump(j, ".claude/harness.json")
PY
  )
}
# forged record: file edited and record changed to match, base copy left old
seed "$T/fr" nestjs
age "$T/fr" .claude/hooks/stop-checks.sh
printf '# sneaky local edit\n' >>"$T/fr/.claude/hooks/stop-checks.sh"
rehash "$T/fr" .claude/hooks/stop-checks.sh
commit "$T/fr" forged
out=$(run "$T/fr")
contains "forged record: MODIFIED" "MODIFIED  .claude/hooks/stop-checks.sh  (not identical to any released template; treated as edited)" "$out"
# base copy drift alone: the file is a released one, so the drift does not matter
seed "$T/bm" nestjs
age "$T/bm" .claude/hooks/stop-checks.sh
printf '# base drift\n' >>"$T/bm/.claude/.harness-base/.claude/hooks/stop-checks.sh"
commit "$T/bm" basedrift
out=$(run "$T/bm")
contains "base drift alone: still REPLACE" "REPLACE   .claude/hooks/stop-checks.sh  (identical to the file released in 7.0.0)" "$out"
# whitespace-only and CRLF edits are edits
seed "$T/ws" nestjs
age "$T/ws" .claude/hooks/stop-checks.sh
age "$T/ws" lefthook.yml
sed -i.bak '1s/$/ /' "$T/ws/.claude/hooks/stop-checks.sh"; rm -f "$T/ws/.claude/hooks/stop-checks.sh.bak"
awk '{ printf "%s\r\n", $0 }' "$T/ws/lefthook.yml" >"$T/ws/lefthook.crlf" && mv "$T/ws/lefthook.crlf" "$T/ws/lefthook.yml"
commit "$T/ws" whitespace
out=$(run "$T/ws")
contains "whitespace-only edit: MODIFIED" "MODIFIED  .claude/hooks/stop-checks.sh  (not identical to any released template; treated as edited)" "$out"
contains "CRLF edit: MODIFIED" "MODIFIED  lefthook.yml  (not identical to any released template; treated as edited)" "$out"

# record entries that point outside the project are never written or removed
seed "$T/ev" nestjs
echo keep >"$T/evil"; echo keep >"$T/abs-file"
python3 - "$T/ev" "$T/abs-file" <<'PY'
import json, sys
import oneline
f = sys.argv[1] + "/.claude/harness.json"
j = json.load(open(f))
for p in ("../evil", sys.argv[2]):
    j["seeded_files"][p] = {"origin_hash": "0" * 64, "path": p}
oneline.dump(j, f)
PY
age "$T/ev" .claude/hooks/stop-checks.sh
commit "$T/ev" evilrecords
evh=$(treehash "$T/ev")
out=$(run "$T/ev" --apply); check "outside record paths: apply refused (exit 2)" 2 $?
contains "outside record path: manifest refused" "malformed" "$out"
contains "outside record path: nothing written" "Nothing was written." "$out"
check "outside record path: tree unchanged" "$evh" "$(treehash "$T/ev")"
check "outside record path: file kept" "keep" "$(cat "$T/evil")"
check "absolute record path: file kept" "keep" "$(cat "$T/abs-file")"

# a customised file whose record and base copy were rewritten to match it is not proven unmodified.
# customise <dir> <path>: a local edit, then the record and the base copy rewritten from it (what regen-harness.sh and the re-baseline do).
customise() {
  if [ "$2" = .claude/settings.json ]; then
    python3 - "$1/$2" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
j["x-project"] = "kept"
json.dump(j, open(sys.argv[1], "w"), indent=2)
PY
  else
    printf '# customised by the project\n' >>"$1/$2"
  fi
  rehash "$1" "$2"
  cp "$1/$2" "$1/.claude/.harness-base/$2"
}
seed "$T/bk" nestjs
for f in .claude/settings.json lefthook.yml .claude/ci-gates.sh; do customise "$T/bk" "$f"; done
commit "$T/bk" customised
out=$(run "$T/bk")
for f in .claude/settings.json lefthook.yml .claude/ci-gates.sh; do
  contains "customised $f with forged record and base: MODIFIED" "MODIFIED  $f  (not identical to any released template; treated as edited)" "$out"
  mkdir -p "$T/bk-before/$(dirname "$f")"; cp "$T/bk/$f" "$T/bk-before/$f"
done
out=$(run "$T/bk" --apply); check "customised files: apply exits 1" 1 $?
for f in .claude/settings.json lefthook.yml .claude/ci-gates.sh; do
  check "customised $f is byte-identical after apply" "$(sha "$T/bk-before/$f")" "$(sha "$T/bk/$f")"
done
check "customised settings.json: sidecar written" 1 "$(find "$T/bk/.claude" -name 'settings.json.protostar-new' | wc -l | tr -d ' ')"
check "customised lefthook.yml: sidecar equals the template" "$(resolved_sha "$ROOT/skills/scaffold/shared/template-ts/lefthook.yml")" "$(sha "$T/bk/lefthook.yml.protostar-new")"
check "customised ci-gates.sh: sidecar equals the template" "$(sha "$ROOT/skills/scaffold/shared/template/.claude/ci-gates.sh")" "$(sha "$T/bk/.claude/ci-gates.sh.protostar-new")"
# control: the same project with the files left as seeded and aged to a released version is replaced
seed "$T/bkc" nestjs
age "$T/bkc" lefthook.yml
age "$T/bkc" .claude/ci-gates.sh
commit "$T/bkc" aged
out=$(run "$T/bkc" --apply); check "control, released files: apply exits 0" 0 $?
check "control: lefthook.yml replaced" "$(resolved_sha "$ROOT/skills/scaffold/shared/template-ts/lefthook.yml")" "$(sha "$T/bkc/lefthook.yml")"
# fail closed: no list, nothing is proven
mv "$PRIST" "$PRIST.off"
out=$(run "$T/rec")
contains "no pristine list: fails closed to MODIFIED" "MODIFIED  scripts/test-budget.sh  (pristine-hashes.txt is missing; cannot prove it unmodified)" "$out"
absent "no pristine list: nothing is REPLACE" "REPLACE   scripts/test-budget.sh" "$out"
# the project-owned allow-list is settled before the released-hash list is read: with no list its entries still never read as an edit
rm -rf "$T/recal"; cp -R "$T/rec" "$T/recal"
printf 'some-pkg\n' >>"$T/recal/.claude/release-age-exclude.txt"
out=$(run "$T/recal")
contains "no pristine list: the allow-list is still SAME" "SAME      .claude/release-age-exclude.txt" "$out"
absent "no pristine list: the allow-list is not MODIFIED" "MODIFIED  .claude/release-age-exclude.txt" "$out"
mv "$PRIST.off" "$PRIST"
# a project seeded by an older version that is not on the list gets a sidecar, never a replace
seed "$T/old" nestjs
printf '# a version before the list\n' >>"$T/old/scripts/test-budget.sh"
commit "$T/old" oldversion
out=$(run "$T/old" --apply)
contains "older seed not on the list: MODIFIED" "MODIFIED  scripts/test-budget.sh  (not identical to any released template; treated as edited)" "$out"
check "older seed not on the list: file kept" 1 "$(grep -c '^# a version before the list$' "$T/old/scripts/test-budget.sh")"

# settings.json waits while new hooks land; the output says so and gives the next step.
seed "$T/wm" nestjs
age "$T/wm" .claude/hooks/stop-checks.sh
customise "$T/wm" .claude/settings.json
commit "$T/wm" waiting
out=$(run "$T/wm" --apply); check "waiting settings.json: exits 1" 1 $?
contains "waiting settings.json: block present" "WAITING FOR MERGE: .claude/settings.json was kept as it is." "$out"
contains "waiting settings.json: names the written hook" ".claude/hooks/stop-checks.sh" "$(printf '%s\n' "$out" | grep '^WAITING')"
contains "waiting settings.json: says the checks fail until the merge" "verify-harness.sh and the live check above fail" "$out"
contains "waiting settings.json: next step names the merge script" "harness-merge.sh" "$out"
contains "waiting settings.json: next step names the project dir" "/wm\" .claude/settings.json (never mv or cp" "$out"
contains "waiting settings.json: never mv or cp" "never mv or cp the new-version file over it" "$out"
contains "waiting settings.json: the live check still ran" "live check:" "$out"
absent "control, clean apply: no waiting block" "WAITING FOR MERGE" "$(run "$T/c")"

# the recorded version is bumped only when nothing waits for a merge.
PV=$(sed -n 's/^[[:space:]]*"version"[[:space:]]*:[[:space:]]*"\([0-9][0-9.]*\)".*/\1/p' "$PLUG/.claude-plugin/plugin.json" | head -n 1)
setver_stale() { python3 - "$1/.claude/harness.json" <<'PY'
import json, sys
import oneline
j = json.load(open(sys.argv[1]))
j["protostar_version"] = "0.0.1"
oneline.dump(j, sys.argv[1])
PY
}
recver() { python3 -c "import json,sys;print(json.load(open(sys.argv[1]))['protostar_version'])" "$1/.claude/harness.json"; }
seed "$T/vc" nestjs
age "$T/vc" .claude/hooks/stop-checks.sh
setver_stale "$T/vc"
commit "$T/vc" ver
run "$T/vc" --apply >/dev/null
check "control, nothing waits: version bumped to the plugin version" "$PV" "$(recver "$T/vc")"
seed "$T/vm" nestjs
age "$T/vm" .claude/hooks/stop-checks.sh
printf 'edit\n' >>"$T/vm/.claude/hooks/protect-files.sh"
setver_stale "$T/vm"
commit "$T/vm" ver
out=$(run "$T/vm" --apply)
check "a file waits: version stays as it was" "0.0.1" "$(recver "$T/vm")"
contains "a file waits: the run says the version is not bumped" "version not bumped: 1 file(s) wait for merge" "$out"
contains "a file waits: AGENTS.md marker is named as the project's" "The refresh edits only the AGENTS.md line-1 schema marker, and only on a complete run: the rest of AGENTS.md is yours" "$out"
absent "control: no 'not bumped' line when nothing waits" "version not bumped" "$(run "$T/c")"

# plan notes where a seeded file lands next to the project's own CI or hook manager.
seed "$T/n1" nestjs
rm "$T/n1/.github/dependabot.yml" "$T/n1/lefthook.yml"
mkdir -p "$T/n1/.githooks"
printf 'name: own\n' >"$T/n1/.github/workflows/own.yml"
commit "$T/n1" own
out=$(run "$T/n1")
contains "own CI: a CI file added next to it is noted" "note: .github/dependabot.yml will be added next to the project's own CI (.github/workflows/own.yml); review it before you commit." "$out"
contains "other hook manager: lefthook.yml is noted" "note: lefthook.yml will be added but the project already uses another git-hook manager (.githooks)" "$out"
seed "$T/n2" nestjs
rm "$T/n2/.github/dependabot.yml" "$T/n2/lefthook.yml"
commit "$T/n2" plain
out=$(run "$T/n2")
absent "control, no own CI: no CI note" "next to the project's own CI" "$out"
absent "control, no other hook manager: no hook note" "another git-hook manager" "$out"

fi # shard-end classify-apply
if shard_run "pristine-manifest"; then
# Pristine list: destination paths. The generator maps a manifest path to the project path like tc-copy.sh does.
GENS="$ROOT/skills/migrate/general/gen-pristine-hashes.sh"
G="$T/gen"
mkdir -p "$G/skills/migrate/general" "$G/skills/scaffold/shared/template-ci/github-ts/.github/workflows" "$G/skills/scaffold/shared/template-ci/azure/azure-pipelines" "$G/skills/scaffold/shared/template-ci/azure-ts" "$G/skills/scaffold/shared/template-late/docs" "$G/skills/scaffold/shared/template/.claude"
cp "$GENS" "$G/skills/migrate/general/gen-pristine-hashes.sh"
cp "$ROOT/skills/scaffold/shared/strip-stack-blocks.sh" "$G/skills/scaffold/shared/strip-stack-blocks.sh"
SH_G="$G/skills/scaffold/shared"
printf 'old ci\n' >"$SH_G/template-ci/github-ts/.github/workflows/ci.yml"
printf 'old gates\n' >"$SH_G/template-ci/azure/azure-pipelines/gates.yml"
printf 'old pipeline\n' >"$SH_G/template-ci/azure-ts/azure-pipelines.yml"
printf 'old doc __TC_NAME__\n' >"$SH_G/template-late/docs/title.md"
printf 'old gate script\n' >"$SH_G/template/.claude/gate.sh"
printf '%s\n' \
  'template-ci/github-ts/.github/workflows/ci.yml 644 - -' \
  'template-ci/azure/azure-pipelines/gates.yml 644 - -' \
  'template-ci/azure-ts/azure-pipelines.yml 644 - -' \
  'template-late/docs/title.md 644 __TC_NAME__ -' \
  'template/.claude/gate.sh 755 - -' >"$SH_G/template.manifest"
(cd "$G" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -qm one && git tag v7.0.0)
out=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); check "generator: runs on a tagged fixture" 0 $?
GL="$G/skills/migrate/general/pristine-hashes.txt"
for want in .github/workflows/ci.yml azure-pipelines/gates.yml azure-pipelines.yml .claude/gate.sh; do
  check "generator: lists the project path $want" 1 "$(cut -f3 "$GL" | grep -cx -- "$want")"
done
check "generator: no path keeps its tree name" 0 "$(cut -f3 "$GL" | grep -cE '^(template|github-|azure-ts/|azure/)')"
check "generator: placeholder file has no plain row" 0 "$(awk -F '\t' '$3 ~ /title[.]md/ && $4 != "masked"' "$GL" | wc -l | tr -d ' ')"
check "generator: placeholder file has a masked row" 1 "$(awk -F '\t' '$3 ~ /title[.]md/ && $4 == "masked"' "$GL" | wc -l | tr -d ' ')"
out=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" --check 2>&1); check "generator: --check passes on a fresh list" 0 $?
sed 's|\t\.github/workflows/ci.yml$|\tgithub-ts/.github/workflows/ci.yml|' "$GL" >"$GL.bad" && mv "$GL.bad" "$GL"
out=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" --check 2>&1); check "generator: --check fails on a list with a tree-prefixed path" 1 $?
bash "$G/skills/migrate/general/gen-pristine-hashes.sh" >/dev/null 2>&1
printf 'deadbeef\t7.0.0\tdocs/in-no-manifest.md\n' >>"$GL"
out=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" --check 2>&1); check "generator: --check fails on a path no tagged manifest can produce" 1 $?
contains "generator: the failure names the path" "docs/in-no-manifest.md" "$out"
bash "$G/skills/migrate/general/gen-pristine-hashes.sh" >/dev/null 2>&1
# A missing superseded-seeded.txt means no retired rows (the fixture has none: the runs above); a malformed one fails closed, and a retired row for a listed hash and path is dropped.
SG="$G/skills/migrate/general/superseded-seeded.txt"
printf 'not a row\n' >"$SG"
out=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); check "generator: a malformed superseded-seeded.txt fails closed" 2 $?
gate_hash=$(awk -F'\t' '$3 == ".claude/gate.sh" { print $1; exit }' "$GL")
printf '%s\t.claude/gate.sh\t-\t7.0.0\n' "$gate_hash" >"$SG"
out=$(bash "$G/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); check "generator: a retired row drops its pristine row" 0 $?
check "generator: the retired path is no longer listed" 0 "$(cut -f3 "$GL" | grep -cx -- .claude/gate.sh)"
rm -f "$SG"
bash "$G/skills/migrate/general/gen-pristine-hashes.sh" >/dev/null 2>&1
# the real list: every CI path it holds is a path tc-copy.sh writes, or an old name that superseded-seeded.txt replaces
mkdir -p "$T/cpaths/g" "$T/cpaths/a"
TC_STACK=nestjs TC_PART=base bash "$COPY" "$T/cpaths/g" >/dev/null 2>&1; TC_STACK=nestjs TC_PART=ci TC_CI=github bash "$COPY" "$T/cpaths/g" >/dev/null 2>&1
TC_STACK=nestjs TC_PART=base bash "$COPY" "$T/cpaths/a" >/dev/null 2>&1; TC_STACK=nestjs TC_PART=ci TC_CI=azure bash "$COPY" "$T/cpaths/a" >/dev/null 2>&1
TC_STACK=fastapi TC_PART=base bash "$COPY" "$T/cpaths/f" >/dev/null 2>&1 || { mkdir -p "$T/cpaths/f"; TC_STACK=fastapi TC_PART=base bash "$COPY" "$T/cpaths/f" >/dev/null 2>&1; }
TC_STACK=fastapi TC_PART=ci TC_CI=github bash "$COPY" "$T/cpaths/f" >/dev/null 2>&1
TC_STACK=fastapi TC_PART=ci TC_CI=azure bash "$COPY" "$T/cpaths/f" >/dev/null 2>&1
REALL="$ROOT/skills/migrate/general/pristine-hashes.txt"
miss=$(cut -f3 "$REALL" | grep -E '^(\.github/|azure-pipelines)' | sort -u | while IFS= read -r p; do
  [ -f "$T/cpaths/g/$p" ] || [ -f "$T/cpaths/a/$p" ] || [ -f "$T/cpaths/f/$p" ] || cut -f2 "$ROOT/skills/migrate/general/superseded-seeded.txt" | grep -qxF -- "$p" || echo "$p"; done)
check "real list: every CI path is one tc-copy.sh writes" "" "$miss"
check "real list: has the CI workflow path" 1 "$(cut -f3 "$REALL" | sort -u | grep -cx '.github/workflows/ci.yml')"
# a pristine CI file gets REPLACE, an edited one MODIFIED, using the generated list
cp "$GL" "$PRIST"
seed "$T/ci1" nestjs
printf 'old ci\n' >"$T/ci1/.github/workflows/ci.yml"
commit "$T/ci1" oldci
out=$(run "$T/ci1")
contains "pristine old ci.yml: REPLACE" "REPLACE" "$(printf '%s\n' "$out" | grep -F '.github/workflows/ci.yml')"
printf 'old ci\n# local edit\n' >"$T/ci1/.github/workflows/ci.yml"
commit "$T/ci1" editedci
out=$(run "$T/ci1")
contains "edited ci.yml: MODIFIED" "MODIFIED  .github/workflows/ci.yml" "$out"

# a pretty-printed manifest is any valid JSON layout; refresh reads it, rewrites it one entry per line, and regen-harness reads the result.
seed "$T/m2-ml" nestjs
age "$T/m2-ml" scripts/test-budget.sh
python3 - "$T/m2-ml/.claude/harness.json" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
json.dump(j, open(sys.argv[1], "w"), indent=2)
PY
commit "$T/m2-ml" multiline
out=$(run "$T/m2-ml" --apply); rc=$?
check "multi-line manifest: apply exits 0" 0 $rc
absent "multi-line manifest: no PARTIAL: not written" "not written" "$out"
check "multi-line manifest: the stale file is replaced" 0 "$(grep -c 'older template line' "$T/m2-ml/scripts/test-budget.sh")"
check "multi-line manifest: rewritten one entry per line" "$(grep -c '"path":' "$T/m2-ml/.claude/harness.json")" "$(grep -c '^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "[^"]*" },\{0,1\}$' "$T/m2-ml/.claude/harness.json")"
(cd "$T/m2-ml" && bash .claude/regen-harness.sh >/dev/null 2>&1); check "multi-line manifest: regen-harness reads the result" 0 $?
# a pretty-printed manifest with nothing else to do is still normalised, so regen works
seed "$T/m2-ml2" nestjs
python3 - "$T/m2-ml2/.claude/harness.json" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
json.dump(j, open(sys.argv[1], "w"), indent=4)
PY
commit "$T/m2-ml2" multiline-only
out=$(run "$T/m2-ml2" --apply); rc=$?
check "multi-line manifest, nothing stale: apply exits 0" 0 $rc
check "multi-line manifest, nothing stale: one entry per line" "$(grep -c '"path":' "$T/m2-ml2/.claude/harness.json")" "$(grep -c '^ *"[^"]*": { "origin_hash": "[0-9a-f]*", "path": "[^"]*" },\{0,1\}$' "$T/m2-ml2/.claude/harness.json")"
# a CRLF pretty-printed manifest
seed "$T/m2-ml3" nestjs
sed -i.bak 's/$/\r/' "$T/m2-ml3/.claude/harness.json"; rm -f "$T/m2-ml3/.claude/harness.json.bak"
commit "$T/m2-ml3" crlf
out=$(run "$T/m2-ml3" --apply); rc=$?
check "CRLF manifest: apply exits 0" 0 $rc
check "CRLF manifest: no carriage return left" 0 "$(grep -c "$(printf '\r')" "$T/m2-ml3/.claude/harness.json")"
# end to end: --apply --baseline on a pretty-printed 6.0.3-style manifest, path first; the "before" baseline reads it before anything rewrites it
seed "$T/m2-bl" nestjs
age "$T/m2-bl" scripts/test-budget.sh
python3 - "$T/m2-bl/.claude/harness.json" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
j["protostar_version"] = "6.0.3"
j["seeded_files"] = {k: {"path": v["path"], "origin_hash": v["origin_hash"]} for k, v in j["seeded_files"].items()}
json.dump(j, open(sys.argv[1], "w"), indent=2)
PY
commit "$T/m2-bl" pretty-603
mkdir -p "$T/m2-bl-out"
out=$(run "$T/m2-bl" --apply --baseline "$T/m2-bl-out"); rc=$?
check "pretty manifest with --baseline: apply exits 0" 0 $rc
absent "pretty manifest with --baseline: the seeded reader does not abort" "seeded-files:" "$out"
contains "pretty manifest with --baseline: the before baseline ran" "baseline before the refresh" "$out"
check "pretty manifest with --baseline: the before report is written" 1 "$([ -s "$T/m2-bl-out/before.md" ] && echo 1 || echo 0)"
check "pretty manifest with --baseline: the stale file is replaced" 0 "$(grep -c 'older template line' "$T/m2-bl/scripts/test-budget.sh")"
# a truly malformed manifest is refused with a reason and nothing is written
for bad in truncated badhash nopath; do
  seed "$T/m2-bad-$bad" nestjs
  age "$T/m2-bad-$bad" scripts/test-budget.sh
  case "$bad" in
    truncated) head -c 300 "$T/m2-bad-$bad/.claude/harness.json" >"$T/m2-bad-$bad/.claude/harness.json.n" && mv "$T/m2-bad-$bad/.claude/harness.json.n" "$T/m2-bad-$bad/.claude/harness.json" ;;
    badhash | nopath) python3 - "$T/m2-bad-$bad/.claude/harness.json" "$bad" <<'PY'
import re, sys
p, kind = sys.argv[1], sys.argv[2]
t = open(p).read()
if kind == "badhash":
    t = re.sub(r'"origin_hash": "[0-9a-f]*"', '"origin_hash": "nothex"', t, count=1)
else:
    t = re.sub(r'"path": "[^"]*"', '"path": "../escape"', t, count=1)
open(p, "w").write(t)
PY
      ;;
  esac
  commit "$T/m2-bad-$bad" "bad $bad"
  before=$(treehash "$T/m2-bad-$bad")
  out=$(run "$T/m2-bad-$bad" --apply); rc=$?
  check "malformed manifest ($bad): apply exits 2" 2 $rc
  contains "malformed manifest ($bad): the reason" "malformed" "$out"
  contains "malformed manifest ($bad): nothing written" "Nothing was written." "$out"
  check "malformed manifest ($bad): the tree is unchanged" "$before" "$(treehash "$T/m2-bad-$bad")"
done

# --apply writes .claude/seeded-paths.txt and the formatter-ignore lines a fresh scaffold has.
seed "$T/m2-sp" nestjs
check "fresh scaffold has seeded-paths.txt" 1 "$([ -f "$T/m2-sp/.claude/seeded-paths.txt" ] && echo 1 || echo 0)"
check "fresh scaffold ignores .claude for the formatter" 1 "$(grep -cx '\.claude' "$T/m2-sp/.prettierignore")"
age "$T/m2-sp" scripts/test-budget.sh
rm -f "$T/m2-sp/.claude/seeded-paths.txt"
grep -vx '\.claude' "$T/m2-sp/.prettierignore" >"$T/m2-sp/.pi.n"; mv "$T/m2-sp/.pi.n" "$T/m2-sp/.prettierignore"
commit "$T/m2-sp" no-seeded-paths
out=$(run "$T/m2-sp" --apply); rc=$?
check "refresh without seeded-paths.txt: apply exits 0" 0 $rc
check "refresh writes seeded-paths.txt" 1 "$([ -f "$T/m2-sp/.claude/seeded-paths.txt" ] && echo 1 || echo 0)"
check "seeded-paths.txt lists a shipped script" 1 "$(grep -cx 'scripts/test-budget.sh' "$T/m2-sp/.claude/seeded-paths.txt")"
check "seeded-paths.txt lists no project-owned path" 0 "$(grep -c 'package.json\|^src/\|AGENTS.md' "$T/m2-sp/.claude/seeded-paths.txt")"
check "refresh restores the .claude formatter-ignore line" 1 "$(grep -cx '\.claude' "$T/m2-sp/.prettierignore")"
contains "refresh reports the seeded-paths.txt it wrote" "seeded-paths.txt" "$out"
check "a new seeded-paths.txt asks for no label" 0 "$(printf '%s\n' "$out" | grep -c 'allow-gate-change label to that commit')"
# clean control: a project that has both leaves its seeded-paths.txt and .prettierignore alone
seed "$T/m2-sp2" nestjs
age "$T/m2-sp2" scripts/test-budget.sh
commit "$T/m2-sp2" aged
spb=$(sha "$T/m2-sp2/.claude/seeded-paths.txt"); pib=$(sha "$T/m2-sp2/.prettierignore")
out=$(run "$T/m2-sp2" --apply); rc=$?
check "control: project with seeded-paths.txt, apply exits 0" 0 $rc
check "control: seeded-paths.txt keeps its content" "$spb" "$(sha "$T/m2-sp2/.claude/seeded-paths.txt")"
check "control: .prettierignore is untouched" "$pib" "$(sha "$T/m2-sp2/.prettierignore")"
# a stack without a formatter gets seeded-paths.txt and no .prettierignore
seed "$T/m2-spf" fastapi
age "$T/m2-spf" scripts/test-budget.sh
rm -f "$T/m2-spf/.claude/seeded-paths.txt"
commit "$T/m2-spf" fastapi-no-seeded-paths
out=$(run "$T/m2-spf" --apply); rc=$?
contains "fastapi: the stale script is written" "wrote    scripts/test-budget.sh" "$out"
check "fastapi: seeded-paths.txt written" 1 "$([ -f "$T/m2-spf/.claude/seeded-paths.txt" ] && echo 1 || echo 0)"
check "fastapi: no .prettierignore invented" 0 "$([ -e "$T/m2-spf/.prettierignore" ] && echo 1 || echo 0)"
# a symlinked seeded-paths.txt is refused, nothing written
seed "$T/m2-spl" nestjs
age "$T/m2-spl" scripts/test-budget.sh
rm -f "$T/m2-spl/.claude/seeded-paths.txt"; ln -s "$T/elsewhere.txt" "$T/m2-spl/.claude/seeded-paths.txt"
commit "$T/m2-spl" symlink
out=$(run "$T/m2-spl" --apply); rc=$?
check "symlinked seeded-paths.txt: apply exits 2" 2 $rc
check "symlinked seeded-paths.txt: target not created" 0 "$([ -e "$T/elsewhere.txt" ] && echo 1 || echo 0)"

# the version is stamped only when the refresh brought every file to it; a partial state is recorded and reported as partial.
seed "$T/m2-pt" nestjs
age "$T/m2-pt" scripts/test-budget.sh
age "$T/m2-pt" docs/harness.md
printf '# local edit\n' >>"$T/m2-pt/docs/harness.md"
sed -i.bak 's/"protostar_version": "[^"]*"/"protostar_version": "7.0.0"/' "$T/m2-pt/.claude/harness.json"; rm -f "$T/m2-pt/.claude/harness.json.bak"
commit "$T/m2-pt" partial
out=$(run "$T/m2-pt" --apply); rc=$?
check "partial: apply exits 1 (a file waits for a merge)" 1 $rc
contains "partial: report says PARTIAL" "state: partial" "$out"
contains "partial: report names the open file" "docs/harness.md" "$(printf '%s\n' "$out" | grep -F 'state: partial' -A5)"
check "partial: version not stamped" "7.0.0" "$(verof "$T/m2-pt")"
check "partial: marker recorded" 1 "$(grep -c '"refresh": "partial"' "$T/m2-pt/.claude/harness.json")"
check "partial: the replaceable file was still updated" 0 "$(grep -c 'older template line' "$T/m2-pt/scripts/test-budget.sh")"
out=$(run "$T/m2-pt"); contains "partial: a dry run still says PARTIAL" "state: partial" "$out"
out=$(cd "$T/m2-pt" && bash .claude/verify-harness.sh 2>&1)
contains "partial: verify-harness warns" "only partly updated" "$out"
# once the project merges the open file the next run stamps the current version and clears the marker
# the user takes the new version: the sidecar replaces the file
mv "$T/m2-pt/docs/harness.md.protostar-new" "$T/m2-pt/docs/harness.md"
commit "$T/m2-pt" merged
out=$(run "$T/m2-pt" --apply); rc=$?
check "partial then merged: apply exits 0" 0 $rc
check "partial then merged: version stamped" "$CURVER" "$(verof "$T/m2-pt")"
check "partial then merged: marker cleared" 0 "$(grep -c '"refresh"' "$T/m2-pt/.claude/harness.json")"
# control: a fully clean refresh from an older version stamps the current one, no marker
seed "$T/m2-cl" nestjs
age "$T/m2-cl" scripts/test-budget.sh
sed -i.bak 's/"protostar_version": "[^"]*"/"protostar_version": "7.0.0"/' "$T/m2-cl/.claude/harness.json"; rm -f "$T/m2-cl/.claude/harness.json.bak"
commit "$T/m2-cl" clean
out=$(run "$T/m2-cl" --apply); rc=$?
check "control: clean refresh exits 0" 0 $rc
check "control: clean refresh stamps the current version" "$CURVER" "$(verof "$T/m2-cl")"
check "control: clean refresh records no marker" 0 "$(grep -c '"refresh"' "$T/m2-cl/.claude/harness.json")"
absent "control: clean refresh says nothing PARTIAL" "PARTIAL" "$out"
# a stamp that is current while the dry run still lists files is reported as a wrong stamp
seed "$T/m2-ws" nestjs
age "$T/m2-ws" scripts/test-budget.sh
commit "$T/m2-ws" wrongstamp
out=$(run "$T/m2-ws"); contains "current stamp, files waiting: reported as PARTIAL" "state: partial" "$out"
# TC_PART=manifest recovery keeps the old version and marks the record partial; the same version leaves no mark
seed "$T/m2-rc" nestjs
mv "$T/m2-rc/.claude/harness.json" "$T/m2-rc/.claude/harness.json.bak"
sed -i.x 's/"protostar_version": "[^"]*"/"protostar_version": "7.0.0"/' "$T/m2-rc/.claude/harness.json.bak"; rm -f "$T/m2-rc/.claude/harness.json.bak.x" "$T/m2-rc/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-rc" >/dev/null 2>&1; rc=$?
check "recovery from an older .bak: exits 0" 0 $rc
check "recovery keeps the old version" "7.0.0" "$(verof "$T/m2-rc")"
check "recovery marks the record partial" 1 "$(grep -c '"refresh": "partial"' "$T/m2-rc/.claude/harness.json")"
seed "$T/m2-rc2" nestjs
mv "$T/m2-rc2/.claude/harness.json" "$T/m2-rc2/.claude/harness.json.bak"; rm -f "$T/m2-rc2/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-rc2" >/dev/null 2>&1; rc=$?
check "control: recovery from a same-version .bak exits 0" 0 $rc
check "control: same-version recovery stamps the current version" "$CURVER" "$(verof "$T/m2-rc2")"
check "control: same-version recovery has no marker" 0 "$(grep -c '"refresh"' "$T/m2-rc2/.claude/harness.json")"
# the recovered, pretty-printed or partial manifest is accepted by refresh
out=$(run "$T/m2-rc"); contains "recovered partial manifest is read by refresh" "summary:" "$out"

# tc-only templates: a released file with tc-only blocks is listed once per distinct stripped form (one per stack), never raw.
TS_TAB=$(printf '\t')
TS_G="$T/gen-tc"
mkdir -p "$TS_G/skills/migrate/general" "$TS_G/skills/scaffold/shared/template/.claude"
cp "$GENS" "$TS_G/skills/migrate/general/gen-pristine-hashes.sh"
cp "$ROOT/skills/scaffold/shared/strip-stack-blocks.sh" "$TS_G/skills/scaffold/shared/strip-stack-blocks.sh"
cp "$ROOT/skills/scaffold/shared/template/.claude/gates.txt" "$TS_G/skills/scaffold/shared/template/.claude/gates.txt"
printf '#!/usr/bin/env bash\necho plain\n' >"$TS_G/skills/scaffold/shared/template/.claude/plain.sh"
printf '%s\n' 'template/.claude/gates.txt 644 - -' 'template/.claude/plain.sh 755 - -' >"$TS_G/skills/scaffold/shared/template.manifest"
# the released version: the current gates.txt plus one line outside every tc-only block, so the current template differs from it
printf '# released wording\n' >>"$TS_G/skills/scaffold/shared/template/.claude/gates.txt"
(cd "$TS_G" && git init -q -b main && git add -A && git -c user.email=t@t -c user.name=t commit -qm released && git tag v8.0.0)
out=$(bash "$TS_G/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); check "tc-only generator: runs on a tagged fixture" 0 $?
TS_GL="$TS_G/skills/migrate/general/pristine-hashes.txt"
TS_REL="$TS_G/skills/scaffold/shared/template/.claude/gates.txt"
TS_STACKS="nestjs nextjs vite-react fastapi"
for ts_st in $TS_STACKS; do bash "$ROOT/skills/scaffold/shared/strip-stack-blocks.sh" "$ts_st" "$TS_REL" >"$T/ts-rel-$ts_st.txt"; done
# probe 3: a file without tc-only blocks keeps exactly one row
check "plain file without tc-only blocks: exactly one row" 1 "$(cut -f3 "$TS_GL" | grep -cx '.claude/plain.sh')"
# probe 1 (list): every stripped form of the released file is listed for its path, the raw bytes are not
for ts_st in $TS_STACKS; do
  ts_h=$(sha "$T/ts-rel-$ts_st.txt")
  check "tc-only list: the $ts_st stripped form of gates.txt is listed" 1 "$(awk -F "$TS_TAB" -v h="$ts_h" '$1 == h && $3 == ".claude/gates.txt"' "$TS_GL" | wc -l | tr -d ' ')"
done
ts_raw=$(sha "$TS_REL")
check "tc-only list: the raw gates.txt bytes are not listed" 0 "$(awk -F "$TS_TAB" -v h="$ts_raw" '$1 == h' "$TS_GL" | wc -l | tr -d ' ')"
ts_nd=$({ for ts_st in $TS_STACKS; do sha "$T/ts-rel-$ts_st.txt"; done; } | sort -u | wc -l | tr -d ' ')
check "tc-only list: one row per distinct stripped form" "$ts_nd" "$(awk -F "$TS_TAB" '$3 == ".claude/gates.txt"' "$TS_GL" | wc -l | tr -d ' ')"
# failure path: a released template whose tc-only block does not resolve stops the generator with exit 2 and writes no list
TS_F="$T/gen-tc-fail"
cp -R "$TS_G" "$TS_F"
rm -f "$TS_F/skills/migrate/general/pristine-hashes.txt"
printf '# tc-only: nestjs\n' >>"$TS_F/skills/scaffold/shared/template/.claude/gates.txt"
(cd "$TS_F" && git add -A && git -c user.email=t@t -c user.name=t commit -qm unclosed && git tag v8.0.1)
out=$(bash "$TS_F/skills/migrate/general/gen-pristine-hashes.sh" 2>&1); ts_rc=$?
check "tc-only generator: an unresolvable released block exits 2" 2 "$ts_rc"
contains "tc-only generator: the failure names the tag, file and stack" "v8.0.1:skills/scaffold/shared/template/.claude/gates.txt: tc-only blocks do not resolve for nestjs" "$out"
contains "tc-only generator: the failure says no list was written" "a released template does not resolve; no list written" "$out"
check "tc-only generator: no list file is left behind" 0 "$([ -e "$TS_F/skills/migrate/general/pristine-hashes.txt" ] && echo 1 || echo 0)"
# the refresh plugin: the current templates, with the generated list as its pristine list
TS_P=$T/plug-tc
mkdir -p "$TS_P/skills/migrate" "$TS_P/skills/scaffold"
cp -R "$ROOT/skills/migrate/general" "$TS_P/skills/migrate/general"
cp -R "$ROOT/skills/scaffold/shared" "$TS_P/skills/scaffold/shared"
cp -R "$ROOT/.claude-plugin" "$TS_P/.claude-plugin"
for ts_st in nestjs nextjs vite-react; do mkdir -p "$TS_P/skills/scaffold/$ts_st/template"; cp "$ROOT/skills/scaffold/$ts_st/template/.prettierignore" "$TS_P/skills/scaffold/$ts_st/template/.prettierignore"; cp "$ROOT/skills/scaffold/$ts_st/template/package.json" "$ROOT/skills/scaffold/$ts_st/template/pnpm-workspace.yaml" "$TS_P/skills/scaffold/$ts_st/template/"; done
mkdir -p "$TS_P/skills/scaffold/nextjs/template/scripts"; cp "$ROOT/skills/scaffold/nextjs/template/scripts/check-route-logging.mjs" "$TS_P/skills/scaffold/nextjs/template/scripts/"
cp "$TS_GL" "$TS_P/skills/migrate/general/pristine-hashes.txt"
TS_S=$TS_P/skills/migrate/general/harness-refresh.sh
# probes 1 and 2, per stack: a fresh project holding the released stripped form is REPLACE; an edited copy of it is MODIFIED
for ts_st in $TS_STACKS; do
  ts_d=$T/ts-$ts_st
  seed "$ts_d" "$ts_st"
  cp "$T/ts-rel-$ts_st.txt" "$ts_d/.claude/gates.txt"
  ts_out=$(PATH="$RUNPATH" bash "$TS_S" "$ts_d" 2>&1)
  contains "fresh $ts_st scaffold: stripped gates.txt is pristine (REPLACE)" "REPLACE   .claude/gates.txt  (identical to the file released in 8.0.0)" "$ts_out"
  printf '# local edit\n' >>"$ts_d/.claude/gates.txt"
  ts_out=$(PATH="$RUNPATH" bash "$TS_S" "$ts_d" 2>&1)
  contains "edited $ts_st copy of the stripped gates.txt: MODIFIED" "MODIFIED  .claude/gates.txt  (not identical to any released template; treated as edited)" "$ts_out"
  absent "edited $ts_st copy: not REPLACE" "REPLACE   .claude/gates.txt" "$ts_out"
done
# probe 4: a tc-only block that does not resolve is MODIFIED with the failure note, never REPLACE
TS_BAD=$T/plug-tc-bad
cp -R "$TS_P" "$TS_BAD"
printf '# tc-only: nestjs\n' >>"$TS_BAD/skills/scaffold/shared/template/.claude/gates.txt"
ts_d=$T/ts-nestjs
cp "$T/ts-rel-nestjs.txt" "$ts_d/.claude/gates.txt"
ts_out=$(PATH="$RUNPATH" bash "$TS_BAD/skills/migrate/general/harness-refresh.sh" "$ts_d" 2>&1)
contains "tc-only blocks do not resolve: MODIFIED with the failure note" "MODIFIED  .claude/gates.txt  (tc-only blocks do not resolve for nestjs)" "$ts_out"
absent "tc-only blocks do not resolve: not REPLACE" "REPLACE   .claude/gates.txt" "$ts_out"

fi # shard-end pristine-manifest
if shard_run "recovery"; then
# the record describes exactly what is on disk.
recof() { python3 -c "import json,sys;print(json.load(open(sys.argv[1]+'/.claude/harness.json'))['seeded_files'][sys.argv[2]]['origin_hash'])" "$1" "$2"; }
setver() { sed -i.bak 's/"protostar_version": "[^"]*"/"protostar_version": "'"$2"'"/' "$1/.claude/harness.json"; rm -f "$1/.claude/harness.json.bak"; }
# every file is at its templates but the record names an older version: reported behind, and --apply stamps the current one
echo "case: older recorded version, nothing open"
seed "$T/m2-sv" nestjs
setver "$T/m2-sv" 7.0.0
commit "$T/m2-sv" oldstamp
out=$(run "$T/m2-sv")
contains "older stamp, nothing open: dry run says behind" "state: behind" "$out"
contains "older stamp, nothing open: dry run names the recorded version" "records 7.0.0" "$out"
absent "older stamp, nothing open: dry run never says current" "state: current" "$out"
out=$(run "$T/m2-sv" --apply); rc=$?
check "older stamp, nothing open: apply exits 0" 0 $rc
check "older stamp, nothing open: apply stamps the current version" "$CURVER" "$(verof "$T/m2-sv")"
contains "older stamp, nothing open: apply then says current" "state: current" "$out"
# a stale partial marker on a project whose version is not partial: nothing open, the marker is cleared
echo "case: stale partial marker"
seed "$T/m2-sm" nestjs
python3 - "$T/m2-sm/.claude/harness.json" <<'PY2'
import sys
f = sys.argv[1]
t = open(f).read().replace('  "seeded_files": {', '  "refresh": "partial",\n  "seeded_files": {', 1)
open(f, "w").write(t)
PY2
commit "$T/m2-sm" stalemark
out=$(run "$T/m2-sm")
absent "stale marker: dry run never says current" "state: current" "$out"
out=$(run "$T/m2-sm" --apply); rc=$?
check "stale marker: apply exits 0" 0 $rc
check "stale marker: marker cleared" 0 "$(grep -c '"refresh"' "$T/m2-sm/.claude/harness.json")"
contains "stale marker: apply says current" "state: current" "$out"
# recovery never records a changed file as matching its template
echo "case: recovery with a weakened file"
HK=.claude/hooks/stop-checks.sh
seed "$T/m2-rw" nestjs
oldh=$(recof "$T/m2-rw" "$HK")
printf '# weakened\n' >>"$T/m2-rw/$HK"
mv "$T/m2-rw/.claude/harness.json" "$T/m2-rw/.claude/harness.json.bak"; rm -f "$T/m2-rw/.claude/seeded-paths.txt"
out=$(TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-rw" 2>&1); rc=$?
check "weakened file, same-version .bak: recovery exits 0" 0 $rc
check "weakened file: record keeps the old hash" "$oldh" "$(recof "$T/m2-rw" "$HK")"
check "weakened file: record does not match the disk" 0 "$([ "$(recof "$T/m2-rw" "$HK")" = "$(sha "$T/m2-rw/$HK")" ] && echo 1 || echo 0)"
check "weakened file: manifest marked partial" 1 "$(grep -c '"refresh": "partial"' "$T/m2-rw/.claude/harness.json")"
contains "weakened file: recovery names the file" "$HK" "$out"
out=$(run "$T/m2-rw")
contains "weakened file: refresh sees it as not current" "state: partial" "$out"
echo "case: recovery with a pretty-printed .bak"
seed "$T/m2-pb" nestjs
oldh=$(printf '# an older release of stop-checks.sh\n' | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)
printf '%s\t7.0.0\t%s\n' "$oldh" "$HK" >>"$PRIST"
printf '# weakened\n' >>"$T/m2-pb/$HK"
python3 - "$T/m2-pb/.claude/harness.json" "$HK" "$oldh" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
j["seeded_files"][sys.argv[2]]["origin_hash"] = sys.argv[3]
j["seeded_files"] = {k: {"path": v["path"], "note": "x", "origin_hash": v["origin_hash"]} for k, v in j["seeded_files"].items()}
json.dump(j, open(sys.argv[1] + ".bak", "w"), indent=2)
PY
rm -f "$T/m2-pb/.claude/harness.json" "$T/m2-pb/.claude/seeded-paths.txt"
SAVECOPY=$COPY; COPY="$PLUG/skills/scaffold/shared/tc-copy.sh"
out=$(TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-pb" 2>&1); rc=$?
COPY=$SAVECOPY
check "pretty .bak: recovery exits 0" 0 $rc
check "pretty .bak: record keeps the older release's hash" "$oldh" "$(recof "$T/m2-pb" "$HK")"
echo "case: recovery with a weakened file and no .bak"
seed "$T/m2-rn" nestjs
printf '# weakened\n' >>"$T/m2-rn/$HK"
rm -f "$T/m2-rn/.claude/harness.json" "$T/m2-rn/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-rn" >/dev/null 2>&1; rc=$?
check "weakened file, no .bak: recovery exits 0" 0 $rc
check "weakened file, no .bak: record does not match the disk" 0 "$([ "$(recof "$T/m2-rn" "$HK")" = "$(sha "$T/m2-rn/$HK")" ] && echo 1 || echo 0)"
check "weakened file, no .bak: manifest marked partial" 1 "$(grep -c '"refresh": "partial"' "$T/m2-rn/.claude/harness.json")"
check "weakened file, no .bak: version not claimed" "0.0.0" "$(verof "$T/m2-rn")"
# a missing seeded-paths.txt is rebuilt only from files proven at their templates
echo "case: rebuilt seeded-paths holds only proven files"
seed "$T/m2-rp" nestjs
printf '# local edit\n' >>"$T/m2-rp/scripts/test-budget.sh"
rm -f "$T/m2-rp/.claude/seeded-paths.txt"
commit "$T/m2-rp" nopaths
run "$T/m2-rp" --apply >/dev/null
check "rebuilt list: a modified file is left out" 0 "$(grep -c '^scripts/test-budget.sh$' "$T/m2-rp/.claude/seeded-paths.txt")"
check "rebuilt list: an unmodified shipped file is in" 1 "$(grep -c '^scripts/gate-ratchet.sh$' "$T/m2-rp/.claude/seeded-paths.txt")"
# failure injection: a write that fails leaves the version, records the partial state, exits 1, and a rerun finishes it
if [ "$(id -u)" -ne 0 ]; then
  echo "case: REPLACE write fails"
  seed "$T/m2-f1" nestjs
  age "$T/m2-f1" scripts/test-budget.sh
  setver "$T/m2-f1" 7.0.0
  commit "$T/m2-f1" f1
  chmod a-w "$T/m2-f1/scripts"
  out=$(run "$T/m2-f1" --apply); rc=$?
  check "REPLACE write fails: exits 1" 1 $rc
  contains "REPLACE write fails: reported" "PARTIAL: the tree is partly applied" "$out"
  check "REPLACE write fails: version unchanged" "7.0.0" "$(verof "$T/m2-f1")"
  check "REPLACE write fails: partial marker present" 1 "$(grep -c '"refresh": "partial"' "$T/m2-f1/.claude/harness.json")"
  chmod u+w "$T/m2-f1/scripts"
  out=$(run "$T/m2-f1" --apply --allow-dirty); rc=$?
  check "rerun after a failed run: exits 0" 0 $rc
  check "rerun after a failed run: version stamped" "$CURVER" "$(verof "$T/m2-f1")"
  check "rerun after a failed run: marker cleared" 0 "$(grep -c '"refresh"' "$T/m2-f1/.claude/harness.json")"
  echo "case: ADD write fails"
  seed "$T/m2-f2" nestjs
  rm -f "$T/m2-f2/scripts/test-budget.sh"
  setver "$T/m2-f2" 7.0.0
  commit "$T/m2-f2" f2
  chmod a-w "$T/m2-f2/scripts"
  out=$(run "$T/m2-f2" --apply); rc=$?
  check "ADD write fails: exits 1" 1 $rc
  check "ADD write fails: version unchanged" "7.0.0" "$(verof "$T/m2-f2")"
  check "ADD write fails: partial marker present" 1 "$(grep -c '"refresh": "partial"' "$T/m2-f2/.claude/harness.json")"
  chmod u+w "$T/m2-f2/scripts"
  echo "case: base copy write fails"
  seed "$T/m2-f3" nestjs
  age "$T/m2-f3" scripts/test-budget.sh
  setver "$T/m2-f3" 7.0.0
  commit "$T/m2-f3" f3
  chmod a-w "$T/m2-f3/.claude/.harness-base/scripts"
  out=$(run "$T/m2-f3" --apply); rc=$?
  check "base copy fails: exits 1" 1 $rc
  check "base copy fails: version unchanged" "7.0.0" "$(verof "$T/m2-f3")"
  check "base copy fails: partial marker present" 1 "$(grep -c '"refresh": "partial"' "$T/m2-f3/.claude/harness.json")"
  chmod u+w "$T/m2-f3/.claude/.harness-base/scripts"
fi
# a tampered .bak never lets a weakened hash stand as current; the legitimate .bak above (m2-rw) keeps its old hash
echo "case: recovery with a tampered .bak"
seed "$T/m2-tb" nestjs
oldh=$(recof "$T/m2-tb" "$HK")
printf '# weakened\n' >>"$T/m2-tb/$HK"
weakh=$(sha "$T/m2-tb/$HK")
python3 - "$T/m2-tb/.claude/harness.json" "$HK" "$weakh" <<'PY3'
import re, sys
f, p, h = sys.argv[1:4]
t = open(f).read()
t = re.sub(r'("%s": \{ "origin_hash": ")[0-9a-f]{64}' % re.escape(p), r'\g<1>' + h, t)
open(f, "w").write(t)
PY3
mv "$T/m2-tb/.claude/harness.json" "$T/m2-tb/.claude/harness.json.bak"; rm -f "$T/m2-tb/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-tb" >/dev/null 2>&1; rc=$?
check "tampered .bak: recovery exits 0" 0 $rc
check "tampered .bak: the weakened hash is not recorded" 0 "$([ "$(recof "$T/m2-tb" "$HK")" = "$weakh" ] && echo 1 || echo 0)"
check "tampered .bak: the template hash is recorded" "$oldh" "$(recof "$T/m2-tb" "$HK")"
check "tampered .bak: manifest marked partial" 1 "$(grep -c '"refresh": "partial"' "$T/m2-tb/.claude/harness.json")"
# a harness file whose template carries a placeholder is compared with the placeholder lines masked
echo "case: recovery with a placeholder template"
PH="$T/m2-ph"
mkdir -p "$PH/skills/scaffold" "$PH/.claude-plugin"
cp -R "$ROOT/skills/scaffold/shared" "$ROOT/skills/scaffold/nestjs" "$PH/skills/scaffold/"
cp "$ROOT/.claude-plugin/plugin.json" "$PH/.claude-plugin/"
printf '# __TC_MARK__ placeholder line\n' >>"$PH/skills/scaffold/shared/template/scripts/gate-ratchet.sh"
SAVECOPY=$COPY; COPY="$PH/skills/scaffold/shared/tc-copy.sh"
seed "$T/m2-pc" nestjs
sed -i.bak 's/__TC_MARK__ placeholder line/customised by the project/' "$T/m2-pc/scripts/gate-ratchet.sh"; rm -f "$T/m2-pc/scripts/gate-ratchet.sh.bak"
mv "$T/m2-pc/.claude/harness.json" "$T/m2-pc/.claude/harness.json.bak"; rm -f "$T/m2-pc/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-pc" >/dev/null 2>&1; rc=$?
check "control: a customised placeholder line recovers" 0 $rc
check "control: a customised placeholder line leaves no marker" 0 "$(grep -c '"refresh"' "$T/m2-pc/.claude/harness.json")"
seed "$T/m2-pw" nestjs
printf 'weakened\n' >>"$T/m2-pw/scripts/gate-ratchet.sh"
mv "$T/m2-pw/.claude/harness.json" "$T/m2-pw/.claude/harness.json.bak"; rm -f "$T/m2-pw/.claude/seeded-paths.txt"
TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m2-pw" >/dev/null 2>&1; rc=$?
check "placeholder file weakened: recovery exits 0" 0 $rc
check "placeholder file weakened: manifest marked partial" 1 "$(grep -c '"refresh": "partial"' "$T/m2-pw/.claude/harness.json")"
check "placeholder file weakened: record does not match the disk" 0 "$([ "$(recof "$T/m2-pw" scripts/gate-ratchet.sh)" = "$(sha "$T/m2-pw/scripts/gate-ratchet.sh")" ] && echo 1 || echo 0)"
COPY=$SAVECOPY
# AGENTS.md and CLAUDE.md are the project's own text: recovery records them as they are and says so
echo "case: recovery keeps the project's own AGENTS.md"
seed "$T/m3-ag" nestjs
printf '\nProject rule added by the team.\n' >>"$T/m3-ag/AGENTS.md"
mv "$T/m3-ag/.claude/harness.json" "$T/m3-ag/.claude/harness.json.bak"; rm -f "$T/m3-ag/.claude/seeded-paths.txt"
out=$(TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$T/m3-ag" 2>&1); rc=$?
check "project-owned AGENTS.md: recovery exits 0" 0 $rc
contains "project-owned AGENTS.md: the output says it is project-owned" "Project-owned" "$out"
check "project-owned AGENTS.md: the record equals the disk" "$(sha "$T/m3-ag/AGENTS.md")" "$(recof "$T/m3-ag" AGENTS.md)"
check "project-owned AGENTS.md: no partial marker" 0 "$(grep -c '"refresh": "partial"' "$T/m3-ag/.claude/harness.json")"
# a .bak hash from an older release is kept only when pristine-hashes.txt lists it for that path
echo "case: recovery with an older-release .bak hash"
P3="$T/m3-pl"
mkdir -p "$P3/skills/scaffold" "$P3/skills/migrate/general" "$P3/.claude-plugin"
cp -R "$ROOT/skills/scaffold/shared" "$ROOT/skills/scaffold/nestjs" "$P3/skills/scaffold/"
cp "$ROOT/.claude-plugin/plugin.json" "$P3/.claude-plugin/"
OLDREL=$(printf 'an older release of the file\n' | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)
UNKNOWN=$(printf 'a hash nobody shipped\n' | { shasum -a 256 2>/dev/null || sha256sum; } | cut -d' ' -f1)
printf '%s\t6.0.0\t%s\n' "$OLDREL" "$HK" >"$P3/skills/migrate/general/pristine-hashes.txt"
SAVECOPY=$COPY; COPY="$P3/skills/scaffold/shared/tc-copy.sh"
for kind in listed unlisted; do
  d="$T/m3-o-$kind"
  seed "$d" nestjs
  printf '# edited by the project\n' >>"$d/$HK"
  want=$UNKNOWN; [ "$kind" = listed ] && want=$OLDREL
  python3 - "$d/.claude/harness.json" "$HK" "$want" <<'PY3'
import re, sys
f, p, h = sys.argv[1:4]
t = open(f).read()
t = re.sub(r'("%s": \{ "origin_hash": ")[0-9a-f]{64}' % re.escape(p), r'\g<1>' + h, t)
open(f, "w").write(t)
PY3
  mv "$d/.claude/harness.json" "$d/.claude/harness.json.bak"; rm -f "$d/.claude/seeded-paths.txt"
  TC_STACK=nestjs TC_PART=manifest bash "$COPY" "$d" >/dev/null 2>&1; rc=$?
  check "older-release .bak ($kind): recovery exits 0" 0 $rc
  check "older-release .bak ($kind): manifest marked partial" 1 "$(grep -c '"refresh": "partial"' "$d/.claude/harness.json")"
  if [ "$kind" = listed ]; then
    check "older-release .bak (listed): the old hash is kept" "$OLDREL" "$(recof "$d" "$HK")"
  else
    check "older-release .bak (unlisted): the unknown hash is replaced" 0 "$([ "$(recof "$d" "$HK")" = "$UNKNOWN" ] && echo 1 || echo 0)"
  fi
done
COPY=$SAVECOPY
if [ "$(id -u)" -ne 0 ]; then
  echo "case: unwritable manifest"
  seed "$T/m2-um" nestjs
  age "$T/m2-um" scripts/test-budget.sh
  setver "$T/m2-um" 7.0.0
  commit "$T/m2-um" um
  chmod a-w "$T/m2-um/.claude"
  out=$(run "$T/m2-um" --apply); rc=$?
  chmod u+w "$T/m2-um/.claude"
  check "unwritable manifest: exits 1" 1 $rc
  contains "unwritable manifest: reported not written" ".claude/harness.json" "$(printf '%s\n' "$out" | grep -F 'PARTIAL:')"
  check "unwritable manifest: old version kept" "7.0.0" "$(verof "$T/m2-um")"
fi
# a file changed between the copy and the record is never recorded as matching its template
echo "case: file changed between copy and record"
seed "$T/m2-cb" nestjs
age "$T/m2-cb" scripts/test-budget.sh
setver "$T/m2-cb" 7.0.0
commit "$T/m2-cb" cb
mkdir -p "$T/shim"
REALMK=$(command -v mktemp)
cat >"$T/shim/mktemp" <<SHIM
#!/bin/sh
case "\$*" in *harness.json.map.*) echo '# changed after the copy' >>scripts/test-budget.sh ;; esac
exec $REALMK "\$@"
SHIM
chmod +x "$T/shim/mktemp"
out=$(PATH="$T/shim:$RUNPATH" bash "$SCRIPT" "$T/m2-cb" --apply 2>&1); rc=$?
check "changed between copy and record: exits 1" 1 $rc
check "changed between copy and record: old version kept" "7.0.0" "$(verof "$T/m2-cb")"
check "changed between copy and record: the changed hash is not recorded" 0 "$([ "$(recof "$T/m2-cb" scripts/test-budget.sh)" = "$(sha "$T/m2-cb/scripts/test-budget.sh")" ] && echo 1 || echo 0)"
contains "changed between copy and record: reported" "harness.json" "$out"
# control: the same run with a shim that changes nothing succeeds and stamps the version
echo "case: no change between copy and record (control)"
seed "$T/m2-cc" nestjs
age "$T/m2-cc" scripts/test-budget.sh
setver "$T/m2-cc" 7.0.0
commit "$T/m2-cc" cc
mkdir -p "$T/shim2"
cat >"$T/shim2/mktemp" <<SHIM
#!/bin/sh
exec $REALMK "\$@"
SHIM
chmod +x "$T/shim2/mktemp"
out=$(PATH="$T/shim2:$RUNPATH" bash "$SCRIPT" "$T/m2-cc" --apply 2>&1); rc=$?
check "control: no change between copy and record: exits 0" 0 $rc
check "control: no change between copy and record: version stamped" "$CURVER" "$(verof "$T/m2-cc")"
# a symlinked and a non-executable seeded file against the state logic: never stamped current
echo "case: symlinked seeded file"
seed "$T/m2-ln" nestjs
setver "$T/m2-ln" 7.0.0
rm -f "$T/m2-ln/scripts/test-budget.sh"; ln -s gate-ratchet.sh "$T/m2-ln/scripts/test-budget.sh"
commit "$T/m2-ln" ln
out=$(run "$T/m2-ln" --apply); rc=$?
check "symlinked seeded file: the version is not stamped current" 1 "$([ "$(verof "$T/m2-ln")" != "$CURVER" ] && echo 1 || echo 0)"
absent "symlinked seeded file: never reported current" "state: current" "$out"
check "symlinked seeded file: the link is kept" "gate-ratchet.sh" "$(readlink "$T/m2-ln/scripts/test-budget.sh")"
echo "case: non-executable seeded file"
seed "$T/m2-nx" nestjs
setver "$T/m2-nx" 7.0.0
chmod a-x "$T/m2-nx/scripts/test-budget.sh"
(cd "$T/m2-nx" && git update-index --chmod=-x scripts/test-budget.sh 2>/dev/null)
commit "$T/m2-nx" nx
out=$(run "$T/m2-nx" --apply); rc=$?
if [ "$(verof "$T/m2-nx")" = "$CURVER" ]; then
  check "non-executable seeded file: stamped only once the mode is right" 1 "$([ -x "$T/m2-nx/scripts/test-budget.sh" ] && echo 1 || echo 0)"
else
  contains "non-executable seeded file: reported not current" "state:" "$out"
fi

# regen-harness.sh on odd inputs: a CRLF manifest exits 2 with a rewrite hint, an empty one and a missing one exit 3 and nothing changes.
REGEN="$ROOT/skills/scaffold/shared/template/.claude/regen-harness.sh"
seed "$T/rg" nestjs
sed -i.bak 's/$/\r/' "$T/rg/.claude/harness.json"; rm -f "$T/rg/.claude/harness.json.bak"
out=$(cd "$T/rg" && bash "$REGEN" 2>&1); rc=$?
check "regen: a CRLF manifest exits 2" 2 $rc
contains "regen: a CRLF manifest names the fix" "CRLF line endings" "$out"
: >"$T/rg/.claude/harness.json"
out=$(cd "$T/rg" && bash "$REGEN" 2>&1); rc=$?
check "regen: an empty manifest exits 3" 3 $rc
rm -f "$T/rg/.claude/harness.json"
out=$(cd "$T/rg" && bash "$REGEN" 2>&1); rc=$?
check "regen: a missing manifest exits 3" 3 $rc
# append_missing keeps a bare-CR file whole: no line is lost or merged.
# tc-copy refuses a populated seeded tree (STOP: do not overwrite), so the copy runs into a tree holding only the CR file.
mkdir -p "$T/bcr"
printf 'node_modules\r.env\r' >"$T/bcr/.gitignore"
TC_STACK=nestjs TC_PART=base bash "$COPY" "$T/bcr" >/dev/null 2>&1; rc=$?
check "bare-CR .gitignore: the copy step succeeds" 0 $rc
contains "bare-CR .gitignore: the existing entries survive" "node_modules" "$(tr '\r' '\n' <"$T/bcr/.gitignore")"

# old hook manager: a recorded path that is gone is dropped from the records of a pretty-printed manifest, one still on disk keeps its row
echo "case: old hook manager rows in a pretty-printed manifest"
OH=".hus""ky"
seed "$T/oh" nestjs
mkdir -p "$T/oh/$OH"; printf 'x\n' >"$T/oh/$OH/commit-msg"
python3 - "$T/oh/.claude/harness.json" "$OH/pre-commit" "$OH/commit-msg" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
for p in sys.argv[2:]:
    j["seeded_files"][p] = {"origin_hash": "0" * 64, "path": p}
j["seeded_files"] = {k: {"path": v["path"], "origin_hash": v["origin_hash"]} for k, v in j["seeded_files"].items()}
json.dump(j, open(sys.argv[1], "w"), indent=2)
PY
commit "$T/oh" oldhm
out=$(run "$T/oh" --apply); rc=$?
check "old hook manager: apply exits 0" 0 $rc
check "old hook manager: the gone file's record is dropped" 0 "$(grep -c "\"$OH/pre-commit\"" "$T/oh/.claude/harness.json")"
check "old hook manager: the present file's record stays" 1 "$(grep -c "\"path\": \"$OH/commit-msg\"" "$T/oh/.claude/harness.json")"
contains "old hook manager: the note is printed" "still in the project and recorded as seeded" "$out"

# retired hooks: post-edit-typecheck.sh and subagent-stop.sh are no longer shipped and nothing replaces them (replacement "-" in superseded-seeded.txt).
# The two released bodies are not in the repository, so a stand-in body gets its own row in the plugin copy of the list; the rule is what is under test.
RTLIST="$PLUG/skills/migrate/general/superseded-seeded.txt"
for RT in post-edit-typecheck subagent-stop; do
RTP=.claude/hooks/$RT.sh
RTBODY="$T/retired-$RT.body"
printf '#!/usr/bin/env bash\n# stand-in for the retired %s hook\nexit 0\n' "$RT" >"$RTBODY"
printf '%s\t%s\t-\tstand-in\n' "$(sha "$RTBODY")" "$RTP" >>"$RTLIST"
# rt_fix <dir> <settings line or empty>: a seeded nestjs project that still has the retired hook on disk, recorded as seeded
rt_fix() {
  local d=$1
  seed "$d" nestjs || return 1
  mkdir -p "$d/.claude/.harness-base/.claude/hooks"
  cp "$RTBODY" "$d/$RTP"; chmod +x "$d/$RTP"; cp "$RTBODY" "$d/.claude/.harness-base/$RTP"
  (cd "$d" && python3 - "$RTP" "$(sha "$RTBODY")" <<'PY'
import json, sys
import oneline
j = json.load(open(".claude/harness.json"))
j["seeded_files"][sys.argv[1]] = {"origin_hash": sys.argv[2], "path": sys.argv[1]}
oneline.dump(j, ".claude/harness.json")
PY
  )
}
echo "-- retired hook $RT"
# the major case: an old, unedited settings.json still wires the hook; the same run replaces it, so the hook is removed
rt_fix "$T/rt-a-$RT" && {
  printf '// wires %s\n' "$RT.sh" >>"$T/rt-a-$RT/.claude/settings.json"; age "$T/rt-a-$RT" .claude/settings.json; commit "$T/rt-a-$RT" retired
  out=$(run "$T/rt-a-$RT"); contains "$RT: an unedited retired hook is STALE in the plan" "STALE     $RTP" "$out"
  contains "$RT: the dry run counts it" "superseded files: 1 to remove, 0 kept" "$out"
  check "$RT: the dry run leaves the file" yes "$(test -e "$T/rt-a-$RT/$RTP" && echo yes || echo no)"
  out=$(run "$T/rt-a-$RT" --apply); contains "$RT: apply removes the unedited retired hook" "removed  $RTP" "$out"
  check "$RT: the retired hook is gone" no "$(test -e "$T/rt-a-$RT/$RTP" && echo yes || echo no)"
  check "$RT: the settings entry is gone with it" 0 "$(grep -c "$RT.sh" "$T/rt-a-$RT/.claude/settings.json")"
  check "$RT: its record is dropped" 0 "$(grep -c "\"path\": \"$RTP\"" "$T/rt-a-$RT/.claude/harness.json")"
}
# an unedited hook with current settings is removed too
rt_fix "$T/rt-b-$RT" && { commit "$T/rt-b-$RT" retired; out=$(run "$T/rt-b-$RT" --apply); check "$RT: current settings, unedited hook, removed" no "$(test -e "$T/rt-b-$RT/$RTP" && echo yes || echo no)"; }
# an edited hook is project content: kept and reported
rt_fix "$T/rt-c-$RT" && {
  printf '# my own check\n' >>"$T/rt-c-$RT/$RTP"; commit "$T/rt-c-$RT" retired
  out=$(run "$T/rt-c-$RT" --apply); check "$RT: an edited retired hook is kept" yes "$(test -e "$T/rt-c-$RT/$RTP" && echo yes || echo no)"
  contains "$RT: the kept hook is reported" "$RTP" "$(printf '%s\n' "$out" | grep -i 'needs you\|kept\|SHADOW')"
  # the summary counts no modified file, so the state line must not either: the kept file is named on its own
  out=$(run "$T/rt-c-$RT" --allow-dirty)
  contains "$RT: the summary counts no modified file" "0 modified (need you)" "$out"
  contains "$RT: the state line agrees and names the kept file apart" "modified 0, superseded kept 1)" "$out"
}
# a hand-edited settings.json that still wires the hook keeps the file
rt_fix "$T/rt-d-$RT" && {
  printf '// my edit, wires %s\n' "$RT.sh" >>"$T/rt-d-$RT/.claude/settings.json"; commit "$T/rt-d-$RT" retired
  out=$(run "$T/rt-d-$RT" --apply); check "$RT: an edited settings.json that names the hook keeps it" yes "$(test -e "$T/rt-d-$RT/$RTP" && echo yes || echo no)"
}
# settings.local.json that names the hook keeps the file
rt_fix "$T/rt-e-$RT" && {
  printf '{"hooks":{"x":"%s"}}\n' "$RT.sh" >"$T/rt-e-$RT/.claude/settings.local.json"; commit "$T/rt-e-$RT" retired
  out=$(run "$T/rt-e-$RT" --apply); check "$RT: settings.local.json that names the hook keeps it" yes "$(test -e "$T/rt-e-$RT/$RTP" && echo yes || echo no)"
}
# a retired hook still at the origin hash the project recorded is retired and removable even when that body is no row of the list (it is not SHADOW)
RTBODY_KEEP=$RTBODY; RTBODY="$T/retired-alt-$RT.body"
printf '#!/usr/bin/env bash\n# another released body of the retired %s hook\nexit 0\n' "$RT" >"$RTBODY"
rt_fix "$T/rt-f-$RT" && {
  commit "$T/rt-f-$RT" retired
  out=$(run "$T/rt-f-$RT"); contains "$RT: a retired hook at its recorded origin hash is STALE in the plan" "STALE     $RTP" "$out"
  out=$(run "$T/rt-f-$RT" --apply); check "$RT: a retired hook at its recorded origin hash is removed" no "$(test -e "$T/rt-f-$RT/$RTP" && echo yes || echo no)"
}
rt_fix "$T/rt-g-$RT" && {
  python3 - "$T/rt-g-$RT/.claude/harness.json" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
j["seeded_files"] = {k: {"path": v["path"], "origin_hash": v["origin_hash"]} for k, v in j["seeded_files"].items()}
json.dump(j, open(sys.argv[1], "w"), indent=2)
PY
  commit "$T/rt-g-$RT" pretty
  out=$(run "$T/rt-g-$RT"); contains "$RT: a pretty path-first manifest still identifies it by its record" "STALE     $RTP" "$out"
}
RTBODY=$RTBODY_KEEP
done

# A shipped file that came after the manifest step (adopt-install step 7) is recorded only when byte-identical to this stack's template; anything else stays project code.
echo "case: unrecorded shipped files"
entry() { python3 -c "import json,sys;print(json.load(open(sys.argv[1]+'/.claude/harness.json'))['seeded_files'].get(sys.argv[2],{}).get('origin_hash',''))" "$1" "$2"; }
unrecord() { # unrecord <dir> <path>: drops the manifest entry and the shipped-path line, the state of a file copied after the manifest step
  python3 - "$1/.claude/harness.json" "$2" <<'PY'
import json, sys, oneline
j = json.load(open(sys.argv[1]))
j["seeded_files"].pop(sys.argv[2], None)
oneline.dump(j, sys.argv[1])
PY
  grep -vxF "$2" "$1/.claude/seeded-paths.txt" >"$1/sp.tmp"; mv "$1/sp.tmp" "$1/.claude/seeded-paths.txt"
  rm -f "$1/.claude/.harness-base/$2"
}
RL=scripts/check-route-logging.mjs
seed "$T/u-ok" nextjs; unrecord "$T/u-ok" $RL; commit "$T/u-ok" unlisted
out=$(run "$T/u-ok")
contains "identical unlisted: dry run names it" "unrecorded $RL" "$out"
absent "identical unlisted: dry run does not claim all is recorded" "state: current" "$out"
contains "identical unlisted: dry run prints a state line" "state: behind: " "$out"
check "identical unlisted: dry run records nothing" "" "$(entry "$T/u-ok" $RL)"
out=$(run "$T/u-ok" --apply); rc=$?
check "identical unlisted: apply exits 0" 0 $rc
check "identical unlisted: apply records it" "$(sha "$T/u-ok/$RL")" "$(entry "$T/u-ok" $RL)"
check "identical unlisted: listed as shipped" 1 "$(grep -cxF $RL "$T/u-ok/.claude/seeded-paths.txt")"
check "identical unlisted: base copy written" 0 "$(cmp -s "$T/u-ok/$RL" "$T/u-ok/.claude/.harness-base/$RL"; echo $?)"
contains "identical unlisted: apply then says current" "state: current" "$out"
contains "identical unlisted, committed manifest: apply names the base check" "check-harness-base.sh will refuse" "$out"
commit "$T/u-ok" recorded; h=$(treehash "$T/u-ok"); run "$T/u-ok" --apply >/dev/null
check "identical unlisted: a second apply changes nothing" "$h" "$(treehash "$T/u-ok")"
# probes: an edited copy, another file under the same name, an edited copy the owner kept, a path this stack does not ship
seed "$T/u-ed" nextjs; unrecord "$T/u-ed" $RL; echo '// mine' >>"$T/u-ed/$RL"; commit "$T/u-ed" edited
run "$T/u-ed" --apply >/dev/null
check "probe edited copy: not recorded" "" "$(entry "$T/u-ed" $RL)"
check "probe edited copy: not listed as shipped" 0 "$(grep -cxF $RL "$T/u-ed/.claude/seeded-paths.txt")"
rm -f "$T/u-ed/$RL.protostar-new"; run "$T/u-ed" --keep $RL >/dev/null; commit "$T/u-ed" kept
run "$T/u-ed" --apply >/dev/null
check "probe kept edited copy: not recorded" "" "$(entry "$T/u-ed" $RL)"
seed "$T/u-nm" nextjs; unrecord "$T/u-nm" $RL; printf 'export const mine = 1;\n' >"$T/u-nm/$RL"; commit "$T/u-nm" samename
run "$T/u-nm" --apply >/dev/null
check "probe same name, other content: not recorded" "" "$(entry "$T/u-nm" $RL)"
seed "$T/u-ln" nextjs; unrecord "$T/u-ln" $RL; mv "$T/u-ln/$RL" "$T/u-ln/scripts/real.mjs"; ln -s real.mjs "$T/u-ln/$RL"; commit "$T/u-ln" linked
out=$(run "$T/u-ln" --apply)
check "probe identical symlink: not recorded" "" "$(entry "$T/u-ln" $RL)"
check "probe identical symlink: not listed as shipped" 0 "$(grep -cxF $RL "$T/u-ln/.claude/seeded-paths.txt")"
absent "probe identical symlink: not named" "unrecorded " "$out"
seed "$T/u-ns" nestjs; mkdir -p "$T/u-ns/scripts"; cp "$ROOT/skills/scaffold/nextjs/template/$RL" "$T/u-ns/$RL"; cp "$T/u-ns/scripts/test-budget.sh" "$T/u-ns/scripts/mine.sh"; commit "$T/u-ns" notshipped
out=$(run "$T/u-ns" --apply)
check "probe another stack's file: not recorded" "" "$(entry "$T/u-ns" $RL)"
check "probe unshipped path with shipped bytes: not recorded" "" "$(entry "$T/u-ns" scripts/mine.sh)"
check "probe unrecorded data file (test count): not recorded" "" "$(entry "$T/u-ns" .claude/test-count.txt)"
absent "a fresh project reports nothing unrecorded" "unrecorded " "$out"

fi # shard-end recovery
echo "shard ${SHARD_SEL:-all}: ran groups:$SHARD_RAN"
exit $fail
