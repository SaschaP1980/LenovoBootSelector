# LBS-286 Part 4: deterministic orchestration policy only.
# No system task, process, file, timer, UI or global state belongs here.
# Observation and owner-result inputs MUST be built by the production
# coordinator from existing authoritative readers/controllers, not scene JSON.
function Test-SceneExecutionIdCore {
    param($Value)
    return ($Value -is [string] -and $Value -cmatch '^[0-9a-f]{32}$' -and $Value -cne ('0'*32))
}

function Get-SceneExecutionRecordTokenCore {
    param($Record)
    return (ConvertTo-Json -Compress -Depth 5 -InputObject (ConvertTo-SceneRecordCore $Record))
}

function Test-SceneExecutionObservationCore {
    param($Observation,[datetime]$NowUtc,[datetime]$NotBeforeUtc=[datetime]::MinValue)
    try {
        if (-not $Observation -or $Observation.Verified -isnot [bool] -or -not $Observation.Verified -or
            -not (Test-SceneObservationAgeCore $Observation.ObservedUtc $NowUtc 5) -or
            -not (Test-SceneObservationAgeCore $Observation.EntriesUtc $NowUtc 45) -or
            ([datetime]$Observation.ObservedUtc).ToUniversalTime() -lt $NotBeforeUtc.ToUniversalTime() -or
            ([datetime]$Observation.EntriesUtc).ToUniversalTime() -lt $NotBeforeUtc.ToUniversalTime()) {return $false}
        foreach($key in @('RecordToken','LibraryToken','MetadataToken','InventoryToken','OrderToken','WriterToken','OriginToken','StorageToken')){
            if ($Observation.$key -isnot [string] -or [string]::IsNullOrWhiteSpace($Observation.$key)) {return $false}
        }
        if ($Observation.DefaultKind -ceq 'None') {if ($Observation.DefaultGuid) {return $false}}
        elseif ($Observation.DefaultKind -ceq 'Value') {
            if ((ConvertTo-PortableGuidCore $Observation.DefaultGuid) -cne $Observation.DefaultGuid) {return $false}
        } else {return $false}
        if ($Observation.NextKind -ceq 'FirmwareOrder') {if ($Observation.NextGuid) {return $false}}
        elseif ($Observation.NextKind -ceq 'Value') {
            if ((ConvertTo-PortableGuidCore $Observation.NextGuid) -cne $Observation.NextGuid) {return $false}
        } else {return $false}
        return $true
    } catch {return $false}
}

function New-SceneExecutionPlanCore {
    param($Record,$Observation,[datetime]$NowUtc)
    $scene=ConvertTo-SceneRecordCore $Record
    $recordToken=Get-SceneExecutionRecordTokenCore $scene
    if (-not (Test-SceneExecutionObservationCore $Observation $NowUtc) -or
        $Observation.RecordToken -cne $recordToken) {throw 'SceneExecutionObservationInvalid'}
    # Serialize the immutable consent payload, not a mutable record or observation.
    # No timestamp or observation token alone constitutes user consent.
    $default=if($scene.defaultIntent -ceq 'KeepUnchanged'){$Observation.DefaultGuid}else{$scene.defaultTarget}
    return (ConvertTo-Json -Compress -Depth 8 -InputObject ([ordered]@{
        Record=$scene;RecordToken=$recordToken;LibraryToken=$Observation.LibraryToken
        MetadataToken=$Observation.MetadataToken;InventoryToken=$Observation.InventoryToken
        OrderToken=$Observation.OrderToken;WriterToken=$Observation.WriterToken;OriginToken=$Observation.OriginToken
        StorageToken=$Observation.StorageToken
        BeforeDefaultKind=$Observation.DefaultKind;BeforeDefaultGuid=$Observation.DefaultGuid
        BeforeNextKind=$Observation.NextKind;BeforeNextGuid=$Observation.NextGuid
        IntendedDefaultGuid=$default
    }))
}

