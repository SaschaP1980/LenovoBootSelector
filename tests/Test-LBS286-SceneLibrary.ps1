#requires -version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($p in @('src\Core\PortablePreferences.ps1','src\Core\SceneLibrary.ps1','src\Core\SceneReadiness.ps1','src\Core\FirmwareParsing.ps1','src\Core\StorageResolution.ps1','src\Infrastructure\TaskBroker.ps1','src\Infrastructure\SceneReadback.ps1','src\Application\SceneReadinessService.ps1','src\Infrastructure\PreferencesFileRepository.ps1','src\Application\SceneLibraryService.ps1')) { . (Join-Path $root $p) }
$script:passed=0
function Assert-Scene([bool]$Value,[string]$Name) {
    if (-not $Value) { throw "FAIL $Name" }
    $script:passed++;Write-Host "PASS $Name"
}
function Reject([scriptblock]$Action) { try { [void](& $Action) } catch { return $true }; return $false }
function Get-FirmwareBootState { throw 'UnexpectedFirmwareRead' }
function Set-BootNextTarget { throw 'UnexpectedFirmwareWrite' }
function Set-DefaultGuid { throw 'UnexpectedDefaultWrite' }
function Restart-Windows { throw 'UnexpectedRestart' }
function Shutdown-Windows { throw 'UnexpectedShutdown' }
# Only unrelated protected owners are fixture-backed. The new readback,
# planning coordinator, firmware parser and local library consumer are real.
function Get-TaskBrokerMetadata { return $script:TaskBrokerMetadata }
function Test-TaskBrokerMetadataCompatible { return $true }
function Test-TaskBrokerMetadataContract { param($Metadata) return ($Metadata.version -ceq 'fixture') }
function Test-MaintenanceBusy { return $false }
function Get-CurrentSystemFunctionsCapabilities { return $script:SystemStatusCapabilities }
function Get-RestartAdmissionBlocker { return [string]$script:FixtureBlocker }
function Get-RestartWriterFingerprint {
    $script:FixtureWriterReads++
    $fingerprint=if($script:FixtureWriterDrift -and $script:FixtureWriterReads%2 -eq 0){'changed'}else{'stable'}
    return [pscustomobject]@{Fingerprint=$fingerprint;Origin='fixture-origin'}
}
function Get-TaskBrokerDefaultTargetGuid {
    $script:FixtureDefaultReads++
    $script:SystemStatusDefaultEvidence='configured'
    $script:SystemStatusDefaultObservedUtc=[datetime]::UtcNow
    if($script:FixtureDefaultDrift -and $script:FixtureDefaultReads%2 -eq 0){return $script:FixtureOtherGuid}
    return $script:FixtureDefaultGuid
}
function New-RuntimeDiagnosticData { param($Values) return $Values }
function Write-RuntimeDiagnosticEvent {
    param($Event,$Stage,$Success,$Data)
    if($Event -ceq 'SCENE_READINESS'){$script:FixtureDiagnostic=$Data}
}
$dir=Join-Path ([IO.Path]::GetTempPath()) ('lbs286-scenes-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    $path=Join-Path $dir 'scenes.json'
    $a='{aaaaaaaa-1111-1111-1111-111111111111}'
    $b='{bbbbbbbb-2222-2222-2222-222222222222}'
    $ctx=Get-SceneLibraryContext $path
    Assert-Scene ($ctx.Status -ceq 'Missing' -and $ctx.Scenes.Count -eq 0 -and -not (Test-Path $path)) 'Genuine missing library is empty without writing'
    $legacy='{"format":"LenovoBootSelector.Scenes","schemaVersion":1,"scenes":[{"id":"12345678-1234-4123-8123-123456789012","name":"Legacy","icon":"none","defaultIntent":"KeepUnchanged","defaultTarget":null,"nextTarget":"{aaaaaaaa-1111-1111-1111-111111111111}","span":1}]}'
    [IO.File]::WriteAllText($path,$legacy)
    $legacyContext=Get-SceneLibraryContext $path
    Assert-Scene ($legacyContext.Status -ceq 'Loaded' -and $legacyContext.Scenes[0].powerAction -ceq 'Restart' -and [IO.File]::ReadAllText($path) -ceq $legacy) 'Legacy scene migrates read-only to restart intent'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy.Replace('"schemaVersion":1','"schemaVersion":2')) }) 'Schema two requires explicit power action'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy.Replace('"span":1','"span":1,"powerAction":"Shutdown"')) }) 'Schema one rejects new fields'
    $legacyRecord=New-LocalSceneRecord -Name 'Legacy' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a -Id $legacyContext.Scenes[0].id -PowerAction Shutdown
    $upgraded=Complete-SceneLibraryChange $path $legacyContext Edit -Id $legacyRecord.id -Record $legacyRecord
    Assert-Scene ($upgraded.Scenes[0].powerAction -ceq 'Shutdown' -and ([IO.File]::ReadAllText($path)|ConvertFrom-Json).schemaVersion -eq 2) 'Authorized edit writes schema two shutdown intent'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ([IO.File]::ReadAllText($path).Replace('"Shutdown"','"shutdown"')) }) 'Unknown or noncanonical power action rejected'
    [IO.File]::Delete($path)
    $ctx=Get-SceneLibraryContext $path
    $one=New-LocalSceneRecord -Name 'Gaming' -Icon 'game' -DefaultIntent KeepUnchanged -NextTarget $a
    $two=New-LocalSceneRecord -Name 'Gaming' -Icon 'work' -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a
    Assert-Scene ($one.id -cne $two.id -and $one.name -ceq $two.name) 'Same-name independent IDs'
    Assert-Scene ($one.powerAction -ceq 'Restart') 'New scene defaults to restart'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a -PowerAction Sleep }) 'Unsupported power action rejected'
    Assert-Scene ($null -eq $one.defaultTarget -and $two.defaultTarget -ceq $b) 'Independent default intents'
    $ctx=Complete-SceneLibraryChange $path $ctx Create -Record $one
    $stale=$ctx
    $ctx=Complete-SceneLibraryChange $path $ctx Create -Record $two
    Assert-Scene ($ctx.Scenes.Count -eq 2 -and $ctx.Scenes[0].id -ceq $one.id -and $ctx.Scenes[1].id -ceq $two.id) 'Create persists order and duplicate names'
    Assert-Scene (Reject { Complete-SceneLibraryChange $path $stale Delete -Id $one.id }) 'Stale library rejected'
    $reloaded=Get-SceneLibraryContext $path
    Assert-Scene ($reloaded.Scenes.Count -eq 2 -and $reloaded.Scenes[1].name -ceq 'Gaming') 'Same-name records survive reload'
    $copy=New-LocalSceneRecord -Name $one.name -Icon $one.icon -DefaultIntent $one.defaultIntent -NextTarget $one.nextTarget
    $ctx=Complete-SceneLibraryChange $path $ctx Duplicate -Id $one.id -Record $copy
    Assert-Scene ($ctx.Scenes.Count -eq 3 -and $ctx.Scenes[1].id -ceq $copy.id -and $copy.id -cne $one.id) 'Duplicate inserts new identity'
    $renamed=New-LocalSceneRecord -Name 'Renamed' -Icon $one.icon -DefaultIntent $one.defaultIntent -NextTarget $b -Id $one.id
    $ctx=Complete-SceneLibraryChange $path $ctx Edit -Id $one.id -Record $renamed
    Assert-Scene ($ctx.Scenes[0].name -ceq 'Renamed' -and $ctx.Scenes[0].id -ceq $one.id -and $ctx.Scenes[1].name -ceq 'Gaming' -and $ctx.Scenes[2].id -ceq $two.id) 'Rename and edit isolate selected identity'
    $ctx=Complete-SceneLibraryChange $path $ctx Delete -Id $copy.id
    Assert-Scene ($ctx.Scenes.Count -eq 2 -and $ctx.Scenes[0].id -ceq $one.id -and $ctx.Scenes[1].id -ceq $two.id) 'Deletion isolates selected identity'
    Assert-Scene (Reject { Complete-SceneLibraryChange $path $ctx Create -Record $two }) 'Duplicate ID rejected'
    Assert-Scene (Reject { Complete-SceneLibraryChange $path $ctx Edit -Id $one.id -Record $two }) 'Edit cannot change ID'
    Assert-Scene (Reject { New-LocalSceneRecord -Name ('x'*41) -Icon none -DefaultIntent KeepUnchanged -NextTarget $a }) 'Name length bounded'
    Assert-Scene (Reject { New-LocalSceneRecord -Name ' ' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a }) 'Blank name rejected'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon none -DefaultIntent KeepUnchanged -DefaultTarget $b -NextTarget $a }) 'Keep unchanged rejects latent default target'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon none -DefaultIntent ClearDefault -NextTarget $a }) 'Clear default excluded'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon none -DefaultIntent SetTarget -NextTarget $a }) 'Set requires exact default target'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon none -DefaultIntent KeepUnchanged -NextTarget 'not-a-guid' }) 'Next target requires exact reference'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon 'external.png' -DefaultIntent KeepUnchanged -NextTarget $a }) 'Only built-in icons'
    $entries=@([pscustomobject]@{Guid=$a;Title='Same';Hidden=$true},[pscustomobject]@{Guid=$b;Title='Same'})
    Assert-Scene ((Resolve-SceneTargetCore $entries $a).Status -ceq 'Present') 'Hidden target remains present'
    Assert-Scene ((Resolve-SceneTargetCore @($entries[1]) $a).Status -ceq 'Missing') 'Same title never remaps missing target'
    Assert-Scene ((Resolve-SceneTargetCore @($entries[0],$entries[0]) $a).Status -ceq 'Ambiguous') 'Ambiguous target not resolved'
    $entries[0].Title='Renamed target'
    Assert-Scene ((Resolve-SceneTargetCore $entries $a).Entry.Title -ceq 'Renamed target') 'Target rename preserves identity'
    $handle=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    try { Assert-Scene (Reject { Complete-SceneLibraryChange $path $ctx Delete -Id $one.id }) 'Locked file rejects mutation' }
    finally {$handle.Dispose()}
    Assert-Scene ((Get-SceneLibraryContext $path).Token -ceq $ctx.Token) 'Failed IO retains bytes'
    foreach ($bad in @('{broken','{"format":"LenovoBootSelector.Scenes","schemaVersion":3,"scenes":[]}','{"format":"LenovoBootSelector.Scenes","schemaVersion":1,"scenes":[],"scenes":[]}')) {
        [IO.File]::WriteAllText($path,$bad)
        $invalid=Get-SceneLibraryContext $path
        Assert-Scene ($invalid.Status -ceq 'Invalid' -and (Reject { Complete-SceneLibraryChange $path $invalid Create -Record $one }) -and [IO.File]::ReadAllText($path) -ceq $bad) 'Corrupt or future library not overwritten'
    }
    Assert-Scene (Reject { ConvertTo-SceneLibraryJsonCore @($one,$one) }) 'Duplicate persisted ID rejected'
    [IO.File]::WriteAllText($path,(ConvertTo-SceneLibraryJsonCore @()))
    Assert-Scene ((Get-SceneLibraryContext $path).Status -ceq 'Loaded' -and (Get-SceneLibraryContext $path).Scenes.Count -eq 0) 'Valid empty library distinguished from invalid'
    # Part 3 pure readiness contract: no hardware, privilege or local mutation.
    $now=[datetime]::UtcNow
    $facts=[pscustomobject]@{
        CapabilityState='Ready';Busy=$false;FirmwareVerified=$true;DriftVerified=$true;LastRefresh='success'
        ReadinessUtc=$now;EntriesUtc=$now;ManagerUtc=$now;DefaultUtc=$now;StorageUtc=$now
        DefaultVerified=$true;DefaultEvidence='none';CurrentDefaultGuid=$null;NextVerified=$true;CurrentNextGuid=$null
        Entries=@([pscustomobject]@{Guid=$a;RawDescription='Windows Boot Manager';Hidden=$true},[pscustomobject]@{Guid=$b;RawDescription='Linux'})
        AllowedGuids=@($a,$b);UsbResolution='None';UsbCandidateCount=0;UsbDiskCount=0
        SnapshotKind='Cached';WriterVerified=$false;EvidenceToken='evidence-one';LibraryToken='library-one'
    }
    $plan=New-SceneReadinessPlanCore $one $facts $now
    Assert-Scene ($plan.Readiness -ceq 'Available' -and $plan.CurrentDefaultKind -ceq 'None' -and $plan.CurrentNextKind -ceq 'FirmwareOrder' -and $null -eq $plan.IntendedDefaultGuid) 'Readiness distinguishes keep unchanged from no configured default'
    Assert-Scene ($plan.SceneId -ceq $one.id -and $plan.NextGuid -ceq $a -and $plan.PowerAction -ceq 'Restart' -and $plan.SnapshotToken) 'Readiness copies exact saved intent and binds observations'
    $facts.DefaultEvidence='configured';$facts.CurrentDefaultGuid=$a;$facts.CurrentNextGuid=$a
    $setPlan=New-SceneReadinessPlanCore $two $facts $now
    Assert-Scene ($setPlan.Readiness -ceq 'Available' -and $setPlan.CurrentDefaultGuid -ceq $a -and $setPlan.IntendedDefaultGuid -ceq $b -and $setPlan.NextGuid -ceq $a) 'Independent default and next plan'
    $facts.Entries[0].Hidden=$false
    Assert-Scene ((New-SceneReadinessPlanCore $two $facts $now).SnapshotToken -ceq $setPlan.SnapshotToken) 'Visibility alone does not affect exact readiness'
    $facts.EvidenceToken='evidence-two'
    Assert-Scene ((New-SceneReadinessPlanCore $two $facts $now).SnapshotToken -cne $setPlan.SnapshotToken) 'Changed evidence invalidates snapshot binding'
    $facts.CurrentDefaultGuid=$null;$facts.DefaultEvidence='none';$facts.CurrentNextGuid=$null
    $entriesFull=$facts.Entries;$facts.Entries=@($entriesFull[1])
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'TargetMissing') 'Missing exact identity blocks even if another entry exists'
    $facts.Entries=@($entriesFull[0],$entriesFull[0],$entriesFull[1])
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'TargetAmbiguous') 'Duplicate inventory identity never resolves'
    $facts.Entries=$entriesFull;$facts.AllowedGuids=@($b)
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'TargetUnauthorized') 'Allowlist must independently authorize target'
    $facts.AllowedGuids=@($a,$b);$facts.Busy=$true
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Checking') 'Pending operations block readiness'
    $facts.Busy=$false;$facts.CapabilityState='RepairRequired'
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Unavailable') 'Incompatible system capability blocks readiness'
    $facts.CapabilityState='Ready';$facts.EntriesUtc=$now.AddSeconds(-31)
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'StaleEvidence') 'Stale inventory never becomes available'
    $facts.EntriesUtc=$now.AddSeconds(1)
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'StaleEvidence') 'Future timestamp is not trusted'
    $facts.EntriesUtc=$now;$facts.DriftVerified=$false
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Unknown') 'Unknown drift evidence fails closed'
    $facts.DriftVerified=$true;$facts.DefaultVerified=$false
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'CurrentStateUnknown') 'Unknown default is not no default'
    $facts.DefaultVerified=$true;$facts.NextVerified=$false
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).CurrentNextKind -ceq 'Unknown') 'Unknown next is not normal firmware order'
    $facts.NextVerified=$true
    Assert-Scene ((New-SceneReadinessPlanCore @{id='bad'} $facts $now).Readiness -ceq 'Invalid') 'Invalid saved scene classified'
    $facts.Entries[0].RawDescription='USB HDD';$facts.UsbResolution='None'
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'UsbUnavailable') 'No USB boot medium blocks generic USB target'
    $facts.UsbResolution='Candidate';$facts.UsbCandidateCount=1;$facts.UsbDiskCount=2
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Available') 'LBS286 v2011 exactly one boot candidate among two USB disks is conditionally available'
    $facts.UsbDiskCount=3
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Available') 'LBS286 v2011 extra nonboot USB disks do not invalidate one candidate'
    $facts.UsbResolution='Ambiguous';$facts.UsbCandidateCount=2
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'StorageUnknown') 'Multiple boot candidates remain unknown'
    $facts.UsbResolution='Candidate';$facts.UsbDiskCount=0;$facts.UsbCandidateCount=1
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'StorageUnknown') 'Inconsistent candidate with zero USB disks remains unknown'
    $facts.UsbResolution='Medium';$facts.UsbDiskCount=1;$facts.UsbCandidateCount=0
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'UsbUnavailable') 'Single nonboot USB medium remains unavailable'
    $facts.UsbResolution='Unavailable'
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'StorageUnknown') 'Unreadable storage remains unknown'
    $facts.UsbResolution='Candidate';$facts.UsbCandidateCount=1
    $facts.UsbDiskCount=1
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Available') 'Single fresh USB candidate allows conditional snapshot readiness only'
    $facts.StorageUtc=$now.AddSeconds(-31)
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'StorageUnknown') 'Stale storage observation blocks USB readiness'
    $facts.Entries[0].RawDescription='Windows Boot Manager';$facts.SnapshotKind='Protected'
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Reason -ceq 'WriterUnknown') 'Protected preview requires writer proof'
    $facts.WriterVerified=$true
    Assert-Scene ((New-SceneReadinessPlanCore $one $facts $now).Readiness -ceq 'Available' -and $plan.Readiness -ceq 'Available' -and $plan.SnapshotKind -ceq 'Cached') 'Protected preview does not mutate prior snapshot'
    # Production planning evidence adapter and protected snapshot integration.
    $script:TaskBrokerMetadataPath=Join-Path $dir 'metadata.json'
    $managerPath=Join-Path $dir 'manager.txt';$entriesPath=Join-Path $dir 'entries.txt'
    $managerText="Firmware Boot Manager"+[Environment]::NewLine+"---------------------"+[Environment]::NewLine+"identifier {a5a30fa2-3d06-4e9f-b5f4-a01df9d1fcba}"+[Environment]::NewLine+"displayorder $a"+[Environment]::NewLine+"             $b"+[Environment]::NewLine+"timeout 0"
    $entriesText="identifier $a"+[Environment]::NewLine+"description Windows Boot Manager"+[Environment]::NewLine+"identifier $b"+[Environment]::NewLine+"description Linux"
    [IO.File]::WriteAllText($managerPath,$managerText);[IO.File]::WriteAllText($entriesPath,$entriesText)
    $script:TaskBrokerMetadata=[pscustomobject]@{version='fixture';managerFile=$managerPath;firmwareFile=$entriesPath;targets=@([pscustomobject]@{guid=$a},[pscustomobject]@{guid=$b})}
    $metaText=ConvertTo-Json -Compress -Depth 12 -InputObject $script:TaskBrokerMetadata
    [IO.File]::WriteAllText($script:TaskBrokerMetadataPath,$metaText)
    $script:FixtureDefaultGuid=$a;$script:FixtureOtherGuid=$b
    $script:FixtureWriterReads=0;$script:FixtureDefaultReads=0
    $script:FixtureWriterDrift=$false;$script:FixtureDefaultDrift=$false
    $managerHash=Get-SystemStatusObservationHash $managerText;$entriesHash=Get-SystemStatusObservationHash $entriesText
    $script:SystemStatusDefaultEvidence='none';$priorUtc=[datetime]::UtcNow.AddSeconds(-1);$script:SystemStatusDefaultObservedUtc=$priorUtc
    $proof=Read-SceneProtectedPlanningObservation -ManagerHash $managerHash -EntriesHash $entriesHash
    Assert-Scene ($proof.DefaultGuid -ceq $a -and $proof.DefaultKind -ceq 'configured' -and @($proof.AllowedGuids).Count -eq 2 -and $proof.WriterToken) 'Protected preview uses real snapshot hashes and canonical default reader'
    Assert-Scene ($script:SystemStatusDefaultEvidence -ceq 'none' -and $script:SystemStatusDefaultObservedUtc -eq $priorUtc) 'Read-only adapter restores prior status-only observation fields'
    Assert-Scene (Reject {Read-SceneProtectedPlanningObservation -ManagerHash 'invalid-hash' -EntriesHash $entriesHash}) 'Protected mismatch rejected'
    $script:FixtureWriterDrift=$true;$script:FixtureWriterReads=0
    Assert-Scene (Reject {Read-SceneProtectedPlanningObservation -ManagerHash $managerHash -EntriesHash $entriesHash}) 'Observable writer changes invalidate protected snapshot'
    $script:FixtureWriterDrift=$false;$script:FixtureWriterReads=0;$script:FixtureDefaultReads=0;$script:FixtureDefaultDrift=$true
    Assert-Scene (Reject {Read-SceneProtectedPlanningObservation -ManagerHash $managerHash -EntriesHash $entriesHash}) 'Default change between protected observations invalidates snapshot'
    Assert-Scene ($script:SystemStatusDefaultEvidence -ceq 'none' -and $script:SystemStatusDefaultObservedUtc -eq $priorUtc) 'Failure restores prior status observation'
    $script:FixtureDefaultDrift=$false
    [IO.File]::WriteAllText($script:TaskBrokerMetadataPath,$metaText.Replace('fixture','changed'))
    Assert-Scene (Reject {Read-SceneProtectedPlanningObservation -ManagerHash $managerHash -EntriesHash $entriesHash}) 'Live metadata disagreement fails closed'
    [IO.File]::WriteAllText($script:TaskBrokerMetadataPath,$metaText)
    Assert-Scene ((Test-SceneInventoryIdentityCore $entriesText) -and -not (Test-SceneInventoryIdentityCore ($entriesText+[Environment]::NewLine+"identifier $a"))) 'Keyed firmware parser is guarded against duplicate records'
    $script:SystemStatusCapabilities=[pscustomobject]@{State='Ready';MetadataCompatible=$true;CanRefresh=$true}
    $script:CurrentEntries=@([pscustomobject]@{Guid=$a;Hidden=$true},[pscustomobject]@{Guid=$b})
    $script:ManagerCacheText=$managerText;$script:FirmwareCacheText=$entriesText
    $script:SystemStatusManagerObservedHash=$managerHash;$script:SystemStatusEntriesObservedHash=$entriesHash
    $observed=[datetime]::UtcNow
    $script:SystemStatusManagerObservedUtc=$observed;$script:SystemStatusEntriesObservedUtc=$observed
    $script:SystemStatusReadinessObservedUtc=$observed;$script:SystemStatusNextObservedUtc=$observed
    $script:NextBootFirmwareReadVerified=$true;$script:SelectedGuid=$null
    $script:DefaultGuid=$a;$script:SystemStatusDefaultEvidence='configured';$script:SystemStatusDefaultObservedUtc=$observed
    $script:DefaultTargetReadUncertain=$false;$script:SystemStatusLastRefresh='success'
    $script:BootTargetDriftState=[pscustomobject]@{Evaluated=$true;HasDrift=$false;CheckedUtc=$observed}
    $script:SystemStatusDriftFailed=$false
    $script:FixtureWriterReads=0
    $cachedFacts=Get-ScenePlanningFacts -LibraryToken 'fixture-library'
    Assert-Scene ($cachedFacts.FirmwareVerified -and $cachedFacts.NextVerified -and $cachedFacts.DriftVerified -and $script:FixtureWriterReads -eq 0) 'Dashboard consumes cached verified evidence without protected writer queries'
    $ctx=Complete-SceneLibraryChange $path (Get-SceneLibraryContext $path) Create -Record $one
    $review=Get-SceneReadinessPreviewPlan -Path $path -Context $ctx -Id $one.id
    Assert-Scene ($review.Plan.Readiness -ceq 'Available' -and $review.Plan.SnapshotKind -ceq 'Protected' -and $review.Plan.CurrentDefaultGuid -ceq $a -and $review.Plan.IntendedDefaultGuid -ceq $a -and $review.Plan.CurrentNextKind -ceq 'FirmwareOrder' -and $review.CanRefresh) 'Actual preview consumer resolves stored scene against protected evidence'
    Assert-Scene ((Get-SceneLibraryContext $path).Token -ceq $ctx.Token -and $script:FixtureDiagnostic.readiness -ceq 'Available' -and $script:FixtureDiagnostic.requestId -and @($script:FixtureDiagnostic.Keys).Count -eq 5) 'Preview leaves local data unchanged and records privacy-bounded event'
    # Reproduce the owner observation through the real StorageResolution and
    # SceneReadinessService consumers, not a second USB classifier.
    $usbSnapshot=[pscustomobject]@{Available=$true;Disks=@(
        [pscustomobject]@{Number=0;Model='Fixture internal';BusType='NVMe';PartitionStyle='GPT';Partitions=@()},
        [pscustomobject]@{Number=1;Model='Fixture boot';BusType='USB';PartitionStyle='GPT';Partitions=@([pscustomobject]@{GptType='c12a7328-f81f-11d2-ba4b-00a0c93ec93b'})},
        [pscustomobject]@{Number=2;Model='Fixture data';BusType='USB';PartitionStyle='GPT';Partitions=@()}
    )}
    $script:StorageContext=Resolve-StorageContextCore -Snapshot $usbSnapshot
    $script:SceneStorageObservation=[pscustomobject]@{Context=$script:StorageContext;ObservedUtc=$observed}
    $usbText=$entriesText.Replace('description Windows Boot Manager','description USB HDD')
    [IO.File]::WriteAllText($entriesPath,$usbText)
    $script:FirmwareCacheText=$usbText;$script:SystemStatusEntriesObservedHash=Get-SystemStatusObservationHash $usbText
    try {
        $usbFacts=Get-ScenePlanningFacts -LibraryToken $ctx.Token
        $usbReview=Get-SceneReadinessPreviewPlan -Path $path -Context $ctx -Id $one.id
        Assert-Scene ($usbFacts.UsbResolution -ceq 'Candidate' -and $usbFacts.UsbCandidateCount -eq 1 -and $usbFacts.UsbDiskCount -eq 2) 'Actual storage and planning owners preserve one-of-many candidate observation'
        Assert-Scene ($usbReview.Plan.Readiness -ceq 'Available' -and $usbReview.Plan.SnapshotKind -ceq 'Protected' -and $usbReview.Plan.NextGuid -ceq $a -and $usbReview.Plan.SnapshotToken) 'Actual protected scene consumer accepts one-of-many boot candidate without remapping'
        Assert-Scene ((Get-SceneLibraryContext $path).Token -ceq $ctx.Token) 'USB scene review remains read only'
    } finally {
        [IO.File]::WriteAllText($entriesPath,$entriesText)
        $script:FirmwareCacheText=$entriesText;$script:SystemStatusEntriesObservedHash=$entriesHash
        $script:StorageContext=$null;$script:SceneStorageObservation=$null
    }
    $script:BootNextPendingGuid=$b;$writerReads=$script:FixtureWriterReads
    $blocked=Get-ScenePlanningFacts -LibraryToken $ctx.Token -Protected
    Assert-Scene ($blocked.Busy -and $blocked.InspectionBlocked -and -not $blocked.CanRefresh -and $script:FixtureWriterReads -eq $writerReads) 'Pending mutation blocks inspection and protected observation'
    $script:BootNextPendingGuid=$null
    $script:ManagerCacheText=$managerText+'changed'
    Assert-Scene (-not (Get-ScenePlanningFacts -LibraryToken $ctx.Token).FirmwareVerified) 'Changed cache cannot inherit a previous protected observation hash'
    $script:ManagerCacheText=$managerText
    $newRecord=New-LocalSceneRecord -Name 'Changed' -Icon $one.icon -DefaultIntent KeepUnchanged -NextTarget $b -Id $one.id
    $newCtx=Complete-SceneLibraryChange $path $ctx Edit -Id $one.id -Record $newRecord
    $staleReview=Get-SceneReadinessPreviewPlan -Path $path -Context $ctx -Id $one.id
    Assert-Scene ($staleReview.Plan.Reason -ceq 'LibraryChanged' -and $staleReview.Plan.Readiness -ceq 'Invalid' -and -not $staleReview.Plan.SnapshotToken -and (Get-SceneLibraryContext $path).Token -ceq $newCtx.Token) 'Stale scene selection is never silently rebound or written'
    Write-Host "LBS286 SCENE LIBRARY TOTAL $script:passed/80"
    if ($script:passed -ne 80) { exit 1 }
} finally { [IO.Directory]::Delete($dir,$true) }
