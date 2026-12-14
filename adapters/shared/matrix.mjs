// matrix.mjs — runs the OpenCode block/allow matrix (adapters/opencode/hooks.test.mjs) against another
// implementation, so Codex and Pi are held to the same cases without a second copy of them.
// `plugin` has the OpenCode plugin shape: ({ directory, $ }) → { "tool.execute.before": (input, { args }) → throws to block }.
// Returns { pass, fail }; the matrix prints each failing case itself.
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const SRC = path.join(path.dirname(fileURLToPath(import.meta.url)), "..", "opencode", "hooks.test.mjs");
const IMPORT_LINE = 'import plugin from "./templatecentral.plugin.js";';
const TAIL = /\nconsole\.log\(`\\nHook matrix:[^\n]*\nprocess\.exit\(fail \? 1 : 0\);\s*$/;

export async function runMatrix(plugin) {
  const src = fs.readFileSync(SRC, "utf8");
  if (!src.includes(IMPORT_LINE) || !TAIL.test(src)) throw new Error("opencode/hooks.test.mjs changed shape; update adapters/shared/matrix.mjs");
  const body = src.replace(IMPORT_LINE, "const plugin = globalThis.__tcPlugin;").replace(TAIL, "\nexport const result = { pass, fail };\n");
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "tc-matrix-"));
  const file = path.join(dir, "matrix.mjs");
  fs.writeFileSync(file, body);
  globalThis.__tcPlugin = plugin;
  try {
    return (await import(pathToFileURL(file).href)).result;
  } finally {
    delete globalThis.__tcPlugin;
    fs.rmSync(dir, { recursive: true, force: true });
  }
}
