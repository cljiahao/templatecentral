// core.mjs — the tool-neutral guard core. Every adapter (OpenCode, Codex, Pi) is a thin shim over `judge`:
// it maps its hook payload to the neutral input below and maps the result back. No rule lives in a shim.
//
//   judge({ kind: "bash",   command, cwd?, root })   → a shell command, run in `cwd` (relative to `root`)
//   judge({ kind: "write",  path | paths, root })     → file path(s) about to be written
//   judge({ kind: "prompt", text })                   → a user prompt about to be sent to the model
//   judge({ kind: "stop",   root, stopHookActive? })  → the project's seeded .claude/hooks/stop-checks.sh test gate
// Result: { block: boolean, reason: string, message: string }. `message` is the one-line text to show.
// `env` (optional) = { root, branchAt(dir) → branch|null, isDir(dir) → boolean }; the default uses git and fs.
// Command line (any other harness): `node adapters/shared/cli.mjs` reads the input as JSON on stdin, exits 0 to
// allow and 2 to block, and prints the message on stderr (an unreadable input blocks).

import path from "node:path";
import fs from "node:fs";
import os from "node:os";
import { spawnSync, execFileSync } from "node:child_process";

const PROTECTED = "main|uat|develop";
const PROTECTED_RE = new RegExp(`^(${PROTECTED})$`);
const GIT_HOOK_SUBCOMMANDS = new Set(["commit", "push", "merge", "am", "rebase", "cherry-pick", "revert", "pull"]);
const GUARD_PATH_RE = /(^|\s)(\.\/)?(\.claude\/|\.claude(\s|$)|\.lefthook\/|\.github\/|lefthook\.yml|\.gitleaks\.toml|AGENTS\.md|CLAUDE\.md|docs\/CONSTITUTION\.md)/;

