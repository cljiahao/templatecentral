// Probe for scripts/ts-size-rules.real.test.sh: each construct below must trip at least one seeded rule (unusedLocalAndParam also trips no-unused-vars).
// It is copied into a fresh scaffold as src/probe.ts and is never part of a seeded project.

export function tooManyParams(a: number, b: number, c: number, d: number, e: number, f: number, g: number, h: number): number {
  return a + b + c + d + e + f + g + h;
}

export function tooManyStatements(): number {
  let a = 0;
  a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++; a++;
  return a;
}

export function tooComplex(n: number): number {
  let r = 0;
  if (n === 1) r++;
  if (n === 2) r++;
  if (n === 3) r++;
  if (n === 4) r++;
  if (n === 5) r++;
  if (n === 6) r++;
  if (n === 7) r++;
  if (n === 8) r++;
  if (n === 9) r++;
  if (n === 10) r++;
  if (n === 11) r++;
  if (n === 12) r++;
  if (n === 13) r++;
  if (n === 14) r++;
  if (n === 15) r++;
  return r;
}

export function tooDeep(n: number): number {
  if (n > 0) {
    if (n > 1) {
      if (n > 2) {
        if (n > 3) {
          if (n > 4) {
            return n;
          }
        }
      }
    }
  }
  return 0;
}

export function unusedLocalAndParam(used: number, unusedParam: number): number {
  const unusedLocal = 1;
  return used;
}

export class UninitialisedProperty {
  name: string;
}
