# Operating Fleet Config

This runbook covers one `fleetcfgd` installation and a bounded two-replica
verification. It does not provision PostgreSQL HA, NFS, load balancers, cloud
resources or a sync agent. Two API replicas alone are **not HA**: the database,
report server, network, TLS edge and operator recovery are separate failure
domains. No machine-count, latency, failover-time or power-loss guarantee is
implied. Agents keep their cached desired state during an outage.

## Linux installation

Use a reviewed release/commit and Go matching `go.mod`. Record the commit,
binary checksum, database version, report mount/export, configuration and
backup identifiers in protected operator records. Build on a trusted builder:

```sh
CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -o fleetcfgd ./cmd/fleetcfgd
sha256sum fleetcfgd
# Use GOARCH=arm64 for ARM64 hosts. No DSC binary or C compiler is required.
```

The following are **operator installation instructions**, not actions performed
by this repository or its tests. On a systemd Linux host, create a dedicated
non-login `fleetcfgd` service account, then install:

```sh
sudo install -m 0755 fleetcfgd /usr/local/bin/fleetcfgd
sudo install -d -o root -g fleetcfgd -m 0750 /etc/fleetcfgd
sudo install -d -o fleetcfgd -g fleetcfgd -m 0700 /var/lib/fleetcfgd
sudo install -d -o fleetcfgd -g fleetcfgd -m 0700 /var/lib/fleetcfgd/reports
sudo install -m 0644 deploy/fleetcfgd.service /etc/systemd/system/fleetcfgd.service
```

Create `/etc/fleetcfgd/config.json`, owned by root, group `fleetcfgd`, mode `0640`
(or service-owned `0600` in a non-writable parent):

```json
{
  "listenAddress": "127.0.0.1:8080",
  "database": {"engine": "sqlite", "dsn": "/var/lib/fleetcfgd/registry.db"},
  "reportRoot": "/var/lib/fleetcfgd/reports"
}
```

HTTPS is recommended to encrypt credentials in transit; configure native TLS
or a trusted TLS edge when appropriate for the deployment. HTTP is fully supported
without special settings. Run bootstrap as
the service user in a private, non-recorded terminal, storing its one-time key
in a secret manager; do not send it to journald:

```sh
sudo -u fleetcfgd /usr/local/bin/fleetcfgd bootstrap -config /etc/fleetcfgd/config.json
sudo systemctl daemon-reload
sudo systemctl enable --now fleetcfgd
curl --fail --max-time 5 http://127.0.0.1:8080/health/ready
```

If using a TLS edge, check HTTPS and authentication through it as well. An unauthenticated
`GET /v1/machines` must return `401`; readiness must return `200`. A service
restart does not bootstrap again, rotate keys, alter desired revisions or
scavenge reports. `systemctl stop` sends SIGTERM and drains requests; the unit's
25-second stop limit exceeds the default 15-second application shutdown
deadline. If increasing `shutdownTimeout`, increase the unit/container stop
limit too. Keep sufficient free space for both the old and new full report,
WAL growth and backups. Limit service memory/CPU and edge traffic based on
measurements, not a claimed machine capacity.

## Release packages

Download a reviewed, published release from
[GitHub Releases](https://github.com/Bpoe/fleetcfg/releases). Linux amd64
and arm64 each have a `.tar.gz`, `.deb` and `.rpm`; Windows amd64 has a `.zip`
and `.msi`. All eight assets share one `SHA256SUMS` manifest. From a directory
containing all assets, run `sha256sum --check --strict SHA256SUMS`. For a single
asset, compare its SHA-256 to that exact filename's entry (PowerShell:
`Get-FileHash .\fleetcfgd-vX.Y.Z-windows-amd64.msi -Algorithm SHA256`).
These builds are **not signed**; retrieve checksums from the trusted release
page. Checksums are not independent authentication.

Archives contain both versioned `bin/fleetcfgd` and `bin/fleetcfg` (`.exe` on Windows),
operator/API/CLI docs, the license, and example configuration.
Linux archives also include the manual systemd unit from `deploy/`. Extract a
Linux archive, change to its top-level directory, and follow the manual install
above using `bin/fleetcfgd` rather than a locally built binary. The archive unit
uses `/usr/local/bin/fleetcfgd`.
For CLI-only use, copy `bin/fleetcfg` into a directory on `PATH` (for example
`sudo install -m 0755 bin/fleetcfg /usr/local/bin/fleetcfg` on Linux), or copy
`bin\fleetcfg.exe` to a user-controlled directory on Windows and add that directory
to your user `PATH`. Neither binary needs to be kept beside the other.
`fleetcfg --version` shows the release and source commit; see
[the CLI guide](cli.md) for remote connection and credential setup.
The CLI needs no local DSC, `dscd`, sync daemon or running Fleet Config server.

### Linux DEB/RPM

Install with `sudo apt install ./fleetcfgd_X.Y.Z_amd64.deb` or
`sudo dnf install ./fleetcfgd-X.Y.Z-1.x86_64.rpm` (use `arm64` / `aarch64` for
ARM64). Packages install `/usr/bin/fleetcfgd` and `/usr/bin/fleetcfg` (on `PATH`), a systemd unit referencing the daemon
path, docs under `/usr/share/doc/fleetcfgd`, and the license. They create a
non-login `fleetcfgd` account and private `/etc/fleetcfgd`, `/var/lib/fleetcfgd` and
`/var/lib/fleetcfgd/reports` directories when absent; existing ownership and modes
are not changed.

The service is **not enabled or started on first installation**. Copy
`/usr/share/doc/fleetcfgd/config.example.json` to `/etc/fleetcfgd/config.json`,
restrict it to the service account (mode `0600`), and review it. The example
binds ordinary HTTP on loopback. HTTP also supports other listening interfaces;
configure native TLS or a reverse proxy if HTTPS is desired. Bootstrap privately as
`fleetcfgd` using `/usr/bin/fleetcfgd bootstrap -config /etc/fleetcfgd/config.json`,
then `sudo systemctl enable --now fleetcfgd`. Do not reinstall the manual unit
over the packaged unit.

Upgrades try to restart an already running service, respecting an
administrator-stopped service. Removal/purge stops and unregisters the service,
but intentionally retains the account, configuration, database and reports.
Do not migrate a manual installation over the top of a package without reviewing
unit paths and ownership. Automated upgrade testing is deferred; take a paired
cold backup before upgrades. RPM smoke tests verify console startup/restart
and removal in Fedora without systemd, not RPM systemd lifecycle.

### Windows MSI and native service

Use an elevated terminal to install:
`msiexec.exe /i fleetcfgd-vX.Y.Z-windows-amd64.msi`.
The MSI installs both `fleetcfgd.exe` and `fleetcfg.exe` to `%ProgramFiles%\fleetcfgd`
and adds that directory to the machine `PATH` (open a new terminal after install).
Only the daemon registers a **manual-start**
`fleetcfgd` service running as `NT AUTHORITY\LocalService`, and creates protected
`%ProgramData%\fleetcfgd` and `reports` directories. Only SYSTEM, Administrators
and LocalService receive access to this data tree. It does not install active
configuration, start the service or provision credentials.

Copy `%ProgramFiles%\fleetcfgd\config.example.json` to
`%ProgramData%\fleetcfgd\config.json` in an elevated terminal. Database/report
paths in this example resolve relative to that configuration file, not SCM's
working directory. Configure a TLS edge or native TLS first and grant
LocalService access to any separately stored TLS private key. Run
`& "$env:ProgramFiles\fleetcfgd\fleetcfgd.exe" bootstrap -config "$env:ProgramData\fleetcfgd\config.json"`
privately and protect its one-time output; then `Start-Service fleetcfgd`.
After confirming readiness, operators may choose automatic startup with
`Set-Service fleetcfgd -StartupType Automatic`.

