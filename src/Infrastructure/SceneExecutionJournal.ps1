# Local-only execution evidence. Never load a persisted plan or resume an
# interrupted writer; journal contents cannot authorize any system action.
function Get-SceneExecutionJournalContext {
    param([string]$Path)
    try{$file=Read-PreferencesFileSnapshot -Path $Path -AllowMissing}
    catch{return [pscustomobject]@{Status='Unreadable';Token=$null;Record=$null;RecoveryRequired=$true}}
    if(-not $file.Exists){return [pscustomobject]@{Status='Missing';Token=$file.Token;Record=$null;RecoveryRequired=$false}}
    try{$record=ConvertFrom-SceneExecutionJournalCore $file.Text}
    catch{return [pscustomobject]@{Status='Invalid';Token=$file.Token;Record=$null;RecoveryRequired=$true}}
    return [pscustomobject]@{Status='Loaded';Token=$file.Token;Record=$record;RecoveryRequired=(Test-SceneExecutionRecoveryRequiredCore $record)}
}

function Save-SceneExecutionJournal {
    param([string]$Path,[string]$ExpectedToken,$State,[string]$Action)
    $json=New-SceneExecutionJournalCore $State $Action ([datetime]::UtcNow)
    Write-PreferencesFileAtomic -Path $Path -Text $json -ExpectedToken $ExpectedToken
    $file=Read-PreferencesFileSnapshot -Path $Path
    if($file.Text -cne $json){throw 'SceneJournalCommitUncertain'}
    return $file.Token
}

function Complete-SceneExecutionJournalAcknowledgement {
    param([string]$Path,$Context)
    if($Context.Status -cne 'Loaded' -or -not $Context.RecoveryRequired){throw 'SceneJournalUnavailable'}
    $live=Get-SceneExecutionJournalContext $Path
    if($live.Status -cne 'Loaded' -or $live.Token -cne $Context.Token -or -not $live.RecoveryRequired){throw 'SceneJournalChanged'}
    $live.Record.acknowledged=$true
    $json=ConvertTo-Json -Compress -InputObject $live.Record
    [void](ConvertFrom-SceneExecutionJournalCore $json)
    Write-PreferencesFileAtomic -Path $Path -Text $json -ExpectedToken $live.Token
    $saved=Get-SceneExecutionJournalContext $Path
    if($saved.Status -cne 'Loaded' -or $saved.RecoveryRequired -or -not $saved.Record.acknowledged){throw 'SceneJournalCommitUncertain'}
    return $saved
}
