#!/usr/bin/env python3
# UserPromptSubmit — LLM02 credential-leak detection; exit 2 blocks, and input that is not a JSON object with a string prompt blocks too.
import json
import re
import sys

# Named tuple on purpose: ruff formats an inline `except A, B:` without parentheses, a SyntaxError before Python 3.14.
BAD_INPUT = (ValueError, RecursionError)
try:
    payload = json.load(sys.stdin)
except BAD_INPUT:
    payload = None
prompt = payload.get("prompt") if isinstance(payload, dict) else None
if not isinstance(prompt, str):
    sys.stderr.write(
        'Blocked: user-prompt-guard could not read the prompt (stdin is not a JSON object with a string "prompt"). Nothing was sent to the model.\n'
    )
    sys.exit(2)

credentials = [
    (r"AKIA[0-9A-Z]{16}", "AWS access key ID"),
    (r"ghp_[A-Za-z0-9]{36}", "GitHub personal access token"),
    (r"github_pat_[A-Za-z0-9_]{82}", "GitHub fine-grained PAT"),
    (r"sk-ant-[A-Za-z0-9\-_]{90,}", "Anthropic API key"),
    (r"-----BEGIN [A-Z ]*PRIVATE KEY-----", "PEM private key block"),
]
for pat, label in credentials:
    if re.search(pat, prompt):
        sys.stderr.write(
            f"Blocked: your prompt looks like it contains a {label}. Nothing was sent to the model. Remove the value and send it again; refer to it by the environment variable name (the value lives only in your own untracked .env). If it is a live credential, rotate it.\n"
        )
        sys.exit(2)
# DB/broker URL with embedded user:password; loopback hosts are exempt as local-dev defaults.
db_url = re.compile(
    r"(mongodb(\+srv)?|postgres(ql)?|mysql|redis|amqp)://[^:/\s@]*:[^@\s/]+@(\[[^\]\s]*\]|[^/:\s?#,]+)",
    re.IGNORECASE,
)
loopback = {"localhost", "127.0.0.1", "[::1]"}
for m in db_url.finditer(prompt):
    if m.group(4).lower() not in loopback:
        sys.stderr.write(
            "Blocked: your prompt looks like it contains a database or broker URL with an embedded password. Nothing was sent to the model. Replace the URL with the environment variable name (DATABASE_URL) and send it again; if it is a live credential, rotate it.\n"
        )
        sys.exit(2)
# Obvious `password: value` or `password=value`: a 8+ character literal with a digit. Prose, placeholders, env lookups and code expressions do not match.
if re.search(
    r"""(password|passwd)["']?[ \t]*[:=][ \t]*["']?(?=[A-Za-z0-9!@#%^&*_+=~-]*[0-9])[A-Za-z0-9!@#%^&*_+=~-]{8,}(?![A-Za-z0-9!@#%^&*_+=~\[(-]|\.[A-Za-z0-9_\[(])""",
    prompt,
    re.IGNORECASE,
):
    sys.stderr.write(
        "Blocked: your prompt looks like it contains a password assignment. Nothing was sent to the model. Remove the value and send it again; refer to it by the environment variable name (the value lives only in your own untracked .env). If it is a live credential, rotate it.\n"
    )
    sys.exit(2)
sys.exit(0)
