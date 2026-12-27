# TBG all-lifecycle session guard: operator idle, human-protected game process, AI-authored save names.
# Read-only helper library. It never clicks, closes, kills, launches, or writes a save.
$script:TbgAiAuthoredSavePrefix = 'TBG_AI_AUTHORED_'
$script:TbgOperatorIdleThresholdMs = 3000

function Initialize-TbgInputIdleInterop {
    if ('TbgInputIdleInterop' -as [type]) { return }
    $source = @'
using System;
using System.Runtime.InteropServices;

public static class TbgInputIdleInterop
{
    [StructLayout(LayoutKind.Sequential)]
    public struct LASTINPUTINFO
    {
        public uint cbSize;
        public uint dwTime;
    }

    [DllImport("user32.dll")]
    public static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

    [DllImport("kernel32.dll")]
    public static extern uint GetTickCount();
}
'@
    Add-Type -TypeDefinition $source -Language CSharp -ErrorAction Stop | Out-Null
}

function Get-TbgOperatorIdleMs {
    try {
        Initialize-TbgInputIdleInterop
        $info = New-Object 'TbgInputIdleInterop+LASTINPUTINFO'
        $info.cbSize = [uint32][System.Runtime.InteropServices.Marshal]::SizeOf([type]'TbgInputIdleInterop+LASTINPUTINFO')
        if (-not [TbgInputIdleInterop]::GetLastInputInfo([ref]$info)) { return $null }
        $now = [TbgInputIdleInterop]::GetTickCount()
        $elapsed = [uint32]($now - $info.dwTime)
        return [long]$elapsed
    }
    catch {
        return $null
    }
}

function Get-TbgOperatorIdleReadiness {
    param([int]$MinIdleMs = 3000)
    $idle = Get-TbgOperatorIdleMs
    if ($null -eq $idle) {
        return [pscustomobject]@{ observed = $false; idleMs = $null; ready = $false; state = 'HOLD_UNOBSERVED'; thresholdMs = $MinIdleMs }
    }
    if ([long]$idle -lt [long]$MinIdleMs) {
        return [pscustomobject]@{ observed = $true; idleMs = [long]$idle; ready = $false; state = 'WAIT_FOR_3000MS_IDLE'; thresholdMs = $MinIdleMs }
    }
    return [pscustomobject]@{ observed = $true; idleMs = [long]$idle; ready = $true; state = 'RESUME_CANDIDATE'; thresholdMs = $MinIdleMs }
}

function Assert-TbgOperatorIdleForGameEffect {
    param(
        [int]$MinIdleMs = 3000,
        [string]$Purpose = 'game_effect'
    )
    $check = Get-TbgOperatorIdleReadiness -MinIdleMs $MinIdleMs
    if ($check.ready) { return [long]$check.idleMs }
    if (-not $check.observed) {
        throw "HOLD_UNOBSERVED - $Purpose`: operator input idle time could not be observed; no game effect is allowed."
    }
    throw "WAIT_FOR_3000MS_IDLE - $Purpose`: operator input is $($check.idleMs) ms old; wait for at least $MinIdleMs ms of continuous idle before touching the game."
}

function Wait-TbgOperatorIdleForGameEffect {
    param(
        [int]$MinIdleMs = 3000,
        [int]$TimeoutMs = 10000,
        [int]$PollMs = 250,
        [string]$Purpose = 'game_effect'
    )
    $deadline = [DateTime]::UtcNow.AddMilliseconds([Math]::Max(0, $TimeoutMs))
    while ($true) {
        $check = Get-TbgOperatorIdleReadiness -MinIdleMs $MinIdleMs
        if ($check.ready) { return [long]$check.idleMs }
        if (-not $check.observed) {
            throw "HOLD_UNOBSERVED - $Purpose`: operator input idle time could not be observed; no game effect is allowed."
        }
        if ([DateTime]::UtcNow -ge $deadline) {
            throw "WAIT_FOR_3000MS_IDLE - $Purpose`: operator input is $($check.idleMs) ms old; wait for at least $MinIdleMs ms of continuous idle before touching the game."
        }
        Start-Sleep -Milliseconds ([Math]::Max(50, $PollMs))
    }
}

function Get-TbgGameSessionProcesses {
    $records = New-Object System.Collections.Generic.List[object]
    foreach ($name in @('Bannerlord', 'TaleWorlds.MountAndBlade.Launcher')) {
        foreach ($proc in @(Get-Process -Name $name -ErrorAction SilentlyContinue)) {
            $records.Add([pscustomobject]@{
                id = [int]$proc.Id
                processName = [string]$proc.ProcessName
            }) | Out-Null
        }
    }
    return @($records.ToArray())
}

function Assert-TbgNoRunningGameForAutomation {
    param([string]$Purpose = 'automation_preflight')
    $running = @(Get-TbgGameSessionProcesses)
    if ($running.Count -gt 0) {
        $desc = ($running | ForEach-Object { "$($_.processName) (PID $($_.id))" }) -join ', '
        throw "BLOCKED_GAME_RUNNING - $Purpose`: $desc is running. Automation never closes or kills Bannerlord or its launcher. Save in game, close it yourself, then retry."
    }
    return $true
}

function Test-TbgAiAuthoredSaveName {
    param([string]$SaveName)
    if ([string]::IsNullOrWhiteSpace($SaveName)) { return $false }
    return $SaveName.StartsWith($script:TbgAiAuthoredSavePrefix, [StringComparison]::OrdinalIgnoreCase)
}

function New-TbgAiAuthoredSaveName {
    param([string]$BaseName)
    $value = if ($null -eq $BaseName) { '' } else { $BaseName.Trim() }
    if ([string]::IsNullOrWhiteSpace($value)) { $value = 'Save' }
    $safe = ($value -replace '[^\w .-]', '_').Trim()
    if ([string]::IsNullOrWhiteSpace($safe)) { $safe = 'Save' }
    if ($safe.StartsWith($script:TbgAiAuthoredSavePrefix, [StringComparison]::OrdinalIgnoreCase)) { return $safe }
    return $script:TbgAiAuthoredSavePrefix + $safe
}

function Assert-TbgAiAuthoredSaveName {
    param([string]$SaveName)
    if (-not (Test-TbgAiAuthoredSaveName -SaveName $SaveName)) {
        throw "BLOCKED_SAVE_AUTHORSHIP - AI/automation/script saves must start with $($script:TbgAiAuthoredSavePrefix); got '$SaveName'. Human saves must not be conflated with AI-authored saves."
    }
    return $SaveName
}
