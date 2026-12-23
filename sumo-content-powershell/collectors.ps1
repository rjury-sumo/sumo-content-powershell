# Collector Management API (v1): collectors, upgrades and bulk source changes.
# Single-source functions (New-Source, Set-Source, Remove-Source) are in sources.ps1.
# See docs/collectors.md for usage, and docs/dev/collectors-enhancement-plan.md for the design.

# ================================================================ private helpers
# Functions whose name starts with '_' are not exported by _build.ps1.

# private: calls invoke-sumo for a v1 API and returns a result object with a reliable success flag.
# Returns [pscustomobject]@{ Ok; StatusCode; Content (parsed JSON or $null); ETag; Message; Response }.
# Sends the full default header set plus If-Match when -etag is given (invoke-sumo replaces all default
# headers when -headers is passed). Retries (429/5xx) and error parsing come from invoke-sumo itself.
function _InvokeSumoV1 {
    param(
        [SumoAPISession] $session,
        [Parameter(Mandatory)][string] $path,
        [string] $method = 'GET',
        [hashtable] $params,
        $body,
        [hashtable] $headers,
        [string] $etag
    )
    if (-not ($session -and $session.endpoint)) {
        throw 'not connected to Sumo Logic: run new-ContentSession first, or pass -sumo_session'
    }
    $h = @{
        'content-type' = 'application/json'
        'accept'       = '*/*'
        'isAdminMode'  = $session.isAdminMode
    }
    if ($headers) { foreach ($k in $headers.Keys) { $h[$k] = $headers[$k] } }
    if ($etag) { $h['If-Match'] = $etag }

    $call = @{ session = $session; path = $path; method = $method; v = 'v1'; headers = $h; returnResponse = $true }
    if ($params -and $params.Count) { $call['params'] = $params }
    if ($null -ne $body) { $call['body'] = $body }

    $apiErrors = $null
    $response = invoke-sumo @call -ErrorAction SilentlyContinue -ErrorVariable apiErrors

    $status = if ($response) { [int]$response.StatusCode } else { 0 }
    $content = $null
    if ($response -and $response.Content -is [string] -and $response.Content -match '^\s*[\{\[]') {
        try { $content = $response.Content | ConvertFrom-Json -Depth 100 -ErrorAction Stop } catch { $content = $null }
    }
    $etagValue = $null
    if ($response -and $response.Headers) {
        foreach ($k in @($response.Headers.Keys)) {
            if ($k -ieq 'ETag') { $etagValue = "$(@($response.Headers[$k])[0])"; break }
        }
    }
    $ok = $status -ge 200 -and $status -lt 300
    $message = $null
    if (-not $ok) {
        $message = if ($apiErrors) { $apiErrors[0].Exception.Message } elseif ($status) { "$method $path returned HTTP $status" } else { "$method $path failed: no response" }
    }
    [pscustomobject]@{
        Ok         = $ok
        StatusCode = $status
        Content    = $content
        ETag       = $etagValue
        Message    = $message
        Response   = $response
    }
}

# private: GET a v1 object and its ETag. Returns @{ Object; ETag } and throws on error.
# -key is the wrapper property to unwrap, e.g. 'collector' or 'source'.
function _GetSumoV1WithEtag {
    param(
        [SumoAPISession] $session,
        [Parameter(Mandatory)][string] $path,
        [Parameter(Mandatory)][string] $key
    )
    $r = _InvokeSumoV1 -session $session -path $path
    if (-not $r.Ok) { throw $r.Message }
    if (-not $r.ETag) { throw "GET $path did not return an ETag header, which is needed for the update (If-Match)" }
    return @{ Object = $r.Content.$key; ETag = $r.ETag }
}

# private: returns the body in the wrapped form the v1 API expects, e.g. { "source": { ... } }.
# Accepts a wrapped or bare object or hashtable, a JSON string, or -Path to a .json file. The input is
# deep cloned, so callers' objects are never modified. Arrays are rejected: the API takes one item per call.
function _ConvertToSumoBody {
    param(
        $InputObject,
        [string] $Path,
        [Parameter(Mandatory)][ValidateSet('source', 'collector')][string] $Root
    )
    if ($Path) {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "file not found: $Path" }
        $InputObject = Get-Content -LiteralPath $Path -Raw
    }
    if ($null -eq $InputObject) { throw "a $Root body is required (-Body or -Path)" }

    if ($InputObject -is [string]) {
        try { $obj = ConvertFrom-Json -InputObject $InputObject -Depth 100 -NoEnumerate -ErrorAction Stop }
        catch { throw "the $Root body is not valid JSON: $($_.Exception.Message)" }
    }
    elseif ($InputObject -is [System.Collections.IList]) {
        $obj = $InputObject
    }
    else {
        $obj = ConvertTo-Json -InputObject $InputObject -Depth 100 | ConvertFrom-Json -Depth 100 -NoEnumerate
    }
    if ($obj -is [System.Collections.IList]) {
        throw "the $Root body is an array. The API takes one $Root per call; pass a single object."
    }

    $names = @($obj.PSObject.Properties.Name)
    if ($names -contains "${Root}s") {
        throw "the $Root body has a '${Root}s' list. The API takes one $Root per call; pass a single '$Root' object."
    }
    $inner = if ($names -contains $Root -and $obj.$Root -is [pscustomobject]) { $obj.$Root } else { $obj }
    return [pscustomobject]@{ $Root = $inner }
}

# private: pages through a v1 list endpoint with limit/offset until a short page is returned, emitting
# each item. -key is the property that holds the list, e.g. 'collectors'. Throws on an API error, so
# callers never act on a silently truncated list.
function _GetSumoV1Paged {
    param(
        [SumoAPISession] $session,
        [Parameter(Mandatory)][string] $path,
        [hashtable] $params = @{},
        [string] $key = 'collectors',
        [ValidateRange(1, 1000)][int] $pageSize = 1000
    )
    $offset = 0
    $total = 0
    try {
        while ($true) {
            $p = @{} + $params
            $p['limit'] = $pageSize
            $p['offset'] = $offset
            Write-Progress -Id 1 -Activity "GET $path" -Status "$total items so far (offset $offset)"
            $r = _InvokeSumoV1 -session $session -path $path -params $p
            if (-not $r.Ok) { throw $r.Message }
            $items = @($r.Content.$key | Where-Object { $null -ne $_ })
            $total += $items.Count
            $items
            if ($items.Count -lt $pageSize) { break }
            $offset += $pageSize
        }
    }
    finally {
        Write-Progress -Id 1 -Activity "GET $path" -Completed
    }
}

