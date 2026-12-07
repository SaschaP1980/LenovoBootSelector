# LBS-286 Part 3: observe existing protected state; never start a task.
# These observations are for a read-only plan, not restart admission evidence.
function Read-SceneProtectedPlanningObservation {
    param([string]$ManagerHash,[string]$EntriesHash)
    $meta=Get-TaskBrokerMetadata
    if (-not $meta -or -not (Test-TaskBrokerMetadataCompatible)) { throw 'Scene planning metadata unavailable.' }
    $metadataText=Read-TaskBrokerTextFile -Path $script:TaskBrokerMetadataPath
    $live=$metadataText | ConvertFrom-Json
    if (-not (Test-TaskBrokerMetadataContract -Metadata $live) -or
        (ConvertTo-Json -Compress -Depth 12 -InputObject $live) -cne (ConvertTo-Json -Compress -Depth 12 -InputObject $meta)) {
        throw 'Scene planning metadata changed.'
    }
    $before=Get-RestartWriterFingerprint
    $manager=Read-TaskBrokerTextFile -Path ([string]$meta.managerFile)
    $entries=Read-TaskBrokerTextFile -Path ([string]$meta.firmwareFile)
    if (-not (Test-SystemStatusObservationMatch $manager $ManagerHash) -or -not (Test-SystemStatusObservationMatch $entries $EntriesHash)) {
        throw 'Scene planning snapshots changed.'
    }
    # Reuse the canonical default reader. It publishes status-only observation
    # fields; restore the caller's existing status snapshot after our reads.
    $previousKind=$script:SystemStatusDefaultEvidence
    $previousUtc=$script:SystemStatusDefaultObservedUtc
    try {
        $default=Get-TaskBrokerDefaultTargetGuid
        $kind=$script:SystemStatusDefaultEvidence
        $observed=$script:SystemStatusDefaultObservedUtc
        $second=Get-TaskBrokerDefaultTargetGuid
        if ([string]$second -cne [string]$default -or $kind -cne $script:SystemStatusDefaultEvidence) {
            throw 'Scene planning default observation changed.'
        }
    } finally {
        $script:SystemStatusDefaultEvidence=$previousKind
        $script:SystemStatusDefaultObservedUtc=$previousUtc
    }
    $after=Get-RestartWriterFingerprint
    if ($before.Fingerprint -cne $after.Fingerprint -or $before.Origin -cne $after.Origin -or
        (Read-TaskBrokerTextFile -Path $script:TaskBrokerMetadataPath) -cne $metadataText -or
        -not (Test-SystemStatusObservationMatch (Read-TaskBrokerTextFile -Path ([string]$meta.managerFile)) $ManagerHash) -or
        -not (Test-SystemStatusObservationMatch (Read-TaskBrokerTextFile -Path ([string]$meta.firmwareFile)) $EntriesHash)) {
        throw 'Scene planning evidence changed during observation.'
    }
    return [pscustomobject]@{
        DefaultGuid=$default;DefaultKind=$kind;DefaultUtc=$observed
        WriterToken=([string]$after.Fingerprint+'|'+[string]$after.Origin)
        WriterFingerprint=[string]$after.Fingerprint;OriginStamp=[string]$after.Origin
        MetadataToken=Get-SystemStatusObservationHash $metadataText
        AllowedGuids=@($live.targets | ForEach-Object {[string]$_.guid})
    }
}

