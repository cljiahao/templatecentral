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

const WORD = 'A-Za-z0-9_@~+-';
const NAME = `${WORD}.`;
const rootPattern = new RegExp(
  `(?:(?<![${NAME}])(?:${[...new Set(roots)].map((r) => r.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})(?![${WORD}]|\\.[${NAME}]))|<root>|\\\\`,
  'g'
);
// Replaces the config folder only where it is a whole path, so a sibling such as <root>2 or <root>.bak keeps its own name; one closing full stop after the path still counts as the path. A literal <root> or backslash in the text gets a backslash in front, so no string can forge the marker.
const rootify = (text) => text.replace(rootPattern, (m) => (m === '<root>' || m === '\\' ? `\\${m}` : '<root>'));
const memo = new WeakMap();

const INDEX = /^(0|[1-9][0-9]*)$/;
const keyName = (k) => {
  if (typeof k === 'string') return `string:${k}`;
  const registered = Symbol.keyFor(k);
  return registered === undefined ? `symbol:${String(k)}` : `symbol-for:${registered}`;
};
const byName = ([a], [b]) => (a < b ? -1 : a > b ? 1 : 0);
const sourceOf = (fn) => {
  if (typeof fn !== 'function') return 'none';
  const source = Function.prototype.toString.call(fn);
  return source.includes('[native code]') ? 'native-function' : source;
};

// Every own key that the main reading of a rule option value leaves out (symbols, non-enumerable keys, extra keys on an array or a regular expression); a getter is recorded, not called.
const rest = (value, where, skip) => {
  const entries = Reflect.ownKeys(value)
    .filter((k) => !skip(k))
    .map((k) => [rootify(keyName(k)), k])
    .sort(byName)
    .map(([name, k]) => {
      const d = Object.getOwnPropertyDescriptor(value, k);
      return 'value' in d ? [name, d.enumerable, 'value', plain(d.value, where)] : [name, d.enumerable, 'accessor', sourceOf(d.get), sourceOf(d.set)];
    });
  return entries;
};
const withRest = (main, entries) => (entries.length ? { $value: main, $rest: entries } : main);

const plain = (value, where) => {
  if (typeof value === 'function') fail(`a function value in ${where} cannot be compared`);
  if (typeof value === 'string') return rootify(value);
  if (value instanceof RegExp)
    return withRest({ $regexp: `/${value.source}/${value.flags}` }, rest(value, where, (k) => k === 'lastIndex'));
  if (Array.isArray(value))
    return withRest(
      value.map((v) => plain(v, where)),
      rest(value, where, (k) => k === 'length' || (typeof k === 'string' && INDEX.test(k)))
    );
  if (value && typeof value === 'object')
    return withRest(
      Object.fromEntries(
        Object.keys(value)
          .sort()
          .map((k) => [k, plain(value[k], where)])
      ),
      rest(value, where, (k) => typeof k === 'string' && Object.prototype.propertyIsEnumerable.call(value, k))
    );
  return value === undefined ? null : value;
};
const stable = (value, where) => JSON.stringify(plain(value, where));

