# Collectors enhancement: implementation plan

Related: [best-practice-improvements.md](best-practice-improvements.md). That list's BP-13 (429/5xx retry) moves
retry into `invoke-sumo` itself, so `_InvokeSumoV1` only needs the ETag and error handling. BP-15 shares the paging helper.

Status: implemented on `feature/collector-management` (see section 11 for differences from this plan) · Target release: next minor (1.1.0, see 8a) · Scope: `sumo-content-powershell/collectors.ps1`, `sources.ps1`, `ingestbudgets.ps1`, tests, docs

## 1. Goal

Bring `collectors.ps1` up to (and past) what the community Python
[collector-management-client](../../../../sumo2021/collector-management-client/sumo_mgmt.py) (`sumo_mgmt.py`) can do, so collector fleet
management can be done from this module with no Python dependency:

| `sumo_mgmt.py` command | What it does |
| --- | --- |
| `-listVersions` | List installed collectors: name, id, version, category, sourceSyncMode, alive |
| `-listOfflineCollectors N` | List collectors offline for N days (1–100) |
| `-deleteOfflineCollectors N` | Delete collectors offline for N days |
| `-upgrade <ver\|latest> [-batchSize n]` | Upgrade or downgrade collectors in batches and poll until each batch finishes |
| `-addSource file.json` | Add one source to many collectors |
| `-getSources` | List the sources on many collectors |
| `-updateSource file.json name` | Replace the source called `name` on many collectors (ETag / If-Match) |
| `-assignBudget id` | Assign collectors to a v1 ingest budget |
| `-filter name=\|category=\|version=\|ids=` | Narrow the collector set (one filter, `*` wildcard) |
| `-y` | Skip confirmation prompts |

The PowerShell versions should be pipeline friendly: they return objects, not ASCII
tables, and use `-WhatIf` / `-Confirm` instead of the `-y` flag.

## 2. What exists today

`collectors.ps1` (82 lines) has four read-only functions:

| Function | Endpoint | Gaps |
| --- | --- | --- |
| `get-collectors` | `GET v1/collectors` | One page only (`-limit` default 100, `-offset`). No pagination, no API `filter` param. |
| `get-offlineCollectors` | `GET v1/collectors/offline` | No `aliveBeforeDays`, no paging. |
| `get-collectorById` | `GET v1/collectors/{id}` | Fine |
| `get-collectorByName` | `GET v1/collectors/name/{name}` | Fine |

`sources.ps1` has `get-sources` and `get-sourceById`, both read only.
`ingestbudgets.ps1` already has `Set-IngestBudgetv1CollectorsById`, so budget assignment only needs a bulk wrapper.

`docs/collectors.md` says collectors are "low priority" because of the separate
sumo-powershell-sdk. This work changes that position, so the doc needs rewriting (section 9).

### Behaviour of `invoke-sumo` (`_core.ps1`) that the design has to handle

1. **Errors don't throw.** A status above 399 writes one structured error (`SumoApi.<status>`, done in BP-12) and *still returns the raw response object*.
   That object reaches callers mixed in with normal results. Bulk operations need a reliable
   success/failure flag for each item, so they must call with `-returnResponse $true` and check `StatusCode`.
2. **Response headers are only reachable with `-returnResponse $true`.** Collector and source PUTs need
   the `ETag` from a prior GET, sent back as `If-Match`.
3. **Passing `-headers` replaces the defaults completely** (content-type, accept, isAdminMode). Any
   call that adds `If-Match` has to rebuild the full header set.
4. **It unwraps automatically**: `.collector`, `.collectors`, `.source` and `.sources` are returned
   unwrapped. `upgrade` and `targets` are not, so use `-keyName`.
5. It requires PowerShell 7+ (`-SkipHttpErrorCheck`, `ConvertFrom-Json -Depth`). The new code can rely on PS7 as well.

## 3. API endpoints to cover

All are Collector Management API **v1** (`/api/v1/...`).

