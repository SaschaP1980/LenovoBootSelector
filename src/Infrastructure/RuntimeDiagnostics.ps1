function Get-RuntimeDiagnosticRole {
    if ($BackgroundRefresh) { return 'background-refresh' }
    if ($UpdateCheck) { return 'update-check' }
    if ($UpdatePrepare) { return 'update-prepare' }
    return 'tray'
}

function ConvertTo-RuntimeDiagnosticText {
    param([AllowNull()][string]$Text)
    if ($null -eq $Text) { return $null }
    $result = [string]$Text
    $pairs = @(
        @([string]$env:LOCALAPPDATA, '%LOCALAPPDATA%'),
        @([string]$env:USERPROFILE, '%USERPROFILE%'),
        @([string]$env:USERNAME, '<user>'),
        @([string]$env:COMPUTERNAME, '<computer>')
    )
    foreach ($pair in $pairs) {
        if (-not [string]$pair[0]) { continue }
        $result = [regex]::Replace($result, [regex]::Escape([string]$pair[0]), [string]$pair[1], [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    }
    return $result
}

function New-RuntimeDiagnosticData {
    param([hashtable]$Values)
    $result = [ordered]@{}
    if (-not $Values) { return $result }
    foreach ($key in @($Values.Keys)) {
        if (-not $key) { continue }
        $value = $Values[$key]
        if ($null -eq $value) { continue }
        if ($value -is [string]) { $value = ConvertTo-RuntimeDiagnosticText -Text $value }
        $result[[string]$key] = $value
    }
    return $result
}

function Initialize-RuntimeDiagnostics {
    try {
        $candidate = ([string]$script:InheritedRuntimeSessionId).Trim()
        if ($candidate) { $candidate = ($candidate -replace '[^A-Za-z0-9-]', '') }
        $hasParentSession = [bool]$candidate
        if (-not $candidate) { $candidate = [guid]::NewGuid().ToString('D') }

        $script:RuntimeSessionId = $candidate
        $script:RuntimeSessionStartedUtc = [datetime]::UtcNow
        $script:RuntimeSessionDir = Join-Path $script:RuntimeDiagnosticsRoot $candidate
        # Each process owns a unique append file; inherited workers retain the parent session ID.
        $script:RuntimeEventsPath = Join-Path $script:RuntimeSessionDir ('runtime-'+[guid]::NewGuid().ToString('N')+'.jsonl')
        if (-not (Test-Path -LiteralPath $script:RuntimeSessionDir)) {
            [void](New-Item -ItemType Directory -Path $script:RuntimeSessionDir -Force)
        }
        $script:RuntimeDiagnosticsAvailable = $true

        # Retention is deliberately conservative and best-effort. A diagnosis must
        # never prevent the tray from starting or a boot action from completing.
        try {
            $cutoff = [datetime]::UtcNow.AddDays(-30)
            foreach ($dir in @(Get-ChildItem -LiteralPath $script:RuntimeDiagnosticsRoot -Directory -ErrorAction SilentlyContinue)) {
                if ($dir.FullName -eq $script:RuntimeSessionDir) { continue }
                if ($dir.LastWriteTimeUtc -lt $cutoff) {
                    Remove-Item -LiteralPath $dir.FullName -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        } catch { }

        Write-RuntimeDiagnosticEvent -Event $(if ($BackgroundRefresh) { 'BACKGROUND_WORKER_STARTED' } elseif ($UpdateCheck) { 'UPDATE_CHECK_WORKER_STARTED' } elseif ($UpdatePrepare) { 'UPDATE_PREPARE_WORKER_STARTED' } else { 'SESSION_STARTED' }) -Stage 'startup' -Success $true -Data (New-RuntimeDiagnosticData @{
            role = (Get-RuntimeDiagnosticRole)
            parentSession = $hasParentSession
        })
    }
    catch {
        $script:RuntimeDiagnosticsAvailable = $false
    }
}

function Write-RuntimeDiagnosticEvent {
    param(
        [Parameter(Mandatory=$true)][string]$Event,
        [string]$Stage = '',
        [AllowNull()][object]$Success = $null,
        [AllowNull()][object]$DurationMs = $null,
        [AllowNull()]$ErrorRecord = $null,
        [AllowNull()]$Data = $null,
        [ValidateSet('info','warning','error')][string]$Level = 'info'
    )

    if (-not $script:RuntimeDiagnosticsAvailable -or -not $script:RuntimeEventsPath) { return }
    try {
        $record = [ordered]@{
            utc = [datetime]::UtcNow.ToString('o')
            sessionId = $script:RuntimeSessionId
            appVersion = $script:AppVersion
            processId = $PID
            role = (Get-RuntimeDiagnosticRole)
            event = $Event
            stage = $Stage
            level = $Level
        }
        if ($null -ne $Success) { $record.success = [bool]$Success }
        if ($null -ne $DurationMs) { $record.durationMs = [int64]$DurationMs }

        if ($ErrorRecord) {
            $exception = $null
            if ($ErrorRecord -is [System.Management.Automation.ErrorRecord]) { $exception = $ErrorRecord.Exception }
            elseif ($ErrorRecord -is [System.Exception]) { $exception = $ErrorRecord }
            elseif ($ErrorRecord.Exception) { $exception = $ErrorRecord.Exception }
            if ($exception) {
                $record.errorClass = $exception.GetType().FullName
                $record.errorMessage = ConvertTo-RuntimeDiagnosticText -Text ([string]$exception.Message)
            }
            else {
                $record.errorClass = 'UnknownError'
                $record.errorMessage = ConvertTo-RuntimeDiagnosticText -Text ([string]$ErrorRecord)
            }
            $script:RuntimeDiagnosticsErrorCount++
        }

        if ($Data) { $record.data = $Data }
        $json = $record | ConvertTo-Json -Depth 10 -Compress

        # A process-local shard prevents independent append offsets from overwriting
        # another process's record. Readers may snapshot it; no mutex, wait or retry.
        try {
            $bytes=[Text.UTF8Encoding]::new($false).GetBytes($json+[Environment]::NewLine)
            $stream=[IO.File]::Open($script:RuntimeEventsPath,[IO.FileMode]::Append,[IO.FileAccess]::Write,[IO.FileShare]::Read)
            try {$stream.Write($bytes,0,$bytes.Length)}
            finally {$stream.Dispose()}
        }
        catch { }
    }
    catch { }
}


function Get-RuntimeDiagnosticBrokerSummary {
    $present = [bool](Test-TaskBrokerInstallationPresent)
    if (-not $present) {
        return [ordered]@{
            present = $false
            metadataReadable = $false
            compatible = $false
        }
    }

    $meta = $null
    try {
        $text = [System.IO.File]::ReadAllText($script:TaskBrokerMetadataPath,[System.Text.Encoding]::UTF8)
        $meta = $text | ConvertFrom-Json
    }
    catch {
        return [ordered]@{
            present = $true
            metadataReadable = $false
            compatible = $false
        }
    }

    $compatible = [bool](Test-TaskBrokerMetadataCompatible)
    $targets = @()
    foreach ($target in @($meta.targets)) {
        $targets += [ordered]@{
            guid = [string]$target.guid
            taskName = [string]$target.taskName
            defaultTaskName = [string]$target.defaultTaskName
        }
    }
    return [ordered]@{
        present = $true
        metadataReadable = $true
        compatible = $compatible
        version = [string]$meta.version
        boundaryContract = [string]$meta.boundaryContract
        installedUtc = [string]$meta.installedUtc
        managerRefreshTask = [string]$meta.managerRefreshTask
        firmwareRefreshTask = [string]$meta.firmwareRefreshTask
        defaultClearTask = [string]$meta.defaultClearTask
        defaultRestoreTask = [string]$meta.defaultRestoreTask
        defaultRestoreDelaySeconds = $meta.defaultRestoreDelaySeconds
        targetCount = @($targets).Count
        targets = @($targets)
    }
}
# Read a bounded tail of each canonical process shard (including the legacy
# shared runtime.jsonl). Export only complete, parsed events with the expected
# session identity. Never repair, copy raw malformed data or mutate old logs.
function Read-RuntimeDiagnosticSessionSnapshot {
    param([string]$Path,[string]$SessionId,[int]$MaxBytes=2097152)
    $records=[Collections.Generic.List[object]]::new()
    $malformed=0;$skipped=0;$readBytes=0;$truncated=$false
    $lastScene=[datetime]::MinValue;$lastAttempt=''
    try {
        $directory=Get-Item -LiteralPath $Path -ErrorAction Stop
        if(-not $directory.PSIsContainer -or ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint)){throw 'Invalid diagnostic session directory'}
        $files=@(Get-ChildItem -LiteralPath $Path -File -ErrorAction Stop |
            Where-Object {$_.Name -cmatch '^runtime(?:-[0-9a-f]{32})?\.jsonl$'} |
            Sort-Object -Property @{Expression='LastWriteTimeUtc';Descending=$true},Name)
        if($files.Count -gt 512){$skipped+=$files.Count-512;$truncated=$true;$files=@($files|Select-Object -First 512)}
        foreach($file in $files){
            if($readBytes -ge $MaxBytes -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)){$skipped++;$truncated=$true;continue}
            try{
                $stream=[IO.File]::Open($file.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                try{
                    $length=$stream.Length
                    $count=[int][Math]::Min([long]($MaxBytes-$readBytes),$length)
                    $offset=$length-$count
                    if($offset -gt 0){$truncated=$true;[void]$stream.Seek($offset,[IO.SeekOrigin]::Begin)}
                    $bytes=[byte[]]::new($count);$read=0
                    while($read -lt $count){
                        $n=$stream.Read($bytes,$read,$count-$read)
                        if($n -le 0){$truncated=$true;break}
                        $read+=$n
                    }
                    $readBytes+=$read
                }finally{$stream.Dispose()}
                if(-not $read){continue}
                $decoded=[Text.UTF8Encoding]::new($false).GetString($bytes,0,$read)
                $parts=$decoded.Split([char]10)
                $first=if($offset -gt 0){1}else{0}
                # An active writer may not yet have completed the final line.
                if($parts[$parts.Length-1]){$malformed++;$truncated=$true}
                for($i=$first;$i -lt ($parts.Length-1);$i++){
                    $line=$parts[$i].TrimEnd([char]13)
                    if(-not $line){continue}
                    try{
                        if($line.IndexOf([char]0xfffd) -ge 0){throw 'Invalid log encoding'}
                        $event=$line|ConvertFrom-Json -ErrorAction Stop
                        $utc=[datetime]::MinValue
                        if(-not $event -or $event.sessionId -cne $SessionId -or $event.event -isnot [string] -or
                            -not $event.event -or $event.level -cnotin @('info','warning','error') -or
                            -not [datetime]::TryParseExact([string]$event.utc,'o',[Globalization.CultureInfo]::InvariantCulture,[Globalization.DateTimeStyles]::RoundtripKind,[ref]$utc)){
                            throw 'Invalid diagnostic event'
                        }
                        $utc=$utc.ToUniversalTime()
                        $isScene=($event.event -cin @('SCENE_EXECUTION','SCENE_EXECUTION_OBSERVATION') -and [string]$event.data.requestId -cmatch '^[0-9a-f]{32}$')
                        if($isScene -and $utc -ge $lastScene){$lastScene=$utc;$lastAttempt=[string]$event.data.requestId}
                        $priority=if($isScene){2}elseif($event.event -match '^(RESTART_|SHUTDOWN_|BOOTNEXT_|DEFAULT_TARGET_)'){1}else{0}
                        # Normalize parsed records so permissive legacy JSON syntax
                        # cannot reappear as invalid JSONL in the exported archive.
                        $line=ConvertTo-Json -InputObject $event -Depth 20 -Compress
                        $records.Add([pscustomobject]@{
                            Line=$line;Utc=$utc;SessionId=$SessionId;Source=$file.Name;Ordinal=$i;Priority=$priority
                            Level=$event.level;Bytes=([Text.Encoding]::UTF8.GetByteCount($line)+2)
                        })
                    }catch{$malformed++}
                }
            }catch{$skipped++;$truncated=$true}
        }
    }catch{$skipped++;$truncated=$true}
    return [pscustomobject]@{
        SessionId=$SessionId;Records=@($records.ToArray());Malformed=$malformed;SkippedFiles=$skipped
        ReadBytes=$readBytes;Truncated=$truncated;LastSceneUtc=$lastScene;LastAttemptId=$lastAttempt
    }
}

# Keep the public four-entry ZIP schema. Read only retained canonical session
# folders, include at most one previous scene-bearing session and disclose
# incomplete scans/exports rather than claim that missing evidence was recovered.
function New-RuntimeDiagnosticExportSnapshot {
    $current=Read-RuntimeDiagnosticSessionSnapshot -Path $script:RuntimeSessionDir -SessionId $script:RuntimeSessionId
    $prior=$null;$scanned=0;$historyBytes=0;$historyLimited=$false
    try{
        $cutoff=[datetime]::UtcNow.AddDays(-30)
        $dirs=@(Get-ChildItem -LiteralPath $script:RuntimeDiagnosticsRoot -Directory -ErrorAction Stop |
            Where-Object {$_.Name -cne $script:RuntimeSessionId -and $_.LastWriteTimeUtc -ge $cutoff -and
                $_.Name -match '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' -and
                -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint)} |
            Sort-Object -Property @{Expression='LastWriteTimeUtc';Descending=$true},Name)
        foreach($dir in $dirs){
            if($scanned -ge 128 -or $historyBytes -ge 33554432){$historyLimited=$true;break}
            $snapshot=Read-RuntimeDiagnosticSessionSnapshot -Path $dir.FullName -SessionId $dir.Name -MaxBytes ([int][Math]::Min(2097152,33554432-$historyBytes))
            $scanned++;$historyBytes+=$snapshot.ReadBytes
            if($snapshot.Truncated){$historyLimited=$true}
            if($snapshot.LastAttemptId -and (-not $prior -or $snapshot.LastSceneUtc -gt $prior.LastSceneUtc)){$prior=$snapshot}
        }
    }catch{$historyLimited=$true}
    $journal=[ordered]@{status='Unreadable';recoveryRequired=$true;record=$null}
    try{
        $context=Get-SceneExecutionJournalContext -Path (Join-Path $script:SettingsDir 'scene-execution.json')
        $journal.status=[string]$context.Status
        $journal.recoveryRequired=[bool]$context.RecoveryRequired
        if($context.Status -ceq 'Loaded'){$journal.record=$context.Record}
    }catch{}
    $all=@($current.Records)
    if($prior){$all+=@($prior.Records)}
    $chosen=[Collections.Generic.List[object]]::new();$bytes=0;$omitted=0
    # Prefer scene and associated writer/power events when the bounded ZIP
    # would otherwise exclude them. Sort the chosen events chronologically.
    foreach($r in @($all|Sort-Object -Property @{Expression='Priority';Descending=$true},@{Expression='Utc';Descending=$true},SessionId,Source,Ordinal)){
        if($bytes+$r.Bytes -gt 1572864){$omitted++;continue}
        $chosen.Add($r);$bytes+=$r.Bytes
    }
    $ordered=@($chosen.ToArray()|Sort-Object -Property Utc,SessionId,Source,Ordinal)
    $currentCount=@($ordered|Where-Object {$_.SessionId -ceq $current.SessionId}).Count
    $priorCount=if($prior){@($ordered|Where-Object {$_.SessionId -ceq $prior.SessionId}).Count}else{0}
    $malformed=$current.Malformed
    $skipped=$current.SkippedFiles
    if($prior){$malformed+=$prior.Malformed;$skipped+=$prior.SkippedFiles}
    $meta=[ordered]@{
        schemaVersion=1;currentSessionId=$current.SessionId
        priorSessionId=$(if($prior){$prior.SessionId}else{$null})
        priorAttemptId=$(if($prior){$prior.LastAttemptId}else{$null})
        currentAttemptId=$(if($current.LastAttemptId){$current.LastAttemptId}else{$null})
        journal=$journal;historyScannedSessions=$scanned;historyScannedBytes=$historyBytes
        historyScanLimited=$historyLimited;malformedRecords=$malformed;skippedFiles=$skipped
        omittedRecords=$omitted;exportedRecords=$ordered.Count;currentRecords=$currentCount;priorRecords=$priorCount
        truncated=[bool]($current.Truncated -or ($prior -and $prior.Truncated) -or $historyLimited -or $omitted)
    }
    return [pscustomobject]@{
        Lines=[string[]]@($ordered|ForEach-Object {$_.Line})
        ErrorCount=@($ordered|Where-Object {$_.Level -ceq 'error'}).Count
        Meta=$meta
    }
}

function Export-RuntimeDiagnosticPackage {
    param([string]$Reason = 'manual')

    if (-not $script:RuntimeDiagnosticsAvailable -or -not $script:RuntimeSessionId) {
        throw 'Für diese Sitzung sind keine Runtime-Diagnosedaten verfügbar.'
    }

    $exportRoot = Join-Path $env:LOCALAPPDATA 'Lenovo Boot Menu Tray\Diagnostics'
    if (-not (Test-Path -LiteralPath $exportRoot)) { [void](New-Item -ItemType Directory -Path $exportRoot -Force) }
    $stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
    $shortSession = if ($script:RuntimeSessionId.Length -ge 8) { $script:RuntimeSessionId.Substring(0,8) } else { $script:RuntimeSessionId }
    $zipPath = Join-Path $exportRoot ("Lenovo-Boot-Selector-Diagnostics-{0}-{1}.zip" -f $stamp,$shortSession)
    $stage = Join-Path ([System.IO.Path]::GetTempPath()) ("LenovoBootSelectorDiag-{0}" -f ([guid]::NewGuid().ToString('N')))

    Write-RuntimeDiagnosticEvent -Event 'DIAGNOSTIC_EXPORT_REQUESTED' -Stage 'diagnostics' -Success $true -Data (New-RuntimeDiagnosticData @{ reason = $Reason; outputName = [System.IO.Path]::GetFileName($zipPath) })

    try {
        [void](New-Item -ItemType Directory -Path $stage -Force)
        $snapshot=New-RuntimeDiagnosticExportSnapshot
        [IO.File]::WriteAllLines((Join-Path $stage 'runtime.jsonl'),$snapshot.Lines,[Text.UTF8Encoding]::new($false))

        $environment = [ordered]@{
            exportedUtc = [datetime]::UtcNow.ToString('o')
            sessionId = $script:RuntimeSessionId
            sessionStartedUtc = $script:RuntimeSessionStartedUtc.ToString('o')
            appVersion = $script:AppVersion
            taskBrokerSchemaSupported = @($script:SupportedTaskBrokerVersions)
            osVersion = [Environment]::OSVersion.VersionString
            os64Bit = [Environment]::Is64BitOperatingSystem
            process64Bit = [Environment]::Is64BitProcess
            powershellVersion = $PSVersionTable.PSVersion.ToString()
            clrVersion = [Environment]::Version.ToString()
            role = (Get-RuntimeDiagnosticRole)
            lastBackgroundRefreshTiming = $(if ($script:BackgroundRefreshState) { $script:BackgroundRefreshState.LastTiming } else { $null })
            sceneDiagnostics = $snapshot.Meta
        }
        [System.IO.File]::WriteAllText((Join-Path $stage 'environment.json'), ($environment | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))

        $broker = Get-RuntimeDiagnosticBrokerSummary
        [System.IO.File]::WriteAllText((Join-Path $stage 'task-broker-summary.json'), ($broker | ConvertTo-Json -Depth 10), (New-Object System.Text.UTF8Encoding($false)))

        $eventCount=$snapshot.Meta.exportedRecords
        $errorCount=$snapshot.ErrorCount
        $summary = @(
            'Lenovo Boot Selector – Runtime-Diagnose',
            "App-Version: $($script:AppVersion)",
            "Session: $($script:RuntimeSessionId)",
            "Sitzungsstart (UTC): $($script:RuntimeSessionStartedUtc.ToString('o'))",
            "Export (UTC): $([datetime]::UtcNow.ToString('o'))",
            "Grund: $Reason",
            "Events: $eventCount",
            "Fehler-Events: $errorCount",
            "Aktuelle Sitzung: $($snapshot.Meta.currentRecords) Events",
            "Vorherige Szenensitzung: $($snapshot.Meta.priorRecords) Events",
            "Ungültige Einträge: $($snapshot.Meta.malformedRecords)",
            "Übersprungene Dateien: $($snapshot.Meta.skippedFiles)",
            "Ausgelassene gültige Einträge: $($snapshot.Meta.omittedRecords)",
            "Begrenzte oder unvollständige Erfassung: $($snapshot.Meta.truncated)",
            '',
            'Enthalten sind die aktuelle Runtime-Sitzung, maximal eine vorherige Szenensitzung sowie validierte Journal- und technische Metadaten. Fehlende Nachweise werden nicht rekonstruiert.',
            'Benutzername, Rechnername und TaskBroker-userSid werden nicht exportiert.'
        ) -join "`r`n"
        [System.IO.File]::WriteAllText((Join-Path $stage 'summary.txt'), $summary, (New-Object System.Text.UTF8Encoding($false)))

        Add-Type -AssemblyName System.IO.Compression.FileSystem -ErrorAction SilentlyContinue
        if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
        [System.IO.Compression.ZipFile]::CreateFromDirectory($stage, $zipPath, [System.IO.Compression.CompressionLevel]::Optimal, $false)
        $script:LastRuntimeDiagnosticPackage = $zipPath
        return $zipPath
    }
    finally {
        try { if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue } } catch { }
    }
}

function Show-DiagnosticPackageInExplorer {
    param([Parameter(Mandatory=$true)][string]$Path)

    try {
        if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw 'Das Diagnosepaket ist nicht mehr vorhanden.' }
        $explorer = Join-Path $env:WINDIR 'explorer.exe'
        if (-not (Test-Path -LiteralPath $explorer -PathType Leaf)) { $explorer = 'explorer.exe' }
        $safePath = $Path.Replace('"','')
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $explorer
        $psi.Arguments = ('/select,"{0}"' -f $safePath)
        $psi.UseShellExecute = $true
        [void][System.Diagnostics.Process]::Start($psi)
        Write-RuntimeDiagnosticEvent -Event 'DIAGNOSTIC_REVEAL' -Stage 'diagnostics' -Success $true -Data (New-RuntimeDiagnosticData @{ outputName = [System.IO.Path]::GetFileName($Path) })
        return $true
    }
    catch {
        Write-RuntimeDiagnosticEvent -Event 'DIAGNOSTIC_REVEAL' -Stage 'diagnostics' -Success $false -ErrorRecord $_ -Data (New-RuntimeDiagnosticData @{ outputName = [System.IO.Path]::GetFileName($Path) }) -Level warning
        return $false
    }
}