# Only consume the existing attempt-specific protected restart verifier's
# evidence. The coordinator never substitutes its own manager verifier.
function Get-SceneExecutionProtectedObservation {
    param($Record,[string]$LibraryToken,$Evidence,$Result,[datetime]$StartedUtc)
    $scene=ConvertTo-SceneRecordCore $Record
    $proof=Read-SceneProtectedPlanningObservation -ManagerHash $Evidence.ManagerHash -EntriesHash $Evidence.EntriesHash
    if(-not $Result.RestartWriterFingerprint -or $proof.WriterFingerprint -cne [string]$Result.RestartWriterFingerprint -or
        $proof.OriginStamp -cne $Evidence.OriginStamp -or -not $proof.MetadataToken){throw 'SceneWriterObservationChanged'}
    if(-not (Test-SceneInventoryIdentityCore -Text $Evidence.EntriesText)){throw 'SceneInventoryAmbiguous'}
    $descriptions=ConvertFrom-FirmwareEntriesText -Text $Evidence.EntriesText
    $meta=Get-TaskBrokerMetadata
    $drift=Compare-BootTargetDriftCore -InstalledTargets @($meta.targets) -Descriptions $descriptions -DisplayOrder @($Evidence.DisplayOrder)
    if($drift.HasDrift){throw 'SceneInventoryDrift'}
    $entries=@(foreach($guid in @($proof.AllowedGuids)){
        if(-not $descriptions.ContainsKey($guid)){throw 'SceneInventoryIdentityMissing'}
        [pscustomobject]@{Guid=$guid;RawDescription=[string]$descriptions[$guid]}
    })
    $now=[datetime]::UtcNow
    $storage=$Result.StorageContext
    $storageUtc=if($Result.StorageObservedUtc){[datetime]::ParseExact([string]$Result.StorageObservedUtc,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime()}else{$null}
    $facts=[pscustomobject]@{
        Entries=$entries;AllowedGuids=@($proof.AllowedGuids);StorageUtc=$storageUtc
        UsbResolution=[string]$storage.UsbResolution;UsbCandidateCount=@($storage.UsbBootCandidates).Count;UsbDiskCount=@($storage.UsbDisks).Count
    }
    $targets=@($scene.nextTarget)
    if($scene.defaultIntent -ceq 'SetTarget'){$targets+=@($scene.defaultTarget)}
    $requiresStorage=$false
    foreach($target in $targets){
        if((Resolve-SceneReadinessTargetCore -Guid $target -Facts $facts -NowUtc $now) -cne 'Ready' -or
            -not (Get-EntryByGuid $target) -or -not (Get-TaskBrokerTarget -Guid $target)){throw 'SceneTargetUnavailable'}
        if([string]$descriptions[$target] -ceq 'USB HDD'){$requiresStorage=$true}
    }
    if($requiresStorage -and (-not $storageUtc -or $storageUtc -lt $StartedUtc -or $storageUtc -gt $Evidence.ObservedUtc)){throw 'SceneStorageObservationUnbound'}
    $defaultKind=switch -CaseSensitive ($proof.DefaultKind){'configured'{'Value'} 'none'{'None'} default{throw 'SceneDefaultUnknown'}}
    foreach($guid in @($proof.DefaultGuid,$Evidence.Guid)){
        if($guid -and (@($proof.AllowedGuids | Where-Object {$_ -ceq $guid}).Count -ne 1 -or -not $descriptions.ContainsKey($guid))){throw 'SceneCurrentIdentityUnknown'}
    }
    $inventory=[ordered]@{}
    foreach($guid in @($descriptions.Keys | Sort-Object)){$inventory[$guid]=[string]$descriptions[$guid]}
    $observation=[pscustomobject]@{
        Verified=$true;ObservedUtc=$Evidence.ObservedUtc;EntriesUtc=$Evidence.EntriesUtc
        RecordToken=Get-SceneExecutionRecordTokenCore $scene;LibraryToken=$LibraryToken;MetadataToken=$proof.MetadataToken
        InventoryToken=(Get-SystemStatusObservationHash (ConvertTo-Json -Compress -InputObject $inventory))
        OrderToken=(@($Evidence.DisplayOrder) -join '|');WriterToken=$proof.WriterFingerprint;OriginToken=$proof.OriginStamp
        StorageToken=Get-SceneExecutionStorageTokenCore $storage $requiresStorage
        DefaultKind=$defaultKind;DefaultGuid=$proof.DefaultGuid
        NextKind=$(if($Evidence.Guid){'Value'}else{'FirmwareOrder'});NextGuid=$Evidence.Guid
        ManagerHash=$Evidence.ManagerHash;EntriesHash=$Evidence.EntriesHash
    }
    if(-not (Test-SceneExecutionObservationCore $observation ([datetime]::UtcNow) $StartedUtc)){throw 'SceneObservationExpired'}
    return $observation
}

function Test-SceneExecutionProtectedObservationCurrent {
    param($Observation)
    try {
        $proof=Read-SceneProtectedPlanningObservation -ManagerHash $Observation.ManagerHash -EntriesHash $Observation.EntriesHash
        $kind=switch -CaseSensitive ($proof.DefaultKind){'configured'{'Value'} 'none'{'None'} default{'Unknown'}}
        return ($kind -ceq $Observation.DefaultKind -and [string]$proof.DefaultGuid -ceq [string]$Observation.DefaultGuid -and
            $proof.MetadataToken -ceq $Observation.MetadataToken -and $proof.WriterFingerprint -ceq $Observation.WriterToken -and
            $proof.OriginStamp -ceq $Observation.OriginToken -and (Test-SceneExecutionObservationCore $Observation ([datetime]::UtcNow)))
    }catch{return $false}
}
