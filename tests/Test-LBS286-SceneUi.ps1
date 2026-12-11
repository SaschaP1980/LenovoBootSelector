#requires -version 5.1
# LBS-286: native production WinForms scene paths, isolated files and no hardware.
param([switch]$Lbs327Only,[switch]$Lbs325Only,[switch]$Lbs337Only,
      [switch]$Lbs338BenchmarkOnly,[switch]$Lbs310Only,[switch]$Lbs355Only,[switch]$Lbs304Only,[switch]$Lbs351Only,[switch]$Lbs364Only,[string]$BenchmarkSourceRoot,
      [ValidateRange(3,20)][int]$BenchmarkIterations=5)
if($BenchmarkSourceRoot -and -not $Lbs338BenchmarkOnly){throw 'BenchmarkSourceRoot requires Lbs338BenchmarkOnly'}
if($Lbs338BenchmarkOnly -and ($Lbs327Only -or $Lbs325Only -or $Lbs337Only -or $Lbs310Only -or $Lbs355Only -or $Lbs304Only -or $Lbs351Only -or $Lbs364Only)){throw 'Benchmark mode is independent of focused assertion modes'}
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=if($Lbs338BenchmarkOnly -and $BenchmarkSourceRoot){(Resolve-Path -LiteralPath $BenchmarkSourceRoot).Path}else{Split-Path -Parent $PSScriptRoot}
$template=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix='Add-Type -TypeDefinition @"'
$begin=$template.IndexOf($prefix,[StringComparison]::Ordinal)+$prefix.Length
$end=$template.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$begin,[StringComparison]::Ordinal)
if ($begin -lt $prefix.Length -or $end -le $begin) {throw 'Canonical WinForms types missing'}
Add-Type -TypeDefinition ($template.Substring($begin,$end-$begin)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility
# Load production functions without running the tray startup entry point.
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile((Join-Path $root 'bin\LenovoBootMenuTray.ps1'),[ref]$tokens,[ref]$errors)
if (@($errors).Count) {throw 'Runtime parser errors'}
foreach($statement in $ast.EndBlock.Statements) {
    if($statement -is [Management.Automation.Language.FunctionDefinitionAst]) {. ([scriptblock]::Create($statement.Extent.Text))}
}
foreach($line in $template -split "\r?\n") {
    if($line -match '^\$script:Color[A-Za-z]+ = \[Drawing.Color\]::FromArgb\(') {. ([scriptblock]::Create($line))}
}
[void](Initialize-LenovoUiDpiAwareness)
$script:AppVersion='1.10.9.1'
$script:EntryAliases=@{};$script:EntryOrder=@();$script:HiddenEntryGuids=@()
$script:IsManageEntriesMode=$false;$script:ActiveOwnedDialog=$null;$script:ActiveAuxiliaryPopup=$null
$script:Popup=$null;$script:BootTypeToolTip=$null
$script:checks=0
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Lbs286OwnerProbe {
    [DllImport("user32.dll")] public static extern bool IsWindowEnabled(IntPtr hwnd);
    [DllImport("user32.dll")] private static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hwnd,int message,IntPtr wp,IntPtr lp);
    public static void ClickAt(System.Drawing.Point point) {
        System.Windows.Forms.Cursor.Position=point;
        mouse_event(2,0,0,0,UIntPtr.Zero);
        mouse_event(4,0,0,0,UIntPtr.Zero);
        for(int i=0;i<8;i++){System.Windows.Forms.Application.DoEvents();System.Threading.Thread.Sleep(10);}
    }
}
'@ -ReferencedAssemblies System.Windows.Forms,System.Drawing
function Assert-Ui([bool]$Value,[string]$Name) {
    if(-not $Value){throw "FAIL $Name"}
    $script:checks++;Write-Host "PASS $Name"
}
# Only unrelated system/telemetry owners are replaced.
function Get-CurrentSystemFunctionsCapabilities {return [pscustomobject]@{State='Ready';CanManageEntries=$true;IsReady=$true;IsChecking=$false;CanRefresh=$true}}
function Test-MaintenanceBusy {return $false}
function Remove-LegacySessionRestoreMarker {param($RegistryPath,$ValueName)}
function Write-PopupDpiLayoutDiagnostic {}
function Write-LenovoMonitorTopologyEvent {}
function Register-LenovoDialogDpiWindowDiagnostics {}
function Update-RefreshButtonVisual {}
function Update-HeaderStatusInteractionVisual {}
function Update-ManageUndoInventory {}
function Update-ManageUndoButtonState {}
function Get-FirmwareBootState {throw 'UnexpectedFirmwareRead'}
function Get-TaskBrokerFirmwareManagerText {throw 'UnexpectedFirmwareRead'}
function Refresh-SystemDefaultState {throw 'UnexpectedDefaultRead'}
function Start-BackgroundBootRefresh {
    param([switch]$RefreshStorage,[string]$Origin)
    if(-not $script:AllowSceneRefresh -or -not $RefreshStorage -or $Origin -cne 'Manual' -or $script:ActiveOwnedDialog){throw 'UnexpectedRefresh'}
    $script:SceneRefreshCount++
}
function Set-BootNextTarget {throw 'UnexpectedFirmwareWrite'}
function Start-BootNextSelection {throw 'UnexpectedFirmwareWrite'}
function Set-DefaultGuid {throw 'UnexpectedDefaultWrite'}
function Start-DefaultTargetChange {throw 'UnexpectedDefaultWrite'}
function Restart-Windows {throw 'UnexpectedRestart'}
function Shutdown-Windows {throw 'UnexpectedShutdown'}
function Show-LenovoNoticeDialog {param($Title,$Heading,$Message,$Kind) $cause=$Error[0]; throw ('Unexpected notice: '+$Heading+'; underlying: '+$cause.Exception.Message+'; '+$cause.ScriptStackTrace)}
# Replace only the asynchronous coordinator for native presentation tests.
# The separate SceneReservation fixture executes the actual coordinator.
function Start-SceneExecution {
    param($LibraryPath,$LibraryToken,$Id,$JournalPath)
    $library=Get-SceneLibraryContext $LibraryPath
    if($library.Token -cne $LibraryToken){throw 'Unexpected stale scene'}
    $record=Get-SceneByIdCore -Scenes $library.Scenes -Id $Id
    $script:SceneUiStarts++
    $script:RestartVerification=[pscustomobject]@{Kind='Scene';SceneProgress=$null;SceneReadPhaseStage='Prepare';SceneState=$null;Confirmed=$false;SceneConsentUtc=$null;Stage='pre-confirmation'}
    Open-SceneExecutionConfirmation -Context $script:RestartVerification -Record $record
    return $true
}
function Request-SceneExecutionConsent {
    param($Context,$RecordToken)
    if($RecordToken -cne $Context.SceneProgress.Tag.IntentToken){throw 'Unexpected displayed intent'}
    $script:SceneUiConsents++
    $Context.SceneConsentUtc=[datetime]::UtcNow
    Update-SceneExecutionProgress -Context $Context
}
function Request-SceneExecutionCancellation {
    $script:SceneUiCancels++
    $ctx=$script:RestartVerification
    Close-SceneExecutionProgress -Context $ctx
    $script:RestartVerification=$null
}
function Invoke-ModalAction($Trigger,[scriptblock]$Action) {
    $script:ModalTestAction=$Action;$script:ModalTestError=$null;$script:ModalTestHandled=$false
    $timer=[Windows.Forms.Timer]::new();$timer.Interval=50
    $timer.Add_Tick({
        param($sender,$eventArgs)
        $modal=if($script:ActiveOwnedDialog){$script:ActiveOwnedDialog}else{$script:ActiveAuxiliaryPopup}
        if(-not $modal -or -not $modal.Visible){return}
        $sender.Stop()
        try {& $script:ModalTestAction $modal;$script:ModalTestHandled=$true}
        catch {$script:ModalTestError=$_;$modal.DialogResult=[Windows.Forms.DialogResult]::Cancel}
    })
    try {
        $timer.Start();$Trigger.PerformClick()
        if($script:ModalTestError){throw $script:ModalTestError}
        if(-not $script:ModalTestHandled){throw 'Expected owned modal not reached'}
    } finally {$timer.Stop();$timer.Dispose()}
}
function Get-UiControl($Form,[string]$Name) {return ($Form.Controls.Find($Name,$true) | Select-Object -First 1)}
function Test-SceneActionRaster($Button,[Drawing.Color]$Ink,[switch]$BothHalves) {
    $bmp=[Drawing.Bitmap]::new($Button.Width,$Button.Height)
    try {
        $Button.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$bmp.Width,$bmp.Height))
        $left=0;$right=0
        for($y=4;$y -lt $bmp.Height-4;$y++){
            for($x=4;$x -lt $bmp.Width-4;$x++){
                if($bmp.GetPixel($x,$y).ToArgb() -eq $Ink.ToArgb()){
                    if($x -lt $bmp.Width/2){$left++}else{$right++}
                }
            }
        }
        if($BothHalves){return ($left -ge 5 -and $right -ge 5)}
        return ($left+$right -ge 10)
    }finally{$bmp.Dispose()}
}
function Test-SceneEmptyGlyphRaster($Form,[int]$Size) {
    $glyph=Get-UiControl $Form 'SceneEmptyGlyph'
    if (-not $glyph -or $glyph.TabStop -or $glyph.Width -ne $Size -or $glyph.Height -ne $Size -or [Math]::Abs(2*$glyph.Left+$glyph.Width-$glyph.Parent.ClientSize.Width) -gt 1) {return $false}
    $bitmap=[Drawing.Bitmap]::new($Size,$Size)
    try {
        $glyph.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$Size,$Size))
        $background=$glyph.BackColor
        $columns=New-Object 'bool[]' $Size
        $rows=New-Object 'bool[]' $Size
        for($y=0;$y -lt $Size;$y++){
            for($x=0;$x -lt $Size;$x++){
                $pixel=$bitmap.GetPixel($x,$y)
                if (([Math]::Abs([int]$pixel.R-[int]$background.R)+[Math]::Abs([int]$pixel.G-[int]$background.G)+[Math]::Abs([int]$pixel.B-[int]$background.B)) -gt 75) {
                    $columns[$x]=$true;$rows[$y]=$true
                }
            }
        }
        # The actual rendered grid must have identical x/y projections and two
        # separated bands. A rectangular pitch or clipped ring fails this test.
        $runs=0
        for($i=0;$i -lt $Size;$i++){
            if ($columns[$i] -ne $rows[$i]) {return $false}
            if($columns[$i] -and ($i -eq 0 -or -not $columns[$i-1])) {$runs++}
        }
        return ($runs -eq 2)
    } finally {$bitmap.Dispose()}
}

# LBS-325: raster assertions inspect the actual retained Button renderer.
function Test-Lbs325TabRaster($Bitmap,[bool]$Selected,[bool]$HighContrast,[Drawing.Color]$Content) {
    $scale=$Bitmap.Height/28.0
    $mid=[int][Math]::Floor($Bitmap.Width/2)
    $edge=if($HighContrast){[Drawing.SystemColors]::Highlight}else{[LenovoInteractionPalette]::Active}
    $neutral=if($HighContrast){[Drawing.SystemColors]::ControlDark}else{[Drawing.Color]::FromArgb(82,82,82)}
    $expected=if($Selected){$edge}else{$neutral}
    $bottom=if($Selected){if($HighContrast){[Drawing.SystemColors]::Window}else{$Content}}else{$edge}
    $topFound=$false
    for($y=0;$y -lt [Math]::Max(2,[int][Math]::Ceiling(2*$scale));$y++){
        $pixel=$Bitmap.GetPixel($mid,$y)
        $distance=[Math]::Abs([int]$pixel.R-[int]$expected.R)+[Math]::Abs([int]$pixel.G-[int]$expected.G)+[Math]::Abs([int]$pixel.B-[int]$expected.B)
        if($distance -le 96){$topFound=$true}
    }
    # The open active bottom must be exactly the content color, not a red underline.
    $open=$true
    for($x=[int]($Bitmap.Width/3);$x -lt [int]($Bitmap.Width*2/3);$x++){
        if($Bitmap.GetPixel($x,$Bitmap.Height-1).ToArgb() -ne $bottom.ToArgb()){$open=$false;break}
    }
    $corner=$Bitmap.GetPixel(0,0).ToArgb() -ne $expected.ToArgb()
    if(-not ($topFound -and $open -and $corner)){
        $topPixels=@(0..([Math]::Max(2,[int][Math]::Ceiling(2*$scale))-1)|ForEach-Object {$Bitmap.GetPixel($mid,$_).ToArgb()})
        Write-Host "LBS325 raster diagnostic selected=$Selected size=$($Bitmap.Size) top=$topFound open=$open corner=$corner expected=$($expected.ToArgb()) topPixels=$($topPixels -join ',') bottomExpected=$($bottom.ToArgb()) bottomActual=$($Bitmap.GetPixel($mid,$Bitmap.Height-1).ToArgb())"
    }
    return ($topFound -and $open -and $corner)
}
function Assert-Lbs325([bool]$Value,[string]$Name) {
    if(-not $Value){throw "FAIL LBS325 $Name"}
    $script:Lbs325Checks++;Write-Host "PASS LBS325 $Name"
}
function Test-Lbs325ActualTab($Tab) {
    $bmp=[Drawing.Bitmap]::new($Tab.Width,$Tab.Height)
    try{
        $Tab.DrawToBitmap($bmp,$Tab.ClientRectangle)
        return Test-Lbs325TabRaster $bmp $Tab.Selected ([Windows.Forms.SystemInformation]::HighContrast) $Tab.BackColor
    }finally{$bmp.Dispose()}
}
function Test-Lbs325GlyphParity($Actual,$Expected,[Drawing.Rectangle]$Bounds) {
    for($y=$Bounds.Top;$y -lt $Bounds.Bottom;$y++){
        for($x=$Bounds.Left;$x -lt $Bounds.Right;$x++){
            if($Actual.GetPixel($x,$y).ToArgb() -ne $Expected.GetPixel($x,$y).ToArgb()){return $false}
        }
    }
    return $true
}
function Test-Lbs325SettingsGlyphs([double]$Scale) {
    $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
    $side=[int][Math]::Round(16*$Scale)
    $dpi=[single](96*$Scale)
    foreach($code in @('BootScenes','BootTargets')){
        $button=New-Object LenovoSettingsActionButton
        $button.StartupViewCode=$code;$button.ChoiceSelected=$false
        $button.Text=Get-LocalizedString -Key (Get-StartupViewLabelKey $code)
        $button.BackColor=$script:ColorSurface;$button.ForeColor=$script:ColorPrimary
        $button.Size=[Drawing.Size]::new([int][Math]::Round(175*$Scale),[int][Math]::Round(32*$Scale))
        $actual=[Drawing.Bitmap]::new($button.Width,$button.Height)
        $expected=[Drawing.Bitmap]::new($button.Width,$button.Height)
        try{
            $actual.SetResolution($dpi,$dpi);$expected.SetResolution($dpi,$dpi)
            $bounds=[Drawing.Rectangle]::new([int][Math]::Round(12*$Scale),[int][Math]::Floor(($button.Height-$side)/2),$side,$side)
            $g=[Drawing.Graphics]::FromImage($actual)
            try{
                $args=[Windows.Forms.PaintEventArgs]::new($g,$button.ClientRectangle)
                [void]$button.GetType().GetMethod('OnPaint',$flags).Invoke($button,@($args))
            }finally{$g.Dispose()}
            $g=[Drawing.Graphics]::FromImage($expected)
            try{
                $hc=[Windows.Forms.SystemInformation]::HighContrast
                $g.Clear($(if($hc){[Drawing.SystemColors]::Control}else{$button.BackColor}))
                # The idle choice now uses the shared Satin action surface. Keep
                # exact pixel parity for the canonical glyph over that material.
                if(-not $hc){
                    $brush=[LenovoSatinMaterial]::CreateSurfaceBrush($button.ClientRectangle,$button.BackColor,[LenovoSatinRole]::Action,$false)
                    try{$g.FillRectangle($brush,$button.ClientRectangle)}finally{$brush.Dispose()}
                }
                $ink=if($hc){[Drawing.SystemColors]::ControlText}else{$button.ForeColor}
                [LenovoMainViewGlyph]::Draw($g,($code -ceq 'BootScenes'),$bounds,$ink)
            }finally{$g.Dispose()}
            if(-not (Test-Lbs325GlyphParity $actual $expected $bounds)){return $false}
        }finally{$button.Dispose();$actual.Dispose();$expected.Dispose()}
    }
    return $true
}
function Test-Lbs325TrayGlyphs([double]$Scale) {
    $oldRoot=$script:StartupViewMenuRoot;$oldScenes=$script:StartupScenesMenuItem;$oldTargets=$script:StartupTargetsMenuItem
    $root=New-StartupViewTrayMenu
    try{
        $menu=$root.DropDown;$menu.AutoSize=$false
        $menu.Size=[Drawing.Size]::new(700,160)
        foreach($item in $menu.Items){$item.AutoSize=$false;$item.Size=[Drawing.Size]::new(650,[int][Math]::Round(28*$Scale))}
        $menu.PerformLayout()
        $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
        $paint=[Windows.Forms.ToolStripRenderer].GetMethod('OnRenderItemText',$flags)
        $renderer=New-Object LenovoMenuRenderer
        $dpi=[single](96*$Scale)
        $side=[int][Math]::Round(16*$Scale)
        foreach($item in $menu.Items){
            $scenes=$false
            if(-not [LenovoMainViewGlyph]::TryGetStartupView($item,[ref]$scenes) -or $scenes -ne ($item.Tag -ceq 'BootScenes')){Write-Host "LBS325 tray identity diagnostic name=$($item.Name) owner=$($item.Owner.Name) tag=$($item.Tag) scenes=$scenes";return $false}
            # The isolated, unopened dropdown has no OwnerItem yet; actual
            # nested dropdowns reserve one additional physical edge pixel.
            $inset=if($null -ne $menu.OwnerItem){1}else{0}
            $left=$inset-$item.Bounds.Left
            $bounds=[Drawing.Rectangle]::new(($left+[int][Math]::Round(10*$Scale)),[int][Math]::Floor(($item.Height-$side)/2),$side,$side)
            if($bounds.Left -lt 0 -or $bounds.Top -lt 0){Write-Host "LBS325 tray bounds diagnostic item=$($item.Bounds) menu=$($menu.ClientRectangle) glyph=$bounds";return $false}
            $actual=[Drawing.Bitmap]::new(700,140);$expected=[Drawing.Bitmap]::new(700,140)
            try{
                $actual.SetResolution($dpi,$dpi);$expected.SetResolution($dpi,$dpi)
                $ink=[Drawing.Color]::White;$background=[Drawing.Color]::FromArgb(32,32,32)
                $g=[Drawing.Graphics]::FromImage($actual)
                try{
                    $g.Clear($background)
                    $args=[Windows.Forms.ToolStripItemTextRenderEventArgs]::new($g,$item,$item.Text,[Drawing.Rectangle]::new(0,0,650,$item.Height),$ink,$item.Font,[Drawing.ContentAlignment]::MiddleLeft)
                    [void]$paint.Invoke($renderer,@($args))
                    $textFits=($args.TextRectangle.Left -gt $bounds.Right -and $args.TextRectangle.Width -gt 0)
                }finally{$g.Dispose()}
                $g=[Drawing.Graphics]::FromImage($expected)
                try{$g.Clear($background);[LenovoMainViewGlyph]::Draw($g,$scenes,$bounds,$ink)}finally{$g.Dispose()}
                $parity=Test-Lbs325GlyphParity $actual $expected $bounds
                if(-not $textFits -or -not $parity){
                    $differences=0;$first=''
                    for($y=$bounds.Top;$y -lt $bounds.Bottom;$y++){for($x=$bounds.Left;$x -lt $bounds.Right;$x++){
                        $av=$actual.GetPixel($x,$y).ToArgb();$ev=$expected.GetPixel($x,$y).ToArgb()
                        if($av -ne $ev){$differences++;if(-not $first){$first="x=$x y=$y actual=$av expected=$ev"}}
                    }}
                    Write-Host "LBS325 tray paint diagnostic item=$($item.Name) itemBounds=$($item.Bounds) ownerItem=$($menu.OwnerItem.Name) menu=$($menu.ClientRectangle) glyph=$bounds text=$($args.TextRectangle) textFits=$textFits parity=$parity differences=$differences first=$first"
                    return $false
                }
            }finally{$actual.Dispose();$expected.Dispose()}
        }
        # A same-named unrelated menu item must never receive this scoped glyph.
        $other=New-Object Windows.Forms.ToolStripMenuItem('Other')
        try{$other.Name='StartupView.BootScenes';$otherScene=$false;return (-not [LenovoMainViewGlyph]::TryGetStartupView($other,[ref]$otherScene))}
        finally{$other.Dispose()}
    }finally{
        $root.Dispose()
        $script:StartupViewMenuRoot=$oldRoot;$script:StartupScenesMenuItem=$oldScenes;$script:StartupTargetsMenuItem=$oldTargets
    }
}
function Invoke-Lbs325InputTests {
    $script:Lbs325InputChecks=0
    $oldCursor=[Windows.Forms.Cursor]::Position
    try{
        foreach($scale in @(1.0,2.5)){
            $form=New-Object Windows.Forms.Form
            $button=New-Object LenovoSceneNavigationTab
            $other=New-Object Windows.Forms.Button
            $button.IsSceneTab=$true;$button.Selected=$true;$button.Text='Boot Scenes'
            $button.ForeColor=$script:ColorPrimary;$button.BackColor=$script:ColorBackground
            $button.Bounds=[Drawing.Rectangle]::new(4,4,[int][Math]::Round(195*$scale),[int][Math]::Round(28*$scale))
            $other.Bounds=[Drawing.Rectangle]::new(4,($button.Bottom+5),70,25)
            $form.StartPosition=[Windows.Forms.FormStartPosition]::Manual
            $form.Location=[Drawing.Point]::new(20,20)
            $form.ClientSize=[Drawing.Size]::new(($button.Right+4),($other.Bottom+4))
            $form.TopMost=$true
            $form.Controls.Add($button);$form.Controls.Add($other)
            $script:Lbs325InputClicks=0
            $button.Add_Click({$script:Lbs325InputClicks++})
            $before=[Drawing.Bitmap]::new($button.Width,$button.Height)
            $focused=[Drawing.Bitmap]::new($button.Width,$button.Height)
            try{
                $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
                [void]$other.Focus();[Windows.Forms.Application]::DoEvents()
                $button.DrawToBitmap($before,$button.ClientRectangle)
                [void]$button.Focus();[Windows.Forms.Application]::DoEvents()
                $button.DrawToBitmap($focused,$button.ClientRectangle)
                $different=-not (Test-Lbs325GlyphParity $before $focused $button.ClientRectangle)
                if(-not $button.Focused -or -not $different -or $script:Lbs325InputClicks -ne 0){throw "FAIL LBS325 $scale native focus cue or focus-only action"}
                $script:Lbs325InputChecks++;Write-Host "PASS LBS325 $scale native focus cue without click"
                $key=[IntPtr]::new([int][Windows.Forms.Keys]::Space)
                if(-not [Lbs286OwnerProbe]::PostMessage($button.Handle,0x100,$key,[IntPtr]::new(1)) -or -not [Lbs286OwnerProbe]::PostMessage($button.Handle,0x101,$key,[IntPtr]::new(-1073741823))){throw 'LBS325 native key message failed'}
                [Windows.Forms.Application]::DoEvents()
                if($script:Lbs325InputClicks -ne 1){throw "FAIL LBS325 $scale native Space activation"}
                $script:Lbs325InputChecks++;Write-Host "PASS LBS325 $scale native Space activates once"
                [Lbs286OwnerProbe]::ClickAt($button.PointToScreen([Drawing.Point]::new([int]($button.Width/2),[int]($button.Height/2))))
                if($script:Lbs325InputClicks -ne 2){throw "FAIL LBS325 $scale native pointer activation"}
                $script:Lbs325InputChecks++;Write-Host "PASS LBS325 $scale native pointer activates once"
            }finally{$form.Dispose();$before.Dispose();$focused.Dispose()}
        }
        Write-Host "LBS325 INPUT TOTAL $script:Lbs325InputChecks/6"
        if($script:Lbs325InputChecks -ne 6){throw 'Unexpected LBS325 input total'}
    }finally{[Windows.Forms.Cursor]::Position=$oldCursor}
}

# LBS-338: actual navigation consumers and menu owner paint, independent of
# LBS-325's fixed assertion total. Explicit paint-state injection is limited
# to the temporary fixture; existing native input tests own interaction.
function Invoke-Lbs338NavigationMaterialTests($Form,$TargetTab,[double]$Scale,[string]$Locale) {
    $oldDefault=$script:DefaultInteractionEnabled
    $rootPanel=$Form.Controls['PopupRoot']
    [void]$TargetTab.Focus()
    try{
        $script:DefaultInteractionEnabled=$true
        foreach($row in @($rootPanel.Controls['SettingsPanel'],$rootPanel.Controls['DefaultPanel'])){
            $oldBack=$row.BackColor;$oldEnabled=$row.Enabled
            try{
                foreach($state in @('Idle','HoverSurface','Disabled')){
                    $row.Enabled=($state -ne 'Disabled')
                    $row.BackColor=if($state -eq 'HoverSurface'){[LenovoInteractionPalette]::Tint($script:ColorSurface)}else{$script:ColorSurface}
                    if($row.KeyboardCueVisible){throw 'LBS338 expected unfocused navigation row'}
                    $bmp=[Drawing.Bitmap]::new($row.Width,$row.Height)
                    try{
                        $row.DrawToBitmap($bmp,$row.ClientRectangle)
                        $top=$bmp.GetPixel(2,1);$body=$bmp.GetPixel(2,[int][Math]::Floor($row.Height/2))
                        $satin=$state -eq 'Idle' -and -not [Windows.Forms.SystemInformation]::HighContrast
                        $ok=if($satin){$top.R -gt $body.R -and $body.ToArgb() -eq $row.BackColor.ToArgb()}else{$top.ToArgb() -eq $row.BackColor.ToArgb() -and $body.ToArgb() -eq $row.BackColor.ToArgb()}
                        if(-not $ok){throw "FAIL LBS338 navigation $($row.Name) locale=$Locale scale=$Scale state=$state top=$top body=$body"}
                        $script:Lbs338NavigationChecks++
                        Write-Host "PASS LBS338 navigation $($row.Name) locale=$Locale scale=$Scale state=$state"
                    }finally{$bmp.Dispose()}
                }
            }finally{$row.BackColor=$oldBack;$row.Enabled=$oldEnabled}
        }
        $menu=[Windows.Forms.ToolStripDropDown]::new()
        $menu.AutoSize=$false
        $menu.Size=[Drawing.Size]::new([int](160*$Scale),[int](60*$Scale))
        $bmp=[Drawing.Bitmap]::new($menu.ClientSize.Width,$menu.ClientSize.Height)
        $bmp.SetResolution([single](96*$Scale),[single](96*$Scale))
        $g=[Drawing.Graphics]::FromImage($bmp)
        try{
            $renderer=[LenovoMenuRenderer]::new()
            $args=[Windows.Forms.ToolStripRenderEventArgs]::new($g,$menu,$menu.ClientRectangle,$menu.BackColor)
            $renderer.DrawToolStripBackground($args)
            $top=$bmp.GetPixel(10,1);$body=$bmp.GetPixel(10,$bmp.Height-2)
            $base=[Drawing.Color]::FromArgb(22,22,22)
            $ok=if([Windows.Forms.SystemInformation]::HighContrast){$top.ToArgb() -eq $base.ToArgb()}else{$top.R -gt $body.R}
            if(-not $ok -or $body.ToArgb() -ne $base.ToArgb()){throw "FAIL LBS338 actual menu background locale=$Locale scale=$Scale top=$top body=$body"}
            $script:Lbs338NavigationChecks++
            Write-Host "PASS LBS338 actual menu background locale=$Locale scale=$Scale"
        }finally{$g.Dispose();$bmp.Dispose();$menu.Dispose()}
    }finally{$script:DefaultInteractionEnabled=$oldDefault}
}

