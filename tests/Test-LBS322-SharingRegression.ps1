#requires -version 5.1
param([string]$Root=(Get-Location).Path)
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
$source=[IO.File]::ReadAllText((Join-Path $Root 'tests\Test-LBS200-TrayMenu.ps1'))
# Load actual parent wait and diagnostics, without invoking menu or firmware.
$start=$source.IndexOf('function Write-Lbs200Atomic(')
$end=$source.IndexOf('$script:requestSeq = 0',$start)
if ($start -lt 0 -or $end -le $start) { throw 'Fixture function boundaries missing' }
. ([scriptblock]::Create($source.Substring($start,$end-$start)))
$dir=Join-Path ([IO.Path]::GetTempPath()) ('lbs322-sharing-'+[guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($dir) | Out-Null
$child=$null
$locked=Join-Path $dir 'ack-1'
Write-Lbs200Atomic $locked '1|True'
$locker=Join-Path $dir 'lock.ps1'
@'
param([string]$Path,[string]$Ready,[string]$Release)
$ErrorActionPreference='Stop'
$handle=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
try {
    [IO.File]::WriteAllText($Ready,'locked')
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while (-not [IO.File]::Exists($Release) -and $clock.ElapsedMilliseconds -lt 12000) {
        Start-Sleep -Milliseconds 10
    }
}
finally { $handle.Dispose() }
'@ | Set-Content -LiteralPath $locker -Encoding UTF8
$ready=Join-Path $dir 'locked'
$release=Join-Path $dir 'release'
$lockProcess=Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList ('-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "{0}" "{1}" "{2}" "{3}"' -f $locker,$locked,$ready,$release) -PassThru -WindowStyle Hidden
try {
    $clock=[Diagnostics.Stopwatch]::StartNew()
    while (-not [IO.File]::Exists($ready) -and $clock.ElapsedMilliseconds -lt 5000) { Start-Sleep -Milliseconds 10 }
    if (-not [IO.File]::Exists($ready) -or $lockProcess.HasExited) { throw 'Exclusive locker not established' }
    try {
        $null=[IO.File]::ReadAllText($locked)
        throw 'Exclusive lock fixture failed: raw read succeeded'
    }
    catch {
        $e=$_.Exception
        while ($e.InnerException) { $e=$e.InnerException }
        if ($e -isnot [IO.IOException] -or ($e.HResult -band 65535) -ne 32) { throw }
        Write-Host "LBS322_SHARING_VIOLATION_CONFIRMED hresult=$($e.HResult)"
    }
    # Timer releases the independent process only while the real wait pumps messages.
    $timer=New-Object Windows.Forms.Timer
    $timer.Interval=500
    $timer.Add_Tick({ $timer.Stop(); [IO.File]::WriteAllText($release,'release') })
    $timer.Start()
    try {
        $answer=Wait-Lbs200 $locked 'exclusive sharing fixture'
        if ($answer -ne '1|True') { throw 'Wrong acknowledgement after release' }
        Write-Host 'LBS322_LOCKED_ACK_RECOVERY=PASS'
    }
    catch {
        $e=$_.Exception
        while ($e.InnerException) { $e=$e.InnerException }
        Write-Host "LBS322_LOCKED_ACK_RECOVERY=RED type=$($e.GetType().FullName) hresult=$($e.HResult)"
        throw
    }
    finally { $timer.Stop(); $timer.Dispose() }
}
finally {
    [IO.File]::WriteAllText($release,'release')
    if (-not $lockProcess.WaitForExit(3000)) { $lockProcess.Kill(); $lockProcess.WaitForExit() }
    $lockProcess.Dispose()
    [IO.Directory]::Delete($dir,$true)
}
