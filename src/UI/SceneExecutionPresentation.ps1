# LBS-286 Part 4: native confirmation, progress and read-only recovery.
# UI never invokes a privileged task or power process directly.
function Get-SceneExecutionJournalPath {
    return Join-Path $script:SettingsDir 'scene-execution.json'
}

function Update-SceneRecoveryPresentation {
    if (-not $script:Popup -or $script:Popup.IsDisposed) {return}
    $root=$script:Popup.Controls['PopupRoot']
    if (-not $root) {return}
    $panel=$root.Controls['SceneLibraryPanel']
    if (-not $panel -or $panel.IsDisposed) {return}
    $panel.Tag.Recovery=Get-SceneExecutionJournalContext -Path (Get-SceneExecutionJournalPath)
    $panel.Tag.Fingerprint=''
    Update-SceneTiles -Panel $panel -Scale ([double]$script:Popup.Tag)
}

function Show-SceneExecutionUnavailable {
    Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Execution.ResultTitle') -Heading (Get-LocalizedString -Key 'Scenes.Execution.ResultBlocked') -Message (Get-LocalizedString -Key 'Scenes.Execution.Unavailable') -Kind Warning
}

function Invoke-SceneRecoveryPresentation {
    if ($script:RestartVerification -or $script:ActiveOwnedDialog -or $script:ActiveAuxiliaryPopup) {return}
    $path=Get-SceneExecutionJournalPath
    $journal=Get-SceneExecutionJournalContext -Path $path
    if (-not $journal.RecoveryRequired) {Update-SceneRecoveryPresentation;return}
    if ($journal.Status -cne 'Loaded') {
        Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Execution.RecoveryTitle') -Heading (Get-LocalizedString -Key 'Scenes.Execution.ResultBlocked') -Message (Get-LocalizedString -Key 'Scenes.Execution.RecoveryInvalid') -Kind Warning
        return
    }
    if (-not (Start-SceneRecoveryInspection -JournalPath $path)) {Show-SceneExecutionUnavailable}
}

