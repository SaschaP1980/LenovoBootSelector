# LBS-287/LBS-297: one explicit, unelevated power-action admission owner. Two independent
# protected readbacks; never use the observed selection as the expected intent.
# Existing background worker/timer infrastructure is reused only while active.

# A normal read-only refresh can finish under a reserved restart request.
# Other operations, cold readiness and queued refresh escalations still block.
function Get-RestartAdmissionBlocker {
    param([switch]$AllowRefreshWait)
    if ($script:ExitRequested) { return 'exiting' }
    if ($script:BootNextPendingGuid) { return 'bootnext-pending' }
    if ($script:DefaultTargetChangePending) { return 'default-pending' }
    if ($script:IsManageEntriesMode) { return 'manage-mode' }
    if ($script:PreferencesUiActive -or $script:ActiveOwnedDialog -or $script:ActiveAuxiliaryPopup) { return 'modal-active' }
    if ($script:TaskBrokerInstallInProgress -or $script:TaskBrokerRemoveInProgress -or (Test-MaintenanceBusy)) { return 'maintenance' }
    $caps=Get-CurrentSystemFunctionsCapabilities
    if (-not $caps.CanRestart -or [string]$caps.State -ne 'Ready') { return ('readiness-'+[string]$caps.State) }
    if ($script:BackgroundRefreshState -and (Test-BackgroundRefreshActive -State $script:BackgroundRefreshState)) {
        if (-not $AllowRefreshWait -or
            $script:BackgroundRefreshState.ActiveRequest.Origin -notin @('Popup','Background','Manual') -or
            $script:BackgroundRefreshState.PendingRequest) { return 'refresh-active' }
    }
    return ''
}

# One in-process reservation slot is shared by manual power requests and
# the scene coordinator. This does not grant a privileged operation.
function Try-ReservePowerActionContext {
    param($Context)
    if (-not $Context -or $script:RestartVerification) { return $false }
    $script:RestartVerification=$Context
    return $true
}

function Test-RestartAdmission {
    return (-not (Get-RestartAdmissionBlocker))
}

function Get-RestartIntentDisplayName {
    param([AllowNull()][string]$Guid)
    if (-not $Guid) { return (Get-LocalizedString -Key 'Boot.DefaultOrder') }
    $entry=Get-EntryByGuid $Guid
    if ($entry) { return [string](Get-EntryDisplayTitle -Entry $entry) }
    return (Get-LocalizedString -Key 'Settings.DefaultTargetUnavailable')
}

# Restart and shutdown share the same reservation, readbacks and cancellation.
# Only the fixed action identity controls wording and final command dispatch.
function Get-PowerActionLocalizedString {
    param($Context,[string]$Suffix,$Values)
    $prefix=if ($Context.Action -eq 'Shutdown') { 'Shutdown' } else { 'Restart' }
    return (Get-LocalizedString -Key ($prefix+'.'+$Suffix) -Values $Values)
}

function Write-RestartVerificationEvent {
    param($Context,[string]$Outcome,[bool]$Success,$Evidence,[bool]$Dispatched=$false,$Failure=$null)
    Write-RuntimeDiagnosticEvent -Event $(if ($Context.Action -eq 'Shutdown') { 'SHUTDOWN_VERIFICATION' } else { 'RESTART_VERIFICATION' }) -Stage ([string]$Context.Stage) -Success $Success -ErrorRecord $Failure -Level $(if ($Success) { 'info' } else { 'warning' }) -Data (New-RuntimeDiagnosticData @{
        requestId=[string]$Context.Id; action=[string]$Context.Action; expectedGuid=[string]$Context.ExpectedGuid
        observedGuid=if ($Evidence) { [string]$Evidence.Guid } else { $null }
        observedUtc=if ($Evidence) { $Evidence.ObservedUtc } else { $null }
        outcome=$Outcome; blocker=[string]$Context.Blocker; confirmed=[bool]$Context.Confirmed; dispatched=$Dispatched
    })
}

function Clear-RestartVerificationWorker {
    param($Context)
    if ($Context.Timer) {
        try { $Context.Timer.Stop(); $Context.Timer.Dispose() } catch { Write-Verbose 'Restart timer disposal failed.' }
        $Context.Timer=$null
    }
    if ($Context.Process) {
        try {
            # Never kill a dispatched shutdown command. Only our read-only
            # child may be retired. A started SYSTEM read task may finish later.
            if ($Context.Stage -in @('pre-confirmation','post-confirmation') -and -not $Context.Process.HasExited) { $Context.Process.Kill() }
        } catch { Write-Verbose 'Restart child cleanup failed.' }
        try { $Context.Process.Dispose() } catch { Write-Verbose 'Restart child disposal failed.' }
        $Context.Process=$null
    }
    if ($Context.ResultPath) {
        Remove-BackgroundRefreshResultFile -Path $Context.ResultPath
        $Context.ResultPath=$null
    }
}