function Test-SceneExecutionPlanObservationCore {
    param($Plan,$Observation,[datetime]$NowUtc,[datetime]$NotBeforeUtc,[switch]$OriginalState)
    if (-not (Test-SceneExecutionObservationCore $Observation $NowUtc $NotBeforeUtc)) {return $false}
    foreach($key in @('RecordToken','LibraryToken','MetadataToken','InventoryToken','OrderToken','StorageToken')){
        if ($Observation.$key -cne $Plan.$key) {return $false}
    }
    if ($OriginalState) {
        return ($Observation.WriterToken -ceq $Plan.WriterToken -and $Observation.OriginToken -ceq $Plan.OriginToken -and
            $Observation.DefaultKind -ceq $Plan.BeforeDefaultKind -and [string]$Observation.DefaultGuid -ceq [string]$Plan.BeforeDefaultGuid -and
            $Observation.NextKind -ceq $Plan.BeforeNextKind -and [string]$Observation.NextGuid -ceq [string]$Plan.BeforeNextGuid)
    }
    $expectedKind=if($Plan.IntendedDefaultGuid){'Value'}else{'None'}
    return ($Observation.DefaultKind -ceq $expectedKind -and [string]$Observation.DefaultGuid -ceq [string]$Plan.IntendedDefaultGuid)
}

function New-SceneExecutionAttemptCore {
    param([string]$PlanJson,[string]$AttemptId,[string]$PhaseId,[datetime]$NowUtc)
    if (-not (Test-SceneExecutionIdCore $AttemptId) -or -not (Test-SceneExecutionIdCore $PhaseId) -or $AttemptId -ceq $PhaseId) {throw 'SceneExecutionIdentityInvalid'}
    $plan=(Read-BoundedPreferencesJsonCore $PlanJson).Value
    if ((Get-SceneExecutionRecordTokenCore $plan.Record) -cne $plan.RecordToken) {throw 'SceneExecutionPlanInvalid'}
    return [pscustomobject][ordered]@{
        Id=$AttemptId;PhaseId=$PhaseId;PlanJson=$PlanJson;Stage='Confirm';StageUtc=$NowUtc.ToUniversalTime()
        Consent=$false;CancelRequested=$false;Outcome='';DefaultEffect='NotStarted';NextEffect='NotStarted';PowerEffect='NotStarted'
        ExpectedNextGuid=$plan.BeforeNextGuid;ExpectedNextKind=$plan.BeforeNextKind
        WriterToken=$plan.WriterToken;OriginToken=$plan.OriginToken
    }
}

function Set-SceneExecutionStageCore {
    param($State,[string]$Stage,[string]$PhaseId,[datetime]$NowUtc)
    if (-not (Test-SceneExecutionIdCore $PhaseId) -or $PhaseId -ceq $State.PhaseId -or $PhaseId -ceq $State.Id) {throw 'SceneExecutionPhaseInvalid'}
    $State.Stage=$Stage;$State.PhaseId=$PhaseId;$State.StageUtc=$NowUtc.ToUniversalTime()
}

function Set-SceneExecutionTerminalCore {
    param($State,[string]$Outcome)
    $State.Stage='Terminal';$State.Outcome=$Outcome
    # A terminal attempt cannot be revived by later callbacks or reused consent.
    $State.Consent=$false
}