function Invoke-Lbs325NavigationTests($Form,$Tabs) {
    $script:Lbs325Checks=0
    $script:Lbs338NavigationChecks=0
    $oldLocale=$script:UiLocale
    $oldScale=[double]$Form.Tag
    $oldView=$script:ActiveMainView
    $policy=(Get-AppMainViewPreferences).startupView
    $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
    $scene=$Tabs.Controls['MainView-BootScenes'];$target=$Tabs.Controls['MainView-BootTargets']
    try{
        foreach($locale in @('en-US','de-DE')){
            [void](Set-ActiveLocale -Locale $locale -Persist)
            foreach($scale in @(1.0,2.5)){
                [void](Set-PopupDpiLayoutScale -Form $Form -Scale $scale)
                Update-SceneMainViewLayout -Form $Form
                $scene.PerformClick()
                $sceneRaster=Test-Lbs325ActualTab $scene
                $targetRaster=Test-Lbs325ActualTab $target
                if(-not ($scene.Selected -and -not $target.Selected -and $sceneRaster -and $targetRaster)){Write-Host "LBS325 selection diagnostic view=$script:ActiveMainView scene=$($scene.Selected) target=$($target.Selected) sceneRaster=$sceneRaster targetRaster=$targetRaster formVisible=$($Form.Visible)"}
                Assert-Lbs325 ($scene.Selected -and -not $target.Selected -and $sceneRaster -and $targetRaster) "$locale $scale actual open scene contour and inactive baseline"
                $glyph=Get-UiControl $Form 'SceneEmptyGlyph'
                $actual=[Drawing.Bitmap]::new($glyph.Width,$glyph.Height)
                $expected=[Drawing.Bitmap]::new($glyph.Width,$glyph.Height)
                try{
                    $glyph.DrawToBitmap($actual,$glyph.ClientRectangle)
                    $g=[Drawing.Graphics]::FromImage($expected)
                    try{
                        $g.Clear($glyph.BackColor)
                        $ink=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::ControlText}else{$script:ColorSecondary}
                        [LenovoMainViewGlyph]::Draw($g,$true,$glyph.ClientRectangle,$ink)
                    }finally{$g.Dispose()}
                    Assert-Lbs325 ((Test-Lbs325GlyphParity $actual $expected $glyph.ClientRectangle) -and (Test-SceneEmptyGlyphRaster $Form ([int][Math]::Round(36*$scale)))) "$locale $scale actual Empty State matches shared scene geometry"
                }finally{$actual.Dispose();$expected.Dispose()}
                $target.PerformClick()
                Invoke-Lbs338NavigationMaterialTests $Form $target $scale $locale
                Assert-Lbs325 ($target.Selected -and -not $scene.Selected -and (Test-Lbs325ActualTab $target) -and (Test-Lbs325ActualTab $scene) -and $Form.Controls['PopupRoot'].Controls['EntryList'].Visible) "$locale $scale actual target contour and existing view action"
                $fits=$true
                foreach($tab in @($scene,$target)){
                    $g=$tab.CreateGraphics()
                    try{
                        $f=[Windows.Forms.TextFormatFlags]::SingleLine -bor [Windows.Forms.TextFormatFlags]::NoPadding -bor [Windows.Forms.TextFormatFlags]::NoPrefix
                        $needed=[Windows.Forms.TextRenderer]::MeasureText($g,$tab.Text,$tab.Font,[Drawing.Size]::new(32767,$tab.Height),$f).Width
                        $fits=$fits -and ($needed -le $tab.Width-2*[Math]::Round(14*$scale)-[Math]::Round(15*$scale)-[Math]::Round(6*$scale))
                    }finally{$g.Dispose()}
                }
                Assert-Lbs325 ($fits -and $scene.TabStop -and $target.TabStop -and [Math]::Abs($scene.Width-$target.Width) -le 1 -and $scene.Right -eq $target.Left -and $target.Right -eq $Tabs.ClientSize.Width -and $scene.AccessibleName -ceq $scene.Text -and $target.AccessibleName -ceq $target.Text) "$locale $scale complete localized label and unchanged native equal hit areas"
                [void]$scene.GetType().GetMethod('OnMouseEnter',$flags).Invoke($scene,@([EventArgs]::Empty))
                try{Assert-Lbs325 (-not $scene.Selected -and (Test-Lbs325ActualTab $scene) -and $target.Selected) "$locale $scale native hover does not select"}
                finally{[void]$scene.GetType().GetMethod('OnMouseLeave',$flags).Invoke($scene,@([EventArgs]::Empty))}
                $scene.Enabled=$false
                try{
                    $scene.PerformClick()
                    Assert-Lbs325 ($target.Selected -and -not $scene.Selected -and (Test-Lbs325ActualTab $scene)) "$locale $scale disabled click has no dispatch"
                }finally{$scene.Enabled=$true}
                $hcOk=$true
                foreach($selected in @($true,$false)){
                    $bmp=[Drawing.Bitmap]::new($scene.Width,$scene.Height)
                    try{
                        $g=[Drawing.Graphics]::FromImage($bmp)
                        try{[LenovoMainViewTabStyle]::DrawSurface($g,[Drawing.Rectangle]::new(0,0,$bmp.Width,$bmp.Height),$scene.BackColor,$selected,$true,$true,$false,$true)}
                        finally{$g.Dispose()}
                        $hcOk=$hcOk -and (Test-Lbs325TabRaster $bmp $selected $true $scene.BackColor)
                    }finally{$bmp.Dispose()}
                }
                Assert-Lbs325 ($hcOk -and [LenovoMainViewTabStyle]::Ink($scene.ForeColor,$false,$false,$true,$true,$true).ToArgb() -eq [Drawing.SystemColors]::GrayText.ToArgb()) "$locale $scale explicit system-color High Contrast renderer"
                Assert-Lbs325 ((Test-Lbs325SettingsGlyphs $scale)) "$locale $scale actual settings choice uses canonical vector glyphs"
                Assert-Lbs325 ((Test-Lbs325TrayGlyphs $scale)) "$locale $scale actual scoped tray renderer uses canonical glyphs and reserves text/check space"
                $hover=[LenovoMainViewTabStyle]::Ink($scene.ForeColor,$false,$true,$true,$false,$false)
                $pressed=[LenovoMainViewTabStyle]::Ink($scene.ForeColor,$false,$true,$true,$true,$false)
                Assert-Lbs325 ($hover.ToArgb() -eq [LenovoInteractionPalette]::Hover.ToArgb() -and $pressed.ToArgb() -ne $hover.ToArgb() -and [LenovoMainViewTabStyle]::Surface($scene.BackColor,$true,$true,$true,$true,$false).ToArgb() -eq $scene.BackColor.ToArgb()) "$locale $scale hover and press remain independent without a selected seam"
            }
        }
        $image=[Drawing.Bitmap]::new(64,64)
        try{
            $g=[Drawing.Graphics]::FromImage($image)
            try{
                $g.Clear([Drawing.Color]::Black)
                [LenovoMainViewGlyph]::Draw($g,$false,[Drawing.Rectangle]::new(0,0,64,64),[Drawing.Color]::White)
            }finally{$g.Dispose()}
            $rows=$true
            foreach($y in @(12,32,52)){$rows=$rows -and $image.GetPixel(9,$y).R -gt 100 -and $image.GetPixel(16,$y).R -lt 20 -and $image.GetPixel(40,$y).R -gt 100}
            Assert-Lbs325 ($rows -and $image.GetPixel(40,22).R -lt 20 -and $image.GetPixel(40,42).R -lt 20) 'three separate dot-plus-line rows, not a box'
        }finally{$image.Dispose()}
        Assert-Lbs325 ((Get-AppMainViewPreferences).startupView -ceq $policy -and -not (Test-Path (Get-SceneLibraryPath))) 'navigation and rendering do not change startup policy or create a scene library'
        Write-Host "LBS338 NAVIGATION MATERIAL TOTAL $script:Lbs338NavigationChecks/28"
        if($script:Lbs338NavigationChecks -ne 28){throw 'Unexpected LBS338 navigation material total'}
        Write-Host "LBS325 NAVIGATION TOTAL $script:Lbs325Checks/42"
        if($script:Lbs325Checks -ne 42){throw 'Unexpected LBS325 navigation total'}
    }finally{
        [void](Set-ActiveLocale -Locale $oldLocale -Persist)
        [void](Set-PopupDpiLayoutScale -Form $Form -Scale $oldScale)
        Invoke-SceneMainViewChange -Form $Form -View $oldView
        Update-SceneMainViewLayout -Form $Form
    }
}

# LBS-327 owns a separately counted focused group inside the retained native UI
# suite. The aggregate count is asserted by the full suite.
function Invoke-Lbs327ResultTests {
    $oldLocale=$script:UiLocale;$oldEntries=$script:CurrentEntries;$oldAliases=$script:EntryAliases
    $oldCache=$script:SceneTargetPresentationCache
    $script:Lbs327Checks=0
    function Assert-327([bool]$Value,[string]$Name) {
        if(-not $Value){throw "FAIL LBS327 $Name"}
        $script:Lbs327Checks++;Write-Host "PASS LBS327 $Name"
    }
    # Exercise the actual production notice constructor and layout; intercept
    # only the final blocking ShowDialog call and unrelated popup refresh.
    $definition=@($ast.EndBlock.Statements|Where-Object {$_ -is [Management.Automation.Language.FunctionDefinitionAst] -and $_.Name -ceq 'Show-LenovoNoticeDialog'})[0]
    . ([scriptblock]::Create($definition.Extent.Text))
    function Update-SceneExecutionPresentation {}
    function Get-LenovoDialogOwner {return $null}
    function Prepare-LenovoDialogDpiLayout {
        param($Form,$Owner,$Role)
        Set-LenovoRegularDialogDpiLayout -Form $Form -Root $Form.Controls[0] -Scale $script:Lbs327Scale -WorkingArea ([Drawing.Rectangle]::new(0,0,800,600))
    }
    function Show-LenovoOwnedDialog {
        param($Form,$Owner)
        $shell=$Form.Controls[0].Tag
        $heading=Get-UiControl $Form 'DialogHeading';$message=Get-UiControl $Form 'DialogMessage'
        $script:Lbs327Notice=[pscustomobject]@{
            Heading=$heading.Text;Message=$message.Text;Accessible=$shell.Glyph.AccessibleDescription
            Fits=($Form.Width -le 800 -and $Form.Height -le 600 -and $message.Right -le $shell.Body.Width -and $message.Bottom -le $shell.Body.Height)
            SafeClose=([object]::ReferenceEquals($Form.AcceptButton,$Form.CancelButton) -and $shell.Close -and $shell.Close.Enabled)
            Scroll=($shell.Body.Height -gt $shell.Viewport.Height)
        }
        return [Windows.Forms.DialogResult]::OK
    }
    $a='{aaaaaaaa-1111-1111-1111-111111111111}';$b='{bbbbbbbb-2222-2222-2222-222222222222}'
    # PS 5.1 string repetition, not a physical-device identity.
    $model=('Trusted SSD '+('Long model name '*8)).Trim()
    $known=[pscustomobject]@{Kind='Associated';Name=$model;Status='Known'}
    $unknown=[pscustomobject]@{Kind='None';Name='';Status='Absent'}
    $block=[pscustomobject]@{Role='Next';Guid=$a;Reason='TargetMissing';RawDescription='NVMe0';Drive=$unknown}
    $details=[pscustomobject]@{SceneName='Gaming Session';Blockers=@($block)}
    $context=[pscustomobject]@{SceneFailureKey='Scenes.Execution.TargetUnavailable';SceneFailureDetails=$details
        SceneState=$null;SceneJournalError=$false;SceneJournalStarted=$false;SceneReadPhaseStage='Prepare';SceneRepairUsed=$false}
    try {
        $script:CurrentEntries=@()
        $script:EntryAliases=@{};$script:EntryAliases[$a]='Windows: Gaming '+('X'*15)
        $script:SceneTargetPresentationCache=@{};$script:SceneTargetPresentationCache[$a]=[pscustomobject]@{RawDescription='NVMe0';Title='NVMe0';Drive=$known}
        $script:UiLocale='de-DE';$script:Lbs327Scale=1
        Show-SceneExecutionOutcome $context Failure
        $n=$script:Lbs327Notice
        Assert-327 ($n.Heading -ceq 'Startziel momentan nicht verfügbar' -and $n.Message.Contains('Gaming Session') -and $n.Message.Contains($script:EntryAliases[$a])) 'actual localized blocker heading, scene and saved alias'
        Assert-327 ($n.Message.Contains($model) -and $n.Message.Contains('Zuletzt bekannt') -and -not $n.Message.Contains($a)) 'last-known identity-bound model and no raw GUID'
        Assert-327 ($n.Message.Contains('Es wurde keine Startzieländerung und keine Windows-Aktion angefordert.')) 'pre-write outcome is explicit'
        foreach($locale in @('de-DE','en-US')) {
            $script:UiLocale=$locale
            foreach($scale in @(1.0,2.5)){
                $script:Lbs327Scale=$scale
                Show-SceneExecutionOutcome $context Failure
                $n=$script:Lbs327Notice
                Assert-327 ($n.Fits -and $n.SafeClose -and $n.Accessible -ceq $n.Message -and $n.Message.Contains($model)) "native dialog bounds, complete accessible text and safe close $locale $scale"
            }
        }
        $script:UiLocale='de-DE';$script:Lbs327Scale=1
        $script:SceneTargetPresentationCache=@{}
        Show-SceneExecutionOutcome $context Failure
        Assert-327 ($script:Lbs327Notice.Message.Contains('Laufwerk unbekannt') -and -not $script:Lbs327Notice.Message.Contains($model)) 'missing model never guessed'
        $block.Reason='TargetAmbiguous'
        $script:SceneTargetPresentationCache[$a]=[pscustomobject]@{RawDescription='NVMe0';Title='NVMe0';Drive=$known}
        Show-SceneExecutionOutcome $context Failure
        Assert-327 ($script:Lbs327Notice.Heading -ceq 'Startziel konnte nicht bestätigt werden' -and $script:Lbs327Notice.Message.Contains('Laufwerk unbekannt') -and -not $script:Lbs327Notice.Message.Contains($model)) 'ambiguous target does not reuse cached drive'
        $block.Reason='UsbUnavailable';$block.RawDescription='USB HDD'
        $usb=[pscustomobject]@{Kind='UsbContext';Name='Observed USB SSD';Status='Known'}
        $script:SceneTargetPresentationCache[$a]=[pscustomobject]@{RawDescription='USB HDD';Title='USB HDD';Drive=$usb}
        Show-SceneExecutionOutcome $context Failure
        Assert-327 ($script:Lbs327Notice.Message.Contains('Observed USB SSD') -and $script:Lbs327Notice.Message.Contains('Zuordnung nicht bestätigt') -and $script:Lbs327Notice.Message.Contains('Laufwerk unbekannt')) 'generic USB is context, never a proven physical assignment'
        $block.Role='Default';$block.Reason='TargetMissing';$block.RawDescription='NVMe0'
        $block.Drive=$known
        $details.Blockers=@($block,[pscustomobject]@{Role='Next';Guid=$b;Reason='TargetUnconfirmed';RawDescription='';Drive=$unknown})
        $script:EntryAliases[$b]='Second saved target'
        $context.SceneState=[pscustomobject]@{DefaultEffect='Verified';NextEffect='Unknown';PowerEffect='NotStarted';Outcome='Failed'}
        Show-SceneExecutionOutcome $context Failure
        $n=$script:Lbs327Notice
        Assert-327 ($n.Message.Contains((Get-LocalizedString -Key 'Scenes.Default')) -and $n.Message.Contains((Get-LocalizedString -Key 'Scenes.Next')) -and $n.Message.Contains('Second saved target') -and $n.Message.Contains($model)) 'both proven roles, exact names and current known drive'
        Assert-327 ($n.Message.Contains((Get-LocalizedString -Key 'Scenes.Execution.Effect.Verified')) -and $n.Message.Contains((Get-LocalizedString -Key 'Scenes.Execution.Effect.Unknown')) -and -not $n.Message.Contains('Es wurde keine Startzieländerung und keine Windows-Aktion angefordert.')) 'partial effects are truthful'
        $context.SceneRepairUsed=$true
        $context.SceneState=[pscustomobject]@{DefaultEffect='NotStarted';NextEffect='NotStarted';PowerEffect='NotStarted';Outcome='Failed'}
        Show-SceneExecutionOutcome $context Failure
        Assert-327 ($script:Lbs327Notice.Message.Contains((Get-LocalizedString -Key 'Scenes.Execution.PriorAttemptEffects')) -and -not $script:Lbs327Notice.Message.Contains((Get-LocalizedString -Key 'Scenes.Execution.NoEffectsRequested'))) 'renewed attempt does not erase possible prior effects'
        $context.SceneRepairUsed=$false
        # Real protected observation, with external hardware owners replaced.
        function Read-SceneProtectedPlanningObservation {param($ManagerHash,$EntriesHash) return [pscustomobject]@{WriterFingerprint='writer';OriginStamp='origin';MetadataToken='meta';AllowedGuids=@($a,$b)}}
        function Test-SceneInventoryIdentityCore {param($Text) return $true}
        function ConvertFrom-FirmwareEntriesText {param($Text) return @{$a='USB HDD';$b='NVMe0'}}
        function Get-TaskBrokerMetadata {return [pscustomobject]@{targets=@()}}
        function Compare-BootTargetDriftCore {param($InstalledTargets,$Descriptions,$DisplayOrder) return [pscustomobject]@{HasDrift=$false}}
        function Get-EntryByGuid {param($Guid) $script:Lbs327EntryReads++;return [pscustomobject]@{Guid=$Guid}}
        function Get-TaskBrokerTarget {param($Guid) $script:Lbs327TaskReads++;return [pscustomobject]@{Guid=$Guid}}
        function Get-327Failure($Record,$Storage) {
            $now=[datetime]::UtcNow
            $e=[pscustomobject]@{ManagerHash='m';EntriesHash='e';OriginStamp='origin';EntriesText='inventory';DisplayOrder=@($a,$b);ObservedUtc=$now}
            $r=[pscustomobject]@{RestartWriterFingerprint='writer';StorageContext=$Storage;StorageObservedUtc=$now.ToString('o')}
            try { [void](Get-SceneExecutionProtectedObservation -Record $Record -LibraryToken 'lib' -Evidence $e -Result $r -StartedUtc $now.AddSeconds(-1)) }
            catch {if($_.Exception.Message -cne 'SceneTargetUnavailable'){throw};return $_.Exception.Data['SceneTargetFailure']}
            throw 'Expected existing unavailable-target failure'
        }
        $storage=[pscustomobject]@{UsbResolution='None';UsbBootCandidates=@();UsbDisks=@();Disks=@()}
        $script:Lbs327EntryReads=0;$script:Lbs327TaskReads=0
        $record=New-LocalSceneRecord -Name 'Gaming Session' -Icon none -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a
        $failure=Get-327Failure $record $storage
        Assert-327 ($failure.SceneName -ceq 'Gaming Session' -and $failure.Blockers.Count -eq 1 -and $failure.Blockers[0].Role -ceq 'Next' -and $failure.Blockers[0].Guid -ceq $a -and $failure.Blockers[0].Reason -ceq 'UsbUnavailable' -and $script:Lbs327EntryReads -eq 0 -and $script:Lbs327TaskReads -eq 0) 'actual fail-closed first target and no evaluation of untested second target'
        $record=New-LocalSceneRecord -Name 'Both roles' -Icon none -DefaultIntent SetTarget -DefaultTarget $a -NextTarget $a
        $failure=Get-327Failure $record $storage
        Assert-327 ($failure.Blockers.Count -eq 2 -and @($failure.Blockers|Where-Object {$_.Guid -ceq $a}).Count -eq 2 -and @($failure.Blockers.Role|Sort-Object -Unique).Count -eq 2) 'same proven blocking GUID identifies both actual roles'
        $script:Lbs327EntryReads=0;$script:Lbs327TaskReads=0
        $record=New-LocalSceneRecord -Name 'Default role' -Icon none -DefaultIntent SetTarget -DefaultTarget $a -NextTarget $b
        $failure=Get-327Failure $record $storage
        Assert-327 ($failure.Blockers.Count -eq 1 -and $failure.Blockers[0].Role -ceq 'Default' -and $failure.Blockers[0].Guid -ceq $a -and $script:Lbs327EntryReads -eq 1 -and $script:Lbs327TaskReads -eq 1) 'actual default blocker after ready next target, same guard call counts'
        $nvme=[pscustomobject]@{Model='Exact observed NVMe';BusType='NVMe'}
        $snapshot=[pscustomobject]@{UsbResolution='None';Disks=@($nvme)}
        $entry=Get-FriendlyBootEntry -Guid $a -RawDescription 'NVMe0' -StorageContext $snapshot
        $script:SceneTargetPresentationCache=@{}
        Update-SceneTargetPresentationCache -Entries @($entry)
        $missing=Get-FriendlyBootEntry -Guid $a -RawDescription 'NVMe0' -StorageContext $storage
        Update-SceneTargetPresentationCache -Entries @($missing)
        Assert-327 ($script:SceneTargetPresentationCache[$a].Drive.Name -ceq 'Exact observed NVMe') 'verified inventory cache retains known model when drive absent'
        $ambiguous=[pscustomobject]@{UsbResolution='None';Disks=@($nvme,$nvme)}
        Update-SceneTargetPresentationCache -Entries @((Get-FriendlyBootEntry -Guid $a -RawDescription 'NVMe0' -StorageContext $ambiguous))
        Assert-327 ($script:SceneTargetPresentationCache[$a].Drive.Status -cne 'Known') 'ambiguous inventory invalidates last-known model'
        Write-Host "LBS327 RESULT TOTAL $script:Lbs327Checks/18"
        if($script:Lbs327Checks -ne 18){throw 'Unexpected LBS327 result total'}
    } finally {
        $script:UiLocale=$oldLocale;$script:CurrentEntries=$oldEntries;$script:EntryAliases=$oldAliases
        $script:SceneTargetPresentationCache=$oldCache
    }
}

# LBS-337: production card consumers and a separately counted raster group.
function Assert-Lbs337([bool]$Value,[string]$Name) {
    if(-not $Value){throw "FAIL LBS337 $Name"}
    $script:Lbs337Checks++;Write-Host "PASS LBS337 $Name"
}

function Test-Lbs337GlyphShape($Bitmap,[Drawing.Color]$Background) {
    # Observe the ring at its outer extrema and both short interior bars.
    # Scan windows instead of individual anti-aliased edge pixels.
    $s=$Bitmap.Height/16.0
    $regions=@(@(6,1,10,4),@(1,6,4,10),@(12,6,15,10),@(6,12,10,15),@(6,5,10,8),@(6,9,10,11))
    foreach($region in $regions){
        $found=$false
        for($y=[int][Math]::Floor($region[1]*$s);$y -lt [int][Math]::Ceiling($region[3]*$s);$y++){
            for($x=[int][Math]::Floor($region[0]*$s);$x -lt [int][Math]::Ceiling($region[2]*$s);$x++){
                $pixel=$Bitmap.GetPixel($x,$y)
                if(([Math]::Abs($pixel.R-$Background.R)+[Math]::Abs($pixel.G-$Background.G)+[Math]::Abs($pixel.B-$Background.B)) -gt 40){$found=$true}
            }
        }
        if(-not $found){return $false}
    }
    # Corners and the ring-to-bar interior gap remain background, not a dot.
    return ($Bitmap.GetPixel(0,0).ToArgb() -eq $Background.ToArgb() -and $Bitmap.GetPixel([int][Math]::Floor(8*$s),[int][Math]::Floor(4*$s)).ToArgb() -eq $Background.ToArgb())
}

# LBS-338: verify real GDI+ material output in both explicit contrast modes.
# Actual card consumers are checked in the existing LBS-337 native fixture.
function Invoke-Lbs338MaterialTests {
    $baseColor=[Drawing.Color]::FromArgb(25,25,25)
    $checks=0
    foreach($scale in @(1.0,2.5)){
        foreach($role in @([LenovoSatinRole]::Card,[LenovoSatinRole]::Tab,[LenovoSatinRole]::Action,[LenovoSatinRole]::Chrome)){
            $width=[int][Math]::Round(80*$scale);$height=[int][Math]::Round(60*$scale)
            $bounds=[Drawing.Rectangle]::new(0,0,$width,$height)
            $bmp=[Drawing.Bitmap]::new($width,$height)
            $g=[Drawing.Graphics]::FromImage($bmp)
            try {
                foreach($hc in @($false,$true)){
                    $surface=if($hc){[Drawing.SystemColors]::Window}else{$baseColor}
                    $brush=[LenovoSatinMaterial]::CreateSurfaceBrush($bounds,$surface,$role,$hc)
                    try {$g.FillRectangle($brush,$bounds)}finally{$brush.Dispose()}
                    $x=[int]($width/2)
                    $top=$bmp.GetPixel($x,1)
                    $bottom=$bmp.GetPixel($x,$height-2)
                    $ok=if($hc){$top.ToArgb() -eq $surface.ToArgb() -and $bottom.ToArgb() -eq $surface.ToArgb()}else{$top.R -gt $bottom.R -and $bottom.ToArgb() -eq $surface.ToArgb()}
                    if(-not $ok){throw "FAIL LBS338 material role=$role scale=$scale highContrast=$hc top=$top bottom=$bottom"}
                    $checks++
                    Write-Host "PASS LBS338 material role=$role scale=$scale highContrast=$hc"
                }
            }finally{$g.Dispose();$bmp.Dispose()}
        }
    }
    # The rounded selector field has the same idle material while an explicit
    # non-satin state remains flat; preserve the parent-colored outside corner.
    # This fixture does not toggle the Windows High Contrast setting.
    if(-not [Windows.Forms.SystemInformation]::HighContrast){
        $fieldChecks=0
        foreach($scale in @(1.0,2.5)){
            $width=[int][Math]::Round(160*$scale);$height=[int][Math]::Round(42*$scale)
            $bounds=[Drawing.Rectangle]::new(0,0,$width,$height)
            $parent=[Drawing.Color]::FromArgb(18,18,18)
            $edge=[Drawing.Color]::FromArgb(80,80,80)
            $bmp=[Drawing.Bitmap]::new($width,$height)
            $g=[Drawing.Graphics]::FromImage($bmp)
            try {
                foreach($satin in @($true,$false)){
                    [LenovoSceneChoiceSurface]::PaintField($g,$bounds,$parent,$baseColor,$edge,[single]$scale,$satin)
                    $x=[int]($width/2);$top=$bmp.GetPixel($x,[int][Math]::Ceiling(3*$scale))
                    $bottom=$bmp.GetPixel($x,$height-[int][Math]::Ceiling(3*$scale))
                    $ok=if($satin){$top.R -gt $bottom.R}else{$top.ToArgb() -eq $baseColor.ToArgb() -and $bottom.ToArgb() -eq $baseColor.ToArgb()}
                    if(-not $ok -or $bmp.GetPixel(0,0).ToArgb() -ne $parent.ToArgb()){throw "FAIL LBS338 rounded field scale=$scale satin=$satin"}
                    $fieldChecks++
                    Write-Host "PASS LBS338 rounded field scale=$scale satin=$satin"
                }
            }finally{$g.Dispose();$bmp.Dispose()}
        }
        if($fieldChecks -ne 4){throw 'Unexpected LBS338 rounded field total'}
        Write-Host "LBS338 ROUNDED FIELD TOTAL $fieldChecks/4"
    }else{Write-Host 'LBS338 ROUNDED FIELD NOT RUN: Windows High Contrast active'}
    Write-Host "LBS338 MATERIAL TOTAL $checks/16"
    if($checks -ne 16){throw 'Unexpected LBS338 material total'}

    # Exercise the actual portable-preferences block factory and shared
    # chrome panel, rather than only painting isolated material brushes.
    $panelChecks=0
    foreach($scale in @(1.0,2.5)){
        $card=New-PreferencesBlock -Controls @() -Card
        $plain=New-PreferencesBlock -Controls @()
        $chrome=[LenovoSatinChromePanel]::new()
        try{
            if(-not ($card -is [LenovoSatinSurfacePanel]) -or $plain -is [LenovoSatinSurfacePanel] -or $card.TabStop -or $plain.TabStop -or $plain.BackColor -ne [Drawing.Color]::Transparent){throw 'FAIL LBS338 passive preference card ownership'}
            foreach($surface in @($card,$chrome)){
                $surface.Size=[Drawing.Size]::new([int](160*$scale),[int](60*$scale))
                $surface.BackColor=$baseColor
                $bmp=[Drawing.Bitmap]::new($surface.Width,$surface.Height)
                try{
                    $surface.DrawToBitmap($bmp,$surface.ClientRectangle)
                    $top=$bmp.GetPixel(10,1);$bottom=$bmp.GetPixel(10,$surface.Height-2)
                    $ok=if([Windows.Forms.SystemInformation]::HighContrast){$top.ToArgb() -eq $baseColor.ToArgb() -and $bottom.ToArgb() -eq $baseColor.ToArgb()}else{$top.R -gt $bottom.R -and $bottom.ToArgb() -eq $baseColor.ToArgb()}
                    if(-not $ok){throw "FAIL LBS338 native surface=$($surface.GetType().Name) scale=$scale"}
                    $panelChecks++
                    Write-Host "PASS LBS338 native surface=$($surface.GetType().Name) scale=$scale"
                }finally{$bmp.Dispose()}
            }
        }finally{$chrome.Dispose();$plain.Dispose();$card.Dispose()}
    }
    Write-Host "LBS338 NATIVE SURFACE TOTAL $panelChecks/4"
    if($panelChecks -ne 4){throw 'Unexpected LBS338 native surface total'}
}

