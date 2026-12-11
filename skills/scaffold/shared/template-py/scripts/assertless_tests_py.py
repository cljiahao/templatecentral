"""Helper of check-duplicate-tests.sh: prints a FAIL line for each pytest or unittest test with no accepted assertion evidence."""
import ast
import operator
import os
import sys
import tokenize

FUNCS = (ast.FunctionDef, ast.AsyncFunctionDef)
SCOPES = FUNCS + (ast.Lambda, ast.ClassDef)
DYNAMIC = (ast.Name, ast.Attribute, ast.Call, ast.Subscript, ast.Await, ast.NamedExpr, ast.Yield, ast.YieldFrom)
ENDS = (ast.Return, ast.Raise, ast.Break, ast.Continue)
DATA = (ast.Constant, ast.List, ast.Tuple, ast.Set, ast.Dict, ast.ListComp, ast.SetComp, ast.DictComp, ast.GeneratorExp, ast.JoinedStr)
TRIES = (ast.Try,) + ((ast.TryStar,) if hasattr(ast, "TryStar") else ())
RAISES = ("raises", "warns", "deprecated_call")
LEAVES = ("skip", "xfail", "exit")
SWALLOWED = ("Exception", "BaseException", "AssertionError")
MOCKS = (
    "assert_called", "assert_called_once", "assert_called_with", "assert_called_once_with", "assert_any_call", "assert_has_calls",
    "assert_not_called", "assert_awaited", "assert_awaited_once", "assert_awaited_with", "assert_awaited_once_with",
    "assert_any_await", "assert_has_awaits", "assert_not_awaited",
)
COMPARES = {
    ast.Eq: operator.eq, ast.NotEq: operator.ne, ast.Lt: operator.lt, ast.LtE: operator.le, ast.Gt: operator.gt,
    ast.GtE: operator.ge, ast.Is: operator.is_, ast.IsNot: operator.is_not,
    ast.In: lambda a, b: a in b, ast.NotIn: lambda a, b: a not in b,
}
MATCH_CASE = getattr(ast, "match_case", ast.ExceptHandler)
VERSION = sys.version.split()[0]
FIX = (
    "Fix: assert on the result (assert, with pytest.raises or pytest.warns, pytest.fail, self.assert*, a mock assert_*); "
    "write r.raise_for_status() as assert r.status_code == ..., pytest.raises(E, f) as the with form, a nested helper at module "
    "level, raise AssertionError as pytest.fail; import a test_* function under another name, for example as djtest."
)


def die(message):
    sys.stderr.write("check-duplicate-tests: %s\n" % message)
    sys.exit(2)


class Imports:
    def __init__(self, mods=()):
        self.mods = set(mods)
        self.names = {}
        self.num_mods = set()
        self.testing_mods = set()
        self.assert_names = set()
        self.expect_names = set()
        self.expect_mods = set()
        self.suppress_names = set()
        self.testcase_names = set()
        self.swallow_names = set()

    def recognized(self):
        sets = (self.mods, self.names, self.num_mods, self.testing_mods, self.assert_names, self.expect_names, self.expect_mods)
        return set().union(*sets, self.suppress_names, self.testcase_names)

    def drop(self, names):
        self.mods -= names
        self.num_mods -= names
        self.testing_mods -= names
        self.assert_names -= names
        self.expect_names -= names
        self.expect_mods -= names
        self.names = {k: v for k, v in self.names.items() if k not in names}


class Module:
    def __init__(self, rel, text, root=""):
        self.rel = rel
        self.root = root
        try:
            self.tree = ast.parse(text, filename=rel)
        except (SyntaxError, ValueError) as err:
            die(
                "%s: does not parse under Python %s (%s); repair the syntax error, "
                "or put a newer python3 first on the path" % (rel, VERSION, err)
            )
        self.imp = Imports({"pytest"})
        read_imports(self.imp, self.tree)
        self.imp.drop(module_bound(self.tree))
        read_aliases(self.imp, self.tree)
        self.defs = {n.name: n for n in self.tree.body if isinstance(n, FUNCS)}


