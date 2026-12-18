// Tests the tool-neutral guard core once: the full OpenCode probe table run straight through `judge`, the other
// input kinds (write, prompt, stop), and the CLI exit-code contract. Shims only test their payload mapping.
// Run: node adapters/shared/core.test.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { judge, judgeSafe, failClosed, resolveRoot } from "./core.mjs";
import { runMatrix } from "./matrix.mjs";

let pass = 0, fail = 0;
const check = (name, ok, detail = "") => { if (ok) pass++; else { fail++; console.log(`  ✗ ${name}${detail}`); } };

// ── the probe table (adapters/opencode/hooks.test.mjs), driven directly through judge ──
const direct = async ({ directory, $ }) => {
  const env = {
    root: directory,
    branchAt: async (dir) => { try { return (await $`git -C ${dir} rev-parse --abbrev-ref HEAD`.text()).trim(); } catch { return null; } },
    isDir: async (dir) => $`test -d ${dir}`.then(() => true).catch(() => false),
  };
  return {
    "tool.execute.before": async (input, output) => {
      const a = output.args || {};
      const command = a.command || a.cmd;
      const file = a.filePath || a.path || a.file_path;
      const inputs = [];
      if (typeof command === "string" && command) inputs.push({ kind: "bash", command, cwd: a.workdir || a.cwd, root: directory });
      if (typeof file === "string" && file) inputs.push({ kind: "write", path: file, root: directory });
      for (const i of inputs) { const r = await judge(i, env); if (r.block) throw new Error(r.message); }
    },
  };
};
const m = await runMatrix(direct);
pass += m.pass; fail += m.fail;
check("probe table ran", m.pass > 100);

// ── kinds ──
const feat = { root: "/proj", branchAt: async () => "feat/x", isDir: async () => true };
let r = await judge({ kind: "bash", command: "git commit --no-verify -m x", root: "/proj" }, feat);
check("bash: block shape", r.block === true && /^\[templatecentral\] BLOCKED: --no-verify/.test(r.message) && r.reason.length > 0);
r = await judge({ kind: "bash", command: "pnpm test", root: "/proj" }, feat);
check("bash: allow shape", r.block === false && r.message === "");
r = await judge({ kind: "write", paths: ["src/a.ts", ".env"], root: "/proj" });
check("write: one protected path among several blocks", r.block === true && /\.env/.test(r.message));
r = await judge({ kind: "write", paths: ["src/a.ts", ".env.example", undefined, 5], root: "/proj" });
check("write: ordinary and malformed paths allowed", r.block === false);
r = await judge({ kind: "write", path: "AGENTS.md", root: "/proj" });
check("write: single path form", r.block === true);
r = await judge({ kind: "prompt", text: "key AKIAABCDEFGHIJKLMNOP" });
check("prompt: AWS key blocked", r.block === true && /AWS access key ID/.test(r.message));
r = await judge({ kind: "prompt", text: "postgres://u:pw@db.example.com/x" });
check("prompt: remote DB URL blocked", r.block === true && /database or broker URL/.test(r.message));
r = await judge({ kind: "prompt", text: "postgres://u:pw@localhost/x and add a login page" });
check("prompt: loopback DB URL allowed", r.block === false);
// password assignment rule: verdicts must equal the seeded user-prompt-guard.cjs on the same inputs
const cjs = fileURLToPath(new URL("../../skills/scaffold/shared/template-ts/.claude/hooks/user-prompt-guard.cjs", import.meta.url));
const pwProbes = [
  ["password=Sup3rS3cret99", true],
  ["PASSWORD=hunter2xyz", true],
  ["db_password=Sup3rS3cret99", true],
  ["passwd: \"Sup3rS3cret99\"", true],
  ["password=changeme", false],
  ["password: process.env.X", false],
  ["password=process.env.DB_PASS1", false],
  ["password=short1", false],
  ["password = getSecret(1234567890)", false],
  ["set the password for the admin user", false],
  ["postgres://u:pw@localhost/x and add a login page", false],
];
for (const [text, want] of pwProbes) {
  const core = await judge({ kind: "prompt", text });
  const hook = spawnSync("node", [cjs], { input: JSON.stringify({ prompt: text }), encoding: "utf8" });
  check(`password probe cjs ran: ${text}`, hook.error === undefined && typeof hook.status === "number", ` (error ${hook.error}, status ${hook.status})`);
  check(`password probe core: ${text}`, core.block === want, ` (got ${core.block})`);
  check(`password probe parity with cjs: ${text}`, core.block === (hook.status === 2), ` (core ${core.block}, cjs ${hook.status})`);
}
r = await judge({ kind: "prompt", text: "password=Sup3rS3cret99" });
check("prompt: password message", r.block === true && /password assignment/.test(r.message));
r = await judge({ kind: "prompt", text: undefined });
check("prompt: missing text allowed", r.block === false);
r = await judge({ kind: "nope" });
check("unknown kind blocks", r.block === true && /unknown guard input kind/.test(r.reason));
r = await judge(null);
check("null input blocks", r.block === true);

