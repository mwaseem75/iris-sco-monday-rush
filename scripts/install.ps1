# full install, fine to re-run:
# powershell -ExecutionPolicy Bypass -File scripts\install.ps1
# add -Workbench to build and start the SCO Workbench as well (needs the network, a few minutes)
#     -Bi to add the Superset report
#     -Scenario frost-week to load that folder of data\scenarios on top of the contest data
#     -Ipm to load the app as an IPM module (downloads the IPM client)
param([switch]$Workbench, [switch]$Bi, [switch]$Ipm, [string]$Scenario = '')
. "$PSScriptRoot\common.ps1"

# a typo here should not cost a whole install
if ($Scenario -and -not (Test-Path -PathType Container "$Root\data\scenarios\$Scenario")) {
    throw "No scenario folder data\scenarios\$Scenario"
}
$IpmVersion = '0.10.11'

$timer = [Diagnostics.Stopwatch]::StartNew()
function Write-Step { param([string]$Text) Write-Host ("[{0,4:N0}s] {1}" -f $timer.Elapsed.TotalSeconds, $Text) }

# first, so a bad download or checksum stops the install before anything slow
Write-Step 'Getting the contest dataset'
Write-Host "       $(Get-Dataset)"
# forget the previous choice first, then merge again if one was asked for
if (Test-Path $ScenarioFile) { Remove-Item -Force $ScenarioFile }
if (Test-Path $MergedDir) { Remove-Item -Recurse -Force $MergedDir }
$DataDir = $DatasetDir
if ($Scenario) {
    Write-Step "Adding the $Scenario scenario to a copy of the contest files"
    Merge-Scenario $Scenario $DatasetDir $MergedDir
    $Scenario | Out-File -Encoding ascii $ScenarioFile
    $DataDir = $MergedDir
}

$Images = @(
    'containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3',
    'containers.intersystems.com/intersystems/webgateway:2026.1',
    'python:3.12-alpine'
)
if ($Bi) { $Images += 'apache/superset:6.1.0' }
$Cubes = 'ProductInventoryCube', 'SalesOrderCube', 'SalesOrderLineCube', 'SalesShipmentCube', 'SupplyShipmentCube'

function Wait-Until {
    param([string]$What, [scriptblock]$Test, [int]$TimeoutSec = 420)
    $deadline = (Get-Date).AddSeconds($TimeoutSec)
    while ((Get-Date) -lt $deadline) {
        $ok = $false
        try { $ok = [bool](& $Test) } catch { }
        if ($ok) { return }
        Start-Sleep -Seconds 5
    }
    throw "Gave up after $TimeoutSec s waiting for $What"
}