function Resolve-SceneExecutionTransitionCore {
    param($State,$Event,[string]$NextPhaseId,[datetime]$NowUtc)
    # Copy only scalar state; immutable plan JSON is never replaced by an event.
    $copy=[ordered]@{}
    foreach($key in @('Id','PhaseId','PlanJson','Stage','StageUtc','Consent','CancelRequested','Outcome','DefaultEffect','NextEffect','PowerEffect','ExpectedNextGuid','ExpectedNextKind','WriterToken','OriginToken')){
        $copy[$key]=$State.$key
    }
    $next=[pscustomobject]$copy
    if ($next.Stage -ceq 'Terminal' -or -not $Event -or $Event.AttemptId -cne $next.Id -or $Event.PhaseId -cne $next.PhaseId) {return $next}
    try {
        $plan=(Read-BoundedPreferencesJsonCore $next.PlanJson).Value
        $age=($NowUtc.ToUniversalTime()-([datetime]$next.StageUtc).ToUniversalTime()).TotalSeconds
        # Cancel is always safe while a prepared plan is awaiting a decision,
        # even after that plan has expired. Affirmative consent still requires
        # a fresh bounded plan; the controller renews expired preparation.
        if ($next.Stage -ceq 'Confirm' -and $Event.Kind -ceq 'Cancel') {
            Set-SceneExecutionTerminalCore $next 'Cancelled';return $next
        }
        $limit=switch -CaseSensitive ($next.Stage){
            'Confirm' {30}; 'DefaultWrite' {75}; 'NextWrite' {75}; 'Dispatch' {30}
            'Revalidate' {45}; 'AfterDefault' {45}; 'AfterNext' {45}; 'FinalRead' {45}
            default {0}
        }
        if ($limit -eq 0 -or $age -lt 0 -or $age -ge $limit -or $Event.Kind -ceq 'Timeout') {
            Set-SceneExecutionTerminalCore $next 'Timeout';return $next
        }
        if ($Event.Kind -ceq 'Cancel') {
            if ($next.Stage -cin @('DefaultWrite','NextWrite','AfterDefault','AfterNext')) {$next.CancelRequested=$true}
            elseif ($next.Stage -cne 'Dispatch') {Set-SceneExecutionTerminalCore $next 'Cancelled'}
            # A dispatched power request cannot be reversed by closing a dialog.
            return $next
        }
        if ($Event.Kind -ceq 'Failure') {Set-SceneExecutionTerminalCore $next 'Failed';return $next}
        if ($next.Stage -ceq 'Confirm') {
            if ($Event.Kind -cne 'Consent' -or $Event.Accepted -isnot [bool] -or -not $Event.Accepted -or $Event.PlanJson -cne $next.PlanJson) {
                Set-SceneExecutionTerminalCore $next 'ConsentRejected';return $next
            }
            $next.Consent=$true
            Set-SceneExecutionStageCore $next 'Revalidate' $NextPhaseId $NowUtc
            return $next
        }
        if ($next.Consent -isnot [bool] -or -not $next.Consent) {Set-SceneExecutionTerminalCore $next 'ConsentRejected';return $next}
        if ($next.Stage -ceq 'DefaultWrite') {
            # A result with a verified persisted default but an unverified next
            # target is partial; it never authorizes the following writer.
            if ($Event.Kind -cne 'DefaultResult') {Set-SceneExecutionTerminalCore $next 'UnexpectedResult';return $next}
            if ($Event.DefaultVerified -is [bool] -and $Event.DefaultVerified -and
                [string]$Event.DefaultGuid -ceq [string]$plan.IntendedDefaultGuid) {$next.DefaultEffect='Verified'}
            if ($Event.Success -isnot [bool] -or -not $Event.Success -or $next.DefaultEffect -cne 'Verified' -or
                $Event.NextVerified -isnot [bool] -or -not $Event.NextVerified) {
                Set-SceneExecutionTerminalCore $next 'DefaultFailed';return $next
            }
            if ($Event.NextGuid) {$next.ExpectedNextGuid=ConvertTo-PortableGuidCore $Event.NextGuid;$next.ExpectedNextKind='Value'}
            else {$next.ExpectedNextGuid=$null;$next.ExpectedNextKind='FirmwareOrder'}
            Set-SceneExecutionStageCore $next 'AfterDefault' $NextPhaseId $NowUtc
            return $next
        }
        if ($next.Stage -ceq 'NextWrite') {
            if ($Event.Kind -cne 'NextResult' -or $Event.Success -isnot [bool] -or -not $Event.Success -or
                $Event.NextVerified -isnot [bool] -or -not $Event.NextVerified -or [string]$Event.NextGuid -cne [string]$plan.Record.nextTarget) {
                Set-SceneExecutionTerminalCore $next 'NextFailed';return $next
            }
            $next.NextEffect='Verified';$next.ExpectedNextGuid=$plan.Record.nextTarget;$next.ExpectedNextKind='Value'
            Set-SceneExecutionStageCore $next 'AfterNext' $NextPhaseId $NowUtc
            return $next
        }
        if ($next.Stage -ceq 'Dispatch') {
            if ($Event.Kind -cne 'PowerResult' -or $Event.Accepted -isnot [bool]) {
                Set-SceneExecutionTerminalCore $next 'PowerUnknown';return $next
            }
            if ($Event.Accepted) {$next.PowerEffect='Requested';Set-SceneExecutionTerminalCore $next 'PowerRequested'}
            else {Set-SceneExecutionTerminalCore $next 'PowerUnknown'}
            return $next
        }
        if ($Event.Kind -cne 'Observation') {Set-SceneExecutionTerminalCore $next 'UnexpectedResult';return $next}
        $observation=$Event.Observation
        $original=$next.Stage -ceq 'Revalidate'
        if (-not (Test-SceneExecutionPlanObservationCore $plan $observation $NowUtc ([datetime]$next.StageUtc) -OriginalState:$original)) {
            Set-SceneExecutionTerminalCore $next 'EvidenceChanged';return $next
        }
        if ($observation.NextKind -cne $next.ExpectedNextKind -or [string]$observation.NextGuid -cne [string]$next.ExpectedNextGuid) {
            Set-SceneExecutionTerminalCore $next 'NextMismatch';return $next
        }
        if ($next.Stage -cin @('AfterDefault','AfterNext')) {
            # The coordinator checks actual task-writer deltas against the one
            # explicitly authorized owner; never trust a worker success alone.
            if ($Event.OwnWriterVerified -isnot [bool] -or -not $Event.OwnWriterVerified) {
                Set-SceneExecutionTerminalCore $next 'WriterChanged';return $next
            }
            $next.WriterToken=$observation.WriterToken;$next.OriginToken=$observation.OriginToken
        } elseif ($observation.WriterToken -cne $next.WriterToken -or $observation.OriginToken -cne $next.OriginToken) {
            Set-SceneExecutionTerminalCore $next 'WriterChanged';return $next
        }
        if ($next.CancelRequested) {Set-SceneExecutionTerminalCore $next 'Cancelled';return $next}
        switch -CaseSensitive ($next.Stage) {
            'Revalidate' {
                if ($plan.Record.defaultIntent -ceq 'SetTarget' -and [string]$plan.BeforeDefaultGuid -cne [string]$plan.IntendedDefaultGuid) {
                    # Mark possible effect BEFORE handing off to the writer.
                    $next.DefaultEffect='Unknown';$next.NextEffect='Unknown'
                    Set-SceneExecutionStageCore $next 'DefaultWrite' $NextPhaseId $NowUtc
                } else {
                    $next.DefaultEffect='Unchanged';$next.NextEffect='Unknown'
                    Set-SceneExecutionStageCore $next 'NextWrite' $NextPhaseId $NowUtc
                }
            }
            'AfterDefault' {
                $next.NextEffect='Unknown'
                Set-SceneExecutionStageCore $next 'NextWrite' $NextPhaseId $NowUtc
            }
            'AfterNext' {Set-SceneExecutionStageCore $next 'FinalRead' $NextPhaseId $NowUtc}
            'FinalRead' {
                if ($next.NextEffect -cne 'Verified' -or $next.DefaultEffect -cnotin @('Verified','Unchanged')) {
                    Set-SceneExecutionTerminalCore $next 'EvidenceChanged';break
                }
                $next.PowerEffect='Unknown'
                Set-SceneExecutionStageCore $next 'Dispatch' $NextPhaseId $NowUtc
            }
            default {Set-SceneExecutionTerminalCore $next 'UnexpectedResult'}
        }
    } catch {Set-SceneExecutionTerminalCore $next 'InvalidEvidence'}
    return $next
}

