#requires -version 5.1
# Native reservation/phase qualification. No task, writer or power dispatch.
$ErrorActionPreference='Stop'
Add-Type -AssemblyName System.Windows.Forms
$root=Split-Path -Parent $PSScriptRoot
foreach ($p in @('src\Core\PortablePreferences.ps1','src\Core\SceneLibrary.ps1','src\Core\SceneReadiness.ps1','src\Core\SceneExecution.ps1','src\Core\BootNextSelectionState.ps1',
    'src\Infrastructure\PreferencesFileRepository.ps1','src\Infrastructure\SceneExecutionJournal.ps1','src\Application\SceneLibraryService.ps1',
    'src\Application\RestartController.ps1','src\Application\SceneExecutionController.ps1','src\Application\BootNextSelectionController.ps1',
    'src\Application\DefaultTargetChangeController.ps1','src\Application\RefreshRuntime.ps1','src\Application\RefreshController.ps1','src\Application\UpdateRuntime.ps1')) {
    . (Join-Path $root $p)
}
$script:checks=0
$script:Maintenance=$false
$script:ProtectedCurrent=$true
$script:BackgroundRefreshState=New-BackgroundRefreshRuntimeState
function Assert-Binding([bool]$Value,[string]$Name) {
    if (-not $Value) {throw "FAIL LBS286 $Name"}
    $script:checks++;Write-Host "PASS LBS286 $Name"
}
$script:CapabilityState='Ready'
$script:CapabilityCanRestart=$true
function Get-CurrentSystemFunctionsCapabilities {return [pscustomobject]@{State=$script:CapabilityState;CanRestart=$script:CapabilityCanRestart;CanSetDefaultTarget=$true;CanSetBootNext=$true;CanUseCachedBootState=$true}}
function Test-MaintenanceBusy {return $script:Maintenance}
function Get-EntryByGuid {param($Guid) return [pscustomobject]@{Guid=$Guid;Title='Fixture'}}
function Get-EntryDisplayTitle {param($Entry) return $Entry.Title}
function Get-LocalizedString {param($Key,$Values) return $Key}
function New-RuntimeDiagnosticData {param($Data) return $Data}
function Write-RuntimeDiagnosticEvent {
    param($Event,$Stage,$Success,$Data,$Level,$ErrorRecord)
    if($script:CoordinatorMode -and $Event -cin @('SCENE_EXECUTION','SCENE_EXECUTION_OBSERVATION')){
        $script:SceneDiagnostics+=,[pscustomobject]@{Event=$Event;Stage=$Stage;Success=$Success;Data=$Data}
    }
}
function Test-SceneExecutionProtectedObservationCurrent {param($Observation) return $script:ProtectedCurrent}
function Start-BackgroundRefreshWorkerProcess {throw 'Unexpected read worker'}
# Existing controllers run with real WinForms timers and isolated fake
# process completions. No installed task or firmware write is available.
function Normalize-TaskBrokerGuid {param($Guid) if($Guid){return $Guid.ToLowerInvariant()}}
function Get-TaskBrokerTarget {param($Guid) if($Guid){return [pscustomobject]@{Guid=$Guid}}}
function Update-PopupRows {param($Reason)}
function Update-DefaultUi {}
function Update-RestartTargetUi {}
function Show-LenovoNoticeDialog {param($Title,$Heading,$Message,$Kind) $script:Notices++}
function Remove-BackgroundRefreshResultFile {param($Path) if($Path){Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue}}
function New-FakeProcess {
    $p=[pscustomobject]@{HasExited=$true;ExitCode=0;Id=100}
    $p|Add-Member ScriptMethod Refresh {}
    $p|Add-Member ScriptMethod Dispose {}
    $p|Add-Member ScriptMethod Kill {$this.HasExited=$true}
    $p|Add-Member ScriptMethod WaitForExit {param($Milliseconds) return $true}
    return $p
}
function Start-BootNextSelectionWorkerProcess {
    param($ScriptPath,$Guid,$ResultPath,$RuntimeSessionId)
    $script:NextStarts++
    if($script:CoordinatorMode){
        $script:MockNext=$Guid;$script:NextStamp++;$script:Origin='origin-'+$script:NextStamp
        $script:Order+='next'
    }
    $success=-not ($script:CoordinatorMode -and ($script:FailNext -eq $script:NextStarts -or $script:FailNext -eq -2))
    [IO.File]::WriteAllText($ResultPath,(@{Success=$success;Guid=$Guid}|ConvertTo-Json -Compress))
    return (New-FakeProcess)
}
function Start-DefaultTargetWorkerProcess {
    param($ScriptPath,$Guid,$Clear,$ResultPath,$ProgressPath,$RuntimeSessionId)
    if($Clear){throw 'Unexpected clear'}
    $script:DefaultStarts++
    if($script:CoordinatorMode){
        $script:MockDefault=$Guid;$script:MockNext=$Guid;$script:DefaultStamp++;$script:Order+='default'
    }
    $success=-not ($script:CoordinatorMode -and $script:FailDefault -eq $script:DefaultStarts)
    [IO.File]::WriteAllText($ResultPath,(@{Success=$success;Operation='set';RequestedGuid=$Guid;NextVerified=$success;NextGuid=$script:MockNext;NextObservedUtc=[datetime]::UtcNow.ToString('o');NextObservedHash='fixture-hash'}|ConvertTo-Json -Compress))
    return (New-FakeProcess)
}
function Refresh-EffectiveNextBootState {$script:SelectedGuid=$script:MockNext;$script:NextBootFirmwareReadVerified=$true;return $script:SelectedGuid}
function Get-TaskBrokerMetadata {return [pscustomobject]@{defaultFile='fixture-default';managerFile='fixture-manager'}}
function Get-TaskBrokerDefaultTargetGuid {return $script:MockDefault}
function Read-TaskBrokerTextFile {param($Path) return $script:MockNext}
function ConvertFrom-FirmwareManagerText {param($Text) return [pscustomobject]@{SelectedGuid=$Text}}
function Test-SystemStatusObservationMatch {param($Text,$Hash) return ($Hash -ceq 'fixture-hash')}
function Invoke-RestartDispatch {throw 'Unexpected restart'}
function Invoke-ShutdownDispatch {throw 'Unexpected shutdown'}
function Next-State($state,$kind,$values=@{}) {
    $event=@{AttemptId=$state.Id;PhaseId=$state.PhaseId;Kind=$kind}
    foreach ($key in $values.Keys) {$event[$key]=$values[$key]}
    Resolve-SceneExecutionTransitionCore $state ([pscustomobject]$event) ([guid]::NewGuid().ToString('N')) ([datetime]::UtcNow)
}
$dir=Join-Path ([IO.Path]::GetTempPath()) ('lbs286-binding-'+[guid]::NewGuid().ToString('N'))
[void](New-Item -ItemType Directory -Path $dir)
$library=Join-Path $dir 'scenes.json';$journal=Join-Path $dir 'journal.json'
$script:TaskBrokerLocalDir=$dir;$script:ScriptPath='fixture';$script:NextStarts=0;$script:DefaultStarts=0;$script:Notices=0
$a='{aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa}';$b='{bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb}'
try {
    $record=New-LocalSceneRecord -Name 'Fixture' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a
    $saved=Complete-SceneLibraryChange -Path $library -Context (Get-SceneLibraryContext $library) -Operation Create -Record $record
    $clock=[datetime]::UtcNow
    $obs=[pscustomobject]@{Verified=$true;ObservedUtc=$clock;EntriesUtc=$clock;RecordToken=(Get-SceneExecutionRecordTokenCore $record)
        LibraryToken=$saved.Token;MetadataToken='metadata';InventoryToken='inventory';OrderToken='order';WriterToken='writer';OriginToken='origin';StorageToken='storage'
        DefaultKind='Value';DefaultGuid=$b;NextKind='Value';NextGuid=$b}
    $attempt=New-SceneExecutionAttemptCore (New-SceneExecutionPlanCore $record $obs $clock) ([guid]::NewGuid().ToString('N')) ([guid]::NewGuid().ToString('N')) $clock
    Assert-Binding (-not (New-SceneExecutionReservation $attempt $library $journal)) 'Unconfirmed plan cannot reserve'
    $consent=Next-State $attempt Consent @{Accepted=$true;PlanJson=$attempt.PlanJson}
    $script:Maintenance=$true
    Assert-Binding (-not (New-SceneExecutionReservation $consent $library $journal)) 'Maintenance blocks reservation'
    $script:Maintenance=$false
    $script:BackgroundRefreshState.PendingRequest=[pscustomobject]@{Origin='Manual'}
    Assert-Binding (-not (New-SceneExecutionReservation $consent $library $journal)) 'Queued refresh blocks reservation'
    $script:BackgroundRefreshState.PendingRequest=$null
    $script:ActiveOwnedDialog=[pscustomobject]@{}
    Assert-Binding (-not (New-SceneExecutionReservation $consent $library $journal)) 'Owned dialog blocks reservation'
    $script:ActiveOwnedDialog=$null
    $ctx=New-SceneExecutionReservation $consent $library $journal
    Assert-Binding ($ctx -and [object]::ReferenceEquals($ctx,$script:RestartVerification) -and $ctx.Action -ceq 'Restart' -and $ctx.ExpectedGuid -ceq $a) 'Exact confirmed scene takes canonical power reservation'
    Assert-Binding (-not (New-SceneExecutionReservation $consent $library $journal)) 'Duplicate reservation denied'
    Start-VerifiedRestart -ExpectedGuid $a -ExpectedVerified $true
    Start-VerifiedRestart -ExpectedGuid $a -ExpectedVerified $true -Action Shutdown
    Start-BootNextSelection -Guid $a
    Start-DefaultTargetChange -Guid $a
    Start-BackgroundBootRefresh -Origin Manual
    Assert-Binding ([object]::ReferenceEquals($ctx,$script:RestartVerification) -and -not $script:BootNextPendingGuid -and -not $script:DefaultTargetChangePending -and -not $script:BackgroundRefreshState.Process) 'Real competing manual entry points fail closed'
    $obs.ObservedUtc=[datetime]::UtcNow;$obs.EntriesUtc=$obs.ObservedUtc
    $ctx.SceneState=Next-State $consent Observation @{Observation=$obs}
    Assert-Binding ($ctx.SceneState.Stage -ceq 'NextWrite') 'Exact independent observation selects next writer only'
    $phase=New-SceneWriterPhase $ctx $obs
    Assert-Binding (-not (Enter-SceneWriterAdmission $phase BootNext $a)) 'No durable journal means no admission'
    $ctx.SceneJournalToken=Save-SceneExecutionJournal $journal $ctx.SceneJournalToken $ctx.SceneState $ctx.Action
    $copy=[pscustomobject]@{AttemptId=$phase.AttemptId;PhaseId=$phase.PhaseId;Operation=$phase.Operation;Guid=$phase.Guid;Status='Offered';Observation=$obs}
    Assert-Binding (-not (Enter-SceneWriterAdmission $copy BootNext $a)) 'Cloned phase object cannot admit'
    Assert-Binding (-not (Enter-SceneWriterAdmission $phase DefaultSet $a) -and -not (Enter-SceneWriterAdmission $phase BootNext $b)) 'Wrong operation and target rejected'
    $script:ProtectedCurrent=$false
    Assert-Binding (-not (Enter-SceneWriterAdmission $phase BootNext $a)) 'Live protected evidence drift blocks'
    $script:ProtectedCurrent=$true
    $oldJournal=$ctx.SceneJournalToken;$ctx.SceneJournalToken='stale'
    Assert-Binding (-not (Enter-SceneWriterAdmission $phase BootNext $a)) 'Journal token drift blocks'
    $ctx.SceneJournalToken=$oldJournal
    $obs.ObservedUtc=[datetime]::UtcNow.AddSeconds(-6)
    Assert-Binding (-not (Enter-SceneWriterAdmission $phase BootNext $a)) 'Stale observation blocks'
    $obs.ObservedUtc=[datetime]::UtcNow;$obs.EntriesUtc=$obs.ObservedUtc
    Assert-Binding ((Enter-SceneWriterAdmission $phase BootNext $a) -and -not (Enter-SceneWriterAdmission $phase BootNext $a)) 'Only exact phase admits once'
    Assert-Binding (-not (Publish-SceneWriterResult $phase $true $false '' $true $a)) 'Unstarted phase cannot report success'
    $script:ProtectedCurrent=$false
    Assert-Binding (-not (Enter-SceneWriterLaunch $phase BootNext $a)) 'Delayed writer checks fresh protected evidence again'
    $script:ProtectedCurrent=$true
    Assert-Binding ((Enter-SceneWriterLaunch $phase BootNext $a) -and -not (Enter-SceneWriterLaunch $phase BootNext $a)) 'Only exact admitted phase launches once'
    $ctx.SceneState=Next-State $ctx.SceneState Cancel
    Assert-Binding ($ctx.SceneState.CancelRequested -and (Publish-SceneWriterResult $phase $true $false '' $true $a)) 'Started owner result survives cancellation for residual reporting'
    Assert-Binding ($phase.Result.Kind -ceq 'NextResult' -and $phase.Result.AttemptId -ceq $ctx.Id -and $phase.Result.PhaseId -ceq $ctx.SceneState.PhaseId -and -not (Publish-SceneWriterResult $phase $true $false '' $true $a)) 'Exact result correlated and accepted once'
    $rejected=$false;try {[void](New-SceneWriterPhase $ctx $obs)}catch{$rejected=$true}
    Assert-Binding $rejected 'Completed phase cannot be replaced or relaunched before progression'
    Stop-RestartVerification -Shutdown
    Assert-Binding (-not $script:RestartVerification -and -not (New-SceneExecutionReservation $consent $library $journal)) 'Interrupted journal requires exact snapshot binding for new reservation'
    $prior=Get-SceneExecutionJournalContext $journal
    $reserved=New-SceneExecutionReservation $consent $library $journal -ExpectedJournalToken $prior.Token
    Assert-Binding ($reserved -and (Get-SceneExecutionJournalContext $journal).Token -ceq $prior.Token) 'UX64 exact prior token permits fresh revalidation without changing prior journal'
    Stop-RestartVerification -Shutdown
    $edit=New-LocalSceneRecord -Name 'Edited' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a -Id $record.id
    [void](Complete-SceneLibraryChange -Path $library -Context $saved -Operation Edit -Id $record.id -Record $edit)
    Assert-Binding (-not (New-SceneExecutionReservation $consent $library $journal)) 'Changed local record invalidates old confirmation'
    # Reuse actual owner paths on a fresh isolated library/journal.
    function New-OwnerFixture($record,$beforeDefault,$beforeNext) {
        $lp=Join-Path $dir (([guid]::NewGuid().ToString('N'))+'.json')
        $jp=Join-Path $dir (([guid]::NewGuid().ToString('N'))+'.journal.json')
        $saved=Complete-SceneLibraryChange -Path $lp -Context (Get-SceneLibraryContext $lp) -Operation Create -Record $record
        $now=[datetime]::UtcNow
        $proof=[pscustomobject]@{Verified=$true;ObservedUtc=$now;EntriesUtc=$now;RecordToken=(Get-SceneExecutionRecordTokenCore $record)
            LibraryToken=$saved.Token;MetadataToken='metadata';InventoryToken='inventory';OrderToken='order';WriterToken='writer';OriginToken='origin';StorageToken='storage'
            DefaultKind='Value';DefaultGuid=$beforeDefault;NextKind='Value';NextGuid=$beforeNext}
        $initial=New-SceneExecutionAttemptCore (New-SceneExecutionPlanCore $record $proof $now) ([guid]::NewGuid().ToString('N')) ([guid]::NewGuid().ToString('N')) $now
        $consented=Next-State $initial Consent @{Accepted=$true;PlanJson=$initial.PlanJson}
        $reservation=New-SceneExecutionReservation $consented $lp $jp
        if(-not $reservation){throw 'Owner fixture reservation failed'}
        $proof.ObservedUtc=[datetime]::UtcNow;$proof.EntriesUtc=$proof.ObservedUtc
        $reservation.SceneState=Next-State $consented Observation @{Observation=$proof}
        $reservation.SceneJournalToken=Save-SceneExecutionJournal $jp $reservation.SceneJournalToken $reservation.SceneState $reservation.Action
        [void](New-SceneWriterPhase $reservation $proof)
        return $reservation
    }
    $record=New-LocalSceneRecord -Name 'Next' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a
    $script:SelectedGuid=$a;$script:NextBootFirmwareReadVerified=$true;$script:MockNext=$a;$script:DefaultGuid=$b
    $ctx=New-OwnerFixture $record $b $a;$phase=$ctx.SceneWriterPhase
    Start-BootNextSelection -Guid $a
    Start-BootNextSelection -Guid $b -ScenePhase $phase
    Assert-Binding ($script:NextStarts -eq 0 -and $phase.Status -ceq 'Offered') 'Manual and wrong-target calls do not consume scene phase'
    Start-BootNextSelection -Guid $a -ScenePhase $phase
    Assert-Binding ($script:NextStarts -eq 1 -and $phase.Status -ceq 'Started' -and $script:BootNextPendingGuid -ceq $a) 'Explicit scene BootNext uses real owner even when target already matches'
    Start-BootNextSelection -Guid $a -ScenePhase $phase
    Complete-BootNextSelection
    Assert-Binding ($script:NextStarts -eq 1 -and $phase.Status -ceq 'Completed' -and $phase.Result.Success -and $phase.Result.NextVerified -and $phase.Result.NextGuid -ceq $a -and -not $script:BootNextPendingGuid) 'Real BootNext owner publishes exact completion once after cleanup'
    Assert-Binding ((Next-State $ctx.SceneState $phase.Result.Kind @{Success=$phase.Result.Success;NextVerified=$phase.Result.NextVerified;NextGuid=$phase.Result.NextGuid}).Stage -ceq 'AfterNext') 'Owner result requires independent post-write evidence'
    Stop-RestartVerification -Shutdown
    $record=New-LocalSceneRecord -Name 'Default' -Icon none -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a
    $script:DefaultGuid=$a;$script:SelectedGuid=$a;$script:MockDefault=$b;$script:MockNext=$b
    $ctx=New-OwnerFixture $record $a $a;$phase=$ctx.SceneWriterPhase
    Start-DefaultTargetChange -Guid $null -ScenePhase $phase
    Start-DefaultTargetChange -Guid $a -ScenePhase $phase
    Assert-Binding ($script:DefaultStarts -eq 0 -and $phase.Status -ceq 'Offered') 'Scene owner cannot clear or retarget default'
    Start-DefaultTargetChange -Guid $b -ScenePhase $phase
    Assert-Binding ($script:DefaultStarts -eq 0 -and $phase.Status -ceq 'Admitted' -and $script:DefaultTargetChangePending) 'Default owner retains delayed launch'
    Complete-DefaultTargetChange
    Assert-Binding ($script:DefaultStarts -eq 1 -and $phase.Status -ceq 'Started') 'Default owner starts only exact admitted phase'
    Complete-DefaultTargetChange
    Assert-Binding ($phase.Status -ceq 'Completed' -and $phase.Result.Success -and $phase.Result.DefaultVerified -and $phase.Result.DefaultGuid -ceq $b -and $phase.Result.NextVerified -and $phase.Result.NextGuid -ceq $b -and -not $script:DefaultTargetChangePending) 'Default owner preserves verified synchronization result after cleanup'
    Stop-RestartVerification -Shutdown
    $script:DefaultGuid=$a;$script:SelectedGuid=$a
    $ctx=New-OwnerFixture $record $a $a;$phase=$ctx.SceneWriterPhase
    Start-DefaultTargetChange -Guid $b -ScenePhase $phase
    $script:ProtectedCurrent=$false
    Complete-DefaultTargetChange
    Assert-Binding ($script:DefaultStarts -eq 1 -and $phase.Status -ceq 'Completed' -and -not $phase.Result.Success -and -not $script:DefaultTargetChangePending -and $script:Notices -eq 0) 'Evidence drift before delayed launch reports failure without worker or second modal'
    $script:ProtectedCurrent=$true
    Stop-RestartVerification -Shutdown

    # Live coordinator, actual owner controllers, timers, journal and shared
    # final dispatch. Replace only external readback/worker/GUI boundaries.
    function Update-TaskBrokerUiState {param([switch]$Fast) return $true}
    function Update-SceneExecutionProgress {
        param($Context)
        if(-not [object]::ReferenceEquals($Context.SceneProgress,$script:SceneSurface)){throw 'Scene surface replaced'}
    }
    function Close-SceneExecutionProgress {param($Context) $Context.SceneProgress=$null}
    function Show-SceneExecutionOutcome {param($Context,$Event) $script:LastOutcome=$Context.SceneState;$script:OutcomeEvent=$Event}
    function Open-SceneExecutionConfirmation {
        param($Context,$Record)
        $script:Presentations++
        if($script:NextStarts -or $script:DefaultStarts -or $script:PowerStarts -or $script:Reads){throw 'Preparation or write before surface'}
        $Context.SceneProgress=$script:SceneSurface
        if($script:EarlyConsent -and $script:Accept){Request-SceneExecutionConsent -Context $Context -RecordToken (Get-SceneExecutionRecordTokenCore $Record)}
    }
    function Get-RestartReadbackBaseline {return [pscustomobject]@{}}
    function New-BackgroundRefreshCompletionTimer {
        param([scriptblock]$TickAction)
        $timer=[Windows.Forms.Timer]::new();$timer.Interval=120;$timer.Add_Tick($TickAction);return $timer
    }
    function Start-BackgroundRefreshWorkerProcess {
        param($ScriptPath,$ResultPath,[bool]$RefreshStorage,[bool]$RefreshFirmware,$RuntimeSessionId,[switch]$VerifyRestart)
        if(-not $RefreshStorage -or -not $RefreshFirmware -or -not $VerifyRestart){throw 'Read not protected'}
        $script:Reads++;$script:Order+='read'
        [IO.File]::WriteAllText($ResultPath,'{"RestartWriterFingerprint":"recovery-writer"}')
        $p=New-FakeProcess
        if($script:FailReadExit -eq $script:Reads -or $script:FailReadExit -eq -2){$p.ExitCode=1}
        return $p
    }
    function Read-BackgroundRefreshResultText {param($Path) return [IO.File]::ReadAllText($Path)}
    function Get-RestartReadbackEvidence {
        param($Context,$Result)
        if($script:ReadFailure -eq $script:Reads){throw 'Fixture read failure'}
        $now=[datetime]::UtcNow
        [pscustomobject]@{Guid=$script:MockNext;DisplayOrder=@($a,$b);ObservedUtc=$now;EntriesUtc=$now
            OriginStamp=$script:Origin;ManagerHash='manager';EntriesHash='entries';ManagerText='fixture';EntriesText='fixture'}
    }
    function Get-TaskBrokerExpectedTargetTaskName {
        param($Guid,[switch]$DefaultTarget)
        if($DefaultTarget){return 'LenovoBootSelector-Default-Set-fixture'}
        return 'LenovoBootSelector-Set-fixture'
    }
    function Get-RestartOriginStamp {return $script:Origin}
    function Get-SceneExecutionProtectedObservation {
        param($Record,$LibraryToken,$Evidence,$Result,$StartedUtc)
        $writer='LenovoBootSelector-Default-Set-fixture:'+ $script:DefaultStamp +':0|LenovoBootSelector-Set-fixture:'+ $script:NextStamp +':0|LenovoBootSelector-Default-Restore:'+ $script:RestoreStamp +':0'
        $default=$script:MockDefault
        if($script:ReadDrift -eq $script:Reads){$default=$b}
        [pscustomobject]@{Verified=$true;ObservedUtc=$Evidence.ObservedUtc;EntriesUtc=$Evidence.EntriesUtc;RecordToken=(Get-SceneExecutionRecordTokenCore $Record)
            LibraryToken=$LibraryToken;MetadataToken='metadata';InventoryToken='inventory';OrderToken='order';WriterToken=$writer;OriginToken=$Evidence.OriginStamp;StorageToken='storage'
            DefaultKind='Value';DefaultGuid=$default;NextKind='Value';NextGuid=$Evidence.Guid;ManagerHash=$Evidence.ManagerHash;EntriesHash=$Evidence.EntriesHash}
    }
    function Invoke-RestartDispatch {
        $script:PowerStarts++;$script:PowerAction='Restart';$script:Order+='power';return (New-FakeProcess)
    }
    function Invoke-ShutdownDispatch {
        $script:PowerStarts++;$script:PowerAction='Shutdown';$script:Order+='power';return (New-FakeProcess)
    }
    function Reset-Coordinator($record,$beforeDefault,$beforeNext,[bool]$accept=$true,[bool]$early=$true,[string]$priorJournal='') {
        $script:CoordinatorMode=$true
        $script:SceneDiagnostics=@()
        $script:Accept=$accept;$script:EarlyConsent=$early;$script:Presentations=0;$script:SceneSurface=[pscustomobject]@{Id='surface'};$script:NextStarts=0;$script:DefaultStarts=0
        $script:PowerStarts=0;$script:PowerAction='';$script:Reads=0;$script:Order=@();$script:LastOutcome=$null;$script:OutcomeEvent=''
        $script:MockDefault=$beforeDefault;$script:MockNext=$beforeNext;$script:DefaultGuid=$beforeDefault;$script:SelectedGuid=$beforeNext
        $script:DefaultStamp=100;$script:NextStamp=100;$script:RestoreStamp=100;$script:Origin='origin-100'
        $script:FailNext=-1;$script:FailDefault=-1;$script:FailReadExit=-1
        $script:ReadFailure=-1;$script:ReadDrift=-1;$script:ProtectedCurrent=$true;$script:NextBootFirmwareReadVerified=$true
        $lp=Join-Path $dir (([guid]::NewGuid().ToString('N'))+'.json')
        $jp=Join-Path $dir (([guid]::NewGuid().ToString('N'))+'.journal.json')
        $saved=Complete-SceneLibraryChange -Path $lp -Context (Get-SceneLibraryContext $lp) -Operation Create -Record $record
        $script:FixtureJournal=$jp
        if($priorJournal){[IO.File]::WriteAllText($jp,$priorJournal)}
        return (Start-SceneExecution -LibraryPath $lp -LibraryToken $saved.Token -Id $record.id -JournalPath $jp)
    }
    function Complete-CoordinatorTick {
        if($script:DefaultTargetChangePending){Complete-DefaultTargetChange}
        if($script:BootNextPendingGuid){Complete-BootNextSelection}
        if($script:RestartVerification){Complete-RestartVerification}
    }
    function Drive-Coordinator {
        for($i=0;$i -lt 20 -and $script:RestartVerification;$i++){
            Complete-CoordinatorTick
            if($script:RestartVerification -and $script:RestartVerification.Stage -ceq 'requested'){
                $script:RestartVerification.DispatchUtc=[datetime]::UtcNow.AddSeconds(-31)
                Complete-RestartVerification
            }
        }
        if($script:RestartVerification){throw 'Coordinator did not terminate'}
    }

    $record=New-LocalSceneRecord -Name 'Keep' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a
    Assert-Binding (Reset-Coordinator $record $a $b) 'Saved record admits read-only preparation'
    Assert-Binding ($script:Reads -eq 1 -and $script:Presentations -eq 1 -and $script:RestartVerification.SceneConsentUtc -and -not $script:RestartVerification.SceneState -and $script:NextStarts -eq 0 -and $script:DefaultStarts -eq 0) 'UX53 early consent latches intent only; initial protected read precedes mutation'
    Request-SceneExecutionCancellation
    Assert-Binding ($script:RestartVerification -and $script:RestartVerification.SceneConsentUtc -and $script:PowerStarts -eq 0) 'Post-consent cancellation is rejected immediately even during preparation'
    $consent=$script:RestartVerification.SceneConsentUtc
    Request-SceneExecutionConsent -Context $script:RestartVerification -RecordToken $script:RestartVerification.SceneRecordToken
    Assert-Binding ($script:RestartVerification.SceneConsentUtc -eq $consent) 'UX53 duplicate consent cannot renew the deadline'
    Complete-CoordinatorTick
    Assert-Binding ($script:Presentations -eq 1 -and $script:Reads -eq 2 -and $script:NextStarts -eq 0 -and $script:RestartVerification.Confirmed -and $script:RestartVerification.ScenePlanJson -ceq $script:RestartVerification.SceneState.PlanJson -and [object]::ReferenceEquals($script:RestartVerification.SceneProgress,$script:SceneSurface)) 'UX53-55 consent binds exact plan and independent revalidation on the same surface'
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:PowerAction -ceq 'Restart' -and ($script:Order -join ',') -ceq 'read,read,next,read,read,power') 'Keep default end-to-end ordering with one fixed dispatch'
    Assert-Binding ($script:LastOutcome.Outcome -ceq 'PowerRequested' -and $script:LastOutcome.DefaultEffect -ceq 'Unchanged' -and -not (Get-SceneExecutionJournalContext $script:FixtureJournal).RecoveryRequired) 'UX63 completed power request journal does not require user recovery'
    $journalAttempt=(Get-SceneExecutionJournalContext $script:FixtureJournal).Record.attemptId
    $prepare=@($script:SceneDiagnostics|Where-Object {$_.Event -ceq 'SCENE_EXECUTION' -and $_.Stage -ceq 'Prepare'})
    $confirm=@($script:SceneDiagnostics|Where-Object {$_.Event -ceq 'SCENE_EXECUTION' -and $_.Stage -ceq 'Confirm'})
    Assert-Binding ($prepare.Count -eq 1 -and $confirm.Count -eq 1 -and $prepare[0].Data.defaultIntent -ceq 'KeepUnchanged' -and $confirm[0].Data.intendedNextGuid -ceq $a -and $confirm[0].Data.requestId -ceq $journalAttempt) 'LBS316 actual diagnostic preparation and confirmation bind intended target to journal attempt'
    $reads=@($script:SceneDiagnostics|Where-Object {$_.Event -ceq 'SCENE_EXECUTION_OBSERVATION'})
    Assert-Binding ($reads.Count -eq 4 -and ($reads.Stage -join ',') -ceq 'Prepare,Revalidate,AfterNext,FinalRead' -and $reads[0].Data.nextGuid -ceq $b -and $reads[-1].Data.nextGuid -ceq $a -and $reads[-1].Data.defaultGuid -ceq $a) 'LBS316 protected readback diagnostics preserve observed before and final targets'
    $bad=@($script:SceneDiagnostics|Where-Object {$_.Data.requestId -cne $journalAttempt -or $_.Data.ContainsKey('PlanJson') -or $_.Data.ContainsKey('LibraryToken') -or $_.Data.ContainsKey('Name')})
    $terminal=@($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'Terminal'})
    Assert-Binding ($bad.Count -eq 0 -and $terminal.Count -eq 1 -and $terminal[0].Data.outcome -ceq 'PowerRequested' -and $terminal[0].Data.powerEffect -ceq 'Requested') 'LBS316 one attempt correlation without reusable plan or actual boot success claim'
    $record=New-LocalSceneRecord -Name 'Set' -Icon none -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a -PowerAction Shutdown
    Assert-Binding (Reset-Coordinator $record $a $a) 'Set default scene admitted'
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:PowerAction -ceq 'Shutdown' -and ($script:Order -join ',') -ceq 'read,read,default,read,next,read,read,power') 'Default sync precedes explicit next, then independent final shutdown dispatch'
    Assert-Binding ($script:LastOutcome.DefaultEffect -ceq 'Verified' -and $script:LastOutcome.NextEffect -ceq 'Verified' -and $script:LastOutcome.PowerEffect -ceq 'Requested') 'Both effects verified and exact power identity retained'
    Assert-Binding (Reset-Coordinator $record $a $a $false) 'Cancellation scenario admitted'
    Complete-CoordinatorTick
    Request-SceneExecutionCancellation
    Drive-Coordinator
    Assert-Binding ($script:NextStarts -eq 0 -and $script:DefaultStarts -eq 0 -and $script:PowerStarts -eq 0 -and (Get-SceneExecutionJournalContext $script:FixtureJournal).Status -ceq 'Missing') 'Rejected confirmation leaves no mutation or journal'
    Assert-Binding (Reset-Coordinator $record $a $a $true $false) 'UX53 preparation without consent admitted'
    Complete-CoordinatorTick
    Assert-Binding ($script:Reads -eq 1 -and $script:RestartVerification.SceneState.Stage -ceq 'Confirm' -and $script:DefaultStarts -eq 0 -and $script:PowerStarts -eq 0) 'UX53 preparation completion cannot initiate mutation without consent'
    $script:RestartVerification.SceneState.StageUtc=[datetime]::UtcNow.AddSeconds(-120)
    Complete-CoordinatorTick
    Assert-Binding ($script:RestartVerification -and $script:RestartVerification.SceneState.Stage -ceq 'Confirm' -and -not $script:RestartVerification.SceneConsentUtc -and $script:Reads -eq 1 -and $script:PowerStarts -eq 0 -and -not $script:RestartVerification.Timer -and -not $script:RestartVerification.Process) 'UX60 idle confirmation survives two minutes without mutation'
    Request-SceneExecutionConsent -Context $script:RestartVerification -RecordToken 'wrong-token'
    Assert-Binding (-not $script:RestartVerification.SceneConsentUtc) 'UX53 mismatched displayed record cannot latch consent'
    Request-SceneExecutionConsent -Context $script:RestartVerification -RecordToken $script:RestartVerification.SceneRecordToken
    Request-SceneExecutionCancellation
    Assert-Binding ($script:RestartVerification -and $script:RestartVerification.SceneConsentUtc) 'Late accepted consent cannot be cancelled during evidence renewal'
    Drive-Coordinator
    Assert-Binding ($script:Presentations -eq 1 -and $script:PowerStarts -eq 1 -and $script:PowerAction -ceq 'Shutdown' -and ($script:Order -join ',') -ceq 'read,read,read,default,read,next,read,read,power') 'UX61 late consent renews protected preparation then independently revalidates using one surface'
    Assert-Binding (@($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'PreparationRenewed' -and $_.Data.reason -ceq 'prepared-evidence-expired'}).Count -eq 1 -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'Consent' -and $_.Data.reason -ceq 'display-intent-mismatch'}).Count -eq 1) 'UX61 diagnostic records distinguish renewal and rejected intent'
    Assert-Binding (Reset-Coordinator $record $a $a $true $false) 'UX60 late cancel scenario admitted'
    Complete-CoordinatorTick
    $script:RestartVerification.SceneState.StageUtc=[datetime]::UtcNow.AddHours(-2)
    Request-SceneExecutionCancellation
    Assert-Binding (-not $script:RestartVerification -and $script:LastOutcome.Outcome -ceq 'Cancelled' -and $script:Reads -eq 1 -and ($script:DefaultStarts+$script:NextStarts+$script:PowerStarts) -eq 0) 'UX60 late cancel releases reservation without mutation'
    $script:BackgroundRefreshState.Process=New-FakeProcess
    $ordinary=$script:BackgroundRefreshState.Process
    $script:BackgroundRefreshState.ActiveRequest=New-BackgroundRefreshRequest -RefreshStorage $true -RefreshFirmware $true -Origin Startup
    $script:CapabilityState='Checking'
    $script:UpdateState=New-UpdateRuntimeState
    $script:UpdateState.Status='Checking';$script:UpdateState.CheckMode='Popup'
    Assert-Binding (Reset-Coordinator $record $a $a $true $false) 'UX62 scene admission during ordinary startup and popup update checks'
    $waiting=$script:RestartVerification
    Assert-Binding ($waiting.Stage -ceq 'waiting-refresh' -and [object]::ReferenceEquals($waiting.WaitingProcess,$ordinary) -and $script:Reads -eq 0 -and $script:Presentations -eq 1) 'UX62 wait for exact ordinary worker without counting it as evidence'
    Complete-RestartRefreshWait -Process (New-FakeProcess) -Succeeded $true
    Assert-Binding ([object]::ReferenceEquals($waiting,$script:RestartVerification) -and $script:Reads -eq 0) 'UX62 stale ordinary worker callback ignored'
    Request-SceneExecutionConsent -Context $waiting -RecordToken $waiting.SceneRecordToken
    $script:BackgroundRefreshState.Process=$null;$script:BackgroundRefreshState.ActiveRequest=$null
    $script:CapabilityState='Ready'
    Complete-RestartRefreshWait -Process $ordinary -Succeeded $true
    Assert-Binding ($script:Reads -eq 1 -and $script:RestartVerification.SceneReadPhaseStage -ceq 'Prepare' -and ($script:DefaultStarts+$script:NextStarts+$script:PowerStarts) -eq 0) 'UX62 exact handoff launches separate protected preparation after readiness'
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:Presentations -eq 1 -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'RefreshWait' -and $_.Data.refreshOrigin -ceq 'Startup'}).Count -eq 1 -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'RefreshHandoff' -and $_.Success}).Count -eq 1) 'UX62 exact refresh handoff and read-only popup search do not block verified execution'
    $script:UpdateState.Status='Preparing'
    Assert-Binding (-not (Reset-Coordinator $record $a $a $true $false)) 'UX62 update installation preparation still blocks scene'
    Assert-Binding (@($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'Admission' -and $_.Data.reason -ceq 'update-active' -and $_.Data.updateStatus -ceq 'Preparing'}).Count -eq 1 -and $script:Reads -eq 0 -and $script:Presentations -eq 0) 'UX62 blocked admission reports exact update reason without mutation'
    $script:UpdateState.Status='Checking';$script:UpdateState.CheckMode='Manual'
    Assert-Binding (-not (Reset-Coordinator $record $a $a $true $false)) 'UX62 manual update check retains modal interlock'
    $script:UpdateState=$null
    $script:CapabilityState='Checking';$script:CapabilityCanRestart=$false
    $script:BackgroundRefreshState.Process=New-FakeProcess
    $script:BackgroundRefreshState.ActiveRequest=New-BackgroundRefreshRequest -RefreshStorage $true -RefreshFirmware $true -Origin Startup
    Assert-Binding (-not (Reset-Coordinator $record $a $a $true $false)) 'UX62 actual readiness safety failure is not bypassed'
    $script:BackgroundRefreshState.Process=$null;$script:BackgroundRefreshState.ActiveRequest=$null
    $script:CapabilityState='Ready';$script:CapabilityCanRestart=$true
    Assert-Binding (Reset-Coordinator $record $a $a) 'UX53 expired early consent scenario admitted'
    $script:RestartVerification.SceneConsentUtc=[datetime]::UtcNow.AddSeconds(-31)
    Drive-Coordinator
    Assert-Binding ($script:DefaultStarts -eq 0 -and $script:NextStarts -eq 0 -and $script:PowerStarts -eq 0 -and $script:OutcomeEvent -ceq 'Timeout') 'UX53 expired early consent blocks all writes and power'
    Assert-Binding (Reset-Coordinator $record $a $a) 'UX53 changed record scenario admitted'
    $script:RestartVerification.SceneRecordToken='changed-token'
    Drive-Coordinator
    Assert-Binding ($script:DefaultStarts -eq 0 -and $script:NextStarts -eq 0 -and $script:PowerStarts -eq 0 -and $script:OutcomeEvent -ceq 'Failure') 'UX53 changed record after early consent blocks every write'
    Assert-Binding (Reset-Coordinator $record $a $a) 'Post-consent drift scenario admitted'
    $script:ReadDrift=2
    Drive-Coordinator
    Assert-Binding ($script:DefaultStarts -eq 0 -and $script:NextStarts -eq 0 -and $script:PowerStarts -eq 0 -and $script:LastOutcome.Outcome -ceq 'EvidenceChanged') 'Changed default after confirmation blocks all writes'
    Assert-Binding (Reset-Coordinator $record $a $a) 'Cancellation during write scenario admitted'
    Complete-CoordinatorTick;Complete-CoordinatorTick;Complete-CoordinatorTick
    Request-SceneExecutionCancellation
    Drive-Coordinator
    Assert-Binding ($script:DefaultStarts -eq 1 -and $script:NextStarts -eq 1 -and $script:PowerStarts -eq 1 -and $script:LastOutcome.Outcome -ceq 'PowerRequested' -and $script:LastOutcome.DefaultEffect -ceq 'Verified') 'User cancellation during started default is ignored after consent; normal verified path completes'
    Assert-Binding (Reset-Coordinator $record $a $a) 'Final read failure scenario admitted'
    $script:ReadFailure=5
    Drive-Coordinator
    Assert-Binding ($script:DefaultStarts -eq 1 -and $script:NextStarts -eq 1 -and $script:PowerStarts -eq 0 -and $script:LastOutcome.DefaultEffect -ceq 'Verified' -and $script:LastOutcome.NextEffect -ceq 'Verified') 'Lost final evidence cannot dispatch and retains known effects'

    # A previous attempt is evidence only. No UI acknowledgement, no replay.
    $priorText=(Read-PreferencesFileSnapshot $script:FixtureJournal).Text
    Assert-Binding (Reset-Coordinator $record $a $a $false $false $priorText) 'UX64 interrupted journal admits a new scene without review'
    Complete-CoordinatorTick
    Assert-Binding ((Read-PreferencesFileSnapshot $script:FixtureJournal).Text -ceq $priorText -and $script:PowerStarts -eq 0 -and $script:NextStarts -eq 0) 'UX64 preparation never alters old journal or firmware before consent'
    Request-SceneExecutionCancellation
    Assert-Binding ((Read-PreferencesFileSnapshot $script:FixtureJournal).Text -ceq $priorText -and -not $script:RestartVerification) 'UX64 cancel preserves prior evidence'
    Assert-Binding (Reset-Coordinator $record $a $a $true $true $priorText) 'UX64 new confirmed scene automatically reconciles old journal'
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:Presentations -eq 1 -and -not (Get-SceneExecutionJournalContext $script:FixtureJournal).RecoveryRequired -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'JournalReconciled'}).Count -eq 1) 'UX64 old journal superseded only on verified new execution'
    $invalid='{"stage":"Dispatch"}'
    Assert-Binding (Reset-Coordinator $record $a $a $true $true $invalid) 'UX64 readable malformed historical journal admits fresh preparation'
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and (Get-SceneExecutionJournalContext $script:FixtureJournal).Status -ceq 'Loaded' -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'JournalReconciled' -and $_.Data.reason -ceq 'invalid-journal-replaced-after-proof'}).Count -eq 1) 'UX64 corrupt readable journal replaced after proof, not replayed'
    Assert-Binding (Reset-Coordinator $record $a $a $true $true $priorText) 'UX64 changing journal case admitted'
    [IO.File]::WriteAllText($script:FixtureJournal,$invalid)
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 0 -and $script:NextStarts -eq 0 -and $script:DefaultStarts -eq 0 -and (Read-PreferencesFileSnapshot $script:FixtureJournal).Text -ceq $invalid) 'UX64 stale prior token cannot overwrite changed journal'
    Assert-Binding (Reset-Coordinator $record $a $a $true $true $priorText) 'UX64 failed revalidation case admitted'
    $script:ReadFailure=2
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 0 -and $script:DefaultStarts -eq 0 -and (Read-PreferencesFileSnapshot $script:FixtureJournal).Text -ceq $priorText) 'UX64 failed revalidation retains historical journal'
    Assert-Binding (Reset-Coordinator $record $a $a) 'UX65 transient read failure case admitted'
    $script:FailReadExit=2
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:Presentations -eq 1 -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'ReadRetry'}).Count -eq 1) 'UX65 exited read failure is retried once on same surface'
    Assert-Binding (Reset-Coordinator $record $a $a) 'UX65 persistent read failure case admitted'
    $script:FailReadExit=-2
    Drive-Coordinator
    # Reset already started the successful first preparation worker before fault injection.
    Write-Host ('UX65 persistent read fixture: reads={0}; default={1}; next={2}; power={3}' -f $script:Reads,$script:DefaultStarts,$script:NextStarts,$script:PowerStarts)
    Assert-Binding ($script:Reads -eq 3 -and $script:PowerStarts -eq 0 -and $script:NextStarts -eq 0 -and $script:DefaultStarts -eq 0 -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'ReadRetry'}).Count -eq 1) 'UX65 repeated read failure stops at bounded retry'
    Assert-Binding (Reset-Coordinator $record $a $a) 'UX65 failed default result case admitted'
    $script:FailDefault=1
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:Presentations -eq 1 -and $script:DefaultStarts -eq 1 -and $script:NextStarts -eq 1 -and @($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'RepairAdmitted'}).Count -eq 1) 'UX65 fresh proof of matching default avoids repeating default writer'
    $record=New-LocalSceneRecord -Name 'Keep repair' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a
    Assert-Binding (Reset-Coordinator $record $b $b) 'UX65 failed next result case admitted'
    $script:FailNext=1
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:Presentations -eq 1 -and $script:DefaultStarts -eq 0 -and $script:NextStarts -eq 2 -and $script:MockDefault -ceq $b) 'UX65 next writer retry requires new plan and preserves default'
    Assert-Binding (Reset-Coordinator $record $b $b) 'UX65 persistent next failure case admitted'
    $script:FailNext=-2
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 0 -and $script:NextStarts -eq 2 -and $script:DefaultStarts -eq 0 -and $script:LastOutcome.Outcome -ceq 'NextFailed') 'UX65 no third writer attempt and no power on repeated failure'
    Assert-Binding (Reset-Coordinator $record $b $b) 'UX65 foreign writer case admitted'
    $script:FailNext=1
    Complete-CoordinatorTick;Complete-CoordinatorTick;Complete-CoordinatorTick
    $script:RestoreStamp++
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 0 -and $script:NextStarts -eq 1 -and $script:DefaultStarts -eq 0) 'UX65 unrelated writer change blocks automatic retry'
    Assert-Binding (Reset-Coordinator $record $b $b) 'UX65 cancellation of reconciliation case admitted'
    $script:FailNext=1
    Complete-CoordinatorTick;Complete-CoordinatorTick;Complete-CoordinatorTick
    Request-SceneExecutionCancellation
    Drive-Coordinator
    Assert-Binding ($script:PowerStarts -eq 1 -and $script:NextStarts -eq 2) 'UX65 user cancellation after consent cannot interrupt independently verified reconciliation'
    # LBS-327: the live coordinator must carry the actual blocker through its
    # existing terminal path without admitting any writer or power action.
    function Get-SceneExecutionProtectedObservation {
        param($Record,$LibraryToken,$Evidence,$Result,$StartedUtc)
        $failure=[InvalidOperationException]::new('SceneTargetUnavailable')
        $failure.Data['SceneTargetFailure']=[pscustomobject]@{SceneName=[string]$Record.name;Blockers=@(
            [pscustomobject]@{Role='Next';Guid=[string]$Record.nextTarget;Reason='UsbUnavailable';RawDescription='USB HDD';Drive=[pscustomobject]@{Kind='None';Name='';Status='Absent'}})}
        throw $failure
    }
    function Show-SceneExecutionOutcome {param($Context,$Event) $script:Lbs327Outcome=$Context;$script:OutcomeEvent=$Event}
    $record=New-LocalSceneRecord -Name 'Private fixture name' -Icon none -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a
    $script:Lbs327Outcome=$null
    if(-not (Reset-Coordinator $record $a $b)){throw 'FAIL LBS327 fixture admission'}
    Drive-Coordinator
    $failure=$script:Lbs327Outcome
    $terminal=@($script:SceneDiagnostics|Where-Object {$_.Stage -ceq 'Terminal'})
    if(-not ($failure -and $failure.SceneFailureKey -ceq 'Scenes.Execution.TargetUnavailable' -and
        $failure.SceneFailureDetails.SceneName -ceq $record.name -and $failure.SceneFailureDetails.Blockers.Count -eq 1 -and
        $failure.SceneFailureDetails.Blockers[0].Guid -ceq $a -and $failure.SceneFailureDetails.Blockers[0].Role -ceq 'Next' -and
        $script:OutcomeEvent -ceq 'Failure' -and $script:Reads -eq 1 -and $script:DefaultStarts -eq 0 -and $script:NextStarts -eq 0 -and
        $script:PowerStarts -eq 0 -and (Get-SceneExecutionJournalContext $script:FixtureJournal).Status -ceq 'Missing' -and
        $terminal.Count -eq 1 -and $terminal[0].Data.defaultEffect -ceq 'NotStarted' -and $terminal[0].Data.nextEffect -ceq 'NotStarted' -and
        $terminal[0].Data.powerEffect -ceq 'NotStarted' -and -not ((ConvertTo-Json -Depth 8 -InputObject $script:SceneDiagnostics).Contains($record.name)))){
        throw 'FAIL LBS327 actual terminal blocker handoff, zero mutation/power and privacy'
    }
    Write-Host 'PASS LBS327 actual terminal blocker handoff, zero mutation/power and privacy'
    Write-Host 'LBS327 CONTROLLER TOTAL 1/1'
    Write-Host "LBS286 SCENE BINDING TOTAL $script:checks/101"
    if ($script:checks -ne 101) {throw "Unexpected binding total: $script:checks"}
} finally {
    if ($script:BootNextPendingGuid) {Stop-BootNextSelectionWorker}
    if ($script:DefaultTargetChangePending) {Stop-DefaultTargetChangeWorker}
    if ($script:RestartVerification) {Stop-RestartVerification -Shutdown}
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}
