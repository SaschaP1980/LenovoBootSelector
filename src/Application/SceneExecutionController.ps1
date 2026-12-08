# LBS-286 Part 4: scene reservation and writer-phase binding.
# An immutable plan and local journal are comparison material, not privileged
# authorization. The existing BootNext/default controllers own every write.
function Test-SceneExecutionLibraryCurrent {
    param([string]$Path,$Plan)
    try {
        $library=Get-SceneLibraryContext -Path $Path
        if ($library.Status -cne 'Loaded' -or $library.Token -cne $Plan.LibraryToken) {return $false}
        $record=Get-SceneByIdCore -Scenes $library.Scenes -Id $Plan.Record.id
        return ((Get-SceneExecutionRecordTokenCore $record) -ceq $Plan.RecordToken)
    } catch {return $false}
}

function Get-SceneExecutionAdmissionBlocker {
    param([switch]$AllowRefreshWait)
    $blocker=Get-RestartAdmissionBlocker -AllowRefreshWait:$AllowRefreshWait
    # A scene can await a regular Startup read as well as an ordinary popup,
    # manual or background read. Checking is not permission to write.
    if ($AllowRefreshWait -and $script:BackgroundRefreshState -and
        (Test-BackgroundRefreshActive -State $script:BackgroundRefreshState) -and
        $script:BackgroundRefreshState.ActiveRequest.Origin -cin @('Startup','Popup','Background','Manual') -and
        -not $script:BackgroundRefreshState.PendingRequest) {
        if ($blocker -ceq 'refresh-active') {$blocker=''}
        elseif ($blocker -ceq 'readiness-Checking') {
            $caps=Get-CurrentSystemFunctionsCapabilities
            if ($caps.State -ceq 'Checking' -and $caps.CanRestart -eq $true) {$blocker=''}
        }
    }
    if ($blocker) {return $blocker}
    if ($script:BackgroundRefreshState.PendingRequest) {return 'refresh-pending'}
    if ($script:UpdateState -and (Test-UpdateRuntimeBusy -State $script:UpdateState)) {
        # Popup checks only fetch a manifest and never display a modal. Manual
        # checks and installation preparation retain the existing interlock.
        if ($script:UpdateState.Status -cne 'Checking' -or $script:UpdateState.CheckMode -cne 'Popup') {return 'update-active'}
    }
    return ''
}

# Bounded technical reasons only: no scene names, plan JSON or evidence tokens.
function Write-SceneExecutionCheckpoint {
    param([string]$RequestId,[string]$Stage,[string]$Reason,[bool]$Success)
    $refresh=$script:BackgroundRefreshState
    Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage $Stage -Success $Success -Level $(if($Success){'info'}else{'warning'}) -Data (New-RuntimeDiagnosticData @{
        requestId=$RequestId;reason=$Reason
        refreshActive=[bool]($refresh -and (Test-BackgroundRefreshActive -State $refresh))
        refreshOrigin=[string]$refresh.ActiveRequest.Origin;refreshPending=[bool]$refresh.PendingRequest
        pendingRefreshOrigin=[string]$refresh.PendingRequest.Origin
        updateStatus=[string]$script:UpdateState.Status;updateMode=[string]$script:UpdateState.CheckMode
    })
}

function New-SceneExecutionReservation {
    param($State,[string]$LibraryPath,[string]$JournalPath,[string]$ExpectedJournalToken)
    try {
        if (-not $State -or $State.Stage -cne 'Revalidate' -or
            $State.Consent -isnot [bool] -or -not $State.Consent -or $State.CancelRequested -or
            -not (Test-SceneExecutionIdCore $State.Id) -or -not (Test-SceneExecutionIdCore $State.PhaseId) -or
            $State.Id -ceq $State.PhaseId -or $script:RestartVerification -or
            (Get-SceneExecutionAdmissionBlocker) -or $script:BackgroundRefreshState.PendingRequest) {return $null}
        $age=([datetime]::UtcNow-([datetime]$State.StageUtc).ToUniversalTime()).TotalSeconds
        if ($age -lt 0 -or $age -ge 45) {return $null}
        $plan=(Read-BoundedPreferencesJsonCore $State.PlanJson).Value
        if (-not (Test-SceneExecutionLibraryCurrent -Path $LibraryPath -Plan $plan)) {return $null}
        $journal=Get-SceneExecutionJournalContext -Path $JournalPath
        if ($journal.Status -cnotin @('Missing','Loaded','Invalid')) {return $null}
        # Only the live confirmed scene passes its exact pre-read journal token.
        # Keep the prior evidence until independent revalidation succeeds and
        # the new attempt atomically records its possible effects BEFORE writing.
        if($PSBoundParameters.ContainsKey('ExpectedJournalToken')) {
            if(-not $ExpectedJournalToken -or $journal.Token -cne $ExpectedJournalToken){return $null}
        }elseif($journal.RecoveryRequired){return $null}
        $context=[pscustomobject]@{
            Id=$State.Id;Kind='Scene';Action=[string]$plan.Record.powerAction;ExpectedGuid=[string]$plan.Record.nextTarget
            TargetName=(Get-RestartIntentDisplayName -Guid $plan.Record.nextTarget)
            Stage='scene-reserved';Confirmed=$true;Baseline=$null;ConfirmedOrder=$null;StartedUtc=[datetime]::MinValue
            Process=$null;Timer=$null;ResultPath=$null;DispatchUtc=$null;WaitingProcess=$null;Blocker=''
            ScenePlanJson=[string]$State.PlanJson;SceneState=$State;SceneLibraryPath=$LibraryPath
            SceneJournalPath=$JournalPath;SceneJournalToken=$journal.Token;SceneWriterPhase=$null
            SceneJournalStarted=$false;SceneJournalError=$false;SceneAbort=$false
            SceneReadPhaseId='';SceneReadPhaseStage='';SceneFinalObservation=$null;SceneProgress=$null
            SceneFailureKey='';SceneFailureDetails=$null;SceneReadRetryUsed=$false;SceneRepairUsed=$false
            ScenePriorJournalStatus=$journal.Status;ScenePriorRecoveryRequired=$journal.RecoveryRequired
        }
        if ((Get-SceneExecutionAdmissionBlocker) -or $script:BackgroundRefreshState.PendingRequest -or
            -not (Try-ReservePowerActionContext -Context $context)) {return $null}
        return $context
    } catch {return $null}
}

function Test-SceneExecutionReservationCurrent {
    param($Context)
    return [bool]($Context -and [object]::ReferenceEquals($script:RestartVerification,$Context) -and
        $Context.Kind -ceq 'Scene' -and $Context.Confirmed -eq $true -and $Context.SceneState -and
        $Context.SceneState.Id -ceq $Context.Id -and $Context.SceneState.PlanJson -ceq $Context.ScenePlanJson -and
        $Context.SceneState.Consent -is [bool] -and $Context.SceneState.Consent)
}

