#!/usr/bin/env node
// Prints the effective eslint settings of each listed file for scripts/gate-ratchet.sh, failing closed; the config runs as code, so it can forge this output.
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, realpathSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const fail = (message) => {
  process.stderr.write(`eslint-effective: ${message}\n`);
  process.exit(2);
};

// The second run is marked by an argument, not by the environment, so a variable set by the caller cannot skip the watcher.
const isChild = process.argv[2] === '--tc-child';
const args = process.argv.slice(isChild ? 3 : 2);
const dir = args[0];
if (!dir) fail('usage: eslint-effective.mjs <config-dir> < file-list');

// A wall-clock bound the config cannot lift: the first run only watches a second run of this file, so a config that sleeps or waits is killed and the check fails closed.
if (!isChild) {
  // The variable can only shorten the bound: zero, a negative, a fraction, a non-number or a larger value keeps the ceiling.
  const CEILING = 120000;
  const asked = Number(process.env.TC_ESLINT_EFFECTIVE_WALL_MS);
  const wallMs = Number.isInteger(asked) && asked > 0 ? Math.min(asked, CEILING) : CEILING;
  const run = spawnSync(process.execPath, [fileURLToPath(import.meta.url), '--tc-child', ...args], {
    input: readFileSync(0),
    stdio: ['pipe', 'pipe', 'inherit'],
    timeout: wallMs,
    killSignal: 'SIGKILL',
    maxBuffer: 256 * 1024 * 1024,
  });
  if (run.error?.code === 'ETIMEDOUT')
    fail(`the config did not finish within ${wallMs / 1000} wall-clock seconds, so it was stopped`);
  if (run.error) fail(`cannot run the helper: ${run.error.message}`);
  if (run.signal) {
    process.kill(process.pid, run.signal);
    process.exit(2);
  }
  process.stdout.write(run.stdout, () => process.exit(run.status ?? 2));
  await new Promise(() => {});
}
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
const patternFor = (list) =>
  new RegExp(
    `(?:(?<![${NAME}])(?:${[...new Set(list)].map((r) => r.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')).join('|')})(?![${WORD}]|\\.[${NAME}]))|<root>|\\\\`,
    'g'
  );
// A regexp source spells a path with escaped slashes, and often with escaped dots too, so those spellings of the folder count as the folder in a regexp.
const slashed = (r) => r.replace(/\//g, '\\/');
const dotted = (r) => r.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const rootPattern = patternFor(roots);
const regexpPattern = patternFor([
  ...roots.map((r) => slashed(dotted(r))),
  ...roots.map(slashed),
  ...roots,
]);
const mark = (m) => (m === '<root>' || m === '\\' ? `\\${m}` : '<root>');
// Replaces the config folder only where it is a whole path, so a sibling such as <root>2 or <root>.bak keeps its own name; one closing full stop after the path still counts as the path. A literal <root> or backslash in the text gets a backslash in front, so no string can forge the marker.
const rootify = (text) => text.replace(rootPattern, mark);
const rootifyRegexp = (text) => text.replace(regexpPattern, mark);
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
  return source.includes('[native code]') ? 'native-function' : rootify(source);
};

// Largest number of values one option may expand to, so a shared sub-object cannot grow into an output that never ends.
const MAX_NODES = 250000;
const walked = new WeakMap();
const open = new Set();
// A real key that starts with a dollar sign gets a backslash, so no key can pose as a tag.
const keyOut = (k) => {
  const name = rootify(k);
  return name.startsWith('$') ? `\\${name}` : name;
};
const protoTag = (proto) =>
  proto === null
    ? 'null'
    : [rootify(String(proto.constructor && proto.constructor.name)), protoSignature(proto)];
const bytesOf = (view) =>
  Buffer.from(view.buffer, view.byteOffset, view.byteLength).toString('hex');
const viewName = Object.getOwnPropertyDescriptor(
  Object.getPrototypeOf(Uint8Array.prototype),
  Symbol.toStringTag
).get;
const BOXED = {
  '[object Number]': Number,
  '[object String]': String,
  '[object Boolean]': Boolean,
  '[object BigInt]': BigInt,
  '[object Symbol]': Symbol,
};