// ── stop: runs the project's seeded gate ──
const tmp = fs.mkdtempSync(path.join(os.tmpdir(), "tc-core-"));
try {
  r = await judge({ kind: "stop", root: tmp });
  check("stop: no seeded gate passes", r.block === false);
  const hooks = path.join(tmp, ".claude", "hooks");
  fs.mkdirSync(hooks, { recursive: true });
  const gate = path.join(hooks, "stop-checks.sh");
  fs.writeFileSync(gate, '#!/usr/bin/env bash\ncat >/dev/null\n[ -n "$CLAUDE_PROJECT_DIR" ] || exit 9\necho "tests failed in $CLAUDE_PROJECT_DIR" >&2\nexit 2\n');
  r = await judge({ kind: "stop", root: tmp });
  check("stop: failing gate blocks with its message", r.block === true && r.message.includes(`tests failed in ${tmp}`));
  fs.writeFileSync(gate, "#!/usr/bin/env bash\ncat >/dev/null\nexit 0\n");
  r = await judge({ kind: "stop", root: tmp });
  check("stop: passing gate allows", r.block === false);
  fs.writeFileSync(gate, '#!/usr/bin/env bash\nIN=$(cat)\ncase "$IN" in *\'"stop_hook_active":true\'*) exit 0 ;; esac\nexit 2\n');
  r = await judge({ kind: "stop", root: tmp, stopHookActive: true });
  check("stop: stopHookActive reaches the gate", r.block === false);
  fs.writeFileSync(gate, "#!/usr/bin/env bash\nexit 1\n");
  r = await judge({ kind: "stop", root: tmp });
  check("stop: a gate failing without output still blocks", r.block === true && r.message.length > 0);

  // ── CLI ──
  const cli = path.join(path.dirname(fileURLToPath(import.meta.url)), "cli.mjs");
  const run = (input) => spawnSync("node", [cli], { input, encoding: "utf8" });
  let c = run(JSON.stringify({ kind: "bash", command: "git commit --no-verify -m x", root: process.cwd() }));
  check("cli: block exits 2 with message on stderr", c.status === 2 && /BLOCKED: --no-verify/.test(c.stderr) && c.stdout === "");
  c = run(JSON.stringify({ kind: "prompt", text: "add a login page" }));
  check("cli: allow exits 0 silent", c.status === 0 && c.stderr === "" && c.stdout === "");
  c = run(JSON.stringify({ kind: "stop", root: tmp }));
  check("cli: failing stop gate exits 2", c.status === 2);
  c = run("not json");
  check("cli: unreadable input blocks", c.status === 2 && c.stderr.length > 0);
  c = run("[]");
  check("cli: non-object input blocks", c.status === 2);
  c = run(JSON.stringify({ kind: "write", path: "/x/.github/workflows/a.yml", root: "/x/sub" }));
  check("cli: CI path outside a subdirectory root blocks", c.status === 2 && /CI\/CD/.test(c.stderr));
  c = run(JSON.stringify({ kind: "bash", command: ["git"], root: process.cwd() }));
  check("cli: array command blocks", c.status === 2);
} finally {
  fs.rmSync(tmp, { recursive: true, force: true });
}