class Ctx:
    def __init__(self, module, helpers, methods, defined, scope=None):
        plain, imported, local = scope if scope else (set(), set(), Imports())
        hidden = plain | (imported - local.recognized())
        base = module.imp
        self.module = module
        self.helpers = helpers - plain - imported
        self.methods = methods
        self.defined = defined
        self.mods = (base.mods | local.mods) - hidden
        self.names = {k: v for k, v in dict(base.names, **local.names).items() if k not in hidden}
        self.num_mods = (base.num_mods | local.num_mods) - hidden
        self.testing_mods = (base.testing_mods | local.testing_mods) - hidden
        self.assert_names = (base.assert_names | local.assert_names) - hidden
        self.expect_names = (base.expect_names | local.expect_names) - hidden
        self.expect_mods = (base.expect_mods | local.expect_mods) - hidden
        self.suppress_names = base.suppress_names | local.suppress_names
        self.swallow_names = base.swallow_names | local.swallow_names


def bind_import(imp, alias):
    local = alias.asname or alias.name.split(".")[0]
    root = alias.name.split(".")[0]
    if alias.name == "pytest":
        imp.mods.add(local)
    elif root in ("numpy", "pandas"):
        if alias.asname and alias.name.endswith(".testing"):
            imp.testing_mods.add(local)
        else:
            imp.num_mods.add(local)
    elif alias.asname and alias.name in ("playwright.sync_api", "playwright.async_api"):
        imp.expect_mods.add(local)


def bind_from(imp, source, alias):
    local = alias.asname or alias.name
    if alias.name.endswith("TestCase"):
        imp.testcase_names.add(local)
    if source == "pytest":
        imp.names[local] = alias.name
    elif source in ("numpy.testing", "pandas.testing") and alias.name.startswith("assert_"):
        imp.assert_names.add(local)
    elif source in ("numpy", "pandas") and alias.name == "testing":
        imp.testing_mods.add(local)
    elif source in ("playwright.sync_api", "playwright.async_api") and alias.name == "expect":
        imp.expect_names.add(local)
    elif source == "playwright" and alias.name in ("sync_api", "async_api"):
        imp.expect_mods.add(local)
    elif source == "contextlib" and alias.name == "suppress":
        imp.suppress_names.add(local)


def module_nodes(tree):
    """Statements and expressions at module level, not inside a def, a class, a lambda or an import."""
    stack = list(tree.body)
    while stack:
        node = stack.pop()
        yield node
        if not isinstance(node, SCOPES + (ast.Import, ast.ImportFrom)):
            stack.extend(ast.iter_child_nodes(node))


def module_bound(tree):
    """Names that module-level code binds other than by an import, so an imported evidence name cannot be shadowed."""
    found = set()
    for node in module_nodes(tree):
        if not isinstance(node, (ast.Import, ast.ImportFrom)):
            found.update(bound_by(node))
    return found


def read_imports(imp, tree):
    for node in module_nodes(tree):
        if isinstance(node, ast.Import):
            for alias in node.names:
                bind_import(imp, alias)
        elif isinstance(node, ast.ImportFrom) and node.module and node.level == 0:
            for alias in node.names:
                bind_from(imp, node.module, alias)


def alias_kinds(value, imp):
    lasts = [base_name(v) for v in (value.elts if isinstance(value, ast.Tuple) else [value])]
    return (
        any(x == "suppress" or x in imp.suppress_names for x in lasts),
        any(x in SWALLOWED or x in imp.swallow_names for x in lasts),
        any(x.endswith("TestCase") or x in imp.testcase_names for x in lasts),
    )


def read_aliases(imp, tree):
    """Records a module-level name that another name is assigned to, such as sup = contextlib.suppress."""
    for node in module_nodes(tree):
        if not (isinstance(node, ast.Assign) and isinstance(node.value, (ast.Name, ast.Attribute, ast.Tuple))):
            continue
        suppress, swallow, testcase = alias_kinds(node.value, imp)
        for target in [t for t in node.targets if isinstance(t, ast.Name)]:
            for flag, store in ((suppress, imp.suppress_names), (swallow, imp.swallow_names), (testcase, imp.testcase_names)):
                if flag:
                    store.add(target.id)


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


def literal(node):
    try:
        return True, ast.literal_eval(node)
    except (ValueError, TypeError, SyntaxError, MemoryError, RecursionError):
        return False, None


