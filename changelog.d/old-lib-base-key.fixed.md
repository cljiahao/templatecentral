- A project that kept an older `scripts/lib.sh` no longer has its configured base key ignored: the gates that read
  `protostar.base` or `templatecentral.base` now stop and ask for the current `scripts/lib.sh`.
  `verify-harness.sh --base auto` names the cause when the two keys differ.
