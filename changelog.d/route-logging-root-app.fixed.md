- The Next.js route-logging check scans `app/api` when the project has a root `app/` folder, as Next.js does, instead of
  always scanning `src/app/api`. An adopted root-app project now gets findings it missed; record existing ones with `--gate-baseline`.
