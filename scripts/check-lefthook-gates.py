#!/usr/bin/env python3
"""scripts/check-lefthook-gates.py: fail when the seeded lefthook configs and the seeded gates.txt disagree.

Usage: python3 -I scripts/check-lefthook-gates.py [--root DIR]
       python3 -I scripts/check-lefthook-gates.py --gates FILE --lefthook FILE [--lefthook FILE ...]
              [--extra-job FILE --extra-row FILE ...] [--ci FILE ...]

Checks, all fail closed:
1. Unlisted gate: every lefthook `run:` command holds the lefthook needle of a gates.txt row, or its exact (job name, command) pair is on ALLOW below.
2. Neutralised gate: no `run:` command holds `|| true`, `|| :`, `|| exit 0` or `; true`, and after the gate command a gate job has no `||`, `;`, `|` or `&` except `|| exit 1`, so nothing can make the job pass whatever the gate says.
   Job keys outside JOB_KEYS (skip and only above all) and hook blocks outside HOOKS fail too.
3. Live needles: every lefthook needle in gates.txt appears in a lefthook config, and every CI needle appears in a CI file (a mutation row's CI step is added by the add skill, so only its lefthook needle is read), so a renamed command cannot leave a dead row.
A `run: |` or `run: >` block cannot be read, so it fails as well.

A mutation-testing job is merged in with --extra-job (its lefthook-job.yml) and --extra-row (its gates-row.txt).
Not covered: a gate that exits 0 inside its own script, and the package.json prepare script (its `|| true` is deliberate, so installs without git still work).
"""
import argparse
import re
import sys
from pathlib import Path

# Exact (job name, command) pairs that need no gates.txt row, each with its reason. A job with the same name and any other command is an unlisted gate.
GATE_BASELINED_FORMAT_TS = "bash scripts/gate-baselined.sh lint -- bash scripts/seeded-files.sh run pnpm exec eslint --fix --max-warnings=0 --no-warn-ignored $(grep -qsF 'eslint . --cache\"' package.json && echo --cache) -- {staged_files} && bash scripts/seeded-files.sh run pnpm exec prettier --write -- {staged_files}"
GATE_BASELINED_FORMAT_PY = "[ -f .venv/bin/activate ] && . .venv/bin/activate; bash scripts/gate-baselined.sh lint -- bash scripts/seeded-files.sh run ruff check --fix --show-fixes -- {staged_files} && bash scripts/seeded-files.sh run ruff format -- {staged_files}"
VERIFY_TS = "bash scripts/run-verify.sh ts {1} && bash scripts/check-shared-gates.sh coverage"
VERIFY_PY = "[ -f .venv/bin/activate ] && . .venv/bin/activate; bash scripts/run-verify.sh py {1} && bash scripts/check-shared-gates.sh coverage"
SECRET_SCAN = 'if command -v gitleaks >/dev/null 2>&1; then gitleaks git --pre-commit --staged --redact --no-banner -v; else echo "WARNING secret-scan - gitleaks is not installed, so this commit was NOT scanned for secrets. Install it with brew install gitleaks or from https://github.com/gitleaks/gitleaks/releases"; fi'
ALLOW = {
    ("format-lint", GATE_BASELINED_FORMAT_TS): "formats and lints staged files; the lint gate itself runs through gate-baselined.sh in CI",
    ("format-lint", GATE_BASELINED_FORMAT_PY): "formats and lints staged files; the lint gate itself runs through gate-baselined.sh in CI",
    ("lockfile", "pnpm install --frozen-lockfile"): "keeps the lockfile in step with package.json; not a gate",
    ("conventional", "bash .lefthook/commit-msg.sh {1}"): "commit-message format helper",
    ("hook-shim", "bash scripts/hook-shim.sh check"): "checks the installed git hooks still call lefthook; local housekeeping",
    ("verify", VERIFY_TS): "pre-push static checks and test run in parallel (inside run-verify.sh, after the cheap gates passed), then the coverage check; CI runs the full suite as its own steps, not a gate id",
    ("verify", VERIFY_PY): "pre-push lint, type and test run in parallel (inside run-verify.sh, after the cheap gates passed), then the coverage check; CI runs the full suite as its own steps, not a gate id",
    ("secret-scan", SECRET_SCAN): "if/else form: a missing scanner prints an install line instead of failing; the CI secret scan is the hard gate",
}

