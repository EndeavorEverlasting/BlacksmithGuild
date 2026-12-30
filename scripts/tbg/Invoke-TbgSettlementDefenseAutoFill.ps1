# TBG settlement-defense auto-fill watcher.
# Runs after reload and stays alive during play. It sends tbg.replenish_all only when:
#   - the status file is fresh and says the campaign is on a safe console surface;
#   - the batch/status fields say no battle, mission, dialogue, trade, crafting, or inventory is active;
#   - the operator has been idle for at least 3000 ms;
#   - a new capture/return to safety/settlement change is detected or the initial post-reload fill is due.
# It never opens the RGL console, steals focus, closes, or restarts Bannerlord.
[CmdletBinding()]
param(
    [string]$BannerlordRoot = '',
    [int]$IntervalMs = 1500,
    [int]$IdleMs = 3000,
    [int]$StatusMaxAgeSec = 10,
    [int]$RunTimeoutSec = 60,
    [int]$MinCommandIntervalSec = 15,
    [int]$FallbackRecheckSec = 180,
    [int]$MaxRuntimeSec = 0,
    [switch]$Once,
    [switch]$DryRun,
    [switch]$StateLogicOnly
)

$ErrorActionPreference = 'Stop'
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgNativeConsoleTransport.ps1')

if ([string]::IsNullOrWhiteSpace($BannerlordRoot)) {
    $BannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
}
$statusPath = Join-Path $BannerlordRoot 'BlacksmithGuild_Status.json'
$defenseResultPath = Join-Path $BannerlordRoot 'BlacksmithGuild_SettlementDefense.json'
$outputRoot = Join-Path $repoRoot 'artifacts\latest\settlement-defense-auto'
if (-not (Test-Path -LiteralPath $outputRoot)) { New-Item -ItemType Directory -Force -Path $outputRoot | Out-Null }
$logPath = Join-Path $outputRoot 'auto-fill.log'
$statePath = Join-Path $outputRoot 'auto-fill.state.json'

function Write-TbgAutoLog {
    param([string]$Message)
    $line = "[{0}] {1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
    try { Add-Content -LiteralPath $logPath -Value $line -Encoding UTF8 } catch { }
    Write-Host $line
}

function Save-TbgAutoState {
    param([hashtable]$State)
    try {
        $State | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $statePath -Encoding UTF8
    }
    catch { }
}

function Read-TbgAutoStatus {
    if (-not (Test-Path -LiteralPath $statusPath -PathType Leaf)) { return $null }
    try {
        $raw = Get-Content -LiteralPath $statusPath -Raw -ErrorAction Stop
        $status = $raw | ConvertFrom-Json -ErrorAction Stop
        $updatedRaw = ''
        $m = [regex]::Match($raw, '"updatedAt"\s*:\s*"([^"]+)"')
        if ($m.Success) { $updatedRaw = $m.Groups[1].Value }
        if ([string]::IsNullOrWhiteSpace($updatedRaw)) { $updatedRaw = [string]$status.updatedAt }
        $updatedUtc = [datetimeoffset]::Parse($updatedRaw, [System.Globalization.CultureInfo]::InvariantCulture).UtcDateTime
        $age = [math]::Round(([datetime]::UtcNow - $updatedUtc).TotalSeconds, 2)
        $fresh = ($age -ge -60 -and $age -le $StatusMaxAgeSec)
        return [pscustomobject]@{ Status = $status; AgeSec = $age; Fresh = $fresh; UpdatedRaw = $updatedRaw }
    }
    catch {
        return $null
    }
}

function Get-TbgAutoSafety {
    param($Snapshot)
    if ($null -eq $Snapshot) { return 'status_unreadable' }
    if (-not $Snapshot.Fresh) { return "status_stale_$($Snapshot.AgeSec)s" }
    $status = $Snapshot.Status
    if ($status.modLoaded -ne $true -or $status.campaignReady -ne $true -or $status.mainHeroReady -ne $true) {
        return 'campaign_not_ready'
    }
    $session = $status.session
    $state = $status.stateMachine
    if ($null -eq $session -or $null -eq $state) { return 'status_missing_surface' }
    if ($session.canPollFileInbox -ne $true) { return 'inbox_not_ready' }
    if ($session.mapReady -ne $true) { return 'map_not_ready' }
    $activeState = [string]$state.activeStateName
    if ($activeState -notin @('MapState', 'CharacterDeveloperState')) { return "active_state_$activeState" }
    if ($state.isBattle -eq $true -or $state.isMissionActive -eq $true -or $state.isTournament -eq $true) { return 'battle_or_mission_active' }
    if ($state.isConversation -eq $true -or $state.isTrading -eq $true -or $state.isSmithing -eq $true) { return 'menu_activity_active' }
    $menuId = [string]$session.settlementMenuId
    if (-not [string]::IsNullOrWhiteSpace($menuId) -and $menuId -match '^(menu_siege|siege_aftermath|encounter|menu_loot|menu_raid)') {
        return "unsafe_menu_$menuId"
    }
    $idle = Get-TbgOperatorIdleReadiness -MinIdleMs $IdleMs
    if (-not $idle.ready) { return "operator_idle_$($idle.idleMs)ms" }
    return 'ready'
}

