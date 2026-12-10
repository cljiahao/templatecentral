#!/usr/bin/env bash
# Awk readers for scripts/gate-ratchet.sh: ratchet_write_awk <dir> writes facts.awk (one fact per tracked value, read from a file's text) and compare.awk (the base-versus-HEAD judge) into <dir>.
# Sourced by gate-ratchet.sh beside itself; it only defines the function. The awk programs are quoted heredocs, so no shell expansion reaches them.
ratchet_write_awk() {
  cat > "$1/facts.awk" <<'AWK'
function fail(m) { printf "%s\n", m > "/dev/stderr"; ERRSET = 1; exit 3 }
function emit(kind, key, val) { if (kind == "skip" || CMDS != "") return; gsub(/[\t\n]/, " ", key); gsub(/[\t\n]/, " ", val); printf "%s\t%s\t%s\n", kind, key, val }
function blank(k,   s) { s = ""; while (k-- > 0) s = s " "; return s }
function plain_num(v) { return v ~ /^[0-9]+([.][0-9]+)?$/ }

# Copy s with comments blanked; strings are kept whole so a // or # inside one is not a comment.
function clean(s, mode,   i, n, c, c2, c3, out, e, j, ch) {
  n = length(s); out = ""; i = 1
  while (i <= n) {
    c = substr(s, i, 1); c2 = substr(s, i, 2); c3 = substr(s, i, 3)
    if (mode == "toml" && (c3 == "\"\"\"" || c3 == "'''")) {
      e = index(substr(s, i + 3), c3)
      if (!e) fail("unterminated multi-line string")
      out = out substr(s, i, e + 5); i += e + 5; continue
    }
    if (mode != "plain" && (c == "\"" || c == "'" || (mode == "js" && c == "`"))) {
      j = i + 1
      while (j <= n) {
        ch = substr(s, j, 1)
        if (ch == "\\" && !(mode == "toml" && c == "'")) { j += 2; continue }
        if (ch == c) break
        if (ch == "\n" && c != "`") fail("unterminated string")
        j++
      }
      if (j > n) fail("unterminated string")
      out = out substr(s, i, j - i + 1); i = j + 1; continue
    }
    if (mode == "js" && c2 == "//") { while (i <= n && substr(s, i, 1) != "\n") { out = out " "; i++ }; continue }
    if (mode == "js" && c2 == "/*") {
      e = index(substr(s, i + 2), "*/")
      if (!e) fail("unterminated comment")
      out = out blank(e + 3); i += e + 3; continue
    }
    if (mode == "toml" && c == "#") { while (i <= n && substr(s, i, 1) != "\n") { out = out " "; i++ }; continue }
    out = out c; i++
  }
  return out
}

# From the [ or { at index i, emit every string in the array or table; ARR_END is the index of its closing bracket.
function scan_array(i, kind, key,   n, d, c, c3, e, j, ch) {
  n = length(T); d = 0
  while (i <= n) {
    c = substr(T, i, 1); c3 = substr(T, i, 3)
    if (c == "[" || c == "{") d++
    else if (c == "]" || c == "}") { d--; if (d == 0) { ARR_END = i; return } }
    else if (TOML && (c3 == "'''" || c3 == "\"\"\"")) {
      e = index(substr(T, i + 3), c3)
      if (!e) fail("unterminated string in an array")
      emit(kind, key, substr(T, i + 3, e - 1)); i += e + 5; continue
    } else if (c == "\"" || c == "'" || c == "`") {
      j = i + 1
      while (j <= n) {
        ch = substr(T, j, 1)
        if (ch == "\\" && !(TOML && c == "'")) { j += 2; continue }
        if (ch == c) break
        j++
      }
      if (j > n) fail("unterminated string in an array")
      emit(kind, key, substr(T, i + 1, j - i - 1)); i = j + 1; continue
    }
    i++
  }
  fail("unterminated array")
}

# Leftmost match of re at or after index from; sets MS (start) and ML (length).
function find(re, from,   r) {
  if (from > length(T)) return 0
  r = match(substr(T, from), re)
  if (!r) return 0
  MS = from + RSTART - 1; ML = RLENGTH
  return 1
}
function num_in(s) { match(s, /[0-9]+([.][0-9]+)?/); return substr(s, RSTART, RLENGTH) }

# The value text starting at index p, up to the next comma, closing bracket or line end.
function tok(p,   n, c, s) {
  n = length(T); s = ""
  while (p <= n) { c = substr(T, p, 1); if (c == "," || c == "}" || c == "]" || c == "\n") break; s = s c; p++ }
  gsub(/^[ \t]+/, "", s); gsub(/[ \t]+$/, "", s)
  return s
}

function sq(s) { gsub(/[ \t\n]+/, " ", s); gsub(/^ | $/, "", s); return s }

# Value text from index p up to the comma or closing bracket that ends it at depth 0; VEND is the index of that terminator.
function vtext(p,   n, c, d, j, ch, s0) {
  n = length(T); d = 0; s0 = p
  while (p <= n) {
    c = substr(T, p, 1)
    if (c == "\"" || c == "'" || c == "`") {
      j = p + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      p = j + 1; continue
    }
    if (c == "(" || c == "[" || c == "{") d++
    else if (c == ")" || c == "]" || c == "}") { if (d == 0) break; d-- }
    else if (c == "," && d == 0) break
    p++
  }
  VEND = p
  return sq(substr(T, s0, p - s0))
}

# Every <name>: [ ... ] array in T becomes one fact of the given kind per string.
function arrays_named(name, kind,   from) {
  from = 1
  while (find(name "[ \t\n]*:[ \t\n]*[[]", from)) {
    scan_array(MS + ML - 1, kind, name); from = ARR_END + 1
  }
}

# A JSON object may not repeat a key: parsers disagree on which copy wins.
function json_dups(   i, n, c, d, st, nid, j, ch, key, tail) {
  n = length(T); i = 1; d = 0; nid = 0
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "{") { d++; nid++; st[d] = nid }
    else if (c == "}") d--
    else if (c == "\"") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
      key = substr(T, i + 1, j - i - 1); tail = substr(T, j + 1, 200)
      if (d > 0 && tail ~ /^[ \t\n]*:/) {
        if ((st[d] SUBSEP key) in JSEEN) fail("duplicate JSON key \"" key "\"")
        JSEEN[st[d] SUBSEP key] = 1
      }
      i = j
    }
    i++
  }
}

# Top-level keys of the JSON object: each key not in KN (tracked or neutral) becomes a cfg fact, so an unknown setting that changes is a finding.
function json_top(   p, n, j, ch, key, v) {
  n = length(T); p = index(T, "{") + 1
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") break
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    key = substr(T, p + 1, j - p - 1); p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    v = vtext(p); p = VEND
    if (!(key in KN)) emit("cfg", key, v)
  }
}

# A numeric JSON key that must be a plain decimal; absent means def (a default the tool applies) when def is set.
function jnum(key, fact, def,   v) {
  if (find("\"" key "\"[ \t\n]*:[ \t\n]*", 1)) {
    v = tok(MS + ML)
    if (!plain_num(v)) fail("\"" key "\" is not a plain decimal literal: " v)
    emit("max", fact, v)
  } else if (def != "") emit("max", fact, def)
}

function do_jscpd(   from, v, i, kl) {
  json_dups()
  split("threshold minTokens minLines path gitignore skipLocal ignore reporters output silent verbose absolute blame", kl, " ")
  for (i in kl) KN[kl[i]] = 1
  json_top()
  if (!find("\"threshold\"[ \t\n]*:[ \t\n]*", 1)) fail("no \"threshold\" value")
  v = tok(MS + ML)
  if (!plain_num(v)) fail("\"threshold\" is not a plain decimal literal: " v)
  emit("max", "duplication-threshold", v)
  jnum("minTokens", "jscpd-minTokens", 50)
  jnum("minLines", "jscpd-minLines", 5)
  if (find("\"path\"[ \t\n]*:[ \t\n]*[[]", 1)) scan_array(MS + ML - 1, "req", "path")
  else emit("req", "path", "(cwd)")
  if (find("\"gitignore\"[ \t\n]*:[ \t\n]*true", 1)) emit("set", "flag", "gitignore")
  if (find("\"skipLocal\"[ \t\n]*:[ \t\n]*true", 1)) emit("set", "flag", "skipLocal")
  from = 1
  while (find("\"ignore\"[ \t\n]*:[ \t\n]*[[]", from)) { scan_array(MS + ML - 1, "set", "ignore"); from = ARR_END + 1 }
}

# Fails closed when a template literal holds a ${...} substitution with a { or [ or a backtick inside, or one that never closes.
# The string skip jumps the whole literal, so a computed key or rules object inside the substitution would never be judged.
# The scan for the closing } skips quoted strings, so a quoted } does not end it early. A plain ${name} or ${a.b} passes.
# An unquoted / inside a substitution (a comment, a regex literal or a division) also fails closed:
# its } would end the scan early.
function tpl_guard(s,   r, e, inner, n, q, c, ch, sl) {
  r = s
  while ((e = index(r, "${")) > 0) {
    r = substr(r, e + 2)
    n = length(r); q = ""; e = 0; sl = 0
    for (c = 1; c <= n; c++) {
      ch = substr(r, c, 1)
      if (q != "") { if (ch == "\\") c++; else if (ch == q) q = "" }
      else if (ch == "'" || ch == "\"" || ch == "`") q = ch
      else if (ch == "/") { sl = 1; break }
      else if (ch == "}") { e = c; break }
    }
    inner = (e > 0) ? substr(r, 1, e - 1) : r
    if (sl || e == 0 || index(inner, "{") || index(inner, "[") || index(inner, "`")) fail("a template string holds a ${...} substitution with a brace, bracket, backtick or slash inside, so a key or rule set there cannot be read: " oneline(substr(s, 1, 40)))
    r = substr(r, e + 1)
  }
}

