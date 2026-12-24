- The gate ratchet refuses a `.claude/gate-baseline.txt` whose first line ends in a carriage return, as
  `gate-baseline.sh validate` already does. A version or route key nested inside another object of
  `.claude/harness.json` is no longer read as the top-level key.
  A baseline already committed with carriage returns can still be repaired to the same rows with LF line ends.
