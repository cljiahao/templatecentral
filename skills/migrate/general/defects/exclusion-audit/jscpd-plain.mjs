// Reader for a .jscpd.json in a project that has no typescript: JSON.parse only, so a Python project needs no node packages.
// Same output records as scan.mjs. Whole-line // comments count as reasons.
import fs from 'node:fs';
import path from 'node:path';


// Reduce an entry to a plain pattern as norm_pat in check-exclude-rules.sh does: no !, ^, $, ./ or //, globs for regex.
function normPat(x) {
  let p = String(x).replace(/^!/, '').replace(/^\^/, '').replace(/\$$/, '');
  p = p.split('\\.').join('.').split('.*').join('*');
  while (p.includes('//') || p.includes('/./')) p = p.split('//').join('/').split('/./').join('/');
  while (p.startsWith('./') || p.startsWith('/')) p = p.startsWith('./') ? p.slice(2) : p.slice(1);
  if (p === '.') p = '';
  return p.replace(/\/$/, '');
}
const defaults = new Set((process.env.TC_EXCLUDE_DEFAULTS || '').split('\n').filter(Boolean).map(normPat));
defaults.delete('');
const REASON = /^reason:\s+\S+(\s+\S+){2,}\s*$/;
const PLACEHOLDERS = new Set((process.env.TC_REASON_PLACEHOLDERS || '').split('\n').filter(Boolean));
// A reason: 3+ different words of 3+ letters, not a repeated letter, not a path segment of the entries, no placeholder.
function validReason(text, entries = []) {
  if (!REASON.test(text)) return false;
  const words = text.slice('reason:'.length).split(/[\s,;"`()]+/).map((w) => w.replace(/[.:!?]+$/, '').toLowerCase()).filter(Boolean);
  if (words.some((w) => PLACEHOLDERS.has(w))) return false;
  const segs = new Set(entries.flatMap((e) => String(e).toLowerCase().split(/[/*{}, !]+/)).filter(Boolean));
  const good = words.filter((w) => {
    if (!/^[a-z][a-z'-]*$/.test(w)) return false;
    const letters = w.replace(/[^a-z]/g, '');
    return letters.length >= 3 && new Set(letters).size > 1 && !segs.has(w);
  });
  return new Set(good).size >= 3;
}
const clean = (s) => String(s).replace(/[\t\r\n]+/g, ' ');
const emit = (...fields) => console.log(fields.map(clean).join('\t'));
// scanJscpdPlain reads a .jscpd.json with no typescript: whole-line // comments are reasons, the ignore list must be a literal array.
function scanJscpdPlain(file, abs) {
  const lines = fs.readFileSync(abs, 'utf8').split('\n');
  const commentAt = new Map();
  const stripped = lines.map((l, i) => {
    if (/^[ \t]*\/\//.test(l)) {
      commentAt.set(i + 1, l.replace(/^[ \t]*\/\//, '').trim());
      return '';
    }
    return l;
  });
  let cfg = null;
  try {
    cfg = JSON.parse(stripped.join('\n'));
  } catch {
    emit('X', file, 1, 'config has a syntax error, so it cannot be read');
    return;
  }
  if (!cfg || typeof cfg !== 'object' || Array.isArray(cfg)) {
    emit('X', file, 1, 'JSON config root is not an object, so it cannot be read');
    return;
  }
  if (!Object.prototype.hasOwnProperty.call(cfg, 'ignore')) return;
  const keyAt = stripped.findIndex((l) => /^\s*"ignore"\s*:/.test(l));
  const keyLine = keyAt + 1;
  const list = cfg.ignore;
  if (keyAt < 0 || !Array.isArray(list) || !list.every((v) => typeof v === 'string')) {
    emit('X', file, keyLine || 1, 'the jscpd ignore list is built dynamically (spread, variable or call); write it as a literal array of strings so each entry can carry a reason');
    return;
  }
  let at = keyAt;
  const items = list.map((text) => {
    const needle = JSON.stringify(text);
    while (at < stripped.length && !stripped[at].includes(needle)) at++;
    return { text, line: at + 1 };
  });
  const isDefault = (t) => defaults.has(normPat(t));
  const own = items.filter((it) => !isDefault(it.text));
  const perLine = new Map();
  for (const it of own) perLine.set(it.line, (perLine.get(it.line) || 0) + 1);
  const hasReason = (line, entries) => validReason(commentAt.get(line) || '', entries);
  for (const it of items) {
    let status;
    if (isDefault(it.text)) status = 'default';
    else if (perLine.get(it.line) > 1) status = 'shared';
    else if (hasReason(it.line - 1, [it.text]) || (own.length === 1 && hasReason(keyLine - 1, [own[0].text]))) status = 'reason';
    else status = 'none';
    emit('E', file, it.line, 'cpd-ignore', it.text, status);
  }
}

const root = process.argv.includes('--root') ? path.resolve(process.argv[process.argv.indexOf('--root') + 1]) : process.cwd();
for (const f of process.argv.slice(2).filter((a, i, all) => a !== '--root' && all[i - 1] !== '--root')) scanJscpdPlain(f, path.resolve(root, f));
