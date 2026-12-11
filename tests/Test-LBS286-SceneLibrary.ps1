#requires -version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($p in @('src\Core\PortablePreferences.ps1','src\Core\SceneLibrary.ps1','src\Core\SceneReadiness.ps1','src\Core\SceneExecution.ps1','src\Core\FirmwareParsing.ps1','src\Core\StorageResolution.ps1','src\Infrastructure\TaskBroker.ps1','src\Infrastructure\SceneReadback.ps1','src\Infrastructure\SceneExecutionJournal.ps1','src\Core\BootTargetDrift.ps1','src\Application\SceneReadinessService.ps1','src\Infrastructure\PreferencesFileRepository.ps1','src\Application\SceneLibraryService.ps1')) { . (Join-Path $root $p) }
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
    Assert-Scene ($legacyContext.Status -ceq 'Loaded' -and $legacyContext.Scenes[0].powerAction -ceq 'Restart' -and $legacyContext.Scenes[0].themeId -ceq 'graphite-grey' -and [IO.File]::ReadAllText($path) -ceq $legacy) 'Legacy scene migrates read-only to restart intent'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy.Replace('"schemaVersion":1','"schemaVersion":2')) }) 'Schema two requires explicit power action'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy.Replace('"span":1','"span":1,"powerAction":"Shutdown"')) }) 'Schema one rejects new fields'
    $legacy2=$legacy.Replace('"schemaVersion":1','"schemaVersion":2').Replace('"span":1','"span":1,"powerAction":"Shutdown"')
    [IO.File]::WriteAllText($path,$legacy2)
    $legacy2Context=Get-SceneLibraryContext $path
    Assert-Scene ($legacy2Context.Status -ceq 'Loaded' -and $legacy2Context.Scenes[0].powerAction -ceq 'Shutdown' -and $legacy2Context.Scenes[0].themeId -ceq 'graphite-grey' -and [IO.File]::ReadAllText($path) -ceq $legacy2) 'LBS304 strict schema two migrates read-only'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy2.Replace('"span":1','"span":1,"backgroundColor":null')) }) 'LBS304 schema two rejects future background field'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy2.Replace('"schemaVersion":2','"schemaVersion":3')) }) 'LBS304 schema three requires background field'
    $legacy3=$legacy2.Replace('"schemaVersion":2','"schemaVersion":3').Replace('"span":1','"span":1,"backgroundColor":"#FFFFFF"')
    Assert-Scene ((ConvertFrom-SceneLibraryCore $legacy3).Scenes[0].themeId -ceq 'graphite-grey') 'LBS304 valid schema three white maps to Graphite'
    foreach($badValue in @('"#abcdef"','"#12345"','"#12345678"','"red"','1','true','[]','{}')){
        $invalidText=$legacy3.Replace('"#FFFFFF"',$badValue)
        [IO.File]::WriteAllText($path,$invalidText)
        $invalid=Get-SceneLibraryContext $path
        Assert-Scene ($invalid.Status -ceq 'Invalid' -and (Reject {Complete-SceneLibraryChange $path $invalid Delete -Id $legacy2Context.Scenes[0].id}) -and [IO.File]::ReadAllText($path) -ceq $invalidText) "LBS304 malformed background $badValue fails closed with exact bytes"
    }
    foreach($legacyValue in @('null','"#8FFE09"','"#006BB8"','"#000000"','"#FFFFFF"')){
        $oldText=$legacy3.Replace('"#FFFFFF"',$legacyValue)
        [IO.File]::WriteAllText($path,$oldText)
        $oldContext=Get-SceneLibraryContext $path
        $oldRecord=$oldContext.Scenes[0]
        Assert-Scene ($oldContext.Status -ceq 'Loaded' -and $oldRecord.themeId -ceq 'graphite-grey' -and $oldRecord.id -ceq $legacy2Context.Scenes[0].id -and $oldRecord.name -ceq 'Legacy' -and $oldRecord.powerAction -ceq 'Shutdown' -and $oldRecord.nextTarget -ceq $a -and $oldRecord.span -eq 1 -and $null -eq $oldRecord.defaultTarget -and [IO.File]::ReadAllText($path) -ceq $oldText) "LBS304 legacy $legacyValue resets only color without writing"
    }
    $legacy4=$legacy3.Replace('"schemaVersion":3','"schemaVersion":4').Replace('"backgroundColor":"#FFFFFF"','"themeId":"graphite-grey"')
    $expectedThemes=@('graphite-grey','acid-green','ocean-blue','copper-amber','arctic-cyan','titanium-silver','midnight-indigo','bordeaux')
    Assert-Scene ((@(Get-SceneThemeIdsCore) -join ',') -ceq ($expectedThemes -join ',')) 'LBS304 exact ordered allowlist'
    foreach($theme in $expectedThemes){
        $validText=$legacy4.Replace('"graphite-grey"',('"'+$theme+'"'))
        $parsed=(ConvertFrom-SceneLibraryCore $validText).Scenes[0]
        Assert-Scene ($parsed.themeId -ceq $theme -and (ConvertFrom-SceneLibraryCore (ConvertTo-SceneLibraryJsonCore @($parsed))).Scenes[0].themeId -ceq $theme) "LBS304 theme $theme roundtrip"
    }
    foreach($badValue in @('null','"Graphite-Grey"','"unknown"','"#8FFE09"','1','true','[]','{}')){
        $invalidText=$legacy4.Replace('"graphite-grey"',$badValue)
        [IO.File]::WriteAllText($path,$invalidText)
        $invalid=Get-SceneLibraryContext $path
        Assert-Scene ($invalid.Status -ceq 'Invalid' -and (Reject {Complete-SceneLibraryChange $path $invalid Delete -Id $legacy2Context.Scenes[0].id}) -and [IO.File]::ReadAllText($path) -ceq $invalidText) "LBS304 malformed theme $badValue fails closed with exact bytes"
    }
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy4.Replace(',"themeId":"graphite-grey"','')) }) 'LBS304 schema four requires themeId'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ($legacy4.Replace('"themeId":"graphite-grey"','"backgroundColor":null')) }) 'LBS304 schema four rejects old color field'
    [IO.File]::WriteAllText($path,$legacy)
    $legacyContext=Get-SceneLibraryContext $path
    $legacyRecord=New-LocalSceneRecord -Name 'Legacy' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a -Id $legacyContext.Scenes[0].id -PowerAction Shutdown
    $upgraded=Complete-SceneLibraryChange $path $legacyContext Edit -Id $legacyRecord.id -Record $legacyRecord
    Assert-Scene ($upgraded.Scenes[0].powerAction -ceq 'Shutdown' -and ([IO.File]::ReadAllText($path)|ConvertFrom-Json).schemaVersion -eq 4 -and $upgraded.Scenes[0].themeId -ceq 'graphite-grey') 'Authorized edit writes schema four shutdown intent and Graphite theme'
    Assert-Scene (Reject { ConvertFrom-SceneLibraryCore ([IO.File]::ReadAllText($path).Replace('"Shutdown"','"shutdown"')) }) 'Unknown or noncanonical power action rejected'
    [IO.File]::Delete($path)
    $ctx=Get-SceneLibraryContext $path
    $one=New-LocalSceneRecord -Name 'Gaming' -Icon 'game' -DefaultIntent KeepUnchanged -NextTarget $a -ThemeId 'ocean-blue'
    $two=New-LocalSceneRecord -Name 'Gaming' -Icon 'work' -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a
    Assert-Scene ($one.id -cne $two.id -and $one.name -ceq $two.name) 'Same-name independent IDs'
    Assert-Scene ($one.powerAction -ceq 'Restart' -and $one.themeId -ceq 'ocean-blue' -and $two.themeId -ceq 'graphite-grey') 'New scene defaults to restart and Graphite unless explicitly themed'
    Assert-Scene (Reject { New-LocalSceneRecord -Name 'X' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a -PowerAction Sleep }) 'Unsupported power action rejected'
    Assert-Scene ($null -eq $one.defaultTarget -and $two.defaultTarget -ceq $b) 'Independent default intents'
    $ctx=Complete-SceneLibraryChange $path $ctx Create -Record $one
    $stale=$ctx
    $ctx=Complete-SceneLibraryChange $path $ctx Create -Record $two
    Assert-Scene ($ctx.Scenes.Count -eq 2 -and $ctx.Scenes[0].id -ceq $one.id -and $ctx.Scenes[1].id -ceq $two.id) 'Create persists order and duplicate names'
    Assert-Scene (Reject { Complete-SceneLibraryChange $path $stale Delete -Id $one.id }) 'Stale library rejected'
    $reloaded=Get-SceneLibraryContext $path
    Assert-Scene ($reloaded.Scenes.Count -eq 2 -and $reloaded.Scenes[1].name -ceq 'Gaming' -and $reloaded.Scenes[0].themeId -ceq 'ocean-blue' -and $reloaded.Scenes[1].themeId -ceq 'graphite-grey') 'Same-name records survive reload'
    $copy=New-LocalSceneRecord -Name $one.name -Icon $one.icon -DefaultIntent $one.defaultIntent -NextTarget $one.nextTarget -ThemeId $one.themeId
    $ctx=Complete-SceneLibraryChange $path $ctx Duplicate -Id $one.id -Record $copy
    Assert-Scene ($ctx.Scenes.Count -eq 3 -and $ctx.Scenes[1].id -ceq $copy.id -and $copy.id -cne $one.id -and $ctx.Scenes[1].themeId -ceq 'ocean-blue') 'Duplicate inserts new identity'
    $renamed=New-LocalSceneRecord -Name 'Renamed' -Icon $one.icon -DefaultIntent $one.defaultIntent -NextTarget $b -Id $one.id -ThemeId $one.themeId
    $ctx=Complete-SceneLibraryChange $path $ctx Edit -Id $one.id -Record $renamed
    Assert-Scene ($ctx.Scenes[0].name -ceq 'Renamed' -and $ctx.Scenes[0].id -ceq $one.id -and $ctx.Scenes[1].name -ceq 'Gaming' -and $ctx.Scenes[2].id -ceq $two.id -and $ctx.Scenes[0].themeId -ceq 'ocean-blue') 'Rename and edit isolate selected identity'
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
    foreach ($bad in @('{broken','{"format":"LenovoBootSelector.Scenes","schemaVersion":5,"scenes":[]}','{"format":"LenovoBootSelector.Scenes","schemaVersion":1,"scenes":[],"scenes":[]}')) {
        [IO.File]::WriteAllText($path,$bad)
        $invalid=Get-SceneLibraryContext $path
        Assert-Scene ($invalid.Status -ceq 'Invalid' -and (Reject { Complete-SceneLibraryChange $path $invalid Create -Record $one }) -and [IO.File]::ReadAllText($path) -ceq $bad) 'Corrupt or future library not overwritten'
    }
    $colorOnly=New-LocalSceneRecord -Name $one.name -Icon $one.icon -DefaultIntent $one.defaultIntent -DefaultTarget $one.defaultTarget -NextTarget $one.nextTarget -Id $one.id -Span $one.span -PowerAction $one.powerAction -ThemeId 'bordeaux'
    Assert-Scene ((Get-SceneExecutionRecordTokenCore $colorOnly) -cne (Get-SceneExecutionRecordTokenCore $one) -and $colorOnly.defaultIntent -ceq $one.defaultIntent -and $colorOnly.nextTarget -ceq $one.nextTarget -and $colorOnly.powerAction -ceq $one.powerAction) 'LBS304 theme-only record change invalidates exact consent token without changing boot intent'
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
    # Part 4 deterministic state-machine qualification. The new core is
    # deliberately not wired into the runtime until the production consumers,
    # exclusive reservation, recovery and dispatch gate are qualified.
    $clock=[datetime]::UtcNow
    function New-ExecutionFixture($record,$defaultGuid=$null,$nextGuid=$null){
        [pscustomobject]@{
            Verified=$true;ObservedUtc=$clock;EntriesUtc=$clock
            RecordToken=(Get-SceneExecutionRecordTokenCore $record);LibraryToken='library';MetadataToken='metadata'
            InventoryToken='inventory';OrderToken='order';WriterToken='writer';OriginToken='origin';StorageToken='storage'
            DefaultKind=$(if($defaultGuid){'Value'}else{'None'});DefaultGuid=$defaultGuid
            NextKind=$(if($nextGuid){'Value'}else{'FirmwareOrder'});NextGuid=$nextGuid
        }
    }
    function New-ExecutionFixtureAttempt($record,$obs){
        $json=New-SceneExecutionPlanCore $record $obs $clock
        New-SceneExecutionAttemptCore $json ([guid]::NewGuid().ToString('N')) ([guid]::NewGuid().ToString('N')) $clock
    }
    function Step-ExecutionFixture($state,$kind,$values=@{},$at=$clock){
        $ev=@{AttemptId=$state.Id;PhaseId=$state.PhaseId;Kind=$kind}
        foreach($key in $values.Keys){$ev[$key]=$values[$key]}
        Resolve-SceneExecutionTransitionCore $state ([pscustomobject]$ev) ([guid]::NewGuid().ToString('N')) $at
    }
    $obs=New-ExecutionFixture $one $b $b
    $attempt=New-ExecutionFixtureAttempt $one $obs
    Assert-Scene ($attempt.Stage -ceq 'Confirm' -and -not $attempt.Consent -and $attempt.DefaultEffect -ceq 'NotStarted' -and $attempt.NextEffect -ceq 'NotStarted') 'P4 fresh plan has no consent or effect'
    $cancel=Step-ExecutionFixture $attempt Cancel
    Assert-Scene ($cancel.Stage -ceq 'Terminal' -and $cancel.Outcome -ceq 'Cancelled' -and $cancel.NextEffect -ceq 'NotStarted') 'P4 pre-write cancel has no effect'
    $idleCancel=Step-ExecutionFixture $attempt Cancel @{} $clock.AddMinutes(10)
    Assert-Scene ($idleCancel.Outcome -ceq 'Cancelled' -and -not $idleCancel.Consent -and $idleCancel.NextEffect -ceq 'NotStarted') 'UX60 expired prepared plan remains safely cancellable'
    $expired=Step-ExecutionFixture $attempt Consent @{Accepted=$true;PlanJson=$attempt.PlanJson} $clock.AddSeconds(30)
    Assert-Scene ($expired.Outcome -ceq 'Timeout' -and -not $expired.Consent) 'P4 exact consent expiry fails closed'
    $wrong=Step-ExecutionFixture $attempt Consent @{Accepted=$true;PlanJson='different'}
    Assert-Scene ($wrong.Outcome -ceq 'ConsentRejected') 'P4 consent cannot be rebound'
    $consent=Step-ExecutionFixture $attempt Consent @{Accepted=$true;PlanJson=$attempt.PlanJson}
    Assert-Scene ($consent.Stage -ceq 'Revalidate' -and $consent.Consent -and $attempt.Stage -ceq 'Confirm' -and -not $attempt.Consent) 'P4 consent copies state and starts independent revalidation'
    $staleEvent=[pscustomobject]@{AttemptId=$consent.Id;PhaseId=$attempt.PhaseId;Kind='Observation';Observation=$obs}
    $ignored=Resolve-SceneExecutionTransitionCore $consent $staleEvent ([guid]::NewGuid().ToString('N')) $clock
    Assert-Scene ($ignored.Stage -ceq 'Revalidate' -and $ignored.PhaseId -ceq $consent.PhaseId) 'P4 stale callback cannot advance current phase'
    $changed=New-ExecutionFixture $one $b $b;$changed.LibraryToken='changed'
    Assert-Scene ((Step-ExecutionFixture $consent Observation @{Observation=$changed}).Outcome -ceq 'EvidenceChanged') 'P4 library drift blocks before write'
    $changed=New-ExecutionFixture $one $b $b;$changed.WriterToken='changed'
    Assert-Scene ((Step-ExecutionFixture $consent Observation @{Observation=$changed}).Stage -ceq 'Terminal') 'P4 pre-write writer drift blocks'
    $changed=New-ExecutionFixture $one $b $b;$changed.StorageToken='changed'
    Assert-Scene ((Step-ExecutionFixture $consent Observation @{Observation=$changed}).Outcome -ceq 'EvidenceChanged') 'P4 storage change invalidates consent'
    $changed=New-ExecutionFixture $one $b $b;$changed.ObservedUtc=$clock.AddSeconds(-6)
    Assert-Scene ((Step-ExecutionFixture $consent Observation @{Observation=$changed}).Stage -ceq 'Terminal') 'P4 stale firmware evidence blocks'
    $writeNext=Step-ExecutionFixture $consent Observation @{Observation=$obs}
    Assert-Scene ($writeNext.Stage -ceq 'NextWrite' -and $writeNext.DefaultEffect -ceq 'Unchanged' -and $writeNext.NextEffect -ceq 'Unknown') 'P4 KeepUnchanged skips default mutation'
    $failed=Step-ExecutionFixture $writeNext NextResult @{Success=$false;NextVerified=$false}
    Assert-Scene ($failed.Outcome -ceq 'NextFailed' -and $failed.NextEffect -ceq 'Unknown' -and $failed.PowerEffect -ceq 'NotStarted') 'P4 failed next write never dispatches'
    $timeout=Step-ExecutionFixture $writeNext Timeout @{} $clock.AddSeconds(75)
    Assert-Scene ($timeout.Outcome -ceq 'Timeout' -and $timeout.NextEffect -ceq 'Unknown') 'P4 timeout preserves unknown write effect'
    $afterNext=Step-ExecutionFixture $writeNext NextResult @{Success=$true;NextVerified=$true;NextGuid=$a}
    Assert-Scene ($afterNext.Stage -ceq 'AfterNext' -and $afterNext.NextEffect -ceq 'Verified' -and $afterNext.PowerEffect -ceq 'NotStarted') 'P4 owner result requires independent post-write observation'
    $newObs=New-ExecutionFixture $one $b $a;$newObs.WriterToken='next-writer';$newObs.OriginToken='next-origin'
    Assert-Scene ((Step-ExecutionFixture $afterNext Observation @{Observation=$newObs;OwnWriterVerified=$false}).Outcome -ceq 'WriterChanged') 'P4 unknown writer delta blocks'
    $final=Step-ExecutionFixture $afterNext Observation @{Observation=$newObs;OwnWriterVerified=$true}
    Assert-Scene ($final.Stage -ceq 'FinalRead' -and $final.PowerEffect -ceq 'NotStarted') 'P4 first post-write proof cannot dispatch'
    $changed=New-ExecutionFixture $one $b $a;$changed.WriterToken='next-writer';$changed.OriginToken='external-origin'
    Assert-Scene ((Step-ExecutionFixture $final Observation @{Observation=$changed}).Outcome -ceq 'WriterChanged') 'P4 origin drift immediately before dispatch blocks'
    $changed=New-ExecutionFixture $one $a $a;$changed.WriterToken='next-writer';$changed.OriginToken='next-origin'
    Assert-Scene ((Step-ExecutionFixture $final Observation @{Observation=$changed}).Outcome -ceq 'EvidenceChanged') 'P4 keep-default drift blocks final dispatch'
    $changed=New-ExecutionFixture $one $b $b;$changed.WriterToken='next-writer';$changed.OriginToken='next-origin'
    Assert-Scene ((Step-ExecutionFixture $final Observation @{Observation=$changed}).Outcome -ceq 'NextMismatch') 'P4 exact next target mismatch blocks'
    $dispatch=Step-ExecutionFixture $final Observation @{Observation=$newObs}
    Assert-Scene ($dispatch.Stage -ceq 'Dispatch' -and $dispatch.PowerEffect -ceq 'Unknown' -and $dispatch.Consent) 'P4 final independent matching proof yields only dispatch intent'
    $requested=Step-ExecutionFixture $dispatch PowerResult @{Accepted=$true}
    Assert-Scene ($requested.Outcome -ceq 'PowerRequested' -and $requested.PowerEffect -ceq 'Requested' -and -not $requested.Consent) 'P4 power request accepted is not boot success'
    Assert-Scene ((Step-ExecutionFixture $requested Observation @{Observation=$newObs}).Stage -ceq 'Terminal') 'P4 terminal cannot be revived'
    $unknown=Step-ExecutionFixture $dispatch PowerResult @{Accepted=$false}
    Assert-Scene ($unknown.Outcome -ceq 'PowerUnknown' -and $unknown.PowerEffect -ceq 'Unknown') 'P4 unsuccessful dispatch never retries'
    $obsTwo=New-ExecutionFixture $two $a $a
    $twoAttempt=New-ExecutionFixtureAttempt $two $obsTwo
    $twoConsent=Step-ExecutionFixture $twoAttempt Consent @{Accepted=$true;PlanJson=$twoAttempt.PlanJson}
    $defaultWrite=Step-ExecutionFixture $twoConsent Observation @{Observation=$obsTwo}
    Assert-Scene ($defaultWrite.Stage -ceq 'DefaultWrite' -and $defaultWrite.DefaultEffect -ceq 'Unknown' -and $defaultWrite.NextEffect -ceq 'Unknown') 'P4 default write may also affect next boot'
    $partial=Step-ExecutionFixture $defaultWrite DefaultResult @{Success=$false;DefaultVerified=$true;DefaultGuid=$b;NextVerified=$false}
    Assert-Scene ($partial.Outcome -ceq 'DefaultFailed' -and $partial.DefaultEffect -ceq 'Verified' -and $partial.NextEffect -ceq 'Unknown') 'P4 partial default outcome preserves verified effect and blocks next write'
    $defaultDone=Step-ExecutionFixture $defaultWrite DefaultResult @{Success=$true;DefaultVerified=$true;DefaultGuid=$b;NextVerified=$true;NextGuid=$b}
    Assert-Scene ($defaultDone.Stage -ceq 'AfterDefault' -and $defaultDone.ExpectedNextGuid -ceq $b) 'P4 default synchronization readback retained, not replaced by intended next'
    $afterDefaultObs=New-ExecutionFixture $two $b $b;$afterDefaultObs.WriterToken='default-writer';$afterDefaultObs.OriginToken='default-origin'
    $nextWrite=Step-ExecutionFixture $defaultDone Observation @{Observation=$afterDefaultObs;OwnWriterVerified=$true}
    Assert-Scene ($nextWrite.Stage -ceq 'NextWrite' -and $nextWrite.DefaultEffect -ceq 'Verified') 'P4 explicit next write follows verified default and independent read'
    $cancelPending=Step-ExecutionFixture $defaultWrite Cancel
    Assert-Scene ($cancelPending.Stage -ceq 'DefaultWrite' -and $cancelPending.CancelRequested -and $cancelPending.DefaultEffect -ceq 'Unknown') 'P4 cancellation during writer does not claim rollback'
    $cancelRead=Step-ExecutionFixture $cancelPending DefaultResult @{Success=$true;DefaultVerified=$true;DefaultGuid=$b;NextVerified=$true;NextGuid=$b}
    $cancelDone=Step-ExecutionFixture $cancelRead Observation @{Observation=$afterDefaultObs;OwnWriterVerified=$true}
    Assert-Scene ($cancelDone.Outcome -ceq 'Cancelled' -and $cancelDone.DefaultEffect -ceq 'Verified' -and $cancelDone.PowerEffect -ceq 'NotStarted') 'P4 cancellation stops progression at safe verified boundary'
    $same=New-ExecutionFixture $two $b $a
    $sameAttempt=New-ExecutionFixtureAttempt $two $same
    $sameConsent=Step-ExecutionFixture $sameAttempt Consent @{Accepted=$true;PlanJson=$sameAttempt.PlanJson}
    Assert-Scene ((Step-ExecutionFixture $sameConsent Observation @{Observation=$same}).Stage -ceq 'NextWrite') 'P4 already-matching default does not write'
    $shutdown=New-LocalSceneRecord -Name 'Shutdown' -Icon none -DefaultIntent KeepUnchanged -NextTarget $a -PowerAction Shutdown
    $shutdownObs=New-ExecutionFixture $shutdown $null $b
    $shutdownAttempt=New-ExecutionFixtureAttempt $shutdown $shutdownObs
    Assert-Scene (($shutdownAttempt.PlanJson | ConvertFrom-Json).Record.powerAction -ceq 'Shutdown') 'P4 exact shutdown action is bound to the immutable plan'
    $bad=New-ExecutionFixture $one $b $b;$bad.Verified='true'
    Assert-Scene (Reject {New-SceneExecutionPlanCore $one $bad $clock}) 'P4 nonboolean protected proof fails closed'
    $bad=New-ExecutionFixture $one $b $b;$bad.EntriesUtc=$clock.AddSeconds(1)
    Assert-Scene (Reject {New-SceneExecutionPlanCore $one $bad $clock}) 'P4 future inventory observation fails closed'
    # Writer provenance delta and journal recovery contracts.
    $writerA='LenovoBootSelector-Set-aaaaaaaa111111111111111111111111'
    $writerB='LenovoBootSelector-Default-Restore'
    $before="${writerA}:100:0|${writerB}:50:0"
    $after="${writerA}:101:0|${writerB}:50:0"
    Assert-Scene (Test-SceneExecutionWriterDeltaCore $before $after $writerA) 'P4 exact expected writer advances successfully'
    Assert-Scene (-not (Test-SceneExecutionWriterDeltaCore $before $before $writerA)) 'P4 prior writer success cannot authorize new attempt'
    Assert-Scene (-not (Test-SceneExecutionWriterDeltaCore $before "${writerA}:101:0|${writerB}:51:0" $writerA)) 'P4 delayed Default Restore blocks'
    Assert-Scene (-not (Test-SceneExecutionWriterDeltaCore $before "${writerA}:101:1|${writerB}:50:0" $writerA)) 'P4 failed scheduled writer cannot authorize progression'
    Assert-Scene (-not (Test-SceneExecutionWriterDeltaCore $before "${writerA}:101:0|${writerA}:102:0" $writerA)) 'P4 ambiguous writer inventory fails closed'
    $usb=[pscustomobject]@{Number=1;Model='Test';SerialNumber='serial-one';Path='path-one';BusType='USB';PartitionStyle='GPT';IsBootCandidate=$true;HasEfiSystemPartition=$true;HasActiveFatPartition=$false}
    $storage=[pscustomobject]@{UsbResolution='Candidate';UsbBootCandidates=@($usb);UsbDisks=@($usb,[pscustomobject]@{Number=2})}
    $usbToken=Get-SceneExecutionStorageTokenCore $storage $true
    Assert-Scene ($usbToken -and (Get-SceneExecutionStorageTokenCore $storage $false) -ceq 'not-required') 'P4 one-of-many storage candidate evidence is local-only'
    $usb.SerialNumber='serial-two'
    Assert-Scene ((Get-SceneExecutionStorageTokenCore $storage $true) -cne $usbToken) 'P4 observable replacement changes storage binding'
    $usb.SerialNumber='';$usb.Path=''
    Assert-Scene (Reject {Get-SceneExecutionStorageTokenCore $storage $true}) 'P4 insufficient candidate identity fails closed'
    $storage.UsbResolution='Ambiguous'
    Assert-Scene (Reject {Get-SceneExecutionStorageTokenCore $storage $true}) 'P4 ambiguous USB cannot authorize execution'
    $journalPath=Join-Path $dir 'scene-execution.json'
    $missing=Get-SceneExecutionJournalContext $journalPath
    Assert-Scene ($missing.Status -ceq 'Missing' -and -not $missing.RecoveryRequired) 'P4 no journal does not fabricate recovery'
    $token=Save-SceneExecutionJournal $journalPath $missing.Token $defaultWrite Restart
    $recovery=Get-SceneExecutionJournalContext $journalPath
    Assert-Scene ($recovery.Token -ceq $token -and $recovery.RecoveryRequired -and $recovery.Record.defaultEffect -ceq 'Unknown' -and $recovery.Record.nextEffect -ceq 'Unknown') 'P4 crash before worker result preserves possible effects'
    Assert-Scene (-not (Read-PreferencesFileSnapshot $journalPath).Text.Contains($a) -and -not (Read-PreferencesFileSnapshot $journalPath).Text.Contains('PlanJson')) 'P4 journal does not persist executable intent'
    Assert-Scene (Reject {Save-SceneExecutionJournal $journalPath $missing.Token $defaultWrite Restart}) 'P4 stale journal cannot be overwritten'
    Assert-Scene ($recovery.Record.acknowledged -eq $false -and $recovery.Record.defaultEffect -ceq 'Unknown') 'UX64 historical journal preserves actual uncertain effects'
    Assert-Scene (-not (Get-Command Complete-SceneExecutionJournalAcknowledgement -ErrorAction SilentlyContinue)) 'UX64 no manual journal acknowledgement owner remains'
    $token=Save-SceneExecutionJournal $journalPath $recovery.Token $requested Restart
    Assert-Scene (-not (Get-SceneExecutionJournalContext $journalPath).RecoveryRequired -and (Get-SceneExecutionJournalContext $journalPath).Record.powerEffect -ceq 'Requested') 'UX63 coherent accepted power request needs no recovery acknowledgement'
    [IO.File]::WriteAllText($journalPath,'{"stage":"Dispatch"}')
    Assert-Scene ((Get-SceneExecutionJournalContext $journalPath).Status -ceq 'Invalid' -and (Get-SceneExecutionJournalContext $journalPath).RecoveryRequired) 'UX64 corrupt journal is identified as non-authorizing evidence'

    $completed=Get-SceneExecutionJournalContext $journalPath
    Assert-Scene ($completed.Status -ceq 'Invalid' -and $completed.Token) 'UX64 readable invalid journal retains compare token'
    $inconsistent=[pscustomobject]@{stage='Terminal';outcome='PowerRequested';defaultEffect='Unchanged';nextEffect='Unknown';powerEffect='Requested';acknowledged=$false}
    Assert-Scene (Test-SceneExecutionRecoveryRequiredCore $inconsistent) 'UX63 incoherent terminal request remains uncertain evidence'
    $repairObs=New-ExecutionFixture $one $b $b;$repairObs.WriterToken=$before
    $repairAttempt=New-ExecutionFixtureAttempt $one $repairObs
    $repairConsent=Step-ExecutionFixture $repairAttempt Consent @{Accepted=$true;PlanJson=$repairAttempt.PlanJson}
    $repairWrite=Step-ExecutionFixture $repairConsent Observation @{Observation=$repairObs}
    $repairFailed=Step-ExecutionFixture $repairWrite NextResult @{Success=$false;NextVerified=$false}
    $fresh=New-ExecutionFixture $one $b $a;$fresh.WriterToken=$after;$fresh.OriginToken='new-origin'
    $repairJson=New-SceneExecutionRepairPlanCore $repairFailed $fresh $writerA $clock $clock
    Assert-Scene (($repairJson|ConvertFrom-Json).RecordToken -ceq $repairObs.RecordToken -and ($repairJson|ConvertFrom-Json).IntendedDefaultGuid -ceq $b) 'UX65 repair preserves exact scene and unchanged default'
    $fresh.DefaultGuid=$a
    Assert-Scene (Reject {New-SceneExecutionRepairPlanCore $repairFailed $fresh $writerA $clock $clock}) 'UX65 keep-default drift cannot rebase consent'
    $fresh.DefaultGuid=$b;$fresh.WriterToken="${writerA}:101:0|${writerB}:51:0"
    Assert-Scene (Reject {New-SceneExecutionRepairPlanCore $repairFailed $fresh $writerA $clock $clock}) 'UX65 foreign writer change prevents fresh plan'
    $fresh.WriterToken=$after;$fresh.StorageToken='changed'
    Assert-Scene (Reject {New-SceneExecutionRepairPlanCore $repairFailed $fresh $writerA $clock $clock}) 'UX65 replaced storage identity prevents repair'
    $fresh.StorageToken=$repairObs.StorageToken
    Assert-Scene (Reject {New-SceneExecutionRepairPlanCore $requested $fresh $writerA $clock $clock}) 'UX65 power acceptance can never be retried'

    # Actual protected restart readback plus the Part 4 observation adapter.
    # Only scheduler/default/current-entry providers are fixture backed.
    function Get-RestartOriginStamp { return 'fixture-origin' }
    function Get-EntryByGuid { param([string]$Guid) return @($script:CurrentEntries | Where-Object {$_.Guid -ceq $Guid})[0] }
    $script:FixtureDefaultGuid=$a;$script:FixtureWriterDrift=$false;$script:FixtureDefaultDrift=$false
    $script:FixtureWriterReads=0;$script:FixtureDefaultReads=0
    $script:CurrentEntries=@([pscustomobject]@{Guid=$a;Hidden=$true},[pscustomobject]@{Guid=$b})
    [IO.File]::WriteAllText($script:TaskBrokerMetadataPath,$metaText)
    [IO.File]::WriteAllText($managerPath,$managerText)
    [IO.File]::WriteAllText($entriesPath,$entriesText)
    function New-ExecutionReadbackFixture($entryText=$entriesText,$orderText=$managerText) {
        $started=[datetime]::UtcNow.AddSeconds(-2)
        $written=$started.AddMilliseconds(500)
        $observed=$written.AddMilliseconds(500)
        [IO.File]::WriteAllText($managerPath,$orderText)
        [IO.File]::WriteAllText($entriesPath,$entryText)
        [IO.File]::SetLastWriteTimeUtc($managerPath,$written)
        [IO.File]::SetLastWriteTimeUtc($entriesPath,$written)
        $context=[pscustomobject]@{StartedUtc=$started;Baseline=[pscustomobject]@{ManagerWriteUtc=$started.AddSeconds(-1);EntriesWriteUtc=$started.AddSeconds(-1)}}
        $result=[pscustomobject]@{
            Success=$true;RestartVerified=$true;Stage='complete'
            EntriesObservedUtc=$observed.ToString('o');ManagerObservedUtc=$observed.ToString('o')
            EntriesObservedHash=Get-SystemStatusObservationHash $entryText
            ManagerObservedHash=Get-SystemStatusObservationHash $orderText
            RestartOriginStamp='fixture-origin';RestartWriterFingerprint='stable'
            StorageContext=$null;StorageObservedUtc=$null
        }
        [pscustomobject]@{Context=$context;Result=$result}
    }
    $f=New-ExecutionReadbackFixture
    $e=Get-RestartReadbackEvidence -Context $f.Context -Result $f.Result
    $o=Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc
    Assert-Scene ($o.Verified -and $o.DefaultKind -ceq 'Value' -and $o.DefaultGuid -ceq $a -and $o.NextKind -ceq 'FirmwareOrder' -and $o.StorageToken -ceq 'not-required') 'P4 actual existing restart verifier and adapter produce independent execution evidence'
    Assert-Scene (Test-SceneExecutionProtectedObservationCurrent $o) 'P4 actual protected evidence is rechecked at handoff'
    Assert-Scene ((New-SceneExecutionAttemptCore (New-SceneExecutionPlanCore $one $o ([datetime]::UtcNow)) ([guid]::NewGuid().ToString('N')) ([guid]::NewGuid().ToString('N')) ([datetime]::UtcNow)).Stage -ceq 'Confirm') 'P4 actual protected observation enters the pure confirmation state'
    [IO.File]::WriteAllText($managerPath,$managerText+[Environment]::NewLine)
    Assert-Scene (-not (Test-SceneExecutionProtectedObservationCurrent $o)) 'P4 changed actual manager content blocks handoff'
    $f=New-ExecutionReadbackFixture
    $e=Get-RestartReadbackEvidence -Context $f.Context -Result $f.Result
    $f.Result.RestartWriterFingerprint='other'
    Assert-Scene (Reject {Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc}) 'P4 changed worker writer fingerprint fails adapter'
    $f.Result.RestartWriterFingerprint='stable'
    $o=Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc
    $script:FixtureDefaultGuid=$b
    Assert-Scene (-not (Test-SceneExecutionProtectedObservationCurrent $o)) 'P4 changed protected default fails final handoff'
    $script:FixtureDefaultGuid=$a
    $f=New-ExecutionReadbackFixture ($entriesText+[Environment]::NewLine+"identifier $a")
    $e=Get-RestartReadbackEvidence -Context $f.Context -Result $f.Result
    Assert-Scene (Reject {Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc}) 'P4 duplicate inventory identity fails execution adapter'
    $f=New-ExecutionReadbackFixture $entriesText ($managerText.Replace("             $b",[string]::Empty))
    $e=Get-RestartReadbackEvidence -Context $f.Context -Result $f.Result
    Assert-Scene (Reject {Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc}) 'P4 actual allowlist and firmware order drift fail adapter'
    $f=New-ExecutionReadbackFixture $usbText
    $e=Get-RestartReadbackEvidence -Context $f.Context -Result $f.Result
    Assert-Scene (Reject {Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc}) 'P4 actual generic USB target requires attempt-specific storage proof'
    $usb.SerialNumber='serial-one';$usb.Path='path-one'
    $storage.UsbResolution='Candidate'
    $f.Result.StorageContext=$storage
    $f.Result.StorageObservedUtc=$f.Context.StartedUtc.AddMilliseconds(250).ToString('o')
    $usbObservation=Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc
    Assert-Scene ($usbObservation.StorageToken -ceq (Get-SceneExecutionStorageTokenCore $storage $true)) 'P4 actual adapter binds one-of-many USB candidate without physical mapping'
    $f.Result.StorageObservedUtc=$f.Context.StartedUtc.AddSeconds(-1).ToString('o')
    Assert-Scene (Reject {Get-SceneExecutionProtectedObservation -Record $one -LibraryToken 'actual-library' -Evidence $e -Result $f.Result -StartedUtc $f.Context.StartedUtc}) 'P4 storage evidence from before this attempt cannot authorize'


    # LBS-312: isolated local layout fixture.
    $layoutPath=Join-Path $dir 'layout.json'
    $layoutOne=New-LocalSceneRecord -Name 'Same' -Icon game -DefaultIntent KeepUnchanged -NextTarget $a -ThemeId 'ocean-blue'
    $layoutTwo=New-LocalSceneRecord -Name 'Same' -Icon work -DefaultIntent SetTarget -DefaultTarget $b -NextTarget $a -Span 2 -PowerAction Shutdown -ThemeId 'bordeaux'
    $layoutThree=New-LocalSceneRecord -Name 'Third' -Icon none -DefaultIntent KeepUnchanged -NextTarget $b
    $initialText=(ConvertTo-SceneLibraryJsonCore @($layoutOne,$layoutTwo,$layoutThree))+[Environment]::NewLine
    [IO.File]::WriteAllText($layoutPath,$initialText)
    $layoutContext=Get-SceneLibraryContext $layoutPath
    $draft=New-SceneLayoutDraftCore -Scenes $layoutContext.Scenes -Token $layoutContext.Token
    Assert-Scene ($draft.Entries.Count -eq 3 -and $draft.Entries[1].span -eq 2 -and $draft.Entries[0].Count -eq 2 -and $draft.Token -ceq $layoutContext.Token) 'LBS312 layout projection contains only ordered IDs and spans'
    Assert-Scene (-not (Set-SceneLayoutDraftCore $draft Resize -Id $layoutOne.id -Span 1) -and $draft.Undo.Count -eq 0) 'LBS312 no-op resize does not add undo'
    Assert-Scene ((Set-SceneLayoutDraftCore $draft Resize -Id $layoutOne.id -Span 2) -and $draft.Entries[0].span -eq 2 -and $draft.Original[0].span -eq 1 -and $layoutContext.Scenes[0].span -eq 1) 'LBS312 resize isolates draft and original records'
    Assert-Scene ((Set-SceneLayoutDraftCore $draft Move -Id $layoutThree.id -Index 0) -and $draft.Entries[0].id -ceq $layoutThree.id -and $draft.Entries[1].id -ceq $layoutOne.id -and $draft.Undo.Count -eq 2) 'LBS312 move exact ID to final index'
    Assert-Scene ((Undo-SceneLayoutDraftCore $draft) -and $draft.Entries[0].id -ceq $layoutOne.id -and $draft.Entries[0].span -eq 2 -and $draft.Undo.Count -eq 1) 'LBS312 undo move preserves preceding resize'
    Assert-Scene ((Undo-SceneLayoutDraftCore $draft) -and (Test-SceneLayoutEqualCore $draft.Original $draft.Entries) -and $draft.Undo.Count -eq 0 -and -not (Undo-SceneLayoutDraftCore $draft)) 'LBS312 undo resize restores exact layout'
    $unchanged=Complete-SceneLayoutChange -Path $layoutPath -Token $draft.Token -Layout $draft.Entries
    Assert-Scene ($unchanged.Token -ceq $layoutContext.Token -and [IO.File]::ReadAllText($layoutPath) -ceq $initialText) 'LBS312 unchanged commit preserves exact original bytes'
    Assert-Scene (Reject {Set-SceneLayoutDraftCore $draft Resize -Id $layoutOne.id -Span '2'}) 'LBS312 rejects coerced span'
    Assert-Scene (Reject {Set-SceneLayoutDraftCore $draft Move -Id $layoutOne.id -Index 3}) 'LBS312 rejects invalid index'
    Assert-Scene (Reject {New-SceneLayoutChangeCore $layoutContext.Scenes @($draft.Entries[0],$draft.Entries[0],$draft.Entries[2])}) 'LBS312 rejects duplicate layout IDs'
    Assert-Scene (Reject {New-SceneLayoutChangeCore $layoutContext.Scenes @($draft.Entries[0],$draft.Entries[1])}) 'LBS312 rejects missing layout ID'
    Assert-Scene (Reject {New-SceneLayoutChangeCore $layoutContext.Scenes @($draft.Entries[0],$draft.Entries[1],[ordered]@{id=[guid]::NewGuid().ToString('D');span=1})}) 'LBS312 rejects foreign layout ID'
    Assert-Scene (Reject {New-SceneLayoutChangeCore $layoutContext.Scenes @($draft.Entries[0],$draft.Entries[1],[ordered]@{id=$layoutThree.id;span=1;nextTarget=$a})}) 'LBS312 rejects nonlayout fields'
    [void](Set-SceneLayoutDraftCore $draft Resize -Id $layoutOne.id -Span 2)
    [void](Set-SceneLayoutDraftCore $draft Move -Id $layoutTwo.id -Index 0)
    Assert-Scene ([IO.File]::ReadAllText($layoutPath) -ceq $initialText) 'LBS312 dirty draft without Save leaves exact bytes unchanged'
    $layoutSaved=Complete-SceneLayoutChange -Path $layoutPath -Token $draft.Token -Layout $draft.Entries
    Assert-Scene ($layoutSaved.Scenes[0].id -ceq $layoutTwo.id -and $layoutSaved.Scenes[1].id -ceq $layoutOne.id -and $layoutSaved.Scenes[1].span -eq 2 -and $layoutSaved.Scenes[2].id -ceq $layoutThree.id) 'LBS312 atomic saved order and spans survive readback'
    $preserved=$true
    foreach($before in $layoutContext.Scenes){
        $after=Get-SceneByIdCore $layoutSaved.Scenes $before.id
        foreach($key in @('id','name','icon','themeId','defaultIntent','defaultTarget','nextTarget','powerAction')){
            if($before[$key] -cne $after[$key]){$preserved=$false}
        }
    }
    Assert-Scene ($preserved -and $layoutSaved.Token -cne $layoutContext.Token -and (Get-SceneExecutionRecordTokenCore $layoutSaved.Scenes[1]) -cne (Get-SceneExecutionRecordTokenCore $layoutOne)) 'LBS312 nonlayout fields preserved and exact execution tokens invalidated'
    $savedText=[IO.File]::ReadAllText($layoutPath)
    Assert-Scene ((Reject {Complete-SceneLayoutChange -Path $layoutPath -Token $draft.Token -Layout $draft.Original}) -and [IO.File]::ReadAllText($layoutPath) -ceq $savedText) 'LBS312 stale save fails closed preserving newer layout'
    [IO.File]::WriteAllText($layoutPath,'{broken')
    Assert-Scene ((Reject {Complete-SceneLayoutChange -Path $layoutPath -Token $layoutSaved.Token -Layout $draft.Entries}) -and [IO.File]::ReadAllText($layoutPath) -ceq '{broken') 'LBS312 invalid external library not overwritten'
    Write-Host "LBS286 SCENE LIBRARY TOTAL $script:passed/204"
    if ($script:passed -ne 204) { exit 1 }
} finally { [IO.Directory]::Delete($dir,$true) }