# Keys a job may hold: lefthook's own job options, none of which skips or disables the job. skip and only are not here.
# Accepted: glob, exclude and files narrow the staged files a job sees, so a glob that matches nothing leaves the job idle. They are lefthook's scope keys, the seeded jobs use glob, and the CI gates run the same checks on the whole tree, so this lint does not pin them.
JOB_KEYS = {"run", "glob", "exclude", "files", "root", "env", "tags", "fail_text", "piped", "stage_fixed", "priority", "interactive"}
# use_stdin hands the push's ref lines to a job. It is allowed on exactly one job, with exactly one value: the pre-push verify job, use_stdin: true. That job passes the lines to run-verify.sh, which classifies them and fails closed. Anywhere else it would feed a job input it does not read, so it is rejected.
STDIN_ALLOW = {("pre-push", "verify"): "true"}
# Keys of a hook block and the hook names a config may define.
HOOK_KEYS = {"commands", "jobs", "parallel", "piped"}
# The scripts block: lefthook skips every pre-push command when a push adds or changes no file (a push that only deletes), but always runs a script. So the one check that must see a deletion-only push is a script. This is the whole allow-list: a pre-push entry with this exact name and the single key runner: bash. A script is not a job, so no other script, hook or runner is accepted.
SCRIPT_ALLOW = {("pre-push", "harness-base"): {"name": "harness-base", "runner": "bash"}}
HOOKS = {"pre-commit", "commit-msg", "pre-push"}

NEUTRALISERS = re.compile(r"\|\|\s*(?:true|:|/bin/true|exit\s+0)(?![\w-])|;\s*(?:true|:|exit\s+0)(?![\w-])")


def read_rows(path):
    rows = []
    for line in Path(path).read_text().splitlines():
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        parts = line.split("|")
        if len(parts) != 3:
            sys.exit(f"check-lefthook-gates: bad row in {path}: {line!r}")
        rows.append(tuple(p.strip() for p in parts))
    return rows


def code_lines(path):
    return [ln for ln in Path(path).read_text().splitlines() if not ln.lstrip().startswith("#")]


def jobs(path):
    """Yield (job name, run text or None for a block, job keys, hook, use_stdin value) for each job in a lefthook config or job fragment; hook-level problems come back as (None, message, None)."""
    name = None
    keys = None
    cur = None
    hook = False
    hname = None
    section = None
    out = []
    hookkeys = {}
    for ln in code_lines(path):
        if not ln.strip():
            continue
        ind = len(ln) - len(ln.lstrip())
        m = re.match(r"^\s*([\w-]+):(.*)$", ln)
        if ind == 0 and m and m.group(1) == "min_version" and re.fullmatch(r"\d+[.]\d+[.]\d+", m.group(2).strip()):
            # The one allowed top-level key besides a hook: lefthook stops an older binary at once. It runs nothing, so it is not a job.
            hook = False
            section = None
            cur = None
            continue
        if ind == 0 and m:
            hook = True
            hname = m.group(1)
            section = None
            cur = None
            if m.group(1) not in HOOKS:
                out.append((None, f"hook '{m.group(1)}' is not one of {sorted(HOOKS)}", None, None, None))
            continue
        if hook and ind == 2 and m and m.group(1) not in HOOK_KEYS:
            out.append((None, f"hook key '{m.group(1)}' is not one of {sorted(HOOK_KEYS)}", None, None, None))
        if hook and ind == 2 and m:
            hookkeys.setdefault(hname, {})[m.group(1)] = m.group(2).strip()
            section = m.group(1)
            cur = None
            continue
        if section != "commands" and section is not None:
            continue
        if ind == 4 and m and not m.group(2).strip():
            name = m.group(1)
            keys = []
            cur = {"name": name, "run": None, "keys": keys, "hook": hname, "stdin": None}
            out.append(cur)
            continue
        if ind == 6 and m and cur is not None:
            keys.append(m.group(1))
            if m.group(1) == "use_stdin":
                cur["stdin"] = m.group(2).strip()
            if m.group(1) == "priority":
                cur["priority"] = m.group(2).strip()
            if m.group(1) == "run":
                run = m.group(2).strip()
                if run in ("|", ">", "|-", ">-", "|+", ">+"):
                    cur["run"] = None
                    cur["block"] = True
                    continue
                if len(run) >= 2 and run[0] == run[-1] and run[0] in "'\"":
                    run = run[1:-1]
                cur["run"] = run
    # Fail fast: a pre-push hook runs its jobs one after another and stops at the first failure, so a push that fails a cheap gate never waits for the full test run. parallel: true would start the tests beside the gates.
    pp = hookkeys.get("pre-push")
    if pp is not None and (pp.get("piped") != "true" or pp.get("parallel", "false") != "false"):
        out.append((None, "pre-push must hold piped: true and no parallel: true, so the first failing gate stops the push before the tests run", None, None, None))
    # Lefthook sorts commands by name, not by their place in the file, so only priority fixes the order: every pre-push command needs a number and verify, which holds the tests, needs the highest.
    ppcmds = [o for o in out if isinstance(o, dict) and o["hook"] == "pre-push"]
    pri = {o["name"]: o.get("priority", "") for o in ppcmds}
    bad = [n for n, v in pri.items() if not re.fullmatch(r"\d+", v)]
    if bad:
        out.append((None, "pre-push command without a numeric priority (lefthook sorts by name, so the tests could run before the cheap gates): " + ", ".join(bad), None, None, None))
    elif "verify" in pri and any(int(v) >= int(pri["verify"]) for n, v in pri.items() if n != "verify"):
        out.append((None, "pre-push verify must hold the highest priority, so every cheap gate runs before the tests", None, None, None))
    for o in out:
        if isinstance(o, tuple):
            yield o
        else:
            yield o["name"], None if o.get("block") else (o["run"] if o["run"] is not None else ""), o["keys"], o["hook"], o["stdin"]