function Get-TbgAutoSignature {
    param($Snapshot)
    $session = $Snapshot.Status.session
    $state = $Snapshot.Status.stateMachine
    return (@(
            [string]$state.activeStateName,
            [string]$state.settlementId,
            [string]$state.settlementName,
            [string]$session.settlementMenuId,
            [string]$session.readinessSurface
        ) -join '|')
}

function New-TbgAutoRetryState {
    return @{
        pendingTrigger = 'post-reload-initial'
        sawUnsafeSinceRun = $false
        failedSinceSuccess = $false
        lastFailureSignature = ''
        lastSignature = ''
        lastAttemptUtc = [DateTime]::MinValue
        lastFailureUtc = [DateTime]::MinValue
    }
}

function Test-TbgAutoSafetyArmsRetry {
    param([string]$Safety)
    # Operator idle and unreadable-status polling are transient; they do not count as leaving a menu.
    return ($Safety -notmatch '^operator_idle_|^inbox_not_ready$|^status_unreadable$')
}

function Get-TbgAutoTriggerDecision {
    param(
        [AllowEmptyString()][string]$Safety,
        [AllowEmptyString()][string]$Signature,
        [Parameter(Mandatory = $true)][hashtable]$State,
        [int]$MinCommandIntervalSec = 15,
        [int]$FallbackRecheckSec = 180,
        [DateTime]$NowUtc = [DateTime]::UtcNow
    )

    if ($Safety -ne 'ready') {
        if (Test-TbgAutoSafetyArmsRetry -Safety $Safety) {
            $State.sawUnsafeSinceRun = $true
        }
        return ''
    }

    $pending = [string]$State.pendingTrigger
    if ([string]::IsNullOrWhiteSpace($pending)) {
        if ($State.sawUnsafeSinceRun) {
            $pending = 'returned-to-safe-after-unsafe'
        }
        elseif ($State.failedSinceSuccess -and $Signature -ne [string]$State.lastFailureSignature) {
            $pending = 'left-keep-menu-after-failure'
        }
        elseif ($Signature -ne [string]$State.lastSignature -and -not [string]::IsNullOrWhiteSpace([string]$State.lastSignature)) {
            $pending = 'settlement-or-surface-change'
        }
        elseif ($FallbackRecheckSec -gt 0 -and [DateTime]$State.lastAttemptUtc -ne [DateTime]::MinValue -and ($NowUtc - [DateTime]$State.lastAttemptUtc).TotalSeconds -ge $FallbackRecheckSec) {
            $pending = 'periodic-recheck'
        }
    }
    $State.pendingTrigger = $pending

    if ([string]::IsNullOrWhiteSpace($pending)) {
        if ([string]::IsNullOrWhiteSpace([string]$State.lastSignature)) {
            $State.lastSignature = $Signature
        }
        return ''
    }

    $sinceAttempt = if ([DateTime]$State.lastAttemptUtc -eq [DateTime]::MinValue) { [double]::MaxValue } else { ($NowUtc - [DateTime]$State.lastAttemptUtc).TotalSeconds }
    if ($sinceAttempt -lt $MinCommandIntervalSec) { return '' }
    return $pending
}

function Set-TbgAutoTriggerSuccess {
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [string]$Signature,
        [DateTime]$NowUtc = [DateTime]::UtcNow
    )
    $State.lastAttemptUtc = $NowUtc
    $State.lastRunUtc = $NowUtc
    $State.lastSignature = $Signature
    $State.lastFailureSignature = ''
    $State.failedSinceSuccess = $false
    $State.sawUnsafeSinceRun = $false
    $State.pendingTrigger = ''
}

function Set-TbgAutoTriggerFailure {
    param(
        [Parameter(Mandatory = $true)][hashtable]$State,
        [string]$Signature,
        [DateTime]$NowUtc = [DateTime]::UtcNow
    )
    $State.lastAttemptUtc = $NowUtc
    $State.lastFailureUtc = $NowUtc
    $State.lastFailureSignature = $Signature
    $State.failedSinceSuccess = $true
    $State.sawUnsafeSinceRun = $false
    $State.lastSignature = $Signature
    $State.pendingTrigger = ''
}

if ($StateLogicOnly) { return }

