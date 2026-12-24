- A project that kept an older `scripts/lib.sh` no longer has its configured base key ignored: every seeded script
  that asks `lib.sh` for the base now stops and asks for the current `scripts/lib.sh` when `protostar.base` or
  `templatecentral.base` is set. `verify-harness.sh --base auto` names the cause when the two keys differ.
- `check-harness-base.sh` judges the project folder that holds it, from any current folder; a relative path to it
  no longer fails with "No such file or directory". A project in a subfolder of a repository is not supported by
  this check: it stops with a message when the base holds the project's checker.