# private: upgrade task status code to name. Anything not in the map is treated as failed by callers.
function _UpgradeStatusName {
    param([int] $code)
    switch ($code) {
        0 { 'NotStarted' }
        1 { 'Pending' }
        2 { 'Succeeded' }
        3 { 'Failed' }
        6 { 'Progressing' }
        default { "Unknown($code)" }
    }
}

# private: '19.541-5' -> [version]'19.541.5' so versions sort numerically. $null if not in that format.
function _ConvertToCollectorVersion {
    param([string] $version)
    if ($version -match '^(\d+)\.(\d+)-(\d+)$') { return [version]"$($Matches[1]).$($Matches[2]).$($Matches[3])" }
    return $null
}

# private: the current UTC time. A function so unit tests can mock the clock.
function _GetSumoUtcNow { [datetime]::UtcNow }

# private: returns a collector object for pipeline input that is either a collector or an id.
# Returns $null (and the reason in -reason) when an id can't be found.
function _ResolveCollector {
    param(
        [SumoAPISession] $session,
        $InputObject,
        [ref] $reason
    )
    if ($null -eq $InputObject) { $reason.Value = 'empty input'; return $null }
    if ($InputObject.PSObject.Properties['id'] -and $InputObject.PSObject.Properties['collectorType']) { return $InputObject }
    $id = if ($InputObject.PSObject.Properties['id']) { $InputObject.id } else { "$InputObject" }
    $r = _InvokeSumoV1 -session $session -path "collectors/$id"
    if ($r.Ok -and $r.Content.collector) { return $r.Content.collector }
    $reason.Value = $r.Message
    return $null
}

# private: why a collector can't have its sources changed by the API, or $null if it can.
function _GetSourceIneligibleReason {
    param($collector)
    switch ("$($collector.collectorType)") {
        'Hosted' { return $null }
        'Installable' {
            if (-not $collector.alive) { return 'collector is offline' }
            if ("$($collector.sourceSyncMode)" -ne 'UI') {
                return "collector sources are managed by local JSON configuration (sourceSyncMode: $($collector.sourceSyncMode)), not the API"
            }
            return $null
        }
        default { return "collector type '$($collector.collectorType)' is not supported" }
    }
}

# private: result object for the bulk source functions.
function _NewSourceResult {
    param($collector, [string] $sourceName, $sourceId, [string] $status, [string] $message)
    [pscustomobject]@{
        CollectorName = $collector.name
        CollectorId   = $collector.id
        SourceName    = $sourceName
        SourceId      = $sourceId
        Status        = $status
        Message       = $message
    }
}

# private: millisecond pause between calls in bulk loops (rate limiting).
function _WaitThrottle {
    param([int] $ms)
    if ($ms -gt 0) { Start-Sleep -Milliseconds $ms }
}

# ================================================================ listing and selection

<#
    .DESCRIPTION
    GET /v1/collectors. Without -All, returns one page (default limit 100), as before.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER limit
    Page size, max 1000. Ignored with -All.

    .PARAMETER offset
    Page offset. Ignored with -All.

    .PARAMETER All
    Page through and return every collector.

    .PARAMETER Filter
    API side filter: installed, hosted, dead or alive.

    .EXAMPLE
    get-collectors -All -Filter installed

    .OUTPUTS
    PSCustomObject. returns list
#>
function get-collectors {
    [CmdletBinding()]
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter()][ValidateRange(1, 1000)][int] $limit = 100,
        [parameter()][ValidateRange(0, [int]::MaxValue)][int] $offset = 0,
        [parameter()][switch] $All,
        [parameter()][ValidateSet('installed', 'hosted', 'dead', 'alive')][string] $Filter
    )
    $params = @{}
    if ($Filter) { $params['filter'] = $Filter }
    if ($All) {
        return _GetSumoV1Paged -session $sumo_session -path 'collectors' -params $params -key 'collectors'
    }
    $params['limit'] = $limit
    $params['offset'] = $offset
    return (invoke-sumo -path "collectors" -session $sumo_session -v $v -params $params)
}


<#
    .DESCRIPTION
    GET /v1/collectors/offline: installed collectors that are offline.

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER AliveBeforeDays
    Only collectors last seen alive more than this many days ago (1-100). API default 100.

    .PARAMETER limit
    Page size, max 1000. Ignored with -All.

    .PARAMETER offset
    Page offset. Ignored with -All.

    .PARAMETER All
    Page through and return every offline collector.

    .EXAMPLE
    get-offlineCollectors -All -AliveBeforeDays 30

    .OUTPUTS
    PSCustomObject. returns list
#>
function get-offlineCollectors {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'existing public name, kept for compatibility')]
    [CmdletBinding()]
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter()][ValidateRange(1, 100)][int] $AliveBeforeDays,
        [parameter()][ValidateRange(1, 1000)][int] $limit,
        [parameter()][ValidateRange(0, [int]::MaxValue)][int] $offset,
        [parameter()][switch] $All
    )
    $params = @{}
    if ($PSBoundParameters.ContainsKey('AliveBeforeDays')) { $params['aliveBeforeDays'] = $AliveBeforeDays }
    if ($All) {
        return _GetSumoV1Paged -session $sumo_session -path 'collectors/offline' -params $params -key 'collectors'
    }
    if ($PSBoundParameters.ContainsKey('limit')) { $params['limit'] = $limit }
    if ($PSBoundParameters.ContainsKey('offset')) { $params['offset'] = $offset }
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/offline' -params $params
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)"; return }
    return @($r.Content.collectors)
}

