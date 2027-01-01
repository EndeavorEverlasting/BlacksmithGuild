using System.Collections.Generic;
using BlacksmithGuild.CampaignRuntime;
using BlacksmithGuild.ClanIntel;
using BlacksmithGuild.Cohesion;
using BlacksmithGuild.DevTools.Assistive;
using BlacksmithGuild.DevTools.AutoCharacterBuild;
using BlacksmithGuild.DevTools.QuickStart;
using BlacksmithGuild.Food;
using BlacksmithGuild.Forge;
using BlacksmithGuild.GuildLoop;
using BlacksmithGuild.HorseMarket;
using BlacksmithGuild.MapTrade;
using BlacksmithGuild.Market;
using BlacksmithGuild.PartySpeed;
using BlacksmithGuild.PlayerKingdom;
using BlacksmithGuild.Smithing;
using BlacksmithGuild.TavernHeroes;
using BlacksmithGuild.Trainer;
using BlacksmithGuild.Treasury;
using BlacksmithGuild.Workshops;

namespace BlacksmithGuild.DevTools
{
    public static class DevCommandRegistry
    {
        public const string ListScenariosCommand = "ListScenarios";
        public const string AdvanceOneDayCommand = "AdvanceOneDay";
        public const string ToggleFastForwardCommand = "ToggleFastForward";
        public const string ResumeCampaignClockCommand = "ResumeCampaignClock";
        public const string ShowForgeStatusCommand = "ShowForgeStatus";

