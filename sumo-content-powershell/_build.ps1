<#
    .SYNOPSIS
    Builds the sumologic-content module: combines the source .ps1 files into sumologic-content.psm1
    and updates FunctionsToExport (and optionally ModuleVersion) in sumologic-content.psd1.

    .DESCRIPTION
    - _core.ps1 is added first, then every other *.ps1 in this folder in name order. Files whose name
      starts with '_' (this script, _core.ps1) are not added as ordinary source files. Empty files are skipped.
    - Function names are read with the PowerShell parser (not a regex), so every top-level function is
      found however its parameters are written.
    - Functions whose name starts with '_' are private: they are included in the psm1, so other module
      functions can call them, but they are not exported.
    - The build fails if two source files define the same function, because the later one would
      silently replace the earlier one.
    - The version is NOT changed unless -Bump or -Version is given. Change it only when making a release.
    - After writing, it checks the psm1 for syntax errors, runs Test-ModuleManifest, and imports the
      module in a separate pwsh process to confirm what is exported.

    .PARAMETER Bump
    None (default), Patch, Minor or Major. Increments ModuleVersion following Semantic Versioning
    (Minor resets patch to 0; Major resets minor and patch to 0).

    .PARAMETER Version
    Set an explicit ModuleVersion, e.g. 1.1.0. Cannot be used with -Bump.

    .PARAMETER SkipImportTest
    Don't import the built module in a child pwsh process after building.

    .EXAMPLE
    ./_build.ps1
    Regenerate the psm1 and the export list. The version is unchanged.

    .EXAMPLE
    ./_build.ps1 -Bump Minor
    Release build: 1.0.16 -> 1.1.0.

    .EXAMPLE
    ./_build.ps1 -WhatIf
    Show what would be written without changing any files.
#>
[Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSAvoidUsingWriteHost', '', Justification = 'interactive build script: the summary line is for the person running it')]
[CmdletBinding(SupportsShouldProcess, DefaultParameterSetName = 'Bump')]
param(
    [Parameter(ParameterSetName = 'Bump')]
    [ValidateSet('None', 'Patch', 'Minor', 'Major')]
    [string] $Bump = 'None',

    [Parameter(Mandatory, ParameterSetName = 'Version')]
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string] $Version,

    [switch] $SkipImportTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$moduleName = 'sumologic-content'
$srcDir = $PSScriptRoot
$psm1Path = Join-Path $srcDir "$moduleName.psm1"
$psd1Path = Join-Path $srcDir "$moduleName.psd1"
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# ---------------------------------------------------------------- source files
$coreFile = Get-Item (Join-Path $srcDir '_core.ps1')
$otherFiles = Get-ChildItem -Path $srcDir -Filter '*.ps1' -File |
    Where-Object { -not $_.Name.StartsWith('_') } |
    Sort-Object Name
$sourceFiles = @($coreFile) + @($otherFiles)

# ---------------------------------------------------------------- parse, collect functions
$functionSource = @{}   # name -> file that defines it (for duplicate detection)
$publicFunctions = [System.Collections.Generic.List[string]]::new()
$privateFunctions = [System.Collections.Generic.List[string]]::new()
$sections = [System.Collections.Generic.List[string]]::new()

foreach ($file in $sourceFiles) {
    $text = [System.IO.File]::ReadAllText($file.FullName)
    if ([string]::IsNullOrWhiteSpace($text)) {
        Write-Verbose "skipping empty file $($file.Name)"
        continue
    }

    $tokens = $null; $parseErrors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseInput($text, $file.FullName, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors) {
        $parseErrors | ForEach-Object { Write-Warning "$($file.Name):$($_.Extent.StartLineNumber) $($_.Message)" }
        throw "syntax errors in $($file.Name); build stopped"
    }

    # top-level functions only ($false = don't search inside nested script blocks, e.g. functions within functions)
    $functions = $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $false)
    foreach ($fn in $functions) {
        $name = $fn.Name
        if ($functionSource.ContainsKey($name)) {
            throw "function '$name' is defined in both $($functionSource[$name]) and $($file.Name)"
        }
        $functionSource[$name] = $file.Name
        if ($name.StartsWith('_')) { $privateFunctions.Add($name) } else { $publicFunctions.Add($name) }
    }

    $sections.Add("#region $($file.Name)`n$($text.TrimEnd())`n#endregion $($file.Name)")
}

