## 1.1.0 (Dec 23 2026) - collector management
### Added
- Collector management (docs/collectors.md), covering what the sumo_mgmt.py collector-management-client script does:
  - listing: `get-collectors -All` (pages through every collector) and `-Filter installed|hosted|dead|alive`; `get-offlineCollectors -AliveBeforeDays`, `-All`, `-limit`, `-offset`; `Find-Collector` (client side filter on name, category, version, id, type, alive, sourceSyncMode or a script block); `Get-CollectorVersionReport` (with `-Summary`).
  - upgrades: `Get-CollectorUpgradeTarget`, `Get-CollectorLatestVersion`, `Get-UpgradableCollector`, `Start-CollectorUpgrade`, `Get-CollectorUpgradeStatus`, and `Invoke-CollectorUpgrade` (batches, polling, timeout, stops after a failed batch, one result object per collector).
  - sources: `New-Source`, `Set-Source` (ETag / If-Match), `Remove-Source`, `get-sources -Download`; bulk `Get-CollectorSource`, `Add-SourceToCollector` and `Update-SourceOnCollector`, which skip collectors whose sources the API can't change.
  - collectors: `New-HostedCollector`, `Set-Collector` (ETag / If-Match), `Remove-Collector`, `Remove-OfflineCollectors`.
  - all changes support `-WhatIf` / `-Confirm`; bulk and delete commands confirm by default (`-Force` to skip) and pause between calls (`-ThrottleMs`).
  - examples/collector-upgrade.ps1 and library/source-hostmetrics.json.
- invoke-sumo retries rate-limited requests (HTTP 429) for any method, and 502/503/504 or network errors for GET/HEAD/PUT/DELETE/OPTIONS, honouring Retry-After (default 3 retries, backoff 1/2/4s capped at 30s). New `-maxRetries` parameter; `-maxRetries 0` disables.
- CI: GitHub Actions workflow (PSScriptAnalyzer, unit tests, build check; manual live test run). PSScriptAnalyzerSettings.psd1 shared with VS Code.

### Changed
- invoke-sumo API errors: one structured error record (ErrorId `SumoApi.<status>`, category, method, URI, API code, message and request id; the response is the TargetObject) instead of up to three plain messages. The response object is still returned, as before.
- _build.ps1 rewritten: the version only changes with `-Bump`/`-Version`, `_`-prefixed functions are private, UTF-8 output, verification and a test import. The module now correctly exports getArrayIndex, get-epochDate, get-DateStringFromEpoch, get-timeslices and epocvalidation (the manifest listed them with a trailing space, so they were never exported).

### Fixed
- get-offlineCollectors returned nothing whenever there were offline collectors.
- copy-proppy: `-from` with `-to` returned a clone of `-from`, ignoring `-to`. It now clones `-to` and copies `-props` from `-from`. Objects nested deeper than 10 levels are no longer truncated. `-to` is optional as documented.
- content export, folder, dashboard report and search job polling stop as soon as the job fails (or is cancelled) and report the API's reason, instead of polling until max tries.
- Export-DashboardReport no longer calls Pester's `Should` (it failed for anyone without Pester loaded).
- searchjob: a loop variable named `$error` overwrote PowerShell's automatic `$Error`.

## 1.0.16 (Dec 23 2026) - security and maintenance
- security: new-ContentSession now throws on an invalid endpoint instead of continuing and sending credentials to it. Endpoint validation regex tightened (new Resolve-SumoEndpoint).
- security: -Verbose output from invoke-sumo masks keys, secrets and passwords in headers, request bodies and responses (new Hide-SumoSecrets).
- fix: invoke-sumo content-type check was an assignment, so custom content-type headers were overwritten.
- fix: invoke-sumo throws when no valid session is supplied (previously used `break`, which could silently exit callers' scripts or loops).
- deployment shortcuts: added ch, jp, kr and us1; 'jap' kept as an alias for jp.
- manifest declares PowerShellVersion 7.0 / Core edition.
- publish.psm1 uses Publish-PSResource (PSResourceGet).
- Dockerfile: ubuntu:24.04 with pinned, SHA256-verified PowerShell 7.6.11 LTS from the official GitHub release (the mcr.microsoft.com image was amd64-only and shipped 7.5.0). Native amd64 and arm64 builds, runs as a non-root user, OS packages upgraded at build time, added .dockerignore; fixed profile import path.
- removed empty servicewhitelist.ps1 (API is now serviceAllowlist).
- tests: added offline unit tests (sumologic-content.Unit.Tests.ps1); fixed usage forecast tests that passed without running.
- tests: date tests no longer hard-code the NZ timezone, so they pass in UTC containers/CI.
- terraform test config: SumoLogic provider 2.3.0 -> ~> 3.5 (validated and planned with 3.5.2), removed deprecated interpolation syntax.

## 1.0.13 (Sep  22 2022)
refactor get-FolderContent to get-folderGlobalContent
improved docs around admin recommended folder usage.

## 1.1.15 (Jun 21 2024)
added some examples from the Account usge api