function Stop-RestartVerification {
    param([switch]$Shutdown)
    $context=$script:RestartVerification
    if (-not $context) { return }
    Clear-RestartVerificationWorker -Context $context
    $script:RestartVerification=$null
    if (-not $Shutdown) { Update-PopupRows -Reason 'restart-verification'; Update-RestartTargetUi; Update-TaskBrokerUiState -Fast | Out-Null }
}

function Set-RestartObservedState {
    param($Evidence)
    if ($Evidence) {
        $script:SelectedGuid=if ($Evidence.Guid) { [string]$Evidence.Guid } else { $null }
        $script:NextBootFirmwareReadVerified=$true
        $script:SystemStatusNextObservedUtc=$Evidence.ObservedUtc
        $script:ManagerCacheText=$Evidence.ManagerText
        $script:ManagerCacheUtc=$Evidence.ObservedUtc
        $script:SystemStatusManagerObservedHash=$Evidence.ManagerHash
        $script:SystemStatusManagerObservedUtc=$Evidence.ObservedUtc
        $script:FirmwareCacheText=$Evidence.EntriesText
        $script:FirmwareCacheUtc=$Evidence.EntriesUtc
        $script:SystemStatusEntriesObservedHash=$Evidence.EntriesHash
        $script:SystemStatusEntriesObservedUtc=$Evidence.EntriesUtc
    } else {
        $script:SelectedGuid=$null
        $script:NextBootFirmwareReadVerified=$false
        $script:SystemStatusNextObservedUtc=$null
        $script:ManagerCacheText=$null
        $script:ManagerCacheUtc=[datetime]::MinValue
        $script:SystemStatusManagerObservedHash=$null
        $script:SystemStatusManagerObservedUtc=$null
    }
}

function Fail-RestartVerification {
    param($Context,[string]$Outcome,$Evidence=$null,$Failure=$null)
    Write-RestartVerificationEvent -Context $Context -Outcome $Outcome -Success $false -Evidence $Evidence -Failure $Failure
    $message=Get-PowerActionLocalizedString -Context $Context -Suffix 'VerificationFailed'
    if ($Outcome -in @('mismatch','refresh-intent-changed') -and $Evidence -and [string]$Context.ExpectedGuid -ne [string]$Evidence.Guid) {
        $message=Get-PowerActionLocalizedString -Context $Context -Suffix 'TargetChanged' -Values @{
            Expected=$Context.TargetName; Observed=(Get-RestartIntentDisplayName -Guid $Evidence.Guid)
        }
    } elseif ($Outcome -eq 'admission-changed') {
        $message=Get-PowerActionLocalizedString -Context $Context -Suffix 'Busy'
    } elseif ($Outcome -in @('refresh-failed','refresh-timeout')) {
        $message=Get-PowerActionLocalizedString -Context $Context -Suffix 'RefreshNotCompleted'
    }
    if ($Outcome -eq 'mismatch') { Set-RestartObservedState -Evidence $Evidence }
    elseif ($Outcome -notin @('admission-changed','refresh-intent-changed','refresh-timeout')) { Set-RestartObservedState -Evidence $null }
    $script:LastStatusText=Get-PowerActionLocalizedString -Context $Context -Suffix 'BlockedStatus'
    Stop-RestartVerification
    if (-not $script:ExitRequested -and -not $script:ActiveOwnedDialog -and -not $script:ActiveAuxiliaryPopup -and -not $script:PreferencesUiActive) {
        Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'BlockedStatus') -Message $message -Kind Warning
    }
}

