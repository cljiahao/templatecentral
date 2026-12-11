// Helper of check-duplicate-tests.sh (the gate keeps its name; it now enforces assertions only): prints one record per TS/JS test case.
// Record kinds: C case with a body and an assertion, A case with no assertion, U named handler not defined in the file, T no body.
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';

const [rootArg, listFile] = process.argv.slice(2);
const die = (message) => {
  process.stderr.write(`check-duplicate-tests: ${message}\n`);
  process.exit(2);
};
if (!rootArg || !listFile) die('usage: duplicate-tests-ts.mjs <project-root> <file-list>');
const root = path.resolve(rootArg);

const SUPPORTED_MAJORS = [5, 6];
const CASE_BASES = new Set(['it', 'test']);
const NAME_BASES = new Set(['it', 'test', 'describe', 'suite', 'context']);
const HOOKS = ['beforeEach', 'afterEach', 'beforeAll', 'afterAll'];
// Prefixed forms: the base name plus the modifier they stand for.
const PREFIXED = new Map([
  ['xit', ['it', 'skip']],
  ['xtest', ['test', 'skip']],
  ['xdescribe', ['describe', 'skip']],
  ['fit', ['it', 'only']],
  ['fdescribe', ['describe', 'only']],
]);
const CASE_MODIFIERS = new Set([
  'only',
  'skip',
  'concurrent',
  'todo',
  'fails',
  'failing',
  'sequential',
  'skipIf',
  'runIf',
]);
const PARAM_MODIFIERS = new Set(['each', 'for']);
// Rule 3 evidence: a call rooted at one of these, named one of these, or whose callee starts with expect or assert.
const EVIDENCE_ROOTS = new Set(['expect', 'assert', 'expectTypeOf', 'assertType', 'fail']);
const EVIDENCE_NAMES = new Set(['assert', 'expect', 'should']);
const EVIDENCE_PREFIX = /^(expect|assert)([A-Z_0-9]|$)/;
const DEFAULT_IMPORT_MODULES = new Set(['node:test', 'bun:test']);

const tsCache = new Map();

// The compiler comes from node_modules of the project only: the nearest one between the file and the project root.
const loadTypescript = (dir) => {
  let current = dir;
  for (;;) {
    const pkg = path.join(current, 'node_modules', 'typescript', 'package.json');
    if (existsSync(pkg)) {
      if (!tsCache.has(pkg)) {
        const ts = createRequire(path.join(current, 'resolve.js'))('typescript');
        let version = 'unknown';
        try {
          version = String(JSON.parse(readFileSync(pkg, 'utf8')).version || 'unknown');
        } catch {
          version = ts && ts.version ? String(ts.version) : 'unknown';
        }
        const major = Number.parseInt(version, 10);
        const hasApi =
          ts &&
          typeof ts.createSourceFile === 'function' &&
          typeof ts.forEachChild === 'function' &&
          ts.ScriptTarget &&
          ts.ScriptKind &&
          ts.SyntaxKind &&
          ts.SyntaxKind.FirstJSDocNode !== undefined;
        if (!hasApi || !SUPPORTED_MAJORS.includes(major)) {
          die(
            `typescript ${version} at ${path.dirname(pkg)} is not supported: the check needs the compiler API of typescript ` +
              `${SUPPORTED_MAJORS[0]}.x to ${SUPPORTED_MAJORS[SUPPORTED_MAJORS.length - 1]}.x; install a version in that range`
          );
        }
        tsCache.set(pkg, ts);
      }
      return tsCache.get(pkg);
    }
    if (current === root || path.dirname(current) === current) break;
    current = path.dirname(current);
  }
  return die(
    `typescript not found under ${root}: install the project dependencies (pnpm install) so node_modules/typescript exists`
  );
};

const scriptKind = (ts, file) => {
  const ext = path.extname(file);
  if (ext === '.tsx') return ts.ScriptKind.TSX;
  if (ext === '.jsx') return ts.ScriptKind.JSX;
  if (['.js', '.mjs', '.cjs'].includes(ext)) return ts.ScriptKind.JS;
  return ts.ScriptKind.TS;
};

