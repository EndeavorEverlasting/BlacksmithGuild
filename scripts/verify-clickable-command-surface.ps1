param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
)

$ErrorActionPreference = 'Stop'

function Assert-Exists {
    param([Parameter(Mandatory = $true)][string]$Path)
    $full = Join-Path $RepoRoot $Path
    if (-not (Test-Path -LiteralPath $full)) {
        throw "Missing required clickable command surface file: $Path"
    }
}

function Assert-Contains {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$Pattern,
        [string]$Label = $Pattern
    )

    Assert-Exists -Path $Path
    $full = Join-Path $RepoRoot $Path
    $text = Get-Content -LiteralPath $full -Raw
    if ($text -notmatch [regex]::Escape($Pattern)) {
        throw "Missing '$Label' in $Path"
    }
}

$wrappers = @(
    'ForgeGameUpdate.cmd',
    'Run-MarketIntel.cmd',
    'Run-FoodAdvisory.cmd',
    'Run-FoodGovernorCheck.cmd',
    'Run-HorseMarketIntel.cmd',
    'Run-GuildLoopAdvisory.cmd',
    'Run-AutonomousGuildLoop.cmd',
    'Run-CohesionAnalyze.cmd',
    'Run-CohesionMove.cmd',
    'Run-AutoTravelChoices.cmd',
    'Run-TickCostProfilerSmoke.cmd',
    'Run-ExportEvidence.cmd'
)

foreach ($wrapper in $wrappers) {
    Assert-Exists -Path $wrapper
    Assert-Contains -Path $wrapper -Pattern '@echo off'
    Assert-Contains -Path $wrapper -Pattern 'exit /b %TBG_EXIT%'
}

foreach ($wrapper in $wrappers | Where-Object { $_ -ne 'Run-FoodGovernorCheck.cmd' }) {
    Assert-Contains -Path $wrapper -Pattern 'pause'
}

Assert-Contains -Path 'Run-MarketIntel.cmd' -Pattern 'MarketSnapshotNow'
Assert-Contains -Path 'Run-MarketIntel.cmd' -Pattern 'Invoke-TbgMarketIntel.ps1'
Assert-Contains -Path 'Run-MarketIntel.cmd' -Pattern 'Save impact: none'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgMarketIntel.ps1' -Pattern 'WHERE TO SELL WHAT YOU CARRY'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgMarketIntel.ps1' -Pattern 'inventoryTownTotals'
Assert-Contains -Path 'src/BlacksmithGuild/Market/MarketIntelligenceService.cs' -Pattern 'inventoryTownTotals'
Assert-Contains -Path 'src/BlacksmithGuild/Market/MarketIntelligenceService.cs' -Pattern 'Always compare the nearest towns'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'WHERE TO SELL WHAT YOU CARRY'
Assert-Contains -Path 'ForgeGameUpdate.cmd' -Pattern 'Invoke-TbgGameCompatibility.ps1'
Assert-Contains -Path 'ForgeGameUpdate.cmd' -Pattern 'metadata-only'
Assert-Contains -Path 'ForgeGameUpdate.cmd' -Pattern 'game-compatibility.result.json'
Assert-Contains -Path 'Run-FoodAdvisory.cmd' -Pattern 'AnalyzeFood'
Assert-Contains -Path 'Run-FoodAdvisory.cmd' -Pattern 'This does NOT buy food'
Assert-Contains -Path 'Run-FoodAdvisory.cmd' -Pattern 'BlacksmithGuild_FoodAdvisory.json'
Assert-Contains -Path 'Run-FoodGovernorCheck.cmd' -Pattern 'compatibility alias'
Assert-Contains -Path 'Run-FoodGovernorCheck.cmd' -Pattern 'Run-FoodAdvisory.cmd'
Assert-Contains -Path 'Run-HorseMarketIntel.cmd' -Pattern 'AnalyzeHorseMarket'
Assert-Contains -Path 'Run-GuildLoopAdvisory.cmd' -Pattern 'RunGuildLoopNow'
Assert-Contains -Path 'Run-AutonomousGuildLoop.cmd' -Pattern 'RunAutonomousGuildLoopNow'
Assert-Contains -Path 'Run-AutonomousGuildLoop.cmd' -Pattern 'WARNING:'
Assert-Contains -Path 'Run-CohesionAnalyze.cmd' -Pattern 'AnalyzeCohesionOpportunities'
Assert-Contains -Path 'Run-CohesionMove.cmd' -Pattern 'RunVisibleCohesionMoveNow'
Assert-Contains -Path 'Run-CohesionMove.cmd' -Pattern 'WARNING:'
Assert-Contains -Path 'Run-AutoTravelChoices.cmd' -Pattern 'ShowAutoTravelChoices'
Assert-Contains -Path 'Run-TickCostProfilerSmoke.cmd' -Pattern 'ShowForgeStatus'
Assert-Contains -Path 'Run-TickCostProfilerSmoke.cmd' -Pattern 'ExportTbgEvidence.cmd'
Assert-Contains -Path 'Run-ExportEvidence.cmd' -Pattern 'ExportTbgEvidence.cmd'

Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'public const string AnalyzeFoodCommand = "AnalyzeFood"'
Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'BlacksmithGuild_FoodAdvisory.json'
Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'BuyFoodSupported = false'
Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'FoodProcurementCandidatePlanner.Plan'
Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'FoodMarketStockScanner.ScanCurrentSettlement'
Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'FoodMarketCandidateMatcher.Match'
Assert-Contains -Path 'src/BlacksmithGuild/Food/FoodAdvisoryService.cs' -Pattern 'FoodProcurementExecutionGate.Evaluate'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'FoodAdvisoryService.AnalyzeFoodCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandBus.cs' -Pattern 'FoodAdvisoryService.RunAnalyzeNow'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'AnalyzeFood'"

Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Clickable Command Surface'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'prefer a root-level `.cmd` wrapper'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Run-MarketIntel.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'ForgeGameUpdate.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Run-FoodAdvisory.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'AnalyzeFood'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Food-specific note'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'buyFoodSupported'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Run-AutonomousGuildLoop.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Still not click-clean enough'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Agent checklist'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'clickable-command-surface.md'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Run-FoodAdvisory.cmd'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'AnalyzeFood'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Food check'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Game compatibility check'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Grant-TbgHeroPoints.cmd'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Click:'
Assert-Contains -Path 'Grant-TbgHeroPoints.cmd' -Pattern 'Invoke-TbgHeroPoints.ps1'
Assert-Contains -Path 'Grant-TbgHeroPoints.cmd' -Pattern '-ViaInbox'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHeroPoints.ps1' -Pattern 'campaign.add_attribute_points_to_hero'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHeroPoints.ps1' -Pattern 'campaign.add_focus_points_to_hero'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHeroPoints.ps1' -Pattern 'GrantProgressionPoints'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'GrantProgressionPoints'"
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'GrantProgressionPointsCommand'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Grant-TbgHeroPoints.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'add_attribute_points_to_hero'

