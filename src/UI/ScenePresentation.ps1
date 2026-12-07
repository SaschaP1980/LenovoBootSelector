# Part 1 scene presentation. Stored configuration only; never execute a scene.
function Test-SceneMainViewInitialized {
    # Low-level isolated form fixtures may not have loaded app settings yet.
    return ($script:ActiveMainView -cin @('BootScenes','BootTargets'))
}

function New-SceneUiButton {
    param([string]$Text,[int]$X,[int]$Y,[int]$Width,[int]$Height,[switch]$Primary)
    $button=New-Object LenovoActionButton
    $button.Text=$Text
    $button.AccessibleName=$Text
    $button.Font=[Drawing.Font]::new('Segoe UI',[single]8.5,[Drawing.FontStyle]::Regular)
    $button.ForeColor=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::ControlText} else {$script:ColorPrimary}
    $button.BackColor=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::Control} elseif ($Primary) {$script:ColorAccent} else {$script:ColorSurface}
    $button.FlatStyle=[Windows.Forms.FlatStyle]::Flat
    $button.FlatAppearance.BorderSize=1
    $button.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(82,82,82)
    $button.UseMnemonic=$false
    $button.Bounds=[Drawing.Rectangle]::new($X,$Y,$Width,$Height)
    $button.Cursor=[Windows.Forms.Cursors]::Hand
    return $button
}

function New-SceneIconTextAction {
    param([string]$Text,[string]$Glyph,[int]$X,[int]$Y,[int]$Width,[int]$Height=28,[switch]$Footer,[switch]$Primary)
    $button=New-Object LenovoSceneActionButton
    $button.FooterAction=[bool]$Footer;$button.PrimaryAction=[bool]$Primary
    $button.Text=$Text;$button.AccessibleName=$Text;$button.Glyph=$Glyph
    $button.Font=[Drawing.Font]::new('Segoe UI',[single]8.5,[Drawing.FontStyle]::Regular)
    $button.BackColor=if($Primary){$script:ColorAccent}elseif($Footer){$script:ColorSurface}else{$script:ColorBackground}
    $button.ForeColor=$script:ColorPrimary
    $button.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(82,82,82)
    $button.Bounds=[Drawing.Rectangle]::new($X,$Y,$Width,$Height)
    return $button
}

function Get-SceneIconText {
    param([string]$Icon)
    switch ($Icon) {
        'work' { return [string][char]0x25A0 }
        'game' { return [string][char]0x25C6 }
        'terminal' { return '>_' }
        'usb' { return [string][char]0x2194 }
        'tools' { return [string][char]0x2692 }
        'star' { return [string][char]0x2605 }
        default { return '' }
    }
}

# Decorative only: one square design grid for both axes, no input or tooltip.
function New-SceneEmptyStateGlyph {
    param([int]$X,[int]$Y)
    $glyph=New-Object Windows.Forms.Panel
    $glyph.Name='SceneEmptyGlyph'
    $glyph.Bounds=[Drawing.Rectangle]::new($X,$Y,36,36)
    $glyph.TabStop=$false
    $glyph.AccessibleRole=[Windows.Forms.AccessibleRole]::Graphic
    $glyph.BackColor=$script:ColorBackground
    $glyph.Add_Paint({
        param($sender,$eventArgs)
        $g=$eventArgs.Graphics
        $saved=$g.Save()
        $color=if ([Windows.Forms.SystemInformation]::HighContrast) {[Drawing.SystemColors]::ControlText} else {$script:ColorSecondary}
        $pen=[Drawing.Pen]::new($color,[single]2)
        try {
            $scale=[single]([Math]::Min($sender.ClientSize.Width,$sender.ClientSize.Height)/36.0)
            $g.TranslateTransform([single](($sender.ClientSize.Width-36*$scale)/2),[single](($sender.ClientSize.Height-36*$scale)/2))
            $g.ScaleTransform($scale,$scale)
            $g.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
            foreach($y in @(5,21)) {
                foreach($x in @(5,21)) {
                    $g.DrawEllipse($pen,[single]$x,[single]$y,[single]10,[single]10)
                }
            }
        } finally {
            $pen.Dispose()
            $g.Restore($saved)
        }
    })
    return $glyph
}

function Get-SceneTargetText {
    param([string]$Guid)
    $resolved=Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $Guid
    if ($resolved.Status -ceq 'Present') {
        $title=Get-EntryDisplayTitle -Entry $resolved.Entry
        if(Test-GuidInList -Guid $Guid -List $script:HiddenEntryGuids){$title+=' ('+(Get-LocalizedString -Key 'Scenes.EditorHidden')+')'}
        return $title
    }
    # This is cached inventory presentation, not an execution readiness verdict.
    return Get-LocalizedString -Key 'Scenes.TargetNotListed'
}

function Get-SceneEntryAccent {
    param($Entry)
    if($Entry.PSObject.Properties['Accent'] -and $Entry.Accent -is [Drawing.Color]){return $Entry.Accent}
    return $script:ColorSecondary
}

function Get-SceneTargetAccent {
    param([string]$Guid)
    if(-not $Guid){return [Drawing.Color]::Empty}
    $resolved=Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $Guid
    if($resolved.Status -cne 'Present'){return $script:ColorWarning}
    return [LenovoSceneTargetChoice]::ResolveDisplayAccent((Get-SceneEntryAccent $resolved.Entry),(Test-GuidInList -Guid $Guid -List $script:HiddenEntryGuids))
}

function Get-SceneIntentText {
    param($Scene)
    $default=if ($Scene.defaultIntent -ceq 'KeepUnchanged') { Get-LocalizedString -Key 'Scenes.EditorKeepDefault' } else { Get-SceneTargetText -Guid $Scene.defaultTarget }
    return [pscustomobject]@{
        Default=(Get-LocalizedString -Key 'Scenes.DefaultSummary' -Values @{Target=$default})
        Next=(Get-LocalizedString -Key 'Scenes.NextSummary' -Values @{Target=(Get-SceneTargetText -Guid $Scene.nextTarget)})
    }
}

function Get-SceneLibraryPath {
    return Join-Path $script:SettingsDir 'scenes.json'
}

function Show-ScenePersistenceNotice {
    Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Title') -Heading (Get-LocalizedString -Key 'Scenes.SaveFailed') -Message (Get-LocalizedString -Key 'Scenes.SaveFailedDetail') -Kind Error
}

# ScenePresentation owns one vertical scroll coordinate. No native AutoScroll
# or moving scrollbar gutter; child coordinates are shifted by offset deltas.
function Set-SceneViewportOffset {
    param([Windows.Forms.Panel]$Viewport,[int]$Offset)
    $state=$Viewport.Tag
    $bar=$Viewport.Parent.Controls['SceneScroll']
    $next=[Math]::Max(0,[Math]::Min($bar.Maximum,$Offset))
    $delta=[int]$state.Offset-$next
    $state.Offset=$next
    if($delta -ne 0){
        $Viewport.SuspendLayout()
        try {
            foreach($child in $Viewport.Controls){$child.Top+=$delta}
        } finally {$Viewport.ResumeLayout($false)}
    }
    if($bar.Value -ne $next){$bar.Value=$next}
}

function Set-SceneViewportRange {
    param([Windows.Forms.Panel]$Viewport,[int]$ContentHeight,[double]$Scale,[int]$Offset)
    $bar=$Viewport.Parent.Controls['SceneScroll']
    $Viewport.Tag.ContentHeight=$ContentHeight
    $Viewport.Tag.Scale=$Scale
    $bar.LargeChange=[Math]::Max(1,$Viewport.ClientSize.Height)
    $bar.SmallChange=[Math]::Max(1,[int][Math]::Round(48*$Scale))
    $bar.Maximum=[Math]::Max(0,$ContentHeight-$Viewport.ClientSize.Height)
    $bar.Visible=($bar.Maximum -gt 0)
    $bar.TrackColor=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::Window}else{[Drawing.Color]::FromArgb(23,23,23)}
    $bar.ThumbColor=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::WindowText}else{$script:ColorAccent}
    $bar.ThumbHoverColor=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::Highlight}else{[LenovoInteractionPalette]::Hover}
    $bar.ThumbDragColor=$bar.ThumbHoverColor
    Set-SceneViewportOffset -Viewport $Viewport -Offset $Offset
    $bar.Invalidate()
}

function Get-SceneViewportFromControl {
    param([Windows.Forms.Control]$Control)
    for($current=$Control;$current;$current=$current.Parent){
        if($current.Name -ceq 'SceneTileViewport'){return $current}
    }
    return $null
}

function Show-SceneViewportControl {
    param([Windows.Forms.Panel]$Viewport,[Windows.Forms.Control]$Control)
    # Reveal the entire card, not merely its focused action. If an exceptionally
    # small viewport cannot contain a card, reveal the focused control instead.
    $card=$Control
    while($card.Parent -and $card.Parent -ne $Viewport){$card=$card.Parent}
    if($card.Parent -ne $Viewport){return}
    $bounds=$card.Bounds
    if($bounds.Height -gt $Viewport.ClientSize.Height){
        $bounds=$Viewport.RectangleToClient($Control.RectangleToScreen($Control.ClientRectangle))
    }
    $offset=[int]$Viewport.Tag.Offset
    $topPadding=[int][Math]::Round(4*$Viewport.Tag.Scale)
    $bottomPadding=[int][Math]::Round(12*$Viewport.Tag.Scale)
    if($bounds.Height+$topPadding+$bottomPadding -gt $Viewport.ClientSize.Height){$topPadding=0;$bottomPadding=0}
    if($bounds.Top -lt $topPadding){$offset+=$bounds.Top-$topPadding}
    elseif($bounds.Bottom -gt $Viewport.ClientSize.Height-$bottomPadding){$offset+=$bounds.Bottom-$Viewport.ClientSize.Height+$bottomPadding}
    Set-SceneViewportOffset -Viewport $Viewport -Offset $offset
}

function Invoke-SceneViewportWheelScroll {
    param([Windows.Forms.Panel]$Viewport,[Windows.Forms.MouseEventArgs]$EventArgs)
    if(-not $Viewport -or $Viewport.IsDisposed -or -not $Viewport.Visible -or $Viewport.Tag.Busy -or $script:ActiveAuxiliaryPopup -or $script:ActiveOwnedDialog -or -not $EventArgs -or $EventArgs.Delta -eq 0){return}
    if($EventArgs -is [Windows.Forms.HandledMouseEventArgs] -and $EventArgs.Handled){return}
    $bar=$Viewport.Parent.Controls['SceneScroll']
    if($bar.Maximum -le 0){return}
    # Proportional deltas preserve high-resolution wheel/touchpad input.
    $delta=[int][Math]::Round($EventArgs.Delta*$bar.SmallChange/120.0)
    if($delta -eq 0){$delta=[Math]::Sign($EventArgs.Delta)}
    Set-SceneViewportOffset -Viewport $Viewport -Offset ($Viewport.Tag.Offset-$delta)
    if($EventArgs -is [Windows.Forms.HandledMouseEventArgs]){$EventArgs.Handled=$true}
}

function Invoke-SceneViewportKeyScroll {
    param([Windows.Forms.Panel]$Viewport,[Windows.Forms.KeyEventArgs]$EventArgs)
    if(-not $Viewport -or $Viewport.Tag.Busy -or $script:ActiveAuxiliaryPopup -or $script:ActiveOwnedDialog -or $EventArgs.Modifiers -ne [Windows.Forms.Keys]::None){return}
    $bar=$Viewport.Parent.Controls['SceneScroll']
    if($bar.Maximum -le 0){return}
    if($EventArgs.KeyCode -eq [Windows.Forms.Keys]::PageUp){$offset=$bar.Value-$bar.LargeChange}
    elseif($EventArgs.KeyCode -eq [Windows.Forms.Keys]::PageDown){$offset=$bar.Value+$bar.LargeChange}
    elseif($EventArgs.KeyCode -eq [Windows.Forms.Keys]::Home){$offset=0}
    elseif($EventArgs.KeyCode -eq [Windows.Forms.Keys]::End){$offset=$bar.Maximum}
    else{return}
    Set-SceneViewportOffset -Viewport $Viewport -Offset $offset
    $EventArgs.Handled=$true;$EventArgs.SuppressKeyPress=$true
}

function Add-SceneViewportInputHandlers {
    param([Windows.Forms.Control]$Control)
    $Control.Add_MouseWheel({
        param($sender,$eventArgs)
        $vp=Get-SceneViewportFromControl -Control $sender
        if($vp -and $vp.RectangleToScreen($vp.ClientRectangle).Contains([Windows.Forms.Cursor]::Position)){
            Invoke-SceneViewportWheelScroll -Viewport $vp -EventArgs $eventArgs
        }
    })
    if($Control -is [Windows.Forms.Button] -or $Control.Name -ceq 'SceneTileViewport'){
        $Control.Add_PreviewKeyDown({
            param($sender,$eventArgs)
            if($eventArgs.KeyCode -in @([Windows.Forms.Keys]::PageUp,[Windows.Forms.Keys]::PageDown,[Windows.Forms.Keys]::Home,[Windows.Forms.Keys]::End)){$eventArgs.IsInputKey=$true}
        })
        $Control.Add_KeyDown({param($sender,$eventArgs) Invoke-SceneViewportKeyScroll -Viewport (Get-SceneViewportFromControl -Control $sender) -EventArgs $eventArgs})
    }
    if($Control -is [Windows.Forms.Button]){
        $Control.Add_Enter({
            param($sender,$eventArgs)
            $vp=Get-SceneViewportFromControl -Control $sender
            if($vp -and -not $vp.Tag.Busy -and -not $script:ActiveAuxiliaryPopup -and -not $script:ActiveOwnedDialog){
                Show-SceneViewportControl -Viewport $vp -Control $sender
            }
        })
    }
    foreach($child in $Control.Controls){Add-SceneViewportInputHandlers -Control $child}
}