| Method | Path | Used by | Notes |
| --- | --- | --- | --- |
| GET | `collectors` | list / filter | `limit` (max 1000), `offset`, `filter` = `installed\|hosted\|dead\|alive` |
| GET | `collectors/{id}` | get, ETag source | Response header `ETag` |
| GET | `collectors/name/{name}` | get | existing |
| PUT | `collectors/{id}` | Set-Collector | `If-Match: <etag>`, body `{ "collector": {...} }` |
| DELETE | `collectors/{id}` | Remove-Collector | |
| POST | `collectors` | New-HostedCollector | hosted collectors only; nice to have |
| GET | `collectors/offline` | offline list | `aliveBeforeDays` (1–100), `limit`, `offset` |
| DELETE | `collectors/offline` | bulk offline delete | `aliveBeforeDays` |
| GET | `collectors/upgrades/targets` | versions | `{ targets: [{ version, latest }] }` |
| GET | `collectors/upgrades/collectors` | upgradable list | paged like `collectors`. Check whether `toVersion` is accepted as a filter. |
| POST | `collectors/upgrades` | start upgrade | body `{ collectorId, toVersion }`, returns **202** `{ id, link }` |
| GET | `collectors/upgrades/{upgradeId}` | poll | `{ upgrade: { id, collectorId, toVersion, requestTime, status, message } }` |
| GET | `collectors/{id}/sources` | sources | `download=true` gives JSON in local-config format (existing function, new switch) |
| GET | `collectors/{id}/sources/{sourceId}` | ETag source | existing function |
| POST | `collectors/{id}/sources` | add source | body `{ "source": {...} }`, returns 201 |
| PUT | `collectors/{id}/sources/{sourceId}` | update source | `If-Match`; body must include `source.id` |
| DELETE | `collectors/{id}/sources/{sourceId}` | remove source | |
| PUT | `ingestBudgets/{id}/collectors/{collectorId}` | budget assign | v1 budgets only; existing function |

Upgrade status codes (from `sumo_mgmt.py`, confirmed against the API docs):

| Code | Name | Terminal? |
| --- | --- | --- |
| 0 | NotStarted | no |
| 1 | Pending | no |
| 2 | Succeeded | yes |
| 3 | Failed | yes |
| 6 | Progressing | no |

Anything else is treated as Failed and the API `message` is carried through. This matches the Python script.

## 4. Design principles

- **Keep existing names working.** `get-collectors`, `get-offlineCollectors`, `get-collectorById`,
  `get-collectorByName`, `get-sources` and `get-sourceById` keep their signatures and default
  behaviour. New behaviour is opt-in (for example `-All`).
- **New functions use PascalCase Verb-Noun with approved verbs** (`Get`, `Set`, `New`, `Remove`,
  `Start`, `Invoke`, `Find`, `Add`, `Update`), the same style as `ingestbudgets.ps1`.
- **Objects, not tables.** Bulk functions emit one result object per collector
  (`PSCustomObject` with a stable property set). Users can pipe to `Format-Table`, `Export-Csv` or `Where-Object`.
- **Pipeline input.** Bulk functions take `-Collector` from the pipeline (`ValueFromPipeline`) and
  `-Id` by property name (`ValueFromPipelineByPropertyName`). This allows
  `get-collectors -All | Find-Collector -Name 'prod-*' | Invoke-CollectorUpgrade -ToVersion latest`.
- **`SupportsShouldProcess` on every mutating function.** Destructive ones (`Remove-*`) use
  `ConfirmImpact = 'High'`. `-WhatIf` gives a dry run, and `-Confirm:$false` or `-Force` is the
  equivalent of Python's `-y`.
- **No silent failures.** Every item gets a `Status` (`Success`, `Failed`, `Skipped`, `NotFound`,
  `Unresponsive`, `TimedOut`) and a `Message`.
- **Rate limit aware.** The Sumo API allows about 4 requests per second per access key. Bulk loops default
  to 250 ms between calls (`-ThrottleMs`). The shared helper retries HTTP 429 and 503 with exponential backoff.
- **Session parameter is the same everywhere:** `[SumoAPISession]$sumo_session = $sumo_session`.

## 5. Proposed functions

### 5.1 Internal helpers (in `collectors.ps1`)

> **Helper visibility.** `_build.ps1` puts every function it finds into `FunctionsToExport` in the
> psd1. That's why `getQueryString`, `getArrayIndex` and `batchReplace` are already public commands
> (they show up in `Get-Command -Module sumologic-content`). Exported helpers become public API:
> users can call them, and renaming or changing them later is a breaking change. **Done:** the rewritten
> `_build.ps1` does not export any function whose name starts with `_` (for example `_InvokeSumoV1`) and
> fails the build if one leaks. This keeps the helpers internal without moving them to another file.
> Existing exported helpers keep their names, so nothing breaks. The helper names below are given in that form.

