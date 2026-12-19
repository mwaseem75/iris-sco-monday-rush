# Proves the WhatsApp adapter package stands on its own. Makes a new empty namespace in the running
# container, loads only src\MondayRush\WhatsApp and samples\whatsapp-adapter (nothing else of Monday
# Rush), starts the sample production, sends one text through its operation to the stand-in, sends one
# inbound message from the stand-in to its webhook, checks that the echo arrives, and removes the
# namespace again. Needs the stack running, with the stand-in. About 40 seconds.
. "$PSScriptRoot\common.ps1"

$namespace = 'SAMPLEWA'
$databaseDir = '/usr/irissys/mgr/samplewa/'
$number = '000000000001'
$stage = Join-Path ([IO.Path]::GetTempPath()) ('whatsapp-sample-' + [guid]::NewGuid().ToString('N'))

$python = $null
foreach ($candidate in 'python', 'python3') {
    $found = Get-Command $candidate -ErrorAction SilentlyContinue
    if (-not $found) { continue }
    & $found.Source -c 'import sys; sys.exit(sys.version_info[0] != 3)'
    if ($LASTEXITCODE -eq 0) { $python = $found.Source; break }
}
if (-not $python) { Write-Host 'Python 3 is needed for the HTTP part of this check'; exit 1 }

function Write-Step { param([string]$Text) Write-Host "  $Text" }

function Remove-SampleNamespace {
    Invoke-Iris -Namespace '%SYS' -Lines @(
        "set sc=##class(Config.Namespaces).Delete(""$namespace"")",
        "set sc=##class(Config.Databases).Delete(""$namespace"")",
        "set sc=##class(SYS.Database).DeleteDatabase(""$databaseDir"")",
        'set sc=##class(Security.Applications).Delete("/sample-whatsapp")',
        'set sc=##class(Security.Roles).Delete("SampleWhatsAppWebhook")') | Out-Null
    try { Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'rm', '-rf', '/tmp/whatsapp-sample', '/tmp/whatsapp-snippets', $databaseDir) | Out-Null } catch { }
}

function Clear-Stand-In {
    try { Invoke-RestMethod -Method Post -Uri "$MockUrl/api/clear" -ContentType 'application/json' -Body '{}' -TimeoutSec 30 | Out-Null } catch { }
}

