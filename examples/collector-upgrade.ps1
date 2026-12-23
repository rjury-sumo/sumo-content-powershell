# Upgrade installed collectors to the latest version: canary batch first, then the rest, with a CSV audit trail.
# Run after: $sumo_session = new-ContentSession -endpoint au   (or dot source / Import-Module the module first)
#   ./examples/collector-upgrade.ps1 -CanaryName 'canary-*' -WhatIf
param(
    [string] $CanaryName = 'canary-*',   # collectors to upgrade first
    [string] $ToVersion = 'latest',
    [int] $BatchSize = 10,
    [string] $OutFile = "./collector-upgrade-$(Get-Date -Format yyyyMMdd-HHmmss).csv",
    [switch] $WhatIf
)
$ErrorActionPreference = 'Stop'

# 1. where are we now
Write-Output 'current versions:'
Get-CollectorVersionReport -Summary | Format-Table | Out-String | Write-Output

$version = if ($ToVersion -eq 'latest') { Get-CollectorLatestVersion } else { $ToVersion }
$upgradable = @(Get-UpgradableCollector -ToVersion $version)
Write-Output "$($upgradable.Count) collector(s) can be upgraded to $version"
if (-not $upgradable) { return }

# 2. canary batch
$canary = @($upgradable | Find-Collector -Name $CanaryName)
$rest = @($upgradable | Where-Object { $_.id -notin $canary.id })
$results = [System.Collections.Generic.List[object]]::new()

if ($canary) {
    Write-Output "canary: $($canary.Count) collector(s) matching '$CanaryName'"
    $canaryResults = @($canary | Invoke-CollectorUpgrade -ToVersion $version -BatchSize $BatchSize -Force -WhatIf:$WhatIf)
    $results.AddRange([object[]]$canaryResults)
    $bad = @($canaryResults | Where-Object Status -in 'Failed', 'TimedOut', 'Unresponsive')
    if ($bad) {
        $results | Export-Csv -Path $OutFile -NoTypeInformation
        $bad | Format-Table Name, Id, Status, Message | Out-String | Write-Output
        throw "canary batch had $($bad.Count) failure(s); stopping. Results: $OutFile"
    }
}

# 3. everything else
if ($rest) {
    $results.AddRange([object[]]@($rest | Invoke-CollectorUpgrade -ToVersion $version -BatchSize $BatchSize -Force -WhatIf:$WhatIf))
}

# 4. audit trail and summary
$results | Export-Csv -Path $OutFile -NoTypeInformation
$results | Group-Object Status | Select-Object Name, Count | Format-Table | Out-String | Write-Output
Write-Output "results: $OutFile"