def script_entries(path):
    """Return (hook, script name, {key: value}) for every script job of a jobs list, and (hook, None, message) for a line of the list that is not a plain entry."""
    out = []
    hook = None
    section = None
    entry = None
    for ln in code_lines(path):
        if not ln.strip():
            continue
        ind = len(ln) - len(ln.lstrip())
        m = re.match(r"^\s*([\w-]+):(.*)$", ln)
        if ind == 0:
            hook = m.group(1) if m else None
            section = None
            entry = None
            continue
        if ind == 2:
            section = m.group(1) if m else None
            entry = None
            if section == "jobs" and m.group(2).strip():
                out.append((hook, None, f"unreadable jobs line {ln.strip()!r}; write the jobs as a block list, one '- name:' line per job"))
            continue
        if section != "jobs":
            continue
        if ind == 4:
            nm = re.match(r"^    - name: ([\w-]+)\s*$", ln)
            if not nm:
                out.append((hook, None, f"unreadable jobs line {ln.strip()!r}; write each job as '- name: <name>' with its keys indented below it"))
                entry = None
                continue
            entry = (hook, None, {"name": nm.group(1)})
            out.append(entry)
            continue
        km = re.match(r"^      ([\w-]+):\s*(.*?)\s*$", ln) if ind == 6 else None
        if entry is None or not km:
            out.append((hook, None, f"unreadable jobs line {ln.strip()!r}"))
            continue
        entry[2][km.group(1)] = km.group(2)
    # A job is a script job when it holds script: <name>; the allow-list is keyed by that script name, and its name: line must repeat it.
    fixed = []
    for e in out:
        if e[1] is None and isinstance(e[2], dict):
            info = dict(e[2])
            sc = info.pop("script", None)
            if sc is None:
                fixed.append((e[0], None, f"job '{info.get('name')}' holds no script: key; a jobs list may hold only the harness-base script job (every gate is a command)"))
                continue
            info = {"name": info.get("name"), "runner": info.get("runner"), **{k: v for k, v in info.items() if k not in ("name", "runner")}}
            if info["name"] != sc:
                info["name"] = f"{info['name']} != script {sc}"
            fixed.append((e[0], sc, info))
        else:
            fixed.append(e)
    return fixed


def has(text, needle):
    return re.search(re.escape(needle) + r"(?![\w-])", text) is not None


