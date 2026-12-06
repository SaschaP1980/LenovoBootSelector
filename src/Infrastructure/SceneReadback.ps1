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
        AllowedGuids=@($live.targets | ForEach-Object {[string]$_.guid})
    }
}
