// Reader for a .jscpd.json in a project that has no typescript, so a Python project needs no node packages.
// It takes the input forms the typescript reader takes (// and /* */ comments, trailing commas) and prints the same records as scan.mjs.
// Only a whole-line // comment above an entry counts as a reason.
import fs from 'node:fs';
import path from 'node:path';

// The pattern and reason helpers are read from scan.mjs, so there is one copy of them.
const here = path.dirname(new URL(import.meta.url).pathname);
const src = fs.readFileSync(path.join(here, 'scan.mjs'), 'utf8');
const from = src.indexOf('// Reduce an entry');
const to = src.indexOf('\n', src.indexOf('const emit = '));
if (from < 0 || to < 0) {
  console.log('X\t.jscpd.json\t1\tthe JS config scanner failed');
  process.exit(0);
}
const helpers = `import fs from 'node:fs';\n${src.slice(from, to)}\nexport { normPat, defaults, validReason, emit };\n`;
const { normPat, defaults, validReason, emit } = await import(`data:text/javascript;base64,${Buffer.from(helpers).toString('base64')}`);

const DYNAMIC = 'is built dynamically (spread, variable or call); write it as a literal array of strings so each entry can carry a reason';
const TRACKED = new Set(['exclude', 'include', 'coveragePathIgnorePatterns', 'collectCoverageFrom', 'mutate', 'ignorePatterns', 'excludedMutations', 'ignore', 'coverage', 'test', 'thresholds', 'mutator']);

class Bad extends Error {
  constructor(line) {
    super('syntax');
    this.line = line;
  }
}

// parse: a small JSON reader with comments and trailing commas; nodes carry their line, whole-line // comments go to commentAt.
function parse(text) {
  let i = 0;
  let line = 1;
  const commentAt = new Map();
  const ws = () => {
    for (;;) {
      const c = text[i];
      if (c === '\n') {
        line++;
        i++;
      } else if (c === ' ' || c === '\t' || c === '\r' || c === '﻿') i++;
      else if (c === '/' && text[i + 1] === '/') {
        const start = i;
        const blank = /^[ \t]*$/.test(text.slice(text.lastIndexOf('\n', i - 1) + 1, i));
        while (i < text.length && text[i] !== '\n') i++;
        if (blank) commentAt.set(line, text.slice(start + 2, i).trim());
      } else if (c === '/' && text[i + 1] === '*') {
        const end = text.indexOf('*/', i + 2);
        if (end < 0) throw new Bad(text.split('\n').length);
        for (const ch of text.slice(i, end + 2)) if (ch === '\n') line++;
        i = end + 2;
      } else return;
    }
  };
  const str = () => {
    const start = i;
    const at = line;
    i++;
    while (i < text.length && text[i] !== '"') {
      if (text[i] === '\n') throw new Bad(at);
      i += text[i] === '\\' ? 2 : 1;
    }
    if (i >= text.length) throw new Bad(at);
    i++;
    try {
      return JSON.parse(text.slice(start, i));
    } catch {
      throw new Bad(at);
    }
  };
  const value = () => {
    ws();
    const c = text[i];
    const at = line;
    if (c === '{') {
      i++;
      const props = [];
      for (;;) {
        ws();
        if (text[i] === '}') {
          i++;
          return { t: 'obj', line: at, props };
        }
        if (text[i] !== '"') throw new Bad(line);
        const keyLine = line;
        const key = str();
        ws();
        if (text[i] !== ':') throw new Bad(line);
        i++;
        props.push({ key, keyLine, val: value() });
        ws();
        if (text[i] === ',') i++;
        else if (text[i] !== '}') throw new Bad(line);
      }
    }
    if (c === '[') {
      i++;
      const items = [];
      for (;;) {
        ws();
        if (text[i] === ']') {
          i++;
          return { t: 'arr', line: at, items };
        }
        items.push(value());
        ws();
        if (text[i] === ',') i++;
        else if (text[i] !== ']') throw new Bad(line);
      }
    }
    if (c === '"') return { t: 'str', line: at, v: str() };
    const m = /^(-?\d+(\.\d+)?([eE][+-]?\d+)?|true|false|null)/.exec(text.slice(i));
    if (!m) throw new Bad(line);
    i += m[0].length;
    return { t: 'other', line: at };
  };
  const root = value();
  ws();
  if (i < text.length) throw new Bad(line);
  return { root, commentAt };
}

function scanJscpdPlain(file, abs) {
  let parsed;
  try {
    parsed = parse(fs.readFileSync(abs, 'utf8'));
  } catch (err) {
    if (err instanceof Bad) emit('X', file, err.line, 'config has a syntax error, so it cannot be read');
    else emit('X', file, 1, 'the config could not be read');
    return;
  }
  const { root, commentAt } = parsed;
  if (root.t !== 'obj') {
    emit('X', file, 1, 'JSON config root is not an object, so it cannot be read');
    return;
  }
  const isDefault = (t) => defaults.has(normPat(t));
  const hasReason = (line, entries) => validReason(commentAt.get(line) || '', entries);
  const ignoreList = (prop) => {
    const v = prop.val;
    if (v.t === 'str') return [{ text: v.v, line: v.line }];
    if (v.t !== 'arr') {
      emit('X', file, prop.keyLine, `the jscpd ignore list ${DYNAMIC}`);
      return null;
    }
    const items = [];
    for (const el of v.items) {
      if (el.t !== 'str') {
        emit('X', file, el.line, `the jscpd ignore list ${DYNAMIC}`);
        return null;
      }
      items.push({ text: el.v, line: el.line });
    }
    return items;
  };
  const walk = (node) => {
    if (node.t === 'arr') {
      for (const el of node.items) walk(el);
      return;
    }
    if (node.t !== 'obj') return;
    const seen = new Set();
    for (const p of node.props) {
      if (TRACKED.has(p.key)) {
        if (seen.has(p.key)) emit('X', file, p.keyLine, `the key '${p.key}' appears twice in one object, so a reason above one of them proves nothing; keep one`);
        seen.add(p.key);
      }
    }
    for (const p of node.props) {
      if (p.key === 'ignore') {
        const items = ignoreList(p);
        if (items) {
          const own = items.filter((it) => !isDefault(it.text));
          const perLine = new Map();
          for (const it of own) perLine.set(it.line, (perLine.get(it.line) || 0) + 1);
          for (const it of items) {
            let status;
            if (isDefault(it.text)) status = 'default';
            else if (perLine.get(it.line) > 1) status = 'shared';
            else if (hasReason(it.line - 1, [it.text]) || (own.length === 1 && hasReason(p.keyLine - 1, [own[0].text]))) status = 'reason';
            else status = 'none';
            emit('E', file, it.line, 'cpd-ignore', it.text, status);
          }
        }
      } else walk(p.val);
    }
  };
  walk(root);
}

const rootArg = process.argv.indexOf('--root');
const root = rootArg >= 0 ? path.resolve(process.argv[rootArg + 1]) : process.cwd();
for (const f of process.argv.slice(2).filter((a, k, all) => a !== '--root' && all[k - 1] !== '--root')) scanJscpdPlain(f, path.resolve(root, f));