const analyse = (file, text, ts) => {
  const rel = path.relative(root, file);
  const sf = ts.createSourceFile(file, text, ts.ScriptTarget.Latest, true, scriptKind(ts, file));
  if (sf.parseDiagnostics && sf.parseDiagnostics.length > 0) {
    const d = sf.parseDiagnostics[0];
    const { line } = sf.getLineAndCharacterOfPosition(d.start);
    die(
      `${rel}:${line + 1}: does not parse under typescript ${ts.version} (${ts.flattenDiagnosticMessageText(d.messageText, ' ')})`
    );
  }
  const isFunctionLike = (n) => ts.isArrowFunction(n) || ts.isFunctionExpression(n);

  const aliases = new Map();
  const namespaces = new Set();
  for (const statement of sf.statements) {
    if (!ts.isImportDeclaration(statement) || !statement.importClause) continue;
    const clause = statement.importClause;
    const moduleName = ts.isStringLiteral(statement.moduleSpecifier)
      ? statement.moduleSpecifier.text
      : '';
    if (clause.name && DEFAULT_IMPORT_MODULES.has(moduleName))
      aliases.set(clause.name.text, 'test');
    const bindings = clause.namedBindings;
    if (bindings && ts.isNamespaceImport(bindings)) namespaces.add(bindings.name.text);
    if (bindings && ts.isNamedImports(bindings)) {
      for (const el of bindings.elements) {
        const original = (el.propertyName || el.name).text;
        if (NAME_BASES.has(original) || PREFIXED.has(original) || HOOKS.includes(original)) {
          aliases.set(el.name.text, original);
        }
      }
    }
  }

  const functions = new Map();
  const collectFunctions = (node) => {
    if (ts.isFunctionDeclaration(node) && node.name && node.body && !functions.has(node.name.text))
      functions.set(node.name.text, node);
    if (
      ts.isVariableDeclaration(node) &&
      ts.isIdentifier(node.name) &&
      node.initializer &&
      isFunctionLike(node.initializer)
    ) {
      if (!functions.has(node.name.text)) functions.set(node.name.text, node.initializer);
    }
    ts.forEachChild(node, collectFunctions);
  };
  collectFunctions(sf);
  const describeCallee = (expr) => {
    const mods = [];
    let node = expr;
    for (;;) {
      if (ts.isIdentifier(node)) {
        let base = aliases.get(node.text) || node.text;
        if (namespaces.has(node.text) && mods.length > 0) base = mods.shift();
        if (PREFIXED.has(base)) {
          mods.unshift(PREFIXED.get(base)[1]);
          base = PREFIXED.get(base)[0];
        }
        return { base, mods };
      }
      if (ts.isPropertyAccessExpression(node)) {
        mods.unshift(node.name.text);
        node = node.expression;
      } else if (ts.isCallExpression(node)) node = node.expression;
      else if (ts.isTaggedTemplateExpression(node)) node = node.tag;
      else return null;
    }
  };

  const classify = (call) => {
    if (ts.isCallExpression(call.parent) && call.parent.expression === call) return null;
    const info = describeCallee(call.expression);
    if (!info || !CASE_BASES.has(info.base)) return null;
    if (!info.mods.every((m) => CASE_MODIFIERS.has(m) || PARAM_MODIFIERS.has(m))) return null;
    let table = null;
    if (info.mods.some((m) => PARAM_MODIFIERS.has(m))) {
      for (let e = call.expression; ;) {
        if (ts.isCallExpression(e)) {
          table = e.arguments;
          break;
        }
        if (ts.isTaggedTemplateExpression(e)) {
          table = [e.template];
          break;
        }
        if (ts.isPropertyAccessExpression(e)) e = e.expression;
        else break;
      }
      if (!table) return { kind: 'U' };
    }
    const direct = call.arguments.find((a) => isFunctionLike(a));
    if (direct) return { kind: 'C', fn: direct, table };
    const named = call.arguments.slice(1).find((a) => ts.isIdentifier(a));
    if (named && functions.has(named.text))
      return { kind: 'C', fn: functions.get(named.text), table };
    if (call.arguments.length >= 2) return { kind: 'U' };
    return { kind: 'T' };
  };

  const cases = [];
  const find = (node) => {
    if (ts.isCallExpression(node)) {
      const found = classify(node);
      if (found) {
        cases.push({ call: node, ...found });
      }
    }
    ts.forEachChild(node, find);
  };
  find(sf);

  const calleeNames = (expr) => {
    const names = [];
    for (let node = expr; node;) {
      if (ts.isIdentifier(node)) {
        names.push(node.text);
        break;
      }
      if (ts.isPropertyAccessExpression(node)) {
        names.push(node.name.text);
        node = node.expression;
      } else if (ts.isElementAccessExpression(node) || ts.isNonNullExpression(node))
        node = node.expression;
      else if (ts.isCallExpression(node)) node = node.expression;
      else if (ts.isParenthesizedExpression(node) || ts.isAwaitExpression(node))
        node = node.expression;
      else break;
    }
    return names;
  };
  const isEvidenceCall = (call) => {
    const names = calleeNames(call.expression);
    if (names.length === 0) return false;
    return (
      EVIDENCE_ROOTS.has(names[names.length - 1]) ||
      names.some((n) => EVIDENCE_NAMES.has(n)) ||
      EVIDENCE_PREFIX.test(names[0])
    );
  };
  // Rule 3: true when the body holds an evidence call, or with credit a call to a same-file function that does.
  const holdsEvidence = (body, credit) => {
    let found = false;
    const visit = (n) => {
      if (found) return;
      if (ts.isCallExpression(n)) {
        if (isEvidenceCall(n)) found = true;
        else if (credit && ts.isIdentifier(n.expression) && functions.has(n.expression.text)) {
          const helper = functions.get(n.expression.text);
          if (helper.body && holdsEvidence(helper.body, false)) found = true;
        }
      }
      if (!found) ts.forEachChild(n, visit);
    };
    visit(body);
    return found;
  };

  const records = [];
  const line = (call) => sf.getLineAndCharacterOfPosition(call.getStart(sf)).line + 1;
  for (const c of cases) {
    if (c.kind !== 'C') records.push([c.kind, rel, line(c.call)]);
    else if (c.fn.body && !holdsEvidence(c.fn.body, true)) records.push(['A', rel, line(c.call)]);
    else records.push(['C', rel, line(c.call)]);
  }
  return records;
};

const files = readFileSync(listFile, 'utf8').split('\0').filter(Boolean);
const out = [];
for (const rel of files) {
  const file = path.resolve(root, rel);
  let text;
  try {
    text = readFileSync(file, 'utf8');
  } catch {
    die(`cannot read ${rel}`);
  }
  out.push(...analyse(file, text, loadTypescript(path.dirname(file))));
}
process.stdout.write(out.map((r) => r.join('\t')).join('\n') + (out.length ? '\n' : ''));
