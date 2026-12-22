// Fails the build if an App Router API handler is not wrapped in withLogging().
import { existsSync, readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';

// Next.js precedence, from findDir in next/dist/lib/find-pages-dir: a root app/ wins and src/app/ is then ignored.
const APP_DIR = ['app', 'src/app'].find((dir) => existsSync(dir));
if (APP_DIR && !statSync(APP_DIR).isDirectory()) {
  console.error(`Route logging check failed: ${APP_DIR} is not a directory, so no route handler can be checked.`);
  process.exit(1);
}
const METHODS = 'GET|POST|PUT|PATCH|DELETE|HEAD|OPTIONS';
const ROUTE_FILE = /^route\.m?[jt]sx?$/;

const bareFn = new RegExp(`export\\s+(?:async\\s+)?function\\s+(${METHODS})\\b`, 'g');
const unwrapped = new RegExp(`export\\s+const\\s+(${METHODS})\\b\\s*=(?!\\s*withLogging\\b)`, 'g');
const methodName = new RegExp(`\\b(?:${METHODS})\\b`, 'g');
const indirect = new RegExp(`export\\s+(?:const\\s+)?\\{[^}]*\\b(?:${METHODS})\\b[^}]*\\}`, 'g');

function walk(dir) {
  const out = [];
  for (const entry of readdirSync(dir)) {
    const p = join(dir, entry);
    if (statSync(p).isDirectory()) out.push(...walk(p));
    else if (ROUTE_FILE.test(entry)) out.push(p);
  }
  return out;
}

// Blank out comments while preserving newlines so reported line numbers stay accurate.
function stripComments(src) {
  return src
    .replace(/\/\*[\s\S]*?\*\//g, (m) => m.replace(/[^\n]/g, ' '))
    .replace(/\/\/[^\n]*/g, (m) => ' '.repeat(m.length));
}

const lineOf = (src, index) => src.slice(0, index).split('\n').length;

const API_DIR = APP_DIR && join(APP_DIR, 'api');
const files = API_DIR && existsSync(API_DIR) ? walk(API_DIR) : [];
const violations = [];
for (const file of files) {
  const src = stripComments(readFileSync(file, 'utf8'));
  for (const m of src.matchAll(bareFn)) {
    violations.push(`${file}:${lineOf(src, m.index)}: ${m[1]}: bare handler export; wrap it in withLogging()`);
  }
  for (const m of src.matchAll(unwrapped)) {
    violations.push(`${file}:${lineOf(src, m.index)}: ${m[1]}: handler not wrapped in withLogging()`);
  }
  for (const m of src.matchAll(indirect)) {
    for (const name of m[0].match(methodName) ?? []) {
      violations.push(`${file}:${lineOf(src, m.index)}: ${name}: destructured/re-exported handler; export each one as withLogging(...)`);
    }
  }
}

if (violations.length > 0) {
  console.error('Route logging check failed — every API handler must be wrapped in withLogging():');
  for (const v of violations) console.error('  ' + v);
  process.exit(1);
}
const note = APP_DIR ? '' : ': no app router found (no app/ or src/app/)';
console.log(`Route logging check passed (${files.length} route file(s))${note}.`);
