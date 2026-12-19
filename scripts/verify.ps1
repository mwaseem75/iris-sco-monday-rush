# compare the running stack with the contest CSV files (data\dataset or DATASET_DIR), exit 0 = all good
. "$PSScriptRoot\common.ps1"
Initialize-DataDir

# the 10 minute sync task sends its own alert and warms the plan, so it sleeps while the checks run
$syncBefore = Get-SyncState
Suspend-SyncTask
try {

$AsOf = '2026-12-11'
$MinDays = 21
# 1 when the saved boundary makes a lot on day 21 too soon, so the cutoff is a day later
$Edge = if ((Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60).boundary -eq 'tooSoon') { 1 } else { 0 }
$script:failures = 0

function Get-Verdict {
    param([bool]$Ok)
    if ($Ok) { return 'PASS' }
    $script:failures++
    return 'FAIL'
}

if ($ActiveScenario) { Write-Host "Scenario $ActiveScenario`: comparing with the merged files in $DataDir" }
Write-Host "`n== Row counts (CSV vs SC_Data)"
$expected = @{}
$report = foreach ($csv in $TableMap.Keys) {
    $table = $TableMap[$csv]
    $expected[$table] = Get-CsvRowCount $csv
    $actual = Get-TableRowCount $table
    [pscustomobject]@{ Table = $table; CSV = $expected[$table]; Loaded = $actual; Result = Get-Verdict ($actual -eq $expected[$table]) }
}
$report | Sort-Object Table | Format-Table -AutoSize | Out-String | Write-Host

Write-Host '== /health'
$health = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/health" -Headers $AuthHeader -TimeoutSec 120
Write-Host "Monday Rush $($health.versions.mondayRush), Supply Chain $($health.versions.supplyChain)"
Write-Host $health.versions.iris
Write-Host "Saved settings: asOf $($health.asOf), minDays $($health.minDays)"
$badCounts = @($expected.Keys | Where-Object { $health.rowCounts.$_ -ne $expected[$_] })
Write-Host "$(Get-Verdict ($health.status -eq 'ok' -and $badCounts.Count -eq 0))  status ok and row counts agree"
# each of these cubes has one fact per source row
$cubeSource = [ordered]@{
    ProductInventoryCube = 'ProductInventory'; SalesOrderCube = 'SalesOrder'; SalesOrderLineCube = 'SalesOrderLine'
    SalesShipmentCube = 'SalesShipment'; SupplyShipmentCube = 'SupplyShipment'
    MrExpiryCube = 'ProductInventory'; MrLateOrderCube = 'SalesOrder'
}
foreach ($cube in $cubeSource.Keys) {
    $facts = $health.cubeFacts.$cube
    $want = $expected[$cubeSource[$cube]]
    Write-Host "$(Get-Verdict ($facts -eq $want))  $cube has $facts facts, expected $want"
}

Write-Host "`n== Next lot per part: recomputed from productInventory.csv vs API (asOf $AsOf, minDays $MinDays)"
$culture = [Globalization.CultureInfo]::InvariantCulture
$asOfDate = [datetime]::ParseExact($AsOf, 'yyyy-MM-dd', $culture)
$cutoff = $asOfDate.AddDays($MinDays + $Edge)
$inventory = @(Import-Csv "$DataDir\productInventory.csv" | ForEach-Object {
    [pscustomobject]@{
        Item     = $_.ProductId
        Uid      = $_.id
        Quantity = [double]::Parse($_.Quantity, $culture)
        Expires  = [datetime]::ParseExact($_.ExpirationDate, 'yyyy-MM-dd HH:mm:ss', $culture)
    }
})
$parts = @(Import-Csv "$DataDir\products.csv" | ForEach-Object { $_.ID }) + @($inventory | ForEach-Object { $_.Item }) |
    Where-Object { $_ -like 'PART*' } | Sort-Object -Unique

function Format-Lot {
    param($Uid, $Quantity)
    return '{0}:{1}' -f $Uid, ([double]$Quantity).ToString($culture)
}

$report = foreach ($part in $parts) {
    $lots = @($inventory | Where-Object { $_.Item -eq $part -and $_.Quantity -gt 0 } | Sort-Object Expires, Uid)
    $skipped = @($lots | Where-Object { $_.Expires -lt $cutoff })
    $usable = @($lots | Where-Object { $_.Expires -ge $cutoff })

    $wantPick = @($usable | Select-Object -First 3 | ForEach-Object { Format-Lot $_.Uid $_.Quantity }) -join ' '
    $wantSkip = @($skipped | ForEach-Object { $_.Uid + '=' + $(if ($_.Expires -lt $asOfDate) { 'expired' } else { 'tooSoon' }) }) -join ' '
    $wantDate = if ($usable.Count) { $usable[0].Expires.ToString('yyyy-MM-dd', $culture) } else { 'none' }

    $apiDate = 'error'
    $ok = $false
    try {
        $answer = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/lots/next?item=$part&asOf=$AsOf&minDays=$MinDays" -Headers $AuthHeader -TimeoutSec 60
        $picked = @(@($answer.lot) + @($answer.alternatives) | Where-Object { $_ })
        $havePick = @($picked | ForEach-Object { Format-Lot $_.uid $_.quantity }) -join ' '
        $haveSkip = @($answer.skipped | Where-Object { $_ } | ForEach-Object { $_.uid + '=' + $_.reason }) -join ' '
        # newer PowerShell turns the date text into a DateTime, Windows PowerShell keeps the text
        $apiDate = if (-not $answer.lot) { 'none' }
            elseif ($answer.lot.expirationDate -is [datetime]) { $answer.lot.expirationDate.ToString('yyyy-MM-dd', $culture) }
            else { $answer.lot.expirationDate.Substring(0, 10) }
        $ok = ($havePick -ceq $wantPick) -and ($haveSkip -ceq $wantSkip) -and ($apiDate -eq $wantDate)
    } catch {
        Write-Host "  $part request failed: $($_.Exception.Message)"
    }
    [pscustomobject]@{ Item = $part; CsvExpiry = $wantDate; ApiExpiry = $apiDate; Skipped = $skipped.Count; Result = Get-Verdict $ok }
}
$report | Format-Table -AutoSize | Out-String | Write-Host

if (@($parts).Count -eq 0) { Write-Host "$(Get-Verdict $false)  no parts found in the CSV files" }

# dashboard figures, recomputed from the csv files using the saved asOf/minDays
$summary = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/kpis/summary" -Headers $AuthHeader -TimeoutSec 120
$performance = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/suppliers/performance" -Headers $AuthHeader -TimeoutSec 120
$day = [string]$health.asOf
$days = [int]$health.minDays
$dayDate = [datetime]::ParseExact($day, 'yyyy-MM-dd', $culture)
$startStamp = "$day 00:00:00"
$cutoffStamp = $dayDate.AddDays($days + $Edge).ToString('yyyy-MM-dd', $culture) + ' 00:00:00'
$script:checks = New-Object System.Collections.Generic.List[object]

function Add-Check {
    param([string]$Check, $Csv, $Api, $Kpi, [bool]$Ok)
    $script:checks.Add([pscustomobject]@{ Check = $Check; CSV = "$Csv"; API = "$Api"; KPI = "$Kpi"; Result = Get-Verdict $Ok })
}

function Get-Kpi {
    param([string]$Name, [string]$Dimension)
    $uri = "$BaseUrl/api/SC/scbi/v1/kpi/values/$Name"
    if ($Dimension) { $uri += "?expandDimension=$Dimension" }
    $map = @{}
    try {
        foreach ($entry in (Invoke-RestMethod -Uri $uri -Headers $AuthHeader -TimeoutSec 120).values) { $map[$entry.label] = $entry }
    } catch {
        Write-Host "  KPI $Name request failed: $($_.Exception.Message)"
    }
    return $map
}

# raw counts, since the KPI value is rounded up
function Format-Raw {
    param($Entry)
    if (-not $Entry -or -not $Entry.details) { return 'missing' }
    return "$($Entry.details.rawValue)/$($Entry.details.baseValue)"
}

function Test-Pct {
    param($Pct, $Part, $Base)
    if (-not $Base) { return $null -eq $Pct }
    return $null -ne $Pct -and [math]::Abs([double]$Pct - 100.0 * $Part / $Base) -lt 1e-9
}

function Format-Money {
    param($Value)
    if ($null -eq $Value) { return 'missing' }
    return ([decimal]$Value).ToString('0.00', $culture)
}

# suppliers
$supplierNames = @{}; Import-Csv "$DataDir\suppliers.csv" | ForEach-Object { $supplierNames[$_.ID] = $_.Name }
$carrierNames = @{}; Import-Csv "$DataDir\carriers.csv" | ForEach-Object { $carrierNames[$_.ID] = $_.Name }
$supply = @(Import-Csv "$DataDir\supplyShipments.csv")

function New-Tally {
    return @{ delivered = 0; requested = 0; committed = 0; requestedDays = 0; committedDays = 0; inTransit = 0; expected = @() }
}
$bySupplier = @{}; foreach ($id in $supplierNames.Keys) { $bySupplier[$id] = New-Tally }
$byCarrier = @{}; foreach ($id in $carrierNames.Keys) { $byCarrier[$id] = New-Tally }
$all = New-Tally
foreach ($s in $supply) {
    $tallies = @($bySupplier[$s.SupplierId], $byCarrier[$s.CarrierID], $all)
    if ($s.DeliveryDate) {
        foreach ($t in $tallies) { $t.delivered++ }
        foreach ($basis in 'requested', 'committed') {
            $due = if ($basis -eq 'requested') { $s.RequestedDeliveryDate } else { $s.CommittedDeliveryDate }
            # fixed width timestamps, so text order is time order
            if ($due -and [string]::CompareOrdinal($s.DeliveryDate, $due) -gt 0) {
                $lateDays = ([datetime]$s.DeliveryDate.Substring(0, 10) - [datetime]$due.Substring(0, 10)).Days
                foreach ($t in $tallies) { $t[$basis]++; $t[$basis + 'Days'] += $lateDays }
            }
        }
    } else {
        foreach ($t in $tallies) { $t.inTransit++ }
        if ([string]::CompareOrdinal($s.ETA, $s.RequestedDeliveryDate) -gt 0) {
            foreach ($t in $tallies) { $t.expected += $s.ID }
        }
    }
}

# the lot lookup also takes the product name and any letter case. an unknown item is a 404, and an item
# with nothing usable is a 200 that says why
function Get-LotAnswer {
    param([string]$Query)
    try {
        return @{ Code = 200; Body = (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/lots/next?$Query" -Headers $AuthHeader -TimeoutSec 60) }
    } catch {
        $response = $_.Exception.Response
        if (-not $response) { throw }
        # PowerShell 5.1 has already read the body of an error answer into ErrorDetails
        $text = $_.ErrorDetails.Message
        if (-not $text) { $text = (New-Object IO.StreamReader($response.GetResponseStream())).ReadToEnd() }
        return @{ Code = [int]$response.StatusCode; Body = ($text | ConvertFrom-Json) }
    }
}
$gingerbread = @(Import-Csv "$DataDir\products.csv" | Where-Object { $_.ID -eq 'PART004' })[0].Name
$baseLot = (Get-LotAnswer "item=PART004&asOf=$AsOf&minDays=$MinDays").Body
foreach ($asked in 'part004', $gingerbread, $gingerbread.ToUpper()) {
    $r = Get-LotAnswer ("item=$([uri]::EscapeDataString($asked))&asOf=$AsOf&minDays=$MinDays")
    $ok = $r.Code -eq 200 -and $r.Body.item -ceq 'PART004' -and $r.Body.lot.uid -ceq $baseLot.lot.uid -and
        @($r.Body.skipped).Count -eq @($baseLot.skipped).Count -and $r.Body.status -eq 'ok' -and $null -eq $r.Body.reason
    Add-Check "lot lookup, item written as $asked" 'PART004' $r.Body.item '-' $ok
}
foreach ($asked in 'PART999', 'Moon cheese') {
    $r = Get-LotAnswer ("item=$([uri]::EscapeDataString($asked))")
    Add-Check "lot lookup, unknown item $asked is a 404" 404 $r.Code '-' ($r.Code -eq 404 -and ([string]$r.Body.error).Contains($asked))
}
$r = Get-LotAnswer 'item=PROD001'
Add-Check 'lot lookup, item with no stock is a 200' 'noStock' $r.Body.reason '-' (
    $r.Code -eq 200 -and $null -eq $r.Body.lot -and $r.Body.status -eq 'noUsableLot' -and $r.Body.reason -eq 'noStock')
$r = Get-LotAnswer "item=PART004&asOf=$AsOf&minDays=3650"
Add-Check 'lot lookup, nothing qualifies is a 200 with the skipped lots' 'no lot' @($r.Body.skipped).Count '-' (
    $r.Code -eq 200 -and $null -eq $r.Body.lot -and $r.Body.status -eq 'noUsableLot' -and @($r.Body.skipped).Count -gt 0 -and ([string]$r.Body.why).Contains('No usable lot'))

foreach ($basis in 'requested', 'committed') {
    $title = $basis.Substring(0, 1).ToUpper() + $basis.Substring(1)
    $kpiName = "MR_SupplierLateVs$title"
    $property = "lateVs$title"
    $kpiBySupplier = Get-Kpi $kpiName 'supplier'
    foreach ($id in ($supplierNames.Keys | Sort-Object)) {
        $t = $bySupplier[$id]
        $name = $supplierNames[$id]
        $row = @($performance.suppliers | Where-Object { $_.supplierId -eq $id })[0]
        $sum = @($summary.suppliers.list | Where-Object { $_.supplierId -eq $id })[0]
        $want = "$($t[$basis])/$($t.delivered)"
        $api = "$($sum.$property.late)/$($sum.$property.base)"
        $kpi = Format-Raw $kpiBySupplier[$name]
        $avg = if ($t[$basis]) { $t[$basis + 'Days'] / $t[$basis] } else { $null }
        $ok = $api -eq $want -and $kpi -eq $want -and (Test-Pct $sum.$property.pct $t[$basis] $t.delivered) -and
            "$($row.$property.late)/$($row.$property.base)" -eq $want -and (Test-Pct $row.$property.pct $t[$basis] $t.delivered) -and
            $row.delivered -eq $t.delivered -and $row.name -ceq $name -and $row.$property.daysLateTotal -eq $t[$basis + 'Days'] -and
            [math]::Abs([double]$row.$property.avgDaysLate - [double]$avg) -lt 1e-9
        Add-Check "late vs $basis, $name" $want $api $kpi $ok
    }
    $want = "$($all[$basis])/$($all.delivered)"
    $kpi = Format-Raw (Get-Kpi $kpiName '')['kpi']
    Add-Check "late vs $basis, all suppliers" $want '-' $kpi ($kpi -eq $want)
    $kpiByCarrier = Get-Kpi $kpiName 'carrier'
    foreach ($id in ($carrierNames.Keys | Sort-Object)) {
        $want = "$($byCarrier[$id][$basis])/$($byCarrier[$id].delivered)"
        $kpi = Format-Raw $kpiByCarrier[$carrierNames[$id]]
        Add-Check "late vs $basis, carrier $($carrierNames[$id])" $want '-' $kpi ($kpi -eq $want)
    }
}

# on time = delivered on or before the requested time: the rest of the delivered shipments, so 100 minus late
$kpiBySupplier = Get-Kpi 'MR_SupplierOnTimePct' 'supplier'
foreach ($id in ($supplierNames.Keys | Sort-Object)) {
    $t = $bySupplier[$id]
    $name = $supplierNames[$id]
    $row = @($performance.suppliers | Where-Object { $_.supplierId -eq $id })[0]
    $sum = @($summary.suppliers.list | Where-Object { $_.supplierId -eq $id })[0]
    $onTime = $t.delivered - $t.requested
    $want = "$onTime/$($t.delivered)"
    $api = "$($sum.onTimeVsRequested.onTime)/$($sum.onTimeVsRequested.base)"
    $kpi = Format-Raw $kpiBySupplier[$name]
    $ok = $api -eq $want -and $kpi -eq $want -and (Test-Pct $sum.onTimeVsRequested.pct $onTime $t.delivered) -and
        "$($row.onTimeVsRequested.onTime)/$($row.onTimeVsRequested.base)" -eq $want -and (Test-Pct $row.onTimeVsRequested.pct $onTime $t.delivered)
    Add-Check "on time vs requested, $name" $want $api $kpi $ok
}
$want = "$($all.delivered - $all.requested)/$($all.delivered)"
$kpi = Format-Raw (Get-Kpi 'MR_SupplierOnTimePct' '')['kpi']
Add-Check 'on time vs requested, all suppliers' $want '-' $kpi ($kpi -eq $want)

foreach ($id in ($supplierNames.Keys | Sort-Object)) {
    $t = $bySupplier[$id]
    $row = @($performance.suppliers | Where-Object { $_.supplierId -eq $id })[0]
    $wantIds = @($t.expected | Sort-Object) -join ' '
    $haveIds = @($row.expectedLateShipments | ForEach-Object { $_.uid } | Sort-Object) -join ' '
    Add-Check "in transit / expected late, $($supplierNames[$id])" "$($t.inTransit) / $($t.expected.Count)" "$($row.inTransit) / $($row.expectedLate)" '-' (
        $row.inTransit -eq $t.inTransit -and $row.expectedLate -eq $t.expected.Count -and $haveIds -eq $wantIds)
}
Add-Check 'shipments expected late, total' $all.expected.Count $summary.inTransitExpectedLate.count '-' (
    $summary.inTransitExpectedLate.count -eq $all.expected.Count -and $performance.expectedLateTotal -eq $all.expected.Count)

# worst first by the share the headline setting picks
$basis = [string]$performance.headline
$wantOrder = @($supplierNames.Keys | Sort-Object @{ Expression = { $bySupplier[$_][$basis] / [math]::Max(1, $bySupplier[$_].delivered) }; Descending = $true }, @{ Expression = { $_ } }) -join ' '
$haveOrder = @($performance.suppliers | ForEach-Object { $_.supplierId }) -join ' '
$headlineOk = $haveOrder -eq $wantOrder
foreach ($row in $performance.suppliers) {
    $t = $bySupplier[$row.supplierId]
    if (-not (Test-Pct $row.headlineLatePct $t[$basis] $t.delivered)) { $headlineOk = $false }
}
Add-Check "supplier order and headline ($basis)" 'worst first' $(if ($headlineOk) { 'worst first' } else { 'differs' }) '-' $headlineOk

# the sentence about purchase orders has to be true of the files
$poDue = @{}; Import-Csv "$DataDir\purchaseOrders.csv" | ForEach-Object { $poDue[$_.ID] = $_.RequestedDeliveryDate }
$shipDue = @{}; foreach ($s in $supply) { $shipDue[$s.ID] = $s.RequestedDeliveryDate }
$pairs = @{}; Import-Csv "$DataDir\supplyShipmentLines.csv" | ForEach-Object { $pairs["$($_.ShipmentId)|$($_.OrderId)"] = $true }
$same = 0
foreach ($key in $pairs.Keys) {
    $shipmentId, $orderId = $key.Split('|')
    if ($poDue[$orderId] -and $shipDue[$shipmentId].Substring(0, 10) -eq $poDue[$orderId].Substring(0, 10)) { $same++ }
}
$phrase = '{0} of {1} shipment and purchase order pairs' -f $same.ToString('N0', $culture), $pairs.Count.ToString('N0', $culture)
Add-Check 'shipment date = purchase order date' "$same/$($pairs.Count)" $(if ($performance.note.Contains($phrase)) { 'note agrees' } else { 'note differs' }) '-' $performance.note.Contains($phrase)

# expiry
$productNames = @{}; Import-Csv "$DataDir\products.csv" | ForEach-Object { $productNames[$_.ID] = $_.Name }
$stock = @{}
$grand = @{ total = [double]0; expired = [double]0; expiring = [double]0 }
foreach ($lot in Import-Csv "$DataDir\productInventory.csv") {
    if (-not $stock.ContainsKey($lot.ProductId)) { $stock[$lot.ProductId] = @{ total = [double]0; expired = [double]0; expiring = [double]0 } }
    $quantity = [double]::Parse($lot.Quantity, $culture)
    $bucket = if (-not $lot.ExpirationDate) { '' }
        elseif ([string]::CompareOrdinal($lot.ExpirationDate, $startStamp) -lt 0) { 'expired' }
        elseif ([string]::CompareOrdinal($lot.ExpirationDate, $cutoffStamp) -lt 0) { 'expiring' }
        else { '' }
    foreach ($t in $stock[$lot.ProductId], $grand) {
        $t.total += $quantity
        if ($bucket) { $t[$bucket] += $quantity }
    }
}
$kpiExpired = Get-Kpi 'MR_ExpiredInventoryPct' 'product'
$kpiExpiring = Get-Kpi 'MR_ExpiringInventoryPct' 'product'
foreach ($product in ($stock.Keys | Sort-Object)) {
    $t = $stock[$product]
    $row = @($summary.expiry.byProduct | Where-Object { $_.productId -eq $product })[0]
    $want = "$($t.expired) $($t.expiring) of $($t.total)"
    $api = "$($row.expiredQuantity) $($row.expiringQuantity) of $($row.totalQuantity)"
    $a = $kpiExpired[$product]; $b = $kpiExpiring[$product]
    $kpi = "$($a.details.rawValue) $($b.details.rawValue) of $($a.details.baseValue)"
    $ok = $api -eq $want -and $kpi -eq $want -and $b.details.baseValue -eq $t.total -and $row.name -ceq $productNames[$product]
    Add-Check "expired, expiring: $product" $want $api $kpi $ok
}
Add-Check 'products in the expiry breakdown' $stock.Count @($summary.expiry.byProduct).Count $kpiExpired.Count (
    @($summary.expiry.byProduct).Count -eq $stock.Count -and $kpiExpired.Count -eq $stock.Count -and $kpiExpiring.Count -eq $stock.Count)
foreach ($bucket in 'expired', 'expiring') {
    $kpiName = if ($bucket -eq 'expired') { 'MR_ExpiredInventoryPct' } else { 'MR_ExpiringInventoryPct' }
    $part = $summary.expiry.$bucket
    $want = "$($grand[$bucket])/$($grand.total)"
    $api = "$($part.quantity)/$($part.base)"
    $kpi = Format-Raw (Get-Kpi $kpiName '')['kpi']
    Add-Check "$bucket quantity, total" $want $api $kpi ($api -eq $want -and $kpi -eq $want -and (Test-Pct $part.pct $grand[$bucket] $grand.total) -and $summary.expiry.totalQuantity -eq $grand.total)
}

# late sales orders
$orders = @(Import-Csv "$DataDir\salesOrders.csv")
$salesShipments = @{}; Import-Csv "$DataDir\salesShipments.csv" | ForEach-Object { $salesShipments[$_.ID] = $_ }
$salesShipmentLines = @(Import-Csv "$DataDir\salesShipmentLines.csv")
$lastDelivery = @{}
foreach ($line in $salesShipmentLines) {
    $arrived = $salesShipments[$line.ShipmentId].DeliveryDate
    # arrivals after the asOf day are not known yet
    if (-not $arrived -or [string]::CompareOrdinal($arrived.Substring(0, 10), $day) -gt 0) { continue }
    if (-not $lastDelivery[$line.OrderId] -or [string]::CompareOrdinal($arrived, $lastDelivery[$line.OrderId]) -gt 0) { $lastDelivery[$line.OrderId] = $arrived }
}
$deliveredLate = 0; $openOverdue = 0; $promisedAfterRequest = 0
$lateByCustomer = @{}
foreach ($o in $orders) {
    $committed = $o.CommittedDeliveryDate.Substring(0, 10)
    if ([string]::CompareOrdinal($committed, $o.RequestedDeliveryDate.Substring(0, 10)) -gt 0) { $promisedAfterRequest++ }
    $arrived = $lastDelivery[$o.ID]
    $late = $true
    if ($arrived -and [string]::CompareOrdinal($arrived.Substring(0, 10), $committed) -gt 0) { $deliveredLate++ }
    elseif ($o.Status -ne 'Closed' -and [string]::CompareOrdinal($committed, $day) -lt 0) { $openOverdue++ }
    else { $late = $false }
    if ($late) { $lateByCustomer[$o.CustomerId] = 1 + $lateByCustomer[$o.CustomerId] }
}
$lateCount = $deliveredLate + $openOverdue
$part = $summary.lateSalesOrders
$kpiCount = (Get-Kpi 'MR_LateSalesOrders' '')['kpi'].value
$kpiPct = Format-Raw (Get-Kpi 'MR_LateSalesOrdersPct' '')['kpi']
Add-Check 'late orders: delivered late' $deliveredLate $part.deliveredLate '-' ($part.deliveredLate -eq $deliveredLate)
Add-Check 'late orders: open and overdue' $openOverdue $part.openOverdue '-' ($part.openOverdue -eq $openOverdue)
Add-Check 'late orders: count' $lateCount $part.count $kpiCount ($part.count -eq $lateCount -and $null -ne $kpiCount -and $kpiCount -eq $lateCount)
Add-Check 'late orders: share of all orders' "$lateCount/$($orders.Count)" "$($part.count)/$($part.base)" $kpiPct (
    "$($part.count)/$($part.base)" -eq "$lateCount/$($orders.Count)" -and $kpiPct -eq "$lateCount/$($orders.Count)" -and (Test-Pct $part.pct $lateCount $orders.Count))
$kpiByCustomer = Get-Kpi 'MR_LateSalesOrders' 'customer'
$customerIds = @($orders | ForEach-Object { $_.CustomerId } | Sort-Object -Unique)
$wrong = @($customerIds | Where-Object { [int]$kpiByCustomer[$_].value -ne [int]$lateByCustomer[$_] })
Add-Check 'late orders: KPI by customer' "$($customerIds.Count) customers" '-' "$($customerIds.Count - $wrong.Count) agree" ($wrong.Count -eq 0)

# revenue
$revenue = @{}
$totalRevenue = [decimal]0
foreach ($line in Import-Csv "$DataDir\salesOrderLines.csv") {
    $value = [decimal]::Parse($line.Value, $culture)
    $revenue[$line.ProductId] = [decimal]$revenue[$line.ProductId] + $value
    $totalRevenue += $value
}
$kpiRevenue = Get-Kpi 'MR_RevenueByProduct' 'product'
foreach ($product in ($revenue.Keys | Sort-Object)) {
    $name = $productNames[$product]
    $row = @($summary.revenue.byProduct | Where-Object { $_.productId -eq $product })[0]
    $want = Format-Money $revenue[$product]
    $api = Format-Money $row.revenue
    $kpi = Format-Money $kpiRevenue[$name].value
    Add-Check "revenue: $name" $want $api $kpi ($api -eq $want -and $kpi -eq $want -and $row.name -ceq $name)
}
$want = Format-Money $totalRevenue
$api = Format-Money $summary.revenue.total
$kpi = Format-Money (Get-Kpi 'MR_RevenueByProduct' '')['kpi'].value
Add-Check 'revenue: total' $want $api $kpi ($api -eq $want -and $kpi -eq $want -and
    @($summary.revenue.byProduct).Count -eq $revenue.Count -and $kpiRevenue.Count -eq $revenue.Count)
Add-Check 'summary settings match /health' "$day, $days" "$($summary.asOf), $($summary.minDays)" '-' ($summary.asOf -eq $day -and $summary.minDays -eq $days)

Write-Host "`n== Dashboard numbers: raw CSV vs API vs KPI service (asOf $day, minDays $days)"
$script:checks | Format-Table Check, CSV, API, KPI, Result -AutoSize | Out-String -Width 200 | Write-Host

# just context for the late-order number, not checked
$lateShipments = @($salesShipments.Values | Where-Object { $_.DeliveryDate -and [string]::CompareOrdinal($_.DeliveryDate, $_.CommittedDeliveryDate) -gt 0 })
$lateIds = @{}; foreach ($s in $lateShipments) { $lateIds[$s.ID] = $true }
$ordersWithLateShipment = @($salesShipmentLines | Where-Object { $lateIds[$_.ShipmentId] } | ForEach-Object { $_.OrderId } | Sort-Object -Unique).Count
Write-Host "For context: $($lateShipments.Count) delivered sales shipments arrived after their committed time, covering $ordersWithLateShipment orders."
Write-Host "$promisedAfterRequest of $($orders.Count) orders were committed for a later date than requested; that alone does not make an order late."

# basket readiness: own copy of the rules from the csvs, then check every allocation
$script:planChecks = New-Object System.Collections.Generic.List[object]

function Add-PlanCheck {
    param([string]$Check, [string]$Detail, [bool]$Ok)
    $script:planChecks.Add([pscustomobject]@{ Check = $Check; Detail = $Detail; Result = Get-Verdict $Ok })
}

function Format-Day {
    param($Value)
    # newer PowerShell may turn date text into a DateTime
    if ($Value -is [datetime]) { return $Value.ToString('yyyy-MM-dd', $culture) }
    return ([string]$Value).Substring(0, 10)
}

$script:slowest = 0.0
# seconds allowed for the slowest planning call. A normal machine needs 2 or 3; the limits are about three
# times what a slow one has taken, so that only a real slowdown fails. A runner that is slower still sets MR_PLAN_LIMIT
$planLimit = 15.0
if ($env:MR_PLAN_LIMIT) { $planLimit = [double]::Parse($env:MR_PLAN_LIMIT, [Globalization.CultureInfo]::InvariantCulture) }
# a settings change must answer within $settingsLimit seconds and the new figures be ready within $refreshLimit.
# A first planning call that is in no cache (after one warm-up call) must stay under $coldLimit
$settingsLimit = 10.0; $refreshLimit = 40.0; $coldLimit = 10.0
# the slack call for every supplier and the self-check page
$slackLimit = 15.0; $selfCheckLimit = 15.0
if ($env:MR_SLACK_LIMIT) { $slackLimit = [double]::Parse($env:MR_SLACK_LIMIT, [Globalization.CultureInfo]::InvariantCulture) }
if ($env:MR_SELFCHECK_LIMIT) { $selfCheckLimit = [double]::Parse($env:MR_SELFCHECK_LIMIT, [Globalization.CultureInfo]::InvariantCulture) }
if ($env:MR_SETTINGS_LIMIT) { $settingsLimit = [double]::Parse($env:MR_SETTINGS_LIMIT, [Globalization.CultureInfo]::InvariantCulture) }
if ($env:MR_REFRESH_LIMIT) { $refreshLimit = [double]::Parse($env:MR_REFRESH_LIMIT, [Globalization.CultureInfo]::InvariantCulture) }
if ($env:MR_COLD_LIMIT) { $coldLimit = [double]::Parse($env:MR_COLD_LIMIT, [Globalization.CultureInfo]::InvariantCulture) }
function Get-Plan {
    param([string]$Path)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $reply = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/$Path" -Headers $AuthHeader -TimeoutSec 60
    $script:slowest = [math]::Max($script:slowest, $clock.Elapsed.TotalSeconds)
    return $reply
}

$referenceNeed = @{
    PART001 = 5130; PART002 = 3960; PART003 = 13590; PART004 = 12020; PART005 = 1460; PART006 = 1850; PART007 = 5430; PART008 = 19660
    PART009 = 3530; PART010 = 460; PART011 = 460; PART012 = 1050; PART013 = 730; PART014 = 280; PART015 = 8760; PART016 = 10970
}
$bom = @{}
foreach ($line in Import-Csv "$DataDir\BOM.csv") {
    if ($line.'Is Alternate' -ne 'NO') { continue }
    if (-not $bom.ContainsKey($line.ProductId)) { $bom[$line.ProductId] = @{} }
    $bom[$line.ProductId][$line.ItemId] = [int]$bom[$line.ProductId][$line.ItemId] + [int]$line.Quantity
}
$demandRows = @(Import-Csv "$DataDir\demandPlan.csv")
$need = @{}
foreach ($row in $demandRows) {
    $quantity = [int][double]::Parse($row.Quantity, $culture)
    foreach ($part in $bom[$row.Product].Keys) { $need[$part] = [int]$need[$part] + $quantity * $bom[$row.Product][$part] }
}

# second copy of the tranche split, on purpose
function Get-Schedule {
    param([string]$AsOfDay, [string]$Spread, [int]$IncludePast)
    $today = [datetime]::ParseExact($AsOfDay, 'yyyy-MM-dd', $culture)
    $live = @{}; $elapsed = @{}
    foreach ($row in $demandRows) {
        $start = [datetime]::ParseExact($row.StartDate.Substring(0, 10), 'yyyy-MM-dd', $culture)
        $period = [int]$row.PeriodLength
        $quantity = [int][double]::Parse($row.Quantity, $culture)
        $lengths = @(if ($Spread -eq 'none') { $period } else { for ($i = 0; $i -lt $period; $i += 7) { [math]::Min(7, $period - $i) } })
        $shares = @($lengths | ForEach-Object { [int][math]::Floor($quantity * $_ / $period) })
        $spare = $quantity - ($shares | Measure-Object -Sum).Sum
        $order = @(0..($lengths.Count - 1) | Sort-Object @{ Expression = { ($quantity * $lengths[$_]) % $period }; Descending = $true }, @{ Expression = { $_ } })
        for ($i = 0; $i -lt $spare; $i++) { $shares[$order[$i]]++ }
        $offset = 0
        for ($i = 0; $i -lt $lengths.Count; $i++) {
            $first = $start.AddDays($offset)
            $offset += $lengths[$i]
            $last = $first.AddDays($lengths[$i] - 1)
            $key = "$($row.ID)|$($i + 1)"
            $new = { param($when, $quantity) [pscustomobject]@{ Product = $row.Product; Day = $when.ToString('yyyy-MM-dd', $culture); Quantity = $quantity } }
            if ($IncludePast) { $live[$key] = & $new $first $shares[$i] }
            if ($last -lt $today) { $elapsed[$key] = & $new $first $shares[$i] }
            elseif ($first -lt $today) {
                $total = $lengths[$i]; $goneDays = ($today - $first).Days; $leftDays = $total - $goneDays
                $gone = [int][math]::Floor($shares[$i] * $goneDays / $total); $left = [int][math]::Floor($shares[$i] * $leftDays / $total)
                if ($gone + $left -lt $shares[$i]) {
                    if (($shares[$i] * $leftDays) % $total -gt ($shares[$i] * $goneDays) % $total) { $left++ } else { $gone++ }
                }
                $elapsed[$key] = & $new $first $gone
                if (-not $IncludePast) { $live[$key] = & $new $today $left }
            }
            elseif (-not $IncludePast) { $live[$key] = & $new $first $shares[$i] }
        }
    }
    return @{ Live = $live; Elapsed = $elapsed }
}

function Test-Elapsed {
    param($Report)
    $past = (Get-Schedule (Format-Day $Report.asOf) 'weekly' 0).Elapsed
    $baskets = 0; $money = [decimal]0; $partNeed = @{}
    foreach ($item in $past.Values) {
        $baskets += $item.Quantity; $money += $item.Quantity * $unitPrice[$item.Product]
        foreach ($part in $bom[$item.Product].Keys) { $partNeed[$part] = [int]$partNeed[$part] + $item.Quantity * $bom[$item.Product][$part] }
    }
    $wrongParts = @($Report.parts | Where-Object { $_.elapsedNeed -ne [int]$partNeed[$_.part] -or $_.totalNeed + $_.elapsedNeed -ne $referenceNeed[$_.part] }).Count
    $ok = $Report.elapsed.tranches -eq $past.Count -and $Report.elapsed.plannedBaskets -eq $baskets -and
        [math]::Abs([decimal]$Report.elapsed.plannedRevenue - $money) -le 0.01 -and $wrongParts -eq 0 -and $Report.elapsed.note
    return @{ Ok = [bool]$ok; Text = "$($past.Count) tranches, $baskets baskets, $wrongParts parts wrong" }
}
$units = @{}
foreach ($line in Import-Csv "$DataDir\salesOrderLines.csv") { $units[$line.ProductId] = [decimal]$units[$line.ProductId] + [decimal]::Parse($line.Quantity, $culture) }
$unitPrice = @{}; foreach ($product in $units.Keys) { $unitPrice[$product] = $revenue[$product] / $units[$product] }
$lotById = @{}; foreach ($lot in Import-Csv "$DataDir\productInventory.csv") { $lotById[$lot.id] = $lot }

# what each open purchase order line still has to deliver, one entry per shipment or unshipped rest
$openOrders = @{}
Import-Csv "$DataDir\purchaseOrders.csv" | Where-Object { 'Open', 'PartialShip', 'FullShip' -contains $_.Status } | ForEach-Object { $openOrders[$_.ID] = $_ }
$shippedOn = @{}
foreach ($line in Import-Csv "$DataDir\supplyShipmentLines.csv") {
    if (-not $shippedOn.ContainsKey($line.OrderLineId)) { $shippedOn[$line.OrderLineId] = New-Object System.Collections.Generic.List[object] }
    $shippedOn[$line.OrderLineId].Add($line)
}
$shipmentById = @{}; foreach ($s in $supply) { $shipmentById[$s.ID] = $s }
$inbound = @{}; $inboundByPart = @{}
foreach ($line in Import-Csv "$DataDir\purchaseOrderLines.csv") {
    if (-not $openOrders.ContainsKey($line.OrderId)) { continue }
    $delivered = [double]0; $moving = [double]0
    foreach ($piece in $shippedOn[$line.ID]) {
        $quantity = [double]::Parse($piece.Quantity, $culture)
        if ($shipmentById[$piece.ShipmentId].DeliveryDate) { $delivered += $quantity }
        elseif ($quantity -gt 0) {
            $moving += $quantity
            $key = "$($line.ID)|$($piece.ShipmentId)"
            $inbound[$key] = [double]$inbound[$key] + $quantity
        }
    }
    $rest = [math]::Max(0, [double]::Parse($line.Quantity, $culture) - $delivered - $moving)
    if ($rest -gt 0) { $inbound["$($line.ID)|unshipped"] = $rest }
    $inboundByPart[$line.ProductId] = [double]$inboundByPart[$line.ProductId] + $moving + $rest
}

function Get-InboundKey {
    param($Source)
    return $Source.poLineId + '|' + $(if ($Source.shipmentId) { $Source.shipmentId } else { 'unshipped' })
}

# counts broken rules in one /readiness reply
function Test-Readiness {
    param($Report)
    $spread = if ($Report.spread) { $Report.spread } else { 'weekly' }
    $demand = (Get-Schedule (Format-Day $Report.asOf) $spread ([int]$Report.includePast)).Live
    $bad = @{ rows = 0; usage = 0; supply = 0; eligible = 0; arrival = 0; totals = 0 }
    $asOfDay = [datetime]::ParseExact((Format-Day $Report.asOf), 'yyyy-MM-dd', $culture)
    $used = @{}; $usedByPart = @{}
    $planned = 0; $built = 0; $risk = [decimal]0; $seen = @{}
    foreach ($row in $Report.timeline) {
        $rowKey = "$($row.demandId)|$($row.tranche)"
        $want = $demand[$rowKey]
        $seen[$rowKey] = $true
        if (-not $want -or $row.productId -ne $want.Product -or (Format-Day $row.date) -ne $want.Day -or $row.planned -ne $want.Quantity -or
            $row.built + $row.shortfall -ne $row.planned -or $row.built -lt 0 -or $row.shortfall -lt 0) { $bad.rows++ }
        $planned += $row.planned; $built += $row.built
        $risk += [decimal]$row.shortfall * $unitPrice[$row.productId]
        $needDay = [datetime]::ParseExact((Format-Day $row.date), 'yyyy-MM-dd', $culture)
        $keepUntil = $needDay.AddDays([int]$Report.minDays + $Edge).ToString('yyyy-MM-dd', $culture) + ' 00:00:00'
        $startStamp = $asOfDay.ToString('yyyy-MM-dd', $culture) + ' 00:00:00'
        if (@($row.parts).Count -ne $bom[$row.productId].Count) { $bad.usage++ }
        foreach ($part in $row.parts) {
            $taken = [double]0
            foreach ($source in @($part.from)) {
                if (-not $source) { continue }
                $taken += $source.quantity
                if ($source.type -eq 'lot') {
                    $key = $source.lotUid
                    $lot = $lotById[$key]
                    if (-not $lot -or $lot.ProductId -ne $part.part -or
                        [string]::CompareOrdinal($lot.ExpirationDate, $keepUntil) -lt 0 -or
                        [string]::CompareOrdinal($lot.ExpirationDate, $startStamp) -lt 0) { $bad.eligible++ }
                } else {
                    $key = Get-InboundKey $source
                    $arrives = [datetime]::ParseExact((Format-Day $source.plannedArrival), 'yyyy-MM-dd', $culture)
                    if ($arrives -gt $needDay -or $arrives -lt $asOfDay) { $bad.arrival++ }
                }
                $used[$key] = [double]$used[$key] + $source.quantity
            }
            if ($part.used -ne $row.built * $bom[$row.productId][$part.part] -or $taken -ne $part.used) { $bad.usage++ }
            $usedByPart[$part.part] = [double]$usedByPart[$part.part] + $taken
        }
    }
    foreach ($key in $used.Keys) {
        $limit = if ($lotById.ContainsKey($key)) { [double]::Parse($lotById[$key].Quantity, $culture) } else { [double]$inbound[$key] }
        if ($used[$key] -gt $limit) { $bad.supply++ }
    }
    foreach ($item in $Report.parts) {
        $unexpired = [double]0
        foreach ($lot in $lotById.Values) {
            if ($lot.ProductId -eq $item.part -and [string]::CompareOrdinal($lot.ExpirationDate, (Format-Day $Report.asOf) + ' 00:00:00') -ge 0) {
                $unexpired += [double]::Parse($lot.Quantity, $culture)
            }
        }
        if ($item.onHandNotExpired -ne $unexpired -or $item.consumedByPlan -ne [double]$usedByPart[$item.part] -or
            $item.consumedByPlan -gt $unexpired + [double]$inboundByPart[$item.part]) { $bad.supply++ }
    }
    $totals = $Report.totals
    if ($seen.Count -ne $demand.Count -or @($Report.timeline).Count -ne $demand.Count -or $totals.plannedBaskets -ne $planned -or
        $totals.buildableBaskets -ne $built -or $totals.shortfallBaskets -ne $planned - $built -or
        [math]::Abs([decimal]$totals.revenueAtRisk - $risk) -gt 0.01) { $bad.totals++ }
    foreach ($column in 'planned', 'buildable', 'shortfall') {
        $sum = ($Report.baskets | Measure-Object -Property $column -Sum).Sum
        $total = @{ planned = $planned; buildable = $built; shortfall = $planned - $built }[$column]
        if ($sum -ne $total) { $bad.totals++ }
    }
    return $bad
}

$base = "asOf=$day&minDays=$days&spread=weekly&includePast=0"
$reports = @{}
foreach ($mode in 'riskAdjusted', 'promised') {
    $reports[$mode] = Get-Plan "readiness?mode=$mode&$base"
    $report = $reports[$mode]
    $wrong = @($referenceNeed.Keys | Where-Object {
        $part = $_
        $row = @($report.parts | Where-Object { $_.part -eq $part })[0]
        $need[$part] -ne $referenceNeed[$part] -or $row.totalNeed + $row.elapsedNeed -ne $need[$part]
    })
    Add-PlanCheck "$mode`: live + elapsed part need = reference" "$($referenceNeed.Count - $wrong.Count) of $($referenceNeed.Count) parts agree" ($wrong.Count -eq 0 -and @($report.parts).Count -eq $referenceNeed.Count)

    $wrongInbound = 0; $listed = 0
    foreach ($item in $report.parts) {
        $sum = [double]0
        foreach ($line in @($item.openPoLines)) {
            if (-not $line) { continue }
            $listed++; $sum += $line.quantity
            if ($inbound[(Get-InboundKey $line)] -ne $line.quantity) { $wrongInbound++ }
        }
        if ($sum -ne [double]$inboundByPart[$item.part] -or $item.inboundOpenTotal -ne $sum) { $wrongInbound++ }
    }
    Add-PlanCheck "$mode`: inbound split matches the CSV files" "$listed deliveries listed, $($inbound.Count) expected" ($wrongInbound -eq 0 -and $listed -eq $inbound.Count)

    $bad = Test-Readiness $report
    Add-PlanCheck "$mode`: buildable + shortfall = planned, every row" "$(@($report.timeline).Count) rows, $($bad.rows) wrong" ($bad.rows -eq 0)
    Add-PlanCheck "$mode`: totals, baskets and revenue at risk add up" "revenue at risk $($report.totals.revenueAtRisk)" ($bad.totals -eq 0)
    Add-PlanCheck "$mode`: parts used = baskets built x BOM" "$($bad.usage) wrong" ($bad.usage -eq 0)
    Add-PlanCheck "$mode`: no part, lot or delivery used above supply" "$($bad.supply) over" ($bad.supply -eq 0)
    Add-PlanCheck "$mode`: no lot used by a need it cannot serve" "$($bad.eligible) ineligible" ($bad.eligible -eq 0)
    Add-PlanCheck "$mode`: no delivery used before it arrives" "$($bad.arrival) early" ($bad.arrival -eq 0)

    $short = $report.totals.shortfallBaskets
    $elapsedNow = Test-Elapsed $report
    Add-PlanCheck "$mode`: elapsed demand at asOf" $elapsedNow.Text $elapsedNow.Ok

    $noMargin = Get-Plan "readiness?mode=$mode&asOf=$day&minDays=0"
    $bad = Test-Readiness $noMargin
    Add-PlanCheck "$mode`: minDays 0 does not increase shortfall" "$($noMargin.totals.shortfallBaskets) with 0, $short with $days" (
        $noMargin.totals.shortfallBaskets -le $short -and ($bad.Values | Measure-Object -Sum).Sum -eq 0)

    $otherDay = $dayDate.AddDays(7).ToString('yyyy-MM-dd', $culture)
    $moved = Get-Plan "readiness?mode=$mode&asOf=$otherDay&minDays=$($days + 9)"
    $bad = Test-Readiness $moved
    $elapsedLater = Test-Elapsed $moved
    Add-PlanCheck "$mode`: elapsed demand a week later" $elapsedLater.Text ($elapsedLater.Ok -and $moved.elapsed.tranches -gt 0)
    $old = Get-Plan "readiness?mode=$mode&asOf=$day&minDays=$days&spread=none&includePast=1"
    $badOld = Test-Readiness $old
    Add-PlanCheck "$mode`: spread none with includePast 1 holds the same rules" "$(@($old.timeline).Count) rows" (
        @($old.timeline).Count -eq $demandRows.Count -and ($badOld.Values | Measure-Object -Sum).Sum -eq 0)
    Add-PlanCheck "$mode`: new asOf and minDays change the numbers" "$($moved.totals.buildableBaskets) buildable and $($moved.totals.revenueAtRisk) at risk, against $($report.totals.buildableBaskets) and $($report.totals.revenueAtRisk)" (
        $moved.totals.revenueAtRisk -ne $report.totals.revenueAtRisk -and $moved.totals.buildableBaskets -ne $report.totals.buildableBaskets -and
        ($bad.Values | Measure-Object -Sum).Sum -eq 0)
}

$promisedRisk = $reports['promised'].totals.revenueAtRisk
$adjustedRisk = $reports['riskAdjusted'].totals.revenueAtRisk
Add-PlanCheck 'promised revenue at risk <= riskAdjusted' "$promisedRisk against $adjustedRisk" ($promisedRisk -le $adjustedRisk)
$effect = $reports['riskAdjusted'].supplierLatenessEffect
Add-PlanCheck 'supplier lateness effect is the difference' "$($effect.difference)" ([math]::Abs([decimal]$effect.difference - ([decimal]$adjustedRisk - [decimal]$promisedRisk)) -lt 0.005)

# in-transit shipments past their requested date, straight from the file
$lateInTransit = @($supply | Where-Object { -not $_.DeliveryDate -and [string]::CompareOrdinal($_.ETA, $_.RequestedDeliveryDate) -gt 0 } | ForEach-Object { $_.ID } | Sort-Object)

# suppliers: expected delay, time from order to delivery, and shipments gone past their ETA
$placed = @{}; Import-Csv "$DataDir\purchaseOrders.csv" | ForEach-Object { $placed[$_.ID] = $_.PlacedDate.Substring(0, 10) }
$orderOf = @{}; Import-Csv "$DataDir\supplyShipmentLines.csv" | ForEach-Object { $orderOf[$_.ShipmentId] = $_.OrderId }
$history = @{}; $quiet = @{}
foreach ($s in $supply) {
    if (-not $history.ContainsKey($s.SupplierId)) { $history[$s.SupplierId] = @{ delivered = 0; daysLate = 0; lead = New-Object System.Collections.Generic.List[int] }; $quiet[$s.SupplierId] = 0 }
    $record = $history[$s.SupplierId]
    if ($s.DeliveryDate -and [string]::CompareOrdinal($s.DeliveryDate.Substring(0, 10), $day) -le 0) {
        $record.delivered++
        $arrivedOn = [datetime]$s.DeliveryDate.Substring(0, 10)
        if ([string]::CompareOrdinal($s.DeliveryDate, $s.RequestedDeliveryDate) -gt 0) { $record.daysLate += ($arrivedOn - [datetime]$s.RequestedDeliveryDate.Substring(0, 10)).Days }
        $record.lead.Add(($arrivedOn - [datetime]$placed[$orderOf[$s.ID]]).Days)
    } elseif (-not $s.DeliveryDate -and [string]::CompareOrdinal($s.ETA.Substring(0, 10), $day) -lt 0) {
        $quiet[$s.SupplierId]++
    }
}
$shortestLead = $null
$wrongDelay = 0
foreach ($id in $history.Keys) {
    $record = $history[$id]
    $sorted = @($record.lead | Sort-Object)
    $middle = [math]::Ceiling(($sorted[[int][math]::Floor(($sorted.Count - 1) / 2)] + $sorted[[int][math]::Floor($sorted.Count / 2)]) / 2)
    if ($null -eq $shortestLead -or $middle -lt $shortestLead) { $shortestLead = $middle }
    # nearest whole day with halves up
    $delay = [int][math]::Floor((2 * $record.daysLate + $record.delivered) / (2 * $record.delivered))
    $row = @($reports['riskAdjusted'].suppliers | Where-Object { $_.supplierId -eq $id })[0]
    if ($row.expectedDelayDays -ne $delay -or $row.medianOrderToDeliveryDays -ne $middle) { $wrongDelay++ }
}
Add-PlanCheck 'expected delay and order-to-delivery days per supplier' "$($history.Count) suppliers, $wrongDelay wrong" ($wrongDelay -eq 0 -and @($reports['riskAdjusted'].suppliers).Count -eq $history.Count)
$arrival = $dayDate.AddDays($shortestLead).ToString('yyyy-MM-dd', $culture)
$wantQuiet = @($quiet.Keys | Where-Object { $quiet[$_] -ge 5 } | ForEach-Object { "$_=$($quiet[$_])" } | Sort-Object) -join ' '

foreach ($mode in 'riskAdjusted', 'promised') {
    $list = Get-Plan "actions?mode=$mode&$base"
    $actions = @($list.actions)
    # decisions move actions to "hidden"; the plan checks look at both
    $every = @($actions) + @($list.hidden | Where-Object { $_ })
    $again = @((Get-Plan "actions?mode=$mode&$base").actions | ForEach-Object { $_.id })
    $ids = @($actions | ForEach-Object { $_.id })
    # severity then money, with write-offs held back until the last shortage is listed
    $unordered = 0
    foreach ($group in $false, $true) {
        $same = @($actions | Where-Object { ($_.type -eq 'WRITE_OFF_OR_SELL') -eq $group })
        for ($i = 1; $i -lt $same.Count; $i++) {
            $a = $same[$i - 1]; $b = $same[$i]
            if ($b.severity -lt $a.severity -or ($b.severity -eq $a.severity -and $b.moneyAtStake -gt $a.moneyAtStake)) { $unordered++ }
        }
    }
    $seenWriteOff = $false; $outranked = 0
    foreach ($a in $actions) {
        if ($a.type -eq 'WRITE_OFF_OR_SELL') { $seenWriteOff = $true }
        elseif ($seenWriteOff -and 'REORDER', 'EXPEDITE' -contains $a.type) { $outranked++ }
    }
    $badShape = @($actions | Where-Object {
        -not ($_.id -and $_.id.StartsWith($_.type + '-') -and $_.severity -ge 1 -and $_.severity -le 5 -and $_.title -and $_.why -and
            $_.evidence -and $_.suggestedOwner -and $_.dueDate -and $_.links -and $_.decision.state) -or ($_.type -eq 'EXPEDITE' -and @($_.evidence.lines).Count -gt 3)
    }).Count
    Add-PlanCheck "$mode`: actions complete, ranked, ids stable" "$($actions.Count) actions, $unordered out of order, $badShape incomplete" (
        $unordered -eq 0 -and $badShape -eq 0 -and @($ids | Sort-Object -Unique).Count -eq $ids.Count -and ($ids -join ' ') -ceq ($again -join ' '))
    Add-PlanCheck "$mode`: no write-off above a shortage" "$outranked shortages below a write-off" ($outranked -eq 0)

    $lines = @($every | Where-Object { $_.type -eq 'EXPEDITE' } | ForEach-Object { $_.evidence.lines })
    $empty = @($lines | Where-Object { -not ($_.savedRevenue -gt 0) -or ($null -ne $_.savedBaskets -and -not ($_.savedBaskets -gt 0)) -or
        -not ($_.ask -match 'ask the supplier to ship|^pull in') }).Count
    Add-PlanCheck "$mode`: every EXPEDITE line saves money" "$($lines.Count) lines, $empty without a saving" ($empty -eq 0)

    $reorders = @($every | Where-Object { $_.type -eq 'REORDER' })
    $wrongArrival = @($reorders | Where-Object { (Format-Day $_.evidence.earliestRealisticArrival) -ne $arrival }).Count
    Add-PlanCheck "$mode`: reorder arrival = asOf + shortest median lead" "$arrival, $wrongArrival of $($reorders.Count) differ" ($wrongArrival -eq 0)

    # decide-by dates, worked out again from the csv files. A call to a supplier has none, and none is made up
    $dated = 0; $undated = 0; $wrongDate = 0
    foreach ($a in $every) {
        $want = $null
        if ($a.type -eq 'REORDER') {
            $want = [datetime]::ParseExact((Format-Day $a.evidence.firstShortDate), 'yyyy-MM-dd', $culture).AddDays(-$shortestLead)
        } elseif ($a.type -eq 'EXPEDITE') {
            $want = [datetime]::ParseExact((Format-Day $a.evidence.firstFixableShortDate), 'yyyy-MM-dd', $culture)
        } elseif ($a.type -eq 'USE_FIRST') {
            $want = [datetime]::ParseExact($lotById[$a.links.lotUids[0]].ExpirationDate.Substring(0, 10), 'yyyy-MM-dd', $culture).AddDays(-($days + $Edge))
        }
        if ($null -eq $want) {
            $undated++
            if ($a.decideBy -or $a.decideByText) { $wrongDate++ }
            continue
        }
        $dated++
        if ($want -lt $dayDate) { $want = $dayDate }
        if ($a.decideBy -ne $want.ToString('yyyy-MM-dd', $culture) -or -not $a.decideByText -or @($a.explain.lines) -ccontains $a.decideByText) { $wrongDate++ }
    }
    Add-PlanCheck "$mode`: decide-by dates match the csv files, none for sell off, write off or a call" "$dated dated, $undated without, $wrongDate wrong" ($dated -gt 0 -and $wrongDate -eq 0)

    $calls = @($every | Where-Object { $_.type -eq 'LATE_SHIPMENT' })
    $haveQuiet = @($calls | ForEach-Object { "$($_.links.supplierIds[0])=$($_.evidence.shipmentsPastEta)" } | Sort-Object) -join ' '
    Add-PlanCheck "$mode`: one supplier call per supplier with 5 or more past ETA" "$($calls.Count) suppliers" ($haveQuiet -eq $wantQuiet)
    $badCall = 0
    foreach ($call in $calls) {
        $supplier = $call.links.supplierIds[0]
        $wantShipments = @($supply | Where-Object { $_.SupplierId -eq $supplier -and -not $_.DeliveryDate -and [string]::CompareOrdinal($_.ETA.Substring(0, 10), $day) -lt 0 } | ForEach-Object { $_.ID } | Sort-Object) -join ' '
        $haveShipments = @($call.evidence.shipments | ForEach-Object { $_.shipmentId } | Sort-Object) -join ' '
        $oldest = ($call.evidence.shipments | Measure-Object -Property daysOverdue -Maximum).Maximum
        $lost = $call.evidence.revenueLostIfNeverArrive
        if ($call.id -ne "LATE_SHIPMENT-$supplier" -or $wantShipments -ne $haveShipments -or $call.evidence.oldestDaysOverdue -ne $oldest -or
            $lost -lt 0 -or $call.moneyAtStake -ne $lost -or ($lost -eq 0 -and $call.severity -ne 5)) { $badCall++ }
    }
    Add-PlanCheck "$mode`: calls list the overdue shipments, stake = revenue lost" "$badCall wrong" ($badCall -eq 0)

    $mismatch = 0
    foreach ($item in $reports[$mode].parts) {
        $reorder = @($every | Where-Object { $_.id -eq "REORDER-$($item.part)" })
        $surplus = @($every | Where-Object { $_.id -eq "WRITE_OFF_OR_SELL-$($item.part)" })
        $ordered = if ($reorder.Count) { $reorder[0].evidence.orderQuantity } else { 0 }
        $unused = if ($surplus.Count) { $surplus[0].evidence.unusedQuantity } else { 0 }
        if ($ordered -ne $item.gapIfPromised -or $unused -ne $item.expireUnused) { $mismatch++ }
    }
    Add-PlanCheck "$mode`: REORDER and write-off match the part table" "$mismatch parts differ" ($mismatch -eq 0)

    $briefing = Get-Plan "briefing?mode=$mode&$base"
    $top = @($actions | Where-Object { $_.decision.state -eq 'undecided' -and -not ($_.type -eq 'LATE_SHIPMENT' -and $_.moneyAtStake -le 0) } |
        Sort-Object @{ Expression = { switch ($_.type) { 'REORDER' { 1 } 'EXPEDITE' { 1 } 'LATE_SHIPMENT' { 2 } 'USE_FIRST' { 3 } default { 4 } } } },
            @{ Expression = { $_.severity } }, @{ Expression = { $_.moneyAtStake }; Descending = $true }, @{ Expression = { $_.id } } |
        Select-Object -First 5)
    $wantIds = @($top | ForEach-Object { $_.id }) -join ' '
    $haveIds = @($briefing.needsDecision | ForEach-Object { $_.id }) -join ' '
    $approved = @($actions | Where-Object { $_.decision.state -eq 'approved' }).Count
    $figure = ([decimal]$reports[$mode].totals.revenueAtRisk).ToString('N2', $culture)
    Add-PlanCheck "$mode`: briefing headlines, decisions and approved" "$($top.Count) to decide, $approved approved" (
        @($briefing.headlines).Count -eq 3 -and $wantIds -ceq $haveIds -and $briefing.approvedCount -eq $approved -and
        $briefing.text.Contains($figure) -and $briefing.text.Contains('Needs your decision') -and $briefing.text.Contains('Approved, waiting for delivery'))
}

# issues, read back through SCO's own API (saved settings)
function Invoke-Post {
    param([string]$Path, $Body)
    $json = if ($Body) { $Body | ConvertTo-Json -Compress } else { '' }
    $reply = Invoke-RestMethod -Method Post -Uri "$BaseUrl/monday-rush/$Path" -Headers $AuthHeader -ContentType 'application/json' -Body $json -TimeoutSec 60
    if ($Path -eq 'settings') {
        # a settings change is worked in by a background job; the checks that follow need it done
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while ((Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60).state -eq 'recalculating' -and $clock.Elapsed.TotalSeconds -lt 600) { Start-Sleep -Milliseconds 250 }
    }
    return $reply
}

function Get-App { param([string]$Path) Invoke-RestMethod -Uri "$BaseUrl/monday-rush/$Path" -Headers $AuthHeader -TimeoutSec 120 }
function Get-Status {
    # the HTTP status of a call, whatever it answers
    param([string]$Method, [string]$Path, $Body = $null)
    try {
        $parameters = @{ Method = $Method; Uri = "$BaseUrl/monday-rush/$Path"; Headers = $AuthHeader; ContentType = 'application/json'; TimeoutSec = 120 }
        if ($null -ne $Body) { $parameters.Body = ($Body | ConvertTo-Json -Compress) }
        $reply = Invoke-RestMethod @parameters
        return @{ Code = 200; Body = $reply }
    } catch {
        return @{ Code = [int]$_.Exception.Response.StatusCode; Body = $null }
    }
}
function Get-OpenIssues {
    $all = @(); $page = 0
    do {
        $batch = Invoke-RestMethod -Uri "$BaseUrl/api/SC/scdata/v1/issues?source=MondayRush&pageSize=1000&pageIndex=$page" -Headers $AuthHeader -TimeoutSec 60
        $batch = @($batch | ForEach-Object { $_ })
        $all += $batch; $page++
    } while ($batch.Count -eq 1000)
    return @($all | Where-Object { $_.status -ne 'closed' })
}

function Get-Issue {
    param([string]$ActionId)
    return Invoke-RestMethod -Uri "$BaseUrl/api/SC/scdata/v1/issues/MR-$ActionId" -Headers $AuthHeader -TimeoutSec 60
}

function Get-OpenKey { return @(Get-OpenIssues | ForEach-Object { "$($_.uid):$($_.severity):$($_.status)" } | Sort-Object) -join ' ' }

Invoke-Post 'actions/sync' $null | Out-Null
$second = Invoke-Post 'actions/sync' $null
Add-PlanCheck 'a second sync changes nothing' "created $($second.created), updated $($second.updated), closed $($second.closed)" (
    $second.created -eq 0 -and $second.updated -eq 0 -and $second.closed -eq 0)

$reply = Get-Plan 'actions'
$current = @($reply.actions)
$eligible = @($current | Where-Object { $_.severity -le 3 -and $_.decision.state -eq 'approved' }) +
    @($current | Where-Object { $_.severity -le 3 -and $_.decision.state -eq 'undecided' })
# at most 5 write-offs, approved then largest; the other types fill what is left of 25
$writeOffs = @($eligible | Where-Object { $_.type -eq 'WRITE_OFF_OR_SELL' } |
    Sort-Object @{ Expression = { $_.decision.state -ne 'approved' } }, @{ Expression = { $_.moneyAtStake }; Descending = $true }, @{ Expression = { $_.id } } |
    Select-Object -First 5)
$wanted = @($writeOffs) + @($eligible | Where-Object { $_.type -ne 'WRITE_OFF_OR_SELL' } | Select-Object -First (25 - $writeOffs.Count))
$open = @(Get-OpenIssues)
Add-PlanCheck 'SCO issues = severity 1 to 3, at most 25' "$($open.Count) open, $($wanted.Count) expected ($($eligible.Count) eligible)" ($open.Count -eq $wanted.Count)
$openWriteOffs = @($open | Where-Object { $_.issueCategory -eq 'WRITE_OFF_OR_SELL' }).Count
Add-PlanCheck 'at most 5 write-off issues' "$openWriteOffs open" ($openWriteOffs -le 5 -and $openWriteOffs -eq $writeOffs.Count)
$every = $current.Count + @($reply.hidden | Where-Object { $_ }).Count
$unexplained = @($second.leftOut | Where-Object { -not $_.reason }).Count
Add-PlanCheck 'sync says what it left out and why' "$(@($second.leftOut).Count) left out of $every" (@($second.leftOut).Count -eq $every - $wanted.Count -and $unexplained -eq 0)
$wrongIssue = 0
foreach ($action in $wanted) {
    $issue = @($open | Where-Object { $_.uid -ceq "MR-$($action.id)" })
    if ($issue.Count -ne 1 -or $issue[0].severity -ne 4 - $action.severity -or -not $action.title.StartsWith($issue[0].description.TrimEnd('.')) -or
        -not $issue[0].issueData.Contains("Owner: $($action.suggestedOwner) | Due: $(Format-Day $action.dueDate)") -or -not $issue[0].issueData.Contains('Links: ')) { $wrongIssue++ }
}
Add-PlanCheck 'one issue per action id, with text and severity' "$wrongIssue wrong (SCO severity = 4 - ours)" ($wrongIssue -eq 0)

# pick an undecided one and reset after, so real decisions are left alone
$subject = @($wanted | Where-Object { $_.decision.state -eq 'undecided' -and -not $_.decision.snoozeEnded -and $_.type -ne 'WRITE_OFF_OR_SELL' } |
    Sort-Object @{ Expression = { $_.type -ne 'REORDER' } }, rank)[0]
if ($subject) {
    $before = Get-OpenKey
    $path = "actions/$($subject.id)/decision"
    try {
        Invoke-Post $path @{ decision = 'approve'; note = 'verify check' } | Out-Null
        $brief = Get-Plan 'briefing'
        Add-PlanCheck 'approve: issue in progress, listed as approved' $subject.id (
            (Get-Issue $subject.id).status -eq 'workflow action triggered' -and @($brief.approved | Where-Object { $_.id -eq $subject.id }).Count -eq 1 -and
            @($brief.needsDecision | Where-Object { $_.id -eq $subject.id }).Count -eq 0)

        Invoke-Post $path @{ decision = 'dismiss'; note = 'verify dismiss note' } | Out-Null
        $after = Get-Plan 'actions'; $brief = Get-Plan 'briefing'; $issue = Get-Issue $subject.id
        Add-PlanCheck 'dismiss: gone from list and briefing, issue closed' $subject.id (
            @($after.actions | Where-Object { $_.id -eq $subject.id }).Count -eq 0 -and @($after.hidden | Where-Object { $_.id -eq $subject.id }).Count -eq 1 -and
            -not $brief.text.Contains($subject.title) -and $issue.status -eq 'closed' -and $issue.resolutionNote.Contains('verify dismiss note'))

        Invoke-Post $path @{ decision = 'snooze'; note = 'verify snooze'; days = 3 } | Out-Null
        $hiddenNow = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $subject.id }).Count -eq 0
        $dayBefore = @((Get-Plan "actions?asOf=$($dayDate.AddDays(2).ToString('yyyy-MM-dd', $culture))").actions | Where-Object { $_.id -eq $subject.id }).Count
        $onDate = @((Get-Plan "actions?asOf=$($dayDate.AddDays(3).ToString('yyyy-MM-dd', $culture))").actions | Where-Object { $_.id -eq $subject.id })
        Add-PlanCheck 'snooze: hidden until its date, then undecided' "3 days from $day" (
            $hiddenNow -and $dayBefore -eq 0 -and $onDate.Count -eq 1 -and $onDate[0].decision.state -eq 'undecided')
    } finally {
        Invoke-Post $path @{ decision = 'reset' } | Out-Null
    }
    Add-PlanCheck 'reset puts the issues back as they were' 'open issues compared' ((Get-OpenKey) -ceq $before)

    $codes = foreach ($try in @(@('actions/REORDER-NOPE/decision', 'approve'), @($path, 'maybe'))) {
        try { Invoke-Post $try[0] @{ decision = $try[1] } | Out-Null; 200 } catch { [int]$_.Exception.Response.StatusCode }
    }
    Add-PlanCheck 'unknown action 404, unknown decision 400' ($codes -join ' and ') (($codes -join ' ') -eq '404 400')

    # undo: the action waits again and its issue is back where it was
    $statusFirst = (Get-Issue $subject.id).status
    $newest = @((Get-App 'decisions?limit=1').decisions)
    $mark = if ($newest.Count) { [int]$newest[0].entry } else { 0 }
    try {
        Invoke-Post $path @{ decision = 'approve'; note = 'verify undo' } | Out-Null
        $undone = Invoke-Post 'decisions/undo' @{ id = $subject.id }
        $brief = Get-Plan 'briefing'
        Add-PlanCheck 'undo: approve then undo gives back the issue status and the waiting list' $subject.id (
            $undone.undone -and $undone.message.StartsWith('Undone: Approved') -and (Get-Issue $subject.id).status -eq $statusFirst -and
            @($brief.needsDecision | Where-Object { $_.id -eq $subject.id }).Count -eq 1 -and @($brief.approved | Where-Object { $_.id -eq $subject.id }).Count -eq 0 -and
            (Get-OpenKey) -ceq $before)

        Invoke-Post $path @{ decision = 'dismiss'; note = 'verify undo' } | Out-Null
        $undone = Invoke-Post 'decisions/undo' @{ id = $subject.id }
        $after = Get-Plan 'actions'
        Add-PlanCheck 'undo: dismiss then undo' $subject.id (
            $undone.undone -and $undone.message.StartsWith('Undone: Dismissed') -and (Get-Issue $subject.id).status -eq $statusFirst -and
            @($after.actions | Where-Object { $_.id -eq $subject.id }).Count -eq 1 -and @($after.hidden | Where-Object { $_.id -eq $subject.id }).Count -eq 0 -and
            (Get-OpenKey) -ceq $before)

        Invoke-Post $path @{ decision = 'snooze'; note = 'verify undo'; days = 3 } | Out-Null
        $hiddenNow = @((Get-Plan 'actions').hidden | Where-Object { $_.id -eq $subject.id }).Count -eq 1
        $undone = Invoke-Post 'decisions/undo' @{ id = $subject.id }
        $back = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $subject.id })
        Add-PlanCheck 'undo: snooze then undo clears the snooze date' $subject.id (
            $hiddenNow -and $undone.undone -and $undone.message.StartsWith('Undone: Snoozed') -and $back.Count -eq 1 -and $back[0].decision.state -eq 'undecided' -and
            -not $back[0].decision.until -and -not $back[0].decision.snoozeEnded -and (Get-Issue $subject.id).status -eq $statusFirst -and (Get-OpenKey) -ceq $before)

        $nothing = Invoke-Post 'decisions/undo' @{ id = $subject.id }
        Add-PlanCheck 'undo twice: the second says there is nothing to undo' $nothing.message (
            $nothing.undone -eq $false -and $nothing.message -ceq 'There is nothing to undo.' -and (Get-OpenKey) -ceq $before)

        # the log holds the three decisions above, newest first, all from the page and all undone
        $entries = @((Get-App 'decisions').decisions | Where-Object { $_.entry -gt $mark })
        $kinds = ($entries | ForEach-Object { $_.decision }) -join ' '
        $times = @($entries | ForEach-Object { $_.time })
        $sorted = @($times | Sort-Object -Descending)
        Add-PlanCheck 'decision log: newest first, with channel and undone' $kinds (
            $kinds -eq 'snoozed dismissed approved' -and @($entries | Where-Object { $_.channel -eq 'page' -and $_.undone -eq $true -and $_.actionId -ceq $subject.id -and $_.action -ceq $subject.title }).Count -eq 3 -and
            ($times -join ' ') -ceq ($sorted -join ' '))
        $one = @((Get-App 'decisions?limit=1').decisions)
        $two = @((Get-App 'decisions?limit=2').decisions)
        $badLimits = foreach ($limit in '0', '201', 'abc') { (Get-Status 'GET' "decisions?limit=$limit").Code }
        Add-PlanCheck 'decision log: the limit works and a bad one is refused' "1, 2, $($badLimits -join ' ')" (
            $one.Count -eq 1 -and $one[0].entry -eq $entries[0].entry -and $two.Count -eq 2 -and $two[1].entry -eq $entries[1].entry -and ($badLimits -join ' ') -eq '400 400 400')
    } finally {
        Invoke-Post $path @{ decision = 'reset' } | Out-Null
    }

    # an action that has left the plan cannot be undone, and nothing changes. A held lot takes its use-first action out of the plan
    $leaving = @($current | Where-Object { $_.type -eq 'USE_FIRST' -and $_.decision.state -eq 'undecided' })[0]
    if ($leaving) {
        $leavingLot = $leaving.links.lotUids[0]
        try {
            Invoke-Post "actions/$($leaving.id)/decision" @{ decision = 'approve'; note = 'verify undo' } | Out-Null
            Get-Status 'POST' 'holds' @{ lotId = $leavingLot; reason = 'verify undo' } | Out-Null
            $listedNow = Get-Plan 'actions'
            $gone = @($listedNow.actions | Where-Object { $_.id -eq $leaving.id }).Count -eq 0 -and @($listedNow.hidden | Where-Object { $_.id -eq $leaving.id }).Count -eq 0
            $keyHeld = Get-OpenKey
            $refused = Get-Status 'POST' 'decisions/undo' @{ id = $leaving.id }
            $newest = @((Get-App 'decisions?limit=1').decisions)[0]
            Add-PlanCheck 'undo: an action that left the plan is refused and nothing changes' "HTTP $($refused.Code)" (
                $gone -and $refused.Code -eq 404 -and (Get-OpenKey) -ceq $keyHeld -and $newest.actionId -ceq $leaving.id -and $newest.undone -eq $false)
        } finally {
            Get-Status 'DELETE' "holds/$leavingLot" | Out-Null
            Invoke-Post "actions/$($leaving.id)/decision" @{ decision = 'reset' } | Out-Null
        }
    }
}

