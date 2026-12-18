# Sam's Monday on the WhatsApp stand-in, narrated. Starts from the default data and puts it back.
#   -Fast   shorter timers        -Check   no narration, short path, exit code 0 or 1 (used by verify)
#   -NoReset   do not reset first, for a caller that has just done it
param([switch]$Fast, [switch]$Check, [switch]$NoReset)
. "$PSScriptRoot\common.ps1"

$python = $null
foreach ($candidate in 'python', 'python3') {
    $found = Get-Command $candidate -ErrorAction SilentlyContinue
    if (-not $found) { continue }
    & $found.Source -c 'import sys; sys.exit(sys.version_info[0] != 3)'
    if ($LASTEXITCODE -eq 0) { $python = $found.Source; break }
}
if (-not $python) { Write-Host 'Python 3 is needed to play the scenario'; exit 1 }

Suspend-SyncTask
try {
    $env:MR_RESET = "powershell -NoProfile -ExecutionPolicy Bypass -File `"$PSScriptRoot\demo-reset.ps1`""
    $env:MR_BASE_URL = $BaseUrl
    $env:MR_MOCK_URL = $MockUrl
    $arguments = @("$PSScriptRoot\sams-monday.py")
    if ($Fast) { $arguments += '--fast' }
    if ($Check) { $arguments += '--check' }
    if ($NoReset) { $arguments += '--no-reset' }
    & $python -I @arguments
    $code = $LASTEXITCODE
} finally {
    Resume-SyncTask
}
exit $code
