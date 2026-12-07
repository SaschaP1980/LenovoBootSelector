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

function Confirm-SceneExecutionPlan {
    param($Context,$State)
    $intent=(Read-BoundedPreferencesJsonCore $State.PlanJson).Value
    $record=$intent.Record
    $plan=[pscustomobject]@{
        Readiness='Available';Reason='Ready';Name=$record.name;DefaultIntent=$record.defaultIntent
        CurrentDefaultKind=$intent.BeforeDefaultKind;CurrentDefaultGuid=$intent.BeforeDefaultGuid
        IntendedDefaultGuid=$intent.IntendedDefaultGuid;CurrentNextKind=$intent.BeforeNextKind
        CurrentNextGuid=$intent.BeforeNextGuid;NextGuid=$record.nextTarget;PowerAction=$record.powerAction
        ObservedUtc=$Context.ScenePreparedObservedUtc;SnapshotKind='Protected'
    }
    $form=New-SceneReadinessPreviewForm -Plan $plan -CanRefresh $false -Confirmation
    try {
        $owner=Get-LenovoDialogOwner
        Prepare-LenovoDialogDpiLayout -Form $form -Owner $owner -Role 'scene-execution-confirmation'
        # Default Enter/Escape is Close. Expiry is enforced by the core,
        # and the UI also withdraws the affirmative choice at the deadline.
        $form.Add_Shown({param($sender,$eventArgs) [void]$sender.CancelButton.Focus()})
        $timer=[Windows.Forms.Timer]::new()
        $timer.Interval=[Math]::Max(1,[int](30000-([datetime]::UtcNow-$State.StageUtc).TotalMilliseconds))
        $formLocal=$form
        $timer.Add_Tick({
            param($sender,$eventArgs)
            $sender.Stop()
            if(-not $formLocal.IsDisposed){$formLocal.DialogResult=[Windows.Forms.DialogResult]::Cancel;$formLocal.Close()}
        }.GetNewClosure())
        try {$timer.Start();return ((Show-LenovoOwnedDialog -Form $form -Owner $owner) -eq [Windows.Forms.DialogResult]::Yes)}
        finally {$timer.Stop();$timer.Dispose()}
    } finally {$form.Dispose()}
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
    $message=Get-LocalizedString -Key $key
    if($state){$message+=[Environment]::NewLine+[Environment]::NewLine+(Get-SceneExecutionEffectText $state.DefaultEffect $state.NextEffect $state.PowerEffect)}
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
