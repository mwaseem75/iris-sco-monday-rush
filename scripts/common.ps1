# dot-source me: . "$PSScriptRoot\common.ps1"

$ErrorActionPreference = 'Stop'
# keep piped commands plain ASCII
$OutputEncoding = [System.Text.Encoding]::ASCII

$Root = Split-Path -Parent $PSScriptRoot
# same order as docker compose: environment first, then .env, then the default
$WebPort = $env:SCO_WEB_PORT
if (-not $WebPort -and (Test-Path "$Root\.env")) {
    $WebPort = Get-Content "$Root\.env" | ForEach-Object { if ($_ -match '^\s*SCO_WEB_PORT\s*=\s*(\d+)') { $Matches[1] } } | Select-Object -Last 1
}
if (-not $WebPort) { $WebPort = 52773 }
$BaseUrl = if ($env:MR_BASE_URL) { $env:MR_BASE_URL } else { "http://localhost:$WebPort" }
$BiPort = $env:BI_PORT
if (-not $BiPort -and (Test-Path "$Root\.env")) {
    $BiPort = Get-Content "$Root\.env" | ForEach-Object { if ($_ -match '^\s*BI_PORT\s*=\s*(\d+)') { $Matches[1] } } | Select-Object -Last 1
}
if (-not $BiPort) { $BiPort = 8088 }
$BiUrl = "http://localhost:$BiPort"
$MockPort = $env:WHATSAPP_MOCK_PORT
if (-not $MockPort -and (Test-Path "$Root\.env")) {
    $MockPort = Get-Content "$Root\.env" | ForEach-Object { if ($_ -match '^\s*WHATSAPP_MOCK_PORT\s*=\s*(\d+)') { $Matches[1] } } | Select-Object -Last 1
}
if (-not $MockPort) { $MockPort = 8089 }
$MockUrl = "http://localhost:$MockPort"
# local development defaults only
$ScoUser = if ($env:SCO_USER) { $env:SCO_USER } else { 'superuser' }
$ScoPassword = if ($env:SCO_PASSWORD) { $env:SCO_PASSWORD } else { 'SYS' }
$AuthHeader = @{ Authorization = 'Basic ' + [Convert]::ToBase64String([Text.Encoding]::ASCII.GetBytes("${ScoUser}:${ScoPassword}")) }

# The 17 contest CSV files are not in this repo. The installer downloads them from the contest
# setup repository at one fixed commit and checks each file against scripts\dataset.sha256.
# DATASET_DIR points at a folder that already holds the files (offline use).
$DatasetCommit = '90f15b90705043aab2cd79092db925acc3604a62'
$DatasetUrl = if ($env:DATASET_URL) { $env:DATASET_URL } else { "https://raw.githubusercontent.com/isc-chlangle/sc-developer-contest-setup/$DatasetCommit/dataset" }
$DatasetDir = if ($env:DATASET_DIR) { $env:DATASET_DIR } else { "$Root\data\dataset" }

# A stack built with SCENARIO=<name> holds the contest rows plus the rows of that scenario folder.
# Initialize-DataDir asks the stack which one it has and points $DataDir at matching files, so the
# checks compare with what was really loaded.
$MergedDir = "$Root\external\scenario_data"
$ActiveScenario = ''
$DataDir = $DatasetDir

# csv name -> table. children first so deletes go in a safe order
$TableMap = [ordered]@{
    'BOM' = 'BOM'; 'purchaseOrderLines' = 'PurchaseOrderLine'; 'salesOrderLines' = 'SalesOrderLine'
    'salesShipmentLines' = 'SalesShipmentLine'; 'supplyShipmentLines' = 'SupplyShipmentLine'
    'demandPlan' = 'DemandPlan'; 'inventoryThresholds' = 'InventoryThreshold'; 'productInventory' = 'ProductInventory'
    'salesShipments' = 'SalesShipment'; 'supplyShipments' = 'SupplyShipment'; 'purchaseOrders' = 'PurchaseOrder'
    'salesOrders' = 'SalesOrder'; 'carriers' = 'Carrier'; 'customers' = 'Customer'; 'suppliers' = 'Supplier'
    'products' = 'Product'; 'locations' = 'Location'
}

# Docker writes progress to stderr, which Windows PowerShell can treat as an error, so judge by exit code
function Invoke-Compose {
    param([string[]]$Arguments)
    $ErrorActionPreference = 'Continue'
    & docker compose --project-directory $Root -f "$Root\docker-compose.yml" @Arguments
    if ($LASTEXITCODE -ne 0) { throw "docker compose $($Arguments -join ' ') failed (exit $LASTEXITCODE)" }
}

function Invoke-Iris {
    param([string[]]$Lines, [string]$Namespace = 'SC')
    $ErrorActionPreference = 'Continue'
    $text = (@($Lines) + 'halt') -join "`n"
    # PS adds CRs, and on some consoles a BOM even with ASCII output.
    # iris session chokes on both, hence the tr.
    $out = $text | & docker compose --project-directory $Root -f "$Root\docker-compose.yml" exec -T sco sh -c "tr -d '\r\357\273\277' | iris session iris -U $Namespace"
    return ($out -join "`n")
}