function Add-PopupSceneSection {
    param([Windows.Forms.Panel]$Root)
    $tabs=New-Object Windows.Forms.Panel
    $tabs.Name='MainViewTabs';$tabs.Bounds=[Drawing.Rectangle]::new(0,60,390,28)
    $tabs.BackColor=$script:ColorBackground
    $tabs.TabIndex=0
    $tabs.AccessibleRole=[Windows.Forms.AccessibleRole]::PageTabList
    foreach ($definition in @(@{Id='BootScenes';X=0;Key='Scenes.Title'},@{Id='BootTargets';X=195;Key='Scenes.TargetsTab'})) {
        $button=New-Object LenovoSceneNavigationTab
        $button.Text=Get-LocalizedString -Key $definition.Key
        $button.Bounds=[Drawing.Rectangle]::new($definition.X,0,195,28)
        $button.Font=[Drawing.Font]::new('Segoe UI Semibold',[single]9)
        $button.Name='MainView-'+$definition.Id
        $button.Tag=$definition.Id
        $button.IsSceneTab=($definition.Id -ceq 'BootScenes')
        $button.AccessibleRole=[Windows.Forms.AccessibleRole]::PageTab
        $button.Add_Click({param($sender,$eventArgs) Invoke-SceneMainViewChange -Form $sender.FindForm() -View ([string]$sender.Tag)})
        $tabs.Controls.Add($button)
    }
    $Root.Controls.Add($tabs)
    $panel=New-Object Windows.Forms.Panel
    $panel.Name='SceneLibraryPanel';$panel.Bounds=[Drawing.Rectangle]::new(0,88,390,522)
    $panel.BackColor=$script:ColorBackground
    $panel.Tag=[pscustomobject]@{Context=(Get-SceneLibraryContext -Path (Get-SceneLibraryPath));Fingerprint='';WheelAttached=$false;Editing=$false;Recovery=(Get-SceneExecutionJournalContext -Path (Get-SceneExecutionJournalPath))}
    $heading=New-Label -Text (Get-LocalizedString -Key 'Scenes.MyScenes') -Font ([Drawing.Font]::new('Segoe UI',[single]9,[Drawing.FontStyle]::Bold)) -ForeColor $script:ColorSecondary -X 16 -Y 5 -Width 210 -Height 30
    $heading.Name='SceneLibraryHeading'
    $panel.Controls.Add($heading)
    $mode=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.Mode.Edit') -Glyph 'edit' -X 264 -Y 6 -Width 110
    $mode.Name='SceneModeButton'
    $mode.Add_Click({param($sender,$eventArgs) Switch-SceneManagementMode -Panel $sender.Parent})
    $panel.Controls.Add($mode)
    $create=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.New') -Glyph 'plus' -X 140 -Y 6 -Width 116
    $create.Name='SceneCreateButton'
    $create.Add_Click({param($sender,$eventArgs) Invoke-SceneLibraryAction -Panel $sender.Parent -Operation Create -Trigger $sender})
    $panel.Controls.Add($create)
    $viewport=New-Object Windows.Forms.Panel
    # The 8-unit gutter exists even for a single row. The 358-unit grid
    # is centered inside the remaining 382 units (12-unit side margins).
    $viewport.Name='SceneTileViewport';$viewport.Bounds=[Drawing.Rectangle]::new(0,42,382,480)
    $viewport.AutoScroll=$false;$viewport.BackColor=$script:ColorBackground
    $viewport.TabStop=$true
    $viewport.AccessibleName=Get-LocalizedString -Key 'Scenes.MyScenes'
    $viewport.Tag=[pscustomobject]@{Offset=0;ContentHeight=0;Scale=[double]1;Busy=$false}
    $panel.Controls.Add($viewport)
    Add-SceneViewportInputHandlers -Control $viewport
    $scroll=New-Object LenovoVerticalScrollBar
    $scroll.Name='SceneScroll';$scroll.Bounds=[Drawing.Rectangle]::new(382,42,8,480)
    $scroll.AccessibleRole=[Windows.Forms.AccessibleRole]::ScrollBar
    $scroll.AccessibleName=Get-LocalizedString -Key 'Scenes.MyScenes'
    $scroll.Visible=$false
    $scroll.Add_ValueChanged({
        param($sender,$eventArgs)
        Set-SceneViewportOffset -Viewport $sender.Parent.Controls['SceneTileViewport'] -Offset $sender.Value
    })
    $scroll.Add_MouseWheel({
        param($sender,$eventArgs)
        Invoke-SceneViewportWheelScroll -Viewport $sender.Parent.Controls['SceneTileViewport'] -EventArgs $eventArgs
    })
    $panel.Controls.Add($scroll)
    $scroll.BringToFront()
    $panel.Visible=$false
    $Root.Controls.Add($panel)
    # The existing settings row owns navigation and focus in both views.
    # Paint only the scene-view glyph; no second clickable child or handler.
    $settings=$Root.Controls['SettingsPanel']
    if($settings){
        $settings.Add_Paint({
            param($sender,$eventArgs)
            if($script:ActiveMainView -cne 'BootScenes' -or $script:IsManageEntriesMode){return}
            $scale=$sender.Height/38.0
            $ink=$sender.Controls['MoreSettingsButton'].ForeColor
            if([Windows.Forms.SystemInformation]::HighContrast){$ink=[Drawing.SystemColors]::WindowText}
            $saved=$eventArgs.Graphics.Save()
            try {
                $eventArgs.Graphics.TranslateTransform([single](8*$scale),0)
                Paint-SceneEditorGlyph -Icon 'gear' -Graphics $eventArgs.Graphics -Size ([Drawing.Size]::new([int][Math]::Round(32*$scale),$sender.Height)) -Ink $ink -GlyphFactor 0.9
            } finally {$eventArgs.Graphics.Restore($saved)}
        })
    }
}

function Update-SceneMainViewLayout {
    param([Windows.Forms.Form]$Form)
    if (-not $Form -or $Form.IsDisposed) { return }
    $root=$Form.Controls['PopupRoot']
    if (-not $root) { return }
    $tabs=$root.Controls['MainViewTabs'];$panel=$root.Controls['SceneLibraryPanel']
    if (-not $tabs -or -not $panel) { return }
    # The existing form wheel route remains untouched. Attach the peer scene
    # route once, so wheel input over the grid also works with focus elsewhere.
    if(-not $panel.Tag.WheelAttached){
        $panel.Tag.WheelAttached=$true
        $Form.Add_MouseWheel({
            param($sender,$eventArgs)
            $p=$sender.Controls['PopupRoot'].Controls['SceneLibraryPanel']
            $vp=$p.Controls['SceneTileViewport'];$bar=$p.Controls['SceneScroll']
            $point=[Windows.Forms.Cursor]::Position
            if($vp.Visible -and ($vp.RectangleToScreen($vp.ClientRectangle).Contains($point) -or ($bar.Visible -and $bar.RectangleToScreen($bar.ClientRectangle).Contains($point)))){
                Invoke-SceneViewportWheelScroll -Viewport $vp -EventArgs $eventArgs
            }
        })
        $Form.Add_VisibleChanged({
            param($sender,$eventArgs)
            $p=$sender.Controls['PopupRoot'].Controls['SceneLibraryPanel']
            if(-not $p -or $p.IsDisposed){return}
            if(-not $sender.Visible){
                if($p.Tag.Editing){$p.Tag.Editing=$false;$p.Tag.Fingerprint=''}
            }elseif($script:ActiveMainView -ceq 'BootScenes' -and -not $script:IsManageEntriesMode){
                Update-SceneTiles -Panel $p -Scale ([double]$sender.Tag)
            }
        })
    }
    $scale=[double]$Form.Tag
    $manage=[bool]$script:IsManageEntriesMode
    $scenes=(-not $manage -and $script:ActiveMainView -ceq 'BootScenes')
    $tabs.Visible=-not $manage
    $locked=($script:RestartVerification -or $script:BootNextPendingGuid -or $script:DefaultTargetChangePending -or (Test-MaintenanceBusy))
    foreach ($button in $tabs.Controls) {
        $selected=([string]$button.Tag -ceq $script:ActiveMainView)
        $key=if ($button.Tag -ceq 'BootScenes') {'Scenes.Title'} else {'Scenes.TargetsTab'}
        $button.Text=Get-LocalizedString -Key $key
        $button.AccessibleName=$button.Text
        $button.AccessibleDescription=if ($selected) {Get-LocalizedString -Key 'Scenes.SelectedView'} else {''}
        $button.Enabled=-not $locked
        $button.BackColor=$script:ColorBackground
        $button.ForeColor=if($selected){$script:ColorPrimary}else{$script:ColorSecondary}
        $button.Selected=$selected
        $button.Invalidate()
    }
    $label=$Form.Controls.Find('SectionLabel',$true) | Select-Object -First 1
    if ($label) {
        $label.Parent.Top=[int][Math]::Round($(if ($manage) {60} else {88})*$scale)
        $label.Parent.Visible=-not $scenes
    }
    $list=$root.Controls['EntryList']
    if ($list) {
        $list.Top=[int][Math]::Round($(if ($manage) {88} else {116})*$scale)
        $height=[int][Math]::Round($(if ($manage) {508} else {374})*$scale)
        if ($list.Height -ne $height) {$list.Height=$height}
        if ($list.Controls['EntryScroll']) {$list.Controls['EntryScroll'].Height=$height}
        $list.Visible=-not $scenes
    }
    if ($root.Controls['RestartPanel']) {$root.Controls['RestartPanel'].Visible=(-not $manage -and -not $scenes)}
    $config=$root.Controls['ConfigSectionPanel'];$settings=$root.Controls['SettingsPanel']
    $defaultPanel=$root.Controls['DefaultPanel'];$divider=$root.Controls['SettingsDivider']
    if($config){$config.Visible=(-not $manage -and -not $scenes)}
    if($defaultPanel){$defaultPanel.Visible=(-not $manage -and -not $scenes)}
    if($settings){
        $settings.Top=[int][Math]::Round($(if($scenes){610}else{510})*$scale)
        $settings.Visible=-not $manage
        $more=$settings.Controls['MoreSettingsButton']
        $more.Text=Get-LocalizedString -Key $(if($scenes){'Scenes.SettingsNavigation'}else{'Settings.More'})
        $more.Left=[int][Math]::Round($(if($scenes){40}else{16})*$scale)
        $more.Width=[int][Math]::Round($(if($scenes){306}else{330})*$scale)
        $settings.AccessibleName=$more.Text
        $more.AccessibleName=$more.Text
        $settings.Invalidate()
    }
    if($divider){
        $divider.Top=[int][Math]::Round($(if($scenes){648}else{586})*$scale)
        $divider.Visible=-not $manage
    }
    $panel.Visible=$scenes
    if ($scenes) {Update-SceneTiles -Panel $panel -Scale $scale}
    $maintenance=$root.Controls['MaintenanceStatePanel']
    if ($maintenance -and $maintenance.Tag -is [bool]) {
        $maintenance.Visible=($maintenance.Tag -and (-not $scenes -or (Test-MaintenanceBusy)))
        if ($maintenance.Visible) {$maintenance.BringToFront()}
    }
    if (-not $manage) {$tabs.BringToFront()}
}

function Invoke-SceneMainViewChange {
    param([Windows.Forms.Form]$Form,[string]$View)
    if ($script:IsManageEntriesMode -or $script:RestartVerification -or $script:BootNextPendingGuid -or $script:DefaultTargetChangePending -or (Test-MaintenanceBusy) -or $script:ActiveOwnedDialog -or $script:ActiveAuxiliaryPopup) { return }
    if ($View -cnotin @('BootScenes','BootTargets')) { return }
    if ($View -cne $script:ActiveMainView) {
        try {[void](Set-AppMainView -View $View)}
        catch {Show-ScenePersistenceNotice}
    }
    # No BootService, TaskBroker, refresh or restart call is made here.
    Update-SceneMainViewLayout -Form $Form
}

function Switch-SceneManagementMode {
    param([Windows.Forms.Panel]$Panel)
    if(-not $Panel -or -not $Panel.Visible -or $script:ActiveMainView -cne 'BootScenes' -or $script:IsManageEntriesMode -or $script:RestartVerification -or $script:ActiveOwnedDialog -or $script:ActiveAuxiliaryPopup -or (Test-MaintenanceBusy)){return}
    $Panel.Tag.Recovery=Get-SceneExecutionJournalContext -Path (Get-SceneExecutionJournalPath)
    if($Panel.Tag.Recovery.RecoveryRequired){Invoke-SceneRecoveryPresentation;return}
    $context=$Panel.Tag.Context
    if($context.Status -cnotin @('Missing','Loaded') -or $context.Scenes.Count -eq 0){return}
    $Panel.Tag.Editing=-not $Panel.Tag.Editing
    Update-SceneTiles -Panel $Panel -Scale ([double]$Panel.FindForm().Tag)
}

function Add-SceneTileLabel {
    param($Parent,[string]$Text,[int]$X,[int]$Y,[int]$Width,[int]$Height,[switch]$Bold)
    $label=New-Label -Text $Text -Font ([Drawing.Font]::new('Segoe UI',[single]$(if($Bold){9.5}else{8.5}),$(if($Bold){[Drawing.FontStyle]::Bold}else{[Drawing.FontStyle]::Regular}))) -ForeColor $script:ColorPrimary -X $X -Y $Y -Width $Width -Height $Height
    $label.AutoEllipsis=$true
    $label.AccessibleName=$Text
    $Parent.Controls.Add($label)
    if ($script:BootTypeToolTip) {$script:BootTypeToolTip.SetToolTip($label,$Text)}
    return $label
}

# All three states use one card shell and one design geometry. Only saved cards
# bind management actions; draft controls are disabled and reserved cards have
# no actions or fabricated scene content.
# Part 3: a separate read-only preview, with no confirmation or power route.
function Get-SceneReadinessDescription {
    param($Plan,[switch]$OmitState)
    $state=Get-LocalizedString -Key ('Scenes.Readiness.State.'+$Plan.Readiness)
    $reason=Get-LocalizedString -Key ('Scenes.Readiness.Reason.'+$Plan.Reason)
    $observed=ConvertTo-SystemStatusObservedTime $Plan.ObservedUtc
    $time=if($observed){Get-LocalizedString -Key 'Scenes.Readiness.Observed' -Values @{Time=$observed.ToLocalTime().ToString('G')}}else{Get-LocalizedString -Key 'Scenes.Readiness.NoObservation'}
    $detail=$reason+[Environment]::NewLine+$time+[Environment]::NewLine+(Get-LocalizedString -Key 'Scenes.ExecutionUnavailable')
    if($OmitState){return $detail}
    return ($state+[Environment]::NewLine+$detail)
}