function Start-RestartVerificationPhase {
    param($Context,[ValidateSet('pre-confirmation','post-confirmation')][string]$Stage)
    $Context.Stage=$Stage
    $Context.Baseline=Get-RestartReadbackBaseline
    if (-not (Test-Path -LiteralPath $script:TaskBrokerLocalDir -PathType Container)) {
        [void](New-Item -ItemType Directory -Path $script:TaskBrokerLocalDir -Force)
    }
    $Context.ResultPath=Join-Path $script:TaskBrokerLocalDir ("runtime-restart-{0}.json" -f [guid]::NewGuid().ToString('N'))
    $Context.StartedUtc=[datetime]::UtcNow
    $Context.Process=Start-BackgroundRefreshWorkerProcess -ScriptPath $script:ScriptPath -ResultPath $Context.ResultPath -RefreshStorage ([bool]($Context.Kind -ceq 'Scene')) -RefreshFirmware $true -RuntimeSessionId $script:RuntimeSessionId -VerifyRestart
    $Context.Timer=New-BackgroundRefreshCompletionTimer -TickAction { Complete-RestartVerification }
    $Context.Timer.Start()
}

function Start-VerifiedRestart {
    param([AllowNull()][string]$ExpectedGuid,[bool]$ExpectedVerified,[ValidateSet('Restart','Shutdown')][string]$Action='Restart')
    if ($script:RestartVerification) { return }
    $context=[pscustomobject]@{
        Id=[guid]::NewGuid().ToString('N');Action=$Action;ExpectedGuid=$ExpectedGuid;TargetName=''
        Stage='admission';Confirmed=$false;Baseline=$null;ConfirmedOrder=$null;StartedUtc=[datetime]::MinValue
        Process=$null;Timer=$null;ResultPath=$null;DispatchUtc=$null;WaitingProcess=$null;Blocker=''
    }
    $context.Blocker=Get-RestartAdmissionBlocker -AllowRefreshWait
    if ($context.Blocker) {
        Write-RestartVerificationEvent -Context $context -Outcome 'admission-changed' -Success $false
        if (-not $script:ActiveOwnedDialog -and -not $script:ActiveAuxiliaryPopup -and -not $script:PreferencesUiActive) {
            Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'BlockedStatus') -Message (Get-PowerActionLocalizedString -Context $Context -Suffix 'Busy') -Kind Warning
        }
        return
    }
    # Null is a legitimate intent only after a previously verified observation;
    # invalid nonempty GUIDs must not normalize into that absence case.
    $normalized=if ($ExpectedGuid) { Normalize-TaskBrokerGuid -Guid $ExpectedGuid } else { $null }
    if (-not $ExpectedVerified -or -not $script:NextBootFirmwareReadVerified -or
        [string]$ExpectedGuid -ne [string]$script:SelectedGuid -or
        ($ExpectedGuid -and (-not $normalized -or -not (Get-EntryByGuid $normalized) -or -not (Get-TaskBrokerTarget -Guid $normalized)))) {
        Write-RestartVerificationEvent -Context $context -Outcome 'unknown-intent' -Success $false
        Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'BlockedStatus') -Message (Get-PowerActionLocalizedString -Context $Context -Suffix 'VerificationFailed') -Kind Warning
        return
    }
    $context.ExpectedGuid=$normalized
    $context.TargetName=Get-RestartIntentDisplayName -Guid $normalized
    if (-not (Try-ReservePowerActionContext -Context $context)) { return }
    try {
        $waiting=[bool]($script:BackgroundRefreshState -and (Test-BackgroundRefreshActive -State $script:BackgroundRefreshState))
        $context.Stage=if ($waiting) { 'waiting-refresh' } else { 'pre-confirmation' }
        if ($waiting) {
            $context.WaitingProcess=$script:BackgroundRefreshState.Process
            $context.StartedUtc=[datetime]::UtcNow
        }
        Update-PopupRows -Reason 'restart-verification'
        Update-RestartTargetUi
        Update-TaskBrokerUiState -Fast | Out-Null
        if ($waiting) {
            Write-RestartVerificationEvent -Context $context -Outcome 'deferred-for-refresh' -Success $true
            $context.Timer=New-BackgroundRefreshCompletionTimer -TickAction { Complete-RestartVerification }
            $context.Timer.Start()
        } else {
            Start-RestartVerificationPhase -Context $context -Stage 'pre-confirmation'
        }
    } catch { Fail-RestartVerification -Context $context -Outcome 'read-failed' -Failure $_ }
}

