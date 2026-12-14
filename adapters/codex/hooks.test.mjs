// Tests the Codex shim: payload mapping, exit-code and Stop contract (rules are tested once, in adapters/shared/core.test.mjs).
// Mocked payloads only: not proven live against a real Codex CLI. Run: node adapters/codex/hooks.test.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import run from "./hook.mjs";

let pass = 0, fail = 0;
const check = (name, ok, detail = "") => { if (ok) pass++; else { fail++; console.log(`  ✗ ${name}${detail}`); } };
const ev = (o) => JSON.stringify(o);

// ── payload and contract ──
const feat = { env: () => ({ root: "/proj", branchAt: async () => "feat/x", isDir: async () => true }) };
const main = { env: () => ({ root: "/proj", branchAt: async () => "main", isDir: async () => true }) };
const pre = (tool_name, tool_input, extra = {}) => ev({ hook_event_name: "PreToolUse", tool_name, tool_input, cwd: "/proj", ...extra });

let r = await run(pre("Bash", { command: "git commit --no-verify -m x" }), feat);
check("--no-verify exits 2 with stderr", r.code === 2 && /\[templatecentral\] BLOCKED: --no-verify/.test(r.stderr) && r.stdout === "");
r = await run(pre("Bash", { command: "git commit -m x" }), main);
check("commit on main exits 2", r.code === 2 && /protected branch/.test(r.stderr));
r = await run(pre("Bash", { command: "git commit -m x" }), feat);
check("commit on feature exits 0 silent", r.code === 0 && r.stderr === "" && r.stdout === "");
r = await run(pre("apply_patch", { command: "*** Begin Patch\n*** Add File: .env\n+K=1\n*** End Patch" }), feat);
check("apply_patch adding .env blocked", r.code === 2 && /\.env/.test(r.stderr));
r = await run(pre("apply_patch", { command: "*** Begin Patch\n*** Update File: src/a.ts\n*** Move to: .github/workflows/ci.yml\n@@\n-a\n+b\n*** End Patch" }), feat);
check("apply_patch moving into a workflow blocked", r.code === 2 && /CI\/CD/.test(r.stderr));
r = await run(pre("apply_patch", { command: "*** Begin Patch\n*** Add File: src/a.ts\n+x\n*** Add File: .env.example\n+x\n*** End Patch" }), feat);
check("apply_patch on ordinary files allowed", r.code === 0);
r = await run(pre("apply_patch", { command: "*** Begin Patch\n*** Add File: src/a.ts\n+x\n*** Delete File: AGENTS.md\n*** End Patch" }), feat);
check("one protected path among several blocks", r.code === 2 && /AGENTS\.md/.test(r.stderr));
r = await run(pre("Write", { file_path: "/proj/.env" }), feat);
check("Write alias with file_path blocked", r.code === 2);
r = await run(pre("Edit", { path: "src/app.ts" }), feat);
check("Edit on ordinary file allowed", r.code === 0);
r = await run(pre("mcp__fs__read", { path: "/proj/.env" }), feat);
check("other tools are not judged", r.code === 0);
r = await run("not json", feat);
check("unreadable payload fails closed", r.code === 2);
r = await run("[]", feat);
check("non-object payload fails closed", r.code === 2);
r = await run(ev({ hook_event_name: "SessionStart" }), feat);
check("unrelated event allowed", r.code === 0);

// ── unusable payloads and core failures block ──
r = await run(pre("Bash", { command: ["git", "commit", "--no-verify"] }), feat);
check("Bash with an array command blocks", r.code === 2 && /refusing to guess/.test(r.stderr));
r = await run(pre("Bash", {}), feat);
check("Bash with no command blocks", r.code === 2);
r = await run(pre("apply_patch", { command: "*** Begin Patch\n*** End Patch" }), feat);
check("apply_patch with no file headers blocks", r.code === 2 && /no path/.test(r.stderr));
r = await run(pre("apply_patch", {}), feat);
check("apply_patch with no command blocks", r.code === 2);
r = await run(pre("Write", { content: "x" }), feat);
check("Write with no path blocks", r.code === 2);
r = await run(pre("Bash", { command: "git commit -m x" }), { env: () => ({ root: "/proj", branchAt: async () => { throw new Error("boom"); }, isDir: async () => true }) });
check("a core throw blocks, never allows", r.code === 2 && /BLOCKED: the guard failed internally/.test(r.stderr));
r = await run(pre("Bash", { command: "git status" }), { env: () => { throw new Error("env boom"); } });
check("a throw in the shim's own env blocks", r.code === 2);

