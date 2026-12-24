- A project that kept an older `scripts/lib.sh` no longer has its configured base key ignored: every seeded script
  that asks `lib.sh` for the base now stops and asks for the current `scripts/lib.sh` when `protostar.base` or
  `templatecentral.base` is set. `verify-harness.sh --base auto` names the cause when the two keys differ.
- `check-harness-base.sh` finds `lib.sh` when it is run from a subfolder; before, it failed with
  "No such file or directory".