# ---------------------------------------------------------------------------------------------
# timed sync, and a settings change reaching the issues on its own
$tasks = [int]@(Invoke-Sql "SELECT COUNT(*) AS n FROM %SYS.Task WHERE Name = 'MondayRush action sync' AND StartDate <= CURRENT_DATE")[0].n
Add-PlanCheck 'one sync task, already started' "$tasks found" ($tasks -eq 1)
# decisions outlive a mode change, so this is safe with stored ones
$had = (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60).mode
$other = if ($had -eq 'promised') { 'riskAdjusted' } else { 'promised' }
$before = Get-OpenKey
try {
    Invoke-Post 'settings' @{ mode = $other } | Out-Null
    $again = Invoke-Post 'actions/sync' $null
    Add-PlanCheck 'a settings change syncs by itself' "mode to $other, then sync changed $($again.created + $again.updated + $again.closed)" (
        $again.created + $again.updated + $again.closed -eq 0)
} finally {
    Invoke-Post 'settings' @{ mode = $had } | Out-Null
}
Add-PlanCheck 'and the issues come back with the old setting' 'open issues compared' ((Get-OpenKey) -ceq $before)

# ---------------------------------------------------------------------------------------------
# weather. runs in replay with a short storm, then puts the old mode back
function Send-Weather {
    param([string]$Path, $Body)
    return Invoke-Post "weather/$Path" $Body
}

