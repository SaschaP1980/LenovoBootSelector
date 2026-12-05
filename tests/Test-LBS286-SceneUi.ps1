#requires -version 5.1
# LBS-286: native production WinForms scene paths, isolated files and no hardware.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=Split-Path -Parent $PSScriptRoot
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
function Start-BackgroundBootRefresh {throw 'UnexpectedRefresh'}
function Set-BootNextTarget {throw 'UnexpectedFirmwareWrite'}
function Start-BootNextSelection {throw 'UnexpectedFirmwareWrite'}
function Set-DefaultGuid {throw 'UnexpectedDefaultWrite'}
function Start-DefaultTargetChange {throw 'UnexpectedDefaultWrite'}
function Restart-Windows {throw 'UnexpectedRestart'}
function Shutdown-Windows {throw 'UnexpectedShutdown'}
function Show-LenovoNoticeDialog {param($Title,$Heading,$Message,$Kind) $cause=$Error[0]; throw ('Unexpected notice: '+$Heading+'; underlying: '+$cause.Exception.Message+'; '+$cause.ScriptStackTrace)}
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
    $script:Popup=New-PopupForm -TargetScale 1
    $script:Popup.Show();[Windows.Forms.Application]::DoEvents()
    $rootPanel=$script:Popup.Controls['PopupRoot'];$panel=$rootPanel.Controls['SceneLibraryPanel']
    $tabs=$rootPanel.Controls['MainViewTabs'];$viewport=$panel.Controls['SceneTileViewport']
    Assert-Ui ($tabs.Visible -and $panel.Visible -and $tabs.Controls.Count -eq 2) 'Actual popup shows two peer tabs and default scene view'
    Assert-Ui (-not $rootPanel.Controls['EntryList'].Visible -and -not $rootPanel.Controls['RestartPanel'].Visible) 'Scene view does not expose manual execution controls'
    Assert-Ui ($rootPanel.Controls['SettingsPanel'].Visible -and $rootPanel.Controls['DefaultPanel'].Visible -and $rootPanel.Controls['FooterPanel'].Visible) 'Shared configuration/default/footer retained'
    Assert-Ui ($viewport.Controls['SceneEmptyState'] -and (Get-UiControl $script:Popup 'SceneFirstButton').Visible) 'Genuine empty library shows first-use action'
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
    Invoke-ModalAction $first {
        param($editor)
        if($editor.Name -cne 'SceneEditor'){throw 'Expected scene editor'}
        $placeholder=Get-UiControl $script:Popup 'SceneInsertionPlaceholder'
        Assert-Ui ($placeholder -and $placeholder.Size -eq $editor.Tag.Preview.Size) 'UX02 draft and reserved tile geometry match'
        Assert-Ui ($placeholder -is [LenovoScenePreviewCard] -and $placeholder.CornerRadius -eq $editor.Tag.Preview.CornerRadius) 'UX03 shared rounded card surface'
        Assert-Ui ($editor.Tag.Save.BackColor.ToArgb() -ne $script:ColorAccent.ToArgb() -and -not $editor.Tag.Save.Enabled) 'UX06 disabled Save is not primary red'
        Assert-Ui ($editor.Tag.PreviewTitle.Text -ceq (Get-LocalizedString -Key 'Scenes.Name') -and $editor.Tag.PreviewTitle.ForeColor.ToArgb() -eq $script:ColorSecondary.ToArgb()) 'UX07 empty title uses muted localized name placeholder'
        Assert-Ui ($editor.Tag.PreviewTitle.Top -eq $editor.Tag.PreviewGlyph.Top -and $editor.Tag.PreviewTitle.Height -eq $editor.Tag.PreviewGlyph.Height -and $editor.Tag.PreviewTitle.TextAlign -eq [Drawing.ContentAlignment]::MiddleLeft) 'UX05 title and glyph share vertical center'
        Assert-Ui ($editor.FormBorderStyle -eq [Windows.Forms.FormBorderStyle]::None -and (Get-UiControl $editor 'SceneEditorHeader').BackColor -eq $script:ColorHeader -and (Get-UiControl $editor 'DialogClose').DialogResult -eq [Windows.Forms.DialogResult]::Cancel) 'Scene editor uses integrated dark dialog header'
        Assert-Ui (@($editor.Tag.PowerButtons).Count -eq 2 -and $editor.Tag.SelectedPowerAction -ceq 'Restart') 'Scene editor exposes two power intents and restart default'
        Assert-Ui ($editor.Tag.Name.Parent.Name -ceq 'SceneEditorNameField' -and $editor.Tag.Name.Left -ge 6 -and $editor.Tag.Name.Top -gt 0 -and $editor.Tag.Name.Parent.Height -lt 36) 'Scene editor name field has real inset and compact height'
        Assert-Ui ($editor.Tag.Root.AutoScrollMinSize.Height -le 690 -and $editor.Tag.Root.Controls['SceneEditorFooter'].Top -ge 488) 'Scene editor uses compact design geometry'
        Assert-Ui ($editor.Tag.Preview.Height -eq 184 -and $editor.Tag.Save.Height -eq 36 -and $editor.CancelButton.Height -eq 36 -and $editor.Tag.Symbols[0].Height -eq 32 -and $editor.Tag.PowerButtons[0].Height -eq 32 -and $editor.Tag.Preview.Bottom -lt $editor.Tag.Save.Parent.Top) 'Scene editor prioritizes preview space and footer hit areas within unchanged footprint'
        Assert-Ui ($editor.Tag.Name.MaxLength -eq 40 -and $editor.Tag.Name.BackColor -ne [Drawing.SystemColors]::Window) 'Scene editor dark bounded name input'
        Assert-Ui (@($editor.Tag.Symbols).Count -eq 7 -and @($editor.Tag.Symbols | Where-Object Checked).Count -eq 1 -and $editor.Tag.SelectedIcon -ceq 'none') 'Scene editor exposes seven mutually exclusive native symbols'
        Assert-Ui (-not $editor.Tag.Save.Enabled -and $editor.Tag.Default.SelectedIndex -eq 0 -and $editor.Tag.Next.SelectedIndex -eq -1) 'Scene editor requires explicit next target'
        $editor.Tag.Name.Text='Gaming'
        Assert-Ui ((Get-UiControl $editor 'SceneEditorCounter').Text -ceq '6 / 40') 'Scene editor counter follows name'
        $symbol=Get-UiControl $editor 'SceneSymbol-game'
        $symbol.Checked=$true
        Assert-Ui ($editor.Tag.SelectedIcon -ceq 'game' -and @($editor.Tag.Symbols | Where-Object Checked).Count -eq 1) 'Scene editor symbol selection updates draft'
        Assert-Ui ($editor.Tag.Default -is [LenovoSceneTargetSelector] -and $editor.Tag.Next -is [LenovoSceneTargetSelector]) 'Scene editor replaces native combo chrome with dark selectors'
        Assert-Ui ($editor.Tag.Name.Font.SizeInPoints -eq 10 -and $editor.Tag.Next.TitleFont.SizeInPoints -eq 10 -and $editor.Tag.Next.SubtitleFont.SizeInPoints -eq 9 -and $editor.Tag.PreviewTitle.Font.SizeInPoints -eq 11) 'Scene editor refined typography'
        Assert-Ui (-not $editor.Tag.Default.TitleFont.Bold -and $editor.Tag.Next.TitleFont.Bold -and (Get-UiControl $editor 'SceneEditorDefaultHint').Text -ceq (Get-LocalizedString -Key 'Scenes.EditorDefaultHint') -and (Get-UiControl $editor 'SceneEditorNextHint').Text -ceq (Get-LocalizedString -Key 'Scenes.EditorNextHint')) 'Persistent and one-shot targets have distinct hierarchy and guidance'
        Assert-Ui ($null -eq $editor.Tag.Default.SelectedItem.Guid) 'Scene editor keep-unchanged choice retains null target'
        Assert-Ui ($editor.Tag.Next.Height -eq 42 -and $editor.Tag.Next.AccessibleRole -eq [Windows.Forms.AccessibleRole]::ComboBox) 'Scene editor selector uses two-line accessible field'
        Assert-Ui ($editor.Tag.Next.Items[0].Guid -ceq '{bbbbbbbb-2222-2222-2222-222222222222}' -and $editor.Tag.Next.Items[1].Guid -ceq '{aaaaaaaa-1111-1111-1111-111111111111}' -and $editor.Tag.Default.Items[1].Guid -ceq $editor.Tag.Next.Items[0].Guid) 'Scene editor uses persisted order including hidden entries'
        Assert-Ui ($editor.Tag.Next.Items[1].Subtitle -ceq (Get-LocalizedString -Key 'Boot.OtherTarget') -and -not $editor.Tag.Next.Items[1].Label.Contains((Get-LocalizedString -Key 'Boot.UsbChecking')) -and $editor.Tag.Next.Items[0].Subtitle -ceq 'Linux inventory') 'UX04 unproven USB caption is not assigned to unrelated Windows target'
        Assert-Ui ($editor.Tag.Next.Items[0].Accent.ToArgb() -eq $script:ColorCyan.ToArgb() -and $editor.Tag.Next.Items[1].Accent.ToArgb() -eq $script:ColorBlue.ToArgb()) 'Scene editor retains category-specific ink'
        Assert-Ui ($editor.Tag.Next.Items[0].Hidden -and -not $editor.Tag.Next.Items[1].Hidden -and $editor.Tag.Next.Items[0].Label.Contains((Get-LocalizedString -Key 'Scenes.HiddenInTargets'))) 'Scene editor hidden state remains accessible'
        $originalInk=$editor.Tag.Next.Items[0].Accent
        $expectedInk=[Drawing.Color]::FromArgb([int][Math]::Round($originalInk.R*0.5,[MidpointRounding]::AwayFromZero),[int][Math]::Round($originalInk.G*0.5,[MidpointRounding]::AwayFromZero),[int][Math]::Round($originalInk.B*0.5,[MidpointRounding]::AwayFromZero))
        Assert-Ui ($editor.Tag.Next.Items[0].DisplayAccent.ToArgb() -eq $expectedInk.ToArgb() -and $editor.Tag.Next.Items[1].DisplayAccent.ToArgb() -eq $script:ColorBlue.ToArgb()) 'Scene editor hidden category RGB exactly half brightness'
        $editor.Tag.Next.OpenChoices()
        [Windows.Forms.Application]::DoEvents()
        Assert-Ui ($editor.Tag.Next.DropDownVisible -and $editor.Tag.Next.ChoiceButtons.Count -eq 2 -and $editor.Tag.Next.ChoiceButtons[0].Enabled -and $editor.Tag.Next.ChoiceButtons[0].AccessibleName.Contains((Get-LocalizedString -Key 'Scenes.HiddenInTargets'))) 'Scene editor real dark dropdown keeps hidden row selectable'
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
        Assert-Ui ($editor.Tag.PreviewGlyph.Tag -ceq 'game' -and $editor.Tag.PreviewGlyph.Visible -and $editor.Tag.PreviewTitle.Text -ceq 'Gaming' -and $editor.Tag.Preview.Controls.Count -eq 12 -and $editor.Tag.PreviewGlyph.Width -eq 28) 'Scene editor live preview renders selected symbol and structured title'
        Assert-Ui ($editor.Tag.Preview -is [LenovoScenePreviewCard] -and $editor.Tag.Preview.CornerRadius -eq 6 -and $editor.Tag.PreviewGlyph.Bottom -lt $editor.Tag.Preview.DividerY) 'Scene preview rounded corner and separated glyph geometry'
        Assert-Ui ($editor.Tag.PreviewDefault.Bottom -lt (Get-UiControl $editor 'SceneEditorPreviewNextLabel').Top -and $editor.Tag.PreviewNext.Bottom -lt $editor.Tag.Preview.PowerDividerY -and $editor.Tag.PreviewPowerGlyph.Top -gt $editor.Tag.Preview.PowerDividerY -and $editor.Tag.PreviewNext.Font.Size -gt $editor.Tag.PreviewPower.Font.Size -and -not $editor.Tag.PreviewPower.Font.Bold -and $editor.Tag.PreviewPowerGlyph.Tag -ceq 'restart') 'Scene preview has spaced default and next groups and a distinct power glyph row'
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
        Assert-Ui ($placeholder -and $placeholder.Bounds -eq [Drawing.Rectangle]::new(16,4,175,184) -and $dim[0].HighlightedRowBounds -eq $placeholder.RectangleToScreen($placeholder.ClientRectangle)) 'Scene editor first insertion uses future tile position'
        $bitmap=[Drawing.Bitmap]::new($placeholder.Width,$placeholder.Height)
        try {
            $placeholder.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$bitmap.Width,$bitmap.Height))
            Assert-Ui (-not $placeholder.TabStop -and $placeholder.Controls.Count -eq 2 -and $placeholder.Controls['SceneReservedTitle'].Text -ceq (Get-LocalizedString -Key 'Scenes.New') -and $placeholder.Controls['SceneReservedDetail'].Text -ceq (Get-LocalizedString -Key 'Scenes.CardReserved') -and $bitmap.GetPixel(0,0).ToArgb() -ne $bitmap.GetPixel(20,20).ToArgb()) 'UX08 reserved position has localized text and rounded raster, not loading skeleton'
        } finally {$bitmap.Dispose()}
        Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Scenes.Count -eq 0) 'Scene editor insertion placeholder is never persisted'
        $powerBitmaps=@(foreach($button in $editor.Tag.PowerButtons){
            $bitmap=[Drawing.Bitmap]::new($button.Width,$button.Height)
            $button.DrawToBitmap($bitmap,[Drawing.Rectangle]::new(0,0,$bitmap.Width,$bitmap.Height))
            $bitmap
        })
        try {
            $checkedInk=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::HighlightText}else{[LenovoInteractionPalette]::Hover}
            $x=$editor.Tag.PowerButtons[1].Width-14
            $y=[int]($editor.Tag.PowerButtons[1].Height/2)
            Assert-Ui ($powerBitmaps[1].GetPixel($x,$y).ToArgb() -eq $checkedInk.ToArgb() -and $powerBitmaps[0].GetPixel($x,$y).ToArgb() -ne $checkedInk.ToArgb()) 'Native power choices paint a selected radio dot only for the checked intent'
        } finally {foreach($bitmap in $powerBitmaps){$bitmap.Dispose()}}
        (Get-UiControl $editor 'ScenePower-Shutdown').Checked=$true
        Assert-Ui ($editor.Tag.SelectedPowerAction -ceq 'Shutdown' -and $editor.Tag.PreviewPower.Text.Contains((Get-LocalizedString -Key 'Scenes.Power.Shutdown')) -and $editor.Tag.PreviewPowerGlyph.Tag -ceq 'shutdown' -and @($editor.Tag.PowerButtons | Where-Object Checked).Count -eq 1) 'Scene editor shutdown selection updates live preview'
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
        Assert-Ui (@($draftActions | Where-Object {$_.Enabled -or $_.TabStop -or $_.Text -ne '' -or $_.FlatAppearance.BorderSize -ne 0 -or $_.ForeColor.ToArgb() -ne [LenovoInteractionPalette]::Disabled.ToArgb()}).Count -eq 0) 'UX16 disabled draft uses muted frameless icons'
        $script:DraftActionBounds=@($draftActions | ForEach-Object {$_.Bounds.ToString()}) -join '|'
        Assert-Ui ((Get-UiControl $editor 'SceneEditorNextLabel').Top-(Get-UiControl $editor 'SceneEditorDefaultHint').Bottom -ge 8 -and (Get-UiControl $editor 'SceneEditorPowerLabel').Top-(Get-UiControl $editor 'SceneEditorNextHint').Bottom -ge 16) 'UX18 target guidance has increased group spacing'
        $editor.Tag.Save.PerformClick()
    }
    $ctx=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui ($ctx.Scenes.Count -eq 1 -and $ctx.Scenes[0].name -ceq 'Gaming' -and $ctx.Scenes[0].nextTarget -ceq $b) 'First-use actual editor saves hidden target'
    Assert-Ui ($ctx.Scenes[0].defaultIntent -ceq 'KeepUnchanged' -and $null -eq $ctx.Scenes[0].defaultTarget) 'Default intent is independent'
    Assert-Ui ($viewport.Controls.Count -eq 1 -and $viewport.Controls[0].Name -ceq 'SceneTile') 'Saved tile replaces empty state'
    $saved=$viewport.Controls[0]
    $savedBounds=@(foreach($k in @('SceneEditorPreviewName','SceneEditorPreviewGlyph','SceneEditorPreviewDefault','SceneEditorPreviewNext','SceneEditorPreviewPower')){$saved.Controls[$k].Bounds.ToString()}) -join '|'
    Assert-Ui ($saved -is [LenovoScenePreviewCard] -and $saved.Size -eq $script:DraftCardBounds -and $savedBounds -ceq $script:DraftCardContentBounds -and $saved.Controls['SceneEditorPreviewPower'].Text -ceq (Get-LocalizedString -Key 'Scenes.Power.Shutdown')) 'UX02 saved and draft share exact content layout and actual power intent'
    Assert-Ui ($ctx.Scenes[0].icon -ceq 'game') 'Scene editor saves selected symbol without changing identity semantics'
    Assert-Ui ($ctx.Scenes[0].powerAction -ceq 'Shutdown') 'Scene editor saves shutdown intent locally'
    $one=$ctx.Scenes[0].id
    $before=$ctx.Token
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Edit'] {
        param($editor)
        $state=$editor.Tag
        $status=$state.Preview.Controls['SceneCardStatus']
        Assert-Ui (-not $state.Save.Enabled) 'UX17 unchanged edit disables Save'
        Assert-Ui ($status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardUnchanged')) 'UX17 unchanged edit status'
        $state.Name.Text=' Gaming '
        Assert-Ui (-not $state.Save.Enabled) 'UX17 normalized whitespace is not a change'
        $state.Name.Text='Gaming!'
        Assert-Ui ($state.Save.Enabled -and $status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardDirty')) 'UX17 changed valid name enables Save and dirty status'
        $state.Name.Text=''
        Assert-Ui (-not $state.Save.Enabled -and $status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardDirty')) 'UX17 invalid dirty edit cannot save'
        $state.Name.Text='Gaming'
        Assert-Ui (-not $state.Save.Enabled -and $status.Text -ceq (Get-LocalizedString -Key 'Scenes.CardUnchanged')) 'UX17 reverted name disables Save'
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
    Assert-Ui ($saved.Controls['SceneCardStatus'].Text -ceq (Get-LocalizedString -Key 'Scenes.CardStored') -and $saved.Controls['SceneCardStatus'].Top -gt $saved.StatusDividerY -and $saved.Controls['SceneEditorPreviewPower'].Bottom -le $saved.StatusDividerY) 'UX15 separated informational status'
    Assert-Ui ($saved.Controls['SceneEditorPreviewName'].Font.Bold -and -not $saved.Controls['SceneEditorPreviewNext'].Font.Bold -and $saved.Controls['SceneEditorPreviewNext'].Font.Size -gt $saved.Controls['SceneEditorPreviewPower'].Font.Size) 'UX19 distinct title next target and power typography'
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
        Assert-Ui ($placeholder -and $placeholder.Bounds -eq [Drawing.Rectangle]::new(199,4,175,184)) 'Scene editor new scene insertion follows ordered grid packing'
        $editor.CancelButton.PerformClick()
    }
    Assert-Ui (-not (Get-UiControl $script:Popup 'SceneInsertionPlaceholder') -and $viewport.Controls.Count -eq 1 -and (Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'Scene editor insertion cancellation restores grid and exact bytes'
    Invoke-ModalAction $viewport.Controls[0].Controls['SceneAction-Duplicate'] {
        param($editor)
        if($editor.Tag.Name.Text -cne 'Gaming'){throw 'Duplicate did not retain name'}
        Assert-Ui ($editor.Tag.Save.Enabled -and $editor.Tag.Preview.Controls['SceneCardStatus'].Text -ceq (Get-LocalizedString -Key 'Scenes.CardDraft')) 'UX17 identical duplicate remains saveable'
        Assert-Ui ($editor.Tag.SelectedPowerAction -ceq 'Shutdown') 'Scene editor duplicate retains saved power intent'
        $placeholder=Get-UiControl $script:Popup 'SceneInsertionPlaceholder'
        Assert-Ui ($placeholder -and $placeholder.Bounds -eq [Drawing.Rectangle]::new(199,4,175,184)) 'Scene editor duplicate connector targets future copy'
        $editor.Tag.Save.PerformClick()
    }
    $ctx=Get-SceneLibraryContext (Get-SceneLibraryPath)
    Assert-Ui ($ctx.Scenes.Count -eq 2 -and $ctx.Scenes[0].name -ceq $ctx.Scenes[1].name -and $ctx.Scenes[1].id -cne $one) 'Actual duplicate permits identical display names'
    Assert-Ui ($viewport.Controls[0].Top -eq $viewport.Controls[1].Top -and $viewport.Controls[0].Right -lt $viewport.Controls[1].Left) 'Two-column card layout'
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
    Invoke-ModalAction $viewport.Controls[1].Controls['SceneAction-Delete'] {param($dialog) $dialog.CancelButton.PerformClick()}
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'Delete cancellation has no effects'
    Invoke-ModalAction $viewport.Controls[1].Controls['SceneAction-Delete'] {
        param($dialog)
        $confirm=$dialog.Controls[0].Controls | Where-Object {$_ -is [Windows.Forms.Button] -and $_.DialogResult -eq [Windows.Forms.DialogResult]::OK} | Select-Object -First 1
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
    $before=$ctx.Token
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 2.5)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($tabs.Top -eq 150 -and $tabs.Height -eq 70 -and $viewport.Controls[0].Width -eq 438) '250 percent scale uses design geometry'
    [void](Set-PopupDpiLayoutScale -Form $script:Popup -Scale 1)
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($tabs.Top -eq 60 -and $tabs.Height -eq 28 -and $viewport.Controls[0].Width -eq 175) 'Round-trip DPI does not accumulate scaling'
    Assert-Ui ((Get-SceneLibraryContext (Get-SceneLibraryPath)).Token -ceq $before) 'DPI changes do not write scene data'
    $settings=New-ConfigurationPopup
    try {
        $combo=$settings.Tag.Body.Controls['StartupViewChoice']
        Assert-Ui ($combo -and $combo.Items.Count -eq 3 -and $combo.SelectedItem.Id -ceq 'BootScenes') 'Actual settings UI exposes three startup policies'
        $combo.SelectedIndex=1
        $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
        [void]$combo.GetType().GetMethod('OnSelectionChangeCommitted',$flags).Invoke($combo,@([EventArgs]::Empty))
        Assert-Ui ((Get-AppMainViewPreferences).startupView -ceq 'BootTargets' -and $script:ActiveMainView -ceq 'BootScenes') 'Settings control persists next-session policy without switching current view'
    } finally {$settings.Dispose()}
    $probe=New-SceneEditorForm -Operation Create -Scene $null
    try {
        $area=[Drawing.Rectangle]::new(0,0,1100,850)
        Set-LenovoDialogDpiLayout -Form $probe -Scale 2.5 -WorkingArea $area
        Complete-SceneEditorDpiLayout -Form $probe -Scale 2.5 -WorkingArea $area
        $icons=@(foreach($op in @('Edit','Duplicate','Delete')){$probe.Tag.Preview.Controls['SceneAction-'+$op]})
        Assert-Ui ($icons[0].Width -eq 70 -and $icons[0].Height -eq 70 -and [Math]::Abs($icons[0].Left+$icons[2].Right-$probe.Tag.Preview.Width) -le 2 -and $icons[2].Bottom -le $probe.Tag.Preview.Height) 'UX13 centered icon group scales to 250 percent'
        Assert-Ui ($probe.Tag.Preview.Height -eq 460 -and $probe.Tag.PreviewPowerGlyph.Top -gt $probe.Tag.Preview.PowerDividerY -and $probe.Tag.Save.Height -eq 90 -and $probe.Tag.PowerButtons[0].Height -eq 80) 'Scene editor preview and footer preserve scaled spacing at 250 percent'
        Assert-Ui ($probe.ClientSize.Height -le $area.Height -and $probe.ClientSize.Width -le $area.Width -and $probe.Tag.Root.AutoScroll -and $probe.Tag.Root.AutoScrollMinSize.Height -eq 1725 -and $probe.Tag.Preview.CornerRadius -eq 15 -and $probe.Tag.Name.Parent.Width -eq 895 -and $probe.Tag.Name.Left -ge 15) 'Scene editor 250 percent layout retains scroll access on constrained work area'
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
        Assert-Ui ((Get-LocalizedString -Key 'Scenes.CardStored') -ceq 'Noch nicht ausführbar' -and (Get-LocalizedString -Key 'Scenes.Action.Edit') -ceq 'Szene bearbeiten' -and (Get-LocalizedString -Key 'Scenes.Action.Duplicate') -ceq 'Szene duplizieren' -and (Get-LocalizedString -Key 'Scenes.Action.Delete') -ceq 'Szene löschen') 'UX13 and UX15 full German icon and status labels'
        Assert-Ui ($probe.Text -ceq 'Szene erstellen' -and $probe.Tag.Save.Text -ceq 'Speichern' -and $probe.Tag.Default.SelectedItem.Label -ceq 'Unverändert lassen' -and (Get-UiControl $probe 'SceneEditorOptional').Text -ceq 'Optional') 'Scene editor German approved terminology'
    } finally {$probe.Dispose()}
    Update-SceneMainViewLayout -Form $script:Popup
    Assert-Ui ($tabs.Controls['MainView-BootScenes'].Text -ceq 'Start-Szenen' -and $tabs.Controls['MainView-BootTargets'].Text -ceq 'Startziele') 'German tab localization'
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
    Write-Host "LBS286 SCENE UI TOTAL $script:checks/128"
    if($script:checks -ne 128){exit 1}
} finally {
    if($script:Popup){$script:Popup.Dispose()}
    [IO.Directory]::Delete($dir,$true)
}
