"""Reader for check-comments.sh: path<TAB>ranges on stdin, findings on stdout; limits in the driver header."""
import ast
import io
import re
import sys
import tokenize

LICENCE = re.compile(r"(Copyright|\(c\)|SPDX-License-Identifier:|Licensed under|Permission is hereby|Redistribution and use|This Source Code Form|The MIT License|Apache License)")
DIRECTIVE = re.compile(r"(noqa|ruff:|type:|pyright:|pragma:|fmt:|pylint:|isort:|mypy:|nosec|gitleaks:allow|-\*-|coding[:=]|!)")
SUPPRESS = re.compile(r"(noqa|ruff: *noqa|type: *ignore|pyright: *ignore|pylint: *disable|nosec|pragma: *no (cover|branch)|gitleaks:allow)")
REASON = re.compile(r"(?:\s--\s+|\s#\s*)(\S.*)$")
ASIDE = re.compile(r"(^|\s)\([^()]*\S[^()]*\)")
SECTION = re.compile(r"(Args|Arguments|Parameters|Returns?|Yields?|Raises?|Attributes|Examples?|Notes?|See Also):\s*$")
SKIP = (tokenize.NL, tokenize.NEWLINE, tokenize.INDENT, tokenize.DEDENT, tokenize.ENCODING, tokenize.ENDMARKER, tokenize.COMMENT)
MAX_LICENCE_LINES = 40
FIX = "Fix: move it on its own line directly above a top-level def or class, or delete it."


def die(msg):
    sys.stderr.write("check-comments: %s\n" % msg)
    sys.exit(2)


def limits(argv):
    names = {"--max": "max", "--max-line": "max_line", "--max-reason": "max_reason"}
    opt = {v: int(argv[argv.index(k) + 1]) for k, v in names.items() if k in argv}
    if len(opt) != 3 or min(opt.values()) < 1:
        die("internal: --max, --max-line and --max-reason must be positive numbers")
    return opt


def changed_set(spec):
    if spec == "all":
        return lambda n: True
    s = set()
    for r in spec.split(","):
        a, b = r.split("-")
        s.update(range(int(a), int(b) + 1))
    return lambda n: n in s


def docstring_lines(text):
    """Counts the prose lines of a docstring: blank lines and the entries under a section header are left out."""
    count, in_section = 0, False
    for ln in text.split("\n"):
        if not ln.strip():
            in_section = False
        elif SECTION.fullmatch(ln.strip()):
            in_section = True
        elif not in_section:
            count += 1
    return count