<#
    .DESCRIPTION
    get /v1/collectors/{id}

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function get-collectorById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)] $id

    )
    return (invoke-sumo -path "collectors/$id" -session $sumo_session -v $v ) #.collector
}


<#
    .DESCRIPTION
    get /v1/collectors/name/[name]

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function get-collectorByName {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)][string] $Name

    )
    $encodedName = [System.Web.HttpUtility]::UrlEncode($name)
    return (invoke-sumo -path "collectors/name/$encodedName/" -session $sumo_session -v $v )
}

<#
    .DESCRIPTION
    Filters collectors from the pipeline on the client side. Every parameter given must match (AND),
    and each collector is output at most once. Name, Category and Version accept -like wildcards.

    .PARAMETER Collector
    Collector objects, usually from get-collectors -All.

    .PARAMETER Name
    Collector name, wildcards allowed, e.g. 'prod-*'. Several values match any of them.

    .PARAMETER Category
    Collector category, wildcards allowed.

    .PARAMETER Version
    collectorVersion, wildcards allowed, e.g. '19.4*'.

    .PARAMETER Id
    One or more collector ids.

    .PARAMETER CollectorType
    Installable or Hosted.

    .PARAMETER Alive
    $true for online collectors, $false for offline ones.

    .PARAMETER SourceSyncMode
    UI (cloud managed) or Json (local configuration file).

    .PARAMETER FilterScript
    Any other test, with the collector as $_, e.g. { $_.osName -like 'Windows*' }

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'prod-*' -Alive $true

    .EXAMPLE
    get-collectors -All | Find-Collector -Id 1234567,1726010

    .OUTPUTS
    PSCustomObject. The matching collectors, unchanged.
#>
function Find-Collector {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)][object[]] $Collector,
        [string[]] $Name,
        [string[]] $Category,
        [string[]] $Version,
        [string[]] $Id,
        [ValidateSet('Installable', 'Hosted')][string] $CollectorType,
        [bool] $Alive,
        [ValidateSet('UI', 'Json')][string] $SourceSyncMode,
        [scriptblock] $FilterScript
    )
    begin {
        $seen = [System.Collections.Generic.HashSet[string]]::new()
        $checkAlive = $PSBoundParameters.ContainsKey('Alive')
        function likeAny($value, [string[]] $patterns) {
            foreach ($p in $patterns) { if ("$value" -like $p) { return $true } }
            return $false
        }
    }
    process {
        foreach ($c in $Collector) {
            if ($null -eq $c) { continue }
            if ($Name -and -not (likeAny $c.name $Name)) { continue }
            if ($Category -and -not (likeAny $c.category $Category)) { continue }
            if ($Version -and -not (likeAny $c.collectorVersion $Version)) { continue }
            if ($Id -and "$($c.id)" -notin $Id) { continue }
            if ($CollectorType -and "$($c.collectorType)" -ne $CollectorType) { continue }
            if ($checkAlive -and [bool]$c.alive -ne $Alive) { continue }
            if ($SourceSyncMode -and "$($c.sourceSyncMode)" -ne $SourceSyncMode) { continue }
            if ($FilterScript -and -not (@($c | Where-Object -FilterScript $FilterScript).Count)) { continue }
            # all conditions passed; emit each collector once
            if ($seen.Add("$($c.id)")) { $c }
        }
    }
}

<#
    .DESCRIPTION
    Version report for installed collectors (sumo_mgmt.py -listVersions). Uses the collectors from the
    pipeline, or every installed collector if there is no pipeline input. Hosted collectors are ignored.

    .PARAMETER Collector
    Collector objects. Default: get-collectors -All -Filter installed.

    .PARAMETER Summary
    Output one row per version with counts, and whether it is the latest version (Get-CollectorLatestVersion).

    .EXAMPLE
    Get-CollectorVersionReport | Format-Table

    .EXAMPLE
    Get-CollectorVersionReport -Summary

    .OUTPUTS
    PSCustomObject. Name, Id, Version, Category, SourceSyncMode, Alive, LastSeenAlive, OsName.
    With -Summary: Version, Count, Alive, Offline, IsLatest.