SCM stop/shutdown requests use the same bounded HTTP drain as console shutdown.
Service logs go to the Windows Application event log under source `fleetcfgd`;
console invocations still log to stderr. No secrets or request bodies are added
to logs. The CLI is never a service. The ZIP contains the same daemon, CLI and docs but **does not register a
service**, event source or data ACLs; use the MSI for native service installation.
No DSC runtime, evaluator or Windows sync client is bundled.

MSI uninstall stops/removes the service, both binaries and the installed `PATH`
entry while retaining the protected
data tree, including configuration, SQLite and reports. Back up these files
before changing versions. MSI supports major upgrades/downgrade rejection,
but automated upgrade/migration and custom service-account/startup-setting
preservation are not certified by this pipeline. Repair/reinstall may restore
the packaged manual-start LocalService registration.

### Maintainer release procedure

Merge the release changes into `main`, review its CI, then create and push a
stable tag such as `v1.2.3` on the reviewed commit. Tags on commits not in `main`
are rejected. MSI imposes major/minor <= 255 and patch <= 65535; prereleases,
leading zeroes and build metadata are not accepted.

The tag run reruns all Go/SQLite/PostgreSQL and race/fuzz checks before native
package builds. Container and shared-volume deployment checks then reuse the
validated package artifacts from that same run, without another Go build.
Package lifecycle tests check **both packaged binaries** against their
archive counterparts and their injected version/commit, standalone CLI help
before any server configuration, CLI `PATH` installation/removal, one-time bootstrap, health,
authorization, configuration ETags, report upload/retry and retrieval after
restart. All platforms check that uninstall retains a stored report alongside
SQL and configuration. DEB tests use Ubuntu systemd (amd64/arm64), RPM tests
use Fedora containers without
systemd (amd64/arm64), and MSI tests use Windows SCM (amd64), including private
data ACLs and uninstall preservation. It does not certify upgrades, real NFS,
capacity, RPM systemd behavior, or Authenticode/package signatures.

Only successful package jobs upload artifacts. The release job downloads from
that invoking run, verifies the exact eight-asset set, both executable archive
entries and all checksums, rechecks
the remote tag's commit, and creates a draft with generated notes and combined
checksums only after both container startup/readiness smoke tests pass. Only that
final draft job receives `contents: write`. Existing releases,
including drafts, are never intentionally overwritten; a failed partial draft
requires manual inspection/removal before rerunning. Do not move a published
tag or replace published assets: issue a new version. Review the draft's
assets, notes and acceptance limitations, then publish it manually. Publishing
a stable release triggers the separate GHCR workflow described below. A tag
push or draft creation never publishes an image. Neither workflow deploys
anything to a server.

## Containers

### Images and publication

Published stable releases provide `ghcr.io/bpoe/fleetcfg` for `linux/amd64`
and `linux/arm64`. The multi-platform manifest lets Docker select the native
architecture. Each release publishes only its exact `vX.Y.Z` tag, for example
`ghcr.io/bpoe/fleetcfg:v0.1.0`. There are no unprefixed, minor-version or
`latest` aliases. Drafts, prereleases and pull requests do not publish images.

The Dockerfile **does not compile Go or download application dependencies**.
It copies `bin/fleetcfgd` from the existing Linux release archives. Package
lifecycle tests remain responsible for binary validation. Container CI
downloads those same-run artifacts, builds each image on its native runner,
and checks `/health/ready` using the default command and a mounted
configuration. The AMD64 image also runs the existing two-replica
PostgreSQL/TLS recovery test.

After manual release publication, `publish-container.yml` downloads only that
release's two Linux archives and `SHA256SUMS`, verifies the archive checksums,
and extracts the executables. One Buildx build/push uses the **Dockerfile at
the release's tagged commit** to publish both architectures to GHCR. It does
not rebuild Go, rerun package tests, or rebuild and retest the images.

The workflow authenticates with `GITHUB_TOKEN`, with `contents: read` and
`packages: write` only; no PAT is needed. All other build/validation jobs lack
package write permission. **One-time owner setup:** GHCR creates new packages
as private by default. After the first publication, change the package's
visibility to public in GitHub package settings to allow anonymous pulls.
If the package already exists, ensure this repository has Actions write
access. Do not put registry credentials into the image or Compose file.

The publishing job summary reports `ghcr.io/bpoe/fleetcfg@sha256:...`
for that multi-platform index. A failed publication can
be retried by rerunning the failed workflow; it still uses that release's
assets, not a recent CI run. Never move a release tag or replace its assets.

Use a reviewed version such as `ghcr.io/bpoe/fleetcfg:v0.1.0` to select a
release. For an immutable deployment, use the **index digest** from the job
summary as the Compose `image`, for example
`ghcr.io/bpoe/fleetcfg@sha256:<index-digest>`. Version tags can be republished
by workflow retries; digest pinning is stronger.

### Single-instance homelab Compose

The runtime uses a digest-pinned Alpine image with bundled CA roots,
port 8080, and UID/GID `65532:65532`, not root. Its default command is
`fleetcfgd -config /etc/fleetcfgd/config.json`. Mount a readable configuration at
that path; omitting native TLS settings selects HTTP and logs one startup
warning. The image does not ship an active configuration. Without a mounted
configuration, startup fails rather than exposing an unconfigured service.
Explicit container arguments replace the default command, so `--version`,
`bootstrap -config ...`, and custom server flags remain available.

This example assumes an existing
TLS reverse proxy on the same host. Save this as `compose.yml` in a private
operator directory, **not** in the source checkout:

```yaml
name: fleetcfg
services:
  fleetcfg:
    image: ghcr.io/bpoe/fleetcfg:v0.1.0
    user: "65532:65532"
    read_only: true
    tmpfs:
      - /tmp:rw,noexec,nosuid,size=16m,mode=1777
    volumes:
      - ./config.json:/etc/fleetcfgd/config.json:ro
      - ./data:/data
      - ./reports:/reports
    ports:
      - "127.0.0.1:8080:8080"
    restart: unless-stopped
    stop_grace_period: 25s
```

Save the following as `config.json` in that same operator directory:

```json
{
  "listenAddress": "0.0.0.0:8080",
  "database": {"engine": "sqlite", "dsn": "/data/registry.db"},
  "reportRoot": "/reports"
}
```

Prepare permissions on the Linux Docker host before starting; bind mounts do
not inherit the image's directory ownership:

```sh
mkdir -p data reports
sudo chown 65532:65532 data reports
sudo chmod 0700 data reports
sudo chown root:65532 config.json
sudo chmod 0640 config.json
docker compose pull
# Run privately and capture the one-time key in a secret manager, not logs.
docker compose run --rm --no-deps fleetcfg bootstrap -config /etc/fleetcfgd/config.json
docker compose up -d
curl --fail --max-time 5 http://127.0.0.1:8080/health/ready
```

