# LBS-286 Part 3: read-only planning coordinator. Reuses existing capabilities,
# protected readers, refresh and provenance owners. No mutation or power route.
function Test-SceneInspectionBlocked {
    return [bool]($script:ExitRequested -or $script:RestartVerification -or
        $script:BootNextPendingGuid -or $script:DefaultTargetChangePending -or
        $script:IsManageEntriesMode -or $script:PreferencesUiActive -or
        $script:TaskBrokerInstallInProgress -or $script:TaskBrokerRemoveInProgress -or
        (Test-MaintenanceBusy))
}

function Get-ScenePlanningFacts {
    param([string]$LibraryToken,[switch]$Protected)
    $now=[datetime]::UtcNow
    $facts=[pscustomobject][ordered]@{
        CapabilityState='Unknown';Busy=$false;InspectionBlocked=$false;CanRefresh=$false
        FirmwareVerified=$false;DriftVerified=$false;LastRefresh=[string]$script:SystemStatusLastRefresh
        ReadinessUtc=$script:SystemStatusReadinessObservedUtc;EntriesUtc=$script:SystemStatusEntriesObservedUtc
        ManagerUtc=$script:SystemStatusManagerObservedUtc;DefaultUtc=$script:SystemStatusDefaultObservedUtc
        DefaultVerified=$false;DefaultEvidence=[string]$script:SystemStatusDefaultEvidence
        CurrentDefaultGuid=$script:DefaultGuid;NextVerified=$false;CurrentNextGuid=$script:SelectedGuid
        Entries=@();AllowedGuids=@();StorageUtc=$null;UsbResolution='Unavailable';UsbCandidateCount=0;UsbDiskCount=0
        SnapshotKind=$(if($Protected){'Protected'}else{'Cached'});WriterVerified=$false
        EvidenceToken='';LibraryToken=$LibraryToken
    }
    try {
        $facts.InspectionBlocked=Test-SceneInspectionBlocked
        $facts.Busy=[bool]($facts.InspectionBlocked -or ($script:BackgroundRefreshState -and
            ((Test-BackgroundRefreshActive -State $script:BackgroundRefreshState) -or $script:BackgroundRefreshState.PendingRequest)))
        # No readiness probe on ordinary dashboard rendering or navigation.
        $caps=if ($Protected) {Get-CurrentSystemFunctionsCapabilities} else {$script:SystemStatusCapabilities}
        if ($caps) {$facts.CapabilityState=[string]$caps.State}
        $facts.CanRefresh=[bool]($caps -and $caps.CanRefresh -eq $true -and -not $facts.Busy)
        if ($facts.Busy -or $facts.CapabilityState -cne 'Ready') { return $facts }
        $meta=$script:TaskBrokerMetadata
        if (-not $meta -or -not $caps.MetadataCompatible) { return $facts }
        $facts.AllowedGuids=@($meta.targets | ForEach-Object {[string]$_.guid})
        if (-not (Test-SystemStatusObservationMatch $script:ManagerCacheText $script:SystemStatusManagerObservedHash) -or
            -not (Test-SystemStatusObservationMatch $script:FirmwareCacheText $script:SystemStatusEntriesObservedHash) -or
            -not (Test-SceneInventoryIdentityCore -Text $script:FirmwareCacheText)) { return $facts }
        $manager=ConvertFrom-RestartFirmwareEvidence -Text $script:ManagerCacheText
        $descriptions=ConvertFrom-FirmwareEntriesText -Text $script:FirmwareCacheText
        if (-not $descriptions.ContainsKey([string]$manager.DisplayOrder[0])) { return $facts }
        if ([string]$manager.SelectedGuid -cne [string]$script:SelectedGuid) { return $facts }
        # The existing BootService inventory determines manual target eligibility.
        # Every projected entry must be supported by this exact observed inventory.
        $projected=@(foreach($entry in @($script:CurrentEntries)){
            $guid=[string]$entry.Guid
            if (-not $guid -or -not $descriptions.ContainsKey($guid)) { throw 'Scene inventory projection not backed by firmware evidence.' }
            [pscustomobject]@{Guid=$guid;RawDescription=[string]$descriptions[$guid]}
        })
        $facts.Entries=$projected
        $facts.FirmwareVerified=$true
        $facts.NextVerified=[bool]($script:NextBootFirmwareReadVerified -and
            $script:SystemStatusNextObservedUtc -and $script:SystemStatusNextObservedUtc -eq $script:SystemStatusManagerObservedUtc)
        $facts.DefaultVerified=[bool](-not $script:DefaultTargetReadUncertain -and $script:SystemStatusDefaultObservedUtc)
        $facts.DriftVerified=[bool]($script:BootTargetDriftState -and $script:BootTargetDriftState.Evaluated -and
            -not $script:BootTargetDriftState.HasDrift -and -not $script:SystemStatusDriftFailed -and
            (Test-SceneObservationAgeCore $script:BootTargetDriftState.CheckedUtc $now))
        if ($script:SceneStorageObservation -and $script:StorageContext -and
            [object]::ReferenceEquals($script:SceneStorageObservation.Context,$script:StorageContext)) {
            $facts.StorageUtc=$script:SceneStorageObservation.ObservedUtc
            $facts.UsbResolution=[string]$script:StorageContext.UsbResolution
            $facts.UsbCandidateCount=@($script:StorageContext.UsbBootCandidates).Count
            $facts.UsbDiskCount=@($script:StorageContext.UsbDisks).Count
        }
        $writerToken=''
        if ($Protected -and $facts.DriftVerified -and $facts.NextVerified -and
            (Test-SceneObservationAgeCore $facts.ReadinessUtc $now) -and
            (Test-SceneObservationAgeCore $facts.EntriesUtc $now) -and
            (Test-SceneObservationAgeCore $facts.ManagerUtc $now)) {
            # Reuse admission blockers and protected writer/snapshot observations.
            # A normal refresh may be requested after the preview is closed.
            if (Get-RestartAdmissionBlocker) { $facts.Busy=$true;$facts.CanRefresh=$false;return $facts }
            try {
                $proof=Read-SceneProtectedPlanningObservation -ManagerHash $script:SystemStatusManagerObservedHash -EntriesHash $script:SystemStatusEntriesObservedHash
                $facts.WriterVerified=$true
                $facts.DefaultEvidence=$proof.DefaultKind;$facts.DefaultUtc=$proof.DefaultUtc
                $facts.CurrentDefaultGuid=$proof.DefaultGuid;$facts.DefaultVerified=[bool]$proof.DefaultUtc
                $facts.AllowedGuids=@($proof.AllowedGuids)
                $writerToken=[string]$proof.WriterToken
                if (Test-SceneInspectionBlocked) {$facts.Busy=$true;$facts.CanRefresh=$false;return $facts}
            } catch {
                $facts.WriterVerified=$false
                Write-Verbose 'Protected scene planning observation was unavailable.'
            }
        }
        $facts.EvidenceToken=ConvertTo-Json -Compress -Depth 6 -InputObject ([ordered]@{
            manager=$script:SystemStatusManagerObservedHash;entries=$script:SystemStatusEntriesObservedHash
            managerUtc=$facts.ManagerUtc;entriesUtc=$facts.EntriesUtc;readyUtc=$facts.ReadinessUtc
            defaultUtc=$facts.DefaultUtc;storageUtc=$facts.StorageUtc;usb=$facts.UsbResolution
            usbCandidates=$facts.UsbCandidateCount;usbDisks=$facts.UsbDiskCount
            allowed=@($facts.AllowedGuids | Sort-Object);writer=$writerToken
        })
    } catch {
        $facts.FirmwareVerified=$false
        Write-Verbose 'Scene planning evidence could not be reconciled.'
    }
    return $facts
}