Write-Step 'Pulling images anonymously'
# throwaway docker config so a stale saved login is never sent.
# a bare {} was not enough, it needs a dummy auths entry
$anonDir = Join-Path ([IO.Path]::GetTempPath()) ("mr-docker-anon-" + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $anonDir | Out-Null
'{"auths":{"anonymous.invalid":{}}}' | Out-File -Encoding ascii "$anonDir\config.json"
$savedConfig = $env:DOCKER_CONFIG
try {
    $env:DOCKER_CONFIG = $anonDir
    foreach ($image in $Images) {
        $ErrorActionPreference = 'Continue'
        docker pull --quiet $image
        $pulled = ($LASTEXITCODE -eq 0)
        if (-not $pulled) {
            docker image inspect $image --format '{{.Id}}' | Out-Null
            $cached = ($LASTEXITCODE -eq 0)
        }
        $ErrorActionPreference = 'Stop'
        if (-not $pulled) {
            if (-not $cached) { throw "Could not pull $image. Is Docker running and the network up?" }
            Write-Warning "Pull failed, using the local copy of $image"
        }
    }
} finally {
    $env:DOCKER_CONFIG = $savedConfig
    Remove-Item -Recurse -Force $anonDir
}

Write-Step 'Starting the containers'
# the gateway copies CSP.conf once and then ignores changes, so drop a stale copy
$live = "$Root\webgateway\durable\webgateway\CSP.conf"
if ((Test-Path $live) -and ((Get-Content $live -Raw) -replace "`r", '') -cne ((Get-Content "$Root\webgateway\CSP.conf" -Raw) -replace "`r", '')) {
    Write-Step 'Gateway configuration changed, recreating the gateway'
    Invoke-Compose @('rm', '-sf', 'webgateway')
    Remove-Item -Recurse -Force "$Root\webgateway\durable"
}
New-Item -ItemType Directory -Force "$Root\external" | Out-Null
Invoke-Compose @('up', '-d')

Write-Step 'Waiting for the database'
Wait-Until 'IRIS and the supply chain classes' {
    $out = Invoke-Iris -Lines 'write !,"READY=",##class(%Dictionary.CompiledClass).%ExistsId("SC.Core.Util.DataLoader"),!'
    $out -match 'READY=1'
}

# fresh db wants a password change. flag lives in the db, so it resets with it
$flag = Invoke-Iris -Lines 'write !,"DONE=",$get(^MondayRush("install","unexpired"),0),!'
if ($flag -match 'DONE=1') {
    Write-Step 'Default passwords were already un-expired'
} else {
    Write-Step 'Un-expiring default passwords (local development only)'
    Invoke-IrisStep 'Un-expire passwords' -Namespace '%SYS' @('set sc=##class(Security.Users).UnExpireUserPasswords("*")') | Out-Null
    Invoke-IrisStep 'Save install flag' @('set ^MondayRush("install","unexpired")=1,sc=1') | Out-Null
}

Write-Step 'Waiting for the portal and REST API'
Wait-Until 'the portal' {
    $page = Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/csp/sys/%25CSP.Portal.Home.zen?`$NAMESPACE=SC" -Headers $AuthHeader -TimeoutSec 20
    $api = Invoke-WebRequest -UseBasicParsing -Uri "$BaseUrl/api/SC/scdata/v1/backend-version" -Headers $AuthHeader -TimeoutSec 20
    $page.StatusCode -eq 200 -and $page.Content -notmatch 'Password change' -and $api.StatusCode -eq 200
}

Write-Step 'Staging the CSV files'
$stage = "$Root\external\contest_data"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage | Out-Null
foreach ($csv in $TableMap.Keys) { Copy-Item "$DataDir\$csv.csv" $stage -Force }
# BOM only: the loader needs a header without spaces and 0/1 instead of NO/YES
$bom = @(Get-Content "$DataDir\BOM.csv")
$bom[0] = $bom[0] -replace ' ', ''
for ($i = 1; $i -lt $bom.Count; $i++) {
    $fields = $bom[$i].Split(',')
    if ($fields.Count -ge 7) {
        if ($fields[6] -eq 'NO') { $fields[6] = '0' } elseif ($fields[6] -eq 'YES') { $fields[6] = '1' }
        $bom[$i] = $fields -join ','
    }
}
[IO.File]::WriteAllLines("$stage\BOM.csv", [string[]]$bom)

$expected = @{}
foreach ($csv in $TableMap.Keys) { $expected[$TableMap[$csv]] = Get-CsvRowCount $csv }

function Get-WrongTables {
    foreach ($table in $TableMap.Values) {
        $actual = Get-TableRowCount $table
        if ($actual -ne $expected[$table]) { "$table has $actual rows, expected $($expected[$table])" }
    }
}

# equal counts are not enough when the choice of scenario changed
$before = if ((Invoke-Iris -Lines 'write !,"SCN=",$get(^MondayRush("install","scenario")),"|",!') -match '(?m)^SCN=([\w-]*)\|') { $Matches[1] } else { '?' }
if ($before -ceq $Scenario -and @(Get-WrongTables).Count -eq 0) {
    Write-Step 'Row counts already match, not loading again'
} else {
    # the loader is only known to work on empty tables
    Write-Step 'Emptying the tables'
    foreach ($table in $TableMap.Values) {
        if ((Get-TableRowCount $table) -gt 0) { Invoke-Sql "DELETE FROM SC_Data.$table" | Out-Null }
    }
    Write-Step 'Loading the data'
    Invoke-IrisStep 'LoadData' @('set sc=##class(SC.Core.Util.DataLoader).LoadData("/external/contest_data/")') | Out-Null
    # LoadData skips BOM, so it has its own call
    $bomLog = Invoke-IrisStep 'LoadBOM' @('set sc=##class(SC.Core.Util.DataLoader).LoadBOM("/external/contest_data/")')
    # the loader reports success even when a table gets no rows, so count them
    $wrong = @(Get-WrongTables)
    if ($wrong.Count -gt 0) {
        Write-Host $bomLog
        throw "Load is incomplete: $($wrong -join '; ')"
    }
}
Invoke-IrisStep 'Remember the scenario' @("set ^MondayRush(`"install`",`"scenario`")=`"$Scenario`",sc=1") | Out-Null
Write-Step 'Row counts match the CSV files'

# rebuild also drops dimension members left over from deleted rows
Write-Step 'Rebuilding cubes'
foreach ($cube in $Cubes) {
    # SCO syncs cubes every minute and locks them, so retry
    for ($attempt = 1; ; $attempt++) {
        try {
            Invoke-IrisStep "Build $cube" @("set sc=##class(%DeepSee.Utils).%BuildCube(`"$cube`",0,0)") | Out-Null
            break
        } catch {
            if ($attempt -ge 12) { throw }
            Write-Step "$cube was not built, trying again in 10 s"
            Start-Sleep -Seconds 10
        }
    }
}