function Get-WeatherIssues {
    param([string]$Location)
    $batch = Invoke-RestMethod -Uri "$BaseUrl/api/SC/scdata/v1/issues?source=MondayRush-weather&pageSize=1000" -Headers $AuthHeader -TimeoutSec 60
    return @($batch | ForEach-Object { $_ } | Where-Object { $_.status -ne 'closed' -and $_.impactedObjectId -eq $Location })
}

# the series point at or before a time, read straight from the file
$series = @(Import-Csv "$Root\data\weather-replay.csv")
function Get-Expected {
    param([string]$Location, [string]$Time)
    $found = $null
    foreach ($point in $series) {
        if ($point.locationId -eq $Location -and [string]::CompareOrdinal($point.time, $Time) -le 0) { $found = $point }
    }
    return $found
}

function Format-Stamp {
    param($Value)
    if ($Value -is [datetime]) { return $Value.ToString('yyyy-MM-dd HH:mm:ss', $culture) }
    return ([string]$Value).Replace('T', ' ').Substring(0, 19)
}

function Get-ReadingCount { return [int]@(Invoke-Sql 'SELECT COUNT(*) AS n FROM SC_Data.WeatherReading')[0].n }

$was = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/weather/latest" -Headers $AuthHeader -TimeoutSec 60
$items = @(Invoke-Sql "SELECT Name FROM Ens_Config.Item WHERE Name IN ('MondayRush.WeatherService', 'MondayRush.WeatherSaver', 'MondayRush.HumidityAnalysis', 'SC.Core.BP.Service.SingleIssueBS') AND Enabled = 1").Count
Add-PlanCheck 'weather production items in place' "$items of 4 enabled" ($items -eq 4)
try {
    # the checks below read the made-up series from the file, so replay plays that one here.
    # the recorded week has its own checks right after
    $first = Send-Weather 'mode' @{ mode = 'replay'; source = 'synthetic' }
    Add-PlanCheck 'weather source can be switched to the made-up series' "$($first.replaySource)" ($first.replaySource -eq 'synthetic')
    $rows = Get-ReadingCount
    $second = Send-Weather 'poll' $null
    $location = $first.readings[0].locationId
    $point = Get-Expected $location (Format-Stamp $first.replayTime)
    $shown = { param($r) "$($r.locationId) $(Format-Stamp $r.readingTime) $($r.relativeHumidity) $($r.temperature)" }
    $a = @($first.readings | ForEach-Object { & $shown $_ }) -join ';'
    $b = @($second.readings | ForEach-Object { & $shown $_ }) -join ';'
    Add-PlanCheck 'replay readings equal the file, same on a second poll' "$location $($point.relativeHumidity)% at $($point.time)" (
        $a -ceq $b -and $first.readings[0].relativeHumidity -eq [double]$point.relativeHumidity -and (Format-Stamp $first.readings[0].readingTime) -eq $point.time)
    Add-PlanCheck 'a repeat poll adds no rows' "$rows rows" ((Get-ReadingCount) -eq $rows)

    $asOfText = (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60).asOf
    Add-PlanCheck 'replay time is 08:00 on asOf' "$(Format-Stamp $first.replayTime)" ((Format-Stamp $first.replayTime) -eq "$asOfText 08:00:00")
    $weekStart = [datetime]::ParseExact($asOfText, 'yyyy-MM-dd', $culture).AddDays(-7).ToString('yyyy-MM-dd', $culture) + ' 08:00:00'
    $inWeek = @($series | Where-Object { [string]::CompareOrdinal($_.time, $weekStart) -ge 0 -and [string]::CompareOrdinal($_.time, "$asOfText 08:00:00") -le 0 }).Count
    $held = [int]@(Invoke-Sql "SELECT COUNT(*) AS n FROM SC_Data.WeatherReading WHERE source = 'replay-feed'")[0].n
    Add-PlanCheck 'replay holds the week up to asOf and nothing else' "$held rows, $inWeek in the file" ($held -eq $inWeek)

    $facts = (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/health" -Headers $AuthHeader -TimeoutSec 120).cubeFacts.MrWeatherCube
    Add-PlanCheck 'MrWeatherCube holds every reading' "$facts facts, $rows rows" ($facts -eq $rows)
    $kpi = (Get-Kpi 'MR_HighHumidity' 'location')[$location].value
    Add-PlanCheck 'MR_HighHumidity shows the latest reading' "$kpi" ($kpi -eq [double]$point.relativeHumidity)

    $storm = Send-Weather 'storm' @{ locationId = $location }
    $one = @(Get-WeatherIssues $location)
    Add-PlanCheck 'storm opens one issue for the location' "$($one.Count) open, severity $($one[0].severity)" (
        $one.Count -eq 1 -and $one[0].severity -eq 3 -and $storm.readings[0].issueOpen)
    Send-Weather 'poll' $null | Out-Null
    Send-Weather 'poll' $null | Out-Null
    $still = @(Get-WeatherIssues $location)
    Add-PlanCheck 'two more polls, still the same single issue' "$($still.Count) open" ($still.Count -eq 1 -and $still[0].uid -ceq $one[0].uid)

    # the demo list again, worked out from the products file
    $damp = @{}
    Import-Csv "$DataDir\products.csv" | Where-Object { $_.Category -in 'Candy', 'Cookies', 'Beverage', 'Snacks' } | ForEach-Object { $damp[$_.ID] = $true }
    $during = Get-Plan 'readiness'
    $flagged = @($during.parts | Where-Object { $_.humidityRisk }).Count
    $today = (Format-Day $during.asOf) + ' 00:00:00'
    $stocked = @($lotById.Values | Where-Object { $_.LocationId -eq $location -and [double]::Parse($_.Quantity, $culture) -gt 0 -and [string]::CompareOrdinal($_.ExpirationDate, $today) -ge 0 } |
        ForEach-Object { $_.ProductId } | Sort-Object -Unique | Where-Object { $referenceNeed.ContainsKey($_) -and $damp.ContainsKey($_) }).Count
    Add-PlanCheck 'readiness flags the parts stored there' "$flagged flagged, $stocked expected" ($flagged -eq $stocked)
    Add-PlanCheck 'briefing carries a humidity line' $location ((Get-Plan 'briefing').humidityLine -match [regex]::Escape($location))

    # SCO picks the request up on its next pass; reset only after it has run
    $analysis = $null
    for ($try = 0; $try -lt 30; $try++) {
        $analysis = (Invoke-RestMethod -Uri "$BaseUrl/api/SC/scdata/v1/issues/$($one[0].uid)" -Headers $AuthHeader -TimeoutSec 60).latestAnalysis
        if ($analysis.status -in 'completed', 'failed') { break }
        Start-Sleep -Seconds 5
    }
    Add-PlanCheck 'issue analysis completes with lots, baskets and owner' "$($analysis.status)" (
        $analysis.status -eq 'completed' -and $analysis.impactAnalysis -match 'unexpired damp-sensitive lots there' -and $analysis.impactAnalysis -match 'soonest expiry' -and
        $analysis.impactAnalysis -match 'baskets' -and $analysis.recommendation -match '^Warehouse lead' -and $analysis.severity -eq 3)

    $reset = Send-Weather 'storm' @{ reset = $true }
    $point = Get-Expected $location (Format-Stamp $reset.replayTime)
    $expectedOpen = [int]([double]$point.relativeHumidity -ge 75)
    $left = @(Get-WeatherIssues $location).Count
    Add-PlanCheck 'reset closes the issue when the reading is below 75' "$($point.relativeHumidity)%, $left open" ($left -eq $expectedOpen)
    $afterFlags = @((Get-Plan 'readiness').parts | Where-Object { $_.humidityRisk }).Count
    Add-PlanCheck 'and the part flags follow' "$afterFlags flagged" (($afterFlags -gt 0) -eq ($expectedOpen -eq 1))
} finally {
    if ($was.baseMode -eq 'live') { Send-Weather 'mode' @{ mode = 'live' } | Out-Null }
    if ($was.stormLocation) { Send-Weather 'storm' @{ locationId = $was.stormLocation } | Out-Null }
}

# the recorded week: one real week of hourly humidity (Open-Meteo archive), played as the week of
# Monday 2026-12-07 and repeated every week. Expected values are read from the file with the same rule
$recordedRows = @(Import-Csv "$Root\data\weather\recorded-week.csv")
$recordedAnchor = [datetime]::ParseExact('2026-12-07', 'yyyy-MM-dd', $culture)
function Get-RecordedPoint {
    param([string]$Location, [string]$At)
    $mine = @($recordedRows | Where-Object { $_.locationId -eq $Location } | Sort-Object time)
    $moment = [datetime]::ParseExact($At, 'yyyy-MM-dd HH:mm:ss', $culture)
    $hours = [int][math]::Floor(($moment - $recordedAnchor).TotalHours)
    return $mine[(($hours % $mine.Count) + $mine.Count) % $mine.Count]
}
$script:lastChange = @{ answered = 0.0; ready = 0.0 }
function Send-Slow {
    # A settings change answers at once and the cubes, issues and plan are redone in the background.
    # This waits for that to finish, the way the page does, and keeps both times in $script:lastChange
    param([string]$Path, $Body)
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $reply = Invoke-RestMethod -Method Post -Uri "$BaseUrl/monday-rush/$Path" -Headers $AuthHeader -ContentType 'application/json' -Body ($Body | ConvertTo-Json -Compress) -TimeoutSec 600
    $script:lastChange.answered = $clock.Elapsed.TotalSeconds
    if ($Path -eq 'settings') {
        while ((Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60).state -ne 'ready' -and $clock.Elapsed.TotalSeconds -lt 600) { Start-Sleep -Milliseconds 250 }
    }
    $script:lastChange.ready = $clock.Elapsed.TotalSeconds
    return $reply
}

$savedAsOf = (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60).asOf
try {
    $current = Send-Weather 'mode' @{ source = 'recorded' }
    $location = $current.readings[0].locationId
    $recordedNow = Get-RecordedPoint $location (Format-Stamp $current.replayTime)
    Write-Host "  weather source in use: $($current.replaySource) ($($current.attribution))"
    Add-PlanCheck 'replay plays the recorded week and says so' "$($current.replaySource), $(if ($current.attribution) { 'credit line shown' } else { 'no credit' })" (
        $current.replaySource -eq 'recorded' -and $current.attribution -match 'Open-Meteo\.com' -and $current.attribution -match 'CC BY 4\.0')
    Add-PlanCheck 'recorded readings equal the file, shifted to asOf' "$location $($recordedNow.relativeHumidity)% at $(Format-Stamp $current.replayTime)" (
        $current.readings[0].relativeHumidity -eq [double]$recordedNow.relativeHumidity -and (Format-Stamp $current.readings[0].readingTime) -eq (Format-Stamp $current.replayTime))
    $windowStart = [datetime]::ParseExact((Format-Stamp $current.replayTime), 'yyyy-MM-dd HH:mm:ss', $culture).AddDays(-7)
    $wanted = 7 * 24 + 1
    $heldNow = [int]@(Invoke-Sql "SELECT COUNT(*) AS n FROM SC_Data.WeatherReading WHERE source = 'replay-feed'")[0].n
    Add-PlanCheck 'recorded replay holds the week up to asOf and nothing else' "$heldNow rows, $wanted expected" ($heldNow -eq $wanted)
    Add-PlanCheck 'the default asOf morning is calm in the recorded week' "$($recordedNow.relativeHumidity)%" (
        [double]$recordedNow.relativeHumidity -lt 75 -and -not $current.readings[0].issueOpen)

    # a Tuesday at 08:00 is the recorded spike, through the whole path: adapter, cube, KPI, SCO issue
    Send-Slow 'settings' @{ asOf = '2026-12-08' } | Out-Null
    Add-PlanCheck ('a date change answers within {0:N0}s' -f $settingsLimit) ('{0:N2}s' -f $script:lastChange.answered) ($script:lastChange.answered -lt $settingsLimit)
    Add-PlanCheck ('and the new figures are ready within {0:N0}s' -f $refreshLimit) ('{0:N1}s' -f $script:lastChange.ready) ($script:lastChange.ready -lt $refreshLimit)
    # asked at once, with no waiting of our own, every figure is for the new date and equals a what-if for that date
    $straight = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/readiness" -Headers $AuthHeader -TimeoutSec 120
    $whatIf = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/readiness?asOf=2026-12-08" -Headers $AuthHeader -TimeoutSec 120
    Add-PlanCheck 'a read right after the change is not stale' "$($straight.asOf), packable $($straight.totals.buildableBaskets)" (
        $straight.asOf -eq '2026-12-08' -and ($straight.totals | ConvertTo-Json -Compress) -eq ($whatIf.totals | ConvertTo-Json -Compress) -and
        (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/kpis/summary" -Headers $AuthHeader -TimeoutSec 120).asOf -eq '2026-12-08')
    $spike = Send-Weather 'poll' $null
    $peak = Get-RecordedPoint $location (Format-Stamp $spike.replayTime)
    $reading = $spike.readings[0]
    $opened = @(Get-WeatherIssues $location)
    Add-PlanCheck 'the recorded spike is read on Tuesday 2026-12-08' "$($reading.relativeHumidity)% (file $($peak.relativeHumidity)%), $($reading.level)" (
        $reading.relativeHumidity -eq [double]$peak.relativeHumidity -and $reading.level -eq 'critical' -and $reading.source -eq 'replay-feed')
    Add-PlanCheck 'and it opens one SCO issue for the warehouse' "$($opened.Count) open" ($opened.Count -eq 1 -and $reading.issueOpen)
    $peakKpi = (Get-Kpi 'MR_HighHumidity' 'location')[$location].value
    Add-PlanCheck 'MR_HighHumidity shows the recorded spike' "$peakKpi" ($peakKpi -eq [double]$peak.relativeHumidity)
} finally {
    Send-Slow 'settings' @{ asOf = $savedAsOf } | Out-Null
    $back = Send-Weather 'poll' $null
    $left = @(Get-WeatherIssues $back.readings[0].locationId).Count
}
Add-PlanCheck 'back on the saved date the recorded morning closes the issue' "$left open" ($left -eq 0)
# leave the source the way it was found
if ($was.replaySource -and $was.replaySource -ne 'recorded') { Send-Weather 'mode' @{ source = $was.replaySource } | Out-Null }

# a planning call that is not in any cache (a day limit nobody asked for yet), the way the first call after a start would be
# the background warm-up that follows a settings change shares the slack lock: reading it waits until that is done,
# so it does not compete with the call timed below
Invoke-RestMethod -Uri "$BaseUrl/monday-rush/slack" -Headers $AuthHeader -TimeoutSec 120 | Out-Null
# one warm-up call for another day limit, so that only the cache is missing in the timed ones
foreach ($path in 'readiness?minDays=22', 'actions?minDays=22') {
    Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/monday-rush/$path" -Headers $AuthHeader -TimeoutSec 120 | Out-Null
}
$coldTimes = foreach ($path in 'readiness?minDays=23', 'actions?minDays=23') {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    # the raw request: reading the JSON into objects is slow in Windows PowerShell and is not what is timed
    Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/monday-rush/$path" -Headers $AuthHeader -TimeoutSec 120 | Out-Null
    $clock.Elapsed.TotalSeconds
}
Add-PlanCheck ('a first planning call, in no cache, answers within {0:N0}s' -f $coldLimit) ('readiness {0:N1}s, actions {1:N1}s' -f $coldTimes[0], $coldTimes[1]) (($coldTimes | Measure-Object -Maximum).Maximum -lt $coldLimit)

# delivery slack: the plan run again with one supplier's open deliveries pushed back
function Get-Slack { param([string]$Supplier, [int]$Late) Get-App "slack?supplier=$Supplier&days=$Late" }
function Get-PlanTotals { $r = (Get-Plan 'readiness').totals; return "$($r.plannedBaskets)/$($r.buildableBaskets)/$($r.revenueAtRisk)" }

$planNowTotals = (Get-Plan 'readiness').totals
$slackClock = [Diagnostics.Stopwatch]::StartNew()
$slackAll = Get-App 'slack'
$slackTook = $slackClock.Elapsed.TotalSeconds
$slackAgain = Get-App 'slack'
$slackIds = @($slackAll.suppliers | ForEach-Object { $_.supplierId })
$supplierRows = @(Import-Csv "$DataDir\suppliers.csv").Count
Add-PlanCheck 'slack answers every supplier in time, then from the cache' ("{0} suppliers, {1:N1} s, then cached {2}" -f $slackIds.Count, $slackTook, $slackAgain.cached) (
    $slackIds.Count -eq $supplierRows -and $slackTook -lt $slackLimit -and $slackAgain.cached -eq $true)
Add-PlanCheck 'slack starts from the plan on the page' "$($slackAll.today.packable) of $($slackAll.today.planned)" (
    $slackAll.today.planned -eq $planNowTotals.plannedBaskets -and $slackAll.today.packable -eq $planNowTotals.buildableBaskets -and [math]::Abs([double]$slackAll.today.revenueAtRisk - [double]$planNowTotals.revenueAtRisk) -lt 0.005)
$slackZero = @($slackIds | ForEach-Object { Get-Slack $_ 0 })
Add-PlanCheck 'no extra delay changes nothing, for every supplier' "$($slackZero.Count) suppliers" (
    @($slackZero | Where-Object { $_.change -ne 0 -or $_.packable -ne $planNowTotals.buildableBaskets }).Count -eq 0)
$slackMonotone = $true
foreach ($id in $slackIds) {
    $slackCurve = @(0, 1, 2, 3, 5, 7, 10, 14 | ForEach-Object { (Get-Slack $id $_).packable })
    for ($i = 1; $i -lt $slackCurve.Count; $i++) { if ($slackCurve[$i] -gt $slackCurve[$i - 1]) { $slackMonotone = $false } }
}
Add-PlanCheck 'more delay never packs more baskets' "$($slackIds.Count) suppliers, 8 delays each" $slackMonotone
$slackConsistent = $true
foreach ($slackItem in $slackAll.suppliers) {
    $staysAtSlack = (Get-Slack $slackItem.supplierId $slackItem.slackDays).change -eq 0
    $breaksAfter = $slackItem.slackAtLeast -or ((Get-Slack $slackItem.supplierId ($slackItem.slackDays + 1)).change -lt 0)
    $zeroFlag = $slackItem.zeroSlack -eq (($slackItem.slackDays -eq 0) -and -not $slackItem.slackAtLeast)
    if (-not ($staysAtSlack -and $breaksAfter -and $zeroFlag)) { $slackConsistent = $false }
}
Add-PlanCheck "each supplier's slack is the last day with no loss" 'checked at slack and slack + 1' $slackConsistent
$weakestRow = $slackAll.suppliers | Where-Object { $_.supplierId -eq $slackAll.weakest }
$leastSlack = ($slackAll.suppliers | Measure-Object -Property slackDays -Minimum).Minimum
Add-PlanCheck 'the weakest supplier has the least slack' "$($slackAll.weakest) with $($weakestRow.slackDays) days" ($weakestRow.slackDays -eq $leastSlack)

# one case worked out by hand from the files: on the contest data at the default settings Harvest Hollow Nut Co.
# (SUP-0004) has 1 day of slack, 2 days late loses 127 baskets, and the first basket to fail is the
# Chocolate Deluxe Basket, which needs PART008. The files show SUP-0004 has open order lines for PART008
$savedMode = (Get-App 'settings').mode
if ($day -eq '2026-12-11' -and $days -eq 21 -and $savedMode -eq 'riskAdjusted') {
    $slackCase = Get-Slack 'SUP-0004' 2
    $poById = @{}; Import-Csv "$DataDir\purchaseOrders.csv" | ForEach-Object { $poById[$_.ID] = $_ }
    $suppliesPart = @(Import-Csv "$DataDir\purchaseOrderLines.csv" | Where-Object {
        $_.ProductId -eq 'PART008' -and $poById[$_.OrderId].SupplierId -eq 'SUP-0004' -and $poById[$_.OrderId].Status -in 'Open', 'PartialShip', 'FullShip' }).Count -gt 0
    $supplier4 = $slackAll.suppliers | Where-Object { $_.supplierId -eq 'SUP-0004' }
    Add-PlanCheck 'hand-checked case: SUP-0004 is 2 days late' ("{0} baskets lost, slack {1}, first to fail {2} on {3}" -f (-$slackCase.change), $supplier4.slackDays, $slackCase.firstFailingBasket.limitingPart, $slackCase.firstFailingBasket.needDate) (
        $slackCase.change -eq -127 -and $slackCase.packable -eq 7075 -and $supplier4.slackDays -eq 1 -and $slackCase.firstFailingBasket.limitingPart -eq 'PART008' -and $suppliesPart -and $slackCase.firstFailingBasket.basket -eq 'Chocolate Deluxe Basket')
} else {
    Write-Host "  slack case worked out for the default settings, not run at $day, $days days, $savedMode"
}
$noSupplier = (Get-Status 'GET' 'slack?supplier=SUP-9999&days=1').Code
$noDays = (Get-Status 'GET' 'slack?supplier=SUP-0004&days=15').Code
Add-PlanCheck 'slack refuses an unknown supplier and too many days' "HTTP $noSupplier and $noDays" ($noSupplier -eq 404 -and $noDays -eq 400)

# quality holds. A hold takes a lot out of the plan only; the checks put holds on, compare, and
# take every hold off again in the finally
function Get-PlanNumbers {
    $r = Get-Plan 'readiness'
    $baskets = @($r.baskets | ForEach-Object { "$($_.productId):$($_.planned):$($_.buildable)" }) -join ';'
    return "$($r.totals.plannedBaskets)/$($r.totals.buildableBaskets)/$($r.totals.revenueAtRisk)|$baskets|$(@((Get-Plan 'actions').actions).Count)"
}
$startHolds = (Get-App 'holds').count
Add-PlanCheck 'no quality holds before the checks start' "$startHolds on hold" ($startHolds -eq 0)
$beforePlan = Get-PlanNumbers
$beforeBuildable = (Get-Plan 'readiness').totals.buildableBaskets
$beforeNext = Get-App 'lots/next?item=PART008'
$today = "$day 00:00:00"
$stock008 = @($lotById.Values | Where-Object { $_.ProductId -eq 'PART008' -and [double]::Parse($_.Quantity, $culture) -gt 0 -and [string]::CompareOrdinal($_.ExpirationDate, $today) -ge 0 } | ForEach-Object { $_.id })
try {
    $firstLot = $beforeNext.lot.uid
    $placedHold = Get-Status 'POST' 'holds' @{ lotId = $firstLot; reason = 'verify' }
    $skippedNow = Get-App 'lots/next?item=PART008'
    $namedHeld = @($skippedNow.skipped | Where-Object { $_.uid -eq $firstLot -and $_.reason -eq 'held' }).Count -gt 0
    Add-PlanCheck 'next-lot skips the held lot and says so' "held $($firstLot.Substring(0, 8)), now $($skippedNow.lot.uid.Substring(0, 8))" (
        $placedHold.Code -eq 200 -and $skippedNow.lot.uid -ne $firstLot -and $namedHeld -and $skippedNow.why -match 'on quality hold')
    $sameHold = Get-Status 'POST' 'holds' @{ lotId = $firstLot; reason = 'again' }
    $holdCount = (Get-App 'holds').count
    Add-PlanCheck 'holding twice is the same hold' "alreadyHeld $($sameHold.Body.alreadyHeld), count $holdCount" ($sameHold.Code -eq 200 -and $sameHold.Body.alreadyHeld -eq $true -and $holdCount -eq 1 -and $sameHold.Body.reason -eq 'verify')
    $releasedLot = Get-Status 'DELETE' "holds/$firstLot"
    $backNext = Get-App 'lots/next?item=PART008'
    Add-PlanCheck 'release gives the same next lot back' "$($firstLot.Substring(0, 8)) then $($backNext.lot.uid.Substring(0, 8))" ($releasedLot.Code -eq 200 -and $backNext.lot.uid -eq $firstLot)

    foreach ($uid in $stock008) { Get-Status 'POST' 'holds' @{ lotId = $uid; reason = 'verify' } | Out-Null }
    $heldBuildable = (Get-Plan 'readiness').totals.buildableBaskets
    $holdReport = Get-App 'holds'
    Add-PlanCheck 'holding the PART008 lots changes the plan' "$($stock008.Count) lots, buildable $beforeBuildable to $heldBuildable" (
        $heldBuildable -lt $beforeBuildable -and $holdReport.count -eq $stock008.Count -and $holdReport.impact.basketsChange -eq ($heldBuildable - $beforeBuildable))
    $nothing = Get-App 'lots/next?item=PART008'
    Add-PlanCheck 'with all of them held next-lot has none and says why' "$($nothing.reason)" ($nothing.status -eq 'noUsableLot' -and $nothing.reason -in 'allOnHold', 'expiredTooSoonOrOnHold')
    $goneAll = Get-Status 'DELETE' 'holds'
    $afterPlan = Get-PlanNumbers
    Add-PlanCheck 'release all restores the exact original numbers' ($afterPlan.Split('|')[0] + ', ' + $afterPlan.Split('|')[2] + ' actions') (
        $goneAll.Code -eq 200 -and $afterPlan -ceq $beforePlan -and $goneAll.Body.count -eq $stock008.Count)
    $unknownLot = (Get-Status 'POST' 'holds' @{ lotId = 'no-such-lot' }).Code
    $freeRelease = (Get-Status 'DELETE' "holds/$firstLot").Code
    Add-PlanCheck 'an unknown lot is 404 and releasing a free lot is 404' "HTTP $unknownLot and $freeRelease" ($unknownLot -eq 404 -and $freeRelease -eq 404)
} finally {
    Get-Status 'DELETE' 'holds' | Out-Null
}
$leftHolds = (Get-App 'holds').count
Add-PlanCheck 'every hold is off again' "$leftHolds left" ($leftHolds -eq 0)

# the why of every action, and "what changed". Mark as reviewed keeps one snapshot (the last ten stay)
$actionsNow = @((Get-Plan 'actions').actions)
$badWhy = @($actionsNow | Where-Object { -not ($_.explain -and $_.explain.why -and @($_.explain.lines).Count -ge 1 -and @($_.explain.lines).Count -le 5 -and [decimal]$_.explain.facts.moneyAtStake -eq [decimal]$_.moneyAtStake -and $_.explain.facts.daysUntil -eq $_.daysUntil) })
Add-PlanCheck "every action has a why with at most five lines whose numbers equal the action's" "$($actionsNow.Count) actions, $($badWhy.Count) wrong" ($actionsNow.Count -gt 0 -and $badWhy.Count -eq 0)
$totalsNow = (Get-Plan 'readiness').totals
$marked = Invoke-RestMethod -Method Post -Uri "$BaseUrl/monday-rush/reviewed" -Headers $AuthHeader -ContentType 'application/json' -Body '{}' -TimeoutSec 60
Add-PlanCheck 'Mark as reviewed keeps the plan as it is' "packable $($marked.packable), $($marked.actions) actions" ($marked.packable -eq $totalsNow.buildableBaskets -and $marked.actions -eq $actionsNow.Count)
$quiet = Get-App 'changes'
Add-PlanCheck 'straight after, nothing has changed' "changed $($quiet.changed)" ($quiet.hasSnapshot -and -not $quiet.changed -and $quiet.packable.change -eq 0)
try {
    foreach ($uid in $stock008) { Get-Status 'POST' 'holds' @{ lotId = $uid; reason = 'verify' } | Out-Null }
    $moved = Get-App 'changes'
    $nowPlan = (Get-Plan 'readiness').totals.buildableBaskets
    Add-PlanCheck 'a hold shows in what changed, with the baskets it cost' "$(@($moved.holdsAdded).Count) hold added, packable $($moved.packable.change)" (
        @($moved.holdsAdded).Count -eq $stock008.Count -and $moved.packable.change -eq ($nowPlan - $marked.packable) -and $moved.packable.change -lt 0)
} finally {
    Get-Status 'DELETE' 'holds' | Out-Null
}
$backChanges = Get-App 'changes'
Add-PlanCheck 'releasing it brings what changed back to nothing' "changed $($backChanges.changed)" (-not $backChanges.changed)

$badMode = 0
try { Invoke-RestMethod -Uri "$BaseUrl/monday-rush/readiness?mode=guess" -Headers $AuthHeader -TimeoutSec 60 | Out-Null }
catch { $badMode = [int]$_.Exception.Response.StatusCode }
Add-PlanCheck 'an unknown mode is refused' "HTTP $badMode" ($badMode -eq 400)
Add-PlanCheck ('every planning call under {0} seconds' -f $planLimit) ('slowest {0:N1} s' -f $script:slowest) ($script:slowest -lt $planLimit)

Write-Host "`n== Basket readiness checks (asOf $day, minDays $days)"
$script:planChecks | Format-Table Check, Detail, Result -AutoSize -Wrap | Out-String -Width 200 | Write-Host

Write-Host "`n== IRIS Analytics pivots and dashboard (asOf $day, minDays $days)"
$script:biChecks = New-Object System.Collections.Generic.List[object]

function Add-BiCheck {
    param([string]$Check, [string]$Detail, [bool]$Ok)
    $script:biChecks.Add([pscustomobject]@{ Check = $Check; Detail = $Detail; Result = Get-Verdict $Ok })
}

function Get-Cells {
    param([string]$Name, [string]$Product = '')
    $reply = @(Invoke-Sql "SELECT MondayRush.PivotCells('$Name','$($Product.Replace("'", "''"))') AS cells")[0].cells
    if ($reply -is [string]) { $reply = $reply | ConvertFrom-Json }
    return $reply
}

# the rows that hold anything, as one "name=v1,v2" string
function Format-Rows {
    param($Cells)
    return (@($Cells.rows | Where-Object { $_ -and ($_.values | Measure-Object -Sum).Sum } |
        ForEach-Object { $_.label + '=' + (@($_.values) -join ',') } | Sort-Object) -join '; ')
}

# late orders per basket from the csv files, optionally only orders that touch one part
$orderBaskets = @{}
foreach ($line in Import-Csv "$DataDir\salesOrderLines.csv") {
    if (-not $orderBaskets.ContainsKey($line.OrderId)) { $orderBaskets[$line.OrderId] = @{} }
    $orderBaskets[$line.OrderId][$line.ProductId] = 1
}
function Get-LateByBasket {
    param([string]$Part = '')
    $tally = @{}
    foreach ($o in $orders) {
        $committed = $o.CommittedDeliveryDate.Substring(0, 10)
        $arrived = $lastDelivery[$o.ID]
        $slot = if ($arrived -and [string]::CompareOrdinal($arrived.Substring(0, 10), $committed) -gt 0) { 0 }
            elseif ($o.Status -ne 'Closed' -and [string]::CompareOrdinal($committed, $day) -lt 0) { 1 }
            else { -1 }
        if ($slot -lt 0) { continue }
        $baskets = @($orderBaskets[$o.ID].Keys)
        if ($Part -and -not @($baskets | Where-Object { $bom[$_].ContainsKey($Part) }).Count) { continue }
        foreach ($basket in $baskets) {
            if (-not $tally.ContainsKey($basket)) { $tally[$basket] = @(0, 0) }
            $tally[$basket][$slot]++
        }
    }
    return (@($tally.Keys | ForEach-Object { $productNames[$_] + '=' + ($tally[$_] -join ',') } | Sort-Object) -join '; ')
}

$cells = Get-Cells 'Expiring stock by product and location'
$want = @($stock.Keys | Where-Object { $stock[$_].expiring } | ForEach-Object { $productNames[$_] + '=' + $stock[$_].expiring } | Sort-Object)
Add-BiCheck 'expiring stock pivot = CSV, product by location' "$($want.Count) products with expiring stock" (
    (Format-Rows $cells) -ceq ($want -join '; ') -and (@($cells.columns) -join ' ') -eq 'totalQuantity/LOC-WARE-001')

$cells = Get-Cells 'Late orders by basket'
Add-BiCheck 'late orders pivot = CSV, by basket and reason' "$(@($cells.rows).Count) baskets" (
    (Format-Rows $cells) -ceq (Get-LateByBasket) -and (@($cells.columns) -join ' ') -eq 'Count/DeliveredLate Count/OpenOverdue')

# each late order once, by reason: the figure the Monday page and the KPI MR_LateSalesOrders show
$lateTotal = @{ DeliveredLate = 0; OpenOverdue = 0 }
foreach ($o in $orders) {
    $committed = $o.CommittedDeliveryDate.Substring(0, 10)
    $arrived = $lastDelivery[$o.ID]
    if ($arrived -and [string]::CompareOrdinal($arrived.Substring(0, 10), $committed) -gt 0) { $lateTotal.DeliveredLate++ }
    elseif ($o.Status -ne 'Closed' -and [string]::CompareOrdinal($committed, $day) -lt 0) { $lateTotal.OpenOverdue++ }
}
$cells = Get-Cells 'Late sales orders'
$wantLate = (@($lateTotal.Keys | Where-Object { $lateTotal[$_] } | ForEach-Object { "$_=$($lateTotal[$_])" } | Sort-Object) -join '; ')
Add-BiCheck 'late sales orders pivot = CSV, each order once' "$($lateTotal.DeliveredLate + $lateTotal.OpenOverdue) late orders" (
    (Format-Rows $cells) -ceq $wantLate -and (@($cells.columns) -join ' ') -eq 'Count')

# SCO's columns are Early, OnTime, Late
$cells = Get-Cells 'Supplier lateness by supplier'
$wrong = @($supplierNames.Keys | Where-Object {
    $t = $bySupplier[$_]; $name = $supplierNames[$_]
    $row = @($cells.rows | Where-Object { $_.label -ceq $name })
    $row.Count -ne 1 -or $row[0].values[2] -ne $t.requested -or ($row[0].values | Measure-Object -Sum).Sum -ne $t.delivered
}).Count
Add-BiCheck 'supplier pivot: late and delivered = CSV' "$($supplierNames.Count - $wrong) of $($supplierNames.Count) suppliers agree" (
    $wrong -eq 0 -and (@($cells.columns) -join ' ') -eq 'Count/Early Count/OnTime Count/Late')

$part = 'PART008'
$santas = $productNames[$part]
Add-BiCheck 'product filter reaches both product pivots' $santas (
    (Format-Rows (Get-Cells 'Expiring stock by product and location' $santas)) -ceq "$santas=$($stock[$part].expiring)" -and
    (Format-Rows (Get-Cells 'Late orders by basket' $santas)) -ceq (Get-LateByBasket $part))

# the pivots behind the dashboard's charts and tiles, against the CSV files
$cells = Get-Cells 'Expiring stock by product'
Add-BiCheck 'expiring stock by product pivot = CSV' "$($want.Count) products" (
    (Format-Rows $cells) -ceq ($want -join '; ') -and (@($cells.columns) -join ' ') -eq 'totalQuantity')

$revenue = @{}
foreach ($line in Import-Csv "$DataDir\salesOrderLines.csv") {
    $name = $productNames[$line.ProductId]
    if (-not $revenue.ContainsKey($name)) { $revenue[$name] = [decimal]0 }
    $revenue[$name] += [decimal]::Parse($line.Value, $culture)
}
$cells = Get-Cells 'Revenue by basket'
$revenueOk = (@($cells.rows).Count -eq $revenue.Count)
foreach ($r in @($cells.rows)) {
    if (-not $revenue.ContainsKey($r.label) -or [math]::Abs([decimal]$r.values[0] - [math]::Round($revenue[$r.label], 2)) -gt 0.001) { $revenueOk = $false }
}
Add-BiCheck 'revenue by basket pivot = CSV, sum of order lines' ("{0} baskets, `$ {1}" -f $revenue.Count, (($revenue.Values | Measure-Object -Sum).Sum).ToString('N2', $culture)) $revenueOk

$lateAll = $lateTotal.DeliveredLate + $lateTotal.OpenOverdue
$cells = Get-Cells 'Late sales orders total'
Add-BiCheck 'late sales orders total pivot = CSV' "$lateAll late orders" (@($cells.rows).Count -eq 1 -and [int]$cells.rows[0].values[0] -eq $lateAll)

function Get-Tile {
    param([string]$Name)
    $found = Get-Cells $Name
    if (@($found.rows).Count) { return [double]$found.rows[0].values[0] }
    return $null
}
function Test-Tile {
    param([string]$Name, [double]$Want)
    $value = Get-Tile $Name
    return ($null -ne $value -and [math]::Abs($value - $Want) -lt 0.001)
}
$suppliersLate = ($bySupplier.Values | ForEach-Object { $_.requested } | Measure-Object -Sum).Sum
$suppliersDelivered = ($bySupplier.Values | ForEach-Object { $_.delivered } | Measure-Object -Sum).Sum
$tiles = [ordered]@{
    'Expired stock share'     = 100.0 * $grand.expired / $grand.total
    'Expiring stock share'    = 100.0 * $grand.expiring / $grand.total
    'Late sales orders share' = 100.0 * $lateAll / $orders.Count
    'Supplier on time share'  = 100.0 * (1 - $suppliersLate / $suppliersDelivered)
}
$tilesOk = $true
foreach ($name in $tiles.Keys) { if (-not (Test-Tile $name $tiles[$name])) { $tilesOk = $false } }
Add-BiCheck 'KPI tile pivots = CSV: expired, expiring, late orders, on time' (($tiles.Keys | ForEach-Object { $tiles[$_].ToString('N1', $culture) }) -join ', ') $tilesOk

# the recorded week is the default source: the tile shows the highest of the readings the file holds for the replay time
$weather = Invoke-Post 'weather/mode' @{ source = 'recorded' }
$highest = ($weather.readings | ForEach-Object { [double](Get-RecordedPoint $_.locationId (Format-Stamp $weather.replayTime)).relativeHumidity } | Measure-Object -Maximum).Maximum
Add-BiCheck 'humidity tile pivot = recorded humidity at the replay time' "$highest% at $(Format-Stamp $weather.replayTime)" (Test-Tile 'Highest humidity now' $highest)

$widgetReply = @(Invoke-Sql 'SELECT MondayRush.DashboardWidgets() AS w')[0].w
if ($widgetReply -is [string]) { $widgetReply = $widgetReply | ConvertFrom-Json }
$widgets = @($widgetReply.widgets)
$wantWidgets = 'TileExpired TileExpiring TileLate TileLateCount TileOnTime TileHumidity ExpiringChart ExpiringTable LateChart LateTable RevenueChart RevenueTable SupplierChart SupplierTable'
$kinds = @{}; foreach ($w in $widgets) { $kinds[$w.name] = $w.subtype }
$sourcesAnswer = -not @($widgets | Where-Object { -not (Get-Cells ($_.dataSource -replace '^MondayRush/', '' -replace '\.pivot$', '')).rows }).Count
Add-BiCheck 'dashboard has its 6 tiles, 4 charts and 4 tables, each on a pivot that answers' "$($widgets.Count) widgets" (
    (@($widgets | ForEach-Object { $_.name }) -join ' ') -ceq $wantWidgets -and -not @($widgets | Where-Object { -not $_.title }).Count -and $sourcesAnswer -and
    $kinds.ExpiringChart -eq 'barChart' -and $kinds.LateChart -eq 'columnChartStacked' -and $kinds.RevenueChart -eq 'pieChart' -and
    $kinds.SupplierChart -eq 'barChartStacked' -and $kinds.TileExpired -eq 'speedometer')

$saved = @(Invoke-Sql "SELECT fullName FROM %DeepSee_Dashboard.Definition WHERE fullName = 'MondayRush/Monday Rush.dashboard'").Count
$portal = (Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=MondayRush/Monday%20Rush.dashboard" -Headers $AuthHeader -TimeoutSec 60).StatusCode
$frontPage = (Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/monday-rush/" -Headers $AuthHeader -TimeoutSec 60).Content
Add-BiCheck 'dashboard saved, portal answers, page links to it' "HTTP $portal" (
    $saved -eq 1 -and $portal -eq 200 -and $frontPage.Contains('DASHBOARD=MondayRush/Monday%20Rush.dashboard'))

$script:biChecks | Format-Table Check, Detail, Result -AutoSize -Wrap | Out-String -Width 200 | Write-Host

# ---------------------------------------------------------------------------------------------
# The SQL views that Power BI reads (MondayRush.Bi*), against the app's own API and the CSV files
Write-Host "`n== SQL views for Power BI (asOf $day, minDays $days)"
$script:viewChecks = New-Object System.Collections.Generic.List[object]
function Add-ViewCheck {
    param([string]$Check, [string]$Detail, [bool]$Ok)
    $script:viewChecks.Add([pscustomobject]@{ Check = $Check; Detail = $Detail; Result = Get-Verdict $Ok })
}
function Test-Near {
    param($Left, $Right, [double]$Tolerance)
    $a = if ($null -eq $Left -or "$Left" -eq '') { 0.0 } else { [double]$Left }
    $b = if ($null -eq $Right -or "$Right" -eq '') { 0.0 } else { [double]$Right }
    return [math]::Abs($a - $b) -le $Tolerance
}
$viewKeys = [ordered]@{ BiSupplierSummary = 'supplierId'; BiLateShipments = 'shipmentId'; BiExpiringLots = 'lotId'; BiLots = 'lotId'; BiBasketReadiness = 'productId'; BiOpenActions = 'issueId' }
try {
    $views = @{}
    foreach ($name in $viewKeys.Keys) { $views[$name] = @(Invoke-Sql "SELECT * FROM MondayRush.$name") }
    Add-ViewCheck 'six views answer SELECT over SQL' ((($viewKeys.Keys | ForEach-Object { $views[$_].Count }) -join ', ') + ' rows') (
        @($viewKeys.Keys | Where-Object { $_ -ne 'BiOpenActions' -and $views[$_].Count -eq 0 }).Count -eq 0)
    $uniqueKeys = $true
    foreach ($name in $viewKeys.Keys) {
        $key = $viewKeys[$name]
        if (@($views[$name] | ForEach-Object { $_.$key } | Select-Object -Unique).Count -ne $views[$name].Count) { $uniqueKeys = $false }
    }
    Add-ViewCheck 'each view has one row per key' 'unique keys' $uniqueKeys

    $planNow = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/readiness" -Headers $AuthHeader -TimeoutSec 120
    $bySupplier = @{}; foreach ($r in $views.BiSupplierSummary) { $bySupplier[$r.supplierId] = $r }
    $same = ($bySupplier.Count -eq @($performance.suppliers).Count)
    foreach ($api in $performance.suppliers) {
        $row = $bySupplier[$api.supplierId]
        if (-not $row) { $same = $false; continue }
        $same = $same -and $row.delivered -eq $api.delivered -and $row.deliveredLate -eq $api.lateVsRequested.late `
            -and (Test-Near $row.lateSharePct $api.lateVsRequested.pct 0.06) -and (Test-Near $row.onTimePct $api.onTimeVsRequested.pct 0.06) `
            -and (Test-Near $row.avgDaysLate $api.lateVsRequested.avgDaysLate 0.006)
    }
    Add-ViewCheck 'supplier view = /suppliers/performance' "$($bySupplier.Count) suppliers: deliveries, late, late and on-time %" $same

    $same = $true
    foreach ($plan in $planNow.suppliers) {
        $row = $bySupplier[$plan.supplierId]
        $same = $same -and $null -ne $row -and (Test-Near $row.revenueAtRisk $plan.revenueLostIfNeverArrive 0.01) `
            -and (Test-Near $row.medianLeadDays $plan.medianOrderToDeliveryDays 0.01) -and (Test-Near $row.expectedDelayDays $plan.expectedDelayDays 0.01)
    }
    Add-ViewCheck 'supplier view = plan: revenue at risk, lead, delay' "$(@($planNow.suppliers).Count) suppliers" $same

    $lateRows = @($views.BiLateShipments | Where-Object { $_.state -eq 'delivered late' })
    $same = $true
    foreach ($api in $performance.suppliers) {
        if (@($lateRows | Where-Object { $_.supplierId -eq $api.supplierId }).Count -ne $api.lateVsRequested.late) { $same = $false }
    }
    $same = $same -and @($views.BiLateShipments | Where-Object { $null -eq $_.shipmentValue -or -not $bySupplier.ContainsKey($_.supplierId) }).Count -eq 0
    Add-ViewCheck 'late shipments view lists each late delivery' "$($lateRows.Count) delivered late" $same

    $csvLots = @(Import-Csv "$DataDir\productInventory.csv" | Where-Object { [decimal]$_.Quantity -gt 0 })
    $expired = @($csvLots | Where-Object { $_.ExpirationDate -lt $startStamp }).Count
    $viewExpired = @($views.BiLots | Where-Object { $_.status -eq 'expired' }).Count
    $viewSoon = @($views.BiLots | Where-Object { $_.status -eq 'soon' }).Count
    Add-ViewCheck 'lots view = CSV: lots with stock, expired' "$($views.BiLots.Count) lots, $viewExpired expired" (
        $views.BiLots.Count -eq $csvLots.Count -and $viewExpired -eq $expired -and $viewExpired + $viewSoon -eq $views.BiExpiringLots.Count)

    $baskets = @($planNow.baskets | Where-Object { $_.planned })
    $rows = @{}; foreach ($r in $views.BiBasketReadiness) { $rows[$r.productId] = $r }
    $same = ($rows.Count -eq $baskets.Count)
    foreach ($api in $baskets) {
        $row = $rows[$api.productId]
        $first = if (@($api.limitingParts).Count) { @($api.limitingParts)[0].name } else { '' }
        $same = $same -and $null -ne $row -and (Test-Near $row.planned $api.planned 0.01) -and (Test-Near $row.buildable $api.buildable 0.01) `
            -and (Test-Near $row.revenueAtRisk $api.revenueAtRisk 0.01) -and "$($row.firstShortfallPart)" -ceq $first
    }
    Add-ViewCheck 'basket view = plan: planned, buildable, revenue, part' "$($rows.Count) baskets" $same

    $listed = @((Invoke-RestMethod -Uri "$BaseUrl/monday-rush/actions" -Headers $AuthHeader -TimeoutSec 120).actions)
    $position = @{}; for ($i = 0; $i -lt $listed.Count; $i++) { $position["MR-$($listed[$i].id)"] = $i }
    $same = $true
    foreach ($r in $views.BiOpenActions) {
        if (-not $position.ContainsKey($r.issueId)) { $same = $false; continue }
        $api = $listed[$position[$r.issueId]]
        $same = $same -and [int]$r.actionRank -eq $position[$r.issueId] + 1 -and (Test-Near $r.revenueAtStake $api.moneyAtStake 0.01) -and $r.decision -eq $api.decision.state
    }
    Add-ViewCheck 'actions view = /actions: rank, revenue, decision' "$($views.BiOpenActions.Count) open actions" $same
} catch {
    Add-ViewCheck 'SQL views for Power BI' "$($_.Exception.Message)".Substring(0, [math]::Min(60, "$($_.Exception.Message)".Length)) $false
}
$script:viewChecks | Format-Table Check, Detail, Result -AutoSize -Wrap | Out-String -Width 200 | Write-Host

# ---------------------------------------------------------------------------------------------
# The API description and the self-check page: the OpenAPI file must match what the app serves
Write-Host "`n== API description, API page and self-check"
$script:apiChecks = New-Object System.Collections.Generic.List[object]
function Add-ApiCheck {
    param([string]$Check, [string]$Detail, [bool]$Ok)
    $script:apiChecks.Add([pscustomobject]@{ Check = $Check; Detail = $Detail; Result = Get-Verdict $Ok })
}
function Get-Raw {
    param([string]$Path)
    try {
        $reply = Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl$Path" -Headers $AuthHeader -TimeoutSec 60
        $bytes = $reply.RawContentStream.ToArray()
        return [pscustomobject]@{ Code = [int]$reply.StatusCode; Bytes = $bytes; Text = [Text.Encoding]::UTF8.GetString($bytes) }
    } catch {
        return [pscustomobject]@{ Code = [int]$_.Exception.Response.StatusCode; Bytes = @(); Text = '' }
    }
}
try {
    $specText = [IO.File]::ReadAllText("$Root\docs\openapi.yaml", [Text.Encoding]::UTF8)
    $fromFile = New-Object System.Collections.Generic.HashSet[string]
    $path = $null; $prefix = $null; $inPaths = $false
    foreach ($line in ($specText -split "`r?`n")) {
        if ($line -match '^\S') { $inPaths = $line.StartsWith('paths:'); continue }
        if ($inPaths -and $line -match '^  (/\S*):$') { $path = $Matches[1]; $prefix = '/monday-rush'; continue }
        if ($inPaths -and $path) {
            if ($line -match '^    - url: (\S+)$') { $prefix = $Matches[1] }
            if ($line -match '^    (get|post|put|delete|patch):$') { [void]$fromFile.Add("$($Matches[1].ToUpper()) $prefix$path") }
        }
    }
    $routeValue = (Invoke-Sql 'SELECT MondayRush.ApiRoutes() AS routes')[0].routes
    # the query service already turns a JSON text into a list
    if ($routeValue -is [string]) { $routeValue = $routeValue | ConvertFrom-Json }
    $routes = @($routeValue)
    $inApp = New-Object System.Collections.Generic.HashSet[string]
    foreach ($r in $routes) { [void]$inApp.Add(($r -replace ':(\w+)', '{$1}')) }
    $missing = @($inApp | Where-Object { -not $fromFile.Contains($_) } | Sort-Object)
    $extra = @($fromFile | Where-Object { -not $inApp.Contains($_) } | Sort-Object)
    $detail = "$($fromFile.Count) in the file, $($inApp.Count) in the app"
    if ($missing.Count) { $detail += ", missing $($missing -join ', ')" }
    if ($extra.Count) { $detail += ", not in the app $($extra -join ', ')" }
    Add-ApiCheck 'openapi.yaml lists every route of the app, and no other' $detail ($inApp.Count -gt 0 -and -not $missing.Count -and -not $extra.Count)

    $served = Get-Raw '/monday-rush/openapi.yaml'
    Add-ApiCheck 'the app serves the same openapi.yaml' "HTTP $($served.Code), $($served.Bytes.Count) bytes" (
        $served.Code -eq 200 -and ($served.Text -replace "`r`n", "`n") -ceq ($specText -replace "`r`n", "`n"))

    $page = Get-Raw '/monday-rush/api-docs'
    $bundle = Get-Raw '/monday-rush/web/swagger-ui/swagger-ui-bundle.js'
    $css = Get-Raw '/monday-rush/web/swagger-ui/swagger-ui.css'
    $init = Get-Raw '/monday-rush/web/api-docs.js'
    Add-ApiCheck 'API page loads Swagger UI from the app, no outside address' "HTTP $($page.Code); bundle $($bundle.Bytes.Count) bytes" (
        $page.Code -eq 200 -and $page.Text.Contains('swagger-ui-bundle.js') -and $page.Text -notmatch '(src|href)="https?://' `
        -and $css.Code -eq 200 -and $init.Code -eq 200 -and $bundle.Code -eq 200 -and $bundle.Bytes.Count -gt 1000000 -and $init.Text.Contains('openapi.yaml'))

    Get-Plan 'selfcheck.json' | Out-Null  # warm-up, the second call is the one timed
    $report = Get-Plan 'selfcheck.json'
    Add-ApiCheck 'selfcheck.json: 17 checks, all pass, in time' "$(@($report.checks).Count) checks, $($report.seconds) s" (
        @($report.checks).Count -eq 17 -and $report.status -eq 'pass' -and $report.failed -eq 0 -and $report.seconds -lt $selfCheckLimit `
        -and @($report.checks | Where-Object { -not $_.detail }).Count -eq 0)
    $selfPage = Get-Raw '/monday-rush/selfcheck'
    Add-ApiCheck 'selfcheck page is served and reads selfcheck.json' "HTTP $($selfPage.Code)" ($selfPage.Code -eq 200 -and $selfPage.Text.Contains('selfcheck.js'))
    $mainPage = Get-Raw '/monday-rush/'
    Add-ApiCheck 'main page footer links to API docs and self-check' "HTTP $($mainPage.Code)" (
        $mainPage.Code -eq 200 -and $mainPage.Text.Contains('href="api-docs"') -and $mainPage.Text.Contains('href="selfcheck"') -and $mainPage.Text.Contains('href="openapi.yaml"'))

    $planNow = @((Get-Plan 'readiness').suppliers)
    $byId = @{}; foreach ($r in (Invoke-Sql 'SELECT supplierId, deliveredLate, reliabilityScore, p90DaysLate, explanation FROM MondayRush.BiSupplierSummary')) { $byId[$r.supplierId] = $r }
    $good = $planNow.Count -gt 0
    foreach ($sup in $planNow) {
        $row = $byId[$sup.supplierId]
        $good = $good -and $null -ne $row -and $sup.lateDeliveries -eq $row.deliveredLate -and $sup.explanation -ceq $row.explanation `
            -and ($null -eq $sup.reliability -or ($sup.reliability -ge 0 -and $sup.reliability -le 100)) -and [int]$row.reliabilityScore -eq [int]$sup.reliability
    }
    Add-ApiCheck 'lead_times: score 0 to 100 and sentence per supplier, same as the SQL view' "$($planNow.Count) suppliers" $good
    $calls = @((Get-Plan 'actions').actions | Where-Object { $_.type -eq 'LATE_SHIPMENT' })
    Add-ApiCheck 'call-supplier actions carry the lead_times sentence' "$($calls.Count) actions" (
        @($calls | Where-Object { $_.why -notmatch 'plan on|was on time' }).Count -eq 0)
} catch {
    $text = "$($_.Exception.Message)"
    Add-ApiCheck 'API description and self-check' $text.Substring(0, [math]::Min(60, $text.Length)) $false
}
$script:apiChecks | Format-Table Check, Detail, Result -AutoSize -Wrap | Out-String -Width 200 | Write-Host

# ---------------------------------------------------------------------------------------------
# ---------------------------------------------------------------------------------------------
# Store orders: the open orders are worked out again here from the csv files
$script:orderChecks = New-Object System.Collections.Generic.List[object]
function Add-OrderCheck {
    param([string]$Check, [string]$Detail, [bool]$Ok)
    $script:orderChecks.Add([pscustomobject]@{ Check = $Check; Detail = $Detail; Result = Get-Verdict $Ok })
}
function Get-WholeDesk {
    # every row, a page of 500 at a time
    $first = Get-App 'orders?limit=500'
    $rows = @($first.rows)
    for ($offset = 500; $offset -lt $first.matching; $offset += 500) { $rows += @((Get-App "orders?limit=500&offset=$offset").rows) }
    return @{ Summary = $first.summary; Rows = $rows; Matching = $first.matching }
}
function Get-VerdictMap {
    $map = @{}
    (Get-App 'orders?view=verdicts').verdicts.PSObject.Properties | ForEach-Object { $map[$_.Name] = $_.Value }
    return $map
}
try {
    $desk = Get-WholeDesk
    $summary = $desk.Summary
    $rows = $desk.Rows
    $edgeDays = if ($summary.boundary -eq 'tooSoon') { 1 } else { 0 }
    $deskCutoff = $asOfDate.AddDays($days + $edgeDays).ToString('yyyy-MM-dd') + ' 00:00:00'
    $nextDay = $asOfDate.AddDays(1).ToString('yyyy-MM-dd') + ' 00:00:00'
    $orderById = @{}; foreach ($o in $orders) { $orderById[$o.ID] = $o }
    $shipped = @{}
    foreach ($line in $salesShipmentLines) {
        $shipment = $salesShipments[$line.ShipmentId]
        if ($shipment.ShipDate -and [string]::CompareOrdinal($shipment.ShipDate, $nextDay) -lt 0) {
            $shipped[$line.OrderLineId] = [int]$shipped[$line.OrderLineId] + [int][decimal]::Parse($line.Quantity, $culture)
        }
    }
    $openLines = @{}
    $openRevenue = [decimal]0
    foreach ($line in Import-Csv "$DataDir\salesOrderLines.csv") {
        $ordered = [int][decimal]::Parse($line.Quantity, $culture)
        $left = $ordered - [int]$shipped[$line.ID]
        if ($left -gt 0 -and [string]::CompareOrdinal($orderById[$line.OrderId].PlacedDate, $nextDay) -lt 0) {
            if (-not $openLines.ContainsKey($line.OrderId)) { $openLines[$line.OrderId] = New-Object System.Collections.Generic.List[object] }
            $value = [decimal]::Parse($line.Value, $culture) * $left / $ordered
            $openLines[$line.OrderId].Add(@{ Product = $line.ProductId; Left = $left })
            $openRevenue += $value
        }
    }
    $wantBaskets = 0; foreach ($lines in $openLines.Values) { foreach ($l in $lines) { $wantBaskets += $l.Left } }
    $verdicts = $summary.verdicts
    $total = $verdicts.SHIPS_NOW.orders + $verdicts.SHIPS_WHEN.orders + $verdicts.BLOCKED.orders
    Add-OrderCheck 'open orders: count and baskets, from the csv files' "$($openLines.Count) orders, $wantBaskets baskets" (
        $summary.orders -eq $openLines.Count -and $total -eq $openLines.Count -and $desk.Matching -eq $openLines.Count -and $summary.baskets -eq $wantBaskets `
        -and ($verdicts.SHIPS_NOW.baskets + $verdicts.SHIPS_WHEN.baskets + $verdicts.BLOCKED.baskets) -eq $wantBaskets)
    $verdictRevenue = [decimal]$verdicts.SHIPS_NOW.revenue + [decimal]$verdicts.SHIPS_WHEN.revenue + [decimal]$verdicts.BLOCKED.revenue
    Add-OrderCheck 'revenue per verdict adds up to the open revenue' "`$$($summary.revenue)" (
        [math]::Abs($verdictRevenue - [decimal]$summary.revenue) -lt 0.05 -and [math]::Abs([decimal]$summary.revenue - $openRevenue) -lt 0.5)
    $ids = @($rows | ForEach-Object { $_.orderId })
    $unique = @($ids | Select-Object -Unique)
    $allOpen = @($ids | Where-Object { -not $openLines.ContainsKey($_) }).Count -eq 0
    $oneVerdict = @($rows | Where-Object { $_.verdict -notin 'SHIPS_NOW', 'SHIPS_WHEN', 'BLOCKED' }).Count -eq 0
    Add-OrderCheck 'every row is one open order, once, with one verdict' "$($rows.Count) rows" ($rows.Count -eq $openLines.Count -and $unique.Count -eq $ids.Count -and $allOpen -and $oneVerdict)
    $early = @($rows | Where-Object { $_.shipDate -and [string]::CompareOrdinal($_.shipDate, $day) -lt 0 }).Count
    $mismatch = @($rows | Where-Object { (-not $_.shipDate) -ne ($_.verdict -eq 'BLOCKED') }).Count
    Add-OrderCheck 'ship dates are never before the plan day' $day ($early -eq 0 -and $mismatch -eq 0)
    $nowWithShortfall = @($rows | Where-Object { $_.verdict -eq 'SHIPS_NOW' -and ($null -ne $_.shortfall -or $_.limitingPart) }).Count
    $blockedNoPart = @($rows | Where-Object { $_.verdict -eq 'BLOCKED' -and (-not $_.limitingPart -or -not ($_.shortfall -gt 0)) }).Count
    $whenNoSupplier = @($rows | Where-Object { $_.verdict -eq 'SHIPS_WHEN' -and -not $_.supplier }).Count
    Add-OrderCheck 'SHIPS NOW never has a shortfall, BLOCKED always names a part' "$($verdicts.SHIPS_NOW.orders) now, $($verdicts.BLOCKED.orders) blocked" ($nowWithShortfall -eq 0 -and $blockedNoPart -eq 0 -and $whenNoSupplier -eq 0)
    $apiOrder = @($rows | ForEach-Object { "$($_.promiseDate)|$($_.placedDate)|$($_.orderId)" })
    $sortedApi = @($apiOrder | Sort-Object { $_ } -CaseSensitive)
    Add-OrderCheck 'rows are in serving order: promise date, order date, id' "$($rows[0].promiseDate) first" (($apiOrder -join ',') -ceq ($sortedApi -join ','))
    $csvOrder = @($openLines.Keys | ForEach-Object { "$($orderById[$_].CommittedShipDate.Substring(0, 10))|$($orderById[$_].PlacedDate.Substring(0, 10))|$_" } | Sort-Object { $_ } -CaseSensitive | ForEach-Object { $_.Split('|')[2] })
    Add-OrderCheck 'the csv files give the same serving order' $csvOrder[0].Substring(0, 8) (($csvOrder -join ',') -ceq ($ids -join ','))

    # one order by hand: the first one served meets all the stock
    $firstId = $csvOrder[0]
    $usable = @{}
    foreach ($lot in $lotById.Values) {
        if ([decimal]::Parse($lot.Quantity, $culture) -gt 0 -and [string]::CompareOrdinal($lot.ExpirationDate, $deskCutoff) -ge 0) {
            $usable[$lot.ProductId] = [int]$usable[$lot.ProductId] + [int][decimal]::Parse($lot.Quantity, $culture)
        }
    }
    $need = @{}
    $wantQuantity = 0
    foreach ($l in $openLines[$firstId]) {
        $wantQuantity += $l.Left
        foreach ($partId in $bom[$l.Product].Keys) { $need[$partId] = [int]$need[$partId] + $l.Left * $bom[$l.Product][$partId] }
    }
    $covered = @($need.Keys | Where-Object { [int]$usable[$_] -lt $need[$_] }).Count -eq 0
    $one = Get-App "orders/$firstId"
    $handOk = $one.orderId -eq $firstId -and $rows[0].orderId -eq $firstId -and (($one.verdict -eq 'SHIPS_NOW') -eq $covered) `
        -and $one.promiseDate -eq $orderById[$firstId].CommittedShipDate.Substring(0, 10) -and $one.customerId -eq $orderById[$firstId].CustomerId `
        -and $one.quantity -eq $wantQuantity -and @($one.evidence).Count -ge 1 -and @($one.evidence).Count -le 5
    Add-OrderCheck "one order by hand: first in line, $($firstId.Substring(0, 8))" "$($one.verdict), $($need.Count) parts need stock" $handOk
    $unknown = Get-Status 'GET' 'orders/no-such-order'
    Add-OrderCheck 'an unknown order id is a clean 404' "HTTP $($unknown.Code)" ($unknown.Code -eq 404)

    # the baskets that ship now are a part of what the plan can pack
    $planReport = Get-Plan 'readiness'
    $buildable = @{}; foreach ($b in $planReport.baskets) { $buildable[$b.productId] = [int]$b.buildable }
    $byProduct = $summary.shipsNowByProduct
    $overPlan = @($byProduct.PSObject.Properties | Where-Object { [int]$_.Value -gt [int]$buildable[$_.Name] }).Count
    $productSum = 0; foreach ($property in $byProduct.PSObject.Properties) { $productSum += [int]$property.Value }
    Add-OrderCheck 'reconciliation: ships now is within the packable baskets' "$($verdicts.SHIPS_NOW.baskets) of $($planReport.totals.buildableBaskets)" (
        $verdicts.SHIPS_NOW.baskets -le $planReport.totals.buildableBaskets -and $overPlan -eq 0 -and $productSum -eq $verdicts.SHIPS_NOW.baskets)

    # a hold changes the desk, and releasing it gives back the exact summary
    $beforeVerdicts = Get-VerdictMap
    $lastHold = $null
    try {
        foreach ($uid in $stock008) { $lastHold = (Get-Status 'POST' 'holds' @{ lotId = $uid; reason = 'verify orders' }).Body }
        $heldSummary = (Get-App 'orders?limit=1').summary
        $afterVerdicts = Get-VerdictMap
        $moved = @($afterVerdicts.Keys | Where-Object { $beforeVerdicts[$_] -ne $afterVerdicts[$_] }).Count
        Add-OrderCheck 'a hold changes the orders, and the answer says so' "$moved orders moved" (
            $moved -gt 0 -and ($heldSummary | ConvertTo-Json -Depth 9 -Compress) -cne ($summary | ConvertTo-Json -Depth 9 -Compress) -and $null -ne $lastHold.impact.PSObject.Properties['ordersChanged'])
    } finally {
        Get-Status 'DELETE' 'holds' | Out-Null
    }
    $again = Get-WholeDesk
    $sameRows = (@($again.Rows | ForEach-Object { "$($_.orderId)|$($_.verdict)|$($_.shipDate)" }) -join ',') -ceq (@($rows | ForEach-Object { "$($_.orderId)|$($_.verdict)|$($_.shipDate)" }) -join ',')
    Add-OrderCheck 'releasing the holds restores the exact summary and rows' "$($again.Summary.orders) orders" (
        ($again.Summary | ConvertTo-Json -Depth 9 -Compress) -ceq ($summary | ConvertTo-Json -Depth 9 -Compress) -and $sameRows)
    $page = Get-App 'orders?verdict=SHIPS_NOW&limit=5&sort=-revenue'
    $revenues = @($page.rows | ForEach-Object { [decimal]$_.revenue })
    $sortedRevenues = @($revenues | Sort-Object -Descending)
    Add-OrderCheck 'filter, sort and paging work' "$(@($page.rows).Count) of $($page.matching)" (
        @($page.rows).Count -eq 5 -and $page.matching -eq $verdicts.SHIPS_NOW.orders -and @($page.rows | Where-Object { $_.verdict -ne 'SHIPS_NOW' }).Count -eq 0 `
        -and ($revenues -join ',') -eq ($sortedRevenues -join ','))
} catch {
    $text = "$($_.Exception.Message)"
    Add-OrderCheck 'store order desk' $text.Substring(0, [math]::Min(60, $text.Length)) $false
}
Write-Host "`n== Store orders: open orders from the csv files vs the order desk"
$script:orderChecks | Format-Table Check, Detail, Result -AutoSize -Wrap | Out-String -Width 200 | Write-Host

# WhatsApp, through the stand-in: Sam types, the webhook answers, the issue changes
$script:waChecks = New-Object System.Collections.Generic.List[object]

function Add-WaCheck {
    param([string]$Check, [string]$Detail, [bool]$Ok)
    $script:waChecks.Add([pscustomobject]@{ Check = $Check; Detail = $Detail; Result = Get-Verdict $Ok })
}

function Send-AsSam {
    param([string]$Text, [string]$From, [string]$Secret)
    $body = @{ text = $Text }
    if ($From) { $body.from = $From }
    if ($Secret) { $body.secret = $Secret }
    return (Invoke-RestMethod -Method Post -Uri "$MockUrl/api/reply" -ContentType 'application/json' -Body ($body | ConvertTo-Json -Compress) -TimeoutSec 90).webhook
}

function Get-ToSam { @(Invoke-RestMethod -Uri "$MockUrl/api/messages" -TimeoutSec 30 | ForEach-Object { $_ } | Where-Object { $_.direction -eq 'toSam' }) }

# the answer comes from the production, a moment after the webhook has said 200
function Wait-ToSam {
    param([int]$Count)
    for ($try = 0; $try -lt 40; $try++) {
        $got = @(Get-ToSam)
        if ($got.Count -ge $Count) { return $got }
        Start-Sleep -Seconds 1
    }
    return $got
}

function Get-WebhookCode {
    param([string]$Query)
    try {
        $reply = Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/monday-rush-whatsapp/webhook?$Query" -TimeoutSec 60
        return "$($reply.StatusCode) $($reply.Content)"
    } catch { return "$([int]$_.Exception.Response.StatusCode)" }
}

$waWas = (Invoke-RestMethod -Uri "$BaseUrl/monday-rush/whatsapp/status" -Headers $AuthHeader -TimeoutSec 60).mode
$waId = $null
try {
    Invoke-Post 'whatsapp/settings' @{ mode = 'mock' } | Out-Null
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' -TimeoutSec 30 | Out-Null
    $good = Get-WebhookCode 'hub.mode=subscribe&hub.verify_token=mock-verify-token&hub.challenge=4711'
    $bad = Get-WebhookCode 'hub.mode=subscribe&hub.verify_token=guess&hub.challenge=4711'
    Add-WaCheck 'webhook handshake: challenge echoed, wrong token refused' "$good / $bad" ($good -eq '200 4711' -and $bad -eq '403')

    $code = Send-AsSam 'ACTIONS'
    $answers = @(Wait-ToSam 1)
    Add-WaCheck 'ACTIONS gets a numbered list' "webhook $code" ($code -eq 200 -and $answers.Count -eq 1 -and $answers[0].text -match '(?m)^1\. ')

    $code = Send-AsSam 'APPROVE 1'
    $answers = @(Wait-ToSam 2)
    $confirm = if ($answers.Count -ge 2) { $answers[1].text } else { '' }
    if ($confirm -match 'SCO issue MR-(\S+) is now') { $waId = $Matches[1] }
    Add-WaCheck 'APPROVE 1 is confirmed in the chat' "$waId" ($code -eq 200 -and $confirm.StartsWith('Approved (1)') -and $waId)
    $state = if ($waId) { (Get-Issue $waId).status } else { 'none' }
    $listed = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $waId -and $_.decision.state -eq 'approved' }).Count
    Add-WaCheck 'and the decision is in SCO and on the page' $state ($state -eq 'workflow action triggered' -and $listed -eq 1)

    $before = Get-OpenKey
    $stranger = Send-AsSam 'DISMISS 2' '000000000002'
    $forger = Send-AsSam 'DISMISS 2' '' 'not-the-secret'
    Start-Sleep -Seconds 3
    Add-WaCheck 'another number gets 200, a bad signature 403, nothing changes' "$stranger and $forger" (
        $stranger -eq 200 -and $forger -eq 403 -and (Get-OpenKey) -ceq $before -and @(Get-ToSam).Count -eq 2)

    # a number read from an older list must not act on the newer one
    $null = Send-AsSam 'ACTIONS'
    $older = [regex]::Match(@(Wait-ToSam 3)[-1].text, 'List (\d+)$').Groups[1].Value
    $null = Send-AsSam 'ACTIONS'
    $newer = [regex]::Match(@(Wait-ToSam 4)[-1].text, 'List (\d+)$').Groups[1].Value
    $null = Send-AsSam "DISMISS 2 L$older"
    $answer = @(Wait-ToSam 5)[-1].text
    Add-WaCheck 'an old list tag does nothing and brings the current list' "L$older against List $newer" (
        $older -and $newer -and $older -ne $newer -and $answer.StartsWith('The list changed') -and $answer.EndsWith("List $newer") -and (Get-OpenKey) -ceq $before)

    # undo and the log from the phone. Start with an empty log, so nothing older can be taken back
    Invoke-IrisStep 'Clear the decision log' @('do ##class(MondayRush.DecisionLog).Clear()', 'set sc=1') | Out-Null
    function Get-Answer {
        param([string]$Text)
        $seen = @(Get-ToSam).Count
        Send-AsSam $Text | Out-Null
        return (Wait-ToSam ($seen + 1))[-1].text
    }
    $help = Get-Answer 'HELP'
    Add-WaCheck 'HELP lists UNDO and LOG' "$($help.Length) characters" ($help.Contains('UNDO:') -and $help.Contains('LOG:'))
    $keyBefore = Get-OpenKey
    Get-Answer 'ACTIONS' | Out-Null
    $approvedText = Get-Answer 'APPROVE 1'
    $phoneId = if ($approvedText -match 'SCO issue MR-(\S+) is now') { $Matches[1] } else { '' }
    $reverted = Get-Answer 'UNDO'
    $waiting = @((Get-Plan 'briefing').needsDecision | Where-Object { $_.id -eq $phoneId }).Count
    Add-WaCheck 'UNDO takes back a phone decision, in one line' $reverted.Substring(0, [math]::Min(60, $reverted.Length)) (
        $phoneId -and $approvedText.StartsWith('Approved (1)') -and $reverted -match '^Undone: Approved \(1\) [^\n]+ is waiting again\.$' -and $waiting -eq 1 -and (Get-OpenKey) -ceq $keyBefore)
    $nothing = Get-Answer 'UNDO'
    Add-WaCheck 'UNDO with nothing to undo says so in one line' $nothing ($nothing -ceq 'There is nothing to undo.')
    $pagePick = @((Get-Plan 'actions').actions | Where-Object { $_.decision.state -eq 'undecided' -and $_.severity -le 3 -and $_.type -ne 'WRITE_OFF_OR_SELL' })[0]
    $keyPage = Get-OpenKey
    Invoke-Post "actions/$($pagePick.id)/decision" @{ decision = 'approve'; note = 'verify phone undo' } | Out-Null
    $fromPhone = Get-Answer 'UNDO'
    Add-WaCheck 'UNDO from the phone takes back a decision made on the page' $fromPhone.Substring(0, [math]::Min(60, $fromPhone.Length)) (
        $fromPhone -ceq "Undone: Approved $($pagePick.title) is waiting again." -and (Get-OpenKey) -ceq $keyPage)
    $logText = Get-Answer 'LOG'
    $logLines = @($logText -split "`n")
    $logged = @((Get-App 'decisions?limit=2').decisions)
    Add-WaCheck 'LOG shows the last decisions, newest first, in a few lines' "$($logLines.Count) lines" (
        $logLines[0].StartsWith('Last decisions') -and $logLines.Count -eq 3 -and $logLines[1].Contains($pagePick.title.Substring(0, [math]::Min(40, $pagePick.title.Length))) -and $logLines[1].Contains('(page)') -and
        $logLines[1].EndsWith('undone') -and $logLines[2].Contains('(phone)') -and $logLines[2].EndsWith('undone'))
    Add-WaCheck 'decision log: page and phone decisions in order, with their channel' (($logged | ForEach-Object { $_.channel }) -join ' then ') (
        $logged.Count -eq 2 -and $logged[0].channel -eq 'page' -and $logged[1].channel -eq 'phone' -and $logged[1].number -eq 1 -and @($logged | Where-Object { $_.undone -eq $true }).Count -eq 2)
    $leaving = @((Get-Plan 'actions').actions | Where-Object { $_.type -eq 'USE_FIRST' -and $_.decision.state -eq 'undecided' })[0]
    $leavingLot = $leaving.links.lotUids[0]
    try {
        Invoke-Post "actions/$($leaving.id)/decision" @{ decision = 'approve'; note = 'verify phone undo' } | Out-Null
        Get-Status 'POST' 'holds' @{ lotId = $leavingLot; reason = 'verify phone undo' } | Out-Null
        $keyHeld = Get-OpenKey
        $gone = Get-Answer 'UNDO'
        Add-WaCheck 'UNDO of an action that left the plan says so and changes nothing' $gone ($gone -ceq 'That action is no longer on the list.' -and (Get-OpenKey) -ceq $keyHeld)
    } finally {
        Get-Status 'DELETE' "holds/$leavingLot" | Out-Null
        Invoke-Post "actions/$($leaving.id)/decision" @{ decision = 'reset' } | Out-Null
    }

    # buttons and lists. The stand-in shows them and sends the tap back as the API does
    Invoke-IrisStep 'Clear the decision log' @('do ##class(MondayRush.DecisionLog).Clear()', 'set sc=1') | Out-Null
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' -TimeoutSec 30 | Out-Null

    function Get-AnswerMessage {
        param([string]$Text)
        $seen = @(Get-ToSam).Count
        Send-AsSam $Text | Out-Null
        return (Wait-ToSam ($seen + 1))[-1]
    }
    function Send-Tap {
        param($Message, [string]$Choice)
        $seen = @(Get-ToSam).Count
        Invoke-RestMethod -Method Post -Uri "$MockUrl/api/tap" -ContentType 'application/json' -Body (@{ id = $Message.id; choice = $Choice } | ConvertTo-Json -Compress) -TimeoutSec 90 | Out-Null
        return (Wait-ToSam ($seen + 1))[-1]
    }
    function Get-Shown { param($Message) if ($Message.PSObject.Properties['interactive']) { return $Message.interactive } else { return $null } }
    function Send-Raw {
        # what the send endpoint of the stand-in answers: the HTTP status and the error code
        param([string]$Json)
        $code = 200; $errorCode = 0
        try {
            Invoke-RestMethod -Method Post -Uri "$MockUrl/v23.0/000000000000000/messages" -ContentType 'application/json' -Headers @{ Authorization = 'Bearer mock-access-token' } -Body $Json -TimeoutSec 30 | Out-Null
        } catch {
            $code = [int]$_.Exception.Response.StatusCode
            # the body of the error answer is kept in ErrorDetails
            $errorCode = [int](($_.ErrorDetails.Message | ConvertFrom-Json).error.code)
        }
        return @{ Code = $code; ErrorCode = $errorCode }
    }
    function Get-ButtonsJson {
        param([int]$Count, [string]$Title, [string]$BodyText = 'text')
        $buttons = (0..($Count - 1) | ForEach-Object { '{"type":"reply","reply":{"id":"B' + $_ + '","title":"' + $Title + '"}}' }) -join ','
        return '{"messaging_product":"whatsapp","to":"000000000001","type":"interactive","interactive":{"type":"button","body":{"text":"' + $BodyText + '"},"action":{"buttons":[' + $buttons + ']}}}'
    }

    $keyButtons = Get-OpenKey
    $waitingIds = @((Get-Plan 'briefing').needsDecision | ForEach-Object { $_.id })
    $menu = Get-AnswerMessage 'MENU'
    $shown = Get-Shown $menu
    $rows = if ($shown -and $shown.type -eq 'list') { @(@($shown.sections)[0].rows) } else { @() }
    $wantRows = @($waitingIds | Select-Object -First $rows.Count | ForEach-Object { "ACTION:$_" })
    Add-WaCheck 'MENU gives a list message with at most 5 rows, the top actions' "$($rows.Count) rows" (
        $rows.Count -ge 1 -and $rows.Count -le 5 -and (($rows | ForEach-Object { $_.id }) -join ',') -ceq ($wantRows -join ',') -and
        @($rows | Where-Object { $_.title.Length -gt 24 -or $_.description.Length -gt 72 }).Count -eq 0)
    $pickId = if ($rows.Count) { $rows[0].id.Substring(7) } else { '' }
    $card = if ($rows.Count) { Send-Tap $menu $rows[0].id } else { $null }
    $cardButtons = if ($card -and (Get-Shown $card)) { @((Get-Shown $card).buttons) } else { @() }
    $pickTitle = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $pickId })[0].title
    Add-WaCheck 'choosing a row gives an action card with 3 buttons' (($cardButtons | ForEach-Object { $_.title }) -join ' ') (
        (($cardButtons | ForEach-Object { $_.id }) -join ',') -ceq "APPROVE:$pickId,SNOOZE:$pickId`:1,DISMISS:$pickId" -and $card.text.Contains('Why: ') -and $card.text.StartsWith($pickTitle))
    $second = 'accepted'
    try { Invoke-RestMethod -Method Post -Uri "$MockUrl/api/tap" -ContentType 'application/json' -Body (@{ id = $menu.id; choice = $rows[1].id } | ConvertTo-Json -Compress) -TimeoutSec 30 | Out-Null }
    catch { $second = "$([int]$_.Exception.Response.StatusCode)" }
    Add-WaCheck 'a message with buttons takes one tap' $second ($second -eq '400')
    $confirm = Send-Tap $card "APPROVE:$pickId"
    $issueName = if ($confirm.text -match "SCO issue MR-(\S+) is now '([^']+)'") { @($Matches[1], $Matches[2]) } else { @('', '') }
    $onPage = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $pickId -and $_.decision.state -eq 'approved' }).Count
    $entry = @((Get-App 'decisions?limit=1').decisions)[0]
    Add-WaCheck 'APPROVE:<id> from a button is a phone decision, on the page and in the log' $pickId (
        $confirm.text.StartsWith('Approved: ') -and $issueName[0] -ceq $pickId -and $issueName[1] -ceq 'workflow action triggered' -and (Get-Issue $pickId).status -eq 'workflow action triggered' -and
        $onPage -eq 1 -and $entry.actionId -ceq $pickId -and $entry.channel -eq 'phone' -and $entry.decision -eq 'approved')
    $afterButtons = @((Get-Shown $confirm).buttons)
    Add-WaCheck 'the confirmation carries Undo and Next action buttons' (($afterButtons | ForEach-Object { $_.title }) -join ' and ') (
        (($afterButtons | ForEach-Object { "$($_.id)=$($_.title)" }) -join ',') -ceq 'UNDO=Undo,NEXT=Next action')
    $undone = Send-Tap $confirm 'UNDO'
    $backOnList = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $pickId -and $_.decision.state -eq 'undecided' }).Count
    Add-WaCheck 'UNDO from the button takes the decision back' $undone.text.Substring(0, [math]::Min(60, $undone.text.Length)) (
        $undone.text -cmatch '^Undone: Approved [^\n]+ is waiting again\.$' -and $backOnList -eq 1 -and (Get-OpenKey) -ceq $keyButtons)
    $typed = Get-AnswerMessage "approve $pickId"
    $following = Send-Tap $typed 'NEXT'
    $nextRows = @(@((Get-Shown $following).sections)[0].rows)
    Add-WaCheck 'NEXT sends the list again without the action just decided' "$($nextRows.Count) rows" (
        $typed.text.StartsWith('Approved: ') -and $nextRows.Count -ge 1 -and $nextRows.Count -le 5 -and @($nextRows | Where-Object { $_.id -ceq "ACTION:$pickId" }).Count -eq 0)
    Get-Answer 'UNDO' | Out-Null
    $keyStale = Get-OpenKey
    $stale = Get-AnswerMessage 'APPROVE:NO-SUCH-ACTION'
    Add-WaCheck "an action id that is not on the list answers 'no longer on the list'" $stale.text (
        $stale.text -ceq 'That action is no longer on the list.' -and (Get-OpenKey) -ceq $keyStale -and -not (Get-Shown $stale))
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' -TimeoutSec 30 | Out-Null
    # a tapped list row and a tapped template button, as the API sends them
    $menuAgain = Get-AnswerMessage 'MENU'
    $listed = Send-Tap $menuAgain @(@((Get-Shown $menuAgain).sections)[0].rows)[1].id
    $listedShown = Get-Shown $listed
    Add-WaCheck 'a list_reply is understood: the chosen row opens its card' $listed.text.Substring(0, [math]::Min(40, $listed.text.Length)) (
        $listedShown.type -eq 'button' -and @($listedShown.buttons).Count -eq 3)
    Invoke-Post 'whatsapp/settings' @{ template = 'monday_briefing' } | Out-Null
    try {
        Invoke-Post 'whatsapp/briefing' @{} | Out-Null
        $plain = @(Get-ToSam | Where-Object { $_.template -eq 'monday_briefing' })
        Add-WaCheck 'a pushed template has no button while the setting is empty' "$($plain.Count) template message(s)" ($plain.Count -eq 1 -and -not (Get-Shown $plain[0]))
        Invoke-Post 'whatsapp/settings' @{ templateButton = 'Start' } | Out-Null
        Invoke-Post 'whatsapp/briefing' @{} | Out-Null
        $templates = @(Get-ToSam | Where-Object { $_.template -eq 'monday_briefing' -and (Get-Shown $_) })
        $started = if ($templates.Count) { Send-Tap $templates[0] 'START' } else { $null }
        Add-WaCheck 'a template quick reply START opens the list' "$($templates.Count) with a button" (
            $templates.Count -eq 1 -and (Get-Shown $templates[0]).payload -ceq 'START' -and (Get-Shown $started).type -eq 'list' -and $started.text.StartsWith('Top actions at '))
    } finally {
        Invoke-Post 'whatsapp/settings' @{ template = ''; templateButton = '' } | Out-Null
    }
    $four = Send-Raw (Get-ButtonsJson 4 'Button')
    Add-WaCheck 'the stand-in refuses a message with 4 buttons, as the API does' "$($four.Code) $($four.ErrorCode)" ($four.Code -eq 400 -and $four.ErrorCode -eq 131009)
    $longTitle = (Send-Raw (Get-ButtonsJson 1 ('x' * 21))).Code
    $elevenRows = (0..10 | ForEach-Object { '{"id":"R' + $_ + '","title":"Row ' + $_ + '"}' }) -join ','
    $manyRows = (Send-Raw ('{"messaging_product":"whatsapp","to":"000000000001","type":"interactive","interactive":{"type":"list","body":{"text":"rows"},"action":{"button":"Choose","sections":[{"title":"all","rows":[' + $elevenRows + ']}]}}}')).Code
    $noBody = (Send-Raw (Get-ButtonsJson 1 'Button' '')).Code
    $atLimits = (Send-Raw (Get-ButtonsJson 3 ('x' * 20) 'three')).Code
    Add-WaCheck 'the stand-in refuses a long title, 11 rows and an empty body, and takes the limits' "$longTitle $manyRows $noBody then $atLimits" (
        $longTitle -eq 400 -and $manyRows -eq 400 -and $noBody -eq 400 -and $atLimits -eq 200)

    # the test message of the page: the number is checked, a text and a card arrive, Meta's refusals come back in plain words
    function Invoke-TestMessage {
        param([string]$Number)
        $body = @{ number = $Number } | ConvertTo-Json -Compress
        try {
            $reply = Invoke-WebRequest -Method Post -Uri "$BaseUrl/monday-rush/whatsapp/test" -Headers $AuthHeader -ContentType 'application/json' -Body $body -UseBasicParsing -TimeoutSec 60
            return [pscustomobject]@{ Code = [int]$reply.StatusCode; Body = ($reply.Content | ConvertFrom-Json) }
        } catch {
            # the body of the refusal is in the error details, the stream is already read
            return [pscustomobject]@{ Code = [int]$_.Exception.Response.StatusCode; Body = ($_.ErrorDetails.Message | ConvertFrom-Json) }
        }
    }
    $samBefore = (Get-App 'whatsapp/status').samNumber
    $bad = @('+4915112345678', '004915112345678', '49 151', '1234567') | ForEach-Object { Invoke-TestMessage $_ }
    Add-WaCheck 'the test message refuses a + or 00 start, spaces and a short number, each with a plain sentence' (($bad | ForEach-Object { $_.Code }) -join ' ') (
        @($bad | Where-Object { $_.Code -eq 400 }).Count -eq 4 -and $bad[0].Body.error -match 'Remove the \+' -and $bad[1].Body.error -match 'Remove the 00' `
        -and $bad[2].Body.error -match 'digits only' -and $bad[3].Body.error -match '8 to 15')
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' | Out-Null
    $sent = Invoke-TestMessage '4915112345678'
    $there = @(Invoke-RestMethod -Uri "$MockUrl/api/messages?number=4915112345678" -TimeoutSec 30 | ForEach-Object { $_ })
    $card = @($there | Where-Object { $_.interactive -and $_.interactive.type -eq 'button' })
    Add-WaCheck 'the test message sends a text and a three-button card to that number and says so' "$($sent.Body.standInUrl), $($there.Count) messages" (
        $sent.Code -eq 200 -and $sent.Body.sent -eq $true -and $sent.Body.mode -eq 'mock' -and $sent.Body.to -eq '...5678' `
        -and $sent.Body.standInUrl.EndsWith('/?number=4915112345678') -and $there.Count -eq 2 `
        -and (($card[0].interactive.buttons | ForEach-Object { $_.title }) -join ',') -eq 'Approve,Snooze 1 day,Dismiss' `
        -and (Get-App 'whatsapp/status').samNumber -eq $samBefore)
    $words = [ordered]@{ '131030' = 'not on the list'; '131047' = '24 hours'; '131026' = 'could not deliver'; '190' = 'expired'; '131009' = 'parameter' }
    $translated = $true
    foreach ($code in $words.Keys) {
        $answer = (Invoke-TestMessage "999000$code").Body
        if ($answer.sent -ne $false -or -not $answer.reason.Contains($words[$code]) -or -not $answer.fix -or $answer.reason.Contains('999000')) { $translated = $false }
    }
    $unknown = (Invoke-TestMessage '999000132000').Body
    Add-WaCheck "the test message turns Meta's error codes into a reason and a fix" ($words.Keys -join ' ') ($translated -and $unknown.reason.Contains('132000'))
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' | Out-Null

    # the address of the stand-in phone can be set for a proxy: a path or an address, nothing else, and it is given back
    function Set-StandInUrl {
        param([string]$Value)
        $body = @{ standInUrl = $Value } | ConvertTo-Json -Compress
        try {
            $reply = Invoke-WebRequest -Method Post -Uri "$BaseUrl/monday-rush/whatsapp/settings" -Headers $AuthHeader -ContentType 'application/json' -Body $body -UseBasicParsing -TimeoutSec 60
            return [pscustomobject]@{ Code = [int]$reply.StatusCode; Url = ($reply.Content | ConvertFrom-Json).standInUrl }
        } catch {
            return [pscustomobject]@{ Code = [int]$_.Exception.Response.StatusCode; Url = $null }
        }
    }
    $pathSet = Set-StandInUrl '/standin'
    $refusedValues = @('javascript:alert(1)', '/a b', '//other.example.org/') | ForEach-Object { (Set-StandInUrl $_).Code }
    $kept = (Get-App 'whatsapp/status').standInUrl
    $cleared = Set-StandInUrl ''
    Add-WaCheck 'the stand-in address setting takes a path, refuses anything else and goes back to empty' "$($pathSet.Url), refused $($refusedValues -join ' '), then '$($cleared.Url)'" (
        $pathSet.Code -eq 200 -and $pathSet.Url -eq '/standin/' -and @($refusedValues | Where-Object { $_ -eq 400 }).Count -eq 3 -and $kept -eq '/standin/' -and $cleared.Code -eq 200 -and $cleared.Url -eq '')

    # decision requests, with short timers: a card for each new severity 1 action, a reminder after the first
    # wait, the deputy after the second. Sam decides one on the phone and one on the page before the reminder
    $deputy = '000000000003'
    # an earlier check may have left a severity 1 action decided: start with all of them waiting
    foreach ($earlier in @((Get-Plan 'actions').actions | Where-Object { $_.severity -eq 1 -and $_.decision.state -ne 'undecided' })) {
        Invoke-Post "actions/$($earlier.id)/decision" @{ decision = 'reset' } | Out-Null
    }
    $one = @((Get-Plan 'actions').actions | Where-Object { $_.severity -eq 1 -and $_.decision.state -eq 'undecided' } | ForEach-Object { $_.id })
    $quick = if ($one.Count -ge 1) { $one[0] } else { '' }
    $onPage = if ($one.Count -ge 2) { $one[1] } else { '' }
    $silent = if ($one.Count -ge 3) { $one[2] } else { '' }
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' -TimeoutSec 30 | Out-Null
    Invoke-IrisStep 'Forget the sent alerts' @('set sc=##class(MondayRush.WhatsAppAlerts).ForgetSent()') | Out-Null
    function Get-ToDeputy { @(Invoke-RestMethod -Uri "$MockUrl/api/messages?number=$deputy" -TimeoutSec 30 | ForEach-Object { $_ } | Where-Object { $_.direction -eq 'toSam' }) }
    function Get-Mentions { param($Texts, [string]$Id) @($Texts | Where-Object { $_ -and $_.Contains("APPROVE:$Id") }) }
    Invoke-Post 'whatsapp/settings' @{ decisionRequests = $true; reminderSeconds = 12; escalateSeconds = 24; deputyNumber = $deputy } | Out-Null
    try {
        $started = Invoke-Post 'whatsapp/alerts' @{}
        $cards = @{}
        for ($try = 0; $try -lt 40; $try++) {
            foreach ($m in @(Get-ToSam)) {
                $shownCard = Get-Shown $m
                if ($shownCard -and $shownCard.type -eq 'button' -and @($shownCard.buttons)[0].id.StartsWith('APPROVE:')) { $cards[@($shownCard.buttons)[0].id.Substring(8)] = $m }
            }
            if ($one.Count -gt 0 -and @($one | Where-Object { -not $cards.ContainsKey($_) }).Count -eq 0) { break }
            Start-Sleep -Seconds 1
        }
        Add-WaCheck 'a decision request sends the card to Sam for each new severity 1 action' "$($cards.Count) cards for $($one.Count) actions" (
            $one.Count -ge 3 -and $cards.Count -eq $one.Count -and @($one | Where-Object { -not $cards.ContainsKey($_) }).Count -eq 0 -and $started.decisionRequests -eq $one.Count)
        if ($one.Count -ge 3 -and $cards.ContainsKey($quick)) {
            Send-Tap $cards[$quick] "APPROVE:$quick" | Out-Null
            Invoke-Post "actions/$onPage/decision" @{ decision = 'approve'; note = 'verify decision request' } | Out-Null
        }
        for ($try = 0; $try -lt 70; $try++) {
            if (@(Get-ToDeputy).Count -gt 0) { break }
            Start-Sleep -Seconds 1
        }
        # a late message for the other two would arrive at about the same time
        Start-Sleep -Seconds 4
        $samTexts = @(Get-ToSam | Where-Object { -not (Get-Shown $_) } | ForEach-Object { $_.text })
        $deputyTexts = @(Get-ToDeputy | ForEach-Object { $_.text })
        Add-WaCheck 'an action decided on the phone before the reminder gets no reminder and no deputy message' $quick (
            $quick -and (Get-Mentions $samTexts $quick).Count -eq 0 -and (Get-Mentions $deputyTexts $quick).Count -eq 0 -and (Get-Issue $quick).status -eq 'workflow action triggered')
        Add-WaCheck 'an action decided on the page while the request waits sends nothing more' $onPage (
            $onPage -and (Get-Mentions $samTexts $onPage).Count -eq 0 -and (Get-Mentions $deputyTexts $onPage).Count -eq 0)
        $reminders = @(Get-Mentions $samTexts $silent | Where-Object { $_.StartsWith('Reminder: ') })
        Add-WaCheck 'an action nobody decides gets a reminder, then the deputy is asked on the second phone' "$($reminders.Count) reminder, $($deputyTexts.Count) to the deputy" (
            $silent -and $reminders.Count -eq 1 -and $deputyTexts.Count -eq 1 -and $deputyTexts[0].StartsWith('Sam has not decided yet: ') -and
            $deputyTexts[0].Contains("Reply APPROVE:$silent, SNOOZE:$silent`:1 or DISMISS:$silent."))
        Send-AsSam "APPROVE:$silent" $deputy | Out-Null
        for ($try = 0; $try -lt 40; $try++) {
            if (@(Get-ToDeputy).Count -ge 2) { break }
            Start-Sleep -Seconds 1
        }
        $answered = @(Get-ToDeputy)
        $byDeputy = @((Get-Plan 'actions').actions | Where-Object { $_.id -eq $silent -and $_.decision.state -eq 'approved' }).Count
        Add-WaCheck 'the deputy can decide from the second phone' "$($answered.Count) answers" ($answered.Count -ge 2 -and $answered[-1].text.StartsWith('Approved: ') -and $byDeputy -eq 1)
    } finally {
        Invoke-Post 'whatsapp/settings' @{ decisionRequests = $false; reminderSeconds = 0; escalateSeconds = 0; deputyNumber = '' } | Out-Null
        foreach ($id in $one) { Invoke-Post "actions/$id/decision" @{ decision = 'reset' } | Out-Null }
    }

    # everything new goes out in rounds of five, then nothing. Start from an empty record and an empty chat,
    # so an earlier sync or an opened phone page cannot have sent these already
    Invoke-IrisStep 'Forget the sent alerts' @('set sc=##class(MondayRush.WhatsAppAlerts).ForgetSent()') | Out-Null
    Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' -TimeoutSec 30 | Out-Null
    $rounds = 0
    do { $check = Invoke-Post 'whatsapp/alerts' @{}; $rounds++ } while ($check.sent -gt 0 -and $rounds -lt 10)
    $again = Invoke-Post 'whatsapp/alerts' @{}
    $alerts = @(Get-ToSam | Where-Object { $_.text.StartsWith('Monday Rush alert') }).Count
    Add-WaCheck 'new severity 1 actions are alerted once' "$alerts messages, then $($again.sent)" ($alerts -ge 1 -and $alerts -eq $rounds - 1 -and $again.sent -eq 0)

    # the order desk by chat: counts that match the page, one order explained, an unknown id answered kindly
    $deskSummary = (Get-App 'orders?limit=1').summary
    $base = @(Get-ToSam).Count
    Send-AsSam 'ORDERS' | Out-Null
    $counts = (Wait-ToSam ($base + 1))[-1].text
    $wantCounts = "Ships now $($deskSummary.verdicts.SHIPS_NOW.orders), ships later $($deskSummary.verdicts.SHIPS_WHEN.orders), blocked $($deskSummary.verdicts.BLOCKED.orders)."
    Add-WaCheck 'ORDERS gives the counts of the page, in a few lines' "$($counts.Length) characters" ($counts.Contains($wantCounts) -and $counts.Length -lt 1000 -and @($counts -split "`n").Count -le 5)
    $pick = @((Get-App 'orders?verdict=SHIPS_WHEN&limit=1').rows)[0]
    $short = $pick.orderId.Substring(0, 8)
    Send-AsSam "ORDER $short" | Out-Null
    $oneOrder = (Wait-ToSam ($base + 2))[-1].text
    Add-WaCheck 'ORDER <id> says the verdict and the ship date' $short ($oneOrder.Contains($short) -and $oneOrder.Length -lt 1000 -and @($oneOrder -split "`n").Count -le 3 -and $oneOrder.Contains($pick.supplier))
    Send-AsSam 'ORDER zzzzzz' | Out-Null
    $unknown = (Wait-ToSam ($base + 3))[-1].text
    Add-WaCheck 'ORDER with an unknown id is answered in one line' "$($unknown.Length) characters" (@($unknown -split "`n").Count -eq 1 -and $unknown.Contains('zzzzzz') -and $unknown.Length -lt 1000)

    # the demo reset empties the log. Last, because it puts the settings back to the defaults too
    $loggedBefore = (Get-App 'decisions').count
    Invoke-IrisStep 'Demo reset' @('set sc=##class(MondayRush.Demo).Reset()') | Out-Null
    $loggedAfter = (Get-App 'decisions').count
    Add-WaCheck 'the demo reset empties the decision log' "$loggedBefore entries, then $loggedAfter" ($loggedBefore -gt 0 -and $loggedAfter -eq 0)

    # Sam's Monday, the short fast version of scripts\sams-monday.ps1: it has just been reset, plays on the
    # stand-in and puts everything back
    $played = @(& powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\sams-monday.ps1" -Fast -Check -NoReset 2>&1 | ForEach-Object { "$_" })
    $playedCode = $LASTEXITCODE
    $verdictLine = if ($played.Count) { $played[-1] } else { 'no output' }
    $statusAfter = Invoke-RestMethod -Uri "$BaseUrl/monday-rush/whatsapp/status" -Headers $AuthHeader -TimeoutSec 60
    Add-WaCheck "Sam's Monday plays through on the stand-in and leaves the stack as it was" $verdictLine.Substring(0, [math]::Min(60, $verdictLine.Length)) (
        $playedCode -eq 0 -and $verdictLine.StartsWith('SAMS MONDAY OK') -and $statusAfter.mode -eq 'off' -and $statusAfter.decisionRequests -eq $false -and
        $statusAfter.reminderSeconds -eq 0 -and $statusAfter.escalateSeconds -eq 0 -and $statusAfter.deputyNumber -eq '' -and $statusAfter.template -eq '' -and (Get-App 'decisions').count -eq 0)

    # the adapter package on its own: a new namespace with only the adapter classes and the sample
    # production, one text out through its operation, one message in through its webhook, then removed
    $sampleStart = Get-Date
    # docker writes its progress to stderr, which must not count as an error here
    $stopWas = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    $sample = @(& powershell -NoProfile -ExecutionPolicy Bypass -File "$PSScriptRoot\adapter-sample-check.ps1" 2>&1 | ForEach-Object { "$_" })
    $sampleCode = $LASTEXITCODE
    $ErrorActionPreference = $stopWas
    $sampleLine = if ($sample.Count) { $sample[-1] } else { 'no output' }
    Add-WaCheck 'the adapter works alone in a new namespace, with the sample production' ("{0}, {1} s" -f $sampleLine.Substring(0, [math]::Min(24, $sampleLine.Length)), [int]((Get-Date) - $sampleStart).TotalSeconds) (
        $sampleCode -eq 0 -and $sampleLine -eq 'ADAPTER SAMPLE OK')
} catch {
    Add-WaCheck 'WhatsApp loop' $_.Exception.Message $false
} finally {
    if ($waId) { Invoke-Post "actions/$waId/decision" @{ decision = 'reset' } | Out-Null }
    Invoke-Post 'whatsapp/settings' @{ mode = $waWas } | Out-Null
}

