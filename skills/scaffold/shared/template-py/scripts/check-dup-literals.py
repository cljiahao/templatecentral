"""Duplicated string literal check (Sonar python:S1192): a literal of 5 or more characters that appears 3 or more times in one file.

Usage: python3 check-dup-literals.py <dir-or-file>...
Prints one line per duplicated literal, "path:line: ...", at its first use. Exit 0 clean, 1 findings, 2 a path or file could not be read.
Counted per file, like Sonar. Not counted: docstrings, the constant parts of f-strings, bytes, and test code (a test_*.py, *_test.py or conftest.py file, or any file under a folder named test or tests).
The limits are fixed here on purpose; a project cannot raise them through an option or an environment variable.
"""

import ast
import sys
from collections import defaultdict
from pathlib import Path

MIN_LENGTH = 5
MAX_ALLOWED = 2
SKIP_DIRS = {".venv", "venv", "node_modules", "__pycache__", ".git", "site-packages", "build", "dist"}
TEST_DIRS = {"test", "tests"}


def is_test_file(path: Path) -> bool:
    name = path.name
    in_test_dir = any(part in TEST_DIRS for part in path.parts[:-1])
    return in_test_dir or name.startswith("test_") or name.endswith("_test.py") or name == "conftest.py"


def python_files(root: Path) -> list[Path]:
    if root.is_file():
        return [root]
    found = [p for p in root.rglob("*.py") if not any(part in SKIP_DIRS for part in p.parts)]
    return sorted(found)


def skipped_nodes(tree: ast.AST) -> set[int]:
    """ids of the string nodes that do not count: docstrings and the parts of f-strings."""
    skip: set[int] = set()
    for node in ast.walk(tree):
        if isinstance(node, ast.JoinedStr):
            skip.update(id(part) for part in ast.walk(node) if isinstance(part, ast.Constant))
        if isinstance(node, ast.Module | ast.ClassDef | ast.FunctionDef | ast.AsyncFunctionDef):
            body = node.body
            first = body[0] if body else None
            if isinstance(first, ast.Expr) and isinstance(first.value, ast.Constant):
                skip.add(id(first.value))
    return skip


def duplicates(path: Path) -> list[str]:
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    skip = skipped_nodes(tree)
    seen: dict[str, list[int]] = defaultdict(list)
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in skip and len(node.value) >= MIN_LENGTH:
            seen[node.value].append(node.lineno)
    out = []
    for value, lines in seen.items():
        if len(lines) > MAX_ALLOWED:
            first = min(lines)
            shown = value if len(value) <= 40 else value[:37] + "..."
            out.append(f"{path}:{first}: string literal {shown!r} is repeated {len(lines)} times in this file (limit {MAX_ALLOWED}). Fix: name it once as a module constant and use the name")
    return sorted(out, key=lambda line: int(line.split(":")[1]))


def main(argv: list[str]) -> int:
    if not argv:
        print("usage: check-dup-literals.py <dir-or-file>...", file=sys.stderr)
        return 2
    findings: list[str] = []
    for arg in argv:
        root = Path(arg)
        if not root.exists():
            print(f"check-dup-literals: {arg} does not exist", file=sys.stderr)
            return 2
        for path in python_files(root):
            if is_test_file(path):
                continue
            try:
                findings.extend(duplicates(path))
            except (OSError, SyntaxError, UnicodeDecodeError) as err:
                print(f"check-dup-literals: cannot read {path}: {err}", file=sys.stderr)
                return 2
    for line in findings:
        print(line)
    return 1 if findings else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
