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

