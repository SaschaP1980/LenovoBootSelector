# LBS-286: local scene-library transaction owner. No boot operation or inventory IO.
function Get-SceneLibraryContext {
    param([Parameter(Mandatory=$true)][string]$Path)
    try { $file=Read-PreferencesFileSnapshot -Path $Path -AllowMissing }
    catch { return [pscustomobject]@{Status='Unreadable';Token=$null;Scenes=@()} }
    if (-not $file.Exists) { return [pscustomobject]@{Status='Missing';Token=$file.Token;Scenes=@()} }
    try { $library=ConvertFrom-SceneLibraryCore $file.Text }
    catch { return [pscustomobject]@{Status='Invalid';Token=$file.Token;Scenes=@()} }
    return [pscustomobject]@{Status='Loaded';Token=$file.Token;Scenes=@($library.Scenes)}
}

function New-LocalSceneRecord {
    param([string]$Name,[string]$Icon,[string]$DefaultIntent,$DefaultTarget,[string]$NextTarget,[string]$Id,[int]$Span=1,[string]$PowerAction='Restart',$BackgroundColor=$null)
    if (-not $Id) { $Id=[guid]::NewGuid().ToString('D') }
    return ConvertTo-SceneRecordCore ([ordered]@{id=$Id;name=$Name.Trim();icon=$Icon;defaultIntent=$DefaultIntent;defaultTarget=$DefaultTarget;nextTarget=$NextTarget;span=$Span;powerAction=$PowerAction;backgroundColor=$BackgroundColor})
}

function Complete-SceneLibraryChange {
    param([Parameter(Mandatory=$true)][string]$Path,$Context,[ValidateSet('Create','Edit','Duplicate','Delete')][string]$Operation,[string]$Id,$Record)
    if ($null -eq $Context -or $Context.Status -cnotin @('Missing','Loaded')) { throw 'SceneLibraryUnavailable' }
    # Re-read independently; never use caller-owned records as authoritative data.
    $current=Get-SceneLibraryContext -Path $Path
    if ($current.Status -cnotin @('Missing','Loaded') -or $current.Token -cne $Context.Token) { throw 'StaleSceneLibrary' }
    $change=New-SceneLibraryChangeCore -Scenes $current.Scenes -Operation $Operation -Id $Id -Record $Record
    $json=ConvertTo-SceneLibraryJsonCore -Scenes $change.Scenes
    Write-PreferencesFileAtomic -Path $Path -Text $json -ExpectedToken $current.Token
    $saved=Get-SceneLibraryContext -Path $Path
    if ($saved.Status -cne 'Loaded' -or (ConvertTo-SceneLibraryJsonCore -Scenes $saved.Scenes) -cne $json) { throw 'SceneCommitUncertain' }
    return $saved
}