function New-SceneReadinessPreviewForm {
    param($Plan,[bool]$CanRefresh,[switch]$CanExecute,[switch]$Confirmation)
    $form=[Windows.Forms.Form]::new()
    $form.Name=if($Confirmation){'SceneExecutionConfirmation'}else{'SceneReadinessPreview'}
    $form.FormBorderStyle=[Windows.Forms.FormBorderStyle]::None
    $form.ShowInTaskbar=$false;$form.TopMost=$true;$form.KeyPreview=$true
    $form.ClientSize=[Drawing.Size]::new(500,500)
    $root=[Windows.Forms.Panel]::new();$root.Name='SceneReadinessRoot';$form.Controls.Add($root)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $primary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorPrimary}
    $secondary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorSecondary}
    $surface=if($hc){[Drawing.SystemColors]::Window}else{[Drawing.Color]::FromArgb(21,21,21)}
    $titleFont=[Drawing.Font]::new('Segoe UI',[single]11,[Drawing.FontStyle]::Bold)
    $bodyFont=[Drawing.Font]::new('Segoe UI',[single]9.5)
    $captionFont=[Drawing.Font]::new('Segoe UI',[single]9)
    $fonts=@($titleFont,$bodyFont,$captionFont)
    $form.Add_Disposed({foreach($font in $fonts){$font.Dispose()}}.GetNewClosure())
    $title=New-Label -Text (Get-LocalizedString -Key $(if($Confirmation){'Scenes.Execution.ConfirmTitle'}else{'Scenes.Readiness.Title'})) -Font $titleFont -ForeColor $primary -X 20 -Y 12 -Width 440 -Height 24
    $divider=[Windows.Forms.Panel]::new();$divider.BackColor=$script:ColorAccent
    $state=Get-LocalizedString -Key ('Scenes.Readiness.State.'+$Plan.Readiness)
    $heading=New-Label -Text $state -Font $titleFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 24
    $heading.Name='SceneReadinessHeading';$heading.AccessibleName=$state
    $kind=if($Plan.Readiness -ceq 'Available'){'Success'}elseif($Plan.Readiness -cin @('Unavailable','Invalid')){'Warning'}else{'Info'}
    $glyph=[LenovoStatusIcon]::new([LenovoStatusKind]$kind,24,30)
    $glyph.AccessibleName=$state
    $detail=New-Label -Text $(if($Confirmation){Get-LocalizedString -Key 'Scenes.Execution.ConfirmDetail'}else{Get-SceneReadinessDescription -Plan $Plan -OmitState}) -Font $bodyFont -ForeColor $secondary -X 20 -Y 0 -Width 440 -Height 80
    $detail.Name='SceneReadinessDetail';$detail.AccessibleName=$detail.Text
    $unknown=Get-LocalizedString -Key 'SystemStatus.Unknown'
    $beforeDefault=switch($Plan.CurrentDefaultKind){
        'None' {Get-LocalizedString -Key 'SystemStatus.NoDefault'}
        'Value' {Get-SceneTargetText -Guid $Plan.CurrentDefaultGuid}
        default {$unknown}
    }
    $afterDefault=if($Plan.DefaultIntent -ceq 'KeepUnchanged'){
        (Get-LocalizedString -Key 'Scenes.EditorKeepDefault')+' — '+$beforeDefault
    }elseif($Plan.IntendedDefaultGuid){Get-SceneTargetText -Guid $Plan.IntendedDefaultGuid}else{$unknown}
    $beforeNext=switch($Plan.CurrentNextKind){
        'FirmwareOrder' {Get-LocalizedString -Key 'Boot.DefaultOrder'}
        'Value' {Get-SceneTargetText -Guid $Plan.CurrentNextGuid}
        default {$unknown}
    }
    $afterNext=if($Plan.NextGuid){Get-SceneTargetText -Guid $Plan.NextGuid}else{$unknown}
    $power=if($Plan.PowerAction -cin @('Restart','Shutdown')){
        (Get-LocalizedString -Key ('Scenes.Power.'+$Plan.PowerAction))+' — '+(Get-LocalizedString -Key ('Scenes.Readiness.Power.'+$Plan.PowerAction))
    }else{$unknown}
    $currentKey=Get-LocalizedString -Key 'Scenes.Readiness.Current'
    $plannedKey=Get-LocalizedString -Key 'Scenes.Readiness.Planned'
    $blocks=@(
        @{Name='SceneReadinessScene';Caption=(Get-LocalizedString -Key 'Scenes.Name');Value=$(if($Plan.Name){$Plan.Name}else{$unknown})},
        @{Name='SceneReadinessDefault';Caption=(Get-LocalizedString -Key 'Scenes.Default');Value=($currentKey+': '+$beforeDefault+[Environment]::NewLine+$plannedKey+': '+$afterDefault)},
        @{Name='SceneReadinessNext';Caption=(Get-LocalizedString -Key 'Scenes.Next');Value=($currentKey+': '+$beforeNext+[Environment]::NewLine+$plannedKey+': '+$afterNext)},
        @{Name='SceneReadinessPower';Caption=(Get-LocalizedString -Key 'Scenes.Power.Label');Value=$power}
    )
    $content=@($heading,$detail)
    foreach($block in $blocks){
        $label=New-Label -Text $block.Caption -Font $captionFont -ForeColor $secondary -X 20 -Y 0 -Width 440 -Height 24
        $value=New-Label -Text $block.Value -Font $bodyFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 40
        $value.Name=$block.Name+'Value';$value.AccessibleName=$block.Caption;$value.AccessibleDescription=$value.Text
        $content+=,(New-LenovoDialogInformationBlock -Name $block.Name -Caption $label -Value $value -Surface $surface)
    }
    $notice=New-Label -Text (Get-LocalizedString -Key $(if($Confirmation){'Scenes.Execution.ConfirmNotice'}else{'Scenes.Readiness.ReadOnly'})) -Font $bodyFont -ForeColor $secondary -X 20 -Y 0 -Width 440 -Height 40
    $notice.Name='SceneReadinessNotice';$notice.AccessibleName=$notice.Text
    $content+=,$notice
    $close=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Common.Close') -Glyph 'x' -X 0 -Y 0 -Width 140 -Height 36 -Footer
    $close.Name='SceneReadinessClose';$close.DialogResult=[Windows.Forms.DialogResult]::Cancel;$close.TabIndex=0
    $buttons=@($close)
    if($Confirmation -or $CanExecute){
        $execute=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.Execution.Execute') -Glyph 'check' -X 0 -Y 0 -Width 180 -Height 36 -Footer
        $execute.Name=if($Confirmation){'SceneConfirmButton'}else{'SceneExecuteButton'}
        $execute.DialogResult=[Windows.Forms.DialogResult]::Yes;$execute.TabIndex=1
        $buttons+=,$execute
    }elseif($CanRefresh){
        $refresh=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.Readiness.Refresh') -Glyph 'inspect' -X 0 -Y 0 -Width 200 -Height 36 -Footer
        $refresh.Name='SceneReadinessRefresh';$refresh.DialogResult=[Windows.Forms.DialogResult]::Retry;$refresh.TabIndex=1
        $buttons+=,$refresh
    }
    foreach($button in $buttons){$root.Controls.Add($button)}
    $form.AcceptButton=$close;$form.CancelButton=$close
    Initialize-LenovoRegularDialog -Form $form -Root $root -Title $title -Divider $divider -Glyph $glyph -Content $content -Buttons $buttons
    if($hc){
        $root.BackColor=[Drawing.SystemColors]::Window;$form.BackColor=$root.BackColor
        foreach($panel in @($root.Tag.Header,$root.Tag.Viewport,$root.Tag.Body,$root.Tag.Footer)){$panel.BackColor=$root.BackColor}
        $title.BackColor=$root.BackColor
        $divider.BackColor=[Drawing.SystemColors]::WindowText
    }
    return $form
}

function Invoke-SceneReadinessPreview {
    param([Windows.Forms.Panel]$Panel,[string]$Id,[Windows.Forms.Control]$Trigger)
    if(-not $Panel -or -not $Panel.Visible -or $Panel.Tag.Editing -or $script:ActiveMainView -cne 'BootScenes' -or
        $script:ActiveOwnedDialog -or $script:ActiveAuxiliaryPopup -or (Test-SceneInspectionBlocked) -or
        -not $Trigger -or $Trigger.IsDisposed -or $Trigger.Name -cne 'ScenePreviewButton' -or
        $Trigger.Tag.Id -cne $Id -or $Trigger.FindForm() -ne $Panel.FindForm()) {return}
    $result=Get-SceneReadinessPreviewPlan -Path (Get-SceneLibraryPath) -Context $Panel.Tag.Context -Id $Id
    $Panel.Tag.Recovery=Get-SceneExecutionJournalContext -Path (Get-SceneExecutionJournalPath)
    if($Panel.Tag.Recovery.RecoveryRequired){Invoke-SceneRecoveryPresentation;Update-SceneRecoveryPresentation;return}
    $canExecute=($result.Plan.Readiness -ceq 'Available' -and $result.Plan.SnapshotKind -ceq 'Protected')
    $form=New-SceneReadinessPreviewForm -Plan $result.Plan -CanRefresh $result.CanRefresh -CanExecute:$canExecute
    $owner=$Panel.FindForm()
    try {
        Prepare-LenovoDialogDpiLayout -Form $form -Owner $owner -Role 'scene-readiness'
        $dismiss=Show-LenovoOwnedDialog -Form $form -Owner $owner
    } finally {$form.Dispose()}
    if($Panel.IsDisposed -or -not $owner -or $owner.IsDisposed){return}
    if($result.Plan.Reason -ceq 'LibraryChanged'){
        $Panel.Tag.Context=Get-SceneLibraryContext -Path (Get-SceneLibraryPath)
    }
    # Refresh is a deliberate read-only request through the existing reader
    # workflow. Never reopen the dialog automatically or reuse the snapshot.
    if($dismiss -eq [Windows.Forms.DialogResult]::Yes -and $canExecute -and -not (Test-SceneInspectionBlocked)){
        if(-not (Start-SceneExecution -LibraryPath (Get-SceneLibraryPath) -LibraryToken $Panel.Tag.Context.Token -Id $Id -JournalPath (Get-SceneExecutionJournalPath))){
            Update-SceneRecoveryPresentation
            Show-SceneExecutionUnavailable
        }
        return
    }
    if($dismiss -eq [Windows.Forms.DialogResult]::Retry -and $result.CanRefresh -and -not (Test-SceneInspectionBlocked)){
        $caps=Get-CurrentSystemFunctionsCapabilities
        if($caps.CanRefresh -eq $true){Start-BackgroundBootRefresh -RefreshStorage -Origin Manual}
    }
    Update-SceneTiles -Panel $Panel -Scale ([double]$owner.Tag)
}

