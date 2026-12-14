// templatecentral.plugin.js — OpenCode shim over the tool-neutral guard core (adapters/shared/core.mjs).
// It maps OpenCode's tool args to the core's input and throws on a block; the rules live in the core.
// Keep every helper UN-exported: OpenCode calls each named export as a plugin factory. Tool-arg key names
// are read defensively because OpenCode's tool-arg shape can shift between versions.
import path from "node:path";
import { judge } from "../shared/core.mjs";

export default async ({ directory, $ }) => {
  const root = path.posix.resolve(directory || ".");
  const env = {
    root,
    branchAt: async (dir) => {
      try { return (await $`git -C ${dir} rev-parse --abbrev-ref HEAD`.text()).trim(); } catch { return null; }
    },
    isDir: async (dir) => $`test -d ${dir}`.then(() => true).catch(() => false),
  };
  return {
    // Keyed on the SHAPE of the tool args, not the tool name: names vary by version. Throwing aborts the call.
    "tool.execute.before": async (input, output) => {
      const args = output?.args || input?.args || {};
      const command = args.command || args.cmd;
      const file = args.filePath || args.path || args.file_path;
      const inputs = [];
      if (typeof command === "string" && command) inputs.push({ kind: "bash", command, cwd: args.workdir || args.cwd, root });
      if (typeof file === "string" && file) inputs.push({ kind: "write", path: file, root });
      for (const i of inputs) {
        const r = await judge(i, env);
        if (r.block) throw new Error(r.message);
      }
    },
  };
};
