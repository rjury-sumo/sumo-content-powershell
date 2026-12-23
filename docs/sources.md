# sources

Functions for the sources on one collector. To list, add or update sources on many collectors at once
(`Get-CollectorSource`, `Add-SourceToCollector`, `Update-SourceOnCollector`) see [collectors.md](collectors.md#sources-on-many-collectors).

- `-id` / `-CollectorId` is the collector id
- `-sourceid` / `-SourceId` is the source id

Sources can only be changed through the API on hosted collectors and on installed collectors that are
cloud managed (`sourceSyncMode` UI). Installed collectors set up with local JSON files take their sources
from those files.

## get-sources

gets all sources for a given collector id

```powershell
$sources = get-sources -id $collector.id | where {$_.name -match $sourcesMatch}
```

`-Download` returns them in local configuration file format (`{ "api.version": "v1", "sources": [...] }`):

```powershell
get-sources -id 123 -Download | ConvertTo-Json -Depth 100 | Out-File ./sources.json
```

## get-sourcebyid

returns a single source by id and collector id

```powershell
get-sourcebyid -sourceid 179089716 -id 110238720
```

## New-Source

Adds a source. `-Body` takes an object, hashtable or JSON string, bare or wrapped as `{ "source": {...} }`;
`-Path` takes a .json file.

```powershell
New-Source -CollectorId 123 -Body @{ sourceType = 'HTTP'; name = 'my-http'; category = 'prod/app' }
New-Source -CollectorId 123 -Path ./library/source-hostmetrics.json
```

## Set-Source

Replaces a source definition. It first gets the source's ETag and sends it back as `If-Match`, so if
someone else changed the source in the meantime the update fails (HTTP 412) instead of overwriting their
change. The body's `id` is set to `-SourceId`.

```powershell
$s = get-sourcebyid -id 123 -sourceid 456
$s.category = 'prod/new'
Set-Source -CollectorId 123 -SourceId 456 -Body $s
```

## Remove-Source

Asks for confirmation unless `-Force` is given. Takes `Get-CollectorSource` output from the pipeline.

```powershell
Remove-Source -CollectorId 123 -SourceId 456
get-collectorByName -Name test | Get-CollectorSource | Where-Object Name -like 'tmp-*' | Remove-Source -WhatIf
```