// Turns a value into plain data in which two different values never read the same, and returns it with the number of values it expands to; a shared object is read once, a cycle or an oversize graph fails.
const walk = (value, where) => {
  switch (typeof value) {
    case 'function':
      return fail(`a function value in ${where} cannot be compared`);
    case 'string':
      return [rootify(value), 1];
    case 'boolean':
      return [value, 1];
    case 'undefined':
      return [{ $undefined: true }, 1];
    case 'number':
      return [
        Number.isFinite(value) && !Object.is(value, -0)
          ? value
          : { $number: Object.is(value, -0) ? '-0' : String(value) },
        1,
      ];
    case 'bigint':
      return [{ $bigint: String(value) }, 1];
    case 'symbol': {
      const registered = Symbol.keyFor(value);
      return [
        registered === undefined
          ? { $symbol: rootify(String(value)) }
          : { $symbolFor: rootify(registered) },
        1,
      ];
    }
    default:
  }
  if (value === null) return [null, 1];
  if (walked.has(value)) return walked.get(value);
  if (open.has(value)) return fail(`${where} refers to itself, so its value cannot be compared`);
  open.add(value);
  let size = 1;
  const child = (v) => {
    const [r, n] = walk(v, where);
    size += n;
    if (size > MAX_NODES)
      fail(`${where} expands to more than ${MAX_NODES} values, so it cannot be compared`);
    return r;
  };
  // Reads the own keys that the main reading of a value leaves out, and never calls a getter.
  const rest = (skip) =>
    Reflect.ownKeys(value)
      .filter((k) => !skip(k))
      .map((k) => [rootify(keyName(k)), k])
      .sort(byName)
      .map(([name, k]) => {
        const d = Object.getOwnPropertyDescriptor(value, k);
        return 'value' in d
          ? [name, d.enumerable, 'value', child(d.value)]
          : [name, d.enumerable, 'accessor', sourceOf(d.get), sourceOf(d.set)];
      });
  const withRest = (main, skip) => {
    const entries = rest(skip);
    return entries.length ? { $value: main, $rest: entries } : main;
  };
  const tag = Object.prototype.toString.call(value);
  const proto = Object.getPrototypeOf(value);
  const none = () => false;
  let expected = Object.prototype;
  let result;
  // A value that claims a built-in type by prototype alone fails the type's own reads, so it cannot be compared.
  try {
    if (value instanceof RegExp) {
      expected = RegExp.prototype;
      result = withRest(
        { $regexp: rootifyRegexp(`/${value.source}/${value.flags}`) },
        (k) => k === 'lastIndex'
      );
    } else if (Array.isArray(value)) {
      expected = Array.prototype;
      result = withRest(
        Array.from({ length: value.length }, (_, i) =>
          i in value ? child(value[i]) : { $hole: true }
        ),
        (k) => k === 'length' || (typeof k === 'string' && INDEX.test(k))
      );
    } else if (value instanceof Map) {
      expected = Map.prototype;
      result = withRest({ $map: [...value].map(([k, v]) => [child(k), child(v)]) }, none);
    } else if (value instanceof Set) {
      expected = Set.prototype;
      result = withRest({ $set: [...value].map((v) => child(v)) }, none);
    } else if (value instanceof Date) {
      expected = Date.prototype;
      const time = Date.prototype.getTime.call(value);
      result = withRest(
        { $date: Number.isNaN(time) ? 'invalid' : new Date(time).toISOString() },
        none
      );
    } else if (BOXED[tag]) {
      expected = BOXED[tag].prototype;
      result = withRest(
        { $boxed: tag, $of: child(BOXED[tag].prototype.valueOf.call(value)) },
        (k) => k === 'length' || (typeof k === 'string' && INDEX.test(k))
      );
    } else if (value instanceof ArrayBuffer) {
      expected = ArrayBuffer.prototype;
      result = withRest(
        {
          $arrayBuffer: bytesOf(new Uint8Array(value)),
          $resizable: value.resizable,
          $maxByteLength: value.maxByteLength,
        },
        none
      );
    } else if (typeof SharedArrayBuffer === 'function' && value instanceof SharedArrayBuffer) {
      expected = SharedArrayBuffer.prototype;
      result = withRest(
        {
          $sharedArrayBuffer: bytesOf(new Uint8Array(value)),
          $growable: value.growable,
          $maxByteLength: value.maxByteLength,
        },
        none
      );
    } else if (value instanceof DataView) {
      expected = DataView.prototype;
      result = withRest({ $dataView: bytesOf(value) }, none);
    } else if (ArrayBuffer.isView(value)) {
      const kind = viewName.call(value);
      expected = globalThis[kind].prototype;
      result = withRest(
        { $typedArray: kind, $bytes: bytesOf(value) },
        (k) => typeof k === 'string' && INDEX.test(k)
      );
    } else if (typeof URL === 'function' && value instanceof URL) {
      expected = URL.prototype;
      result = withRest({ $url: rootify(value.href) }, none);
    } else if (typeof URLSearchParams === 'function' && value instanceof URLSearchParams) {
      expected = URLSearchParams.prototype;
      result = withRest(
        {
          $urlSearchParams: [...URLSearchParams.prototype.entries.call(value)].map(([k, v]) => [
            rootify(k),
            rootify(v),
          ]),
        },
        none
      );
    } else if (value instanceof Error) {
      expected = Error.prototype;
      const field = (k) => {
        const d = Object.getOwnPropertyDescriptor(value, k);
        if (!d) return { $none: true };
        return 'value' in d ? child(d.value) : { $accessor: [sourceOf(d.get), sourceOf(d.set)] };
      };
      result = withRest({ $error: [field('name'), field('message'), field('cause')] }, (k) =>
        ['stack', 'name', 'message', 'cause'].includes(k)
      );
    } else if (tag !== '[object Object]') {
      return fail(`${where} holds a ${tag} value, so it cannot be compared`);
    } else {
      result = withRest(
        Object.fromEntries(
          Object.keys(value)
            .map((k) => [keyOut(k), k])
            .sort(byName)
            .map(([name, k]) => {
              const d = Object.getOwnPropertyDescriptor(value, k);
              return [
                name,
                'value' in d ? child(d.value) : { $accessor: [sourceOf(d.get), sourceOf(d.set)] },
              ];
            })
        ),
        (k) => typeof k === 'string' && Object.prototype.propertyIsEnumerable.call(value, k)
      );
    }
  } catch {
    return fail(
      `${where} holds a value that is not the built-in type it claims, so it cannot be compared`
    );
  }
  if (proto !== expected) result = { $proto: protoTag(proto), $value: result };
  open.delete(value);
  const entry = [result, size];
  walked.set(value, entry);
  return entry;
};
const stable = (value, where) => JSON.stringify(walk(value, where)[0]);