function New-SceneCard {
    param([ValidateSet('Draft','Reserved','Saved')][string]$Mode,[int]$X,[int]$Y,[int]$Width,[string]$Operation,$Scene,[Windows.Forms.ToolTip]$ToolTip,[switch]$Management,$Plan,[switch]$InspectionBlocked)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $primary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorPrimary}
    $secondary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorSecondary}
    $card=New-Object LenovoScenePreviewCard
    $card.Name=switch($Mode){'Draft'{'SceneEditorPreview'} 'Reserved'{'SceneInsertionPlaceholder'} default{'SceneTile'}}
    $card.Bounds=[Drawing.Rectangle]::new($X,$Y,$Width,[LenovoSceneCardStyle]::HeightDesign)
    $card.BackColor=if($hc){[Drawing.SystemColors]::Window}else{$script:ColorSurface}
    $card.ShowDividers=($Mode -ne 'Reserved')
    $card.TabStop=$false
    $titleFont=[Drawing.Font]::new('Segoe UI Semibold',[single]10,[Drawing.FontStyle]::Regular)
    $nextFont=[Drawing.Font]::new('Segoe UI Semibold',[single]9.5,[Drawing.FontStyle]::Regular)
    $bodyFont=[Drawing.Font]::new('Segoe UI',[single]9)
    $smallFont=[Drawing.Font]::new('Segoe UI',[single]8.5)
    $fonts=@($titleFont,$nextFont,$bodyFont,$smallFont)
    $card.Add_Disposed({foreach($font in $fonts){$font.Dispose()}}.GetNewClosure())
    if($Mode -eq 'Reserved'){
        $text=Get-LocalizedString -Key $(if($Operation -eq 'Duplicate'){'Scenes.EditorTitle.Duplicate'}else{'Scenes.New'})
        $title=Add-SceneEditorLabel $card 'SceneReservedTitle' $text $titleFont $secondary 8 60 ($Width-16) 32
        $title.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
        $detail=Add-SceneEditorLabel $card 'SceneReservedDetail' (Get-LocalizedString -Key 'Scenes.CardReserved') $bodyFont $secondary 8 96 ($Width-16) 24
        $detail.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
        $card.AccessibleRole=[Windows.Forms.AccessibleRole]::Graphic
        $card.AccessibleName=$text+' — '+$detail.Text
        foreach($label in @($title,$detail)){$label.AccessibleName=$label.Text;if($ToolTip){$ToolTip.SetToolTip($label,$label.Text)}}
        return $card
    }
    $glyph=New-Object Windows.Forms.Panel
    $glyph.Name='SceneEditorPreviewGlyph';$glyph.Bounds=[Drawing.Rectangle]::new(8,4,24,28)
    $glyph.TabStop=$false;$glyph.AccessibleRole=[Windows.Forms.AccessibleRole]::Graphic
    $glyph.Add_Paint({
        param($sender,$eventArgs)
        $ink=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::WindowText}else{[LenovoInteractionPalette]::Hover}
        Paint-SceneEditorGlyph -Icon ([string]$sender.Tag) -Graphics $eventArgs.Graphics -Size $sender.ClientSize -Ink $ink -GlyphFactor 1.15
    })
    $card.Controls.Add($glyph)
    [void](Add-SceneEditorLabel $card 'SceneEditorPreviewName' '' $titleFont $primary 34 0 ($Width-42) 36)
    [void](Add-SceneEditorLabel $card 'SceneEditorPreviewDefaultLabel' (Get-LocalizedString -Key 'Scenes.Default') $smallFont $secondary 8 40 ($Width-16) 16)
    [void](Add-SceneEditorLabel $card 'SceneEditorPreviewDefault' '' $bodyFont $primary 8 56 ($Width-16) 16)
    [void](Add-SceneEditorLabel $card 'SceneEditorPreviewNextLabel' (Get-LocalizedString -Key 'Scenes.Next') $smallFont $secondary 8 76 ($Width-16) 16)
    [void](Add-SceneEditorLabel $card 'SceneEditorPreviewNext' '' $nextFont $primary 8 92 ($Width-16) 20)
    $powerGlyph=New-Object Windows.Forms.Panel
    $powerGlyph.Name='SceneEditorPreviewPowerGlyph';$powerGlyph.Bounds=[Drawing.Rectangle]::new(8,124,24,16)
    $powerGlyph.TabStop=$false;$powerGlyph.AccessibleRole=[Windows.Forms.AccessibleRole]::Graphic
    $powerGlyph.Add_Paint({
        param($sender,$eventArgs)
        $ink=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::WindowText}else{$script:ColorPrimary}
        Paint-SceneEditorGlyph -Icon ([string]$sender.Tag) -Graphics $eventArgs.Graphics -Size $sender.ClientSize -Ink $ink -GlyphFactor 1.15
    })
    $card.Controls.Add($powerGlyph)
    [void](Add-SceneEditorLabel $card 'SceneEditorPreviewPower' '' $bodyFont $primary 36 124 ($Width-44) 16)
    # Status is not a per-card execution verdict. The draft's local change
    # state is displayed beside the editor preview heading instead.
    if($Mode -ceq 'Saved' -and -not $Management){
        # A distinct read-only action, not the future Execute route.
        if (-not $Plan) { $Plan=New-SceneReadinessPlanCore -Record $Scene -Facts $null }
        $status=Get-LocalizedString -Key ('Scenes.Readiness.State.'+$Plan.Readiness)
        $review=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.Readiness.Action' -Values @{Status=$status}) -Glyph 'inspect' -X 8 -Y 152 -Width ($Width-16)
        $review.Name='ScenePreviewButton'
        $review.Tag=[pscustomobject]@{Id=$Scene.id}
        $review.Enabled=-not $InspectionBlocked;$review.TabStop=$review.Enabled
        if (-not $review.Enabled) { $review.Cursor=[Windows.Forms.Cursors]::Default }
        $review.AccessibleName=$review.Text+' '+$Scene.name
        $review.AccessibleDescription=Get-SceneReadinessDescription -Plan $Plan
        if($ToolTip){$ToolTip.SetToolTip($review,$review.AccessibleDescription)}
        $review.Add_Click({
            param($sender,$eventArgs)
            $panel=$sender.FindForm().Controls['PopupRoot'].Controls['SceneLibraryPanel']
            Invoke-SceneReadinessPreview -Panel $panel -Id $sender.Tag.Id -Trigger $sender
        })
        $card.Controls.Add($review)
    }else{
        $buttonWidth=28;$gap=8
        $groupWidth=3*$buttonWidth+2*$gap
        $groupLeft=[int][Math]::Round(($Width-$groupWidth)/2.0)
        $i=0
        foreach($op in @('Edit','Duplicate','Delete')){
            $button=New-SceneUiButton -Text '' -X ($groupLeft+($buttonWidth+$gap)*$i) -Y 152 -Width $buttonWidth -Height $buttonWidth
            $button.Name='SceneAction-'+$op
            $button.BackColor=$card.BackColor
            $button.ForeColor=if($hc){[Drawing.SystemColors]::ControlText}else{[LenovoInteractionPalette]::Normal}
            $button.FlatAppearance.BorderSize=0
            $button.FlatAppearance.MouseDownBackColor=if($hc){[Drawing.SystemColors]::ControlDark}else{[LenovoInteractionPalette]::Tint($card.BackColor)}
            $actionLabel=Get-LocalizedString -Key ('Scenes.Action.'+$op)
            $button.AccessibleName=$actionLabel
            if($ToolTip){$ToolTip.SetToolTip($button,$actionLabel)}
            $button.Add_Paint({
                param($sender,$eventArgs)
                $hot=$sender.Enabled -and $sender.ClientRectangle.Contains($sender.PointToClient([Windows.Forms.Cursor]::Position))
                $ink=if([Windows.Forms.SystemInformation]::HighContrast){if($sender.Enabled){[Drawing.SystemColors]::ControlText}else{[Drawing.SystemColors]::GrayText}}elseif(-not $sender.Enabled){[LenovoInteractionPalette]::Disabled}elseif($hot -and $sender.Name -ceq 'SceneAction-Delete'){[LenovoInteractionPalette]::Hover}else{[LenovoInteractionPalette]::Normal}
                $op=$sender.Name.Substring('SceneAction-'.Length).ToLowerInvariant()
                Paint-SceneEditorGlyph -Icon $op -Graphics $eventArgs.Graphics -Size $sender.ClientSize -Ink $ink -GlyphFactor 1.15
            })
            if($Mode -eq 'Saved'){
                $button.Tag=[pscustomobject]@{Id=$Scene.id;Operation=$op}
                $button.AccessibleName=$actionLabel+' '+$Scene.name
                $button.Add_Click({
                    param($sender,$eventArgs)
                    $panel=$sender.FindForm().Controls['PopupRoot'].Controls['SceneLibraryPanel']
                    Invoke-SceneLibraryAction -Panel $panel -Operation $sender.Tag.Operation -Id $sender.Tag.Id -Trigger $sender.Parent
                })
            }else{
                $button.Enabled=$false;$button.TabStop=$false;$button.Cursor=[Windows.Forms.Cursors]::Default
                $button.ForeColor=if($hc){[Drawing.SystemColors]::GrayText}else{[LenovoInteractionPalette]::Disabled}
            }
            $card.Controls.Add($button);$i++
        }
    }
    foreach($label in @($card.Controls | Where-Object {$_ -is [Windows.Forms.Label] })){
        $label.AccessibleName=$label.Text
        if($ToolTip){$ToolTip.SetToolTip($label,$label.Text)}
    }
    return $card
}

function Set-SceneCardContent {
    param([LenovoScenePreviewCard]$Card,[string]$Title,[string]$Icon,[string]$DefaultText,[string]$NextText,[string]$PowerAction,[Windows.Forms.ToolTip]$ToolTip,[Drawing.Color]$DefaultAccent=[Drawing.Color]::Empty,[Drawing.Color]$NextAccent=[Drawing.Color]::Empty)
    $labels=$Card.Controls
    $name=$labels['SceneEditorPreviewName'];$glyph=$labels['SceneEditorPreviewGlyph']
    $hasIcon=$Icon -cnotin @('','none')
    $glyph.Tag=$Icon;$glyph.Visible=$hasIcon;$glyph.Invalidate()
    $inset=[int][Math]::Round(8*$Card.DesignScale)
    $left=if($hasIcon){[int][Math]::Round(34*$Card.DesignScale)}else{$inset}
    $name.Left=$left;$name.Width=[Math]::Max(1,$Card.ClientSize.Width-$left-$inset)
    $name.Text=if($Title){$Title}else{Get-LocalizedString -Key 'Scenes.Name'}
    $name.ForeColor=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::WindowText}elseif($Title){$script:ColorPrimary}else{$script:ColorSecondary}
    $labels['SceneEditorPreviewDefault'].Text=$DefaultText
    $labels['SceneEditorPreviewDefault'].DotAccent=$DefaultAccent
    $labels['SceneEditorPreviewNext'].Text=$NextText
    $labels['SceneEditorPreviewNext'].DotAccent=$NextAccent
    $power=$labels['SceneEditorPreviewPower'];$powerGlyph=$labels['SceneEditorPreviewPowerGlyph']
    $power.Text=if($PowerAction -cin @('Restart','Shutdown')){Get-LocalizedString -Key ('Scenes.Power.'+$PowerAction)}else{'—'}
    $powerGlyph.Tag=$PowerAction.ToLowerInvariant();$powerGlyph.Visible=($PowerAction -cin @('Restart','Shutdown'));$powerGlyph.Invalidate()
    foreach($label in @($name,$labels['SceneEditorPreviewDefault'],$labels['SceneEditorPreviewNext'],$power)){
        $label.AccessibleName=$label.Text
        if($ToolTip){$ToolTip.SetToolTip($label,$label.Text)}
    }
    $Card.Text=$name.Text+[Environment]::NewLine+(Get-LocalizedString -Key 'Scenes.DefaultSummary' -Values @{Target=$DefaultText})+[Environment]::NewLine+(Get-LocalizedString -Key 'Scenes.NextSummary' -Values @{Target=$NextText})+[Environment]::NewLine+$power.Text
    $Card.AccessibleName=$Card.Text
    if($ToolTip){$ToolTip.SetToolTip($Card,$Card.Text)}
}

function New-SceneTile {
    param($Scene,[int]$X,[int]$Y,[int]$Width,[double]$Scale,[switch]$Management,$Plan,[switch]$InspectionBlocked)
    $tile=New-SceneCard -Mode Saved -X $X -Y $Y -Width $Width -Scene $Scene -ToolTip $script:BootTypeToolTip -Management:$Management -Plan $Plan -InspectionBlocked:$InspectionBlocked
    $tile.Tag=$Scene.id
    $default=if($Scene.defaultIntent -ceq 'KeepUnchanged'){Get-LocalizedString -Key 'Scenes.EditorKeepDefault'}else{Get-SceneTargetText -Guid $Scene.defaultTarget}
    $defaultAccent=if($Scene.defaultIntent -ceq 'KeepUnchanged'){[Drawing.Color]::Empty}else{Get-SceneTargetAccent -Guid $Scene.defaultTarget}
    Set-SceneCardContent -Card $tile -Title $Scene.name -Icon $Scene.icon -DefaultText $default -NextText (Get-SceneTargetText -Guid $Scene.nextTarget) -PowerAction $Scene.powerAction -ToolTip $script:BootTypeToolTip -DefaultAccent $defaultAccent -NextAccent (Get-SceneTargetAccent -Guid $Scene.nextTarget)
    Set-PopupControlPhysicalScale -Control $tile -Scale $Scale -UseStoredBaseline $false
    $tile.DesignScale=$Scale
    $tile.AccessibleDescription=if ($Plan -and -not $Management) {Get-SceneReadinessDescription -Plan $Plan}else{Get-LocalizedString -Key 'Scenes.StoredOnly'}
    if($script:BootTypeToolTip){$script:BootTypeToolTip.SetToolTip($tile,$tile.Text+[Environment]::NewLine+$tile.AccessibleDescription)}
    return $tile
}

function Get-SceneGridPlacements {
    param([object[]]$Scenes)
    $column=0;$row=0
    foreach($scene in $Scenes){
        $span=[int]$scene.span
        if($span -eq 2 -and $column -eq 1){$column=0;$row++}
        $width=if($span -eq 2){[LenovoSceneCardStyle]::WideWidthDesign}else{[LenovoSceneCardStyle]::CompactWidthDesign}
        $height=[LenovoSceneCardStyle]::HeightDesign
        $gap=[LenovoSceneCardStyle]::GapDesign
        [pscustomobject]@{Scene=$scene;Bounds=[Drawing.Rectangle]::new((12+([LenovoSceneCardStyle]::CompactWidthDesign+$gap)*$column),(4+($height+$gap)*$row),$width,$height)}
        $column+=$span
        if($column -ge 2){$column=0;$row++}
    }
}

function New-SceneInsertionPreview {
    param([Windows.Forms.Panel]$Panel,[string]$Operation,$Scene,[double]$Scale)
    $viewport=$Panel.Controls['SceneTileViewport']
    $scenes=@($Panel.Tag.Context.Scenes)
    $draft=[pscustomobject]@{id='';span=$(if($Scene){[int]$Scene.span}else{1})}
    $projection=@(foreach($item in $scenes){$item;if($Operation -ceq 'Duplicate' -and $item.id -ceq $Scene.id){$draft}})
    if($Operation -ceq 'Create'){$projection+=@($draft)}
    $state=[pscustomobject]@{Viewport=$viewport;Marker=$null;OldScroll=$viewport.Tag.Offset;OldHeight=$viewport.Tag.ContentHeight;OldScale=$viewport.Tag.Scale;Controls=@()}
    $viewport.Tag.Busy=$true
    $viewport.SuspendLayout()
    try {
        Set-SceneViewportOffset -Viewport $viewport -Offset 0
        $state.Controls=@(foreach($child in $viewport.Controls){[pscustomobject]@{Control=$child;Location=$child.Location;Visible=$child.Visible}})
        $placements=@(Get-SceneGridPlacements -Scenes $projection)
        foreach($placement in $placements){
            $r=$placement.Bounds
            $bounds=[Drawing.Rectangle]::new([int][Math]::Round($r.X*$Scale),[int][Math]::Round($r.Y*$Scale),[int][Math]::Round($r.Width*$Scale),[int][Math]::Round($r.Height*$Scale))
            if([object]::ReferenceEquals($placement.Scene,$draft)){
                $marker=New-SceneCard -Mode Reserved -X $r.X -Y $r.Y -Width $r.Width -Operation $Operation
                Set-PopupControlPhysicalScale -Control $marker -Scale $Scale -UseStoredBaseline $false
                $marker.DesignScale=$Scale
                $state.Marker=$marker
                $viewport.Controls.Add($marker);$marker.BringToFront()
            } else {
                $tile=$viewport.Controls | Where-Object {$_.Name -eq 'SceneTile' -and $_.Tag -ceq $placement.Scene.id} | Select-Object -First 1
                if($tile){$tile.Location=$bounds.Location}
            }
        }
        foreach($child in $state.Controls){if($child.Control.Name -eq 'SceneEmptyState'){$child.Control.Visible=$false}}
        $bottom=$placements[-1].Bounds.Bottom
        Set-SceneViewportRange -Viewport $viewport -ContentHeight ([int][Math]::Round(($bottom+12)*$Scale)) -Scale $Scale -Offset $state.OldScroll
    } catch { Close-SceneInsertionPreview -State $state;throw }
    finally {$viewport.ResumeLayout($false)}
    if($state.Marker){Show-SceneViewportControl -Viewport $viewport -Control $state.Marker}
    return $state
}

function Close-SceneInsertionPreview {
    param($State)
    if(-not $State){return}
    $viewport=$State.Viewport
    $viewport.SuspendLayout()
    try {
        if($State.Marker){$State.Marker.Dispose()}
        Set-SceneViewportOffset -Viewport $viewport -Offset 0
        foreach($child in $State.Controls){if(-not $child.Control.IsDisposed){$child.Control.Location=$child.Location;$child.Control.Visible=$child.Visible}}
        Set-SceneViewportRange -Viewport $viewport -ContentHeight $State.OldHeight -Scale $State.OldScale -Offset $State.OldScroll
    } finally {$viewport.Tag.Busy=$false;$viewport.ResumeLayout($false)}
}

