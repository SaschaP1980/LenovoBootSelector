# LBS-286: one native confirmation and progress surface; recovery is internal.
# UI never invokes a privileged task or power process directly.
function Get-SceneExecutionJournalPath {
    return Join-Path $script:SettingsDir 'scene-execution.json'
}

function Update-SceneExecutionPresentation {
    if (-not $script:Popup -or $script:Popup.IsDisposed) {return}
    $root=$script:Popup.Controls['PopupRoot']
    if (-not $root) {return}
    $panel=$root.Controls['SceneLibraryPanel']
    if (-not $panel -or $panel.IsDisposed) {return}
    $panel.Tag.Fingerprint=''
    Update-SceneTiles -Panel $panel -Scale ([double]$script:Popup.Tag)
}

function Show-SceneExecutionUnavailable {
    param([string]$Key='Scenes.Execution.Unavailable')
    Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Execution.ResultTitle') -Heading (Get-LocalizedString -Key 'Scenes.Execution.ResultBlocked') -Message (Get-LocalizedString -Key $Key) -Kind Warning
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
    $form.Tag=[pscustomobject]@{IntentToken=(Get-SceneExecutionRecordTokenCore $scene);Confirm=$confirm;Cancel=$cancel;Progress=$progress;Close=$root.Tag.Close;Title=$title;Dimmer=$null;OwnerInterlock=$null}
    $form.Add_Disposed({
        param($sender,$eventArgs)
        try {if($sender.Tag.Dimmer){$sender.Tag.Dimmer.Dispose();$sender.Tag.Dimmer=$null}}
        finally {if($sender.Tag.OwnerInterlock){$sender.Tag.OwnerInterlock.Dispose();$sender.Tag.OwnerInterlock=$null}}
    })
    $cancel.DialogResult=[Windows.Forms.DialogResult]::None
    $root.Tag.Close.DialogResult=[Windows.Forms.DialogResult]::None
    $cancel.Add_Click({
        param($sender,$eventArgs)
        $ctx=$script:RestartVerification
        if($ctx -and [object]::ReferenceEquals($ctx.SceneProgress,$sender.FindForm()) -and -not (Test-SceneExecutionConsentAccepted $ctx)){Request-SceneExecutionCancellation}
    })
    $root.Tag.Close.Add_Click({
        param($sender,$eventArgs)
        $ctx=$script:RestartVerification
        if($ctx -and [object]::ReferenceEquals($ctx.SceneProgress,$sender.FindForm()) -and -not (Test-SceneExecutionConsentAccepted $ctx)){Request-SceneExecutionCancellation}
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
            if(-not (Test-SceneExecutionConsentAccepted $script:RestartVerification)){Request-SceneExecutionCancellation}
        }
    })
    $form.Add_KeyDown({
        param($sender,$eventArgs)
        if($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Escape){$eventArgs.Handled=$true;$eventArgs.SuppressKeyPress=$true;if(-not (Test-SceneExecutionConsentAccepted $script:RestartVerification)){Request-SceneExecutionCancellation}}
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
            # Native owner interlock keeps managed control ink unchanged, like
            # the existing auxiliary modal loop. The cutout is visual only.
            $panel=$owner.Controls['PopupRoot'].Controls['SceneLibraryPanel']
            $card=$panel.Controls['SceneTileViewport'].Controls | Where-Object {
                $_.Name -ceq 'SceneTile' -and $_.Tag -ceq $Record.id -and $_.Visible
            } | Select-Object -First 1
            if(-not $card){throw 'Scene execution origin unavailable'}
            Initialize-AuxiliaryOwnerDimmer
            $form.Tag.OwnerInterlock=[LenovoSceneOwnerInterlock]::new($owner)
            $scale=(Get-LenovoUiCoordinateScale -Screen ([Windows.Forms.Screen]::FromControl($owner))).Factor
            $form.Tag.Dimmer=[LenovoAuxiliaryOwnerDimmer]::new($owner,$card,$form,[double]$scale,(Get-PopupNavigationHoverColor),$script:ColorAccent)
            $form.Tag.Dimmer.Show($owner)
            $form.Show($owner)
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

function Update-SceneExecutionProgress {
    param($Context)
    $form=$Context.SceneProgress
    if(-not $form -or $form.IsDisposed -or $form.Name -cne 'SceneExecutionConfirmation'){throw 'Scene execution surface unavailable.'}
    $accepted=Test-SceneExecutionConsentAccepted $Context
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
        $form.Tag.Title.Text=Get-LocalizedString -Key 'Scenes.Execution.ProgressTitle'
        $form.AccessibleName=$form.Tag.Title.Text
        # The affirmative click commits the user decision, even if preparation
        # is still running. No visual or native cancellation route survives it.
        $form.AcceptButton=$null;$form.CancelButton=$null
        $form.Tag.Cancel.Enabled=$false;$form.Tag.Cancel.TabStop=$false;$form.Tag.Cancel.Visible=$false
        $form.Tag.Close.Enabled=$false;$form.Tag.Close.TabStop=$false;$form.Tag.Close.Visible=$false
    }
}

function Close-SceneExecutionProgress {
    param($Context)
    $form=$Context.SceneProgress
    if(-not $form){return}
    $Context.SceneProgress=$null
    if(-not $form.IsDisposed){
        $form.Dispose()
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

# Local RAM-only display history. The caller supplies already projected
# verified inventory; no read, refresh, persistence, remapping or telemetry.
function Update-SceneTargetPresentationCache {
    param([object[]]$Entries)
    $previous=$script:SceneTargetPresentationCache
    $cache=@{}
    if($previous){foreach($key in $previous.Keys){$cache[$key]=$previous[$key]}}
    if(@($Entries).Count -gt 256){$script:SceneTargetPresentationCache=@{};return}
    $seen=@{}
    foreach($entry in $Entries){
        $guid=ConvertTo-PortableGuidCore ([string]$entry.Guid)
        if($seen.ContainsKey($guid)){[void]$cache.Remove($guid);continue}
        $seen[$guid]=$true
        $raw=[string]$entry.RawDescription
        $drive=Get-SceneTargetDrivePresentationCore -RawDescription $raw -StorageContext $entry.LocalizationStorageContext
        $prior=$cache[$guid]
        if($drive.Status -cin @('Absent','Unknown') -and $prior -and $prior.RawDescription -ceq $raw -and $prior.Drive.Status -ceq 'Known'){
            $drive=$prior.Drive
        }
        $cache[$guid]=[pscustomobject]@{RawDescription=$raw;Title=[string]$entry.Title;Drive=$drive}
    }
    $script:SceneTargetPresentationCache=if($cache.Count -le 256){$cache}else{@{}}
}

function ConvertTo-SceneResultDisplayText {
    param([AllowNull()][string]$Value)
    if(-not $Value){return ''}
    $text=($Value -replace '[\x00-\x1f\x7f]',' ').Trim()
    # Do not expose a raw firmware identity as a fallback display label.
    if($text -match '(?i)\{?[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\}?'){return ''}
    if($text.Length -gt 512){return ($text.Substring(0,512)+[char]0x2026)}
    return $text
}

function Get-SceneExecutionBlockerNotice {
    param($Context)
    $details=$Context.SceneFailureDetails
    $blocks=@(if($details){$details.Blockers})
    $heading=Get-LocalizedString -Key 'Scenes.Execution.TargetUnconfirmedHeading'
    if($blocks.Count -and @($blocks|Where-Object {$_.Reason -cnotin @('TargetMissing','UsbUnavailable')}).Count -eq 0){
        $heading=Get-LocalizedString -Key 'Scenes.Execution.TargetUnavailableHeading'
    }
    $lines=@()
    if($details){
        $sceneName=ConvertTo-SceneResultDisplayText $details.SceneName
        if($sceneName){$lines+=((Get-LocalizedString -Key 'Scenes.Execution.BlockedScene')+': '+$sceneName)}
    }
    foreach($block in $blocks){
        if($block.Role -cnotin @('Default','Next')){continue}
        $guid=[string]$block.Guid
        $prior=if($script:SceneTargetPresentationCache){$script:SceneTargetPresentationCache[$guid]}else{$null}
        $resolved=Resolve-SceneTargetCore -Entries @($script:CurrentEntries) -Guid $guid
        $name=ConvertTo-SceneResultDisplayText (Get-EntryAlias -Guid $guid)
        if(-not $name){
            if($resolved.Status -ceq 'Present'){$name=ConvertTo-SceneResultDisplayText ([string]$resolved.Entry.Title)}
            elseif($resolved.Status -ceq 'Missing' -and $prior){$name=ConvertTo-SceneResultDisplayText $prior.Title}
        }
        if(-not $name){$name=Get-LocalizedString -Key 'Scenes.TargetNotListed'}
        $role=Get-LocalizedString -Key ('Scenes.'+$block.Role)
        $reason=Get-LocalizedString -Key $(if($block.Reason -cin @('TargetMissing','UsbUnavailable')){'Scenes.Execution.TargetUnavailableStatus'}else{'Scenes.Execution.TargetUnconfirmedStatus'})
        $lines+=('');$lines+=($role+': '+$name+' ('+$reason+')')
        $drive=$block.Drive;$lastKnown=$false
        $compatiblePrior=$prior -and (-not $block.RawDescription -or $prior.RawDescription -ceq $block.RawDescription)
        if($block.Reason -ceq 'TargetAmbiguous' -or $resolved.Status -ceq 'Ambiguous' -or ($drive -and $drive.Status -ceq 'Ambiguous')){
            $drive=$null
        }elseif((-not $drive -or $drive.Status -cne 'Known') -and $compatiblePrior -and $prior.Drive.Status -ceq 'Known'){
            $drive=$prior.Drive;$lastKnown=$true
        }
        $model=if($drive -and $drive.Status -ceq 'Known'){ConvertTo-SceneResultDisplayText $drive.Name}else{''}
        if($model -and $drive.Kind -ceq 'Associated'){
            $lines+=((Get-LocalizedString -Key $(if($lastKnown){'Scenes.Execution.DriveLastKnown'}else{'Scenes.Execution.DriveKnown'}))+': '+$model)
        }else{
            $lines+=(Get-LocalizedString -Key 'Scenes.Execution.DriveUnknown')
            if($model -and $drive.Kind -ceq 'UsbContext'){
                $lines+=((Get-LocalizedString -Key $(if($lastKnown){'Scenes.Execution.UsbLastKnown'}else{'Scenes.Execution.UsbObserved'}))+': '+$model)
            }
        }
    }
    if(-not $blocks.Count){$lines+=(Get-LocalizedString -Key 'Scenes.Execution.TargetUnavailable')}
    $lines+=('')
    $state=$Context.SceneState
    if($state){
        # A retry may have had effects before a new attempt. Explicitly
        # distinguish earlier effects from the current attempt's status.
        if($Context.SceneRepairUsed){$lines+=(Get-LocalizedString -Key 'Scenes.Execution.PriorAttemptEffects')}
        elseif(-not $Context.SceneJournalError -and $state.DefaultEffect -ceq 'NotStarted' -and $state.NextEffect -ceq 'NotStarted' -and $state.PowerEffect -ceq 'NotStarted'){
            $lines+=(Get-LocalizedString -Key 'Scenes.Execution.NoEffectsRequested')
        }
        $lines+=(Get-SceneExecutionEffectText $state.DefaultEffect $state.NextEffect $state.PowerEffect)
    }elseif($Context.SceneReadPhaseStage -ceq 'Prepare' -and -not $Context.SceneJournalStarted -and -not $Context.SceneRepairUsed -and -not $Context.SceneJournalError){
        $lines+=(Get-LocalizedString -Key 'Scenes.Execution.NoEffectsRequested')
    }else{
        $lines+=(Get-LocalizedString -Key 'Scenes.Execution.ResultBlocked')
    }
    return [pscustomobject]@{Heading=$heading;Message=(($lines -join [Environment]::NewLine).Trim())}
}

function Show-SceneExecutionOutcome {
    param($Context,[string]$Event)
    Update-SceneExecutionPresentation
    $state=$Context.SceneState
    if($Event -ceq 'Cancel' -and (-not $state -or ($state.DefaultEffect -ceq 'NotStarted' -and $state.NextEffect -ceq 'NotStarted' -and $state.PowerEffect -ceq 'NotStarted'))){return}
    $key=if($state -and $state.Outcome -ceq 'PowerRequested'){'Scenes.Execution.ResultRequested'}elseif($state -and $state.Outcome -ceq 'Cancelled'){'Scenes.Execution.ResultCancelled'}else{'Scenes.Execution.ResultUnknown'}
    $effects=$state -and ($state.DefaultEffect -cnotin @('NotStarted','Unchanged') -or $state.NextEffect -cne 'NotStarted' -or $state.PowerEffect -cne 'NotStarted')
    $message=if(-not $effects -and $Event -cne 'Cancel'){Get-LocalizedString -Key 'Scenes.Execution.Unavailable'}else{Get-LocalizedString -Key $key}
    $heading=Get-LocalizedString -Key 'Scenes.Execution.ResultBlocked'
    $targetFailure=$Context.PSObject.Properties['SceneFailureKey'] -and $Context.SceneFailureKey -ceq 'Scenes.Execution.TargetUnavailable'
    if($targetFailure){
        try {
            $notice=Get-SceneExecutionBlockerNotice -Context $Context
            $heading=$notice.Heading;$message=$notice.Message
        } catch {
            # Presentation must remain safe even if optional cached details
            # cannot be rendered. Preserve known/uncertain effect reporting.
            $heading=Get-LocalizedString -Key 'Scenes.Execution.TargetUnconfirmedHeading'
            $message=Get-LocalizedString -Key 'Scenes.Execution.TargetUnavailable'
            if($state){$message+=[Environment]::NewLine+[Environment]::NewLine+(Get-SceneExecutionEffectText $state.DefaultEffect $state.NextEffect $state.PowerEffect)}
        }
    }elseif($Context.PSObject.Properties['SceneFailureKey'] -and $Context.SceneFailureKey){$message=Get-LocalizedString -Key $Context.SceneFailureKey}
    if($effects -and -not $targetFailure){$message+=[Environment]::NewLine+[Environment]::NewLine+(Get-SceneExecutionEffectText $state.DefaultEffect $state.NextEffect $state.PowerEffect)}
    if($Context.SceneJournalError){$message+=[Environment]::NewLine+(Get-LocalizedString -Key 'Scenes.Execution.JournalError')}
    Show-LenovoNoticeDialog -Title (Get-LocalizedString -Key 'Scenes.Execution.ResultTitle') -Heading $heading -Message $message -Kind Warning
}