# One owned modeless surface, protected by the same exclusive application
# reservation as the former progress dialog. The form never starts a writer.
function New-SceneExecutionConfirmationForm {
    param($Record)
    $scene=ConvertTo-SceneRecordCore $Record
    $form=[Windows.Forms.Form]::new()
    $form.Name='SceneExecutionConfirmation';$form.FormBorderStyle=[Windows.Forms.FormBorderStyle]::None
    $form.ShowInTaskbar=$false;$form.TopMost=$true;$form.KeyPreview=$true;$form.ClientSize=[Drawing.Size]::new(500,340)
    $root=[Windows.Forms.Panel]::new();$root.Name='SceneExecutionRoot';$form.Controls.Add($root)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $primary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorPrimary}
    $secondary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorSecondary}
    $surface=if($hc){[Drawing.SystemColors]::Window}else{[Drawing.Color]::FromArgb(21,21,21)}
    $titleFont=[Drawing.Font]::new('Segoe UI',[single]11,[Drawing.FontStyle]::Bold)
    $bodyFont=[Drawing.Font]::new('Segoe UI',[single]9.5)
    $captionFont=[Drawing.Font]::new('Segoe UI',[single]9)
    $fonts=@($titleFont,$bodyFont,$captionFont)
    $form.Add_Disposed({foreach($font in $fonts){$font.Dispose()}}.GetNewClosure())
    $title=New-Label -Text (Get-LocalizedString -Key 'Scenes.Execution.ConfirmTitle') -Font $titleFont -ForeColor $primary -X 20 -Y 12 -Width 440 -Height 24
    $divider=[Windows.Forms.Panel]::new();$divider.BackColor=$script:ColorAccent
    $heading=New-Label -Text $scene.name -Font $titleFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 24
    $heading.Name='SceneExecutionName';$heading.AccessibleName=$heading.Text
    $glyph=[LenovoStatusIcon]::new([LenovoStatusKind]::Warning,24,30)
    $default=if($scene.defaultIntent -ceq 'KeepUnchanged'){Get-LocalizedString -Key 'Scenes.EditorKeepDefault'}else{Get-SceneTargetText -Guid $scene.defaultTarget}
    $next=Get-SceneTargetText -Guid $scene.nextTarget
    $blocks=@(
        @{Name='SceneExecutionDefault';Caption=(Get-LocalizedString -Key 'Scenes.Default');Value=$default},
        @{Name='SceneExecutionNext';Caption=(Get-LocalizedString -Key 'Scenes.Next');Value=$next}
    )
    $content=@($heading)
    foreach($block in $blocks){
        $label=New-Label -Text $block.Caption -Font $captionFont -ForeColor $secondary -X 20 -Y 0 -Width 440 -Height 24
        $value=New-Label -Text $block.Value -Font $bodyFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 24
        $value.Name=$block.Name+'Value';$value.AccessibleName=$block.Caption;$value.AccessibleDescription=$value.Text
        $content+=,(New-LenovoDialogInformationBlock -Name $block.Name -Caption $label -Value $value -Surface $surface)
    }
    $power=New-Label -Text (Get-LocalizedString -Key ('Scenes.Execution.Power.'+$scene.powerAction)) -Font $bodyFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 32
    $power.Name='SceneExecutionPowerValue';$power.AccessibleName=$power.Text
    $content+=,$power
    # Label-based native raster integrates with the existing regular dialog's
    # measured/scrollable DPI layout, without a new timer or progress window.
    $progress=New-Label -Text '' -Font $bodyFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 22
    $progress.Name='SceneExecutionProgressBar';$progress.TabStop=$false
    $progress.AccessibleRole=[Windows.Forms.AccessibleRole]::ProgressBar
    $progress.AccessibleName=Get-LocalizedString -Key 'Scenes.Execution.ProgressTitle'
    $progress.Tag=0;$progress.AccessibleDescription='0%';$progress.Visible=$false
    $progress.Add_Paint({
        param($sender,$eventArgs)
        $h=[Math]::Max(4,[int][Math]::Round($sender.Height*0.36))
        $y=[int][Math]::Floor(($sender.Height-$h)/2.0)
        $track=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::ControlDark}else{[Drawing.Color]::FromArgb(62,62,62)}
        $ink=if([Windows.Forms.SystemInformation]::HighContrast){[Drawing.SystemColors]::Highlight}else{$script:ColorAccent}
        $trackBrush=[Drawing.SolidBrush]::new($track);$inkBrush=[Drawing.SolidBrush]::new($ink)
        try {
            $eventArgs.Graphics.FillRectangle($trackBrush,0,$y,$sender.Width,$h)
            $w=[int][Math]::Round($sender.Width*[int]$sender.Tag/100.0)
            if($w -gt 0){$eventArgs.Graphics.FillRectangle($inkBrush,0,$y,$w,$h)}
        } finally {$trackBrush.Dispose();$inkBrush.Dispose()}
    })
    $content+=,$progress
    $cancel=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Common.Cancel') -Glyph 'x' -X 0 -Y 0 -Width 150 -Height 36 -Footer
    $cancel.Name='SceneExecutionStop';$cancel.TabIndex=0
    # The affirmative choice must not imply a known target when the local
    # display identity cannot be resolved. Protected preparation still decides.
    $confirm=New-SceneIconTextAction -Text (Get-LocalizedString -Key ($scene.powerAction+'.Action')) -Glyph $(if($scene.powerAction -ceq 'Restart'){'restart'}else{'shutdown'}) -X 0 -Y 0 -Width 180 -Height 36 -Footer -Primary
    $confirm.Name='SceneConfirmButton';$confirm.TabIndex=1
    $known=(Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $scene.nextTarget).Status -ceq 'Present'
    if($scene.defaultIntent -ceq 'SetTarget'){$known=$known -and (Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $scene.defaultTarget).Status -ceq 'Present'}
    $confirm.Enabled=[bool]$known;$confirm.TabStop=$confirm.Enabled
    $form.AcceptButton=$cancel;$form.CancelButton=$cancel
    Initialize-LenovoRegularDialog -Form $form -Root $root -Title $title -Divider $divider -Glyph $glyph -Content $content -Buttons @($cancel,$confirm)
    $form.Tag=[pscustomobject]@{IntentToken=(Get-SceneExecutionRecordTokenCore $scene);Confirm=$confirm;Cancel=$cancel;Progress=$progress;Close=$root.Tag.Close;Title=$title}
    $cancel.DialogResult=[Windows.Forms.DialogResult]::None
    $root.Tag.Close.DialogResult=[Windows.Forms.DialogResult]::None
    $cancel.Add_Click({
        param($sender,$eventArgs)
        $ctx=$script:RestartVerification
        if($ctx -and [object]::ReferenceEquals($ctx.SceneProgress,$sender.FindForm())){Request-SceneExecutionCancellation}
    })
    $root.Tag.Close.Add_Click({
        param($sender,$eventArgs)
        $ctx=$script:RestartVerification
        if($ctx -and [object]::ReferenceEquals($ctx.SceneProgress,$sender.FindForm())){Request-SceneExecutionCancellation}
    })
    $confirm.Add_Click({
        param($sender,$eventArgs)
        $ctx=$script:RestartVerification;$dialog=$sender.FindForm()
        if($ctx -and [object]::ReferenceEquals($ctx.SceneProgress,$dialog)){Request-SceneExecutionConsent -Context $ctx -RecordToken $dialog.Tag.IntentToken}
    })
    $form.Add_FormClosing({
        param($sender,$eventArgs)
        if($script:RestartVerification -and [object]::ReferenceEquals($script:RestartVerification.SceneProgress,$sender) -and $eventArgs.CloseReason -eq [Windows.Forms.CloseReason]::UserClosing){
            $eventArgs.Cancel=$true
            Request-SceneExecutionCancellation
        }
    })
    $form.Add_KeyDown({
        param($sender,$eventArgs)
        if($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Escape){$eventArgs.Handled=$true;$eventArgs.SuppressKeyPress=$true;Request-SceneExecutionCancellation}
    })
    $form.Add_Shown({param($sender,$eventArgs) [void]$sender.CancelButton.Focus()})
    if($hc){
        $root.BackColor=[Drawing.SystemColors]::Window;$form.BackColor=$root.BackColor
        foreach($panel in @($root.Tag.Header,$root.Tag.Viewport,$root.Tag.Body,$root.Tag.Footer)){$panel.BackColor=$root.BackColor}
        $title.BackColor=$root.BackColor;$divider.BackColor=[Drawing.SystemColors]::WindowText
    }
    return $form
}

