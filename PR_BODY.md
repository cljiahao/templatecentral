## What

`docs/practices.md`: one table that maps practices from outside sources (vstack, its AEVF v1.0 specification with one row per principle, three other vocsong repos, and Lauren Tan's talk) to the seeded file that implements each, with a status (covered, partial, not adopted) and a source link per row.

`scripts/practices-map.test.sh`: fails when a row has no source link or a bad status, when a path in the Seeded files column does not exist, when a covered or partial row names no path, or when a not adopted row names one. It carries probes for each failure. Wired into `validate-skills.yml` and `scripts/run-gates.map`.

## Threat model

Not a gate: the check only keeps a doc honest. The workflow edit adds one test step and removes none. A wrong status or a path that exists but implements nothing is not caught; that is stated in the script header.

## Allow-list design

Closed: the Seeded files cell holds only backticked repo-relative paths that exist; the status is one of `covered`, `partial`, `not adopted`; each row needs a source link. Anything else fails.

## Probe list

Planted in the script: missing path, no source link, bad status, covered with no path, not adopted with a path, absolute path, `..` path, empty table. Legitimate route: the real `docs/practices.md` passes.

## Not in this PR

Gaps stay as table rows (partial or not adopted). None is implemented here.

## Limits

The check proves a path exists, not that it implements the practice. vstack's fetched docs do not name V1 to V6 (stop budget, red-on-base, risk tiers, retro); those rows rest on the ideas templateCentral adopted and say so.

🤖 Generated with [Claude Code](https://claude.com/claude-code)
