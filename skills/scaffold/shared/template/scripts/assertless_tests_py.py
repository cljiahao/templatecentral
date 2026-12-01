"""Helper of check-duplicate-tests.sh: prints a FAIL line for each pytest or unittest test with no accepted assertion evidence."""
import ast
import os
import sys
import tokenize

FUNCS = (ast.FunctionDef, ast.AsyncFunctionDef)
SCOPES = FUNCS + (ast.Lambda, ast.ClassDef)
DYNAMIC = (ast.Name, ast.Attribute, ast.Call, ast.Subscript, ast.Await, ast.NamedExpr, ast.Yield, ast.YieldFrom)
ENDS = (ast.Return, ast.Raise, ast.Break, ast.Continue)
RAISES = ("raises", "warns", "deprecated_call")
MATCH_CASE = getattr(ast, "match_case", ast.ExceptHandler)
VERSION = sys.version.split()[0]


def die(message):
    sys.stderr.write("check-duplicate-tests: %s\n" % message)
    sys.exit(2)


class Module:
    def __init__(self, rel, text):
        self.rel = rel
        try:
            self.tree = ast.parse(text, filename=rel)
        except (SyntaxError, ValueError) as err:
            die(
                "%s: does not parse under Python %s (%s); repair the syntax error, "
                "or put a newer python3 first on the path" % (rel, VERSION, err)
            )
        self.mods = {"pytest"}
        self.names = {}
        read_imports(self)
        self.defs = {n.name: n for n in self.tree.body if isinstance(n, FUNCS)}


class Ctx:
    def __init__(self, module, helpers, methods):
        self.module = module
        self.helpers = helpers
        self.methods = methods


def read_imports(module):
    for node in ast.walk(module.tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                if alias.name == "pytest":
                    module.mods.add(alias.asname or "pytest")
        elif isinstance(node, ast.ImportFrom) and node.module == "pytest" and node.level == 0:
            for alias in node.names:
                module.names[alias.asname or alias.name] = alias.name


def iter_nodes(node):
    stack = [node]
    while stack:
        cur = stack.pop()
        if isinstance(cur, SCOPES):
            continue
        yield cur
        stack.extend(ast.iter_child_nodes(cur))


def has_dynamic(node):
    return any(isinstance(n, DYNAMIC) for n in iter_nodes(node))


def truth(node):
    """True or False when the expression is a constant with a known truth value, else None."""
    if isinstance(node, ast.Constant):
        return bool(node.value)
    if isinstance(node, (ast.Tuple, ast.List, ast.Set)):
        return bool(node.elts)
    if isinstance(node, ast.Dict):
        return bool(node.keys)
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.Not):
        inner = truth(node.operand)
        return None if inner is None else not inner
    return None


def trivial(test):
    if not has_dynamic(test) or truth(test) is True:
        return True
    return isinstance(test, ast.BoolOp) and isinstance(test.op, ast.Or) and any(truth(v) is True for v in test.values)


def is_pytest_ref(node, ctx, names):
    if isinstance(node, ast.Attribute):
        return isinstance(node.value, ast.Name) and node.value.id in ctx.module.mods and node.attr in names
    return isinstance(node, ast.Name) and ctx.module.names.get(node.id) in names


def attr_call_has(call, fn, ctx):
    if fn.attr.startswith("assert_"):
        return True
    if not (isinstance(fn.value, ast.Name) and fn.value.id == "self"):
        return False
    if fn.attr == "fail" or fn.attr in ctx.methods:
        return True
    return fn.attr.startswith("assert") and any(has_dynamic(a) for a in call.args + [k.value for k in call.keywords])


def call_has(call, ctx):
    fn = call.func
    if is_pytest_ref(fn, ctx, ("fail",)):
        return True
    if isinstance(fn, ast.Attribute):
        return attr_call_has(call, fn, ctx)
    return isinstance(fn, ast.Name) and fn.id in ctx.helpers


def expr_has(expr, ctx):
    return any(isinstance(n, ast.Call) and call_has(n, ctx) for n in iter_nodes(expr))


def file_child(value, exprs, blocks):
    if isinstance(value, (ast.ExceptHandler, MATCH_CASE)):
        blocks.append(value.body)
    elif isinstance(value, ast.withitem):
        exprs.append(value.context_expr)
    elif isinstance(value, ast.AST):
        exprs.append(value)


