- Breaking: the plugin is now `protostar`, and every skill is `protostar:add`, `protostar:migrate`,
  `protostar:scaffold` or `protostar:standards`. The names with the `templatecentral` prefix no longer resolve. To move an
  existing install, follow the upgrade steps in the README: the marketplace `renames` map alone moves only an
  enabled user-scope install. Then run `protostar:migrate` in each project the plugin scaffolded.