| Helper | Purpose |
| --- | --- |
| `_InvokeSumoV1 -path -method -params -body -headers -etag` | Calls `invoke-sumo -v v1 -returnResponse $true -ErrorAction SilentlyContinue`. Returns `[pscustomobject]@{ Ok; StatusCode; Content (parsed JSON); ETag; Message }`. Builds the full default header set and adds `If-Match` when `-etag` is given. Retries come from `invoke-sumo` itself (BP-13, done), and error parsing from its `_GetSumoApiErrorInfo` (BP-12, done), so this helper only adds the ETag and an `Ok` flag. |
| `_GetSumoV1WithEtag -path` | GET via the helper; returns `@{ Object; ETag }`. Reads `$response.Headers['ETag']`, which is a string array in PS7, so take `[0]`. |
| `_ConvertToSumoBody -InputObject -Root 'source'\|'collector'` | Accepts a wrapped (`{source:{...}}`) or bare object, a JSON string, or a `-Path` to a `.json` file, and returns the wrapped form. Rejects arrays: the API adds one source per call, as the Python README notes. |
| `_GetSumoV1Paged -path -params` | Loops over `offset` / `limit=1000` until a page is shorter than the limit. Used by list, offline and upgradable. Uses `Write-Progress`. |
| `_UpgradeStatusName [int]` | Status code to name map from section 3. |

### 5.2 Listing and selection (Python `-listVersions`, `-listOfflineCollectors`, `-filter`)

| Function | Change |
| --- | --- |
| `get-collectors` | **Extend.** Add `-All` (switch, pages through everything), `-Filter` (`ValidateSet installed, hosted, dead, alive`). Change `-limit` / `-offset` to `[int]`. Without `-All` the behaviour is unchanged. |
| `get-offlineCollectors` | **Extend.** Add `-AliveBeforeDays` (`ValidateRange(1,100)`), `-limit`, `-offset`, `-All`. The current call returns the first page, so with no params it keeps that behaviour. |
| `Find-Collector` | **New.** Client-side filter that takes pipeline input. Params: `-Name`, `-Category` (PowerShell `-like` wildcards), `-Version` (matches `collectorVersion`), `-Id` (`[string[]]`), `-CollectorType` (`Installable`/`Hosted`), `-Alive` (`[bool]`), `-SourceSyncMode` (`UI`/`Json`), `-FilterScript` (scriptblock). All given params are combined with AND. This replaces Python's single `-filter type=value`. |
| `Get-CollectorVersionReport` | **New.** Same as `-listVersions`. Gets installed collectors (`-All -Filter installed`, or pipeline input) and outputs `Name, Id, Version, Category, SourceSyncMode, Alive, LastSeenAlive, OsName`. `-Summary` instead outputs grouped counts per version and adds whether each version is the current `latest` target. |

> **Do not port the Python filter bug.** In `filter_by()` the `if is_valid: yield elem` line is
> *inside* the per-key loop. With more than one key, an element can be yielded before every key is
> checked, and yielded more than once. `Find-Collector` must test every condition before
> emitting, and emit each collector once.

### 5.3 Collector CRUD

| Function | Endpoint | Notes |
| --- | --- | --- |
| `Set-Collector -Id -Body` | GET for ETag, then PUT `collectors/{id}` | Body goes through `_ConvertToSumoBody -Root collector`. ShouldProcess. |
| `Remove-Collector -Id` | DELETE `collectors/{id}` | Pipeline by property name. ConfirmImpact High. |
| `Remove-OfflineCollectors -AliveBeforeDays` | DELETE `collectors/offline` | Same as `-deleteOfflineCollectors`. Lists the affected collectors first (`Write-Verbose`, plus a count in the ShouldProcess message). ConfirmImpact High. Note: the API deletes *all* collectors that match `aliveBeforeDays`. Client-side filtering cannot narrow it, so `Find-Collector` must not appear to apply here. Document this, as Python's `-filter` restriction does. To delete a filtered subset, use `get-offlineCollectors -All -AliveBeforeDays 30 \| Find-Collector -Name 'tmp-*' \| Remove-Collector`. |
| `New-HostedCollector -Body` | POST `collectors` | Optional, low effort. |

### 5.4 Upgrades (Python `-upgrade`, `-batchSize`)