#>
function Get-CollectorVersionReport {
    [CmdletBinding()]
    param(
        [Parameter(ValueFromPipeline)][object[]] $Collector,
        [switch] $Summary,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin { $list = [System.Collections.Generic.List[object]]::new() }
    process { foreach ($c in $Collector) { if ($null -ne $c) { $list.Add($c) } } }
    end {
        if (-not $MyInvocation.ExpectingInput -and -not $PSBoundParameters.ContainsKey('Collector')) {
            $list.AddRange([object[]]@(get-collectors -All -Filter installed -sumo_session $sumo_session))
        }
        $rows = foreach ($c in $list) {
            if ("$($c.collectorType)" -ne 'Installable') { continue }
            [pscustomobject]@{
                Name           = $c.name
                Id             = $c.id
                Version        = $c.collectorVersion
                Category       = $c.category
                SourceSyncMode = $c.sourceSyncMode
                Alive          = $c.alive
                LastSeenAlive  = if ($c.lastSeenAlive) { [DateTimeOffset]::FromUnixTimeMilliseconds([long]$c.lastSeenAlive).UtcDateTime } else { $null }
                OsName         = $c.osName
            }
        }
        if (-not $Summary) { return $rows }

        $latest = Get-CollectorLatestVersion -sumo_session $sumo_session
        $rows | Group-Object Version | ForEach-Object {
            [pscustomobject]@{
                Version  = $_.Name
                Count    = $_.Count
                Alive    = @($_.Group | Where-Object Alive).Count
                Offline  = @($_.Group | Where-Object { -not $_.Alive }).Count
                IsLatest = $_.Name -eq $latest
            }
        } | Sort-Object { _ConvertToCollectorVersion $_.Version } -Descending
    }
}

# ================================================================ upgrades

<#
    .DESCRIPTION
    GET /v1/collectors/upgrades/targets: versions installed collectors can be upgraded or downgraded to.
    The API can list a version more than once (one list per release line); the output has each version
    once, sorted oldest first, with latest = $true if any entry for it is marked latest.

    .EXAMPLE
    Get-CollectorUpgradeTarget | Where-Object latest

    .OUTPUTS
    PSCustomObject. version, latest
#>
function Get-CollectorUpgradeTarget {
    [CmdletBinding()]
    param([SumoAPISession] $sumo_session = $sumo_session)
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/upgrades/targets'
    if (-not $r.Ok) { throw $r.Message }
    @($r.Content.targets) | Group-Object version | ForEach-Object {
        [pscustomobject]@{
            version = $_.Name
            latest  = [bool](@($_.Group | Where-Object latest).Count)
        }
    } | Sort-Object { _ConvertToCollectorVersion $_.version }, version
}

<#
    .DESCRIPTION
    Returns the latest collector version (the upgrade target marked latest). When more than one version
    is marked latest (the API can return two release lines), the highest is returned. Throws if none is.

    .EXAMPLE
    Get-CollectorLatestVersion

    .OUTPUTS
    String. e.g. 19.541-5
#>
function Get-CollectorLatestVersion {
    [CmdletBinding()]
    [OutputType([string])]
    param([SumoAPISession] $sumo_session = $sumo_session)
    $latest = @(Get-CollectorUpgradeTarget -sumo_session $sumo_session | Where-Object latest)
    if (-not $latest) { throw "the collector upgrade targets API did not mark any version as latest" }
    return ($latest | Sort-Object { _ConvertToCollectorVersion $_.version } | Select-Object -Last 1).version
}

<#
    .DESCRIPTION
    GET /v1/collectors/upgrades/collectors: installed collectors that can be upgraded (or downgraded) now.
    The API only returns collectors that are alive, installable and not already upgrading.

    .PARAMETER ToVersion
    Only collectors that can move to this version. A version, or 'latest'. API default: the latest version.

    .EXAMPLE
    Get-UpgradableCollector -ToVersion latest

    .OUTPUTS
    PSCustomObject. collectors
#>
function Get-UpgradableCollector {
    [CmdletBinding()]
    param(
        [string] $ToVersion,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $params = @{}
    if ($ToVersion) {
        if ($ToVersion -eq 'latest') { $ToVersion = Get-CollectorLatestVersion -sumo_session $sumo_session }
        $params['toVersion'] = $ToVersion
    }
    _GetSumoV1Paged -session $sumo_session -path 'collectors/upgrades/collectors' -params $params -key 'collectors'
}

<#
    .DESCRIPTION
    POST /v1/collectors/upgrades: starts an upgrade (or downgrade) of one collector. Does not wait.
    Pipe the output to Get-CollectorUpgradeStatus to check progress, or use Invoke-CollectorUpgrade
    to upgrade many collectors in batches and wait for them.

    .PARAMETER Id
    Collector id. Accepts collector objects from the pipeline.

    .PARAMETER ToVersion
    A version, or 'latest'.

    .EXAMPLE
    Start-CollectorUpgrade -Id 123 -ToVersion latest | Get-CollectorUpgradeStatus

    .OUTPUTS
    PSCustomObject. UpgradeId, CollectorId, ToVersion
#>
function Start-CollectorUpgrade {
    [CmdletBinding(SupportsShouldProcess)]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)][Alias('CollectorId')] $Id,
        [Parameter(Mandatory)][string] $ToVersion,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        $version = if ($ToVersion -eq 'latest') { Get-CollectorLatestVersion -sumo_session $sumo_session } else { $ToVersion }
    }
    process {
        if (-not $PSCmdlet.ShouldProcess("collector $Id", "upgrade to $version")) { return }
        $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/upgrades' -method POST -body @{ collectorId = [long]$Id; toVersion = $version }
        if (-not $r.Ok -or -not $r.Content.id) {
            Write-Error -Message $(if ($r.Message) { $r.Message } else { "upgrade of collector $Id returned no upgrade id" }) -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $Id
            return
        }
        [pscustomobject]@{ UpgradeId = $r.Content.id; CollectorId = $Id; ToVersion = $version }
    }
}

<#
    .DESCRIPTION
    GET /v1/collectors/upgrades/{upgradeId}: the state of an upgrade task, with StatusName added
    (NotStarted, Pending, Succeeded, Failed, Progressing).

    .PARAMETER UpgradeId
    Upgrade task id. Accepts Start-CollectorUpgrade output from the pipeline.

    .EXAMPLE
    Start-CollectorUpgrade -Id 123 -ToVersion latest | Get-CollectorUpgradeStatus

    .OUTPUTS
    PSCustomObject. id, collectorId, toVersion, requestTime, status, message, StatusName
#>
function Get-CollectorUpgradeStatus {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)] $UpgradeId,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    process {
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/upgrades/$UpgradeId"
        if (-not $r.Ok -or -not $r.Content.upgrade) {
            Write-Error -Message $(if ($r.Message) { $r.Message } else { "no upgrade object returned for $UpgradeId" }) -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $UpgradeId
            return
        }
        $u = $r.Content.upgrade
        $u | Add-Member -NotePropertyName StatusName -NotePropertyValue (_UpgradeStatusName ([int]$u.status)) -Force -PassThru
    }
}

