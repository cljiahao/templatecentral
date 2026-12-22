- The seeded test-count gate no longer skips a TypeScript project with no tests when its recorded
  `min_tests` is above 1, or when an earlier commit had a test file, a test runner or a `test:ci`
  script. The seeded supply-chain gate fails a `uv.lock` that lists none of the dependencies
  `pyproject.toml` declares, or that names a package it has no entry for.
