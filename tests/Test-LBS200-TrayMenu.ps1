#requires -version 5.1
# LBS-200: isolate actual native tray-menu foreground and external-process dismissal.
# Mock menu items only; no NotifyIcon, firmware, updater or task handler is invoked.
param([switch]$Lbs322ProtocolOnly)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$template = [IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix = 'Add-Type -TypeDefinition @"'
$start = $template.IndexOf($prefix,[StringComparison]::Ordinal)
if ($start -lt 0) { throw 'Canonical menu C# source missing' }
$start += $prefix.Length
$tail = '"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing'
$end = $template.IndexOf($tail,$start,[StringComparison]::Ordinal)
if ($end -le $start) { throw 'Canonical menu C# boundary missing' }
$cs = $template.Substring($start,$end-$start)
$native = @'
public static class Lbs200Win32 {
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern System.IntPtr GetForegroundWindow();
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool PostMessage(System.IntPtr h, int msg, System.IntPtr wp, System.IntPtr lp);
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool AllowSetForegroundWindow(int pid);
}
'@
Add-Type -TypeDefinition ($cs + [Environment]::NewLine + $native) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility -ErrorAction Stop

$script:checks = 0
$script:failures = New-Object System.Collections.Generic.List[string]
$script:activated = 0
function Assert-Lbs200([string]$Name,[bool]$Result) {
    $script:checks++
    if ($Result) { Write-Host "PASS LBS200 $Name" }
    else { $script:failures.Add($Name); Write-Host "FAIL LBS200 $Name" }
}
function Write-Lbs200Atomic([string]$Path,[string]$Value) {
    $temporary = $Path + '.tmp'
    [IO.File]::WriteAllText($temporary,$Value)
    [IO.File]::Move($temporary,$Path)
}
function Write-Lbs200ChildDiagnostic([string]$Phase) {
    Write-Host "LBS200_ACK_TIMEOUT phase=$Phase"
    if ($child -and $child.HasExited) { Write-Host "LBS200_CHILD_EXIT=$($child.ExitCode)" }
    elseif ($child) { Write-Host "LBS200_CHILD_ALIVE pid=$($child.Id)" }
    foreach ($name in @('child-trace','child-stdout','child-stderr')) {
        $path = Join-Path $dir $name
        if ([IO.File]::Exists($path)) {
            Write-Host "LBS200_CHILD_TRACE $name"
            Get-Content -LiteralPath $path -Tail 30 -ErrorAction Continue | ForEach-Object { Write-Host $_ }
        }
    }
}
function Read-Lbs200Message([string]$Path,[string]$Phase,[Diagnostics.Process]$Peer=$null,[int]$TimeoutMilliseconds=5000) {
    $clock = [Diagnostics.Stopwatch]::StartNew()
    $conflicts = 0
    $lastHResult = 0
    $name = [IO.Path]::GetFileName($Path)
    while ($clock.ElapsedMilliseconds -lt $TimeoutMilliseconds) {
        if ($Peer -and $Peer.HasExited) {
            throw "External WinForms test process exited before acknowledgement: $Phase (file=$name, exit=$($Peer.ExitCode))"
        }
        try {
            # Published messages are immutable. Permit other read/write/delete-sharing handles.
            $stream = [IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                $reader = New-Object IO.StreamReader($stream)
                try { $value = $reader.ReadToEnd() }
                finally { $reader.Dispose() }
            }
            finally { $stream.Dispose() }
            if ($clock.ElapsedMilliseconds -ge $TimeoutMilliseconds) {
                throw "IPC read completed after deadline: $Phase (file=$name)"
            }
            if ($conflicts -gt 0) {
                Write-Host "LBS200_IPC_READ_RECONCILED phase=$Phase file=$name conflicts=$conflicts elapsedMs=$($clock.ElapsedMilliseconds)"
            }
            return $value
        }
        catch {
            $cause = $_.Exception
            while ($cause.InnerException) { $cause = $cause.InnerException }
            $lastHResult = $cause.HResult
            $code = $lastHResult -band 65535
            if ($cause -is [IO.FileNotFoundException] -and $code -eq 2) {
                # Publication not yet visible.
            }
            elseif ($cause -is [IO.IOException] -and $code -in @(32,33)) {
                # Only a transient sharing/lock violation is eligible for readback retry.
                $conflicts++
            }
            else {
                throw "IPC read failed: $Phase (file=$name, hresult=$lastHResult): $($cause.Message)"
            }
        }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 20
    }
    throw "External WinForms test process did not acknowledge: $Phase (file=$name, conflicts=$conflicts, lastHResult=$lastHResult, elapsedMs=$($clock.ElapsedMilliseconds))"
}
function Wait-Lbs200([string]$Path,[string]$Phase) {
    try { return (Read-Lbs200Message $Path $Phase $child) }
    catch {
        Write-Lbs200ChildDiagnostic $Phase
        throw
    }
}
$script:requestSeq = 0
function Request-Lbs200([string]$Command,[string]$Phase) {
    $script:requestSeq++
    $sequence = [string]$script:requestSeq
    $request = Join-Path $dir ($Command + '-' + $sequence)
    $response = Join-Path $dir ('ack-' + $sequence)
    Write-Lbs200Atomic $request $sequence
    $ack = Wait-Lbs200 $response $Phase
    if ($ack -notmatch ('^' + [regex]::Escape($sequence) + '\|(True|False)$')) {
        Write-Lbs200ChildDiagnostic $Phase
        throw "External WinForms test process returned invalid acknowledgement: $Phase"
    }
    if ($Matches[1] -ne 'True') {
        Write-Lbs200ChildDiagnostic $Phase
        throw "External WinForms test process refused request: $Phase"
    }
}
function Test-Lbs200SharingRegression([string]$dir) {
    $locked=Join-Path $dir 'sharing-probe'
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
        # A permanently locked read must fail within its independent short deadline.
        $deadline = [Diagnostics.Stopwatch]::StartNew()
        try {
            $null = Read-Lbs200Message $locked 'persistent sharing fixture' $null 250
            throw 'Locked message was accepted before release'
        }
        catch {
            if ($_.Exception.Message -notlike '*did not acknowledge: persistent sharing fixture*conflicts=*lastHResult=-2147024864*') { throw }
            if ($deadline.ElapsedMilliseconds -gt 5000) { throw 'Bounded IPC read deadline exceeded' }
            Write-Host 'PASS LBS322 persistent sharing conflict fails closed'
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
            Write-Host 'PASS LBS322 transient sharing conflict reconciled'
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
    }
    
}
# Isolated negative protocol checks: no menu action or product writer is involved.
if ($Lbs322ProtocolOnly) {
    $dir = Join-Path ([IO.Path]::GetTempPath()) ('lbs200-protocol-' + [guid]::NewGuid().ToString('N'))
    [IO.Directory]::CreateDirectory($dir) | Out-Null
    $child = $null
    try {
        $probe = Join-Path $dir 'probe'
        Write-Lbs200Atomic $probe 'complete'
        if ((Wait-Lbs200 $probe 'atomic fixture') -ne 'complete' -or [IO.File]::Exists($probe+'.tmp')) {
            throw 'Atomic acknowledgement fixture failed'
        }
        Write-Host 'PASS LBS322 atomic acknowledgement'
        Write-Lbs200Atomic (Join-Path $dir 'ack-1') '99|True'
        try {
            Request-Lbs200 'grant' 'stale fixture'
            throw 'Stale acknowledgement accepted'
        }
        catch {
            if ($_.Exception.Message -notlike '*invalid acknowledgement: stale fixture*') { throw }
        }
        Write-Host 'PASS LBS322 stale acknowledgement rejected'
        Write-Lbs200Atomic (Join-Path $dir 'ack-2') '2|False'
        try {
            Request-Lbs200 'grant' 'refused fixture'
            throw 'Refused acknowledgement accepted'
        }
        catch {
            if ($_.Exception.Message -notlike '*refused request: refused fixture*') { throw }
        }
        Write-Host 'PASS LBS322 refused acknowledgement rejected'
        Test-Lbs200SharingRegression $dir
        $child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList '-NoProfile -NonInteractive -Command "exit 7"' -PassThru -WindowStyle Hidden
        if (-not $child.WaitForExit(5000)) { throw 'Protocol child fixture did not exit' }
        try {
            $null = Wait-Lbs200 (Join-Path $dir 'absent') 'exited fixture'
            throw 'Exited child accepted'
        }
        catch {
            if ($_.Exception.Message -notlike '*exited before acknowledgement: exited fixture*') { throw }
        }
        Write-Host 'PASS LBS322 early child exit rejected'
        Write-Host 'LBS322 NATIVE PROTOCOL TOTAL 6/6'
    }
    finally {
        if ($child) {
            if (-not $child.HasExited) { $child.Kill(); $child.WaitForExit(3000) | Out-Null }
            $child.Dispose()
        }
        [IO.Directory]::Delete($dir,$true)
    }
    exit 0
}
function Send-Lbs200Key($Menu,[System.Windows.Forms.Keys]$Key) {
    if (-not $Menu -or -not $Menu.IsHandleCreated) { throw 'Native keyboard HWND missing' }
    $code = [IntPtr]::new([int]$Key)
    if (-not [Lbs200Win32]::PostMessage($Menu.Handle,0x0100,$code,[IntPtr]::Zero)) {
        throw 'Native WM_KEYDOWN post failed'
    }
    if (-not [Lbs200Win32]::PostMessage($Menu.Handle,0x0101,$code,[IntPtr]::Zero)) {
        throw 'Native WM_KEYUP post failed'
    }
    [System.Windows.Forms.Application]::DoEvents()
}
function New-Lbs200Menu([int]$Width) {
    $menu = New-Object LenovoContextMenuStrip
    $menu.TargetWidth = $Width
    $menu.AutoClose = $true
    $first = New-Object System.Windows.Forms.ToolStripMenuItem('Open')
    $disabled = New-Object System.Windows.Forms.ToolStripMenuItem('Disabled')
    $disabled.Enabled = $false
    $branch = New-Object System.Windows.Forms.ToolStripMenuItem('Language')
    $branch.DropDown = New-Object LenovoDropDownMenu
    [void]$branch.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripMenuItem('English')))
    [void]$branch.DropDownItems.Add((New-Object System.Windows.Forms.ToolStripMenuItem('German')))
    [void]$menu.Items.Add($first)
    [void]$menu.Items.Add($disabled)
    [void]$menu.Items.Add($branch)
    $first.Add_Click({ $script:activated++ })
    return $menu
}