Assert-Exists -Path 'Grant-TbgTrainer.cmd'
Assert-Contains -Path 'Grant-TbgTrainer.cmd' -Pattern '@echo off'
Assert-Contains -Path 'Grant-TbgTrainer.cmd' -Pattern 'Invoke-TbgTrainer.ps1'
Assert-Contains -Path 'Grant-TbgTrainer.cmd' -Pattern '-ViaInbox'
Assert-Contains -Path 'Grant-TbgTrainer.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'Grant-TbgTrainer.cmd' -Pattern 'pause'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'campaign.set_skill_player'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'campaign.set_food_of_settlement'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'campaign.add_gold_to_hero'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'ApplyTrainerLevers'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'ShowTrainerLevers'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'BlacksmithGuild_Trainer.json'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'ApplyTrainerLevers'"
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'ShowTrainerLevers'"
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'TrainerModelService.ApplyCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'TrainerModelService.ShowCommand'
Assert-Contains -Path 'src/BlacksmithGuild/Trainer/TrainerModelService.cs' -Pattern 'ApplyTrainerLevers'
Assert-Contains -Path 'src/BlacksmithGuild/Trainer/TrainerModelService.cs' -Pattern 'ShowTrainerLevers'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'Grant-TbgTrainer.cmd'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'maxSkillLevel'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'Run-MarketIntel.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Grant-TbgTrainer.cmd'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'Grant-TbgTrainer.cmd'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'Grant-TbgTrainer.cmd'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Grant-TbgTrainer.cmd'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern '@echo off'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'Invoke-TbgSpawnTroops.ps1'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'pause'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'Spawn-TbgTroops.cmd' -Pattern 'Save impact'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Spawn-TbgTroops.cmd'
Assert-Contains -Path 'docs/trainer-levers.md' -Pattern 'Spawn-TbgTroops.cmd'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'campaign.add_troops'

Assert-Exists -Path 'WorkshopEconomy.cmd'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern '@echo off'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'Invoke-TbgWorkshopEconomy.ps1'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'pause'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'WorkshopEconomy.cmd' -Pattern 'Save impact: none'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'WorkshopEconomy.cmd'
Assert-Contains -Path 'docs/conventions/workshop-economy.md' -Pattern 'TBG-WORKSHOP-ECONOMY-001'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgWorkshopEconomy.ps1' -Pattern 'TBG-WORKSHOP-ECONOMY-001'