# Task stamps originate only in the existing protected evidence reader.
# An independent invocation of the very same task can still race; this is
# observable-delta validation, not a transaction lock against external writers.
function ConvertFrom-SceneWriterTokenCore {
    param([string]$Token)
    $map=[ordered]@{}
    foreach($part in ($Token -split '\|')){
        if($part -cnotmatch '^(LenovoBootSelector-[A-Za-z0-9-]+):([0-9]+):(-?[0-9]+)$'){throw 'InvalidWriterToken'}
        $name=$Matches[1];$ticks=[int64]$Matches[2];$code=[int64]$Matches[3]
        if($map.Contains($name)){throw 'DuplicateWriterIdentity'}
        $map[$name]=[pscustomobject]@{Ticks=$ticks;Code=$code}
    }
    return $map
}

function Test-SceneExecutionWriterDeltaCore {
    param([string]$Before,[string]$After,[string]$ExpectedTask)
    try{
        $old=ConvertFrom-SceneWriterTokenCore $Before
        $new=ConvertFrom-SceneWriterTokenCore $After
        if($old.Count -ne $new.Count -or -not $old.Contains($ExpectedTask) -or -not $new.Contains($ExpectedTask)){return $false}
        foreach($key in $old.Keys){
            if(-not $new.Contains($key)){return $false}
            if($key -ceq $ExpectedTask){
                if($new[$key].Ticks -le $old[$key].Ticks -or $new[$key].Code -ne 0){return $false}
            }elseif($new[$key].Ticks -ne $old[$key].Ticks -or $new[$key].Code -ne $old[$key].Code){return $false}
        }
        return $true
    }catch{return $false}
}