| Function | Endpoint | Notes |
| --- | --- | --- |
| `Get-CollectorUpgradeTarget` | GET `collectors/upgrades/targets` | `-keyName targets`. Returns `version, latest, ...`. |
| `Get-CollectorLatestVersion` | (above) | Returns the `version` string where `latest -eq $true`. **Throws** if none is found. Python returns `'Unknown'` and then tries to upgrade to it. |
| `Get-UpgradableCollector` | GET `collectors/upgrades/collectors` | Paged. The API only returns collectors that are eligible: alive, installable, same org, not already upgrading, not too old. |
| `Start-CollectorUpgrade -Id -ToVersion` | POST `collectors/upgrades` | One collector. Resolves `latest`. Expects 202 and returns `{ UpgradeId, CollectorId, ToVersion }`. ShouldProcess. |
| `Get-CollectorUpgradeStatus -UpgradeId` | GET `collectors/upgrades/{id}` | Returns the upgrade object with an added `StatusName`. Pipeline by property name, so it can take `Start-CollectorUpgrade` output directly. |
| `Invoke-CollectorUpgrade` | orchestration | See below. |

**`Invoke-CollectorUpgrade`** (equivalent of `-upgrade`):

```text
Invoke-CollectorUpgrade
    [-Collector <object[]>]          # pipeline; default = Get-UpgradableCollector
    -ToVersion <string>              # version or 'latest'
    [-BatchSize <int> = 10]          # ValidateRange(1,100), same as Python
    [-PollSeconds <int> = 10]
    [-TimeoutMinutes <int> = 30]     # per batch; Python waits forever
    [-ThrottleMs <int> = 250]
    [-ContinueOnBatchFailure]        # default: stop after a batch with failures
    [-WhatIf] [-Confirm]
```

Algorithm:

1. Resolve `latest` to a concrete version **once**, before doing anything else.
2. Collect the pipeline input in `begin/process`. If there was none, use `Get-UpgradableCollector`.
3. **Intersect with the upgradable set.** Python only ever upgrades collectors from
   `collectors/upgrades/collectors`. If a user pipes in a collector that isn't eligible, give it
   `Status = Skipped, Message = 'not upgradable (offline / hosted / already upgrading)'`
   and don't send a POST that will fail.
4. Mark collectors where `collectorVersion -eq ToVersion` as `Skipped` ("already at version").
5. ShouldProcess once for the whole job: "Upgrade N collectors to X in batches of B". Under `-WhatIf`,
   output the planned results (`Status = WhatIf`) and stop.
6. For each batch: POST each upgrade, waiting `ThrottleMs` between calls. A non-202 response gives
   `Failed` with the API message. Then poll the non-terminal tasks every `PollSeconds` until they all
   finish or `TimeoutMinutes` passes (the rest get `TimedOut`). An error on a status call increments a
   counter, and after 3 consecutive errors the task becomes `Unresponsive`. Python marks it
   unresponsive after one, which is too fragile. Report progress with `Write-Progress` (overall and
   per batch) and `Write-Verbose` timestamped lines.
7. After a batch with any `Failed` / `TimedOut`, stop unless `-ContinueOnBatchFailure` is set. This
   follows the Python README's advice to upgrade a small batch first.
8. Output one object per collector:
   `Name, Id, FromVersion, ToVersion, UpgradeId, Status, Message, Batch, StartedAt, CompletedAt`.

### 5.5 Sources (Python `-getSources`, `-addSource`, `-updateSource`)

Single-item functions go in `sources.ps1`:

| Function | Endpoint | Notes |
| --- | --- | --- |
| `get-sources` | existing | **Extend:** add a `-Download` switch (`download=true`) for local-config JSON. |
| `New-Source -CollectorId -Body\|-Path` | POST | `_ConvertToSumoBody -Root source`. |
| `Set-Source -CollectorId -SourceId -Body\|-Path` | GET for ETag, then PUT | Sets `body.source.id = SourceId` (Python does the same; the API requires it). |
| `Remove-Source -CollectorId -SourceId` | DELETE | ConfirmImpact High. |

Bulk functions go in `collectors.ps1`, because they work on a set of collectors:

| Function | Equivalent | Behaviour |
| --- | --- | --- |
| `Get-CollectorSource` | `-getSources` | Pipeline collectors in; outputs flattened `CollectorId, CollectorName, SourceId, Name, SourceType, Category, Alive`. Add `-IncludeDefinition` to also attach the full source object. |
| `Add-SourceToCollector -Path\|-Body` | `-addSource` | Pipeline collectors in. **Pre-flight eligibility:** `collectorType = Installable`, `alive = true`, `sourceSyncMode = UI`. Ineligible collectors get `Skipped` with a reason; Python only logs a count. Also checks whether a source with the same `name` already exists on the collector, and skips with `Skipped: exists` unless `-AllowDuplicateName` is set. Python leaves that check to the API to reject. |
| `Update-SourceOnCollector -SourceName -Path\|-Body` | `-updateSource` | Same eligibility pre-flight. For each collector: GET sources, match by `name` (exact, or `-like` with `-Match Wildcard`), then the ETag GET/PUT per source. Collectors with no matching source get `NotFound`; Python silently skips them. Supports `-WhatIf`. |