function Open-SceneExecutionConfirmation {
    param($Context,$Record)
    $form=New-SceneExecutionConfirmationForm -Record $Record
    $Context.SceneProgress=$form
    $owner=Get-LenovoDialogOwner
    try {
        Prepare-LenovoDialogDpiLayout -Form $form -Owner $owner -Role 'scene-execution-confirmation'
        if($owner -and -not $owner.IsDisposed -and $owner.Visible){
            $form.Show($owner)
            $owner.Enabled=$false
        }else{$form.Show()}
    }catch{Close-SceneExecutionProgress -Context $Context;throw}
}

# Milestones represent completed protected operations, not elapsed time.
# An unnecessary default write and readback are excluded from the total.
function Get-SceneExecutionProgressValue {
    param($Context)
    $state=$Context.SceneState
    if(-not $state){return 0}
    $plan=(Read-BoundedPreferencesJsonCore $state.PlanJson).Value
    $change=($plan.Record.defaultIntent -ceq 'SetTarget' -and [string]$plan.BeforeDefaultGuid -cne [string]$plan.IntendedDefaultGuid)
    $extra=if($change){2}else{0}
    $done=switch -CaseSensitive ($state.Stage){
        'Confirm' {1}
        'Revalidate' {1}
        'DefaultWrite' {2}
        'AfterDefault' {3}
        'NextWrite' {2+$extra}
        'AfterNext' {3+$extra}
        'FinalRead' {4+$extra}
        'Dispatch' {5+$extra}
        'Terminal' {if($state.Outcome -ceq 'PowerRequested'){6+$extra}else{0}}
        default {0}
    }
    return [int][Math]::Floor(100*$done/(6+$extra))
}