# A failed writer is never promoted to success by this check. It may permit a
# NEW attempt for the same explicit intent, after the protected reader proved
# all installed tasks idle and supplied fresh observations. No foreign writer
# delta, changed target identity, or KeepUnchanged default drift is accepted.
function New-SceneExecutionRepairPlanCore {
    param($State,$Observation,[string]$ExpectedTask,[datetime]$NowUtc,[datetime]$NotBeforeUtc)
    if(-not $State -or $State.Stage -cne 'Terminal' -or $State.Outcome -cnotin @('DefaultFailed','NextFailed') -or
        $State.CancelRequested -or $State.PowerEffect -cne 'NotStarted' -or
        -not (Test-SceneExecutionObservationCore $Observation $NowUtc $NotBeforeUtc)){throw 'SceneRepairEvidenceInvalid'}
    $plan=(Read-BoundedPreferencesJsonCore $State.PlanJson).Value
    foreach($key in @('RecordToken','LibraryToken','MetadataToken','InventoryToken','OrderToken','StorageToken')){
        if($Observation.$key -cne $plan.$key){throw 'SceneRepairIdentityChanged'}
    }
    $old=ConvertFrom-SceneWriterTokenCore $State.WriterToken
    $new=ConvertFrom-SceneWriterTokenCore $Observation.WriterToken
    if($old.Count -ne $new.Count -or -not $old.Contains($ExpectedTask) -or -not $new.Contains($ExpectedTask)){throw 'SceneRepairWriterChanged'}
    $advanced=$false
    foreach($key in $old.Keys){
        if(-not $new.Contains($key)){throw 'SceneRepairWriterChanged'}
        if($key -ceq $ExpectedTask -and $new[$key].Ticks -gt $old[$key].Ticks){$advanced=$true;continue}
        if($new[$key].Ticks -ne $old[$key].Ticks -or $new[$key].Code -ne $old[$key].Code){throw 'SceneRepairWriterChanged'}
    }
    $intendedKind=if($plan.IntendedDefaultGuid){'Value'}else{'None'}
    $defaultIntended=($Observation.DefaultKind -ceq $intendedKind -and [string]$Observation.DefaultGuid -ceq [string]$plan.IntendedDefaultGuid)
    $defaultBefore=($Observation.DefaultKind -ceq $plan.BeforeDefaultKind -and [string]$Observation.DefaultGuid -ceq [string]$plan.BeforeDefaultGuid)
    $nextBefore=($Observation.NextKind -ceq $State.ExpectedNextKind -and [string]$Observation.NextGuid -ceq [string]$State.ExpectedNextGuid)
    if($State.Outcome -ceq 'DefaultFailed'){
        if($plan.Record.defaultIntent -cne 'SetTarget' -or
            ($State.DefaultEffect -ceq 'Verified' -and -not $defaultIntended) -or
            (-not $defaultBefore -and -not $defaultIntended)){throw 'SceneRepairDefaultChanged'}
        # The existing default owner may synchronize or clear BootNext.
        $nextInScope=($nextBefore -or $Observation.NextKind -ceq 'FirmwareOrder' -or
            ($Observation.NextKind -ceq 'Value' -and $Observation.NextGuid -ceq $plan.IntendedDefaultGuid))
        if(-not $advanced -and -not $defaultBefore){throw 'SceneRepairWriterChanged'}
    }else{
        if(-not $defaultIntended){throw 'SceneRepairDefaultChanged'}
        $nextInScope=($nextBefore -or ($Observation.NextKind -ceq 'Value' -and $Observation.NextGuid -ceq $plan.Record.nextTarget))
    }
    if(-not $nextInScope -or (-not $advanced -and (-not $nextBefore -or $Observation.OriginToken -cne $State.OriginToken))){
        throw 'SceneRepairWriterChanged'
    }
    return (New-SceneExecutionPlanCore $plan.Record $Observation $NowUtc)
}

