- The seeded CI gate ratchet step no longer fails with a `usage:` error when the base branch holds a `ci-gates.sh`
  from 7.x, which has no `ratchet` command: the PR's own copy runs it, with a notice. When the base copy has
  run, the step puts the PR's own `ci-gates.sh` back.
- On Azure the gate ratchet is now the last step of its job, so a red ratchet no longer skips the checks that
  came after it. The TypeScript pipeline runs lint, duplication and dead code before the gates include.