def check(gates, lefthooks, extra_jobs, extra_rows, ci_files):
    errs = []
    base_rows = read_rows(gates)
    rows = base_rows + [row for r in extra_rows for row in read_rows(r)]
    needles = [lh for _, lh, _ in rows if lh != "-"]
    texts = {}
    for f in list(lefthooks) + list(extra_jobs):
        texts[f] = "\n".join(code_lines(f))
        for name, run, keys, jhook, stdin in jobs(f):
            if name is None:
                errs.append(f"BAD HOOK: {f}: {run}")
                continue
            for k in keys:
                if k not in JOB_KEYS and k != "use_stdin":
                    errs.append(f"BAD KEY: {f} job '{name}' has key '{k}', which is not on the job key list (skip and only would switch the gate off)")
            if "use_stdin" in keys and STDIN_ALLOW.get((jhook, name)) != stdin:
                errs.append(f"BAD KEY: {f} {jhook} job '{name}' has use_stdin: {stdin}; use_stdin is allowed only as 'use_stdin: true' on the pre-push verify job")
            if run is None:
                errs.append(f"UNREADABLE: {f} job '{name}' uses a run block; write the command on one line")
                continue
            if NEUTRALISERS.search(run):
                errs.append(f"NEUTRALISED: {f} job '{name}' ends in || true, || :, || exit 0 or ; true, so it passes whatever the gate says")
            if (name, run) in ALLOW:
                continue
            if name in {n for n, _ in ALLOW}:
                errs.append(f"UNLISTED: {f} job '{name}' is an allowed job with a command that is not on its allowed pair, so it can drop part of what the job runs even when it still holds a gate command")
                continue
            ends = [m.end() for n in needles for m in [re.search(re.escape(n) + r"(?![\w-])", run)] if m]
            if not ends:
                errs.append(f"UNLISTED: {f} job '{name}' runs a command no gates.txt row names (and is not an allowed job and command pair); add a row to {gates}")
                continue
            tail = run[min(ends):].replace("|| exit 1", "").replace("&&", "")
            if re.search(r"[|;&]", tail):
                errs.append(f"TAIL: {f} job '{name}' has a || , ; , | or & after the gate command; only '|| exit 1' and '&&' may follow it")
        for hook, sname, info in script_entries(f):
            if sname is None:
                errs.append(f"UNREADABLE: {f} {hook} jobs: {info}")
            elif SCRIPT_ALLOW.get((hook, sname)) != info:
                errs.append(f"BAD SCRIPT: {f} {hook} script '{sname}' is not the one allowed script job (name and script {', '.join(n for _, n in SCRIPT_ALLOW)} under pre-push, holding only runner: bash); lefthook never skips a script job, so each one is an extra gate command that no gates.txt row covers")
    lh_all = "\n".join(texts.values())
    for gid, lh, ci in rows:
        if lh != "-" and not has(lh_all, lh):
            errs.append(f"DEAD NEEDLE: gate '{gid}' lefthook needle '{lh}' matches no lefthook command")
    ci_all = "\n".join("\n".join(code_lines(f)) for f in ci_files)
    for gid, _, ci in base_rows:
        if ci != "-" and not has(ci_all, ci):
            errs.append(f"DEAD NEEDLE: gate '{gid}' CI needle '{ci}' matches nothing in the CI files")
    return errs


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default=str(Path(__file__).resolve().parent.parent))
    ap.add_argument("--gates")
    ap.add_argument("--lefthook", action="append", default=[])
    ap.add_argument("--extra-job", action="append", default=[])
    ap.add_argument("--extra-row", action="append", default=[])
    ap.add_argument("--ci", action="append", default=[])
    a = ap.parse_args()
    sh = Path(a.root) / "skills/scaffold/shared"
    if a.gates:
        gates, lefthooks, ci = a.gates, a.lefthook, a.ci
        extra_jobs, extra_rows = a.extra_job, a.extra_row
    else:
        gates = sh / "template/.claude/gates.txt"
        lefthooks = [sh / "template-ts/lefthook.yml", sh / "template-py/lefthook.yml"]
        mt = sorted((Path(a.root) / "skills/add/mutation-testing").glob("*/template/mutation-wiring"))
        extra_jobs = [d / "lefthook-job.yml" for d in mt]
        extra_rows = [d / "gates-row.txt" for d in mt]
        ci = [
            sh / "template-ci/github-ts/.github/workflows/ci.yml",
            sh / "template-ci/github-py/.github/workflows/ci.yml",
            sh / "template-ci/azure/azure-pipelines/templatecentral-gates.yml",
        ]
    for f in [gates, *lefthooks, *extra_jobs, *extra_rows, *ci]:
        if not Path(f).is_file():
            sys.exit(f"check-lefthook-gates: missing file {f}")
    if not lefthooks:
        sys.exit("check-lefthook-gates: no lefthook file given")
    errs = check(gates, lefthooks, extra_jobs, extra_rows, ci)
    for e in errs:
        print(e, file=sys.stderr)
    if errs:
        sys.exit(1)
    print("check-lefthook-gates: every lefthook command is listed, none is neutralised, every needle is live")


if __name__ == "__main__":
    main()
