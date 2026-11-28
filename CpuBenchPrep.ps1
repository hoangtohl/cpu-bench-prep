<#
.SYNOPSIS
    Prepare any Windows 10/11 PC for a CPU benchmark.

.DESCRIPTION
    Closes every application running in the current user's desktop session, except:
      - Windows core / shell / input / driver helpers (anything under %WINDIR% is kept
        unless it is on the small "safe to close" list below)
      - benchmark tools (Cinebench, Geekbench, 3DMark, Prime95, y-cruncher, OCCT, AIDA64...)
      - hardware monitors (HWiNFO, CPU-Z, Core Temp, Afterburner...)  -> close with -CloseMonitors
      - remote-access tools (RustDesk, AnyDesk, TeamViewer, Parsec...)   -> close with -CloseRemoteTools
      - this script's own console chain, and an OpenClaw Gateway (plus its children) if present
      - anything you list with -Keep

    Services and processes of other users / SYSTEM are never touched.
    Nothing is changed permanently: closed apps come back when reopened or after reboot.
    -StopServices and -HighPerformance are recorded and undone with -Restore.

.EXAMPLE
    .\CpuBenchPrep.ps1 -DryRun                      # list what would be closed
    .\CpuBenchPrep.ps1                              # close apps (asks for confirmation)
    .\CpuBenchPrep.ps1 -StopServices -HighPerformance -Keep "obs64,spotify"
    .\CpuBenchPrep.ps1 -Restore                     # restart services + previous power plan