function Get-SceneReadinessPreviewPlan {
    param([string]$Path,$Context,[string]$Id)
    $record=$null
    $facts=$null
    $changed=$false
    try {
        $record=Get-SceneByIdCore -Scenes $Context.Scenes -Id $Id
        $current=Get-SceneLibraryContext -Path $Path
        if ($current.Status -cne 'Loaded' -or $current.Token -cne $Context.Token) {$changed=$true}
        else {
            $record=Get-SceneByIdCore -Scenes $current.Scenes -Id $Id
            $facts=Get-ScenePlanningFacts -LibraryToken $current.Token -Protected
            $after=Get-SceneLibraryContext -Path $Path
            if ($after.Status -cne 'Loaded' -or $after.Token -cne $current.Token) {$changed=$true}
        }
    } catch { $changed=$true }
    if ($changed) {
        $plan=New-SceneReadinessPlanCore -Record $record -Facts $null
        $plan.Readiness='Invalid';$plan.Reason='LibraryChanged';$plan.SnapshotKind='Protected'
    } else { $plan=New-SceneReadinessPlanCore -Record $record -Facts $facts }
    # Correlation is per inspection; never include name, scene ID, target GUID,
    # raw firmware evidence, local file path or reusable authorization material.
    $requestId=[guid]::NewGuid().ToString('N')
    Write-RuntimeDiagnosticEvent -Event 'SCENE_READINESS' -Stage 'preview' -Success $true -Data (New-RuntimeDiagnosticData @{
        requestId=$requestId;readiness=$plan.Readiness;reason=$plan.Reason;kind=$plan.SnapshotKind;powerAction=$plan.PowerAction
    })
    return [pscustomobject]@{Plan=$plan;CanRefresh=[bool](-not $changed -and $facts -and $facts.CanRefresh)}
}