function New-SceneWriterPhase {
    param($Context,$Observation)
    if (-not (Test-SceneExecutionReservationCurrent $Context) -or
        ($Context.SceneWriterPhase -and ($Context.SceneWriterPhase.Status -cne 'Completed' -or
            $Context.SceneWriterPhase.PhaseId -ceq $Context.SceneState.PhaseId))) {throw 'SceneReservationUnavailable'}
    $state=$Context.SceneState
    if ($state.Stage -cnotin @('DefaultWrite','NextWrite') -or $state.CancelRequested) {throw 'SceneWriterPhaseUnavailable'}
    $plan=(Read-BoundedPreferencesJsonCore $Context.ScenePlanJson).Value
    $operation=if ($state.Stage -ceq 'DefaultWrite') {'DefaultSet'} else {'BootNext'}
    $target=if ($operation -ceq 'DefaultSet') {$plan.Record.defaultTarget} else {$plan.Record.nextTarget}
    if (-not $target -or ($operation -ceq 'DefaultSet' -and $plan.Record.defaultIntent -cne 'SetTarget')) {throw 'SceneWriterTargetInvalid'}
    $phase=[pscustomobject]@{
        AttemptId=$state.Id;PhaseId=$state.PhaseId;Operation=$operation;Guid=[string]$target
        Observation=$Observation;Status='Offered';Result=$null
    }
    $Context.SceneWriterPhase=$phase
    return $phase
}

function Test-SceneWriterPhase {
    param($Phase,[string]$Operation,[string]$Guid,[ValidateSet('Offered','Admitted','Started')][string]$Status)
    try {
        $context=$script:RestartVerification
        if (-not (Test-SceneExecutionReservationCurrent $context) -or -not $Phase -or
            -not [object]::ReferenceEquals($context.SceneWriterPhase,$Phase) -or
            $Phase.Status -cne $Status -or $Phase.Operation -cne $Operation -or $Phase.Guid -cne $Guid) {return $false}
        $state=$context.SceneState
        if ($Phase.AttemptId -cne $state.Id -or $Phase.PhaseId -cne $state.PhaseId -or
            $Operation -cnotin @('DefaultSet','BootNext') -or
            $state.Stage -cne $(if ($Operation -ceq 'DefaultSet') {'DefaultWrite'} else {'NextWrite'})) {return $false}
        $plan=(Read-BoundedPreferencesJsonCore $context.ScenePlanJson).Value
        $target=if ($Operation -ceq 'DefaultSet') {$plan.Record.defaultTarget} else {$plan.Record.nextTarget}
        if ($Guid -cne $target -or $context.Action -cne $plan.Record.powerAction -or
            ($Operation -ceq 'DefaultSet' -and $plan.Record.defaultIntent -cne 'SetTarget')) {return $false}
        # A started writer may report a result after cancellation or evidence
        # drift; the coordinator must retain known effects, not retry it.
        if ($Status -ceq 'Started') {return $true}
        if ($state.CancelRequested -or $script:ExitRequested -or $script:BackgroundRefreshState.PendingRequest -or
            ($script:BackgroundRefreshState -and (Test-BackgroundRefreshActive -State $script:BackgroundRefreshState))) {return $false}
        $now=[datetime]::UtcNow
        $age=($now-([datetime]$state.StageUtc).ToUniversalTime()).TotalSeconds
        if ($age -lt 0 -or $age -ge 75) {return $false}
        if (-not (Test-SceneExecutionLibraryCurrent -Path $context.SceneLibraryPath -Plan $plan)) {return $false}
        $journal=Get-SceneExecutionJournalContext -Path $context.SceneJournalPath
        if ($journal.Status -cne 'Loaded' -or $journal.Token -cne $context.SceneJournalToken -or
            -not $journal.RecoveryRequired -or $journal.Record.acknowledged -or
            $journal.Record.attemptId -cne $state.Id -or $journal.Record.stage -cne $state.Stage -or
            $journal.Record.powerAction -cne $context.Action -or
            $journal.Record.defaultEffect -cne $state.DefaultEffect -or $journal.Record.nextEffect -cne $state.NextEffect -or
            $journal.Record.powerEffect -cne $state.PowerEffect) {return $false}
        $observation=$Phase.Observation
        if (-not (Test-SceneExecutionPlanObservationCore $plan $observation $now ([datetime]::MinValue) -OriginalState:($Operation -ceq 'DefaultSet')) -or
            $observation.NextKind -cne $state.ExpectedNextKind -or [string]$observation.NextGuid -cne [string]$state.ExpectedNextGuid -or
            $observation.WriterToken -cne $state.WriterToken -or $observation.OriginToken -cne $state.OriginToken) {return $false}
        return (Test-SceneExecutionProtectedObservationCurrent $observation)
    } catch {return $false}
}

function Enter-SceneWriterAdmission {
    param($Phase,[string]$Operation,[string]$Guid)
    if (-not (Test-SceneWriterPhase $Phase $Operation $Guid Offered)) {return $false}
    $Phase.Status='Admitted'
    return $true
}

function Enter-SceneWriterLaunch {
    param($Phase,[string]$Operation,[string]$Guid)
    if (-not (Test-SceneWriterPhase $Phase $Operation $Guid Admitted)) {return $false}
    $Phase.Status='Started'
    return $true
}

function Publish-SceneWriterResult {
    param($Phase,[bool]$Success,[bool]$DefaultVerified,[string]$DefaultGuid,[bool]$NextVerified,[string]$NextGuid)
    if (-not $Phase -or $Phase.Status -cnotin @('Admitted','Started')) {return $false}
    if ($Phase.Status -ceq 'Started' -and -not (Test-SceneWriterPhase $Phase $Phase.Operation $Phase.Guid Started)) {return $false}
    $context=$script:RestartVerification
    if (-not (Test-SceneExecutionReservationCurrent $context) -or
        -not [object]::ReferenceEquals($context.SceneWriterPhase,$Phase) -or
        $context.SceneState.Id -cne $Phase.AttemptId -or $context.SceneState.PhaseId -cne $Phase.PhaseId) {return $false}
    # A rejected/unstarted owner cannot report a successful mutation.
    if ($Phase.Status -cne 'Started' -and ($Success -or $DefaultVerified -or $NextVerified)) {return $false}
    $Phase.Result=[pscustomobject]@{
        AttemptId=$Phase.AttemptId;PhaseId=$Phase.PhaseId
        Kind=$(if ($Phase.Operation -ceq 'DefaultSet') {'DefaultResult'} else {'NextResult'})
        Success=$Success;DefaultVerified=$DefaultVerified;DefaultGuid=$DefaultGuid
        NextVerified=$NextVerified;NextGuid=$NextGuid
    }
    $Phase.Status='Completed'
    return $true
}

