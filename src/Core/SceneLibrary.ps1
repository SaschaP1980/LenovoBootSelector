# LBS-304: scene library schema 4 with read-only schema 1/2/3 migration. Pure local-data model, no boot action.
function ConvertTo-SceneIdCore {
    param($Value)
    if ($Value -isnot [string] -or $Value -cnotmatch '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$') { throw 'InvalidSceneId' }
    return $Value
}

function Assert-LegacySceneBackgroundColorCore {
    param($Value)
    if ($null -ne $Value -and ($Value -isnot [string] -or $Value -cnotmatch '\A#[0-9A-F]{6}\z')) { throw 'InvalidSceneBackgroundColor' }
}

function Get-SceneThemeIdsCore {
    return @('graphite-grey','acid-green','ocean-blue','copper-amber','arctic-cyan','titanium-silver','midnight-indigo','bordeaux')
}

function ConvertTo-SceneThemeIdCore {
    param($Value)
    if ($Value -isnot [string] -or $Value -cnotin @(Get-SceneThemeIdsCore)) { throw 'InvalidSceneThemeId' }
    return $Value
}

function ConvertTo-SceneRecordCore {
    param($Record,[int]$SchemaVersion=4)
    $keys=@('id','name','icon','defaultIntent','defaultTarget','nextTarget','span')
    if($SchemaVersion -in @(2,3,4)){$keys+=@('powerAction')}
    elseif($SchemaVersion -ne 1){throw 'UnsupportedSceneSchema'}
    if($SchemaVersion -eq 3){$keys+=@('backgroundColor')}
    if($SchemaVersion -eq 4){$keys+=@('themeId')}
    Assert-PortableKeysCore $Record $keys
    $powerAction=if($SchemaVersion -eq 1){'Restart'}else{$Record.powerAction}
    if($powerAction -isnot [string] -or $powerAction -cnotin @('Restart','Shutdown')){throw 'InvalidScenePowerAction'}
    $id=ConvertTo-SceneIdCore $Record.id
    if ($Record.name -isnot [string] -or [string]::IsNullOrWhiteSpace($Record.name) -or $Record.name.Length -gt 40 -or $Record.name -cne $Record.name.Trim() -or $Record.name -match '[\x00-\x1f\x7f]') { throw 'InvalidSceneName' }
    [void]([Text.UTF8Encoding]::new($false,$true).GetByteCount($Record.name))
    if ($Record.icon -isnot [string] -or $Record.icon -cnotin @('none','work','game','terminal','usb','tools','star')) { throw 'InvalidSceneIcon' }
    if ($Record.defaultIntent -isnot [string] -or $Record.defaultIntent -cnotin @('KeepUnchanged','SetTarget')) { throw 'InvalidDefaultIntent' }
    $defaultTarget=$null
    if ($Record.defaultIntent -ceq 'SetTarget') { $defaultTarget=ConvertTo-PortableGuidCore $Record.defaultTarget }
    elseif ($null -ne $Record.defaultTarget) { throw 'UnexpectedDefaultTarget' }
    $nextTarget=ConvertTo-PortableGuidCore $Record.nextTarget
    if ($Record.span -isnot [int] -or $Record.span -notin @(1,2)) { throw 'InvalidSceneSpan' }
    if($SchemaVersion -eq 3){Assert-LegacySceneBackgroundColorCore $Record.backgroundColor}
    $themeId=if($SchemaVersion -eq 4){ConvertTo-SceneThemeIdCore $Record.themeId}else{'graphite-grey'}
    return [ordered]@{id=$id;name=$Record.name;icon=$Record.icon;defaultIntent=$Record.defaultIntent;defaultTarget=$defaultTarget;nextTarget=$nextTarget;span=$Record.span;powerAction=$powerAction;themeId=$themeId}
}

function ConvertFrom-SceneLibraryCore {
    param([AllowEmptyString()][string]$Text)
    $root=(Read-BoundedPreferencesJsonCore $Text).Value
    Assert-PortableKeysCore $root @('format','schemaVersion','scenes')
    if ($root.format -isnot [string] -or $root.format -cne 'LenovoBootSelector.Scenes' -or $root.schemaVersion -isnot [int] -or $root.schemaVersion -notin @(1,2,3,4)) { throw 'UnsupportedSceneSchema' }
    if ($root.scenes -isnot [array]) { throw 'InvalidSceneLibrary' }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $records=[Collections.Generic.List[object]]::new()
    foreach ($row in $root.scenes) {
        $scene=ConvertTo-SceneRecordCore $row -SchemaVersion $root.schemaVersion
        if (-not $seen.Add($scene.id)) { throw 'DuplicateSceneId' }
        $records.Add($scene)
    }
    return [pscustomobject]@{Scenes=$records.ToArray()}
}