<#
    .DESCRIPTION
    Upgrades (or downgrades) installed collectors in batches and waits for each batch to finish
    (sumo_mgmt.py -upgrade). Outputs one result object per collector.

    Steps: resolves 'latest' once; skips collectors already at the version and collectors the API does not
    list as upgradable to it; asks for confirmation once for the whole job; then for each batch starts the
    upgrades and polls them until they finish or -TimeoutMinutes passes. After a batch with any failures it
    stops (the remaining collectors are reported as Skipped) unless -ContinueOnBatchFailure is set, so a
    first small batch acts as a canary.

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline. Default: every upgradable collector.

    .PARAMETER ToVersion
    A version such as 19.541-5, or 'latest'.

    .PARAMETER BatchSize
    Collectors per batch, 1-100. Default 10.

    .PARAMETER PollSeconds
    Seconds between status checks. Default 10.

    .PARAMETER TimeoutMinutes
    Maximum wait per batch. Unfinished upgrades are reported as TimedOut. Default 30.

    .PARAMETER ThrottleMs
    Pause between API calls, to stay under the API rate limit. Default 250.

    .PARAMETER ContinueOnBatchFailure
    Carry on with the next batch even if a batch had Failed, TimedOut or Unresponsive upgrades.

    .PARAMETER Force
    Don't ask for confirmation (same as -Confirm:$false).

    .EXAMPLE
    Invoke-CollectorUpgrade -ToVersion latest -WhatIf

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'canary-*' | Invoke-CollectorUpgrade -ToVersion latest -BatchSize 5

    .EXAMPLE
    Get-UpgradableCollector | Invoke-CollectorUpgrade -ToVersion 19.541-5 -Force | Export-Csv ./upgrade-results.csv

    .OUTPUTS
    PSCustomObject. Name, Id, FromVersion, ToVersion, UpgradeId, Status, Message, Batch, StartedAt, CompletedAt.
    Status is Success, Failed, Skipped, NotFound, Unresponsive, TimedOut or WhatIf. Times are UTC.
#>
function Invoke-CollectorUpgrade {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(ValueFromPipeline)][object[]] $Collector,
        [Parameter(Mandatory)][string] $ToVersion,
        [ValidateRange(1, 100)][int] $BatchSize = 10,
        [ValidateRange(1, 3600)][int] $PollSeconds = 10,
        [ValidateRange(1, 1440)][int] $TimeoutMinutes = 30,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $ContinueOnBatchFailure,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $version = if ($ToVersion -eq 'latest') { Get-CollectorLatestVersion -sumo_session $sumo_session } else { $ToVersion }
        Write-Verbose "target version: $version"
        $inputList = [System.Collections.Generic.List[object]]::new()
    }
    process { foreach ($c in $Collector) { if ($null -ne $c) { $inputList.Add($c) } } }
    end {
        $upgradable = @(Get-UpgradableCollector -ToVersion $version -sumo_session $sumo_session)
        $upgradableById = @{}
        foreach ($u in $upgradable) { $upgradableById["$($u.id)"] = $u }
        if (-not $MyInvocation.ExpectingInput -and -not $PSBoundParameters.ContainsKey('Collector')) {
            $inputList = [System.Collections.Generic.List[object]]::new([object[]]$upgradable)
        }

        $results = [System.Collections.Generic.List[object]]::new()
        $todo = [System.Collections.Generic.List[object]]::new()
        $seen = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($item in $inputList) {
            $c = $null
            $idText = if ($item.PSObject.Properties['id']) { "$($item.id)" } else { "$item" }
            if ($upgradableById.ContainsKey($idText)) { $c = $upgradableById[$idText] }
            else { $reason = ''; $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason) }
            $result = [pscustomobject]@{
                Name        = $c.name
                Id          = if ($c) { $c.id } else { $idText }
                FromVersion = $c.collectorVersion
                ToVersion   = $version
                UpgradeId   = $null
                Status      = $null
                Message     = $null
                Batch       = $null
                StartedAt   = $null
                CompletedAt = $null
            }
            if (-not $seen.Add("$($result.Id)")) { continue }
            if (-not $c) { $result.Status = 'NotFound'; $result.Message = $reason }
            elseif ("$($c.collectorVersion)" -eq $version) { $result.Status = 'Skipped'; $result.Message = "already at version $version" }
            elseif (-not $upgradableById.ContainsKey("$($c.id)")) {
                $result.Status = 'Skipped'; $result.Message = "not upgradable to $version (offline, hosted, already upgrading, or not eligible)"
            }
            else { $todo.Add($result); continue }
            $results.Add($result)
        }
        # report the skipped ones straight away
        $results

        if (-not $todo.Count) { Write-Verbose 'no collectors to upgrade'; return }
        $batchCount = [math]::Ceiling($todo.Count / $BatchSize)
        if (-not $PSCmdlet.ShouldProcess("$($todo.Count) collector(s)", "Upgrade to $version in $batchCount batch(es) of up to $BatchSize")) {
            foreach ($t in $todo) {
                if ($WhatIfPreference) { $t.Status = 'WhatIf'; $t.Message = "would upgrade from $($t.FromVersion) to $version" }
                else { $t.Status = 'Skipped'; $t.Message = 'not confirmed' }
                $t
            }
            return
        }

        $stop = $false
        $terminal = @('Success', 'Failed', 'TimedOut', 'Unresponsive')
        for ($b = 0; $b -lt $batchCount; $b++) {
            $batch = @($todo | Select-Object -Skip ($b * $BatchSize) -First $BatchSize)
            if ($stop) {
                foreach ($t in $batch) { $t.Status = 'Skipped'; $t.Message = 'not started: an earlier batch had failures (see -ContinueOnBatchFailure)'; $t }
                continue
            }
            $activity = "Upgrading collectors to $version"
            Write-Progress -Id 2 -Activity $activity -Status "batch $($b + 1) of $batchCount" -PercentComplete ([int](100 * $b / $batchCount))

            foreach ($t in $batch) {
                $t.Batch = $b + 1
                $t.StartedAt = _GetSumoUtcNow
                $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/upgrades' -method POST -body @{ collectorId = [long]$t.Id; toVersion = $version }
                if ($r.Ok -and $r.Content.id) {
                    $t.UpgradeId = $r.Content.id
                    $t.Status = 'InProgress'
                    Write-Verbose "$(_GetSumoUtcNow) batch $($b + 1): started upgrade $($t.UpgradeId) for $($t.Name) ($($t.Id))"
                }
                else {
                    $t.Status = 'Failed'
                    $t.Message = if ($r.Message) { $r.Message } else { 'upgrade request returned no upgrade id' }
                    $t.CompletedAt = _GetSumoUtcNow
                }
                _WaitThrottle $ThrottleMs
            }

            $deadline = (_GetSumoUtcNow).AddMinutes($TimeoutMinutes)
            $errorCounts = @{}
            $pending = @($batch | Where-Object Status -eq 'InProgress')
            while ($pending) {
                Start-Sleep -Seconds $PollSeconds
                foreach ($t in $pending) {
                    $s = _InvokeSumoV1 -session $sumo_session -path "collectors/upgrades/$($t.UpgradeId)"
                    if (-not $s.Ok -or -not $s.Content.upgrade) {
                        $errorCounts[$t.UpgradeId] = 1 + [int]$errorCounts[$t.UpgradeId]
                        Write-Verbose "status check $($errorCounts[$t.UpgradeId]) failed for $($t.Name): $($s.Message)"
                        if ($errorCounts[$t.UpgradeId] -ge 3) {
                            $t.Status = 'Unresponsive'
                            $t.Message = "3 status checks in a row failed; last error: $($s.Message)"
                            $t.CompletedAt = _GetSumoUtcNow
                        }
                    }
                    else {
                        $errorCounts[$t.UpgradeId] = 0
                        $u = $s.Content.upgrade
                        $code = [int]$u.status
                        $name = _UpgradeStatusName $code
                        switch ($code) {
                            2 { $t.Status = 'Success'; $t.Message = $u.message; $t.CompletedAt = _GetSumoUtcNow }
                            { $_ -in 0, 1, 6 } { $t.Message = $name }
                            default {
                                $t.Status = 'Failed'
                                $t.Message = (@($name, $u.message) | Where-Object { $_ }) -join ': '
                                $t.CompletedAt = _GetSumoUtcNow
                            }
                        }
                        Write-Verbose "$(_GetSumoUtcNow) $($t.Name): $name $($u.message)"
                    }
                    _WaitThrottle $ThrottleMs
                }
                $pending = @($batch | Where-Object Status -eq 'InProgress')
                $done = @($batch | Where-Object { $_.Status -in $terminal }).Count
                Write-Progress -Id 3 -ParentId 2 -Activity "batch $($b + 1)" -Status "$done of $($batch.Count) finished" -PercentComplete ([int](100 * $done / $batch.Count))
                if ($pending -and (_GetSumoUtcNow) -ge $deadline) {
                    foreach ($t in $pending) {
                        $t.Status = 'TimedOut'
                        $t.Message = "not finished after $TimeoutMinutes minute(s); last state: $($t.Message)"
                        $t.CompletedAt = _GetSumoUtcNow
                    }
                    $pending = @()
                }
            }
            Write-Progress -Id 3 -Activity "batch $($b + 1)" -Completed
            $batch

            if (-not $ContinueOnBatchFailure -and @($batch | Where-Object { $_.Status -in 'Failed', 'TimedOut', 'Unresponsive' }).Count) {
                if ($b -lt $batchCount - 1) { Write-Warning "batch $($b + 1) had failures; stopping. Use -ContinueOnBatchFailure to carry on." }
                $stop = $true
            }
        }
        Write-Progress -Id 2 -Activity "Upgrading collectors to $version" -Completed
    }
}