# The coordinator consumes the canonical asynchronous read and writer owners.
# All callbacks are delivered on the WinForms STA; the same reservation stays
# live through mutation, independent final observation and power completion.
function Update-SceneExecutionJournal {
    param($Context)
    if (-not $Context.SceneState) {return}
    if ($Context.SceneJournalStarted -or $Context.SceneState.Stage -cin @('DefaultWrite','NextWrite','AfterDefault','AfterNext','FinalRead','Dispatch')) {
        $reconciled=(-not $Context.SceneJournalStarted -and $Context.ScenePriorRecoveryRequired)
        $Context.SceneJournalToken=Save-SceneExecutionJournal -Path $Context.SceneJournalPath -ExpectedToken $Context.SceneJournalToken -State $Context.SceneState -Action $Context.Action
        $Context.SceneJournalStarted=$true
        if($reconciled){Write-SceneExecutionCheckpoint $Context.Id JournalReconciled $(if($Context.ScenePriorJournalStatus -ceq 'Invalid'){'invalid-journal-replaced-after-proof'}else{'prior-journal-superseded-after-proof'}) $true}
    }
}

function Set-SceneExecutionEvent {
    param($Context,[string]$Kind,$Values=@{})
    $state=$Context.SceneState
    if (-not $state) {throw 'Scene execution state missing.'}
    $event=@{AttemptId=$state.Id;PhaseId=$state.PhaseId;Kind=$Kind}
    foreach($key in $Values.Keys){$event[$key]=$Values[$key]}
    $Context.SceneState=Resolve-SceneExecutionTransitionCore $state ([pscustomobject]$event) ([guid]::NewGuid().ToString('N')) ([datetime]::UtcNow)
    try {Update-SceneExecutionJournal -Context $Context}
    catch {
        $Context.SceneJournalError=$true
        Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage $Context.SceneState.Stage -Success $false -Level warning -Data (New-RuntimeDiagnosticData @{
            requestId=$Context.Id;phaseId=$Context.SceneState.PhaseId;action=$Context.Action;outcome='JournalWriteFailed'
            defaultEffect=$Context.SceneState.DefaultEffect;nextEffect=$Context.SceneState.NextEffect;powerEffect=$Context.SceneState.PowerEffect
        })
        throw
    }
    Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage $Context.SceneState.Stage -Success ($Context.SceneState.Stage -cne 'Terminal' -or $Context.SceneState.Outcome -ceq 'PowerRequested') -Data (New-RuntimeDiagnosticData @{
        requestId=$Context.Id;phaseId=$Context.SceneState.PhaseId;action=$Context.Action;outcome=$Context.SceneState.Outcome
        defaultEffect=$Context.SceneState.DefaultEffect;nextEffect=$Context.SceneState.NextEffect;powerEffect=$Context.SceneState.PowerEffect
        blocker=[string]$Context.Blocker
    })
}

function Test-SceneExecutionLiveContext {
    param($Context)
    return [bool]($Context -and $Context.Kind -ceq 'Scene' -and [object]::ReferenceEquals($script:RestartVerification,$Context))
}

function Finish-SceneExecution {
    param($Context,[string]$Event='Failure')
    if (-not (Test-SceneExecutionLiveContext $Context)) {return}
    # A writer may have reached SYSTEM even if its parent has no result.
    # Never release the reservation while its existing owner is pending.
    if ($script:BootNextPendingGuid -or $script:DefaultTargetChangePending) {
        $Context.SceneAbort=$true
        return
    }
    try {
        if (-not $Context.SceneState) {
            Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage 'Terminal' -Success $false -Data (New-RuntimeDiagnosticData @{requestId=$Context.Id;action=$Context.Action;outcome=$Event;defaultEffect='NotStarted';nextEffect='NotStarted';powerEffect='NotStarted';blocker=[string]$Context.Blocker})
        }
        if ($Context.SceneState -and $Context.SceneState.Stage -cne 'Terminal') {
            Set-SceneExecutionEvent $Context $Event
        }
    } catch {$Context.SceneJournalError=$true}
    try {Close-SceneExecutionProgress -Context $Context}
    finally {Stop-RestartVerification}
    if (-not $script:ExitRequested) {Show-SceneExecutionOutcome -Context $Context -Event $Event}
}

function Start-SceneExecutionRead {
    param($Context,[switch]$Initial)
    if (-not (Test-SceneExecutionLiveContext $Context)) {throw 'Scene read context changed.'}
    $Context.Blocker=Get-SceneExecutionAdmissionBlocker
    if ($Context.Blocker) {
        Write-SceneExecutionCheckpoint $Context.Id ReadAdmission $Context.Blocker $false
        throw 'Scene read admission changed.'
    }
    if ($Initial) {
        $Context.SceneReadPhaseId=$Context.Id
        $Context.SceneReadPhaseStage='Prepare'
        Start-RestartVerificationPhase -Context $Context -Stage 'pre-confirmation'
    } else {
        if (-not (Test-SceneExecutionReservationCurrent $Context) -or $Context.SceneState.Stage -cnotin @('Revalidate','AfterDefault','AfterNext','FinalRead')) {throw 'Scene read phase invalid.'}
        $Context.SceneReadPhaseId=$Context.SceneState.PhaseId
        $Context.SceneReadPhaseStage=$Context.SceneState.Stage
        Start-RestartVerificationPhase -Context $Context -Stage 'post-confirmation'
    }
    Update-SceneExecutionProgress -Context $Context
}