function ConvertTo-SceneLibraryJsonCore {
    param([object[]]$Scenes)
    $payload=[ordered]@{format='LenovoBootSelector.Scenes';schemaVersion=4;scenes=@($Scenes)}
    $json=ConvertTo-Json -InputObject $payload -Depth 5
    [void](ConvertFrom-SceneLibraryCore $json)
    return $json
}

function Get-SceneByIdCore {
    param([object[]]$Scenes,[string]$Id)
    [void](ConvertTo-SceneIdCore $Id)
    $matches=@($Scenes | Where-Object { $_.id -ceq $Id })
    if ($matches.Count -ne 1) { throw 'SceneIdentityNotFound' }
    return $matches[0]
}

function New-SceneLibraryChangeCore {
    param([object[]]$Scenes,[ValidateSet('Create','Edit','Duplicate','Delete')][string]$Operation,[string]$Id,$Record)
    $result=[Collections.Generic.List[object]]::new()
    foreach ($scene in $Scenes) { $result.Add((ConvertTo-SceneRecordCore $scene)) }
    if ($Operation -ceq 'Create') {
        $new=ConvertTo-SceneRecordCore $Record
        if (@($result | Where-Object {$_.id -ceq $new.id}).Count) { throw 'DuplicateSceneId' }
        $result.Add($new)
    }
    else {
        $old=Get-SceneByIdCore -Scenes $Scenes -Id $Id
        $index=-1
        for ($i=0;$i -lt $result.Count;$i++) { if ($result[$i].id -ceq $Id) { $index=$i;break } }
        switch ($Operation) {
            'Edit' {
                $new=ConvertTo-SceneRecordCore $Record
                if ($new.id -cne $old.id) { throw 'SceneIdentityChanged' }
                $result[$index]=$new
            }
            'Duplicate' {
                $new=ConvertTo-SceneRecordCore $Record
                if (@($result | Where-Object {$_.id -ceq $new.id}).Count) { throw 'DuplicateSceneId' }
                $result.Insert($index+1,$new)
            }
            'Delete' { $result.RemoveAt($index) }
        }
    }
    # Revalidate the complete proposed document, including its bounded size.
    $json=ConvertTo-SceneLibraryJsonCore -Scenes $result.ToArray()
    return ConvertFrom-SceneLibraryCore $json
}

function Resolve-SceneTargetCore {
    param([object[]]$Entries,[string]$Guid)
    $guidValue=ConvertTo-PortableGuidCore $Guid
    $matches=@($Entries | Where-Object { [string]$_.Guid -ieq $guidValue })
    if ($matches.Count -eq 1) { return [pscustomobject]@{Status='Present';Entry=$matches[0]} }
    if ($matches.Count -gt 1) { return [pscustomobject]@{Status='Ambiguous';Entry=$null} }
    return [pscustomobject]@{Status='Missing';Entry=$null}
}

# LBS-312: exact ordered ID/span projection, never editable scene intent.
function Copy-SceneLayoutCore {
    param([object[]]$Entries)
    if ($Entries.Count -lt 1 -or $Entries.Count -gt 512) { throw 'InvalidSceneLayoutCount' }
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $rows=[Collections.Generic.List[object]]::new()
    foreach ($entry in $Entries) {
        Assert-PortableKeysCore $entry @('id','span')
        $id=ConvertTo-SceneIdCore $entry.id
        if (-not $seen.Add($id)) { throw 'DuplicateSceneId' }
        if ($entry.span -isnot [int] -or $entry.span -notin @(1,2)) { throw 'InvalidSceneSpan' }
        $rows.Add([ordered]@{id=$id;span=$entry.span})
    }
    return [pscustomobject]@{Entries=$rows.ToArray()}
}

function Get-SceneLayoutCore {
    param([object[]]$Scenes)
    $entries=@(foreach ($record in $Scenes) {
        $scene=ConvertTo-SceneRecordCore $record
        [ordered]@{id=$scene.id;span=$scene.span}
    })
    return Copy-SceneLayoutCore -Entries $entries
}

function Test-SceneLayoutEqualCore {
    param([object[]]$Left,[object[]]$Right)
    $a=(Copy-SceneLayoutCore -Entries $Left).Entries
    $b=(Copy-SceneLayoutCore -Entries $Right).Entries
    if ($a.Count -ne $b.Count) { return $false }
    for ($i=0;$i -lt $a.Count;$i++) {
        if ($a[$i].id -cne $b[$i].id -or $a[$i].span -ne $b[$i].span) { return $false }
    }
    return $true
}