function Update-SceneTiles {
    param([Windows.Forms.Panel]$Panel,[double]$Scale)
    $viewport=$Panel.Controls['SceneTileViewport']
    $context=$Panel.Tag.Context
    $locale=Get-ActiveLocale
    $caption=$Panel.Controls['SceneLibraryHeading']
    $create=$Panel.Controls['SceneCreateButton']
    $mode=$Panel.Controls['SceneModeButton']
    $valid=($context.Status -cin @('Missing','Loaded'))
    $empty=($valid -and $context.Scenes.Count -eq 0)
    $recover=[bool]$Panel.Tag.Recovery.RecoveryRequired
    $locked=[bool]$script:RestartVerification
    if(-not $valid -or $empty -or $recover){$Panel.Tag.Editing=$false}
    $editing=[bool]$Panel.Tag.Editing
    $caption.Text=Get-LocalizedString -Key $(if($editing){'Scenes.Mode.Heading'}else{'Scenes.MyScenes'})
    $caption.Width=[int][Math]::Round($(if($editing){120}else{210})*$Scale)
    $caption.AccessibleName=$caption.Text
    $caption.AccessibleDescription=Get-LocalizedString -Key 'Scenes.ExecutionUnavailable'
    if($script:BootTypeToolTip){$script:BootTypeToolTip.SetToolTip($caption,$caption.AccessibleDescription)}
    $mode.Text=Get-LocalizedString -Key $(if($recover){'Scenes.Execution.RecoveryAction'}elseif($editing){'Scenes.Mode.Done'}else{'Scenes.Mode.Edit'})
    $mode.AccessibleName=$mode.Text
    $mode.Glyph=if($recover){'inspect'}elseif($editing){'check'}else{'edit'}
    $mode.Emphasized=$editing
    $modeVisible=($recover -or ($valid -and -not $empty))
    $mode.Visible=$modeVisible;$mode.Enabled=($modeVisible -and -not $locked);$mode.TabStop=$mode.Enabled
    $create.Text=Get-LocalizedString -Key 'Scenes.New';$create.AccessibleName=$create.Text
    $createVisible=($valid -and $editing -and -not $recover)
    $create.Visible=$createVisible;$create.Enabled=($createVisible -and -not $locked);$create.TabStop=$create.Enabled
    # Rebuild only for real presentation changes; never read firmware or the
    # scene file on a background refresh. Preserve scroll/focus where possible.
    $facts=if ($valid -and -not $empty -and -not $editing) {Get-ScenePlanningFacts -LibraryToken $context.Token}else{$null}
    $plans=@{}
    $projection=@(foreach($scene in $context.Scenes){
        $t=Get-SceneIntentText $scene
        $defaultInk=if($scene.defaultIntent -ceq 'KeepUnchanged'){[Drawing.Color]::Empty}else{Get-SceneTargetAccent -Guid $scene.defaultTarget}
        $plan=if ($facts) {New-SceneReadinessPlanCore -Record $scene -Facts $facts}else{$null}
        if($plan){$plans[[string]$scene.id]=$plan}
        @($scene.id,$t.Default,$t.Next,$defaultInk.ToArgb(),(Get-SceneTargetAccent -Guid $scene.nextTarget).ToArgb(),$plan.Readiness,$plan.Reason,$plan.ObservedUtc,$facts.InspectionBlocked)
    })
    $fingerprint=ConvertTo-Json -Compress -Depth 6 -InputObject @($context.Status,$context.Token,$locale,$Scale,$editing,$recover,$locked,$projection)
    if ($Panel.Tag.Fingerprint -ceq $fingerprint) {return}
    # Keep the originating tile/button alive for the shared modal cutout.
    # Reconcile the latest cached projection after the editor closes.
    if (($script:ActiveAuxiliaryPopup -and $script:ActiveAuxiliaryPopup.Name -eq 'SceneEditor') -or
        ($script:ActiveOwnedDialog -and $script:ActiveOwnedDialog.Name -ceq 'SceneReadinessPreview')) {return}
    $Panel.Tag.Fingerprint=$fingerprint
    $oldScroll=[int][Math]::Round($viewport.Tag.Offset*$Scale/$viewport.Tag.Scale)
    $focusId='';$focusAction=''
    if ($viewport.ContainsFocus) {
        foreach ($tile in $viewport.Controls) {
            foreach ($control in $tile.Controls) {
                if ($control.Focused -and $control.Tag -and ($control.Name -like 'SceneAction-*' -or $control.Name -ceq 'ScenePreviewButton')) {$focusId=$control.Tag.Id;$focusAction=$control.Name}
            }
        }
    }
    $viewport.Tag.Busy=$true
    $viewport.SuspendLayout()
    try {
        Set-SceneViewportOffset -Viewport $viewport -Offset 0
        foreach ($child in @($viewport.Controls)) {
            if ($script:BootTypeToolTip) {
                $script:BootTypeToolTip.SetToolTip($child,'')
                foreach($label in $child.Controls){$script:BootTypeToolTip.SetToolTip($label,'')}
            }
            $child.Dispose()
        }
        $contentHeight=0
        if (-not $valid -or $empty) {
            $state=New-Object Windows.Forms.Panel
            $state.Name=if ($valid) {'SceneEmptyState'} else {'SceneLibraryError'}
            $state.Bounds=[Drawing.Rectangle]::new(12,12,358,330)
            $heading=if ($valid) {Get-LocalizedString -Key 'Scenes.EmptyHeading'} else {Get-LocalizedString -Key 'Scenes.LibraryUnavailable'}
            $detail=if ($valid) {Get-LocalizedString -Key 'Scenes.EmptyDetail'} else {Get-LocalizedString -Key 'Scenes.LibraryUnavailableDetail'}
            if ($valid) { $state.Controls.Add((New-SceneEmptyStateGlyph -X 161 -Y 18)) }
            $head=Add-SceneTileLabel -Parent $state -Text $heading -X 4 -Y $(if($valid){70}else{58}) -Width 350 -Height 40 -Bold
            $head.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
            $body=Add-SceneTileLabel -Parent $state -Text $detail -X 10 -Y $(if($valid){116}else{105}) -Width 338 -Height 76
            $body.TextAlign=[Drawing.ContentAlignment]::MiddleCenter;$body.AutoEllipsis=$false
            if ($valid) {
                $button=New-SceneUiButton -Text (Get-LocalizedString -Key 'Scenes.First') -X 24 -Y 205 -Width 310 -Height 38 -Primary
                $button.Name='SceneFirstButton';$button.Enabled=(-not $recover -and -not $locked)
                $button.Add_Click({param($sender,$eventArgs) Invoke-SceneLibraryAction -Panel $sender.FindForm().Controls['PopupRoot'].Controls['SceneLibraryPanel'] -Operation Create -Trigger $sender})
                $state.Controls.Add($button)
                $hint=Add-SceneTileLabel -Parent $state -Text (Get-LocalizedString -Key 'Scenes.EmptyHint') -X 8 -Y 258 -Width 342 -Height 56
                $hint.TextAlign=[Drawing.ContentAlignment]::MiddleCenter;$hint.AutoEllipsis=$false
            } else {
                $retry=New-SceneUiButton -Text (Get-LocalizedString -Key 'Common.TryAgain') -X 24 -Y 194 -Width 310 -Height 38
                $retry.Name='SceneRetryButton'
                $retry.Add_Click({param($sender,$eventArgs) $p=$sender.FindForm().Controls['PopupRoot'].Controls['SceneLibraryPanel'];$p.Tag.Context=Get-SceneLibraryContext -Path (Get-SceneLibraryPath);$p.Tag.Fingerprint='';Update-SceneTiles -Panel $p -Scale ([double]$p.FindForm().Tag)})
                $state.Controls.Add($retry)
            }
            Set-PopupControlPhysicalScale -Control $state -Scale $Scale -UseStoredBaseline $false
            $viewport.Controls.Add($state)
            Add-SceneViewportInputHandlers -Control $state
            $contentHeight=[int][Math]::Round(354*$Scale)
        } else {
            $placements=@(Get-SceneGridPlacements -Scenes $context.Scenes)
            foreach($placement in $placements){
                $r=$placement.Bounds
                $tile=New-SceneTile -Scene $placement.Scene -X $r.X -Y $r.Y -Width $r.Width -Scale $Scale -Management:$editing -Plan $plans[[string]$placement.Scene.id] -InspectionBlocked:([bool]$facts.InspectionBlocked)
                $viewport.Controls.Add($tile)
                Add-SceneViewportInputHandlers -Control $tile
            }
            $bottom=$placements[-1].Bounds.Bottom
            $contentHeight=[int][Math]::Round(($bottom+12)*$Scale)
        }
        $viewport.AccessibleName=$caption.Text
        $Panel.Controls['SceneScroll'].AccessibleName=$caption.Text
        Set-SceneViewportRange -Viewport $viewport -ContentHeight $contentHeight -Scale $Scale -Offset $oldScroll
    }
    finally {$viewport.Tag.Busy=$false;$viewport.ResumeLayout($false)}
    if ($focusId) {
        foreach($tile in $viewport.Controls) {
            if ($tile.Tag -ceq $focusId -and $tile.Controls[$focusAction] -and $tile.Controls[$focusAction].CanFocus) {[void]$tile.Controls[$focusAction].Focus();break}
        }
    }
}

# Shared native card and editor presentation primitives.
function Add-SceneEditorLabel {
    param($Parent,[string]$Name,[string]$Text,[Drawing.Font]$Font,[Drawing.Color]$Ink,[int]$X,[int]$Y,[int]$Width,[int]$Height)
    if($Name -ceq 'SceneEditorPreviewName'){
        $label=New-Object LenovoSceneTitleLabel
        $label.Text=$Text;$label.Font=$Font;$label.ForeColor=$Ink
        $label.BackColor=[Drawing.Color]::Transparent
        $label.Bounds=[Drawing.Rectangle]::new($X,$Y,$Width,$Height)
    }elseif($Name -cin @('SceneEditorPreviewDefault','SceneEditorPreviewNext')){
        $label=New-Object LenovoSceneTargetValueLabel
        $label.Text=$Text;$label.Font=$Font;$label.ForeColor=$Ink
        $label.BackColor=[Drawing.Color]::Transparent
        $label.Bounds=[Drawing.Rectangle]::new($X,$Y,$Width,$Height)
    }elseif($Name -ceq 'SceneCardStatus'){
        $label=New-Object LenovoSceneStatusLabel
        $label.Text=$Text;$label.Font=$Font;$label.ForeColor=$Ink
        $label.BackColor=[Drawing.Color]::Transparent
        $label.Bounds=[Drawing.Rectangle]::new($X,$Y,$Width,$Height)
    }else{
        $label=New-Label -Text $Text -Font $Font -ForeColor $Ink -X $X -Y $Y -Width $Width -Height $Height
    }
    $label.Name=$Name
    $label.UseMnemonic=$false
    $label.AutoEllipsis=$true
    $Parent.Controls.Add($label)
    return $label
}

function Set-SceneEditorSymbolVisual {
    param([Windows.Forms.RadioButton]$Button)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $Button.FlatAppearance.BorderSize=if($Button.Checked){1}else{0}
    $Button.FlatAppearance.BorderColor=if($hc){[Drawing.SystemColors]::Highlight}else{$script:ColorAccent}
    $Button.BackColor=if($hc){[Drawing.SystemColors]::Control}elseif($Button.Checked){$script:ColorSelectedRow}else{$Button.Parent.BackColor}
    $Button.Invalidate()
}

function Paint-SceneEditorSymbol {
    param([Windows.Forms.RadioButton]$Button,[Drawing.Graphics]$Graphics)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $hot=$Button.Enabled -and $Button.ClientRectangle.Contains($Button.PointToClient([Windows.Forms.Cursor]::Position))
    $ink=if($hc){if($Button.Checked){[Drawing.SystemColors]::HighlightText}else{[Drawing.SystemColors]::ControlText}}elseif($hot){[LenovoInteractionPalette]::Hover}elseif($Button.Checked){[LenovoInteractionPalette]::Hover}else{$script:ColorSecondary}
    $hoverFrame=$hot -and -not $Button.Checked -and -not $hc -and ([Windows.Forms.Control]::MouseButtons -band [Windows.Forms.MouseButtons]::Left) -eq 0
    [LenovoSceneChoiceSurface]::RoundRadioEdges($Graphics,$Button,$hoverFrame)
    Paint-SceneEditorGlyph -Icon ([string]$Button.Tag) -Graphics $Graphics -Size $Button.ClientSize -Ink $ink -GlyphFactor 1.0
    if($Button.Focused -and $Button.Enabled){
        $r=$Button.ClientRectangle;$r.Inflate(-3,-3)
        [Windows.Forms.ControlPaint]::DrawFocusRectangle($Graphics,$r,$ink,$Button.BackColor)
    }
}

