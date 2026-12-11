# Loads the app as an IPM module from a copy inside the running container, then runs the setup
# step that cannot be part of the load. The IPM client is in the image. Safe to run twice.
# Needs the stack up: docker compose up -d --build --wait
. "$PSScriptRoot\common.ps1"

if ((Invoke-Iris -Lines 'write !,"IPM=",##class(%Dictionary.CompiledClass).%ExistsId("%IPM.Main"),!') -notmatch 'IPM=1') {
    Write-Error 'The IPM client is not in this container. Rebuild it: docker compose up -d --build --wait'
    exit 1
}
Copy-IpmModule
$loaded = Invoke-Iris -Lines 'zpm "load /external/ipm"', 'write !,"MODULE=",##class(%IPM.Storage.Module).NameExists("monday-rush"),!'
if ($loaded -notmatch 'Activate SUCCESS' -or $loaded -match 'ERROR!' -or $loaded -notmatch 'MODULE=1') {
    Write-Host $loaded
    Write-Error 'IPM did not load the module'
    exit 1
}
$listed = Invoke-Iris -Lines 'zpm "list"'
Write-Host $listed
if ($listed -notmatch 'monday-rush') { Write-Error 'monday-rush is not in zpm list'; exit 1 }
Write-Host 'Setting up what the module loaded (cubes take most of a minute)'
Invoke-IrisStep 'Module setup' @('set sc=##class(MondayRush.Package).Install($system.Util.ManagerDirectory()_"monday-rush/")') | Out-Null
Invoke-RestMethod -Uri "$BaseUrl/monday-rush/settings" -Headers $AuthHeader -TimeoutSec 60 | Out-Null
Write-Host 'IPM LOAD OK: module loaded, setup done, app answers'
exit 0
