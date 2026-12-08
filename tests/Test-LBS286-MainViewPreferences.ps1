#requires -version 5.1
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
foreach ($path in @('src\Core\Localization.ps1','src\Core\EntryPreferences.ps1','src\Infrastructure\SettingsRepository.ps1','src\Application\SettingsService.ps1')) {
    . (Join-Path $root $path)
}
$script:passed = 0
function Assert-View([bool]$Condition,[string]$Name) {
    if (-not $Condition) { throw "FAIL $Name" }
    $script:passed++
    Write-Host "PASS $Name"
}
function Test-Rejected([scriptblock]$Action,[string]$Message) {
    try { [void](& $Action) }
    catch { return ($_.Exception.Message -ceq $Message) }
    return $false
}
# No real registry, firmware, protected write, or restart in this fixture.
function Remove-LegacySessionRestoreMarker { param($RegistryPath,$ValueName) }
function Get-FirmwareBootState { throw 'UnexpectedFirmwareRead' }
function Set-BootNextTarget { throw 'UnexpectedFirmwareWrite' }
function Set-DefaultGuid { throw 'UnexpectedDefaultWrite' }
function Restart-Windows { throw 'UnexpectedRestart' }

$dir = Join-Path ([IO.Path]::GetTempPath()) ('lbs286-mainview-' + [guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($dir)
try {
    $script:SettingsDir = $dir
    $script:SettingsPath = Join-Path $dir 'settings.json'
    $script:SettingsLoadState = $null
    $script:LegacySessionRestoreRegistryPath = ''
    $script:LegacySessionRestoreValueName = ''
    $defaults = New-DefaultAppSettingsCore
    Assert-View ($defaults.schemaVersion -eq 7 -and $defaults.startupView -ceq 'BootScenes' -and $defaults.lastMainView -ceq 'BootScenes') 'Factory defaults use Boot Scenes'
    $legacy = ConvertTo-NormalizedAppSettingsCore ([pscustomobject]@{schemaVersion=6;locale='de-DE';localePreferenceSource='user'})
    Assert-View ($legacy.schemaVersion -eq 7 -and $legacy.startupView -ceq 'BootScenes' -and $legacy.lastMainView -ceq 'BootScenes' -and $legacy.locale -ceq 'de-DE') 'Schema-6 migration preserves language and defaults to Boot Scenes'
    Assert-View ((Resolve-InitialMainViewCore @{startupView='BootScenes';lastMainView='BootTargets'}) -ceq 'BootScenes') 'Fixed Scenes overrides last view'
    Assert-View ((Resolve-InitialMainViewCore @{startupView='BootTargets';lastMainView='BootScenes'}) -ceq 'BootTargets') 'Fixed Targets overrides last view'
    Assert-View ((Resolve-InitialMainViewCore @{startupView='LastUsed';lastMainView='BootScenes'}) -ceq 'BootScenes') 'Last used resolves Scenes'
    Assert-View ((Resolve-InitialMainViewCore @{startupView='LastUsed';lastMainView='BootTargets'}) -ceq 'BootScenes') 'Deferred Last used falls back to Boot Scenes without using previous view'
    Assert-View (Test-Rejected { ConvertTo-MainViewPreferencesCore @{startupView='Start-Szenen'} } 'InvalidStartupView') 'Localized label rejected as identity'
    Assert-View (Test-Rejected { ConvertTo-MainViewPreferencesCore @{lastMainView='LastUsed'} } 'InvalidLastMainView') 'Policy is not a valid concrete view'
    Assert-View (Test-Rejected { ConvertTo-MainViewPreferencesCore @{startupView=@('BootScenes','BootTargets')} } 'InvalidStartupView') 'Invalid field type rejected'
    Assert-View (Test-Rejected { ConvertTo-NormalizedAppSettingsCore @{schemaVersion=8} } 'UnsupportedSettingsSchema') 'Future settings schema rejected'

    Load-AppSettings
    Assert-View ($script:ActiveMainView -ceq 'BootScenes' -and -not (Test-Path -LiteralPath $script:SettingsPath)) 'First load resolves view without writing'
    [void](Set-AppStartupView -Policy 'BootTargets')
    Assert-View ($script:ActiveMainView -ceq 'BootScenes' -and (Get-AppMainViewPreferences).startupView -ceq 'BootTargets') 'Policy change does not switch the active session'
    Load-AppSettings
    Assert-View ($script:ActiveMainView -ceq 'BootTargets') 'Fixed Targets restored at application reload'
    [void](Set-AppMainView -View 'BootScenes')
    Assert-View ($script:ActiveMainView -ceq 'BootScenes' -and (Get-AppMainViewPreferences).startupView -ceq 'BootTargets') 'Session navigation does not change fixed policy'
    [void](Set-AppMainView -View 'BootTargets')
    [void](Set-AppStartupView -Policy 'LastUsed')
    Load-AppSettings
    Assert-View ($script:ActiveMainView -ceq 'BootScenes' -and (Get-AppMainViewPreferences).startupView -ceq 'LastUsed' -and (Get-AppMainViewPreferences).lastMainView -ceq 'BootTargets') 'Deferred Last used falls back without discarding stored prior view'
    $script:DefaultGuid = 'sentinel-live-default'
    $script:LegacyDefaultGuid = 'sentinel-legacy-default'
    [void](Set-AppMainView -View 'BootScenes')
    Assert-View ($script:ActiveMainView -ceq 'BootScenes' -and $script:DefaultGuid -ceq 'sentinel-live-default' -and $script:LegacyDefaultGuid -ceq 'sentinel-legacy-default') 'Navigation is local and preserves boot state'
    $stored = Get-AppSettingsLoadResult
    Assert-View ($stored.Settings.startupView -ceq 'LastUsed' -and $stored.Settings.lastMainView -ceq 'BootScenes') 'Selected view is durably persisted'
    $before = [IO.File]::GetLastWriteTimeUtc($script:SettingsPath)
    [void](Set-AppMainView -View 'BootScenes')
    Assert-View ([IO.File]::GetLastWriteTimeUtc($script:SettingsPath) -eq $before) 'Selecting persisted view is a no-op write'
    $beforePolicy=[IO.File]::GetLastWriteTimeUtc($script:SettingsPath)
    [void](Set-AppStartupView -Policy 'LastUsed')
    Assert-View ([IO.File]::GetLastWriteTimeUtc($script:SettingsPath) -eq $beforePolicy) 'Selecting persisted startup policy is a no-op write'
    Save-AppSettings
    Load-AppSettings
    Assert-View ($script:ActiveMainView -ceq 'BootScenes' -and (Get-AppMainViewPreferences).startupView -ceq 'LastUsed') 'Ordinary settings save preserves view state'

    $invalid = '{"schemaVersion":7,"startupView":"unexpected","lastMainView":"BootScenes"}'
    [IO.File]::WriteAllText($script:SettingsPath,$invalid)
    Load-AppSettings
    Assert-View ($script:SettingsLoadState.PersistenceBlocked -and $script:ActiveMainView -ceq 'BootScenes') 'Invalid view data fails closed to safe session default'
    $failed = $false
    try { [void](Set-AppMainView -View 'BootTargets') } catch { $failed = $true }
    Assert-View ($failed -and $script:ActiveMainView -ceq 'BootTargets' -and (Get-AppMainViewPreferences).lastMainView -ceq 'BootScenes') 'Failed persistence does not trap user in one view'
    Assert-View ([IO.File]::ReadAllText($script:SettingsPath) -ceq $invalid) 'Damaged settings bytes remain untouched'
    $failed = $false
    try { [void](Set-AppStartupView -Policy 'LastUsed') } catch { $failed = $true }
    Assert-View ($failed -and (Get-AppMainViewPreferences).startupView -ceq 'BootScenes' -and [IO.File]::ReadAllText($script:SettingsPath) -ceq $invalid) 'Failed policy save does not publish runtime policy'

    Write-Host "LBS286 MAIN VIEW TOTAL $script:passed/24"
    if ($script:passed -ne 24) { exit 1 }
} finally {
    [IO.Directory]::Delete($dir,$true)
}
