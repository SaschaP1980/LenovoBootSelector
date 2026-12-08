# Existing firmware parsing owns description resolution. Detect duplicate
# GUID records before consuming its intentionally keyed description map.
function Test-SceneInventoryIdentityCore {
    param([AllowEmptyString()][string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return $false }
    $seen=@{}
    foreach ($line in ($Text -split '\r?\n')) {
        if ($line -match '^\s*(identifier|Bezeichner)\s+') {
            $guid=Parse-GuidFromLine $line
            if (-not $guid -or $seen.ContainsKey($guid)) { return $false }
            $seen[$guid]=$true
        }
    }
    return ($seen.Count -gt 0)
}

# LBS-286 Part 3: pure snapshot planning, never an execution or authorization route.
# The caller owns protected observations. A ready snapshot is not consent.
function Test-SceneObservationAgeCore {
    param($ObservedUtc,[datetime]$NowUtc,[int]$MaximumSeconds=30)
    if ($null -eq $ObservedUtc) { return $false }
    try {
        $observed=if ($ObservedUtc -is [datetime]) { $ObservedUtc.ToUniversalTime() } else { [datetime]::Parse([string]$ObservedUtc,[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind).ToUniversalTime() }
        $age=($NowUtc.ToUniversalTime()-$observed).TotalSeconds
        return ($age -ge 0 -and $age -le $MaximumSeconds)
    } catch { return $false }
}

function Resolve-SceneReadinessTargetCore {
    param([string]$Guid,$Facts,[datetime]$NowUtc)
    $resolved=Resolve-SceneTargetCore -Entries @($Facts.Entries) -Guid $Guid
    if ($resolved.Status -ceq 'Missing') { return 'TargetMissing' }
    if ($resolved.Status -cne 'Present') { return 'TargetAmbiguous' }
    $allowed=@($Facts.AllowedGuids | Where-Object { [string]$_ -ieq $Guid })
    if ($allowed.Count -ne 1) { return $(if ($allowed.Count -eq 0) {'TargetUnauthorized'} else {'TargetAmbiguous'}) }
    # The generic USB firmware entry is not a physical disk identifier.
    # Reuse the canonical storage candidate classification; additional nonboot
    # USB disks do not invalidate one candidate. Never claim physical mapping.
    if ([string]$resolved.Entry.RawDescription -ceq 'USB HDD') {
        if (-not (Test-SceneObservationAgeCore $Facts.StorageUtc $NowUtc)) { return 'StorageUnknown' }
        if ($Facts.UsbResolution -cin @('None','Medium')) { return 'UsbUnavailable' }
        if ($Facts.UsbResolution -cne 'Candidate' -or $Facts.UsbCandidateCount -ne 1 -or $Facts.UsbDiskCount -lt 1) { return 'StorageUnknown' }
    } elseif ([string]$resolved.Entry.RawDescription -cin @('USB FDD','USB CD')) {
        return 'StorageUnknown'
    }
    return 'Ready'
}

function New-SceneReadinessPlanCore {
    param($Record,$Facts,[datetime]$NowUtc=[datetime]::UtcNow)
    # Copy canonical record values; never return mutable source record/entry references.
    $plan=[pscustomobject][ordered]@{
        Readiness='Unknown';Reason='EvidenceUnknown';SceneId='';Name='';DefaultIntent=''
        IntendedDefaultGuid=$null;NextGuid=$null;PowerAction=''
        CurrentDefaultKind='Unknown';CurrentDefaultGuid=$null
        CurrentNextKind='Unknown';CurrentNextGuid=$null
        ObservedUtc=$null;EvaluatedUtc=$NowUtc.ToUniversalTime();SnapshotKind='Cached';SnapshotToken=''
    }
    try { $scene=ConvertTo-SceneRecordCore $Record } catch {
        $plan.Readiness='Invalid';$plan.Reason='InvalidScene';return $plan
    }
    $plan.SceneId=[string]$scene.id;$plan.Name=[string]$scene.name
    $plan.DefaultIntent=[string]$scene.defaultIntent;$plan.IntendedDefaultGuid=$scene.defaultTarget
    $plan.NextGuid=[string]$scene.nextTarget;$plan.PowerAction=[string]$scene.powerAction
    if (-not $Facts) { return $plan }
    if ($Facts.SnapshotKind -ceq 'Protected') { $plan.SnapshotKind='Protected' }
    if ($Facts.Busy -eq $true -or $Facts.CapabilityState -cin @('Busy','Checking')) {
        $plan.Readiness='Checking';$plan.Reason='Busy';return $plan
    }
    if ($Facts.CapabilityState -cin @('SetupRequired','RepairRequired','ReinitializeRequired')) {
        $plan.Readiness='Unavailable';$plan.Reason='SystemUnavailable';return $plan
    }
    if ($Facts.CapabilityState -cne 'Ready' -or $Facts.FirmwareVerified -isnot [bool] -or -not $Facts.FirmwareVerified -or
        $Facts.DriftVerified -isnot [bool] -or -not $Facts.DriftVerified -or $Facts.LastRefresh -ceq 'error') { return $plan }
    foreach ($time in @($Facts.ReadinessUtc,$Facts.EntriesUtc,$Facts.ManagerUtc)) {
        if (-not (Test-SceneObservationAgeCore $time $NowUtc)) { $plan.Reason='StaleEvidence';return $plan }
    }
    if ($plan.SnapshotKind -ceq 'Protected' -and ($Facts.WriterVerified -isnot [bool] -or -not $Facts.WriterVerified)) {
        $plan.Reason='WriterUnknown';return $plan
    }
    $plan.ObservedUtc=$Facts.ManagerUtc
    if ($Facts.DefaultVerified -is [bool] -and $Facts.DefaultVerified -and (Test-SceneObservationAgeCore $Facts.DefaultUtc $NowUtc)) {
        if ($Facts.DefaultEvidence -ceq 'none' -and -not $Facts.CurrentDefaultGuid) { $plan.CurrentDefaultKind='None' }
        elseif ($Facts.DefaultEvidence -ceq 'configured' -and $Facts.CurrentDefaultGuid) {
            $current=@($Facts.Entries | Where-Object { [string]$_.Guid -ieq [string]$Facts.CurrentDefaultGuid })
            $allowed=@($Facts.AllowedGuids | Where-Object { [string]$_ -ieq [string]$Facts.CurrentDefaultGuid })
            if ($current.Count -eq 1 -and $allowed.Count -eq 1) {
                $plan.CurrentDefaultKind='Value';$plan.CurrentDefaultGuid=[string]$Facts.CurrentDefaultGuid
            }
        }
    }
    if ($Facts.NextVerified -is [bool] -and $Facts.NextVerified) {
        if (-not $Facts.CurrentNextGuid) { $plan.CurrentNextKind='FirmwareOrder' }
        else {
            $current=@($Facts.Entries | Where-Object { [string]$_.Guid -ieq [string]$Facts.CurrentNextGuid })
            $allowed=@($Facts.AllowedGuids | Where-Object { [string]$_ -ieq [string]$Facts.CurrentNextGuid })
            if ($current.Count -eq 1 -and $allowed.Count -eq 1) {
                $plan.CurrentNextKind='Value';$plan.CurrentNextGuid=[string]$Facts.CurrentNextGuid
            }
        }
    }
    if ($plan.CurrentDefaultKind -ceq 'Unknown' -or $plan.CurrentNextKind -ceq 'Unknown') { $plan.Reason='CurrentStateUnknown';return $plan }
    if ($scene.defaultIntent -ceq 'KeepUnchanged') { $plan.IntendedDefaultGuid=$plan.CurrentDefaultGuid }
    $targets=@($scene.nextTarget)
    if ($scene.defaultIntent -ceq 'SetTarget') { $targets+=@($scene.defaultTarget) }
    foreach ($target in $targets) {
        $result=Resolve-SceneReadinessTargetCore -Guid $target -Facts $Facts -NowUtc $NowUtc
        if ($result -cne 'Ready') {
            $plan.Reason=$result
            if ($result -cin @('TargetMissing','TargetUnauthorized','UsbUnavailable')) { $plan.Readiness='Unavailable' }
            return $plan
        }
    }
    # Binding for future comparison only. Never reuse this token as admission,
    # consent, or evidence that a boot target will actually boot.
    if (-not $Facts.EvidenceToken -or -not $Facts.LibraryToken) { return $plan }
    $plan.SnapshotToken=ConvertTo-Json -Compress -Depth 6 -InputObject ([ordered]@{
        record=$scene;library=[string]$Facts.LibraryToken;evidence=[string]$Facts.EvidenceToken
        defaultKind=$plan.CurrentDefaultKind;default=$plan.CurrentDefaultGuid
        nextKind=$plan.CurrentNextKind;next=$plan.CurrentNextGuid
    })
    $plan.Readiness='Available';$plan.Reason='Ready'
    return $plan
}


# Presentation only: expose existing storage classification without new IO,
# serials, paths, or an invented per-physical-USB firmware identity.
function Get-SceneTargetDrivePresentationCore {
    param([string]$RawDescription,$StorageContext)
    $value=[pscustomobject]@{Kind='None';Name='';Status='Unknown'}
    if(-not $StorageContext -or $StorageContext.UsbResolution -ceq 'Unavailable'){return $value}
    $disk=$null
    if($RawDescription -ceq 'NVMe0' -and $StorageContext.PSObject.Properties['Disks']){
        # The existing friendly target model knows NVMe0 on this platform
        # only when exactly one NVMe disk is observed.
        $matches=@($StorageContext.Disks|Where-Object {[string]$_.BusType -ceq 'NVMe'})
        if($matches.Count -eq 1){$disk=$matches[0];$value.Kind='Associated'}
        elseif($matches.Count -eq 0){$value.Status='Absent'}
        else{$value.Status='Ambiguous'}
    }elseif($RawDescription -ceq 'USB HDD'){
        # A sole boot candidate is useful context, never a proven physical
        # mapping of the generic firmware entry.
        if($StorageContext.UsbResolution -ceq 'Candidate' -and @($StorageContext.UsbBootCandidates).Count -eq 1){
            $disk=$StorageContext.UsbBootCandidates[0];$value.Kind='UsbContext'
        }elseif($StorageContext.UsbResolution -ceq 'None'){$value.Status='Absent'}
        elseif($StorageContext.UsbResolution -cin @('Ambiguous','Medium','Candidate')){$value.Status='Ambiguous'}
    }
    if($disk){
        $name=([string]$disk.Model).Trim()
        if($name -and $name -notmatch '^(Datentr\u00e4ger|Disk) \d+$' -and $name -notmatch '[\x00-\x1f\x7f]' -and $name.Length -le 512){
            $value.Name=$name;$value.Status='Known'
        }else{$value.Kind='None'}
    }
    return $value
}