# our classes use the WeatherReading class, so the object has to exist before they compile
Write-Step 'Creating the WeatherReading object'
if ((Invoke-Iris -Lines 'write !,"HAS=",##class(%Dictionary.CompiledClass).%ExistsId("SC.Data.WeatherReading"),!') -notmatch 'HAS=1') {
    $made = Invoke-RestMethod -Method Post -Uri "$BaseUrl/api/SC/scmodel/v1/objects" -Headers $AuthHeader -ContentType 'application/json' -Body ([IO.File]::ReadAllBytes("$PSScriptRoot\weather-object.json")) -TimeoutSec 180
    if ($made.status -ne 'Success') { throw "WeatherReading was not created: $($made.message)" }
}

if ($Ipm) {
    Write-Step "Installing the IPM client $IpmVersion (from pm.community.intersystems.com)"
    if ((Invoke-Iris -Lines 'write !,"IPM=",##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main"),!') -notmatch 'IPM=1') {
        # the image keeps a routine mapping from a package manager it no longer has. with it in
        # place the client installer fails with "'Name' key value of 'zpm' was not found"
        Invoke-IrisStep 'Old IPM routine mapping' -Namespace '%SYS' @('set sc=$select(##class(Config.MapRoutines).Exists("SC","%IPM.*"):##class(Config.MapRoutines).Delete("SC","%IPM.*"),1:1)') | Out-Null
        # the documented installer, with a fixed version in place of "latest"
        try { Invoke-IrisStep 'IPM client' @(
            'set r=##class(%Net.HttpRequest).%New(),r.Server="pm.community.intersystems.com",r.SSLConfiguration="ISC.FeatureTracker.SSL.Config"'
            "set sc=r.Get(`"/packages/zpm/$IpmVersion/installer`")"
            'if $system.Status.IsOK(sc) set sc=$select(r.HttpResponse.StatusCode=200:$system.OBJ.LoadStream(r.HttpResponse.Data,"c"),1:$system.Status.Error(5001,"HTTP "_r.HttpResponse.StatusCode))'
        ) | Out-Null }
        catch { throw 'The IPM client did not install (see the lines above). Install again without -Ipm.' }
    }
    Write-Step 'Loading the app with IPM'
    Copy-IpmModule
    $loaded = Invoke-Iris -Lines 'zpm "load /external/ipm"', 'write !,"MODULE=",##class(%IPM.Storage.Module).NameExists("monday-rush"),!'
    if ($loaded -notmatch 'Activate SUCCESS' -or $loaded -match 'ERROR!') {
        Write-Host $loaded
        throw 'IPM did not load the module'
    }
    Write-Host (Invoke-Iris -Lines 'zpm "list"')
    Write-Step 'Setting up what the module loaded (cubes take most of a minute)'
    Invoke-IrisStep 'Module setup' @('set sc=##class(MondayRush.Package).Install($system.Util.ManagerDirectory()_"monday-rush/")') | Out-Null
} else {
    Write-Step 'Loading the MondayRush classes'
    Copy-AppSource
    Invoke-IrisStep 'Compile MondayRush' @('set sc=$system.OBJ.LoadDir("/external/app/src","ck",.errors,1)') | Out-Null

    # LateOrderCube takes most of a minute
    Write-Step 'Building the MondayRush cubes'
    Invoke-IrisStep 'Build MondayRush cubes' @('set sc=##class(MondayRush.Cubes).BuildAll()') | Out-Null

    # KPIs need their cube to exist, so after the builds
    Write-Step 'Loading the KPI definitions'
    $kpiUrl = "$BaseUrl/api/SC/scbi/v1/kpi/definitions"
    # empty list comes back as a message object
    $existing = @(Invoke-RestMethod -Uri $kpiUrl -Headers $AuthHeader -TimeoutSec 120 | ForEach-Object { $_.name })
    foreach ($file in Get-ChildItem "$Root\kpi\*.json") {
        $name = $file.BaseName
        # POST rejects an existing name
        $method, $uri = if ($existing -ccontains $name) { 'Put', "$kpiUrl/$name" } else { 'Post', $kpiUrl }
        $reply = Invoke-RestMethod -Method $method -Uri $uri -Headers $AuthHeader -ContentType 'application/json' -Body ([IO.File]::ReadAllBytes($file.FullName)) -TimeoutSec 120
        if ($reply.name -ne $name) { throw "KPI $name was not saved: $($reply.Message)" }
        Write-Host "       $name ($($method.ToUpper()))"
    }

    Write-Step 'Creating /monday-rush and switching Analytics on'
    Invoke-IrisStep 'Web applications' @('set sc=##class(MondayRush.Setup).WebApps()') | Out-Null
    # left by a package install, and it would point the page at the wrong folder
    Invoke-IrisStep 'Web folder' @('kill ^MondayRush("webRoot") set sc=1') | Out-Null
}

Write-Step 'Checking the weather feed container'
try {
    Wait-Until 'the weather feed' -TimeoutSec 60 {
        (Invoke-Iris -Lines 'write !,"FEED=",##class(MondayRush.Weather).FeedStatus(),"|",!') -match 'FEED=\|'
    }
} catch {
    Write-Host (Invoke-Iris -Lines 'write !,"FEED=",##class(MondayRush.Weather).FeedStatus(),!')
    throw 'The weather-feed container does not answer. See: docker compose ps weather-feed, docker compose logs weather-feed'
}

Write-Step 'Setting up the weather feed'
& "$PSScriptRoot\weather-setup.ps1" -SkipCopy
if ($LASTEXITCODE -ne 0) { throw 'Weather setup failed' }

Write-Step 'Setting up WhatsApp (off until switched on)'
Invoke-IrisStep 'WhatsApp' @('set sc=##class(MondayRush.Setup).WhatsApp()') | Out-Null

Write-Step 'Scheduling the action sync'
Invoke-IrisStep 'Sync task' @('set sc=##class(MondayRush.SyncTask).Install()') | Out-Null

# second run is a no-op
Write-Step 'Syncing actions to SCO issues'
$sync = Invoke-RestMethod -Method Post -Uri "$BaseUrl/monday-rush/actions/sync" -Headers $AuthHeader -ContentType 'application/json' -Body '' -TimeoutSec 120
Write-Host "       created $($sync.created), updated $($sync.updated), closed $($sync.closed), open $($sync.openIssues)"

if ($Workbench) {
    Write-Step 'Building and starting the Workbench'
    try { Invoke-Compose @('--profile', 'workbench', 'up', '-d', '--build', 'workbench') }
    catch { Write-Warning "The Workbench did not start, the rest of the install is not affected: $_" }
}
Write-Step 'Loading the Workbench dashboard'
& "$PSScriptRoot\dashboard.ps1"

Write-Step 'Creating the SQL views for BI tools'
Invoke-IrisStep 'BI views' @('set sc=##class(MondayRush.BiViews).Create()') | Out-Null

if ($Bi) {
    Write-Step 'Building and starting Superset'
    Invoke-Compose @('--profile', 'bi', 'up', '-d', '--build', 'bi')
    Write-Step 'Waiting for Superset'
    Wait-Until 'Superset' -TimeoutSec 300 {
        (Invoke-WebRequest -UseBasicParsing -Uri "$BiUrl/health" -TimeoutSec 10).StatusCode -eq 200
    }
    Write-Step 'Importing the report'
    Invoke-Compose @('exec', '-T', 'bi', '/app/.venv/bin/python', '/app/monday/import.py')
}

Write-Step 'Running the checks'
& "$PSScriptRoot\verify.ps1"
$result = $LASTEXITCODE
Write-Step ("Install finished in {0:N0} s; checks {1}" -f $timer.Elapsed.TotalSeconds, $(if ($result -eq 0) { 'passed' } else { 'FAILED' }))
Write-Host "       The Monday page: $BaseUrl/monday-rush/"
if ($Bi) { Write-Host "       The Superset report: $BiUrl/superset/dashboard/monday-rush/" }
exit $result