        private static readonly HashSet<string> RegisteredCommands =
            new HashSet<string>
            {
                EconomyTestScenarios.RichPlayerEconomyTestName,
                EconomyTestScenarios.RestoreHeroGoldCommand,
                ListScenariosCommand,
                AdvanceOneDayCommand,
                ToggleFastForwardCommand,
                ResumeCampaignClockCommand,
                ShowForgeStatusCommand,
                PlayerKingdomService.FoundPlayerKingdomCommand,
                PlayerKingdomService.OperateAsKingdomCommand,
                CharacterProgressionTestScenarios.RichSmithingProgressionTestName,
                CharacterProgressionTestScenarios.AddSmithingXpCommand,
                CharacterProgressionTestScenarios.AddSmithingFocusCommand,
                CharacterProgressionTestScenarios.AddEnduranceAttributeCommand,
                CharacterProgressionTestScenarios.GrantProgressionPointsCommand,
                NativeConsoleTransportService.RunCommand,
                SettlementDefenseService.AutoGarrisonHotkeyCommand,
                BattleStartService.StartBattleHotkeyCommand,
                TrainerModelService.ApplyCommand,
                TrainerModelService.ShowCommand,
                TroopLevelingService.LevelTroopNowCommand,
                TroopLevelingService.ShowCandidatesCommand,
                HeroNamingService.ApplyCommand,
                HeroNamingService.ShowCommand,
                TreasuryDeltaWatchService.TreasurySnapshotNowCommand,
                WorkshopProfitWatchService.SnapshotNowCommand,
                GoodsPriceWatchService.SnapshotNowCommand,
                ForgeRecommendationService.RankForgeCandidatesCommand,
                ForgeRecommendationService.SetForgeCandidateSourceStubCommand,
                ForgeRecommendationService.SetForgeCandidateSourceRealCommand,
                ForgeRecommendationService.ShowForgeCandidateSourceCommand,
                ForgeRecommendationService.SetForgeDoctrineProfitForgeCommand,
                ForgeRecommendationService.SetForgeDoctrineRareMetalConservationCommand,
                ForgeRecommendationService.SetForgeDoctrineCashCrisisCommand,
                ForgeRecommendationService.ShowForgeDoctrineCommand,
                ForgeRecommendationService.ProbeForgeRecipesCommand,
                SmithingAuditService.ProbeSmithingAuditCommand,
                SmithingAuditService.ProbeSmithingRefineApiCommand,
                SmithingAdvisoryService.RunSmithingAdvisoryNowCommand,
                CompanionSmithingQueueService.SyncQueueCommand,
                CompanionSmithingQueueService.ShowQueueCommand,
                SmithingSafeActionService.RunSmithingSafeActionNowCommand,
                SmithingRestPlanService.RunSmithingRestPlanNowCommand,
                BlacksmithAutomationService.RunBlacksmithAutomationNowCommand,
                BlacksmithingService.PlanCommand,
                BlacksmithingService.RunCommand,
                BlacksmithingStaminaLoopService.LoopCommand,
                BlacksmithingStaminaLoopService.AbortLoopCommand,
                BlacksmithingStaminaLoopService.MeasureCommand,
                CraftingOrderService.InspectCommand,
                CraftingOrderService.CompleteDaggerOrderCommand,
                CraftingOrderService.ResearchDaggerCommand,
                LadderWeaponForgeService.RunCommand,
                KingdomTradeCircuitService.RunCommand,
                KingdomTradeCircuitService.DispatchCaravansCommand,
                GuildLoopService.RunGuildLoopNowCommand,
                CharacterDoctrineService.ShowCharacterDoctrineCommand,
                AutoCharacterBuildService.ApplyAutoCharacterBuildCommand,
                HeroGeneralConfigurationService.GenerateCommand,
                HeroGeneralConfigurationService.ApplyCommand,
                CompanionProgressionParityService.ApplyCommand,
                HeroArmorConfigurationService.ApplyCommand,
                HeroArmorConfigurationService.AutoOnCommand,
                HeroArmorConfigurationService.AutoOffCommand,
                DynastySpawnService.SpawnCommand,
                DynastySpawnService.SpawnFamilyCommand,
                ClanPatrol.ClanPatrolService.SpawnCommand,
                ClanPatrol.FriendlyClanService.CreateCommand,
                DevSaveService.SaveDevStartSaveNowCommand,
                SaveIdentityReportService.ReportSaveIdentityNowCommand,
                ReloadSaveService.PrepareReloadCloseNowCommand,
                AutoCharacterBuildService.ShowAutoCharacterBuildProfilesCommand,
                AutoCharacterBuildService.ShowAutoCharacterBuildProfileCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildForgeQuartermasterWarlordCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildSmithEconomistCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildKingdomFounderCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildStewardSurgeonEngineerCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildWarCaptainCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildLightTouchVanillaPlusCommand,
                AutoCharacterBuildService.SetAutoCharacterBuildShadowTraderCommand,
                CharacterBuildVariantService.BuildCharacterChoiceCatalogNowCommand,
                CharacterBuildVariantService.GenerateCharacterBuildCandidatesNowCommand,
                CharacterBuildVariantService.SelectCharacterBuildBestNowCommand,
                CharacterBuildVariantService.RunCharacterVisibleReplayNowCommand,
                CharacterBuildVariantService.DumpCharacterBuildSnapshotNowCommand,
                FoodAdvisoryService.AnalyzeFoodCommand,
                PartySpeedManagementService.AnalyzePartySpeedCommand,
                PartySpeedManagementService.ShowPartySpeedPlanCommand,
                CampaignRuntimeGovernor.RunCampaignGovernorCycleNowCommand,
                CampaignRuntimeGovernor.ShowCampaignGovernorDecisionCommand,
                CampaignRuntimeGovernor.PauseCampaignGovernorAutomationCommand,
                CampaignRuntimeGovernor.ResumeCampaignGovernorAutomationCommand,
                EngineToggleAuthority.ShowEngineToggleStateCommand,
                EngineToggleAuthority.CycleEngineToggleModeCommand,
                EngineToggleAuthority.SetEngineToggleManualCommand,
                EngineToggleAuthority.SetEngineToggleHybridCommand,
                EngineToggleAuthority.SetEngineToggleAutomationCommand,
                CampaignRuntimeRegent.ShowRuntimeRegentStateCommand,
                CampaignRouteCouncil.ConveneRouteCouncilCommand,
                CampaignRouteCouncil.ShowRouteCouncilCommand,
                HorseMarketAtlasService.ScanHorseAtlasCommand,
                HorseMarketAtlasService.ShowHorseAtlasCommand,
                HorseMarketAtlasService.RankHorseDestinationsCommand,
                HerdLedgerService.AnalyzeHerdLedgerCommand,
                HerdLedgerService.ShowHerdLedgerCommand,
                MarketIntelligenceService.MarketSnapshotNowCommand,
                HorseMarketRecommendationService.AnalyzeHorseMarketCommand,
                HorseMarketRecommendationService.ShowHorseMarketIntelCommand,
                HorseMarketRecommendationService.RankHorseMarketActionsCommand,
                AutoTravelService.ShowAutoTravelChoicesCommand,
                AutoTravelService.AutoTravelToRecommendedCommand,
                AutoTravelService.AutoTravelChoice1Command,
                AutoTravelService.AutoTravelChoice2Command,
                AutoTravelService.AutoTravelChoice3Command,
                AutoTravelService.AutoTravelChoice4Command,
                AutoTravelService.AutoTravelChoice5Command,
                TavernHeroIntelService.AnalyzeTavernHeroesCommand,
                TavernHeroIntelService.ShowTavernHeroIntelCommand,
                TavernHeroRecruitmentProbeService.ProbeTavernRecruitmentApiCommand,
                SettlementNavigationService.NavigateToSettlementTavernNowCommand,
                TavernHeroRecruitmentService.RecruitTavernHeroVisibleNowCommand,
                TavernHeroDoctrine.SetSmithingCrewCommand,
                TavernHeroDoctrine.SetScoutQuartermasterCommand,
                TavernHeroDoctrine.SetCombatEscortCommand,
                CohesionEngine.AnalyzeCohesionOpportunitiesCommand,
                CohesionEngine.ShowCohesionPlanCommand,
                CohesionExecutionDriver.RunVisibleCohesionMoveNowCommand,
                CohesionExecutionDriver.AbortCohesionMoveNowCommand,
                CohesionDoctrine.SetCohesionDoctrineTradeForgeCommand,
                CohesionDoctrine.SetCohesionDoctrineReliefCommand,
                CohesionDoctrine.SetCohesionDoctrineEscortCommand,
                CohesionDoctrine.SetCohesionDoctrineBanditSuppressionCommand,
                MapTradeRouteSafetyAnalyzer.AnalyzeMapTradeRouteSafetyCommand,
                MapTradeAutonomousService.RunAutonomousVisibleTradeRouteNowCommand,
                MapTradeAutonomousService.AbortMapTradeRouteNowCommand,
                MapTradeAutonomousService.ShowMapTradeRouteStatusCommand,
                MapTradeAutonomousService.AnalyzeTacticalConvergenceCommand,
                MapTradeAutonomousService.ShowTacticalConvergenceCommand,
                MapTradeForgeHandoffService.RunForgeHandoffAfterTradeNowCommand,
                MapTradeVanillaTradeDriver.ProbeVanillaTradeExecutionNowCommand,
                MapTradeVanillaTradeDriver.ProbePackAnimalBuyNowCommand,
                MapTradeVanillaTradeDriver.ProbeFoodBuyNowCommand,
                SmithingSmeltService.ProbeWeaponSmeltNowCommand,
                SmithingSmeltService.RunWeaponSmeltNowCommand,
                AutonomousGuildLoopService.RunAutonomousGuildLoopNowCommand,
                AutonomousGuildLoopService.AbortAutonomousGuildLoopNowCommand,
                ClanContextService.AnalyzeClanContextCommand,
                ClanContextService.ShowClanContextCommand,
                NobleNetworkService.AnalyzeNobleNetworkCommand,
                NobleNetworkService.ShowNobleNetworkCommand,
                MarriageCandidateService.AnalyzeMarriageCandidatesCommand,
                CourtshipPlanService.ShowCourtshipPlanCommand,
                ClanRoleBoardService.AnalyzeClanRolesCommand,
                CourtshipProbeService.ProbeCourtshipApiCommand,
                AssistiveTownToTownProbeService.Command,
                AssistiveLeaveTownTravelService.Command
            };

        public static bool IsRegistered(string commandName)
        {
            return RegisteredCommands.Contains(commandName);
        }

        public static IReadOnlyCollection<string> RegisteredCommandNames => RegisteredCommands;
    }
}