# Called on the UI thread after the exact ordinary refresh has finished,
# its result has been applied, and its process/result file are retired.
# Ordinary refresh never counts as either independent restart readback.
function Complete-RestartRefreshWait {
    param($Process,[bool]$Succeeded)
    $context=$script:RestartVerification
    if (-not $context -or $context.Stage -ne 'waiting-refresh' -or
        -not [object]::ReferenceEquals($context.WaitingProcess,$Process)) { return }
    if ($context.Kind -ceq 'Scene') {Complete-SceneExecutionRefreshWait -Context $context -Succeeded $Succeeded;return}
    try {
        if (([datetime]::UtcNow-$context.StartedUtc).TotalSeconds -ge 45) {
            $context.Blocker='refresh-timeout'
            Fail-RestartVerification -Context $context -Outcome 'refresh-timeout'
            return
        }
        if (-not $Succeeded) {
            $context.Blocker='refresh-failed'
            Fail-RestartVerification -Context $context -Outcome 'refresh-failed'
            return
        }
        $context.Blocker=Get-RestartAdmissionBlocker
        if ($script:BackgroundRefreshState.PendingRequest) { $context.Blocker='refresh-pending' }
        if ($context.Blocker) {
            Fail-RestartVerification -Context $context -Outcome 'admission-changed'
            return
        }
        if (-not $script:NextBootFirmwareReadVerified -or [string]$script:SelectedGuid -ne [string]$context.ExpectedGuid) {
            $context.Blocker='intent-changed-during-refresh'
            $observed=if ($script:NextBootFirmwareReadVerified) {
                [pscustomobject]@{Guid=$script:SelectedGuid;ObservedUtc=$script:SystemStatusNextObservedUtc}
            } else { $null }
            Fail-RestartVerification -Context $context -Outcome 'refresh-intent-changed' -Evidence $observed
            return
        }
        if ($context.ExpectedGuid -and (-not (Get-EntryByGuid $context.ExpectedGuid) -or -not (Get-TaskBrokerTarget -Guid $context.ExpectedGuid))) {
            $context.Blocker='target-unavailable-after-refresh'
            Fail-RestartVerification -Context $context -Outcome 'admission-changed'
            return
        }
        Clear-RestartVerificationWorker -Context $context
        $context.WaitingProcess=$null
        Write-RestartVerificationEvent -Context $context -Outcome 'refresh-handoff' -Success $true
        Start-RestartVerificationPhase -Context $context -Stage 'pre-confirmation'
        Update-RestartTargetUi
    } catch { Fail-RestartVerification -Context $context -Outcome 'read-failed' -Failure $_ }
}

function New-PowerActionStartInfo {
    param([Parameter(Mandatory=$true)][ValidateSet('Restart','Shutdown')][string]$Action)
    # Fixed unelevated routes; no caller-controlled command, flags or timeout.
    $psi=New-Object Diagnostics.ProcessStartInfo
    $psi.FileName=Join-Path $env:SystemRoot 'System32\shutdown.exe'
    $psi.Arguments=if ($Action -eq 'Shutdown') { '/s /t 0' } else { '/r /t 0' }
    $psi.UseShellExecute=$false
    $psi.CreateNoWindow=$true
    return $psi
}

function Invoke-RestartDispatch {
    $process=[Diagnostics.Process]::Start((New-PowerActionStartInfo -Action Restart))
    if (-not $process) { throw 'Windows restart process could not start.' }
    return $process
}

function Invoke-ShutdownDispatch {
    $process=[Diagnostics.Process]::Start((New-PowerActionStartInfo -Action Shutdown))
    if (-not $process) { throw 'Windows shutdown process could not start.' }
    return $process
}

function Complete-RestartDispatch {
    param($Context)
    # A successful process exit is only acceptance of the request, never proof
    # of a reboot or the subsequent OS. Hold admission until shutdown or a
    # bounded uncertain outcome; do not terminate or reissue the command.
    try {
        if ($Context.Process -and $Context.Process.HasExited) {
            $code=$Context.Process.ExitCode
            $Context.Process.Dispose()
            $Context.Process=$null
            Write-RuntimeDiagnosticEvent -Event $(if ($Context.Action -eq 'Shutdown') { 'SHUTDOWN_REQUEST' } else { 'RESTART_REQUEST' }) -Stage 'dispatch' -Success ($code -eq 0) -Data (New-RuntimeDiagnosticData @{
                confirmed=$true; action=$Context.Action; targetGuid=$Context.ExpectedGuid; requestId=$Context.Id; dispatched=$true; exitCode=$code
            }) -Level $(if ($code -eq 0) { 'info' } else { 'error' })
            if ($code -ne 0) { throw 'Windows power-action command returned failure.' }
            $Context.Stage='requested'
            if ($Context.Kind -ceq 'Scene') {Set-SceneExecutionPowerResult -Context $Context -Accepted $true}
        }
        if (([datetime]::UtcNow-$Context.DispatchUtc).TotalSeconds -ge 30) {
            Write-RestartVerificationEvent -Context $Context -Outcome $(if ($Context.Action -eq 'Shutdown') { 'shutdown-outcome-unconfirmed' } else { 'restart-outcome-unconfirmed' }) -Success $false -Dispatched $true
            if ($Context.Kind -ceq 'Scene') {
                Set-SceneExecutionPowerResult -Context $Context -Accepted $false
                Finish-SceneExecution $Context
                return
            }
            Stop-RestartVerification
            Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'OutcomeUnknown') -Message (Get-PowerActionLocalizedString -Context $Context -Suffix 'OutcomeMessage') -Kind Warning
        }
    } catch {
        Write-RestartVerificationEvent -Context $Context -Outcome 'dispatch-failed' -Success $false -Dispatched $true -Failure $_
        if ($Context.Kind -ceq 'Scene') {
            Set-SceneExecutionPowerResult -Context $Context -Accepted $false
            Finish-SceneExecution $Context
            return
        }
        Stop-RestartVerification
        Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedHeading') -Message (Get-PowerActionLocalizedString -Context $Context -Suffix 'DispatchFailed') -Kind Error
    }
}