$mutex = New-Object System.Threading.Mutex($false, 'Local\TbgSettlementDefenseAutoFill')
$hasMutex = $false
try {
    try { $hasMutex = $mutex.WaitOne(0) }
    catch [System.Threading.AbandonedMutexException] { $hasMutex = $true }
    if (-not $hasMutex) {
        Write-Host 'TBG settlement-defense auto-fill watcher already running; exiting.'
        exit 0
    }

    Write-TbgAutoLog ("watcher start root={0} pid={1} dryRun={2}" -f $BannerlordRoot, $PID, [bool]$DryRun)
    $startedUtc = [DateTime]::UtcNow
    $lastRunUtc = [DateTime]::MinValue
    $retryState = New-TbgAutoRetryState
    $noGameSince = $null

    while ($true) {
        if ($MaxRuntimeSec -gt 0 -and ([DateTime]::UtcNow - $startedUtc).TotalSeconds -ge $MaxRuntimeSec) { break }

        $gameProcesses = @(Get-TbgGameSessionProcesses)
        if ($gameProcesses.Count -eq 0) {
            if ($null -eq $noGameSince) { $noGameSince = [DateTime]::UtcNow }
            if (([DateTime]::UtcNow - $noGameSince).TotalSeconds -ge 15) {
                Write-TbgAutoLog 'game process not found for 15s; watcher exits'
                break
            }
            Start-Sleep -Milliseconds $IntervalMs
            continue
        }
        $noGameSince = $null

        $snapshot = Read-TbgAutoStatus
        $safety = Get-TbgAutoSafety -Snapshot $snapshot
        $sig = if ($safety -eq 'ready') { Get-TbgAutoSignature -Snapshot $snapshot } else { '' }
        $trigger = Get-TbgAutoTriggerDecision -Safety $safety -Signature $sig -State $retryState -MinCommandIntervalSec $MinCommandIntervalSec -FallbackRecheckSec $FallbackRecheckSec

        if ($safety -eq 'ready' -and -not [string]::IsNullOrWhiteSpace($trigger)) {
            if ($DryRun) {
                Write-TbgAutoLog ("dry-run trigger={0}; would send tbg.replenish_all" -f $trigger)
                Set-TbgAutoTriggerSuccess -State $retryState -Signature $sig
                $lastRunUtc = [DateTime]::UtcNow
            }
            else {
                try {
                    $backendResult = Send-TbgNativeConsoleBackend -Commands @('tbg.replenish_all') -Source 'auto-fill-watcher' -BannerlordRoot $BannerlordRoot -RepoRoot $repoRoot -TimeoutSec $RunTimeoutSec -ResultGraceSec 15
                    $detail = ''
                    $statusText = ''
                    if (Test-Path -LiteralPath $defenseResultPath -PathType Leaf) {
                        try {
                            $defense = Get-Content -LiteralPath $defenseResultPath -Raw | ConvertFrom-Json
                            $statusText = [string]$defense.status
                            $detail = [string]$defense.detail
                        }
                        catch { }
                    }
                    if ([string]::IsNullOrWhiteSpace($detail)) { $detail = [string]$backendResult.detail }
                    Write-TbgAutoLog ("trigger={0} OK status={1} detail={2}" -f $trigger, $statusText, $detail)
                    $lastRunUtc = [DateTime]::UtcNow
                    Set-TbgAutoTriggerSuccess -State $retryState -Signature $sig
                    Save-TbgAutoState @{
                        schema = 'tbg.settlement-defense-auto.state/v1'
                        pid = $PID
                        updatedUtc = $lastRunUtc.ToString('o')
                        lastTrigger = $trigger
                        lastStatus = $statusText
                        lastDetail = $detail
                        lastSignature = $retryState.lastSignature
                    }
                }
                catch {
                    $failureMessage = $_.Exception.Message
                    Write-TbgAutoLog ("trigger={0} ERROR {1}" -f $trigger, $failureMessage)
                    # Do not spam failed commands. Remember the failed safe state, then retry
                    # once an unsafe screen (such as the keep menu) is left, the safe surface
                    # signature changes, or the fallback recheck interval expires.
                    Set-TbgAutoTriggerFailure -State $retryState -Signature $sig
                    Save-TbgAutoState @{
                        schema = 'tbg.settlement-defense-auto.state/v1'
                        pid = $PID
                        updatedUtc = ([DateTime]$retryState.lastFailureUtc).ToString('o')
                        lastTrigger = $trigger
                        lastStatus = 'Error'
                        lastDetail = $failureMessage
                        lastSignature = $retryState.lastSignature
                    }
                }
            }
        }

        if ($Once -and [string]::IsNullOrWhiteSpace([string]$retryState.pendingTrigger) -and $lastRunUtc -ne [DateTime]::MinValue) { break }
        Start-Sleep -Milliseconds $IntervalMs
    }
}
finally {
    if ($hasMutex) {
        try { $mutex.ReleaseMutex() } catch { }
    }
    try { $mutex.Dispose() } catch { }
}