Write-Host "`n== WhatsApp through the stand-in"
$script:waChecks | Format-Table Check, Detail, Result -AutoSize -Wrap | Out-String -Width 200 | Write-Host

if ($script:failures -gt 0) {
    Write-Host "VERIFY FAILED: $($script:failures) check(s)"
    $exitCode = 1
} else {
    Write-Host "VERIFY PASSED: $($TableMap.Count) tables, health, $($cubeSource.Count) cubes, $(@($parts).Count) parts, $($script:checks.Count) dashboard checks, $($script:planChecks.Count) readiness checks, $($script:biChecks.Count) analytics checks, $($script:viewChecks.Count) Power BI view checks, $($script:apiChecks.Count) API and self-check checks, $($script:orderChecks.Count) store order checks, $($script:waChecks.Count) WhatsApp checks"
    $exitCode = 0
}
} finally {
    Resume-SyncTask
}

# the task must be back as it was found: active, with a next run time
$syncAfter = Get-SyncState
Write-Host "`n== Sync task after the checks"
Write-Host "before: $syncBefore"
Write-Host "after:  $syncAfter"
if ($syncAfter -match '^found=1 suspended=0 paused=0 next=\d' -or ($syncBefore -match 'suspended=1' -and $syncAfter -match '^found=1 suspended=1 paused=0')) {
    Write-Host 'The sync task is active again and has a next run time: PASS'
} else {
    Write-Host 'The sync task is not back as it was found: FAIL'
    Write-Host 'VERIFY FAILED: the sync task'
    $exitCode = 1
}
exit $exitCode