// A hook cannot always raise Claude Code's "ask the human" prompt mid-tool, so governance files
// are hard-blocked with a "confirm and re-run intentionally" message instead.
const GOVERNANCE = [
  [/(^|\/)(agents|claude)\.md$/, "agent instruction file — prompt-injection attack surface"],
  [/(^|\/)docs\/constitution\.md$/, "binding invariants document — affects all agents"],
  [/(^|\/)\.claude\/settings(\.local)?\.json$/, "harness config — editing it can silently disable every hook"],
  [/(^|\/)\.claude\/hooks\//, "enforcement hook script — editing it can weaken a guard"],
  [/(^|\/)\.claude\/agents\//, "agent definition — editing it can alter subagent tool access"],
  [/(^|\/)\.mcp\.json$/, "MCP server config — editing it can register an exfiltrating server"],
  [/(^|\/)\.claude\/(harness\.json|verify-harness\.sh|regen-harness\.sh)$/, "harness integrity baseline/verifier"],
  [/(^|\/)\.claude\/\.harness-base\//, "merge base snapshot — editing it can poison harness re-sync merges"],
  [/(^|\/)\.claude\/comment-hygiene-patterns\.txt$/, "comment-hygiene pattern list — editing it weakens the CI gate"],
  [/(^|\/)dockerfile$/, "container image definition"],
  [/(^|\/)(lefthook\.yml|\.gitleaks\.toml)$/, "git-hook enforcement config"],
  [/(^|\/)\.lefthook\//, "git-hook script — editing it can weaken commit-time guards"],
];

// Lexically normalised, project-relative path. Matching is case-insensitive because case-insensitive
// filesystems (macOS, Windows) make `.ENV` and `.env` the same file. Symlinked parents are not
// resolved here (the CC hook does); lefthook + CI remain the backstop.
function protectedFileReason(filePath, root) {
  if (!filePath) return null;
  const abs = path.posix.resolve(root, filePath);
  const relRaw = path.posix.relative(root, abs);
  const shown = relRaw && !relRaw.startsWith("..") ? relRaw : abs;
  const rel = shown.toLowerCase();
  const base = path.posix.basename(rel);

  if (base.startsWith(".env") && base !== ".env.example" && base !== ".env.default") {
    return `writing ${path.posix.basename(shown)} is not allowed — add placeholders to .env.example; keep real secrets out of the repo`;
  }
  if (/(^|\/)(\.github\/(workflows|actions)|\.azuredevops)\//.test(rel) || /^azure-pipelines.*\.ya?ml$/.test(base) ||
      base === ".gitlab-ci.yml" || base === "jenkinsfile") {
    return `${shown} is a CI/CD pipeline definition (GitHub / Azure DevOps / GitLab / Jenkins) — requires human review`;
  }
  if (/(^|\/)\.?secrets\//.test(rel)) return `${shown} is inside a secrets directory — must never be written by the agent`;
  if (/\.(pem|key|p12|pfx|secret)$/.test(base) || ["credentials.json", ".netrc", ".secrets"].includes(base)) {
    return `${shown} is a certificate or credential file — must never be committed`;
  }
  for (const [re, why] of GOVERNANCE) {
    if (re.test(rel)) return `PROTECTED FILE: ${shown} — ${why}. Confirm human approval before editing (re-run intentionally).`;
  }
  return null;
}

// A commit message saying "git push --force origin main" inside a heredoc is text, not a command.
function stripHeredocBodies(cmd) {
  const out = [];
  let word = null;
  let tabs = false;
  for (const line of cmd.split("\n")) {
    if (word !== null) {
      if ((tabs ? line.replace(/^\t+/, "") : line) === word) word = null;
      continue;
    }
    out.push(line);
    const m = line.replace(/<<</g, "").match(/<<(-?)\s*["']?([A-Za-z_][A-Za-z0-9_]*)/);
    if (m) { tabs = m[1] === "-"; word = m[2]; }
  }
  return out.join("\n");
}

// Unwrap `bash -c "…"`/`eval '…'`, unquote single quoted words (the shell strips those quotes too),
// then blank multi-word quoted strings so text inside -m "…" can't false-trigger. Double quotes go
// first so an apostrophe inside "it's done" can't pair with a later ' and swallow real flags.
function normalise(cmd) {
  return cmd
    .replace(/(^|[\s;&|(])(bash|sh|zsh|eval)(\s+-[a-z]*c)?\s+"([^"]*)"/g, "$1 $4 ")
    .replace(/(^|[\s;&|(])(bash|sh|zsh|eval)(\s+-[a-z]*c)?\s+'([^']*)'/g, "$1 $4 ")
    .replace(/"([^"'\s]+)"/g, "$1").replace(/"[^"]*"/g, " Q ")
    .replace(/'([^'\s]+)'/g, "$1").replace(/'[^']*'/g, " Q ");
}

function commitShortFlagReason(args) {
  let skipNext = false;
  for (const a of args) {
    if (a === "--") break;
    if (skipNext) { skipNext = false; continue; }
    if (a.startsWith("--") || !/^-./.test(a)) continue;
    const flags = a.slice(1);
    for (let i = 0; i < flags.length; i++) {
      const c = flags[i];
      if (c === "n") return "-n (--no-verify) on git commit bypasses the pre-commit hooks. Fix the failure instead.";
      if ("mFcCtSu".includes(c)) {
        if (i === flags.length - 1 && c !== "S" && c !== "u") skipNext = true;
        break;
      }
    }
  }
  return null;
}

function pushTargetsProtectedWithForce(args, branch) {
  let force = false, target = false, explicit = false, positional = 0;
  for (const a of args) {
    if (/^--(force(-with-lease)?(=.*)?|force-if-includes|mirror|delete)$/.test(a)) { force = true; continue; }
    if (a.startsWith("--")) continue;
    if (a.startsWith("-")) { if (/[fd]/.test(a.slice(1))) force = true; continue; }
    positional++;
    if (positional === 1) continue;
    explicit = true;
    if (a.startsWith("+") || a.startsWith(":")) force = true;
    if (new RegExp(`^\\+?((refs/heads/)?(${PROTECTED})|[^:]*:(refs/heads/)?(${PROTECTED}))$`).test(a)) target = true;
    if (/^\+?(HEAD|@)$/.test(a) && PROTECTED_RE.test(branch)) target = true;
  }
  if (!explicit && PROTECTED_RE.test(branch)) target = true;
  return force && target;
}

const unresolved = (d) => !d || d === "-" || d === "Q" || /[$`~]/.test(d);

// A strict `&&` chain (no ; || | lone & ( ) ` or newline once N>&M redirections are set aside) reaches
// each git only after every cd before it succeeded, so the directories its git words run in are known
// exactly: those, or null when the command is anything short of that. A cd that is not a plain literal
// at the start of a segment, or a git that is not the first word of its segment, gives null.
async function strictChainDirs(scan, cwd, env) {
  const chk = scan.replace(/[0-9]*>&[0-9-]*/g, "").replace(/&>>?/g, "").replace(/&&/g, " ");
  if (/[;|&()`\n]/.test(chk)) return null;
  const bare = (w) => w.replace(/^\\/, "");
  const isGit = (w) => bare(w) === "git" || bare(w).endsWith("/git");
  const DIR_WORDS = new Set(["cd", "pushd", "popd", "env", "sudo", "command", "builtin", "exec"]);
  let cur = cwd, sawGit = false;
  const out = [];
  for (const seg of scan.split("&&")) {
    const t = seg.trim().split(/\s+/).filter(Boolean);
    if (t.length === 0) continue;
    const first = bare(t[0]);
    if (first === "cd" || first === "pushd") {
      const d = t.slice(1).find((x) => !/^-./.test(x)) ?? "";
      if (unresolved(d)) return null;
      const dir = path.posix.resolve(cur, d);
      if (!(await env.isDir(dir))) return null;
      cur = dir;
      continue;
    }
    if (t.some((w) => DIR_WORDS.has(bare(w)))) return null;
    if (isGit(t[0])) {
      sawGit = true;
      if (!out.includes(cur)) out.push(cur);
    } else if (t.some(isGit)) return null;
  }
  return sawGit ? out : null;
}

// The first protected branch a bare commit/push may land on, or "". `st.cands` holds the command's cwd
// plus each literal cd-like target resolved against every candidate so far: the real directory is always
// one of them, so a cd the shell undoes (subshell, `&`, `|`) or that fails cannot hide it, and ANY
// protected candidate counts. `st.redir` (anything this check cannot resolve exactly) adds the project
// root, the directory it judged before it knew the cwd, so a construct the parser misses never leaves it
// weaker than that.
async function protectedBranch(st, cdir) {
  const isProtected = (b) => typeof b === "string" && PROTECTED_RE.test(b);
  const dirs = [...st.cands];
  if (st.redir) dirs.push(st.root);
  const cdOk = Boolean(cdir) && !unresolved(cdir);
  if (cdir && !cdOk) dirs.push(st.root);
  let found = false;
  for (const d of dirs) {
    const b = await st.branchAt(cdOk ? path.posix.resolve(d, cdir) : d);
    if (b == null) continue;
    found = true;
    if (isProtected(b)) return b;
  }
  if (found) return "";
  // No candidate is inside a git repo: judge the project root, as before.
  const b = await st.branchAt(cdOk ? path.posix.resolve(st.root, cdir) : st.root);
  return isProtected(b) ? b : "";
}

// OpenCode-only guard, broader than the seeded block-no-verify.sh (that hook no longer judges protected branches or merge/rebase): evaluates each simple command's git invocation separately.
// `env` = { root, branchAt(dir) → branch or null, isDir(dir) → boolean }, so a worktree or a `cd` is
// judged by the branch it actually commits on. A best-effort tripwire, not a boundary.
async function bashCommandReason(rawCmd, cwd, env) {
  if (!rawCmd) return null;
  const cmd = stripHeredocBodies(rawCmd);
  const scan = normalise(cmd);
  const lower = cmd.toLowerCase();

  // Blocked env names, the same list as the seeded block-no-verify.sh: LEFTHOOK=0, LEFTHOOK_SKIP, LEFTHOOK_EXCLUDE, GIT_CONFIG_COUNT, GIT_CONFIG_PARAMETERS.
  if (/(^|[^A-Za-z0-9_])(LEFTHOOK=0|LEFTHOOK_SKIP=|LEFTHOOK_EXCLUDE=)/.test(scan) && /(^|[^A-Za-z0-9_-])git(\s|$)/.test(scan)) {
    return "LEFTHOOK=0 / LEFTHOOK_SKIP / LEFTHOOK_EXCLUDE disables the pre-commit hook layer — the same bypass as --no-verify. Fix the failure instead.";
  }
  if (/(^|[^A-Za-z0-9_])GIT_CONFIG_(COUNT|PARAMETERS)=/.test(scan) && /(^|[^A-Za-z0-9_-])git(\s|$)/.test(scan)) {
    return "GIT_CONFIG_COUNT / GIT_CONFIG_PARAMETERS can override core.hooksPath and disable the git-hook layer. Fix the failure instead.";
  }
  if (/git_config_(parameters|key_[0-9]+)/.test(lower) && lower.includes("hookspath")) {
    return "GIT_CONFIG_* overriding core.hooksPath disables the git-hook layer. Fix the failure instead.";
  }
  if (lower.includes("alias.") && lower.includes("no-verify")) {
    return "a git alias wrapping --no-verify is the same bypass as --no-verify. Fix the failure instead.";
  }

  const st = { ...env, cands: [cwd], redir: false };
  const addTarget = async (d) => {
    // With CDPATH set, a bare relative name may resolve through it rather than through a candidate.
    if (unresolved(d) || (process.env.CDPATH && !/^(\/|\.\.?(\/|$))/.test(d))) { st.redir = true; return; }
    let any = false;
    for (const c of [...st.cands]) {
      const dir = path.posix.resolve(c, d);
      if (!(await env.isDir(dir))) continue;
      any = true;
      // Already a candidate: nothing new, so the repeat passes settle.
      if (!st.cands.includes(dir)) st.cands.push(dir);
    }
    if (!any) st.redir = true;
  };
  const segments = scan.split(/[;|&()`\n]/).map((seg) => seg.trim().split(/\s+/).filter(Boolean));
  const gitIndex = (t) => t.findIndex((w) => { const x = w.replace(/^\\/, ""); return x === "git" || x.endsWith("/git"); });
  // Collect directory changes before judging any git invocation: a loop or a function can run a cd that
  // appears after the git word. Words before each segment's git executable (all words, when there is
  // none) are scanned wherever they sit — `if cd x`, `\cd x`, `env -C x git …`. Passes repeat until the
  // candidate set stops growing, so a relative target is resolved against every reachable directory.
  const POSITION = new Set(["then", "do", "else", "if", "while", "until", "!", "{", "time", "command", "builtin", "exec"]);
  // `name() { … }` defines a function whose body may cd where this check cannot follow.
  if (/(^|[^A-Za-z0-9_])[A-Za-z_][\w-]*\s*\(\)/.test(scan)) st.redir = true;
  let settled = false;
  for (let pass = 0; pass < 4 && !settled; pass++) {
    const before = st.cands.length;
    for (const t of segments) {
      const g = gitIndex(t);
      const end = g < 0 ? t.length : g;
      for (let p = 0; p < end; p++) {
        const w = t[p].replace(/^\\/, "");
        const rest = t.slice(p + 1, end);
        if (w === "cd" || w === "pushd") await addTarget(rest.find((x) => !/^-./.test(x)) ?? "");
        else if (["popd", "eval", "source", "function"].includes(w) || /^(CDPATH|GIT_DIR|GIT_WORK_TREE)=/.test(w)) st.redir = true;
        // `.` sources a script only in command position; elsewhere it is an ordinary argument (`ls .`).
        else if (w === "." && (p === 0 || POSITION.has(t[p - 1]))) st.redir = true;
        else if (w === "env" || w === "sudo") {
          for (let q = 0; q < rest.length; q++) {
            const a = rest[q];
            if (a === "-C" || a === "-D" || a === "--chdir") await addTarget(rest[q + 1] ?? "");
            else if (a.startsWith("--chdir=")) await addTarget(a.slice(8));
            else if (/^-[CD]./.test(a)) await addTarget(a.slice(2));
          }
        }
      }
    }
    settled = st.cands.length === before;
  }
  if (!settled) st.redir = true; // still growing at the cap: judge the project root too
  // In a strict && chain the real directories are known, so a protected cwd the chain cds out of drops out.
  if (!st.redir) {
    const chainDirs = await strictChainDirs(scan, cwd, env);
    if (chainDirs) st.cands = chainDirs;
  }
  for (const t of segments) {
    let i = gitIndex(t);
    if (i < 0) continue;
    i++;
    let cdir = "";
    while (i < t.length && t[i].startsWith("-")) {
      const o = t[i];
      if (o === "-c" || o === "--config-env") {
        if (/core\.hookspath/i.test(t[i + 1] || "")) return "'git -c core.hooksPath=…' disables the git-hook layer — the same bypass as --no-verify. Fix the failure instead.";
        i += 2; continue;
      }
      if (o === "-C") {
        // git applies every -C in turn, each relative to the one before.
        const x = t[i + 1] || "";
        cdir = !cdir || x.startsWith("/") ? x : `${cdir}/${x}`;
        i += 2; continue;
      }
      if (o === "--git-dir" || o === "--work-tree") { st.redir = true; i += 2; continue; }
      if (o.startsWith("--git-dir=") || o.startsWith("--work-tree=")) { st.redir = true; i++; continue; }
      if (["--namespace", "--exec-path", "--super-prefix"].includes(o)) { i += 2; continue; }
      if (/core\.hookspath/i.test(o)) return "overriding core.hooksPath disables the git-hook layer. Fix the failure instead.";
      i++;
    }
    const sub = t[i] || "";
    const args = t.slice(i + 1);
    const branch = sub === "commit" || sub === "push" ? await protectedBranch(st, cdir) : "";
    const beforeDashDash = args.includes("--") ? args.slice(0, args.indexOf("--")) : args;

    if (GIT_HOOK_SUBCOMMANDS.has(sub) && beforeDashDash.some((a) => a.startsWith("--no-veri"))) {
      return `--no-verify on 'git ${sub}' bypasses the git hooks. Fix the failure instead.`;
    }
    if (sub === "commit") {
      const reason = commitShortFlagReason(args);
      if (reason) return reason;
      if (PROTECTED_RE.test(branch)) return `direct commit to protected branch '${branch}'. Create a feature branch first.`;
    }
    if (sub === "push" && pushTargetsProtectedWithForce(args, branch)) {
      return "force-push/delete on a protected branch (--force, --force-with-lease, -f, +refspec, HEAD:main). Open a PR instead.";
    }
    if (sub === "config" && /core\.hookspath/i.test(args.join(" ")) &&
        !args.some((a) => ["--get", "--get-all", "--get-regexp", "get", "-l", "--list"].includes(a))) {
      return "'git config core.hooksPath' re-points or disables the git-hook layer. Confirm with a human first.";
    }
    if ((sub === "checkout" || sub === "restore") && GUARD_PATH_RE.test(" " + args.join(" "))) {
      return "'git checkout/restore' on a guard-layer file discards enforcement config. Confirm with a human first.";
    }
  }

  if (/(^|\s)rm(\s|$)/.test(cmd) && /\s-[a-zA-Z]*r|\s--recursive/.test(cmd) && /\s-[a-zA-Z]*f|\s--force/.test(cmd) &&
      /(^|[\s/"])(src|app|lib|test|\.claude|\.lefthook|\.git|node_modules)([\s/"]|$)/.test(cmd)) {
    return "recursive rm on a source directory. Confirm with a human first.";
  }
  return null;
}

// LLM02 inline-credential check, same patterns, password-assignment rule and loopback exemption as the seeded user-prompt-guard.cjs.
// Documented limits (shared with the cjs/py guards): the password rule only matches a literal of 8+ characters from
// [A-Za-z0-9!@#%^&*_+=~-] that holds a digit, so digit-free passwords ("changeme"), short ones, values with spaces or
// other characters, env lookups and code expressions pass; loopback DB URLs pass. A heuristic, not a secret scanner.
const CREDENTIALS = [
  [/AKIA[0-9A-Z]{16}/, 'AWS access key ID'],
  [/ghp_[A-Za-z0-9]{36}/, 'GitHub personal access token'],
  [/github_pat_[A-Za-z0-9_]{82}/, 'GitHub fine-grained PAT'],
  [/sk-ant-[A-Za-z0-9\-_]{90,}/, 'Anthropic API key'],
  [/-----BEGIN [A-Z ]*PRIVATE KEY-----/, 'PEM private key block'],
];
const DB_URL = /(mongodb(\+srv)?|postgres(ql)?|mysql|redis|amqp):\/\/[^:\/\s@]*:[^@\s\/]+@(\[[^\]\s]*\]|[^\/:\s?#,]+)/gi;
const LOOPBACK = new Set(['localhost', '127.0.0.1', '[::1]']);
// Identical to the regex in user-prompt-guard.cjs; the parity test in core.test.mjs runs the cjs hook. The py hook
// (user-prompt-guard.py:47) carries the same pattern text, checked by review, not by test.
const PASSWORD_ASSIGN = /(password|passwd)["']?[ \t]*[:=][ \t]*["']?(?=[A-Za-z0-9!@#%^&*_+=~-]*[0-9])[A-Za-z0-9!@#%^&*_+=~-]{8,}(?![A-Za-z0-9!@#%^&*_+=~\[(-]|\.[A-Za-z0-9_\[(])/i;

function promptCredentialReason(prompt) {
  if (typeof prompt !== "string" || !prompt) return null;
  for (const [re, label] of CREDENTIALS) {
    if (re.test(prompt)) {
      return `your prompt looks like it contains a ${label}. Nothing was sent to the model. Remove the value and send it again; refer to it by the environment variable name (the value lives only in your own untracked .env). If it is a live credential, rotate it.`;
    }
  }
  for (const m of prompt.matchAll(DB_URL)) {
    if (!LOOPBACK.has(m[4].toLowerCase())) {
      return "your prompt looks like it contains a database or broker URL with an embedded password. Nothing was sent to the model. Replace the URL with the environment variable name (DATABASE_URL) and send it again; if it is a live credential, rotate it.";
    }
  }
  if (PASSWORD_ASSIGN.test(prompt)) {
    return "your prompt looks like it contains a password assignment. Nothing was sent to the model. Remove the value and send it again; refer to it by the environment variable name (the value lives only in your own untracked .env). If it is a live credential, rotate it.";
  }
  return null;
}

function defaultEnv(root) {
  return {
    root,
    branchAt: async (dir) => {
      try { return execFileSync("git", ["-C", dir, "rev-parse", "--abbrev-ref", "HEAD"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim(); } catch { return null; }
    },
    isDir: async (dir) => { try { return fs.statSync(dir).isDirectory(); } catch { return false; } },
  };
}

function stopReason(root, active) {
  const gate = path.join(root, ".claude", "hooks", "stop-checks.sh");
  if (!fs.existsSync(gate)) return null; // no seeded gate in this project: nothing to run
  const r = spawnSync("bash", [gate], {
    input: JSON.stringify({ hook_event_name: "Stop", cwd: root, stop_hook_active: Boolean(active) }),
    cwd: root, encoding: "utf8", timeout: 270000, env: { ...process.env, CLAUDE_PROJECT_DIR: root },
  });
  if (r.status === 0) return null;
  // A non-zero or missing status fails closed: the agent is told to continue.
  return (r.stderr || "").trim() || "The stop gate failed without output; run the checks manually.";
}

export async function judge(input, env) {
  const i = input && typeof input === "object" ? input : {};
  const root = path.posix.resolve(typeof i.root === "string" && i.root ? i.root : process.cwd());
  let reason = null;
  if (i.kind === "bash") {
    if (typeof i.command === "string" && i.command) {
      const cwd = typeof i.cwd === "string" && i.cwd ? path.posix.resolve(root, i.cwd) : root;
      reason = await bashCommandReason(i.command, cwd, env || defaultEnv(root));
    } else {
      reason = "the shell tool call carries no command string to judge; refusing to guess.";
    }
  } else if (i.kind === "write") {
    const files = (Array.isArray(i.paths) ? i.paths : [i.path]).filter((f) => typeof f === "string" && f);
    if (!files.length) reason = "the file tool call carries no path to judge; refusing to guess.";
    for (const f of files) { if ((reason = protectedFileReason(f, root))) break; }
  } else if (i.kind === "prompt") {
    reason = promptCredentialReason(i.text);
  } else if (i.kind === "stop") {
    reason = stopReason(root, i.stopHookActive);
    return { block: reason !== null, reason: reason || "", message: reason || "" };
  } else {
    reason = `unknown guard input kind ${JSON.stringify(i.kind)}; refusing to guess.`;
  }
  return { block: reason !== null, reason: reason || "", message: reason ? `[templatecentral] BLOCKED: ${reason}` : "" };
}

// A core failure must never allow: the result of a throw is a block.
export function failClosed(err) {
  const reason = `the guard failed internally (${err && err.message ? err.message : String(err)}); refusing to guess.`;
  return { block: true, reason, message: `[templatecentral] BLOCKED: ${reason}` };
}
export async function judgeSafe(input, env) {
  try { return await judge(input, env); } catch (e) { return failClosed(e); }
}

// The project root for a session working directory: the git toplevel, else the nearest parent holding
// `.claude/`, else the directory itself. Guards judge paths against this, never against a subdirectory cwd.
export function resolveRoot(dir) {
  const start = path.resolve(typeof dir === "string" && dir ? dir : process.cwd());
  try {
    const top = execFileSync("git", ["-C", start, "rev-parse", "--show-toplevel"], { encoding: "utf8", stdio: ["ignore", "pipe", "ignore"] }).trim();
    if (top) return top;
  } catch { /* not a git checkout */ }
  const home = os.homedir();
  for (let d = start; ; d = path.dirname(d)) {
    if (d !== home) { try { if (fs.statSync(path.join(d, ".claude")).isDirectory()) return d; } catch { /* keep walking */ } }
    if (path.dirname(d) === d) break;
  }
  return start;
}