function Start-SceneExecution {
    param([string]$LibraryPath,[string]$LibraryToken,[string]$Id,[string]$JournalPath)
    $requestId=[guid]::NewGuid().ToString('N')
    $context=$null
    try {
        $blocker=if($script:RestartVerification){'reservation-active'}else{Get-SceneExecutionAdmissionBlocker -AllowRefreshWait}
        if ($blocker) {Write-SceneExecutionCheckpoint $requestId Admission $blocker $false;return $false}
        $library=Get-SceneLibraryContext -Path $LibraryPath
        if ($library.Status -cne 'Loaded' -or $library.Token -cne $LibraryToken) {Write-SceneExecutionCheckpoint $requestId Admission 'library-stale-or-unavailable' $false;return $false}
        $record=Get-SceneByIdCore -Scenes $library.Scenes -Id $Id
        if (-not $record) {Write-SceneExecutionCheckpoint $requestId Admission 'record-missing' $false;return $false}
        $journal=Get-SceneExecutionJournalContext -Path $JournalPath
        if ($journal.Status -cnotin @('Missing','Loaded','Invalid') -or -not $journal.Token) {Write-SceneExecutionCheckpoint $requestId Admission 'journal-unreadable' $false;return $false}
        $context=[pscustomobject]@{
            Id=$requestId;Kind='Scene';Action=[string]$record.powerAction;ExpectedGuid=[string]$record.nextTarget
            TargetName=(Get-RestartIntentDisplayName -Guid $record.nextTarget);Stage='scene-prepare';Confirmed=$false
            Baseline=$null;ConfirmedOrder=$null;StartedUtc=[datetime]::MinValue;Process=$null;Timer=$null;ResultPath=$null
            DispatchUtc=$null;WaitingProcess=$null;Blocker='';ScenePlanJson='';SceneState=$null;SceneLibraryPath=$LibraryPath
            SceneJournalPath=$JournalPath;SceneJournalToken=$journal.Token;SceneWriterPhase=$null
            SceneJournalStarted=$false;SceneJournalError=$false;SceneAbort=$false;SceneReadPhaseId='';SceneReadPhaseStage=''
            SceneFinalObservation=$null;SceneProgress=$null;SceneRecordToken=(Get-SceneExecutionRecordTokenCore $record)
            SceneRecordId=$Id;SceneLibraryToken=$LibraryToken
            ScenePresentedUtc=$null;SceneConsentUtc=$null;SceneConsentToken='';SceneFailureKey='';SceneFailureDetails=$null
            SceneReadRetryUsed=$false;SceneRepairUsed=$false
            ScenePriorJournalStatus=$journal.Status;ScenePriorRecoveryRequired=$journal.RecoveryRequired
        }
        if (-not (Try-ReservePowerActionContext -Context $context)) {Write-SceneExecutionCheckpoint $requestId Admission 'reservation-race' $false;return $false}
        Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage 'Prepare' -Success $true -Data (New-RuntimeDiagnosticData @{
            requestId=$context.Id;action=$context.Action;defaultIntent=$record.defaultIntent
            intendedDefaultGuid=$record.defaultTarget;intendedNextGuid=$record.nextTarget
        })
        Update-PopupRows -Reason 'restart-verification'
        Update-RestartTargetUi
        Update-TaskBrokerUiState -Fast | Out-Null
        # The same owned surface survives preparation, consent and all writes.
        $context.ScenePresentedUtc=[datetime]::UtcNow
        Open-SceneExecutionConfirmation -Context $context -Record $record
        if (-not (Test-SceneExecutionLiveContext $context)) {return $true}
        if ($script:BackgroundRefreshState -and (Test-BackgroundRefreshActive -State $script:BackgroundRefreshState)) {
            $context.Stage='waiting-refresh'
            $context.WaitingProcess=$script:BackgroundRefreshState.Process
            $context.StartedUtc=[datetime]::UtcNow
            Write-SceneExecutionCheckpoint $context.Id RefreshWait 'ordinary-refresh' $true
            $context.Timer=New-BackgroundRefreshCompletionTimer -TickAction {Complete-RestartVerification}
            $context.Timer.Start()
        } else {Start-SceneExecutionRead -Context $context -Initial}
        return $true
    } catch {
        if (Test-SceneExecutionLiveContext $context) {
            Write-SceneExecutionCheckpoint $requestId Prepare $(if($context.Blocker){$context.Blocker}else{'preparation-start-failed'}) $false
            Finish-SceneExecution $context;return $true
        }
        Write-SceneExecutionCheckpoint $requestId Admission 'admission-exception' $false
        return $false
    }
}

# The ordinary refresh is never counted as a protected scene observation.
function Complete-SceneExecutionRefreshWait {
    param($Context,[bool]$Succeeded)
    if (-not (Test-SceneExecutionLiveContext $Context) -or $Context.Stage -cne 'waiting-refresh') {return}
    try {
        if (-not $Succeeded -or ([datetime]::UtcNow-$Context.StartedUtc).TotalSeconds -ge 45) {
            $Context.Blocker=if($Succeeded){'refresh-timeout'}else{'refresh-failed'}
            Write-SceneExecutionCheckpoint $Context.Id RefreshHandoff $Context.Blocker $false
            Finish-SceneExecution $Context Failure
            return
        }
        Clear-RestartVerificationWorker -Context $Context
        $Context.WaitingProcess=$null
        Write-SceneExecutionCheckpoint $Context.Id RefreshHandoff 'ordinary-refresh-completed' $true
        Start-SceneExecutionRead -Context $Context -Initial
    } catch {
        Write-SceneExecutionCheckpoint $Context.Id RefreshHandoff $(if($Context.Blocker){$Context.Blocker}else{'protected-read-start-failed'}) $false
        Finish-SceneExecution $Context
    }
}

# Latch only the displayed, immutable saved intent. No plan, write or power
# authorization exists until preparation has independently resolved that intent.
function Request-SceneExecutionConsent {
    param($Context,[string]$RecordToken)
    if (-not (Test-SceneExecutionLiveContext $Context)) {return}
    $reason=if($Context.Confirmed -or $Context.SceneConsentUtc){'duplicate-consent'}
        elseif(-not $Context.ScenePresentedUtc){'confirmation-not-presented'}
        elseif($RecordToken -cne $Context.SceneRecordToken){'display-intent-mismatch'}
        elseif($Context.SceneState -and $Context.SceneState.Stage -cne 'Confirm'){'wrong-consent-phase'}
        else{''}
    if ($reason) {Write-SceneExecutionCheckpoint $Context.Id Consent $reason $false;return}
    $now=[datetime]::UtcNow
    if ($now -lt $Context.ScenePresentedUtc) {
        $Context.Blocker='clock-regressed'
        Finish-SceneExecution $Context Timeout
        return
    }
    $Context.SceneConsentToken=$RecordToken
    $Context.SceneConsentUtc=$now
    Write-SceneExecutionCheckpoint $Context.Id Consent 'explicit-consent-latched' $true
    try {
        if($Context.SceneState -and $Context.SceneState.Stage -ceq 'Confirm'){
            Complete-SceneExecutionConsent -Context $Context
        }else{Update-SceneExecutionProgress -Context $Context}
    } catch {
        Write-SceneExecutionCheckpoint $Context.Id Consent $(if($Context.Blocker){$Context.Blocker}else{'consent-processing-failed'}) $false
        Finish-SceneExecution $Context
    }
}

