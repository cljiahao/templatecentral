#!/usr/bin/env python3
"""scripts/golden-store.py — read and plan the per-path golden store under tests/golden/files/.

The store holds one file per seeded output path: tests/golden/files/<encoded path>.sha256. The encoded
path is the output path with a leading '.' of any segment written %2E and a '%' written %25, so no store
folder is hidden or named like a harness or secret folder (.claude, .github, .env.example). A file holds one
line per combo that contains the path, `<combo> <sha256>`, sorted. A path a combo lacks has no line.
Two PRs that change different seeded files therefore touch different store files.

Usage:
  golden-store.py load <golden-dir> <out-dir>
      Validate the store and write <out-dir>/<combo>.sha256 for every combo in the store, in the
      `<sha256>  <path>` form check-golden.sh compares with. Exit 0 ok, 1 on any problem (the file
      is named on stderr), 2 on a usage error.
  golden-store.py plan <golden-dir> <hash-dir> <out-dir> <combo>...
      Take the hashes check-golden.sh --emit-hashes wrote for <combo>... into <hash-dir> and write the
      store as it must become into <out-dir>/files/ (lines of other combos kept as they are). Exit 0, 1 on a
      store that cannot be read while some combo is kept, 2 on a usage error.

Case rule: no two seeded paths, and no two store files, may be equal after str.casefold(). On a case-insensitive
file system (the macOS default) such paths share one store file, so one would overwrite or hide the other.
`plan` refuses before writing and `load` refuses before comparing; both exit 1 and name both paths.
Not caught: Unicode normalization differences (NFC vs NFD of the same text); only casefold equality is checked.

Allow-list: the only accepted store file is a regular file named *.sha256 below files/, holding one or
more lines that each match `<combo> <64 lowercase hex>` plus a newline, with a combo from the fixed list
and no combo twice in one file. Any other file, link, line shape, byte or combo fails closed.
"""
import os
import re
import sys

COMBOS = [f"{s}-{c}" for s in ("nextjs", "vite-react", "fastapi", "nestjs") for c in ("github", "azure")]
LINE = re.compile(r"(%s) ([0-9a-f]{64})" % "|".join(re.escape(c) for c in COMBOS))
SUFFIX = ".sha256"


class StoreError(Exception):
    pass


def enc(path):
    """The store path of an output path."""
    segs = []
    for seg in path.split("/"):
        seg = seg.replace("%", "%25")
        segs.append("%2E" + seg[1:] if seg.startswith(".") else seg)
    return "/".join(segs)


def dec(stored):
    """The output path of a store path, or None when it is not the canonical encoding of a plain relative path."""
    segs = []
    for seg in stored.split("/"):
        if seg.startswith("%2E"):
            seg = "." + seg[3:]
        segs.append(seg.replace("%25", "%"))
    path = "/".join(segs)
    ok = all(s not in ("", ".", "..") for s in segs) and enc(path) == stored
    return path if ok else None


def parse(path, rel):
    """The {combo: sha} of one store file; StoreError names the file."""
    try:
        with open(path, "rb") as fh:
            raw = fh.read()
        text = raw.decode("utf-8")
    except (OSError, UnicodeDecodeError) as exc:
        raise StoreError(f"{rel}: unreadable ({exc.__class__.__name__})")
    if not text.endswith("\n"):
        raise StoreError(f"{rel}: empty or missing the final newline")
    out = {}
    for n, line in enumerate(text[:-1].split("\n"), 1):
        m = LINE.fullmatch(line)
        if not m:
            raise StoreError(f"{rel}: line {n} is not '<combo> <sha256>'")
        if m.group(1) in out:
            raise StoreError(f"{rel}: line {n} repeats combo {m.group(1)}")
        out[m.group(1)] = m.group(2)
    return out


def fold_check(paths):
    """StoreError naming both paths when two of them are equal after casefold, else None."""
    seen = {}
    for p in paths:
        key = enc(p).casefold()
        if key in seen and seen[key] != p:
            raise StoreError(f"case-only collision: {seen[key]!r} and {p!r} map to one store file on a case-insensitive file system")
        seen[key] = p