# Shared final power-dispatch boundary. Only an exact, confirmed live
# reservation with a retired read worker and current matching readback enters.
# Scene orchestration must qualify its additional evidence before using this owner.
function Start-VerifiedPowerDispatch {
    param($Context,$Evidence)
    if (-not $Context -or -not [object]::ReferenceEquals($script:RestartVerification,$Context) -or
        $Context.Stage -cne 'post-confirmation' -or $Context.Confirmed -isnot [bool] -or -not $Context.Confirmed -or
        $Context.Process -or $Context.Timer -or $Context.ResultPath -or -not $Evidence -or
        [string]$Evidence.Guid -cne [string]$Context.ExpectedGuid -or
        (-not $Context.ExpectedGuid -and $Context.ConfirmedOrder -cne ($Evidence.DisplayOrder -join '|'))) {
        throw 'Final power dispatch lacks matching confirmed reservation.'
    }
    if ($Context.Kind -ceq 'Scene' -and -not (Test-SceneFinalDispatchCurrent -Context $Context -Evidence $Evidence)) {throw 'Scene final evidence changed.'}
    $age=([datetime]::UtcNow-([datetime]$Evidence.ObservedUtc).ToUniversalTime()).TotalSeconds
    if ($age -lt 0 -or $age -gt 5 -or (Get-RestartOriginStamp) -cne $Evidence.OriginStamp) {
        throw 'Final evidence changed or expired before dispatch.'
    }
    # The final evidence is already bound to this attempt and the captured
    # intent. Do not refresh/repaint or ask for another confirmation here.
    $context.Stage='dispatching'
    $context.DispatchUtc=[datetime]::UtcNow
    try {
        $context.Process=switch ($context.Action) {
            'Restart' { Invoke-RestartDispatch }
            'Shutdown' { Invoke-ShutdownDispatch }
            default { throw 'Invalid power-action identity.' }
        }
    } catch {
        Write-RestartVerificationEvent -Context $context -Outcome 'dispatch-not-started' -Success $false -Evidence $evidence -Failure $_
        if ($context.Kind -ceq 'Scene') {
            Set-SceneExecutionPowerResult -Context $context -Accepted $false
            Finish-SceneExecution $context
            return
        }
        Stop-RestartVerification
        Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedHeading') -Message (Get-PowerActionLocalizedString -Context $Context -Suffix 'DispatchFailed') -Kind Error
        return
    }
    Write-RestartVerificationEvent -Context $context -Outcome $(if ($context.Action -eq 'Shutdown') { 'shutdown-requested' } else { 'restart-requested' }) -Success $true -Evidence $evidence -Dispatched $true
    $context.Timer=New-BackgroundRefreshCompletionTimer -TickAction { Complete-RestartVerification }
    $context.Timer.Start()
    Update-RestartTargetUi
    if ($context.Kind -ceq 'Scene') {Update-SceneExecutionProgress -Context $context}
}