Result object for the bulk source operations: `CollectorName, CollectorId, SourceName, SourceId, Status, Message`.

### 5.6 Ingest budgets (Python `-assignBudget`)

| Function | Notes |
| --- | --- |
| `Add-CollectorToIngestBudget -BudgetId` | Pipeline collectors in; calls the existing `Set-IngestBudgetv1CollectorsById` in a throttled loop, with ShouldProcess and per-item results. **v1 budgets only.** v2 budgets are scoped by field expression and have no collector assignment, so the doc and help need to say this clearly. |

### 5.7 Mapping summary

| `sumo_mgmt.py` | PowerShell |
| --- | --- |
| `-listVersions` | `Get-CollectorVersionReport` (or `get-collectors -All -Filter installed`) |
| `-listOfflineCollectors N` | `get-offlineCollectors -All -AliveBeforeDays N` |
| `-deleteOfflineCollectors N` | `Remove-OfflineCollectors -AliveBeforeDays N` |
| `-upgrade V -batchSize B` | `Invoke-CollectorUpgrade -ToVersion V -BatchSize B` |
| `-upgrade latest` | `Invoke-CollectorUpgrade -ToVersion latest` |
| `-addSource f.json` | `... \| Add-SourceToCollector -Path f.json` |
| `-getSources` | `... \| Get-CollectorSource` |
| `-updateSource f.json name` | `... \| Update-SourceOnCollector -SourceName name -Path f.json` |
| `-assignBudget id` | `... \| Add-CollectorToIngestBudget -BudgetId id` |
| `-filter name=x*` | `... \| Find-Collector -Name 'x*'` |
| `-filter ids=1,2` | `... \| Find-Collector -Id 1,2` |
| `-y` | `-Confirm:$false` |
| (none) | `-WhatIf`, `Get-CollectorUpgradeStatus`, `Set-Collector`, `Remove-Collector`, `Set-/Remove-Source`, timeouts, CSV export |

## 6. Implementation phases

Each phase can ship on its own and leaves the module working.

| # | Phase | Files | Done when |
| --- | --- | --- | --- |
| 1 | **Plumbing:** `_InvokeSumoV1` (retry, ETag, error normalisation), `_ConvertToSumoBody`, paging helper, status map | `collectors.ps1` | Unit tests for the helpers pass with `invoke-sumo` mocked |
| 2 | **Listing:** extend `get-collectors` / `get-offlineCollectors`; add `Find-Collector`, `Get-CollectorVersionReport` | `collectors.ps1` | Paging test (2,500 mocked collectors gives 3 calls), multi-key filter test, backward-compat test (no args still means one call with limit 100) |
| 3 | **Upgrades:** targets, latest, upgradable, start, status, `Invoke-CollectorUpgrade` | `collectors.ps1` | Mocked tests cover batching (23 with batch size 10 gives 10/10/3), skip at-version, `latest` resolution, timeout, unresponsive after 3 errors, stop on batch failure, `-WhatIf` sends no POSTs |
| 4 | **Sources:** `New-/Set-/Remove-Source`, `-Download`; bulk `Get-CollectorSource`, `Add-SourceToCollector`, `Update-SourceOnCollector` | `sources.ps1`, `collectors.ps1` | Mocked ETag flow: PUT carries `If-Match` and `source.id`. Eligibility skip and NotFound tests |
| 5 | **CRUD and budgets:** `Set-/Remove-Collector`, `Remove-OfflineCollectors`, `Add-CollectorToIngestBudget`, optional `New-HostedCollector` | `collectors.ps1` | ShouldProcess tests. Live: `New-HostedCollector` creates `pester-<guid>`, `Set-Collector` changes its category (ETag), `Remove-Collector` deletes it; for budgets, assign it to a v1 budget then remove it |
| 6 | **Build, docs, release:** (`_build.ps1` is already rewritten: `_` functions are private, version bumps are explicit; see section 8a) docs (section 9), example script, CHANGELOG, release | `_build.ps1`, `docs/`, `examples/`, `README.md`, `CHANGELOG.md`, `.psd1` | `./_build.ps1` regenerates the psm1/psd1. `Get-Command -Module sumologic-content *Collector*` lists the new public functions and **no** `_` helpers. The version is unchanged unless `-Bump` is passed |

