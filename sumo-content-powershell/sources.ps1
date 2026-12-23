<#
    .DESCRIPTION
    get /collectors/[collectorId]/sources

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .PARAMETER id
    Collector id.

    .PARAMETER Download
    Return the sources in local configuration (JSON file) format: { "api.version": "v1", "sources": [...] },
    as used by installed collectors with sourceSyncMode Json.

    .EXAMPLE
    get-sources -id 123 -Download | ConvertTo-Json -Depth 100 | Out-File ./sources.json

    .OUTPUTS
    PSCustomObject.
#>
function get-sources {
    [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'existing public name, kept for compatibility')]
    [CmdletBinding()]
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)] $id,
        [parameter()][switch] $Download
    )
    if ($Download) {
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$id/sources" -params @{ download = 'true' }
        if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $id; return }
        return $r.Content
    }
    return (invoke-sumo -path "collectors/$id/sources" -session $sumo_session -v $v )
}



<#
    .DESCRIPTION
    get /collectors/[collectorId]/sources/[sourceId]

    .PARAMETER sumo_session
    Specify a session, defaults to $sumo_session

    .OUTPUTS
    PSCustomObject.
#>
function get-sourceById {
    Param(
        [parameter()][SumoAPISession]$sumo_session = $sumo_session,
        [parameter()][string] $v = "v1",
        [parameter(Mandatory = $true)] $id,
        [parameter(Mandatory = $true)] $sourceid


    )
    return (invoke-sumo -path "collectors/$id/sources/$sourceid" -session $sumo_session -v $v )
}

<#
    .DESCRIPTION
    POST /v1/collectors/{collectorId}/sources: adds one source to a collector.
    To add a source to many collectors, see Add-SourceToCollector.

    .PARAMETER CollectorId
    Collector id.

    .PARAMETER Body
    The source: an object, hashtable or JSON string, wrapped ({ "source": {...} }) or bare.

    .PARAMETER Path
    A .json file with the source.

    .EXAMPLE
    New-Source -CollectorId 123 -Body @{ sourceType = 'HTTP'; name = 'my-http'; category = 'prod/app' }

    .EXAMPLE
    New-Source -CollectorId 123 -Path ./library/source-hostmetrics.json

    .OUTPUTS
    PSCustomObject. the new source
#>
function New-Source {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Body')]
    param(
        [Parameter(Mandatory)] $CollectorId,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
    if (-not $PSCmdlet.ShouldProcess("collector $CollectorId", "add source '$($wrapped.source.name)'")) { return }
    $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$CollectorId/sources" -method POST -body $wrapped
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $CollectorId; return }
    return $r.Content.source
}

<#
    .DESCRIPTION
    PUT /v1/collectors/{collectorId}/sources/{sourceId}: replaces a source definition.
    Gets the source's current ETag first and sends it as If-Match, so the update fails (HTTP 412) if the
    source changed in the meantime. The body's id is set to -SourceId, as the API requires.
    To update a source on many collectors, see Update-SourceOnCollector.

    .PARAMETER CollectorId
    Collector id.

    .PARAMETER SourceId
    Source id.

    .PARAMETER Body
    The full source definition: an object, hashtable or JSON string, wrapped or bare. Usually the output
    of get-sourceById with properties changed.

    .PARAMETER Path
    A .json file with the source definition.

    .EXAMPLE
    $s = get-sourceById -id 123 -sourceid 456; $s.category = 'prod/new'; Set-Source -CollectorId 123 -SourceId 456 -Body $s

    .OUTPUTS
    PSCustomObject. the updated source
#>
function Set-Source {
    [CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Body')]
    param(
        [Parameter(Mandatory)] $CollectorId,
        [Parameter(Mandatory)] $SourceId,
        [Parameter(Mandatory, ParameterSetName = 'Body')] $Body,
        [Parameter(Mandatory, ParameterSetName = 'Path')][string] $Path,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    $wrapped = _ConvertToSumoBody -InputObject $Body -Path $Path -Root source
    $wrapped.source | Add-Member -NotePropertyName id -NotePropertyValue $SourceId -Force
    if (-not $PSCmdlet.ShouldProcess("source $SourceId on collector $CollectorId", 'update')) { return }
    $current = _GetSumoV1WithEtag -session $sumo_session -path "collectors/$CollectorId/sources/$SourceId" -key source
    $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$CollectorId/sources/$SourceId" -method PUT -body $wrapped -etag $current.ETag
    if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $SourceId; return }
    return $r.Content.source
}

<#
    .DESCRIPTION
    DELETE /v1/collectors/{collectorId}/sources/{sourceId}.

    .PARAMETER CollectorId
    Collector id. Bound from Get-CollectorSource output in the pipeline.

    .PARAMETER SourceId
    Source id. Bound from Get-CollectorSource output in the pipeline.

    .PARAMETER Force
    Don't ask for confirmation.

    .EXAMPLE
    Remove-Source -CollectorId 123 -SourceId 456

    .EXAMPLE
    get-collectorByName -Name test | Get-CollectorSource | Where-Object Name -like 'tmp-*' | Remove-Source

    .OUTPUTS
    None. Writes an error if the delete fails.
#>
function Remove-Source {
    [CmdletBinding(SupportsShouldProcess, ConfirmImpact = 'High')]
    param(
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)] $CollectorId,
        [Parameter(Mandatory, ValueFromPipelineByPropertyName)] $SourceId,
        [switch] $Force,
        [SumoAPISession] $sumo_session = $sumo_session
    )
    begin {
        if ($Force -and -not $PSBoundParameters.ContainsKey('Confirm')) { $ConfirmPreference = 'None' }
    }
    process {
        if (-not $PSCmdlet.ShouldProcess("source $SourceId on collector $CollectorId", 'delete')) { return }
        $r = _InvokeSumoV1 -session $sumo_session -path "collectors/$CollectorId/sources/$SourceId" -method DELETE
        if (-not $r.Ok) { Write-Error -Message $r.Message -ErrorId "SumoApi.$($r.StatusCode)" -TargetObject $SourceId }
    }
}
