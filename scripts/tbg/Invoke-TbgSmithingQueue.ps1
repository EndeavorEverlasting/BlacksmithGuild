# TBG companion smithing queue: reconciles the smithy hero queue through the gated inbox.
# Default action sends SyncCompanionSmithingQueue, which ensures every living party hero
# (main + companions) has a crafting stamina record and is selectable in the smithy.
# -Show sends the read-only ShowCompanionSmithingQueue report.
param(
    [switch]$Show,
    [switch]$DryRun,
    [switch]$RestoreFocus
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repoRoot = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
. (Join-Path $repoRoot 'scripts\bannerlord-paths.ps1')
. (Join-Path $repoRoot 'scripts\tbg\TbgSessionGuard.ps1')

$bannerlordRoot = Get-BannerlordRootFromRepo -RepoRoot $repoRoot
$reportFileName = 'BlacksmithGuild_CompanionSmithingQueue.json'

function Get-TbgSmithingQueueStatus {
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

function Assert-TbgSmithingQueueSurface {
    $status = Get-TbgSmithingQueueStatus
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

function Get-TbgSmithingQueueReportPath {
    $candidates = @(
        (Join-Path $bannerlordRoot $reportFileName),
        (Join-Path (Get-BannerlordDocsRoot) $reportFileName)
    )
    return Find-NewestExistingPath -Candidates $candidates -Preferred (Join-Path $bannerlordRoot $reportFileName)
}

if ($DryRun) {
    if ($Show) {
        Write-Host 'DryRun: would run .\forge.ps1 -Command ShowCompanionSmithingQueue -Wait'
    }
    else {
        Write-Host 'DryRun: would run .\forge.ps1 -Command SyncCompanionSmithingQueue -Wait'
    }
    exit 0
}

Assert-TbgSmithingQueueSurface
$null = Wait-TbgOperatorIdleForGameEffect -Purpose 'companion_smithing_queue_inbox'

$command = if ($Show) { 'ShowCompanionSmithingQueue' } else { 'SyncCompanionSmithingQueue' }
Write-Host "Sending $command to the running mod file inbox. The game stays open." -ForegroundColor Cyan
& (Join-Path $repoRoot 'forge.ps1') -Command $command -Wait
$exitCode = $LASTEXITCODE

if ($exitCode -eq 0) {
    $reportPath = Get-TbgSmithingQueueReportPath
    if ($reportPath -and (Test-Path -LiteralPath $reportPath)) {
        try {
            $report = Get-Content -LiteralPath $reportPath -Raw | ConvertFrom-Json
            Write-Host ("Smithing queue result: queue={0} native={1} companions={2} missingFromNative={3} recordsInitialized={4} patchApplied={5}" -f `
                $report.queueAvailableCount, $report.nativeAvailableCount, @($report.companions).Count, `
                @($report.missingFromNative).Count, $report.recordsInitializedThisRun, $report.patchApplied) -ForegroundColor Green
            if ($report.mainHero) {
                Write-Host ("  main: {0} stamina {1}/{2} visible={3}" -f `
                    $report.mainHero.heroName, $report.mainHero.stamina, $report.mainHero.maxStamina, $report.mainHero.visibleInSmithy)
            }
            foreach ($companion in @($report.companions)) {
                $blocked = if ([string]::IsNullOrWhiteSpace([string]$companion.blockedReason)) { '' } else { " blocked='$($companion.blockedReason)'" }
                Write-Host ("  companion: {0} inParty={1} visible={2} stamina={3}/{4}{5}" -f `
                    $companion.heroName, $companion.inParty, $companion.visibleInSmithy, `
                    $companion.stamina, $companion.maxStamina, $blocked)
            }
            Write-Host "Report: $reportPath" -ForegroundColor Cyan
        }
        catch {
            Write-Host "Could not read smithing queue report: $($_.Exception.Message)" -ForegroundColor Yellow
        }
    }
    else {
        Write-Host "Smithing queue report not found: $reportFileName" -ForegroundColor Yellow
    }
}

if ($exitCode -eq 0 -and -not $RestoreFocus) {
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

exit $exitCode