function Complete-SceneExecutionConsent {
    param($Context)
    if (-not (Test-SceneExecutionLiveContext $Context) -or $Context.SceneState.Stage -cne 'Confirm') {return}
    # The user decision itself is unbounded. Only prepared evidence and an
    # already latched affirmative decision have a technical lifetime.
    if (-not $Context.SceneConsentUtc) {return}
    $now=[datetime]::UtcNow
    $age=($now-$Context.SceneConsentUtc).TotalSeconds
    $planAge=($now-$Context.SceneState.StageUtc).TotalSeconds
    $plan=(Read-BoundedPreferencesJsonCore $Context.ScenePlanJson).Value
    if ($age -lt 0 -or $age -ge 30 -or $planAge -lt 0) {
        $Context.Blocker='consent-expired-or-clock-regressed'
        Write-SceneExecutionCheckpoint $Context.Id Consent $Context.Blocker $false
        Finish-SceneExecution $Context Timeout
        return
    }
    if ($Context.SceneConsentToken -cne $Context.SceneRecordToken -or
        $plan.RecordToken -cne $Context.SceneRecordToken -or $plan.LibraryToken -cne $Context.SceneLibraryToken -or
        -not (Test-SceneExecutionLibraryCurrent -Path $Context.SceneLibraryPath -Plan $plan)) {
        $Context.Blocker='intent-changed'
        $Context.SceneFailureKey='Scenes.Execution.IntentChanged'
        Write-SceneExecutionCheckpoint $Context.Id Consent $Context.Blocker $false
        Finish-SceneExecution $Context Failure
        return
    }
    if ($planAge -ge 30) {
        # Retire the expired plan, not the user's decision. A new independent
        # protected preparation must bind the same immutable record/library.
        # The original consent timestamp is never extended.
        Clear-RestartVerificationWorker -Context $Context
        $Context.ScenePlanJson=''
        $Context.SceneState=$null
        Write-SceneExecutionCheckpoint $Context.Id PreparationRenewed 'prepared-evidence-expired' $true
        Start-SceneExecutionRead -Context $Context -Initial
        return
    }
    Set-SceneExecutionEvent $Context Consent @{Accepted=$true;PlanJson=$Context.ScenePlanJson}
    if ($Context.SceneState.Stage -ceq 'Terminal') {Finish-SceneExecution $Context Failure;return}
    Move-SceneExecutionReservation -Context $Context -State $Context.SceneState
}

function Move-SceneExecutionReservation {
    param($Context,$State)
    if(-not (Test-SceneExecutionLiveContext $Context)){return}
    Clear-RestartVerificationWorker -Context $Context
    # Transfer the same surface and exact journal snapshot; no message pump
    # between release and reacquisition. Independent revalidation still runs.
    $script:RestartVerification=$null
    $next=New-SceneExecutionReservation $State $Context.SceneLibraryPath $Context.SceneJournalPath -ExpectedJournalToken $Context.SceneJournalToken
    if (-not $next) {
        $Context.Blocker=Get-SceneExecutionAdmissionBlocker
        if(-not $Context.Blocker){$Context.Blocker='reservation-or-journal-changed'}
        Write-SceneExecutionCheckpoint $Context.Id Revalidate $Context.Blocker $false
        Close-SceneExecutionProgress -Context $Context
        Update-PopupRows -Reason 'restart-verification'
        Update-RestartTargetUi
        Update-TaskBrokerUiState -Fast | Out-Null
        Show-SceneExecutionOutcome -Context $Context -Event Failure
        return
    }
    $next.SceneProgress=$Context.SceneProgress
    $next.SceneReadRetryUsed=$Context.SceneReadRetryUsed
    $next.SceneRepairUsed=$Context.SceneRepairUsed
    $Context.SceneProgress=$null
    try {Start-SceneExecutionRead -Context $next}
    catch {Finish-SceneExecution $next}
}

# One bounded retry of an exited read-only worker. Never restart a still
# running child or extend a confirmed phase's deadline.
function Try-RetrySceneExecutionRead {
    param($Context,[string]$Reason)
    if(-not (Test-SceneExecutionLiveContext $Context) -or $Context.SceneReadRetryUsed -or
        $Context.SceneAbort -or $Context.SceneJournalError -or ($Context.SceneState -and $Context.SceneState.CancelRequested) -or
        $Context.SceneReadPhaseStage -cnotin @('Prepare','Revalidate','AfterDefault','AfterNext','FinalRead','Repair') -or
        $Context.Stage -cnotin @('pre-confirmation','post-confirmation') -or
        -not $Context.Process -or -not $Context.Process.HasExited -or
        ([datetime]::UtcNow-$Context.StartedUtc).TotalSeconds -ge 45 -or (Get-SceneExecutionAdmissionBlocker)){return $false}
    if($Context.SceneState -and $Context.SceneReadPhaseStage -cne 'Repair' -and
        ([datetime]::UtcNow-$Context.SceneState.StageUtc).TotalSeconds -ge 45){return $false}
    try {
        $Context.SceneReadRetryUsed=$true
        Write-SceneExecutionCheckpoint $Context.Id ReadRetry $Reason $true
        Clear-RestartVerificationWorker -Context $Context
        $Context.Blocker=''
        Start-RestartVerificationPhase -Context $Context -Stage $Context.Stage
        Update-SceneExecutionProgress -Context $Context
        return $true
    }catch{Write-SceneExecutionCheckpoint $Context.Id ReadRetry 'read-retry-start-failed' $false;return $false}
}

# A failed correlated owner result is historical evidence, not authority to
# repeat the writer. Try one fresh protected reconciliation while the same
# confirmed scene owns the reservation. A new attempt needs a new plan/phase.
function Start-SceneExecutionWriterRepair {
    param($Context)
    $state=$Context.SceneState;$phase=$Context.SceneWriterPhase
    if(-not (Test-SceneExecutionLiveContext $Context) -or -not $Context.Confirmed -or
        $Context.SceneRepairUsed -or $Context.SceneAbort -or $Context.SceneJournalError -or
        -not $state -or $state.Stage -cne 'Terminal' -or $state.Outcome -cnotin @('DefaultFailed','NextFailed') -or
        $state.CancelRequested -or $state.PowerEffect -cne 'NotStarted' -or
        -not $phase -or $phase.Status -cne 'Completed' -or $phase.AttemptId -cne $state.Id -or
        $phase.PhaseId -cne $state.PhaseId -or -not $phase.Result -or
        $phase.Result.AttemptId -cne $state.Id -or $phase.Result.PhaseId -cne $state.PhaseId -or
        (Get-SceneExecutionAdmissionBlocker)){return $false}
    $Context.SceneRepairUsed=$true
    $Context.SceneReadPhaseId=[guid]::NewGuid().ToString('N')
    $Context.SceneReadPhaseStage='Repair'
    Write-SceneExecutionCheckpoint $Context.Id RepairRead 'writer-result-needs-reconciliation' $true
    Start-RestartVerificationPhase -Context $Context -Stage 'post-confirmation'
    Update-SceneExecutionProgress -Context $Context
    return $true
}

