function Get-StartupRecoveryLocale {
    try {
        $settingsPath = Join-Path (Join-Path $env:LOCALAPPDATA 'Lenovo Boot Menu Tray') 'settings.json'
        if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { return 'en-US' }
        $source = ([System.IO.File]::ReadAllText($settingsPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
        $sourceSchema = if ($source.schemaVersion) { [int]$source.schemaVersion } else { 1 }
        return (Get-AppSettingsLocaleCore -Source $source -SourceSchemaVersion $sourceSchema)
    }
    catch { }
    return 'en-US'
}

# Recovery must remain usable even when the embedded WinForms assembly failed.
# Keep the tiny independent native flat-button fallback with matching tokens.
function Connect-StartupRecoveryActionHover {
    param([Parameter(Mandatory=$true)][Windows.Forms.Button]$Button)
    $idleBorder=$Button.FlatAppearance.BorderColor
    $idleSurface=$Button.FlatAppearance.MouseOverBackColor
    $hover=if ('LenovoInteractionPalette' -as [type]) { [LenovoInteractionPalette]::Hover } else { [Drawing.Color]::FromArgb(255,110,102) }
    $surface=if ('LenovoInteractionPalette' -as [type]) { [LenovoInteractionPalette]::ButtonHoverSurface($Button.BackColor) } else {
        $base=$Button.BackColor
        [Drawing.Color]::FromArgb([int][Math]::Round($base.R*0.88+255*0.12),[int][Math]::Round($base.G*0.88+110*0.12),[int][Math]::Round($base.B*0.88+102*0.12))
    }
    $state=[pscustomobject]@{ Hot=$false; MousePressed=$false; KeyPressed=$false }
    $sync={
        param($sender)
        $active=$state.Hot -and $sender.Enabled -and -not [Windows.Forms.SystemInformation]::HighContrast
        $sender.FlatAppearance.MouseOverBackColor=if ($active) {$surface} else {$idleSurface}
        $sender.FlatAppearance.BorderColor=if ($active -and -not $state.MousePressed -and -not $state.KeyPressed) {$hover} else {$idleBorder}
        $sender.Invalidate()
    }.GetNewClosure()
    $Button.Add_MouseEnter({ param($sender,$eventArgs) $state.Hot=$sender.Enabled; & $sync $sender }.GetNewClosure())
    $Button.Add_MouseLeave({ param($sender,$eventArgs) $state.Hot=$false; & $sync $sender }.GetNewClosure())
    $Button.Add_MouseDown({ param($sender,$eventArgs) $state.MousePressed=$eventArgs.Button -eq [Windows.Forms.MouseButtons]::Left; & $sync $sender }.GetNewClosure())
    $Button.Add_MouseUp({ param($sender,$eventArgs) $state.MousePressed=$false; & $sync $sender }.GetNewClosure())
    $Button.Add_MouseCaptureChanged({ param($sender,$eventArgs) $state.MousePressed=$false; & $sync $sender }.GetNewClosure())
    $Button.Add_KeyDown({ param($sender,$eventArgs) if ($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Space) {$state.KeyPressed=$true; & $sync $sender} }.GetNewClosure())
    $Button.Add_KeyUp({ param($sender,$eventArgs) if ($eventArgs.KeyCode -eq [Windows.Forms.Keys]::Space) {$state.KeyPressed=$false; & $sync $sender} }.GetNewClosure())
    $Button.Add_LostFocus({ param($sender,$eventArgs) $state.KeyPressed=$false; & $sync $sender }.GetNewClosure())
    $Button.Add_EnabledChanged({ param($sender,$eventArgs) if (-not $sender.Enabled) {$state.Hot=$state.MousePressed=$state.KeyPressed=$false}; & $sync $sender }.GetNewClosure())
    $Button.Add_SystemColorsChanged({ param($sender,$eventArgs) & $sync $sender }.GetNewClosure())
}

function Show-FatalMessage([string]$Message, [bool]$AllowRestart = $true) {
    $diagnosticSaved = $false
    $diagDir = $null
    $diagPath = $null
    try {
        $diagDir = Join-Path $env:LOCALAPPDATA 'Lenovo Boot Menu Tray\Diagnostics'
        if (-not (Test-Path -LiteralPath $diagDir)) { [void](New-Item -ItemType Directory -Path $diagDir -Force) }
        $diagPath = Join-Path $diagDir ("RuntimeError-{0}.txt" -f (Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'))
        $diagText = "Lenovo Boot Selector runtime error`r`nTime: $([datetime]::Now.ToString('o'))`r`n`r`n$Message"
        [System.IO.File]::WriteAllText($diagPath, $diagText, [System.Text.Encoding]::UTF8)
        $diagnosticSaved = $true
    } catch { }

    try {
        $locale = Get-StartupRecoveryLocale
        Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
        Add-Type -AssemblyName System.Drawing -ErrorAction Stop

        $isAlreadyRunning = (-not $AllowRestart)
        $form = New-Object System.Windows.Forms.Form
        $form.Text = 'Lenovo Boot Selector'
        $form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
        $form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
        $form.MaximizeBox = $false
        $form.MinimizeBox = $false
        $form.ShowInTaskbar = $false
        $form.ShowIcon = $true
        $form.TopMost = $true
        $form.ClientSize = New-Object System.Drawing.Size(560, 242)
        $form.BackColor = [System.Drawing.Color]::FromArgb(24, 24, 24)
        $form.ForeColor = [System.Drawing.Color]::FromArgb(238, 238, 238)
        $form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::Dpi
        $form.Tag = 'close'

        $iconPath = Join-Path $PSScriptRoot 'LenovoBootMenuTray.ico'
        if (Test-Path -LiteralPath $iconPath) {
            try { $form.Icon = New-Object System.Drawing.Icon($iconPath) } catch { }
        }

        $accent = New-Object System.Windows.Forms.Panel
        $accent.Location = New-Object System.Drawing.Point(0, 0)
        $accent.Size = New-Object System.Drawing.Size(5, 242)
        $accent.BackColor = [System.Drawing.Color]::FromArgb(225, 37, 27)
        $form.Controls.Add($accent)

        if ('LenovoStatusIcon' -as [type]) {
            $badgeKind = if ($isAlreadyRunning) { [LenovoStatusKind]::Info } else { [LenovoStatusKind]::Error }
            $badge = [LenovoStatusIcon]::new($badgeKind,24,38)
        } else {
            # Emergency fallback: the embedded native assembly may itself have failed.
            $badge = New-Object System.Windows.Forms.Label
            $badge.Text = '!'
            $badge.Font = New-Object System.Drawing.Font('Segoe UI Semibold',18.0,[Drawing.FontStyle]::Bold)
            $badge.ForeColor = [System.Drawing.Color]::FromArgb(225,37,27)
        }
        $badge.Location = New-Object System.Drawing.Point(24, 28)
        $badge.Size = New-Object System.Drawing.Size(38, 38)
        $badge.TextAlign = [System.Drawing.ContentAlignment]::MiddleCenter
        $badge.BackColor = [System.Drawing.Color]::FromArgb(40, 40, 40)
        $form.Controls.Add($badge)

        $title = New-Object System.Windows.Forms.Label
        $title.Location = New-Object System.Drawing.Point(78, 24)
        $title.Size = New-Object System.Drawing.Size(452, 28)
        $title.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 11.0, [System.Drawing.FontStyle]::Bold)
        $title.ForeColor = [System.Drawing.Color]::White
        $title.Text = $(if ($isAlreadyRunning) { Get-LocalizedStringCore -Key 'Startup.AlreadyRunningTitle' -Locale $locale } else { Get-LocalizedStringCore -Key 'Startup.FailedTitle' -Locale $locale })
        $badge.AccessibleRole = [Windows.Forms.AccessibleRole]::StaticText
        $badge.AccessibleName = $title.Text
        $form.Controls.Add($title)

        $body = New-Object System.Windows.Forms.Label
        $body.Location = New-Object System.Drawing.Point(78, 60)
        $body.Size = New-Object System.Drawing.Size(452, 70)
        $body.Font = New-Object System.Drawing.Font('Segoe UI', 9.0, [System.Drawing.FontStyle]::Regular)
        $body.ForeColor = [System.Drawing.Color]::FromArgb(210, 210, 210)
        if ($isAlreadyRunning) {
            $body.Text = Get-LocalizedStringCore -Key 'Startup.AlreadyRunningBody' -Locale $locale
        }
        elseif ($diagnosticSaved) {
            $body.Text = Get-LocalizedStringCore -Key 'Startup.FailedSavedBody' -Locale $locale
        }
        else {
            $body.Text = Get-LocalizedStringCore -Key 'Startup.FailedNoDiagnosticBody' -Locale $locale
        }
        $form.Controls.Add($body)

        $diagLabel = New-Object System.Windows.Forms.Label
        $diagLabel.Location = New-Object System.Drawing.Point(78, 136)
        $diagLabel.Size = New-Object System.Drawing.Size(452, 24)
        $diagLabel.Font = New-Object System.Drawing.Font('Segoe UI', 8.0, [System.Drawing.FontStyle]::Regular)
        $diagLabel.ForeColor = [System.Drawing.Color]::FromArgb(145, 145, 145)
        if ($diagnosticSaved -and $diagPath) {
            $diagLabel.Text = Get-LocalizedStringCore -Key 'Startup.DiagnosticFile' -Locale $locale -Values @{ Name=(Split-Path -Leaf $diagPath) }
        }
        elseif (-not $isAlreadyRunning) {
            $diagLabel.Text = Get-LocalizedStringCore -Key 'Startup.NoDiagnosticFile' -Locale $locale
        }
        $form.Controls.Add($diagLabel)

        # The recovery path must not depend on successful embedded-type initialization.
        $buttonBar = if ('LenovoSatinChromePanel' -as [type]) { New-Object LenovoSatinChromePanel } else { New-Object System.Windows.Forms.Panel }
        $buttonBar.Location = New-Object System.Drawing.Point(5, 178)
        $buttonBar.Size = New-Object System.Drawing.Size(555, 64)
        $buttonBar.BackColor = [System.Drawing.Color]::FromArgb(31, 31, 31)
        $form.Controls.Add($buttonBar)

        $closeButton = if ('LenovoFocusButton' -as [type]) { New-Object LenovoFocusButton } else { New-Object System.Windows.Forms.Button }
        $closeButton.Text = Get-LocalizedStringCore -Key 'Common.Close' -Locale $locale
        $closeButton.Location = New-Object System.Drawing.Point(433, 16)
        $closeButton.Size = New-Object System.Drawing.Size(100, 32)
        $closeButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $closeButton.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(86, 86, 86)
        $closeButton.BackColor = [System.Drawing.Color]::FromArgb(45, 45, 45)
        $closeButton.ForeColor = [System.Drawing.Color]::White
        $closeButton.Font = New-Object System.Drawing.Font('Segoe UI', 9.0)
        $closeButton.Add_Click({ $form.Tag = 'close'; $form.Close() })
        Connect-StartupRecoveryActionHover -Button $closeButton
        $buttonBar.Controls.Add($closeButton)
        $form.CancelButton = $closeButton

        $diagnosticButton = if ('LenovoFocusButton' -as [type]) { New-Object LenovoFocusButton } else { New-Object System.Windows.Forms.Button }
        $diagnosticButton.Text = Get-LocalizedStringCore -Key 'Startup.OpenDiagnostics' -Locale $locale
        $diagnosticButton.Location = New-Object System.Drawing.Point(279, 16)
        $diagnosticButton.Size = New-Object System.Drawing.Size(142, 32)
        $diagnosticButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $diagnosticButton.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(86, 86, 86)
        $diagnosticButton.BackColor = [System.Drawing.Color]::FromArgb(45, 45, 45)
        $diagnosticButton.ForeColor = [System.Drawing.Color]::White
        $diagnosticButton.Font = New-Object System.Drawing.Font('Segoe UI', 9.0)
        $diagnosticButton.Enabled = [bool]($diagnosticSaved -and $diagDir)
        $diagnosticButton.Add_Click({
            try { Start-Process -FilePath 'explorer.exe' -ArgumentList ('"{0}"' -f $diagDir) | Out-Null } catch { }
        })
        Connect-StartupRecoveryActionHover -Button $diagnosticButton
        $buttonBar.Controls.Add($diagnosticButton)

        $retryButton = if ('LenovoFocusButton' -as [type]) { New-Object LenovoFocusButton } else { New-Object System.Windows.Forms.Button }
        $retryButton.Text = Get-LocalizedStringCore -Key 'Startup.Retry' -Locale $locale
        $retryButton.Location = New-Object System.Drawing.Point(125, 16)
        $retryButton.Size = New-Object System.Drawing.Size(142, 32)
        $retryButton.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
        $retryButton.FlatAppearance.BorderColor = [System.Drawing.Color]::FromArgb(225, 37, 27)
        $retryButton.BackColor = [System.Drawing.Color]::FromArgb(64, 31, 29)
        $retryButton.ForeColor = [System.Drawing.Color]::White
        $retryButton.Font = New-Object System.Drawing.Font('Segoe UI Semibold', 9.0, [System.Drawing.FontStyle]::Bold)
        $launcherAvailable = Test-Path -LiteralPath (Join-Path $PSScriptRoot 'Start-LenovoBootMenuTray.vbs')
        $retryButton.Enabled = [bool]($AllowRestart -and -not $isAlreadyRunning -and $launcherAvailable)
        $retryButton.Add_Click({ $form.Tag = 'retry'; $form.Close() })
        Connect-StartupRecoveryActionHover -Button $retryButton
        $buttonBar.Controls.Add($retryButton)

        if ($retryButton.Enabled) { $form.AcceptButton = $retryButton } else { $form.AcceptButton = $closeButton }
        [void]$form.ShowDialog()
        $action = [string]$form.Tag
        $form.Dispose()
        return $action
    }
    catch {
        # Fallback remains owner-bound and taskbar-silent. If WinForms itself is
        # unavailable, fall back to stderr without creating a visible console.
        try {
            Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
            $owner = New-Object System.Windows.Forms.Form
            $owner.ShowInTaskbar = $false
            $owner.Opacity = 0
            $owner.Size = New-Object System.Drawing.Size(1, 1)
            $owner.StartPosition = [System.Windows.Forms.FormStartPosition]::Manual
            $owner.Location = New-Object System.Drawing.Point(-32000, -32000)
            $owner.Show()
            [System.Windows.Forms.MessageBox]::Show(
                $owner,
                (Get-LocalizedStringCore -Key 'Startup.FallbackError' -Locale $locale),
                'Lenovo Boot Selector',
                [System.Windows.Forms.MessageBoxButtons]::OK,
                [System.Windows.Forms.MessageBoxIcon]::Error
            ) | Out-Null
            $owner.Close()
            $owner.Dispose()
        }
        catch {
            Write-Error $Message
        }
        return 'close'
    }
}
