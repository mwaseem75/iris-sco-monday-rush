# the WhatsApp setup check as a readable list. Needs the stack running. It never shows a secret
. "$PSScriptRoot\common.ps1"

$check = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/whatsapp/check" -Headers $AuthHeader -TimeoutSec 60
Write-Host "WhatsApp setup check, mode: $($check.mode)"
Write-Host $check.modeNote
Write-Host ''
foreach ($item in $check.checks) {
    $mark = if ($item.ok) { 'ok  ' } else { 'TODO' }
    $only = if ($item.liveOnly) { ' (live only)' } else { '' }
    Write-Host "$mark  $($item.name)$only"
    if ($item.detail) { Write-Host "      $($item.detail)" }
    if ($item.fix) { Write-Host "      fix: $($item.fix)" }
}
Write-Host ''
Write-Host $check.summary