function Paint-SceneEditorGlyph {
    param([string]$Icon,[Drawing.Graphics]$Graphics,[Drawing.Size]$Size,[Drawing.Color]$Ink,[double]$GlyphFactor=0.8)
    $saved=$Graphics.Save()
    $pen=[Drawing.Pen]::new($Ink,[single]1.7)
    try {
        $scale=[single]([Math]::Min($Size.Width/44.0,$Size.Height/36.0)*$GlyphFactor)
        $Graphics.TranslateTransform([single](($Size.Width-24*$scale)/2),[single](($Size.Height-24*$scale)/2))
        $Graphics.ScaleTransform($scale,$scale)
        $Graphics.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $pen.StartCap=[Drawing.Drawing2D.LineCap]::Round
        $pen.EndCap=[Drawing.Drawing2D.LineCap]::Round
        $pen.LineJoin=[Drawing.Drawing2D.LineJoin]::Round
        $paths=@()
        switch -CaseSensitive ($Icon) {
            'gear' {$paths=@('9,2 15,2 16,5 19,5 22,9 20,12 22,15 19,19 16,19 15,22 9,22 8,19 5,19 2,15 4,12 2,9 5,5 8,5 9,2','12,8 15,9 16,12 15,15 12,16 9,15 8,12 9,9 12,8')}
            'edit' {$paths=@('3,21 4,15 16,3 21,8 9,20 3,21','13,6 18,11','4,15 9,20')}
            'duplicate' {$paths=@('7,7 21,7 21,21 7,21 7,7','17,3 3,3 3,17')}
            'delete' {$paths=@('3,6 21,6','8,6 8,3 16,3 16,6','5,6 6,22 18,22 19,6','10,10 10,18','14,10 14,18')}
            'restart' {$paths=@('20,8 20,3 15,3','20,8 17,5 12,4 7,5 4,9 3,14 5,19 10,22 15,21 19,18')}
            'shutdown' {$paths=@('12,2 12,11','7,5 4,8 3,12 4,17 8,21 12,22 16,21 20,17 21,12 20,8 17,5')}
            'none' {$paths=@('12,2 18,4 22,10 22,14 18,20 12,22 6,20 2,14 2,10 6,4 12,2','5,19 19,5')}
            'work' {$paths=@('2,7 22,7 22,21 2,21 2,7','8,7 8,3 16,3 16,7','2,12 22,12')}
            'game' {$paths=@('2,18 4,8 7,5 17,5 20,8 22,18 20,20 16,16 8,16 4,20 2,18','5,10 11,10','8,7 8,13','16,9 16,10','19,12 19,13')}
            'terminal' {$paths=@('3,5 11,12 3,19','14,19 22,19')}
            'usb' {$paths=@('12,22 12,2','9,5 12,2 15,5','12,13 5,18 5,21','12,16 19,9','16,9 19,9 19,12')}
            'tools' {$paths=@('3,20 13,10 12,6 16,2 16,7 20,7 22,3 22,9 18,13 14,12 6,22 3,20')}
            'star' {$paths=@('12,2 15,9 23,10 17,15 19,23 12,19 5,23 7,15 1,10 9,9 12,2')}
        }
        foreach($path in $paths) {
            $points=[Drawing.PointF[]]@(foreach($pair in ($path -split ' ')){
                $xy=$pair -split ','
                [Drawing.PointF]::new([single]$xy[0],[single]$xy[1])
            })
            $Graphics.DrawLines($pen,$points)
        }
    } finally {$pen.Dispose();$Graphics.Restore($saved)}
}

function New-SceneCombo {
    param($Parent,[string]$Name,[string]$Label,[int]$Y,[Drawing.Font]$Font,[Drawing.Font]$SubtitleFont,[Drawing.Font]$GlyphFont)
    $combo=New-Object LenovoSceneTargetSelector
    $combo.Name=$Name;$combo.AccessibleName=$Label
    $combo.TitleFont=$Font;$combo.SubtitleFont=$SubtitleFont;$combo.GlyphFont=$GlyphFont
    $combo.PrimaryInk=$script:ColorPrimary;$combo.SecondaryInk=$script:ColorSecondary
    $combo.SelectedSurface=$script:ColorSelectedRow;$combo.AccentColor=$script:ColorAccent
    $combo.EmptyText=Get-LocalizedString -Key 'Scenes.EditorChooseTarget'
    $combo.Text=$combo.EmptyText
    $combo.Bounds=[Drawing.Rectangle]::new(16,$Y,358,42)
    $combo.Add_PaintHiddenEye({
        param($sender,$eventArgs)
        $g=$eventArgs.Graphics;$saved=$g.Save()
        $geometry=Get-LenovoManageEyeGlyphGeometry -ClientSize $eventArgs.Bounds.Size -Dpi $g.DpiX
        $pen=[Drawing.Pen]::new($eventArgs.Ink,$geometry.Stroke)
        $slash=[Drawing.Pen]::new($eventArgs.Ink,$geometry.SlashStroke)
        $pupil=[Drawing.SolidBrush]::new($eventArgs.Ink)
        try {
            $g.TranslateTransform([single]$eventArgs.Bounds.X,[single]$eventArgs.Bounds.Y)
            $g.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $g.DrawEllipse($pen,$geometry.Eye);$g.FillEllipse($pupil,$geometry.Pupil)
            $g.DrawLine($slash,$geometry.SlashStart,$geometry.SlashEnd)
        } finally {$pen.Dispose();$slash.Dispose();$pupil.Dispose();$g.Restore($saved)}
    })
    $Parent.Controls.Add($combo)
    return $combo
}

function New-SceneTargetChoice {
    param([string]$Guid,[string]$Title,[string]$Subtitle,[string]$Label,[string]$Symbol,[Drawing.Color]$Accent,[bool]$Hidden)
    $choice=New-Object LenovoSceneTargetChoice
    if($Guid){$choice.Guid=$Guid}
    $choice.Title=$Title;$choice.Subtitle=$Subtitle;$choice.Label=$Label
    $choice.Symbol=$Symbol;$choice.Accent=$Accent;$choice.Hidden=$Hidden
    return $choice
}

function Add-SceneTargetChoices {
    param($Combo,[string]$Existing,[switch]$DefaultChoice)
    if ($DefaultChoice) {
        $keep=Get-LocalizedString -Key 'Scenes.EditorKeepDefault'
        $Combo.Items.Add((New-SceneTargetChoice -Title $keep -Subtitle '' -Label $keep -Symbol '=' -Accent $script:ColorSecondary))
    }
    # Order is a presentation preference; exact identity is checked against the
    # full cached inventory, not the deduplicated ordered projection.
    $entries=@($script:CurrentEntries)
    foreach($entry in @(Get-OrderedEntriesForUi -IncludeHidden)) {
        $guidValue=[string]$entry.Guid
        try {$guidValue=ConvertTo-PortableGuidCore $guidValue}
        catch {continue}
        if ((Resolve-SceneTargetCore -Entries $entries -Guid $guidValue).Status -cne 'Present') {continue}
        $title=Get-EntryDisplayTitle -Entry $entry
        $subtitle=if($entry.PSObject.Properties['Subtitle']){[string]$entry.Subtitle}else{''}
        $displaySubtitle=$subtitle
        # The cached model emits USB checking only for the generic USB HDD
        # firmware target. Alias names do not prove a physical Windows/USB mapping.
        # Show the original target title for an alias while retaining the genuine
        # status in the full accessible label. Reject inconsistent, unproven
        # transient USB captions rather than inventing a target relationship.
        if($subtitle -ceq (Get-LocalizedString -Key 'Boot.UsbChecking')){
            if([string]$entry.RawDescription -ceq 'USB HDD'){
                if($title -cne [string]$entry.Title){$displaySubtitle=[string]$entry.Title;$subtitle=$displaySubtitle+' — '+$subtitle}
                else{$displaySubtitle=Get-LocalizedString -Key 'Scenes.EditorUsbChecking'}
            }else{
                $subtitle=Get-LocalizedString -Key 'Boot.OtherTarget'
                $displaySubtitle=$subtitle
            }
        }
        $label=if($subtitle){$title+' — '+$subtitle}else{$title}
        $hidden=Test-GuidInList -Guid $guidValue -List $script:HiddenEntryGuids
        if($hidden){$label+=' ('+(Get-LocalizedString -Key 'Scenes.HiddenInTargets')+')'}
        $symbol=if($entry.PSObject.Properties['Symbol'] -and $entry.Symbol){[string]$entry.Symbol}else{[string][char]0x2192}
        $accent=Get-SceneEntryAccent $entry
        $Combo.Items.Add((New-SceneTargetChoice -Guid $guidValue -Title $title -Subtitle $displaySubtitle -Label $label -Symbol $symbol -Accent $accent -Hidden ([bool]$hidden)))
    }
    # Keep an unavailable stored identity as a deliberate retain-only option.
    if ($Existing -and -not @($Combo.Items | Where-Object {$_.Guid -ceq $Existing}).Count) {
        $missing=Get-LocalizedString -Key 'Scenes.RetainMissingTarget'
        $Combo.Items.Add((New-SceneTargetChoice -Guid $Existing -Title $missing -Label $missing -Symbol '!' -Accent $script:ColorWarning))
    }
    if ($Existing) {
        for($i=0;$i -lt $Combo.Items.Count;$i++){if($Combo.Items[$i].Guid -ceq $Existing){$Combo.SelectedIndex=$i;break}}
    } elseif ($DefaultChoice) {$Combo.SelectedIndex=0}
}

function Set-SceneSaveButtonVisual {
    param([Windows.Forms.Button]$Button)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    if($hc){
        $Button.BackColor=[Drawing.SystemColors]::Control
        $Button.ForeColor=if($Button.Enabled){[Drawing.SystemColors]::ControlText}else{[Drawing.SystemColors]::GrayText}
        $Button.FlatAppearance.BorderColor=[Drawing.SystemColors]::ControlText
        $Button.FlatAppearance.MouseOverBackColor=[Drawing.SystemColors]::Control
    }elseif($Button.Enabled){
        $Button.BackColor=$script:ColorAccent
        $Button.ForeColor=$script:ColorPrimary
        $Button.FlatAppearance.BorderColor=$script:ColorAccent
        $Button.FlatAppearance.MouseOverBackColor=[LenovoInteractionPalette]::PrimaryHover
    }else{
        $Button.BackColor=$script:ColorSurface
        $Button.ForeColor=[LenovoInteractionPalette]::DisabledText
        $Button.FlatAppearance.BorderColor=[Drawing.Color]::FromArgb(66,66,66)
        $Button.FlatAppearance.MouseOverBackColor=$Button.BackColor
    }
    $Button.Cursor=if($Button.Enabled){[Windows.Forms.Cursors]::Hand}else{[Windows.Forms.Cursors]::Default}
    $Button.Invalidate()
}

# Use the same canonical record normalization and validation for dirty state
# and commit. Draft identity is allocated once, never published before Save.
function Get-SceneEditorValidatedRecord {
    param($State)
    $name=$State.Name.Text.Trim()
    if(-not $name -or $name.Length -gt 40 -or $null -eq $State.Default.SelectedItem -or $null -eq $State.Next.SelectedItem -or -not $State.SelectedIcon -or -not $State.SelectedPowerAction){return $null}
    $target=if($State.Default.SelectedItem.Guid){[string]$State.Default.SelectedItem.Guid}else{$null}
    $intent=if($target){'SetTarget'}else{'KeepUnchanged'}
    $span=if($State.Original){[int]$State.Original.span}else{1}
    try {
        return New-LocalSceneRecord -Name $name -Icon $State.SelectedIcon -DefaultIntent $intent -DefaultTarget $target -NextTarget $State.Next.SelectedItem.Guid -Id $State.DraftId -Span $span -PowerAction $State.SelectedPowerAction
    } catch {
        # Invalid draft input remains editable but is not eligible for persistence.
        return $null
    }
}

function Test-SceneEditorRecordChanged {
    param($Record,$Original)
    if($null -eq $Record){return $true}
    foreach($key in @('name','icon','defaultIntent','defaultTarget','nextTarget','powerAction')){
        if($Record[$key] -cne $Original[$key]){return $true}
    }
    return $false
}

function Update-SceneEditorPreview {
    param([Windows.Forms.Form]$Form)
    $state=$Form.Tag
    $name=$state.Name.Text.Trim()
    $default=$state.Default.SelectedItem
    $next=$state.Next.SelectedItem
    $selected=@($state.Symbols | Where-Object Checked)
    $state.SelectedIcon=if($selected.Count -eq 1){[string]$selected[0].Tag}else{''}
    $state.Counter.Text=('{0} / 40' -f $state.Name.Text.Length)
    $power=@($state.PowerButtons | Where-Object Checked)
    $state.SelectedPowerAction=if($power.Count -eq 1){[string]$power[0].Tag}else{''}
    $state.PowerHint.Text=Get-LocalizedString -Key $(if($state.SelectedPowerAction -ceq 'Shutdown'){'Scenes.Power.ShutdownHint'}else{'Scenes.Power.RestartHint'})
    $state.DefaultHint.Text=Get-LocalizedString -Key $(if($default -and $default.Guid){'Scenes.EditorDefaultSetHint'}else{'Scenes.EditorDefaultHint'})
    $state.ToolTip.SetToolTip($state.DefaultHint,$state.DefaultHint.Text)
    $state.DefaultHint.AccessibleName=$state.DefaultHint.Text
    $state.ValidatedRecord=Get-SceneEditorValidatedRecord -State $state
    $state.IsDirty=($state.Operation -cne 'Edit' -or (Test-SceneEditorRecordChanged -Record $state.ValidatedRecord -Original $state.Original))
    $state.Save.Enabled=($null -ne $state.ValidatedRecord -and $state.IsDirty -and $selected.Count -eq 1 -and $power.Count -eq 1)
    Set-SceneSaveButtonVisual -Button $state.Save
    $status=$state.PreviewStatus
    $status.Text=Get-LocalizedString -Key $(if($state.Operation -cne 'Edit'){'Scenes.CardDraft'}elseif($state.IsDirty){'Scenes.CardDirty'}else{'Scenes.CardUnchanged'})
    $status.StatusKind=if($state.Operation -cne 'Edit'){'draft'}elseif($state.IsDirty){'dirty'}else{'unchanged'}
    $status.AccessibleName=$status.Text
    $state.ToolTip.SetToolTip($status,$status.Text)
    $state.SelectedLabel.Text=Get-LocalizedString -Key 'Scenes.EditorSelected' -Values @{Symbol=$(if($selected.Count){$selected[0].AccessibleName}else{'—'})}
    $defaultText=if($default){$default.Title+$(if($default.Hidden){' ('+(Get-LocalizedString -Key 'Scenes.EditorHidden')+')'}else{''})}else{'—'}
    $nextText=if($next){$next.Title+$(if($next.Hidden){' ('+(Get-LocalizedString -Key 'Scenes.EditorHidden')+')'}else{''})}else{'—'}
    $defaultAccent=if($default -and $default.Guid){$default.DisplayAccent}else{[Drawing.Color]::Empty}
    $nextAccent=if($next -and $next.Guid){$next.DisplayAccent}else{[Drawing.Color]::Empty}
    Set-SceneCardContent -Card $state.Preview -Title $name -Icon $state.SelectedIcon -DefaultText $defaultText -NextText $nextText -PowerAction $state.SelectedPowerAction -ToolTip $state.ToolTip -DefaultAccent $defaultAccent -NextAccent $nextAccent
    foreach($combo in @($state.Default,$state.Next)){
        $fullText=if($combo.SelectedItem){[string]$combo.SelectedItem.Label}else{''}
        $combo.AccessibleDescription=$fullText
        $state.ToolTip.SetToolTip($combo,$fullText)
    }
}

