#requires -version 5.1
$ErrorActionPreference='Stop'
$root=Split-Path -Parent $PSScriptRoot
foreach ($p in @('src\Core\PortablePreferences.ps1','src\Core\SceneLibrary.ps1','src\Infrastructure\PreferencesFileRepository.ps1','src\Application\SceneLibraryService.ps1')) { . (Join-Path $root $p) }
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
    Write-Host "LBS286 SCENE LIBRARY TOTAL $script:passed/36"
    if ($script:passed -ne 36) { exit 1 }
} finally { [IO.Directory]::Delete($dir,$true) }