def split_fields(stmt):
    exprs, blocks = [], []
    for _, value in ast.iter_fields(stmt):
        values = value if isinstance(value, list) else [value]
        if values and all(isinstance(v, ast.stmt) for v in values):
            blocks.append(values)
            continue
        for v in values:
            file_child(v, exprs, blocks)
    return exprs, blocks


def live_blocks(stmt, blocks):
    """Drops the branch that a constant condition can never run."""
    if not isinstance(stmt, (ast.If, ast.While)):
        return blocks
    verdict = truth(stmt.test)
    if verdict is None:
        return blocks
    return [stmt.body] if verdict else [stmt.orelse]


def with_has(stmt, ctx):
    return any(isinstance(i.context_expr, ast.Call) and is_pytest_ref(i.context_expr.func, ctx, RAISES) for i in stmt.items)


def stmt_has(stmt, ctx):
    if isinstance(stmt, SCOPES):
        return False
    if isinstance(stmt, ast.Assert):
        return not trivial(stmt.test)
    if isinstance(stmt, (ast.With, ast.AsyncWith)) and with_has(stmt, ctx):
        return True
    exprs, blocks = split_fields(stmt)
    if any(expr_has(e, ctx) for e in exprs):
        return True
    return any(block_has(b, ctx) for b in live_blocks(stmt, blocks))


def block_has(stmts, ctx):
    for stmt in stmts:
        if stmt_has(stmt, ctx):
            return True
        if isinstance(stmt, ENDS):
            return False
    return False


def direct_names(defs):
    """Names of functions whose own body holds evidence, with no helper credit, so a helper counts one level deep."""
    return {n for n, (mod, d) in defs.items() if block_has(d.body, Ctx(mod, frozenset(), frozenset()))}


def read_text(root, rel):
    try:
        with tokenize.open(os.path.join(root, rel)) as handle:
            return handle.read()
    except (OSError, SyntaxError, UnicodeDecodeError):
        die("cannot read %s" % rel)


def conftests(root, rel, cache):
    mods = []
    parts = os.path.dirname(rel).split("/") if os.path.dirname(rel) else []
    for depth in range(len(parts) + 1):
        crel = "/".join(parts[:depth] + ["conftest.py"])
        if not os.path.isfile(os.path.join(root, crel)):
            continue
        if crel not in cache:
            cache[crel] = Module(crel, read_text(root, crel))
        mods.append(cache[crel])
    return mods


def test_class(node):
    bases = [b.attr if isinstance(b, ast.Attribute) else getattr(b, "id", "") for b in node.bases]
    return node.name.startswith("Test") or "TestCase" in bases


def collect(body, owner=None):
    for node in body:
        if isinstance(node, FUNCS) and node.name.startswith("test"):
            yield node, owner
        elif isinstance(node, ast.ClassDef) and test_class(node):
            yield from collect(node.body, node)


def find_gaps(module, conf):
    defs = {}
    for mod in conf + [module]:
        defs.update({n: (mod, d) for n, d in mod.defs.items()})
    helpers = direct_names(defs)
    out = []
    for func, owner in collect(module.tree.body):
        methods = set()
        if owner is not None:
            methods = direct_names({m.name: (module, m) for m in owner.body if isinstance(m, FUNCS)})
        if not block_has(func.body, Ctx(module, helpers, methods)):
            label = func.name if owner is None else "%s.%s" % (owner.name, func.name)
            out.append("FAIL %s:%d: test %s has no assertion on a result. Fix: add an assertion on the result." % (module.rel, func.lineno, label))
    return out


def main():
    if len(sys.argv) != 3:
        die("usage: assertless_tests_py.py <project-root> <file-list>")
    if sys.version_info < (3, 8):
        die("Python %s is too old: this check needs python 3.8 or newer; install a newer Python 3 on the path" % VERSION)
    root, list_file = sys.argv[1], sys.argv[2]
    with open(list_file, "rb") as handle:
        rels = [r for r in handle.read().decode("utf-8", "surrogateescape").split("\0") if r]
    cache = {}
    out = []
    for rel in rels:
        module = Module(rel, read_text(root, rel))
        out.extend(find_gaps(module, conftests(root, rel, cache)))
    sys.stdout.write("".join(line + "\n" for line in out))
    sys.exit(1 if out else 0)


try:
    main()
except SystemExit:
    raise
except Exception as err:
    die("internal error under Python %s: %s: %s" % (VERSION, type(err).__name__, err))
