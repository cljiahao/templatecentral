// index.js — Pi shim over the tool-neutral guard core (adapters/shared/core.mjs). A Pi extension: a default
// factory that receives the ExtensionAPI (packages/coding-agent/docs/extensions.md in the Pi repository). It maps
// tool_call / input / agent_before_settle to the core's input; the rules live in the core. Pi treats a throwing
// tool_call handler as a block, and so does every handler here: a failure never allows. Keep helpers
// un-exported: Pi calls the default export only.
import path from "node:path";
import { judgeSafe, failClosed, resolveRoot } from "../shared/core.mjs";

export default function (pi) {
  let continued = false; // a failed gate fed back once; the next settle passes stopHookActive so it cannot loop
  const env = (root) => ({
    root,
    branchAt: async (dir) => {
      try { const r = await pi.exec("git", ["-C", dir, "rev-parse", "--abbrev-ref", "HEAD"], { timeout: 10000 }); return r.code === 0 ? String(r.stdout).trim() : null; } catch { return null; }
    },
    isDir: async (dir) => { try { return (await pi.exec("test", ["-d", dir], { timeout: 10000 })).code === 0; } catch { return false; } },
  });
  const cwdOf = (ctx) => path.resolve(ctx?.cwd || process.cwd());

  pi.on("tool_call", async (event, ctx) => {
    try {
      const t = event.input && typeof event.input === "object" ? event.input : {};
      const cwd = cwdOf(ctx);
      const root = resolveRoot(cwd);
      const abs = (f) => (typeof f === "string" && f ? path.resolve(cwd, f) : undefined);
      let input = null;
      if (event.toolName === "write" || event.toolName === "edit") input = { kind: "write", paths: [t.path, t.file_path, t.filePath].map(abs), root };
      else if (event.toolName === "bash" || typeof t.command === "string") input = { kind: "bash", command: t.command, cwd: abs(t.workdir || t.cwd) || cwd, root };
      if (!input) return;
      const r = await judgeSafe(input, env(root));
      if (r.block) return { block: true, reason: r.message };
    } catch (e) {
      return { block: true, reason: failClosed(e).message };
    }
  });

  pi.on("input", async (event, ctx) => {
    let r;
    try { r = await judgeSafe({ kind: "prompt", text: event.text }); } catch (e) { r = failClosed(e); }
    if (!r.block) return { action: "continue" };
    // `handled` skips the agent, so nothing reaches the model. The notice shows only when a UI offers one.
    try { if (ctx?.hasUI && typeof ctx.ui?.notify === "function") ctx.ui.notify(r.message, "error"); } catch { /* the block stands */ }
    return { action: "handled" };
  });

  pi.on("agent_before_settle", async (event, ctx) => {
    if (ctx?.signal?.aborted) return;
    let r;
    try { r = await judgeSafe({ kind: "stop", root: resolveRoot(cwdOf(ctx)), stopHookActive: continued }); } catch (e) { r = failClosed(e); }
    continued = r.block;
    if (!r.block) return;
    return { entries: [...(event.entries || []), { type: "custom_message", customType: "templatecentral-stop-gate", content: r.message, display: false }], continue: true };
  });
}
