# loads dashboards\monday-rush.json into this stack's Workbench.
#   -Force replaces tiles you added yourself
param([switch]$Force)
. "$PSScriptRoot\common.ps1"

function Write-Skip { param([string]$Why)
    Write-Host "       Workbench dashboard SKIPPED: $Why"
    Write-Host '       The Monday page at /monday-rush/ shows the same numbers.'
    exit 0
}

# only our own container: another Workbench on the same port may point at a different SCO
$ErrorActionPreference = 'Continue'
$id = & docker compose --project-directory $Root -f "$Root\docker-compose.yml" --profile workbench ps -q --status running workbench
$ErrorActionPreference = 'Stop'
if (-not $id) { Write-Skip 'this stack has no running Workbench (install with -Workbench to add it)' }
$address = (docker port @($id)[0] 3000 | Select-Object -First 1) -replace '^.*:', ''
$base = "http://localhost:$address"

$config = $null
for ($try = 0; $try -lt 30 -and -not $config; $try++) {
    try { $config = Invoke-RestMethod -Uri "$base/config.json" -TimeoutSec 10 } catch { Start-Sleep -Seconds 3 }
}
if (-not $config) { Write-Skip "no answer from $base" }
$auth = @{ Authorization = "Bearer $($config.apiToken)" }

try {
    $now = Invoke-RestMethod -Uri "$base/api/dashboard/layout" -Headers $auth -TimeoutSec 60
    $others = @($now.config.tiles | Where-Object { $_ -and $_.id -notlike 'mr-*' })
    if ($others.Count -and -not $Force) { Write-Skip "it already has $($others.Count) tile(s) of your own; use scripts\dashboard.ps1 -Force to replace them" }

    $body = [IO.File]::ReadAllBytes("$Root\dashboards\monday-rush.json")
    Invoke-RestMethod -Method Put -Uri "$base/api/dashboard/layout" -Headers $auth -ContentType 'application/json' -Body $body -TimeoutSec 60 | Out-Null

    # a tile that saves can still have no data, so ask for each one
    $tiles = @((Invoke-RestMethod -Uri "$base/api/dashboard/layout" -Headers $auth -TimeoutSec 60).config.tiles)
    $empty = @()
    foreach ($tile in $tiles) {
        # a table tile reads rows from SCO's data API, not a KPI
        if ($tile.kind -eq 'table') { Write-Host "       $($tile.title): table of $($tile.selection.table)"; continue }
        $ask = @{ source = 'kpi'; kpi = $tile.selection.kpi }
        if ($tile.selection.expandDimension) { $ask.expandDimension = $tile.selection.expandDimension }
        try {
            $data = Invoke-RestMethod -Method Post -Uri "$base/api/dashboard/chart-data" -Headers $auth -ContentType 'application/json' -Body ($ask | ConvertTo-Json -Compress) -TimeoutSec 120
            $values = @($data.series | ForEach-Object { $_.data })
            Write-Host "       $($tile.title): $($values.Count) value(s), first $($values[0])"
            if (-not $values.Count) { $empty += $tile.title }
        } catch { $empty += $tile.title }
    }
} catch {
    Write-Skip "the Workbench refused a request: $($_.Exception.Message)"
}
if ($empty.Count) { Write-Host "       WARNING: no data for $($empty -join ', ')" }
Write-Host "       Workbench dashboard loaded ($($tiles.Count) tiles): $base/workbench?view=dashboard"
exit 0