Keep **both** persistent mounts: `data` contains the SQLite database and its
WAL/SHM siblings, and `reports` contains original sensitive report envelopes.
SQLite storage must be local, never NFS/SMB, and supports only one active API
instance. Take a [paired cold backup](#paired-backup-and-restore) before
upgrading; never replace persistence with an ephemeral container filesystem.
Adjust host permissions deliberately for rootless Docker/user-namespace
mapping rather than running the application as root or using world-writable
directories.

Configure the existing host Nginx/Caddy or equivalent TLS edge to forward to
`127.0.0.1:8080`, use a trusted certificate, preserve authorization/cache
headers, and disable shared caching as described in
[external TLS termination](#external-tls-termination-and-probes).
No server-side proxy assertion is needed. For this TLS-edge example, keep port
8080 restricted to the proxy. If the proxy runs in Docker instead, connect
it to a private shared network and remove the host port mapping; do not use
the proxy container's own loopback to reach the API.

There are no implicit application environment overrides. Optional eventing
explicitly references a password environment variable by name; supply it through
the deployment's protected secret mechanism. Mount configuration read-only and
never bake keys, passwords, databases or reports into an image. See the
[eventing guide](eventing.md) for RabbitMQ provisioning, TLS/SASL, diagnostics,
delivery limitations and the additional bounded event-drain shutdown timeout.

For multiple replicas all containers must use PostgreSQL and see the **same**
report directory; two identically named local directories on different hosts
are not shared storage. Named Docker volumes on one Docker host are not NFS
and do not establish cross-host availability.

### Local image assembly from an existing executable

From the source checkout, stage an existing CGO-free Linux executable for the
chosen architecture, then assemble the image:

```sh
mkdir -p dist/container/amd64
install -m 0755 /path/to/existing/bin/fleetcfgd dist/container/amd64/fleetcfgd
docker build --platform linux/amd64 -t fleetcfgd:local .
```

For ARM64 use `dist/container/arm64/fleetcfgd` and `--platform linux/arm64`.
For a release binary, first verify and extract the archive as described in
[release packages](#release-packages), then stage its `bin/fleetcfgd` above.
Only the two exact staged binary paths are allowed by `.dockerignore`; even
other files under `dist` are excluded. Generated executables stay gitignored.
Docker does not build source. For local source testing, build once outside
Docker using the [Linux build command](#linux-installation), then stage that
output. CI and release publication instead always reuse package archives.

## Databases and migrations

SQLite DSNs are plain local filenames, not `file:` URIs. Keep the DB and
`-wal`/`-shm` siblings on local storage, never NFS/SMB. WAL, foreign keys,
`synchronous=FULL`, bounded busy timeout and one pooled connection are applied
by the server. Only use one active SQLite API installation.

For PostgreSQL, create a dedicated database/owner on the operator-managed
server. The account needs DDL rights in its schema for the embedded migrations,
and normal read/write rights for runtime. Example protected configuration:

```json
{
  "listenAddress": "10.0.0.10:8080",
  "database": {
    "engine": "postgres",
    "dsn": "host=db.example port=5432 dbname=registry user=registry sslmode=verify-full sslrootcert=/etc/fleetcfgd/db-ca.pem passfile=/etc/fleetcfgd/pgpass"
  },
  "reportRoot": "/var/lib/fleetcfgd/reports"
}
```

Use the actual backend's intended listen address, not this illustrative
address. URI DSNs (`postgres://registry@db.example/registry?sslmode=verify-full`)
are also supported. Password files use libpq's
`host:port:database:user:password` format and mode `0600`, owned/readable by the
service user; escape `:` and `\` as required. The hostname must match the
database certificate. Never place production passwords in CLI arguments,
shell history, source control, telemetry or health response bodies.

Migrations are embedded explicit SQL, applied in a transaction at **every
startup** when needed; there is no separate migrate command. PostgreSQL
replicas serialize initialization with an advisory transaction lock. Current
versions are SQLite **5** and PostgreSQL **6**. These migrations add the report
file cleanup outbox, preserve the latest receipt per machine and configuration,
and enqueue files from older, hidden reports for cleanup. A failed migration
rolls back. An unsupported, future or non-contiguous ledger prevents startup.
Never edit the migration ledger to bypass this. Before an
upgrade take a paired backup; migrate one stopped/drained deployment first.
There is no promise that an older binary can read a newer schema: rollback
means restoring a matching pre-upgrade database/report pair and binary.

The machine-name migrations add an internal indexed unique key generated by
`NFC(full Unicode case fold(NFC(name)))`, using the same Go helper as creation
and lookup. SQLite uses binary comparison and required-key triggers;
PostgreSQL uses `C` collation and a validated required-key check. Existing rows
are backfilled in bounded batches within the migration transaction. Original
names, UUIDs, credentials, revisions, and report references are preserved.
Unexpected names that collide under these rules cause startup migration to
fail and roll back completely; the service never renames or deletes a machine
to resolve a collision. There is no automatic duplicate-cleanup tooling.

Name-key normalization is part of the storage contract. A future change to
Unicode normalization/folding rules must deliberately migrate stored keys,
not mix keys produced under different rules. Do not write machine names or
derived keys independently through ad hoc SQL.

Each PostgreSQL API instance can open ten pooled connections; budget database
connections for all replicas, migrations and maintenance. Observe
pool waits and server-side locks, transaction durations, deadlocks, WAL/disk
pressure, replication lag and autovacuum using PostgreSQL's supported
monitoring. Application transaction timing includes lock waits and, for report
publication/reads, filesystem work; it is **not** pure SQL execution timing.

## NFS/report filesystem

Provision the share outside this project. Use consistent service UID/GID and
private ownership on every client; keep root squash and restrict export/network
access. Reports can contain secrets from DSC. Encrypt/protect storage, snapshots,
backups and traffic according to the deployment's requirements. Test the actual
client, server, mount options and security model, not only a local directory.

An illustrative operator-managed Linux mount is:

```fstab
nfs.example:/registry /var/lib/fleetcfgd/reports nfs4 rw,hard,_netdev,nosuid,nodev,noexec,vers=4.1 0 0
```

Do not mount anything as part of the demo script. Configure boot dependencies so
the service **cannot start on the empty local mountpoint** if NFS is missing.
For that exact mountpoint add a systemd drop-in:

```ini
[Unit]
RequiresMountsFor=/var/lib/fleetcfgd/reports
[Service]
ExecStartPre=/usr/bin/mountpoint -q /var/lib/fleetcfgd/reports
```

Also confirm `findmnt -T /var/lib/fleetcfgd/reports -o FSTYPE,SOURCE,OPTIONS`
shows the intended `nfs`/`nfs4` export, not a local bind mount. Do not print
this path/source in routine service logs. Container bind mounts must originate
on that verified host mount. Match platform SELinux/AppArmor labels without
disabling confinement globally.

Startup validation checks database access and creates/writes/closes/reads/removes
a private report file. Health endpoints perform no dependency I/O and cannot
confirm mount identity, free space or detect replacement of the root.
Changing an original symlink does not redirect an active instance. Mounts and
all canonical parents are trusted operator-controlled paths. Stop all replicas
before changing the root/mount. Hard NFS operation I/O can block beyond an HTTP
deadline; portable filesystem calls cannot forcibly cancel a kernel call.
Do not use `soft` mounts to hide storage errors. Successful write/sync/close
and SQL acknowledgements must be honored by the storage/server; the application
does not provide a distributed DB/filesystem transaction or certify power-loss
durability of a particular NFS server.

File writes complete before SQL publication. Replacement, configuration
deletion and machine deletion enqueue retired paths in the same SQL
transaction. The server's cleanup worker wakes on local commits and checks
the outbox on startup and every 15 seconds. It processes up to 64 records at a
time with a five-minute lease. PostgreSQL workers skip each other's locked
records. Unlinks run with the SQL connection returned to its pool. Failed
deletions retry with exponential backoff and rate-limited warnings. Claims
left by an interrupted shutdown become eligible after the lease expires.
Hidden report history is queued for retirement during migration.

Known unpublished candidates are queued when SQL is available. A crash
before publication or enqueue can leave an untracked file. Use the bounded
offline cleanup procedure with **all replicas stopped** so a candidate cannot
still be in flight. [Offline orphan cleanup](../README.md#bounded-offline-orphan-cleanup)

## HTTP, HTTPS and health

`fleetcfgd` serves HTTP unless both `tls.certFile` and `tls.keyFile` are configured,
which selects native HTTPS. HTTP is fully supported on loopback, non-loopback,
wildcard and hostname listen addresses, without opt-in flags, special settings,
proxy assertions or operator confirmation. The default is `127.0.0.1:8080`;
listen addresses must have a valid numeric port.

**HTTPS is recommended** because it encrypts API keys and registration tokens in
transit. Administrators decide what is appropriate for their deployment.
When serving HTTP, the existing structured logger emits this warning once per
startup, not per request:

```text
HTTP transport is unencrypted; API keys and registration tokens may be exposed in transit
```

The warning is informational and does not block startup, including behind a
TLS-terminating proxy. Native HTTPS does not emit it. The server never
automatically enables TLS or redirects HTTP to HTTPS. API keys, registration
tokens and authorization rules are unchanged over either transport. TLS has no
CLI flags and no environment overrides. Obsolete `externalHttps` and
`developmentHttp` JSON properties are ignored like any other unknown settings.

### Native HTTPS

A complete single-node SQLite configuration, saved as `config.json`:

```json
{
  "listenAddress": "127.0.0.1:8443",
  "tls": {
    "certFile": "certs/server.crt",
    "keyFile": "certs/server.key"
  },
  "database": {
    "engine": "sqlite",
    "dsn": "data/registry.db"
  },
  "reportRoot": "data/reports"
}
```

Create the database parent and report root, install the PEM files, then run
`fleetcfgd -config config.json` (Windows: `.\fleetcfgd.exe -config .\config.json`).
All relative paths shown here are relative to the configuration file directory;
absolute TLS paths remain unchanged. For remote clients, replace the loopback
listen address with the intended local interface or hostname and configure firewall
access deliberately.

`tls.certFile` contains the server certificate first, then any intermediate
certificates needed to build the chain. `tls.keyFile` contains its matching,
unencrypted PEM private key. Both must be nonempty. Unknown nested TLS properties
are ignored for forward and backward compatibility; an unknown-only `tls`
object does not select native TLS mode. Duplicate properties and nulls or wrong
types for recognized TLS settings are rejected by the configuration loader.
Unreadable/missing files, malformed PEM and mismatched keys fail startup
**before opening the listener**, with redacted diagnostics and no HTTP fallback.

Native TLS requires TLS 1.2+ and leaves cipher suites and protocol negotiation,
including HTTP/2, to Go's secure defaults. Clients must trust the issuing CA and
connect using a DNS name in the certificate SAN (for example `localhost`).
Connecting to `https://127.0.0.1` instead requires an IP SAN for `127.0.0.1`;
the listener's IP need not be the hostname used in the URL. Include all intended
service DNS names in deployed certificates. A Common Name alone is insufficient.
Install trust on every client; never bypass certificate verification.

Protect the key against reading **and replacement** by untrusted accounts.
On POSIX, use a protected directory and a service-owned key mode `0600`, or a
root-owned key mode `0640` with a dedicated service group and directory `0750`.
On Windows, remove inherited broad access and grant only the service identity
read access and authorized operators write access; protect the parent directory
too. Do not print PEM data, put private keys in logs/source control/images, or
send private keys to clients. The server does not use Windows certificate
stores, issue/renew certificates, support encrypted-key passphrases, hot reload
files, or require client certificates.

For replacement, install a valid matching certificate/key pair with the same
protected permissions and **restart `fleetcfgd`**. The running process keeps its
loaded certificate until restart. Plan expiry monitoring/renewal externally;
drain and restart replicas individually when available. Normal timeouts,
readiness checks and graceful shutdown apply unchanged.

### Windows local HTTPS with PowerShell

This is a disposable localhost test, not a production certificate authority.
Use **PowerShell 7.4+ on Windows** (`pwsh`, .NET 8+) and the built-in Windows
PKI cmdlets. PowerShell 7 is an additional installation on systems that ship only
Windows PowerShell 5.1. The .NET `ExportCertificatePem` and
`ExportPkcs8PrivateKeyPem` methods below are not available in Windows PowerShell
5.1; `Export-Certificate` alone exports only the public certificate, not a PEM
private key. This example needs no OpenSSL. An alternative for older shells is
an explicitly installed OpenSSL tool and a protected PFX export/conversion;
never assume `Export-PfxCertificate` produces PEM.

From the repository root in a private PowerShell 7.4+ terminal, build the binary,
create a dedicated test directory, and restrict its ACL **before writing keys**:

```powershell
$ErrorActionPreference = 'Stop'
go build -o fleetcfgd.exe .\cmd\fleetcfgd
if ($LASTEXITCODE -ne 0) { throw 'Build failed' }
$demo = Join-Path $PWD 'native-https-demo'
New-Item -ItemType Directory -Path $demo | Out-Null # Use a new directory
$identity = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
icacls.exe $demo /inheritance:r /grant:r "${identity}:(OI)(CI)F" "SYSTEM:(OI)(CI)F"
if ($LASTEXITCODE -ne 0) { throw 'ACL setup failed' }
New-Item -ItemType Directory -Path "$demo\certs", "$demo\data\reports" -Force | Out-Null

$cert = New-SelfSignedCertificate -Type SSLServerAuthentication `
    -DnsName 'localhost' -CertStoreLocation 'Cert:\CurrentUser\My' `
    -KeyAlgorithm RSA -KeyLength 2048 -HashAlgorithm SHA256 `
    -Provider 'Microsoft Software Key Storage Provider' -KeyExportPolicy Exportable `
    -NotAfter (Get-Date).AddDays(7)
$rsa = [System.Security.Cryptography.X509Certificates.RSACertificateExtensions]::GetRSAPrivateKey($cert)
try {
    [System.IO.File]::WriteAllText("$demo\certs\server.crt", $cert.ExportCertificatePem())
    [System.IO.File]::WriteAllText("$demo\certs\server.key", $rsa.ExportPkcs8PrivateKeyPem())
} finally {
    $rsa.Dispose()
}

# Trust only this test certificate for the current Windows user.
Export-Certificate -Cert $cert -FilePath "$demo\certs\localhost.cer" | Out-Null
Import-Certificate -FilePath "$demo\certs\localhost.cer" `
    -CertStoreLocation 'Cert:\CurrentUser\Root' | Out-Null

@{
    listenAddress = '127.0.0.1:8443'
    tls = @{ certFile = 'certs/server.crt'; keyFile = 'certs/server.key' }
    database = @{ engine = 'sqlite'; dsn = 'data/registry.db' }
    reportRoot = 'data/reports'
} | ConvertTo-Json -Depth 3 | Set-Content "$demo\config.json" -Encoding utf8NoBOM

.\fleetcfgd.exe -config "$demo\config.json"
```

Approve the Windows trust prompt only for the certificate just generated.
In a second terminal **as the same user**, use normal trusted HTTPS:

```powershell
Invoke-RestMethod https://localhost:8443/health/ready
```

No `-SkipCertificateCheck` or validation callback is needed. This tests health
only; bootstrap with this same `-config` in a private terminal when API access
is needed, and keep the printed API key protected. Ctrl+C in the server terminal
drains requests. Replacing the files requires restarting the server.
After stopping it, remove only this test certificate's trust/store entries in
the original terminal:

```powershell
Remove-Item "Cert:\CurrentUser\Root\$($cert.Thumbprint)"
Remove-Item "Cert:\CurrentUser\My\$($cert.Thumbprint)"
```

Keep the test directory out of source control and remove its private-key file
when finished. Production service accounts need their own ACL grants; the
interactive user's test ACL and certificate trust do not provision a service.

### External TLS termination and probes

Reverse-proxy TLS remains a production option for centralized certificate
issuance/renewal, load balancing, request limits and edge policy. Native HTTPS
does not replace those operational capabilities; the existing Nginx/Docker demo
continues using external termination unchanged.

A reverse proxy or load balancer may terminate HTTPS while `fleetcfgd` listens on
ordinary HTTP; no special server configuration is needed. For that deployment,
terminate TLS 1.2+ with a trusted certificate, preserve
Authorization/ETag/If-None-Match/Cache-Control/Vary, disable shared caching,
and firewall the unencrypted API listener to the edge/probes only. Do not
trust machine IDs supplied in forwarded headers. Bound body sizes/timeouts
at the edge consistently with `maxReportBytes`/`maxRequestBytes`; return
errors rather than truncating. Protect or disable request-body spooling,
debug capture and edge access logs that could reveal URLs or credentials.
Do not automatically retry non-idempotent requests; report clients retain
their upload ID when retrying an ambiguous acknowledgement.

Probe `/health/live` for process liveness and `/health/ready` for traffic
admission. For native TLS, probes use HTTPS with certificate trust and SAN
verification just like other clients; configure the probe's hostname/trust
accordingly. Both endpoints return `200` after initialization, including during
database, report storage or eventing outages. Startup validation remains unchanged and
finishes before the listener opens. Graceful shutdown stops connection admission
and drains requests through `net/http`. Observe dependency availability through
real request failures, latency, report freshness and existing telemetry; do not
remove healthy replicas or restart them because a shared dependency is down.
Drain a replica before SIGTERM.
Unauthenticated health routes belong on trusted probe networks. The demo's
Nginx has passive upstream failure handling, not an active readiness-aware
production control plane; configure your actual load balancer to remove
unready backends. The demo-only `X-Demo-Upstream` header must not be exposed
in a production proxy configuration.

## API-key rotation and lost-key recovery

Existing machine/admin APIs require `Authorization: ApiKey <key>` over TLS;
self-registration alone requires a Bearer registration token. See
[machine self-registration](../README.md#machine-self-registration).
Use a client that
loads credentials from a protected file/secret store, not literal shell args.
Issuance returns secret material only once. Never record HTTP bodies of key
issuance or bootstrap output in ordinary logs.

For machine rotation, issue `POST /v1/machines/{id}/api-keys`, install the new
key on that machine, verify its agent GET and report access, then revoke the old
key with `DELETE /v1/machines/{id}/api-keys/{keyId}`. For an existing admin,
use the corresponding `/v1/admins/{adminId}/api-keys` routes; verify the new
key's admin GET before revocation. Overlap is supported. Confirm the old key
now returns `401` through every replica; already admitted requests can finish.
Neither rotation nor report uploads changes desired ETags.

If all admin keys are revoked, stop API writers and rerun local bootstrap
with protected output. It reuses the oldest identity. If a still-unrevoked
key is lost, bootstrap deliberately refuses; use another working admin key
to rotate if available. Only an authorized database operator recovering from
**loss of every usable admin secret**, with all replicas stopped and a paired
backup, should revoke the inaccessible keys directly. For example, in a
transaction in a protected SQL client:

```sql
UPDATE api_keys
SET revoked_at = 'YYYY-MM-DDTHH:MM:SSZ'
WHERE owner_type = 'admin' AND revoked_at IS NULL;
```

Replace the placeholder with the current UTC RFC3339 timestamp. This explicitly
revokes **all** remaining administrator credentials, not machine credentials.
Commit, rerun bootstrap as the service user, capture the new secret safely,
restart, and verify new-key success/old-key `401`. Do not edit digests, expose
SQL key contents, reset the database or invent an authentication bypass.

## Paired backup and restore

Back up the **database and report tree as one cold pair**. SQL alone is not a
report backup; copying a live tree alongside an online dump can miss a report
published between snapshots. This runbook chooses downtime rather than claiming
online consistency. PostgreSQL/NFS HA backups or coordinated snapshot systems
are an external operator responsibility.

1. Remove traffic and stop **every API replica**; verify no writers/bootstrap/
   maintenance jobs can run. A stopped single replica is insufficient.
2. In a private backup directory (mode `0700`, `umask 077`), save the binary
   version, config, trusted certificates/password files and storage metadata.
   Encrypt/restrict the backup because DB digests and full reports are sensitive.
3. SQLite: with writers stopped, use `sqlite3 /var/lib/fleetcfgd/registry.db
   ".backup '/protected/backup/registry.db'"`. This incorporates any residual
   WAL into a self-contained database; do not copy only the DB from a live
   WAL installation. Check `PRAGMA integrity_check;` on the backup returns `ok`.
   PostgreSQL: use a protected password file and `pg_dump --format=custom
   --file=/protected/backup/registry.dump --dbname='host=... dbname=registry
   user=registry sslmode=verify-full'`. Check its exit status; do not log dump
   contents. This requires an operator-installed SQLite/PostgreSQL client.
4. While APIs remain stopped, archive/snapshot the full report root with
   ownership/permissions preserved (`tar -C /var/lib/fleetcfgd/reports -cpf
   /protected/backup/reports.tar .`). Record protected checksums and pairing
   identifiers. Verify the archive is readable and each SQL `report_path`
   has its referenced regular file in the archive. Paths are relative UUID
   filenames; never resolve arbitrary path strings from an untrusted backup.
5. Restart the original deployment only after both copies have succeeded.

Practice restore in an **isolated** database and fresh private report root,
with client traffic blocked. Verify backup checksums and provenance before
extracting archives (never extract an untrusted archive as root). SQLite:
restore the self-contained backup to the configured local filename with no
old WAL/SHM from another snapshot. PostgreSQL: create an empty isolated target,
then `pg_restore --exit-on-error --single-transaction --no-owner
--dbname='host=... dbname=registry_restore user=registry sslmode=verify-full'
/protected/backup/registry.dump`. Ensure target ownership/rights match.
Restore the matching report archive, UID/GID and mount before starting the
matching binary; do not combine newer SQL with older files.

Before admitting traffic check readiness on each replica, authenticate with a
known saved key, compare desired content/revisions/ETag with pre-backup records,
retrieve a latest status and its original full report, retry its retained upload
ID (same status/received timestamp, no rewrite), and confirm a revoked key is
still rejected. Verify every SQL-referenced report, not just one fixture.
Keep any extra/unreferenced files until offline cleanup; a restore is not a
reason to delete by age. Never restore production credentials into a publicly
reachable test deployment. Lost changes since the snapshot and report storage
failure are not repaired by API replicas; define and measure your own RPO/RTO.

## Structured observability

`fleetcfgd` uses the OpenTelemetry Go SDK with
[`otelhttp`](https://pkg.go.dev/go.opentelemetry.io/contrib/instrumentation/net/http/otelhttp),
[`XSAM/otelsql`](https://pkg.go.dev/github.com/XSAM/otelsql), the official
[Go runtime instrumentation](https://pkg.go.dev/go.opentelemetry.io/contrib/instrumentation/runtime),
and [`autoexport`](https://pkg.go.dev/go.opentelemetry.io/contrib/exporters/autoexport).
`cmd/fleetcfgd` initializes providers once before constructing dependencies.
HTTP owns standard request instrumentation, SQL owns driver instrumentation,
services measure report workflows, and reportstore measures confined file I/O.
There is no metrics endpoint, Collector, cloud SDK, or new configuration file
section in the server. SQLite and PostgreSQL use the same instrumentation.

### Enabling export

With no exporter selection or OTLP endpoint, startup needs no telemetry backend
and does not contact localhost:4317/4318. Resource attributes or sampling settings
alone do not enable exporting. Bootstrap, `-version`, and `fleetcfg` do not initialize
exporters, even if the server's telemetry environment is present.

For a Collector reachable as `otel-collector` on your container network:

```sh
export OTEL_SERVICE_NAME=fleetcfgd
export OTEL_TRACES_EXPORTER=otlp
export OTEL_METRICS_EXPORTER=otlp
export OTEL_LOGS_EXPORTER=otlp
export OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
export OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-collector:4318
export OTEL_TRACES_SAMPLER=parentbased_traceidratio
export OTEL_TRACES_SAMPLER_ARG=0.01
./fleetcfgd -config /etc/fleetcfgd/settings.json
```

The Collector must enable OTLP HTTP reception and traces, metrics, and logs pipelines. For
local development replace the endpoint with `http://localhost:4318`; for gRPC
use `OTEL_EXPORTER_OTLP_PROTOCOL=grpc` and `http://localhost:4317`. Use `https://`
for TLS. Container endpoints refer to the container's network, not your host's
loopback address. These same OTLP variables can point to an Azure Container Apps
managed OpenTelemetry agent or any compatible destination; use the endpoint and
protocol supplied by that environment. No Application Insights instrumentation
or direct Azure Monitor SDK is required.

For [Grafana Cloud](https://grafana.com/docs/grafana-cloud/send-data/otlp/send-data-otlp/),
use the gateway URL from the OpenTelemetry tile for your stack. Configure these
variables in the deployment environment and inject the authorization header
through your deployment's secret mechanism.

```dotenv
OTEL_SERVICE_NAME=fleetcfgd
OTEL_TRACES_EXPORTER=otlp
OTEL_METRICS_EXPORTER=otlp
OTEL_LOGS_EXPORTER=otlp
OTEL_EXPORTER_OTLP_PROTOCOL=http/protobuf
OTEL_EXPORTER_OTLP_ENDPOINT=https://otlp-gateway-<region>.grafana.net/otlp
OTEL_EXPORTER_OTLP_HEADERS=Authorization=Basic%20<base64-instance-id-and-token>
```

Windows PowerShell uses the same variables, for example:

```powershell
$env:OTEL_SERVICE_NAME = 'fleetcfgd'
$env:OTEL_TRACES_EXPORTER = 'otlp'
$env:OTEL_METRICS_EXPORTER = 'otlp'
$env:OTEL_LOGS_EXPORTER = 'otlp'
$env:OTEL_EXPORTER_OTLP_PROTOCOL = 'http/protobuf'
$env:OTEL_EXPORTER_OTLP_ENDPOINT = 'http://localhost:4318'
$env:OTEL_TRACES_SAMPLER = 'parentbased_traceidratio'
$env:OTEL_TRACES_SAMPLER_ARG = '0.01'
.\fleetcfgd.exe -config C:\ProgramData\fleetcfgd\settings.json
```

Set variables in the service/container environment for deployed services; a
shell's variables are not automatically inherited by an already running service.

Supported settings:

| Variable | Behavior |
| --- | --- |
| `OTEL_SERVICE_NAME` | Default `fleetcfgd`; overrides `service.name` in resource attributes. |
| `OTEL_RESOURCE_ATTRIBUTES` | Comma-separated `key=value` pairs, e.g. `deployment.environment.name=production,service.instance.id=replica-1`; percent-encode reserved characters. Include a stable replica identity when aggregating multiple servers. Never put credentials or report data here. |
| `service.version` | Defaults to the existing server build version (`dev` for development); may be overridden in resource attributes. |
| `OTEL_TRACES_EXPORTER`, `OTEL_METRICS_EXPORTER`, `OTEL_LOGS_EXPORTER` | `otlp`, `none`, or `console` (local debugging to stdout). Unset signals are enabled by a common or corresponding signal-specific endpoint; otherwise disabled. Explicit `otlp` without an endpoint deliberately uses that exporter's localhost default. `none` overrides endpoints. Multiple comma-separated exporters and `prometheus` are rejected. |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | Base HTTP(S) URL; HTTP exporters append `/v1/traces`, `/v1/metrics`, or `/v1/logs`. Credentials, query strings, and fragments in endpoints are rejected. |
| `OTEL_EXPORTER_OTLP_PROTOCOL` | `http/protobuf` (autoexport default) or `grpc`. |
| `OTEL_EXPORTER_OTLP_HEADERS` | Comma-separated header pairs, e.g. `authorization=Bearer%20TOKEN`; supply secrets through your deployment's secret mechanism. Never put secrets in command arguments. |
| `OTEL_EXPORTER_OTLP_TRACES_*`, `OTEL_EXPORTER_OTLP_METRICS_*`, `OTEL_EXPORTER_OTLP_LOGS_*` | The official exporters support signal-specific `ENDPOINT`, `PROTOCOL`, and `HEADERS`, taking precedence over common values. HTTP signal-specific endpoints are complete URLs including the signal path (for example, `https://logs.example.com/v1/logs`). Official exporter TLS/certificate and timeout variables are also passed through. |
| `OTEL_TRACES_SAMPLER` | SDK samplers: `always_on`, `always_off`, `traceidratio`, `parentbased_always_on` (SDK default), `parentbased_always_off`, `parentbased_traceidratio`. |
| `OTEL_TRACES_SAMPLER_ARG` | Finite ratio from 0 to 1 for ratio samplers; omitted ratio defaults to 1. Parent-based samplers preserve incoming decisions and apply the ratio to new root traces. |
| `OTEL_BSP_MAX_QUEUE_SIZE`, `OTEL_BSP_MAX_EXPORT_BATCH_SIZE`, `OTEL_BSP_SCHEDULE_DELAY`, `OTEL_BSP_EXPORT_TIMEOUT` | Standard SDK batching controls. Defaults: 2048 queued spans, 512 per batch, 5000 ms delay, 30000 ms export timeout. Queue overflow drops spans rather than blocking requests. |
| `OTEL_METRIC_EXPORT_INTERVAL`, `OTEL_METRIC_EXPORT_TIMEOUT` | Standard periodic reader settings in milliseconds; defaults 60000 and 30000. No synchronous request-path export. |
| `OTEL_SDK_DISABLED=true` | Disable SDK initialization, overriding exporter settings. Alternatively set all three exporters to `none`. |

Set a signal-specific endpoint to opt in to that signal independently. For
example, with the common endpoint unset, `OTEL_EXPORTER_OTLP_LOGS_ENDPOINT`
enables logs by itself. With a common endpoint, set unwanted signals'
exporters to `none`.

The SDK reads resources, sampling, and batching variables. Autoexport selects
exporters and protocols. The official exporters read endpoints, headers, TLS,
and transport timeouts. The initialization package adds opt-in behavior and
validation for configuration that would otherwise silently fall back. Invalid
exporter/protocol/endpoint/header/resource/sampler settings fail startup with
variable names and safe corrective guidance. Transient export failures only
produce a redacted warning through the local logger. After HTTP and event
draining and dependency closure, SDK shutdown has five seconds to collect final
metrics and flush queued traces and logs concurrently. The log SDK batches
asynchronously and drops records when its in-memory queue fills. Forced
termination, outages, and shutdown deadlines can also lose buffered telemetry.
Metrics have a 2000-series limit per instrument. The bounded application
dimensions fit below it.

### Standard signals

`otelhttp.NewHandler` instruments the existing ServeMux and logging boundary.
It emits `http.server.request.duration` (histogram, seconds),
`http.server.request.body.size`, and `http.server.response.body.size` (histograms,
bytes). Throughput and HTTP error rates come from duration histogram counts
partitioned by `http.request.method`, `http.response.status_code`, `http.route`,
and safe `error.type` for 5xx through otelhttp's supported labeler. Route attributes are templates
such as `/v1/machines/{id}`; span names include the method, e.g.
`POST /v1/agent/reports`. Tests verify Go ServeMux `Request.Pattern` handling,
including HEAD, unmatched routes, and authorization failures. Raw paths are
suppressed at span creation, and completed span paths are replaced by templates.
Search sampled spans by `fleetcfg.machine.id` to follow operations for one machine.
Relevant spans also carry `fleetcfg.machine.name`, `fleetcfg.configuration.name`, or
`fleetcfg.report.id` as those values become available. Report storage read and
write spans include the relative file key as `fleetcfg.report.path`.
No identifiers or raw URLs become metric dimensions.

The selected otelhttp release does **not** expose
`http.server.active_requests`; no replacement counter is added. Use ingress
connection/concurrency metrics externally where needed. Health traffic retains
both HTTP metrics and traces, so filter `/health/live` and `/health/ready` in
analysis. Health endpoints still perform no dependency I/O. Use sampling to
bound trace volume, including probes; no filter discards their useful metrics.

`otelsql` emits `db.client.operation.duration` (histogram, seconds), with
`db.system.name=sqlite|postgresql` and `error.type` on failures. Database
attributes and metrics are otherwise supplied by otelsql; Fleet Config does not
assign driver method names to `db.operation.name` or parse SQL to infer commands.
Query text, SQL parameters, SQL comments, and DSNs are not exported. Raw driver exception
events are disabled because error messages can disclose SQL values; failed SQL
spans have safe `error.type` attributes, and failed application boundary spans
have error status and sanitized error events. Per-row spans/events are disabled.
SQL spans are children of the HTTP/service phase that initiated the operation.

Connection-pool observations are provided by otelsql, without a polling worker:

| Metric | Interpretation |
| --- | --- |
| `db.sql.connection.max_open` | Gauge: configured maximum connections (normally PostgreSQL 10, SQLite 1). |
| `db.sql.connection.open` | Gauge split by `status=inuse|idle`; sum for total open connections. |
| `db.sql.connection.wait` | Cumulative count of waits for a connection. |
| `db.sql.connection.wait_duration` | Cumulative **milliseconds** spent waiting across callers, not seconds. |
| `db.sql.connection.closed_max_idle` | Cumulative closures due to the idle connection count limit. |
| `db.sql.connection.closed_max_idle_time` | Cumulative closures due to an idle time limit, if configured. |
| `db.sql.connection.closed_max_lifetime` | Cumulative closures due to maximum connection lifetime. |

Use deltas/rates per replica for cumulative counters; do not sum cumulative
samples over time. Divide the delta wait duration by delta wait count to estimate
mean pool-wait time. Rising waits while in-use approaches max-open indicate pool
contention. Compare SQL spans/durations with PostgreSQL lock/query monitoring to
distinguish slow statements from connection acquisition. Pool observers are
unregistered by `database.Store.Close`; pool limits, PostgreSQL's 30-minute
connection lifetime, migrations, and SQLite WAL are unchanged.

The official runtime instrumentation provides `go.memory.used`,
`go.memory.limit` (when configured), `go.memory.allocated`,
`go.memory.allocations`, `go.memory.gc.goal`, `go.goroutine.count`,
`go.processor.limit`, and `go.config.gogc`. Its histogram producer supplies
`go.schedule.duration` through the same periodic reader. Runtime reads are
cached for at least 15 seconds. The current stable library exposes GC goal and
configuration; legacy GC pause/count instruments require its deprecated runtime
mode, which is not enabled by Fleet Config because it also duplicates memory and
goroutine signals. There is no custom runtime, CPU, or host polling.

### Report and cleanup metrics

These instruments use bounded dimensions. Duration buckets span 1 ms through 60 s (storage also
includes 100 and 500 microseconds); size buckets span 1 KiB through 1 GiB,
including the default 16 MiB maximum, with an overflow bucket above that.

| Name | Type / unit | Attributes and recording boundary |
| --- | --- | --- |
| `fleetcfg.report.ingest.duration` | Float64Histogram / `s` | Exactly once on return from `Service.PublishReport`, including parse/validation, hashing, all retries, file I/O, SQL publication, and notification admission. Background file deletion is excluded. `fleetcfg.report.ingest.outcome=created\|duplicate\|failed`. Both database `MutationCreated` and `MutationUpdated` are `created` (a new accepted report); `MutationUnchanged` is `duplicate`; any returned error is `failed`. A valid DSC execution failure can still be a successfully created ingestion. |
| `fleetcfg.report.size` | Int64Histogram / `By` | Once after successful parsing, using `len(upload.Result)`: exact original result envelope bytes, excluding upload wrapper and HTTP overhead. Includes duplicates/conflicts and subsequent storage/database failures. No attributes. |
| `fleetcfg.report.publish.duration` | Float64Histogram / `s` | Once per parsed attempt entering database publication: the sum of metadata transactions, legacy digest rechecks, and any enqueue of an unused candidate. It includes connection and lock waits. Hashing, report filesystem I/O and background cleanup are excluded. No attributes. |
| `fleetcfg.report.storage.operation.duration` | Float64Histogram / `s` | Once per attempted filesystem operation. `fleetcfg.storage.operation=open\|write\|sync\|close\|stat\|read\|delete`; failures add bounded `error.type=canceled\|timeout\|not_found\|permission_denied\|already_exists\|short_write\|other`. Write measures OpenFile, Write (including short-write detection), Sync, and Close individually. Read measures open, the existing `file.Stat()` call as `stat`, bounded reading as `read`, and close. Stat timing/classification reflects the syscall itself; subsequent regular-file/size validation remains in the parent span, and a rejected read records no `read` operation. Delete measures the actual remove syscall, including cleanup. No measurements for calls skipped after earlier failures/cancellation/path rejection. Startup/health probes are excluded. |
| `fleetcfg.report.publish.retries` | Int64Counter | Publication rechecks after legacy file verification. No attributes. |
| `fleetcfg.report.cleanup.attempts` | Int64Counter | File deletion attempts with `fleetcfg.report.cleanup.outcome=success\|failure`. Missing files count as successes. |
| `fleetcfg.report.cleanup.duration` | Float64Histogram / `s` | Wall time to claim and process a nonempty batch, including filesystem I/O and acknowledgement. No attributes. |
| `fleetcfg.report.cleanup.pending` | Int64Gauge | Outstanding records, including claimed or deferred work. Each replica reports the shared database value. Use the maximum across replicas for one database. |
| `fleetcfg.report.cleanup.oldest.age` | Float64Gauge / `s` | Age of the oldest outstanding record, or zero when the outbox is empty. Use the maximum across replicas for one database. |

Storage measurements include time blocked inside the actual system calls.
A missing-file delete counts as successful. Genuine removal failures carry a
bounded error classification.
The existing Remove API has no context parameter; its metric records without a trace exemplar.
No additional filesystem calls are made for telemetry.

Publication traces contain `Service.PublishReport`, `Report storage write` or
`Report storage read`, `Publish metadata` and, on unused candidates,
`Enqueue unused report file`. Cleanup has a separate
`Process report file cleanup` span. Individual SQL spans nest under the phase
that issued them. Filesystem calls have metrics within the
storage span, not four more spans per report. Retried publication adds a
`Report publication retry` event. Filesystem/service errors are sanitized before
trace error events/status are recorded. HTTP rejections before the service
(body bounds, malformed transport, authentication) contribute only standard
HTTP measurements, not duplicate ingestion measurements.

### Diagnosing upload latency

1. Compare HTTP upload p50/p95/p99 and status counts with ingestion duration,
   outcome counts, and report size. A gap before service instrumentation can
   indicate body transfer, request decoding, authentication, or HTTP overhead.
2. Split storage duration by operation. High `sync` latency identifies time
   blocked in Sync; high `open`, `write`, `close`, `stat`, `read`, or `delete` isolates
   the corresponding remote-share operation. Check failures separately from
   successful calls. Compare with externally collected Azure Files latency,
   throughput/IOPS, throttling, and client mount diagnostics. Keep Sync enabled.
3. Compare the cumulative publication histogram with storage and ingestion.
   Inspect sampled traces for retry events, publication spans, transactions,
   and SQL calls. Publication includes pool/lock waits but no filesystem time.
   Check the pool statistics above and PostgreSQL monitoring for contention.
4. Use allocation rate, GC goal/memory usage, goroutine count, and scheduling
   latency to check application pressure alongside container resource metrics.
   Aggregate metric counts/rates per replica to distinguish load imbalance.

Metrics aggregate every completed attempt regardless of trace sampling. A 1%
trace sample is not a 1% sample of histogram observations. Histogram counts
provide throughput and outcome/error rates; no separate ingested counter exists.
Histogram percentiles are bucket estimates; choose compatible aggregation and
units in your backend. Trace sampling gives individual causal examples, and can
miss rare stalls; it does not change metric aggregation. Parent-based sampling
honors upstream decisions, so use a trusted ingress sampling policy for
high-volume fleets.

JSON `log/slog` logs remain on stderr or in Windows Event Log for the Windows
service. Enabling OTLP adds a second destination. If a separate agent also
forwards stderr to the same backend, both paths can ingest the same record.

`http request` retains bounded method, route, first final status, and duration,
and adds `trace_id`/`span_id` whenever a
valid span context exists (even when unsampled). Log durations are numeric
nanoseconds, unlike histogram seconds. The OTLP bridge uses the span
context passed by context-aware `slog` calls and sets the native trace and span
IDs. To navigate from a log to its trace, the corresponding trace also needs
to be sampled and available in the backend. Records emitted without a valid
span context have no trace or span ID. SQL transaction and report cleanup logs
carry the context of the operation that emitted them. Database transaction events expose bounded operation/engine,
outcome, duration, and pool waits; begin/commit/rollback failures stay errors.
An ambiguous commit still requires the stable upload-ID retry behavior.

Restrict telemetry/log access and retention. Do not add API keys, registration
tokens, SQL text/parameters, report bodies, full paths, machine/report/upload
UUIDs, configuration names, or arbitrary error messages as metric dimensions.
Exporter diagnostic warnings are redacted; there is no per-report export call.
Azure Monitor/container resource metrics, Azure Files service metrics, PostgreSQL
server metrics, and NFS kernel metrics are collected externally, not by DSC
Fleet Config. Observability does not constitute an Azure Files/NFS capacity test.

Alert on sustained non-health 5xx, commit/begin errors, increased ingestion or
filesystem duration/failure counts, pool waits, and replica availability. Use
the oldest cleanup age and pending count together to identify a sustained
backlog. Health endpoints do not certify dependency availability.

For a focused PostgreSQL comparison, run the same workload and pool settings
before and after the change. The replacement path uses two application SQL
statements plus transaction control. Use the benchmark with a disposable
database and local report storage to compare service throughput and pool wait.

```sh
go test ./internal/service -run '^$' -bench 'BenchmarkReportReplacement/postgres' -cpu 16 -count 3
```

Set `FLEETCFG_TEST_POSTGRES_DSN` for this benchmark. For production tail
latency, repeat the mixed 50,000-machine HTTP workload with identical request
mix, report sizes, pool limits, tracing and NFS settings. Compare upload
P95/P99, DB publication time, pool wait, and cleanup backlog under sustained load.

## Repeatable two-replica verification

On an approved disposable **Linux Docker host** with Docker Compose v2,
Python 3 and OpenSSL, first assemble a local image from an existing binary
as above (or explicitly pull the reviewed published image to test).
From the repository root:

```sh
python3 scripts/verify-deployment.py --image fleetcfgd:local
```

This creates a randomly named, isolated Compose project using the supplied
local image; it never builds Go, rebuilds the image, or pulls a replacement
API image. It starts PostgreSQL 16, two active APIs, one shared Docker volume, and
a TLS Nginx load balancer published only to loopback. It generates a one-day
self-signed certificate and verifies that specific certificate (no insecure TLS
bypass). All HTTP/process operations have deadlines; CI bounds the complete job.
It checks two distinct upstreams, authorization, ETag/304, unchanged
report/status on cross-replica retry, one-replica loss, stopped PostgreSQL,
dependency-independent readiness/liveness, unwritable report storage, restart, cold paired
dump/archive restore after desired-state mutation, machine-key overlap/
revocation, and observability canaries. Fixtures never execute DSC.

On exit it removes **only its own** containers/networks/volumes. It does not
install services or change existing databases/mounts. Credentials/dumps stay in
process memory, are not printed, and ephemeral TLS files are removed. A forced
host/process kill can prevent cleanup: identify its exact `dscdemo...` project
with `docker compose ls` and remove only that project, never prune the host.

**The default run is NOT an NFS demonstration.** For real NFS validation,
an operator must first provision/mount a disposable NFS export outside this
project, allow the invoking non-root UID/GID to create private files there,
and make the same mount visible to the Linux Docker daemon. Then run:

```sh
python3 scripts/verify-deployment.py --image fleetcfgd:local \
  --nfs-root /approved/disposable/nfs-directory
```

The harness requires `findmnt` to report `nfs`/`nfs4`, creates one private child
directory (never uses the root for report files), runs both API containers as
that non-root owner, and bind-mounts the child as their shared report root.
Permission faults and cleanup affect only that child. A non-NFS filesystem
fails explicitly; the harness never mounts/unmounts exports or substitutes a
local-volume success for NFS. This is one-host real-NFS client validation,
**not** multi-host/zone failover, NFS-server outage/power-loss certification,
or a capacity/HA guarantee. Separately validate cross-host UID mapping,
mount startup gates and your actual DB/NFS/edge failure domains.

CI runs the local-volume recovery demo and normal/race SQLite/PostgreSQL
suites plus bounded fuzz smoke runs and Linux amd64/arm64 builds. Container
checks reuse that run's package archives for native AMD64/ARM64 build and
readiness smoke tests. Hosted CI
has no operator-provided NFS export. Therefore real-NFS execution remains an
**external acceptance gate** until an operator records the exact commit,
mount/client/server configuration and successful NFS-mode result. This
milestone must not be marked fully demonstrated merely because CI is green.
