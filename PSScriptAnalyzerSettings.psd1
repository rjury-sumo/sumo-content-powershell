# PSScriptAnalyzer settings shared by VS Code (see .vscode/settings.json), CI and local runs:
#   Invoke-ScriptAnalyzer -Path ./sumo-content-powershell/_core.ps1 -Settings ./PSScriptAnalyzerSettings.psd1
# CI fails on Error severity only for now. Warnings are reported but not yet enforced; see
# docs/dev/best-practice-improvements.md for the backlog (ShouldProcess, plural nouns, ...).
@{
    Severity     = @('Error', 'Warning', 'Information')

    ExcludeRules = @(
        # The module is PowerShell 7+ only (CompatiblePSEditions = Core), which reads UTF-8 without a BOM.
        # This rule only matters for Windows PowerShell 5.1.
        'PSUseBOMForUnicodeEncodedFile'
    )
}