$code = 0
Suspend-SyncTask
try {
    # the leftovers of an earlier run that was stopped
    Remove-SampleNamespace

    Write-Step 'copy the adapter package and the sample into the container'
    New-Item -ItemType Directory -Force "$stage\MondayRush\WhatsApp", "$stage\sample" | Out-Null
    Copy-Item "$Root\src\MondayRush\WhatsApp\*.cls" "$stage\MondayRush\WhatsApp\"
    Copy-Item "$Root\samples\whatsapp-adapter\src\Sample" "$stage\sample\" -Recurse
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'rm', '-rf', '/tmp/whatsapp-sample') | Out-Null
    Invoke-Compose @('cp', "$stage\.", 'sco:/tmp/whatsapp-sample') | Out-Null
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'chmod', '-R', 'a+rX', '/tmp/whatsapp-sample') | Out-Null

    Write-Step "create the namespace $namespace with its own database"
    Invoke-IrisStep 'Create the namespace' -Namespace '%SYS' -Commands @(
        "set dir=""$databaseDir""",
        'if ##class(%File).CreateDirectoryChain(dir) set sc=##class(SYS.Database).CreateDatabase(dir)',
        "if sc set p(""Directory"")=dir set sc=##class(Config.Databases).Create(""$namespace"",.p)",
        "if sc set n(""Globals"")=""$namespace"",n(""Routines"")=""$namespace"" set sc=##class(Config.Namespaces).Create(""$namespace"",.n)",
        "if sc set sc=##class(%EnsembleMgr).EnableNamespace(""$namespace"",1)") | Out-Null

    Write-Step 'load only the adapter package and the sample, and compile'
    Invoke-IrisStep 'Load the classes' -Namespace $namespace -Commands @(
        'set sc=$system.OBJ.LoadDir("/tmp/whatsapp-sample","ck",.errors,1)') | Out-Null
    $counts = Invoke-Iris -Namespace $namespace -Lines @(
        'set a=0,b=0,c="" for  set c=$order(^oddDEF(c)) quit:c=""  do:$extract(c,1,20)="MondayRush.WhatsApp." $increment(a) do:$extract(c,1,16)="Sample.WhatsApp." $increment(b)',
        'write !,"MR-CLASSES ",a," and ",b,!')
    $other = Invoke-Iris -Namespace $namespace -Lines @(
        'write !,"MR-OTHER ",##class(%Dictionary.CompiledClass).%ExistsId("MondayRush.Api"),##class(%Dictionary.CompiledClass).%ExistsId("MondayRush.Setup"),##class(%Dictionary.CompiledClass).%ExistsId("MondayRush.Actions"),##class(%Dictionary.CompiledClass).%ExistsId("SC.Core.BP.SCDefaultProduction"),!')
    if ($other -notmatch '(?m)^MR-OTHER 0000') { throw 'classes of Monday Rush or SCO are in the new namespace' }
    $classes = ([regex]::Match($counts, '(?m)^MR-CLASSES (.+)$')).Groups[1].Value.Trim()
    Write-Step "classes in the namespace: $classes (adapter and sample), none of Monday Rush or SCO"

    Write-Step 'create the credentials, the web application and start the production'
    Invoke-IrisStep 'Set up the sample' -Namespace $namespace -Commands @('set sc=##class(Sample.WhatsApp.Setup).Run()') | Out-Null

    # the stand-in has no other messages in this check
    Clear-Stand-In

    Write-Step 'send one text through the operation to the stand-in'
    Invoke-IrisStep 'Send a text' -Namespace $namespace -Commands @("set sc=##class(Sample.WhatsApp.Setup).Send(""$number"",""Sample hello"",.id)") | Out-Null

    Write-Step 'send one inbound message from the stand-in to the sample webhook'
    & $python -I "$PSScriptRoot\adapter-sample-check.py" $MockUrl $BaseUrl $number
    if ($LASTEXITCODE -ne 0) { throw 'the HTTP part failed' }

    Write-Step 'run the snippets of docs/WHATSAPP_ADAPTER.md as they are written'
    $classFile = Join-Path $stage 'Snippets.cls'
    & $python -I "$PSScriptRoot\adapter-snippets.py" make "$Root\docs\WHATSAPP_ADAPTER.md" $classFile
    if ($LASTEXITCODE -ne 0) { throw 'the snippets could not be read from the guide' }
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'mkdir', '-p', '/tmp/whatsapp-snippets') | Out-Null
    Invoke-Compose @('cp', $classFile, 'sco:/tmp/whatsapp-snippets/Snippets.cls') | Out-Null
    Invoke-Compose @('exec', '-T', '-u', 'root', 'sco', 'chmod', '-R', 'a+rX', '/tmp/whatsapp-snippets') | Out-Null
    Clear-Stand-In
    Invoke-IrisStep 'Load the snippets' -Namespace $namespace -Commands @(
        'set sc=$system.OBJ.LoadDir("/tmp/whatsapp-snippets","ck",.errors,1)') | Out-Null
    Invoke-IrisStep 'Run the snippets' -Namespace $namespace -Commands @('set sc=##class(Sample.WhatsApp.Snippets).Run()') | Out-Null
    Start-Sleep -Seconds 3
    & $python -I "$PSScriptRoot\adapter-snippets.py" check $MockUrl
    if ($LASTEXITCODE -ne 0) { throw 'the snippets did not give the expected messages' }
    Write-Host 'ADAPTER SAMPLE OK'
} catch {
    Write-Host $_.Exception.Message
    Write-Host 'ADAPTER SAMPLE FAILED'
    $code = 1
} finally {
    Remove-Item $stage -Recurse -Force -ErrorAction SilentlyContinue
    try { Invoke-Iris -Namespace $namespace -Lines @('do ##class(Sample.WhatsApp.Setup).Remove()') | Out-Null } catch { }
    Remove-SampleNamespace
    Clear-Stand-In
    Resume-SyncTask
}
exit $code
