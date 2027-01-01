# Static validator for the war-response and battle-orders life cycles (contract, code anchors, docs).
# Read-only: no game, process, save or network mutation.
[CmdletBinding()]
param(
    [string]$RepoRoot = '',
    [string]$OutputPath = 'artifacts/latest/war-response/war-response.result.json'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepoRoot)) {
    $RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
}
if (-not [IO.Path]::IsPathRooted($OutputPath)) {
    $OutputPath = Join-Path $RepoRoot $OutputPath
}

$failures = [System.Collections.Generic.List[string]]::new()
$passes = 0
function Add-Pass([string]$Message) { $script:passes++; Write-Host "PASS: $Message" -ForegroundColor Green }
function Add-Failure([string]$Message) { $script:failures.Add($Message) | Out-Null; Write-Host "FAIL: $Message" -ForegroundColor Red }
function Get-Text([string]$RelativePath) {
    $path = Join-Path $RepoRoot $RelativePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { Add-Failure "missing file $RelativePath"; return $null }
    return Get-Content -LiteralPath $path -Raw
}
function Require-Match([string]$Label, [AllowNull()][string]$Text, [string]$Pattern) {
    if ($null -eq $Text) { return }
    if ($Text -match $Pattern) { Add-Pass $Label } else { Add-Failure "$Label missing $Pattern" }
}

$contractRaw = Get-Text '.tbg/workflows/war-response.contract.json'
$contract = $null
if ($null -ne $contractRaw) {
    try { $contract = $contractRaw | ConvertFrom-Json -ErrorAction Stop }
    catch { Add-Failure 'invalid JSON .tbg/workflows/war-response.contract.json' }
}

$war = Get-Text 'src/BlacksmithGuild/DevTools/WarResponseService.cs'
$battle = Get-Text 'src/BlacksmithGuild/Deployment/BattleOrderService.cs'
$submodule = Get-Text 'src/BlacksmithGuild/SubModule.cs'
$guard = Get-Text 'src/BlacksmithGuild/DevTools/TownTargetGuard.cs'
$doc = Get-Text 'docs/conventions/war-response-and-battle-orders.md'

Require-Match 'war response exposes native console toggle' $war 'CommandLineArgumentFunction\("war_response", "tbg"\)'
Require-Match 'war response scans map events' $war 'MapEventManager\.MapEvents'
Require-Match 'war response detects raids' $war 'IsRaid'
Require-Match 'war response ignores finalized raid events' $war 'IsLiveRaid'
Require-Match 'war response ignores raid events awaiting removal' $war 'MapEventState\.WaitingRemoval'
Require-Match 'war response excludes finalized map events' $war '!mapEvent\.IsFinalized'
Require-Match 'war response uses live raid check in threat scan' $war 'if \(!IsLiveRaid\(mapEvent\)\)'
Require-Match 'war response revalidates target at settlement menu' $war 'threat ended while at settlement menu'
Require-Match 'war response suppresses timed out settlement' $war 'SuppressSettlement'
Require-Match 'war response has timeout retry cooldown' $war 'RetryCooldownMs = 60000'
Require-Match 'war response uses cooldown in threat scan' $war 'IsCoolingDown\(village, now\)'
Require-Match 'war response uses siege guard' $war 'TownTargetGuard\.IsBesieged'
Require-Match 'war response detects own faction fiefs' $war 'IsOwnedByPlayerFaction'
Require-Match 'war response joins siege defense' $war 'TryChooseDefenderSide'
Require-Match 'war response attacks raiders' $war 'TryStartEncounterAttack'
Require-Match 'war response requests auto-travel consent' $war 'AutoTravelConsentService\.RequestAutoTravel'
if ($war -match 'TeleportService') { Add-Failure 'war response contains teleport travel' } else { Add-Pass 'war response has no teleport travel' }
Require-Match 'war response uses native map auto travel' $war 'AutoTravelService\.TryStartTravelToSettlement'
Require-Match 'war response has 3000 ms idle gate' $war 'IdleThresholdMs = 3000'
Require-Match 'war response reports json' $war 'BlacksmithGuild_WarResponse\.json'