def judge(path, spec, opt, out):
    try:
        with open(path, "rb") as fh:
            source = fh.read().decode("utf-8-sig")
        tree = ast.parse(source, path)
        tokens = list(tokenize.generate_tokens(io.StringIO(source).readline))
    except OSError as exc:
        die("cannot read %s: %s" % (path, exc))
    except (SyntaxError, tokenize.TokenError, ValueError) as exc:
        out.append((path, 1, "%s:1: comments/parse: file does not parse with Python %s (%s), so its comments cannot be judged. Fix: repair the syntax error." % (path, sys.version.split()[0], exc)))
        return
    changed = changed_set(spec)

    def flag(line, rule, msg):
        out.append((path, line, "%s:%d: comments/%s: %s" % (path, line, rule, msg)))

    code = {}
    for t in tokens:
        if t.type not in SKIP:
            code.setdefault(t.start[0], t.start[1])
    first = min(code) if code else None
    tops = {min([n.lineno] + [d.lineno for d in n.decorator_list]) for n in tree.body if isinstance(n, (ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef))}
    chains = []
    for t in tokens:
        if t.type != tokenize.COMMENT or (t.start[0] == 1 and t.string.startswith("#!")):
            continue
        it = {"line": t.start[0], "col": t.start[1], "text": t.string[1:].strip()}
        it["dir"] = bool(DIRECTIVE.match(it["text"]))
        if it["dir"] and changed(it["line"]) and SUPPRESS.match(it["text"]):
            m = REASON.search(it["text"])
            if not m or len([w for w in m.group(1).split() if re.search("[A-Za-z]", w)]) < 3:
                flag(it["line"], "directive", "suppressing directive without a reason. Fix: add ` -- reason` (after type: ignore and pyright: ignore: `  # reason`) of at least three words.")
            elif len(m.group(1)) > opt["max_reason"]:
                flag(it["line"], "length", "directive reason is %d characters, limit %d. Fix: shorten the reason." % (len(m.group(1)), opt["max_reason"]))
        if it["line"] in code and code[it["line"]] < it["col"]:
            if not it["dir"] and it["text"] and changed(it["line"]):
                flag(it["line"], "trailing", "comment shares a line with code. Fix: move it on its own line above the def or class it explains, or delete it.")
        elif chains and chains[-1][-1]["line"] == it["line"] - 1:
            chains[-1].append(it)
        else:
            chains.append([it])
    top_count = top_chains = top_line = 0
    top_changed = False
    for chain in chains:
        prose = [it for it in chain if it["text"] and not it["dir"]]
        if not prose:
            continue
        top = first is None or chain[0]["line"] < first
        touched = any(changed(it["line"]) for it in chain)
        if top and LICENCE.match(prose[0]["text"]) and len(prose) <= MAX_LICENCE_LINES:
            continue
        if touched and not top and not (chain[0]["col"] == 0 and chain[-1]["line"] + 1 in tops):
            flag(chain[0]["line"], "placement", "comment is not in the top-of-file block or directly above a top-level def or class. " + FIX)
        if touched and len(prose) > opt["max"]:
            flag(prose[0]["line"], "length", "comment block is %d lines, limit %d. Fix: cut it." % (len(prose), opt["max"]))
        if top:
            top_chains += 1
            top_count += len(prose)
            top_line = top_line or prose[0]["line"]
            top_changed = top_changed or touched
        joined = " ".join(it["text"] for it in prose)
        if touched and re.match(r"[(\[{]", joined) and re.search(r"[)\]}]$", joined):
            flag(prose[0]["line"], "bracketed", "comment is wholly in brackets. Fix: write a plain sentence.")
            continue
        for it in prose:
            if changed(it["line"]) and ASIDE.search(it["text"]):
                flag(it["line"], "aside", "parenthetical aside in a comment. Fix: make it a plain sentence, or delete it.")
            if changed(it["line"]) and len(it["text"]) > opt["max_line"]:
                flag(it["line"], "length", "comment line is %d characters, limit %d. Fix: cut it." % (len(it["text"]), opt["max_line"]))
    if top_chains > 1 and top_count > opt["max"] and top_changed:
        flag(top_line, "length", "comments before the first code total %d lines, limit %d. Fix: cut them; only a licence header is exempt." % (top_count, opt["max"]))
    for node in ast.walk(tree):
        if not isinstance(node, (ast.Module, ast.FunctionDef, ast.AsyncFunctionDef, ast.ClassDef)) or not node.body:
            continue
        doc = node.body[0]
        if not (isinstance(doc, ast.Expr) and isinstance(doc.value, ast.Constant) and isinstance(doc.value.value, str)):
            continue
        if not any(changed(n) for n in range(doc.lineno, doc.end_lineno + 1)):
            continue
        prose = docstring_lines(doc.value.value)
        if node is not tree and node not in tree.body:
            flag(doc.lineno, "placement", "docstring is not at top level: only the module and a top-level def or class may have one. Fix: delete it, or move the note above the top-level def or class.")
        elif prose > opt["max"]:
            flag(doc.lineno, "length", "docstring is %d prose lines, limit %d. Fix: cut it; section entries such as Args do not count." % (prose, opt["max"]))


def main():
    opt = limits(sys.argv[1:])
    out = []
    for spec in sys.stdin.read().split("\n"):
        if spec:
            path, _, ranges = spec.rpartition("\t")
            judge(path, ranges, opt, out)
    for _, _, line in sorted(out):
        sys.stdout.write(line + "\n")
    sys.exit(1 if out else 0)


main()
