#!/usr/bin/env python3
"""scripts/check-lefthook-gates.py: fail when the seeded lefthook configs and the seeded gates.txt disagree.

Usage: python3 -I scripts/check-lefthook-gates.py [--root DIR]
       python3 -I scripts/check-lefthook-gates.py --gates FILE --lefthook FILE [--lefthook FILE ...]
              [--extra-job FILE --extra-row FILE ...] [--ci FILE ...]

Checks, all fail closed:
1. Unlisted gate: every lefthook `run:` command holds the lefthook needle of a gates.txt row, or its job name is on ALLOW below.
2. Neutralised gate: no `run:` command (allow-listed ones too) ends in `|| true`, `|| :`, `|| exit 0` or `; true`, which makes the job pass whatever the gate says.
3. Live needles: every lefthook needle in gates.txt appears in a lefthook config, and every CI needle appears in a CI file (a mutation row's CI step is added by the add skill, so only its lefthook needle is read), so a renamed command cannot leave a dead row.
A `run: |` or `run: >` block cannot be read, so it fails as well.

A mutation-testing job is merged in with --extra-job (its lefthook-job.yml) and --extra-row (its gates-row.txt).
Not covered: a gate that exits 0 inside its own script, and the package.json prepare script (its `|| true` is deliberate, so installs without git still work).
"""
import argparse
import re
import sys
from pathlib import Path

# Lefthook jobs that are not merge gates. Anything not named here needs a gates.txt row.
ALLOW = {
    "format-lint": "formats and lints staged files; the lint gate itself runs through gate-baselined.sh in CI",
    "lockfile": "keeps the lockfile in step with package.json; not a gate",
    "conventional": "commit-message format helper",
    "hook-shim": "checks the installed git hooks still call lefthook; local housekeeping",
    "verify": "pre-push build, type and test run; CI runs the full suite as its own steps, not a gate id",
}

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
    """Yield (job name, run text) for each job in a lefthook config or job fragment."""
    name = None
    for ln in code_lines(path):
        m = re.match(r"^\s{4}([\w-]+):\s*$", ln)
        if m:
            name = m.group(1)
            continue
        m = re.match(r"^\s+run:\s*(.*)$", ln)
        if m:
            run = m.group(1).strip()
            if run in ("|", ">", "|-", ">-", "|+", ">+"):
                yield name, None
                continue
            if len(run) >= 2 and run[0] == run[-1] and run[0] in "'\"":
                run = run[1:-1]
            yield name, run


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
        for name, run in jobs(f):
            if run is None:
                errs.append(f"UNREADABLE: {f} job '{name}' uses a run block; write the command on one line")
                continue
            if NEUTRALISERS.search(run):
                errs.append(f"NEUTRALISED: {f} job '{name}' ends in || true, || :, || exit 0 or ; true, so it passes whatever the gate says")
            if name in ALLOW:
                continue
            if not any(has(run, n) for n in needles):
                errs.append(f"UNLISTED: {f} job '{name}' runs a command no gates.txt row names; add a row to {gates}")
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
