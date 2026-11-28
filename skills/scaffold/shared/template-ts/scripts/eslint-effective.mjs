#!/usr/bin/env node
// Effective eslint rules per file, for scripts/gate-ratchet.sh: eslint-effective.mjs <config-dir>, file paths relative to that folder on stdin, one per line.
// Loads eslint from the folder's own node_modules with eslint.config.(mjs|js|cjs) as the config, asks it for the config of each file, and prints one tab-separated line per file: the path, then IGNORED, or every rule whose severity is error as rule=2:<options as JSON>, sorted by rule name.
// Any failure (no eslint, no config, a config that throws) exits non-zero with the reason on stderr, so the ratchet fails closed.
import { existsSync, readFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';

const fail = (message) => {
  process.stderr.write(`eslint-effective: ${message}\n`);
  process.exit(2);
};

const dir = process.argv[2];
if (!dir) fail('usage: eslint-effective.mjs <config-dir> < file-list');
const root = path.resolve(dir);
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

const files = readFileSync(0, 'utf8')
  .split('\n')
  .filter((l) => l !== '');
try {
  const eslint = new ESLint({ cwd: root, overrideConfigFile: config });
  const out = [];
  for (const file of files) {
    const effective = await eslint.calculateConfigForFile(path.join(root, file));
    if (!effective) {
      out.push(`${file}\tIGNORED`);
      continue;
    }
    const errors = [];
    for (const [rule, value] of Object.entries(effective.rules ?? {})) {
      const [severity, ...options] = Array.isArray(value) ? value : [value];
      if (severity === 2 || severity === 'error')
        errors.push(`${rule}=2:${JSON.stringify(options)}`);
    }
    errors.sort();
    out.push([file, ...errors].join('\t'));
  }
  process.stdout.write(out.length ? `${out.join('\n')}\n` : '');
} catch (error) {
  fail(`${error && error.message ? error.message : error}`);
}