function New-SceneExecutionProgressForm {
    $form=[Windows.Forms.Form]::new()
    $form.Name='SceneExecutionProgress';$form.FormBorderStyle=[Windows.Forms.FormBorderStyle]::None
    $form.ShowInTaskbar=$false;$form.TopMost=$true;$form.KeyPreview=$true;$form.ClientSize=[Drawing.Size]::new(500,280)
    $root=[Windows.Forms.Panel]::new();$form.Controls.Add($root)
    $hc=[Windows.Forms.SystemInformation]::HighContrast
    $primary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorPrimary}
    $secondary=if($hc){[Drawing.SystemColors]::WindowText}else{$script:ColorSecondary}
    $titleFont=[Drawing.Font]::new('Segoe UI',[single]11,[Drawing.FontStyle]::Bold)
    $bodyFont=[Drawing.Font]::new('Segoe UI',[single]9.5)
    $fonts=@($titleFont,$bodyFont)
    $form.Add_Disposed({foreach($font in $fonts){$font.Dispose()}}.GetNewClosure())
    $title=New-Label -Text (Get-LocalizedString -Key 'Scenes.Execution.ProgressTitle') -Font $titleFont -ForeColor $primary -X 20 -Y 12 -Width 440 -Height 24
    $divider=[Windows.Forms.Panel]::new();$divider.BackColor=$script:ColorAccent
    $glyph=[LenovoStatusIcon]::new([LenovoStatusKind]::Info,24,30)
    $heading=New-Label -Text (Get-LocalizedString -Key 'Scenes.Execution.Stage.Prepare') -Font $titleFont -ForeColor $primary -X 20 -Y 0 -Width 440 -Height 48
    $heading.Name='SceneExecutionStage'
    $detail=New-Label -Text (Get-LocalizedString -Key 'Scenes.Execution.ProgressDetail') -Font $bodyFont -ForeColor $secondary -X 20 -Y 0 -Width 440 -Height 90
    $detail.Name='SceneExecutionDetail'
    $stop=New-SceneIconTextAction -Text (Get-LocalizedString -Key 'Scenes.Execution.Stop') -Glyph 'x' -X 0 -Y 0 -Width 150 -Height 36 -Footer
    $stop.Name='SceneExecutionStop';$stop.TabIndex=0
    $stop.Add_Click({Request-SceneExecutionCancellation})
    $form.Add_FormClosing({
        param($sender,$eventArgs)
        if ($script:RestartVerification -and [object]::ReferenceEquals($script:RestartVerification.SceneProgress,$sender) -and $eventArgs.CloseReason -eq [Windows.Forms.CloseReason]::UserClosing) {
            $eventArgs.Cancel=$true
            Request-SceneExecutionCancellation
        }
    })
    $form.Add_KeyDown({
        param($sender,$eventArgs)
        if($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Escape){$eventArgs.Handled=$true;$eventArgs.SuppressKeyPress=$true;Request-SceneExecutionCancellation}
    })
    Initialize-LenovoRegularDialog -Form $form -Root $root -Title $title -Divider $divider -Glyph $glyph -Content @($heading,$detail) -Buttons @($stop)
    if($hc){
        $root.BackColor=[Drawing.SystemColors]::Window;$form.BackColor=$root.BackColor
        foreach($panel in @($root.Tag.Header,$root.Tag.Viewport,$root.Tag.Body,$root.Tag.Footer)){$panel.BackColor=$root.BackColor}
        $title.BackColor=$root.BackColor;$divider.BackColor=[Drawing.SystemColors]::WindowText
    }
    return $form
}

