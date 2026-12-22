- Adopt guide: the health route step installs `pino` and `pino-pretty` and copies the logger before the wrapper that imports it,
  and it runs before the step that records the gate baseline.
- Adopt guide: the `check` script's helper files are copied before the script names them, and the baseline run says to install and build first.
- Adopt guide: a hashed pip lock installs in two runs, because one run with `requirements-dev.txt` fails in hash mode.
- Next.js health route: no unused `_req` argument, so a project lint config without an underscore exception accepts it.
- FastAPI adopt: a flat app with no package under `src/` gets an empty `src/core` package and a placeholder layer contract, with a note that it checks nothing yet.