#>
[CmdletBinding()]
param(
    [switch]$DryRun,
    [switch]$Force,
    [string[]]$Keep = @(),
    [switch]$StopServices,
    [switch]$HighPerformance,
    [switch]$Restore,
    [switch]$CloseMonitors,
    [switch]$CloseRemoteTools,
    [switch]$NoPause,
    [switch]$NoElevate
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Pause-IfNeeded {
    if (-not $NoPause) {
        Write-Host ''
        [void](Read-Host 'Press Enter to close this window')
    }
}

# ---------------------------------------------------------------------------
# Elevation: admin rights are needed to close elevated apps and stop services.
# ---------------------------------------------------------------------------
if (-not $DryRun -and -not $NoElevate -and -not (Test-IsAdministrator)) {
    $hostExe = (Get-Process -Id $PID).Path
    $argList = @('-NoLogo', '-NoProfile', '-ExecutionPolicy', 'Bypass',
                 '-File', ('"{0}"' -f $PSCommandPath), '-NoElevate')
    foreach ($name in 'Force', 'StopServices', 'HighPerformance', 'Restore',
                      'CloseMonitors', 'CloseRemoteTools', 'NoPause') {
        if ($PSBoundParameters.ContainsKey($name) -and $PSBoundParameters[$name]) { $argList += "-$name" }
    }
    if ($Keep.Count -gt 0) { $argList += @('-Keep', ('"{0}"' -f ($Keep -join ','))) }

    try {
        Start-Process -FilePath $hostExe -Verb RunAs -ArgumentList ($argList -join ' ') | Out-Null
    }
    catch {
        Write-Host ''
        Write-Host 'UAC was cancelled. Nothing was changed.' -ForegroundColor Yellow
        Write-Host 'Tip: add -NoElevate to run without admin (elevated apps will be skipped).' -ForegroundColor DarkGray
        Pause-IfNeeded
        exit 1
    }
    exit 0
}

$isAdmin = Test-IsAdministrator

# ---------------------------------------------------------------------------
# Logging + restore state
# ---------------------------------------------------------------------------
$dataDir = Join-Path $env:LOCALAPPDATA 'CpuBenchPrep'
if (-not (Test-Path -LiteralPath $dataDir)) { New-Item -ItemType Directory -Path $dataDir -Force | Out-Null }
$statePath = Join-Path $dataDir 'restore-state.json'
$logPath = Join-Path $dataDir ('prep-{0}.log' -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

function Write-Status {
    param(
        [Parameter(Mandatory = $true)][AllowEmptyString()][string]$Text,
        [ConsoleColor]$Color = [ConsoleColor]::Gray
    )
    Write-Host $Text -ForegroundColor $Color
    try { Add-Content -LiteralPath $logPath -Value $Text -Encoding UTF8 } catch {}
}

function Get-ActivePowerScheme {
    $output = (& powercfg.exe /getactivescheme) 2>$null | Out-String
    $match = [regex]::Match($output, '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
    if ($match.Success) { return $match.Value }
    return $null
}

# ---------------------------------------------------------------------------
# -Restore: undo -StopServices / -HighPerformance from the last run.
# ---------------------------------------------------------------------------
if ($Restore) {
    Write-Status '========== CPU BENCHMARK PREP - RESTORE ==========' Cyan
    if (-not (Test-Path -LiteralPath $statePath)) {
        Write-Status 'Nothing to restore (no saved state).' Green
        Pause-IfNeeded
        exit 0
    }

    $state = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
    $restoreFailed = 0

    foreach ($serviceName in @($state.Services)) {
        if (-not $serviceName) { continue }
        try {
            Start-Service -Name $serviceName -ErrorAction Stop
            Write-Status ("Started service: {0}" -f $serviceName) DarkGray
        }
        catch {
            $restoreFailed++
            Write-Status ("FAILED to start {0}: {1}" -f $serviceName, $_.Exception.Message) Red
        }
    }

    if ($state.PowerScheme) {
        & powercfg.exe /setactive $state.PowerScheme 2>$null | Out-Null
        if ($LASTEXITCODE -eq 0) {
            Write-Status ("Power plan restored: {0}" -f $state.PowerScheme) DarkGray
        }
        else {
            $restoreFailed++
            Write-Status 'FAILED to restore the previous power plan.' Red
        }
    }

    if ($restoreFailed -eq 0) {
        Remove-Item -LiteralPath $statePath -Force
        Write-Status 'Restore complete. Closed apps come back when you reopen them or reboot.' Green
    }
    else {
        Write-Status 'Restore finished with errors; state file kept so you can retry.' Yellow
    }
    Pause-IfNeeded
    exit $(if ($restoreFailed -eq 0) { 0 } else { 2 })
}

# ---------------------------------------------------------------------------
# Name lists (base names, no .exe, wildcards allowed, case-insensitive)
# ---------------------------------------------------------------------------

# Never closed, wherever they live.
$criticalNames = @(
    'system', 'idle', 'registry', 'smss', 'csrss', 'wininit', 'winlogon', 'services', 'lsass', 'lsaiso',
    'svchost', 'fontdrvhost', 'dwm', 'logonui', 'memory compression', 'secure system', 'spoolsv',
    'audiodg', 'wudfhost', 'dashost', 'msmpeng', 'nissrv', 'mpdefendercoreservice', 'defender*',
    'mpcmdrun', 'securityhealth*',
    'smartscreen', 'sgrmbroker', 'explorer', 'sihost', 'ctfmon', 'taskhostw', 'runtimebroker',
    'startmenuexperiencehost', 'shellexperiencehost', 'shellhost', 'textinputhost', 'applicationframehost',
    'dllhost', 'conhost', 'openconsole', 'windowsterminal', 'consent', 'useroobebroker',
    'systemsettingsbroker', 'credentialuibroker', 'tabtip', 'chsime',
    # input / audio / graphics driver helpers (touchpad gestures, hotkeys, audio effects)
    'syntp*', 'etd*', 'igfx*', 'rtkaud*', 'rav*64', 'rtkngui*', 'waves*', 'nvdisplay.container',
    'nvcontainer', 'atieclxx', 'atiesrxx', 'amdrsserv', 'jhi_service', 'lms', 'intelcphdcpsvc'
)

# Windows components that are safe to close (they respawn on demand).
$closeableWindowsNames = @(
    'searchhost', 'searchapp', 'widgets', 'widgetboard', 'widgetservice', 'phoneexperiencehost',
    'yourphone', 'crossdeviceresume', 'lockapp', 'backgroundtaskhost', 'gamebar', 'gamebarftserver',
    'mousocoreworker', 'compattelrunner', 'monotificationux'
)
$respawnNames = @(
    'searchhost', 'searchapp', 'widgets', 'widgetboard', 'widgetservice', 'phoneexperiencehost',
    'crossdeviceresume', 'lockapp', 'backgroundtaskhost', 'msedgewebview2', 'mousocoreworker',
    'monotificationux', 'gamebarftserver'
)

$benchmarkNames = @(
    'cinebench*', 'geekbench*', '3dmark*', 'prime95*', 'y-cruncher*', 'occt*', 'aida64*',
    'performancetest*', 'passmark*', 'crystaldiskmark*', 'diskmark*', 'blender*', 'corona*',
    'superposition*', 'furmark*', 'linpack*', 'linx*', 'ycruncher*', 'pcmark*', 'novabench*'
)
$monitorNames = @(
    'hwinfo*', 'cpuz*', 'cpu-z*', 'gpu-z*', 'gpuz*', 'coretemp*', 'hwmonitor*', 'throttlestop*',
    'amdryzenmaster*', 'ryzenmaster*', 'xtu*', 'perftune*', 'msiafterburner*', 'rtss*',
    'encoderserver*', 'openhardwaremonitor*', 'librehardwaremonitor*', 'fancontrol*', 'zentimings*'
)
$remoteNames = @(
    'rustdesk*', 'anydesk*', 'teamviewer*', 'tv_*', 'parsec*', 'sunshine*', 'ultraviewer*',
    'todesk*', 'remoting_*', 'splashtop*', 'srmanager*'
)

$keepPatterns = @(
    $Keep | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } |
        Where-Object { $_ } | ForEach-Object { ($_ -replace '(?i)\.exe$', '').ToLowerInvariant() }
)
$keepPatterns += $benchmarkNames
if (-not $CloseMonitors) { $keepPatterns += $monitorNames }
if (-not $CloseRemoteTools) { $keepPatterns += $remoteNames }

function Test-NameMatch {
    param([string]$BaseName, [string[]]$Patterns)
    foreach ($pattern in $Patterns) {
        if ($BaseName -like $pattern) { return $true }
    }
    return $false
}

function Get-BaseName {
    param([string]$Name)
    return ($Name -replace '(?i)\.exe$', '').ToLowerInvariant()
}

# ---------------------------------------------------------------------------
# Process discovery
# ---------------------------------------------------------------------------
$sessionId = (Get-Process -Id $PID).SessionId
$windowsDir = [Environment]::GetFolderPath('Windows').TrimEnd('\') + '\'

# The desktop user = owner of explorer.exe in this session (works even when UAC
# elevated with a different admin account).
$targetUser = $null
try {
    $explorer = Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" |
        Where-Object { $_.SessionId -eq $sessionId } | Select-Object -First 1
    if ($explorer) {
        $owner = Invoke-CimMethod -InputObject $explorer -MethodName GetOwner
        if ($owner.ReturnValue -eq 0) { $targetUser = '{0}\{1}' -f $owner.Domain, $owner.User }
    }
}
catch {}

function Get-ProtectedIds {
    param([object[]]$Processes)

    $byId = @{}
    $children = @{}
    foreach ($process in $Processes) {
        $id = [int]$process.ProcessId
        $byId[$id] = $process
        $parentId = [int]$process.ParentProcessId
        if (-not $children.ContainsKey($parentId)) { $children[$parentId] = New-Object System.Collections.Generic.List[int] }
        $children[$parentId].Add($id)
    }

    $protected = New-Object 'System.Collections.Generic.HashSet[int]'

    # This script and the console chain that launched it.
    $currentId = $PID
    for ($guard = 0; $currentId -gt 0 -and $guard -lt 64; $guard++) {
        if (-not $protected.Add($currentId)) { break }
        if (-not $byId.ContainsKey($currentId)) { break }
        $currentId = [int]$byId[$currentId].ParentProcessId
    }

    # OpenClaw Gateway (if this PC runs one): launcher chain + every child it spawned.
    $gatewayRoots = @($Processes | Where-Object {
        $cmd = [string]$_.CommandLine
        $cmd -and (
            ($_.Name -ieq 'node.exe' -and $cmd -match '(?i)openclaw.*\bgateway\b') -or
            $cmd -match '(?i)\\\.openclaw\\gateway\.cmd'
        )
    })
    foreach ($root in $gatewayRoots) {
        $currentId = [int]$root.ProcessId
        for ($guard = 0; $currentId -gt 0 -and $guard -lt 64; $guard++) {
            [void]$protected.Add($currentId)
            if (-not $byId.ContainsKey($currentId)) { break }
            $currentId = [int]$byId[$currentId].ParentProcessId
        }
        $queue = New-Object System.Collections.Generic.Queue[int]
        $queue.Enqueue([int]$root.ProcessId)
        $seen = New-Object 'System.Collections.Generic.HashSet[int]'
        while ($queue.Count -gt 0) {
            $id = $queue.Dequeue()
            if (-not $seen.Add($id)) { continue }
            [void]$protected.Add($id)
            if ($children.ContainsKey($id)) { foreach ($childId in $children[$id]) { $queue.Enqueue($childId) } }
        }
    }

    return @{ Ids = $protected; GatewayCount = $gatewayRoots.Count }
}

function Get-Targets {
    $processes = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue)
    $protection = Get-ProtectedIds -Processes $processes

    $ownerById = $null
    if ($isAdmin) {
        $ownerById = @{}
        foreach ($p in @(Get-Process -IncludeUserName -ErrorAction SilentlyContinue)) { $ownerById[[int]$p.Id] = [string]$p.UserName }
    }

    $targets = @()
    foreach ($process in $processes) {
        $id = [int]$process.ProcessId
        if ($process.SessionId -ne $sessionId) { continue }
        if ($protection.Ids.Contains($id)) { continue }

        $base = Get-BaseName ([string]$process.Name)
        if (Test-NameMatch $base $criticalNames) { continue }
        if (Test-NameMatch $base $keepPatterns) { continue }

        $path = [string]$process.ExecutablePath
        if (-not $path) { continue }   # inaccessible = system/protected process
        if ($path.StartsWith($windowsDir, [StringComparison]::OrdinalIgnoreCase) -and
            -not (Test-NameMatch $base $closeableWindowsNames)) { continue }

        if ($null -ne $ownerById) {
            $owner = $ownerById[$id]
            if (-not $owner) { continue }
            if ($targetUser -and $owner -ine $targetUser) { continue }
        }

        $targets += $process
    }

    return @{ Targets = $targets; GatewayCount = $protection.GatewayCount }
}

# ---------------------------------------------------------------------------
# Plan
# ---------------------------------------------------------------------------
Write-Status '==============================================' Cyan
Write-Status ' CPU BENCHMARK PREP - CLOSE BACKGROUND APPS' Cyan
Write-Status '==============================================' Cyan
Write-Status ("Computer : {0}   User: {1}   Admin: {2}" -f $env:COMPUTERNAME, $(if ($targetUser) { $targetUser } else { $env:USERNAME }), $isAdmin) Gray
Write-Status ("Mode     : {0}" -f $(if ($DryRun) { 'DRY RUN (no changes)' } else { 'CLEANUP' })) Gray
Write-Status ("Log      : {0}" -f $logPath) DarkGray
if (-not $isAdmin) { Write-Status 'Not elevated: apps running as administrator will be skipped.' Yellow }
Write-Status '' Gray

$snapshot = Get-Targets
$initialTargets = @($snapshot.Targets)
$gatewayDetected = $snapshot.GatewayCount -gt 0
if ($gatewayDetected) { Write-Status 'OpenClaw Gateway detected: it and its child processes are protected.' Green }

if ($initialTargets.Count -eq 0) {
    Write-Status 'No closable app is running.' Green
}
else {
    Write-Status ("{0} process(es) will be closed:" -f $initialTargets.Count) Yellow
    foreach ($group in ($initialTargets | Group-Object Name | Sort-Object Name)) {
        $suffix = if ($group.Count -gt 1) { ' x{0}' -f $group.Count } else { '' }
        Write-Status ("  - {0}{1}" -f $group.Name, $suffix) Yellow
    }
}

$servicesToStop = @()
if ($StopServices) {
    foreach ($serviceName in 'WSearch', 'SysMain', 'DiagTrack', 'wuauserv', 'UsoSvc', 'BITS', 'DoSvc', 'MapsBroker') {
        $service = Get-Service -Name $serviceName -ErrorAction SilentlyContinue
        if ($service -and $service.Status -eq 'Running') { $servicesToStop += $serviceName }
    }
    Write-Status ("Services to stop: {0}" -f $(if ($servicesToStop) { $servicesToStop -join ', ' } else { '(none running)' })) Yellow
}
if ($HighPerformance) { Write-Status 'Power plan will be switched to High performance.' Yellow }

if ($DryRun) {
    Write-Status '' Gray
    Write-Status 'Dry run complete. Nothing was changed.' Green
    Pause-IfNeeded
    exit 0
}

if (-not $Force -and ($initialTargets.Count -gt 0 -or $servicesToStop.Count -gt 0 -or $HighPerformance)) {
    Write-Status '' Gray
    Write-Status 'WARNING: unsaved work in these apps (browser tabs, documents) will be lost.' Red
    $answer = Read-Host 'Type Y to continue'
    if ($answer -notmatch '^(?i)y(es)?$') {
        Write-Status 'Cancelled. Nothing was changed.' Yellow
        Pause-IfNeeded
        exit 1
    }
}

# ---------------------------------------------------------------------------
# Services + power plan (recorded for -Restore)
# ---------------------------------------------------------------------------
$failedItems = New-Object System.Collections.Generic.List[string]
$stoppedServices = New-Object System.Collections.Generic.List[string]
$originalScheme = $null

foreach ($serviceName in $servicesToStop) {
    try {
        Stop-Service -Name $serviceName -Force -ErrorAction Stop
        [void]$stoppedServices.Add($serviceName)
        Write-Status ("Stopped service: {0}" -f $serviceName) DarkGray
    }
    catch {
        Write-Status ("Skipped service {0}: {1}" -f $serviceName, $_.Exception.Message) DarkYellow
    }
}

if ($HighPerformance) {
    $originalScheme = Get-ActivePowerScheme
    & powercfg.exe /setactive SCHEME_MIN 2>$null | Out-Null
    if ($LASTEXITCODE -eq 0) {
        Write-Status 'Power plan: High performance' DarkGray
    }
    else {
        $originalScheme = $null
        [void]$failedItems.Add('High performance plan is not available on this PC (common on Modern Standby laptops; use the Windows power mode slider "Best performance").')
        Write-Status ('FAILED: ' + $failedItems[$failedItems.Count - 1]) Red
    }
}

if ($stoppedServices.Count -gt 0 -or $originalScheme) {
    # Merge with an earlier un-restored run so the true original power plan is kept.
    $savedServices = @($stoppedServices)
    $savedScheme = $originalScheme
    if (Test-Path -LiteralPath $statePath) {
        try {
            $previous = Get-Content -LiteralPath $statePath -Raw | ConvertFrom-Json
            $savedServices = @(@($previous.Services) + $savedServices | Where-Object { $_ } | Select-Object -Unique)
            if ($previous.PowerScheme) { $savedScheme = $previous.PowerScheme }
        }
        catch {}
    }
    @{ Services = $savedServices; PowerScheme = $savedScheme; Saved = (Get-Date).ToString('s') } |
        ConvertTo-Json | Set-Content -LiteralPath $statePath -Encoding UTF8
}

# ---------------------------------------------------------------------------
# Close apps: polite close first, then force-close in a few passes
# ---------------------------------------------------------------------------
foreach ($process in $initialTargets) {
    try {
        $runtime = Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue
        if ($runtime -and $runtime.MainWindowHandle -ne 0) { [void]$runtime.CloseMainWindow() }
    }
    catch {}
}
Start-Sleep -Milliseconds 1500

$closed = New-Object 'System.Collections.Generic.HashSet[string]'
$accessDenied = New-Object 'System.Collections.Generic.HashSet[string]'

for ($pass = 1; $pass -le 3; $pass++) {
    $targets = @((Get-Targets).Targets)
    foreach ($process in ($targets | Sort-Object ProcessId -Descending)) {
        $label = '{0}[{1}]' -f $process.Name, $process.ProcessId
        if ($accessDenied.Contains($label)) { continue }
        try {
            Stop-Process -Id $process.ProcessId -Force -ErrorAction Stop
            if ($closed.Add($label)) { Write-Status ("Closed: {0}" -f $label) DarkGray }
        }
        catch {
            if (Get-Process -Id $process.ProcessId -ErrorAction SilentlyContinue) {
                if ($accessDenied.Add($label)) { Write-Status ("Skipped (access denied / self-protected): {0}" -f $label) DarkYellow }
            }
            else {
                [void]$closed.Add($label)   # already gone with its parent
            }
        }
    }
    if ($pass -lt 3) { Start-Sleep -Milliseconds 800 }
}

# ---------------------------------------------------------------------------
# Summary
# ---------------------------------------------------------------------------
$after = Get-Targets
$remaining = @($after.Targets)
$respawned = @($remaining | Where-Object { Test-NameMatch (Get-BaseName $_.Name) $respawnNames })
$stillRunning = @($remaining | Where-Object { -not (Test-NameMatch (Get-BaseName $_.Name) $respawnNames) })

Write-Status '' Gray
Write-Status '---------------- SUMMARY ----------------' Cyan
Write-Status ("Processes closed : {0}" -f $closed.Count) Green
Write-Status ("Services stopped : {0}" -f $stoppedServices.Count) Green
if ($accessDenied.Count -gt 0) { Write-Status ("Skipped (denied)  : {0}" -f $accessDenied.Count) DarkYellow }

if ($gatewayDetected) {
    if ($after.GatewayCount -gt 0) { Write-Status 'OpenClaw Gateway  : still running' Green }
    else { Write-Status 'OpenClaw Gateway  : NOT RUNNING anymore - check it!' Red; [void]$failedItems.Add('gateway') }
}

if ($respawned.Count -gt 0) {
    Write-Status ('Windows respawned (normal, low CPU): ' + (($respawned.Name | Sort-Object -Unique) -join ', ')) DarkGray
}
if ($stillRunning.Count -gt 0) {
    Write-Status 'Still running:' Yellow
    foreach ($group in ($stillRunning | Group-Object Name | Sort-Object Name)) {
        Write-Status ("  - {0} x{1}" -f $group.Name, $group.Count) Yellow
    }
}

Write-Status '' Gray
if ($stillRunning.Count -eq 0 -and $failedItems.Count -eq 0) {
    Write-Status 'READY FOR CPU BENCHMARK.' Green
    $exitCode = 0
}
else {
    Write-Status 'Finished with warnings (see above).' Yellow
    $exitCode = 2
}
Write-Status 'Tip: wait ~30 seconds for CPU usage to settle before starting the benchmark.' DarkGray
if ($stoppedServices.Count -gt 0 -or $originalScheme) {
    Write-Status 'Run with -Restore afterwards to restart services and the previous power plan.' DarkGray
}

Pause-IfNeeded
exit $exitCode