function Invoke-Lbs337CardTests {
    Invoke-Lbs338MaterialTests
    $script:Lbs337Checks=0
    $oldLocale=$script:UiLocale;$oldAliases=$script:EntryAliases
    $a='{aaaaaaaa-1111-1111-1111-111111111111}';$b='{bbbbbbbb-2222-2222-2222-222222222222}'
    try {
        $script:EntryAliases=@{};$script:EntryAliases[$b]=('Long alias '+('W'*80))
        foreach($locale in @('en-US','de-DE')){
            [void](Set-ActiveLocale -Locale $locale)
            foreach($scale in @(1.0,2.5)){
                foreach($span in @(1,2)){
                    $action=if($span -eq 1){'Restart'}else{'Shutdown'}
                    $record=New-LocalSceneRecord -Name ('W'*40) -Icon game -DefaultIntent KeepUnchanged -NextTarget $b -Span $span -PowerAction $action
                    $width=if($span -eq 1){175}else{358}
                    $tile=New-SceneTile -Scene $record -X 0 -Y 0 -Width $width -Scale $scale
                    $editor=New-SceneEditorForm -Operation Edit -Scene $record
                    try{
                        $area=[Drawing.Rectangle]::new(0,0,1100,850)
                        Set-LenovoDialogDpiLayout -Form $editor -Scale $scale -WorkingArea $area
                        Complete-SceneEditorDpiLayout -Form $editor -Scale $scale -WorkingArea $area
                        $draft=$editor.Tag.Preview
                        $names=@('Default','Next','Power')
                        $expected=@((Get-LocalizedString -Key 'Scenes.Default'),(Get-LocalizedString -Key 'Scenes.Next'),$(if($locale -ceq 'de-DE'){'Energieaktion'}else{'Power action'}))
                        $labelNames=@(foreach($name in $names){'SceneEditorPreview'+$name+'Label'})
                        $valueNames=@(foreach($name in $names){'SceneEditorPreview'+$name})
                        $labels=@(foreach($name in $labelNames){$tile.Controls[$name]})
                        $values=@(foreach($name in $valueNames){$tile.Controls[$name]})
                        $glyph=$tile.Controls['SceneEditorPreviewPowerGlyph']
                        $ok=$tile.Size -eq $draft.Size
                        for($i=0;$i -lt 3;$i++){
                            $ok=$ok -and $labels[$i].Text -ceq $expected[$i] -and $labels[$i].AccessibleName -ceq $expected[$i] -and $labels[$i].Font.Equals($labels[0].Font) -and $labels[$i].ForeColor -eq $labels[0].ForeColor -and $values[$i].Font.Equals($values[0].Font) -and $values[$i].ForeColor -eq $values[0].ForeColor -and $labels[$i].Bottom -eq $values[$i].Top -and $labels[$i].Bounds -eq $draft.Controls[$labelNames[$i]].Bounds -and $values[$i].Bounds -eq $draft.Controls[$valueNames[$i]].Bounds
                        }
                        Assert-Lbs337 ($ok -and $labels[1].Top-$values[0].Bottom -eq [int][Math]::Round(4*$scale) -and $labels[2].Top-$values[1].Bottom -eq [int][Math]::Round(4*$scale) -and $glyph.Left -eq $values[0].Left -and $values[2].Left-$values[0].Left -eq [int][Math]::Round([LenovoSceneCardStyle]::ValueTextInsetDesign*$scale)) "$locale $scale span $span equal localized hierarchy, spacing and text slot"
                        Assert-Lbs337 ($values[0].KeepUnchanged -and $values[0].DotAccent.IsEmpty -and $draft.Controls[$valueNames[0]].KeepUnchanged -and -not $values[1].KeepUnchanged -and -not $values[1].DotAccent.IsEmpty -and $values[2].Text -ceq (Get-LocalizedString -Key ('Scenes.Power.'+$action)) -and $values[2].AccessibleName -ceq $values[2].Text -and $glyph.Tag -ceq $action.ToLowerInvariant() -and $tile.Controls['SceneEditorPreviewName'].AccessibleName -ceq $record.name -and $values[1].AccessibleName -ceq $values[1].Text -and $values[1].AutoEllipsis -and $values[1].Text.Contains('Long alias')) "$locale $scale span $span explicit keep, actual category, power and full long accessible text"
                        $buttons=@($tile.Controls | Where-Object {$_ -is [Windows.Forms.Button]})
                        Assert-Lbs337 ($buttons.Count -eq 1 -and $buttons[0].Name -ceq 'SceneExecuteButton' -and $buttons[0].TabStop -and -not $glyph.TabStop -and -not $values[2].TabStop -and $glyph.Cursor -eq [Windows.Forms.Cursors]::Default -and $values[2].Cursor -eq [Windows.Forms.Cursors]::Default -and @($draft.Controls | Where-Object {$_ -is [Windows.Forms.Button] -and $_.Enabled}).Count -eq 0 -and $buttons[0].Top -gt $tile.StatusDividerY -and $buttons[0].Bottom -lt $tile.Height) "$locale $scale span $span sole native action and passive power intent"
                        $bmp=[Drawing.Bitmap]::new($tile.Width,$tile.Height)
                        $keep=[Drawing.Bitmap]::new($values[0].Width,$values[0].Height)
                        $expectedGlyph=[Drawing.Bitmap]::new($values[0].Width,$values[0].Height)
                        try{
                            $tile.DrawToBitmap($bmp,$tile.ClientRectangle)
                            $x=$tile.Width-[int][Math]::Round(12*$scale)
                            $bg=$tile.BackColor
                            $middle=[int][Math]::Round(116*$scale)
                            Assert-Lbs337 ($bmp.GetPixel($x,$tile.DividerY).ToArgb() -ne $bg.ToArgb() -and $bmp.GetPixel($x,$tile.StatusDividerY).ToArgb() -ne $bg.ToArgb() -and $bmp.GetPixel($x,$middle).ToArgb() -eq $bg.ToArgb() -and -not $tile.PSObject.Properties['PowerDividerY']) "$locale $scale span $span actual two separators"
                            if(-not [Windows.Forms.SystemInformation]::HighContrast){
                                $edgeX=$tile.Width-[int][Math]::Round(4*$scale)
                                $topPixel=$bmp.GetPixel($edgeX,[int][Math]::Round(8*$scale))
                                $bodyPixel=$bmp.GetPixel($edgeX,[int][Math]::Round(90*$scale))
                                if($topPixel.R -le $bodyPixel.R -or $bodyPixel.ToArgb() -ne $bg.ToArgb()){
                                    throw "FAIL LBS338 actual card satin gradient locale=$locale scale=$scale span=$span"
                                }
                                Write-Host "PASS LBS338 actual card satin gradient locale=$locale scale=$scale span=$span"
                                # Actual separators and perimeter remain visible,
                                # but their contrast is below the v2.0.3.0 tokens.
                                $divider=$bmp.GetPixel($x,$tile.StatusDividerY)
                                $outer=$bmp.GetPixel(0,[int][Math]::Round($tile.Height/2))
                                $execute=$buttons[0]
                                $actionRaster=[Drawing.Bitmap]::new($execute.Width,$execute.Height)
                                try {
                                    $execute.DrawToBitmap($actionRaster,$execute.ClientRectangle)
                                    $actionEdge=$actionRaster.GetPixel([int][Math]::Round($execute.Width/2),0)
                                    if($divider.R -ne 49 -or $outer.R -le $bg.R -or $outer.R -ge 98 -or $actionEdge.R -le $bg.R -or $actionEdge.R -ge 100){
                                        throw "LBS343 RED quiet contours locale=$locale scale=$scale span=$span divider=$divider outer=$outer execute=$actionEdge"
                                    }
                                    Write-Host "PASS LBS343 quieter contours locale=$locale scale=$scale span=$span divider=$divider outer=$outer execute=$actionEdge"
                                }finally{$actionRaster.Dispose()}
                            }
                            $values[0].DrawToBitmap($keep,$values[0].ClientRectangle)
                            $g=[Drawing.Graphics]::FromImage($expectedGlyph)
                            $slot=[int][Math]::Round([LenovoSceneCardStyle]::ValueGlyphSlotDesign*$scale)
                            try{
                                $g.Clear($bg)
                                [LenovoSceneTargetValueLabel]::DrawKeepUnchanged($g,[Drawing.Rectangle]::new(0,0,$slot,$keep.Height),[Windows.Forms.SystemInformation]::HighContrast)
                            }finally{$g.Dispose()}
                            Assert-Lbs337 ((Test-Lbs325GlyphParity $keep $expectedGlyph ([Drawing.Rectangle]::new(0,0,$slot,$keep.Height))) -and (Test-Lbs337GlyphShape $expectedGlyph $bg)) "$locale $scale span $span actual circled equals raster matches vector renderer"
                        }finally{$bmp.Dispose();$keep.Dispose();$expectedGlyph.Dispose()}
                        $editor.Tag.Default.SelectedIndex=1
                        Assert-Lbs337 (-not $editor.Tag.PreviewDefault.KeepUnchanged -and -not $editor.Tag.PreviewDefault.DotAccent.IsEmpty -and $editor.Tag.Save.Enabled -and $tile.Controls[$valueNames[0]].KeepUnchanged -and $record.defaultIntent -ceq 'KeepUnchanged' -and $null -eq $record.defaultTarget) "$locale $scale span $span draft transition does not mutate saved intent"
                    }finally{$editor.Dispose();$tile.Dispose()}
                }
                $side=[int][Math]::Round(16*$scale)
                foreach($highContrast in @($false,$true)){
                    $bmp=[Drawing.Bitmap]::new($side,$side)
                    try{
                        $g=[Drawing.Graphics]::FromImage($bmp)
                        $bg=if($highContrast){[Drawing.SystemColors]::Window}else{[Drawing.Color]::FromArgb(28,28,28)}
                        try{$g.Clear($bg);[LenovoSceneTargetValueLabel]::DrawKeepUnchanged($g,[Drawing.Rectangle]::new(0,0,$side,$side),$highContrast)}finally{$g.Dispose()}
                        Assert-Lbs337 (Test-Lbs337GlyphShape $bmp $bg) "$locale $scale explicit system-color=$highContrast keep vector geometry"
                    }finally{$bmp.Dispose()}
                }
            }
        }
        Write-Host "LBS337 CARD TOTAL $script:Lbs337Checks/56"
        if($script:Lbs337Checks -ne 56){throw 'Unexpected LBS337 card total'}
    }finally{$script:EntryAliases=$oldAliases;[void](Set-ActiveLocale -Locale $oldLocale)}
}

# Optional comparison probe. Use this same fixture script in two fresh
# Windows PowerShell 5.1 processes against separate, built source trees.
# This measures an isolated native scene popup, not tray-to-screen latency
# or physical firmware activity. The existing stubs forbid hardware actions.
function Invoke-Lbs338PopupBenchmark {
    param([string]$TargetA,[string]$TargetB,[int]$Iterations)
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class Lbs338GuiResourceProbe {
    [DllImport("user32.dll")] public static extern uint GetGuiResources(IntPtr process,uint flags);
}
'@
    $process=[Diagnostics.Process]::GetCurrentProcess()
    try {
        $path=Get-SceneLibraryPath
        $context=Get-SceneLibraryContext -Path $path
        $record=New-LocalSceneRecord -Id '10000000-0000-4000-8000-000000000001' -Name 'Benchmark scene' -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetA
        $context=Complete-SceneLibraryChange -Path $path -Context $context -Operation Create -Record $record
        $record=New-LocalSceneRecord -Id '10000000-0000-4000-8000-000000000002' -Name 'Benchmark wide scene' -Icon work -DefaultIntent SetTarget -DefaultTarget $TargetA -NextTarget $TargetB -Span 2 -PowerAction Shutdown
        $context=Complete-SceneLibraryChange -Path $path -Context $context -Operation Create -Record $record
        if($context.Scenes.Count -ne 2){throw 'Benchmark fixture must contain exactly two scenes'}
        $script:ActiveMainView='BootScenes'
        $samples=New-Object 'System.Collections.Generic.List[object]'
        foreach($locale in @('en-US','de-DE')){
            [void](Set-ActiveLocale -Locale $locale)
            foreach($scale in @(1.0,2.5)){
                # Iteration zero is warm-up; raw measured samples follow.
                for($i=0;$i -le $Iterations;$i++){
                    $gdiBefore=[Lbs338GuiResourceProbe]::GetGuiResources($process.Handle,0)
                    $userBefore=[Lbs338GuiResourceProbe]::GetGuiResources($process.Handle,1)
                    $form=$null;$bitmap=$null
                    try{
                        $clock=[Diagnostics.Stopwatch]::StartNew()
                        $form=New-PopupForm -TargetScale $scale
                        $script:Popup=$form
                        $clock.Stop();$constructMs=$clock.Elapsed.TotalMilliseconds
                        $clock.Restart()
                        $form.Show();[Windows.Forms.Application]::DoEvents()
                        $clock.Stop();$showMs=$clock.Elapsed.TotalMilliseconds
                        $viewport=$form.Controls['PopupRoot'].Controls['SceneLibraryPanel'].Controls['SceneTileViewport']
                        if(-not $form.Visible -or @($viewport.Controls | Where-Object Name -eq 'SceneTile').Count -ne 2){throw 'Benchmark popup did not show the two expected scene tiles'}
                        $bitmap=[Drawing.Bitmap]::new($form.ClientSize.Width,$form.ClientSize.Height)
                        $clock.Restart()
                        $form.DrawToBitmap($bitmap,$form.ClientRectangle)
                        $clock.Stop();$paintMs=$clock.Elapsed.TotalMilliseconds
                        $form.Hide();[Windows.Forms.Application]::DoEvents()
                        $clock.Restart()
                        $form.Show();[Windows.Forms.Application]::DoEvents()
                        $clock.Stop();$reopenMs=$clock.Elapsed.TotalMilliseconds
                        if(-not $form.Visible){throw 'Benchmark popup did not reopen'}
                        $gdiLive=[Lbs338GuiResourceProbe]::GetGuiResources($process.Handle,0)
                        $userLive=[Lbs338GuiResourceProbe]::GetGuiResources($process.Handle,1)
                    }finally{
                        if($bitmap){$bitmap.Dispose()}
                        if($form){$form.Dispose()}
                        $script:Popup=$null
                        [Windows.Forms.Application]::DoEvents()
                    }
                    $gdiAfter=[Lbs338GuiResourceProbe]::GetGuiResources($process.Handle,0)
                    $userAfter=[Lbs338GuiResourceProbe]::GetGuiResources($process.Handle,1)
                    if($i -gt 0){
                        $samples.Add([pscustomobject]@{
                            locale=$locale;designScale=$scale;iteration=$i
                            constructMs=$constructMs;showMs=$showMs;paintMs=$paintMs;reopenMs=$reopenMs
                            gdiBefore=$gdiBefore;gdiLive=$gdiLive;gdiAfterDispose=$gdiAfter
                            userBefore=$userBefore;userLive=$userLive;userAfterDispose=$userAfter
                        })
                    }
                }
            }
        }
        if($samples.Count -ne 4*$Iterations){throw 'Incomplete benchmark sample matrix'}
        $manifest=Get-Content -LiteralPath (Join-Path $root 'bin/version.json') -Raw | ConvertFrom-Json
        $summary=[ordered]@{
            schemaVersion=1;fixture='isolated-native-scene-popup';sourceVersion=$manifest.version
            runtimeSha256=(Get-FileHash -LiteralPath (Join-Path $root 'bin/LenovoBootMenuTray.ps1') -Algorithm SHA256).Hash
            templateSha256=(Get-FileHash -LiteralPath (Join-Path $root 'src/App/LenovoBootSelector.template.ps1') -Algorithm SHA256).Hash
            powershellVersion=$PSVersionTable.PSVersion.ToString();osVersion=[Environment]::OSVersion.VersionString
            highContrast=[Windows.Forms.SystemInformation]::HighContrast
            iterationsPerCase=$Iterations;warmupsPerCase=1;samples=@($samples.ToArray())
        }
        Write-Host ('LBS338_POPUP_BENCHMARK='+($summary | ConvertTo-Json -Depth 6 -Compress))
    }finally{$process.Dispose()}
}