# iris session exits 0 even on errors. each step has to set sc,
# and no sc counts as a failure
function Invoke-IrisStep {
    param([string]$Name, [string[]]$Commands, [string]$Namespace = 'SC')
    $check = 'write !,$select(''$data(sc):"MR-FAIL command did not run",$system.Status.IsOK(sc):"MR-OK",1:"MR-FAIL "_$system.Status.GetErrorText(sc)),!'
    $out = Invoke-Iris -Namespace $Namespace -Lines (@('kill sc') + $Commands + $check)
    if ($out -notmatch '(?m)^MR-OK' -or $out -match '(?m)^MR-FAIL') {
        Write-Host $out
        throw "$Name failed"
    }
    return $out
}

function Invoke-Sql {
    param([string]$Query)
    $body = @{ query = $Query } | ConvertTo-Json -Compress
    $reply = Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/atelier/v1/SC/action/query" -Headers $AuthHeader -ContentType 'application/json' -Body $body -TimeoutSec 120
    if (@($reply.status.errors).Count -gt 0) { throw "SQL failed: $($reply.status.summary)" }
    return $reply.result.content
}

function Get-CsvRowCount {
    param([string]$Name)
    return @(Import-Csv -Path "$DataDir\$Name.csv").Count
}

function Get-TableRowCount {
    param([string]$Table)
    return [int]@(Invoke-Sql "SELECT COUNT(*) AS n FROM SC_Data.$Table")[0].n
}

# Get-Dataset: leaves 17 checked files in $DataDir, or throws with a clear message.
# Files that already match their checksum are not downloaded again.
function Get-Dataset {
    $sums = @(Get-Content "$PSScriptRoot\dataset.sha256" | Where-Object { $_.Trim() })
    if ($env:DATASET_DIR -and -not (Test-Path -PathType Container $env:DATASET_DIR)) {
        throw "DATASET_DIR is set to $($env:DATASET_DIR), which is not a folder"
    }
    New-Item -ItemType Directory -Force $DatasetDir | Out-Null
    $fresh = 0
    foreach ($line in $sums) {
        $want, $name = $line.Trim() -split '\s+', 2
        $file = Join-Path $DatasetDir $name
        $have = if (Test-Path $file) { (Get-FileHash -Algorithm SHA256 $file).Hash.ToLower() } else { '' }
        if ($have -eq $want) { continue }
        if ($env:DATASET_DIR) {
            if (-not $have) { throw "DATASET_DIR is missing $name" }
            throw "$name in DATASET_DIR does not match scripts\dataset.sha256"
        }
        $fresh++
        $part = "$file.part"
        try {
            [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
            Invoke-WebRequest -UseBasicParsing -Uri "$DatasetUrl/$name" -OutFile $part -TimeoutSec 120
        } catch {
            Remove-Item -Force $part -ErrorAction SilentlyContinue
            throw "Could not download $DatasetUrl/$name. Check the network, or get the files yourself and set DATASET_DIR. ($($_.Exception.Message))"
        }
        $got = (Get-FileHash -Algorithm SHA256 $part).Hash.ToLower()
        if ($got -ne $want) {
            Remove-Item -Force $part
            throw "Checksum failed for ${name}: expected $want, got $got"
        }
        Move-Item -Force $part $file
    }
    return "$($sums.Count) files checked, $fresh downloaded"
}

# contest files plus the scenario rows, appended to the tables of the same name
function Merge-Scenario {
    param([string]$Name, [string]$Source, [string]$Target)
    $folder = "$Root\data\scenarios\$Name"
    if ($Name -notmatch '^[\w-]+$' -or -not (Test-Path -PathType Container $folder)) { throw "No scenario folder data\scenarios\$Name" }
    if (Test-Path $Target) { Remove-Item -Recurse -Force $Target }
    New-Item -ItemType Directory -Force $Target | Out-Null
    foreach ($csv in $TableMap.Keys) { Copy-Item "$Source\$csv.csv" $Target -Force }
    $plain = New-Object Text.UTF8Encoding $false
    $extras = @(Get-ChildItem "$folder\*.csv")
    if (-not $extras) { throw "No CSV files in $folder" }
    foreach ($extra in $extras) {
        if ($TableMap.Keys -cnotcontains $extra.BaseName) { throw "$($extra.Name) matches no contest table" }
        $base = [IO.File]::ReadAllText("$Target\$($extra.Name)", $plain)
        $more = [IO.File]::ReadAllText($extra.FullName, $plain)
        $header, $rows = $more -split "`n", 2
        if ($base.Split("`n")[0].TrimEnd() -cne $header.TrimEnd()) { throw "$($extra.Name) has a different header than the contest file" }
        if (-not $base.EndsWith("`n")) { $base += "`r`n" }
        [IO.File]::WriteAllText("$Target\$($extra.Name)", $base + $rows, $plain)
    }
}

# a clean module folder for IPM, copied into the container as /external/ipm
function Copy-IpmModule {
    $target = "$Root\external\ipm"
    if (Test-Path $target) { Remove-Item -Recurse -Force $target }
    New-Item -ItemType Directory -Force "$target\src\MondayRush" | Out-Null
    Copy-Item "$Root\module.xml" $target
    Copy-Item "$Root\src\MondayRush\*.cls" "$target\src\MondayRush\"
    Copy-Item -Recurse "$Root\src\MondayRush\WhatsApp" "$target\src\MondayRush\"
    Copy-Item -Recurse "$Root\web", "$Root\kpi" $target
    New-Item -ItemType Directory -Force "$target\docs" | Out-Null
    Copy-Item "$Root\docs\openapi.yaml" "$target\docs\"
    New-Item -ItemType Directory -Force "$target\python" | Out-Null
    Copy-Item -Recurse "$Root\python\mondayrush" "$target\python\"
    Get-ChildItem "$target\python" -Recurse -Directory -Filter __pycache__ | Remove-Item -Recurse -Force
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'rm', '-rf', '/external/ipm')
    Invoke-Compose @('cp', $target, 'sco:/external/ipm')
}