const esc = (text) =>
  text.replace(
    /[\u0000-\u001f\u007f%=#,]/g,
    (c) => `%${c.charCodeAt(0).toString(16).padStart(2, '0')}`
  );

const identity = (value) => {
  if (value === undefined || value === null) return 'none';
  if (typeof value === 'string') return `name:${esc(value)}`;
  const meta = value.meta ?? {};
  if (meta.name || meta.version)
    return `meta:${esc(String(meta.name ?? ''))}@${esc(String(meta.version ?? ''))}`;
  if (value.name || value.version)
    return `own:${esc(String(value.name ?? ''))}@${esc(String(value.version ?? ''))}`;
  return 'anonymous-object';
};

const protoCache = new WeakMap();
const protoOpen = new Set();
// Hashes the methods and the data of a prototype chain so two classes with one name and other methods or values differ.
const protoSignature = (proto) => {
  if (proto === null || proto === Object.prototype) return 'end';
  if (protoCache.has(proto)) return protoCache.get(proto);
  if (protoOpen.has(proto))
    return fail('a prototype refers to itself, so its value cannot be compared');
  protoOpen.add(proto);
  const members = Reflect.ownKeys(proto)
    .map((k) => [keyName(k), k])
    .sort(byName)
    .map(([name, k]) => {
      const d = Object.getOwnPropertyDescriptor(proto, k);
      return 'value' in d
        ? [
            name,
            typeof d.value === 'function'
              ? sourceOf(d.value)
              : walk(d.value, `the prototype member ${name}`)[0],
          ]
        : [name, 'accessor', sourceOf(d.get), sourceOf(d.set)];
    });
  const signature = createHash('sha256')
    .update(JSON.stringify([members, protoSignature(Object.getPrototypeOf(proto))]))
    .digest('hex')
    .slice(0, 16);
  protoOpen.delete(proto);
  protoCache.set(proto, signature);
  return signature;
};

// Turns a parser or processor member into stable text, and stops on a cycle or an unreadable value.
const serial = (value, seen, what) => {
  if (value === undefined) return ['undefined'];
  if (value === null || typeof value === 'boolean') return value;
  if (typeof value === 'string') return ['string', rootify(value)];
  if (typeof value === 'number') return ['number', Object.is(value, -0) ? '-0' : String(value)];
  if (typeof value === 'bigint') return ['bigint', String(value)];
  if (typeof value === 'symbol') {
    const registered = Symbol.keyFor(value);
    return registered === undefined
      ? ['symbol', rootify(String(value))]
      : ['symbol-for', rootify(registered)];
  }
  if (typeof value !== 'object' && typeof value !== 'function') fail(`${what} cannot be read`);
  if (memo.has(value)) return memo.get(value);
  if (seen.has(value)) fail(`${what} refers to itself, so its value cannot be read`);
  seen.add(value);
  const sorted = (list) => list.map((v) => JSON.stringify(v)).sort();
  const tag = Object.prototype.toString.call(value);
  const proto = Object.getPrototypeOf(value);
  const kind = [
    tag,
    proto === null ? 'null' : String(proto.constructor && proto.constructor.name),
    protoSignature(proto),
  ];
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
    body = [
      'function',
      kind,
      sourceOf(value),
      own((k) => ['length', 'name', 'prototype', 'arguments', 'caller'].includes(k)),
    ];
  else if (value instanceof RegExp)
    body = [
      'regexp',
      kind,
      rootifyRegexp(`/${value.source}/${value.flags}`),
      own((k) => k === 'lastIndex'),
    ];
  else if (Array.isArray(value))
    body = [
      'array',
      kind,
      Array.from({ length: value.length }, (_, i) =>
        i in value ? serial(value[i], seen, what) : ['hole']
      ),
      own((k) => k === 'length' || isIndex(k)),
    ];
  else if (value instanceof Map)
    body = [
      'map',
      kind,
      sorted([...value].map(([k, v]) => [serial(k, seen, what), serial(v, seen, what)])),
      own(),
    ];
  else if (value instanceof Set)
    body = ['set', kind, sorted([...value].map((v) => serial(v, seen, what))), own()];
  else if (value instanceof Date)
    body = ['date', kind, Number.isNaN(value.getTime()) ? 'invalid' : value.toISOString(), own()];
  else if (ArrayBuffer.isView(value))
    body = [
      'view',
      kind,
      [...new Uint8Array(value.buffer, value.byteOffset, value.byteLength)],
      own(isIndex),
    ];
  else if (
    value instanceof ArrayBuffer ||
    (typeof SharedArrayBuffer === 'function' && value instanceof SharedArrayBuffer)
  )
    body = ['buffer', kind, [...new Uint8Array(value)], own()];
  else if (typeof URL === 'function' && value instanceof URL)
    body = ['url', kind, rootify(value.href), own()];
  else if (value instanceof Error)
    body = [
      'error',
      kind,
      rootify(String(value.name)),
      rootify(String(value.message)),
      'cause' in value ? serial(value.cause, seen, what) : ['no-cause'],
      own((k) => ['stack', 'message', 'cause'].includes(k)),
    ];
  else if (
    [
      '[object Number]',
      '[object String]',
      '[object Boolean]',
      '[object BigInt]',
      '[object Symbol]',
    ].includes(tag)
  )
    body = [
      'boxed',
      kind,
      serial(value.valueOf(), seen, what),
      own((k) => k === 'length' || isIndex(k)),
    ];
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
    sources[name] = rootify(source);
  }
  let keys;
  let values;
  try {
    keys = Object.keys(value).sort();
    values = serial(value, new Set(), what);
  } catch {
    fail(`${what} cannot be read`);
  }
  return createHash('sha256')
    .update(JSON.stringify({ keys, sources, values }))
    .digest('hex')
    .slice(0, 24);
};

const languageId = (value, what) => {
  if (value === undefined || value === null) return 'none';
  if (typeof value === 'string') return `name:${value}`;
  const source = (_key, member) =>
    typeof member === 'function' ? rootify(Function.prototype.toString.call(member)) : member;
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