def fold_compare(node):
    values = []
    for part in [node.left] + node.comparators:
        known, value = literal(part)
        if not known:
            return None
        values.append(value)
    try:
        return all(COMPARES[type(op)](values[i], values[i + 1]) for i, op in enumerate(node.ops))
    except Exception:
        return None


def fold_bool(node):
    values = [truth(v) for v in node.values]
    if None in values:
        return None
    return any(values) if isinstance(node.op, ast.Or) else all(values)


def fold_if(node):
    verdict = truth(node.test)
    if verdict is None:
        return None
    return truth(node.body if verdict else node.orelse)


def truth(node):
    """True or False when the expression is a constant with a known truth value, else None."""
    if isinstance(node, ast.Constant):
        return bool(node.value)
    if isinstance(node, (ast.Tuple, ast.List, ast.Set)):
        return None if any(isinstance(e, ast.Starred) for e in node.elts) else bool(node.elts)
    if isinstance(node, ast.Dict):
        return None if None in node.keys else bool(node.keys)
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.Not):
        inner = truth(node.operand)
        return None if inner is None else not inner
    folds = {ast.Compare: fold_compare, ast.BoolOp: fold_bool, ast.IfExp: fold_if}
    return folds[type(node)](node) if type(node) in folds else None


def settled_bool(node, val):
    if isinstance(node.op, ast.Or) == val:
        return any(settled(v, val) for v in node.values)
    return all(settled(v, val) for v in node.values)


def settled(node, val):
    """True when the expression has a known truth value val, or is a tautology of that kind."""
    known = truth(node)
    if known is not None:
        return known == val
    if isinstance(node, ast.JoinedStr):
        return True
    if isinstance(node, ast.Subscript):
        return isinstance(node.value, (ast.Tuple, ast.List))
    if isinstance(node, ast.UnaryOp) and isinstance(node.op, ast.Not):
        return settled(node.operand, not val)
    if isinstance(node, ast.BoolOp):
        return settled_bool(node, val)
    return isinstance(node, ast.IfExp) and (settled(node.body, val) or settled(node.orelse, val))


def trivial(node, val=True):
    return not has_dynamic(node) or settled(node, val)


def is_pytest_ref(node, ctx, names):
    if isinstance(node, ast.Attribute):
        return isinstance(node.value, ast.Name) and node.value.id in ctx.mods and node.attr in names
    return isinstance(node, ast.Name) and ctx.names.get(node.id) in names


def first_arg(call):
    if call.args:
        return call.args[0]
    return next((k.value for k in call.keywords if k.arg == "expr"), None)


def assert_arg_has(call, name):
    if name in ("assertTrue", "assertFalse"):
        arg = first_arg(call)
        return arg is not None and not trivial(arg, name == "assertTrue")
    return any(has_dynamic(a) for a in call.args + [k.value for k in call.keywords])


def self_call_has(call, fn, ctx):
    if fn.attr in ctx.defined:
        return fn.attr in ctx.methods
    if fn.attr == "fail":
        return True
    return fn.attr.startswith("assert") and assert_arg_has(call, fn.attr)


def testing_call(fn, ctx):
    if not fn.attr.startswith("assert_"):
        return False
    base = fn.value
    if isinstance(base, ast.Name):
        return base.id in ctx.testing_mods
    return isinstance(base, ast.Attribute) and base.attr == "testing" and isinstance(base.value, ast.Name) and base.value.id in ctx.num_mods


def attr_call_has(call, fn, ctx):
    if isinstance(fn.value, ast.Name) and fn.value.id == "self":
        return self_call_has(call, fn, ctx)
    return fn.attr in MOCKS or testing_call(fn, ctx) or expect_call(fn, ctx)


def expect_call(fn, ctx):
    if not fn.attr.startswith(("to_", "not_to_")):
        return False
    inner = fn.value
    if not isinstance(inner, ast.Call):
        return False
    func = inner.func
    if isinstance(func, ast.Name):
        return func.id in ctx.expect_names
    return isinstance(func, ast.Attribute) and func.attr == "expect" and isinstance(func.value, ast.Name) and func.value.id in ctx.expect_mods