function Complete-RestartVerification {
    $context=$script:RestartVerification
    if (-not $context) { return }
    if ($context.Kind -ceq 'Scene' -and $context.Stage -cnotin @('dispatching','requested')) {Complete-SceneExecution -Context $context;return}
    if ($context.Stage -eq 'waiting-refresh') {
        # Existing timer bounds only the reservation. Never kill the ordinary
        # refresh or start a competing firmware read on timeout.
        if (([datetime]::UtcNow-$context.StartedUtc).TotalSeconds -ge 45) {
            $context.Blocker='refresh-timeout'
            Fail-RestartVerification -Context $context -Outcome 'refresh-timeout'
        }
        return
    }
    if ($context.Stage -in @('dispatching','requested')) { Complete-RestartDispatch -Context $context; return }
    if ($context.Stage -notin @('pre-confirmation','post-confirmation')) { return }
    $phase=$context.Stage
    $evidence=$null
    try {
        if (-not $context.Process) { throw 'Restart worker missing.' }
        if (([datetime]::UtcNow-$context.StartedUtc).TotalSeconds -ge 45) { throw 'Restart verification timed out.' }
        if (-not $context.Process.HasExited) { return }
        if ($context.Process.ExitCode -ne 0) { throw 'Restart verification worker failed.' }
        $context.Blocker=Get-RestartAdmissionBlocker
        if ($context.Blocker -or -not $script:NextBootFirmwareReadVerified -or [string]$script:SelectedGuid -ne [string]$context.ExpectedGuid) {
            if (-not $context.Blocker) { $context.Blocker='intent-changed' }
            Fail-RestartVerification -Context $context -Outcome 'admission-changed'
            return
        }
        $result=Get-BackgroundRefreshResult -ResultPath $context.ResultPath
        $evidence=Get-RestartReadbackEvidence -Context $context -Result $result
        Clear-RestartVerificationWorker -Context $context
        if ([string]$evidence.Guid -ne [string]$context.ExpectedGuid -or
            ($phase -eq 'post-confirmation' -and -not $context.ExpectedGuid -and $context.ConfirmedOrder -cne ($evidence.DisplayOrder -join '|'))) {
            Fail-RestartVerification -Context $context -Outcome 'mismatch' -Evidence $evidence
            return
        }
        Write-RestartVerificationEvent -Context $context -Outcome 'match' -Success $true -Evidence $evidence
        if ($phase -eq 'pre-confirmation') {
            Set-RestartObservedState -Evidence $evidence
            $context.ConfirmedOrder=$evidence.DisplayOrder -join '|'
            $context.Stage='confirming'
            $choice=if ($context.Action -eq 'Shutdown') {
                Show-LenovoRestartDialog -TargetName $context.TargetName -Action Shutdown
            } else { Show-LenovoRestartDialog -TargetName $context.TargetName }
            if ($choice -ne [Windows.Forms.DialogResult]::Yes) {
                Write-RestartVerificationEvent -Context $context -Outcome 'cancelled' -Success $true -Evidence $evidence
                Write-RuntimeDiagnosticEvent -Event $(if ($context.Action -eq 'Shutdown') { 'SHUTDOWN_REQUEST' } else { 'RESTART_REQUEST' }) -Stage ($context.Action.ToLowerInvariant()) -Success $true -Data (New-RuntimeDiagnosticData @{confirmed=$false;action=$context.Action;targetGuid=$context.ExpectedGuid;dispatched=$false;requestId=$context.Id})
                Stop-RestartVerification
                return
            }
            $context.Confirmed=$true
            $context.Blocker=Get-RestartAdmissionBlocker
            if ($context.Blocker -or -not $script:NextBootFirmwareReadVerified -or [string]$script:SelectedGuid -ne [string]$context.ExpectedGuid) {
                if (-not $context.Blocker) { $context.Blocker='intent-changed' }
                Fail-RestartVerification -Context $context -Outcome 'admission-changed'
                return
            }
            Start-RestartVerificationPhase -Context $context -Stage 'post-confirmation'
            return
        }
        Start-VerifiedPowerDispatch -Context $context -Evidence $evidence
    } catch {
        if ($script:RestartVerification -and $script:RestartVerification.Id -eq $context.Id) {
            if ($context.Stage -eq 'dispatching') {
                Write-RestartVerificationEvent -Context $context -Outcome 'dispatch-observation-failed' -Success $false -Dispatched $true -Failure $_
                Stop-RestartVerification
                Show-LenovoNoticeDialog -Title (Get-PowerActionLocalizedString -Context $Context -Suffix 'FailedTitle') -Heading (Get-PowerActionLocalizedString -Context $Context -Suffix 'OutcomeUnknown') -Message (Get-PowerActionLocalizedString -Context $Context -Suffix 'OutcomeMessage') -Kind Warning
            } else { Fail-RestartVerification -Context $context -Outcome 'read-failed' -Failure $_ }
        }
    }
}
