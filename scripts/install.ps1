# the advanced route. The plain install is one command: docker compose up -d --build --wait
# This script adds the options (Workbench, Superset, a scenario, IPM) and runs the checks. Fine to re-run:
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

# first, so a bad download or checksum stops the install before anything slow. The image build
# downloads the same files again; this copy is what the checks compare with
Write-Step 'Getting the contest dataset'
Write-Host "       $(Get-Dataset)"

$Images = @(
    'containers.intersystems.com/intersystems/supplychainorchestrator-community:2026.1-1.7.3',
    'python:3.12-alpine'
)
if ($Bi) { $Images += 'apache/superset:6.1.0' }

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

# the image build reads this; an empty SCENARIO is the contest data alone
$env:SCENARIO = $Scenario
Write-Step 'Building the image and starting the containers (the first build takes a few minutes)'
Invoke-Compose @('up', '-d', '--build', '--wait')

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
}

if ($Workbench) {
    Write-Step 'Building and starting the Workbench'
    try { Invoke-Compose @('--profile', 'workbench', 'up', '-d', '--build', 'workbench') }
    catch { Write-Warning "The Workbench did not start, the rest of the install is not affected: $_" }
}
Write-Step 'Loading the Workbench dashboard'
& "$PSScriptRoot\dashboard.ps1"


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