Assert-Exists -Path 'SmithingQueue.cmd'
Assert-Contains -Path 'SmithingQueue.cmd' -Pattern '@echo off'
Assert-Contains -Path 'SmithingQueue.cmd' -Pattern 'Invoke-TbgSmithingQueue.ps1'
Assert-Contains -Path 'SmithingQueue.cmd' -Pattern 'pause'
Assert-Contains -Path 'SmithingQueue.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'SmithingQueue.cmd' -Pattern 'Save impact:'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSmithingQueue.ps1' -Pattern 'SyncCompanionSmithingQueue'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSmithingQueue.ps1' -Pattern 'ShowCompanionSmithingQueue'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSmithingQueue.ps1' -Pattern 'BlacksmithGuild_CompanionSmithingQueue.json'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'SyncCompanionSmithingQueue'"
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'ShowCompanionSmithingQueue'"
Assert-Contains -Path 'src/BlacksmithGuild/Forge/CompanionSmithingQueueService.cs' -Pattern 'SyncCompanionSmithingQueue'
Assert-Contains -Path 'src/BlacksmithGuild/Forge/CompanionSmithingQueuePatches.cs' -Pattern 'GetAvailableHeroesForCrafting'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'CompanionSmithingQueueService.SyncQueueCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'CompanionSmithingQueueService.ShowQueueCommand'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'SmithingQueue.cmd'
Assert-Contains -Path 'docs/conventions/companion-smithing-queue.md' -Pattern 'visibleInSmithy'

Assert-Exists -Path 'Level-TbgTroop.cmd'
Assert-Contains -Path 'Level-TbgTroop.cmd' -Pattern '@echo off'
Assert-Contains -Path 'Level-TbgTroop.cmd' -Pattern 'Invoke-TbgLevelTroop.ps1'
Assert-Contains -Path 'Level-TbgTroop.cmd' -Pattern 'pause'
Assert-Contains -Path 'Level-TbgTroop.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'Level-TbgTroop.cmd' -Pattern 'Save impact:'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgLevelTroop.ps1' -Pattern 'LevelTroopNow'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgLevelTroop.ps1' -Pattern 'ShowTroopLevelingCandidates'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgLevelTroop.ps1' -Pattern 'BlacksmithGuild_TroopLeveling.json'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'LevelTroopNow'"
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'ShowTroopLevelingCandidates'"
Assert-Contains -Path 'src/BlacksmithGuild/Trainer/TroopLevelingService.cs' -Pattern 'LevelTroopNow'
Assert-Contains -Path 'src/BlacksmithGuild/Trainer/TroopLevelingService.cs' -Pattern 'OnPlayerUpgradedTroops'
Assert-Contains -Path 'src/BlacksmithGuild/Trainer/TroopLevelingService.cs' -Pattern 'tbg.train_troops'
Assert-Contains -Path 'src/BlacksmithGuild/Trainer/TroopLevelingService.cs' -Pattern 'CommandLineArgumentFunction'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'tbg.train_troops'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'TroopLevelingService.LevelTroopNowCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'TroopLevelingService.ShowCandidatesCommand'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Level-TbgTroop.cmd'
Assert-Contains -Path 'docs/conventions/troop-leveling.md' -Pattern 'TBG-TROOP-LEVEL-001'

Assert-Exists -Path 'Teleport-Tbg.cmd'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern '@echo off'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern 'Invoke-TbgTeleport.ps1'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern 'pause'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern 'Save impact:'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'tbg.teleport_to'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'tbg.teleport_list'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'Send-TbgNativeConsoleBackend'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'Wait-TbgOperatorIdleForGameEffect'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'BlacksmithGuild_TeleportResult.json'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'tbg.teleport_back'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'SkipSaveBackup'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'backup-saves.ps1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'Save backup verification failed'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'tbg.teleport_back'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'IsSaving'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'BlacksmithGuild_TeleportReturn.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'tbg.teleport_back'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern '-Back'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern '-SkipSaveBackup'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'BlacksmithGuild_TeleportReturn.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'tbg.teleport_to'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'CommandLineArgumentFunction'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'SetMoveModeHold'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'CanUseTeleportSurface'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'TryResolveHeroDestination'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'Hero.AllAliveHeroes'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'or a living hero'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'InventoryState'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'InventoryState'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'IsTeleportOnlyRequest'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'HasPendingTeleportOnlyRequest'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandFileInbox.cs' -Pattern 'TryPollDeferredTeleportRequest'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'teleport-only hidden backend request'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'tbg.teleport_to'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Teleport-Tbg.cmd'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'TBG-TELEPORT-001'

Write-Host 'Clickable command surface contract: PASS'
