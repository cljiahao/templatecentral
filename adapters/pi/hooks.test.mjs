// Tests the Pi shim: event mapping, input, stop-gate and loading contract (rules are tested once, in adapters/shared/core.test.mjs).
// Mocked events only: not proven live against a real Pi agent. Run: node adapters/pi/hooks.test.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import extension from "./index.js";

let pass = 0, fail = 0;
const check = (name, ok, detail = "") => { if (ok) pass++; else { fail++; console.log(`  ✗ ${name}${detail}`); } };

// A mock `pi`: records handlers; `exec` answers through the matrix's mock `$` shell.
const mkPi = ($) => {
  const handlers = {};
  const text = (cmd, args) => [cmd, ...args].join(" ");
  return {
    handlers,
    on: (name, fn) => { handlers[name] = fn; return () => {}; },
    exec: async (cmd, args) => {
      const line = text(cmd, args);
      try { const out = $([line]); await out; return { code: 0, stdout: await out.text() }; } catch { return { code: 1, stdout: "", stderr: "" }; }
    },
  };
};

// ── contract ──
const feat = mkPi(() => { const p = Promise.resolve(""); p.catch(() => {}); p.text = async () => "feat/x"; return p; });
extension(feat);
const call = (toolName, input) => feat.handlers.tool_call({ toolName, input }, { cwd: "/proj" });
let r = await call("bash", { command: "git commit --no-verify -m x" });
check("bash --no-verify returns block with reason", r?.block === true && /BLOCKED: --no-verify/.test(r.reason));
r = await call("bash", { command: "pnpm test" });
check("ordinary bash returns nothing", r === undefined);
r = await call("write", { path: "/proj/.env", content: "K=1" });
check("write .env blocked", r?.block === true);
r = await call("edit", { path: "AGENTS.md", edits: [{ oldText: "a", newText: "b" }] });
check("edit AGENTS.md blocked", r?.block === true);
r = await call("edit", { path: "src/a.ts", edits: [{ oldText: "a", newText: "b" }] });
check("edit ordinary file allowed", r === undefined);
r = await call("read", { path: "/proj/.env" });
check("read is not judged", r === undefined);
r = await call("grep", {});
check("tool with no command or path allowed", r === undefined);

// ── unusable calls and core failures block ──
r = await call("bash", { command: ["git", "commit", "--no-verify"] });
check("bash with an array command blocks", r?.block === true && /refusing to guess/.test(r.reason));
r = await call("bash", {});
check("bash with no command blocks", r?.block === true);
r = await call("edit", { edits: [{ oldText: "a", newText: "b" }] });
check("edit with no path blocks", r?.block === true && /no path/.test(r.reason));
r = await call("write", { content: "x" });
check("write with no path blocks", r?.block === true);
const throwing = { get input() { throw new Error("boom"); }, toolName: "bash" };
r = await feat.handlers.tool_call(throwing, { cwd: "/proj" });
check("a throw in tool_call blocks", r?.block === true && /BLOCKED: the guard failed internally \(boom\)/.test(r.reason));
let res = await feat.handlers.input({ get text() { throw new Error("boom"); } }, {});
check("a throw in input is handled, not sent", res.action === "handled");
res = await feat.handlers.agent_before_settle({ entries: [] }, { get cwd() { throw new Error("boom"); } });
check("a throw in agent_before_settle continues the agent with the failure", res?.continue === true && /BLOCKED/.test(res.entries[0].content));

