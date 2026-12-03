// Pattern, reason and output helpers for the .jscpd.json reader. The body below the header is a copy of the same lines in check-exclude-reasons.mjs; the test suite compares the two.
// Reduce an entry to a plain pattern as norm_pat in check-exclude-rules.sh does: no !, ^, $, ./ or //, globs for regex.
export function normPat(x) {
  let p = String(x).replace(/^!/, '').replace(/^\^/, '').replace(/\$$/, '');
  p = p.split('\\.').join('.').split('.*').join('*');
  while (p.includes('//') || p.includes('/./')) p = p.split('//').join('/').split('/./').join('/');
  while (p.startsWith('./') || p.startsWith('/')) p = p.startsWith('./') ? p.slice(2) : p.slice(1);
  if (p === '.') p = '';
  return p.replace(/\/$/, '');
}
export const defaults = new Set(
  (process.env.TC_EXCLUDE_DEFAULTS || '').split('\n').filter(Boolean).map(normPat)
);
defaults.delete('');
const REASON = /^reason:\s+\S+(\s+\S+){2,}\s*$/;
const PLACEHOLDERS = new Set(
  (process.env.TC_REASON_PLACEHOLDERS || '').split('\n').filter(Boolean)
);
// A reason: 3+ different words of 3+ letters, not a repeated letter, not a path segment of the entries, no placeholder.
export function validReason(text, entries = []) {
  if (!REASON.test(text)) return false;
  const words = text
    .slice('reason:'.length)
    .split(/[\s,;"`()]+/)
    .map((w) => w.replace(/[.:!?]+$/, '').toLowerCase())
    .filter(Boolean);
  if (words.some((w) => PLACEHOLDERS.has(w))) return false;
  const segs = new Set(
    entries
      .flatMap((e) =>
        String(e)
          .toLowerCase()
          .split(/[/*{}, !]+/)
      )
      .filter(Boolean)
  );
  const good = words.filter((w) => {
    if (!/^[a-z][a-z'-]*$/.test(w)) return false;
    const letters = w.replace(/[^a-z]/g, '');
    return letters.length >= 3 && new Set(letters).size > 1 && !segs.has(w);
  });
  return new Set(good).size >= 3;
}
const clean = (s) => String(s).replace(/[\t\r\n]+/g, ' ');
export const emit = (...fields) => console.log(fields.map(clean).join('\t'));