function New-SceneLayoutChangeCore {
    param([object[]]$Scenes,[object[]]$Layout)
    $original=(Get-SceneLayoutCore -Scenes $Scenes).Entries
    $entries=(Copy-SceneLayoutCore -Entries $Layout).Entries
    if ($original.Count -ne $entries.Count) { throw 'SceneLayoutIdentityChanged' }
    $byId=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
    foreach ($record in $Scenes) {
        $scene=ConvertTo-SceneRecordCore $record
        $byId.Add($scene.id,$scene)
    }
    $result=[Collections.Generic.List[object]]::new()
    foreach ($entry in $entries) {
        if (-not $byId.ContainsKey($entry.id)) { throw 'SceneLayoutIdentityChanged' }
        $scene=$byId[$entry.id]
        $scene.span=$entry.span
        $result.Add($scene)
    }
    $json=ConvertTo-SceneLibraryJsonCore -Scenes $result.ToArray()
    return [pscustomobject]@{
        Scenes=(ConvertFrom-SceneLibraryCore $json).Scenes
        Changed=(-not (Test-SceneLayoutEqualCore -Left $original -Right $entries))
    }
}

function New-SceneLayoutOperationCore {
    param([object[]]$Entries,[ValidateSet('Resize','Move')][string]$Operation,[string]$Id,$Span,$Index)
    [void](ConvertTo-SceneIdCore $Id)
    $rows=[Collections.Generic.List[object]]::new()
    foreach ($entry in (Copy-SceneLayoutCore -Entries $Entries).Entries) { $rows.Add($entry) }
    $from=-1
    for ($i=0;$i -lt $rows.Count;$i++) { if ($rows[$i].id -ceq $Id) { $from=$i;break } }
    if ($from -lt 0) { throw 'SceneIdentityNotFound' }
    if ($Operation -ceq 'Resize') {
        if ($Span -isnot [int] -or $Span -notin @(1,2)) { throw 'InvalidSceneSpan' }
        if ($rows[$from].span -eq $Span) { return [pscustomobject]@{Changed=$false;Entries=$rows.ToArray()} }
        $rows[$from].span=$Span
    } elseif ($Operation -ceq 'Move') {
        # Index is final position after removal, not a pixel coordinate.
        if ($Index -isnot [int] -or $Index -lt 0 -or $Index -ge $rows.Count) { throw 'InvalidSceneLayoutIndex' }
        if ($from -eq $Index) { return [pscustomobject]@{Changed=$false;Entries=$rows.ToArray()} }
        $item=$rows[$from]
        $rows.RemoveAt($from)
        $rows.Insert($Index,$item)
    } else { throw 'InvalidSceneLayoutOperation' }
    return [pscustomobject]@{Changed=$true;Entries=$rows.ToArray()}
}

function New-SceneLayoutDraftCore {
    param([object[]]$Scenes,[string]$Token)
    if ($Token -cnotmatch '^[0-9a-f]{64}$') { throw 'InvalidSceneLayoutToken' }
    $original=(Get-SceneLayoutCore -Scenes $Scenes).Entries
    return [pscustomobject]@{
        Token=$Token
        Original=$original
        Entries=(Copy-SceneLayoutCore -Entries $original).Entries
        Undo=[Collections.Generic.List[object]]::new()
    }
}

function Set-SceneLayoutDraftCore {
    param($Draft,[ValidateSet('Resize','Move')][string]$Operation,[string]$Id,$Span,$Index)
    $change=New-SceneLayoutOperationCore -Entries $Draft.Entries -Operation $Operation -Id $Id -Span $Span -Index $Index
    if (-not $change.Changed) { return $false }
    # Bound history to the latest 100 effective operations; entries are copied.
    if ($Draft.Undo.Count -ge 100) { $Draft.Undo.RemoveAt(0) }
    $Draft.Undo.Add((Copy-SceneLayoutCore -Entries $Draft.Entries).Entries)
    $Draft.Entries=$change.Entries
    return $true
}

function Undo-SceneLayoutDraftCore {
    param($Draft)
    if ($Draft.Undo.Count -eq 0) { return $false }
    $last=$Draft.Undo.Count-1
    $Draft.Entries=(Copy-SceneLayoutCore -Entries $Draft.Undo[$last]).Entries
    $Draft.Undo.RemoveAt($last)
    return $true
}
