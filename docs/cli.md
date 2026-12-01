# Fleet Config administration with fleetcfg

`fleetcfg` is a standalone, cross-platform HTTP administration client for DSC
Fleet Config. It does not need a local Fleet Config, DSC executable, database, or report
directory. `fleetcfgd` serves the Fleet Config; the separate machine synchronization
agent (`fleetsyncd`, called `fleetsyncd` in the server architecture) registers
machines and synchronizes files/results; `dscd` performs local reconciliation.
The administration CLI does not execute configurations or manage agent-local
settings.

## Installation

Release archives include `fleetcfg` alongside `fleetcfgd`. Put the executable on
`PATH`. Linux DEB/RPM packages install it on `PATH`, and the Windows installer
includes `fleetcfg.exe`. The CLI is never installed as a service. Alternatively:

```sh
go build -o fleetcfg ./cmd/fleetcfg
fleetcfg version
```

`version` and `--version` print the build version and source commit without
connecting to a server.

## Connection setup

```sh
fleetcfg config set-context homelab --server http://apphost01:8080
fleetcfg config use-context homelab
fleetcfg ping
```

Readiness does not validate administrator authentication. HTTP is supported but
warns because credentials are transmitted unencrypted. Prefer HTTPS; system
certificate trust is used by default. `--tls-ca-file ca.pem` adds a trusted CA.
`--insecure-skip-tls-verify` explicitly disables certificate validation and warns.
`--timeout 30s` bounds each HTTP request; interrupting the CLI cancels requests.

## Authentication

Bootstrap the first administrator locally with `fleetcfgd bootstrap`, not with
`fleetcfg`. Feed its administrator API key into stdin without putting it in process
arguments or shell history:

```sh
fleetcfg auth login --api-key-stdin
```

Supply the key on stdin and end input (or pipe it from a protected secret store).
Saved credentials are separate from contexts. New credential files use mode
`0600` on POSIX and a current-user-only protected ACL on Windows. Existing key
files must be private; symbolic links and files accessible to other users are
rejected. Configuration output never includes saved plaintext credentials.

For automation, use `FLEETCFG_API_KEY`, `FLEETCFG_API_KEY_FILE`, or
`--api-key-file /protected/admin.key`. There is deliberately no raw `--api-key`
argument. `fleetcfg auth logout` removes the selected saved credential; it does not
revoke the server-side key or clear environment credentials.

Connection precedence is explicit flags, environment, selected context, then
built-in defaults. There is no default server. Flags include `--server`,
`--context`, `--config`, and `--api-key-file`; environment equivalents are
`FLEETCFG_SERVER`, `FLEETCFG_CONTEXT`, `FLEETCFG_CONFIG`, and `FLEETCFG_API_KEY_FILE`.
An explicit key-file flag takes precedence over `FLEETCFG_API_KEY`; at environment
priority the inline key takes precedence over the environment key-file setting.

## Interactive browser

Launch the TUI in an interactive terminal after configuring a server
and administrator credentials:

```sh
fleetcfg tui
fleetcfg tui --context homelab --timeout 30s
```

The browser uses the same connection resolution as other commands: selected
context or `--context`, `--server`, saved administrator login, environment
credentials, `--api-key-file`, TLS CA/certificate verification options, and
per-request timeout. See connection setup and authentication above. Redirected
input/output is unsupported; use `get` or `describe` for scripts. The header shows
both the selected context and the effective server URL, including overrides from
`--server` or `FLEETCFG_SERVER` and any reverse-proxy path prefix.

Navigate **Machines → Machine → Configuration → Latest report**. Enter opens
the selected machine or assigned configuration; `r` opens the retained report
from configuration detail. Escape goes back while preserving the previous
screen's selection and scroll position.

| Key | Action |
| --- | --- |
| Up / Down | Select a table row or scroll content |
| Enter | Open the selected machine/configuration; accept a filter |
| Escape | Return to the previous screen or dismiss a dialog/filter |
| `/` | Filter the current machine/configuration table by a case-insensitive name substring |
| `r` | Refresh a list; open the latest report on configuration detail |
| Ctrl+R | Refresh the current screen |
| `d` | Confirm deletion of the selected machine or configuration (also available on configuration detail; unavailable on reports) |
| `?` | Show help for the current screen |
| `q` | Quit from the machine list |
| Ctrl+C | Quit from any screen |

Machine listing follows all API pages before presenting the complete searchable
collection. Refresh is explicit; there is no automatic polling. Machine detail
uses aggregate status and excludes removed configurations. Stale and unreported
revision states take precedence over old execution outcomes. Successful execution
(including `test`) does not establish DSC compliance or machine online health.
Report timestamps labeled “received” are Fleet Config receipt times, not execution
times. A stale retained report can still be opened by its report ID. Report
refresh checks the latest retained receipt again; concurrent deletion or
replacement can require another refresh.

