# reload code + tests and run them (data must be loaded)
. "$PSScriptRoot\common.ps1"

Copy-AppSource
Invoke-IrisStep 'Compile MondayRush' @('set sc=$system.OBJ.LoadDir("/external/app/src","ck",.errors,1)') | Out-Null
Invoke-IrisStep 'Compile tests' @('set sc=$system.OBJ.LoadDir("/external/app/tests","ck",.errors,1)') | Out-Null
$out = Invoke-IrisStep 'Unit tests' @('set sc=##class(MondayRush.Tests.Runner).Run()')
$out -split "`n" | Where-Object { $_ -match '^RESULT ' } | ForEach-Object { Write-Host $_.Substring(7) }
exit 0
