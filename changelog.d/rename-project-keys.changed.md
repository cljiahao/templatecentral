- Three names written into your project move to `protostar`: the manifest key `protostar_version`, the git key
  `protostar.base` and line 1 of `.claude/gate-baseline.txt`. New projects get only the new names and the older
  ones are still read. A refresh of an older project writes both version keys, so the gates that judge it can
  read them, and the next version's refresh drops the old key and moves line 1. Merge each refresh before you
  run the next one.
