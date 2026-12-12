# the 10 minute sync task: status, pause or resume. The check scripts pause it themselves and put
# it back; run "resume" by hand only if one of them was killed before it could
param([ValidateSet('status', 'pause', 'resume')][string]$Action = 'status')
. "$PSScriptRoot\common.ps1"

switch ($Action) {
    'pause' { Invoke-IrisStep 'Pause the sync task' @('set sc=##class(MondayRush.SyncTask).Pause()') | Out-Null }
    'resume' { Invoke-IrisStep 'Resume the sync task' @('set sc=##class(MondayRush.SyncTask).Resume()') | Out-Null }
}
Write-Host (Get-SyncState)