def call_has(call, ctx):
    fn = call.func
    if is_pytest_ref(fn, ctx, ("fail",)):
        return True
    if isinstance(fn, ast.Attribute):
        return attr_call_has(call, fn, ctx)
    if not isinstance(fn, ast.Name):
        return False
    return fn.id in ctx.helpers or (fn.id in ctx.assert_names and bool(call.args or call.keywords))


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


def is_type_checking(test):
    return (isinstance(test, ast.Name) and test.id == "TYPE_CHECKING") or (isinstance(test, ast.Attribute) and test.attr == "TYPE_CHECKING")


def live_blocks(stmt, blocks):
    """Drops the branch that a constant condition, or TYPE_CHECKING, can never run."""
    if not isinstance(stmt, (ast.If, ast.While)):
        return blocks
    if isinstance(stmt, ast.If) and is_type_checking(stmt.test):
        return [stmt.orelse]
    verdict = truth(stmt.test)
    if verdict is None:
        return blocks
    return [stmt.body] if verdict else [stmt.orelse]


def self_assert_with(call, ctx):
    fn = call.func
    if not (isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name) and fn.value.id == "self"):
        return False
    return fn.attr.startswith("assert") and (fn.attr not in ctx.defined or fn.attr in ctx.methods)


def with_has(stmt, ctx):
    calls = [i.context_expr for i in stmt.items if isinstance(i.context_expr, ast.Call)]
    return any(is_pytest_ref(c.func, ctx, RAISES) or self_assert_with(c, ctx) for c in calls)


def is_suppress(fn, ctx):
    if isinstance(fn, ast.Attribute):
        return fn.attr == "suppress"
    return isinstance(fn, ast.Name) and (fn.id == "suppress" or fn.id in ctx.suppress_names)


def suppresses(stmt, ctx):
    return any(isinstance(i.context_expr, ast.Call) and is_suppress(i.context_expr.func, ctx) for i in stmt.items)


def with_stmt_has(stmt, ctx):
    if with_has(stmt, ctx) or any(expr_has(i.context_expr, ctx) for i in stmt.items):
        return True
    return not suppresses(stmt, ctx) and block_has(stmt.body, ctx)


def catches_assertion(kind, ctx):
    if kind is None:
        return True
    if isinstance(kind, ast.Tuple):
        return any(catches_assertion(e, ctx) for e in kind.elts)
    last = kind.attr if isinstance(kind, ast.Attribute) else getattr(kind, "id", "")
    return last in SWALLOWED or last in ctx.swallow_names


def handler_swallows(handler, ctx):
    return catches_assertion(handler.type, ctx) and not any(isinstance(s, ast.Raise) for s in handler.body)


def try_has(stmt, ctx):
    if any(isinstance(s, (ast.Return, ast.Break, ast.Continue)) for s in stmt.finalbody):
        return block_has(stmt.finalbody, ctx)
    parts = [h.body for h in stmt.handlers] + [stmt.orelse, stmt.finalbody]
    if not any(handler_swallows(h, ctx) for h in stmt.handlers):
        parts.append(stmt.body)
    return any(block_has(b, ctx) for b in parts)


def stmt_has(stmt, ctx):
    if isinstance(stmt, SCOPES):
        return False
    if isinstance(stmt, ast.Assert):
        return not trivial(stmt.test)
    if isinstance(stmt, (ast.With, ast.AsyncWith)):
        return with_stmt_has(stmt, ctx)
    if isinstance(stmt, TRIES):
        return try_has(stmt, ctx)
    exprs, blocks = split_fields(stmt)
    if any(expr_has(e, ctx) for e in exprs):
        return True
    return any(block_has(b, ctx) for b in live_blocks(stmt, blocks))


def leaves(stmt, ctx):
    if isinstance(stmt, ENDS):
        return True
    if not (isinstance(stmt, ast.Expr) and isinstance(stmt.value, ast.Call)):
        return False
    fn = stmt.value.func
    if is_pytest_ref(fn, ctx, LEAVES):
        return True
    if isinstance(fn, ast.Name):
        return fn.id in ("exit", "quit")
    if not (isinstance(fn, ast.Attribute) and isinstance(fn.value, ast.Name)):
        return False
    return (fn.value.id, fn.attr) in (("sys", "exit"), ("self", "skipTest"))