function Get-SceneExecutionStorageTokenCore {
    param($Storage,[bool]$Required)
    if(-not $Required){return 'not-required'}
    if(-not $Storage -or $Storage.UsbResolution -cne 'Candidate' -or
        @($Storage.UsbBootCandidates).Count -ne 1 -or @($Storage.UsbDisks).Count -lt 1){throw 'SceneUsbEvidenceUnavailable'}
    $disk=$Storage.UsbBootCandidates[0]
    if($disk.BusType -ine 'USB' -or $disk.IsBootCandidate -isnot [bool] -or -not $disk.IsBootCandidate -or
        (-not $disk.SerialNumber -and -not $disk.Path)){throw 'SceneUsbIdentityUnknown'}
    # Identity of the observed candidate only; this does not map a physical
    # device to the generic firmware entry. Never export this token.
    return (ConvertTo-Json -Compress -InputObject ([ordered]@{
        number=[string]$disk.Number;model=[string]$disk.Model;serial=[string]$disk.SerialNumber
        path=[string]$disk.Path;partition=[string]$disk.PartitionStyle
        efi=[bool]$disk.HasEfiSystemPartition;fat=[bool]$disk.HasActiveFatPartition
    }))
}

function New-SceneExecutionJournalCore {
    param($State,[string]$Action,[datetime]$NowUtc)
    if($Action -cnotin @('Restart','Shutdown')){throw 'InvalidSceneJournalAction'}
    $record=[ordered]@{
        schemaVersion=1;attemptId=[string]$State.Id;stage=[string]$State.Stage
        outcome=[string]$State.Outcome;defaultEffect=[string]$State.DefaultEffect
        nextEffect=[string]$State.NextEffect;powerEffect=[string]$State.PowerEffect
        powerAction=$Action;updatedUtc=$NowUtc.ToUniversalTime().ToString('o',[Globalization.CultureInfo]::InvariantCulture)
        acknowledged=$false
    }
    $json=ConvertTo-Json -Compress -InputObject $record
    [void](ConvertFrom-SceneExecutionJournalCore $json)
    return $json
}

function ConvertFrom-SceneExecutionJournalCore {
    param([string]$Text)
    $record=(Read-BoundedPreferencesJsonCore $Text).Value
    Assert-PortableKeysCore $record @('schemaVersion','attemptId','stage','outcome','defaultEffect','nextEffect','powerEffect','powerAction','updatedUtc','acknowledged')
    if($record.schemaVersion -isnot [int] -or $record.schemaVersion -ne 1 -or
        -not (Test-SceneExecutionIdCore $record.attemptId) -or
        $record.stage -cnotin @('Confirm','Revalidate','DefaultWrite','AfterDefault','NextWrite','AfterNext','FinalRead','Dispatch','Terminal') -or
        $record.outcome -isnot [string] -or $record.outcome -cnotin @('','Timeout','Cancelled','Failed','ConsentRejected','UnexpectedResult','DefaultFailed','NextFailed','PowerUnknown','PowerRequested','EvidenceChanged','NextMismatch','WriterChanged','InvalidEvidence','Interrupted') -or
        $record.defaultEffect -cnotin @('NotStarted','Unchanged','Unknown','Verified') -or
        $record.nextEffect -cnotin @('NotStarted','Unknown','Verified') -or
        $record.powerEffect -cnotin @('NotStarted','Unknown','Requested') -or
        $record.powerAction -cnotin @('Restart','Shutdown') -or $record.acknowledged -isnot [bool] -or
        $record.updatedUtc -isnot [string]){throw 'InvalidSceneJournal'}
    [void][datetime]::ParseExact($record.updatedUtc,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind)
    if(($record.stage -ceq 'Terminal') -ne [bool]$record.outcome){throw 'InvalidSceneJournalTerminal'}
    return $record
}

function Test-SceneExecutionRecoveryRequiredCore {
    param($Record)
    if(-not $Record -or $Record.acknowledged -eq $true){return $false}
    # A coherent accepted power request is completed historical evidence, not
    # proof of the subsequent boot. Only incomplete/uncertain effects need
    # reconciliation before a later scene writes a new journal.
    if($Record.stage -ceq 'Terminal' -and $Record.outcome -ceq 'PowerRequested' -and
        $Record.defaultEffect -cin @('Unchanged','Verified') -and $Record.nextEffect -ceq 'Verified' -and
        $Record.powerEffect -ceq 'Requested'){return $false}
    return ($Record.stage -cne 'Terminal' -or $Record.defaultEffect -cin @('Unknown','Verified') -or
        $Record.nextEffect -cin @('Unknown','Verified') -or $Record.powerEffect -cin @('Unknown','Requested'))
}
