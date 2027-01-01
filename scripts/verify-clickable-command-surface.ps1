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
    'Run-PartySpeedAdvisor.cmd',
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
Assert-Contains -Path 'Run-PartySpeedAdvisor.cmd' -Pattern 'AnalyzePartySpeed'
Assert-Contains -Path 'Run-PartySpeedAdvisor.cmd' -Pattern 'This does NOT sell, discard, or buy items'
Assert-Contains -Path 'Run-PartySpeedAdvisor.cmd' -Pattern 'BlacksmithGuild_PartySpeedPlan.json'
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
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'public const string AnalyzePartySpeedCommand = "AnalyzePartySpeed"'
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'BlacksmithGuild_PartySpeedPlan.json'
Assert-Contains -Path 'src/BlacksmithGuild/PartySpeed/PartySpeedManagementService.cs' -Pattern 'speed_first_food_only_no_profit_trade'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandRegistry.cs' -Pattern 'PartySpeedManagementService.AnalyzePartySpeedCommand'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevCommandBus.cs' -Pattern 'PartySpeedManagementService.RunAnalyzeNow'
Assert-Contains -Path 'scripts/dev-command-names.ps1' -Pattern "'AnalyzePartySpeed'"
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
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Run-PartySpeedAdvisor.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'AnalyzePartySpeed'
Assert-Contains -Path 'docs/launch-and-doc-index.md' -Pattern 'Run-PartySpeedAdvisor.cmd'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'Run-PartySpeedAdvisor.cmd'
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
Assert-Contains -Path 'Grant-TbgHeroPoints.cmd' -Pattern 'tbg.grant_party_points'
Assert-Exists -Path 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs' -Pattern 'tbg.grant_party_points'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs' -Pattern 'CommandLineArgumentFunction'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs' -Pattern 'DefaultPoints = 30'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs' -Pattern 'GetPartyProgressionTargets'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs' -Pattern 'GetPartyProgressionTargets'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs' -Pattern 'Clan.PlayerClan?.Companions'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs' -Pattern 'IsPlayerCompanion'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HeroProgressionDevTools.cs' -Pattern 'MobileParty.All'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/PartyPointGrantService.cs' -Pattern 'inMainParty'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'GrantPartyPointsCommand'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHeroPoints.ps1' -Pattern 'tbg.grant_party_points'
Assert-Contains -Path 'docs/conventions/party-point-grants.md' -Pattern 'TBG-PARTY-POINTS-001'
Assert-Contains -Path 'docs/conventions/party-point-grants.md' -Pattern 'tbg.grant_party_points'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'tbg.grant_party_points'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'tbg.grant_party_points'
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
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TroopSpawnService.cs' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'SpawnTroopsCommand'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSpawnTroops.ps1' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTrainer.ps1' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/conventions/troop-spawn.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'tbg.spawn_troops'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'tbg.spawn_troops'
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