Configuration detail shows the complete desired template and parameters as YAML;
the report screen shows the full original execution result as formatted JSON.
The existing client's 32 MiB response limit and document formatting limits produce
explicit errors instead of silently truncating content. These screens can expose
secrets in templates, parameters, and results; they display content only in the
terminal without creating viewing files or logging payloads. Control characters
are shown visibly and returned markup is treated as text.

Deletion uses a confirmation dialog with **Cancel** selected by default; Escape
cancels without making a request. Machine deletion permanently removes associated
desired configurations, reports, and API keys. Configuration deletion removes the
configuration and its reports. Neither operation undoes changes already applied
on the machine. Deletion is unavailable while loading. Once deletion starts,
Escape navigation and other interactive operations (including refresh, filtering,
opening resources, additional deletion, and `q`) are disabled until the response
is processed. Ctrl+C still exits the application and cancels outstanding work.
Successful deletion refreshes the machines list or the machine's configuration
status; failure preserves the current view and displays an error. Normal keyboard
behavior resumes after the response is processed.

The TUI cannot edit/apply configurations, create machines, manage keys,
execute DSC, browse removed configurations, or interpret resource compliance.
It is part of the existing `fleetcfg` executable and its release packages.

## Machine management

```sh
fleetcfg get machines
fleetcfg get machine apphost01 -o json
fleetcfg create machine testmachine
fleetcfg delete machine testmachine --yes
```

Machine identifiers accept canonical UUIDs or exact case-insensitive names.
Names are resolved through the server's indexed lookup, not a fleet scan;
subsequent requests use immutable UUIDs. Deletion removes associated desired
configurations, reports, and credentials. Destructive commands require terminal
confirmation unless `--yes` is given. Use `--ignore-not-found` for idempotent
deletion. Removing desired state does not undo changes already applied locally.

## Applying configuration documents

```sh
fleetcfg apply configuration docker --machine apphost01 \
  -f docker.yaml --parameters-file docker.parameters.yaml
fleetcfg apply configuration packages --machine apphost01 -f packages.json
fleetcfg apply configuration ssh --machine apphost01 -f ssh.yaml --dry-run=client
fleetcfg get configurations --machine apphost01
fleetcfg get configuration docker --machine apphost01 -o yaml
fleetcfg delete configuration ssh --machine apphost01
```

Plain files are ordinary DSC object documents, not Fleet Config manifests. JSON and
YAML are translated into JSON objects for the existing HTTP API. Parameter files
must also be objects. Omitting parameters removes the sidecar; an explicit `{}`
is a distinct empty sidecar. Numeric precision and opaque nested DSC properties
are preserved. Duplicate keys, unsupported YAML structures, invalid shapes, and
non-string mapping keys are rejected. Source files are never rewritten.

Apply prints `created`, `configured`, or `unchanged` using returned content
revisions rather than assuming HTTP 200 means a change. The server owns
canonicalization and no-op detection. Client dry-run only parses and validates
local structure: it makes no server mutation or DSC semantic validation.

## Declarative manifests

```yaml
apiVersion: fleetcfg/v1
kind: Configuration
metadata:
  name: docker
spec:
  machine: apphost01
  template:
    $schema: https://aka.ms/dsc/schemas/v3/bundled/config/document.json
    resources: []
  parameters:
    ContainerRuntime: docker
```

```sh
fleetcfg apply -f fleet-config.yaml
fleetcfg apply -f docker-fleet-config.yaml -f ssh-fleet-config.yaml
fleetcfg apply -f -
fleetcfg apply -f fleet-config.yaml --dry-run=client
```

Multi-document YAML (`---`) is supported. Fleet Config wrapper fields are strict;
embedded templates remain opaque. Duplicate machine/configuration assignments
in one invocation are errors. There is no pruning: names omitted from manifests
are not deleted. Applications are individual API mutations, not a cross-machine
transaction; a failure produces a nonzero exit code.

## Export and reapply

```sh
fleetcfg export configuration docker --machine apphost01 > docker-fleet-config.yaml
fleetcfg export configuration docker --machine apphost01 -o json > docker-fleet-config.json
fleetcfg apply -f docker-fleet-config.yaml
fleetcfg export configuration docker --machine apphost01 \
  --file docker.dsc.yaml --parameters-file docker.parameters.yaml
```

Manifest export includes the machine name and desired documents, without
server-generated revision/timestamp metadata. Raw export writes template and
parameters separately; a parameter destination is required when a sidecar
exists. File extensions select JSON/YAML unless output format is explicit.
Existing files require `--overwrite`. Exported documents and reports can contain
secrets; protect their destination and any redirected output.

## Describe and execution observations

```sh
fleetcfg describe machine apphost01
fleetcfg describe configuration docker --machine apphost01
```

Describe is human-readable only; use `get -o json` or `get -o yaml` for automation.
Machine describe combines identity with one aggregate status request, not one
request per configuration. Configuration describe shows desired revision,
execution summary, report reference, and observations, without templates,
parameters, or full report content.

