# add or repair the weather production items, SSL config and replay series. fine to re-run,
# e.g. after an SCO upgrade reloads its production class and drops our items
param([switch]$SkipCopy)
. "$PSScriptRoot\common.ps1"

if (-not $SkipCopy) { Copy-AppSource }
Invoke-IrisStep 'Weather setup' @('set sc=##class(MondayRush.Setup).Weather()') | Out-Null
Write-Host 'Weather feed is set up'
exit 0