# LBS-310: exercise the actual scene editor paint events and native controls,
# rather than inferring production integration from an isolated radio fixture.
function Get-Lbs310EditorBitmap($Form,$FocusTarget,$Surface,[bool]$Focused) {
    [Windows.Forms.Application]::DoEvents()
    if(-not $Form.Visible -or -not $Form.ContainsFocus -or -not $Surface.Visible -or $FocusTarget.Focused -ne $Focused){
        throw "LBS310 invalid editor focus acquisition: $($FocusTarget.Name) expected=$Focused"
    }
    $size=$Surface.Size;$handle=$Surface.Handle
    $bmp=[Drawing.Bitmap]::new($size.Width,$size.Height)
    try{
        $Surface.Refresh()
        $Surface.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$size.Width,$size.Height))
        if($Surface.Size -ne $size -or $Surface.Handle -ne $handle -or $FocusTarget.Focused -ne $Focused -or -not $Form.ContainsFocus){throw 'LBS310 editor capture invalidated'}
        return $bmp
    }catch{$bmp.Dispose();throw}
}
function Test-Lbs310EditorCue($Form,$Target,$Surface,$Sink,[Drawing.Color]$Ink,[double]$Scale) {
    [void]$Sink.Focus()
    $idle=Get-Lbs310EditorBitmap $Form $Target $Surface $false
    try {
        [void]$Target.Focus()
        $focused=Get-Lbs310EditorBitmap $Form $Target $Surface $true
        try {
            if($Target -is [LenovoSceneFocusRadioButton]){
                $hits=@(0,0,0,0);$outer=0
                $cx=($focused.Width-1)/2.0;$cy=($focused.Height-1)/2.0
                $radius=[Math]::Min($focused.Width,$focused.Height)/2.0-[Math]::Round(3*$Scale)-0.5
                for($y=1;$y -lt $focused.Height-1;$y++){
                    for($x=1;$x -lt $focused.Width-1;$x++){
                        $p=$focused.GetPixel($x,$y);$q=$idle.GetPixel($x,$y)
                        if([Math]::Abs([int]$p.R-$Ink.R) -le 8 -and [Math]::Abs([int]$p.G-$Ink.G) -le 8 -and [Math]::Abs([int]$p.B-$Ink.B) -le 8 -and ($p.G-$q.G) -ge 35){
                            $distance=[Math]::Sqrt(($x-$cx)*($x-$cx)+($y-$cy)*($y-$cy))
                            if([Math]::Abs($distance-$radius) -le [Math]::Max(2,2*$Scale)){
                                $hits[2*[int]($y -gt $cy)+[int]($x -gt $cx)]++
                            }else{$outer++}
                        }
                    }
                }
                Write-Host "LBS310 EDITOR RASTER $($Target.Name) scale=$Scale circle=$($hits -join ',') outside=$outer"
                return (($hits|Measure-Object -Minimum).Minimum -gt 0 -and $outer -eq 0)
            }
            $rates=@()
            foreach($bottom in @($false,$true)){
                $best=0.0;$left=[int]($focused.Width*0.2);$right=[int]($focused.Width*0.8)
                for($offset=1;$offset -le [Math]::Min([int]($focused.Height/4),[int](9*$Scale));$offset++){
                    $y=if($bottom){$focused.Height-1-$offset}else{$offset};$count=0
                    for($x=$left;$x -lt $right;$x++){
                        $p=$focused.GetPixel($x,$y);$q=$idle.GetPixel($x,$y)
                        if([Math]::Abs([int]$p.R-$Ink.R) -le 8 -and [Math]::Abs([int]$p.G-$Ink.G) -le 8 -and [Math]::Abs([int]$p.B-$Ink.B) -le 8 -and ($p.G-$q.G) -ge 35){$count++}
                    }
                    $best=[Math]::Max($best,$count/[double]($right-$left))
                }
                $rates+=@($best)
            }
            Write-Host "LBS310 EDITOR RASTER $($Target.Name) scale=$Scale top=$($rates[0]) bottom=$($rates[1])"
            if($Target -is [Windows.Forms.TextBox]){return ($rates[0] -le 0.05 -and $rates[1] -ge 0.9)}
            return ($rates[0] -ge 0.9 -and $rates[1] -ge 0.9)
        }finally{$focused.Dispose()}
    }finally{$idle.Dispose()}
}
function Get-Lbs355CuePixelCount($Bitmap) {
    $count=0
    for($y=0;$y -lt $Bitmap.Height;$y++){
        for($x=0;$x -lt $Bitmap.Width;$x++){
            $p=$Bitmap.GetPixel($x,$y)
            if($p.R -ge 210 -and $p.G -ge 212 -and $p.B -ge 215 -and $p.B -gt $p.R){$count++}
        }
    }
    return $count
}
function Send-Lbs355EditorInput($Control,[int]$Message,[int]$Value=0) {
    if(-not [Lbs286OwnerProbe]::PostMessage($Control.Handle,$Message,[IntPtr]$Value,[IntPtr]65537)){throw 'Cannot post editor test input'}
    [Windows.Forms.Application]::DoEvents()
}
function Invoke-Lbs355EditorModalityTests($TargetGuid){
    $checks=0;$oldLocale=$script:UiLocale
    $before=Get-SceneLibraryContext (Get-SceneLibraryPath)
    [LenovoFocusInk]::InstallInputModality()
    try {
        foreach($locale in @('de-DE','en-US')){
            [void](Set-ActiveLocale -Locale $locale -Persist)
            foreach($scale in @(1.0,2.5)){
                $record=New-LocalSceneRecord -Name 'Gaming' -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetGuid -PowerAction Restart
                $form=New-SceneEditorForm -Operation Edit -Scene $record
                try {
                    $area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
                    Set-LenovoDialogDpiLayout -Form $form -Scale $scale -WorkingArea $area
                    Complete-SceneEditorDpiLayout -Form $form -Scale $scale -WorkingArea $area
                    $form.StartPosition='Manual';$form.Location=[Drawing.Point]::new($area.Left+4,$area.Top+4)
                    [LenovoFocusInk]::NotePointerInput()
                    $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
                    # The editor's initial focus is intentionally not forced to Cancel.
                    # Confirm native focus and existing cancellation, not a new Tab policy.
                    if(-not $form.ContainsFocus -or $form.CancelButton.DialogResult -ne [Windows.Forms.DialogResult]::Cancel -or [LenovoFocusInk]::KeyboardCueVisible($true)){throw 'LBS355 pointer-open editor focus, cancellation or cue policy failed'}
                    $checks++
                    $name=$form.Tag.Name;$symbol=Get-UiControl $form 'SceneSymbol-game';$selector=$form.Tag.Default
                    foreach($target in @($name,$symbol,$selector)){
                        $surface=if($target -eq $name){$name.Parent}else{$target}
                        [void]$target.Focus()
                        Send-Lbs355EditorInput $target 0x100 0x7B
                        $kbd=Get-Lbs310EditorBitmap $form $target $surface $true
                        try{
                            Send-Lbs355EditorInput $target 0x20A
                            $ptr=Get-Lbs310EditorBitmap $form $target $surface $true
                            try {
                                if([LenovoFocusInk]::KeyboardCueVisible($true) -or (Get-Lbs355CuePixelCount $kbd) -le (Get-Lbs355CuePixelCount $ptr)){throw "LBS355 $locale/$scale $($target.Name) pointer cue suppression failed"}
                                $checks++
                                Send-Lbs355EditorInput $target 0x100 0x7B
                                $again=Get-Lbs310EditorBitmap $form $target $surface $true
                                try{
                                    if(-not [LenovoFocusInk]::KeyboardCueVisible($false) -or (Get-Lbs355CuePixelCount $again) -le (Get-Lbs355CuePixelCount $ptr)){throw "LBS355 $locale/$scale $($target.Name) first-key raster restoration failed"}
                                    $checks++
                                }finally{$again.Dispose()}
                            }finally{$ptr.Dispose()}
                        }finally{$kbd.Dispose()}
                    }
                    [void]$name.Focus();$name.Select(1,3)
                    [LenovoFocusInk]::NotePointerInput()
                    $name.Parent.Refresh()
                    Send-Lbs355EditorInput $name 0x100 0x7B
                    if(-not $name.Focused -or $name.Text -cne 'Gaming' -or $name.SelectionStart -ne 1 -or $name.SelectionLength -ne 3){throw 'LBS355 native edit selection/caret changed'}
                    $checks++
                    [LenovoFocusInk]::NotePointerInput()
                    [void]$selector.Focus();$selector.OpenChoices();[Windows.Forms.Application]::DoEvents()
                    $choice=@($selector.ChoiceButtons|Where-Object Focused)
                    if(-not $selector.DropDownVisible -or $choice.Count -ne 1 -or [LenovoFocusInk]::KeyboardCueVisible($true) -or @($selector.ChoiceButtons|Where-Object {$_.Height -ne [int][Math]::Round(42*$scale)}).Count -ne 0){throw 'LBS355 dropdown did not retain pointer modality and original row height'}
                    $checks++
                    Send-Lbs355EditorInput $choice[0] 0x100 0x7B
                    if(-not $choice[0].Focused -or -not [LenovoFocusInk]::KeyboardCueVisible($false)){throw 'LBS355 dropdown first key did not restore cue'}
                    $checks++
                    $selector.CloseChoices($true);[Windows.Forms.Application]::DoEvents()
                    if(-not $selector.Focused -or -not [LenovoFocusInk]::KeyboardCueVisible($false) -or $selector.SelectedIndex -ne 0){throw 'LBS355 dropdown restoration changed focus or selection'}
                    $checks++
                    if(-not $symbol.Checked -or (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -cne $before.Token){throw 'LBS355 modality changed stored scene'}
                    $checks++
                    Write-Host "PASS LBS355 actual editor $locale/$scale"
                }finally{$form.Close();$form.Dispose()}
            }
        }
    }finally{
        [LenovoFocusInk]::RemoveInputModality()
        [void](Set-ActiveLocale -Locale $oldLocale -Persist)
    }
    Write-Host "LBS355 EDITOR MODALITY TOTAL $checks/48"
    if($checks -ne 48){throw "Unexpected LBS355 editor count $checks"}
}

function Invoke-Lbs355OwnerModalityTests($TargetGuid) {
    $oldPopup=$script:Popup
    $oldLocale=$script:UiLocale
    $checks=0
    $owner=$null
    [LenovoFocusInk]::InstallInputModality()
    try {
        foreach($locale in @('de-DE','en-US')){
            [void](Set-ActiveLocale -Locale $locale -Persist)
            $owner=New-PopupForm -TargetScale 1
            $script:Popup=$owner
            $owner.Show();$owner.Activate();[Windows.Forms.Application]::DoEvents()
            $trigger=Get-UiControl $owner 'SceneFirstButton'
            if(-not $trigger -or -not $trigger.CanFocus){throw 'LBS355 owner trigger unavailable'}
            $before=Get-SceneLibraryContext (Get-SceneLibraryPath)
            foreach($pointer in @($true,$false)){
                [void]$trigger.Focus()
                if($pointer){[LenovoFocusInk]::NotePointerInput()}else{Send-Lbs355EditorInput $trigger 0x100 0x7B}
                $script:Lbs355ModalPointer=$pointer
                Invoke-ModalAction $trigger {
                    param($editor)
                    if($editor.Name -cne 'SceneEditor' -or -not $editor.Tag.Name.Focused -or -not $editor.ContainsFocus -or [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle)){throw 'LBS355 real modal entry/owner focus invalid'}
                    if([LenovoFocusInk]::KeyboardCueVisible($true) -eq $script:Lbs355ModalPointer){throw 'LBS355 modality changed on real modal entry'}
                    $script:Lbs355ModalEntryPassed=$true
                    Send-Lbs355EditorInput $editor.Tag.Name 0x100 0x7B
                    if(-not $editor.Tag.Name.Focused -or -not [LenovoFocusInk]::KeyboardCueVisible($false)){throw 'LBS355 key did not resume on real modal name field'}
                    $editor.CancelButton.PerformClick()
                }
                [Windows.Forms.Application]::DoEvents()
                if(-not $script:Lbs355ModalEntryPassed){throw 'LBS355 modal not reached'}
                $checks++
                if($script:ActiveAuxiliaryPopup -or $script:ActiveOwnedDialog -or -not [Lbs286OwnerProbe]::IsWindowEnabled($owner.Handle) -or -not [LenovoFocusInk]::KeyboardCueVisible($false)){throw 'LBS355 modal close lost keyboard modality or native owner'}
                $checks++
                if((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -cne $before.Token){throw 'LBS355 canceled editor wrote library'}
                $checks++
                $script:Lbs355ModalEntryPassed=$false
            }
            $owner.Close();$owner.Dispose();$owner=$null
        }
    }finally{
        if($owner){$owner.Close();$owner.Dispose()}
        $script:Popup=$oldPopup
        [LenovoFocusInk]::RemoveInputModality()
        [void](Set-ActiveLocale -Locale $oldLocale -Persist)
    }
    Write-Host "LBS355 OWNER MODALITY TOTAL $checks/12"
    if($checks -ne 12){throw "Unexpected LBS355 owner total $checks"}
}

function Invoke-Lbs310EditorFocusTests($TargetGuid){
    if([Windows.Forms.SystemInformation]::HighContrast){throw 'LBS310 editor raster requires normal contrast'}
    $checks=0;$savedCursor=[Windows.Forms.Cursor]::Position;$oldLocale=$script:UiLocale
    $before=Get-SceneLibraryContext (Get-SceneLibraryPath)
    try{
        foreach($locale in @('de-DE','en-US')){
            [void](Set-ActiveLocale -Locale $locale -Persist)
            foreach($scale in @(1.0,2.5)){
                $record=New-LocalSceneRecord -Name 'Gaming' -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetGuid -PowerAction Restart
                $form=New-SceneEditorForm -Operation Edit -Scene $record
                try{
                    $area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
                    Set-LenovoDialogDpiLayout -Form $form -Scale $scale -WorkingArea $area
                    Complete-SceneEditorDpiLayout -Form $form -Scale $scale -WorkingArea $area
                    $form.StartPosition='Manual';$form.Location=[Drawing.Point]::new($area.Left+4,$area.Top+4)
                    $form.Show();$form.Activate();[Windows.Forms.Application]::DoEvents()
                    [Windows.Forms.Cursor]::Position=[Drawing.Point]::new($area.Right-5,$area.Bottom-5)
                    [Windows.Forms.Application]::DoEvents()
                    $name=$form.Tag.Name;$symbol=Get-UiControl $form 'SceneSymbol-game';$selector=$form.Tag.Default
                    $neutral=[LenovoFocusInk]::Ink([LenovoFocusRole]::Neutral)
                    $selected=[LenovoFocusInk]::Ink([LenovoFocusRole]::Selected)
                    if(-not (Test-Lbs310EditorCue $form $name $name.Parent $symbol $neutral $scale)){throw "LBS310 $locale/$scale actual name field focus raster"}
                    $checks++;Write-Host "PASS LBS310 $locale/$scale actual name field cue"
                    $name.Select(1,3)
                    if(-not (Test-Lbs310EditorCue $form $symbol $symbol $name $selected $scale)){throw "LBS310 $locale/$scale actual selected symbol focus raster"}
                    $checks++;Write-Host "PASS LBS310 $locale/$scale actual symbol cue"
                    if(-not (Test-Lbs310EditorCue $form $selector $selector $name $neutral $scale)){throw "LBS310 $locale/$scale actual selector focus raster"}
                    $checks++;Write-Host "PASS LBS310 $locale/$scale actual selector cue"
                    if($name.Text -cne 'Gaming' -or $name.SelectionStart -ne 1 -or $name.SelectionLength -ne 3 -or -not $symbol.Checked -or $selector.SelectedIndex -ne 0 -or -not $name.AccessibleName -or -not $symbol.AccessibleName -or $selector.AccessibleRole -ne [Windows.Forms.AccessibleRole]::ComboBox -or (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -cne $before.Token){
                        throw "LBS310 $locale/$scale focus changed editor state or accessible ownership"
                    }
                    $checks++;Write-Host "PASS LBS310 $locale/$scale native caret/selection and draft state"
                }finally{$form.Close();$form.Dispose()}
            }
        }
    }finally{[Windows.Forms.Cursor]::Position=$savedCursor;[void](Set-ActiveLocale -Locale $oldLocale -Persist)}
    Write-Host "LBS310 EDITOR TOTAL $checks/16"
    if($checks -ne 16){throw 'Unexpected LBS310 editor total'}
}

# LBS-304: curated theme raster, native selector and local draft ownership.
function Test-Lbs304NearColor([Drawing.Color]$Actual,[Drawing.Color]$Expected,[int]$Tolerance=6) {
    return ([Math]::Abs($Actual.R-$Expected.R) -le $Tolerance -and [Math]::Abs($Actual.G-$Expected.G) -le $Tolerance -and [Math]::Abs($Actual.B-$Expected.B) -le $Tolerance)
}
function Get-Lbs304ActionSample($Button,[double]$Scale) {
    $bmp=[Drawing.Bitmap]::new($Button.Width,$Button.Height)
    try{
        $Button.DrawToBitmap($bmp,$Button.ClientRectangle)
        return $bmp.GetPixel([Math]::Max(4,[int][Math]::Round(8*$Scale)),[Math]::Max(3,$Button.Height-[int][Math]::Round(4*$Scale)))
    }finally{$bmp.Dispose()}
}
function Invoke-Lbs304ThemeTests($TargetGuid){
    $start=$script:checks;$oldLocale=$script:UiLocale
    $before=Get-SceneLibraryContext (Get-SceneLibraryPath)
    try{
        $ids=@('graphite-grey','acid-green','ocean-blue','copper-amber','arctic-cyan','titanium-silver','midnight-indigo','bordeaux')
        $palette=@{
            'acid-green'=@('#1C2417','#303D20','#495C2A','#3B492E','#35432B','#8FFE09')
            'ocean-blue'=@('#142333','#1C354B','#255675','#30465A','#2B4053','#59B8FF')
            'copper-amber'=@('#2B2119','#403024','#65482D','#514031','#45362A','#FFBB68')
            'arctic-cyan'=@('#142729','#203D41','#315B63','#395357','#304448','#6EE7F0')
            'titanium-silver'=@('#26292D','#373D44','#505962','#535C65','#42484F','#D4DFEB')
            'midnight-indigo'=@('#191E36','#282F51','#3C4779','#3C4666','#333D59','#95A9FF')
            'bordeaux'=@('#2B181F','#41252F','#623644','#573540','#493039','#F296B1')
        }
        $hc=[Windows.Forms.SystemInformation]::HighContrast
        foreach($locale in @('de-DE','en-US')){
            [void](Set-ActiveLocale -Locale $locale)
            foreach($scale in @(1.0,2.5)){
                foreach($span in @(1,2)){
                    $record=New-LocalSceneRecord -Name 'Theme fixture' -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetGuid -Span $span
                    $editor=New-SceneEditorForm -Operation Edit -Scene $record
                    try{
                        $area=[Drawing.Rectangle]::new(0,0,1800,2000)
                        Set-LenovoDialogDpiLayout -Form $editor -Scale $scale -WorkingArea $area
                        Complete-SceneEditorDpiLayout -Form $editor -Scale $scale -WorkingArea $area
                        if($span -eq 1){
                            if(-not $editor.Tag.PSObject.Properties['ThemeRow']){throw 'FAIL LBS304 inline theme row missing'}
                            $row=$editor.Tag.ThemeRow
                            $options=@($editor.Tag.ThemeOptions)
                            $fits=$options.Count -eq 8 -and $row.Top -gt $editor.Tag.ThemeLabel.Top
                            for($k=0;$k -lt $options.Count;$k++){
                                $fits=$fits -and $options[$k].Parent -eq $row -and $row.ClientRectangle.Contains($options[$k].Bounds) -and $options[$k].Top -eq 0
                                if($k -gt 0){$fits=$fits -and $options[$k-1].Right -le $options[$k].Left}
                            }
                            Assert-Ui ($fits -and $row.Bottom -lt $editor.Tag.Default.Top -and $editor.Tag.ThemeValue.Text -ceq (Get-SceneThemeName 'graphite-grey')) "LBS304 $locale/$scale eight inline swatches fit without overlap"
                        }
                        $draft=$editor.Tag.Preview
                        $width=if($span -eq 1){175}else{358}
                        $original=[Drawing.Bitmap]::new($draft.Width,$draft.Height)
                        try{
                            $draft.DrawToBitmap($original,$draft.ClientRectangle)
                            foreach($id in $ids){
                                $custom=New-LocalSceneRecord -Name $record.name -Icon $record.icon -DefaultIntent KeepUnchanged -NextTarget $TargetGuid -Span $span -Id $record.id -ThemeId $id
                                $editor.Tag.ThemeId=$id
                                Update-SceneEditorPreview -Form $editor
                                $tile=New-SceneTile -Scene $custom -X 0 -Y 0 -Width $width -Scale $scale
                                $manage=New-SceneTile -Scene $custom -X 0 -Y 0 -Width $width -Scale $scale -Management
                                try{
                                    $theme=$tile.ThemeMaterial
                                    $base=if($hc){[Drawing.SystemColors]::Window}elseif($id -ceq 'graphite-grey'){$script:ColorSurface}else{[Drawing.ColorTranslator]::FromHtml($palette[$id][0])}
                                    $dirty=$id -cne 'graphite-grey'
                                    Assert-Ui ($tile.Size -eq $draft.Size -and $tile.Size -eq $manage.Size -and $tile.BackColor.ToArgb() -eq $base.ToArgb() -and $draft.BackColor.ToArgb() -eq $base.ToArgb() -and $manage.BackColor.ToArgb() -eq $base.ToArgb() -and $editor.Tag.ValidatedRecord.themeId -ceq $id -and $editor.Tag.ValidatedRecord.nextTarget -ceq $TargetGuid -and $editor.Tag.IsDirty -eq $dirty -and $editor.Tag.Save.Enabled -eq $dirty) "LBS304 $locale/$scale span=$span $id saved/draft/management parity"
                                    $bmp=[Drawing.Bitmap]::new($tile.Width,$tile.Height)
                                    try{
                                        $tile.DrawToBitmap($bmp,$tile.ClientRectangle)
                                        $x=$tile.Width-[int][Math]::Round(4*$scale)
                                        $top=$bmp.GetPixel($x,[int][Math]::Round(8*$scale))
                                        $bottom=$bmp.GetPixel($x,[int][Math]::Round(90*$scale))
                                        $paletteOk=$true;$inkOk=$true
                                        if($id -ceq 'graphite-grey'){$paletteOk=$null -eq $theme -and $null -eq $draft.ThemeMaterial -and $null -eq $manage.ThemeMaterial}
                                        else{
                                            $colors=@($theme.Base,$theme.HeaderMiddle,$theme.HeaderTop,$theme.Contour,$theme.Divider,$theme.Symbol)
                                            for($k=0;$k -lt 6;$k++){if($colors[$k].ToArgb() -ne [Drawing.ColorTranslator]::FromHtml($palette[$id][$k]).ToArgb()){$paletteOk=$false}}
                                            if(-not $hc){
                                                $inkOk=[LenovoSceneThemeMaterial]::Contrast($tile.Controls['SceneEditorPreviewName'].ForeColor,$theme.HeaderTop) -ge 4.5 -and [LenovoSceneThemeMaterial]::Contrast($tile.Controls['SceneEditorPreviewNext'].ForeColor,$theme.Base) -ge 4.5 -and [LenovoSceneThemeMaterial]::Contrast($theme.Secondary,$theme.Base) -ge 4.5
                                            }
                                        }
                                        $gradient=$hc -or ($top.R -gt $bottom.R -or $top.G -gt $bottom.G -or $top.B -gt $bottom.B)
                                        Assert-Ui ($bottom.ToArgb() -eq $base.ToArgb() -and $gradient -and $paletteOk -and $inkOk -and $tile.Controls['SceneEditorPreviewNext'].DotAccent.ToArgb() -eq $draft.Controls['SceneEditorPreviewNext'].DotAccent.ToArgb()) "LBS304 $locale/$scale span=$span $id actual Satin raster, palette, contrast and semantic category"
                                    }finally{$bmp.Dispose()}
                                    $execute=$tile.Controls['SceneExecuteButton']
                                    $edit=$manage.Controls['SceneAction-Edit']
                                    $actionOk=$execute.Enabled -and $edit.Enabled -and -not $draft.Controls['SceneAction-Edit'].Enabled
                                    if($theme -and -not $hc){
                                        $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
                                        $enter=$execute.GetType().GetMethod('OnMouseEnter',$flags)
                                        $leave=$execute.GetType().GetMethod('OnMouseLeave',$flags)
                                        $pressedField=$execute.GetType().GetField('pressed',$flags)
                                        $idle=Get-Lbs304ActionSample $execute $scale
                                        [void]$enter.Invoke($execute,@([EventArgs]::Empty))
                                        $hover=Get-Lbs304ActionSample $execute $scale
                                        $pressedField.SetValue($execute,$true)
                                        $pressed=Get-Lbs304ActionSample $execute $scale
                                        $pressedField.SetValue($execute,$false)
                                        [void]$leave.Invoke($execute,@([EventArgs]::Empty))
                                        $execute.Enabled=$false
                                        $disabled=Get-Lbs304ActionSample $execute $scale
                                        $actionOk=$actionOk -and (Test-Lbs304NearColor $idle $theme.ActionBase 12) -and (Test-Lbs304NearColor $hover $theme.HoverBase 12) -and (Test-Lbs304NearColor $pressed $theme.Pressed 6) -and (Test-Lbs304NearColor $disabled $theme.DisabledSurface 6) -and [LenovoSceneThemeMaterial]::Contrast($theme.Primary,$theme.HoverTop) -ge 4.5 -and [LenovoSceneThemeMaterial]::Contrast($theme.DisabledInk,$theme.DisabledSurface) -ge 3 -and $edit.BackColor.ToArgb() -eq $theme.ActionBase.ToArgb()
                                    }
                                    if(-not $hc){
                                        $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
                                        foreach($action in @($manage.Controls['SceneAction-Edit'],$manage.Controls['SceneAction-Duplicate'],$manage.Controls['SceneAction-Delete'])){
                                            $enter=$action.GetType().GetMethod('OnMouseEnter',$flags)
                                            $leave=$action.GetType().GetMethod('OnMouseLeave',$flags)
                                            [void]$enter.Invoke($action,@([EventArgs]::Empty))
                                            $raster=[Drawing.Bitmap]::new($action.Width,$action.Height)
                                            try{
                                                $action.DrawToBitmap($raster,$action.ClientRectangle)
                                                # Corners remain the card material; the contour crosses the top centre.
                                                $corner=$raster.GetPixel(0,0)
                                                $centerX=[int][Math]::Floor($action.Width/2)
                                                $edge=if($theme -and $action.Name -cne 'SceneAction-Delete'){$theme.HoverBorder}else{[LenovoInteractionPalette]::Hover}
                                                $match=$false
                                                for($y=0;$y -le [Math]::Max(3,[int][Math]::Round(3*$scale));$y++){
                                                    if(Test-Lbs304NearColor ($raster.GetPixel($centerX,$y)) $edge 90){$match=$true}
                                                }
                                                $actionOk=$actionOk -and $corner.ToArgb() -eq $manage.BackColor.ToArgb() -and $match
                                            }finally{$raster.Dispose();[void]$leave.Invoke($action,@([EventArgs]::Empty))}
                                        }
                                    }
                                    Assert-Ui $actionOk "LBS304 $locale/$scale span=$span $id native action material, circular hover and state admission"
                                }finally{$tile.Dispose();$manage.Dispose()}
                            }
                            $editor.Tag.ThemeId='graphite-grey'
                            Update-SceneEditorPreview -Form $editor
                            Assert-Ui (-not $editor.Tag.IsDirty -and -not $editor.Tag.Save.Enabled -and $editor.Tag.ValidatedRecord.themeId -ceq 'graphite-grey' -and $null -eq $draft.ThemeMaterial) "LBS304 $locale/$scale span=$span reset is exact no-op"
                            $restored=[Drawing.Bitmap]::new($draft.Width,$draft.Height)
                            try{
                                $draft.DrawToBitmap($restored,$draft.ClientRectangle)
                                Assert-Ui (Test-Lbs325GlyphParity $restored $original $draft.ClientRectangle) "LBS304 $locale/$scale span=$span Graphite original raster restored"
                            }finally{$restored.Dispose()}
                        }finally{$original.Dispose()}
                    }finally{$editor.Dispose()}
                }
            }
            $record=New-LocalSceneRecord -Name 'Native theme' -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetGuid
            $editor=New-SceneEditorForm -Operation Edit -Scene $record
            try{
                $area=[Windows.Forms.Screen]::PrimaryScreen.WorkingArea
                Set-LenovoDialogDpiLayout -Form $editor -Scale 1 -WorkingArea $area
                Complete-SceneEditorDpiLayout -Form $editor -Scale 1 -WorkingArea $area
                $editor.Tag.Scale=1
                $editor.StartPosition=[Windows.Forms.FormStartPosition]::Manual
                $editor.Location=[Drawing.Point]::new(($area.Right-$editor.Width),$area.Top)
                $editor.Show();[Windows.Forms.Application]::DoEvents()
                $oldBounds=$editor.Bounds;$oldPreview=$editor.Tag.Preview.Bounds
                $options=@($editor.Tag.ThemeOptions)
                Assert-Ui ($editor.Tag.ThemeRow.Visible -and [Lbs286OwnerProbe]::IsWindowEnabled($editor.Handle) -and $editor.Bounds -eq $oldBounds -and $editor.Tag.Preview.Bounds -eq $oldPreview -and -not $editor.Tag.Save.Enabled -and $editor.OwnedForms.Count -eq 0) "LBS304 $locale inline selector no auxiliary window"
                Assert-Ui ((@($options|ForEach-Object Tag) -join ',') -ceq ($ids -join ',') -and @($options|Where-Object Checked).Count -eq 1 -and $options[0].Checked) "LBS304 $locale exactly eight ordered exclusive theme options"
                foreach($id in $ids){
                    $option=Get-UiControl $editor ('SceneThemeOption-'+$id)
                    $option.PerformClick()
                    [Windows.Forms.Application]::DoEvents()
                    Assert-Ui ($option.Checked -and @($options|Where-Object Checked).Count -eq 1 -and $editor.Tag.ThemeId -ceq $id -and $editor.Tag.ValidatedRecord.themeId -ceq $id -and $editor.Tag.Save.Enabled -eq ($id -cne 'graphite-grey') -and $option.AccessibleName -ceq (Get-SceneThemeName $id) -and $editor.Tag.ThemeValue.Text -ceq $option.AccessibleName) "LBS304 $locale $id native selected/live draft"
                }
                Assert-Ui (@($editor.Tag.ThemeRow.Controls|Where-Object {$_ -isnot [LenovoSceneThemeOption]}).Count -eq 0 -and $editor.OwnedForms.Count -eq 0) "LBS304 $locale no popup or arbitrary color controls"
                $editor.Activate()
                [void]$options[7].Focus()
                [Windows.Forms.Application]::DoEvents()
                Send-Lbs355EditorInput $options[7] 0x100 0x25
                [Windows.Forms.Application]::DoEvents()
                Assert-Ui ($editor.Tag.ThemeId -ceq 'midnight-indigo' -and $options[6].Checked -and $options[6].Focused -and $editor.Tag.Save.Enabled -and $editor.Bounds -eq $oldBounds -and $editor.Tag.Preview.Bounds -eq $oldPreview) "LBS304 $locale native arrow selection enables Save without reflow"
                (Get-UiControl $editor 'SceneThemeOption-ocean-blue').PerformClick()
                Assert-Ui ($editor.Tag.ThemeId -ceq 'ocean-blue' -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before.Token) "LBS304 $locale draft does not persist"
                (Get-UiControl $editor 'SceneThemeOption-graphite-grey').PerformClick()
                Assert-Ui ($editor.Tag.ThemeId -ceq 'graphite-grey' -and -not $editor.Tag.Save.Enabled -and -not $editor.Tag.IsDirty -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before.Token) "LBS304 $locale Graphite selection restores exact no-op"
                (Get-UiControl $editor 'SceneThemeOption-copper-amber').PerformClick()
                $editor.Tag.Save.PerformClick()
                $result=$editor.Tag.Result
                $path=Join-Path $script:SettingsDir 'lbs304-isolated-theme.json'
                try{
                    $context=Complete-SceneLibraryChange -Path $path -Context (Get-SceneLibraryContext $path) -Operation Create -Record $result
                    $loaded=Get-SceneLibraryContext $path
                    Assert-Ui ($result.themeId -ceq 'copper-amber' -and $loaded.Scenes[0].themeId -ceq 'copper-amber' -and $loaded.Scenes[0].id -ceq $record.id -and $loaded.Token -ceq $context.Token -and $loaded.Scenes[0].nextTarget -ceq $TargetGuid -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before.Token) "LBS304 $locale real Save returns exact record and local service persists only isolated theme"
                    $duplicate=New-SceneEditorForm -Operation Duplicate -Scene $loaded.Scenes[0]
                    try{
                        $inherits=$duplicate.Tag.ThemeId -ceq 'copper-amber' -and $duplicate.Tag.ValidatedRecord.themeId -ceq 'copper-amber' -and $duplicate.Tag.ValidatedRecord.id -cne $record.id -and $duplicate.Tag.ValidatedRecord.nextTarget -ceq $TargetGuid -and @($duplicate.Tag.ThemeOptions|Where-Object Checked)[0].Tag -ceq 'copper-amber'
                        $duplicate.Show();[Windows.Forms.Application]::DoEvents()
                        (Get-UiControl $duplicate 'SceneThemeOption-bordeaux').PerformClick()
                        $duplicate.CancelButton.PerformClick()
                        Assert-Ui ($inherits -and $duplicate.Tag.ThemeId -ceq 'bordeaux' -and $null -eq $duplicate.Tag.Result -and (Get-SceneLibraryContext $path).Token -ceq $loaded.Token) "LBS304 $locale duplicate inherits independent identity and Cancel discards theme draft"
                    }finally{$duplicate.Dispose()}
                }finally{if([IO.File]::Exists($path)){[IO.File]::Delete($path)}}
            }finally{$editor.Close();$editor.Dispose()}
        }
    }finally{[void](Set-ActiveLocale -Locale $oldLocale)}
    $count=$script:checks-$start
    Write-Host "LBS304 THEME TOTAL $count/244"
    if($count -ne 244){throw 'Unexpected LBS304 theme total'}
}

# LBS-351: actual shared native deletion composition, cached identities,
# passive glyphs and synthetic DPI/work-area qualification.
# LBS-364: actual editor arrangement and shared passive Restart raster
# across the curated theme catalog, both spans and both DPI scales.
function Test-Lbs364GlyphRaster($Glyph) {
    $bmp=[Drawing.Bitmap]::new($Glyph.Width,$Glyph.Height)
    try{
        $Glyph.DrawToBitmap($bmp,$Glyph.ClientRectangle)
        $ink=$Glyph.ForeColor;$count=0
        $minX=$bmp.Width;$maxX=-1;$minY=$bmp.Height;$maxY=-1
        for($y=0;$y -lt $bmp.Height;$y++){for($x=0;$x -lt $bmp.Width;$x++){
            $c=$bmp.GetPixel($x,$y)
            if(([Math]::Abs($c.R-$ink.R)+[Math]::Abs($c.G-$ink.G)+[Math]::Abs($c.B-$ink.B)) -le 150){
                $count++;$minX=[Math]::Min($minX,$x);$maxX=[Math]::Max($maxX,$x);$minY=[Math]::Min($minY,$y);$maxY=[Math]::Max($maxY,$y)
            }
        }}
        return ($count -ge 3 -and $maxX-$minX -ge $bmp.Width*0.25 -and $maxY-$minY -ge $bmp.Height*0.25 -and $minX -gt 0 -and $minY -gt 0 -and $maxX -lt $bmp.Width-1 -and $maxY -lt $bmp.Height-1)
    }finally{$bmp.Dispose()}
}

# Render the real selector paint owner for isolated state probes. Native
# keyboard/pointer event admission and focus are covered by existing tests.
function Test-Lbs364SelectorStateRaster($Selector) {
    $method=$Selector.GetType().GetMethod('PaintChoice',[Reflection.BindingFlags]'Instance,NonPublic')
    $bitmap=[Drawing.Bitmap]::new($Selector.Width,$Selector.Height)
    $g=[Drawing.Graphics]::FromImage($bitmap)
    try{
        $hc=[Windows.Forms.SystemInformation]::HighContrast
        $samples=@()
        $index=$Selector.SelectedIndex
        $states=@(
            @(-1,$false,$false,$true),
            @($index,$false,$false,$true),
            @($index,$true,$false,$true),
            @($index,$true,$true,$true),
            @($index,$false,$false,$false)
        )
        foreach($state in $states){
            $method.Invoke($Selector,@($g,$Selector.ClientRectangle,[int]$state[0],$false,[bool]$state[1],$false,[bool]$state[2],[bool]$state[3])) | Out-Null
            $samples+=,$bitmap.GetPixel([int][Math]::Round($Selector.Height*7/36.0),[int]($Selector.Height/2))
        }
        $expected=if($hc){@([Drawing.SystemColors]::Window,[Drawing.SystemColors]::Highlight,[Drawing.SystemColors]::Highlight,[Drawing.SystemColors]::Highlight,[Drawing.SystemColors]::Control)}else{@($Selector.BackColor,[Drawing.Color]::FromArgb(50,50,50),[Drawing.Color]::FromArgb(58,58,58),[Drawing.Color]::FromArgb(65,65,65),$Selector.BackColor)}
        for($i=0;$i -lt 5;$i++){if($samples[$i].ToArgb() -ne $expected[$i].ToArgb()){return $false}}
        return ($Selector.SelectedIndex -eq $index)
    }finally{$g.Dispose();$bitmap.Dispose()}
}

# LBS-364 Hotfix: the arrowhead must be an actual part of the shared
# native vector, not just a small arc that passes a generic bounding test.
function Test-Lbs364HotfixRestartArrow([double]$Scale) {
    $size=[int][Math]::Round(48*$Scale)
    $bmp=[Drawing.Bitmap]::new($size,$size)
    $g=[Drawing.Graphics]::FromImage($bmp)
    $pen=[Drawing.Pen]::new([Drawing.Color]::White,[single](1.7*$size/24.0))
    try {
        $g.Clear([Drawing.Color]::Black)
        $g.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $pen.StartCap=[Drawing.Drawing2D.LineCap]::Round;$pen.EndCap=$pen.StartCap
        $pen.LineJoin=[Drawing.Drawing2D.LineJoin]::Round
        [LenovoScenePowerGlyph]::DrawRestart($g,$pen,[single]$size)
        foreach($xy in @(@(20.2,4),@(17,8.2),@(3,12),@(12,21))){
            $pixel=$bmp.GetPixel([int][Math]::Round($xy[0]*$size/24.0),[int][Math]::Round($xy[1]*$size/24.0))
            if($pixel.R -lt 180){return $false}
        }
        return $true
    }finally{$pen.Dispose();$g.Dispose();$bmp.Dispose()}
}

# LBS-364 polishing: compare the real shared management painter in static
# draft and saved states, while native draft controls remain disabled.
function Test-Lbs364IllustratedManagementRaster($Draft,$Saved) {
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $provider=[LenovoSceneThemeMaterial]::ManagementPaintProvider
    foreach($op in @('Edit','Duplicate','Delete')){
        $a=$Draft.Controls['SceneAction-'+$op];$b=$Saved.Controls['SceneAction-'+$op]
        if($a.Enabled -or $a.TabStop -or -not [LenovoSceneThemeMaterial]::IsIllustratedManagementAction($a) -or [LenovoSceneThemeMaterial]::IsIllustratedManagementAction($b)){return $false}
        if($hc){continue}
        $hover=$op -cne 'Duplicate'
        $aa=[Drawing.Bitmap]::new($a.Width,$a.Height);$bb=[Drawing.Bitmap]::new($b.Width,$b.Height)
        $ga=[Drawing.Graphics]::FromImage($aa);$gb=[Drawing.Graphics]::FromImage($bb)
        $ea=[Windows.Forms.PaintEventArgs]::new($ga,$a.ClientRectangle);$eb=[Windows.Forms.PaintEventArgs]::new($gb,$b.ClientRectangle)
        try {
            $paintA=$provider.Invoke($a,$ea,$false,$false);$paintB=$provider.Invoke($b,$eb,$hover,$false)
            if(-not $paintA){return $false}
            $x=[int][Math]::Floor($a.Width/2);$y=[int][Math]::Floor($a.Height/2)
            if(-not $paintB){
                if($hover -or $Saved.ThemeMaterial -or $aa.GetPixel($x,$y).ToArgb() -ne $Draft.BackColor.ToArgb()){return $false}
            }else{
                foreach($xy in @(@(0,0),@($x,1),@($x,$y),@(1,$y),@($x,($a.Height-2)))){
                    if($aa.GetPixel($xy[0],$xy[1]).ToArgb() -ne $bb.GetPixel($xy[0],$xy[1]).ToArgb()){return $false}
                }
            }
        }finally{$ea.Dispose();$eb.Dispose();$ga.Dispose();$gb.Dispose();$aa.Dispose();$bb.Dispose()}
    }
    return $true
}

# Measure the two compact closed-field text slots with the actual GDI
# renderer/fonts at both synthetic DPI scales; popup rows are checked in
# the existing real native dropdown and modality cases.
function Test-Lbs364CompactTextFit($Selector,[double]$Scale) {
    $bmp=[Drawing.Bitmap]::new($Selector.Width,$Selector.Height)
    $bmp.SetResolution([single](96*$Scale),[single](96*$Scale))
    $g=[Drawing.Graphics]::FromImage($bmp)
    try{
        $m=$Selector.GetCompactTextMetrics($g)
        $fits=$m.Length -eq 8 -and $m[0] -gt 0 -and $m[1] -gt 0 -and $m[2] -ge $m[0] -and $m[3] -ge $m[1] -and $m[4] -ge 1 -and $m[5] -ge $m[4]+$m[2] -and $m[5]+$m[3] -le $Selector.Height-1 -and $m[6] -ge 80 -and $m[7] -ge 80
        Write-Host ("LBS364 compact text {0} DPI={1} field={2} measured/title-subtitle={3}/{4} slots={5}/{6} top={7}/{8} points-x10={9}/{10} fits={11}" -f $Selector.Name,$Scale,$Selector.Height,$m[0],$m[1],$m[2],$m[3],$m[4],$m[5],$m[6],$m[7],$fits)
        return $fits
    }finally{$g.Dispose();$bmp.Dispose()}
}

# LBS-364 final polish: the perimeter and native checked state own
# selection. Inspect only the former checkmark regions, not the glyph,
# theme dot, perimeter, label or independent keyboard focus cue.
function Test-Lbs364NoSelectionMark($Control,[string]$Kind) {
    if($null -eq $Control -or -not ($Control -is [Windows.Forms.RadioButton]) -or [string]::IsNullOrEmpty($Control.AccessibleName)){return $false}
    if([Windows.Forms.SystemInformation]::HighContrast){return $true}
    $bmp=[Drawing.Bitmap]::new($Control.Width,$Control.Height)
    try{
        $Control.DrawToBitmap($bmp,$Control.ClientRectangle)
        $scale=if($Kind -ceq 'theme'){$Control.Height/34.0}else{$Control.Height/32.0}
        switch($Kind){
            'symbol' {$left=[int][Math]::Ceiling($Control.Width-11*$scale);$right=[int][Math]::Floor($Control.Width-3*$scale);$top=[int][Math]::Ceiling(3*$scale);$bottom=[int][Math]::Floor(10*$scale)}
            'theme' {$left=[int][Math]::Ceiling($Control.Width/2.0-7*$scale);$right=[int][Math]::Floor($Control.Width/2.0+7*$scale);$top=[int][Math]::Ceiling($Control.Height/2.0-7*$scale);$bottom=[int][Math]::Floor($Control.Height/2.0+7*$scale)}
            'power' {$left=[int][Math]::Ceiling($Control.Width-21*$scale);$right=[int][Math]::Floor($Control.Width-6*$scale);$top=[int][Math]::Ceiling(8*$scale);$bottom=[int][Math]::Floor($Control.Height-8*$scale)}
            default {return $false}
        }
        $ink=[LenovoInteractionPalette]::Hover
        $count=0
        for($y=$top;$y -lt $bottom;$y++){for($x=$left;$x -lt $right;$x++){
            $c=$bmp.GetPixel($x,$y)
            if([Math]::Abs($c.R-$ink.R) -le 12 -and [Math]::Abs($c.G-$ink.G) -le 12 -and [Math]::Abs($c.B-$ink.B) -le 12){$count++}
        }}
        if($count -ne 0){Write-Host "LBS364 unexpected selection-mark ink $($Control.Name): $count pixels"}
        return ($count -eq 0)
    }finally{$bmp.Dispose()}
}

function Test-Lbs364SelectionSurfaces($State) {
    $symbols=@($State.Symbols|Where-Object Checked);$themes=@($State.ThemeOptions|Where-Object Checked);$powers=@($State.PowerButtons|Where-Object Checked)
    if($symbols.Count -ne 1 -or $themes.Count -ne 1 -or $powers.Count -ne 1){return $false}
    $edge=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::Highlight}else{$script:ColorAccent}
    return ($symbols[0].FlatAppearance.BorderSize -eq 1 -and $symbols[0].FlatAppearance.BorderColor -eq $edge -and $powers[0].FlatAppearance.BorderColor -eq $edge -and
        (Test-Lbs364NoSelectionMark $symbols[0] 'symbol') -and (Test-Lbs364NoSelectionMark $themes[0] 'theme') -and (Test-Lbs364NoSelectionMark $powers[0] 'power'))
}

function Invoke-Lbs364EditorTests($TargetGuid) {
    $oldLocale=Get-ActiveLocale
    $before=(Get-SceneLibraryContext (Get-SceneLibraryPath)).Token
    try{
        foreach($locale in @('en-US','de-DE')){
            [void](Set-ActiveLocale -Locale $locale)
            foreach($scale in @(1.0,2.5)){
                foreach($span in @(1,2)){
                    $record=New-LocalSceneRecord -Name 'Editor fixture' -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetGuid -PowerAction Restart -Span $span
                    $editor=New-SceneEditorForm -Operation Edit -Scene $record
                    try{
                        $area=if($scale -eq 1){[Drawing.Rectangle]::new(0,0,1100,850)}else{[Drawing.Rectangle]::new(0,0,1100,1100)}
                        Set-LenovoDialogDpiLayout -Form $editor -Scale $scale -WorkingArea $area
                        Complete-SceneEditorDpiLayout -Form $editor -Scale $scale -WorkingArea $area
                        $st=$editor.Tag;$case="$locale/$scale span=$span"
                        $labels=@($st.Counter,$st.SelectedLabel,$st.ThemeValue)
                        $aligned=@($labels|Where-Object {$_.Right -ne $st.Counter.Right -or $_.TextAlign -ne [Drawing.ContentAlignment]::MiddleRight -or -not $_.Font.Equals($st.Counter.Font) -or $_.ForeColor -ne $st.Counter.ForeColor}).Count -eq 0
                        Assert-Ui ($aligned -and $st.SelectedLabel.Top -eq (Get-UiControl $editor 'SceneEditorSymbolLabel').Top -and $st.ThemeValue.Top -eq $st.ThemeLabel.Top -and $st.SelectedLabel.Text -ceq (Get-LocalizedString -Key 'Scenes.Icon.game') -and $st.ThemeLabel.Text -ceq (Get-LocalizedString -Key 'Scenes.Theme.Label') -and $st.ThemeValue.Text -ceq (Get-SceneThemeName 'graphite-grey')) "LBS364 $case aligned secondary metadata"
                        $divider=Get-UiControl $editor 'SceneEditorBehaviorDivider'
                        $footer=Get-UiControl $editor 'SceneEditorFooter'
                        Assert-Ui ($area.Contains($editor.Bounds) -and $divider.Top -gt $st.ThemeRow.Bottom -and $st.Default.Top -gt $divider.Bottom -and $st.Preview.Bottom -lt $footer.Top -and $st.PreviewStatus.Parent -eq $footer -and $st.PreviewStatus.Bottom -le $st.Save.Top -and $st.Save.Bottom -le $footer.Height -and ($scale -eq 1 -or ($st.Root.AutoScroll -and $st.Root.AutoScrollMinSize.Width -eq 975 -and $st.Root.AutoScrollMinSize.Height -eq 1983))) "LBS364 $case compact layout and footer status"
                        $defaultFit=Test-Lbs364CompactTextFit $st.Default $scale;$nextFit=Test-Lbs364CompactTextFit $st.Next $scale
                        Write-Host "LBS364 $case selector diagnostics default=$($st.Default.Height)/$($st.Default.FieldDesignHeight) next=$($st.Next.Height)/$($st.Next.FieldDesignHeight) theme=$($st.ThemeRow.Height) fits=$defaultFit/$nextFit fontEqual=$($st.Default.TitleFont.Equals($st.Next.TitleFont))"
                        Assert-Ui ($st.Default.Height -eq [int][Math]::Round(36*$scale) -and $st.Next.Height -eq $st.Default.Height -and $st.Default.FieldDesignHeight -eq 36 -and $st.Next.FieldDesignHeight -eq 36 -and $st.ThemeRow.Height -eq [int][Math]::Round(34*$scale) -and $defaultFit -and $nextFit -and $st.Default.TitleFont.Equals($st.Next.TitleFont) -and $st.Default.SelectedSurface -eq [Drawing.Color]::FromArgb(50,50,50) -and $st.Next.SelectedSurface -eq $st.Default.SelectedSurface -and (Get-UiControl $editor 'SceneEditorPowerLabel').Text -ceq (Get-LocalizedString -Key 'Scenes.Card.PowerLabel') -and $st.DefaultHint.Text -ceq (Get-LocalizedString -Key 'Scenes.EditorDefaultHint') -and (Get-UiControl $editor 'SceneEditorNextHint').Text -ceq (Get-LocalizedString -Key 'Scenes.EditorNextHint')) "LBS364 $case neutral target hierarchy and independent intent wording"
                        Assert-Ui ((Test-Lbs364SelectorStateRaster $st.Default) -and (Test-Lbs364SelectorStateRaster $st.Next)) "LBS364 $case actual selector painter neutral idle selected hover pressed and disabled surfaces"
                        Assert-Ui ($null -eq (Get-UiControl $editor 'SceneEditorOptional') -and [string]::IsNullOrEmpty($st.Symbols[0].Parent.AccessibleDescription) -and @($st.Symbols|Where-Object Checked).Count -eq 1 -and @($st.ThemeOptions).Count -eq 8 -and $st.PreviewStatus.StatusKind -ceq 'unchanged' -and -not $st.Save.Enabled -and $st.PreviewStatus.AccessibleName -ceq $st.PreviewStatus.Text -and (Test-Lbs364SelectionSurfaces $st)) "LBS364 $case exclusive selection surfaces without decorative marks and unchanged accessible state"
                        $previewLine=Get-UiControl $editor 'SceneEditorPreviewDivider'
                        $footerLine=Get-UiControl $editor 'SceneEditorFooterDivider'
                        $headerLine=Get-UiControl $editor 'SceneEditorHeaderAccent'
                        $expectedInk=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::ControlText}else{$script:ColorAccent}
                        $lineFit=$true
                        foreach($line in @($divider,$previewLine,$footerLine,$headerLine)){
                            $lineFit=$lineFit -and $null -ne $line -and $line.BackColor -eq $expectedInk -and $line.Height -ge [Math]::Floor($scale) -and $line.Height -le [Math]::Ceiling($scale) -and -not $line.TabStop
                        }
                        Assert-Ui ($lineFit -and $divider.Left -eq $previewLine.Left -and $divider.Width -eq $footerLine.Width -and $headerLine.Width -eq $headerLine.Parent.Width -and $headerLine.Bottom -eq $headerLine.Parent.Height -and $previewLine.Top -gt (Get-UiControl $editor 'SceneEditorPowerHint').Bottom -and $footerLine.Top -gt $st.Preview.Bottom -and $footer.Top -ge $footerLine.Bottom) "LBS364H $case three thin Lenovo section lines and horizontal header accent"
                        $nameField=$st.Name.Parent;$defaultLabel=Get-UiControl $editor 'SceneEditorDefaultLabel';$nextLabel=Get-UiControl $editor 'SceneEditorNextLabel';$nextHint=Get-UiControl $editor 'SceneEditorNextHint';$powerLabel=Get-UiControl $editor 'SceneEditorPowerLabel';$powerRow=$st.PowerButtons[0].Parent
                        $gaps=@(($st.Default.Top-$defaultLabel.Bottom),($st.DefaultHint.Top-$st.Default.Bottom),($nextLabel.Top-$st.DefaultHint.Bottom),($st.Next.Top-$nextLabel.Bottom),($nextHint.Top-$st.Next.Bottom),($powerLabel.Top-$nextHint.Bottom),($powerRow.Top-$powerLabel.Bottom),($st.Save.Top-$st.PreviewStatus.Bottom),($footer.Height-$st.Save.Bottom))
                        Assert-Ui (@($gaps|Where-Object {$_ -lt [Math]::Floor(3*$scale)}).Count -eq 0 -and $nextLabel.Top-$st.DefaultHint.Bottom -ge [Math]::Floor(8*$scale) -and $powerLabel.Top-$nextHint.Bottom -ge [Math]::Floor(12*$scale) -and $powerLabel.Top-$nextHint.Bottom -le [Math]::Ceiling(14*$scale) -and $st.Save.Top-$st.PreviewStatus.Bottom -ge [Math]::Floor(8*$scale) -and $st.PreviewStatus.Top -ge [Math]::Floor(7*$scale) -and $footer.Height-$st.Save.Bottom -ge [Math]::Floor(8*$scale) -and $st.PreviewStatus.TextAlign -eq [Drawing.ContentAlignment]::MiddleLeft -and $st.PreviewStatus.Left -eq $st.Save.Parent.Controls['SceneEditorCancel'].Left -and $nameField.Bottom -lt (Get-UiControl $editor 'SceneEditorSymbolLabel').Top) "LBS364H $case measured helper and footer breathing room"
                        Assert-Ui (@($st.PowerButtons|Where-Object {$_.Font.Bold -or -not $_.Font.Equals($st.Next.TitleFont)}).Count -eq 0 -and (Test-Lbs364HotfixRestartArrow $scale)) "LBS364H $case regular power typography and recognizable shared arrowhead"
                        (Get-UiControl $editor 'SceneSymbol-none').Checked=$true
                        $noneOk=$st.SelectedIcon -ceq 'none' -and $st.SelectedLabel.Text -ceq (Get-LocalizedString -Key 'Scenes.Icon.none') -and $st.PreviewGlyph.Tag -ceq 'none' -and -not $st.PreviewGlyph.Visible -and $st.PreviewTitle.Left -eq [int][Math]::Round(8*$scale) -and @($st.Symbols|Where-Object Checked).Count -eq 1 -and $st.Save.Enabled
                        (Get-UiControl $editor 'SceneSymbol-game').Checked=$true
                        Assert-Ui ($noneOk -and $st.SelectedIcon -ceq 'game' -and $st.PreviewGlyph.Tag -ceq 'game' -and $st.PreviewTitle.Left -eq [int][Math]::Round(34*$scale) -and @($st.Symbols|Where-Object Checked).Count -eq 1 -and -not $st.Save.Enabled -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) "LBS364H $case no-symbol selection accurately projects and reverts without persistence"
                        $st.Name.Text='Changed';$dirty=$st.Save.Enabled -and $st.PreviewStatus.StatusKind -ceq 'dirty'
                        $st.Name.Text='';$invalid=-not $st.Save.Enabled
                        $st.Name.Text=$record.name
                        Assert-Ui ($dirty -and $invalid -and -not $st.Save.Enabled -and $st.PreviewStatus.StatusKind -ceq 'unchanged' -and $editor.CancelButton.DialogResult -eq [Windows.Forms.DialogResult]::Cancel -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) "LBS364 $case dirty invalid reverted edits remain transactional"
                        foreach($id in @(Get-SceneThemeIdsCore)){
                            $custom=New-LocalSceneRecord -Name $record.name -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetGuid -PowerAction Restart -Span $span -Id $record.id -ThemeId $id
                            $st.ThemeId=$id;Update-SceneEditorPreview -Form $editor
                            $tile=New-SceneTile -Scene $custom -X 0 -Y 0 -Width $(if($span -eq 1){175}else{358}) -Scale $scale -Management
                            try{
                                $dg=$st.PreviewPowerGlyph;$sg=$tile.Controls['SceneEditorPreviewPowerGlyph']
                                Assert-Ui ($dg.Tag -ceq 'restart' -and $sg.Tag -ceq 'restart' -and $dg.Size -eq $sg.Size -and $dg.ForeColor -eq $sg.ForeColor -and (Test-Lbs364GlyphRaster $dg) -and (Test-Lbs364GlyphRaster $sg)) "LBS364 $case $id bounded shared native Restart raster"
                                $passive=$true
                                foreach($op in @('Edit','Duplicate','Delete')){
                                    $a=$st.Preview.Controls['SceneAction-'+$op];$b=$tile.Controls['SceneAction-'+$op]
                                    $passive=$passive -and -not $a.Enabled -and -not $a.TabStop -and $a.Bounds -eq $b.Bounds -and $a.AccessibleDescription -ceq (Get-LocalizedString -Key 'Scenes.EditorPreviewActionUnavailable') -and $b.Enabled
                                }
                                Assert-Ui ($passive -and $st.ThemeValue.Text -ceq (Get-SceneThemeName $id) -and $st.Preview.Size -eq $tile.Size -and (Test-Lbs364IllustratedManagementRaster $st.Preview $tile) -and (Test-Lbs364NoSelectionMark (@($st.ThemeOptions|Where-Object Checked)[0]) 'theme')) "LBS364 $case $id illustrative noninteractive preview retains card geometry and shared action surfaces"
                            }finally{$tile.Dispose()}
                        }
                    }finally{$editor.Dispose()}
                }
            }
        }
    }finally{[void](Set-ActiveLocale -Locale $oldLocale)}
}

function Invoke-Lbs351DeletionTests($TargetA,$TargetB) {
    $oldLocale=Get-ActiveLocale;$oldAliases=$script:EntryAliases
    $missing='{cccccccc-3333-3333-3333-333333333333}'
    $name='A&B'+('W'*37)
    try {
        $script:EntryAliases=@{};$script:EntryAliases[$TargetB]='Long target '+('W'*80)
        $records=@(
            (New-LocalSceneRecord -Name $name -Icon game -DefaultIntent KeepUnchanged -NextTarget $TargetB -PowerAction Restart),
            (New-LocalSceneRecord -Name $name -Icon work -DefaultIntent SetTarget -DefaultTarget $TargetA -NextTarget $missing -PowerAction Shutdown)
        )
        foreach($locale in @('en-US','de-DE')){
            [void](Set-ActiveLocale -Locale $locale)
            foreach($scale in @(1.0,2.5)){
                foreach($record in $records){
                    $form=New-SceneDeletionConfirmationForm -Scene $record
                    try {
                        $area=if($scale -eq 1){[Drawing.Rectangle]::new(0,0,1100,850)}else{[Drawing.Rectangle]::new(0,0,900,600)}
                        Set-LenovoDialogDpiLayout -Form $form -Scale $scale -WorkingArea $area
                        $shell=(Get-UiControl $form 'SceneDeletionRoot').Tag
                        $question=Get-UiControl $form 'SceneDeletionQuestion'
                        $default=(Get-UiControl $form 'SceneDeletionDefault').Tag
                        $next=(Get-UiControl $form 'SceneDeletionNext').Tag
                        $power=(Get-UiControl $form 'SceneDeletionPower').Tag
                        $detail=Get-UiControl $form 'SceneDeletionDetail'
                        $cancel=Get-UiControl $form 'SceneDeletionCancel';$delete=Get-UiControl $form 'SceneDeletionDelete'
                        $keep=$record.defaultIntent -ceq 'KeepUnchanged'
                        $expectedDefault=if($keep){Get-LocalizedString -Key 'Scenes.EditorKeepDefault'}else{Get-SceneTargetText -Guid $TargetA}
                        $expectedNext=if($keep){Get-SceneTargetText -Guid $TargetB}else{Get-LocalizedString -Key 'Scenes.TargetNotListed'}
                        $expectedInk=if($keep){Get-SceneTargetAccent -Guid $TargetB}else{$script:ColorWarning}
                        $case="$locale $scale $($record.powerAction)"
                        Assert-Ui ($form.FormBorderStyle -eq [Windows.Forms.FormBorderStyle]::None -and $shell.Kind -ceq 'LenovoRegularDialog' -and $shell.Header -is [LenovoSatinChromePanel] -and $shell.Footer -is [LenovoSatinChromePanel] -and $shell.Glyph -is [LenovoStatusIcon] -and $form.Text -ceq (Get-LocalizedString -Key 'Scenes.DeleteTitle')) "LBS351 $case shared Satin chrome and warning"
                        $visible=@($form.Text,$question.Text,$question.AccessibleName,$default.Value.Text,$default.Value.AccessibleDescription,$next.Value.Text,$next.Value.AccessibleDescription,$power.Value.Text,$power.Value.AccessibleDescription,$detail.Text) -join ' '
                        Assert-Ui ($question.Text -ceq (Get-LocalizedString -Key 'Scenes.DeleteConfirm' -Values @{Name=$name}) -and $question.AccessibleName -ceq $question.Text -and -not $question.UseMnemonic -and -not $visible.Contains($record.id)) "LBS351 $case complete same-name identity without internal ID"
                        Assert-Ui ($default.Caption.Text -ceq (Get-LocalizedString -Key 'Scenes.Default') -and $default.Value.Text -ceq $expectedDefault -and $default.Value.AccessibleDescription -ceq $expectedDefault -and $default.Glyph.Tag.Kind -ceq $(if($keep){'KeepUnchanged'}else{'Target'}) -and $(if($keep){$default.Glyph.Tag.Accent.IsEmpty}else{$default.Glyph.Tag.Accent -eq (Get-SceneTargetAccent -Guid $TargetA)})) "LBS351 $case exact independent default intent"
                        Assert-Ui ($next.Caption.Text -ceq (Get-LocalizedString -Key 'Scenes.Next') -and $next.Value.Text -ceq $expectedNext -and $next.Value.AccessibleDescription -ceq $expectedNext -and $next.Glyph.Tag.Kind -ceq 'Target' -and $next.Glyph.Tag.Accent -eq $expectedInk) "LBS351 $case exact cached or unresolved next target"
                        Assert-Ui ($power.Caption.Text -ceq (Get-LocalizedString -Key 'Scenes.Power.Label') -and $power.Value.Text -ceq (Get-LocalizedString -Key ('Scenes.Power.'+$record.powerAction)) -and $power.Glyph.Tag.Kind -ceq $record.powerAction -and $detail.Text -ceq (Get-LocalizedString -Key 'Scenes.DeleteDetail')) "LBS351 $case saved power and explicit no-effects wording"
                        Assert-Ui ([object]::ReferenceEquals($form.CancelButton,$cancel) -and [object]::ReferenceEquals($form.AcceptButton,$cancel) -and $cancel.DialogResult -eq [Windows.Forms.DialogResult]::Cancel -and $delete.DialogResult -eq [Windows.Forms.DialogResult]::OK -and $shell.Close.DialogResult -eq [Windows.Forms.DialogResult]::Cancel -and $cancel -is [LenovoActionButton] -and $delete -is [LenovoActionButton]) "LBS351 $case safe default, close and explicit delete"
                        $fit=$area.Contains($form.Bounds) -and $shell.Header.Bottom -eq $shell.Viewport.Top -and $shell.Viewport.Bottom -eq $shell.Footer.Top -and $shell.Footer.Bottom -eq $form.ClientSize.Height
                        foreach($block in @($default,$next,$power)){
                            $fit=$fit -and -not $block.Glyph.TabStop -and $block.Glyph.Right -lt $block.Value.Left -and $block.Caption.Bottom -lt $block.Value.Top -and $block.Value.Right -le $block.Value.Parent.Width -and $block.Value.Bottom -le $block.Value.Parent.Height -and -not $block.Value.AutoEllipsis
                        }
                        Assert-Ui ($fit -and ($scale -eq 1 -or $shell.Scroll.Maximum -gt 0)) "LBS351 $case measured wrapping, passive glyphs and constrained scrolling"
                    } finally {$form.Dispose()}
                }
            }
        }
    } finally {$script:EntryAliases=$oldAliases;[void](Set-ActiveLocale -Locale $oldLocale)}
}

if($Lbs327Only){Invoke-Lbs327ResultTests;return}

$dir=Join-Path ([IO.Path]::GetTempPath()) ('lbs286-ui-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    $script:SettingsDir=$dir;$script:SettingsPath=Join-Path $dir 'settings.json'
    $script:LegacySessionRestoreRegistryPath='';$script:LegacySessionRestoreValueName=''
    Load-AppSettings
    $a='{aaaaaaaa-1111-1111-1111-111111111111}';$b='{bbbbbbbb-2222-2222-2222-222222222222}'
    $script:CurrentEntries=@([pscustomobject]@{Guid=$a;Title='Windows';Subtitle=(Get-LocalizedString -Key 'Boot.UsbChecking');Symbol=[string][char]0x25CF;Accent=$script:ColorBlue},[pscustomobject]@{Guid=$b;Title='Linux';Subtitle='Linux inventory';Symbol=[string][char]0x25CF;Accent=$script:ColorCyan})
    $script:EntryOrder=@($b,$a)
    $script:HiddenEntryGuids=@($b)
    if($Lbs338BenchmarkOnly){Invoke-Lbs338PopupBenchmark -TargetA $a -TargetB $b -Iterations $BenchmarkIterations;return}
    if($Lbs310Only){Invoke-Lbs310EditorFocusTests $b;return}
    if($Lbs355Only){Invoke-Lbs355EditorModalityTests $b;Invoke-Lbs355OwnerModalityTests $b;return}
    if($Lbs337Only){Invoke-Lbs337CardTests;return}
    if($Lbs304Only){Invoke-Lbs304ThemeTests $b;return}
    if($Lbs364Only){
        Invoke-Lbs364EditorTests $b
        Write-Host "LBS364 EDITOR TOTAL $script:checks/208"
        if($script:checks -ne 208){throw 'Unexpected LBS364 focused total'}
        return
    }
    if($Lbs351Only){
        Invoke-Lbs351DeletionTests $a $b
        Write-Host "LBS351 DELETION TOTAL $script:checks/56"
        if($script:checks -ne 56){throw 'Unexpected LBS351 focused total'}
        return
    }
    if(-not $Lbs325Only){Invoke-Lbs351DeletionTests $a $b}
    if(-not $Lbs325Only){Invoke-Lbs364EditorTests $b}
    if(-not $Lbs325Only){Invoke-Lbs304ThemeTests $b}
    if(-not $Lbs325Only){Invoke-Lbs310EditorFocusTests $b}
    if(-not $Lbs325Only){Invoke-Lbs337CardTests}
    Invoke-Lbs325InputTests
    $script:Popup=New-PopupForm -TargetScale 1
    $script:Popup.Show();[Windows.Forms.Application]::DoEvents()
    $rootPanel=$script:Popup.Controls['PopupRoot'];$panel=$rootPanel.Controls['SceneLibraryPanel']
    $tabs=$rootPanel.Controls['MainViewTabs'];$viewport=$panel.Controls['SceneTileViewport']
    Invoke-Lbs325NavigationTests $script:Popup $tabs
    if($Lbs325Only){return}
    Assert-Ui ($tabs.Visible -and $panel.Visible -and $tabs.Controls.Count -eq 2) 'Actual popup shows two peer tabs and default scene view'
    Assert-Ui (-not $rootPanel.Controls['EntryList'].Visible -and -not $rootPanel.Controls['RestartPanel'].Visible) 'Scene view does not expose manual execution controls'
    Assert-Ui ($rootPanel.Controls['SettingsPanel'].Visible -and -not $rootPanel.Controls['DefaultPanel'].Visible -and -not $rootPanel.Controls['ConfigSectionPanel'].Visible -and $rootPanel.Controls['FooterPanel'].Visible) 'UX30-31 scene view removes redundant configuration rows'
    $settingsRow=$rootPanel.Controls['SettingsPanel']
    Assert-Ui ($viewport.Height -eq 480 -and $panel.Bottom -eq $settingsRow.Top -and $settingsRow.Top -eq 610 -and $rootPanel.Controls['SettingsDivider'].Top -eq 648 -and $settingsRow.Bottom -lt $rootPanel.Controls['FooterPanel'].Top) 'UX30 expanded grid uses former settings and restart area without overlapping footer'
    Assert-Ui ($settingsRow.AccessibleName -ceq (Get-LocalizedString -Key 'Scenes.SettingsNavigation') -and $settingsRow.Controls['MoreSettingsButton'].Text -ceq $settingsRow.AccessibleName -and $settingsRow.Controls['MoreSettingsButton'].Left -eq 40) 'UX31 single localized settings row reserves gear position'
    $settingsBitmap=[Drawing.Bitmap]::new($settingsRow.Width,$settingsRow.Height)
    try {
        $settingsRow.DrawToBitmap($settingsBitmap,[Drawing.Rectangle]::new(0,0,$settingsBitmap.Width,$settingsBitmap.Height))
        $gearInk=0
        for($y=10;$y -lt 28;$y++){for($x=14;$x -lt 34;$x++){
            $pixel=$settingsBitmap.GetPixel($x,$y)
            if($pixel.ToArgb() -ne $settingsBitmap.GetPixel(6,19).ToArgb()){$gearInk++}
        }}
        Assert-Ui ($gearInk -gt 12) 'UX31 actual settings raster contains vector gear'
    } finally {$settingsBitmap.Dispose()}
    $sceneTab=$tabs.Controls['MainView-BootScenes'];$targetTab=$tabs.Controls['MainView-BootTargets']
    Assert-Ui ($sceneTab -is [LenovoSceneNavigationTab] -and $targetTab -is [LenovoSceneNavigationTab] -and $sceneTab.IsSceneTab -and -not $targetTab.IsSceneTab -and $sceneTab.Width -eq $targetTab.Width -and $sceneTab.Right -eq $targetTab.Left -and $sceneTab.FlatAppearance.BorderSize -eq 0 -and $targetTab.FlatAppearance.BorderSize -eq 0) 'UX32 equal native frameless tabs have distinct vector glyphs'
    Assert-Ui ($tabs.AccessibleRole -eq [Windows.Forms.AccessibleRole]::PageTabList -and $sceneTab.AccessibilityObject.Role -eq [Windows.Forms.AccessibleRole]::PageTab -and ($sceneTab.AccessibilityObject.State -band [Windows.Forms.AccessibleStates]::Selected) -ne 0 -and ($targetTab.AccessibilityObject.State -band [Windows.Forms.AccessibleStates]::Selected) -eq 0 -and $sceneTab.TabStop -and $targetTab.TabStop) 'UX32 selected accessibility state and keyboard focusability'
    $tabFlags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
    foreach($tab in @($sceneTab,$targetTab)){
        [void]$tab.GetType().GetMethod('OnMouseLeave',$tabFlags).Invoke($tab,@([EventArgs]::Empty))
    }
    $selectedBitmap=[Drawing.Bitmap]::new($sceneTab.Width,$sceneTab.Height)
    $inactiveBitmap=[Drawing.Bitmap]::new($targetTab.Width,$targetTab.Height)
    try {
        $sceneTab.DrawToBitmap($selectedBitmap,[Drawing.Rectangle]::new(0,0,$selectedBitmap.Width,$selectedBitmap.Height))
        $targetTab.DrawToBitmap($inactiveBitmap,[Drawing.Rectangle]::new(0,0,$inactiveBitmap.Width,$inactiveBitmap.Height))
        Assert-Ui ((Test-Lbs325TabRaster $selectedBitmap $true ([Windows.Forms.SystemInformation]::HighContrast) $sceneTab.BackColor) -and (Test-Lbs325TabRaster $inactiveBitmap $false ([Windows.Forms.SystemInformation]::HighContrast) $targetTab.BackColor)) 'LBS325 actual curved selected contour with open content edge and inactive baseline'
        [void]$targetTab.GetType().GetMethod('OnMouseEnter',$tabFlags).Invoke($targetTab,@([EventArgs]::Empty))
        $targetTab.DrawToBitmap($inactiveBitmap,[Drawing.Rectangle]::new(0,0,$inactiveBitmap.Width,$inactiveBitmap.Height))
        Assert-Ui ((Test-Lbs325TabRaster $inactiveBitmap $false ([Windows.Forms.SystemInformation]::HighContrast) $targetTab.BackColor) -and -not $targetTab.Selected) 'LBS325 inactive hover preserves selection and contour'
    } finally {
        [void]$targetTab.GetType().GetMethod('OnMouseLeave',$tabFlags).Invoke($targetTab,@([EventArgs]::Empty))
        $selectedBitmap.Dispose();$inactiveBitmap.Dispose()
    }
    Assert-Ui ($panel.Controls['SceneLibraryHeading'].AccessibleDescription -ceq (Get-LocalizedString -Key 'Scenes.ExecutionUnavailable')) 'UX28 global execution limitation remains accessible'
    Assert-Ui ($viewport.Controls['SceneEmptyState'] -and (Get-UiControl $script:Popup 'SceneFirstButton').Visible) 'Genuine empty library shows first-use action'
    Assert-Ui (-not $panel.Controls['SceneCreateButton'].Visible -and -not $panel.Controls['SceneModeButton'].Visible) 'UX33 empty dashboard has only the first-scene CTA'
    Assert-Ui (Test-SceneEmptyGlyphRaster $script:Popup 36) 'Empty glyph uses square raster at 100 percent'
    Assert-Ui ((Get-UiControl $script:Popup 'SceneFirstButton').Text -ceq (Get-LocalizedString -Key 'Scenes.First') -and (Get-UiControl $script:Popup 'SceneFirstButton').Text -notmatch '\+') 'First scene CTA is localized plain text'
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 2.5)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui (Test-SceneEmptyGlyphRaster $script:Popup 90) 'Empty glyph uses square raster at 250 percent'
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 1)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui (Test-SceneEmptyGlyphRaster $script:Popup 36) 'Empty glyph raster returns to original scale'
    Assert-Ui (-not (Test-Path (Get-SceneLibraryPath))) 'Empty view does not create samples or a file'
    $tabs.Controls['MainView-BootTargets'].PerformClick()
    Assert-Ui ($script:ActiveMainView -ceq 'BootTargets' -and $rootPanel.Controls['EntryList'].Visible -and $rootPanel.Controls['RestartPanel'].Visible -and -not $panel.Visible) 'Actual tab click restores classic list and power action'
    Assert-Ui ($rootPanel.Controls['EntryList'].Top -eq 116 -and $rootPanel.Controls['EntryList'].Height -eq 374) 'Manual list retains shared shell without overlap'
    Assert-Ui ($rootPanel.Controls['DefaultPanel'].Visible -and $rootPanel.Controls['ConfigSectionPanel'].Visible -and $settingsRow.Top -eq 510 -and $settingsRow.Controls['MoreSettingsButton'].Left -eq 16 -and $settingsRow.AccessibleName -ceq (Get-LocalizedString -Key 'Settings.More') -and $rootPanel.Controls['SettingsDivider'].Top -eq 586) 'UX30-31 manual target view restores exact original settings layout'
    Assert-Ui ($targetTab.Selected -and -not $sceneTab.Selected -and ($targetTab.AccessibilityObject.State -band [Windows.Forms.AccessibleStates]::Selected) -ne 0) 'UX32 native activation switches underline and accessible selection'
    $script:IsManageEntriesMode=$true
    Update-ManageEntriesUiState
    Assert-Ui (-not $tabs.Visible -and $rootPanel.Controls['EntryList'].Top -eq 88 -and $rootPanel.Controls['EntryList'].Height -eq 508) 'Manage draft retains original viewport and hides tab navigation'
    Invoke-SceneMainViewChange -Form $script:Popup -View BootScenes
    Assert-Ui ($script:ActiveMainView -ceq 'BootTargets') 'Manage draft cannot be left by tab switching'
    $script:IsManageEntriesMode=$false
    Update-ManageEntriesUiState
    $tabs.Controls['MainView-BootScenes'].PerformClick()
    $area=[Windows.Forms.Screen]::FromControl($script:Popup).WorkingArea
    $script:Popup.Location=[Drawing.Point]::new(($area.Right-$script:Popup.Width-4),$area.Top)
    $first=Get-UiControl $script:Popup 'SceneFirstButton'
    Invoke-ModalAction $first {param($editor) $editor.CancelButton.PerformClick()}
    Assert-Ui ($viewport.Controls['SceneEmptyState'] -and $first.Visible -and -not (Test-Path (Get-SceneLibraryPath))) 'UX33 cancelling first creation preserves empty dashboard and absent file'
    Invoke-ModalAction $first {
        param($editor)
        if($editor.Name -cne 'SceneEditor'){throw 'Expected scene editor'}
        Assert-Ui (-not (Get-UiControl $editor 'SceneEditorBrand')) 'UX33 scene editor omits redundant application subtitle'
        $placeholder=Get-UiControl $script:Popup 'SceneInsertionPlaceholder'
        Assert-Ui ($placeholder -and $placeholder.Size -eq $editor.Tag.Preview.Size) 'UX02 draft and reserved tile geometry match'
        Assert-Ui ($placeholder -is [LenovoScenePreviewCard] -and $placeholder.CornerRadius -eq $editor.Tag.Preview.CornerRadius) 'UX03 shared rounded card surface'
        Assert-Ui ($editor.Tag.Save.BackColor.ToArgb() -ne $script:ColorAccent.ToArgb() -and -not $editor.Tag.Save.Enabled) 'UX06 disabled Save is not primary red'
        $disabledInk=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::GrayText}else{[Drawing.Color]::FromArgb(146,146,146)}
        Assert-Ui (Test-SceneActionRaster $editor.Tag.Save $disabledInk -BothHalves) 'UX40 disabled Save native raster contains readable neutral ink'
        $plain=New-SceneUiButton -Text 'Save changes' -X 0 -Y 0 -Width 174 -Height 36
        try{
            $plain.Enabled=$false
            Assert-Ui (Test-SceneActionRaster $plain $disabledInk -BothHalves) 'UX40 shared disabled native text button paints readable ink'
        }finally{$plain.Dispose()}
        Assert-Ui ($editor.CancelButton.GetType().Name -ceq 'LenovoSceneActionButton' -and $editor.CancelButton.Glyph -ceq 'x' -and $editor.CancelButton.FooterAction -and $editor.Tag.Save.Glyph -ceq 'check' -and $editor.Tag.Save.FooterAction -and $editor.Tag.Save.PrimaryAction) 'UX41 footer native icon text actions retain safe Cancel and Save roles'
        Assert-Ui ($editor.Tag.PreviewStatus.GetType().Name -ceq 'LenovoSceneStatusLabel' -and $editor.Tag.PreviewStatus.StatusKind -ceq 'draft' -and -not $editor.Tag.PreviewStatus.TabStop -and $editor.Tag.PreviewStatus.AccessibleName -ceq $editor.Tag.PreviewStatus.Text) 'UX44 new preview status is a neutral accessible noninteractive marker'
        Assert-Ui ($editor.Tag.PreviewTitle.Text -ceq (Get-LocalizedString -Key 'Scenes.Name') -and $editor.Tag.PreviewTitle.ForeColor.ToArgb() -eq $script:ColorSecondary.ToArgb()) 'UX07 empty title uses muted localized name placeholder'
        Assert-Ui ((2*$editor.Tag.PreviewTitle.Top+$editor.Tag.PreviewTitle.Height) -eq (2*$editor.Tag.PreviewGlyph.Top+$editor.Tag.PreviewGlyph.Height) -and $editor.Tag.PreviewTitle.TextAlign -eq [Drawing.ContentAlignment]::MiddleLeft) 'UX05 title and glyph share vertical center'
        Assert-Ui ($editor.FormBorderStyle -eq [Windows.Forms.FormBorderStyle]::None -and (Get-UiControl $editor 'SceneEditorHeader').BackColor -eq $script:ColorHeader -and (Get-UiControl $editor 'DialogClose').DialogResult -eq [Windows.Forms.DialogResult]::Cancel) 'Scene editor uses integrated dark dialog header'
        Assert-Ui (@($editor.Tag.PowerButtons).Count -eq 2 -and $editor.Tag.SelectedPowerAction -ceq 'Restart') 'Scene editor exposes two power intents and restart default'
        Assert-Ui ($editor.Tag.Name.Parent.Name -ceq 'SceneEditorNameField' -and $editor.Tag.Name.Left -ge 6 -and $editor.Tag.Name.Top -gt 0 -and $editor.Tag.Name.Parent.Height -lt 36) 'Scene editor name field has real inset and compact height'
        Assert-Ui ($editor.Tag.Root.AutoScrollMinSize.Height -le 793 -and $editor.Tag.Root.Controls['SceneEditorFooter'].Top -ge 488) 'Scene editor uses compact design geometry'
        Assert-Ui ($editor.Tag.Preview.Height -eq 184 -and $editor.Tag.Save.Height -eq 36 -and $editor.CancelButton.Height -eq 36 -and $editor.Tag.Symbols[0].Height -eq 32 -and $editor.Tag.PowerButtons[0].Height -eq 32 -and $editor.Tag.Preview.Bottom -lt $editor.Tag.Save.Parent.Top) 'Scene editor prioritizes preview space and footer hit areas within the compact editor footprint'
        Assert-Ui ($editor.Tag.Name.MaxLength -eq 40 -and $editor.Tag.Name.BackColor -ne [Drawing.SystemColors]::Window) 'Scene editor dark bounded name input'
        Assert-Ui (@($editor.Tag.Symbols).Count -eq 7 -and @($editor.Tag.Symbols | Where-Object Checked).Count -eq 1 -and $editor.Tag.SelectedIcon -ceq 'none') 'Scene editor exposes seven mutually exclusive native symbols'
        Assert-Ui (-not $editor.Tag.Save.Enabled -and $editor.Tag.Default.SelectedIndex -eq 0 -and $editor.Tag.Next.SelectedIndex -eq -1) 'Scene editor requires explicit next target'
        Assert-Ui ($editor.Tag.PreviewDefault.DotAccent.IsEmpty -and $editor.Tag.PreviewDefault.KeepUnchanged -and $editor.Tag.PreviewNext.DotAccent.IsEmpty -and -not $editor.Tag.PreviewNext.KeepUnchanged) 'LBS337 explicit keep differs from an unselected target without a category dot'
        $editor.Tag.Name.Text='Gaming'
        Assert-Ui ((Get-UiControl $editor 'SceneEditorCounter').Text -ceq '6 / 40') 'Scene editor counter follows name'
        $symbol=Get-UiControl $editor 'SceneSymbol-game'
        $symbol.Checked=$true
        Assert-Ui ($editor.Tag.SelectedIcon -ceq 'game' -and @($editor.Tag.Symbols | Where-Object Checked).Count -eq 1) 'Scene editor symbol selection updates draft'
        Assert-Ui ($symbol.FlatAppearance.BorderSize -eq 1 -and @($editor.Tag.Symbols | Where-Object {-not $_.Checked -and $_.FlatAppearance.BorderSize -ne 0}).Count -eq 0 -and $editor.Tag.Symbols[0].BackColor -eq $symbol.Parent.BackColor) 'UX42 only selected native symbol retains idle border and surface'
        Assert-Ui ($editor.Tag.Default -is [LenovoSceneTargetSelector] -and $editor.Tag.Next -is [LenovoSceneTargetSelector]) 'Scene editor replaces native combo chrome with dark selectors'
        Assert-Ui ($editor.Tag.Name.Font.SizeInPoints -eq 10 -and $editor.Tag.Next.TitleFont.SizeInPoints -eq 10 -and $editor.Tag.Next.SubtitleFont.SizeInPoints -eq 9 -and $editor.Tag.PreviewTitle.Font.SizeInPoints -eq 10 -and -not $editor.Tag.PreviewTitle.Font.Bold) 'Scene editor refined typography'
        Assert-Ui ($editor.Tag.Default.TitleFont.Equals($editor.Tag.Next.TitleFont) -and -not $editor.Tag.Default.TitleFont.Bold -and (Get-UiControl $editor 'SceneEditorDefaultLabel').Text -ceq (Get-LocalizedString -Key 'Scenes.Default') -and (Get-UiControl $editor 'SceneEditorNextLabel').Text -ceq (Get-LocalizedString -Key 'Scenes.Next') -and (Get-UiControl $editor 'SceneEditorDefaultHint').Text -ceq (Get-LocalizedString -Key 'Scenes.EditorDefaultHint') -and (Get-UiControl $editor 'SceneEditorNextHint').Text -ceq (Get-LocalizedString -Key 'Scenes.EditorNextHint')) 'LBS364 persistent and one-shot targets use equal typography with distinct labels and guidance'
        Assert-Ui ($null -eq $editor.Tag.Default.SelectedItem.Guid) 'Scene editor keep-unchanged choice retains null target'
        Assert-Ui ($editor.Tag.Next.Height -eq 36 -and $editor.Tag.Default.Height -eq 36 -and $editor.Tag.Next.FieldDesignHeight -eq 36 -and $editor.Tag.Default.FieldDesignHeight -eq 36 -and $editor.Tag.Next.AccessibleRole -eq [Windows.Forms.AccessibleRole]::ComboBox) 'Scene editor selector uses two-line accessible field'
        Assert-Ui ($editor.Tag.Next.Items[0].Guid -ceq '{bbbbbbbb-2222-2222-2222-222222222222}' -and $editor.Tag.Next.Items[1].Guid -ceq '{aaaaaaaa-1111-1111-1111-111111111111}' -and $editor.Tag.Default.Items[1].Guid -ceq $editor.Tag.Next.Items[0].Guid) 'Scene editor uses persisted order including hidden entries'
        Assert-Ui ($editor.Tag.Next.Items[1].Subtitle -ceq (Get-LocalizedString -Key 'Boot.OtherTarget') -and -not $editor.Tag.Next.Items[1].Label.Contains((Get-LocalizedString -Key 'Boot.UsbChecking')) -and $editor.Tag.Next.Items[0].Subtitle -ceq 'Linux inventory') 'UX04 unproven USB caption is not assigned to unrelated Windows target'
        Assert-Ui ($editor.Tag.Next.Items[0].Accent.ToArgb() -eq $script:ColorCyan.ToArgb() -and $editor.Tag.Next.Items[1].Accent.ToArgb() -eq $script:ColorBlue.ToArgb()) 'Scene editor retains category-specific ink'
        Assert-Ui ($editor.Tag.Next.Items[0].Hidden -and -not $editor.Tag.Next.Items[1].Hidden -and $editor.Tag.Next.Items[0].Label.Contains((Get-LocalizedString -Key 'Scenes.HiddenInTargets'))) 'Scene editor hidden state remains accessible'
        $originalInk=$editor.Tag.Next.Items[0].Accent
        $expectedInk=[Drawing.Color]::FromArgb([int][Math]::Round($originalInk.R*0.5,[MidpointRounding]::AwayFromZero),[int][Math]::Round($originalInk.G*0.5,[MidpointRounding]::AwayFromZero),[int][Math]::Round($originalInk.B*0.5,[MidpointRounding]::AwayFromZero))
        Assert-Ui ($editor.Tag.Next.Items[0].DisplayAccent.ToArgb() -eq $expectedInk.ToArgb() -and $editor.Tag.Next.Items[1].DisplayAccent.ToArgb() -eq $script:ColorBlue.ToArgb()) 'Scene editor hidden category RGB exactly half brightness'
        $editor.Tag.Next.OpenChoices()
        [Windows.Forms.Application]::DoEvents()
        Assert-Ui ($editor.Tag.Next.DropDownVisible -and $editor.Tag.Next.ChoiceButtons.Count -eq 2 -and @($editor.Tag.Next.ChoiceButtons|Where-Object Height -ne 42).Count -eq 0 -and $editor.Tag.Next.ChoiceButtons[0].Enabled -and $editor.Tag.Next.ChoiceButtons[0].AccessibleName.Contains((Get-LocalizedString -Key 'Scenes.HiddenInTargets'))) 'Scene editor real dark dropdown keeps hidden row selectable'
        $point=$editor.Tag.Next.PointToScreen([Drawing.Point]::new(12,12))
        $oldCursor=[Windows.Forms.Cursor]::Position
        try {
            [Lbs286OwnerProbe]::ClickAt($point)
            Assert-Ui (-not $editor.Tag.Next.DropDownVisible -and $editor.Tag.Next.SelectedIndex -eq -1) 'Scene selector second pointer click closes without reopening'
            [Lbs286OwnerProbe]::ClickAt($point)
            Assert-Ui ($editor.Tag.Next.DropDownVisible) 'Scene selector subsequent pointer click opens again'
        } finally {[Windows.Forms.Cursor]::Position=$oldCursor}
        $editor.Tag.Next.ChoiceButtons[0].PerformClick()
        Assert-Ui (-not $editor.Tag.Next.DropDownVisible -and $editor.Tag.Next.SelectedItem.Hidden -and $editor.Tag.Next.AccessibleDescription.Contains((Get-LocalizedString -Key 'Scenes.HiddenInTargets'))) 'Scene editor actual hidden row click commits draft choice and closes dropdown'
        $bitmap=[Drawing.Bitmap]::new($editor.Tag.Next.Width,$editor.Tag.Next.Height)
        try {
            $editor.Tag.Next.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$bitmap.Width,$bitmap.Height))
            $foundColor=$false;$foundEye=$false
            for($y=3;$y -lt $bitmap.Height-3;$y++){
                for($x=3;$x -lt 34;$x++){if($bitmap.GetPixel($x,$y).ToArgb() -eq $expectedInk.ToArgb()){$foundColor=$true}}
                for($x=$bitmap.Width-58;$x -lt $bitmap.Width-24;$x++){if($bitmap.GetPixel($x,$y).ToArgb() -eq [Drawing.Color]::FromArgb(115,115,115).ToArgb()){$foundEye=$true}}
            }
            Assert-Ui ($foundColor -and $foundEye) 'Scene editor closed selector raster shows half-bright category and gray hidden eye'
        } finally {$bitmap.Dispose()}
        $dotBitmap=[Drawing.Bitmap]::new($editor.Tag.PreviewNext.Width,$editor.Tag.PreviewNext.Height)
        try{
            $editor.Tag.PreviewNext.DrawToBitmap($dotBitmap,[Drawing.Rectangle]::new(0,0,$dotBitmap.Width,$dotBitmap.Height))
            $dotPixels=0
            for($y=4;$y -lt $dotBitmap.Height-3;$y++){for($x=0;$x -lt [LenovoSceneCardStyle]::ValueGlyphSlotDesign;$x++){if($dotBitmap.GetPixel($x,$y).ToArgb() -eq $expectedInk.ToArgb()){$dotPixels++}}}
            Assert-Ui ($dotPixels -ge 5) 'UX45 hidden target category dot in actual draft raster'
        }finally{$dotBitmap.Dispose()}
        Assert-Ui ($editor.Tag.PreviewNext.DotAccent -eq $expectedInk -and $editor.Tag.PreviewDefault.DotAccent.IsEmpty -and $editor.Tag.PreviewDefault.KeepUnchanged) 'LBS337 draft uses exact hidden selector color and explicit neutral keep'
        $editor.Tag.Default.SelectedIndex=2
        Assert-Ui ($editor.Tag.PreviewDefault.DotAccent -eq $editor.Tag.Default.SelectedItem.DisplayAccent -and -not $editor.Tag.PreviewDefault.KeepUnchanged -and $editor.Tag.DefaultHint.Text -ceq (Get-LocalizedString -Key 'Scenes.EditorDefaultSetHint') -and $editor.Tag.PreviewNext.DotAccent -eq $expectedInk) 'UX45-47 concrete standard adds own dot and contextual hint independently'
        $editor.Tag.Default.SelectedIndex=0
        Assert-Ui ($editor.Tag.PreviewDefault.DotAccent.IsEmpty -and $editor.Tag.PreviewDefault.KeepUnchanged -and $editor.Tag.DefaultHint.Text -ceq (Get-LocalizedString -Key 'Scenes.EditorDefaultHint')) 'UX47 reverting standard clears dot and restores keep guidance'
        $sep=Get-UiControl $editor 'SceneEditorPreviewDivider'
        $heading=Get-UiControl $editor 'SceneEditorPreviewTitle'
        Assert-Ui ($sep.Top -gt $editor.Tag.PowerHint.Bottom -and $heading.Top-$sep.Bottom -ge 4 -and $editor.Tag.Preview.Top -gt $heading.Bottom -and $editor.Tag.Preview.Bottom -lt $editor.Tag.Save.Parent.Top) 'UX48 preview separator and spacing retain complete card and footer'
        $rounded=@($editor.Tag.Default,$editor.Tag.Next,$symbol,$editor.Tag.PowerButtons[1])
        $roundedOk=$true
        if(-not [Windows.Forms.SystemInformation]::HighContrast){
            foreach($control in $rounded){
                $bmp=[Drawing.Bitmap]::new($control.Width,$control.Height)
                try{
                    $control.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$bmp.Width,$bmp.Height))
                    if($bmp.GetPixel(0,0).ToArgb() -ne $control.Parent.BackColor.ToArgb() -or $bmp.GetPixel([int]($bmp.Width/2),0).ToArgb() -eq $control.Parent.BackColor.ToArgb()){$roundedOk=$false}
                }finally{$bmp.Dispose()}
            }
        }
        Assert-Ui ($roundedOk -and [LenovoSceneChoiceSurface]::RadiusDesign -eq 4 -and $symbol -is [Windows.Forms.RadioButton] -and $editor.Tag.Default -is [LenovoSceneTargetSelector]) 'UX46 native rounded choice corners retain control types'
        Assert-Ui ($editor.Tag.PreviewGlyph.Tag -ceq 'game' -and $editor.Tag.PreviewGlyph.Visible -and $editor.Tag.PreviewTitle.Text -ceq 'Gaming' -and $editor.Tag.Preview.Controls.Count -eq 12 -and $editor.Tag.PreviewGlyph.Width -eq 24) 'Scene editor live preview renders selected symbol and structured title'
        Assert-Ui ($editor.Tag.Preview -is [LenovoScenePreviewCard] -and $editor.Tag.Preview.CornerRadius -eq 6 -and $editor.Tag.PreviewGlyph.Bottom -lt $editor.Tag.Preview.DividerY) 'Scene preview rounded corner and separated glyph geometry'
        Assert-Ui ($editor.Tag.PreviewDefault.Bottom -lt (Get-UiControl $editor 'SceneEditorPreviewNextLabel').Top -and $editor.Tag.PreviewNext.Bottom -lt (Get-UiControl $editor 'SceneEditorPreviewPowerLabel').Top -and $editor.Tag.PreviewPowerGlyph.Top -eq $editor.Tag.PreviewPower.Top -and $editor.Tag.PreviewNext.Font.Equals($editor.Tag.PreviewPower.Font) -and $editor.Tag.PreviewDefault.Font.Equals($editor.Tag.PreviewPower.Font) -and $editor.Tag.PreviewPowerGlyph.Tag -ceq 'restart') 'LBS337 three equivalent spaced configuration groups with passive power glyph'
        $symbol=(Get-UiControl $editor 'SceneSymbol-star');$symbol.Checked=$true
        Assert-Ui ($editor.Tag.PreviewGlyph.Tag -ceq 'star') 'Scene editor preview symbol updates immediately'
        (Get-UiControl $editor 'SceneSymbol-game').Checked=$true
        $editor.Tag.Next.SelectedIndex=0
        Assert-Ui ($editor.Tag.Preview.Text.Contains('Gaming') -and $editor.Tag.Preview.Text.Contains('Linux') -and $editor.Tag.Preview.Text.Contains($editor.Tag.Default.SelectedItem.Label)) 'Scene editor live preview reflects name and independent intents'
        if($editor.Tag.Next.SelectedItem.Guid -cne '{bbbbbbbb-2222-2222-2222-222222222222}') {throw 'Hidden target not selectable'}
        $dim=@($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer')
        $first=Get-UiControl $script:Popup 'SceneFirstButton'
        Assert-Ui ($script:ActiveAuxiliaryPopup -eq $editor -and $dim.Count -eq 1 -and -not [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle) -and [Lbs286OwnerProbe]::IsWindowEnabled($editor.Handle)) 'Scene editor uses shared auxiliary modal input interlock'
        $placeholder=Get-UiControl $script:Popup 'SceneInsertionPlaceholder'
        Assert-Ui ($placeholder -and $placeholder.Bounds -eq [Drawing.Rectangle]::new(12,4,175,184) -and $dim[0].HighlightedRowBounds -eq $placeholder.RectangleToScreen($placeholder.ClientRectangle)) 'Scene editor first insertion uses future tile position'
        $bitmap=[Drawing.Bitmap]::new($placeholder.Width,$placeholder.Height)
        try {
            $placeholder.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$bitmap.Width,$bitmap.Height))
            Assert-Ui (-not $placeholder.TabStop -and $placeholder.Controls.Count -eq 2 -and $placeholder.Controls['SceneReservedTitle'].Text -ceq (Get-LocalizedString -Key 'Scenes.New') -and $placeholder.Controls['SceneReservedDetail'].Text -ceq (Get-LocalizedString -Key 'Scenes.CardReserved') -and $bitmap.GetPixel(0,0).ToArgb() -ne $bitmap.GetPixel(20,20).ToArgb()) 'UX08 reserved position has localized text and rounded raster, not loading skeleton'
        } finally {$bitmap.Dispose()}
        Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Scenes.Count -eq 0) 'Scene editor insertion placeholder is never persisted'
        Assert-Ui ((Test-Lbs364SelectionSurfaces $editor.Tag) -and @($editor.Tag.PowerButtons|Where-Object {-not (Test-Lbs364NoSelectionMark $_ 'power')}).Count -eq 0) 'UX43 native choices retain exclusive selected perimeters without decorative checkmarks'
        (Get-UiControl $editor 'ScenePower-Shutdown').Checked=$true
        Assert-Ui ($editor.Tag.SelectedPowerAction -ceq 'Shutdown' -and $editor.Tag.PreviewPower.Text.Contains((Get-LocalizedString -Key 'Scenes.Power.Shutdown')) -and $editor.Tag.PreviewPowerGlyph.Tag -ceq 'shutdown' -and @($editor.Tag.PowerButtons | Where-Object Checked).Count -eq 1 -and (Test-Lbs364SelectionSurfaces $editor.Tag)) 'Scene editor shutdown selection updates live preview'
        if(-not $editor.Tag.Save.Enabled){throw 'Valid scene not saveable'}
        $save=$editor.Tag.Save
        $oldCursor=[Windows.Forms.Cursor]::Position
        try {
            [Windows.Forms.Cursor]::Position=$save.PointToScreen([Drawing.Point]::new(12,12))
            for($i=0;$i -lt 8;$i++){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 10}
            Assert-Ui ($save.BackColor.ToArgb() -eq $script:ColorAccent.ToArgb() -and $save.FlatAppearance.MouseOverBackColor.ToArgb() -eq [LenovoInteractionPalette]::PrimaryHover.ToArgb()) 'UX01 enabled Save uses established hover surface'
        } finally {[Windows.Forms.Cursor]::Position=$oldCursor;[Windows.Forms.Application]::DoEvents()}
        $editor.Tag.Name.Text=('W'*40)
        Assert-Ui ($editor.Tag.PreviewTitle.Text.Length -eq 40 -and $editor.Tag.PreviewTitle.AutoEllipsis -and $editor.Tag.PreviewTitle.AccessibleName -ceq $editor.Tag.Name.Text -and $editor.Tag.ToolTip.GetToolTip($editor.Tag.PreviewTitle) -ceq $editor.Tag.Name.Text -and $editor.Tag.PreviewTitle.Right -le $editor.Tag.Preview.ClientSize.Width-8) 'UX12 long draft title retains full accessible text without overflow'
        $editor.Tag.Name.Text='Gaming'
        $script:DraftCardBounds=$editor.Tag.Preview.Size
        $script:DraftCardContentBounds=@(foreach($k in @('SceneEditorPreviewName','SceneEditorPreviewGlyph','SceneEditorPreviewDefault','SceneEditorPreviewNext','SceneEditorPreviewPower')){$editor.Tag.Preview.Controls[$k].Bounds.ToString()}) -join '|'
        Assert-Ui (@($editor.Tag.Preview.Controls | Where-Object Name -like 'SceneAction-*' | Where-Object Enabled).Count -eq 0) 'Draft management actions are noninteractive'
        $draftActions=@(foreach($op in @('Edit','Duplicate','Delete')){$editor.Tag.Preview.Controls['SceneAction-'+$op]})
        Assert-Ui (@($draftActions | Where-Object {$_.Enabled -or $_.TabStop -or $_.Text -ne '' -or $_.FlatAppearance.BorderSize -ne 0 -or $_.ForeColor.ToArgb() -ne [LenovoInteractionPalette]::Disabled.ToArgb() -or -not [LenovoSceneThemeMaterial]::IsIllustratedManagementAction($_)}).Count -eq 0) 'UX16 disabled draft retains noninteractive native state and illustrative paint ownership'
        $script:DraftActionBounds=@($draftActions | ForEach-Object {$_.Bounds.ToString()}) -join '|'
        Assert-Ui ((Get-UiControl $editor 'SceneEditorNextLabel').Top-(Get-UiControl $editor 'SceneEditorDefaultHint').Bottom -ge 8 -and (Get-UiControl $editor 'SceneEditorPowerLabel').Top-(Get-UiControl $editor 'SceneEditorNextHint').Bottom -ge 12 -and (Get-UiControl $editor 'SceneEditorPowerLabel').Top-(Get-UiControl $editor 'SceneEditorNextHint').Bottom -le 14) 'UX18 target guidance has balanced group spacing'
        $editor.Tag.Save.PerformClick()
    }
    $ctx=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui ($ctx.Scenes.Count -eq 1 -and $ctx.Scenes[0].name -ceq 'Gaming' -and $ctx.Scenes[0].nextTarget -ceq $b) 'First-use actual editor saves hidden target'
    Assert-Ui ($ctx.Scenes[0].defaultIntent -ceq 'KeepUnchanged' -and $null -eq $ctx.Scenes[0].defaultTarget) 'Default intent is independent'
    Assert-Ui ($viewport.Controls.Count -eq 1 -and $viewport.Controls[0].Name -ceq 'SceneTile') 'Saved tile replaces empty state'
    $mode=$panel.Controls['SceneModeButton'];$review=$viewport.Controls[0].Controls['SceneExecuteButton']
    Assert-Ui ($review.Text -ceq (Get-LocalizedString -Key 'Scenes.Execute')) 'UX49 normal scene tile offers Execute independent of cached readiness'
    Assert-Ui ($mode.Visible -and -not $panel.Tag.Editing -and -not $panel.Controls['SceneCreateButton'].Visible -and $review.Visible -and $review.Enabled -and $review.TabStop -and -not $viewport.Controls[0].Controls['SceneAction-Edit']) 'UX49 first save enters normal mode with Execute only'
    $reviewInk=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::ControlText}else{[LenovoInteractionPalette]::Normal}
    Assert-Ui (Test-SceneActionRaster $review $reviewInk -BothHalves) 'UX49 Execute icon and native text raster contain readable ink'
    Assert-Ui ($mode.GetType().Name -ceq 'LenovoSceneActionButton' -and $mode.Glyph -ceq 'edit' -and $mode.Height -eq 28 -and $mode.FlatAppearance.BorderSize -eq 0 -and $mode.TabStop) 'UX36 native Edit is frameless icon text action'
    Assert-Ui ($review.GetType().Name -ceq 'LenovoSceneActionButton' -and $review.Glyph -ceq 'play' -and $review.Height -eq 28 -and $review.AccessibleDescription.Contains((Get-LocalizedString -Key 'Scenes.ExecutionUnavailable'))) 'UX49 accessible Execute with play glyph'
    $script:SceneUiStarts=0
    $passivePower=$viewport.Controls[0].Controls['SceneEditorPreviewPower']
    $passiveGlyph=$viewport.Controls[0].Controls['SceneEditorPreviewPowerGlyph']
    $oldCursor=[Windows.Forms.Cursor]::Position
    try {
        [Lbs286OwnerProbe]::ClickAt($passivePower.PointToScreen([Drawing.Point]::new(4,4)))
        [Lbs286OwnerProbe]::ClickAt($passiveGlyph.PointToScreen([Drawing.Point]::new(4,4)))
        Assert-Ui (-not $viewport.Controls[0].Controls['ScenePreviewButton'] -and $review.Text -ceq (Get-LocalizedString -Key 'Scenes.Execute') -and $script:SceneUiStarts -eq 0 -and -not $script:ActiveOwnedDialog -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $ctx.Token) 'LBS337 actual passive power text and glyph clicks cannot execute or mutate'
    }finally{[Windows.Forms.Cursor]::Position=$oldCursor}
    # Historical incomplete records never substitute a review action for Execute.
    $journalPath=Get-SceneExecutionJournalPath
    [IO.File]::WriteAllText($journalPath,'{"stage":"Dispatch"}')
    $panel.Tag.Fingerprint=''
    Update-SceneTiles -Panel $panel -Scale ([double]$script:Popup.Tag)
    $mode=$panel.Controls['SceneModeButton'];$review=$viewport.Controls[0].Controls['SceneExecuteButton']
    Assert-Ui ($mode.Glyph -ceq 'edit' -and $review.Enabled -and $review.Text -ceq (Get-LocalizedString -Key 'Scenes.Execute')) 'UX64 previous invalid journal never locks Execute or management'
    Assert-Ui (-not (Get-Command Invoke-SceneRecoveryPresentation -ErrorAction SilentlyContinue) -and -not (Get-Command Confirm-SceneRecoveryInspection -ErrorAction SilentlyContinue)) 'UX64 no manual recovery dialog entry points'
    $script:SceneUiStarts=0;$script:SceneUiConsents=0;$script:SceneUiCancels=0
    $review.PerformClick()
    [Windows.Forms.Application]::DoEvents()
    $dialog=$script:RestartVerification.SceneProgress
    $scrims=@($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer')
    $expectedCutout=$review.Parent.RectangleToScreen($review.Parent.ClientRectangle)
    Assert-Ui ($scrims.Count -eq 1 -and $scrims[0].HighlightedRowBounds -eq $expectedCutout -and -not [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle) -and $review.Parent.Enabled) 'Scene execution uses full selected-card cutout with native owner interlock and normal managed rendering'
    $hole=$scrims[0].PointToClient([Drawing.Point]::new($expectedCutout.Left+10,$expectedCutout.Top+10))
    Assert-Ui (-not $scrims[0].Region.IsVisible($hole) -and $scrims[0].Region.IsVisible([Drawing.Point]::new(4,4)) -and $scrims[0].Opacity -eq 0.45) 'Scene scrim dims owner outside the selected card without dimming the selected card'
    Assert-Ui ($dialog.Name -ceq 'SceneExecutionConfirmation' -and $dialog.CancelButton.Name -ceq 'SceneExecutionStop' -and [object]::ReferenceEquals($dialog.AcceptButton,$dialog.CancelButton) -and -not [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle)) 'UX50 native owned confirmation opens directly with safe Cancel and locked owner'
    $default=Get-UiControl $dialog 'SceneExecutionDefaultValue';$next=Get-UiControl $dialog 'SceneExecutionNextValue';$power=Get-UiControl $dialog 'SceneExecutionPowerValue'
    Assert-Ui ($default.Text -ceq (Get-LocalizedString -Key 'Scenes.EditorKeepDefault') -and $next.Text.Contains('Linux') -and $power.Text -ceq (Get-LocalizedString -Key 'Scenes.Execution.Power.Shutdown')) 'UX51 confirmation shows only saved keep intent, exact next target and shutdown'
    Assert-Ui ($script:SceneUiStarts -eq 1 -and $script:SceneUiConsents -eq 0 -and -not (Get-UiControl $dialog 'SceneReadinessHeading') -and $dialog.Tag.Confirm.Enabled) 'UX50-53 direct confirmation has no preview or consent before user action'
    $dialog.CancelButton.PerformClick()
    Assert-Ui ($dialog.IsDisposed -and [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle) -and @($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer').Count -eq 0 -and $script:SceneUiCancels -eq 1 -and -not $script:SceneUiConsents -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $ctx.Token) 'UX53 safe cancellation restores owner without local mutation'
    $review.PerformClick()
    $dialog=$script:RestartVerification.SceneProgress
    $dialog.Tag.Confirm.PerformClick()
    Assert-Ui ($script:SceneUiStarts -eq 2 -and $script:SceneUiConsents -eq 1 -and [object]::ReferenceEquals($dialog,$script:RestartVerification.SceneProgress) -and -not $dialog.Tag.Confirm.Visible -and $dialog.Tag.Progress.Visible -and $dialog.Tag.Progress.Tag -eq 0 -and -not $dialog.Tag.Cancel.Enabled -and -not $dialog.Tag.Cancel.Visible -and -not $dialog.Tag.Close.Visible -and -not $dialog.CancelButton) 'Single surface switches to progress and removes cancellation immediately after one click'
    $dialog.Tag.Cancel.PerformClick()
    $dialog.Tag.Close.PerformClick()
    $dialog.Close()
    $key=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Escape)
    $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
    [void]$dialog.GetType().GetMethod('OnKeyDown',$flags).Invoke($dialog,@($key))
    Assert-Ui ($script:SceneUiCancels -eq 1 -and -not $dialog.IsDisposed -and $key.Handled -and [object]::ReferenceEquals($dialog,$script:RestartVerification.SceneProgress)) 'Post-consent button, X, native UserClosing and Escape cannot cancel'
    $beforeTile=$review.Parent
    $panel.Tag.Fingerprint=''
    Update-SceneTiles -Panel $panel -Scale ([double]$script:Popup.Tag)
    Assert-Ui ([object]::ReferenceEquals($beforeTile,$viewport.Controls[0]) -and -not $beforeTile.IsDisposed -and $dialog.Tag.Dimmer.HighlightedRowBounds -eq $expectedCutout) 'Active confirmation/progress preserves selected card identity and scrim across refresh'
    Close-SceneExecutionProgress -Context $script:RestartVerification
    $script:RestartVerification=$null
    Assert-Ui ([Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle) -and @($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer').Count -eq 0) 'Technical cleanup releases native owner interlock and scrim'
    $review=$viewport.Controls[0].Controls['SceneExecuteButton']
    $title=$viewport.Controls[0].Controls['SceneEditorPreviewName']
    $singleBitmap=[Drawing.Bitmap]::new($title.Width,$title.Height)
    try{
        $title.DrawToBitmap($singleBitmap,[Drawing.Rectangle]::new(0,0,$title.Width,$title.Height))
        Assert-Ui ($title.RenderedFontSizeInPoints -eq 10 -and $title.RenderedLineCount -eq 1) 'UX39 fitting single-line title stays 10pt'
    }finally{$singleBitmap.Dispose()}
    $title.Text='Gaming Session starten'
    $titleBitmap=[Drawing.Bitmap]::new($title.Width,$title.Height)
    try{
        $title.DrawToBitmap($titleBitmap,[Drawing.Rectangle]::new(0,0,$title.Width,$title.Height))
        $topInk=0;$bottomInk=0
        for($y=0;$y -lt $titleBitmap.Height;$y++){
            for($x=0;$x -lt $titleBitmap.Width;$x++){
                if($titleBitmap.GetPixel($x,$y).ToArgb() -eq $title.ForeColor.ToArgb()){
                    if($y -lt 12){$topInk++}elseif($y -ge 21){$bottomInk++}
                }
            }
        }
        Write-Host "LBS286 title raster top=$topInk bottom=$bottomInk height=$($title.Height) font=$($title.Font.Height)"
        Assert-Ui ($title.Height -eq 36 -and $title.Bottom -le $viewport.Controls[0].DividerY -and $title.AutoEllipsis -and $topInk -gt 3 -and $bottomInk -gt 3) 'UX38 compact native title raster uses two lines within unchanged header'
        Assert-Ui ($title.RenderedFontSizeInPoints -eq 9 -and $title.RenderedLineCount -eq 2 -and $title.Font.SizeInPoints -eq 10) 'UX39 wrapped title renders exactly 9pt without mutating base typography'
    }finally{$titleBitmap.Dispose();$title.Text='Gaming'}
    $normalBounds=$viewport.Controls[0].Bounds
    $modeBounds=$mode.Bounds
    $mode.PerformClick()
    Assert-Ui ($panel.Tag.Editing -and $panel.Controls['SceneCreateButton'].Visible -and $mode.Text -ceq (Get-LocalizedString -Key 'Scenes.Mode.Done') -and -not $viewport.Controls[0].Controls['SceneExecuteButton'] -and $viewport.Controls[0].Bounds -eq $normalBounds) 'UX34 edit entry preserves card geometry and replaces review with management actions'
    $create=$panel.Controls['SceneCreateButton']
    Assert-Ui ($mode.Glyph -ceq 'check' -and $mode.Emphasized -and $mode.Bounds -eq $modeBounds -and $create.Glyph -ceq 'plus' -and $create.Height -eq $mode.Height -and $mode.Left-$create.Right -eq 8 -and $create.FlatAppearance.BorderSize -eq 0) 'UX36 Done and New share action family and stable anchor'
    $mode.PerformClick()
    Assert-Ui (-not $panel.Tag.Editing -and -not $panel.Controls['SceneCreateButton'].Visible -and $viewport.Controls[0].Controls['SceneExecuteButton'] -and $viewport.Controls[0].Bounds -eq $normalBounds -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $ctx.Token) 'UX34 Done restores normal mode without writing or moving card'
    $mode.PerformClick()
    $saved=$viewport.Controls[0]
    $savedBounds=@(foreach($k in @('SceneEditorPreviewName','SceneEditorPreviewGlyph','SceneEditorPreviewDefault','SceneEditorPreviewNext','SceneEditorPreviewPower')){$saved.Controls[$k].Bounds.ToString()}) -join '|'
    Assert-Ui ($saved -is [LenovoScenePreviewCard] -and $saved.Size -eq $script:DraftCardBounds -and $savedBounds -ceq $script:DraftCardContentBounds -and $saved.Controls['SceneEditorPreviewPower'].Text -ceq (Get-LocalizedString -Key 'Scenes.Power.Shutdown')) 'UX02 saved and draft share exact content layout and actual power intent'
    Assert-Ui ($saved.Controls['SceneEditorPreviewDefault'].DotAccent.IsEmpty -and $saved.Controls['SceneEditorPreviewDefault'].KeepUnchanged -and $saved.Controls['SceneEditorPreviewNext'].DotAccent -eq (Get-SceneTargetAccent -Guid $b)) 'LBS337 saved card matches draft category and explicit neutral keep'
    $savedNext=$saved.Controls['SceneEditorPreviewNext']
    $savedInk=$savedNext.DotAccent
    $savedBitmap=[Drawing.Bitmap]::new($savedNext.Width,$savedNext.Height)
    try{
        $savedNext.DrawToBitmap($savedBitmap,[Drawing.Rectangle]::new(0,0,$savedBitmap.Width,$savedBitmap.Height))
        $n=0
        for($y=4;$y -lt $savedBitmap.Height-3;$y++){for($x=0;$x -lt [LenovoSceneCardStyle]::ValueGlyphSlotDesign;$x++){if($savedBitmap.GetPixel($x,$y).ToArgb() -eq $savedInk.ToArgb()){$n++}}}
        Assert-Ui ($n -ge 5 -and $savedNext.AccessibleName -ceq $savedNext.Text) 'UX45 saved dot paints actual category without changing accessible text'
    }finally{$savedBitmap.Dispose()}
    $entry=$script:CurrentEntries | Where-Object Guid -eq $b | Select-Object -First 1
    $oldAccent=$entry.Accent
    try{
        $entry.Accent=[Drawing.Color]::FromArgb(210,160,40)
        Update-SceneMainViewLayout -Form $script:Popup
        Assert-Ui ($viewport.Controls[0].Controls['SceneEditorPreviewNext'].DotAccent -eq (Get-SceneTargetAccent -Guid $b) -and $viewport.Controls[0].Controls['SceneEditorPreviewNext'].DotAccent -ne $savedInk) 'UX45 cached color-only refresh rebuilds card without scene mutation'
    }finally{$entry.Accent=$oldAccent;Update-SceneMainViewLayout -Form $script:Popup}
    Assert-Ui ($ctx.Scenes[0].icon -ceq 'game') 'Scene editor saves selected symbol without changing identity semantics'
    Assert-Ui ($ctx.Scenes[0].powerAction -ceq 'Shutdown') 'Scene editor saves shutdown intent locally'
    $one=$ctx.Scenes[0].id
    $before=$ctx.Token
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Edit'] {
        param($editor)
        $state=$editor.Tag
        $status=$state.PreviewStatus
        Assert-Ui (-not $state.Save.Enabled) 'UX17 unchanged edit disables Save'
        Assert-Ui ($status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardUnchanged')) 'UX17 unchanged edit status'
        Assert-Ui ($status.StatusKind -ceq 'unchanged' -and $status.AccessibleName -ceq $status.Text) 'UX44 unchanged edit shows neutral check status'
        $state.Name.Text=' Gaming '
        Assert-Ui (-not $state.Save.Enabled) 'UX17 normalized whitespace is not a change'
        $state.Name.Text='Gaming!'
        Assert-Ui ($state.Save.Enabled -and $status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardDirty')) 'UX17 changed valid name enables Save and dirty status'
        $dirtyInk=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::WindowText}else{[Drawing.Color]::FromArgb(234,182,94)}
        Assert-Ui ($status.StatusKind -ceq 'dirty' -and (Test-SceneActionRaster $status $dirtyInk) -and $state.Save.BackColor -eq $script:ColorAccent) 'UX44 dirty status uses amber raster and valid Save becomes primary'
        $state.Name.Text=''
        Assert-Ui (-not $state.Save.Enabled -and $status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardDirty')) 'UX17 invalid dirty edit cannot save'
        $state.Name.Text='Gaming'
        Assert-Ui (-not $state.Save.Enabled -and $status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardUnchanged')) 'UX17 reverted name disables Save'
        $disabledInk=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::GrayText}else{[LenovoInteractionPalette]::DisabledText}
        Assert-Ui ($status.StatusKind -ceq 'unchanged' -and (Test-SceneActionRaster $state.Save $disabledInk -BothHalves)) 'UX44 reverting restores neutral status and readable disabled Save'
        (Get-UiControl $editor 'SceneSymbol-star').Checked=$true
        Assert-Ui ($state.Save.Enabled) 'UX17 symbol change enables Save'
        (Get-UiControl $editor 'SceneSymbol-game').Checked=$true
        Assert-Ui (-not $state.Save.Enabled) 'UX17 reverted symbol disables Save'
        $state.Default.SelectedIndex=2
        Assert-Ui ($state.Save.Enabled) 'UX17 default intent change enables Save'
        $state.Default.SelectedIndex=0
        Assert-Ui (-not $state.Save.Enabled) 'UX17 reverted default intent disables Save'
        $state.Next.SelectedIndex=1
        Assert-Ui ($state.Save.Enabled) 'UX17 next identity change enables Save'
        $state.Next.SelectedIndex=0
        Assert-Ui (-not $state.Save.Enabled) 'UX17 reverted next target disables Save'
        (Get-UiControl $editor 'ScenePower-Restart').Checked=$true
        Assert-Ui ($state.Save.Enabled) 'UX17 power change enables Save'
        (Get-UiControl $editor 'ScenePower-Shutdown').Checked=$true
        Assert-Ui (-not $state.Save.Enabled) 'UX17 reverted power disables Save'
        $state.Save.PerformClick()
        Assert-Ui ($null -eq $state.Result -and $editor.Visible) 'UX17 disabled Save does not produce record or close'
        $editor.CancelButton.PerformClick()
    }
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'UX17 unchanged and reverted edits do not write'
    $saved=$viewport.Controls[0]
    $actions=@(foreach($op in @('Edit','Duplicate','Delete')){$saved.Controls['SceneAction-'+$op]})
    Assert-Ui ((@($actions | ForEach-Object {$_.Bounds.ToString()}) -join '|') -ceq $script:DraftActionBounds) 'UX16 saved and draft icon positions match'
    Assert-Ui ($actions.Count -eq 3 -and @($actions | Where-Object {$_.Text -ne '' -or $_.Width -ne 28 -or $_.Height -ne 28 -or $_.Top -ne 152 -or $_.FlatAppearance.BorderSize -ne 0}).Count -eq 0 -and [Math]::Abs($actions[0].Left+$actions[2].Right-$saved.Width) -le 1 -and $actions[1].Left-$actions[0].Right -eq 8 -and $actions[2].Left-$actions[1].Right -eq 8) 'UX13 centered frameless equal icon actions'
    Assert-Ui (@($actions | Where-Object {-not $_.Enabled -or -not $_.TabStop -or -not $_.AccessibleName -or $_.AccessibleName.Contains($one)}).Count -eq 0) 'UX13 saved native icon actions retain keyboard and accessibility'
    Assert-Ui (-not $saved.Controls['SceneCardStatus'] -and $saved.AccessibleDescription -ceq (Get-LocalizedString -Key 'Scenes.StoredOnly')) 'UX28 saved card removes redundant visible status but retains accessible limitation'
    $powerLabel=$saved.Controls['SceneEditorPreviewPower']
    Assert-Ui ($powerLabel.Top -eq 128 -and $saved.StatusDividerY-$powerLabel.Bottom -eq 4 -and $saved.Controls['SceneAction-Edit'].Top -eq 152 -and -not $saved.PSObject.Properties['PowerDividerY']) 'LBS337 no internal power separator and unchanged management geometry'
    Assert-Ui ($saved.Controls['SceneEditorPreviewName'].Font.SizeInPoints -eq 10 -and -not $saved.Controls['SceneEditorPreviewName'].Font.Bold -and $saved.Controls['SceneEditorPreviewName'].Left -eq 34 -and $saved.Controls['SceneEditorPreviewName'].Font.Size -gt $saved.Controls['SceneEditorPreviewNext'].Font.Size -and $saved.Controls['SceneEditorPreviewNext'].Font.Equals($saved.Controls['SceneEditorPreviewPower'].Font) -and $saved.Controls['SceneEditorPreviewDefault'].Font.Equals($saved.Controls['SceneEditorPreviewPower'].Font)) 'LBS337 scene identity remains prominent over equivalent values'
    $oldCursor=[Windows.Forms.Cursor]::Position
    try {
        foreach($action in @($actions[0],$actions[2])){
            [Windows.Forms.Cursor]::Position=$action.PointToScreen([Drawing.Point]::new(14,14))
            for($i=0;$i -lt 8;$i++){[Windows.Forms.Application]::DoEvents();Start-Sleep -Milliseconds 10}
            $bitmap=[Drawing.Bitmap]::new($action.Width,$action.Height)
            try {
                $action.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$bitmap.Width,$bitmap.Height))
                $hoverInk=[LenovoInteractionPalette]::Hover
                $found=$false
                for($y=0;$y -lt $bitmap.Height;$y++){for($x=0;$x -lt $bitmap.Width;$x++){if($bitmap.GetPixel($x,$y).ToArgb() -eq $hoverInk.ToArgb()){$found=$true}}}
                Assert-Ui ($found) ('UX14 native hover frame '+$action.Name)
            } finally {$bitmap.Dispose()}
        }
    } finally {[Windows.Forms.Cursor]::Position=$oldCursor;[Windows.Forms.Application]::DoEvents()}
    Invoke-ModalAction (Get-UiControl $script:Popup 'SceneCreateButton') {
        param($editor)
        $placeholder=Get-UiControl $script:Popup 'SceneInsertionPlaceholder'
        Assert-Ui ($placeholder -and $placeholder.Bounds -eq [Drawing.Rectangle]::new(195,4,175,184)) 'Scene editor new scene insertion follows ordered grid packing'
        $editor.CancelButton.PerformClick()
    }
    Assert-Ui (-not (Get-UiControl $script:Popup 'SceneInsertionPlaceholder') -and $viewport.Controls.Count -eq 1 -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'Scene editor insertion cancellation restores grid and exact bytes'
    Assert-Ui ($panel.Tag.Editing -and $panel.Controls['SceneCreateButton'].Visible) 'UX34 cancelling later creation retains edit mode'
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Duplicate'] {
        param($editor)
        if($editor.Tag.Name.Text -cne 'Gaming'){throw 'Duplicate did not retain name'}
        Assert-Ui ($editor.Tag.Save.Enabled -and $editor.Tag.PreviewStatus.Text -ceq (Get-LocalizedString -Key 'Scenes.CardDraft')) 'UX17 identical duplicate remains saveable'
        Assert-Ui ($editor.Tag.SelectedPowerAction -ceq 'Shutdown') 'Scene editor duplicate retains saved power intent'
        $placeholder=Get-UiControl $script:Popup 'SceneInsertionPlaceholder'
        Assert-Ui ($placeholder -and $placeholder.Bounds -eq [Drawing.Rectangle]::new(195,4,175,184)) 'Scene editor duplicate connector targets future copy'
        $editor.Tag.Save.PerformClick()
    }
    $ctx=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui ($ctx.Scenes.Count -eq 2 -and $ctx.Scenes[0].name -ceq $ctx.Scenes[1].name -and $ctx.Scenes[1].id -cne $one) 'Actual duplicate permits identical display names'
    Assert-Ui ($viewport.Controls[0].Top -eq $viewport.Controls[1].Top -and $viewport.Controls[0].Right -lt $viewport.Controls[1].Left) 'Two-column card layout'
    Assert-Ui ($panel.Tag.Editing -and -not $viewport.Controls[1].Controls['SceneExecuteButton']) 'UX34 successful duplicate retains edit mode'
    $bar=$panel.Controls['SceneScroll']
    $twoBounds=@($viewport.Controls | ForEach-Object {$_.Bounds.ToString()}) -join '|'
    Assert-Ui ($viewport.Width -eq 382 -and $bar -is [LenovoVerticalScrollBar] -and $bar.Left -eq 382 -and $bar.Width -eq 8 -and $bar.Maximum -eq 0 -and -not $bar.Visible -and -not $viewport.AutoScroll) 'UX22 stable reserved gutter without overflow'
    Assert-Ui ($viewport.Controls[0].Left -eq 12 -and $viewport.ClientSize.Width-$viewport.Controls[1].Right -eq 12 -and $viewport.Controls[1].Left-$viewport.Controls[0].Right -eq 8) 'UX24 symmetric content margins and exact grid gap'
    $fixedPositions=@($rootPanel.Controls | Where-Object {$_ -ne $panel} | Sort-Object Name | ForEach-Object {$_.Name+':'+$_.Bounds.ToString()}) -join '|'
    Invoke-ModalAction (Get-UiControl $script:Popup 'SceneCreateButton') {
        param($editor)
        $vp=Get-UiControl $script:Popup 'SceneTileViewport'
        $scroll=$vp.Parent.Controls['SceneScroll']
        $marker=$vp.Controls['SceneInsertionPlaceholder']
        Assert-Ui (-not $vp.HorizontalScroll.Visible -and -not $vp.VerticalScroll.Visible) 'UX20-21 no native scrollbars during third tile projection'
        Assert-Ui (-not $scroll.Visible -and $scroll.Maximum -eq 0 -and $scroll.Value -eq 0 -and $vp.Tag.Offset -eq 0 -and $vp.Width -eq 382 -and $vp.Height -eq 480) 'UX30 third tile fits without a scrollbar in expanded viewport'
        Assert-Ui ($marker.Bounds -eq [Drawing.Rectangle]::new(12,196,175,184) -and $vp.ClientSize.Height-$marker.Bottom -ge 12) 'UX23-25 third tile revealed with bottom padding'
        $dim=@($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer')
        Assert-Ui ($dim.Count -eq 1 -and $dim[0].HighlightedRowBounds -eq $marker.RectangleToScreen($marker.ClientRectangle)) 'UX25 scrim tracks revealed marker'
        $savedCards=@($vp.Controls | Where-Object Name -eq 'SceneTile' | Sort-Object Left)
        Assert-Ui ($savedCards.Count -eq 2 -and $savedCards[1].Left-$savedCards[0].Left -eq 183 -and $savedCards[0].Width -eq 175 -and $savedCards[1].Width -eq 175) 'UX24 overflow preserves columns and card width'
        $editor.CancelButton.PerformClick()
    }
    Assert-Ui ($bar.Maximum -eq 0 -and $bar.Value -eq 0 -and -not $bar.Visible -and (@($viewport.Controls | ForEach-Object {$_.Bounds.ToString()}) -join '|') -ceq $twoBounds -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $ctx.Token) 'UX25 cancel restores exact two-card layout and bytes'
    # Populate only the cached presentation with a mixed-span, multi-row library.
    # Actual persisted data is untouched, and normal modal transactions resume
    # after restoring the original context.
    $originalContext=$panel.Tag.Context
    $wide=New-LocalSceneRecord -Name 'Wide' -Icon work -DefaultIntent KeepUnchanged -NextTarget $a -Span 2
    $third=New-LocalSceneRecord -Name 'Third' -Icon game -DefaultIntent KeepUnchanged -NextTarget $b
    $fourth=New-LocalSceneRecord -Name 'Fourth' -Icon tools -DefaultIntent KeepUnchanged -NextTarget $a
    try {
        $panel.Tag.Context=[pscustomobject]@{Status='Loaded';Token=$originalContext.Token;Scenes=@($originalContext.Scenes)+@($wide,$third,$fourth)}
        $panel.Tag.Fingerprint=''
        Update-SceneTiles -Panel $panel -Scale 1
        Set-SceneViewportOffset -Viewport $viewport -Offset 0
        Assert-Ui ($viewport.Controls.Count -eq 5 -and $viewport.Controls[2].Bounds -eq [Drawing.Rectangle]::new(12,196,358,184) -and $viewport.Controls[3].Bounds -eq [Drawing.Rectangle]::new(12,388,175,184) -and $viewport.Controls[4].Bounds -eq [Drawing.Rectangle]::new(195,388,175,184)) 'UX24 mixed-span ordered rows retain both exact widths'
        Assert-Ui ($bar.Visible -and $bar.Maximum -eq 104 -and -not $viewport.HorizontalScroll.Visible -and -not $viewport.VerticalScroll.Visible) 'UX21 mixed rows have vertical-only scroll range'
        $expectedTrack=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::Window}else{[Drawing.Color]::FromArgb(23,23,23)}
        $expectedThumb=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::WindowText}else{$script:ColorAccent}
        $expectedDrag=if([Windows.Forms.SystemInformation]::HighContrast){$bar.ThumbHoverColor}else{$script:ColorAccent}
        $expectedIdle=if([Windows.Forms.SystemInformation]::HighContrast){$expectedThumb}else{[LenovoVerticalScrollBar]::IdleThumbColor}
        Assert-Ui ($bar.TrackColor.ToArgb() -eq $expectedTrack.ToArgb() -and $bar.ThumbColor.ToArgb() -eq $expectedThumb.ToArgb() -and $bar.ThumbHoverColor.ToArgb() -ne $bar.ThumbColor.ToArgb() -and $bar.ThumbDragColor.ToArgb() -eq $expectedDrag.ToArgb()) 'UX26 shared scrollbar retains fallback, brighter hover and state-specific drag ink'
        $bitmap=[Drawing.Bitmap]::new($bar.Width,$bar.Height)
        try {
            $bar.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$bitmap.Width,$bitmap.Height))
            Assert-Ui ($bitmap.GetPixel(0,0).ToArgb() -eq $expectedTrack.ToArgb() -and $bitmap.GetPixel(3,10).ToArgb() -eq $expectedIdle.ToArgb()) 'UX20 actual scrollbar raster has dark track and thumb'
        } finally {$bitmap.Dispose()}
        $wheel=[Windows.Forms.HandledMouseEventArgs]::new([Windows.Forms.MouseButtons]::None,0,20,20,-60)
        Invoke-SceneViewportWheelScroll -Viewport $viewport -EventArgs $wheel
        Assert-Ui ($wheel.Handled -and $bar.Value -eq 24 -and $viewport.Controls[0].Top -eq -20) 'UX21 proportional touchpad delta updates vertical offset only'
        Invoke-SceneViewportWheelScroll -Viewport $viewport -EventArgs $wheel
        Assert-Ui ($bar.Value -eq 24) 'UX21 handled wheel is not applied twice'
        $key=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::End)
        Invoke-SceneViewportKeyScroll -Viewport $viewport -EventArgs $key
        Assert-Ui ($key.Handled -and $bar.Value -eq $bar.Maximum -and $viewport.Controls[4].Bottom -eq 468) 'UX23 End reaches last row and preserves bottom padding'
        $key=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Home)
        Invoke-SceneViewportKeyScroll -Viewport $viewport -EventArgs $key
        Assert-Ui ($key.Handled -and $bar.Value -eq 0 -and $viewport.Controls[0].Top -eq 4) 'UX23 Home restores first row'
        $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
        $thumbDown=[Windows.Forms.MouseEventArgs]::new([Windows.Forms.MouseButtons]::Left,1,3,10,0)
        $thumbMove=[Windows.Forms.MouseEventArgs]::new([Windows.Forms.MouseButtons]::Left,0,3,90,0)
        [void]$bar.GetType().GetMethod('OnMouseDown',$flags).Invoke($bar,@($thumbDown))
        $dragBitmap=[Drawing.Bitmap]::new($bar.Width,$bar.Height)
        try {
            $bar.DrawToBitmap($dragBitmap,[Drawing.Rectangle]::new(0,0,$bar.Width,$bar.Height))
            $dragInk=if([Windows.Forms.SystemInformation]::HighContrast){$expectedThumb}else{$expectedDrag}
            Assert-Ui ($dragBitmap.GetPixel(3,10).ToArgb() -eq $dragInk.ToArgb()) 'UX26 actual drag raster uses active thumb ink'
        } finally {$dragBitmap.Dispose()}
        [void]$bar.GetType().GetMethod('OnMouseMove',$flags).Invoke($bar,@($thumbMove))
        [void]$bar.GetType().GetMethod('OnMouseUp',$flags).Invoke($bar,@($thumbMove))
        Assert-Ui ($bar.Value -gt 0 -and $bar.Value -lt $bar.Maximum -and $viewport.Controls[0].Top -eq 4-$bar.Value) 'UX20 actual scrollbar drag synchronizes content'
        Set-SceneViewportOffset -Viewport $viewport -Offset 0
        [void]$viewport.Controls[4].Controls['SceneAction-Edit'].Focus()
        Assert-Ui ($viewport.Controls[4].Top -ge 0 -and $viewport.Controls[4].Bottom -le $viewport.Height -and $bar.Value -gt 0) 'UX23 keyboard focus reveals last card'
        [void]$panel.Controls['SceneCreateButton'].Focus()
        Set-SceneViewportOffset -Viewport $viewport -Offset 73
        $beforeProjection=@($viewport.Controls | ForEach-Object {$_.Bounds.ToString()}) -join '|'
        $projection=New-SceneInsertionPreview -Panel $panel -Operation Duplicate -Scene $wide -Scale 1
        try {
            Assert-Ui ($projection.Marker.Width -eq 358 -and $projection.Marker.Left -eq 12 -and $projection.Marker.Top -ge 0 -and $projection.Marker.Bottom -le $viewport.Height -and $bar.Value -gt 73) 'UX25 wide duplicate projection is fully revealed'
            $leftTile=$viewport.Controls | Where-Object {$_.Name -ceq 'SceneTile' -and $_.Tag -ceq $originalContext.Scenes[0].id} | Select-Object -First 1
            $rightTile=$viewport.Controls | Where-Object {$_.Name -ceq 'SceneTile' -and $_.Tag -ceq $originalContext.Scenes[1].id} | Select-Object -First 1
            $wideTile=$viewport.Controls | Where-Object {$_.Name -ceq 'SceneTile' -and $_.Tag -ceq $wide.id} | Select-Object -First 1
            Assert-Ui ($leftTile.Left -eq 12 -and $rightTile.Left -eq 195 -and $wideTile.Width -eq 358) 'UX24 projection preserves existing column geometry'
        } finally {Close-SceneInsertionPreview -State $projection}
        Assert-Ui ($bar.Value -eq 73 -and $viewport.Tag.Offset -eq 73 -and (@($viewport.Controls | ForEach-Object {$_.Bounds.ToString()}) -join '|') -ceq $beforeProjection) 'UX25 nonzero scroll and all original positions restored after cancellation'
        [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 2.5)
        Update-SceneMainViewLayout -Form $script:Popup
        Assert-Ui ($viewport.Width -eq 955 -and $bar.Left -eq 955 -and $bar.Width -eq 20 -and $bar.Maximum -eq 260 -and $viewport.Height -eq 1200 -and $viewport.Controls[2].Width -eq 895 -and $viewport.Controls[4].Right -le $viewport.Width -and -not $viewport.HorizontalScroll.Visible) 'UX21-24 mixed overflowing grid at 250 percent DPI'
        Assert-Ui ($bar.Value -eq 182 -and $viewport.Tag.Offset -eq 182) 'UX25 DPI change preserves logical scroll offset'
        [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 1)
        Update-SceneMainViewLayout -Form $script:Popup
        Assert-Ui ($bar.Value -eq 73 -and $viewport.Width -eq 382 -and $viewport.Controls[2].Width -eq 358 -and $viewport.Controls[4].Left -eq 195) 'UX25 DPI round trip restores geometry and logical offset'
        Assert-Ui ((@($rootPanel.Controls | Where-Object {$_ -ne $panel} | Sort-Object Name | ForEach-Object {$_.Name+':'+$_.Bounds.ToString()}) -join '|') -ceq $fixedPositions) 'UX23 shared header settings and footer positions unchanged by scroll'
    } finally {
        $panel.Tag.Context=$originalContext;$panel.Tag.Fingerprint=''
        Update-SceneTiles -Panel $panel -Scale 1
    }
    Assert-Ui ($viewport.Controls.Count -eq 2 -and $bar.Value -eq 0 -and -not $bar.Visible -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $ctx.Token) 'UX25 mixed viewport interactions never write scene library'
    $two=$ctx.Scenes[1].id
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Edit'] {
        param($editor)
        $editor.Tag.Name.Text='Renamed'
        $tile=$script:Popup.Controls['PopupRoot'].Controls['SceneLibraryPanel'].Controls['SceneTileViewport'].Controls[0]
        $parentBounds=$script:Popup.RectangleToScreen($script:Popup.ClientRectangle)
        $cutout=$tile.RectangleToScreen($tile.ClientRectangle)
        $dim=@($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer')
        $area=[Windows.Forms.Screen]::FromControl($script:Popup).WorkingArea
        $scale=[double](Get-LenovoUiCoordinateScale -Screen ([Windows.Forms.Screen]::FromControl($script:Popup))).Factor
        $expected=Get-AuxiliaryPopupLocation -WorkingArea $area -OwnerBounds $script:Popup.Bounds -SurfaceSize $editor.Size -TriggerBounds ([Drawing.Rectangle]::Empty) -Scale $scale
        Assert-Ui ($editor.Location -eq $expected) 'Scene editor aligns top edge independently of tile anchor'
        $point=[Drawing.Point]::new(($cutout.Left-$parentBounds.Left+5),($cutout.Top-$parentBounds.Top+5))
        Assert-Ui ($dim.Count -eq 1 -and $dim[0].HighlightedRowBounds -eq $cutout -and $dim[0].Region -and -not $dim[0].Region.IsVisible($point) -and $dim[0].Region.IsVisible(1,1) -and $tile.BackColor -eq $script:ColorSurface) 'Scene editor excludes exact selected tile without recoloring it'
        $anchor=[Drawing.Rectangle]::new($parentBounds.Left,$cutout.Top,($cutout.Right-$parentBounds.Left),$cutout.Height)
        $bridge=[LenovoAuxiliaryConnector]::GetConnectorBounds($area,$parentBounds,$anchor,$editor.Bounds,$scale)
        $connectors=@($editor.OwnedForms | Where-Object Name -eq 'AuxiliaryConnector' | Where-Object Visible)
        Assert-Ui ($(if($bridge.IsEmpty){$connectors.Count -eq 0}else{$connectors.Count -eq 1 -and $connectors[0].VisualBounds -eq $bridge})) 'Scene editor connector follows shared safe geometry'
        Assert-Ui ($editor.Tag.SelectedPowerAction -ceq 'Shutdown') 'Scene editor edit retains saved power intent'
        (Get-UiControl $editor 'ScenePower-Restart').Checked=$true
        $editor.Tag.Default.SelectedIndex=2
        $editor.Tag.Save.PerformClick()
    }
    $ctx=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui ($ctx.Scenes[0].id -ceq $one -and $ctx.Scenes[0].name -ceq 'Renamed' -and $ctx.Scenes[1].id -ceq $two -and $ctx.Scenes[1].name -ceq 'Gaming') 'Actual edit isolates same-name identity'
    Assert-Ui (-not $script:ActiveAuxiliaryPopup -and [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle) -and @($script:Popup.OwnedForms | Where-Object Name -eq 'AuxiliaryOwnerDimmer').Count -eq 0) 'Scene editor closes without residual dimmer or modal guard'
    Assert-Ui ($ctx.Scenes[0].defaultIntent -ceq 'SetTarget' -and $ctx.Scenes[0].defaultTarget -ceq $a -and $ctx.Scenes[0].nextTarget -ceq $b) 'Actual independent default and next choices'
    Assert-Ui ($ctx.Scenes[0].powerAction -ceq 'Restart' -and $ctx.Scenes[1].powerAction -ceq 'Shutdown') 'Scene editor power edit isolates duplicate identity'
    $before=$ctx.Token
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Edit'] {param($editor) $editor.Tag.Name.Text='Cancelled';$editor.CancelButton.PerformClick()}
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'Editor cancel preserves exact bytes'
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Edit'] {param($editor) $editor.Tag.Name.Text='Close draft';(Get-UiControl $editor 'DialogClose').PerformClick()}
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'Scene editor header close cancels draft'
    $origin=$viewport.Controls[1].Controls['SceneAction-Delete'];$offset=$viewport.Tag.Offset
    [void]$origin.Focus()
    Invoke-ModalAction $origin {
        param($dialog)
        Assert-Ui ($dialog.Name -ceq 'SceneDeletionConfirmation' -and $dialog.CancelButton.Focused -and [object]::ReferenceEquals($dialog.AcceptButton,$dialog.CancelButton) -and -not [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle)) 'LBS351 actual native modal owner and initial Cancel focus'
        $point=$dialog.CancelButton.PointToScreen([Drawing.Point]::new([int]($dialog.CancelButton.Width/2),[int]($dialog.CancelButton.Height/2)))
        [Lbs286OwnerProbe]::ClickAt($point)
        if($dialog.DialogResult -ne [Windows.Forms.DialogResult]::Cancel){throw 'LBS351 native Cancel pointer activation did not cancel'}
    }
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'Delete cancellation has no effects'
    Assert-Ui (-not $script:ActiveOwnedDialog -and [Lbs286OwnerProbe]::IsWindowEnabled($script:Popup.Handle) -and $origin.Focused -and $panel.Tag.Editing -and $viewport.Tag.Offset -eq $offset) 'LBS351 cancellation restores originating focus, edit mode and scroll'
    Invoke-ModalAction $origin {param($dialog) (Get-UiControl $dialog 'DialogClose').PerformClick()}
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before -and $panel.Tag.Editing) 'LBS351 shared header close cancels without writing'
    foreach($key in @([Windows.Forms.Keys]::Escape,[Windows.Forms.Keys]::Enter)){
        $script:Lbs351DialogKey=$key
        Invoke-ModalAction $origin {
            param($dialog)
            $method=[Windows.Forms.Form].GetMethod('ProcessDialogKey',[Reflection.BindingFlags]'Instance,NonPublic')
            $handled=$method.Invoke($dialog,@([Windows.Forms.Keys]$script:Lbs351DialogKey))
            Assert-Ui ($handled -and $dialog.DialogResult -eq [Windows.Forms.DialogResult]::Cancel) "LBS351 native dialog key $script:Lbs351DialogKey cancels"
        }
        Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before -and $panel.Tag.Editing) "LBS351 $key preserves scene bytes and edit mode"
    }
    Invoke-ModalAction $viewport.Controls[1].Controls['SceneAction-Delete'] {
        param($dialog)
        $confirm=Get-UiControl $dialog 'SceneDeletionDelete'
        $confirm.PerformClick()
    }
    $ctx=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui ($ctx.Scenes.Count -eq 1 -and $ctx.Scenes[0].id -ceq $one) 'Confirmed deletion isolates selected scene'
    $visibleText=@(foreach($child in $viewport.Controls[0].Controls){$child.Text;$child.AccessibleName;$child.AccessibleDescription}) -join ' '
    Assert-Ui (-not $visibleText.Contains($one)) 'Scene ID absent from visible and accessible text'
    $script:CurrentEntries=@($script:CurrentEntries[0])
    Update-SceneMainViewLayout -Form $script:Popup
    $missingText=@($viewport.Controls[0].Controls | ForEach-Object {$_.Text}) -join ' '
    Assert-Ui ($missingText.Contains((Get-LocalizedString -Key 'Scenes.TargetNotListed')) -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Scenes[0].nextTarget -ceq $b) 'Missing target preserved and truthfully presented'
    Assert-Ui ($viewport.Controls[0].Controls['SceneEditorPreviewNext'].DotAccent -eq $script:ColorWarning) 'UX45 missing stored target uses existing warning ink, not fabricated category'
    $before=$ctx.Token
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 2.5)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($tabs.Top -eq 150 -and $tabs.Height -eq 70 -and $viewport.Controls[0].Width -eq 438) '250 percent scale uses design geometry'
    Assert-Ui ($viewport.Height -eq 1200 -and $settingsRow.Top -eq 1525 -and $settingsRow.Controls['MoreSettingsButton'].Left -eq 100 -and $rootPanel.Controls['SettingsDivider'].Top -eq 1620 -and $panel.Bottom -eq $settingsRow.Top) 'UX30-31 expanded view and settings gear spacing scale exactly once'
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 1)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($tabs.Top -eq 60 -and $tabs.Height -eq 28 -and $viewport.Controls[0].Width -eq 175) 'Round-trip DPI does not accumulate scaling'
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'DPI changes do not write scene data'
    $script:Popup.Hide();$script:Popup.Show();[Windows.Forms.Application]::DoEvents()
    Assert-Ui (-not $panel.Tag.Editing -and $viewport.Controls[0].Controls['SceneExecuteButton'] -and -not $panel.Controls['SceneCreateButton'].Visible) 'UX34 popup reopen resets management mode'
    $mode.PerformClick()
    Invoke-ModalAction (Get-UiControl $script:Popup 'SceneCreateButton') {
        param($editor)
        $editor.Tag.Name.Text='Additional';$editor.Tag.Next.SelectedIndex=0;$editor.Tag.Save.PerformClick()
    }
    Assert-Ui ($panel.Tag.Context.Scenes.Count -eq 2 -and $panel.Tag.Editing -and $viewport.Controls[1].Controls['SceneAction-Delete']) 'UX34 saving later creation retains management mode'

    # LBS-312: real scene dashboard mode, native controls and local transaction.
    $layoutBase=Get-SceneLibraryContext (Get-SceneLibraryPath)
    $firstId=$layoutBase.Scenes[0].id;$secondId=$layoutBase.Scenes[1].id
    $layoutFooter=$rootPanel.Controls['SceneLayoutFooter']
    Assert-Ui ($settingsRow.Visible -and $settingsRow.AccessibleName -ceq (Get-LocalizedString -Key 'Scenes.Layout.Entry') -and $settingsRow.Top -eq 610 -and $viewport.Height -eq 480 -and -not $layoutFooter.Visible) 'LBS312 existing Settings band becomes layout entry in management without viewport loss'
    Invoke-PopupNavigationRow -Control $settingsRow
    $layoutState=$panel.Tag.Layout
    Assert-Ui ($null -ne $layoutState -and $panel.Tag.Editing -and $layoutFooter.Visible -and -not $settingsRow.Visible -and -not $mode.Visible -and -not $panel.Controls['SceneCreateButton'].Visible -and -not $tabs.Controls['MainView-BootTargets'].Enabled) 'LBS312 isolated layout submode hides other management and navigation actions'
    Assert-Ui (-not $layoutFooter.Controls['SceneLayoutSave'].Enabled -and -not $layoutFooter.Controls['SceneLayoutUndo'].Enabled -and $layoutFooter.Controls['SceneLayoutCancel'].Enabled -and $viewport.Controls[0].Controls['SceneLayout-Grip'] -and -not $viewport.Controls[0].Controls['SceneAction-Delete'] -and -not $viewport.Controls[0].Controls['SceneExecuteButton']) 'LBS312 clean draft exposes only layout actions'
    $viewport.Controls[0].Controls['SceneLayout-Span2'].PerformClick()
    Assert-Ui ($viewport.Controls[0].Width -eq 358 -and $viewport.Controls[0].Tag -ceq $firstId -and $layoutState.Draft.Entries[0].span -eq 2 -and $layoutFooter.Controls['SceneLayoutSave'].Enabled -and $layoutFooter.Controls['SceneLayoutUndo'].Enabled -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $layoutBase.Token) 'LBS312 actual resize click reflows without saving'
    $grip=$viewport.Controls[0].Controls['SceneLayout-Grip']
    [void]$grip.Focus()
    $keyEvent=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Control -bor [Windows.Forms.Keys]::End)
    $keyMethod=[Windows.Forms.Control].GetMethod('OnKeyDown',[Reflection.BindingFlags]'Instance,NonPublic')
    [void]$keyMethod.Invoke($grip,@($keyEvent))
    Assert-Ui ($keyEvent.Handled -and $viewport.Controls[1].Tag -ceq $firstId -and $viewport.Controls[0].Tag -ceq $secondId -and $layoutState.Draft.Undo.Count -eq 2 -and $viewport.Controls[1].Controls['SceneLayout-Grip'].Focused) 'LBS312 connected native keyboard reorder preserves moved ID and grip focus'
    # Native DragEventArgs through the registered event path; no synthetic power action.
    $dragSource=$viewport.Controls[1]
    $layoutState.Dragging=$true;$layoutState.DragId=$firstId
    $layoutState.DragToken=[guid]::NewGuid().ToString('D');$layoutState.AcceptedIndex=$null
    $marker=New-Object Windows.Forms.Panel
    $marker.Visible=$false;$layoutState.Marker=$marker;$viewport.Controls.Add($marker)
    try{
        $data=New-Object Windows.Forms.DataObject
        $data.SetData('LenovoBootSelector.SceneLayoutDrag',$false,$layoutState.DragToken)
        $target=$viewport.Controls[0]
        $point=$viewport.PointToScreen([Drawing.Point]::new($target.Left+4,$target.Top+30))
        $args=[Windows.Forms.DragEventArgs]::new($data,0,$point.X,$point.Y,[Windows.Forms.DragDropEffects]::Move,[Windows.Forms.DragDropEffects]::None)
        $method=[Windows.Forms.Control].GetMethod('OnDragOver',[Reflection.BindingFlags]'Instance,NonPublic')
        [void]$method.Invoke($viewport,@($args))
        Assert-Ui ($args.Effect -eq [Windows.Forms.DragDropEffects]::Move -and $marker.Visible -and $layoutState.Draft.Entries[1].id -ceq $firstId) 'LBS312 native drag-over displays insertion cue without mutating draft'
        Update-SceneMainViewLayout -Form $script:Popup
        Show-OrTogglePopup
        Assert-Ui ($script:Popup.Visible -and $layoutState.Dragging -and -not $settingsRow.Visible -and $layoutFooter.Visible -and -not $dragSource.IsDisposed -and [object]::ReferenceEquals(($viewport.Controls | Where-Object {$_.Tag -ceq $firstId}),$dragSource)) 'LBS312 refresh and tray toggle preserve native drag source and isolated navigation'
        $method=[Windows.Forms.Control].GetMethod('OnDragDrop',[Reflection.BindingFlags]'Instance,NonPublic')
        [void]$method.Invoke($viewport,@($args))
        Assert-Ui ($args.Effect -eq [Windows.Forms.DragDropEffects]::Move -and $layoutState.AcceptedIndex -eq 0 -and $layoutState.Draft.Entries[1].id -ceq $firstId) 'LBS312 native drop binds final index, mutation deferred until drag returns'
        $foreign=New-Object Windows.Forms.DataObject
        $foreign.SetData('LenovoBootSelector.SceneLayoutDrag',$false,'unbound')
        $args=[Windows.Forms.DragEventArgs]::new($foreign,0,$point.X,$point.Y,[Windows.Forms.DragDropEffects]::Move,[Windows.Forms.DragDropEffects]::None)
        [void]$method.Invoke($viewport,@($args))
        Assert-Ui ($args.Effect -eq [Windows.Forms.DragDropEffects]::None -and $null -eq $layoutState.AcceptedIndex) 'LBS312 foreign drag data cannot reorder scene identities'
    }finally{$marker.Dispose();$layoutState.Marker=$null;$layoutState.Dragging=$false;$layoutState.DragId='';$layoutState.DragToken='';$layoutState.AcceptedIndex=$null}
    $layoutFooter.Controls['SceneLayoutUndo'].PerformClick()
    Assert-Ui ($viewport.Controls[0].Tag -ceq $firstId -and $viewport.Controls[0].Width -eq 358 -and $layoutState.Draft.Undo.Count -eq 1) 'LBS312 actual Undo reverses reorder without undoing resize'
    $layoutFooter.Controls['SceneLayoutUndo'].PerformClick()
    Assert-Ui ($viewport.Controls[0].Width -eq 175 -and -not $layoutFooter.Controls['SceneLayoutSave'].Enabled -and -not $layoutFooter.Controls['SceneLayoutUndo'].Enabled) 'LBS312 actual Undo restores original layout and disables Save'
    $viewport.Controls[0].Controls['SceneLayout-Span2'].PerformClick()
    $script:Popup.Hide();$script:Popup.Show();[Windows.Forms.Application]::DoEvents()
    Assert-Ui ([object]::ReferenceEquals($panel.Tag.Layout,$layoutState) -and $panel.Tag.Editing -and $layoutFooter.Visible -and $viewport.Controls[0].Width -eq 358 -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $layoutBase.Token) 'LBS312 popup hide and reopen retain unsaved layout without write'
    Invoke-SceneMainViewChange -Form $script:Popup -View BootTargets
    Assert-Ui ($script:ActiveMainView -ceq 'BootScenes' -and [object]::ReferenceEquals($panel.Tag.Layout,$layoutState)) 'LBS312 stale view navigation cannot discard a layout draft'
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 2.5)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($viewport.Controls[0].Width -eq 895 -and $viewport.Controls[0].Height -eq 460 -and $layoutFooter.Top -eq 1525 -and $layoutFooter.Height -eq 95 -and $viewport.Height -eq 1200 -and -not $viewport.HorizontalScroll.Visible) 'LBS312 mixed span draft and footer use exact 250 percent design scale'
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 1)
    Update-SceneMainViewLayout -Form $script:Popup
    $layoutFooter.Controls['SceneLayoutCancel'].PerformClick()
    Assert-Ui (-not $panel.Tag.Layout -and $panel.Tag.Editing -and $settingsRow.Visible -and $settingsRow.AccessibleName -ceq (Get-LocalizedString -Key 'Scenes.Layout.Entry') -and $viewport.Controls[0].Width -eq 175 -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $layoutBase.Token) 'LBS312 Cancel returns to management with exact original file'
    $layoutLocale=Get-ActiveLocale
    [void](Set-ActiveLocale -Locale de-DE -Persist)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($settingsRow.AccessibleName -ceq 'Layout anpassen' -and $settingsRow.Controls['MoreSettingsButton'].Text -ceq 'Layout anpassen') 'LBS312 German management navigation is localized'
    Invoke-PopupNavigationRow -Control $settingsRow
    $viewport.Controls[0].Controls['SceneLayout-Span2'].PerformClick()
    $grip=$viewport.Controls[0].Controls['SceneLayout-Grip']
    $keyEvent=[Windows.Forms.KeyEventArgs]::new([Windows.Forms.Keys]::Control -bor [Windows.Forms.Keys]::End)
    [void]$keyMethod.Invoke($grip,@($keyEvent))
    $layoutFooter.Controls['SceneLayoutSave'].PerformClick()
    $layoutSaved=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui (-not $panel.Tag.Layout -and $panel.Tag.Editing -and $layoutSaved.Scenes[0].id -ceq $secondId -and $layoutSaved.Scenes[1].id -ceq $firstId -and $layoutSaved.Scenes[1].span -eq 2 -and $viewport.Controls[1].Width -eq 358 -and $viewport.Controls[1].Controls['SceneAction-Edit']) 'LBS312 actual Save persists exact order and span and returns to content management'
    $mode.PerformClick()
    Assert-Ui (-not $panel.Tag.Editing -and $settingsRow.AccessibleName -ceq 'Einstellungen' -and $viewport.Controls[1].Controls['SceneExecuteButton'] -and -not $layoutFooter.Visible) 'LBS312 Done restores original Settings and execution cards'
    $script:Popup.Hide();$script:Popup.Show();[Windows.Forms.Application]::DoEvents()
    Assert-Ui ($viewport.Controls[0].Tag -ceq $secondId -and $viewport.Controls[1].Tag -ceq $firstId -and $viewport.Controls[1].Width -eq 358 -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $layoutSaved.Token) 'LBS312 saved layout survives popup reopen'
    [void](Set-ActiveLocale -Locale $layoutLocale -Persist)
    Update-SceneMainViewLayout -Form $script:Popup
    $mode.PerformClick()
    foreach($index in @(1,0)){
        Invoke-ModalAction $viewport.Controls[$index].Controls['SceneAction-Delete'] {
            param($dialog)
            $confirm=Get-UiControl $dialog 'SceneDeletionDelete'
            $confirm.PerformClick()
        }
    }
    Assert-Ui ($panel.Tag.Context.Scenes.Count -eq 0 -and -not $panel.Tag.Editing -and $viewport.Controls['SceneEmptyState'] -and -not $mode.Visible -and -not $panel.Controls['SceneCreateButton'].Visible) 'UX34 deleting final scene restores empty dashboard'
    $startupMenu=New-StartupViewTrayMenu
    $settings=New-ConfigurationPopup
    try {
        $left=$settings.Tag.Body.Controls['ConfigurationAction-startup-scenes']
        $right=$settings.Tag.Body.Controls['ConfigurationAction-startup-targets']
        Assert-Ui ($left -is [LenovoSettingsActionButton] -and $right -is [LenovoSettingsActionButton] -and $left.StartupViewCode -ceq 'BootScenes' -and $right.StartupViewCode -ceq 'BootTargets' -and $left.ChoiceSelected -and -not $right.ChoiceSelected -and -not $settings.Tag.Body.Controls['StartupViewChoice'] -and $left.Right -eq $right.Left) 'Actual settings exposes two shared dark startup choice controls'
        $sceneIdentity=$false;$targetIdentity=$true
        $sceneGlyph=[LenovoMainViewGlyph]::TryGetStartupView($script:StartupScenesMenuItem,[ref]$sceneIdentity)
        $targetGlyph=[LenovoMainViewGlyph]::TryGetStartupView($script:StartupTargetsMenuItem,[ref]$targetIdentity)
        Assert-Ui ($sceneGlyph -and $sceneIdentity -and $targetGlyph -and -not $targetIdentity -and $startupMenu.DropDownItems.Count -eq 2 -and $script:StartupScenesMenuItem.Checked -and -not $script:StartupTargetsMenuItem.Checked -and $left.Text -ceq $script:StartupScenesMenuItem.Text -and $right.Text -ceq $script:StartupTargetsMenuItem.Text) 'Tray startup choices mirror settings labels and selection'
        Invoke-ConfigurationPopupAction -Control $right
        Assert-Ui ((Get-AppMainViewPreferences).startupView -ceq 'BootTargets' -and $script:ActiveMainView -ceq 'BootScenes' -and $right.ChoiceSelected -and $script:StartupTargetsMenuItem.Checked) 'Settings control persists next-session policy without switching current view'
        $script:StartupScenesMenuItem.PerformClick()
        Update-StartupViewConfiguration -Form $settings
        Assert-Ui ((Get-AppMainViewPreferences).startupView -ceq 'BootScenes' -and $left.ChoiceSelected -and -not $right.ChoiceSelected -and $script:StartupScenesMenuItem.Checked) 'Tray uses same local preference and refreshes settings state'
    } finally {$settings.Dispose();$startupMenu.Dispose()}
    $probe=New-SceneEditorForm -Operation Create -Scene $null
    try {
        $area=[Drawing.Rectangle]::new(0,0,1100,850)
        Set-LenovoDialogDpiLayout -Form $probe -Scale 2.5 -WorkingArea $area
        Complete-SceneEditorDpiLayout -Form $probe -Scale 2.5 -WorkingArea $area
        $icons=@(foreach($op in @('Edit','Duplicate','Delete')){$probe.Tag.Preview.Controls['SceneAction-'+$op]})
        Assert-Ui ($icons[0].Width -eq 70 -and $icons[0].Height -eq 70 -and [Math]::Abs($icons[0].Left+$icons[2].Right-$probe.Tag.Preview.Width) -le 2 -and $icons[2].Bottom -le $probe.Tag.Preview.Height) 'UX13 centered icon group scales to 250 percent'
        $probe.Tag.Next.SelectedIndex=0
        Assert-Ui ($probe.Tag.PreviewNext.DotAccent -eq $probe.Tag.Next.SelectedItem.DisplayAccent -and $probe.Tag.Preview.DesignScale -eq 2.5 -and $probe.Tag.PreviewNext.Width -gt 300) 'UX45 target color and scale retained at 250 percent'
        Assert-Ui ($probe.Tag.Preview.Height -eq 460 -and $probe.Tag.PreviewPowerGlyph.Top -eq $probe.Tag.PreviewPower.Top -and $probe.Tag.PreviewPower.Bottom -lt $probe.Tag.Preview.StatusDividerY -and $probe.Tag.Save.Height -eq 90 -and $probe.Tag.PowerButtons[0].Height -eq 80) 'Scene editor preview and footer preserve scaled spacing at 250 percent'
        Assert-Ui ($probe.ClientSize.Height -le $area.Height -and $probe.ClientSize.Width -le $area.Width -and $probe.Tag.Root.AutoScroll -and $probe.Tag.Root.AutoScrollMinSize.Height -eq 1983 -and $probe.Tag.Root.AutoScrollMinSize.Width -eq 975 -and $probe.Tag.Preview.CornerRadius -eq 15 -and $probe.Tag.Name.Parent.Width -eq 895 -and $probe.Tag.Name.Left -ge 15) 'Scene editor 250 percent layout retains scroll access on constrained work area'
    } finally {$probe.Dispose()}
    # Real target model and alias, not inference from a display name.
    $oldEntries=$script:CurrentEntries;$oldAliases=$script:EntryAliases
    try {
        $usb=Get-FriendlyBootEntry -Guid $a -RawDescription 'USB HDD' -StorageContext $null
        $script:CurrentEntries=@($usb)
        $script:EntryAliases=@{};$script:EntryAliases[$a]='Windows: Gaming'
        $probe=New-SceneEditorForm -Operation Create -Scene $null
        try {
            $choice=$probe.Tag.Next.Items[0]
            Assert-Ui ($choice.Title -ceq 'Windows: Gaming' -and $choice.Guid -ceq $a -and $choice.Subtitle -ceq $usb.Title -and $choice.Label.Contains((Get-LocalizedString -Key 'Boot.UsbChecking')) -and $choice.Accent.ToArgb() -eq $usb.Accent.ToArgb()) 'UX04 aliased USB target retains original category and full status without misleading subtitle'
        } finally {$probe.Dispose()}
        $script:EntryAliases=@{}
        $probe=New-SceneEditorForm -Operation Create -Scene $null
        try {Assert-Ui ($probe.Tag.Next.Items[0].Subtitle -ceq (Get-LocalizedString -Key 'Scenes.EditorUsbChecking')) 'UX04 genuine unaliased USB check remains visible'} finally {$probe.Dispose()}
        $wide=New-LocalSceneRecord -Name ('W'*40) -Icon game -DefaultIntent KeepUnchanged -NextTarget $a -Span 2 -PowerAction Restart
        $probe=New-SceneEditorForm -Operation Edit -Scene $wide
        $tile=New-SceneTile -Scene $wide -X 16 -Y 4 -Width 358 -Scale 1
        try {Assert-Ui ($probe.Tag.Preview.Size -eq $tile.Size -and $tile.Width -eq 358 -and $tile.Height -eq 184 -and $probe.Tag.PreviewTitle.AccessibleName -ceq $wide.name) 'UX02 wide span preview and saved geometry are equal'} finally {$probe.Dispose();$tile.Dispose()}
    } finally {$script:CurrentEntries=$oldEntries;$script:EntryAliases=$oldAliases}
    [void](Set-ActiveLocale -Locale de-DE -Persist)
    $probe=New-SceneEditorForm -Operation Create -Scene $null
    try {
        Assert-Ui ((Get-LocalizedString -Key 'Scenes.SettingsNavigation') -ceq 'Einstellungen' -and (Get-LocalizedString -Key 'Scenes.Action.Edit') -ceq 'Szene bearbeiten' -and (Get-LocalizedString -Key 'Scenes.Action.Duplicate') -ceq 'Szene duplizieren' -and (Get-LocalizedString -Key 'Scenes.Action.Delete') -ceq 'Szene löschen') 'UX13 and UX15 full German icon and status labels'
        Assert-Ui ($probe.Tag.DefaultHint.Text -ceq 'Das bisherige Standard-Startziel bleibt erhalten.') 'UX47 localized German keep hint'
        $probe.Tag.Default.SelectedIndex=1
        Assert-Ui ($probe.Tag.DefaultHint.Text -ceq 'Setzt beim Ausführen den dauerhaften Standard.') 'UX47 localized German concrete hint'
        $probe.Tag.Default.SelectedIndex=0
        Assert-Ui ($probe.Text -ceq 'Szene erstellen' -and $probe.Tag.Save.Text -ceq 'Speichern' -and $probe.Tag.Default.SelectedItem.Label -ceq 'Unverändert lassen' -and $null -eq (Get-UiControl $probe 'SceneEditorOptional') -and $probe.Tag.SelectedLabel.Text -ceq 'Kein Symbol' -and @($probe.Tag.Symbols|Where-Object Checked).Count -eq 1) 'Scene editor German approved terminology'
    } finally {$probe.Dispose()}
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($tabs.Controls['MainView-BootScenes'].Text -ceq 'Start-Szenen' -and $tabs.Controls['MainView-BootTargets'].Text -ceq 'Startziele') 'German tab localization'
    Assert-Ui ($settingsRow.AccessibleName -ceq 'Einstellungen' -and $panel.Controls['SceneLibraryHeading'].AccessibleDescription -ceq (Get-LocalizedString -Key 'Scenes.ExecutionUnavailable')) 'UX28-31 German global hint and compact settings localization'
    [IO.File]::WriteAllText((Get-SceneLibraryPath),'{broken')
    $panel.Tag.Context=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($viewport.Controls['SceneLibraryError'] -and -not $viewport.Controls['SceneEmptyState'] -and -not (Get-UiControl $script:Popup 'SceneEmptyGlyph') -and -not $panel.Controls['SceneCreateButton'].Enabled) 'Corrupt library is not presented as empty or writable'
    Assert-Ui ([IO.File]::ReadAllText((Get-SceneLibraryPath)) -ceq '{broken') 'UI does not overwrite corrupt data'
    [IO.File]::Delete((Get-SceneLibraryPath))
    $panel.Tag.Context=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Update-SceneMainViewLayout -Form $script:Popup
    $emptyText=@($viewport.Controls['SceneEmptyState'].Controls | ForEach-Object {$_.Text}) -join ' '
    Assert-Ui ($emptyText.Contains('Dein Start. Deine Szene.') -and $emptyText.Contains('Erste Szene erstellen')) 'Approved German first-use copy'
    $script:Popup.Hide();$script:Popup.Show();[Windows.Forms.Application]::DoEvents()
    Assert-Ui ($script:ActiveMainView -ceq 'BootScenes' -and $panel.Visible) 'Hide and reopen retain session view'
    Assert-Ui ((Get-UiControl $script:Popup 'SceneFirstButton').Text -ceq 'Erste Szene erstellen') 'German CTA contains no plus'
    # Real regular-dialog layout at both language/DPI combinations.
    $fits=$true;$accessible=$true
    $record=New-LocalSceneRecord -Name 'Fixture' -Icon none -DefaultIntent KeepUnchanged -NextTarget $b -PowerAction Shutdown
    foreach($locale in @('de-DE','en-US')){
        [void](Set-ActiveLocale -Locale $locale -Persist)
        foreach($scale in @(1.0,2.5)){
            $form=New-SceneExecutionConfirmationForm -Record $record
            try {
                Set-LenovoDialogDpiLayout -Form $form -Scale $scale -WorkingArea ([Drawing.Rectangle]::new(0,0,1800,1200))
                $button=$form.Tag.Confirm
                $paintScale=[Math]::Max(0.1,$button.Height/36.0)
                $reserve=2*[Math]::Max(1,[int][Math]::Round(10*$paintScale))+[Math]::Max(1,[int][Math]::Round(16*$paintScale))+[Math]::Max(1,[int][Math]::Round(6*$paintScale))
                $flags=[Windows.Forms.TextFormatFlags]::SingleLine -bor [Windows.Forms.TextFormatFlags]::VerticalCenter -bor [Windows.Forms.TextFormatFlags]::NoPadding -bor [Windows.Forms.TextFormatFlags]::NoPrefix -bor [Windows.Forms.TextFormatFlags]::EndEllipsis
                $graphics=$button.CreateGraphics()
                try {$needed=[Windows.Forms.TextRenderer]::MeasureText($graphics,$button.Text,$button.Font,[Drawing.Size]::new(32767,$button.Height),$flags).Width}
                finally {$graphics.Dispose()}
                $labelFits=($button.Width-$reserve -ge $needed -and $button.Right -le $button.Parent.ClientSize.Width -and $button.Left -ge 0 -and $button.Bottom -le $button.Parent.ClientSize.Height)
                Write-Host "LBS286_V2014_NATIVE locale=$locale scale=$scale fullLabel=$labelFits available=$($button.Width-$reserve) required=$needed"
                $fits=$fits -and $labelFits
                $accessible=$accessible -and ($button.Text -ceq (Get-LocalizedString -Key 'Shutdown.Action') -and $button.AccessibleName -ceq $button.Text -and [object]::ReferenceEquals($form.AcceptButton,$form.CancelButton) -and -not (Get-UiControl $form 'SceneReadinessHeading'))
            } finally {$form.Dispose()}
        }
    }
    Assert-Ui $fits 'UX51 complete localized native power action at 100 and 250 percent'
    Assert-Ui $accessible 'UX51 accessible action and safe Cancel without readiness heading'
    foreach($locale in @('de-DE','en-US')){
        [void](Set-ActiveLocale -Locale $locale -Persist)
        foreach($action in @('Restart','Shutdown')){
            $record=New-LocalSceneRecord -Name 'Fixture' -Icon none -DefaultIntent SetTarget -DefaultTarget $a -NextTarget $b -PowerAction $action
            $form=New-SceneExecutionConfirmationForm -Record $record
            try {
                Assert-Ui ((Get-UiControl $form 'SceneExecutionDefaultValue').Text -ceq (Get-SceneTargetText -Guid $a) -and (Get-UiControl $form 'SceneExecutionNextValue').Text -ceq (Get-SceneTargetText -Guid $b) -and (Get-UiControl $form 'SceneExecutionPowerValue').Text -ceq (Get-LocalizedString -Key ('Scenes.Execution.Power.'+$action))) "UX51 $locale $action exact displayed intent"
                $button=$form.Tag.Confirm
                $glyph=if($action -ceq 'Restart'){'restart'}else{'shutdown'}
                $painted=[Drawing.Bitmap]::new($button.Width,$button.Height)
                $blank=[Drawing.Bitmap]::new($button.Width,$button.Height)
                try {
                    $button.DrawToBitmap($painted,[Drawing.Rectangle]::new(0,0,$button.Width,$button.Height))
                    $actual=$button.Glyph;$button.Glyph=''
                    $button.DrawToBitmap($blank,[Drawing.Rectangle]::new(0,0,$button.Width,$button.Height))
                    $button.Glyph=$actual
                    $delta=0
                    for($y=0;$y -lt $painted.Height;$y++){for($x=0;$x -lt $painted.Width;$x++){
                        if($painted.GetPixel($x,$y).ToArgb() -ne $blank.GetPixel($x,$y).ToArgb()){$delta++}
                    }}
                    Assert-Ui ($actual -ceq $glyph -and $delta -gt 12) "UX59 $locale $action actual native power glyph pixels"
                }finally{$painted.Dispose();$blank.Dispose()}
                $json=ConvertTo-Json -Compress -Depth 6 -InputObject @{Record=$record;BeforeDefaultGuid=$a;IntendedDefaultGuid=$a}
                $state=[pscustomobject]@{PlanJson=$json;Stage='Revalidate';Outcome='';CancelRequested=$false}
                $context=[pscustomobject]@{SceneProgress=$form;SceneReadPhaseStage='Revalidate';SceneState=$state;Confirmed=$true;Stage='post-confirmation'}
                Update-SceneExecutionProgress -Context $context
                $first=$form.Tag.Progress.Tag
                $state.Stage='AfterNext';Update-SceneExecutionProgress -Context $context
                $second=$form.Tag.Progress.Tag
                $state.Stage='Dispatch';$context.Stage='dispatching';Update-SceneExecutionProgress -Context $context
                Assert-Ui ($first -eq 16 -and $second -eq 50 -and $form.Tag.Progress.Tag -eq 83 -and -not $form.Tag.Cancel.Enabled -and -not $form.Tag.Confirm.Enabled -and -not (Get-UiControl $form 'SceneExecutionStage')) "UX56 $locale $action real milestone progress and no stop after dispatch"
            } finally {$form.Dispose()}
        }
    }
    [void](Set-ActiveLocale -Locale de-DE -Persist)
    Invoke-Lbs327ResultTests
    Write-Host "LBS286 SCENE UI TOTAL $script:checks/772"
    if($script:checks -ne 772){exit 1}
} finally {
    if($script:Popup){$script:Popup.Dispose()}
    [IO.Directory]::Delete($dir,$true)
}