# Brace structure of T: OPN opens in order, CL their closes, PAR the enclosing open; strings are skipped.
function brace_map(   i, n, c, j, ch, sp) {
  n = length(T); NO = 0; sp = 0; i = 1
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "'" || c == "\"" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      if (c == "`") tpl_guard(substr(T, i, j - i + 1))
      i = j + 1; continue
    }
    if (c == "{") { NO++; OPN[NO] = i; sp++; STK[sp] = i; PAR[i] = (sp > 1) ? STK[sp - 1] : 0; CL[i] = n + 1 }
    else if (c == "}" && sp > 0) { CL[STK[sp]] = i; sp-- }
    i++
  }
}

# True when the innermost object around index p is the value of a rules key.
function in_rules(p,   k, o, best) {
  best = 0
  for (k = 1; k <= NO; k++) { o = OPN[k]; if (o < p && CL[o] > p) best = o }
  if (!best) return 0
  return rules_obj(best)
}

# True when the { at index o is the value of a rules key: rules, 'rules' or "rules", then :, with any whitespace around the colon. T has its comments blanked, so whitespace also covers any comment between them, however long.
function rules_obj(o,   j, q, b) {
  j = o - 1
  while (j > 0 && substr(T, j, 1) ~ /[ \t\n\r]/) j--
  if (j < 1 || substr(T, j, 1) != ":") return 0
  j--
  while (j > 0 && substr(T, j, 1) ~ /[ \t\n\r]/) j--
  q = ""
  if (j > 0 && substr(T, j, 1) ~ /['"`]/) { q = substr(T, j, 1); j-- }
  if (j < 5 || substr(T, j - 4, 5) != "rules") return 0
  if (j == 5) return (q == "")
  b = substr(T, j - 5, 1)
  return (q == "") ? (b !~ /[A-Za-z0-9_$]/) : (b == q)
}

# Every computed key [ ... ]: in the whole config, not only inside a rules object that the reader can see: an object can reach a rules key through a spread, a ternary, Object.assign, an array index or a computed or backtick rules key. A [ right after { or a comma whose matching ] is followed by a colon is a computed key; its text fails closed when it holds a backslash, or holds a quote without being exactly one plain quoted string. A bare name such as [k] is judged only inside a rules object (rules_keys), so a key outside one is not refused.
function computed_keys(   n, i, c, p, j, ch, d, w, k) {
  n = length(T); i = 1
  while (i <= n) {
    c = substr(T, i, 1)
    if (c == "'" || c == "\"" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == c) break; j++ }
      if (c == "`") tpl_guard(substr(T, i, j - i + 1))
      i = j + 1; continue
    }
    if (c == "[") {
      p = i - 1
      while (p > 0 && substr(T, p, 1) ~ /[ \t\n\r]/) p--
      if (p > 0 && substr(T, p, 1) ~ /[{,]/) {
        d = 0; j = i
        while (j <= n) {
          ch = substr(T, j, 1)
          if (ch == "'" || ch == "\"" || ch == "`") { w = ch; j++; while (j <= n && substr(T, j, 1) != w) { if (substr(T, j, 1) == "\\") j++; j++ }; j++; continue }
          if (ch ~ /[[({]/) d++
          else if (ch ~ /[])}]/) { d--; if (!d) break }
          j++
        }
        k = j + 1
        while (k <= n && substr(T, k, 1) ~ /[ \t\n\r]/) k++
        if (j <= n && substr(T, k, 1) == ":") {
          w = substr(T, i + 1, j - i - 1); gsub(/^[ \t\n]+|[ \t\n]+$/, "", w)
          if ((index(w, "\\") || w ~ /['"`]/) && w !~ /^'[^'\\]*'$/ && w !~ /^"[^"\\]*"$/ && !(w ~ /^`[^`\\]*`$/ && index(w, "${") == 0)) fail("a computed key is built from something other than one plain quoted string, or holds a backslash, so the name it sets cannot be read: " oneline(substr(T, i, 40)))
        }
      }
    }
    i++
  }
}

# The files: array of the config object holding the rules block that contains index p, or "global".
function scope_of(p,   k, o, best, par, txt, s) {
  best = 0
  for (k = 1; k <= NO; k++) { o = OPN[k]; if (o < p && CL[o] > p) best = o }
  if (!best) return "global"
  par = PAR[best]
  if (!par) return "global"
  txt = substr(T, par, CL[par] - par + 1)
  if (match(txt, /files[ \t\n]*:[ \t\n]*[[][^]]*[]]/)) { s = substr(txt, RSTART, RLENGTH); gsub(/[ \t\n]+/, "", s); return s }
  return "global"
}

function occurrences(s, needle,   c, p) {
  c = 0
  while ((p = index(s, needle)) > 0) { c++; s = substr(s, p + length(needle)) }
  return c
}

# The entries of the exported config array: spreads and bare presets by text, object entries by count.
function eslint_entries(   p, id, v, nobj) {
  p = 0
  if (match(T, /export[ \t\n]+default[ \t\n]+[A-Za-z_$][A-Za-z0-9_$]*[ \t\n]*;/)) {
    id = substr(T, RSTART, RLENGTH); sub(/^export[ \t\n]+default[ \t\n]+/, "", id); sub(/[ \t\n]*;$/, "", id)
    if (find("(const|let|var)[ \t\n]+" id "[ \t\n]*=[ \t\n]*[[]", 1)) p = MS + ML
  } else if (match(T, /export[ \t\n]+default[ \t\n]+[[]/)) p = RSTART + RLENGTH
  else if (match(T, /export[ \t\n]+default[ \t\n]+[^(;]*[(][ \t\n]*[[]?/)) p = RSTART + RLENGTH
  if (!p) fail("cannot find the exported config array")
  nobj = 0
  while (p <= length(T)) {
    while (p <= length(T) && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) ~ /[])]/) break
    v = vtext(p)
    if (v ~ /^[{]/) nobj++
    else emit("req", "entry", v)
    if (substr(T, VEND, 1) != ",") break
    p = VEND + 1
  }
  emit("min", "eslint-config-objects", nobj)
}

# Copy of T with the inside of every string and template literal replaced by "_", so a word inside a string is not read as code. T is already comment-free and its strings are known to end.
function oneline(x) { gsub(/[ \t\n]+/, " ", x); return x }

function strmask(s,   i, n, c, j, ch, out, k) {
  n = length(s); out = ""; i = 1
  while (i <= n) {
    c = substr(s, i, 1)
    if (c == "\"" || c == "'" || c == "`") {
      j = i + 1
      while (j <= n) { ch = substr(s, j, 1); if (ch == "\\") { j += 2; continue } if (ch == c) break; j++ }
      out = out c
      for (k = i + 1; k < j; k++) out = out "_"
      out = out c; i = j + 1; continue
    }
    out = out c; i++
  }
  return out
}

# Start of the last import or export keyword in pre, or 0.
function last_stmt_kw(pre,   off, best, r, st) {
  off = 0; best = 0; r = pre
  while (match(r, /(^|[^A-Za-z0-9_$.])(import|export)([^A-Za-z0-9_$]|$)/)) {
    st = RSTART; if (substr(r, st, 1) !~ /[a-z]/) st++
    best = off + st
    off += RSTART + RLENGTH - 1; r = substr(pre, off + 1)
  }
  return best
}

# Copy of x with every quoted string that is shaped like an ESLint rule name (lower-case letters, digits, "@", "/" and "-" only, such as 'sonarjs/code-eval' or "no-eval") reduced to "_". Only the eval token is read on this copy, so a rule name is not the eval call. The bare string 'eval' is kept (globalThis['eval'] is a call), and so is any string with a space, a paren or another character that code needs.
function rulemask(x,   out, r, m, q) {
  out = ""; r = x
  while (match(r, "[\"'][a-z@][a-z0-9@/-]*[\"']")) {
    m = substr(r, RSTART, RLENGTH); q = substr(m, 1, 1)
    if (substr(m, RLENGTH, 1) == q && substr(m, 2, RLENGTH - 2) != "eval") out = out substr(r, 1, RSTART - 1) q "_" q
    else out = out substr(r, 1, RSTART - 1) m
    r = substr(r, RSTART + RLENGTH)
  }
  return out r
}

# A config that can load code the ratchet never reads fails closed (head only: BASEREAD skips the merge base, which only supplies the facts to compare with): any token that loads or builds code at run time, anywhere in the raw text (comments too), and any import or export whose source is not one plain quoted string.
function code_scan(   toks, nt, i, S, pos, rest, fs, before, after, pre, kw, seg, b, a, Tm, T0m) {
  if (BASEREAD) return
  nt = 0
  toks[++nt] = "import[ \t\n]*[(]"
  toks[++nt] = "require[ \t\n]*[(]"
  toks[++nt] = "createRequire"
  toks[++nt] = "(^|[^A-Za-z0-9_$])eval([^A-Za-z0-9_$]|$)"
  toks[++nt] = "(^|[^A-Za-z0-9_$])Function[ \t\n]*[(]"
  toks[++nt] = "import[ \t\n]*[.][ \t\n]*meta[ \t\n]*[.][ \t\n]*resolve"
  toks[++nt] = "process[ \t\n]*[.][ \t\n]*binding"
  toks[++nt] = "module[ \t\n]*[.][ \t\n]*constructor"
  Tm = rulemask(T); T0m = rulemask(T0)
  for (i = 1; i <= nt; i++) if (match((toks[i] ~ /eval/ ? Tm : T), toks[i])) fail("it can load code the ratchet does not read: '" oneline(substr((toks[i] ~ /eval/ ? Tm : T), RSTART, RLENGTH > 40 ? 40 : RLENGTH)) "' (an import, require, eval, Function or module-internals call hidden behind a comment; fail closed)")
  for (i = 1; i <= nt; i++) if (match((toks[i] ~ /eval/ ? T0m : T0), toks[i])) fail("it can load code the ratchet does not read: '" oneline(substr((toks[i] ~ /eval/ ? T0m : T0), RSTART, RLENGTH > 40 ? 40 : RLENGTH)) "' (an import, require, eval, Function or module-internals call; fail closed)")
  S = strmask(T); pos = 1
  while (pos <= length(S)) {
    rest = substr(S, pos)
    if (!match(rest, /(^|[^A-Za-z0-9_$.])from([^A-Za-z0-9_$]|$)/)) break
    fs = pos + RSTART - 1
    if (substr(S, fs, 4) != "from") fs++
    pos = fs + 4
    pre = substr(S, 1, fs - 1)
    b = pre; sub(/[ \t\n]+$/, "", b); before = substr(b, length(b), 1)
    if (before !~ /[A-Za-z0-9_$}*]/) continue
    a = substr(S, fs + 4); sub(/^[ \t\n]+/, "", a); after = substr(a, 1, 1)
    if (after ~ /[:=,;()}.]/ || after == "") continue
    kw = last_stmt_kw(pre)
    if (kw == 0) continue
    seg = substr(pre, kw)
    if (index(seg, ";")) continue
    if (a ~ /^'_*'/ || a ~ /^"_*"/) continue
    fail("an import or export source is not one plain quoted string: '" oneline(substr(a, 1, 30)) "' (fail closed)")
  }
}

# A file the eslint config imports is read only for code that loads other code and for its own local imports; the ratchet judges rules in the config itself.
function do_eslint_import(   from, m) {
  code_scan(); from = 1
  while (find("(from|import|require)[ \t\n]*[(]?[ \t\n]*['\"][.][.]?/[^'\"]*['\"]", from)) {
    m = substr(T, MS, ML); from = MS + ML
    sub(/^[^'"]*['"]/, "", m); sub(/['"]$/, "", m)
    emit("req", "local-import", m)
  }
}

# no-empty options (index i is just after the severity): none, or one object literal whose allowEmptyCatch is only ever the literal false. Any other allowEmptyCatch (true, !0, 1, a variable, a shorthand, nested) is a fact; an options argument that is not an object literal, or one with a spread, a computed key or any backslash, cannot be read and fails closed.
function no_empty(i, arr, key,   q, n, body, r, after, flagged) {
  if (!arr) return
  n = length(T); q = i
  if (substr(T, i - 1, 1) == "]") return
  if (substr(T, i - 1, 1) == ",") q = i - 1
  while (q <= n && substr(T, q, 1) ~ /[ \t\n]/) q++
  if (substr(T, q, 1) == "]") return
  if (substr(T, q, 1) != ",") fail("no-empty is set in a form the reader cannot judge: " oneline(substr(T, q, 30)))
  q++
  while (q <= n && substr(T, q, 1) ~ /[ \t\n]/) q++
  if (substr(T, q, 1) != "{") fail("no-empty options are not an object literal, so allowEmptyCatch cannot be read: " oneline(substr(T, q, 30)))
  body = substr(T, q, CL[q] - q + 1)
  if (body ~ /[.][.][.]/ || body ~ /[[]/) fail("no-empty options use a spread or a computed key, so allowEmptyCatch cannot be read")
  if (body ~ /[\\]/) fail("no-empty options hold a backslash, so a key could hide allowEmptyCatch behind an escape and cannot be read")
  flagged = 0; r = body
  while (match(r, /allowEmptyCatch/)) {
    after = substr(r, RSTART + RLENGTH)
    if (after !~ /^["']?[ \t\n]*:[ \t\n]*false[ \t\n]*([,}]|$)/) flagged = 1
    r = after
  }
  if (flagged) emit("set", "allow-empty-catch", key)
}

# Keys of a rules object: a computed key [ ... ] must hold exactly one plain quoted string ('...', "..." or a backtick string with no ${) with no backslash, and a getter, setter or method-style key is refused, because the reader cannot tell which rule such a key names. Both fail closed. A spread (...) is left to the preset check.
function rules_keys(   k, o, p, e, d, c, j, ch, kt, ks, w) {
  for (k = 1; k <= NO; k++) {
    o = OPN[k]
    if (!rules_obj(o)) continue
    e = CL[o]; p = o + 1
    while (p < e) {
      while (p < e && substr(T, p, 1) ~ /[ \t\n,]/) p++
      if (p >= e) break
      c = substr(T, p, 1); ks = p; kt = "key"
      if (substr(T, p, 3) == "...") kt = "spread"
      else if (c == "[") {
        d = 0; j = p
        while (j < e) {
          ch = substr(T, j, 1)
          if (ch == "'" || ch == "\"" || ch == "`") { w = ch; j++; while (j < e && substr(T, j, 1) != w) { if (substr(T, j, 1) == "\\") j++; j++ }; j++; continue }
          if (ch ~ /[[({]/) d++
          else if (ch ~ /[])}]/) { d--; if (!d) break }
          j++
        }
        w = substr(T, p + 1, j - p - 1); gsub(/^[ \t\n]+|[ \t\n]+$/, "", w)
        if (w !~ /^'[^'\\]*'$/ && w !~ /^"[^"\\]*"$/ && !(w ~ /^`[^`\\]*`$/ && index(w, "${") == 0)) fail("a rules key is computed from something other than one plain quoted string, so the rule it names cannot be read: " oneline(substr(T, ks, 40)))
        p = j + 1
      } else if (c == "'" || c == "\"" || c == "`") {
        j = p + 1; while (j < e && substr(T, j, 1) != c) { if (substr(T, j, 1) == "\\") j++; j++ }
        p = j + 1
      } else if (c ~ /[A-Za-z0-9_$*#@-]/) {
        j = p; while (j < e && substr(T, j, 1) ~ /[A-Za-z0-9_$*#@\/.-]/) j++
        w = substr(T, p, j - p); p = j
        if (w ~ /^[*]/) fail("a rules key is a generator method, so the rule it names cannot be read: " oneline(substr(T, ks, 40)))
        if (w ~ /^(get|set|async|static)$/) { j = p; while (j < e && substr(T, j, 1) ~ /[ \t\n]/) j++; if (substr(T, j, 1) !~ /[:,}]/) fail("a rules key is a getter, setter or method, so the rule it names cannot be read: " oneline(substr(T, ks, 40))) }
      } else fail("a rules key has a form the reader cannot judge: " oneline(substr(T, ks, 40)))
      if (kt == "key") { j = p; while (j < e && substr(T, j, 1) ~ /[ \t\n]/) j++; if (substr(T, j, 1) == "(") fail("a rules key is a method, so the rule it names cannot be read: " oneline(substr(T, ks, 40))) }
      d = 0
      while (p < e) {
        ch = substr(T, p, 1)
        if (ch == "'" || ch == "\"" || ch == "`") { w = ch; p++; while (p < e && substr(T, p, 1) != w) { if (substr(T, p, 1) == "\\") p++; p++ }; p++; continue }
        if (ch ~ /[[({]/) d++
        else if (ch ~ /[])}]/) d--
        else if (ch == "," && d == 0) break
        p++
      }
    }
  }
}

function do_eslint(   from, m, name, rest, sev, seen, p, opt, sc, key, lim, ne_seen, ne_all) {
  code_scan()
  seen = 0; from = 1; ne_seen = 0
  brace_map()
  computed_keys()
  rules_keys()
  # A key is a bare or quoted name, or a computed key that is one plain quoted string (rules_keys refuses every other computed key).
  while (find("(['\"`][@A-Za-z0-9/_.-]+['\"`][ \t\n]*[]]|['\"]?[@A-Za-z0-9/_.-]+['\"]?)[ \t\n]*:[ \t\n]*([[][ \t\n]*)?(['\"](off|warn|error)['\"]|[012][],} \t\n])", from)) {
    sc = scope_of(MS)
    m = substr(T, MS, ML); from = MS + ML
    name = substr(m, 1, index(m, ":") - 1); gsub(/['"`\] \t\n]/, "", name)
    rest = substr(m, index(m, ":") + 1)
    sev = (rest ~ /off|^[ \t\n]*[[]?[ \t\n]*0/) ? 0 : ((rest ~ /warn|^[ \t\n]*[[]?[ \t\n]*1/) ? 1 : 2)
    key = (sc == "global") ? name : name "#" sc
    lim = (sc == "global") ? name ".limit" : name ".limit#" sc
    emit("sev", key, sev); seen = 1
    if (sev < 2 && in_rules(MS)) emit("set", "rule-below-error", key)
    p = substr(T, from)
    if (name == "no-empty") { ne_seen++; no_empty(from, rest ~ /^[ \t\n]*[[]/, key) }
    if (match(p, /^[ \t\n]*,[ \t\n]*[0-9]+[ \t\n]*[],]/)) emit("max", lim, num_in(substr(p, 1, RLENGTH)))
    else if (match(p, /^[ \t\n]*,[ \t\n]*[{][^}]*(max|maximum|threshold|complexity)[ \t\n]*:[ \t\n]*[0-9]+/)) { opt = substr(p, 1, RLENGTH); sub(/.*:[ \t\n]*/, "", opt); emit("max", lim, opt) }
  }
  from = 1; ne_all = 0
  while (find("(^|[^A-Za-z0-9_$./@-])[\"'`]?no-empty[\"'`]?([ \t\n]*[]])?[ \t\n]*:", from)) { ne_all++; from = MS + ML }
  if (ne_all > ne_seen) fail("no-empty is set in a form the reader cannot judge (its value is not a severity or a [severity, options] array)")
  from = 1
  # One rule for an escaped key at any value: a quoted key (', " or a backtick, each matched with its own closing quote) holding a backslash, after {, a comma or [ (a computed key), then :. A string after ? is a ternary branch, not a key, so it does not count.
  if (find("(^|[{,[])[ \t\n]*('[^'\n]*[\\\\][^'\n]*'|\"[^\"\n]*[\\\\][^\"\n]*\"|`[^`\n]*[\\\\][^`\n]*`)[ \t\n]*[]]?[ \t\n]*:", from)) fail("a rule name with a backslash is set to a value the reader cannot judge, so the rule behind the escape cannot be read: " oneline(substr(T, MS, 40)))
  from = 1
  while (find("[A-Za-z0-9_]+[.]configs[.][A-Za-z0-9_.]+|[A-Za-z0-9_]+[.]recommended", from)) { emit("req", "preset", substr(T, MS, ML)); from = MS + ML; seen = 1 }
  from = 1
  while (find("(from|import|require)[ \t\n]*[(]?[ \t\n]*['\"][.][.]?/[^'\"]*['\"]", from)) {
    m = substr(T, MS, ML); from = MS + ML
    sub(/^[^'"]*['"]/, "", m); sub(/['"]$/, "", m)
    emit("req", "local-import", m); emit("set", "local-import", m)
  }
  from = 1
  while (find("globalIgnores[(][ \t\n]*[[]", from)) { scan_array(MS + ML - 1, "set", "ignore"); from = ARR_END + 1 }
  arrays_named("ignores", "set")
  emit("max", "eslint-disable-comments", occurrences(T0, "eslint-disable") - occurrences(T, "eslint-disable"))
  if (!seen) fail("no lint rules or presets found")
  eslint_entries()
}

# The value at index p must be a bare array literal of plain strings with nothing chained after it; anything else cannot be read, so it fails closed. STRICT_END is the index after the array.
function strict_array(p, kind, key,   n, c, j, ch, q) {
  n = length(T)
  if (substr(T, p, 1) != "[") fail(key " is not a bare array literal of strings: " substr(vtext(p), 1, 60))
  p++
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n]/) p++
    c = substr(T, p, 1)
    if (c == "]") break
    if (c != "\"" && c != "'" && c != "`") fail(key " array holds something other than a string literal: " substr(vtext(p), 1, 60))
    j = p + 1
    while (j <= n) {
      ch = substr(T, j, 1)
      if (ch == "\\") { j += 2; continue }
      if (ch == c) break
      if (c == "`" && ch == "$" && substr(T, j + 1, 1) == "{") fail(key " array holds a template string with an expression")
      j++
    }
    if (j > n) fail("unterminated string in " key)
    emit(kind, key, substr(T, p + 1, j - p - 1))
    p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n]/) p++
    c = substr(T, p, 1)
    if (c == ",") { p++; continue }
    if (c != "]") fail(key " array element is followed by something other than a comma or ]")
    break
  }
  if (p > n || substr(T, p, 1) != "]") fail("unterminated array in " key)
  p++
  while (p <= n && substr(T, p, 1) ~ /[ \t\n]/) p++
  c = substr(T, p, 1)
  if (p <= n && c != "," && c != "}") fail(key " array has something chained after it: " substr(vtext(p), 1, 60))
  STRICT_END = p
}

# Every quoted or bare <name>: key must hold a strict array; each string becomes one fact of the given kind.
function strict_named(name, kind,   from) {
  from = 1
  while (find("(^|[^A-Za-z0-9_$.])[\"']?" name "[\"']?[ \t\n]*:[ \t\n]*", from)) {
    strict_array(MS + ML, kind, name); from = STRICT_END
  }
}

# Keys of the coverage object at index p (just after its brace): tracked keys are read here or elsewhere, neutral ones ignored, the rest become cfg facts; a repeated key cannot be read.
function cov_walk(p, pre,   n, k, kn, v, e, id) {
  n = length(T); id = ++WALKN
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (p > n || substr(T, p, 1) == "}") return
    if (match(substr(T, p), /^(["'][^"']*["']|[A-Za-z0-9_$]+)[ \t\n]*:[ \t\n]*/)) {
      k = substr(T, p, RLENGTH); p += RLENGTH
      kn = k; sub(/[ \t\n]*:[ \t\n]*$/, "", kn); gsub(/["']/, "", kn)
      if ((id SUBSEP kn) in SEENK) fail("coverage key " pre kn " is given twice, so the file cannot be read reliably")
      SEENK[id SUBSEP kn] = 1
      v = vtext(p); e = VEND
      if (pre == "" && kn == "thresholds" && v ~ /^[{]/) cov_walk(p + 1, "thresholds.")
      else if (pre == "" && kn ~ /^(include|exclude)$/) strict_array(p, (kn == "exclude" ? "set" : "req"), kn)
      else if (pre == "" && kn ~ /^(provider|reporter|reportsDirectory|reportOnFailure)$/) { }
      else if (pre == "thresholds." && kn ~ /^(lines|functions|branches|statements)$/) {
        if (!plain_num(v)) fail("coverage threshold " kn " is not a plain decimal literal: " v)
        emit("min", "coverage-" kn, v)
      }
      else emit("cfg", "coverage." pre kn, v)
      p = e
    } else {
      v = vtext(p); emit("cfg", "coverage." pre "?", v); p = VEND
    }
  }
}

# Keys of the test object at index p (just after its brace): the neutral list and the keys read elsewhere are skipped, every other key is a cfg fact, so a new or changed one is a finding.
function test_walk(p,   n, k, kn, v, e, id) {
  n = length(T); id = ++WALKN
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (p > n || substr(T, p, 1) == "}") return
    if (match(substr(T, p), /^(["'][^"']*["']|[A-Za-z0-9_$]+)[ \t\n]*:[ \t\n]*/)) {
      k = substr(T, p, RLENGTH); p += RLENGTH
      kn = k; sub(/[ \t\n]*:[ \t\n]*$/, "", kn); gsub(/["']/, "", kn)
      if ((id SUBSEP kn) in SEENT) fail("test key " kn " is given twice, so the file cannot be read reliably")
      SEENT[id SUBSEP kn] = 1
      v = vtext(p); e = VEND
      if (kn !~ /^(globals|environment|env|pool|poolOptions|maxWorkers|minWorkers|setupFiles|globalSetup|reporters|outputFile|testTimeout|hookTimeout|teardownTimeout|css|alias|clearMocks|mockReset|restoreMocks|unstubEnvs|unstubGlobals|silent|coverage|include|exclude|passWithNoTests)$/) emit("cfg", "test." kn, v)
      p = e
    } else {
      v = vtext(p); emit("cfg", "test.?", v); p = VEND
    }
  }
}

# A .coveragerc: the fail_under of its [report] section is a floor that may only rise; a repeated one or one that is not a plain decimal cannot be read.
function do_coveragerc(   n, i, L, line, sect, v, seen) {
  n = split(T, L, "\n"); sect = ""
  for (i = 1; i <= n; i++) {
    line = L[i]
    if (line ~ /^[ \t]*[#;]/) continue
    if (line ~ /^[ \t]*[[][^]]*[]]/) { sect = line; gsub(/[][ \t]/, "", sect); sub(/[#;].*$/, "", sect); continue }
    if (sect == "report" && line ~ /^fail_under[ \t]*[=:]/) {
      v = line; sub(/^fail_under[ \t]*[=:][ \t]*/, "", v); sub(/[ \t]*[#;].*$/, "", v); sub(/[ \t]+$/, "", v)
      if (!plain_num(v)) fail("coverage fail_under is not a plain decimal literal: " v)
      if (seen++) fail("coverage fail_under is given twice, so the file cannot be read reliably")
      emit("min", "coverage-fail_under", v)
    }
  }
}

function do_vitest(   from, m, name, v, p) {
  from = 1
  while (find("(^|[^A-Za-z0-9_$.])[\"']?test[\"']?[ \t\n]*:[ \t\n]*[{]", from)) {
    p = MS + ML - 1
    test_walk(p + 1); from = p + 1
  }
  from = 1
  while (find("(^|[^A-Za-z0-9_$.])[\"']?coverage[\"']?[ \t\n]*:[ \t\n]*", from)) {
    p = MS + ML
    if (substr(T, p, 1) != "{") fail("coverage is not an object literal: " substr(vtext(p), 1, 60))
    cov_walk(p + 1, ""); from = p + 1
  }
  from = 1
  while (find("(lines|functions|branches|statements)[\"']?[ \t\n]*:[ \t\n]*", from)) {
    m = substr(T, MS, ML); name = substr(m, 1, index(m, ":") - 1); gsub(/[ \t\n"']/, "", name)
    v = tok(MS + ML)
    if (!plain_num(v)) fail("coverage threshold " name " is not a plain decimal literal: " v)
    emit("min", "coverage-" name, v)
    from = MS + ML
  }
  strict_named("exclude", "set")
  strict_named("include", "req")
  nopass = "passWith" "NoTests"
  from = 1
  while (find(nopass "[\"']?[ \t\n]*:[ \t\n]*", from)) {
    v = tok(MS + ML)
    if (v != "false") emit("set", nopass, v)
    from = MS + ML
  }
}

# Line-by-line walk of a TOML file; dotted keys are folded into their section so a.b.c = v reads like [a.b] c = v.
function toml_lines(   i, line, raw, rest, p, sect, csect, pos, kind, s2, k2, n, parts, j, pre, v, known, vtxt, d3, q, e, qe) {
  NL = 0; p = 1
  while (p <= length(T)) {
    i = index(substr(T, p), "\n"); NL++; LO[NL] = p
    if (!i) { LT[NL] = substr(T, p); break }
    LT[NL] = substr(T, p, i - 1); p += i
  }
  sect = ""
  for (i = 1; i <= NL; i++) {
    line = LT[i]
    if (line ~ /^[ \t]*[[]/) {
      sect = line; gsub(/^[ \t]*[[]+[ \t]*/, "", sect); gsub(/[ \t]*[]]+[ \t]*$/, "", sect)
      gsub(/[ \t]*[.][ \t]*/, ".", sect); gsub(/["']/, "", sect); SECTS[sect] = 1
      csect = sect
      if (line ~ /^[ \t]*[[][[]/) {
        HC[sect]++; csect = sect "#" HC[sect]
        if (cfg_scope(sect) && !(sect ~ /allowlist/)) emit("cfg", "[[" csect "]]", "")
      }
      continue
    }
    if (!match(line, /^[ \t]*([A-Za-z0-9_.-]+[.])?("[^"]*"|'[^']*'|[A-Za-z0-9_.-]+)[ \t]*=/)) continue
    raw = substr(line, 1, RLENGTH - 1); gsub(/^[ \t]*/, "", raw); gsub(/[ \t]*$/, "", raw)
    rest = substr(line, RLENGTH + 1); pos = LO[i] + RLENGTH
    s2 = sect; k2 = raw
    if (raw !~ /^["']/ && match(raw, /[.]["']/)) {
      pre = substr(raw, 1, RSTART - 1); k2 = substr(raw, RSTART + 1)
      s2 = (sect == "") ? pre : sect "." pre
    } else if (raw !~ /["']/ && raw ~ /[.]/) {
      n = split(raw, parts, "."); k2 = parts[n]; pre = parts[1]
      for (j = 2; j < n; j++) pre = pre "." parts[j]
      s2 = (sect == "") ? pre : sect "." pre
    }
    gsub(/["']/, "", k2)
    v = rest; gsub(/^[ \t]+/, "", v); gsub(/[ \t]+$/, "", v)
    known = 0; vtxt = v
    if (rest ~ /^[ \t]*[[{]/) {
      kind = toml_kind(s2, k2)
      p = index(rest, (rest ~ /^[ \t]*[[]/) ? "[" : "{")
      scan_array(pos + p - 1, (kind == "" ? "skip" : (kind == "req" ? "req" : "set")), (kind == "" ? "" : toml_key(s2, k2)))
      vtxt = sq(substr(T, pos + p - 1, ARR_END - (pos + p - 1) + 1)); known = (kind != "")
      while (i < NL && LO[i + 1] <= ARR_END) i++
    } else if (rest ~ /^[ \t]*('''|""")/) {
      d3 = (rest ~ /^[ \t]*'''/) ? "'''" : "\"\"\""
      q = pos + index(rest, d3) - 1
      e = index(substr(T, q + 3), d3)
      if (!e) fail("unterminated multi-line string")
      qe = q + e + 4; vtxt = sq(substr(T, q, qe - q + 1))
      while (i < NL && LO[i + 1] <= qe) i++
    } else if (toml_track(s2, k2)) {
      if (!plain_num(v)) fail(k2 " is not a plain decimal literal: " v)
      emit(TK, TN, v); known = 1
      if (TN == "coverage-fail_under") CFU = v
    } else if (MODE == "gitleaks" && (s2 ~ /allowlist/ || s2 == "extend") && k2 ~ /^(path|paths|regex|regexes|commit|commits|stopword|stopwords|url)$/) {
      emit("set", "allow:" k2, v); known = 1
    } else if (MODE == "pyproject" && s2 ~ /^tool[.]ruff$/ && k2 == "extend") {
      emit("set", "ruff-extend", v); known = 1
    }
    if (!known && cfg_scope(s2) && !cfg_neutral(s2, k2)) {
      if (s2 ~ /^tool[.]pytest/) vtxt = mask_cov(vtxt)
      if (!cov_only(vtxt) || (s2 ~ /^tool[.]pytest/ && k2 == "testpaths")) emit("cfg", csect "|" raw, vtxt)
    }
    else if (!known && ((s2 == "" && k2 == "tool") || (s2 == "tool" && k2 ~ /^(ruff|coverage|pytest|pyright|mypy|importlinter)$/))) emit("cfg", csect "|" raw, vtxt)
    if (k2 == "useDefault" && rest ~ /true/) emit("req", "extend", "useDefault")
  }
}
# addopts text with the --cov-fail-under number masked; the min fact already stops a lower number.
function mask_cov(v) {
  gsub(/["'][ \t]*--cov-fail-under(=|[ \t]+)[0-9]+([.][0-9]+)?[ \t]*["']/, "", v)
  gsub(/["']--cov-fail-under["'][ \t\n]*,[ \t\n]*["'][0-9]+([.][0-9]+)?["']/, "", v)
  gsub(/[ \t]+--cov-fail-under(=|[ \t]+)[0-9]+([.][0-9]+)?/, "", v)
  gsub(/--cov-fail-under(=|[ \t]+)[0-9]+([.][0-9]+)?[ \t]*/, "", v)
  gsub(/[ \t\n]+/, " ", v); gsub(/ ?, ?/, ",", v); gsub(/,+/, ",", v)
  gsub(/\[ /, "[", v); gsub(/ \]/, "]", v); gsub(/\[,/, "[", v); gsub(/,\]/, "]", v)
  return v
}
# True for a masked pytest value that holds nothing once --cov-fail-under is gone.
function cov_only(v) {
  gsub(/[]["' ,\t\n]/, "", v)
  return v == ""
}
# Tables whose every key must be known: all of .gitleaks.toml, and the ruff, coverage, pytest, pyright and mypy tables of pyproject.toml.
function cfg_scope(s) {
  if (MODE == "gitleaks") return 1
  return (s ~ /^tool[.](ruff|coverage|pytest|pyright|mypy|importlinter)([.]|$)/)
}
# Keys that change nothing about what a gate catches.
function cfg_neutral(s, k) {
  if (MODE == "gitleaks") return (k ~ /^(title|description)$/ || (s == "extend" && k == "useDefault"))
  if (s ~ /^tool[.]ruff[.]format/ || s ~ /^tool[.]ruff[.]lint[.]isort/) return 1
  if (s == "tool.ruff" && k ~ /^(line-length|indent-width|target-version|src|output-format|cache-dir)$/) return 1
  if (s == "tool.coverage.report" && k ~ /^(show_missing|skip_covered|precision)$/) return 1
  if (s ~ /^tool[.]pytest/ && k ~ /^(markers|pythonpath|asyncio_default_fixture_loop_scope)$/) return 1
  return 0
}
function toml_kind(s, k) {
  if (MODE == "gitleaks") {
    if (s ~ /allowlist/ && k ~ /^(paths|regexes|commits|stopwords|files)$/) return "set"
    if (s == "extend" && k == "disabledRules") return "set"
    return ""
  }
  if (s ~ /^tool[.]ruff([.]lint)?$/ && k ~ /^(select|extend-select)$/) return "req"
  if (s ~ /^tool[.]ruff([.]lint)?$/ && k ~ /^(ignore|extend-ignore|exclude|extend-exclude|per-file-ignores|extend-per-file-ignores)$/) return "set"
  if (s ~ /^tool[.]ruff([.]lint)?[.](extend-)?per-file-ignores$/) return "set"
  if (s ~ /^tool[.]coverage[.]run$/ && k == "omit") return "set"
  return ""
}
function toml_key(s, k) {
  if (MODE == "gitleaks") return (s == "extend") ? k : "allow:" k
  if (s ~ /per-file-ignores$/) return "per-file-ignores:" k
  if (k ~ /per-file-ignores$/) return "per-file-ignores"
  return (k ~ /select/) ? "select" : k
}
function toml_track(s, k) {
  if (s ~ /^tool[.]ruff[.]lint[.]mccabe$/ && k == "max-complexity") { TK = "max"; TN = "ruff-max-complexity"; return 1 }
  if (s ~ /^tool[.]ruff[.]lint[.]pylint$/ && k ~ /^max-/) { TK = "max"; TN = "ruff-pylint-" k; return 1 }
  if (s ~ /^tool[.]coverage[.]report$/ && k == "fail_under") { TK = "min"; TN = "coverage-fail_under"; return 1 }
  return 0
}

# A number after a flag must end at whitespace, a quote or the line end.
function flag_end_ok(c) { return (c == "" || c == " " || c == "\t" || c == "\n" || c == "\"" || c == "'" || c == "\\") }

function do_pyproject(   from, r, seen) {
  toml_lines()
  if (B == 1 && !(("tool.ruff" in SECTS) || ("tool.ruff.lint" in SECTS))) fail("no [tool.ruff] section")
  from = 1; seen = 0
  while (find("--cov-fail-under", from)) {
    from = MS + ML
    r = substr(T, from, 40)
    if (match(r, /^(=|[ \t]+|["'][ \t\n]*,[ \t\n]*["'])/)) r = substr(r, RLENGTH + 1)
    else fail("--cov-fail-under is not followed by a plain decimal literal")
    if (!match(r, /^[0-9]+([.][0-9]+)?/) || !flag_end_ok(substr(r, RLENGTH + 1, 1))) fail("--cov-fail-under is not a plain decimal literal")
    emit("min", "pytest-cov-fail-under", substr(r, 1, RLENGTH)); seen = 1
  }
  if (!seen && CFU != "") emit("min", "pytest-cov-fail-under", CFU)
  from = 1
  while (find("(^|[^A-Za-z0-9_-])--no-cov([^A-Za-z0-9_-]|$)", from)) { emit("set", "pytest-flag", "--no-cov"); from = MS + ML }
  from = 1
  while (find("--cov-config", from)) { from = MS + ML; emit("set", "pytest-flag", "--cov-config" tok(from)) }
  from = 1
  while (find("(^|[^A-Za-z0-9_-])-p([ \t]|[\"'][ \t\n]*,[ \t\n]*[\"'])?no:(cov|pytest_cov)", from)) { emit("set", "pytest-flag", "-p no:cov"); from = MS + ML }
  from = 1
  while (find("(^|[^A-Za-z0-9_-])(-c|--config-file)([ =\t]|[\"'][ \t\n]*,[ \t\n]*[\"'])", from)) { emit("set", "pytest-flag", "config-file"); from = MS + ML }
}

# Flags that change what a test script measures or which config it reads; each exact word is a fact, so a flag the merge base already had stays allowed and a new one is a finding.
function script_flags(name, s,   nw, W, i, w, opt, hasv) {
  if (s ~ /\\u/) fail("script " name " holds a \\u escape, which hides what it runs")
  hasv = (s ~ /(^|[^A-Za-z0-9_-])vitest([^A-Za-z0-9_-]|$)/)
  nw = split(s, W, /[ \t]+/)
  for (i = 1; i <= nw; i++) {
    w = W[i]; gsub(/^[\\"'(]+/, "", w); gsub(/[\\"');&|]+$/, "", w)
    if (w == "--coverage") emit("req", "coverage-flag", name)
    else if (w ~ /^--coverage=/) { if (w !~ /^--coverage=(true|1)$/) emit("set", "script-flag", name ": " w) }
    else if (w ~ /^--coverage[.]/) {
      opt = substr(w, 12); sub(/=.*$/, "", opt)
      if (opt !~ /^(reporter|reportsDirectory|provider|clean|cleanOnRerun|reportOnFailure|skipFull)$/) emit("set", "script-flag", name ": " w)
    }
    else if (w == "--no-coverage" || w ~ /^--(pass[W]ithNoTests|pass-with-no-tests)(=|$)/) emit("set", "script-flag", name ": " w)
    else if (hasv && (w == "--config" || w == "-c" || w == "--workspace" || w == "--root")) emit("set", "script-flag", name ": " w " " W[i + 1])
    else if (hasv && w ~ /^--(config|workspace|root)=/) emit("set", "script-flag", name ": " w)
  }
}

# Scripts the gates run: a test, coverage, lint, type-check, build, check, verify, ci, format or audit word in the name, with a pre or post prefix ignored.
function gate_script(name,   n, parts, i, t) {
  n = split(tolower(name), parts, /[:._\/-]+/)
  for (i = 1; i <= n; i++) {
    t = parts[i]
    if (t ~ /^(prepare|prepublish|prepack|postinstall|preinstall)$/) return 1
    sub(/^(pre|post)/, "", t)
    if (t ~ /^(install|test|tests|coverage|cov|lint|eslint|ruff|typecheck|tsc|types|build|check|verify|ci|format|fmt|audit|e2e|mutation|mutate|dup|cpd|jscpd|secrets|scan|sonar|validate|gate|gates|pyright|mypy|vitest|pytest|knip)$/) return 1
  }
  return 0
}

# A script's words with the known-safe ones dropped; any other difference from the merge base is a finding.
function wl_norm(s,   nw, W, i, w, out, skip) {
  nw = split(s, W, /[ \t]+/); out = ""; skip = 0
  for (i = 1; i <= nw; i++) {
    w = W[i]; gsub(/^[\\"'(]+/, "", w); gsub(/[\\"');]+$/, "", w)
    if (w == "") continue
    if (skip) { skip = 0; if (w !~ /^-/ && W[i] !~ /^[;&|<>]/) continue }
    if (w ~ /^(--reporter|--coverage[.]reporter|--outputFile)$/) { skip = 1; continue }
    if (w ~ /^--(reporter|coverage[.]reporter|coverage[.]reportsDirectory|outputFile)=/ || w == "--silent" || w == "--color" || w == "--no-color") continue
    out = out (out == "" ? "" : " ") w
  }
  return out
}

function scripts_walk(p,   n, j, ch, name, c, s) {
  n = length(T)
  if (substr(T, p, 1) != "{") fail("scripts is not an object literal")
  p++
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    c = substr(T, p, 1)
    if (c == "}") return
    if (c != "\"") fail("a scripts entry has no quoted name")
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    name = substr(T, p + 1, j - p - 1); p = j + 1
    if (name ~ /\\/) fail("script name with an escape sequence: " name)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (substr(T, p, 1) != "\"") fail("script " name " is not a string")
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    s = substr(T, p + 1, j - p - 1); p = j + 1
    if (CMDS != "") { if (gate_script(name)) print s; continue }
    script_flags(name, s)
    emit("scr", name, "")
    if (gate_script(name)) emit("wl", name, wl_norm(s))
  }
  fail("unterminated scripts object")
}

function do_pkgjson(   p, n, j, ch, key, v) {
  json_dups()
  n = length(T); p = index(T, "{") + 1
  if (p <= 1) fail("package.json is not a JSON object")
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") break
    j = p + 1
    while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
    key = substr(T, p + 1, j - p - 1); p = j + 1
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (key == "scripts") scripts_walk(p)
    v = vtext(p); p = VEND
  }
}

function jstr_end(p,   j, ch, n) {
  n = length(T); j = p + 1
  while (j <= n) { ch = substr(T, j, 1); if (ch == "\\") { j += 2; continue }; if (ch == "\"") break; j++ }
  return j
}

function ts_strict(k) {
  return k ~ /^(strict|noImplicitAny|strictNullChecks|strictFunctionTypes|strictBindCallApply|strictPropertyInitialization|noImplicitThis|alwaysStrict|useUnknownInCatchVariables|noUncheckedIndexedAccess|exactOptionalPropertyTypes|noImplicitReturns|noFallthroughCasesInSwitch|noUnusedLocals|noUnusedParameters|noImplicitOverride|checkJs)$/
}

function ts_options(p,   n, j, key, v) {
  n = length(T)
  if (substr(T, p, 1) != "{") fail("compilerOptions is not an object literal")
  p++
  while (p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) == "}") return
    if (substr(T, p, 1) != "\"") fail("a compilerOptions entry has no quoted name")
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    if (key ~ /\\/) fail("compiler option name with an escape sequence: " key)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    v = vtext(p); p = VEND
    if (ts_strict(key)) {
      if (v == "true") emit("flag", key, 1)
      else if (v == "false") emit("flag", key, 0)
      else fail("compiler option " key " is not true or false: " v)
    }
  }
  fail("unterminated compilerOptions")
}

function do_tsconfig(   p, n, j, key, v) {
  n = length(T); p = index(T, "{") + 1
  if (p <= 1) fail("tsconfig is not a JSON object")
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") { if (substr(T, p, 1) != "}") fail("a key is not a quoted name, so the rest of the file is unread: " substr(T, p, 20)); break }
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    if (key ~ /\\/) fail("tsconfig key with an escape sequence: " key)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    if (key == "compilerOptions") ts_options(p)
    else if (key == "extends") emit("cfg", "extends", vtext(p))
    else if (key == "exclude") strict_array(p, "set", "exclude")
    else if (key == "include" || key == "files") {
      strict_array(p, "req", key)
      if (key == "files") { v = vtext(p); gsub(/""|''|``/, "", v); if (v ~ /^\[[ \t\n,]*\]$/) emit("set", "files", "empty") }
    }
    v = vtext(p); p = VEND
  }
  if (p > n) fail("the top-level object is not closed")
}

function sev_of(v) {
  gsub(/^"|"$/, "", v)
  if (v == "none" || v == "false") return 0
  if (v == "information" || v == "warning") return 1
  if (v == "error" || v == "true") return 2
  return -1
}

function do_pyright(   p, n, j, key, v, m, sv, mode) {
  n = length(T); p = index(T, "{") + 1; mode = 2
  if (p <= 1) fail("pyrightconfig is not a JSON object")
  while (p > 1 && p <= n) {
    while (p <= n && substr(T, p, 1) ~ /[ \t\n,]/) p++
    if (substr(T, p, 1) != "\"") { if (substr(T, p, 1) != "}") fail("a key is not a quoted name, so the rest of the file is unread: " substr(T, p, 20)); break }
    j = jstr_end(p); key = substr(T, p + 1, j - p - 1); p = j + 1
    if (key ~ /\\/) fail("pyrightconfig key with an escape sequence: " key)
    while (p <= n && substr(T, p, 1) ~ /[ \t\n:]/) p++
    v = vtext(p)
    if (key == "typeCheckingMode") {
      m = v; gsub(/^"|"$/, "", m)
      if (m == "off") mode = 0; else if (m == "basic") mode = 1; else if (m == "standard") mode = 2; else if (m == "strict") mode = 3
      else fail("typeCheckingMode is not a plain mode name: " v)
    } else if (key ~ /^report[A-Za-z]+$/) {
      sv = sev_of(v)
      if (sv < 0) fail(key " is not a plain severity: " v)
      emit("sev", key, sv)
    } else if (key == "ignore" || key == "exclude") strict_array(p, "set", key)
    else if (key == "include") { strict_array(p, "req", "pyright-include"); strict_array(p, "set", "pyright-include-added") }
    else if (key == "strict") strict_array(p, "req", "pyright-strict")
    else if (key !~ /^(venvPath|venv|pythonVersion|pythonPlatform|extraPaths|stubPath|typeshedPath|verboseOutput)$/) emit("cfg", key, v)
    p = VEND
  }
  if (p > n) fail("the top-level object is not closed")
  emit("min", "pyright-mode", mode)
  emit("flag", "typeCheckingMode", (mode >= 2) ? 1 : 0)
}

function do_gitleaks(   n) {
  toml_lines()
  n = 0; for (s in SECTS) n++
  if (n == 0 && !find("useDefault", 1)) fail("no section or useDefault found")
}

function do_budget() {
  if (!find("TEST_BUDGET_MAX_RATIO-[0-9]+([.][0-9]+)?[}]", 1)) fail("no TEST_BUDGET_MAX_RATIO default found")
  emit("max", "test-budget-ratio", num_in(substr(T, MS + 21, ML - 21)))
}

function do_hosts(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "" || line ~ /^#/) continue
    emit("set", "registry-host", tolower(line))
  }
}

# Licence allow-list, licence exceptions and change-size exclude list: each non-comment line is one set member, compared exactly, so a new line is a finding.
function do_lines(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "" || line ~ /^#/) continue
    emit("set", "list-line", line)
  }
}

# Bundle budget: the max_gzip_kb value may not rise; a file without one valid line is unreadable and fails closed.
function do_bundle(   i, n, L, line, v, seen) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    if (index(L[i], "\r")) fail("carriage return in .claude/bundle-budget.txt (line " i "): save it with LF line endings")
    line = L[i]; sub(/#.*$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "") continue
    if (line !~ /^max_gzip_kb[ \t]+[0-9]+$/) fail("bundle-budget.txt line " i " is not 'max_gzip_kb <whole number>'")
    if (seen) fail("bundle-budget.txt has more than one max_gzip_kb line")
    v = line; sub(/^max_gzip_kb[ \t]+/, "", v); seen = 1
    emit("max", "bundle-max-gzip-kb", v + 0)
  }
  if (!seen) fail("bundle-budget.txt has no max_gzip_kb line")
}

function yes(v) { return v ~ /^[Tt][Rr][Uu][Ee]$/ }
function no(v) { return v ~ /^[Ff][Aa][Ll][Ss][Ee]$/ }
function norm_yaml(line) {
  sub(/\r$/, "", line)
  sub(/[ \t]+#.*$/, "", line)
  if (line ~ /^["'][A-Za-z]+["'][ \t]*:/) { sub(/^["']/, "", line); sub(/["'][ \t]*:/, ":", line) }
  return line
}
# strictDepBuilds, ignoreScripts and blockExoticSubdeps are safe only as the plain literal true at column 0. The weak literal false is a fact; any other value, and any other spelling or place of the key (nested, flow style, spaced colon), cannot be judged and fails closed.
function pnpm_switch(line,   k, v) {
  match(line, /(strictDepBuilds|ignoreScripts|blockExoticSubdeps)/); k = substr(line, RSTART, RLENGTH)
  if (line !~ ("^" k ":[ \t]*[^ \t]")) fail("pnpm-workspace.yaml has " k " in a form the reader cannot judge (nested, flow style, quoted with a space, or with no value): " substr(line, 1, 60))
  v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v)
  if (yes(v)) return
  if (no(v)) { emit("set", k, "false"); return }
  fail("pnpm-workspace.yaml " k " is not the plain literal true or false: " v)
}
function do_pnpmws(   i, n, L, line, v, inbuilds, inlist) {
  n = split(T, L, "\n"); inbuilds = 0; inlist = ""
  for (i = 1; i <= n; i++) {
    if (L[i] ~ /^[ \t]*#/) continue
    if (L[i] ~ /^[ \t]*([-][ \t]+)?["'][^"']*[\\][^"']*["'][ \t]*:/) fail("pnpm-workspace.yaml has a quoted key with a backslash, which can hide a switch key behind an escape and cannot be read: " substr(L[i], 1, 60))
    line = norm_yaml(L[i])
    if (line ~ /(strictDepBuilds|ignoreScripts|blockExoticSubdeps)/) { pnpm_switch(line); continue }
    if (line ~ /^[^ \t#-]/) { inbuilds = (line ~ /^allowBuilds:/); inlist = ""; if (line ~ /^(onlyBuiltDependencies|minimumReleaseAgeExclude|neverBuiltDependencies):/) { inlist = line; sub(/:.*$/, "", inlist) } }
    if (inlist != "" && line ~ /^[ \t]*-[ \t]/) { v = line; sub(/^[ \t]*-[ \t]+/, "", v); gsub(/^[ \t'"'"'"]+|[ \t'"'"'"]+$/, "", v); if (inlist != "neverBuiltDependencies") emit("set", inlist, v); continue }
    if (line ~ /^minimumReleaseAge:/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (!plain_num(v)) fail("minimumReleaseAge is not a plain number"); emit("min", "minimumReleaseAge", v) }
    else if (line ~ /^minimumReleaseAgeExclude:/) emit("set", "minimumReleaseAgeExclude", "present")
    else if (line ~ /^dangerouslyAllowAllBuilds:/) { v = line; sub(/^[^:]*:[ \t]*/, "", v); gsub(/^["']|["']$/, "", v); if (yes(v)) emit("set", "dangerouslyAllowAllBuilds", "true") }
    else if (inbuilds && line ~ /^[ \t]+[^ \t].*:[ \t]*["']?[Tt][Rr][Uu][Ee]["']?[ \t]*$/) { v = line; sub(/:[ \t]*["']?[Tt][Rr][Uu][Ee]["']?[ \t]*$/, "", v); gsub(/^[ \t'"'"'"]+|[ \t'"'"'"]+$/, "", v); emit("set", "allowBuilds", v) }
  }
}

function do_dependabot(   i, n, L, line, v) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = norm_yaml(L[i])
    if (match(line, /default-days:[ \t]*["']?[0-9]+/)) {
      v = substr(line, RSTART, RLENGTH); sub(/^[^:]*:[ \t]*["']?/, "", v)
      emit("min", "dependabot-cooldown", v)
    }
  }
}

# ignore-scripts is safe only as true; false is a fact. dangerously-allow-all-builds is safe only as false or absent; true is a fact. Blanks are stripped and one matching quote pair around the key or around the value is removed; any other value (a quote anywhere else included), or the key with no value, cannot be judged and fails closed.
function unquote(x) {
  if (length(x) >= 2 && (x ~ /^".*"$/ || x ~ /^'.*'$/)) return substr(x, 2, length(x) - 2)
  return x
}
function npmrc_switch(k, v, safe, weak) {
  if (v == safe) return
  if (v == weak) { emit("set", "npmrc", k "=" weak); return }
  fail(".npmrc " k " is not the plain literal true or false: " v)
}
function do_npmrc(   i, n, L, line, k, v) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; sub(/\r$/, "", line); line = tolower(line); gsub(/[ \t]+/, "", line)
    if (line ~ /^[#;]/) continue
    k = line; sub(/=.*$/, "", k); k = unquote(k)
    if (k == "ignore-scripts" || k == "dangerously-allow-all-builds") {
      if (line !~ /=/) fail(".npmrc has " k " with no value: " substr(line, 1, 60))
      v = line; sub(/^[^=]*=/, "", v); v = unquote(v)
      if (k == "ignore-scripts") npmrc_switch(k, v, "true", "false")
      else npmrc_switch(k, v, "false", "true")
    }
    else if (line ~ /^(@[^:]+:)?registry=/) emit("set", "npmrc-registry", line)
  }
}

function do_hadolint(   i, n, L, line) {
  n = split(T, L, "\n")
  for (i = 1; i <= n; i++) {
    line = L[i]; sub(/\r$/, "", line); gsub(/^[ \t]+|[ \t]+$/, "", line)
    if (line == "" || line ~ /^#/) continue
    emit("set", "hadolint", line)
  }
}

function do_gates(   i, nl, n, line, f, c) {
  n = split(T, GL, "\n"); c = 0
  for (i = 1; i <= n; i++) {
    line = GL[i]
    if (line ~ /^[ \t]*(#|$)/) continue
    nl = split(line, f, "|")
    if (nl != 3) fail("gate line needs three | separated fields: " line)
    emit("req", "gate", f[1]); c++
    if (f[2] != "-") emit("req", "gate-in-lefthook", f[1])
    if (f[3] != "-") emit("req", "gate-in-ci", f[1])
  }
  if (!c) fail("no gate listed")
}

function do_ci(   i, n, from, L) {
  n = split(T, L, "\n"); T2 = ""
  for (i = 1; i <= n; i++) if (L[i] !~ /^[ \t]*#/) T2 = T2 L[i] "\n"
  T = T2; from = 1
  while (find("--fail-under[= ]+[0-9]+([.][0-9]+)?", from)) {
    if (!flag_end_ok(substr(T, MS + ML, 1))) fail("--fail-under is not a plain decimal literal")
    emit("min", "diff-cover-fail-under", num_in(substr(T, MS + 12, ML - 12))); from = MS + ML
  }
}

{ T = T $0 "\n" }
END {
  if (ERRSET) exit 3
  MODE = K; TOML = (K == "pyproject" || K == "gitleaks"); T0 = T
  if (K == "jscpd") { T = clean(T, "plain"); do_jscpd() }
  else if (K == "eslint") { T = clean(T, "js"); do_eslint() }
  else if (K == "eslintimport") { T = clean(T, "js"); do_eslint_import() }
  else if (K == "vitest") { T = clean(T, "js"); do_vitest() }
  else if (K == "pyproject") { T = clean(T, "toml"); do_pyproject() }
  else if (K == "coveragerc") do_coveragerc()
  else if (K == "gitleaks") { T = clean(T, "toml"); do_gitleaks() }
  else if (K == "pkgjson") do_pkgjson()
  else if (K == "tsconfig") { T = clean(T, "js"); do_tsconfig() }
  else if (K == "pyright") { T = clean(T, "js"); do_pyright() }
  else if (K == "budget") do_budget()
  else if (K == "gates") do_gates()
  else if (K == "hosts") do_hosts()
  else if (K == "lines") do_lines()
  else if (K == "bundle") do_bundle()
  else if (K == "pnpmws") do_pnpmws()
  else if (K == "dependabot") do_dependabot()
  else if (K == "npmrc") do_npmrc()
  else if (K == "hadolint") do_hadolint()
  else if (K == "ci") do_ci()
  if (ERRSET) exit 3
}
AWK
  cat > "$1/compare.awk" <<'AWK'
BEGIN {
  FS = "\t"; sevname[0] = "off"; sevname[1] = "warn"; sevname[2] = "error"
  # SEEDFILE (an adopted project only): the seeded facts of the kind, to hold the two edits adopt-install steps 7 and 8b prescribe to their exact form.
  if (SEEDFILE != "") {
    while ((getline sl < SEEDFILE) > 0) {
      split(sl, sp, "\t")
      if (sp[1] == "wl") swl[sp[2]] = sp[3]
      else if (sp[1] == "set" && sp[2] == "local-import" && sp[3] == "./layers.config.mjs") sloc = 1
    }
    close(SEEDFILE)
  }
}
# Adopt-install step 7: the seeded check or test:ci line, then " && pnpm run <name>:project", where the project's own old line moved unchanged to <name>:project. Any other change is judged as a change.
function adopt_chain(k) {
  return (SEEDFILE != "" && (k == "check" || k == "test:ci") && (k in swl) && hwl[k] == swl[k] " && pnpm run " k ":project" && (k ":project") in hwl && hwl[k ":project"] == bwl[k])
}
function label(kind, v) { return (kind == "sev") ? sevname[v] : v }
function script_at_base(v,   s) {
  for (s in bscr) if (index(v, s ": ") == 1) return 1
  return 0
}
function nm(key,   i) { i = index(key, "#"); return i ? substr(key, 1, i - 1) : key }
function stronger(kind, a, b) { return (kind == "max") ? (a + 0 < b + 0) : (a + 0 > b + 0) }
{
  k = $1 SUBSEP $2
  if (FILENAME == ARGV[1]) {
    if ($1 == "set") bset[k SUBSEP $3] = 1
    else if ($1 == "req") breq[k SUBSEP $3] = 1
    else if ($1 == "cfg") { bcfg[$2] = $3; split($2, tb, "|"); btab[tb[1]] = 1 }
    else if ($1 == "wl") bwl[$2] = $3
    else if ($1 == "scr") bscr[$2] = 1
    else if ($1 == "flag") { if (!($2 in bflag) || $3 + 0 < bflag[$2] + 0) bflag[$2] = $3 }
    else {
      if (!(k in bagg)) { bagg[k] = $3; order[++no] = k }
      else if (($1 == "max" && $3 + 0 > bagg[k] + 0) || ($1 != "max" && $3 + 0 < bagg[k] + 0)) bagg[k] = $3
      n = nm($2)
      if ($1 == "sev" && (!(n in bsevmax) || $3 + 0 > bsevmax[n] + 0)) bsevmax[n] = $3
      if ($1 == "max" && (!(n in blim) || $3 + 0 < blim[n] + 0)) blim[n] = $3
    }
  } else {
    if ($1 == "set") { if (!((k SUBSEP $3) in hset) && !((k SUBSEP $3) in bset)) hnew[++nn] = k SUBSEP $3; hset[k SUBSEP $3] = 1 }
    else if ($1 == "req") hreq[k SUBSEP $3] = 1
    else if ($1 == "cfg") hcfg[$2] = $3
    else if ($1 == "wl") hwl[$2] = $3
    else if ($1 == "scr") { }
    else if ($1 == "flag") { if (!($2 in hflag) || $3 + 0 < hflag[$2] + 0) hflag[$2] = $3 }
    else if (!(k in hagg)) { hagg[k] = $3; horder[++nh] = k }
    else if (($1 == "max" && $3 + 0 > hagg[k] + 0) || ($1 != "max" && $3 + 0 < hagg[k] + 0)) hagg[k] = $3
  }
}
END {
  bad = 0
  for (i = 1; i <= no; i++) {
    k = order[i]; split(k, p, SUBSEP)
    if (!(k in hagg)) { printf "WEAKENED %s: %s %s was %s, now removed\n", F, p[1], p[2], label(p[1], bagg[k]); bad = 1 }
    else if (p[1] == "max" && hagg[k] + 0 > bagg[k] + 0) { printf "WEAKENED %s: limit %s was %s%s, now %s\n", F, p[2], bagg[k], (SEEDED + 0 ? " (seeded default)" : ""), hagg[k]; bad = 1 }
    else if (p[1] != "max" && hagg[k] + 0 < bagg[k] + 0) {
      printf "WEAKENED %s: %s %s was %s, now %s\n", F, (p[1] == "sev" ? "lint rule" : "threshold"), p[2], label(p[1], bagg[k]), label(p[1], hagg[k]); bad = 1
    }
  }
  for (i = 1; i <= nh; i++) {
    k = horder[i]
    if (k in bagg) continue
    split(k, p, SUBSEP); n = nm(p[2])
    if (p[1] == "sev" && hagg[k] + 0 == 0) { printf "WEAKENED %s: lint rule %s is off in a block the merge base did not have\n", F, p[2]; bad = 1 }
    else if (p[1] == "sev" && (n in bsevmax) && hagg[k] + 0 < bsevmax[n] + 0) { printf "WEAKENED %s: lint rule %s is %s in a new block, below %s at the merge base\n", F, p[2], label("sev", hagg[k]), label("sev", bsevmax[n]); bad = 1 }
    else if (p[1] == "max" && p[2] ~ /[.]limit/ && (n in blim) && hagg[k] + 0 > blim[n] + 0) { printf "WEAKENED %s: limit %s is %s in a new block, above %s at the merge base\n", F, p[2], hagg[k], blim[n]; bad = 1 }
  }
  if (!NEWFILE) for (i = 1; i <= nn; i++) { split(hnew[i], p, SUBSEP); if (p[2] == "script-flag" && p[3] ~ /: (--config|-c|--workspace|--root)([ =]|$)/ && !script_at_base(p[3])) continue; if (p[2] == "local-import" && sloc && LAYERS_OK + 0 && p[3] == "./layers.config.mjs" && (("req" SUBSEP "entry" SUBSEP "...layers") in hreq)) continue; if (p[2] == "local-import") printf "WEAKENED %s: new local import '%s' (rules it carries are not read here; only a file the merge base already had is judged)\n", F, p[3]; else printf "WEAKENED %s: new ignore or exclude in %s was absent, now '%s'\n", F, p[2], p[3]; bad = 1 }
  for (k in hwl) if (!(k in bwl) && k ~ /^(prepare|prepublish|prepack|install|preinstall|postinstall)$/) { printf "WEAKENED %s: new install-time script %s (it runs on every install and can skip the gates; a gate script may only change by the known-safe words in the gate-ratchet.sh header)\n", F, k; bad = 1 }
  for (k in bwl) {
    if (!(k in hwl)) { printf "WEAKENED %s: script %s was '%s', now removed (a gate script may only change by the known-safe words in the gate-ratchet.sh header)\n", F, k, bwl[k]; bad = 1 }
    else if (hwl[k] != bwl[k] && !adopt_chain(k)) { printf "WEAKENED %s: script %s was '%s', now '%s' (a gate script may only change by the known-safe words in the gate-ratchet.sh header)\n", F, k, bwl[k], hwl[k]; bad = 1 }
  }
  for (k in bflag) {
    if (bflag[k] + 0 != 1) continue
    if (!(k in hflag)) { printf "WEAKENED %s: strictness option %s was on, now removed\n", F, k; bad = 1 }
    else if (hflag[k] + 0 == 0) { printf "WEAKENED %s: strictness option %s was on, now off\n", F, k; bad = 1 }
  }
  for (k in hflag) if (hflag[k] + 0 == 0 && !(k in bflag)) { printf "WEAKENED %s: strictness option %s is off in a setting the merge base did not have\n", F, k; bad = 1 }
  for (k in bcfg) {
    if (!(k in hcfg)) { printf "WEAKENED %s: setting %s was '%s', now removed (a setting the checker does not know must stay as it was)\n", F, k, bcfg[k]; bad = 1 }
    else if (hcfg[k] != bcfg[k]) { printf "WEAKENED %s: setting %s was '%s', now '%s' (a setting the checker does not know must stay as it was)\n", F, k, bcfg[k], hcfg[k]; bad = 1 }
  }
  if (!NEWFILE) for (k in hcfg) if (!(k in bcfg)) { split(k, tb, "|"); if (NEWTABLES + 0 && index(k, "|") && tb[1] ~ /^tool[.]mypy([.]|$)/ && !(tb[1] in btab)) continue; printf "WEAKENED %s: new setting %s = '%s' (a setting the checker does not know must stay as it was)\n", F, k, hcfg[k]; bad = 1 }
  for (k in breq) if (!(k in hreq) && !NEWFILE) { split(k, p, SUBSEP); printf "WEAKENED %s: required %s '%s' was present, now removed\n", F, p[2], p[3]; bad = 1 }
  exit bad
}
AWK
}