// ── a session in a subdirectory still guards the whole project ──
const proj = fs.mkdtempSync(path.join(os.tmpdir(), "tc-codex-root-"));
try {
  spawnSync("git", ["init", "-q"], { cwd: proj });
  const sub = path.join(fs.realpathSync(proj), "backend");
  fs.mkdirSync(sub, { recursive: true });
  const at = (tool_name, tool_input) => run(ev({ hook_event_name: "PreToolUse", tool_name, tool_input, cwd: sub }), feat);
  r = await at("Write", { file_path: path.join(path.dirname(sub), ".github", "workflows", "ci.yml") });
  check("subdir cwd: absolute workflow path blocked", r.code === 2 && /CI\/CD/.test(r.stderr));
  r = await at("Write", { file_path: "../.github/workflows/ci.yml" });
  check("subdir cwd: ../ workflow path blocked", r.code === 2);
  r = await at("apply_patch", { command: "*** Begin Patch\n*** Add File: ../.env\n+K=1\n*** End Patch" });
  check("subdir cwd: apply_patch ../.env blocked", r.code === 2);
  r = await at("Write", { file_path: "src/a.ts" });
  check("subdir cwd: ordinary relative path allowed", r.code === 0);
  fs.mkdirSync(path.join(proj, ".claude", "hooks"), { recursive: true });
  fs.writeFileSync(path.join(proj, ".claude", "hooks", "stop-checks.sh"), "#!/usr/bin/env bash\ncat >/dev/null\necho gate-ran >&2\nexit 2\n");
  r = await run(ev({ hook_event_name: "Stop", cwd: sub, stop_hook_active: false }));
  check("subdir cwd: Stop finds the project's gate", r.code === 2 && /gate-ran/.test(r.stderr));
} finally { fs.rmSync(proj, { recursive: true, force: true }); }

// ── UserPromptSubmit ──
r = await run(ev({ hook_event_name: "UserPromptSubmit", prompt: "key AKIAABCDEFGHIJKLMNOP" }));
check("prompt with AWS key blocked", r.code === 2 && /AWS access key ID/.test(r.stderr));
r = await run(ev({ hook_event_name: "UserPromptSubmit", prompt: "add a login page" }));
check("plain prompt allowed", r.code === 0 && r.stderr === "");
r = await run("garbage" , {});
check("garbage is not a prompt event", r.code === 2);

// ── Stop: runs the project's seeded gate ──
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "tc-codex-"));
try {
  const stop = (cwd, extra = {}) => run(ev({ hook_event_name: "Stop", cwd, stop_hook_active: false, ...extra }));
  r = await stop(tmp);
  check("no seeded gate: exit 0 with JSON stdout", r.code === 0 && r.stdout.trim() === "{}");
  const hooks = path.join(tmp, ".claude", "hooks");
  fs.mkdirSync(hooks, { recursive: true });
  fs.writeFileSync(path.join(hooks, "stop-checks.sh"), '#!/usr/bin/env bash\ncat >/dev/null\n[ -n "$CLAUDE_PROJECT_DIR" ] || exit 9\necho "tests failed in $CLAUDE_PROJECT_DIR" >&2\nexit 2\n');
  r = await stop(tmp);
  check("failing gate continues the turn: exit 2 with its message", r.code === 2 && r.stderr.includes(`tests failed in ${tmp}`));
  fs.writeFileSync(path.join(hooks, "stop-checks.sh"), '#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n');
  r = await stop(tmp);
  check("passing gate: exit 0 with JSON stdout", r.code === 0 && r.stdout.trim() === "{}");
  fs.writeFileSync(path.join(hooks, "stop-checks.sh"), '#!/usr/bin/env bash\nIN=$(cat)\ncase "$IN" in *\'"stop_hook_active":true\'*) exit 0 ;; esac\nexit 2\n');
  r = await stop(tmp, { stop_hook_active: true });
  check("stop_hook_active reaches the gate", r.code === 0);
  fs.writeFileSync(path.join(hooks, "stop-checks.sh"), "#!/usr/bin/env bash\nexit 1\n");
  r = await stop(tmp);
  check("a gate that fails without output still continues the turn", r.code === 2 && r.stderr.length > 0);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}

// ── end to end: the script as Codex runs it ──
const script = path.join(path.dirname(fileURLToPath(import.meta.url)), "hook.mjs");
const e2e = spawnSync("node", [script], { input: pre("Bash", { command: "git commit --no-verify -m x" }, { cwd: process.cwd() }), encoding: "utf8" });
check("script: blocked with exit 2 and stderr", e2e.status === 2 && /BLOCKED/.test(e2e.stderr));
const e2eOk = spawnSync("node", [script], { input: ev({ hook_event_name: "UserPromptSubmit", prompt: "hello" }), encoding: "utf8" });
check("script: plain prompt exit 0", e2eOk.status === 0);
const cfg = JSON.parse(fs.readFileSync(path.join(path.dirname(script), "hooks.json"), "utf8"));
check("hooks.json wires PreToolUse, UserPromptSubmit and Stop to hook.mjs", ["PreToolUse", "UserPromptSubmit", "Stop"].every((e) => cfg.hooks[e]?.[0]?.hooks?.[0]?.command?.endsWith("/adapters/codex/hook.mjs")));

console.log(`\nCodex hook: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