const esc = (text) =>
  text.replace(/[\u0000-\u001f\u007f%=#,]/g, (c) => `%${c.charCodeAt(0).toString(16).padStart(2, '0')}`);

const identity = (value) => {
  if (value === undefined || value === null) return 'none';
  if (typeof value === 'string') return `name:${esc(value)}`;
  const meta = value.meta ?? {};
  if (meta.name || meta.version) return `meta:${esc(String(meta.name ?? ''))}@${esc(String(meta.version ?? ''))}`;
  if (value.name || value.version) return `own:${esc(String(value.name ?? ''))}@${esc(String(value.version ?? ''))}`;
  return 'anonymous-object';
};

const protoCache = new WeakMap();
// A hash of the methods a prototype chain carries (names and source text, getters not called), so two classes with one name and other methods differ.
const protoSignature = (proto) => {
  if (proto === null || proto === Object.prototype) return 'end';
  if (protoCache.has(proto)) return protoCache.get(proto);
  const members = Reflect.ownKeys(proto)
    .map((k) => [keyName(k), k])
    .sort(byName)
    .map(([name, k]) => {
      const d = Object.getOwnPropertyDescriptor(proto, k);
      return 'value' in d ? [name, typeof d.value === 'function' ? sourceOf(d.value) : typeof d.value] : [name, 'accessor', sourceOf(d.get), sourceOf(d.set)];
    });
  const signature = createHash('sha256').update(JSON.stringify([members, protoSignature(Object.getPrototypeOf(proto))])).digest('hex').slice(0, 16);
  protoCache.set(proto, signature);
  return signature;
};

// Turns a parser or processor member into stable text; an object or function counts by a hash of its tagged contents and every own key (symbols and non-enumerable keys too, a getter recorded and not called), and a cycle or an unreadable value stops the check.
const serial = (value, seen, what) => {
  if (value === undefined) return ['undefined'];
  if (value === null || typeof value === 'boolean') return value;
  if (typeof value === 'string') return ['string', rootify(value)];
  if (typeof value === 'number') return ['number', Object.is(value, -0) ? '-0' : String(value)];
  if (typeof value === 'bigint') return ['bigint', String(value)];
  if (typeof value === 'symbol') {
    const registered = Symbol.keyFor(value);
    return registered === undefined ? ['symbol', rootify(String(value))] : ['symbol-for', rootify(registered)];
  }
  if (typeof value !== 'object' && typeof value !== 'function') fail(`${what} cannot be read`);
  if (memo.has(value)) return memo.get(value);
  if (seen.has(value)) fail(`${what} refers to itself, so its value cannot be read`);
  seen.add(value);
  const sorted = (list) => list.map((v) => JSON.stringify(v)).sort();
  const tag = Object.prototype.toString.call(value);
  const proto = Object.getPrototypeOf(value);
  const kind = [tag, proto === null ? 'null' : String(proto.constructor && proto.constructor.name), protoSignature(proto)];
  const isIndex = (k) => typeof k === 'string' && INDEX.test(k);
  const own = (ignore = () => false) =>
    Reflect.ownKeys(value)
      .filter((k) => !ignore(k))
      .map((k) => [rootify(keyName(k)), k])
      .sort(byName)
      .map(([name, k]) => {
        const d = Object.getOwnPropertyDescriptor(value, k);
        return 'value' in d
          ? [name, d.enumerable, 'value', serial(d.value, seen, what)]
          : [name, d.enumerable, 'accessor', sourceOf(d.get), sourceOf(d.set)];
      });
  let body;
  if (typeof value === 'function')
    body = ['function', kind, sourceOf(value), own((k) => ['length', 'name', 'prototype', 'arguments', 'caller'].includes(k))];
  else if (value instanceof RegExp) body = ['regexp', kind, `/${value.source}/${value.flags}`, own((k) => k === 'lastIndex')];
  else if (Array.isArray(value))
    body = ['array', kind, Array.from({ length: value.length }, (_, i) => (i in value ? serial(value[i], seen, what) : ['hole'])), own((k) => k === 'length' || isIndex(k))];
  else if (value instanceof Map)
    body = ['map', kind, sorted([...value].map(([k, v]) => [serial(k, seen, what), serial(v, seen, what)])), own()];
  else if (value instanceof Set) body = ['set', kind, sorted([...value].map((v) => serial(v, seen, what))), own()];
  else if (value instanceof Date)
    body = ['date', kind, Number.isNaN(value.getTime()) ? 'invalid' : value.toISOString(), own()];
  else if (ArrayBuffer.isView(value))
    body = ['view', kind, [...new Uint8Array(value.buffer, value.byteOffset, value.byteLength)], own(isIndex)];
  else if (value instanceof ArrayBuffer || (typeof SharedArrayBuffer === 'function' && value instanceof SharedArrayBuffer))
    body = ['buffer', kind, [...new Uint8Array(value)], own()];
  else if (typeof URL === 'function' && value instanceof URL) body = ['url', kind, rootify(value.href), own()];
  else if (value instanceof Error)
    body = ['error', kind, rootify(String(value.name)), rootify(String(value.message)), 'cause' in value ? serial(value.cause, seen, what) : ['no-cause'], own((k) => ['stack', 'message', 'cause'].includes(k))];
  else if (['[object Number]', '[object String]', '[object Boolean]', '[object BigInt]', '[object Symbol]'].includes(tag))
    body = ['boxed', kind, serial(value.valueOf(), seen, what), own((k) => k === 'length' || isIndex(k))];
  else body = ['object', kind, own()];
  seen.delete(value);
  const result = ['hash', createHash('sha256').update(JSON.stringify(body)).digest('hex')];
  memo.set(value, result);
  return result;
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
  let keys;
  let values;
  try {
    keys = Object.keys(value).sort();
    values = serial(value, new Set(), what);
  } catch {
    fail(`${what} cannot be read`);
  }
  return createHash('sha256').update(JSON.stringify({ keys, sources, values })).digest('hex').slice(0, 24);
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