function Complete-SceneEditorDpiLayout {
    param([Windows.Forms.Form]$Form,[double]$Scale,[Drawing.Rectangle]$WorkingArea)
    # The one-shot modal scaler owns bounds; repair measured input and work-area clipping.
    $desired=Get-LenovoDialogScaledSize -DesignSize ([Drawing.Size]::new(390,690)) -Scale $Scale
    $Form.Tag.Preview.DesignScale=$Scale
    Update-SceneEditorPreview -Form $Form
    $field=$Form.Tag.Name.Parent
    $inset=[Math]::Max(1,[int][Math]::Round(8*$Scale))
    $nameHeight=$Form.Tag.Name.PreferredHeight
    $Form.Tag.Name.Bounds=[Drawing.Rectangle]::new($inset,[Math]::Max(1,[int][Math]::Floor(($field.ClientSize.Height-$nameHeight)/2.0)),[Math]::Max(1,$field.ClientSize.Width-2*$inset),$nameHeight)
    $width=[Math]::Min($desired.Width,$WorkingArea.Width)
    $height=[Math]::Min($desired.Height,$WorkingArea.Height)
    if($height -lt $desired.Height){$width=[Math]::Min($WorkingArea.Width,$width+[Windows.Forms.SystemInformation]::VerticalScrollBarWidth)}
    $Form.ClientSize=[Drawing.Size]::new($width,$height)
    $scroll=($Form.ClientSize.Width -lt $desired.Width -or $Form.ClientSize.Height -lt $desired.Height)
    $Form.Tag.Root.AutoScroll=$scroll
    $Form.Tag.Root.AutoScrollMinSize=if($scroll){$desired}else{[Drawing.Size]::Empty}
    $Form.Location=Get-LenovoVisibleDialogLocation -WorkingArea $WorkingArea -WindowSize $Form.Size
}

function New-SceneEditorForm {
    param([string]$Operation,$Scene)
    $form=New-Object Windows.Forms.Form
    $form.Name='SceneEditor'
    $form.Text=Get-LocalizedString -Key ('Scenes.EditorTitle.'+$Operation)
    $form.AccessibleName=$form.Text
    $form.ShowInTaskbar=$false;$form.TopMost=$true
    $form.FormBorderStyle=[Windows.Forms.FormBorderStyle]::None
    $form.MaximizeBox=$false;$form.MinimizeBox=$false;$form.KeyPreview=$true
    $form.AutoScaleMode=[Windows.Forms.AutoScaleMode]::None
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $background=if($hc){[Drawing.SystemColors]::Control}else{[Drawing.Color]::FromArgb(23,23,23)}
    $field=if($hc){[Drawing.SystemColors]::Window}else{[Drawing.Color]::FromArgb(36,36,36)}
    $primary=if($hc){[Drawing.SystemColors]::ControlText}else{$script:ColorPrimary}
    $secondary=if($hc){[Drawing.SystemColors]::ControlText}else{$script:ColorSecondary}
    $headerColor=if($hc){[Drawing.SystemColors]::Control}else{$script:ColorHeader}
    $form.BackColor=$background;$form.ClientSize=[Drawing.Size]::new(390,690)
    $body=New-Object Windows.Forms.Panel
    $body.Name='SceneEditorRoot';$body.Bounds=[Drawing.Rectangle]::new(0,0,390,690);$body.BackColor=$background
    $form.Controls.Add($body)
    $regular=[Drawing.Font]::new('Segoe UI',[single]10)
    $bold=[Drawing.Font]::new('Segoe UI',[single]9,[Drawing.FontStyle]::Bold)
    $small=[Drawing.Font]::new('Segoe UI',[single]9)
    $targetFont=[Drawing.Font]::new('Segoe UI',[single]10,[Drawing.FontStyle]::Bold)
    $previewFont=[Drawing.Font]::new('Segoe UI',[single]11,[Drawing.FontStyle]::Bold)
    $heading=[Drawing.Font]::new('Segoe UI',[single]12,[Drawing.FontStyle]::Bold)
    $glyphFont=[Drawing.Font]::new('Segoe UI Symbol',[single]10)
    $tip=[Windows.Forms.ToolTip]::new()
    $resources=@($regular,$bold,$small,$heading,$glyphFont,$targetFont,$previewFont,$tip)
    $form.Add_Disposed({foreach($resource in $resources){$resource.Dispose()}}.GetNewClosure())
    $header=New-Object Windows.Forms.Panel
    $header.Name='SceneEditorHeader';$header.Bounds=[Drawing.Rectangle]::new(0,0,390,46);$header.BackColor=$headerColor
    $body.Controls.Add($header)
    $accent=New-Object Windows.Forms.Panel
    $accent.Bounds=[Drawing.Rectangle]::new(0,0,3,46);$accent.BackColor=if($hc){[Drawing.SystemColors]::Highlight}else{$script:ColorAccent};$header.Controls.Add($accent)
    [void](Add-SceneEditorLabel $header 'SceneEditorTitle' $form.Text $heading $primary 15 7 325 30)
    [void](Add-SceneEditorLabel $body 'SceneEditorNameLabel' (Get-LocalizedString -Key 'Scenes.Name') $bold $primary 16 48 250 20)
    $counter=Add-SceneEditorLabel $body 'SceneEditorCounter' '0 / 40' $small $secondary 274 48 100 20
    $counter.TextAlign=[Drawing.ContentAlignment]::MiddleRight
    $name=New-Object Windows.Forms.TextBox
    $name.Name='SceneNameInput';$name.MaxLength=40;$name.AccessibleName=Get-LocalizedString -Key 'Scenes.Name'
    $name.Font=$regular;$name.AutoSize=$false;$name.BorderStyle=[Windows.Forms.BorderStyle]::None
    $name.BackColor=$field;$name.ForeColor=if($hc){[Drawing.SystemColors]::WindowText}else{$primary}
    $nameField=New-Object Windows.Forms.Panel
    $nameField.Name='SceneEditorNameField'
    $nameField.BackColor=$field
    $nameField.BorderStyle=[Windows.Forms.BorderStyle]::FixedSingle
    $nameField.Bounds=[Drawing.Rectangle]::new(16,68,358,32)
    $name.Bounds=[Drawing.Rectangle]::new(8,5,340,20)
    if($Scene){$name.Text=$Scene.name}
    $nameField.Controls.Add($name)
    $nameField.Add_Click({[void]$this.Controls['SceneNameInput'].Focus()})
    $body.Controls.Add($nameField)
    [void](Add-SceneEditorLabel $body 'SceneEditorSymbolLabel' (Get-LocalizedString -Key 'Scenes.Icon') $bold $primary 16 104 250 16)
    $optional=Add-SceneEditorLabel $body 'SceneEditorOptional' (Get-LocalizedString -Key 'Scenes.EditorOptional') $small $secondary 274 104 100 16
    $optional.TextAlign=[Drawing.ContentAlignment]::MiddleRight
    $symbolRow=New-Object Windows.Forms.Panel
    $symbolRow.Name='SceneEditorSymbols';$symbolRow.Bounds=[Drawing.Rectangle]::new(16,124,358,32)
    $body.Controls.Add($symbolRow)
    $symbols=@();$i=0
    $initial=if($Scene){$Scene.icon}else{'none'}
    foreach($key in @('none','work','game','terminal','usb','tools','star')){
        $radio=New-Object Windows.Forms.RadioButton
        $radio.Name='SceneSymbol-'+$key;$radio.Tag=$key
        $radio.AccessibleName=Get-LocalizedString -Key ('Scenes.Icon.'+$key)
        $radio.Appearance=[Windows.Forms.Appearance]::Button
        $radio.FlatStyle=[Windows.Forms.FlatStyle]::Flat
        $radio.UseVisualStyleBackColor=$false
        $radio.BackColor=$field;$radio.ForeColor=$secondary
        $radio.FlatAppearance.BorderSize=1
        $radio.FlatAppearance.BorderColor=if($hc){[Drawing.SystemColors]::ControlText}else{[Drawing.Color]::FromArgb(69,69,69)}
        $radio.FlatAppearance.CheckedBackColor=if($hc){[Drawing.SystemColors]::Highlight}else{$script:ColorSelectedRow}
        $radio.FlatAppearance.MouseOverBackColor=if($hc){[Drawing.SystemColors]::Control}else{$script:ColorHover}
        $radio.Bounds=[Drawing.Rectangle]::new((52*$i),0,44,32)
        $radio.Cursor=[Windows.Forms.Cursors]::Hand
        $radio.Checked=($key -ceq $initial)
        if($radio.Checked){$radio.FlatAppearance.BorderColor=if($hc){[Drawing.SystemColors]::Highlight}else{$script:ColorAccent}}
        $radio.Add_Paint({param($sender,$eventArgs) Paint-SceneEditorSymbol -Button $sender -Graphics $eventArgs.Graphics})
        $radio.Add_MouseEnter({$this.Invalidate()});$radio.Add_MouseLeave({$this.Invalidate()})
        $tip.SetToolTip($radio,$radio.AccessibleName)
        $symbolRow.Controls.Add($radio)
        Set-SceneEditorSymbolVisual -Button $radio
        $symbols+=@($radio);$i++
    }
    $selectedLabel=Add-SceneEditorLabel $body 'SceneEditorSelected' '' $small $secondary 16 160 358 14
    $selectedLabel.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
    foreach($y in @(176,352)){
        $line=New-Object Windows.Forms.Panel
        $line.Bounds=[Drawing.Rectangle]::new(16,$y,358,1)
        $line.BackColor=if($hc){[Drawing.SystemColors]::ControlText}else{[Drawing.Color]::FromArgb(52,52,52)}
        $body.Controls.Add($line)
    }
    [void](Add-SceneEditorLabel $body 'SceneEditorDefaultLabel' (Get-LocalizedString -Key 'Scenes.Default') $bold $primary 16 180 358 20)
    $default=New-SceneCombo -Parent $body -Name 'SceneDefaultInput' -Label (Get-LocalizedString -Key 'Scenes.Default') -Y 200 -Font $regular -SubtitleFont $small -GlyphFont $glyphFont
    $defaultHint=Add-SceneEditorLabel $body 'SceneEditorDefaultHint' (Get-LocalizedString -Key 'Scenes.EditorDefaultHint') $small $secondary 16 244 358 16
    [void](Add-SceneEditorLabel $body 'SceneEditorNextLabel' (Get-LocalizedString -Key 'Scenes.Next') $bold $primary 16 268 358 16)
    $next=New-SceneCombo -Parent $body -Name 'SceneNextInput' -Label (Get-LocalizedString -Key 'Scenes.Next') -Y 284 -Font $targetFont -SubtitleFont $small -GlyphFont $glyphFont
    [void](Add-SceneEditorLabel $body 'SceneEditorNextHint' (Get-LocalizedString -Key 'Scenes.EditorNextHint') $small $secondary 16 328 358 16)
    Add-SceneTargetChoices -Combo $default -Existing $(if($Scene){$Scene.defaultTarget}) -DefaultChoice
    Add-SceneTargetChoices -Combo $next -Existing $(if($Scene){$Scene.nextTarget})
    [void](Add-SceneEditorLabel $body 'SceneEditorPowerLabel' (Get-LocalizedString -Key 'Scenes.Power.Label') $bold $primary 16 360 358 16)
    $powerRow=New-Object Windows.Forms.Panel
    $powerRow.Name='SceneEditorPowerRow';$powerRow.Bounds=[Drawing.Rectangle]::new(16,380,358,32)
    $body.Controls.Add($powerRow)
    $powerButtons=@();$i=0
    $initialPower=if($Scene){$Scene.powerAction}else{'Restart'}
    foreach($key in @('Shutdown','Restart')){
        $radio=New-Object Windows.Forms.RadioButton
        $radio.Name='ScenePower-'+$key;$radio.Tag=$key
        $radio.Text=Get-LocalizedString -Key ('Scenes.Power.'+$key)
        $radio.AccessibleName=$radio.Text;$radio.Font=$bold
        $radio.Appearance=[Windows.Forms.Appearance]::Button
        $radio.FlatStyle=[Windows.Forms.FlatStyle]::Flat;$radio.UseVisualStyleBackColor=$false
        $radio.BackColor=$field;$radio.ForeColor=$primary
        $radio.FlatAppearance.BorderSize=1
        $radio.FlatAppearance.BorderColor=if($hc){[Drawing.SystemColors]::ControlText}else{[Drawing.Color]::FromArgb(69,69,69)}
        $radio.FlatAppearance.CheckedBackColor=if($hc){[Drawing.SystemColors]::Highlight}else{$script:ColorSelectedRow}
        $radio.FlatAppearance.MouseOverBackColor=if($hc){[Drawing.SystemColors]::Control}else{$script:ColorHover}
        $radio.Bounds=[Drawing.Rectangle]::new((184*$i),0,174,32)
        $radio.Padding=[Windows.Forms.Padding]::new(27,0,25,0)
        $radio.TextAlign=[Drawing.ContentAlignment]::MiddleCenter
        $radio.Cursor=[Windows.Forms.Cursors]::Hand
        $radio.Checked=($key -ceq $initialPower)
        if($radio.Checked){$radio.FlatAppearance.BorderColor=if($hc){[Drawing.SystemColors]::Highlight}else{$script:ColorAccent}}
        $radio.Add_Paint({
            param($sender,$eventArgs)
            $scale=$sender.Height/32.0
            $hot=$sender.Enabled -and $sender.ClientRectangle.Contains($sender.PointToClient([Windows.Forms.Cursor]::Position))
            [LenovoSceneChoiceSurface]::RoundRadioEdges($eventArgs.Graphics,$sender,$hot)
            $ink=if([Windows.Forms.SystemInformation]::HighContrast){if($sender.Checked){[Drawing.SystemColors]::HighlightText}else{[Drawing.SystemColors]::ControlText}}else{$script:ColorSecondary}
            $saved=$eventArgs.Graphics.Save()
            try {
                $eventArgs.Graphics.TranslateTransform([single](4*$scale),0)
                Paint-SceneEditorGlyph -Icon ([string]$sender.Tag).ToLowerInvariant() -Graphics $eventArgs.Graphics -Size ([Drawing.Size]::new([int](32*$scale),$sender.Height)) -Ink $ink
            } finally {$eventArgs.Graphics.Restore($saved)}
            # Keep the native exclusive RadioButton state, but render only a
            # selected check; an unchecked choice has no redundant indicator.
            if($sender.Checked){
                $g=$eventArgs.Graphics
                $hc=[Windows.Forms.SystemInformation]::HighContrast
                $indicatorInk=if($hc){[Drawing.SystemColors]::HighlightText}else{[LenovoInteractionPalette]::Hover}
                $x=[single]($sender.ClientSize.Width-20*$scale)
                $y=[single](($sender.ClientSize.Height-12*$scale)/2)
                $pen=[Drawing.Pen]::new($indicatorInk,[single]([Math]::Max(1,1.6*$scale)))
                $saved=$g.Save()
                try {
                    $g.SmoothingMode=[Drawing.Drawing2D.SmoothingMode]::AntiAlias
                    $pen.StartCap=[Drawing.Drawing2D.LineCap]::Round;$pen.EndCap=$pen.StartCap
                    $g.DrawLines($pen,[Drawing.PointF[]]@([Drawing.PointF]::new($x,$y+6*$scale),[Drawing.PointF]::new($x+4*$scale,$y+10*$scale),[Drawing.PointF]::new($x+12*$scale,$y+2*$scale)))
                } finally {$pen.Dispose();$g.Restore($saved)}
            }
        })
        $powerRow.Controls.Add($radio);$powerButtons+=@($radio);$i++
    }
    $powerHint=Add-SceneEditorLabel $body 'SceneEditorPowerHint' '' $small $secondary 16 416 358 16
    $previewDivider=New-Object Windows.Forms.Panel
    $previewDivider.Name='SceneEditorPreviewDivider';$previewDivider.Bounds=[Drawing.Rectangle]::new(16,435,358,1)
    $previewDivider.BackColor=if($hc){[Drawing.SystemColors]::ControlText}else{[Drawing.Color]::FromArgb(52,52,52)}
    $body.Controls.Add($previewDivider)
    [void](Add-SceneEditorLabel $body 'SceneEditorPreviewTitle' (Get-LocalizedString -Key 'Scenes.EditorPreview') $bold $primary 16 440 142 16)
    $previewStatus=Add-SceneEditorLabel $body 'SceneCardStatus' '' $small $secondary 162 440 212 16
    $previewStatus.TextAlign=[Drawing.ContentAlignment]::MiddleRight
    # Exact counterpart of the future/saved card at its persisted span.
    $cardWidth=if($Scene -and [int]$Scene.span -eq 2){[LenovoSceneCardStyle]::WideWidthDesign}else{[LenovoSceneCardStyle]::CompactWidthDesign}
    $preview=New-SceneCard -Mode Draft -X ([int][Math]::Round((390-$cardWidth)/2.0)) -Y 458 -Width $cardWidth -ToolTip $tip
    $previewGlyph=$preview.Controls['SceneEditorPreviewGlyph']
    $previewTitle=$preview.Controls['SceneEditorPreviewName']
    $previewDefault=$preview.Controls['SceneEditorPreviewDefault']
    $previewNext=$preview.Controls['SceneEditorPreviewNext']
    $previewPowerGlyph=$preview.Controls['SceneEditorPreviewPowerGlyph']
    $previewPower=$preview.Controls['SceneEditorPreviewPower']
    $body.Controls.Add($preview)
    $footer=New-Object Windows.Forms.Panel
    $footer.Name='SceneEditorFooter';$footer.Bounds=[Drawing.Rectangle]::new(0,644,390,46)
    $footer.BackColor=if($hc){[Drawing.SystemColors]::Control}else{[Drawing.Color]::FromArgb(16,16,16)}
    $body.Controls.Add($footer)
    $cancel=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Common.Cancel') -Glyph 'x' -X 16 -Y 4 -Width 174 -Height 36 -Footer
    $cancel.Name='SceneEditorCancel';$cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel;$footer.Controls.Add($cancel)
    $save=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.EditorSave') -Glyph 'check' -X 200 -Y 4 -Width 174 -Height 36 -Footer -Primary
    $save.Name='SceneEditorSave';$footer.Controls.Add($save)
    $save.Add_EnabledChanged({Set-SceneSaveButtonVisual -Button $this})
    foreach($button in @($cancel,$save)){$button.UseVisualStyleBackColor=$false}
    $form.CancelButton=$cancel
    $close=New-LenovoRegularDialogClose -Form $form -Header $header -SafeButton $cancel
    $close.Bounds=[Drawing.Rectangle]::new(350,7,30,30)
    $header.TabIndex=$body.Controls.Count
    $draftId=if($Operation -ceq 'Edit'){$Scene.id}else{[guid]::NewGuid().ToString('D')}
    $form.Tag=[pscustomobject]@{DraftId=$draftId;ValidatedRecord=$null;IsDirty=$false;Root=$body;Body=$body;Close=$close;Scale=0;Name=$name;Symbols=$symbols;PowerButtons=$powerButtons;SelectedPowerAction='';PowerHint=$powerHint;DefaultHint=$defaultHint;PreviewPower=$previewPower;PreviewPowerGlyph=$previewPowerGlyph;SelectedIcon='';SelectedLabel=$selectedLabel;Counter=$counter;Default=$default;Next=$next;Preview=$preview;PreviewStatus=$previewStatus;PreviewTitle=$previewTitle;PreviewGlyph=$previewGlyph;PreviewDefault=$previewDefault;PreviewNext=$previewNext;Save=$save;ToolTip=$tip;Result=$null;Operation=$Operation;Original=$Scene}
    $name.Add_TextChanged({param($sender,$eventArgs) Update-SceneEditorPreview -Form $sender.FindForm()})
    foreach($combo in @($default,$next)){$combo.Add_SelectedIndexChanged({param($sender,$eventArgs) Update-SceneEditorPreview -Form $sender.FindForm()})}
    foreach($radio in @($symbols)+@($powerButtons)){
        $radio.Add_CheckedChanged({
            param($sender,$eventArgs)
            if($sender.Parent.Name -ceq 'SceneEditorSymbols'){
                Set-SceneEditorSymbolVisual -Button $sender
            }else{
                $sender.FlatAppearance.BorderColor=if([Windows.Forms.SystemInformation]::HighContrast){if($sender.Checked){[Drawing.SystemColors]::Highlight}else{[Drawing.SystemColors]::ControlText}}elseif($sender.Checked){$script:ColorAccent}else{[Drawing.Color]::FromArgb(69,69,69)}
                $sender.Invalidate()
            }
            Update-SceneEditorPreview -Form $sender.FindForm()
        })
    }
    $save.Add_Click({
        param($sender,$eventArgs)
        $editor=$sender.FindForm();$state=$editor.Tag
        try {
            Update-SceneEditorPreview -Form $editor
            if(-not $state.Save.Enabled -or $null -eq $state.ValidatedRecord){return}
            $state.Result=$state.ValidatedRecord
            $editor.DialogResult=[Windows.Forms.DialogResult]::OK
        }
        catch {Show-ScenePersistenceNotice}
    })
    Update-SceneEditorPreview -Form $form
    return $form
}

