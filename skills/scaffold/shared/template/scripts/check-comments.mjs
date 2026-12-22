// Reader for check-comments.sh: path<TAB>ranges on stdin, findings on stdout; a line scan, limits in the driver header.
import fs from 'node:fs';

const argv = process.argv.slice(2);
const num = (flag) => Number(argv[argv.indexOf(flag) + 1]);
const MAX = num('--max'),
  MAX_LINE = num('--max-line'),
  MAX_REASON = num('--max-reason'),
  MAX_TAGS = num('--max-tags');
if (argv.includes('--root')) process.chdir(argv[argv.indexOf('--root') + 1]);
if (!(MAX >= 1 && MAX_LINE >= 1 && MAX_REASON >= 1 && MAX_TAGS >= 1)) {
  process.stderr.write(
    'check-comments: internal: --max, --max-line, --max-reason and --max-tags must be positive numbers\n'
  );
  process.exit(2);
}

const DECL =
  /^(?:(?:export|declare|abstract|async|function|class|interface|type|enum|namespace|const|let|var)\b|@)/;
const DIRECTIVE =
  /^(eslint-|@ts-|prettier-ignore|istanbul |c8 |v8 |biome-ignore|gitleaks:allow|@vitest-environment|@jest-environment|\/?\s*<reference|[#@]?__PURE__|@vite-ignore|webpack|#(end)?region)/;
const SUPPRESS =
  /^(eslint-disable|@ts-ignore|@ts-expect-error|@ts-nocheck|istanbul ignore|c8 ignore|v8 ignore|biome-ignore|gitleaks:allow)/;
const REASON = /(?:\s--\s+|^@ts-[\w-]+\s+|^biome-ignore\s+\S+:\s*)(\S.*)$/;
const LICENCE =
  /^(Copyright|\(c\)|SPDX-License-Identifier:|Licensed under|Permission is hereby|Redistribution and use|This Source Code Form|The MIT License|Apache License)/;
const ASIDE = /(^|\s)\([^()]*\S[^()]*\)/;
const MAX_LICENCE_LINES = 40;
const FIX = 'Fix: move it on its own line directly above a top-level declaration, or delete it.';

// Splits a file into comment pieces and the set of lines that hold code.
function scan(lines) {
  const items = [],
    code = new Set();
  let inBlk = false,
    inTpl = false;
  lines.forEach((raw, i) => {
    const n = i + 1;
    let has = false,
      q = '',
      j = 0;
    const push = (text) =>
      items.push({ line: n, text: text.trim(), own: !has, col: raw.search(/\S/) });
    if (n === 1 && raw.startsWith('#!')) return;
    if (inTpl) code.add(n);
    while (j < raw.length) {
      const c = raw[j],
        d = raw[j + 1];
      if (inBlk) {
        const e = raw.indexOf('*/', j);
        push(raw.slice(j, e < 0 ? raw.length : e).replace(/^\s*\*+\s?/, ''));
        if (e < 0) return;
        inBlk = false;
        j = e + 2;
        continue;
      }
      if (inTpl) {
        if (c === '\\') j++;
        else if (c === '`') inTpl = false;
        j++;
        continue;
      }
      if (q) {
        if (c === '\\') j++;
        else if (c === q) q = '';
        j++;
        continue;
      }
      if (c === ' ' || c === '\t') {
        j++;
        continue;
      }
      if (
        c === '/' &&
        d === '/' &&
        raw[j - 1] !== ':' &&
        !/<[A-Za-z][^<>]*>[^<]*$/.test(raw.slice(0, j))
      ) {
        push(raw.slice(j + 2));
        return;
      }
      if (c === '/' && d === '*') {
        inBlk = true;
        j += 2;
        continue;
      }
      has = true;
      code.add(n);
      if (c === '"' || c === "'") q = c;
      else if (c === '`') inTpl = true;
      j++;
    }
  });
  return { items, code };
}

function changedSet(spec) {
  if (spec === 'all') return () => true;
  const s = new Set();
  for (const r of spec.split(',')) {
    const [a, b] = r.split('-').map(Number);
    for (let k = a; k <= b; k++) s.add(k);
  }
  return (n) => s.has(n);
}

function reasonFinding(it) {
  if (!SUPPRESS.test(it.text)) return null;
  const m = REASON.exec(it.text);
  if (!m || m[1].split(/\s+/).filter((w) => /[A-Za-z]/.test(w)).length < 3)
    return [
      'directive',
      'suppressing directive without a reason. Fix: add " -- reason" of at least three words (after @ts-ignore and @ts-expect-error: the reason as text).',
    ];
  if (m[1].length > MAX_REASON)
    return [
      'length',
      `directive reason is ${m[1].length} characters, limit ${MAX_REASON}. Fix: shorten the reason.`,
    ];
  return null;
}

function judge(path, spec, out) {
  const lines = fs.readFileSync(path, 'utf8').replace(/^﻿/, '').split(/\r?\n/);
  const { items, code } = scan(lines);
  const changed = changedSet(spec);
  const first = Math.min(...code, Infinity);
  const flag = (line, rule, msg) =>
    out.push([path, line, `${path}:${line}: comments/${rule}: ${msg}`]);
  const chains = [];
  for (const it of items) {
    const isDir = DIRECTIVE.test(it.text);
    if (isDir && changed(it.line)) {
      const f = reasonFinding(it);
      if (f) flag(it.line, f[0], f[1]);
    }
    if (!it.own) {
      if (!isDir && it.text && changed(it.line))
        flag(
          it.line,
          'trailing',
          'comment shares a line with code. Fix: move it on its own line above the declaration it explains, or delete it.'
        );
      continue;
    }
    const last = chains[chains.length - 1];
    if (last && last[last.length - 1].line === it.line - 1) last.push(it);
    else chains.push([it]);
  }
  let topCount = 0,
    topChains = 0,
    topLine = 0,
    topChanged = false;
  for (const chain of chains) {
    const prose = chain.filter((it) => it.text && !DIRECTIVE.test(it.text));
    if (!prose.length) continue;
    const top = chain[0].line < first;
    const touched = chain.some((it) => changed(it.line));
    if (top && LICENCE.test(prose[0].text) && prose.length <= MAX_LICENCE_LINES) continue;
    const end = chain[chain.length - 1].line;
    if (touched && !top && !(chain[0].col === 0 && code.has(end + 1) && DECL.test(lines[end])))
      flag(
        chain[0].line,
        'placement',
        `comment is not in the top-of-file block or directly above a top-level declaration. ${FIX}`
      );
    const tags = prose.filter((it) => /^@\w+/.test(it.text)).length;
    const text = prose.length - tags;
    if (touched && (text > MAX || tags > MAX_TAGS))
      flag(
        chain[0].line,
        'length',
        `comment block is ${text} lines (${tags} tag lines), limit ${MAX} (${MAX_TAGS} tags). Fix: cut it.`
      );
    if (top) {
      topChains++;
      topCount += text;
      topLine = topLine || prose[0].line;
      topChanged ||= touched;
    }
    const joined = prose.map((it) => it.text).join(' ');
    if (touched && /^[([{]/.test(joined) && /[)\]}]$/.test(joined))
      flag(
        prose[0].line,
        'bracketed',
        'comment is wholly in brackets. Fix: write a plain sentence.'
      );
    else
      for (const it of prose)
        if (changed(it.line) && ASIDE.test(it.text))
          flag(
            it.line,
            'aside',
            'parenthetical aside in a comment. Fix: make it a plain sentence, or delete it.'
          );
    for (const it of prose)
      if (changed(it.line) && it.text.length > MAX_LINE)
        flag(
          it.line,
          'length',
          `comment line is ${it.text.length} characters, limit ${MAX_LINE}. Fix: cut it.`
        );
  }
  if (topChains > 1 && topCount > MAX && topChanged)
    flag(
      topLine,
      'length',
      `comments before the first code total ${topCount} lines, limit ${MAX}. Fix: cut them; only a licence header is exempt.`
    );
}

const out = [];
for (const spec of fs.readFileSync(0, 'utf8').split('\n')) {
  if (!spec) continue;
  const tab = spec.lastIndexOf('\t');
  try {
    judge(spec.slice(0, tab), spec.slice(tab + 1), out);
  } catch (e) {
    process.stderr.write(`check-comments: cannot read ${spec.slice(0, tab)}: ${e.message}\n`);
    process.exit(2);
  }
}
out.sort((a, b) => (a[0] < b[0] ? -1 : a[0] > b[0] ? 1 : a[1] - b[1]));
for (const f of out) process.stdout.write(`${f[2]}\n`);
process.exit(out.length ? 1 : 0);
