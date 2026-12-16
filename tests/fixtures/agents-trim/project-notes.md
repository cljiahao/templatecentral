
## Project notes

- Payments run through the ledger service; never write balances directly, always post a journal entry.
- Feature flags live in `config/flags.yml`; a flag is removed in the release after it reaches 100 percent.
- Releases are cut from `main` on Tuesdays. Hotfixes branch from the last tag and merge back the same day.
- The staging database is reset every Sunday night; do not keep long-lived test data there.
- Background jobs must be idempotent. A job that cannot be retried safely needs a design note in `docs/`.
- Customer-facing copy changes go through the content team; engineers do not edit strings in `locales/` directly.
- Logs must never carry account numbers or names. Mask with the shared redaction helper before logging.
- Third-party API clients live in one folder per vendor, each with its own timeout and retry settings.
- Database migrations must be reversible and ship in their own commit, ahead of the code that needs them.
- Dashboards and alerts are owned by the on-call rota; add an alert with every new queue or scheduled job.