function Complete-SceneExecutionWriterRepair {
    param($Context)
    $state=$Context.SceneState;$phase=$Context.SceneWriterPhase
    if(-not (Test-SceneExecutionLiveContext $Context) -or -not $Context.SceneRepairUsed -or
        $Context.SceneReadPhaseStage -cne 'Repair' -or -not $Context.Confirmed -or
        $Context.SceneAbort -or $Context.SceneJournalError -or $state.CancelRequested -or
        $state.Stage -cne 'Terminal' -or $state.Outcome -cnotin @('DefaultFailed','NextFailed') -or
        -not $phase -or $phase.Status -cne 'Completed' -or $phase.AttemptId -cne $state.Id -or $phase.PhaseId -cne $state.PhaseId){
        throw 'SceneRepairContextInvalid'
    }
    $oldPlan=(Read-BoundedPreferencesJsonCore $state.PlanJson).Value
    if(-not (Test-SceneExecutionLibraryCurrent -Path $Context.SceneLibraryPath -Plan $oldPlan)){throw 'Scene library changed.'}
    $result=Get-BackgroundRefreshResult -ResultPath $Context.ResultPath
    $evidence=Get-RestartReadbackEvidence -Context $Context -Result $result
    $observation=Get-SceneExecutionProtectedObservation -Record $oldPlan.Record -LibraryToken $oldPlan.LibraryToken -Evidence $evidence -Result $result -StartedUtc $Context.StartedUtc
    $task=Get-TaskBrokerExpectedTargetTaskName -Guid $phase.Guid -DefaultTarget:($phase.Operation -ceq 'DefaultSet')
    $now=[datetime]::UtcNow
    $json=New-SceneExecutionRepairPlanCore $state $observation $task $now $Context.StartedUtc
    $newState=New-SceneExecutionAttemptCore $json ([guid]::NewGuid().ToString('N')) ([guid]::NewGuid().ToString('N')) $now
    $event=[pscustomobject]@{AttemptId=$newState.Id;PhaseId=$newState.PhaseId;Kind='Consent';Accepted=$true;PlanJson=$json}
    $newState=Resolve-SceneExecutionTransitionCore $newState $event ([guid]::NewGuid().ToString('N')) $now
    if($newState.Stage -cne 'Revalidate' -or -not $newState.Consent){throw 'SceneRepairConsentInvalid'}
    Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION_OBSERVATION' -Stage 'Repair' -Success $true -Data (New-RuntimeDiagnosticData @{
        requestId=$Context.Id;phaseId=$Context.SceneReadPhaseId;action=$Context.Action;observedUtc=$observation.ObservedUtc.ToString('o')
        defaultKind=$observation.DefaultKind;defaultGuid=$observation.DefaultGuid;nextKind=$observation.NextKind;nextGuid=$observation.NextGuid
        intendedNextGuid=$oldPlan.Record.nextTarget;repairAttemptId=$newState.Id
    })
    Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage 'RepairAdmitted' -Success $true -Data (New-RuntimeDiagnosticData @{
        requestId=$newState.Id;previousAttemptId=$Context.Id;action=$Context.Action;defaultIntent=$oldPlan.Record.defaultIntent
        intendedDefaultGuid=$oldPlan.Record.defaultTarget;intendedNextGuid=$oldPlan.Record.nextTarget
    })
    Set-RestartObservedState -Evidence $evidence
    Move-SceneExecutionReservation -Context $Context -State $newState
}

function Start-SceneExecutionWriter {
    param($Context,$Observation)
    if (-not (Test-SceneExecutionReservationCurrent $Context) -or (Get-SceneExecutionAdmissionBlocker)) {throw 'Scene writer admission changed.'}
    $phase=New-SceneWriterPhase $Context $Observation
    # The durable unknown-effects record has already been saved by the
    # transition. Both existing writers recheck it before their own launch.
    $Context.Timer=New-BackgroundRefreshCompletionTimer -TickAction {Complete-RestartVerification}
    $Context.Timer.Start()
    switch -CaseSensitive ($phase.Operation) {
        'DefaultSet' {Start-DefaultTargetChange -Guid $phase.Guid -ScenePhase $phase}
        'BootNext' {Start-BootNextSelection -Guid $phase.Guid -ScenePhase $phase}
        default {throw 'Invalid scene writer identity.'}
    }
    if ($phase.Status -ceq 'Offered') {throw 'Scene writer rejected.'}
    Update-SceneExecutionProgress -Context $Context
}

# User cancellation is a pre-consent action only. Keep the lower-level
# failure and residual-effect transitions for technical stop paths.
function Test-SceneExecutionConsentAccepted {
    param($Context)
    return [bool]($Context -and ($Context.Confirmed -or ($Context.PSObject.Properties['SceneConsentUtc'] -and $Context.SceneConsentUtc)))
}

function Request-SceneExecutionCancellation {
    $context=$script:RestartVerification
    if (-not (Test-SceneExecutionLiveContext $context) -or $context.Stage -cin @('dispatching','requested') -or ($context.SceneState -and $context.SceneState.Stage -ceq 'Dispatch')) {return}
    if (Test-SceneExecutionConsentAccepted $context) {return}
    try {
        if (-not $context.SceneState) {Finish-SceneExecution $context Cancel;return}
        Set-SceneExecutionEvent $context Cancel
        if ($context.SceneState.Stage -ceq 'Terminal') {Finish-SceneExecution $context Cancel;return}
        Update-SceneExecutionProgress -Context $context
    } catch {Finish-SceneExecution $context}
}

function Test-SceneFinalDispatchCurrent {
    param($Context,$Evidence)
    try {
        if (-not (Test-SceneExecutionReservationCurrent $Context) -or $Context.SceneState.Stage -cne 'Dispatch' -or
            $Context.SceneState.CancelRequested -or $Context.SceneAbort -or $Context.SceneJournalError -or (Get-SceneExecutionAdmissionBlocker) -or
            $script:BackgroundRefreshState.PendingRequest -or -not $Context.SceneJournalStarted) {return $false}
        $plan=(Read-BoundedPreferencesJsonCore $Context.ScenePlanJson).Value
        $obs=$Context.SceneFinalObservation
        $state=$Context.SceneState
        if ($Context.Action -cne $plan.Record.powerAction -or $Context.ExpectedGuid -cne $plan.Record.nextTarget -or
            -not $obs -or $obs.ManagerHash -cne $Evidence.ManagerHash -or $obs.EntriesHash -cne $Evidence.EntriesHash -or
            $obs.ObservedUtc -ne $Evidence.ObservedUtc -or $obs.NextGuid -cne $plan.Record.nextTarget -or
            $obs.OriginToken -cne $Evidence.OriginStamp -or $obs.WriterToken -cne $state.WriterToken -or $obs.OriginToken -cne $state.OriginToken -or
            -not (Test-SceneExecutionPlanObservationCore $plan $obs ([datetime]::UtcNow) ([datetime]::MinValue)) -or
            -not (Test-SceneExecutionLibraryCurrent -Path $Context.SceneLibraryPath -Plan $plan)) {return $false}
        $journal=Get-SceneExecutionJournalContext -Path $Context.SceneJournalPath
        if ($journal.Status -cne 'Loaded' -or $journal.Token -cne $Context.SceneJournalToken -or -not $journal.RecoveryRequired -or
            $journal.Record.attemptId -cne $state.Id -or $journal.Record.stage -cne 'Dispatch' -or
            $journal.Record.powerAction -cne $Context.Action -or $journal.Record.powerEffect -cne 'Unknown' -or
            $journal.Record.defaultEffect -cne $state.DefaultEffect -or $journal.Record.nextEffect -cne 'Verified') {return $false}
        return (Test-SceneExecutionProtectedObservationCurrent $obs)
    } catch {return $false}
}