# An independent WinForms process simulates Explorer (initial foreground)
# and another application (outside activation). It grants foreground rights
# just as a user-initiated tray click does; no global mouse injection.
$dir = Join-Path ([IO.Path]::GetTempPath()) ('lbs200-' + [guid]::NewGuid().ToString('N'))
[IO.Directory]::CreateDirectory($dir) | Out-Null
$childFile = Join-Path $dir 'external.ps1'
$childSource = @'
param([string]$Dir,[int]$CallerPid)
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class Lbs200External {
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int pid);
}
"@
function Write-Lbs200Atomic([string]$Path,[string]$Value) {
    $temporary = $Path + '.tmp'
    [IO.File]::WriteAllText($temporary,$Value)
    [IO.File]::Move($temporary,$Path)
}
# LBS200_SHARED_READ_HELPER
function Trace-Lbs200Child([string]$Message) {
    [IO.File]::AppendAllText((Join-Path $Dir 'child-trace'),([datetime]::UtcNow.ToString('o')+' '+$Message+[Environment]::NewLine))
}
$caller = [Diagnostics.Process]::GetProcessById($CallerPid)
$a = New-Object System.Windows.Forms.Form
$b = New-Object System.Windows.Forms.Form
try {
    $a.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $b.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $a.Location = [Drawing.Point]::new(350,50)
    $b.Location = [Drawing.Point]::new(580,60)
    $a.ClientSize = [Drawing.Size]::new(170,110)
    $b.ClientSize = [Drawing.Size]::new(170,110)
    $a.Show()
    $b.Show()
    [System.Windows.Forms.Application]::DoEvents()
    Trace-Lbs200Child 'ready'
    Write-Lbs200Atomic (Join-Path $Dir 'ready') ("$($a.Handle.ToInt64()),$($b.Handle.ToInt64())")
    # Lifetime is a cleanup ceiling, not an acknowledgement timeout.
    $lifetime = [Diagnostics.Stopwatch]::StartNew()
    $sequence = 1
    while ($lifetime.ElapsedMilliseconds -lt 120000 -and -not $caller.HasExited) {
        if ([IO.File]::Exists((Join-Path $Dir 'stop'))) { break }
        $grant = Join-Path $Dir ('grant-' + $sequence)
        $switch = Join-Path $Dir ('switch-' + $sequence)
        if ([IO.File]::Exists($grant) -or [IO.File]::Exists($switch)) {
            $command = if ([IO.File]::Exists($grant)) { 'grant' } else { 'switch' }
            $request = Join-Path $Dir ($command + '-' + $sequence)
            if ((Read-Lbs200Message $request "$sequence $command request" $caller) -ne [string]$sequence) { throw 'Invalid request identity' }
            Trace-Lbs200Child "$sequence $command before foreground"
            if ($command -eq 'grant') {
                $foreground = [Lbs200External]::SetForegroundWindow($a.Handle)
                Trace-Lbs200Child "$sequence grant foreground=$foreground"
                $allowed = [Lbs200External]::AllowSetForegroundWindow($CallerPid)
            }
            else {
                $foreground = [Lbs200External]::SetForegroundWindow($b.Handle)
                Trace-Lbs200Child "$sequence switch foreground=$foreground"
                # Acknowledge completed request; the parent independently verifies actual foreground.
                $allowed = $true
            }
            Trace-Lbs200Child "$sequence $command result=$allowed"
            Write-Lbs200Atomic (Join-Path $Dir ('ack-' + $sequence)) ("$sequence|$allowed")
            $sequence++
        }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 20
    }
    Trace-Lbs200Child "exit elapsed=$($lifetime.ElapsedMilliseconds) callerExited=$($caller.HasExited)"
}
catch { Trace-Lbs200Child ("exception: " + $_.Exception.Message); throw }
finally { $b.Dispose(); $a.Dispose(); $caller.Dispose() }
'@
# Embed the same implementation in the independently executed WinForms process.
$sharedRead = 'function Read-Lbs200Message {' + [Environment]::NewLine + (Get-Command Read-Lbs200Message -CommandType Function).Definition + [Environment]::NewLine + '}'
$childSource = $childSource.Replace('# LBS200_SHARED_READ_HELPER',$sharedRead)
[IO.File]::WriteAllText($childFile,$childSource,(New-Object System.Text.UTF8Encoding($false)))
$argsText = ('-NoProfile -NonInteractive -STA -ExecutionPolicy Bypass -File "{0}" "{1}" {2}' -f $childFile,$dir,$PID)
$child = $null
$hostForm = New-Object System.Windows.Forms.Form
try {
    $hostForm.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
    $hostForm.Location = [Drawing.Point]::new(20,35)
    $hostForm.ClientSize = [Drawing.Size]::new(220,130)
    $hostForm.Show()
    $child = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $argsText -PassThru -RedirectStandardOutput (Join-Path $dir 'child-stdout') -RedirectStandardError (Join-Path $dir 'child-stderr')
    $parts = (Wait-Lbs200 (Join-Path $dir 'ready') 'startup').Split(',')
    $handleA = [IntPtr]::new([long]$parts[0])
    $handleB = [IntPtr]::new([long]$parts[1])
    $screen = [System.Windows.Forms.Screen]::FromControl($hostForm)
    $point = [Drawing.Point]::new($screen.WorkingArea.Left+20,$screen.WorkingArea.Top+20)
    foreach ($scale in @(1.0,2.5)) {
        $script:activated = 0
        $width = [int](260*$scale)
        $menu = New-Lbs200Menu -Width $width
        try {
            Assert-Lbs200 "$scale native root and child menus preserve AutoClose" (
                $menu.AutoClose -and ($menu.Items[2]).HasDropDownItems)
            # Request foreground ownership to be transferable to the test
            # process, modelling a genuine right-click activation grant.
            Request-Lbs200 'grant' "$scale initial grant"
            if ([Lbs200Win32]::GetForegroundWindow() -ne $handleA) {
                throw 'Test harness did not establish external initial foreground.'
            }
            $menu.Show($point)
            [System.Windows.Forms.Application]::DoEvents()
            $owned = ($menu.Visible -and $menu.IsHandleCreated -and
                [Lbs200Win32]::GetForegroundWindow() -eq $menu.Handle)
            Assert-Lbs200 "$scale V9 root menu acquires native keyboard foreground" $owned
            Assert-Lbs200 "$scale opening menu never invokes an action" ($script:activated -eq 0)
            if ($owned) {
                Send-Lbs200Key $menu ([System.Windows.Forms.Keys]::Down)
                $nativeSelected = @($menu.Items | Where-Object { $_.Selected -and $_.Enabled })
                Assert-Lbs200 "$scale V9 Down reaches an enabled menu item" ($nativeSelected.Count -eq 1)
                Send-Lbs200Key $menu ([System.Windows.Forms.Keys]::Down)
                Assert-Lbs200 "$scale V9 arrows skip a disabled item" (-not ($menu.Items[1]).Selected)
                $branch = [System.Windows.Forms.ToolStripMenuItem]$menu.Items[2]
                $branch.Select()
                Assert-Lbs200 "$scale V9 focused submenu row has visual hot state" (
                    [object]::ReferenceEquals([LenovoMenuLayout]::GetVisualHotItem($menu),$branch))
                Send-Lbs200Key $menu ([System.Windows.Forms.Keys]::Right)
                Assert-Lbs200 "$scale V9 Right opens Language submenu" ($branch.DropDown.Visible -and $menu.Visible)
                if ($branch.DropDown.Visible) {
                    Send-Lbs200Key $branch.DropDown ([System.Windows.Forms.Keys]::Left)
                }
                Assert-Lbs200 "$scale V9 Left closes submenu but keeps root" (
                    -not $branch.DropDown.Visible -and $menu.Visible)
            }
            else {
                foreach ($label in @('Down reaches an enabled menu item','arrows skip a disabled item',
                    'focused submenu row has visual hot state','Right opens Language submenu','Left closes submenu but keeps root')) {
                    Assert-Lbs200 "$scale V9 $label" $false
                }
            }
            Assert-Lbs200 "$scale V9 focus navigation never invokes an action" ($script:activated -eq 0)
            # A foreground switch to a different process's other form is an
            # isolated native analogue of a click in another application.
            # The menu process currently owns foreground; allow the independent
            # helper process to take focus, as an actual outside user click does.
            if (-not [Lbs200Win32]::AllowSetForegroundWindow([int]$child.Id)) {
                throw 'Test harness could not grant external application foreground.'
            }
            Request-Lbs200 'switch' "$scale outside foreground"
            [System.Windows.Forms.Application]::DoEvents()
            if ([Lbs200Win32]::GetForegroundWindow() -ne $handleB) {
                throw 'Test harness did not establish outside-process foreground.'
            }
            Assert-Lbs200 "$scale V10 external application activation closes root" (-not $menu.Visible)
            Assert-Lbs200 "$scale V10 dismissal never invokes an action" ($script:activated -eq 0)
            # Deliberate Enter is a separate, explicitly selected menu action.
            Request-Lbs200 'grant' "$scale Enter grant"
            $menu.Show($point)
            [System.Windows.Forms.Application]::DoEvents()
            $menu.Items[0].Select()
            Send-Lbs200Key $menu ([System.Windows.Forms.Keys]::Return)
            Assert-Lbs200 "$scale V9 Enter runs explicit selected item exactly once" ($script:activated -eq 1)
            # Escape must dismiss without invoking the item a second time.
            Request-Lbs200 'grant' "$scale Escape grant"
            $menu.Show($point)
            [System.Windows.Forms.Application]::DoEvents()
            Send-Lbs200Key $menu ([System.Windows.Forms.Keys]::Escape)
            Assert-Lbs200 "$scale V9 Escape dismisses without action" (
                -not $menu.Visible -and $script:activated -eq 1)
        }
        finally { $menu.Close(); $menu.Dispose() }
    }
}
finally {
    [IO.File]::WriteAllText((Join-Path $dir 'stop'),'1')
    if ($child) {
        try { if (-not $child.WaitForExit(3000)) { $child.Kill() } } catch { }
        $child.Dispose()
    }
    $hostForm.Dispose()
    try { [IO.Directory]::Delete($dir,$true) } catch { }
}
Write-Host "LBS200 TRAY MENU TOTAL $($script:checks)/26"
Write-Host "LBS200 TRAY MENU RESULT=$($(if ($script:failures.Count -eq 0) { 'PASS' } else { 'RED' }))"
if ($script:checks -ne 26 -or $script:failures.Count -gt 0) {
    throw ('LBS200 TRAY MENU RED: ' + ($script:failures -join '; '))
}