CHANGELOG lines go under `## UNRELEASED` in every phase, not only phase 6, so release notes build up as the work is done.

## 7. Testing

There are two test files. The new tests follow the conventions already in each.

**Unit tests: `sumologic-content.Unit.Tests.ps1`** (offline, no credentials)

- Add `Describe` blocks tagged `unit` for everything in phases 1–5. Follow the existing pattern:
  `Mock Invoke-WebRequest` returning `New-FakeResponse`, and the `$unitSession` object. Mocking at
  `Invoke-WebRequest` level means the new code is tested through the real `invoke-sumo`, including its
  error and unwrap behaviour.
- `New-FakeResponse` has no `Headers` property. Extend it with an optional `-headers` hashtable so ETag
  tests can return `@{ ETag = @('"abc"') }`. Coordinate this with the security-work session, since it owns that file at the moment.
- Use `Should -Invoke Invoke-WebRequest -ParameterFilter { ... }` to check URIs, methods, `If-Match`
  headers, query params (`offset`, `aliveBeforeDays`) and call counts (paging, batching, `-WhatIf` sends nothing).
- Fixtures: small inline JSON strings, or new files in `library/`: `collectors-page.json`,
  `upgrade-targets.json`, `upgrade-status-*.json`, and `source-hostmetrics.json` (the README example).
  The existing `collector.json`, `source.json` and `sources.json` can be reused.

**Live tests: `sumologic-content.Tests.ps1`** (AU sandbox org)

- Same setup as the existing live tests: `SUMO_ACCESS_ID` / `SUMO_ACCESS_KEY`, endpoint
  `https://api.au.sumologic.com`, and the existing `$sumo` session. The org is a sandbox, so tests may
  change data, but every test that creates something must clean up in `AfterAll`, even when an
  assertion fails.
- `Context "collectors" -Tag collectors` (read only): `get-collectors -All` count is at least the
  first-page count; `Find-Collector -Name 'test'` finds the existing `test` collector;
  `Get-CollectorUpgradeTarget` has exactly one `latest`; `Get-CollectorLatestVersion` matches it;
  `Get-CollectorVersionReport -Summary` totals equal the installed count;
  `get-offlineCollectors -AliveBeforeDays 100` runs without error.
- `Context "collector sources" -Tag collectors, sources`: on the `test` collector,
  `New-Source` adds a uniquely named HTTP source (`pester-<guid>`), then `Update-SourceOnCollector` changes
  its category (this exercises ETag), `Get-CollectorSource` sees the change, and `Remove-Source` removes
  it in `AfterAll`. The `test` collector is hosted, so these use the single-item functions.
  `Add-SourceToCollector` eligibility is covered by unit tests, because it needs an installed, alive, UI-mode collector.
- `Context "collector upgrades" -Tag collectors, upgrade`: these need an installed collector that is
  alive in the sandbox. If `Get-UpgradableCollector` returns nothing, use `Set-ItResult -Skipped`
  instead of failing. When one exists, check `Invoke-CollectorUpgrade -WhatIf` (no change), then do a
  real run of one collector to its current version's neighbour and back.
- `Remove-OfflineCollectors` is never run live (it is account-wide). Only `-WhatIf` is tested live.

## 8. Risks and open questions

| Item | Notes / decision needed |
| --- | --- |
| Helpers get exported | Decided: `_` prefixed functions are not exported (section 5.1). |
| `Remove-OfflineCollectors` is account-wide | The API ignores client-side filtering. ConfirmImpact High plus a count in the prompt. Document the subset alternative. |
| `toVersion` filter on `collectors/upgrades/collectors` | Not used by Python. Verify against the live API before relying on it, and fall back to client-side filtering. |
| Rate limiting | 250 ms default plus 429 backoff. Large fleets (thousands) will take minutes, which is expected. |
| Naming style | Existing functions are lowercase and plural (`get-collectors`); new ones are PascalCase and singular. PowerShell is case-insensitive, so this works, but the inconsistency stays. Aliases for old names are possible but not needed. |
| Version | See section 8a. |
| Concurrent security work | Another session has uncommitted changes in `_core.ps1`, the psd1/psm1, `CHANGELOG.md` and both test files. Start phase 1 **after that work is committed**, on a feature branch (`feature/collector-management`). The plan relies on that work: `Resolve-SumoEndpoint`, `Hide-SumoSecrets` masking in `-Verbose`, `invoke-sumo` throwing on a missing session, and the unit test file. |
| Python parity quirks not to copy | the `filter_by` multi-key bug; `'Unknown'` as the latest version; the double slash in `'/collectors/offline'`; offline delete logging success as `[ERROR]`; marking a task unresponsive after one failed poll. |