Assert-Exists -Path 'Pin-Hideout.cmd'
Assert-Contains -Path 'Pin-Hideout.cmd' -Pattern '@echo off'
Assert-Contains -Path 'Pin-Hideout.cmd' -Pattern 'Invoke-TbgHideoutPin.ps1'
Assert-Contains -Path 'Pin-Hideout.cmd' -Pattern 'tbg.pin_hideout'
Assert-Contains -Path 'Pin-Hideout.cmd' -Pattern 'pause'
Assert-Contains -Path 'Pin-Hideout.cmd' -Pattern 'exit /b %TBG_EXIT%'
Assert-Contains -Path 'Pin-Hideout.cmd' -Pattern 'Save impact:'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHideoutPin.ps1' -Pattern 'tbg.pin_hideout'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHideoutPin.ps1' -Pattern 'HIDEOUT_PIN'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHideoutPin.ps1' -Pattern 'Invoke-TbgInteropGate.ps1'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHideoutPin.ps1' -Pattern 'Send-TbgNativeConsoleBackend'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgHideoutPin.ps1' -Pattern 'BlacksmithGuild_HideoutPin.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'CommandLineArgumentFunction'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'tbg.pin_hideout'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'RegisterObject'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'CheckTracked'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'BlacksmithGuild_HideoutPin.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinUiPatch.cs' -Pattern 'ExecuteSetCameraPosition'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinUiPatch.cs' -Pattern 'retry once per second'
Assert-Contains -Path 'src/BlacksmithGuild/SubModule.cs' -Pattern 'HideoutPinUiPatch.TryInstall()'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'IsCampaignContextReady'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'IsTrackerReady'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'MobileParty.MainParty != null'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'CaptureTimeControlMode'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinService.cs' -Pattern 'RestoreTimeControlModeIfChanged'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinUiPatch.cs' -Pattern 'HandleClickTimeChange'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinUiPatch.cs' -Pattern 'MapScreenHandleClickTimeChangePrefix'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/HideoutPinUiPatch.cs' -Pattern '_suppressMapTimeChangeUntilUtc'
Assert-Contains -Path 'docs/conventions/hideout-discovery.md' -Pattern 'never changes campaign time control'
Assert-Contains -Path '.tbg/workflows/hideout-discovery.contract.json' -Pattern '"timeControlPreserved": true'
Assert-Contains -Path '.tbg/workflows/hideout-discovery.contract.json' -Pattern '"mapClickTimeChangeGuarded": true'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'PinHideoutCommand'
Assert-Contains -Path 'docs/conventions/hideout-discovery.md' -Pattern 'tbg.pin_hideout'
Assert-Contains -Path 'docs/conventions/hideout-discovery.md' -Pattern 'Pin-Hideout.cmd'
Assert-Contains -Path 'docs/conventions/hideout-discovery.md' -Pattern 'hover'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Pin-Hideout.cmd'
Assert-Exists -Path 'docs/handoff/village-hideout-opportunity-discovery.md'
Assert-Contains -Path 'docs/handoff/village-hideout-opportunity-discovery.md' -Pattern 'Best bang for buck'
Assert-Contains -Path '.tbg/workflows/hideout-discovery.contract.json' -Pattern '"issue": 180'
Assert-Contains -Path '.tbg/workflows/hideout-discovery.contract.json' -Pattern '"plannedCommand": "tbg.hideout_opportunities'
Assert-Contains -Path 'docs/conventions/hideout-discovery.md' -Pattern 'village-hideout-opportunity-discovery.md'
Assert-Exists -Path 'ComputerUse-Tbg.cmd'
Assert-Contains -Path 'ComputerUse-Tbg.cmd' -Pattern 'TbgComputerUse.ps1'
Assert-Contains -Path 'ComputerUse-Tbg.cmd' -Pattern 'window-state'
Assert-Contains -Path 'ComputerUse-Tbg.cmd' -Pattern 'run-steps'
Assert-Contains -Path 'scripts/tbg/TbgComputerUse.ps1' -Pattern 'Get-TbgInteropGateDecision'
Assert-Contains -Path 'scripts/tbg/TbgComputerUse.ps1' -Pattern 'RESUME_CANDIDATE'
Assert-Contains -Path 'scripts/tbg/TbgComputerUse.ps1' -Pattern 'ObservedCaptureFile'
Assert-Contains -Path 'scripts/tbg/TbgComputerUse.ps1' -Pattern 'hard-denied hotkey chord alt+f4 refused before the gate'
Assert-Contains -Path 'scripts/tbg/TbgComputerUse.ps1' -Pattern '$chordVks -contains [uint16]0x73'
Assert-Contains -Path 'scripts/tbg/TbgComputerUse.ps1' -Pattern 'Test-TbgCurrentObservationReady'
Assert-Contains -Path '.tbg/workflows/tbg-computer-use-adapters.contract.json' -Pattern '"requiresFreshObservationArtifact": true'
Assert-Contains -Path '.tbg/workflows/tbg-computer-use-adapters.contract.json' -Pattern '"hardDeniedHotkeyChords": ["alt+f4"]'
Assert-Contains -Path 'docs/conventions/tbg-computer-use-adapters.md' -Pattern 'ObservedCaptureFile'
Assert-Contains -Path 'docs/conventions/tbg-computer-use-adapters.md' -Pattern 'window-state'
Assert-Contains -Path 'docs/conventions/tbg-computer-use-adapters.md' -Pattern 'run-steps'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'ComputerUse-Tbg.cmd'
Assert-Contains -Path 'docs/clickable-command-surface.md' -Pattern 'Smithing.cmd specs'
Assert-Contains -Path 'docs/player-command-guide.md' -Pattern 'tbg.high_value_specs'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSmithing.ps1' -Pattern 'Invoke-SmithingHighValueSpecs'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgSmithing.ps1' -Pattern 'blacksmithing-high-value-specifications.catalog.json'
Assert-Contains -Path 'src/BlacksmithGuild/Forge/HighValueSpecificationService.cs' -Pattern 'tbg.high_value_specs'
Assert-Contains -Path 'src/BlacksmithGuild/Forge/HighValueSpecificationService.cs' -Pattern 'BuildSeedCandidates'