# ================================================================ sources on many collectors

<#
    .DESCRIPTION
    Lists the sources on each collector from the pipeline (sumo_mgmt.py -getSources), one flat row per source.

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline.

    .PARAMETER IncludeDefinition
    Add the full source object as a Definition property.

    .PARAMETER ThrottleMs
    Pause between collectors. Default 250.

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'web-*' | Get-CollectorSource | Format-Table

    .OUTPUTS
    PSCustomObject. CollectorId, CollectorName, SourceId, Name, SourceType, Category, Alive (and Definition)
#>
function Get-CollectorSource {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object[]] $Collector,
        [switch] $IncludeDefinition,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin { $first = $true }
    process {
        foreach ($item in $Collector) {
            if (-not $first) { _WaitThrottle $ThrottleMs }
            $first = $false
            $reason = ''
            $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason)
            if (-not $c) { Write-Error -Message "collector $item not found: $reason" -TargetObject $item; continue }
            $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources"
            if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $c; continue }
            foreach ($s in @($r.Content.sources)) {
                if ($null -eq $s) { continue }
                $row = [ordered]@{
                    CollectorId   = $c.id
                    CollectorName = $c.name
                    SourceId      = $s.id
                    Name          = $s.name
                    SourceType    = $s.sourceType
                    Category      = $s.category
                    Alive         = $s.alive
                }
                if ($IncludeDefinition) { $row['Definition'] = $s }
                [pscustomobject]$row
            }
        }
    }
}

<#
    .DESCRIPTION
    Adds one source to each collector from the pipeline (sumo_mgmt.py -addSource). Outputs one result per collector.

    Only collectors whose sources the API can change are used: hosted collectors, and installed collectors
    that are alive with sourceSyncMode UI (cloud managed). Others are reported as Skipped with the reason.
    A collector that already has a source with the same name is Skipped unless -AllowDuplicateName is set.

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline.

    .PARAMETER Body
    The source: an object, hashtable or JSON string, wrapped ({ "source": {...} }) or bare.

    .PARAMETER Path
    A .json file with the source.

    .PARAMETER AllowDuplicateName
    Add the source even if the collector already has a source with that name.

    .PARAMETER ThrottleMs
    Pause between API calls. Default 250.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'web-*' | Add-SourceToCollector -Path ./library/source-hostmetrics.json -WhatIf

    .OUTPUTS
    PSCustomObject. CollectorName, CollectorId, SourceName, SourceId, Status, Message
