#requires -version 5.1
# LBS-181: real WinForms and isolated settings file persistence; no system writes.
$ErrorActionPreference='Stop'
$VerbosePreference='Continue'
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
$root=Split-Path -Parent $PSScriptRoot
$template=[IO.File]::ReadAllText((Join-Path $root 'src\App\LenovoBootSelector.template.ps1'))
$prefix='Add-Type -TypeDefinition @"'
$begin=$template.IndexOf($prefix,[StringComparison]::Ordinal)+$prefix.Length
$end=$template.IndexOf('"@ -ReferencedAssemblies System.Windows.Forms,System.Drawing',$begin,[StringComparison]::Ordinal)
if ($begin -lt $prefix.Length -or $end -lt $begin) {throw 'Missing canonical WinForms types'}
Add-Type -TypeDefinition ($template.Substring($begin,$end-$begin)) -ReferencedAssemblies System.Windows.Forms,System.Drawing,Accessibility
foreach ($rel in @('src\Core\EntryPreferences.ps1','src\Core\Localization.ps1','src\Core\BootNextSelectionState.ps1','src\UI\BootEntryList.ps1','src\UI\BootEntryRows.ps1','src\UI\PopupDpiLayout.ps1','src\UI\PopupComposition.ps1','src\UI\ManageEntriesState.ps1','src\UI\ManageEntries.ps1','src\UI\Dialogs.ps1','src\Infrastructure\SettingsRepository.ps1','src\Application\SettingsService.ps1')) {. (Join-Path $root $rel)}
$script:checks=0
function Check([string]$Name,[bool]$Pass) {
    if (-not $Pass) {throw "LBS181 FAIL: $Name"}
    $script:checks++
    Write-Host "PASS LBS181 $Name"
}
function Get-LocalizedString {param([string]$Key,$Values) Get-LocalizedStringCore -Key $Key -Locale $script:Locale -Values $Values}
function Get-CurrentSystemFunctionsCapabilities { [pscustomobject]@{CanManageEntries=$script:manageAllowed;CanSetBootNext=$true} }
function Get-EntryAlias {param([string]$Guid,[switch]$UseManageDraft)
    $map=if ($UseManageDraft) {$script:ManageEntryAliases} else {$script:EntryAliases}
    if ($map -and $map.ContainsKey($Guid)) {return [string]$map[$Guid]}
    return ''
}
function Get-EntryDisplayTitle {param($Entry,[switch]$UseManageDraft)
    $alias=Get-EntryAlias -Guid ([string]$Entry.Guid) -UseManageDraft:$UseManageDraft
    if ($alias) {return $alias}
    return [string]$Entry.Title
}
function Update-DefaultUi {}
function Update-RestartTargetUi {}
function Update-MaintenanceUi {}
function Update-RefreshButtonVisual {}
$script:fixtureSave = (Get-Command Save-AppSettings).ScriptBlock
function Save-AppSettings { & $script:fixtureSave; $script:saveCalls++ }
function Test-BackgroundRefreshActive {param($State) return [bool]$State.Active}
function Start-BootNextSelection {throw 'Unexpected BootNext action'}
function Get-EntryByGuid {param([string]$Guid) $script:CurrentEntries | Where-Object Guid -eq $Guid | Select-Object -First 1}
function Get-Row([string]$Guid) {
    $script:Popup.Controls.Find('BootRow',$true) | Where-Object { [string]$_.Tag -eq $Guid } | Select-Object -First 1
}
function Dispatch-Key($Control,[Windows.Forms.Keys]$Key,[string]$Phase) {
    $flags=[Reflection.BindingFlags]::Instance -bor [Reflection.BindingFlags]::NonPublic
    $method=$Control.GetType().GetMethod("OnKey$Phase",$flags)
    $event=[Windows.Forms.KeyEventArgs]::new($Key)
    [void]$method.Invoke($Control,[object[]]@($event))
    [Windows.Forms.Application]::DoEvents()
}
function Press-Key($Control,[Windows.Forms.Keys]$Key) {
    Dispatch-Key $Control $Key Down
    if (-not $Control.IsDisposed) {Dispatch-Key $Control $Key Up}
}
$script:ColorRow=[Drawing.Color]::FromArgb(31,31,31)
$script:ColorHeader=[Drawing.Color]::FromArgb(24,24,24)
$script:ColorSurface=[Drawing.Color]::FromArgb(32,32,32)
$script:ColorBackground=[Drawing.Color]::FromArgb(29,29,29)
$script:ColorPrimary=[Drawing.Color]::White
$script:ColorSecondary=[Drawing.Color]::FromArgb(175,175,175)
$script:ColorAccent=[Drawing.Color]::Red
$script:ColorSelectedRow=[Drawing.Color]::FromArgb(64,31,29)
$script:ColorHover=[Drawing.Color]::FromArgb(42,42,42)
$script:ColorWarning=[Drawing.Color]::Orange
$script:AppVersion='1.8.0.0'
$script:BootTypeToolTip=$null