# Teleport cursor contract: any party under the cursor wins over its settlement, then a
# settlement, then a terrain point accepted by the same native navigation check the
# campaign cursor uses. Non-traversable terrain must be refused. Temporary debug code
# and the old ray-plane fallback must stay removed.
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'Any party under the cursor wins over its settlement'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'TryResolveCursorTarget'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'TryResolveCursorMapPoint'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'TryTeleportToMapPoint'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'GetCursorIntersectionPoint'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'ScreenSpaceRayProjection'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'NavigationHelper.CanPlayerNavigateToPosition'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'TryTeleportToCursor(TeleportCursorSource, out var detail)'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'TryDescribeCursorTarget'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'Any party under the cursor wins over its settlement'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'you can travel anywhere on the map'
Assert-Contains -Path 'docs/in-game-surfaces.md' -Pattern 'Teleport the main party anywhere on the campaign map'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern 'or traversable ground'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern '-ProbeCursor'
Assert-Contains -Path 'Teleport-Tbg.cmd' -Pattern '-Cursor'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'tbg.teleport_cursor'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'tbg.cursor_target'
Assert-Contains -Path 'scripts/tbg/Invoke-TbgTeleport.ps1' -Pattern 'BlacksmithGuild_CursorTarget.json'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'tbg.teleport_cursor'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/NativeConsoleTransportService.cs' -Pattern 'tbg.cursor_target'
$teleportSource = Get-Content -LiteralPath (Join-Path $RepoRoot 'src/BlacksmithGuild/DevTools/TeleportService.cs') -Raw
if ($teleportSource -match 'TeleportDebug|WriteCursorDebug|CursorCandidate') {
    throw 'Temporary teleport cursor debug code must be removed from TeleportService.cs'
}
if ($teleportSource -match 'rayBegin\.z / dz') {
    throw 'Teleport cursor contract: old ray-plane fallback must stay removed; terrain points must come from the campaign map cursor intersection'
}
$partyLoopIndex = $teleportSource.IndexOf('foreach (var party in MobileParty.All)', [System.StringComparison]::Ordinal)
$partyBranchIndex = $teleportSource.IndexOf('if (nearestParty != null)', [System.StringComparison]::Ordinal)
$settlementLoopIndex = $teleportSource.IndexOf('foreach (var settlement in Settlement.All)', [System.StringComparison]::Ordinal)
$settlementBranchIndex = $teleportSource.IndexOf('if (nearestSettlement != null)', [System.StringComparison]::Ordinal)
$terrainFallbackIndex = $teleportSource.IndexOf('if (TryResolveCursorMapPoint(camera, mouse, resolution, out var mapPoint, out var navigationType, out var mapDetail))', [System.StringComparison]::Ordinal)
$terrainTargetIndex = $teleportSource.IndexOf('Kind = CursorTargetKind.Terrain', [System.StringComparison]::Ordinal)
$terrainTeleportIndex = $teleportSource.IndexOf('return TryTeleportToMapPoint(target.Position, effectiveSource, out detail);', [System.StringComparison]::Ordinal)
if ($partyLoopIndex -lt 0 -or $partyBranchIndex -lt 0 -or $settlementLoopIndex -lt 0 -or $settlementBranchIndex -lt 0 -or $terrainFallbackIndex -lt 0 -or $terrainTargetIndex -lt 0 -or $terrainTeleportIndex -lt 0) {
    throw 'Teleport cursor contract: missing party, settlement, or terrain cursor resolution in TeleportService.cs'
}
if (-not ($partyLoopIndex -lt $partyBranchIndex -and $partyBranchIndex -lt $settlementLoopIndex -and $settlementLoopIndex -lt $settlementBranchIndex -and $settlementBranchIndex -lt $terrainFallbackIndex -and $terrainFallbackIndex -lt $terrainTargetIndex)) {
    throw 'Teleport cursor contract: cursor priority must be any party, then settlement, then native-validated terrain fallback'
}
if ($teleportSource.Substring($terrainFallbackIndex) -notmatch 'NavigationHelper.CanPlayerNavigateToPosition\(candidate, out navigationType\)') {
    throw 'Teleport cursor contract: terrain fallback must use the native campaign navigation check'
}
if ($teleportSource -match 'destination\.Position\.IsValid\(\)') {
    throw 'Teleport cursor contract: terrain teleport must not use the stricter CampaignVec2.IsValid() check that blocked valid map points'
}
Write-Host 'Teleport cursor priority and native-traversable terrain fallback: PASS'

# Teleport click safety contract: the hotkey click must be consumed before the native
# MapScreen click can start travel or change time. The party must stay paused and on hold
# after every Alt+Click or Ctrl+Click, including on open ground.
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportClickGuard.cs' -Pattern 'HandleLeftMouseButtonClickPrefix'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportClickGuard.cs' -Pattern 'IsMapClickReleasedPrefix'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportClickGuard.cs' -Pattern 'IsParleyClickReleasedPrefix'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportClickGuard.cs' -Pattern 'ShouldSuppressNativeClick'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/DevHotkeyHandler.cs' -Pattern 'TeleportClickGuard.Arm()'
Assert-Contains -Path 'src/BlacksmithGuild/SubModule.cs' -Pattern 'TeleportClickGuard.TryInstall()'
Assert-Contains -Path 'src/BlacksmithGuild/SubModule.cs' -Pattern 'TeleportService.MaintainPostTeleportHold()'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'CampaignTimeControlMode.Stop'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'MaintainPostTeleportHold'
Assert-Contains -Path 'src/BlacksmithGuild/DevTools/TeleportService.cs' -Pattern 'EnforcePauseAndHold'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'does not reach the native map click'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'stays paused'
Assert-Contains -Path 'docs/conventions/teleport.md' -Pattern 'never starts normal travel and never lets campaign time pass'
Write-Host 'Teleport click safety and pause/hold contract: PASS'

Write-Host 'Clickable command surface contract: PASS'