#>
function Add-SourceToCollector {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Path')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object[]] $Collector,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [switch] $AllowDuplicateName,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
        $sourceName = "$($wrapped.source.name)"
        if (-not $sourceName) { throw 'the source body has no name' }
    }
    process {
        foreach ($item in $Collector) {
            $reason = ''
            $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason)
            if (-not $c) { _NewSourceResult ([pscustomobject]@{ id = "$item" }) $sourceName $null 'NotFound' $reason; continue }
            $why = _GetSourceIneligibleReason $c
            if ($why) { _NewSourceResult $c $sourceName $null 'Skipped' $why; continue }

            if (-not $AllowDuplicateName) {
                $existing = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources"
                _WaitThrottle $ThrottleMs
                if (-not $existing.Ok) { _NewSourceResult $c $sourceName $null 'Failed' $existing.Message; continue }
                $dup = @($existing.Content.sources | Where-Object { $_.name -eq $sourceName }) | Select-Object -First 1
                if ($dup) { _NewSourceResult $c $sourceName $dup.id 'Skipped' 'exists: the collector already has a source with this name'; continue }
            }

            if (-not $PSCmdlet.ShouldProcess("collector $($c.name) ($($c.id))", "add source '$sourceName'")) {
                _NewSourceResult $c $sourceName $null $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }) $(if ($WhatIfPreference) { 'would add source' } else { 'not confirmed' })
                continue
            }
            $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources" -method POST -body $wrapped
            _WaitThrottle $ThrottleMs
            if ($r.Ok) { _NewSourceResult $c $sourceName $r.Content.source.id 'Success' 'added' }
            else { _NewSourceResult $c $sourceName $null 'Failed' $r.Message }
        }
    }
}

<#
    .DESCRIPTION
    Replaces the source(s) called -SourceName on each collector from the pipeline with the given definition
    (sumo_mgmt.py -updateSource). For each match it gets the source's ETag and sends a PUT with If-Match and
    the existing source id. Outputs one result per updated source, NotFound for collectors with no match,
    and Skipped for collectors whose sources the API can't change (see Add-SourceToCollector).

    .PARAMETER Collector
    Collectors (objects or ids) from the pipeline.

    .PARAMETER SourceName
    Name of the source to replace.

    .PARAMETER Match
    Exact (default) or Wildcard (-like, e.g. 'Host_*').

    .PARAMETER Body
    The new source definition: an object, hashtable or JSON string, wrapped or bare.

    .PARAMETER Path
    A .json file with the new source definition.

    .PARAMETER ThrottleMs
    Pause between API calls. Default 250.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    get-collectors -All | Find-Collector -Name 'web-*' | Update-SourceOnCollector -SourceName 'Host_Metrics' -Path ./library/source-hostmetrics.json

    .OUTPUTS
    PSCustomObject. CollectorName, CollectorId, SourceName, SourceId, Status, Message
#>
function Update-SourceOnCollector {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High', DefaultParameterSetName = 'Path')]
    param(
        [Parameter(Mandatory, ValueFromPipeline)][object[]] $Collector,
        [Parameter(Mandatory)][string] $SourceName,
        [ValidateSet('Exact', 'Wildcard')][string] $Match = 'Exact',
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
    }
    process {
        foreach ($item in $Collector) {
            $reason = ''
            $c = _ResolveCollector -session $sumo_session -InputObject $item -reason ([ref]$reason)
            if (-not $c) { _NewSourceResult ([pscustomobject]@{ id = "$item" }) $SourceName $null 'NotFound' $reason; continue }
            $why = _GetSourceIneligibleReason $c
            if ($why) { _NewSourceResult $c $SourceName $null 'Skipped' $why; continue }

            $list = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources"
            _WaitThrottle $ThrottleMs
            if (-not $list.Ok) { _NewSourceResult $c $SourceName $null 'Failed' $list.Message; continue }
            $matched = @($list.Content.sources | Where-Object {
                    if ($Match -eq 'Wildcard') { $_.name -like $SourceName } else { $_.name -eq $SourceName }
                })
            if (-not $matched) { _NewSourceResult $c $SourceName $null 'NotFound' "no source named '$SourceName'"; continue }

            foreach ($s in $matched) {
                if (-not $PSCmdlet.ShouldProcess("source $($s.name) ($($s.id)) on collector $($c.name)", 'replace source definition')) {
                    _NewSourceResult $c $s.name $s.id $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }) $(if ($WhatIfPreference) { 'would update source' } else { 'not confirmed' })
                    continue
                }
                $g = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources/$($s.id)"
                _WaitThrottle $ThrottleMs
                if (-not $g.Ok -or -not $g.ETag) {
                    _NewSourceResult $c $s.name $s.id 'Failed' $(if ($g.Message) { $g.Message } else { 'no ETag returned' }); continue
                }
                $newBody = ConvertTo-Json -InputObject $wrapped -Depth 100 | ConvertFrom-Json -Depth 100
                $newBody.source | Add-Member -NotePropertyName id -NotePropertyValue $s.id -Force
                $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$($c.id)/sources/$($s.id)" -method PUT -body $newBody -etag $g.ETag
                _WaitThrottle $ThrottleMs
                if ($r.Ok) { _NewSourceResult $c $s.name $s.id 'Success' 'updated' }
                else { _NewSourceResult $c $s.name $s.id 'Failed' $r.Message }
            }
        }
    }
}

# ================================================================ collector CRUD

<#
    .DESCRIPTION
    PUT /v1/collectors/{id}: updates a collector. Gets the current ETag first and sends it as If-Match,
    so the update fails (HTTP 412) if the collector changed in the meantime.

    .PARAMETER Id
    Collector id.

    .PARAMETER Body
    The collector: object, hashtable or JSON string, wrapped ({ "collector": {...} }) or bare. Usually a
    collector from get-collectorById with properties changed.

    .PARAMETER Path
    A .json file with the collector.

    .EXAMPLE
    $c = get-collectorById -id 123; $c.category = 'prod/web'; Set-Collector -Id 123 -Body $c

    .OUTPUTS
    PSCustomObject. the updated collector