$publicFunctions = @($publicFunctions | Sort-Object -Unique)
Write-Verbose "public functions: $($publicFunctions.Count); private functions: $($privateFunctions.Count)"

# ---------------------------------------------------------------- psm1
$header = @"
# ---------------------------------------------------------------------------------------------
# GENERATED FILE - do not edit. Edit the .ps1 files in this folder and run ./_build.ps1
# ---------------------------------------------------------------------------------------------
"@
$exportList = ($publicFunctions | ForEach-Object { "    '$_'" }) -join "`n"
$footer = "Export-ModuleMember -Function @(`n$exportList`n)"

$psm1Content = (@($header) + $sections + @($footer)) -join "`n`n"
$psm1Content += "`n"

# ---------------------------------------------------------------- psd1
$manifestText = [System.IO.File]::ReadAllText($psd1Path)
$currentVersion = [version](Import-PowerShellDataFile -Path $psd1Path).ModuleVersion

$newVersion = switch ($PSCmdlet.ParameterSetName) {
    'Version' { [version]$Version }
    default {
        switch ($Bump) {
            'Major' { [version]::new($currentVersion.Major + 1, 0, 0) }
            'Minor' { [version]::new($currentVersion.Major, $currentVersion.Minor + 1, 0) }
            'Patch' { [version]::new($currentVersion.Major, $currentVersion.Minor, $currentVersion.Build + 1) }
            default { $currentVersion }
        }
    }
}

$versionPattern = "(?m)^(\s*ModuleVersion\s*=\s*)'[^']*'"
$exportsPattern = '(?ms)^(\s*)FunctionsToExport\s*=\s*@\(.*?\)'
foreach ($p in $versionPattern, $exportsPattern) {
    if ($manifestText -notmatch $p) { throw "could not find the line matching $p in $psd1Path" }
}

$manifestText = [regex]::Replace($manifestText, $versionPattern, { param($m) "$($m.Groups[1].Value)'$newVersion'" }, 1)
$manifestExports = ($publicFunctions | ForEach-Object { "    '$_'" }) -join "`n"
$manifestText = [regex]::Replace($manifestText, $exportsPattern, { param($m) "$($m.Groups[1].Value)FunctionsToExport = @(`n$manifestExports`n)" }, 1)
$manifestText = $manifestText.TrimEnd() + "`n"

# ---------------------------------------------------------------- write
if ($PSCmdlet.ShouldProcess($psm1Path, "write $($sections.Count) source files, export $($publicFunctions.Count) functions")) {
    [System.IO.File]::WriteAllText($psm1Path, $psm1Content, $utf8NoBom)
}
if ($PSCmdlet.ShouldProcess($psd1Path, "set ModuleVersion $currentVersion -> $newVersion and update FunctionsToExport")) {
    [System.IO.File]::WriteAllText($psd1Path, $manifestText, $utf8NoBom)
}
if ($WhatIfPreference) { return }

# ---------------------------------------------------------------- verify
$tokens = $null; $parseErrors = $null
[void][System.Management.Automation.Language.Parser]::ParseFile($psm1Path, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors) { throw "generated $psm1Path has syntax errors: $($parseErrors[0].Message)" }

$null = Test-ModuleManifest -Path $psd1Path

if (-not $SkipImportTest) {
    # import in a clean process so the build session isn't affected and stale copies can't hide problems
    $check = "`$m = Import-Module '$psd1Path' -PassThru -Force -DisableNameChecking -ErrorAction Stop; `$m.ExportedFunctions.Keys | Sort-Object"
    $exported = @(pwsh -NoProfile -NonInteractive -Command $check)
    if ($LASTEXITCODE -ne 0) { throw "importing the built module failed:`n$($exported -join "`n")" }

    $missing = @($publicFunctions | Where-Object { $_ -notin $exported })
    $leaked = @($exported | Where-Object { $_.StartsWith('_') })
    if ($missing) { throw "functions not exported after import: $($missing -join ', ')" }
    if ($leaked) { throw "private functions exported: $($leaked -join ', ')" }
}

Write-Host "built $moduleName $newVersion : $($publicFunctions.Count) exported functions, $($privateFunctions.Count) private, from $($sections.Count) files"
if ($newVersion -ne $currentVersion) {
    Write-Host "version changed $currentVersion -> $newVersion : update CHANGELOG.md (rename '## UNRELEASED') and PSData.ReleaseNotes before publishing"
}