def walk(gdir):
    """(output path, store file path) for every entry under files/; StoreError on anything else."""
    root = os.path.join(gdir, "files")
    found = []
    if not os.path.lexists(root):
        return found
    if os.path.islink(root) or not os.path.isdir(root):
        raise StoreError("tests/golden/files: not a plain directory")
    for dp, dirs, files in os.walk(root):
        dirs.sort()
        for d in dirs:
            if os.path.islink(os.path.join(dp, d)):
                raise StoreError(f"{os.path.relpath(os.path.join(dp, d), gdir)}: a link is not allowed")
        for f in sorted(files):
            full = os.path.join(dp, f)
            rel = os.path.relpath(full, gdir)
            if os.path.islink(full) or not os.path.isfile(full) or not f.endswith(SUFFIX) or f == SUFFIX:
                raise StoreError(f"{rel}: not a regular <path>{SUFFIX} file")
            stored = os.path.relpath(full, root)[: -len(SUFFIX)]
            path = dec(stored)
            if path is None:
                raise StoreError(f"{rel}: not the canonical encoding of an output path")
            found.append((path, full))
    fold_check([p for p, _ in found])
    return found


def load(gdir):
    """{combo: {path: sha}} for the whole store."""
    per = {c: {} for c in COMBOS}
    for path, full in walk(gdir):
        for combo, sha in parse(full, os.path.relpath(full, gdir)).items():
            per[combo][path] = sha
    return per


def body(entries):
    return "".join(f"{combo} {sha}\n" for combo, sha in sorted(entries.items()))


def cmd_load(gdir, out):
    try:
        per = load(gdir)
    except StoreError as exc:
        print(f"golden-store: {exc}", file=sys.stderr)
        return 1
    os.makedirs(out, exist_ok=True)
    for combo, paths in per.items():
        with open(os.path.join(out, combo + SUFFIX), "w", encoding="utf-8") as fh:
            for p in sorted(paths):
                fh.write(f"{paths[p]}  {p}\n")
    return 0


def cmd_plan(gdir, hashes, out, combos):
    for c in combos:
        if c not in COMBOS:
            print(f"golden-store: unknown combo {c}", file=sys.stderr)
            return 2
    keep = [c for c in COMBOS if c not in combos]
    new = {}  # path -> {combo: sha}
    try:
        old = walk(gdir)
    except StoreError as exc:
        if keep:
            print(f"golden-store: {exc}", file=sys.stderr)
            return 1
        old = []
    for path, full in old:
        try:
            lines = parse(full, os.path.relpath(full, gdir))
        except StoreError as exc:
            if keep:
                print(f"golden-store: {exc}", file=sys.stderr)
                return 1
            continue
        kept = {c: s for c, s in lines.items() if c in keep}
        if kept:
            new[path] = kept
    for combo in combos:
        src = os.path.join(hashes, combo + SUFFIX)
        with open(src, encoding="utf-8") as fh:
            for line in fh:
                sha, sep, path = line.rstrip("\n").partition("  ")
                if not sep or not re.fullmatch(r"[0-9a-f]{64}", sha) or not path:
                    print(f"golden-store: {combo}: bad hash line {line.rstrip()!r}", file=sys.stderr)
                    return 1
                new.setdefault(path, {})[combo] = sha
    try:
        fold_check(new)
    except StoreError as exc:
        print(f"golden-store: {exc}", file=sys.stderr)
        return 1
    for path, entries in new.items():
        dest = os.path.join(out, "files", enc(path) + SUFFIX)
        os.makedirs(os.path.dirname(dest), exist_ok=True)
        with open(dest, "w", encoding="utf-8") as fh:
            fh.write(body(entries))
    os.makedirs(os.path.join(out, "files"), exist_ok=True)
    return 0


def main(argv):
    try:
        if argv[1] == "load" and len(argv) == 4:
            return cmd_load(argv[2], argv[3])
        if argv[1] == "plan" and len(argv) >= 6:
            return cmd_plan(argv[2], argv[3], argv[4], argv[5:])
    except IndexError:
        pass
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv))
