# checks the Monday page and every call it makes: status 200 and the fields the page reads
. "$PSScriptRoot\common.ps1"

$script:failures = 0
function Report { param([bool]$Ok, [string]$What, [string]$Detail)
    if (-not $Ok) { $script:failures++ }
    Write-Host ("{0}  {1}{2}" -f $(if ($Ok) { 'ok  ' } else { 'FAIL' }), $What, $(if ($Detail) { "  ($Detail)" }))
}

function Get-Answer { param([string]$Path)
    return Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/monday-rush/$Path" -Headers $AuthHeader -TimeoutSec 120
}

# name.name walks objects; name[] takes the first row of a list
function Test-Field { param($Value, [string[]]$Parts)
    if ($Parts.Count -eq 0) { return $true }
    $name = $Parts[0] -replace '\[\]$', ''
    if ($null -eq $Value -or $Value.PSObject.Properties.Name -notcontains $name) { return $false }
    $next = $Value.$name
    if ($Parts[0].EndsWith('[]')) {
        if (@($next).Count -eq 0) { return $false }
        $next = @($next)[0]
    }
    return Test-Field $next @($Parts | Select-Object -Skip 1)
}

# a browser only shows its login box when the 401 carries a challenge, and IRIS' own web server
# sends none, so the image adds it (docker/httpd-local.conf)
$challenge = ''
try { Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/monday-rush/" -TimeoutSec 30 | Out-Null; $status = 200 }
catch { $status = [int]$_.Exception.Response.StatusCode; $challenge = "$($_.Exception.Response.Headers['WWW-Authenticate'])" }
Report ($status -eq 401 -and $challenge -match '^Basic') 'GET /monday-rush/ without a login asks for one' '401 and a Basic challenge'

foreach ($file in @(@('', 'text/html', 'Monday Rush'), @('web/app.css', 'text/css', 'prefers-color-scheme'), @('web/app.js', 'javascript', 'kpis/summary'), @('web/selfcheck.js', 'javascript', 'selfcheck.json'), @('selfcheck', 'text/html', 'selfcheck.js'), @('api-docs', 'text/html', 'swagger-ui-bundle.js'), @('web/api-docs.js', 'javascript', 'openapi.yaml'), @('web/swagger-ui/swagger-ui-bundle.js', 'javascript', 'SwaggerUIBundle'), @('web/swagger-ui/swagger-ui.css', 'text/css', 'swagger-ui'), @('openapi.yaml', 'yaml', 'openapi: 3.0'), @('web/app.js', 'javascript', 'placeHold'), @('web/app.js', 'javascript', 'releaseHold'), @('web/app.js', 'javascript', 'runWhatIf'), @('web/app.css', 'text/css', '.banner'), @('', 'text/html', 'hold-banner'), @('', 'text/html', 'hold-text'), @('', 'text/html', 'hold-list'), @('', 'text/html', 'hold-release-all'), @('', 'text/html', 'id="slack"'), @('', 'text/html', 'id="whatif"'), @('', 'text/html', 'whatif-result'), @('', 'text/html', 'slack-summary'), @('', 'text/html', 'id="expiring"'), @('', 'text/html', 'hold-form'), @('', 'text/html', 'id="tour-start"'), @('', 'text/html', 'id="print-sheet-button"'), @('', 'text/html', 'id="print-sheet"'), @('', 'text/html', 'id="mark-reviewed"'), @('', 'text/html', 'changes-body'), @('web/app.js', 'javascript', 'TOUR_STEPS'), @('web/app.js', 'javascript', 'tour=1'), @('', 'text/html', 'id="orders"'), @('', 'text/html', 'orders-filters'), @('', 'text/html', 'orders-note'), @('web/app.js', 'javascript', 'loadOrders'), @('web/app.js', 'javascript', 'noteVerdictChanges'), @('web/app.css', 'text/css', '#orders-scroll'), @('web/app.js', 'javascript', 'writeSheet'), @('web/app.js', 'javascript', 'showChanges'), @('web/app.css', 'text/css', '@media print'), @('web/app.css', 'text/css', 'tour-card'))) {
    try {
        $reply = Get-Answer $file[0]
        # a type PowerShell does not know as text (yaml) comes back as bytes
        $text = if ($reply.Content -is [byte[]]) { [Text.Encoding]::UTF8.GetString($reply.Content) } else { $reply.Content }
        Report ($reply.StatusCode -eq 200 -and $reply.Headers['Content-Type'] -match $file[1] -and $text.Contains($file[2])) "GET /monday-rush/$($file[0])" "$($reply.StatusCode)"
    } catch { Report $false "GET /monday-rush/$($file[0])" $_.Exception.Message }
}

$calls = [ordered]@{
    'settings' = 'asOf minDays mode'
    'selfcheck.json' = 'status passed failed seconds limitSeconds checks[].name checks[].result checks[].detail'
    'readiness' = 'asOf minDays mode totals.buildablePct totals.buildableBaskets totals.plannedBaskets totals.shortfallBaskets totals.revenueAtRisk supplierLatenessEffect.difference baskets[].name baskets[].planned baskets[].buildable baskets[].buildablePct baskets[].revenueAtRisk baskets[].limitingParts suppliers[].supplierId suppliers[].delayUsedDays suppliers[].reliability suppliers[].p90DaysLate suppliers[].explanation suppliers[].overdueShipments suppliers[].revenueLostIfNeverArrive parts[].part parts[].name parts[].humidityRisk'
    'kpis/summary' = 'minDays lateSalesOrders.count lateSalesOrders.pct lateSalesOrders.totalOrders lateSalesOrders.deliveredLate lateSalesOrders.openOverdue expiry.expiring.pct expiry.expired.pct expiry.expired.quantity suppliers.list[].supplierId suppliers.list[].onTimeVsRequested.pct suppliers.list[].lateVsRequested.pct suppliers.list[].lateVsCommitted.pct revenue.byProduct[].name revenue.byProduct[].revenue revenue.byProduct[].pctOfLargest kpiStatus[].label kpiStatus[].pct kpiStatus[].status kpiStatus[].watchingThreshold kpiStatus[].warningThreshold'
    'actions' = 'decisionOrder hidden actions[].explain.why actions[].explain.lines actions[].explain.facts.moneyAtStake actions[].explain.facts.daysUntil actions[].id actions[].title actions[].why actions[].severity actions[].suggestedOwner actions[].dueDate actions[].moneyAtStake actions[].decision.state actions[].decideBy actions[].decideByText'
    'weather/latest' = 'mode baseMode stormLocation thresholds.warning thresholds.critical readings[].locationId readings[].relativeHumidity readings[].readingTime readings[].source readings[].level readings[].issueOpen replaySource attribution'
    'whatsapp/status' = 'mode samNumber messages received.ignored received.badSignature'
    'whatsapp/check' = 'mode modeNote summary checks[].name checks[].ok checks[].fix'
    'slack' = 'asOf maxDays today.planned today.packable weakest summary suppliers[].supplierId suppliers[].name suppliers[].openDeliveries suppliers[].slackDays suppliers[].slackAtLeast suppliers[].zeroSlack suppliers[].basketsLostByDay suppliers[].weakest'
    'changes' = 'hasSnapshot'
    'decisions' = 'decisions count'
    'holds' = 'count holds impact.basketsChange impact.revenueNewlyAtRisk impact.firstFailingBasket impact.ordersChanged'
    'orders?limit=5' = 'summary.orders summary.verdicts.SHIPS_NOW.orders summary.verdicts.SHIPS_WHEN.orders summary.verdicts.BLOCKED.orders summary.alreadyLate.stillShip.orders summary.missPromise.orders summary.topBlockedParts matching rows[].orderId rows[].customer rows[].product rows[].promiseDate rows[].verdict rows[].shipDate rows[].limitingPart rows[].alreadyLate'
    'lots/expiring?limit=8' = 'asOf lots[].uid lots[].part lots[].partName lots[].quantity lots[].expirationDate lots[].daysToExpiry lots[].held'
    'lots/next?item=PART004' = 'why lot.uid lot.locationId lot.quantity lot.expirationDate skipped[].uid skipped[].reason skipped[].quantity skipped[].expirationDate'
}
foreach ($path in $calls.Keys) {
    try {
        $reply = Get-Answer $path
        $data = $reply.Content | ConvertFrom-Json
        $missing = @($calls[$path] -split ' ' | Where-Object { -not (Test-Field $data ($_ -split '\.')) })
        Report ($reply.StatusCode -eq 200 -and $missing.Count -eq 0) "GET $path" $(if ($missing.Count) { "missing $($missing -join ', ')" } else { "$($reply.StatusCode)" })
    } catch { Report $false "GET $path" $_.Exception.Message }
}

# the page posts JSON. anything else must be turned away before it changes something
$actions = (Get-Answer 'actions').Content | ConvertFrom-Json
$posts = @('settings', 'reviewed', 'holds', 'weather/mode', 'weather/storm', 'whatsapp/settings', 'whatsapp/briefing', 'whatsapp/alerts', 'decisions/undo', "actions/$(@($actions.actions)[0].id)/decision")
foreach ($path in $posts) {
    $code = try {
        (Invoke-WebRequest -UseBasicParsing -Method Post -Uri "$BaseUrl/monday-rush/$path" -Headers $AuthHeader -ContentType 'text/plain' -Body '{"reset":true}' -TimeoutSec 60).StatusCode
    } catch { [int]$_.Exception.Response.StatusCode }
    Report ($code -eq 400) "POST $path without the JSON content type is refused" "$code"
}

if ($script:failures) { Write-Host "SCREEN TEST FAILED: $($script:failures)"; exit 1 }
Write-Host 'SCREEN TEST PASSED'
exit 0
