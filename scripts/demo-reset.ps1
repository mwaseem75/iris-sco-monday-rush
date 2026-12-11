# put a shared demo back to the default settings with no decisions. run it where the containers run
. "$PSScriptRoot\common.ps1"

Invoke-IrisStep 'Demo reset' @('set sc=##class(MondayRush.Demo).Reset()') | Out-Null

function Get-App { param([string]$Path) Invoke-RestMethod -Uri "$BaseUrl/monday-rush/$Path" -Headers $AuthHeader -TimeoutSec 120 }

# trust nothing: read the state back the way the page does
$settings = Get-App 'settings'
$actions = Get-App 'actions'
$weather = Get-App 'weather/latest'
$holds = Get-App 'holds'
$changes = Get-App 'changes'
$decided = @($actions.actions | Where-Object { $_.decision.state -ne 'undecided' }).Count + @($actions.hidden | Where-Object { $_ }).Count
$problems = @(
    if ($settings.asOf -ne '2026-12-11' -or $settings.minDays -ne 21 -or $settings.mode -ne 'riskAdjusted') { "settings are $($settings.asOf), $($settings.minDays), $($settings.mode)" }
    if ($decided -ne 0) { "$decided decisions are left" }
    if ($weather.mode -ne 'replay' -or $weather.stormLocation) { "weather mode is $($weather.mode)" }
    if ($holds.count -ne 0) { "$($holds.count) lots are still on hold" }
    if ($changes.hasSnapshot) { 'a reviewed snapshot is left' }
    if ($weather.replaySource -ne 'recorded') { "replay plays the $($weather.replaySource) weather, not the recorded week" }
)
if ($problems.Count) { Write-Host "DEMO RESET FAILED: $($problems -join '; ')"; exit 1 }
Write-Host "Demo reset done: asOf $($settings.asOf), minDays $($settings.minDays), $($settings.mode), recorded replay weather, $(@($actions.actions).Count) actions, no decisions, no holds, no snapshots"
exit 0
