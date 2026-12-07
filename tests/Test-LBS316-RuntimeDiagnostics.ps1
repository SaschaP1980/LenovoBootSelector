#requires -version 5.1
param([switch]$Worker,[string]$FixtureRoot,[string]$SessionId,[int]$WorkerNumber)
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach($p in @('src\Core\PortablePreferences.ps1','src\Core\SceneExecution.ps1','src\Infrastructure\PreferencesFileRepository.ps1','src\Infrastructure\SceneExecutionJournal.ps1','src\Infrastructure\RuntimeDiagnostics.ps1')){
    . (Join-Path $root $p)
}
$script:AppVersion='2.0.0.13'
$script:RuntimeDiagnosticsErrorCount=0
$script:SupportedTaskBrokerVersions=@('0.2.16')
function Test-TaskBrokerInstallationPresent {return $false}
if($Worker){
    $script:RuntimeDiagnosticsRoot=Join-Path $FixtureRoot 'Runtime'
    $script:InheritedRuntimeSessionId=$SessionId
    $BackgroundRefresh=$true
    Initialize-RuntimeDiagnostics
    [IO.File]::WriteAllText((Join-Path $FixtureRoot ('worker-'+$WorkerNumber+'.txt')),$script:RuntimeEventsPath)
    for($i=0;$i -lt 40;$i++){
        Write-RuntimeDiagnosticEvent -Event 'LBS316_FIXTURE_WORKER' -Stage 'test' -Success $true -Data @{worker=$WorkerNumber;index=$i;payload=('x'*2048)}
    }
    exit 0
}
$script:checks=0;$script:passed=0
function Assert-Diagnostic([bool]$Value,[string]$Name){
    $script:checks++
    if($Value){$script:passed++;Write-Host "PASS LBS316 $Name"}else{Write-Host "FAIL LBS316 $Name"}
}
$utf8=[Text.UTF8Encoding]::new($false)
$dir=Join-Path ([IO.Path]::GetTempPath()) ('lbs316-'+[guid]::NewGuid().ToString('N'))
$originalLocal=$env:LOCALAPPDATA
function New-FixtureLine($Session,$Event,$Stage,$Utc,$Data=@{}){
    return ([ordered]@{utc=$Utc.ToString('o');sessionId=$Session;appVersion='2.0.0.12';processId=42;role='tray';event=$Event;stage=$Stage;level='info';success=$true;data=$Data}|ConvertTo-Json -Compress -Depth 10)
}
function New-FixtureSession($Id,$Lines){
    $path=Join-Path $script:RuntimeDiagnosticsRoot $Id
    [void][IO.Directory]::CreateDirectory($path)
    [IO.File]::WriteAllLines((Join-Path $path 'runtime.jsonl'),[string[]]$Lines,$utf8)
    return $path
}
function Read-FixtureZip($Path){
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z=[IO.Compression.ZipFile]::OpenRead($Path)
    try{
        $data=@{}
        foreach($entry in $z.Entries){
            $reader=[IO.StreamReader]::new($entry.Open(),$utf8)
            try{$data[$entry.FullName]=$reader.ReadToEnd()}finally{$reader.Dispose()}
        }
        return $data
    }finally{$z.Dispose()}
}
function Convert-FixtureEvents($Text){
    $valid=@();$invalid=0
    foreach($line in ($Text -split '\r?\n')){
        if(-not $line){continue}
        try{$valid+=($line|ConvertFrom-Json -ErrorAction Stop)}catch{$invalid++}
    }
    return [pscustomobject]@{Events=$valid;Invalid=$invalid}
}
try{
    $env:LOCALAPPDATA=$dir
    $script:SettingsDir=Join-Path $dir 'Lenovo Boot Menu Tray'
    $script:RuntimeDiagnosticsRoot=Join-Path $dir 'Runtime'
    [void][IO.Directory]::CreateDirectory($script:SettingsDir)
    [void][IO.Directory]::CreateDirectory($script:RuntimeDiagnosticsRoot)
    $now=[datetime]::UtcNow
    $older=[guid]::NewGuid().ToString('D');$prior=[guid]::NewGuid().ToString('D');$unrelated=[guid]::NewGuid().ToString('D')
    $attempt=[guid]::NewGuid().ToString('N')
    [void](New-FixtureSession $older @((New-FixtureLine $older 'SCENE_EXECUTION' 'Terminal' ($now.AddMinutes(-60)) @{requestId=([guid]::NewGuid().ToString('N'))})))
    $legacy=New-FixtureSession $prior @(
        (New-FixtureLine $prior 'SCENE_EXECUTION' 'Revalidate' ($now.AddMinutes(-30)) @{requestId=$attempt}),
        'resh"}}',
        (New-FixtureLine $prior 'BOOTNEXT_SET' 'bootnext' ($now.AddMinutes(-29)) @{guid='{aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa}'}),
        (New-FixtureLine $prior 'SCENE_EXECUTION' 'Terminal' ($now.AddMinutes(-28)) @{requestId=$attempt;outcome='PowerRequested'})
    )
    [void](New-FixtureSession $unrelated @((New-FixtureLine $unrelated 'SESSION_STARTED' 'startup' ($now.AddMinutes(-5)))))
    $oldText=[IO.File]::ReadAllText((Join-Path $legacy 'runtime.jsonl'))
    $journal=Join-Path $script:SettingsDir 'scene-execution.json'
    $state=[pscustomobject]@{Id=$attempt;Stage='Terminal';Outcome='PowerRequested';DefaultEffect='Unchanged';NextEffect='Verified';PowerEffect='Requested'}
    [IO.File]::WriteAllText($journal,(New-SceneExecutionJournalCore $state Restart ($now.AddMinutes(-28))),$utf8)
    Initialize-RuntimeDiagnostics
    $current=$script:RuntimeSessionId
    $parentPath=$script:RuntimeEventsPath
    Write-RuntimeDiagnosticEvent -Event 'LBS316_PARENT' -Stage 'test' -Success $true
    $children=@()
    try{
        foreach($n in 1,2){
            $args='-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "'+$PSCommandPath+'" -Worker -FixtureRoot "'+$dir+'" -SessionId '+$current+' -WorkerNumber '+$n
            $children+=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $args -WindowStyle Hidden -PassThru
        }
        foreach($child in $children){
            if(-not $child.WaitForExit(30000)){throw 'Child log fixture timeout'}
            if($child.ExitCode -ne 0){throw 'Child log fixture failed'}
        }
    }finally{
        foreach($child in $children){if(-not $child.HasExited){$child.Kill()};$child.Dispose()}
    }
    $p1=[IO.File]::ReadAllText((Join-Path $dir 'worker-1.txt'))
    $p2=[IO.File]::ReadAllText((Join-Path $dir 'worker-2.txt'))
    Assert-Diagnostic ($p1 -cne $p2 -and $p1 -cne $parentPath -and $p2 -cne $parentPath) 'Every inherited process owns an independent append path'
    Assert-Diagnostic ([IO.Path]::GetDirectoryName($p1) -ceq [IO.Path]::GetDirectoryName($parentPath)) 'Child retains parent session directory'
    $archive=Read-FixtureZip (Export-RuntimeDiagnosticPackage)
    $records=Convert-FixtureEvents $archive['runtime.jsonl']
    $meta=$archive['environment.json']|ConvertFrom-Json
    $events=@($records.Events)
    $workerEvents=@($events|Where-Object {$_.event -ceq 'LBS316_FIXTURE_WORKER'})
    Assert-Diagnostic ($archive.Count -eq 4 -and (@($archive.Keys|Sort-Object)-join '|') -ceq 'environment.json|runtime.jsonl|summary.txt|task-broker-summary.json') 'Four canonical entries preserved'
    Assert-Diagnostic ($records.Invalid -eq 0) 'Export contains only valid complete JSONL records'
    Assert-Diagnostic ($workerEvents.Count -eq 80 -and @($workerEvents|ForEach-Object {"$($_.data.worker):$($_.data.index)"}|Sort-Object -Unique).Count -eq 80) 'Concurrent real child records retained exactly once'
    Assert-Diagnostic (@($events|Where-Object {$_.sessionId -ceq $current -and $_.event -ceq 'LBS316_PARENT'}).Count -eq 1) 'Current session retained'
    Assert-Diagnostic (@($events|Where-Object {$_.sessionId -ceq $prior -and $_.event -ceq 'SCENE_EXECUTION'}).Count -eq 2 -and @($events|Where-Object {$_.sessionId -ceq $prior -and $_.event -ceq 'BOOTNEXT_SET'}).Count -eq 1) 'Previous scene session and writer context included'
    Assert-Diagnostic (@($events|Where-Object {$_.sessionId -cin @($older,$unrelated)}).Count -eq 0) 'Older scene and unrelated history excluded'
    Assert-Diagnostic ($meta.sceneDiagnostics.priorSessionId -ceq $prior -and $meta.sceneDiagnostics.priorAttemptId -ceq $attempt) 'Historical session and attempt explicitly identified'
    Assert-Diagnostic ($meta.sceneDiagnostics.journal.status -ceq 'Loaded' -and $meta.sceneDiagnostics.journal.record.attemptId -ceq $attempt -and $meta.sceneDiagnostics.journal.record.powerEffect -ceq 'Requested' -and $meta.sceneDiagnostics.journal.recoveryRequired -eq $false) 'Validated persistent journal exported without executable plan'
    Assert-Diagnostic ($meta.sceneDiagnostics.malformedRecords -eq 1 -and $meta.sceneDiagnostics.exportedRecords -eq $events.Count) 'Malformed and exported counts match snapshot'
    Assert-Diagnostic ([IO.File]::ReadAllText((Join-Path $legacy 'runtime.jsonl')) -ceq $oldText) 'Legacy evidence never modified'
    Assert-Diagnostic (($events|ForEach-Object {$_.utc}) -join '|' -ceq (($events|ForEach-Object {$_.utc}|Sort-Object) -join '|')) 'Merged output is chronological'
    [IO.File]::WriteAllText($journal,'{"arbitrary":"DO_NOT_EXPORT_FIXTURE"}',$utf8)
    $bad=Read-FixtureZip (Export-RuntimeDiagnosticPackage)
    $badMeta=$bad['environment.json']|ConvertFrom-Json
    Assert-Diagnostic ($badMeta.sceneDiagnostics.journal.status -ceq 'Invalid' -and -not $badMeta.sceneDiagnostics.journal.record -and $bad['environment.json'] -cnotmatch 'DO_NOT_EXPORT_FIXTURE') 'Invalid journal status exported without raw content'
    # Make the current log exceed the export budget using legitimate diagnostic events.
    for($i=0;$i -lt 25;$i++){
        Write-RuntimeDiagnosticEvent -Event 'LBS316_LARGE' -Stage 'test' -Success $true -Data @{payload=('z'*90000);index=$i}
    }
    $bounded=Read-FixtureZip (Export-RuntimeDiagnosticPackage)
    $boundedMeta=$bounded['environment.json']|ConvertFrom-Json
    $boundedEvents=Convert-FixtureEvents $bounded['runtime.jsonl']
    Assert-Diagnostic ($utf8.GetByteCount($bounded['runtime.jsonl']) -le 1572864 -and $boundedEvents.Invalid -eq 0 -and $boundedMeta.sceneDiagnostics.truncated -eq $true) 'Bounded snapshot is valid and reports truncation'
    Assert-Diagnostic (@($boundedEvents.Events|Where-Object {$_.sessionId -ceq $prior -and $_.event -ceq 'SCENE_EXECUTION'}).Count -eq 2) 'Scene evidence prioritized under export budget'
    Write-Host "LBS316 RUNTIME DIAGNOSTICS TOTAL $script:passed/16"
    if($script:checks -ne 16 -or $script:passed -ne $script:checks){throw 'LBS316 diagnostics regression failed'}
}finally{
    $env:LOCALAPPDATA=$originalLocal
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