# the working tree's source and tests into the running container, so test.ps1 checks what is on
# disk and not only what the image was built with. The app itself reads /external/app/web
function Copy-AppSource {
    $target = "$Root\external\app"
    if (Test-Path $target) { Remove-Item -Recurse -Force $target }
    New-Item -ItemType Directory -Force "$target\src", "$target\tests", "$target\web" | Out-Null
    Copy-Item -Recurse "$Root\web\*" "$target\web\"
    Copy-Item "$Root\docs\openapi.yaml" "$target\web\openapi.yaml"
    Copy-Item "$Root\src\MondayRush\*.cls" "$target\src\"
    Copy-Item -Recurse "$Root\src\MondayRush\WhatsApp" "$target\src\"
    Copy-Item "$Root\tests\*.cls" "$target\tests\"
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'rm', '-rf', '/external/app/src', '/external/app/tests', '/external/app/web')
    Invoke-Compose @('cp', "$target\.", 'sco:/external/app')
    # the Embedded Python module sits in IRIS's Python folder, not with the classes
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'rm', '-rf', '/usr/irissys/mgr/python/mondayrush')
    Invoke-Compose @('cp', "$Root\python\mondayrush", 'sco:/usr/irissys/mgr/python/')
    # docker cp makes root the owner; IPM (which runs as the database user) must be able to replace the files
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'chown', '-R', 'irisowner:irisowner', '/usr/irissys/mgr/python/mondayrush', '/external/app')
}

# fetch the contest files if they are missing and, when the running stack was built with a
# scenario, merge it into $MergedDir. Sets $ActiveScenario and $DataDir.
function Initialize-DataDir {
    Get-Dataset | Out-Null
    $answer = ''
    try { $answer = Invoke-Iris -Lines 'write !,"SCN=",$get(^MondayRush("install","scenario")),"|",!' } catch { }
    $script:ActiveScenario = if ($answer -match 'SCN=([A-Za-z0-9_-]*)\|') { $Matches[1] } else { '' }
    $script:DataDir = $DatasetDir
    if ($script:ActiveScenario) {
        New-Item -ItemType Directory -Force "$Root\external" | Out-Null
        Merge-Scenario $script:ActiveScenario $DatasetDir $MergedDir
        $script:DataDir = $MergedDir
    }
}

# The sync task runs every ten minutes. It sends its own WhatsApp alert and warms the plan, which
# can land in the middle of a check that counts alerts or times a call. The scripts that do that
# pause the task while they run and put it back as they found it. A script that runs inside
# another one leaves it to the outer one. Call Resume-SyncTask from a finally block.
$script:syncOwner = $false

function Suspend-SyncTask {
    if ($env:MR_SYNC_PAUSED) { return }
    Invoke-IrisStep 'Pause the sync task' @('set sc=##class(MondayRush.SyncTask).Pause()') | Out-Null
    $env:MR_SYNC_PAUSED = '1'
    $script:syncOwner = $true
}

function Resume-SyncTask {
    if (-not $script:syncOwner) { return }
    $script:syncOwner = $false
    Remove-Item Env:\MR_SYNC_PAUSED -ErrorAction SilentlyContinue
    try { Invoke-IrisStep 'Resume the sync task' @('set sc=##class(MondayRush.SyncTask).Resume()') | Out-Null }
    catch { Write-Host 'The sync task could not be resumed. Run scripts\sync-task.ps1 resume.' }
}

# one line, e.g. "found=1 suspended=0 paused=0 next=2026-12-12_10:20:00"
function Get-SyncState {
    $out = Invoke-Iris @('write !,"SYNCSTATE ",##class(MondayRush.SyncTask).StateLine(),!')
    $line = ($out -split "`n" | Where-Object { $_ -match '^SYNCSTATE ' } | Select-Object -First 1)
    if ($line) { return $line.Substring(10).Trim() }
    return ''
}