// ── path judged against the project root, wherever the session cwd is ──
r = await judge({ kind: "write", path: "/x/.github/workflows/a.yml", root: "/x/sub" });
check("root: absolute CI path outside a subdirectory root blocks", r.block === true && /CI\/CD/.test(r.message));
r = await judge({ kind: "write", path: "../.github/workflows/a.yml", root: "/x/sub" });
check("root: ../ CI path out of a subdirectory root blocks", r.block === true);
r = await judge({ kind: "write", path: "/x/secrets/k.txt", root: "/x/sub" });
check("root: absolute secrets dir outside the root blocks", r.block === true);
r = await judge({ kind: "write", path: "/x/sub/src/a.ts", root: "/x/sub" });
check("root: ordinary absolute path still allowed", r.block === false);

// ── unusable input blocks ──
for (const [name, input] of [
  ["bash with an array command", { kind: "bash", command: ["git", "commit", "--no-verify"], root: "/proj" }],
  ["bash with no command", { kind: "bash", root: "/proj" }],
  ["bash with an empty command", { kind: "bash", command: "", root: "/proj" }],
  ["write with no path", { kind: "write", root: "/proj" }],
  ["write with an empty path list", { kind: "write", paths: [], root: "/proj" }],
  ["write with only non-string paths", { kind: "write", paths: [undefined, 5, null], root: "/proj" }],
]) {
  r = await judge(input, feat);
  check(`unusable: ${name} blocks with a reason`, r.block === true && /refusing to guess/.test(r.message));
}

// ── a core failure blocks ──
const boom = { root: "/proj", branchAt: async () => { throw new Error("boom"); }, isDir: async () => true };
r = await judgeSafe({ kind: "bash", command: "git commit -m x", root: "/proj" }, boom);
check("judgeSafe: a throwing core blocks with BLOCKED", r.block === true && /^\[templatecentral\] BLOCKED: the guard failed internally \(boom\)/.test(r.message));
r = await judgeSafe({ kind: "bash", command: "pnpm test", root: "/proj" }, boom);
check("judgeSafe: a call that does not hit the failure is unchanged", r.block === false);
check("failClosed: non-Error throw still blocks", failClosed("x").block === true);

// ── root resolution ──
const repo = fs.mkdtempSync(path.join(os.tmpdir(), "tc-root-"));
try {
  fs.mkdirSync(path.join(repo, "backend", "src"), { recursive: true });
  const real = fs.realpathSync(repo);
  spawnSync("git", ["init", "-q"], { cwd: repo });
  check("resolveRoot: git toplevel from a subdirectory", resolveRoot(path.join(real, "backend", "src")) === real);
  const bare = fs.mkdtempSync(path.join(os.tmpdir(), "tc-root-"));
  try {
    fs.mkdirSync(path.join(bare, ".claude"));
    fs.mkdirSync(path.join(bare, "a", "b"), { recursive: true });
    const realBare = fs.realpathSync(bare);
    check("resolveRoot: no git, nearest parent with .claude", fs.realpathSync(resolveRoot(path.join(realBare, "a", "b"))) === realBare);
  } finally { fs.rmSync(bare, { recursive: true, force: true }); }
  check("resolveRoot: nothing found falls back to the directory", resolveRoot("/nonexistent/zz") === "/nonexistent/zz");
} finally { fs.rmSync(repo, { recursive: true, force: true }); }

console.log(`\nShared guard core: ${pass} passed, ${fail} failed`);
process.exit(fail ? 1 : 0);