`current`, `stale`, `unreported`, and `removed` distinguish desired revisions
from retained receipts. A missing current-revision report is normal and is
explained as such. The Fleet Config retains only the latest accepted report per
configuration name; a delayed older-revision report can replace a current one
and make status stale. Receipt order is not execution chronology.

Execution `succeeded` is not proof of compliance: a successful DSC `test` may
report drift. Neither report timestamps nor machine existence establish
reachability, online status, or health.

## Status and reports

```sh
fleetcfg get status --machine apphost01
fleetcfg get status --machine apphost01 --configuration docker -o json
fleetcfg get reports --machine apphost01 --limit 100
fleetcfg get report REPORT_UUID --machine apphost01
fleetcfg get report REPORT_UUID --machine apphost01 --content -o raw
fleetcfg get report --machine apphost01 --configuration docker --latest --content -o yaml
```

Report lists are latest retained receipts, not history. Individual metadata is
separate from sensitive full content. Latest-by-configuration content selects
the current desired revision; stale receipts remain inspectable by their
retained report ID. `-o raw` preserves original report bytes; JSON/YAML
serialization preserves JSON values and additive fields, not whitespace.

## Registration tokens

```sh
fleetcfg create registration-token
fleetcfg create registration-token --ttl 30m
fleetcfg create registration-token --ttl 1h --save-key-to ./registration-token
```

Tokens default to one hour; TTL must be a whole number of seconds from 1 through
86400. Plaintext is returned only once. `--save-key-to` creates a new protected
file before requesting issuance instead of printing the secret in human-readable
output. If writing the issued token fails, the error identifies its expiration;
the token cannot be revoked and remains valid until then. There are no
token-list/revoke commands or machine self-registration in this CLI.

## API-key rotation

```sh
fleetcfg create api-key --machine apphost01 --description "replacement sync credential" \
  --save-key-to ./replacement.key
fleetcfg get api-keys --machine apphost01
# Install and verify the replacement credential before revoking the old one.
fleetcfg delete api-key OLD_KEY_ID --machine apphost01
fleetcfg create api-key --admin ADMIN_UUID --description "administrator rotation"
fleetcfg get api-keys --admin ADMIN_UUID
fleetcfg delete api-key OLD_KEY_ID --admin ADMIN_UUID
```

`--machine` and `--admin` are mutually exclusive. Newly issued keys are shown
once or saved to a protected file. Listings contain metadata only. Revoking the
last administrator key requires recovery through local `fleetcfgd bootstrap`.
`create api-key -o name` requires `--save-key-to` so the one-time secret is not
discarded. The protected destination is reserved before issuance; if a later
write, sync, or close fails, the error identifies the issued key to revoke.

## Output and scripting

```sh
fleetcfg get machines -o wide
fleetcfg get machines --no-headers
fleetcfg get machines -o name
fleetcfg get machines --limit 100 --cursor MACHINE_UUID -o json
fleetcfg get machines --all -o json
fleetcfg get configurations --machine apphost01 -o yaml
```

Supported formats are `table` (default), `wide`, `json`, `yaml`, and `name`;
`raw` is only for report content. Structured output is one parseable document,
retains API field names/types and pagination `nextCursor`, and never mixes in
friendly messages. `--all` explicitly combines all pages and removes the cursor
after reaching the last page. Default page size is 100, maximum 1000. Lists do
not silently enumerate the entire fleet or enrich each entry with extra calls.
Warnings, errors, and redacted `--verbose` diagnostics go to stderr.
`--quiet` suppresses routine human success messages, not requested data.

Exit codes: `0` success; `1` request/server/transport failure; `2` invalid command
or input; `3` not found; `4` conflict; `5` authentication/authorization failure.

Resource aliases include `machine`/`machines`/`mc`,
`configuration`/`configurations`/`cfg`, `status`/`statuses`,
`report`/`reports`, `api-key`/`api-keys`, and
`registration-token`/`registration-tokens`. `config` always means local contexts.

## Context management

```sh
fleetcfg config set-context staging --server https://staging.example.com
fleetcfg config use-context homelab
fleetcfg config current-context
fleetcfg config get-contexts
fleetcfg config view
fleetcfg config delete-context staging
fleetcfg --context staging get machines
```

The default file is `$XDG_CONFIG_HOME/fleetcfg/config.yaml`, falling back to
`~/.config/fleetcfg/config.yaml` on Linux/macOS, and
`%APPDATA%\fleetcfg\config.yaml` on Windows. `--config` overrides `FLEETCFG_CONFIG`.
Contexts contain server URLs and credential references, not server database
settings. Log out before changing a saved context's server to avoid sending
credentials to a different destination. Login refuses server overrides.

## Shell completion and help

```sh
fleetcfg completion bash > fleetcfg.bash
fleetcfg completion zsh > _fleetcfg
fleetcfg completion fish > fleetcfg.fish
fleetcfg completion powershell > fleetcfg.ps1
fleetcfg help
fleetcfg help apply
fleetcfg help configuration
```

Source/install the generated script using your shell's completion conventions.
Completion is local; it does not enumerate remote resources.