Require-Match 'battle orders exposes native console toggle' $battle 'CommandLineArgumentFunction\("battle_orders", "tbg"\)'
Require-Match 'battle orders hooks deployment finished' $battle 'OnDeploymentFinished'
Require-Match 'battle orders deploys cavalry in skein' $battle 'ArrangementOrderSkein'
Require-Match 'battle orders deploys archery in loose' $battle 'ArrangementOrderLoose'
Require-Match 'battle orders deploys infantry in shield wall' $battle 'ArrangementOrderShieldWall'
Require-Match 'battle orders arranges by troop class' $battle 'LogicalClass'
Require-Match 'battle orders switches to circle on contact' $battle 'ArrangementOrderCircle'
Require-Match 'battle orders has kill fallback of 3 kills' $battle 'KillFallbackThreshold = 3'
Require-Match 'battle orders counts enemy kills' $battle 'OnAgentRemoved'
Require-Match 'battle orders selects all formations' $battle 'SelectAllFormations'
Require-Match 'battle orders gives charge' $battle 'OrderType\.Charge'
Require-Match 'battle orders detects enemy contact' $battle 'HasEnemyContact'
Require-Match 'battle orders handles reinforcements' $battle 'ReinforcementDelta'
Require-Match 'battle orders reports json' $battle 'BlacksmithGuild_BattleOrders\.json'
Require-Match 'battle orders detects siege battle' $battle 'IsSiegeBattle'
Require-Match 'battle orders holds fire in siege assault' $battle 'OrderType\.HoldFire'
Require-Match 'battle orders releases fire at will in siege assault' $battle 'OrderType\.FireAtWill'
Require-Match 'battle orders releases fire between a third and half inside the walls' $battle 'SiegeFireReleaseProgress = 0\.38f'
Require-Match 'battle orders computes siege progress toward the walls' $battle 'ComputeSiegeProgress'
Require-Match 'deploy auto presses ready after configuration' (Get-Text 'src/BlacksmithGuild/Deployment/AutoDeployFormationClasses.cs') 'PollAutoReady'
Require-Match 'deploy sets arrangements before ready' (Get-Text 'src/BlacksmithGuild/Deployment/AutoDeployFormationClasses.cs') 'ApplyDeploymentArrangementsForMission'
Require-Match 'battle orders exposes deployment arrangement helper' $battle 'ApplyDeploymentArrangementsForMission'
Require-Match 'deploy auto ready uses native begin mission action' (Get-Text 'src/BlacksmithGuild/Deployment/AutoDeployFormationClasses.cs') 'ExecuteBeginMission'
Require-Match 'submodule ticks war response' $submodule 'WarResponseService\.OnRealtimeTick\(\)'
Require-Match 'submodule adds battle order behavior' $submodule 'BattleOrderMissionBehavior'
Require-Match 'town guard picks defender side' $guard 'TryChooseDefenderSide'
Require-Match 'deploy auto assigns horse archer class' (Get-Text 'src/BlacksmithGuild/Deployment/AutoDeployFormationClasses.cs') 'HorseArcherDeploymentClass'

Require-Match 'doc states war response toggle' $doc 'tbg\.war_response'
Require-Match 'doc states stale raid rule' $doc 'MapEventState\.WaitingRemoval'
Require-Match 'doc states menu revalidation' $doc 'revalidates the current target while any settlement menu is open'
Require-Match 'doc states timeout cooldown' $doc '60 s cooldown'
Require-Match 'doc states battle orders toggle' $doc 'tbg\.battle_orders'
Require-Match 'doc states skein deployment' $doc 'ArrangementOrderSkein'
Require-Match 'doc states loose archery' $doc 'ArrangementOrderLoose'
Require-Match 'doc states shield wall infantry' $doc 'ArrangementOrderShieldWall'
Require-Match 'doc states contact circle switch' $doc 'ArrangementOrderCircle'
Require-Match 'doc states 3 kill fallback' $doc '3 enemy kills'
Require-Match 'doc states charge order' $doc 'SetOrder\(Charge\)'
Require-Match 'doc states reinforcement charge' $doc 'reinforcements'
Require-Match 'doc states siege hold fire' $doc 'HoldFire'
Require-Match 'doc states siege fire at will' $doc 'FireAtWill'
Require-Match 'doc states siege release range' $doc 'third to half inside the walls'
Require-Match 'doc states auto ready start' $doc 'presses Ready automatically'

if ($contract) {
    if ($contract.lifecycles.'war-response'.singleEntryPoint.nativeConsoleToggle -match 'tbg\.war_response') { Add-Pass 'contract defines war response toggle' } else { Add-Failure 'contract defines war response toggle' }
    if ($contract.lifecycles.'war-response'.detection.staleRaidRule -match 'WaitingRemoval') { Add-Pass 'contract defines stale raid rule' } else { Add-Failure 'contract defines stale raid rule' }
    if ($contract.lifecycles.'war-response'.actions.travel -match 'cooldown') { Add-Pass 'contract defines timeout cooldown' } else { Add-Failure 'contract defines timeout cooldown' }
    if ($contract.lifecycles.'battle-orders'.singleEntryPoint.nativeConsoleToggle -match 'tbg\.battle_orders') { Add-Pass 'contract defines battle orders toggle' } else { Add-Failure 'contract defines battle orders toggle' }
    if ([string]$contract.siegeArrivalMenuRule.menuId -eq 'join_siege_event') { Add-Pass 'contract defines siege arrival menu rule' } else { Add-Failure 'contract defines siege arrival menu rule' }
    if ($contract.lifecycles.'battle-orders'.siegeAssault.holdFire -match 'HoldFire') { Add-Pass 'contract defines siege hold fire' } else { Add-Failure 'contract defines siege hold fire' }
    if ($contract.lifecycles.'battle-orders'.siegeAssault.release.action -match 'FireAtWill') { Add-Pass 'contract defines siege fire release' } else { Add-Failure 'contract defines siege fire release' }
    if ($contract.lifecycles.'battle-orders'.autoStart.action -match 'ExecuteBeginMission') { Add-Pass 'contract defines auto start ready' } else { Add-Failure 'contract defines auto start ready' }
}

$result = [ordered]@{
    schema     = 'tbg.war-response.result.v1'
    verdict    = if ($failures.Count -eq 0) { 'PASS' } else { 'FAIL' }
    passes     = $passes
    failures   = @($failures)
    checkedUtc = (Get-Date).ToUniversalTime().ToString('o')
}
$dir = Split-Path -Parent $OutputPath
if ($dir -and -not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
[IO.File]::WriteAllText($OutputPath, (($result | ConvertTo-Json -Depth 6) -replace "`r`n", "`n") + "`n", (New-Object System.Text.UTF8Encoding($false)))
Write-Host ("{0} ({1} passed, {2} failed)" -f $result.verdict, $passes, $failures.Count)
if ($failures.Count -gt 0) { exit 1 }
exit 0
