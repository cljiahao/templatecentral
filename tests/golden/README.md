# tests/golden

Golden hashes of the scaffold output, one file per seeded output path.

- `files/<encoded path>.sha256` holds one line per combo that contains the path: `<combo> <sha256>`, sorted. A path a combo lacks has no line.
- The encoded path is the output path with a leading `.` of any segment written `%2E` and a `%` written `%25`, so no store folder is hidden or named like a harness or secret folder (`.claude`, `.github`, `.env.example`).
- Combos: `nextjs`, `vite-react`, `fastapi`, `nestjs`, each with `github` or `azure`.
- A PR that changes one seeded file changes one store file here, so two PRs that change different seeded files do not conflict.
- `scripts/check-golden.sh` fails on changed content, a new output file with no store file, a store file with no output file, and a combo added to or dropped from a path. A store file that does not match the grammar in `scripts/golden-store.py` fails closed.
- Two seeded paths, or two store files, equal after `str.casefold()` fail closed in plan and load (a case-insensitive file system would map them to one file); Unicode normalization differences are not checked.
- Write with `bash scripts/regen-golden.sh --write`. It touches only store files whose content changed, creates new ones and deletes orphaned ones. Never edit the store by hand.
- Provenance: the first hashes were taken from `skills/scaffold` via `scripts/extract-fences.py`; the seeded AGENTS.md, rules, tail, hooks and `session-context.sh` were trimmed to cap the per-session load (`scripts/measure-seeded-load.sh`). This note is static; regen never edits it.
- `fences/` holds the fence snapshots (`check-fences.sh`); `exceptions.txt`, `formatter-owned.txt`, `user-edited.txt`, `line-budget.txt`, `unfenced.txt` and `placeholders.env` are read as before.