// ── a session in a subdirectory still guards the whole project ──
const proj = fs.mkdtempSync(path.join(os.tmpdir(), "tc-pi-root-"));
try {
  spawnSync("git", ["init", "-q"], { cwd: proj });
  const top = fs.realpathSync(proj);
  const sub = path.join(top, "backend");
  fs.mkdirSync(sub, { recursive: true });
  const at = (toolName, input) => feat.handlers.tool_call({ toolName, input }, { cwd: sub });
  r = await at("write", { path: path.join(top, ".github", "workflows", "ci.yml"), content: "x" });
  check("subdir cwd: absolute workflow path blocked", r?.block === true && /CI\/CD/.test(r.reason));
  r = await at("edit", { path: "../.github/workflows/ci.yml", edits: [] });
  check("subdir cwd: ../ workflow path blocked", r?.block === true);
  r = await at("write", { path: "src/a.ts", content: "x" });
  check("subdir cwd: ordinary relative path allowed", r === undefined);
  fs.mkdirSync(path.join(proj, ".claude", "hooks"), { recursive: true });
  fs.writeFileSync(path.join(proj, ".claude", "hooks", "stop-checks.sh"), "#!/usr/bin/env bash\ncat >/dev/null\necho gate-ran >&2\nexit 2\n");
  const pi2 = mkPi(() => Promise.resolve(""));
  extension(pi2);
  res = await pi2.handlers.agent_before_settle({ entries: [] }, { cwd: sub });
  check("subdir cwd: agent_before_settle finds the project's gate", res?.continue === true && /gate-ran/.test(res.entries[0].content));
} finally { fs.rmSync(proj, { recursive: true, force: true }); }

// ── input (prompt) guard ──
const notes = [];
res = await feat.handlers.input({ text: "key AKIAABCDEFGHIJKLMNOP", source: "interactive" }, { hasUI: true, ui: { notify: (...a) => notes.push(a) } });
check("credential prompt is handled, not sent", res.action === "handled" && notes.length === 1 && /AWS access key ID/.test(notes[0][0]));
res = await feat.handlers.input({ text: "key AKIAABCDEFGHIJKLMNOP" }, { hasUI: false });
check("handled without a UI too", res.action === "handled");
res = await feat.handlers.input({ text: "add a login page" }, { hasUI: true });
check("plain prompt continues", res.action === "continue");

// ── stop gate via agent_before_settle ──
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "tc-pi-"));
try {
  const pi = mkPi(() => Promise.resolve(""));
  extension(pi);
  const settle = (entries = []) => pi.handlers.agent_before_settle({ entries }, { cwd: tmp });
  check("no seeded gate: nothing returned", (await settle()) === undefined);
  const hooks = path.join(tmp, ".claude", "hooks");
  fs.mkdirSync(hooks, { recursive: true });
  const gate = path.join(hooks, "stop-checks.sh");
  fs.writeFileSync(gate, '#!/usr/bin/env bash\nIN=$(cat)\ncase "$IN" in *\'"stop_hook_active":true\'*) exit 0 ;; esac\necho "tests failed in $CLAUDE_PROJECT_DIR" >&2\nexit 2\n');
  const prior = { type: "custom", customType: "x" };
  res = await settle([prior]);
  check("failing gate appends a custom_message and continues", res?.continue === true && res.entries.length === 2 && res.entries[0] === prior &&
    res.entries[1].type === "custom_message" && res.entries[1].content.includes(`tests failed in ${tmp}`));
  res = await settle();
  check("second settle tells the gate it already ran: no loop", res === undefined);
  res = await settle();
  check("after a pass the gate runs again", res?.continue === true);
  fs.writeFileSync(gate, "#!/usr/bin/env bash\nexit 0\n");
  res = await settle();
  check("passing gate returns nothing", res === undefined);
  res = await pi.handlers.agent_before_settle({ entries: [] }, { cwd: tmp, signal: { aborted: true } });
  check("aborted run is left alone", res === undefined);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}

// ── loading ──
const mod = await import("./index.js");
check("extension exports only a default factory", Object.keys(mod).join() === "default" && typeof mod.default === "function");
const pkg = JSON.parse(fs.readFileSync(new URL("./package.json", import.meta.url), "utf8"));
check("package.json declares the extension entry", pkg.pi?.extensions?.[0] === "./index.js");

console.log(`\nPi extension: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
