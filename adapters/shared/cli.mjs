#!/usr/bin/env node
// cli.mjs — exit-code front end of the guard core, for any harness that can run a command.
// Input: the neutral JSON of core.mjs on stdin. Exit 0 allows; exit 2 blocks, with the one-line message on stderr.
// The root is resolved to the project root (git toplevel); any failure of the core blocks.
import { judgeSafe, failClosed, resolveRoot } from "./core.mjs";

let raw = "";
for await (const c of process.stdin) raw += c;
let r;
try {
  const input = JSON.parse(raw);
  if (!input || typeof input !== "object" || Array.isArray(input)) throw new Error("guard input is not a JSON object");
  r = await judgeSafe(typeof input.root === "string" && input.root ? { ...input, root: resolveRoot(input.root) } : input);
} catch (e) {
  r = failClosed(e);
}
if (r.block) { process.stderr.write(`${r.message}\n`); process.exit(2); }
