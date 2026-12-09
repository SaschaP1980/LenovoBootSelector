#requires -version 5.1
# LBS-206: real isolated WinForms Layout C and firmware-readback presentation.
# The only action delegates are safe counters; no firmware, SYSTEM task or restart.
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
$src=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix='Add-Type -TypeDefinition @"'
$begin=$src.IndexOf($prefix,[StringComparison]::Ordinal)+$prefix.Length
$end=$src.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$begin,[StringComparison]::Ordinal)
Add-Type -TypeDefinition ($src.Substring($begin,$end-$begin)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility
. (Join-Path $root 'src\UI\MenuAppearance.ps1')
. (Join-Path $root 'src\Core\Localization.ps1')
. (Join-Path $root 'src\Core\BootNextOwnership.ps1')
. (Join-Path $root 'src\UI\BootEntryList.ps1')
. (Join-Path $root 'src\UI\PopupDpiLayout.ps1')
. (Join-Path $root 'src\UI\PopupComposition.ps1')
. (Join-Path $root 'src\Application\BootNextSelectionController.ps1')
$template=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$tokens=$null; $errors=$null
$ast=[Management.Automation.Language.Parser]::ParseInput($template,[ref]$tokens,[ref]$errors)
$renderer=$ast.Find({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Update-RestartTargetUi'},$true)
if (-not $renderer -or @($errors).Count -gt 0) { throw 'Canonical restart renderer unavailable' }
. ([scriptblock]::Create($renderer.Extent.Text))

$script:ColorSurface=[Drawing.Color]::FromArgb(25,25,25)
$script:ColorPrimary=[Drawing.Color]::FromArgb(235,235,235)
$script:ColorSecondary=[Drawing.Color]::FromArgb(175,175,175)
$script:ColorSelectedRow=[Drawing.Color]::FromArgb(64,31,29)
$script:ColorWarning=[Drawing.Color]::FromArgb(241,174,63)
$script:ColorAccent=[Drawing.Color]::FromArgb(225,37,27)
$script:AppVersion='1.5.10.0'
$script:BootTypeToolTip=New-Object System.Windows.Forms.ToolTip
$script:Entry1='boot-1'
$script:Entry2='boot-2'
$script:NextTitle='Windows - Gaming'
$script:DefaultTitle='Windows - Work'
$script:CanSetBootNext=$true
$script:checks=0
$script:DefaultCalls=0
$script:RestartCalls=0
$script:ShutdownCalls=0
$script:SplitChecks=0
$script:HotfixChecks=0
$script:HotfixFailures=New-Object 'System.Collections.Generic.List[string]'
Add-Type -TypeDefinition @'
public static class Lbs297Keyboard {
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    public static extern bool PostMessage(System.IntPtr h, int msg, System.IntPtr wp, System.IntPtr lp);
}
'@
function Assert-Lbs297Hotfix([string]$Name,[bool]$Condition) {
    $script:HotfixChecks++
    if ($Condition) { Write-Host "PASS LBS297 HOTFIX $Name" }
    else { $script:HotfixFailures.Add($Name); Write-Host "FAIL LBS297 HOTFIX $Name" }
}
function Send-Lbs297Key($Control,[Windows.Forms.Keys]$Key) {
    if (-not $Control.IsHandleCreated) { throw 'Native key target has no HWND' }
    $code=[IntPtr]::new([int]$Key)
    if (-not [Lbs297Keyboard]::PostMessage($Control.Handle,0x100,$code,[IntPtr]::new(1))) { throw 'WM_KEYDOWN failed' }
    if (-not [Lbs297Keyboard]::PostMessage($Control.Handle,0x101,$code,[IntPtr]::new(-1073741823))) { throw 'WM_KEYUP failed' }
    [Windows.Forms.Application]::DoEvents()
}
function Test-Lbs297Hotfix($Arrow,[string]$Tag) {
    # Verify production painting rather than merely checking a new source token.
    $bmp=[Drawing.Bitmap]::new($Arrow.Width,$Arrow.Height)
    try {
        $Arrow.DrawToBitmap($bmp,$Arrow.ClientRectangle)
        $pixels=New-Object 'System.Collections.Generic.List[Drawing.Point]'
        for ($y=[int]($Arrow.Height*0.2);$y -lt [int]($Arrow.Height*0.8);$y++) {
            for ($x=[int]($Arrow.Width*0.15);$x -lt [int]($Arrow.Width*0.85);$x++) {
                $c=$bmp.GetPixel($x,$y)
                if ($c.R -ge 180 -and $c.G -ge 180 -and $c.B -ge 180) { $pixels.Add([Drawing.Point]::new($x,$y)) }
            }
        }
        $valid=$false
        if ($pixels.Count -gt 0) {
            $xs=$pixels | ForEach-Object {$_.X} | Measure-Object -Minimum -Maximum
            $ys=$pixels | ForEach-Object {$_.Y} | Measure-Object -Minimum -Maximum
            $w=$xs.Maximum-$xs.Minimum+1;$h=$ys.Maximum-$ys.Minimum+1
            $upper=@($pixels | Where-Object {$_.Y -lt ($ys.Minimum+$h/2)}).Count
            $lower=$pixels.Count-$upper
            $valid=([Math]::Abs(($xs.Minimum+$xs.Maximum)/2-($Arrow.Width-1)/2) -le 1.5 -and
                [Math]::Abs(($ys.Minimum+$ys.Maximum)/2-($Arrow.Height-1)/2) -le 1.5 -and
                $w -ge 9*$script:Scale -and $h -ge 4*$script:Scale -and $upper -gt $lower)
        }
        Assert-Lbs297Hotfix "$Tag centered filled triangle raster without text glyph" ($Arrow.Text -eq '' -and $valid)
    } finally { $bmp.Dispose() }

    $before=$script:ShutdownCalls;$restartBefore=$script:RestartCalls
    $Arrow.FindForm().Activate();[void]$Arrow.Focus();[Windows.Forms.Application]::DoEvents()
    if (-not $Arrow.Focused) { throw "Keyboard harness failed to focus trigger: $Tag" }
    Send-Lbs297Key $Arrow Space
    $menu=$script:PowerActionMenu
    if (-not $menu -or -not $menu.Visible) { throw "Space failed to open existing menu: $Tag" }
    Assert-Lbs297Hotfix "$Tag Space opens with immediate first selection and no dispatch" ($menu.Items[0].Selected -and $script:ShutdownCalls -eq $before -and $script:RestartCalls -eq $restartBefore)
    $image=[Drawing.Bitmap]::new($menu.Width,$menu.Height)
    try {
        $image.SetResolution([single](96*$script:Scale),[single](96*$script:Scale))
        $graphics=[Drawing.Graphics]::FromImage($image)
        try {
            $args=[Windows.Forms.ToolStripRenderEventArgs]::new($graphics,$menu,$menu.ClientRectangle,$menu.BackColor)
            $menu.Renderer.DrawToolStripBackground($args)
            $edge=$image.GetPixel(0,0)
            $midX=[int]($menu.Width/2);$midY=[int]($menu.Height/2)
            $edgeWidth=[Math]::Max(1,[int][Math]::Round($script:Scale))
            $surface=$image.GetPixel($midX,$edgeWidth)
            $edges=@($edge,$image.GetPixel($menu.Width-1,$midY),$image.GetPixel($midX,$menu.Height-1),$image.GetPixel(0,$midY))
            $margins=@($surface,$image.GetPixel($edgeWidth,$midY),$image.GetPixel($menu.Width-1-$edgeWidth,$midY),$image.GetPixel($midX,$menu.Height-1-$edgeWidth))
            $selection=$image.GetPixel($midX,$midY)
            Write-Host "LBS297_MENU_METRICS $Tag edge=$edge surface=$surface selection=$selection nativePadding=$($menu.Padding) bounds=$($menu.ClientRectangle)"
            # Native ToolStripDropDownMenu coerces Padding (even at 250%).
            # Require visible pixels on all four edges and actual background
            # margins on all sides, rather than a property the native host resets.
            $allEdges=@($edges | Where-Object {$_.R -ge 95 -and $_.G -ge 95 -and $_.B -ge 95}).Count -eq 4
            # Only the top padding now has the intentional Satin band.
            # Compare it to the exact shared material, and all other margins
            # to the matte menu surface; retain the distinct selection check.
            $expectedTop=$menu.BackColor
            if(-not [Windows.Forms.SystemInformation]::HighContrast){
                $bandHeight=[Math]::Min($image.Height,[Math]::Max(2,[int][Math]::Round(6*$graphics.DpiY/96)))
                $reference=[Drawing.Bitmap]::new($image.Width,$bandHeight)
                try{
                    $reference.SetResolution($graphics.DpiX,$graphics.DpiY)
                    $rg=[Drawing.Graphics]::FromImage($reference)
                    try{
                        $band=[Drawing.Rectangle]::new(0,0,$image.Width,$bandHeight)
                        $brush=[LenovoSatinMaterial]::CreateSurfaceBrush($band,$menu.BackColor,[LenovoSatinRole]::Action,$false)
                        try{$rg.FillRectangle($brush,$band)}finally{$brush.Dispose()}
                    }finally{$rg.Dispose()}
                    if($edgeWidth -lt $bandHeight){$expectedTop=$reference.GetPixel($midX,$edgeWidth)}
                }finally{$reference.Dispose()}
            }
            $allMargins=($surface.ToArgb() -eq $expectedTop.ToArgb()) -and (@($margins[1..3] | Where-Object {$_.ToArgb() -eq $menu.BackColor.ToArgb()}).Count -eq 3)
            Assert-Lbs297Hotfix "$Tag opened menu has contrasting border and distinct padded surface" ($allEdges -and $allMargins -and $menu.BackColor.R -ge 38 -and $selection.ToArgb() -ne $surface.ToArgb() -and $selection.ToArgb() -ne $menu.BackColor.ToArgb())
        } finally { $graphics.Dispose() }
    } finally { $image.Dispose() }
    Send-Lbs297Key $menu Enter
    Assert-Lbs297Hotfix "$Tag Enter directly activates only shutdown once" ($script:ShutdownCalls -eq ($before+1) -and $script:RestartCalls -eq $restartBefore -and -not $menu.Visible)
    if ($menu.Visible) { $menu.Close([Windows.Forms.ToolStripDropDownCloseReason]::Keyboard) }
    $before=$script:ShutdownCalls
    $Arrow.FindForm().Activate();[void]$Arrow.Focus();[Windows.Forms.Application]::DoEvents()
    Send-Lbs297Key $Arrow Space
    if (-not $menu.Visible) { throw "Second Space failed to open menu: $Tag" }
    Send-Lbs297Key $menu Escape
    Assert-Lbs297Hotfix "$Tag Escape closes without dispatch and restores trigger focus" (-not $menu.Visible -and $Arrow.Focused -and $script:ShutdownCalls -eq $before)
    if ($menu.Visible) { $menu.Close([Windows.Forms.ToolStripDropDownCloseReason]::Keyboard) }
}
$script:MenuRenderer=New-Object LenovoMenuRenderer
function Get-LenovoUiCoordinateScale { param($Screen) [pscustomobject]@{Factor=$script:Scale;Source='test'} }
function Write-LenovoDpiWindowEvent { param($Event,$Stage,$Data,$Level) }
function Write-RuntimeDiagnosticEvent { param($Event,$Stage,$Success,$ErrorRecord,$Level) throw "Menu opening failed: $ErrorRecord" }
function Shutdown-Windows { $script:ShutdownCalls++ }
function Assert-Lbs297Split([string]$Name,[bool]$Condition) {
    if (-not $Condition) { throw "LBS297 SPLIT FAIL: $Name" }
    $script:SplitChecks++
    Write-Host "PASS LBS297 $Name"
}
function Test-Lbs297Menu($Arrow,[string]$Tag) {
    $before=$script:ShutdownCalls
    $restartBefore=$script:RestartCalls
    $Arrow.PerformClick()
    $menu=$script:PowerActionMenu
    Assert-Lbs297Split "$Tag arrow opens localized shutdown-only menu without dispatch" ($menu.Visible -and $script:PowerActionMenuActive -and $menu.Items.Count -eq 1 -and $menu.Items[0].Text -ceq (Get-LocalizedString -Key 'Action.ShutdownWindows') -and $script:ShutdownCalls -eq $before -and $script:RestartCalls -eq $restartBefore)
    $menu.Close([Windows.Forms.ToolStripDropDownCloseReason]::Keyboard)
    Assert-Lbs297Split "$Tag keyboard dismissal is non-destructive" (-not $menu.Visible -and -not $script:PowerActionMenuActive -and $script:ShutdownCalls -eq $before)
    $Arrow.PerformClick()
    $menu.Items[0].PerformClick()
    Assert-Lbs297Split "$Tag menu invokes only shutdown exactly once" ($script:ShutdownCalls -eq ($before+1) -and $script:RestartCalls -eq $restartBefore -and -not $menu.Visible -and -not $script:PowerActionMenuActive)
}
function Assert-Lbs206([string]$Name,[bool]$Condition) {
    if (-not $Condition) { throw "LBS206 RED: $Name" }
    $script:checks++
    Write-Host "PASS LBS206 $Name"
}
function Get-LocalizedString { param([string]$Key,$Values) Get-LocalizedStringCore -Key $Key -Locale $script:Locale -Values $Values }
function Get-CurrentSystemFunctionsCapabilities { param([switch]$ProbeReadiness) return [pscustomobject]@{ CanSetBootNext=[bool]$script:CanSetBootNext;CanRestart=$true } }
function Get-EntryByGuid {
    param([string]$Guid)
    if ($Guid -eq $script:Entry1) { return [pscustomobject]@{Guid=$Guid;Title=$script:DefaultTitle} }
    if ($Guid -eq $script:Entry2) { return [pscustomobject]@{Guid=$Guid;Title=$script:NextTitle} }
    return $null
}
function Get-EntryDisplayTitle { param($Entry) return [string]$Entry.Title }
function Get-NextBootTargetDisplayName {
    if (-not $script:NextBootFirmwareReadVerified) { return 'Unverified' }
    if (-not $script:SelectedGuid) { return 'Firmware order' }
    $e=Get-EntryByGuid -Guid $script:SelectedGuid
    if ($e) { return [string]$e.Title }
    return 'Unavailable'
}
function Get-DefaultEntryTitle {
    $e=Get-EntryByGuid -Guid $script:DefaultGuid
    if ($e) { return [string]$e.Title }
    return 'None'
}
function Use-DefaultForNextRestart { $script:DefaultCalls++ }
function Restart-Windows { $script:RestartCalls++ }
foreach ($locale in @('en-US','de-DE')) {
    foreach ($scale in @(1.0,2.5)) {
        $script:Locale=$locale
        $script:Scale=$scale
        $form=New-Object System.Windows.Forms.Form
        $rootPanel=New-Object System.Windows.Forms.Panel
        $rootPanel.Name='PopupRoot'
        $rootPanel.Size=[Drawing.Size]::new(390,672)
        $form.ClientSize=$rootPanel.Size
        $form.Controls.Add($rootPanel)
        Initialize-PopupDpiLayout -Form $form
        Add-PopupRestartSection -Root $rootPanel
        Complete-PopupDpiLayout -Form $form -Scale $scale
        $script:Popup=$form
        $form.Show()
        [Windows.Forms.Application]::DoEvents()
        $tag="$locale/$scale"
        try {
            $status=$form.Controls.Find('RestartTargetLabel',$true) | Select-Object -First 1
            $action=$form.Controls.Find('RestartUseDefaultButton',$true) | Select-Object -First 1
            $restart=$script:RestartButton
            $arrow=$script:RestartMenuButton
            Assert-Lbs206 "$tag separate static status and explicit one-time action exist" (
                $status -is [Windows.Forms.Label] -and
                $action -is [Windows.Forms.Button] -and
                -not [object]::ReferenceEquals($status,$action) -and
                $status.TabStop -eq $false)
            Assert-Lbs206 "$tag original footprint and status-before-restart layout" (
                $form.Controls.Find('RestartPanel',$true)[0].Height -eq [int][Math]::Round(65*$scale) -and
                $status.Bottom -lt $restart.Top -and
                $status.Left -eq [int][Math]::Round(16*$scale) -and
                $status.Right -le [int][Math]::Round(374*$scale) -and
                $restart.Bottom -le [int][Math]::Round(65*$scale))
            $script:DefaultGuid=$script:Entry1
            $script:SelectedGuid=$script:Entry2
            $script:NextBootFirmwareReadVerified=$true
            $script:BootNextPendingGuid=$null
            $script:CanSetBootNext=$true
            Update-RestartTargetUi
            $expectedAction=if($locale -eq 'de-DE'){'Auf Standardziel zurücksetzen'}else{'Reset to default target'}
            Assert-Lbs206 "$tag differing verified target has separate explicit action" (
                $action.Visible -and $action.Enabled -and $action.TabStop -and
                $action.Text -eq $expectedAction -and
                $status.Text -notmatch '[(](change|ändern)[)]' -and
                $status.Text -match '(?i)(differ|abweich|standard|default)')
            Assert-Lbs297Split "$tag compact split fits beside reset" ($arrow.Visible -and $arrow.Enabled -and $arrow.TabStop -and $arrow.Left -eq $restart.Right -and $arrow.Right -eq [int][Math]::Round(374*$scale) -and $restart.Text -ceq (Get-LocalizedString -Key 'Restart.Action') -and $action.Right -le $restart.Left)
            Assert-Lbs297Split "$tag arrow has its own accessible localized name and hint" ($arrow.AccessibleName -ceq (Get-LocalizedString -Key 'Action.PowerOptions') -and $arrow.AccessibleRole -eq [Windows.Forms.AccessibleRole]::ButtonMenu -and $script:BootTypeToolTip.GetToolTip($arrow) -ceq (Get-LocalizedString -Key 'Tooltip.PowerOptions'))
            Test-Lbs297Menu $arrow "$tag compact"
            Test-Lbs297Hotfix $arrow "$tag compact"
            $bitmap=[Drawing.Bitmap]::new(1,1)
            $bitmap.SetResolution([single](96*$scale),[single](96*$scale))
            $g=[Drawing.Graphics]::FromImage($bitmap)
            try {
                $actionWidth=$g.MeasureString($action.Text,$action.Font).Width
                $restartWidth=$g.MeasureString($restart.Text,$restart.Font).Width
                Assert-Lbs206 "$tag native fonts fit distinct actions without overlap" (
                    $actionWidth -le ($action.Width-8) -and
                    $restartWidth -le ($restart.Width-8) -and
                    $action.Right -le $restart.Left -and
                    $restart.Right -le [int][Math]::Round(374*$scale))
            } finally { $g.Dispose();$bitmap.Dispose() }
            Assert-Lbs206 "$tag status has full accessible text and tooltip" (
                $status.AccessibleDescription -eq $status.Text -and
                $script:BootTypeToolTip.GetToolTip($status) -eq $status.Text -and
                $status.Cursor -eq [Windows.Forms.Cursors]::Default)
            $before=$script:DefaultCalls
            [void]$action.Focus()
            [Windows.Forms.Application]::DoEvents()
            Assert-Lbs206 "$tag focus never applies stored default" ($script:DefaultCalls -eq $before)
            $action.PerformClick()
            Assert-Lbs206 "$tag explicit button delegates exactly once" ($script:DefaultCalls -eq ($before+1))
            $script:CanSetBootNext=$false
            Update-RestartTargetUi
            $action.PerformClick()
            Assert-Lbs206 "$tag readiness rejects disabled one-time action" (
                (-not $action.Enabled -or -not $action.Visible) -and $script:DefaultCalls -eq ($before+1))
            $script:CanSetBootNext=$true
            $script:SelectedGuid=$script:DefaultGuid
            Update-RestartTargetUi
            Assert-Lbs206 "$tag aligned readback needs no apply action" (
                (-not $action.Enabled -or -not $action.Visible) -and $status.Text -match '(?i)(match|standard)')
            Assert-Lbs297Split "$tag full width split preserves normal restart label and footprint" ($restart.Left -eq [int][Math]::Round(16*$scale) -and $restart.Right -eq $arrow.Left -and $arrow.Right -eq [int][Math]::Round(374*$scale) -and $restart.Text -ceq (Get-LocalizedString -Key 'Action.RestartWindows'))
            Test-Lbs297Menu $arrow "$tag normal"
            Test-Lbs297Hotfix $arrow "$tag normal"
            $script:NextBootFirmwareReadVerified=$false
            Update-RestartTargetUi
            Assert-Lbs206 "$tag unknown readback never shows verified target or active action" (
                (-not $action.Enabled -or -not $action.Visible) -and
                $status.Text -match '(?i)(unknown|ungeprüft|unverified|unbekannt)')
            $script:NextBootFirmwareReadVerified=$true
            $script:SelectedGuid='nonexistent-boot'
            Update-RestartTargetUi
            Assert-Lbs206 "$tag unavailable target cannot trigger action" (
                (-not $action.Enabled -or -not $action.Visible) -and
                $status.Text -match '(?i)(unavailable|verfügbar)')
            $script:SelectedGuid=$null
            Update-RestartTargetUi
            Assert-Lbs206 "$tag firmware order is not misrepresented as confirmed BootNext" (
                $status.Text -match '(?i)(firmware|reihenfolge)' -and (-not $action.Enabled -or -not $action.Visible))
            $script:SelectedGuid=$script:Entry2
            $script:BootNextPendingGuid=$script:Entry2
            Update-RestartTargetUi
            Assert-Lbs206 "$tag pending visibly unverified and blocks both buttons" (
                $status.Text -match '(?i)(verif|bestät|pending|setting|wird|setze)' -and
                -not $restart.Enabled -and
                (-not $action.Enabled -or -not $action.Visible))
            Assert-Lbs297Split "$tag pending operation disables arrow and removes tab stop" (-not $arrow.Enabled -and -not $arrow.TabStop)
            $script:BootNextPendingGuid=$null
            $script:NextTitle=('Very long boot target alias ' * 12)
            Update-RestartTargetUi
            Assert-Lbs206 "$tag long aliases remain available through accessible description and tooltip" (
                $status.AccessibleDescription -eq $status.Text -and
                $status.Text.Contains('Very long boot target alias') -and
                $script:BootTypeToolTip.GetToolTip($status) -eq $status.Text)
            $script:NextTitle='Windows - Gaming'
            $script:DefaultGuid=$null
            Update-RestartTargetUi
            Assert-Lbs206 "$tag absent persistent default hides one-time action" (
                (-not $action.Enabled -or -not $action.Visible) -and $restart.Enabled)
            $beforeRestart=$script:RestartCalls
            $restart.PerformClick()
            Assert-Lbs206 "$tag explicit Restart remains independent from default action" (
                $script:RestartCalls -eq ($beforeRestart+1) -and $script:DefaultCalls -eq ($before+1))
        }
        finally {
            $script:BootNextPendingGuid=$null
            $script:NextTitle='Windows - Gaming'
            $script:DefaultGuid=$null
            $script:SelectedGuid=$null
            $script:Popup=$null
            $form.Dispose()
        }
    }
}
$script:BootTypeToolTip.Dispose()
Write-Host "LBS206 LAYOUT C TOTAL $script:checks"

Write-Host "LBS297 SPLIT TOTAL $script:SplitChecks/40"
if ($script:SplitChecks -ne 40) { throw "Unexpected LBS297 split total: $script:SplitChecks" }

Write-Host "LBS297 HOTFIX TOTAL $($script:HotfixChecks-$script:HotfixFailures.Count)/40"
if ($script:HotfixChecks -ne 40 -or $script:HotfixFailures.Count -gt 0) { throw "LBS297 HOTFIX REGRESSION: $($script:HotfixFailures -join '; ')" }
