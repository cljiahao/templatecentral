#!/usr/bin/env node
// hook.mjs — Codex CLI shim over the tool-neutral guard core (adapters/shared/core.mjs). Payload and exit-code
// contract: https://learn.chatgpt.com/docs/hooks (exit 2 + stderr blocks PreToolUse and UserPromptSubmit and
// continues a Stop; a Stop that exits 0 wants JSON on stdout). The rules live in the core.
import path from "node:path";
import { fileURLToPath } from "node:url";
import { judgeSafe, failClosed, resolveRoot } from "../shared/core.mjs";

// Paths a Codex apply_patch patch touches (grammar: codex-rs/apply-patch/src/parser.rs in the Codex repository).
const patchPaths = (t) => String(t ?? "").split("\n").map((l) => l.match(/^\*\*\* (?:Add File|Update File|Delete File|Move to): (.+?)\r?$/)?.[1]).filter(Boolean);

// Payload → neutral input, or null when the event needs no guard. Paths and workdirs are made absolute
// against the session cwd; the root is the project root, so a subdirectory session still guards the whole project.
function toInput(p) {
  const cwd = typeof p.cwd === "string" && p.cwd ? p.cwd : process.cwd();
  const root = resolveRoot(cwd);
  const t = p.tool_input && typeof p.tool_input === "object" ? p.tool_input : {};
  const abs = (f) => (typeof f === "string" && f ? path.resolve(cwd, f) : undefined);
  if (p.hook_event_name === "UserPromptSubmit") return { kind: "prompt", text: p.prompt };
  if (p.hook_event_name === "Stop") return { kind: "stop", root, stopHookActive: p.stop_hook_active === true };
  if (p.hook_event_name !== "PreToolUse") return null;
  if (p.tool_name === "Bash") return { kind: "bash", command: t.command, cwd: abs(t.workdir || t.cwd) || cwd, root };
  if (p.tool_name === "apply_patch") return { kind: "write", paths: typeof t.command === "string" ? patchPaths(t.command).map(abs) : [], root };
  if (["Edit", "Write", "MultiEdit"].includes(p.tool_name)) return { kind: "write", paths: [t.path, t.file_path, t.filePath].map(abs), root };
  return null;
}

// Returns { code, stdout, stderr }. An unreadable payload, or any failure, blocks.
async function run(raw, opts) {
  let p;
  try { p = JSON.parse(raw || "{}"); } catch { p = null; }
  if (!p || typeof p !== "object" || Array.isArray(p)) return { code: 2, stdout: "", stderr: "[templatecentral] BLOCKED: hook payload is not valid JSON; refusing to guess.\n" };
  let r;
  try {
    const input = toInput(p);
    r = input ? await judgeSafe(input, opts?.env?.(input.root)) : { block: false };
  } catch (e) {
    r = failClosed(e);
  }
  if (r.block) return { code: 2, stdout: "", stderr: `${r.message}\n` };
  return { code: 0, stdout: p.hook_event_name === "Stop" ? "{}\n" : "", stderr: "" };
}
export default run;

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  let raw = "";
  for await (const c of process.stdin) raw += c;
  const r = await run(raw);
  process.stdout.write(r.stdout);
  process.stderr.write(r.stderr);
  process.exit(r.code);
}