function Prepare-LenovoDialogDpiLayout {
    param([Windows.Forms.Form]$Form,$Owner,[string]$Role)
    Set-LenovoDialogDpiLayout -Form $Form -Scale $script:Scale -WorkingArea ([Drawing.Rectangle]::new(0,0,800,600))
}
function Show-LenovoOwnedDialog {
    param([Windows.Forms.Form]$Form,$Owner)
    $script:modalCalls++
    $script:modalFailure=$null
    $Form.Add_Shown({
        param($sender,$eventArgs)
        try {
            $sh=$sender.Controls[0].Tag
            $cancel=$sender.Controls.Find('ManageResetCancel',$true)[0]
            $confirm=$sender.Controls.Find('ManageResetConfirm',$true)[0]
            $x=$sender.Controls.Find('DialogClose',$true)[0]
            $changes=$sender.Controls.Find('DialogChangesBlock',$true)[0]
            $retained=$sender.Controls.Find('DialogRetainedBlock',$true)[0]
            $value=$sender.Controls.Find('DialogChangesBody',$true)[0]
            $note=$sender.Controls.Find('DialogMessage',$true)[0]
            Check 'safe native dialog defaults' ($sender.CancelButton -eq $cancel -and $sender.AcceptButton -eq $cancel -and $cancel.Focused -and $x.DialogResult -eq [Windows.Forms.DialogResult]::No)
            Check 'two contiguous semantic blocks, measured note and bounded dialog' ($changes.Tag.Accent.Height -eq $changes.Height -and $retained.Tag.Accent.Height -eq $retained.Height -and
                $changes.ClientRectangle.Contains($value.Bounds) -and $changes.Bottom -le $retained.Top -and $retained.Bottom -le $note.Top -and
                $sh.Footer.ClientRectangle.Contains($cancel.Bounds) -and $sh.Footer.ClientRectangle.Contains($confirm.Bounds) -and $sh.Header.ClientRectangle.Contains($x.Bounds))
            Check 'localized exact count rows' ($value.Text.Contains((Get-LocalizedString -Key 'Manage.ResetOrder' -Values @{Count=$script:expected.MovedCount;Stored=$script:expected.OrderCount})) -and
                $value.Text.Contains((Get-LocalizedString -Key 'Manage.ResetHidden' -Values @{Count=$script:expected.HiddenCount})) -and
                $value.Text.Contains((Get-LocalizedString -Key 'Manage.ResetAliases' -Values @{Count=$script:expected.AliasCount})) -and
                $(if ($script:expected.UnavailableCount) {$value.Text.Contains((Get-LocalizedString -Key 'Manage.ResetUnavailable' -Values @{Count=$script:expected.UnavailableCount}))} else {-not $value.Text.Contains((Get-LocalizedString -Key 'Manage.ResetUnavailable' -Values @{Count=0})) -and $value.Text -notmatch '\{Count\}'}) -and
                $note.Text -ceq (Get-LocalizedString -Key 'Manage.ResetSaveNote'))
            switch ($script:modalAction) {
                'X' { $x.PerformClick() }
                'Escape' {
                    [void]$confirm.Focus()
                    $method=[Windows.Forms.Control].GetMethod('ProcessDialogKey',[Reflection.BindingFlags]'Instance,NonPublic')
                    [void]$method.Invoke($confirm,@([Windows.Forms.Keys]::Escape))
                }
                'Cancel' { $cancel.PerformClick() }
                'Drift' { $script:CurrentEntries=@($script:CurrentEntries[2],$script:CurrentEntries[1],$script:CurrentEntries[0]);$confirm.PerformClick() }
                'EntryDrift' { $script:CurrentEntries=@($script:CurrentEntries[0],$script:CurrentEntries[1]);$confirm.PerformClick() }
                'DraftDrift' { $script:ManageEntryAliases['boot-0']='Changed while open';$confirm.PerformClick() }
                'Confirm' { $confirm.PerformClick() }
                default { throw 'Unknown test action' }
            }
        } catch { $script:modalFailure=$_ }
        finally { if ($sender.DialogResult -eq [Windows.Forms.DialogResult]::None) {$sender.DialogResult=[Windows.Forms.DialogResult]::Cancel} }
    })
    $result=$Form.ShowDialog($Owner)
    if ($script:modalFailure) {throw $script:modalFailure}
    return $result
}
function Check-Preview([string]$Name,[string]$Order) {
    $rows=@($script:Popup.Controls.Find('BootRow',$true) | Sort-Object Top)
    Check $Name (($rows.Tag -join ',') -ceq $Order -and @($rows | Where-Object {$_.Controls['BootTitleLabel'].Text -cne ('Target '+([string]$_.Tag).Substring(5))}).Count -eq 0)
}
$pureSource=@([pscustomobject]@{Guid='a'},[pscustomobject]@{Guid='b'})
$plan=New-ManageResetPlanCore -Source $pureSource -Draft (New-ManageDraftSnapshotCore -Order @('a','b') -Hidden @() -Aliases @{})
Check 'stored order identical to current sequence is still an explicit preference' ($plan.HasChanges -and $plan.MovedCount -eq 0 -and $plan.OrderCount -eq 2)
$plan=New-ManageResetPlanCore -Source $pureSource -Draft (New-ManageDraftSnapshotCore -Order @('stale') -Hidden @('stale') -Aliases @{stale='Alias'})
Check 'stale-only preference counts once across three categories' ($plan.HasChanges -and $plan.MovedCount -eq 0 -and $plan.UnavailableCount -eq 1 -and $plan.OrderCount -eq 1 -and $plan.HiddenCount -eq 1 -and $plan.AliasCount -eq 1)
$plan=New-ManageResetPlanCore -Source $pureSource -Draft (New-ManageDraftSnapshotCore -Order @() -Hidden @() -Aliases @{})
Check 'canonical empty preference is not a change' (-not $plan.HasChanges -and $plan.UnavailableCount -eq 0)
foreach ($locale in @('de-DE','en-US')) {
    foreach ($scale in @(1.0,2.5)) {
        $script:Locale=$locale; $script:Scale=$scale
        $script:saveCalls=0; $script:modalCalls=0
        $script:manageAllowed=$true; $script:SystemStatusLastRefresh='success'
        $script:SettingsLoadState=$null; $script:BackgroundRefreshState=$null
        $script:IsManageEntriesMode=$false; $script:ManageUndoHistory=$null
        $script:ManageLastDragUtc=[datetime]::MinValue
        $script:EntryOrder=@('boot-2','missing','boot-0','boot-1')
        $script:HiddenEntryGuids=@('boot-1','missing')
        $script:EntryAliases=@{'boot-0'='Alias';'missing'='Absent';'other-missing'='Other'}
        $script:DefaultGuid='default-sentinel';$script:SelectedGuid='selected-sentinel';$script:BootNextPendingGuid='pending-sentinel'
        $script:UiLocale=$locale;$script:LocalePreferenceSource='user';$script:LegacyDefaultGuid='legacy-default-sentinel'
        $script:SettingsDir=Join-Path ([IO.Path]::GetTempPath()) ('lbs181-'+[guid]::NewGuid().ToString('N'))
        $script:SettingsPath=Join-Path $script:SettingsDir 'settings.json'
        $script:CurrentEntries=@(0..2 | ForEach-Object {
            [pscustomobject]@{Guid="boot-$_";Title="Target $_";Subtitle="Description $_";RawDescription="Target $_";Symbol='*';Accent=[Drawing.Color]::Red;TypeTooltip=''}
        })
        $baseline=New-ManageDraftSnapshotCore -Order $script:EntryOrder -Hidden $script:HiddenEntryGuids -Aliases $script:EntryAliases
        $originalEntries=@($script:CurrentEntries)
        $form=[LenovoCompositedPopup]::new()
        try {
            & $script:fixtureSave
            $baselineBytes=[IO.File]::ReadAllBytes($script:SettingsPath)
            $baselineHash=(Get-FileHash -LiteralPath $script:SettingsPath -Algorithm SHA256).Hash
            $script:Popup=$form
            $form.StartPosition=[Windows.Forms.FormStartPosition]::Manual
            $form.Location=[Drawing.Point]::new(5,5)
            $form.ClientSize=[Drawing.Size]::new(390,672)
            Initialize-PopupDpiLayout -Form $form
            $panel=[Windows.Forms.Panel]::new();$panel.Name='PopupRoot';$panel.Size=$form.ClientSize
            $form.Controls.Add($panel)
            Add-PopupHeaderSection -Root $panel
            Add-PopupBootEntryListSection -Root $panel
            Add-PopupManageEntriesSection -Root $panel
            Complete-PopupDpiLayout -Form $form -Scale $scale
            $form.Show();[Windows.Forms.Application]::DoEvents()
            Update-PopupRows -Reason 'reset-fixture'
            $reset=$form.Controls.Find('ManageResetButton',$true)[0]
            $version=$form.Controls.Find('ManageVersionLabel',$true)[0]
            $undo=$form.Controls.Find('ManageUndoButton',$true)[0]
            $cancel=$form.Controls.Find('ManageCancelButton',$true)[0]
            $save=$form.Controls.Find('ManageSaveButton',$true)[0]
            Check 'reset not visible outside Manage' (-not $reset.Visible)
            Start-ManageEntriesMode
            $plan=Get-ManageResetPlan
            Check 'exact saved raw order including stale ID; no accidental dirty state' ((Test-ManageDraftSnapshotEqualCore $baseline (Get-ManageDraftSnapshot)) -and -not $save.Enabled -and $reset.Enabled -and $reset.Visible)
            Check 'combined counts distinguish current changed positions from stored order and deduplicate unavailable IDs' ($plan.OrderCount -eq 4 -and $plan.MovedCount -eq 3 -and $plan.HiddenCount -eq 2 -and $plan.AliasCount -eq 3 -and $plan.UnavailableCount -eq 2)
            Check 'footer position and original viewport/action row' ($reset.Parent.Name -eq 'ManageFooter' -and $reset.Left -eq [int][Math]::Round(16*$scale) -and $reset.Right -lt $version.Left -and
                $reset.Parent.ClientRectangle.Contains($reset.Bounds) -and $form.Controls.Find('EntryList',$true)[0].Height -eq [int][Math]::Round(508*$scale) -and $reset.InlineAction -and $reset.TabStop)
            $bmp=[Drawing.Bitmap]::new(8,8)
            try {
                $bmp.SetResolution([single](96*$scale),[single](96*$scale));$g=[Drawing.Graphics]::FromImage($bmp)
                try {Check 'localized reset label fits beside version' ($g.MeasureString($reset.Text,$reset.Font).Width -lt $reset.Width -and $reset.AccessibleName -ceq $reset.Text)} finally {$g.Dispose()}
            } finally {$bmp.Dispose()}
            $flags=[Reflection.BindingFlags]'Instance,NonPublic'
            $enter=[Windows.Forms.Control].GetMethod('OnMouseEnter',$flags)
            $leave=[Windows.Forms.Control].GetMethod('OnMouseLeave',$flags)
            [void]$leave.Invoke($reset,@([EventArgs]::Empty))
            $idle=$reset.ForeColor; $surface=$reset.BackColor
            [void]$enter.Invoke($reset,@([EventArgs]::Empty))
            Check 'shared inline hover ink and unchanged surface' ($(if ([Windows.Forms.SystemInformation]::HighContrast) {$reset.ForeColor -eq $idle} else {$reset.ForeColor -eq [LenovoInteractionPalette]::Hover}) -and $reset.FlatAppearance.MouseOverBackColor -eq $surface)
            [void]$leave.Invoke($reset,@([EventArgs]::Empty))
            Check 'hover restores normal ink' ($reset.ForeColor -eq $idle)
            [void]$cancel.Focus()
            $tab=[Windows.Forms.Control].GetMethod('ProcessDialogKey',$flags)
            [void]$tab.Invoke($cancel,@([Windows.Forms.Keys]::Tab))
            Check 'native footer Tab reaches reset after disabled Save' ($reset.Focused)
            foreach ($action in @('Cancel','X','Escape')) {
                $script:modalAction=$action;$script:expected=Get-ManageResetPlan
                $reset.PerformClick()
                Check "$action is pure draft and persistence no-op" ((Test-ManageDraftSnapshotEqualCore $baseline (Get-ManageDraftSnapshot)) -and $script:ManageUndoHistory.Count -eq 0 -and $script:saveCalls -eq 0 -and -not $save.Enabled)
            }
            $script:modalAction='Drift';$script:expected=Get-ManageResetPlan;$reset.PerformClick()
            Check 'same GUID set but changed source order invalidates confirmation' ((Test-ManageDraftSnapshotEqualCore $baseline (Get-ManageDraftSnapshot)) -and $script:ManageUndoHistory.Count -eq 0 -and $script:saveCalls -eq 0)
            $script:CurrentEntries=$originalEntries;Update-PopupRows -Reason 'fixture-restore'
            $script:modalAction='EntryDrift';$script:expected=Get-ManageResetPlan;$reset.PerformClick()
            Check 'disappearing current GUID invalidates confirmation' ((Test-ManageDraftSnapshotEqualCore $baseline (Get-ManageDraftSnapshot)) -and $script:ManageUndoHistory.Count -eq 0 -and $script:saveCalls -eq 0)
            $script:CurrentEntries=$originalEntries;Update-PopupRows -Reason 'fixture-restore'
            $script:modalAction='DraftDrift';$script:expected=Get-ManageResetPlan;$reset.PerformClick()
            Check 'draft changed during modal invalidates confirmation without wiping newer edit' ($script:ManageEntryAliases['boot-0'] -ceq 'Changed while open' -and $script:ManageUndoHistory.Count -eq 0)
            $script:ManageEntryAliases=Copy-EntryAliasMap $baseline.Aliases;Update-PopupRows
            $beforeCalls=$script:modalCalls
            $script:ManageAliasEditGuid='boot-0';Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'active alias disables and blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:ManageAliasEditGuid=$null;$script:ManageActiveDragGuid='boot-0';Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'active drag disables and blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:ManageActiveDragGuid=$null;$script:manageAllowed=$false;Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'capability loss blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:manageAllowed=$true;$script:SystemStatusLastRefresh='error';Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'failed refresh blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:SystemStatusLastRefresh='unknown';Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'unverified initial inventory blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:SystemStatusLastRefresh='success';$script:BackgroundRefreshState=[pscustomobject]@{Active=$true};Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'active refresh blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:BackgroundRefreshState=$null;$script:SettingsLoadState=[pscustomobject]@{PersistenceBlocked=$true};Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'unreadable settings block reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:SettingsLoadState=$null;$script:CurrentEntries=@();Update-ManageUndoButtonState;Reset-ManageEntryDraft
            Check 'empty inventory blocks reset' (-not $reset.Enabled -and $script:modalCalls -eq $beforeCalls)
            $script:CurrentEntries=$originalEntries;Update-PopupRows
            $script:modalAction='Confirm';$script:expected=Get-ManageResetPlan;$reset.PerformClick()
            Check 'one combined draft reset, one Undo, no persistence' ($script:ManageEntryOrder.Count -eq 0 -and $script:ManageHiddenEntryGuids.Count -eq 0 -and $script:ManageEntryAliases.Count -eq 0 -and
                $script:ManageUndoHistory.Count -eq 1 -and $undo.Enabled -and $save.Enabled -and -not $reset.Enabled -and $script:saveCalls -eq 0)
            Check-Preview 'live original order and names' 'boot-0,boot-1,boot-2'
            $beforeCalls=$script:modalCalls;Reset-ManageEntryDraft
            [void]$leave.Invoke($reset,@([EventArgs]::Empty));$disabledInk=$reset.ForeColor
            [void]$enter.Invoke($reset,@([EventArgs]::Empty))
            Check 'repeat reset is idempotent and disabled hover has no effect' ($script:modalCalls -eq $beforeCalls -and $script:ManageUndoHistory.Count -eq 1 -and -not $reset.Enabled -and $reset.Cursor -eq [Windows.Forms.Cursors]::Default -and $reset.ForeColor -eq $disabledInk -and $reset.FlatAppearance.MouseOverBackColor -eq $surface)
            [void]$leave.Invoke($reset,@([EventArgs]::Empty))
            $undo.PerformClick()
            Check 'Undo restores all three categories including unavailable IDs in one step' ((Test-ManageDraftSnapshotEqualCore $baseline (Get-ManageDraftSnapshot)) -and $script:ManageUndoHistory.Count -eq 0 -and -not $save.Enabled -and $reset.Enabled)
            $script:expected=Get-ManageResetPlan;$reset.PerformClick();$cancel.PerformClick()
            Check 'Cancel leaves saved presentation unchanged' ((Test-ManageDraftSnapshotEqualCore $baseline (New-ManageDraftSnapshotCore -Order $script:EntryOrder -Hidden $script:HiddenEntryGuids -Aliases $script:EntryAliases)) -and $script:saveCalls -eq 0 -and -not $script:IsManageEntriesMode -and (Get-FileHash -LiteralPath $script:SettingsPath -Algorithm SHA256).Hash -eq $baselineHash)
            Start-ManageEntriesMode;$script:expected=Get-ManageResetPlan;$reset.PerformClick()
            [IO.File]::WriteAllText($script:SettingsPath,'{damaged-fixture')
            $threw=$false
            try {Stop-ManageEntriesMode -Save} catch {$threw=$true}
            Check 'failed Save retains original persisted fields and reset draft' ($threw -and $script:IsManageEntriesMode -and $script:ManageEntryOrder.Count -eq 0 -and $script:ManageUndoHistory.Count -eq 1 -and
                (Test-ManageDraftSnapshotEqualCore $baseline (New-ManageDraftSnapshotCore -Order $script:EntryOrder -Hidden $script:HiddenEntryGuids -Aliases $script:EntryAliases)) -and
                $script:SettingsLoadState.PersistenceBlocked -and [IO.File]::ReadAllText($script:SettingsPath) -ceq '{damaged-fixture')
            [IO.File]::WriteAllBytes($script:SettingsPath,$baselineBytes)
            [void](Get-AppSettings)
            $save.PerformClick()
            $disk=(Get-AppSettingsLoadResult).Settings
            Check 'Save clears only presentation metadata including unavailable IDs' ($script:saveCalls -eq 1 -and $script:EntryOrder.Count -eq 0 -and $script:HiddenEntryGuids.Count -eq 0 -and $script:EntryAliases.Count -eq 0 -and
                $script:DefaultGuid -eq 'default-sentinel' -and $script:SelectedGuid -eq 'selected-sentinel' -and $script:BootNextPendingGuid -eq 'pending-sentinel' -and -not $script:IsManageEntriesMode -and
                $disk.entryOrder.Count -eq 0 -and $disk.hiddenEntryGuids.Count -eq 0 -and $disk.entryAliases.Count -eq 0 -and
                $disk.locale -eq $locale -and $disk.localePreferenceSource -eq 'user' -and $disk.defaultGuid -eq 'legacy-default-sentinel')
            Start-ManageEntriesMode
            Check 're-enter canonical view has no reset and no false dirty' (-not $reset.Enabled -and -not $save.Enabled -and $script:ManageUndoHistory.Count -eq 0)
            $script:CurrentEntries=@($originalEntries[2],$originalEntries[0],$originalEntries[1]);Update-PopupRows
            Check-Preview 'empty order follows later firmware sequence' 'boot-2,boot-0,boot-1'
            Check 'source change alone does not materialize order' (-not $save.Enabled -and $script:ManageEntryOrder.Count -eq 0)
            $row=Get-Row 'boot-0'
            $decision=Get-ManageDropDecision -Control $row -ScreenPoint ($row.PointToScreen([Drawing.Point]::new(20,2))) -MovedGuid 'boot-1'
            Check 'drag preview uses actual order even with no explicit order' ($decision -and $decision.TargetGuid -eq 'boot-0' -and $decision.InsertIndex -eq 1)
            Move-ManageEntry -MovedGuid 'boot-1' -TargetGuid 'boot-0';Update-PopupRows
            Check 'deliberate move materializes effective order, Undo restores empty preference' (($script:ManageEntryOrder -join ',') -ceq 'boot-2,boot-1,boot-0' -and $script:ManageUndoHistory.Count -eq 1)
            $script:expected=Get-ManageResetPlan;$reset.PerformClick()
            Check 'reset pending reorder to clean baseline disables Save but is undoable' ($script:ManageEntryOrder.Count -eq 0 -and -not $save.Enabled -and $script:ManageUndoHistory.Count -eq 2 -and -not $reset.Enabled)
            $undo.PerformClick()
            Check 'Undo of reset restores pending reorder' (($script:ManageEntryOrder -join ',') -ceq 'boot-2,boot-1,boot-0' -and $save.Enabled -and $script:ManageUndoHistory.Count -eq 1)
            $undo.PerformClick()
            Check 'Undo returns uncustomized order' ($script:ManageEntryOrder.Count -eq 0 -and -not $save.Enabled -and -not $reset.Enabled)
            Stop-ManageEntriesMode -Save
            Check 'direct no-op Save does not write' ($script:saveCalls -eq 1 -and -not $script:IsManageEntriesMode)
        } finally {
            $form.Dispose();$script:Popup=$null
            Remove-Item -LiteralPath $script:SettingsDir -Recurse -Force -ErrorAction SilentlyContinue
        }
    }
}
Write-Host "LBS181 RESET TOTAL $script:checks/275"
if ($script:checks -ne 275) {throw "LBS181 count mismatch $script:checks"}