def block_has(stmts, ctx):
    for stmt in stmts:
        if stmt_has(stmt, ctx):
            return True
        if leaves(stmt, ctx):
            return False
    return False


def direct_names(defs, defined=frozenset()):
    """Names of functions whose own body holds evidence, with no helper credit, so a helper counts one level deep."""
    return {n for n, (mod, d) in defs.items() if block_has(d.body, Ctx(mod, frozenset(), frozenset(), defined, local_scope(d)))}


def all_args(args):
    found = args.posonlyargs + args.args + args.kwonlyargs
    return [a.arg for a in found + [x for x in (args.vararg, args.kwarg) if x]]


def bound_by(node):
    if isinstance(node, FUNCS + (ast.ClassDef,)):
        return [node.name]
    if isinstance(node, ast.Name) and isinstance(node.ctx, (ast.Store, ast.Del)):
        return [node.id]
    if isinstance(node, (ast.Import, ast.ImportFrom)):
        return [a.asname or a.name.split(".")[0] for a in node.names]
    name = getattr(node, "name", None)
    return [name] if isinstance(name, str) else []


def local_scope(func):
    """Plain names the test binds, names it binds by import, and the evidence imports it makes."""
    plain = set(all_args(func.args))
    imported = set()
    imp = Imports()
    stack = list(func.body)
    while stack:
        node = stack.pop()
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            imported.update(bound_by(node))
            read_imports(imp, ast.Module(body=[node], type_ignores=[]))
            continue
        plain.update(bound_by(node))
        if not isinstance(node, SCOPES):
            stack.extend(ast.iter_child_nodes(node))
    return plain, imported, imp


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
            cache[crel] = Module(crel, read_text(root, crel), root)
        mods.append(cache[crel])
    return mods


def base_name(base):
    return base.attr if isinstance(base, ast.Attribute) else getattr(base, "id", "")


def same_file_base(base, classes, seen):
    found = classes.get(base.id) if isinstance(base, ast.Name) else None
    return found if found is not None and found.name not in seen else None


def test_class(node, classes, module, seen=frozenset()):
    if node.name.startswith("Test"):
        return True
    for base in node.bases:
        last = base_name(base)
        if last.endswith("TestCase") or last in module.imp.testcase_names:
            return True
        found = same_file_base(base, classes, seen | {node.name})
        if found is not None and test_class(found, classes, module, seen | {node.name}):
            return True
    return False


def mixins(node, classes, module, seen=frozenset()):
    """Same-file bases of a test class that are no test class themselves, so their tests run under it."""
    out = []
    for base in node.bases:
        found = same_file_base(base, classes, seen | {node.name})
        if found is not None and not test_class(found, classes, module):
            out.append(found)
            out.extend(mixins(found, classes, module, seen | {node.name}))
    return out


def class_methods(node, classes, seen=frozenset()):
    methods = {}
    for base in node.bases:
        found = same_file_base(base, classes, seen | {node.name})
        if found is not None:
            methods.update(class_methods(found, classes, seen | {node.name}))
    methods.update({n.name: n for n in node.body if isinstance(n, FUNCS)})
    return methods


def assign_unit(name, node, value, owner, module):
    """One unit for a test* name bound by an assignment, or None when the value is plain data."""
    if isinstance(value, ast.Lambda):
        return (name, node.lineno, owner, None, "is a lambda, which holds no assertion")
    if isinstance(value, ast.Name) and value.id in module.defs:
        return (name, node.lineno, owner, module.defs[value.id], None)
    if isinstance(value, DATA):
        return None
    return (name, node.lineno, owner, None, "is bound to something this check cannot verify")


def assign_units(node, owner, module):
    targets = node.targets if isinstance(node, ast.Assign) else [node.target]
    if node.value is None:
        return
    for target in targets:
        if isinstance(target, ast.Name) and target.id.startswith("test"):
            unit = assign_unit(target.id, node, node.value, owner, module)
            if unit is not None:
                yield unit