#>
function Set-Collector {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Body')]
    param(
        [Parameter(Mandatory)] $Id,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root collector
    $wrapped.collector | Add-Member -NotePropertyName id -NotePropertyValue $Id -Force
    if (-not $PSCmdlet.ShouldProcess("collector $Id", 'update')) { return }
    $current = _GetSumoV1WithEtag -session $sumo_session -path "collectors/$Id" -key collector
    $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$Id" -method PUT -body $wrapped -etag $current.ETag
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $Id; return }
    return $r.Content.collector
}

<#
    .DESCRIPTION
    DELETE /v1/collectors/{id}. Accepts collector objects from the pipeline and outputs one result per collector.

    .PARAMETER Id
    Collector id.

    .PARAMETER Name
    Optional, shown in the confirmation prompt and the result. Bound from piped collectors.

    .PARAMETER ThrottleMs
    Pause between deletes. Default 250.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    Remove-Collector -Id 123

    .EXAMPLE
    get-offlineCollectors -All -AliveBeforeDays 30 | Find-Collector -Name 'tmp-*' | Remove-Collector

    .OUTPUTS
    PSCustomObject. Name, Id, Status, Message
#>
function Remove-Collector {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)][Alias('CollectorId')] $Id,
        [Parameter(ValueFromPipelineByPropertyName)][string] $Name,
        [ValidateRange(0, 60000)][int] $ThrottleMs = 250,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
        $first = $true
    }
    process {
        $label = if ($Name) { "collector $Name ($Id)" } else { "collector $Id" }
        if (-not $PSCmdlet.ShouldProcess($label, 'delete')) {
            [pscustomobject]@{ Name = $Name; Id = $Id; Status = $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }); Message = $(if ($WhatIfPreference) { 'would delete' } else { 'not confirmed' }) }
            return
        }
        if (-not $first) { _WaitThrottle $ThrottleMs }
        $first = $false
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$Id" -method DELETE
        [pscustomobject]@{
            Name    = $Name
            Id      = $Id
            Status  = if ($r.Ok) { 'Success' } elseif ($r.StatusCode -eq 404) { 'NotFound' } else { 'Failed' }
            Message = if ($r.Ok) { 'deleted' } else { $r.Message }
        }
    }
}

<#
    .DESCRIPTION
    DELETE /v1/collectors/offline: deletes EVERY installed collector that has been offline for more than
    -AliveBeforeDays days (sumo_mgmt.py -deleteOfflineCollectors). This is account wide; it can't be
    narrowed by name or any other filter. To delete only some offline collectors use:
    get-offlineCollectors -All -AliveBeforeDays 30 | Find-Collector -Name 'tmp-*' | Remove-Collector

    The matching collectors are listed first; the confirmation prompt shows how many there are. The API
    deletes whatever matches when the DELETE runs, which can differ slightly from the list.

    .PARAMETER AliveBeforeDays
    1-100.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    Remove-OfflineCollectors -AliveBeforeDays 30 -WhatIf

    .OUTPUTS
    PSCustomObject. Name, Id, LastSeenAlive, Status, Message for each collector that was listed.
#>
function Remove-OfflineCollectors {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'deletes a set of collectors in one API call; matches get-offlineCollectors')]
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory)][ValidateRange(1, 100)][int] $AliveBeforeDays,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
    $offline = @(get-offlineCollectors -All -AliveBeforeDays $AliveBeforeDays -sumo_session $sumo_session)
    foreach ($c in $offline) { Write-Verbose "offline more than $AliveBeforeDays days: $($c.name) ($($c.id))" }
    if (-not $offline) { Write-Verbose "no collectors offline for more than $AliveBeforeDays days"; return }

    $toResult = {
        param($c, $status, $message)
        [pscustomobject]@{
            Name          = $c.name
            Id            = $c.id
            LastSeenAlive = if ($c.lastSeenAlive) { [DateTimeOffset]::FromUnixTimeMilliseconds([long]$c.lastSeenAlive).UtcDateTime } else { $null }
            Status        = $status
            Message       = $message
        }
    }
    if (-not $PSCmdlet.ShouldProcess("$($offline.Count) collector(s) offline for more than $AliveBeforeDays days (whole account)", 'delete')) {
        foreach ($c in $offline) { & $toResult $c $(if ($WhatIfPreference) { 'WhatIf' } else { 'Skipped' }) $(if ($WhatIfPreference) { 'would delete' } else { 'not confirmed' }) }
        return
    }
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors/offline' -method DELETE -params @{ aliveBeforeDays = $AliveBeforeDays }
    foreach ($c in $offline) { & $toResult $c $(if ($r.Ok) { 'Success' } else { 'Failed' }) $(if ($r.Ok) { 'deleted' } else { $r.Message }) }
}

<#
    .DESCRIPTION
    POST /v1/collectors: creates a hosted collector.

    .PARAMETER Name
    Collector name. Ignored if -Body or -Path is given.

    .PARAMETER Category
    Optional default source category.

    .PARAMETER Description
    Optional description.

    .PARAMETER Body
    A full collector definition (object, hashtable or JSON), wrapped or bare.

    .PARAMETER Path
    A .json file with the collector definition.

    .EXAMPLE
    New-HostedCollector -Name 'my-hosted' -Category 'prod/app'

    .OUTPUTS
    PSCustomObject. the new collector
#>
function New-HostedCollector {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Name')]
    param(
        [Parameter(Mandatory, ParameterSetName = 'Name')][string] $Name,
        [Parameter(ParameterSetName = 'Name')][string] $Category,
        [Parameter(ParameterSetName = 'Name')][string] $Description,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    if ($PSCmdlet.ParameterSetName -eq 'Name') {
        $Body = @{ name = $Name }
        if ($Category) { $Body['category'] = $Category }
        if ($Description) { $Body['description'] = $Description }
    }
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root collector
    $wrapped.collector | Add-Member -NotePropertyName collectorType -NotePropertyValue 'Hosted' -Force
    if (-not $PSCmdlet.ShouldProcess("hosted collector $($wrapped.collector.name)", 'create')) { return }
    $r = _InvokeSumoV1 -session $sumo_session -path 'collectors' -method POST -body $wrapped
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)"; return }
    return $r.Content.collector
}
