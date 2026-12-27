# TBG troop leveling: choose one party troop stack and grant XP or promote it
# through the game's native PartyUpgraderCampaignBehavior.Explicit, repo-owned path.
# Writes BlacksmithGuild_TroopLeveling.json and sends LevelTroopNow.
param(
    [string]$Troop = '',
    [int]$Count = 1,
    [string]$Mode = 'Promote',
    [string]$Target = '',
    [int]$Xp = 0,
    [switch]$ChargeGold,
    [switch]$List,
    [switch]$DryRun,
    [switch]$RestoreFocus
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$configPath = Join-Path $bannerlordRoot 'BlacksmithGuild_TroopLeveling.json'
$resultFileName = 'BlacksmithGuild_TroopLevelingResult.json'
$candidatesFileName = 'BlacksmithGuild_PartyTroopLevels.json'

function Get-TbgTroopLevelingStatus {
    $statusPath = Find-NewestExistingPath -Candidates (Get-StatusJsonCandidates -BannerlordRoot $bannerlordRoot) `
        -Preferred (Join-Path (Get-BannerlordDocsRoot) 'BlacksmithGuild_Status.json')
    if (-not $statusPath -or -not (Test-Path -LiteralPath $statusPath)) {
        throw 'BlacksmithGuild_Status.json not found. Start Bannerlord and load a campaign.'
    }
    try {
        return Get-Content -LiteralPath $statusPath -Raw | ConvertFrom-Json
    }
    catch {
        throw "Could not read Bannerlord status JSON: $($_.Exception.Message)"
    }
}

function Assert-TbgTroopLevelingSurface {
    $status = Get-TbgTroopLevelingStatus
    if (-not [bool]$status.campaignReady -or -not [bool]$status.mainHeroReady) {
        throw 'Bannerlord is not on a campaign with a ready main hero. Load a campaign, then rerun. The game stays open; nothing was sent.'
    }

    $stateName = ''
    if ($status.PSObject.Properties.Name -contains 'stateMachine' -and $status.stateMachine -and
        $status.stateMachine.PSObject.Properties.Name -contains 'activeStateName') {
        $stateName = [string]$status.stateMachine.activeStateName
    }
    if ($stateName -in @('InventoryState', 'CraftingState', 'PartyState', 'CharacterCreationState', 'MissionState', 'BattleState')) {
        throw "Bannerlord is on $stateName, which is not console-safe. Return to the campaign map or town menu, then rerun. The game stays open; nothing was sent."
    }
}

function Get-TbgArtifactPath {
    param([string]$FileName)
    $candidates = @(
        (Join-Path $bannerlordRoot $FileName),
        (Join-Path (Get-BannerlordDocsRoot) $FileName)
    )
    return Find-NewestExistingPath -Candidates $candidates -Preferred (Join-Path $bannerlordRoot $FileName)
}

function Show-TbgTroopLevelingResult {
    $resultPath = Get-TbgArtifactPath -FileName $resultFileName
    if (-not $resultPath -or -not (Test-Path -LiteralPath $resultPath)) {
        Write-Host "Troop leveling result not found: $resultFileName" -ForegroundColor Yellow
        return
    }

    try {
        $result = Get-Content -LiteralPath $resultPath -Raw | ConvertFrom-Json
        Write-Host ("Troop leveling result: status={0} mode={1} troop={2} ({3})" -f `
            $result.status, $result.mode, $result.troopName, $result.troopId) -ForegroundColor Green
        if ($result.promoted -eq $true) {
            Write-Host ("  promoted {0}: {1} -> {2} ({3})" -f `
                $result.count, $result.troopName, $result.targetName, $result.targetId)
            Write-Host ("  roster: source {0}->{1}, target {2}->{3}" -f `
                $result.partyCountBefore, $result.partyCountAfter, $result.targetCountBefore, $result.targetCountAfter)
            Write-Host ("  xp: {0}->{1} (granted {2}, native cost/troop {3})" -f `
                $result.xpBefore, $result.xpAfter, $result.xpGranted, $result.nativeXpCostPerTroop)
            Write-Host ("  gold: charged {0} (native cost/troop {1}); balance {2}->{3}" -f `
                $result.goldCharged, $result.nativeGoldCostPerTroop, $result.goldBefore, $result.goldAfter)
        }
        else {
            Write-Host ("  xp: {0}->{1} (granted {2})" -f $result.xpBefore, $result.xpAfter, $result.xpGranted)
        }
        Write-Host ("  detail: {0}" -f $result.detail)
        Write-Host "Report: $resultPath" -ForegroundColor Cyan
    }
    catch {
        Write-Host "Could not read troop leveling result: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Show-TbgTroopLevelsReport {
    $reportPath = Get-TbgArtifactPath -FileName $candidatesFileName
    if (-not $reportPath -or -not (Test-Path -LiteralPath $reportPath)) {
        Write-Host "Troop levels report not found: $candidatesFileName" -ForegroundColor Yellow
        return
    }

    try {
        $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
        Write-Host ("Party troop stacks: {0} (status={1})" -f @($report.troops).Count, $report.status) -ForegroundColor Green
        foreach ($troop in @($report.troops)) {
            $targets = @($troop.upgradeTargets | ForEach-Object {
                "{0} [{1}: xp {2}, gold {3}]" -f $_.name, $_.troopId, $_.xpCost, $_.goldCost
            }) -join '; '
            if ([string]::IsNullOrWhiteSpace($targets)) { $targets = '(no upgrade path)' }
            Write-Host ("  {0} [{1}] tier={2} count={3} wounded={4} xp={5}" -f `
                $troop.name, $troop.troopId, $troop.tier, $troop.count, $troop.wounded, $troop.xp)
            Write-Host ("    -> {0}" -f $targets)
        }
        Write-Host "Report: $reportPath" -ForegroundColor Cyan
    }
    catch {
        Write-Host "Could not read troop levels report: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

function Focus-TbgGameWindowForReceipt {
    try {
        Add-Type -TypeDefinition (Get-Content -LiteralPath (Join-Path $repoRoot 'scripts/tbg/TbgNativeConsole.cs') -Raw) -ErrorAction Stop
        $focusError = $null
        if ([TbgTrainerConsole]::FocusGame([ref]$focusError)) {
            Write-Host 'Focus returned to Bannerlord. Use -RestoreFocus to keep focus in the terminal.' -ForegroundColor Cyan
        }
    }
    catch {
        Write-Host "Could not focus Bannerlord for the receipt: $($_.Exception.Message)" -ForegroundColor Yellow
    }
}

if ($List) {
    if (-not [string]::IsNullOrWhiteSpace($Troop) -or $Target -or $Xp -gt 0 -or $ChargeGold -or $PSBoundParameters.ContainsKey('Count') -or $Mode -ne 'Promote') {
        throw 'Use -List alone (with optional -DryRun or -RestoreFocus); do not combine it with leveling options.'
    }
    if ($DryRun) {
        Write-Host 'DryRun: would run .\forge.ps1 -Command ShowTroopLevelingCandidates -Wait'
        exit 0
    }
    Assert-TbgTroopLevelingSurface
    $null = Wait-TbgOperatorIdleForGameEffect -Purpose 'troop_leveling_list_inbox'
    Write-Host 'Sending ShowTroopLevelingCandidates to the running mod file inbox. The game stays open.' -ForegroundColor Cyan
    & (Join-Path $repoRoot 'forge.ps1') -Command ShowTroopLevelingCandidates -Wait
    $listExit = $LASTEXITCODE
    if ($listExit -eq 0) { Show-TbgTroopLevelsReport }
    if ($listExit -eq 0 -and -not $RestoreFocus) { Focus-TbgGameWindowForReceipt }
    exit $listExit
}

if ([string]::IsNullOrWhiteSpace($Troop) -or $Troop -match '[\r\n]') {
    throw 'Specify -Troop with a party troop name or exact troop id. Example: Level-TbgTroop.cmd -Troop "Imperial Recruit" -Count 1'
}
if ($Troop.Length -gt 120) {
    throw '-Troop must be 120 characters or fewer.'
}
if ($Count -lt 1 -or $Count -gt 10000) {
    throw '-Count must be between 1 and 10000.'
}
if ([string]::IsNullOrWhiteSpace($Mode) -or $Mode -notin @('Promote', 'GrantXp')) {
    throw '-Mode must be Promote or GrantXp.'
}
if ($Target -match '[\r\n]' -or $Target.Length -gt 120) {
    throw '-Target must be a single-line troop name or id (120 characters or fewer).'
}
if ($Mode -eq 'GrantXp' -and ($Xp -lt 1 -or $Xp -gt 100000000)) {
    throw '-Mode GrantXp requires -Xp between 1 and 100000000.'
}
if ($Mode -eq 'Promote' -and $PSBoundParameters.ContainsKey('Xp') -and $Xp -gt 0) {
    throw '-Xp is only for -Mode GrantXp. Promote supplies the exact missing upgrade XP itself.'
}

$payload = [ordered]@{
    schemaVersion = 1
    mode = $Mode
    troop = $Troop.Trim()
    target = $Target.Trim()
    count = $Count
    xpAmount = if ($Mode -eq 'GrantXp') { $Xp } else { 0 }
    chargeGold = [bool]$ChargeGold
    updatedAtUtc = (Get-Date).ToUniversalTime().ToString('o')
} | ConvertTo-Json -Depth 3

if ($DryRun) {
    Write-Host "DryRun: would write $configPath"
    Write-Host $payload
    Write-Host 'DryRun: would run .\forge.ps1 -Command LevelTroopNow -Wait'
    exit 0
}

Assert-TbgTroopLevelingSurface
$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'troop_leveling_inbox'
Set-Content -LiteralPath $configPath -Value $payload -Encoding UTF8
Write-Host "Wrote troop leveling request: $configPath (mode=$Mode, troop='$($payload.troop)', count=$Count)" -ForegroundColor Green
Write-Host 'Sending LevelTroopNow to the running mod file inbox. The game stays open.' -ForegroundColor Cyan
& (Join-Path $repoRoot 'forge.ps1') -Command LevelTroopNow -Wait
$exitCode = $LASTEXITCODE
if ($exitCode -eq 0) { Show-TbgTroopLevelingResult }
if ($exitCode -eq 0 -and -not $RestoreFocus) { Focus-TbgGameWindowForReceipt }
exit $exitCode