def is_submodule(module, node, name):
    parts = node.module.split(".")
    if node.level:
        here = os.path.dirname(module.rel).split("/") if os.path.dirname(module.rel) else []
        bases = [os.path.join(module.root, *here[: max(len(here) - node.level + 1, 0)])]
    else:
        bases = [module.root, os.path.join(module.root, "src")]
    paths = [os.path.join(b, *parts, name) for b in bases]
    return any(os.path.isfile(p + ".py") or os.path.isdir(p) for p in paths)


def import_units(node, owner, module):
    """A test_* name imported from a module that is not a file of this project, since a module is never collected."""
    if node.module is None:
        return
    for alias in node.names:
        local = alias.asname or alias.name
        if local.startswith("test_") and not is_submodule(module, node, alias.name):
            yield (local, node.lineno, owner, None, "is imported, so its assertions cannot be verified")


def walrus_units(node, owner, module):
    for expr in split_fields(node)[0]:
        for found in iter_nodes(expr):
            if isinstance(found, ast.NamedExpr) and found.target.id.startswith("test"):
                unit = assign_unit(found.target.id, found, found.value, owner, module)
                if unit is not None:
                    yield unit


def collect(body, owner, classes, module):
    """Yields name, line, owner class, function to check or None, and reason for each test in the block."""
    for node in body:
        if not isinstance(node, SCOPES):
            yield from walrus_units(node, owner, module)
        if isinstance(node, FUNCS):
            if node.name.startswith("test"):
                yield (node.name, node.lineno, owner, node, None)
        elif isinstance(node, ast.ClassDef):
            if test_class(node, classes, module):
                yield from collect(node.body, node, classes, module)
                for mixin in mixins(node, classes, module):
                    yield from collect(mixin.body, node, classes, module)
        elif isinstance(node, (ast.Assign, ast.AnnAssign)):
            yield from assign_units(node, owner, module)
        elif isinstance(node, ast.ImportFrom):
            yield from import_units(node, owner, module)
        else:
            for block in split_fields(node)[1]:
                yield from collect(block, owner, classes, module)


def holds_evidence(func, owner, module, helpers, classes):
    methods, defined = frozenset(), frozenset()
    if owner is not None:
        found = class_methods(owner, classes)
        defined = frozenset(found)
        methods = direct_names({n: (module, f) for n, f in found.items()}, defined)
    return block_has(func.body, Ctx(module, helpers, methods, defined, local_scope(func)))


def find_gaps(module, conf):
    defs = {}
    for mod in conf + [module]:
        defs.update({n: (mod, d) for n, d in mod.defs.items()})
    helpers = direct_names(defs)
    classes = {n.name: n for n in ast.walk(module.tree) if isinstance(n, ast.ClassDef)}
    out = []
    cases = 0
    for name, line, owner, func, reason in collect(module.tree.body, None, classes, module):
        cases += 1
        if func is not None and holds_evidence(func, owner, module, helpers, classes):
            continue
        label = name if owner is None else "%s.%s" % (owner.name, name)
        out.append("FAIL %s:%d: test %s %s. %s" % (module.rel, line, label, reason or "has no assertion on a result", FIX))
    return out, cases


def main():
    if len(sys.argv) not in (3, 4):
        die("usage: assertless_tests_py.py <project-root> <file-list> [<case-count-file>]")
    if sys.version_info < (3, 8):
        die("Python %s is too old: this check needs python 3.8 or newer; install a newer Python 3 on the path" % VERSION)
    root, list_file = sys.argv[1], sys.argv[2]
    with open(list_file, "rb") as handle:
        rels = [r for r in handle.read().decode("utf-8", "surrogateescape").split("\0") if r]
    cache = {}
    out = []
    total = 0
    for rel in rels:
        module = Module(rel, read_text(root, rel), root)
        found, cases = find_gaps(module, conftests(root, rel, cache))
        out.extend(found)
        total += cases
    if len(sys.argv) == 4:
        with open(sys.argv[3], "w") as handle:
            handle.write("%d\n" % total)
    sys.stdout.write("".join(line + "\n" for line in out))
    sys.exit(1 if out else 0)


try:
    main()
except SystemExit:
    raise
except Exception as err:
    die("internal error under Python %s: %s: %s" % (VERSION, type(err).__name__, err))