function Update-SceneExecutionProgress {
    param($Context)
    if($Context.SceneReadPhaseStage -cne 'Recovery'){
        $form=$Context.SceneProgress
        if(-not $form -or $form.IsDisposed -or $form.Name -cne 'SceneExecutionConfirmation'){throw 'Scene execution surface unavailable.'}
        $accepted=$Context.Confirmed -or ($Context.PSObject.Properties['SceneConsentUtc'] -and $Context.SceneConsentUtc)
        # An ordinary refresh may resolve previously unavailable display
        # identities. Only update the unaccepted surface; never alter intent
        # presented to an already consenting user.
        if(-not $accepted -and $Context.SceneState -and $Context.SceneState.Stage -ceq 'Confirm'){
            $record=(Read-BoundedPreferencesJsonCore $Context.SceneState.PlanJson).Value.Record
            $default=$form.Controls.Find('SceneExecutionDefaultValue',$true)|Select-Object -First 1
            $next=$form.Controls.Find('SceneExecutionNextValue',$true)|Select-Object -First 1
            $default.Text=if($record.defaultIntent -ceq 'KeepUnchanged'){Get-LocalizedString -Key 'Scenes.EditorKeepDefault'}else{Get-SceneTargetText -Guid $record.defaultTarget}
            $next.Text=Get-SceneTargetText -Guid $record.nextTarget
            $default.AccessibleDescription=$default.Text;$next.AccessibleDescription=$next.Text
            $known=(Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $record.nextTarget).Status -ceq 'Present'
            if($record.defaultIntent -ceq 'SetTarget'){$known=$known -and (Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $record.defaultTarget).Status -ceq 'Present'}
            $form.Tag.Confirm.Enabled=[bool]$known;$form.Tag.Confirm.TabStop=$form.Tag.Confirm.Enabled
        }
        if($accepted){
            $form.Tag.Confirm.Enabled=$false;$form.Tag.Confirm.TabStop=$false;$form.Tag.Confirm.Visible=$false
            $form.Tag.Progress.Visible=$true
            $value=Get-SceneExecutionProgressValue -Context $Context
            if($value -ge [int]$form.Tag.Progress.Tag){
                $form.Tag.Progress.Tag=$value;$form.Tag.Progress.AccessibleDescription=([string]$value+'%');$form.Tag.Progress.Invalidate()
            }
            $form.Tag.Cancel.Text=Get-LocalizedString -Key 'Scenes.Execution.Stop'
            $form.Tag.Cancel.AccessibleName=$form.Tag.Cancel.Text
            $form.Tag.Title.Text=Get-LocalizedString -Key 'Scenes.Execution.ProgressTitle'
            $form.AccessibleName=$form.Tag.Title.Text
            $canStop=($Context.Stage -cnotin @('dispatching','requested') -and -not ($Context.SceneState -and ($Context.SceneState.CancelRequested -or $Context.SceneState.Stage -ceq 'Dispatch')))
            $form.Tag.Cancel.Enabled=$canStop;$form.Tag.Cancel.TabStop=$canStop
            $form.Tag.Close.Enabled=$canStop;$form.Tag.Close.TabStop=$canStop
        }
        return
    }
    $stage=if($Context.SceneReadPhaseStage -ceq 'Recovery'){'Recovery'}elseif(-not $Context.SceneState){'Prepare'}else{$Context.SceneState.Stage}
    if($Context.SceneState -and $Context.SceneState.CancelRequested){$stage='Stopping'}
    if($Context.Stage -cin @('dispatching','requested')){$stage='Dispatch'}
    if($stage -cnotin @('Prepare','Revalidate','DefaultWrite','AfterDefault','NextWrite','AfterNext','FinalRead','Dispatch','Recovery','Stopping')){return}
    if(-not $Context.SceneProgress -or $Context.SceneProgress.IsDisposed){
        $form=New-SceneExecutionProgressForm
        $Context.SceneProgress=$form
        $owner=Get-LenovoDialogOwner
        try {
            Prepare-LenovoDialogDpiLayout -Form $form -Owner $owner -Role 'scene-execution-progress'
            if($owner -and -not $owner.IsDisposed -and $owner.Visible){
                $form.Show($owner)
                $owner.Enabled=$false
            }else{$form.Show()}
        }catch{Close-SceneExecutionProgress -Context $Context;throw}
    }
    $form=$Context.SceneProgress
    $heading=$form.Controls.Find('SceneExecutionStage',$true)|Select-Object -First 1
    $stop=$form.Controls.Find('SceneExecutionStop',$true)|Select-Object -First 1
    $heading.Text=Get-LocalizedString -Key ('Scenes.Execution.Stage.'+$stage)
    $heading.AccessibleName=$heading.Text
    $stop.Enabled=($stage -cnotin @('Dispatch','Stopping'))
    $stop.TabStop=$stop.Enabled
}

function Close-SceneExecutionProgress {
    param($Context)
    $form=$Context.SceneProgress
    if(-not $form){return}
    $Context.SceneProgress=$null
    if(-not $form.IsDisposed){
        $owner=$form.Owner
        try {$form.Dispose()}
        finally {if($owner -and -not $owner.IsDisposed){$owner.Enabled=$true}}
    }
}