function Set-SceneExecutionPowerResult {
    param($Context,[bool]$Accepted)
    if (-not (Test-SceneExecutionLiveContext $Context) -or -not $Context.SceneState -or $Context.SceneState.Stage -cne 'Dispatch') {return}
    try {Set-SceneExecutionEvent $Context PowerResult @{Accepted=$Accepted}}
    catch {$Context.SceneJournalError=$true}
    if ($Accepted) {try {Update-SceneExecutionProgress -Context $Context} catch {Write-Verbose 'Scene progress update failed after power dispatch.'}}
}

function Complete-SceneExecution {
    param($Context)
    if (-not (Test-SceneExecutionLiveContext $Context)) {return}
    try {
        $state=$Context.SceneState
        if (-not $Context.Confirmed -and $Context.PSObject.Properties['SceneConsentUtc'] -and $Context.SceneConsentUtc) {
            $age=([datetime]::UtcNow-$Context.SceneConsentUtc).TotalSeconds
            if ($age -lt 0 -or $age -ge 30) {
                $Context.Blocker='consent-expired-or-clock-regressed'
                Write-SceneExecutionCheckpoint $Context.Id Consent $Context.Blocker $false
                Finish-SceneExecution $Context Timeout;return
            }
        }
        if ($Context.Stage -ceq 'waiting-refresh') {
            if (([datetime]::UtcNow-$Context.StartedUtc).TotalSeconds -ge 45) {
                $Context.Blocker='refresh-timeout'
                Write-SceneExecutionCheckpoint $Context.Id RefreshWait $Context.Blocker $false
                Finish-SceneExecution $Context Timeout
            }
            return
        }
        if ($state -and $state.Stage -ceq 'Confirm') {Complete-SceneExecutionConsent -Context $Context;return}
        if ($Context.SceneAbort) {
            if ($script:DefaultTargetChangePending -or $script:BootNextPendingGuid) {return}
            # Retain exact known owner effects even when further progression
            # has been forbidden by a local failure or journal error.
            $phase=$Context.SceneWriterPhase
            if ($state -and $state.Stage -cin @('DefaultWrite','NextWrite') -and $phase -and $phase.Status -ceq 'Completed' -and
                $phase.Result -and $phase.Result.AttemptId -ceq $state.Id -and $phase.Result.PhaseId -ceq $state.PhaseId) {
                try {
                    $r=$phase.Result
                    Set-SceneExecutionEvent $Context $r.Kind @{Success=$r.Success;DefaultVerified=$r.DefaultVerified;DefaultGuid=$r.DefaultGuid;NextVerified=$r.NextVerified;NextGuid=$r.NextGuid}
                } catch {$Context.SceneJournalError=$true}
            }
            Finish-SceneExecution $Context
            return
        }
        if ($state -and $state.Stage -cin @('DefaultWrite','NextWrite')) {
            if ($script:DefaultTargetChangePending -or $script:BootNextPendingGuid) {return}
            $phase=$Context.SceneWriterPhase
            if (-not $phase -or $phase.Status -cne 'Completed' -or -not $phase.Result -or
                $phase.Result.AttemptId -cne $state.Id -or $phase.Result.PhaseId -cne $state.PhaseId) {throw 'Scene writer completion unavailable.'}
            Clear-RestartVerificationWorker -Context $Context
            $r=$phase.Result
            Set-SceneExecutionEvent $Context $r.Kind @{Success=$r.Success;DefaultVerified=$r.DefaultVerified;DefaultGuid=$r.DefaultGuid;NextVerified=$r.NextVerified;NextGuid=$r.NextGuid}
            if ($Context.SceneJournalError) {Finish-SceneExecution $Context;return}
            if ($Context.SceneState.Stage -ceq 'Terminal') {
                if(-not (Start-SceneExecutionWriterRepair -Context $Context)){Finish-SceneExecution $Context}
                return
            }
            Start-SceneExecutionRead -Context $Context
            return
        }
        if (-not $Context.Process -or ([datetime]::UtcNow-$Context.StartedUtc).TotalSeconds -ge 45) {
            $Context.Blocker=if($Context.Process){'protected-read-timeout'}else{'protected-read-missing'}
            $Context.SceneFailureKey='Scenes.Execution.ReadFailed'
            Write-SceneExecutionCheckpoint $Context.Id ReadCompletion $Context.Blocker $false
            Finish-SceneExecution $Context Timeout;return
        }
        if (-not $Context.Process.HasExited) {return}
        $Context.Blocker=if($Context.Process.ExitCode -ne 0){'protected-read-exit-failed'}else{Get-SceneExecutionAdmissionBlocker}
        if ($Context.Blocker) {
            if($Context.Blocker -ceq 'protected-read-exit-failed' -and (Try-RetrySceneExecutionRead -Context $Context -Reason $Context.Blocker)){return}
            throw 'Scene read failed or admission changed.'
        }
        if ($Context.SceneReadPhaseStage -ceq 'Repair') {
            Complete-SceneExecutionWriterRepair -Context $Context
            return
        }
        $initial=($Context.SceneReadPhaseStage -ceq 'Prepare')
        if (-not $initial -and (-not (Test-SceneExecutionReservationCurrent $Context) -or $state.PhaseId -cne $Context.SceneReadPhaseId -or $state.Stage -cne $Context.SceneReadPhaseStage)) {throw 'Scene read phase changed.'}
        $library=Get-SceneLibraryContext -Path $Context.SceneLibraryPath
        if ($library.Status -cne 'Loaded') {throw 'Scene library unavailable.'}
        if ($initial) {
            if ($Context.SceneReadPhaseId -cne $Context.Id -or $library.Token -cne $Context.SceneLibraryToken) {throw 'Scene preparation changed.'}
            $record=Get-SceneByIdCore -Scenes $library.Scenes -Id $Context.SceneRecordId
            if ((Get-SceneExecutionRecordTokenCore $record) -cne $Context.SceneRecordToken) {throw 'Scene record changed.'}
        } else {
            $plan=(Read-BoundedPreferencesJsonCore $Context.ScenePlanJson).Value
            if (-not (Test-SceneExecutionLibraryCurrent -Path $Context.SceneLibraryPath -Plan $plan)) {throw 'Scene library changed.'}
            $record=$plan.Record
        }
        $result=Get-BackgroundRefreshResult -ResultPath $Context.ResultPath
        $evidence=Get-RestartReadbackEvidence -Context $Context -Result $result
        $observation=Get-SceneExecutionProtectedObservation -Record $record -LibraryToken $library.Token -Evidence $evidence -Result $result -StartedUtc $Context.StartedUtc
        Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION_OBSERVATION' -Stage $Context.SceneReadPhaseStage -Success $true -Data (New-RuntimeDiagnosticData @{
            requestId=$Context.Id;phaseId=$Context.SceneReadPhaseId;action=$Context.Action
            observedUtc=$observation.ObservedUtc.ToString('o');defaultKind=$observation.DefaultKind;defaultGuid=$observation.DefaultGuid
            nextKind=$observation.NextKind;nextGuid=$observation.NextGuid;intendedNextGuid=$record.nextTarget
        })
        Clear-RestartVerificationWorker -Context $Context
        if ($initial) {
            $json=New-SceneExecutionPlanCore $record $observation ([datetime]::UtcNow)
            $Context.ScenePlanJson=$json
            $Context.SceneState=New-SceneExecutionAttemptCore $json $Context.Id ([guid]::NewGuid().ToString('N')) ([datetime]::UtcNow)
            Write-RuntimeDiagnosticEvent -Event 'SCENE_EXECUTION' -Stage 'Confirm' -Success $true -Data (New-RuntimeDiagnosticData @{
                requestId=$Context.Id;phaseId=$Context.SceneState.PhaseId;action=$Context.Action
                defaultIntent=$record.defaultIntent;intendedDefaultGuid=$record.defaultTarget;intendedNextGuid=$record.nextTarget
            })
            $Context.Stage='scene-confirmation'
            $Context.SceneReadPhaseStage='Confirm'
            Update-SceneExecutionProgress -Context $Context
            # No worker or timer is needed while awaiting the user's decision.
            # The affirmative click drives completion or fresh preparation.
            if ($Context.SceneConsentUtc) {Complete-SceneExecutionConsent -Context $Context}
            return
        }
        $ownWriter=$false
        if ($state.Stage -cin @('AfterDefault','AfterNext')) {
            $phase=$Context.SceneWriterPhase
            if (-not $phase -or $phase.Status -cne 'Completed' -or $phase.AttemptId -cne $state.Id -or -not $phase.Result.Success) {throw 'Scene writer proof unavailable.'}
            $task=Get-TaskBrokerExpectedTargetTaskName -Guid $phase.Guid -DefaultTarget:($phase.Operation -ceq 'DefaultSet')
            $ownWriter=Test-SceneExecutionWriterDeltaCore $state.WriterToken $observation.WriterToken $task
        }
        Set-RestartObservedState -Evidence $evidence
        Set-SceneExecutionEvent $Context Observation @{Observation=$observation;OwnWriterVerified=$ownWriter}
        switch -CaseSensitive ($Context.SceneState.Stage) {
            'Terminal' {Finish-SceneExecution $Context}
            'DefaultWrite' {Start-SceneExecutionWriter $Context $observation}
            'NextWrite' {Start-SceneExecutionWriter $Context $observation}
            'FinalRead' {Start-SceneExecutionRead -Context $Context}
            'Dispatch' {
                $Context.SceneFinalObservation=$observation
                Start-VerifiedPowerDispatch -Context $Context -Evidence $evidence
            }
            default {throw 'Unexpected scene execution stage.'}
        }
    } catch {
        if (Test-SceneExecutionLiveContext $Context) {
            # Retry only defined transient read failures; identity, consent,
            # journal, owner and dispatch failures keep their fail-closed paths.
            if($_.Exception.Message -cin @('Restart verification worker did not confirm fresh evidence.','Restart readback is too old.','SceneObservationExpired','An installed boot reader or writer is not idle.') -and
                (Try-RetrySceneExecutionRead -Context $Context -Reason 'protected-read-needs-renewal')){return}
            Write-Verbose 'Scene execution stopped before further progression.'
            if (-not $Context.Blocker) {
                $Context.Blocker=switch -CaseSensitive ($_.Exception.Message) {
                    'SceneTargetUnavailable' {'target-unavailable'}
                    'SceneStorageObservationUnbound' {'storage-evidence-unbound'}
                    'SceneWriterObservationChanged' {'writer-evidence-changed'}
                    'SceneInventoryAmbiguous' {'inventory-ambiguous'}
                    'SceneInventoryDrift' {'inventory-drift'}
                    'SceneInventoryIdentityMissing' {'inventory-identity-missing'}
                    'SceneDefaultUnknown' {'default-unknown'}
                    'SceneCurrentIdentityUnknown' {'current-identity-unknown'}
                    'SceneObservationExpired' {'protected-observation-expired'}
                    'Scene library changed.' {'library-changed'}
                    'Scene record changed.' {'record-changed'}
                    'Scene preparation changed.' {'preparation-changed'}
                    'SceneRepairEvidenceInvalid' {'repair-evidence-invalid'}
                    'SceneRepairIdentityChanged' {'repair-identity-changed'}
                    'SceneRepairDefaultChanged' {'repair-default-changed'}
                    'SceneRepairWriterChanged' {'repair-writer-changed'}
                    'Scene library unavailable.' {'library-unavailable'}
                    default {'scene-phase-failed'}
                }
            }
            Write-SceneExecutionCheckpoint $Context.Id PhaseFailure $Context.Blocker $false
            if ($Context.PSObject.Properties['SceneFailureDetails'] -and $_.Exception.Message -cin @('SceneTargetUnavailable','SceneStorageObservationUnbound')) {
                $Context.SceneFailureDetails=$_.Exception.Data['SceneTargetFailure']
            }
            if ($Context.PSObject.Properties['SceneFailureKey']) {
                $Context.SceneFailureKey=switch -CaseSensitive ($_.Exception.Message) {
                    'SceneTargetUnavailable' {'Scenes.Execution.TargetUnavailable'}
                    'SceneStorageObservationUnbound' {'Scenes.Execution.TargetUnavailable'}
                    'Scene library changed.' {'Scenes.Execution.IntentChanged'}
                    'Scene record changed.' {'Scenes.Execution.IntentChanged'}
                    'Scene preparation changed.' {'Scenes.Execution.IntentChanged'}
                    'SceneRepairEvidenceInvalid' {'Scenes.Execution.RepairUnsafe'}
                    'SceneRepairIdentityChanged' {'Scenes.Execution.RepairUnsafe'}
                    'SceneRepairDefaultChanged' {'Scenes.Execution.RepairUnsafe'}
                    'SceneRepairWriterChanged' {'Scenes.Execution.RepairUnsafe'}
                    'Restart verification worker did not confirm fresh evidence.' {'Scenes.Execution.ReadFailed'}
                    'Restart readback is too old.' {'Scenes.Execution.ReadFailed'}
                    'SceneObservationExpired' {'Scenes.Execution.ReadFailed'}
                    default {''}
                }
            }
            Finish-SceneExecution $Context
        }
    }
}

