# collectors

Functions for the Collector Management API (v1): listing, filtering, version reports, bulk upgrades,
and adding or updating sources on many collectors. They cover everything the community
[collector-management-client](https://github.com/SumoLogic/collector-management-client) Python script
(`sumo_mgmt.py`) does, with no Python needed. See the [mapping table](#mapping-from-sumo_mgmtpy) at the end.

> **Upgrading collectors?** This page is a command reference. For a step-by-step walkthrough of checking which
> collectors need an upgrade, doing a practice run, upgrading in stages and checking the result, with filtering
> and CSV export examples, start with the [collector upgrade guide](collector-upgrade-guide.md).

- Commands return objects, so you can pipe them to `Format-Table`, `Where-Object` or `Export-Csv`.
- Every command that changes something supports `-WhatIf` (dry run) and `-Confirm`. Bulk and delete commands
  ask for confirmation by default; use `-Force` (or `-Confirm:$false`) for unattended runs.
- Bulk commands pause 250 ms between API calls (`-ThrottleMs`) to stay under the API rate limit. Rate limited
  requests (HTTP 429) are retried automatically.

For single sources (`New-Source`, `Set-Source`, `Remove-Source`) see [sources.md](sources.md).

## listing collectors

```powershell
get-collectors                          # first page (limit 100), as before
get-collectors -All                     # every collector (pages automatically)
get-collectors -All -Filter installed   # installed | hosted | dead | alive
get-collectorById -id 123456789
get-collectorByName -name test
```

## filtering

`Find-Collector` filters collectors from the pipeline. Every parameter you give must match. `-Name`,
`-Category` and `-Version` accept wildcards and several values.

```powershell
get-collectors -All | Find-Collector -Name 'prod-*' -Alive $true
get-collectors -All | Find-Collector -Version '19.4*'
get-collectors -All | Find-Collector -Id 1234567,1726010
get-collectors -All | Find-Collector -CollectorType Installable -SourceSyncMode UI
get-collectors -All | Find-Collector -FilterScript { $_.osName -like 'Windows*' }
```

## version report

```powershell
Get-CollectorVersionReport | Format-Table     # Name, Id, Version, Category, SourceSyncMode, Alive, LastSeenAlive, OsName
Get-CollectorVersionReport -Summary           # count per version; IsLatest marks the latest version
get-collectors -All | Find-Collector -Name 'web-*' | Get-CollectorVersionReport
```

## offline collectors

```powershell
get-offlineCollectors -All -AliveBeforeDays 30
Remove-OfflineCollectors -AliveBeforeDays 30 -WhatIf
```

`Remove-OfflineCollectors` deletes **every** collector in the account that has been offline for that long.
The API can't narrow it any further. To delete only some of them:

```powershell
get-offlineCollectors -All -AliveBeforeDays 30 | Find-Collector -Name 'tmp-*' | Remove-Collector
```

## upgrades

New to this? Follow the [collector upgrade guide](collector-upgrade-guide.md) for the full process, from
checking versions to confirming the upgrade worked.

```powershell
Get-CollectorUpgradeTarget            # versions you can upgrade or downgrade to
Get-CollectorLatestVersion            # e.g. 19.541-5
Get-UpgradableCollector               # collectors that can be upgraded now (alive, installed, not already upgrading)
Get-UpgradableCollector -ToVersion 19.500-2

Invoke-CollectorUpgrade -ToVersion latest -WhatIf
get-collectors -All | Find-Collector -Name 'canary-*' | Invoke-CollectorUpgrade -ToVersion latest -BatchSize 5

# keep an audit trail
Get-UpgradableCollector | Invoke-CollectorUpgrade -ToVersion 19.541-5 -Force | Export-Csv ./upgrade-results.csv

# one collector, checking progress yourself
Start-CollectorUpgrade -Id 123 -ToVersion latest | Get-CollectorUpgradeStatus
```

`Invoke-CollectorUpgrade`:

- With no pipeline input, it upgrades every collector `Get-UpgradableCollector` returns.
- Collectors already at the version, and ones the API doesn't list as upgradable (offline, hosted, already
  upgrading), are reported as `Skipped` and no request is sent for them.
- It asks once for the whole job, then works in batches (`-BatchSize`, default 10). It starts each upgrade in
  the batch, then checks every `-PollSeconds` (default 10) until all have finished or `-TimeoutMinutes`
  (default 30) passes.
- If a batch has any `Failed`, `TimedOut` or `Unresponsive` upgrades it stops, and the rest are reported as
  `Skipped`. Use a small first batch as a canary. `-ContinueOnBatchFailure` carries on regardless.
- `latest` is resolved once, at the start. When the API marks more than one version as latest (it can list
  two release lines), the highest is used.
- An upgrade is `Unresponsive` after 3 failed status checks in a row.
- Large version jumps can go through an intermediate version (seen live: 19.525-63 to 19.533-5 to 19.541-5).
  It is still one upgrade task, and `Invoke-CollectorUpgrade` waits until it reaches the target version.
  That upgrade took about 10 minutes, so keep `-TimeoutMinutes` generous.

## sources on many collectors

```powershell
get-collectors -All | Find-Collector -Name 'web-*' | Get-CollectorSource | Format-Table
get-collectors -All | Find-Collector -Name 'web-*' | Get-CollectorSource -IncludeDefinition

... | Add-SourceToCollector -Path ./library/source-hostmetrics.json -WhatIf
... | Add-SourceToCollector -Body @{ sourceType = 'HTTP'; name = 'my-http'; category = 'prod/app' }
... | Update-SourceOnCollector -SourceName 'Host_Metrics' -Path ./library/source-hostmetrics.json
... | Update-SourceOnCollector -SourceName 'Host_*' -Match Wildcard -Path ./library/source-hostmetrics.json
```

- `-Body` takes an object, hashtable or JSON string, either bare or wrapped as `{ "source": { ... } }`.
  `-Path` takes a .json file in either form. One source per call: a list of sources is rejected.
- Only collectors whose sources the API can change are used: hosted collectors, and installed collectors
  that are alive and cloud managed (`sourceSyncMode` UI). Collectors configured with local JSON files
  (`sourceSyncMode` Json) or offline are reported as `Skipped` with the reason.
- `Add-SourceToCollector` skips a collector that already has a source with the same name, unless you add `-AllowDuplicateName`.
- `Update-SourceOnCollector` replaces the whole source definition, keeping the source id. Collectors with no
  matching source are reported as `NotFound`. Updates use the source's ETag (If-Match), so a source changed
  by someone else in the meantime fails instead of being overwritten.
- `get-sources -id 123 -Download` gives a collector's sources in local configuration file format.

## create, update or delete a collector

```powershell
New-HostedCollector -Name 'my-hosted' -Category 'prod/app'

$c = get-collectorById -id 123
$c.category = 'prod/web'
Set-Collector -Id 123 -Body $c          # uses the ETag (If-Match), like Set-Source

Remove-Collector -Id 123
```

## results and statuses

The bulk commands output one object per collector (or per source). The `Status` property is one of:

| Status | Meaning |
| --- | --- |
| Success | done |
| Failed | the API rejected it; see `Message` |
| Skipped | not attempted; `Message` says why (already at version, not eligible, earlier batch failed, not confirmed) |
| NotFound | the collector, or a source with that name, doesn't exist |
| Unresponsive | upgrade status couldn't be read 3 times in a row |
| TimedOut | upgrade didn't finish within `-TimeoutMinutes` |
| WhatIf | what would happen, with `-WhatIf` |

`Invoke-CollectorUpgrade` results: `Name, Id, FromVersion, ToVersion, UpgradeId, Status, Message, Batch, StartedAt, CompletedAt` (UTC).
Source results: `CollectorName, CollectorId, SourceName, SourceId, Status, Message`.

## mapping from sumo_mgmt.py

| sumo_mgmt.py | PowerShell |
| --- | --- |
| `-listVersions` | `Get-CollectorVersionReport` |
| `-listOfflineCollectors N` | `get-offlineCollectors -All -AliveBeforeDays N` |
| `-deleteOfflineCollectors N` | `Remove-OfflineCollectors -AliveBeforeDays N` |
| `-upgrade V -batchSize B` | `Invoke-CollectorUpgrade -ToVersion V -BatchSize B` |
| `-upgrade latest` | `Invoke-CollectorUpgrade -ToVersion latest` |
| `-addSource f.json` | `... \| Add-SourceToCollector -Path f.json` |
| `-getSources` | `... \| Get-CollectorSource` |
| `-updateSource f.json name` | `... \| Update-SourceOnCollector -SourceName name -Path f.json` |
| `-filter name=x*` | `... \| Find-Collector -Name 'x*'` |
| `-filter ids=1,2` | `... \| Find-Collector -Id 1,2` |
| `-y` | `-Force` or `-Confirm:$false` |
| (none) | `-WhatIf`, `Get-CollectorUpgradeStatus`, `Set-Collector`, `Remove-Collector`, `Set-Source`, `Remove-Source`, timeouts, CSV export |

`-assignBudget` (v1 ingest budgets) is not covered: v1 budgets are a legacy feature. The existing
`Set-IngestBudgetv1CollectorsById` in [ingestbudgets.md](ingestbudgets.md) still works for a single collector.