function Get-SceneExecutionEffectText {
    param($DefaultEffect,$NextEffect,$PowerEffect)
    return (@(
        ((Get-LocalizedString -Key 'Scenes.Default')+': '+(Get-LocalizedString -Key ('Scenes.Execution.Effect.'+$DefaultEffect))),
        ((Get-LocalizedString -Key 'Scenes.Next')+': '+(Get-LocalizedString -Key ('Scenes.Execution.Effect.'+$NextEffect))),
        ((Get-LocalizedString -Key 'Scenes.Power.Label')+': '+(Get-LocalizedString -Key ('Scenes.Execution.Effect.'+$PowerEffect)))
    ) -join [Environment]::NewLine)
}

function Show-SceneExecutionOutcome {
    param($Context,[string]$Event)
    Update-SceneRecoveryPresentation
    $state=$Context.SceneState
    if($Event -ceq 'Cancel' -and (-not $state -or ($state.DefaultEffect -ceq 'NotStarted' -and $state.NextEffect -ceq 'NotStarted' -and $state.PowerEffect -ceq 'NotStarted'))){return}
    $key=if($state -and $state.Outcome -ceq 'PowerRequested'){'Scenes.Execution.ResultRequested'}elseif($state -and $state.Outcome -ceq 'Cancelled'){'Scenes.Execution.ResultCancelled'}else{'Scenes.Execution.ResultUnknown'}
    $effects=$state -and ($state.DefaultEffect -cnotin @('NotStarted','Unchanged') -or $state.NextEffect -cne 'NotStarted' -or $state.PowerEffect -cne 'NotStarted')
    $message=if(-not $effects -and $Event -cne 'Cancel'){Get-LocalizedString -Key 'Scenes.Execution.Unavailable'}else{Get-LocalizedString -Key $key}
    if($Context.PSObject.Properties['SceneFailureKey'] -and $Context.SceneFailureKey){$message=Get-LocalizedString -Key $Context.SceneFailureKey}
    if($effects){$message+=[Environment]::NewLine+[Environment]::NewLine+(Get-SceneExecutionEffectText $state.DefaultEffect $state.NextEffect $state.PowerEffect)}
    if($Context.SceneJournalError){$message+=[Environment]::NewLine+(Get-LocalizedString -Key 'Scenes.Execution.JournalError')}
    Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Execution.ResultTitle') -Heading (Get-LocalizedString -Key 'Scenes.Execution.ResultBlocked') -Message $message -Kind Warning
}

function Confirm-SceneRecoveryInspection {
    param($Context,$Evidence,$Proof)
    $record=$Context.SceneRecovery.Record
    $effects=Get-SceneExecutionEffectText $record.defaultEffect $record.nextEffect $record.powerEffect
    $default=if($Proof.DefaultKind -ceq 'none'){Get-LocalizedString -Key 'SystemStatus.NoDefault'}else{Get-SceneTargetText -Guid $Proof.DefaultGuid}
    $next=if($Evidence.Guid){Get-SceneTargetText -Guid $Evidence.Guid}else{Get-LocalizedString -Key 'Boot.DefaultOrder'}
    $values=(@(
        ((Get-LocalizedString -Key 'Scenes.Default')+': '+$default),
        ((Get-LocalizedString -Key 'Scenes.Next')+': '+$next),
        ($Evidence.ObservedUtc.ToLocalTime().ToString('G'))
    ) -join [Environment]::NewLine)
    $message=(Get-LocalizedString -Key 'Scenes.Execution.RecoveryDetail')+[Environment]::NewLine+[Environment]::NewLine+$effects+[Environment]::NewLine+[Environment]::NewLine+(Get-LocalizedString -Key 'Scenes.Execution.RecoveryNotice')
    $choice=[pscustomobject]@{Accepted=$false}
    Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Execution.RecoveryTitle') -Heading (Get-LocalizedString -Key 'Scenes.Execution.RecoveryTitle') -Message $message -ValueCaption (Get-LocalizedString -Key 'Scenes.Execution.RecoveryObserved') -ValueText $values -Kind Warning -SecondaryButtonText (Get-LocalizedString -Key 'Scenes.Execution.RecoveryAcknowledge') -SecondaryAction ({$choice.Accepted=$true;return $true}.GetNewClosure()) -PromoteSecondaryAction -DismissButtonText (Get-LocalizedString -Key 'Common.Close')
    return [bool]$choice.Accepted
}
