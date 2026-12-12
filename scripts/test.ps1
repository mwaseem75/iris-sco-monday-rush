# reload code + tests and run them (data must be loaded)
. "$PSScriptRoot\common.ps1"

# the sync task must not warm the plan or send an alert while the tests change settings
Suspend-SyncTask
try {
Copy-AppSource
Invoke-IrisStep 'Compile MondayRush' @('set sc=$system.OBJ.LoadDir("/external/app/src","ck",.errors,1)') | Out-Null
Invoke-IrisStep 'Compile tests' @('set sc=$system.OBJ.LoadDir("/external/app/tests","ck",.errors,1)') | Out-Null
$out = Invoke-IrisStep 'Unit tests' @('set sc=##class(MondayRush.Tests.Runner).Run()')
$out -split "`n" | Where-Object { $_ -match '^RESULT ' } | ForEach-Object { Write-Host $_.Substring(7) }
} finally { Resume-SyncTask }
exit 0