function Confirm-SceneDeletion {
    param([Windows.Forms.Form]$Owner,$Scene)
    $form=New-Object Windows.Forms.Form
    $form.Text=Get-LocalizedString -Key 'Scenes.Delete';$form.ShowInTaskbar=$false;$form.TopMost=$true
    $form.FormBorderStyle=[Windows.Forms.FormBorderStyle]::FixedDialog;$form.MaximizeBox=$false;$form.MinimizeBox=$false
    $form.ClientSize=[Drawing.Size]::new(430,208);$form.BackColor=$script:ColorBackground
    $body=New-Object Windows.Forms.Panel;$body.Bounds=[Drawing.Rectangle]::new(0,0,430,208);$form.Controls.Add($body)
    $intent=Get-SceneIntentText $Scene
    $text=(Get-LocalizedString -Key 'Scenes.DeleteConfirm' -Values @{Name=$Scene.name})+[Environment]::NewLine+$intent.Default+[Environment]::NewLine+$intent.Next
    [void](Add-SceneTileLabel -Parent $body -Text $text -X 16 -Y 14 -Width 398 -Height 130)
    $cancel=New-SceneUiButton -Text (Get-LocalizedString -Key 'Common.Cancel') -X 16 -Y 156 -Width 190 -Height 36
    $cancel.DialogResult=[Windows.Forms.DialogResult]::Cancel;$body.Controls.Add($cancel)
    $delete=New-SceneUiButton -Text (Get-LocalizedString -Key 'Scenes.Delete') -X 224 -Y 156 -Width 190 -Height 36
    $delete.DialogResult=[Windows.Forms.DialogResult]::OK;$body.Controls.Add($delete)
    $form.CancelButton=$cancel;$form.AcceptButton=$cancel
    $form.Add_Shown({param($sender,$eventArgs) [void]$sender.CancelButton.Focus()})
    try {Prepare-LenovoDialogDpiLayout -Form $form -Owner $Owner -Role 'scene-delete';return ((Show-LenovoOwnedDialog -Form $form -Owner $Owner) -eq [Windows.Forms.DialogResult]::OK)}
    finally {$form.Dispose()}
}

function Invoke-SceneLibraryAction {
    param([Windows.Forms.Panel]$Panel,[string]$Operation,[string]$Id,[Windows.Forms.Control]$Trigger)
    if ($script:RestartVerification -or $script:ActiveOwnedDialog -or $script:ActiveAuxiliaryPopup -or $script:IsManageEntriesMode -or (Test-MaintenanceBusy)) {return}
    if((Get-SceneExecutionJournalContext -Path (Get-SceneExecutionJournalPath)).RecoveryRequired){Invoke-SceneRecoveryPresentation;return}
    $context=$Panel.Tag.Context
    if ($context.Status -cnotin @('Missing','Loaded')) {return}
    # Admission is mode-aware even if a stale native action is invoked.
    if(-not $Panel.Visible -or $script:ActiveMainView -cne 'BootScenes' -or $Operation -cnotin @('Create','Edit','Duplicate','Delete')){return}
    if(-not $Panel.Tag.Editing -and -not ($Operation -ceq 'Create' -and $context.Scenes.Count -eq 0)){return}
    $owner=$Panel.FindForm()
    try {
        $scene=if($Operation -cne 'Create'){Get-SceneByIdCore -Scenes $context.Scenes -Id $Id}else{$null}
        $record=$null
        if ($Operation -ceq 'Delete') {
            if (-not (Confirm-SceneDeletion -Owner $owner -Scene $scene)){return}
        } else {
            if(-not $Trigger -or $Trigger.IsDisposed -or $Trigger.FindForm() -ne $owner){return}
            $insertion=$null
            try {
                if($Operation -cin @('Create','Duplicate')){
                    $insertion=New-SceneInsertionPreview -Panel $Panel -Operation $Operation -Scene $scene -Scale ([double]$owner.Tag)
                    if(-not $insertion.Marker){throw 'Scene insertion projection missing'}
                    $Trigger=$insertion.Marker
                } else {
                    Show-SceneViewportControl -Viewport $Panel.Controls['SceneTileViewport'] -Control $Trigger
                }
                $record=Show-OwnedAuxiliaryPopup -Form (New-SceneEditorForm -Operation $Operation -Scene $scene) -Owner $Trigger
            } finally {Close-SceneInsertionPreview -State $insertion}
            if(-not $record){
                Update-SceneTiles -Panel $Panel -Scale ([double]$owner.Tag)
                return
            }
        }
        $Panel.Tag.Context=Complete-SceneLibraryChange -Path (Get-SceneLibraryPath) -Context $context -Operation $Operation -Id $Id -Record $record
    }
    catch {
        Show-ScenePersistenceNotice
        $Panel.Tag.Context=Get-SceneLibraryContext -Path (Get-SceneLibraryPath)
    }
    Update-SceneTiles -Panel $Panel -Scale ([double]$owner.Tag)
    if($record -and $Operation -cin @('Create','Duplicate')){
        $vp=$Panel.Controls['SceneTileViewport']
        $saved=$vp.Controls | Where-Object {$_.Name -ceq 'SceneTile' -and $_.Tag -ceq $record.id} | Select-Object -First 1
        if($saved){Show-SceneViewportControl -Viewport $vp -Control $saved}
    }
}

function Update-StartupViewConfiguration {
    param($Form)
    $combo=$Form.Tag.Body.Controls['StartupViewChoice']
    if (-not $combo) {return}
    $choice=(Get-AppMainViewPreferences).startupView
    $combo.BeginUpdate()
    try {
        $combo.Items.Clear()
        foreach($key in @('BootScenes','BootTargets','LastUsed')) {
            [void]$combo.Items.Add([pscustomobject]@{Id=$key;Label=(Get-LocalizedString -Key ('Scenes.Startup.'+$key))})
            if($choice -ceq $key){$combo.SelectedIndex=$combo.Items.Count-1}
        }
        $combo.AccessibleName=Get-LocalizedString -Key 'Scenes.StartupView'
    } finally {$combo.EndUpdate()}
}

function Add-StartupViewConfiguration {
    param($Form)
    Add-ConfigurationHeading -Form $Form -Key 'Scenes.UiHeading' -Y 710
    $label=New-Label -Text (Get-LocalizedString -Key 'Scenes.StartupView') -Font $Form.Tag.Regular -ForeColor $script:ColorPrimary -X 16 -Y 734 -Width 350 -Height 23
    $label.Name='ConfigurationLocale-Scenes.StartupView';$Form.Tag.Body.Controls.Add($label)
    $combo=New-Object Windows.Forms.ComboBox
    $combo.Name='StartupViewChoice';$combo.DropDownStyle=[Windows.Forms.ComboBoxStyle]::DropDownList
    $combo.Font=$Form.Tag.Regular;$combo.DisplayMember='Label';$combo.Bounds=[Drawing.Rectangle]::new(16,760,350,28)
    $Form.Tag.Body.Controls.Add($combo)
    Update-StartupViewConfiguration -Form $Form
    $combo.Add_SelectionChangeCommitted({
        param($sender,$eventArgs)
        try {[void](Set-AppStartupView -Policy $sender.SelectedItem.Id)}
        catch {Show-ScenePersistenceNotice;Update-StartupViewConfiguration -Form $sender.FindForm()}
    })
}
