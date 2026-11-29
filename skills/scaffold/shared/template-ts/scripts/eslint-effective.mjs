#!/usr/bin/env node
// Prints the effective eslint settings of each listed file for scripts/gate-ratchet.sh, failing closed; the config runs as code, so it can forge this output.
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';

const fail = (message) => {
  process.stderr.write(`eslint-effective: ${message}\n`);
  process.exit(2);
};

const dir = process.argv[2];
if (!dir) fail('usage: eslint-effective.mjs <config-dir> < file-list');
const root = path.resolve(dir);
const roots = [root, realpathSync(root)];
const config = ['eslint.config.mjs', 'eslint.config.js', 'eslint.config.cjs']
  .map((n) => path.join(root, n))
  .find((p) => existsSync(p));
if (!config) fail(`no eslint.config.mjs, .js or .cjs in ${dir}`);

let ESLint;
try {
  ({ ESLint } = createRequire(path.join(root, 'package.json'))('eslint'));
} catch {
  fail(
    `cannot load eslint from ${dir}: install the project's dependencies first (for example pnpm install)`
  );
}

const plain = (value, where) => {
  if (typeof value === 'function') fail(`a function value in ${where} cannot be compared`);
  if (typeof value === 'string') return roots.reduce((s, r) => s.split(r).join('<root>'), value);
  if (value instanceof RegExp) return `/${value.source}/${value.flags}`;
  if (Array.isArray(value)) return value.map((v) => plain(v, where));
  if (value && typeof value === 'object')
    return Object.fromEntries(
      Object.keys(value)
        .sort()
        .map((k) => [k, plain(value[k], where)])
    );
  return value === undefined ? null : value;
};
const stable = (value, where) => JSON.stringify(plain(value, where));

const identity = (value) => {
  if (value === undefined || value === null) return 'none';
  if (typeof value === 'string') return `name:${value}`;
  const meta = value.meta ?? {};
  if (meta.name || meta.version) return `meta:${meta.name ?? ''}@${meta.version ?? ''}`;
  if (value.name || value.version) return `own:${value.name ?? ''}@${value.version ?? ''}`;
  return 'anonymous-object';
};

const FUNCTIONS = ['parse', 'parseForESLint', 'preprocess', 'postprocess'];
const digest = (value, what) => {
  if (value === undefined || value === null) return 'none';
  if (typeof value === 'string') return 'string';
  if (typeof value !== 'object') fail(`${what} is not an object, so its identity cannot be built`);
  const sources = {};
  for (const name of FUNCTIONS) {
    if (value[name] === undefined) continue;
    if (typeof value[name] !== 'function') fail(`${what} has a ${name} that is not a function`);
    const source = Function.prototype.toString.call(value[name]);
    if (source.includes('[native code]'))
      fail(`${what} has a native or bound ${name}, so its source cannot be read`);
    sources[name] = source;
  }
  const keys = Object.keys(value).sort();
  return createHash('sha256').update(JSON.stringify({ keys, sources })).digest('hex').slice(0, 24);
};

const languageId = (value, what) => {
  if (value === undefined || value === null) return 'none';
  if (typeof value === 'string') return `name:${value}`;
  const source = (_key, member) => (typeof member === 'function' ? Function.prototype.toString.call(member) : member);
  let text;
  try {
    text = JSON.stringify(value, source);
  } catch {
    fail(`${what} cannot be read`);
  }
  return createHash('sha256').update(text).digest('hex').slice(0, 24);
};

const esc = (text) =>
  text.replace(/[\u0000-\u001f\u007f%=#,]/g, (c) => `%${c.charCodeAt(0).toString(16).padStart(2, '0')}`);

const pieces = (globals) =>
  Object.keys(globals ?? {})
    .sort()
    .map((k) => `${esc(k)}=${esc(String(globals[k]))}`);

const level = (value, fallback) => {
  if (value === undefined) return fallback;
  if (value === 2 || value === 'error') return 2;
  if (value === 1 || value === 'warn' || value === true) return 1;
  return 0;
};

const files = readFileSync(0, 'utf8')
  .split('\n')
  .filter((l) => l !== '');
try {
  const eslint = new ESLint({ cwd: root, overrideConfigFile: config });
  const out = [];
  for (const file of files) {
    const effective = await eslint.calculateConfigForFile(path.join(root, file));
    if (!effective) {
      out.push(`${esc(file)}\tIGNORED`);
      continue;
    }
    const lo = effective.linterOptions ?? {};
    const linter = {
      noInlineConfig: lo.noInlineConfig === true,
      reportUnusedDisableDirectives: level(lo.reportUnusedDisableDirectives, 1),
      reportUnusedInlineConfigs: level(lo.reportUnusedInlineConfigs, 0),
    };
    const lang = effective.languageOptions ?? {};
    const globals = pieces(lang.globals);
    const errors = [];
    for (const [rule, value] of Object.entries(effective.rules ?? {})) {
      const [severity, ...options] = Array.isArray(value) ? value : [value];
      if (severity === 2 || severity === 'error')
        errors.push(`${esc(rule)}=2:${stable(options, `the options of ${rule} for ${file}`)}`);
    }
    errors.sort();
    out.push(
      [
        esc(file),
        `#processor=${identity(effective.processor)}`,
        `#processorFn=${digest(effective.processor, `the processor for ${file}`)}`,
        `#parser=${identity(lang.parser)}`,
        `#parserFn=${digest(lang.parser, `the parser for ${file}`)}`,
        `#parserOptions=${stable(lang.parserOptions ?? {}, `parserOptions for ${file}`)}`,
        `#linterOptions=${JSON.stringify(linter)}`,
        `#settings=${stable(effective.settings ?? {}, `settings for ${file}`)}`,
        `#language=${esc(languageId(effective.language, `the language for ${file}`))}`,
        `#sourceType=${esc(String(lang.sourceType ?? 'none'))}`,
        `#ecmaVersion=${esc(String(lang.ecmaVersion ?? 'none'))}`,
        `#globals=${globals.join(',')}`,
        ...errors,
      ].join('\t')
    );
  }
  process.stdout.write(out.length ? `${out.join('\n')}\n` : '');
} catch (error) {
  fail(`${error && error.message ? error.message : error}`);
}