## 8a. Versioning and release

Follow [Semantic Versioning](https://semver.org) and [Keep a Changelog](https://keepachangelog.com):

| Practice | How it applies here |
| --- | --- |
| **SemVer** | MAJOR for breaking changes, MINOR for new backward-compatible features, PATCH for fixes. This work adds many functions and keeps existing ones compatible, so it is a **minor** release. Whatever the last released version is, this ships as the next minor: **1.1.0** if 1.0.16 (the security release) ships first. If both go out together, the combined release is still 1.1.0. |
| **The version changes only at release time** | **Done.** The old `_build.ps1` bumped the patch number every time it ran. The rewritten one takes `-Bump None\|Patch\|Minor\|Major` (default `None`) or `-Version 1.1.0`, and supports `-WhatIf`. A normal rebuild only regenerates the psm1 and the exports. |
| **One version, in one place** | The psd1 `ModuleVersion` is the source of truth. When releasing, copy the CHANGELOG section into `PrivateData.PSData.ReleaseNotes` (currently commented out) so the PowerShell Gallery page shows it. |
| **CHANGELOG** | During development, add entries under `## UNRELEASED`, grouped as Added / Changed / Fixed / Security. When releasing, rename the section to `## 1.1.0 (date)` and start a new empty `## UNRELEASED`. Newest release goes first. The existing `1.1.15 (Jun 21 2024)` heading should be `1.0.15` and should sit above `1.0.13` (matching tag `v1.0.15`). Let the security session's changes land before fixing this, to avoid a merge conflict. |
| **Tag every release** | `git tag v1.1.0` on the release commit, as with the existing `v1.0.13` / `v1.0.15`, then publish with `publish.psm1`. |
| **Optional prerelease** | For testing in other environments before the gallery release, set `PSData.Prerelease = 'beta1'`. It publishes as `1.1.0-beta1` and needs `Install-Module -AllowPrerelease`. |

Release checklist for this feature: security work committed, then the feature branch merged,
`Invoke-Pester ./sumologic-content.Unit.Tests.ps1` green, live tests green on AU, `./_build.ps1 -Bump Minor`,
CHANGELOG and ReleaseNotes updated, then commit, tag `v1.1.0`, and publish.

## 9. Documentation changes

### 9.1 `docs/collectors.md`: full rewrite

Replace the "low priority" note. Proposed structure; write it in phases 2–5 as each feature lands:

```markdown
# collectors
Functions for the Collector Management API (v1). Covers listing, filtering, version reporting,
bulk upgrades, bulk source add/update and ingest budget assignment. Parity with the
community collector-management-client (sumo_mgmt.py) Python script.

All mutating commands support -WhatIf and -Confirm. Use -Confirm:$false for unattended runs.

## listing collectors
get-collectors                          # first page (limit 100)
get-collectors -All                     # every collector (pages automatically)
get-collectors -All -Filter installed   # installed | hosted | dead | alive
get-collectorById -id 123456789
get-collectorByName -name test

## filtering
get-collectors -All | Find-Collector -Name 'prod-*' -Alive $true
get-collectors -All | Find-Collector -Version '19.155-13'
get-collectors -All | Find-Collector -Id 1234567,1726010

## version report
Get-CollectorVersionReport | Format-Table
Get-CollectorVersionReport -Summary      # counts per version, flags latest

## offline collectors
get-offlineCollectors -All -AliveBeforeDays 30
Remove-OfflineCollectors -AliveBeforeDays 30 -WhatIf
# delete only a subset:
get-offlineCollectors -All -AliveBeforeDays 30 | Find-Collector -Name 'tmp-*' | Remove-Collector

## upgrades
Get-CollectorUpgradeTarget
Get-CollectorLatestVersion
Get-UpgradableCollector
Invoke-CollectorUpgrade -ToVersion latest -WhatIf
get-collectors -All | Find-Collector -Name 'canary-*' | Invoke-CollectorUpgrade -ToVersion latest -BatchSize 5
# results are objects; keep an audit trail
... | Invoke-CollectorUpgrade -ToVersion 19.470-4 | Export-Csv ./upgrade-results.csv
# single collector, manual polling
Start-CollectorUpgrade -Id 123 -ToVersion latest | Get-CollectorUpgradeStatus

## sources on many collectors
get-collectors -All | Find-Collector -Name 'web-*' | Get-CollectorSource | Format-Table
... | Add-SourceToCollector -Path ./library/source-hostmetrics.json
... | Update-SourceOnCollector -SourceName 'Host_Metrics' -Path ./library/source-hostmetrics.json
(eligibility: installed, alive, cloud-managed (sourceSyncMode UI); others are reported as Skipped)

## update / delete a collector
$c = get-collectorById -id 123; $c.category = 'prod/web'; Set-Collector -Id 123 -Body $c
Remove-Collector -Id 123

## ingest budgets (v1 only)
... | Add-CollectorToIngestBudget -BudgetId 0000000000002A13

## result objects and statuses
Success | Failed | Skipped | NotFound | Unresponsive | TimedOut | WhatIf

## mapping from sumo_mgmt.py
(table from section 5.7 of the plan)
```

### 9.2 `docs/sources.md`

Add `New-Source`, `Set-Source` (explain ETag / If-Match), `Remove-Source` and `get-sources -Download`,
and link to the bulk functions in `collectors.md`. Remove or soften the note that says "use the sumologic-powershell-sdk".

### 9.3 `README.md`

- Add a short **Collector management** section after "make a new session", with three example lines
  (version report, `-WhatIf` upgrade, bulk add source) and a link to `docs/collectors.md`.
- Fix the empty "# included APIs" heading: list collectors, sources and the others, or remove it.
- Add `docs/dev/` to the docs list, or a "Contributing / dev notes" link to this plan.
- Optional: check whether the TODO list of missing APIs is still accurate (`oauth.ps1` exists now).

### 9.4 Other

- `CHANGELOG.md`: `## 1.1.0`, listing the new collector, upgrade and source management functions.
- `examples/collector-upgrade.ps1`: an end-to-end example that reports versions, upgrades a canary
  batch, checks the results, upgrades the rest, and exports a CSV.
- Comment-based help (`.DESCRIPTION`, `.PARAMETER`, `.EXAMPLE`, `.OUTPUTS`) on every new function,
  in the same style as `ingestbudgets.ps1`, so `Get-Help Invoke-CollectorUpgrade -Examples` works.

## 10. Effort estimate

| Phase | Estimate |
| --- | --- |
| 1 Plumbing | 0.5 day |
| 2 Listing / filter / report | 0.5 day |
| 3 Upgrades | 1–1.5 days (most of it is orchestration and tests) |
| 4 Sources | 1 day |
| 5 CRUD / budgets | 0.5 day |
| 6 Build, docs, release | 0.5–1 day |
| **Total** | **about 4–5 days** |

## 11. Implementation notes (differences from the plan)

- **Ingest budgets dropped.** `Add-CollectorToIngestBudget` (5.6) was not built: v1 budgets are a legacy
  feature. `Set-IngestBudgetv1CollectorsById` still exists for one collector.
- **Two `latest` targets.** The live targets API returns two release lines, each with a `latest` entry, and
  repeats some versions. `Get-CollectorUpgradeTarget` lists each version once; `Get-CollectorLatestVersion`
  returns the highest version marked latest. `Get-CollectorVersionReport -Summary` compares with that single version.
- **`toVersion` filter works** on `collectors/upgrades/collectors` (checked live), so `Get-UpgradableCollector -ToVersion`
  and `Invoke-CollectorUpgrade` use it, which also makes downgrades work.
- **Hosted collectors are eligible** for the bulk source functions, as well as installed collectors that are
  alive with `sourceSyncMode` UI. That is what lets the live test use `Update-SourceOnCollector` on a hosted collector.
- **Confirmation.** `Invoke-CollectorUpgrade`, `Add-SourceToCollector`, `Update-SourceOnCollector` and the `Remove-*`
  functions use `ConfirmImpact = 'High'` (they prompt by default, as `sumo_mgmt.py` does) and take `-Force`.
  `Set-*`, `New-*` and `Start-CollectorUpgrade` are Medium.
- **ETags** come back with a `--gzip` suffix; sending them back unchanged as `If-Match` works.
- **Upgrades can step through an intermediate version.** Live: 19.525-63 went to 19.533-5 and then 19.541-5
  as one upgrade task, which took about 10 minutes. The task only finishes at the target version.
- **Live upgrade test** upgrades a real upgradable collector to latest (no downgrade back). It is skipped when
  nothing is upgradable.
- **Fixed on the way:** `get-offlineCollectors` returned nothing when there were offline collectors (it read
  `.collectors` from an already unwrapped list).

