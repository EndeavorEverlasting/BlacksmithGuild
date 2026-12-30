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

function Get-TbgLiveGameActivityFromStatus {
    param([string]$StatusPath, [int]$MaxStatusAgeSec = 10)
    $result = [ordered]@{
        schema             = 'tbg.live-game-activity/v1'
        observed           = $false
        activity           = 'UNKNOWN'
        observedAtUtc      = [DateTime]::UtcNow.ToString('o')
        statusUpdatedUtc   = $null
        statusFresh        = $false
        statusAgeSec       = $null
        activeStateName    = $null
        gameplaySurface    = $null
        phase              = $null
        missionActive      = $false
        battleActive       = $false
        conversationActive = $false
        dialogueActive     = $false
        tradeActive        = $false
        craftingActive     = $false
        inventoryActive    = $false
        operatorInProgress = $false
        reason             = ''
    }
    if ([string]::IsNullOrWhiteSpace($StatusPath) -or -not (Test-Path -LiteralPath $StatusPath -PathType Leaf)) {
        $result.reason = 'status file not found; game activity is unknown and no input is allowed'
        return [pscustomobject]$result
    }
    try {
        $raw = Get-Content -LiteralPath $StatusPath -Raw -ErrorAction Stop
        $status = $raw | ConvertFrom-Json -ErrorAction Stop
    }
    catch {
        $result.reason = 'status file could not be parsed; game activity is unknown and no input is allowed'
        return [pscustomobject]$result
    }
    # Stale status is unknown. A status file the game stopped writing (for example during a
    # battle) must never look like a safe screen. Only a status updated within MaxStatusAgeSec
    # counts as observed; an older or future-dated status is UNKNOWN and no input is allowed.
    $freshnessOk = $false
    $statusAgeSec = $null
    try {
        $updatedUtc = $null
        $updatedRaw = ''
        # Read the raw updatedAt text with its timezone offset from the JSON before ConvertFrom-Json
        # turns it into a local DateTime (PowerShell 7 does this and drops the offset, which made a
        # fresh status look hours old on machines west of UTC).
        try {
            $updatedMatch = [regex]::Match($raw, '"updatedAt"\s*:\s*"([^"]+)"')
            if ($updatedMatch.Success) { $updatedRaw = $updatedMatch.Groups[1].Value }
        }
        catch { $updatedRaw = '' }
        if ([string]::IsNullOrWhiteSpace($updatedRaw) -and $null -ne $status -and $status.PSObject.Properties.Name -contains 'updatedAt') { $updatedRaw = [string]$status.updatedAt }
        if (-not [string]::IsNullOrWhiteSpace($updatedRaw)) {
            $parsedOffset = [datetimeoffset]::MinValue
            if ([datetimeoffset]::TryParse($updatedRaw, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal -bor [System.Globalization.DateTimeStyles]::AdjustToUniversal, [ref]$parsedOffset)) {
                $updatedUtc = $parsedOffset.UtcDateTime
            }
        }
        if ($null -eq $updatedUtc) {
            try { $updatedUtc = (Get-Item -LiteralPath $StatusPath).LastWriteTimeUtc } catch { $updatedUtc = $null }
        }
        if ($null -ne $updatedUtc) {
            $statusAgeSec = [math]::Round(([datetime]::UtcNow - $updatedUtc).TotalSeconds, 2)
            $freshnessOk = ($statusAgeSec -ge -60 -and $statusAgeSec -le $MaxStatusAgeSec)
        }
    }
    catch { $freshnessOk = $false; $statusAgeSec = $null }
    $result.statusAgeSec = $statusAgeSec
    if (-not $freshnessOk) {
        $result.reason = ("status file is stale (age {0} s > {1} s); game activity is unknown and no input is allowed" -f $statusAgeSec, $MaxStatusAgeSec)
        return [pscustomobject]$result
    }
    $result.statusFresh = $true
    $state = $null
    $session = $null
    if ($null -ne $status) {
        if ($status.PSObject.Properties.Name -contains 'stateMachine') { $state = $status.stateMachine }
        if ($status.PSObject.Properties.Name -contains 'session') { $session = $status.session }
    }
    if ($null -eq $state) {
        $result.reason = 'status has no stateMachine; game activity is unknown and no input is allowed'
        return [pscustomobject]$result
    }
    $activeState = [string]$state.activeStateName
    $surface = [string]$state.gameplaySurface
    $phase = ''
    $settlementMenuOpen = $false
    if ($null -ne $session) {
        $phase = [string]$session.phase
        $settlementMenuOpen = ($session.settlementMenuOpen -eq $true)
    }
    $result.observed = $true
    $result.statusUpdatedUtc = $updatedRaw
    $result.activeStateName = $activeState
    $result.gameplaySurface = $surface
    $result.phase = $phase
    $result.battleActive = ($state.isBattle -eq $true) -or ($activeState -in @('BattleState', 'MissionState')) -or ($surface -in @('battle', 'mission'))
    $result.missionActive = ($state.isMissionActive -eq $true) -or ($state.isTournament -eq $true) -or $result.battleActive
    $result.conversationActive = ($state.isConversation -eq $true) -or ($activeState -in @('ConversationState')) -or ($surface -in @('dialogue', 'conversation'))
    $result.dialogueActive = $result.conversationActive
    $result.tradeActive = ($state.isTrading -eq $true) -or ($activeState -in @('TradeState', 'BarterState')) -or ($surface -in @('trade', 'barter'))
    $result.craftingActive = ($state.isSmithing -eq $true) -or ($activeState -in @('CraftingState', 'SmithingState')) -or ($surface -in @('crafting', 'smithing'))
    $result.inventoryActive = ($activeState -in @('InventoryState')) -or ($surface -eq 'inventory')
    $result.operatorInProgress = ($result.missionActive -or $result.battleActive -or $result.conversationActive -or $result.tradeActive -or $result.craftingActive -or $result.inventoryActive)
    if ($result.conversationActive) { $result.activity = 'DIALOGUE' }
    elseif ($result.battleActive -or $result.missionActive) { $result.activity = 'MISSION' }
    elseif ($result.tradeActive) { $result.activity = 'TRADE' }
    elseif ($result.craftingActive) { $result.activity = 'CRAFTING' }
    elseif ($result.inventoryActive) { $result.activity = 'INVENTORY' }
    elseif ($settlementMenuOpen -or $surface -eq 'settlement_menu') { $result.activity = 'SETTLEMENT_MENU' }
    elseif (($state.isMapMenuOpen -eq $true) -or ($surface -in @('pause_menu', 'map_menu'))) { $result.activity = 'PAUSE_MENU' }
    elseif (($state.isMapStateActive -eq $true -or $state.isCampaignLoaded -eq $true) -and ($surface -eq 'campaign_map' -or $activeState -eq 'MapState') -and -not $settlementMenuOpen) { $result.activity = 'CAMPAIGN_MAP' }
    elseif ([string]$state.gameLifecycle -eq 'main_menu') { $result.activity = 'MAIN_MENU' }
    else {
        $result.activity = 'UNKNOWN'
        $result.reason = 'status activity did not match a registered surface; hold and re-observe'
    }
    return [pscustomobject]$result
}
