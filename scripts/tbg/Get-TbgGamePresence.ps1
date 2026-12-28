# One-line game presence and readiness probe for agents.
# Reports whether Bannerlord is running, its screen, campaign readiness, and whether
# the operator is idle on a safe screen. Use -Wait to block until reload is safe.
param(
    [switch]$Wait,
    [int]$TimeoutSec = 0,
    [switch]$Json
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')

$safeStates = @(
    'MapState', 'CharacterDeveloperState', 'InventoryState', 'PartyState',
    'QuestsState', 'ClanState', 'KingdomState'
)
$safeSurfaces = @('campaign_map', 'map_surface', 'settlement_menu')
$minIdleMs = 3000

function Get-PresenceOnce {
    $procs = @(Get-Process -Name 'Bannerlord', 'TaleWorlds.MountAndBlade.Launcher' -ErrorAction SilentlyContinue)
    $procText = (@($procs | ForEach-Object { "$($_.ProcessName)#$($_.Id)" }) -join ',')
    $statusPath = Find-NewestExistingPath -Candidates (Get-StatusJsonCandidates -BannerlordRoot (Get-BannerlordRootFromRepo -RepoRoot $repoRoot)) `
        -Preferred (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_Status.json')

    $statusAge = $null
    $campaignReady = $false
    $stateName = ''
    $surface = ''
    $activity = 'UNKNOWN'
    $statusObserved = $false
    if ($statusPath -and (Test-Path -LiteralPath $statusPath)) {
        try {
            $st = Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
            $statusObserved = $true
            $campaignReady = ($st.campaignReady -eq $true)
            if ($st.PSObject.Properties.Name -contains 'stateMachine' -and $st.stateMachine) {
                $stateName = [string]$st.stateMachine.activeStateName
                $surface = [string]$st.stateMachine.gameplaySurface
            }
            if ($st.PSObject.Properties.Name -contains 'updatedAt' -and $st.updatedAt) {
                $statusAge = [math]::Round(((Get-Date) - [datetime]$st.updatedAt).TotalSeconds, 1)
            }
            $act = Get-TbgLiveGameActivityFromStatus -StatusPath $statusPath
            if ($act.observed) { $activity = [string]$act.activity }
        } catch {
            $statusObserved = $false
        }
    }

    $idleCheck = Get-TbgOperatorIdleReadiness -MinIdleMs $minIdleMs
    $idleMs = if ($idleCheck.observed) { [long]$idleCheck.idleMs } else { $null }
    $fresh = ($null -ne $statusAge -and $statusAge -lt 15)
    $safe = $campaignReady -and $fresh -and (
        ($stateName -in $safeStates) -or
        ($surface -in $safeSurfaces -and $stateName -ne 'CraftingState' -and $stateName -ne 'TradeState' -and $stateName -ne 'BarterState')
    )
    $gameOn = @($procs | Where-Object { $_.ProcessName -eq 'Bannerlord' -or ([string]$_.MainWindowTitle -match 'Singleplayer PID') }).Count -gt 0
    $launcherOn = @($procs | Where-Object { $_.ProcessName -match 'Launcher' }).Count -gt 0 -and -not $gameOn

    $verdict = 'NO_GAME'
    if ($gameOn -and $safe -and $idleCheck.ready) { $verdict = 'READY_SAFE_IDLE' }
    elseif ($gameOn -and $safe) { $verdict = 'WAIT_OPERATOR_NOT_IDLE' }
    elseif ($gameOn -and -not $statusObserved) { $verdict = 'GAME_RUNNING_NO_STATUS' }
    elseif ($gameOn) { $verdict = 'WAIT_UNSAFE_SCREEN' }
    elseif ($launcherOn) { $verdict = 'LAUNCHER_ONLY' }
    elseif (-not $gameOn -and $statusObserved -and $fresh -and $idleCheck.ready) { $verdict = 'READY_TO_LAUNCH' }
    elseif (-not $gameOn) { $verdict = 'NO_GAME' }

    return [pscustomobject]@{
        gamePresent = $gameOn
        launcherPresent = $launcherOn
        processes = $procText
        state = $stateName
        surface = $surface
        activity = $activity
        campaignReady = $campaignReady
        statusObserved = $statusObserved
        statusAgeSec = $statusAge
        operatorIdleMs = $idleMs
        safeScreen = $safe
        verdict = $verdict
    }
}

$deadline = (Get-Date).AddSeconds([math]::Max(0, $TimeoutSec))
while ($true) {
    $p = Get-PresenceOnce
    if (-not $Wait -or $p.verdict -eq 'READY_SAFE_IDLE' -or $p.verdict -eq 'NO_GAME' -or (Get-Date) -ge $deadline) { break }
    Start-Sleep -Seconds 2
}

if ($Json) {
    $p | ConvertTo-Json -Compress
} else {
    Write-Host ("GAME={0} VERDICT={1} STATE={2} SURFACE={3} CAMPAIGN_READY={4} SAFE={5} IDLE_MS={6} STATUS_AGE_S={7} PROC={8}" -f `
        $(if ($p.gamePresent) { 'on' } else { 'off' }), $p.verdict, $p.state, $p.surface, $p.campaignReady, $p.safeScreen, $p.operatorIdleMs, $p.statusAgeSec, $p.processes)
}

switch ($p.verdict) {
    'READY_SAFE_IDLE' { exit 0 }
    'READY_TO_LAUNCH' { exit 0 }
    'NO_GAME' { exit 3 }
    'LAUNCHER_ONLY' { exit 4 }
    default { exit 2 }
}
