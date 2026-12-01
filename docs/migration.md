# Migrate DSC Registry to Fleet Config

Fleet Config uses `Bpoe/fleetcfg` for the server and administration CLI, and
`Bpoe/fleetsync` for the synchronization daemon. The executables are
`fleetcfgd`, `fleetcfg` and `fleetsyncd`. The existing `dscd` executable and
Microsoft DSC runtime continue to use their existing packages and configuration.

The HTTP origin, `/v1` routes, authorization schemes, key and token formats,
database schemas, machine UUIDs, report contents and paths stored in SQL,
configuration revisions, and ETag generation are compatible. A server can be
upgraded before its sync clients. Use the existing administrator and machine
credentials. For the machine procedure, see the [sync migration guide][sync].

## Server

1. Record the current HTTP origin, service arguments, systemd or SCM overrides,
   SQLite path or PostgreSQL DSN, report root and mounts, TLS paths, event
   configuration, and any environment files. Stop all legacy replicas,
   processes or containers. Back up the database and report tree as a pair.
   For SQLite, make a consistent offline backup. If moving the database by
   filesystem operations, keep any remaining WAL or SHM files with the
   database. For PostgreSQL, retain the existing DSN and schema. Keep the report
   tree layout and relative paths exactly as they are.
2. On Linux, stop and disable `dscregd.service` with
   `sudo systemctl disable --now dscregd.service`, then remove the legacy
   package with `sudo apt remove dscregd` or `sudo rpm -e dscregd`. For a
   manual installation, remove the old unit from the systemd search path and
   reload systemd. Retire any legacy drop-ins, timers or restart automation.
   Install the `fleetcfgd` package and reapply the needed overrides to
   `fleetcfgd.service`. The packages declare a conflict so the package
   manager cannot install both names together. The new unit also conflicts
   with the legacy unit if both are present in systemd.
3. The new Linux directories are `/etc/fleetcfgd` and `/var/lib/fleetcfgd`.
   Populate `/etc/fleetcfgd/config.json` from the existing service
   configuration and explicitly set the current SQLite file (still named
   `registry.db` by default) or PostgreSQL DSN and current report root. If
   moving the data to `/var/lib/fleetcfgd`, update those paths and any
   certificate, key, password-file and environment-file references. Grant
   the new `fleetcfgd` service user and group the necessary access to the
   selected directories and files. Preserve restrictive permissions and
   account for numeric IDs on shared volumes. For external writable paths,
   update `ReadWritePaths` and `RequiresMountsFor` as appropriate.
4. On Windows, stop and disable `dscregd` and install a Fleet Config MSI with
   a higher MSI product version. Its major upgrade removes the old MSI and
   service before installing the new manual-start service. For a manually
   registered service, stop and delete it before installation. Check that
   `Get-Service dscregd -ErrorAction SilentlyContinue` returns no service.
   Copy or move the existing configuration to
   `%ProgramData%\fleetcfgd\config.json` and point it at the existing data,
   or move the data after the old service is stopped and update the paths.
   Relative paths in the JSON are resolved relative to the JSON file.
   Preserve ACLs giving Administrators, SYSTEM and LocalService access.
   Reapply site-specific service and firewall settings.
5. For containers, replace `ghcr.io/bpoe/dsc-registry` with
   `ghcr.io/bpoe/fleetcfg` at an approved tag or digest and change the default
   configuration mount to `/etc/fleetcfgd/config.json`. Keep the existing
   persistent volume names, database and report mounts, container UID/GID,
   and externally visible origin. Remove every old container and disable
   any old restart or deployment jobs before starting the replacements.
6. Start the new server. Check readiness at `/health/ready`, authenticate
   with an existing administrator key, and verify an existing machine,
   configuration revision and stored report. An authenticated conditional GET
   with a saved machine ETag returns 304 if the desired collection is
   unchanged. Investigate an empty database or missing reports before
   re-enabling traffic. Bootstrap is for an empty server or explicit
   administrator recovery.

## Administration CLI and observability

- Move the CLI configuration directory from `dscreg` to `fleetcfg` under
  `$XDG_CONFIG_HOME`, `~/.config`, or `%APPDATA%`, as appropriate. Move the
  whole directory so relative credential paths remain valid and update any
  absolute references. The CLI uses the old default location while the new
  default config is absent.
- Rename `DSCREG_CONFIG`, `DSCREG_CONTEXT`, `DSCREG_SERVER`,
  `DSCREG_API_KEY` and `DSCREG_API_KEY_FILE` to the corresponding
  `FLEETCFG_*` names. The old variables remain available as fallbacks.
  Generate new completion scripts using `fleetcfg completion SHELL` and
  remove the corresponding `dscreg` completion from the shell setup.
  Existing `dscreg/v1` input manifests are accepted. Exports use
  `fleetcfg/v1`, which can also be used in new manifests.
- Update observability queries to match default `service.name=fleetcfgd`,
  instrumentation scopes under `github.com/Bpoe/fleetcfg`, and metric and
  trace attribute names under `fleetcfg.*`. Keep any operator-supplied
  `OTEL_*` settings. CloudEvent consumers filtering on `source` should
  accept `fleetcfg` and `dsc-registry` during the cutover. Event types,
  subjects, broker addresses and configured credentials continue to work.

## Rollback and release coordination

Stop all Fleet Config instances and disable their startup mechanisms before
reinstalling or starting the old version. Use the current database and report
tree with the old server configuration, including updated paths if the data
moved. If a point-in-time restore is necessary, restore the database and
report tree together. For an MSI rollback, uninstall the newer MSI before
reinstalling the old one. For Linux, remove the conflicting new package before
reinstalling the old one.

After branch review, coordinate the GitHub repository and container namespace
cutover, review Actions settings and update clone URLs, Go imports, automation
and downstream image references. Build and validate both releases before
publishing. The first renamed package or MSI should have a version higher
than the last legacy release in that repository.

[sync]: https://github.com/Bpoe/fleetsync/blob/main/docs/migration.md
